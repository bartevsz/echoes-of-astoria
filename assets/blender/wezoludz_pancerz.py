"""Zbroja wężoluda wg obrazka użytkownika (tylko inspiracja): kirys z postarzanego brązu z dwoma wężami i rzędem
wymyślonych znaków, kołnierz z nitami i łuskową „śliniaczkową” osłoną w szpic, skrzyżowane pasy ze sprzączkami
i karwasze (brązowa płyta z wężem na skórzanym mankiecie). Osobna siatka „Zbroja” na tym samym szkielecie,
jeden materiał, atlas 2048 rysowany od zera.

Układ źródła: przód +X, lewa strona +Y, góra +Z; 1 jednostka = UNIT m w grze. Kąt 0 = przód, +90 = lewa strona.
Kirys, węże, łuski i obręcz szyi mają wagę 1.0 na kości Torso, karwasze na Fore; zginają się tylko skórzane pasy.
Ciało pod płytami też idzie w całości za Torso (generate_wezoludz.weights), więc nie przebija.
"""
import math

import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

UNIT = 0.2453
TEX = 2048
DENS = 1150.0  # px/m
MARGIN = 6
# grupy (atrybut "plate"): do pomiaru przenikania
KIRYS, WEZE, KOLNIERZ, LUSKI, KLAMRY, PASY, KARWASZ_R, KARWASZ_L = range(8)


def _ss(x, a, b):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def _lin(a, b, n):
    return [float(x) for x in np.linspace(a, b, n)]


def bvh_of(objs):
    verts, polys = [], []
    for o in objs:
        base = len(verts)
        verts += [v.co.copy() for v in o.data.vertices]
        polys += [[base + i for i in p.vertices] for p in o.data.polygons]
    return BVHTree.FromPolygons(verts, polys)


def _radius(trees, o, d, far, default=None):
    """Odległość najdalszej powierzchni od punktu osi w kierunku d."""
    best = default
    for t in trees:
        hit = t.ray_cast(o + d * far, -d, far)
        if hit[0] is not None and (best is None or far - hit[3] > best):
            best = far - hit[3]
    return best


class Armour:
    def __init__(self):
        self.verts, self.faces, self.uvs = [], [], []
        self.weights, self.group, self.outer = [], [], []
        self.tiles = {}  # nazwa -> (rodzaj, szerokość m, wysokość m, dane)

    # ------------------------------------------------------------ siatka

    def tile(self, name, kind, w, h, data=None):
        self.tiles[name] = (kind, w, h, data)

    def vert(self, p, w, group, outer=1):
        p = Vector(p)
        self.verts.append(p)
        self.weights.append(w(p.z) if callable(w) else w)
        self.group.append(group)
        self.outer.append(outer)
        return len(self.verts) - 1

    def face(self, ids, uv, hint):
        """Ściana zwrócona w stronę `hint`; uv: [(kafel, x m, y m)] dla kolejnych wierzchołków."""
        a, b, c = (self.verts[i] for i in ids[:3])
        n = (b - a).cross(c - a)
        if len(ids) == 4:
            n = (c - a).cross(self.verts[ids[3]] - b)
        if n.dot(Vector(hint)) < 0:
            ids, uv = ids[::-1], uv[::-1]
        self.faces.append(list(ids))
        self.uvs.append(list(uv))

    def grid(self, P, H, w, group, uvf, closed=False):
        """Powierzchnia z punktów P[j][i]; H[j][i] = kierunek na zewnątrz; uvf(j, i) -> (kafel, x, y)."""
        nv, nu = len(P), len(P[0])
        ids = [[self.vert(P[j][i], w, group) for i in range(nu)] for j in range(nv)]
        for j in range(nv - 1):
            for i in range(nu if closed else nu - 1):
                k = (i + 1) % nu
                uv_i = k if not closed or i + 1 < nu else nu  # szew pierścienia: dalej po kaflu
                self.face([ids[j][i], ids[j][k], ids[j + 1][k], ids[j + 1][i]],
                          [uvf(j, i), uvf(j, uv_i), uvf(j + 1, uv_i), uvf(j + 1, i)], H[j][i] + H[j + 1][k])

    def strip(self, path, sections, w, group, tile, outer, closed=False, hint=None):
        """Listwa wzdłuż ścieżki. sections[i] = lista punktów przekroju; outer[k] = 1, gdy punkt przekroju jest
        na wierzchu (0 = chowa się w tym, co pod spodem). hint[i] = kierunek na zewnątrz."""
        n = len(sections)
        ids = [[self.vert(p, w, group, outer[k]) for k, p in enumerate(s)] for s in sections]
        L = self.tiles[tile][1]
        H = self.tiles[tile][2]
        m = len(sections[0])
        s = 0.0
        for i in range(n if closed else n - 1):
            j = (i + 1) % n
            step = max((Vector(path[j]) - Vector(path[i])).length * UNIT, 1e-4)
            x0 = s % L
            if x0 + step > L:
                x0 = 0.0
                s = 0.0
            x1 = min(x0 + step, L)
            s += step
            centre = sum((Vector(p) for p in sections[i] + sections[j]), Vector()) / (2 * m)
            for k in range(m - 1):
                y0, y1 = H * k / (m - 1), H * (k + 1) / (m - 1)
                quad = [ids[i][k], ids[j][k], ids[j][k + 1], ids[i][k + 1]]
                mid = sum((self.verts[q] for q in quad), Vector()) / 4
                out = Vector(hint[i]) + Vector(hint[j])
                lean = mid - centre  # boczne ścianki patrzą od środka listwy
                self.face(quad, [(tile, x0, y0), (tile, x1, y0), (tile, x1, y1), (tile, x0, y1)],
                          out.normalized() * 0.6 + lean.normalized())

    def box(self, c, u, v, n, hu, hv, hn, w, group, tile="metal"):
        """Klocek (bez spodu) o środku c i półosiach hu, hv, hn."""
        _k, W, H, _d = self.tiles[tile]
        pts = {}
        for a in (-1, 1):
            for b in (-1, 1):
                for d in (-1, 1):
                    pts[a, b, d] = self.vert(Vector(c) + u * (a * hu) + v * (b * hv) + n * (d * hn), w, group, 1 if d > 0 else 0)
        uv = [(tile, W * 0.1, H * 0.1), (tile, W * 0.9, H * 0.1), (tile, W * 0.9, H * 0.9), (tile, W * 0.1, H * 0.9)]
        for ids, hint in (([(-1, -1, 1), (1, -1, 1), (1, 1, 1), (-1, 1, 1)], n),
                          ([(-1, -1, -1), (1, -1, -1), (1, -1, 1), (-1, -1, 1)], -v),
                          ([(-1, 1, -1), (1, 1, -1), (1, 1, 1), (-1, 1, 1)], v),
                          ([(-1, -1, -1), (-1, 1, -1), (-1, 1, 1), (-1, -1, 1)], -u),
                          ([(1, -1, -1), (1, 1, -1), (1, 1, 1), (1, -1, 1)], u)):
            self.face([pts[i] for i in ids], list(uv), hint)

    def buckle(self, c, u, v, n, hu, hv, w, group):
        """Sprzączka: ramka z czterech beleczek i bolec; u = wzdłuż pasa, v = w poprzek, n = na zewnątrz."""
        t = 0.028
        for sign in (-1, 1):
            self.box(Vector(c) + u * (sign * (hu - t)), u, v, n, t, hv, 0.028, w, group)
            self.box(Vector(c) + v * (sign * (hv - t)), u, v, n, hu - 2 * t, t, 0.028, w, group)
        self.box(Vector(c) + n * 0.016, u, v, n, hu - t, t * 0.55, 0.016, w, group)

    def tube(self, pts, normals, r, h, w, group, tile="relief"):
        """Płaskorzeźba: wypukły wałek po powierzchni (przekrój z 4 punktów), r = pół szerokości, h = wysokość."""
        n = len(pts)
        sections = []
        for i in range(n):
            t = Vector(pts[min(i + 1, n - 1)]) - Vector(pts[max(i - 1, 0)])
            nn = Vector(normals[i]).normalized()
            side = nn.cross(t).normalized()
            taper = min(1.0, 0.25 + 0.75 * (n - 1 - i) / (0.35 * n))  # zwężenie ogona
            p, a, b = Vector(pts[i]), r * taper, h * taper
            sections.append([p + side * a - nn * 0.012, p + side * a * 0.55 + nn * b, p - side * a * 0.55 + nn * b,
                             p - side * a - nn * 0.012])
        self.strip(pts, sections, w, group, tile, [0, 1, 1, 0], hint=normals)

    def serpent(self, path2d, surf, w, group, r=0.055, h=0.05, mouth=0.13):
        """Wąż: tułów po łamanej path2d (w parametrach powierzchni) i łeb z otwartą paszczą na początku."""
        pts, normals = [], []
        P = np.array(path2d, float)
        # gładka krzywa Catmull-Rom
        dense = []
        for i in range(len(P) - 1):
            p0, p1, p2, p3 = P[max(i - 1, 0)], P[i], P[i + 1], P[min(i + 2, len(P) - 1)]
            for t in (0.0, 1 / 3, 2 / 3):
                dense.append(0.5 * (2 * p1 + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t
                                    + (3 * p1 - p0 - 3 * p2 + p3) * t ** 3))
        dense.append(P[-1])
        for q in dense:
            p, n = surf(float(q[0]), float(q[1]))
            pts.append(p + n * 0.012)
            normals.append(n)
        self.tube(pts, normals, r, h, w, group)
        # łeb: płaska romboidalna czaszka i odchylona żuchwa (otwarta paszcza), patrzy przeciwnie do tułowia
        head, n = pts[0], normals[0].normalized()
        fwd = (pts[0] - pts[2]).normalized()
        side = n.cross(fwd).normalized()
        if side.z < 0:
            side = -side
        _k, W, H, _d = self.tiles["relief"]
        uv = [("relief", 0.01, 0.0), ("relief", 0.045, 0.0), ("relief", 0.027, H)]

        def add(points, tris):
            ids = [self.vert(x, w, group, o) for x, o in points]
            for tri, hint in tris:
                self.face([ids[q] for q in tri], list(uv), hint)

        L = mouth
        base = head - fwd * r * 0.7
        # czaszka: 0 1 kark, 2 3 policzki, 4 nos, 5 ciemię
        add([(base + side * r, 0), (base - side * r * 0.6, 0), (head + fwd * L * 0.3 + side * r * 2.7, 1),
             (head + fwd * L * 0.2 - side * r * 0.3, 1), (head + fwd * L + side * r * 1.2, 1),
             (head + fwd * L * 0.33 + side * r * 0.8 + n * h * 1.7, 1)],
            [((0, 2, 5), side + n), ((2, 4, 5), side + n + fwd), ((4, 3, 5), -side + n + fwd), ((3, 1, 5), -side + n),
             ((1, 0, 5), -fwd + n)])
        # żuchwa
        add([(base - side * r * 0.4, 0), (base - side * r * 1.0, 0), (head + fwd * L * 0.8 - side * r * 1.9, 1),
             (head + fwd * L * 0.22 - side * r * 0.9 + n * h * 1.0, 1)],
            [((0, 2, 3), side + n), ((2, 1, 3), -side + n), ((1, 0, 3), -fwd + n)])
        eye = head + fwd * L * 0.38 + side * r * 1.1 + n * h * 1.6
        self.box(eye, fwd, side, n, 0.016, 0.014, 0.012, w, group, tile="bib")

    # ------------------------------------------------------------ atlas i obiekt

    def pack(self):
        order = sorted(self.tiles, key=lambda k: -self.tiles[k][2])
        dens = DENS
        while True:
            x = y = shelf = 0
            rects = {}
            for k in order:
                w = int(math.ceil(self.tiles[k][1] * dens)) + 2 * MARGIN
                h = int(math.ceil(self.tiles[k][2] * dens)) + 2 * MARGIN
                if x + w > TEX:
                    x, y, shelf = 0, y + shelf, 0
                if w > TEX or y + h > TEX:
                    break
                rects[k] = (x + MARGIN, y + MARGIN, w - 2 * MARGIN, h - 2 * MARGIN)
                x, shelf = x + w, max(shelf, h)
            else:
                return rects, dens
            dens *= 0.96

    def build(self, name="Zbroja"):
        rects, dens = self.pack()
        me = bpy.data.meshes.new(name)
        me.from_pydata([tuple(v) for v in self.verts], [], self.faces)
        uv = me.uv_layers.new(name="UVMap")
        li = 0
        for corners in self.uvs:
            for tile, x, y in corners:
                rx, ry, rw, rh = rects[tile]
                uv.data[li].uv = ((rx + min(max(x * dens, 0), rw)) / TEX, (ry + min(max(y * dens, 0), rh)) / TEX)
                li += 1
        me.materials.append(_material(*_paint(self.tiles, rects, dens)))
        for attr, values in (("plate", self.group), ("outer", self.outer)):
            me.attributes.new(attr, "INT", "POINT").data.foreach_set("value", np.asarray(values, np.int32))
        ob = bpy.data.objects.new(name, me)
        bpy.context.scene.collection.objects.link(ob)
        groups = {}
        for i, w in enumerate(self.weights):
            for bone, wg in w.items():
                if wg > 0.001:
                    if bone not in groups:
                        groups[bone] = ob.vertex_groups.new(name=bone)
                    groups[bone].add([i], wg, "REPLACE")
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.triangulate(bm, faces=bm.faces)
        bm.to_mesh(me)
        bm.free()
        me.validate(clean_customdata=False)
        for p in me.polygons:
            p.use_smooth = True
        me.set_sharp_from_angle(angle=math.radians(46))
        print("PANCERZ: %d trójkątów, %d wierzchołków, %.0f px/m" % (len(me.polygons), len(me.vertices), dens))
        return ob


# ---------------------------------------------------------------- malowanie (od zera)


def _noise(x, y, scale, seed):
    grid = np.random.default_rng(seed).random((256, 256))
    X, Y = x / scale, y / scale
    ix, iy = np.floor(X).astype(int), np.floor(Y).astype(int)
    fx, fy = X - ix, Y - iy
    fx, fy = fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy)
    g = lambda a, b: grid[a % 256, b % 256]
    return ((g(ix, iy) * (1 - fx) + g(ix + 1, iy) * fx) * (1 - fy)
            + (g(ix, iy + 1) * (1 - fx) + g(ix + 1, iy + 1) * fx) * fy)


def _segment(x, y, a, b):
    ax, ay = a
    bx, by = b[0] - ax, b[1] - ay
    t = np.clip(((x - ax) * bx + (y - ay) * by) / max(bx * bx + by * by, 1e-9), 0, 1)
    return np.hypot(x - ax - bx * t, y - ay - by * t)


def _mix(col, value, mask):
    return col * (1 - mask[..., None]) + np.asarray(value) * mask[..., None]


# Wymyślone znaki (łamane i kropki w kwadracie 0..1): nie są literami żadnego alfabetu, bez krzyży.
SIGNS = [
    ([[(0, .05), (.3, .9), (.55, .35), (.95, .95)]], [(.82, .12)]),
    ([[(.85, .95), (.2, .72), (.85, .52)], [(.85, .45), (.2, .24), (.85, .02)]], []),
    ([[(.5, 1), (.02, .18), (.98, .18), (.5, 1)]], [(.5, .45)]),
    ([[(0, .68), (.25, .95), (.55, .55), (.8, .3), (1, .55)], [(.05, .12), (.62, .12)]], []),
    ([[(.5, 1), (.92, .62), (.5, .26), (.14, .55)]], [(.5, .02), (.86, .12)]),
    ([[(.1, .05), (.1, .92), (.88, .66), (.45, .5)]], [(.75, .1)]),
    ([[(.05, .95), (.95, .95), (.55, .5), (.9, .08)]], [(.2, .45), (.2, .12)]),
    ([[(.15, .1), (.5, .55), (.85, .1)], [(.15, .5), (.5, .95), (.85, .5)]], [(.5, .08)]),
]


def _engrave(x, y, origin, size, sign):
    u, v = (x - origin[0]) / size[0], (y - origin[1]) / size[1]
    d = np.full(x.shape, 9.0)
    lines, dots = SIGNS[sign % len(SIGNS)]
    for line in lines:
        for a, b in zip(line, line[1:]):
            d = np.minimum(d, _segment(u * size[0], v * size[1], (a[0] * size[0], a[1] * size[1]),
                                       (b[0] * size[0], b[1] * size[1])))
    for p in dots:
        d = np.minimum(d, np.hypot((u - p[0]) * size[0], (v - p[1]) * size[1]) - 0.0012)
    return d


def _bronze(x, y, seed, dent=True):
    """Postarzany brąz: (barwa, wysokość, szorstkość, metaliczność)."""
    n1 = _noise(x, y, 0.05, seed + 1)
    n2 = _noise(x, y, 0.014, seed + 2)
    n3 = _noise(x, y, 0.0035, seed + 3)
    col = np.zeros(x.shape + (3,)) + (0.53, 0.43, 0.26)
    col *= (0.84 + 0.20 * n1 + 0.08 * n2 + 0.08 * n3)[..., None]
    patina = _ss(_noise(x, y, 0.08, seed + 4) * 0.75 + n2 * 0.25, 0.54, 0.86)
    col = _mix(col, (0.27, 0.19, 0.09), patina * 0.5)
    verd = _ss(_noise(x, y, 0.018, seed + 6), 0.78, 0.90) * (0.4 + 0.6 * n3)
    col = _mix(col, (0.26, 0.38, 0.28), verd * 0.4)
    h = 0.0003 * n3 + 0.0002 * n2
    rng = np.random.default_rng(seed + 7)
    W, H = float(x.max()), float(y.max())
    scratch = np.zeros_like(x)
    for _ in range(int(W * H * 500) + 6):
        cx, cy = rng.random() * W, rng.random() * H
        a, ln = rng.random() * math.pi, 0.01 + rng.random() * 0.045
        d = _segment(x, y, (cx, cy), (cx + math.cos(a) * ln, cy + math.sin(a) * ln))
        scratch = np.maximum(scratch, np.clip(1 - d / 0.0012, 0, 1) * (0.3 + 0.7 * rng.random()))
    col = _mix(col, (0.86, 0.70, 0.42), scratch * 0.55)
    h = h - 0.00035 * scratch
    if dent:
        for _ in range(int(W * H * 90) + 2):
            cx, cy, r = rng.random() * W, rng.random() * H, 0.006 + rng.random() * 0.012
            h = h - 0.0013 * np.clip(1 - (np.hypot(x - cx, y - cy) / r) ** 2, 0, 1)
    rough = 0.36 + 0.2 * patina + 0.08 * n3 + 0.25 * verd
    metal = 0.68 - 0.25 * patina - 0.4 * verd
    return col, h, rough, metal


def _leather(x, y, H, seed, holes=True):
    n1 = _noise(x, y, 0.04, seed + 1)
    n2 = _noise(x, y, 0.01, seed + 2)
    n3 = _noise(x, y, 0.0028, seed + 3)
    col = np.zeros(x.shape + (3,)) + (0.33, 0.19, 0.10)
    col *= (0.62 + 0.55 * n1 + 0.2 * n2 + 0.12 * n3)[..., None]
    rough = 0.6 + 0.2 * n2
    edge = np.clip(np.minimum(y, H - y), 0, None)
    h = 0.0024 * _ss(edge, 0.0, 0.007) + 0.0007 * n2 + 0.0003 * n3
    crack = np.clip(1 - np.abs(_noise(x, y, 0.008, seed + 4) - 0.5) / 0.035, 0, 1) * (n1 > 0.45)
    col = _mix(col, (0.12, 0.07, 0.035), crack * 0.7)
    h = h - 0.0005 * crack
    stitch = ((np.abs(edge - 0.0065) < 0.0014) & (np.mod(x, 0.011) < 0.007)).astype(float)
    col = _mix(col, (0.62, 0.48, 0.28), stitch)
    h = h + 0.0006 * stitch
    col = _mix(col, (0.55, 0.37, 0.20), np.clip((0.0035 - edge) / 0.002, 0, 1) * (0.4 + 0.6 * n2))  # przetarcia
    if holes:
        hole = np.clip((0.0035 - np.hypot(np.mod(x, 0.033) - 0.0165, y - H / 2)) / 0.0008, 0, 1) * (np.mod(x, 0.3) < 0.15)
        col = _mix(col, (0.05, 0.03, 0.02), hole)
        h = h - 0.0015 * hole
    metal = np.zeros_like(x)
    if holes:  # mosiężne nity
        for xx in np.arange(0.07, float(x.max()), 0.155):
            d = np.hypot(x - xx, y - H / 2)
            m = np.clip((0.0058 - d) / 0.001, 0, 1)
            col = _mix(col, (0.60, 0.44, 0.21), m * np.clip(1.2 - d / 0.008, 0, 1))
            h = h + 0.0025 * m * np.sqrt(np.clip(1 - (d / 0.0058) ** 2, 0, 1))
            metal = np.maximum(metal, m * 0.75)
            rough = rough * (1 - m) + 0.4 * m
    return col, h, rough, metal


def _rivet(x, y, col, h, at, r=0.0055):
    d = np.hypot(x - at[0], y - at[1])
    m = np.clip((r - d) / 0.001, 0, 1)
    halo = np.clip((r * 1.7 - d) / 0.002, 0, 1) * (1 - m)
    col = _mix(col, (0.16, 0.11, 0.05), halo * 0.7)
    col = _mix(col, (0.85, 0.66, 0.34), m * np.clip(1.15 - d / r * 0.5, 0, 1))
    h = h + 0.003 * m * np.sqrt(np.clip(1 - (d / r) ** 2, 0, 1))
    return col, h


def _paint_tile(kind, W, H, data, dens, seed):
    nx, ny = int(math.ceil(W * dens)) + 2 * MARGIN, int(math.ceil(H * dens)) + 2 * MARGIN
    x, y = np.meshgrid((np.arange(nx) - MARGIN + 0.5) / dens, (np.arange(ny) - MARGIN + 0.5) / dens)
    ao = np.ones_like(x)
    edge = np.clip(np.minimum(y, H - y), 0, None)
    if kind in ("leather", "cuff"):
        col, h, rough, metal = _leather(x, y, H, seed, holes=kind == "leather")
        if kind == "cuff":
            for yy in (H * 0.12, H * 0.5, H * 0.88):
                band = np.clip((0.011 - np.abs(y - yy)) / 0.001, 0, 1)
                col = _mix(col, (0.20, 0.11, 0.06), band * 0.55)
                h = h + 0.0018 * band
        ao = 0.82 + 0.18 * _ss(edge, 0.0, 0.01)
    else:
        col, h, rough, metal = _bronze(x, y, seed, dent=kind in ("cuirass", "vplate"))
        if kind == "cuirass":
            path, marks = data["snakes"], data["marks"]
            near = np.full(x.shape, 9.0)
            for line in path:
                for a, b in zip(line, line[1:]):
                    near = np.minimum(near, _segment(x, y, a, b))
            recess = np.clip(1 - (near - 0.015) / 0.016, 0, 1)  # patyna wokół węży
            col = _mix(col, (0.12, 0.08, 0.04), recess * 0.85)
            rough = rough + 0.15 * recess
            for px, py in data["pecs"]:  # wytarte, jaśniejsze wypukłości piersi
                worn = np.exp(-(((x - px) / 0.07) ** 2) - ((y - py) / 0.06) ** 2) * (1 - recess)
                col = _mix(col, (0.78, 0.65, 0.43), worn * (0.25 + 0.35 * _noise(x, y, 0.02, seed + 11)))
            ridge = np.exp(-((x - data["centre"]) / 0.007) ** 2)
            col = _mix(col, (0.72, 0.60, 0.38), ridge * 0.55)
            h = h + 0.0022 * ridge
            for yy, k in ((0.042, 1.0), (0.088, 0.7)):  # rowki obramowujące pas znaków
                line = np.clip(1 - np.abs(y - yy) / 0.0022, 0, 1) * (np.abs(x - data["centre"]) < data["span"] + 0.02)
                col = _mix(col, (0.13, 0.09, 0.04), line * k)
                h = h - 0.0012 * line
            for origin, sign in marks:
                d = _engrave(x, y, origin, (0.019, 0.032), sign)
                cut = np.clip((0.0023 - d) / 0.0009, 0, 1)
                col = _mix(col, (0.09, 0.06, 0.03), cut)
                col = _mix(col, (0.88, 0.71, 0.40), np.clip(1 - np.abs(d - 0.0031) / 0.0009, 0, 1) * 0.5)
                h = h - 0.0016 * cut
                metal = metal * (1 - 0.6 * cut)
            ao = 0.8 + 0.2 * _ss(y, 0.0, 0.03)
        elif kind == "rim":
            worn = np.clip(1 - np.abs(y - H * 0.55) / (H * 0.25), 0, 1)
            col = _mix(col * 1.08, (0.86, 0.73, 0.49), worn * (0.25 + 0.6 * _noise(x, y, 0.012, seed + 9)))
            groove = np.clip(1 - np.abs(y - H * 0.16) / 0.002, 0, 1)
            col = _mix(col, (0.15, 0.10, 0.05), groove)
            h = h - 0.001 * groove
        elif kind == "relief":  # łuski na grzbiecie rzeźbionego węża
            row = np.floor(x / 0.0085)
            v = np.mod(y / (H / 3) + 0.5 * np.mod(row, 2), 1.0) - 0.5
            u = np.mod(x / 0.0085, 1.0)
            d = np.abs(u - 0.25 - 0.9 * v * v)
            line = np.clip(1 - d / 0.14, 0, 1)
            col = _mix(col * 1.4, (0.30, 0.21, 0.10), line * 0.75)
            h = h - 0.0012 * line
            col = _mix(col, (0.97, 0.80, 0.46), np.clip(1 - np.abs(y - H / 2) / (H * 0.2), 0, 1) * 0.35)
        elif kind == "scale":  # pojedyncza łuska kołnierza: żeberko, jasny brzeg, cień u nasady
            u, v = x / W - 0.5, y / H
            half = 0.5 * np.clip(v / 0.4, 0, 1) ** 0.7 * np.ones_like(u)
            border = np.clip(half - np.abs(u), 0, None) * W
            rim = np.clip(1 - np.abs(border - 0.0052) / 0.0028, 0, 1) * (v < 0.75)
            col = _mix(col, (0.90, 0.72, 0.40), rim * 0.65)
            outline = np.clip((0.0032 - border) / 0.0012, 0, 1) * (v < 0.8)
            col = _mix(col, (0.10, 0.07, 0.03), outline * 0.85)
            h = h - 0.0012 * outline
            col = col * (0.86 if seed % 2 else 0.94)
            keel = np.exp(-(u * W / 0.0035) ** 2) * (v < 0.7)
            col = _mix(col, (0.85, 0.68, 0.38), keel * 0.45)
            h = h + 0.002 * keel + 0.0016 * _ss(border, 0.0, 0.006)
            shade = _ss(v, 0.45, 0.95)
            col = col * (1 - 0.65 * shade)[..., None]
            ao = 1 - 0.45 * shade
        elif kind == "collar":
            for yy in (H * 0.14, H * 0.86):
                line = np.clip(1 - np.abs(y - yy) / 0.0022, 0, 1)
                col = _mix(col, (0.14, 0.10, 0.05), line)
                h = h - 0.0012 * line
            col = _mix(col, (0.94, 0.77, 0.45), np.clip((0.006 - edge) / 0.002, 0, 1) * 0.6)
            for xx in np.arange(0.03, W, 0.062):
                col, h = _rivet(x, y, col, h, (xx, H * 0.5))
        elif kind == "vplate":
            frame = np.clip(1 - np.abs(np.minimum(edge, np.clip(np.minimum(x, W - x), 0, None)) - 0.022) / 0.0025, 0, 1)
            col = _mix(col, (0.16, 0.11, 0.05), frame * 0.85)
            h = h - 0.0012 * frame
            recess = np.clip(1 - np.abs(x - W / 2) / (W * 0.24), 0, 1) * np.clip(1 - np.abs(y - H / 2) / (H * 0.42), 0, 1)
            col = _mix(col, (0.20, 0.14, 0.06), recess * 0.6)
            for xx in (0.011, W - 0.011):
                for yy in (0.012, H - 0.012):
                    col, h = _rivet(x, y, col, h, (xx, yy))
        elif kind == "metal":
            col = col * 1.1
        elif kind == "shadow":  # tło pod łuskami kołnierza
            col = col * 0.38
        if kind == "cuirass":
            for p in data["rivets"]:
                col, h = _rivet(x, y, col, h, p)
    gy, gx = np.gradient(h, 1.0 / dens)
    nm = np.stack([-gx * 0.9, -gy * 0.9, np.ones_like(x)], -1)
    nm /= np.linalg.norm(nm, axis=-1, keepdims=True)
    orm = np.stack([ao, np.clip(rough, 0.24, 1), np.clip(metal, 0, 1)], -1)
    return np.clip(col, 0, 1), nm * 0.5 + 0.5, orm


def _paint(tiles, rects, dens):
    atlas = [np.zeros((TEX, TEX, 3), np.float32) for _ in range(3)]
    atlas[0][:] = (0.2, 0.14, 0.08)
    atlas[1][:] = (0.5, 0.5, 1.0)
    atlas[2][:] = (1.0, 0.6, 0.0)
    for k, name in enumerate(sorted(tiles)):
        kind, W, H, data = tiles[name]
        layers = _paint_tile(kind, W, H, data, dens, 11 * k + 3)
        x0, y0 = rects[name][0] - MARGIN, rects[name][1] - MARGIN
        for dst, src in zip(atlas, layers):
            h, w = min(src.shape[0], TEX - y0), min(src.shape[1], TEX - x0)
            dst[y0:y0 + h, x0:x0 + w] = src[:h, :w]

    def image(name, values, data):
        px = np.ones((TEX, TEX, 4), np.float32)
        px[..., :3] = values
        img = bpy.data.images.new(name, TEX, TEX, is_data=data)
        img.pixels.foreach_set(px.ravel())
        img.pack()
        return img

    return image("zbroja_albedo", atlas[0], False), image("zbroja_normal", atlas[1], True), image("zbroja_orm", atlas[2], True)


def _material(albedo, normal, orm):
    m = bpy.data.materials.new("wezoludz_zbroja")
    m.use_nodes = True
    nt = m.node_tree
    b = nt.nodes["Principled BSDF"]

    def tex(img):
        t = nt.nodes.new("ShaderNodeTexImage")
        t.image = img
        return t.outputs["Color"]

    nt.links.new(tex(albedo), b.inputs["Base Color"])
    nm = nt.nodes.new("ShaderNodeNormalMap")
    nt.links.new(tex(normal), nm.inputs["Color"])
    nt.links.new(nm.outputs["Normal"], b.inputs["Normal"])
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(tex(orm), sep.inputs["Color"])
    nt.links.new(sep.outputs["Green"], b.inputs["Roughness"])
    nt.links.new(sep.outputs["Blue"], b.inputs["Metallic"])
    return m


# ---------------------------------------------------------------- krój


def make(parts, spine, info):
    """Kroi zbroję na częściach ciała (układ źródła). `info`: PELVIS_Z."""
    body, arms = bvh_of([parts[0]]), bvh_of([parts[3]])
    hood = bvh_of([parts[2]])
    A = Armour()
    deg = math.radians
    Z = Vector((0, 0, 1))

    def axis(z):
        cx, cy = spine.center(np.array([z]))
        return Vector((float(cx[0]), float(cy[0]), z))

    def direction(t):
        return Vector((math.cos(deg(t)), math.sin(deg(t)), 0))

    def follow(z):
        a = _ss(z, info["PELVIS_Z"] + 0.1, info["PELVIS_Z"] + 1.0)
        b = _ss(z, -3.2, -2.1)
        return {"Pelvis": float(1 - a), "Waist": float(a * (1 - b)), "Torso": float(a * b)}

    torso = {"Torso": 1.0}

    # ------------------------------------------------ kirys
    half = [0, 4.5, 10, 17, 25, 33, 41, 50, 59, 68, 78, 89, 100, 112, 126, 141, 158]
    th = [-180] + [-t for t in half[::-1]] + half[1:] + [180]
    nu, nv = len(th), 10

    def top(t):
        return float(np.interp(abs(t), [0, 30, 48, 60, 74, 95, 115, 132, 180], [-0.46, -0.22, -0.08, -0.55, -0.98, -1.0, -0.55, -0.20, -0.30]))

    def bottom(t):  # płytki łuk pod piersią, w górę na środku
        return float(np.interp(abs(t), [0, 10, 24, 45, 80, 180], [-1.62, -1.72, -1.96, -2.06, -1.98, -1.95]))

    R = np.zeros((nv, nu))
    for j in range(nv):
        for i, t in enumerate(th):
            z = bottom(t) + (top(t) - bottom(t)) * j / (nv - 1)
            r = _radius([body] + ([hood] if abs(t) > 100 else []), axis(z), direction(t), 2.6)
            R[j, i] = np.nan if r is None else r
    R[np.isnan(R)] = np.nanmedian(R)
    raw = R.copy()
    for _ in range(3):
        pad = np.pad(R, 1, "edge")
        pad[:, 0], pad[:, -1] = pad[:, -3], pad[:, 2]
        S = sum(pad[1 + a:pad.shape[0] - 1 + a, 1 + b:pad.shape[1] - 1 + b] for a in (-1, 0, 1) for b in (-1, 0, 1))
        R = np.maximum(S / 9.0, raw)

    def mould(t, z):  # wymodelowana klatka: dwie piersi, grzbiet, bruzda pod nimi
        a = abs(t)
        pec = 0.12 * math.exp(-(((a - 25) / 19) ** 2) - ((z + 0.85) / 0.5) ** 2)
        ridge = 0.05 * math.exp(-((t / 5.0) ** 2))
        flare = 0.04 * math.exp(-(((z - bottom(t)) / 0.22) ** 2))
        return pec + ridge + flare

    P, H = [], []
    for j in range(nv):
        P.append([])
        H.append([])
        for i, t in enumerate(th):
            z = bottom(t) + (top(t) - bottom(t)) * j / (nv - 1)
            P[-1].append(axis(z) + direction(t) * (float(R[j, i]) + 0.075 + mould(t, z)))
            H[-1].append(direction(t))

    def surf(t, z):
        """Punkt i normalna na wierzchu kirysu."""
        def at(tt, zz):
            tt = (tt + 180) % 360 - 180
            i = min(max(int(np.searchsorted(th, tt)) - 1, 0), nu - 2)
            f = (tt - th[i]) / (th[i + 1] - th[i])
            col = []
            for k in (i, i + 1):
                v = min(max((zz - bottom(th[k])) / (top(th[k]) - bottom(th[k])), 0.0), 1.0) * (nv - 1)
                j = min(int(v), nv - 2)
                col.append(P[j][k].lerp(P[j + 1][k], v - j))
            return col[0].lerp(col[1], min(max(f, 0.0), 1.0))

        p = at(t, z)
        n = (at(t + 4, z) - at(t - 4, z)).cross(at(t, z + 0.08) - at(t, z - 0.08)).normalized()
        if n.dot(direction(t)) < 0:
            n = -n
        return p, n

    mid_row = [P[nv // 2][i] for i in range(nu)]
    xs = np.concatenate([[0], np.cumsum([(b - a).length for a, b in zip(mid_row, mid_row[1:])])]) * UNIT
    Hm = float(np.mean([(P[-1][i] - P[0][i]).length for i in range(nu)])) * UNIT

    def cu(t, z):  # (kąt, wysokość) -> miejsce w kaflu kirysu
        v = min(max((z - bottom(t)) / (top(t) - bottom(t)), 0.0), 1.0)
        return float(np.interp(t, th, xs)), v * Hm

    # węże: łeb u góry patrzy na zewnątrz, zwój na dole
    snake = [(37, -0.74), (30, -0.66), (20, -0.70), (15, -0.85), (20, -1.00), (32, -1.11), (38, -1.25), (33, -1.41),
             (20, -1.44), (13, -1.31), (19, -1.19), (26, -1.25)]
    snakes = [[(s * t, z) for t, z in snake] for s in (1, -1)]
    centre = float(np.interp(0.0, th, xs))
    span = float(np.interp(52.0, th, xs)) - centre
    marks = []
    k = 0
    for off in np.arange(0.016, span - 0.02, 0.027):
        for s in (-1, 1):
            marks.append(((centre + s * off - 0.0095, 0.049), k + (3 if s > 0 else 0)))
        k += 1
    rivets = [cu(t, z) for t in (-66, 66) for z in (-1.2, -1.75)] + [cu(t, -0.24) for t in (-40, 40)]
    A.tile("cuirass", "cuirass", float(xs[-1]), Hm,
           {"snakes": [[cu(*p) for p in line] for line in snakes], "marks": marks, "centre": centre, "span": span,
            "rivets": rivets, "pecs": [cu(-27, -0.8), cu(27, -0.8)]})
    A.tile("rim", "rim", 0.62, 0.034)
    A.tile("relief", "relief", 0.55, 0.03)
    A.tile("metal", "metal", 0.07, 0.07)
    A.tile("bib", "shadow", 0.1, 0.1)
    A.tile("belt", "leather", 0.62, 0.05)
    A.tile("broad", "leather", 0.62, 0.095)
    A.grid(P, H, torso, KIRYS, lambda j, i: ("cuirass", float(xs[i]), Hm * j / (nv - 1)))

    def lip(edge, inner, dirs, w, group, closed=False, width=0.085, up=0.04, down=0.11):
        """Wypukły brzeg płyty: edge = punkty krawędzi, inner = następny rząd (w głąb płyty)."""
        sections = []
        for e, q, d in zip(edge, inner, dirs):
            inward = (q - e).normalized()
            out = -inward
            sections.append([e + inward * width + d * 0.006, e + inward * width * 0.45 + d * up,
                             e + out * 0.016 + d * up * 0.65, e - d * down])
        A.strip(edge, sections, w, group, "rim", [1, 1, 1, 0], closed=closed, hint=dirs)

    lip(P[0][:-1], P[1][:-1], H[0][:-1], torso, KIRYS, closed=True)
    # górny brzeg tylko tam, gdzie nie leży na nim osłona kołnierza (pachy i plecy), inaczej przebija łuski
    rim = [i for i, t in enumerate(th) if t >= 48] + [i for i, t in enumerate(th) if -180 < t <= -48]
    lip([P[-1][i] for i in rim], [P[-2][i] for i in rim], [H[-1][i] for i in rim], torso, KIRYS)

    for line in snakes:
        A.serpent(line, surf, torso, WEZE, r=0.064, h=0.062, mouth=0.23)

    # boczne paski ze sprzączkami
    def on_surface(path, width, gap, tile, group, w, sf):
        pts, nrm = zip(*[sf(t, z) for t, z in path])
        sections = []
        for i, (p, n) in enumerate(zip(pts, nrm)):
            tangent = pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]
            side = n.cross(tangent).normalized() * (width / 2)
            sections.append([p + side - n * 0.05, p + side + n * gap, p - side + n * gap, p - side - n * 0.05])
        A.strip(pts, sections, w, group, tile, [0, 1, 1, 0], hint=nrm)
        return pts, nrm

    for s in (1, -1):
        for z in (-1.3, -1.72):
            pts, nrm = on_surface([(s * t, z) for t in _lin(52, 90, 6)], 0.13, 0.025, "belt", KLAMRY, torso, surf)
            t = (pts[3] - pts[1]).normalized()
            n = nrm[2]
            A.buckle(pts[2] + n * 0.045, t, n.cross(t).normalized(), n, 0.085, 0.095, torso, KLAMRY)

    # ------------------------------------------------ pasy na brzuchu
    cols = 30

    def belt_surface(z, gap):
        r = _radius([body], axis(z), Vector((1, 0, 0)), 2.6, 0.8)  # zapas, gdy promień nie trafi
        return r

    def ring(z0, amp, phase, width, gap, thick, tile, rows):
        t = [-180 + 360.0 * i / cols for i in range(cols)]
        zz = [z0 + amp * math.sin(deg(a + phase)) for a in t]
        rad = []
        for j in range(rows):
            line = []
            for a, z in zip(t, zz):
                zj = z - width / 2 + width * j / (rows - 1)
                line.append(_radius([body], axis(zj), direction(a), 2.6, belt_surface(zj, gap)))
            line = np.array(line)
            smooth = (np.roll(line, 1) + 2 * line + np.roll(line, -1)) / 4
            rad.append(np.maximum(smooth, line))

        def point(j, i, extra):
            zj = zz[i] - width / 2 + width * j / (rows - 1)
            return axis(zj) + direction(t[i]) * (float(rad[j][i]) + extra)

        sections = [[point(0, i, -0.03)] + [point(j, i, gap + thick + (0.012 if 0 < j < rows - 1 else 0.0))
                                            for j in range(rows)] + [point(rows - 1, i, -0.03)] for i in range(cols)]
        path = [axis(zz[i]) + direction(t[i]) * (float(rad[rows // 2][i]) + gap) for i in range(cols)]
        A.strip(path, sections, follow, PASY, tile, [0] + [1] * rows + [0], closed=True,
                hint=[direction(a) for a in t])

        def at(a):
            i = int(round((a + 180) / (360.0 / cols))) % cols
            n = direction(t[i])
            p = axis(zz[i]) + n * (float(rad[rows // 2][i]) + gap + thick)
            tangent = (path[(i + 1) % cols] - path[i - 1]).normalized()
            return p, tangent, n.cross(tangent).normalized(), n

        return at

    b1 = ring(-2.22, 0.24, 0, 0.19, 0.03, 0.045, "belt", 2)
    b2 = ring(-2.30, -0.25, 0, 0.19, 0.062, 0.045, "belt", 2)
    b3 = ring(-2.82, 0.19, 70, 0.19, 0.035, 0.045, "belt", 2)
    b4 = ring(-3.00, -0.18, 20, 0.19, 0.066, 0.045, "belt", 2)
    main = ring(-3.46, 0.07, 90, 0.40, 0.05, 0.06, "broad", 3)
    for at, a, hu, hv in ((b2, 42, 0.11, 0.125), (b4, -38, 0.11, 0.125), (main, 0, 0.21, 0.25)):
        p, t, side, n = at(a)
        A.buckle(p + n * 0.035, t, side, n, hu, hv, follow(p.z), PASY)

    # luźne końce pasa głównego
    for a0, a1, z1 in ((12, 25, -4.25), (-27, -38, -4.05)):
        path = [(a0 + (a1 - a0) * k / 5, -3.55 + (z1 + 3.55) * k / 5) for k in range(6)]
        sections, pts, nrm = [], [], []
        for k, (a, z) in enumerate(path):
            n = direction(a)
            r = _radius([body], axis(z), n, 2.6, 0.7)
            p = axis(z) + n * (r + 0.13 - 0.05 * k / 5)
            side = direction(a + 90) * (0.085 if k < 5 else 0.012)
            sections.append([p + side - n * 0.045, p + side, p - side, p - side - n * 0.045])
            pts.append(p)
            nrm.append(n)
        A.strip(pts, sections, follow, PASY, "belt", [0, 1, 1, 0], hint=nrm)

    # ------------------------------------------------ kołnierz i łuskowa osłona
    nc = 26
    tc = [-180 + 360.0 * i / nc for i in range(nc)]

    def collar_point(t, v, grow=0.0):
        c = math.cos(deg(t))
        z0, z1 = 0.31 - 0.11 * max(c, 0.0), 0.57 - 0.15 * c  # z przodu niżej (podbródek)
        r = 0.54 + 0.09 * v + 0.03 * c * v + grow
        return Vector((0.0, 0.0, z0 + (z1 - z0) * v)) + direction(t) * r

    outer = [[collar_point(t, v) for t in tc] for v in (0.0, 0.45, 1.0)]
    inner = [[collar_point(t, v, -0.055) for t in tc] for v in (0.3, 1.0)]
    Lc = 2 * math.pi * 0.58 * UNIT
    A.tile("collar", "collar", Lc, 0.1)
    out_dirs = [direction(t) for t in tc]
    A.grid(outer, [out_dirs] * 3, torso, KOLNIERZ, lambda j, i: ("collar", Lc * i / nc, 0.1 * j / 2), closed=True)
    A.grid(inner, [[-d for d in out_dirs]] * 2, torso, KOLNIERZ, lambda j, i: ("collar", Lc * i / nc, 0.02 + 0.03 * j),
           closed=True)
    A.grid([inner[1], outer[2]], [[Z] * nc] * 2, torso, KOLNIERZ, lambda j, i: ("rim", 0.6 * i / nc, 0.01 + 0.014 * j),
           closed=True)

    cuirass_tree = BVHTree.FromPolygons([P[j][i] for j in range(nv) for i in range(nu)],
                                        [[j * nu + i, j * nu + i + 1, (j + 1) * nu + i + 1, (j + 1) * nu + i]
                                         for j in range(nv - 1) for i in range(nu - 1)])

    def bib(t, v, lift=0.0):
        """Osłona od kołnierza (v=0) do brzegu (v=1), promieniami ze środka piersi, więc kładzie się na barkach."""
        c = Vector((float(axis(-0.9).x), 0, -0.9))
        a = abs(t)
        zb = float(np.interp(a, [0, 25, 50, 75, 100, 130, 180], [-0.58, -0.30, -0.05, 0.14, 0.14, -0.06, -0.24]))
        rb = float(np.interp(a, [0, 25, 50, 75, 100, 130, 180], [0.0, 0.0, 0.0, 1.08, 1.12, 0.0, 0.0]))
        s = surf(t, zb)[0]
        if rb > 0:
            s = axis(zb) + direction(t) * rb
        start = collar_point(t, 0.12)
        d = (start - c).normalized().lerp((s - c).normalized(), v).normalized()
        # obwiednia z sąsiedztwa: cięciwy między oczkami nie schodzą pod pierś ani pod brzeg kirysu
        near = [d] + [(d + e * 0.05).normalized() for e in (Vector((0, 0, 1)), Vector((0, 0, -1)),
                                                            direction(t + 90), direction(t - 90))]
        hits = [q for q in (_radius([body, cuirass_tree], c, e, 3.2) for e in near) if q is not None]
        r = max(hits) if hits else None
        if r is None:
            r = (start - c).length * (1 - v) + (s - c).length * v
        r0, rs = (start - c).length, (s - c).length
        r = min(r + 0.065, max(r0, rs) + 0.2)
        r = max(r, r0 + (r - r0) * float(_ss(v, 0.0, 0.25)))
        p = c + d * (r + lift)
        return p, d

    nb, rows = 36, 7
    tb = [-180 + 360.0 * i / nb for i in range(nb)]
    grid = [[bib(t, j / (rows - 1), -0.022) for t in tb] for j in range(rows)]  # tło schowane pod łuskami
    A.grid([[g[0] for g in row] for row in grid], [[g[1] for g in row] for row in grid], torso, LUSKI,
           lambda j, i: ("bib", 0.1 * (i % 2), 0.1 * (j % 2)), closed=True)
    sw, sh = 0.05, 0.062
    for k in range(3):
        A.tile("scale%d" % k, "scale", sw, sh)
    nrow = 6
    for j in range(nrow):
        n_s = 28
        for i in range(n_s):
            t = -180 + 360.0 * (i + 0.5 * (j % 2)) / n_s
            if abs(t) > 100 and j % 2:  # z tyłu rzadziej
                pass
            v0, v1 = j / nrow, (j + 1.45) / nrow
            dt = 180.0 / n_s * 1.12
            name = "scale%d" % ((i * 7 + j * 3) % 3)
            tl, tr = bib(t - dt, v0, 0.008), bib(t + dt, v0, 0.008)
            ml, mr = bib(t - dt, v0 + (v1 - v0) * 0.64, 0.02), bib(t + dt, v0 + (v1 - v0) * 0.64, 0.02)
            cc = bib(t, v0 + (v1 - v0) * 0.5, 0.028)
            tip = bib(t, min(v1, 1.02), 0.016)
            ids = [A.vert(q[0], torso, LUSKI) for q in (tl, tr, ml, mr, cc, tip)]
            uv = [(name, 0.0, sh), (name, sw, sh), (name, 0.0, sh * 0.4), (name, sw, sh * 0.4), (name, sw / 2, sh * 0.5),
                  (name, sw / 2, 0.0)]
            for tri in ((0, 1, 4), (0, 4, 2), (1, 3, 4), (2, 4, 5), (4, 3, 5)):
                A.face([ids[q] for q in tri], [uv[q] for q in tri], cc[1])

    # brzeg osłony w szpic
    edge_pts = [bib(t, 1.07, 0.022) for t in tb]
    lip([q[0] for q in edge_pts], [bib(t, 0.9, 0.0)[0] for t in tb], [q[1] for q in edge_pts], torso, KOLNIERZ,
        closed=True, width=0.07, up=0.035, down=0.05)

    # ------------------------------------------------ karwasze: skórzany mankiet, płyta z wężem, paski
    A.tile("cuff", "cuff", 0.45, 0.2)
    A.tile("vplate", "vplate", 0.25, 0.2)
    for s, side, group in (("R", -1.0, KARWASZ_R), ("L", 1.0, KARWASZ_L)):
        w = {"Fore" + s: 1.0}

        def axis_arm(z, side=side):
            return Vector((0.15, side * float(np.interp(-z, [1.65, 3.2], [2.15, 2.08])), z))

        def radial(a, side=side):  # 0 = przód (zgięcie łokcia), 90 = na zewnątrz
            return Vector((math.cos(deg(a)), side * math.sin(deg(a)), 0))

        def at_arm(a, z, gap, axis_arm=axis_arm, radial=radial):
            d = radial(a)
            r = _radius([arms], axis_arm(z), d, 0.75, 0.27)
            return axis_arm(z) + d * (r + gap)

        def top_z(a):  # niżej od strony zgięcia łokcia, żeby ramię nie wchodziło w płytę
            return -2.29 - 0.15 * math.cos(deg(a))

        def wrist_z(a):
            return -2.98

        nca = 14
        ta = [360.0 * i / nca for i in range(nca)]
        P2 = [[at_arm(a, wrist_z(a) + (top_z(a) - wrist_z(a)) * j / 3, 0.035) for a in ta] for j in range(4)]
        H2 = [[radial(a) for a in ta]] * 4
        A.grid(P2, H2, w, group, lambda j, i: ("cuff", 0.45 * i / nca, 0.2 * j / 3), closed=True)
        for row, sign in ((0, 1), (3, -1)):
            A.strip(P2[row], [[p - radial(a) * 0.05, p + Z * (-sign * 0.008) + radial(a) * 0.012, p + Z * (sign * 0.05) + radial(a) * 0.008]
                              for p, a in zip(P2[row], ta)], w, group, "belt", [0, 1, 1], closed=True, hint=H2[0])
        # płyta z brązu od przodu po tył zewnętrznej strony
        ap = _lin(-28, 176, 10)

        def plate_point(a, v, extra=0.0, at_arm=at_arm, top_z=top_z):
            z0 = -2.93 + 0.05 * abs(a - 74) / 100
            z1 = top_z(a) + 0.07 - 0.03 * abs(a - 74) / 100
            return at_arm(a, z0 + (z1 - z0) * v, 0.085 + 0.03 * math.sin(math.pi * v) * max(0.0, math.cos(deg(a - 74))) + extra)

        P3 = [[plate_point(a, j / 4) for a in ap] for j in range(5)]
        H3 = [[radial(a) for a in ap]] * 5
        A.grid(P3, H3, w, group, lambda j, i: ("vplate", 0.25 * i / 9, 0.2 * j / 4))
        border = [(P3[0][i], P3[1][i], radial(ap[i])) for i in range(10)]
        border += [(P3[j][9], P3[j][8], radial(ap[9])) for j in range(1, 5)]
        border += [(P3[4][i], P3[3][i], radial(ap[i])) for i in range(8, -1, -1)]
        border += [(P3[j][0], P3[j][1], radial(ap[0])) for j in range(3, 0, -1)]
        e, q, d = zip(*border)
        lip(list(e), list(q), list(d), w, group, closed=True, width=0.055, up=0.028, down=0.07)

        def surf_arm(a, v, plate_point=plate_point, radial=radial):
            return plate_point(a, v, 0.004), radial(a)

        coil = [(46, 0.82), (68, 0.88), (96, 0.80), (100, 0.66), (76, 0.57), (52, 0.48), (48, 0.33), (66, 0.21),
                (94, 0.22), (102, 0.36), (86, 0.44), (72, 0.37), (80, 0.30)]
        A.serpent(coil, surf_arm, w, group, r=0.034, h=0.036, mouth=0.085)
        # dwa paski mankietu ze sprzączkami od strony wewnętrznej
        for z in (-2.83, -2.5):
            ring_a = _lin(176, 332, 7)
            sections = [[at_arm(a, z - 0.07, 0.02), at_arm(a, z - 0.055, 0.07), at_arm(a, z + 0.055, 0.07), at_arm(a, z + 0.07, 0.02)]
                        for a in ring_a]
            A.strip([at_arm(a, z, 0.06) for a in ring_a], sections, w, group, "belt", [0, 1, 1, 0],
                    hint=[radial(a) for a in ring_a])
            n = radial(306)
            t = Vector((-n.y, n.x, 0)) * side
            A.buckle(at_arm(306, z, 0.085), t, Z, n, 0.062, 0.085, w, group)
    return A


# ---------------------------------------------------------------- ręce a zbroja


class Clearance:
    """Czy wierzchołek ręki leży pod zbroją tułowia (promieniowo od osi, w układzie spoczynkowym kości)."""

    def __init__(self, armour):
        me = armour.data
        group = np.zeros(len(me.vertices), np.int32)
        me.attributes["plate"].data.foreach_get("value", group)
        V = [v.co.copy() for v in me.vertices]
        self.trees = {}
        for bone, keep in (("Torso", (KIRYS, WEZE, KOLNIERZ, LUSKI, KLAMRY)), ("Waist", (PASY,))):
            polys = [list(p.vertices) for p in me.polygons if group[p.vertices[0]] in keep]
            pts = np.array([V[i] for p in polys for i in p])
            centre = ((pts.min(0) + pts.max(0)) / 2)[:2]
            self.trees[bone] = (BVHTree.FromPolygons(V, polys), Vector((float(centre[0]), float(centre[1]), 0)))

    def depth(self, bone, p, margin):
        """Jak głęboko (m) punkt `p` (układ spoczynkowy) wchodzi pod zbroję kości `bone`; 0 = na zewnątrz."""
        tree, centre = self.trees[bone]
        o = Vector((centre.x, centre.y, p[2]))
        d = Vector(p) - o
        dist = d.length
        if dist < 1e-4 or dist > 0.8:
            return 0.0
        d /= dist
        hit = tree.ray_cast(o + d * 1.5, -d, 1.5)
        if hit[0] is None:
            return 0.0
        return max(0.0, 1.5 - hit[3] + margin - dist)

    def adjust(self, R, fn, length, settle, fps):
        """Klip `fn` z dłońmi odsuniętymi na zewnątrz i w przód tam, gdzie ręka weszłaby w zbroję.
        Czasy i klucze klipu zostają; poprawka jest wygładzona po czasie."""
        col = {n: i for i, n in enumerate(R.names)}
        dom = R.W.argmax(1)
        sets = {s: [(np.nonzero(dom == col["Hand" + s])[0], 0.012), (np.nonzero(dom == col["Fore" + s])[0], 0.028)] for s in "RL"}
        count = int(round(length * fps))
        steps = {s: np.zeros(count + 1) for s in "RL"}

        def apply(f, s, k):
            h, e = f["hand" + s], f["elbow" + s]
            f["hand" + s] = (h[0] + 0.03 * k, h[1] + 0.024 * k, h[2])
            f["elbow" + s] = (e[0] + 0.09 * k, e[1], e[2])

        def bad(D, P, s):
            for ids, margin in sets[s]:
                ids = ids[::2]
                pts = np.zeros((len(ids), 3))
                for i in R.used:
                    n = R.names[i]
                    w = R.W[ids, i]
                    if w.any():
                        pts += w[:, None] * ((R.V[ids] - R.p0[n]) @ D[n].T + P[n])
                for bone in ("Torso", "Waist"):
                    local = (pts - P[bone]) @ D[bone] + R.p0[bone]
                    if any(self.depth(bone, q, margin) > 0.004 for q in local):
                        return True
            return False

        for k in range(count + 1):
            for _ in range(18):
                f = fn(R, k / fps)
                for s in "RL":
                    apply(f, s, steps[s][k])
                D, P, _mn = settle(R, f)
                hit = [s for s in "RL" if bad(D, P, s)]
                if not hit:
                    break
                for s in hit:
                    steps[s][k] += 1
        out = {}
        for s in "RL":
            a = steps[s]
            grown = np.array([a[max(0, i - 4):i + 5].max() for i in range(len(a))])
            out[s] = np.array([np.pad(grown, 4, "edge")[i:i + 9].mean() for i in range(len(a))])
            print("RĘKA %s: poprawka do %.0f kroków (%.0f cm w bok)" % (s, out[s].max(), 3 * out[s].max()))

        def fixed(R_, t):
            f = fn(R_, t)
            for s in "RL":
                apply(f, s, float(np.interp(t * fps, np.arange(count + 1), out[s])))
            return f

        return fixed
