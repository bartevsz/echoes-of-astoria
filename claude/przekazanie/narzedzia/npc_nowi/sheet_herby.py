import sys
sys.dont_write_bytecode = True
sys.path.insert(0, "/home/bartevsz/echoes-of-astoria/assets/textures/proc")
import heraldry as H
from PIL import Image, ImageDraw, ImageFont
S = "/tmp/claude-1000/-home-bartevsz-echoes-of-astoria/b0166c66-c83b-46f9-90b3-bf1843d34197/scratchpad/npc_nowi/"


def tile(v, comp, size):
    bg = Image.new("RGBA", (size, size), H.FIELDS[v][0] + (255,))
    ImageDraw.Draw(bg).rectangle([size // 2, 0, size, size], fill=H.FIELDS[v][1] + (255,))
    e = H.draw(v, False, comp).resize((int(size * 0.94),) * 2, Image.LANCZOS)
    bg.alpha_composite(e, (int(size * 0.03),) * 2)
    return bg.convert("RGB")


order = ["dimidiatio", "aquilinus", "martialis", "curvata", "ascendens", "radialis"]
sheet = Image.new("RGB", (6 * 420, 40 + 520 + 760 + 40 + 2 * 300 + 120), (92, 84, 74))
d = ImageDraw.Draw(sheet)


def text(x, y, t, size=22):
    d.text((x, y), t, fill=(250, 240, 210), font=ImageFont.truetype("/usr/share/fonts/noto/NotoSans-Regular.ttf", size))


for i, v in enumerate(order):
    text(i * 420 + 20, 8, v.upper() + ("  (nowy %s)" % "ABC"[H.CHOSEN[v]] if v in H.CHOSEN else "  (kształt bez zmian)"), 20)
    for kind, y in (("shield", 40), ("banner", 560)):
        im = Image.open(S + "r_%s_%s.png" % (kind, v)).convert("RGBA")
        sheet.paste(im, (i * 420, y), im)
text(20, 1330, "Odrzucone kompozycje (do wyboru zamiast wybranej):")
for col, v in enumerate(order[:3]):
    for row, k in enumerate(k for k in range(3) if k != H.CHOSEN[v]):
        sheet.paste(tile(v, k, 290), (col * 420 + 65, 1370 + row * 300))
        text(col * 420 + 8, 1380 + row * 300, "ABC"[k], 30)
text(3 * 420 + 30, 1380, "Wielkość znaku z ok. 8 m (~52 px):")
for i, v in enumerate(order):
    sheet.paste(tile(v, None, 56), (3 * 420 + 30 + i * 70, 1425))
sheet.save(S + "herby_v2.png")
