"""Domy i sprzęty wioski przy Zagrodzie (world_map), rysowane od nowa; sloty M_* = biblioteka materials/buildings/
(podmienia je w Godocie scripts/world/village_dress.gd). Low poly, gładkie cieniowanie, bryły z fazami.

Uruchomienie: nice -n 15 blender -b --factory-startup -P assets/blender/generate_village.py
Narzędzia siatki (Part, box_uv, fazy, export) pochodzą z generate_farm_props.py. Układ: Z góra, przód = -Y (Godot +Z).
Podmurówki sięgają 1,3 m pod grunt, więc domy stoją też na łagodnym stoku bez zmiany terenu.
"""
import math
import os

HERE = os.path.dirname(os.path.abspath(__file__))
_src = open(os.path.join(HERE, "generate_farm_props.py"), encoding="utf-8").read()
exec(_src[:_src.index("\ndef fence():")])

OUT = os.path.abspath(os.path.join(HERE, "..", "models", "village"))
os.makedirs(OUT, exist_ok=True)
rnd.seed(6222)
for _n in ["M_Wall_CrumblingPlaster", "M_Wall_Brick", "M_Roof_Slate", "M_Wattle", "M_Timber_Charred", "M_Window_Leaded"]:
    COLORS[_n] = ((0.45, 0.40, 0.33), 0)

TIMBER, STONE, BASE, DOOR = "M_Timber_Charred", "M_Wall_Fieldstone", "M_Foundation", "M_Door_Oak"


def roof(p, w, d, z0, ridge, m, courses, over=0.45):
    """Dwie połacie z pasami dachówki / strzechy; kalenica wzdłuż X."""
    for s in (-1, 1):
        eave_y = s * (d / 2 + over)
        eave_z = z0 - over * (ridge - z0) / (d / 2)
        top = Vector((0, 0, ridge + 0.05))
        bot = Vector((0, eave_y, eave_z))
        slope = bot - top
        nrm = Vector((0, s * (ridge - z0), d / 2)).normalized()
        for k in range(courses):
            a = top + slope * (k / courses)
            b = top + slope * min((k + 1.18) / courses, 1.0)
            n_seg = 5
            sw = (w + 2 * over) / n_seg
            for i in range(n_seg):
                x = -w / 2 - over + sw * (i + 0.5)
                lift = nrm * (0.07 + rnd.uniform(-0.012, 0.018))
                sag = Vector((0, 0, -0.05 * (1 - abs(x) / (w / 2 + over)) ))
                p.beam(Vector((x, a.y, a.z)) + nrm * 0.05 + sag, Vector((x, b.y, b.z)) + lift + sag, sw * 0.985, 0.075, m)
        for x in (-w / 2 - over + 0.06, w / 2 + over - 0.06):   # wiatrownice
            p.beam((x, 0, ridge + 0.12), (x, eave_y, eave_z + 0.1), 0.1, 0.14, TIMBER)
    p.cone((-w / 2 - over, 0, ridge + 0.13), (w / 2 + over, 0, ridge + 0.13), 0.13, 0.13, 6, m)


def gable(p, w, d, z0, ridge, m):
    for x in (-w / 2, w / 2 - 0.16):
        p.prism([(x, -d / 2, z0), (x, d / 2, z0), (x, 0, ridge - 0.04)], (0.16, 0, 0), m)


def window(p, x, y, z, s=0.62, side=False):
    """Okno z ramą, krzyżem, parapetem i okiennicami na ścianie frontowej / tylnej (side=False) albo szczytowej."""
    def b(c, size, m, jit=0.0):
        if side:
            p.box((y, x + c[0], z + c[1]), (size[1], size[0], size[2]), m, jit=jit)
        else:
            p.box((x + c[0], y, z + c[1]), size, m, jit=jit)
    b((0, 0), (s, 0.05, s), "M_Window_Glass")
    for dx in (-s / 2, s / 2):
        b((dx, 0), (0.09, 0.13, s + 0.14), TIMBER)
    for dz in (-s / 2, s / 2):
        b((0, dz), (s + 0.14, 0.13, 0.09), TIMBER)
    b((0, 0), (0.04, 0.09, s), TIMBER)
    b((0, 0), (s, 0.09, 0.04), TIMBER)
    b((0, -s / 2 - 0.1), (s + 0.28, 0.24, 0.08), BASE, 0.008)
    for dx in (-s / 2 - 0.24, s / 2 + 0.24):
        for k in (-1, 0, 1):
            b((dx + k * 0.1, 0), (0.09, 0.08, s + 0.06), DOOR, 0.006)
        for dz in (-s / 3, s / 3):
            b((dx, dz), (0.32, 0.11, 0.05), TIMBER)


def door(p, x, y, z):
    for k in range(4):
        p.box((x - 0.36 + k * 0.24, y - 0.01, z + 0.96), (0.232, 0.08, 1.92), DOOR, jit=0.004)
    for dx in (-0.55, 0.55):
        p.box((x + dx, y - 0.02, z + 1.02), (0.14, 0.16, 2.12), TIMBER, jit=0.008)
    p.box((x, y - 0.02, z + 2.04), (1.34, 0.18, 0.18), TIMBER, jit=0.008)
    for dz in (0.35, 1.55):
        p.box((x - 0.1, y - 0.07, z + dz), (0.62, 0.035, 0.07), TIMBER)
    p.cone((x + 0.3, y - 0.08, z + 0.98), (x + 0.3, y - 0.13, z + 0.98), 0.045, 0.035, 6, TIMBER)
    for i, (dy, hh) in enumerate(((0.42, 0.34), (0.82, 0.18))):
        p.box((x, y - dy, z - 0.34 + hh / 2), (1.5 - 0.2 * i, 0.42, hh), BASE, jit=0.025)


def frame(p, w, d, z0, z1, braces=True):
    """Szkielet: słupy narożne i pośrednie, oczep, podwalina, zastrzały."""
    for y in (-d / 2 - 0.02, d / 2 + 0.02):
        for x in (-w / 2, -w / 6, w / 6, w / 2):
            p.box((x, y, (z0 + z1) / 2), (0.17, 0.1, z1 - z0), TIMBER, jit=0.008)
        for z in (z0 + 0.08, z1 - 0.08):
            p.beam((-w / 2 - 0.08, y, z), (w / 2 + 0.08, y, z), 0.11, 0.17, TIMBER)
        if braces:
            for s in (-1, 1):
                p.beam((s * w / 2, y, z0 + 0.15), (s * w / 6, y, z1 - 0.15), 0.08, 0.13, TIMBER)
    for x in (-w / 2 - 0.02, w / 2 + 0.02):
        for y in (-d / 2, 0, d / 2):
            p.box((x, y, (z0 + z1) / 2), (0.1, 0.17, z1 - z0), TIMBER, jit=0.008)
        for z in (z0 + 0.08, z1 - 0.08):
            p.beam((x, -d / 2 - 0.08, z), (x, d / 2 + 0.08, z), 0.11, 0.17, TIMBER)


def chimney(p, x, y, top):
    z = 0.4
    i = 0
    while z < top:
        p.box((x + rnd.uniform(-0.015, 0.015), y + rnd.uniform(-0.015, 0.015), z + 0.17), (0.66 - 0.004 * i, 0.66 - 0.004 * i, 0.33), STONE, jit=0.028)
        z += 0.31
        i += 1
    p.box((x, y, top + 0.1), (0.82, 0.82, 0.14), BASE, jit=0.02)
    p.cone((x, y, top + 0.16), (x, y, top + 0.42), 0.17, 0.14, 7, "M_Wall_Brick")


def plinth(p, w, d):
    p.box((0, 0, -0.55), (w + 0.16, d + 0.16, 1.6), BASE, jit=0.02)
    for y in (-d / 2 - 0.1, d / 2 + 0.1):     # pojedyncze kamienie podmurówki
        x = -w / 2
        while x < w / 2 - 0.2:
            s = rnd.uniform(0.36, 0.62)
            p.box((x + s / 2, y, 0.08 + rnd.uniform(-0.03, 0.03)), (s - 0.04, 0.13, rnd.uniform(0.3, 0.46)), STONE, jit=0.035)
            x += s
    for x in (-w / 2 - 0.1, w / 2 + 0.1):
        y = -d / 2
        while y < d / 2 - 0.2:
            s = rnd.uniform(0.36, 0.62)
            p.box((x, y + s / 2, 0.08), (0.13, s - 0.04, rnd.uniform(0.3, 0.46)), STONE, jit=0.035)
            y += s


def house(name, w, d, wall_h, rise, wall, roof_m, gable_m=None, framed=True, courses=7, chim=None, porch=False, door_x=0.0, loft=True):
    p = Part()
    z0, z1 = 0.3, 0.3 + wall_h
    ridge = z1 + rise
    plinth(p, w, d)
    p.box((0, 0, (z0 + z1) / 2), (w, d, z1 - z0), wall)
    if framed:
        frame(p, w, d, z0, z1)
    else:
        for x in (-w / 2, w / 2):          # ciosane narożniki i oczep
            for y in (-d / 2, d / 2):
                z = z0
                k = 0
                while z < z1 - 0.1:
                    p.box((x, y, z + 0.14), ((0.42, 0.24, 0.27) if k % 2 else (0.24, 0.42, 0.27)), BASE, jit=0.02)
                    z += 0.29
                    k += 1
        for y in (-d / 2 - 0.02, d / 2 + 0.02):
            p.beam((-w / 2 - 0.1, y, z1 - 0.07), (w / 2 + 0.1, y, z1 - 0.07), 0.14, 0.18, TIMBER)
    gable(p, w, d, z1, ridge, gable_m or wall)
    for x in (-w / 2 - 0.01, w / 2 + 0.01):   # wiązar w szczycie
        p.beam((x, -d / 2, z1 + 0.04), (x, d / 2, z1 + 0.04), 0.1, 0.16, TIMBER)
        p.box((x, 0, z1 + rise / 2), (0.1, 0.13, rise - 0.1), TIMBER)
        for s in (-1, 1):
            p.beam((x, s * d * 0.28, z1 + 0.08), (x, 0, z1 + rise * 0.55), 0.09, 0.1, TIMBER)
    for x in (-w / 2 - 0.2, w / 2 + 0.2):     # płatwie wystające spod dachu
        for y, z in ((-d / 2, z1), (d / 2, z1), (0, ridge - 0.1)):
            p.box((x, y, z - 0.06), (0.4, 0.14, 0.15), TIMBER)
    roof(p, w, d, z1, ridge, roof_m, courses)
    door(p, door_x, -d / 2 - 0.05, z0)
    zw = z0 + wall_h * 0.56
    for x in (-w * 0.33, w * 0.33):
        if abs(x - door_x) > 1.0:
            window(p, x, -d / 2 - 0.07, zw)
        window(p, x, d / 2 + 0.07, zw, 0.54)
    window(p, 0.0, w / 2 + 0.07, zw, 0.54, side=True)
    if loft:
        window(p, 0.0, -w / 2 - 0.05, z1 + rise * 0.36, 0.36, side=True)
    if chim:
        chimney(p, chim * (w / 2 - 0.7), 0.35, ridge + 0.55)
    if porch:
        for x in (door_x - 1.0, door_x + 1.0):
            p.box((x, -d / 2 - 1.1, z0 + 0.9), (0.15, 0.15, 2.5), TIMBER, jit=0.01)
        for i in range(8):
            x = door_x - 1.2 + i * 0.345
            p.beam((x, -d / 2 - 0.02, z0 + 2.55), (x, -d / 2 - 1.45, z0 + 2.12), 0.33, 0.07, roof_m)
    export(name, p, [((0, 0, (z1 - 1.0) / 2), (w + 0.2, d + 0.2, z1 + 1.0)), ((0, 0, z1 + rise * 0.35), (w, d * 0.6, rise * 0.7))], 0.022)


def shed():
    p = Part()
    w, d = 3.4, 2.4
    for x in (-w / 2, 0, w / 2):
        p.box((x, -d / 2, 0.6), (0.16, 0.16, 2.6), TIMBER, jit=0.012)
        p.box((x, d / 2, 0.45), (0.16, 0.16, 2.3), TIMBER, jit=0.012)
    for i in range(17):
        p.box((-w / 2 + 0.1 + i * 0.2, d / 2 + 0.05, 0.75), (0.185, 0.05, 1.55 + rnd.uniform(-0.06, 0.06)), "M_Wall_Shingle", jit=0.006)
    for x in (-w / 2 - 0.05, w / 2 + 0.05):
        for i in range(12):
            p.box((x, -d / 2 + 0.1 + i * 0.2, 0.75), (0.05, 0.185, 1.5 + rnd.uniform(-0.06, 0.06)), "M_Wall_Shingle", jit=0.006)
    for i in range(10):
        x = -w / 2 - 0.2 + (i + 0.5) * (w + 0.4) / 10
        p.beam((x, -d / 2 - 0.4, 2.06), (x, d / 2 + 0.3, 1.6), (w + 0.4) / 10 * 0.97, 0.08, "M_Roof_Shingle")
    for y, z in ((-d / 2, 1.9), (d / 2, 1.62)):
        p.beam((-w / 2 - 0.1, y, z), (w / 2 + 0.1, y, z), 0.12, 0.14, TIMBER)
    for i in range(14):            # zapas drewna pod dachem
        r = 0.11 + rnd.uniform(-0.02, 0.02)
        x = -1.45 + (i % 7) * 0.24
        p.cone((x, 0.1, 0.13 + (i // 7) * 0.22), (x, 1.05, 0.13 + (i // 7) * 0.22), r, r, 6, DOOR)
    export("shed", p, [((0, d / 2, 0.6), (w + 0.1, 0.2, 1.8)), ((-w / 2, 0, 0.6), (0.2, d, 1.8)), ((w / 2, 0, 0.6), (0.2, d, 1.8)),
                       ((-0.75, 0.55, 0.25), (1.8, 1.0, 0.6))])


def well():
    p = Part()
    n = 11
    for row in range(4):
        for i in range(n):
            a = (i + 0.5 * (row % 2)) * math.tau / n
            rot = Matrix.Rotation(a, 3, "Z")
            p.box(rot @ Vector((0.82, 0, 0.1 + row * 0.22)), (0.28, 0.46, 0.21), STONE, rot, 0.022)
    for i in range(n):
        a = i * math.tau / n
        rot = Matrix.Rotation(a, 3, "Z")
        p.box(rot @ Vector((0.82, 0, 0.99)), (0.36, 0.5, 0.11), BASE, rot, 0.012)
    p.cone((0, 0, 0.2), (0, 0, 0.45), 0.66, 0.66, 9, TIMBER)
    for x in (-0.96, 0.96):
        p.box((x, 0, 1.15), (0.14, 0.14, 2.5), TIMBER, jit=0.01)
    p.cone((-1.05, 0, 1.72), (1.05, 0, 1.72), 0.09, 0.09, 7, DOOR)
    p.beam((1.05, 0, 1.72), (1.05, -0.28, 1.55), 0.05, 0.05, TIMBER)
    p.cone((0.1, 0, 1.68), (0.1, 0, 1.28), 0.014, 0.014, 4, DOOR)
    p.cone((0.1, 0, 0.98), (0.1, 0, 1.3), 0.16, 0.2, 8, DOOR)
    for s in (-1, 1):
        for i in range(6):
            x = -1.05 + (i + 0.5) * 0.35
            p.beam((x, 0, 2.82), (x, s * 0.8, 2.3), 0.34, 0.07, "M_Roof_Shingle")
    p.beam((-1.15, 0, 2.86), (1.15, 0, 2.86), 0.14, 0.11, TIMBER)
    cols = [((0, 0, 0.45), (1.75, 1.75, 1.2)), ((-0.96, 0, 1.6), (0.2, 0.2, 1.5)), ((0.96, 0, 1.6), (0.2, 0.2, 1.5))]
    export("well", p, cols)


def wattle():
    """Płot z chrustu: 2 m wzdłuż X."""
    p = Part()
    xs = [-0.96, -0.58, -0.2, 0.2, 0.58, 0.96]
    for x in xs:
        p.cone((x, 0, -0.3), (x + rnd.uniform(-0.02, 0.02), 0, 0.98 + rnd.uniform(-0.06, 0.08)), 0.045, 0.033, 6, TIMBER)
    for k in range(6):
        z = 0.16 + k * 0.13
        pts = [(-1.0, 0, z)] + [(x, (0.05 if (i + k) % 2 else -0.05), z + rnd.uniform(-0.02, 0.02)) for i, x in enumerate(xs)] + [(1.0, 0, z)]
        for a, b in zip(pts, pts[1:]):
            p.beam(a, b, 0.04, 0.085, "M_Wattle")
    export("wattle_fence", p, [((0, 0, 0.45), (2.0, 0.14, 0.95))], 0.008)


def woodpile():
    p = Part()
    for row, n in enumerate((6, 5, 4, 2)):
        for i in range(n):
            r = 0.12 + rnd.uniform(-0.018, 0.015)
            x = -0.62 + i * 0.25 + row * 0.12
            z = 0.12 + row * 0.205
            p.cone((x, -0.45 + rnd.uniform(-0.05, 0.05), z), (x, 0.45 + rnd.uniform(-0.05, 0.05), z), r, r * 0.95, 6, DOOR if rnd.random() < 0.75 else TIMBER)
    export("woodpile", p, [((0, 0, 0.4), (1.55, 0.9, 0.8))], 0.012)


def barrel():
    p = Part()
    for z0, z1, r0, r1 in ((0, 0.3, 0.29, 0.36), (0.3, 0.6, 0.36, 0.36), (0.6, 0.9, 0.36, 0.29)):
        p.cone((0, 0, z0), (0, 0, z1), r0, r1, 9, DOOR)
    for z, r in ((0.1, 0.325), (0.3, 0.375), (0.6, 0.375), (0.8, 0.325)):
        p.cone((0, 0, z - 0.025), (0, 0, z + 0.025), r, r, 9, TIMBER)
    export("barrel", p, [((0, 0, 0.45), (0.68, 0.68, 0.9))], 0.008)


def bench():
    p = Part()
    p.box((0, 0, 0.46), (1.7, 0.36, 0.09), DOOR, jit=0.01)
    for x in (-0.65, 0.65):
        p.box((x, 0, 0.21), (0.14, 0.32, 0.44), TIMBER, jit=0.008)
    export("bench", p, [((0, 0, 0.25), (1.7, 0.36, 0.5))])


def trough():
    p = Part()
    for y in (-0.25, 0.25):
        p.box((0, y, 0.4), (1.7, 0.09, 0.3), DOOR, jit=0.012)
    p.box((0, 0, 0.27), (1.7, 0.5, 0.07), DOOR)
    for x in (-0.82, 0.82):
        p.box((x, 0, 0.3), (0.1, 0.6, 0.55), TIMBER, jit=0.01)
    export("trough", p, [((0, 0, 0.3), (1.75, 0.6, 0.6))])


house("house_thatch", 5.4, 4.2, 2.35, 1.9, "M_Wall_HalfTimber", "M_Roof_Thatch", framed=True, courses=6, chim=1, door_x=-0.3)
house("house_stone", 6.2, 4.6, 2.5, 1.9, STONE, "M_Roof_Shingle", gable_m="M_Wall_HalfTimber", framed=False, courses=8, chim=-1, porch=True)
house("house_cottage", 4.4, 3.8, 2.15, 1.7, "M_Wall_CrumblingPlaster", "M_Roof_Thatch", framed=True, courses=5, door_x=0.5, loft=False)
house("house_long", 7.4, 4.2, 2.3, 1.75, "M_Wall_Shingle", "M_Roof_Slate", framed=True, courses=8, chim=1, door_x=-1.2)
shed()
well()
wattle()
woodpile()
barrel()
bench()
trough()
