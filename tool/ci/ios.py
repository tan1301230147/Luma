"""Write embedded framework metadata and validate the staged device app on macOS."""
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys

from downloads import release_version


def framework(folder):
    name = folder.stem
    metadata = dict(
        CFBundleExecutable=name, CFBundleName=name, CFBundlePackageType="FMWK",
        CFBundleIdentifier="dev.luma." + name.replace("_", "-"),
        CFBundleInfoDictionaryVersion="6.0", CFBundleShortVersionString="1.0",
        CFBundleVersion="1", MinimumOSVersion="15.0", CFBundleSupportedPlatforms=["iPhoneOS"],
    )
    (folder / "Info.plist").write_bytes(plistlib.dumps(metadata))


def check_metadata(app):
    version, number = release_version()
    info = plistlib.loads((app / "Info.plist").read_bytes())
    for key, expected in {
        "CFBundleExecutable": "Runner", "CFBundleShortVersionString": version,
        "CFBundleVersion": str(number), "CFBundleSupportedPlatforms": ["iPhoneOS"],
        "CFBundlePackageType": "APPL",
    }.items():
        if info.get(key) != expected:
            raise ValueError(f"Unexpected {key}: {info.get(key)}")
    for path in app.rglob("*"):
        if path.is_symlink() or path.name in {"embedded.mobileprovision", "_CodeSignature"}:
            raise ValueError(f"Unexpected content: {path}")


def output(*args):
    return subprocess.check_output(args, text=True, timeout=30)


def verify(app):
    check_metadata(app)
    for name, symbol in {
        "Runner": None, "Flutter": None, "App": None, "aimux_ffi": "_aimux_manifest_json",
        "aimux_dart": "_aimux_dart_token_new", "luma_core": "_luma_calculate",
    }.items():
        folder = app if name == "Runner" else app / "Frameworks" / f"{name}.framework"
        path = folder / name
        archs = output("lipo", "-archs", path).split()
        if not os.access(path, os.X_OK) or archs != ["arm64"]:
            raise ValueError(f"Invalid device binary: {path} {archs} {oct(path.stat().st_mode)}")
        build = output("xcrun", "vtool", "-show-build", path)
        if not re.search(r"^\s*(?:platform\s+IOS|cmd LC_VERSION_MIN_IPHONEOS)\s*$", build, re.MULTILINE):
            raise ValueError(f"Expected iOS device platform: {path} {build}")
        if symbol and symbol not in output("nm", "-gU", path).split():
            raise ValueError(f"Missing {symbol}")
        if subprocess.run(["codesign", "-d", path], capture_output=True, timeout=30).returncode == 0:
            raise ValueError(f"Unexpected signature: {path}")


if __name__ == "__main__":
    {"framework": framework, "verify": verify}[sys.argv[1]](Path(sys.argv[2]))
