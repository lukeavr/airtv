#!/usr/bin/env python3
"""Finds symbols in the prepared code that iPadOS 16 does not have. It needs a Mac, whose own list says which year each symbol came in."""
import plistlib
import re
import sys
from pathlib import Path

LIST = Path("/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/name_availability.plist")
names = plistlib.loads(LIST.read_bytes())
years = {year: tuple(int(part) for part in found["iOS"].split(".")) for year, found in names["year_to_release"].items()}
missing = {}
for path in (Path(__file__).resolve().parent / "build" / "AirTV").rglob("*.swift"):
    for text in re.findall(r'"([a-z0-9]+(?:\.[a-z0-9]+)*)"', path.read_text()):
        if text in names["symbols"] and years[names["symbols"][text]] > (16, 6):
            missing.setdefault(text, set()).add(path.name)
for text, files in sorted(missing.items()):
    print(f"error: {text} is not in iPadOS 16: {', '.join(sorted(files))}")
sys.exit(1 if missing else 0)
