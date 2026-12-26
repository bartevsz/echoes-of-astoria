"""Głowa wężoluda (wg rysunku użytkownika): gadzia czaszka z tępym pyskiem, osobna żuchwa, łuki brwiowe,
oczy z powiekami, wypukłe tarcze; kaptur zostaje z pliku użytkownika. Wszystko liczone od zera w układzie źródła
(przód +X, lewo +Y, góra +Z), wywoływane z generate_wezoludz.py zamiast części HEAD pliku użytkownika.

Wagi: czaszka, zęby górne i oczy na Head; żuchwa i zęby dolne na Jaw (przy zawiasie mieszane z Head); język na
Tongue. Atrybut "kant": tarcze 1 na brzegu, 0 w środku.
"""
import math
import os

import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

FY = -0.03                      # środek twarzy w osi y
EYE_C = (0.56, 0.335, 1.47)     # środek oka (x, odległość od środka, wysokość)
EYE_DIR = 36.0                  # skierowanie oka w bok (stopnie)
EYE_HW, EYE_HH = 0.13, 0.060
TOP = 2.298                     # najwyższy punkt (czubek czaszki): wysokość modelu bez zmian

# przekroje czaszki z pyskiem: x, pół szerokości, wierzch, linia paszczy
SKULL = [(-0.53, 0.05, 1.76, 1.56), (-0.48, 0.23, 1.98, 1.34), (-0.40, 0.38, 2.11, 1.18), (-0.30, 0.47, 2.20, 1.08), (-0.12, 0.54, TOP - 0.032, 1.05), (0.08, 0.57, TOP - 0.019, 1.08),
         (0.26, 0.565, 2.22, 1.09), (0.40, 0.545, 2.05, 0.99), (0.53, 0.50, 1.86, 0.93), (0.66, 0.41, 1.62, 0.91),
         (0.78, 0.34, 1.47, 0.905), (0.90, 0.305, 1.37, 0.90), (1.01, 0.285, 1.30, 0.905), (1.09, 0.25, 1.22, 0.92),
         (1.14, 0.16, 1.11, 0.96)]
# przekroje żuchwy: x, pół szerokości, linia paszczy, spód
JAW = [(-0.04, 0.34, 1.15, 0.80), (0.12, 0.50, 1.12, 0.66), (0.30, 0.555, 1.04, 0.57), (0.45, 0.515, 0.945, 0.545),
       (0.60, 0.43, 0.88, 0.55), (0.75, 0.34, 0.85, 0.575), (0.88, 0.28, 0.835, 0.605), (0.98, 0.245, 0.83, 0.645),
       (1.05, 0.19, 0.835, 0.70), (1.09, 0.09, 0.84, 0.76)]
# połowa przekroju: (udział pół szerokości, wysokość 0..1, czy wnętrze paszczy)
SKULL_RING = [(0.0, 0.085, True), (0.42, 0.07, True), (0.76, 0.035, True), (0.93, 0.0, False), (1.0, 0.055, False),
              (1.005, 0.125, False), (1.0, 0.20, False), (0.99, 0.285, False), (0.975, 0.37, False), (0.955, 0.455, False),
              (0.94, 0.54, False), (0.92, 0.625, False), (0.89, 0.71, False), (0.845, 0.795, False), (0.775, 0.875, False),
              (0.66, 0.94, False), (0.46, 0.98, False), (0.23, 0.996, False), (0.0, 1.0, False)]
JAW_RING = [(0.0, 0.83, True), (0.45, 0.87, True), (0.78, 0.95, True), (0.93, 1.0, False), (1.0, 0.91, False),
            (1.0, 0.72, False), (0.95, 0.50, False), (0.83, 0.28, False), (0.63, 0.12, False), (0.35, 0.03, False), (0.0, 0.0, False)]
# udział głowy użytkownika w miksie (0 = sama nowa czaszka, 1 = jego sylwetka i proporcje); domyślnie 0, jak wezoludz.glb w grze (użytkownik jeszcze nie wybrał)
MIX = float(os.environ.get("WEZ_MIX", "0.5"))
_PROFILE = None  # (wysokości nowej, wysokości jego, stosunek przodu, stosunek szerokości); ustawia build_head


def warp(p):
    """Gładkie przekształcenie przestrzeni: punkt nowej głowy -> miks z sylwetką i proporcjami głowy użytkownika.
    Ta sama funkcja przesuwa siatkę, kości szczęki i języka oraz znaczniki, więc wszystko pozostaje spójne."""
    if _PROFILE is None:
        return Vector(p)
    zn, zo, rx, ry = _PROFILE
    x, y, z = p
    anchors_new, anchors_old = (0.0, 0.87, 1.47, TOP, 3.0), (0.0, 0.87, 1.385, 2.06, 2.76)
    kx = 1.0 - MIX * (1.0 - float(np.interp(z, zn, rx))) * _smooth(x, -0.15, 0.35)
    ky = 1.0 - MIX * (1.0 - float(np.interp(z, zn, ry)))
    return Vector((x * kx, FY + (y - FY) * ky, z + MIX * (float(np.interp(z, anchors_new, anchors_old)) - z)))


def _measure(new, old):
    """Porównuje obrys obu głów w poziomych przekrojach (przód i szerokość) i zapamiętuje gładkie stosunki."""
    global _PROFILE

    def far(tree, origin, d):
        o, at, best = Vector(origin), Vector(origin), None
        for _ in range(6):
            hit = tree.ray_cast(at, d)[0]
            if hit is None:
                break
            best = (hit - o).length
            at = hit + d * 0.002
        return best

    def extent(tree, z, side):
        hits = []
        for dz in (-0.05, 0.0, 0.05):
            for a in ((0.0, 0.2, 0.4) if side else (-0.1, 0.0, 0.1)):
                h = far(tree, (a, FY, z + dz), Vector((0, 1, 0))) if side else far(tree, (0.0, FY + a, z + dz), Vector((1, 0, 0)))
                if h is not None:
                    hits.append(h)
        return max(hits) if hits else None

    zn = np.linspace(0.92, 2.18, 22)
    zo = np.interp(zn, (0.87, 1.47, TOP), (0.87, 1.385, 2.06))
    out = []
    for side in (False, True):
        r = []
        for a, b in zip(zn, zo):
            n, o = extent(new, a, side), extent(old, b, side)
            r.append(min(1.12, max(0.62, o / n)) if n and o else (r[-1] if r else 1.0))
        k = np.exp(-0.5 * (np.arange(-4, 5) / 2.0) ** 2)
        out.append(np.convolve(np.pad(r, 4, "edge"), k / k.sum(), "valid"))
    _PROFILE = (zn, zo, out[0], out[1])
    print("MIKS %.2f: przód %s, szerokość %s" % (MIX, np.round(out[0][::3], 2).tolist(), np.round(out[1][::3], 2).tolist()))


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
        self.src = None  # wierzchołki sprzed miksu (None: bez przesunięć)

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
        # położenie przed miksem: z niego liczy się malowanie, więc łuska i linia ust jadą razem z siatką
        src = np.array([v[:] for v in (self.src or self.v)], np.float32)
        me.attributes.new("p0", "FLOAT_VECTOR", "POINT").data.foreach_set("vector", src.ravel())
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
            if inner[i] and M.v[a[i]].x > 0.2:  # z tyłu czaszki i u zawiasu nie ma paszczy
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
        push += 0.125 * (1 - 0.35 * MIX) * brow
        lift += 0.045 * (1 - 0.35 * MIX) * brow
        push -= 0.085 * math.exp(-((q - Vector((ex + 0.04, ey, ez - 0.01))).length / 0.115) ** 2)
        push += 0.095 * math.exp(-(_seg_dist(q, (0.24, 0.58, 1.30), (0.82, 0.33, 1.13)) / 0.058) ** 2)
        push -= 0.125 * math.exp(-(_seg_dist(q, (0.22, 0.57, 1.10), (0.58, 0.44, 1.045)) / 0.095) ** 2)
        push += 0.040 * math.exp(-(q.y / 0.11) ** 2) * _smooth(p.x, 0.55, 0.75) * _smooth(p.z, 1.05, 1.15)
        nose = (q - Vector((1.09, 0.115, 1.105))).length
        push += 0.030 * math.exp(-((nose - 0.065) / 0.035) ** 2) - 0.050 * math.exp(-(nose / 0.040) ** 2)
        push -= 0.020 * math.exp(-(q.y / 0.05) ** 2) * _smooth(p.x, -0.2, 0.3) * (1 - _smooth(p.x, 0.45, 0.6)) * _smooth(p.z, 1.9, 2.0)
        M.v[i] = p + n * push + Vector((0, 0, lift))


def _plates(M, tree):
    """Wypukłe tarcze (sześciokątne) na czubku, brwiach i grzbiecie pyska: gruba łuska także w sylwetce."""
    def plate(at, aim, r, high, turn=0.0):
        high *= 1.0 - 0.35 * MIX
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
    for row, x in enumerate((-0.20, -0.04, 0.12, 0.28)):
        for k in range(-2, 3):
            y = (k + 0.5 * (row % 2)) * 0.18
            if abs(y) < 0.42:
                plate(Vector((x, FY + y, 1.8)), down, 0.108 - 0.012 * abs(k) / 2, 0.020)
    # grzbiet pyska: szeroki pas płytek i mniejsze po bokach
    for j, x in enumerate((0.45, 0.59, 0.72, 0.845, 0.96)):
        plate(Vector((x, FY, 1.4)), down, 0.095 - 0.006 * j, 0.022)
        if j < 4:
            for sg in (-1, 1):
                plate(Vector((x + 0.03, FY + sg * (0.16 - 0.012 * j), 1.3)), down, 0.064 - 0.005 * j, 0.015)
    # łuki brwiowe: ciężkie, wystające łuski opadające na zewnątrz
    for sg in (-1, 1):
        for k in range(4):
            f = k / 3.0
            p = Vector((0.70 - 0.32 * f, FY + sg * (0.15 + 0.42 * f), 1.605 + 0.01 * f))
            out = Vector((p.x - 0.05, p.y - FY, 0.45)).normalized()
            plate(p, -out, 0.108 - 0.02 * abs(f - 0.35), 0.048, math.radians(30))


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
    M.face([M.add(M.v[i] - Vector((0.03, 0, 0)), M.w[i]) for i in throat])  # od tyłu łuska, nie wnętrze paszczy

    # kącik paszczy: fałda skóry od brzegu wargi czaszki do brzegu żuchwy (bez niej z boku widać na wylot);
    # środek cofnięty do wnętrza, więc przy zamkniętej paszczy się chowa, a przy otwartej naciąga
    def at(table, x):
        xs = [row[0] for row in table]
        return _catmull(table, float(np.interp(x, xs, range(len(xs)))))

    for sg in (-1, 1):
        rows = []
        for x in (-0.04, 0.08, 0.20, 0.32, 0.42, 0.50):
            _x, w, top, line = at(SKULL, x)
            _x, jw, jline, under = at(JAW, x)
            j = _smooth(x, 0.0, 0.40)
            up = Vector((x, FY + sg * w * 0.965, line + (top - line) * 0.045))
            low = Vector((x, FY + sg * jw * 0.965, under + (jline - under) * 0.95))
            mid = (up + low) * 0.5
            mid.y = FY + (mid.y - FY) * 0.90
            rows.append((up, mid, low, {"Head": 1.0}, {"Jaw": j * 0.5, "Head": 1.0 - j * 0.5}, {"Jaw": j, "Head": 1.0 - j}))
        for inner in (False, True):  # z zewnątrz łuska, od środka wnętrze paszczy
            ids = []
            for row in rows:
                off = Vector((0, -sg * 0.008 if inner else 0.0, 0))
                ids.append([M.add(row[k] + off, row[3 + k]) for k in range(3)])
            for a, b in zip(ids, ids[1:]):
                for k in range(2):
                    q = [a[k], b[k], b[k + 1], a[k + 1]]
                    if (sg < 0) != inner:
                        q = q[::-1]
                    M.face(q, 1 if inner else 0, 1 if inner else None, 0.1)

    def tooth(x, y, z, length, radius, upper, curl):
        d = -1.0 if upper else 1.0
        w = {"Head": 1.0} if upper else {"Jaw": 1.0}
        path = [(x - curl * f * f, FY + y, z + d * length * f) for f in (0.0, 0.34, 0.68, 1.0)]
        M.tube(path, [radius, radius * 0.72, radius * 0.42, radius * 0.06], 5, w, 1, 2, vv=0.7)

    for sg in (-1, 1):
        tooth(1.085, sg * 0.135, 0.955, 0.25, 0.040, True, 0.05)   # kieł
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


def _fit_hood(M, first, hood, margin, join=False):
    """Chowa wierzchołki od `first` pod kaptur użytkownika (kaptur się nie zmienia): od dołu pod jego dach,
    z tyłu do wnętrza jego ścianki."""
    for i in range(first, len(M.v)):
        p = M.v[i].copy()
        if p.z > 1.85:
            hit = hood.ray_cast(Vector((p.x, p.y, 1.75)), Vector((0, 0, 1)))[0]
            if hit is not None and p.z > hit.z - margin:
                p.z = hit.z - margin
            elif hit is not None and join and p.x < 0.25 and p.z > 2.0 and hit.z - p.z < 0.16:
                p.z = hit.z - margin  # czubek czaszki dochodzi do dachu kaptura, bez prześwitu z boku
        if p.x < -0.10:
            o = Vector((0, FY, p.z))
            d = Vector((p.x, p.y - FY, 0))
            r = d.length
            d.normalize()
            at, last = o, None
            for _ in range(4):
                hit = hood.ray_cast(at, d)[0]
                if hit is None:
                    break
                last = (hit - o).length
                at = hit + d * 0.002
            if last is not None and r > last - margin:
                p = o + d * (last - margin)
        M.v[i] = p


# kark pod kapturem: (wysokość, x z tyłu, x z przodu, pół szerokości)
NAPE = [(0.78, -0.36, 0.20, 0.33), (0.95, -0.43, 0.09, 0.40), (1.15, -0.48, 0.08, 0.47), (1.40, -0.51, 0.06, 0.50),
        (1.62, -0.50, 0.05, 0.47), (1.82, -0.47, 0.02, 0.43),
        (2.00, -0.40, 0.02, 0.36), (2.12, -0.33, 0.00, 0.24)]


def _nape(M):
    """Łączy tył czaszki z szyją i kapturem (szyja źródła kończy się nisko pod zawiasem żuchwy)."""
    rings = []
    for z, back, front, half in NAPE:
        c, rx = (back + front) / 2, (front - back) / 2
        rings.append([M.add((c + rx * math.cos(a), FY + half * math.sin(a), z), {"Head": 1.0})
                      for a in (math.tau * i / 14 for i in range(14))])
    for a, b in zip(rings, rings[1:]):
        M.strip(a, b)


def build_head(skin_slot_material, mouth_material, hood, old):
    """Zwraca (głowa, tarcze, ślepia): osobne obiekty w układzie źródła. Materiały: 0 skóra (zastępcza), 1 paszcza.
    `hood`: drzewo BVH kaptura użytkownika, pod który dopasowany jest czubek i tył czaszki.
    `old`: drzewo BVH głowy użytkownika, z której obrysu bierze się miks."""
    global _PROFILE
    _PROFILE = None
    head = Mesh()
    xs = [-0.53, -0.49, -0.42, -0.30, -0.16, -0.02, 0.11, 0.21, 0.30, 0.38, 0.45, 0.515, 0.575, 0.64, 0.71, 0.79,
          0.87, 0.95, 1.02, 1.07, 1.11, 1.14]
    _loft(head, SKULL, SKULL_RING, xs, lambda x: {"Head": 1.0}, False)
    _sculpt_skull(head, len(head.v))
    skull_tree = head.tree()

    def jaw_w(x):
        j = _smooth(x, 0.0, 0.40)
        return {"Jaw": j, "Head": 1.0 - j}

    _loft(head, JAW, JAW_RING, [-0.04, 0.06, 0.16, 0.26, 0.36, 0.46, 0.56, 0.66, 0.76, 0.86, 0.94, 1.01, 1.06, 1.09], jaw_w, True)
    # osłonięte owalne wybrzuszenie przy skroni
    for sg in (-1, 1):
        c, r = Vector((0.00, FY + sg * 0.46, 1.80)), Vector((0.22, 0.09, 0.23)) * (1.0 - 0.3 * MIX)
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
    _measure(head.tree(), old)
    eyes = _eyes(head, skull_tree)
    _mouth(head)
    plates = Mesh()
    _plates(plates, skull_tree)
    for M in (head, plates):
        M.src = [v.copy() for v in M.v]
        M.v = [warp(v) for v in M.v]
    for v in eyes.data.vertices:
        v.co = warp(v.co)
    _fit_hood(head, 0, hood, 0.012, True)
    _fit_hood(plates, 0, hood, 0.008)
    first = len(head.v)
    _nape(head)  # kark zostaje przy szyi i kapturze
    head.src += head.v[first:]
    mats = [skin_slot_material, mouth_material]
    return head.object("cz_glowa", mats), plates.object("cz_tarcze", [skin_slot_material]), eyes
