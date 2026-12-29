#!/usr/bin/env bash
set -euo pipefail
umask 077
key="$RUNNER_TEMP/luma.p12"
trap 'rm -f "$key"' EXIT
printf '%s' "$KEYSTORE_B64" | base64 --decode > "$key"
unset KEYSTORE_B64
tools="$ANDROID_HOME/build-tools/36.0.0"
apk="dist/Luma-Android-$ARCH.apk"
"$tools/apksigner" sign --ks "$key" --ks-key-alias luma --ks-pass env:STORE_PASSWORD --key-pass env:STORE_PASSWORD --v4-signing-enabled false --out "$apk" build/app/outputs/flutter-apk/app-release.apk
unset STORE_PASSWORD
"$tools/apksigner" verify --verbose --print-certs "$apk" | tee "$RUNNER_TEMP/cert.txt"
grep -q 98ce0cf158f0c0ae17b1b196822b133d049edfacc2724470b4b9bc924cdab86f "$RUNNER_TEMP/cert.txt"
"$tools/zipalign" -c -P 16 4 "$apk"
python3 - "$apk" "$ARCH" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as apk:
    libs={p for p in apk.namelist() if p.startswith('lib/') and p.endswith('.so')}
    assert all(apk.getinfo(p).compress_type == zipfile.ZIP_DEFLATED for p in libs), 'Uncompressed native library'
    assert libs=={'lib/'+sys.argv[2]+'/lib'+name+'.so' for name in ('app','flutter','aimux_dart','aimux_ffi','luma_core',
        'dartjni','flutter_soloud_plugin','onnxruntime','sherpa-onnx-c-api','sherpa-onnx-cxx-api')},libs
PY

