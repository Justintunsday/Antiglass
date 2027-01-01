"""Keep both settings panels translatable and diagnostics in English."""

from pathlib import Path
import plistlib
import re
import unittest


TWEAK = Path(__file__).resolve().parents[1] / "tweak"
RESOURCES = TWEAK / "prefs/Resources"
HAN = re.compile(r"[\u3400-\u9fff]")


class SettingsLanguageTests(unittest.TestCase):
    def test_translation_coverage(self):
        schema = plistlib.loads((RESOURCES / "Root.plist").read_bytes())
        table = plistlib.loads((RESOURCES / "zh-Hans.lproj/Antiglass.strings").read_bytes())
        labels = {item["label"] for item in schema["items"]}
        labels.update(item["footerText"] for item in schema["items"] if "footerText" in item)
        for path in ("SettingsPanel.m", "prefs/AntiglassRootListController.m"):
            source = (TWEAK / path).read_text(encoding="utf-8")
            labels.update(re.findall(r'AGText\(@"([^"]+)"\)', source))
            # The compact panel uses inline items with the same shape as Root.plist.
            labels.update(re.findall(r'@"label"\s*:\s*@"([^"]+)"', source))
        labels.discard("AntiGlass")
        self.assertEqual(labels, set(table))
        for english, chinese in table.items():
            with self.subTest(label=english):
                self.assertRegex(english, "[A-Za-z]")
                self.assertNotRegex(english, HAN)
                self.assertRegex(chinese, HAN)

    def test_media_features_are_opt_in(self):
        schema = plistlib.loads((RESOURCES / "Root.plist").read_bytes())
        prefs = (TWEAK / "Prefs.h").read_text()
        for key in ("appPhotos", "appCamera"):
            with self.subTest(key=key):
                items = [item for item in schema["items"] if item.get("key") == key]
                self.assertEqual(len(items), 1)
                self.assertIs(items[0]["default"], False)
                self.assertEqual(items[0]["cell"], "PSSwitchCell")
                self.assertIn(f'IOS18PrefsBool(dict, @"{key}", NO)', prefs)
                self.assertNotIn("IOS18FeatApp" + key[3:], prefs.split("IOS18FeatDefaultMask =")[1].split(",")[0])

    def test_english_diagnostics(self):
        for path in TWEAK.rglob("*"):
            if path.suffix not in (".x", ".m", ".h"):
                continue
            source = path.read_text(encoding="utf-8")
            with self.subTest(path=path.name):
                # Chinese belongs in the translation table. Log messages must
                # never pass through the settings localization helper.
                self.assertNotRegex(source, r'"[^"\n]*[\u3400-\u9fff][^"\n]*"')
                self.assertNotRegex(source, r"IOS18(?:IS|Debug)Log\([^;]*\bAGText\(")


if __name__ == "__main__":
    unittest.main()
