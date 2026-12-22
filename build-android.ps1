#requires -Version 7.4
$ErrorActionPreference = 'Stop'
Push-Location -LiteralPath $PSScriptRoot
$incremental = $env:GRADLE_OPTS
$abi = $env:LUMA_ABI
$linker = $env:CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER
$linux = $env:FLUTTER_LINUX
$windows = $env:FLUTTER_WINDOWS
try {
    $env:FLUTTER_LINUX = 'false'
    $env:FLUTTER_WINDOWS = 'false'
    # Kotlin incremental caches can fail when Pub and the project reside on different drives.
    $env:GRADLE_OPTS = "$incremental -Dorg.gradle.project.kotlin.incremental=false"
    & ./build.ps1
    New-Item -ItemType Directory -Force -Path dist | Out-Null
    Copy-Item -LiteralPath 'build/app/outputs/flutter-apk/app-release.apk' -Destination 'dist/Luma-Android-arm64-v8a.apk'
    Get-Item dist/Luma-Android-arm64-v8a.apk
} finally {
    $env:GRADLE_OPTS = $incremental
    $env:LUMA_ABI = $abi
    $env:CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER = $linker
    $env:FLUTTER_LINUX = $linux
    $env:FLUTTER_WINDOWS = $windows
    Pop-Location
}
