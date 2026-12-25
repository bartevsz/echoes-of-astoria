import sys
sys.dont_write_bytecode = True
sys.path.insert(0, "/home/bartevsz/echoes-of-astoria/assets/textures/proc")
import heraldry as H
from PIL import Image
out = Image.new("RGB", (2400, 800), (60, 60, 60))
for i, v in enumerate(["curvata", "dimidiatio", "aquilinus"]):
    bg = Image.new("RGBA", (800, 800), H.FIELDS[v][0] + (255,))
    bg.paste(Image.new("RGBA", (400, 800), H.FIELDS[v][1] + (255,)), (400, 0))
    bg.alpha_composite(H.draw(v).resize((800, 800), Image.LANCZOS))
    out.paste(bg.convert("RGB"), (i * 800, 0))
out.save("/tmp/claude-1000/-home-bartevsz-echoes-of-astoria/b0166c66-c83b-46f9-90b3-bf1843d34197/scratchpad/npc_nowi/zoom.png")
