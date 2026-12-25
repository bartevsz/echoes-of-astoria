"""Podejście do zamku na world_map: przedmurze ze schodami przy moście zamkowym i mostek przez rzekę od strony wiatraka.

Uruchomienie: nice -n 15 blender -b --factory-startup -P assets/blender/generate_castle_approach.py -- [--bez-okluzji]
Wynik: assets/models/castle_approach/castle_approach.glb. Układ zamku (x wschód, y północ, z góra; Godot = (x, z, -y)),
wysokości względem dziedzińca. Miejsce zamku i końce mostka: scripts/world/castle_grounds.gd (PLACE_*).
"""
import math
import os
import random
import sys

import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
from castle_kit import *  # noqa: E402,F403

NO_AO = "--bez-okluzji" in sys.argv
OUT = os.path.join(HERE, "..", "models", "castle_approach", "castle_approach.glb")
rnd = random.Random(77)
Z = Vector((0, 0, 1))
wall = Part(grid=True, rough=.03)      # mur
det = Part()                           # drobne elementy bez zderzeń
det.col = False
col = Part(vis=False)
rails = []

# --- przedmurze -------------------------------------------------------------------------------------------------------
X0, X1, Y0, Y1 = 48.9, 52.7, -7.0, -2.0            # taras: równo z jezdnią mostu
BASE = -5.0
floor = Part(grid=True, rough=.02)
floor.box(X0, Y0, BASE, X1, Y1, 0.0, ASHLAR, COBBLE)
# schody w dół ku rzece
STEPS, RISE, RUN = 8, .19, .31
SX0, SX1 = 49.25, 52.35
for i in range(STEPS):
    y = Y1 + i * RUN
    floor.box(SX0, y - .02, BASE, SX1, y + RUN, -RISE * i - .06, ASHLAR, FLAG)
yb = Y1 + STEPS * RUN
col.extrude([(0, 0), (STEPS * RUN, -STEPS * RISE), (STEPS * RUN + 1.0, -STEPS * RISE - .5), (0, BASE)], (SX0, Y1, .0), Vector((0, 1, 0)), Vector((SX1 - SX0, 0, 0)), COBBLE)
# policzki schodów i murki tarasu
for x0, x1 in ((SX0 - .35, SX0), (SX1, SX1 + .35)):
    wall.extrude([(-.1, BASE), (STEPS * RUN + .1, BASE), (STEPS * RUN + .1, -STEPS * RISE + .55), (0, .85), (-.1, .85)], (x0, Y1, 0), Vector((0, 1, 0)), Vector((x1 - x0, 0, 0)), ASHLAR)
    det.extrude([(0, .85), (STEPS * RUN + .14, -STEPS * RISE + .53), (STEPS * RUN + .14, -STEPS * RISE + .66), (0, 1.0)], (x0 - .05, Y1, 0), Vector((0, 1, 0)), Vector((x1 - x0 + .1, 0, 0)), INNER)
wall.box(X1 - .38, Y0, -.3, X1, Y1 + .1, .85, ASHLAR)
det.box(X1 - .45, Y0 - .03, .85, X1 + .07, Y1 + .1, 1.0, INNER)


def pillar(x, y, base, h, w=.42):
    wall.box(x - w, y - w, base, x + w, y + w, h, ASHLAR)
    det.box(x - w - .08, y - w - .08, h - .16, x + w + .08, y + w + .08, h, INNER)


pillar(X1 - .05, Y1 + .08, BASE, 1.3, .3)
pillar(X0 - .02, Y1 + .1, BASE, 1.3)
pillar(X1 - .2, Y0 + .1, BASE, 1.3)
for x in (SX0 - .175, SX1 + .175):
    wall.box(x - .27, yb - .1, BASE, x + .27, yb + .44, -STEPS * RISE + .85, ASHLAR)
    det.lathe((x, yb + .17), [(.36, -STEPS * RISE + .85), (.36, -STEPS * RISE + .95), (0, -STEPS * RISE + 1.25)], 4, ASHLAR, cap=False, off=math.pi / 4)

# --- mostek przez rzekę ----------------------------------------------------------------------------------------------
A, B = Vector((60.51, 14.69, -1.05)), Vector((51.30, 1.60, -1.66))
L = (B - A).to_2d().length
D = Vector(((B - A).x / L, (B - A).y / L, 0))
S = Vector((-D.y, D.x, 0))
HW = 1.25


def deck(t):
    return A.z + (B.z - A.z) * t / L + .5 * math.sin(math.pi * max(0, min(1, t / L)))


def at(t, s, z):
    p = Vector((A.x, A.y, 0)) + D * t + S * s
    return Vector((p.x, p.y, z))


def block(part, t0, t1, w, z0, z1, slot, top=None):
    """Bryła w osi mostka; z1 = (wysokość przy t0, przy t1)."""
    za, zb = z1 if isinstance(z1, tuple) else (z1, z1)
    q = [at(t0, -w, 0), at(t1, -w, 0), at(t1, w, 0), at(t0, w, 0)]
    order = [(p.x, p.y) for p in q]
    hi = [za, zb, zb, za]
    if area(order) < 0:
        order.reverse()
        hi.reverse()
    part.prism(order, z0, hi, slot, top)


# przyczółki z łagodnym najazdem schodzącym pod ziemię
block(wall, -1.6, 0, HW + .2, -5.6, (A.z - .5, A.z - .02), ASHLAR, COBBLE)
block(wall, 0, .85, HW + .2, -6.4, (A.z - .02, deck(.85) - .01), ASHLAR, COBBLE)
block(wall, L, L + 1.5, HW + .2, -5.6, (B.z - .02, B.z - .42), ASHLAR, COBBLE)
block(wall, L - .85, L, HW + .2, -6.4, (deck(L - .85) - .01, B.z - .02), ASHLAR, COBBLE)
# dwa filary w nurcie, z izbicami
for t in (5.6, 10.6):
    top = deck(t) - .42
    q = [at(t - .55, -HW, 0), at(t + .55, -HW, 0), at(t + .55, HW, 0), at(t, HW + .75, 0), at(t - .55, HW, 0)]
    q.insert(0, at(t, -HW - .75, 0))
    wall.prism([(p.x, p.y) for p in q], -6.6, top - .2, ASHLAR)
    q = [at(t - .68, -HW - .08, 0), at(t + .68, -HW - .08, 0), at(t + .68, HW + .08, 0), at(t - .68, HW + .08, 0)]
    det.prism([(p.x, p.y) for p in q], top - .22, top, INNER)
# belki, deski, poręcz
N = 14
T0, T1 = .85, L - .85
ts = [T0 + (T1 - T0) * i / N for i in range(N + 1)]
wood = Part()
wood.col = False
for a, b in zip(ts, ts[1:]):
    for s in (-.95, 0, .95):
        wood.beam(at(a - .02, s, deck(a) - .25), at(b + .02, s, deck(b) - .25), .22, .30, BEAM)
    col_z = (deck(a) + .0, deck(b) + .0)
    block(col, a, b, HW, min(col_z) - .4, col_z, PLANKS)
planks = Part()
planks.col = False
m = int((T1 - T0) / .27)
for i in range(m):
    a = T0 + (T1 - T0) * i / m
    b = T0 + (T1 - T0) * (i + 1) / m - .018
    w = HW + rnd.uniform(-.02, .07)
    dz = rnd.uniform(-.008, .008)
    za, zb = deck(a) + dz, deck(b) + dz
    q = [at(a, -w, 0), at(b, -w, 0), at(b, w, 0), at(a, w, 0)]
    order = [(p.x, p.y) for p in q]
    hi, lo = [za, zb, zb, za], [za - .07, zb - .07, zb - .07, za - .07]
    if area(order) < 0:
        order.reverse(); hi.reverse(); lo.reverse()
    planks.prism(order, lo, hi, PLANKS)
rail_col = []
for s in (-1, 1):
    pts = [at(t, s * (HW - .06), deck(t) - .02) for t in ts[::2]]
    railing(det, rail_col, pts, BEAM, 1.0, 1.3)
    for t in (-.1, L + .1):                         # kamienne słupki na końcach
        z = deck(t)
        c = at(t + (.35 if t < 1 else -.35), s * (HW + .1), 0)
        wall.box(c.x - .26, c.y - .26, -5.5, c.x + .26, c.y + .26, z + 1.1, ASHLAR)
        det.lathe((c.x, c.y), [(.35, z + 1.1), (.35, z + 1.2), (0, z + 1.5)], 4, ASHLAR, cap=False, off=math.pi / 4)

for o in list(bpy.data.objects):
    bpy.data.objects.remove(o, do_unlink=True)
parts = [floor, wall, det, wood, planks]
me = build_mesh("Podejscie", parts)
if not NO_AO:
    shade([me], workers=4)
steps_col = Part(vis=False)                        # taras bez stopni: po schodach idzie się po pochylni
steps_col.box(X0, Y0, BASE, X1, Y1, 0.0, ASHLAR)
c = col_mesh("zderzenia", [wall, steps_col, col] + rail_col)
export(OUT, [("Podejscie", me, (0, 0, 0)), ("Zderzenia_podejscie-colonly", c, (0, 0, 0))])
print("trójkąty", sum(len(p.vertices) - 2 for p in me.polygons), "zderzenia", len(c.polygons), "długość mostka %.1f" % L)
