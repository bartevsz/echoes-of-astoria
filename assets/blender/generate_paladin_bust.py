"""Popiersie paladyna Ala Solusa — generator wg konceptu użytkownika assets/concepts/popiersie_lorius.png
(napis na tabliczce: ALA SOLUS, decyzja użytkownika; to popiersie-wskazówka z Z5.3).

Zamknięty hełm garnczkowy (szczeliny, złote okucia, złota głowa lwa na czole, czerwony pióropusz odrzucony w tył),
kolcza kryza, naramienniki z głowami lwów, złote medaliony słońca na ośmiokątnych tarczach, napierśnik ze złotym
krzyżem i wicią, czerwona szarfa, dwustopniowy kamienny cokół z gotyckim maswerkiem i mosiężną tabliczką.

Low poly: fasetowana bryła, cieniowanie gładkie; ostre tylko kanty płyt (kąt > 50 stopni). Zużycie stali i kamienia
siedzi w kolorach wierzchołków.

Układ lokalny: (0,0,0) = spód cokołu (stoi na ołtarzu), przód = +Y (w Godot -Z), prawa ręka postaci = +X.
Z modułu korzystają build_monastery_small.py i refine_monastery.py (build()), więc popiersie w klasztorze i
paladin_bust.glb są zawsze takie same.

Uruchomienie (zapisuje assets/models/structures/paladin_bust.glb: popiersie + słup pod spodem):
  nice -n 15 blender -b --factory-startup -P assets/blender/generate_paladin_bust.py -- [out.glb] [preview_dir]
"""
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector, noise

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, HERE)
from smooth_shading import smooth_object  # noqa: E402

PEDESTAL_H = 0.85          # tylko w samodzielnym glb
TRI_BUDGET = 15000
SHARP = 50.0               # kant płyty; łagodniejsze fasety są wygładzane
TRIM_SHARP = 100.0         # okucia: przekroje 4-boczne zostają gładkie

# nazwa: (sRGB, szorstkość, metaliczność, emisja)
MATS = {
    "bust_steel": ((0.52, 0.525, 0.535), 0.46, 0.55, None),
    "bust_gold": ((0.74, 0.57, 0.29), 0.44, 0.62, None),
    "bust_red": ((0.50, 0.085, 0.075), 0.85, 0.0, None),
    "bust_mail": ((0.36, 0.365, 0.38), 0.55, 0.55, None),
    "bust_dark": ((0.055, 0.05, 0.048), 0.95, 0.0, None),
    "bust_plinth": ((0.50, 0.49, 0.45), 0.92, 0.0, None),       # rodzina M_Foundation z arkusza, zwietrzały
}


def get_mat(name):
    m = bpy.data.materials.get(name)
    if m is not None:
        return m
    col, rough, metal, emit = MATS[name]
    lin = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in col]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    b = nt.nodes.get("Principled BSDF")
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    attr = nt.nodes.new("ShaderNodeVertexColor")
    attr.layer_name = "Col"
    mix = nt.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    mix.blend_type = "MULTIPLY"
    mix.inputs[0].default_value = 1.0
    mix.inputs[7].default_value = (*lin, 1)
    nt.links.new(attr.outputs["Color"], mix.inputs[6])
    nt.links.new(mix.outputs[2], b.inputs["Base Color"])
    if emit:
        b.inputs["Emission Color"].default_value = (*emit, 1)
        b.inputs["Emission Strength"].default_value = 2.5
    m.diffuse_color = (*lin, 1)
    m.use_backface_culling = True
    return m


def apply_mod(ob, mod):
    with bpy.context.temp_override(object=ob, active_object=ob):
        bpy.ops.object.modifier_apply(modifier=mod.name)


def tri_count(ob):
    return sum(len(p.vertices) - 2 for p in ob.data.polygons)


def decimate(ob, target):
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.to_mesh(ob.data)
    bm.free()
    n = len(ob.data.polygons)
    if n > target:
        m = ob.modifiers.new("d", "DECIMATE")
        m.ratio = target / n
        m.use_collapse_triangulate = True
        apply_mod(ob, m)


FACETS = {"bust_steel": 0.22, "bust_plinth": 0.14, "bust_red": 0.20, "bust_gold": 0.12}


def paint_facets(ob, cols, amp):
    """Malarskie fasety jak na koncepcie: każda ścianka ma własny odcień, a cieniowanie zostaje gładkie."""
    me = ob.data
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    att = me.color_attributes.new("Col", "FLOAT_COLOR", "CORNER")
    for p in me.polygons:
        c = p.center
        k = 1.0 + amp * (noise.cell(c * 211.0 + Vector((3.1, 1.7, 9.2))) if hasattr(noise, "cell") else random.Random(int(c.x * 9973) ^ int(c.y * 7919) << 8 ^ int(c.z * 6131) << 16).uniform(-1.0, 1.0))
        for li in p.loop_indices:
            col = cols[me.loops[li].vertex_index]
            att.data[li].color = (col[0] * k, col[1] * k, col[2] * k, 1.0)
    me.color_attributes.active_color = att


def paint(ob, cols):
    me = ob.data
    att = me.color_attributes.get("Col") or me.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
    for i, c in enumerate(cols):
        att.data[i].color = (c[0], c[1], c[2], 1.0)
    me.color_attributes.active_color = att


class B:
    """Prosty budowniczy brył (bmesh), jeden materiał na obiekt."""

    def __init__(self, name, mat, coll):
        self.name, self.mat, self.coll = name, mat, coll
        self.bm = bmesh.new()

    def face(self, vs):
        try:
            return self.bm.faces.new(vs)
        except ValueError:
            return None

    def v(self, p):
        return self.bm.verts.new(Vector(p))

    def loft(self, rings, closed=True, cap0=False, cap1=False):
        vr = [[self.v(p) for p in r] for r in rings]
        n = len(vr[0])
        for a, b in zip(vr, vr[1:]):
            for i in range(n if closed else n - 1):
                j = (i + 1) % n
                self.face([a[i], a[j], b[j], b[i]])
        if cap0:
            self.face(vr[0][::-1])
        if cap1:
            self.face(vr[-1])
        return vr

    def box(self, c, size, rot=None):
        R = rot or Matrix.Identity(3)
        c = Vector(c)
        h = Vector(size) / 2
        k = [self.v(c + R @ Vector((sx * h.x, sy * h.y, sz * h.z))) for sz in (-1, 1) for sy in (-1, 1) for sx in (-1, 1)]
        for q in ((0, 2, 3, 1), (4, 5, 7, 6), (0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5)):
            self.face([k[i] for i in q])

    def revolve(self, c, profile, seg=10, rot=None, a0=0.0, sx=1.0, sy=1.0, cap0=True, cap1=True):
        """profile: (promień, wysokość) wzdłuż lokalnej osi Z."""
        R = rot or Matrix.Identity(3)
        c = Vector(c)
        rings = [[c + R @ Vector((sx * r * math.cos(a0 + 2 * math.pi * i / seg), sy * r * math.sin(a0 + 2 * math.pi * i / seg), z))
                  for i in range(seg)] for r, z in profile]
        self.loft(rings, True, cap0, cap1)

    def tube(self, pts, radii, seg=6):
        pts = [Vector(p) for p in pts]
        if not isinstance(radii, (list, tuple)):
            radii = [radii] * len(pts)
        rings = []
        ref = Vector((0, 1, 0))
        for i, p in enumerate(pts):
            d = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]).normalized()
            a = d.cross(ref)
            if a.length < 1e-4:
                a = d.cross(Vector((1, 0, 0)))
            a.normalize()
            b = d.cross(a)
            rings.append([p + (a * math.cos(2 * math.pi * k / seg) + b * math.sin(2 * math.pi * k / seg)) * radii[i] for k in range(seg)])
        self.loft(rings, True, True, True)

    def ball(self, c, r, seg=6, rings=4):
        prof = [(r * math.sin(math.pi * (i + 0.5) / (rings + 1) * 1.0) if 0 < i < rings else r * 0.55,
                 -r * math.cos(math.pi * i / rings) * 0.92) for i in range(rings + 1)]
        self.revolve(c, prof, seg)

    def facet(self, jitter=0.0022):
        """Podział i lekkie pofałdowanie: łamane fasety jak na koncepcie (kąty poniżej SHARP, więc gładkie)."""
        bm = self.bm
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
        bmesh.ops.triangulate(bm, faces=bm.faces)
        long = [e for e in bm.edges if e.calc_length() > 0.055]
        bmesh.ops.subdivide_edges(bm, edges=long, cuts=1)
        bmesh.ops.triangulate(bm, faces=bm.faces)
        bm.normal_update()
        for v in bm.verts:
            v.co += v.normal * noise.noise(v.co * 31.0) * jitter * 2.0

    def done(self, bevel=0.0, sharp=None, tone=1.0, shade=None, outward=True):
        bm = self.bm
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
        if outward:
            bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        me = bpy.data.meshes.new(self.name)
        bm.to_mesh(me)
        bm.free()
        me.materials.append(get_mat(self.mat))
        ob = bpy.data.objects.new(self.name, me)
        self.coll.objects.link(ob)
        if sharp == SHARP and self.mat == "bust_gold":
            sharp = TRIM_SHARP          # cienkie listwy i nity: miękkie, bez twardych kantów
        smooth_object(ob, bevel=bevel, bevel_angle=50.0, sharp_angle=sharp)
        cols = []
        for v in ob.data.vertices:
            s = tone * (shade(v.co) if shade else 1.0)
            cols.append((s, s * 0.985, s * 0.96))
        if self.mat in FACETS:
            paint_facets(ob, cols, FACETS[self.mat])
        else:
            paint(ob, cols)
        return ob


def wear(seed=0.0, amp=0.16, base=1.0):
    """Zużycie malowane: łagodne plamy + drobne przebarwienia."""
    def f(co):
        p = co + Vector((seed, seed * 1.7, seed * 0.3))
        return base * (1.0 + amp * 1.5 * (noise.noise(p * 14.0) * 0.8 + noise.noise(p * 47.0) * 0.6))
    return f


def interp(table, z):
    """table: [(z, a, b, ...)] rosnąco po z; liniowa interpolacja wiersza."""
    if z <= table[0][0]:
        return table[0][1:]
    for r0, r1 in zip(table, table[1:]):
        if z <= r1[0]:
            t = (z - r0[0]) / (r1[0] - r0[0])
            return tuple(a + (b - a) * t for a, b in zip(r0[1:], r1[1:]))
    return table[-1][1:]


class Shell:
    """Fasetowany pancerz z przekrojów: (z, pół szerokości, y przodu, y tyłu). Znana jest powierzchnia przodu,
    więc okucia i szczeliny leżą dokładnie na blasze."""
    FRONT = ((0.0, 1.0), (0.50, 0.90), (0.84, 0.60), (1.0, 0.18))   # (x / hw, ułamek drogi od y=0 do przodu)

    def __init__(self, table):
        self.t = table

    def ring(self, z):
        hw, yf, yb = interp(self.t, z)
        right = [(hw * fx, yf * fy) for fx, fy in self.FRONT] + [(hw * 0.95, yb * 0.45), (hw * 0.62, yb * 0.88)]
        pts = right + [(0.0, yb)] + [(-x, y) for x, y in right[:0:-1]]
        return [Vector((x, y, z)) for x, y in pts]

    def y(self, x, z, off=0.0):
        hw, yf, _ = interp(self.t, z)
        u = min(1.0, abs(x) / hw)
        for (x0, y0), (x1, y1) in zip(self.FRONT, self.FRONT[1:]):
            if u <= x1:
                return yf * (y0 + (y1 - y0) * (u - x0) / (x1 - x0)) + off
        return yf * self.FRONT[-1][1] + off

    def p(self, x, z, off=0.0):
        return Vector((x, self.y(x, z, off), z))


HELM = Shell([(0.812, 0.070, 0.135, -0.075), (0.855, 0.112, 0.175, -0.110), (0.95, 0.134, 0.182, -0.135),
              (1.04, 0.140, 0.180, -0.145), (1.11, 0.140, 0.172, -0.146), (1.165, 0.132, 0.154, -0.138),
              (1.208, 0.106, 0.118, -0.114), (1.234, 0.052, 0.058, -0.062)])
CHEST = Shell([(0.355, 0.070, 0.085, -0.075), (0.43, 0.150, 0.145, -0.110), (0.52, 0.185, 0.180, -0.130),
               (0.61, 0.220, 0.190, -0.140), (0.69, 0.235, 0.168, -0.140), (0.755, 0.205, 0.125, -0.125),
               (0.80, 0.120, 0.070, -0.095)])


def strip(b, shell, pts, width, off=0.004, depth=0.009, sub=3, taper=None):
    """Listwa na powierzchni pancerza wzdłuż łamanej (x, z)."""
    P = []
    for i in range(len(pts) - 1):
        a, c = Vector(pts[i]), Vector(pts[i + 1])
        n = max(1, min(sub, int((c - a).length / 0.022) + 1))
        P += [a.lerp(c, k / n) for k in range(n)]
    P.append(Vector(pts[-1]))
    rings = []
    for i, p in enumerate(P):
        d = (P[min(i + 1, len(P) - 1)] - P[max(i - 1, 0)]).normalized()
        nr = Vector((-d.y, d.x))
        w = width * (taper(i / (len(P) - 1)) if taper else 1.0) / 2
        l, r = p + nr * w, p - nr * w
        rings.append([shell.p(l.x, l.y, off - depth), shell.p(l.x, l.y, off), shell.p(r.x, r.y, off), shell.p(r.x, r.y, off - depth)])
    b.loft(rings, True, True, True)


def mirror(pts):
    return [(-x, z) for x, z in pts]


def rivet(b, c, n, r=0.007):
    """Nit: niski ostrosłup o 5 bokach."""
    c, n = Vector(c), Vector(n).normalized()
    u = n.orthogonal().normalized()
    v = n.cross(u)
    base = [b.v(c + (u * math.cos(i * 1.2566) + v * math.sin(i * 1.2566)) * r) for i in range(5)]
    tip = b.v(c + n * r * 0.75)
    for i in range(5):
        b.face([base[i], base[(i + 1) % 5], tip])


class Frame:
    def __init__(self, c, forward, up=(0, 0, 1), size=1.0):
        self.c = Vector(c)
        self.f = Vector(forward).normalized()
        self.r = self.f.cross(Vector(up)).normalized()
        self.u = self.r.cross(self.f)
        self.s = size

    def __call__(self, x, y, z):
        return self.c + (self.r * x + self.f * y + self.u * z) * self.s


# =================================================================================================
# hełm
# =================================================================================================
HELM_WIDEN = 1.08


def widen(obs):
    for o in obs:
        for v in o.data.vertices:
            v.co.x *= HELM_WIDEN


def helm(coll):
    steel = B("helm", "bust_steel", coll)
    gold = B("helm_gold", "bust_gold", coll)
    dark = B("helm_slits", "bust_dark", coll)
    zs = (0.812, 0.855, 0.95, 1.04, 1.11, 1.165, 1.210, 1.238)
    steel.loft([HELM.ring(z) for z in zs], True, True, True)
    steel.facet(0.0016)

    # szczelina oczna: kanciasta, z uniesionymi końcami; nad nią okap, pod nią złota listwa
    eye_top = [(-0.112, 1.075), (-0.058, 1.063), (0.0, 1.052), (0.058, 1.063), (0.112, 1.075)]
    strip(dark, HELM, [(x, z - 0.012) for x, z in eye_top], 0.030, 0.0035, 0.006)
    strip(gold, HELM, [(x * 1.06, z + 0.010) for x, z in eye_top], 0.017, 0.012, 0.016)
    strip(gold, HELM, [(x, z - 0.033) for x, z in eye_top], 0.013, 0.007, 0.010)
    # środkowa złota listwa i rama zasłony
    strip(gold, HELM, [(0.0, 1.022), (0.0, 0.822)], 0.026, 0.010, 0.014, 4)
    frame = [(0.112, 1.030), (0.098, 0.905), (0.066, 0.835), (0.0, 0.820)]
    for pts in (frame, mirror(frame)):
        strip(gold, HELM, pts, 0.019, 0.007, 0.011)
    # otwory oddechowe: dwie kanciaste szczeliny i mały romb po każdej stronie
    for s in (-1, 1):
        strip(dark, HELM, [(s * 0.030, 0.995), (s * 0.058, 0.962), (s * 0.052, 0.880)], 0.017, 0.0035, 0.006,
              taper=lambda t: 0.45 + 0.75 * math.sin(math.pi * min(0.9, max(0.1, t))))
        strip(dark, HELM, [(s * 0.072, 0.948), (s * 0.078, 0.928), (s * 0.072, 0.908)], 0.016, 0.0035, 0.006,
              taper=lambda t: 1.0 - abs(2 * t - 1) * 0.95)
        for x, z in ((0.090, 0.895), (0.083, 0.990), (0.040, 0.845)):
            rivet(gold, HELM.p(s * x, z, 0.001), (s * 0.4, 1, 0), 0.0065)

    # obręcz wokół hełmu i szpiczasty diadem z lwem
    rings = []
    for zz, o in ((1.0855, 0.0), (1.0855, 0.007), (1.1045, 0.007), (1.1045, 0.0)):
        rings.append([p + Vector((p.x, p.y, 0)).normalized() * o for p in HELM.ring(zz)])
    gold.loft(rings, True, False, False)
    crown = [(0.136, 1.108), (0.100, 1.152), (0.052, 1.166), (0.0, 1.197)]
    for pts in (crown, mirror(crown)):
        strip(gold, HELM, pts, 0.015, 0.008, 0.012)
    for s in (-1, 1):                                            # woluty po bokach lwa
        curl = [(0.050, 1.122), (0.074, 1.117), (0.096, 1.124), (0.104, 1.139), (0.092, 1.148), (0.082, 1.140), (0.086, 1.132)]
        strip(gold, HELM, [(s * x, z) for x, z in curl], 0.0085, 0.008, 0.010, 1, lambda t: 1.15 - 0.65 * t)
        # boczne zawiasy: ośmiokątne śruby
        gold.revolve(Vector((s * 0.141, 0.030, 1.085)), [(0.027, 0.0), (0.027, 0.010), (0.017, 0.016), (0.007, 0.024)], 8,
                     rot=Matrix.Rotation(s * math.pi / 2, 3, "Y"), a0=math.pi / 8)
    # grzbiet kopuły
    ridge = [Vector((0, 0.160, 1.155)), Vector((0, 0.116, 1.214)), Vector((0, 0.045, 1.244)), Vector((0, -0.055, 1.243)),
             Vector((0, -0.114, 1.213)), Vector((0, -0.142, 1.160))]
    steel.tube(ridge, [0.011, 0.015, 0.017, 0.017, 0.014, 0.010], 4)
    # tuleja pióropusza ze złotymi pierścieniami
    steel.revolve((0, -0.004, 1.228), [(0.042, 0.0), (0.034, 0.030), (0.040, 0.068)], 8, a0=math.pi / 8)
    gold.revolve((0, -0.004, 1.246), [(0.040, 0.0), (0.044, 0.008), (0.037, 0.016)], 8, a0=math.pi / 8)
    gold.revolve((0, -0.004, 1.290), [(0.042, 0.0), (0.047, 0.008), (0.040, 0.018)], 8, a0=math.pi / 8)
    parts = [steel.done(sharp=SHARP, shade=wear(1.0)), gold.done(sharp=SHARP, shade=wear(2.0, 0.10)), dark.done(sharp=SHARP)]
    lion(parts, coll, (0, HELM.y(0, 1.133, 0.014), 1.138), (0, 1, 0.12), 0.096, "bust_gold", "bust_gold", 0.92)
    widen(parts)
    return parts


def lion(out, coll, c, forward, size, face_mat, mane_mat, mane=1.0):
    """Fasetowana głowa lwa; `size` = szerokość pyska [m]."""
    F = Frame(c, forward, size=size)
    face = B("lion_face", face_mat, coll)
    hair = B("lion_mane", mane_mat, coll)
    dark = B("lion_dark", "bust_dark", coll)

    def ring(y, rx, rz, zc, n=8):
        return [F(math.cos(2 * math.pi * i / n + math.pi / n) * rx, y, zc + math.sin(2 * math.pi * i / n + math.pi / n) * rz) for i in range(n)]

    face.loft([ring(-0.30, 0.34, 0.36, 0.02), ring(0.00, 0.43, 0.44, 0.02), ring(0.17, 0.37, 0.33, 0.04), ring(0.24, 0.20, 0.16, 0.0)], True, True, True)
    face.loft([ring(0.14, 0.24, 0.19, -0.13), ring(0.38, 0.20, 0.14, -0.13), ring(0.47, 0.11, 0.08, -0.12)], True, True, True)   # pysk
    face.loft([ring(0.08, 0.20, 0.09, -0.37, 6), ring(0.30, 0.15, 0.06, -0.37, 6), ring(0.37, 0.08, 0.04, -0.36, 6)], True, True, True)  # żuchwa
    face.loft([[F(-0.075, 0.20, 0.10), F(0, 0.22, 0.20), F(0.075, 0.20, 0.10)], [F(-0.095, 0.47, -0.09), F(0, 0.52, -0.03), F(0.095, 0.47, -0.09)]], True, True, True)
    for s in (-1, 1):
        face.tube([F(s * 0.04, 0.26, 0.11), F(s * 0.17, 0.29, 0.18), F(s * 0.33, 0.16, 0.14)], [0.055 * size, 0.075 * size, 0.035 * size], 4)
        face.tube([F(s * 0.10, 0.30, -0.19), F(s * 0.10, 0.48, -0.19)], [0.085 * size, 0.055 * size], 5)     # poduszki wąsów
        face.tube([F(s * 0.27, -0.02, 0.30), F(s * 0.37, -0.02, 0.50)], [0.13 * size, 0.012 * size], 4)      # uszy
        e = [dark.v(F(s * 0.08, 0.262, 0.045)), dark.v(F(s * 0.17, 0.272, 0.095)), dark.v(F(s * 0.27, 0.215, 0.075)), dark.v(F(s * 0.17, 0.268, 0.020))]
        dark.face(e if s > 0 else e[::-1])
    dark.face([dark.v(F(-0.09, 0.515, -0.075)), dark.v(F(0.09, 0.515, -0.075)), dark.v(F(0, 0.525, -0.16))])
    dark.tube([F(-0.17, 0.33, -0.28), F(0, 0.43, -0.265), F(0.17, 0.33, -0.28)], [0.014 * size, 0.026 * size, 0.014 * size], 4)

    def lock(a, r0, r1, y0, y1, w, twist=0.22):
        P = lambda ang, r, y: F(math.cos(ang) * r, y, math.sin(ang) * r)
        down = -twist * math.cos(a)                              # końce opadają jak włosy
        q = [hair.v(P(a - w, r0, y0)), hair.v(P(a, r0 + 0.02, y0 + 0.17)), hair.v(P(a + w, r0, y0)), hair.v(P(a, r0 * 0.8, y0 - 0.14))]
        m = [hair.v(P(a - w * 0.62 + down * 0.5, (r0 + r1) / 2, (y0 + y1) / 2)), hair.v(P(a + down * 0.5, (r0 + r1) / 2 + 0.02, (y0 + y1) / 2 + 0.13)),
             hair.v(P(a + w * 0.62 + down * 0.5, (r0 + r1) / 2, (y0 + y1) / 2)), hair.v(P(a + down * 0.5, (r0 + r1) / 2 - 0.04, (y0 + y1) / 2 - 0.08))]
        tip = hair.v(P(a + down, r1, y1))
        for k in range(4):
            hair.face([q[k], q[(k + 1) % 4], m[(k + 1) % 4], m[k]])
            hair.face([m[k], m[(k + 1) % 4], tip])
        hair.face(q[::-1])

    for i in range(11):                       # grzywa: dwa rzędy kosmyków
        a = math.radians(-60 + i * 30)
        lock(a, 0.38, (0.66 + 0.07 * (i % 2)) * mane, 0.02, -0.14, 0.34)
    for i in range(10):
        a = math.radians(-75 + i * 36)
        lock(a, 0.38, (0.80 + 0.10 * (i % 2)) * mane, -0.22, -0.52, 0.40)
    out += [face.done(sharp=SHARP, shade=wear(3.0, 0.10, 1.06)), hair.done(sharp=SHARP, shade=wear(4.0, 0.12)), dark.done(sharp=SHARP, outward=False)]


def plume(coll):
    b = B("plume", "bust_red", coll)

    def lock(pts, radii, sx, seg=5):
        P = [Vector(p) for p in pts]
        rings = []
        for i, p in enumerate(P):
            d = (P[min(i + 1, len(P) - 1)] - P[max(i - 1, 0)]).normalized()
            a = Vector((1, 0, 0))
            u = d.cross(a).normalized()
            rings.append([p + a * math.cos(6.2832 * k / seg) * radii[i] * sx + u * math.sin(6.2832 * k / seg) * radii[i] for k in range(seg)])
        b.loft(rings, True, True, True)

    root = (0, -0.004, 1.296)

    def lift(pts):
        return [(x * 1.25 + max(0.0, -y) * 0.34, y * 1.05, z + max(0.0, z - 1.30) * 0.25 if y > -0.22 else z) for x, y, z in pts]
    base_lock = lock
    lock = lambda pts, radii, sx, seg=5: base_lock(lift(pts), [r * 1.12 for r in radii], sx, seg)
    lock([root, (0, 0.006, 1.360), (0, -0.045, 1.410), (0, -0.125, 1.405), (0, -0.200, 1.345), (0, -0.248, 1.245), (0, -0.262, 1.120), (0, -0.248, 1.030)],
         [0.032, 0.062, 0.074, 0.070, 0.062, 0.050, 0.028, 0.002], 0.80, 6)
    for s in (-1, 1):
        lock([root, (s * 0.030, -0.035, 1.368), (s * 0.050, -0.110, 1.358), (s * 0.058, -0.180, 1.285), (s * 0.058, -0.205, 1.180), (s * 0.048, -0.190, 1.085)],
             [0.026, 0.044, 0.046, 0.040, 0.026, 0.002], 0.75)
        lock([(s * 0.015, -0.07, 1.375), (s * 0.052, -0.170, 1.352), (s * 0.072, -0.245, 1.260), (s * 0.070, -0.270, 1.185)],
             [0.030, 0.036, 0.024, 0.002], 0.70)
    lock([(0, -0.10, 1.40), (0, -0.215, 1.375), (0, -0.295, 1.280), (0, -0.315, 1.170)], [0.038, 0.040, 0.026, 0.002], 0.75)
    return b.done(sharp=62.0, shade=wear(5.0, 0.16))


# =================================================================================================
# korpus
# =================================================================================================
def chainmail(coll, name, rings, cols, rows):
    """Kolczuga: gęsta siatka z naprzemiennie wypchniętymi i przyciemnionymi oczkami. `rings(t, a)` -> (punkt, normalna)."""
    b = B(name, "bust_mail", coll)
    grid = []
    for j in range(rows + 1):
        row = []
        for i in range(cols):
            a = 2 * math.pi * (i + 0.5 * (j % 2)) / cols
            p, n = rings(j / rows, a)
            row.append(b.v(p + n * (0.0055 if (i + j) % 2 == 0 else -0.0015)))
        grid.append(row)
    for j in range(rows):
        for i in range(cols):
            k = (i + 1) % cols
            a0, a1, c0, c1 = grid[j][i], grid[j][k], grid[j + 1][i], grid[j + 1][k]
            if j % 2 == 0:
                b.face([a0, a1, c0])
                b.face([a1, c1, c0])
            else:
                b.face([a0, c1, c0])
                b.face([a0, a1, c1])
    ob = b.done(outward=False)
    paint(ob, [(((1.75, 0.30), (0.75, 1.20))[(v.index // cols) % 2][(v.index % cols) % 2],) * 3 for v in ob.data.vertices])
    return ob


def mail(coll):
    def collar(t, a):
        rx = 0.175 - 0.075 * t ** 1.4
        n = Vector((math.cos(a), math.sin(a), 0.35)).normalized()
        return Vector((math.cos(a) * rx, math.sin(a) * rx * 0.92 - 0.005, 0.735 + 0.140 * t)), n

    out = [chainmail(coll, "mail_collar", collar, 52, 11)]
    for s in (-1, 1):
        def arm(t, a, s=s):
            c = Vector((s * (0.262 + 0.030 * t), -0.010, 0.615 - 0.150 * t))
            r = 0.092 - 0.016 * t
            d = Vector((math.cos(a) * s, math.sin(a), math.cos(a) * 0.2))
            return c + d * r, d.normalized()
        out.append(chainmail(coll, "mail_arm", arm, 30, 11))
        cuff = B("cuff", "bust_dark", coll)
        cuff.revolve((s * 0.296, -0.010, 0.428), [(0.062, 0.0), (0.084, 0.012), (0.082, 0.040)], 10, rot=Matrix.Rotation(-s * 0.2, 3, "Y"))
        ob = cuff.done(sharp=SHARP)
        paint(ob, [(2.8, 1.7, 1.1)] * len(ob.data.vertices))    # brązowa skóra obszycia
        out.append(ob)
    return out


def chest(coll):
    steel = B("chest", "bust_steel", coll)
    gold = B("chest_gold", "bust_gold", coll)
    zs = (0.355, 0.43, 0.52, 0.61, 0.69, 0.755, 0.80)
    rings = []
    for k, z in enumerate(zs):
        ring = CHEST.ring(z)
        if k < 2:                                    # dolna krawędź w szpic
            hw = interp(CHEST.t, z)[0]
            for p in ring:
                p.z += (0.060 if k == 0 else 0.020) * (abs(p.x) / hw) - (0.012 if k == 0 else 0.0)
        rings.append(ring)
    steel.loft(rings, True, True, True)
    steel.facet(0.0018)
    # dolny szpic ze złotą lamówką, pas-szewron
    low = [(0.150, 0.442), (0.070, 0.385), (0.0, 0.352)]
    belt = [(0.182, 0.535), (0.090, 0.500), (0.0, 0.470)]
    for base, w in ((low, 0.020), (belt, 0.022), ([(x, z + 0.036) for x, z in belt], 0.009)):
        strip(gold, CHEST, base[:-1] + [base[-1]] + mirror(base[:-1])[::-1], w, 0.007, 0.016)
    # krzyż ze szpiczastymi ramionami
    strip(gold, CHEST, [(0, 0.636), (0, 0.400)], 0.024, 0.014, 0.018, 4, lambda t: 1.0 - 0.55 * max(0.0, t - 0.75) * 4)
    strip(gold, CHEST, [(-0.052, 0.588), (0.0, 0.588), (0.052, 0.588)], 0.022, 0.016, 0.018)
    for c, d in (((0, 0.641), (0, 1)), ((-0.062, 0.588), (-1, 0)), ((0.062, 0.588), (1, 0))):
        strip(gold, CHEST, [(c[0] - d[0] * 0.020, c[1] - d[1] * 0.020), c, (c[0] + d[0] * 0.012, c[1] + d[1] * 0.012)], 0.036, 0.016, 0.016, 1,
              lambda t: 1.0 - abs(t - 0.6) * 1.55)
    # wić po obu stronach krzyża
    vine = [(0.014, 0.548), (0.040, 0.560), (0.062, 0.588), (0.082, 0.622), (0.108, 0.636), (0.132, 0.628), (0.140, 0.606),
            (0.126, 0.592), (0.110, 0.598), (0.112, 0.612)]
    twig = [(0.064, 0.590), (0.092, 0.572), (0.112, 0.552), (0.106, 0.536), (0.092, 0.542)]
    spur = [(0.074, 0.612), (0.062, 0.636), (0.070, 0.660), (0.090, 0.664)]
    for s in (-1, 1):
        for pts, w in ((vine, 0.012), (twig, 0.010), (spur, 0.009)):
            strip(gold, CHEST, [(s * x, z) for x, z in pts], w, 0.008, 0.010, 1, lambda t: 1.2 - 0.6 * t)
        rivet(gold, CHEST.p(s * 0.150, 0.470, 0.002), (s * 0.5, 1, 0), 0.008)
    out = [steel.done(sharp=SHARP, shade=wear(6.0, 0.20)), gold.done(sharp=SHARP, shade=wear(7.0, 0.12))]
    # rysy na blasze
    sc = B("scratches", "bust_steel", coll)
    for a, c in (((-0.135, 0.585), (-0.095, 0.535)), ((-0.125, 0.555), (-0.108, 0.536)), ((0.085, 0.700), (0.135, 0.668)), ((0.100, 0.455), (0.128, 0.488))):
        strip(sc, CHEST, [a, c], 0.004, 0.0016, 0.004, 4, lambda t: max(0.15, math.sin(math.pi * t)))
    out.append(sc.done(sharp=SHARP, tone=1.55))
    # słup pod napierśnikiem
    st = B("stem", "bust_dark", coll)
    st.revolve((0, -0.010, 0.345), [(0.085, 0.0), (0.075, 0.075)], 8, a0=math.pi / 8)
    out.append(st.done(sharp=SHARP, tone=2.2))
    return out


def gorget(coll):
    """Płyta kołnierza w kształcie U z nitami, przed kolczugą."""
    steel = B("gorget", "bust_steel", coll)
    xs = (-0.142, -0.105, -0.055, 0.0, 0.055, 0.105, 0.142)
    top = (0.832, 0.812, 0.803, 0.800, 0.803, 0.812, 0.832)
    bot = (0.792, 0.738, 0.714, 0.700, 0.714, 0.738, 0.792)
    yy = (0.070, 0.150, 0.195, 0.212, 0.195, 0.150, 0.070)
    rings = [[Vector((x, y - 0.035, zt - 0.010)), Vector((x, y - 0.012, zt)), Vector((x, y + 0.010, (zt + zb) / 2)),
              Vector((x, y - 0.004, zb)), Vector((x, y - 0.045, zb + 0.012))] for x, zt, zb, y in zip(xs, top, bot, yy)]
    steel.loft(rings, True, True, True)
    rim = B("gorget_rim", "bust_steel", coll)
    rim.tube([Vector((x, y - 0.002, zb - 0.002)) for x, zb, y in zip(xs, bot, yy)], 0.0085, 4)
    for i in (1, 2, 4, 5):
        rivet(rim, (xs[i], yy[i] + 0.004, bot[i] + 0.024), (xs[i] * 3, 1, 0), 0.0085)
    return [steel.done(sharp=SHARP, shade=wear(8.0, 0.16, 0.68)), rim.done(sharp=SHARP, tone=0.72)]


def sash(coll):
    """Czerwona szarfa: z barków pod kołnierzem łukiem przez pierś, z dwoma postrzępionymi końcami."""
    red = B("sash", "bust_red", coll)
    gold = B("sash_gold", "bust_gold", coll)

    def band(path, out=Vector((0, 1, 0))):
        """path: (punkt, wektor szerokości)."""
        rings = []
        for p, w in path:
            p, w = Vector(p), Vector(w)
            rings.append([p - w - out * 0.016, p - w, p - w * 0.45 + out * 0.016, p + w * 0.05 + out * 0.004, p + w * 0.50 + out * 0.020,
                          p + w, p + w - out * 0.016])
        red.loft(rings, True, True, True)

    half = [((0.120, -0.010, 0.868), (0.038, 0, 0.012)), ((0.160, 0.070, 0.815), (0.030, 0, 0.030)),
            ((0.150, 0.150, 0.745), (0.016, 0, 0.040)), ((0.085, 0.196, 0.696), (0.008, 0, 0.034)), ((0.0, 0.212, 0.680), (0, 0, 0.031))]
    path = half + [((-p[0], p[1], p[2]), (-w[0], w[1], w[2])) for p, w in half[-2::-1]]
    band(path)
    gold.tube([Vector(p) - Vector(w) * 0.98 + Vector((0, 0.003, 0)) for p, w in path], 0.0045, 4)
    for s in (-1, 1):
        tail = [((s * 0.178, 0.135, 0.735), (0.040, -0.012 * s, 0)), ((s * 0.196, 0.168, 0.650), (0.042, -0.012 * s, 0)),
                ((s * 0.198, 0.176, 0.555), (0.044, -0.010 * s, 0)), ((s * 0.206, 0.160, 0.470), (0.046, -0.008 * s, 0))]
        band(tail)
        # postrzępiony dół: trzy zęby
        x0, y0, z0 = tail[-1][0]
        for dx, ln, hw in ((-0.031, 0.040, 0.016), (0.0, 0.075, 0.018), (0.031, 0.028, 0.015)):
            a = [red.v((x0 + dx - hw, y0 + 0.008, z0 + 0.004)), red.v((x0 + dx + hw, y0 + 0.008, z0 + 0.004)),
                 red.v((x0 + dx, y0 - 0.006, z0 + 0.004))]
            tip = red.v((x0 + dx + s * 0.006, y0 - 0.002, z0 - ln))
            for i in range(3):
                red.face([a[i], a[(i + 1) % 3], tip])
            red.face(a[::-1])
        for edge in (-1, 1):
            gold.tube([Vector(p) + Vector((edge * w[0] * 0.97, 0.004 + edge * w[1], 0)) for p, w in tail], 0.0045, 4)
    for s in (-1, 1):
        F = Frame((s * 0.150, 0.158, 0.752), (s * 0.45, 1, 0.1))
        gold.loft([[F(math.cos(i * math.pi / 3) * r, y, math.sin(i * math.pi / 3) * r) for i in range(6)]
                   for r, y in ((0.028, -0.014), (0.028, 0.008), (0.016, 0.018))], True, True, True)
    return [red.done(sharp=55.0, shade=wear(9.0, 0.18)), gold.done(sharp=SHARP, shade=wear(10.0, 0.10))]


def medallion(coll, s):
    """Słońce zakonu: ośmiokątna tarcza, złoty rant i pierścień, ośmioramienna gwiazda z guzem."""
    steel = B("medal", "bust_steel", coll)
    gold = B("medal_gold", "bust_gold", coll)
    F = Frame((s * 0.205, 0.198, 0.668), (s * 0.22, 1, 0.06))

    def octo(r, y, n=8, ph=math.pi / 8):
        return [F(math.cos(2 * math.pi * i / n + ph) * r, y, math.sin(2 * math.pi * i / n + ph) * r) for i in range(n)]

    steel.loft([octo(0.072, -0.030), octo(0.072, 0.002), octo(0.060, 0.006)], True, True, True)
    gold.loft([octo(0.076, -0.006), octo(0.076, 0.013), octo(0.061, 0.013), octo(0.061, 0.002)], True, False, False)
    for i in range(8):
        a = math.pi / 4 * i
        L = 0.056 if i % 2 == 0 else 0.044
        q = [gold.v(F(math.cos(a - 0.34) * 0.017, 0.004, math.sin(a - 0.34) * 0.017)), gold.v(F(math.cos(a) * 0.016, 0.017, math.sin(a) * 0.016)),
             gold.v(F(math.cos(a + 0.34) * 0.017, 0.004, math.sin(a + 0.34) * 0.017))]
        tip = gold.v(F(math.cos(a) * L, 0.008, math.sin(a) * L))
        for k in range(3):
            gold.face([q[k], q[(k + 1) % 3], tip])
    gold.loft([octo(0.021, 0.004), octo(0.017, 0.022), octo(0.006, 0.030)], True, True, True)
    return [steel.done(sharp=SHARP, shade=wear(11.0)), gold.done(sharp=SHARP, shade=wear(12.0, 0.10))]


def plate(b, grid, thick, inward):
    """Gruba blacha z siatki punktów [rząd][kolumna]."""
    front = [[b.v(p) for p in row] for row in grid]
    back = [[b.v(p + inward(p) * thick) for p in row] for row in grid]
    R, C = len(grid), len(grid[0])
    for j in range(R - 1):
        for i in range(C - 1):
            b.face([front[j][i], front[j][i + 1], front[j + 1][i + 1], front[j + 1][i]])
            b.face([back[j][i], back[j + 1][i], back[j + 1][i + 1], back[j][i + 1]])
    for i in range(C - 1):
        for j in (0, R - 1):
            b.face([front[j][i], back[j][i], back[j][i + 1], front[j][i + 1]])
    for j in range(R - 1):
        for i in (0, C - 1):
            b.face([front[j][i], front[j + 1][i], back[j + 1][i], back[j][i]])


def pauldron(coll, s):
    steel = B("pauldron", "bust_steel", coll)
    gold = B("pauldron_gold", "bust_gold", coll)

    def arch(x, z_top, rz, ry, drop, a, y=-0.01):
        """Łuk naramiennika w płaszczyźnie (y, z): a = -1 tył, 0 wierzch, 1 przód."""
        ang = a * math.radians(drop)
        return Vector((s * x, y + math.sin(ang) * ry, z_top - rz * (1 - math.cos(ang))))

    def lame(x0, z0, x1, z1, ry, rz, drop, edge=True, n=8):
        angs = [-1 + 2 * i / n for i in range(n + 1)]
        grid = [[arch(x0, z0, rz, ry, drop, a) for a in angs], [arch((x0 + x1) / 2, (z0 + z1) / 2 + 0.012, rz, ry * 1.03, drop, a) for a in angs],
                [arch(x1, z1, rz, ry, drop, a) for a in angs]]
        plate(steel, grid, 0.018, lambda p: Vector((0, -(p.y + 0.01), -0.10)).normalized())
        if edge:
            line = [p + Vector((s * 0.004, (p.y + 0.01) * 0.03, 0.002)) for p in grid[2]]
            gold.tube(line, 0.0078, 4)
            for i in (1, n - 1):
                rivet(gold, grid[1][i] + Vector((0, 0, 0.004)), (s * 0.3, (grid[1][i].y + 0.01) * 3, 1), 0.0085)

    # czasza i trzy folgi
    lame(0.215, 0.822, 0.405, 0.758, 0.172, 0.150, 82, True, 10)
    lame(0.335, 0.748, 0.432, 0.668, 0.166, 0.135, 80)
    lame(0.350, 0.680, 0.440, 0.605, 0.158, 0.120, 76)
    lame(0.352, 0.622, 0.430, 0.548, 0.148, 0.110, 72)
    steel.facet(0.0020)
    # stojący kołnierz przy hełmie
    grid = []
    for x, lift in ((0.212, 0.0), (0.232, 0.5), (0.268, 1.0)):
        row = []
        for i in range(9):
            a = -1 + i / 4
            p = arch(x, 0.805, 0.140, 0.165, 70, a)
            p.z += lift * (0.050 + 0.055 * max(0.0, 1 - abs(a + 0.1)))
            row.append(p)
        grid.append(row)
    plate(steel, grid, 0.014, lambda p: Vector((s, 0, -0.2)).normalized())
    gold.tube([p + Vector((0, 0, 0.003)) for p in grid[2]], 0.011, 4)
    gold.tube(grid[0], 0.008, 4)
    out = [steel.done(sharp=SHARP, shade=wear(13.0 + s, 0.20)), gold.done(sharp=SHARP, shade=wear(14.0, 0.12))]
    lion(out, coll, (s * 0.388, 0.070, 0.794), (s * 0.86, 0.52, -0.04), 0.160, "bust_steel", "bust_gold", 0.98)
    return out


# =================================================================================================
# cokół i napis
# =================================================================================================
def chamfer_box(b, z0, z1, hw, hd, ch=0.018):
    def ring(w, d, z):
        return [Vector((x, y, z)) for x, y in ((w - ch, d), (-w + ch, d), (-w, d - ch), (-w, -d + ch), (-w + ch, -d), (w - ch, -d), (w, -d + ch), (w, d - ch))]
    b.loft([ring(hw, hd, z0), ring(hw, hd, z1 - ch), ring(hw - ch, hd - ch, z1)], True, True, True)


def plinth(coll):
    stone = B("plinth", "bust_plinth", coll)
    trace = B("tracery", "bust_plinth", coll)
    core = B("plinth_core", "bust_plinth", coll)
    gold = B("plinth_gold", "bust_gold", coll)
    chamfer_box(stone, 0.000, 0.130, 0.295, 0.225, 0.022)            # stopień dolny
    chamfer_box(stone, 0.130, 0.168, 0.255, 0.195, 0.016)
    chamfer_box(core, 0.165, 0.305, 0.205, 0.150, 0.010)            # trzon z maswerkiem
    chamfer_box(stone, 0.305, 0.352, 0.250, 0.190, 0.018)            # gzyms
    for z, hw, hd in ((0.168, 0.228, 0.170), (0.300, 0.222, 0.166)):
        chamfer_box(gold, z, z + 0.014, hw, hd, 0.006)

    # maswerk: po dwa przenikające się ostrołuki na każdej ścianie, narożne pilastry
    def face(n, half, dist, pairs):
        n = Vector(n)
        t = Vector((-n.y, n.x, 0))
        P = lambda u, z: n * dist + t * u + Vector((0, 0, z))
        for u in (-half + 0.012, half - 0.012):
            trace.box(P(u, 0.236) + n * 0.004, (0.024 if n.y else 0.016, 0.016 if n.y else 0.024, 0.132))
        span = (2 * half - 0.048) / pairs
        for k in range(pairs):
            c = -half + 0.024 + span * (k + 0.5)
            w = span * 0.5
            for off in (-w * 0.32, w * 0.32):
                hw = w * 0.66
                pts = [(-hw, 0.180), (-hw, 0.225), (-hw * 0.72, 0.258), (-hw * 0.36, 0.280), (0, 0.293),
                       (hw * 0.36, 0.280), (hw * 0.72, 0.258), (hw, 0.225), (hw, 0.180)]
                trace.tube([P(c + off + u, z) + n * 0.004 for u, z in pts], 0.0085, 4)
            trace.tube([P(c, 0.180) + n * 0.004, P(c, 0.226) + n * 0.004], 0.007, 4)

    face((0, 1, 0), 0.205, 0.150, 2)
    face((1, 0, 0), 0.150, 0.205, 1)
    face((-1, 0, 0), 0.150, 0.205, 1)
    # mosiężna tabliczka z wcięciami na końcach
    y0, y1, W = 0.222, 0.246, 0.272
    outline = [(-W + 0.022, 0.018), (W - 0.022, 0.018), (W - 0.017, 0.036), (W, 0.044), (W, 0.090), (W - 0.017, 0.098), (W - 0.022, 0.116),
               (-W + 0.022, 0.116), (-W + 0.017, 0.098), (-W, 0.090), (-W, 0.044), (-W + 0.017, 0.036)]
    gold.loft([[Vector((x, y0, z)) for x, z in outline], [Vector((x, y1, z)) for x, z in outline]], True, True, True)
    frame = [Vector((x * 0.966, y1 + 0.001, 0.067 + (z - 0.067) * 0.88)) for x, z in outline]
    gold.tube(frame + frame[:1], 0.004, 4)
    for x in (-W + 0.022, W - 0.022):
        rivet(gold, (x, y1, 0.067), (0, 1, 0), 0.008)
    st = stone.done(sharp=SHARP, shade=lambda co: wear(15.0, 0.22)(co) * (0.78 + 0.22 * min(1.0, co.z / 0.30)))
    return [st, trace.done(sharp=SHARP, shade=wear(17.0, 0.12, 1.35)), core.done(sharp=SHARP, shade=wear(18.0, 0.18, 0.55)),
            gold.done(sharp=SHARP, shade=wear(16.0, 0.14))]


GLYPHS = {   # linie w polu szerokość x 1.0 (wysokość): (punkty, grubość)
    "A": (0.84, [([(0.04, 0), (0.42, 1)], 0.11), ([(0.42, 1), (0.80, 0)], 0.17), ([(0.20, 0.32), (0.64, 0.32)], 0.10)]),
    "L": (0.60, [([(0.10, 1), (0.10, 0.02)], 0.17), ([(0.06, 0.06), (0.58, 0.06)], 0.12), ([(0.57, 0.06), (0.58, 0.25)], 0.08)]),
    "O": (0.86, [([(0.43 + 0.37 * math.cos(a / 14 * 2 * math.pi), 0.5 + 0.45 * math.sin(a / 14 * 2 * math.pi)) for a in range(15)], 0.14)]),
    "U": (0.76, [([(0.10, 1), (0.10, 0.30), (0.19, 0.09), (0.38, 0.04), (0.57, 0.09), (0.66, 0.30)], 0.16), ([(0.66, 0.30), (0.66, 1)], 0.11)]),
    "S": (0.62, [([(0.56, 0.84), (0.42, 0.95), (0.20, 0.94), (0.08, 0.79), (0.13, 0.62), (0.31, 0.52), (0.49, 0.43),
                   (0.55, 0.26), (0.45, 0.08), (0.22, 0.05), (0.05, 0.17)], 0.14)]),
}
SERIFS = {"A": [(0.04, 0), (0.80, 0)], "U": [(0.10, 1), (0.66, 1)], "L": [(0.10, 1)]}
INSCRIPTION = "ALA SOLUS"


def inscription(coll, text=INSCRIPTION, y=0.246, zc=0.067, h=0.058):
    """Ciemne, wypukłe litery na mosiądzu. Czytane od strony +Y, więc pismo biegnie ku -X."""
    b = B("AlaSolus_Inscription", "bust_dark", coll)
    gap, space = 0.18, 0.40
    total = sum(space if c == " " else GLYPHS[c][0] + gap for c in text) - gap
    u = -total * h / 2
    z0 = zc - h / 2

    def stroke(pts, w, x0, d):
        P = [Vector((x0 + px * h, pz * h)) for px, pz in pts]
        left, right = [], []
        for i, p in enumerate(P):
            a = (p - P[i - 1]).normalized() if i > 0 else None
            c = (P[i + 1] - p).normalized() if i + 1 < len(P) else None
            t = ((a or c) + (c or a)).normalized()
            n = Vector((-t.y, t.x))
            m = 1.0 / max(0.5, abs(n.dot(Vector((-(a or c).y, (a or c).x)))))
            left.append(p + n * (w * h / 2 * m))
            right.append(p - n * (w * h / 2 * m))
        f = lambda q, yy: (-q.x, yy, z0 + q.y)
        b.loft([[f(l, y - 0.004), f(l, y + d), f(r, y + d), f(r, y - 0.004)] for l, r in zip(left, right)], True, True, True)

    for ch in text:
        if ch == " ":
            u += space * h
            continue
        adv, strokes = GLYPHS[ch]
        for j, (pts, w) in enumerate(strokes):
            stroke(pts, w, u, 0.0055 + 0.0002 * j)
        for sx, sz in SERIFS.get(ch, []):
            dz = 0.04 if sz == 0 else -0.04
            stroke([(sx - 0.12, sz + dz), (sx + 0.12, sz + dz)], 0.08, u, 0.0064)
        u += (adv + gap) * h
    return b.done(sharp=SHARP)


def join(name, obs):
    with bpy.context.temp_override(active_object=obs[0], object=obs[0], selected_objects=obs, selected_editable_objects=obs):
        bpy.ops.object.join()
    obs[0].name = name
    obs[0].data.name = name
    return obs[0]


def blocker(coll):
    """Niewidoczna kolizja: graniastosłup z dachem pochylonym o 65 stopni (> floor_max_angle 45), więc kapsuła
    gracza zsuwa się z popiersia i nie ma na czym stanąć (także na cokole i naramiennikach)."""
    bm = bmesh.new()
    xw, y0, y1, zf = 0.52, -0.32, 0.27, 1.45
    zb = zf + (y1 - y0) * math.tan(math.radians(65))
    v = [bm.verts.new(p) for p in ((-xw, y0, 0), (xw, y0, 0), (xw, y1, 0), (-xw, y1, 0), (-xw, y0, zb), (xw, y0, zb), (xw, y1, zf), (-xw, y1, zf))]
    for q in ((0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (2, 3, 7, 6), (1, 2, 6, 5), (3, 0, 4, 7)):
        bm.faces.new([v[i] for i in q])
    bmesh.ops.triangulate(bm, faces=bm.faces)
    me = bpy.data.meshes.new("BustBlocker")
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new("BustBlocker-colonly", me)
    coll.objects.link(ob)
    return ob


def build(coll=None):
    """Buduje popiersie w lokalnym układzie. Zwraca: PaladinBust, AlaSolus_Inscription, BustBlocker-colonly."""
    coll = coll or bpy.context.scene.collection
    parts = helm(coll) + [plume(coll)] + mail(coll) + chest(coll) + gorget(coll) + sash(coll)
    for s in (-1, 1):
        parts += pauldron(coll, s) + medallion(coll, s)
    parts += plinth(coll)
    tris = {}
    for o in parts:
        tris[o.name.split(".")[0]] = tris.get(o.name.split(".")[0], 0) + tri_count(o)
    print("[bust] części:", tris)
    return [join("PaladinBust", parts), inscription(coll), blocker(coll)]


def visible_tris(obs):
    return sum(tri_count(o) for o in obs if "colonly" not in o.name)


# =================================================================================================
# samodzielny asset + podglądy
# =================================================================================================
def pedestal(coll):
    """Słup pod płytą: tylko w paladin_bust.glb (w klasztorze popiersie stoi na ołtarzu)."""
    b = B("Pedestal-col", "bust_plinth", coll)
    chamfer_box(b, 0.0, 0.14, 0.40, 0.33, 0.025)
    chamfer_box(b, 0.14, 0.78, 0.30, 0.23, 0.02)
    chamfer_box(b, 0.78, PEDESTAL_H, 0.38, 0.30, 0.018)
    return b.done(sharp=SHARP, shade=lambda co: 0.66 + 0.26 * min(1.0, co.z / 0.6))


def export_standalone(out):
    coll = bpy.context.scene.collection
    obs = build(coll)
    for o in obs:
        o.location.z = PEDESTAL_H
    obs.append(pedestal(coll))
    for o in bpy.context.scene.objects:
        o.select_set(o in obs)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=out, export_format="GLB", export_apply=True, export_yup=True,
                              export_lights=False, export_cameras=False, use_selection=True)
    for o in obs:
        print("[bust]", o.name, tri_count(o))
    print("[bust] visible tris (bez słupa) %d, ze słupem %d -> %s" % (visible_tris(obs) - tri_count(obs[-1]), visible_tris(obs), out))
    return obs


def render_views(obs, out_dir, prefix, zoff, views=None):
    sc = bpy.context.scene
    os.makedirs(out_dir, exist_ok=True)
    for o in sc.objects:
        o.hide_render = "colonly" in o.name
    sc.render.engine = "CYCLES"
    sc.cycles.samples = 24
    sc.cycles.use_denoising = True
    sc.render.resolution_x, sc.render.resolution_y = 864, 1152
    sc.view_settings.view_transform = "Standard"
    sc.world = bpy.data.worlds.new("w")
    sc.world.use_nodes = True
    bg = sc.world.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.045, 0.048, 0.055, 1)
    bg.inputs[1].default_value = 1.0
    for name, pos, energy, col, size in (("key", (-0.4, 2.0, 2.2), 42, (1.0, 0.90, 0.76), 0.7), ("fill", (2.2, 0.8, 0.9), 20, (0.80, 0.84, 0.95), 1.3),
                                         ("rim", (-1.4, -1.0, 1.7), 40, (1.0, 0.82, 0.60), 0.4), ("top", (0.4, 0.2, 2.6), 14, (1.0, 0.95, 0.88), 0.8)):
        la = bpy.data.lights.new(name, "AREA")
        la.energy, la.color, la.size = energy, col, size
        o = bpy.data.objects.new(name, la)
        sc.collection.objects.link(o)
        o.location = Vector(pos) + Vector((0, 0, zoff))
        o.rotation_euler = (Vector((0, 0, zoff + 0.8)) - o.location).to_track_quat("-Z", "Y").to_euler()
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
    sc.collection.objects.link(cam)
    sc.camera = cam
    views = views or (("concept", (1.20, 2.45, 1.22), (0.0, 0, 0.75), 56), ("front", (0, 2.75, 0.95), (0, 0, 0.75), 56),
                      ("side", (2.75, 0.0, 0.95), (0, -0.03, 0.75), 56), ("helm", (0.35, 1.15, 1.12), (0, 0, 1.03), 80))
    for name, loc, tgt, lens in views:
        cam.location = Vector(loc) + Vector((0, 0, zoff))
        cam.data.lens = lens
        cam.rotation_euler = (Vector(tgt) + Vector((0, 0, zoff)) - cam.location).to_track_quat("-Z", "Y").to_euler()
        sc.render.filepath = os.path.join(out_dir, "%s_%s.png" % (prefix, name))
        bpy.ops.render.render(write_still=True)


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out_path = args[0] if args and args[0] else os.path.join(ROOT, "assets/models/structures/paladin_bust.glb")
    for o_ in list(bpy.data.objects):
        bpy.data.objects.remove(o_, do_unlink=True)
    made = export_standalone(out_path)
    if len(args) > 1:
        render_views(made, args[1], "new", PEDESTAL_H)
