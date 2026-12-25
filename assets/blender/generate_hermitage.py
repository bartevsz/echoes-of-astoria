"""Pustelnia mnichów i schody pod most klasztorny (world_map), rysowane od nowa; low poly, gładkie cieniowanie.

Uruchomienie: nice -n 15 blender -b --factory-startup -P assets/blender/generate_hermitage.py
Narzędzia siatki i detale domów (roof, door, window, plinth...) pochodzą z generate_village.py; sloty M_* podmienia w Godocie
scripts/world/village_dress.gd. Układ: Z góra, przód = -Y (Godot +Z). Wynik: assets/models/monks/*.glb.
Schody: oś i wysokości z data/world/monastery_stairs.json; początek modelu w STAIRS_AT (Godot x, z; y = 0).
"""
import json
import math
import os

HERE = os.path.dirname(os.path.abspath(__file__))
_v = open(os.path.join(HERE, "generate_village.py"), encoding="utf-8").read()
exec(_v[:_v.index('\nhouse("house_thatch"')])

OUT = os.path.abspath(os.path.join(HERE, "..", "models", "monks"))
os.makedirs(OUT, exist_ok=True)
rnd.seed(1223)
COLORS["soil"] = ((0.17, 0.13, 0.10), 0)
COLORS["herb"] = ((0.27, 0.34, 0.17), 0)
COLORS["herb_light"] = ((0.42, 0.46, 0.27), 0)
COLORS["flower"] = ((0.52, 0.40, 0.55), 0)
STAIRS_AT = (-11.0, -74.0)


def cross(p, x, y, z, h, m=TIMBER, t=0.09):
    p.box((x, y, z + h / 2), (t, t, h), m, jit=0.005)
    p.box((x, y, z + h * 0.68), (h * 0.58, t * 0.9, t * 0.95), m, jit=0.005)


def cell(name, w, d, wall_h, rise, wall, roof_m, framed, chim, door_x, win_x):
    """Cela mnicha: jedna izba, stromy dach, krzyż na kalenicy i nad drzwiami, ławka pod okapem."""
    p = Part()
    z0, z1 = 0.3, 0.3 + wall_h
    ridge = z1 + rise
    plinth(p, w, d)
    p.box((0, 0, (z0 + z1) / 2), (w, d, z1 - z0), wall)
    if framed:
        for y in (-d / 2 - 0.02, d / 2 + 0.02):
            for x in (-w / 2, w / 2):
                p.box((x, y, (z0 + z1) / 2), (0.17, 0.1, z1 - z0), TIMBER, jit=0.008)
            p.beam((-w / 2 - 0.08, y, z1 - 0.08), (w / 2 + 0.08, y, z1 - 0.08), 0.11, 0.17, TIMBER)
    else:
        for x in (-w / 2, w / 2):
            for y in (-d / 2, d / 2):
                z, k = z0, 0
                while z < z1 - 0.1:
                    p.box((x, y, z + 0.14), ((0.42, 0.24, 0.27) if k % 2 else (0.24, 0.42, 0.27)), BASE, jit=0.02)
                    z += 0.29
                    k += 1
    gable(p, w, d, z1, ridge, wall)
    for x in (-w / 2 - 0.01, w / 2 + 0.01):
        p.beam((x, -d / 2, z1 + 0.04), (x, d / 2, z1 + 0.04), 0.1, 0.16, TIMBER)
        p.box((x, 0, z1 + rise / 2), (0.1, 0.13, rise - 0.1), TIMBER)
    for x in (-w / 2 - 0.2, w / 2 + 0.2):
        for y, z in ((-d / 2, z1), (d / 2, z1), (0, ridge - 0.1)):
            p.box((x, y, z - 0.06), (0.4, 0.14, 0.15), TIMBER)
    roof(p, w, d, z1, ridge, roof_m, 6, 0.38)
    cross(p, w / 2 + 0.2, 0, ridge + 0.08, 0.78)
    door(p, door_x, -d / 2 - 0.05, z0)
    zw = z0 + wall_h * 0.56
    window(p, win_x, -d / 2 - 0.07, zw, 0.42)
    window(p, 0.0, -w / 2 - 0.05, zw, 0.42, side=True)
    window(p, 0.2, d / 2 + 0.07, zw, 0.42)
    # ławka z bala pod okapem, po stronie okna
    p.beam((win_x - 0.62, -d / 2 - 0.42, 0.44), (win_x + 0.62, -d / 2 - 0.42, 0.44), 0.32, 0.1, DOOR)
    for dx in (-0.42, 0.42):
        p.box((win_x + dx, -d / 2 - 0.42, 0.12), (0.2, 0.26, 0.56), STONE, jit=0.03)
    if chim:
        chimney(p, chim * (w / 2 - 0.55), 0.45, ridge + 0.4)
    export(name, p, [((0, 0, (z1 - 1.0) / 2), (w + 0.2, d + 0.2, z1 + 1.0)), ((0, 0, z1 + rise * 0.35), (w, d * 0.6, rise * 0.7)),
                     ((win_x, -d / 2 - 0.42, 0.24), (1.3, 0.34, 0.5))], 0.022)


def yard_cross():
    """Krzyż na podwórzu: dębowy, z daszkiem, na kamiennym kopcu."""
    p = Part()
    for i in range(9):
        a = i * math.tau / 9 + rnd.uniform(-0.1, 0.1)
        p.box((0.62 * math.cos(a), 0.62 * math.sin(a), 0.12), (0.5, 0.42, 0.46), STONE, Matrix.Rotation(a, 3, "Z"), 0.05)
    for i in range(5):
        a = i * math.tau / 5 + 0.4
        p.box((0.28 * math.cos(a), 0.28 * math.sin(a), 0.4), (0.42, 0.36, 0.34), BASE, Matrix.Rotation(a, 3, "Z"), 0.045)
    p.box((0, 0, 1.8), (0.2, 0.18, 3.3), TIMBER, jit=0.01)
    p.box((0, 0, 2.45), (1.5, 0.16, 0.19), TIMBER, jit=0.01)
    p.beam((-0.52, 0, 3.02), (0.52, 0, 3.02), 0.1, 0.1, TIMBER)          # jętka niesie daszek
    for s in (-1, 1):
        p.beam((s * -0.03, 0, 3.5), (s * 0.78, 0, 2.86), 0.42, 0.06, "M_Roof_Shingle")
    p.cone((0, -0.23, 3.5), (0, 0.23, 3.5), 0.07, 0.07, 6, TIMBER)
    export("yard_cross", p, [((0, 0, 0.3), (1.5, 1.5, 0.9)), ((0, 0, 1.9), (0.3, 0.3, 2.8))], 0.02)


def herb_bed():
    """Grządka ziół w ramie z żerdzi, 2,2 x 1 m."""
    p = Part()
    p.box((0, 0, 0.02), (2.1, 0.9, 0.3), "soil", jit=0.02)
    for y in (-0.5, 0.5):
        p.cone((-1.16, y, 0.12), (1.16, y, 0.14), 0.085, 0.075, 6, TIMBER)
    for x in (-1.08, 1.08):
        p.cone((x, -0.56, 0.14), (x, 0.56, 0.12), 0.08, 0.075, 6, TIMBER)
    for row in range(3):
        for i in range(7):
            x, y = -0.9 + i * 0.3 + rnd.uniform(-0.05, 0.05), -0.28 + row * 0.28 + rnd.uniform(-0.03, 0.03)
            m = ("herb", "herb_light", "herb")[row]
            h = rnd.uniform(0.2, 0.32) + 0.08 * (row == 1)
            for k in range(3):
                a = k * math.tau / 3 + i
                p.cone((x, y, 0.14), (x + 0.12 * math.cos(a), y + 0.12 * math.sin(a), 0.14 + h), 0.07, 0.02, 4, m)
            if row == 1:
                p.cone((x, y, 0.14 + h * 0.8), (x, y, 0.24 + h), 0.045, 0.02, 5, "flower")
    export("herb_bed", p, [((0, 0, 0.1), (2.3, 1.1, 0.35))], 0.0)


def skep():
    """Dwa ule ze słomianych warkoczy na ławie."""
    p = Part()
    p.box((0, 0, 0.5), (1.6, 0.6, 0.08), DOOR, jit=0.008)
    for x in (-0.65, 0.65):
        p.box((x, 0, 0.2), (0.13, 0.5, 0.56), TIMBER, jit=0.01)
    for cx in (-0.4, 0.4):
        r = [0.27, 0.285, 0.28, 0.255, 0.21, 0.14]
        for k in range(6):
            p.cone((cx, 0, 0.54 + k * 0.08), (cx, 0, 0.625 + k * 0.08), r[k], r[min(k + 1, 5)] if k < 5 else 0.05, 8, "straw")
        p.box((cx, -0.275, 0.6), (0.09, 0.05, 0.06), TIMBER)
    export("skep", p, [((0, 0, 0.5), (1.6, 0.6, 1.1))], 0.006)


def stairs():
    """Kamienne schody: stopnie z 2-3 ciosów, obrzeże z głazików, od strony spadku poręcz z lin na palikach."""
    doc = json.load(open(os.path.join(HERE, "..", "..", "data", "world", "monastery_stairs.json"), encoding="utf-8"))
    ds, half = doc["step_m"], doc["half_width"]
    pt = [Vector((x - STAIRS_AT[0], -(z - STAIRS_AT[1]), y)) for x, y, z, _, _ in doc["line"]]
    gl = [(a, b) for _, _, _, a, b in doc["line"]]
    n = len(pt)

    def at(s):
        i = min(max(s / ds, 0.0), n - 1.001)
        k = int(i)
        return pt[k].lerp(pt[k + 1], i - k)

    def tangent(s):
        t = at(s + 0.3) - at(s - 0.3)
        return Vector((t.x, t.y, 0)).normalized()

    total = (n - 1) * ds
    p = Part()
    s = 0.0
    steps = 0
    while s < total - 0.05:
        e = s + 0.24                                      # stopień kończy się po 17 cm wzniosu albo po 0,8 m
        while e < total and at(e).z - at(s).z < 0.17 and e - s < 0.8:
            e += 0.02
        e = min(e, total)
        mid, t = (at(s) + at(e)) / 2, tangent((s + e) / 2)
        side = Vector((-t.y, t.x, 0))
        top = (at(s).z + at(e).z) / 2 + 0.03
        w = half * 2 + rnd.uniform(-0.12, 0.1)
        cuts = [0.0, rnd.uniform(0.38, 0.62), 1.0] if steps % 3 else [0.0, rnd.uniform(0.28, 0.36), rnd.uniform(0.62, 0.72), 1.0]
        for a, b in zip(cuts, cuts[1:]):
            c = mid + side * (((a + b) / 2 - 0.5) * w)
            R = Matrix((t, side, UP)).transposed() @ Matrix.Rotation(rnd.uniform(-0.03, 0.03), 3, "Z")
            hh = 0.62
            p.box((c.x, c.y, top - hh / 2 + rnd.uniform(-0.012, 0.008)), (e - s + 0.07, (b - a) * w - 0.03, hh), BASE if rnd.random() < 0.7 else STONE, R, 0.014)
        steps += 1
        s = e
    # obrzeże: głaziki trzymają stopnie po obu stronach, sięgają pod grunt
    for sg in (-1, 1):
        s = 0.25
        while s < total - 0.2:
            t, c = tangent(s), at(s)
            side = Vector((-t.y, t.x, 0))
            q = c + side * sg * (half + rnd.uniform(0.1, 0.22))
            ground = gl[min(int(s / ds), n - 1)][0 if sg > 0 else 1]
            low = min(ground, c.z) - 0.25
            up = c.z + rnd.uniform(0.03, 0.2)
            sz = rnd.uniform(0.34, 0.6)
            p.box((q.x, q.y, (low + up) / 2), (sz, rnd.uniform(0.3, 0.44), up - low), STONE if rnd.random() < 0.6 else BASE,
                  Matrix((t, side, UP)).transposed() @ Matrix.Rotation(rnd.uniform(-0.25, 0.25), 3, "Z"), 0.045)
            s += sz * rnd.uniform(1.0, 1.5)
    # poręcz po stronie, z której teren niżej opada (w sumie wzdłuż całego biegu)
    drop = sum((c.z - g[0]) - (c.z - g[1]) for c, g in zip(pt, gl))
    sg = 1 if drop > 0 else -1
    tops = []
    s = 1.6
    while s < total - 1.2:
        t, c = tangent(s), at(s)
        side = Vector((-t.y, t.x, 0))
        q = c + side * sg * (half + 0.34)
        p.cone((q.x, q.y, c.z - 0.9), (q.x + rnd.uniform(-0.03, 0.03), q.y + rnd.uniform(-0.03, 0.03), c.z + 1.05), 0.075, 0.06, 6, TIMBER)
        tops.append(Vector((q.x, q.y, c.z)))
        s += 2.0
    for a, b in zip(tops, tops[1:]):
        for z, sag in ((0.92, 0.16), (0.5, 0.13)):
            prev = a + Vector((0, 0, z))
            for k in range(1, 6):
                u = k / 5
                cur = a.lerp(b, u) + Vector((0, 0, z - sag * 4 * u * (1 - u)))
                p.cone(prev, cur, 0.024, 0.024, 5, "straw")
                prev = cur
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o, do_unlink=True)
    p.obj("monastery_stairs", 0.02)
    # kolizja: gładka pochylnia przez środki stopni (postać nie zaczepia o progi), boki schodzą pod grunt
    bm = bmesh.new()
    rows = []
    for i in range(n):
        t = tangent(i * ds)
        side = Vector((-t.y, t.x, 0))
        c = pt[i] + UP * 0.02
        rows.append([bm.verts.new(c + side * (half + 0.45) - UP * 0.9), bm.verts.new(c + side * (half + 0.05)),
                     bm.verts.new(c - side * (half + 0.05)), bm.verts.new(c - side * (half + 0.45) - UP * 0.9)])
    for a, b in zip(rows, rows[1:]):
        for k in range(3):
            bm.faces.new((a[k], a[k + 1], b[k + 1], b[k]))
    first, last = rows[0], rows[-1]
    for row, d in ((first, -1), (last, 1)):               # czoła schodzą łagodnie pod grunt
        t = tangent(0 if d < 0 else total)
        ends = [bm.verts.new(v.co + t * d * 0.5 - UP * 0.3) for v in row]
        for k in range(3):
            bm.faces.new((row[k], row[k + 1], ends[k + 1], ends[k]))
    bm.normal_update()
    if sum(f.normal.z for f in bm.faces) < 0:
        bmesh.ops.reverse_faces(bm, faces=bm.faces)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if sum(f.normal.z for f in bm.faces) < 0:
        bmesh.ops.reverse_faces(bm, faces=bm.faces)
    me = bpy.data.meshes.new("rampa")
    bm.to_mesh(me)
    bm.free()
    bpy.context.scene.collection.objects.link(bpy.data.objects.new("rampa-colonly", me))
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, "monastery_stairs.glb"), export_format="GLB", export_yup=True,
                              export_apply=True, export_normals=True, export_lights=False, export_cameras=False)
    print("[pustelnia] schody: %d stopni, %d palików" % (steps, len(tops)))


cell("cell_stone", 3.8, 3.3, 2.15, 2.0, STONE, "M_Roof_Shingle", False, 1, -0.75, 0.85)
cell("cell_plaster", 3.6, 3.2, 2.1, 1.95, "M_Wall_CrumblingPlaster", "M_Roof_Thatch", True, None, 0.7, -0.85)
yard_cross()
herb_bed()
skep()
stairs()
for f in sorted(os.listdir(OUT)):
    if f.endswith(".glb"):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.import_scene.gltf(filepath=os.path.join(OUT, f))
        print("[tris]", f, sum(len(o.data.loop_triangles) or (o.data.calc_loop_triangles() or len(o.data.loop_triangles)) for o in bpy.data.objects if o.type == "MESH"))
