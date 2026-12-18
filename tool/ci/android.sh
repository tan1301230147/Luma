#!/usr/bin/env bash
set -euo pipefail
export LUMA_ABI="$ARCH"
case "$ARCH" in
  arm64-v8a) target=aarch64-linux-android; clang=$target; platform=android-arm64; sha=5a8291f8bc8ccb7b9b43ca9b26f86f9d255585d3fd47069674af741c7ea1be6c ;;
  armeabi-v7a) target=armv7-linux-androideabi; clang=armv7a-linux-androideabi; platform=android-arm; sha=967c07ff5219cc7d6249d2f31dfa2e579c0ce2167e24f9e2d4df3da7512be793 ;;
  x86_64) target=x86_64-linux-android; clang=$target; platform=android-x64; sha=93bb7f0d5d0ebbdbbee5e7164dc125e98611b0591b93159779818b5e6040d486 ;;
  *) exit 1 ;;
esac
# Hosted runners install Android command-line tools outside the default PATH.
export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:?Android SDK not found}}"
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
sdkmanager --sdk_root="$ANDROID_HOME" "ndk;28.2.13676358" "cmake;3.22.1" "platforms;android-36" "build-tools;36.0.0"
rustup target add "$target"
export "CARGO_TARGET_$(echo "$target" | tr 'a-z-' 'A-Z_')_LINKER=$ANDROID_HOME/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/bin/${clang}24-clang"
cargo build --manifest-path core/Cargo.toml --locked --release --target "$target"
dest="android/app/src/main/jniLibs/$ARCH"
mkdir -p "$dest"
cp "core/target/$target/release/libluma_core.so" "$dest/"
curl -fsSL --retry 4 "https://github.com/arcships/aimux/releases/download/v0.8.1/libaimux_ffi-android-$ARCH.so" -o "$dest/libaimux_ffi.so"
echo "$sha  $dest/libaimux_ffi.so" | sha256sum -c -
if [[ "$ARCH" == arm64-v8a ]]; then
  # Flutter tests load the host cdylib. The APK uses the cross-compiled one above.
  cargo build --locked --manifest-path core/Cargo.toml
  cargo test --locked --manifest-path core/Cargo.toml
  dart analyze
  flutter test --no-pub
fi
chmod +x android/gradlew
flutter build apk --no-pub --release --target-platform "$platform" --build-number "$BUILD_NO"

