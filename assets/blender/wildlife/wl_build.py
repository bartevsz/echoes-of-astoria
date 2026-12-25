# Budowa siatki zwierzęcia: metaballe -> gęsta siatka -> kępki futra (przemieszczenie) -> decymacja,
# akcesoria (oczy, uszy, zęby, pazury, racice, poroże, rogi, broda), złączenie w jeden obiekt,
# UV i atrybuty wierzchołków (kod części, kierunek włosa, współrzędne pomocnicze).
import math

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

import wl_common as C

V = Vector

# kody części (atrybut "part", kanał R = kod/10)
PART_FUR, PART_EYE, PART_NOSE, PART_TEETH, PART_CLAW, PART_HOOF, PART_ANTLER, PART_HORN, PART_EAR, PART_JAW, PART_TUFT, PART_BEARD, PART_INNER = range(13)


def build_dense(spec):
    """Gęste siatki ciała i żuchwy z metaballi (przed decymacją)."""
    J = spec["J"]
    mb = C.MetaBody(spec["id"] + "_Body", spec["res"])
    spec["body"](mb, J)
    me_body = mb.to_mesh()
    C.keep_largest_island(me_body)
    mj = C.MetaBody(spec["id"] + "_Jaw", spec["res"] * 0.8)
    spec["jaw"](mj, J)
    me_jaw = mj.to_mesh()
    C.keep_largest_island(me_jaw)
    return me_body, me_jaw


def decimate_to(o, target_tris):
    me = o.data
    cur = C.tri_count(me)
    if cur > target_tris:
        m = o.modifiers.new("Dec", "DECIMATE")
        m.decimate_type = "COLLAPSE"
        m.ratio = target_tris / cur
        m.use_collapse_triangulate = True
        C.apply_modifier(o, m)
    t = o.modifiers.new("Tri", "TRIANGULATE")
    t.quad_method = "BEAUTY"
    t.ngon_method = "BEAUTY"
    C.apply_modifier(o, t)


def smooth_mesh(o, factor=0.5, iterations=2):
    m = o.modifiers.new("Sm", "SMOOTH")
    m.factor = factor
    m.iterations = iterations
    C.apply_modifier(o, m)


class Surface:
    """Raycast po powierzchni ciała (rozmieszczanie oczu, uszu, rogów, zębów)."""

    def __init__(self, me):
        bm = bmesh.new()
        bm.from_mesh(me)
        bm.normal_update()
        self.bvh = BVHTree.FromBMesh(bm)
        bm.free()

    def hit(self, origin, direction, dist=2.0):
        loc, nrm, idx, d = self.bvh.ray_cast(V(origin), V(direction).normalized(), dist)
        return loc, nrm

    def onto(self, inside_point, direction):
        """Punkt powierzchni napotkany idąc od punktu wewnątrz w kierunku direction."""
        loc, nrm = self.hit(inside_point, direction)
        return loc, nrm

    def nearest(self, p):
        loc, nrm, idx, d = self.bvh.find_nearest(V(p))
        return loc, nrm


# ------------------------------------------------------------------ kępki futra na gęstej siatce

def aniso_coords(P, F, f_across, f_along):
    """Współrzędne szumu rozciągnięte wzdłuż kierunku włosa F (pasma/kępki wzdłuż włosa)."""
    al = (P * F).sum(1)
    proj = P - al[:, None] * F
    return proj * f_across + F * (al * f_along)[:, None]


def fur_displace(me, spec, B):
    import wl_rig as R
    P = C.mesh_np(me)
    me.update()
    N = C.vertex_normals_np(me)
    F = R.flow_field(P, N, B)
    L = spec["fur_len"](P, N, spec["J"])
    q = aniso_coords(P, F, 34.0, 9.0)
    n1 = C.fbm3(q, octaves=3, seed=11)
    q2 = aniso_coords(P, F, 75.0, 18.0)
    n2 = C.gnoise3(q2 + 3.7, seed=5)
    clump = C.smoothstep(-0.45, 0.65, n1 * 0.8 + n2 * 0.35)
    disp = L * (0.3 + 0.7 * clump)
    # włos leży wzdłuż ciała: lekkie przesunięcie końców kępek zgodnie z kierunkiem włosa
    P2 = P + N * disp[:, None] + F * (disp * 0.35)[:, None]
    C.mesh_set_np(me, P2)
    return F


# ------------------------------------------------------------------ akcesoria

def _rot_from(z_axis, up_hint=(0, 0, 1)):
    z = V(z_axis).normalized()
    x = V(up_hint).cross(z)
    if x.length < 1e-4:
        x = V((0, 1, 0)).cross(z)
    x.normalize()
    y = z.cross(x).normalized()
    return Matrix((x, y, z)).transposed()


def make_eyes(spec, surf, parts):
    e = spec["eyes"]
    r = e["r"]
    for sd, sx in (("_L", -1.0), ("_R", 1.0)):
        c = V((e["center"][0] * sx, e["center"][1], e["center"][2]))
        d = V((e["dir"][0] * sx, e["dir"][1], e["dir"][2])).normalized()
        loc, nrm = surf.onto(c - d * 0.06, d)
        if loc is None:
            loc = c
        ec = loc - d * r * e.get("embed", 0.42)
        rot = _rot_from(d)
        verts, faces = C.ellipsoid(ec, (r * e["squash"][0], r * e["squash"][1], r), rot=rot, segs=18, rings=12)
        inv = rot.inverted()
        aux = []
        for v in verts:
            l = inv @ (v - ec)
            aux.append(V((l.x / (r * e["squash"][0]), l.y / (r * e["squash"][1]), l.z / r)))
        parts.append(C.Part("eye" + sd, verts, faces, PART_EYE, bone="head", aux=aux))
        spec.setdefault("eye_pos", {})[sd] = ec
        spec.setdefault("eye_dir", {})[sd] = d


def make_ears(spec, surf, parts):
    E = spec["ears"]
    J = spec["J"]
    for sd, sx in (("_L", -1.0), ("_R", 1.0)):
        b = J["ear_base" + sd]
        loc, nrm = surf.hit(b + V((0, 0, 0.25)), V((0, 0, -1)))
        if loc is None:
            loc = b
        up = V((E["up"][0] * sx, E["up"][1], E["up"][2])).normalized()
        fr = V((E["front"][0] * sx, E["front"][1], E["front"][2])).normalized()
        base = loc - up * E["height"] * E.get("embed", 0.16)
        verts, faces = C.ear_mesh(base, up, fr, E["height"], E["width"], E["depth"], cup=E["cup"], bend=E.get("bend", 0.0), round_=E.get("round", False))
        # aux: x = 1 dla przedniej (wewnętrznej) strony małżowiny, y = wysokość względna
        aux = []
        frn = (fr - up * fr.dot(up)).normalized()
        for i, v in enumerate(verts):
            t = (v - base).dot(up) / E["height"]
            aux.append(V((1.0 if i % 2 == 1 else 0.0, t, 0.0)))
        parts.append(C.Part("ear" + sd, verts, faces, PART_EAR, bone="ear" + sd, aux=aux))
        J["ear_base" + sd] = base + up * E["height"] * 0.12
        J["ear_tip" + sd] = base + up * E["height"] * 0.95
        if E.get("tuft"):
            tl, tr = E["tuft"]
            tip = base + up * E["height"] * 0.97
            pts = [tip - up * 0.004, tip + up * tl * 0.5 + fr * -0.004, tip + up * tl]
            v, f, _ = C.tube(pts, [tr, tr * 0.55, tr * 0.1], sides=5)
            parts.append(C.Part("tuft" + sd, v, f, PART_TUFT, bone="ear" + sd))


def make_teeth(spec, parts):
    T = spec.get("teeth")
    if not T:
        return
    J = spec["J"]
    yf = J["jaw_tip"].y + T.get("dy", 0.0)
    zm = T["zm"]
    s = T.get("scale", 1.0)

    def fang(base, direction, length, r, bone):
        d = V(direction).normalized()
        pts = [V(base) - d * r, V(base) + d * length * 0.5, V(base) + d * length]
        bend = V((0, -1, 0)) * length * 0.15
        pts[2] = pts[2] + bend
        v, f, _ = C.tube(pts, [r, r * 0.8, r * 0.1], sides=6)
        parts.append(C.Part("tooth", v, f, PART_TEETH, bone=bone))

    for sx in (-1.0, 1.0):
        # kły górne i dolne
        fang((sx * T["cx"], yf - T["cy"], zm + 0.006 * s), (sx * 0.12, 0.08, -1.0), T["up"], 0.0042 * s, "head")
        fang((sx * T["cx"] * 0.86, yf - T["cy"] * 0.55, zm - 0.005 * s), (sx * 0.15, 0.25, 1.0), T["lo"], 0.0036 * s, "jaw")
        # przedtrzonowce / łamacze (górne, widoczne przy otwarciu)
        for k in range(T.get("premolars", 3)):
            yy = yf - T["cy"] - (0.012 + 0.014 * k) * s
            fang((sx * (T["cx"] + 0.002 * k * s), yy, zm + 0.004 * s), (sx * 0.05, 0.0, -1.0), T["up"] * 0.38, 0.0034 * s, "head")
            fang((sx * (T["cx"] * 0.9 + 0.002 * k * s), yy + 0.006 * s, zm - 0.004 * s), (sx * 0.05, 0.0, 1.0), T["lo"] * 0.4, 0.003 * s, "jaw")
        # siekacze
        for k in range(3):
            xx = sx * (0.0035 + 0.0055 * k) * s
            fang((xx, yf - 0.003 * s - 0.002 * k * s, zm + 0.004 * s), (0, 0.15, -1.0), T["up"] * 0.32, 0.0024 * s, "head")
            fang((xx * 0.9, yf - 0.006 * s - 0.002 * k * s, zm - 0.004 * s), (0, 0.3, 1.0), T["lo"] * 0.36, 0.0021 * s, "jaw")


def toe_positions(pw, tt, half, toes):
    c = V(pw).lerp(V(tt), 0.3) + V((0, 0, half[2] * 0.1))
    out = []
    for i in range(toes):
        a = (i - (toes - 1) / 2.0) / max(toes - 1, 1)
        out.append(c + V((a * half[0] * 1.45, half[1] * 0.62 - abs(a) * half[1] * 0.38, -half[2] * 0.2)))
    return out


def make_claws(spec, parts):
    Cl = spec.get("claws")
    if not Cl:
        return
    J = spec["J"]
    for sd in ("_L", "_R"):
        for key, pw, tt, bone in (("front", "fpaw", "ftoe", "leg_front%s_toe" % sd), ("hind", "hpaw", "htoe", "leg_back%s_toe" % sd)):
            n, length, rad, half, toe_r = Cl[key]
            for i, tp in enumerate(toe_positions(J[pw + sd], J[tt + sd], half, n)):
                a = (i - (n - 1) / 2.0) / max(n - 1, 1)
                base = tp + V((0, toe_r * 0.55, toe_r * 0.05))
                base.z = max(base.z, rad * 1.2)
                d = V((a * 0.15, 1.0, -0.35))
                v, f = C.claw(base, d, (0, 0.1, -1.0), length, rad, curve=Cl.get("curve", 0.55))
                parts.append(C.Part("claw", v, f, PART_CLAW, bone="@near"))


def make_hooves(spec, parts):
    H = spec.get("hooves")
    if not H:
        return
    J = spec["J"]
    for sd, sx in (("_L", -1.0), ("_R", 1.0)):
        for key, tt, fp, bone in (("front", "ftoe", "fpaw", "leg_front%s_toe" % sd), ("hind", "htoe", "hpaw", "leg_back%s_toe" % sd)):
            length, height, width, gap = H[key]
            tip = J[tt + sd]
            for hs in (-1.0, 1.0):
                base = V((tip.x + hs * (width * 0.5 + gap * 0.5), tip.y - length * 0.42, 0.0))
                side = V((hs, 0, 0))
                v, f = C.hoof_half(base, (0, 1, 0), (0, 0, 1), side, length, height, width)
                parts.append(C.Part("hoof", v, f, PART_HOOF, bone="@near"))
            # ostrogi (szczątkowe palce) za pęciną
            fet = J[fp + sd]
            for hs in (-1.0, 1.0):
                b = fet + V((hs * width * 0.35, -width * 0.55, -height * 0.15))
                v, f = C.claw(b, (hs * 0.2, -0.6, -1.0), (0, -1, 0), height * 0.45, width * 0.16, curve=0.2, segs=4, sides=5)
                parts.append(C.Part("dewclaw", v, f, PART_HOOF, bone="@near"))


# ------------------------------------------------------------------ złożenie obiektu

def assemble(name, body_me, jaw_me, parts):
    """Łączy ciało, żuchwę i akcesoria w jeden obiekt. Zwraca obiekt i słownik grup sztywnych."""
    verts, faces, part_code, aux, rigid = [], [], [], [], {}
    def add(vs, fs, code, bone, ax):
        o = len(verts)
        verts.extend(vs)
        faces.extend([tuple(i + o for i in f) for f in fs])
        part_code.extend([code] * len(vs))
        aux.extend(ax if ax else [V((0, 0, 0))] * len(vs))
        if bone:
            rigid.setdefault(bone, []).extend(range(o, o + len(vs)))
        return o
    bv = [v.co.copy() for v in body_me.vertices]
    bf = [tuple(p.vertices) for p in body_me.polygons]
    add(bv, bf, PART_FUR, None, None)
    n_body = len(bv)
    jv = [v.co.copy() for v in jaw_me.vertices]
    jf = [tuple(p.vertices) for p in jaw_me.polygons]
    add(jv, jf, PART_JAW, "jaw", None)
    for p in parts:
        add(p.verts, p.faces, p.part, p.bone, p.aux)
    me = C.mesh_from_pydata(name, verts, faces)
    o = C.obj_from_mesh(name, me)
    a = me.attributes.new("partc", "FLOAT_COLOR", "POINT")
    buf = np.zeros((len(verts), 4))
    buf[:, 0] = np.array(part_code, dtype=np.float64) / 10.0
    buf[:, 1:4] = np.array([[*x] for x in aux])
    a.data.foreach_set("color", buf.reshape(-1))
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    return o, rigid, n_body


def triangulate(o):
    t = o.modifiers.new("Tri", "TRIANGULATE")
    t.quad_method = "BEAUTY"
    t.ngon_method = "BEAUTY"
    C.apply_modifier(o, t)


def uv_unwrap(o, margin=0.004):
    bpy.context.view_layer.objects.active = o
    for ob in bpy.context.view_layer.objects:
        ob.select_set(False)
    o.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(62), island_margin=margin, area_weight=0.0, correct_aspect=True, scale_to_bounds=False)
    try:
        bpy.ops.uv.pack_islands(rotate=True, margin=margin)
    except TypeError:
        bpy.ops.uv.pack_islands(margin=margin)
    bpy.ops.object.mode_set(mode="OBJECT")


def set_flow_attr(o, B):
    import wl_rig as R
    me = o.data
    P = C.mesh_np(me)
    N = C.vertex_normals_np(me)
    F = R.flow_field(P, N, B)
    # części: ucho -> wzdłuż ucha w górę, żuchwa -> do tyłu
    a = me.attributes.new("flow", "FLOAT_COLOR", "POINT")
    buf = np.ones((len(P), 4))
    buf[:, :3] = F
    a.data.foreach_set("color", buf.reshape(-1))
