#!/usr/bin/env python3
# Tile simulator screenshots side by side: sheet.py out.png a.png b.png …
import sys
from PIL import Image
out, paths = sys.argv[1], sys.argv[2:]
W = 430
ims = [Image.open(p).convert('RGB') for p in paths]
ims = [im.resize((W, int(im.height * W / im.width))) for im in ims]
sheet = Image.new('RGB', (W * len(ims) + 8 * (len(ims) - 1), max(i.height for i in ims)), 'white')
x = 0
for im in ims:
    sheet.paste(im, (x, 0)); x += W + 8
sheet.save(out)
