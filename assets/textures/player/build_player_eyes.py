"""Oczy i brwi Ekberta tą samą metodą co twarze mieszkańców (assets/textures/proc/faces.py): białko, tęczówka z
rysunkiem, źrenica, odblask, powieki, rzęsy, brwi z włosków. Rysunek w rzucie od przodu (FACE_BOX) jest
przenoszony na atlas UV2 głowy gracza jako nakładka RGBA (shaders/fpp_viewmodel_body.gdshader: face_tex).

Wejście: zrzut siatki głowy (JSON: "v" pozycje, "u" UV2, "i" indeksy) z player.glb.
Uruchomienie: python3 assets/textures/player/build_player_eyes.py <head.json>
"""
import json
import os
import sys

import numpy as np
from PIL import Image, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "proc"))
import face_layout as FL  # noqa: E402
import faces as F  # noqa: E402
import proctex as P  # noqa: E402

SIZE = 2048
SKIN = "#9a6c58"  # odcień powiek i fałdów (skóra gracza wokół oczu)
IRIS = "#55686f"  # szaroniebieskie
BROW = "#35261c"
OPEN = 0.96
SLANT = 0.0006


def paint(rng):
    """Zwraca (rgb, alfa) 1024x1024 w układzie FACE_BOX."""
    n = F.N
    rgb = np.zeros((n, n, 3)) + P.hex_rgb(SKIN)
    alpha = np.zeros((n, n))

    def over(mask, colour, k=1.0):
        nonlocal rgb, alpha
        a = np.clip(mask, 0, 1) * k
        out = a + alpha * (1 - a)
        colour = np.broadcast_to(colour, rgb.shape)
        rgb = (colour * a[..., None] + rgb * (alpha * (1 - a))[..., None]) / np.maximum(out, 1e-6)[..., None]
        alpha = out

    tone = P.hex_rgb(SKIN)
    iris = P.hex_rgb(IRIS)
    ex, ez = FL.EYE_X, FL.EYE_Z
    streak = P.noise(rng, 1.4, size=n)
    for s in (1, -1):
        inner, outer = (s * (ex - 0.0150), ez - 0.0008), (s * (ex + 0.0162), ez + 0.0004 + SLANT)
        top = 0.0055 * OPEN
        upper = [inner, (s * (ex - 0.006), ez + top * 0.85), (s * (ex + 0.002), ez + top), (s * (ex + 0.009), ez + top * 0.72), outer]
        lower = [outer, (s * (ex + 0.007), ez - top * 0.62), (s * (ex - 0.001), ez - top * 0.78), (s * (ex - 0.008), ez - top * 0.55), inner]
        # Skóra powiek pod okiem i nad nim (przykrywa dawną szparę), miękko wtopiona.
        over(F.soft(s * ex, ez + 0.0012, 0.0172, 0.0086, 4.0), tone, 0.80)
        white = F.poly(upper + lower[1:-1], 0.0003)
        over(white, np.array([0.66, 0.62, 0.59]), 0.97)
        over(white * F.soft(s * ex, ez, 0.016, 0.006) * np.clip(np.abs(F.XM - s * ex) / 0.014, 0, 1) ** 2, np.array([0.55, 0.36, 0.33]), 0.5)
        cx = s * (ex - 0.0008)
        d = np.hypot(F.XM - cx, F.ZM - ez)
        ir = P.step(0.0053, 0.0047, d) * white
        over(ir, iris)
        over(ir * np.clip(streak * 0.5, 0, 1) * P.step(0.0020, 0.0034, d), np.clip(iris * 1.55, 0, 1), 0.6)
        over(ir * np.clip(-streak * 0.5, 0, 1), iris * 0.6, 0.7)
        over(ir * P.step(0.0037, 0.0051, d), iris * 0.38, 0.92)
        over(P.step(0.0023, 0.0017, d) * white, np.array([0.025, 0.018, 0.016]))
        over(F.soft(cx - 0.0017, ez + 0.0018, 0.00075, 0.00075), np.array([0.93, 0.93, 0.91]), 0.9)
        over(white * P.step(ez - 0.001, ez + top, F.ZM), np.array([0.07, 0.04, 0.035]), 0.42)  # cień powieki
        over(F.stroke(upper, [0.0014, 0.0025, 0.0027, 0.0022, 0.0012], 0.00035), np.array([0.09, 0.055, 0.045]), 0.95)
        lashes = F.hairs(rng, F.stroke(upper[1:], [0.0012], 0.0), 90, 0.0022,
                         lambda x, z, s=s: (1.05 if s > 0 else np.pi - 1.05), 0.00028)
        over(lashes, np.array([0.08, 0.05, 0.04]), 0.8)
        over(F.stroke(lower, [0.0007, 0.0011, 0.0011, 0.0009, 0.0005], 0.0004), tone * 0.45, 0.85)
        over(F.stroke([(x, z + 0.0042) for x, z in upper], [0.0006, 0.0014, 0.0014, 0.0010, 0.0005], 0.0006), tone * 0.58, 0.75)
        # Brew: cień i włoski, jak u mieszkańców.
        line = F.mirror([(0.010, FL.BROW_Z - 0.0024), (0.024, FL.BROW_Z + 0.0005), (0.040, FL.BROW_Z + 0.0028),
                         (0.055, FL.BROW_Z - 0.0010)], s)
        thick = 0.0062
        m = F.stroke(line, [thick, thick * 1.05, thick * 0.8, thick * 0.3], 0.0009)
        brow = P.hex_rgb(BROW)
        over(m, brow * 0.85, 0.55)
        h = F.hairs(rng, m, 300, 0.0060, lambda x, z, s=s: (0.45 if s > 0 else np.pi - 0.45), 0.00042)
        over(h, brow, 0.95)
    return rgb, alpha


def bake(head, rgb, alpha):
    """Przenosi rysunek na atlas UV2: dla każdego teksela pozycja na siatce -> piksel rzutu od przodu."""
    v = np.array(head["v"], float)
    u = np.array(head["u"], float) * SIZE
    tri = np.array(head["i"], int).reshape(-1, 3)
    out = np.zeros((SIZE, SIZE, 4))
    done = np.zeros((SIZE, SIZE), bool)
    for t in tri:
        p = v[t]
        if p[:, 2].max() < 0.045 or p[:, 1].max() < 1.675 or p[:, 1].min() > 1.740 or np.abs(p[:, 0]).min() > 0.07:
            continue
        q = u[t]
        lo = np.maximum(np.floor(q.min(axis=0)).astype(int) - 1, 0)
        hi = np.minimum(np.ceil(q.max(axis=0)).astype(int) + 1, SIZE - 1)
        xs, ys = np.meshgrid(np.arange(lo[0], hi[0] + 1), np.arange(lo[1], hi[1] + 1))
        e0, e1 = q[1] - q[0], q[2] - q[0]
        den = e0[0] * e1[1] - e0[1] * e1[0]
        if abs(den) < 1e-9:
            continue
        dx, dy = xs + 0.5 - q[0, 0], ys + 0.5 - q[0, 1]
        b = (dx * e1[1] - dy * e1[0]) / den
        c = (e0[0] * dy - e0[1] * dx) / den
        inside = (b >= -0.01) & (c >= -0.01) & (b + c <= 1.01)
        if not inside.any():
            continue
        xs, ys, b, c = xs[inside], ys[inside], b[inside], c[inside]
        pos = p[0] + (p[1] - p[0]) * b[:, None] + (p[2] - p[0]) * c[:, None]
        px = np.clip((pos[:, 0] - F.X0) * F.PX - 0.5, 0, F.N - 1.001)
        py = np.clip((F.Z1 - pos[:, 1]) * F.PX - 0.5, 0, F.N - 1.001)
        ix, iy = px.astype(int), py.astype(int)
        fx, fy = (px - ix)[:, None], (py - iy)[:, None]
        img = np.dstack([rgb, alpha])
        val = (img[iy, ix] * (1 - fx) * (1 - fy) + img[iy, ix + 1] * fx * (1 - fy)
               + img[iy + 1, ix] * (1 - fx) * fy + img[iy + 1, ix + 1] * fx * fy)
        out[ys, xs] = val
        done[ys, xs] = True
    # Poszerzenie kolorów poza wyspy, żeby mipmapy nie łapały czerni.
    for _ in range(6):
        for shift, axis in ((1, 0), (-1, 0), (1, 1), (-1, 1)):
            fill = ~done & np.roll(done, shift, axis)
            out[fill] = np.roll(out, shift, axis)[fill]
            done |= fill
    return out


def main():
    with open(sys.argv[1], encoding="utf-8") as f:
        head = json.load(f)
    rgb, alpha = paint(np.random.default_rng(3107))
    out = bake(head, rgb, alpha)
    path = os.path.join(HERE, "player_head_eyes.png")
    Image.fromarray((np.clip(out, 0, 1) * 255 + 0.5).astype(np.uint8), "RGBA").save(path, optimize=True)
    preview = rgb * alpha[..., None] + P.hex_rgb(SKIN) * (1 - alpha[..., None])
    Image.fromarray((preview[380:640, 250:774] * 255).astype(np.uint8)).save(os.environ.get("PREVIEW", os.devnull), "PNG")
    if not os.path.exists(path + ".import"):
        with open(path + ".import", "w") as f:
            f.write('[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[params]\n\ncompress/mode=2\n'
                    'compress/high_quality=true\nmipmaps/generate=true\ndetect_3d/compress_to=0\n')
    print("piksele oczu:", int((out[..., 3] > 0.9).sum()))


if __name__ == "__main__":
    main()
