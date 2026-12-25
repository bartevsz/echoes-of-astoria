#!/usr/bin/env python3
"""Biblioteka tekstur budynków rysowana od nowa (numpy, szum okresowy). Z arkusza koncepcyjnego nie jest czytany
ani kopiowany żaden piksel: przejęte są tylko układy (motywy) i średni kolor kafli (stałe MEAN niżej).

Dla każdego materiału: wysokość -> normalna (OpenGL) i okluzja w szczelinach, albedo z warstwami brudu i mchu,
szorstkość z zawilgoceniem we wgłębieniach i pionowymi zaciekami. Nazwy, ścieżki i kafelkowanie jak dotąd
(materiały .tres bez zmian). Uruchomienie: python3 assets/textures/buildings/build_material_library.py [slug...]
"""
import os
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "blender"))
import terrain_v2_textures as tv  # noqa: E402

N = tv.N
V, U = np.mgrid[0:N, 0:N] / N   # v w dół obrazu, u w prawo, 0..1

# Średni kolor sRGB (0..1): kierunek palety.
MEAN = {
    "wall_halftimber": (0.396, 0.353, 0.294), "wall_fieldstone": (0.275, 0.267, 0.230),
    "wall_crumblingplaster": (0.553, 0.519, 0.456), "wall_brick": (0.315, 0.247, 0.203),
    "wall_shingle": (0.309, 0.268, 0.215), "roof_slate": (0.266, 0.285, 0.296),
    "roof_claytile": (0.359, 0.261, 0.196), "roof_shingle": (0.279, 0.256, 0.216),
    "roof_thatch": (0.361, 0.295, 0.208), "roof_metal": (0.316, 0.272, 0.235),
    "door_oak": (0.316, 0.262, 0.212), "door_oak_panel": (0.29, 0.24, 0.20), "foundation": (0.342, 0.333, 0.291),
    "wattle": (0.378, 0.318, 0.243), "timber_charred": (0.162, 0.163, 0.164), "window_leaded": (0.306, 0.298, 0.264),
    "window_glass": (0.20, 0.23, 0.23),
}


def c(r, g, b):
    return np.array([r, g, b]) / 255.0


def flat(col, tone=None):
    out = np.zeros((N, N, 3)) + col
    if tone is not None:
        out = np.clip(out * tone[..., None], 0, 1)
    return out


def mix(a, b, t):
    return a + (b - a) * np.clip(t, 0, 1)[..., None]


def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def fbm(base, seed, octaves=4, gain=0.55):
    return tv.fbm(base, octaves, seed, gain)


def aniso(x, y, seed, octaves=3):
    return tv.fbm_aniso(x, y, octaves, seed)


def cracks(base, seed, amount=50, lo=0.90, hi=0.975):
    line = smooth(lo, hi, 1 - np.abs(tv.warp(fbm(base, seed), amount, seed + 1) * 2 - 1))
    return line * smooth(0.45, 0.62, fbm(4, seed + 2))


class Surface:
    def __init__(self, col, seed):
        self.alb = flat(col)
        self.h = np.zeros((N, N))
        self.rough = np.full((N, N), 0.9)
        self.seed = seed

    def paint(self, mask, col, h=None, rough=None):
        self.alb = mix(self.alb, col, mask)
        m = np.clip(mask, 0, 1)
        if h is not None:
            self.h = self.h * (1 - m) + h * m
        if rough is not None:
            self.rough = self.rough * (1 - m) + rough * m


# --- elementy ---------------------------------------------------------------------------------------
def stone_grain(seed, base, spread=0.35):
    """Albedo i wysokość kamienia: bryłowatość, ziarno, pory, spękania."""
    mass = fbm(7, seed, 5)
    grain = fbm(48, seed + 1, 3)
    crack = cracks(5, seed + 2, 50, 0.88, 0.97)
    pits = smooth(0.68, 0.78, fbm(40, seed + 5, 2))
    tone = 1 + (mass - 0.5) * spread * 2.2 + (grain - 0.5) * spread
    alb = np.clip(base * (tone * (1 - crack * 0.4 - pits * 0.22))[..., None], 0, 1)
    h = mass * 0.45 + grain * 0.08 - crack * 0.18 - pits * 0.07
    return alb, h


def masonry(seed, rows, per_row, mortar_col, stone_cols, gap=0.012, round_=0.035, wobble=0.0, jitter=0.35, bulge=0.7):
    """Rzędy kamieni lub cegieł o różnej szerokości. Zwraca Surface i maskę zaprawy."""
    rng = np.random.default_rng(seed)
    u = U + (fbm(6, seed + 3) - 0.5) * wobble
    v = V + (fbm(6, seed + 4) - 0.5) * wobble
    vv = (v * rows + 0.5) % rows
    r = np.floor(vv).astype(int) % rows
    fv = (vv % 1.0) / rows
    k = per_row
    edge_u = np.zeros((N, N))
    ids = np.zeros((N, N), dtype=int)
    for row in range(rows):
        edges = np.sort(((np.arange(k) + rng.uniform(-jitter, jitter, k) + rng.random()) / k) % 1.0)
        m = r == row
        uu = u[m] % 1.0
        i = np.searchsorted(edges, uu) % k
        edge_u[m] = np.minimum((uu - edges[(i - 1) % k]) % 1.0, (edges[i] - uu) % 1.0)
        ids[m] = row * k + i
    edge_v = np.minimum(fv, 1.0 / rows - fv)
    du = np.clip(round_ - edge_u, 0, None)
    dv = np.clip(round_ - edge_v, 0, None)
    dist = np.where((du > 0) & (dv > 0), round_ - np.hypot(du, dv), np.minimum(edge_u, edge_v))
    dist = dist + (fbm(24, seed + 5, 3) - 0.5) * gap * 2.2
    body = smooth(gap * 0.35, gap * 1.15, dist)
    s = Surface(mortar_col, seed)
    mgrain = fbm(96, seed + 6, 2)
    s.alb = np.clip(s.alb * (0.8 + mgrain * 0.45)[..., None], 0, 1)
    s.h = mgrain * 0.12
    pick = rng.integers(0, len(stone_cols), rows * k)
    bright = rng.uniform(0.82, 1.16, rows * k)
    tilt = rng.uniform(-1, 1, (rows * k, 2))
    base = np.array(stone_cols)[pick][ids] * bright[ids][..., None]
    salb, sh = stone_grain(seed + 10, 1.0)
    face = smooth(0.0, bulge * 0.06 + 0.01, dist)
    h = 0.45 + face * bulge + sh * 0.75 + tilt[ids, 0] * ((u * k + 0.37) % 1.0 - 0.5) * 0.12 + tilt[ids, 1] * (fv * rows - 0.5) * 0.12
    s.paint(body, np.clip(base * salb, 0, 1), h, 0.86)
    return s, 1 - body


def planks(seed, count, col, horizontal=False, gap=0.004, grain=1.0):
    """Deski ze słojami, sękami i pęknięciami. Zwraca Surface i maskę szczelin."""
    rng = np.random.default_rng(seed)
    a, b = (V, U) if horizontal else (U, V)       # a: w poprzek desek, b: wzdłuż
    aa = a + (fbm(3, seed) - 0.5) * 0.012
    x = (aa * count + 0.5) % count
    i = np.floor(x).astype(int) % count
    fx = x % 1.0
    edge = np.minimum(fx, 1 - fx) / count
    g = aniso(3, 64, seed + 1, 4) if horizontal else aniso(64, 3, seed + 1, 4)
    g2 = aniso(2, 24, seed + 2) if horizontal else aniso(24, 2, seed + 2)
    g = tv.warp(g, 22, seed + 3)
    streak = smooth(0.56, 0.72, g)
    split = smooth(0.90, 0.97, 1 - np.abs(tv.warp(g2, 30, seed + 4) * 2 - 1)) * smooth(0.55, 0.7, fbm(5, seed + 5))
    tone = rng.uniform(0.78, 1.18, count)[i] * (1 + (g2 - 0.5) * 0.7 * grain) * (1 - streak * 0.28 * grain) * (1 - split * 0.45)
    s = Surface(col, seed)
    s.alb = np.clip(s.alb * tone[..., None], 0, 1)
    body = smooth(gap * 0.4, gap * 1.4, edge + (fbm(32, seed + 6) - 0.5) * gap)
    s.h = 0.6 + g * 0.22 * grain - streak * 0.1 - split * 0.25 + smooth(0, 0.012, edge) * 0.2
    s.rough = 0.82 - (g2 - 0.5) * 0.15
    for k, (kx, ky) in enumerate(rng.random((count, 2))):
        centre = ((k % count + 0.25 + 0.5 * kx) - 0.5) / count % 1.0
        da = (aa - centre + 0.5) % 1.0 - 0.5
        db = (b - ky + 0.5) % 1.0 - 0.5
        d = np.hypot(da * 2.4, db)
        ring = smooth(0.05, 0.0, d)
        s.alb = s.alb * (1 - ring * (0.45 + 0.2 * np.sin(d * 420)))[..., None]
        s.h -= ring * 0.12
    s.paint(1 - body, flat(col * 0.22), 0.0, 0.95)
    return s, 1 - body


def iron(s, mask, height, seed, rust=0.5):
    """Kute żelazo na powierzchni: ślady młotka, rdza w zagłębieniach."""
    hammer = fbm(28, seed, 3)
    r = smooth(0.55, 0.75, fbm(10, seed + 1, 4)) * rust
    col = mix(flat(c(58, 58, 62), 0.75 + hammer * 0.5), flat(c(96, 58, 36)), r)
    s.paint(mask, col, height + hammer * 0.12, 0.45)
    s.rough = np.where(mask > 0.5, 0.42 + r * 0.45, s.rough)


def rivet(s, x, y, rad, seed):
    d = np.hypot((U - x + 0.5) % 1.0 - 0.5, (V - y + 0.5) % 1.0 - 0.5) / rad
    s.alb = s.alb * (1 - smooth(0.95, 1.25, d) * smooth(1.7, 1.25, d) * 0.35)[..., None]
    iron(s, smooth(1.15, 0.95, d), 1.15 + np.sqrt(np.clip(1 - d * d, 0, 1)) * 0.6, seed, 0.3)


def overlapping(seed, rows, per_row, cols, ragged, tip_round=0.0, width_jitter=0.3, grain=True):
    """Łuski dachu (łupek, gont): wyższy rząd zachodzi na niższy, dolny brzeg płytek nierówny."""
    rng = np.random.default_rng(seed)
    k = per_row
    u = (U + (fbm(5, seed + 1) - 0.5) * 0.008) % 1.0
    jag = (fbm(40, seed + 4, 2) - 0.5) * 0.2 / rows
    s = Surface(c(34, 30, 27), seed)
    g = tv.warp(aniso(48, 3, seed + 2, 4), 12, seed + 3) if grain else fbm(14, seed + 2, 5)
    layers = []
    for row in range(rows):
        edges = np.sort(((np.arange(k) + rng.uniform(-width_jitter, width_jitter, k) + (row % 2) * 0.5) / k) % 1.0)
        i = np.searchsorted(edges, u) % k
        lo, hi = edges[(i - 1) % k], edges[i]
        eu = np.minimum((u - lo) % 1.0, (hi - u) % 1.0)
        centre = np.clip(eu / np.maximum(((hi - lo) % 1.0) * 0.5, 1e-4), 0, 1)
        length = (1.0 + rng.uniform(0.15, 0.15 + ragged, k)[i]) / rows
        t = (V - (row - 0.5) / rows) % 1.0         # w dół od górnej krawędzi rzędu
        bottom = length - tip_round * centre ** 0 * (1 - centre) ** 2 / rows + jag
        inside = smooth(0.0, 0.004, bottom - t) * smooth(0.0016, 0.0042, eu)
        layers.append((inside, np.clip(t * rows, 0, 1.5), i, rng.integers(0, len(cols), k), rng.uniform(0.78, 1.18, k), bottom - t, eu))
    # malarz per piksel: na wierzchu leży płytka, której górna krawędź jest najwyżej (największe tt), także na zawinięciu kafla
    colors, heights = [], []
    for inside, tt, i, pick, bright, to_tip, eu in layers:
        base = np.clip(np.array(cols)[pick][i] * (bright[i] * (1 + (g - 0.5) * 0.8))[..., None], 0, 1)
        colors.append(base * (0.78 + 0.22 * np.clip(tt * 1.6, 0, 1))[..., None])
        heights.append(0.25 + tt * 0.6 + g * 0.18 + smooth(0, 0.008, eu) * 0.08)
    tts = np.stack([l[1] for l in layers])
    order = np.argsort(tts, axis=0)
    inside = np.stack([l[0] for l in layers])
    colors, heights = np.stack(colors), np.stack(heights)
    top = np.full((N, N), -1.0)
    for rank in range(rows):
        k_ = order[rank][None]
        m = np.take_along_axis(inside, k_, 0)[0]
        col = np.take_along_axis(colors, k_[..., None], 0)[0]
        s.paint(m, col, np.take_along_axis(heights, k_, 0)[0], 0.8)
        top = np.where(m > 0.5, np.take_along_axis(tts, k_, 0)[0], top)
    for inside_k, tt, i, pick, bright, to_tip, eu in layers:
        shadow = smooth(-0.022, -0.001, to_tip) * (to_tip < 0.001) * (tt > top) * smooth(0.0016, 0.0042, eu)
        s.alb = s.alb * (1 - shadow * 0.55)[..., None]
    return s


# --- materiały --------------------------------------------------------------------------------------
def fieldstone():
    s, m = masonry(11, 8, 5, c(84, 76, 60), [c(96, 95, 88), c(82, 82, 78), c(104, 97, 82), c(70, 72, 70)],
                   gap=0.012, round_=0.05, wobble=0.07, jitter=0.45, bulge=1.0)
    return s, m, 0.45


def brick():
    s, m = masonry(23, 14, 6, c(104, 94, 80), [c(108, 64, 50), c(94, 58, 46), c(122, 76, 54), c(80, 54, 48)],
                   gap=0.0055, round_=0.008, wobble=0.012, jitter=0.12, bulge=0.45)
    return s, m, 0.12


def foundation():
    s, m = masonry(37, 4, 3, c(70, 66, 52), [c(108, 106, 94), c(96, 96, 88), c(116, 110, 94)],
                   gap=0.011, round_=0.03, wobble=0.025, jitter=0.3, bulge=0.9)
    return s, m, 0.35


def crumbling_plaster():
    s, m = masonry(41, 9, 6, c(120, 106, 84), [c(128, 122, 108), c(140, 122, 100), c(110, 108, 98)],
                   gap=0.01, round_=0.04, wobble=0.06, jitter=0.45, bulge=0.6)
    hole = tv.warp(fbm(3, 43, 5, 0.6), 30, 44)
    keep = smooth(0.455, 0.47, hole)
    grain = fbm(64, 45, 3)
    stain = fbm(5, 46, 5)
    crack = cracks(5, 47, 60, 0.93, 0.985)
    lip = keep * (1 - smooth(0.47, 0.50, hole))
    col = flat(c(178, 170, 151), (0.82 + stain * 0.36 + (grain - 0.5) * 0.18) * (1 - crack * 0.45) * (1 - lip * 0.12))
    s.paint(keep, col, 2.15 + grain * 0.1 + stain * 0.2 - crack * 0.3, 0.93)
    return s, m * (1 - keep) + crack * keep, 0.2


def plain_plaster(seed):
    grain = fbm(64, seed, 3)
    stain = fbm(4, seed + 1, 5)
    s = Surface(c(170, 160, 138), seed)
    s.alb = np.clip(s.alb * (0.76 + stain * 0.48 + (grain - 0.5) * 0.18)[..., None], 0, 1)
    crack = cracks(5, seed + 2, 70, 0.93, 0.985)
    patch = smooth(0.60, 0.62, tv.warp(fbm(4, seed + 5, 5), 30, seed + 6))
    s.alb = mix(s.alb, flat(c(128, 108, 82), 0.8 + grain * 0.4), patch)
    s.alb = s.alb * (1 - crack * 0.5)[..., None]
    s.h = 1.6 + grain * 0.12 + stain * 0.25 - crack * 0.35 - patch * 0.3
    return s, crack


def timber(vertical, seed):
    g = aniso(48, 3, seed, 4) if vertical else aniso(3, 48, seed, 4)
    g = tv.warp(g, 18, seed + 1)
    return flat(c(78, 62, 48), 0.55 + g * 0.95), g


def halftimber():
    s, m = plain_plaster(53)
    half = 0.036
    wob = (fbm(5, 54) - 0.5) * 0.012
    u, v = U + wob, V + wob

    def wrap(x):
        return np.abs((x + 0.5) % 1.0 - 0.5)

    diag1 = np.where((u > 0.5) & (v < 0.5), np.abs((u - 0.5) + v - 0.5) / np.sqrt(2), 1.0)
    diag2 = np.where((u < 0.5) & (v > 0.5), np.abs(u - (v - 0.5)) / np.sqrt(2), 1.0)
    beams = [(wrap(u), True), (wrap(u - 0.5), True), (diag1, False), (diag2, True), (wrap(v), False), (wrap(v - 0.5), False)]
    for k, (d, vertical) in enumerate(beams):
        col, g = timber(vertical, 60 + k * 3)
        body = smooth(half + 0.003, half - 0.003, d)
        shadow = smooth(half + 0.018, half, d) * (1 - body)
        s.alb = s.alb * (1 - shadow * 0.38)[..., None]
        s.paint(body, col * (0.82 + 0.18 * smooth(half, half * 0.6, d))[..., None], 2.6 + g * 0.35 + smooth(half, half * 0.7, d) * 0.3, 0.8)
        m = np.maximum(m * (1 - body), smooth(0.006, 0.0, np.abs(d - half)))
    for x, y in ((0.0, 0.0), (0.5, 0.0), (0.0, 0.5), (0.5, 0.5)):
        rivet(s, x + 0.001, y + 0.001, 0.011, 71)
    return s, m, 0.12


def shingle_wall():
    s = overlapping(81, 6, 7, [c(104, 88, 68), c(90, 78, 60), c(112, 94, 70)], 0.35)
    return s, 1 - smooth(0.15, 0.5, s.h), 0.3


def shingle_roof():
    s = overlapping(83, 7, 8, [c(94, 86, 70), c(80, 74, 62), c(100, 88, 68)], 0.45)
    return s, 1 - smooth(0.15, 0.5, s.h), 0.55


def slate():
    s = overlapping(87, 7, 6, [c(76, 84, 92), c(66, 74, 84), c(88, 92, 96), c(62, 68, 76)], 0.12, 0.25, 0.15, grain=False)
    s.rough = s.rough - 0.18
    return s, 1 - smooth(0.15, 0.5, s.h), 0.3


def clay_tile():
    rng = np.random.default_rng(91)
    cols_n, rows_n = 4, 4
    u = U + (fbm(5, 92) - 0.5) * 0.01
    x = (u * cols_n + 0.25) % cols_n
    i = np.floor(x).astype(int) % cols_n
    fx = x % 1.0
    v = V + (rng.random(cols_n)[i] - 0.5) * 0.03
    y = (v * rows_n + 0.5) % rows_n
    j = np.floor(y).astype(int) % rows_n
    fy = y % 1.0
    ridge = np.sqrt(np.clip(1 - ((fx - 0.42) / 0.42) ** 2, 0, 1))      # wypukła dachówka i rynienka
    channel = smooth(0.8, 0.95, fx) + smooth(0.05, 0.0, fx)
    tint = np.array([c(146, 82, 56), c(128, 70, 50), c(156, 96, 64), c(116, 72, 56)])[rng.integers(0, 4, (rows_n, cols_n))[j, i]]
    grain = fbm(24, 93, 5)
    s = Surface(c(0, 0, 0), 91)
    lip = smooth(0.86, 0.94, fy)
    under = smooth(0.14, 0.0, fy)
    s.alb = np.clip(tint * ((0.7 + grain * 0.6) * (0.55 + 0.45 * np.clip(ridge + 0.2, 0, 1)) * (1 - under * 0.55) * (1 + lip * 0.12))[..., None], 0, 1)
    s.h = ridge * 1.6 + fy * 0.9 + grain * 0.2 - channel * 0.3
    s.rough = 0.8 - grain * 0.12
    moss = smooth(0.55, 0.68, fbm(9, 94, 5)) * np.clip(channel + under * 1.4 + 0.15, 0, 1)
    s.paint(moss, flat(c(78, 84, 44), 0.6 + fbm(64, 95, 2) * 0.8), s.h + 0.18, 0.95)
    return s, under + channel * 0.6, 0.35


def thatch():
    s = Surface(c(54, 42, 28), 101)
    layers = 3
    y = (V * layers + (tv.vnoise_aniso(18, 3, 102) - 0.5) * 0.35 + 0.3) % layers
    t = y % 1.0                                    # 0 góra snopka, 1 postrzępiony dół
    straw = tv.warp(aniso(150, 6, 103), 26, 104)
    straw2 = tv.warp(aniso(96, 10, 105), 40, 106)
    blade = np.maximum(smooth(0.52, 0.72, straw), smooth(0.56, 0.74, straw2) * 0.85)
    col = mix(flat(c(84, 64, 40)), flat(c(176, 146, 96)), blade) * (0.72 + fbm(6, 107) * 0.55)[..., None]
    tip = smooth(0.78, 1.0, t + (tv.vnoise_aniso(120, 4, 108) - 0.5) * 0.35)
    shade = smooth(0.22, 0.0, t)
    s.alb = np.clip(col * (1 - shade * 0.6 - tip * 0.25)[..., None], 0, 1)
    s.h = t * 1.4 + blade * 0.55 - tip * 0.5
    s.rough = 0.95 - blade * 0.08
    cord = smooth(0.010, 0.004, np.abs((V - 0.53 + 0.5) % 1.0 - 0.5 + (fbm(8, 109) - 0.5) * 0.015))
    s.paint(cord, flat(c(70, 54, 36), 1.0 + 0.3 * np.sin(U * 2 * np.pi * 90)), 2.0, 0.9)
    return s, shade, 0.25


def metal_roof():
    s = Surface(c(96, 80, 68), 111)
    broad = fbm(4, 112, 6, 0.6)
    fine = fbm(48, 113, 3)
    drip = tv.warp(aniso(28, 3, 114, 4), 20, 115)
    s.alb = mix(mix(flat(c(92, 84, 78)), flat(c(118, 66, 38)), smooth(0.46, 0.62, broad + (drip - 0.5) * 0.5)),
                flat(c(72, 112, 104)), smooth(0.58, 0.72, fbm(5, 116, 5) + (drip - 0.5) * 0.35))
    s.alb = np.clip(s.alb * (0.8 + fine * 0.4)[..., None], 0, 1)
    s.h = broad * 0.25 + fine * 0.06
    s.rough = 0.45 + smooth(0.46, 0.62, broad) * 0.4 + (fine - 0.5) * 0.2
    seams = np.zeros((N, N))
    for x in (0.12, 0.62):
        d = np.abs((U - x + 0.5) % 1.0 - 0.5)
        s.h += np.sqrt(np.clip(1 - (d / 0.022) ** 2, 0, 1)) * 1.1
        seams = np.maximum(seams, smooth(0.033, 0.022, d) * (1 - smooth(0.022, 0.016, d)))
    for y, lo, hi in ((0.30, 0.12, 0.62), (0.80, 0.62, 1.12)):
        inside = ((U - lo) % 1.0) < (hi - lo)
        d = np.abs((V - y + 0.5) % 1.0 - 0.5)
        s.h += smooth(0.012, 0.008, d) * 0.5 * inside
        seams = np.maximum(seams, smooth(0.020, 0.012, d) * (1 - smooth(0.012, 0.008, d)) * inside)
        for x in np.arange(lo + 0.06, hi - 0.03, 0.11):
            rivet(s, x % 1.0, y, 0.012, 117)
    for x in (0.165, 0.575):
        for y in np.arange(0.07, 1.0, 0.16):
            rivet(s, x, y, 0.010, 118)
    s.alb = s.alb * (1 - seams * 0.45)[..., None]
    return s, seams, 0.1


def strap(s, y, x0, x1, half, seed, point=False):
    inside = smooth(x0 - 0.003, x0 + 0.003, U) * smooth(x1 + 0.003, x1 - 0.003, U) if x1 - x0 < 1 else 1.0
    taper = 1 - smooth(x1 - 0.08, x1, U) * 0.7 if point else 1.0
    d = np.abs((V - y + 0.5) % 1.0 - 0.5 + (fbm(6, seed) - 0.5) * 0.006)
    mask = smooth(half * taper + 0.003, half * taper - 0.003, d) * inside
    shadow = smooth(half * taper + 0.02, half * taper, d) * inside * (1 - mask)
    s.alb = s.alb * (1 - shadow * 0.45)[..., None]
    iron(s, mask, 1.3 + smooth(half, half * 0.4, d) * 0.25, seed + 1, 0.4)


def door_oak():
    s, m = planks(121, 6, c(104, 82, 62), gap=0.005)
    strap(s, 0.26, 0.0, 1.0, 0.045, 122)
    for x in np.arange(1 / 12, 1.0, 1 / 6):
        rivet(s, x, 0.26, 0.020, 124)
    return s, m, 0.1


def door_oak_panel():
    s, m = planks(131, 6, c(104, 82, 62), gap=0.005)
    for y in (0.17, 0.79):
        strap(s, y, 0.10, 0.92, 0.038, 132, True)
        for x in np.arange(0.17, 0.82, 0.13):
            rivet(s, x, y, 0.017, 134)
        iron(s, smooth(0.028, 0.022, np.abs(U - 0.105)) * smooth(0.075, 0.068, np.abs(V - y)), 1.5, 135)
    d = np.hypot(U - 0.80, V - 0.56)
    iron(s, smooth(0.045, 0.038, d), 1.5 + smooth(0.045, 0.0, d) * 0.4, 136)
    ring = np.hypot(U - 0.80, V - 0.615)
    iron(s, smooth(0.016, 0.010, np.abs(ring - 0.055)), 2.0, 137, 0.3)
    frame = np.maximum(np.maximum(smooth(0.085, 0.078, U), smooth(0.945, 0.952, U)), smooth(0.035, 0.028, V))
    col, g = timber(True, 138)
    s.paint(frame, col * 0.8, 1.7 + g * 0.3, 0.85)
    return s, m, 0.05


def charred():
    s, m = planks(141, 6, c(46, 45, 46), horizontal=True, gap=0.006, grain=0.8)
    f1, f2, _ids = tv.voronoi(22, 143, 1.0)
    cell = tv.warp(f2 - f1, 24, 144)
    burn = smooth(0.42, 0.58, fbm(4, 145, 5))
    crack = smooth(0.12, 0.02, cell) * burn
    s.alb = s.alb * ((1 - crack * 0.72) * (1 + smooth(0.1, 0.4, cell) * burn * 0.35))[..., None]
    s.h += smooth(0.0, 0.25, cell) * burn * 0.45 - crack * 0.4
    ash = smooth(0.62, 0.78, fbm(8, 146, 5))
    s.alb = mix(s.alb, flat(c(98, 96, 92), 0.7 + fbm(64, 147) * 0.6), ash * 0.55)
    s.rough = 0.62 + crack * 0.3 + ash * 0.3
    return s, np.maximum(m, crack), 0.05


def wattle():
    s = Surface(c(30, 24, 18), 151)
    x_posts, rows = 6, 18
    g = tv.warp(aniso(3, 64, 152, 4), 10, 153)
    for r in range(rows):
        y = (r + 0.5) / rows + (fbm(5, 154 + r % 5) - 0.5) * 0.022
        d = np.abs((V - y + 0.5) % 1.0 - 0.5)
        half = 0.42 / rows
        wave = np.cos((U * x_posts + r * 0.5) * 2 * np.pi)          # przeplot: raz przed, raz za słupkiem
        rod = smooth(half, half - 0.004, d)
        round_ = np.sqrt(np.clip(1 - (d / half) ** 2, 0, 1))
        col = flat(c(118, 98, 72), 0.45 + g * 0.7 + round_ * 0.35 + wave * 0.12)
        s.paint(rod, col, 0.5 + round_ * 0.45 + wave * 0.3, 0.88)
    post_grain = aniso(48, 3, 155)
    for k in range(x_posts):
        d = np.abs((U - (k + 0.5) / x_posts + 0.5) % 1.0 - 0.5)
        front = smooth(-0.1, -0.4, np.cos((np.floor((V * rows + 0.5) % rows) * 0.5 + (k + 0.5)) * 2 * np.pi))
        s.paint(smooth(0.017, 0.012, d) * front, flat(c(94, 76, 56), 0.6 + post_grain * 0.8), 1.35, 0.88)
    keep = smooth(0.485, 0.50, tv.warp(fbm(3, 156, 5, 0.6), 36, 157))
    straw = smooth(0.62, 0.74, tv.warp(aniso(120, 14, 158), 50, 159))
    grain = fbm(48, 160, 4)
    crack = cracks(6, 161, 50, 0.93, 0.985)
    col = flat(c(146, 122, 88), 0.72 + grain * 0.5 + fbm(4, 163) * 0.25)
    col = mix(col, flat(c(184, 160, 108)), straw * 0.6) * (1 - crack * 0.45)[..., None]
    s.paint(keep, col, 2.0 + grain * 0.25 - crack * 0.35, 0.94)
    return s, (1 - smooth(0.1, 0.45, s.h)) * (1 - keep) + crack * keep, 0.1


def leaded(seed, cells_n):
    """Szkło w ołowianych rombach: albedo i wysokość."""
    a = (U * cells_n + V * cells_n) % 1.0
    b = (U * cells_n - V * cells_n) % 1.0
    d = np.minimum(np.minimum(a, 1 - a), np.minimum(b, 1 - b))
    lead = smooth(0.09, 0.05, d)
    wave = fbm(12, seed, 4)
    glass = mix(flat(c(52, 70, 70)), flat(c(112, 128, 116)), fbm(5, seed + 1, 5) * 1.4 - 0.2)
    glass = mix(glass * (0.82 + wave * 0.36)[..., None], flat(c(40, 40, 38)), lead)
    return glass, wave * 0.35 + lead * 0.8


def window_stone():
    s, m = masonry(171, 9, 5, c(84, 78, 64), [c(122, 116, 100), c(106, 102, 90), c(136, 128, 108)],
                   gap=0.008, round_=0.02, wobble=0.02, jitter=0.3, bulge=0.7)
    ax, ay = np.abs(U - 0.5), np.abs(V - 0.54)
    frame = smooth(0.228, 0.222, ax) * smooth(0.36, 0.354, ay)
    opening = smooth(0.166, 0.160, ax) * smooth(0.295, 0.289, ay)
    salb, sh = stone_grain(172, c(132, 126, 110), 0.3)
    joint = np.abs(((V - 0.18) * 7.4) % 1.0 - 0.5) / 7.4
    jline = smooth(0.0035, 0.001, 0.5 / 7.4 - joint) * (ax > 0.166)
    jline = np.maximum(jline, smooth(0.0035, 0.001, np.abs(ax - 0.06)) * (ay > 0.295))
    s.paint(frame, np.clip(salb * (1 - jline * 0.5)[..., None], 0, 1), 1.9 + sh * 0.6 - jline * 0.5, 0.86)
    glass, gh = leaded(173, 9)
    s.paint(opening, glass, 0.3 + gh * 0.4, 0.25)
    for x in np.linspace(0.34, 0.66, 5):
        iron(s, smooth(0.0065, 0.004, np.abs(U - x)) * opening, 1.0, 174, 0.35)
    for y in (0.39, 0.54, 0.69):
        iron(s, smooth(0.0065, 0.004, np.abs(V - y)) * opening, 1.05, 175, 0.35)
    shade = smooth(0.0, 0.035, 0.295 - ay) * smooth(0.0, 0.03, 0.166 - ax)
    s.alb = mix(s.alb, s.alb * 0.5, opening * (1 - shade))
    sill = smooth(0.25, 0.244, ax) * smooth(0.028, 0.022, np.abs(V - 0.875))
    s.paint(sill, salb, 2.6 + sh * 0.4, 0.8)
    return s, m * (1 - frame), 0.3


def window_glass():
    s = Surface(c(0, 0, 0), 181)
    s.alb, s.h = leaded(182, 4)
    lead = smooth(0.55, 0.75, s.h)
    s.rough = 0.16 + lead * 0.45 + (fbm(16, 183) - 0.5) * 0.12
    bar = np.minimum(np.minimum(U % 0.5, 0.5 - U % 0.5), np.minimum(V % 0.5, 0.5 - V % 0.5))
    iron(s, smooth(0.022, 0.017, bar), 1.3, 184, 0.35)
    return s, lead, 0.0


# slug: (funkcja, siła normalnej)
BUILD = {
    "wall_halftimber": (halftimber, 3.0), "wall_fieldstone": (fieldstone, 6.0),
    "wall_crumblingplaster": (crumbling_plaster, 3.5), "wall_brick": (brick, 4.0),
    "wall_shingle": (shingle_wall, 5.0), "roof_slate": (slate, 5.0), "roof_claytile": (clay_tile, 4.5),
    "roof_shingle": (shingle_roof, 5.0), "roof_thatch": (thatch, 4.0), "roof_metal": (metal_roof, 3.0),
    "door_oak": (door_oak, 3.5), "door_oak_panel": (door_oak_panel, 3.5), "foundation": (foundation, 6.5),
    "wattle": (wattle, 4.0), "timber_charred": (charred, 4.5), "window_leaded": (window_stone, 4.0),
    "window_glass": (window_glass, 1.5),
}


def blur(a, radius):
    """Okresowy box-blur (dwa przebiegi)."""
    for _ in range(2):
        for ax in (0, 1):
            acc = sum(np.roll(a, k, ax) for k in range(-radius, radius + 1)) if radius < 3 else None
            if acc is None:
                padded = np.concatenate([a.take(range(N - radius - 1, N), ax), a, a.take(range(radius), ax)], ax)
                cs = np.cumsum(padded, axis=ax)
                acc = cs.take(range(2 * radius + 1, N + 2 * radius + 1), ax) - cs.take(range(0, N), ax)
            a = acc / (2 * radius + 1)
    return a


def finish(slug, s, crevice, moss_amount, strength):
    h = blur(s.h, 1)
    cav = blur(h, 14) - h
    ao = 1 - np.clip(cav * 0.9, 0, 0.42) - np.clip(crevice, 0, 1) * 0.12
    wear = np.clip(-cav * 0.5, 0, 0.14)
    alb = np.clip(s.alb * (ao + wear)[..., None], 0, 1)
    alb = alb * (0.86 + fbm(3, s.seed + 200, 5) * 0.28)[..., None]
    mo = np.zeros((N, N))
    if moss_amount > 0:
        mo = smooth(0.50, 0.66, fbm(6, s.seed + 201, 5)) * np.clip(crevice * 1.2 + cav * 1.5, 0, 1) * moss_amount * 1.6
        mo = np.maximum(mo, smooth(0.66, 0.76, fbm(9, s.seed + 202, 5)) * moss_amount * 0.6)
        alb = mix(alb, flat(c(82, 90, 46), 0.6 + fbm(72, s.seed + 203, 2) * 0.8), np.clip(mo, 0, 0.85))
    # zawilgocenie: zacieki i woda w szczelinach ciemnieją i błyszczą; mech zostaje matowy
    drip = aniso(20, 3, s.seed + 204, 4)
    wet = smooth(0.50, 0.70, drip * 0.55 + fbm(4, s.seed + 205, 4) * 0.45 + np.clip(cav, 0, 0.3) * 0.6)
    wet = wet * (1 - np.clip(mo, 0, 1))
    alb = alb * (1 - wet * 0.14)[..., None]
    rough = np.clip(s.rough + (fbm(96, s.seed + 206, 2) - 0.5) * 0.1 - wet * 0.28 + mo * 0.1, 0.12, 0.98)
    target = np.array(MEAN[slug])
    for _ in range(5):
        alb = np.clip(alb * (target / np.maximum(alb.reshape(-1, 3).mean(0), 1e-4)), 0, 1)
    dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * strength * 3.0
    dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * strength * 3.0
    n = np.stack([-dx, dy, np.ones_like(dx)], 2)        # OpenGL: +Y w górę obrazu
    n /= np.linalg.norm(n, axis=2, keepdims=True)
    return alb, n * 0.5 + 0.5, rough


def save_png(arr, path):
    tmp = path + ".tmp.png"                              # zapis atomowy (otwarty edytor)
    Image.fromarray((np.clip(arr, 0, 1) * 255 + 0.5).astype(np.uint8)).save(tmp, format="PNG", optimize=True)
    os.replace(tmp, path)


def main():
    only = sys.argv[1:]
    for slug, (fn, strength) in BUILD.items():
        if only and slug not in only:
            continue
        s, crevice, moss = fn()
        alb, nrm, rough = finish(slug, s, crevice, moss, strength)
        for kind, arr in (("albedo", alb), ("normal", nrm), ("roughness", rough)):
            save_png(arr, os.path.join(HERE, "%s_%s.png" % (slug, kind)))
        print(slug, "szorstkosc %.2f" % rough.mean(), flush=True)


if __name__ == "__main__":
    main()
