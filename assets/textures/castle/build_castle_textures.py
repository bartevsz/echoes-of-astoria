#!/usr/bin/env python3
"""Tekstury i materiały zamku rysowane od nowa (numpy: szum widmowy, bloki, wysokość w metrach). Żaden koncept ani
atlas nie jest czytany. Deterministyczne: stałe ziarna, brak zegara.

Każdy slot: albedo, normalna (OpenGL), szorstkość, a dla metali metaliczność i dla świecących emisja; do tego .import
i materials/castle/<slot>.tres z uv1_scale liczonym z rozmiaru kafla w metrach (UV modelu: 1 jednostka = 2 m).

Uruchomienie: python3 assets/textures/castle/build_castle_textures.py [slot lub slug ...]
Obrazy o stałym układzie 0..1 (gobeliny, dywany, witraż, mapa, księgi, herb) są w castle_pictures.py.
"""
import sys

import numpy as np

import castle_core as cc
from castle_core import N, Canvas, Mat, bake, c, lum, mix, smooth, tint


# --- elementy wspólne -------------------------------------------------------------------------------
def courses(w, h, heights, seed, lengths, min_off=0.14):
    """Warstwy muru: prostokąty bloków o losowych długościach; spoiny pionowe mijają się między warstwami."""
    rng = np.random.default_rng(seed)
    hs = np.asarray(heights, dtype=float) * h / np.sum(heights)
    rects, prev, y = [], None, 0.0
    for course in hs:
        best, score = None, -1.0
        for _ in range(400):
            row = []
            while sum(row) < w - lengths[0] * 0.5:
                row.append(rng.uniform(*lengths))
            row = np.array(row) * w / np.sum(row)
            if row.max() > lengths[1] * 1.12 or row.min() < lengths[0] * 0.88:
                continue
            xs = (np.cumsum(row) + rng.random() * w) % w
            gap = 1.0 if prev is None else np.min(np.abs((xs[:, None] - prev[None] + w / 2) % w - w / 2))
            if gap > score:
                best, score = (xs, row), gap
            if gap > min_off:
                break
        xs, row = best
        rects += [(x - ln, y, x, y + course) for x, ln in zip(xs, row)]
        prev = xs
        y += course
    return rects


def spread(rng, count, lo, hi):
    """Równomiernie rozłożone, potasowane wartości: żaden blok nie wyróżnia się na tyle, by zdradzić kafel."""
    return rng.permutation(np.linspace(lo, hi, count))


def warm_cool(rng, n, amount):
    """Skorelowana różnica odcienia (ciepły-chłodny); niezależne kanały dawały zielone i fioletowe kamienie."""
    t = spread(rng, n, -1, 1)
    return 1 + np.stack([t, t * 0.15, -t * 1.3], 1) * amount


def chisel(k, seed, ids, lx, ly, hw, hh, count, spacing=0.02, margin=0.028):
    """Ślady dłuta i kilofka na licu bloków (metry) oraz obrzeże kute prostopadle do krawędzi."""
    rng = np.random.default_rng(seed)
    ang = np.deg2rad(rng.uniform(28, 62, count)) * rng.choice([-1, 1], count)
    kind = rng.permutation(np.arange(count) % 5)                  # 0-2 dłuto, 3 kilofek, 4 gładki
    ca, sa = np.cos(ang)[ids], np.sin(ang)[ids]
    t, s = lx * ca + ly * sa, -lx * sa + ly * ca
    bend = k.gn(0.16, seed + 1, 2.4) * 0.006
    phase = (t + bend + rng.random(count)[ids] * 0.1) / spacing
    f = phase - np.floor(phase)
    ridge = np.where(f < 0.72, f / 0.72, (1 - f) / 0.28)            # niesymetryczny ślad ostrza
    lane = np.sin(2 * np.pi * (s / 0.085 + np.floor(phase) * 0.37 + rng.random(count)[ids]))
    ridge = (ridge - 0.5) * smooth(-0.9, 0.2, lane + k.gn(0.06, seed + 2) * 0.5)
    worn = smooth(-0.9, 0.9, k.gn(0.22, seed + 3))
    peck = -smooth(0.9, 2.0, k.gn(0.018, seed + 4, 1.4)) * 1.1
    out = np.where(kind[ids] <= 2, ridge * worn, np.where(kind[ids] == 3, peck * (0.4 + 0.6 * worn), ridge * 0.2 * worn))
    drafted = (rng.permutation(np.arange(count) % 3) == 0)[ids]
    ex, ey = hw - np.abs(lx), hh - np.abs(ly)
    edge = np.minimum(ex, ey)
    along = np.where(ex < ey, ly, lx)
    comb = np.sin(2 * np.pi * (along + bend) / (spacing * 0.8)) * 0.35 * worn
    m = smooth(margin + 0.003, margin - 0.003, edge) * drafted
    return out * (1 - m) + (comb - 0.7) * m


def stone_face(k, seed, scale=1.0):
    """Kamień: (jasność 0..., wysokość w m) z plamami, warstwowaniem osadu, ziarnem i porami."""
    mott = k.gn(0.30 * scale, seed, 2.0)
    grain = k.gn(0.02, seed + 1, 1.2)
    bed = k.gn(0.12 * scale, seed + 2, 2.0, sx=7.0, ang=0.05)
    pit_zone = smooth(-0.3, 1.2, k.gn(0.35 * scale, seed + 3, 2.0))
    pits = smooth(1.75, 2.5, k.gn(0.016, seed + 4, 2.2)) * pit_zone
    tone = 1 + mott * 0.045 + bed * 0.030 + grain * 0.038 - pits * 0.22
    h = k.gn(0.20 * scale, seed + 5, 2.6) * 0.0016 + grain * 0.00022 - pits * 0.0022
    return tone, h


def streaks(k, seed, length=9.0, scale=0.16):
    """Pionowe zacieki 0..1 (nieregularne, zanikające ku dołowi)."""
    a = k.gn(scale, seed, 2.3, sy=length)
    b = k.gn(scale * 0.45, seed + 1, 2.2, sy=length * 1.6)
    zone = k.gn(0.9, seed + 2, 2.2, sy=1.6)
    return smooth(0.4, 1.9, a * 0.8 + b * 0.35 + zone * 0.6)


def moss_colour(k, seed):
    n = k.gn(0.05, seed, 1.6)
    return mix(tint(c(62, 68, 38)), tint(c(98, 102, 58)), 0.45 + n * 0.28) * (1 + k.gn(0.012, seed + 1, 1.0) * 0.16)[..., None]


def wall(k, seed, rects, cols, joint, depth, arris, radius, wob, tool, bright=0.10, hue=0.02, face=1.0, scale=1.0):
    """Mur z bloków: (Mat, słownik pól pomocniczych)."""
    rng = np.random.default_rng(seed)
    n = len(rects)
    wx, wy = k.gn(0.5, seed + 1, 2.6) * wob, k.gn(0.5, seed + 2, 2.6) * wob
    fine = k.gn(0.05, seed + 3, 1.9)
    d, ids, lx, ly, hw, hh = k.blocks(rects, wx, wy, radius * rng.uniform(0.6, 1.5, n))
    d = d + fine * joint * 0.16
    chip = smooth(1.25, 2.1, k.gn(0.075, seed + 4, 1.9)) * np.exp(-np.maximum(d, 0) / (arris * 1.8))
    e = d - joint * 0.5 - chip * joint * 0.9
    body = smooth(-k.dx * 0.9, k.dx * 0.9, e)
    pal = np.asarray(cols)
    pick = rng.permutation(np.arange(n) % len(pal))
    base = pal[pick] * spread(rng, n, 1 - bright, 1 + bright)[:, None]
    base = base * warm_cool(rng, n, hue)
    tone, sh = stone_face(k, seed + 20, scale)
    marks = chisel(k, seed + 40, ids, lx, ly, hw, hh, n) if tool else k.zeros()
    m = Mat(k, (0.0, 0.0, 0.0))
    grit = k.gn(0.008, seed + 5, 0.8)
    hollow = k.gn(0.35, seed + 6, 2.2)
    mortar = tint(np.mean(pal, axis=0) * (0.93, 0.92, 0.90), 1 + grit * 0.075 + k.gn(0.12, seed + 7) * 0.06)
    m.alb = mortar
    # miejscami zaprawa jest pełna i jasna, miejscami wykruszona do głębi
    m.h = -depth * smooth(-1.6, 1.3, hollow) * 1.25 - 0.0015 + grit * 0.0005
    m.rough[:] = 0.93
    r = np.clip(e / arris, 0, 1)
    dome = -arris * 0.55 * (1 - np.sqrt(np.clip(1 - (1 - r) ** 2, 0, 1)))
    tilt = rng.uniform(-1, 1, (n, 2)) * 0.004 * face
    proud = spread(rng, n, -0.002, 0.003) * face
    top = dome + sh * face + marks * tool - chip * 0.008 + proud[ids] + tilt[ids, 0] * lx / hw + tilt[ids, 1] * ly / hh
    alb = base[ids] * (tone + marks * 0.055 + chip * 0.07)[..., None]
    m.paint(body, alb, np.maximum(top, m.h), 0.84 + grit * 0.02)
    return m, dict(body=body, d=d, e=e, ids=ids, lx=lx, ly=ly, hw=hw, hh=hh, chip=chip, n=n, rng=rng)


# --- architektura -----------------------------------------------------------------------------------
def ashlar():
    k = Canvas(3.2, 3.2)
    rects = courses(3.2, 3.2, [0.40, 0.38, 0.42, 0.40, 0.39, 0.42, 0.38, 0.41], 101, (0.52, 1.0))
    cols = [c(150, 143, 126), c(140, 137, 125), c(157, 147, 125), c(133, 130, 120), c(147, 139, 119)]
    m, f = wall(k, 110, rects, cols, 0.011, 0.013, 0.024, 0.014, 0.004, 0.0016, hue=0.022, face=1.35)
    # patyna: ciemny nalot pod spoinami, zacieki, jasne wykwity wapna, porosty, mech w szczelinach
    crust = smooth(0.2, 1.9, k.gn(0.45, 131, 1.9) + (0.5 - (f["ly"] / f["hh"] + 1) * 0.5) * 1.2) * f["body"]
    m.tone(1 - crust * 0.20)
    wet = streaks(k, 133)
    m.tone(1 - wet * 0.21)
    m.alb = mix(m.alb, m.alb * c(236, 246, 255) * 1.02, wet * 0.6)
    lime = streaks(k, 137, 12.0, 0.10) * smooth(0.3, 1.5, k.gn(0.8, 139))
    m.alb = mix(m.alb, tint(c(182, 177, 160)), lime * 0.30)
    spots = smooth(1.55, 1.9, k.gn(0.05, 141, 2.6)) * smooth(0.5, 1.4, k.gn(0.5, 142))
    m.alb = mix(m.alb, tint(c(168, 168, 142), 1 + k.gn(0.01, 143, 1.0) * 0.08), spots * 0.42 * f["body"])
    ledge = np.clip(1 - f["body"] + np.exp(-np.maximum(f["e"], 0) / 0.012) * 0.55, 0, 1)
    moss = smooth(0.75, 1.7, k.gn(0.42, 145, 2.0) + ledge * 0.55 + wet * 0.35) * smooth(0.35, 0.8, ledge)
    m.paint(moss * 0.8, moss_colour(k, 146), m.h + 0.003 * moss, 0.96)
    crack = k.fissures(150, 7, 0.55, 0.035, 0.16, 0.0045, 0.05) * f["body"]
    m.tone(1 - crack * 0.5)
    m.h -= crack * 0.006
    m.rough -= wet * 0.20 * (1 - moss) + crust * 0.05
    return m, dict(mean=(0.352, 0.338, 0.298), ao=1.0, normal=1.15)


def ashlar_inner():
    k = Canvas(3.2, 3.2)
    rects = courses(3.2, 3.2, [0.41, 0.39, 0.40, 0.42, 0.38, 0.40, 0.41, 0.39], 211, (0.52, 1.0))
    cols = [c(156, 145, 124), c(149, 140, 121), c(163, 149, 123), c(143, 136, 120), c(154, 142, 118)]
    m, f = wall(k, 220, rects, cols, 0.009, 0.008, 0.017, 0.010, 0.003, 0.0016, bright=0.075, hue=0.018, face=1.15)
    # sucho: kurz na dolnych krawędziach, delikatna sadza w miękkich, pionowych smugach, przetarte krawędzie
    soot = smooth(0.1, 2.2, k.gn(0.8, 241, 2.4, sy=1.8) + k.gn(0.25, 242, 2.0, sy=2.5) * 0.35)
    m.alb = mix(m.alb, m.alb * c(158, 146, 132), soot * 0.34)
    dust = np.exp(-np.maximum(f["hh"] + f["ly"], 0) / 0.02) * f["body"]
    m.alb = mix(m.alb, tint(c(176, 164, 140)), dust * 0.28)
    warm = smooth(0.4, 1.8, k.gn(0.5, 243))
    m.alb = mix(m.alb, m.alb * c(255, 240, 214), warm * 0.6)
    crack = k.fissures(250, 5, 0.5, 0.035, 0.16, 0.0038, 0.05) * f["body"]
    m.tone(1 - crack * 0.45)
    m.h -= crack * 0.005
    m.rough += 0.02 - soot * 0.05
    return m, dict(mean=(0.392, 0.364, 0.306), ao=0.95, normal=1.1)


def plaster():
    k = Canvas(3.2, 3.2)
    rng = np.random.default_rng(300)
    rects = courses(3.2, 3.2, [0.24, 0.20, 0.27, 0.22, 0.25, 0.21, 0.24, 0.26, 0.20, 0.24, 0.22, 0.26, 0.23], 301, (0.24, 0.5), 0.05)
    cols = [c(138, 126, 104), c(126, 118, 100), c(146, 131, 104)]
    m, _f = wall(k, 310, rects, cols, 0.02, 0.012, 0.03, 0.04, 0.02, 0.0, scale=0.5)
    # pociągnięcia packi: szum rozciągnięty w trzech kierunkach, przełączany łagodną maską
    a, b = k.gn(0.5, 331, 2.2), k.gn(0.5, 332, 2.2)
    trowel = k.gn(0.10, 333, 1.7, sx=6.0, ang=0.35) * smooth(-0.8, 0.8, a) + k.gn(0.10, 334, 1.7, sx=6.0, ang=-0.5) * smooth(0.8, -0.8, a)
    trowel = trowel * smooth(-1.2, 0.8, b) + k.gn(0.12, 335, 1.7, sy=5.0, ang=0.2) * smooth(0.6, -1.0, b)
    swell = k.gn(0.7, 336, 2.8)
    grit = k.gn(0.007, 337, 0.8)
    stain = k.gn(0.7, 338, 1.9)
    yellow = k.gn(0.45, 339, 2.2)
    # ubytki: nieliczne, o miękkim zarysie; wokół nich odpadła tylko pobiała i widać szorstki podkład
    loss = k.gn(0.42, 340, 2.5) + k.gn(0.06, 341, 2.0) * 0.10
    hole = smooth(2.75, 2.79, loss)
    coat = smooth(2.28, 2.32, loss + k.gn(0.12, 342, 2.6) * 0.07)
    lime = mix(tint(c(176, 163, 132)), tint(c(196, 184, 152)), 0.5 + stain * 0.22)
    lime = mix(lime, tint(c(182, 156, 108)), smooth(0.2, 2.0, yellow) * 0.5)
    lime = lime * (1 + trowel * 0.026 + grit * 0.020)[..., None]
    rough_coat = tint(c(150, 132, 100), 1 + grit * 0.09 + k.gn(0.04, 343) * 0.06)
    top = 0.010 + swell * 0.0022 + trowel * 0.00042 + grit * 0.00010
    pal = mix(lime, rough_coat, coat)
    hgt = top - coat * 0.0028 + coat * grit * 0.0005
    # włoskowate spękania: siatka drobnych rys w kilku strefach i parę długich rys konstrukcyjnych
    net = k.fissures(344, 90, 0.40, 0.030, 0.28, 0.0016, 0.10) * smooth(-0.2, 1.0, k.gn(0.7, 345) + np.clip(loss, 0, 2) * 0.35)
    long_ = k.fissures(346, 5, 1.9, 0.045, 0.13, 0.0032, 0.05, np.pi / 2, 0.7)
    crack = np.clip(net * 0.8 + long_, 0, 1)
    grime = smooth(0.2, 2.2, k.gn(0.6, 348, 2.0, sy=2.2)) * 0.5 + streaks(k, 349, 7.0, 0.2) * 0.4
    pal = pal * (1 - crack * 0.46)[..., None]
    pal = mix(pal, pal * c(196, 180, 154), grime * 0.55)
    keep = 1 - hole
    m.alb = m.alb * (0.95, 0.90, 0.82)
    m.h = m.h * 0.6 + 0.0005
    m.paint(keep, pal, hgt - crack * 0.0020, 0.90 - trowel * 0.012)
    return m, dict(mean=(0.530, 0.480, 0.388), ao=0.55, normal=1.25)


def pack_slabs(cells, seed, tries=400):
    """Losowe pokrycie torusa cells x cells prostokątami 2x2, 2x3, 3x2 (z rzadka 3x3): układ płyt bez rzędów.
    Resztki wypełniają wąskie płyty 1x2; wygrywa próba z najmniejszą ich liczbą."""
    best, score = None, 1e9
    for t in range(tries):
        rng = np.random.default_rng([seed, t])
        grid = np.zeros((cells, cells), dtype=bool)
        out, small, big = [], 0, 2
        while not grid.all() and small < score:
            r, q = np.argwhere(~grid)[0]
            opts = [(2, 3), (3, 2), (2, 2), (2, 3), (3, 2)] + ([(3, 3)] if big else [])
            opts = [opts[i] for i in rng.permutation(len(opts))] + [(1, 2), (2, 1), (1, 1)]
            for h, w in opts:
                rr, qq = (r + np.arange(h)) % cells, (q + np.arange(w)) % cells
                if not grid[np.ix_(rr, qq)].any():
                    grid[np.ix_(rr, qq)] = True
                    out.append((q, r, w, h))
                    small += {1: 4, 2: 1}.get(h * w, 0)
                    big -= h * w == 9
                    break
        if small < score:
            best, score = out, small
    return best


def flagstone():
    k = Canvas(3.2, 3.2)
    cells = 11
    rng = np.random.default_rng(401)
    slabs = pack_slabs(cells, 402)
    gx = (np.arange(cells) + rng.uniform(-0.16, 0.16, cells)) * 3.2 / cells
    gy = (np.arange(cells) + rng.uniform(-0.16, 0.16, cells)) * 3.2 / cells

    def at(g, i):
        return g[i % cells] + 3.2 * (i // cells)
    rects = [(at(gx, q), at(gy, r), at(gx, q + w), at(gy, r + h)) for q, r, w, h in slabs]
    cols = [c(140, 133, 119), c(126, 122, 112), c(150, 140, 120), c(118, 116, 110), c(134, 126, 110)]
    m, f = wall(k, 410, rects, cols, 0.013, 0.010, 0.022, 0.03, 0.006, 0.0006, bright=0.12)
    foot = smooth(0.0, 0.16, f["e"])
    path = smooth(-1.0, 1.2, k.gn(0.9, 431, 2.4))
    polish = foot * (0.45 + 0.55 * path) * f["body"]
    # wydeptane środki: niższe, jaśniejsze, gładsze; brud zbiera się przy krawędziach i w spoinach
    m.h -= polish * 0.0035
    m.tone(1 + polish * 0.13)
    m.alb = mix(m.alb, tint(c(74, 64, 50), 1 + k.gn(0.02, 432, 1.0) * 0.1), (1 - f["body"]) * 0.72)
    dirt = np.exp(-np.maximum(f["e"], 0) / 0.035) * smooth(-0.6, 1.4, k.gn(0.3, 433)) * f["body"]
    m.alb = mix(m.alb, tint(c(92, 82, 66)), dirt * 0.5)
    spill = smooth(1.0, 1.8, k.gn(0.5, 434, 2.2))
    m.tone(1 - spill * 0.13)
    cracked = np.isin(f["ids"], rng.permutation(f["n"])[:8])
    crack = k.fissures(435, 26, 1.1, 0.05, 0.10, 0.005, 0.05) * cracked * f["body"]
    m.tone(1 - crack * 0.5)
    m.h -= crack * 0.004
    scuff = k.gn(0.05, 436, 1.5, sx=3.0, ang=0.7)
    m.rough = np.where(f["body"] > 0.5, 0.80 - polish * 0.27 + scuff * 0.02 + dirt * 0.1, 0.95)
    return m, dict(mean=(0.312, 0.296, 0.258), ao=1.0, normal=1.15)


def cobble():
    k = Canvas(2.4, 2.4)
    rng = np.random.default_rng(501)
    pts = k.relaxed_points(200, 502, 5)
    n = len(pts)
    wx, wy = k.gn(0.12, 503, 2.4) * 0.006, k.gn(0.12, 504, 2.4) * 0.006
    ids, lx, ly, edge = k.voronoi(pts, soft=0.010, wx=wx, wy=wy)
    joint = 0.0045 + spread(rng, n, 0.0, 0.0065)[ids]
    e = edge - joint + k.gn(0.05, 505, 2.3) * 0.0011
    inr = np.array([e[ids == i].max() for i in range(n)])[ids]
    r = np.clip(e / np.maximum(inr, 0.01), 0, 1)
    body = smooth(-k.dx * 0.8, k.dx * 0.8, e)
    dome = np.sqrt(np.clip(1 - (1 - r) ** 2.4, 0, 1))
    hgt = spread(rng, n, 0.016, 0.028)[ids] * dome + spread(rng, n, -0.004, 0.004)[ids]
    pal = np.array([c(110, 106, 97), c(98, 96, 91), c(120, 112, 97), c(90, 89, 86), c(112, 103, 90), c(103, 104, 99)])
    base = pal[rng.permutation(np.arange(n) % len(pal))] * spread(rng, n, 0.80, 1.18)[:, None]
    tone, sh = stone_face(k, 510, 0.35)
    vein = k.lines(k.gn(0.10, 515, 2.0), 0.0025) * (rng.random(n) < 0.18)[ids]
    m = Mat(k, (0, 0, 0))
    grit = k.gn(0.010, 520, 0.8)
    mud = tint(c(78, 66, 49), 1 + grit * 0.10 + k.gn(0.10, 521) * 0.10)
    pebble = smooth(1.5, 1.9, k.gn(0.018, 522, 2.4))
    m.alb = mix(mud, tint(c(118, 108, 92)), pebble * 0.6)
    level = k.gn(0.42, 523, 2.3)
    m.h = 0.001 + level * 0.0022 + grit * 0.0006 + pebble * 0.002
    m.rough[:] = 0.92
    stone = base[ids] * (tone + vein * 0.16 + (r - 0.4) * 0.10)[..., None]
    m.paint(body * (hgt > m.h - 0.001), stone, np.maximum(hgt + sh * 0.45, m.h), 0.70 + grit * 0.03 - dome * 0.10)
    # błoto wdeptane na boki kamieni
    film = smooth(0.012, 0.0, hgt - m.h * 0.4) * body * smooth(-1.2, 0.8, level)
    smear = smooth(0.5, 1.7, k.gn(0.35, 524) + (1 - r) * 0.9)
    m.alb = mix(m.alb, mud, np.clip(film * 0.5 + smear * 0.42, 0, 0.8))
    # kępki trawy w spoinach
    zone = smooth(0.5, 1.3, k.gn(0.5, 530, 2.0)) * (e < 0.004)
    rr, qq = np.nonzero(zone * rng.random((N, N)) > 0.955)
    order = rng.permutation(len(rr))[:5200]
    pl, wd, val = [], [], []
    for i in order:
        x, y = (qq[i] + 0.5) * k.dx, (rr[i] + 0.5) * k.dy
        a, ln, bend = rng.uniform(0, 2 * np.pi), rng.uniform(0.008, 0.030), rng.uniform(-0.8, 0.8)
        pl.append([(x + np.cos(a + bend * t) * ln * t, y + np.sin(a + bend * t) * ln * t) for t in (0, 0.35, 0.7, 1.0)])
        wd.append(rng.uniform(0.0016, 0.0030))
        val.append(rng.uniform(0.35, 1.0))
    blade = k.strokes(pl, wd, val)
    has = smooth(0.12, 0.35, blade)
    grass = mix(tint(c(58, 62, 34)), tint(c(116, 118, 66)), blade)
    m.paint(has, grass, np.maximum(m.h, 0.006) + blade * 0.006, 0.85)
    # kałuże: woda stoi w najniższych miejscach, zalewa spoiny i gładzi normalną
    low = k.blur(level, 0.03)
    water_h = -0.012 + smooth(0.6, 2.4, -low + k.gn(0.3, 532) * 0.35) * 0.025
    depth = water_h - m.h
    water = smooth(-0.0008, 0.0012, depth)
    damp = smooth(-0.012, 0.0, depth)
    m.tone(1 - damp * 0.20)
    m.rough -= damp * 0.25
    m.paint(water, m.alb * (0.80, 0.80, 0.78), water_h, 0.07)
    return m, dict(mean=(0.268, 0.252, 0.217), ao=0.65, normal=0.9)


def planks_floor():
    k = Canvas(2.4, 3.2)
    rng = np.random.default_rng(601)
    widths = np.array([0.20, 0.23, 0.18, 0.22, 0.24, 0.19, 0.21, 0.23, 0.18, 0.22, 0.20])
    widths = widths * 2.4 / widths.sum()
    xs = np.concatenate([[0], np.cumsum(widths)])
    # czoła desek wypadają na legarach co 0.8 m
    joist = np.array([0.2, 1.0, 1.8, 2.6])
    seq = [0, 2, 1, 3, 0, 2, 3, 1, 2, 0, 1]
    rects = [(xs[i], joist[seq[i]], xs[i + 1], joist[seq[i]] + 3.2) for i in range(len(widths))]
    n = len(rects)
    wx = k.gn(1.2, 603, 2.6, sy=2.5) * 0.0022
    d, ids, lx, ly, hw, hh = k.blocks(rects, wx, 0.0, 0.004)
    m, gap = boards(k, 610, rng, n, d, ids, lx, ly, hw, hh, c(126, 100, 74), 0.0055, cup=0.0022)
    # gwoździe parami na legarach, z rdzawą smugą
    nail, halo = k.zeros(), k.zeros()
    for i in range(n):
        for j in range(4):
            ends = [0.0] if j != seq[i] else [-0.03, 0.03]
            for off in ends:
                for side in (-1, 1):
                    x = (xs[i] + xs[i + 1]) / 2 + side * (widths[i] / 2 - 0.035) + rng.uniform(-0.006, 0.006)
                    y = joist[j] + off + rng.uniform(-0.008, 0.008)
                    dd = np.hypot(k.wrapd(k.X - x, k.w), k.wrapd(k.Y - y, k.h))
                    nail = np.maximum(nail, smooth(0.0065, 0.0050, dd))
                    dy = np.hypot(k.wrapd(k.X - x, k.w) * 1.8, k.wrapd(k.Y - y, k.h) * 0.55)
                    halo = np.maximum(halo, smooth(0.030, 0.004, dy))
    m.tone(1 - halo * 0.34)
    m.paint(nail, tint(c(54, 48, 44), 1 + k.gn(0.01, 640) * 0.1), m.h - 0.0006, 0.55)
    # wydeptanie: środek przejścia jaśniejszy i gładszy, kurz w szczelinach
    walk = smooth(-0.8, 1.3, k.gn(1.0, 641, 2.4, sy=1.6))
    mid = smooth(0.0, 0.05, d)
    m.alb = mix(m.alb, m.alb * c(255, 246, 232) * 1.16, walk * mid * 0.75)
    m.rough -= walk * mid * 0.16
    scr = scratches(k, rng, 420, 0.02, 0.16, 0.0011)
    m.alb = mix(m.alb, m.alb * 1.28, scr * 0.5)
    m.h -= scr * 0.0004
    stain = smooth(0.6, 2.4, k.gn(0.5, 643, 2.5))
    m.tone(1 - stain * 0.24)
    return m, dict(mean=(0.300, 0.241, 0.182), ao=1.0, normal=1.2)


def scratches(k, rng, count, lo, hi, width):
    pl, wd, val = [], [], []
    for _ in range(count):
        x, y, a = rng.random() * k.w, rng.random() * k.h, rng.uniform(0, np.pi)
        ln = rng.uniform(lo, hi)
        b = rng.uniform(-0.25, 0.25)
        pl.append([(x + np.cos(a + b * t) * ln * t, y + np.sin(a + b * t) * ln * t) for t in (0, 0.5, 1.0)])
        wd.append(width)
        val.append(rng.uniform(0.2, 1.0))
    return k.strokes(pl, wd, val)


def boards(k, seed, rng, n, d, ids, lx, ly, hw, hh, col, gap, cup=0.002, ring=0.010, grain=1.0, swap=False):
    """Deski dębowe ze słojami (stożkowe pierścienie), porami, promieniami rdzeniowymi, sękami i pęknięciami.
    swap: deski leżą wzdłuż X."""
    a, b = (ly, lx) if swap else (lx, ly)                     # a: w poprzek deski, b: wzdłuż
    hwa, hla = (hh, hw) if swap else (hw, hh)
    st = dict(sx=12.0) if swap else dict(sy=12.0)
    st2 = dict(sx=30.0) if swap else dict(sy=30.0)
    pith = rng.uniform(-0.16, 0.16, n)[ids]
    depth = rng.uniform(0.012, 0.09, n)[ids]
    taper = (rng.uniform(0.012, 0.045, n) * rng.choice([-1, 1], n))[ids]
    drift = k.gn(0.5, seed, 2.4, **(dict(sx=2.5) if swap else dict(sy=2.5)))
    ax = a - pith + drift * 0.010
    along = depth + taper * (b + hla) * np.sign(taper) + k.gn(0.35, seed + 1, 2.4) * 0.006
    knots = k.zeros()
    kn = []
    for i in range(n):
        for _ in range(rng.integers(0, 3)):
            kn.append((i, rng.uniform(-0.6, 0.6), rng.uniform(-0.85, 0.85), rng.uniform(0.008, 0.016)))
    push = k.zeros()
    for i, ka, kb, kr in kn:
        m_ = ids == i
        if not m_.any():
            continue
        da, db = a - ka * hwa, b - kb * hla
        q = np.hypot(da, db * 0.72) / kr
        push += np.where(m_, np.exp(-(q / 2.6) ** 2) * kr * 1.7 * np.sign(da + 1e-6), 0)
        knots = np.maximum(knots, np.where(m_, smooth(1.25, 0.85, q), 0))
    r = np.hypot(ax + push, along) / ring + rng.random(n)[ids] * 7
    ph = r - np.floor(r)
    late = smooth(0.35, 0.95, ph) * smooth(1.0, 0.96, ph)          # ciemne drewno późne
    fade = np.clip(1.5 - np.hypot(*k.grad(r)) * 0.0035, 0.25, 1)      # gęste słoje nie migoczą
    pores = smooth(0.8, 2.0, k.gn(0.010, seed + 2, 1.2, **st))
    ray = smooth(1.5, 2.3, k.gn(0.016, seed + 3, 2.0, **(dict(sx=2.2) if swap else dict(sy=2.2)))) * (rng.random(n) < 0.5)[ids]
    fibre = k.gn(0.03, seed + 4, 1.4, **st2)
    split = k.lines(k.gn(0.10, seed + 5, 2.0, **(dict(sx=22.0) if swap else dict(sy=22.0))), 0.0016)
    split = split * smooth(0.9, 1.7, k.gn(0.35, seed + 6, 2.0, **(dict(sx=2.0) if swap else dict(sy=2.0))))
    tone = 1 + (fibre * 0.060 - late * 0.15 * fade - pores * 0.13 + ray * 0.08) * grain
    tone = tone * spread(rng, n, 0.80, 1.18)[ids] * (1 + drift * 0.05) * (1 - split * 0.45) * (1 - knots * 0.42)
    hue = warm_cool(rng, n, 0.035)
    m = Mat(k, (0, 0, 0))
    e = d - gap * 0.5 + k.gn(0.06, seed + 7) * gap * 0.12
    body = smooth(-k.dx * 0.7, k.dx * 0.7, e)
    m.alb = tint(c(26, 21, 17), 1 + k.gn(0.02, seed + 8) * 0.12)
    m.h[:] = -0.012
    top = -cup * (a / np.maximum(hwa, 0.01)) ** 2 * rng.choice([-0.6, 1.0], n)[ids] + spread(rng, n, -0.0016, 0.0016)[ids]
    top = top - 0.003 * np.exp(-np.maximum(e, 0) / 0.004)
    top = top + (fibre * 0.00010 - late * 0.00028 * fade - pores * 0.0003 - split * 0.0024 + knots * 0.0006) * grain
    m.paint(body, tint(col)[...] * hue[ids] * tone[..., None], top, 0.72 + fibre * 0.02 + pores * 0.06)
    return m, 1 - body


def beam():
    k = Canvas(1.2, 2.4)
    seed = 700
    # ociosana powierzchnia bez spoin, włókna wzdłuż V; słoje falują okresowo
    base = k.gn(0.26, seed, 2.4, sy=8.0) + k.gn(0.09, seed + 1, 2.2, sy=10.0) * 0.22
    r = base * 6.0
    ph = r - np.floor(r)
    fade = np.clip(1.5 - np.hypot(*k.grad(r)) * 0.006, 0.15, 1)
    late = smooth(0.35, 0.95, ph) * smooth(1.0, 0.93, ph) * fade
    fibre = k.gn(0.035, seed + 2, 1.4, sy=26.0)
    pores = smooth(0.8, 2.0, k.gn(0.011, seed + 3, 1.2, sy=11.0))
    # ślady topora: płytkie łuski zachodzące na siebie, wygładzone krawędzie
    rng = np.random.default_rng(seed + 7)
    pts = k.relaxed_points(150, seed + 4, 3, 1.0, 0.75)
    n = len(pts)
    ids, lx, ly, _e = k.voronoi(pts, 1.0, 0.75, 0.0, k.gn(0.1, seed + 5) * 0.005, k.gn(0.1, seed + 6) * 0.005)
    slope = rng.uniform(-0.05, 0.05, n)[ids] * lx + (rng.uniform(-1, 1, n) * 0.022 + 0.060)[ids] * ly
    scoop = k.blur((lx ** 2 + ly ** 2) * 0.16 + slope * 0.26, 0.0070)
    # pęknięcia od wysychania wzdłuż włókien
    chk = k.fissures(seed + 9, 15, 0.85, 0.05, 0.012, 0.0050, 0.0, np.pi / 2, 0.03, 0.05)
    chk2 = k.fissures(seed + 11, 90, 0.35, 0.04, 0.012, 0.0018, 0.0, np.pi / 2, 0.04, 0.06)
    tone = 1 + fibre * 0.085 - late * 0.15 - pores * 0.14 + k.gn(0.5, seed + 13, 2.0, sy=2.0) * 0.07
    tone = tone * (1 + rng.uniform(-0.045, 0.045, n)[ids]) * (1 - chk * 0.62) * (1 - chk2 * 0.35)
    m = Mat(k, (0, 0, 0))
    m.alb = tint(c(104, 82, 60), tone)
    grey = smooth(0.0, 1.8, k.gn(0.6, seed + 14, 2.0, sy=1.6))
    m.alb = mix(m.alb, tint(c(112, 100, 86), tone), grey * 0.45)
    m.h = scoop + fibre * 0.00018 - late * 0.0003 - pores * 0.0003 - chk * 0.007 - chk2 * 0.0018
    m.h += k.gn(0.5, seed + 15, 2.6, sy=2.0) * 0.0015
    m.rough = 0.83 + fibre * 0.02 + grey * 0.05 + chk * 0.08
    return m, dict(mean=(0.262, 0.214, 0.166), ao=1.1, normal=1.3)


def rubble():
    k = Canvas(2.4, 2.4)
    rng = np.random.default_rng(801)
    # nieregularne warstwy: punkty w falujących rzędach, komórki spłaszczone
    pts = []
    hs = np.array([0.20, 0.26, 0.17, 0.24, 0.28, 0.19, 0.23, 0.27, 0.18, 0.25])
    hs = hs * 2.4 / hs.sum()
    y = 0.0
    for h in hs:
        cnt = int(round(2.4 / rng.uniform(0.27, 0.36)))
        x0 = rng.random()
        for i in range(cnt):
            pts.append(((x0 + (i + rng.uniform(-0.27, 0.27)) * 2.4 / cnt) % 2.4, (y + h * rng.uniform(0.3, 0.7)) % 2.4))
        y += h
    pts = np.array(pts)
    n = len(pts)
    wx, wy = k.gn(0.30, 803, 2.6) * 0.016, k.gn(0.30, 804, 2.6) * 0.013
    ids, lx, ly, edge = k.voronoi(pts, 0.76, 1.0, 0.009, wx, wy)
    e = edge - 0.0085 + k.gn(0.06, 805, 2.2) * 0.0026
    body = smooth(-k.dx, k.dx, e)
    pal = np.array([c(98, 97, 90), c(84, 84, 80), c(108, 101, 86), c(76, 78, 77), c(92, 86, 74)])
    base = pal[rng.permutation(np.arange(n) % len(pal))] * spread(rng, n, 0.82, 1.18)[:, None]
    tone, sh = stone_face(k, 810, 0.6)
    # łamane lico: ścianki pod różnym kątem
    fp = k.relaxed_points(150, 806, 2)
    fid, fx_, fy_, _ = k.voronoi(fp, wx=wx * 2, wy=wy * 2)
    facet = k.blur(rng.uniform(-0.17, 0.17, len(fp))[fid] * fx_ + rng.uniform(-0.17, 0.17, len(fp))[fid] * fy_, 0.004)
    r = np.clip(e / 0.040, 0, 1)
    dome = 0.026 * (np.sqrt(np.clip(1 - (1 - r) ** 2, 0, 1)) - 1)
    m = Mat(k, (0, 0, 0))
    grit = k.gn(0.009, 820, 0.8)
    m.alb = tint(c(76, 70, 58), 1 + grit * 0.12 + k.gn(0.1, 821) * 0.10)
    m.h = -0.022 + k.gn(0.25, 822) * 0.005 + grit * 0.0008
    m.rough[:] = 0.9
    top = dome + sh * 1.6 + facet + spread(rng, n, -0.006, 0.006)[ids]
    m.paint(body, base[ids] * (tone + facet * 3.0)[..., None], np.maximum(top, m.h), 0.78 + grit * 0.02)
    crack = k.fissures(823, 34, 0.35, 0.03, 0.2, 0.004, 0.06) * body
    m.tone(1 - crack * 0.4)
    m.h -= crack * 0.004
    # wilgoć: zacieki, wykwity (biel, ochra), śluz w smugach spływających ze spoin
    wet = np.clip(streaks(k, 830, 6.0, 0.22) + smooth(0.2, 1.5, k.gn(0.8, 833)) * 0.6, 0, 1)
    m.tone(1 - wet * 0.36)
    salt = smooth(1.0, 2.0, k.gn(0.30, 834, 1.7) + k.gn(0.02, 835, 1.0) * 0.25) * (1 - wet * 0.5)
    m.alb = mix(m.alb, tint(c(168, 166, 152)), salt * 0.40)
    ochre = streaks(k, 836, 8.0, 0.12) * smooth(0.4, 1.4, k.gn(0.6, 839))
    m.alb = mix(m.alb, m.alb * c(255, 196, 128) * 1.12, ochre * 0.65)
    slime = smooth(0.9, 2.6, k.gn(0.18, 840, 2.5, sy=2.6) + (1 - body) * 0.8 + k.gn(0.6, 841) * 0.7)
    soft = k.blur(m.h, 0.006)
    m.paint(slime * 0.66, tint(c(48, 55, 33), 1 + k.gn(0.03, 842) * 0.12), soft + slime * 0.002, 0.30)
    m.rough -= wet * 0.36 * (1 - slime * 0.7)
    m.rough += salt * 0.15
    return m, dict(mean=(0.242, 0.236, 0.204), ao=0.75, normal=0.72)


def tile_floor():
    k = Canvas(2.0, 2.0)
    rng = np.random.default_rng(901)
    t = 0.25
    rects = [(q * t, r * t, (q + 1) * t, (r + 1) * t) for r in range(8) for q in range(8)]
    jx, jy = rng.normal(0, 0.0012, 64), rng.normal(0, 0.0012, 64)
    rects = [(a + jx[i], b + jy[i], p + jx[i], q + jy[i]) for i, (a, b, p, q) in enumerate(rects)]
    d, ids, lx, ly, hw, hh = k.blocks(rects, k.gn(0.4, 902, 2.6) * 0.0012, k.gn(0.4, 903, 2.6) * 0.0012, 0.004)
    rot = np.deg2rad(rng.normal(0, 0.7, 64))[ids]
    x, y = (lx * np.cos(rot) + ly * np.sin(rot)) / t, (-lx * np.sin(rot) + ly * np.cos(rot)) / t    # -0.5..0.5
    q, r = ids % 8, ids // 8
    # motyw z czterech płytek: ośmiopłatkowa rozeta w okręgach na zmianę z rombami w ramie (bez krzyży i gwiazd-emblematów)
    sx, sy = np.where(q % 2 == 0, 1, -1), np.where(r % 2 == 0, 1, -1)
    ux, uy = 0.5 - x * sx, 0.5 - y * sy                                         # 0 w środku zestawu
    rad = np.hypot(ux, uy)
    band = np.minimum(smooth(0.80, 0.82, rad), smooth(0.96, 0.94, rad))
    thin = np.minimum(smooth(0.68, 0.70, rad), smooth(0.745, 0.725, rad))
    ang = np.arctan2(uy, ux)
    petal = smooth(0.02, 0.0, rad - 0.52 * np.abs(np.cos(4 * ang)) ** 0.60 - 0.02) * smooth(0.12, 0.14, rad)
    dia = smooth(0.0, 0.02, 0.17 - (np.abs(ux - 0.96) + np.abs(uy - 0.96)))
    core = smooth(0.085, 0.07, rad)
    pat_a = np.clip(band + thin + petal + dia + core, 0, 1)
    dm = ux + uy                                                              # romby współśrodkowe
    eight = smooth(0.74, 0.72, dm) * smooth(0.60, 0.62, dm) + smooth(0.44, 0.42, dm) * smooth(0.22, 0.24, dm)
    eight = eight + smooth(0.10, 0.085, np.abs(ux - 0.62) + np.abs(uy - 0.62))
    frame = smooth(0.80, 0.82, np.maximum(ux, uy)) * smooth(0.92, 0.90, np.maximum(ux, uy))
    pat_b = np.clip(eight + frame + core, 0, 1)
    which = ((q // 2 + r // 2) % 2)
    ink = np.where(which == 0, pat_a, pat_b)
    # starcie: szkliwo znika na środkach i ścieżkach, kremowa glinka wykrusza się na brzegach wzoru
    e = d - 0.0022
    body = smooth(-k.dx * 0.8, k.dx * 0.8, e)
    walk = k.gn(0.7, 910, 2.2)
    fine = k.gn(0.018, 911, 1.4)
    wear = smooth(0.1, 1.9, walk + spread(rng, 64, -0.7, 0.7)[ids] + fine * 0.35 + smooth(0.0, 0.08, d) * 0.4)
    slip = np.clip(ink * (1 - smooth(1.0, 2.2, fine + wear * 1.1)), 0, 1)
    red = pal_red = tint(c(100, 56, 44), 1 + k.gn(0.10, 912) * 0.07) * spread(rng, 64, 0.80, 1.16)[ids][..., None]
    dark = (rng.permutation(64) < 9)[ids]                                       # przepalone, prawie czarne
    red = np.where(dark[..., None], pal_red * (0.66, 0.74, 0.86), red)
    clay = tint(c(142, 82, 58), 1 + fine * 0.06)
    cream = tint(c(180, 159, 120), 1 + k.gn(0.05, 913) * 0.07) * spread(rng, 64, 0.88, 1.08)[rng.permutation(64)][ids][..., None]
    face = mix(mix(red, clay, wear * 0.62), mix(cream, tint(c(172, 142, 104)), wear * 0.5), slip)
    m = Mat(k, (0, 0, 0))
    grit = k.gn(0.006, 914, 0.8)
    m.alb = tint(c(92, 82, 66), 1 + grit * 0.10)
    m.h = -0.0035 + grit * 0.0003
    m.rough[:] = 0.93
    pits = smooth(1.9, 2.6, k.gn(0.010, 915, 1.8)) * (0.4 + wear)
    crack = k.fissures(916, 40, 0.32, 0.03, 0.07, 0.0026, 0.06) * (rng.random(64) < 0.45)[ids]
    chip = smooth(1.2, 1.9, k.gn(0.03, 917, 1.8)) * np.exp(-np.maximum(e, 0) / 0.007)
    top = -0.0022 * np.exp(-np.maximum(e, 0) / 0.0035) + spread(rng, 64, -0.0008, 0.0008)[ids]
    tl = rng.uniform(-1, 1, (64, 2)) * 0.0011
    top += tl[ids, 0] * x * 2 + tl[ids, 1] * y * 2 - wear * 0.0009 - slip * 0.00035 - pits * 0.0008 - crack * 0.0015 - chip * 0.002
    top += k.gn(0.08, 918, 2.4) * 0.00022
    face = face * (1 + fine * 0.03 - pits * 0.30 - crack * 0.5)[..., None]
    face = mix(face, clay * 0.85, chip * 0.8)
    m.paint(body, face, top, 0.42 + wear * 0.33 + fine * 0.02 + slip * 0.06)
    grime = np.exp(-np.maximum(e, 0) / 0.010) * 0.45 + smooth(0.3, 2.0, k.gn(0.4, 919)) * 0.35
    m.alb = mix(m.alb, m.alb * c(150, 134, 112), grime)
    m.rough += grime * 0.12
    return m, dict(mean=(0.300, 0.208, 0.160), ao=0.9, normal=1.2, radii=(0.004, 0.012, 0.05))


def iron():
    k = Canvas(0.8, 0.8)
    pts = k.relaxed_points(620, 1001, 2)
    rng = np.random.default_rng(1002)
    n = len(pts)
    ids, lx, ly, edge = k.voronoi(pts, wx=k.gn(0.05, 1003) * 0.002, wy=k.gn(0.05, 1004) * 0.002)
    r2 = (lx ** 2 + ly ** 2)
    dent = k.blur(r2 * 2.2 * rng.uniform(0.3, 1.0, n)[ids], 0.0022)          # wklęsłe ślady młotka z miękkimi grzbietami
    swell = k.gn(0.22, 1005, 2.4)
    fine = k.gn(0.006, 1006, 1.0)
    pit = smooth(1.5, 2.4, k.gn(0.012, 1007, 1.7)) * smooth(-0.3, 1.2, k.gn(0.15, 1008))
    rust = smooth(0.7, 2.6, k.gn(0.10, 1009, 1.45) - swell * 0.3 + pit * 0.6)
    ridge = smooth(0.4, 2.4, cc.cavity(k, -dent, 0.006) / 0.010)
    scale = smooth(0.4, 0.9, k.gn(0.05, 1010, 1.7))
    m = Mat(k, (0, 0, 0))
    m.alb = tint(c(66, 64, 64), 1 + swell * 0.05 + fine * 0.05 + ridge * 0.12 - scale * 0.08 + k.blur(rng.uniform(-0.08, 0.08, n)[ids], 0.002))
    col = mix(tint(c(92, 56, 36)), tint(c(126, 78, 46)), 0.4 + k.gn(0.02, 1011, 1.2) * 0.3)
    m.alb = mix(m.alb, col, rust * 0.62)
    m.alb = m.alb * (1 - pit * 0.35)[..., None]
    m.h = dent + swell * 0.0007 - pit * 0.0007 + fine * 0.00005 + rust * fine * 0.00012 + scale * 0.00016
    m.rough = 0.47 + fine * 0.02 + scale * 0.07 + rust * 0.34 - ridge * 0.06
    m.metal = np.clip(0.55 - rust * 0.48 - pit * 0.15, 0, 1)                    # czernione: oksyda gasi odbicia, kraty czytelne w mroku
    return m, dict(mean=(0.262, 0.248, 0.238), ao=0.8, normal=1.3, radii=(0.003, 0.009, 0.03))


def lead():
    k = Canvas(2.4, 2.4)
    rng = np.random.default_rng(1101)
    x = k.X + k.gn(1.0, 1102, 2.8, sy=2.0) * 0.004
    col_ = np.floor(x / 0.6).astype(int) % 4
    lx = (x % 0.6) - 0.3                                                   # środek arkusza
    roll_d = 0.3 - np.abs(lx)                                               # wałek na styku arkuszy
    roll = np.sqrt(np.clip(1 - (roll_d / 0.024) ** 2, 0, 1)) * 0.024
    lap_y = np.array([0.35, 1.45, 0.85, 1.95])[col_]
    # dwa zakłady poziome na kolumnę (arkusz 1.2 m); górny arkusz leży na dolnym
    yy = ((k.Y + k.gn(0.3, 1103, 2.4, sx=2.0) * 0.004 - lap_y) % 1.2)
    lap = yy                                                              # 0 tuż pod krawędzią górnego arkusza
    step = 0.0045 * smooth(0.0, 1.2, yy)
    lip = smooth(1.2, 1.17, yy) * 0 + smooth(1.165, 1.195, yy)
    crease = k.gn(0.30, 1104, 2.2, sx=1.0, sy=1.6)
    wr = k.gn(0.10, 1105, 2.2, sx=4.0) * smooth(0.3, 1.6, k.gn(0.5, 1106))
    dent = -smooth(0.8, 3.2, k.gn(0.14, 1107, 3.0)) * 0.0060
    fine = k.gn(0.012, 1108, 1.2)
    m = Mat(k, (0, 0, 0))
    m.h = step + lip * 0.0020 + roll + crease * 0.0018 + wr * 0.0010 + dent + fine * 0.00006
    under = smooth(0.05, 0.0, lap)
    patina = streaks(k, 1110, 7.0, 0.10)
    pale = smooth(0.0, 1.8, k.gn(0.5, 1113, 1.9) + k.gn(0.03, 1114, 1.4) * 0.25)
    sheet = spread(rng, 8, 0.90, 1.10)[(col_ * 2 + (np.floor((k.Y - lap_y) / 1.2).astype(int) % 2)) % 8]
    tone = sheet * (1 + fine * 0.035 + k.gn(0.4, 1115) * 0.05 - under * 0.30)
    m.alb = tint(c(104, 107, 110), tone)
    m.alb = mix(m.alb, tint(c(158, 158, 154)), patina * 0.32 + pale * 0.20)
    stain = streaks(k, 1116, 9.0, 0.14) * smooth(0.2, 1.4, k.gn(0.8, 1119))
    m.alb = mix(m.alb, tint(c(58, 56, 52)), stain * 0.42)
    foot = smooth(0.045, 0.022, roll_d) * smooth(0.016, 0.026, roll_d)
    m.alb = mix(m.alb, tint(c(66, 64, 56)), foot * 0.55)
    top = smooth(0.012, 0.0, roll_d)
    m.tone(1 + top * 0.12)
    moss = smooth(1.2, 2.0, k.gn(0.3, 1120)) * np.clip(foot + under * 0.9, 0, 1)
    m.paint(moss * 0.55, moss_colour(k, 1121), m.h + moss * 0.0015, 0.95)
    m.rough = 0.56 + pale * 0.14 + patina * 0.10 + fine * 0.02 - top * 0.08 + moss * 0.25
    m.metal = np.clip(0.55 - pale * 0.30 - patina * 0.25 - moss * 0.5, 0, 1)
    return m, dict(mean=(0.330, 0.336, 0.338), ao=1.0, normal=1.1)


def slate():
    k = Canvas(2.0, 2.0)
    rng = np.random.default_rng(1201)
    rows, step = 8, 0.25
    x = k.X + k.gn(0.4, 1202, 2.6) * 0.002
    ragged = k.gn(0.05, 1203, 1.8) * 0.0022
    col = np.zeros((N, N, 3))
    hgt = np.full((N, N), -0.006)
    edge_u = k.zeros()
    drop = k.zeros()                                                        # odległość do dolnego brzegu płytki
    done = np.zeros((N, N), dtype=bool)
    pal = np.array([c(76, 82, 89), c(66, 72, 79), c(85, 88, 92), c(71, 74, 78), c(81, 82, 81)])
    base_row = np.floor(k.Y / step).astype(int)
    total = 0
    parts = []
    for r in range(rows):
        cnt = 7
        wd = rng.uniform(0.8, 1.2, cnt)
        xs = (np.cumsum(wd) / wd.sum() * 2.0 + (r % 2) * 0.143 + rng.uniform(-0.03, 0.03)) % 2.0
        parts.append((np.sort(xs), rng.uniform(-0.012, 0.012, cnt), rng.uniform(-0.03, 0.03, cnt), rng.uniform(-1, 1, (cnt, 2)), total))
        total += cnt
    shade = spread(rng, total, 0.78, 1.20)
    pick = rng.permutation(np.arange(total) % len(pal))
    wc = warm_cool(rng, total, 0.018)
    ids = np.zeros((N, N), dtype=int)
    for off in (-1, 0, 1, 2):                                                # od rzędu najwyżej leżącego w dół
        rr = base_row + off
        for r in range(rows):
            m_ = (rr % rows == r) & ~done
            if not m_.any():
                continue
            xs, jit, skew, tl, first = parts[r]
            i = np.searchsorted(xs, x[m_] % 2.0) % len(xs)
            left = xs[(i - 1) % len(xs)]
            w = (xs[i] - left) % 2.0
            u = (x[m_] - left) % 2.0
            eu = np.minimum(u, w - u)
            corner = 0.014 * np.clip(1 - eu / 0.03, 0, 1) ** 2                # obtłuczone narożniki
            bottom = (rr[m_] + 1) * step + jit[i] + skew[i] * (u - w / 2) + ragged[m_] - corner
            t = bottom - k.Y[m_]
            ok = (t > 0) & (eu > 0.0016)
            idx = np.nonzero(m_)
            sel = (idx[0][ok], idx[1][ok])
            hgt[sel] = 0.0125 * (1 - t[ok] / step) + (tl[i, 0] * (u / w - 0.5) * 0.004 + tl[i, 1] * 0.001)[ok]
            edge_u[sel], drop[sel] = eu[ok], t[ok]
            ids[sel] = first + i[ok]
            done[sel] = True
    cleft = k.gn(0.10, 1210, 1.9, sx=1.4)                                    # łupana powierzchnia: niskie tarasy
    terr = np.floor(cleft * 1.6) / 1.6 * 0.6 + cleft * 0.4
    terr = k.blur(terr, 0.0012)
    fine = k.gn(0.010, 1211, 1.1)
    bed = k.gn(0.20, 1212, 2.0, sy=2.5, ang=0.3)
    tone = 1 + terr * 0.050 + fine * 0.040 + bed * 0.05
    m = Mat(k, c(28, 28, 28), 0.85)
    m.h = hgt
    lit = pal[pick][ids] * (shade[ids] * tone)[..., None] * wc[ids]
    m.paint(done.astype(float), lit, hgt + terr * 0.0007 + fine * 0.0001, 0.60 + fine * 0.02 + terr * 0.02)
    rim = np.exp(-drop / 0.004) + np.exp(-edge_u / 0.003)
    m.tone(1 + np.clip(rim, 0, 1) * 0.10 * done)
    under = smooth(0.035, 0.0, step - drop) * done
    m.tone(1 - under * 0.42)
    wash = streaks(k, 1213, 6.0, 0.12)
    m.alb = mix(m.alb, tint(c(120, 122, 118)), wash * 0.22)
    rust = streaks(k, 1216, 6.0, 0.09) * smooth(0.6, 1.5, k.gn(0.6, 1219))
    m.alb = mix(m.alb, m.alb * c(255, 206, 158) * 1.1, rust * 0.5)
    lichen = smooth(1.5, 1.9, k.gn(0.045, 1220, 2.4)) * smooth(0.2, 1.3, k.gn(0.5, 1221))
    m.alb = mix(m.alb, tint(c(136, 138, 116), 1 + fine * 0.05), lichen * 0.45)
    moss = smooth(1.7, 2.9, k.gn(0.30, 1222, 1.8) + under * 1.3 + smooth(0.02, 0.0, edge_u) * 0.7)
    m.paint(moss * 0.8, moss_colour(k, 1223) * 0.78, m.h + moss * 0.004, 0.96)
    m.rough -= wash * 0.06
    return m, dict(mean=(0.268, 0.284, 0.294), ao=0.9, normal=1.2)


def water():
    k = Canvas(3.0, 3.0)
    m = Mat(k, c(13, 18, 14), 0.075)
    murk = k.gn(1.0, 1301, 2.4)
    m.alb = tint(c(13, 18, 14), 1 + murk * 0.20)
    scum = smooth(1.5, 2.6, k.gn(0.5, 1302, 1.6))                           # cienki kożuch przy brzegach prądu
    m.alb = mix(m.alb, tint(c(34, 38, 26)), scum * 0.35)
    m.h = k.gn(0.55, 1303, 3.2, cut=0.03) * 0.0016 + k.gn(0.16, 1304, 3.0, cut=0.015) * 0.00030
    m.rough = 0.072 + scum * 0.16 + smooth(0, 2, murk) * 0.02
    return m, dict(mean=None, ao=0.0, normal=1.0, wear=0.0)


def leaded_glass():
    k = Canvas(0.96, 0.96)
    rng = np.random.default_rng(1401)
    wob = k.gn(0.25, 1402, 2.8) * 0.0010
    a = ((k.X + wob) / 0.12 + (k.Y + wob) / 0.16)                             # romby 0.12 x 0.16 m
    b = ((k.X + wob) / 0.12 - (k.Y + wob) / 0.16)
    ia, ib = np.floor(a).astype(int), np.floor(b).astype(int)
    scale = 1 / np.hypot(1 / 0.12, 1 / 0.16)
    d = np.minimum(np.abs(a - np.round(a)), np.abs(b - np.round(b))) * scale
    qx, qy = (ia + ib) % 16, (ia - ib) % 12                                   # identyfikator rombu zgodny na zawinięciu
    ids = qx * 12 + qy
    cam = smooth(0.0052, 0.0040, d)
    round_ = np.sqrt(np.clip(1 - (d / 0.0052) ** 2, 0, 1))
    knot = np.hypot((a - np.round(a)) * 0.12, (b - np.round(b)) * 0.12)
    solder = smooth(0.0095, 0.0075, knot)
    wave = k.gn(0.16, 1403, 3.0) * 0.0012 + k.gn(0.035, 1404, 2.6) * 0.00010
    tl = rng.uniform(-1, 1, (192, 2)) * 0.020                                 # każda szybka siedzi pod innym kątem
    seeds = smooth(2.1, 2.5, k.gn(0.006, 1405, 2.2))                          # pęcherzyki w szkle
    tone = spread(rng, 192, 0.80, 1.20)[ids]
    grime = np.exp(-np.maximum(d - 0.004, 0) / 0.009) * 0.8 + smooth(0.3, 2.2, k.gn(0.3, 1406)) * 0.45
    pal = mix(tint(c(88, 100, 84)), tint(c(116, 118, 96)), rng.random(192)[ids]) * tone[..., None]
    m = Mat(k, (0, 0, 0))
    m.alb = mix(pal, tint(c(72, 68, 52)), np.clip(grime, 0, 1) * 0.65)
    m.h = wave + tl[ids, 0] * (a - ia + b - ib - 1) * 0.06 + tl[ids, 1] * (a - ia - b + ib) * 0.08
    lead_c = tint(c(62, 63, 62), 1 + k.gn(0.01, 1407, 1.2) * 0.10 + round_ * 0.20)
    m.rough[:] = 0.13 + np.clip(grime, 0, 1) * 0.16
    m.paint(np.maximum(cam, solder), lead_c, 0.0024 + round_ * 0.0022 + solder * 0.0009, 0.55)
    m.alpha = np.clip(0.29 + np.clip(grime, 0, 1) * 0.22 + seeds * 0.12 + (1 - tone) * 0.08, 0, 1)
    m.alpha = np.maximum(m.alpha, np.maximum(cam, solder))
    return m, dict(mean=None, ao=0.35, normal=1.0, radii=(0.002, 0.005, 0.012))


# --- rekwizyty --------------------------------------------------------------------------------------
def oak():
    k = Canvas(0.8, 1.6)
    s = 2000
    # gładka powierzchnia mebla bez spoin, słoje wzdłuż V, wosk i ciemna patyna
    base = k.gn(0.22, s, 2.6, sy=8.0) * 5.0 + k.gn(0.05, s + 1, 2.0, sy=12.0) * 0.35
    ph = base - np.floor(base)
    fade = np.clip(1.5 - np.hypot(*k.grad(base)) * 0.004, 0.2, 1)
    late = smooth(0.3, 0.95, ph) * smooth(1.0, 0.95, ph) * fade
    pores = smooth(0.7, 1.9, k.gn(0.007, s + 2, 1.3, sy=14.0))
    fibre = k.gn(0.03, s + 3, 1.5, sy=30.0)
    ray = smooth(1.5, 2.3, k.gn(0.014, s + 4, 2.0, sy=0.5)) * smooth(0.2, 1.4, k.gn(0.3, s + 5))
    patina = k.gn(0.35, s + 6, 2.0, sy=1.8)
    dents = smooth(1.9, 3.0, k.gn(0.05, s + 7, 2.6))
    scr = scratches(k, np.random.default_rng(s + 8), 90, 0.02, 0.10, 0.0009)
    split = k.fissures(s + 9, 7, 0.35, 0.04, 0.010, 0.0016, 0.0, np.pi / 2, 0.02, 0.04)
    m = Mat(k, (0, 0, 0))
    tone = 1 + fibre * 0.065 - late * 0.20 - pores * 0.17 + ray * 0.10 + patina * 0.08 - dents * 0.10 - split * 0.5
    m.alb = tint(c(112, 78, 50), tone)
    m.alb = mix(m.alb, m.alb * c(186, 158, 132), smooth(0.0, 2.6, patina * -1) * 0.45)
    m.alb = mix(m.alb, m.alb * 1.35, scr * 0.45)
    m.h = fibre * 0.00006 - late * 0.00016 - pores * 0.00022 - dents * 0.0011 - scr * 0.0002 - split * 0.0014 + patina * 0.0005
    m.rough = 0.47 + pores * 0.13 + fibre * 0.02 - patina * 0.045 + scr * 0.12 + dents * 0.05
    return m, dict(mean=(0.262, 0.190, 0.130), ao=0.9, normal=1.2, radii=(0.003, 0.01, 0.04))


def gold():
    k = Canvas(0.5, 0.5)
    pts = k.relaxed_points(420, 2101, 2)
    rng = np.random.default_rng(2102)
    n = len(pts)
    _i, lx, ly, _e = k.voronoi(pts)
    dent = k.blur((lx ** 2 + ly ** 2) * 1.5 * rng.uniform(0.2, 1.0, n)[_i], 0.0018)
    swell = k.gn(0.15, 2103, 2.4)
    fine = k.gn(0.005, 2104, 1.0)
    tarn = smooth(-1.6, 2.6, k.gn(0.12, 2105, 1.9) + k.gn(0.012, 2106, 1.3) * 0.35 - cc.cavity(k, -dent, 0.006) * 12.0)
    green = smooth(1.6, 3.6, k.gn(0.09, 2107, 1.7) + tarn * 0.6)
    scr = scratches(k, rng, 260, 0.01, 0.08, 0.0006)
    m = Mat(k, (0, 0, 0))
    m.alb = tint(c(178, 136, 70), 1 + swell * 0.04 + fine * 0.03)
    m.alb = mix(m.alb, tint(c(94, 68, 40)), tarn * 0.62)
    m.alb = mix(m.alb, tint(c(72, 92, 74)), green * 0.40)
    m.alb = mix(m.alb, tint(c(206, 168, 98)), scr * 0.4)
    m.h = dent + swell * 0.0004 - scr * 0.00005 + fine * 0.00002
    m.rough = 0.32 + tarn * 0.24 + green * 0.25 + fine * 0.015 + scr * 0.05
    m.metal = np.clip(0.80 - tarn * 0.22 - green * 0.5, 0, 1)
    return m, dict(mean=(0.480, 0.375, 0.225), ao=0.7, normal=1.0, radii=(0.002, 0.006, 0.02))


def weave_maps(k, seed, nx, ny, twill=1):
    """Splot: (wysokość -1..1, jasność nici, pole wątku). nx, ny: nici na kafel; twill 1 = płótno, 2 = skośny."""
    rng = np.random.default_rng(seed)
    wx, wy = k.gn(0.1, seed + 1, 2.4) * 0.0009, k.gn(0.1, seed + 2, 2.4) * 0.0009
    u, v = (k.X + wx) / k.w * nx, (k.Y + wy) / k.h * ny
    iu, iv = np.floor(u).astype(int), np.floor(v).astype(int)
    fu, fv = u - iu - 0.5, v - iv - 0.5
    period = 2 * twill
    over = ((iu + iv) % period) < twill                                       # osnowa na wierzchu
    warp_h = np.sqrt(np.clip(1 - (fu * 2) ** 2, 0, 1)) * np.where(over, 1.0, 0.35)
    weft_h = np.sqrt(np.clip(1 - (fv * 2) ** 2, 0, 1)) * np.where(over, 0.35, 1.0)
    bend = np.where(over, 1 - (fv * 1.2) ** 2, 1 - (fu * 1.2) ** 2)
    h = np.maximum(warp_h, weft_h) * bend
    slub_u, slub_v = rng.normal(0, 1, nx)[iu % nx], rng.normal(0, 1, ny)[iv % ny]
    slub = np.where(over, slub_u + k.gn(0.02, seed + 3, 1.6, sy=8.0) * 0.6, slub_v + k.gn(0.02, seed + 4, 1.6, sx=8.0) * 0.6)
    return h, slub, over


def cloth(seed, dye, fadec, mean, twill, rough=0.88, threads=128, trim=0.10):
    """Tkanina: splot, spłowienia, kurz, wytarcia i drobne zaciągnięcia."""
    def build():
        k = Canvas(0.6, 0.6)
        h, slub, over = weave_maps(k, seed, threads, threads, twill)
        fuzz = k.gn(0.004, seed + 10, 0.9)
        fade = smooth(-0.4, 2.2, k.gn(0.28, seed + 11, 2.0))
        worn = smooth(1.0, 2.4, k.gn(0.14, seed + 12, 1.8) + slub * 0.2)
        dirt = smooth(0.4, 2.3, k.gn(0.35, seed + 13, 1.9))
        crease = k.gn(0.22, seed + 14, 2.8)
        rng = np.random.default_rng(seed + 15)
        pulls = scratches(k, rng, 26, 0.01, 0.04, 0.0012)
        m = Mat(k, (0, 0, 0))
        m.alb = tint(np.asarray(dye), 0.80 + h * 0.26 + slub * 0.055 + fuzz * 0.05)
        m.alb = mix(m.alb, tint(np.asarray(fadec), 0.82 + h * 0.24), fade * 0.40 + worn * 0.35)
        m.alb = mix(m.alb, m.alb * c(156, 142, 120), dirt * 0.45)
        m.alb = mix(m.alb, m.alb * 1.3, pulls * 0.5)
        m.h = h * 0.00085 + slub * 0.00008 + crease * 0.0012 + pulls * 0.0004
        m.rough = rough + fuzz * 0.015 - worn * 0.05
        return m, dict(mean=mean, ao=0.55, normal=0.8, radii=(0.002, 0.008, 0.04), wear=0.1)
    return build


def linen():
    k = Canvas(0.6, 0.6)
    h, slub, _o = weave_maps(k, 2500, 150, 150, 1)
    fuzz = k.gn(0.004, 2510, 0.9)
    m = Mat(k, (0, 0, 0))
    stain = smooth(0.4, 2.2, k.gn(0.25, 2511, 1.9))
    ring = k.gn(0.20, 2512, 2.6)
    tide = np.exp(-((ring - 1.3) / 0.07) ** 2)
    folds = k.gn(0.20, 2513, 2.6, sx=3.0, ang=0.5) + k.gn(0.20, 2514, 2.6, sx=3.0, ang=-0.7) * 0.7
    m.alb = tint(c(176, 164, 138), 0.84 + h * 0.20 + slub * 0.045 + fuzz * 0.035)
    m.alb = mix(m.alb, m.alb * c(222, 206, 176), stain * 0.42)
    m.alb = mix(m.alb, m.alb * c(206, 178, 136), tide * 0.18)
    m.h = h * 0.0006 + slub * 0.00008 + folds * 0.0016
    m.rough = 0.90 + fuzz * 0.015
    return m, dict(mean=(0.560, 0.512, 0.420), ao=0.5, normal=0.8, radii=(0.002, 0.008, 0.04), wear=0.1)


def leather():
    k = Canvas(0.5, 0.5)                                                     # nakładane w skali 0.32 m (drobne lico)
    pts = k.relaxed_points(1500, 2601, 1)
    ids, lx, ly, edge = k.voronoi(pts, soft=0.0012, wx=k.gn(0.04, 2602) * 0.0025, wy=k.gn(0.04, 2603) * 0.0025)
    grain = smooth(0.0, 0.0030, edge)
    crease = k.fissures(2604, 60, 0.14, 0.012, 0.18, 0.0016, 0.12) * smooth(-0.3, 1.2, k.gn(0.2, 2605))
    worn = smooth(0.2, 2.1, k.gn(0.20, 2606, 1.9))
    dark = smooth(0.2, 2.0, k.gn(0.25, 2607, 2.0))
    fine = k.gn(0.004, 2608, 1.0)
    scr = scratches(k, np.random.default_rng(2609), 70, 0.015, 0.09, 0.0010)
    m = Mat(k, (0, 0, 0))
    m.alb = tint(c(92, 62, 42), 0.90 + grain * 0.10 + fine * 0.05)
    m.alb = mix(m.alb, tint(c(138, 100, 68), 0.93 + grain * 0.08 + fine * 0.04), worn * 0.50)
    m.alb = mix(m.alb, m.alb * c(130, 112, 100), dark * 0.6)
    m.alb = mix(m.alb, tint(c(150, 114, 80)), scr * 0.45)
    m.tone(1 - crease * 0.38)
    m.h = grain * 0.00042 + k.gn(0.10, 2610, 2.5) * 0.0008 - crease * 0.0009 - scr * 0.0002
    m.rough = 0.60 + worn * 0.12 - dark * 0.06 + (1 - grain) * 0.08 + scr * 0.08
    return m, dict(mean=(0.285, 0.205, 0.145), ao=0.8, normal=1.0, radii=(0.0015, 0.005, 0.02))


def paper():
    k = Canvas(0.5, 0.5)
    fib = k.gn(0.012, 2701, 1.4, sx=3.0) * 0.5 + k.gn(0.012, 2702, 1.4, sy=3.0) * 0.5
    cloud = k.gn(0.20, 2703, 2.0)
    fox = smooth(1.9, 2.5, k.gn(0.022, 2704, 2.4)) * smooth(0.0, 1.4, k.gn(0.2, 2705))
    tide = np.exp(-((k.gn(0.22, 2706, 2.6) - 1.2) / 0.06) ** 2)
    crease = k.gn(0.12, 2707, 2.6)
    folds = k.fissures(2708, 9, 0.20, 0.03, 0.05, 0.0012, 0.0)
    vein = k.lines(k.gn(0.09, 2709, 2.4), 0.0012) * smooth(0.3, 1.4, k.gn(0.2, 2710))
    m = Mat(k, (0, 0, 0))
    m.alb = tint(c(182, 162, 122), 1 + fib * 0.035 + cloud * 0.030)
    m.alb = mix(m.alb, tint(c(134, 98, 58)), fox * 0.40 + tide * 0.28)
    m.tone(1 - folds * 0.22 - vein * 0.05)
    m.h = fib * 0.00006 + crease * 0.0005 - folds * 0.0005
    m.rough = 0.86 + fib * 0.02
    return m, dict(mean=(0.560, 0.480, 0.350), ao=0.6, normal=0.9, radii=(0.002, 0.008, 0.03))


def bone():
    k = Canvas(0.3, 0.3)
    fine = k.gn(0.004, 2801, 1.1)
    strand = k.gn(0.010, 2802, 1.8, sy=7.0)
    pores = smooth(1.6, 2.4, k.gn(0.0035, 2803, 2.0)) * smooth(0.0, 1.4, k.gn(0.08, 2804))
    stain = smooth(-0.2, 1.9, k.gn(0.10, 2805, 1.9))
    crack = k.fissures(2806, 9, 0.09, 0.008, 0.05, 0.0009, 0.05, np.pi / 2, 0.35, 0.15)
    m = Mat(k, (0, 0, 0))
    m.alb = tint(c(188, 172, 134), 1 + fine * 0.03 + strand * 0.035)
    m.alb = mix(m.alb, tint(c(118, 92, 58)), stain * 0.50 + pores * 0.35)
    m.tone(1 - crack * 0.5)
    m.h = strand * 0.00012 - pores * 0.0005 - crack * 0.0007 + k.gn(0.06, 2807, 2.6) * 0.0007
    m.rough = 0.64 + stain * 0.16 + pores * 0.08
    return m, dict(mean=(0.545, 0.478, 0.350), ao=0.9, normal=1.0, radii=(0.001, 0.003, 0.012))


def wax():
    k = Canvas(0.3, 0.3)
    drip = k.gn(0.030, 2901, 2.8, sy=6.0)
    run = smooth(-0.4, 2.8, drip)
    soft = k.gn(0.08, 2902, 2.6)
    fine = k.gn(0.004, 2903, 1.2)
    dirt = smooth(0.8, 2.4, k.gn(0.05, 2904, 1.7) - run * 0.6)
    soot = smooth(1.2, 2.6, k.gn(0.10, 2905, 1.9))
    m = Mat(k, (0, 0, 0))
    m.alb = tint(c(208, 186, 138), 1 + soft * 0.03 + run * 0.06)
    m.alb = mix(m.alb, tint(c(132, 106, 70)), dirt * 0.35)
    m.alb = mix(m.alb, tint(c(84, 72, 58)), soot * 0.22)
    m.h = run * 0.0016 + drip * 0.0001 + soft * 0.0005 + fine * 0.00002
    m.rough = 0.44 + dirt * 0.22 + fine * 0.015 - run * 0.06
    return m, dict(mean=(0.660, 0.575, 0.410), ao=0.6, normal=1.0, radii=(0.0015, 0.005, 0.02))


def marble():
    k = Canvas(1.0, 1.0)
    veinf = k.gn(0.40, 3001, 2.1, sx=2.0, ang=0.8)
    v1 = k.lines(veinf, 0.0035) * smooth(-0.4, 1.2, k.gn(0.4, 3002))
    v2 = np.exp(-(veinf / 0.16) ** 2) * smooth(-0.6, 1.0, k.gn(0.4, 3003))
    v3 = k.lines(k.gn(0.14, 3004, 2.0, sx=1.5, ang=0.6), 0.0014) * smooth(0.2, 1.4, k.gn(0.3, 3005))
    cloud = k.gn(0.35, 3006, 2.0)
    sugar = k.gn(0.004, 3007, 0.8)
    eros = smooth(0.3, 2.0, k.gn(0.18, 3008, 1.8))
    pits = smooth(1.7, 2.5, k.gn(0.009, 3009, 1.8)) * (0.25 + eros)
    crack = k.fissures(3010, 6, 0.45, 0.03, 0.10, 0.0020, 0.06)
    rain = streaks(k, 3011, 7.0, 0.07)
    m = Mat(k, (0, 0, 0))
    m.alb = tint(c(190, 186, 174), 1 + cloud * 0.045 + sugar * 0.022)
    m.alb = mix(m.alb, tint(c(126, 126, 124)), v2 * 0.28 + v1 * 0.40 + v3 * 0.30)
    m.alb = mix(m.alb, tint(c(168, 154, 124)), smooth(0.4, 2.0, k.gn(0.3, 3014)) * 0.45)
    m.alb = mix(m.alb, tint(c(88, 86, 74)), rain * 0.24 + pits * 0.30)
    m.tone(1 - crack * 0.45)
    m.h = -eros * 0.0006 + eros * sugar * 0.00014 - pits * 0.0010 - crack * 0.0014 - v1 * 0.0002 + k.gn(0.15, 3015, 2.6) * 0.0009
    m.rough = 0.46 + eros * 0.24 + pits * 0.1 + rain * 0.10 + sugar * 0.02
    return m, dict(mean=(0.545, 0.525, 0.475), ao=0.9, normal=1.1, radii=(0.002, 0.007, 0.03))


def flame():
    """Płomień: V = 0 czubek, V = 1 knot, U obiega kroplę dookoła (okresowe tylko w U)."""
    k = Canvas(1.0, 1.0)
    v = k.Y + k.gn(0.5, 3101, 2.6, sy=2.5) * 0.030
    lick = k.gn(0.25, 3102, 2.4, sy=5.0)
    stops = np.array([0.0, 0.16, 0.42, 0.70, 0.86, 1.0])
    cols = np.array([(0.95, 0.26, 0.03), (1.0, 0.42, 0.07), (1.0, 0.62, 0.20), (1.0, 0.74, 0.36), (0.74, 0.38, 0.13), (0.14, 0.16, 0.40)])
    em = np.stack([np.interp(v, stops, cols[:, i]) for i in range(3)], 2)
    glow = np.interp(v, [0, 0.12, 0.45, 0.72, 0.9, 1.0], [0.70, 0.85, 1.0, 1.0, 0.62, 0.38])
    m = Mat(k, c(24, 12, 5), 1.0)
    m.emission = np.clip(em * (glow * (1 + lick * 0.05))[..., None], 0, 1)
    m.alb = em * 0.12
    m.h = lick * 0.004
    m.alpha = np.clip(np.interp(v, [0, 0.08, 0.3, 0.75, 0.92, 1.0], [0.55, 0.82, 0.96, 0.95, 0.62, 0.35]) + lick * 0.02, 0, 1)
    return m, dict(mean=None, ao=0.0, normal=0.4, wear=0.0)


def ember():
    k = Canvas(0.5, 0.5)
    rng = np.random.default_rng(3201)
    pts = k.relaxed_points(95, 3202, 2)
    n = len(pts)
    ids, lx, ly, edge = k.voronoi(pts, soft=0.0022, wx=k.gn(0.05, 3203) * 0.003, wy=k.gn(0.05, 3204) * 0.003)
    lump = np.sqrt(np.clip(edge / 0.024, 0, 1))
    fp = k.relaxed_points(700, 3205, 1)
    fid, fx_, fy_, fe = k.voronoi(fp, wx=k.gn(0.03, 3206) * 0.002, wy=k.gn(0.03, 3207) * 0.002)
    check = smooth(0.0016, 0.0002, fe)                                       # kostkowe spękanie węgla
    heat = k.gn(0.16, 3208, 2.2) + spread(rng, n, -0.8, 0.8)[ids]
    fine = k.gn(0.005, 3209, 1.1)
    ash = smooth(0.0, 1.3, fine * 0.5 + k.gn(0.03, 3210, 1.7) + lump * 0.8 - 0.3) * smooth(0.9, -0.9, heat)
    gap = smooth(0.0060, 0.0004, edge)
    hot = np.clip(gap * smooth(-1.4, 1.0, heat) * 1.0 + check * smooth(-0.5, 1.3, heat) * 0.8 + smooth(0.4, 2.0, heat + fine * 0.15) * 0.62, 0, 1)
    hot = hot * (1 - ash * 0.75)
    m = Mat(k, (0, 0, 0), 0.92)
    m.alb = tint(c(34, 30, 29), 1 + fine * 0.10)
    m.alb = mix(m.alb, tint(c(132, 126, 118), 1 + fine * 0.07), ash * 0.75)
    m.alb = mix(m.alb, tint(c(96, 34, 14)), hot * 0.6)
    m.h = lump * 0.012 - check * 0.0009 + fine * 0.00012
    stops = [0.0, 0.15, 0.45, 0.8, 1.0]
    cols = np.array([(0, 0, 0), (0.24, 0.02, 0.0), (0.78, 0.17, 0.02), (1.0, 0.45, 0.09), (1.0, 0.70, 0.28)])
    m.emission = np.stack([np.interp(hot, stops, cols[:, i]) for i in range(3)], 2)
    return m, dict(mean=None, ao=0.7, normal=1.0, radii=(0.002, 0.006, 0.02))


def steel():
    """Znoszona, jasna stal płytowa: polerskie rysy w kilku kierunkach, nalot i drobna korozja w zagłębieniach."""
    k = Canvas(0.8, 0.8)
    rng = np.random.default_rng(3301)
    pts = k.relaxed_points(300, 3302, 2)
    ids, lx, ly, _e = k.voronoi(pts)
    dent = k.blur((lx ** 2 + ly ** 2) * 0.7 * rng.uniform(0.2, 1.0, len(pts))[ids], 0.004)
    swell = k.gn(0.20, 3303, 2.6)
    low = smooth(-0.3, 2.0, k.gn(0.15, 3304, 1.9) - cc.cavity(k, -dent, 0.010) * 6.0)      # nalot zbiera się niżej
    polish = k.gn(0.05, 3305, 1.5, sx=9.0, ang=0.35) * 0.6 + k.gn(0.05, 3306, 1.5, sx=9.0, ang=-0.6) * 0.4
    fine = k.gn(0.005, 3307, 1.0)
    scr = np.maximum(scratches(k, rng, 520, 0.01, 0.10, 0.0011) * 0.7, scratches(k, rng, 60, 0.04, 0.22, 0.0018))
    pit = smooth(1.9, 2.7, k.gn(0.010, 3308, 1.8)) * smooth(0.0, 1.6, k.gn(0.12, 3309))
    rust = smooth(1.5, 3.2, k.gn(0.07, 3310, 1.5) + pit * 1.2 + low * 0.5)
    m = Mat(k, (0, 0, 0))
    m.alb = tint(c(158, 160, 162), 1 + polish * 0.030 + swell * 0.025 + fine * 0.015)
    m.alb = mix(m.alb, tint(c(98, 94, 90)), low * 0.42)
    m.alb = mix(m.alb, tint(c(104, 72, 50)), rust * 0.50 + pit * 0.25)
    m.alb = mix(m.alb, tint(c(196, 198, 200)), scr * 0.42)
    m.h = dent + swell * 0.0005 - scr * 0.00012 - pit * 0.0004 + polish * 0.00002
    m.rough = 0.36 + low * 0.13 + rust * 0.28 + pit * 0.10 + polish * 0.022 - scr * 0.04
    m.metal = np.clip(0.80 - low * 0.12 - rust * 0.55 - pit * 0.25, 0, 1)
    return m, dict(mean=(0.545, 0.545, 0.545), ao=0.6, normal=1.1, radii=(0.003, 0.009, 0.03), wear=0.15)


RED = cloth(2300, c(106, 42, 37), c(128, 80, 66), (0.300, 0.128, 0.112), 2)
BLUE = cloth(2400, c(52, 61, 80), c(88, 96, 106), (0.180, 0.208, 0.258), 2)

# slot: (slug, funkcja, kafel w metrach, rozmiar px, opcje .tres)
ARCH = {
    "M_Castle_Ashlar": ("ashlar", ashlar, (3.2, 3.2), 1024, {}),
    "M_Castle_AshlarInner": ("ashlar_inner", ashlar_inner, (3.2, 3.2), 1024, {}),
    "M_Castle_Plaster": ("plaster", plaster, (3.2, 3.2), 1024, {}),
    "M_Castle_Flagstone": ("flagstone", flagstone, (3.2, 3.2), 1024, {}),
    "M_Castle_Cobble": ("cobble", cobble, (2.4, 2.4), 1024, {}),
    "M_Castle_Planks": ("planks", planks_floor, (2.4, 3.2), 1024, {}),
    "M_Castle_Beam": ("beam", beam, (1.2, 2.4), 1024, {}),
    "M_Castle_Rubble": ("rubble", rubble, (2.4, 2.4), 1024, {}),
    "M_Castle_TileFloor": ("tile_floor", tile_floor, (2.0, 2.0), 1024, {}),
    "M_Castle_Iron": ("iron", iron, (0.8, 0.8), 512, {"metal": True}),
    "M_Castle_Lead": ("lead", lead, (2.4, 2.4), 1024, {"metal": True}),
    "M_Castle_Slate": ("slate", slate, (2.0, 2.0), 1024, {}),
    "M_Castle_Water": ("water", water, (3.0, 3.0), 1024, {}),
}


PROPS = {
    "M_Castle_LeadedGlass": ("leaded_glass", leaded_glass, (0.96, 0.96), 1024, {"alpha": True, "two_sided": True}),
    "M_Castle_Oak": ("oak", oak, (0.8, 1.6), 512, {}),
    "M_Castle_Steel": ("steel", steel, (0.8, 0.8), 512, {"metal": True}),
    "M_Castle_Gold": ("gold", gold, (0.5, 0.5), 512, {"metal": True}),
    "M_Castle_Cloth_Red": ("cloth_red", RED, (0.6, 0.6), 512, {"two_sided": True}),
    "M_Castle_Cloth_Blue": ("cloth_blue", BLUE, (0.6, 0.6), 512, {"two_sided": True}),
    "M_Castle_Linen": ("linen", linen, (0.6, 0.6), 512, {"two_sided": True}),
    "M_Castle_Leather": ("leather", leather, (0.32, 0.32), 512, {}),
    "M_Castle_Paper": ("paper", paper, (0.5, 0.5), 512, {"two_sided": True}),
    "M_Castle_Bone": ("bone", bone, (0.3, 0.3), 512, {}),
    "M_Castle_Wax": ("wax", wax, (0.3, 0.3), 512, {}),
    "M_Castle_Marble": ("marble", marble, (1.0, 1.0), 512, {}),
    "M_Castle_Flame": ("flame", flame, None, 512, {"alpha": True, "emission": 1.6, "extra": "disable_receive_shadows = true"}),
    "M_Castle_Ember": ("ember", ember, (0.5, 0.5), 512, {"emission": 2.0}),
}


def main():
    only = set(sys.argv[1:])
    from castle_pictures import PICTURES
    table = {**ARCH, **PROPS, **PICTURES}
    for slot, (slug, fn, uv, size, opt) in table.items():
        if only and not only & {slot, slug}:
            continue
        m, how = fn()
        alb, n, rough = bake(m, **how)
        px = size if isinstance(size, tuple) else (size, size)
        if px[1] == 2 * N:                                                   # chodnik: druga połowa to odbicie w V
            alb, rough = np.concatenate([alb, alb[::-1]]), np.concatenate([rough, rough[::-1]])
            n = np.concatenate([n, n[::-1] * (1, -1, 1)])
        cc.write_maps(slug, m, alb, n, rough, px)
        cc.write_tres(slot, slug, uv, **opt)
        print(slot, "albedo", alb.reshape(-1, 3).mean(0).round(3), "szorstkosc %.2f" % rough.mean(), flush=True)


if __name__ == "__main__":
    main()
