#!/usr/bin/env python3
"""Draws the app icon in each accent colour, from design/icon. Usage: make-icons.py <Chrome>"""
import colorsys, json, pathlib, subprocess, sys, tempfile

root = pathlib.Path(__file__).resolve().parent.parent
assets = root / "ios/AirTV/Assets.xcassets"
colours = {"Teal": "#009688", "Blue": "#0088FF", "Indigo": "#6155F5", "Purple": "#CB30E0", "Pink": "#FF2D55", "Green": "#34C759", "Graphite": "#8E8E93"}


def shade(colour, change):
    """The colour, lighter or darker."""
    red, green, blue = (int(colour[i:i + 2], 16) / 255 for i in (1, 3, 5))
    hue, light, strength = colorsys.rgb_to_hls(red, green, blue)
    return "#" + "".join(f"{round(part * 255):02X}" for part in colorsys.hls_to_rgb(hue, min(max(light + change, 0), 1), strength))


contents = (assets / "AppIcon.appiconset/Contents.json").read_text()
for name, colour in colours.items():
    folder = assets / f"AppIcon-{name}.appiconset"
    folder.mkdir(exist_ok=True)
    (folder / "Contents.json").write_text(contents)
    # The amber of design/icon, and what takes its place.
    swaps = {"#FFBE3D": shade(colour, 0.06), "#F39A00": shade(colour, -0.06), "#FFC65A": shade(colour, 0.12), "#FFA914": colour, "#A86400": shade(colour, -0.2), "#F0EBE1": "#ECECF0"}
    for look in ("light", "dark", "tinted"):
        drawing = (root / f"design/icon/{look}.svg").read_text()
        for old, new in swaps.items():
            drawing = drawing.replace(old, new)
        with tempfile.TemporaryDirectory() as scratch:
            page = pathlib.Path(scratch) / "icon.html"
            page.write_text(f"<body style='margin:0'>{drawing}")
            subprocess.run([sys.argv[1], "--headless", "--no-sandbox", "--hide-scrollbars", "--window-size=1024,1024",
                            f"--screenshot={folder / f'{look}.png'}", page.as_uri()], check=True, capture_output=True)
    print(name)
