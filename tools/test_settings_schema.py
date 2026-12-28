"""Validate settings schema backwards compatibility, Debian version ordering, and repository metadata."""

from pathlib import Path
import plistlib
import re
import subprocess
import unittest


REPO = Path(__file__).resolve().parents[1]
TWEAK = REPO / "tweak"
RESOURCES = TWEAK / "prefs/Resources"

LEGACY_V011_KEYS = {
    "enabled": True,
    "globalCompat": True,
    "visualEffects": True,
    "classicSystemIcons": True,
    "thirdPartyDeGlass": True,
    "classicIconGeometry": True,
    "homeDock": True,
    "homeFolders": True,
    "homeSearchAndLibrary": True,
    "homeWidgetsAndClock": True,
    "classicAppZoom": True,
    "lockScreenClockAndActions": True,
    "lockScreenPasscode": True,
    "notificationsAndPlayer": True,
    "controlCenter": True,
    "posterEditor": True,
    "appPhone": True,
    "appCalculator": True,
    "appSafari": True,
    "appMusic": True,
    "legacyBlur": False,
    "debugLog": False,
}


class SchemaAndPackagingTests(unittest.TestCase):
    def test_preserves_all_22_legacy_keys_and_defaults(self):
        schema = plistlib.loads((RESOURCES / "Root.plist").read_bytes())
        by_key = {item["key"]: item["default"] for item in schema["items"] if "key" in item}
        for key, expected_default in LEGACY_V011_KEYS.items():
            with self.subTest(key=key):
                self.assertIn(key, by_key)
                self.assertEqual(by_key[key], expected_default)

    def test_new_compatibility_and_performance_keys_exist(self):
        schema = plistlib.loads((RESOURCES / "Root.plist").read_bytes())
        by_key = {item["key"]: item["default"] for item in schema["items"] if "key" in item}
        self.assertEqual(by_key["autoAdaptation"], True)
        self.assertEqual(by_key["safeModeEnabled"], True)
        self.assertEqual(by_key["followLowPowerMode"], True)
        self.assertEqual(by_key["adaptiveCacheBudget"], True)

    def test_every_button_action_implemented_in_both_panels(self):
        schema = plistlib.loads((RESOURCES / "Root.plist").read_bytes())
        actions = {item["action"] for item in schema["items"] if "action" in item}
        sp = (TWEAK / "SettingsPanel.m").read_text(encoding="utf-8")
        pl = (TWEAK / "prefs/AntiglassRootListController.m").read_text(encoding="utf-8")
        for action in actions:
            with self.subTest(action=action):
                self.assertIn(f'@"{action}"', sp)
                self.assertIn(f"- (void){action}", pl)

    def test_control_metadata_and_upgrade_version_ordering(self):
        control = (TWEAK / "control").read_text(encoding="utf-8")
        self.assertIn("Package: com.ios18spec.classicui\n", control)
        m = re.search(r"^Version:\s*(\S+)", control, re.MULTILINE)
        self.assertIsNotNone(m)
        version = m.group(1)
        if subprocess.run(["which", "dpkg"], capture_output=True).returncode == 0:
            res = subprocess.run(
                ["dpkg", "--compare-versions", version, "gt", "1:0.1.1~beta1+lang1"]
            )
            self.assertEqual(res.returncode, 0, f"Version {version} must sort newer than 1:0.1.1~beta1+lang1")

    def test_no_legacy_repo_name_in_primary_docs(self):
        for rel in ("README.md", "tweak/README.md"):
            text = (REPO / rel).read_text(encoding="utf-8")
            self.assertNotIn("ios18-ui-restoration-spec", text)


if __name__ == "__main__":
    unittest.main()
