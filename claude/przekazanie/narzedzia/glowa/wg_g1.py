"""Głowa i kaptur wężoluda (wg rysunku użytkownika): gadzia czaszka z tępym pyskiem, osobna żuchwa, łuki brwiowe,
oczy z powiekami, wypukłe tarcze i szeroki kaptur kobry z żebrami. Wszystko liczone od zera w układzie źródła
(przód +X, lewo +Y, góra +Z), wywoływane z generate_wezoludz.py zamiast części HEAD i HOOD pliku użytkownika.

Wagi: czaszka, zęby górne i oczy na Head; żuchwa i zęby dolne na Jaw (przy zawiasie mieszane z Head); język na
Tongue. Kaptur dostaje wagi z wysokości (generate_wezoludz.weights). Atrybut "kant": tarcze 1 na brzegu, 0 w środku;
kaptur v (0 przy głowie, 1 na brzegu), dodatnie od przodu, ujemne z tyłu.
"""
import math

import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

FY = -0.03                      # środek twarzy w osi y
EYE_C = (0.56, 0.335, 1.47)     # środek oka (x, odległość od środka, wysokość)
EYE_DIR = 36.0                  # skierowanie oka w bok (stopnie)
EYE_HW, EYE_HH = 0.12, 0.052
TOP = 2.298                     # najwyższy punkt (brzeg kaptura): wysokość modelu bez zmian

# przekroje czaszki z pyskiem: x, pół szerokości, wierzch, linia paszczy
SKULL = [(-0.42, 0.20, 1.86, 1.12), (-0.30, 0.42, 2.09, 1.02), (-0.12, 0.54, 2.20, 0.99), (0.08, 0.58, 2.21, 1.00),
         (0.26, 0.58, 2.13, 1.04), (0.40, 0.57, 1.99, 0.97), (0.53, 0.52, 1.84, 0.93), (0.66, 0.41, 1.60, 0.91),
         (0.78, 0.33, 1.45, 0.905), (0.90, 0.29, 1.35, 0.90), (1.01, 0.265, 1.28, 0.905), (1.09, 0.23, 1.20, 0.92),
         (1.14, 0.15, 1.10, 0.96)]
# przekroje żuchwy: x, pół szerokości, linia paszczy, spód
JAW = [(-0.04, 0.34, 1.10, 0.80), (0.12, 0.50, 1.05, 0.66), (0.30, 0.545, 0.96, 0.57), (0.45, 0.50, 0.885, 0.545),
       (0.60, 0.42, 0.845, 0.55), (0.75, 0.33, 0.825, 0.575), (0.88, 0.27, 0.82, 0.605), (0.98, 0.235, 0.82, 0.645),
       (1.05, 0.18, 0.825, 0.70), (1.09, 0.09, 0.825, 0.76)]
# połowa przekroju: (udział pół szerokości, wysokość 0..1, czy wnętrze paszczy)
SKULL_RING = [(0.0, 0.085, True), (0.42, 0.07, True), (0.76, 0.035, True), (0.93, 0.0, False), (1.0, 0.055, False),
              (1.005, 0.125, False), (1.0, 0.20, False), (0.99, 0.285, False), (0.975, 0.37, False), (0.955, 0.455, False),
              (0.93, 0.54, False), (0.895, 0.625, False), (0.845, 0.71, False), (0.775, 0.79, False), (0.685, 0.86, False),
              (0.55, 0.925, False), (0.36, 0.975, False), (0.18, 0.995, False), (0.0, 1.0, False)]
JAW_RING = [(0.0, 0.83, True), (0.45, 0.87, True), (0.78, 0.95, True), (0.93, 1.0, False), (1.0, 0.91, False),
            (1.0, 0.72, False), (0.95, 0.50, False), (0.83, 0.28, False), (0.63, 0.12, False), (0.35, 0.03, False), (0.0, 0.0, False)]
# kaptur, połowa: (odległość od środka, wysokość, x) przy głowie i na brzegu, od czubka do barków
HOOD_A = [(0.00, 2.19, -0.16), (0.32, 2.17, -0.10), (0.48, 1.98, -0.04), (0.53, 1.70, 0.02), (0.53, 1.36, 0.00),
          (0.46, 1.05, -0.08), (0.34, 0.80, -0.12), (0.29, 0.50, -0.10), (0.30, 0.22, -0.10), (0.33, -0.02, -0.12)]
HOOD_B = [(0.00, TOP, -0.22), (0.55, TOP - 0.02, -0.12), (0.93, 2.13, 0.00), (1.14, 1.78, 0.07), (1.16, 1.40, 0.09),
          (1.04, 1.02, 0.08), (0.83, 0.66, 0.03), (0.66, 0.40, -0.01), (0.60, 0.16, -0.05), (0.47, -0.02, -0.10)]
RIB = 0.25                      # odstęp żeber kaptura


def _smooth(t, a, b):
    t = min(1.0, max(0.0, (t - a) / (b - a)))
    return t * t * (3 - 2 * t)


def _catmull(pts, t):
    """Punkt krzywej przez `pts` (równe odstępy parametru), t w 0..len-1."""
    n = len(pts)
    i = min(int(t), n - 2)
    f = t - i
    p0, p1, p2, p3 = (np.array(pts[min(max(k, 0), n - 1)], float) for k in (i - 1, i, i + 1, i + 2))
    return 0.5 * (2 * p1 + (p2 - p0) * f + (2 * p0 - 5 * p1 + 4 * p2 - p3) * f * f + (3 * p1 - p0 - 3 * p2 + p3) * f ** 3)


def _seg_dist(p, a, b):
    a, b = Vector(a), Vector(b)
    d = b - a
    t = min(1.0, max(0.0, (p - a).dot(d) / d.length_squared))
    return (p - a - d * t).length


class Mesh:
    """Zbieracz wierzchołków i ścian jednej części: wagi kości, atrybut "kant", materiał i UV paszczy."""

    def __init__(self):
        self.v, self.w, self.k = [], [], []
        self.f, self.mat, self.uv = [], [], []

    def add(self, co, weights=None, kant=0.0):
        self.v.append(Vector(co))
        self.w.append(weights or {"Head": 1.0})
        self.k.append(kant)
        return len(self.v) - 1

    def face(self, ids, mat=0, band=None, vv=0.5):
        ids = list(dict.fromkeys(ids))  # zbieżne wierzchołki (brzeg kaptura): z czworokąta robi się trójkąt
        if len(ids) < 3:
            return
        self.f.append(ids)
        self.mat.append(mat)
        self.uv.append(None if band is None else ((band + 0.5) / 4.0, 0.08 + 0.84 * vv))

    def strip(self, a, b, mat=0, band=None, closed=True, flip=False, vv=0.5):
        n = len(a)
        for i in range(n if closed else n - 1):
            q = [a[i], a[(i + 1) % n], b[(i + 1) % n], b[i]]
            self.face(q[::-1] if flip else q, mat, band, vv)

    def tube(self, path, radii, sides, weights, mat=0, band=None, kant=0.0, vv=0.5):
        rings = []
        for i, p in enumerate(path):
            p = Vector(p)
            d = (Vector(path[min(i + 1, len(path) - 1)]) - Vector(path[max(i - 1, 0)])).normalized()
            x = d.orthogonal().normalized() if not rings else (x - d * x.dot(d)).normalized()
            y = d.cross(x)
            r = radii[i]
            rings.append([self.add(p + (x * math.cos(a) + y * math.sin(a)) * r, weights, kant)
                          for a in (math.tau * j / sides for j in range(sides))])
        for a, b in zip(rings, rings[1:]):
            self.strip(a, b, mat, band, vv=vv)
        for ring, p, flip in ((rings[0], path[0], True), (rings[-1], path[-1], False)):
            c = self.add(p, weights, kant)
            for j in range(sides):
                tri = [ring[j], ring[(j + 1) % sides], c]
                self.face(tri[::-1] if flip else tri, mat, band, vv)

    def tree(self):
        return BVHTree.FromPolygons(self.v, self.f)

    def normals(self):
        out = [Vector() for _ in self.v]
        for f in self.f:
            p = [self.v[i] for i in f]
            n = Vector()
            for i in range(len(p)):
                n += p[i].cross(p[(i + 1) % len(p)])
            for i in f:
                out[i] += n
        return [n.normalized() for n in out]

    def object(self, name, materials):
        me = bpy.data.meshes.new(name)
        me.from_pydata(self.v, [], self.f)
        layer = me.uv_layers.new(name="UVMap")
        for p in me.polygons:
            p.use_smooth = True
            p.material_index = self.mat[p.index]
            if self.uv[p.index]:
                for li in p.loop_indices:
                    layer.data[li].uv = self.uv[p.index]
        for m in materials:
            me.materials.append(m)
        me.attributes.new("kant", "FLOAT", "POINT").data.foreach_set("value", np.asarray(self.k, np.float32))
        ob = bpy.data.objects.new(name, me)
        bpy.context.scene.collection.objects.link(ob)
        groups = {}
        for i, w in enumerate(self.w):
            for g, val in w.items():
                if val > 0.001:
                    if g not in groups:
                        groups[g] = ob.vertex_groups.new(name=g)
                    groups[g].add([i], val, "REPLACE")
        return ob


def _loft(M, table, ring, stations, weights, mouth_top):
    """Bryła z przekrojów wzdłuż x. `mouth_top`: wnętrze paszczy u góry przekroju (żuchwa) albo u dołu (czaszka)."""
    full = [(a, b, m) for a, b, m in ring] + [(-a, b, m) for a, b, m in ring[-2:0:-1]]
    xs = [row[0] for row in table]
    rings = []
    for x in stations:
        t = float(np.interp(x, xs, range(len(xs))))
        _x, w, z0, z1 = _catmull(table, t)
        z0, z1 = z1, z0  # w obu tabelach najpierw góra, potem dół: z0 = dół, z1 = góra
        rings.append([M.add((x, FY + a * w, z0 + b * (z1 - z0)), weights(x)) for a, b, _m in full])
    n = len(full)
    inner = [full[i][2] or full[(i + 1) % n][2] for i in range(n)]
    band = 1 if mouth_top else 0
    for a, b in zip(rings, rings[1:]):
        for i in range(n):
            q = [a[i], a[(i + 1) % n], b[(i + 1) % n], b[i]]
            if mouth_top:  # przekrój żuchwy biegnie w przeciwną stronę
                q = q[::-1]
            if inner[i]:
                M.face(q, 1, band, 0.6)
            else:
                M.face(q)
    for r, x, flip in ((rings[0], stations[0] - 0.04, True), (rings[-1], stations[-1] + 0.02, False)):
        zs = [M.v[i].z for i in r]
        c = M.add((x, FY, (max(zs) + min(zs)) / 2), weights(x))
        for i in range(n):
            tri = [r[i], r[(i + 1) % n], c]
            M.face(tri[::-1] if flip != mouth_top else tri)


def _sculpt_skull(M, count):
    """Rzeźba czaszki na gotowych przekrojach: łuki brwiowe, oczodoły, policzek, zapadnięty policzek, nos."""
    normals = M.normals()
    ex, ey, ez = EYE_C
    for i in range(count):
        p = M.v[i]
        ry = p.y - FY
        q = Vector((p.x, abs(ry), p.z))
        n = normals[i]
        push = 0.0
        lift = 0.0
        brow = math.exp(-(_seg_dist(q, (0.70, 0.13, 1.585), (0.36, 0.60, 1.60)) / 0.085) ** 2)
        push += 0.085 * brow
        lift += 0.030 * brow
        push -= 0.085 * math.exp(-((q - Vector((ex + 0.04, ey, ez - 0.01))).length / 0.115) ** 2)
        push += 0.060 * math.exp(-(_seg_dist(q, (0.24, 0.58, 1.30), (0.82, 0.31, 1.13)) / 0.060) ** 2)
        push -= 0.095 * math.exp(-(_seg_dist(q, (0.22, 0.57, 1.09), (0.56, 0.44, 1.045)) / 0.095) ** 2)
        push += 0.022 * math.exp(-(q.y / 0.09) ** 2) * _smooth(p.x, 0.55, 0.75) * _smooth(p.z, 1.05, 1.15)
        nose = (q - Vector((1.09, 0.115, 1.105))).length
        push += 0.030 * math.exp(-((nose - 0.065) / 0.035) ** 2) - 0.050 * math.exp(-(nose / 0.040) ** 2)
        push -= 0.020 * math.exp(-(q.y / 0.05) ** 2) * _smooth(p.x, -0.2, 0.3) * (1 - _smooth(p.x, 0.45, 0.6)) * _smooth(p.z, 1.9, 2.0)
        M.v[i] = p + n * push + Vector((0, 0, lift))


def _plates(M, tree):
    """Wypukłe tarcze (sześciokątne) na czubku, brwiach i grzbiecie pyska: gruba łuska także w sylwetce."""
    def plate(at, aim, r, high, turn=0.0):
        hit, n, _i, _d = tree.ray_cast(at - aim * 1.5, aim)
        if hit is None:
            return
        if n.dot(aim) > 0:
            n = -n
        u = Vector((1, 0, 0)) - n * n.x
        u = u.normalized() if u.length > 0.1 else n.orthogonal().normalized()
        v = n.cross(u)
        rim = []
        for k in range(6):
            a = math.tau * k / 6 + turn
            p = hit + (u * math.cos(a) * 1.08 + v * math.sin(a)) * r
            near = tree.find_nearest(p)
            rim.append(M.add(near[0] + near[1] * 0.004 if near[0] is not None else p, kant=1.0))
        crest = [M.add(M.v[i].lerp(hit, 0.42) + n * high * (1.0 if k in (0, 1, 5) else 0.75), kant=0.25) for k, i in enumerate(rim)]
        mid = M.add(hit + n * high * 1.05, kant=0.0)
        M.strip(rim, crest)
        for k in range(6):
            M.face([crest[k], crest[(k + 1) % 6], mid])

    down = Vector((0, 0, -1))
    # czubek: rzędy na zakładkę
    for row, x in enumerate((-0.22, -0.07, 0.08, 0.23, 0.37)):
        for k in range(-3, 4):
            y = (k + 0.5 * (row % 2)) * 0.135
            if abs(y) < 0.44:
                plate(Vector((x, FY + y, 1.8)), down, 0.078, 0.030)
    # grzbiet pyska: szerokie płytki w linii i mniejsze po bokach
    for j, x in enumerate((0.52, 0.64, 0.755, 0.865, 0.97)):
        plate(Vector((x, FY, 1.4)), down, 0.072 - 0.004 * j, 0.028)
        for sg in (-1, 1):
            plate(Vector((x - 0.05, FY + sg * (0.125 - 0.006 * j), 1.3)), down, 0.050 - 0.002 * j, 0.020)
    # łuki brwiowe
    for sg in (-1, 1):
        for k in range(5):
            f = k / 4.0
            p = Vector((0.70 - 0.34 * f, FY + sg * (0.14 + 0.45 * f), 1.60 + 0.02 * f))
            out = Vector((p.x - 0.05, p.y - FY, 0.42)).normalized()
            plate(p, -out, 0.082 - 0.012 * abs(f - 0.4), 0.040, math.radians(30))


def _eye_frame(sg):
    d = Vector((math.cos(math.radians(EYE_DIR)), sg * math.sin(math.radians(EYE_DIR)), 0.06)).normalized()
    u = Vector((-d.y, d.x, 0)).normalized() * sg  # +u: ku zewnętrznemu kącikowi
    c = Vector((EYE_C[0], FY + sg * EYE_C[1], EYE_C[2]))
    return c, d, u


def _eyes(M, tree):
    """Ślepia osadzone w oczodołach i powieki. Zwraca obiekt ślepi (materiał dokłada generator)."""
    verts, faces, uvs = [], [], []
    NU, NV = 9, 5
    for sg in (-1, 1):
        c, d, u = _eye_frame(sg)

        def on_skin(uu, dz, out):
            p = c + u * (uu * EYE_HW) + Vector((0, 0, dz))
            hit = tree.ray_cast(p + d * 1.0, -d)[0]
            assert hit is not None, "oko poza twarzą"
            return hit + d * out

        def edge(uu, w):
            return 0.016 * uu + w * EYE_HH * max(0.0, 1.0 - uu * uu) ** 0.65

        base = len(verts)
        for j in range(NV):
            for i in range(NU):
                uu = i / (NU - 1) * 2 - 1
                w = j / (NV - 1) * 2 - 1
                verts.append(on_skin(uu, edge(uu, w), 0.010 + 0.022 * (1 - uu * uu) * (1 - w * w)))
                uvs.append(((uu + 1) / 2, (w + 1) / 2))
        for j in range(NV - 1):
            for i in range(NU - 1):
                q = [base + j * NU + i, base + j * NU + i + 1, base + (j + 1) * NU + i + 1, base + (j + 1) * NU + i]
                faces.append(q if sg > 0 else q[::-1])
        for w, radius, out in ((1.0, 0.030, 0.014), (-1.0, 0.020, 0.008)):  # powieka górna cięższa
            path = [on_skin(uu, edge(uu, w) + w * radius * 0.45, out) for uu in np.linspace(-1.12, 1.12, 9)]
            M.tube(path, [radius * (0.5 + 0.5 * (1 - (2 * i / 8 - 1) ** 2)) for i in range(9)], 5, {"Head": 1.0})
    me = bpy.data.meshes.new("oczy")
    me.from_pydata(verts, [], faces)
    layer = me.uv_layers.new(name="UVMap")
    for p in me.polygons:
        p.use_smooth = True
        for li in p.loop_indices:
            layer.data[li].uv = uvs[me.loops[li].vertex_index]
    ob = bpy.data.objects.new("oczy", me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def _mouth(M):
    """Gardło, zęby, dwa kły i rozwidlony język (materiał 1: tekstura wnętrza paszczy)."""
    # ściana gardła zamyka paszczę z tyłu
    throat = []
    for x, y, z, w in ((0.10, -0.46, 1.10, {"Head": 1.0}), (0.10, 0.46, 1.10, {"Head": 1.0}),
                       (0.14, 0.40, 0.66, {"Jaw": 0.4, "Head": 0.6}), (0.14, -0.40, 0.66, {"Jaw": 0.4, "Head": 0.6})):
        throat.append(M.add((x, FY + y, z), w))
    M.face(throat[::-1], 1, 1, 0.05)

    def tooth(x, y, z, length, radius, upper, curl):
        d = -1.0 if upper else 1.0
        w = {"Head": 1.0} if upper else {"Jaw": 1.0}
        path = [(x - curl * f * f, FY + y, z + d * length * f) for f in (0.0, 0.34, 0.68, 1.0)]
        M.tube(path, [radius, radius * 0.72, radius * 0.42, radius * 0.06], 5, w, 1, 2, vv=0.7)

    for sg in (-1, 1):
        tooth(1.075, sg * 0.125, 0.945, 0.215, 0.032, True, 0.045)   # kieł
        tooth(1.035, sg * 0.165, 0.815, 0.085, 0.018, False, 0.015)
        for x, hw in ((0.52, 0.47), (0.62, 0.38), (0.72, 0.31), (0.82, 0.265), (0.93, 0.24)):
            tooth(x, sg * hw * 0.93, 0.925, 0.062, 0.015, True, 0.012)
            tooth(x + 0.05, sg * hw * 0.82, 0.815, 0.045, 0.012, False, 0.008)
        tooth(1.12, sg * 0.045, 0.945, 0.060, 0.012, True, 0.008)
    # język: z gardła przez szparę, wysunięty i opadający, na końcu widełki
    w = {"Tongue": 1.0}
    path = [(0.24, FY, 0.85), (0.50, FY, 0.852), (0.78, FY, 0.855), (1.02, FY, 0.862), (1.15, FY, 0.86), (1.21, FY, 0.83), (1.235, FY, 0.775)]
    M.tube(path, [0.045, 0.043, 0.036, 0.028, 0.026, 0.024, 0.021], 5, w, 1, 3, vv=0.45)
    for sg in (-1, 1):
        fork = [(1.235, FY + sg * 0.005, 0.78), (1.252, FY + sg * 0.038, 0.72), (1.255, FY + sg * 0.072, 0.665), (1.25, FY + sg * 0.095, 0.615)]
        M.tube(fork, [0.018, 0.013, 0.008, 0.002], 4, w, 1, 3, vv=0.6)


def build_head(skin_slot_material, mouth_material):
    """Zwraca (głowa, tarcze, ślepia): osobne obiekty w układzie źródła. Materiały: 0 skóra (zastępcza), 1 paszcza."""
    head = Mesh()
    xs = [-0.42, -0.33, -0.22, -0.10, 0.0, 0.10, 0.19, 0.27, 0.335, 0.40, 0.46, 0.515, 0.57, 0.625, 0.69, 0.76,
          0.83, 0.90, 0.965, 1.02, 1.065, 1.105, 1.14]
    _loft(head, SKULL, SKULL_RING, xs, lambda x: {"Head": 1.0}, False)
    _sculpt_skull(head, len(head.v))
    skull_tree = head.tree()

    def jaw_w(x):
        j = _smooth(x, 0.0, 0.40)
        return {"Jaw": j, "Head": 1.0 - j}

    _loft(head, JAW, JAW_RING, [-0.04, 0.06, 0.16, 0.26, 0.36, 0.46, 0.56, 0.66, 0.76, 0.86, 0.94, 1.01, 1.06, 1.09], jaw_w, True)
    # osłonięte owalne wybrzuszenie przy skroni
    for sg in (-1, 1):
        c, r = Vector((0.04, FY + sg * 0.55, 1.78)), Vector((0.17, 0.15, 0.27))
        rings = []
        for j in range(1, 7):
            phi = math.pi * j / 7 - math.pi / 2
            rings.append([head.add(c + Vector((r.x * math.cos(phi) * math.cos(a), r.y * math.cos(phi) * math.sin(a), r.z * math.sin(phi))))
                          for a in (math.tau * i / 10 for i in range(10))])
        for a, b in zip(rings, rings[1:]):
            head.strip(a, b)
        for ring, end, flip in ((rings[0], -r.z, True), (rings[-1], r.z, False)):
            tip = head.add(c + Vector((0, 0, end)))
            for i in range(10):
                tri = [ring[i], ring[(i + 1) % 10], tip]
                head.face(tri[::-1] if flip else tri)
    eyes = _eyes(head, skull_tree)
    _mouth(head)
    plates = Mesh()
    _plates(plates, skull_tree)
    mats = [skin_slot_material, mouth_material]
    return head.object("cz_glowa", mats), plates.object("cz_tarcze", [skin_slot_material]), eyes


def rib(y, z, v):
    """Żebro kaptura 0..1: łuki wznoszące się ku brzegowi (ta sama funkcja kształtuje siatkę i maluje)."""
    q = (z - 0.30 * v * v + 0.06 * abs(y - FY)) / RIB
    return np.exp(-(((q - np.floor(q)) - 0.5) / 0.17) ** 2)


def build_hood(skin_slot_material):
    M = Mesh()
    NU, NV = 30, 9
    top = len(HOOD_A) - 1

    def outline(table, s):
        y, z, x = _catmull(table, abs(s) * top)
        return Vector((float(x), FY + float(y) * (1 if s >= 0 else -1), float(z)))

    ss = [i / (NU - 1) for i in range(NU)]
    ss = [-s for s in ss[:0:-1]] + ss
    notch = {0.20: 0.10, 0.47: 0.07, 0.66: 0.11}  # postrzępienia brzegu (miejsce wzdłuż obwodu: głębokość)

    def point(s, v, back):
        a, b = outline(HOOD_A, s), outline(HOOD_B, s)
        t = abs(s)
        p = a.lerp(b, v)
        deep = (0.10 + 0.20 * math.sin(math.pi * min(1.0, t * 1.1)) ** 0.7) * (1 - 0.6 * _smooth(t, 0.75, 1.0))
        p.x -= deep * math.sin(math.pi * v)
        ragged = v ** 6
        jag = 0.024 * math.sin(t * 61 + (1.3 if s < 0 else 0.0)) + 0.016 * math.sin(t * 143 + 2.0)
        cut = sum(d * math.exp(-((t - (at + (0.03 if s < 0 else 0.0))) / 0.022) ** 2) for at, d in notch.items())
        inward = (a - b)
        inward.x = 0
        if inward.length > 1e-4:
            p += inward.normalized() * ragged * (jag + cut) * _smooth(t, 0.05, 0.2)
        if back:
            p.x -= 0.11 * math.sin(math.pi * min(1.0, v * 0.93 + 0.07)) ** 0.6 * (1 - v ** 4)
        else:
            p.x += 0.055 * float(rib(p.y, p.z, v)) * math.sin(math.pi * v) * _smooth(t, 0.08, 0.3)
        return p

    vs = [0.0, 0.16, 0.31, 0.46, 0.61, 0.74, 0.85, 0.93, 1.0]
    front, back = [], []
    for s in ss:
        front.append([M.add(point(s, v, False), kant=max(v, 0.001)) for v in vs])
        back.append([M.add(point(s, v, True), kant=-max(v, 0.001)) for v in vs[:-1]] + [front[-1][-1]])
    for i in range(len(ss) - 1):
        for j in range(NV - 1):
            M.face([front[i][j], front[i + 1][j], front[i + 1][j + 1], front[i][j + 1]])
            M.face([back[i][j], back[i + 1][j], back[i + 1][j + 1], back[i][j + 1]][::-1])
        M.face([front[i][0], front[i + 1][0], back[i + 1][0], back[i][0]])
    for e, flip in ((0, False), (-1, True)):
        for j in range(NV - 1):
            q = [front[e][j], front[e][j + 1], back[e][j + 1], back[e][j]]
            M.face(q[::-1] if flip else q)
    # ścięgna od policzka do wnętrza kaptura
    for sg in (-1, 1):
        for (x, y, z), (s, v), r in (((0.24, 0.53, 1.36), (0.40, 0.50), 0.040), ((0.20, 0.52, 1.18), (0.50, 0.44), 0.036),
                                     ((0.12, 0.47, 1.02), (0.60, 0.42), 0.032)):
            a = Vector((x, FY + sg * y, z))
            b = point(sg * s, v, False) + Vector((-0.02, 0, 0))
            path = [a.lerp(b, f) + Vector((-0.05 * math.sin(math.pi * f), 0, 0.02 * math.sin(math.pi * f))) for f in np.linspace(0, 1, 6)]
            M.tube(path, [r * (1.0 - 0.45 * math.sin(math.pi * f)) for f in np.linspace(0, 1, 6)], 5, {"Head": 1.0}, kant=0.001)
    ob = M.object("cz_kaptur", [skin_slot_material])
    ob.vertex_groups.clear()  # wagi kaptura liczy generator z wysokości
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.to_mesh(ob.data)
    bm.free()
    return ob
