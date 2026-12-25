import json, sys, subprocess
from PIL import Image, ImageDraw, ImageFont
S = "/tmp/claude-1000/-home-bartevsz-echoes-of-astoria/b0166c66-c83b-46f9-90b3-bf1843d34197/scratchpad/npc_nowi/"
D = json.load(open("/home/bartevsz/echoes-of-astoria/data/npc_villagers.json"))["folk"]
F = subprocess.check_output(["fc-match", "-f", "%{file}", "DejaVu Sans"]).decode()
ids = sys.argv[1].split(",")
# (ujęcie, wycinek z 1200x900, szerokość kafla)
cols = [("twarz", (330, 130, 870, 720), 440), ("1m5", (300, 80, 900, 900), 351), ("3m", (400, 250, 800, 750), 384),
        ("8m", (480, 320, 720, 620), 384), ("w2", (330, 150, 870, 870), 360), ("tyl", (330, 150, 870, 870), 360)]
H = 480
out = Image.new("RGB", (sum(c[2] for c in cols), (H + 34) * len(ids)), (40, 34, 28))
d = ImageDraw.Draw(out)
titles = {"twarz": "0,8 m", "1m5": "1,5 m", "3m": "3 m", "8m": "8 m", "w2": "wariant 2, 2 m", "tyl": "tył, 2 m"}
for r, k in enumerate(ids):
    x = 0
    for s, box, w in cols:
        im = Image.open(S + "gra/%s_%s.png" % (k, s)).convert("RGB").crop(box).resize((w, H), Image.LANCZOS)
        out.paste(im, (x, r * (H + 34) + 34))
        label = titles[s] if x else "%s (%s), %s" % (D[k]["name"], D[k]["role"], titles[s])
        d.text((x + 8, r * (H + 34) + 6), label, fill=(245, 232, 200), font=ImageFont.truetype(F, 18))
        x += w
out.save(S + "partia_%s.png" % "_".join(ids))
