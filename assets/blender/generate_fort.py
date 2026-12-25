"""Opuszczony fort, posterunki po strażach i wejście do jaskini ghuli (world_map), rysowane od nowa; sloty M_* =
materials/buildings/, M_Rock = assets/models/rocks/rock_material.tres (scripts/world/village_dress.gd).
Uruchomienie: nice -n 15 blender -b --factory-startup -P assets/blender/generate_fort.py
Układ: Z góra, przód = -Y (Godot +Z). Fundamenty sięgają 1,6 m pod grunt (teren zostaje bez zmian)."""
import math
import os

from mathutils import noise

HERE = os.path.dirname(os.path.abspath(__file__))
_src = open(os.path.join(HERE, "generate_farm_props.py"), encoding="utf-8").read()
exec(_src[:_src.index("\ndef fence():")])

OUT = os.path.abspath(os.path.join(HERE, "..", "models", "fort"))
os.makedirs(OUT, exist_ok=True)
rnd.seed(1409)
for _n in ["M_Wall_Brick", "M_Timber_Charred", "M_Wattle", "M_Rock"]:
    COLORS[_n] = ((0.36, 0.35, 0.32), 0)
STONE, BASE, TIMBER, DOOR = "M_Wall_Fieldstone", "M_Foundation", "M_Timber_Charred", "M_Door_Oak"


def courses(p, x0, x1, top_fn, thick=0.85, y=0.0):
    """Mur z bloków od -0,1 do poszarpanej korony top_fn(x)."""
    z = 0.0
    row = 0
    while z < 4.2:
        h = rnd.uniform(0.3, 0.38)
        x = x0 - (0.25 if row % 2 else 0.0)
        while x < x1 - 0.05:
            w = rnd.uniform(0.55, 0.85)
            a, b = max(x, x0), min(x + w, x1)
            x += w
            if b - a < 0.18 or z + h * 0.5 > top_fn((a + b) / 2):
                continue
            p.box(((a + b) / 2, y + rnd.uniform(-0.025, 0.025), z + h / 2), (b - a - 0.025, thick + rnd.uniform(-0.05, 0.05), h - 0.02),
                  STONE if rnd.random() < 0.85 else BASE, jit=0.028)
        z += h
        row += 1


def rubble(p, c, r, n, m=STONE):
    for _ in range(n):
        a, d = rnd.uniform(0, math.tau), r * math.sqrt(rnd.random())
        s = rnd.uniform(0.18, 0.5)
        rot = Matrix.Rotation(rnd.uniform(0, 3), 3, "Z") @ Matrix.Rotation(rnd.uniform(-0.6, 0.6), 3, "X")
        p.box((c[0] + math.cos(a) * d, c[1] + math.sin(a) * d, c[2] + s * 0.2), (s, s * rnd.uniform(0.6, 1.1), s * 0.55), m, rot, 0.04)


def plinth(p, x0, x1, thick=1.0, y=0.0):
    p.box(((x0 + x1) / 2, y, -0.75), (x1 - x0, thick, 1.7), BASE, jit=0.02)


def wall(name, kind):
    p = Part()
    plinth(p, -2.0, 2.0)
    if kind == "full":
        top = lambda x: 3.1 + 0.25 * math.sin(x * 3.1) + (0.45 if int((x + 2) / 0.66) % 2 == 0 else 0.0)
        cols = [((0, 0, 0.9), (4.0, 0.9, 3.8))]
    elif kind == "ragged":
        top = lambda x: 2.1 + 0.8 * noise.noise(Vector((x * 1.3, 0.4, 0))) + 0.25 * x
        cols = [((0, 0, 0.4), (4.0, 0.9, 2.8))]
    else:   # wyłom: kikuty po bokach, gruz w środku
        top = lambda x: 0.25 + max(0.0, abs(x) - 0.8) * 1.5 + 0.2 * noise.noise(Vector((x * 2.0, 0, 0)))
        cols = [((-1.6, 0, 0.3), (0.8, 0.9, 2.4)), ((1.6, 0, 0.3), (0.8, 0.9, 2.4))]
    courses(p, -2.0, 2.0, top)
    rubble(p, (0, -0.8, 0), 1.3, 8 if kind == "full" else 18)
    rubble(p, (0, 0.8, 0), 1.2, 5)
    export(name, p, cols, 0.02)


def gate():
    p = Part()
    for s in (-1, 1):
        plinth(p, s * 1.6 - 0.55, s * 1.6 + 0.55, 1.3)
        courses(p, s * 1.6 - 0.55, s * 1.6 + 0.55, lambda x: 3.9 if x < 1.9 else 3.2, 1.2)
    n = 9
    for i in range(n):                                   # łuk z klińców, zwornik wypadł
        if i == 6:
            continue
        a = math.pi * (i + 0.5) / n
        rot = Matrix.Rotation(-a + math.pi / 2, 3, "Y")
        p.box((-math.cos(a) * 1.3, 0, 2.7 + math.sin(a) * 1.05), (0.46, 1.05, 0.42), BASE, rot, 0.02)
    rubble(p, (0.9, -1.1, 0), 0.8, 7, BASE)
    rot = Matrix.Rotation(1.15, 3, "Z")                  # wyłamane skrzydło bramy
    for k in range(5):
        p.box(Vector((-1.05, -0.2, 1.15)) + rot @ Vector((k * 0.21, 0, rnd.uniform(-0.1, 0.0))), (0.2, 0.09, 2.2 - k * 0.12), DOOR, rot, 0.012)
    for z in (0.5, 1.7):
        p.box(Vector((-1.05, -0.2, z)) + rot @ Vector((0.45, -0.06, 0)), (1.05, 0.04, 0.09), TIMBER, rot)
    export("fort_gate", p, [((-1.6, 0, 1.2), (1.1, 1.2, 4.4)), ((1.6, 0, 1.2), (1.1, 1.2, 4.4))], 0.02)


def tower():
    """Zawalona wieża: okrągły pierścień z wyrwą od przodu."""
    p = Part()
    n, r = 18, 2.4
    cols = []
    tops = []
    for i in range(n):
        a = i * math.tau / n
        d = abs(math.atan2(math.sin(a + math.pi / 2), math.cos(a + math.pi / 2)))  # kąt od frontu (-Y)
        tops.append(0.15 if d < 0.55 else min(7.0, 0.8 + d * 2.1) + 0.6 * noise.noise(Vector((a * 3.0, 0, 0))))
    for i in range(n):
        a = i * math.tau / n
        rot = Matrix.Rotation(a + math.pi / 2, 3, "Z")
        c = Vector((math.cos(a) * r, math.sin(a) * r, 0))
        z = 0.0
        row = 0
        while z + 0.18 < tops[i]:
            off = rot @ Vector((0.2 if row % 2 else -0.05, 0, 0))
            p.box(c + off + Vector((0, 0, z + 0.19)), (r * math.tau / n + 0.04, 0.7 + rnd.uniform(-0.04, 0.04), 0.36), STONE if rnd.random() < 0.85 else BASE, rot, 0.028)
            z += 0.38
            row += 1
        p.box(c + Vector((0, 0, -0.75)), (r * math.tau / n + 0.1, 0.9, 1.7), BASE, rot, 0.02)
        if tops[i] > 1.0:
            cols.append(((c.x, c.y, min(tops[i], 3.0) / 2 - 0.3), (0.95, 0.95, min(tops[i], 3.0) + 0.6)))
    for i in range(5):                                   # belki stropu
        x = -1.4 + i * 0.7
        p.beam((x, 1.7, 3.3), (x + rnd.uniform(-0.3, 0.3), -rnd.uniform(0.0, 1.2), rnd.uniform(1.4, 2.8)), 0.17, 0.2, TIMBER)
    rubble(p, (0, -2.9, 0), 1.6, 30)
    rubble(p, (0.3, 0.2, 0), 1.3, 14)
    export("fort_tower", p, cols, 0.018)


def rubble_pile():
    p = Part()
    rubble(p, (0, 0, 0), 1.1, 26)
    p.beam((-1.1, 0.3, 0.1), (0.8, -0.2, 0.7), 0.16, 0.18, TIMBER)
    export("rubble", p, [((0, 0, 0.1), (1.5, 1.5, 0.7))], 0.02)


def camp():
    """Ślady obozu: krąg ogniska, kłody do siedzenia, legowiska, skrzynia i worki."""
    p = Part()
    for i in range(11):
        a = i * math.tau / 11
        p.box((math.cos(a) * 0.62, math.sin(a) * 0.62, 0.08), (0.24, 0.2, 0.17), STONE, Matrix.Rotation(a, 3, "Z"), 0.035)
    for i in range(5):
        a = i * math.tau / 5 + 0.3
        p.cone((math.cos(a) * 0.5, math.sin(a) * 0.5, 0.06), (-math.cos(a) * 0.06, -math.sin(a) * 0.06, 0.22), 0.07, 0.05, 6, TIMBER)
    for y in (-1.7, 1.7):
        p.cone((-0.9, y, 0.17), (0.9, y * 0.9, 0.17), 0.18, 0.17, 7, DOOR)
    for x in (-2.3, 2.3):
        p.box((x, 0.2, 0.06), (0.85, 1.9, 0.1), "M_Wattle", jit=0.03)
        p.cone((x - 0.35, 1.0, 0.16), (x + 0.35, 1.0, 0.16), 0.13, 0.13, 7, "M_Roof_Thatch")
    p.box((1.9, -1.6, 0.27), (0.8, 0.55, 0.55), DOOR, Matrix.Rotation(0.4, 3, "Z"), 0.01)
    p.box((1.9, -1.6, 0.58), (0.86, 0.6, 0.08), TIMBER, Matrix.Rotation(0.4, 3, "Z"))
    for x, y in ((-1.8, -1.7), (-2.25, -1.45)):
        p.cone((x, y, 0.0), (x, y, 0.34), 0.25, 0.27, 7, "M_Roof_Thatch")
        p.cone((x, y, 0.34), (x, y, 0.55), 0.27, 0.07, 7, "M_Roof_Thatch")
    export("camp", p, [((1.9, -1.6, 0.3), (0.85, 0.7, 0.6))], 0.012)


def post_ruin():
    """Opuszczony posterunek: przewrócone koły, zerwana chorągiew, rozbita skrzynia."""
    p = Part()
    p.cone((0, 0, -0.4), (0.12, 0, 2.6), 0.09, 0.07, 6, TIMBER)
    p.beam((-0.35, 0, 2.45), (0.6, 0, 2.4), 0.07, 0.07, TIMBER)
    for i in range(4):
        x = 0.0 + i * 0.14
        p.box((x, -0.02, 2.0 - i * 0.04), (0.135, 0.02, 0.75 - i * 0.13 + rnd.uniform(-0.08, 0.08)), "M_Wall_Brick", jit=0.02)
    for a, x in ((0.5, -1.1), (-0.9, 1.0), (2.1, 0.3)):
        d = Vector((math.cos(a), math.sin(a), 0)) * 0.65
        c = Vector((x, -0.8, 0.08))
        p.cone(c - d, c + d, 0.075, 0.03, 6, DOOR)
    for i in range(6):
        p.box((-1.0 + rnd.uniform(-0.4, 0.4), 0.6 + rnd.uniform(-0.4, 0.4), 0.05 + i * 0.015), (0.7, 0.13, 0.05), DOOR, Matrix.Rotation(rnd.uniform(0, 3), 3, "Z"), 0.01)
    export("post_ruin", p, [((0.05, 0, 0.9), (0.22, 0.22, 2.2))], 0.01)


def boulder(p, c, s, squash=(1, 1, 1)):
    tmp = bmesh.new()
    bmesh.ops.create_icosphere(tmp, subdivisions=3, radius=1.0)
    off = Vector((rnd.uniform(0, 40), rnd.uniform(0, 40), rnd.uniform(0, 40)))
    verts = []
    tmp.verts.ensure_lookup_table()
    for v in tmp.verts:
        k = 1.0 + 0.32 * noise.noise(v.co * 1.7 + off) + 0.12 * noise.noise(v.co * 4.3 + off)
        q = v.co * k
        verts.append((c[0] + q.x * s * squash[0], c[1] + q.y * s * squash[1], c[2] + q.z * s * squash[2]))
    faces = [[v.index for v in f.verts] for f in tmp.faces]
    tmp.free()
    p.solid(verts, faces, "M_Rock")


def cave_entrance():
    """Wylot w zboczu: łuk z głazów, ciemna nisza w głębi (+Y), stemple. Otwór ok. 2,6 x 2,8 m od frontu (-Y)."""
    p = Part()
    for s in (-1, 1):
        boulder(p, (s * 2.45, 0.6, 0.5), 1.35, (0.85, 1.2, 1.25))
        boulder(p, (s * 2.25, 0.9, 2.3), 1.1, (0.9, 1.2, 1.0))
        boulder(p, (s * 3.6, 1.2, 0.1), 1.2, (1.0, 1.1, 0.8))
        boulder(p, (s * 2.2, 2.6, 1.4), 1.6, (1.0, 1.2, 1.2))
    boulder(p, (-0.8, 1.1, 3.75), 1.25, (1.35, 1.25, 0.72))
    boulder(p, (1.1, 1.2, 3.65), 1.15, (1.25, 1.2, 0.75))
    boulder(p, (0.0, 3.3, 2.9), 2.1, (1.3, 1.0, 0.9))
    boulder(p, (0.0, 4.3, 0.8), 2.2, (1.2, 0.8, 1.1))
    for i in range(14):
        x = rnd.choice((-1, 1)) * rnd.uniform(1.7, 4.0)
        boulder(p, (x, rnd.uniform(-1.2, 0.6), 0.0), rnd.uniform(0.14, 0.36))
    for x in (-1.32, 1.32):
        p.box((x, 0.15, 1.2), (0.22, 0.22, 2.8), TIMBER, jit=0.02)
    p.beam((-1.6, 0.15, 2.7), (1.6, 0.15, 2.62), 0.24, 0.24, TIMBER)
    p.box((0, 2.35, 1.3), (3.0, 0.1, 3.0), "crow")
    export("cave_entrance", p, [((-2.6, 1.4, 1.2), (2.3, 3.2, 3.4)), ((2.6, 1.4, 1.2), (2.3, 3.2, 3.4)), ((0, 3.2, 1.2), (3.2, 1.6, 3.4)),
                                ((0, 1.4, 3.7), (3.0, 2.4, 1.2))], 0.0)


wall("wall_full", "full")
wall("wall_ragged", "ragged")
wall("wall_breach", "breach")
gate()
tower()
rubble_pile()
camp()
post_ruin()
cave_entrance()
