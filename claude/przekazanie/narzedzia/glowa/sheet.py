import sys, os, glob
from PIL import Image, ImageDraw
files = sys.argv[3:]
cols = int(sys.argv[2])
W, H = 480, 270
s = Image.new('RGB', (W * cols, H * ((len(files) + cols - 1) // cols)))
d = ImageDraw.Draw(s)
for i, f in enumerate(files):
    x, y = (i % cols) * W, (i // cols) * H
    s.paste(Image.open(f).convert('RGB').resize((W, H)), (x, y))
    name = os.path.basename(os.path.dirname(f)) + ' ' + os.path.basename(f)[:-4]
    d.rectangle([x, y, x + 8 + 6 * len(name), y + 14], fill=(0, 0, 0))
    d.text((x + 4, y + 2), name, fill=(255, 255, 0))
s.save(sys.argv[1])
