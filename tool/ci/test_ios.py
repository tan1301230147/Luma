"""Check the unsigned device bundle contract without Xcode or signing credentials."""
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch

import ios


class IosTest(unittest.TestCase):
    def setUp(self):
        self.app = Path(self.enterContext(tempfile.TemporaryDirectory())) / "Runner.app"
        self.app.mkdir()
        self.enterContext(patch.object(ios, "release_version", return_value=("0.3.0", 114)))
        self.info = dict(CFBundleExecutable="Runner", CFBundleShortVersionString="0.3.0",
                         CFBundleVersion="114", CFBundleSupportedPlatforms=["iPhoneOS"],
                         CFBundlePackageType="APPL")
        self.save()

    def save(self, **changes):
        (self.app / "Info.plist").write_bytes(plistlib.dumps(self.info | changes))

    def test_only_current_device_build(self):
        ios.check_metadata(self.app)
        for changes in (dict(CFBundleSupportedPlatforms=["iPhoneSimulator"]),
                        dict(CFBundleVersion="113"), dict(CFBundleShortVersionString="0.2.3")):
            self.save(**changes)
            with self.assertRaises(ValueError):
                ios.check_metadata(self.app)

    def test_reject_provisioning_and_nested_signatures(self):
        for name in ("embedded.mobileprovision", "Frameworks/App.framework/_CodeSignature"):
            path = self.app / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.touch()
            with self.assertRaises(ValueError):
                ios.check_metadata(self.app)
            path.unlink()

    def test_framework_identity(self):
        folder = self.app / "aimux_ffi.framework"
        folder.mkdir()
        ios.framework(folder)
        metadata = plistlib.loads((folder / "Info.plist").read_bytes())
        self.assertEqual(metadata["CFBundleExecutable"], "aimux_ffi")
        self.assertEqual(metadata["CFBundleIdentifier"], "dev.luma.aimux-ffi")
        self.assertEqual(metadata["CFBundlePackageType"], "FMWK")
