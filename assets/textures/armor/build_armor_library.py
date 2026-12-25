#!/usr/bin/env python3
"""Biblioteka metali i zbroi, rysowana w całości proceduralnie (bez pikseli z assets/concepts/).

Uruchomienie:  nice -n 15 python3 assets/textures/armor/build_armor_library.py
Wynik: assets/textures/armor/*.png (+ .import), materials/armor/M_Metal_*.tres, data/materials/armor_palette.json.
Potem: godot --headless --path . --import

Każda mapa to wysokość + maski zużycia policzone na torusie (szum FFT i wzory o całkowitym okresie),
więc kafle są bezszwowe z konstrukcji. Z wysokości powstają normalna, okluzja (w albedo) i krzywizna
(rdza/śniedź w zagłębieniach, starte jaśniejsze grzbiety).
"""
import json
import os
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
MAT_DIR = os.path.join(ROOT, "materials/armor")
PALETTE = os.path.join(ROOT, "data/materials/armor_palette.json")
N = 1024


def gauss(img, sigma):
    """Rozmycie Gaussa z zawijaniem (FFT)."""
    h, w = img.shape[:2]
    fy, fx = np.fft.fftfreq(h)[:, None], np.fft.rfftfreq(w)[None, :]
    g = np.exp(-2 * (np.pi * sigma) ** 2 * (fx ** 2 + fy ** 2))
    if img.ndim == 3:
        g = g[..., None]
    return np.fft.irfft2(np.fft.rfft2(img, axes=(0, 1)) * g, s=(h, w), axes=(0, 1))


def save_png(arr, path, normal=False):
    """Zapis atomowy PNG; przy braku .import zapisuje ustawienia (VRAM, mipmapy, tryb normalnych)."""
    tmp = path + ".tmp"
    Image.fromarray((np.clip(arr, 0, 1) * 255 + 0.5).astype(np.uint8)).save(tmp, format="PNG", optimize=True)
    os.replace(tmp, path)
    if not os.path.exists(path + ".import"):
        with open(path + ".import", "w") as fh:
            fh.write('[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[params]\n\ncompress/mode=2\n'
                     'mipmaps/generate=true\ncompress/normal_map=%d\ndetect_3d/compress_to=0\n' % (1 if normal else 2))


def hexc(h):
    return np.array([int(h[i:i + 2], 16) / 255.0 for i in (1, 3, 5)])


class Tex:
    def __init__(self, seed, n=N):
        self.n = n
        self.rng = np.random.default_rng(seed)

    def noise(self, sigma, sx=1.0, sy=1.0):
        """Szum gaussowski na torusie (odch. std = 1); sx/sy rozciągają go w kierunku."""
        n = self.n
        fy, fx = np.fft.fftfreq(n)[:, None], np.fft.rfftfreq(n)[None, :]
        g = np.exp(-2 * (np.pi * sigma) ** 2 * ((fx * sx) ** 2 + (fy * sy) ** 2))
        out = np.fft.irfft2(np.fft.rfft2(self.rng.standard_normal((n, n))) * g, s=(n, n))
        return (out - out.mean()) / out.std()

    def dents(self, count, rmin, rmax):
        """Ślady młota: miski o losowych promieniach (px), zawijane na brzegach."""
        n = self.n
        h = np.zeros((n, n))
        for _ in range(count):
            cx, cy = self.rng.uniform(0, n, 2)
            r = self.rng.uniform(rmin, rmax)
            ri = int(r) + 1
            xs = np.arange(int(cx) - ri, int(cx) + ri + 1)
            ys = np.arange(int(cy) - ri, int(cy) + ri + 1)
            d = ((xs[None, :] - cx) ** 2 + (ys[:, None] - cy) ** 2) / r ** 2
            bowl = -np.clip(1 - d, 0, 1) * self.rng.uniform(0.4, 1.0)
            h[np.ix_(ys % n, xs % n)] += bowl
        return h

    def scratches(self, count, length, width=1.0):
        n = self.n
        m = np.zeros((n, n))
        for _ in range(count):
            x, y = self.rng.uniform(0, n, 2)
            a = self.rng.uniform(0, np.pi)
            L = self.rng.uniform(*length)
            t = np.linspace(0, 1, int(L * 1.5) + 2)
            px = (x + np.cos(a) * L * t) % n
            py = (y + np.sin(a) * L * t) % n
            fade = np.sin(np.pi * np.clip(t, 0.02, 0.98)) * self.rng.uniform(0.35, 1.0)
            np.maximum.at(m, (py.astype(int), px.astype(int)), fade)
        return np.clip(gauss(m, 0.6 * width) * 1.8 * width, 0, 1)


def step(x, a, b):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def mix(a, b, m):
    return a + (b - a) * m[..., None]


def normal_map(height_px, strength=1.0):
    """height_px: wysokość w pikselach tekstury. OpenGL: +Y ku górze obrazu."""
    dx = (np.roll(height_px, -1, 1) - np.roll(height_px, 1, 1)) * 0.5 * strength
    dy = (np.roll(height_px, -1, 0) - np.roll(height_px, 1, 0)) * 0.5 * strength
    v = np.stack([-dx, dy, np.ones_like(dx)], 2)
    v /= np.linalg.norm(v, axis=2, keepdims=True)
    return v * 0.5 + 0.5


def cavity(h, sigma):
    d = gauss(h, sigma) - h
    s = max(d.std() * 2.2, 1e-6)
    return np.clip(d / s, 0, 1), np.clip(-d / s, 0, 1)   # zagłębienia, grzbiety


# --- metale płytowe ---------------------------------------------------------------------------------

def plate_metal(seed, base, dark, bright, rust, *, dents, pit, rust_amt, scratch, rough, metal, brushed=0.0,
                patina=None, patina_amt=0.0):
    t = Tex(seed)
    h = t.dents(dents[0], dents[1], dents[2]) * dents[3]
    h += t.noise(48) * 1.6 + t.noise(10) * 0.45 + t.noise(2.0) * 0.12
    pits = step(t.noise(2.4) + 0.5 * t.noise(30), 2.5 - pit, 3.4 - pit) * 0.6
    h -= pits * 1.8
    scr = t.scratches(scratch, (20, 160))
    fine = t.scratches(scratch * 3, (8, 60), 0.6)
    h -= scr * 0.8 + fine * 0.25
    cav, ridge = cavity(h, 14)
    tone = 0.5 + 0.22 * t.noise(70) + 0.14 * t.noise(18) + 0.07 * t.noise(3)
    rgb = mix(hexc(dark) * np.ones((N, N, 3)), hexc(base), np.clip(tone, 0, 1))
    if brushed:
        rgb *= (1 + brushed * t.noise(1.0, 40.0, 1.0))[..., None]
    wear = np.clip(ridge * step(t.noise(22), 0.0, 1.8) * 0.55 + scr * 0.8 + fine * 0.35, 0, 1)
    rgb = mix(rgb, hexc(bright), wear)
    # rdza: tam, gdzie woda stoi (zagłębienia, wżery) i w plamach
    rm = np.clip(step(t.noise(34) + 0.55 * t.noise(8) + 1.5 * cav, 2.4 - rust_amt * 2.0, 3.6 - rust_amt * 2.0) + pits * 0.8, 0, 1)
    rm *= 1 - wear * 0.7
    rcol = mix(hexc(rust) * np.ones((N, N, 3)), hexc("#2f1a10"), np.clip(0.5 + 0.4 * t.noise(3), 0, 1))
    rgb = mix(rgb, rcol, rm * 0.92)
    pm = np.zeros((N, N))
    if patina:
        pm = step(t.noise(26) + 0.6 * t.noise(5) + 1.8 * cav, 2.6 - patina_amt * 2.0, 3.8 - patina_amt * 2.0) * (1 - wear)
        pcol = mix(hexc(patina) * np.ones((N, N, 3)), hexc("#2c2e20"), np.clip(0.4 + 0.4 * t.noise(4), 0, 1))
        rgb = mix(rgb, pcol, pm * 0.9)
    rgb *= (1 - 0.38 * cav - 0.22 * pits)[..., None]
    rgb *= (1 + 0.04 * t.noise(0.8))[..., None]
    r = rough + 0.06 * t.noise(16) + rm * 0.30 + pm * 0.25 + cav * 0.08 - wear * 0.14
    m = metal * (1 - rm * 0.85) * (1 - pm * 0.8)
    return rgb, normal_map(h + rm * 0.5 * t.noise(1.5), 0.9), np.clip(r, 0.35, 0.95), np.clip(m, 0, 1)


# --- kolczuga --------------------------------------------------------------------------------------

def chainmail(seed):
    """Kolczuga 4 w 1 (nitowana): rzędy kółek na przemian pochylone, zakładka na sąsiednie kółka i rzędy."""
    t = Tex(seed)
    cols, rows = 14, 26                      # kafel 0.16 m: kółko ok. 12 mm, rzędy zachodzą na siebie
    px, py = N / cols, N / rows
    R, wire = px * 0.54, px * 0.165
    height = np.full((N, N), -1.0)
    hit = np.zeros((N, N))
    rivet = np.zeros((N, N))
    ids = np.zeros((N, N))
    for j in range(rows):
        tilt = 1 if j % 2 == 0 else -1
        for i in range(cols):
            cx = (i + (0.5 if j % 2 else 0.0)) * px + t.rng.normal(0, px * 0.025)
            cy = (j + 0.5) * py + t.rng.normal(0, py * 0.03)
            ri = int(R + wire) + 2
            xs = np.arange(int(cx) - ri, int(cx) + ri + 1)
            ys = np.arange(int(cy) - ri, int(cy) + ri + 1)
            dx = xs[None, :] - cx
            dy = (ys[:, None] - cy) * 1.18
            d = np.sqrt(dx ** 2 + dy ** 2)
            tube = 1 - ((d - R) / wire) ** 2
            inside = tube > 0
            lift = (dx / R) * tilt * 0.55 + (dy / R) * 0.45      # kółko leży skośnie: jeden bok nad sąsiadem
            z = np.sqrt(np.clip(tube, 0, 1)) * wire * 0.95 + lift * wire * 1.35
            ix = np.ix_(ys % N, xs % N)
            top = inside & (z > height[ix])
            height[ix] = np.where(top, z, height[ix])
            hit[ix] = np.maximum(hit[ix], inside)
            ids[ix] = np.where(top, t.rng.uniform(-1, 1), ids[ix])
            rv = np.exp(-(((dx - R * 0.25 * tilt) ** 2 + (dy + R * 0.97) ** 2) / (wire * 0.62) ** 2))
            rivet[ix] = np.where(top, rv, rivet[ix])
    bg = hit < 0.5
    h = np.where(bg, -wire * 1.9, height) + rivet * wire * 0.45
    h = gauss(h, 1.0)
    cav, ridge = cavity(h, 7)
    level = np.clip((h - h.min()) / (np.percentile(h, 99) - h.min()), 0, 1)
    rgb = mix(hexc("#2b2825") * np.ones((N, N, 3)), hexc("#6d6a64"), np.clip(level ** 1.6 + 0.06 * ids, 0, 1))
    rgb = mix(rgb, hexc("#a19d94"), np.clip(ridge * step(t.noise(30), -0.3, 1.4), 0, 1) * 0.6)
    rm = step(t.noise(40) + 0.6 * t.noise(7) + 1.2 * cav, 1.5, 3.0)
    rgb = mix(rgb, hexc("#4e2c19"), rm * 0.75)
    rgb = np.where(bg[..., None], hexc("#0d0b0a") * (1 + 0.15 * t.noise(3))[..., None], rgb)
    rgb *= (1 - 0.30 * cav)[..., None] * (1 + 0.05 * t.noise(1.0))[..., None]
    r = np.clip(0.46 + rm * 0.3 - ridge * 0.08 + 0.05 * t.noise(10) + bg * 0.45, 0.35, 0.95)
    m = np.where(bg, 0.0, 0.75 * (1 - rm * 0.8))
    return rgb, normal_map(h, 0.85), r, m


MATERIALS = {
    "M_Metal_WroughtIron": dict(title="Hammered wrought iron", metres=0.30, fn=lambda: plate_metal(
        11, "#4a4642", "#2a2724", "#8a857c", "#5a321c", dents=(520, 18, 60, 4.2), pit=0.35, rust_amt=0.45,
        scratch=60, rough=0.55, metal=0.75)),
    "M_Metal_BlackenedSteel": dict(title="Blackened steel", metres=0.35, fn=lambda: plate_metal(
        23, "#2e2e31", "#1b1a1c", "#85847f", "#492a1a", dents=(90, 30, 90, 2.5), pit=0.10, rust_amt=0.22,
        scratch=110, rough=0.46, metal=0.75, brushed=0.04)),
    "M_Metal_WornPlate": dict(title="Worn steel plate, rust in recesses", metres=0.45, fn=lambda: plate_metal(
        37, "#77736c", "#4d4a45", "#b4b0a6", "#6a3a1e", dents=(140, 20, 80, 3.2), pit=0.30, rust_amt=0.50,
        scratch=170, rough=0.42, metal=0.80, brushed=0.06)),
    "M_Metal_Chainmail": dict(title="Riveted chainmail 4-in-1", metres=0.16, fn=lambda: chainmail(41)),
    "M_Metal_TarnishedBronze": dict(title="Tarnished bronze with verdigris", metres=0.30, fn=lambda: plate_metal(
        53, "#6f522b", "#43321d", "#a8854a", "#46301a", dents=(260, 14, 50, 2.6), pit=0.20, rust_amt=0.25,
        scratch=80, rough=0.48, metal=0.75, patina="#56654a", patina_amt=0.55)),
    "M_Metal_Brass": dict(title="Dull old brass", metres=0.25, fn=lambda: plate_metal(
        61, "#86703f", "#574728", "#bba266", "#4a3018", dents=(120, 14, 40, 1.8), pit=0.10, rust_amt=0.18,
        scratch=130, rough=0.44, metal=0.80, brushed=0.05, patina="#4e573c", patina_amt=0.25)),
    "M_Metal_AgedGold": dict(title="Matte aged gold trim", metres=0.20, fn=lambda: plate_metal(
        71, "#8d7034", "#5a4420", "#c2a154", "#3a2412", dents=(420, 8, 28, 1.6), pit=0.05, rust_amt=0.30,
        scratch=70, rough=0.52, metal=0.85)),
}


def write_tres(name, slug, metres):
    res = "res://assets/textures/armor/%s_" % slug
    ext = "".join('[ext_resource type="Texture2D" path="%s%s.png" id="%s"]\n' % (res, k, k[0])
                  for k in ("albedo", "normal", "roughness")) + \
        '[ext_resource type="Texture2D" path="%smetallic.png" id="m"]\n' % res
    open(os.path.join(MAT_DIR, name + ".tres"), "w").write(
        '[gd_resource type="StandardMaterial3D" load_steps=5 format=3]\n\n' + ext +
        '\n[resource]\nresource_name = "%s"\nvertex_color_use_as_albedo = true\nvertex_color_is_srgb = false\n'
        'albedo_texture = ExtResource("a")\nmetallic = 1.0\nmetallic_texture = ExtResource("m")\n'
        'roughness = 1.0\nroughness_texture = ExtResource("r")\nnormal_enabled = true\n'
        'normal_texture = ExtResource("n")\nuv1_scale = Vector3(%.4f, %.4f, 1)\ntexture_filter = 5\n'
        % (name, 1.0 / metres, 1.0 / metres))


def main():
    os.makedirs(MAT_DIR, exist_ok=True)
    info = {"source": "procedural (build_armor_library.py)", "tiles": {}}
    for name, spec in MATERIALS.items():
        rgb, normal, rough, metal = spec["fn"]()
        rgb = np.clip(rgb, 0, 1)
        slug = name[2:].lower()
        save_png(rgb, os.path.join(HERE, slug + "_albedo.png"))
        save_png(normal, os.path.join(HERE, slug + "_normal.png"), True)
        save_png(rough, os.path.join(HERE, slug + "_roughness.png"))
        save_png(metal, os.path.join(HERE, slug + "_metallic.png"))
        write_tres(name, slug, spec["metres"])
        info["tiles"][name] = dict(material=name, title=spec["title"],
                                   texture_prefix="assets/textures/armor/" + slug,
                                   metres_per_tile=[spec["metres"], spec["metres"]])
        print(name, "mean", np.round(rgb.reshape(-1, 3).mean(0), 3), "rough", round(float(rough.mean()), 2),
              "metal", round(float(metal.mean()), 2))
    with open(PALETTE, "w") as fh:
        json.dump(info, fh, indent=1)


if __name__ == "__main__":
    main()
