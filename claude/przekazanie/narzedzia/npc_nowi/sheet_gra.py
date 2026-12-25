import sys
from PIL import Image, ImageDraw, ImageFont
S = "/tmp/claude-1000/-home-bartevsz-echoes-of-astoria/b0166c66-c83b-46f9-90b3-bf1843d34197/scratchpad/npc_nowi/"
F = sys.argv[1]
names = {"torsten": "TORSTEN (stary dowódca, Martialis)", "haldor": "HALDOR (zielarz, Curvata)", "knut": "KNUT (drwal)"}
cols = [("twarz", "twarz, 0,8 m"), ("1m5", "1,5 m"), ("3m", "3 m"), ("8m", "8 m"), ("w2", "drugi wariant, 3 m")]
W, H = 480, 360
out = Image.new("RGB", (W * len(cols), (H + 34) * 3), (40, 34, 28))
d = ImageDraw.Draw(out)
for r, (k, label) in enumerate(names.items()):
    for c, (s, t) in enumerate(cols):
        im = Image.open(S + "gra/%s_%s.png" % (k, s)).convert("RGB").resize((W, H), Image.LANCZOS)
        out.paste(im, (c * W, r * (H + 34) + 34))
        d.text((c * W + 8, r * (H + 34) + 6), (label + ", " if c == 0 else "") + t, fill=(245, 232, 200), font=ImageFont.truetype(F, 18))
out.save(S + "trzy_w_grze.png")
