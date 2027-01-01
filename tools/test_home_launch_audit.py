"""Tiny synthetic Mach-O, with no copied Apple files."""
import struct
import unittest
from unittest.mock import patch

from home_launch_audit import PROFILES, Profile, audit


def fixture():
    header = struct.pack("<8I", 0xFEEDFACF, 0x0100000C, 2, 6, 2, 96, 0, 0)
    identity = struct.pack("<II16s", 0x1B, 24, bytes(16))
    text = struct.pack("<II16sQQQQ4I", 0x19, 72, b"__TEXT", 4096, 48, 128, 48, 0, 0, 0, 0)
    params = struct.pack("<5dII", 1.1, .30, .34, .016, 102, 0x52800022, 0x52800002)
    return header + identity + text + params


@patch.dict(PROFILES, {"00"*16: Profile("fixture", 4096, 4104, 4112, 4120, 4128, 4136, 4140)})
class LaunchAuditTests(unittest.TestCase):
    def test_read_flags_and_curve(self):
        result = audit(fixture())
        self.assertTrue(result["allowIconZoomFromMediumWidgets"])
        self.assertFalse(result["allowIconZoomFromLargeWidgets"])
        self.assertAlmostEqual(result["example"]["response"], .30)
        for y in (102, 844):
            self.assertAlmostEqual(audit(fixture(), y=y)["example"]["response"], .34)
        self.assertAlmostEqual(audit(fixture(), y=287.5)["example"]["response"], .31)

    def test_mismatched_or_incomplete_image(self):
        data = fixture()
        for bad in (data[:20], data[:-1], data[:40] + b"X" + data[41:],
                    data[:-4] + bytes(4), data[:36] + bytes(4) + data[40:]):
            with self.assertRaises(ValueError):
                audit(bad)

    def test_invalid_layout(self):
        for height, y in [(102, 0), (844, float("nan")), (844, -1), (844, 900)]:
            with self.assertRaises(ValueError):
                audit(fixture(), height, y)
