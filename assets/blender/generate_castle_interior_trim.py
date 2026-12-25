"""Wykończenie wnętrz zamku: belki, wsporniki, boazerie, sklepienia, podest tronu, blendy, siedziska, ślady przy tajnych drzwiach.

Uruchomienie (deterministyczne):
  nice -n 15 blender -b --factory-startup -P assets/blender/generate_castle_interior_trim.py -- [katalog] [strefa ...]
Wynik: assets/models/castle/interior_trim_<strefa>.glb (palas, loch, piwnice, donzon, wieze, brama, koszary) w układzie planu, bez przesunięć.
Wymiary i otwory z castle_plan.json, rozstawienie mebli z castle_interiors.json (boazeria omija gobeliny). Sloty M_Castle_*
(siano: M_Roof_Thatch, jak w rekwizytach). 1 UV = 2 m, słoje wzdłuż V. Kolor wierzchołka = odcień razy okluzja od ścian i podłogi.
Kolizje (*-convcolonly) tylko: podest tronu (z rampami), siedziska pod oknami, pilastry.
"""
import json
import math
import os
import random
import sys
import zlib

import bmesh
import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from castle_plan import STAIR_HOLE, TOWERS, tower_stair  # noqa: E402

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = os.path.abspath(argv[0]) if argv else os.path.abspath(os.path.join(HERE, "..", "models", "castle"))
ONLY = argv[1:]
DATA = os.path.abspath(os.path.join(HERE, "..", "..", "data", "world"))
PLAN = json.load(open(os.path.join(DATA, "castle_plan.json"), encoding="utf-8"))
INTER = json.load(open(os.path.join(DATA, "castle_interiors.json"), encoding="utf-8"))
ROOMS = {r["id"]: r for r in PLAN["pokoje"]}
UP = Vector((0, 0, 1))

INNER, ASHLAR, PLASTER, FLAG, PLANKS = "M_Castle_AshlarInner", "M_Castle_Ashlar", "M_Castle_Plaster", "M_Castle_Flagstone", "M_Castle_Planks"
BEAM, RUBBLE, TILE, IRON, OAK = "M_Castle_Beam", "M_Castle_Rubble", "M_Castle_TileFloor", "M_Castle_Iron", "M_Castle_Oak"
GOLD, PAPER, LINEN, HAY = "M_Castle_Gold", "M_Castle_Paper", "M_Castle_Linen", "M_Roof_Thatch"
RED, BLUE, LEATHER, MAP, STEEL = "M_Castle_Cloth_Red", "M_Castle_Cloth_Blue", "M_Castle_Leather", "M_Castle_Map", "M_Castle_Steel"
SMOOTH = 55.0
rnd = random.Random(7)


def V(*a):
    return Vector(a)


def lerp(a, b, t):
    return a + (b - a) * t


class Trim:
    """Zbieracz geometrii jednej strefy."""

    def __init__(self):
        self.bm = bmesh.new()
        self.uv = self.bm.loops.layers.uv.new("UVMap")
        self.col = self.bm.loops.layers.float_color.new("Col")
        self.mats, self.cols = [], []
        self.box_ = None                                    # bieżący pokój: (x0, y0, z0, x1, y1, z1)

    def room(self, rid, h=None):
        r = ROOMS[rid]
        z = r["z"]
        h = h or r["wysokosc"] or 50
        self.oct = None
        if "prostokat" in r:
            x0, y0, x1, y1 = r["prostokat"]
        else:
            c = r.get("srodek") or r["oktagon"]
            self.oct = (c, r["apotema"])
            x0, y0, x1, y1 = c[0] - 50, c[1] - 50, c[0] + 50, c[1] + 50
        self.box_ = (x0, y0, z, x1, y1, z + h)
        return self

    def shade(self, p, n):
        """Okluzja od płaszczyzn pokoju: im bliżej kąta, tym ciemniej (powierzchnia leżąca na płaszczyźnie nie ciemnieje od niej)."""
        if not self.box_:
            return 1.0
        x0, y0, z0, x1, y1, z1 = self.box_
        planes = [(p.x - x0, V(1, 0, 0), 0.40), (x1 - p.x, V(-1, 0, 0), 0.40), (p.y - y0, V(0, 1, 0), 0.40), (y1 - p.y, V(0, -1, 0), 0.40), (p.z - z0, V(0, 0, 1), 0.45), (z1 - p.z, V(0, 0, -1), 0.55)]
        if self.oct:
            c, a = self.oct
            planes = planes[4:]
            for i in range(8):
                d = V(math.cos(math.radians(45 * i)), math.sin(math.radians(45 * i)), 0)
                planes.append((a - (p - V(c[0], c[1], 0)).dot(d), -d, 0.40))
        k = 1.0
        for d, q, s in planes:
            if d < 1.5:
                k *= 1 - s * math.exp(-max(d, 0.0) / 0.30) * (1 - max(0.0, n.dot(q)))
        return k

    def add(self, verts, faces, m, grain=None, tone=1.0, centre=None, vary=0.10, world=True, uvs=None, normal=None):
        if m not in self.mats:
            self.mats.append(m)
        ix = self.mats.index(m)
        vs = [self.bm.verts.new(v) for v in verts]
        t = tone * (1 - rnd.uniform(0, vary))
        wood = m in (BEAM, OAK, PLANKS)
        off = V(rnd.random(), rnd.random()) if wood or not world else V(0, 0)
        out = []
        for k, f in enumerate(faces):
            if len(set(f)) < 3:
                continue
            q = self.bm.faces.new([vs[i] for i in f])
            q.material_index = ix
            q.normal_update()
            if centre is not None and q.normal.dot(q.calc_center_median() - Vector(centre)) < 0:
                q.normal_flip()
            if normal is not None and q.normal.dot(Vector(normal)) < 0:
                q.normal_flip()
            n = q.normal
            if uvs is None:
                g = Vector(grain).normalized() if grain is not None else UP
                b = g - n * g.dot(n)
                if b.length < 0.25:
                    b = V(0, 1, 0) if abs(n.z) > 0.7 else n.orthogonal()
                    b = b - n * b.dot(n)
                b.normalize()
                a = b.cross(n)
            table = dict(zip([vs[i] for i in f], uvs[k])) if uvs else None
            for l in q.loops:
                l[self.uv].uv = table[l.vert] if table else (l.vert.co.dot(a) / 2 + off.x, l.vert.co.dot(b) / 2 + off.y)
                c = 0.32 + 0.68 * self.shade(l.vert.co, n)
                l[self.col] = (t * c, t * c, t * c, 1)
            out.append(q)
        return out

    def box(self, a, b, m, ch=0.0, skip="", grain=None, tone=1.0):
        """Pudełko od a do b; ch = faza na krawędziach wzdłuż najdłuższej osi; skip = ściany pominięte, np. "z-x+"."""
        a, b = Vector(a), Vector(b)
        lo = V(*[min(a[i], b[i]) for i in range(3)])
        hi = V(*[max(a[i], b[i]) for i in range(3)])
        L = max(range(3), key=lambda i: hi[i] - lo[i])
        p0, p1 = lo.copy(), hi.copy()
        ax = V(0, 0, 0)
        ax[L] = 1
        c = (lo + hi) / 2
        o1, o2 = [i for i in range(3) if i != L]
        s = V(lo[o1], lo[o2]), V(hi[o1], hi[o2])
        names = "xyz"
        if ch <= 0:
            sec = [(s[0][0], s[0][1]), (s[1][0], s[0][1]), (s[1][0], s[1][1]), (s[0][0], s[1][1])]
            drop = {0: names[o2] + "-", 1: names[o1] + "+", 2: names[o2] + "+", 3: names[o1] + "-"}
        else:
            x0, y0, x1, y1 = s[0][0], s[0][1], s[1][0], s[1][1]
            sec = [(x0 + ch, y0), (x1 - ch, y0), (x1, y0 + ch), (x1, y1 - ch), (x1 - ch, y1), (x0 + ch, y1), (x0, y1 - ch), (x0, y0 + ch)]
            drop = {0: names[o2] + "-", 2: names[o1] + "+", 4: names[o2] + "+", 6: names[o1] + "-"}
        n = len(sec)
        vs = []
        for q in (p0[L], p1[L]):
            for u, w in sec:
                v = V(0, 0, 0)
                v[L], v[o1], v[o2] = q, u, w
                vs.append(v)
        faces = [[i, (i + 1) % n, n + (i + 1) % n, n + i] for i in range(n) if drop.get(i, "??") not in skip]
        if ch > 0:                                          # fazy przy pominiętych ścianach też znikają
            keep = []
            for i in range(n):
                f = [i, (i + 1) % n, n + (i + 1) % n, n + i]
                if i in drop and drop[i] in skip:
                    continue
                keep.append(f)
            faces = keep
        if names[L] + "-" not in skip:
            faces.append(list(range(n)))
        if names[L] + "+" not in skip:
            faces.append(list(range(n, 2 * n)))
        return self.add(vs, faces, m, grain if grain is not None else (ax if m in (BEAM, OAK, PLANKS) else None), tone, centre=c)

    def beam(self, p0, p1, w, h, m=BEAM, ch=0.025, ends=False, tone=1.0, up=UP):
        """Belka o fazowanych krawędziach: 16 trójkątów bez czół."""
        p0, p1 = Vector(p0), Vector(p1)
        x = (p1 - p0).normalized()
        y = Vector(up).cross(x)
        y = y.normalized() if y.length > 1e-4 else V(0, 1, 0)
        z = x.cross(y)
        a, b = w / 2, h / 2
        sec = [(-a + ch, -b), (a - ch, -b), (a, -b + ch), (a, b - ch), (a - ch, b), (-a + ch, b), (-a, b - ch), (-a, -b + ch)]
        vs = [q + y * u + z * v for q in (p0, p1) for u, v in sec]
        faces = [[i, (i + 1) % 8, 8 + (i + 1) % 8, 8 + i] for i in range(8)]
        if ends:
            faces += [list(range(8)), list(range(8, 16))]
        return self.add(vs, faces, m, x, tone, centre=(p0 + p1) / 2)

    def prism(self, poly, vec, m, back=False, front=True, grain=None, tone=1.0):
        """Wielokąt wyciągnięty o vec (przód = poly + vec)."""
        a = [Vector(p) for p in poly]
        vec = Vector(vec)
        n = len(a)
        area = sum((a[i].cross(a[(i + 1) % n]) for i in range(n)), Vector())
        if area.dot(vec) < 0:
            a.reverse()
        vs = a + [p + vec for p in a]
        faces = [[i, (i + 1) % n, n + (i + 1) % n, n + i] for i in range(n)]
        if front:
            faces.append(list(range(n, 2 * n)))
        if back:
            faces.append(list(range(n))[::-1])
        return self.add(vs, faces, m, grain, tone)

    def rib(self, pts, side, w, d, m=INNER, out=None, tone=1.0):
        """Żebro: łamana pts (lico w sklepieniu), szerokość w w kierunku side, wysunięcie d w kierunku out(i); przekrój trapezowy."""
        side = Vector(side).normalized()
        vs, n = [], len(pts)
        pts = [Vector(p) for p in pts]
        for i, p in enumerate(pts):
            t = (pts[min(i + 1, n - 1)] - pts[max(i - 1, 0)]).normalized()
            o = Vector(out) if out is not None else t.cross(side)
            o = (o - t * o.dot(t)).normalized()
            vs += [p + side * w / 2, p + side * w * 0.5 + o * d * 0.45, p + side * w * 0.22 + o * d, p - side * w * 0.22 + o * d, p - side * w * 0.5 + o * d * 0.45, p - side * w / 2]
        faces = [[i * 6 + j, i * 6 + j + 1, i * 6 + j + 7, i * 6 + j + 6] for i in range(n - 1) for j in range(5)]
        fs = self.add(vs, faces, m, None, tone)
        for q in fs:                                        # normalne na zewnątrz żebra
            c = q.calc_center_median()
            i = min(range(n - 1), key=lambda k: ((pts[k] + pts[k + 1]) / 2 - c).length)
            if q.normal.dot(c - (pts[i] + pts[i + 1]) / 2) < 0:
                q.normal_flip()
        return fs

    def quad(self, pts, m, normal, tone=1.0, uvs=None, world=True):
        return self.add(pts, [list(range(len(pts)))], m, None, tone, normal=normal, uvs=[uvs] if uvs else None, world=world)

    def hull(self, pts):
        self.cols.append([Vector(p) for p in pts])


# --- otwory pokoju ---------------------------------------------------------------------------------------------------
def openings(rid):
    """{strona: [(od, do, dół, góra)]} drzwi i okien na ścianach prostokątnego pokoju."""
    x0, y0, x1, y1 = ROOMS[rid]["prostokat"]
    z, h = ROOMS[rid]["z"], ROOMS[rid]["wysokosc"]
    out = {"N": [], "S": [], "E": [], "W": []}
    for lst, base in ((PLAN["drzwi"], "d"), (PLAN["okna"], "o")):
        for d in lst:
            if "x" not in d or "kierunek" in d or not (z - 0.1 <= d["z"] < z + h + 0.5):
                continue
            x, y = d["x"], d["y"]
            for side, gap, t, lo, hi in (("N", y - y1, x, x0, x1), ("S", y0 - y, x, x0, x1), ("E", x - x1, y, y0, y1), ("W", x0 - x, y, y0, y1)):
                if -0.05 < gap < 1.0 and lo - 0.2 < t < hi + 0.2:
                    out[side].append((t - d["szer"] / 2, t + d["szer"] / 2, d["z"], d["z"] + d["wys"]))
    return out


def wall_props(rid, names):
    """{strona: [(od, do)]} zajęte przez płaskie rekwizyty ścienne (gobeliny, chorągwie)."""
    x0, y0, x1, y1 = ROOMS[rid]["prostokat"]
    out = {"N": [], "S": [], "E": [], "W": []}
    for p in INTER["rekwizyty"]:
        base = p["model"].split("/")[-1][:-4]
        if p["pokoj"] == rid and base in names:
            w = names[base] * p["skala"] / 2
            x, y = p["poz"][:2]
            side = min(("N", y1 - y), ("S", y - y0), ("E", x1 - x), ("W", x - x0), key=lambda q: q[1])[0]
            t = x if side in "NS" else y
            out[side].append((t - w, t + w))
    return out


def spans(lo, hi, holes, pad=0.0, least=0.25):
    """Odcinki [lo, hi] bez dziur."""
    cur, out = lo, []
    for a, b in sorted((h[0] - pad, h[1] + pad) for h in holes):
        if a > cur + least:
            out.append((cur, min(a, hi)))
        cur = max(cur, b)
    if hi > cur + least:
        out.append((cur, hi))
    return out


def frame(rid, side):
    """Funkcja P(t, wysunięcie, z) -> punkt przy ścianie oraz zakres t."""
    x0, y0, x1, y1 = ROOMS[rid]["prostokat"]
    return {"N": (lambda t, d, z: V(t, y1 - d, z), x0, x1), "S": (lambda t, d, z: V(t, y0 + d, z), x0, x1),
            "E": (lambda t, d, z: V(x1 - d, t, z), y0, y1), "W": (lambda t, d, z: V(x0 + d, t, z), y0, y1)}[side]


BACK = {"N": "y+", "S": "y-", "E": "x+", "W": "x-"}


def skirting(T, rid, sides="NSEW", h=0.17, d=0.05, m=INNER):
    """Kamienny cokół z fazą, przerwany w drzwiach."""
    op = openings(rid)
    z = ROOMS[rid]["z"]
    for s in sides:
        P, lo, hi = frame(rid, s)
        for a, b in spans(lo, hi, [o for o in op[s] if o[2] < z + 0.3], 0.02):
            q = [P(a, 0, z), P(b, 0, z)]
            n = P(0, 1, 0) - P(0, 0, 0)
            vs = [q[0] + n * d, q[1] + n * d, q[1] + n * d + UP * (h - 0.04), q[0] + n * d + UP * (h - 0.04), q[1] + UP * h, q[0] + UP * h, q[0], q[1]]
            T.add(vs, [[0, 1, 2, 3], [3, 2, 4, 5], [0, 3, 5, 6], [1, 7, 4, 2]], m, None, 0.92, centre=(q[0] + q[1]) / 2 - n * 0.05)


def wainscot(T, rid, sides="NSEW", h=0.95, avoid=(), m=OAK):
    """Boazeria: tło, słupki, listwy i gzyms; omija drzwi, okna i gobeliny."""
    op = openings(rid)
    wp = wall_props(rid, {"tapestry_a": 2.0, "tapestry_b": 2.0, "tapestry_c": 2.0, "banner_long": 1.0, "fireplace_great": 3.4})
    z = ROOMS[rid]["z"]
    for s in sides:
        P, lo, hi = frame(rid, s)
        n = P(0, 1, 0) - P(0, 0, 0)
        for a, b in spans(lo, hi, [o for o in op[s] if o[2] < z + h] + wp[s] + [q for r, q in avoid if r == s], 0.03, 0.4):
            T.quad([P(a, 0.018, z), P(b, 0.018, z), P(b, 0.018, z + h), P(a, 0.018, z + h)], m, n, 0.8, world=False)
            k = max(1, round((b - a) / 0.62))
            for i in range(k + 1):
                t = lerp(a + 0.04, b - 0.04, i / k)
                T.box(P(t - 0.04, 0, z), P(t + 0.04, 0.034, z + h), m, skip=BACK[s] + "z-z+", tone=0.95)
            for z0, z1, d in ((0.0, 0.14, 0.042), (0.6, 0.68, 0.032)):
                T.box(P(a, 0, z + z0), P(b, d, z + z1), m, skip=BACK[s] + "z-", tone=0.9)
            T.box(P(a, 0, z + h), P(b, 0.065, z + h + 0.045), m, skip=BACK[s])


def beams(T, rid, axis, at, w=0.22, h=0.26, top=None, lo=None, hi=None, corbels=True, tone=1.0, stone=INNER):
    """Belki stropowe wzdłuż osi `axis` w położeniach `at`, na kamiennych wspornikach (bez wsporników nad oknami i drzwiami)."""
    x0, y0, x1, y1 = ROOMS[rid]["prostokat"]
    z = ROOMS[rid]["z"] + (top or ROOMS[rid]["wysokosc"])
    op = openings(rid)
    a0, a1 = (lo if lo is not None else (y0 if axis == "y" else x0)), (hi if hi is not None else (y1 if axis == "y" else x1))
    for t in at:
        P = (lambda q, zz, t=t: V(t, q, zz)) if axis == "y" else (lambda q, zz, t=t: V(q, t, zz))
        sag = rnd.uniform(0.0, 0.012)
        T.beam(P(a0, z - h / 2 - sag), P(a1, z - h / 2 - sag), w + rnd.uniform(-0.02, 0.02), h, tone=tone)
        if not corbels:
            continue
        for q, sg, s in ((a0, 1, "S" if axis == "y" else "W"), (a1, -1, "N" if axis == "y" else "E")):
            wall = {"S": y0, "N": y1, "W": x0, "E": x1}[s]
            if abs(q - wall) > 0.01 or any(o[0] - 0.16 < t < o[1] + 0.16 and o[3] > z - h - 0.34 for o in op[s]):
                continue
            corbel(T, P(q, 0), (0, sg, 0) if axis == "y" else (sg, 0, 0), z - h, w + 0.05, stone)


def corbel(T, p, n, top, w, m=INNER, d=0.24, h=0.32):
    """Wspornik: ćwierćwałek z płytą, przy ścianie w punkcie p, w głąb pokoju n."""
    n = Vector(n)
    s = n.cross(UP)
    prof = [(0, -h), (0.07, -h * 0.93), (d * 0.62, -h * 0.55), (d * 0.9, -0.09), (d, -0.07), (d, 0), (0, 0)]
    p = V(p.x, p.y, top)
    a = [p + n * u + UP * v - s * w / 2 for u, v in prof]
    b = [q + s * w for q in a]
    k = len(prof)
    c = p + n * d * 0.4 - UP * h * 0.35
    faces = [[i, i + 1, k + i + 1, k + i] for i in range(k - 2)] + [list(range(k)), list(range(k, 2 * k))]
    T.add(a + b, faces, m, None, 0.95, centre=c)


def barrel(T, rid, axis, spring, m=RUBBLE, crown=None, seg=8, rows=3, caps="", tone=0.9):
    """Sklepienie kolebkowe: łuk odcinkowy od `spring` do sufitu nad podłogą; caps = końce zamknięte ścianką."""
    x0, y0, x1, y1 = ROOMS[rid]["prostokat"]
    z = ROOMS[rid]["z"]
    crown = crown or ROOMS[rid]["wysokosc"] - 0.04
    a0, a1, b0, b1 = (x0, x1, y0, y1) if axis == "y" else (y0, y1, x0, x1)
    P = (lambda u, v, w: V(u, v, w)) if axis == "y" else (lambda u, v, w: V(v, u, w))
    prof = []
    for i in range(seg + 1):
        t = -math.cos(math.pi * i / seg)
        prof.append((lerp(a0, a1, (t + 1) / 2), z + spring + (crown - spring) * math.sqrt(max(0.0, 1 - t * t))))
    vs, faces, uvs = [], [], []
    run = [0.0]
    for i in range(seg):
        run.append(run[-1] + math.hypot(prof[i + 1][0] - prof[i][0], prof[i + 1][1] - prof[i][1]))
    for j in range(rows + 1):
        for i, (u, w) in enumerate(prof):
            vs.append(P(u, lerp(b0, b1, j / rows), w + (rnd.uniform(-0.02, 0.0) if 0 < i < seg else 0)))
    for j in range(rows):
        for i in range(seg):
            q = j * (seg + 1) + i
            faces.append([q, q + 1, q + seg + 2, q + seg + 1])
            v0, v1 = lerp(b0, b1, j / rows) / 2, lerp(b0, b1, (j + 1) / rows) / 2
            uvs.append([(v0, run[i] / 2), (v0, run[i + 1] / 2), (v1, run[i + 1] / 2), (v1, run[i] / 2)])
    c = P((a0 + a1) / 2, (b0 + b1) / 2, z)
    for q in T.add(vs, faces, m, None, tone, uvs=uvs):
        q.normal_update()
        if q.normal.z > 0 or q.normal.dot(c - q.calc_center_median()) < 0:
            q.normal_flip()
    top = z + ROOMS[rid]["wysokosc"] + 0.01
    for e in caps:
        b = b0 if e == "0" else b1
        sg = -1 if e == "0" else 1
        for i in range(seg):
            T.quad([P(prof[i][0], b, prof[i][1]), P(prof[i + 1][0], b, prof[i + 1][1]), P(prof[i + 1][0], b, top), P(prof[i][0], b, top)], m, P(0, sg, 0) - P(0, 0, 0), tone)
    return prof, P


def arc_rib(T, rid, axis, at, spring, w=0.3, d=0.2, m=INNER, crown=None, seg=10, flat=False):
    """Gurt pod sklepieniem: zewnętrzna krawędź przylega do ścian i sklepienia, wewnętrzna wyrasta pionowo ze wsporników.
    flat = strop płaski: pachwiny nad łukiem wypełnione murem."""
    x0, y0, x1, y1 = ROOMS[rid]["prostokat"]
    z = ROOMS[rid]["z"]
    crown = crown or ROOMS[rid]["wysokosc"] - 0.04
    a0, a1 = (x0, x1) if axis == "y" else (y0, y1)
    P = (lambda u, zz: V(u, at, zz)) if axis == "y" else (lambda u, zz: V(at, u, zz))
    half, mid, rise = (a1 - a0) / 2, (a0 + a1) / 2, crown - spring
    out, inn = [], []
    for i in range(seg + 1):
        a = math.pi * i / seg
        out.append(P(mid - half * math.cos(a), z + spring + rise * math.sin(a) + 0.02))
        inn.append(P(mid - (half - d) * math.cos(a), z + spring + (rise - d) * math.sin(a)))
    side = V(0, 1, 0) if axis == "y" else V(1, 0, 0)
    vs = []
    for p, q in zip(out, inn):
        k = p.lerp(q, 0.72)
        vs += [p + side * w / 2, k + side * w / 2, q + side * w * 0.32, q - side * w * 0.32, k - side * w / 2, p - side * w / 2]
    for i in range(seg):
        core = (out[i] + out[i + 1] + inn[i] + inn[i + 1]) / 4
        back = ((out[i] + out[i + 1]) - (inn[i] + inn[i + 1])) / 4
        T.add([vs[i * 6 + j] for j in range(12)], [[j, j + 1, j + 7, j + 6] for j in range(5)], m, None, 0.95, centre=core + back)
    if flat:
        top = z + ROOMS[rid]["wysokosc"] + 0.01
        for sg in (-1, 1):
            for i in range(seg):
                p, q = out[i] + side * sg * w / 2, out[i + 1] + side * sg * w / 2
                T.quad([p, q, V(q.x, q.y, top), V(p.x, p.y, top)], m, side * sg, 0.9)
    for u, sg in ((a0, 1), (a1, -1)):
        corbel(T, P(u, 0), P(sg, 0) - P(0, 0), z + spring + 0.03, w + 0.06, m, d + 0.05, 0.3)


def tiles(T, rect, z, m=TILE, border=0.0, bm=FLAG, tone=1.0):
    """Posadzka 2 cm nad stropem, z ciemniejszą bordiurą i skośną krawędzią."""
    x0, y0, x1, y1 = rect
    t = z + 0.02
    nx, ny = max(1, round((x1 - x0) / 2.5)), max(1, round((y1 - y0) / 2.5))
    b = border
    for i in range(nx):
        for j in range(ny):
            q = [(lerp(x0 + b, x1 - b, (i + a) / nx), lerp(y0 + b, y1 - b, (j + c) / ny)) for a, c in ((0, 0), (1, 0), (1, 1), (0, 1))]
            T.quad([V(x, y, t) for x, y in q], m, UP, tone)
    if b:
        for r in ((x0, y0, x1, y0 + b), (x0, y1 - b, x1, y1), (x0, y0 + b, x0 + b, y1 - b), (x1 - b, y0 + b, x1, y1 - b)):
            T.quad([V(r[0], r[1], t), V(r[2], r[1], t), V(r[2], r[3], t), V(r[0], r[3], t)], bm, UP, tone * 0.72)
    e = 0.02
    for p, q, n in ((V(x0, y0, t), V(x1, y0, t), V(0, -1, 0)), (V(x1, y0, t), V(x1, y1, t), V(1, 0, 0)), (V(x1, y1, t), V(x0, y1, t), V(0, 1, 0)), (V(x0, y1, t), V(x0, y0, t), V(-1, 0, 0))):
        T.quad([p, q, q + n * e - UP * 0.02, p + n * e - UP * 0.02], bm, n + UP, tone * 0.7)


def hay(T, c, rx, ry, h, rot=0.0, strands=26):
    """Barłóg: nieregularna poduszka siana i luźne źdźbła na brzegu."""
    nr, na = 3, 11
    ph = [rnd.uniform(0, 6.28) for _ in range(4)]
    ca, sa = math.cos(math.radians(rot)), math.sin(math.radians(rot))
    z = c[2]

    def P(r, a):
        k = 1 + 0.16 * math.sin(3 * a + ph[0]) + 0.10 * math.sin(5 * a + ph[1])
        x, y = r * k * rx * math.cos(a), r * k * ry * math.sin(a)
        hh = h * 1.5 * (1 - r ** 2.2) * (1 + 0.25 * math.sin(a * 2 + ph[2]) + 0.2 * math.sin(4 * r + ph[3]))
        return V(c[0] + x * ca - y * sa, c[1] + x * sa + y * ca, z + max(0.004, hh))
    vs = [P(0, 0)] + [P(i / nr, 2 * math.pi * j / na) for i in range(1, nr + 1) for j in range(na)]
    faces = [[0, 1 + j, 1 + (j + 1) % na] for j in range(na)]
    faces += [[1 + i * na + j, 1 + (i + 1) * na + j, 1 + (i + 1) * na + (j + 1) % na, 1 + i * na + (j + 1) % na] for i in range(nr - 1) for j in range(na)]
    T.add(vs, faces, HAY, V(ca, sa, 0), 0.9, normal=UP, vary=0.2)
    for _ in range(strands):
        a, r = rnd.uniform(0, 6.28), rnd.uniform(0.75, 1.18)
        p = P(min(r, 1.0), a) + V(math.cos(a), math.sin(a), 0) * (r - 1.0) * rx * (r > 1)
        d = rnd.uniform(0, 6.28)
        l = rnd.uniform(0.10, 0.28)
        u, w = V(math.cos(d) * l, math.sin(d) * l, 0), V(-math.sin(d), math.cos(d), 0) * 0.007
        T.quad([p - w + UP * 0.008, p + u - w * 0.4 + UP * rnd.uniform(0.004, 0.05), p + u + w * 0.4 + UP * rnd.uniform(0.004, 0.05), p + w + UP * 0.012], HAY, UP, rnd.uniform(0.8, 1.0), world=False)


def coins(T, c, n, spread, on=None):
    """Rozsypane monety: sześciokątne krążki."""
    for _ in range(n):
        a, r = rnd.uniform(0, 6.28), spread * abs(rnd.gauss(0, 0.5))
        p = V(c[0] + math.cos(a) * r, c[1] + math.sin(a) * r, c[2] + 0.005)
        t = V(rnd.uniform(-0.25, 0.25), rnd.uniform(-0.25, 0.25), 1).normalized() if rnd.random() < 0.3 else UP
        x = t.orthogonal().normalized()
        y = t.cross(x)
        R = rnd.uniform(0.012, 0.017)
        top = [p + (x * math.cos(k * math.pi / 3) + y * math.sin(k * math.pi / 3)) * R for k in range(6)]
        T.quad(top, GOLD, UP, rnd.uniform(0.8, 1.0), world=False)


def logs(T, c, n, l=0.55, rot=0.0, r=0.06):
    """Stos polan w trójkąt; rot = kierunek polan."""
    d = V(math.cos(math.radians(rot)), math.sin(math.radians(rot)), 0)
    s = V(-d.y, d.x, 0)
    row, k, y = n, 0, 0
    while row > 0:
        for i in range(row):
            q = Vector(c) + s * ((i - (row - 1) / 2) * 2.05 * r) + UP * (r + k * 1.75 * r) + d * rnd.uniform(-0.04, 0.04)
            R = r * rnd.uniform(0.85, 1.0)
            ph = rnd.uniform(0, 1)
            sec = [(math.cos(ph + a * math.pi / 3) * R, math.sin(ph + a * math.pi / 3) * R) for a in range(6)]
            vs = [q + d * e * l / 2 + s * u + UP * v for e in (-1, 1) for u, v in sec]
            T.add(vs, [[a, (a + 1) % 6, 6 + (a + 1) % 6, 6 + a] for a in range(6)] + [list(range(6)), list(range(6, 12))], BEAM, d, rnd.uniform(0.75, 1.0), centre=q)
        row -= 1
        k += 1


def paper(T, x, y, z, rot, w=0.21, h=0.3, curl=0.02):
    """Karta pergaminu z podwiniętym rogiem."""
    ca, sa = math.cos(math.radians(rot)), math.sin(math.radians(rot))
    vs, uvs = [], []
    n = 4
    for i in range(n + 1):
        v = i / n
        up = curl * (abs(2 * v - 1) ** 3) + 0.004
        for u in (-0.5, 0.5):
            a, b = u * w, (v - 0.5) * h
            vs.append(V(x + a * ca - b * sa, y + a * sa + b * ca, z + up * (1.3 if u > 0 else 0.7)))
    faces = [[2 * i, 2 * i + 1, 2 * i + 3, 2 * i + 2] for i in range(n)]
    T.add(vs, faces, PAPER, V(-sa, ca, 0), rnd.uniform(0.85, 1.0), normal=UP, world=False)


def scroll(T, x, y, z, rot, l=0.32, r=0.022):
    """Zwinięty zwój."""
    d = V(math.cos(math.radians(rot)), math.sin(math.radians(rot)), 0)
    s = V(-d.y, d.x, 0)
    q = V(x, y, z + r)
    vs = [q + d * e * l / 2 + (s * math.cos(a * math.pi / 3) + UP * math.sin(a * math.pi / 3)) * r for e in (-1, 1) for a in range(6)]
    T.add(vs, [[a, (a + 1) % 6, 6 + (a + 1) % 6, 6 + a] for a in range(6)] + [list(range(6)), list(range(6, 12))], PAPER, d, 0.95, centre=q)


def curtain(T, p0, p1, z0, z1, m=LINEN, folds=9, amp=0.05, tone=0.8):
    """Zasłona z płótna przerzucona przez belkę: fałdy, widoczna z obu stron."""
    p0, p1 = Vector(p0), Vector(p1)
    d = (p1 - p0).normalized()
    s = V(-d.y, d.x, 0)
    nu, nv = folds * 4, 4
    ph = [rnd.uniform(-0.35, 0.35) for _ in range(nu + 1)]
    wave = (0.0, 1.0, 0.15, -0.85)

    def at(i, v):
        k = amp * (1 - 0.25 * v) * wave[i % 4] * (1 + ph[i])
        return p0.lerp(p1, i / nu) + s * k + UP * lerp(z0 + 0.03 * ph[i], z1, v)
    # każda fałda osobno, bruzdy ciemniejsze od grzbietów
    for sg in (1, -1):
        for i in range(nu):
            deep = sg * (wave[i % 4] + wave[(i + 1) % 4])
            vs = [at(i + e, j / nv) + s * 0.003 * sg for j in range(nv + 1) for e in (0, 1)]
            T.add(vs, [[j * 2, j * 2 + 1, j * 2 + 3, j * 2 + 2] for j in range(nv)], m, UP, tone * (1.0 if deep > 0 else 0.55), normal=s * sg, vary=0.05, world=False)


def rope(T, x, y, z, R=0.22, turns=3, r=0.022):
    """Zwój liny leżący na podłodze."""
    seg = 12
    for k in range(turns):
        rr, zz = R - (k % 2) * r * 1.4, z + r + k * r * 1.7
        vs = []
        for i in range(seg):
            a = 2 * math.pi * i / seg
            c, d = V(x + math.cos(a) * rr, y + math.sin(a) * rr, zz), V(math.cos(a), math.sin(a), 0)
            vs += [c + d * r, c + UP * r, c - d * r]
        faces = [[i * 3 + j, i * 3 + j + 1, ((i + 1) % seg) * 3 + j + 1, ((i + 1) % seg) * 3 + j] for i in range(seg) for j in range(2)]
        T.add(vs, faces, LINEN, None, 0.7, normal=UP, world=False)


def scrape(T, x, y, z, dx, dy, n, l, m=PLASTER, gap=0.05, tone=1.0):
    """Rysy na podłodze: cienkie, jaśniejsze kreski w kierunku (dx, dy)."""
    d = V(dx, dy, 0).normalized()
    s = V(-d.y, d.x, 0)
    for i in range(n):
        o = V(x, y, z + 0.004) + s * ((i - (n - 1) / 2) * gap + rnd.uniform(-0.01, 0.01)) + d * rnd.uniform(-0.12, 0.12)
        a, w = l * rnd.uniform(0.55, 1.0) / 2, rnd.uniform(0.003, 0.008)
        T.quad([o - d * a, o - s * w, o + d * a, o + s * w], m, UP, tone * rnd.uniform(0.6, 0.85), world=False)


def footprints(T, pts, z, m=INNER, tone=0.7):
    """Ślady butów z kurzu albo mąki wzdłuż łamanej."""
    side = 1
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        l = math.hypot(x1 - x0, y1 - y0)
        d, k = V((x1 - x0) / l, (y1 - y0) / l, 0), max(1, round(l / 0.36))
        s = V(-d.y, d.x, 0)
        for i in range(k):
            p = V(x0, y0, z + 0.004) + d * (i + 0.5) * l / k + s * 0.09 * side
            k_ = tone * rnd.uniform(0.7, 1.0)
            for poly in (((0.14, 0.0), (0.125, 0.032), (0.06, 0.044), (-0.02, 0.03), (-0.035, 0.0), (-0.02, -0.03), (0.06, -0.04), (0.125, -0.028)),
                         ((-0.055, 0.026), (-0.12, 0.028), (-0.142, 0.0), (-0.12, -0.028), (-0.055, -0.026))):
                T.quad([p + d * a + s * b * side for a, b in poly], m, UP, k_, world=False)
            side = -side


def chain(T, x, y, z0, z1):
    """Prosty łańcuch: naprzemienne płaskie ogniwa."""
    n = max(1, round((z1 - z0) / 0.11))
    for i in range(n):
        a, b = lerp(z0, z1, i / n) - 0.012, lerp(z0, z1, (i + 1) / n) + 0.012
        u = V(1, 0, 0) if i % 2 else V(0, 1, 0)
        w = V(0, 1, 0) if i % 2 else V(1, 0, 0)
        for sg in (-1, 1):
            T.box(V(x, y, a) + u * sg * 0.014 - w * 0.006, V(x, y, b) + u * sg * 0.026 + w * 0.006, IRON)


def pilaster(T, P, t, z0, z1, w=0.36, d=0.12, back="", m=INNER, col=True):
    """Pilaster z bazą i głowicą."""
    T.box(P(t - w / 2, 0, z0 + 0.3), P(t + w / 2, d, z1 - 0.26), m, 0.03, skip=back + "z-z+")
    T.box(P(t - w / 2 - 0.05, 0, z0), P(t + w / 2 + 0.05, d + 0.05, z0 + 0.24), m, skip=back + "z-")
    T.prism([P(t - w / 2 - 0.05, 0, z0 + 0.24), P(t - w / 2 - 0.05, d + 0.05, z0 + 0.24), P(t - w / 2, d, z0 + 0.3), P(t - w / 2, 0, z0 + 0.3)], P(t + w / 2 + 0.05, 0, 0) - P(t - w / 2 - 0.05, 0, 0), m, back=True)
    T.box(P(t - w / 2 - 0.03, 0, z1 - 0.26), P(t + w / 2 + 0.03, d + 0.03, z1 - 0.14), m, skip=back)
    T.box(P(t - w / 2 - 0.08, 0, z1 - 0.14), P(t + w / 2 + 0.08, d + 0.09, z1), m, skip=back)
    if col:
        a, b = P(t - w / 2 - 0.05, 0, z0), P(t + w / 2 + 0.05, d + 0.05, min(z1, z0 + 2.4))
        T.hull([V(x, y, z) for x in (a.x, b.x) for y in (a.y, b.y) for z in (a.z, b.z)])


def blind_arch(T, P, t, w, z0, spring, rise, band=0.17, d=0.09, m=INNER, n=5):
    """Blenda ścienna: ostrołukowy pas z ciosów wokół pola."""
    def pts(hw, sp, ri):
        cx = (ri * ri - hw * hw) / (2 * hw)
        R = hw + cx
        a1 = math.acos(max(-1.0, min(1.0, -cx / R)))
        L = [(cx + R * math.cos(math.pi - (math.pi - a1) * i / n), sp + R * math.sin(math.pi - (math.pi - a1) * i / n)) for i in range(n + 1)]
        return [(-hw, z0)] + L + [(-u, v) for u, v in reversed(L[:-1])] + [(hw, z0)]
    a, b = pts(w / 2, spring, rise), pts(w / 2 + band, spring, rise + band * 1.15)
    vs = [P(t + u, d, v) for u, v in a] + [P(t + u, d, v) for u, v in b] + [P(t + u, 0, v) for u, v in a] + [P(t + u, 0, v) for u, v in b]
    k = len(a)
    nrm = P(0, 1, 0) - P(0, 0, 0)
    T.add(vs[:2 * k], [[i, i + 1, k + i + 1, k + i] for i in range(k - 1)], m, None, 0.95, normal=nrm)
    c = P(t, 0, (z0 + spring) / 2)
    for q in T.add(vs[:k] + vs[2 * k:3 * k], [[i, i + 1, k + i + 1, k + i] for i in range(k - 1)], m, None, 0.8):
        if q.normal.dot(c - q.calc_center_median()) < 0:
            q.normal_flip()
    T.add(vs[k:2 * k] + vs[3 * k:], [[i, i + 1, k + i + 1, k + i] for i in range(k - 1)], m, None, 0.9, centre=c)


def seat(T, rect, z, h):
    """Kamienne siedzisko pod oknem z dębową ławą."""
    x0, y0, x1, y1 = rect
    T.box((x0 + 0.04, y0, z), (x1 - 0.04, y1 - 0.04, z + h - 0.06), INNER)
    T.box((x0, y0, z + h - 0.06), (x1, y1, z + h), OAK, 0.012)
    T.box((x0 + 0.08, y0 + 0.03, z + h), (x1 - 0.08, y1 - 0.03, z + h + 0.05), RED, 0.02, tone=0.8)
    T.hull([V(x, y, q) for x in (x0, x1) for y in (y0, y1) for q in (z, z + h)])


def breast(T, P, t, w, z0, z1, d, back, taper=0.18):
    """Komin nad kominkiem: zwężający się trzon do sufitu, z gzymsem."""
    a, b = w / 2, w / 2 - taper
    vs = [P(t - a, 0, z0), P(t - a, d, z0), P(t + a, d, z0), P(t + a, 0, z0), P(t - b, 0, z1), P(t - b, d * 0.8, z1), P(t + b, d * 0.8, z1), P(t + b, 0, z1)]
    T.add(vs, [[0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6]], INNER, None, 0.92, centre=P(t, d * 0.3, (z0 + z1) / 2))
    T.box(P(t - a - 0.06, 0, z0 - 0.02), P(t + a + 0.06, d + 0.06, z0 + 0.12), INNER, skip=back)
    T.box(P(t - b - 0.06, 0, z1 - 0.16), P(t + b + 0.06, d * 0.8 + 0.06, z1), INNER, skip=back + "z+")


# --- drobne wyposażenie scalone z wykończeniem (bez kolizji, przy ścianach) --------------------------------------------
def side_frame(rid, side):
    """P(t, wysunięcie, z) także dla ośmioboku: side = kąt ściany, t = przesunięcie wzdłuż niej."""
    if isinstance(side, str):
        return frame(rid, side)[0]
    c, a = ROOMS[rid].get("srodek") or ROOMS[rid]["oktagon"], ROOMS[rid]["apotema"]
    x, y = math.cos(math.radians(side)), math.sin(math.radians(side))
    return lambda t, d, z: V(c[0] + x * (a - d) - y * t, c[1] + y * (a - d) + x * t, z)


def turned(T, p, prof, m, n=7, tone=1.0, grain=None):
    """Mała bryła toczona: profil [(promień, z)]."""
    vs = [V(p.x + math.cos(2 * math.pi * i / n) * r, p.y + math.sin(2 * math.pi * i / n) * r, p.z + z) for r, z in prof for i in range(n)]
    k = len(prof)
    faces = [[j * n + i, j * n + (i + 1) % n, (j + 1) * n + (i + 1) % n, (j + 1) * n + i] for j in range(k - 1) for i in range(n)]
    c = V(p.x, p.y, p.z + prof[-1][1] / 2)
    T.add(vs, faces, m, grain, tone, centre=c, world=False)
    T.quad(vs[(k - 1) * n:], m, UP, tone * 0.45, world=False)


def jar(T, p, s=1.0):
    r, h = rnd.uniform(0.045, 0.075) * s, rnd.uniform(0.12, 0.22) * s
    kind = rnd.choice((PLASTER, LEATHER, RUBBLE, PLASTER))
    turned(T, p, [(r * 0.7, 0), (r, h * 0.35), (r * 0.9, h * 0.7), (r * 0.5, h * 0.88), (r * 0.58, h)], kind, 7, rnd.uniform(0.5, 0.9))


def book_row(T, P, t0, t1, z, d=0.17):
    """Stojące księgi, ostatnia pochylona."""
    t = t0
    while t < t1 - 0.05:
        w, h = rnd.uniform(0.03, 0.06), rnd.uniform(0.19, 0.27)
        T.box(P(t, 0.03, z), P(t + w - 0.003, 0.03 + d * rnd.uniform(0.85, 1.0), z + h), rnd.choice((LEATHER, LEATHER, RED, BLUE)), skip="z-", tone=rnd.uniform(0.6, 1.0), grain=UP)
        t += w


def books(T, x, y, z, n, s=1.0):
    """Stos ksiąg na podłodze, każda obrócona inaczej."""
    for i in range(n):
        a = math.radians(rnd.uniform(-25, 25) + (90 if rnd.random() < 0.2 else 0))
        w, d, h = rnd.uniform(0.18, 0.24) * s, rnd.uniform(0.26, 0.34) * s, rnd.uniform(0.04, 0.075) * s
        u, v = V(math.cos(a), math.sin(a), 0), V(-math.sin(a), math.cos(a), 0)
        c = V(x + rnd.uniform(-0.02, 0.02), y + rnd.uniform(-0.02, 0.02), z)
        for m, k, z0, z1 in ((rnd.choice((LEATHER, LEATHER, RED, BLUE)), 1.0, 0, 0.18), (PAPER, 0.93, 0.18, 0.82), (LEATHER, 1.0, 0.82, 1.0)):
            q = [c + u * sx * w / 2 * k + v * sy * d / 2 * k + UP * zz * h for zz in (z0, z1) for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
            T.add(q, [[0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7], [4, 5, 6, 7]], m, None, 0.9, centre=c + UP * h / 2, world=False)
        z += h


def shelf(T, rid, side, t, up, L, kinds="jars", d=0.24):
    """Półka na wspornikach: jars = słoje i miski, books = księgi, mix = wszystko, scrolls = zwoje."""
    P = side_frame(rid, side)
    z = ROOMS[rid]["z"] + up
    T.beam(P(t - L / 2, d / 2, z - 0.016), P(t + L / 2, d / 2, z - 0.016), d, 0.032, OAK, 0.005, True)
    for q in (t - L * 0.36, t + L * 0.36):
        T.beam(P(q, 0.0, z - 0.22), P(q, d * 0.85, z - 0.04), 0.045, 0.05, OAK, 0.006)
        T.beam(P(q, 0.02, z - 0.3), P(q, 0.02, z - 0.03), 0.045, 0.04, OAK, 0.006, True, up=P(0, 1, 0) - P(0, 0, 0))
    q = t - L / 2 + 0.07
    while q < t + L / 2 - 0.1:
        k = kinds if kinds != "mix" else rnd.choice(("jars", "books", "jars", "scrolls"))
        if k == "books":
            e = min(q + rnd.uniform(0.2, 0.45), t + L / 2 - 0.05)
            book_row(T, P, q, e, z)
            q = e + rnd.uniform(0.03, 0.12)
        elif k == "scrolls":
            a = P(1, 0, 0) - P(0, 0, 0)
            r = math.degrees(math.atan2(a.y, a.x)) + 90 + rnd.uniform(-12, 12)
            c = P(q + 0.05, d * 0.5, z)
            scroll(T, c.x, c.y, z, r, 0.22, 0.024)
            q += rnd.uniform(0.06, 0.12)
        else:
            jar(T, P(q + 0.04, rnd.uniform(0.08, d - 0.08), z))
            q += rnd.uniform(0.14, 0.26)


def pegs(T, rid, side, t, L, hang=(), up=1.75):
    """Listwa z kołkami; hang: elementy "cloak:slot", "rope", "keys", "bag"."""
    P = side_frame(rid, side)
    z = ROOMS[rid]["z"] + up
    T.beam(P(t - L / 2, 0.016, z), P(t + L / 2, 0.016, z), 0.032, 0.11, OAK, 0.006, True)
    n = max(2, len(hang))
    for i in range(n):
        q = t - L / 2 + L * (i + 0.5) / n
        T.beam(P(q, 0.02, z), P(q, 0.12, z + 0.03), 0.024, 0.024, OAK, 0.005, True)
        if i >= len(hang):
            continue
        h = hang[i]
        if h.startswith("cloak"):
            m = dict(red=RED, blue=BLUE, linen=LINEN, leather=LEATHER)[h.split(":")[1]]
            w, l = rnd.uniform(0.2, 0.27), rnd.uniform(0.95, 1.2)
            rows = [(0.06, 0.02), (0.55, -0.10), (0.85, -0.35), (0.95, -0.7), (1.0, -1.0)]
            nu = 8
            ph = rnd.uniform(0, 6)
            vs = [P(q + (u / nu - 0.5) * 2 * w * k, 0.05 + 0.045 * k + 0.03 * k * math.sin(u * 2.1 + ph), z + 0.02 + (v * l if v < 0 else v) + 0.02 * k * math.sin(u * 1.3 + ph)) for k, v in rows for u in range(nu + 1)]
            T.add(vs, [[j * (nu + 1) + i_, j * (nu + 1) + i_ + 1, (j + 1) * (nu + 1) + i_ + 1, (j + 1) * (nu + 1) + i_] for j in range(4) for i_ in range(nu)], m, UP, 0.85, normal=P(0, 1, 0) - P(0, 0, 0), world=False)
        elif h == "rope":
            for k in range(2):
                pts = [P(q + math.sin(a * math.pi / 6) * (0.11 + 0.02 * k), 0.07 + 0.02 * k, z - 0.17 + math.cos(a * math.pi / 6) * 0.19) for a in range(13)]
                for a, b in zip(pts, pts[1:]):
                    T.beam(a, b, 0.024, 0.024, LINEN, 0.007, tone=0.45, up=P(0, 1, 0) - P(0, 0, 0))
        elif h == "keys":
            c = P(q, 0.10, z - 0.06)
            pts = [c + (P(1, 0, 0) - P(0, 0, 0)) * math.sin(a * math.pi / 4) * 0.055 + UP * math.cos(a * math.pi / 4) * 0.055 for a in range(9)]
            for a, b in zip(pts, pts[1:]):
                T.beam(a, b, 0.008, 0.008, IRON, 0.002)
            for k in (-0.03, 0.0, 0.035):
                e = P(q + k, 0.10, z - 0.115)
                T.beam(e, e - UP * 0.11 + (P(1, 0, 0) - P(0, 0, 0)) * k * 0.5, 0.009, 0.009, IRON, 0.002, True)
                T.box(P(q + k * 1.5, 0.097, z - 0.225), P(q + k * 1.5 + 0.025, 0.103, z - 0.19), IRON)
        elif h == "bag":
            c = P(q, 0.13, z - 0.36)
            turned(T, c, [(0.05, 0), (0.11, 0.06), (0.10, 0.16), (0.035, 0.25), (0.05, 0.3)], LEATHER, 8, 0.8)


def sack(T, x, y, z, s=1.0, m=LINEN, tone=0.65):
    """Stojący worek związany u góry, przechylony."""
    n, a0 = 9, rnd.uniform(0, 6)
    lean = V(rnd.uniform(-0.08, 0.08), rnd.uniform(-0.08, 0.08), 0) * s
    prof = [(0.17, 0.0), (0.23, 0.10), (0.225, 0.26), (0.16, 0.42), (0.05, 0.50), (0.09, 0.58)]
    vs = [V(x, y, z) + lean * (h * 2) + V(math.cos(a0 + 2 * math.pi * i / n) * r * s * (1 + 0.10 * math.sin(3 * i + a0)), math.sin(a0 + 2 * math.pi * i / n) * r * s * (1 + 0.10 * math.cos(2 * i + a0)), h * s) for r, h in prof for i in range(n)]
    T.add(vs, [[j * n + i, j * n + (i + 1) % n, (j + 1) * n + (i + 1) % n, (j + 1) * n + i] for j in range(5) for i in range(n)], m, UP, tone, centre=V(x, y, z) + UP * 0.25 * s, world=False)


def stool(T, x, y, z, rot=0.0, h=0.45):
    """Zydel na trzech nogach."""
    turned(T, V(x, y, z + h - 0.045), [(0.15, 0), (0.165, 0.012), (0.165, 0.035), (0.155, 0.045)], OAK, 10, 1.0, V(1, 0, 0))
    vs = [V(x + math.cos(i * 0.6283) * 0.15, y + math.sin(i * 0.6283) * 0.15, z + h + 0.003) for i in range(10)]
    T.quad(vs, OAK, UP, 0.95, world=False)
    for k in range(3):
        a = math.radians(rot + 120 * k)
        d = V(math.cos(a), math.sin(a), 0)
        T.beam(V(x, y, z + h - 0.04) + d * 0.09, V(x, y, z) + d * 0.19, 0.036, 0.036, OAK, 0.008, True, up=d)


def spears(T, rid, side, t, n=5):
    """Włócznie oparte o ścianę."""
    P = side_frame(rid, side)
    z = ROOMS[rid]["z"]
    for i in range(n):
        q = t + (i - (n - 1) / 2) * 0.13 + rnd.uniform(-0.03, 0.03)
        a, b = P(q + rnd.uniform(-0.05, 0.05), rnd.uniform(0.30, 0.42), z), P(q, 0.05, z + rnd.uniform(1.95, 2.15))
        T.beam(a, b, 0.03, 0.03, OAK, 0.008, tone=0.85)
        u = (b - a).normalized()
        s = P(1, 0, 0) - P(0, 0, 0)
        w = u.cross(s).normalized()
        c = b + u * 0.02
        T.add([c + s * 0.012, c + w * 0.012, c - s * 0.012, c - w * 0.012, c + u * 0.08 + s * 0.032, c + u * 0.08 + w * 0.009, c + u * 0.08 - s * 0.032, c + u * 0.08 - w * 0.009, c + u * 0.26],
              [[0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7], [4, 5, 8], [5, 6, 8], [6, 7, 8], [7, 4, 8]], STEEL, None, 0.9, centre=c + u * 0.1, world=False)


def wall_map(T, rid, side, t, up, w=1.4, h=0.95):
    """Mapa na ścianie między dwoma drążkami."""
    P = side_frame(rid, side)
    z = ROOMS[rid]["z"] + up
    n = 6
    vs = [P(t + (i / n - 0.5) * w, 0.02 + 0.012 * math.sin(i * 1.7), z + (j - 0.5) * h) for j in (0, 1) for i in range(n + 1)]
    e = P(1, 0, 0) - P(0, 0, 0)
    flip = e.cross(UP).dot(P(0, 1, 0) - P(0, 0, 0)) < 0
    U = [((1 - i / n) if flip else i / n, j) for j in (0, 1) for i in range(n + 1)]
    faces = [[i, i + 1, n + 2 + i, n + 1 + i] for i in range(n)]
    T.add(vs, faces, MAP, None, 0.9, normal=P(0, 1, 0) - P(0, 0, 0), uvs=[[U[k] for k in f] for f in faces], vary=0.0)
    for zz in (z - h / 2, z + h / 2):
        T.beam(P(t - w / 2 - 0.05, 0.03, zz), P(t + w / 2 + 0.05, 0.03, zz), 0.035, 0.035, OAK, 0.009, True)


def planks(T, rid, side, t, n=4, l=2.0):
    """Deski oparte o ścianę."""
    P = side_frame(rid, side)
    z = ROOMS[rid]["z"]
    for i in range(n):
        q = t + i * 0.11 + rnd.uniform(-0.03, 0.03)
        T.beam(P(q, 0.34 + i * 0.05, z), P(q + rnd.uniform(-0.15, 0.15), 0.04 + i * 0.035, z + l * rnd.uniform(0.7, 1.0)), 0.17, 0.03, PLANKS, 0.004, True, 0.85, up=P(0, 1, 0) - P(0, 0, 0))


def string_course(T, rid, sides, up, h=0.12, d=0.07, m=INNER):
    """Kamienny gzyms biegnący pod stropem lub nad cokołem; omija otwory."""
    op = openings(rid)
    z = ROOMS[rid]["z"] + up
    for s in sides:
        P, lo, hi = frame(rid, s)
        for a, b in spans(lo, hi, [o for o in op[s] if o[2] < z + h and o[3] > z], 0.03):
            q = [(0, -0.05), (d * 0.6, 0), (d, 0.02), (d, h * 0.75), (0, h)]
            vs = [P(e, u, z + v) for e in (a, b) for u, v in q]
            T.add(vs, [[i, i + 1, 6 + i, 5 + i] for i in range(4)] + [[0, 1, 2, 3, 4], [5, 6, 7, 8, 9]], m, None, 0.92, centre=P((a + b) / 2, -0.02, z + h / 2))


# --- strefy ----------------------------------------------------------------------------------------------------------
def palas(T):
    # wielka sala
    rid = "wielka_sala"
    T.room(rid)
    P, _, _ = frame(rid, "S")
    N, _, _ = frame(rid, "N")
    E, _, _ = frame(rid, "E")
    skirting(T, rid, "NE", 0.22, 0.06)
    skirting(T, rid, "S", 0.22, 0.06)
    tiles(T, (-5.65, -13.75, 4.78, -11.25), 0.0, border=0.28)
    # podest tronu: dwa stopnie po 0.2 m, ramy z ciosów
    for x1, y0, y1, z0, z1 in ((-5.9, -14.7, -10.3, 0.0, 0.2), (-6.3, -14.3, -10.7, 0.2, 0.4)):
        T.box((-9.5, y0, z0), (x1, y1, z1 - 0.05), INNER, skip="z-z+x-")
        T.box((-9.5, y0 - 0.03, z1 - 0.05), (x1 + 0.03, y1 + 0.03, z1), FLAG, skip="z-x-", tone=1.0)
    T.hull([V(x, y, z) for x, y, z in ((-9.5, -14.3, 0.4), (-6.3, -14.3, 0.4), (-6.3, -10.7, 0.4), (-9.5, -10.7, 0.4), (-9.5, -15.0, 0), (-5.55, -15.0, 0), (-5.55, -10.0, 0), (-9.5, -10.0, 0))])
    T.quad([V(-9.45, -13.35, 0.408), V(-6.27, -13.35, 0.408), V(-6.27, -11.65, 0.408), V(-9.45, -11.65, 0.408)], RED, UP, 0.75)
    for x, z in ((-6.268, 0.2), (-5.868, 0.0)):
        T.quad([V(x, -13.35, z), V(x, -11.65, z), V(x, -11.65, z + 0.208), V(x, -13.35, z + 0.208)], RED, V(1, 0, 0), 0.6)
    T.quad([V(-6.27, -13.35, 0.206), V(-5.868, -13.35, 0.206), V(-5.868, -11.65, 0.206), V(-6.27, -11.65, 0.206)], RED, UP, 0.7)
    # ściana południowa: pilastry do stropu, blendy pod oknami, komin
    for t in (-8.25, -3.82, 0.02, 4.42):
        pilaster(T, P, t, 0.0, 7.0, back="y-")
    for t in (-7.2, -4.72, 0.84, 3.4):
        blind_arch(T, P, t, 1.35, 0.22, 2.1, 0.95)
    breast(T, P, -1.9, 2.5, 3.6, 7.5, 0.72, "y-", 0.35)
    # ściana północna pod galerią
    for t in (-6.8, -2.76, -1.22, 1.22, 2.8):
        pilaster(T, N, t, 0.0, 3.62, 0.26, 0.09, "y+")
    for t in (-6.0, 2.0):
        blind_arch(T, N, t, 1.1, 0.22, 2.2, 1.0, 0.13, 0.06)
    # ściana wschodnia: pilastry przy wejściu
    for t in (-10.95, -14.05):
        pilaster(T, E, t, 0.0, 7.0, 0.3, 0.12, "x+")
    # strop: podciągi z mieczami na wspornikach, belka grzbietowa, legary
    for x in (-8.25, -5.9, 2.1, 4.42):
        T.beam((x, -18.3, 7.27), (x, -6.7, 7.27), 0.34, 0.46, ch=0.04)
        for y, sg in ((-18.3, 1), (-6.7, -1)):
            corbel(T, V(x, y, 0), (0, sg, 0), 6.15, 0.36, INNER, 0.3, 0.42)
            pts = [V(x, y + sg * 0.13, 6.15), V(x, y + sg * 0.22, 6.55), V(x, y + sg * 0.62, 6.88), V(x, y + sg * 1.25, 7.06)]
            for a, b in zip(pts, pts[1:]):
                T.beam(a, b, 0.2, 0.2, ch=0.02, up=V(0, sg, 1))
    T.beam((-2.0, -17.6, 7.27), (-2.0, -6.7, 7.27), 0.34, 0.46, ch=0.04)
    corbel(T, V(-2.0, -6.7, 0), (0, -1, 0), 7.04, 0.36, INNER, 0.3, 0.42)
    T.beam((-9.5, -13.0, 7.1), (4.8, -13.0, 7.1), 0.26, 0.24, ch=0.03)
    for y in (-16.9, -15.6, -14.3, -11.7, -10.4, -9.1, -7.9):
        T.beam((-9.5, y, 7.42), (4.8, y, 7.42), 0.16, 0.16, ch=0.0 + 0.012)
    chain(T, -4.1, -13.0, 6.3, 6.98)
    chain(T, 1.6, -13.0, 6.1, 6.98)
    logs(T, (-4.05, -17.2, 0), 2, 0.5, 80)
    # okruchy: noże i kości są w zastawie stołów; tu rozsypane źdźbła przy palenisku i ślady popiołu
    scrape(T, -1.9, -16.7, 0.0, 1, 0.1, 5, 0.5, tone=0.7)

    # kuchnia: belki, okap, rozsypana mąka i ślady do ściany z beczkami
    rid = "kuchnia"
    T.room(rid)
    skirting(T, rid, "SEW")
    beams(T, rid, "y", (-15.0, -13.9, -11.35))
    hayless = [(-10.95, -14.5), (-12.2, -15.25), (-13.6, -15.35), (-14.7, -15.45), (-15.75, -15.5)]
    for q in range(9):
        a = q * 0.7
        T.quad([V(-11.05 + math.cos(a + k) * 0.1 * rnd.uniform(0.6, 1.3) + math.cos(a) * 0.16, -14.45 + math.sin(a + k) * 0.08 * rnd.uniform(0.6, 1.3) + math.sin(a) * 0.12, 0.004 + q * 0.0004) for k in range(6)], PLASTER, UP, 1.0, world=False)
    footprints(T, hayless, 0.0, INNER, 0.5)

    # klatka schodowa: belka z łańcuchem żyrandola nad szybem
    T.room("klatka", 20)
    T.beam((-15.8, -9.55, 15.1), (-10.3, -9.55, 15.1), 0.26, 0.3, ch=0.03)
    chain(T, -13.05, -9.55, 12.4, 14.96)

    # galeria: cokół tylko przy ścianach, boazeria na zachodzie
    T.room("galeria")
    skirting(T, "galeria", "NW")

    # biblioteka
    rid = "biblioteka"
    T.room(rid)
    skirting(T, rid, "NSEW", 0.12, 0.03)
    beams(T, rid, "x", (-17.5, -16.35, -15.0, -13.75))
    seat(T, (-13.55, -18.3, -12.95, -17.9), 4.0, 0.45)
    scrape(T, -15.33, -15.1, 4.0, 0.12, 1, 7, 1.1)                   # rysy: regał przesuwa się po podłodze
    paper(T, -11.7, -16.4, 4.0, 30)
    paper(T, -11.95, -16.75, 4.0, 110)
    scroll(T, -13.75, -16.75, 4.0, 50)
    scroll(T, -13.6, -16.95, 4.0, 15)

    # korytarz komnat
    rid = "korytarz"
    T.room(rid)
    wainscot(T, rid, "NS")
    skirting(T, rid, "EW", 0.14, 0.04)
    beams(T, rid, "y", (-8.6, -6.1, -3.4, -0.6, 1.0, 4.1))
    seat(T, (-8.0, -7.08, -6.8, -6.7), 8.0, 0.45)

    # komnata rady
    rid = "rada"
    T.room(rid)
    wainscot(T, rid)
    beams(T, rid, "x", (-17.3, -15.85, -14.3, -12.75, -11.2), 0.24, 0.28)
    seat(T, (-8.65, -18.3, -7.35, -17.88), 8.0, 0.45)
    seat(T, (-5.85, -18.3, -4.55, -17.88), 8.0, 0.45)
    paper(T, -5.1, -13.1, 8.0, 40)

    # komnata pana: boazeria bez pola tajnej szafy, komin, siedzisko, polana
    rid = "komnata_pana"
    T.room(rid)
    wainscot(T, rid, avoid=[("W", (-18.3, -14.4)), ("E", (-18.0, -15.1))])
    beams(T, rid, "x", (-17.7, -15.2, -13.6, -12.1, -10.6), 0.24, 0.28)
    Q, _, _ = frame(rid, "E")
    breast(T, Q, -16.55, 1.9, 8 + 2.88, 11.5, 0.6, "x+", 0.12)
    seat(T, (2.35, -18.3, 3.65, -17.9), 8.0, 0.45)
    scrape(T, -0.62, -17.35, 8.0, 0.15, 1, 6, 0.9)                  # szafa odsuwa się na północ

    # kaplica: posadzka z płytek, żebra krzyżowe, sala pamięci rodu (id pokoju "kaplica")
    rid = "kaplica"
    T.room(rid)
    tiles(T, (-15.75, -18.25, -10.35, -13.05), 8.0, border=0.3)
    skirting(T, rid, "NSEW", 0.22, 0.06, ASHLAR)
    vault_cross(T, rid, 8.0 + 2.5, 11.46)

    # strych i zaginiona komnata: jętki i słupki pod dachem
    for rid, xs in (("strych", (-8.5, -6.0, -4.55)), ("ukryta_komnata", (-3.25, -0.9, 1.6, 4.1))):
        T.room(rid)
        for x in xs:
            # wszystko pod deskowaniem połaci: 19.6 - |y + 12.5|; światło lukarn (x -7.2, -1.8, 3.0) zostaje wolne
            T.beam((x, -17.1, 14.75), (x, -7.9, 14.75), 0.24, 0.28, ch=0.03)
            T.beam((x, -12.5, 14.89), (x, -12.5, 19.4), 0.2, 0.2, ch=0.02, up=V(1, 0, 0))
            for sg in (-1, 1):
                T.beam((x, -12.5 + sg * 5.78, 13.63), (x, -12.5, 19.41), 0.2, 0.23, ch=0.025)
                corbel(T, V(x, -12.5 + sg * 5.8, 0), V(0, -sg, 0), 13.55, 0.28, INNER, 0.26, 0.34)
                T.beam((x, -12.5 + sg * 0.05, 16.0), (x, -12.5 + sg * 1.95, 17.4), 0.14, 0.16, ch=0.015)
    T.room("strych")
    chain(T, -6.0, -13.4, 14.72, 14.76)
    hay(T, (-8.6, -16.4, 12.0), 0.5, 0.4, 0.12, 20, 20)
    T.room("ukryta_komnata")
    hay(T, (4.1, -11.55, 12.0), 0.4, 0.35, 0.05, 0, 14)
    tally(T, V(4.796, -10.0, 13.35), V(0, 1, 0), V(-1, 0, 0), 9)     # rachuba dni na ścianie nad posłaniami
    curtain(T, (1.6, -12.1, 0), (1.6, -9.6, 0), 12.012, 14.62)       # płachta zasłaniająca posłania od strony włazu
    paper(T, 3.4, -13.9, 12.0, 70)
    paper(T, 3.05, -14.1, 12.0, 160)
    # drobiazgi przy ścianach
    T.room("kuchnia")
    shelf(T, "kuchnia", "W", -17.2, 1.95, 1.9)
    T.room("rada")
    wall_map(T, "rada", "W", -12.4, 1.95, 1.8, 1.2)
    shelf(T, "rada", "W", -17.2, 1.75, 1.7, "scrolls")
    T.room("strych")
    planks(T, "strych", "E", -9.6, 6, 2.0)
    planks(T, "strych", "S", -5.2, 3, 1.7)
    sack(T, -9.1, -12.1, 12.0)
    sack(T, -8.75, -12.45, 12.0, 0.85)
    stool(T, -5.4, -11.0, 12.0, 20)
    books(T, -5.6, -15.6, 12.0, 4)
    T.room("ukryta_komnata")
    shelf(T, "ukryta_komnata", "E", -16.6, 1.55, 1.4, "mix")
    pegs(T, "ukryta_komnata", "N", 2.6, 1.3, ("cloak:blue", "bag", "cloak:linen"))
    pegs(T, "ukryta_komnata", "N", 4.1, 0.5, ("cloak:red",), 1.25)       # niska listwa: mały płaszcz
    sack(T, 0.2, -17.9, 12.0)
    sack(T, -0.3, -17.75, 12.0, 0.8)
    books(T, 3.2, -15.5, 12.0, 5)
    stool(T, 3.0, -11.0, 12.0, 0, 0.3)
    logs(T, (-0.9, -7.4, 12.0), 4, 0.5, 0)
    T.room("biblioteka")
    books(T, -13.95, -15.0, 4.0, 5)
    T.room("wielka_sala")
    stool(T, -0.3, -16.75, 0.0, 10)
    stool(T, -3.95, -16.55, 0.0, 50)


def tally(T, p, along, n, groups):
    """Wydrapane na ścianie kreski, piątkami."""
    s = Vector(n).cross(along)
    for g in range(groups):
        o = Vector(p) + Vector(along) * (g % 6) * 0.17 + UP * (-0.16 * (g // 6))
        for i in range(4):
            q = o + Vector(along) * (i * 0.026 + rnd.uniform(-0.004, 0.004))
            l = rnd.uniform(0.075, 0.10)
            T.quad([q, q + Vector(along) * 0.007, q + Vector(along) * 0.006 + UP * l, q + UP * l], PLASTER, n, 0.95, world=False)
        if g < groups - 1:
            q = o - Vector(along) * 0.015 + UP * 0.02
            T.quad([q, q + UP * 0.008, q + Vector(along) * 0.115 + UP * 0.068, q + Vector(along) * 0.115 + UP * 0.06], PLASTER, n, 0.95, world=False)


def vault_cross(T, rid, spring, crown, m=INNER, rect=None, w=0.2, d=0.2, seg=7):
    """Żebra krzyżowe od narożników, żebra przyścienne i zwornik."""
    x0, y0, x1, y1 = rect or ROOMS[rid]["prostokat"]
    c = V((x0 + x1) / 2, (y0 + y1) / 2, 0)
    for a in ((x0, y0), (x1, y0), (x1, y1), (x0, y1)):
        p, pts = V(*a, 0), []
        for i in range(seg + 1):
            t = i / seg
            q = p.lerp(c, t)
            pts.append(V(q.x, q.y, spring + (crown - spring) * math.sin(t * math.pi / 2) ** 0.75))
        side = (c - p).normalized().cross(UP)
        T.rib(pts, side, w, d, m, out=V(0, 0, -1) + (c - p).normalized() * 0.35)
        n = (c - p).normalized()
        corbel(T, p + n * 0.02, n, spring + 0.05, w + 0.1, m, 0.3, 0.4)
    k = [(0, -0.30), (0.12, -0.30), (0.2, -0.2), (0.2, 0.0)]
    for i in range(8):
        a0, a1 = i * math.pi / 4, (i + 1) * math.pi / 4
        for (r0, h0), (r1, h1) in zip(k, k[1:]):
            q = [V(c.x + math.cos(a) * r, c.y + math.sin(a) * r, crown + h) for a, r, h in ((a0, r0, h0), (a1, r0, h0), (a1, r1, h1), (a0, r1, h1))]
            if r0 == 0:
                q = q[1:]
            T.add(q, [list(range(len(q)))], m, None, 1.0, centre=V(c.x, c.y, crown))


def loch(T):
    rid = "straznica_lochu"
    T.room(rid)
    barrel(T, rid, "y", 2.42, RUBBLE, rows=5)
    for y in (-16.6, -14.05, -10.2, -8.45):
        arc_rib(T, rid, "y", y, 2.42)
    skirting(T, rid, "NSEW", 0.14, 0.05, RUBBLE)
    hay(T, (-7.5, -16.2, -4.0), 0.7, 0.5, 0.05, 30, 24)

    rid = "korytarz_cel"
    T.room(rid)
    for x in (-2.15, 1.45):                                 # gurty na osiach ścianek między celami
        arc_rib(T, rid, "x", x, 2.3, 0.34, 0.2, flat=True)
    scrape(T, 3.9, -11.7, -4.0, 1, 0.5, 5, 0.7, tone=0.7)
    for i in range(6):
        rid = "cela_%d" % (i + 1)
        T.room(rid)
        barrel(T, rid, "y", 2.45, RUBBLE, rows=2, caps="1" if i < 3 else "0", tone=0.8)
        x0, y0, x1, y1 = ROOMS[rid]["prostokat"]
        skirting(T, rid, "SEW" if i < 3 else "NEW", 0.12, 0.05, RUBBLE)
    T.room("cela_1")
    hay(T, (-4.0, -17.3, -4.0), 0.75, 0.6, 0.07, 10)
    T.room("cela_2")
    hay(T, (-0.8, -17.3, -4.0), 0.95, 0.7, 0.10, 35, 34)
    T.room("cela_3")
    hay(T, (2.4, -15.2, -4.0), 0.5, 0.4, 0.04, 0)
    T.room("cela_4")
    hay(T, (-3.3, -7.6, -4.0), 0.85, 0.7, 0.13, 20, 40)
    hay(T, (-4.8, -8.6, -4.0), 0.5, 0.4, 0.06, 70, 20)
    T.room("cela_5")
    hay(T, (0.6, -8.4, -4.0), 0.5, 0.45, 0.05, 0)
    tally(T, V(-1.995, -10.2, -2.35), V(0, 1, 0), V(1, 0, 0), 17)
    tally(T, V(-1.995, -8.6, -2.6), V(0, 1, 0), V(1, 0, 0), 5)
    # cela 6: siano odgarnięte od ściany, półkolisty ślad po kamiennej płycie, czysta spoina, zaciek
    T.room("cela_6")
    hay(T, (2.3, -8.3, -4.0), 0.6, 0.5, 0.09, 80, 30)
    for k in range(5):
        for j in range(5):
            a0, a1 = [math.radians(100 + (j + e) * 16) for e in (0.1, 0.8)]
            r = 1.0 + k * 0.055 + rnd.uniform(-0.01, 0.01)
            p = [V(4.78 + math.cos(a) * rr * 0.62, -9.45 + math.sin(a) * rr, -3.996) for a, rr in ((a0, r), (a1, r), (a1, r + 0.009), (a0, r + 0.009))]
            T.quad(p, PLASTER, UP, rnd.uniform(0.5, 0.8), world=False)
    for y in (-9.555, -8.245):
        T.quad([V(4.796, y - 0.006, -4.0), V(4.796, y + 0.006, -4.0), V(4.796, y + 0.006, -2.0), V(4.796, y - 0.006, -2.0)], PLASTER, V(-1, 0, 0), 0.75, world=False)
    footprints(T, [(3.2, -10.3), (3.7, -9.4), (4.7, -8.95)], -4.0, INNER, 0.42)

    rid = "klucznik"
    T.room(rid)
    barrel(T, rid, "x", 2.45, RUBBLE, rows=3, tone=0.95)
    arc_rib(T, rid, "x", -13.2, 2.45)
    skirting(T, rid, "NSEW", 0.14, 0.05, RUBBLE)
    footprints(T, [(-13.4, -16.4), (-14.4, -15.6), (-15.75, -15.45)], -4.0, INNER, 0.36)
    scrape(T, -15.5, -15.5, -4.0, 0.1, 1, 6, 0.9, tone=0.8)

    # cysterna: ostrołuki między filarami i żebra do ścian (sufit z = -0.5)
    T.room("cysterna")
    cx, cy = ROOMS["cysterna"]["oktagon"]
    ps = [V(cx + 2.95 * math.cos(math.radians(a)), cy + 2.95 * math.sin(math.radians(a)), 0) for a in (45, 135, 225, 315)]

    def span(a, b, spring, crown, w, d, n=8):
        pts = []
        for i in range(n + 1):
            t = i / n
            u = abs(2 * t - 1)
            q = a.lerp(b, t)
            pts.append(V(q.x, q.y, spring + (crown - spring) * math.sqrt(max(0.0, 1 - u ** 1.8))))
        T.rib(pts, (b - a).normalized().cross(UP), w, d, INNER, out=V(0, 0, -1))
    for i in range(4):
        a, b = ps[i], ps[(i + 1) % 4]
        d = (b - a).normalized()
        span(a + d * 0.3, b - d * 0.3, -1.55, -0.52, 0.34, 0.24)
        r = (a - V(cx, cy, 0)).normalized()
        span(a + r * 0.3, V(cx, cy, 0) + r * 4.4, -1.35, -0.52, 0.28, 0.2, 5)
        p = a
        for z0, z1, R in ((-1.75, -1.6, 0.46), (-1.6, -1.42, 0.54), (-4.0, -3.78, 0.52)):      # głowice i bazy filarów
            vs = [V(p.x + math.cos(q * math.pi / 4 + 0.39) * R, p.y + math.sin(q * math.pi / 4 + 0.39) * R, z) for z in (z0, z1) for q in range(8)]
            T.add(vs, [[q, (q + 1) % 8, 8 + (q + 1) % 8, 8 + q] for q in range(8)] + [list(range(8)), list(range(8, 16))], INNER, None, 0.9, centre=V(p.x, p.y, (z0 + z1) / 2))
    T.room("straznica_lochu")
    pegs(T, "straznica_lochu", "W", -9.3, 1.2, ("cloak:leather", "keys", "rope"), 1.8)
    shelf(T, "straznica_lochu", "E", -16.3, 1.6, 1.3)
    stool(T, -6.6, -10.4, -4.0, 30)
    T.room("klucznik")
    pegs(T, "klucznik", "E", -17.05, 1.1, ("keys", "keys", "cloak:blue"), 1.8)
    shelf(T, "klucznik", "S", -14.7, 1.55, 1.3, "mix")
    sack(T, -10.7, -17.75, -4.0, 0.9)


def piwnice(T):
    rid = "skarbiec"
    T.room(rid)
    sub = (-22.45, -16.5, -17.0, -11.05)
    vault_cross(T, rid, -4 + 2.55, -0.54, ASHLAR, rect=sub, w=0.26, d=0.22)
    skirting(T, rid, "SE", 0.16, 0.05, ASHLAR)
    # kamienna ława ze skarbami wzdłuż południowej ściany nie mieści się przy skrzyniach: zamiast niej półka z naczyniami
    T.box((-22.4, -16.5, -2.75), (-21.1, -16.24, -2.66), INNER, skip="y-")
    for x in (-22.2, -21.3):
        corbel(T, V(x, -16.5, 0), (0, 1, 0), -2.75, 0.12, INNER, 0.22, 0.24)
    for x, R, h in ((-22.15, 0.055, 0.15), (-21.9, 0.045, 0.2), (-21.6, 0.07, 0.11), (-21.3, 0.05, 0.17)):
        cup(T, V(x, -16.36, -2.66), R, h)
    coins(T, (-20.9, -13.0, -4.0), 90, 1.4)
    coins(T, (-20.0, -15.0, -4.0), 60, 0.9)
    coins(T, (-18.2, -13.6, -4.0), 34, 0.6)
    footprints(T, [(-17.1, -15.5), (-18.3, -15.0), (-19.0, -13.9)], -4.0, INNER, 0.32)

    rid = "relikwiarz"
    T.room(rid)
    skirting(T, rid, "SE", 0.14, 0.05, RUBBLE)
    beams(T, rid, "x", (-15.8, -14.4, -13.0, -11.6), lo=-22.45, tone=0.85)
    T.beam((-22.45, -16.5, 3.33), (-22.45, -11.0, 3.33), 0.2, 0.3, tone=0.85)
    hay(T, (-19.1, -14.4, 0.0), 0.4, 0.3, 0.03, 0, 16)
    footprints(T, [(-17.1, -15.5), (-18.4, -14.6), (-18.9, -13.0), (-18.0, -11.2)], 0.0, INNER, 0.42)
    plank = [(-19.2, -11.9, 20), (-19.0, -11.6, -35)]
    for x, y, a in plank:                                   # porzucone deski
        d = V(math.cos(math.radians(a)), math.sin(math.radians(a)), 0)
        T.beam(V(x, y, 0.02) - d * 0.55, V(x, y, 0.02) + d * 0.55, 0.16, 0.03, PLANKS, 0.004, True, 0.8)

    rid = "tajne_studium"
    T.room(rid)
    skirting(T, rid, "SE", 0.14, 0.05)
    beams(T, rid, "x", (-15.9, -14.6, -12.0), lo=-22.45)
    T.beam((-22.45, -16.5, 7.33), (-22.45, -11.0, 7.33), 0.2, 0.3)
    for x, y, a in ((-19.0, -14.4, 20), (-19.3, -14.65, 95), (-20.9, -14.2, 150), (-20.6, -12.2, 60), (-18.6, -12.6, 10)):
        paper(T, x, y, 4.0 + (0.022 if -21.4 < x < -18.8 else 0), a)
    for x, y, a in ((-21.2, -15.1, 30), (-21.0, -15.2, 48), (-18.4, -14.1, 110)):
        scroll(T, x, y, 4.0, a)
    scrape(T, -17.5, -15.1, 4.0, -0.12, 1, 6, 1.0)
    T.room("skarbiec")
    shelf(T, "skarbiec", "E", -12.6, 1.75, 1.5, "scrolls")
    T.room("relikwiarz")
    shelf(T, "relikwiarz", "E", -13.0, 1.95, 1.5)
    planks(T, "relikwiarz", "S", -20.0, 3, 1.9)
    sack(T, -17.35, -14.1, 0.0, 0.8)
    sack(T, -19.9, -14.2, 0.0)
    stool(T, -19.3, -12.7, 0.0, 15)
    T.room("tajne_studium")
    shelf(T, "tajne_studium", "S", -21.85, 1.55, 1.2)
    books(T, -17.3, -12.2, 4.0, 6)
    books(T, -17.35, -14.45, 4.0, 3)
    books(T, -20.9, -12.4, 4.022, 4)
    books(T, -19.5, -15.45, 4.0, 5)


def cup(T, p, R, h):
    """Złoty kielich na półce."""
    prof = [(0.7, 0.0), (0.25, 0.22), (0.22, 0.45), (0.9, 0.62), (1.0, 1.0), (0.85, 1.0), (0.3, 0.62)]
    n = 7
    vs = [V(p.x + math.cos(2 * math.pi * i / n) * R * r, p.y + math.sin(2 * math.pi * i / n) * R * r, p.z + z * h) for r, z in prof for i in range(n)]
    faces = [[k * n + i, k * n + (i + 1) % n, (k + 1) * n + (i + 1) % n, (k + 1) * n + i] for k in range(len(prof) - 1) for i in range(n)]
    for k, q in enumerate(T.add(vs, faces, GOLD, None, 1.0, world=False)):
        c = q.calc_center_median()
        r = V(c.x - p.x, c.y - p.y, 0)
        inner = k // n >= 5
        if (q.normal.dot(r) < 0) != inner:
            q.normal_flip()


def donzon(T):
    for i, z in enumerate(range(0, 28, 4)):
        rid = "donzon_%d" % z
        T.room(rid)
        skirting(T, rid, "S", 0.14, 0.05)
        skirting(T, rid, "E", 0.14, 0.05)
        ys = [(-7.4, -6.15, -4.95, -3.7), (-7.3, -6.1, -4.3, -3.3), (-7.2, -6.2, -4.7, -3.4), (-7.5, -6.3, -3.75, -3.0)][i % 4]
        beams(T, rid, "x", ys, 0.24, 0.27, lo=-24.0, tone=(1.0, 0.92)[i % 2])
        T.beam((-24.1, -8.1, z + 3.3), (-24.1, -2.47, z + 3.3), 0.24, 0.32)      # wymiany przy otworze schodów
        T.beam((-24.1, -2.35, z + 3.3), (-18.4, -2.35, z + 3.3), 0.24, 0.32)
    T.room("donzon_8")
    wainscot(T, "donzon_8", "S", avoid=[("S", (-25.6, -24.0))])
    paper(T, -20.1, -4.9, 8.022, 30)
    paper(T, -20.35, -5.35, 8.022, 100)
    T.room("donzon_12")
    seat(T, (-21.2, -8.1, -20.0, -7.7), 12.0, 0.45)
    for x, y, a in ((-23.4, -6.7, 15), (-23.2, -6.95, 40), (-23.55, -6.5, 75)):
        scroll(T, x, y, 12.0, a, 0.5, 0.028)
    T.room("donzon_16")
    for k in range(9):
        paper(T, rnd.uniform(-20.3, -19.8), rnd.uniform(-7.3, -5.4), 16.0 + k * 0.001, rnd.uniform(0, 180))
    for x, y, a in ((-20.0, -3.2, 10), (-20.05, -3.35, 25), (-19.8, -3.1, 60), (-23.7, -4.6, 85)):
        scroll(T, x, y, 16.0, a, 0.42)
    T.room("donzon_20")                                     # osmalony krąg pod kotłem: kamienna płyta i polana
    vs = [V(-21.1 + math.cos(a * math.pi / 5) * 0.8, -4.6 + math.sin(a * math.pi / 5) * 0.8, 20.02) for a in range(10)]
    T.quad(vs, RUBBLE, UP, 0.5)
    logs(T, (-20.05, -5.35, 20.0), 2, 0.4, 65, 0.045)
    T.room("donzon_0")
    scrape(T, -21.9, -5.9, 0.0, 1, 0.3, 6, 0.6, tone=0.7)
    T.room("donzon_24")
    hay(T, (-22.4, -6.7, 24.0), 0.45, 0.35, 0.03, 0, 14)
    rope(T, -23.3, -6.4, 24.0)
    for z in (0, 4, 12, 24):
        T.room("donzon_%d" % z)
        string_course(T, "donzon_%d" % z, "SE", 2.72)
    T.room("donzon_0")
    spears(T, "donzon_0", "S", -23.7, 6)
    shelf(T, "donzon_0", "E", -4.85, 1.75, 1.1, "jars")
    stool(T, -20.6, -4.2, 0.0, 0)
    stool(T, -22.6, -4.45, 0.0, 40)
    T.room("donzon_4")
    pegs(T, "donzon_4", "S", -23.55, 0.8, ("cloak:red", "bag"), 1.8)
    shelf(T, "donzon_4", "S", -19.4, 1.5, 0.95)
    pegs(T, "donzon_4", "E", -6.0, 0.9, ("cloak:leather", "rope"), 1.85)
    T.room("donzon_8")
    wall_map(T, "donzon_8", "E", -3.0, 1.85, 1.2, 0.85)
    books(T, -22.45, -4.3, 8.0, 4)
    books(T, -19.1, -5.9, 8.0, 3)
    T.room("donzon_12")
    wall_map(T, "donzon_12", "E", -3.0, 1.85, 1.2, 0.85)
    books(T, -23.7, -5.9, 12.0, 3)
    T.room("donzon_16")
    books(T, -20.35, -3.3, 16.0, 6)
    books(T, -20.1, -6.2, 16.0, 4)
    books(T, -23.6, -7.2, 16.0, 7)
    books(T, -18.8, -7.0, 16.0, 2)
    T.room("donzon_20")
    shelf(T, "donzon_20", "S", -19.4, 1.5, 1.4)
    for x, y in ((-23.8, -6.6), (-23.6, -6.8), (-23.85, -6.95), (-20.3, -5.9), (-19.4, -3.4)):
        jar(T, V(x, y, 20.0), 1.5)
    stool(T, -22.0, -5.6, 20.0, 25)
    T.room("donzon_24")
    spears(T, "donzon_24", "S", -19.2, 4)
    pegs(T, "donzon_24", "S", -23.7, 0.8, ("cloak:leather", "bag"), 1.8)
    stool(T, -21.5, -6.2, 24.0, 12)


def tower_beams(T, rid, key, level):
    """Dwa podciągi przez izbę wieży, ustawione poza otworem schodów i poza wolną głową nad biegiem."""
    c, a = ROOMS[rid]["srodek"], ROOMS[rid]["apotema"]
    t = TOWERS[key]
    prev, arc = tower_stair(t, level)
    end = prev + arc
    mid = end - t["turn"] * (STAIR_HOLE + 30) / 2 if level < t["top"] else 0.0
    phi = math.radians(mid + 90)
    d, s = V(math.cos(phi), math.sin(phi), 0), V(-math.sin(phi), math.cos(phi), 0)
    z = level + ROOMS[rid]["wysokosc"]
    C = V(c[0], c[1], 0)
    for o in (-1.05, 1.0):
        def reach(sg):                                      # odległość do ściany ośmioboku
            q = C + s * o
            best = 99
            for i in range(8):
                n = V(math.cos(i * math.pi / 4), math.sin(i * math.pi / 4), 0)
                k = n.dot(d * sg)
                if k > 1e-6:
                    best = min(best, (a - (q - C).dot(n)) / k)
            return best
        p1, p0 = C + s * o + d * reach(1), C + s * o - d * reach(-1)
        T.beam(p0 + UP * (z - 0.14), p1 + UP * (z - 0.14), 0.24, 0.28)
        wins = [w["kierunek"] for w in PLAN["okna"] if w.get("wieza") == key and w.get("pietro") == level] + \
               [w["kierunek"] for w in PLAN["drzwi"] if w["id"] == "wieza_%s_%d" % (key, level)]
        for p, sg in ((p0, 1), (p1, -1)):
            ang = math.degrees(math.atan2(p.y - C.y, p.x - C.x))
            if all(abs((ang - w + 180) % 360 - 180) > 12 for w in wins):
                corbel(T, p + d * sg * 0.02, d * sg, z - 0.28, 0.28)


def wieze(T):
    for key, t in TOWERS.items():
        for level in range(t["base"], t["top"], 4):
            rid = "wieza_%s_%d" % (key, level)
            T.room(rid)
            tower_beams(T, rid, key, level)
    T.room("wieza_SE_0")
    hay(T, (25.0, -12.2, 0.0), 0.35, 0.3, 0.02, 0, 14)
    T.room("wieza_SE_12")
    paper(T, 24.0, -13.0, 12.0, 30)
    T.room("wieza_SE_16")
    rope(T, 24.6, -15.4, 16.0, 0.26, 4)
    T.room("wieza_NE_-4")
    footprints(T, [(20.4, 7.8), (21.6, 8.0), (22.9, 8.4)], -4.0, INNER, 0.45)
    hay(T, (24.0, 10.9, -4.0), 0.5, 0.35, 0.05, 0, 16)
    T.room("wieza_NE_4")
    for k in range(3):
        hay(T, (22.3 + k * 0.5, 9.0 - k * 0.3, 4.0), 0.22, 0.18, 0.015, k * 40, 6)
    T.room("wieza_NE_16")
    scroll(T, 23.2, 9.0, 16.0, 20, 0.45)
    paper(T, 23.4, 6.3, 16.0, 70)
    T.room("wieza_NW_4")
    hay(T, (-23.6, 8.9, 4.0), 0.4, 0.3, 0.02, 45, 24)
    for rid, z, pts in (("wieza_NW_12", 12, ((-21.0, 9.7, 30), (-20.7, 10.1, 80), (-22.7, 11.3, 140))), ("wieza_NW_16", 16, ((-24.1, 9.0, 10), (-23.8, 8.7, 70), (-21.6, 12.1, 120), (-22.9, 11.6, 35))),
                        ("wieza_NW_20", 20, ((-22.0, 8.6, 50),)), ("wieza_NW_szczyt", 24, ((-23.9, 9.1, 20), (-23.6, 11.4, 70)))):
        T.room(rid)
        for k, (x, y, a) in enumerate(pts):
            (scroll if k % 2 else paper)(T, x, y, float(z), a)
    def at(rid):
        T.room(rid)
        c = ROOMS[rid]["srodek"]
        z = float(ROOMS[rid]["z"])
        return lambda r, a: (c[0] + r * math.cos(math.radians(a)), c[1] + r * math.sin(math.radians(a)), z)
    q = at("wieza_SE_0")
    for r, a, s in ((3.35, 55, 1.0), (2.9, 62, 0.9), (3.3, 108, 0.95)):
        sack(T, *q(r, a), s)
    planks(T, "wieza_SE_0", 180, 0.6, 4, 2.1)
    q = at("wieza_SE_4")
    spears(T, "wieza_SE_4", 180, 0.95, 4)
    stool(T, *q(1.6, 40), 0)
    pegs(T, "wieza_SE_4", 225, 1.1, 0.5, ("cloak:leather",), 1.8)
    q = at("wieza_SE_8")
    pegs(T, "wieza_SE_8", 45, -0.95, 0.6, ("cloak:blue", "bag"), 1.85)
    spears(T, "wieza_SE_8", 0, -1.15, 4)
    stool(T, *q(1.5, 80), 10)
    q = at("wieza_SE_12")
    pegs(T, "wieza_SE_12", 180, -1.15, 0.6, ("cloak:red", "cloak:leather"), 1.8)
    stool(T, *q(1.5, 220), 40)
    q = at("wieza_SE_16")
    spears(T, "wieza_SE_16", 315, 0.6, 5)
    stool(T, *q(1.7, 60), 0)
    q = at("wieza_NE_-4")
    sack(T, *q(3.3, 60), 0.9)
    planks(T, "wieza_NE_-4", 135, 0.0, 5, 2.0)
    q = at("wieza_NE_0")
    spears(T, "wieza_NE_0", 0, 0.35, 4)
    sack(T, *q(2.1, 95), 1.0)
    q = at("wieza_NE_4")
    shelf(T, "wieza_NE_4", 135, 0.0, 1.55, 2.2)
    for r, a, s in ((3.2, 152, 1.0), (2.1, 285, 1.0), (1.8, 300, 0.85), (3.35, 201, 0.9)):
        sack(T, *q(r, a), s)
    q = at("wieza_NE_8")
    pegs(T, "wieza_NE_8", 315, 1.2, 0.6, ("cloak:red", "rope"), 1.85)
    stool(T, *q(1.9, 105), 0)
    stool(T, *q(0.75, 125), 30)
    q = at("wieza_NE_12")
    pegs(T, "wieza_NE_12", 225, -0.75, 0.7, ("cloak:blue", "bag"), 1.8)
    books(T, *q(1.9, 85), 3)
    q = at("wieza_NE_16")
    wall_map(T, "wieza_NE_16", 90, -1.0, 1.8, 0.9, 0.7)
    books(T, *q(2.0, 175), 3)
    q = at("wieza_NE_20")
    shelf(T, "wieza_NE_20", 225, -0.75, 1.6, 1.0)
    pegs(T, "wieza_NE_20", 225, 0.85, 0.8, ("cloak:leather", "rope"), 1.8)
    stool(T, *q(1.3, 300), 0)
    q = at("wieza_NW_0")
    planks(T, "wieza_NW_0", 90, -1.0, 5, 2.2)
    pegs(T, "wieza_NW_0", 45, 0.0, 1.2, ("rope", "cloak:linen", "bag"), 1.85)
    q = at("wieza_NW_4")
    for r, a, s in ((3.35, 252, 0.8), (3.3, 288, 0.9)):
        sack(T, *q(r, a), s)
    for r, a in ((2.1, 20), (2.2, 12), (2.0, 338)):
        jar(T, V(*q(r, a)), 1.6)
    stool(T, *q(1.9, 222), 0)
    q = at("wieza_NW_8")
    pegs(T, "wieza_NW_8", 135, 0.75, 0.5, ("cloak:blue",), 1.85)
    stool(T, *q(1.3, 240), 20)
    q = at("wieza_NW_12")
    shelf(T, "wieza_NW_12", 270, 0.0, 1.65, 1.9, "mix")
    books(T, *q(1.9, 95), 5)
    books(T, *q(2.1, 110), 3)
    q = at("wieza_NW_16")
    books(T, *q(3.3, 160), 5)
    books(T, *q(2.1, 45), 3)
    q = at("wieza_NW_20")
    books(T, *q(3.4, 338), 6)
    books(T, *q(1.9, 80), 2)
    q = at("wieza_NW_szczyt")
    books(T, *q(3.3, 160), 3)
    stool(T, *q(1.5, 100), 0)


def brama(T):
    for rid, xs in (("wartownia", (28.4, 29.95, 31.55, 33.1)), ("odzwierny", (28.5, 30.1, 31.55, 33.0))):
        T.room(rid)
        skirting(T, rid, "SEW" if rid == "wartownia" else "NEW", 0.14, 0.05)
        beams(T, rid, "y", xs, 0.2, 0.24)
    T.room("mechanizm")
    skirting(T, "mechanizm", "E", 0.14, 0.05)
    beams(T, "mechanizm", "x", (-8.4, -6.2, -2.6, -0.5), 0.28, 0.3, lo=29.3)
    T.beam((29.25, -9.3, 11.33), (29.25, 0.5, 11.33), 0.26, 0.32)
    rope(T, 32.7, -3.3, 8.0, 0.28, 5)
    chain(T, 31.9, -4.0, 8.9, 11.4)
    chain(T, 31.9, -4.8, 8.9, 11.4)
    T.room("wartownia")
    pegs(T, "wartownia", "W", -8.55, 1.0, ("cloak:red", "keys", "cloak:leather"), 1.8)
    spears(T, "wartownia", "E", -8.75, 5)
    T.room("odzwierny")
    pegs(T, "odzwierny", "E", -0.75, 1.0, ("cloak:leather", "keys", "keys"), 1.8)
    shelf(T, "odzwierny", "N", 32.7, 1.6, 1.4, "mix")
    stool(T, 32.4, -1.15, 0.0, 0)
    T.room("mechanizm")
    spears(T, "mechanizm", "E", -2.0, 5)
    shelf(T, "mechanizm", "S", 32.6, 1.6, 1.2)
    sack(T, 30.0, -8.9, 8.0)
    stool(T, 30.5, -2.6, 8.0, 0)


def koszary(T):
    rid = "koszary"
    T.room(rid)
    skirting(T, rid, "NSEW", 0.14, 0.05, RUBBLE)
    beams(T, rid, "y", (-12.0, -10.0, -6.6, -4.95), 0.22, 0.24, top=3.0 + 0.24, corbels=False)
    Q, _, _ = frame(rid, "E")
    breast(T, Q, 13.65, 1.9, 2.88, 3.6, 0.6, "x+", 0.1)
    logs(T, (-5.0, 15.45, 0.0), 3, 0.6, 0, 0.055)
    hay(T, (-10.2, 15.0, 0.0), 0.35, 0.25, 0.02, 0, 14)
    # kuźnia: węgiel i żużel przy palenisku; stajnia: ściółka w boksach
    T.room("kuznia", 6)
    for _ in range(46):
        x, y = -1.0 + rnd.gauss(0, 0.55), 17.95 + rnd.gauss(0, 0.16)
        r = rnd.uniform(0.02, 0.05)
        vs = [V(x + rnd.uniform(-r, r), y + r, 0), V(x - r, y - r * 0.6, 0), V(x + r, y - r * 0.6, 0), V(x, y, r * 1.3)]
        T.add(vs, [[0, 1, 3], [1, 2, 3], [2, 0, 3]], RUBBLE, None, 0.32, centre=V(x, y, 0), world=False)
    T.box_ = None
    (ax, ay), (bx, by) = ROOMS["stajnia"]["pas"]
    L = math.hypot(bx - ax, by - ay)
    u, n = V((bx - ax) / L, (by - ay) / L, 0), V(-(by - ay) / L, (bx - ax) / L, 0)
    for k, (s, d, rx, ry, h) in enumerate(((1.8, 1.5, 1.2, 0.9, 0.07), (5.2, 1.6, 1.1, 1.0, 0.09), (7.6, 1.3, 0.8, 0.6, 0.05), (3.6, 2.9, 0.6, 0.5, 0.03))):
        p = V(ax, ay, 0) + u * s + n * d
        hay(T, (p.x, p.y, 0.0), rx, ry, h, 19.3, 30)
    T.room("koszary")
    pegs(T, "koszary", "W", 14.55, 1.7, ("cloak:red", "bag", "cloak:leather", "cloak:red"), 1.75)
    shelf(T, "koszary", "S", -9.45, 1.5, 1.0)
    spears(T, "koszary", "S", -6.4, 5)
    stool(T, -5.6, 12.4, 0.0, 0)
    stool(T, -10.0, 13.1, 0.0, 30)


ZONES = dict(palas=palas, loch=loch, piwnice=piwnice, donzon=donzon, wieze=wieze, brama=brama, koszary=koszary)

# Kolory zastępcze (sRGB), gdy nie ma biblioteki materiałów.
SLOTS = {INNER: (0.42, 0.40, 0.36), ASHLAR: (0.36, 0.35, 0.33), PLASTER: (0.62, 0.57, 0.48), FLAG: (0.34, 0.33, 0.31), PLANKS: (0.33, 0.25, 0.18), BEAM: (0.27, 0.20, 0.14),
         RUBBLE: (0.30, 0.29, 0.26), TILE: (0.45, 0.26, 0.18), IRON: (0.18, 0.17, 0.17), OAK: (0.36, 0.25, 0.16), GOLD: (0.62, 0.46, 0.20), PAPER: (0.70, 0.60, 0.42),
         LINEN: (0.62, 0.57, 0.47), BLUE: (0.10, 0.15, 0.27), LEATHER: (0.30, 0.19, 0.12), MAP: (0.66, 0.56, 0.38), STEEL: (0.45, 0.45, 0.47), HAY: (0.42, 0.34, 0.21), RED: (0.36, 0.07, 0.07)}


def material(name):
    m = bpy.data.materials.get(name)
    if m:
        return m
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes.get("Principled BSDF")
    b.inputs["Base Color"].default_value = (*[c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in SLOTS[name]], 1)
    b.inputs["Roughness"].default_value = 0.4 if name == GOLD else 0.85
    b.inputs["Metallic"].default_value = 0.7 if name in (GOLD, IRON) else 0.0
    m.use_backface_culling = True
    return m


def export(name, T):
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o, do_unlink=True)
    bm = T.bm
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
    # wierzchołki leżące w tym samym miejscu na wspólnej krawędzi elementu są już współdzielone; ostre krawędzie wg kąta
    for f in bm.faces:
        f.smooth = True
    lim = math.radians(SMOOTH)
    for e in bm.edges:
        e.smooth = len(e.link_faces) == 2 and e.calc_face_angle(0) <= lim
    bmesh.ops.triangulate(bm, faces=bm.faces)
    tris = len(bm.faces)
    me = bpy.data.meshes.new("trim_" + name)
    bm.to_mesh(me)
    bm.free()
    for m in T.mats:
        me.materials.append(material(m))
    me.color_attributes.active_color = me.color_attributes["Col"]
    o = bpy.data.objects.new("trim_" + name, me)
    bpy.context.scene.collection.objects.link(o)
    mod = o.modifiers.new("WeightedNormal", "WEIGHTED_NORMAL")
    mod.keep_sharp = True
    mod.weight = 90
    for i, pts in enumerate(T.cols):
        b = bmesh.new()
        for p in pts:
            b.verts.new(p)
        r = bmesh.ops.convex_hull(b, input=b.verts)
        bmesh.ops.delete(b, geom=[v for v in b.verts if not v.link_faces], context="VERTS")
        cm = bpy.data.meshes.new("col%d" % i)
        b.to_mesh(cm)
        b.free()
        bpy.context.scene.collection.objects.link(bpy.data.objects.new("col%d-convcolonly" % i, cm))
    os.makedirs(OUT, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, "interior_trim_%s.glb" % name), export_format="GLB", export_yup=True, export_apply=True, export_normals=True,
                              export_vertex_color="ACTIVE", export_lights=False, export_cameras=False)
    print("[trim] %-8s %6d trójkątów, %2d materiałów, %d kolizji" % (name, tris, len(T.mats), len(T.cols)))
    return tris


def main():
    total = 0
    for name in ONLY or list(ZONES):
        rnd.seed(zlib.crc32(name.encode()))
        T = Trim()
        ZONES[name](T)
        total += export(name, T)
    print("[trim] razem %d trójkątów" % total)


main()
