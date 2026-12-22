param([string]$DeviceId,[switch]$InstallOnly)
$ErrorActionPreference='Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location -LiteralPath $repoRoot
try {
    $sdk=if($env:ANDROID_HOME){$env:ANDROID_HOME}else{"$env:LOCALAPPDATA\Android\sdk"}
    $adb=Join-Path $sdk 'platform-tools\adb.exe'
    $devices=@(& $adb devices | ForEach-Object {if($_ -match '^(\S+)\s+device\s*$'){$Matches[1]}})
    if(!$DeviceId){
     if($devices.Count -ne 1){ & $adb devices;throw 'Start one emulator or pass -DeviceId emulator-5554 (use the actual ID above).'}
     $DeviceId=$devices[0]
    }
    if($DeviceId -notin $devices){throw 'Device offline or unauthorized.'}
    $abis=& $adb -s $DeviceId shell getprop ro.product.cpu.abilist
    if($abis -notmatch 'arm64-v8a'){throw "No arm64-v8a support: $abis"}
    if(!(Test-Path 'android/app/src/main/jniLibs/arm64-v8a/libluma_core.so')){& "$PSScriptRoot/build.ps1" -CoreOnly}
    flutter pub get --offline
    if($LASTEXITCODE){flutter pub get;if($LASTEXITCODE){throw 'pub get failed'}}
    flutter build apk --debug --target-platform android-arm64 --no-pub
    if($LASTEXITCODE){throw 'Debug build failed'}
    & $adb -s $DeviceId install -r build/app/outputs/flutter-apk/app-debug.apk
    if($LASTEXITCODE){throw 'Installation failed. If signatures conflict, use a separate emulator. No data was removed.'}
    & $adb -s $DeviceId shell am start -n dev.luma.luma_agent/.MainActivity
    if($LASTEXITCODE){throw 'Could not start Luma'}
    if(!$InstallOnly){flutter attach -d $DeviceId --app-id dev.luma.luma_agent}
} finally {
    Pop-Location
}
