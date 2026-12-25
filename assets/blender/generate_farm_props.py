"""Rekwizyty i budowle pól uprawnych (koncept assets/concepts/pola_uprawne_concept.png), low-poly, płaskie kolory.

Uruchomienie (powtarzalne, deterministyczne; żaden .blend nie jest otwierany):
  nice -n 15 blender -b --factory-startup -P assets/blender/generate_farm_props.py -- [katalog_wyjściowy]
Domyślnie assets/models/farm/*.glb. Układ: Z góra, segmenty płotu i muru wzdłuż X, "przód" budowli to -Y (Godot +Z).
Kolizje: osobne proste bryły z sufiksem -convcolonly (pełne bryły wypukłe) (bez zaczepiania kapsuły o szczegóły).
"""
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = argv[0] if argv else os.path.abspath(os.path.join(HERE, "..", "models", "farm"))
UP = Vector((0, 0, 1))
rnd = random.Random(2312)

# Sloty M_* = kafle z assets/concepts/tekstury_budynkow_arkusz.png (tylko budowle); reszta to rekwizyty w tej samej palecie.
COLORS = {  # sRGB, emisja
    "M_Wall_HalfTimber": ((0.64, 0.58, 0.47), 0), "M_Wall_Fieldstone": ((0.40, 0.40, 0.36), 0), "M_Wall_Shingle": ((0.36, 0.29, 0.21), 0),
    "M_Roof_Shingle": ((0.29, 0.26, 0.21), 0), "M_Roof_Thatch": ((0.52, 0.41, 0.23), 0), "M_Door_Oak": ((0.34, 0.25, 0.17), 0),
    "M_Foundation": ((0.47, 0.47, 0.42), 0), "M_Window_Glass": ((0.95, 0.66, 0.30), 2.2),
    "wood": ((0.35, 0.27, 0.18), 0), "wood_dark": ((0.23, 0.18, 0.13), 0), "stone": ((0.41, 0.41, 0.37), 0),
    "stone_dark": ((0.30, 0.31, 0.29), 0), "plaster": ((0.64, 0.58, 0.47), 0), "thatch": ((0.52, 0.41, 0.23), 0),
    "thatch_dark": ((0.39, 0.30, 0.17), 0), "straw": ((0.68, 0.55, 0.28), 0), "iron": ((0.18, 0.15, 0.14), 0),
    "cloth": ((0.25, 0.26, 0.27), 0), "cloth_hat": ((0.33, 0.25, 0.16), 0), "sail": ((0.58, 0.52, 0.40), 0),
    "crow": ((0.05, 0.05, 0.06), 0), "reed": ((0.34, 0.36, 0.19), 0), "cattail": ((0.27, 0.18, 0.11), 0), "glow": ((1.0, 0.68, 0.28), 3.0), "bark": ((0.21, 0.17, 0.13), 0),
}


def mat(name):
    full = name if name.startswith("M_") else "farm_" + name
    m = bpy.data.materials.get(full)
    if m:
        return m
    col, emit = COLORS[name]
    lin = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in col]
    m = bpy.data.materials.new(full)
    m.use_nodes = True
    b = m.node_tree.nodes.get("Principled BSDF")
    b.inputs["Base Color"].default_value = (*lin, 1)
    b.inputs["Roughness"].default_value = 0.92
    if emit:
        b.inputs["Emission Color"].default_value = (*lin, 1)
        b.inputs["Emission Strength"].default_value = emit
    m.use_backface_culling = True
    return m


def box_uv(bm, scale=2.0):
    """Projekcja pudełkowa w skali świata (1 kafel = `scale` m), liczona w płaszczyźnie ściany, więc skośne połacie
    nie są rozciągnięte: kafelkowane tekstury z arkusza budynków można podmienić bez ruszania geometrii."""
    uv = bm.loops.layers.uv.verify()
    bm.normal_update()
    for f in bm.faces:
        n = f.normal
        if abs(n.z) > 0.95:
            t, b = Vector((1, 0, 0)), Vector((0, 1, 0))
        else:
            t = UP.cross(n).normalized()
            b = n.cross(t)
        for l in f.loops:
            l[uv].uv = (l.vert.co.dot(t) / scale, l.vert.co.dot(b) / scale)


SHARP_DEG = 65.0             # ostrzejsza krawędź = zamierzony kant (ściana–ściana); łagodniejsze są wygładzane


def smooth_mesh(bm, bevel):
    """Cieniowanie gładkie (Styl i inspiracje: low poly to mało trójkątów, nie płaskie cieniowanie). `bevel` > 0 łamie
    ostre kanty wąską fazą, więc bryła nie ma twardych krawędzi; bez fazy kanty powyżej SHARP_DEG zostają ostre."""
    bm.normal_update()
    if bevel > 0.0:
        edges = [e for e in bm.edges if len(e.link_faces) == 2 and e.calc_face_angle(0) > math.radians(SHARP_DEG)]
        bmesh.ops.bevel(bm, geom=edges, offset=bevel, segments=1, profile=0.5, affect="EDGES", clamp_overlap=True)
        bm.normal_update()
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.normal_update()
    for f in bm.faces:
        f.smooth = True
    for e in bm.edges:
        e.smooth = len(e.link_faces) == 2 and e.calc_face_angle(0) <= math.radians(SHARP_DEG)


def weighted_normals(ob):
    """Duże płaskie ściany zostają płaskie, zaokrąglenie dzieje się na fazach."""
    m = ob.modifiers.new("WeightedNormal", "WEIGHTED_NORMAL")
    m.keep_sharp = True
    m.weight = 100


class Part:
    def __init__(self):
        self.bm = bmesh.new()
        self.mats = []

    def solid(self, verts, faces, m):
        if m not in self.mats:
            self.mats.append(m)
        vs = [self.bm.verts.new(Vector(v)) for v in verts]
        fs = []
        for f in faces:
            face = self.bm.faces.new([vs[i] for i in f])
            face.material_index = self.mats.index(m)
            fs.append(face)
        bmesh.ops.recalc_face_normals(self.bm, faces=fs)

    def box(self, c, size, m, rot=None, jit=0.0):
        R = rot or Matrix.Identity(3)
        c = Vector(c)
        k = []
        for sz in (-1, 1):
            for sy in (-1, 1):
                for sx in (-1, 1):
                    v = Vector((sx * size[0], sy * size[1], sz * size[2])) * 0.5
                    v += Vector((rnd.uniform(-jit, jit), rnd.uniform(-jit, jit), rnd.uniform(-jit, jit)))
                    k.append(c + R @ v)
        self.solid(k, [(0, 2, 3, 1), (4, 5, 7, 6), (0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5)], m)

    def beam(self, p0, p1, w, h, m):
        p0, p1 = Vector(p0), Vector(p1)
        x = (p1 - p0).normalized()
        y = UP.cross(x)
        y = y.normalized() if y.length > 1e-5 else Vector((0, 1, 0))
        self.box((p0 + p1) / 2, ((p1 - p0).length, w, h), m, Matrix((x, y, x.cross(y))).transposed())

    def cone(self, p0, p1, r0, r1, segs, m, phase=0.0):
        p0, p1 = Vector(p0), Vector(p1)
        if segs >= 6:                                  # gęstsze krągłości (budżet 23.12: ok. 1,5x)
            segs = segs * 3 // 2
        x = (p1 - p0).normalized()
        a = x.orthogonal().normalized()
        b = x.cross(a)
        ring = lambda p, r: [p + (a * math.cos(phase + i * math.tau / segs) + b * math.sin(phase + i * math.tau / segs)) * r for i in range(segs)]
        v = ring(p0, r0)
        faces = [tuple(range(segs))[::-1]]
        if r1 <= 1e-4:
            v.append(p1)
            faces += [(i, (i + 1) % segs, segs) for i in range(segs)]
        else:
            v += ring(p1, r1)
            faces += [(i, (i + 1) % segs, (i + 1) % segs + segs, i + segs) for i in range(segs)]
            faces.append(tuple(range(segs, 2 * segs)))
        self.solid(v, faces, m)

    def prism(self, poly, vec, m):
        a = [Vector(p) for p in poly]
        n = len(a)
        v = a + [p + Vector(vec) for p in a]
        faces = [tuple(range(n))[::-1], tuple(range(n, 2 * n))]
        faces += [(i, (i + 1) % n, (i + 1) % n + n, i + n) for i in range(n)]
        self.solid(v, faces, m)

    def obj(self, name, bevel=0.018):
        smooth_mesh(self.bm, bevel)
        box_uv(self.bm)
        me = bpy.data.meshes.new(name)
        self.bm.to_mesh(me)
        for m in self.mats:
            me.materials.append(mat(m))
        o = bpy.data.objects.new(name, me)
        bpy.context.scene.collection.objects.link(o)
        weighted_normals(o)
        self.bm.free()
        return o


def export(name, vis, cols=(), bevel=0.028):
    """vis: Part; cols: lista (środek, rozmiar) pudełek kolizji."""
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o, do_unlink=True)
    vis.obj(name, bevel)
    for i, (c, s) in enumerate(cols):
        p = Part()
        p.box(c, s, "stone")
        p.obj("col%d-convcolonly" % i, 0.0)
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, name + ".glb"), export_format="GLB", export_yup=True,
                              export_apply=True, export_normals=True, export_lights=False, export_cameras=False)
    print("[farm]", name)


def fence():
    p = Part()
    for x in (-0.95, 0.95):
        p.box((x, 0, 0.235), (0.16, 0.16, 1.77), "wood_dark", jit=0.012)   # 0,65 m słupka w ziemi: nie wisi na nierównościach
        p.cone((x, 0, 1.12), (x, 0, 1.2), 0.105, 0.0, 4, "wood_dark", math.pi / 4)
    for z in (0.45, 0.85):
        p.beam((-1.0, rnd.uniform(-0.02, 0.02), z + rnd.uniform(-0.05, 0.05)), (1.0, 0, z + rnd.uniform(-0.05, 0.05)), 0.085, 0.13, "wood")
    export("fence", p, [((0, 0, 0.55), (2.04, 0.14, 1.1))])


def wall():
    p = Part()
    z = 0.0
    for row, h in enumerate((0.34, 0.3, 0.26)):
        x = -1.0
        while x < 0.98:
            w = min(rnd.uniform(0.35, 0.65), 1.0 - x)
            p.box((x + w / 2, rnd.uniform(-0.03, 0.03), z + h / 2), (w * 0.96, 0.46 - row * 0.05, h * 0.98),
                  "M_Wall_Fieldstone" if rnd.random() < 0.6 else "M_Foundation", jit=0.014)
            x += w
        z += h
    export("stone_wall", p, [((0, 0, 0.45), (2.0, 0.44, 0.9))], bevel=0.055)   # szerokie fazy: obłe, obtłuczone ciosy


def scarecrow():
    p = Part()
    p.box((0, 0, 1.0), (0.1, 0.1, 2.0), "wood_dark")
    p.box((0, 0, 1.55), (1.7, 0.08, 0.08), "wood")
    p.cone((0, 0, 0.75), (0, 0, 1.68), 0.34, 0.14, 7, "cloth")
    for s in (-1, 1):
        p.cone((s * 0.16, 0, 1.55), (s * 0.75, 0, 1.52), 0.11, 0.07, 6, "cloth")
        p.cone((s * 0.75, 0, 1.52), (s * 0.92, 0, 1.45), 0.08, 0.0, 5, "straw")
    p.cone((0, 0, 1.68), (0, 0, 1.98), 0.15, 0.13, 7, "straw")
    p.cone((0, 0, 1.96), (0, 0, 2.0), 0.34, 0.34, 9, "cloth_hat")
    p.cone((0, 0, 2.0), (0, 0, 2.22), 0.18, 0.11, 9, "cloth_hat")
    p.beam((0.86, 0, 1.53), (0.86, 0, 1.36), 0.015, 0.015, "iron")
    p.box((0.86, 0, 1.24), (0.16, 0.16, 0.22), "glow")
    p.cone((0.86, 0, 1.35), (0.86, 0, 1.43), 0.14, 0.0, 4, "iron", math.pi / 4)
    export("scarecrow", p, [((0, 0, 1.0), (0.24, 0.24, 2.0))])


def lantern_post():
    p = Part()
    p.box((0, 0, 1.15), (0.14, 0.14, 2.3), "wood_dark", jit=0.01)
    p.box((0.22, 0, 2.18), (0.55, 0.08, 0.08), "wood")
    p.beam((0, 0, 1.85), (0.32, 0, 2.16), 0.05, 0.05, "wood")
    p.beam((0.42, 0, 2.16), (0.42, 0, 2.0), 0.015, 0.015, "iron")
    p.box((0.42, 0, 1.86), (0.17, 0.17, 0.24), "glow")
    p.cone((0.42, 0, 1.98), (0.42, 0, 2.08), 0.15, 0.0, 4, "iron", math.pi / 4)
    p.box((0.42, 0, 1.72), (0.2, 0.2, 0.04), "iron")
    export("lantern_post", p, [((0, 0, 1.15), (0.18, 0.18, 2.3))])


def haystack():
    p = Part()
    p.cone((0, 0, 0), (0, 0, 0.55), 0.95, 1.05, 10, "straw")
    p.cone((0, 0, 0.5), (0, 0, 1.25), 1.12, 0.62, 10, "thatch", 0.3)
    p.cone((0, 0, 1.2), (0, 0, 2.0), 0.68, 0.0, 10, "straw", 0.1)
    p.box((0, 0, 2.0), (0.07, 0.07, 0.35), "wood_dark")
    export("haystack", p, [((0, 0, 0.8), (1.7, 1.7, 1.6))])


def sheaf():
    p = Part()
    for i in range(7):
        a = i * math.tau / 7
        d = Vector((math.cos(a), math.sin(a), 0))
        p.cone(d * 0.3, d * 0.02 + Vector((0, 0, 0.7)), 0.06, 0.035, 5, "straw")
        p.cone(d * 0.02 + Vector((0, 0, 0.7)), d * 0.16 + Vector((0, 0, 1.0)), 0.07, 0.0, 5, "thatch")
    p.cone((0, 0, 0.62), (0, 0, 0.72), 0.12, 0.12, 8, "wood_dark")
    export("sheaf", p)


def wheel(p, c, r, axis=Vector((0, 1, 0))):
    c = Vector(c)
    a = axis.orthogonal().normalized()
    b = axis.cross(a)
    n = 12
    pts = [c + (a * math.cos(i * math.tau / n) + b * math.sin(i * math.tau / n)) * r for i in range(n)]
    for i in range(n):
        p.beam(pts[i], pts[(i + 1) % n], 0.09, 0.08, "wood_dark")
    for i in range(0, n, 2):
        p.beam(c, pts[i], 0.05, 0.05, "wood")
    p.cone(c - axis * 0.07, c + axis * 0.07, 0.09, 0.09, 8, "iron")


def cart():
    p = Part()
    p.box((0, 0, 0.72), (1.8, 1.05, 0.08), "wood")
    for y in (-0.55, 0.55):
        p.box((0, y, 1.0), (1.85, 0.07, 0.44), "wood_dark", jit=0.015)
    for x in (-0.92, 0.92):
        p.box((x, 0, 0.98), (0.07, 1.1, 0.4), "wood", jit=0.015)
    for y in (-0.72, 0.72):
        wheel(p, (-0.2, y, 0.55), 0.55)
    p.beam((-0.2, -0.75, 0.55), (-0.2, 0.75, 0.55), 0.07, 0.07, "iron")
    for y in (-0.4, 0.4):
        p.beam((0.85, y, 0.7), (2.2, y, 0.22), 0.07, 0.07, "wood")
    export("cart", p, [((0, 0, 0.65), (1.95, 1.55, 1.3))])


def plough():
    p = Part()
    p.beam((-0.9, 0, 0.45), (0.6, 0, 0.55), 0.09, 0.12, "wood")
    for s in (-1, 1):
        p.beam((-0.5, s * 0.05, 0.42), (-1.45, s * 0.28, 0.95), 0.06, 0.06, "wood_dark")
    p.prism([(-0.35, -0.03, 0.45), (0.05, -0.03, 0.45), (0.35, -0.03, 0.02), (-0.2, -0.03, 0.02)], (0, 0.06, 0), "iron")
    p.prism([(0.0, 0.03, 0.4), (0.3, 0.3, 0.3), (0.45, 0.22, 0.04), (0.25, 0.03, 0.02)], (0.02, -0.03, 0), "iron")
    wheel(p, (0.75, 0, 0.3), 0.3)
    export("plough", p, [((-0.1, 0, 0.3), (1.7, 0.4, 0.6))])


def wheelbarrow():
    p = Part()
    p.prism([(-0.4, -0.28, 0.35), (0.35, -0.28, 0.35), (0.55, -0.28, 0.68), (-0.55, -0.28, 0.68)], (0, 0.56, 0), "wood")
    wheel(p, (0.68, 0, 0.28), 0.28)
    for y in (-0.26, 0.26):
        p.beam((0.68, y * 0.5, 0.28), (-1.1, y, 0.6), 0.05, 0.06, "wood_dark")
        p.beam((-0.35, y, 0.36), (-0.45, y, 0.0), 0.06, 0.06, "wood_dark")
    export("wheelbarrow", p, [((0, 0, 0.35), (1.3, 0.6, 0.7))])


def crow(p, at, yaw):
    at = Vector(at)
    f = Vector((math.cos(yaw), math.sin(yaw), 0))
    p.cone(at + Vector((0, 0, 0.14)) - f * 0.16, at + Vector((0, 0, 0.18)) + f * 0.1, 0.05, 0.1, 6, "crow")
    p.cone(at + Vector((0, 0, 0.18)) + f * 0.1, at + Vector((0, 0, 0.25)) + f * 0.2, 0.07, 0.05, 6, "crow")
    p.cone(at + Vector((0, 0, 0.25)) + f * 0.2, at + Vector((0, 0, 0.23)) + f * 0.33, 0.028, 0.0, 4, "iron")
    p.cone(at + Vector((0, 0, 0.14)) - f * 0.15, at + Vector((0, 0, 0.1)) - f * 0.36, 0.045, 0.0, 4, "crow")
    for s in (-0.04, 0.04):
        side = Vector((-f.y, f.x, 0)) * s
        p.beam(at + side, at + side + Vector((0, 0, 0.11)), 0.014, 0.014, "iron")


def dead_tree(name, seed, crows):
    r = random.Random(seed)
    p = Part()
    pts = [Vector((0, 0, -0.2)), Vector((0.12, 0.05, 1.4)), Vector((-0.08, -0.04, 2.7)), Vector((0.1, 0.0, 3.8))]
    radii = [0.32, 0.22, 0.15, 0.08]
    for i in range(3):
        p.cone(pts[i], pts[i + 1], radii[i], radii[i + 1], 7, "bark")
    perches = []
    for i, (z0, a, ln) in enumerate(((1.7, 0.3, 1.7), (2.3, 2.6, 1.5), (2.9, 4.4, 1.4), (3.3, 1.4, 1.0), (3.7, 5.5, 0.9))):
        base = Vector((0, 0, z0))
        d = Vector((math.cos(a), math.sin(a), 0))
        mid = base + d * ln * 0.55 + Vector((0, 0, r.uniform(0.25, 0.5)))
        end = mid + d * ln * 0.45 + Vector((0, 0, r.uniform(0.3, 0.8)))
        p.cone(base, mid, 0.11, 0.065, 6, "bark")
        p.cone(mid, end, 0.065, 0.015, 5, "bark")
        p.cone(mid, mid + d.cross(UP) * 0.45 + Vector((0, 0, 0.45)), 0.04, 0.0, 4, "bark")
        perches.append((mid + Vector((0, 0, 0.05)), a + 1.6))
    for i in range(crows):
        crow(p, perches[i][0], perches[i][1])
    export(name, p, [((0, 0, 1.4), (0.5, 0.5, 2.8))])


def windmill():
    p = Part()
    p.cone((0, 0, -0.6), (0, 0, 0.6), 2.95, 2.8, 10, "M_Foundation")
    p.cone((0, 0, 0.6), (0, 0, 6.6), 2.65, 1.85, 10, "M_Wall_Fieldstone")
    p.cone((0, 0, 6.6), (0, 0, 6.85), 2.15, 2.15, 10, "wood_dark")
    p.cone((0, 0, 6.85), (0, 0, 8.0), 2.0, 1.55, 10, "M_Wall_Shingle")
    p.cone((0, 0, 7.95), (0, 0, 9.5), 2.2, 0.0, 10, "M_Roof_Shingle")
    for z, a in ((2.4, 0.0), (4.6, 1.9), (4.0, -1.8)):
        rr = 2.65 - (z - 0.6) / 6.0 * 0.8
        d = Vector((math.sin(a), -math.cos(a), 0))
        rot = Matrix.Rotation(a, 3, "Z")
        p.box(d * rr + Vector((0, 0, z)), (0.62, 0.16, 0.82), "wood_dark", rot)
        p.box(d * (rr + 0.06) + Vector((0, 0, z)), (0.42, 0.1, 0.62), "M_Window_Glass", rot)
    p.box((0, -2.62, 1.55), (1.15, 0.3, 1.95), "wood_dark")
    p.box((0, -2.73, 1.45), (0.9, 0.12, 1.7), "M_Door_Oak")
    for z in (0.95, 1.95):
        p.box((0, -2.8, z), (0.86, 0.04, 0.09), "iron")
    p.cone((0, -1.7, 7.45), (0, -2.75, 7.45), 0.24, 0.2, 8, "wood_dark")
    export("windmill", p, [((0, 0, 3.2), (4.3, 4.3, 7.6))])


def windmill_sails():
    """Śmigła w płaszczyźnie XZ, oś obrotu = Y Blendera (Godot Z), piasta w (0,0,0)."""
    p = Part()
    p.cone((0, 0.2, 0), (0, -0.25, 0), 0.34, 0.26, 8, "wood_dark")
    for i in range(4):
        R = Matrix.Rotation(i * math.pi / 2 + 0.6, 3, "Y")
        W = lambda x, z, y=-0.12: R @ Vector((x, y, z))
        p.beam(W(0, 0), W(0, 5.0), 0.14, 0.14, "wood_dark")
        for x in (0.12, 0.62, 1.12):
            p.beam(W(x, 1.1), W(x, 4.9), 0.05, 0.05, "wood")
        for k in range(8):
            z = 1.1 + k * 0.54
            p.beam(W(0, z), W(1.14, z), 0.05, 0.05, "wood")
        p.prism([W(0.14, 1.15, -0.1), W(1.08, 1.15, -0.1), W(1.08, 4.4, -0.1), W(0.14, 4.85, -0.1)], R @ Vector((0, 0.02, 0)), "sail")
    export("windmill_sails", p)


def farmhouse():
    p = Part()
    W, D, H = 4.6, 3.0, 2.8          # pół-szerokość, pół-głębokość, ściana
    p.box((0, 0, 0.0), (2 * W + 0.3, 2 * D + 0.3, 0.9), "M_Foundation", jit=0.02)
    p.box((0, 0, 0.4 + H / 2), (2 * W, 2 * D, H), "M_Wall_HalfTimber")
    ridge = 0.4 + H + 2.6
    for x in (-W, W - 0.2):
        p.prism([(x, -D, 0.4 + H), (x, D, 0.4 + H), (x, 0, ridge - 0.12)], (0.2, 0, 0), "M_Wall_HalfTimber")
    k = (ridge - 0.4 - H) / D
    for s in (-1, 1):
        eave = D + 0.55
        ez = ridge - eave * k
        p.prism([(-W - 0.45, 0, ridge), (-W - 0.45, s * eave, ez), (-W - 0.45, s * eave, ez + 0.32), (-W - 0.45, 0, ridge + 0.4)],
                (2 * W + 0.9, 0, 0), "M_Roof_Thatch")
        for x in (-W - 0.47, W + 0.3):
            p.beam((x + 0.08, 0, ridge + 0.34), (x + 0.08, s * eave, ez + 0.28), 0.18, 0.14, "M_Roof_Thatch")
    p.box((0, 0, ridge + 0.38), (2 * W + 1.0, 0.45, 0.22), "M_Roof_Thatch")
    for x in range(-4, 5):
        p.beam((x * 1.05, -0.3, ridge + 0.3), (x * 1.05 + 0.25, 0.3, ridge + 0.75), 0.06, 0.06, "wood_dark")
    for y in (-D - 0.03, D + 0.03):
        for x in (-W + 0.08, -2.5, -0.75, 0.75, 2.5, W - 0.08):
            p.box((x, y, 0.4 + H / 2), (0.18, 0.1, H), "wood_dark")
        for z in (0.5, 0.4 + H * 0.55, 0.4 + H - 0.08):
            p.box((0, y, z), (2 * W, 0.11, 0.16), "wood_dark")
        for a, b in ((-W, -2.5), (2.5, W)):
            p.beam((a, y, 0.55), (b, y, 0.4 + H * 0.55), 0.09, 0.13, "wood_dark")
    for x in (-3.55, -1.65, 1.65, 3.55):
        p.box((x, -D - 0.06, 1.85), (0.85, 0.08, 0.85), "wood_dark")
        p.box((x, -D - 0.1, 1.85), (0.66, 0.05, 0.66), "M_Window_Glass")
        p.box((x, -D - 0.14, 1.85), (0.05, 0.03, 0.66), "wood_dark")
        p.box((x, -D - 0.14, 1.85), (0.66, 0.03, 0.05), "wood_dark")
        for side in (-1, 1):
            p.box((x + side * 0.39, -D - 0.15, 1.85), (0.1, 0.14, 0.78), "wood_dark")
        p.box((x, -D - 0.16, 2.29), (1.0, 0.16, 0.12), "wood_dark", jit=0.01)
        p.box((x, -D - 0.19, 1.41), (1.02, 0.24, 0.09), "M_Foundation", jit=0.01)
    p.box((0, -D - 0.06, 1.45), (1.2, 0.1, 2.1), "wood_dark")
    p.box((0, -D - 0.12, 1.4), (0.95, 0.06, 1.95), "M_Door_Oak")
    for z in (0.8, 2.0):
        p.box((0, -D - 0.17, z), (0.9, 0.04, 0.1), "iron")
    for side in (-1, 1):
        p.box((side * 0.6, -D - 0.17, 1.45), (0.16, 0.18, 2.1), "wood_dark", jit=0.01)
    p.box((0, -D - 0.19, 2.56), (1.55, 0.22, 0.18), "wood_dark", jit=0.012)
    for s_ in (-1, 1):                          # postrzępiony brzeg strzechy: osobne snopki wzdłuż okapu
        eave_y, eave_z = D + 0.55, ridge - (D + 0.55) * k
        x = -W - 0.4
        while x < W + 0.4:
            w = rnd.uniform(0.28, 0.42)
            p.beam((x + w / 2, s_ * (eave_y - 0.28), eave_z + 0.34), (x + w / 2, s_ * (eave_y + rnd.uniform(0.04, 0.16)), eave_z + 0.06), w * 0.94, 0.16, "M_Roof_Thatch")
            x += w
    p.box((0, -D - 0.6, 0.2), (1.7, 0.9, 0.5), "M_Foundation")
    p.box((2.9, 0.9, ridge - 0.1), (0.75, 0.75, 2.4), "M_Wall_Fieldstone", jit=0.03)
    p.box((2.9, 0.9, ridge + 1.15), (0.9, 0.9, 0.2), "M_Foundation")
    for s in (-1, 1):
        p.box((s * 1.1, -D - 1.35, 1.35), (0.14, 0.14, 2.2), "wood_dark")
    p.prism([(-1.4, -D, 2.95), (-1.4, -D - 1.6, 2.42), (-1.4, -D - 1.6, 2.58), (-1.4, -D, 3.11)], (2.8, 0, 0), "M_Roof_Thatch")
    export("farmhouse", p, [((0, 0, 1.8), (2 * W + 0.3, 2 * D + 0.3, 3.6)), ((-1.1, -D - 1.35, 1.35), (0.16, 0.16, 2.2)),
                            ((1.1, -D - 1.35, 1.35), (0.16, 0.16, 2.2))])


def headstone(name, kind):
    p = Part()
    if kind == 0:
        p.prism([(-0.28, -0.07, 0), (0.28, -0.07, 0), (0.28, -0.07, 0.65), (0.14, -0.07, 0.84), (-0.14, -0.07, 0.84), (-0.28, -0.07, 0.65)],
                (0, 0.14, 0), "M_Wall_Fieldstone")
    elif kind == 1:
        p.box((0, 0, 0.5), (0.14, 0.12, 1.0), "M_Foundation", jit=0.01)
        p.box((0, 0, 0.72), (0.58, 0.11, 0.14), "M_Foundation", jit=0.01)
    else:
        p.box((0, 0, 0.34), (0.5, 0.16, 0.72), "M_Foundation", Matrix.Rotation(0.14, 3, "Y"), 0.03)
    p.box((0, -0.55, 0.04), (0.6, 0.85, 0.12), "bark", jit=0.04)
    export(name, p, [((0, 0, 0.4), (0.56, 0.16, 0.8))])


def shrine():
    p = Part()
    p.box((0, 0, 0.3), (1.1, 0.8, 0.7), "M_Foundation", jit=0.02)
    for x in (-0.38, 0.38):
        p.box((x, 0, 1.2), (0.22, 0.6, 1.1), "M_Wall_Fieldstone", jit=0.012)
    p.box((0, 0.24, 1.2), (0.6, 0.12, 1.1), "M_Foundation")
    p.prism([(-0.6, -0.38, 1.72), (0.6, -0.38, 1.72), (0, -0.38, 2.3)], (0, 0.76, 0), "M_Wall_Fieldstone")
    p.box((0, 0, 2.45), (0.07, 0.07, 0.42), "iron")
    p.box((0, 0, 2.52), (0.26, 0.06, 0.06), "iron")
    p.cone((0, -0.1, 0.65), (0, -0.1, 0.86), 0.045, 0.045, 6, "plaster")
    p.cone((0, -0.1, 0.86), (0, -0.1, 0.98), 0.04, 0.0, 5, "glow")
    export("shrine", p, [((0, 0, 1.1), (1.15, 0.82, 2.3))])


def reeds():
    """Kępa trzcin i pałek: źdźbła jako otwarte stożki (bez denek, gładkie), kolby jako wrzeciona."""
    r = random.Random(77)
    p = Part()

    def blade(base, tip, rad):
        x = (tip - base).normalized()
        a = x.orthogonal().normalized()
        b = x.cross(a)
        v = [base + (a * math.cos(i * math.tau / 6) + b * math.sin(i * math.tau / 6)) * rad for i in range(6)] + [tip]
        p.solid(v, [(i, (i + 1) % 6, 6) for i in range(6)], "reed")

    for i in range(22):
        base = Vector((r.uniform(-0.35, 0.35), r.uniform(-0.35, 0.35), 0.0))
        h = r.uniform(0.6, 1.25)
        blade(base, base + Vector((r.uniform(-0.25, 0.25), r.uniform(-0.25, 0.25), h)), 0.022)
    for i in range(5):
        base = Vector((r.uniform(-0.25, 0.25), r.uniform(-0.25, 0.25), 0.0))
        top = base + Vector((r.uniform(-0.1, 0.1), r.uniform(-0.1, 0.1), r.uniform(1.05, 1.45)))
        blade(base, top, 0.014)
        d = (top - base).normalized()
        a = d.orthogonal().normalized()
        b = d.cross(a)
        lo, hi = base.lerp(top, 0.72), base.lerp(top, 0.9)
        ring = lambda c: [c + (a * math.cos(k * math.tau / 7) + b * math.sin(k * math.tau / 7)) * 0.032 for k in range(7)]
        v = ring(lo) + ring(hi) + [lo - d * 0.035, hi + d * 0.035]
        faces = [(k, (k + 1) % 7, (k + 1) % 7 + 7, k + 7) for k in range(7)]
        faces += [((k + 1) % 7, k, 14) for k in range(7)] + [(k + 7, (k + 1) % 7 + 7, 15) for k in range(7)]
        p.solid(v, faces, "cattail")
    export("reeds", p, bevel=0.0)


def bridge():
    """Kamienny most nad doliną potoku: 6 łuków, filary z izbicami, pełne parapety. Oś X od 0 do L, pomost w z=0.
    Długość jak WorldMapData.BRIDGE_W..BRIDGE_E. Kolizja: pomost i wysokie parapety (nie da się spaść)."""
    p = Part()
    L, W, spans, pier = 51.7, 3.8, 6, 1.7
    step = L / spans
    rad = (step - pier) / 2.0
    spring = -1.1 - rad
    for i in range(spans):
        x0, x1 = i * step + pier / 2, (i + 1) * step - pier / 2
        cx = (x0 + x1) / 2
        arc = [(cx - rad * math.cos(math.pi * k / 16), spring + rad * math.sin(math.pi * k / 16)) for k in range(17)]
        for k in range(16):                      # ściana nad łukiem: wypukłe kliny
            (ax, az), (bx, bz) = arc[k], arc[k + 1]
            p.prism([(ax, -W / 2, az), (bx, -W / 2, bz), (bx, -W / 2, -0.3), (ax, -W / 2, -0.3)], (0, W, 0), "M_Wall_Fieldstone")
            for y in (-W / 2 - 0.08, W / 2 - 0.22):   # obłuk z ciosów
                p.beam((ax, y + 0.15, az + 0.12), (bx, y + 0.15, bz + 0.12), 0.3, 0.34, "M_Foundation")
    for i in range(spans + 1):
        x = i * step
        w = pier if 0 < i < spans else 2.6
        p.box((x, 0, (-18.0 - 0.3) / 2), (w, W, 18.0 - 0.3), "M_Wall_Fieldstone")
        if 0 < i < spans:
            p.box((x, 0, spring - 0.15), (w + 0.35, W + 0.35, 0.3), "M_Foundation")
            for s_ in (-1, 1):                     # izbica
                p.prism([(x - w / 2, s_ * W / 2, -18.0), (x, s_ * (W / 2 + 0.9), -18.0), (x + w / 2, s_ * W / 2, -18.0)],
                        (0, 0, 18.0 + spring - 0.3), "M_Foundation")
    p.box((L / 2, 0, -0.17), (L + 2.0, W, 0.34), "M_Foundation")
    for s_ in (-1, 1):
        y = s_ * (W / 2 - 0.2)
        p.box((L / 2, y, 0.5), (L + 0.6, 0.36, 1.0), "M_Wall_Fieldstone")
        x = -0.35
        while x < L + 0.3:                       # nakrywa z osobnych płyt, lekko nierówna
            w = min(rnd.uniform(0.9, 1.5), L + 0.35 - x)
            p.box((x + w / 2, y + rnd.uniform(-0.015, 0.015), 1.07 + rnd.uniform(-0.008, 0.012)), (w - 0.025, 0.5, 0.17), "M_Foundation", jit=0.008)
            x += w
        for i in range(spans + 1):
            p.box((i * step, y, 0.7), (0.62, 0.62, 1.4), "M_Foundation", jit=0.015)
    cols = [((L / 2, 0, -0.3), (L + 2.0, W, 0.6))]
    cols += [((L / 2, s_ * (W / 2 - 0.2), 1.3), (L + 0.6, 0.4, 2.6)) for s_ in (-1, 1)]
    for i in range(1, spans):
        cols.append(((i * step, 0, -9.3), (pier, W, 17.4)))
    export("bridge", p, cols, bevel=0.03)


def iron_fence():
    p = Part()
    for i in range(11):
        x = -1.0 + i * 0.2
        p.box((x, 0, 0.5), (0.035, 0.035, 1.0), "iron")
        p.cone((x, 0, 1.0), (x, 0, 1.12), 0.04, 0.0, 6, "iron")
    for z in (0.2, 0.82):
        p.box((0, 0, z), (2.0, 0.045, 0.05), "iron")
    export("iron_fence", p, [((0, 0, 0.55), (2.02, 0.1, 1.1))], bevel=0.007)   # cienkie pręty: faza węższa niż pół pręta


os.makedirs(OUT, exist_ok=True)
fence()
wall()
scarecrow()
lantern_post()
haystack()
sheaf()
cart()
plough()
wheelbarrow()
dead_tree("dead_tree_crows", 5, 3)
dead_tree("dead_tree_bare", 9, 0)
windmill()
windmill_sails()
farmhouse()
for i in range(3):
    headstone("headstone_%d" % i, i)
shrine()
iron_fence()
bridge()
reeds()
