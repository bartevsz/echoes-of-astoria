"""Meble i dekoracje zamku (sala tronowa, komnaty, kuchnia, sala pamięci rodu, loch, wieże, dziedziniec, światło), rysowane od nowa.

Uruchomienie (powtarzalne, deterministyczne; żaden .blend nie jest otwierany):
  nice -n 15 blender -b --factory-startup -P assets/blender/generate_castle_props.py -- [katalog_wyjściowy] [nazwa ...]
Domyślnie assets/models/castle/props/*.glb; podane nazwy ograniczają pracę do wybranych rekwizytów (można dzielić na procesy).

Układ: Z góra, 1 jednostka = 1 m, przód = -Y (Godot +Z). Początek: podłoga w środku podstawy; ścienne: płaszczyzna ściany
(tył w y = 0, bryła idzie w -Y), wysokość = punkt mocowania; wiszące: hak w suficie. Sloty materiałów M_* podmienia Godot
(materials/castle, materials/buildings); 1 UV = 2 m, słoje drewna biegną wzdłuż V i zawsze wzdłuż belki.
Każdy wierzchołek ma kolor (COLOR_0): okluzja z promieni razy odcień elementu. Ściany niewidoczne z żadnej strony są usuwane.
Miejsca ognia: puste węzły MARK_flame (_1, _2...) na czubku płomienia. Kolizje: siatki *-convcolonly.
"""
import math
import os
import random
import sys
import zlib

import bmesh
import bpy
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__))
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = os.path.abspath(argv[0]) if argv else os.path.abspath(os.path.join(HERE, "..", "models", "castle", "props"))
ONLY = argv[1:]
UP = Vector((0, 0, 1))
NO_BEVEL_M = 0.085                                          # pudełka cieńsze niż tyle są bez fazy
X, Y, Z = Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, 1))
TAU = math.tau
rnd = random.Random(1)

OAK, IRON, GOLD, STEEL = "M_Castle_Oak", "M_Castle_Iron", "M_Castle_Gold", "M_Castle_Steel"
RED, BLUE, LINEN = "M_Castle_Cloth_Red", "M_Castle_Cloth_Blue", "M_Castle_Linen"
LEATHER, PAPER, BOOKS = "M_Castle_Leather", "M_Castle_Paper", "M_Castle_Books"
BONE, WAX, FLAME, EMBER = "M_Castle_Bone", "M_Castle_Wax", "M_Castle_Flame", "M_Castle_Ember"
MARBLE, ARMS, BANNER = "M_Castle_Marble", "M_Castle_Arms", "M_Castle_Banner"
CARPET, RUG, GLASS, MAP = "M_Castle_Carpet", "M_Castle_Rug", "M_Castle_StainedGlass", "M_Castle_Map"
CHAR, STONE, ROUGH, STRAW, PLANK = "M_Timber_Charred", "M_Castle_AshlarInner", "M_Castle_Rubble", "M_Roof_Thatch", "M_Door_Oak"

# Kolory zastępcze (sRGB), metaliczność, szorstkość, emisja: tylko do podglądu bez biblioteki materiałów.
SLOTS = {
    OAK: ((0.36, 0.25, 0.16), 0, 0.7, 0), IRON: ((0.20, 0.19, 0.19), 0.7, 0.5, 0), GOLD: ((0.62, 0.46, 0.20), 0.7, 0.4, 0),
    STEEL: ((0.46, 0.46, 0.47), 0.7, 0.4, 0), RED: ((0.36, 0.07, 0.07), 0, 0.95, 0), BLUE: ((0.10, 0.15, 0.27), 0, 0.95, 0), LINEN: ((0.62, 0.57, 0.47), 0, 0.95, 0),
    LEATHER: ((0.30, 0.19, 0.12), 0, 0.7, 0), PAPER: ((0.70, 0.60, 0.42), 0, 0.9, 0), BOOKS: ((0.32, 0.20, 0.14), 0, 0.75, 0),
    BONE: ((0.62, 0.56, 0.43), 0, 0.8, 0), WAX: ((0.78, 0.71, 0.55), 0, 0.5, 0), FLAME: ((1.0, 0.62, 0.22), 0, 1, 6.0),
    EMBER: ((0.75, 0.22, 0.06), 0, 1, 2.0), MARBLE: ((0.56, 0.54, 0.50), 0, 0.6, 0), ARMS: ((0.38, 0.12, 0.10), 0, 0.7, 0),
    BANNER: ((0.36, 0.08, 0.08), 0, 0.95, 0), CARPET: ((0.38, 0.12, 0.10), 0, 1, 0), RUG: ((0.34, 0.15, 0.12), 0, 1, 0),
    GLASS: ((0.25, 0.35, 0.50), 0, 0.3, 0.6), MAP: ((0.66, 0.56, 0.38), 0, 0.9, 0), "M_Castle_Tapestry_A": ((0.20, 0.28, 0.20), 0, 1, 0),
    "M_Castle_Tapestry_B": ((0.34, 0.12, 0.12), 0, 1, 0), "M_Castle_Tapestry_C": ((0.14, 0.18, 0.30), 0, 1, 0),
    CHAR: ((0.16, 0.16, 0.165), 0, 0.9, 0), STONE: ((0.34, 0.33, 0.29), 0, 0.9, 0), ROUGH: ((0.28, 0.27, 0.23), 0, 0.9, 0),
    STRAW: ((0.42, 0.34, 0.21), 0, 1, 0), PLANK: ((0.32, 0.26, 0.21), 0, 0.85, 0),
}
CLOTHS = {RED, BLUE, LINEN, PAPER, BANNER, CARPET, RUG, MAP, "M_Castle_Tapestry_A", "M_Castle_Tapestry_B", "M_Castle_Tapestry_C"}

# Rozmiar docelowy (szer. X, gł. Y, wys. Z) i ustawienie: f = podłoga, w = ściana, h = hak w suficie.
# Stoły: wysokość razem z zastawą i świecami (do 10 % ponad zlecenie), sam blat ok. 0,74-0,82 m.
SIZES = {
    "throne": (1.5, 1.1, 2.6, "f"), "long_table": (4.0, 1.1, 0.92, "f"), "high_chair": (0.6, 0.6, 1.25, "f"),
    "chandelier": (2.2, 2.2, 1.8, "h"), "candelabra": (0.6, 0.6, 1.7, "f"), "fireplace_great": (3.4, 1.1, 3.6, "f"),
    "tapestry_a": (2.0, 0.08, 3.0, "w"), "tapestry_b": (2.0, 0.08, 3.0, "w"), "tapestry_c": (2.0, 0.08, 3.0, "w"),
    "banner_long": (1.0, 0.1, 4.0, "w"), "carpet_runner": (2.0, 8.0, 0.02, "f"), "rug": (2.6, 1.8, 0.02, "f"),
    "bed_canopy": (2.0, 2.3, 2.5, "f"), "wardrobe": (1.6, 0.65, 2.2, "f"), "desk": (1.6, 0.8, 0.88, "f"),
    "bookshelf": (1.6, 0.42, 2.4, "f"), "bookshelf_low": (1.6, 0.42, 1.1, "f"), "chest_iron": (1.1, 0.6, 0.65, "f"),
    "treasure_open": (1.1, 0.75, 0.9, "f"), "gold_pile": (1.4, 1.2, 0.35, "f"), "bunk_bed": (2.1, 1.0, 1.9, "f"),
    "washstand": (0.6, 0.45, 0.9, "f"), "map_table": (2.0, 1.3, 0.98, "f"), "armor_stand": (0.7, 0.6, 1.9, "f"),
    "shield_wall": (0.8, 0.15, 0.9, "w"), "kitchen_table": (2.2, 0.9, 0.98, "f"), "kitchen_shelf": (1.6, 0.35, 1.2, "w"),
    "hanging_pots": (1.6, 0.3, 0.8, "w"), "cask_rack": (2.4, 1.0, 1.7, "f"), "hams_herbs": (1.6, 0.3, 0.9, "h"),
    "memorial_table": (2.0, 0.9, 1.2, "f"), "stained_window": (1.2, 0.1, 3.0, "w"), "bench_low": (0.6, 0.5, 0.45, "f"),
    "wall_relief": (0.9, 0.12, 1.4, "w"), "shackles": (0.5, 0.15, 1.2, "w"), "skeleton_sitting": (0.8, 0.9, 0.9, "w"),
    "hanging_cage": (0.9, 0.9, 2.2, "h"), "cell_cot": (1.9, 0.75, 0.5, "f"), "bucket": (0.35, 0.35, 0.35, "f"),
    "warden_table": (1.4, 0.8, 0.93, "f"), "stocks": (1.6, 0.4, 1.3, "f"), "telescope": (0.9, 1.4, 1.8, "f"),
    "armillary": (0.9, 0.9, 1.4, "f"), "alchemy_table": (1.8, 0.8, 1.4, "f"), "arrow_barrel": (0.5, 0.5, 1.0, "f"),
    "ballista": (2.2, 2.6, 1.6, "f"), "winch": (1.6, 0.9, 1.3, "f"), "forge": (2.0, 1.4, 2.6, "f"),
    "training_dummy": (0.9, 0.5, 1.9, "f"), "archery_target": (1.2, 0.8, 1.6, "f"), "banner_pole": (1.4, 0.3, 6.0, "f"),
    "knight_statue": (1.1, 1.1, 3.2, "f"), "stone_vase": (0.7, 0.7, 0.9, "f"), "gargoyle": (0.6, 1.2, 0.7, "w"),
    "wall_torch": (0.2, 0.35, 0.6, "w"), "wall_sconce": (0.3, 0.25, 0.35, "w"), "lantern_hanging": (0.35, 0.35, 0.7, "h"),
    "candles_cluster": (0.35, 0.35, 0.25, "f"),
}
BIG = {"chandelier", "throne", "bed_canopy", "armor_stand"}     # budżet 3500 trójkątów, reszta 1500
SHARP_DEG = 62.0


# --- narzędzia -------------------------------------------------------------------------------------------------------
def V(*a):
    return Vector(a)


def rot(ax=0.0, ay=0.0, az=0.0):
    """Obrót w stopniach, kolejno X, Y, Z."""
    return Matrix.Rotation(math.radians(az), 3, "Z") @ Matrix.Rotation(math.radians(ay), 3, "Y") @ Matrix.Rotation(math.radians(ax), 3, "X")


def frame(direction, ref=None):
    """Macierz, której oś Z wskazuje `direction` (obrót toczonych brył)."""
    z = Vector(direction).normalized()
    r = Vector(ref) if ref is not None else (UP if abs(z.z) < 0.95 else Y)
    x = r.cross(z).normalized()
    return Matrix((x, z.cross(x), z)).transposed()


def lerp(a, b, t):
    return a + (b - a) * t


def bez(p0, p1, p2, p3, n):
    """Krzywa Béziera, n odcinków."""
    p = [Vector(q) for q in (p0, p1, p2, p3)]
    out = []
    for i in range(n + 1):
        t = i / n
        s = 1 - t
        out.append(p[0] * s ** 3 + p[1] * 3 * s * s * t + p[2] * 3 * s * t * t + p[3] * t ** 3)
    return out


def arc(c, r, a0, a1, n, plane="xz"):
    """Łuk w płaszczyźnie xz (y stałe) albo xy, kąty w stopniach."""
    c = Vector(c)
    out = []
    for i in range(n + 1):
        a = math.radians(lerp(a0, a1, i / n))
        d = (math.cos(a) * r, 0, math.sin(a) * r) if plane == "xz" else ((math.cos(a) * r, math.sin(a) * r, 0) if plane == "xy" else (0, math.cos(a) * r, math.sin(a) * r))
        out.append(c + Vector(d))
    return out


def gothic(w, spring, rise, n, y=0.0):
    """Ostrołuk: od lewego dołu, przez wierzchołek, do prawego dołu; punkty (x, y, z)."""
    if rise < w / 2:                                        # łuk obniżony: bez wybrzuszeń, z lekkim ostrzem pośrodku
        top = [V(w * (i / (2 * n) - 0.5), y, spring + rise * (1 - abs(i / n - 1) ** 1.7)) for i in range(2 * n + 1)]
        return [V(-w / 2, y, 0)] + top + [V(w / 2, y, 0)]
    cx = (rise * rise - w * w / 4) / w
    R = w / 2 + cx
    a1 = math.acos(max(-1.0, min(1.0, -cx / R)))            # kąt wierzchołka liczony od środka prawego
    left = [V(cx + R * math.cos(math.pi - (math.pi - a1) * i / n), y, spring + R * math.sin(math.pi - (math.pi - a1) * i / n)) for i in range(n + 1)]
    right = [V(-p.x, y, p.z) for p in reversed(left[:-1])]
    return [V(-w / 2, y, 0)] + left + right + [V(w / 2, y, 0)]


class Part:
    def __init__(self):
        self.bm = bmesh.new()
        self.mats = []
        self.uv = self.bm.loops.layers.uv.new("UVMap")
        self.tone = self.bm.faces.layers.float_vector.new("tone")
        self.src = self.bm.faces.layers.int.new("src")      # wiersz generatora, z którego pochodzi ściana (rozliczenie budżetu)
        self.marks = []
        self.cols = []
        self.M = Matrix.Identity(4)         # bieżące przekształcenie grupy elementów

    # -- podstawy
    def at(self, loc=(0, 0, 0), r=None, s=1.0):
        self.M = Matrix.Translation(Vector(loc)) @ (r or Matrix.Identity(3)).to_4x4() @ Matrix.Scale(s, 4)
        return self

    def home(self):
        self.M = Matrix.Identity(4)

    def _tone(self, tone, vary=0.09):
        k = 1.0 - rnd.uniform(0.0, 2 * vary)
        t = (tone, tone, tone) if isinstance(tone, (int, float)) else tone
        return Vector([max(0.0, min(1.0, c * k)) for c in t])

    def add(self, verts, faces, m, uvs=None, grain=None, tone=1.0, closed=False, centre=None, vary=0.09):
        """Wierzchołki i ściany. uvs: lista list UV (na ścianę) albo None = projekcja w skali świata wzdłuż słojów `grain`."""
        if m not in self.mats:
            self.mats.append(m)
        idx = self.mats.index(m)
        vs = [self.bm.verts.new(self.M @ Vector(v)) for v in verts]
        fs, src = [], []
        for k, f in enumerate(faces):
            if len(set(f)) < 3:
                continue
            fs.append(self.bm.faces.new([vs[i] for i in f]))
            src.append(k)
        t = self._tone(tone, vary)
        fr = sys._getframe(1)
        while fr.f_back and fr.f_code.co_name not in PROPS:
            fr = fr.f_back
        for f in fs:
            f[self.src] = fr.f_lineno
            f.material_index = idx
            f[self.tone] = t
            f.normal_update()
        if centre is not None:                              # bryła wypukła: normalne na zewnątrz
            c = self.M @ Vector(centre)
            for f in fs:
                if f.normal.dot(f.calc_center_median() - c) < 0:
                    f.normal_flip()
        elif closed:
            bmesh.ops.recalc_face_normals(self.bm, faces=fs)
        if uvs is not None:
            for f, k in zip(fs, src):
                table = dict(zip([vs[i] for i in faces[k]], uvs[k]))
                for l in f.loops:
                    l[self.uv].uv = table[l.vert]
        else:
            off = Vector((rnd.random(), rnd.random()))
            g = (self.M.to_3x3() @ Vector(grain)).normalized() if grain is not None else UP
            for f in fs:
                f.normal_update()
                n = f.normal
                b = g - n * g.dot(n)
                if b.length < 0.2:
                    b = n.orthogonal() if grain is not None else Y
                    b = b - n * b.dot(n)
                b.normalize()
                a = b.cross(n)
                for l in f.loops:
                    l[self.uv].uv = (l.vert.co.dot(a) / 2 + off.x, l.vert.co.dot(b) / 2 + off.y)
        return fs

    # -- bryły
    def box(self, c, size, m, r=None, ch=None, jit=0.0, grain="auto", ends=True, tone=1.0, taper=1.0):
        """Pudełko z fazą `ch`. ends=False: faza tylko wzdłuż długości (28 zamiast 44 trójkątów). taper: zwężenie góry."""
        c = Vector(c)
        R = r or Matrix.Identity(3)
        h = [s / 2 for s in size]
        L = max(range(3), key=lambda i: size[i])
        if grain == "auto":
            grain = R.col[L].copy()
        if ch is None:
            ch = min(0.012, 0.2 * min(size))
        if min(size) < NO_BEVEL_M:                          # faza cienkiej deski ma milimetry, a kosztuje 32 trójkąty
            ch = 0.0
        J = {(sx, sy, sz): V(rnd.uniform(-jit, jit), rnd.uniform(-jit, jit), rnd.uniform(-jit, jit)) for sx in (-1, 1) for sy in (-1, 1) for sz in (-1, 1)}

        def P(s, d):
            p = V(*[s[i] * (h[i] - d[i]) for i in range(3)])
            k = 1.0 if s[2] < 0 else taper
            return c + R @ (V(p.x * k, p.y * k, p.z) + J[s])
        cor = list(J)
        if ch <= 0:
            v = [P(s, (0, 0, 0)) for s in cor]
            ix = {s: i for i, s in enumerate(cor)}
            faces = []
            for ax in range(3):
                o1, o2 = [i for i in range(3) if i != ax]
                for sg in (-1, 1):
                    q = []
                    for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                        s = [0, 0, 0]
                        s[ax], s[o1], s[o2] = sg, a, b
                        q.append(ix[tuple(s)])
                    faces.append(q)
            return self.add(v, faces, m, None, grain, tone, centre=c)
        v, ix = [], {}
        axes = range(3) if ends else [i for i in range(3) if i != L]
        for s in cor:
            for ax in axes:                                 # wierzchołek leżący na ścianie o osi `ax`
                d = [0.0 if (i == ax or (not ends and i == L)) else ch for i in range(3)]
                ix[(s, ax)] = len(v)
                v.append(P(s, d))
        faces = []

        def S(ax, sg, o1, a, o2, b):
            s = [0, 0, 0]
            s[ax], s[o1], s[o2] = sg, a, b
            return tuple(s)
        for ax in axes:
            o1, o2 = [i for i in range(3) if i != ax]
            for sg in (-1, 1):
                faces.append([ix[(S(ax, sg, o1, a, o2, b), ax)] for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1))])
        for ax in (range(3) if ends else [L]):              # krawędzie równoległe do osi `ax`
            o1, o2 = [i for i in range(3) if i != ax]
            for a in (-1, 1):
                for b in (-1, 1):
                    lo, hi = S(ax, -1, o1, a, o2, b), S(ax, 1, o1, a, o2, b)
                    faces.append([ix[(lo, o1)], ix[(hi, o1)], ix[(hi, o2)], ix[(lo, o2)]])
        if ends:
            faces += [[ix[(s, 0)], ix[(s, 1)], ix[(s, 2)]] for s in cor]
        else:
            o1, o2 = [i for i in range(3) if i != L]
            for sg in (-1, 1):
                q = []
                for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                    s = S(L, sg, o1, a, o2, b)
                    pair = [ix[(s, o1)], ix[(s, o2)]]
                    q += pair if a * b > 0 else pair[::-1]
                faces.append(q)
        return self.add(v, faces, m, None, grain, tone, centre=c)

    def beam(self, p0, p1, w, h, m, ch=None, ref=None, ends=False, **kw):
        """Belka od p0 do p1, `w` w bok, `h` w górę (względem ref)."""
        p0, p1 = Vector(p0), Vector(p1)
        x = (p1 - p0).normalized()
        u = Vector(ref) if ref is not None else UP
        y = u.cross(x)
        y = y.normalized() if y.length > 1e-4 else Y.copy()
        R = Matrix((x, y, x.cross(y))).transposed()
        if ch is None:
            ch = min(0.012, 0.2 * min(w, h))
        kw.setdefault("grain", x)
        L = (p1 - p0).length
        return self.box((p0 + p1) / 2, (L, w, h), m, R, ch, ends=ends if L > max(w, h) else True, **kw)

    def prism(self, poly, vec, m, ch=0.0, grain=None, tone=1.0, back=True):
        """Wielokąt płaski wyciągnięty o `vec`; faza `ch` na przedniej (i tylnej) krawędzi."""
        a = [Vector(p) for p in poly]
        vec = Vector(vec)
        n = len(a)
        nn = vec.normalized()
        rings = [a]
        if ch > 0:
            area = sum((a[i].cross(a[(i + 1) % n]) for i in range(n)), Vector())
            sg = 1.0 if area.dot(nn) > 0 else -1.0
            ins = []
            for i in range(n):
                e0, e1 = (a[i] - a[i - 1]).normalized(), (a[(i + 1) % n] - a[i]).normalized()
                n0, n1 = nn.cross(e0) * sg, nn.cross(e1) * sg
                b = n0 + n1
                ins.append(a[i] + b * (ch / max(0.35, 1 + n0.dot(n1))))
            rings = [ins, [p + nn * ch for p in a]]
            rings += [[p + vec - nn * ch for p in a], [p + vec for p in ins]] if back else [[p + vec for p in a]]
        else:
            rings = [a, [p + vec for p in a]]
        v = [p for r in rings for p in r]
        faces = [list(range(n))[::-1], list(range((len(rings) - 1) * n, len(rings) * n))]
        for k in range(len(rings) - 1):
            faces += [(k * n + i, k * n + (i + 1) % n, (k + 1) * n + (i + 1) % n, (k + 1) * n + i) for i in range(n)]
        if grain is None:
            span = [max(p[i] for p in a) - min(p[i] for p in a) for i in range(3)]
            grain = [X, Y, Z][max(range(3), key=lambda i: span[i])]
        return self.add(v, faces, m, None, grain, tone, closed=True)

    def lathe(self, prof, m, at=(0, 0, 0), segs=12, r=None, tone=1.0, squash=(1, 1), phase=0.0, a0=0.0, a1=360.0, uvv=None, wob=0.0):
        """Bryła toczona: profil [(promień, z)...] od dołu po zewnętrznej stronie. Promień 0 = biegun."""
        at = Vector(at)
        R = r or Matrix.Identity(3)
        full = abs(a1 - a0) > 359.9
        big = max(q[0] for q in prof)
        if segs > 6 and big < 0.3:                          # drobne bryły toczone nie potrzebują gęstego obwodu
            segs = max(6, int(round(segs * (0.6 if big < 0.06 else 0.75))))
        nc = segs if full else segs + 1
        rmax = max(p[0] for p in prof)
        v, ring, length = [], [], [0.0]
        for i in range(1, len(prof)):
            length.append(length[-1] + math.hypot(prof[i][0] - prof[i - 1][0], prof[i][1] - prof[i - 1][1]))
        wobs = [1.0 + rnd.uniform(-wob, wob) for _ in range(nc)]
        for rad, z in prof:
            if rad < 1e-5:
                ring.append([len(v)] * nc)
                v.append(at + R @ V(0, 0, z))
                continue
            row = []
            for i in range(nc):
                a = phase + math.radians(a0 + (a1 - a0) * i / segs)
                row.append(len(v))
                v.append(at + R @ V(math.cos(a) * rad * squash[0] * wobs[i], math.sin(a) * rad * squash[1] * wobs[i], z))
            ring.append(row)
        off = (rnd.random(), rnd.random())
        reps = math.radians(abs(a1 - a0)) * rmax / 2
        faces, uvs = [], []
        for k in range(len(prof) - 1):
            for i in range(segs):
                j = (i + 1) % nc
                q = [(ring[k][i], i, k), (ring[k][j], i + 1, k), (ring[k + 1][j], i + 1, k + 1), (ring[k + 1][i], i, k + 1)]
                qq = []
                for e in q:
                    if not qq or all(e[0] != o[0] for o in qq):
                        qq.append(e)
                if len(qq) < 3:
                    continue
                faces.append([e[0] for e in qq])
                if uvv is None and abs(prof[k + 1][1] - prof[k][1]) < 0.4 * abs(prof[k + 1][0] - prof[k][0]):
                    uvs.append([(math.cos(phase + math.radians(a0) + e[1] * reps / segs * 2 / rmax) * prof[e[2]][0] / 2 + off[0],
                                 math.sin(phase + math.radians(a0) + e[1] * reps / segs * 2 / rmax) * prof[e[2]][0] / 2 + off[1]) for e in qq])   # denka: rzut płaski
                elif uvv is None:
                    uvs.append([(e[1] / segs * reps + off[0], length[e[2]] / 2 + off[1]) for e in qq])
                else:                                       # V rozpięte 0..1 na całej wysokości (płomień)
                    uvs.append([(e[1] / segs, length[e[2]] / length[-1]) for e in qq])
        return self.add(v, faces, m, uvs, None, tone)

    def disc(self, c, rad, m, n=Z, segs=10, tone=1.0):
        R = frame(n)
        v = [Vector(c) + R @ V(math.cos(i * TAU / segs) * rad, math.sin(i * TAU / segs) * rad, 0) for i in range(segs)]
        return self.add(v, [list(range(segs))], m, None, None, tone)

    def sweep(self, pts, sec, m, side=None, scale=None, closed=False, caps=True, tone=1.0, uvrect=None):
        """Przekrój `sec` [(bok, góra)...] prowadzony po linii. side: stały wektor "boku"; bez niego transport równoległy."""
        pts = [Vector(p) for p in pts]
        n, k = len(pts), len(sec)
        T = []
        for i in range(n):
            a = pts[i - 1] if (i > 0 or closed) else pts[i]
            b = pts[(i + 1) % n] if (i < n - 1 or closed) else pts[i]
            T.append((b - a).normalized())
        s = Vector(side) if side is not None else T[0].orthogonal()
        v, row = [], []
        for i in range(n):
            s = (s - T[i] * s.dot(T[i])).normalized() if side is None else (Vector(side) - T[i] * Vector(side).dot(T[i])).normalized()
            u = T[i].cross(s)
            q = scale[i] if scale else 1.0
            row.append([len(v) + j for j in range(k)])
            v += [pts[i] + (s * a + u * b) * q for a, b in sec]
        per = [0.0]
        for j in range(k):
            per.append(per[-1] + math.hypot(sec[(j + 1) % k][0] - sec[j][0], sec[(j + 1) % k][1] - sec[j][1]) * (max(scale) if scale else 1.0))
        run = [0.0]
        for i in range(n):
            run.append(run[-1] + (pts[(i + 1) % n] - pts[i]).length)
        off = (rnd.random(), rnd.random())
        faces, uvs = [], []
        for i in range(n if closed else n - 1):
            for j in range(k):
                faces.append([row[i][j], row[i][(j + 1) % k], row[(i + 1) % n][(j + 1) % k], row[(i + 1) % n][j]])
                uvs.append([(per[j] / 2 + off[0], run[i] / 2 + off[1]), (per[j + 1] / 2 + off[0], run[i] / 2 + off[1]),
                            (per[j + 1] / 2 + off[0], run[i + 1] / 2 + off[1]), (per[j] / 2 + off[0], run[i + 1] / 2 + off[1])])
        if caps and not closed:
            for rr in (row[0][::-1], row[-1]):
                faces.append(rr)
                uvs.append([(off[0] + (0.02 * math.cos(q)), off[1] + 0.02 * math.sin(q)) for q in range(k)])
        return self.add(v, faces, m, uvs, None, tone, closed=True) if caps or closed else self.add(v, faces, m, uvs, None, tone)

    def tube(self, pts, rad, m, segs=6, closed=False, caps=True, tone=1.0):
        thick = max(rad) if isinstance(rad, (list, tuple)) else rad
        if thick < 0.02:
            segs = min(segs, 4)
        if thick < 0.006:
            segs = 3
        rr = rad if isinstance(rad, (list, tuple)) else [rad] * len(pts)
        sec = [(math.cos(i * TAU / segs), math.sin(i * TAU / segs)) for i in range(segs)]
        return self.sweep(pts, sec, m, scale=rr, closed=closed, caps=caps, tone=tone)

    def strap(self, pts, w, t, m, side, closed=False, tone=1.0):
        """Płaskownik (szerokość `w` wzdłuż side, grubość `t`)."""
        return self.sweep(pts, [(-w / 2, -t / 2), (w / 2, -t / 2), (w / 2, t / 2), (-w / 2, t / 2)], m, side=side, closed=closed, tone=tone)

    def ring(self, c, R, rad, m, n=Z, segs=16, sides=5, tone=1.0, squash=1.0):
        F = frame(n)
        pts = [Vector(c) + F @ V(math.cos(i * TAU / segs) * R, math.sin(i * TAU / segs) * R * squash, 0) for i in range(segs)]
        return self.tube(pts, rad, m, sides, closed=True, tone=tone)

    def grid(self, f, nu, nv, m, uv=None, tone=1.0, world=False, uvf=None):
        """Powierzchnia f(u, v), u i v 0..1; normalna = du x dv. uv: (u0, v0, u1, v1); world: UV w metrach (szer., wys.)."""
        v = [f(i / nu, j / nv) for j in range(nv + 1) for i in range(nu + 1)]
        u0, v0, u1, v1 = uv or (0, 0, 1, 1)
        faces, uvs = [], []
        for j in range(nv):
            for i in range(nu):
                a = j * (nu + 1) + i
                faces.append([a, a + 1, a + nu + 2, a + nu + 1])
                cr = [(p / nu, q / nv) for p, q in ((i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1))]
                uvs.append([uvf(*c) for c in cr] if uvf else [(lerp(u0, u1, a_), lerp(v0, v1, b_)) for a_, b_ in cr])
        return self.add(v, faces, m, uvs, None, tone, vary=0.02 if uv or not world else 0.09)

    def blob(self, c, size, m, noise=0.12, sub=1, r=None, tone=1.0, flat=0.0):
        """Nieregularna bryłka (chleb, węgiel, mięso, głaz): ikosfera z szumem; flat > 0 spłaszcza spód."""
        t = bmesh.new()
        bmesh.ops.create_icosphere(t, subdivisions=sub, radius=1.0)
        R = r or Matrix.Identity(3)
        t.verts.ensure_lookup_table()
        ph = [rnd.uniform(0, TAU) for _ in range(6)]
        v = []
        for q in t.verts:
            p = q.co.copy()
            k = 1 + noise * (math.sin(p.x * 3 + ph[0]) + math.sin(p.y * 3.4 + ph[1]) + math.sin(p.z * 2.8 + ph[2])) / 1.8 + rnd.uniform(-noise, noise) * 0.45
            p = V(p.x * size[0] / 2, p.y * size[1] / 2, p.z * size[2] / 2) * k
            if flat and p.z < -size[2] * (0.5 - flat):
                p.z = -size[2] * (0.5 - flat)
            v.append(Vector(c) + R @ p)
        faces = [[q.index for q in f.verts] for f in t.faces]
        t.free()
        return self.add(v, faces, m, None, None, tone, closed=True)

    # -- elementy złożone
    def stud(self, c, n, rad, m=IRON, segs=6, h=0.55, tone=1.0):
        """Łebek ćwieka: niski stożek o gładkich normalnych."""
        segs = min(segs, 4)
        R = frame(n)
        v = [Vector(c) + R @ V(math.cos(i * TAU / segs) * rad, math.sin(i * TAU / segs) * rad, 0) for i in range(segs)] + [Vector(c) + R @ V(0, 0, rad * h)]
        self.add(v, [[i, (i + 1) % segs, segs] for i in range(segs)], m, None, None, tone)

    def link(self, c, along, side, ln, w, rad, m=IRON, sides=3, seg=3):
        seg = min(seg, 2)
        a, s = Vector(along).normalized(), Vector(side).normalized()
        k = ln / 2 - w / 2
        pts = []
        for sg in (1, -1):
            for i in range(seg + 1):
                t = math.pi * i / seg
                pts.append(Vector(c) + a * sg * (k + math.sin(t) * w / 2) + s * sg * math.cos(t) * w / 2)
        self.tube(pts, rad, m, sides, closed=True)

    def chain(self, pts, ln=0.08, w=0.045, rad=0.007, m=IRON, sides=3, seg=2):
        """Łańcuch po łamanej: kolejne ogniwa obrócone o 90 stopni."""
        pts = [Vector(p) for p in pts]
        d = [0.0]
        for i in range(1, len(pts)):
            d.append(d[-1] + (pts[i] - pts[i - 1]).length)
        pitch = ln - 2.6 * rad
        n = max(1, round(d[-1] / pitch))
        for i in range(n):
            s = (i + 0.5) * d[-1] / n
            k = max(j for j in range(len(pts) - 1) if d[j] <= s + 1e-9)
            t = pts[k + 1] - pts[k]
            o = t.normalized().cross(Y if abs(t.normalized().y) < 0.9 else X).normalized()
            if i % 2:
                o = o.cross(t.normalized())
            self.link(pts[k] + t * ((s - d[k]) / max(1e-6, t.length)), t, o, ln, w, rad, m, sides, seg)

    def flame(self, c, h, mark=None, lean=0.0, segs=5):
        """Mały płomień świecy (łza); `mark` = nazwa węzła na czubku."""
        r = h * 0.2
        self.lathe([(0, 0), (r * 0.95, h * 0.2), (r * 0.72, h * 0.52), (r * 0.25, h * 0.8), (0, h)], FLAME, c, segs, rot(0, lean, 0), uvv=1)
        if mark:
            self.mark(mark, Vector(c) + rot(0, lean, 0) @ V(0, 0, h))

    def mark(self, name, p):
        self.marks.append((name, self.M @ Vector(p)))

    def candle(self, c, h, rad, mark=None, segs=8, drips=2, flame=0.055, wick=True):
        """Świeca: nadtopiony brzeg, zacieki, knot i płomień."""
        c = Vector(c)
        self.lathe([(rad * 1.06, 0), (rad * 0.95, h * 0.93), (rad * 0.86, h), (0, h - rad * 0.5)], WAX, c, segs, wob=0.05)
        for i in range(min(drips, 1)):
            a = rnd.uniform(0, TAU)
            d = V(math.cos(a), math.sin(a), 0)
            z1 = h * rnd.uniform(0.25, 0.65)
            self.tube([c + d * rad * 0.86 + V(0, 0, h * 0.985), c + d * rad * 1.03 + V(0, 0, h * 0.9), c + d * rad * 1.06 + V(0, 0, z1)], [rad * 0.16, rad * 0.2, rad * 0.27], WAX, 3)
        if wick:
            self.tube([c + V(0, 0, h - rad * 0.5), c + V(0.002, 0, h + 0.012)], 0.0022, CHAR, 3, caps=False)
        if flame:
            self.flame(c + V(0.002, 0, h + 0.006), flame, mark, rnd.uniform(-5, 5))

    def shield(self, c, w, h, m=ARMS, bulge=0.05, rim=GOLD, r=None, rimr=0.014, nu=6, nv=7, back=True, sides=5):
        """Tarcza trójkątna wypukła ku -Y; UV 0..1 na kwadracie w x h. c = środek płaszczyzny tylnej."""
        R = r or Matrix.Identity(3)
        c = Vector(c)

        def hw(t):                                          # połowa szerokości, t: 0 góra, 1 ostrze
            return 1.0 if t < 0.32 else max(0.0, math.cos((t - 0.32) / 0.68 * math.pi / 2)) ** 0.72

        def S(u, t, lift=0.0):
            q = 2 * u - 1
            x = q * hw(t) * w / 2
            return c + R @ V(x, -bulge * (1 - (x / (w / 2)) ** 2) * (1 - 0.45 * t * t) - lift, h / 2 - t * h + 0.03 * h * (1 - abs(q) ** 1.5) * (1 - t) * 0.0)
        ts = [0, 0.16, 0.32, 0.5, 0.66, 0.8, 0.92, 1.0] if nv == 7 else [j / nv for j in range(nv + 1)]
        ku, v0, kv = (0.70, 0.105, 0.735) if m == ARMS else (1.0, 0.0, 1.0)   # herb: kadr na samą tarczę z kwadratu
        v, faces, uvs = [], [], []
        for t in ts:
            for i in range(nu + 1):
                v.append(S(i / nu, t))
        for j in range(len(ts) - 1):
            for i in range(nu):
                a = j * (nu + 1) + i
                q = [a + nu + 1, a + nu + 2, a + 1, a]
                cr = [(0.5 + (2 * (k % (nu + 1)) / nu - 1) * hw(ts[k // (nu + 1)]) / 2 * ku, v0 + (1 - ts[k // (nu + 1)]) * kv) for k in q]
                if j == len(ts) - 2:
                    if i:
                        q, cr = [a + nu + 1 - i, a + 1, a], [(0.5, v0), cr[2], cr[3]]
                    else:
                        q, cr = [a + nu + 1, a + 1, a], [(0.5, v0), cr[2], cr[3]]
                faces.append(q)
                uvs.append(cr)
        self.add(v, faces, m, uvs, None, 1.0, vary=0.0)
        out = [S(0, t) for t in ts[:-1]] + [S(0.5, 1.0)] + [S(1, t) for t in reversed(ts[:-1])] + [S(i / 4, 0) for i in (3, 2, 1)]
        if rim:
            self.tube(out, rimr, rim, sides, closed=True)
        if back:
            self.add([p + R @ V(0, 0.012, 0) for p in out], [list(range(len(out)))], LEATHER, closed=False, tone=0.7)

    def skull(self, c, r=None, s=1.0, jaw=True):
        """Czaszka 0,2 m, twarz ku -Y; oczodoły i nos ciemne (odcień wierzchołków)."""
        keep = self.M.copy()
        self.M = keep @ Matrix.Translation(Vector(c)) @ (r or Matrix.Identity(3)).to_4x4() @ Matrix.Scale(s, 4)
        prof = [(0, -0.075), (0.056, -0.058), (0.072, 0.0), (0.067, 0.045), (0.042, 0.077), (0, 0.088)]
        self.lathe(prof, BONE, (0, 0.012, 0.0), 9, None, squash=(1.0, 1.24), phase=TAU / 4)
        self.box((0, -0.055, -0.055), (0.082, 0.062, 0.062), BONE, ch=0.018, taper=1.25, ends=False)       # szczęka górna
        for sx in (-1, 1):
            self.stud((sx * 0.030, -0.0735, -0.004), (sx * 0.22, -1, -0.05), 0.0225, BONE, 7, -0.55, 0.05)
            self.tube([(sx * 0.018, -0.083, 0.02), (sx * 0.042, -0.076, 0.024), (sx * 0.066, -0.048, 0.006)], [0.008, 0.009, 0.007], BONE, 3)
            self.tube([(sx * 0.045, -0.072, -0.038), (sx * 0.066, -0.045, -0.028), (sx * 0.07, 0.0, -0.022)], [0.011, 0.01, 0.007], BONE, 3)
        self.add([(-0.011, -0.0885, -0.045), (0.011, -0.0885, -0.045), (0, -0.0885, -0.018)], [[0, 1, 2]], BONE, tone=0.05)
        self.box((0, -0.0855, -0.083), (0.058, 0.006, 0.014), BONE, ch=0.0, tone=0.95)
        if jaw:
            pts = [(-0.056, 0.0, -0.05), (-0.05, -0.02, -0.105), (0.0, -0.08, -0.118), (0.05, -0.02, -0.105), (0.056, 0.0, -0.05)]
            self.strap(pts, 0.026, 0.012, BONE, (0, -0.25, 1))
        self.M = keep

    def pot(self, c, rad, h, m, segs=10, neck=0.6, tone=1.0, handle=0, foot=0.6, lip=1.15):
        """Dzban albo garnek z widocznym, ciemnym wnętrzem."""
        c = Vector(c)
        nk = rad * neck
        self.lathe([(rad * foot, 0), (rad * 0.97, h * 0.28), (rad * 0.95, h * 0.52), (nk, h * 0.82), (nk * lip, h), (nk * 0.8, h * 0.8)], m, c, segs, tone=tone)
        self.disc(c + V(0, 0, h * 0.8), nk * 0.82, m, Z, segs, 0.12)
        for i in range(handle):
            a = i * math.pi
            d = V(math.cos(a), math.sin(a), 0)
            self.tube([c + d * nk * 1.02 + V(0, 0, h * 0.93), c + d * rad * 1.35 + V(0, 0, h * 0.86), c + d * rad * 1.3 + V(0, 0, h * 0.58), c + d * rad * 0.93 + V(0, 0, h * 0.45)], rad * 0.1, m, 4, caps=False, tone=tone)

    def plate(self, c, rad, m=IRON, segs=9, tone=1.0):
        self.lathe([(rad * 0.62, 0), (rad, 0.02), (0, 0.006)], m, c, segs, tone=tone)

    def goblet(self, c, h=0.15, m=GOLD, segs=7, r=None):
        self.lathe([(h * 0.27, 0), (h * 0.07, h * 0.12), (h * 0.07, h * 0.42), (h * 0.25, h * 0.58), (h * 0.3, h), (h * 0.25, h * 0.97), (0, h * 0.6)], m, c, segs, r)

    def book(self, c, w, d, h, r=None, tone=(1, 1, 1), clasp=False):
        """Leżąca księga: okładki, blok kart, zaokrąglony grzbiet ku -X; w = szerokość, d = wysokość księgi, h = grubość."""
        c = Vector(c)
        R = r or Matrix.Identity(3)
        t = min(0.008, h * 0.18)
        for z in (t / 2, h - t / 2):
            self.box(c + R @ V(0, 0, z), (w, d, t), LEATHER, R, 0.0, tone=tone)
        self.box(c + R @ V(-0.004, 0, h / 2), (w - 0.016, d - 0.016, h - 2 * t), PAPER, R, 0.0, grain=None)
        self.tube([c + R @ V(-w / 2, -d / 2, h / 2), c + R @ V(-w / 2, d / 2, h / 2)], h * 0.5, LEATHER, 6, tone=tone)
        if clasp:
            for y in (-0.25, 0.25):
                self.box(c + R @ V(w / 2 - 0.01, d * y, h / 2), (0.026, 0.02, h * 1.06), GOLD, R, 0.0)

    def open_book(self, c, w, d, r=None, tone=(0.5, 0.2, 0.16)):
        """Otwarta księga: dwie wygięte połówki."""
        c = Vector(c)
        R = r or Matrix.Identity(3)
        self.box(c + R @ V(0, 0, 0.006), (w * 1.04, d * 1.05, 0.012), LEATHER, R, 0.0, tone=tone)
        for s in (-1, 1):
            prof = [(0, 0.022), (0.2, 0.05), (0.5, 0.052), (1.0, 0.034)]

            def P(u, v, s=s):
                k = u if s > 0 else 1 - u
                z = next(lerp(prof[i][1], prof[i + 1][1], (k - prof[i][0]) / (prof[i + 1][0] - prof[i][0])) for i in range(3) if k <= prof[i + 1][0] + 1e-9)
                return c + R @ V(s * k * w / 2, (v - 0.5) * d, z)
            self.grid(P, 4, 1, PAPER, (0.02, 0.02, 0.02 + w / 4, 0.02 + d / 2))
            edge = [V(s * a * w / 2, 0, z) for a, z in prof]
            for y in (-d / 2, d / 2):
                poly = [c + R @ (p + V(0, y, 0)) for p in edge] + [c + R @ V(s * w / 2, y, 0.012), c + R @ V(0, y, 0.012)]
                f = self.add(poly, [list(range(len(poly)))], PAPER, tone=0.85)
                if f[0].normal.dot(self.M.to_3x3() @ (R @ V(0, y, 0))) < 0:
                    f[0].normal_flip()
            self.add([c + R @ V(s * w / 2, -d / 2, 0.012), c + R @ V(s * w / 2, d / 2, 0.012), c + R @ V(s * w / 2, d / 2, 0.034), c + R @ V(s * w / 2, -d / 2, 0.034)],
                     [[0, 1, 2, 3] if s > 0 else [3, 2, 1, 0]], PAPER, tone=0.8)

    def spine(self, c, w, d, h, cell, r=None, tone=1.0):
        """Stojąca księga na półce: wypukły grzbiet z atlasu (8 kolumn x 2 rzędy), okładki ze skóry, karty od góry."""
        c = Vector(c)
        R = r or Matrix.Identity(3)
        cu, cv = (cell % 8) / 8.0, (cell // 8) / 2.0
        b = min(0.012, w * 0.22)
        xs = [(-w / 2, 0.0, 0.03), (-w * 0.24, -b, 0.27), (w * 0.24, -b, 0.73), (w / 2, 0.0, 0.97)]
        P = lambda x, y, z: c + R @ V(x, y, z)
        if w < 0.075:                                        # cienki grzbiet: jedno załamanie
            xs = [xs[0], (0.0, -b, 0.5), xs[3]]
        n = len(xs)
        v = [P(x, y - d / 2, z) for z in (0, h) for x, y, _ in xs]
        U = [(cu + k / 8.0, cv + q) for q in (0.004, 0.496) for _, _, k in xs]
        q = [[i, i + 1, i + n + 1, i + n] for i in range(n - 1)]
        self.add(v, q, BOOKS, [[U[i] for i in f] for f in q], None, tone, vary=0.06)
        bk = 0.62                                            # głębiej i tak nic nie widać: skrócone okładki
        lt = Vector((rnd.uniform(0.6, 1.0), rnd.uniform(0.45, 0.75), rnd.uniform(0.4, 0.7)))
        self.add([P(-w / 2, -d / 2, 0), P(-w / 2, -d / 2, h), P(-w / 2, -d / 2 + d * bk, h), P(-w / 2, -d / 2 + d * bk, 0)], [[0, 1, 2, 3]], LEATHER, None, Z, lt)
        self.add([P(w / 2, -d / 2, 0), P(w / 2, -d / 2 + d * bk, 0), P(w / 2, -d / 2 + d * bk, h), P(w / 2, -d / 2, h)], [[0, 1, 2, 3]], LEATHER, None, Z, lt)
        if c.z + h > 1.72:                                   # powyżej oka gracza góry książki nie widać
            return
        self.add([P(x, y - d / 2, h * 0.985) for x, y, _ in xs] + [P(w / 2, -d / 2 + d * bk, h * 0.985), P(-w / 2, -d / 2 + d * bk, h * 0.985)],
                 [list(range(n + 2))], PAPER, None, Y, 0.85)

    def col(self, c, s):
        self.cols.append((Vector(c), Vector(s)))


# --- wykończenie i eksport -------------------------------------------------------------------------------------------
_G = math.pi * (3 - math.sqrt(5))
HEMI = []                                                   # kierunki na półsferze, gęstość kosinusowa
for _i in range(48):
    _r = math.sqrt((_i + 0.5) / 48)
    HEMI.append((_r * math.cos(_i * _G), _r * math.sin(_i * _G), math.sqrt(max(0.0, 1 - _r * _r))))
ORDER = sorted(range(48), key=lambda i: (i * 29) % 48)


def basis(n):
    a = n.orthogonal().normalized()
    return a, n.cross(a), n


def finish(p, kind):
    """Usuwa ściany zakryte ze wszystkich stron, liczy okluzję wierzchołków i zapisuje kolor = odcień x okluzja."""
    bm = p.bm
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
    bm.normal_update()
    skip = {i for i, m in enumerate(p.mats) if m in (FLAME,)}
    two = {i for i, m in enumerate(p.mats) if m in CLOTHS}
    solid = [f for f in bm.faces if f.material_index not in skip]
    ix = {v: i for i, v in enumerate(bm.verts)}
    tree = BVHTree.FromPolygons([v.co for v in bm.verts], [[ix[v] for v in f.verts] for f in solid])
    size = max(max(v.co[i] for v in bm.verts) - min(v.co[i] for v in bm.verts) for i in range(3))
    reach = min(0.55, 0.45 * size)
    cast = tree.ray_cast

    def plane(o, d):                                        # odległość do podłogi albo ściany
        t = 1e9
        if kind == "f" and d.z < -1e-6:
            t = -o.z / d.z
        elif kind == "w" and d.y > 1e-6:
            t = -o.y / d.y
        return t if t > 0 else 0.0

    def seen(o, n):
        a, b, c = basis(n)
        o = o + n * 0.0012
        for i in ORDER:
            h = HEMI[i]
            d = a * h[0] + b * h[1] + c * h[2]
            if plane(o, d) > 100 and cast(o, d, 60.0)[0] is None:
                return True
        return False
    dead = []
    for f in bm.faces:
        if f.material_index in skip:
            continue
        c = f.calc_center_median()
        spots = [c] + [c.lerp(v.co, 0.93) for v in f.verts] + [c.lerp((f.verts[i].co + f.verts[i - 1].co) / 2, 0.93) for i in range(len(f.verts))]
        if f.calc_area() > 0.01:                             # duże ściany: gęstsza siatka próbek, także tuż przy krawędzi
            vs = [v.co for v in f.verts]
            spots += [c.lerp(vs[i].lerp(vs[i - 1], t), k) for i in range(len(vs)) for t in (0, 0.25, 0.5, 0.75) for k in (0.5, 0.985)]
        sides = (f.normal, -f.normal) if f.material_index in two else (f.normal,)
        if f.calc_area() < 1e-9 or not any(seen(o, n) for n in sides for o in spots):
            dead.append(f)
    bmesh.ops.delete(bm, geom=dead, context="FACES")
    lay = bm.loops.layers.float_color.new("Col")
    cosl = math.cos(math.radians(SHARP_DEG))

    def occl(o, n):
        a, b, c = basis(n)
        o = o + n * 0.003
        s = 0.0
        for i in range(0, 48, 2):
            h = HEMI[i]
            d = a * h[0] + b * h[1] + c * h[2]
            hit = cast(o, d, reach)[3]
            t = min(hit if hit is not None else 1e9, plane(o, d) * 1.6)
            if t < reach:
                s += 1 - t / reach
        return s / 24
    for v in bm.verts:
        ls = list(v.link_loops)
        val = [1.0 if l.face.material_index in skip else 1 - occl(v.co.lerp(l.face.calc_center_median(), 0.22), l.face.normal) for l in ls]
        soft = all(ls[0].face.normal.dot(l.face.normal) > cosl for l in ls)
        if soft and ls:
            m = sum(val) / len(val)
            val = [m] * len(val)
        for l, a in zip(ls, val):
            k = 0.30 + 0.70 * a ** 1.25
            t = l.face[p.tone]
            l[lay] = (t.x * k, t.y * k, t.z * k, 1.0)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.normal_update()
    for f in bm.faces:
        f.smooth = True
    for e in bm.edges:
        e.smooth = len(e.link_faces) == 2 and e.calc_face_angle(0) <= math.radians(SHARP_DEG)


def mat(name):
    m = bpy.data.materials.get(name)
    if m:
        return m
    col, metal, rough, emit = SLOTS[name]
    lin = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in col]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes.get("Principled BSDF")
    b.inputs["Base Color"].default_value = (*lin, 1)
    b.inputs["Metallic"].default_value = metal
    b.inputs["Roughness"].default_value = rough
    if emit:
        b.inputs["Emission Color"].default_value = (*lin, 1)
        b.inputs["Emission Strength"].default_value = emit
    m.use_backface_culling = name not in CLOTHS
    return m


def export(name, p):
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o, do_unlink=True)
    w, d, h, kind = SIZES[name]
    p.bm.normal_update()
    lo = [min(v.co[i] for v in p.bm.verts) for i in range(3)]
    hi = [max(v.co[i] for v in p.bm.verts) for i in range(3)]
    k = [t / max(1e-6, hi[i] - lo[i]) for i, t in enumerate((w, d, h))]
    warn = "" if all(0.9 < q < 1.11 for q in k) else "  !!! ROZMIAR %.3f x %.3f x %.3f" % tuple(hi[i] - lo[i] for i in range(3))
    mv = [-(lo[0] + hi[0]) / 2, -(lo[1] + hi[1]) / 2 if kind != "w" else -hi[1], {"f": -lo[2], "h": -hi[2], "w": 0.0}[kind]]
    if max(abs(q) for q in mv) > 0.06:
        warn += "  !!! PRZESUNIĘCIE %.3f %.3f %.3f" % tuple(mv)
    T = Matrix.Diagonal((*k, 1)) @ Matrix.Translation(mv)
    p.bm.transform(T)
    finish(p, kind)
    tris = len(p.bm.faces)
    cost = {}                                               # ile trójkątów daje który wiersz generatora
    for f in p.bm.faces:
        cost[f[p.src]] = cost.get(f[p.src], 0) + 1
    me = bpy.data.meshes.new(name)
    p.bm.to_mesh(me)
    p.bm.free()
    for m in p.mats:
        me.materials.append(mat(m))
    me.color_attributes.active_color = me.color_attributes["Col"]
    o = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(o)
    mod = o.modifiers.new("WeightedNormal", "WEIGHTED_NORMAL")     # duże ściany płaskie, zaokrąglenie na fazach
    mod.keep_sharp = True
    mod.weight = 90
    for n, q in p.marks:
        e = bpy.data.objects.new(n, None)
        e.location = T @ q
        bpy.context.scene.collection.objects.link(e)
    for i, (c, s) in enumerate(p.cols):
        cm = bpy.data.meshes.new("col%d" % i)
        b = bmesh.new()
        bmesh.ops.create_cube(b, size=1.0, matrix=Matrix.Translation(c) @ Matrix.Diagonal((*s, 1)))
        b.to_mesh(cm)
        b.free()
        co = bpy.data.objects.new("col%d-convcolonly" % i, cm)
        bpy.context.scene.collection.objects.link(co)
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, name + ".glb"), export_format="GLB", export_yup=True, export_apply=True, export_normals=True,
                              export_vertex_color="NAME", export_vertex_color_name="Col", export_all_vertex_colors=False, export_lights=False, export_cameras=False)
    if tris > (3500 if name in BIG else 1500):
        warn += "  !!! BUDŻET wiersz:trójkąty " + " ".join("%d:%d" % q for q in sorted(cost.items(), key=lambda q: -q[1])[:14])
    print("[castle] %-18s %5d trójkątów  %.2f x %.2f x %.2f  z %.2f..%.2f  marks %d  col %d%s" % (name, tris, w, d, h, (lo[2] + mv[2]) * k[2], (hi[2] + mv[2]) * k[2], len(p.marks), len(p.cols), warn))


PROPS = {}


def prop(f):
    PROPS[f.__name__] = f
    return f


# --- wspólne kształty mebli --------------------------------------------------------------------------------------------
def pillow(p, c, w, d, h, m, n=6, r=None, puff=4.0, tone=1.0):
    """Poduszka: wypukła góra opadająca do krawędzi; spód leży na meblu."""
    R = r or Matrix.Identity(3)
    c = Vector(c)
    ph = rnd.uniform(0, 6)

    def P(u, v):
        x, y = 2 * u - 1, 2 * v - 1
        k = (1 - abs(x) ** puff) * (1 - abs(y) ** puff)
        pin = 1 - 0.05 * (1 - x * x) * abs(y) - 0.05 * (1 - y * y) * abs(x)
        return c + R @ V(x * w / 2 * pin, y * d / 2 * pin, h * max(0.02, k) ** 0.5 * (1 + 0.06 * math.sin(5 * x + ph) * math.cos(4 * y)))
    p.grid(P, n, n, m, (0, 0, w / 2, d / 2), tone, world=True)


def turned(p, at, h, rad, m=OAK, segs=8, r=None):
    """Toczona noga albo tralka."""
    q = [(1.0, 0), (1.0, 0.1), (0.55, 0.15), (1.0, 0.36), (0.5, 0.75), (0.7, 0.8), (1.0, 0.88), (1.0, 1.0)]
    p.lathe([(a * rad, b * h) for a, b in q], m, at, segs, r)


def books_row(p, x0, x1, z, clear, front, depth=(0.19, 0.26), gap=0.18):
    """Rząd książek na półce od x0 do x1; część pochylona, czasem stos leżących."""
    x = x0 + rnd.uniform(0, 0.02)
    lean_ok = False
    while x < x1 - 0.03:
        q = rnd.random()
        if q < 0.03 and x1 - x > 0.34:                      # stos leżących
            zz = z
            for _ in range(rnd.choice((2, 2, 3))):
                w, h = rnd.uniform(0.19, 0.24), rnd.uniform(0.035, 0.06)
                if zz + h > z + clear - 0.02:
                    break
                p.book((x + 0.13, front + 0.14, zz), w, rnd.uniform(0.25, 0.29), h, rot(0, 0, 90 + rnd.uniform(-7, 7)), (rnd.uniform(0.6, 1), rnd.uniform(0.4, 0.7), rnd.uniform(0.35, 0.6)))
                zz += h
            x += 0.29
            lean_ok = False
        elif q < 0.045 + gap * 0.35 and lean_ok:
            x += rnd.uniform(0.05, 0.13)
            lean_ok = False
        else:
            w = rnd.choice((0.05, 0.06, 0.07, 0.08, 0.095, 0.11))
            h = min(clear * rnd.uniform(0.66, 0.93), 0.40)
            d = rnd.uniform(*depth)
            if x + w > x1:
                break
            a = 0.0
            if lean_ok and rnd.random() < 0.10 and x + w + h * 0.2 < x1:
                a = rnd.uniform(-11, -7)                    # oparta o sąsiadkę po lewej
                x += h * math.sin(math.radians(-a))
                p.spine((x + w / 2 * math.cos(math.radians(a)), front + rnd.uniform(0, 0.02) + d / 2, z + w / 2 * abs(math.sin(math.radians(a)))), w, d, h, rnd.randrange(16), rot(0, a, 0))
                x += w + 0.006
            else:
                p.spine((x + w / 2, front + rnd.uniform(0, 0.025) + d / 2, z), w, d, h, rnd.randrange(16))
                x += w + rnd.uniform(0.0, 0.003)
            lean_ok = True


def scroll(p, a, b, rad, tone=1.0, band=True):
    """Zwój pergaminu z przewiązką."""
    a, b = Vector(a), Vector(b)
    p.tube([a, b], rad, PAPER, 6, tone=tone)
    for q in (a, b):
        n = (q - (a + b) / 2).normalized()
        p.disc(q + n * 0.0008, rad * 0.55, PAPER, n, 6, 0.45)
    if band:
        c = (a + b) / 2
        n = (b - a).normalized() * 0.008
        p.tube([c - n, c + n], rad * 1.12, RED, 6)


# --- światło ---------------------------------------------------------------------------------------------------------
@prop
def wall_torch(p):
    """Kosz żelazny na wygiętym ramieniu, w nim smolna pochodnia; punkt mocowania = środek blachy."""
    plate = [(-0.05, -0.012, -0.2), (0.05, -0.012, -0.2), (0.062, -0.012, 0.0), (0.05, -0.012, 0.1), (0, -0.012, 0.16), (-0.05, -0.012, 0.1), (-0.062, -0.012, 0.0)]
    plate = [(0, -0.0, -0.25)] + plate[1:]
    plate = [V(x, 0, z) for x, _, z in ((0, 0, -0.26), (0.045, 0, -0.19), (0.06, 0, -0.04), (0.045, 0, 0.08), (0, 0, 0.15), (-0.045, 0, 0.08), (-0.06, 0, -0.04), (-0.045, 0, -0.19))]
    p.prism(plate, (0, -0.014, 0), IRON, 0.005)
    for q in ((0, 0.105), (0, -0.215), (0.03, 0.03), (-0.03, 0.03)):
        p.stud((q[0], -0.014, q[1]), -Y, 0.012, IRON, 5)
    b = V(0, -0.235, 0.05)                                    # spód kosza
    p.strap(bez((0, -0.01, -0.13), (0, -0.12, -0.23), (0, -0.25, -0.16), b, 7), 0.03, 0.014, IRON, X)
    p.strap([V(0, -0.075, -0.175)] + arc((0, -0.10, -0.105), 0.042, 250, -20, 6, "yz"), 0.022, 0.008, IRON, X)
    p.strap(bez((0, -0.012, 0.02), (0, -0.07, 0.04), (0, -0.13, 0.0), (0, -0.185, -0.105), 4), 0.02, 0.01, IRON, X)
    p.lathe([(0.012, -0.21), (0.02, -0.2), (0.024, -0.02), (0.036, 0.0), (0.042, 0.06)], OAK, b, 7, wob=0.05)
    p.lathe([(0.02, -0.015), (0.05, 0.005), (0.058, 0.03), (0.05, 0.03)], IRON, b, 8)
    for zz, rr in ((0.105, 0.078), (0.17, 0.09)):
        p.ring(b + V(0, 0, zz), rr, 0.0075, IRON, Z, 10, 4)
    for i in range(6):
        a = i * TAU / 6 + 0.3
        d = V(math.cos(a), math.sin(a), 0)
        p.strap([b + d * 0.05 + V(0, 0, 0.012), b + d * 0.082 + V(0, 0, 0.09), b + d * 0.094 + V(0, 0, 0.17), b + d * 0.083 + V(0, 0, 0.235), b + d * 0.099 + V(0, 0, 0.28)], 0.015, 0.007, IRON, d.cross(Z))
    p.lathe([(0.05, 0.05), (0.072, 0.1), (0.066, 0.15), (0.03, 0.185), (0, 0.19)], EMBER, b, 8, wob=0.12)
    for i in range(3):
        a = i * TAU / 3 + 0.9
        p.beam(b + V(math.cos(a) * 0.04, math.sin(a) * 0.04, 0.08), b + V(math.cos(a + 1.2) * 0.035, math.sin(a + 1.2) * 0.035, 0.235), 0.024, 0.026, CHAR, 0)
    p.mark("MARK_flame", b + V(0, 0, 0.30))


@prop
def wall_sconce(p):
    """Mosiężny kinkiet na dwie świece; punkt mocowania = środek tarczki."""
    n = 12
    rim = [V(math.cos(i * TAU / n) * 0.066, 0, math.sin(i * TAU / n) * 0.095 + 0.0) for i in range(n)]
    p.prism(rim, (0, -0.012, 0), GOLD, 0.005)
    p.lathe([(0.05, 0.0), (0.045, 0.012), (0.03, 0.018), (0.034, 0.028), (0.018, 0.05), (0.022, 0.06), (0, 0.072)], GOLD, (0, -0.01, 0), 9, frame(-Y), squash=(1, 1.35))
    for a in (90, 270):
        p.stud((0, -0.012, 0.074 * math.sin(math.radians(a))), -Y, 0.008, IRON, 5)
    for i, s in enumerate((-1, 1)):
        e = V(s * 0.108, -0.205, 0.012)
        p.tube(bez((s * 0.012, -0.045, -0.005), (s * 0.03, -0.17, -0.14), (s * 0.115, -0.25, -0.14), e, 7), [0.011, 0.010, 0.009, 0.0085, 0.008, 0.008, 0.009, 0.011], GOLD, 5)
        p.tube([V(s * (0.052 + 0.024 * math.cos(math.radians(a))), -0.115, -0.045 + 0.024 * math.sin(math.radians(a))) for a in range(250, -40, -48)], [0.007, 0.0065, 0.006, 0.0055, 0.005, 0.0045, 0.004], GOLD, 4)
        p.lathe([(0.012, -0.004), (0.02, 0.004), (0.042, 0.014), (0.043, 0.021), (0.024, 0.014), (0.0215, 0.034), (0.016, 0.034)], GOLD, e, 9)
        p.candle(e + V(0, 0, 0.016), 0.15 if s < 0 else 0.122, 0.0145, "MARK_flame_%d" % (i + 1), 7)


@prop
def lantern_hanging(p):
    """Żelazna latarnia sześcioboczna na łańcuchu; hak w (0, 0, 0)."""
    p.chain([(0, 0, 0), (0, 0, -0.23)], 0.065, 0.034, 0.0048, sides=4, seg=3)
    p.ring((0, 0, -0.245), 0.026, 0.005, IRON, X, 9, 4)
    R, z0, z1 = 0.135, -0.645, -0.36
    p.lathe([(0.186, z1 - 0.005), (0.18, z1 + 0.012), (0.115, z1 + 0.045), (0.055, z1 + 0.065), (0.05, z1 + 0.085), (0.02, z1 + 0.1), (0, z1 + 0.102)], IRON, segs=6, phase=TAU / 12)
    p.lathe([(0, z1 - 0.004), (0.18, z1 - 0.004)], IRON, segs=6, phase=TAU / 12, tone=0.35)
    p.lathe([(0.03, z0 - 0.055), (0.05, z0 - 0.035), (0.135, z0 - 0.022), (0.155, z0), (0.15, z0 + 0.012), (0, z0 + 0.012)], IRON, segs=6, phase=TAU / 12)
    for i in range(6):
        a = i * TAU / 6 + TAU / 12
        d = V(math.cos(a), math.sin(a), 0)
        q = V(math.cos(a + TAU / 6), math.sin(a + TAU / 6), 0)
        p.beam(d * R + V(0, 0, z0), d * R + V(0, 0, z1), 0.014, 0.014, IRON, 0, d)
        for z in (z0 + 0.05, z1 - 0.055):
            p.beam(d * R + V(0, 0, z), q * R + V(0, 0, z), 0.005, 0.009, IRON, 0)
        if i % 2 == 0:                                        # skośna krata co drugi bok
            p.beam(d * R + V(0, 0, z0 + 0.05), q * R + V(0, 0, z1 - 0.055), 0.005, 0.007, IRON, 0)
            p.beam(q * R + V(0, 0, z0 + 0.05), d * R + V(0, 0, z1 - 0.055), 0.005, 0.007, IRON, 0)
        p.stud(d * 0.16 + V(0, 0, z1 + 0.012), d * 0.4 + Z, 0.011, IRON, 5)
    p.lathe([(0.05, 0), (0.055, 0.014), (0.036, 0.008)], IRON, (0, 0, z0 + 0.012), 8)
    p.candle((0, 0, z0 + 0.014), 0.115, 0.027, "MARK_flame", 9, 3, 0.07)


@prop
def candles_cluster(p):
    """Grupa siedmiu ogarków w rozlanym wosku na żelaznej tacy."""
    p.lathe([(0.14, 0), (0.17, 0.006), (0.175, 0.014), (0.163, 0.012), (0.155, 0.008), (0, 0.008)], IRON, segs=14, wob=0.02)
    p.lathe([(0.135, 0.008), (0.12, 0.018), (0.07, 0.024), (0, 0.026)], WAX, segs=11, wob=0.13)
    spots = [(0.012, 0.03, 0.172, 0.031), (-0.07, 0.035, 0.13, 0.026), (0.075, 0.05, 0.105, 0.028), (-0.035, -0.055, 0.082, 0.029), (0.055, -0.045, 0.125, 0.022), (-0.1, -0.03, 0.05, 0.025), (0.105, -0.01, 0.045, 0.024)]
    for i, (x, y, h, r) in enumerate(spots):
        lit = i in (0, 1, 2, 4)
        p.candle((x, y, 0.012), h, r, "MARK_flame" if i == 0 else None, 8, 3 if i < 4 else 1, 0.055 if lit else 0)
    for a in (0.4, 2.2, 3.9, 5.2):
        p.blob((math.cos(a) * 0.125, math.sin(a) * 0.125, 0.014), (0.05, 0.035, 0.014), WAX, 0.1, 0 if a > 1 else 1)


@prop
def chandelier(p):
    """Koło dębowe okute żelazem, 12 świec, cztery cięgna z długich ogniw; hak w (0, 0, 0)."""
    z = -1.56
    R = 0.985
    n = 20
    circ = lambda r, zz: [V(math.cos(i * TAU / n) * r, math.sin(i * TAU / n) * r, zz) for i in range(n)]
    p.sweep(circ(R, z), [(-0.05, -0.028), (0.05, -0.028), (0.05, 0.028), (-0.05, 0.028)], OAK, side=Z, closed=True)
    for zz in (-0.034, 0.034):
        p.sweep(circ(R, z + zz), [(-0.012, -0.034), (0.012, -0.034), (0.012, 0.034), (-0.012, 0.034)], IRON, side=Z, closed=True)
    for i in range(12):
        a = i * TAU / 12
        d = V(math.cos(a), math.sin(a), 0)
        q = d * (R + 0.045) + V(0, 0, z + 0.05)
        p.lathe([(0.016, -0.03), (0.057, 0.014), (0.026, 0.014), (0.021, 0.036)], IRON, q, 6)
        p.candle(q + V(0, 0, 0.018), rnd.uniform(0.1, 0.165), 0.018, "MARK_flame_%d" % (i + 1), 6, 0 if i % 2 else 1, wick=False)
        d.rotate(Matrix.Rotation(TAU / 24, 3, "Z"))
        p.stud(d * (R + 0.029) + V(0, 0, z), d, 0.02, IRON, 6)
    for i in range(2):                                        # krzyżak: dwa płaskowniki z wolutami
        a = i * TAU / 4 + TAU / 8
        d = V(math.cos(a), math.sin(a), 0)
        s = d.cross(Z)
        p.strap([d * -R + V(0, 0, z), d * -0.5 + V(0, 0, z + 0.015), V(0, 0, z + 0.03), d * 0.5 + V(0, 0, z + 0.015), d * R + V(0, 0, z)], 0.05, 0.016, IRON, s)
        for g in (-1, 1):
            c = d * g * 0.62 + V(0, 0, z + 0.085)
            pts = [c + d * g * math.cos(math.radians(t)) * k + V(0, 0, math.sin(math.radians(t)) * k) for t, k in ((-90, 0.075), (-20, 0.075), (50, 0.07), (120, 0.06), (200, 0.048), (290, 0.032))]
            p.strap([d * g * 0.36 + V(0, 0, z + 0.03)] + pts, 0.022, 0.009, IRON, s)
            e = d * g * (R - 0.02) + V(0, 0, z + 0.05)
            p.ring(e, 0.03, 0.007, IRON, s, 7, 3)
            top = d * g * 0.05 + V(0, 0, -0.47)
            p.chain([e + V(0, 0, 0.02), top], 0.235, 0.045, 0.0085, sides=3, seg=2)
    p.lathe([(0, z - 0.17), (0.02, z - 0.155), (0.012, z - 0.13), (0.055, z - 0.1), (0.075, z - 0.05), (0.05, z - 0.01), (0.03, z + 0.03), (0.045, z + 0.07), (0.018, z + 0.12), (0.034, z + 0.2), (0, z + 0.24)], GOLD, segs=8)
    p.ring((0, 0, -0.45), 0.062, 0.011, IRON, Z, 9, 4)
    p.lathe([(0.0, -0.475), (0.035, -0.44), (0, -0.39)], IRON, segs=7)
    p.chain([(0, 0, 0), (0, 0, -0.4)], 0.115, 0.055, 0.0095, sides=4, seg=2)


@prop
def candelabra(p):
    """Stojący świecznik na pięć świec, trójnóg na lwich łapach."""
    for i in range(3):
        a = i * TAU / 3 - TAU / 4
        d = V(math.cos(a), math.sin(a), 0)
        p.strap(bez((0, 0, 0.30), d * 0.05 + V(0, 0, 0.12), d * 0.14 + V(0, 0, 0.20), d * 0.225 + V(0, 0, 0.035), 6), 0.034, 0.018, IRON, d.cross(Z))
        p.blob(d * 0.238 + V(0, 0, 0.024), (0.07, 0.055, 0.05), IRON, 0.05, 1, rot(0, 0, math.degrees(a)), flat=0.05)
        c = d * 0.085 + V(0, 0, 0.262)
        p.strap([c + d * math.cos(math.radians(t)) * k + V(0, 0, math.sin(math.radians(t)) * k) for t, k in ((200, 0.06), (130, 0.05), (60, 0.045), (-10, 0.04), (-80, 0.033), (-150, 0.025))], 0.02, 0.008, IRON, d.cross(Z))
    p.lathe([(0.03, 0.17), (0.05, 0.2), (0.02, 0.29), (0.017, 0.62), (0.045, 0.69), (0.017, 0.76), (0.0155, 1.12), (0.044, 1.19), (0.014, 1.27), (0.014, 1.43)], IRON, segs=8)
    p.ring((0, 0, 1.19), 0.044, 0.008, GOLD, Z, 9, 4)
    ends = [(V(0, 0, 1.43), 0.165)]
    for i in range(4):
        a = i * TAU / 4
        d = V(math.cos(a), math.sin(a), 0)
        e = d * 0.252 + V(0, 0, 1.35)
        p.tube(bez((0, 0, 1.17), d * 0.12 + V(0, 0, 1.02), d * 0.28 + V(0, 0, 1.12), e, 6), [0.012, 0.0115, 0.011, 0.0105, 0.010, 0.010, 0.012], IRON, 4)
        c = d * 0.115 + V(0, 0, 1.165)
        p.tube([c + d * math.cos(math.radians(t)) * 0.036 + V(0, 0, math.sin(math.radians(t)) * 0.036) for t in range(-100, 200, 60)], [0.009, 0.008, 0.007, 0.006, 0.004], IRON, 3)
        ends.append((e, rnd.uniform(0.12, 0.17)))
    for i, (e, h) in enumerate(ends):
        p.lathe([(0.013, -0.012), (0.051, 0.014), (0.027, 0.012), (0.024, 0.036), (0.019, 0.036)], IRON, e, 8)
        p.candle(e + V(0, 0, 0.016), h, 0.018, "MARK_flame_%d" % (i + 1), 6, 1, wick=False)


# --- sala ------------------------------------------------------------------------------------------------------------
@prop
def fireplace_great(p):
    """Wielki kominek: węgary z półkolumnami, rzeźbione nadproże, okap z herbem, głębokie palenisko z żarem."""
    W, D = 1.62, 0.5
    yb, yf = 0.55, -0.42
    p.box((0, 0, 0.06), (3.4, 1.1, 0.12), STONE, ch=0.02, jit=0.004)                   # płyta podstawy
    for s in (-1, 1):
        z = 0.12
        for k, h in enumerate((0.54, 0.46, 0.54)):                        # węgary z ciosów
            w = 0.60 if k % 2 == 0 else 0.54
            p.box((s * (1.58 - w / 2), 0.06 + (k % 2) * 0.01, z + h / 2), (w, 0.95 - (k % 2) * 0.02, h - 0.008), STONE, ch=0.016, jit=0.005, ends=False, grain=Z)
            z += h
        x = s * 1.29
        p.box((x, yf - 0.02, 0.21), (0.32, 0.17, 0.18), MARBLE, ch=0.02)
        p.lathe([(0.125, 0.30), (0.135, 0.33), (0.095, 0.37), (0.086, 1.22), (0.105, 1.245), (0.092, 1.27), (0.165, 1.47)], MARBLE, (x, yf + 0.01, 0), 6, a0=170, a1=370)
        p.box((x, yf - 0.03, 1.53), (0.38, 0.24, 0.13), MARBLE, ch=0.018)
        for a in (-45, 45):                                                        # liście kapitelu
            d = rot(0, 0, a) @ V(0, -1, 0)
            b = V(x, yf + 0.01, 0)
            p.strap([b + d * 0.09 + V(0, 0, 1.28), b + d * 0.185 + V(0, 0, 1.41)], 0.075, 0.02, MARBLE, d.cross(Z))
    # nadproże: spłaszczony ostrołuk od dołu, kliniec i płaskorzeźba
    top, x1 = 2.0, 1.6
    ar = gothic(1.98, 0.0, 0.30, 4)[1:-1]
    poly = [V(-x1, 0, 1.6), V(-0.99, 0, 1.6)] + [V(q.x, 0, 1.6 + q.z) for q in ar[1:-1]] + [V(0.99, 0, 1.6), V(x1, 0, 1.6), V(x1, 0, top), V(-x1, 0, top)]
    p.prism([V(q.x, -0.47, q.z) for q in poly], (0, 0.95, 0), MARBLE, 0.018, X)
    p.tube([V(q.x, -0.475, 1.585 + q.z) for q in ar], 0.022, MARBLE, 4, tone=0.9)
    for s in (-1, 1):                                                                 # wieże z godła na nadprożu
        tower_motif(p, (s * 1.29, -0.468, 1.800), 0.32, tone=0.62)
    # półka i okap
    p.box((0, -0.02, 2.045), (3.36, 1.06, 0.09), MARBLE, ch=0.024)
    p.box((0, 0.0, 2.115), (3.18, 0.96, 0.06), OAK, ch=0.012, ends=False)
    hood = [V(-1.42, 0, 2.14), V(1.42, 0, 2.14), V(1.02, 0, 3.42), V(-1.02, 0, 3.42)]
    v = [V(q.x, yb, q.z) for q in hood] + [V(-1.42, -0.36, 2.14), V(1.42, -0.36, 2.14), V(1.02, 0.02, 3.42), V(-1.02, 0.02, 3.42)]
    p.add(v, [[4, 5, 6, 7], [5, 1, 2, 6], [0, 4, 7, 3], [3, 7, 6, 2]], STONE, centre=(0, 0.2, 2.7))
    for s in (-1, 1):                                                                 # narożne ciosy okapu
        n = 3
        for i in range(n):
            t0, t1 = i / n, (i + 0.94) / n
            a0 = V(s * lerp(1.42, 1.02, t0), lerp(-0.36, 0.02, t0), lerp(2.14, 3.42, t0))
            a1 = V(s * lerp(1.42, 1.02, t1), lerp(-0.36, 0.02, t1), lerp(2.14, 3.42, t1))
            p.beam(a0 - V(s * 0.06, -0.06, 0), a1 - V(s * 0.06, -0.06, 0), 0.17 if i % 2 else 0.22, 0.17, MARBLE, 0.016, (0, -1, 0.3), ends=False)
    p.box((0, 0.27, 3.46), (2.2, 0.56, 0.09), MARBLE, ch=0.02)
    p.box((0, 0.26, 3.55), (2.34, 0.58, 0.1), MARBLE, ch=0.026)
    a = math.degrees(math.atan2(0.38, 1.28))
    p.shield((0, -0.185, 2.76), 0.74, 0.86, bulge=0.07, rim=MARBLE, r=rot(-a, 0, 0), rimr=0.026, back=False, nu=4, nv=5, sides=4)
    # palenisko: osmalone ściany, żar, kłody na wilkach
    soot = 0.2
    q = [V(-1.07, -0.36, 0.13), V(-0.78, 0.46, 0.13), V(0.78, 0.46, 0.13), V(1.07, -0.36, 0.13)]
    for i in range(3):
        u, w = q[i], q[i + 1]
        p.add([u, w, w + V(0, 0, 1.85), u + V(0, 0, 1.85)], [[0, 1, 2, 3]], MARBLE, tone=soot, centre=(0, -4, 1) if i == 1 else (0, 0, 1))
        for f in list(p.bm.faces)[-1:]:
            if f.normal.dot(V(0, 0, 0.8) - f.calc_center_median()) < 0:
                f.normal_flip()
    p.add([q[0], q[3], q[2], q[1]], [[0, 1, 2, 3]], MARBLE, tone=0.16, vary=0)
    p.add([e + V(0, 0, 1.84) for e in q], [[0, 1, 2, 3]], MARBLE, tone=0.1, vary=0, centre=(0, 0, 9))
    p.grid(lambda u, v: V((u - 0.5) * 1.35, -0.2 + v * 0.58, 0.135 + 0.12 * (1 - (2 * u - 1) ** 2) ** 0.7 * (1 - (2 * v - 1) ** 2) ** 0.6 * (0.75 + 0.35 * math.sin(u * 23 + v * 9))), 8, 3, EMBER, (0, 0, 0.68, 0.29), world=True)
    for s in (-1, 1):                                                                 # wilki (żelazne podpory)
        x = s * 0.5
        p.beam((x, -0.33, 0.27), (x, 0.36, 0.27), 0.03, 0.035, IRON)
        p.lathe([(0.03, 0.13), (0.018, 0.18), (0.017, 0.5), (0.045, 0.575), (0, 0.635)], IRON, (x, -0.34, 0), 5)
        p.beam((x - 0.1, -0.34, 0.145), (x + 0.1, -0.34, 0.145), 0.03, 0.03, IRON, 0)
    logs = [((-0.68, 0.17, 0.36), (0.66, 0.21, 0.35), 0.088, OAK), ((-0.62, -0.07, 0.35), (0.7, -0.05, 0.36), 0.078, CHAR),
            ((-0.5, 0.06, 0.49), (0.6, 0.12, 0.5), 0.076, CHAR), ((-0.36, -0.22, 0.2), (0.12, 0.3, 0.62), 0.05, OAK), ((0.42, -0.24, 0.22), (0.05, 0.24, 0.62), 0.045, CHAR)]
    for a, b, r, m in logs:
        a, b = Vector(a), Vector(b)
        p.lathe([(r * 0.98, 0), (r * 0.93, (b - a).length * 0.55), (r * 0.97, (b - a).length)], m, a, 6, frame(b - a), 0.55 if m == OAK else 1.0, wob=0.08)
        for e, n in ((a, a - b), (b, b - a)):
            p.disc(e + n.normalized() * 0.001, r * 0.97, m, n, 6, 0.8)
    p.mark("MARK_flame", (0, 0.05, 0.75))
    p.col((-1.32, 0.03, 0.95), (0.6, 1.02, 1.9))
    p.col((1.32, 0.03, 0.95), (0.6, 1.02, 1.9))
    p.col((0, 0.5, 0.95), (2.1, 0.1, 1.9))
    p.col((0, 0.03, 2.6), (3.2, 1.0, 1.9))
    p.col((0, 0.05, 0.3), (1.5, 0.72, 0.6))


@prop
def bookshelf(p, H=2.4, rows=5, extras=True):
    """Regał: gzyms, cokół, bielone krawędzie, ok. 90 osobnych książek o różnej wysokości i głębokości."""
    W, D = 1.6, 0.42
    t = 0.045
    for s in (-1, 1):
        p.box((s * (W / 2 - 0.05), 0.012, (H - 0.1) / 2 + 0.05), (t, D - 0.06, H - 0.12), OAK, ch=0.007, ends=False)
        p.box((s * (W / 2 - 0.05), -D / 2 + 0.028, (H - 0.1) / 2 + 0.04), (0.066, 0.028, H - 0.16), OAK, ch=0.008, ends=False)
    for i in range(4):
        w = (W - 0.12) / 4
        p.box((-W / 2 + 0.06 + (i + 0.5) * w, D / 2 - 0.022, H / 2), (w - 0.005, 0.016 + 0.004 * (i % 2), H - 0.14), OAK, ch=0, tone=0.62)
    p.box((0, 0, 0.055), (W, D, 0.11), OAK, ch=0.014)
    p.box((0, -0.004, H - 0.085), (W - 0.05, D - 0.03, 0.05), OAK, ch=0.01, ends=False)
    p.box((0, 0, H - 0.03), (W, D, 0.06), OAK, ch=0.018)
    # ostrołukowy fryz pod gzymsem
    n = 6
    w = (W - 0.18) / n
    for i in range(n):
        ar = gothic(w - 0.03, 0.0, 0.055, 2)[1:-1]
        x = -W / 2 + 0.09 + (i + 0.5) * w
        p.prism([V(x - w / 2, -D / 2 + 0.03, H - 0.108), V(x - w / 2, -D / 2 + 0.03, H - 0.18)] + [V(x + q.x, -D / 2 + 0.03, H - 0.18 + q.z) for q in ar] + [V(x + w / 2, -D / 2 + 0.03, H - 0.18), V(x + w / 2, -D / 2 + 0.03, H - 0.108)],
                (0, 0.018, 0), OAK, 0, X, back=False)
    z0, z1 = 0.135, H - 0.16
    step = (z1 - z0) / rows
    for k in range(rows):
        z = z0 + k * step
        if k:
            p.box((0, 0.0, z - 0.017), (W - 0.13, D - 0.08, 0.034), OAK, ch=0.007, ends=False)
        a, b = -W / 2 + 0.085, W / 2 - 0.085
        clear = step - 0.036
        if extras and k == 1:                                 # czaszka i ogarek między książkami
            books_row(p, a, 0.18, z, clear, -0.155)
            p.skull((0.33, -0.07, z + 0.125), rot(0, 0, 18), 1.0)
            books_row(p, 0.48, b, z, clear, -0.155)
        elif extras and k == 3:
            for i, (y, zz) in enumerate(((-0.1, 0.03), (-0.035, 0.03), (-0.068, 0.084))):
                scroll(p, (a + 0.01 + 0.02 * (i % 2), y, z + zz), (a + 0.33 + 0.02 * (i % 3), y + 0.012, z + zz), 0.03, rnd.uniform(0.75, 1), i % 2 == 0)
            books_row(p, a + 0.42, b, z, clear, -0.155)
        else:
            books_row(p, a, b, z, clear, -0.155)
    p.col((0, 0, H / 2), (W, D, H))


@prop
def bookshelf_low(p):
    bookshelf(p, 1.1, 2, False)
    p.book((0.42, 0.0, 1.1), 0.2, 0.28, 0.05, rot(0, 0, 20), (0.8, 0.4, 0.35))


@prop
def throne(p):
    """Tron: cokół, ostrołukowe oparcie z herbem, tapicerka z guzikami, poręcze z wolutami, złote pinakle."""
    p.box((0, 0, 0.06), (1.5, 1.1, 0.12), MARBLE, ch=0.02)
    p.box((0, 0.04, 0.155), (1.26, 0.96, 0.07), MARBLE, ch=0.016)
    z0 = 0.19
    yb = 0.40
    # słupy oparcia z pinaklami
    for s in (-1, 1):
        x = s * 0.5
        p.box((x, yb, z0 + 0.96), (0.105, 0.11, 1.92), OAK, ch=0.016)
        p.box((x, yb, z0 + 0.05), (0.14, 0.145, 0.1), OAK, ch=0.014)
        p.box((x, yb, z0 + 1.93), (0.145, 0.15, 0.05), GOLD, ch=0.012)
        p.lathe([(0.055, 0), (0.06, 0.02), (0.035, 0.05), (0.05, 0.085), (0.052, 0.11), (0.03, 0.15), (0.012, 0.25), (0.017, 0.262), (0, 0.285)], GOLD, (x, yb, z0 + 1.955), 8)
        fl = [V(x - 0.024, yb - 0.056, z0 + 0.95), V(x + 0.024, yb - 0.056, z0 + 0.95), V(x + 0.024, yb - 0.056, z0 + 1.68), V(x, yb - 0.056, z0 + 1.78), V(x - 0.024, yb - 0.056, z0 + 1.68)]
        p.tube(fl, 0.006, GOLD, 3, closed=True)
    # oparcie: ostrołuk z podwójną profilacją
    g = gothic(0.9, 1.22, 0.62, 7)
    zb = z0 + 0.42
    p.prism([V(q.x, yb - 0.03, zb + q.z) for q in g], (0, 0.075, 0), OAK, 0.012, Z)
    p.tube([V(q.x * 0.965, yb - 0.035, zb + q.z * 0.985) for q in g[1:-1]], 0.02, GOLD, 5)
    p.tube([V(q.x * 0.80, yb - 0.034, zb + 0.02 + q.z * 0.86) for q in g[1:-1]], 0.012, OAK, 3)
    for i, q in enumerate(g[2:-2]):                          # żabki na łuku
        if abs(q.x) < 0.03 or i % 2:
            continue
        t = (g[2 + i + 1] - g[2 + i - 1]).normalized()
        n = V(-t.z, 0, t.x)
        n = n if n.z > 0 else -n
        c = V(q.x, yb + 0.005, zb + q.z)
        p.tube([c, c + n * 0.045 + t * 0.012, c + n * 0.075 - t * 0.012, c + n * 0.06 - t * 0.036], [0.02, 0.017, 0.013, 0.006], GOLD, 5)
    c = V(0, yb + 0.005, zb + 1.84)
    p.lathe([(0.04, -0.03), (0.045, 0.0), (0.022, 0.03), (0.05, 0.065), (0.055, 0.085), (0.02, 0.115), (0.008, 0.145), (0, 0.15)], GOLD, c, 8)
    for s in (-1, 1):
        p.tube([c + V(0, 0, 0.03), c + V(s * 0.05, 0, 0.05), c + V(s * 0.078, 0, 0.09), c + V(s * 0.06, 0, 0.105)], [0.014, 0.013, 0.009, 0.004], GOLD, 5)
    p.shield((0, yb - 0.05, z0 + 1.62), 0.33, 0.39, bulge=0.035, rimr=0.012, nu=4, back=False)
    # tapicerka oparcia: pikowana, guziki na przecięciach
    w, h, zc = 0.66, 0.76, z0 + 0.98
    btn = [((i + (0.5 if j % 2 else 0)) / 3, (j + 0.5) / 4) for j in range(4) for i in range(0, 4 if j % 2 == 0 else 3) if 0.05 < (i + (0.5 if j % 2 else 0)) / 3 < 0.95]

    def quilt(u, v):
        e = min(1.0, min(u, 1 - u) * 9) ** 0.5 * min(1.0, min(v, 1 - v) * 10) ** 0.5
        dmin = min(math.hypot((u - a) * w, (v - b) * h) for a, b in btn)
        return V((u - 0.5) * w, yb - 0.034 - 0.058 * e * min(1.0, 0.28 + dmin / 0.11), zc + (v - 0.5) * h)
    p.grid(quilt, 11, 11, RED, (0, 0, w / 2, h / 2), world=True)
    for a, b in btn:
        p.stud(quilt(a, b) + V(0, -0.001, 0), -Y, 0.013, GOLD, 5)
    fr = [V(-w / 2, yb - 0.036, zc - h / 2), V(w / 2, yb - 0.036, zc - h / 2), V(w / 2, yb - 0.036, zc + h / 2), V(-w / 2, yb - 0.036, zc + h / 2)]
    p.tube(fr, 0.014, GOLD, 5, closed=True)
    # siedzisko
    p.box((0, 0.0, z0 + 0.40), (1.0, 0.84, 0.09), OAK, ch=0.016)
    p.box((0, -0.40, z0 + 0.30), (0.86, 0.035, 0.12), OAK, ch=0.008)
    pillow(p, (0, -0.04, z0 + 0.445), 0.86, 0.72, 0.115, RED, 8)
    for s in (-1, 1):
        q = V(s * 0.42, -0.405, z0 + 0.465)
        p.tube([q, q + V(s * 0.012, -0.02, -0.03), q + V(s * 0.014, -0.024, -0.075)], [0.008, 0.013, 0.02], GOLD, 5)
    ar = gothic(0.27, 0.0, 0.085, 3)[1:-1]
    for i in range(3):                                       # ostrołukowy fartuch siedziska
        x = (i - 1) * 0.285
        p.tube([V(x + q.x, -0.42, z0 + 0.255 + q.z) for q in ar], 0.007, GOLD, 4)
    # nogi, boki, poręcze
    for s in (-1, 1):
        x = s * 0.46
        p.box((x, -0.36, z0 + 0.045), (0.12, 0.12, 0.09), OAK, ch=0.014)
        turned(p, (x, -0.36, z0 + 0.09), 0.27, 0.048)
        turned(p, (x, -0.36, z0 + 0.445), 0.27, 0.042)
        p.box((x, 0.0, z0 + 0.19), (0.028, 0.66, 0.34), OAK, ch=0.004, tone=0.8)
        for y in (-0.19, 0.0, 0.19):
            turned(p, (x, y, z0 + 0.445), 0.27, 0.024, segs=5)
        p.strap(bez((x, yb - 0.02, z0 + 0.80), (x, 0.1, z0 + 0.80), (x, -0.15, z0 + 0.70), (x, -0.40, z0 + 0.755), 6), 0.115, 0.065, OAK, X)
        pillow(p, (x, 0.03, z0 + 0.775), 0.085, 0.42, 0.035, RED, 4, rot(3, 0, 0))
        p.lathe([(0, 0), (0.055, 0), (0.063, 0.012), (0.063, 0.118), (0.055, 0.13), (0, 0.13)], OAK, (x - 0.065, -0.42, z0 + 0.745), 10, frame(X))
        for e in (-0.066, 0.066):
            p.lathe([(0.04, 0), (0.036, 0.006), (0.018, 0.005), (0.013, 0.014), (0, 0.016)], GOLD, (x + e, -0.42, z0 + 0.745), 8, frame(X * (1 if e > 0 else -1)))
    p.col((0, 0, 0.095), (1.5, 1.1, 0.19))
    p.col((0, 0.0, 0.42), (1.1, 0.86, 0.5))
    p.col((0, yb, 1.4), (1.12, 0.14, 2.3))
    for s in (-1, 1):
        p.col((s * 0.46, 0, 0.78), (0.13, 0.9, 0.36))


# --- sala: stół, krzesło, tkaniny -------------------------------------------------------------------------------------
def planks_top(p, w, d, z, t, n, m=OAK, along=X, jit=0.004, ch=0.008, clamps=True):
    """Blat z desek biegnących wzdłuż dłuższego boku, spięty listwami na końcach; góra na wysokości z."""
    pw = d / n
    for i in range(n):
        p.box((rnd.uniform(-0.008, 0.008), -d / 2 + (i + 0.5) * pw, z - t / 2 - rnd.uniform(0, 0.003)), (w - (0.17 if clamps else 0), pw - 0.004, t), m, ch=ch, ends=False, jit=jit)
    if clamps:
        for s in (-1, 1):
            p.box((s * (w / 2 - 0.05), 0, z - t / 2), (0.1, d, t + 0.006), m, ch=ch, jit=jit * 0.5, ends=False)


def trestle(p, x, d, h, m=OAK, t=0.09):
    """Koziołek stołu: profilowana deska ze stopą i poprzeczką."""
    k = d / 2
    prof = [(-0.42, 0.09), (0.42, 0.09), (0.30, 0.17), (0.17, 0.30), (0.20, 0.46), (0.34, 0.60), (0.44, 0.70), (-0.44, 0.70), (-0.34, 0.60), (-0.20, 0.46), (-0.17, 0.30), (-0.30, 0.17)]
    p.prism([V(x - t / 2, a * k * 1.6, b / 0.70 * (h - 0.06)) for a, b in prof], (t, 0, 0), m, 0.01, Z)
    p.box((x, 0, 0.05), (t * 1.5, d * 0.84, 0.1), m, ch=0.022, ends=False)
    p.box((x, 0, h - 0.035), (t * 1.3, d * 0.8, 0.07), m, ch=0.014, ends=False)


def loaf(p, c, ln=0.24, az=0.0, w=0.12):
    p.blob(Vector(c) + V(0, 0, 0.045), (ln, w, 0.1), WAX, 0.05, 1, rot(0, 0, az), (0.62, 0.36, 0.17), flat=0.05)


def apple(p, c, r=0.036, tone=(0.55, 0.10, 0.06)):
    p.lathe([(r * 0.35, -r * 0.92), (r * 0.9, -r * 0.35), (r, r * 0.2), (r * 0.6, r * 0.85), (0, r * 0.68)], WAX, Vector(c) + V(0, 0, r * 0.92), 5, tone=tone)


@prop
def long_table(p):
    """Stół biesiadny: blat z desek, trzy koziołki, zastrzał z klinami, bieżnik, zastawa dla sześciorga."""
    H = 0.73
    planks_top(p, 4.0, 1.1, H, 0.06, 4)
    for x in (-1.5, 1.5):
        trestle(p, x, 1.1, H - 0.06)
        p.box((x + math.copysign(0.085, x), 0, 0.33), (0.03, 0.05, 0.16), OAK, rot(0, 6, 0), 0.0)
    p.beam((-1.72, 0, 0.33), (1.72, 0, 0.33), 0.06, 0.13, OAK, 0.01)

    def runner(u, v):
        x = lerp(-1.92, 1.92, u)
        return V(x, (v - 0.5) * 0.36, H + 0.004 + 0.003 * math.sin(x * 9 + v * 5))
    p.grid(runner, 8, 1, RED, (0, 0, 1.92, 0.18), world=True)
    for s in (-1, 1):
        p.sweep([V(-1.92, s * 0.178, H + 0.006), V(1.92, s * 0.178, H + 0.006)], [(-0.012, 0), (0.012, 0), (0, 0.006)], GOLD, side=Y, caps=False)
    for i, x in enumerate((-1.3, 0.05, 1.35)):
        for s in (-1, 1):
            q = V(x + rnd.uniform(-0.06, 0.06), s * 0.375, H)
            p.plate(q, 0.13, MARBLE, 10, (0.56, 0.56, 0.60))
            g = q + V(0.19 * s, -s * 0.10, 0)
            if (i, s) == (1, 1):
                p.goblet(g + V(0, 0, 0.037), 0.13, GOLD, 6, rot(0, 82, 40))       # przewrócony kielich
            else:
                p.goblet(g, 0.13, GOLD, 6)
            if i != 1 or s < 0:
                if (i + s) % 2:
                    loaf(p, q + V(0, 0, 0.008), 0.15, rnd.uniform(0, 180), 0.085)
                else:
                    p.blob(q + V(0, 0, 0.038), (0.13, 0.085, 0.07), LEATHER, 0.1, 1, tone=(0.8, 0.5, 0.35), flat=0.05)
    p.pot((0.72, 0.09, H + 0.004), 0.08, 0.185, LEATHER, 7, 0.6, (0.62, 0.55, 0.5), 1)
    p.pot((-0.66, -0.05, H + 0.004), 0.08, 0.18, MARBLE, 7, 0.55, (0.5, 0.5, 0.54), 1)
    p.lathe([(0.09, 0), (0.24, 0.03), (0.235, 0.036), (0, 0.012)], MARBLE, (0.03, 0, H + 0.004), 10, squash=(1.35, 0.8), tone=(0.56, 0.56, 0.60))   # półmisek z pieczenią
    p.blob((0.03, 0, H + 0.085), (0.34, 0.2, 0.15), LEATHER, 0.08, 1, tone=(0.85, 0.5, 0.3), flat=0.04)
    for a in (0.5, 2.4, 3.6):
        apple(p, (0.03 + 0.24 * math.cos(a), 0.13 * math.sin(a), H + 0.022))
    p.col((0, 0, H - 0.05), (4.0, 1.1, 0.1))
    for x in (-1.5, 1.5):
        p.col((x, 0, 0.37), (0.16, 0.9, 0.74))


@prop
def high_chair(p):
    """Krzesło z wysokim oparciem, siedzisko i plecy obite skórą na ćwiekach."""
    H = 1.25
    for s in (-1, 1):
        x = s * 0.255
        p.beam((x, 0.235, 0), (x, 0.262, H - 0.07), 0.055, 0.055, OAK, 0.009, Y)
        p.lathe([(0.02, 0), (0.034, 0.02), (0.03, 0.045), (0, 0.075)], OAK, (x, 0.262, H - 0.075), 7)
        turned(p, (x, -0.24, 0), 0.45, 0.032, segs=7)
        p.beam((x, -0.24, 0.13), (x, 0.24, 0.15), 0.03, 0.045, OAK, 0.005)
        p.beam((x, -0.24, 0.40), (x, 0.24, 0.40), 0.036, 0.07, OAK, 0.006)
    p.beam((-0.255, -0.02, 0.14), (0.255, -0.02, 0.14), 0.03, 0.04, OAK, 0.005)
    p.beam((-0.255, -0.25, 0.40), (0.255, -0.25, 0.40), 0.036, 0.09, OAK, 0.006)
    p.box((0, -0.005, 0.452), (0.58, 0.56, 0.035), OAK, ch=0.01, ends=False)
    pillow(p, (0, -0.012, 0.468), 0.52, 0.49, 0.05, LEATHER, 5)
    g = gothic(0.46, 0.0, 0.16, 4)[1:-1]
    top = [V(q.x, 0.245, 1.04 + q.z) for q in g] + [V(0.23, 0.245, 0.98), V(-0.23, 0.245, 0.98)]
    p.prism(top, (0, 0.03, 0), OAK, 0.007, X)
    p.box((0, 0.257, 0.58), (0.46, 0.03, 0.07), OAK, ch=0.006, ends=False)

    def back(u, v):
        return V((u - 0.5) * 0.45, 0.243 - 0.028 * (1 - (2 * u - 1) ** 4) * (1 - (2 * v - 1) ** 4), 0.605 + v * 0.385)
    p.grid(back, 4, 4, LEATHER, (0, 0, 0.22, 0.19), world=True)
    p.box((0, 0.266, 0.8), (0.45, 0.012, 0.40), OAK, ch=0, tone=0.7)
    for i in range(6):
        for s in (-1, 1):
            p.stud((s * 0.212, 0.238, 0.63 + i * 0.066), -Y, 0.0095, GOLD, 5)
    for i in range(5):
        for z in (0.618, 0.977):
            p.stud(((i - 2) * 0.085, 0.238, z), -Y, 0.0095, GOLD, 5)
    p.shield((0, 0.244, 1.095), 0.095, 0.11, bulge=0.012, rim=None, nu=2, nv=5, back=False)


def swallow(u, v, d=0.085):
    """Jaskółczy ogon: (u, v) siatki -> v tkaniny; wycięcie na środkowej połowie szerokości, `d` wysokości."""
    return 1 - (1 - v) * (1 - d * max(0.0, 1 - abs(2 * u - 1) / 0.5))


def wall_cloth(p, m, w, h, folds, depth, seed, uv=(0, 0, 1, 1), nu=14, nv=12, z0=0.0, sag=0.0, y0=-0.02, tail=False):
    """Tkanina wisząca z drążka: fałdy rosną ku dołowi, brzeg dolny lekko nierówny."""
    r = random.Random(seed)
    a = [r.uniform(0, TAU) for _ in range(4)]

    def P(u, v):
        low = v == 0
        v = swallow(u, v) if tail else v
        t = 1 - v
        k = 0.35 + 0.65 * t
        y = y0 - depth * 0.5 * (1 + (0.62 * math.sin(u * TAU * folds + a[0] + t * 0.7) + 0.38 * math.sin(u * TAU * folds * 1.7 + a[1] - t * 1.1))) * k
        z = -t * h + sag * math.sin(u * math.pi) * (1 - t) * -1
        if low:
            z += 0.012 * math.sin(u * 17 + a[2]) + 0.01 * math.sin(u * 41 + a[3])
        return V((u - 0.5) * w * (1 - 0.012 * math.sin(t * 5 + a[3])), y, z0 + z)
    p.grid(P, nu, nv, m, uv, uvf=(lambda u, v: (u, swallow(u, v))) if tail else None)
    return P


def rod(p, w, z, y, m=OAK, rad=0.02, cap=GOLD):
    p.tube([V(-w / 2, y, z), V(w / 2, y, z)], rad, m, 7)
    for s in (-1, 1):
        p.lathe([(rad * 0.9, 0), (rad * 1.7, 0.012), (rad * 0.9, 0.024), (rad * 1.75, 0.05), (rad * 1.2, 0.075), (0, 0.092)], cap, (s * w / 2, y, z), 7, frame(X * s))


def _tapestry(p, m, seed):
    y = -0.04
    rod(p, 1.82, 0, y, OAK, 0.019)
    P = wall_cloth(p, m, 1.84, 2.88, 3.0, 0.05, seed, nu=16, nv=10, z0=-0.055, y0=-0.018)
    for i in range(9):                                        # szlufki na drążku
        u = 0.03 + 0.94 * i / 8
        q = P(u, 1)
        p.strap([V(q.x, y + 0.022, -0.06), V(q.x, y + 0.0235, 0.002), V(q.x, y, 0.024), V(q.x, y - 0.0235, 0.002), V(q.x, q.y - 0.002, -0.07)], 0.07, 0.003, LINEN, X, tone=(0.75, 0.6, 0.42))
    for i in range(13):                                       # frędzle
        q = P(0.02 + 0.96 * i / 12, 0)
        p.lathe([(0.004, -0.062), (0.014, -0.055), (0.009, -0.02), (0.013, -0.008), (0, 0.004)], GOLD, q, 4)
    for s in (-1, 1):
        p.strap([V(s * 0.86, 0, 0.03), V(s * 0.86, -0.03, 0.03), V(s * 0.86, -0.066, 0.0), V(s * 0.86, -0.045, -0.028), V(s * 0.86, 0, -0.022)], 0.022, 0.008, IRON, X)


@prop
def tapestry_a(p):
    """Arras na dębowym drążku; początek = oś drążka na płaszczyźnie ściany."""
    _tapestry(p, "M_Castle_Tapestry_A", 3)


@prop
def tapestry_b(p):
    _tapestry(p, "M_Castle_Tapestry_B", 8)


@prop
def tapestry_c(p):
    _tapestry(p, "M_Castle_Tapestry_C", 15)


@prop
def banner_long(p):
    """Długi proporzec na żelaznym drążku ze sznurem i chwostami; początek = oś drążka."""
    y = -0.05
    rod(p, 0.84, 0, y, IRON, 0.016)
    P = wall_cloth(p, BANNER, 0.9, 3.72, 2.0, 0.055, 5, nu=12, nv=20, z0=-0.012, y0=-0.02, tail=True)
    p.sweep([P(u / 8, 1) + V(0, -0.004, 0.0) for u in range(9)], [(-0.02, -0.004), (0.03, -0.004), (0.03, 0.006), (-0.02, 0.006)], GOLD, side=Z)
    for i in range(7):
        q = P(0.03 + 0.94 * i / 6, 0)
        p.lathe([(0.012, -0.13), (0.03, -0.115), (0.016, -0.045), (0.027, -0.025), (0.014, 0.0), (0, 0.008)], GOLD, q, 6)
    for s in (-1, 1):
        p.tube([V(s * 0.36, y - 0.018, 0), V(s * 0.38, y - 0.026, -0.02), V(s * 0.385, y - 0.028, -0.4)], 0.007, GOLD, 4)
        p.lathe([(0.012, -0.12), (0.026, -0.1), (0.014, -0.03), (0.022, -0.012), (0, 0.006)], GOLD, (s * 0.385, y - 0.026, -0.4), 6)
        p.strap([V(s * 0.40, 0, 0.03), V(s * 0.40, -0.04, 0.03), V(s * 0.40, -0.072, 0.0), V(s * 0.40, -0.05, -0.024)], 0.022, 0.008, IRON, X)


def _carpet(p, m, w, d, nu, nv, along_y, seed):
    """Dywan 2 cm: lekkie pofalowanie, opadający brzeg."""
    r = random.Random(seed)
    a = [r.uniform(0, TAU) for _ in range(3)]
    us = [0, 0.03] + [i / nu for i in range(1, nu)] + [0.97, 1]
    vs = [0, 0.012] + [i / nv for i in range(1, nv)] + [0.988, 1]

    def P(i, j):
        u, v = us[i], vs[j]
        e = i in (0, len(us) - 1) or j in (0, len(vs) - 1)
        q = 0.004 * math.sin(v * d * 2.3 + a[0]) if (w < d) else 0.004 * math.sin(u * w * 2 + a[0])
        return V((u - 0.5) * w, (v - 0.5) * d, 0.0 if e else 0.0145 + 0.0055 * math.sin(v * d * 3.1 + a[1] + u * 2) * math.sin(u * w * 2.4 + a[2])) + (V(q, 0, 0) if w < d else V(0, q, 0))
    n = len(us)
    v = [P(i, j) for j in range(len(vs)) for i in range(n)]
    faces, uvs = [], []
    for j in range(len(vs) - 1):
        for i in range(n - 1):
            q = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]
            faces.append([b * n + c for c, b in q])
            uvs.append([(us[c], vs[b]) for c, b in q])
    p.add(v, faces, m, uvs, None, 1.0, vary=0.0)


@prop
def carpet_runner(p):
    _carpet(p, CARPET, 2.0, 8.0, 6, 24, True, 4)


@prop
def rug(p):
    """Dywan komnatowy z frędzlami na krótszych bokach."""
    _carpet(p, RUG, 2.5, 1.8, 10, 8, False, 9)
    for s in (-1, 1):
        n = 44
        for i in range(n):
            y = -0.88 + 1.76 * (i + 0.5) / n
            k = rnd.uniform(-0.012, 0.012)
            f = p.add([V(s * 1.245, y - 0.012, 0.004), V(s * 1.245, y + 0.012, 0.004), V(s * (1.3 - rnd.uniform(0, 0.012)), y + k, 0.0015)], [[0, 1, 2]], LINEN, tone=0.85)
            if f[0].normal.z < 0:
                f[0].normal_flip()


# --- loch ------------------------------------------------------------------------------------------------------------
@prop
def shackles(p):
    """Kajdany: dwie blachy z kółkami, łańcuchy i obejmy; początek = środek blach na ścianie."""
    for s, ln in ((-1, 0.62), (1, 0.80)):
        x = s * 0.13
        p.box((x, -0.008, 0), (0.11, 0.016, 0.15), IRON, ch=0.005)
        for zx, zz in ((-0.038, 0.055), (0.038, 0.055), (-0.038, -0.055), (0.038, -0.055)):
            p.stud((x + zx, -0.016, zz), -Y, 0.012, IRON, 5)
        p.ring((x, -0.036, -0.015), 0.034, 0.0075, IRON, (1, 0, 0.3), 9, 4)
        a = V(x, -0.05, -0.045)
        b = V(x + s * 0.03, -0.05, -ln)
        p.chain([a, a.lerp(b, 0.5) + V(-s * 0.012, -0.012, 0), b], 0.112, 0.05, 0.0078, seg=2)
        c = b + V(0, 0, -0.065)
        sec = [(-0.02, -0.005), (0.02, -0.005), (0.02, 0.005), (-0.02, 0.005)]
        F = rot(0, s * 14, 0)
        pts = [c + F @ V(math.cos(math.radians(t)) * 0.056, math.sin(math.radians(t)) * 0.05, 0) for t in range(0, 360, 36)]
        p.sweep(pts, sec, IRON, side=F @ Z, closed=True)
        p.box(c + F @ V(s * 0.066, 0, 0), (0.03, 0.026, 0.046), IRON, F, 0.004)
        p.tube([c + F @ V(s * 0.074, -0.0, -0.034), c + F @ V(s * 0.074, 0, 0.034)], 0.006, IRON, 5)
    c = V(0.16, -0.052, -0.93)                                # długi łańcuch z obrożą
    p.chain([V(-0.13, -0.05, -0.05), V(-0.045, -0.055, -0.36), V(0.0, -0.06, -0.86)], 0.125, 0.054, 0.0085, seg=2)
    sec = [(-0.022, -0.006), (0.022, -0.006), (0.022, 0.006), (-0.022, 0.006)]
    c = V(0.0, -0.075, -0.98)
    pts = [c + V(math.cos(math.radians(t)) * 0.092, math.sin(math.radians(t)) * 0.066, 0.014 * math.cos(math.radians(t))) for t in range(0, 360, 30)]
    p.sweep(pts, sec, IRON, side=Z, closed=True)
    p.box(c + V(0, -0.07, 0), (0.036, 0.022, 0.06), IRON, ch=0.005)
    p.ring(c + V(0, 0.0, 0.05), 0.022, 0.006, IRON, X, 8, 4)


def bone(p, a, b, r, m=BONE, tone=0.95):
    """Kość długa z nasadami."""
    a, b = Vector(a), Vector(b)
    L = (b - a).length
    p.lathe([(0, -r * 0.6), (r * 1.35, 0), (r * 1.25, r * 1.2), (r * 0.62, L * 0.18), (r * 0.6, L * 0.8), (r * 1.3, L - r), (0, L + r * 0.6)], m, a, 6, frame(b - a), tone, squash=(1.0, 0.85))


@prop
def skeleton_sitting(p):
    """Szkielet więźnia siedzący pod ścianą, w strzępach koszuli, jedna ręka w kajdanie; początek na ścianie przy podłodze."""
    pel = V(0.02, -0.17, 0.10)
    top = V(0.03, -0.075, 0.60)
    sp = bez(pel, pel + V(0, 0.06, 0.18), top + V(0, 0.03, -0.18), top, 5)
    p.tube(sp, [0.026, 0.024, 0.022, 0.021, 0.02, 0.018], BONE, 5, tone=0.85)
    p.lathe([(0.035, -0.05), (0.10, 0.0), (0.12, 0.05), (0.105, 0.055), (0.05, 0.0)], BONE, pel, 8, rot(-12, 0, 0), squash=(1.15, 0.72), tone=0.9)
    for k in range(5):                                        # żebra
        z = 0.555 - k * 0.055
        w = (0.075, 0.105, 0.12, 0.122, 0.112)[k]
        d = (0.10, 0.135, 0.15, 0.15, 0.13)[k]
        c = V(0.028, -0.085 - 0.006 * k, z)
        for s in (-1, 1):
            q = [c + V(s * 0.012, 0, 0), c + V(s * w * 0.8, 0.012 - d * 0.2, 0.008), c + V(s * w, -d * 0.55, -0.022), c + V(s * w * 0.62, -d * 0.98, -0.045), c + V(s * 0.02, -d * 1.06, -0.042)]
            p.tube(q if not (k == 3 and s > 0) else q[:4], 0.0085, BONE, 3, tone=0.92)
    p.tube([V(0.028, -0.205, 0.53), V(0.028, -0.245, 0.41), V(0.028, -0.245, 0.32)], [0.016, 0.018, 0.009], BONE, 4)
    p.tube([top, V(0.055, -0.085, 0.675)], 0.017, BONE, 5)
    p.skull((0.085, -0.115, 0.765), rot(16, 24, 14), 1.0)
    sh = {-1: V(-0.135, -0.105, 0.565), 1: V(0.185, -0.105, 0.575)}
    for s in (-1, 1):
        p.tube([V(0.03, -0.18, 0.55), sh[s] + V(0, -0.02, 0.012)], 0.009, BONE, 4)
        p.blob(sh[s] + V(-s * 0.035, 0.05, -0.06), (0.085, 0.022, 0.13), BONE, 0.08, 0, rot(0, s * 14, 0))
    # lewa ręka zwieszona na udzie, prawa uniesiona w kajdanie
    e = V(-0.25, -0.17, 0.34)
    h = V(-0.17, -0.33, 0.205)
    bone(p, sh[-1], e, 0.016)
    bone(p, e, h, 0.012)
    p.tube([e + V(0.012, 0.018, -0.01), h + V(0.014, 0.012, 0)], 0.007, BONE, 4)
    e2 = V(0.335, -0.13, 0.63)
    h2 = V(0.36, -0.055, 0.845)
    bone(p, sh[1], e2, 0.016)
    bone(p, e2, h2, 0.012)
    for (w, d0, sd) in ((h, V(0.15, -0.6, -0.55), V(1, 0.2, 0)), (h2, V(0.05, -0.55, -0.55), V(1, 0, 0))):
        d0 = d0.normalized()
        for i in range(4):
            a = w + sd * (i - 1.5) * 0.014
            p.tube([a, a + d0 * 0.05 + sd * (i - 1.5) * 0.006, a + d0 * 0.085 + V(0, 0, -0.025)], [0.006, 0.005, 0.003], BONE, 3)
    p.ring(h2 + V(0, 0, -0.015), 0.034, 0.009, IRON, (0, 0.35, 1), 8, 4)
    p.chain([h2 + V(0.01, 0.015, 0.0), V(0.37, -0.012, 0.9)], 0.05, 0.03, 0.005)
    # nogi: jedna wyprostowana, druga zgięta
    hip = {-1: pel + V(-0.085, -0.02, 0.0), 1: pel + V(0.085, -0.02, 0.0)}
    k1, a1 = V(-0.24, -0.52, 0.30), V(-0.33, -0.70, 0.055)
    k2, a2 = V(0.27, -0.50, 0.085), V(0.385, -0.79, 0.05)
    for hp, k, a in ((hip[-1], k1, a1), (hip[1], k2, a2)):
        bone(p, hp, k, 0.021)
        bone(p, k, a, 0.017)
        p.tube([k + V(0.024, 0.0, -0.02), a + V(0.02, 0.004, 0.01)], 0.007, BONE, 4)
        p.blob(a + V(0, -0.045, -0.018), (0.05, 0.13, 0.045), BONE, 0.08, 0, rot(0, 0, -8 if k is k1 else 12))
    # strzępy koszuli
    r = random.Random(4)

    def rag(u, v):
        x = lerp(-0.155, 0.2, u)
        z = lerp(0.18, 0.585, v)
        b = -0.115 - 0.135 * math.sin(math.pi * min(1, max(0, (z - 0.12) / 0.5))) * (1 - (2 * u - 1) ** 2 * 0.75)
        return V(x, b - 0.014 + 0.012 * math.sin(u * 14 + v * 5), z - (0.05 * abs(math.sin(u * 9)) if v == 0 else 0))
    fs = p.grid(rag, 6, 4, LINEN, (0, 0, 0.18, 0.2), (0.42, 0.36, 0.28), world=True)
    for i in (1, 8, 9, 14, 15, 16, 20, 22):                    # dziury
        p.bm.faces.remove(fs[i])
    p.grid(lambda u, v: V(lerp(-0.15, 0.17, u), lerp(-0.42, -0.10, v), 0.115 + 0.055 * math.sin(math.pi * v) + 0.03 * math.sin(u * 7 + v * 3) + 0.05 * abs(2 * u - 1)), 5, 3, LINEN, (0, 0, 0.16, 0.16), (0.34, 0.27, 0.2), world=True)


@prop
def hanging_cage(p):
    """Żelazna klatka na więźnia, płaskowniki na nity, w środku czaszka i kości; hak w (0, 0, 0)."""
    p.chain([(0, 0, 0), (0, 0, -0.36)], 0.13, 0.06, 0.011, sides=3)
    p.ring((0, 0, -0.39), 0.045, 0.011, IRON, Y, 8, 4)
    R, n = 0.40, 8
    zt, zb = -0.86, -2.08
    p.lathe([(0.02, -0.46), (0.05, -0.45), (0.05, -0.43), (0, -0.425)], IRON, segs=6)
    for i in range(n):
        a = i * TAU / n + TAU / 16
        d = V(math.cos(a), math.sin(a), 0)
        s = d.cross(Z)
        p.strap([d * 0.02 + V(0, 0, -0.44), d * 0.22 + V(0, 0, -0.56), d * 0.37 + V(0, 0, -0.74), d * R + V(0, 0, zt), d * (R + 0.012) + V(0, 0, zb + 0.02), d * 0.33 + V(0, 0, zb - 0.045)], 0.036, 0.009, IRON, s)
    for z, r in ((zt, R + 0.012), (-1.28, R + 0.027), (-1.70, R + 0.027), (zb + 0.03, R + 0.012)):
        pts = [V(math.cos(i * TAU / 12) * r, math.sin(i * TAU / 12) * r, z) for i in range(12)]
        p.sweep(pts, [(-0.022, -0.0045), (0.022, -0.0045), (0.022, 0.0045), (-0.022, 0.0045)], IRON, side=Z, closed=True)
    for i in range(n):
        a = i * TAU / n + TAU / 16
        d = V(math.cos(a), math.sin(a), 0)
        for z in (-1.28,):
            p.stud(d * (R + 0.032) + V(0, 0, z), d, 0.013, IRON, 4)
    for i in range(6):                                         # dno z desek
        x = -0.33 + i * 0.132
        ln = 2 * math.sqrt(max(0.01, 0.385 ** 2 - (abs(x) + 0.03) ** 2))
        p.box((x, 0, zb), (0.124, ln, 0.028), OAK, ch=0, jit=0.006, tone=0.6)
    p.lathe([(0, -2.20), (0.018, -2.185), (0.05, -2.13), (0.34, zb - 0.055), (0.34, zb - 0.035)], IRON, segs=8)
    p.box((0.03, -(R + 0.036), -1.48), (0.1, 0.05, 0.13), IRON, ch=0.01)
    p.skull((0.1, 0.05, zb + 0.13), rot(-6, 10, -30), 1.0)
    bone(p, (-0.22, -0.12, zb + 0.035), (0.13, -0.19, zb + 0.035), 0.019)
    bone(p, (-0.2, 0.06, zb + 0.032), (-0.02, 0.22, zb + 0.032), 0.015)


@prop
def cell_cot(p):
    """Niska prycza na kozłach: siennik, wystające źdźbła, wytarty koc, poduszka."""
    for x in (-0.78, 0.78):
        p.beam((x, -0.34, 0.30), (x, 0.34, 0.30), 0.08, 0.075, OAK, 0.008)
        for s in (-1, 1):
            p.beam((x, s * 0.24, 0.30), (x + math.copysign(0.05, x), s * 0.335, 0.0), 0.065, 0.065, OAK, 0.007)
    for i in range(4):
        p.box((rnd.uniform(-0.03, 0.03), -0.2775 + i * 0.185, 0.352), (1.84 + rnd.uniform(-0.04, 0.04), 0.172, 0.032), OAK, ch=0.005, ends=False, jit=0.006, tone=0.8)
    ph = [rnd.uniform(0, 6) for _ in range(4)]

    def straw(u, v):
        e = (1 - abs(2 * u - 1) ** 6) * (1 - abs(2 * v - 1) ** 4)
        return V((u - 0.5) * 1.72, (v - 0.5) * 0.68, 0.368 + 0.085 * max(0.03, e) ** 0.6 * (0.8 + 0.2 * math.sin(u * 13 + ph[0]) * math.cos(v * 7 + ph[1])))
    p.grid(straw, 12, 5, STRAW, (0, 0, 0.86, 0.34), world=True)
    for i in range(46):                                        # źdźbła wystające z siennika
        a = rnd.uniform(0, TAU)
        x, y = rnd.uniform(-0.8, 0.8), rnd.choice((-1, 1)) * rnd.uniform(0.26, 0.335)
        z = 0.385 + rnd.uniform(0, 0.03)
        d = V(math.cos(a) * 0.08, math.copysign(0.05, y) + math.sin(a) * 0.03, rnd.uniform(-0.035, 0.03))
        s = d.cross(Z).normalized() * (0.006 if i % 2 else -0.006)
        p.add([V(x, y, z) - s, V(x, y, z) + s, V(x, y, z) + d], [[0, 1, 2]], STRAW)

    def blanket(u, v):
        x = lerp(-0.86, 0.12, u) + 0.05 * math.sin(v * 6)
        y = lerp(-0.385, 0.30, v)
        b = straw(min(1, max(0, x / 1.72 + 0.5)), min(0.97, max(0.03, y / 0.68 + 0.5))).z
        z = b + 0.014 + 0.012 * abs(math.sin(u * 11 + v * 4))
        if v < 0.01:
            y, z = -0.372, 0.18 + 0.03 * math.sin(u * 9)
        elif v < 0.2:
            y, z = -0.368, 0.375
        return V(x, y, z)
    p.grid(blanket, 9, 6, LINEN, (0, 0, 0.5, 0.4), (0.42, 0.34, 0.25), world=True)
    pillow(p, (0.7, 0.02, 0.435), 0.3, 0.46, 0.065, LINEN, 5, rot(0, 0, 6), tone=(0.6, 0.52, 0.4))
    p.col((0, 0, 0.22), (1.86, 0.73, 0.44))


@prop
def bucket(p):
    """Wiadro klepkowe z żelaznymi obręczami i pałąkiem opartym o brzeg."""
    n = 12
    p.lathe([(0.125, 0.0), (0.16, 0.265), (0.146, 0.265), (0.118, 0.03)], OAK, segs=n, phase=TAU / 24)
    p.disc((0, 0, 0.13), 0.134, OAK, Z, n, 0.14)
    for z, r in ((0.055, 0.1335), (0.215, 0.1545)):
        pts = [V(math.cos(i * TAU / n + TAU / 24) * r, math.sin(i * TAU / n + TAU / 24) * r, z) for i in range(n)]
        p.sweep(pts, [(-0.014, -0.005), (0.014, -0.005), (0.014, 0.005), (-0.014, 0.005)], IRON, side=Z, closed=True)
    for s in (-1, 1):
        p.box((s * 0.158, 0, 0.27), (0.016, 0.055, 0.075), OAK, ch=0.004)
        p.stud((s * 0.166, 0, 0.285), X * s, 0.011, IRON, 6)
    arcp = [V(math.cos(math.radians(t)) * 0.17, -0.035 * math.sin(math.radians(t)), 0.285 + 0.06 * math.sin(math.radians(t))) for t in range(0, 181, 20)]
    p.tube(arcp, 0.006, IRON, 4)
    p.tube([arcp[4], arcp[5]], 0.013, OAK, 6)


@prop
def warden_table(p):
    """Stół strażnika: klucze na kółku, kufel, świeca w lichtarzu, kości do gry, otwarta księga więźniów."""
    H = 0.76
    planks_top(p, 1.4, 0.8, H, 0.05, 4, clamps=False, ch=0.007)
    for x in (-0.58, 0.58):
        p.box((x, 0, H - 0.075), (0.07, 0.72, 0.05), OAK, ch=0.006, ends=False)
        for s in (-1, 1):
            p.beam((x, s * 0.30, H - 0.05), (x * 1.04, s * 0.335, 0), 0.075, 0.075, OAK, 0.01, Y)
        p.beam((x, -0.31, 0.17), (x, 0.31, 0.17), 0.04, 0.06, OAK, 0.005)
    p.beam((-0.58, 0, 0.17), (0.58, 0, 0.17), 0.05, 0.05, OAK, 0.005)
    p.open_book((-0.2, -0.12, H), 0.42, 0.29, rot(0, 0, -9))
    c = V(0.27, -0.2, H + 0.007)
    p.ring(c, 0.062, 0.005, IRON, (0.05, 0, 1), 12, 4)
    for a, ln in ((-150, 0.115), (-118, 0.125), (-86, 0.11), (-50, 0.12)):
        d = V(math.cos(math.radians(a)), math.sin(math.radians(a)), 0)
        q = c + d * 0.062
        s = d.cross(Z)
        p.ring(q + d * 0.012, 0.013, 0.0035, IRON, Z, 6, 3)
        p.beam(q + d * 0.024, q + d * ln, 0.007, 0.006, IRON, 0)
        p.box(q + d * (ln - 0.012) + s * 0.012, (0.022, 0.018, 0.005), IRON, Matrix((d, s, d.cross(s))).transposed(), 0)
    p.lathe([(0.05, 0), (0.054, 0.012), (0.048, 0.02), (0.045, 0.125), (0.049, 0.135), (0.041, 0.135), (0.039, 0.1), (0, 0.1)], OAK, (0.5, 0.06, H), 9)
    for z in (0.03, 0.105):
        p.ring((0.5, 0.06, H + z), 0.048, 0.005, IRON, Z, 9, 3)
    p.tube([V(0.545, 0.06, H + 0.115), V(0.6, 0.06, H + 0.1), V(0.595, 0.06, H + 0.05), V(0.546, 0.06, H + 0.035)], 0.009, OAK, 4)
    e = V(-0.5, 0.17, H)
    p.lathe([(0.075, 0.0), (0.085, 0.012), (0.08, 0.014), (0.03, 0.008), (0.026, 0.035), (0.02, 0.035)], IRON, e, 10)
    p.ring(e + V(-0.095, 0, 0.016), 0.02, 0.0045, IRON, Y, 7, 3)
    p.candle(e + V(0, 0, 0.012), 0.10, 0.021, "MARK_flame", 8, 3)
    for x, y, a in ((0.08, 0.2, 20), (0.13, 0.17, 65)):
        p.box((x, y, H + 0.011), (0.02, 0.02, 0.02), BONE, rot(0, 0, a), 0.003)
    p.plate((0.2, 0.13, H), 0.095, OAK, 8, 0.7)
    loaf(p, (0.2, 0.13, H + 0.006), 0.13, 30, 0.075)
    p.col((0, 0, H - 0.04), (1.4, 0.8, 0.08))
    for x in (-0.58, 0.58):
        p.col((x, 0, 0.36), (0.12, 0.72, 0.72))


@prop
def stocks(p):
    """Dyby: dwie belki z otworami na szyję i ręce, zawias, skobel z kłódką."""
    for s in (-1, 1):
        x = s * 0.68
        p.box((x, 0, 0.62), (0.13, 0.11, 1.24), OAK, ch=0.014, jit=0.004)
        p.box((x, 0, 0.04), (0.15, 0.40, 0.08), OAK, ch=0.016)
        for q in (-1, 1):
            p.beam((x, q * 0.17, 0.07), (x, q * 0.05, 0.34), 0.06, 0.055, OAK, 0.007, X)
        p.lathe([(0.05, 0), (0.055, 0.012), (0.0, 0.05)], IRON, (x, 0, 1.24), 6)
    holes = ((-0.36, 0.05), (0.0, 0.095), (0.36, 0.05))
    zc, h, t = 0.93, 0.18, 0.075
    for sg in (1, -1):
        pts = [V(-0.8, 0, zc + sg * 0.003)]
        for hx, r in holes:
            pts += [V(hx - r * math.cos(math.radians(a)), 0, zc + sg * r * math.sin(math.radians(a))) for a in (0, 36, 72, 108, 144, 180)]
        pts += [V(0.8, 0, zc + sg * 0.003), V(0.8, 0, zc + sg * h), V(-0.8, 0, zc + sg * h)]
        p.prism([q + V(0, -t / 2, 0) for q in pts], (0, t, 0), OAK, 0.008, X, tone=0.92)
    for s in (-1, 1):
        y = -t / 2
        for x in (-0.55, 0.55):
            p.box((x, s * (t / 2 + 0.004), zc), (0.05, 0.008, 0.30), IRON, ch=0)
            for z in (-0.12, 0.12):
                p.stud((x, s * (t / 2 + 0.008), zc + z), Y * s, 0.013, IRON, 5)
    p.tube([V(0.62, -0.05, zc + 0.01), V(0.62, -0.075, zc - 0.02), V(0.62, -0.05, zc - 0.05)], 0.007, IRON, 4)
    p.box((0.62, -0.085, zc - 0.07), (0.055, 0.03, 0.065), IRON, ch=0.008)
    p.col((0, 0, 0.95), (1.6, 0.16, 0.66))
    for s in (-1, 1):
        p.col((s * 0.68, 0, 0.31), (0.16, 0.4, 0.62))


# --- komnaty ----------------------------------------------------------------------------------------------------------
PEWTER = (0.56, 0.56, 0.60)                                  # cyna: marmur w chłodnym, ciemnym odcieniu


@prop
def bed_canopy(p):
    """Łoże z baldachimem: toczone słupy, rzeźbione wezgłowie z herbem, zasłony ściągnięte sznurami, narzuta, poduszki."""
    W, D, H = 1.92, 2.2, 2.46
    x0, yb, yf = 0.90, 1.03, -1.03
    for s in (-1, 1):
        for y in (yf, yb):
            p.box((s * x0, y, 0.27), (0.12, 0.12, 0.54), OAK, ch=0.016, ends=False)
            p.lathe([(0.058, 0.54), (0.03, 0.61), (0.05, 0.76), (0.028, 0.92), (0.038, 0.95), (0.034, 1.5), (0.026, 2.05), (0.046, 2.09), (0.036, 2.24)], OAK, (s * x0, y, 0), 7)
        p.box((s * x0, 0, 0.36), (0.055, 1.96, 0.22), OAK, ch=0.01, ends=False)
        p.box((s * (x0 + 0.03), 0, 0.36), (0.012, 1.7, 0.12), OAK, ch=0.005, tone=0.8)
    p.box((0, yf, 0.36), (1.7, 0.055, 0.22), OAK, ch=0.01, ends=False)
    for i in range(3):
        g = gothic(0.44, 0.0, 0.08, 3)[1:-1]
        p.tube([V((i - 1) * 0.54 + q.x, yf - 0.03, 0.34 + q.z) for q in g], 0.009, OAK, 4)
    # wezgłowie: ostrołuk z trzema płycinami i herbem
    g = gothic(1.7, 1.05, 0.42, 5)
    p.prism([V(q.x, yb - 0.02, 0.36 + q.z) for q in g], (0, 0.05, 0), OAK, 0.012, Z)
    p.tube([V(q.x * 0.97, yb - 0.026, 0.36 + q.z * 0.985) for q in g[1:-1]], 0.022, OAK, 5)
    for i in (-1, 0, 1):
        a = gothic(0.42, 0.42 if i else 0.36, 0.22, 3, yb - 0.026)
        p.tube([q + V(i * 0.53, 0, 0.82) for q in a], 0.013, OAK, 3, closed=True)
    p.shield((0, yb - 0.026, 1.58), 0.26, 0.30, bulge=0.035, rimr=0.011, nu=4, nv=5, back=False)
    # materac, prześcieradło, narzuta spływająca po bokach
    p.box((0, -0.0, 0.50), (1.68, 1.94, 0.14), LINEN, ch=0.03, tone=0.8)
    ph = [rnd.uniform(0, 6) for _ in range(4)]

    def cover(u, v):
        x, y = lerp(-1.0, 1.0, u), lerp(-1.0, 0.36, v)
        ax, side = abs(x), 0.0
        z = 0.665 + 0.012 * math.sin(x * 7 + ph[0] + y * 3) + 0.01 * math.sin(y * 9 + ph[1])
        ex = max(0.0, ax - 0.78) / 0.22
        ey = max(0.0, -0.86 - y) / 0.14
        if ex > 0:
            z -= 0.30 * ex ** 0.8 - 0.02 * math.sin(y * 13 + ph[2]) * ex
            x = math.copysign(0.78 + 0.062 * min(1, ex * 1.7) + 0.012 * math.sin(y * 13 + ph[2]) * ex, x)
        if ey > 0:
            z = min(z, 0.665 - 0.20 * ey + 0.015 * math.sin(x * 11))
            y = -0.86 - 0.10 * min(1, ey * 1.8) - 0.0 * ey
        return V(x, y, z)
    p.grid(cover, 14, 9, RED, (0, 0, 1.0, 0.68), world=True)
    p.grid(lambda u, v: cover(u, lerp(0.985, 1.0, v)) + V(0, lerp(0, 0.20, v), 0.014 + 0.028 * math.sin(math.pi * v)), 14, 3, LINEN, (0, 0, 1.0, 0.1), world=True)
    for s in (-1, 1):
        pillow(p, (s * 0.40, 0.80, 0.575), 0.68, 0.40, 0.16, LINEN, 6, rot(24, 0, s * 4))
        pillow(p, (s * 0.35, 0.60, 0.60), 0.44, 0.32, 0.12, RED if s < 0 else BLUE, 5, rot(34, 0, -s * 7))
    # baldachim: rama z gzymsem, strop i lambrekin
    zt = 2.24
    for s in (-1, 1):
        p.box((s * 0.93, 0, zt + 0.10), (0.09, 2.2, 0.15), OAK, ch=0.018, ends=False)
        p.box((0, s * 1.06, zt + 0.10), (1.77, 0.09, 0.15), OAK, ch=0.018, ends=False)
        p.box((s * 0.95, 0, zt + 0.195), (0.10, 2.3, 0.045), OAK, ch=0.012, ends=False)
        p.box((0, s * 1.10, zt + 0.195), (1.8, 0.10, 0.045), OAK, ch=0.012, ends=False)
    p.grid(lambda u, v: V(lerp(0.92, -0.92, u), lerp(-1.05, 1.05, v), zt + 0.12 - 0.07 * math.sin(math.pi * u) * math.sin(math.pi * v)), 5, 5, BLUE, (0, 0, 0.92, 1.05), world=True)

    def valance(a, b, n, nrm):                                # lambrekin w ząbki
        a, b = Vector(a), Vector(b)
        L = (b - a).length

        def P(u, v):
            k = abs(math.sin(u * math.pi * n))
            return a.lerp(b, u) + nrm * (0.012 + 0.012 * math.sin(u * math.pi * n * 2)) + V(0, 0, 0 if v == 1 else -(0.13 + 0.10 * k ** 0.7))
        p.grid(P, n * 4, 1, RED, (0, 0, L / 2, 0.11), world=True)
        p.sweep([P(i / (n * 4), 0) + nrm * 0.004 for i in range(n * 4 + 1)], [(-0.012, 0), (0.012, 0), (0, 0.008)], GOLD, side=Z, caps=False)
    valance((-0.93, -1.10, zt + 0.05), (0.93, -1.10, zt + 0.05), 4, V(0, -1, 0))
    for s in (-1, 1):
        q = [(s * 0.965, 1.02, zt + 0.05), (s * 0.965, -1.02, zt + 0.05)]
        valance(q[0] if s < 0 else q[1], q[1] if s < 0 else q[0], 4, V(s, 0, 0))

    def drape(x, y, dx, dy, seed):                            # zasłona związana przy słupie
        c = V(x, y, 0)
        n, m = 7, 7
        zs = [0.10, 0.42, 0.80, 1.12, 1.22, 1.45, 1.85, zt + 0.06]
        ks = [0.80, 0.72, 0.56, 0.30, 0.24, 0.42, 0.72, 0.9]
        dv = V(dx, dy, 0)
        nv = V(-dy, dx, 0)

        def P(u, v):
            i = min(int(v * m), m - 1)
            t = v * m - i
            w = lerp(ks[i], ks[i + 1], t) * 0.46
            fold = 0.030 * math.sin(u * TAU * 2.3 + seed + v * 1.5) * (0.6 + ks[i])
            return c + dv * (u * w) + nv * fold + V(0, 0, lerp(zs[i], zs[i + 1], t))
        p.grid(P, n, m, RED, (0, 0, 0.25, 1.05), world=True)
        e = c + dv * 0.055 + V(0, 0, 1.19)
        p.sweep([e + dv * math.cos(math.radians(t)) * 0.075 + nv * math.sin(math.radians(t)) * 0.05 + V(0, 0, 0.01 * math.cos(math.radians(t))) for t in range(0, 360, 60)], [(-0.014, -0.006), (0.014, -0.006), (0, 0.007)], GOLD, side=Z, closed=True)
        p.lathe([(0.024, -0.16), (0.012, -0.055), (0.022, -0.03), (0, 0.0)], GOLD, e + dv * 0.085, 5)
    for s in (-1, 1):
        drape(s * 0.945, -0.985, 0, 1, 1 + s)
        drape(s * 0.945, 0.90, 0, -1, 3 + s)
        drape(s * 0.85, -1.095, -s, 0, 5 + s)
    p.col((0, 0, 0.33), (1.92, 2.18, 0.66))
    p.col((0, yb, 0.95), (1.9, 0.1, 1.9))
    for s in (-1, 1):
        p.col((s * x0, yf, 1.2), (0.12, 0.12, 2.4))
    p.col((0, 0, 2.34), (2.0, 2.3, 0.3))


def panel(p, c, w, h, y, fr=0.05, m=OAK, arch=False):
    """Płycina ramowa na licu y (ku -Y): rama z fazą i cofnięte pole z karbowaniem."""
    x, z = c
    for s in (-1, 1):
        p.box((x + s * (w - fr) / 2, y, z), (fr, 0.022, h), m, ch=0.006, ends=False)
        p.box((x, y, z + s * (h - fr) / 2), (w - 2 * fr, 0.022, fr), m, ch=0.006, ends=False)
    p.box((x, y + 0.012, z), (w - 2 * fr, 0.004, h - 2 * fr), m, ch=0, tone=0.72)
    if arch:
        g = gothic(w - 2 * fr - 0.02, h - 2 * fr - 0.02 - (w - 2 * fr) * 0.62, (w - 2 * fr) * 0.60, 4, y + 0.004)
        p.tube([q + V(x, 0, z - h / 2 + fr + 0.01) for q in g], 0.009, m, 4)


@prop
def wardrobe(p):
    """Szafa dwudrzwiowa: płyciny z ostrołukami, okucia, zamek, wysoki gzyms, cokół na kulach."""
    W, D, H = 1.52, 0.58, 2.2
    p.box((0, 0.02, 1.05), (W, D, 1.86), OAK, ch=0.012, tone=0.9)
    p.box((0, 0, 0.13), (1.6, 0.65, 0.10), OAK, ch=0.02)
    p.box((0, 0.0, 2.02), (1.56, 0.62, 0.07), OAK, ch=0.014)
    p.box((0, 0, 2.10), (1.6, 0.65, 0.08), OAK, ch=0.026)
    for i in range(3):                                        # zwieńczenie
        g = gothic(0.44, 0.0, 0.075, 3)[1:-1]
        p.prism([V((i - 1) * 0.47 + q.x, -0.27, 2.13 + q.z) for q in g], (0, 0.03, 0), OAK, 0.006, X)
    for sx in (-1, 1):
        for sy in (-1, 1):
            p.lathe([(0.03, 0), (0.05, 0.03), (0.045, 0.07), (0.03, 0.085)], OAK, (sx * 0.72, sy * 0.26, 0), 7)
        p.box((sx * 0.735, -0.285, 1.05), (0.07, 0.05, 1.82), OAK, ch=0.012, ends=False)
        x = sx * 0.355
        panel(p, (x, 1.45), 0.66, 0.92, -0.287, 0.075, arch=True)
        panel(p, (x, 0.60), 0.66, 0.74, -0.287, 0.075)
        p.prism([V(x + a * 0.20, -0.277, 0.60 + b * 0.23) for a, b in ((-1, 0), (0, -1), (1, 0), (0, 1))], (0, -0.014, 0), OAK, 0.012, Z, back=False)
        for z in (0.40, 0.98, 1.80):                          # zawiasy pasowe z trójliściem
            a = sx * 0.69
            p.strap([V(a, -0.301, z), V(a - sx * 0.40, -0.301, z)], 0.036, 0.007, IRON, Z)
            e = V(a - sx * 0.42, -0.301, z)
            p.prism([e + V(-sx * 0.06, 0, 0), e + V(0, 0, 0.034), e + V(sx * 0.03, 0, 0), e + V(0, 0, -0.034)], (0, -0.006, 0), IRON)
            for k in (0.05, 0.2, 0.35):
                p.stud(V(a - sx * k, -0.305, z), -Y, 0.011, IRON, 5)
        p.ring((sx * 0.045, -0.315, 1.08), 0.034, 0.0055, IRON, V(0, -1, 0.25), 9, 4)
        p.stud((sx * 0.045, -0.300, 1.115), -Y, 0.014, IRON, 6, 1.0)
        for z in (0.65, 1.50):                                # boki
            p.box((sx * 0.762, 0.02, z), (0.012, 0.42, 0.66), OAK, ch=0.005, tone=0.85)
    p.box((-0.045, -0.302, 0.95), (0.05, 0.01, 0.09), IRON, ch=0.003)
    p.col((0, 0, 1.08), (1.58, 0.63, 2.16))


@prop
def desk(p):
    """Biurko skryby: szafki po bokach, papiery, kałamarz z piórem, księgi, świeca, pieczęć."""
    H = 0.73
    planks_top(p, 1.6, 0.8, H, 0.05, 3, ch=0.009)
    for s in (-1, 1):
        x = s * 0.56
        p.box((x, 0.02, 0.36), (0.40, 0.68, 0.62), OAK, ch=0.012, tone=0.92)
        p.box((x, 0.02, 0.05), (0.43, 0.72, 0.10), OAK, ch=0.014)
        for i in range(3):
            z = 0.195 + i * 0.185
            p.box((x, -0.328, z), (0.34, 0.022, 0.160), OAK, ch=0.007)
            p.stud((x, -0.339, z), -Y, 0.013, GOLD, 6, 1.0)
            p.ring((x, -0.352, z - 0.018), 0.022, 0.0036, GOLD, V(0, -1, 0.2), 7, 3)
    p.box((0, 0.30, 0.42), (0.74, 0.03, 0.50), OAK, ch=0)
    p.box((0, -0.30, H - 0.095), (0.72, 0.03, 0.09), OAK, ch=0.006)
    z = H + 0.001

    def sheet(c, w, h, a, curl, uv, tone=0.95):
        R = rot(0, 0, a)
        p.grid(lambda u, v: Vector(c) + R @ V((u - 0.5) * w, (v - 0.5) * h, 0.0015 + curl * (abs(2 * u - 1) ** 3 * (0.3 + 0.7 * v))), 4, 2, PAPER, uv, tone)
    sheet((0.02, -0.12, z), 0.24, 0.32, 6, 0.012, (0.05, 0.05, 0.17, 0.21))
    sheet((-0.20, -0.06, z + 0.001), 0.22, 0.30, -14, 0.016, (0.3, 0.05, 0.41, 0.2), 0.85)
    sheet((-0.09, 0.12, z + 0.002), 0.23, 0.30, 34, 0.010, (0.55, 0.3, 0.66, 0.45), 0.9)
    scroll(p, (-0.62, 0.23, z + 0.022), (-0.28, 0.30, z + 0.022), 0.022)
    scroll(p, (-0.60, 0.29, z + 0.022), (-0.30, 0.245, z + 0.062), 0.020, 0.85, False)
    p.book((0.58, 0.20, z), 0.21, 0.29, 0.055, rot(0, 0, 97), (0.55, 0.35, 0.3), True)
    p.book((0.57, 0.19, z + 0.055), 0.18, 0.25, 0.04, rot(0, 0, 78), (0.4, 0.5, 0.45))
    p.lathe([(0.032, 0), (0.036, 0.01), (0.034, 0.035), (0.016, 0.045), (0.018, 0.055), (0.012, 0.055), (0.012, 0.04), (0, 0.04)], IRON, (0.27, 0.05, z), 8)
    a, b = V(0.272, 0.05, z + 0.04), V(0.335, 0.115, z + 0.145)   # pióro
    p.tube([a, b], [0.0018, 0.0022], PAPER, 3)
    d, s = (b - a).normalized(), V(0.7, -0.7, 0)
    p.add([a + (b - a) * 0.3, a + (b - a) * 0.5 + s * 0.017, b + s * 0.014, b + d * 0.02, b - s * 0.010, a + (b - a) * 0.5 - s * 0.012], [[0, 1, 2, 3, 4, 5]], PAPER, tone=0.98)
    e = V(-0.52, -0.08, z)
    p.lathe([(0.055, 0.0), (0.058, 0.008), (0.02, 0.016), (0.014, 0.05), (0.03, 0.062), (0.022, 0.066)], GOLD, e, 9)
    p.candle(e + V(0, 0, 0.055), 0.062, 0.016, "MARK_flame", 7, 2, 0.045)
    p.lathe([(0.014, 0), (0.012, 0.012), (0.007, 0.02), (0.012, 0.045), (0, 0.052)], GOLD, (0.40, -0.08, z), 6)
    p.lathe([(0.021, 0), (0.019, 0.005), (0, 0.0055)], WAX, (0.06, -0.235, z + 0.003), 7, tone=(0.55, 0.06, 0.05))
    p.col((0, 0, H - 0.05), (1.6, 0.8, 0.1))
    for s in (-1, 1):
        p.col((s * 0.56, 0.0, 0.34), (0.43, 0.72, 0.68))


def coin(p, c, r=0.016, n=None, segs=7):
    F = frame(n or V(rnd.uniform(-0.6, 0.6), rnd.uniform(-0.75, 0.45), 1))
    p.stud(c, F @ Z, r, GOLD, segs, 0.14, rnd.uniform(0.75, 1.0))


def chest_body(p, W, D, H, open_=None):
    """Skrzynia okuta: korpus z desek, pasy żelaza z nitami, wieko łukowe (zamknięte albo odchylone o kąt open_)."""
    hb = H * 0.60
    y0, y1 = -D / 2, D / 2
    t = 0.028
    for i in range(3):
        z = 0.03 + (i + 0.5) * (hb - 0.03) / 3
        h = (hb - 0.03) / 3 - 0.003
        for y in (y0 + t / 2, y1 - t / 2):
            p.box((0, y, z), (W, t, h), OAK, ch=0.006, ends=False, jit=0.0015)
        for s in (-1, 1):
            p.box((s * (W / 2 - t / 2), 0, z), (t, D - 2 * t, h), OAK, ch=0.006, ends=False)
    p.box((0, 0, 0.028), (W + 0.02, D + 0.02, 0.056), OAK, ch=0.012)
    iw = 0.05
    xs = (-W * 0.36, 0.0, W * 0.36)
    for x in xs:
        p.box((x, y0 - 0.003, hb / 2 + 0.02), (iw, 0.008, hb - 0.03), IRON, ch=0.002)
        for z in (0.09, hb * 0.5, hb - 0.04):
            p.stud((x, y0 - 0.007, z), -Y, 0.011, IRON, 5)
    for sx in (-1, 1):
        for sy in (-1, 1):                                    # narożniki
            p.box((sx * (W / 2 - 0.022), sy * (D / 2 + 0.001), hb / 2 + 0.01), (0.056, 0.012, hb - 0.02), IRON, ch=0.003, ends=False)
            p.box((sx * (W / 2 + 0.001), sy * (D / 2 - 0.022), hb / 2 + 0.01), (0.012, 0.056, hb - 0.02), IRON, ch=0.003, ends=False)
        c = V(sx * (W / 2 + 0.004), 0, hb * 0.62)
        for q in (-0.07, 0.07):
            p.stud(c + V(0, q, 0.03), X * sx, 0.014, IRON, 5, 0.9)
        p.tube([c + V(0, -0.07, 0.03), c + V(sx * 0.02, -0.07, -0.02), c + V(sx * 0.024, 0, -0.04), c + V(sx * 0.02, 0.07, -0.02), c + V(0, 0.07, 0.03)], 0.007, IRON, 4)
    # wieko: łuk z desek; oś zawiasu = tylna górna krawędź
    rise = H - hb - 0.012
    n = 6
    prof = [(math.cos(math.pi * i / n) * -D / 2, math.sin(math.pi * i / n) ** 0.85 * rise) for i in range(n + 1)]
    R = rot(0 if open_ is None else open_, 0, 0)
    pivot = V(0, y1, hb + 0.004)
    L = lambda x, y, z: pivot + R @ V(x, y - y1, z)
    for i in range(n):
        (a, za), (b, zb) = prof[i], prof[i + 1]
        g = 0.0
        v = [L(sx * W / 2, y, z) for sx in (-1, 1) for y, z in ((a, za), (b, zb), (b * 0.92, max(0.0, zb - 0.026)), (a * 0.92, max(0.0, za - 0.026)))]
        p.add(v, [[0, 1, 5, 4], [3, 7, 6, 2], [0, 3, 2, 1], [4, 5, 6, 7], [0, 4, 7, 3], [1, 2, 6, 5]], OAK, None, R @ X, 1.0, closed=True)
    for s in (-1, 1):
        poly = [L(s * (W / 2 - 0.012), y * 0.94, z * 0.94) for y, z in prof]
        p.prism(poly, R @ V(-s * 0.018, 0, 0), OAK, 0, R @ Y, 0.85)
    for x in (xs if open_ is None else xs[::2]) + (-W / 2 + 0.018, W / 2 - 0.018):
        pts = [L(x, y * 1.012, z * 1.02 + 0.002) for y, z in prof]
        p.sweep(pts, [(-iw / 2, 0), (iw / 2, 0), (iw / 2, 0.007), (-iw / 2, 0.007)], IRON, side=X)
        for i in (1, 3, 5):
            y, z = prof[i]
            nn = R @ V(0, y / (D / 2), z / max(rise, 0.01) + 0.2)
            p.stud(L(x, y * 1.03, z * 1.045 + 0.007), nn, 0.011, IRON, 5)
    p.box(L(0, y0 - 0.008, 0.0) + R @ V(0, 0, 0.02), (0.09, 0.012, 0.10), IRON, R, 0.003)
    return hb, L, R


@prop
def chest_iron(p):
    """Okuta skrzynia zamknięta na kłódkę."""
    hb, L, R = chest_body(p, 1.04, 0.56, 0.65)
    y = -0.30
    p.box((0, y, hb - 0.055), (0.10, 0.014, 0.11), IRON, ch=0.004)
    p.tube([V(-0.022, y - 0.014, hb - 0.055), V(-0.022, y - 0.016, hb - 0.02), V(0, y - 0.017, hb - 0.004), V(0.022, y - 0.016, hb - 0.02), V(0.022, y - 0.014, hb - 0.055)], 0.0065, IRON, 5)
    p.box((0, y - 0.016, hb - 0.095), (0.075, 0.03, 0.085), GOLD, ch=0.01)
    p.box((0, y - 0.032, hb - 0.10), (0.008, 0.002, 0.026), IRON, ch=0, tone=0.1)
    p.col((0, 0, 0.32), (1.08, 0.6, 0.64))


def treasure(p, c, w, d, h, n_coin, grid=(12, 9), items=True, seed=3, edge=0.0):
    """Kopiec złota: pofalowana powierzchnia z ziarnem i osobne monety, kielichy, klejnoty na wierzchu."""
    c = Vector(c)
    r = random.Random(seed)
    ph = [r.uniform(0, 6) for _ in range(6)]

    def hgt(x, y):
        q = max(0.0, 1 - (x / (w / 2)) ** 2 - (y / (d / 2)) ** 2) if not edge else max(edge, (1 - abs(2 * x / w) ** 4) * (1 - abs(2 * y / d) ** 4))
        return h * q ** 0.75 * (0.80 + 0.14 * math.sin(x * 9 + ph[0]) + 0.12 * math.sin(y * 11 + ph[1] + x * 4))
    if edge:
        p.grid(lambda u, v: c + V((u - 0.5) * w, (v - 0.5) * d, hgt((u - 0.5) * w, (v - 0.5) * d) + r.uniform(-0.007, 0.007)), grid[0], grid[1], GOLD, (0, 0, w / 2, d / 2), 0.62, world=True)
    else:
        rows, segs = 4, 14
        v = [c + V(0, 0, hgt(0, 0))]
        for k in range(1, rows + 1):
            for i in range(segs):
                a = i * TAU / segs
                q = k / rows * (1 + (0.08 * math.sin(a * 3 + ph[2]) + 0.05 * math.sin(a * 5 + ph[3]) - 0.02 if k == rows else 0))
                x, y = math.cos(a) * w / 2 * q, math.sin(a) * d / 2 * q
                v.append(c + V(x, y, 0 if k == rows else hgt(x, y) + r.uniform(-0.007, 0.007)))
        faces = [[0, 1 + i, 1 + (i + 1) % segs] for i in range(segs)]
        for k in range(rows - 1):
            faces += [[1 + k * segs + i, 1 + (k + 1) * segs + i, 1 + (k + 1) * segs + (i + 1) % segs, 1 + k * segs + (i + 1) % segs] for i in range(segs)]
        p.add(v, faces, GOLD, tone=0.6)
    P = lambda x, y, dz=0.0: c + V(x, y, hgt(x, y) + dz)
    for _ in range(n_coin):
        a, q = r.uniform(0, TAU), math.sqrt(r.uniform(0.02, 0.98 if not edge else 0.72))
        x, y = math.cos(a) * q * w / 2, math.sin(a) * q * d / 2
        coin(p, P(x, y, r.uniform(0.004, 0.013)), r.uniform(0.021, 0.029), segs=6)
    return P


@prop
def treasure_open(p):
    """Otwarta skrzynia pełna złota: monety, kielich, korona, naszyjnik, klejnoty."""
    hb, L, R = chest_body(p, 1.04, 0.52, 0.56, -68)
    P = treasure(p, (0, 0, hb - 0.10), 0.97, 0.45, 0.115, 36, (8, 4), seed=5, edge=0.1)
    p.goblet(P(-0.30, -0.04, 0.02), 0.15, GOLD, 7, rot(-32, 40, 0))
    c = P(0.18, 0.02, 0.015)
    F = rot(-14, 12, 0)
    n = 10
    ring = [c + F @ V(math.cos(i * TAU / n) * 0.082, math.sin(i * TAU / n) * 0.082, 0) for i in range(n)]
    p.sweep(ring, [(0, -0.004), (0.04, -0.004), (0.04, 0.004), (0, 0.004)], GOLD, side=F @ Z, closed=True)
    for i in range(0, n, 2):
        d = F @ V(math.cos(i * TAU / n), math.sin(i * TAU / n), 0)
        t = F @ V(-math.sin(i * TAU / n), math.cos(i * TAU / n), 0)
        b = c + d * 0.083 + F @ V(0, 0, 0.036)
        p.add([b - t * 0.02, b + t * 0.02, b + F @ V(0, 0, 0.05)], [[0, 1, 2]], GOLD)
        p.add([b + t * 0.02 - d * 0.004, b - t * 0.02 - d * 0.004, b + F @ V(0, 0, 0.05) - d * 0.004], [[0, 1, 2]], GOLD)
        p.stud(c + d * 0.087 + F @ V(0, 0, 0.02), d, 0.010, WAX, 5, 0.7, (0.55, 0.04, 0.06) if i % 4 else (0.05, 0.16, 0.45))
    for k in range(9):                                        # perły przewieszone przez brzeg
        t = k / 8
        q = V(lerp(0.33, 0.40, t), -0.262 - 0.012 * math.sin(math.pi * t), hb + 0.012 - 0.16 * math.sin(math.pi * t) ** 0.8)
        p.lathe([(0, -0.012), (0.012, 0), (0, 0.012)], WAX, q, 4)
    for x, y, col in ((-0.08, -0.14, (0.55, 0.04, 0.06)), (0.32, -0.12, (0.05, 0.35, 0.15)), (-0.15, 0.08, (0.05, 0.16, 0.45))):
        p.lathe([(0, 0), (0.018, 0.012), (0, 0.022)], WAX, P(x, y, 0.004), 6, rot(20, 15, 0), col)
    p.box((0, -0.274, hb - 0.055), (0.10, 0.014, 0.11), IRON, ch=0.004)
    p.col((0, -0.03, hb / 2), (1.08, 0.56, hb))
    p.col((0, 0.28, 0.6), (1.06, 0.18, 0.56))


@prop
def gold_pile(p):
    """Kopiec złota z kielichami, tacą, mieczem i klejnotami."""
    P = treasure(p, (0, 0, 0), 1.34, 1.16, 0.28, 128, seed=11)
    p.goblet(P(-0.25, -0.16, 0.01), 0.16, GOLD, 7, rot(20, -28, 0))
    p.goblet(P(0.30, 0.10, 0.03), 0.17, GOLD, 7, rot(64, 30, 0))
    p.lathe([(0.075, 0), (0.12, 0.018), (0.115, 0.022), (0, 0.006)], GOLD, P(0.16, -0.24, 0.035), 11, rot(58, 24, 0))
    p.pot(P(-0.08, 0.13, -0.02), 0.075, 0.19, GOLD, 8, 0.5, 1.0, 1)
    a, b = P(-0.42, 0.10, 0.05), P(0.10, -0.02, 0.16)
    d = (b - a).normalized()
    s = d.cross(Z).normalized()
    n = s.cross(d)
    p.add([a - s * 0.024, a + n * 0.005, a + s * 0.024, a - n * 0.005, a + d * -0.34], [[1, 0, 4], [2, 1, 4], [3, 2, 4], [0, 3, 4]], STEEL, closed=True)
    p.beam(a - s * 0.085, a + s * 0.085, 0.022, 0.018, GOLD, 0.004)
    p.lathe([(0.011, 0), (0.013, 0.05), (0.011, 0.11), (0.022, 0.12), (0.024, 0.135), (0, 0.15)], GOLD, a, 6, frame(d))
    for i in range(8):
        x, y = rnd.uniform(-0.45, 0.45), rnd.uniform(-0.4, 0.3)
        p.lathe([(0, 0), (0.02, 0.013), (0.013, 0.024), (0, 0.024)], WAX, P(x, y, 0.004), 6, rot(rnd.uniform(-30, 30), rnd.uniform(-30, 30), 0), rnd.choice(((0.5, 0.03, 0.05), (0.04, 0.32, 0.13), (0.05, 0.14, 0.45))))
    for i in range(12):                                       # monety rozsypane dookoła
        a = rnd.uniform(0, TAU)
        q = rnd.uniform(0.98, 1.04)
        p.stud((math.cos(a) * 0.655 * q, math.sin(a) * 0.56 * q, 0.001), Z, 0.02, GOLD, 6, 0.28)


@prop
def bunk_bed(p):
    """Prycza piętrowa załogi: słupy, drabinka, sienniki, koce, skórzany mieszek."""
    X0, Y0, H = 0.99, 0.44, 1.9
    for sx in (-1, 1):
        for sy in (-1, 1):
            p.box((sx * X0, sy * Y0, H / 2), (0.085, 0.085, H), OAK, ch=0.012, ends=False, jit=0.003)
            p.lathe([(0.03, 0), (0.0, 0.03)], OAK, (sx * X0, sy * Y0, H - 0.002), 4, phase=TAU / 8)
        for z in (0.36, 1.18, 1.72):
            p.box((sx * X0, 0, z), (0.045, 2 * Y0 - 0.06, 0.12), OAK, ch=0.008, ends=False)
    for lv, z in enumerate((0.36, 1.18)):
        for sy in (-1, 1):
            p.box((0, sy * Y0, z), (2 * X0 - 0.06, 0.045, 0.14), OAK, ch=0.008, ends=False)
        p.box((0, 0, z + 0.035), (1.92, 0.82, 0.025), OAK, ch=0, tone=0.6)
        ph = rnd.uniform(0, 6)

        def mat_(u, v, z=z, ph=ph):
            e = (1 - abs(2 * u - 1) ** 8) * (1 - abs(2 * v - 1) ** 5)
            return V((u - 0.5) * 1.88, (v - 0.5) * 0.82, z + 0.05 + 0.115 * max(0.03, e) ** 0.5 * (0.92 + 0.08 * math.sin(u * 15 + ph)))
        p.grid(mat_, 9, 5, LINEN, (0, 0, 0.94, 0.4), (0.62, 0.52, 0.38), world=True)

        def blanket(u, v, z=z, ph=ph):
            x, y = lerp(-0.90, 0.30 - 0.18 * v * lv, u), lerp(-0.50, 0.40, v)
            b = mat_(min(1, max(0, x / 1.88 + 0.5)), min(0.96, max(0.05, y / 0.82 + 0.5))).z
            zz = b + 0.014 + 0.013 * abs(math.sin(u * 12 + v * 5 + ph))
            if v < 0.01:
                y, zz = -0.478 - 0.01 * math.sin(u * 14), z - 0.06 + 0.03 * math.sin(u * 8 + ph)
            elif v < 0.2:
                y, zz = -0.472, z + 0.085
            return V(x, y, zz)
        p.grid(blanket, 10, 6, BLUE if lv else RED, (0, 0, 0.6, 0.5), 0.62, world=True)
        pillow(p, (0.70, 0.02, z + 0.145), 0.34, 0.56, 0.09, LINEN, 5, rot(0, -4, 5), tone=(0.8, 0.74, 0.62))
    p.box((-0.25, -Y0, 1.42), (1.4, 0.03, 0.085), OAK, ch=0.007, ends=False)        # barierka
    for x in (-0.92, 0.42):
        p.box((x, -Y0, 1.34), (0.05, 0.034, 0.24), OAK, ch=0.007, ends=False)
    for s in (-1, 1):                                         # drabinka
        p.beam((0.72 + s * 0.15, -0.50, 0.0), (0.72 + s * 0.15, -0.475, 1.5), 0.04, 0.045, OAK, 0.007, Y)
    for i in range(5):
        p.tube([V(0.56, -0.492 + i * 0.004, 0.24 + i * 0.27), V(0.88, -0.492 + i * 0.004, 0.24 + i * 0.27)], 0.017, OAK, 6)
    p.pot((-0.66, -0.12, 0.0), 0.13, 0.2, LEATHER, 9, 0.35, 0.9)                     # mieszek pod pryczą
    for s in (-1, 1):                                         # buty
        q = V(-0.25 + s * 0.06, -0.33, 0)
        p.lathe([(0.042, 0.0), (0.045, 0.03), (0.04, 0.1), (0.048, 0.2), (0.04, 0.2), (0, 0.15)], LEATHER, q, 7, tone=0.6)
        p.blob(q + V(0.0, -0.075, 0.03), (0.08, 0.17, 0.07), LEATHER, 0.04, 1, tone=0.6, flat=0.08)
    p.col((0, 0, 0.27), (2.06, 0.96, 0.54))
    p.col((0, 0, 1.22), (2.06, 0.96, 0.36))


@prop
def washstand(p):
    """Umywalka: trójkątny stojak, misa, dzban, ręcznik na drążku, zwierciadło z polerowanego metalu."""
    H = 0.62
    for sx in (-1, 1):
        for sy in (-1, 1):
            turned(p, (sx * 0.235, sy * 0.165, 0), H - 0.03, 0.026, segs=6)
        p.beam((sx * 0.235, -0.165, 0.17), (sx * 0.235, 0.165, 0.17), 0.026, 0.035, OAK, 0.005)
    p.box((0, 0, 0.195), (0.50, 0.36, 0.022), OAK, ch=0.005, ends=False)
    p.box((0, 0, H - 0.055), (0.50, 0.37, 0.07), OAK, ch=0.007, tone=0.9)
    p.box((0, 0, H - 0.01), (0.58, 0.44, 0.028), OAK, ch=0.009)
    p.lathe([(0.075, 0), (0.09, 0.012), (0.165, 0.075), (0.175, 0.088), (0.162, 0.088), (0.10, 0.03)], MARBLE, (-0.03, -0.03, H + 0.004), 14, tone=(0.95, 0.93, 0.88))
    p.disc((-0.03, -0.03, H + 0.062), 0.138, MARBLE, Z, 14, (0.16, 0.24, 0.27))
    p.pot((0.17, 0.10, H + 0.004), 0.072, 0.25, MARBLE, 9, 0.55, (0.95, 0.93, 0.88), 1)
    p.pot((-0.1, 0.02, 0.206), 0.085, 0.16, LEATHER, 8, 0.65, (0.75, 0.6, 0.5), 0)
    p.tube([V(-0.285, -0.17, 0.50), V(-0.285, 0.17, 0.50)], 0.009, IRON, 5)

    def towel(u, v):
        t = 2 * v - 1
        return V(-0.285 + math.copysign(0.012 + 0.006 * abs(t), t) * min(1, abs(t) * 5), lerp(-0.12, 0.11, u) + 0.012 * math.sin(t * 6), 0.515 - 0.27 * abs(t) * (1 if t < 0 else 0.8) + 0.004 * math.sin(u * 14))
    p.grid(towel, 4, 6, LINEN, (0, 0, 0.12, 0.28), world=True)
    p.strap([V(-0.02, 0.19, H), V(-0.02, 0.205, H + 0.12)], 0.05, 0.016, OAK, X)
    p.lathe([(0.095, 0), (0.105, 0.012), (0.09, 0.018), (0.085, 0.012), (0, 0.012)], GOLD, (-0.02, 0.21, H + 0.185), 12, frame(V(0, -1, 0.12)), squash=(1, 0.92))
    p.disc((-0.02, 0.1965, H + 0.187), 0.083, MARBLE, V(0, -1, 0.12), 12, (0.5, 0.53, 0.56))
    p.box((0.19, -0.14, H + 0.016), (0.075, 0.05, 0.026), WAX, rot(0, 0, 20), 0.008, tone=0.85)


@prop
def map_table(p):
    """Stół narad: rozwinięta mapa z obciążnikami, pionki oddziałów, chorągiewki, cyrkiel, świece."""
    H = 0.80
    planks_top(p, 2.0, 1.3, H, 0.065, 5, ch=0.012, clamps=False)
    for sx in (-1, 1):
        for sy in (-1, 1):
            p.box((sx * 0.84, sy * 0.49, 0.06), (0.13, 0.13, 0.12), OAK, ch=0.016, ends=False, grain=Z)
            turned(p, (sx * 0.84, sy * 0.49, 0.12), H - 0.24, 0.06, segs=6)
        p.box((sx * 0.84, 0, 0.09), (0.07, 0.86, 0.07), OAK, ch=0.01, ends=False)
        p.box((sx * 0.84, 0, H - 0.115), (0.05, 1.06, 0.10), OAK, ch=0.007, ends=False)
    for sy in (-1, 1):
        p.box((0, sy * 0.53, H - 0.115), (1.66, 0.05, 0.10), OAK, ch=0.007, ends=False)
    p.box((0, 0, 0.09), (1.62, 0.09, 0.06), OAK, ch=0.01, ends=False)
    z = H + 0.002
    p.grid(lambda u, v: V((u - 0.5) * 1.5, (v - 0.5) * 1.0 - 0.02, z + 0.003 + 0.045 * max(0, abs(2 * u - 1) - 0.86) / 0.14 * (0.5 + 0.5 * math.sin(v * 5 + 1)) + 0.002 * math.sin(u * 17 + v * 6)), 10, 5, MAP, (0, 0, 1, 1))
    zz = z + 0.006
    for x, y, w in ((-0.66, -0.44, 0), (0.67, 0.40, 1)):
        p.book((x, y, zz), 0.15, 0.20, 0.04, rot(0, 0, 80 + 25 * w), (0.6, 0.35, 0.3))
    p.lathe([(0.032, 0), (0.034, 0.012), (0.015, 0.03), (0.02, 0.045), (0, 0.058)], GOLD, (0.66, -0.45, zz), 7)
    for i, (x, y) in enumerate(((-0.30, 0.16), (-0.22, 0.10), (-0.33, 0.07), (0.24, -0.12), (0.31, -0.05), (0.33, -0.17), (-0.05, -0.28))):
        m, t = (WAX, (0.42, 0.06, 0.05)) if i < 3 else (WAX, (0.07, 0.13, 0.30))      # pionki dwóch stron
        p.lathe([(0.018, 0), (0.006, 0.022), (0.013, 0.043), (0, 0.06)], m, (x, y, zz), 5, tone=t)
    for x, y, m in ((-0.27, 0.13, RED), (0.28, -0.10, BLUE), (0.05, 0.24, RED)):      # chorągiewki
        p.tube([V(x, y, zz), V(x, y, zz + 0.10)], 0.0022, OAK, 3)
        p.add([V(x, y, zz + 0.1), V(x, y, zz + 0.062), V(x + 0.055, y - 0.012, zz + 0.082)], [[0, 1, 2]], m)
    for x, y in ((0.04, 0.02), (-0.42, -0.22)):                                       # drewniana wieżyczka
        p.lathe([(0.026, 0), (0.017, 0.05), (0.024, 0.056), (0.024, 0.07), (0, 0.062)], BONE, (x, y, zz), 6)
    a = V(0.40, 0.20, zz + 0.115)                                                     # cyrkiel wbity w mapę
    for q in (V(0.36, 0.235, zz), V(0.46, 0.185, zz)):
        p.tube([a, a.lerp(q, 0.6), q], [0.0045, 0.0038, 0.001], GOLD, 4)
    p.lathe([(0, -0.008), (0.009, 0), (0, 0.028)], GOLD, a, 6)
    for k, (x, y, h) in enumerate(((-0.86, 0.45, 0.075), (0.86, 0.12, 0.06))):
        e = V(x, y, z)
        p.lathe([(0.065, 0.008), (0.024, 0.012), (0.021, 0.034)], IRON, e, 7)
        p.candle(e + V(0, 0, 0.014), h + 0.04, 0.018, "MARK_flame_%d" % (k + 1), 6, 1, 0.05, False)
    scroll(p, (-0.90, -0.30, z + 0.024), (-0.87, 0.10, z + 0.024), 0.024, 1.0, False)
    p.col((0, 0, H - 0.06), (2.0, 1.3, 0.12))
    for s in (-1, 1):
        p.col((s * 0.84, 0, 0.37), (0.16, 1.12, 0.74))


def sword(p, at, d, side, L=1.0, m=STEEL, w=0.048, hilt=GOLD, grip=LEATHER, blade_tone=1.0):
    """Miecz: `at` = jelec, `d` = kierunek ostrza, `side` = kierunek jelca. L = długość klingi."""
    at, d, s = Vector(at), Vector(d).normalized(), Vector(side).normalized()
    n = d.cross(s)
    sec = lambda k, q: [q + s * w / 2 * k, q + n * 0.0065 * k, q - s * w / 2 * k, q - n * 0.0065 * k]
    v = sec(1, at) + sec(0.8, at + d * L * 0.86) + [at + d * L]
    f = [[i, (i + 1) % 4, (i + 1) % 4 + 4, i + 4] for i in range(4)] + [[i + 4, (i + 1) % 4 + 4, 8] for i in range(4)] + [[3, 2, 1, 0]]
    p.add(v, f, m, None, d, blade_tone, closed=True)
    p.sweep([at - s * 0.12 + d * 0.012, at - s * 0.06, at, at + s * 0.06, at + s * 0.12 + d * 0.012], [(-0.011, -0.011), (0.011, -0.011), (0.011, 0.011), (-0.011, 0.011)], hilt, side=n)
    p.lathe([(0.013, 0), (0.0165, 0.06), (0.013, 0.17)], grip, at, 6, frame(-d))
    p.lathe([(0.012, 0.165), (0.027, 0.185), (0.027, 0.205), (0, 0.222)], hilt, at, 7, frame(-d))


@prop
def armor_stand(p):
    """Pełna zbroja płytowa na dębowym stojaku: hełm z przyłbicą, naramienniki, napierśnik, nabiodrki, rękawice, miecz."""
    p.box((0, 0.0, 0.05), (0.6, 0.5, 0.10), OAK, ch=0.018)
    p.box((0, 0.05, 0.78), (0.07, 0.07, 1.4), OAK, ch=0.01, ends=False)
    P = STEEL

    def shell(rows, segs=12, at=(0, 0, 0), tone=1.0, a0=0, a1=360, m=P, r=None):
        """Blacha o eliptycznych przekrojach: rows = [(rx, ry, z, dy)...]."""
        full = a1 - a0 >= 360
        nc = segs if full else segs + 1
        R = r or Matrix.Identity(3)
        v, uv = [], []
        for k, (rx, ry, z, dy) in enumerate(rows):
            for i in range(nc):
                a = math.radians(a0 + (a1 - a0) * i / segs)
                x, y = math.sin(a) * rx, -math.cos(a) * ry
                keel = 0.035 * max(0.0, 1 - abs(math.sin(a)) * 2.2) * (1 if math.cos(a) > 0 else 0) * (ry / 0.17)   # grań napierśnika
                v.append(Vector(at) + R @ V(x, y + dy - keel, z))
        faces = []
        for k in range(len(rows) - 1):
            for i in range(segs):
                j = (i + 1) % nc
                faces.append([k * nc + i, k * nc + j, (k + 1) * nc + j, (k + 1) * nc + i])
        return p.add(v, faces, m, None, Z, tone)
    # kolczuga i nabiodrki
    shell([(0.215, 0.165, 0.66, 0.03), (0.20, 0.155, 0.80, 0.03), (0.165, 0.13, 0.98, 0.03)], 12, tone=0.55)
    for k in range(4):                                        # fartuch z folg
        z = 0.965 - k * 0.062
        q = k * 0.012
        shell([(0.196 + q, 0.156 + q, z - 0.075, 0.03), (0.178 + q, 0.142 + q, z, 0.03)], 12)
    for s in (-1, 1):                                         # taszki
        shell([(0.085, 0.045, -0.20, 0), (0.095, 0.05, -0.11, 0), (0.088, 0.042, 0.0, 0)], 6, (s * 0.115, -0.130, 0.795), a0=-95, a1=95, r=rot(-8, 0, s * 16))
        for z in (0.0,):
            p.box((s * 0.115, -0.178, 0.80), (0.028, 0.006, 0.05), LEATHER, ch=0)
    # napierśnik i naplecznik
    shell([(0.165, 0.130, 0.955, 0.03), (0.158, 0.128, 1.00, 0.03), (0.185, 0.160, 1.12, 0.025), (0.205, 0.172, 1.25, 0.025), (0.198, 0.150, 1.36, 0.03), (0.150, 0.110, 1.435, 0.035), (0.085, 0.080, 1.47, 0.035)], 18)
    p.sweep([V(math.sin(math.radians(a)) * 0.163, 0.03 - math.cos(math.radians(a)) * 0.135 - (0.02 if a % 360 == 0 else 0), 0.985) for a in range(0, 360, 30)], [(-0.018, -0.004), (0.018, -0.004), (0.018, 0.005), (-0.018, 0.005)], LEATHER, side=Z, closed=True)
    p.box((0, -0.142, 0.985), (0.05, 0.012, 0.05), GOLD, ch=0.004)
    p.shield((0, -0.176, 1.275), 0.10, 0.12, bulge=0.018, rim=GOLD, rimr=0.004, nu=4, nv=5, back=False, r=rot(5, 0, 0), sides=3)
    p.ring((0, 0.035, 1.468), 0.088, 0.013, P, Z, 12, 5)
    # naramienniki, ręce, rękawice
    for s in (-1, 1):
        c = V(s * 0.203, 0.035, 1.375)
        F = rot(0, s * 20, 0)
        p.lathe([(0.112, -0.055), (0.115, -0.02), (0.098, 0.035), (0.058, 0.072), (0, 0.086)], P, c, 11, F)
        for k in range(3):
            p.lathe([(0.095 - k * 0.008, -0.05), (0.087 - k * 0.008, 0.0)], P, c + F @ V(s * 0.012 * k, 0, -0.045 - k * 0.036), 11, F)
        p.ring(c + F @ V(0, 0, -0.052), 0.114, 0.006, GOLD, F @ Z, 11, 3)
        p.stud(c + F @ V(0, 0, 0.085), F @ Z, 0.018, GOLD, 6)
        e = V(s * 0.262, 0.02, 1.075)
        w = V(s * 0.248, -0.15, 0.885)
        up = V(s * 0.228, 0.035, 1.28)
        p.lathe([(0.052, 0), (0.056, 0.05), (0.05, (up - e).length)], P, e, 9, frame(up - e))
        p.lathe([(0.044, 0), (0.054, 0.03), (0.056, 0.05), (0.03, 0.075)], P, e + V(0, 0.045, 0), 8, frame(V(0, 1, 0)))
        p.lathe([(0, -0.05), (0.052, -0.032), (0.062, 0), (0.052, 0.032), (0, 0.05)], P, e, 8, frame(up - e))
        p.lathe([(0.066, 0), (0.05, 0.045), (0.036, 0.075), (0.05, 0.13), (0.053, (e - w).length)], P, w, 9, frame(e - w))
        d = (w - e).normalized()
        sd = V(1, 0, 0)
        p.lathe([(0.038, 0.0), (0.043, 0.06), (0.036, 0.10), (0, 0.108)], P, w, 8, frame(d, X), squash=(0.62, 1.0), tone=0.85)
        for i in range(4):                                    # palce
            a = w + d * 0.092 + V((i - 1.5) * 0.018, -0.004, 0)
            p.tube([a, a + d * 0.04 + V(0, -0.006, 0), a + d * 0.055 + V(0, 0.022, -0.018)], [0.0125, 0.0115, 0.009], P, 5, tone=0.45)
        p.tube([w + d * 0.03 + V(-s * 0.038, -0.01, 0), w + d * 0.085 + V(-s * 0.05, -0.018, 0)], [0.012, 0.009], P, 4)
    # hełm: dzwon z grzebieniem, przyłbica ze szczelinami, obojczyk
    c = V(0, 0.02, 1.60)
    p.lathe([(0.082, -0.125), (0.072, -0.09), (0.094, -0.03), (0.108, 0.03), (0.105, 0.085), (0.082, 0.14), (0.042, 0.172), (0, 0.18)], P, c, 14, squash=(0.92, 1.12))
    p.sweep([c + V(0, math.sin(math.radians(a)) * 0.128, 0.035 + math.cos(math.radians(a)) * 0.152) for a in range(-75, 100, 25)], [(-0.004, -0.018), (0.004, -0.018), (0.004, 0.014), (-0.004, 0.014)], P, side=X)
    vis = [(-0.088, 0.02, 0.055), (-0.104, -0.055, 0.03), (0.0, -0.185, 0.0), (0.104, -0.055, 0.03), (0.088, 0.02, 0.055)]
    up_ = [c + V(x * 1.0, y, 0.060) for x, y, _ in vis]
    lo_ = [c + V(x * 0.80, y * 0.86 - 0.004, -0.085) for x, y, _ in vis]
    md_ = [c + V(x * 1.02, y * 1.04, 0.005) for x, y, _ in vis]
    n = 5
    p.add(lo_ + md_ + up_, [[k * n + i, k * n + i + 1, (k + 1) * n + i + 1, (k + 1) * n + i] for k in range(2) for i in range(n - 1)], P, None, Z)
    for s in (-1, 1):                                         # szczelina wzroku i otwory oddechowe
        a, b = md_[2].lerp(md_[2 + s], 0.12), md_[2].lerp(md_[2 + s], 0.92)
        o = V(s * 0.0018, -0.0022, 0)
        q = [a + o + V(0, 0, 0.021), b + o + V(0, 0, 0.026), b + o + V(0, 0, 0.037), a + o + V(0, 0, 0.034)]
        p.add(q, [[0, 1, 2, 3] if s > 0 else [3, 2, 1, 0]], P, tone=0.03, vary=0)
        nn = (md_[2 + s] - md_[2]).cross(Z).normalized() * (1 if s > 0 else -1)
        for i in range(3):
            for j in range(2):
                g = md_[2].lerp(md_[2 + s], 0.3 + i * 0.17).lerp(lo_[2].lerp(lo_[2 + s], 0.3 + i * 0.17), 0.35 + j * 0.3)
                p.disc(g + nn * 0.0016, 0.0055, P, nn, 5, 0.03)
        p.stud(c + V(s * 0.103, 0.012, 0.045), X * s, 0.017, GOLD, 7)
    p.tube([md_[i] + V(0, -0.002, 0.050) for i in range(5)], 0.005, GOLD, 4)
    plume = [c + V(0, 0.06, 0.165), c + V(0, 0.11, 0.235), c + V(0, 0.19, 0.24), c + V(0, 0.255, 0.16), c + V(0, 0.275, 0.05)]
    p.sweep(plume, [(-0.022, 0), (0, -0.045), (0.022, 0), (0, 0.045)], RED, side=X, scale=[0.35, 1.0, 1.15, 0.9, 0.15])
    p.lathe([(0.02, 0), (0.016, 0.04), (0.01, 0.045)], GOLD, c + V(0, 0.05, 0.13), 7, frame(V(0, 0.4, 1)))
    # nogi: nagolenniki oparte na podstawie
    for s in (-1, 1):
        q = V(s * 0.105, 0.0, 0)
        shell([(0.062, 0.066, 0.12, 0), (0.05, 0.055, 0.17, 0), (0.066, 0.075, 0.36, 0.01), (0.055, 0.06, 0.47, 0)], 9, q)
        p.lathe([(0, -0.055), (0.05, -0.04), (0.062, 0), (0.05, 0.04), (0, 0.055)], P, q + V(0, -0.018, 0.515), 8)
        p.prism([q + V(s * 0.062, -0.03, 0.515), q + V(s * 0.075, 0.03, 0.56), q + V(s * 0.075, 0.05, 0.515), q + V(s * 0.075, 0.03, 0.47)], (s * 0.006, 0, 0), P)
        shell([(0.066, 0.068, 0.545, 0), (0.082, 0.085, 0.70, 0.015)], 9, q)
        shell([(0.055, 0.07, 0.10, -0.0), (0.05, 0.06, 0.135, 0.0)], 8, q)
        p.lathe([(0.0, -0.01), (0.05, 0.0), (0.045, 0.045), (0.02, 0.065), (0, 0.065)], P, q + V(0, -0.08, 0.10), 8, squash=(0.95, 1.9))
    sword(p, (0.262, -0.205, 0.90), V(-0.02, 0.05, -1), X, 0.78, STEEL)
    p.col((0, 0.0, 0.95), (0.62, 0.42, 1.9))


@prop
def shield_wall(p):
    """Tarcza herbowa na dwóch skrzyżowanych mieczach; początek = środek kompozycji na ścianie."""
    for s in (-1, 1):
        y = -0.028 - 0.017 * (s > 0)
        a = math.radians(53)
        d = V(-s * math.cos(a), 0, -math.sin(a))
        q = V(s * 0.245, y, 0.300)
        sword(p, q, d, d.cross(Y), 0.90, STEEL, 0.05)
    for x, z in ((-0.2, 0.225), (0.2, 0.225), (0.24, -0.29), (-0.24, -0.29)):
        p.strap([V(x, 0, z), V(x, -0.05, z)], 0.03, 0.014, IRON, X)
    p.shield((0, -0.058, 0.02), 0.52, 0.62, bulge=0.075, rim=IRON, rimr=0.014, nu=8, nv=7)
    for i in range(5):
        p.stud((-0.2 + i * 0.1, -0.078 - 0.05 * (1 - ((i - 2) / 2.6) ** 2), 0.306), -Y, 0.011, GOLD, 5)


# --- kuchnia ----------------------------------------------------------------------------------------------------------
HERB, HERB2 = (0.30, 0.38, 0.17), (0.42, 0.40, 0.22)          # zioła: len barwiony kolorem wierzchołków
CLAY, GLAZE = (0.75, 0.50, 0.36), (0.42, 0.50, 0.48)


def star(p, c, q, m=GOLD, h=0.02, tone=1.0, n=7):
    """Wypukła gwiazda siedmioramienna (jak w godle zamku) na płaszczyźnie patrzącej na -Y."""
    c = Vector(c)
    v = [c + V(0, -h, 0)]
    for i in range(2 * n):
        a = i * math.pi / n + TAU / 4
        k = q if i % 2 == 0 else q * 0.46
        v.append(c + V(math.cos(a) * k, 0, math.sin(a) * k))
    p.add(v, [[0, 1 + i, 1 + (i + 1) % (2 * n)] for i in range(2 * n)], m, centre=c + V(0, 0.05, 0), tone=tone)


def tower_motif(p, c, k, m=MARBLE, tone=1.0):
    """Mała wypukła wieża z blankami (znak z godła zamku) o wysokości `k`, na płaszczyźnie patrzącej na -Y."""
    c = Vector(c)
    half = [(0.27, -0.5), (0.20, -0.34), (0.185, 0.14), (0.29, 0.22), (0.29, 0.5), (0.15, 0.5), (0.15, 0.37), (0.075, 0.37), (0.075, 0.5)]
    line = half + [(-x, z) for x, z in reversed(half)]
    p.prism([c + V(x * k, 0.004, z * k) for x, z in line], (0, -0.045, 0), m, 0.0, Z, tone)
    gate = [(0.075, -0.49), (0.075, -0.27), (0, -0.16), (-0.075, -0.27), (-0.075, -0.49)]
    p.add([c + V(x * k, -0.0425, z * k) for x, z in gate], [list(range(5))], m, centre=c + V(0, 0.1, 0), tone=0.10)


def fletch(p, e, d, a=0.0, t=(0.95, 0.92, 0.85), k=1.0):
    """Trzy lotki strzały kończącej się w `e`; `d` wskazuje od grotu ku lotkom, `k` = skala."""
    e, d = Vector(e), Vector(d).normalized()
    s0 = d.orthogonal().normalized()
    for i in range(3):
        s = Matrix.Rotation(i * TAU / 3 + a, 3, d) @ s0 * 0.021 * k
        f = [e - d * 0.115 * k, e - d * 0.095 * k + s, e - d * 0.03 * k + s, e - d * 0.018 * k]
        p.add(f, [[0, 1, 2, 3]], LINEN, tone=t)


def garlic(p, top, n=7):
    """Warkocz czosnku zwisający z `top`."""
    top = Vector(top)
    p.tube([top, top - V(0, 0, 0.05 * n + 0.05)], [0.012, 0.007], LINEN, 4, tone=(0.75, 0.66, 0.45))
    for i in range(n):
        a = i * 2.1
        c = top + V(math.cos(a) * 0.028, -abs(math.sin(a)) * 0.02 - 0.012, -0.05 - i * 0.05)
        p.lathe([(0, -0.022), (0.022, -0.012), (0.025, 0.003), (0.005, 0.03)], WAX, c, 6, rot(math.sin(a) * 20, math.cos(a) * 25, 0), tone=(1, 0.97, 0.92))


def herbs(p, top, h=0.34, m=HERB, seed=1, n=16, spread=0.085):
    """Pęk suszonych ziół głową w dół."""
    r = random.Random(seed)
    top = Vector(top)
    p.lathe([(0.012, -0.10), (0.018, -0.065), (0.014, -0.02), (0.02, 0.0)], LINEN, top, 5, tone=(0.6, 0.5, 0.32))
    for i in range(n):
        a = i * TAU * 0.382
        q = math.sqrt((i + 0.5) / n) * spread
        d = V(math.cos(a), math.sin(a) * 0.75, 0)
        b = top + V(0, 0, -0.08) + d * 0.008
        e = top + d * q + V(0, 0, -h * r.uniform(0.72, 1.0))
        mid = b.lerp(e, 0.5) + d * q * 0.35
        s = d.cross(Z) * r.uniform(0.012, 0.022)
        t = tuple(c * r.uniform(0.75, 1.15) for c in m)
        p.add([b, mid - s, mid + s, e], [[0, 1, 2], [1, 3, 2]], LINEN, None, Z, t, vary=0)


def knife(p, c, az, L=0.24, w=0.04):
    c = Vector(c)
    R = rot(0, 0, az)
    q = lambda x, y, z=0.0: c + R @ V(x, y, z)
    p.add([q(0, -w / 2, 0.003), q(L * 0.75, -w / 2, 0.003), q(L, w * 0.42, 0.003), q(0, w / 2, 0.007)], [[0, 1, 2, 3]], STEEL)
    p.beam(q(-0.115, w * 0.22, 0.011), q(0.004, w * 0.22, 0.009), 0.022, 0.018, OAK, 0.004, tone=0.7)


@prop
def kitchen_table(p):
    """Stół kuchenny z grubym blatem: chleby, ser, szynka, warzywa, noże, deska, misa, kosz."""
    H = 0.80
    planks_top(p, 2.2, 0.9, H, 0.075, 4, ch=0.012, clamps=False, jit=0.004)
    for sx in (-1, 1):
        for sy in (-1, 1):
            p.box((sx * 0.96, sy * 0.35, H / 2 - 0.04), (0.095, 0.095, H - 0.075), OAK, ch=0.012, ends=False)
        p.box((sx * 0.96, 0, 0.17), (0.05, 0.64, 0.07), OAK, ch=0.008, ends=False)
    p.box((0, 0, 0.215), (1.98, 0.62, 0.028), OAK, ch=0.006, ends=False, tone=0.8)
    for sy in (-1, 1):
        p.box((0, sy * 0.35, H - 0.12), (1.84, 0.04, 0.09), OAK, ch=0.006, ends=False)
    z = H
    p.box((-0.18, -0.16, z + 0.014), (0.46, 0.28, 0.028), OAK, rot(0, 0, 7), 0.006, tone=0.85)
    p.blob((-0.25, -0.13, z + 0.028 + 0.055), (0.26, 0.17, 0.13), LEATHER, 0.08, 1, rot(0, 0, 20), (0.95, 0.42, 0.32), flat=0.06)
    p.lathe([(0.017, 0), (0.014, 0.07), (0.022, 0.09), (0, 0.105)], BONE, (-0.12, -0.085, z + 0.085), 6, rot(0, 78, 20))
    knife(p, (0.0, -0.22, z + 0.028), 68)
    knife(p, (0.32, -0.29, z), 14, 0.2, 0.03)
    loaf(p, (0.60, 0.10, z), 0.30, 24, 0.16)
    loaf(p, (0.68, -0.13, z), 0.27, -10, 0.14)
    loaf(p, (0.64, -0.02, z + 0.075), 0.24, 60, 0.13)
    g0, g1 = 38, 360                                          # krąg sera bez klina
    p.lathe([(0.108, 0), (0.114, 0.012), (0.114, 0.07), (0.106, 0.08), (0, 0.08)], WAX, (0.24, 0.17, z), 12, tone=(0.92, 0.70, 0.30), a0=g0, a1=g1)
    for a in (g0, g1):
        d = V(math.cos(math.radians(a)), math.sin(math.radians(a)), 0)
        o = V(0.24, 0.17, z)
        f = p.add([o, o + d * 0.112, o + d * 0.112 + V(0, 0, 0.08), o + V(0, 0, 0.08)], [[0, 1, 2, 3] if a == g0 else [3, 2, 1, 0]], WAX, tone=(1.0, 0.85, 0.48))
        inside = V(math.cos(math.radians(g0 / 2)), math.sin(math.radians(g0 / 2)), 0)
        if f[0].normal.dot(inside) < 0:
            f[0].normal_flip()
    p.lathe([(0.07, 0), (0.15, 0.065), (0.155, 0.078), (0.142, 0.078), (0.06, 0.02)], OAK, (-0.72, 0.12, z), 11, tone=0.95)      # misa z jabłkami
    for i, (x, y, k) in enumerate(((-0.77, 0.10, 0), (-0.68, 0.15, 0), (-0.70, 0.06, 0), (-0.74, 0.18, 0), (-0.72, 0.115, 0.05))):
        apple(p, (x, y, z + 0.022 + k), 0.04, ((0.55, 0.10, 0.06), (0.45, 0.42, 0.10), (0.6, 0.16, 0.08))[i % 3])
    p.pot((-0.42, 0.24, z), 0.075, 0.17, LEATHER, 8, 0.6, CLAY, 1)
    for i in range(4):                                        # marchwie
        a = math.radians(-20 + i * 9)
        q = V(-0.86 + i * 0.012, -0.26 + i * 0.028, z + 0.016)
        d = V(math.cos(a), math.sin(a), 0)
        p.lathe([(0, 0), (0.009, 0.03), (0.018, 0.15), (0, 0.165)], WAX, q, 5, frame(d), (0.80, 0.33, 0.10))
        p.add([q + d * 0.16, q + d * 0.24 + V(0, 0.02, 0.012), q + d * 0.25 + V(0, -0.015, 0.006)], [[0, 1, 2], ], LINEN, tone=HERB)
    p.pot((0.93, 0.26, z), 0.06, 0.12, LEATHER, 7, 0.75, GLAZE, 0)
    for x, r in ((-0.6, 0.15), (0.45, 0.17)):                 # worek i kocioł na dolnej półce
        if x < 0:
            p.lathe([(r * 0.8, 0), (r * 1.05, 0.08), (r * 0.9, 0.19), (r * 0.35, 0.25), (r * 0.55, 0.30), (0, 0.27)], LINEN, (x, 0, 0.23), 9, tone=(0.75, 0.66, 0.5), wob=0.08)
        else:
            p.pot((x, 0, 0.23), r, 0.26, IRON, 10, 0.88, 1.0, 0)
    p.col((0, 0, H - 0.05), (2.2, 0.9, 0.1))
    p.col((0, 0, 0.37), (2.02, 0.8, 0.74))


@prop
def kitchen_shelf(p):
    """Dwie półki na wspornikach: garnki, misy, butelki, pod spodem haki z kubkami; początek = dolna krawędź, na ścianie."""
    for z in (0.32, 0.80):
        p.box((0, -0.165, z), (1.6, 0.33, 0.04), OAK, ch=0.008, ends=False)
        p.box((0, -0.322, z + 0.035), (1.56, 0.014, 0.03), OAK, ch=0.003, ends=False)
    for s in (-1, 1):
        x = s * 0.66
        p.box((x, -0.02, 0.56), (0.07, 0.04, 0.98), OAK, ch=0.007, ends=False)
        for z in (0.30, 0.78):
            p.prism([V(x - 0.02, -0.04, z), V(x - 0.02, -0.28, z), V(x - 0.02, -0.27, z - 0.035), V(x - 0.02, -0.13, z - 0.09), V(x - 0.02, -0.075, z - 0.2), V(x - 0.02, -0.04, z - 0.22)], (0.04, 0, 0), OAK, 0, Y)
    p.box((0, -0.018, 0.17), (1.5, 0.03, 0.06), OAK, ch=0.006, ends=False)
    z = 0.34
    x = -0.66
    row = [(0.095, 0.22, CLAY, 0.6, 1), (0.08, 0.17, GLAZE, 0.75, 0), (0.10, 0.25, (0.5, 0.42, 0.36), 0.55, 2), (0.09, 0.2, (0.62, 0.58, 0.42), 0.7, 0)]
    for r, h, t, nk, hd in row:
        x += r
        p.pot((x, -0.17 + rnd.uniform(-0.02, 0.02), z), r, h, LEATHER, 7, nk, t, 0 if hd == 0 else 1)
        if hd == 0:                                           # czapka z płótna związana sznurkiem
            p.lathe([(r * nk * 1.34, h * 0.9), (r * nk * 1.2, h * 1.0), (0, h * 1.06)], LINEN, (x, -0.17, z), 7, tone=(0.8, 0.72, 0.55), wob=0.08)
        x += r + 0.04
    for i in range(3):                                        # stos mis
        p.lathe([(0.045, 0), (0.105 - i * 0.006, 0.055), (0.095 - i * 0.006, 0.055), (0, 0.02)], OAK, (0.33, -0.17, z + i * 0.026), 9, tone=0.95 - i * 0.1)
    for i, x in enumerate((0.50, 0.59, 0.68)):                # butelki
        t = ((0.16, 0.24, 0.12), (0.26, 0.16, 0.07), (0.12, 0.2, 0.2))[i]
        p.lathe([(0.036, 0), (0.037, 0.13), (0.012, 0.17), (0.013, 0.23), (0, 0.232)], WAX, (x, -0.2 + 0.05 * (i % 2), z), 6, tone=t)
    z = 0.82
    p.lathe([(0.10, 0), (0.115, 0.02), (0.115, 0.20), (0.10, 0.215), (0, 0.215)], OAK, (-0.60, -0.165, z), 9)      # faska
    for q in (0.05, 0.17):
        p.lathe([(0.113, -0.013), (0.122, 0), (0.113, 0.013)], IRON, (-0.60, -0.165, z + q), 9)
    p.lathe([(0.135, -0.012), (0.14, 0.0), (0.08, 0.02), (0, 0.022)], MARBLE, (-0.30, -0.045, z + 0.145), 10, frame(V(0, -1, 0.22)), (0.80, 0.74, 0.62))
    p.lathe([(0.115, -0.012), (0.12, 0.0), (0.07, 0.018), (0, 0.02)], GOLD, (-0.06, -0.05, z + 0.125), 10, frame(V(0, -1, 0.25)))
    p.pot((0.17, -0.18, z), 0.075, 0.25, LEATHER, 8, 0.5, CLAY, 1)
    loaf(p, (0.62, -0.17, z), 0.22, 12, 0.13)
    for i, x in enumerate((-0.5, -0.28, -0.05, 0.2, 0.45)):   # haki i kubki
        p.tube([V(x, -0.03, 0.18), V(x, -0.07, 0.165), V(x, -0.055, 0.125)], 0.006, IRON, 3)
        if i in (0, 2, 3):
            p.lathe([(0.032, 0), (0.038, 0.085), (0.032, 0.085), (0, 0.07)], OAK if i else GOLD, (x, -0.075, 0.045), 7, rot(16, 0, 0))
        else:
            garlic(p, (x, -0.06, 0.14), 3) if i == 1 else herbs(p, (x, -0.06, 0.13), 0.2, HERB, 7, 9, 0.05)
    p.box((0, -0.004, 0.02), (0.02, 0.008, 0.02), IRON, ch=0)


@prop
def hanging_pots(p):
    """Żelazna listwa z hakami: patelnie, rondel, kocioł, chochla, sito, czosnek; początek = środek listwy."""
    p.strap([V(-0.8, -0.05, 0), V(0.8, -0.05, 0)], 0.035, 0.01, IRON, Z)
    for x in (-0.72, 0.0, 0.72):
        p.strap([V(x, 0, 0.045), V(x, -0.006, -0.03)], 0.04, 0.008, IRON, X)
        p.strap([V(x, 0, 0.0), V(x, -0.055, 0.0)], 0.03, 0.012, IRON, X)
    hooks = {}
    for x in (-0.66, -0.43, -0.2, 0.05, 0.27, 0.46, 0.66):
        p.tube([V(x, -0.05, 0.02), V(x, -0.068, 0.015), V(x, -0.068, -0.04), V(x, -0.092, -0.055), V(x, -0.11, -0.035)], 0.005, IRON, 4)
        hooks[x] = V(x, -0.092, -0.05)

    def pan(x, L, r, d, m, tone=1.0):
        h = hooks[x]
        p.ring(h + V(0, 0, -0.014), 0.013, 0.004, m, X, 6, 3, tone)
        p.strap([h + V(0, 0, -0.025), h + V(0, 0.005, -L * 0.6), h + V(0, 0.012, -L)], 0.022, 0.008, m, X, tone=tone)
        p.lathe([(0, 0), (r * 0.82, 0), (r, d), (r * 0.94, d), (r * 0.76, 0.012), (0, 0.012)], m, h + V(0, 0.028, -L - r * 0.93), 12, frame(V(0, -1, -0.06)), tone)
    pan(-0.66, 0.44, 0.13, 0.05, IRON)
    pan(-0.43, 0.20, 0.095, 0.085, GOLD, (0.95, 0.62, 0.45))
    pan(0.27, 0.33, 0.10, 0.045, IRON)
    h = hooks[-0.2]                                           # chochla
    p.tube([h, h + V(0, -0.002, -0.30)], 0.006, IRON, 5)
    p.lathe([(0, 0), (0.035, 0.012), (0.045, 0.035), (0.038, 0.035), (0, 0.016)], IRON, h + V(0, 0.01, -0.335), 8, frame(V(0, -0.85, 0.5)))
    garlic(p, hooks[0.05], 9)
    h = hooks[0.46]                                           # widelec do mięsa
    p.tube([h, h + V(0, 0, -0.30)], 0.006, IRON, 5)
    for s in (-1, 1):
        p.tube([h + V(0, 0, -0.29), h + V(s * 0.02, 0, -0.33), h + V(s * 0.02, -0.005, -0.44)], [0.006, 0.005, 0.002], IRON, 4)
    h = hooks[0.66] + V(0, -0.075, 0)                         # kociołek na pałąku
    arcp = [h + V(math.cos(math.radians(t)) * 0.105, 0, -0.10 + 0.10 * math.sin(math.radians(t))) for t in range(0, 181, 30)]
    p.tube(arcp, 0.0055, IRON, 4)
    p.lathe([(0, -0.30), (0.06, -0.29), (0.108, -0.23), (0.112, -0.17), (0.098, -0.125), (0.114, -0.105), (0.098, -0.105), (0.085, -0.14), (0, -0.16)], IRON, h, 11)
    for a in (0.6, 2.7, 4.7):
        p.lathe([(0, -0.345), (0.009, -0.34), (0.011, -0.275)], IRON, h + V(math.cos(a) * 0.06, math.sin(a) * 0.06, 0), 4)
    herbs(p, (-0.545, -0.075, -0.02), 0.40, HERB2, 3, 14, 0.08)


@prop
def cask_rack(p):
    """Trzy beczki wina na leżni: dwie na dole, jedna na górze; klepki, obręcze, szpunty i kurki."""
    def cask(c, R, L, tap=True, az=0.0):
        c = Vector(c)
        F = frame(V(0, -1, 0), Z) @ rot(0, 0, az)
        n = 14
        prof = [(0.82, -1), (0.94, -0.62), (1.0, 0), (0.94, 0.62), (0.82, 1)]
        p.lathe([(a * R, b * L / 2) for a, b in prof], OAK, c, n, F)
        for sg in (-1, 1):
            o = c + F @ V(0, 0, sg * (L / 2 - 0.03))
            if sg > 0:
                p.lathe([(R * 0.82, 0.03), (R * 0.76, 0.03), (R * 0.75, 0)], OAK, o, n, F, 0.9)
            nn = F @ V(0, 0, sg)
            p.disc(o, R * 0.755, OAK, nn, n, 0.72)
        for q, k in ((-0.86, 0.862), (-0.52, 0.957), (0.52, 0.957), (0.86, 0.862)):
            q0 = R * k
            ring = [(q0, -0.024), (q0 + 0.010, 0), (q0, 0.024)] if q > 0 else [(q0 + 0.007, -0.022), (q0 + 0.007, 0.022)]   # obręcz; tylne uproszczone
            p.lathe(ring, IRON, c + F @ V(0, 0, q * L / 2), n, F)
        fr = c + V(0, -L / 2 + 0.03, 0)
        p.box(fr + V(0, -0.012, 0.0), (R * 1.36, 0.018, 0.06), OAK, ch=0.004)
        if tap:
            t = fr + V(0, -0.005, -R * 0.52)
            p.lathe([(0.024, 0), (0.015, 0.05), (0.019, 0.13), (0, 0.13)], OAK, t, 6, frame(-Y))
            p.lathe([(0.012, -0.02), (0.009, 0.038), (0.018, 0.055), (0, 0.078)], OAK, t + V(0, -0.075, 0), 5)
    R, L = 0.44, 0.84
    for s in (-1, 1):
        cask((s * 0.60, 0.02, 0.18 + R * 0.96), R, L, True)
    cask((0, 0.02, 0.18 + R * 0.96 + math.sqrt((2 * R) ** 2 - 0.60 ** 2)), R, L, True, 8)
    for y in (-0.27, 0.30):
        p.box((0, y, 0.07), (2.4, 0.13, 0.14), OAK, ch=0.014, ends=False)
        for x in (-1.10, -0.13, 0.13, 1.10):
            s = 1 if x in (-1.10, 0.13) else -1
            p.prism([V(x - s * 0.10, y - 0.055, 0.14), V(x + s * 0.24, y - 0.055, 0.14), V(x - s * 0.10 + s * 0.05, y - 0.055, 0.38), V(x - s * 0.10, y - 0.055, 0.38)], (0, 0.11, 0), OAK, 0, X)
    for s in (-1, 1):
        p.box((s * 1.0, 0.0, 0.05), (0.12, 1.0, 0.10), OAK, ch=0.012, ends=False)
    p.col((0, 0.0, 0.55), (2.2, 0.9, 1.1))
    p.col((0, 0.0, 1.35), (0.86, 0.88, 0.66))


@prop
def hams_herbs(p):
    """Żerdź pod sufitem: szynki, kiełbasy, zioła, cebule; początek = środek żerdzi przy suficie."""
    for s in (-1, 1):
        p.box((s * 0.62, 0, -0.01), (0.08, 0.08, 0.02), IRON, ch=0.003)
        p.chain([(s * 0.62, 0, -0.02), (s * 0.62, 0, -0.23)], 0.07, 0.036, 0.006, seg=2)
    z = -0.25
    p.tube([V(-0.8, 0, z), V(-0.2, 0.004, z - 0.006), V(0.3, -0.004, z - 0.008), V(0.8, 0, z)], 0.021, OAK, 7)
    for x, L, w, a in ((-0.58, 0.44, 0.25, 0.0), (0.10, 0.50, 0.27, 0.5)):            # szynki
        p.tube([V(x, 0, z + 0.03), V(x, 0.0, z - 0.12)], 0.006, LINEN, 4, tone=0.7)
        p.lathe([(0, -L - 0.11), (w * 0.36, -L - 0.08), (w * 0.52, -L * 0.72 - 0.08), (w * 0.44, -L * 0.42 - 0.08), (w * 0.2, -0.17), (w * 0.13, -0.12), (0, -0.10)], LEATHER, (x, 0, z), 9, rot(0, 0, math.degrees(a)), (0.95, 0.50, 0.34), squash=(0.85, 1.0), wob=0.05)
        p.lathe([(0.015, 0), (0.02, 0.03), (0, 0.045)], BONE, (x, 0, z - 0.115), 6)
    for k, x in enumerate((-0.34, -0.29)):                                            # pęta kiełbas
        d = 0.20 + 0.06 * k
        pts = [V(x - 0.03, 0.028, z + 0.015), V(x - 0.035, 0.026, z - d), V(x, 0.015, z - d - 0.10), V(x + 0.035, -0.026, z - d), V(x + 0.03, -0.028, z + 0.015)]
        p.tube([a.lerp(b, t) for a, b in zip(pts, pts[1:]) for t in (0, 0.5)] + [pts[-1]], [0.019, 0.022, 0.018, 0.023, 0.018, 0.022, 0.019, 0.021, 0.018], LEATHER, 6, tone=(0.75, 0.32, 0.24))
    herbs(p, (-0.13, 0, z - 0.005), 0.42, HERB, 4, 18, 0.10)
    herbs(p, (0.36, 0, z - 0.005), 0.50, HERB2, 8, 18, 0.105)
    herbs(p, (0.72, 0, z - 0.005), 0.36, (0.36, 0.30, 0.40), 9, 16, 0.075)
    garlic(p, (0.54, -0.01, z), 8)
    herbs(p, (-0.755, 0, z - 0.005), 0.30, HERB2, 12, 10, 0.05)


# --- sala pamięci rodu -------------------------------------------------------------------------------------------------
@prop
def stained_window(p):
    """Witraż w ostrołuku: kamienna rama, laskowanie, żelazne pręty; początek = środek parapetu, tył na ścianie."""
    w, sp, ri = 1.02, 1.95, 0.90
    n = 7
    g = gothic(w, sp, ri, n, 0.0)
    top = max(q.z for q in g)
    v = [V(q.x, -0.028, 0.06 + q.z) for q in g]
    uv = [(q.x / 1.2 + 0.5, (0.06 + q.z) / 3.0) for q in g]
    p.add(v, [list(range(len(v)))[::-1]], GLASS, [uv[::-1]], None, 1.0, vary=0)
    f = p.bm.faces[-1] if False else None
    back = [V(q.x, -0.012, 0.06 + q.z) for q in g]
    p.add(back, [list(range(len(back)))], GLASS, [uv], None, 0.9, vary=0)
    sec = [(-0.05, 0.045), (0.05, 0.045), (0.05, -0.02), (0.02, -0.05), (-0.02, -0.05), (-0.05, -0.02)]
    line = [V(q.x * 1.075, -0.05, 0.05 + q.z * 1.012) for q in g]
    p.sweep(line, [(b, a) for a, b in sec], MARBLE, side=Y)
    p.box((0, -0.05, 0.035), (1.2, 0.1, 0.07), MARBLE, ch=0.014)
    z1 = 0.06 + sp
    for x in (-w / 6, w / 6):                                 # laskowanie
        p.box((x, -0.035, 0.05 + sp / 2), (0.035, 0.05, sp), MARBLE, ch=0.010, ends=False)
    for i in (-1, 0, 1):
        a = gothic(w / 3, 0.0, 0.27, 3, -0.035)[1:-1]
        p.tube([q + V(i * w / 3, 0, z1 - 0.02) for q in a], 0.02, MARBLE, 5)
    for x, z, r in ((0, z1 + 0.46, 0.145),):
        p.ring((x, -0.035, z), r, 0.021, MARBLE, Y, 14, 5)
        for k in range(5):
            a = k * TAU / 5 + TAU / 4
            p.ring((x + math.cos(a) * 0.070, -0.033, z + math.sin(a) * 0.070), 0.048, 0.010, MARBLE, Y, 8, 4)
    for s in (-1, 1):
        p.tube([V(s * w / 6, -0.035, z1 + 0.18), V(s * 0.13, -0.035, z1 + 0.31), V(s * 0.09, -0.035, z1 + 0.36)], 0.016, MARBLE, 4)
        p.tube([V(s * w / 3, -0.035, z1 + 0.24), V(s * 0.27, -0.035, z1 + 0.36), V(s * 0.15, -0.035, z1 + 0.5)], 0.014, MARBLE, 4)
    for z in (0.45, 0.85, 1.25, 1.65):                        # pręty wiatrowe
        p.box((0, -0.041, z), (w, 0.012, 0.014), IRON, ch=0)


# TODO(blocker: B?) herb rodu nie jest opisany w dokumentach gry; wieża i trzy gwiazdy to neutralne zastępstwo.
def carved_arms(p, c, k=1.0):
    """Rzeźbione godło zamku (wieża i trzy gwiazdy) o wysokości 1.13 * k; `c` = środek płyty, na której leży."""
    M, c = MARBLE, Vector(c)

    def f(pts, y1, t):
        p.prism([c + V(x, 0.002, z) * k for x, z in pts], (0, -y1 * k, 0), M, 0.006 * k, Z, t)
    f([(-0.27, -0.60), (0.27, -0.60), (0.20, -0.46), (-0.20, -0.46)], 0.056, 0.95)
    f([(-0.18, -0.47), (0.18, -0.47), (0.165, 0.02), (-0.165, 0.02)], 0.044, 0.92)
    f([(-0.17, 0.01), (0.17, 0.01), (0.225, 0.09), (0.225, 0.16), (-0.225, 0.16), (-0.225, 0.09)], 0.084, 0.97)
    for i in range(4):                                        # krenelaż
        x = -0.225 + 0.116 * i
        f([(x, 0.15), (x + 0.102, 0.15), (x + 0.102, 0.235), (x, 0.235)], 0.078, 0.97)
    p.box(c + V(0, -0.046, -0.155) * k, V(0.362, 0.014, 0.022) * k, M, ch=0.004 * k, tone=0.95)
    gate = [(0.075, -0.595), (0.075, -0.42), (0.045, -0.36), (0, -0.325), (-0.045, -0.36), (-0.075, -0.42), (-0.075, -0.595)]
    p.add([c + V(x, -0.0575, z) * k for x, z in gate], [list(range(7))], M, centre=c + V(0, 0.1, -0.45) * k, tone=0.16)
    p.tube([c + V(x * 1.12, -0.056, z + (0.012 if z > -0.5 else 0)) * k for x, z in gate], 0.012 * k, M, 4, tone=0.95)
    for x in (-0.075, 0.075):
        w = [(0.018, -0.12), (0.018, -0.03), (0, 0.0), (-0.018, -0.03), (-0.018, -0.12)]
        p.add([c + V(x + a, -0.0465, z) * k for a, z in w], [list(range(5))], M, centre=c + V(x, 0.1, -0.06) * k, tone=0.14)
    for x, z, q in ((-0.205, 0.335, 0.075), (0, 0.445, 0.088), (0.205, 0.335, 0.075)):
        star(p, c + V(x, -0.002, z) * k, q * k, M, 0.045 * k)


@prop
def wall_relief(p):
    """Kamienna płaskorzeźba z godłem zamku (wieża i trzy gwiazdy); początek = środek płyty na ścianie."""
    M = MARBLE
    p.box((0, -0.018, 0), (0.80, 0.036, 1.28), M, ch=0.006, tone=0.62)
    for c, s in (((0, -0.036, -0.655), (0.90, 0.072, 0.09)), ((0, -0.034, 0.665), (0.90, 0.068, 0.07)), ((-0.405, -0.030, 0.0), (0.075, 0.060, 1.24)), ((0.405, -0.030, 0.0), (0.075, 0.060, 1.24))):
        p.box(c, s, M, ch=0.012, ends=False, tone=0.86)
    p.tube([q + V(0, 0, -0.60) for q in gothic(0.66, 0.86, 0.33, 5, -0.040)], 0.018, M, 5, tone=0.86)
    carved_arms(p, (0, -0.034, 0))
    for s in (-1, 1):
        for z in (-0.655, 0.665):
            star(p, (s * 0.405, -0.070, z), 0.030, M, 0.018, 0.95)


@prop
def memorial_table(p):
    """Stół pamięci rodu: kamienny blok z rzeźbioną wieżą i gwiazdami, bieżnik, świece, księga i miecz przodka."""
    M = MARBLE
    p.box((0, 0, 0.05), (1.96, 0.88, 0.10), M, ch=0.018)
    p.box((0, 0.0, 0.14), (1.74, 0.72, 0.08), M, ch=0.02)
    p.box((0, 0.02, 0.52), (1.62, 0.62, 0.70), M, ch=0.012, tone=0.80)
    carved_arms(p, (0, -0.291, 0.535), 0.56)
    for s in (-1, 1):                                         # arkady po bokach godła
        for i in (1, 2):
            g = gothic(0.25, 0.36, 0.17, 3, -0.292)
            p.tube([q + V(s * 0.335 * i, 0, 0.20) for q in g[1:-1]], 0.016, M, 4)
        for x in (0.17, 0.50):
            p.lathe([(0.035, 0.18), (0.022, 0.215), (0.02, 0.50), (0.036, 0.54), (0.03, 0.565)], M, (s * x, -0.295, 0), 6)
        p.box((s * 0.80, -0.285, 0.52), (0.10, 0.10, 0.70), M, ch=0.018, ends=False)
    p.box((0, 0, 0.905), (2.0, 0.9, 0.09), M, ch=0.02)
    zt = 0.952
    path = [(-1.012, -0.36), (-1.016, -0.18), (-1.010, -0.02), (-0.985, 0.004), (-0.5, 0.003), (0, 0.003), (0.5, 0.003), (0.985, 0.004), (1.010, -0.02), (1.016, -0.18), (1.012, -0.36)]

    def runner(u, v):                                         # bieżnik wzdłuż blatu, końce zwisają po bokach
        x, z = path[min(10, round(u * 10))]
        w = 0.23 + 0.006 * math.sin(u * 31)
        return V(x + (0.006 * math.sin(v * 9 + u * 5) if z < -0.1 else 0) * (1 if x > 0 else -1), 0.02 + lerp(-w, w, v), zt + z)
    p.grid(runner, 10, 4, RED, (0, 0, 1.35, 0.23), world=True)
    for v in (0.045, 0.955):
        p.sweep([runner(i / 10, v) + (V(0, 0, 0.002) if 2 < i < 8 else V(0.002 * (1 if i > 5 else -1), 0, 0)) for i in range(11)], [(-0.009, 0), (0.009, 0), (0, 0.003)], GOLD, side=Y, caps=False)
    for s in (-1, 1):                                         # frędzle i lichtarze
        for i in range(5):
            q = runner(0.0 if s < 0 else 1.0, (i + 0.5) / 5)
            p.lathe([(0.013, -0.055), (0.006, -0.012), (0, 0.002)], GOLD, q, 4)
        e = V(s * 0.74, 0.10, zt + 0.004)
        p.lathe([(0.075, 0), (0.078, 0.012), (0.03, 0.03), (0.032, 0.07), (0.017, 0.09), (0.05, 0.112), (0.018, 0.11)], GOLD, e, 6)
        p.candle(e + V(0, 0, 0.10), 0.115, 0.023, "MARK_flame_1" if s < 0 else "MARK_flame_2", 6, 1, 0.05)
    R = rot(24, 0, 0)                                         # księga rodu na pulpicie, przed nią miecz
    z = zt + 0.004
    p.box((0, 0.17, z + 0.045), (0.42, 0.22, 0.012), OAK, R, 0)
    p.box((0, 0.25, z + 0.045), (0.34, 0.012, 0.09), OAK, ch=0)
    p.box((0, 0.075, z + 0.016), (0.42, 0.016, 0.03), OAK, R, 0)
    p.open_book((0, 0.17, z + 0.052), 0.40, 0.26, R, (0.40, 0.12, 0.10))
    sword(p, V(-0.36, -0.13, z + 0.014), X, Y, 0.80, STEEL, 0.050)
    p.col((0, 0, 0.48), (1.98, 0.88, 0.95))


@prop
def bench_low(p):
    """Prosta niska ława: dwie deski siedziska, nogi z desek z wycięciem, rozpora na kliny."""
    H = 0.45
    for k, y in enumerate((-0.126, 0.126)):
        p.box((0, y, H - 0.0225), (0.60 - 0.008 * k, 0.246, 0.045), OAK, ch=0.009, jit=0.002)
    for s in (-1, 1):
        x = s * 0.215
        pts = [(-0.215, 0.0), (-0.075, 0.0), (-0.055, 0.07), (0.0, 0.10), (0.055, 0.07), (0.075, 0.0), (0.215, 0.0), (0.185, 0.30), (0.19, H - 0.045), (-0.19, H - 0.045), (-0.185, 0.30)]
        p.prism([V(x - 0.02, a, b) for a, b in pts], (0.04, 0, 0), OAK, 0.006, Z)
        p.box((s * 0.255, 0, 0.235), (0.022, 0.075, 0.030), OAK, rot(0, s * 8, 0), 0.004)
        for y in (-0.13, 0.13):
            p.stud((s * 0.215, y, H), Z, 0.010, IRON, 6, 0.4)
    p.box((0, 0, 0.225), (0.56, 0.032, 0.085), OAK, ch=0.006)
    p.beam((-0.20, -0.17, H - 0.07), (0.20, -0.17, H - 0.07), 0.045, 0.03, OAK, 0.005)
    p.col((0, 0, H / 2), (0.60, 0.48, H))


# --- wieże ------------------------------------------------------------------------------------------------------------
@prop
def telescope(p):
    """Mosiężna luneta na dębowym trójnogu: tuby, okular, szukacz, łuk z podziałką, pion."""
    c = V(0, 0, 1.30)
    d = V(0, -0.86, 0.36).normalized()
    F = frame(d)
    p.lathe([(0.032, -0.66), (0.036, -0.65), (0.036, -0.60), (0.028, -0.59), (0.028, -0.34), (0.040, -0.33), (0.040, -0.30), (0.036, -0.29), (0.037, 0.08), (0.052, 0.09), (0.052, 0.12), (0.047, 0.13), (0.049, 0.60), (0.062, 0.61), (0.064, 0.70), (0.056, 0.70), (0.052, 0.62)], GOLD, c, 12, F)
    p.disc(c + d * 0.62, 0.053, MARBLE, d, 12, (0.10, 0.14, 0.18))
    p.lathe([(0.028, -0.72), (0.034, -0.715), (0.030, -0.66)], OAK, c, 12, F)
    p.disc(c - d * 0.719, 0.028, IRON, -d, 10, 0.1)
    n = V(0, 0.36, 0.86).normalized()
    p.tube([c + n * 0.066 - d * 0.24, c + n * 0.070], 0.009, GOLD, 5)                                 # szukacz
    for q in (-0.2, -0.04):
        p.box(c + n * 0.052 + d * q, (0.012, 0.03, 0.012), GOLD, F, 0)
    for s in (-1, 1):                                         # widełki
        p.strap([V(0, 0, 1.12), V(s * 0.045, 0, 1.14), V(s * 0.066, 0, 1.20), V(s * 0.062, 0, 1.32)], 0.034, 0.012, GOLD, Y)
        p.lathe([(0.02, 0), (0.022, 0.012), (0.012, 0.018), (0, 0.03)], GOLD, (s * 0.062, 0, 1.30), 7, frame(X * s))
    arcp = [c + V(0.056, math.sin(math.radians(a)) * 0.17, -math.cos(math.radians(a)) * 0.17) for a in range(-40, 81, 20)]
    p.strap(arcp, 0.006, 0.026, GOLD, X)
    p.lathe([(0.05, 1.02), (0.075, 1.035), (0.075, 1.075), (0.035, 1.09), (0.026, 1.13), (0, 1.13)], GOLD, segs=10)
    for i in range(3):
        a = i * TAU / 3 + TAU / 4
        e = V(math.cos(a), math.sin(a), 0)
        s = e.cross(Z)
        for k in (-1, 1):
            p.beam(e * 0.055 + s * k * 0.028 + V(0, 0, 1.04), e * 0.27 + s * k * 0.014 + V(0, 0, 0.46), 0.018, 0.034, OAK, 0.004, e)
        p.beam(e * 0.225 + V(0, 0, 0.56), e * 0.44 + V(0, 0, 0.02), 0.030, 0.030, OAK, 0.005, e)
        p.box(e * 0.255 + V(0, 0, 0.48), (0.05, 0.05, 0.05), GOLD, rot(0, 0, math.degrees(a)), 0.007)
        p.lathe([(0, 0), (0.018, 0.03), (0.02, 0.07)], IRON, e * 0.445, 6)
        p.beam(V(0, 0, 0.62), e * 0.215 + V(0, 0, 0.585), 0.012, 0.02, GOLD, 0)
    p.lathe([(0, 0.585), (0.03, 0.6), (0.035, 0.62), (0.03, 0.64), (0, 0.65)], GOLD, segs=8)
    p.tube([V(0, 0, 0.60), V(0, 0, 0.42)], 0.0022, LINEN, 3)
    p.lathe([(0, 0.34), (0.022, 0.38), (0.016, 0.42), (0, 0.425)], GOLD, segs=7)                       # pion
    p.col((0, 0, 0.55), (0.55, 0.55, 1.1))
    p.col((0, -0.1, 1.35), (0.18, 1.2, 0.5))


@prop
def armillary(p):
    """Sfera armilarna: pierścienie nieba, pochylona oś, kula ziemi, podstawa na czterech nogach."""
    c = V(0, 0, 0.98)
    R = 0.36

    def band(n, r, off=0.0, w=0.026, t=0.005, segs=18, m=GOLD):
        F = frame(n)
        pts = [c + F @ V(math.cos(i * TAU / segs) * r, math.sin(i * TAU / segs) * r, off) for i in range(segs)]
        p.sweep(pts, [(-w / 2, -t), (w / 2, -t), (w / 2, t), (-w / 2, t)], m, side=F @ Z, closed=True)
    ax = V(math.sin(math.radians(23.5)), 0, math.cos(math.radians(23.5)))
    band(Y, R + 0.030, 0, 0.03, 0.006, 20)                    # południk
    band(Z, R + 0.066, 0, 0.018, 0.022, 20, OAK)              # horyzont
    band(ax, R, 0, 0.03)                                      # równik
    band(V(0.02, 0.4, 0.9).normalized(), R - 0.014, 0, 0.055, 0.004)                                   # ekliptyka
    for s in (-1, 1):                                         # zwrotniki
        q = math.radians(26)
        band(ax, R * math.cos(q), s * R * math.sin(q), 0.018, 0.003, 10)
    band(ax.cross(Y), R - 0.004, 0, 0.018, 0.003, 16)
    p.tube([c - ax * (R + 0.06), c + ax * (R + 0.06)], 0.006, GOLD, 5)
    for s in (-1, 1):
        p.lathe([(0.012, 0), (0.017, 0.012), (0, 0.032)], GOLD, c + ax * s * (R + 0.04), 6, frame(ax * s))
    p.lathe([(0, -0.085), (0.05, -0.069), (0.08, -0.03), (0.08, 0.03), (0.05, 0.069), (0, 0.085)], MARBLE, c, 11, frame(ax), (0.34, 0.45, 0.52))
    p.lathe([(0.12, 0.0), (0.14, 0.02), (0.05, 0.06), (0.045, 0.085)], OAK, (0, 0, 0.13), 10)
    p.lathe([(0.05, 0), (0.028, 0.03), (0.026, 0.12), (0.05, 0.16), (0.055, 0.2), (0.026, 0.25), (0.022, 0.32), (0.034, 0.34), (0.02, 0.36)], OAK, (0, 0, 0.21), 7)
    for i in range(4):                                        # podpory horyzontu i nogi
        a = i * TAU / 4 + TAU / 8
        d = V(math.cos(a), math.sin(a), 0)
        p.strap(bez(V(0, 0, 0.545), d * 0.26 + V(0, 0, 0.50), d * 0.47 + V(0, 0, 0.66), d * (R + 0.07) + V(0, 0, 0.965), 5), 0.022, 0.012, GOLD, d.cross(Z))
        p.strap(bez(V(0, 0, 0.17), d * 0.12 + V(0, 0, 0.17), d * 0.18 + V(0, 0, 0.13), d * 0.29 + V(0, 0, 0.02), 4), 0.06, 0.038, OAK, d.cross(Z))
        p.lathe([(0.034, 0), (0.034, 0.022), (0, 0.042)], GOLD, d * 0.295, 6)
    p.col((0, 0, 0.3), (0.5, 0.5, 0.6))
    p.col((0, 0, 0.97), (0.78, 0.78, 0.8))


@prop
def alchemy_table(p):
    """Stół alchemika: retorta na palniku, kolby, moździerz, czaszka, księga, nadstawka z fiolkami, wypalone plamy."""
    H = 0.80
    planks_top(p, 1.8, 0.8, H, 0.055, 4, ch=0.008, clamps=False)
    for sx in (-1, 1):
        for sy in (-1, 1):
            p.box((sx * 0.80, sy * 0.32, H / 2 - 0.03), (0.075, 0.075, H - 0.055), OAK, ch=0.009, ends=False)
        p.box((sx * 0.80, 0, 0.16), (0.045, 0.58, 0.06), OAK, ch=0, ends=False)
    p.box((0, 0.32, 0.16), (1.56, 0.045, 0.06), OAK, ch=0.006, ends=False)
    p.box((0, -0.33, H - 0.095), (1.56, 0.03, 0.08), OAK, ch=0.005, ends=False)
    z = H
    for x in (-0.78, 0.78):                                   # nadstawka
        p.box((x, 0.30, z + 0.24), (0.035, 0.17, 0.48), OAK, ch=0.006, ends=False)
    for q in (0.24, 0.47):
        p.box((0, 0.30, z + q), (1.55, 0.17, 0.026), OAK, ch=0, ends=False)
    G1, G2, G3, G4 = (0.14, 0.34, 0.16), (0.42, 0.12, 0.08), (0.12, 0.20, 0.40), (0.48, 0.38, 0.12)

    def flask(c, r, h, liq, kind=0):
        if kind == 0:                                         # kolba kulista
            prof = [(r * 0.45, 0), (r, r * 0.75), (r * 0.8, r * 1.5), (r * 0.24, r * 1.95), (r * 0.22, h), (r * 0.34, h + 0.005), (0, h - 0.01)]
        elif kind == 1:                                       # kolba stożkowa
            prof = [(r, 0), (r, r * 0.18), (r * 0.26, h * 0.66), (r * 0.24, h), (r * 0.36, h + 0.004), (0, h - 0.01)]
        else:                                                 # fiolka z korkiem
            prof = [(r, 0), (r, h * 0.62), (r * 0.45, h * 0.76), (r * 0.45, h), (0, h)]
        if kind == 2:
            p.lathe(prof[:-1], WAX, c, 5, tone=liq)
            p.lathe([(r * 0.46, 0), (0, r * 0.7)], OAK, Vector(c) + V(0, 0, h - 0.002), 4)
        else:
            p.lathe(prof, WAX, c, 6, tone=liq)
    x = -0.70
    for i in range(6):
        flask((x, 0.29, z + 0.253), (0.024, 0.030, 0.022, 0.034)[i % 4], (0.12, 0.10, 0.14, 0.11)[i % 4], (G1, G4, G2, G3)[(i * 3) % 4], 2)
        x += 0.085 if i != 3 else 0.30
    p.book((0.55, 0.30, z + 0.253), 0.13, 0.17, 0.035, rot(0, 0, 82), (0.5, 0.4, 0.5))
    p.skull((-0.52, 0.27, z + 0.483 + 0.118), rot(0, 0, 14), 0.96)
    p.book((0.42, 0.30, z + 0.483), 0.15, 0.20, 0.045, rot(0, 0, 96), (0.6, 0.35, 0.3))
    c = V(-0.30, -0.02, z)                                    # retorta na trójnogu z palnikiem
    p.ring(c + V(0, 0, 0.135), 0.062, 0.005, IRON, Z, 9, 3)
    for i in range(3):
        a = i * TAU / 3 + 0.5
        d = V(math.cos(a), math.sin(a), 0)
        p.tube([c + d * 0.062 + V(0, 0, 0.135), c + d * 0.088], 0.0055, IRON, 4)
    p.lathe([(0.032, 0), (0.036, 0.02), (0.014, 0.04), (0.012, 0.05), (0, 0.05)], GOLD, c, 6)
    p.flame(c + V(0, 0, 0.05), 0.07, "MARK_flame")
    p.lathe([(0, -0.085), (0.06, -0.066), (0.088, 0.0), (0.066, 0.06), (0.03, 0.085)], WAX, c + V(0, 0, 0.205), 9, tone=G1)
    neck = bez(c + V(0, 0, 0.27), c + V(0.0, 0, 0.36), c + V(0.12, 0.0, 0.36), c + V(0.34, 0.0, 0.17), 5)
    p.tube(neck, [0.034, 0.030, 0.024, 0.018, 0.014, 0.011][:len(neck)], WAX, 5, tone=(0.45, 0.55, 0.48))
    flask(c + V(0.345, 0, 0), 0.055, 0.165, G4, 0)
    flask((0.32, 0.08, z), 0.065, 0.19, G3, 1)
    flask((0.21, -0.20, z), 0.042, 0.12, G2, 1)
    p.lathe([(0.05, 0), (0.055, 0.012), (0.04, 0.02), (0.072, 0.09), (0.062, 0.09), (0, 0.045)], MARBLE, (0.55, 0.03, z), 7, tone=0.8)   # moździerz
    p.lathe([(0.018, 0), (0.012, 0.05), (0.012, 0.13), (0, 0.14)], MARBLE, (0.55, 0.035, z + 0.04), 4, rot(-8, 28, 0), 0.9)
    p.open_book((0.62, -0.20, z), 0.34, 0.24, rot(0, 0, -12), (0.30, 0.22, 0.34))
    e = V(-0.76, -0.10, z)
    p.lathe([(0.05, 0), (0.035, 0.006), (0, 0.006)], WAX, e, 8, wob=0.15)
    p.candle(e, 0.10, 0.024, None, 6, 0, 0.05)
    p.disc((-0.02, -0.25, z + 0.002), 0.075, CHAR, Z, 9)
    p.pot((0.35, 0.0, 0.0), 0.16, 0.30, IRON, 7, 0.85, handle=0)
    p.col((0, 0, H - 0.04), (1.8, 0.8, 0.08))
    p.col((0, 0.30, 1.05), (1.6, 0.2, 0.5))
    for s in (-1, 1):
        p.col((s * 0.80, 0, 0.37), (0.1, 0.72, 0.74))


@prop
def arrow_barrel(p):
    """Beczułka pełna strzał z kolorowymi lotkami."""
    n = 12
    p.lathe([(0.19, 0), (0.228, 0.16), (0.24, 0.30), (0.228, 0.44), (0.20, 0.62), (0.176, 0.62), (0.184, 0.51)], OAK, segs=n)
    p.disc((0, 0, 0.51), 0.185, OAK, Z, n, 0.10)
    for z, r in ((0.07, 0.210), (0.20, 0.236), (0.41, 0.234), (0.555, 0.213)):
        p.lathe([(r - 0.004, z - 0.02), (r + 0.006, z - 0.016), (r + 0.006, z + 0.016), (r - 0.006, z + 0.02)], IRON, segs=n)
    r = random.Random(6)
    for i in range(19):
        a = i * 2.4
        q = 0.135 * math.sqrt((i + 0.6) / 19)
        b = V(math.cos(a) * q * 0.75, math.sin(a) * q * 0.75, 0.5)
        L = r.uniform(0.33, 0.47)
        e = b + V(math.cos(a) * q * 0.62 + r.uniform(-0.02, 0.02), math.sin(a) * q * 0.62, L)
        p.tube([b, e], 0.0048, OAK, 3, tone=(1.0, 0.95, 0.85), caps=False)
        fletch(p, e, (e - b).normalized(), a, (0.45, 0.08, 0.07) if i % 3 == 0 else (0.95, 0.92, 0.85))
    p.col((0, 0, 0.35), (0.42, 0.42, 0.7))


@prop
def ballista(p):
    """Balista wałowa: łoże na stojaku, dwa ramiona w wiązkach skręconych lin, cięciwa, wciągarka, bełt."""
    for s in (-1, 1):                                         # stojak
        p.beam((s * 0.48, -0.55, 0.06), (s * 0.48, 1.05, 0.06), 0.13, 0.12, OAK, 0.014, ends=True)
        p.beam((s * 0.48, -0.42, 0.10), (s * 0.10, -0.05, 0.86), 0.10, 0.09, OAK, 0.012, Y)
        p.beam((s * 0.48, 0.92, 0.10), (s * 0.10, 0.12, 0.80), 0.09, 0.08, OAK, 0.012, Y)
    for y in (-0.40, 0.88):
        p.beam((-0.56, y, 0.14), (0.56, y, 0.14), 0.11, 0.09, OAK, 0.012, ends=True)
    p.box((0, 0.03, 0.84), (0.34, 0.34, 0.12), OAK, ch=0.016)
    p.lathe([(0.10, 0.90), (0.10, 0.97), (0.07, 0.985)], IRON, (0, 0.03, 0), 10)
    R = rot(-6, 0, 0)                                         # łoże pochylone o 6 stopni
    o = V(0, 0.03, 1.10)

    def W(x, y, z):
        return o + R @ V(x, y, z)
    p.box(W(0, 0.10, -0.03), (0.17, 2.36, 0.16), OAK, R, 0.014)
    for s in (-1, 1):
        p.box(W(s * 0.055, 0.02, 0.065), (0.035, 2.1, 0.04), OAK, R, 0.006, ends=False)
        p.box(W(s * 0.088, 0.10, -0.03), (0.008, 1.9, 0.05), IRON, R, 0)
    yf = -0.78                                                # rama sprężyn
    for zz in (-0.17, 0.25):
        p.box(W(0, yf, zz), (0.96, 0.20, 0.07), OAK, R, 0.012)
        p.box(W(0, yf - 0.103, zz), (0.94, 0.008, 0.035), IRON, R, 0)
    for s in (-1, 1):
        for x in (0.17, 0.45):
            p.box(W(s * x, yf, 0.04), (0.055, 0.17, 0.36), OAK, R, 0.008, ends=False)
        x = s * 0.31
        for k in range(4):                                    # wiązka skręconych lin
            a = k * TAU / 4
            q = [W(x + math.cos(a + t * 1.2) * 0.04, yf + math.sin(a + t * 1.2) * 0.04, lerp(-0.14, 0.22, t)) for t in (0, 0.5, 1)]
            p.tube(q, 0.030, LINEN, 5, caps=False, tone=(0.72, 0.6, 0.42))
        for zz in (-0.205, 0.285):
            p.lathe([(0.085, 0), (0.09, 0.012), (0.09, 0.03), (0.055, 0.045), (0, 0.045)], IRON, W(x, yf, zz), 9, R if zz > 0 else R @ rot(180, 0, 0))
        tip = W(s * 1.07, yf + 0.36, 0.04)
        root = W(s * 0.27, yf + 0.02, 0.04)
        p.sweep([root, root.lerp(tip, 0.5) + R @ V(0, -0.03, 0), tip], [(-0.035, -0.028), (0.035, -0.028), (0.035, 0.028), (-0.035, 0.028)], OAK, side=R @ Z, scale=[1.15, 1.0, 0.62])
        p.tube([tip + R @ V(-s * 0.05, -0.012, -0.024), tip + R @ V(-s * 0.05, -0.012, 0.024)], 0.030, IRON, 6)
        p.tube([tip + R @ V(-s * 0.05, -0.01, 0), W(s * 0.05, 0.42, 0.085)], 0.0085, LINEN, 4, tone=(0.8, 0.7, 0.5))
    p.box(W(0, 0.44, 0.075), (0.09, 0.10, 0.06), IRON, R, 0.010)                                      # zamek i bełt
    p.tube([W(0, 0.40, 0.105), W(0, -1.03, 0.105)], 0.018, OAK, 6)
    p.lathe([(0.020, 0), (0.038, 0.03), (0, 0.17)], STEEL, W(0, -1.02, 0.105), 4, frame(R @ -Y))
    fletch(p, W(0, 0.40, 0.105), R @ Y, 0.0, (0.45, 0.08, 0.07), 2.4)
    d0 = W(0, 1.08, 0.08)                                     # wciągarka
    p.tube([W(-0.26, 1.08, 0.08), W(0.26, 1.08, 0.08)], 0.045, OAK, 8)
    p.lathe([(0.06, -0.075), (0.052, -0.06), (0.052, 0.06), (0.06, 0.075)], LINEN, d0, 9, frame(X), (0.72, 0.6, 0.42))
    p.tube([W(0, 1.04, 0.115), W(0, 0.49, 0.09)], 0.009, LINEN, 4, tone=(0.72, 0.6, 0.42))
    for s in (-1, 1):
        p.box(W(s * 0.13, 1.08, 0.02), (0.05, 0.15, 0.22), OAK, R, 0.008)
        for k in range(2):
            a = k * TAU / 4 + 0.4
            dd = R @ V(0, math.cos(a), math.sin(a))
            c = W(s * 0.245, 1.08, 0.08)
            p.tube([c - dd * 0.19, c + dd * 0.19], 0.014, OAK, 5)
    p.col((0, 0.25, 0.45), (1.1, 1.6, 0.9))
    p.col((0, 0.10, 1.12), (0.36, 2.4, 0.5))
    p.col((0, -0.62, 1.25), (2.1, 0.5, 0.5))


@prop
def winch(p):
    """Kołowrót brony: bęben z łańcuchem, koła z rączkami, zapadka, dębowy kozioł."""
    H = 0.80
    for s in (-1, 1):
        x = s * 0.52
        p.box((x, 0, 0.05), (0.13, 0.90, 0.10), OAK, ch=0.014, ends=False)
        p.box((x, 0, 0.55), (0.12, 0.16, 0.92), OAK, ch=0.014)
        for q in (-1, 1):
            p.beam((x, q * 0.38, 0.08), (x, q * 0.07, 0.62), 0.085, 0.075, OAK, 0.010, X)
        p.box((x, 0, H), (0.135, 0.20, 0.16), IRON, ch=0)
        p.box((x, 0, 1.03), (0.14, 0.18, 0.05), OAK, ch=0)
    for y in (-0.30, 0.30):
        p.box((0, y, 0.06), (1.0, 0.09, 0.08), OAK, ch=0.010, ends=False)
    p.beam((-0.52, 0.0, 0.30), (0.52, 0.0, 0.30), 0.07, 0.09, OAK, 0.010)
    p.tube([V(-0.78, 0, H), V(0.78, 0, H)], 0.030, IRON, 8)
    p.lathe([(0.19, -0.42), (0.19, -0.39), (0.125, -0.385), (0.125, 0.385), (0.19, 0.39), (0.19, 0.42)], OAK, (0, 0, H), 12, frame(X))
    for sg in (-1, 1):
        p.disc((sg * 0.42, 0, H), 0.19, OAK, X * sg, 12)
    for k in range(6):                                        # zwoje łańcucha, wolny koniec schodzi w dół
        x = -0.25 + k * 0.084
        n = 7
        pts = [V(x + 0.07 * i / n - 0.035, math.cos(i * TAU / n) * 0.147, H + math.sin(i * TAU / n) * 0.147) for i in range(n)]
        p.sweep(pts, [(-0.034, -0.012), (0.034, -0.012), (0, 0.020)], IRON, side=X, closed=True, tone=0.85 if k % 2 else 1.0)
    p.chain([V(0.25, -0.155, H - 0.03), V(0.25, -0.160, 0.0)], 0.150, 0.070, 0.0140, sides=3, seg=2)
    for s in (-1, 1):                                         # koła szprychowe z rączkami
        c = V(s * 0.70, 0, H)
        p.lathe([(0.065, -0.045), (0.07, 0), (0.065, 0.045), (0.03, 0.05)], IRON, c, 7, frame(X * s))
        n = 12
        pts = [c + V(0, math.cos(i * TAU / n) * 0.35, math.sin(i * TAU / n) * 0.35) for i in range(n)]
        p.sweep(pts, [(-0.022, -0.024), (0.022, -0.024), (0.022, 0.024), (-0.022, 0.024)], OAK, side=X, closed=True)
        for i in range(6):
            a = i * TAU / 6 + TAU / 12
            d = V(0, math.cos(a), math.sin(a))
            p.beam(c + d * 0.05, c + d * 0.34, 0.034, 0.028, OAK, 0, X)
            p.tube([c + d * 0.36, c + d * 0.47], [0.015, 0.019], OAK, 4)
    p.lathe([(0.15, -0.018), (0.15, 0.018)], IRON, (-0.455, 0, H), 10, frame(X))                      # zapadka
    p.beam((-0.455, -0.24, 0.66), (-0.455, -0.13, 0.86), 0.03, 0.03, IRON, 0.004)
    p.col((0, 0, 0.52), (1.2, 0.5, 1.04))
    for s in (-1, 1):
        p.col((s * 0.70, 0, H), (0.1, 0.82, 0.82))


# --- dziedziniec ------------------------------------------------------------------------------------------------------
@prop
def forge(p):
    """Palenisko kowalskie: murowana misa z żarem, okap na filarach, miech, kleszcze i młoty na drążku."""
    p.box((0, 0, 0.06), (1.98, 1.40, 0.12), STONE, ch=0.02)
    for k in range(3):
        q = 0.02 * (k % 2)
        z, h = (0.12, 0.36, 0.58)[k], (0.24, 0.22, 0.22)[k]
        p.box((-0.12, 0.14, z + h / 2), (1.38 - q, 1.0 - q, h - 0.006), STONE, ch=0.018, jit=0.006)
    for c, s in (((-0.12, -0.335, 0.85), (1.44, 0.16, 0.10)), ((-0.12, 0.60, 0.85), (1.44, 0.16, 0.10)), ((-0.76, 0.13, 0.85), (0.16, 0.80, 0.10)), ((0.52, 0.13, 0.85), (0.16, 0.80, 0.10))):
        p.box(c, s, MARBLE, tone=0.62, ch=0.018, jit=0.005)
    ph = rnd.uniform(0, 6)

    def heap(u, v):
        return V(lerp(-0.70, 0.46, u), lerp(-0.27, 0.54, v), 0.805 + 0.10 * math.sin(math.pi * u) * math.sin(math.pi * v) * (0.8 + 0.3 * math.sin(u * 19 + ph) * math.cos(v * 13)))
    p.grid(heap, 8, 6, EMBER, (0, 0, 0.58, 0.40), world=True)
    for i in range(12):
        a, q = i * 2.4, math.sqrt((i + 0.5) / 12)
        p.blob((-0.12 + math.cos(a) * 0.46 * q, 0.14 + math.sin(a) * 0.30 * q, 0.865 + 0.05 * (1 - q)), (0.10, 0.085, 0.07), CHAR, 0.12, 0, rot(0, 0, i * 50))
    for s in (-1, 1):                                         # okap na filarach i wspornikach
        p.box((-0.12 + s * 0.62, 0.55, 1.28), (0.17, 0.20, 0.78), ROUGH, ch=0.018, jit=0.004, ends=False)
        p.beam((-0.12 + s * 0.62, 0.50, 1.36), (-0.12 + s * 0.62, -0.28, 1.62), 0.055, 0.06, IRON, 0.008)
    lo = [(-0.86, -0.36), (0.62, -0.36), (0.62, 0.66), (-0.86, 0.66)]
    hi = [(-0.40, 0.20), (0.16, 0.20), (0.16, 0.66), (-0.40, 0.66)]
    sides = [[0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]]
    p.add([V(x, y, 1.62) for x, y in lo] + [V(x, y, 2.18) for x, y in hi], sides, STONE, centre=(-0.12, 0.3, 1.8))
    p.add([V(x * 0.97, y * 0.97, 1.63) for x, y in lo] + [V(x, y, 2.0) for x, y in hi], [f[::-1] for f in sides] + [[7, 6, 5, 4]], MARBLE, tone=0.12)
    for a, b in ((lo[0], lo[1]), (lo[1], lo[2]), (lo[3], lo[0])):
        p.beam(V(*a, 1.62), V(*b, 1.62), 0.09, 0.09, OAK, 0.010, ends=True)
    p.box((-0.12, 0.43, 2.36), (0.60, 0.50, 0.40), STONE, ch=0.020, ends=False, grain=Z)
    p.box((-0.12, 0.43, 2.56), (0.70, 0.60, 0.08), STONE, ch=0.018)
    c = V(0.80, 0.18, 0.58)                                   # miech: dwie deski i harmonijka ze skóry
    out = [(-0.16, -0.30), (0.16, -0.30), (0.20, 0.12), (0.05, 0.36), (-0.05, 0.36), (-0.20, 0.12)]
    Rb = rot(-11, 0, 0)
    low = [c + V(x, y, 0) for x, y in out]
    top = [c + V(0, 0, 0.27) + Rb @ V(x, y, 0) for x, y in out]
    p.prism([q - V(0, 0, 0.03) for q in low], (0, 0, 0.03), OAK, 0.005, Y)
    p.prism(top, Rb @ V(0, 0, 0.03), OAK, 0.005, Y)
    v = []
    for k in range(6):
        t, w = k / 5, (0.95, 0.80, 0.95, 0.80, 0.95, 0.90)[k]
        ax = c.lerp(c + V(0, 0, 0.27), t)
        v += [ax + (a.lerp(b, t) - ax) * w for a, b in zip(low, top)]
    p.add(v, [[k * 6 + i, k * 6 + (i + 1) % 6, (k + 1) * 6 + (i + 1) % 6, (k + 1) * 6 + i] for k in range(5) for i in range(6)], LEATHER, None, Z)
    p.lathe([(0.045, 0), (0.03, 0.12), (0.022, 0.30)], IRON, c + V(-0.08, 0.22, 0.10), 7, frame(V(-1, 0.0, 0.25)))
    p.beam(c + V(0, -0.46, 0.36), c + V(0, -0.2, 0.315), 0.035, 0.03, OAK, 0.005)
    for x, y in ((-0.13, -0.22), (0.13, -0.22), (-0.13, 0.14), (0.13, 0.14)):
        p.box((c.x + x, c.y + y, 0.33), (0.05, 0.05, 0.46), OAK, ch=0.007, ends=False)
    p.tube([V(-0.80, -0.44, 1.50), V(0.56, -0.44, 1.50)], 0.009, IRON, 5)                             # drążek z narzędziami
    for s in (-0.80, 0.56):
        p.strap([V(s, -0.40, 1.60), V(s, -0.45, 1.56), V(s, -0.445, 1.49)], 0.02, 0.006, IRON, X)
    for x, L in ((-0.62, 0.50), (-0.46, 0.56)):               # kleszcze
        q = V(x, -0.455, 1.50)
        for g in (-1, 1):
            p.tube([q + V(g * 0.03, 0, 0.0), q + V(g * 0.022, 0, -L * 0.55), q + V(-g * 0.004, 0, -L * 0.72), q + V(-g * 0.026, 0, -L * 0.88), q + V(-g * 0.006, 0, -L)], 0.007, IRON, 4)
    for x in (0.28, 0.42):                                    # młoty
        q = V(x, -0.455, 1.50)
        p.tube([q + V(0, 0, 0.02), q + V(0, 0, -0.36)], 0.013, OAK, 6)
        p.box(q + V(0, 0, 0.045), (0.12, 0.05, 0.055), IRON, ch=0.009)
    p.mark("MARK_flame", (-0.12, 0.13, 1.06))
    p.col((-0.05, 0.13, 0.45), (1.6, 1.16, 0.9))
    p.col((-0.12, 0.28, 2.1), (1.5, 0.95, 1.0))
    for s in (-1, 1):
        p.col((-0.12 + s * 0.62, 0.55, 1.26), (0.2, 0.22, 0.72))
    p.col((0.80, 0.16, 0.45), (0.42, 0.75, 0.9))


@prop
def training_dummy(p):
    """Manekin ćwiczebny: słomiany tors w skórzanym kaftanie, ramiona z drąga, garnek zamiast hełmu, tarcza."""
    p.beam((-0.36, 0, 0.05), (0.36, 0, 0.05), 0.11, 0.10, OAK, 0.014, ends=True)
    p.beam((0, -0.25, 0.05), (0, 0.25, 0.05), 0.11, 0.10, OAK, 0.014, ends=True)
    for a in (0, 90, 180, 270):
        d = rot(0, 0, a) @ X
        p.beam(d * (0.26 if a % 180 == 0 else 0.19) + V(0, 0, 0.09), d * 0.03 + V(0, 0, 0.42), 0.05, 0.05, OAK, 0.007, d.cross(Z))
    p.box((0, 0, 0.80), (0.08, 0.08, 1.5), OAK, ch=0.010, ends=False)
    p.tube([V(-0.45, -0.01, 1.36), V(0.45, 0.01, 1.38)], 0.030, OAK, 7)
    prof = [(0.13, 0.74), (0.17, 0.80), (0.155, 0.95), (0.19, 1.15), (0.205, 1.30), (0.17, 1.41), (0.07, 1.47)]
    p.lathe(prof, LINEN, (0, 0, 0), 12, tone=(0.74, 0.62, 0.44), squash=(1.0, 0.78), wob=0.03)
    p.lathe([(a * 1.07, b) for a, b in prof[2:-1]], LEATHER, (0, 0, 0), 12, tone=0.9, squash=(1.0, 0.80), wob=0.0)
    for z, r in ((0.86, 0.178), (1.02, 0.186), (1.22, 0.218)):
        pts = [V(math.cos(i * TAU / 12) * r, math.sin(i * TAU / 12) * r * 0.79, z + 0.008 * math.sin(i * 2)) for i in range(12)]
        p.sweep(pts, [(-0.013, -0.004), (0.013, -0.004), (0, 0.010)], LINEN, side=Z, closed=True, tone=(0.6, 0.46, 0.28))
    for s in (-1, 1):                                         # rękawy ze słomy
        p.lathe([(0.075, 0), (0.078, 0.10), (0.060, 0.24), (0.064, 0.27)], LINEN, (s * 0.12, 0, 1.37), 8, frame(V(s, 0, 0.02)), (0.74, 0.62, 0.44), wob=0.05)
        for i in range(9):
            a = i * TAU / 9
            q = V(s * 0.385, math.cos(a) * 0.05, 1.375 + math.sin(a) * 0.05)
            p.add([q + V(0, 0.012, 0), q - V(0, 0.012, 0), q + V(s * rnd.uniform(0.05, 0.085), math.cos(a) * 0.03, math.sin(a) * 0.03)], [[0, 1, 2]], LINEN, tone=(0.70, 0.56, 0.32))
    for i in range(16):                                       # słoma pod kaftanem
        a = i * TAU / 16
        q = V(math.cos(a) * 0.135, math.sin(a) * 0.105, 0.765)
        t = V(-math.sin(a), math.cos(a), 0) * 0.02
        p.add([q - t, q + t, q + V(math.cos(a) * 0.05, math.sin(a) * 0.05, -rnd.uniform(0.07, 0.12))], [[0, 1, 2]], LINEN, tone=(0.70, 0.56, 0.32))
    p.blob((0, 0, 1.60), (0.22, 0.21, 0.25), LINEN, 0.05, 1, tone=(0.80, 0.70, 0.52))
    p.lathe([(0.128, 1.63), (0.146, 1.605), (0.138, 1.64), (0.128, 1.76), (0.07, 1.85), (0, 1.87)], IRON, segs=11)
    for s in (-1, 1):                                         # wyszyte oczy i usta
        for g in (-1, 1):
            p.beam((s * 0.04 - 0.014, -0.108, 1.575 - g * 0.014), (s * 0.04 + 0.014, -0.108, 1.575 + g * 0.014), 0.006, 0.006, CHAR, 0)
    p.beam((-0.045, -0.104, 1.525), (0.045, -0.104, 1.52), 0.006, 0.006, CHAR, 0)
    p.disc((0, -0.190, 1.17), 0.080, LINEN, -Y, 12, (0.85, 0.78, 0.62))                                 # cel na piersi
    p.disc((0, -0.192, 1.17), 0.045, LINEN, -Y, 10, (0.55, 0.10, 0.08))
    p.shield((0.36, -0.065, 1.28), 0.30, 0.36, OAK, 0.035, IRON, rot(0, 0, 0), 0.011, 4, 5, False)
    p.col((0, 0, 0.95), (0.42, 0.36, 1.9))


@prop
def archery_target(p):
    """Tarcza łucznicza: mata słomiana na trójnogu, malowane pola, sznur na krawędzi, wbite strzały."""
    R = rot(-12, 0, 0)
    c = V(0, -0.02, 1.02)
    F = R @ frame(-Y, Z)

    def W(x, y, z):
        return c + R @ V(x, y, z)
    p.lathe([(0.52, -0.075), (0.555, -0.04), (0.565, 0.02), (0.535, 0.07), (0.50, 0.085)], STRAW, c, 20, F)
    p.disc(W(0, 0.075, 0), 0.525, STRAW, R @ Y, 20)
    cols = [(0.52, (0.86, 0.80, 0.66)), (0.40, (0.16, 0.20, 0.30)), (0.29, (0.86, 0.80, 0.66)), (0.18, (0.55, 0.10, 0.08)), (0.07, (0.82, 0.62, 0.18))]
    rr = [q[0] for q in cols] + [0.0]
    for i, (r0, t) in enumerate(cols):
        p.lathe([(r0, 0.086 + 0.004 * i), (rr[i + 1], 0.086 + 0.004 * (i + 1))], LINEN, c, 20, F, t)
    for i in range(16):                                       # sznur obszywający krawędź
        a0, a1 = i * TAU / 16, (i + 0.55) * TAU / 16
        am = (a0 + a1) / 2
        p.tube([c + F @ V(math.cos(a0) * 0.50, math.sin(a0) * 0.50, 0.090), c + F @ V(math.cos(am) * 0.575, math.sin(am) * 0.575, 0.02), c + F @ V(math.cos(a1) * 0.52, math.sin(a1) * 0.52, -0.075)], 0.009, LINEN, 3, caps=False, tone=(0.55, 0.42, 0.25))
    for s in (-1, 1):
        p.beam((s * 0.52, 0.04, 0.0), (s * 0.13, 0.215, 1.58), 0.065, 0.055, OAK, 0.008, Y)
        p.tube([W(s * 0.30, 0.10, -0.50), W(s * 0.31, -0.14, -0.53)], 0.02, OAK, 5)
    p.beam((0, 0.37, 0.0), (0, 0.215, 1.54), 0.06, 0.06, OAK, 0.008, X)
    p.beam((-0.45, 0.075, 0.36), (0.45, 0.075, 0.36), 0.05, 0.07, OAK, 0.008)
    p.tube([V(-0.18, 0.205, 1.47), V(0.18, 0.205, 1.47)], 0.022, OAK, 6)
    for i, (x, z, ax, az) in enumerate(((0.04, 0.05, 6, -5), (-0.14, 0.17, -4, 7), (0.22, -0.12, 3, 10), (-0.09, -0.27, 8, -9))):
        d = rot(ax, 0, az) @ -Y
        b = W(x, -0.08, z)
        p.tube([b, b + d * 0.31], 0.0048, OAK, 4, tone=(1, 0.95, 0.85))
        fletch(p, b + d * 0.31, d, i, (0.5, 0.08, 0.07) if i % 2 else (0.92, 0.88, 0.8))
    p.col(c, (1.1, 0.24, 1.1))
    p.col((0, 0.06, 0.35), (1.0, 0.6, 0.7))


@prop
def banner_pole(p):
    """Maszt z chorągwią: kamienna stopa, okuty słup, poprzeczka na linach, dwustronna tkanina, złoty grot."""
    p.box((0, 0, 0.09), (0.30, 0.30, 0.18), STONE, ch=0.02)
    p.lathe([(0.13, 0.18), (0.135, 0.24), (0.08, 0.32)], STONE, segs=8)
    p.lathe([(0.052, 0.2), (0.050, 2.2), (0.044, 5.55)], OAK, segs=8)
    for z in (0.42, 1.3, 3.2, 5.42):
        p.lathe([(0.054, z - 0.035), (0.060, z - 0.028), (0.060, z + 0.028), (0.052, z + 0.035)], IRON, segs=8)
    p.lathe([(0.05, 5.52), (0.07, 5.56), (0.04, 5.60), (0.055, 5.65), (0.03, 5.70), (0.026, 5.73)], GOLD, segs=8)
    p.lathe([(0.02, 5.72), (0.058, 5.80), (0, 6.0)], GOLD, segs=6, squash=(1.0, 0.35))
    y = -0.085
    z0 = 5.28
    p.tube([V(-0.64, y, z0), V(0.64, y, z0)], 0.022, OAK, 7)
    for s in (-1, 1):
        p.lathe([(0.02, 0), (0.036, 0.015), (0.018, 0.03), (0.036, 0.05), (0, 0.075)], GOLD, (s * 0.625, y, z0), 7, frame(X * s))
        p.tube([V(s * 0.56, y, z0 + 0.02), V(0, -0.045, 5.50)], 0.008, LINEN, 4, tone=(0.6, 0.5, 0.33))
        p.tube([V(s * 0.585, y - 0.022, z0), V(s * 0.59, y - 0.03, z0 - 0.5)], 0.008, GOLD, 4)
        p.lathe([(0.028, -0.13), (0.014, -0.04), (0.024, -0.02), (0, 0)], GOLD, (s * 0.59, y - 0.03, z0 - 0.5), 6)
    p.box((0, -0.06, z0), (0.10, 0.07, 0.10), IRON, ch=0.010)
    r = [rnd.uniform(0, TAU) for _ in range(3)]

    def cloth(u, v):
        t = 1 - swallow(u, v)
        k = 0.010 + 0.036 * t
        return V((u - 0.5) * 1.09 * (1 - 0.02 * math.sin(t * 4 + r[0])), y - 0.012 - 0.02 * t + k * (math.sin(u * TAU * 1.6 + r[1] + t * 2.5) * 0.7 + 0.45 * math.sin(t * 6 + r[2] + u * 2)), z0 - 0.015 - t * 4.36)
    p.grid(cloth, 12, 20, BANNER, uvf=lambda u, v: (u, swallow(u, v)))
    for i in range(7):
        p.lathe([(0.028, -0.115), (0.014, -0.03), (0, 0.006)], GOLD, cloth(0.03 + 0.94 * i / 6, 0), 5)
    p.col((0, 0, 3.0), (0.16, 0.16, 6.0))
    p.col((0, 0, 0.16), (0.3, 0.3, 0.32))


@prop
def knight_statue(p):
    """Posąg rycerza na cokole: płaszcz, hełm z grzebieniem, obie dłonie na głowicy miecza opartego o cokół."""
    M, st = MARBLE, 0.86
    p.box((0, 0, 0.09), (1.1, 1.1, 0.18), M, ch=0.025, tone=0.8)
    p.box((0, 0, 0.24), (0.94, 0.94, 0.12), M, ch=0.03, tone=0.85)
    p.box((0, 0, 0.76), (0.78, 0.78, 0.94), M, ch=0.02, tone=0.85)
    p.box((0, -0.396, 0.76), (0.54, 0.016, 0.62), M, ch=0.006, tone=0.95)
    p.shield((0, -0.402, 0.77), 0.36, 0.43, bulge=0.022, rim=M, rimr=0.010, nu=4, nv=4, back=False, sides=3)
    p.box((0, 0, 1.275), (0.92, 0.92, 0.10), M, ch=0.03, tone=0.9)
    z = 1.325
    for s in (-1, 1):                                         # nogi i stopy
        q = V(s * 0.115, -0.03 + (0.03 if s > 0 else 0), z)
        p.lathe([(0.075, 0), (0.062, 0.10), (0.082, 0.32), (0.070, 0.45), (0.085, 0.50), (0.075, 0.55), (0.105, 0.86)], M, q, 6, tone=st)
        p.blob(q + V(s * 0.012, -0.075, 0.035), (0.125, 0.30, 0.10), M, 0.03, 1, rot(0, 0, s * 9), st, flat=0.10)
    n = 14                                                    # tors ze spódnicą kolczugi
    rows = [(0.225, 0.165, 0.62, 0.05), (0.205, 0.155, 0.78, 0.035), (0.165, 0.13, 0.98, 0), (0.205, 0.165, 1.18, 0), (0.215, 0.160, 1.32, 0), (0.155, 0.115, 1.43, 0), (0.075, 0.075, 1.48, 0)]
    v = []
    for rx, ry, zz, fold in rows:
        for i in range(n):
            a = i * TAU / n
            k = 1 + fold * (1 if i % 2 else -1)
            v.append(V(math.sin(a) * rx * k, -math.cos(a) * ry * k + 0.02 * (zz > 1.3), z + zz))
    p.add(v, [[k * n + i, k * n + (i + 1) % n, (k + 1) * n + (i + 1) % n, (k + 1) * n + i] for k in range(len(rows) - 1) for i in range(n)], M, None, Z, st)
    p.sweep([V(math.sin(a * TAU / 12) * 0.180, -math.cos(a * TAU / 12) * 0.145, z + 0.965) for a in range(12)], [(-0.022, -0.006), (0.022, -0.006), (0, 0.016)], M, side=Z, closed=True, tone=0.78)

    def cloak(u, t, off=0.0):                                 # płaszcz spływający po plecach
        a = math.radians(lerp(-118, 118, u))
        rx, ry = lerp(0.225, 0.33, t ** 0.8) - off, lerp(0.155, 0.26, t ** 0.9) - off
        w = 1 + 0.075 * math.sin(a * 7) * min(1, t * 1.6)
        return V(math.sin(a) * rx * w, math.cos(a) * ry * w + 0.03 + 0.05 * t, z + 1.41 - t * 1.36)
    p.grid(lambda u, v: cloak(1 - u, 1 - v), 12, 5, M, (0, 0, 0.5, 0.68), st * 0.94, world=True)
    p.grid(lambda u, v: cloak(u, 1 - v, 0.014), 12, 5, M, (0, 0, 0.5, 0.68), st * 0.6, world=True)
    p.tube([V(-0.18, -0.10, z + 1.39), V(0, -0.172, z + 1.32), V(0.18, -0.10, z + 1.39)], 0.012, M, 4, tone=st)
    for s in (-1, 1):                                         # ramiona zgięte do głowicy miecza
        sh = V(s * 0.225, 0.0, z + 1.34)
        el = V(s * 0.300, -0.105, z + 1.05)
        ha = V(s * 0.028, -0.30, z + 1.045 + 0.035 * (s > 0))
        A = rot(0, s * 26, 0)
        p.lathe([(0.098, -0.075), (0.104, -0.03), (0.085, 0.03), (0.045, 0.062), (0, 0.072)], M, sh, 7, A, st)
        p.stud(sh + A @ V(0, 0, 0.07), A @ Z, 0.018, M, 5, 0.8, st)
        p.lathe([(0.052, 0), (0.060, 0.12), (0.055, (sh - el).length)], M, el, 6, frame(sh - el), st)
        p.lathe([(0, -0.06), (0.05, -0.038), (0.062, 0), (0.05, 0.038), (0, 0.06)], M, el, 6, frame(sh - el), st)
        p.lathe([(0.046, 0), (0.058, 0.03), (0.050, 0.09), (0.054, (el - ha).length)], M, ha, 6, frame(el - ha), st)
        p.blob(ha + V(0, -0.006, -0.012), (0.105, 0.085, 0.075), M, 0.04, 1, rot(0, s * 20, s * 18), st)
        for i in range(3):
            p.tube([ha + V(s * 0.012, -0.045, 0.014 - i * 0.022), ha + V(-s * 0.030, -0.048, 0.010 - i * 0.022), ha + V(-s * 0.058, -0.022, 0.006 - i * 0.022)], 0.013, M, 4, tone=st * 0.95)
    sword(p, V(0, -0.30, z + 0.90), -Z, X, 0.89, M, 0.085, M, M, 0.92)
    c = V(0, -0.005, z + 1.62)                                # hełm z przyłbicą i grzebieniem
    R = rot(8, 0, 0)
    p.lathe([(0.085, -0.15), (0.078, -0.10), (0.103, -0.04), (0.118, 0.03), (0.110, 0.09), (0.078, 0.145), (0, 0.175)], M, c, 10, R, st, squash=(0.92, 1.1))
    row = [(-0.098, 0.0), (-0.105, -0.07), (0.0, -0.185), (0.105, -0.07), (0.098, 0.0)]
    vv = [c + R @ V(x * k, y * k, zz) for k, zz in ((0.78, -0.10), (1.03, 0.0), (1.0, 0.055)) for x, y in row]
    p.add(vv, [[k * 5 + i, k * 5 + i + 1, (k + 1) * 5 + i + 1, (k + 1) * 5 + i] for k in range(2) for i in range(4)], M, None, Z, st)
    p.add([vv[11], vv[12], vv[13], c + R @ V(0, -0.02, 0.075)], [[0, 1, 3], [1, 2, 3]], M, None, Z, st)
    for s in (-1, 1):                                         # szczelina wzroku
        a, b = vv[7].lerp(vv[7 + s], 0.12), vv[7].lerp(vv[7 + s], 0.92)
        o = R @ V(s * 0.003, -0.004, 0)
        q = [a + o + V(0, 0, 0.018), b + o + V(0, 0, 0.022), b + o + V(0, 0, 0.040), a + o + V(0, 0, 0.036)]
        p.add(q, [[0, 1, 2, 3]], M, centre=c, tone=0.05, vary=0)
        p.stud(c + R @ V(s * 0.108, 0.0, 0.04), X * s, 0.02, M, 5, 0.6, st)
    p.sweep([c + R @ V(0, math.sin(math.radians(a)) * 0.13, 0.035 + math.cos(math.radians(a)) * 0.145) for a in range(-65, 111, 35)], [(-0.007, -0.02), (0.007, -0.02), (0.007, 0.03), (-0.007, 0.03)], M, side=X, tone=st)
    p.lathe([(0.105, 0), (0.12, 0.018), (0.095, 0.05)], M, (0, 0.012, z + 1.445), 9, tone=st)
    p.col((0, 0, 0.66), (1.0, 1.0, 1.32))
    p.col((0, 0, 2.25), (0.66, 0.56, 1.86))


@prop
def stone_vase(p):
    """Kamienna waza na stopie, żłobkowana, z uchwytami i zeschłymi łodygami."""
    n = 14
    p.box((0, 0, 0.04), (0.40, 0.40, 0.08), MARBLE, ch=0.014)
    p.lathe([(0.17, 0.08), (0.18, 0.10), (0.10, 0.15), (0.075, 0.20), (0.10, 0.225), (0.10, 0.245)], MARBLE, segs=n)
    v, m = [], 28
    for k, (r, z) in enumerate([(0.09, 0.24), (0.21, 0.30), (0.275, 0.40), (0.285, 0.50), (0.25, 0.60)]):   # żłobkowany brzusiec
        for i in range(m):
            q = r * (0.94 if i % 2 == 0 and 0 < k < 4 else 1.0)
            v.append(V(math.cos(i * TAU / m) * q, math.sin(i * TAU / m) * q, z))
    p.add(v, [[k * m + i, k * m + (i + 1) % m, (k + 1) * m + (i + 1) % m, (k + 1) * m + i] for k in range(4) for i in range(m)], MARBLE, None, Z)
    p.lathe([(0.25, 0.60), (0.262, 0.615), (0.25, 0.63), (0.22, 0.655), (0.24, 0.72), (0.335, 0.775), (0.345, 0.80), (0.32, 0.805), (0.24, 0.77)], MARBLE, segs=n)
    p.disc((0, 0, 0.772), 0.25, CHAR, Z, n)
    for s in (-1, 1):
        q = [V(s * 0.24, 0, 0.665), V(s * 0.31, 0, 0.70), V(s * 0.345, 0, 0.65), V(s * 0.335, 0, 0.56), V(s * 0.275, 0, 0.50)]
        p.tube(q, [0.02, 0.022, 0.024, 0.022, 0.018], MARBLE, 6)
        p.stud((s * 0.285, 0, 0.485), X * s, 0.035, MARBLE, 7, 0.6)
    r = random.Random(2)
    for i in range(44):                                       # zeschłe łodygi
        a = i * 2.4
        q = 0.21 * math.sqrt((i + 0.5) / 44)
        b = V(math.cos(a) * q, math.sin(a) * q, 0.76)
        e = b + V(math.cos(a) * 0.12, math.sin(a) * 0.12, r.uniform(0.06, 0.137))
        s = (e - b).cross(Z).normalized() * 0.022
        p.add([b, b.lerp(e, 0.6) + s, e, b.lerp(e, 0.6) - s], [[0, 1, 2, 3]], LINEN, None, Z, (0.40, 0.42, 0.22) if i % 3 else (0.48, 0.38, 0.22))


@prop
def gargoyle(p):
    """Rzygacz: przyczajony skrzydlaty stwór z otwartą paszczą na wsporniku; początek = środek wspornika na ścianie."""
    M, t0 = MARBLE, 0.72
    p.box((0, -0.05, -0.10), (0.34, 0.10, 0.40), M, ch=0.016, tone=t0)
    p.prism([V(-0.12, -0.08, 0.06), V(-0.12, -0.58, 0.02), V(-0.12, -0.56, -0.05), V(-0.12, -0.30, -0.14), V(-0.12, -0.08, -0.28)], (0.24, 0, 0), M, 0.014, Y, t0)
    sp = [V(0, -0.10, 0.12), V(0, -0.24, 0.175), V(0, -0.42, 0.17), V(0, -0.58, 0.185), V(0, -0.72, 0.215), V(0, -0.84, 0.215), V(0, -0.94, 0.20)]
    p.tube(sp, [0.10, 0.125, 0.115, 0.12, 0.082, 0.070, 0.082], M, 9, tone=t0)
    for i in range(6):                                        # grzebień na grzbiecie
        q = sp[0].lerp(sp[5], (i + 0.6) / 6.4)
        k = (0.115, 0.125, 0.118, 0.118, 0.09, 0.075)[i]
        a = V(0, q.y, 0.015 + q.z + k * 0.86)
        p.add([a + V(-0.016, 0.03, -0.02), a + V(0.016, 0.03, -0.02), a + V(0, -0.045, -0.02), a + V(0, 0.03, 0.055)], [[0, 1, 3], [1, 2, 3], [2, 0, 3]], M, tone=t0, centre=a)
    h = V(0, -0.97, 0.225)                                    # głowa: czaszka, pysk górny i dolny, zęby, rogi, uszy
    p.blob(h, (0.20, 0.22, 0.18), M, 0.03, 1, None, t0)
    p.prism([h + V(-0.075, -0.04, 0.045), h + V(0.075, -0.04, 0.045), h + V(0.05, -0.20, 0.0), h + V(-0.05, -0.20, 0.0)], (0, 0.0, -0.045), M, 0.012, Y, t0)
    p.prism([h + V(-0.062, 0.0, -0.075), h + V(0.062, 0.0, -0.075), h + V(0.042, -0.165, -0.115), h + V(-0.042, -0.165, -0.115)], (0, 0.012, -0.034), M, 0.010, Y, t0)
    p.disc(h + V(0, -0.105, -0.052), 0.052, M, V(0, -1, -0.1), 8, 0.06)
    for s in (-1, 1):
        for k in range(3):
            q = h + V(s * (0.058 - k * 0.006), -0.10 - k * 0.042, -0.010 - k * 0.012)
            p.lathe([(0, -0.036 + k * 0.004), (0.0095, 0)], M, q, 4, None, 0.95)
        p.lathe([(0.009, 0), (0, 0.034)], M, h + V(s * 0.040, -0.145, -0.108), 4, None, 0.95)
        p.stud(h + V(s * 0.062, -0.085, 0.045), V(s * 0.75, -0.75, 0.2), 0.018, M, 6, 0.6, 0.10)
        p.tube([h + V(s * 0.028, -0.115, 0.062), h + V(s * 0.085, -0.075, 0.078)], [0.012, 0.014], M, 5, tone=t0)
        p.tube([h + V(s * 0.055, 0.02, 0.07), h + V(s * 0.085, 0.09, 0.135), h + V(s * 0.095, 0.17, 0.15), h + V(s * 0.085, 0.22, 0.12)], [0.026, 0.021, 0.013, 0.003], M, 6, tone=t0 * 1.1)
        ear = [h + V(s * 0.085, 0.0, 0.03), h + V(s * 0.085, 0.05, -0.015), h + V(s * 0.165, 0.075, 0.05), h + V(s * 0.10, 0.045, 0.045)]
        p.add(ear, [[0, 1, 2], [0, 2, 3], [1, 3, 2]], M, tone=t0, centre=h + V(s * 0.10, 0.03, 0.02))
        p.tube([V(s * 0.10, -0.56, 0.17), V(s * 0.165, -0.61, 0.09), V(s * 0.125, -0.60, 0.0)], [0.055, 0.042, 0.032], M, 7, tone=t0)   # przednia łapa
        for k in range(3):
            q = V(s * 0.125 + (k - 1) * 0.026, -0.61, 0.0)
            p.tube([q, q + V(0, -0.05, 0.0), q + V(0, -0.065, -0.045)], [0.017, 0.015, 0.003], M, 4, tone=t0)
        p.blob(V(s * 0.125, -0.24, 0.09), (0.13, 0.26, 0.21), M, 0.03, 1, rot(18, 0, 0), t0)              # udo i tylna łapa
        p.tube([V(s * 0.155, -0.30, 0.03), V(s * 0.155, -0.40, 0.0), V(s * 0.15, -0.46, -0.02)], [0.04, 0.03, 0.012], M, 5, tone=t0)
        b = V(s * 0.10, -0.40, 0.25)                          # złożone skrzydło: palce i błona
        tip = V(s * 0.235, -0.18, 0.44)
        fin = [V(s * 0.275, -0.04, 0.22), V(s * 0.24, -0.09, 0.06), V(s * 0.15, -0.13, 0.05)]
        p.tube([b, V(s * 0.19, -0.36, 0.38), tip, tip + V(s * 0.012, -0.03, 0.035)], [0.028, 0.022, 0.016, 0.003], M, 5, tone=t0)
        for e in fin:
            p.tube([tip, tip.lerp(e, 0.5) + V(s * 0.012, 0, 0), e], [0.013, 0.010, 0.003], M, 4, tone=t0)
        dn = V(0, -0.02, 0.045)
        g = [b, tip, fin[0], fin[0].lerp(fin[1], 0.5) + dn, fin[1], fin[1].lerp(fin[2], 0.5) + dn, fin[2]]
        f = [[1, 2, 3], [1, 3, 4], [1, 4, 5], [1, 5, 6], [0, 1, 6]]
        for o in (0.004, -0.004):
            p.add([q + V(s * o, 0, 0) for q in g], f, M, tone=t0 * 0.9, centre=V(s * (0.0 if o > 0 else 1.0), -0.2, 0.2))
    p.tube([V(0.06, -0.10, 0.05), V(0.17, -0.12, 0.0), V(0.20, -0.18, -0.10), V(0.15, -0.20, -0.17), V(0.10, -0.17, -0.14)], [0.035, 0.028, 0.02, 0.014, 0.006], M, 6, tone=t0)   # ogon


#@@DALEJ@@
def main():
    os.makedirs(OUT, exist_ok=True)
    missing = [n for n in SIZES if n not in PROPS]
    if missing:
        print("[castle] brak generatora:", missing)
    for name in ONLY or list(PROPS):
        rnd.seed(zlib.crc32(name.encode()))
        p = Part()
        PROPS[name](p)
        export(name, p)


main()
