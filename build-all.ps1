#requires -Version 7.4
$ErrorActionPreference = 'Stop'
& "$PSScriptRoot/build-windows.ps1"
& "$PSScriptRoot/build-android.ps1"
