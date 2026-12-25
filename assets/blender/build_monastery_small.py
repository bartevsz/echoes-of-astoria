"""Mały kościół klasztorny Ala Sol (pomniejszony wariant, strefa ~35 x 21 m mapy world.blend).

Budowany od zera z prostych, zamkniętych brył: mury, szczyty i połacie dachu stykają się (z wnętrza nie widać nieba
poza otwartą bramą). Ławy, siedziska, brama i popiersie w skali człowieka. Popiersie Ala Solusa buduje
generate_paladin_bust.py (ten sam kod zapisuje paladin_bust.glb).

Uruchomienie (żaden plik .blend nie jest otwierany):
  nice -n 15 blender -b --factory-startup -P assets/blender/build_monastery_small.py -- [out.glb] [preview_dir]
Układ Blendera: X wschód, Y północ, Z góra (w Godot: z = -y). Ołtarz na zachodzie, brama w północnym murze.
"""
import math
import os
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = argv[0] if len(argv) > 0 and argv[0] else os.path.join(ROOT, "assets/models/structures/ala_sol_monastery.glb")
PREVIEW = argv[1] if len(argv) > 1 else ""
sys.path.insert(0, HERE)
import generate_paladin_bust  # noqa: E402
UP = Vector((0, 0, 1))


# --- materiały ----------------------------------------------------------------------------------------
# Sloty M_* mają nazwy kafli z assets/concepts/tekstury_budynkow_arkusz.png (biblioteka materiałów podmieni je po
# nazwie); kolory zastępcze (sRGB) z palet arkusza. Pozostałe nazwy to detale spoza arkusza, w tej samej rodzinie.
MAT_DEFS = {   # nazwa: (sRGB, szorstkość, metaliczność, emisja liniowa, dwustronny)
    "M_Wall_Fieldstone": ((0.40, 0.40, 0.36), 0.92, 0.0, None, False),     # 02
    "M_Wall_CrumblingPlaster": ((0.58, 0.54, 0.46), 0.93, 0.0, None, False),   # 03
    "M_Foundation": ((0.49, 0.49, 0.44), 0.9, 0.0, None, False),           # 12
    "M_Roof_Slate": ((0.25, 0.28, 0.31), 0.75, 0.0, None, False),          # 06
    "M_Door_Oak": ((0.34, 0.25, 0.17), 0.82, 0.0, None, False),            # 11
    "M_Timber_Charred": ((0.17, 0.14, 0.12), 0.88, 0.0, None, False),      # 14
    "M_Window_Glass": ((0.36, 0.30, 0.20), 0.3, 0.0, (0.55, 0.36, 0.14), True),  # 15
    "M_Door_Oak_Panel": ((0.34, 0.25, 0.17), 0.82, 0.0, None, False),
    "M_Wall_Fieldstone_Ext": ((0.40, 0.40, 0.36), 0.92, 0.0, None, False),  # lica zewnętrzne (lekko zwietrzałe)
    "statue_stone": ((0.62, 0.59, 0.52), 0.88, 0.0, None, False),
    "M_Pew_Oak": ((0.34, 0.24, 0.16), 0.75, 0.0, None, False),           # ławy (model użytkownika)
    "wood_oak": ((0.40, 0.30, 0.20), 0.82, 0.0, None, False),
    "forged_iron": ((0.19, 0.17, 0.17), 0.55, 0.8, None, False),
    "flame_glow": ((0.80, 0.62, 0.36), 0.3, 0.0, (1.0, 0.68, 0.28), True),
    "candle_wax": ((0.74, 0.68, 0.54), 0.7, 0.0, None, False),
    "slit_dark": ((0.13, 0.125, 0.12), 1.0, 0.0, None, False),
    "banner_cloth": ((0.38, 0.09, 0.08), 0.9, 0.0, None, True),
    "bronze": ((0.58, 0.44, 0.24), 0.48, 0.85, None, False),
}
_mats = {}


def get_mat(name):
    if name in _mats:
        return _mats[name]
    col, rough, metal, emit, double = MAT_DEFS[name]
    lin = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in col]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes.get("Principled BSDF")
    b.inputs["Base Color"].default_value = (*lin, 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    if emit:
        b.inputs["Emission Color"].default_value = (*emit, 1)
        b.inputs["Emission Strength"].default_value = 2.0
    m.use_backface_culling = not double
    m.diffuse_color = (*lin, 1)
    _mats[name] = m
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


class Builder:
    """Siatka z bryłami zamkniętymi (orientacja poprawiana objętością) i płatami (materiały dwustronne)."""

    def __init__(self, name):
        self.name = name
        self.bm = bmesh.new()
        self.mats = []
        self.cur = None

    def slot(self, m):
        if m not in self.mats:
            self.mats.append(m)
        return self.mats.index(m)

    def begin(self):
        self.cur = []

    def end(self):
        vol = 0.0
        for f in self.cur:
            vs = [v.co for v in f.verts]
            for i in range(1, len(vs) - 1):
                vol += vs[0].dot(vs[i].cross(vs[i + 1]))
        if vol < 0:
            for f in self.cur:
                f.normal_flip()
        bmesh.ops.remove_doubles(self.bm, verts=list({v for f in self.cur for v in f.verts}), dist=1e-5)
        self.cur = None

    def face(self, pts, m):
        vs = [self.bm.verts.new(Vector(p)) for p in pts]
        try:
            f = self.bm.faces.new(vs)
        except ValueError:
            for v in vs:
                self.bm.verts.remove(v)
            return None
        f.material_index = self.slot(m)
        if self.cur is not None:
            self.cur.append(f)
        return f

    def box(self, c, size, m, rot=None):
        hx, hy, hz = size[0] / 2, size[1] / 2, size[2] / 2
        R = rot if rot is not None else Matrix.Identity(3)
        c = Vector(c)
        k = [c + R @ Vector((sx * hx, sy * hy, sz * hz)) for sz in (-1, 1) for sy in (-1, 1) for sx in (-1, 1)]
        self.begin()
        for q in [(0, 2, 3, 1), (4, 5, 7, 6), (0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5)]:
            self.face([k[i] for i in q], m)
        self.end()

    def beam(self, p0, p1, w, h, m):
        p0, p1 = Vector(p0), Vector(p1)
        d = p1 - p0
        L = d.length
        if L < 1e-4:
            return
        x = d / L
        y = UP.cross(x)
        y = y.normalized() if y.length > 1e-5 else Vector((0, 1, 0))
        z = x.cross(y)
        R = Matrix((x, y, z)).transposed()
        self.box((p0 + p1) / 2, (L, w, h), m, R)

    def frustum(self, base, r0, r1, h, segs, m, top=True, phase=0.0, sx=1.0, sy=1.0, bottom=True):
        base = Vector(base)
        if segs >= 8:                                  # gęstsze krągłości (budżet 23.12: ok. 1,5x)
            segs = segs * 3 // 2

        def ring(r, z):
            return [base + Vector((sx * r * math.cos(phase + 2 * math.pi * i / segs), sy * r * math.sin(phase + 2 * math.pi * i / segs), z)) for i in range(segs)]
        self.begin()
        r0_ = ring(r0, 0)
        if r1 <= 1e-4:
            apex = base + Vector((0, 0, h))
            for i in range(segs):
                self.face([r0_[i], r0_[(i + 1) % segs], apex], m)
            if bottom:
                self.face(r0_[::-1], m)
            self.end()
            return
        r1_ = ring(r1, h)
        for i in range(segs):
            j = (i + 1) % segs
            self.face([r0_[i], r0_[j], r1_[j], r1_[i]], m)
        if bottom:
            self.face(r0_[::-1], m)
        if top:
            self.face(r1_, m)
        self.end()

    def prism(self, fr, pts, d0, d1, m):
        """Wyciągnięcie wielokąta (u,z) w ramie ściany od głębokości d0 do d1."""
        fv = [fr.W(u, z, d1) for u, z in pts]
        bv = [fr.W(u, z, d0) for u, z in pts]
        n = len(pts)
        self.begin()
        self.face(fv, m)
        self.face(bv[::-1], m)
        for i in range(n):
            j = (i + 1) % n
            self.face([bv[i], bv[j], fv[j], fv[i]], m)
        self.end()

    def ring_strip(self, fr, outer, inner, d0, d1, m):
        """Pasmo między dwiema łamanymi (u,z) (otwarte na dole), jako zamknięta bryła z czworokątów."""
        n = len(outer)
        fo = [fr.W(u, z, d1) for u, z in outer]
        fi = [fr.W(u, z, d1) for u, z in inner]
        bo = [fr.W(u, z, d0) for u, z in outer]
        bi = [fr.W(u, z, d0) for u, z in inner]
        self.begin()
        for i in range(n - 1):
            j = i + 1
            self.face([fo[i], fo[j], fi[j], fi[i]], m)
            self.face([bi[i], bi[j], bo[j], bo[i]], m)
            self.face([bo[i], bo[j], fo[j], fo[i]], m)
            self.face([fi[i], fi[j], bi[j], bi[i]], m)
        for k in (0, n - 1):
            self.face([bo[k], bi[k], fi[k], fo[k]], m)
        self.end()

    def profile(self, fr, prof_dz, u0, u1, m):
        """Bryła: wielokąt w płaszczyźnie (d,z) wyciągnięty wzdłuż u od u0 do u1."""
        a = [fr.W(u0, z, d) for d, z in prof_dz]
        b = [fr.W(u1, z, d) for d, z in prof_dz]
        n = len(prof_dz)
        self.begin()
        self.face(b, m)
        self.face(a[::-1], m)
        for i in range(n):
            j = (i + 1) % n
            self.face([a[i], a[j], b[j], b[i]], m)
        self.end()

    def loft(self, rings, m, segs=20, cap=True):
        """rings: lista (z, rx, ry, cx, cy). Zamknięta bryła o przekrojach eliptycznych."""
        rs = []
        for z, rx, ry, cx, cy in rings:
            rs.append([Vector((cx + rx * math.cos(2 * math.pi * i / segs), cy + ry * math.sin(2 * math.pi * i / segs), z)) for i in range(segs)])
        self.begin()
        for k in range(len(rs) - 1):
            for i in range(segs):
                j = (i + 1) % segs
                self.face([rs[k][i], rs[k][j], rs[k + 1][j], rs[k + 1][i]], m)
        if cap:
            self.face(rs[0][::-1], m)
            self.face(rs[-1], m)
        self.end()

    def flat(self, pts, m):
        return self.face(pts, m)

    def fix_slots(self):
        """Skrzydła bramy: całe drzwi na UV 0..1. Mury i wieża: lica zewnętrzne dostają osobny slot (zużycie)."""
        uv = self.bm.loops.layers.uv.verify()
        names = list(self.mats)
        for f in list(self.bm.faces):
            m = names[f.material_index]
            c = f.calc_center_median()
            if m == "M_Door_Oak_Panel":
                x0 = G0 - 1.3 if c.x < GX else G1 + 0.1
                for l in f.loops:
                    l[uv].uv = ((l.vert.co.x - x0) / 1.2, l.vert.co.z / G_SPRING)
            elif m == "M_Wall_Fieldstone" and self.name in ("Walls-col", "Tower-col") and (abs(c.x) > HX + 0.05 or abs(c.y) > HY + 0.05):
                f.material_index = self.slot("M_Wall_Fieldstone_Ext")

    def finish(self, bevel=0.0):
        if not self.bm.faces:
            return None
        smooth_mesh(self.bm, bevel)
        box_uv(self.bm)
        self.fix_slots()
        me = bpy.data.meshes.new(self.name)
        self.bm.to_mesh(me)
        for m in self.mats:
            me.materials.append(get_mat(m))
        ob = bpy.data.objects.new(self.name, me)
        bpy.context.scene.collection.objects.link(ob)
        weighted_normals(ob)
        self.bm.free()
        return ob


def empty(name, loc, scale=(1, 1, 1), yaw=0.0, kind="PLAIN_AXES"):
    e = bpy.data.objects.new(name, None)
    e.empty_display_type = kind
    e.location = loc
    e.scale = scale
    e.rotation_euler = (0, 0, yaw)
    bpy.context.scene.collection.objects.link(e)
    return e


class Fr:
    """Rama powierzchni ściany: p0 punkt na ścianie, n normalna (pozioma, na zewnątrz), t = UP x n."""

    def __init__(self, p0, n):
        self.p0 = Vector(p0)
        self.n = Vector(n).normalized()
        self.t = UP.cross(self.n).normalized()

    def W(self, u, z, d=0.0):
        return self.p0 + self.t * u + self.n * d + UP * (z - self.p0.z)

    def rot(self):
        return Matrix((self.t, self.n, UP)).transposed()

    def u_of(self, p):
        return (Vector(p) - self.p0).dot(self.t)

    def box(self, b, u, z, d, size, m):
        b.box(self.W(u, z, d), size, m, self.rot())


# --- wymiary [m] ---------------------------------------------------------------------------------------
HX, HY = 11.0, 5.5          # wnętrze 22 x 11
T = 0.8                     # grubość murów
OX, OY = HX + T, HY + T
WALL_H = 7.0                # okap; stosunek do szerokości nawy 0,64
RIDGE = 14.0                # kalenica; spadek 48 stopni (> floor_max_angle gracza)
K = (RIDGE - WALL_H) / OY   # spadek połaci: z(y) = RIDGE - |y| * K
EAVE_Y = OY + 0.5
ZB = -1.0                   # fundament pod posadzką
GX, GW = 6.0, 2.4           # brama: oś i szerokość
G0, G1 = GX - GW / 2, GX + GW / 2
G_SPRING, G_APEX = 2.7, 3.8

AISLE_HALF = 1.0            # nawa środkowa 2,0 m
PEW_L, PEW_SEAT_H, PEW_PITCH = 3.25, 0.45, 1.5   # boczne przejście 1,25 m; prześwit między rzędami 0,99 m
SEATS_PER_PEW = 3
# rzędy (x środka ławy): przed pierwszym >= 0,95 m od murku zejścia; przerwa naprzeciw bramy
PEW_ROWS = [-5.75 + PEW_PITCH * i for i in range(7)] + [8.15, 9.65]
CROSS_HALF = 1.9            # przejście od bramy do nawy
# krypta pod ołtarzem; zejście wzdłuż nawy, przed ołtarzem, od północy na południe
FZ = -2.9                   # posadzka krypty (strop = spód posadzki kościoła -0,3: wysokość 2,6 m)
CX0, CX1, CYS, CYN = -11.0, -6.9, -4.9, -0.66   # wnętrze komory
RX0, RX1 = -8.5, -7.1       # szerokość zejścia 1,4 m
RAMP_TOP_Y = 4.4            # spadek 30 stopni od tego miejsca do CYN
OPEN_Y0 = 0.2               # otwór w posadzce: OPEN_Y0..RAMP_TOP_Y (nad resztą rampy strop, prześwit >= 2,1 m)


def extrude(b, pts, vec, m):
    """Zamknięta bryła: płaski wielokąt (punkty 3D) przesunięty o wektor."""
    a = [Vector(p) for p in pts]
    c = [p + Vector(vec) for p in a]
    n = len(a)
    b.begin()
    b.face(a[::-1], m)
    b.face(c, m)
    for i in range(n):
        j = (i + 1) % n
        b.face([a[i], a[j], c[j], c[i]], m)
    b.end()


def block(b, x0, x1, y0, y1, z0, z1, m):
    b.box(((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2), (x1 - x0, y1 - y0, z1 - z0), m)


def arch_pts(u0, u1, spring, apex, k=12):
    """Ostrołuk od (u0, spring) przez wierzchołek do (u1, spring)."""
    mid = (u0 + u1) / 2
    w = u1 - u0
    h = apex - spring
    out = []
    for i in range(k + 1):
        t = i / k
        out.append((u0 + (mid - u0) * t, spring + h * math.sin(t * math.pi / 2) ** 0.85))
    out += [(u1 - (p[0] - u0), p[1]) for p in out[::-1][1:]]
    return out


def lancet(b, fr, u, zb, w, ztop, frame="M_Foundation", glass="M_Window_Glass"):
    """Okno ostrołukowe jako płaska nakładka na pełnym murze (bez otworu w skorupie)."""
    spring = ztop - w * 0.8
    for hw, z0, z1, d, m in ((w / 2 + 0.18, zb - 0.18, ztop + 0.22, 0.05, frame), (w / 2, zb, ztop, 0.08, glass)):
        sp = spring if m == glass else spring + 0.02
        poly = [(u - hw, z0), (u + hw, z0)] + arch_pts(u - hw, u + hw, sp, z1)[::-1]
        extrude(b, [fr.W(pu, pz, 0.0) for pu, pz in poly], fr.n * d, m)
    for dz in (0.0, (spring - zb) * 0.5):
        fr.box(b, u, zb + dz + 0.6, 0.095, (w, 0.02, 0.06), "forged_iron")
    fr.box(b, u, (zb + ztop) / 2, 0.095, (0.06, 0.02, ztop - zb - 0.1), "forged_iron")
    # głębia okna: profilowane obramienie wystające przed szybę i ukośny parapet
    hw = w / 2
    outer = [(u - hw - 0.17, zb)] + arch_pts(u - hw - 0.17, u + hw + 0.17, spring, ztop + 0.24) + [(u + hw + 0.17, zb)]
    inner = [(u - hw, zb)] + arch_pts(u - hw, u + hw, spring, ztop) + [(u + hw, zb)]
    b.ring_strip(fr, outer, inner, 0.0, 0.2, frame)
    fr.box(b, u, zb - 0.1, 0.13, (w + 0.5, 0.26, 0.14), frame)


def rose(b, fr, zc, r):
    def disc(rr, d, m, n=32):
        extrude(b, [fr.W(rr * math.cos(2 * math.pi * i / n), zc + rr * math.sin(2 * math.pi * i / n), 0.0) for i in range(n)], fr.n * d, m)
    disc(r + 0.28, 0.05, "M_Foundation")
    disc(r, 0.08, "M_Window_Glass")
    disc(r * 0.22, 0.12, "M_Foundation")
    for i in range(8):
        a = math.pi * i / 4
        p0 = fr.W(0, zc, 0.11)
        b.beam(p0, fr.W(r * math.cos(a), zc + r * math.sin(a), 0.11), 0.08, 0.05, "forged_iron")


def banner(b, fr, u, ztop, w, h):
    fr.box(b, u, ztop + 0.04, 0.14, (w + 0.3, 0.06, 0.06), "forged_iron")
    poly = [(u - w / 2, ztop), (u - w / 2, ztop - h), (u, ztop - h + w * 0.45), (u + w / 2, ztop - h), (u + w / 2, ztop)]
    extrude(b, [fr.W(pu, pz, 0.12) for pu, pz in poly], fr.n * 0.02, "banner_cloth")
    n = 16
    extrude(b, [fr.W(u + 0.22 * math.cos(2 * math.pi * i / n), ztop - h * 0.4 + 0.22 * math.sin(2 * math.pi * i / n), 0.14)
                for i in range(n)], fr.n * 0.015, "bronze")


def flame(b, p):
    p = Vector(p)
    b.frustum(p, 0.035, 0.035, 0.18, 6, "candle_wax")
    b.frustum(p + Vector((0, 0, 0.18)), 0.045, 0.0, 0.14, 6, "flame_glow", bottom=False)


def chandelier(b, x, z, r=0.9):
    n = 14
    pts = [Vector((x + r * math.cos(2 * math.pi * i / n), r * math.sin(2 * math.pi * i / n), z)) for i in range(n)]
    for i in range(n):
        b.beam(pts[i], pts[(i + 1) % n], 0.07, 0.07, "forged_iron")
    for i in range(0, n, 2):
        flame(b, pts[i] + Vector((0, 0, 0.03)))
    top = Vector((x, 0, WALL_H - 0.2))
    for i in (0, 5, 9):
        b.beam(pts[i], top, 0.025, 0.025, "forged_iron")


def candelabrum(b, p, h=1.7):
    p = Vector(p)
    b.frustum(p, 0.22, 0.1, 0.2, 8, "forged_iron")
    b.frustum(p + Vector((0, 0, 0.2)), 0.04, 0.035, h - 0.35, 6, "forged_iron")
    b.frustum(p + Vector((0, 0, h - 0.15)), 0.06, 0.17, 0.12, 10, "forged_iron")
    flame(b, p + Vector((0, 0, h - 0.04)))


# pusta scena (--factory-startup dodaje kostkę, kamerę i światło)
for o in list(bpy.data.objects):
    bpy.data.objects.remove(o, do_unlink=True)

walls = Builder("Walls-col")
roof = Builder("Roof-col")
floor = Builder("Floor-col")
tower = Builder("Tower-col")
clo = Builder("Cloister-col")
furn = Builder("Furnishing-col")
pew_col = Builder("PewsCol-colonly")   # ciasne pudła: siedzisko i oparcie
deco = Builder("Decor")

# --- skorupa -------------------------------------------------------------------------------------------
block(walls, -OX, OX, -OY, -HY, ZB, WALL_H, "M_Wall_Fieldstone")           # południe
block(walls, -OX, G0, HY, OY, ZB, WALL_H, "M_Wall_Fieldstone")             # północ: po bokach bramy
block(walls, G1, OX, HY, OY, ZB, WALL_H, "M_Wall_Fieldstone")
lintel = [(G0, WALL_H), (G0, G_SPRING)] + arch_pts(G0, G1, G_SPRING, G_APEX)[1:-1] + [(G1, G_SPRING), (G1, WALL_H)]
extrude(walls, [(x, HY, z) for x, z in lintel], (0, T, 0), "M_Wall_Fieldstone")
for x0 in (-OX, HX):
    block(walls, x0, x0 + T, -HY - 0.02, HY + 0.02, ZB, WALL_H, "M_Wall_Fieldstone")
    # szczyt: trójkąt wsunięty 8 cm w połacie
    extrude(walls, [(x0, -OY, WALL_H - 0.02), (x0, OY, WALL_H - 0.02), (x0, OY, WALL_H + 0.06), (x0, 0, RIDGE + 0.08),
                    (x0, -OY, WALL_H + 0.06)], (T, 0, 0), "M_Wall_Fieldstone")

eave_z = RIDGE - EAVE_Y * K
for s in (1, -1):
    extrude(roof, [(-OX - 0.4, -s * 0.06, RIDGE + 0.06 * K), (-OX - 0.4, s * EAVE_Y, eave_z),
                   (-OX - 0.4, s * EAVE_Y, eave_z + 0.42), (-OX - 0.4, -s * 0.06, RIDGE + 0.06 * K + 0.42)],
            (2 * OX + 0.8, 0, 0), "M_Roof_Slate")
    for x in (-9.0, -5.0, -1.0, 3.0, 7.0, 9.9):   # krokwie pod połacią
        furn_p0 = Vector((x, s * HY, RIDGE - HY * K - 0.1))
        deco.beam(furn_p0, Vector((x, 0, RIDGE - 0.12)), 0.18, 0.18, "M_Timber_Charred")
    block(deco, -HX, HX, s * HY - 0.09, s * HY + 0.09, WALL_H - 0.22, WALL_H, "M_Timber_Charred")
for x in (-7.0, -3.0, 1.0, 5.0, 9.0):              # belki ściągowe i wieszaki
    block(deco, x - 0.14, x + 0.14, -HY - 0.1, HY + 0.1, WALL_H - 0.24, WALL_H + 0.04, "M_Timber_Charred")
    block(deco, x - 0.1, x + 0.1, -0.1, 0.1, WALL_H, RIDGE - 0.1, "M_Timber_Charred")
block(roof, -OX - 0.4, OX + 0.4, -0.12, 0.12, RIDGE + 0.36, RIDGE + 0.6, "M_Timber_Charred")
for x in (-OX, OX):
    block(deco, x - 0.09, x + 0.09, -0.09, 0.09, RIDGE + 0.5, RIDGE + 1.9, "forged_iron")
    block(deco, x - 0.09, x + 0.09, -0.45, 0.45, RIDGE + 1.35, RIDGE + 1.52, "forged_iron")

# narożniki z ciosanych bloków i dachówki wzdłuż okapów (osobna bryła z szerszą fazą)
quoins = Builder("Quoins")
for sx in (-1, 1):
    for sy in (-1, 1):
        z, k = 0.76, 0
        while z + 0.42 < WALL_H - 0.47:
            lx, ly = (0.85, 0.45) if k % 2 == 0 else (0.45, 0.85)
            block(quoins, sx * (OX + 0.06) - (lx if sx > 0 else 0.0), sx * (OX + 0.06) + (lx if sx < 0 else 0.0),
                  sy * (OY + 0.06) - (ly if sy > 0 else 0.0), sy * (OY + 0.06) + (ly if sy < 0 else 0.0), z, z + 0.42, "M_Foundation")
            z += 0.45
            k += 1
for s in (1, -1):
    x, k = -OX - 0.4, 0
    while x < OX + 0.38:
        w = min(0.42 + 0.06 * ((k * 7) % 3 - 1), OX + 0.4 - x)
        drop = 0.03 * ((k * 5) % 4)
        quoins.beam((x + w / 2, s * (EAVE_Y - 0.35), eave_z + 0.35 * K + 0.43), (x + w / 2, s * (EAVE_Y + 0.07 + drop), eave_z - 0.07 * K + 0.41), w - 0.03, 0.06, "M_Roof_Slate")
        x += w
        k += 1

# posadzka, płyta przed bramą (równo, bez stopni)
block(floor, -OX, OX, -OY, OPEN_Y0, -0.3, 0.02, "M_Foundation")      # posadzka z otworem zejścia
block(floor, -OX, RX0, OPEN_Y0, RAMP_TOP_Y, -0.3, 0.02, "M_Foundation")
block(floor, RX1, OX, OPEN_Y0, RAMP_TOP_Y, -0.3, 0.02, "M_Foundation")
block(floor, -OX, OX, RAMP_TOP_Y, OY, -0.3, 0.02, "M_Foundation")
block(floor, -14.0, -OX, -8.0, OY, ZB, 0.02, "M_Foundation")          # opaska od zachodu (przykrywa skraj wykopu)
block(floor, GX - 3.0, GX + 3.0, OY, 11.5, ZB, 0.02, "M_Foundation")

# cokół z ciężkich ciosów fundamentowych (tylko od zewnątrz, przerwa na bramę)
PL = 0.1
for x0, x1, y0, y1 in ((-OX - PL, OX + PL, -OY - PL, -OY), (-OX + 4.0, G0 - 0.35, OY, OY + PL), (G1 + 0.35, OX + PL, OY, OY + PL),
                       (-OX - PL, -OX, -OY, OY), (OX, OX + PL, -OY, OY)):
    block(walls, x0, x1, y0, y1, ZB, 0.75, "M_Foundation")

# przypory ze skośnymi nakrywami (> 45 stopni)
BUTTS = [(x, 1) for x in (-6.0, -2.0, 2.0, 11.35)] + [(x, -1) for x in (-11.35, 11.35)]
for x, s in BUTTS:
    extrude(walls, [(x - 0.35, s * OY, ZB), (x - 0.35, s * (OY + 0.7), ZB), (x - 0.35, s * (OY + 0.7), 4.4),
                    (x - 0.35, s * OY, 5.6)], (0.7, 0, 0), "M_Wall_Fieldstone")
for s in (1, -1):                                   # gzyms pod okapem
    block(walls, -OX - 0.06, OX + 0.06, s * OY - 0.09, s * OY + 0.09, WALL_H - 0.45, WALL_H - 0.25, "M_Foundation")

# obramienie portalu i rozwarte skrzydła (płasko przy murze od środka)
gfr = Fr((GX, OY, 0), (0, 1, 0))
outer = [(G0 - GX - 0.35, 0.0)] + [(u, z) for u, z in arch_pts(G0 - GX - 0.35, G1 - GX + 0.35, G_SPRING, G_APEX + 0.4)] + [(G1 - GX + 0.35, 0.0)]
inner = [(G0 - GX, 0.0)] + [(u, z) for u, z in arch_pts(G0 - GX, G1 - GX, G_SPRING, G_APEX)] + [(G1 - GX, 0.0)]
deco.ring_strip(gfr, outer, inner, 0.0, 0.14, "M_Foundation")
for x0, x1 in ((G0 - 1.3, G0 - 0.1), (G1 + 0.1, G1 + 1.3)):
    block(furn, x0, x1, HY - 0.12, HY, 0.02, G_SPRING, "M_Door_Oak_Panel")
    for z in (0.4, 1.4, 2.35):
        block(deco, x0, x1, HY - 0.15, HY - 0.11, z, z + 0.1, "forged_iron")

# okna, rozety, chorągwie
nin = Fr((0, HY, 0), (0, -1, 0))     # wnętrze muru północnego: u = x
sin_ = Fr((0, -HY, 0), (0, 1, 0))    # wnętrze południowego: u = -x
nout = Fr((0, OY, 0), (0, 1, 0))     # u = -x
sout = Fr((0, -OY, 0), (0, -1, 0))   # u = x
for x in (-8.0, -4.0, 0.0, 9.6):
    lancet(deco, nin, nin.u_of((x, HY, 0)), 2.6, 1.0, 5.6)
for x in (-8.0, -4.0, 0.0, 4.0, 8.0):
    lancet(deco, sin_, sin_.u_of((x, -HY, 0)), 2.6, 1.0, 5.6)
    lancet(deco, sout, sout.u_of((x, -OY, 0)), 4.75, 0.8, 6.3)
for x in (-4.0, 0.0, 4.0, 9.6):
    lancet(deco, nout, nout.u_of((x, OY, 0)), 2.6, 1.0, 5.6)
for x in (-6.0, -2.0, 2.0):
    banner(deco, nin, nin.u_of((x, HY, 0)), 5.8, 0.9, 3.0)
for x in (-6.0, -2.0, 2.0, 6.0):
    banner(deco, sin_, sin_.u_of((x, -HY, 0)), 5.8, 0.9, 3.0)
west_in = Fr((-HX, 0, 0), (1, 0, 0))
east_in = Fr((HX, 0, 0), (-1, 0, 0))
rose(deco, west_in, 5.6, 1.5)
rose(deco, Fr((-OX, 0, 0), (-1, 0, 0)), 8.6, 1.3)
rose(deco, Fr((OX, 0, 0), (1, 0, 0)), 8.6, 1.3)
rose(deco, east_in, 6.0, 1.0)
for y in (-3.3, 3.3):
    banner(deco, west_in, west_in.u_of((-HX, y, 0)), 5.8, 1.2, 3.6)
for x_out, n_ in ((-OX, -1), (OX, 1)):
    fr_ = Fr((x_out, 0, 0), (n_, 0, 0))
    for y in (-3.2, 3.2):
        lancet(deco, fr_, fr_.u_of((x_out, y, 0)), 2.6, 0.9, 5.4)

# wieża (pełna bryła) w północno-zachodnim narożniku
TX0, TX1, TY0, TY1 = -OX, -OX + 4.0, OY, OY + 4.0
TH = 17.0
block(tower, TX0, TX1, TY0 - 0.02, TY1, ZB, TH, "M_Wall_Fieldstone")
for z in (7.0, 12.8, TH - 0.3):
    block(tower, TX0 - 0.15, TX1 + 0.15, TY0 - 0.02, TY1 + 0.15, z, z + 0.3, "M_Foundation")
tc = Vector(((TX0 + TX1) / 2, (TY0 + TY1) / 2, 0))
tower.frustum((tc.x, tc.y, TH), 3.1, 0.0, 5.4, 4, "M_Roof_Slate", phase=math.pi / 4)
block(deco, tc.x - 0.07, tc.x + 0.07, tc.y - 0.07, tc.y + 0.07, TH + 5.2, TH + 6.4, "forged_iron")
for n_ in (Vector((0, 1, 0)), Vector((-1, 0, 0)), Vector((1, 0, 0))):
    fr_ = Fr(Vector((tc.x, tc.y, 0)) + n_ * 2.0, n_)
    lancet(deco, fr_, 0.0, 14.0, 1.1, 16.0, glass="slit_dark")
    lancet(deco, fr_, 0.0, 9.2, 0.45, 11.0, glass="slit_dark")
    lancet(deco, fr_, 0.0, 3.2, 0.45, 4.8, glass="slit_dark")

# krużganek po południu
CY0, CY1 = -OY - 3.5, -OY
block(floor, -9.4, 9.4, CY0 - 0.1, CY1, ZB, 0.02, "M_Foundation")
for i in range(7):
    x = -9.0 + i * 3.0
    clo.frustum((x, CY0 + 0.2, 0.0), 0.3, 0.3, 0.25, 8, "M_Foundation")
    clo.frustum((x, CY0 + 0.2, 0.25), 0.2, 0.18, 2.65, 10, "M_Foundation")
    block(clo, x - 0.3, x + 0.3, CY0 - 0.1, CY0 + 0.5, 2.9, 3.15, "M_Foundation")
block(clo, -9.3, 9.3, CY0, CY0 + 0.4, 3.15, 3.45, "M_Timber_Charred")
extrude(clo, [(-9.5, CY0 - 0.3, 3.4), (-9.5, CY1 + 0.02, 4.4), (-9.5, CY1 + 0.02, 4.62), (-9.5, CY0 - 0.3, 3.62)],
        (19.0, 0, 0), "M_Roof_Slate")
WELL = Vector((0.0, -12.6, 0.0))
n = 12
for i in range(n):
    a0, a1 = 2 * math.pi * i / n, 2 * math.pi * (i + 1) / n
    clo.beam(WELL + Vector((0.8 * math.cos(a0), 0.8 * math.sin(a0), 0.4)),
             WELL + Vector((0.8 * math.cos(a1), 0.8 * math.sin(a1), 0.4)), 0.26, 0.8, "M_Foundation")
for x in (-0.95, 0.95):
    block(clo, x - 0.08, x + 0.08, WELL.y - 0.08, WELL.y + 0.08, 0.0, 2.6, "M_Timber_Charred")
block(clo, -1.05, 1.05, WELL.y - 0.08, WELL.y + 0.08, 2.6, 2.76, "M_Timber_Charred")

# --- krypta: komora, zejście, sarkofag, półki ----------------------------------------------------------
cry = Builder("Crypt-col")
block(cry, CX0 - 0.4, CX1 + 0.4, CYS - 0.4, CYN + 0.4, FZ - 0.4, FZ, "M_Foundation")
block(cry, CX0 - 0.4, CX0, CYS - 0.4, CYN + 0.4, FZ - 0.4, -0.3, "M_Wall_CrumblingPlaster")
block(cry, CX1, CX1 + 0.4, CYS - 0.4, CYN + 0.4, FZ - 0.4, -0.3, "M_Wall_CrumblingPlaster")
block(cry, CX0, CX1, CYS - 0.4, CYS, FZ - 0.4, -0.3, "M_Wall_CrumblingPlaster")
block(cry, CX0, RX0, CYN, CYN + 0.4, FZ - 0.4, -0.3, "M_Wall_Fieldstone")
block(cry, RX1, CX1, CYN, CYN + 0.4, FZ - 0.4, -0.3, "M_Wall_Fieldstone")
for x0 in (RX0 - 0.4, RX1):
    block(cry, x0, x0 + 0.4, CYN + 0.4, RAMP_TOP_Y, FZ - 0.4, -0.3, "M_Wall_Fieldstone")
block(cry, RX0, RX1, CYN, CYN + 0.4, FZ - 0.4, FZ, "M_Foundation")
ramp = Builder("CryptRamp-colonly")      # gładka kolizja; stopnie są tylko widoczne
extrude(ramp, [(RX0, CYN, FZ - 0.4), (RX0, RAMP_TOP_Y, FZ - 0.4), (RX0, RAMP_TOP_Y, 0.02), (RX0, CYN, FZ)],
        (RX1 - RX0, 0, 0), "M_Foundation")
NSTEP = 20
run = (RAMP_TOP_Y - CYN) / NSTEP
for i in range(NSTEP):
    top = FZ + (0.02 - FZ) * (i + 0.5) / NSTEP
    block(deco, RX0, RX1, CYN + i * run, CYN + (i + 1) * run, FZ - 0.1, top, "M_Wall_Fieldstone")
for x0 in (RX0 - 0.15, RX1):             # murek wokół otworu
    block(furn, x0, x0 + 0.15, OPEN_Y0 - 0.15, RAMP_TOP_Y, 0.02, 0.92, "M_Foundation")
block(furn, RX0, RX1, OPEN_Y0 - 0.15, OPEN_Y0, 0.02, 0.92, "M_Foundation")
block(cry, -10.55, -9.35, -4.1, -1.8, FZ, FZ + 0.75, "M_Foundation")          # sarkofag
block(cry, -10.65, -9.25, -4.2, -1.7, FZ + 0.75, FZ + 0.95, "M_Wall_Fieldstone")
block(deco, -10.0, -9.9, -3.8, -2.2, FZ + 0.95, FZ + 1.0, "bronze")
block(deco, -10.35, -9.55, -3.45, -3.35, FZ + 0.95, FZ + 1.0, "bronze")
for y0, y1 in ((-4.6, -3.0), (-2.6, -1.0)):                                    # półki na wschodniej ścianie
    for z in (0.5, 1.15, 1.8):
        block(deco, CX1 - 0.35, CX1, y0, y1, FZ + z, FZ + z + 0.06, "wood_oak")
    for y in (y0 + 0.03, y1 - 0.09):
        block(furn, CX1 - 0.35, CX1, y, y + 0.06, FZ, FZ + 1.9, "M_Timber_Charred")
    for k, (dy, z) in enumerate(((0.3, 0.56), (0.9, 1.21), (1.25, 0.56), (0.55, 1.86))):
        deco.frustum((CX1 - 0.18, y0 + dy, FZ + z), 0.11, 0.07, 0.24, 8, "bronze" if k % 2 else "wood_oak")
for x, y, z in ((-10.5, -4.0, FZ + 0.95), (-9.4, -1.9, FZ + 0.95), (CX1 - 0.18, -2.1, FZ + 1.21), (CX1 - 0.18, -4.3, FZ + 1.86)):
    flame(deco, (x, y, z))
for x, y in ((-10.6, -1.1), (-10.6, -4.5)):
    candelabrum(cry, (x, y, FZ), 1.3)
for i, (x, y) in enumerate(((-10.2, -1.3), (-8.0, -3.8))):
    empty("LIGHT_nave_crypt_%d" % i, (x, y, FZ + 0.2))
empty("MARK_crypt", (-8.0, -2.8, FZ))
empty("MARK_crypt_ramp_top", ((RX0 + RX1) / 2, RAMP_TOP_Y + 0.6, 0.02))

# ołtarz, świeczniki, żyrandole
block(furn, -10.0, -9.0, -1.3, 1.3, 0.02, 1.0, "M_Foundation")
block(furn, -10.08, -8.92, -1.4, 1.4, 1.0, 1.1, "M_Foundation")
block(deco, -8.93, -8.90, -0.45, 0.45, 0.35, 1.11, "banner_cloth")
block(deco, -HX, -HX + 0.1, -0.09, 0.09, 2.5, 4.2, "bronze")        # krzyż na ścianie za ołtarzem
block(deco, -HX, -HX + 0.1, -0.5, 0.5, 3.5, 3.68, "bronze")
for y in (-1.15, 1.15):
    flame(deco, (-9.5, y, 1.1))
empty("LIGHT_nave_altar", (-8.7, 0.0, 1.5))          # świat dodaje +1,7 m: ciepłe światło z góry na popiersie
for y in (-2.3, 2.3):
    candelabrum(furn, (-9.4, y, 0.02))
for i, x in enumerate((-7.0, -3.0, 1.0, 5.0, 9.0)):
    chandelier(deco, x, 4.8)
    empty("LIGHT_lantern_nave_%d" % i, (x, 0.0, 3.0))   # świat dodaje +1,7 m (klucz "nave")

for i, x in enumerate((-7.5, -1.5, 4.5, 7.5)):
    block(deco, x - 0.14, x + 0.14, CY0 + 0.38, CY0 + 0.66, 2.3, 2.7, "forged_iron")
    block(deco, x - 0.1, x + 0.1, CY0 + 0.42, CY0 + 0.62, 2.35, 2.62, "flame_glow")
    empty("LIGHT_lantern_cloister_%d" % i, (x, CY0 + 0.9, 2.5))
for i, x in enumerate((G0 - 0.7, G1 + 0.7)):
    deco.beam((x, OY, 2.2), (x, OY + 0.3, 2.5), 0.08, 0.08, "forged_iron")
    flame(deco, (x, OY + 0.3, 2.5))
    empty("LIGHT_torch_gate_%d" % i, (x, OY + 0.45, 2.85))

# --- ławy: siedzisko 0,45 m, oparcie 0,95 m, przód ku ołtarzowi (-X) ------------------------------------
# Ławy: model użytkownika (assets/models/user/lawka.glb, kopia ~/lawka.glb; tylko odczyt). Geometria i normalne bez
# zmian, wyłącznie skala jednorodna i przesunięcie. Przód (-X) i długość (Y) zgadzają się z kościołem (ołtarz na -X).
PEW_MODEL = os.path.join(ROOT, "assets/models/user/lawka.glb")
PEW_SEAT_RAW, PEW_SEAT_Z = 2.4, 0.44       # górna płaszczyzna siedziska w modelu i docelowa wysokość [m]
PEW_SCALE = PEW_SEAT_Z / PEW_SEAT_RAW      # długość wychodzi 3,09 m, głębokość 0,73 m
# TODO(blocker: B133): przy tej skali i rozstawie 1,5 m prześwit między ławami to 0,77 m (dawne proste ławy: 0,99 m);
# kolizja jest płytsza (0,61 m, prześwit 0,89 m). Skala niejednorodna zniekształciłaby model użytkownika.


def load_user_pew():
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=PEW_MODEL)
    new = [o for o in bpy.data.objects if o not in before]
    bpy.context.view_layer.update()
    src = next(o for o in new if o.type == "MESH")
    mesh = src.data.copy()
    mesh.transform(Matrix.Scale(PEW_SCALE, 4) @ src.matrix_world)
    for o in new:
        bpy.data.objects.remove(o, do_unlink=True)
    xs, ys = [v.co.x for v in mesh.vertices], [v.co.y for v in mesh.vertices]
    mesh.transform(Matrix.Translation((0.045 - (min(xs) + max(xs)) / 2, -(min(ys) + max(ys)) / 2, 0.0)))
    mesh.materials.clear()
    mesh.materials.append(get_mat("M_Pew_Oak"))
    uv = mesh.uv_layers.active or mesh.uv_layers.new()
    for poly in mesh.polygons:             # słoje wzdłuż ławy; na bokach (czołach) w przekroju
        for i in poly.loop_indices:
            co = mesh.vertices[mesh.loops[i].vertex_index].co
            uv.data[i].uv = (co.x, co.z) if abs(poly.normal.y) > 0.8 else (co.y, co.x + co.z)
    return mesh


pew_mesh = load_user_pew()
pew_objects = []
npews = nrows = nseats = 0
for xr in PEW_ROWS:
    nrows += 1
    for sgn in (-1, 1):
        u0, u1 = sorted((sgn * AISLE_HALF, sgn * (AISLE_HALF + PEW_L)))
        mesh = pew_mesh.copy()
        mesh.transform(Matrix.Translation((xr, (u0 + u1) / 2, 0.0)))
        ob = bpy.data.objects.new("Pews", mesh)
        bpy.context.scene.collection.objects.link(ob)
        pew_objects.append(ob)
        npews += 1
        mid = (u0 + u1) / 2
        block(pew_col, xr - 0.2, xr + 0.30, mid - 1.54, mid + 1.54, 0.0, PEW_SEAT_Z, "wood_oak")
        block(pew_col, xr + 0.24, xr + 0.41, mid - 1.54, mid + 1.54, 0.40, 0.86, "wood_oak")
        for k in range(SEATS_PER_PEW):
            uu = u0 + PEW_L * (k + 0.5) / SEATS_PER_PEW
            empty("SEAT_r%02d_%s_%d" % (nrows, "n" if sgn > 0 else "s", k), (xr - 0.1, uu, PEW_SEAT_Z), yaw=math.pi / 2)
            nseats += 1

# popiersie Ala Solusa na ołtarzu (płyta: z = 1,1), twarzą do nawy (+X; generator buduje przodem do +Y)
BP = Vector((-9.5, 0.0, 1.1))
for o in generate_paladin_bust.build():
    o.location = BP
    o.rotation_euler = (0, 0, -math.pi / 2)
empty("PROP_CYL_paladin_bust", (BP.x, BP.y, BP.z + 0.75), (0.6, 0.6, 0.75), 0, "SPHERE")
empty("MARK_paladin_bust", BP)
empty("MARK_entrance", (GX, 14.3, 0.0))
empty("PROP_OBB_hall", (0, 0, 7.0), (OX + 0.8, OY + 0.8, 7.0), 0, "CUBE")
empty("PROP_OBB_tower", (tc.x, tc.y, 10.0), (2.4, 2.4, 10.0), 0, "CUBE")
empty("PROP_OBB_apron", (GX, 9.0, 1.0), (3.2, 2.7, 1.0), 0, "CUBE")
empty("PROP_OBB_cloister", (0, (CY0 + CY1) / 2, 2.0), (9.6, 2.0, 2.0), 0, "CUBE")
empty("PROP_CYL_well", (WELL.x, WELL.y, 1.0), (1.1, 1.1, 1.0), 0, "SPHERE")

for b_ in (walls, roof, floor, tower, cry, ramp):   # mury i posadzki: ostre tylko kanty ścian
    b_.finish()
bpy.ops.object.select_all(action="DESELECT")   # ławy w jedną siatkę „Pews”
for o in pew_objects:
    o.select_set(True)
bpy.context.view_layer.objects.active = pew_objects[0]
bpy.ops.object.join()
pew_objects[0].name = "Pews"
for b_ in (clo, furn, deco):                  # meble, kolumny, ozdoby: kanty sfazowane, całość gładka
    b_.finish(0.012)
quoins.finish(0.035)
pew_col.finish()

os.makedirs(os.path.dirname(OUT), exist_ok=True)
bpy.ops.export_scene.gltf(filepath=OUT, export_format="GLB", export_apply=True, export_yup=True,
                          export_lights=False, export_cameras=False)
tris = sum(len(o.data.polygons) for o in bpy.context.scene.objects if o.type == "MESH")
print("[monastery-small] pews %d rows %d seats %d tris %d -> %s" % (npews, nrows, nseats, tris, OUT))

if PREVIEW:
    os.makedirs(PREVIEW, exist_ok=True)
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_WORKBENCH"
    sc.display.shading.light = "STUDIO"
    sc.display.shading.color_type = "MATERIAL"
    sc.display.shading.show_cavity = True
    sc.display.shading.show_shadows = False
    sc.display.shading.show_backface_culling = True
    sc.render.resolution_x, sc.render.resolution_y = 1200, 800
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
    sc.collection.objects.link(cam)
    sc.camera = cam
    for name, pos, tgt, lens in (("ext_n", (26, 34, 14), (0, 0, 6), 32), ("ext_s", (-26, -32, 14), (0, 0, 6), 32),
                                 ("int_w", (9.5, 0.3, 1.7), (-8, 0, 3), 16), ("int_e", (-8.0, -0.3, 1.7), (8, 1, 3.5), 16)):
        cam.location = Vector(pos)
        cam.data.lens = lens
        cam.rotation_euler = (Vector(tgt) - Vector(pos)).to_track_quat("-Z", "Y").to_euler()
        sc.render.filepath = os.path.join(PREVIEW, name + ".png")
        bpy.ops.render.render(write_still=True)
