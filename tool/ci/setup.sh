#!/usr/bin/env bash
set -euo pipefail
sdk="$RUNNER_TEMP/flutter"
if [[ "$RUNNER_OS" == Windows ]]; then
  sdk="$(cygpath -u "$RUNNER_TEMP")/flutter"
  # Keep native plugin symlink targets on the same volume as the checkout.
  PUB_CACHE="$(cygpath -w "$RUNNER_TEMP/pub-cache")"
  export PUB_CACHE
  echo "PUB_CACHE=$PUB_CACHE" >> "$GITHUB_ENV"
  git config --global core.longpaths true
fi
git clone --depth 1 --branch 3.50.3 https://github.com/flutter/flutter.git "$sdk"
test "$(git -C "$sdk" rev-parse HEAD)" = 493b58a7f990b9f69491a0116208c713946ece77
export PATH="$sdk/bin:$HOME/.cargo/bin:$PATH"
if [[ "$RUNNER_OS" == Windows ]]; then
  cygpath -w "$sdk/bin" >> "$GITHUB_PATH"
  cygpath -w "$HOME/.cargo/bin" >> "$GITHUB_PATH"
else
  echo "$sdk/bin" >> "$GITHUB_PATH"
  echo "$HOME/.cargo/bin" >> "$GITHUB_PATH"
fi
if [[ "$RUNNER_OS" == Windows && "$ARCH" == arm64 ]]; then
  export FLUTTER_HOST_ARCH=arm64
  echo FLUTTER_HOST_ARCH=arm64 >> "$GITHUB_ENV"
fi
if ! command -v rustup >/dev/null; then
  if [[ "$RUNNER_OS" == Windows ]]; then
    curl -fsSL --retry 3 "https://static.rust-lang.org/rustup/dist/aarch64-pc-windows-msvc/rustup-init.exe" -o rustup-init.exe
    ./rustup-init.exe -y --profile minimal
  else
    curl -fsSL --retry 3 https://sh.rustup.rs | sh -s -- -y --profile minimal
  fi
fi
rustup toolchain install stable --profile minimal
rustup default stable
rustc -vV
if [[ "$RUNNER_OS" == Windows ]]; then
  flutter.bat --version
  flutter.bat pub get --enforce-lockfile
else
  flutter --version
  flutter pub get --enforce-lockfile
fi
echo "BUILD_NO=$((100 + GITHUB_RUN_NUMBER))" >> "$GITHUB_ENV"
mkdir -p dist

