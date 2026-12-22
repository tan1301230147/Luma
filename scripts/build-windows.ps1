#requires -Version 7.4
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
if (!$IsWindows -or [Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'X64') {
    throw 'Local Windows packaging requires Windows x64.'
}
$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location -LiteralPath $repoRoot
$prior = @{}
foreach ($name in 'ARCH','BUILD_NO','PLATFORM','RUNNER_TEMP','FLUTTER_WINDOWS','FLUTTER_LINUX') {
    $prior[$name] = [Environment]::GetEnvironmentVariable($name)
}
try {
    $env:ARCH = 'x64'
    $env:PLATFORM = 'windows'
    $version = & ./tool/local-version.ps1
    $env:BUILD_NO = $version.Split('+')[1]
    $output = Join-Path $repoRoot "dist/Luma-Windows-x64-$version"
    if (!(Test-Path -LiteralPath 'docs/测试规范/Terra/profile/Luma/v2/config.json' -PathType Leaf)) {
        throw '缺少本地 Terra 测试配置，请先按 docs/测试规范/Terra/README.md 准备。'
    }
    $dest = 'build/aimux'
    New-Item -ItemType Directory -Force -Path $dest,'dist' | Out-Null
    $cache = '.lab/aimux-host'
    if ((Test-Path "$cache/aimux_ffi.dll") -and (Test-Path "$cache/aimux_dart.dll")) {
        Copy-Item -LiteralPath "$cache/aimux_ffi.dll","$cache/aimux_dart.dll" -Destination $dest
    } elseif (!(Test-Path "$dest/aimux_ffi.dll") -or !(Test-Path "$dest/aimux_dart.dll")) {
        $env:RUNNER_TEMP = Join-Path $env:TEMP ('aimux-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory $env:RUNNER_TEMP | Out-Null
        $bash = Join-Path (Split-Path (Split-Path (Get-Command git.exe).Source)) 'bin/bash.exe'
        & $bash tool/ci/aimux.sh
    }
    if ((Get-FileHash "$dest/aimux_ffi.dll").Hash -ne '305244c5a7fc4ed0dfed2fd07c6c2339080b3c1ce3a58c89879d43cfa2c2c7cd') {
        throw 'AIMux v0.8.1 checksum mismatch.'
    }
    $env:FLUTTER_WINDOWS = 'false'
    $env:FLUTTER_LINUX = 'false'
    flutter pub get --enforce-lockfile
    . ./tool/windows-plugins.ps1
    & ./tool/ci/windows.ps1 -LocalTerra
    $release = 'build/windows/x64/runner/Release'
    if ((Get-Item -LiteralPath "$release/Luma.exe").VersionInfo.ProductVersion -ne $version) {
        throw 'Windows 程序版本与 pubspec.yaml 不一致。'
    }
    if (Get-Process -Name Luma -ErrorAction SilentlyContinue | Where-Object {
        $_.Path -eq (Join-Path $output 'Luma.exe')
    }) {
        $output += '-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
        Write-Host "同版本正在使用，保留原目录，本次输出到 $output"
    }
    New-Item -ItemType Directory -Path $output -Force | Out-Null
    Get-ChildItem -LiteralPath $release | Copy-Item -Destination $output -Recurse -Force
    Get-Item -LiteralPath $output
} finally {
    foreach ($name in $prior.Keys) { [Environment]::SetEnvironmentVariable($name,$prior[$name]) }
    Pop-Location
}
