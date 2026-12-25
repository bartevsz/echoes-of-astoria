"""Bryła zamku rozbudowanego z fort.blend użytkownika (plan: castle_plan.py, narzędzia: castle_kit.py).

Uruchomienie (powtarzalne, żaden .blend nie jest otwierany):
  nice -n 15 blender -b --factory-startup -P assets/blender/generate_castle.py -- [katalog] [--bez-okluzji]
Wynik: assets/models/castle/castle_<strefa>.glb, castle_doors.glb (skrzydła, brona) i data/world/castle_build.json (zawiasy, schody).

Budynki to pełne bryły, z których wycinane są pokoje, drzwi, okna i otwory schodów, dlatego ściany, stropy i przejścia zawsze się zgadzają.
Układ: x wschód, y północ, z góra; Godot = (x, z, -y).
"""
import json
import math
import os
import random
import sys
import time

import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
import castle_plan as P  # noqa: E402
from castle_kit import *  # noqa: E402,F403

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = os.path.abspath(next((a for a in argv if not a.startswith("--")), os.path.join(HERE, "..", "models", "castle")))
NO_AO = "--bez-okluzji" in argv
rnd = random.Random(1212)
BASE = -6.0
X, Y, Z = Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, 1))
T0 = time.time()


def log(*a):
    print("[%5.1f s]" % (time.time() - T0), *a, flush=True)


# --- puste przestrzenie (noże) ---------------------------------------------------------------------------------------
class Void:
    """Pustka: pionowy graniastosłup (poly, z0, z1) albo profil (u, z) wyciągnięty wzdłuż d. slots = (ściana, podłoga, strop)."""

    def __init__(self, poly=None, z0=0.0, z1=0.0, prof=None, o=None, u=None, d=None, slots=None, name=""):
        self.name, self.slots, self.poly, self.z0, self.z1 = name, slots, poly, z0, z1
        self.prof, self.o, self.u, self.d = prof, Vector(o) if o else None, Vector(u) if u else None, Vector(d) if d else None
        self.part = Part()
        if prof:
            self.part.extrude(prof, o, u, d, ASHLAR)
            self.dl = self.d.length
            self.dn = self.d.normalized()
        else:
            self.part.prism(poly, z0, z1, ASHLAR)
        self.lo = [min(v[i] for v in self.part.v) for i in range(3)]
        self.hi = [max(v[i] for v in self.part.v) for i in range(3)]

    def has(self, p, e=0.0):
        p = Vector(p)
        if any(p[i] < self.lo[i] - e or p[i] > self.hi[i] + e for i in range(3)):
            return False
        if self.prof:
            q = p - self.o
            t = q.dot(self.dn)
            return -e <= t <= self.dl + e and in_poly((q.dot(self.u), q.z), self.prof)
        return in_poly((p[0], p[1]), self.poly)


class Building:
    def __init__(self, name, foot, z0, z1, prof=None, axis_x=None):
        self.name, self.foot, self.z0, self.z1 = name, ccw(foot), z0, z1
        self.voids = []
        self.solid = Part()
        self.top = None                                           # funkcja wysokości dachu (x, y) dla brył dwuspadowych
        if prof:
            self.solid.extrude(prof, (axis_x[0], 0, 0), Y, X * (axis_x[1] - axis_x[0]), ASHLAR)
        else:
            self.solid.prism(self.foot, z0, z1, ASHLAR)

    def inside(self, p):
        if p[2] < self.z0 or p[2] > self.z1 or not in_poly((p[0], p[1]), self.foot):
            return False
        return self.top is None or p[2] < self.top(p[0], p[1])


roof_z = lambda y: P.PALAS["ridge"] - abs(y + 12.5)
B = {}
pa, do, an, ga, ba = P.PALAS, P.DONJON, P.ANNEX, P.GATE, P.BARRACKS
B["palas"] = Building("palas", rect(pa["x0"], pa["y0"], pa["x1"], pa["y1"]), BASE, pa["ridge"],
                      [(pa["y0"], BASE), (pa["y1"], BASE), (pa["y1"], pa["eaves"]), (-12.5, pa["ridge"]), (pa["y0"], pa["eaves"])], (pa["x0"], pa["x1"]))
B["palas"].top = lambda x, y: roof_z(y)
B["donzon"] = Building("donzon", rect(do["x0"], do["y0"], do["x1"], do["y1"]), BASE, do["top"])
CAP = dict(x0=-27.0, x1=-21.9, y0=-7.7, y1=0.5, z1=31.6)
B["czapka"] = Building("czapka", rect(CAP["x0"], CAP["y0"], CAP["x1"], CAP["y1"]), do["top"], CAP["z1"])
B["aneks"] = Building("aneks", rect(an["x0"], an["y0"], an["x1"], an["y1"]), BASE, an["top"])
B["brama"] = Building("brama", rect(ga["x0"], ga["y0"], ga["x1"], ga["y1"]), BASE, ga["roof"])
bz = lambda y: ba["ridge"] - abs(y - (ba["y0"] + ba["y1"]) / 2) * (ba["ridge"] - ba["eaves"]) / ((ba["y1"] - ba["y0"]) / 2)
B["koszary"] = Building("koszary", rect(ba["x0"], ba["y0"], ba["x1"], ba["y1"]), -0.6, ba["ridge"],
                        [(ba["y0"], -.6), (ba["y1"], -.6), (ba["y1"], ba["eaves"]), ((ba["y0"] + ba["y1"]) / 2, ba["ridge"]), (ba["y0"], ba["eaves"])], (ba["x0"], ba["x1"]))
B["koszary"].top = lambda x, y: bz(y)
for k, t in P.TOWERS.items():
    B["wieza_" + k] = Building("wieza_" + k, octagon(t["c"], t["a"]), BASE, t["top"])

STONE, WARM, SMOKY, RAW = (INNER, FLAG, PLANKS), (PLASTER, PLANKS, PLANKS), (INNER, PLANKS, PLANKS), (RUBBLE, FLAG, RUBBLE)
ROOM_SLOTS = {"wielka_sala": STONE, "kuchnia": STONE, "klatka": STONE, "kaplica": (INNER, TILE, PLANKS), "strych": SMOKY, "ukryta_komnata": SMOKY, "skarbiec": RAW,
              "relikwiarz": RAW, "tajne_studium": WARM, "donzon_0": STONE, "donzon_4": STONE, "donzon_8": SMOKY, "donzon_24": SMOKY, "klucznik": RAW, "straznica_lochu": RAW,
              "korytarz_cel": RAW, "cysterna": (RUBBLE, RUBBLE, RUBBLE), "wartownia": STONE, "odzwierny": STONE, "mechanizm": STONE}
OPEN_AIR = {"galeria", "donzon_szczyt", "taras_bramy", "kuznia", "stajnia", "dziedziniec", "ogrod", "zaulek", "taras_kaplicy", "taras_ganku"}
ROOMS = {}
for rid, _n, _u, z, h, shape, _m in P.ROOMS:
    if rid in OPEN_AIR or rid.endswith("_szczyt"):
        continue
    if isinstance(shape, dict) and "wieza" in shape:
        t = P.TOWERS[shape["wieza"]]
        v = Void(octagon(t["c"], t["a"] - t["t"]), z, z + h, slots=ROOM_SLOTS.get(rid, STONE if z <= 0 else SMOKY), name=rid)
        B["wieza_" + shape["wieza"]].voids.append(v)
    elif isinstance(shape, dict):
        v = Void(octagon(shape["oktagon"], shape["apotema"]), z, z + h, slots=ROOM_SLOTS[rid], name=rid)
    else:
        x0, y0, x1, y1 = shape
        own = next(b for b in B.values() if in_poly(((x0 + x1) / 2, (y0 + y1) / 2), b.foot) and b.name != "czapka")
        sl = ROOM_SLOTS.get(rid, RAW if rid.startswith("cela") else WARM)
        if rid == "klatka":                                       # wspólny szyb od lochu po dach
            v = Void(prof=[(y0, -4), (y1, -4), (y1, roof_z(y1) - .8), (y0, roof_z(y0) - .8)], o=(x0, 0, 0), u=Y, d=X * (x1 - x0), slots=sl, name=rid)
        elif rid in ("strych", "ukryta_komnata"):
            v = Void(prof=[(y0, 12), (y1, 12), (y1, roof_z(y1) - .8), (-12.5, pa["ridge"] - .8), (y0, roof_z(y0) - .8)], o=(x0, 0, 0), u=Y, d=X * (x1 - x0), slots=sl, name=rid)
        elif own.name == "aneks":
            v = Void(rect(x0, y0, x1 + .05, y1 + .05), z, z + h, slots=sl, name=rid)
        else:
            v = Void(rect(x0, y0, x1, y1), z, z + h, slots=sl, name=rid)
        own.voids.append(v)
    ROOMS[rid] = v


def cut(b, v):
    B[b].voids.append(v)
    return v


ss = P.SECRET_STAIR
ROOMS["tajne_schody"] = cut("palas", Void(rect(ss["x0"], -18.3, ss["x1"], ss["y1"]), 8, 11.7, slots=(RUBBLE, FLAG, RUBBLE), name="tajne_schody"))
cut("palas", Void(rect(ss["x0"], -14.4, ss["x1"], ss["y1"]), 11.6, 12.1))
DORMERS, DORMER_Y = (-7.2, -1.8, 3.0), -7.6
DORMER_VOIDS = [cut("palas", Void(rect(x - .55, -11.6, x + .55, DORMER_Y - .12), roof_z(DORMER_Y) + .1, roof_z(DORMER_Y) + 1.45, slots=(PLASTER, PLANKS, PLANKS), name="lukarna")) for x in DORMERS]
for i, r in enumerate([(-5.6, -2.3), (-2.0, 1.3), (1.6, 4.8)]):    # otwarte fronty cel (kraty)
    cut("palas", Void(rect(r[0], -14.0, r[1], -13.6), -4, -.5, slots=RAW))
    cut("palas", Void(rect(r[0], -11.4, r[1], -11.0), -4, -.5, slots=RAW))
cut("czapka", Void(rect(-26.6, -7.3, -22.3, .1), do["top"] - .1, 31.2, slots=STONE, name="czapka"))
PASS = cut("brama", Void(prof=arch(4.0, 5.0, 2.1, 7), o=(ga["x0"] - .1, -4.4, 0), u=Y, d=X * 7.8, slots=(INNER, FLAG, INNER), name="przejazd"))
cut("brama", Void(rect(33.78, -6.66, 34.06, -2.14), 2.4, 10.4, slots=(INNER, FLAG, INNER)))


# --- otwory schodów --------------------------------------------------------------------------------------------------
def l_hole(s):
    run = s["start_x"] - (s["x0"] + s["w"])
    return s["start_x"] - run * 1.4 / 2.2


for bname, s in (("donzon", P.DONJON_STAIR), ("aneks", P.ANNEX_STAIR)):
    for lv in s["levels"]:
        xh, w = l_hole(s), s["w"]
        for b in ((bname, "czapka") if lv == 24 else (bname,)):
            cut(b, Void([(s["x0"], s["end_y"]), (s["x0"] + w, s["end_y"]), (s["x0"] + w, s["y1"] - w), (xh, s["y1"] - w), (xh, s["y1"]), (s["x0"], s["y1"])], lv + 3.45, lv + 4.05))
gs = P.GATE_STAIR
cut("brama", Void(rect(gs["x0"], -6.4, gs["x1"], gs["y1"]), 11.4, 12.1))
for k, t in P.TOWERS.items():
    for lv in range(t["base"], t["top"], 4):
        s, arc = P.tower_stair(t, lv)
        d0, n = math.copysign(P.STAIR_ARC - P.STAIR_HOLE, arc), 8
        angs = [s + d0 + (arc - d0) * i / n for i in range(n + 1)]
        ring = [(t["c"][0] + r * math.cos(math.radians(a)), t["c"][1] + r * math.sin(math.radians(a)))
                for a, r in [(a, P.STAIR_R) for a in angs] + [(a, oct_r(t["a"] - t["t"], a) - .01) for a in reversed(angs)]]
        cut("wieza_" + k, Void(ccw(ring), lv + 3.65, lv + 4.05))

# --- drzwi i okna: kierunek i grubość ściany z planu -----------------------------------------------------------------
voids_all = lambda: [v for b in B.values() for v in b.voids] + GROUND_VOIDS
GROUND_VOIDS = [ROOMS["cysterna"]]
_rooms = list(ROOMS.values()) + [PASS]


def is_wall(p):
    return any(b.inside(p) for b in B.values()) and not any(v.has(p) for v in _rooms)


def span(x, y, z):
    """Oś przejścia (0 = x, 1 = y) i zakres muru wzdłuż niej."""
    best = None
    for ax in (0, 1):
        ends = []
        for sg in (-1, 1):
            k = 0.0
            while k < 3.6:
                q = [x, y, z]
                q[ax] += sg * k
                if not is_wall(q):
                    break
                k += 0.02
            ends.append(k)
        if max(ends) < 3.5 and min(ends) > 0 and (best is None or sum(ends) < best[1] + best[2]):
            best = (ax, ends[0], ends[1])
    if best is None:
        raise RuntimeError("otwór poza murem: %s" % ((x, y, z),))
    return best


OPEN = []                                                        # opis otworów do opasek, szyb i skrzydeł
rise_of = lambda w, h, leaf: 0 if leaf in ("regal", "sciana") else (w * .62 if w >= 1.4 else w * .24)


def add_open(kind, oid, c, z, w, h, d_axis, a, b, rise, leaf="", secret=False):
    """c = środek 2D, d_axis = kierunek przejścia, a/b = odległości lic od środka."""
    d = Vector((*d_axis, 0)).normalized()
    u = Vector((-d.y, d.x, 0))
    prof = arch(w, h, rise, 5 if w > 1 else 3)
    o = Vector((c[0], c[1], z))
    v = Void(prof=prof, o=o - d * (a + .06), u=u, d=d * (a + b + .12), slots=None, name=oid)
    lo, hi = o - d * a, o + d * b
    for bl in B.values():
        if any(bl.inside(o + d * (-a + (a + b) * k / 8) + Z * (h * .4)) for k in range(9)) or any(bl.inside(q + Z * h * .4) for q in (lo + d * .1, hi - d * .1)):
            bl.voids.append(v)
    OPEN.append(dict(kind=kind, id=oid, o=o, d=d, u=u, a=a, b=b, w=w, h=h, prof=prof, leaf=leaf, secret=secret, rise=rise))


for oid, x, y, z, w, h, leaf, sec in P.DOORS:
    if oid.startswith("cela_"):
        OPEN.append(dict(kind="cela", id=oid, o=Vector((x, y, z)), d=Y, u=-X, a=.05, b=.05, w=w, h=h, prof=arch(w, h, 0), leaf=leaf, secret=False, rise=0))
        continue
    if oid in ("brama_wjazd", "brama_dziedziniec"):
        OPEN.append(dict(kind="brama", id=oid, o=Vector((x, y, z)), d=X, u=Y, a=.4, b=.6, w=w, h=h, prof=arch(4.0, 5.0, 2.1, 7), leaf=leaf or "dwuskrzydlowe", secret=False, rise=2.1))
        continue
    ax, a, b = span(x, y, z + 1.0)
    add_open("drzwi", oid, (x, y), z, w, h, ((1, 0), (0, 1))[ax], a, b, rise_of(w, h, leaf), leaf, bool(sec))
for k, z, ang, w, h, leaf, sec in P.TOWER_DOORS:
    t = P.TOWERS[k]
    r = t["a"] - t["t"] / 2
    dr = (math.cos(math.radians(ang)), math.sin(math.radians(ang)))
    add_open("drzwi", "wieza_%s_%d" % (k, z), (t["c"][0] + r * dr[0], t["c"][1] + r * dr[1]), z, w, h, dr, t["t"] / 2, t["t"] / 2, rise_of(w, h, leaf), leaf, bool(sec))
for i, (x, y, z, w, h, kind) in enumerate(P.WINDOWS):
    ax, a, b = span(x, y, z + .5)
    add_open("okno", "okno_%d" % i, (x, y), z, w, h, ((1, 0), (0, 1))[ax], a, b, w * .8 if kind in ("luk", "witraz") else w * .3, kind)
for k, z, ang in P.TOWER_WINDOWS:
    t = P.TOWERS[k]
    r = t["a"] - t["t"] / 2
    dr = (math.cos(math.radians(ang)), math.sin(math.radians(ang)))
    big = z >= 12
    add_open("okno", "okno_%s_%d_%d" % (k, z, ang), (t["c"][0] + r * dr[0], t["c"][1] + r * dr[1]), z + (1.0 if big else 1.1), .8 if big else .35, 1.7 if big else 1.4, dr,
             t["t"] / 2, t["t"] / 2, .64 if big else .12, "luk" if big else "szczelina")
cut("czapka", Void(prof=arch(1.0, 2.2, .3), o=(-22.35, -6.75, do["top"]), u=Y, d=X * .5, name="czapka_wyjscie"))

# --- podziemia pod dziedzińcem ---------------------------------------------------------------------------------------
cx, cy = P.CISTERN["c"]
tun = lambda x0, y0, x1, y1: Void(rect(x0, y0, x1, y1), -4, -1.7, slots=(RUBBLE, FLAG, RUBBLE), name="tunel")
GROUND_VOIDS += [tun(5.9, -9.65, cx + .8, -8.15), tun(cx - .8, -8.3, cx + .8, cy - 4.3), tun(cx + 4.3, cy - .8, 17.2, cy + .8), tun(15.6, cy + .6, 17.2, 8.6), tun(17.0, 7.0, 19.4, 8.6)]
WELL = Void(ngon((cx, cy), P.CISTERN["well_r"], 12), -.8, .1, slots=(RUBBLE, RUBBLE, RUBBLE), name="szyb")
GROUND_VOIDS.append(WELL)
WALLPATH = list(reversed(P.OUTER))                               # przeciwnie do zegara: zewnątrz po prawej
INNERPATH = offset_path(WALLPATH, P.WALL_T)
OUTPOLY, INPOLY = ccw(WALLPATH), ccw(INNERPATH)
YARD = ccw(offset_path(WALLPATH, P.WALL_T - .4))
in_gate = lambda x, y, e=0.0: ga["x0"] - e < x < ga["x1"] + e and ga["y0"] - e < y < ga["y1"] + e
VOIDS = [v for b in B.values() for v in b.voids] + GROUND_VOIDS
VOIDS.append(Void(ngon((cx, cy), 2.45, 16), -4.65, -3.95, name="misa"))   # tylko dla cull(): misa cysterny i lustro wody są widoczne


def cull(p):
    """Czy punkt tuż nad ścianą leży w pełnym murze albo w gruncie (ściana niewidoczna)."""
    if any(v.has(p) for v in VOIDS):
        return False
    if any(b.inside(p) for b in B.values()):
        return True
    q = (p[0], p[1])
    if in_poly(q, INPOLY):
        return p[2] < -.02
    return p[2] < P.WALK - .02 and in_poly(q, OUTPOLY)


def slot_of(b):
    def f(c, n):
        p = c + n * .06
        i = 1 if n.z > .7 else (2 if n.z < -.7 else 0)
        for v in b.voids:
            if v.slots and v.has(p):
                return v.slots[i]
        if any(v.slots is None and v.has(p, .02) for v in b.voids):
            return RUBBLE if c.z < -.5 else (FLAG if i == 1 else INNER)
        if c.z <= BASE + .01 and n.z < -.7:
            return None
        if b.name == "koszary" and i == 0:
            return PLASTER
        return FLAG if i == 1 else ASHLAR
    return f


def body(b, rough=.022):
    return carve(b.solid, [v.part for v in b.voids], slot_of(b), grid=True, rough=rough)


ZONES = {}
zone = lambda n: ZONES.setdefault(n, [])


class Kit:
    """Zestaw części strefy: mur, detal bez zderzeń, gładkie, szyby, zderzenia."""

    def __init__(self, name):
        self.p = zone(name)
        self.wall, self.det, self.round, self.pane = Part(col=True), Part(col=False), Part(col=True, smooth=True), Part(col=False)
        self.p += [self.wall, self.det, self.round, self.pane]
        self.cols = self.p


def quoins(vis, x, y, sx, sy, z0, z1, slot=ASHLAR):
    """Naprzemienne ciosy narożne; sx, sy = strona zewnętrzna narożnika."""
    z, k, e = z0, 0, .045
    while z < z1 - .3:
        a, b = (.75, .42) if k % 2 else (.42, .75)
        vis.box(x - sx * a, y - sy * b, z + .012, x + sx * e, y + sy * e, z + .388, slot)
        z += .4
        k += 1


def stones(vis, a, b, nrm, z0, z1, n, slot=ASHLAR):
    """Pojedyncze ciosy wystające z lica między punktami a i b."""
    a, b, nrm = Vector((*a, 0)), Vector((*b, 0)), Vector((*nrm, 0)).normalized()
    L = (b - a).length
    t = (b - a) / max(L, .01)
    for _ in range(n):
        w = rnd.uniform(.45, .85)
        if L < w + .3:
            continue
        s, z = rnd.uniform(.1, L - w - .1), z0 + .4 * rnd.randrange(max(1, int((z1 - z0) / .4)))
        d = rnd.uniform(.035, .085)
        p = a + t * s
        q = [p - nrm * .05, p + nrm * d, p + nrm * d + t * w, p + t * w - nrm * .05]
        vis.prism([(v.x, v.y) for v in q], z + .015, z + .385, slot)


# --- schody i podesty ------------------------------------------------------------------------------------------------
def l_stairs(k, s, lv, top=False):
    x0, y1, w, zz = s["x0"], s["y1"], s["w"], lv
    run1, run2 = s["start_x"] - (x0 + w), (y1 - w) - s["end_y"]
    straight_stairs(k.det, k.cols, (s["start_x"], y1, zz), (-1, 0), w, run1, 2.2, 11, FLAG)
    k.wall.box(x0, y1 - w, zz + 1.85, x0 + w, y1, zz + 2.2, FLAG)
    straight_stairs(k.det, k.cols, (x0, y1 - w, zz + 2.2), (0, -1), w, run2, 1.8, 9, FLAG)
    r = .06
    railing(k.det, k.cols, [(s["start_x"] - .3, y1 - w + r, zz + .13), (x0 + w - r, y1 - w + r, zz + 2.2), (x0 + w - r, s["end_y"] + .1, zz + 4.0)])
    up = lv + 4
    xh = l_hole(s)
    railing(k.det, k.cols, [(xh - .05, y1 - w - r, up), (x0 + w + r, y1 - w - r, up), (x0 + w + r, s["end_y"] + .15, up)])
    if top:
        railing(k.det, k.cols, [(xh + r, y1 - .05, up), (xh + r, y1 - w - r, up)])


def tower_flights(k, key):
    t = P.TOWERS[key]
    c, wa = t["c"], t["a"] - t["t"]
    pt = lambda a, r, z: (c[0] + r * math.cos(math.radians(a)), c[1] + r * math.sin(math.radians(a)), z)
    for lv in range(t["base"], t["top"], 4):
        s, arc = P.tower_stair(t, lv)
        g = math.copysign(1, arc)
        spiral_stairs(k.det, k.cols, c, lv, s, arc, P.STAIR_R, wa, 4.0, 20, FLAG)
        railing(k.det, k.cols, [pt(s + g * a, P.STAIR_R + .05, lv + 4.0 * a / P.STAIR_ARC) for a in range(20, 141, 20)], h=.95)
        a0 = P.STAIR_ARC - P.STAIR_HOLE - 2
        railing(k.det, k.cols, [pt(s + g * a0, wa - .05, lv + 4), pt(s + g * a0, P.STAIR_R - .06, lv + 4)]
                + [pt(s + g * a, P.STAIR_R - .06, lv + 4) for a in range(int(a0) + 18, 134, 18)] + [pt(s + g * 134, P.STAIR_R - .06, lv + 4)], h=.95)


# --- otwory: opaski, szyby, kraty ------------------------------------------------------------------------------------
def dress_opening(k, q, inner_frames=True):
    o, d, u, w, h, prof = q["o"], q["d"], q["u"], q["w"], q["h"], q["prof"]
    if q["leaf"] not in ("regal", "sciana"):
        wd, dp = (.22, .07) if q["kind"] != "okno" else ((.16, .06) if w > .5 else (.12, .04))
        if q["kind"] == "brama":
            wd, dp = .45, .14
        for sg, dist in ((-1, q["a"]), (1, q["b"])):
            face = o + d * (sg * dist)
            out = not any(v.has(face + d * sg * .3 + Z * h * .4) for v in _rooms)
            if out or inner_frames:
                slot = ASHLAR if out else (RUBBLE if o.z < -.5 else INNER)
                frame(k.det, face, u, d * sg, prof, wd, dp if out else .05, slot, sill=q["kind"] == "okno" and w > .5)
    if q["kind"] != "okno":
        return
    mid = o + d * ((q["b"] - q["a"]) / 2)
    if q["leaf"] in ("luk", "witraz"):
        k.pane.face([mid + u * a + Z * b for a, b in prof], STAINED if q["leaf"] == "witraz" else GLASS)
        # podział równą siatką: jeden słupek z jedną belką czytałby się jak krzyż
        sp = h - q["rise"]
        if q["leaf"] == "luk" and w > .7:
            for s in (-1, 1):
                a = w / 6 * s
                k.det.beam(mid + u * a + Z * .02, mid + u * a + Z * (h - .05 - q["rise"] * .28), .05, .08, INNER, ref=d)
        for i in (1, 2, 3):
            k.det.beam(mid - u * w / 2 + Z * sp * i / 3, mid + u * w / 2 + Z * sp * i / 3, .07 if q["leaf"] == "luk" else .05, .05, INNER)
    if q["leaf"] == "krata":
        n = max(3, round(w / .17))
        for i in range(n):
            s = -w / 2 + w * (i + .5) / n
            k.det.beam(mid + u * s, mid + u * s + Z * (h - .02 - abs(s) * .3), .035, .035, IRON, ref=u + d)
        for z in (.35, .75):
            k.det.beam(mid - u * w / 2 + Z * h * z, mid + u * w / 2 + Z * h * z, .04, .02, IRON)
    if w > .5:
        c = Part(vis=False)
        c.extrude(arch(w, h, 0), mid - d * .06, u, d * .12, INNER)
        k.cols.append(c)


# --- mury obwodowe ---------------------------------------------------------------------------------------------------
BASTIONS = [((0.0, 22.6), 3.5), ((-1.0, -25.2), 3.5), ((-33.4, 2.4), 3.5)]


def walls():
    k = Kit("mury")
    m = Part(grid=True, rough=.03)
    n = len(WALLPATH)
    foot = offset_path(WALLPATH, -.95)

    def clip(pa_):                                               # mur kończy się w bocznych ścianach budynku bramy, nie w jego izbach
        q = list(pa_)
        at = lambda a, b, y: (a[0] + (b[0] - a[0]) * (y - a[1]) / (b[1] - a[1]), y)
        q[0], q[-1] = at(q[0], q[1], ga["y1"] - .4), at(q[-1], q[-2], ga["y0"] + .4)
        return q
    wo, wi, wf = clip(WALLPATH), clip(INNERPATH), clip(foot)
    for i in range(n - 1):
        o0, o1, i0, i1, f0, f1 = wo[i], wo[i + 1], wi[i], wi[i + 1], wf[i], wf[i + 1]
        m.face([(*o0, 2.2), (*o1, 2.2), (*o1, 8), (*o0, 8)], ASHLAR)
        m.face([(*f0, BASE), (*f1, BASE), (*o1, 2.2), (*o0, 2.2)], ASHLAR)
        m.face([(*i1, -.3), (*i0, -.3), (*i0, 8), (*i1, 8)], ASHLAR)
        m.face([(*o0, 8), (*o1, 8), (*i1, 8), (*i0, 8)], FLAG)
    k.p.append(m)
    in_bast = lambda x, y, e=0.0: any(in_poly((x, y), octagon(c, a + e)) for c, a in BASTIONS)
    out_skip = lambda x, y: in_gate(x, y, .3) or in_bast(x, y, -.1)
    crenels(k.wall, WALLPATH, 8, skip=out_skip)
    ring_band(k.det, WALLPATH, 3.7, 4.0, .12, closed=False, skip=lambda x, y: in_gate(x, y))
    for c, a in BASTIONS:
        oc = octagon(c, a)
        b = Part(grid=True, rough=.03)
        b.prism(oc, 2.0, 8.0, ASHLAR, FLAG)
        b.lathe(c, [((a + 1.0) / math.cos(math.pi / 8), BASE), (a / math.cos(math.pi / 8), 2.0)], 8, ASHLAR, cap=False)
        k.p.append(b)
        inside = lambda x, y: in_poly((x, y), offset_out) or in_gate(x, y)
        offset_out = ccw(offset_path(WALLPATH, .25))
        crenels(k.wall, oc, 8, closed=True, skip=inside)
    # niska ścianka od strony dziedzińca, z przerwami na przejścia
    gaps = [((29.7, P.TOWERS["SE"]["c"][1]), 1.0), ((29.5, P.TOWERS["NE"]["c"][1]), 1.0), ((P.TOWERS["NW"]["c"][0], 15.2), 1.0), ((-28.3, -7.2), 1.0)]
    p0, p1 = Vector(P.WALL_STAIR["p0"]), Vector(P.WALL_STAIR["p1"])
    dr = (p1 - p0).normalized()
    land = p1 + dr * .65
    gaps.append(((land.x, land.y + .3), 1.05))
    feet = [b for b in B.values() if b.name not in ("koszary", "czapka", "palas")]

    def in_skip(x, y):
        return in_gate(x, y, .2) or any(math.hypot(x - g[0], y - g[1]) < r for g, r in gaps) or any(in_poly((x, y), b.foot) for b in feet)
    A, C = offset_path(WALLPATH, P.WALL_T - .32), INNERPATH
    for i in range(n - 1):
        a0, a1, c0, c1 = Vector(A[i]), Vector(A[i + 1]), Vector(C[i]), Vector(C[i + 1])
        cnt = max(1, round((a1 - a0).length / .5))
        run = []
        for j in range(cnt + 1):
            mid = (a0.lerp(a1, (j + .5) / cnt) + c0.lerp(c1, (j + .5) / cnt)) / 2 if j < cnt else None
            if j < cnt and not in_skip(mid.x, mid.y):
                run.append(j)
                continue
            if run:
                s, e = run[0] / cnt, (run[-1] + 1) / cnt
                q = [a0.lerp(a1, s), a0.lerp(a1, e), c0.lerp(c1, e), c0.lerp(c1, s)]
                k.wall.prism([tuple(v) for v in q], 7.9, 8.85, ASHLAR)
                cc = sum(q, Vector((0, 0))) / 4
                ex = [v + (v - cc).normalized() * .07 for v in q]
                k.det.prism([tuple(v) for v in ex], 8.85, 8.98, INNER)
            run = []
    # przypory i wystające ciosy
    for i in range(1, n - 1):
        p, q = Vector(WALLPATH[i]), Vector(WALLPATH[i - 1])
        nr = Vector((p - q)[:]).normalized()
        nr = Vector((nr.y, -nr.x))
        a, b = WALLPATH[i - 1], WALLPATH[i]
        stones(k.det, a, b, nr, 2.4, 7.2, 5)
        stones(k.det, INNERPATH[i - 1], INNERPATH[i], -nr, .4, 7.2, 4)
        if i % 2 == 0 and not in_bast(p.x, p.y, 1.6) and not in_gate(p.x, p.y, 2.5):
            e = (Vector(WALLPATH[i + 1]) - p).normalized()
            m2 = (nr + Vector((e.y, -e.x))).normalized()         # dwusieczna narożnika: przypora przylega do obu odcinków
            t = Vector((-m2.y, m2.x))
            f = lambda s, o: tuple(p + t * s + m2 * o)
            q = [f(-.75, -1.3), f(.75, -1.3), f(.75, 1.5), f(-.75, 1.5)]
            k.wall.prism(q, BASE, [6.65, 6.65, 4.3, 4.3] if area(q) > 0 else [4.3, 4.3, 6.65, 6.65], ASHLAR)
    # schody z dziedzińca
    L = (p1 - p0).length
    nl = Vector((-dr.y, dr.x))
    w = P.WALL_STAIR["w"]
    run = L / 2 - .6
    a = p0 - nl * .6
    for j in (0, 1):
        s = a + dr * (j * (run + 1.2))
        straight_stairs(k.det, k.cols, (s.x, s.y, 4.0 * j), dr, w + .6, run, 4.0, 20, FLAG, z_solid=-.3)
    f = lambda s, o: tuple(p0 + dr * s + nl * o)
    k.wall.prism([f(run, -.6), f(run + 1.2, -.6), f(run + 1.2, w), f(run, w)], -.3, 4.0, ASHLAR, FLAG)
    k.wall.prism([f(L, -1.2), f(L + 2.1, -1.2), f(L + 2.1, w), f(L, w)], -.3, 8.0, ASHLAR, FLAG)
    f3 = lambda s, o, z: (*f(s, o), z)
    railing(k.det, k.cols, [f3(.25, w - .08, .15), f3(run, w - .08, 4), f3(run + 1.2, w - .08, 4), f3(L, w - .08, 8), f3(L + 2.02, w - .08, 8), f3(L + 2.02, -.45, 8)])
    # mostki z korony do budynków
    bridges = [((29.0, -14.95, 30.6, -12.95), 0), ((28.9, 6.8, 30.4, 8.8), 0), ((-23.2, 15.0, -21.2, 16.0), 1), ((-28.9, -8.2, -26.9, -6.2), 0)]
    for (x0, y0, x1, y1), ax in bridges:
        k.wall.box(x0, y0, 7.6, x1, y1, 8.004, ASHLAR, FLAG)
        for s in (0, 1):
            pts = [(x0 + .1, (y0, y1)[s] + (.05, -.05)[s], 8), (x1 - .3, (y0, y1)[s] + (.05, -.05)[s], 8)] if ax == 0 else [((x0, x1)[s] + (.05, -.05)[s], y0 + .1, 8), ((x0, x1)[s] + (.05, -.05)[s], y1 - .3, 8)]
            railing(k.det, k.cols, pts, h=.95)
    # drewniany dach północnej baszty
    c, a = BASTIONS[0]
    for q in octagon(c, a - .45):
        k.wall.beam((*q, 8), (*q, 10.7), .2, .2, BEAM)
    ring = octagon(c, a - .45)
    for i in range(8):
        k.det.beam((*ring[i - 1], 10.6), (*ring[i], 10.6), .18, .22, BEAM)
    r = (a + .5) / math.cos(math.pi / 8)
    k.round.lathe(c, [(r - .1, 10.55), (r, 10.62), (r * .55, 12.4), (.0, 15.2)], 8, SLATE, off=math.pi / 8)
    k.round.lathe(c, [(r - .1, 10.55), (.0, 10.56)], 8, PLANKS, cap=False, off=math.pi / 8)


# --- brama -----------------------------------------------------------------------------------------------------------
def gate():
    k = Kit("brama")
    k.p.append(body(B["brama"]))
    turrets = [octagon(c, ga["turret_a"]) for c in ga["turrets"]]
    rc = rect(ga["x0"], ga["y0"], ga["x1"], ga["y1"])
    crenels(k.wall, rc, 12, closed=True, skip=lambda x, y: any(in_poly((x, y), o) for o in turrets))
    ring_band(k.det, rc, 7.7, 8.0, .14)
    for c, o in zip(ga["turrets"], turrets):
        up, dn = Part(), Part()
        up.prism(o, 2.0, ga["turret_top"], ASHLAR, FLAG)
        dn.lathe(c, [((ga["turret_a"] + .8) / math.cos(math.pi / 8), BASE), (ga["turret_a"] / math.cos(math.pi / 8), 2.0)], 8, ASHLAR, off=math.pi / 8)
        for t in (up, dn):                                       # wieżyczka nie wchodzi do izb bramy
            lo, hi = [min(v[i] for v in t.v) for i in range(3)], [max(v[i] for v in t.v) for i in range(3)]
            vv = [v for v in B["brama"].voids if all(v.lo[i] < hi[i] - .02 and v.hi[i] > lo[i] + .02 for i in range(3))]

            def ts(m, n):
                p = m + n * .06
                if any(v.slots and v.has(p) for v in vv):
                    return None                                  # ścianę izby daje bryła bramy
                if any(not v.slots and v.has(p, .02) for v in vv):
                    return INNER
                return None if n.z < -.7 or (n.z > .7 and m.z < 3) else (FLAG if n.z > .7 else ASHLAR)
            k.p.append(carve(t, [v.part for v in vv], ts, grid=True, rough=.025))
        crenels(k.wall, o, ga["turret_top"], closed=True, out=.3, pitch=1.65, high=1.6, low=.7)
        r = 1.75
        k.round.lathe(c, [(r, 15.0), (r, 16.6), (r + .35, 16.6), (r * .5, 19.0), (0, 21.6)], 8, SLATE, off=math.pi / 8)
        k.round.lathe(c, [(.09, 21.4), (.09, 22.0), (.16, 22.1), (0, 22.6)], 6, LEAD, cap=False)
        for i in range(0, 16, 4):
            ring_band(k.det, o, 3.7 + i, 3.95 + i, .1) if i < 12 else None
    for x, sx in ((ga["x0"], -1),):
        for y, sy in ((ga["y0"], -1), (ga["y1"], 1)):
            quoins(k.det, x, y, sx, sy, 0, 11)
    for q in OPEN:
        if q["id"].startswith("brama") or q["kind"] == "okno" and in_gate(q["o"].x, q["o"].y):
            if q["id"] == "brama_wjazd":
                frame(k.det, (ga["x1"], -4.4, 0), Y, X, q["prof"], .5, .16, ASHLAR)
            elif q["id"] == "brama_dziedziniec":
                frame(k.det, (ga["x0"], -4.4, 0), Y, -X, q["prof"], .45, .14, ASHLAR)
            else:
                dress_opening(k, q)
    # żebra sklepienia przejazdu
    pr = arch(4.0, 5.0, 2.1, 7)
    for x in (28.2, 31.0):                                       # poza przejściami do izb (x 28.9..29.9)
        ip = arch(3.7, 4.82, 1.95, 7)
        for a, b, c, d in zip(pr[1:], pr[2:] + pr[:1], ip[2:] + ip[:1], ip[1:]):
            for s in (0, 1):
                xx = x + s * .35
                q = [(xx, -4.4 + a[0], a[1]), (xx, -4.4 + b[0], b[1]), (xx, -4.4 + c[0], c[1]), (xx, -4.4 + d[0], d[1])]
                k.det.face(q if s else list(reversed(q)), INNER)
            k.det.face([(x + .35, -4.4 + d[0], d[1]), (x + .35, -4.4 + c[0], c[1]), (x, -4.4 + c[0], c[1]), (x, -4.4 + d[0], d[1])], INNER)
    s = P.GATE_STAIR
    straight_stairs(k.det, k.cols, (s["x0"], s["y0"], 8), (0, 1), s["x1"] - s["x0"], s["y1"] - s["y0"], 4.0, 20, FLAG, side=-1)
    railing(k.det, k.cols, [(s["x1"] - .06, s["y0"] + .3, 8.15), (s["x1"] - .06, s["y1"] - .1, 12)])
    railing(k.det, k.cols, [(s["x0"] + .05, -6.46, 12), (s["x1"] + .06, -6.46, 12), (s["x1"] + .06, s["y1"] - .2, 12)])
    # machikuła nad wjazdem: wykusz na wspornikach
    k.wall.box(34.4, -6.6, 9.0, 35.5, -2.2, 11.2, ASHLAR)
    k.wall.prism(rect(34.4, -6.75, 35.65, -2.05), 11.2, [12.1, 11.35, 11.35, 12.1], SLATE)
    for y in (-6.4, -5.1, -3.7, -2.4):
        k.det.prism([(34.45, y - .17), (35.45, y - .17), (35.45, y + .17), (34.45, y + .17)], [7.6, 8.7, 8.7, 7.6], 9.0, ASHLAR)
    # most
    m = Kit("most")
    x0, x1, ym, hw = 34.4, 49.0, -4.4, 2.5
    solid = Part()
    solid.box(x0, ym - hw, BASE, x1, ym + hw, 0, ASHLAR)
    cuts = [Void(prof=arch(4.6, 4.9, 2.0, 6), o=(x, ym - hw - .1, BASE), u=X, d=Y * (2 * hw + .2), slots=(ASHLAR, ASHLAR, ASHLAR)) for x in (38.6, 44.8)]
    m.p.append(carve(solid, [c.part for c in cuts], lambda c, n: None if n.z < -.7 and c.z < -5.9 else (COBBLE if n.z > .7 and c.z > -.1 else ASHLAR), grid=True, rough=.03))
    for s in (-1, 1):
        y = ym + s * hw
        m.wall.box(x0 + .5, y - s * .42, -.05, x1, y + s * .06, .85, ASHLAR)
        m.det.box(x0 + .5, y - s * .5, .85, x1 + .06, y + s * .14, 1.0, INNER)
        for x in (41.7, 48.7):
            m.wall.box(x - .5, y - s * .55, BASE, x + .5, y + s * .55, 1.25, ASHLAR)
            m.det.lathe((x, y), [(.62, 1.25), (.62, 1.4), (0, 2.0)], 4, ASHLAR, cap=False, off=math.pi / 4)
    return k


# --- dom główny ------------------------------------------------------------------------------------------------------
def slate_roof(k, x0, x1, y0, y1, ye, top, over=.5, gab=.35, th=.2, holes=()):
    """Dwie połacie łupka nad bryłą dwuspadową (kalenica wzdłuż x)."""
    ym = (y0 + y1) / 2
    sl = (top - ye) / ((y1 - y0) / 2)
    for s, y in ((-1, y0), (1, y1)):
        e = y + s * over
        ze = ye - over * sl
        pr = [(e, ze), (ym, top), (ym, top + th * 1.4), (e, ze + th * 1.2)]
        p = Part(grid=True)
        p.extrude(pr, (x0 - gab, 0, 0), Y, X * (x1 - x0 + 2 * gab), SLATE)
        k.p.append(carve(p, [h.part for h in holes], lambda c, n: SLATE, grid=True) if holes and s > 0 else p)
        for x in (x0 - gab, x1 + gab):
            k.det.beam((x, e, ze + th * .4), (x, ym, top + th * .5), .1, .34, BEAM)
    k.det.beam((x0 - gab - .05, ym, top + th * 1.4), (x1 + gab + .05, ym, top + th * 1.4), .3, .16, LEAD)


def chimney(k, x, y, z0, z1, w=1.0, d=.8):
    k.wall.box(x - w / 2, y - d / 2, z0, x + w / 2, y + d / 2, z1, ASHLAR)
    k.det.box(x - w / 2 - .1, y - d / 2 - .1, z1 - .35, x + w / 2 + .1, y + d / 2 + .1, z1 - .12, ASHLAR)
    for s in (-1, 1):
        k.det.lathe((x + s * w * .24, y), [(.17, z1), (.14, z1 + .55), (.19, z1 + .6), (.19, z1 + .68), (.1, z1 + .68)], 8, INNER)


def low_wall(k, pts, z, h=.95, t=.32):
    """Kamienna balustrada tarasu po łamanej."""
    for a, b in zip(pts, pts[1:]):
        a, b = Vector(a), Vector(b)
        d = (b - a).normalized()
        s = Vector((-d.y, d.x)) * (t / 2)
        e = d * (t / 2)
        k.wall.prism([tuple(v) for v in (a - e - s, b + e - s, b + e + s, a - e + s)], z - .02, z + h, ASHLAR)
        s, e = s * 1.35, e * 1.35
        k.det.prism([tuple(v) for v in (a - e - s, b + e - s, b + e + s, a - e + s)], z + h, z + h + .13, INNER)


def balcony(k, x0, y0, x1, y1, z, d):
    """Balkon na wspornikach; d = kierunek od ściany."""
    k.wall.box(x0, y0, z - .35, x1, y1, z + .003, ASHLAR, FLAG)
    if d == "x":
        low_wall(k, [(x0 + .1, y0 + .16), (x1 - .16, y0 + .16), (x1 - .16, y1 - .16), (x0 + .1, y1 - .16)], z)
        for y in (y0 + .4, (y0 + y1) / 2, y1 - .4):
            k.det.prism([(x0 - .05, y - .16), (x1 - .2, y - .16), (x1 - .2, y + .16), (x0 - .05, y + .16)], [z - 1.7, z - .6, z - .6, z - 1.7], z - .35, ASHLAR)
    else:
        low_wall(k, [(x0 + .16, y0 + .1), (x0 + .16, y1 - .16), (x1 - .16, y1 - .16), (x1 - .16, y0 + .1)], z)
        for x in (x0 + .4, (x0 + x1) / 2, x1 - .4):
            k.det.prism([(x - .16, y0 - .05), (x + .16, y0 - .05), (x + .16, y1 - .2), (x - .16, y1 - .2)], [z - 1.7, z - 1.7, z - .6, z - .6], z - .35, ASHLAR)


def palas():
    k = Kit("palas")
    k.p.append(body(B["palas"]))
    slate_roof(k, pa["x0"], pa["x1"], pa["y0"], pa["y1"], pa["eaves"], pa["ridge"], holes=DORMER_VOIDS)
    for q in OPEN:
        o = q["o"]
        in_p = in_poly((o.x, o.y), B["palas"].foot)
        if in_p and q["kind"] in ("okno", "drzwi") and o.z >= 0 or in_p and q["kind"] == "drzwi" and o.z >= 0:
            dress_opening(k, q)
    for x, y, sx, sy in ((6, -5.5, 1, 1), (6, -19.5, 1, -1), (-17, -19.5, -1, -1)):
        quoins(k.det, x, y, sx, sy, 0 if x > 0 else 8, 13)
    for z in (3.75, 7.75, 12.6):
        for a, b in (((-17, -19.5), (6, -19.5)), ((6, -5.5), (-17, -5.5))):
            ring_band(k.det, [a, b], z, z + .25, .12, closed=False)
    for x in (-9.3, -5.9, 2.1, 5.2):                               # przypory południowe w zaułku
        k.wall.prism(rect(x - .45, -20.3, x + .45, -19.4), -1, [9.6, 9.6, 10.9, 10.9], ASHLAR)
    for x in (-9.9, 5.4):
        k.wall.prism(rect(x - .45, -5.6, x + .45, -4.7), -1, [10.9, 10.9, 9.6, 9.6], ASHLAR)
    chimney(k, -1.9, -19.0, 12, 22.4, 1.3)
    chimney(k, -15.9, -18.6, 13, 21.4)
    chimney(k, 4.9, -9.0, 15.5, 21.8)
    for x in DORMERS:                                            # lukarny północne: otwarte na strych, światło przez żaluzje
        yb = DORMER_Y
        zb = roof_z(yb)
        for s in (-1, 1):
            # ścianka boczna: dół idzie po stropie strychu, żeby nic nie wystawało do środka
            q = rect(min(x + s * .56, x + s * .7), -9.85, max(x + s * .56, x + s * .7), yb)
            k.wall.prism(q, [min(zb + 1.45, roof_z(p[1]) - .72) for p in q], zb + 1.5, PLASTER)
        k.wall.box(x - .7, -9.6, zb + 1.45, x + .7, yb, zb + 1.52, PLANKS)
        k.wall.box(x - .56, yb - .12, zb - .1, x + .56, yb, zb + .22, PLASTER)
        for s in (-1, 1):
            k.det.beam((x + s * .66, yb + .03, zb), (x + s * .66, yb + .03, zb + 1.5), .14, .1, BEAM, ref=Y)
            k.det.prism([(x, -9.7), (x + s * .98, -9.7), (x + s * .98, yb + .35), (x, yb + .35)] if s > 0 else [(x + s * .98, -9.7), (x, -9.7), (x, yb + .35), (x + s * .98, yb + .35)],
                        [zb + 2.3, zb + 1.32, zb + 1.32, zb + 2.3] if s > 0 else [zb + 1.32, zb + 2.3, zb + 2.3, zb + 1.32],
                        [zb + 2.45, zb + 1.47, zb + 1.47, zb + 2.45] if s > 0 else [zb + 1.47, zb + 2.45, zb + 2.45, zb + 1.47], SLATE)
        k.det.mesh([(x - .7, yb, zb + 1.5), (x + .7, yb, zb + 1.5), (x, yb, zb + 2.25)], [[1, 0, 2]], PLASTER)
        for i in range(6):
            z = zb + .32 + i * .21
            k.det.beam((x - .58, yb - .04, z), (x + .58, yb - .04, z), .03, .15, OAK)
    # schody główne
    m = P.MAIN_STAIR
    x0, x1, y0, y1, w, ys = m["x0"], m["x1"], m["y0"], m["y1"], m["w"], m["y1"] - m["strip"]
    rw, rs = ys - (y0 + w), (x1 - x0) - 2 * w
    for lv in (0, 4, 8, 12):
        k.wall.box(x0 - .05, ys, lv - .3, x1 + .05, y1 + .05, lv, INNER, FLAG)
        railing(k.det, k.cols, [(x0 + (w if lv < 12 else .05), ys - .06, lv), (x1 - w, ys - .06, lv)])
        k.det.beam((x0, ys + .12, lv - .42), (x1, ys + .12, lv - .42), .24, .26, BEAM)
    for lv in m["levels"]:
        straight_stairs(k.det, k.cols, (x0, ys, lv), (0, -1), w, rw, 1.2, 6, FLAG)
        k.wall.box(x0 - .05, y0 - .05, lv + .85, x0 + w, y0 + w, lv + 1.2, INNER, FLAG)
        straight_stairs(k.det, k.cols, (x0 + w, y0, lv + 1.2), (1, 0), w, rs, 1.6, 8, FLAG)
        k.wall.box(x1 - w, y0 - .05, lv + 2.45, x1 + .05, y0 + w, lv + 2.8, INNER, FLAG)
        straight_stairs(k.det, k.cols, (x1, y0 + w, lv + 2.8), (0, 1), w, rw, 1.2, 6, FLAG)
        r = .06
        railing(k.det, k.cols, [(x0 + w - r, ys - .2, lv + .15), (x0 + w - r, y0 + w - r, lv + 1.2), (x1 - w + r, y0 + w - r, lv + 2.8), (x1 - w + r, ys - .1, lv + 4)])
    # galeria wielkiej sali
    g = P.GALLERY
    hx0, hy0, hx1, hy1 = -9.5, -18.3, 4.8, -6.7
    k.wall.box(hx0 - .05, hy0 - .05, g["z"] - .2, g["west_x1"], hy1 + .05, g["z"], PLANKS)
    k.wall.box(g["west_x1"], g["north_y0"], g["z"] - .2, hx1 + .05, hy1 + .05, g["z"], PLANKS)
    ex, ey = g["west_x1"] - .12, g["north_y0"] + .12
    k.det.beam((ex, hy0, 3.62), (ex, ey, 3.62), .26, .36, BEAM)
    k.det.beam((ex, ey, 3.62), (hx1, ey, 3.62), .26, .36, BEAM)
    for y in [-17.6 + i * 1.3 for i in range(9)]:
        k.det.beam((hx0, y, 3.7), (ex, y, 3.7), .16, .2, BEAM)
    for x in [-6.2 + i * 1.3 for i in range(9)]:
        k.det.beam((x, ey, 3.7), (x, hy1, 3.7), .16, .2, BEAM)
    railing(k.det, k.cols, [(ex, hy0 + .05, g["z"]), (ex, ey, g["z"]), (hx1 - .05, ey, g["z"])], slot=OAK, step=.55)
    for x, y in [(x, ey) for x in g["posts_n"]] + [(ex, y) for y in g["posts_w"]] + [(ex, ey)]:
        k.round.lathe((x, y), [(.30, 0), (.30, .3), (.20, .42), (.18, 2.9), (.29, 3.2), (.29, 3.45)], 8, INNER)
    # ganek z arkadami i taras
    p = P.PORCH
    ar = Part()
    ar.box(p["x1"] - .6, p["y0"], -.5, p["x1"], p["y1"], 3.7, ASHLAR)
    cs = [Void(prof=arch(w, h, w * .6, 5), o=(p["x1"] - .7, y, -.02), u=Y, d=X * .8, slots=None) for y, w, h in ((-12.5, 2.8, 3.2), (-15.0, 1.5, 2.7), (-9.85, 1.7, 2.8), (-7.65, 1.5, 2.7))]
    k.p.append(carve(ar, [c.part for c in cs], lambda c, n: ASHLAR, grid=True))
    for y in (p["y0"], p["y1"] - .5):
        ar = Part()
        ar.box(p["x0"] - .05, y, -.5, p["x1"] - .6, y + .5, 3.7, ASHLAR)
        c = Void(prof=arch(1.7, 2.8, 1.05, 5), o=(7.5, y - .1, -.02), u=X, d=Y * .7)
        k.p.append(carve(ar, [c.part], lambda c, n: ASHLAR))
    k.wall.box(p["x0"] - .05, p["y0"], 3.6, p["x1"] + .1, p["y1"], 4.003, PLANKS, FLAG)
    low_wall(k, [(p["x0"] + .1, p["y0"] + .16), (p["x1"] - .1, p["y0"] + .16), (p["x1"] - .1, p["y1"] - .16), (p["x0"] + .1, p["y1"] - .16)], 4)
    b0, b1 = P.BALCONIES
    balcony(k, b0["x0"] - .05, b0["y0"], b0["x1"], b0["y1"], 8, "x")
    balcony(k, b1["x0"], b1["y0"] - .05, b1["x1"], b1["y1"], 8, "y")
    # tajne schody do zaginionej komnaty
    straight_stairs(k.det, k.cols, (ss["x1"], ss["y0"], 8), (0, 1), ss["x1"] - ss["x0"], ss["y1"] - ss["y0"], 4.0, 20, FLAG)
    railing(k.det, k.cols, [(ss["x1"] + .06, ss["y1"] - .2, 12), (ss["x1"] + .06, -14.46, 12), (ss["x0"] - .06, -14.46, 12), (ss["x0"] - .06, ss["y1"] - .2, 12)])
    # loch: osobna strefa
    d = Kit("loch")
    for q in OPEN:
        o = q["o"]
        if o.z < 0 and q["kind"] == "drzwi" and in_poly((o.x, o.y), B["palas"].foot):
            dress_opening(d, q)
    for y, front in ((-13.8, 0), (-11.2, 1)):
        for x0, x1 in ((-5.6, -2.3), (-2.0, 1.3), (1.6, 4.8)):
            q = next(q for q in OPEN if q["kind"] == "cela" and x0 < q["o"].x < x1 and abs(q["o"].y - y) < .1)
            dx0, dx1 = q["o"].x - .5, q["o"].x + .5
            x = x0 + .07
            while x < x1:
                if not dx0 - .03 < x < dx1 + .03:
                    d.det.beam((x, y, -4), (x, y, -.5), .034, .034, IRON, ref=(1, 1, 0))
                elif x:
                    d.det.beam((x, y, -1.8), (x, y, -.5), .034, .034, IRON, ref=(1, 1, 0))
                x += .135
            for z in (-3.85, -2.4, -.75):
                for a, b in (((x0, dx0), (dx1, x1)) if z < -1.8 else ((x0, x1),)):
                    d.det.beam((a, y, z), (b, y, z), .05, .03, IRON)
            d.det.beam((dx0, y, -1.8), (dx1, y, -1.8), .06, .06, IRON)
            for xx in (dx0, dx1):
                d.det.beam((xx, y, -4), (xx, y, -.5), .06, .06, IRON)
            for a, b, z0, z1 in ((x0, dx0, -4, -.5), (dx1, x1, -4, -.5), (dx0, dx1, -1.8, -.5)):
                c = Part(vis=False)
                c.box(a, y - .04, z0, b, y + .04, z1, IRON)
                d.cols.append(c)


# --- donżon i przybudówka --------------------------------------------------------------------------------------------
def hip_roof(k, x0, y0, x1, y1, z, h, over=.45):
    x0, y0, x1, y1 = x0 - over, y0 - over, x1 + over, y1 + over
    xm = (x0 + x1) / 2
    r = (x1 - x0) / 2
    a, b = (xm, y0 + r * .8, z + h), (xm, y1 - r * .8, z + h)
    v = [(x0, y0, z), (x1, y0, z), (x1, y1, z), (x0, y1, z), a, b]
    k.wall.mesh(v, [[3, 2, 1, 0], [0, 1, 4], [1, 2, 5, 4], [2, 3, 5], [3, 0, 4, 5]], [LEAD, SLATE, SLATE, SLATE, SLATE])
    k.det.beam(a, b, .22, .14, LEAD)
    for q in (a, b):
        k.det.lathe((q[0], q[1]), [(.08, q[2] - .1), (.07, q[2] + .9), (.16, q[2] + 1.0), (0, q[2] + 1.6)], 6, LEAD, cap=False)


def hoarding(k, o, u, n, w, d, z):
    """Drewniana hurdycja: pomost na zastrzałach, ściany z desek ze szczelinami, daszek. o = środek na licu muru."""
    o, u, n = Vector((o[0], o[1], z)), Vector((*u, 0)).normalized(), Vector((*n, 0)).normalized()
    f = lambda a, b, h=0.0: o + u * a + n * b + Z * h
    flat = lambda pts: [(p.x, p.y) for p in pts]
    k.wall.prism(flat([f(-w / 2, -.05), f(w / 2, -.05), f(w / 2, d), f(-w / 2, d)]), z - .16, z + .004, PLANKS)
    m = max(2, round(w / 1.6))
    for i in range(m + 1):
        a = -w / 2 + .1 + (w - .2) * i / m
        k.det.beam(f(a, -.05, -.26), f(a, d + .15, -.26), .16, .2, BEAM)
        k.det.beam(f(a, 0, -1.9), f(a, d - .1, -.3), .14, .14, BEAM)
        k.wall.beam(f(a, d - .08, 0), f(a, d - .08, 2.45), .14, .14, BEAM)
    side = [(f(-w / 2 + .05, d - .05), f(w / 2 - .05, d - .05), n), (f(-w / 2 + .05, .0), f(-w / 2 + .05, d - .05), -u), (f(w / 2 - .05, .0), f(w / 2 - .05, d - .05), u)]
    for a, b, nn in side:
        t = nn * .03
        for z0, z1 in ((0, 1.1), (1.75, 2.4)):
            q = [a - t, b - t, b + t, a + t]
            k.wall.prism(flat(q), z + z0, z + z1, OAK)
    lo, hi = 2.35, 2.35 + d * .55
    q = [f(-w / 2 - .25, -.02), f(w / 2 + .25, -.02), f(w / 2 + .25, d + .4), f(-w / 2 - .25, d + .4)]
    fl = flat(q)
    zt = [z + hi, z + hi, z + lo - .2, z + lo - .2]
    if area(fl) < 0:
        fl.reverse()
        zt.reverse()
    k.wall.prism(fl, zt, [v + .12 for v in zt], SLATE)


def donjon():
    k = Kit("donzon")
    k.p.append(body(B["donzon"]))
    k.p.append(body(B["czapka"]))
    rc = rect(do["x0"], do["y0"], do["x1"], do["y1"])
    crenels(k.wall, rc, do["top"], closed=True, out=.5, low=1.05, high=2.1)
    for z in (11.7, 19.7):
        ring_band(k.det, rc, z, z + .3, .15)
    for x, sx in ((do["x0"], -1), (do["x1"], 1)):
        for y, sy in ((do["y0"], -1), (do["y1"], 1)):
            quoins(k.det, x, y, sx, sy, 0 if (sx, sy) != (1, -1) else 15, 27)
    for a, b, n, z0 in (((-27, .5), (-27, -9.5), (-1, 0), 1), ((-17, .5), (-27, .5), (0, 1), 1), ((-17, -9.5), (-17, .5), (1, 0), 20), ((-27, -9.5), (-17, -9.5), (0, -1), 9)):
        stones(k.det, a, b, n, z0, 26, 26)
    for x in (-26.2, -17.8):                                      # skarpy północne
        k.wall.prism(rect(x - .7, .4, x + .7, 1.7), -1, [13.5, 13.5, 10.5, 10.5], ASHLAR)
    for q in OPEN:
        o = q["o"]
        if in_poly((o.x, o.y), B["donzon"].foot) and q["kind"] in ("okno", "drzwi") and not q["id"].startswith("klatka"):
            dress_opening(k, q)
    frame(k.det, (CAP["x1"], -6.75, do["top"]), Y, X, arch(1.0, 2.2, .3), .2, .07, ASHLAR)
    for lv in P.DONJON_STAIR["levels"]:
        l_stairs(k, P.DONJON_STAIR, lv, top=lv == 24)
    hip_roof(k, CAP["x0"], CAP["y0"], CAP["x1"], CAP["y1"], CAP["z1"], 7.2)
    hoarding(k, (-20.6, do["y0"]), (1, 0), (0, -1), 6.4, 1.8, 24)
    a = Kit("aneks")
    a.p.append(body(B["aneks"]))
    for lv in P.ANNEX_STAIR["levels"]:
        l_stairs(a, P.ANNEX_STAIR, lv, top=lv == 0)
    path = [(-25, -9.5), (-25, -17.5), (-17, -17.5)]
    crenels(a.wall, path, 8, out=.2, corbels=False, high=1.7, skip=lambda x, y: in_poly((x, y), ccw(offset_path(WALLPATH, P.WALL_T + .1))) is False)
    stones(a.det, (-25, -9.5), (-25, -17.5), (-1, 0), .4, 7, 10)
    stones(a.det, (-25, -17.5), (-17, -17.5), (0, -1), .4, 7, 10)
    quoins(a.det, -25, -17.5, -1, -1, 0, 7)


# --- wieże -----------------------------------------------------------------------------------------------------------
def towers():
    for key, t in P.TOWERS.items():
        k = Kit("wieza_" + key)
        k.p.append(body(B["wieza_" + key], .03))
        oc = octagon(t["c"], t["a"])
        crenels(k.wall, oc, t["top"], closed=True, out=.45, low=1.0, high=2.0, pitch=1.36)
        doors0 = [d[2] for d in P.TOWER_DOORS if d[0] == key and d[1] == 0]
        c = t["c"]
        dirs = lambda x, y: math.degrees(math.atan2(y - c[1], x - c[0])) % 360
        ring_band(k.det, oc, -.6, .85, .28, skip=lambda x, y: any(abs((dirs(x, y) - a + 180) % 360 - 180) < 20 for a in doors0))
        for z in range(12, t["top"], 8):
            ring_band(k.det, oc, z - .3, z, .14)
        for i in range(8):
            a, b = oc[i], oc[(i + 1) % 8]
            m = ((a[0] + b[0]) / 2 - c[0], (a[1] + b[1]) / 2 - c[1])
            stones(k.det, a, b, m, 1.2, t["top"] - 2, 9)
        for q in OPEN:
            if in_poly((q["o"].x, q["o"].y), B["wieza_" + key].foot) and q["kind"] in ("okno", "drzwi"):
                dress_opening(k, q)
        tower_flights(k, key)
        if t["roof"] == "helm":                                   # obserwatorium pod otwartym hełmem
            z = t["top"]
            ring = octagon(c, t["a"] - .5)
            for q in ring:
                k.wall.beam((*q, z), (*q, z + 4.0), .26, .26, BEAM)
            for i in range(8):
                a, b = Vector((*ring[i - 1], z + 3.9)), Vector((*ring[i], z + 3.9))
                k.det.beam(a, b, .22, .3, BEAM)
                for s, e in ((a, b), (b, a)):
                    k.det.beam(s - Z * .9, s.lerp(e, .24), .12, .12, BEAM)
            r = (t["a"] + .55) / math.cos(math.pi / 8)
            k.round.lathe(c, [(r - .12, z + 3.75), (r, z + 3.85), (r * .72, z + 5.6), (r * .42, z + 9.4), (r * .16, z + 13.4), (0, z + 16.4)], 8, SLATE, off=math.pi / 8)
            k.det.lathe(c, [(0, z + 5.4), (r - .15, z + 3.78)], 8, PLANKS, cap=False, off=math.pi / 8)
            k.det.lathe(c, [(.1, z + 16.0), (.08, z + 17.4), (.24, z + 17.6), (.24, z + 17.75), (0, z + 18.9)], 8, LEAD, cap=False)
            d = (math.cos(math.radians(135)), math.sin(math.radians(135)))
            hoarding(k, (c[0] + d[0] * t["a"], c[1] + d[1] * t["a"]), (-d[1], d[0]), d, 3.9, 1.7, 16)


# --- dziedziniec, tunele, cysterna -----------------------------------------------------------------------------------
def ground():
    k = Kit("podziemia")
    g = Part()
    g.prism(YARD, -5.2, 0, COBBLE)
    foots = [Void(b.foot, -7, 1) for b in B.values() if b.name not in ("koszary", "czapka")]
    pool = Part()
    pool.lathe((cx, cy), [(1.4, -4.6), (2.42, -4.0), (2.42, -3.5)], 16, RUBBLE)

    def sl(c, n):
        p = c + n * .06
        for v in GROUND_VOIDS:
            if v.has(p, .03):
                return v.slots[1 if n.z > .7 else (2 if n.z < -.7 else 0)]
        if c.z < -3.9 and c.z > -4.7 and n.z > .2:
            return RUBBLE
        return COBBLE if n.z > .7 and c.z > -.1 else None
    gr = carve(g, [f.part for f in foots] + [v.part for v in GROUND_VOIDS] + [pool], sl, grid=True)
    k.p.append(gr)
    k.pane.mesh([(*p, -4.13) for p in ngon((cx, cy), 2.4, 16)], [list(range(16))], WATER)
    k.round.lathe((cx, cy), [(1.25, -.1), (1.22, .78), (1.3, .8), (1.3, .92), (.8, .92), (.8, .8), (.85, .75), (.85, -.1)], 12, ASHLAR, cap=False)
    for i in range(-3, 4):                                        # krata w studni: światło wpada, gracz nie
        s = i * .22
        L = math.sqrt(max(0, .86 ** 2 - s * s))
        k.det.beam((cx - L, cy + s, .5), (cx + L, cy + s, .5), .035, .035, IRON)
        k.det.beam((cx + s, cy - L, .5), (cx + s, cy + L, .5), .035, .035, IRON)
    c = Part(vis=False)
    c.prism(ngon((cx, cy), .9, 8), .45, .55, IRON)
    k.cols.append(c)
    for a in range(4):                                            # filary cysterny
        an_ = math.radians(45 + 90 * a)
        q = (cx + 2.95 * math.cos(an_), cy + 2.95 * math.sin(an_))
        k.round.lathe(q, [(.36, -4), (.36, -3.75), (.25, -3.6), (.24, -1.35), (.42, -.95), (.42, -.45)], 8, RUBBLE)


def yard():
    k = Kit("podworze")
    k.p.append(body(B["koszary"], 0))
    slate_roof(k, ba["x0"], ba["x1"], ba["y0"], ba["y1"], ba["eaves"], ba["ridge"], over=.55, th=.16)
    for q in OPEN:
        if in_poly((q["o"].x, q["o"].y), B["koszary"].foot):
            dress_opening(k, q)
    # mur pruski koszar
    holes = [(-8.0, .85), (-10.8, .6), (-5.4, .6)]
    for y, s in ((ba["y0"], -1), (ba["y1"], 1)):
        yy = y + s * .02
        for z in (.12, 3.3):
            k.det.beam((ba["x0"], yy, z), (ba["x1"], yy, z), .12, .22, BEAM) if z > 1 or s > 0 else [k.det.beam((a, yy, z), (b, yy, z), .12, .22, BEAM) for a, b in ((ba["x0"], -8.7), (-7.3, ba["x1"]))]
        n = 7
        for i in range(n + 1):
            x = ba["x0"] + (ba["x1"] - ba["x0"]) * i / n
            if s < 0 and any(abs(x - h) < w for h, w in holes):
                continue
            k.det.beam((x, yy, .1), (x, yy, 3.3), .2, .12, BEAM, ref=Y)
        for x, e in ((-12.9, 1.2), (-4.1, -1.2)):
            k.det.beam((x, yy, .2), (x + e, yy, 3.2), .15, .1, BEAM, ref=Y)
    ym = (ba["y0"] + ba["y1"]) / 2
    for x, s in ((ba["x0"], -1), (ba["x1"], 1)):
        xx = x + s * .02
        for z, e in ((.12, 0), (3.3, 0), (5.1, 1.35)):
            k.det.beam((xx, ba["y0"] + e, z), (xx, ba["y1"] - e, z), .12, .22, BEAM)
        for y in (ba["y0"] + .1, ym - 1.3, ym, ym + 1.3, ba["y1"] - .1):
            k.det.beam((xx, y, .1), (xx, y, min(bz(y) - .1, 6.7)), .2, .12, BEAM, ref=X)
    chimney(k, -11.6, 15.2, 3.5, 8.2, .9, .7)
    # kuźnia: wiata przy murze
    s = P.SMITHY
    for x in (s["x0"] + .15, (s["x0"] + s["x1"]) / 2, s["x1"] - .15):
        k.wall.beam((x, s["y0"] + .15, 0), (x, s["y0"] + .15, s["eaves"]), .22, .22, BEAM, ref=X)
        k.wall.beam((x, s["y1"] - .15, 0), (x, s["y1"] - .15, s["high"]), .22, .22, BEAM, ref=X)
        k.det.beam((x, s["y0"] - .3, s["eaves"] - .05), (x, s["y1"], s["high"] - .02), .16, .2, BEAM)
    for y, z in ((s["y0"] + .15, s["eaves"] - .12), (s["y1"] - .15, s["high"] - .15)):
        k.det.beam((s["x0"] - .2, y, z), (s["x1"] + .2, y, z), .2, .22, BEAM)
    sl = (s["high"] - s["eaves"]) / (s["y1"] - s["y0"])
    y0, y1 = s["y0"] - .6, s["y1"] + .3
    za, zb = s["eaves"] + .08 - .6 * sl, s["high"] + .08 + .3 * sl
    r = Part(grid=True)
    r.prism(rect(s["x0"] - .4, y0, s["x1"] + .4, y1), [za, za, zb, zb], [za + .14, za + .14, zb + .14, zb + .14], SLATE)
    k.p.append(r)
    k.wall.box(s["x0"], s["y1"] - .3, 0, s["x1"], s["y1"], 2.2, ASHLAR)
    # stajnia wzdłuż muru południowego
    s = P.STABLE
    a, b = Vector((*s["p0"], 0)), Vector((*s["p1"], 0))
    u = (b - a).normalized()
    n = Vector((-u.y, u.x, 0))
    L, D = (b - a).length, s["depth"]
    f = lambda x, y, z=0.0: a + u * x + n * y + Z * z
    fl = lambda q: [(v.x, v.y) for v in q]
    m = 4
    for i in range(m + 1):
        x = .12 + (L - .24) * i / m
        k.wall.beam(f(x, D - .15), f(x, D - .15, s["eaves"]), .22, .22, BEAM, ref=u)
        k.wall.beam(f(x, .15), f(x, .15, s["high"]), .22, .22, BEAM, ref=u)
        k.det.beam(f(x, D + .4, s["eaves"] - .1), f(x, 0, s["high"]), .16, .2, BEAM)
        if 0 < i < m:                                             # przegrody boksów
            k.wall.prism(fl([f(x - .05, .3), f(x + .05, .3), f(x + .05, D - 1.3), f(x - .05, D - 1.3)]), 0, 1.45, OAK)
    for y, z in ((D - .15, s["eaves"] - .1), (.15, s["high"] - .1)):
        k.det.beam(f(-.2, y, z), f(L + .2, y, z), .2, .22, BEAM)
    q = [f(-.4, -.3), f(L + .4, -.3), f(L + .4, D + .7), f(-.4, D + .7)]
    sl = (s["high"] - s["eaves"]) / D
    hi, lo = s["high"] + .08 + .3 * sl, s["eaves"] + .08 - .7 * sl
    r = Part(grid=True)
    r.prism(fl(q), [hi, hi, lo, lo], [hi + .14, hi + .14, lo + .14, lo + .14], SLATE)
    k.p.append(r)
    # daszek studni
    for sx in (-1, 1):
        k.wall.beam((cx + sx * 1.12, cy, .5), (cx + sx * 1.12, cy, 2.7), .16, .16, BEAM, ref=X)
        k.det.prism([(cx - 1.6, cy), (cx + 1.6, cy), (cx + 1.6, cy + sx * 1.15), (cx - 1.6, cy + sx * 1.15)] if sx > 0 else [(cx - 1.6, cy - 1.15), (cx + 1.6, cy - 1.15), (cx + 1.6, cy), (cx - 1.6, cy)],
                    [3.4, 3.4, 2.45, 2.45] if sx > 0 else [2.45, 2.45, 3.4, 3.4], [3.5, 3.5, 2.55, 2.55] if sx > 0 else [2.55, 2.55, 3.5, 3.5], SLATE)
    k.det.beam((cx - 1.35, cy, 2.62), (cx + 1.35, cy, 2.62), .16, .16, BEAM)
    k.round.lathe((cx, cy), [(.02, .95), (.02, 2.6)], 5, OAK, cap=False)
    k.det.beam((cx - .8, cy, 2.05), (cx + .8, cy, 2.05), .2, .2, OAK)


# --- skrzydła drzwi, brona, tajne płyty ------------------------------------------------------------------------------
LEAVES = {}


def leaf_mesh(prof, x0, x1, iron, th=.075):
    """Skrzydło z desek w obrysie łuku, od x0 do x1 (układ otworu); zawias w x0 na osi z."""
    p = Part(col=True)
    pts = [(min(max(a, min(x0, x1)), max(x0, x1)), b) for a, b in prof]
    lo, hi = min(x0, x1), max(x0, x1)
    top = lambda x: next((prof[i][1] + (prof[i + 1][1] - prof[i][1]) * (x - prof[i][0]) / (prof[i + 1][0] - prof[i][0])
                          for i in range(2, len(prof) - 1) if prof[i + 1][0] <= x <= prof[i][0] and prof[i][0] != prof[i + 1][0]), min(q[1] for q in prof[2:]))
    n = max(3, round((hi - lo) / .2))
    e = .012
    for i in range(n):
        a, b = lo + (hi - lo) * i / n + .004, lo + (hi - lo) * (i + 1) / n - .004
        t = th / 2 - (.006 if i % 2 else 0)
        p.extrude([(a, e), (b, e), (b, top(b) - e), ((a + b) / 2, top((a + b) / 2) - e), (a, top(a) - e)], (-x0, t, 0), X, -Y * 2 * t, OAK)
    h = max(q[1] for q in prof)
    spring = min(q[1] for q in prof[2:])
    det = Part(col=False)
    for z in ([.28, spring * .52, spring - .12] if h > 2 else [.25, spring - .15]):
        for s in (-1, 1):
            det.box(lo - x0 + .02, s * th / 2, z - .04, hi - x0 - (.06 if not iron else .02), s * (th / 2 + .014), z + .04, IRON)
    if iron:
        for z in [.12 + .24 * i for i in range(int(spring / .24))]:
            for i in range(3):
                x = lo + (hi - lo) * (i + .5) / 3 - x0
                for s in (-1, 1):
                    det.box(x - .018, s * th / 2, z - .018, x + .018, s * (th / 2 + .02), z + .018, IRON)
    xr = (hi - .12 if x0 <= lo + 1e-6 else lo + .12) - x0
    for s in (-1, 1):
        det.box(xr - .035, s * th / 2, 1.0, xr + .035, s * (th / 2 + .02), 1.2, IRON)
        det.lathe((xr, s * (th / 2 + .045)), [(.02, .93), (.055, .96), (.055, .99), (.02, 1.02)], 8, IRON)
    return [p, det]


def leaves():
    out = []
    for q in OPEN:
        if q["kind"] == "okno":
            continue
        kind, w, h, prof, u, d = q["leaf"], q["w"], q["h"], q["prof"], q["u"], q["d"]
        mid = q["o"] + d * ((q["b"] - q["a"]) / 2)
        yaw = math.degrees(math.atan2(u.y, u.x))
        e = dict(id=q["id"], rodzaj=kind, sekret=q["secret"], szer=w, wys=h, yaw=round(yaw, 3), srodek=[round(v, 4) for v in mid], os=[round(d.x, 5), round(d.y, 5)], a=round(q["a"], 3), b=round(q["b"], 3), wezly=[])

        def put(name, parts, pos):
            LEAVES[name] = parts
            e["wezly"].append(dict(nazwa=name, poz=[round(v, 4) for v in pos]))
        nm = "skrzydlo_" + q["id"]
        if kind in ("drzwi", "okucie"):
            put(nm, leaf_mesh(prof, -w / 2 + .01, w / 2 - .01, kind == "okucie"), mid - u * (w / 2 - .01))
        elif kind == "dwuskrzydlowe":
            m2 = q["o"] + d * (q["b"] - .45) if q["id"] == "brama_dziedziniec" else mid
            put(nm + "_L", leaf_mesh(prof, -w / 2 + .01, -.006, True, .1), m2 - u * (w / 2 - .01))
            put(nm + "_P", leaf_mesh(prof, w / 2 - .01, .006, True, .1), m2 + u * (w / 2 - .01))
        elif kind == "krata":
            p = Part()
            n = round(w / .135)
            top = lambda x: h if q["rise"] == 0 else next((prof[i][1] + (prof[i + 1][1] - prof[i][1]) * (x - prof[i][0]) / (prof[i + 1][0] - prof[i][0])
                                                           for i in range(2, len(prof) - 1) if prof[i + 1][0] <= x <= prof[i][0] and prof[i][0] != prof[i + 1][0]), h - q["rise"])
            det = Part(col=False)
            for i in range(n + 1):
                x = -w / 2 + .03 + (w - .06) * i / n
                det.beam((x + w / 2, 0, .03), (x + w / 2, 0, top(x) - .03), .034 if 0 < i < n else .05, .034 if 0 < i < n else .05, IRON, ref=(1, 1, 0))
            for z in (.08, 1.05, h - q["rise"] - .08):
                det.beam((.03, 0, z), (w - .03, 0, z), .05, .03, IRON)
            det.box(w - .2, -.05, .95, w - .04, .05, 1.17, IRON)
            c = Part(vis=False)
            c.box(.02, -.035, .02, w - .02, .035, h - .05, IRON)
            put(nm, [det, c], mid - u * (w / 2))
        elif kind == "brona":
            det = Part(col=False)
            for i in range(13):
                y = -2.16 + 4.32 * i / 12
                det.beam((y, 0, .18), (y, 0, 5.1), .08, .08, OAK, ref=X)
                det.lathe((y, 0), [(0, 0), (.055, .2), (.055, .3)], 4, IRON)
            for i in range(12):
                z = .4 + i * .4
                det.beam((-2.2, .05, z), (2.2, .05, z), .04, .09, IRON)
            c = Part(vis=False)
            c.box(-2.2, -.08, 0, 2.2, .08, 5.1, IRON)
            put(nm, [det, c], Vector((33.92, -4.4, 0)))
        elif kind == "sciana":
            # płyta muru zlicowana z pokojem, z którego się ją otwiera; chowa się w fundament
            p = Part(grid=False)
            s = RUBBLE if q["o"].z < -.5 else INNER
            p.box(-w / 2 - .0, -.16, 0, w / 2, .16, h, s)
            put(nm, [p], mid)
        out.append(e)
    return out


# --- całość ----------------------------------------------------------------------------------------------------------
def damp(c):
    """Wilgoć przy ziemi na zewnątrz: ciemniej i zieleniej."""
    if c.z < -.3 or c.z > 1.6 or any(v.has(c, .1) for v in VOIDS if v.name != "przejazd"):
        return (1, 1, 1)
    k = 1 - max(0, min(1, c.z / 1.5))
    return (1 - .30 * k, 1 - .20 * k, 1 - .34 * k)


def main():
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o, do_unlink=True)
    for f in (walls, gate, palas, donjon, towers, ground, yard):
        f()
        log("gotowe", f.__name__)
    doors = leaves()
    meshes, stats = {}, {}
    for n, parts in ZONES.items():
        meshes[n] = build_mesh("Zamek_" + n, parts, cull)
        log("siatka", n, sum(len(p.vertices) - 2 for p in meshes[n].polygons))
    lm = {n: build_mesh(n, parts) for n, parts in LEAVES.items()}
    if not NO_AO:
        shade(list(meshes.values()), damp=damp)
        log("okluzja")
        shade(list(lm.values()), reach=.5, workers=1)
    tris = lambda me: sum(len(p.vertices) - 2 for p in me.polygons)
    for n, parts in ZONES.items():
        c = col_mesh("zderzenia", parts)
        export(os.path.join(OUT, "castle_%s.glb" % n), [("Zamek_" + n, meshes[n], (0, 0, 0)), ("Zderzenia_%s-colonly" % n, c, (0, 0, 0))])
        stats[n] = [tris(meshes[n]), tris(c)]
    items = []
    x = 0
    for n, parts in LEAVES.items():
        items.append((n, lm[n], (0, 0, 0)))
    export(os.path.join(OUT, "castle_doors.glb"), items)
    stats["doors"] = [sum(tris(m) for m in lm.values()), 0]
    t = dict(opis="Zawiasy i skrzydła zamku z generate_castle.py; układ Blendera (Godot = x, z, -y).", drzwi=doors, trojkaty=stats,
             witraze=[], pochodnie=[])
    path = os.path.join(HERE, "..", "..", "data", "world", "castle_build.json")
    if "--podglad" not in argv:
        json.dump(t, open(path, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    log("RAZEM trójkątów", sum(v[0] for v in stats.values()), "zderzenia", sum(v[1] for v in stats.values()), stats)


main()
