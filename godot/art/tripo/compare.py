"""Stack old/new filmstrips row by row: python3 compare.py old.png new.png out.png cell"""
import sys
from PIL import Image
a, b = Image.open(sys.argv[1]), Image.open(sys.argv[2]); cell = int(sys.argv[4])
rows = a.height // cell
out = Image.new("RGB", (max(a.width, b.width), rows * 2 * cell))
for r in range(rows):
    out.paste(a.crop((0, r * cell, a.width, (r + 1) * cell)), (0, 2 * r * cell))
    out.paste(b.crop((0, r * cell, b.width, (r + 1) * cell)), (0, (2 * r + 1) * cell))
out.save(sys.argv[3])
