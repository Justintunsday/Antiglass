"""Synthetic fixtures only. No system resources required."""
from pathlib import Path
import plistlib
import struct
import tempfile
import unittest

from media_app_audit import audit, dependencies


def executable():
    path = b"/System/Library/PrivateFrameworks/CameraUI.framework/CameraUI\0"
    size = (24 + len(path) + 7) & ~7
    return (struct.pack("<8I", 0xFEEDFACF, 0x0100000C, 2, 2, 1, size, 0, 0)
            + struct.pack("<6I", 12, size, 24, 0, 0, 0) + path.ljust(size - 24, b"\0"))


class MediaAuditTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        for exe, bundle in (("Camera", "camera"), ("Photos", "mobileslideshow")):
            app = self.root / (exe + ".app")
            app.mkdir()
            (app / exe).write_bytes(executable())
            (app / "Info.plist").write_bytes(plistlib.dumps({
                "CFBundleExecutable": exe, "CFBundleIdentifier": "com.apple." + bundle,
            }, fmt=plistlib.FMT_BINARY))

    def test_bundle_and_exact_method(self):
        (self.root / "CameraUI").write_bytes(
            b"-[CAMUserPreferences classicModeSwitchingEnabled]\0"
            b"-[CAMViewfinderViewController isUsingExternalChrome]Extra\0")
        report = audit(self.root, self.root)
        self.assertEqual(report["Camera"]["directFrameworks"], ["CameraUI"])
        self.assertIsNone(report["Camera"]["multipleScenes"])
        symbols = report["methodSymbolStrings"]["CameraUI"]
        self.assertTrue(symbols["-[CAMUserPreferences classicModeSwitchingEnabled]"])
        self.assertFalse(symbols["-[CAMViewfinderViewController isUsingExternalChrome]"])

    def test_widget_host_and_input_version(self):
        with self.assertRaisesRegex(ValueError, "No recognized"):
            audit(self.root, self.root)
        (self.root / "SpringBoardHome").write_bytes(
            b"-[SBHIconManager widgetHostViewController:requestsLaunch:]\0"
            b"-[SBHIconManager iconTapped:modifierFlags:]\0")
        symbols = audit(self.root, self.root)["methodSymbolStrings"]["SpringBoardHome"]
        self.assertTrue(symbols["-[SBHIconManager widgetHostViewController:requestsLaunch:]"])
        self.assertTrue(symbols["-[SBHIconManager iconTapped:modifierFlags:]"])
        self.assertFalse(symbols["-[SBHIconManager iconTapped:]"])

    def test_older_photos_executable(self):
        photos = self.root / "Photos.app"
        legacy = self.root / "MobileSlideShow.app"
        photos.rename(legacy)
        (legacy / "Photos").rename(legacy / "MobileSlideShow")
        (legacy / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleExecutable": "MobileSlideShow", "CFBundleIdentifier": "com.apple.mobileslideshow",
        }))
        self.assertEqual(audit(self.root)["Photos"]["executable"], "MobileSlideShow")

    def test_placeholder_and_ambiguous_input(self):
        (self.root / "Camera.app/Camera").unlink()
        with self.assertRaisesRegex(ValueError, "AppPlaceholders"):
            audit(self.root)
        (self.root / "MobileSlideShow.app").mkdir()
        with self.assertRaisesRegex(ValueError, "one Photos"):
            audit(self.root)

    def test_wrong_executable(self):
        (self.root / "Photos.app/Info.plist").write_bytes(plistlib.dumps({
            "CFBundleExecutable": "../Camera.app/Camera",
            "CFBundleIdentifier": "com.apple.mobileslideshow",
        }))
        with self.assertRaisesRegex(ValueError, "Unexpected Photos"):
            audit(self.root)

    def test_reject_invalid_commands(self):
        binary = executable()
        for broken in (binary[:8], binary[:-4], binary[:36] + bytes(4) + binary[40:],
                       binary[:40] + bytes(4) + binary[44:]):
            with self.assertRaises(ValueError):
                dependencies(broken)
