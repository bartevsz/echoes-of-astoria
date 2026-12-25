"""Szczątki Jansona, młodszego syna Garbatej (postać wymyślona).

Scena opowiada jego koniec: czołgał się przed wilkami. Prawa ręka wyciągnięta, palce wbite w ziemię, za nogami
smuga i ślady ciągnięcia, odciski łap prowadzą dalej. Plecy i bok rozszarpane w głąb (jama z grubością brzegów,
kręgosłup, połamane żebra, wnętrzności), udo obgryzione do kości, twarz brata (mieszkaniec „jarek”) widoczna
spod zsuniętego kaptura. Siatki statyczne z teksturami assets/textures/quests/remains_*.png.

Uruchomienie: nice -n 15 blender -b --factory-startup --python assets/blender/generate_quest_remains.py
(po assets/textures/quests/build_quest_library.py). Zapisuje assets/models/quests/szczatki_mysliwego.glb:
węzły Szczatki, Plama (kałuża), Slady (smuga, bruzdy, odciski łap), Kolizja (niska, łagodna).

Układ Blendera: głowa w +X (kierunek czołgania), ślady ciągnięcia w -X, odciski łap odchodzą w +Y.
"""
import math
import os
import random

import bmesh
import bpy
from mathutils import Matrix, Vector, noise

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
TEX = os.path.join(ROOT, "assets/textures/quests")
OUT = os.path.join(ROOT, "assets/models/quests/szczatki_mysliwego.glb")
rng = random.Random(1226)

WHITE = (1.0, 1.0, 1.0)
BLOOD = (0.40, 0.09, 0.07)
# Źródła krwi na odzieży i skórze: (środek, promień).
SPILLS = []


def smooth(x):
    x = max(0.0, min(1.0, x))
    return x * x * (3.0 - 2.0 * x)


def nz(p, f, seed=0.0):
    return noise.noise(Vector(p) * f + Vector((seed, seed * 1.7, -seed)))


def soak(p):
    """Mnożnik barwy od krwi: mocny przy ranach, z zaciekami."""
    k = 0.0
    for c, r in SPILLS:
        d = (p - c).length + 0.055 * nz(p, 17.0) + 0.02 * nz(p, 55.0)
        k = max(k, smooth((r - d) / (r * 0.55)))
    k = max(k, 0.75 * smooth((nz(p, 9.0, 3.0) - 0.18) / 0.2))  # plamy i rozbryzgi
    return tuple(1.0 + (b - 1.0) * k * 0.93 for b in BLOOD)


class Mesh:
    def __init__(self):
        self.v, self.f = [], []  # f: (indeksy, materiał, uv, barwy)

    def face(self, pts, mat, uvs=None, tint=None, stain=False, ground=True):
        base = len(self.v)
        pts = [Vector((p[0], p[1], max(p[2], 0.004) if ground else p[2])) for p in pts]
        self.v += pts
        if uvs is None:
            n = (pts[1] - pts[0]).cross(pts[-1] - pts[0])
            ax = max(range(3), key=lambda i: abs(n[i]))
            i, j = [k for k in range(3) if k != ax]
            uvs = [(p[i] * 3.5, p[j] * 3.5) for p in pts]
        cols = []
        for p in pts:
            k = 0.76 + 0.24 * smooth(p.z / 0.11) if ground else 1.0
            k *= 1.0 + 0.12 * nz(p, 11.0)
            c = tint(p) if callable(tint) else (tint or WHITE)
            if stain:
                c = tuple(a * b for a, b in zip(c, soak(p)))
            cols.append(tuple(max(0.0, min(1.0, x * k)) for x in c))
        self.f.append((list(range(base, len(self.v))), mat, uvs, cols))

    def grid(self, rings, mat, closed=True, cap=False, uv=3.5, mats=None, **kw):
        """Powierzchnia z pierścieni; mats(i, j) podmienia materiał i barwę ściany: (materiał, barwa)."""
        n = len(rings[0])
        v = 0.0
        for i, (a, b) in enumerate(zip(rings, rings[1:])):
            dv = sum((b[j] - a[j]).length for j in range(n)) / n
            u = 0.0
            for j in range(n if closed else n - 1):
                k = (j + 1) % n
                du = ((a[k] - a[j]).length + (b[k] - b[j]).length) * 0.5
                m, extra = (mat, {}) if mats is None else mats(i, j)
                self.face([a[j], a[k], b[k], b[j]], m,
                          [(u * uv, v * uv), ((u + du) * uv, v * uv), ((u + du) * uv, (v + dv) * uv),
                           (u * uv, (v + dv) * uv)], **dict(kw, **extra))
                u += du
            v += dv
        if cap:
            for ring, order in ((rings[0], -1), (rings[-1], 1)):
                c = sum(ring, Vector()) / n
                for j in range(n):
                    self.face([ring[j], ring[(j + 1) % n], c][::order], mat, **kw)

    def tube(self, pts, radii, mat, sides=8, squash=1.0, lumps=0.0, cap=True, **kw):
        """Rura wzdłuż łamanej; radii: promień na punkt; squash spłaszcza w pionie; lumps: nierówność."""
        pts = [Vector(p) for p in pts]
        rings = []
        t = None
        for i, p in enumerate(pts):
            d = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]).normalized()
            if t is None:
                up = Vector((0, 0, 1)) if abs(d.z) < 0.95 else Vector((1, 0, 0))
                t = up
            t = (t - d * t.dot(d)).normalized()
            s = d.cross(t).normalized()
            ring = []
            for j in range(sides):
                a = -math.tau * j / sides
                r = radii[i] * (1.0 + lumps * nz(p + s * math.cos(a) * 0.05 + t * math.sin(a) * 0.05, 38.0))
                ring.append(p + s * math.cos(a) * r + t * math.sin(a) * r * squash)
            rings.append(ring)
        self.grid(rings, mat, cap=cap, **kw)

    def blob(self, c, size, mat, lumps=0.35, sides=6, stacks=3, **kw):
        c = Vector(c)
        rings = []
        for i in range(stacks + 1):
            phi = -math.pi / 2 + math.pi * (0.04 + 0.92 * i / stacks)
            ring = []
            for j in range(sides):
                a = math.tau * j / sides
                q = Vector((math.cos(phi) * math.cos(a) * size[0], math.cos(phi) * math.sin(a) * size[1],
                            math.sin(phi) * size[2]))
                ring.append(c + q * (1.0 + lumps * nz(c + q, 45.0)))
            rings.append(ring)
        self.grid(rings, mat, cap=True, **kw)

    def to_object(self, name, mats, weld=0.0005):
        me = bpy.data.meshes.new(name)
        me.from_pydata([tuple(p) for p in self.v], [], [f[0] for f in self.f])
        slots = sorted({f[1] for f in self.f})
        for s in slots:
            me.materials.append(mats[s])
        col = me.color_attributes.new("Col", "BYTE_COLOR", "CORNER")
        uv = me.uv_layers.new(name="UVMap")
        for poly, (_idx, mat, uvs, cols) in zip(me.polygons, self.f):
            poly.material_index = slots.index(mat)
            poly.use_smooth = True
            for li, u, c in zip(poly.loop_indices, uvs, cols):
                uv.data[li].uv = u
                col.data[li].color_srgb = (c[0], c[1], c[2], 1.0)
        me.color_attributes.active_color = col
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=weld)
        bm.to_mesh(me)
        bm.free()
        ob = bpy.data.objects.new(name, me)
        bpy.context.scene.collection.objects.link(ob)
        return ob


def material(name, tex, rough=0.8, normal=None, rough_tex=None, clip=False, spec=None, strength=1.0):
    mat = bpy.data.materials.new("M_" + name)
    mat.use_nodes = True
    mat.use_backface_culling = False
    nt = mat.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    bsdf.inputs["Roughness"].default_value = rough
    if spec is not None:
        bsdf.inputs["Specular IOR Level"].default_value = spec

    def image(fname, data=False):
        node = nt.nodes.new("ShaderNodeTexImage")
        node.image = bpy.data.images.load(os.path.join(TEX, fname + ".png"), check_existing=True)
        if data:
            node.image.colorspace_settings.name = "Non-Color"
        return node

    base = image(tex)
    att = nt.nodes.new("ShaderNodeVertexColor")
    att.layer_name = "Col"
    mix = nt.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    mix.blend_type = "MULTIPLY"
    mix.inputs["Factor"].default_value = 1.0
    nt.links.new(base.outputs["Color"], mix.inputs["A"])
    nt.links.new(att.outputs["Color"], mix.inputs["B"])
    nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
    if normal:
        nm = nt.nodes.new("ShaderNodeNormalMap")
        nm.inputs["Strength"].default_value = strength
        nt.links.new(image(normal, True).outputs["Color"], nm.inputs["Color"])
        nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
    if rough_tex:
        sep = nt.nodes.new("ShaderNodeSeparateColor")
        nt.links.new(image(rough_tex, True).outputs["Color"], sep.inputs["Color"])
        nt.links.new(sep.outputs["Green"], bsdf.inputs["Roughness"])
    if clip:  # wycinanie progiem (glTF MASK): bez sortowania przezroczystości i migotania
        gt = nt.nodes.new("ShaderNodeMath")
        gt.operation = "GREATER_THAN"
        gt.inputs[1].default_value = 0.5
        nt.links.new(base.outputs["Alpha"], gt.inputs[0])
        nt.links.new(gt.outputs["Value"], bsdf.inputs["Alpha"])
    return mat


# --- tułów i rana ------------------------------------------------------------------------------------

# x, połowa szerokości, połowa grubości, y, z środka, przechył [stopnie]: skręcony tułów (biodra w jedną, barki w drugą)
TORSO = [(-0.24, 0.130, 0.086, -0.050, 0.088, -14), (-0.14, 0.152, 0.096, -0.030, 0.098, -8),
         (-0.04, 0.128, 0.088, 0.000, 0.095, 4), (0.06, 0.128, 0.092, 0.030, 0.100, 14),
         (0.17, 0.152, 0.106, 0.050, 0.114, 22), (0.29, 0.180, 0.116, 0.052, 0.124, 26),
         (0.38, 0.196, 0.114, 0.040, 0.122, 22), (0.45, 0.195, 0.098, 0.028, 0.108, 16),
         (0.51, 0.120, 0.070, 0.026, 0.096, 12), (0.55, 0.058, 0.050, 0.030, 0.094, 10)]
WX = (-0.13, 0.42)  # zakres rany wzdłuż ciała
NX = 24


def torso_at(x):
    for a, b in zip(TORSO, TORSO[1:]):
        if x <= b[0]:
            k = max(0.0, (x - a[0]) / (b[0] - a[0]))
            return [p + (q - p) * k for p, q in zip(a[1:], b[1:])]
    return list(TORSO[-1][1:])


def on_torso(x, a, k=1.0):
    """a = 0: plecy (góra), dodatnie w stronę +Y; k: ułamek promienia."""
    ry, rz, cy, cz, roll = torso_at(x)
    r = math.radians(roll)
    y, z = math.sin(a) * ry * k, math.cos(a) * rz * k
    return Vector((x, cy + y * math.cos(r) - z * math.sin(r), max(0.006, cz + y * math.sin(r) + z * math.cos(r))))


def wound_range(x):
    """(a_lo, a_hi): poszarpane krawędzie jamy; poza zakresem x rana zwęża się do szczeliny."""
    u = (x - WX[0]) / (WX[1] - WX[0])
    w = math.sin(math.pi * max(0.0, min(1.0, u))) ** 0.45 if 0.0 < u < 1.0 else 0.0
    jag = lambda s: 0.20 * nz((x, s, 0.0), 23.0) + 0.16 * nz((x, s, 2.0), 61.0)
    side = smooth((u - 0.2) / 0.3) * smooth((0.85 - u) / 0.25)  # wyrwa sięga w bok
    lo = 0.30 + w * (-0.95 + jag(1.0))
    hi = 0.30 + w * (0.95 + 0.75 * side + jag(5.0))
    return lo, hi


def torso(m):
    xs = [-0.24] + [WX[0] + (WX[1] - WX[0]) * i / NX for i in range(NX + 1)] + [0.46, 0.50, 0.55]
    n = 20

    def outer(x, lift=1.0, gap=0.0):
        lo, hi = wound_range(x)
        g = gap if WX[0] < x < WX[1] else 0.0
        a0, a1 = hi + g, lo + math.tau - g
        return [on_torso(x, a0 + (a1 - a0) * j / n, lift + 0.035 * nz((x * 3, j * 0.3, 0), 6.0)) for j in range(n + 1)]

    # Ciało pod odzieżą (widoczne przy brzegach rany): sina, zakrwawiona skóra.
    m.grid([outer(x) for x in xs], "skin", closed=False, stain=True)
    # Biodra w spodniach, wyżej szara kurtka z poszarpaną krawędzią.
    hips = [x for x in xs if x <= 0.0]
    m.grid([outer(x, 1.06, 0.05) for x in hips], "trousers", closed=False, stain=True)
    coat = [x for x in xs if x >= hips[-1]]
    rows = []
    for i, x in enumerate(coat):
        rows.append(outer(x, 1.085, 0.10 + 0.28 * abs(nz((x, 0, 0), 27.0)) + (0.12 if i % 3 == 0 else 0.0)))
    m.grid(rows, "wool", closed=False, stain=True)
    cavity(m)
    spine_and_ribs(m)


# Przekrój ściany jamy od brzegu (t = 0) do dna: (t, ułamek głębokości, materiał, barwa)
WALL = [(0.000, 0.00, "skin", (0.75, 0.55, 0.52)), (0.028, -0.04, "fat", WHITE), (0.070, 0.22, "flesh", (1.0, 0.85, 0.85)),
        (0.130, 0.62, "flesh", (0.85, 0.75, 0.75)), (0.220, 0.90, "flesh", (0.62, 0.55, 0.55)),
        (0.360, 1.00, "flesh", (0.45, 0.40, 0.40)), (0.500, 0.84, "flesh", (0.55, 0.48, 0.48))]


def cavity_depth(x):
    u = (x - WX[0]) / (WX[1] - WX[0])
    return 0.62 * math.sin(math.pi * max(0.0, min(1.0, u))) ** 0.4


def cavity(m):
    profile = WALL + [(1.0 - t, d, mat, c) for t, d, mat, c in reversed(WALL[:-1])]
    rows = []
    for i in range(NX + 1):
        x = WX[0] + (WX[1] - WX[0]) * i / NX
        lo, hi = wound_range(x)
        row = []
        for t, d, _mat, _c in profile:
            k = 1.0 - cavity_depth(x) * d + 0.12 * nz((x * 2, t * 1.3, 0), 17.0, 4.0) * d
            if t in (0.028, 0.972):
                k = 1.01 - 0.08 * cavity_depth(x)
            row.append(on_torso(x, lo + (hi - lo) * t, k))
        rows.append(row)

    def mats(_i, j):
        a, b = profile[j], profile[j + 1]
        pick = a if a[0] < 0.5 else b
        return pick[2], {"tint": pick[3]}

    m.grid(rows, "flesh", closed=False, mats=mats, uv=5.0)
    # Poszarpane płaty mięsa i skóry zwisające z brzegów.
    for _ in range(46):
        x = rng.uniform(WX[0] + 0.02, WX[1] - 0.02)
        lo, hi = wound_range(x)
        e = rng.choice((lo, hi))
        inward = 1.0 if e == lo else -1.0
        a = on_torso(x - rng.uniform(0.010, 0.028), e, 1.01)
        b = on_torso(x + rng.uniform(0.010, 0.028), e, 1.01)
        tip = on_torso(x + rng.uniform(-0.03, 0.03), e + inward * rng.uniform(-0.45, 0.45),
                       rng.uniform(0.70, 1.22))
        m.face([a, b, tip], rng.choice(("flesh", "flesh", "skin")), tint=(0.8, 0.55, 0.52))


def spine_and_ribs(m):
    floor = lambda x: 1.0 - cavity_depth(x) * 0.86
    ridge = [on_torso(x, 0.22, floor(x) + 0.05) for x in (-0.11 + 0.04 * i for i in range(13))]
    m.tube(ridge, [0.024] * 13, "flesh", sides=8, squash=0.7, lumps=0.4, tint=(0.7, 0.55, 0.55))
    for i in range(15):  # kręgi: trzon i wyrostek kolczysty
        x = -0.10 + 0.033 * i
        c = on_torso(x, 0.22, floor(x) + 0.23)
        up = (c - on_torso(x, 0.22, 0.0)).normalized()
        m.blob(c, (0.0135, 0.020, 0.013), "bone", lumps=0.3, sides=5, stacks=2, tint=(0.92, 0.72, 0.62))
        m.tube([c, c + up * 0.018 + Vector((-0.012, 0, 0)), c + up * 0.026 + Vector((-0.024, 0, 0))],
               [0.008, 0.0055, 0.003], "bone", sides=5, tint=(0.95, 0.76, 0.66))
    # Żebra: łuki wokół jamy; połamane sterczą na zewnątrz z ostrym końcem.
    broken = {(0, 1): 0.30, (1, 1): 0.55, (2, 1): 0.34, (3, 1): 0.62, (4, 1): 0.22, (5, 1): 0.42, (1, -1): 0.6, (4, -1): 0.5}
    old = lambda p: (0.92, 0.72 + 0.16 * nz(p, 30.0), 0.62 + 0.16 * nz(p, 30.0))
    for i in range(7):
        x = 0.095 + 0.049 * i + rng.uniform(-0.009, 0.009)
        lo, hi = wound_range(x)
        for s in (1, -1):
            end = (hi - 0.05) if s > 0 else (lo + 0.05)
            reach = broken.get((i, s), 1.0)
            steps = 6
            pts = []
            for j in range(steps + 1):
                u = j / steps * reach
                a = 0.22 + (end - 0.22) * u
                k = floor(x) + 0.08 + (0.72 - floor(x) - 0.08) * math.sin(min(1.0, u * 1.2) * math.pi / 2)
                pts.append(on_torso(x - 0.05 * u ** 1.5, a, k))
            radii = [0.0092 - 0.0036 * j / steps for j in range(steps + 1)]
            if reach < 1.0:
                tip = pts[-1]
                out = (tip - on_torso(tip.x, 0.3, 0.0)).normalized()
                pts += [tip + out * 0.045 + Vector((-0.02, 0, 0.012)), tip + out * 0.082 + Vector((-0.045, 0, 0.022))]
                radii += [0.0072, 0.0012]
            m.tube(pts, radii, "bone", sides=5, squash=0.75, tint=old)
        if 0 < i < 6:  # resztki mięśni między żebrami, od strony brzegów
            for e in (lo + 0.10, hi - 0.12):
                a = on_torso(x + 0.004, e, 0.93)
                b = on_torso(x + 0.050, e, 0.93)
                c = on_torso(x + 0.024, e + (0.30 + 0.3 * rng.random()) * (1 if e < 0.3 else -1), 0.76)
                m.face([a, b, c], "flesh", tint=(0.72, 0.6, 0.6))
        if i % 2 == 0:  # ścięgna od kręgosłupa do brzegu
            a = on_torso(x + 0.02, 0.22, floor(x) + 0.2)
            b = on_torso(x + 0.035, hi - 0.08, 0.95)
            mid = a.lerp(b, 0.5) + Vector((0, 0, -0.012))
            m.tube([a, mid, b], [0.005, 0.003, 0.006], "flesh", sides=5, tint=(1.0, 0.95, 0.9))
    # Miednica w dolnej części rany.
    for s in (1.0, -1.0):
        rim = [on_torso(-0.075 + 0.03 * math.sin(u * 2.6) - 0.02 * u, 0.22 + s * (0.1 + 0.62 * u),
                        floor(-0.06) + 0.22 + 0.22 * math.sin(u * 2.2)) for u in (j / 6 for j in range(7))]
        m.tube(rim, [0.018, 0.024, 0.022, 0.017, 0.014, 0.012, 0.007], "bone", sides=7, squash=0.6, lumps=0.3)


# --- wnętrzności, mięso, żebra obok --------------------------------------------------------------------

def spline(ctrl, per=6):
    pts = [Vector(c) for c in ctrl]
    out = []
    for i in range(len(pts) - 1):
        p0, p1, p2, p3 = pts[max(i - 1, 0)], pts[i], pts[i + 1], pts[min(i + 2, len(pts) - 1)]
        for s in range(per):
            t = s / per
            out.append(0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t
                              + (-p0 + 3 * p1 - 3 * p2 + p3) * t ** 3))
    out.append(pts[-1])
    return out


def viscera(m):
    def gut(ctrl, r, per=5, seed=0.0, sides=8):
        pts = spline(ctrl, per)
        ragged = []
        rings = []
        for i, p in enumerate(pts):
            d = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]).normalized()
            s = d.cross(Vector((0, 0, 1))).normalized()
            t = s.cross(d).normalized()
            # szerokie rozdęcia i długie przewężenia zamiast równych „koralików”
            k = 1.0 + 0.85 * nz((i * 0.085, seed, 0), 1.0) + 0.30 * nz((i * 0.27, seed, 3), 1.0)
            rad = r * max(0.45, min(1.5, k)) * (0.55 if i == len(pts) - 1 else 1.0)
            flat_k = smooth((0.065 - p.z) / 0.045)  # na ziemi rozlewa się na płasko
            ring = []
            for j in range(sides):
                a = -math.tau * j / sides
                rr = rad * (1.0 + 0.22 * nz((p.x + math.cos(a) * 0.03, p.y + math.sin(a) * 0.03, p.z), 34.0))
                q = p + s * math.cos(a) * rr * (1.0 + 0.45 * flat_k) + t * math.sin(a) * rr * (0.85 - 0.45 * flat_k)
                q.z = max(q.z, 0.009)
                ring.append(q)
            rings.append(ring)
            ragged.append((p, s, rad))
        dirty = lambda p: tuple(v * (1.0 - 0.45 * smooth((nz(p, 14.0, 2.0) + 0.05) / 0.35) * w)
                                for v, w in zip((0.90, 0.80, 0.80), (0.5, 1.0, 1.0)))
        m.grid(rings, "viscera", cap=True, tint=dirty)
        for i in range(2, len(pts) - 6, 7):  # błony rozpięte między pętlą a ziemią
            p, s, rad = ragged[i]
            q, s2, rad2 = ragged[i + 4]
            side = 1.0 if (i // 7) % 2 else -1.0
            far = p.lerp(q, rng.uniform(0.3, 0.7)) + s * side * rng.uniform(0.05, 0.11)
            far.z = 0.010
            mid = p.lerp(q, 0.5) + s * side * rad * 1.4
            mid.z = max(0.012, p.z * 0.45)
            for tri in ((p, mid, far), (mid, q, far), (p, q, mid)):
                m.face(list(tri), "fat", tint=(0.78, 0.40, 0.40))

    a = on_torso(0.10, 0.9, 0.55)
    b = on_torso(0.14, 1.75, 1.0)
    gut([a, b, (0.17, 0.30, 0.050), (0.08, 0.36, 0.024), (0.00, 0.30, 0.024), (-0.05, 0.40, 0.022),
         (0.06, 0.47, 0.022), (0.17, 0.44, 0.022), (0.20, 0.52, 0.020), (0.06, 0.60, 0.020), (-0.14, 0.55, 0.020),
         (-0.30, 0.60, 0.018), (-0.46, 0.54, 0.014)], 0.025, 5, 1.0)
    gut([on_torso(0.02, 0.6, 0.5), on_torso(0.05, 1.6, 0.98), (0.00, 0.24, 0.045), (0.10, 0.27, 0.040),
         (0.17, 0.33, 0.060), (0.24, 0.31, 0.030), (0.30, 0.38, 0.020)], 0.022, 4, 4.0, 7)
    # Zwoje w jamie.
    for i in range(3):
        x = -0.03 + 0.05 * i
        gut([on_torso(x, 0.55, 0.50), on_torso(x + 0.05, 1.0, 0.72), on_torso(x - 0.01, 1.35, 0.62),
             on_torso(x + 0.04, 0.8, 0.48)], 0.019, 3, i * 2.0, 6)
    m.blob(on_torso(0.30, 0.85, 0.52), (0.070, 0.048, 0.030), "viscera", lumps=0.25, sides=10, stacks=5,
           tint=(0.62, 0.45, 0.45))
    # Ochłapy wokół.
    spots = ((0.25, 0.30), (0.40, 0.36), (0.02, 0.27), (-0.20, 0.30), (0.12, -0.24), (-0.34, 0.20), (0.52, 0.29),
             (-0.56, 0.10), (0.33, 0.50), (-0.02, 0.68), (0.66, -0.16), (-0.90, 0.16), (-0.42, -0.04), (0.20, -0.34))
    for x, y in spots:
        for k in range(rng.randint(1, 2) + (x > 0.0 and y > 0.2)):
            c = (x + rng.uniform(-0.05, 0.05), y + rng.uniform(-0.05, 0.05), 0.012)
            m.blob(c, (rng.uniform(0.012, 0.036), rng.uniform(0.010, 0.028), rng.uniform(0.007, 0.018)),
                   "fat" if k == 2 else "flesh", lumps=0.7, sides=5, stacks=2, tint=(0.82, 0.72, 0.72))
    # Wyrwane żebra.
    for x, y, yaw, ln in ((0.28, 0.56, 0.5, 0.17), (-0.18, 0.40, 2.3, 0.14), (0.50, -0.20, -0.9, 0.11)):
        u, v = Vector((math.cos(yaw), math.sin(yaw), 0)), Vector((-math.sin(yaw), math.cos(yaw), 0))
        c = Vector((x, y, 0.014))
        m.tube([c - u * ln * 0.5, c - u * ln * 0.2 + v * ln * 0.2, c + u * ln * 0.2 + v * ln * 0.22,
                c + u * ln * 0.5 + v * ln * 0.02], [0.011, 0.009, 0.008, 0.002], "bone", sides=6, squash=0.7)
        m.blob(c - u * ln * 0.48, (0.020, 0.016, 0.012), "flesh", lumps=0.6, sides=6, stacks=3)


# --- kończyny ----------------------------------------------------------------------------------------

def dense(ctrl, radii, per=3):
    pts = spline(ctrl, per)
    out = []
    for i in range(len(pts)):
        s = i / per
        k = min(int(s), len(radii) - 2)
        out.append(radii[k] + (radii[k + 1] - radii[k]) * (s - k))
    return pts, out


def frayed_end(m, centre, direction, r, mat, count=9):
    """Poszarpany koniec nogawki albo rękawa."""
    d = direction.normalized()
    u = d.orthogonal().normalized()
    v = d.cross(u)
    for i in range(count):
        a, b = math.tau * i / count, math.tau * (i + 1) / count
        p = centre + (u * math.cos(a) + v * math.sin(a)) * r
        q = centre + (u * math.cos(b) + v * math.sin(b)) * r
        tip = (p + q) * 0.5 + d * rng.uniform(0.015, 0.065) + (p - centre) * rng.uniform(-0.25, 0.35)
        m.face([p, q, tip], mat, stain=True)


def bites(m, centre, axis, r, up=Vector((0, 0, 1))):
    """Ślady kłów: dwa łuki małych, ciemnych nakłuć na wierzchu kończyny."""
    d = axis.normalized()
    n = (up - d * up.dot(d)).normalized()
    s = d.cross(n)
    for row, off in ((-0.028, 0.0), (0.028, 0.4)):
        for i in range(4):
            a = -0.9 + 0.45 * i + off * 0.3
            p = centre + d * (row + 0.010 * math.cos(a * 2.0)) + (n * math.cos(a) + s * math.sin(a)) * r
            m.blob(p, (0.0075, 0.0075, 0.0055), "flesh", lumps=0.2, sides=4, stacks=1, tint=(0.35, 0.2, 0.2))


def boot(m, ankle, shin_dir, toe_dir):
    back = shin_dir.normalized()
    t = Vector(toe_dir).normalized()
    m.tube([ankle - back * 0.16, ankle - back * 0.09, ankle - back * 0.01, ankle + back * 0.05],
           [0.055, 0.050, 0.044, 0.048], "leather", sides=12, squash=0.9, stain=True)
    heel = ankle + back * 0.05
    m.tube([heel - t * 0.02, heel + t * 0.05 + Vector((0, 0, -0.004)), heel + t * 0.115, heel + t * 0.165],
           [0.046, 0.049, 0.040, 0.022], "leather", sides=10, squash=0.75, stain=True)
    m.tube([heel - t * 0.035 + Vector((0, 0, -0.022)), heel + t * 0.17 + Vector((0, 0, -0.022))], [0.032, 0.026],
           "leather", sides=8, squash=0.35, tint=(0.55, 0.5, 0.45))
    for k in (-0.11, -0.05):  # rzemienie
        m.tube([ankle + back * (k - 0.008), ankle + back * (k + 0.008)], [0.056, 0.056], "leather", sides=12,
               squash=0.92, tint=(0.6, 0.55, 0.5))


def legs(m):
    # Lewa (+Y): podkurczona, kolano wyrzucone w bok, pięta pod pośladkiem.
    hip, knee, ankle = Vector((-0.20, 0.035, 0.090)), Vector((-0.14, 0.400, 0.070)), Vector((-0.50, 0.300, 0.052))
    mid = hip.lerp(knee, 0.5) + Vector((0, 0, 0.012))
    pts, rad = dense([hip, mid, knee, knee.lerp(ankle, 0.45) + Vector((0, 0, 0.012)), ankle],
                     [0.084, 0.070, 0.056, 0.054, 0.040])
    m.tube(pts, rad, "trousers", sides=10, squash=0.80, lumps=0.22, stain=True)
    boot(m, ankle, ankle - knee, (-0.55, 0.83, 0.0))
    # Prawa (-Y): wygięta nienaturalnie; udo obgryzione do kości, goleń skręcona, but zerwany.
    hip, knee = Vector((-0.21, -0.105, 0.088)), Vector((-0.62, -0.230, 0.062))
    axis = knee - hip
    a, b = hip + axis * 0.22, hip + axis * 0.80
    pts, rad = dense([hip, hip + axis * 0.12, a], [0.084, 0.082, 0.074])
    m.tube(pts, rad, "trousers", sides=10, squash=0.80, lumps=0.22, stain=True)
    frayed_end(m, a, axis, 0.072, "trousers")
    pts, rad = dense([b, knee, knee + axis.normalized() * 0.01], [0.052, 0.056, 0.052])
    m.tube(pts, rad, "trousers", sides=10, squash=0.80, lumps=0.22, stain=True)
    frayed_end(m, b, -axis, 0.050, "trousers")
    # Udo: kość z głowami, resztki mięśni po spodniej stronie i ścięgna.
    side = axis.normalized().cross(Vector((0, 0, 1))).normalized()
    low = Vector((0, 0, -0.030))
    bone = [a + axis * -0.04 + low * 0.3, hip + axis * 0.34, hip + axis * 0.52, hip + axis * 0.68, b + axis * 0.04]
    bone = [p + Vector((0, 0, 0.018)) for p in bone]
    m.tube(bone, [0.028, 0.019, 0.016, 0.019, 0.030], "bone", sides=9)
    meat = [p + low for p in bone]
    m.tube(meat, [0.062, 0.050, 0.030, 0.040, 0.048], "flesh", sides=12, squash=0.55, lumps=0.55,
           tint=(0.85, 0.7, 0.7))
    for s in (1.0, -1.0):
        strand = [a + side * s * 0.052, hip + axis * 0.45 + side * s * 0.040 + low * 0.4,
                  hip + axis * 0.62 + side * s * 0.026 + low * 0.2, b + side * s * 0.040]
        m.tube(strand, [0.022, 0.010, 0.006, 0.018], "flesh", sides=7, lumps=0.6)
    for _ in range(14):
        c = a.lerp(b, rng.random()) + side * rng.uniform(-0.055, 0.055) + Vector((0, 0, rng.uniform(-0.03, -0.01)))
        m.face([c, c + axis * 0.08 + side * rng.uniform(-0.02, 0.02), c + side * rng.uniform(-0.05, 0.05)
                + Vector((0, 0, -0.02))], rng.choice(("flesh", "trousers", "skin")), tint=(0.8, 0.55, 0.52))
    ankle = Vector((-0.90, -0.085, 0.048))
    pts, rad = dense([knee, knee.lerp(ankle, 0.5) + Vector((0, -0.035, 0.008)), ankle], [0.055, 0.048, 0.036])
    m.tube(pts, rad, "trousers", sides=10, squash=0.80, lumps=0.22, stain=True)
    bites(m, knee.lerp(ankle, 0.3) + Vector((0, -0.020, 0.0)), ankle - knee, 0.052)
    # Stopa w ciemnej onucy, pięta goła.
    d = Vector((-0.45, 0.89, 0.0)).normalized()
    m.tube([ankle, ankle + d * 0.05 + Vector((-0.02, 0, -0.006)), ankle + d * 0.12 + Vector((-0.02, 0, -0.012)),
            ankle + d * 0.175 + Vector((-0.02, 0, -0.016))], [0.036, 0.040, 0.034, 0.018], "trousers", sides=10,
           squash=0.7, tint=(0.6, 0.52, 0.45), stain=True)
    m.blob(ankle + Vector((-0.028, -0.010, -0.002)), (0.030, 0.028, 0.028), "skin", lumps=0.1, stain=True)
    # Zerwany but leży obok, na boku.
    lost_boot(m, Vector((-1.02, -0.47, 0.030)), Vector((0.3, -0.95, 0.0)).normalized())


def lost_boot(m, ankle, toe):
    """Zerwany but leży na boku: miękka cholewa złożona i zgnieciona, wylot rozchylony, ciemny w środku."""
    side = Vector((-toe.y, toe.x, 0.0))
    shaft = [ankle + side * 0.02, ankle + side * 0.08 - toe * 0.015, ankle + side * 0.13 - toe * 0.055,
             ankle + side * 0.19 - toe * 0.050]
    for i, p in enumerate(shaft):
        p.z = (0.040, 0.030, 0.020, 0.026)[i]
    m.tube(shaft, [0.050, 0.043, 0.050, 0.062], "leather", sides=10, squash=0.45, lumps=0.45, cap=False, stain=True)
    mouth = shaft[-1]
    m.blob(mouth - side * 0.012, (0.040, 0.040, 0.016), "leather", lumps=0.3, tint=(0.14, 0.09, 0.07))
    m.tube([ankle - toe * 0.035, ankle + toe * 0.040, ankle + toe * 0.110, ankle + toe * 0.170 + Vector((0, 0, 0.012))],
           [0.040, 0.048, 0.042, 0.018], "leather", sides=10, squash=0.62, lumps=0.2, stain=True)
    under = side * -0.030 + Vector((0, 0, -0.008))
    m.tube([ankle - toe * 0.045 + under, ankle + toe * 0.175 + under], [0.024, 0.018], "leather", sides=6,
           squash=0.9, tint=(0.45, 0.38, 0.30))
    m.blob(ankle - toe * 0.035 + under * 1.3, (0.026, 0.026, 0.024), "leather", lumps=0.15, tint=(0.35, 0.28, 0.22))


def finger(m, joints, r, tint=(0.92, 0.89, 0.85)):
    j = [Vector(p) for p in joints]
    pts = [j[0], j[0].lerp(j[1], 0.5), j[1], j[1].lerp(j[2], 0.5), j[2], j[2].lerp(j[3], 0.6), j[3]]
    k = [1.15, 0.92, 1.08, 0.85, 0.98, 0.80, 0.55]
    m.tube(pts, [r * x for x in k], "skin", sides=6, tint=tint, stain=True, ground=False)
    d = (j[3] - j[2]).normalized()
    m.blob(j[3] - d * 0.008 + Vector((0, 0, 0.0035)), (0.006, 0.0048, 0.0028), "skin", lumps=0.0, sides=6, stacks=2,
           tint=(0.30, 0.2, 0.18), ground=False)


def clawing_hand(m, wrist, ahead):
    """Dłoń wbita w ziemię: kłykcie wysoko, opuszki pod powierzchnią."""
    d = Vector(ahead).normalized()
    s = Vector((-d.y, d.x, 0.0))
    z = Vector((0, 0, 1))
    m.tube([wrist - d * 0.02, wrist + d * 0.028 + z * 0.012, wrist + d * 0.072 + z * 0.016],
           [0.024, 0.038, 0.037], "skin", sides=9, squash=0.48, stain=True, ground=False, tint=(0.92, 0.89, 0.85))
    for i in range(4):
        off = s * (i - 1.5) * 0.020
        base = wrist + d * (0.074 - 0.006 * abs(i - 1.3)) + off + z * 0.014
        p1 = base + d * 0.034 + off * 0.30 + z * 0.014
        p2 = p1 + d * 0.026 + off * 0.16 - z * 0.026
        p3 = Vector((p2.x + d.x * 0.008, p2.y + d.y * 0.008, -0.004))
        finger(m, [base, p1, p2, p3], 0.0108 if i != 3 else 0.0095)
    t = -s
    base = wrist + d * 0.022 + t * 0.030
    finger(m, [base, base + d * 0.030 + t * 0.028 + z * 0.006, base + d * 0.056 + t * 0.038 - z * 0.014,
               Vector((base.x + d.x * 0.070, base.y + d.y * 0.070, -0.002))], 0.0128)


def open_hand(m, wrist, ahead):
    """Dłoń wierzchem do ziemi, palce półotwarte (na niej leży figurka)."""
    d = Vector(ahead).normalized()
    s = Vector((-d.y, d.x, 0.0))
    z = Vector((0, 0, 1))
    m.tube([wrist - d * 0.015, wrist + d * 0.035, wrist + d * 0.075], [0.023, 0.038, 0.036], "skin", sides=9,
           squash=0.42, stain=True, ground=False, tint=(0.92, 0.88, 0.84))
    for i in range(4):
        off = s * (i - 1.5) * 0.019
        base = wrist + d * 0.072 + off + z * 0.001
        p1 = base + d * 0.036 + off * 0.18 + z * 0.010
        p2 = p1 + d * 0.022 + z * (0.018 + 0.004 * i)
        finger(m, [base, p1, p2, p2 - d * 0.004 + z * 0.016], 0.0100)
    base = wrist + d * 0.018 + s * 0.030
    finger(m, [base, base + d * 0.030 + s * 0.026 + z * 0.006, base + d * 0.055 + s * 0.028 + z * 0.020,
               base + d * 0.068 + s * 0.020 + z * 0.030], 0.0122)


def arms(m):
    # Prawa: wyciągnięta przed siebie, z rozdartym rękawem na przedramieniu.
    sh, el = Vector((0.40, -0.145, 0.108)), Vector((0.66, -0.285, 0.052))
    wr = Vector((0.905, -0.235, 0.030))
    pts, rad = dense([sh, sh.lerp(el, 0.5) + Vector((0, -0.025, 0.012)), el, el.lerp(wr, 0.55) + Vector((0, 0, 0.016)),
                      wr], [0.070, 0.054, 0.045, 0.038, 0.027])
    m.tube(pts, rad, "wool", sides=12, squash=0.88, lumps=0.12, stain=True)
    frayed_end(m, wr - (wr - el) * 0.10, wr - el, 0.031, "wool", 7)
    clawing_hand(m, wr, wr - el)
    # Lewa: wykręcona pod bok, przedramię poszarpane, dłoń otwarta.
    sh, el, wr = Vector((0.39, 0.215, 0.090)), Vector((0.36, 0.460, 0.045)), Vector((0.60, 0.390, 0.030))
    pts, rad = dense([sh, sh.lerp(el, 0.5) + Vector((0, 0, 0.018)), el], [0.068, 0.052, 0.044])
    m.tube(pts, rad, "wool", sides=12, squash=0.88, lumps=0.12, stain=True)
    frayed_end(m, el, wr - el, 0.042, "wool")
    axis = wr - el
    fore = [el, el + axis * 0.3, el + axis * 0.55, el + axis * 0.8, wr]
    m.tube(fore, [0.037, 0.034, 0.022, 0.025, 0.022], "skin", sides=12, squash=0.85, lumps=0.2, stain=True)
    wound = [el + axis * k + Vector((0, 0, 0.012)) for k in (0.25, 0.42, 0.56, 0.72, 0.86)]
    m.tube(wound, [0.010, 0.025, 0.023, 0.020, 0.006], "flesh", sides=9, squash=0.6, lumps=0.8)
    m.tube([el + axis * 0.38 + Vector((0, 0, 0.026)), el + axis * 0.66 + Vector((0, 0, 0.026))], [0.008, 0.007],
           "bone", sides=7)
    bites(m, el + axis * 0.14, axis, 0.036)
    open_hand(m, wr, axis)
    keepsake(m, wr + axis.normalized() * 0.055)


def keepsake(m, palm):
    """Drewniany konik na zerwanym rzemyku."""
    d = Vector((0.6, -0.8, 0.0)).normalized()
    c = palm + Vector((0.004, -0.004, 0.028))
    wood = (1.0, 0.92, 0.78)
    m.tube([c - d * 0.030, c, c + d * 0.026], [0.012, 0.014, 0.011], "wood", sides=8, tint=wood, ground=False)
    m.tube([c + d * 0.022, c + d * 0.040 + Vector((0, 0, 0.026))], [0.009, 0.007], "wood", sides=7, tint=wood)
    m.tube([c + d * 0.038 + Vector((0, 0, 0.028)), c + d * 0.062 + Vector((0, 0, 0.022))], [0.008, 0.005], "wood",
           sides=7, tint=wood)
    for k, lean in ((-0.022, -0.010), (-0.014, 0.0), (0.014, 0.0), (0.022, 0.010)):
        m.tube([c + d * k, c + d * (k + lean) + Vector((0, 0, -0.026))], [0.0048, 0.0042], "wood", sides=5, tint=wood)
    cord = spline([c + d * 0.03 + Vector((0, 0, 0.016)), palm + Vector((0.05, 0.02, 0.022)),
                   palm + Vector((0.10, 0.03, -0.022)), palm + Vector((0.09, 0.12, -0.026)),
                   palm + Vector((0.17, 0.14, -0.026))], 5)
    m.tube(cord, [0.0038] * len(cord), "leather", sides=4, tint=(0.75, 0.6, 0.45))


# --- głowa -------------------------------------------------------------------------------------------

# z (w układzie postaci stojącej), połowa szerokości, połowa głębokości, przesunięcie
HEAD_T = [(1.578, 0.030, 0.034, -0.052), (1.598, 0.058, 0.068, -0.028), (1.628, 0.071, 0.087, -0.014),
          (1.663, 0.077, 0.096, -0.006), (1.700, 0.079, 0.099, -0.003), (1.737, 0.080, 0.100, 0.000),
          (1.775, 0.073, 0.092, 0.003), (1.806, 0.055, 0.070, 0.005), (1.826, 0.022, 0.028, 0.005)]
ROWS = [1.578, 1.590, 1.598, 1.606, 1.6125, 1.617, 1.621, 1.625, 1.629, 1.633, 1.638, 1.645, 1.652, 1.660, 1.668,
        1.678, 1.686, 1.693, 1.697, 1.701, 1.705, 1.710, 1.716, 1.724, 1.737, 1.752, 1.770, 1.790, 1.808, 1.826]


def head_at(z):
    for a, b in zip(HEAD_T, HEAD_T[1:]):
        if z <= b[0]:
            k = max(0.0, (z - a[0]) / (b[0] - a[0]))
            return [p + (q - p) * k for p, q in zip(a[1:], b[1:])]
    return list(HEAD_T[-1][1:])


def bump(d, w):
    return math.exp(-(d / w) ** 2)


def relief(x, z):
    ax = abs(x)
    d = 0.0065 * bump(z - 1.717, 0.0075) * smooth((0.062 - ax) / 0.02)          # brwi
    d -= 0.009 * bump(ax - 0.033, 0.015) * bump(z - 1.700, 0.0095)              # oczodoły
    d += 0.0060 * bump(ax - 0.033, 0.010) * bump(z - 1.699, 0.0058)             # gałka i powieki
    k = smooth((1.708 - z) / 0.048)
    d += (0.004 + 0.022 * k ** 1.4) * smooth((z - 1.648) / 0.009) * smooth((1.714 - z) / 0.01) * bump(x, 0.007 + 0.005 * k)
    d += 0.006 * bump(ax - 0.012, 0.0055) * bump(z - 1.657, 0.006)              # skrzydełka nosa
    d += 0.0065 * bump(ax - 0.052, 0.016) * bump(z - 1.677, 0.013)              # kości policzkowe
    d -= 0.006 * bump(ax - 0.044, 0.015) * bump(z - 1.640, 0.016)               # zapadnięte policzki
    d += 0.0050 * bump(x, 0.018) * bump(z - 1.6330, 0.0036)                     # warga górna
    d += 0.0046 * bump(x, 0.016) * bump(z - 1.6125, 0.0040)                     # warga dolna
    d -= 0.017 * bump(x, 0.0155) * bump(z - 1.6228, 0.0062)                     # otwarte usta
    d += 0.0070 * bump(x, 0.022) * bump(z - 1.598, 0.010)                       # broda
    return d


def head_frame():
    """Przekształcenie z głowy stojącej (przód -Y, góra +Z) do leżącej bokiem: czubek w +X, twarz ku +Y i w górę."""
    up = Vector((0.93, 0.36, 0.05)).normalized()
    front = Vector((-0.20, 0.55, 0.80))
    front = (front - up * front.dot(up)).normalized()
    back = -front
    side = back.cross(up).normalized()
    rot = Matrix((side, back, up)).transposed()
    centre = Vector((0.665, 0.085, 0.100))
    return lambda p: centre + rot @ (Vector(p) - Vector((0.0, -0.005, 1.690)))


def head(m):
    to_world = head_frame()
    half = [0.0, 0.07, 0.14, 0.21, 0.28, 0.36, 0.45, 0.55, 0.68, 0.84, 1.05, 1.30, 1.62, 2.00, 2.45, math.pi]
    angles = [-a for a in reversed(half[1:])] + half[:-1]
    rings = []
    for z in ROWS:
        rx, ry, cy = head_at(z)
        ring = []
        for a in angles:
            s, c = math.sin(a), math.cos(a)
            p = Vector((rx * math.copysign(abs(s) ** 0.92, s), cy - ry * math.copysign(abs(c) ** 0.92, c), z))
            if c > 0.25:
                p.y -= relief(p.x, p.z) * smooth((c - 0.25) / 0.35)
            ring.append(p)
        rings.append(ring)
    n = len(angles)
    for i in range(len(rings) - 1):
        for j in range(n):
            k = (j + 1) % n
            quad = [rings[i][j], rings[i][k], rings[i + 1][k], rings[i + 1][j]]
            mid = sum(quad, Vector()) / 4.0
            front = math.cos((angles[j] + angles[j] + (angles[k] - angles[j]) % math.tau) / 2) > 0.3
            hair = (mid.z > 1.768 and not (front and mid.z < 1.79)) or (mid.y > 0.015 and mid.z > 1.64) \
                or (not front and mid.z > 1.705)
            world = [to_world(p) for p in quad]
            if hair:
                m.face(world, "hair", [(p.x * 6.0 + p.y * 2.0, p.z * 6.0 - p.y * 6.0) for p in quad], tint=(0.9, 0.86, 0.84))
            elif front:
                m.face(world, "face", [(p.x / 0.26 + 0.5, (p.z - 1.57) / 0.26) for p in quad],
                       tint=(1.0, 1.0, 1.0), ground=False)
            else:
                m.face(world, "skin", tint=(0.95, 0.93, 0.92), stain=True)
    for s in (1.0, -1.0):  # uszy
        base = Vector((s * 0.078, 0.008, 1.686))
        m.tube([to_world(base + Vector((0, -0.006, -0.022))), to_world(base + Vector((s * 0.010, -0.004, 0.012))),
                to_world(base + Vector((s * 0.008, 0.012, 0.014))), to_world(base + Vector((0, 0.008, -0.016)))],
               [0.006, 0.008, 0.008, 0.005], "skin", sides=6)
    # Szyja.
    m.tube([Vector((0.50, 0.040, 0.098)), Vector((0.56, 0.060, 0.096)), to_world((0.0, 0.006, 1.625))],
           [0.052, 0.046, 0.046], "skin", sides=12, stain=True)
    locks(m, to_world)
    hood(m, to_world)


def locks(m, to_world):
    """Zmierzwione kosmyki: cienkie, różnej długości, zaczynają się nad linią włosów i opadają na czoło i skroń."""
    def skull(a, z, grow):
        rx, ry, cy = head_at(min(z, 1.822))
        p = Vector(((rx + grow) * math.sin(a), cy - (ry + grow) * math.cos(a), z))
        if math.cos(a) > 0.25:
            p.y -= max(0.0, relief(p.x, p.z)) * smooth((math.cos(a) - 0.25) / 0.35)
        return p
    for i in range(30):
        a = -1.8 + 3.6 * (i + rng.uniform(-0.45, 0.45)) / 29.0
        z0 = rng.uniform(1.775, 1.812)
        z1 = rng.uniform(1.728, 1.768) - 0.03 * smooth((abs(a) - 0.7) / 0.8)
        sweep = 0.55 + rng.uniform(-0.25, 0.35)  # przyklejone do czoła, w jedną stronę
        pts = [skull(a, z0, 0.004), skull(a + sweep * 0.4, (z0 + z1) / 2 + 0.006, 0.006), skull(a + sweep, z1, 0.003)]
        w = rng.uniform(0.0025, 0.0045)
        if i % 5 == 2:
            continue  # nierówne przerwy (i budżet trójkątów)
        m.tube([to_world(p) for p in pts], [w, 0.0025, 0.0004], "hair", sides=3,
               cap=False, tint=(0.65, 0.6, 0.58), ground=False)


def hood(m, to_world):
    """Kaptur zsunięty z czoła: okrywa potylicę, fałduje się i leży na ziemi za głową."""
    rows = []
    cols = 22
    for i in range(10):
        u = i / 9.0
        z = 1.575 + 0.285 * u
        rx, ry, cy = head_at(min(z, 1.80))
        grow = 0.022 + 0.014 * math.sin(math.pi * u)
        shrink = 1.0 - 0.85 * smooth((z - 1.80) / 0.065)
        a0 = 1.25 + 0.45 * u + 0.18 * nz((u, 0, 0), 5.0)  # krawędź otworu cofnięta za skroń
        row = []
        for j in range(cols + 1):
            a = a0 + (math.tau - 2.0 * a0) * j / cols
            fold = 1.0 + 0.13 * math.sin(a * 7.0 + u * 6.0) * (0.4 + u) + 0.12 * nz((u * 2, a, 0), 3.0)
            p = Vector(((rx + grow) * shrink * fold * math.sin(a), cy - (ry + grow) * shrink * fold * math.cos(a)
                        + 0.030 * smooth((u - 0.5) * 2.0), z))
            row.append(to_world(p))
        rows.append(row)
    m.grid(rows, "wool", closed=False, stain=True)
    edge = [r[0] for r in rows] + [r[-1] for r in reversed(rows)]
    m.tube(edge, [0.011] * len(edge), "wool", sides=6, squash=0.7, tint=(0.62, 0.62, 0.60), stain=True)
    # Kołnierz kaptura na barkach.
    ruff = [on_torso(0.50 + 0.025 * math.cos(a * 3.0), a, 1.30) for a in (-2.2 + 4.4 * j / 16 for j in range(17))]
    m.tube(ruff, [0.020 + 0.012 * abs(math.sin(j * 1.3)) for j in range(17)], "wool", sides=8, squash=0.7,
           lumps=0.35, stain=True)


# --- kurtka i rzeczy ---------------------------------------------------------------------------------

def coat_flaps(m):
    """Rozdarte poły: pofałdowane płaty od boków tułowia na trawę i pasy wciągnięte w ranę."""
    for s, reach0, x0, x1 in ((1.0, 0.11, 0.20, 0.45), (-1.0, 0.20, -0.02, 0.45)):
        rows = [[] for _ in range(6)]
        cols = 16
        for i in range(cols + 1):
            x = x0 + (x1 - x0) * i / cols
            lo, hi = wound_range(x)
            start = on_torso(x, (hi + 0.5) if s > 0 else (lo - 0.55), 1.09)
            side = on_torso(x, s * 1.75 + 0.15, 1.08)
            reach = reach0 * (0.45 + math.sin(math.pi * (0.1 + 0.8 * i / cols))) + 0.08 * nz((x, s, 0), 21.0)
            if i % 2:
                reach *= 0.55 + 0.3 * abs(nz((x, s, 1), 40.0))  # zęby rozdarcia
            end = Vector((x + 0.05 * nz((x, s, 2), 31.0), side.y + s * reach, 0.012))
            pts = [start, side, side.lerp(end, 0.25), side.lerp(end, 0.5), side.lerp(end, 0.75), end]
            for k, p in enumerate(pts):
                if k > 1:  # fałdy sukna
                    p.z = max(0.010, p.z * (1.0 - (k - 1) / 4.0) + 0.012
                              + 0.030 * max(0.0, math.sin(x * 62.0 + k * 1.7 + s)) * (1.0 - (k - 2) / 4.0))
                rows[k].append(p)
        m.grid(rows, "wool", closed=False, stain=True, tint=(0.55, 0.50, 0.48))
    # Pasy sukna wciągnięte w ranę.
    for x, e, depth, turn in ((0.02, 0, 0.55, 0.06), (0.13, 1, 0.62, -0.05), (0.24, 0, 0.50, 0.08),
                              (0.33, 1, 0.72, -0.07), (0.39, 0, 0.66, -0.05)):
        lo, hi = wound_range(x)
        a = hi if e else lo
        inward = -1.0 if e else 1.0
        rows = []
        for j, (t, k) in enumerate(((-0.15, 1.10), (0.0, 1.07), (0.18, 0.82), (0.34, depth), (0.48, depth - 0.05))):
            w = 0.030 * (1.0 - 0.17 * j)
            ang = a + inward * t * (hi - lo)
            rows.append([on_torso(x + turn * j / 4 - w, ang, k), on_torso(x + turn * j / 4, ang, k + 0.04),
                         on_torso(x + turn * j / 4 + w, ang, k)])
        m.grid(rows, "wool", closed=False, tint=(0.62, 0.30, 0.28))


def arrow(m, a, b, fletched, tip, splintered):
    a, b = Vector(a), Vector(b)
    d = (b - a).normalized()
    s = Vector((-d.y, d.x, 0.0)).normalized()
    m.tube([a, b], [0.0085] * 2, "wood", sides=5)
    if splintered:
        for _ in range(4):
            end = b + d * rng.uniform(0.015, 0.05) + s * rng.uniform(-0.014, 0.014) + Vector((0, 0, rng.uniform(0, 0.012)))
            m.tube([b - d * 0.008, end], [0.005, 0.0004], "bone", sides=4, tint=(0.9, 0.75, 0.55))
    if fletched:
        for side in (s, -s, Vector((0, 0, 1))):
            m.face([a + d * 0.012, a + d * 0.030 + side * 0.034, a + d * 0.095 + side * 0.028, a + d * 0.125], "bone",
                   tint=(0.78, 0.76, 0.72))
    if tip:
        for q in (s * 0.016, -s * 0.016):
            m.face([b, b + d * 0.010 + q, b + d * 0.062], "leather", tint=(0.6, 0.66, 0.8))


def gear(m):
    for a, b, fl, tip, sp in (
            ((0.56, -0.50, 0.012), (0.80, -0.58, 0.012), True, False, True),
            ((0.88, -0.52, 0.010), (1.03, -0.61, 0.010), False, True, True),
            ((-0.36, -0.46, 0.012), (-0.08, -0.55, 0.012), True, True, False),
            ((-0.62, 0.52, 0.010), (-0.42, 0.64, 0.010), True, False, True),
            ((0.92, 0.10, 0.012), (1.16, 0.20, 0.012), True, True, False),
            ((-0.25, -0.62, 0.010), (-0.45, -0.77, 0.010), True, True, False),
            ((0.34, -0.66, 0.010), (0.10, -0.60, 0.010), True, True, False)):
        arrow(m, a, b, fl, tip, sp)
    # Łuk pęknięty w połowie.
    upper = spline([(0.10, -0.42, 0.018), (-0.08, -0.36, 0.020), (-0.27, -0.33, 0.020), (-0.46, -0.37, 0.018),
                    (-0.58, -0.47, 0.016)], 4)
    lower = spline([(0.19, -0.46, 0.018), (0.34, -0.42, 0.020), (0.52, -0.33, 0.018), (0.68, -0.36, 0.016)], 4)
    for limb in (upper, lower):
        radii = [0.022 - 0.013 * i / (len(limb) - 1) for i in range(len(limb))]
        m.tube(limb, radii, "wood", sides=8, squash=0.65, tint=(0.95, 0.85, 0.7))
    for root, d in (((0.10, -0.42, 0.018), Vector((1.0, -0.35, 0))), ((0.19, -0.46, 0.018), Vector((-1.0, 0.5, 0)))):
        for _ in range(5):
            r = Vector(root)
            end = r + d.normalized() * rng.uniform(0.02, 0.07) + Vector((0, rng.uniform(-0.025, 0.025), rng.uniform(0, 0.016)))
            m.tube([r, end], [0.007, 0.0005], "bone", sides=4, tint=(0.92, 0.75, 0.52))
    cord = spline([(-0.58, -0.47, 0.016), (-0.45, -0.55, 0.008), (-0.22, -0.48, 0.008), (-0.05, -0.56, 0.008),
                   (0.04, -0.72, 0.008)], 4)
    m.tube(cord, [0.0028] * len(cord), "bone", sides=4)
    # Kołczan z urwanym pasem.
    q = [(-0.52, -0.64, 0.055), (-0.74, -0.70, 0.052), (-0.96, -0.77, 0.048)]
    m.tube(q, [0.060, 0.054, 0.042], "leather", sides=12, squash=0.85, stain=True)
    for k in (-0.02, 0.016):
        arrow(m, (-0.34, -0.60 + k, 0.050 + k), (-0.54, -0.645 + k * 0.6, 0.055), True, False, False)
    strap = spline([(-0.60, -0.62, 0.060), (-0.52, -0.52, 0.012), (-0.62, -0.42, 0.010), (-0.52, -0.33, 0.008)], 4)
    m.tube(strap, [0.012] * len(strap), "leather", sides=4, squash=0.3)
    # Strzępy kurtki i spodni wokół.
    for i in range(34):
        a, d = rng.uniform(0.0, math.tau), rng.uniform(0.30, 1.05)
        cx, cy = 0.05 + math.cos(a) * d * 1.1, 0.02 + math.sin(a) * d * 0.75
        yaw, ln, wd = rng.uniform(0.0, math.tau), rng.uniform(0.025, 0.10), rng.uniform(0.012, 0.038)
        u, v = Vector((math.cos(yaw), math.sin(yaw), 0)), Vector((-math.sin(yaw), math.cos(yaw), 0))
        c = Vector((cx, cy, 0.012))
        m.face([c - u * ln, c - v * wd * rng.uniform(0.3, 1.0) + Vector((0, 0, 0.012)), c + u * ln * rng.uniform(0.5, 1.0),
                c + v * wd], "wool" if i % 3 else "trousers", tint=(0.55, 0.52, 0.50), stain=True)


# --- ziemia: kałuża i ślady --------------------------------------------------------------------------

def flat(m, mat, centre, ux, uy, z, nx=8, ny=8, uv=((0, 0), (1, 1)), tint=None, bend=None):
    """Płaski prostokąt (podzielony, żeby dało się go dopasować); ux, uy: półwektory w płaszczyźnie."""
    c, ux, uy = Vector((centre[0], centre[1], z)), Vector((ux[0], ux[1], 0)), Vector((uy[0], uy[1], 0))
    (u0, v0), (u1, v1) = uv

    def at(i, j):
        p = c + ux * (2 * i / nx - 1) + uy * (2 * j / ny - 1)
        if bend:
            p += bend(i / nx)
        return p, (u0 + (u1 - u0) * i / nx, v0 + (v1 - v0) * j / ny)

    for i in range(nx):
        for j in range(ny):
            q = [at(i, j), at(i + 1, j), at(i + 1, j + 1), at(i, j + 1)]
            base = len(m.v)
            m.v += [p for p, _ in q]
            col = tint or WHITE
            m.f.append((list(range(base, base + 4)), mat, [t for _, t in q], [col] * 4))


def pool(m):
    flat(m, "pool", (0.09, 0.14), (1.05, 0.12), (-0.09, 0.82), 0.008, 10, 9)
    flat(m, "pool", (-0.46, -0.16), (0.42, -0.06), (0.05, 0.36), 0.007, 4, 4)   # pod udem
    flat(m, "pool", (0.70, 0.20), (0.30, 0.10), (-0.08, 0.24), 0.0075, 3, 3)    # pod głową


def tracks(m):
    wave = lambda k: Vector((0.0, 0.13 * math.sin(k * 5.0) * (1.0 - k), 0.0))
    # Smuga ciągnięcia: od ok. 3 m za nogami aż pod biodra (U rośnie w stronę ciała).
    flat(m, "trail", (-1.80, -0.02), (1.60, 0.10), (-0.03, 0.40), 0.011, 24, 2, bend=wave)
    flat(m, "trail", (-1.60, 0.36), (1.10, -0.06), (0.01, 0.16), 0.012, 14, 1, ((0.15, 0.2), (1, 0.8)), bend=wave)
    # Bruzdy od palców: za wyciągniętą dłonią i ślad drugiej ręki.
    for k in range(4):
        flat(m, "trail", (0.80, -0.262 + 0.022 * k + 0.004 * (k % 2)), (0.17, 0.008 * k), (0.0, 0.011), 0.013, 4, 1,
             ((0.25, 0.3), (1.0, 0.7)), tint=(0.85, 0.75, 0.65))
    # Odciski łap: wataha odchodzi w +Y; pierwsze mocne, dalej coraz słabsze.
    for path, start in (([(0.25, 0.80), (0.22, 1.05), (0.34, 1.30), (0.28, 1.55), (0.42, 1.80), (0.36, 2.06),
                          (0.50, 2.32), (0.46, 2.60), (0.58, 2.88)], 0),
                        ([(-0.62, 0.58), (-0.74, 0.86), (-0.66, 1.14), (-0.80, 1.42), (-0.76, 1.72),
                          (-0.90, 2.02)], 1),
                        ([(0.88, 0.50), (1.06, 0.72), (1.10, 1.00), (1.28, 1.22)], 2)):
        for i, (x, y) in enumerate(path):
            nx_, ny_ = path[min(i + 1, len(path) - 1)]
            px_, py_ = path[max(i - 1, 0)]
            d = Vector((nx_ - px_, ny_ - py_, 0)).normalized()
            s = Vector((d.y, -d.x, 0))
            side = 0.055 if (i + start) % 2 else -0.055
            size = 0.078 - 0.0028 * i
            flat(m, "paw", (x + s.x * side, y + s.y * side), (s.x * size, s.y * size), (d.x * size, d.y * size),
                 0.012 + 0.0002 * (i % 3), 1, 1)


def collision():
    """Niska bryła o łagodnych bokach (ok. 30°): da się po niej przejść, nie blokuje walki."""
    base = [(-0.85, -0.30, 0.0), (0.80, -0.30, 0.0), (0.80, 0.30, 0.0), (-0.85, 0.30, 0.0)]
    top = [(-0.62, -0.09, 0.12), (0.58, -0.09, 0.12), (0.58, 0.09, 0.12), (-0.62, 0.09, 0.12)]
    faces = [(3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    me = bpy.data.meshes.new("Kolizja")
    me.from_pydata(base + top, [], faces)
    ob = bpy.data.objects.new("Kolizja-convcolonly", me)
    bpy.context.scene.collection.objects.link(ob)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    mats = {
        "wool": material("wool", "remains_wool", 0.93, "remains_wool_n"),
        "trousers": material("trousers", "remains_trousers", 0.93, "remains_trousers_n"),
        "leather": material("leather", "remains_leather", 0.7, "remains_leather_n"),
        "flesh": material("flesh", "remains_flesh", 0.4, "remains_flesh_n", "remains_flesh_r"),
        "viscera": material("viscera", "remains_viscera", 0.22, "remains_viscera_n", "remains_viscera_r"),
        "fat": material("fat", "remains_fat", 0.45, "remains_fat_n"),
        "bone": material("bone", "remains_bone", 0.55, "remains_bone_n"),
        "wood": material("wood", "remains_wood", 0.75),
        "hair": material("hair", "remains_hair", 0.8, "remains_hair_n", strength=0.5),
        "skin": material("skin", "remains_skin", 0.68),
        "face": material("face", "remains_face", 0.62),
        "pool": material("pool", "remains_pool", 0.5, rough_tex="remains_pool_r", clip=True, spec=0.18),
        "trail": material("trail", "remains_trail", 0.75, clip=True, spec=0.15),
        "paw": material("paw", "remains_paw", 0.55, clip=True, spec=0.15),
    }
    w = on_torso
    SPILLS.extend([(w(0.02, 0.6), 0.22), (w(0.16, 0.9), 0.27), (w(0.30, 0.6), 0.26), (w(0.40, 0.0), 0.16),
                   (Vector((-0.42, -0.17, 0.07)), 0.27), (Vector((0.46, 0.43, 0.04)), 0.17),
                   (Vector((0.68, 0.16, 0.06)), 0.07), (Vector((-0.10, 0.30, 0.05)), 0.19),
                   (Vector((-0.76, -0.19, 0.05)), 0.09), (Vector((0.91, -0.23, 0.04)), 0.08),
                   (Vector((0.60, -0.27, 0.05)), 0.09)])
    body = Mesh()
    torso(body)
    viscera(body)
    legs(body)
    arms(body)
    head(body)
    coat_flaps(body)
    gear(body)
    ob = body.to_object("Szczatki", mats)
    blood, marks = Mesh(), Mesh()
    pool(blood)
    tracks(marks)
    for o in (ob, blood.to_object("Plama", mats), marks.to_object("Slady", mats)):
        print("TRIS %s %d" % (o.name, sum(len(p.vertices) - 2 for p in o.data.polygons)))
    collision()
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=OUT, export_format="GLB", export_animations=False, export_yup=True,
                              export_vertex_color="MATERIAL", export_tangents=True)


if __name__ == "__main__":
    main()
