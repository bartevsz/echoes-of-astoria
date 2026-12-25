# Generator potworów areny: GHUL i TOPIELEC. Inspiracja: koncepty użytkownika (assets/concepts/ghul_concept.png,
# topielec_concept.png) i claude/kierunek-artystyczny-postaci.md — żadne piksele z konceptów nie są używane.
# Low-poly z gładkimi normalnymi: bryły każdej części są sumowane voxel remeshem, rzeźbione polem przemieszczeń
# (żebra, mięśnie, oczodoły, zmarszczki, obrzęk), decymowane (budżet ok. 20 tys. trójkątów na potwora) i teksturowane atlasem rysowanym od nowa
# (monster_textures.py: albedo, normalna z pola wysokości, szorstkość); okluzja w kolorach wierzchołków.
# Ciało to JEDNA ciągła siatka (kolce, pazury, palce, wargi, narośle i nasady płetw wtopione remeshem), skinowana
# do kości o nazwach części. Tylko cienkie płaty (tkanina, błony, włosy, sieć), zęby i oczy to osobne ścianki.
# Uruchomienie: blender -b --python assets/blender/generate_monsters.py [-- --out <katalog>] [--preview <katalog>]
#
# Konwencja osi (Blender Z-up, +Y = przód stworzenia; eksport glTF Y-up daje przód w -Z, czyli „do przodu” w Godot):
#   szkielet „Rig”, kości (pionowe, więc bez obrotu spoczynkowego): Root > Pelvis > (Torso > (Head > Jaw,
#   ArmL > ForeL, ArmR > ForeR), LegL > ShinL > FootL, LegR > ShinR > FootR, ClothF, ClothB). Animuje je proceduralnie
#   scripts/ai/arena_monster.gd (obroty kości przez węzły pośrednie). Siatka „Body”.
#   Węzły puste na kościach: Marker_Mouth, Marker_Eyes, Marker_Hit, Marker_Claw_L/R.
#   Współrzędne w tym pliku są w układzie świata pozy spoczynkowej; „s” = strona: +1 prawa, -1 lewa.
import math
import os
import random
import sys
import tempfile

import bpy
import bmesh
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree
from mathutils.kdtree import KDTree

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import monster_textures as T  # noqa: E402

OUT_DIR = os.path.join(HERE, "..", "models", "monsters")
UP = Vector((0, 0, 1))


def V(x, y, z):
    return Vector((x, y, z))


def mix(a, b, t):
    t = max(0.0, min(1.0, t))
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


def lin(c):
    """sRGB 0-255 -> liniowe (kolory materiałów podglądu)."""
    return tuple((v / 255.0) ** 2.2 for v in c) + (1.0,)


def rgb01(c):
    return (c[0] / 255.0, c[1] / 255.0, c[2] / 255.0, 1.0)


# ---------------------------------------------------------------- bryły (sumowane remeshem)


def add_ball(bm, center, radii, rot=(0.0, 0.0, 0.0)):
    r = radii if isinstance(radii, (tuple, list)) else (radii, radii, radii)
    res = bmesh.ops.create_icosphere(bm, subdivisions=3, radius=1.0)
    m = Matrix.Translation(Vector(center)) @ Matrix.Rotation(rot[2], 4, "Z") @ Matrix.Rotation(rot[1], 4, "Y") @ Matrix.Rotation(rot[0], 4, "X")
    for v in res["verts"]:
        v.co = m @ Vector((v.co.x * r[0], v.co.y * r[1], v.co.z * r[2]))


def ring(c, d, rx, ry, sides, phase=0.0):
    d = d.normalized()
    ref = V(0, 1, 0) if abs(d.y) < 0.9 else V(1, 0, 0)
    a = d.cross(ref).normalized()
    b = d.cross(a).normalized()
    out = []
    for i in range(sides):
        ang = 2.0 * math.pi * i / sides + phase
        out.append(c + a * math.cos(ang) * rx + b * math.sin(ang) * ry)
    return out


def tube_faces(bm, pts, radii, sides, cap=True, squash=1.0):
    """Rura wzdłuż łamanej; zwraca listę ścianek."""
    pts = [Vector(p) for p in pts]
    rows = []
    for i, c in enumerate(pts):
        if i == 0:
            d = pts[1] - c
        elif i == len(pts) - 1:
            d = c - pts[i - 1]
        else:
            d = (pts[i + 1] - c).normalized() + (c - pts[i - 1]).normalized()
        rows.append([bm.verts.new(p) for p in ring(c, d, radii[i], radii[i] * squash, sides)])
    faces = []
    for i in range(len(rows) - 1):
        for s in range(sides):
            s2 = (s + 1) % sides
            faces.append(bm.faces.new((rows[i][s], rows[i][s2], rows[i + 1][s2], rows[i + 1][s])))
    if cap:
        faces.append(bm.faces.new(list(reversed(rows[0]))))
        faces.append(bm.faces.new(rows[-1]))
    return faces


def add_limb(bm, pts, radii, ball_ends=True):
    tube_faces(bm, pts, radii, 12)
    if ball_ends:
        for p, r in zip(pts, radii):
            add_ball(bm, p, r * 0.98)


# ---------------------------------------------------------------- część modelu


SOLID = (T.SKIN, T.BONE, T.CLAW, T.FINSPINE, T.SINEW, T.LIP, T.TONGUE, T.BARNACLE)  # wtapiane w jedną bryłę
MIN_R = 0.0042  # cieńsze elementy zniknęłyby w remeshu


class Part:
    """Część = kość. Bryły (skóra, kolce, pazury, palce, wargi, narośle) trafiają do wspólnej siatki całego ciała;
    cienkie płaty (tkanina, błony, włosy, sieć, zęby, oczy) są osobną geometrią przypiętą do kości."""

    def __init__(self, name, pivot, parent, mats, seed):
        self.name = name
        self.pivot = Vector(pivot)
        self.parent = parent
        self.bm = bmesh.new()  # płaty
        self.solid = bmesh.new()  # bryły ciała
        self.col = self.bm.loops.layers.float_color.new("Col")
        self.tag = self.bm.faces.layers.int.new("tag")
        self.dp = self.bm.verts.layers.float_vector.new("dp")
        self.prims = []  # narośla do namalowania na bryle: (punkty, promienie, rodzaj, kolor, zanik_u_nasady)
        self.disp = None
        self.rng = random.Random(seed)
        self.bvh = None
        self.face_verts = []

    def flesh(self, shapes, voxel, tris, smooth=2, disp=None):
        """Bryły skóry części. Podglądowa powierzchnia (remesh + rzeźba) służy tylko do rzutowania detali."""
        src = bmesh.new()
        shapes(src)
        mesh = bpy.data.meshes.new(self.name + "_flesh")
        src.to_mesh(mesh)
        src.free()
        self.solid.from_mesh(mesh)
        obj = bpy.data.objects.new(mesh.name, mesh)
        bpy.context.scene.collection.objects.link(obj)
        rm = obj.modifiers.new("remesh", "REMESH")
        rm.mode = "VOXEL"
        rm.voxel_size = max(voxel, 0.006)
        sm = obj.modifiers.new("smooth", "SMOOTH")
        sm.factor = 0.5
        sm.iterations = smooth
        deps = bpy.context.evaluated_depsgraph_get()
        high = bpy.data.meshes.new_from_object(obj.evaluated_get(deps))
        bpy.data.objects.remove(obj)
        if disp is not None:
            self.disp = disp
            co, no = mesh_arrays(high)
            co += no * disp(co, no)[:, None]
            high.vertices.foreach_set("co", co.astype(np.float32).ravel())
            high.update()
        prev = bmesh.new()
        prev.from_mesh(high)
        bpy.data.meshes.remove(high)
        prev.normal_update()
        self.bvh = BVHTree.FromBMesh(prev)
        prev.free()

    def surface(self, origin, target, offset=0.0):
        """Rzut na skórę: promień od origin w stronę target. Zwraca (punkt, normalna) albo (target, kierunek)."""
        o = Vector(origin)
        d = Vector(target) - o
        d.normalize()
        hit, nor, _i, _dist = self.bvh.ray_cast(o, d)
        if hit is None:
            return Vector(target), -d
        return hit + nor * offset, nor

    def _finish(self, faces, color, tag, jitter):
        shades = {}
        for f in faces:
            f[self.tag] = tag
            f.smooth = True
            for loop in f.loops:
                if loop.vert not in shades:
                    shades[loop.vert] = 1.0 + self.rng.uniform(-jitter, jitter) * 0.6
                loop[self.col] = rgb01(tuple(x * shades[loop.vert] for x in color))

    def face(self, pts, color, tag=T.CLOTH, jitter=0.08):
        verts = [self.bm.verts.new(Vector(p)) for p in pts]
        self.face_verts.extend(verts)
        f = self.bm.faces.new(verts)
        self._finish([f], color, tag, jitter)

    def tube(self, pts, radii, color, tag=T.SKIN, sides=6, jitter=0.08, cap=True, squash=1.0, fade=False):
        if tag in SOLID:
            rad = [max(r, MIN_R) for r in radii]
            faces = tube_faces(self.solid, pts, rad, max(sides, 6), True, max(squash, 0.55))
            bmesh.ops.recalc_face_normals(self.solid, faces=faces)
            if tag != T.SKIN:
                self.prims.append((np.array([tuple(q) for q in pts]), np.array(rad), tag, np.array(color) / 255.0, fade))
            return
        faces = tube_faces(self.bm, pts, radii, sides, cap, squash)
        self._finish(faces, color, tag, jitter)
        bmesh.ops.recalc_face_normals(self.bm, faces=faces)

    def spike(self, base, tip, radius, color, tag=T.BONE, sides=5, bend=None, squash=1.0, color_base=None):
        """Stożek (opcjonalnie zakrzywiony przez punkt `bend`); w bryle wyrasta płynnie ze skóry."""
        base, tip = Vector(base), Vector(tip)
        mid = Vector(bend) if bend is not None else base.lerp(tip, 0.5)
        q1 = base.lerp(mid, 0.5) + (mid - base.lerp(tip, 0.5)) * 0.25
        q3 = mid.lerp(tip, 0.5) + (mid - base.lerp(tip, 0.5)) * 0.25
        pts, rad = [base, q1, mid, q3, tip], [radius, radius * 0.8, radius * 0.56, radius * 0.3, radius * 0.04]
        if tag == T.TOOTH:
            self.tube([base, mid, tip], [radius, radius * 0.6, radius * 0.06], color, tag, 4, cap=False, squash=squash)
            return
        if tag in SOLID and tag != T.SKIN:
            solid_rad = [radius * 1.25, radius * 0.9, radius * 0.6, radius * 0.36, radius * 0.1]
            self.tube(pts[:3], solid_rad[:3], color_base or color, tag, sides, squash=squash, fade=True)
            self.tube(pts[2:], solid_rad[2:], color, tag, sides, squash=squash)
            return
        self.tube(pts, rad, color, tag, sides, squash=squash)

    def ball(self, center, radii, color, tag=T.SKIN, subdiv=1, mat_eye=False):
        r = radii if isinstance(radii, (tuple, list)) else (radii, radii, radii)
        solid = not mat_eye and tag in SOLID
        bm = self.solid if solid else self.bm
        res = bmesh.ops.create_icosphere(bm, subdivisions=max(subdiv, 2) if solid else subdiv, radius=1.0)
        verts = set(res["verts"])
        for v in verts:
            v.co = Vector(center) + Vector((v.co.x * r[0], v.co.y * r[1], v.co.z * r[2]))
        if solid:
            if tag != T.SKIN:
                c = np.array(center)
                self.prims.append((np.array([c, c + (0, 0, 1e-5)]), np.array([max(r)] * 2), tag, np.array(color) / 255.0, False))
            return
        faces = list({f for v in verts for f in v.link_faces})
        self._finish(faces, color, EYE_TAG if mat_eye else tag, 0.03)

    def build(self, objs, lean=0.0):
        """Ustala przekształcenie części (garb i przesunięcie stawu) i dodaje ją do listy do złożenia."""
        shift = SHIFT.get(self.parent, Vector((0, 0, 0))).copy()
        if self.parent in LEAN:
            pp, rot = LEAN[self.parent]
            shift += rot @ (self.pivot - pp) - (self.pivot - pp)
        loose = [v for v in self.face_verts if v.is_valid]
        if loose:
            bmesh.ops.remove_doubles(self.bm, verts=loose, dist=1e-5)
            sheets = list({f for v in self.face_verts if v.is_valid for f in v.link_faces})
            bmesh.ops.recalc_face_normals(self.bm, faces=sheets)
        bmesh.ops.triangulate(self.bm, faces=self.bm.faces[:])
        for v in self.bm.verts:
            v[self.dp] = v.co
        rot_own = Matrix.Rotation(-lean, 3, "X")
        self.rot = np.array(rot_own)
        self.design_pivot = np.array(self.pivot)
        self.shift = np.array(shift)
        for bm in (self.bm, self.solid):
            for v in bm.verts:
                v.co = rot_own @ (v.co - self.pivot) + self.pivot + shift
        SHIFT[self.name] = shift
        if lean != 0.0:
            LEAN[self.name] = (self.pivot.copy(), rot_own)
        self.pivot = self.pivot + shift
        objs[self.name] = (None, self.pivot)
        PARTS.append(self)

    # świat <-> przestrzeń projektowa (przed garbem)
    def to_design(self, p):
        return (p - self.design_pivot - self.shift) @ self.rot + self.design_pivot


EYE_TAG = 99
FLESH_SCALE = 1.0
SHIFT = {}  # nazwa części -> przesunięcie wynikające z przechyłu przodków
LEAN = {}  # nazwa części -> (staw przed przesunięciem, obrót)
PARTS = []
MARKERS = []  # (nazwa, kość, pozycja w świecie)
SLOTS = None


def mesh_arrays(me):
    n = len(me.vertices)
    co = np.empty(n * 3, np.float32)
    no = np.empty(n * 3, np.float32)
    me.vertices.foreach_get("co", co)
    me.vertex_normals.foreach_get("vector", no)
    return co.reshape(-1, 3).astype(float), no.reshape(-1, 3).astype(float)


def empty(name, objs, parent, world):
    MARKERS.append((name, parent, Vector(world) + SHIFT.get(parent, Vector((0, 0, 0)))))


def new_root():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    SHIFT.clear()
    LEAN.clear()
    PARTS.clear()
    MARKERS.clear()
    return {"Root": (None, Vector((0, 0, 0)))}


def sides_of(s):
    return "R" if s > 0 else "L"


# ---------------------------------------------------------------- wspólne elementy


def tattered_flap(part, top_l, top_r, drop, out, cols, rows, color, dark, seed, tag=T.CLOTH):
    """Poszarpana płachta: fałdy, rozdarcia (brakujące oczka u dołu), dolny brzeg w nierówne zęby."""
    rng = random.Random(seed)
    top_l, top_r, out = Vector(top_l), Vector(top_r), Vector(out)
    grid = []
    for i in range(cols + 1):
        u = i / cols
        top = top_l.lerp(top_r, u)
        center = 1.0 - abs(u - 0.5) * 2.0
        length = drop * (0.6 + 0.4 * center) * (1.0 if i % 2 else rng.uniform(0.6, 0.82)) * rng.uniform(0.86, 1.12)
        fold = 0.016 if i % 2 else -0.012
        col = []
        for j in range(rows + 1):
            t = j / rows
            p = top + V(0, 0, -length * t) + out * math.sin(t * 2.2) + out.normalized() * (fold * min(1.0, t * 2.5) + (rng.uniform(-0.006, 0.008) if j else 0))
            p.x *= 1.0 - 0.18 * t
            col.append(p)
        grid.append(col)
    for i in range(cols):
        for j in range(rows):
            if j >= rows - 2 and rng.random() < 0.13:
                continue
            c = mix(color, dark, (j / rows) * 0.7 + rng.uniform(-0.1, 0.2))
            part.face([grid[i][j], grid[i + 1][j], grid[i + 1][j + 1], grid[i][j + 1]], c, tag)


def belt(part, center, rx, ry, radius, color, sides=20):
    c = Vector(center)
    pts = [c + V(math.cos(a) * rx, math.sin(a) * ry, 0.012 * math.sin(a * 3)) for a in [2 * math.pi * i / sides for i in range(sides + 1)]]
    part.tube(pts, [radius] * len(pts), color, T.LEATHER, sides=5, cap=False, squash=0.6)


def claw(part, base, direction, curl, length, radius, color, color_base):
    b = Vector(base)
    d = Vector(direction).normalized()
    c = Vector(curl)
    part.spike(b, b + d * length + c, radius, color, T.CLAW, 6, bend=b + d * length * 0.62 - c * 0.35, color_base=color_base, squash=0.7)


def finger(part, pts, radii, color, sides=7):
    """Palec z kostkami: zgrubienia w stawach, cieńsze paliczki."""
    path, rad = [Vector(pts[0])], [radii[0]]
    for i in range(1, len(pts)):
        a, b = Vector(pts[i - 1]), Vector(pts[i])
        path += [a.lerp(b, 0.5), a.lerp(b, 0.86), b]
        rad += [radii[i] * 0.74, radii[i] * 1.02, radii[i] * (1.18 if i < len(pts) - 1 else 0.66)]
    part.tube(path, rad, color, T.SKIN, sides=sides)


def teeth_row(part, x_half, y_front, y_back, z, down, count, fangs, length, fang_length, radius, rng, color=(206, 188, 138)):
    """Nierówny łuk zębów; down = kierunek w osi Z (-1 górne, +1 dolne). Wyrastają z wału dziąsła."""
    ridge = []
    for k in range(7):
        a = k / 3.0 - 1.0
        ridge.append(V(a * x_half * 1.08, y_front - a * a * (y_front - y_back) - 0.004, z - down * (0.006 + a * a * 0.008)))
    part.tube(ridge, [radius * 1.25] * 7, (104, 38, 40), T.LIP, 6)
    for k in range(count):
        a = (k - (count - 1) / 2.0) / ((count - 1) / 2.0)
        x = a * x_half + rng.uniform(-0.002, 0.002)
        y = y_front - a * a * (y_front - y_back)
        base = V(x, y, z - down * a * a * 0.008)
        fang = k in fangs
        h = (fang_length if fang else length) * rng.uniform(0.65, 1.2)
        tip = base + V(x * 0.09 + rng.uniform(-0.005, 0.005), 0.006 + rng.uniform(-0.004, 0.006), down * h)
        part.spike(base - V(0, 0, down * 0.006), tip, radius * (1.35 if fang else 1.0) * rng.uniform(0.85, 1.15), color, T.TOOTH, 5,
                   bend=base.lerp(tip, 0.55) + V(0, 0.006, 0))


def strand(part, pts, width, color, side_hint, ridge=0.0):
    """Mokry kosmyk: płaska, zwężająca się wstęga."""
    pts = [Vector(p) for p in pts]
    left, right = [], []
    for i, p in enumerate(pts):
        d = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]).normalized()
        side = d.cross(Vector(side_hint))
        if side.length < 0.05:
            side = d.cross(V(1, 0, 0))
        side.normalize()
        w = width * (1.0 - 0.85 * (i / (len(pts) - 1)) ** 1.5)
        left.append(p + side * w)
        right.append(p - side * w)
    if ridge <= 0.0:
        for i in range(len(pts) - 1):
            part.face([left[i], left[i + 1], right[i + 1], right[i]], color, jitter=0.18)
        return
    mid = []
    for i, p in enumerate(pts):
        side = left[i] - p
        d = pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]
        nrm = d.cross(side)
        nrm = nrm.normalized() if nrm.length > 1e-7 else V(0, 1, 0)
        if nrm.dot(Vector(side_hint)) < 0:
            nrm = -nrm
        mid.append(p + nrm * side.length * ridge)
    for i in range(len(pts) - 1):
        part.face([left[i], left[i + 1], mid[i + 1], mid[i]], color, T.HAIR, jitter=0.2)
        part.face([mid[i], mid[i + 1], right[i + 1], right[i]], tuple(x * 0.72 for x in color), T.HAIR, jitter=0.2)


# ================================================================ GHUL

G_SKIN_C = (124, 126, 100)
G_BONE = (188, 172, 130)
G_BONE_D = (118, 92, 66)
G_CLOTH = (112, 66, 40)
G_CLOTH_D = (56, 36, 26)
G_MOUTH = (84, 18, 18)
G_CLAW = (168, 148, 108)
G_CLAW_D = (74, 52, 38)

G_HY, G_HZ = 0.34, 1.405
G_EYES = [V(s * 0.043, G_HY + 0.093, G_HZ + 0.004) for s in (-1, 1)]
G_SPINE = [(0, -0.16, 0.92), (0, -0.17, 1.06), (0, -0.11, 1.21), (0, 0.01, 1.31), (0, 0.14, 1.34)]

# rany: (środek, promień) w przestrzeni projektowej
G_WOUNDS = [((0.1, 0.13, 1.2), 0.045), ((-0.2, 0.08, 1.34), 0.05), ((-0.07, 0.15, 1.3), 0.028), ((0.15, -0.14, 1.3), 0.042),
            ((0.0, -0.02, 1.08), 0.038), ((0.05, 0.39, 1.535), 0.026), ((-0.09, 0.3, 1.485), 0.026), ((0.075, 0.385, 1.35), 0.026),
            ((-0.355, 0.04, 1.085), 0.038), ((0.385, 0.03, 0.9), 0.034), ((0.41, 0.12, 0.74), 0.032), ((-0.19, 0.01, 0.69), 0.045),
            ((0.2, 0.06, 0.66), 0.03), ((-0.25, -0.02, 0.42), 0.03), ((0.25, 0.13, 0.57), 0.03)]


def g_rib_field(p, n):
    """(maska, faza -1..1) żeber klatki ghula — wspólne dla rzeźby i malowania."""
    q = p - np.array((0.0, -0.14, 1.07))
    along = q[:, 1] * 0.61 + q[:, 2] * 0.79
    front = q[:, 1] * 0.79 - q[:, 2] * 0.61
    wave = np.cos(2 * np.pi * (along + 0.38 * front + 0.12 * np.abs(p[:, 0])) / 0.05)
    mask = T.smooth(-0.015, 0.02, along) * T.smooth(0.27, 0.22, along) * T.smooth(0.025, 0.05, np.abs(p[:, 0])) * T.smooth(0.22, 0.19, np.abs(p[:, 0]))
    side = T.smooth(0.3, 0.65, np.abs(n[:, 0]))
    front_facing = T.smooth(0.25, 0.65, n[:, 1] * 0.79 - n[:, 2] * 0.61)
    dome = T.smooth(0.72, 0.4, -0.6 * n[:, 1] + 0.8 * n[:, 2])  # kopuła grzbietu: łopatki i kręgi zamiast pierścieni
    return mask * np.maximum(side, front_facing) * dome, wave


def g_torso_disp(p, n):
    mask, wave = g_rib_field(p, n)
    d = mask * (0.010 * np.maximum(wave, 0) ** 0.6 - 0.012 * np.maximum(-wave, 0))
    d -= 0.03 * np.exp(-(T.ellip(p, (0, -0.05, 1.075), (0.085, 0.11, 0.065))) ** 2) * T.smooth(-0.1, 0.5, n[:, 1])  # zapadnięty brzuch
    back = T.smooth(0.0, 0.6, n[:, 2] * 0.8 - n[:, 1] * 0.6)
    ax = np.abs(p[:, 0])
    d += back * (0.008 * np.exp(-(ax / 0.016) ** 2) - 0.012 * np.exp(-((ax - 0.04) / 0.018) ** 2))  # grzbiet i bruzdy
    for s in (-1, 1):
        d += 0.01 * np.exp(-(T.seg_dist(p, (0, 0.14, 1.3), (s * 0.19, 0.11, 1.335))[0] / 0.016) ** 2)  # obojczyk
        blade = T.poly_dist(p, [(s * 0.05, -0.1, 1.28), (s * 0.13, -0.08, 1.37), (s * 0.17, 0.02, 1.36)])
        d += 0.011 * np.exp(-(blade / 0.017) ** 2)  # łopatka
    belly_fold = np.exp(-(T.ellip(p, (0, -0.07, 1.06), (0.11, 0.13, 0.085))) ** 4)
    d += belly_fold * 0.005 * np.sin((p[:, 2] + 0.02 * T.vnoise(p * 18, 8)) * 2 * np.pi / 0.027)  # fałdy skóry na brzuchu
    return d + 0.0055 * T.fbm(p, 24, 3)


def g_limb_disp(p, n):
    return 0.0045 * T.fbm(p, 30, 5, 3, (1.0, 1.0, 0.4)) + 0.002 * T.fbm(p, 70, 6)


def g_head_disp(p, n):
    d = 0.0028 * T.fbm(p, 40, 7)
    for s in (-1, 1):
        d -= 0.03 * np.exp(-(T.ellip(p, (s * 0.043, G_HY + 0.1, G_HZ + 0.004), (0.03, 0.06, 0.025))) ** 4)  # oczodół
        d -= 0.015 * np.exp(-(T.ellip(p, (s * 0.105, G_HY + 0.02, G_HZ + 0.035), (0.03, 0.04, 0.035))) ** 2)  # skroń
        d -= 0.017 * np.exp(-(T.ellip(p, (s * 0.068, G_HY + 0.06, G_HZ - 0.048), (0.026, 0.035, 0.026))) ** 2)  # policzek
        d -= 0.014 * np.exp(-(T.ellip(p, (s * 0.011, G_HY + 0.115, G_HZ - 0.028), (0.008, 0.02, 0.015))) ** 4)  # nozdrze
    brow = np.exp(-((p[:, 2] - G_HZ - 0.068 - 0.01 * T.vnoise(p * 30, 2)) / 0.005) ** 2) + np.exp(-((p[:, 2] - G_HZ - 0.095) / 0.004) ** 2)
    d -= 0.0035 * brow * T.smooth(0.05, 0.1, p[:, 1] - G_HY + 0.02)
    return d


def g_skin(p, n):
    """(albedo, wysokość, szorstkość) skóry ghula."""
    c = np.tile(np.array(G_SKIN_C) / 255.0, (len(p), 1))
    c = T.blend(c, (84, 90, 68), T.smooth(-0.25, 0.4, T.fbm(p, 7, 11)))
    c = T.blend(c, (150, 140, 112), T.smooth(0.05, 0.45, T.fbm(p, 13, 12)))
    c = T.blend(c, (108, 76, 80), T.smooth(0.05, 0.4, T.fbm(p, 9, 13)) * 0.85)  # sinica
    c = T.blend(c, (58, 62, 40), T.smooth(0.15, 0.45, T.fbm(p, 17, 14, 2)) * 0.6)  # gnicie
    f1, _ = T.worley(p, 70, 15)
    spots = T.smooth(0.32, 0.18, f1) * T.smooth(0.0, 0.3, T.fbm(p, 8, 16))
    c = T.blend(c, (60, 44, 40), spots * 0.4)
    vein = T.veins(p, 17, 17, 0.06)
    c = T.blend(c, (62, 56, 82), vein * 0.75)
    pore = T.pores(p, 18)
    wr = T.wrinkles(p, 30, 19)
    h = 0.0018 * vein - 0.0004 * pore - 0.0018 * wr + 0.0012 * T.fbm(p, 55, 20) + 0.0004 * T.fbm(p, 160, 21)
    c = c * (1.0 - 0.22 * wr - 0.05 * pore)[:, None]
    rough = 0.6 + 0.14 * T.fbm(p, 18, 22)
    # żebra: cień między łukami, jaśniejsza napięta skóra na kościach
    mask, wave = g_rib_field(p, n)
    c = T.blend(c, (60, 40, 40), mask * T.smooth(0.1, -0.8, wave) * 0.8)
    c = T.blend(c, (168, 156, 122), mask * T.smooth(0.4, 0.95, wave) * 0.5)
    # rozdarta skóra na bokach: przez dziury widać mięso między żebrami
    torn = mask * T.smooth(0.08, 0.3, T.fbm(p, 12, 23)) * T.smooth(0.07, 0.11, np.abs(p[:, 0])) * T.smooth(0.0, -0.4, wave)
    c = T.blend(c, (86, 24, 20), torn)
    h -= 0.003 * torn
    rough = rough * (1 - torn) + 0.28 * torn
    # rany
    warp = 0.014 * T.fbm(p, 40, 24)
    for k, (s, r) in enumerate(G_WOUNDS):
        d = np.linalg.norm((p - np.array(s)) * np.array((1.0, 1.0, 0.7)), axis=1) + warp
        rim = np.exp(-((d - r * 0.72) / (r * 0.16)) ** 2)
        core = T.smooth(r * 0.72, r * 0.5, d)
        c = T.blend(c, (176, 138, 112), rim * 0.85)
        meat = np.tile(np.array((112, 36, 30)) / 255.0, (len(p), 1))
        meat = T.blend(meat, (40, 6, 8), T.smooth(-0.1, 0.4, T.fbm(p, 90, 25 + k)))
        c = c * (1 - core[:, None]) + meat * core[:, None]
        h += 0.0022 * rim - core * (0.004 - 0.0016 * T.fbm(p, 120, 26))
        rough = rough * (1 - core) + 0.24 * core
    # twarz: czarne oczodoły, nozdrza, nagie dziąsła, czerwone obwódki
    for e in G_EYES:
        d = np.sqrt((p[:, 0] - e.x) ** 2 + ((p[:, 2] - e.z) * 1.35) ** 2) + 0.005 * T.fbm(p, 60, 27)
        front = T.smooth(G_HY + 0.03, G_HY + 0.05, p[:, 1])
        c = T.blend(c, (104, 46, 44), front * T.smooth(0.05, 0.028, d) * 0.85)
        c = T.blend(c, (18, 8, 8), front * T.smooth(0.033, 0.022, d))
    for s in (-1, 1):
        hole = T.smooth(1.3, 0.8, T.ellip(p, (s * 0.011, G_HY + 0.11, G_HZ - 0.028), (0.008, 0.03, 0.015)))
        c = T.blend(c, (22, 6, 6), hole)
    head = T.smooth(G_HY - 0.03, G_HY + 0.02, p[:, 1]) * T.smooth(G_HZ - 0.02, G_HZ - 0.05, p[:, 2]) * T.smooth(1.14, 1.18, p[:, 2]) * T.smooth(0.13, 0.11, np.abs(p[:, 0]))
    gums = head * T.smooth(0.03, 0.012, np.abs(p[:, 2] - (G_HZ - 0.066)) * 0.7 + np.maximum(G_HY + 0.06 - p[:, 1], 0))
    c = T.blend(c, (96, 30, 30), gums * 0.92)
    rough = rough * (1 - gums) + 0.25 * gums
    # brud z grobu: nogi i ręce od dołu, plamy wszędzie
    low = T.smooth(0.62, 0.08, p[:, 2])
    hands = T.smooth(0.82, 0.5, p[:, 2]) * T.smooth(0.3, 0.37, np.abs(p[:, 0]))
    dirt = np.clip((np.maximum(low, hands) * 1.1 + 0.35) * T.smooth(-0.12, 0.42, T.fbm(p, 16, 28) + 0.35 * np.maximum(low, hands)), 0, 1)
    c = T.blend(c, (52, 39, 27), dirt * 0.82)
    h += 0.0009 * dirt * T.fbm(p, 140, 29)
    rough = rough * (1 - dirt) + 0.93 * dirt
    # zaschnięta krew: broda, szyja, mostek, palce
    mouth = np.exp(-(T.ellip(p, (0, G_HY + 0.09, G_HZ - 0.13), (0.075, 0.09, 0.075))) ** 4)
    chest = np.exp(-(T.ellip(p, (0, 0.1, 1.2), (0.11, 0.13, 0.13))) ** 2) * T.smooth(-0.15, 0.3, T.fbm(p, 24, 30, 3, (1, 1, 0.3)))
    fingers = T.smooth(0.55, 0.38, p[:, 2]) * T.smooth(0.3, 0.37, np.abs(p[:, 0]))
    blood = np.clip((mouth * 0.95 + chest + fingers) * T.smooth(-0.25, 0.25, T.fbm(p, 33, 31)), 0, 1)
    c = T.blend(c, (66, 14, 10), blood * 0.9)
    rough = rough * (1 - blood) + 0.34 * blood
    return c, h, np.clip(rough, 0.2, 0.95)


def build_ghul():
    objs = new_root()
    rng = random.Random(5)
    M = None
    hy, hz = G_HY, G_HZ

    # ---------------- miednica i przepaska
    pel = Part("Pelvis", (0, -0.14, 0.86), "Root", M, 11)

    def pelvis_shapes(bm):
        add_ball(bm, (0, -0.15, 0.87), (0.112, 0.086, 0.08))
        for s in (-1, 1):
            add_ball(bm, (s * 0.08, -0.165, 0.85), (0.064, 0.07, 0.072))
            add_limb(bm, [(s * 0.035, -0.1, 0.93), (s * 0.12, -0.14, 0.93)], [0.022, 0.03])  # talerze biodrowe
        add_limb(bm, [(0, -0.16, 0.87), (0, -0.155, 0.975)], [0.075, 0.062])

    pel.flesh(pelvis_shapes, 0.008, 420, disp=g_limb_disp)
    belt(pel, (0, -0.15, 0.905), 0.142, 0.118, 0.019, (80, 54, 34))
    belt(pel, (0, -0.148, 0.885), 0.146, 0.122, 0.009, (64, 46, 30))
    for s in (-1, 1):
        tattered_flap(pel, (s * 0.14, -0.07, 0.9), (s * 0.136, -0.23, 0.9), 0.3, (s * 0.085, 0, 0), 4, 4, G_CLOTH, G_CLOTH_D, 5 + s)
        tattered_flap(pel, (s * 0.056, -0.262, 0.905), (s * 0.142, -0.215, 0.9), 0.27, (s * 0.03, -0.065, 0), 4, 4, G_CLOTH, G_CLOTH_D, 15 + s)
        tattered_flap(pel, (s * 0.142, -0.085, 0.9), (s * 0.07, -0.03, 0.905), 0.25, (s * 0.035, 0.065, 0), 4, 4, G_CLOTH, G_CLOTH_D, 17 + s)
    pel.build(objs)

    cf = Part("ClothF", (0, -0.035, 0.9), "Pelvis", M, 12)
    tattered_flap(cf, (-0.12, -0.03, 0.91), (0.12, -0.03, 0.91), 0.47, (0, 0.11, 0), 9, 7, G_CLOTH, G_CLOTH_D, 7)
    cf.build(objs)
    cb = Part("ClothB", (0, -0.26, 0.9), "Pelvis", M, 13)
    tattered_flap(cb, (0.13, -0.265, 0.91), (-0.13, -0.265, 0.91), 0.44, (0, -0.075, 0), 9, 7, G_CLOTH, G_CLOTH_D, 9)
    cb.build(objs)

    # ---------------- tułów: garb, klatka jak kosz, wciągnięty brzuch
    tor = Part("Torso", (0, -0.15, 0.94), "Pelvis", M, 14)
    spine = [V(*q) for q in G_SPINE]

    def torso_shapes(bm):
        add_limb(bm, [spine[0], (0, -0.145, 1.06), (0, -0.075, 1.14)], [0.07, 0.056, 0.084])  # wychudła talia
        add_ball(bm, (0, -0.04, 1.215), (0.178, 0.146, 0.172), rot=(-0.75, 0, 0))  # klatka
        add_ball(bm, (0, 0.04, 1.27), (0.172, 0.128, 0.122), rot=(-0.5, 0, 0))
        add_limb(bm, [spine[1], spine[2], spine[3], spine[4]], [0.042, 0.06, 0.066, 0.052])  # garb
        for s in (-1, 1):
            add_limb(bm, [(s * 0.055, 0.065, 1.3), (s * 0.15, 0.055, 1.31), (s * 0.222, 0.06, 1.29)], [0.062, 0.046, 0.062])  # barki
            add_ball(bm, (s * 0.105, -0.07, 1.32), (0.075, 0.045, 0.085), rot=(-0.8, 0, s * 0.35))  # łopatki
            add_limb(bm, [(s * 0.02, 0.135, 1.25), (s * 0.18, 0.085, 1.3)], [0.024, 0.03])
            add_limb(bm, [(s * 0.1, -0.11, 1.3), (s * 0.19, 0.03, 1.27), (s * 0.21, 0.06, 1.28)], [0.045, 0.036, 0.04])  # mięsień najszerszy
            add_limb(bm, [(s * 0.035, 0.09, 1.35), (s * 0.17, 0.05, 1.325)], [0.03, 0.026])  # czworoboczny
        add_limb(bm, [(0, 0.1, 1.33), (0, 0.19, 1.36)], [0.058, 0.046])

    tor.flesh(torso_shapes, 0.0065, 2900, disp=g_torso_disp)

    def spine_at(t):
        t = max(0.0, min(0.999, t)) * (len(spine) - 1)
        i = int(t)
        c = spine[i].lerp(spine[i + 1], t - i)
        tg = (spine[i + 1] - spine[i]).normalized()
        return c, tg, V(0, -tg.z, tg.y).normalized()

    # kręgi przebijające skórę i nierówny grzebień kolców (część ułamana)
    for k in range(12):
        t = 0.05 + k * 0.079
        c, tg, nb = spine_at(t)
        p, _n = tor.surface(c + nb * 0.6, c, 0.0)
        tor.ball(p + nb * 0.002, (0.022, 0.016, 0.016), G_BONE_D, T.BONE)
        for s in (-1, 1):
            q, _n2 = tor.surface(c + nb * 0.6 + V(s * 0.035, 0, 0), c + V(s * 0.035, 0, 0), 0.0)
            tor.tube([p + nb * 0.006, q], [0.008, 0.003], G_BONE_D, T.BONE, sides=4)
        if k >= 2:
            h = (0.05 + 0.065 * math.sin((k - 2) / 9.5 * math.pi)) * rng.uniform(0.7, 1.25)
            if k in (4, 9):
                h *= 0.45  # ułamany
            side = V(rng.uniform(-0.018, 0.018), 0, 0)
            tip = p + nb * h - tg * (0.04 + h * 0.2) + side
            tor.spike(p - nb * 0.012, tip, 0.023 * rng.uniform(0.85, 1.15), G_BONE, bend=p + nb * h * 0.62 - tg * 0.005 + side * 0.3, color_base=G_BONE_D, squash=0.55)
    for s in (-1, 1):  # narośle kostne na barkach (niesymetryczne)
        spikes = ((0.12, -0.07, 1.34, 0.085), (0.18, 0.01, 1.355, 0.064), (0.235, 0.055, 1.34, 0.045)) if s < 0 else ((0.14, -0.04, 1.35, 0.058), (0.23, 0.05, 1.345, 0.082))
        for (x, y, z, h) in spikes:
            p, nn = tor.surface((s * x * 1.35, y - 0.3, z + 0.45), (s * x, y, z - 0.03), 0.0)
            tor.ball(p - nn * 0.008, (0.028, 0.026, 0.02), G_BONE_D, T.BONE)
            d = V(s * 0.3, -0.55, 0.78).normalized()
            tor.spike(p - d * 0.01, p + d * h + V(0, -0.012, -0.006), 0.022, G_BONE, bend=p + d * h * 0.62 + V(0, 0.006, 0.004), color_base=G_BONE_D, squash=0.65)
    # strzępy skóry i szmaty zwisające z żeber i barku
    for (x, z, ln, col) in ((0.19, 1.3, 0.3, G_CLOTH_D), (-0.13, 1.13, 0.14, (104, 82, 66)), (0.1, 1.1, 0.11, (112, 70, 60))):
        p, nn = tor.surface((x * 2.2, 0.55, z), (x, 0.0, z), 0.006)
        a, b = p + V(-0.022, 0, 0.012), p + V(0.022, 0, 0.004)
        m = p + V(0.004, 0.035, -ln * 0.55)
        tor.face([a, b, m + V(0.016, 0, 0.02), m + V(-0.018, 0, 0)], col)
        tor.face([m + V(-0.018, 0, 0), m + V(0.016, 0, 0.02), m + V(0.002, 0.012, -ln * 0.45)], col)
    tor.build(objs, lean=0.44)

    # ---------------- głowa
    head = Part("Head", (0, 0.17, 1.35), "Torso", M, 15)

    def head_shapes(bm):
        add_limb(bm, [(0, 0.15, 1.345), (0, 0.23, 1.375), (0, 0.29, 1.39)], [0.048, 0.037, 0.05])  # szyja
        for s in (-1, 1):
            add_limb(bm, [(s * 0.05, hy - 0.04, hz - 0.01), (s * 0.028, 0.2, 1.345)], [0.016, 0.018])  # ścięgna szyi
        add_ball(bm, (0, hy - 0.022, hz + 0.048), (0.102, 0.128, 0.104), rot=(-0.18, 0, 0))  # mózgoczaszka
        for s in (-1, 1):
            add_limb(bm, [(s * 0.008, hy + 0.11, hz + 0.028), (s * 0.05, hy + 0.104, hz + 0.042), (s * 0.085, hy + 0.066, hz + 0.034)], [0.019, 0.021, 0.015])  # łuk brwiowy
            add_limb(bm, [(s * 0.04, hy + 0.092, hz - 0.028), (s * 0.075, hy + 0.066, hz - 0.024), (s * 0.092, hy + 0.0, hz - 0.012)], [0.017, 0.022, 0.014])  # jarzma
        add_limb(bm, [(0, hy + 0.1, hz + 0.018), (0, hy + 0.112, hz - 0.022)], [0.014, 0.017])
        add_ball(bm, (0, hy + 0.068, hz - 0.052), (0.05, 0.056, 0.027))  # szczęka górna
        add_ball(bm, (0, hy + 0.04, hz - 0.012), (0.058, 0.064, 0.052))

    head.flesh(head_shapes, 0.0045, 1800, smooth=1, disp=g_head_disp)
    for i, s in enumerate((-1, 1)):
        p, _n = head.surface((s * 0.043, hy + 0.5, hz + 0.004), (s * 0.043, hy, hz + 0.004), 0.0)
        e = V(p.x, p.y + 0.004, p.z)
        head.ball(e, (0.0105, 0.009, 0.0085), (255, 255, 255), subdiv=2, mat_eye=True)
        for up, col in ((1, (112, 92, 80)), (-1, (116, 66, 60))):  # powieki
            lid = [e + V(math.cos(a) * 0.018, 0.004 + math.sin(a) * 0.005, up * math.sin(a) * 0.012 - 0.001) for a in [math.pi * k / 6 for k in range(7)]]
            head.tube(lid, [0.003, 0.0048, 0.0056, 0.006, 0.0056, 0.0048, 0.003], col, T.LIP, sides=5, cap=False)
    teeth_row(head, 0.046, hy + 0.114, hy + 0.066, hz - 0.064, -1, 12, (3, 8), 0.022, 0.058, 0.0052, rng)
    for s in (-1, 1):  # uszy: spiczaste, poszarpane
        b = V(s * 0.096, hy - 0.022, hz + 0.028)
        tip = b + V(s * 0.052, -0.085, 0.066)
        head.spike(b - V(s * 0.006, 0, 0), tip, 0.026, G_SKIN_C, T.SKIN, 7, bend=b + V(s * 0.036, -0.03, 0.022), squash=0.3)
        low = b + V(s * 0.022, -0.02, -0.022)
        head.face([b + V(s * 0.008, 0.008, 0.012), tip.lerp(b, 0.3) + V(s * 0.004, 0, 0.004), low], (128, 82, 74), T.SINEW)
    head.ball((0, hy + 0.025, hz - 0.076), (0.04, 0.045, 0.034), G_MOUTH, T.MOUTH, 2)
    for s in (-1, 1):  # rzadkie, zlepione kosmyki
        for k in range(5):
            p, nn = head.surface((s * (0.06 + 0.012 * k), hy - 0.4, hz + 0.1 - 0.02 * k), (s * 0.03, hy - 0.02, hz + 0.05 - 0.01 * k), 0.001)
            q = p + nn * 0.02 + V(0, -0.025, -0.02)
            strand(head, [p, q, q + V(s * 0.008, -0.012, -0.05 - 0.012 * (k % 3))], 0.0022, (92, 84, 66), nn)
    head.build(objs)

    jaw = Part("Jaw", (0, hy, hz - 0.052), "Head", M, 16)
    chin = V(0, hy + 0.072, hz - 0.19)

    def jaw_shapes(bm):
        for s in (-1, 1):
            add_limb(bm, [(s * 0.063, hy + 0.006, hz - 0.052), (s * 0.055, hy + 0.012, hz - 0.122), (s * 0.028, hy + 0.062, hz - 0.176), chin],
                     [0.019, 0.022, 0.016, 0.019])
        add_ball(bm, chin + V(0, 0.002, -0.004), (0.026, 0.019, 0.018))

    jaw.flesh(jaw_shapes, 0.004, 460, smooth=1, disp=g_limb_disp)
    jaw.face([(-0.052, hy + 0.018, hz - 0.122), (0.052, hy + 0.018, hz - 0.122), (0.022, hy + 0.064, hz - 0.171), (-0.022, hy + 0.064, hz - 0.171)], G_MOUTH, T.MOUTH)
    for s in (-1, 1):  # rozerwane policzki: ścięgna między szczękami
        for k, (yy, zz) in enumerate(((0.026, -0.112), (0.046, -0.136), (0.06, -0.152))):
            a, b = V(s * 0.052, hy + yy + 0.004, hz - 0.062 - 0.004 * k), V(s * (0.05 - 0.011 * k), hy + yy - 0.004, hz + zz)
            jaw.tube([a, a.lerp(b, 0.5) + V(s * 0.006, -0.004, 0), b], [0.0055, 0.0028, 0.0052], (122, 52, 46), T.SINEW, sides=5)
        jaw.face([(s * 0.06, hy + 0.006, hz - 0.055), (s * 0.052, hy + 0.034, hz - 0.066), (s * 0.052, hy + 0.018, hz - 0.12)], (100, 44, 40), T.SINEW)
    jaw.tube([(0, hy + 0.016, hz - 0.122), (0, hy + 0.055, hz - 0.142), (0.004, hy + 0.092, hz - 0.162), (0.008, hy + 0.108, hz - 0.198)], [0.018, 0.016, 0.009, 0.003], (132, 48, 50), T.TONGUE, squash=0.4)
    teeth_row(jaw, 0.036, hy + 0.078, hy + 0.046, hz - 0.17, 1, 10, (2, 7), 0.019, 0.048, 0.0048, rng)
    jaw.build(objs)

    # ---------------- ręce
    claw_tips = {}
    for s in (-1, 1):
        n = sides_of(s)
        sh, el, wr = V(s * 0.228, 0.065, 1.29), V(s * 0.395, 0.0, 0.92), V(s * 0.415, 0.215, 0.575)
        arm = Part("Arm" + n, sh, "Torso", M, 20 + s)

        def arm_shapes(bm, s=s, sh=sh, el=el):
            add_ball(bm, sh + V(s * 0.012, 0, -0.005), (0.068, 0.062, 0.07))
            a, b = sh.lerp(el, 0.3), sh.lerp(el, 0.66)
            add_limb(bm, [sh, a, b, el], [0.064, 0.05, 0.038, 0.035])
            add_limb(bm, [sh.lerp(el, 0.25) + V(0, 0.022, 0), sh.lerp(el, 0.5) + V(0, 0.028, 0), sh.lerp(el, 0.78) + V(0, 0.008, 0)], [0.032, 0.048, 0.018])  # biceps
            add_limb(bm, [sh.lerp(el, 0.2) + V(0, -0.022, 0), el + V(0, -0.028, 0.01)], [0.036, 0.026])  # triceps
            add_ball(bm, el + V(0, -0.028, 0), 0.032)  # wyrostek łokciowy

        arm.flesh(arm_shapes, 0.0055, 560, disp=g_limb_disp)
        arm.build(objs)

        fore = Part("Fore" + n, el, "Arm" + n, M, 30 + s)
        palm = wr + V(s * 0.004, 0.035, -0.075)

        def fore_shapes(bm, s=s, el=el, wr=wr, palm=palm):
            add_ball(bm, el, 0.035)
            add_limb(bm, [el + V(s * 0.016, 0, 0), el.lerp(wr, 0.28) + V(s * 0.02, 0.006, 0), el.lerp(wr, 0.68) + V(s * 0.012, 0, 0), wr + V(s * 0.016, 0, 0)], [0.031, 0.049, 0.026, 0.025])  # promień
            add_limb(bm, [el + V(-s * 0.014, -0.016, 0), el.lerp(wr, 0.4) + V(-s * 0.016, -0.008, 0), wr + V(-s * 0.014, -0.004, 0)], [0.034, 0.028, 0.022])  # łokciowa
            add_limb(bm, [wr, palm], [0.026, 0.022])
            for k in range(4):
                kx = (k - 1.5) * 0.03
                add_limb(bm, [wr + V(kx * 0.3, 0, 0), palm + V(kx * 1.25, 0.012, -0.012)], [0.015, 0.018])  # śródręcze

        fore.flesh(fore_shapes, 0.0048, 820, smooth=1, disp=g_limb_disp)
        low = []
        for k in range(4):
            kx = (k - 1.5) * 0.042
            ln = (0.88, 1.04, 1.0, 0.82)[k]
            b0 = palm + V(kx * 0.9, 0.012, -0.012)
            b1 = b0 + V(kx * 0.55 + s * 0.004, 0.058 * ln, -0.07 * ln)
            b2 = b1 + V(kx * 0.3, 0.022 * ln, -0.062 * ln)
            b3 = b2 + V(kx * 0.1, -0.006, -0.042 * ln)
            finger(fore, [b0, b1, b2, b3], [0.018, 0.0165, 0.0135, 0.011], (132, 100, 82))
            claw(fore, b3 + V(0, 0, 0.006), (0.0, 0.3, -1.0), (0, -0.036, 0.008), 0.092, 0.012, G_CLAW, G_CLAW_D)
            low.append(b3)
        t0 = wr + V(-s * 0.028, 0.025, -0.035)
        t1 = t0 + V(-s * 0.032, 0.065, -0.045)
        t2 = t1 + V(-s * 0.004, 0.032, -0.056)
        finger(fore, [t0, t1, t2], [0.021, 0.017, 0.012], (132, 100, 82))
        claw(fore, t2, (0.0, 0.3, -1.0), (0, -0.028, 0.006), 0.072, 0.012, G_CLAW, G_CLAW_D)
        fore.build(objs)
        claw_tips[n] = low[1] + V(0, 0.0, -0.085)

    # ---------------- nogi
    for s in (-1, 1):
        n = sides_of(s)
        hip, knee, hock, toe = V(s * 0.115, -0.15, 0.84), V(s * 0.25, 0.12, 0.56), V(s * 0.25, -0.17, 0.22), V(s * 0.27, -0.02, 0.042)
        leg = Part("Leg" + n, hip, "Pelvis", M, 40 + s)

        def leg_shapes(bm, s=s, hip=hip, knee=knee):
            add_limb(bm, [hip, hip.lerp(knee, 0.34), hip.lerp(knee, 0.72), knee], [0.082, 0.068, 0.046, 0.046])
            add_limb(bm, [hip.lerp(knee, 0.1) + V(0, 0.028, 0.012), hip.lerp(knee, 0.5) + V(0, 0.028, 0.014), knee + V(0, 0.008, 0.02)], [0.044, 0.054, 0.022])  # czworogłowy
            add_limb(bm, [hip.lerp(knee, 0.1) + V(0, -0.024, -0.012), knee + V(0, -0.026, -0.008)], [0.04, 0.016])
            add_ball(bm, knee + V(0, 0.022, 0.004), 0.036)  # rzepka

        leg.flesh(leg_shapes, 0.0065, 520, disp=g_limb_disp)
        leg.build(objs)

        shin = Part("Shin" + n, knee, "Leg" + n, M, 50 + s)

        def shin_shapes(bm, knee=knee, hock=hock):
            add_limb(bm, [knee, knee.lerp(hock, 0.3), knee.lerp(hock, 0.7), hock], [0.047, 0.04, 0.031, 0.034])
            add_limb(bm, [knee.lerp(hock, 0.08) + V(0, -0.022, -0.008), knee.lerp(hock, 0.32) + V(0, -0.036, -0.012), knee.lerp(hock, 0.62) + V(0, -0.012, -0.004)], [0.034, 0.045, 0.016])  # łydka
            add_limb(bm, [knee.lerp(hock, 0.55) + V(0, -0.028, 0), hock + V(0, -0.026, 0.004)], [0.01, 0.014])  # ścięgno
            add_ball(bm, hock + V(0, -0.016, 0), 0.03)

        shin.flesh(shin_shapes, 0.0055, 440, disp=g_limb_disp)
        shin.build(objs)

        foot = Part("Foot" + n, hock, "Shin" + n, M, 60 + s)

        def foot_shapes(bm, s=s, hock=hock, toe=toe):
            add_limb(bm, [hock, hock.lerp(toe, 0.55), toe], [0.035, 0.032, 0.042])
            add_limb(bm, [hock + V(0, -0.016, 0), hock.lerp(toe, 0.7) + V(0, -0.012, 0)], [0.018, 0.014])
            for k in range(4):
                kx = (k - 1.5) * 0.052 + s * 0.008
                add_limb(bm, [hock.lerp(toe, 0.6) + V(kx * 0.25, 0, 0), toe + V(kx * 0.6, 0.012, 0.002)], [0.012, 0.022])

        foot.flesh(foot_shapes, 0.0048, 440, smooth=1, disp=g_limb_disp)
        for k in range(4):
            kx = (k - 1.5) * 0.052 + s * 0.008
            b0 = toe + V(kx * 0.6, 0.008, 0.002)
            b1 = toe + V(kx * 0.92, 0.048, 0.006)
            b2 = toe + V(kx * 1.05, 0.086, -0.01)
            finger(foot, [b0, b1, b2], [0.022, 0.019, 0.014], (120, 92, 76), sides=6)
            claw(foot, b2, (kx * 0.5, 1.0, 0.1), (0, 0, -0.034), 0.068, 0.0105, G_CLAW, G_CLAW_D)
        foot.build(objs)

    empty("Marker_Mouth", objs, "Head", (0, hy + 0.11, hz - 0.11))
    empty("Marker_Eyes", objs, "Head", (0, hy + 0.11, hz))
    empty("Marker_Hit", objs, "Root", (0, 0, 0.95))
    for n, p in claw_tips.items():
        empty("Marker_Claw_" + n, objs, "Fore" + n, p)
    return objs


# ================================================================ TOPIELEC

# Decyzja użytkownika (B170): topielec szczupły, żylasty i morskozielony jak w koncepcie.
T_SKIN_C = (82, 116, 100)
T_FIN_C = (138, 134, 80)
T_FIN_DC = (58, 86, 66)
T_SPINE_C = (196, 186, 132)
T_HAIR_C = (44, 62, 30)
T_HAIR_L = (108, 118, 54)
T_CLOTH = (96, 82, 52)
T_CLOTH_D = (46, 40, 26)
T_NET = (158, 138, 94)
T_MOUTH = (82, 28, 34)
T_CLAW = (132, 126, 90)
T_CLAW_D = (38, 48, 36)

T_HY, T_HZ = 0.235, 1.665
T_EYES = [V(s * 0.046, T_HY + 0.092, T_HZ + 0.014) for s in (-1, 1)]
T_SPLITS = [((-0.19, 0.09, 1.43), 0.04), ((0.1, 0.13, 1.17), 0.034), ((0.36, 0.03, 1.31), 0.035), ((-0.23, 0.11, 0.7), 0.035)]


def t_torso_disp(p, n):
    ax = np.abs(p[:, 0])
    front = T.smooth(-0.1, 0.5, n[:, 1])
    ribzone = T.smooth(1.13, 1.17, p[:, 2]) * T.smooth(1.37, 1.33, p[:, 2]) * T.smooth(0.035, 0.075, ax)
    wave = np.cos(2 * np.pi * (p[:, 2] + 0.45 * ax - 0.1 * p[:, 1]) / 0.052)
    d = ribzone * (0.0095 * np.maximum(wave, 0) ** 0.7 - 0.0095 * np.maximum(-wave, 0))
    d -= 0.011 * front * np.exp(-(ax / 0.012) ** 2) * T.smooth(1.02, 1.06, p[:, 2]) * T.smooth(1.46, 1.4, p[:, 2])  # kresa i mostek
    d -= 0.009 * front * np.exp(-((p[:, 2] - 1.335 - 0.55 * np.maximum(ax - 0.05, 0)) / 0.012) ** 2) * T.smooth(0.2, 0.15, ax)  # dolny brzeg piersi
    absz = front * T.smooth(0.1, 0.075, ax) * T.smooth(1.02, 1.05, p[:, 2]) * T.smooth(1.22, 1.19, p[:, 2])
    d -= 0.006 * absz * np.exp(-(np.sin((p[:, 2] - 1.02) * np.pi / 0.062) / 0.3) ** 2)  # przedziały mięśni brzucha
    d -= 0.011 * np.exp(-(T.ellip(p, (0, 0.11, 1.07), (0.011, 0.07, 0.015))) ** 2)  # pępek
    for sg in (-1, 1):
        d += 0.012 * np.exp(-(T.seg_dist(p, (sg * 0.012, 0.165, 1.485), (sg * 0.19, 0.11, 1.52))[0] / 0.015) ** 2)  # obojczyk
        d -= 0.008 * np.exp(-(T.ellip(p, (sg * 0.075, 0.14, 1.52), (0.05, 0.05, 0.022))) ** 2)  # dołek nad obojczykiem
    back = T.smooth(0.0, 0.6, -n[:, 1])
    d += back * (-0.012 * np.exp(-((ax - 0.035) / 0.02) ** 2))
    return d + 0.0045 * T.fbm(p, 18, 41) + 0.002 * T.fbm(p, 46, 42)


def t_limb_disp(p, n):
    return 0.0045 * T.fbm(p, 24, 43, 3, (1.0, 1.0, 0.35)) + 0.0018 * T.fbm(p, 60, 44)  # podłużne ścięgna


def t_head_disp(p, n):
    d = 0.005 * T.fbm(p, 30, 45)
    for s in (-1, 1):
        d -= 0.022 * np.exp(-(T.ellip(p, (s * 0.046, T_HY + 0.1, T_HZ + 0.014), (0.031, 0.06, 0.027))) ** 4)
        d -= 0.012 * np.exp(-(T.ellip(p, (s * 0.072, T_HY + 0.055, T_HZ - 0.04), (0.025, 0.035, 0.022))) ** 2)
        d -= 0.009 * np.exp(-(T.ellip(p, (s * 0.011, T_HY + 0.118, T_HZ - 0.012), (0.005, 0.02, 0.011))) ** 4)
    fold = np.exp(-((p[:, 2] - T_HZ - 0.078 - 0.012 * T.vnoise(p * 25, 4)) / 0.006) ** 2) + np.exp(-((p[:, 2] - T_HZ - 0.104) / 0.005) ** 2)
    d -= 0.005 * fold * T.smooth(0.04, 0.09, p[:, 1] - T_HY)
    gill = T.smooth(T_HY - 0.01, T_HY - 0.04, p[:, 1]) * T.smooth(T_HZ - 0.02, T_HZ - 0.05, p[:, 2]) * T.smooth(0.03, 0.05, np.abs(p[:, 0]))
    d -= 0.006 * gill * np.maximum(np.sin((p[:, 2] - p[:, 1] * 0.8) * 2 * np.pi / 0.026), 0)
    return d


def t_skin(p, n):
    c = np.tile(np.array(T_SKIN_C) / 255.0, (len(p), 1))
    c = T.blend(c, (58, 100, 88), T.smooth(-0.2, 0.45, T.fbm(p, 4.5, 51, 2)))
    front = T.smooth(0.0, 0.85, n[:, 1])
    back = T.smooth(0.05, 0.8, -n[:, 1] + 0.35 * n[:, 2])
    c = T.blend(c, (40, 70, 58), back * 0.85)  # ciemny grzbiet
    pale = front * T.smooth(0.9, 1.05, p[:, 2]) * T.smooth(0.26, 0.1, np.abs(p[:, 0]))
    c = T.blend(c, (150, 172, 132), pale * (0.7 + 0.2 * T.fbm(p, 10, 52, 2)))  # blady brzuch i pierś
    face = front * T.smooth(T_HY + 0.0, T_HY + 0.06, p[:, 1]) * T.smooth(1.5, 1.54, p[:, 2])
    c = T.blend(c, (128, 160, 128), face * 0.6)
    # pręgi na grzbiecie, barkach i zewnętrznej stronie kończyn
    stripe = np.sin((p[:, 2] * 1.0 + np.abs(p[:, 0]) * 0.55 + 0.045 * T.vnoise(p * 9, 53)) * 2 * np.pi / 0.105)
    bands = T.smooth(0.45, 0.85, stripe) * np.maximum(back, T.smooth(0.3, 0.9, np.abs(n[:, 0])) * 0.7) * (1 - face)
    c = T.blend(c, (26, 48, 40), bands * 0.75)
    c = T.blend(c, (110, 120, 62), T.smooth(0.12, 0.42, T.fbm(p, 6.5, 54, 2)) * 0.55)  # żółtooliwkowe przebarwienia
    # cętki skupione w kilku miejscach (maska o dużej skali), różnej wielkości
    patch = T.smooth(0.08, 0.3, T.fbm(p, 3.8, 55, 2))
    f1, _ = T.worley(p, 34, 56)
    size = 0.3 + 0.18 * T.vnoise(p * 21, 57)
    spots = patch * T.smooth(size, size - 0.14, f1)
    halo = patch * T.smooth(size + 0.12, size, f1) - spots
    c = T.blend(c, (22, 40, 34), spots * 0.85)
    c = T.blend(c, (156, 170, 112), np.clip(halo, 0, 1) * 0.35)
    c = c * (1.0 + 0.16 * T.fbm(p, 26, 71, 3, (1.0, 1.0, 0.45)))[:, None]  # włókna mięśni pod skórą
    vein = T.veins(p, 12, 58, 0.07)
    c = T.blend(c, (34, 66, 72), vein * 0.75)
    wr = T.wrinkles(p, 30, 59, (1, 1, 4.0))
    wrmask = T.smooth(-0.05, 0.3, T.fbm(p, 6, 60, 2))
    soaked = np.clip(T.smooth(0.85, 0.62, p[:, 2]) * T.smooth(0.33, 0.42, np.abs(p[:, 0])) + T.smooth(0.22, 0.08, p[:, 2]), 0, 1)
    prune = T.wrinkles(p, 80, 61, (2.2, 2.2, 1.0))
    f2a, f2b = T.worley(p, 62, 62)
    scales = T.smooth(0.16, 0.0, f2b - f2a) * np.maximum(back, soaked)  # drobna łuska na grzbiecie i kończynach
    h = 0.0014 * T.fbm(p, 26, 71, 3, (1.0, 1.0, 0.45)) + 0.0016 * vein - 0.0013 * wr * wrmask - 0.0016 * prune * soaked - 0.0009 * scales + 0.0005 * T.fbm(p, 38, 63)
    c = c * (1.0 - 0.18 * wr * wrmask - 0.16 * prune * soaked - 0.14 * scales)[:, None]
    warp = 0.016 * T.fbm(p, 36, 64)
    rough = 0.55 + 0.24 * T.fbm(p, 8, 65, 2, (1.0, 1.0, 0.3)) + 0.08 * scales  # mokre zacieki, nie plastik
    for k, (s, r) in enumerate(T_SPLITS):
        d = np.linalg.norm((p - np.array(s)) * np.array((1.0, 1.0, 0.55)), axis=1) + warp
        rim = np.exp(-((d - r * 0.7) / (r * 0.18)) ** 2)
        core = T.smooth(r * 0.7, r * 0.45, d)
        c = T.blend(c, (158, 166, 128), rim * 0.8)
        c = T.blend(c, (98, 52, 56), core)
        c = T.blend(c, (34, 12, 18), core * T.smooth(-0.1, 0.35, T.fbm(p, 100, 66 + k)))
        h += 0.0025 * rim - 0.0045 * core
    for e in T_EYES:
        d = np.sqrt((p[:, 0] - e.x) ** 2 + ((p[:, 2] - e.z) * 1.35) ** 2) + 0.006 * T.fbm(p, 60, 67)
        frontal = T.smooth(T_HY + 0.02, T_HY + 0.045, p[:, 1])
        c = T.blend(c, (60, 48, 56), frontal * T.smooth(0.06, 0.032, d) * 0.85)
        c = T.blend(c, (14, 18, 14), frontal * T.smooth(0.032, 0.021, d))
    head = T.smooth(T_HY - 0.01, T_HY + 0.03, p[:, 1]) * T.smooth(1.5, 1.53, p[:, 2])
    lips = head * T.smooth(0.022, 0.008, np.abs(p[:, 2] - (T_HZ - 0.056))) + head * T.smooth(0.016, 0.005, np.abs(p[:, 2] - (T_HZ - 0.128))) * T.smooth(T_HY + 0.06, T_HY + 0.09, p[:, 1])
    c = T.blend(c, (84, 56, 62), np.clip(lips, 0, 1) * 0.9)
    for s in (-1, 1):
        c = T.blend(c, (14, 24, 18), T.smooth(1.4, 0.8, T.ellip(p, (s * 0.011, T_HY + 0.115, T_HZ - 0.012), (0.005, 0.03, 0.011))))
    gill = T.smooth(T_HY - 0.01, T_HY - 0.04, p[:, 1]) * T.smooth(T_HZ - 0.02, T_HZ - 0.05, p[:, 2]) * T.smooth(1.54, 1.57, p[:, 2]) * T.smooth(0.03, 0.05, np.abs(p[:, 0])) * T.smooth(0.11, 0.085, np.abs(p[:, 0])) * T.smooth(0.08, 0.11, p[:, 1])
    c = T.blend(c, (110, 50, 52), gill * T.smooth(0.2, 0.8, np.sin((p[:, 2] - p[:, 1] * 0.8) * 2 * np.pi / 0.026)) * 0.9)
    ext = np.clip(T.smooth(0.95, 0.65, p[:, 2]) * T.smooth(0.35, 0.43, np.abs(p[:, 0])) + T.smooth(0.34, 0.08, p[:, 2]), 0, 1)
    c = T.blend(c, (34, 56, 46), ext * 0.6)
    mud = T.smooth(0.42, 0.06, p[:, 2]) * T.smooth(-0.3, 0.3, T.fbm(p, 17, 68))
    c = T.blend(c, (50, 44, 26), mud * 0.8)
    weed = T.smooth(0.18, 0.4, T.fbm(p, 13, 69, 4)) * T.smooth(1.25, 1.5, p[:, 2]) * (1 - head) * (1 - front * 0.8)
    fuzz = T.fbm(p, 120, 70)
    weed = weed * T.smooth(-0.45, 0.1, fuzz)
    c = T.blend(c, (72, 80, 28), weed * 0.85)
    h += 0.0012 * weed * np.maximum(fuzz, 0) - 0.0003 * mud * fuzz
    rough = rough * (1 - weed * 0.6) + 0.75 * weed * 0.6
    return c, h, np.clip(rough, 0.34, 0.85)


def fin(part, bases, tips, dip=0.45, spine_r=0.012, color=T_FIN_C, color_d=T_FIN_DC, seed=3):
    """Płetwa: kolce (bases[i] -> tips[i]) i błona z postrzępionym brzegiem; niektóre pola rozdarte."""
    rng = random.Random(seed + len(bases))
    bases = [Vector(b) for b in bases]
    tips = [Vector(t) for t in tips]
    part.tube([b + (b - bases[1 if i == 0 else 0]) * 0.02 for i, b in enumerate(bases)], [spine_r * 1.5] * len(bases), T_SKIN_C, T.SKIN, 6)
    for b, t in zip(bases, tips):
        bend = b.lerp(t, 0.6) + V(0, 0, (t - b).length * 0.09)
        part.spike(b - (t - b) * 0.12, t, spine_r, T_SPINE_C, T.FINSPINE, 5, bend=bend, color_base=T_FIN_DC, squash=0.55)
    for i in range(len(bases) - 1):
        b0, b1, t0, t1 = bases[i], bases[i + 1], tips[i], tips[i + 1]
        m0, m1 = b0.lerp(t0, 0.52), b1.lerp(t1, 0.52)
        edge = b0.lerp(b1, 0.5).lerp(t0.lerp(t1, 0.5), 1.0 - dip * rng.uniform(0.75, 1.3))
        part.face([b0, b1, m1, m0], color_d, T.FIN, jitter=0.1)
        part.face([m0, m1, edge], color, T.FIN, jitter=0.1)
        if rng.random() < 0.8:
            part.face([m0, edge, m0.lerp(edge, 0.4).lerp(t0, 0.55), t0.lerp(m0, 0.1)], color, T.FIN, jitter=0.12)
        part.face([edge, m1, t1.lerp(m1, 0.1), m1.lerp(edge, 0.4).lerp(t1, 0.55)], color, T.FIN, jitter=0.12)


def weed_drape(part, rng, start, direction, length, width, n_pts=6):
    """Pasmo glonu przyklejone do skóry: idzie po powierzchni w dół, potem zwisa."""
    p, nn = part.surface(Vector(start) + Vector(direction) * 0.6, start, 0.006)
    pts = [p]
    for i in range(1, n_pts):
        probe = pts[-1] + V(rng.uniform(-0.028, 0.028), 0, -length / (n_pts - 1))
        hit, hn, _i, dist = part.bvh.find_nearest(probe)
        if hit is not None and dist < 0.06:
            probe = hit + hn * 0.007
        pts.append(probe)
    strand(part, pts, width, mix(T_HAIR_C, T_HAIR_L, rng.random()), nn, ridge=0.9)
    for i in range(1, len(pts) - 1):  # listki wodorostu
        q = pts[i]
        t = V(rng.choice((-1, 1)) * rng.uniform(0.018, 0.034), rng.uniform(-0.01, 0.014), -rng.uniform(0.02, 0.05))
        part.face([q + V(0, 0, 0.012), q + t * 0.55 + Vector(nn) * 0.007, q + t, q + V(0, 0, -0.014)], mix(T_HAIR_C, T_HAIR_L, rng.random()), T.HAIR, jitter=0.18)


def barnacles(part, rng, centre, direction, count, spread):
    for _k in range(count):
        c = Vector(centre) + V(rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1)) * spread
        p, nn = part.surface(c + Vector(direction) * 0.5, c, 0.0)
        r = rng.uniform(0.007, 0.017)
        a = nn.orthogonal().normalized()
        b = nn.cross(a)
        base = [p - nn * 0.004 + (a * math.cos(q) + b * math.sin(q)) * r for q in [2 * math.pi * i / 6 for i in range(6)]]
        top = [p + nn * r * 0.9 + (a * math.cos(q) + b * math.sin(q)) * r * 0.45 for q in [2 * math.pi * i / 6 for i in range(6)]]
        for i in range(6):
            j = (i + 1) % 6
            part.face([base[i], base[j], top[j], top[i]], (150, 148, 122), T.BARNACLE)
        part.face([p + nn * r * 0.3 + (v - p - nn * r * 0.9) for v in top], (38, 40, 30), T.BARNACLE)


def net(part, rows, cols_count, point, color=T_NET, radius=0.0042, tears=0.14, seed=1):
    """Sieć rybacka: romboidalna siatka lin na powierzchni point(u, v), z porwanymi oczkami i węzłami."""
    rng = random.Random(seed)
    for i in range(cols_count):
        for direction in (-1, 1):
            run = []
            for j in range(rows + 1):
                q = point(i / cols_count + direction * j / rows * 0.11, j / rows)
                if rng.random() < tears and len(run) > 1:
                    part.tube(run, [radius * (1.35 if k % 2 == 0 else 0.8) for k in range(len(run))], color, T.NET, sides=4, jitter=0.16, cap=False)
                    run = []
                    continue
                run.append(q)
                if direction > 0 and j % 2 == 0 and j < rows:
                    part.ball(q, radius * 2.0, (112, 98, 66), T.NET, subdiv=1)
            if len(run) > 1:
                part.tube(run, [radius * (1.35 if k % 2 == 0 else 0.8) for k in range(len(run))], color, T.NET, sides=4, jitter=0.16, cap=False)


def build_topielec():
    objs = new_root()
    rng = random.Random(12)
    M = None
    hy, hz = T_HY, T_HZ

    # ---------------- miednica, przepaska, sieć
    pel = Part("Pelvis", (0, 0.0, 0.95), "Root", M, 61)

    def pelvis_shapes(bm):
        add_ball(bm, (0, -0.002, 0.95), (0.142, 0.1, 0.095))
        for s in (-1, 1):
            add_ball(bm, (s * 0.085, -0.028, 0.92), (0.08, 0.08, 0.085))
            add_limb(bm, [(s * 0.04, 0.06, 0.98), (s * 0.128, 0.015, 0.985)], [0.022, 0.03])  # talerze biodrowe
        add_limb(bm, [(0, 0.0, 0.95), (0, 0.008, 1.07)], [0.094, 0.084])

    pel.flesh(pelvis_shapes, 0.009, 340, disp=t_limb_disp)
    belt(pel, (0, 0.0, 0.995), 0.15, 0.118, 0.016, (84, 70, 44))
    belt(pel, (0, 0.004, 0.97), 0.156, 0.124, 0.008, (110, 96, 64))
    for s in (-1, 1):
        tattered_flap(pel, (s * 0.15, 0.06, 0.99), (s * 0.15, -0.07, 0.99), 0.29, (s * 0.075, 0, 0), 4, 4, T_CLOTH, T_CLOTH_D, 25 + s)

    def hip_net(u, v):
        a = math.radians(104) + u * math.radians(332)
        ln = 0.5 + 0.5 * max(max(0.0, -math.cos(a)), max(0.0, -math.sin(a)))
        t = v * ln
        r = 1.0 + 0.55 * t
        sag = 0.018 * math.sin(a * 5.0 + t * 7.0)
        return V(math.cos(a) * (0.158 * r + sag), math.sin(a) * (0.128 * r + sag), 1.0 - 0.36 * t)

    net(pel, 5, 20, hip_net, seed=3)
    rim = [hip_net(i / 36, 0.97 if i % 2 else 0.88) for i in range(37)]
    pel.tube(rim, [0.0072] * len(rim), (132, 114, 78), T.NET, sides=4, cap=False)
    pel.build(objs)

    cf = Part("ClothF", (0, 0.135, 0.99), "Pelvis", M, 62)
    tattered_flap(cf, (-0.095, 0.125, 1.0), (0.095, 0.125, 1.0), 0.5, (0, 0.095, 0), 9, 7, T_CLOTH, T_CLOTH_D, 27)
    for k in range(5):  # glony na przepasce
        x = -0.1 + 0.05 * k + rng.uniform(-0.015, 0.015)
        strand(cf, [V(x, 0.135, 0.99), V(x, 0.2, 0.86), V(x * 0.9, 0.232, 0.72), V(x * 0.9 + 0.01, 0.225, 0.6 - 0.05 * (k % 2))], 0.012, mix(T_HAIR_C, T_HAIR_L, rng.random()), (0, 1, 0), ridge=0.8)
    cf.build(objs)
    cb = Part("ClothB", (0, -0.135, 0.99), "Pelvis", M, 63)
    tattered_flap(cb, (0.1, -0.125, 1.0), (-0.1, -0.125, 1.0), 0.45, (0, -0.1, 0), 9, 7, T_CLOTH, T_CLOTH_D, 29)
    cb.build(objs)

    # ---------------- tułów: rozdęty brzuch, opuchnięte barki, płetwa grzbietowa
    tor = Part("Torso", (0, 0.0, 1.03), "Pelvis", M, 64)

    def torso_shapes(bm):
        add_limb(bm, [(0, 0.0, 1.0), (0, -0.004, 1.12), (0, 0.022, 1.26)], [0.09, 0.076, 0.12])  # wąska talia
        add_ball(bm, (0, 0.03, 1.36), (0.196, 0.13, 0.165), rot=(-0.25, 0, 0))  # klatka
        add_ball(bm, (0, -0.012, 1.47), (0.18, 0.122, 0.122), rot=(-0.45, 0, 0))  # garb karku
        add_limb(bm, [(0, 0.075, 1.04), (0, 0.092, 1.14), (0, 0.11, 1.24)], [0.034, 0.038, 0.05])  # prosty brzucha
        for s in (-1, 1):
            add_limb(bm, [(s * 0.04, 0.015, 1.54), (s * 0.165, 0.025, 1.505), (s * 0.29, 0.035, 1.455)], [0.066, 0.058, 0.076])
            add_ball(bm, (s * 0.092, 0.118, 1.405), (0.092, 0.038, 0.062), rot=(-0.25, s * 0.3, -s * 0.3))  # piersiowe
            add_ball(bm, (s * 0.11, -0.072, 1.4), (0.08, 0.046, 0.115), rot=(-0.3, 0, s * 0.3))  # łopatki
            add_limb(bm, [(s * 0.075, 0.0, 1.1), (s * 0.15, -0.035, 1.3), (s * 0.23, 0.01, 1.42)], [0.026, 0.048, 0.044])  # najszerszy grzbietu
            add_limb(bm, [(s * 0.035, 0.045, 1.56), (s * 0.17, 0.02, 1.53)], [0.03, 0.024])  # czworoboczny
        add_limb(bm, [(0, 0.04, 1.52), (0, 0.12, 1.57)], [0.072, 0.062])

    tor.flesh(torso_shapes, 0.0068, 2500, disp=t_torso_disp)

    # sieć zarzucona przez lewy bark ukosem na prawe biodro
    def sash_point(u, v):
        x = -0.17 + 0.36 * v + (u - 0.05) * 0.14
        z = 1.53 - 0.5 * v + (u - 0.05) * 0.14
        side = 1.0 if v > -1 else -1.0
        hit, hn, _i, _d = tor.bvh.ray_cast(Vector((x, 0.8 * side, z)), Vector((0, -side, 0)))
        if hit is None:
            hit, hn, _i, _d = tor.bvh.find_nearest(Vector((x, 0.1, z)))
        return hit + hn * 0.008

    net(tor, 8, 9, sash_point, tears=0.12, seed=9)
    for k in range(9):  # glony: barki, kark, grzbiet
        x = rng.choice((-1, 1)) * rng.uniform(0.07, 0.25)
        y = rng.uniform(-0.05, 0.06)
        weed_drape(tor, rng, (x, y, 1.5), (x * 0.8, rng.uniform(-0.3, 0.9), 0.55), rng.uniform(0.18, 0.38), rng.uniform(0.008, 0.017))
    barnacles(tor, rng, (-0.19, -0.02, 1.53), (-0.4, -0.3, 0.85), 16, 0.055)
    barnacles(tor, rng, (0.13, -0.11, 1.34), (0.3, -0.9, 0.2), 9, 0.04)
    bases, tips = [], []
    heights = [0.12, 0.19, 0.24, 0.215, 0.265, 0.22, 0.14, 0.13, 0.07]
    zs = [1.615, 1.57, 1.52, 1.455, 1.39, 1.32, 1.25, 1.18, 1.11]
    for z, h in zip(zs, heights):
        p, _n = tor.surface((0, -0.8, z), (0, 0.04, z), -0.008)
        bases.append(p)
        tips.append(p + V(rng.uniform(-0.02, 0.02), -0.76, 0.65) * h * 1.1)
    fin(tor, bases, tips, dip=0.42, spine_r=0.016)
    tor.build(objs, lean=0.46)

    # ---------------- głowa
    head = Part("Head", (0, 0.09, 1.55), "Torso", M, 65)

    def head_shapes(bm):
        add_limb(bm, [(0, 0.08, 1.545), (0, 0.15, 1.595), (0, 0.2, 1.62)], [0.068, 0.052, 0.064])
        add_limb(bm, [(0.02, hy - 0.03, hz - 0.07), (0.0, 0.2, 1.57)], [0.016, 0.022])
        add_limb(bm, [(-0.02, hy - 0.03, hz - 0.07), (0.0, 0.2, 1.57)], [0.016, 0.022])  # ścięgna szyi
        add_ball(bm, (0, hy - 0.018, hz + 0.028), (0.112, 0.122, 0.114))
        for s in (-1, 1):
            add_limb(bm, [(s * 0.012, hy + 0.102, hz + 0.042), (s * 0.052, hy + 0.096, hz + 0.052), (s * 0.09, hy + 0.058, hz + 0.042)], [0.02, 0.022, 0.017])
            add_limb(bm, [(s * 0.05, hy + 0.086, hz - 0.026), (s * 0.082, hy + 0.05, hz - 0.02), (s * 0.094, hy + 0.004, hz - 0.012)], [0.022, 0.026, 0.02])
            add_ball(bm, (s * 0.074, hy + 0.012, hz - 0.052), (0.024, 0.03, 0.026))  # kąt żuchwy
        add_ball(bm, (0, hy + 0.094, hz - 0.012), (0.03, 0.03, 0.022))
        add_ball(bm, (0, hy + 0.068, hz - 0.042), (0.068, 0.058, 0.026))
        add_ball(bm, (0, hy + 0.035, hz - 0.012), (0.076, 0.068, 0.058))

    head.flesh(head_shapes, 0.0048, 1600, smooth=1, disp=t_head_disp)
    for s in (-1, 1):
        p, _n = head.surface((s * 0.046, hy + 0.5, hz + 0.014), (s * 0.046, hy, hz + 0.014), 0.0)
        e = V(p.x, p.y + 0.002, p.z)
        head.ball(e, (0.0145, 0.012, 0.0088), (255, 255, 255), subdiv=2, mat_eye=True)
        head.ball(e + V(-s * 0.002, 0.0118, -0.0008), (0.0024, 0.0022, 0.0078), (10, 16, 10), T.MOUTH)
        for up, col in ((1, (62, 92, 72)), (-1, (92, 88, 80))):  # powieki: wewnętrzny kącik niżej niż zewnętrzny
            lid = []
            for k in range(8):
                a = math.pi * k / 7
                x = math.cos(a) * 0.022 * 1.0
                outer = x * s / 0.022  # -1 przy nosie, +1 na skroni
                z = up * math.sin(a) * (0.0062 if up > 0 else 0.0105) + outer * 0.0062
                lid.append(e + V(x, 0.007 + math.sin(a) * 0.0095, z))
            heavy = 1.3 if up > 0 else 0.85
            head.tube(lid, [r * heavy for r in (0.004, 0.0062, 0.0076, 0.0082, 0.0082, 0.0076, 0.0062, 0.004)], col, T.LIP, sides=6, cap=False)
    teeth_row(head, 0.056, hy + 0.12, hy + 0.068, hz - 0.056, -1, 13, (2, 10), 0.02, 0.044, 0.005, rng, (182, 178, 140))
    head.ball((0, hy + 0.02, hz - 0.073), (0.054, 0.052, 0.036), T_MOUTH, T.MOUTH, 2)
    for s in (-1, 1):
        root_p = V(s * 0.11, hy + 0.0, hz + 0.008)
        ear_b = [root_p + V(0, 0.012, 0.03), root_p + V(0, 0.004, 0.0), root_p + V(0, -0.002, -0.028)]
        ear_t = [root_p + V(s * 0.1, -0.055, 0.098), root_p + V(s * 0.118, -0.072, 0.012), root_p + V(s * 0.064, -0.05, -0.058)]
        fin(head, ear_b, ear_t, dip=0.32, spine_r=0.0065, color=(132, 122, 104), color_d=(88, 100, 92), seed=5 + s)
    # mokre włosy-glony: pasma przy twarzy i na karku
    centre = V(0, hy - 0.018, hz + 0.028)
    clumps = [rng.uniform(math.radians(100), math.radians(440)) for _k in range(17)]
    for i in range(64):
        az = clumps[i % len(clumps)] + rng.uniform(-0.13, 0.13)
        front = math.sin(az) > 0.55
        if not front and abs(math.cos(az)) > 0.9 and math.sin(az) > -0.1:
            az = math.radians(270) + rng.uniform(-0.9, 0.9)
        el = rng.uniform(1.0, 1.45) if front else rng.uniform(0.35, 1.45)
        d = V(math.cos(az) * math.cos(el), math.sin(az) * math.cos(el), math.sin(el))
        p0, nn = head.surface(centre + d * 0.6, centre, 0.004)
        side = 1.0 if p0.x >= 0 else -1.0
        tip = random.Random(500 + i % len(clumps))  # pasma jednej kępy zbiegają się na końcach
        if front:
            x1 = side * (0.1 + 0.03 * tip.random() + rng.uniform(-0.006, 0.006))  # z dala od oczu
            drop = 0.14 + 0.18 * tip.random() + rng.uniform(-0.03, 0.03)
            p1 = V(x1, hy + 0.072, hz + rng.uniform(0.05, 0.085))
            p2 = V(x1 * 1.08, hy + 0.066, hz - 0.02 - 0.05 * tip.random())
            p3 = V(x1 * 1.1, hy + 0.074, hz - drop)
            p4 = p3 + V(side * 0.012 * tip.random(), 0.012 * (tip.random() - 0.5), -0.03 - 0.06 * tip.random())
        else:
            out = V(d.x, d.y, 0).normalized()
            p1 = p0 + out * 0.03 + V(0, 0, -0.012)
            p2 = V(p1.x, p1.y, hz) + out * 0.018
            drop = 0.15 + 0.17 * tip.random() + rng.uniform(-0.03, 0.03)
            sway = V(tip.uniform(-0.03, 0.03), -0.02, 0)
            p3 = p2 + out * 0.01 + sway + V(0, 0, -drop * 0.6)
            p4 = p3 + sway * 0.5 + V(0, 0, -drop * 0.4)
        path = [p0, p1, p2, p3, p4]
        path = [p + (V(rng.uniform(-1, 1), rng.uniform(-0.5, 0.5), 0) * 0.008 if k > 1 else V(0, 0, 0)) for k, p in enumerate(path)]
        # pasmo faluje (dodatkowe punkty), a przy twarzy jest cieńsze — bez prostych, płaskich taśm
        wavy, phase = [path[0]], rng.uniform(0.0, 2 * math.pi)
        for k in range(1, len(path)):
            for u in (0.5, 1.0):
                q = path[k - 1].lerp(path[k], u)
                j = len(wavy)
                wavy.append(q + V(math.sin(phase + j * 1.9), 0.5 * math.cos(phase + j * 1.4), 0) * 0.0075 * min(1.0, j / 3.0))
        width = rng.uniform(0.003, 0.0065) if front else rng.uniform(0.0045, 0.01)
        strand(head, wavy, width, mix(T_HAIR_C, T_HAIR_L, rng.random()), nn, ridge=0.8)
    head.build(objs)

    jaw = Part("Jaw", (0, hy, hz - 0.045), "Head", M, 66)
    chin = V(0, hy + 0.092, hz - 0.146)

    def jaw_shapes(bm):
        for s in (-1, 1):
            add_limb(bm, [(s * 0.072, hy + 0.008, hz - 0.048), (s * 0.066, hy + 0.028, hz - 0.104), (s * 0.038, hy + 0.082, hz - 0.134), chin],
                     [0.022, 0.024, 0.02, 0.022])
        add_ball(bm, chin + V(0, -0.012, -0.004), (0.048, 0.03, 0.024))

    jaw.flesh(jaw_shapes, 0.0045, 420, smooth=1, disp=t_limb_disp)
    jaw.face([(-0.064, hy + 0.03, hz - 0.1), (0.064, hy + 0.03, hz - 0.1), (0.03, hy + 0.082, hz - 0.128), (-0.03, hy + 0.082, hz - 0.128)], T_MOUTH, T.MOUTH)
    jaw.tube([(0, hy + 0.02, hz - 0.1), (0, hy + 0.06, hz - 0.11), (0, hy + 0.096, hz - 0.126)], [0.023, 0.019, 0.007], (112, 62, 74), T.TONGUE, squash=0.35)
    teeth_row(jaw, 0.046, hy + 0.104, hy + 0.068, hz - 0.128, 1, 11, (1, 9), 0.018, 0.038, 0.0047, rng, (182, 178, 140))
    for k in range(5):  # wąsiska-glony spod żuchwy
        x = (k - 2) * 0.022 + rng.uniform(-0.006, 0.006)
        a = V(x, hy + 0.07, hz - 0.148)
        strand(jaw, [a, a + V(0, 0.008, -0.05), a + V(x * 0.2, 0.0, -0.1 - 0.03 * (k % 2))], 0.0045, T_HAIR_C, (0, 1, 0), ridge=0.9)
    jaw.build(objs)

    # ---------------- ręce
    claw_tips = {}
    for s in (-1, 1):
        n = sides_of(s)
        sh, el, wr = V(s * 0.3, 0.035, 1.465), V(s * 0.455, -0.015, 1.1), V(s * 0.475, 0.175, 0.77)
        arm = Part("Arm" + n, sh, "Torso", M, 70 + s)

        def arm_shapes(bm, s=s, sh=sh, el=el):
            add_ball(bm, sh + V(s * 0.012, 0, -0.008), (0.078, 0.072, 0.086))
            add_limb(bm, [sh, sh.lerp(el, 0.32), sh.lerp(el, 0.62), el], [0.067, 0.056, 0.043, 0.045])
            add_limb(bm, [sh.lerp(el, 0.2) + V(0, 0.014, 0), sh.lerp(el, 0.48) + V(0, 0.028, 0), sh.lerp(el, 0.8)], [0.031, 0.049, 0.018])
            add_limb(bm, [sh.lerp(el, 0.15) + V(s * 0.01, -0.016, 0), sh.lerp(el, 0.45) + V(s * 0.01, -0.026, 0), el + V(0, -0.024, 0)], [0.03, 0.038, 0.022])
            add_ball(bm, el + V(0, -0.02, 0), 0.032)

        arm.flesh(arm_shapes, 0.0068, 520, disp=t_limb_disp)
        if s > 0:
            barnacles(arm, rng, sh.lerp(el, 0.2) + V(0.07, -0.02, 0), (1, -0.3, 0.3), 5, 0.025)
        for k in range(2):
            weed_drape(arm, rng, sh.lerp(el, 0.05 + 0.2 * k), (s * 0.7, 0.3 - 0.7 * k, 0.5), 0.26, 0.012)
        arm.build(objs)

        fore = Part("Fore" + n, el, "Arm" + n, M, 80 + s)
        palm = wr + V(s * 0.006, 0.03, -0.085)

        def fore_shapes(bm, el=el, wr=wr, palm=palm):
            add_limb(bm, [el, el.lerp(wr, 0.26), el.lerp(wr, 0.66), wr], [0.048, 0.066, 0.038, 0.035])
            add_limb(bm, [wr, palm], [0.034, 0.03])
            for k in range(4):
                kx = (k - 1.5) * 0.04
                add_limb(bm, [wr, palm + V(kx * 1.05, 0.01, -0.016)], [0.02, 0.023])

        fore.flesh(fore_shapes, 0.0052, 640, smooth=1, disp=t_limb_disp)
        fb = [el.lerp(wr, t) + V(s * 0.04, -0.028, 0) for t in (0.0, 0.16, 0.34, 0.52)]
        lengths = [0.15, 0.12, 0.115, 0.065]
        ft = [b + V(s * 0.55, -0.62, 0.55).normalized() * h for b, h in zip(fb, lengths)]
        fin(fore, fb, ft, dip=0.4, spine_r=0.009, seed=8 + s)
        tips = []
        for k in range(4):
            kx = (k - 1.5) * 0.045
            b0 = palm + V(kx * 0.85, 0.008, -0.016)
            b1 = b0 + V(kx * 0.75 + s * 0.006, 0.05, -0.078)
            b2 = b1 + V(kx * 0.45, 0.024, -0.064)
            finger(fore, [b0, b1, b2], [0.021, 0.018, 0.012], (62, 82, 78))
            claw(fore, b2, (0.0, 0.35, -1.0), (0, -0.024, 0.004), 0.064, 0.011, T_CLAW, T_CLAW_D)
            tips.append((b0, b1, b2))
        for k in range(3):  # błona pławna
            a0, a1, a2 = tips[k]
            c0, c1, c2 = tips[k + 1]
            fore.face([a0, c0, c1, a1], T_FIN_DC, T.FIN)
            fore.face([a1, c1, c1.lerp(c2, 0.65), a1.lerp(c1, 0.5) + V(0, 0, -0.022), a1.lerp(a2, 0.65)], T_FIN_C, T.FIN)
        t0 = wr + V(-s * 0.035, 0.025, -0.04)
        t1 = t0 + V(-s * 0.05, 0.06, -0.045)
        t2 = t1 + V(-s * 0.008, 0.035, -0.055)
        finger(fore, [t0, t1, t2], [0.023, 0.018, 0.012], (62, 82, 78))
        claw(fore, t2, (0.0, 0.4, -1.0), (0, -0.018, 0.004), 0.05, 0.011, T_CLAW, T_CLAW_D)
        fore.face([t0, tips[0 if s > 0 else 3][0], tips[0 if s > 0 else 3][1], t1], T_FIN_DC, T.FIN)
        fore.build(objs)
        claw_tips[n] = tips[1][2] + V(0, 0.0, -0.06)

    # ---------------- nogi
    for s in (-1, 1):
        n = sides_of(s)
        hip, knee, ankle = V(s * 0.125, -0.01, 0.91), V(s * 0.28, 0.17, 0.56), V(s * 0.3, -0.06, 0.135)
        leg = Part("Leg" + n, hip, "Pelvis", M, 90 + s)

        def leg_shapes(bm, hip=hip, knee=knee):
            add_limb(bm, [hip, hip.lerp(knee, 0.3), hip.lerp(knee, 0.72), knee], [0.094, 0.085, 0.056, 0.053])
            add_limb(bm, [hip.lerp(knee, 0.12) + V(0, 0.028, 0.008), hip.lerp(knee, 0.55) + V(0, 0.034, 0.012), knee + V(0, 0.01, 0.02)], [0.045, 0.056, 0.025])
            add_ball(bm, knee + V(0, 0.02, 0), 0.046)

        leg.flesh(leg_shapes, 0.008, 460, disp=t_limb_disp)
        leg.build(objs)

        shin = Part("Shin" + n, knee, "Leg" + n, M, 100 + s)

        def shin_shapes(bm, knee=knee, ankle=ankle):
            add_limb(bm, [knee, knee.lerp(ankle, 0.3), knee.lerp(ankle, 0.72), ankle], [0.053, 0.047, 0.035, 0.04])
            add_limb(bm, [knee.lerp(ankle, 0.1) + V(0, -0.03, 0), knee.lerp(ankle, 0.34) + V(0, -0.046, -0.01), knee.lerp(ankle, 0.66) + V(0, -0.01, 0)], [0.036, 0.052, 0.018])

        shin.flesh(shin_shapes, 0.0068, 420, disp=t_limb_disp)
        fb = [knee.lerp(ankle, t) + V(s * 0.016, -0.07 if t < 0.5 else -0.042, 0) for t in (0.24, 0.42, 0.6, 0.77)]
        ft = [b + V(s * 0.3, -0.78, 0.45).normalized() * h for b, h in zip(fb, (0.12, 0.11, 0.085, 0.055))]
        fin(shin, fb, ft, dip=0.4, spine_r=0.0085, seed=11 + s)
        if s < 0:
            weed_drape(shin, rng, knee.lerp(ankle, 0.15), (-0.6, 0.6, 0.3), 0.24, 0.012)
        shin.build(objs)

        foot = Part("Foot" + n, ankle, "Shin" + n, M, 110 + s)
        ball_p = V(s * 0.32, 0.07, 0.04)
        toe_ends = [ball_p + V((k - 1.5) * 0.058 + s * 0.022, 0.125 - 0.018 * abs(k - 1.5), -0.014) for k in range(4)]

        def foot_shapes(bm, ankle=ankle, ball_p=ball_p, toe_ends=toe_ends):
            add_limb(bm, [ankle, ankle.lerp(ball_p, 0.6), ball_p], [0.047, 0.047, 0.042])
            add_ball(bm, ankle + V(0, -0.015, -0.07), (0.035, 0.045, 0.04))
            for t in toe_ends:
                add_limb(bm, [ankle.lerp(ball_p, 0.7), ball_p.lerp(t, 0.3)], [0.022, 0.024])

        foot.flesh(foot_shapes, 0.0058, 360, smooth=1, disp=t_limb_disp)
        for t in toe_ends:
            a = ball_p.lerp(t, 0.18)
            finger(foot, [a, ball_p.lerp(t, 0.58) + V(0, 0, 0.012), t], [0.028, 0.023, 0.016], (62, 82, 78), sides=6)
            claw(foot, t + V(0, 0.006, 0), (0.0, 1.0, 0.05), (0, 0, -0.018), 0.048, 0.01, T_CLAW, T_CLAW_D)
        for a, b in zip(toe_ends, toe_ends[1:]):
            foot.face([ball_p + V(0, 0, 0.005), a, a.lerp(b, 0.5) + V(0, -0.028, 0), b], T_FIN_DC, T.FIN)
        foot.build(objs)

    empty("Marker_Mouth", objs, "Head", (0, hy + 0.11, hz - 0.09))
    empty("Marker_Eyes", objs, "Head", (0, hy + 0.11, hz + 0.014))
    empty("Marker_Hit", objs, "Root", (0, 0, 1.15))
    for n, p in claw_tips.items():
        empty("Marker_Claw_" + n, objs, "Fore" + n, p)
    return objs


# ---------------------------------------------------------------- atlas, okluzja, materiały

CREATURES = {
    "ghul": {"build": build_ghul, "skin": g_skin, "seed": 7, "body_tris": 15600, "detail_share": 0.5, "eye": (255, 190, 84), "eye_strength": 3.2},
    "topielec": {"build": build_topielec, "skin": t_skin, "seed": 207, "body_tris": 10900, "detail_share": 0.5, "eye": (196, 212, 150), "eye_strength": 1.75},
}
SHEETS = (T.CLOTH, T.FIN, T.HAIR)
TEX = int(os.environ.get("MONSTER_TEX", "2048"))


def mesh_objects():
    return [o for o in bpy.context.scene.objects if o.type == "MESH"]


def attr(me, name, key, width, dtype=np.float32):
    data = me.attributes[name].data
    a = np.empty(len(data) * width, dtype)
    data.foreach_get(key, a)
    return a.reshape(-1, width) if width > 1 else a


DETAIL_PARTS = ("Head", "Jaw", "ForeL", "ForeR", "FootL", "FootR")


def link_mesh(name, mesh):
    o = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(o)
    return o


def part_bvhs():
    out = []
    for part in PARTS:
        part.solid.normal_update()
        out.append(BVHTree.FromBMesh(part.solid) if part.solid.faces else None)
    return out


def skin_weights(co, bvhs):
    """(V, części): płynne wagi z odległości do brył części; mieszają się tylko kości sąsiadujące w hierarchii."""
    names = [p.name for p in PARTS]
    dist = np.full((len(co), len(PARTS)), 9.0)
    pts = [Vector(c) for c in co]
    for b, bvh in enumerate(bvhs):
        if bvh is None:
            continue
        lo = np.array([min(v.co[i] for v in PARTS[b].solid.verts) for i in range(3)]) - 0.09
        hi = np.array([max(v.co[i] for v in PARTS[b].solid.verts) for i in range(3)]) + 0.09
        for i in np.nonzero(np.all((co >= lo) & (co <= hi), axis=1))[0]:
            hit, nor, _f, d = bvh.find_nearest(pts[i])
            dist[i, b] = 0.0 if (pts[i] - hit).dot(nor) < 0 and d < 0.05 else d
    near = np.argmin(dist, axis=1)
    allowed = np.zeros((len(PARTS), len(PARTS)), bool)
    for a, pa in enumerate(PARTS):
        for b, pb in enumerate(PARTS):
            allowed[a, b] = a == b or pa.parent == names[b] or pb.parent == names[a]
    sig = np.array([0.007 if n == "Jaw" else (0.014 if n in DETAIL_PARTS else 0.024) for n in names])
    w = np.exp(-(dist - dist.min(axis=1)[:, None]) / sig[near][:, None])
    w[~allowed[near]] = 0.0
    w[w < 0.03] = 0.0
    return w / w.sum(axis=1)[:, None], near


def smooth_weights(w, me, iterations=3):
    e = np.empty(len(me.edges) * 2, np.int32)
    me.edges.foreach_get("vertices", e)
    e = e.reshape(-1, 2)
    deg = np.bincount(e.ravel(), minlength=len(w)).astype(float)
    for _ in range(iterations):
        acc = np.zeros_like(w)
        np.add.at(acc, e[:, 0], w[e[:, 1]])
        np.add.at(acc, e[:, 1], w[e[:, 0]])
        w = 0.5 * w + 0.5 * acc / np.maximum(deg, 1)[:, None]
    return w / w.sum(axis=1)[:, None]


def design_positions(co, w):
    dp = np.zeros_like(co)
    for b, part in enumerate(PARTS):
        sel = w[:, b] > 0
        if sel.any():
            dp[sel] += part.to_design(co[sel]) * w[sel, b][:, None]
    return dp


def decimate_region(obj, select, target_tris):
    """Decymacja tylko zaznaczonych wierzchołków, do podanej liczby trójkątów w tym obszarze."""
    me = obj.data
    region = sum(1 for p in me.polygons if all(select[i] for i in p.vertices))
    if region <= target_tris:
        return
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.context.tool_settings.mesh_select_mode = (True, False, False)
    bpy.ops.mesh.select_all(action="DESELECT")
    bpy.ops.object.mode_set(mode="OBJECT")
    me.vertices.foreach_set("select", select)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.decimate(ratio=target_tris / region)
    bpy.ops.object.mode_set(mode="OBJECT")


def assemble(spec):
    """Jedna ciągła bryła ciała (remesh wszystkich części razem) + płaty; zwraca (obiekt, wagi (V, części))."""
    bvhs = part_bvhs()
    src = bmesh.new()
    for part in PARTS:
        tmp = bpy.data.meshes.new("tmp")
        part.solid.to_mesh(tmp)
        src.from_mesh(tmp)
        bpy.data.meshes.remove(tmp)
    mesh = bpy.data.meshes.new("union")
    src.to_mesh(mesh)
    src.free()
    obj = link_mesh("union", mesh)
    rm = obj.modifiers.new("remesh", "REMESH")
    rm.mode = "VOXEL"
    rm.voxel_size = 0.0044
    sm = obj.modifiers.new("smooth", "SMOOTH")
    sm.factor = 0.5
    sm.iterations = 2
    deps = bpy.context.evaluated_depsgraph_get()
    high = bpy.data.meshes.new_from_object(obj.evaluated_get(deps))
    bpy.data.objects.remove(obj)
    co, no = mesh_arrays(high)
    w, _near = skin_weights(co, bvhs)
    w = smooth_weights(w, high, 4)
    disp = np.zeros(len(co))
    for b, part in enumerate(PARTS):
        sel = w[:, b] > 0.005
        if part.disp is not None and sel.any():
            disp[sel] += w[sel, b] * part.disp(part.to_design(co[sel]), no[sel] @ part.rot)
    co += no * disp[:, None]
    high.vertices.foreach_set("co", co.astype(np.float32).ravel())
    high.update()

    obj = link_mesh("Body", high)
    high.calc_loop_triangles()
    dc = obj.modifiers.new("dec", "DECIMATE")
    dc.ratio = min(1.0, spec["body_tris"] * 1.7 / len(high.loop_triangles))
    dc.use_collapse_triangulate = True
    deps = bpy.context.evaluated_depsgraph_get()
    mid = bpy.data.meshes.new_from_object(obj.evaluated_get(deps))
    obj.modifiers.clear()
    obj.data = mid
    bpy.data.meshes.remove(high)
    for detail, share in ((False, 1.0 - spec["detail_share"]), (True, spec["detail_share"])):
        co, _no = mesh_arrays(obj.data)
        _w, near = skin_weights(co, bvhs)
        mask = np.array([PARTS[i].name in DETAIL_PARTS for i in near]) == detail
        decimate_region(obj, mask, int(spec["body_tris"] * share))
    me = obj.data
    me.validate()
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    col = bm.loops.layers.float_color.new("Col")
    tag = bm.faces.layers.int.new("tag")
    for f in bm.faces:
        f.smooth = True
        f[tag] = T.SKIN
        for loop in f.loops:
            loop[col] = (0.5, 0.5, 0.5, 1.0)
    bm.to_mesh(me)
    bm.free()
    co, _no = mesh_arrays(me)
    w, _near = skin_weights(co, bvhs)
    w = smooth_weights(w, me, 2)
    me.attributes.new("dp", "FLOAT_VECTOR", "POINT").data.foreach_set("vector", design_positions(co, w).astype(np.float32).ravel())
    tree = KDTree(len(co))
    for i, c in enumerate(co):
        tree.insert(c, i)
    tree.balance()

    # płaty: sztywno przy kości albo z wagami najbliższej skóry (sieć, włosy, błony leżące na ciele)
    objs, weights = [obj], [w]
    for b, part in enumerate(PARTS):
        if not part.bm.faces:
            continue
        sheet = bpy.data.meshes.new(part.name + "_sheet")
        part.bm.to_mesh(sheet)
        sco, _n = mesh_arrays(sheet)
        sw = np.zeros((len(sco), len(PARTS)))
        sw[:, b] = 1.0
        if part.name not in ("Pelvis", "Head", "Jaw", "ClothF", "ClothB"):
            vtag = np.zeros(len(sco), np.int32)
            ftag = attr(sheet, "tag", "value", 1, np.int32)
            for f in sheet.polygons:
                vtag[list(f.vertices)] = ftag[f.index]
            for i in np.nonzero(np.isin(vtag, (T.FIN, T.HAIR, T.NET)))[0]:
                _p, k, d = tree.find(sco[i])
                if d < 0.07:
                    sw[i] = w[k]
        objs.append(link_mesh(part.name + "_sheet", sheet))
        weights.append(sw)
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.join()  # wierzchołki w kolejności: ciało, potem płaty
    return obj, np.concatenate(weights)


def rig(obj, w, lift):
    """Kości o nazwach części, pionowe (spoczynkowe obroty zerowe po eksporcie), i wagi wierzchołków."""
    arm = bpy.data.armatures.new("Rig")
    rig_obj = bpy.data.objects.new("Rig", arm)
    bpy.context.scene.collection.objects.link(rig_obj)
    bpy.context.view_layer.objects.active = rig_obj
    bpy.ops.object.mode_set(mode="EDIT")
    bones = {}
    for name, parent, pivot in [("Root", None, Vector((0, 0, 0)))] + [(p.name, p.parent, p.pivot + Vector((0, 0, lift))) for p in PARTS]:
        bone = arm.edit_bones.new(name)
        bone.head = pivot
        bone.tail = pivot + Vector((0, 0, 0.06))
        bone.roll = 0.0
        if parent:
            bone.parent = bones[parent]
        bones[name] = bone
    bpy.ops.object.mode_set(mode="OBJECT")
    groups = [obj.vertex_groups.new(name=p.name) for p in PARTS]
    top = np.argsort(-w, axis=1)[:, :4]
    for i, row in enumerate(top):
        total = w[i, row].sum()
        for b in row:
            if w[i, b] > 0.005:
                groups[b].add([i], float(w[i, b] / total), "REPLACE")
    obj.parent = rig_obj
    obj.modifiers.new("rig", "ARMATURE").object = rig_obj
    bpy.context.view_layer.update()
    for name, bone, world in MARKERS:
        o = bpy.data.objects.new(name, None)
        bpy.context.scene.collection.objects.link(o)
        o.empty_display_size = 0.05
        o.parent = rig_obj
        o.parent_type = "BONE"
        o.parent_bone = bone
        o.matrix_world = Matrix.Translation(world + Vector((0, 0, lift)))


def unwrap(obj, w):
    obj.data.uv_layers.new(name="UVMap")
    me = obj.data
    co, _no = mesh_arrays(me)
    # głowa i dłonie oglądane z bliska: na czas rozwijania powiększone, więc dostają więcej tekseli
    scaled = co.copy()
    for b, part in enumerate(PARTS):
        k = {"Head": 0.9, "Jaw": 0.7, "ForeL": 0.2, "ForeR": 0.2}.get(part.name, 0.0)
        if k:
            c = np.array(part.pivot)
            scaled += (co - c) * (k * w[:, b])[:, None]
    me.vertices.foreach_set("co", scaled.astype(np.float32).ravel())
    me.update()
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(66), island_margin=0.0)
    bpy.ops.uv.select_all(action="SELECT")
    bpy.ops.uv.pack_islands(rotate=True, margin_method="FRACTION", margin=0.0015)
    bpy.ops.object.mode_set(mode="OBJECT")
    me.vertices.foreach_set("co", co.astype(np.float32).ravel())
    me.update()


def bake_ao(objs, rays=28, reach=0.13):
    """Okluzja z promieni względem całej postaci (poza spoczynkowa) -> kolor wierzchołków."""
    bpy.context.view_layer.update()
    verts, polys, base = [], [], 0
    for o in objs:
        me = o.data
        verts += [o.matrix_world @ v.co for v in me.vertices]
        polys += [[base + i for i in p.vertices] for p in me.polygons]
        base += len(me.vertices)
    bvh = BVHTree.FromPolygons(verts, polys)
    dirs = []
    for i in range(rays):
        r, a = math.sqrt((i + 0.5) / rays), i * 2.399963
        dirs.append((r * math.cos(a), r * math.sin(a), math.sqrt(max(0.0, 1 - r * r))))
    for o in objs:
        me = o.data
        vals = np.ones(len(me.vertices))
        for v in me.vertices:
            n = v.normal
            p = o.matrix_world @ v.co + n * 0.003
            t = n.orthogonal().normalized()
            b = n.cross(t)
            occ = 0.0
            for x, y, z in dirs:
                hit, _n, _i, dist = bvh.ray_cast(p, t * x + b * y + n * z, reach)
                if hit is not None:
                    occ += 1.0 - 0.6 * dist / reach
            vals[v.index] = 1.0 - 0.68 * occ / rays
        col = me.color_attributes["Col"]
        buf = np.ones((len(me.loops), 4), np.float32)
        li = np.empty(len(me.loops), np.int32)
        me.loops.foreach_get("vertex_index", li)
        buf[:, :3] = vals[li][:, None]
        col.data.foreach_set("color", buf.ravel())
        me.color_attributes.active_color = col


def gather(obj, w):
    """Dane trójkątów do rasteryzacji atlasu."""
    me = obj.data
    me.calc_tangents(uvmap="UVMap")
    nl = len(me.loops)

    def loops(prop, width, src=None, dtype=np.float32):
        a = np.empty(nl * width, dtype)
        (src or me.loops).foreach_get(prop, a)
        return a.reshape(-1, width) if width > 1 else a

    li = loops("vertex_index", 1, dtype=np.int32)
    tl = np.arange(nl).reshape(len(me.polygons), 3)
    corner = me.corner_normals
    nrm = np.empty(nl * 3, np.float32)
    corner.foreach_get("vector", nrm)
    pid = np.argmax(w, axis=1)[li][tl][:, 0]
    return {
        "uv": loops("uv", 2, me.uv_layers.active.data)[tl],
        "dp": attr(me, "dp", "vector", 3)[li][tl],
        "col": loops("color", 4, me.color_attributes["Col"].data)[:, :3][tl],
        "nrm": nrm.reshape(-1, 3)[tl],
        "tan": loops("tangent", 3)[tl],
        "sign": loops("bitangent_sign", 1)[tl][:, 0],
        "tag": attr(me, "tag", "value", 1, np.int32),
        "part": pid,
    }, np.array([part.rot for part in PARTS])


def overlay_growths(c, h, r, p, n, prims, seed):
    """Narośla wtopione w bryłę (kolce, pazury, płetwy, wargi): materiał przechodzi płynnie w skórę."""
    for pts, rad, tag, color, fade, idx in prims:
        q = p[idx]
        best = np.full(len(q), 9.0)
        along = np.zeros(len(q))
        for k in range(len(pts) - 1):
            d, t = T.seg_dist(q, pts[k], pts[k + 1])
            d = d - (rad[k] + (rad[k + 1] - rad[k]) * t)
            better = d < best
            best[better] = d[better]
            along[better] = (k + t[better]) / (len(pts) - 1)
        mix_w = T.smooth(0.008, 0.001, best + 0.003 * T.vnoise(q * 90, seed))
        if fade:
            mix_w *= T.smooth(0.15, 0.85, along)
        on = mix_w > 0.001
        if not on.any():
            continue
        sel = idx[on]
        mw = mix_w[on]
        gc, gh, gr = T.paint_other(tag, q[on], n[sel], np.tile(color, (len(sel), 1)), seed)
        c[sel] = c[sel] * (1 - mw[:, None]) + gc * mw[:, None]
        h[sel] = h[sel] * (1 - mw) + gh * mw
        r[sel] = r[sel] * (1 - mw) + gr * mw
    return c, h, r


def bake_textures(name, spec, obj, w_skin):
    d, rots = gather(obj, w_skin)
    tri, bary = T.rasterize(d["uv"].astype(float), TEX)
    filled = tri >= 0
    ids = tri[filled]
    w = bary[filled]

    def interp(k):
        return np.einsum("ni,nij->nj", w, d[k][ids].astype(float))

    dp, col, nrm, tan = interp("dp"), interp("col"), interp("nrm"), interp("tan")
    nrm /= np.maximum(np.linalg.norm(nrm, axis=1), 1e-9)[:, None]
    tan -= nrm * (tan * nrm).sum(axis=1)[:, None]
    tan /= np.maximum(np.linalg.norm(tan, axis=1), 1e-9)[:, None]
    tag = d["tag"][ids]
    part = d["part"][ids]
    sign = d["sign"][ids]
    n_tex = len(ids)
    albedo = np.zeros((n_tex, 3))
    rough = np.zeros(n_tex)
    grad = np.zeros((n_tex, 3))
    eps = 0.0014
    for t in np.unique(tag):
        if t == EYE_TAG:
            continue
        sel_all = np.nonzero(tag == t)[0]
        for start in range(0, len(sel_all), 250000):
            sel = sel_all[start:start + 250000]
            p, n, base = dp[sel], nrm[sel], col[sel]

            prims = []
            if t == T.SKIN:
                for owner in PARTS:
                    for pts, rad, tg, color, fade in owner.prims:
                        m = rad.max() + 0.012
                        idx = np.nonzero(np.all((p >= pts.min(axis=0) - m) & (p <= pts.max(axis=0) + m), axis=1))[0]
                        if len(idx):
                            prims.append((pts, rad, tg, color, fade, idx))

            def evaluate(q):
                if t == T.SKIN:
                    return overlay_growths(*spec["skin"](q, n), q, n, prims, spec["seed"])
                return T.paint_other(int(t), q, n, base, spec["seed"])

            c, h, r = evaluate(p)
            albedo[sel] = c
            rough[sel] = r
            for ax in range(3):
                off = np.zeros(3)
                off[ax] = eps
                grad[sel, ax] = (evaluate(p + off)[1] - h) / eps
    # pochodna w przestrzeni projektowej -> świat (garb) -> przestrzeń styczna
    g = np.einsum("nij,nj->ni", rots[part], grad)
    g -= nrm * (g * nrm).sum(axis=1)[:, None]
    ln = np.linalg.norm(g, axis=1)
    g *= np.minimum(1.0, 1.6 / np.maximum(ln, 1e-9))[:, None]
    bent = nrm - g * 0.85
    bent /= np.linalg.norm(bent, axis=1)[:, None]
    bit = np.cross(nrm, tan) * sign[:, None]
    tsn = np.stack([(bent * tan).sum(axis=1), (bent * bit).sum(axis=1), (bent * nrm).sum(axis=1)], axis=1)

    def image(values, fallback):
        img = np.tile(np.array(fallback, dtype=float), (TEX, TEX, 1))
        img[filled] = values
        return np.clip(T.dilate(img, filled), 0, 1)

    orm = np.stack([np.ones(n_tex), rough, np.zeros(n_tex)], axis=1)
    orm_img = image(orm, (1, 0.6, 0))
    orm_img = (orm_img[0::2, 0::2] + orm_img[1::2, 0::2] + orm_img[0::2, 1::2] + orm_img[1::2, 1::2]) / 4
    print("ATLAS", name, "pokrycie %.0f%%" % (100.0 * n_tex / TEX / TEX))
    return {"albedo": image(albedo, (0.3, 0.3, 0.25)), "normal": image(tsn * 0.5 + 0.5, (0.5, 0.5, 1.0)), "orm": orm_img}


def save_image(name, arr, tmp, non_color):
    size = arr.shape[0]
    img = bpy.data.images.new(name, size, size, alpha=False)
    if non_color:
        img.colorspace_settings.name = "Non-Color"
    buf = np.ones((size, size, 4), np.float32)
    buf[:, :, :3] = arr
    img.pixels.foreach_set(buf.ravel())
    img.filepath_raw = os.path.join(tmp, name + ".png")
    img.file_format = "PNG"
    img.save()
    return img


def textured_material(name, images, double=False):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]

    def tex(key):
        node = nt.nodes.new("ShaderNodeTexImage")
        node.image = images[key]
        return node

    vc = nt.nodes.new("ShaderNodeVertexColor")
    vc.layer_name = "Col"
    mul = nt.nodes.new("ShaderNodeMix")
    mul.data_type = "RGBA"
    mul.blend_type = "MULTIPLY"
    mul.inputs["Factor"].default_value = 1.0
    nt.links.new(tex("albedo").outputs["Color"], mul.inputs["A"])
    nt.links.new(vc.outputs["Color"], mul.inputs["B"])
    nt.links.new(mul.outputs["Result"], bsdf.inputs["Base Color"])
    nm = nt.nodes.new("ShaderNodeNormalMap")
    nt.links.new(tex("normal").outputs["Color"], nm.inputs["Color"])
    nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(tex("orm").outputs["Color"], sep.inputs["Color"])
    nt.links.new(sep.outputs["Green"], bsdf.inputs["Roughness"])
    nt.links.new(sep.outputs["Blue"], bsdf.inputs["Metallic"])
    m.use_backface_culling = not double
    return m


def eye_material(name, rgb, strength):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    bsdf = m.node_tree.nodes["Principled BSDF"]
    lin = tuple((c / 255.0) ** 2.2 for c in rgb) + (1.0,)
    bsdf.inputs["Base Color"].default_value = lin
    bsdf.inputs["Emission Color"].default_value = lin
    bsdf.inputs["Emission Strength"].default_value = strength
    bsdf.inputs["Roughness"].default_value = 0.25
    m.use_backface_culling = True
    return m


def assign_materials(name, spec, obj, maps, tmp):
    images = {k: save_image(k, v, tmp, k != "albedo") for k, v in maps.items()}
    mats = [textured_material(name + "_skin", images), textured_material(name + "_cloth", images, True),
            eye_material(name + "_eye", spec["eye"], spec["eye_strength"])]
    for o in [obj]:
        me = o.data
        tag = attr(me, "tag", "value", 1, np.int32)
        slot = np.zeros(len(tag), np.int32)
        slot[np.isin(tag, SHEETS)] = 1
        slot[tag == EYE_TAG] = 2
        used = sorted(set(slot.tolist()))
        me.materials.clear()
        for u in used:
            me.materials.append(mats[u])
        me.polygons.foreach_set("material_index", np.searchsorted(used, slot).astype(np.int32))
        for n in ("dp", "tag"):
            me.attributes.remove(me.attributes[n])
        me.update()


# ---------------------------------------------------------------- eksport i podgląd


def mesh_stats():
    bpy.context.view_layer.update()
    tris, lo, hi = 0, Vector((1e9,) * 3), Vector((-1e9,) * 3)
    for o in bpy.context.scene.objects:
        if o.type != "MESH":
            continue
        o.data.calc_loop_triangles()
        tris += len(o.data.loop_triangles)
        for v in o.data.vertices:
            p = o.matrix_world @ v.co
            for i in range(3):
                lo[i] = min(lo[i], p[i])
                hi[i] = max(hi[i], p[i])
    return tris, lo, hi


def export(path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", export_yup=True, export_apply=True,
                              export_skins=True, export_def_bones=False, export_materials="EXPORT", export_cameras=False, export_lights=False,
                              export_vertex_color="MATERIAL", export_tangents=True, export_image_format="AUTO")
    print("ZAPISANO", path)


def preview(prefix):
    """Rzuty z przodu, z boku i z tyłu (Eevee) na szarym tle, z podłogą."""
    scene = bpy.context.scene
    scene.render.engine = "BLENDER_EEVEE"
    scene.view_settings.view_transform = "Standard"
    scene.render.resolution_x = 700
    scene.render.resolution_y = 900
    world = bpy.data.worlds.new("w")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    bg.inputs["Color"].default_value = lin((140, 142, 146))
    bg.inputs["Strength"].default_value = 1.0
    for name, energy, rot in (("key", 3.2, (0.8, 0.0, 2.55)), ("fill", 1.4, (1.1, 0.0, -2.2)), ("rim", 2.0, (1.0, 0.0, 0.2))):
        light = bpy.data.lights.new(name, "SUN")
        light.energy = energy
        lo = bpy.data.objects.new(name, light)
        scene.collection.objects.link(lo)
        lo.rotation_euler = rot
    bpy.ops.mesh.primitive_plane_add(size=30.0, location=(0, 0, -0.002))
    floor = bpy.context.object
    fm = bpy.data.materials.new("floor")
    fm.use_nodes = True
    fm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = lin((120, 120, 122))
    floor.data.materials.append(fm)
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
    scene.collection.objects.link(cam)
    cam.data.lens = 85
    scene.camera = cam
    centre = Vector((0, 0.05, 0.95))
    for view, d in (("front", V(0.22, 1, 0.14)), ("side", V(1, 0.04, 0.1)), ("back", V(-0.2, -1, 0.14))):
        cam.location = centre + d.normalized() * 5.4
        cam.rotation_euler = (centre - cam.location).to_track_quat("-Z", "Y").to_euler()
        scene.render.filepath = "%s_%s.png" % (prefix, view)
        bpy.ops.render.render(write_still=True)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out = argv[argv.index("--out") + 1] if "--out" in argv else OUT_DIR
    prev = argv[argv.index("--preview") + 1] if "--preview" in argv else None
    only = argv[argv.index("--only") + 1] if "--only" in argv else None
    for name, spec in CREATURES.items():
        if only and name != only:
            continue
        spec["build"]()
        obj, w = assemble(spec)
        co, _no = mesh_arrays(obj.data)
        unwrap(obj, w)
        maps = bake_textures(name, spec, obj, w)
        bake_ao([obj])
        lift = -float(co[:, 2].min())  # najniższy punkt na podłożu
        with tempfile.TemporaryDirectory() as tmp:
            assign_materials(name, spec, obj, maps, tmp)
            co, _no = mesh_arrays(obj.data)
            co[:, 2] += lift
            obj.data.vertices.foreach_set("co", co.astype(np.float32).ravel())
            obj.data.update()
            rig(obj, w, lift)
            tris, lo, hi = mesh_stats()
            print("TROJKATY", name, tris, "wymiary min", tuple(round(v, 3) for v in lo), "max", tuple(round(v, 3) for v in hi))
            export(os.path.join(out, name + ".glb"))
            if prev:
                os.makedirs(prev, exist_ok=True)
                preview(os.path.join(prev, name))


if __name__ == "__main__":
    main()
