"""Ryby rzeczne: pstrąg potokowy, lipień, strzebla potokowa (umowa: claude/ryby.md).

Uruchomienie (deterministyczne, żaden .blend nie jest otwierany):
  nice -n 15 blender -b --factory-startup -P assets/blender/generate_fish.py -- [katalog_wyjściowy]
Domyślnie assets/models/wildlife/fish/<id>.glb oraz <id>_lod1.glb.

Układ: nos +Y (Godot -Z), grzbiet +Z (Godot +Y), początek w środku ciężkości tułowia. Wszystkie wymiary gatunków
są ułamkami długości całkowitej L: u = 0 na nosie, 1 na końcu płetwy ogonowej; z = 0 to linia środka ciała.
UV: rzut z boku, U = u, w pionie 1 UV = 0.5 L, linia środka na 0.5, grzbiet u góry obrazu.
Kolor wierzchołka: R okluzja, G = 1 na błonach płetw, B = u. Bez szkieletu: ciało wygina shader według B.
Płetwy to pojedyncze powierzchnie (materiał dwustronny). Parzyste odchodzą w dół i na bok, żeby w rzucie UV
wystawały spod brzucha i nie dostawały pikseli tułowia.
"""
import math
import os
import sys

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__))
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = argv[0] if argv else os.path.abspath(os.path.join(HERE, "..", "models", "wildlife", "fish"))
BEND_DEG = 25.0  # wygięcie, przy którym płetwy nie mogą się przecinać

# profile: (u, góra, dół, półszerokość) w ułamkach L
FISH = {
    "pstrag": {
        "length": 0.28, "budget": (700, 120),
        "profile": [(0.0, 0.004, -0.016, 0.006), (0.012, 0.014, -0.025, 0.015), (0.04, 0.031, -0.041, 0.027), (0.08, 0.047, -0.056, 0.037),
                    (0.13, 0.062, -0.070, 0.045), (0.18, 0.074, -0.081, 0.050), (0.22, 0.082, -0.088, 0.053), (0.30, 0.094, -0.099, 0.056),
                    (0.38, 0.100, -0.104, 0.057), (0.47, 0.098, -0.102, 0.055), (0.56, 0.088, -0.092, 0.049), (0.65, 0.071, -0.075, 0.039),
                    (0.73, 0.055, -0.057, 0.028), (0.80, 0.045, -0.045, 0.019), (0.850, 0.042, -0.042, 0.011), (0.882, 0.042, -0.042, 0.0)],
        "power": (0.80, 1.0),
        "nose": -0.004, "mouth": (-0.010, -0.034, 0.112), "mouth_depth": 0.80,
        "head_rings": (0.012, 0.042, 0.080, 0.112), "gill": (0.196, 0.034, 0.895),
        "rings": (0.150, 0.285, 0.375, 0.465, 0.555, 0.640, 0.720, 0.790, 0.848, 0.882),
        "eye": (0.080, 0.013, 0.0165),
        "median": {
            "dorsal": {"n": 8, "base": (0.405, 0.555), "up": True, "rows": 2, "tips": [(0.432, 0.128), (0.452, 0.176), (0.490, 0.177), (0.532, 0.162), (0.566, 0.143), (0.590, 0.124)]},
            "adipose": {"n": 5, "base": (0.700, 0.728), "up": True, "rows": 1, "tips": [(0.716, 0.076), (0.738, 0.089), (0.756, 0.078)]},
            "anal": {"n": 6, "base": (0.655, 0.735), "up": False, "rows": 2, "tips": [(0.690, -0.120), (0.712, -0.142), (0.740, -0.133), (0.764, -0.108)]},
        },
        "tail": {"n": 13, "base_u": 0.868, "rows": 3, "tips": [(0.978, 0.112), (1.0, 0.092), (0.990, 0.055), (0.977, 0.020), (0.977, -0.020), (0.990, -0.055), (1.0, -0.092), (0.978, -0.112)]},
        # płetwy parzyste: (u0, u1, kąt nasady), promienie (na bok, w tył, w górę)
        "pectoral": {"n": 7, "root": (0.236, 0.264, -74.0), "rays": [(0.077, 0.046, -0.048), (0.100, 0.074, -0.060), (0.088, 0.094, -0.050), (0.048, 0.076, -0.032)]},
        "pelvic": {"n": 6, "root": (0.500, 0.530, -75.0), "rays": [(0.046, 0.036, -0.044), (0.058, 0.060, -0.052), (0.048, 0.072, -0.042), (0.026, 0.058, -0.024)]},
    },
    "lipien": {
        "length": 0.32, "budget": (700, 120),
        "profile": [(0.0, -0.004, -0.020, 0.005), (0.011, 0.009, -0.026, 0.014), (0.036, 0.027, -0.037, 0.024), (0.07, 0.045, -0.050, 0.033),
                    (0.11, 0.062, -0.062, 0.040), (0.15, 0.075, -0.071, 0.045), (0.19, 0.086, -0.079, 0.048), (0.27, 0.098, -0.089, 0.050),
                    (0.34, 0.099, -0.093, 0.050), (0.43, 0.092, -0.091, 0.048), (0.53, 0.079, -0.082, 0.043), (0.63, 0.062, -0.066, 0.034),
                    (0.71, 0.047, -0.050, 0.025), (0.78, 0.036, -0.037, 0.017), (0.830, 0.032, -0.032, 0.010), (0.860, 0.033, -0.033, 0.0)],
        "power": (0.86, 1.0),
        "nose": -0.010, "mouth": (-0.018, -0.029, 0.062), "mouth_depth": 0.84,
        "head_rings": (0.011, 0.036, 0.062, 0.095), "gill": (0.160, 0.030, 0.895),
        "rings": (0.128, 0.245, 0.330, 0.425, 0.520, 0.610, 0.695, 0.770, 0.828, 0.860),
        "eye": (0.066, 0.011, 0.0165),
        "median": {
            "dorsal": {"n": 10, "base": (0.285, 0.525), "up": True, "rows": 2, "tips": [(0.292, 0.128), (0.325, 0.172), (0.375, 0.193), (0.435, 0.205), (0.500, 0.213), (0.560, 0.203), (0.588, 0.162), (0.560, 0.112)]},
            "adipose": {"n": 5, "base": (0.690, 0.715), "up": True, "rows": 1, "tips": [(0.704, 0.064), (0.724, 0.075), (0.740, 0.065)]},
            "anal": {"n": 6, "base": (0.640, 0.715), "up": False, "rows": 2, "tips": [(0.668, -0.108), (0.690, -0.125), (0.718, -0.113), (0.738, -0.088)]},
        },
        "tail": {"n": 13, "base_u": 0.848, "rows": 3, "tips": [(0.982, 0.116), (1.0, 0.106), (0.968, 0.058), (0.938, 0.018), (0.938, -0.018), (0.968, -0.058), (1.0, -0.106), (0.982, -0.116)]},
        "pectoral": {"n": 7, "root": (0.198, 0.222, -74.0), "rays": [(0.065, 0.044, -0.048), (0.083, 0.070, -0.060), (0.070, 0.086, -0.048), (0.040, 0.066, -0.032)]},
        "pelvic": {"n": 6, "root": (0.440, 0.468, -75.0), "rays": [(0.046, 0.040, -0.046), (0.058, 0.066, -0.056), (0.048, 0.080, -0.044), (0.026, 0.062, -0.024)]},
    },
    "strzebla": {
        "length": 0.08, "budget": (160, 40),
        "profile": [(0.0, 0.004, -0.018, 0.012), (0.022, 0.028, -0.036, 0.033), (0.08, 0.056, -0.058, 0.050), (0.14, 0.072, -0.071, 0.058),
                    (0.20, 0.081, -0.080, 0.062), (0.32, 0.088, -0.090, 0.064), (0.44, 0.084, -0.087, 0.060), (0.56, 0.070, -0.072, 0.049),
                    (0.68, 0.052, -0.053, 0.034), (0.78, 0.040, -0.040, 0.021), (0.855, 0.036, -0.036, 0.0)],
        "power": (0.84, 1.0),
        "nose": -0.005, "rings": (0.030, 0.105, 0.200, 0.340, 0.500, 0.660, 0.780, 0.855),
        "eye": (0.080, 0.014, 0.024), "small": True,
        "median": {
            "dorsal": {"n": 4, "base": (0.490, 0.590), "up": True, "rows": 1, "tips": [(0.545, 0.166), (0.590, 0.150), (0.640, 0.098)]},
            "anal": {"n": 4, "base": (0.600, 0.690), "up": False, "rows": 1, "tips": [(0.650, -0.146), (0.690, -0.132), (0.730, -0.080)]},
        },
        "tail": {"n": 7, "base_u": 0.835, "rows": 1, "tips": [(0.985, 0.108), (1.0, 0.090), (0.945, 0.0), (1.0, -0.090), (0.985, -0.108)]},
        "pectoral": {"n": 4, "root": (0.225, 0.250, -70.0), "rays": [(0.083, 0.066, -0.066), (0.062, 0.094, -0.046), (0.040, 0.068, -0.030)]},
        "pelvic": {"n": 3, "root": (0.455, 0.480, -72.0), "rays": [(0.053, 0.054, -0.056), (0.036, 0.068, -0.030)]},
    },
}


def pchip(xs, ys):
    """Gładka interpolacja bez przestrzeleń (Fritsch-Carlson), żeby obrys nie falował między stacjami."""
    xs, ys = np.array(xs, float), np.array(ys, float)
    h = np.diff(xs)
    d = np.diff(ys) / h
    m = np.zeros(len(xs))
    m[0], m[-1] = d[0], d[-1]
    for i in range(1, len(xs) - 1):
        if d[i - 1] * d[i] > 0:
            w1, w2 = 2 * h[i] + h[i - 1], h[i] + 2 * h[i - 1]
            m[i] = (w1 + w2) / (w1 / d[i - 1] + w2 / d[i])

    def f(x):
        i = int(np.clip(np.searchsorted(xs, x) - 1, 0, len(h) - 1))
        t = min(max((x - xs[i]) / h[i], 0.0), 1.0)
        return float((1 + 2 * t) * (1 - t) ** 2 * ys[i] + t * (1 - t) ** 2 * h[i] * m[i]
                     + t * t * (3 - 2 * t) * ys[i + 1] + t * t * (t - 1) * h[i] * m[i + 1])
    return f


def densify(tips, n):
    """Dokłada punkty na krzywej Catmulla-Roma w najdłuższych odcinkach obrysu; punkty kontrolne zostają."""
    ctrl = [Vector((*p, 0.0)[:3]) for p in tips]
    if len(ctrl) >= n:
        return tips
    segs = [1] * (len(ctrl) - 1)
    for _ in range(n - len(ctrl)):
        k = max(range(len(segs)), key=lambda i: ((ctrl[i + 1] - ctrl[i]).length / segs[i], -i))
        segs[k] += 1
    out = []
    for i, m in enumerate(segs):
        p1, p2 = ctrl[i], ctrl[i + 1]
        p0, p3 = ctrl[max(i - 1, 0)], ctrl[min(i + 2, len(ctrl) - 1)]
        t1, t2 = (p2 - p0) * 0.5, (p3 - p1) * 0.5
        lim = (p2 - p1).length  # bez pętli przy ostrych końcach płatów
        t1, t2 = (t if t.length <= lim else t.normalized() * lim for t in (t1, t2))
        for j in range(m):
            t = j / m
            q = p1 * (2 * t**3 - 3 * t**2 + 1) + t1 * (t**3 - 2 * t**2 + t) + p2 * (3 * t**2 - 2 * t**3) + t2 * (t**3 - t**2)
            out.append(tuple(q)[:len(tips[0])])
    return out + [tips[-1]]


class Fish:
    def __init__(self, fid, lod):
        self.id, self.lod, self.d = fid, lod, FISH[fid]
        p = self.d["profile"]
        us = [r[0] for r in p]
        self.top, self.bot, self.wid = (pchip(us, [r[k] for r in p]) for k in (1, 2, 3))
        # środek ciężkości tułowia z całki pól przekrojów, ten sam dla obu poziomów szczegółów
        s = np.linspace(0, us[-1], 400)
        a = np.array([self.wid(u) * (self.top(u) - self.bot(u)) for u in s])
        self.uc = round(float((s * a).sum() / a.sum()), 3)
        self.verts, self.faces, self.membrane, self.index = [], [], [], {}

    # --- wierzchołki ---
    def v(self, x, u, z, fin=False, weld=True):
        key = (round(x, 6), round(u, 6), round(z, 6))
        if weld and key in self.index:
            return self.index[key]
        self.verts.append((x, u, z))
        self.membrane.append(fin)
        if weld:
            self.index[key] = len(self.verts) - 1
        return len(self.verts) - 1

    def tri(self, a, b, c):
        # trójkąt leżący cały w płaszczyźnie symetrii powstałby dwa razy, z obu stron
        flat = not self.membrane[a] and all(abs(self.verts[k][0]) < 1e-9 for k in (a, b, c))
        if len({a, b, c}) == 3 and not flat:
            self.faces.append((a, b, c))

    # --- tułów ---
    def surf(self, u, deg, sx=1.0, sz=1.0):
        c, s = max(math.cos(math.radians(deg)), 0.0), math.sin(math.radians(deg))
        ex, ez = self.d["power"]
        mid = 0.5 * (self.top(u) + self.bot(u))
        half = 0.5 * (self.top(u) - self.bot(u))
        return (0.0 if c < 1e-6 else self.wid(u) * c ** ex * sx, u, mid + half * math.copysign(abs(s) ** ez, s) * sz)

    def angle_at(self, u, z):
        mid, half = 0.5 * (self.top(u) + self.bot(u)), 0.5 * (self.top(u) - self.bot(u))
        q = max(-0.95, min(0.95, (z - mid) / half))
        return math.degrees(math.asin(math.copysign(abs(q) ** (1 / self.d["power"][1]), q)))

    def body(self):
        d = self.d
        rings = []  # każdy pierścień: [(kąt, punkt)] od grzbietu do brzucha, prawa połowa
        small = d.get("small", False)
        if self.lod:
            if small:
                angs, us = (90, 0, -90), (0.08, 0.32, 0.62)
            else:
                angs, us = (90, 42, -4, -48, -90), (0.045, 0.16, 0.34, 0.54, 0.75)
            rings = [[(a, self.surf(u, a)) for a in angs] for u in us]
            end = d["profile"][-1][0]  # trzon kończy się pionową krawędzią schowaną w płetwie ogonowej
            rings.append([(a, self.surf(end, a)) for a in (90, -90)])
        elif small:
            six, five, four = (90, 45, 0, -45, -90), (90, 28, -28, -90), (90, 0, -90)
            for i, u in enumerate(d["rings"]):
                angs = five if i in (0, 5) else (four if i > 5 else six)
                rings.append([(a, self.surf(u, a)) for a in angs])
        else:
            m0, m1, mu = d["mouth"]
            for i, u in enumerate(d["head_rings"]):
                am = self.angle_at(u, m0 + (m1 - m0) * u / mu)
                gap = (16, 12, 10, 8)[i]
                depth = d["mouth_depth"] if u <= mu + 1e-6 else 1.0
                depth = depth + (1 - depth) * (0.55 if i == len(d["head_rings"]) - 1 or u == mu else 0.0)
                lo = am - gap
                ring = [(90, self.surf(u, 90)), (56, self.surf(u, 56)), (24, self.surf(u, 24)), (am + gap * 0.7, self.surf(u, am + gap * 0.7, 1.03)),
                        (am, self.surf(u, am, depth, 1.0)), (lo, self.surf(u, lo, 0.98)), ((lo - 90) / 2, self.surf(u, (lo - 90) / 2)), (-90, self.surf(u, -90))]
                rings.append(ring)
            twelve = (90, 58, 29, 0, -28, -57, -90)
            ten = (90, 48, 12, -24, -57, -90)
            eight = (90, 38, -8, -48, -90)
            first, *rest = d["rings"]
            rings.append([(a, self.surf(first, a)) for a in twelve])
            ug, bulge, step = d["gill"]
            for du, sx in ((0.0, 1.045), (0.007, step)):  # wieczko skrzelowe: krawędź wystaje, ciało za nią jest cofnięte
                ring = []
                for a in twelve:
                    k = math.cos(math.radians(a)) ** 2
                    open_ = min(1.0, max(0.0, (75 - a) / 40))  # u góry wieczko przechodzi w kark bez uskoku
                    u = ug + bulge * k + du
                    ring.append((a, self.surf(u, a, 1 + (sx - 1) * open_, 1 + ((0.985 if du else 1.0) - 1) * open_)))
                rings.append(ring)
            for i, u in enumerate(rest):
                angs = twelve if i < 4 else (ten if i < 6 else eight)
                rings.append([(a, self.surf(u, a)) for a in angs])
            rings[-1] = [(a, (0.0, p[1] + 0.022 * math.cos(math.radians(a)) ** 2, p[2])) for a, p in rings[-1]]  # pokrywa łusek zachodzi łukiem na ogon
        for side in (1, -1):
            nose = self.v(0.0, 0.0, d["nose"])
            prev = None
            for ring in rings:
                cur = [(a, self.v(side * p[0], p[1], p[2])) for a, p in ring]
                if prev is None:
                    for (_, a), (_, b) in zip(cur, cur[1:]):
                        self.tri(nose, a, b) if side > 0 else self.tri(nose, b, a)
                else:
                    self.stitch(prev, cur, side)
                prev = cur
        self.body_faces = len(self.faces)

    def stitch(self, a, b, side):
        """Zszywa pierścienie o różnej liczbie punktów; przy remisie wygrywa krótsza przekątna."""
        i = j = 0
        co = lambda k: Vector(self.verts[k])
        while i < len(a) - 1 or j < len(b) - 1:
            if i == len(a) - 1:
                step_a = False
            elif j == len(b) - 1:
                step_a = True
            else:
                da, db = abs(a[i + 1][0] - b[j][0]), abs(b[j + 1][0] - a[i][0])
                step_a = (co(a[i + 1][1]) - co(b[j][1])).length < (co(b[j + 1][1]) - co(a[i][1])).length if abs(da - db) < 14 else da < db
                flat = lambda *ks: all(abs(self.verts[k][0]) < 1e-9 for k in ks)
                if flat(a[i][1], b[j + 1][1], b[j][1]):  # leżałby w płaszczyźnie symetrii i zostawił dziurę
                    step_a = True
                elif flat(a[i][1], a[i + 1][1], b[j][1]):
                    step_a = False
                elif flat(a[i + 1][1], b[j][1], b[j + 1][1]):  # to samo o krok dalej, pod trzonem
                    step_a = False
            t = (a[i][1], a[i + 1][1], b[j][1]) if step_a else (a[i][1], b[j + 1][1], b[j][1])
            self.tri(*(t if side < 0 else (t[0], t[2], t[1])))
            i, j = (i + 1, j) if step_a else (i, j + 1)

    # --- płetwy ---
    def sheet(self, cols):
        """cols: lista promieni, każdy to lista punktów od nasady do krawędzi."""
        ids = [[self.v(*p, fin=True, weld=False) for p in c] for c in cols]
        for a, b in zip(ids, ids[1:]):
            for k in range(len(a) - 1):
                self.tri(a[k], b[k], b[k + 1])
                self.tri(a[k], b[k + 1], a[k + 1])

    def median(self, name, f):
        tips = f["tips"]
        extreme = max(tips, key=lambda t: abs(t[1]))
        if self.lod:
            tips = [tips[1], extreme, tips[-1]] if name == "dorsal" else [extreme, tips[-1]]
        else:
            tips = densify(tips, f["n"])
        n, rows = len(tips), 1 if self.lod else f["rows"]
        edge = self.top if f["up"] else self.bot
        sgn = 1 if f["up"] else -1
        cols = []
        for i, (tu, tz) in enumerate(tips):
            bu = f["base"][0] + (f["base"][1] - f["base"][0]) * i / (n - 1)
            bz = edge(bu) - sgn * 0.006
            col = []
            for r in range(rows + 1):
                t = r / rows
                lean = t ** 1.25  # promienie lekko wygięte do tyłu
                wave = 0.0035 * math.sin(9.0 * i / (n - 1) + 0.6) * t * t * (0 if self.lod else 1)
                col.append((wave, bu + (tu - bu) * lean, bz + (tz - bz) * t))
            cols.append(col)
        if self.lod and name in ("anal", "adipose") or (self.lod and self.d.get("small")):
            tip = (0.0, *extreme)
            ids = [self.v(*p, fin=True, weld=False) for p in (cols[0][0], cols[-1][0], tip)]
            self.tri(*ids)
        else:
            self.sheet(cols)

    def tail(self):
        f = self.d["tail"]
        tips, bu = f["tips"], f["base_u"]
        small = self.d.get("small", False)
        if self.lod:
            mid = min(t[0] for t in tips)
            hi = max(tips, key=lambda t: (t[0], t[1]))
            if small:
                r = self.v(0, bu - 0.02, 0, True, False)
                n = self.v(0, mid, 0, True, False)
                self.tri(r, self.v(0, hi[0], hi[1], True, False), n)
                self.tri(r, n, self.v(0, hi[0], -hi[1], True, False))
                return
            tips = [hi, (mid, 0.0), (hi[0], -hi[1])]
        else:
            tips = densify(tips, f["n"])
        rows = 1 if self.lod else f["rows"]
        h = self.top(bu) * 0.92
        cols = []
        for i, (tu, tz) in enumerate(tips):
            q = 1 - 2 * i / (len(tips) - 1)
            col = []
            for r in range(rows + 1):
                t = r / rows
                wave = 0.004 * math.sin(10.0 * i / (len(tips) - 1) + 0.4) * t * t * (0 if self.lod else 1)
                spread = 0.30 * t + 0.70 * t * t if abs(tz) > h else t  # przy nasadzie płetwa trzyma szerokość trzonu
                col.append((wave, bu + (tu - bu) * t, h * q + (tz - h * q) * (0.5 * spread + 0.5 * t)))
            cols.append(col)
        self.sheet(cols)

    def paired(self, f):
        u0, u1, deg = f["root"]
        rays = f["rays"]
        if not self.lod:
            rays = densify(rays, f["n"])  # krawędź błony jest okrągła
        rows = 1 if self.lod or self.d.get("small") else 2
        for side in (1, -1):
            cols = []
            for i, (out, back, up) in enumerate(rays):
                k = i / (len(rays) - 1)
                x, u, z = self.surf(u0 + (u1 - u0) * k, deg + 5 * k, 0.93, 0.97)
                col = []
                for r in range(rows + 1):
                    t = r / rows
                    curl = 0.10 * t * (1 - t) * 2  # błona wypukła ku górze
                    wave = 0.003 * math.sin(7.0 * k) * t * t * (0 if self.lod else 1)
                    col.append((side * (x + out * t), u + back * t, z + up * (t - curl) + wave))
                cols.append(col)
            if self.lod:
                self.tri(*[self.v(*p, fin=True, weld=False) for p in (cols[0][0], cols[1][-1], cols[-1][-1])])
            else:
                self.sheet(cols)

    # --- oczy ---
    def eyes(self):
        u0, z0, r = self.d["eye"]
        tree = BVHTree.FromPolygons([Vector(p) for p in self.verts], self.faces[:self.body_faces])
        n = 6 if self.d.get("small") else 8
        hit = lambda u, z: tree.ray_cast(Vector((1, u, z)), Vector((-1, 0, 0)))
        c, nrm, _, _ = hit(u0, z0)
        # uśredniona normalna: kopułka nie przechyla się z jedną płaską ścianą głowy
        nrm = sum((hit(u0 + r * math.cos(a), z0 + r * math.sin(a))[1] for a in (0.8, 2.4, 3.9, 5.5)), nrm.copy()).normalized()
        nrm = nrm if nrm.x > 0 else -nrm  # w układzie (x, u, z) nawinięcie jest lustrzane
        for side in (1, -1):
            rim, mid = [], []
            for k in range(n):
                a = 2 * math.pi * k / n
                du, dz = math.cos(a), math.sin(a)
                p = hit(u0 + r * du, z0 + r * dz)[0] - nrm * r * 0.06
                rim.append(self.v(side * p.x, p.y, p.z, weld=False))
                if n == 8:
                    q = Vector((c.x, u0 + 0.62 * r * du, z0 + 0.62 * r * dz)) + nrm * r * 0.21
                    q.x = c.x - (nrm.y * (q.y - c.y) + nrm.z * (q.z - c.z)) / nrm.x + nrm.x * r * 0.21
                    mid.append(self.v(side * q.x, q.y, q.z, weld=False))
            t = c + nrm * r * 0.32
            tip = self.v(side * t.x, t.y, t.z, weld=False)
            inner = mid or rim
            for k in range(n):
                j = (k + 1) % n
                tris = [(inner[k], inner[j], tip)]
                if mid:
                    tris += [(rim[k], rim[j], mid[j]), (rim[k], mid[j], mid[k])]
                for q in tris:
                    self.tri(*(q if side < 0 else (q[0], q[2], q[1])))

    # --- złożenie i kontrola ---
    def build(self):
        self.body()
        for name, f in self.d["median"].items():
            if not (self.lod and name == "adipose" and self.d.get("small")):
                self.median(name, f)
        self.tail()
        self.paired(self.d["pectoral"])
        if not (self.lod and self.d.get("small")):
            self.paired(self.d["pelvic"])
        if not self.lod:
            self.eyes()

    def occlusion(self, normals):
        """Okluzja z promieni na krótkim zasięgu: szczelina pyska, krawędź skrzeli, nasady płetw."""
        pts = [Vector(p) for p in self.verts]
        tree = BVHTree.FromPolygons(pts, self.faces)
        dirs = []
        for i in range(96):
            z = 1 - 2 * (i + 0.5) / 96
            a = i * math.pi * (3 - math.sqrt(5))
            s = math.sqrt(1 - z * z)
            dirs.append(Vector((s * math.cos(a), s * math.sin(a), z)))
        out = []
        for p, n, fin in zip(pts, normals, self.membrane):
            hit = tot = 0.0
            for d in dirs:
                w = abs(d.dot(n)) if fin else d.dot(n)
                if w <= 0.02:
                    continue
                tot += w
                loc, _, _, dist = tree.ray_cast(p + n * (0.0 if fin else 0.0012) + d * 0.0012, d, 0.05)
                if loc is not None:
                    hit += w * (1 - dist / 0.05)
            ao = 1 - hit / max(tot, 1e-6)
            under = 0.12 * max(0.0, -n.z) if not fin else 0.0  # brzuch nieco ciemniejszy
            out.append(max(0.3, min(1.0, ao - under)))
        return out

    def bend_check(self):
        """Wygina rybę łukiem o BEND_DEG w obie strony i liczy przecięcia płetw między sobą oraz z tułowiem poza nasadą."""
        parts = {}
        parent = list(range(len(self.verts)))

        def root(i):
            while parent[i] != i:
                i = parent[i]
            return i
        for f in self.faces:
            for k in f[1:]:
                parent[root(k)] = root(f[0])
        for f in self.faces:
            parts.setdefault(root(f[0]), []).append(f)
        body = parts.pop(root(self.faces[0][0]))
        fins = [fs for fs in parts.values() if self.membrane[fs[0][0]]]
        worst = 0
        for bend in (-BEND_DEG, 0.0, BEND_DEG):
            pts = []
            for x, u, z in self.verts:
                a = math.radians(bend) * u
                r = 1 / math.radians(bend) if bend else 0
                pts.append(Vector((r - (r - x) * math.cos(a), (r - x) * math.sin(a), z)) if bend else Vector((x, u, z)))
            trees = [BVHTree.FromPolygons(pts, fs) for fs in fins]
            bt = BVHTree.FromPolygons(pts, body)
            for i in range(len(fins)):
                worst += sum(len(trees[i].overlap(trees[j])) for j in range(i + 1, len(fins)))
                # wolna krawędź płetwy (wierzchołki poza nasadą) musi leżeć na zewnątrz tułowia
                roots = {k for f in fins[i] for k in f if bt.find_nearest(Vector(pts[k]))[3] < 0.012}
                for k in {k for f in fins[i] for k in f} - roots:
                    p = pts[k]
                    n, q = 0, p.copy()
                    while True:
                        h = bt.ray_cast(q, Vector((0.013, 0.021, 1)).normalized())
                        if h[0] is None:
                            break
                        n, q = n + 1, h[0] + Vector((0.013, 0.021, 1)).normalized() * 1e-5
                    worst += n % 2
        return worst

    def export(self):
        L, name = self.d["length"], self.id + ("_lod1" if self.lod else "")
        bpy.ops.wm.read_factory_settings(use_empty=True)
        me = bpy.data.meshes.new("Fish_" + name)
        me.from_pydata([(x * L, (self.uc - u) * L, z * L) for x, u, z in self.verts], [], self.faces)
        bm = bmesh.new()
        bm.from_mesh(me)
        for f in bm.faces:
            f.smooth = True
        bm.normal_update()
        bm.verts.ensure_lookup_table()
        vol = bm.calc_volume(signed=True)
        n_local = [Vector((v.normal.x, -v.normal.y, v.normal.z)) for v in bm.verts]
        uv = bm.loops.layers.uv.new("UVMap")
        for f in bm.faces:
            for lp in f.loops:
                _, u, z = self.verts[lp.vert.index]
                lp[uv].uv = (u, 0.5 + z / 0.5)
        bm.to_mesh(me)
        bm.free()
        col = me.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
        for i, ao in enumerate(self.occlusion(n_local)):
            col.data[i].color = (ao, 1.0 if self.membrane[i] else 0.0, self.verts[i][1], 1.0)
        me.color_attributes.active_color = col
        m = bpy.data.materials.new("M_Fish_" + self.id)
        m.use_backface_culling = False
        bsdf = m.node_tree.nodes.get("Principled BSDF") if m.node_tree else None
        if bsdf:
            bsdf.inputs["Base Color"].default_value = (0.35, 0.33, 0.24, 1)
            bsdf.inputs["Roughness"].default_value = 0.35
        me.materials.append(m)
        ob = bpy.data.objects.new("Fish_" + name, me)
        bpy.context.scene.collection.objects.link(ob)
        os.makedirs(OUT, exist_ok=True)
        bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, name + ".glb"), export_format="GLB", export_yup=True, export_apply=True,
                                  export_normals=True, export_vertex_color="ACTIVE", export_all_vertex_colors=False,
                                  export_animations=False, export_lights=False, export_cameras=False)
        size = [max(v[k] for v in self.verts) - min(v[k] for v in self.verts) for k in range(3)]
        tris, budget = len(self.faces), self.d["budget"][self.lod]
        cut = self.bend_check()
        print(f"[fish] {name}: {tris} tris (budzet {budget}), {len(self.verts)} wierzch., tulow {self.body_faces}, "
              f"rozmiar {size[1] * L:.4f} x {size[2] * L:.4f} x {size[0] * L:.4f} m, uc {self.uc}, objetosc {'+' if vol > 0 else '-'}, "
              f"przeciecia przy {BEND_DEG:.0f} st.: {cut}")
        assert tris <= budget and vol > 0 and abs(size[1] - 1) < 1e-6, name


for fish_id in FISH:
    for level in (0, 1):
        fish = Fish(fish_id, level)
        fish.build()
        fish.export()
