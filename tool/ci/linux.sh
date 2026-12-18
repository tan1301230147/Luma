#!/usr/bin/env bash
set -euo pipefail
if [[ "$ARCH" == x64 ]]; then
  cpu=x86_64; nfpmcpu=x86_64; deb=amd64
  nfpmsha=494554fc9105c0bcea5c5e8e6cb9b4ac155ff5b22f27501c9e9e8d8803ca1c15
else
  cpu=aarch64; nfpmcpu=arm64; deb=arm64
  nfpmsha=c8fbda66464c76d0dff238ac6edbca5d818c14b333a10611f7dd9a492b7cefde
fi
test "$(uname -m)" = "$cpu"
cargo build --locked --manifest-path core/Cargo.toml --release
flutter build linux --release --no-pub --build-number "$BUILD_NO"
bundle="build/linux/$ARCH/release/bundle"
cp core/target/release/libluma_core.so "$bundle/lib/"
cp LICENSE "$bundle/Luma-LICENSE"
ldd "$bundle/luma_agent"
xvfb-run -a bash -c '"$1" & p=$!; sleep 5; kill -0 "$p" && kill "$p"' _ "$bundle/luma_agent"
mkdir -p AppDir/usr/lib AppDir/usr/bin
cp -a "$bundle" AppDir/usr/lib/luma
ln -s ../lib/luma/luma_agent AppDir/usr/bin/luma
cp linux/luma.png AppDir/
cp tool/ci/luma.desktop AppDir/
desktop-file-validate AppDir/luma.desktop
ln -s luma.png AppDir/.DirIcon
cat > AppDir/AppRun <<'RUN'
#!/bin/sh
exec "$APPDIR/usr/lib/luma/luma_agent" "$@"
RUN
chmod +x AppDir/AppRun
# Resolve the published asset and its digest together as continuous assets rotate.
curl -fsSL --retry 4 https://api.github.com/repos/AppImage/type2-runtime/releases/tags/continuous > runtime.json
url=$(jq -er --arg n "runtime-$cpu" '.assets[]|select(.name==$n)|.browser_download_url' runtime.json)
digest=$(jq -er --arg n "runtime-$cpu" '.assets[]|select(.name==$n)|.digest|split(":")[1]' runtime.json)
curl -fsSL --retry 4 "$url" -o runtime
echo "$digest  runtime" | sha256sum -c -
image="dist/Luma-Linux-$ARCH.AppImage"
mksquashfs AppDir app.squashfs -noappend -all-root -comp gzip -no-progress
cat runtime app.squashfs > "$image"
chmod +x "$image"
"$image" --appimage-extract >/dev/null
test -x squashfs-root/usr/lib/luma/luma_agent
curl -fsSL --retry 4 "https://github.com/goreleaser/nfpm/releases/download/v2.49.2/nfpm_2.49.2_Linux_$nfpmcpu.tar.gz" -o nfpm.tar.gz
echo "$nfpmsha  nfpm.tar.gz" | sha256sum -c -
tar xzf nfpm.tar.gz nfpm
export DEB_ARCH="$deb"
export VERSION=$(awk '/^version:/{split($2,a,"+"); print a[1]}' pubspec.yaml)
for ext in deb rpm; do
  ./nfpm package --config tool/ci/nfpm.yml --packager "$ext" --target "dist/Luma-Linux-$ARCH.$ext"
done
dpkg-deb --info dist/*.deb
rpm -qip dist/*.rpm

