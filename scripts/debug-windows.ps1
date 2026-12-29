#requires -Version 7.4
[CmdletBinding(DefaultParameterSetName='Run')]
param(
    [Parameter(ParameterSetName='Run')]
    [ValidatePattern('\A[a-zA-Z0-9_-]{1,48}\z')]
    [string]$Session = 'terra-live',
    [Parameter(ParameterSetName='Run')][switch]$NoBuild,
    [Parameter(ParameterSetName='Run')][switch]$Terra,
    [Parameter(ParameterSetName='Build')][switch]$BuildOnly
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
if (!$IsWindows -or [Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'X64') {
    throw 'This local Debug script requires Windows x64.'
}

$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location -LiteralPath $repoRoot
$linux = $env:FLUTTER_LINUX
$windows = $env:FLUTTER_WINDOWS
$lock = $null
$profileLock = $null
try {
    $sessions = Join-Path $repoRoot 'build/windows-debug'
    [IO.Directory]::CreateDirectory($sessions) | Out-Null
    try {
        $lock = [IO.File]::Open("$sessions/.build.lock", 'OpenOrCreate', 'ReadWrite', 'None')
    } catch [IO.IOException] {
        throw 'Another Windows Debug operation holds this workspace lock. Retry after it finishes.'
    }
    $bundle = Join-Path $repoRoot 'build/windows/x64/runner/Debug'
    $ready = Join-Path $bundle '.luma-debug-ready'
    $root = Join-Path $sessions "session-$Session"
    $data = Join-Path $root 'profile'
    if ($Terra -and $PSBoundParameters.ContainsKey('Session')) {
        throw 'Terra owns a fixed session.'
    }
    if (!$BuildOnly -and $Session -eq 'terra-live') {
        $terraDir = Join-Path $repoRoot 'docs/测试规范/Terra'
        $data = Join-Path $terraDir 'profile'
        if (!(Test-Path -LiteralPath "$terraDir/start.ps1" -PathType Leaf)) {
            throw 'Restore docs/测试规范/Terra for persistent Debug or use -Session synthetic for isolated data.'
        }
        if (!(Test-Path -LiteralPath "$data/Luma/v2/config.json" -PathType Leaf)) {
            & "$terraDir/start.ps1" -Mode Prepare | Out-Host
        }
        $profileLock = [IO.File]::Open("$data/.check.lock",'OpenOrCreate','ReadWrite','None')
    }
    if (!$BuildOnly -and (Get-Process -Name Luma -ErrorAction SilentlyContinue | Where-Object {
        $_.Path -and $_.Path.StartsWith("$root\", [StringComparison]::OrdinalIgnoreCase)
    })) {
        throw "Session $Session is already running."
    }
    if ($NoBuild -and !(Test-Path -LiteralPath $ready -PathType Leaf)) {
        throw 'Run ./scripts/debug-windows.ps1 -BuildOnly successfully before using -NoBuild.'
    }
    $aimux = if ($NoBuild) { $bundle } else { '.lab/aimux-host' }
    if (!(Test-Path "$aimux/aimux_ffi.dll") -or !(Test-Path "$aimux/aimux_dart.dll")) {
        throw 'Prepare Windows x64 AIMux libraries in .lab/aimux-host with tool/ci/aimux.sh and run a full Debug build.'
    }
    $hash = (Get-FileHash -LiteralPath "$aimux/aimux_ffi.dll" -Algorithm SHA256).Hash
    if ($hash -ne '305244c5a7fc4ed0dfed2fd07c6c2339080b3c1ce3a58c89879d43cfa2c2c7cd') {
        throw 'Unexpected AIMux v0.8.1 Windows x64 DLL.'
    }
    if (!$NoBuild) {
        if (Test-Path -LiteralPath $ready) { Remove-Item -LiteralPath $ready }
        . ./tool/windows-plugins.ps1
        cargo build --locked --manifest-path core/Cargo.toml
        flutter build windows --debug --no-pub | Out-Host
        Copy-Item -LiteralPath 'core/target/debug/luma_core.dll',"$aimux/aimux_ffi.dll","$aimux/aimux_dart.dll" -Destination $bundle
    }
    foreach ($file in 'Luma.exe','flutter_windows.dll','luma_core.dll','data/flutter_assets/kernel_blob.bin',
                      'onnxruntime.dll','sherpa-onnx-c-api.dll','flutter_soloud_plugin.dll',
                      'data/icudtl.dat','file_selector_windows_plugin.dll','url_launcher_windows_plugin.dll') {
        if (!(Test-Path -LiteralPath "$bundle/$file" -PathType Leaf)) { throw "Missing Debug file $file." }
    }
    dart --packages=.dart_tool/package_config.json tool/ci/verify_aimux.dart $bundle | Out-Host
    if (!$NoBuild) { Set-Content -LiteralPath $ready -Value 'verified' }
    if ($BuildOnly) { return }

    # Each instance owns its own binaries and APPDATA, even during another build.
    $app = Join-Path $root "app-$([guid]::NewGuid().ToString('N'))"
    $exe = Join-Path $app 'Luma.exe'
    [IO.Directory]::CreateDirectory($app) | Out-Null
    [IO.Directory]::CreateDirectory($data) | Out-Null
    Get-ChildItem -LiteralPath $bundle | Copy-Item -Destination $app -Recurse -Force
    $process = Start-Process -FilePath $exe -WorkingDirectory $app -PassThru -Environment @{
        APPDATA = $data
        FLUTTER_TEST = $null
    } -RedirectStandardOutput "$root/stdout.log" -RedirectStandardError "$root/stderr.log"
    $timer = [Diagnostics.Stopwatch]::StartNew()
    do {
        Start-Sleep -Milliseconds 150
        $process.Refresh()
        if ($process.HasExited) { throw "Luma exited with $($process.ExitCode). Check $root/stderr.log." }
        if ($timer.Elapsed.TotalSeconds -gt 30) { throw "No Luma window after 30s. Check $root/stderr.log." }
    } until ($process.MainWindowHandle -ne 0)
    if ($Session -eq 'terra-live') {
        try { & "$PSScriptRoot/mobile-viewport.ps1" } catch { Write-Warning $_ }
    }
    [pscustomobject]@{Session = $Session; ProcessId = $process.Id; Data = (Join-Path $data 'Luma/v2')}
} finally {
    if ($profileLock) { $profileLock.Dispose() }
    if ($lock) { $lock.Dispose() }
    $env:FLUTTER_LINUX = $linux
    $env:FLUTTER_WINDOWS = $windows
    Pop-Location
}
