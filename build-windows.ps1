#requires -Version 7.4
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
if (!$IsWindows -or [Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'X64') {
    throw 'Local Windows packaging requires Windows x64.'
}
Push-Location -LiteralPath $PSScriptRoot
$prior = @{}
foreach ($name in 'ARCH','BUILD_NO','PLATFORM','RUNNER_TEMP','FLUTTER_WINDOWS','FLUTTER_LINUX') {
    $prior[$name] = [Environment]::GetEnvironmentVariable($name)
}
try {
    $env:ARCH = 'x64'
    $env:PLATFORM = 'windows'
    $env:BUILD_NO = ((Select-String -Path pubspec.yaml -Pattern '^version:').Line.Split('+')[-1]).Trim()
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
    & ./tool/ci/windows.ps1 -PortableOnly
    Get-Item dist/Luma-Windows-x64-portable.zip
} finally {
    foreach ($name in $prior.Keys) { [Environment]::SetEnvironmentVariable($name,$prior[$name]) }
    Pop-Location
}
