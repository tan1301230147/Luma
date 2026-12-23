#!/usr/bin/env bash
set -euo pipefail
export IPHONEOS_DEPLOYMENT_TARGET=15.0
tmp=$(mktemp -d "${RUNNER_TEMP:-$TMPDIR}/luma-ios.XXXXXX")
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
target=aarch64-apple-ios
rustup target add "$target"
RUSTFLAGS="-C link-arg=-Wl,-headerpad_max_install_names" cargo build --locked --release --manifest-path core/Cargo.toml --target "$target"
curl -fsSL --retry 4 --retry-all-errors --max-time 180 \
  https://github.com/arcships/aimux/releases/download/v0.8.1/aimux_ffi.xcframework.zip -o "$tmp/sdk.zip"
echo "dbdf6e28f1ea30d86ce533dc4682b3154634200de8cb7974132afec918ec185b  $tmp/sdk.zip" | shasum -a 256 -c -
unzip -q "$tmp/sdk.zip" 'aimux_ffi.xcframework/ios-arm64/*' -d "$tmp"
flutter build ios --release --no-codesign --no-pub --build-number "$BUILD_NO"
app="$tmp/Payload/Runner.app"
mkdir -p "$tmp/Payload" dist
# Prebuilt frameworks can retain stale signature metadata.
mkdir "$app"
rsync -a --exclude='_CodeSignature' build/ios/iphoneos/Runner.app/ "$app/"
fw="$app/Frameworks"
cp "$tmp/aimux_ffi.xcframework/ios-arm64/aimux_ffi.framework/aimux_ffi" "$tmp/aimux_ffi"
cp "core/target/$target/release/libluma_core.dylib" "$tmp/luma_core"
xcrun --sdk iphoneos clang -isysroot "$sdk" -target arm64-apple-ios15.0 -O2 \
  -dynamiclib -Wl,-headerpad_max_install_names -fvisibility=hidden vendor/aimux/native/aimux_dart.c -o "$tmp/aimux_dart"
for name in aimux_ffi aimux_dart luma_core; do
  folder="$fw/$name.framework"
  mkdir "$folder"
  cp "$tmp/$name" "$folder/$name"
  chmod 755 "$folder/$name"
  install_name_tool -id "@rpath/$name.framework/$name" "$folder/$name"
  python3 tool/ci/ios.py framework "$folder"
done
cp vendor/aimux/LICENSE "$app/AIMux-LICENSE"
cp LICENSE "$app/Luma-LICENSE"
# Xcode may ad-hoc sign nested frameworks even for an unsigned device build.
for folder in "$app" "$fw"/*.framework; do
  binary="$folder/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$folder/Info.plist")"
  chmod 755 "$binary"
  echo "$binary: $(lipo -archs "$binary")"
  if codesign -d "$binary" 2>/dev/null; then codesign --remove-signature "$binary"; fi
  chmod 755 "$binary"
done
python3 tool/ci/ios.py verify "$app"
out="$PWD/dist/Luma-iOS-arm64-unsigned.ipa"
test ! -e "$out"
(cd "$tmp" && zip -qry "$out" Payload)
unzip -tq "$out"
