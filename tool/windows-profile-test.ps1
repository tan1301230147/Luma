#requires -Version 7.4
# Exercise profile selection without building, opening a window or using real data.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot
$temp = [IO.Directory]::CreateTempSubdirectory('luma-debug-').FullName
$local = $env:LOCALAPPDATA
try {
    $env:LOCALAPPDATA = "$temp/local"
    $old = "$env:LOCALAPPDATA/LumaDebug/Terra/Luma/v2"
    $terra = "$temp/docs/测试规范/Terra"
    $data = "$terra/profile/Luma/v2"
    [IO.Directory]::CreateDirectory($old) | Out-Null
    [IO.Directory]::CreateDirectory($terra) | Out-Null
    [IO.Directory]::CreateDirectory("$temp/scripts") | Out-Null
    Copy-Item "$repo/scripts/debug-windows.ps1" "$temp/scripts"
    Copy-Item "$repo/docs/测试规范/Terra/start.ps1" $terra
    Set-Content "$terra/config.json" '{"index":0,"items":[{"model":"gpt-6.1-terra","protocol":"responses","key":"fake","url":"https://test.invalid"}]}'
    Set-Content "$old/session_index.jsonl" 'first'
    function Invoke-UnbuiltDebug {
        param([hashtable]$Options)
        try { & "$temp/scripts/debug-windows.ps1" -NoBuild @Options }
        catch {
            if ($_.Exception.Message -like 'Run *-BuildOnly*') { return }
            throw
        }
        throw 'Expected missing build.'
    }
    Invoke-UnbuiltDebug @{Session='synthetic'}
    if (Test-Path "$terra/profile") { throw 'Named session accessed Terra.' }
    Invoke-UnbuiltDebug @{}
    if (Test-Path "$data/session_index.jsonl") { throw 'Default launch imported old history.' }
    Set-Content "$data/session_index.jsonl" 'second'
    Add-Content "$data/config.json" ' '
    $hash = (Get-FileHash "$data/config.json").Hash
    Invoke-UnbuiltDebug @{Terra=$true}
    Invoke-UnbuiltDebug @{}
    if ((Get-Content "$data/session_index.jsonl") -ne 'second' -or
        (Get-Content "$old/session_index.jsonl") -ne 'first' -or
        (Get-FileHash "$data/config.json").Hash -ne $hash) { throw 'Profile overwritten.' }
    'Windows Debug persistence passed.'
} finally {
    $env:LOCALAPPDATA = $local
    if ((Split-Path $temp) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and
        (Split-Path $temp -Leaf) -like 'luma-debug-*') {
        Remove-Item -LiteralPath $temp -Recurse -Force
    }
}
