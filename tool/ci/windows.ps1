$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$arch = $env:ARCH
$target = if ($arch -eq 'arm64') { 'aarch64-pc-windows-msvc' } else { 'x86_64-pc-windows-msvc' }
rustup target add $target
cargo build --locked --release --manifest-path core/Cargo.toml --target $target
flutter build windows --no-pub --release --build-number $env:BUILD_NO
$bundle = "build/windows/$arch/runner/Release"
Copy-Item "core/target/$target/release/luma_core.dll" $bundle
Copy-Item LICENSE $bundle
foreach ($file in 'Luma.exe','luma_core.dll','flutter_windows.dll') {
    $bytes = [IO.File]::ReadAllBytes((Resolve-Path "$bundle/$file"))
    $machine = [BitConverter]::ToUInt16($bytes, [BitConverter]::ToInt32($bytes,60) + 4)
    if (($arch -eq 'arm64' -and $machine -ne 0xaa64) -or ($arch -eq 'x64' -and $machine -ne 0x8664)) { throw "Unexpected architecture for $file" }
}
Compress-Archive -Path "$bundle/*" -DestinationPath "dist/Luma-Windows-$arch-portable.zip"
$compiler = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
if (!(Test-Path $compiler)) {
    choco install innosetup -y --no-progress
}
if (!(Test-Path $compiler)) {
    $compiler = (Get-ChildItem "${env:ProgramFiles(x86)}\Inno Setup *\ISCC.exe","$env:ProgramFiles\Inno Setup *\ISCC.exe" -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
}
$version = ((Select-String -Path pubspec.yaml -Pattern '^version:').Line.Split(' ')[1]).Split('+')[0]
& $compiler "/DArch=$arch" "/DVersion=$version" "/DBundle=$((Resolve-Path $bundle).Path)" "/O$((Resolve-Path dist).Path)" tool/ci/windows.iss

