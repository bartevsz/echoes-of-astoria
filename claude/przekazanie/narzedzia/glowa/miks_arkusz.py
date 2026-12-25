import sys
from PIL import Image, ImageDraw, ImageFont
d = sys.argv[1]
rows = [("jego", "JEGO (przed zmiana) 100/0"), ("m65", "MIKS 65 jego / 35 nowa"), ("m50", "MIKS 50 / 50 (w grze)"),
        ("m35", "MIKS 35 jego / 65 nowa"), ("nowa", "NOWA 0/100 (z jego kapturem)")]
cols = [("przod", "przod"), ("skos", "3/4"), ("bok", "bok"), ("paszcza", "otwarta paszcza")]
C, R = 520, 440
sheet = Image.new("RGB", (C * 4, R * 5), (0, 0, 0))
font = ImageFont.truetype("/usr/share/fonts/noto/NotoSans-Bold.ttf", 17)
dr = ImageDraw.Draw(sheet)
for j, (k, name) in enumerate(rows):
    for i, (c, cn) in enumerate(cols):
        x, y = map(int, open(f"{d}/{k}_{c}.txt").read().split())
        im = Image.open(f"{d}/{k}_{c}.png").crop((x - C // 2, y - R // 2, x + C // 2, y + R // 2))
        sheet.paste(im, (i * C, j * R))
        dr.rectangle((i * C, j * R, i * C + 410, j * R + 26), fill=(0, 0, 0))
        dr.text((i * C + 6, j * R + 3), f"{name}: {cn}", font=font, fill=(255, 235, 60))
sheet.save(d + ".png")
