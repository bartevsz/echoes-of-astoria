"""Proceduralne tekstury postaci (skóry, tkaniny, metal, skóra ciała) — bez pikseli z assets/concepts.

Wszystko kafelkuje się (szum z FFT, komórki Worleya i rysunki z zawijaniem). Z mapy wysokości powstają normalna
i okluzja; albedo dostaje zadany średni kolor (paleta z rodziny atlasów użytkownika jako inspiracja).
"""
import math
import os

import numpy as np
from PIL import Image, ImageDraw

S = 512


def hex_rgb(h):
    h = h.lstrip("#")
    return np.array([int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4)])


def to_linear(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def lum(rgb):
    return rgb[..., 0] * 0.299 + rgb[..., 1] * 0.587 + rgb[..., 2] * 0.114


def gauss(img, sigma, sigma_y=None):
    h, w = img.shape[:2]
    sy = sigma if sigma_y is None else sigma_y
    fy, fx = np.fft.fftfreq(h)[:, None], np.fft.rfftfreq(w)[None, :]
    g = np.exp(-2 * np.pi ** 2 * ((sigma * fx) ** 2 + (sy * fy) ** 2))
    if img.ndim == 3:
        g = g[..., None]
    return np.fft.irfft2(np.fft.rfft2(img, axes=(0, 1)) * g, s=(h, w), axes=(0, 1))


def noise(rng, sigma, sigma_y=None, size=S):
    g = gauss(rng.standard_normal((size, size)), sigma, sigma_y)
    return (g - g.mean()) / max(g.std(), 1e-9)


def fbm(rng, base=60.0, octaves=5, size=S):
    out, amp, total = 0, 1.0, 0.0
    for i in range(octaves):
        out = out + noise(rng, base / 2 ** i, size=size) * amp
        total += amp * amp
        amp *= 0.55
    return out / math.sqrt(total)


def step(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def worley(rng, n, warp=0.0, size=S):
    """Komórki n x n z zawijaniem: (odległość F1, F2 w jednostkach komórki, losowa wartość komórki)."""
    cell = size / n
    jitter = rng.uniform(0.1, 0.9, (n, n, 2))
    value = rng.uniform(0, 1, (n, n))
    yy, xx = np.mgrid[0:size, 0:size].astype(float)
    if warp:
        xx = xx + noise(rng, 9.0, size=size) * warp
        yy = yy + noise(rng, 9.0, size=size) * warp
    gx, gy = xx / cell, yy / cell
    ix, iy = np.floor(gx).astype(int), np.floor(gy).astype(int)
    f1 = np.full((size, size), 9.0)
    f2 = f1.copy()
    val = np.zeros((size, size))
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            cx, cy = (ix + dx) % n, (iy + dy) % n
            d = np.hypot(ix + dx + jitter[cy, cx, 0] - gx, iy + dy + jitter[cy, cx, 1] - gy)
            closer = d < f1
            f2 = np.where(closer, f1, np.minimum(f2, d))
            val = np.where(closer, value[cy, cx], val)
            f1 = np.minimum(f1, d)
    return f1, f2, val


class Canvas:
    """Maska L rysowana z zawijaniem (kopie przesunięte o rozmiar kafla)."""

    def __init__(self, size=S):
        self.size = size
        self.img = Image.new("L", (size, size), 0)
        self.d = ImageDraw.Draw(self.img)

    def _each(self):
        for ox in (-self.size, 0, self.size):
            for oy in (-self.size, 0, self.size):
                yield ox, oy

    def line(self, pts, width, fill=255):
        for ox, oy in self._each():
            self.d.line([(x + ox, y + oy) for x, y in pts], fill=fill, width=max(1, int(width)), joint="curve")

    def ellipse(self, x, y, rx, ry, fill=255):
        for ox, oy in self._each():
            self.d.ellipse([x + ox - rx, y + oy - ry, x + ox + rx, y + oy + ry], fill=fill)

    def polygon(self, pts, fill=255):
        for ox, oy in self._each():
            self.d.polygon([(x + ox, y + oy) for x, y in pts], fill=fill)

    def array(self, blur=0.7):
        a = np.asarray(self.img).astype(float) / 255.0
        return np.clip(gauss(a, blur), 0, 1) if blur else a


def normal_map(height, strength):
    dx = (np.roll(height, -1, 1) - np.roll(height, 1, 1)) * 0.5
    dy = (np.roll(height, -1, 0) - np.roll(height, 1, 0)) * 0.5
    n = np.stack([-dx * strength, dy * strength, np.ones_like(dx)], 2)
    n /= np.linalg.norm(n, axis=2, keepdims=True)
    return n * 0.5 + 0.5


def occlusion(height, strength=0.5):
    """Przyciemnienie zagłębień z wysokości (rozmycie w dwóch skalach)."""
    ao = np.clip(gauss(height, 3.0) - height, 0, None) * 0.6 + np.clip(gauss(height, 12.0) - height, 0, None) * 0.4
    return 1.0 - np.clip(ao * strength, 0, 0.6)


def match_mean(rgb, target):
    for _ in range(4):
        rgb = np.clip(rgb * (target / np.maximum(rgb.reshape(-1, 3).mean(0), 1e-4)), 0, 1)
    return rgb


def mix(rgb, colour, mask):
    return rgb + (np.asarray(colour) - rgb) * np.clip(mask, 0, 1)[..., None]


def save_png(arr, path, normal=False):
    tmp = path + ".tmp"
    Image.fromarray((np.clip(arr, 0, 1) * 255 + 0.5).astype(np.uint8)).save(tmp, format="PNG", optimize=True)
    os.replace(tmp, path)
    imp = path + ".import"
    if not os.path.exists(imp):
        open(imp, "w").write('[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[params]\n\ncompress/mode=2\n'
                             'mipmaps/generate=true\ncompress/normal_map=%d\ndetect_3d/compress_to=0\n' % (1 if normal else 2))


def stitches(c: Canvas, holes: Canvas, pts, gap=17, length=10, width=3):
    """Ścieg wzdłuż łamanej: skośne kreski nici i dziurki na końcach."""
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        dist = math.hypot(x1 - x0, y1 - y0)
        ux, uy = (x1 - x0) / max(dist, 1e-6), (y1 - y0) / max(dist, 1e-6)
        for i in range(int(dist / gap)):
            x, y = x0 + ux * (i + 0.5) * gap, y0 + uy * (i + 0.5) * gap
            a = (x - ux * length / 2 - uy * 2, y - uy * length / 2 + ux * 2)
            b = (x + ux * length / 2 + uy * 2, y + uy * length / 2 - ux * 2)
            c.line([a, b], width)
            holes.ellipse(*a, 2.2, 2.2)
            holes.ellipse(*b, 2.2, 2.2)


# --- skóry wyprawione ---------------------------------------------------------------------------------

LEATHER = {  # średni kolor, szorstkość, siła normalnej
    "Worn": ("#62402f", 0.72, 2.2), "Studded": ("#4c3d34", 0.68, 3.0), "Patched": ("#644836", 0.78, 2.6),
    "DarkOiled": ("#393430", 0.62, 1.8), "Suede": ("#927152", 0.94, 1.6), "Quilted": ("#624231", 0.70, 3.2),
    "Cracked": ("#704f38", 0.82, 2.8), "Woven": ("#523a2e", 0.70, 3.0), "Scarred": ("#714d39", 0.80, 2.4),
}


def _hide(rng, grain=38, depth=0.35):
    """Lico skóry: drobne ziarno (komórki), zagniecenia i plamy. Zwraca (wysokość, jasność)."""
    f1, f2, val = worley(rng, grain, warp=3.0)
    crease = 1.0 - step(0.0, 0.16, f2 - f1)
    wr = 1.0 - step(0.0, 0.55, np.abs(noise(rng, 14.0, 7.0)))
    height = -crease * depth - wr * 0.5 + fbm(rng, 40, 3) * 0.35 + noise(rng, 1.2) * 0.04
    tone = 1.0 + 0.11 * fbm(rng, 70, 4) + 0.05 * noise(rng, 7.0) + (val - 0.5) * 0.08 - crease * 0.10 - wr * 0.06
    return height, tone


def leather(kind, rng):
    colour, rough_v, strength = LEATHER[kind]
    target = hex_rgb(colour)
    height, tone = _hide(rng, {"Suede": 70, "DarkOiled": 46, "Scarred": 34}.get(kind, 38), 0.2 if kind == "Suede" else 0.35)
    rough = np.full((S, S), rough_v) - 0.05 * fbm(rng, 50, 3)
    extra = []  # (maska, kolor, waga)
    thread = hex_rgb("#a48c68")
    worn = step(0.6, 1.8, fbm(rng, 55, 4))  # przetarcia
    tone = tone + worn * 0.20
    scratch = Canvas()
    for _ in range(70):
        x, y, a, ln = rng.uniform(0, S), rng.uniform(0, S), rng.uniform(0, math.pi), rng.uniform(8, 46)
        scratch.line([(x, y), (x + math.cos(a) * ln, y + math.sin(a) * ln)], 1, int(rng.uniform(90, 220)))
    sc = scratch.array(0.6)
    tone = tone + sc * 0.28
    height = height - sc * 0.25

    if kind == "Suede":
        fib = noise(rng, 0.8, 3.5) * 0.5 + noise(rng, 3.0, 0.8) * 0.5
        tone = tone + fib * 0.06 + 0.06 * noise(rng, 24.0)
        height = height * 0.4 + fib * 0.12
    elif kind == "DarkOiled":
        sheen = step(0.3, 2.0, fbm(rng, 80, 3))
        tone = tone + sheen * 0.16
        rough = rough - sheen * 0.05
    elif kind == "Cracked":
        f1, f2, _ = worley(rng, 11, warp=9.0)
        crack = (1.0 - step(0.0, 0.11, f2 - f1)) * step(-0.8, 0.6, noise(rng, 30.0))
        g1, g2, _ = worley(rng, 27, warp=5.0)
        fine = (1.0 - step(0.0, 0.09, g2 - g1)) * step(0.0, 1.0, noise(rng, 22.0))
        height = height - crack * 1.6 - fine * 0.6
        tone = tone - crack * 0.42 - fine * 0.18 + step(0.05, 0.3, f2 - f1) * 0.05
    elif kind == "Scarred":
        dark, light = Canvas(), Canvas()
        for _ in range(16):
            x, y, a, ln = rng.uniform(0, S), rng.uniform(0, S), rng.uniform(0, math.pi), rng.uniform(40, 150)
            mid = (x + math.cos(a) * ln * 0.5 + rng.uniform(-8, 8), y + math.sin(a) * ln * 0.5 + rng.uniform(-8, 8))
            pts = [(x, y), mid, (x + math.cos(a) * ln, y + math.sin(a) * ln)]
            light.line(pts, rng.uniform(5, 9))
            dark.line(pts, rng.uniform(2, 3.5))
        for _ in range(9):
            x, y = rng.uniform(0, S), rng.uniform(0, S)
            dark.ellipse(x, y, rng.uniform(3, 9), rng.uniform(2, 6))
        d, l = dark.array(1.0), light.array(1.4)
        height = height + l * 0.4 - d * 1.3
        tone = tone + l * 0.24 - d * 0.5
    elif kind == "Patched":
        holes, th = Canvas(), Canvas()
        patch = np.zeros((S, S))
        for cx, cy, w, h in ((110, 130, 170, 150), (370, 300, 190, 130), (180, 420, 140, 110), (430, 60, 120, 120)):
            pts = [(cx + sx * w / 2 + rng.uniform(-14, 14), cy + sy * h / 2 + rng.uniform(-14, 14))
                   for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
            c = Canvas()
            c.polygon(pts)
            m = c.array(0.8)
            height = height * (1 - m) + (_hide(rng, 30)[0] + 0.9) * m
            tone = tone * (1 - m) + tone * m * rng.choice([0.72, 0.85, 1.2])
            patch = np.maximum(patch, m)
            stitches(th, holes, [(x + (cx - x) * 0.11, y + (cy - y) * 0.11) for x, y in pts + pts[:1]], gap=18)
        t, h = th.array(0.6), holes.array(0.8)
        height = height + t * 0.8 - h * 0.9
        tone = tone - h * 0.45
        extra.append((t, thread, 0.9))
    elif kind == "Studded":
        holes, th = Canvas(), Canvas()
        for y in (64, 192, 320, 448):
            stitches(th, holes, [(0, y - 22), (S, y - 22)], gap=19, length=11)
        t, h = th.array(0.6), holes.array(0.8)
        height = height + t * 0.6 - h * 0.7
        extra.append((t, thread * 0.8, 0.8))
        yy, xx = np.mgrid[0:S, 0:S].astype(float)
        dome, ring = np.zeros((S, S)), np.zeros((S, S))
        for iy in range(4):
            for ix in range(4):
                cx, cy = 64 + ix * 128 + (iy % 2) * 64 + rng.uniform(-5, 5), 64 + iy * 128 + rng.uniform(-5, 5)
                d = np.hypot((xx - cx + S / 2) % S - S / 2, (yy - cy + S / 2) % S - S / 2)
                dome = np.maximum(dome, np.sqrt(np.clip(1 - (d / 17.0) ** 2, 0, 1)))
                ring = np.maximum(ring, np.exp(-((d - 21.0) / 4.0) ** 2))
        metal = step(0.02, 0.25, dome)
        rust = step(0.2, 1.4, noise(rng, 5.0))
        height = height * (1 - metal) + dome * 4.0 - ring * 0.8
        tone = tone - ring * 0.25
        extra.append((metal, hex_rgb("#77726a"), 1.0))
        extra.append((metal * rust, hex_rgb("#6a4228"), 0.6))
        rough = rough * (1 - metal) + 0.42 * metal
    elif kind == "Quilted":
        yy, xx = np.mgrid[0:S, 0:S].astype(float)
        a, b = (xx + yy) % 128, (xx - yy) % 128
        da, db = np.minimum(a, 128 - a), np.minimum(b, 128 - b)
        puff = np.sqrt(np.clip(np.minimum(da, db) / 48.0, 0, 1))
        height = height + puff * 4.0
        tone = tone * (0.80 + 0.26 * puff)
        holes, th = Canvas(), Canvas()
        for k in range(-4, 9):
            stitches(th, holes, [(k * 128, 0), (k * 128 - S, S)], gap=21, length=11)
            stitches(th, holes, [(k * 128, 0), (k * 128 + S, S)], gap=21, length=11)
        t, h = th.array(0.6), holes.array(0.8)
        height = height + t * 0.6 - h * 0.6
        extra.append((t, thread * 0.75, 0.75))
    elif kind == "Woven":
        yy, xx = np.mgrid[0:S, 0:S].astype(float)
        w = 64.0
        # Pół pasma przesunięcia: ciemne szczeliny nie leżą na krawędzi kafla (szew).
        xx, yy = (xx + w * 0.5) % S, (yy + w * 0.5) % S
        ix, iy = (xx // w).astype(int), (yy // w).astype(int)
        over = ((ix + iy) % 2 == 0)
        u, v = (xx % w) / w, (yy % w) / w
        across = np.where(over, v, u)
        along = np.where(over, u, v)
        round_ = np.sqrt(np.clip(1 - ((across - 0.5) / 0.47) ** 2, 0, 1))
        dive = 0.55 + 0.45 * np.sin(along * math.pi)
        gap = step(0.0, 0.05, np.minimum(across, 1 - across))
        height = height * 0.5 + round_ * dive * 5.0 * gap
        per = rng.uniform(0.85, 1.15, (8, 8))
        strap_tone = np.where(over, per[iy % 8, 0], per[0, ix % 8])
        tone = tone * strap_tone * (0.55 + 0.5 * round_ * dive) * (0.5 + 0.5 * gap)

    ao = occlusion(height, 0.35)
    rgb = target * (tone * ao)[..., None]
    for mask, col, weight in extra:
        rgb = mix(rgb, col, mask * weight)
    rgb = match_mean(np.clip(rgb, 0, 1), target)
    return rgb, normal_map(height, strength), np.clip(rough + (1 - ao) * 0.15, 0.3, 1.0)


# --- tkaniny ------------------------------------------------------------------------------------------

def weave(rng, threads, fuzz=0.3, slub=0.3, twill=False, gap=0.18, size=S):
    """Splot płócienny albo skośny: wątek i osnowa o nierównej grubości. Zwraca (wysokość, jasność)."""
    yy, xx = np.mgrid[0:size, 0:size].astype(float)
    w = size / threads
    xx2 = xx + noise(rng, 22.0, size=size) * w * 0.28
    yy2 = yy + noise(rng, 22.0, size=size) * w * 0.28
    ix, iy = np.floor(xx2 / w).astype(int) % threads, np.floor(yy2 / w).astype(int) % threads
    warp_t = 1.0 + slub * rng.standard_normal(threads) * 0.5
    weft_t = 1.0 + slub * rng.standard_normal(threads) * 0.5
    fx, fy = (xx2 / w) % 1.0, (yy2 / w) % 1.0
    over = ((ix + iy) % 4 < 2) if twill else ((ix + iy) % 2 == 0)
    across = np.where(over, fx, fy)
    along = np.where(over, fy, fx)
    profile = np.sqrt(np.clip(1 - ((across - 0.5) / (0.5 - gap * 0.4)) ** 2, 0, 1))
    crown = profile * (0.6 + 0.4 * np.sin(along * math.pi))
    thick = np.where(over, warp_t[ix], weft_t[iy])
    height = crown * thick
    tone = (0.70 + 0.34 * crown) * (1.0 + 0.12 * (thick - 1.0))
    hair = noise(rng, 0.7, 2.6, size) * 0.5 + noise(rng, 2.6, 0.7, size) * 0.5
    return height + hair * fuzz * 0.5, tone + hair * fuzz * 0.14


FABRIC = {  # średni kolor, szorstkość, siła normalnej, metry kafla
    "WoolCloak": ("#43362b", 0.95, 2.4, (0.18, 0.18)), "DarkCowl": ("#2a2a2c", 0.93, 2.2, (0.18, 0.18)),
    "QuiltedPadded": ("#8b7b64", 0.86, 3.0, (0.32, 0.32)), "TunicLinen": ("#a4937a", 0.94, 2.0, (0.20, 0.20)),
    "FrayedWraps": ("#5a5044", 0.93, 3.0, (0.24, 0.24)), "TatteredRags": ("#806a4d", 0.95, 2.6, (0.38, 0.38)),
    "Burlap": ("#5a4634", 0.96, 2.8, (0.16, 0.16)),
}


def fabric(kind, rng):
    colour, rough_v, strength, metres = FABRIC[kind]
    target = hex_rgb(colour)
    stain = 1.0 + 0.09 * fbm(rng, 80, 4) + 0.04 * noise(rng, 9.0)
    thread, holes, th = None, Canvas(), Canvas()
    if kind == "WoolCloak":
        height, tone = weave(rng, 42, fuzz=1.1, slub=0.5, twill=True)
        tone = tone + 0.08 * noise(rng, 2.0)
    elif kind == "DarkCowl":
        height, tone = weave(rng, 56, fuzz=0.7, slub=0.4)
    elif kind == "TunicLinen":
        height, tone = weave(rng, 50, fuzz=0.35, slub=0.9)
        tone = tone + 0.05 * noise(rng, 1.0, 30.0) + 0.05 * noise(rng, 30.0, 1.0)
    elif kind == "Burlap":
        height, tone = weave(rng, 26, fuzz=0.9, slub=1.2, gap=0.34)
    elif kind == "QuiltedPadded":
        height, tone = weave(rng, 80, fuzz=0.4, slub=0.5)
        yy, xx = np.mgrid[0:S, 0:S].astype(float)
        col = (xx + noise(rng, 30.0) * 4) % 64
        puff = np.sqrt(np.clip(np.minimum(col, 64 - col) / 28.0, 0, 1))
        height = height * 0.35 + puff * 4.0
        tone = tone * (0.72 + 0.34 * puff)
        for k in range(8):
            stitches(th, holes, [(k * 64, 0), (k * 64, S)], gap=20, length=10)
        thread = hex_rgb("#6a5a44")
    elif kind == "FrayedWraps":
        height, tone = weave(rng, 64, fuzz=0.9, slub=0.6)
        yy, xx = np.mgrid[0:S, 0:S].astype(float)
        band = 512 / 6.0
        pos = (yy + xx * (band / S) + noise(rng, 24.0) * 6) % S
        f = (pos % band) / band
        edge = step(0.0, 0.10, f)
        height = height * 0.5 + f * 2.2 * edge
        per = rng.uniform(0.82, 1.14, 6)
        tone = tone * per[(pos // band).astype(int) % 6] * (0.55 + 0.45 * edge) * (1.02 - 0.12 * f)
        fray = step(0.6, 1.8, noise(rng, 1.0, 5.0)) * (1.0 - step(0.04, 0.2, f))
        tone = tone + fray * 0.25
    else:  # TatteredRags
        height, tone = weave(rng, 46, fuzz=0.8, slub=1.0)
        for cx, cy, w, h, k in ((130, 150, 150, 130, 0.72), (390, 340, 130, 170, 1.22), (330, 90, 100, 90, 0.85)):
            pts = [(cx + sx * w / 2 + rng.uniform(-18, 18), cy + sy * h / 2 + rng.uniform(-18, 18))
                   for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
            c = Canvas()
            c.polygon(pts)
            m = c.array(0.8)
            tone = tone * (1 - m + m * k)
            height = height + m * 0.8
            stitches(th, holes, pts + pts[:1], gap=20, length=12)
        for _ in range(14):
            x, y = rng.uniform(0, S), rng.uniform(0, S)
            holes.ellipse(x, y, rng.uniform(4, 16), rng.uniform(3, 9))
        thread = hex_rgb("#4a3a2a")
    t, h = th.array(0.6), holes.array(1.0)
    height = height + t * 0.9 - h * 1.5
    tone = (tone - h * 0.45) * stain
    ao = occlusion(height, 0.4)
    rgb = target * (tone * ao)[..., None]
    if thread is not None:
        rgb = mix(rgb, thread, t * 0.85)
    rgb = match_mean(np.clip(rgb, 0, 1), target)
    return rgb, normal_map(height, strength), np.clip(np.full((S, S), rough_v) + (1 - ao) * 0.1, 0.6, 1.0), metres


# --- metal i skóra ciała -----------------------------------------------------------------------------

def steel(rng):
    """Kuta stal: młotkowanie, rysy, wżery i rdza w zagłębieniach (jasna, barwę nadaje kolor wierzchołka)."""
    f1, _f2, val = worley(rng, 9, warp=6.0)
    height = -np.sqrt(np.clip(1 - f1 * 1.2, 0, 1)) * 1.4 + fbm(rng, 40, 3) * 0.4
    pits = step(1.6, 2.6, noise(rng, 2.2))
    sc = Canvas()
    for _ in range(160):
        x, y, a, ln = rng.uniform(0, S), rng.uniform(0, S), rng.normal(0.6, 0.5), rng.uniform(10, 70)
        sc.line([(x, y), (x + math.cos(a) * ln, y + math.sin(a) * ln)], 1, int(rng.uniform(80, 220)))
    s = sc.array(0.5)
    height = height - pits * 0.8 - s * 0.3
    rust = step(0.5, 1.7, fbm(rng, 45, 5) - height * 0.25)
    tone = 0.86 + 0.06 * fbm(rng, 30, 4) + (val - 0.5) * 0.05 + s * 0.12 - pits * 0.3
    rgb = np.repeat(tone[..., None], 3, axis=2) * occlusion(height, 0.25)[..., None]
    rgb = mix(rgb, hex_rgb("#8a5a36"), rust * 0.75)
    rgb = mix(rgb, hex_rgb("#3a3430"), pits * 0.7)
    rough = np.clip(0.44 + rust * 0.4 + pits * 0.2 - s * 0.06 + 0.04 * noise(rng, 8.0), 0.38, 0.95)
    return np.clip(rgb, 0, 1), normal_map(height, 1.6), rough


def chainmail(rng):
    """Kolczuga: rzędy zachodzących kółek (16 x 16 oczek w kaflu)."""
    step_px = S // 16
    im = Image.new("L", (S * 2, S * 2), 45)
    d = ImageDraw.Draw(im)
    for row in range(-1, 17):
        for col in range(-1, 17):
            x = (col + 0.5 * (row % 2)) * step_px * 2
            y = row * step_px * 2
            box = [x + 4, y - 2, x + step_px * 2 - 4, y + step_px * 2.6]
            d.ellipse([box[0] + 4, box[1] + 5, box[2] + 4, box[3] + 5], outline=20, width=11)
            d.ellipse(box, outline=165, width=10)
            d.arc(box, 190, 300, fill=240, width=6)
    g = np.asarray(im.resize((S, S), Image.LANCZOS)).astype(float) / 255.0
    height = g * 3.0
    g = np.clip(g + 0.04 * noise(rng, 1.0), 0, 1)
    rgb = np.repeat(g[..., None], 3, axis=2)
    rgb = mix(rgb, hex_rgb("#5a3c28"), step(0.6, 1.8, fbm(rng, 40, 4)) * 0.45)
    return np.clip(rgb, 0, 1), normal_map(height, 1.2), np.clip(0.48 + (1 - g) * 0.3, 0.4, 0.9)


def skin_tile(tone_hex, rng, scars=0, stubble=0.0):
    """Kafelkowalna skóra: plamy barwne, naczynka, pory, brud; opcjonalnie blizny i zarost."""
    tone = hex_rgb(tone_hex)
    rgb = tone * (1.0 + 0.040 * fbm(rng, 45, 4) + 0.022 * noise(rng, 5.0) + 0.02 * noise(rng, 1.1))[..., None]
    rgb = rgb * (1.0 + np.clip(noise(rng, 16.0) - 0.3, 0, 2)[..., None] * np.array([0.025, -0.030, -0.028]))
    f1, f2, _ = worley(rng, 64, warp=2.0)
    pores = 1.0 - step(0.0, 0.2, f2 - f1)
    rgb = rgb * (1.0 - 0.05 * pores)[..., None]
    height = -pores * 0.3 + noise(rng, 6.0) * 0.15
    if scars:
        light, dark = Canvas(), Canvas()
        for _ in range(scars):
            x, y, a, ln = rng.uniform(0, S), rng.uniform(0, S), rng.uniform(0, math.pi), rng.uniform(50, 130)
            pts = [(x, y), (x + math.cos(a) * ln * 0.5 - math.sin(a) * 9, y + math.sin(a) * ln * 0.5 + math.cos(a) * 9),
                   (x + math.cos(a) * ln, y + math.sin(a) * ln)]
            dark.line(pts, 10)
            light.line(pts, 5)
        light, dark = light.array(1.5), dark.array(2.5)
        rgb = rgb * (1.0 - 0.16 * dark * (1 - light))[..., None] * (1.0 + light[..., None] * np.array([0.18, 0.08, 0.07]))
        height = height + light * 0.8
    if stubble:
        hairs = step(0.5, 1.6, noise(rng, 0.8)) * stubble
        rgb = mix(rgb, rgb * np.array([0.80, 0.83, 0.88]), np.full((S, S), stubble))
        rgb = mix(rgb, hex_rgb("#2a1e18"), hairs * 0.9)
    return np.clip(rgb, 0, 1), normal_map(height, 1.4), np.clip(0.66 + pores * 0.1, 0.6, 0.85)
