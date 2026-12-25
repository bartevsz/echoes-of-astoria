#!/usr/bin/env python3
"""Atlas tarcz i chorągwi „Ala Solus” (jeden materiał na wszystkie odmiany) i sceny rekwizytów.

Układ atlasu 2048 x 2048 (piksele): tarcze 3 x 2 po 512 x 600, pod nimi chorągwie 6 x 256 x 600, po prawej
drewno od tyłu, żelazo, skóra, drzewce i mosiądz; na dole płótno sznura. Stałe UV powtarza
assets/blender/generate_heraldry.py. Uruchomienie: python3 assets/textures/heraldry/build_heraldry.py
"""
import os
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "proc"))
import heraldry as H  # noqa: E402
import proctex as P  # noqa: E402

N = 2048
albedo = np.zeros((N, N, 3))
height = np.zeros((N, N))
rough = np.ones((N, N)) * 0.8
metal = np.zeros((N, N))


def crop(a, w, h):
    return a[:h, :w]


def noise(rng, s, sy=None, w=512, h=600):
    return crop(P.noise(rng, s, sy, size=1024), w, h)


def fbm(rng, base, octaves=4, w=512, h=600):
    return crop(P.fbm(rng, base, octaves, 1024), w, h)


def planks(rng, w, h, count, base=(0.36, 0.25, 0.16)):
    """Deski: słoje, szczeliny między deskami, sęki. Zwraca (rgb, wysokość)."""
    pw = w / count
    xx = np.tile(np.arange(w)[None, :], (h, 1)).astype(float)
    idx = (xx // pw).astype(int)
    grain = noise(rng, 1.0, 34.0, w, h) * 0.6 + noise(rng, 3.0, 60.0, w, h) * 0.4
    tone = 1.0 + 0.16 * grain + rng.uniform(-0.12, 0.12, count + 1)[idx]
    gap = np.clip(1.0 - np.abs((xx % pw) - 0.0) / 3.0, 0, 1) + np.clip(1.0 - np.abs((xx % pw) - pw) / 3.0, 0, 1)
    rgb = np.asarray(base)[None, None, :] * tone[..., None] * (1.0 - 0.65 * np.clip(gap, 0, 1))[..., None]
    z = grain * 0.45 - np.clip(gap, 0, 1) * 5.0
    return np.clip(rgb, 0, 1), z


def peel(rng, w, h, amount):
    """Maska odprysków: ostre płaty, częściej przy brzegach i wzdłuż słojów."""
    n = fbm(rng, 60, 5, w, h) * 0.75 + noise(rng, 2.0, 16.0, w, h) * 0.55 + noise(rng, 1.4, None, w, h) * 0.18
    xx, yy = np.meshgrid(np.arange(w) / w, np.arange(h) / h)
    edge = np.clip(1.0 - np.minimum(np.minimum(xx, 1 - xx) * 6.0, np.minimum(yy, 1 - yy) * 7.0), 0, 1)
    n = n + edge * 1.0
    thr = np.quantile(n, 1.0 - amount)
    return P.step(thr - 0.06, thr + 0.06, n)


def put(x, y, rgb, z, r, m=0.0):
    h, w = rgb.shape[:2]
    albedo[y:y + h, x:x + w] = rgb
    height[y:y + h, x:x + w] = z
    rough[y:y + h, x:x + w] = r
    metal[y:y + h, x:x + w] = m


def emblem_in(variant, w, h, side, cy, banner):
    """Znak w komórce: kwadrat `side` px o środku (w/2, cy)."""
    e = H.emblem(variant, side, banner)
    out = np.zeros((h, w, 4))
    x0, y0 = w // 2 - side // 2, cy - side // 2
    sx0, sy0 = max(0, -x0), max(0, -y0)
    sx1, sy1 = min(side, w - x0), min(side, h - y0)
    out[y0 + sy0:y0 + sy1, x0 + sx0:x0 + sx1] = e[sy0:sy1, sx0:sx1]
    return out


def banner_emblem(variant, w, h, share=0.78, top=62, tallest=300):
    """Znak na chorągwi: liczona jest widoczna sylwetka, nie kwadrat, więc zajmuje `share` szerokości płótna."""
    big = H.emblem(variant, 1024, variant == "ascendens")
    ys, xs = np.nonzero(big[..., 3] > 0.5)
    x0, x1, y0, y1 = xs.min(), xs.max() + 1, ys.min(), ys.max() + 1
    if variant == "dimidiatio":  # oś słońca zostaje na linii podziału pola
        half = max(512 - x0, x1 - 512)
        x0, x1 = 512 - half, 512 + half
    scale = min(share * w / (x1 - x0), tallest / (y1 - y0))
    part = Image.fromarray((big[y0:y1, x0:x1] * 255.0 + 0.5).astype(np.uint8), "RGBA")
    part = part.resize((int(round(part.width * scale)), int(round(part.height * scale))), Image.LANCZOS)
    out = np.zeros((h, w, 4))
    left = (w - part.width) // 2
    out[top:top + part.height, left:left + part.width] = np.asarray(part, dtype=float) / 255.0
    return out


def field(variant, w, h):
    a, b = (np.asarray(c) / 255.0 for c in H.FIELDS[variant])
    out = np.zeros((h, w, 3))
    out[:, :w // 2] = a
    out[:, w // 2:] = b
    return out


def shield(i, variant):
    rng = np.random.default_rng(600 + i)
    w, h = 512, 600
    wood, z = planks(rng, w, h, 6)
    paint = field(variant, w, h) * (1.0 + 0.10 * fbm(rng, 80, 4, w, h) + 0.04 * noise(rng, 1.0, 20.0, w, h))[..., None]
    e = emblem_in(variant, w, h, 488, 262, False)
    a = e[..., 3:]
    paint = paint * (1 - a) + np.clip(e[..., :3] * (1.14 + 0.07 * fbm(rng, 30, 4, w, h))[..., None], 0, 1) * a
    keep = 1.0 - peel(rng, w, h, 0.16 if variant != "martialis" else 0.22)
    keep = np.maximum(keep, a[..., 0] * (1.0 - 0.6 * peel(rng, w, h, 0.03)))  # znak trzyma się desek
    rgb = wood * (1 - keep[..., None]) + paint * keep[..., None]
    crack = P.step(2.1, 2.7, noise(rng, 0.8, 12.0, w, h))
    grime = np.clip(fbm(rng, 110, 4, w, h) - 0.2, 0, 1)
    rgb = rgb * (1.0 - (0.45 * crack + 0.22 * grime) * (1.0 - 0.85 * a[..., 0]))[..., None]  # brud nie gasi znaku
    zz = z + keep * 2.2 + P.gauss(a[..., 0], 1.0) * 1.0 - crack * 1.6 + noise(rng, 1.2, None, w, h) * 0.12
    gold = (a[..., 0] > 0.5) & (e[..., 0] > e[..., 2] * 1.7)
    r = np.where(keep > 0.5, 0.62, 0.86)
    r = np.where(gold & (keep > 0.5), 0.42, r)
    put((i % 3) * 512, (i // 3) * 600, np.clip(rgb, 0, 1), zz, r, np.where(gold & (keep > 0.5), 0.45, 0.0))


def banner(i, variant):
    rng = np.random.default_rng(700 + i)
    w, h = 256, 600
    weave, tone = P.weave(rng, 120, fuzz=0.7, slub=0.9, size=1024)
    weave, tone = crop(weave, w, h), crop(tone, w, h)
    cloth = field(variant, w, h) * (0.72 + 0.32 * tone + 0.09 * fbm(rng, 70, 4, w, h))[..., None]
    e = banner_emblem(variant, w, h)
    a = e[..., 3:] * (1.0 - 0.5 * peel(rng, w, h, 0.10))[..., None]
    rgb = cloth * (1 - a) + e[..., :3] * (0.80 + 0.22 * tone)[..., None] * a
    xx, yy = np.meshgrid(np.arange(w) / w, np.arange(h) / h)
    if variant == "ascendens":  # złota bordiura
        d = np.minimum(np.minimum(xx, 1 - xx) * w, (1 - yy) * h - 40)
        b = P.step(7.0, 9.0, d) * (1.0 - P.step(19.0, 21.0, d))
        rgb = P.mix(rgb, np.asarray(H.GOLD) / 255.0, b * 0.9)
    stain = np.clip(fbm(rng, 90, 4, w, h) - 0.3, 0, 1) + np.clip(yy - 0.75, 0, 1) * 1.6
    rgb = rgb * (1.0 - 0.28 * np.clip(stain, 0, 1.4))[..., None]
    put(i * 256, 1200, np.clip(rgb, 0, 1), weave * 1.3 + tone * 0.4, 0.93)


def side_tiles():
    rng = np.random.default_rng(801)
    wood, z = planks(rng, 512, 600, 6, (0.30, 0.21, 0.13))
    put(1536, 0, wood, z, 0.86)
    # Kute żelazo: młotkowanie, rdza.
    f1, _f2, _v = P.worley(rng, 14, warp=5.0, size=512)
    dent = crop(f1, 512, 500)
    rust = np.clip(fbm(rng, 40, 4, 512, 500) - 0.5, 0, 1)
    rgb = np.clip(0.27 + 0.05 * noise(rng, 2.0, None, 512, 500) - 0.04 * dent, 0, 1)[..., None] * np.array([1.0, 0.98, 0.95])
    rgb = P.mix(rgb, (0.30, 0.15, 0.07), rust * 0.8)
    put(1536, 600, rgb, dent * 2.5, 0.48 + 0.3 * rust, 0.85 - 0.6 * rust)
    grain = noise(rng, 2.0, None, 512, 350)
    rgb = np.array([0.24, 0.14, 0.08]) * (1.0 + 0.18 * fbm(rng, 30, 4, 512, 350) + 0.07 * grain)[..., None]
    put(1536, 1100, np.clip(rgb, 0, 1), grain * 0.7, 0.66)
    wood, z = planks(rng, 512, 350, 1, (0.28, 0.18, 0.10))
    put(1536, 1450, wood, z, 0.7)
    tone = 1.0 + 0.16 * fbm(rng, 24, 4, 512, 248) + 0.05 * noise(rng, 1.0, None, 512, 248)
    put(1536, 1800, np.clip(np.array([0.62, 0.46, 0.20]) * tone[..., None], 0, 1), tone * 0.8, 0.40, 0.9)
    weave, tone = P.weave(rng, 30, fuzz=0.6, slub=0.8, size=1536)
    weave, tone = weave[:248, :], tone[:248, :]
    put(0, 1800, np.clip(np.array([0.55, 0.45, 0.30]) * (0.6 + 0.5 * tone)[..., None], 0, 1), weave * 1.5, 0.92)


def tscn(name):
    text = ('[gd_scene load_steps=3 format=3]\n\n'
            '[ext_resource type="PackedScene" path="res://assets/models/heraldry/%s.glb" id="m"]\n'
            '[ext_resource type="Material" path="res://materials/heraldry/M_Heraldry.tres" id="mat"]\n\n'
            '[node name="%s" instance=ExtResource("m")]\n\n'
            '[node name="Mesh" parent="." index="0"]\n'
            'surface_material_override/0 = ExtResource("mat")\n' % (name, name.title().replace("_", "")))
    open(os.path.join(ROOT, "assets/models/heraldry", name + ".tscn"), "w").write(text)


def main():
    for i, v in enumerate(H.VARIANTS):
        shield(i, v)
        banner(i, v)
    side_tiles()
    P.save_png(albedo, os.path.join(HERE, "heraldry_albedo.png"))
    P.save_png(P.normal_map(height, 1.4), os.path.join(HERE, "heraldry_normal.png"), True)
    P.save_png(np.dstack([np.ones((N, N)), rough, metal]), os.path.join(HERE, "heraldry_orm.png"))
    res = "res://assets/textures/heraldry/heraldry_"
    open(os.path.join(ROOT, "materials/heraldry/M_Heraldry.tres"), "w").write(
        '[gd_resource type="StandardMaterial3D" load_steps=4 format=3]\n\n'
        '[ext_resource type="Texture2D" path="%salbedo.png" id="a"]\n'
        '[ext_resource type="Texture2D" path="%snormal.png" id="n"]\n'
        '[ext_resource type="Texture2D" path="%sorm.png" id="o"]\n\n'
        '[resource]\nresource_name = "M_Heraldry"\ncull_mode = 2\nalbedo_texture = ExtResource("a")\n'
        'metallic = 1.0\nmetallic_texture = ExtResource("o")\nmetallic_texture_channel = 2\n'
        'roughness = 1.0\nroughness_texture = ExtResource("o")\nroughness_texture_channel = 1\n'
        'normal_enabled = true\nnormal_scale = 1.3\nnormal_texture = ExtResource("n")\ntexture_filter = 5\n' % (res, res, res))
    for v in H.VARIANTS:
        tscn("shield_" + v)
        tscn("banner_" + v)


if __name__ == "__main__":
    main()
