$ErrorActionPreference="Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location -LiteralPath $repoRoot
try {
    $env:LUMA_ABI='arm64-v8a'
    $ffi='vendor/aimux/android/src/main/jniLibs/arm64-v8a/libaimux_ffi.so'
    if(!(Test-Path $ffi)){
        New-Item -ItemType Directory -Force (Split-Path $ffi) | Out-Null
        Invoke-WebRequest -Uri 'https://github.com/arcships/aimux/releases/download/v0.8.1/libaimux_ffi-android-arm64-v8a.so' -OutFile $ffi -TimeoutSec 180
    }
    if((Get-FileHash $ffi).Hash -ne '5a8291f8bc8ccb7b9b43ca9b26f86f9d255585d3fd47069674af741c7ea1be6c'){throw 'AIMux checksum mismatch'}
    $sdk=if($env:ANDROID_HOME){$env:ANDROID_HOME}else{"$env:LOCALAPPDATA\Android\sdk"}
    $env:CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$sdk\ndk\28.2.13676358\toolchains\llvm\prebuilt\windows-x86_64\bin\aarch64-linux-android24-clang.cmd"
    cargo build --manifest-path core/Cargo.toml --release --target aarch64-linux-android
    if($LASTEXITCODE){throw "Rust build failed"}
    $dest="android/app/src/main/jniLibs/arm64-v8a"
    New-Item -ItemType Directory -Force $dest|Out-Null
    Copy-Item core/target/aarch64-linux-android/release/libluma_core.so $dest
    if($args -contains '-CoreOnly'){return}
    & "$repoRoot/tool/sign.ps1"
    flutter pub get
    if($LASTEXITCODE){throw "Dependencies failed"}
    flutter build apk --target-platform android-arm64 --release --no-pub
    if($LASTEXITCODE){throw "APK build failed"}
} finally {
    Pop-Location
}
