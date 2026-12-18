#!/usr/bin/env bash
set -euo pipefail
if [[ "$ARCH" == x64 ]]; then cpu=x86_64; target=x86_64-apple-darwin; else cpu=arm64; target=aarch64-apple-darwin; fi
rustup target add "$target"
cargo build --locked --release --manifest-path core/Cargo.toml --target "$target"
flutter build macos --release --no-pub --build-number "$BUILD_NO"
app=build/macos/Build/Products/Release/Luma.app
cp "core/target/$target/release/libluma_core.dylib" "$app/Contents/Frameworks/"
cp build/aimux/libaimux_{ffi,dart}.dylib "$app/Contents/Frameworks/"
cp vendor/aimux/LICENSE "$app/Contents/Resources/AIMux-LICENSE"
cp LICENSE "$app/Contents/Resources/Luma-LICENSE"
for path in "$app/Contents/MacOS/Luma" "$app/Contents/Frameworks/libluma_core.dylib" \
    "$app/Contents/Frameworks"/libaimux_{ffi,dart}.dylib \
    "$app/Contents/Frameworks/App.framework/App" "$app/Contents/Frameworks/FlutterMacOS.framework/FlutterMacOS"; do
  path=$(realpath "$path")
  lipo "$path" -verify_arch "$cpu"
  if [[ "$(lipo "$path" -archs)" == *" "* ]]; then
    lipo "$path" -thin "$cpu" -output "$path.thin"
    chmod +x "$path.thin"
    mv "$path.thin" "$path"
  fi
  test "$(lipo "$path" -archs)" = "$cpu"
done
for path in "$app"/Contents/Frameworks/*.framework "$app"/Contents/Frameworks/*.dylib; do
  codesign -f -s - "$path"
done
codesign -f -s - --entitlements macos/Runner/Release.entitlements "$app"
codesign --verify --deep --strict "$app"
dart --packages=.dart_tool/package_config.json tool/ci/verify_aimux.dart "$app/Contents/Frameworks"
mkdir disk
cp -R "$app" disk/
ln -s /Applications disk/Applications
hdiutil create -volname Luma -srcfolder disk -format UDZO "dist/Luma-macOS-$ARCH.dmg"
hdiutil verify "dist/Luma-macOS-$ARCH.dmg"

