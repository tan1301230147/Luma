#!/usr/bin/env bash
# Stage only the two native libraries. Keep temporary sources outside the checkout.
set -euo pipefail
version=0.8.1
commit=edbc075bcf88dd0fed25d0784368961c33c054ce
dest=${1:-build/aimux}
tmp=$RUNNER_TEMP
prefix=lib
suffix=so
bridge_options=(-DCMAKE_BUILD_TYPE=Release)
case "$PLATFORM" in
  linux) ;;
  macos)
    suffix=dylib
    export MACOSX_DEPLOYMENT_TARGET=12.0
    ;;
  windows)
    tmp=$(cygpath -u "$tmp")
    prefix=''
    suffix=dll
    if [[ "$ARCH" == arm64 ]]; then bridge_options+=(-A ARM64); else bridge_options+=(-A x64); fi
    ;;
  *) echo "Unknown AIMux platform: $PLATFORM" >&2; exit 1 ;;
esac

ffi="${prefix}aimux_ffi.$suffix"
bridge="${prefix}aimux_dart.$suffix"
mkdir -p "$dest"
sha=''
case "$PLATFORM-$ARCH" in
  linux-x64)     sha=78f216027575956d55563b1cc576e59cb8d2bf537328c66aaa34a255bd1ec42c ;;
  macos-arm64)   sha=284b69497437d69395ad8056ec0f1e3ab73f65e4b8ef0e5c6687917521b1333a ;;
  windows-x64)   sha=305244c5a7fc4ed0dfed2fd07c6c2339080b3c1ce3a58c89879d43cfa2c2c7cd ;;
  linux-arm64)   target=aarch64-unknown-linux-gnu ;;
  macos-x64)     target=x86_64-apple-darwin ;;
  windows-arm64) target=aarch64-pc-windows-msvc ;;
  *) echo "Unknown AIMux architecture: $ARCH" >&2; exit 1 ;;
esac

if [[ -n "$sha" ]]; then
  asset="${prefix}aimux_ffi-$PLATFORM-$ARCH.$suffix"
  curl -fsSL --retry 4 --retry-all-errors --max-time 180 \
    "https://github.com/arcships/aimux/releases/download/v$version/$asset" -o "$dest/$ffi"
  if [[ "$PLATFORM" == macos ]]; then
    echo "$sha  $dest/$ffi" | shasum -a 256 -c -
  else
    echo "$sha  $dest/$ffi" | sha256sum -c -
  fi
else
  # v0.8.1 publishes three desktop shared libraries and omits Cargo.lock.
  # Build the other three from the exact release commit and our reviewed lock.
  src="$tmp/aimux-src"
  git clone --depth 1 --branch "v$version" https://github.com/arcships/aimux.git "$src"
  test "$(git -C "$src" rev-parse HEAD)" = "$commit"
  cp tool/ci/aimux.lock "$src/Cargo.lock"
  rustup target add "$target"
  (cd "$src" && cargo build --locked --release -p aimux-ffi --target "$target")
  cp "$src/target/$target/release/$ffi" "$dest/$ffi"
fi

# Build the matching C bridge independently, including its Windows exports.
build="$tmp/aimux-bridge"
cmake -S vendor/aimux/native -B "$build" "${bridge_options[@]}"
cmake --build "$build" --config Release --target aimux_dart
if [[ "$PLATFORM" == windows ]]; then build="$build/Release"; fi
cp "$build/$bridge" "$dest/$bridge"
test -s "$dest/$ffi"
test -s "$dest/$bridge"
