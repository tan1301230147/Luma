param([switch]$LocalTerra)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$arch = $env:ARCH
$target = if ($arch -eq 'arm64') { 'aarch64-pc-windows-msvc' } else { 'x86_64-pc-windows-msvc' }
if ($target -notin (rustup target list --installed)) { rustup target add $target }
cargo build --locked --release --manifest-path core/Cargo.toml --target $target
$buildArgs = @('windows', '--no-pub', '--release', '--build-number', $env:BUILD_NO)
if ($LocalTerra) { $buildArgs += '--dart-define=LUMA_LOCAL_TERRA=true' }
flutter build @buildArgs
$bundle = "build/windows/$arch/runner/Release"
Copy-Item "core/target/$target/release/luma_core.dll" $bundle
Copy-Item -LiteralPath 'build/aimux/aimux_ffi.dll','build/aimux/aimux_dart.dll' -Destination $bundle
Copy-Item -LiteralPath 'vendor/aimux/LICENSE' -Destination "$bundle/AIMux-LICENSE"
Copy-Item LICENSE $bundle
foreach ($file in 'Luma.exe','luma_core.dll','flutter_windows.dll',
                  'aimux_ffi.dll','aimux_dart.dll',
                  'onnxruntime.dll','sherpa-onnx-c-api.dll','flutter_soloud_plugin.dll',
                  'file_selector_windows_plugin.dll','url_launcher_windows_plugin.dll') {
    $bytes = [IO.File]::ReadAllBytes((Resolve-Path "$bundle/$file"))
    $machine = [BitConverter]::ToUInt16($bytes, [BitConverter]::ToInt32($bytes,60) + 4)
    if (($arch -eq 'arm64' -and $machine -ne 0xaa64) -or ($arch -eq 'x64' -and $machine -ne 0x8664)) { throw "Unexpected architecture for $file" }
}
dart --packages=.dart_tool/package_config.json tool/ci/verify_aimux.dart $bundle
if ($LocalTerra) { return }
Compress-Archive -Path "$bundle/*" -DestinationPath "dist/Luma-Windows-$arch-portable.zip" -Force
$compiler = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
if (!(Test-Path $compiler)) {
    choco install innosetup -y --no-progress
}
if (!(Test-Path $compiler)) {
    $compiler = (Get-ChildItem "${env:ProgramFiles(x86)}\Inno Setup *\ISCC.exe","$env:ProgramFiles\Inno Setup *\ISCC.exe" -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
}
$version = ((Select-String -Path pubspec.yaml -Pattern '^version:').Line.Split(' ')[1]).Split('+')[0]
& $compiler "/DArch=$arch" "/DVersion=$version" "/DBundle=$((Resolve-Path $bundle).Path)" "/O$((Resolve-Path dist).Path)" tool/ci/windows.iss

