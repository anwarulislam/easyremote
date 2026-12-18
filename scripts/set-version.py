"""Stamp EasyRemote release metadata without rewriting dependency or test versions."""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
number = r"(?:0|[1-9][0-9]*)"
version = rf"{number}\.{number}\.{number}"
if len(sys.argv) != 2 or not re.fullmatch("v?" + version, sys.argv[1]):
    raise SystemExit("Expected a tag such as v1.0.0 or 1.0.0")
value = sys.argv[1].lstrip("v")

def stamp(file, prefix, count=1):
    path = ROOT / file
    source = path.read_text(encoding="utf-8")
    revised, n = re.subn("(" + prefix + ")" + version, lambda m: m[1] + value, source)
    if n != count:
        raise SystemExit("Unexpected version fields in " + file)
    if source != revised:
        path.write_text(revised, encoding="utf-8")

stamp("macos/Packaging/Info.plist", r"<key>CFBundle(?:ShortVersionString|Version)</key>\s*<string>", 2)
stamp("site/index.html", r"<footer><span>EasyRemote ")
stamp("windows/CMakeLists.txt", r'set\((?:TAILREMOTE_VERSION|TV_NUMERIC_VERSION) "', 2)
for script in ["windows/build.ps1", "windows/release.ps1"]:
    stamp(script, r"\$Version='")
stamp("linux/CMakeLists.txt", r'set\(TAILREMOTE_VERSION "')
for source in ["linux/src/main.c", "linux/src/panel/tr_panel_state.h"]:
    stamp(source, r'#define TAILREMOTE_VERSION "')
stamp("linux/packaging/arch/PKGBUILD", r"pkgver=")
print("EasyRemote " + value)
