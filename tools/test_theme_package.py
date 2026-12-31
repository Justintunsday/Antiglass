"""Host fixtures for the source tree and both unpacked DEBs. No live dpkg queries."""
import os
import plistlib
from pathlib import Path
import subprocess
import sys
import tempfile

tweak = Path(__file__).resolve().parents[1] / "tweak"
if len(sys.argv) == 4:
    control, resources = map(Path, sys.argv[1:3])
    arch = sys.argv[3]
    assert arch in ("iphoneos-arm64", "iphoneos-arm64e")
    assert f"Architecture: {arch}" in (control / "control").read_text().splitlines()
else:
    control = tweak / "layout" / "DEBIAN"
    resources = tweak / "prefs" / "Resources"
    arch = "source"

for script in ("postinst", "postrm"):
    content = (control / script).read_text()
    assert "IconsCache" not in content and "killall" not in content
    subprocess.run(["sh", "-n", str(control / script)], check=True)

schema = plistlib.loads((resources / "Root.plist").read_bytes())
switch, = [r for r in schema["items"] if r.get("key") == "preferSnowBoardIcons"]
assert switch["cell"] == "PSSwitchCell" and switch["default"] is False
assert switch["defaults"] == "com.ios18spec.classicui"
table = plistlib.loads((resources / "zh-Hans.lproj/Antiglass.strings").read_bytes())
assert "SnowBoard" in table[switch["label"]]
metadata = (tweak if arch == "source" else control) / "control"
depends = [line for line in metadata.read_text().splitlines() if line.startswith("Depends:")]
assert depends and all("snowboard" not in line.lower() for line in depends)

# Exercise only package hint selection, never the actual install or removal.
source = (control / "postinst").read_text()
probe = source[source.index("status=$(dpkg-query"):source.index("for ROOT in")]
case = source[source.index('    marker='):source.index("    esac") + len("    esac")]
assert "com.spark.snowboard" in probe
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    script = '''
mock_query() {
    [ "$3" = "com.spark.snowboard" ] || exit 2
    printf '%s' "$STATUS"
    return "$RESULT"
}
''' + probe.replace("dpkg-query", "mock_query") + case
    for prefix in ("", "/rootfs"):
        mount = str(root) + prefix
        marker = Path(mount) / "private/var/tmp/ios18spec.snowboard"
        marker.parent.mkdir(parents=True)
        for status, result, expected in [
            ("", 1, False), ("install ok installed", 0, True),
            ("", 127, True), ("unknown", 0, True), ("", 1, False),
            ("install ok unpacked", 0, True), ("deinstall ok config-files", 0, False),
        ]:
            env = dict(os.environ, ROOT=mount, STATUS=status, RESULT=str(result))
            subprocess.run(["sh", "-c", script], env=env, check=True)
            assert marker.is_dir() == expected, (prefix, status)
print(arch, "theme switch, localized resources, package scripts and install hint fixtures passed")
