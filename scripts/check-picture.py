"""Fails if the player area of a simulator screenshot is a single colour, which means no picture was drawn."""
import struct
import sys

data = open(sys.argv[1], "rb").read()
start = struct.unpack_from("<I", data, 10)[0]
width, height = struct.unpack_from("<ii", data, 18)
size = struct.unpack_from("<H", data, 28)[0] // 8
row = (width * size + 3) // 4 * 4
colours = set()
# The video fills the middle of the screen. Rows are stored from the bottom unless the height is negative.
for step in range(40):
    y = int(abs(height) * (0.42 + 0.16 * step / 40))
    line = y if height < 0 else height - 1 - y
    for part in range(40):
        x = int(width * (0.1 + 0.8 * part / 40))
        at = start + line * row + x * size
        colours.add(tuple(value // 32 for value in data[at:at + 3]))
print(f"{len(colours)} different colours in the player area")
sys.exit(len(colours) < 3)
