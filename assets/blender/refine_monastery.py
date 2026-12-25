"""Dopieszczenie klasztoru-twierdzy Ala Sol (blokout użytkownika) + popiersie paladyna — do gry.

Wejście: KOPIA pliku .blend użytkownika (assets/models/structures/source/klasztor_ala_sol_source.blend).
Oryginał użytkownika nigdy nie jest dotykany. Geometria użytkownika (hala z nawą i apsydą, dach, ławy)
zostaje bez zmiany kształtu: dostaje materiały i kolizję. Wszystko inne jest MIERZONE promieniami
i obwiedniami (brzegi hali, wysokość murów, bramy w murach, profil dachu, wnętrza), więc skrypt
działa na nowszej kopii blenda bez zmian. Dochodzą: cokół, gzyms, przypory, lancetowe okna,
rozeta w szczytach, portal z wrotami i schodami, wieża dzwonna, krużganek z studnią, lukarny,
kalenica, żyrandole, świeczniki, chorągwie, pochodnie (LIGHT_*), przeszkody (PROP_*) i popiersie
Ala Solusa (generate_paladin_bust.py: osobny asset + ustawione przy wejściu).

Uruchomienie:
  nice -n 15 blender -b --factory-startup <kopia.blend> -P assets/blender/refine_monastery.py -- [out.glb] [preview_dir]
Domyślnie out = assets/models/structures/ala_sol_monastery.glb; popiersie ląduje obok jako paladin_bust.glb.
"""
import bpy, bmesh, math, os, sys, random
from mathutils import Vector, Matrix
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = argv[0] if len(argv) > 0 and argv[0] else os.path.join(ROOT, "assets/models/structures/ala_sol_monastery.glb")
PREVIEW = argv[1] if len(argv) > 1 else ""
BUST_OUT = os.path.join(os.path.dirname(OUT), "paladin_bust.glb")
rnd = random.Random(23122026)
# Skala budynku w planie (hala użytkownika 126 x 70 m ma się zmieścić w różowej strefie ~35 x 21 m mapy world.blend).
# Skalowana jest TYLKO geometria użytkownika (obrys, dach); ławy, siedziska (0,45 m), drzwi i popiersie zostają w skali człowieka.
# SXY = skala w planie (1.0 = pierwotny rozmiar), SZ = skala wysokości. Nadpisanie: zmienne środowiskowe MONASTERY_SXY / MONASTERY_SZ.
SXY = float(os.environ.get("MONASTERY_SXY", "1.0"))
SZ = float(os.environ.get("MONASTERY_SZ", "1.0"))
UP = Vector((0, 0, 1))


# Domyślnie w grze stoi mały, proporcjonalny kościół (build_monastery_small.py). Pełnowymiarowy model użytkownika
# budujemy tylko na życzenie: MONASTERY_FULL=1.
if os.environ.get("MONASTERY_FULL") != "1":
    import runpy
    runpy.run_path(os.path.join(HERE, "build_monastery_small.py"), run_name="__main__")
    sys.exit(0)


def log(*a):
    print("[monastery]", *a)


# --- materiały (nazwy = klucze trójplanarnych PBR świata) ----------------------------------------------
MAT_DEFS = {
    "castle_stone": ((0.50, 0.49, 0.47), 0.88, 0.0, None, False),
    "cobblestone": ((0.40, 0.38, 0.35), 0.92, 0.0, None, False),
    "plaster_stone": ((0.70, 0.66, 0.58), 0.9, 0.0, None, False),
    "mossy_stone": ((0.30, 0.37, 0.24), 0.95, 0.0, None, False),
    "dark_timber_beam": ((0.27, 0.20, 0.14), 0.85, 0.0, None, False),
    "hamlet_timber": ((0.42, 0.31, 0.20), 0.82, 0.0, None, False),
    "forged_iron": ((0.16, 0.16, 0.18), 0.5, 0.8, None, False),
    "roof_slate": ((0.22, 0.25, 0.30), 0.75, 0.0, None, False),
    "warm_window": ((0.58, 0.38, 0.16), 0.3, 0.0, (1.0, 0.68, 0.28), True),
    "slit_dark": ((0.015, 0.014, 0.013), 1.0, 0.0, None, False),
    "banner_cloth": ((0.42, 0.06, 0.06), 0.9, 0.0, None, True),
    "bronze": ((0.62, 0.42, 0.16), 0.42, 0.85, None, False),
}
_mats = {}


def get_mat(name):
    if name in _mats:
        return _mats[name]
    col, rough, metal, emit, double = MAT_DEFS[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes.get("Principled BSDF")
    b.inputs["Base Color"].default_value = (*col, 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    if emit:
        b.inputs["Emission Color"].default_value = (*emit, 1)
        b.inputs["Emission Strength"].default_value = 2.0
    m.use_backface_culling = not double
    m.diffuse_color = (*col, 1)
    _mats[name] = m
    return m


def box_uv(bm, scale=2.0):
    uv = bm.loops.layers.uv.verify()
    for f in bm.faces:
        n = f.normal
        ax = max(range(3), key=lambda i: abs(n[i]))
        for l in f.loops:
            p = l.vert.co
            if ax == 0:
                l[uv].uv = (p.y / scale, p.z / scale)
            elif ax == 1:
                l[uv].uv = (p.x / scale, p.z / scale)
            else:
                l[uv].uv = (p.x / scale, p.y / scale)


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

    def loft(self, rings, m, segs=14, cap=True):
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

    def finish(self, smooth=False, collection=None):
        if not self.bm.faces:
            return None
        if smooth:
            bmesh.ops.remove_doubles(self.bm, verts=self.bm.verts, dist=1e-5)
        self.bm.normal_update()
        bmesh.ops.triangulate(self.bm, faces=self.bm.faces, quad_method="BEAUTY", ngon_method="EAR_CLIP")
        self.bm.normal_update()
        if smooth:
            sharp = [e for e in self.bm.edges if len(e.link_faces) == 2 and e.calc_face_angle(0) > math.radians(38)]
            bmesh.ops.split_edges(self.bm, edges=sharp)
            for f in self.bm.faces:
                f.smooth = True
        box_uv(self.bm)
        me = bpy.data.meshes.new(self.name)
        self.bm.to_mesh(me)
        for m in self.mats:
            me.materials.append(get_mat(m))
        ob = bpy.data.objects.new(self.name, me)
        (collection or bpy.context.scene.collection).objects.link(ob)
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


# --- profile 2D ------------------------------------------------------------------------------------

def lancet_profile(w, zb, ztop, rr=1.3, k=7, uc=0.0):
    """Wielokąt (u,z) okna lancetowego: dół, pionowe ościeża, łuk ostry do apeksu ztop."""
    R = rr * w
    c = R - w / 2
    h = math.sqrt(R * R - c * c)
    zs = ztop - h
    a_apex = math.acos(-c / R)
    left = [(uc - w / 2, zb), (uc - w / 2, zs)]
    for i in range(1, k + 1):
        a = math.pi - (math.pi - a_apex) * i / k
        left.append((uc + c + R * math.cos(a), zs + R * math.sin(a)))
    right = [(uc - (p[0] - uc), p[1]) for p in left]
    pts = left + right[::-1][1:]
    return pts, zs


def offset_poly(pts, dist):
    """Przesunięcie otwartej łamanej (u,z) na zewnątrz (w lewo od kierunku biegu)."""
    out = []
    n = len(pts)
    for i in range(n):
        p = Vector(pts[i])
        a = Vector(pts[i - 1]) if i > 0 else None
        b = Vector(pts[i + 1]) if i < n - 1 else None
        nrm = []
        for q, r in ((a, p), (p, b)):
            if q is None or r is None:
                continue
            d = (r - q)
            if d.length < 1e-6:
                continue
            d.normalize()
            nrm.append(Vector((-d.y, d.x)))
        nv = sum(nrm, Vector((0, 0)))
        nv = nv.normalized() if nv.length > 1e-6 else Vector((-1, 0))
        k = max(0.55, min(nrm, key=lambda q: -q.dot(nv)).dot(nv)) if nrm else 1.0
        o = p + nv * (dist / k)
        out.append((o.x, o.y))
    return out


def circle_pts(uc, zc, r, n=16, a0=0.0):
    return [(uc + r * math.cos(a0 + 2 * math.pi * i / n), zc + r * math.sin(a0 + 2 * math.pi * i / n)) for i in range(n)]


# =================================================================================================
# 1. Geometria użytkownika: wczytanie w układzie świata, role (dach / hala / meble)
# =================================================================================================
dg = bpy.context.evaluated_depsgraph_get()
users = []
for o in sorted(bpy.data.objects, key=lambda o: o.name):
    if o.type != "MESH":
        continue
    bm = bmesh.new()
    bm.from_mesh(o.evaluated_get(dg).to_mesh())
    bm.transform(o.matrix_world)
    if o.matrix_world.determinant() < 0:
        bmesh.ops.reverse_faces(bm, faces=bm.faces)
    vs = [v.co for v in bm.verts]
    mn = Vector([min(p[i] for p in vs) for i in range(3)])
    mx = Vector([max(p[i] for p in vs) for i in range(3)])
    users.append(dict(name=o.name, bm=bm, mn=mn, mx=mx))
    log("user object", o.name, len(bm.faces), "faces", tuple(round(x, 2) for x in mn), tuple(round(x, 2) for x in mx))
if SXY != 1.0 or SZ != 1.0:
    # Skalowanie wnętrza hali z ZACHOWANIEM grubości murów i okapu dachu (przesunięcie zamiast skalowania poza wnętrzem),
    # a bramy (otwór w murze N) rozszerzone do 2,6 m, żeby dwuskrzydłowe wrota miały ludzką szerokość.
    _x0 = min(u["mn"].x for u in users)
    _x1 = max(u["mx"].x for u in users)
    _cx = (_x0 + _x1) / 2
    XIN, YIN = 61.14, 33.37          # wnętrze hali (połowy długości i szerokości) w pierwotnym modelu użytkownika
    GATE0, GATE1 = 36.91, 45.21   # otwór bramy w osi x względem środka hali (pomiar na pierwotnym modelu: x 17,45..25,75)
    GATE_W = 2.6
    KG = GATE_W / (GATE1 - GATE0)

    def _fx(x):
        c = x - _cx
        a_ = abs(c)
        sg = 1.0 if c >= 0 else -1.0
        if a_ >= XIN:
            return sg * (a_ - XIN * (1 - SXY))
        # wnętrze: odcinkowo liniowo; brama (po stronie x>0 w układzie wokół środka) ma własną skalę
        if sg > 0 and GATE0 <= a_:
            if a_ <= GATE1:
                return SXY * GATE0 + (a_ - GATE0) * KG
            return SXY * GATE0 + GATE_W + SXY * (a_ - GATE1)
        return sg * a_ * SXY

    def _fy(y):
        a_ = abs(y)
        sg = 1.0 if y >= 0 else -1.0
        return sg * (a_ * SXY if a_ < YIN else a_ - YIN * (1 - SXY))

    for u in users:
        for v in u["bm"].verts:
            v.co.x = _fx(v.co.x)
            v.co.y = _fy(v.co.y)
            v.co.z = v.co.z * SZ
        vs = [v.co for v in u["bm"].verts]
        u["mn"] = Vector([min(p[i] for p in vs) for i in range(3)])
        u["mx"] = Vector([max(p[i] for p in vs) for i in range(3)])
    log("skala budynku: plan x%.3f, wysokość x%.3f" % (SXY, SZ))
roof_u = max(users, key=lambda u: u["mn"].z)
rest = [u for u in users if u is not roof_u]
hall_u = max(rest, key=lambda u: (u["mx"].x - u["mn"].x) * (u["mx"].y - u["mn"].y))
furn_u = [u for u in rest if u is not hall_u]
log("roles: roof", roof_u["name"], "hall", hall_u["name"], "furniture", [u["name"] for u in furn_u])
for ob in list(bpy.context.scene.objects):
    bpy.data.objects.remove(ob, do_unlink=True)


def tri_bm(bm):
    b = bm.copy()
    bmesh.ops.triangulate(b, faces=b.faces, quad_method="BEAUTY", ngon_method="EAR_CLIP")
    return b


def bvh_of(bms):
    b = bmesh.new()
    for s in bms:
        me = bpy.data.meshes.new("tmp")
        s.to_mesh(me)
        b.from_mesh(me)
        bpy.data.meshes.remove(me)
    bmesh.ops.triangulate(b, faces=b.faces, quad_method="BEAUTY", ngon_method="EAR_CLIP")
    return BVHTree.FromBMesh(b)


def orient_closed(bm):
    """Zamknięta bryła użytkownika z odwróconymi normalnymi (ujemna objętość) -> normalne na zewnątrz."""
    if any(not e.is_manifold for e in bm.edges):
        return bm
    vol = sum(f.verts[0].co.dot(f.verts[i].co.cross(f.verts[i + 1].co)) for f in bm.faces for i in range(1, len(f.verts) - 1))
    if vol < 0:
        bm = bm.copy()
        bmesh.ops.reverse_faces(bm, faces=bm.faces)
        log("odwrócono normalne zamkniętej bryły (objętość %.0f)" % vol)
    return bm


roof_u["bm"] = orient_closed(roof_u["bm"])
for u_ in furn_u:
    u_["bm"] = orient_closed(u_["bm"])
HT = bvh_of([hall_u["bm"]])
RT = bvh_of([roof_u["bm"]])
FT = bvh_of([u["bm"] for u in furn_u]) if furn_u else None
# obrys murów: wierzchołki poniżej korony (szczyty/kalenica mogą wystawać poza płaszczyznę muru)
_low = [v.co for v in hall_u["bm"].verts if v.co.z < 8.0]
X0, X1 = min(p.x for p in _low), max(p.x for p in _low)
Y0, Y1 = min(p.y for p in _low), max(p.y for p in _low)
GROUND = 0.0
log("hall bounds x %.2f..%.2f y %.2f..%.2f z %.2f..%.2f" % (X0, X1, Y0, Y1, hall_u["mn"].z, hall_u["mx"].z))


def ray(tree, o, d, dist=300.0):
    h = tree.ray_cast(Vector(o), Vector(d).normalized(), dist)
    return h if h[0] is not None else None


def floor_z(x, y, z0=12.0):
    h = ray(HT, (x, y, z0), (0, 0, -1))
    return h[0].z if h else None


# wysokość koron murów bocznych (pomiar po obu stronach)
zw = [floor_z(x, Y1 - 0.8, 40) for x in (-10, 0, 10)] + [floor_z(x, Y0 + 0.8, 40) for x in (-10, 0, 10)]
Z_WALL = sorted(z for z in zw if z is not None)[len(zw) // 2]
# profil dachu: grzbiet (y o maks. z) w funkcji x
def roof_top(x, y):
    h = ray(RT, (x, y, 80), (0, 0, -1))
    return h


def ridge_at(x):
    best = None
    for k in range(-30, 31):
        y = k * 0.25
        h = roof_top(x, y)
        if h and (best is None or h[0].z > best[0].z):
            best = h
    return best[0] if best else None


RX0 = min(v.co.x for v in roof_u["bm"].verts)
RX1 = max(v.co.x for v in roof_u["bm"].verts)
log("wall top z %.2f, roof x %.2f..%.2f" % (Z_WALL, RX0, RX1))

SIDE_N = {"N": Vector((0, 1, 0)), "S": Vector((0, -1, 0)), "E": Vector((1, 0, 0)), "W": Vector((-1, 0, 0))}
PLANE = {"N": Y1, "S": Y0, "E": X1, "W": X0}


def outer_origin(side, a, z):
    """Punkt 30 m na zewnątrz od płaszczyzny obrysu hali; a = x (N/S) albo y (E/W)."""
    n = SIDE_N[side]
    base = Vector((a, PLANE[side], z)) if side in "NS" else Vector((PLANE[side], a, z))
    return base + n * 30.0


def surf(side, a, z):
    """Punkt i normalna zewnętrznej powierzchni hali; None, gdy zasłonięte dachem albo brak ściany."""
    n = SIDE_N[side]
    o = outer_origin(side, a, z)
    h = ray(HT, o, -n)
    if h is None:
        return None
    r = ray(RT, o, -n)
    if r is not None and r[3] < h[3] - 1e-3:
        return None
    if h[1].dot(n) < 0.5:
        return None
    return h[0], n


def wall_depth(side, a, z):
    """Głębokość trafienia licząc od płaszczyzny obrysu hali (0 = ściana licuje z obrysem)."""
    h = ray(HT, outer_origin(side, a, z), -SIDE_N[side])
    return None if h is None else h[3] - 30.0


def find_gaps(side):
    rng = (X0 + 1.0, X1 - 1.0) if side in "NS" else (Y0 + 1.0, Y1 - 1.0)
    runs, cur = [], []
    a = rng[0]
    while a <= rng[1]:
        d = wall_depth(side, a, 1.2)
        if d is None or d > 1.0:
            cur.append(a)
        elif cur:
            runs.append((cur[0], cur[-1]))
            cur = []
        a += 0.1
    if cur:
        runs.append((cur[0], cur[-1]))
    return [(r0 - 0.05, r1 + 0.05) for r0, r1 in runs if 2.0 < (r1 - r0) < 16.0]


GAPS = {s: find_gaps(s) for s in "NSEW"}
log("gaps", GAPS)
# =================================================================================================
# 2. Geometria użytkownika → obiekty (materiały, kolizja)
# =================================================================================================


def user_object(name, src, kind):
    b = src["bm"].copy()
    bmesh.ops.triangulate(b, faces=b.faces, quad_method="BEAUTY", ngon_method="EAR_CLIP")
    b.normal_update()
    for f in b.faces:
        c = f.calc_center_median()
        if kind == "hall":
            f.material_index = 1 if (f.normal.z > 0.7 and c.z < 6.0) else 0
        else:
            f.material_index = 0
    if kind == "furn":
        sharp = [e for e in b.edges if len(e.link_faces) == 2 and e.calc_face_angle(0) > math.radians(35)]
        bmesh.ops.split_edges(b, edges=sharp)
        for f in b.faces:
            f.smooth = True
    box_uv(b, 2.5)
    me = bpy.data.meshes.new(name)
    b.to_mesh(me)
    mats = {"hall": ["castle_stone", "cobblestone"], "roof": ["roof_slate"], "furn": ["hamlet_timber"]}[kind]
    for m in mats:
        me.materials.append(get_mat(m))
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


user_object("Hall-col", hall_u, "hall")
user_object("Roof", roof_u, "roof")
# Ławy użytkownika (olbrzymie, 4,5 m wysokości) NIE trafiają do eksportu: zastępują je ławy w skali człowieka
# (sekcja 11). Plik .blend (i jego kopia) zostaje bez zmian.
log("pominięto w eksporcie (zastąpione ławami w skali człowieka):", [u["name"] for u in furn_u])

# =================================================================================================
# 3. Popiersie paladyna (osobny asset i ustawione w klasztorze)
# =================================================================================================


sys.path.insert(0, HERE)
import generate_paladin_bust  # noqa: E402

# samodzielny asset (ten sam kod co w małym klasztorze), potem scena wraca do stanu bez popiersia
_before = set(bpy.data.objects)
generate_paladin_bust.export_standalone(BUST_OUT)
for o in set(bpy.data.objects) - _before:
    bpy.data.objects.remove(o, do_unlink=True)


def place_bust(pos, yaw):
    made = generate_paladin_bust.build()
    for o in made:
        o.location = pos
        o.rotation_euler = (0, 0, yaw)
    return made

# =================================================================================================
# 4. Układ: przęsła, przypory, pomiar bram
# =================================================================================================
BAY_TARGET = 8.6 if SXY >= 0.99 else 3.4
SPAN = (X1 - X0) / max(1, round((X1 - X0) / BAY_TARGET))
NBAY = round((X1 - X0) / SPAN)
BUTT_X = [X0 + k * SPAN for k in range(NBAY + 1)]
BAY_X = [X0 + (k + 0.5) * SPAN for k in range(NBAY)]
log("span %.2f bays %d" % (SPAN, NBAY))
GATE_SIDE = next((s for s in "NSEW" if GAPS[s] and s in "NS"), None)
if GATE_SIDE is None:
    raise SystemExit("brak bramy w długim murze: niewspierane")
G0, G1 = GAPS[GATE_SIDE][0]
GXC = (G0 + G1) / 2
GW = G1 - G0
CLOISTER_SIDE = "S" if GATE_SIDE == "N" else "N"
log("gate side", GATE_SIDE, "x %.2f..%.2f" % (G0, G1))


def in_gate(x, margin):
    return G0 - margin < x < G1 + margin


def side_fr(side, a, z=0.0):
    h = surf(side, a, 8.0)
    if h is None:
        return None
    return Fr((h[0].x, h[0].y, z), h[1])


# wieża: róg przy bramie, po stronie dalszej od bramy
TW_HS = 4.0 if SXY >= 0.99 else 3.0
TOWER_EAST = not (X1 - BAY_TARGET < G1 + 1.0)
TCX = (X1 - TW_HS + 0.15) if TOWER_EAST else (X0 + TW_HS - 0.15)
nGS = SIDE_N[GATE_SIDE]
TCY = PLANE[GATE_SIDE] + nGS.y * (TW_HS - 0.4)


def in_tower(x, margin=0.0):
    return abs(x - TCX) < TW_HS + margin


# =================================================================================================
# 5. Masonry (kolizja): cokół, gzyms, przypory
# =================================================================================================
mas = Builder("Masonry-col")
fen = Builder("Fenestration")


def run_segments(a_lo, a_hi, cut):
    """Odcinki [a_lo,a_hi] bez przedziałów z listy cut."""
    segs = [(a_lo, a_hi)]
    for c0, c1 in sorted(cut):
        nxt = []
        for s0, s1 in segs:
            if c1 <= s0 or c0 >= s1:
                nxt.append((s0, s1))
                continue
            if c0 > s0:
                nxt.append((s0, c0))
            if c1 < s1:
                nxt.append((c1, s1))
        segs = nxt
    return [s for s in segs if s[1] - s[0] > 0.3]


ZB = GROUND - 1.0
for side in "NSEW":
    n = SIDE_N[side]
    lo, hi = (X0, X1) if side in "NS" else (Y0, Y1)
    cuts = [(g0 - 0.2, g1 + 0.2) for g0, g1 in GAPS[side]]
    if side == GATE_SIDE:
        cuts.append((TCX - TW_HS - 0.3, TCX + TW_HS + 0.3))
    for a0, a1 in run_segments(lo, hi, cuts):
        mid = (a0 + a1) / 2
        fr = side_fr(side, mid)
        if fr is None:
            continue
        # u rośnie w kierunku t: policz zakres u dla [a0,a1]
        pa = Vector((a0, PLANE[side], 0)) if side in "NS" else Vector((PLANE[side], a0, 0))
        pb = Vector((a1, PLANE[side], 0)) if side in "NS" else Vector((PLANE[side], a1, 0))
        u0, u1 = sorted((fr.u_of(pa), fr.u_of(pb)))
        # cokół (mchem porośnięty, ze skosem)
        mas.profile(fr, [(-0.1, ZB), (0.32, ZB), (0.32, GROUND + 0.75), (-0.1, GROUND + 1.0)], u0, u1, "mossy_stone")
        # gzyms koronujący (kroksztyny)
        mas.profile(fr, [(-0.1, Z_WALL - 1.3), (0.35, Z_WALL - 1.3), (0.65, Z_WALL - 0.8), (0.65, Z_WALL), (-0.1, Z_WALL)], u0, u1, "castle_stone")
        # pas pośredni
        zc = Z_WALL * 0.46
        mas.profile(fr, [(-0.1, zc), (0.22, zc), (0.22, zc + 0.16), (-0.1, zc + 0.28)], u0, u1, "castle_stone")


def buttress(fr, u):
    zt3 = Z_WALL - 1.3
    tiers = [(1.9, 1.75, 6.6), (1.5, 1.25, 11.0), (1.1, 0.8, zt3)]
    zprev = GROUND - 0.8
    for i, (w, pj, zt) in enumerate(tiers):
        fr.box(mas, u, (zprev + zt) / 2, (pj - 0.1) / 2, (w, pj + 0.1, zt - zprev), "castle_stone")
        if i < 2:
            mas.profile(fr, [(-0.1, zt), (pj + 0.04, zt), (pj + 0.04, zt + 0.04), (-0.1, zt + 0.7)], u - w / 2 - 0.04, u + w / 2 + 0.04, "castle_stone")
        zprev = zt
    # kamienny czop zwieńczający z łupkową czapką
    fr.box(mas, u, zt3 + 0.3, 0.45, (1.0, 0.9, 0.6), "castle_stone")


nbut = 0
for side in ("N", "S"):
    for x in BUTT_X:
        if in_gate(x, 1.3) and side == GATE_SIDE:
            continue
        if side == GATE_SIDE and in_tower(x, 0.9):
            continue
        fr = side_fr(side, x)
        if fr is None:
            continue
        buttress(fr, 0.0)
        nbut += 1
# przypory narożne po bokach szczytów (po jednej na narożnik, ukośnie)
for sx, sy in ((1, 1), (1, -1), (-1, 1), (-1, -1)):
    cx, cy = (X1 if sx > 0 else X0), (Y1 if sy > 0 else Y0)
    if sy > 0 and GATE_SIDE == "N" and sx == (1 if TOWER_EAST else -1):
        continue
    if sy < 0 and GATE_SIDE == "S" and sx == (1 if TOWER_EAST else -1):
        continue
    d = Vector((sx, sy, 0)).normalized()
    rot = Matrix.Rotation(math.atan2(d.y, d.x), 3, "Z")
    mas.box((cx + sx * 0.55, cy + sy * 0.55, (GROUND - 0.8 + Z_WALL - 1.0) / 2), (1.5, 1.7, Z_WALL - 1.0 - GROUND + 0.8), "castle_stone", rot)
log("buttresses", nbut)

# =================================================================================================
# 6. Okna lancetowe, rozety (nie kolizyjne)
# =================================================================================================


def lancet(fr, uc, zb, w, ztop, dep=0.22, glass="warm_window", bars=True):
    fp, _ = lancet_profile(w + 0.55, zb - 0.22, ztop + 0.28, uc=uc)
    fen.prism(fr, fp, -0.1, dep, "castle_stone")
    gp, zs = lancet_profile(w, zb, ztop, uc=uc)
    fen.flat([fr.W(u, z, dep + 0.025) for u, z in gp[::-1]], glass)
    if glass == "warm_window":
        fen.flat([fr.W(u, z, dep + 0.025) for u, z in gp], glass)
    if bars:
        zm = zb + (ztop - zb) * 0.42
        fr.box(fen, uc, zm, dep + 0.05, (w + 0.05, 0.05, 0.06), "forged_iron")
        fr.box(fen, uc, (zb + zs) / 2, dep + 0.05, (0.05, 0.05, zs - zb), "forged_iron")
    fr.box(fen, uc, zb - 0.32, dep / 2 + 0.1, (w + 0.9, dep + 0.45, 0.2), "castle_stone")


WIN_ZB, WIN_ZT, WIN_W = 7.0 * SZ, Z_WALL - 2.4, 1.7
nwin = 0
for side in ("N", "S"):
    for x in BAY_X:
        if side == GATE_SIDE and (in_gate(x, SPAN * 0.5 - 0.5) or in_tower(x, SPAN * 0.5 - 0.5)):
            continue
        fr = side_fr(side, x)
        if fr is None:
            continue
        for k in (-1, 1):
            lancet(fr, k * 1.3, WIN_ZB, WIN_W, WIN_ZT)
            nwin += 1
        # niska strzelnica pod oknami (tylko po stronie bez krużganka)
        if side != CLOISTER_SIDE:
            for k in (-1, 1):
                gp, _ = lancet_profile(0.34, 2.6, 5.0, uc=k * 1.3)
                fen.prism(fr, gp, -0.1, 0.1, "slit_dark")
                nwin += 1
log("windows", nwin)


def rose(fr, uc, zc, r, dep=0.28):
    n = 20
    ro = [(uc + (r + 0.55) * math.cos(2 * math.pi * i / n), zc + (r + 0.55) * math.sin(2 * math.pi * i / n)) for i in range(n)]
    ri = circle_pts(uc, zc, r, n)
    fen.begin()
    fv_o = [fr.W(u, z, dep) for u, z in ro]
    fv_i = [fr.W(u, z, dep) for u, z in ri]
    bv_o = [fr.W(u, z, -0.1) for u, z in ro]
    bv_i = [fr.W(u, z, -0.1) for u, z in ri]
    for i in range(n):
        j = (i + 1) % n
        fen.face([fv_o[i], fv_o[j], fv_i[j], fv_i[i]], "castle_stone")
        fen.face([bv_i[i], bv_i[j], bv_o[j], bv_o[i]], "castle_stone")
        fen.face([bv_o[i], bv_o[j], fv_o[j], fv_o[i]], "castle_stone")
        fen.face([fv_i[i], fv_i[j], bv_i[j], bv_i[i]], "castle_stone")
    fen.end()
    fen.flat([fr.W(u, z, dep - 0.04) for u, z in ri], "warm_window")
    for i in range(8):
        a = 2 * math.pi * i / 8 + math.pi / 8
        fen.beam(fr.W(uc, zc, dep + 0.03), fr.W(uc + r * math.cos(a), zc + r * math.sin(a), dep + 0.03), 0.09, 0.09, "castle_stone")
    fr.box(fen, uc, zc, dep + 0.05, (0.5, 0.2, 0.5), "bronze")


for side in ("E", "W"):
    g = ray(HT, Vector((PLANE[side] + SIDE_N[side].x * 30, 0, 60)), (0, 0, -1)) if False else None
    top = ray(HT, Vector((PLANE[side] - SIDE_N[side].x * 0.4, 0, 60)), (0, 0, -1))
    zg = top[0].z if top else Z_WALL + 10
    zc = Z_WALL + (zg - Z_WALL) * 0.42
    s = surf(side, 0.0, zc)
    if s is None:
        continue
    fr = Fr(s[0], s[1])
    rose(fr, 0.0, zc, min(3.3, (zg - Z_WALL) * 0.28))
    for k in (-1, 1):
        for off in (7.0, 12.0):
            s2 = surf(side, k * off, WIN_ZB)
            if s2 is None:
                continue
            lancet(Fr(s2[0], s2[1]), 0.0, WIN_ZB, WIN_W, WIN_ZT)

# =================================================================================================
# 7. Portal z wrotami i schodami
# =================================================================================================
por = Builder("Portal-col")
doors = Builder("GateDoors-col")
steps = Builder("Steps")
ramps = Builder("StepRamps-colonly")
props = Builder("Props")

gfr = Fr((GXC if GATE_SIDE in "NS" else PLANE[GATE_SIDE], PLANE[GATE_SIDE], 0) if GATE_SIDE in "NS" else (PLANE[GATE_SIDE], GXC, 0), SIDE_N[GATE_SIDE])


def gate_top(a):
    for k in range(0, 400):
        z = 1.2 + k * 0.05
        d = wall_depth(GATE_SIDE, a, z)
        if d is not None and d <= 1.0:
            return z
    return 14.0


def a_to_world(a, z=0.0):
    return Vector((a, PLANE[GATE_SIDE], z)) if GATE_SIDE in "NS" else Vector((PLANE[GATE_SIDE], a, z))


nrm = SIDE_N[GATE_SIDE]
u_a = gfr.u_of(a_to_world(G0))
u_b = gfr.u_of(a_to_world(G1))
UL, UR = min(u_a, u_b), max(u_a, u_b)
# profil łuku: próbkowanie górnej krawędzi otworu
samples = 13
a_of_u = lambda u: (a_to_world(G0) + gfr.t * (u - u_a)).x if GATE_SIDE in "NS" else (a_to_world(G0) + gfr.t * (u - u_a)).y
prof = [(UL, GROUND - 0.4)]
for i in range(samples + 1):
    u = UL + 0.08 + (UR - UL - 0.16) * i / samples
    prof.append((u, gate_top(a_of_u(u))))
prof.append((UR, GROUND - 0.4))
prof[1] = (UL, prof[1][1])
prof[-2] = (UR, prof[-2][1])
Z_SPRING = min(p[1] for p in prof[1:-1])
Z_APEX = max(p[1] for p in prof[1:-1])
# próg (sill) i podłoga wnętrza, grubość muru
Z_SILL = ray(HT, a_to_world(GXC, 10.0) - nrm * 0.8, (0, 0, -1))[0].z
hin = ray(HT, a_to_world(G0 - 0.5, 1.2) - nrm * 6.0, nrm)
Y_IN_D = (6.0 - hin[3]) if hin else 1.76   # odległość ściany wewnętrznej od zewnętrznej (w głąb: ujemnie)
THICK = 6.0 - hin[3] if hin else 1.76
THICK = abs(hin[0].dot(nrm) - PLANE[GATE_SIDE] * 1.0) if hin else 1.76
FLOOR_IN = floor_z(*(a_to_world(GXC, 0)).xy, 12.0) if False else (ray(HT, a_to_world(GXC, 12.0) - nrm * 6.0, (0, 0, -1)) or (Vector((0, 0, GROUND)),))[0].z
log("profile", [(round(a,2),round(b,2)) for a,b in prof])
log("portal: u %.2f..%.2f spring %.2f apex %.2f sill %.2f floor_in %.2f thick %.2f" % (UL, UR, Z_SPRING, Z_APEX, Z_SILL, FLOOR_IN, THICK))

# obramienie: trzy schodkowe pierścienie
offs = [0.0, 0.5, 1.0, 1.6]
deps = [0.16, 0.30, 0.46]
mats = ["castle_stone", "plaster_stone", "castle_stone"]
for k in range(3):
    outer = offset_poly(prof, offs[k + 1])
    inner = offset_poly(prof, offs[k])
    por.ring_strip(gfr, outer, inner, -0.12, deps[k], mats[k])
# klucz łuku: brązowe słońce nad zwornikiem
fr_key = gfr
zk = Z_APEX + offs[3] * 0.5 + 0.35
por.prism(gfr, circle_pts((UL + UR) / 2, zk + 0.25, 0.55, 16), 0.0, deps[2] + 0.06, "bronze")
# ościeżnice - cokoły kolumienek przy portalu
for u, sgn in ((UL - offs[3] - 0.45, -1), (UR + offs[3] + 0.45, 1)):
    gfr.box(por, u, (GROUND - 0.6 + Z_SPRING) / 2, 0.38, (0.55, 0.95, Z_SPRING - GROUND + 0.6), "castle_stone")
    gfr.box(por, u, Z_SPRING + 0.2, 0.38, (0.72, 1.1, 0.4), "castle_stone")
    por.frustum(gfr.W(u, Z_SPRING + 0.4, 0.38), 0.34, 0.0, 0.9, 6, "roof_slate", phase=0.0)

# wrota: dwa skrzydła otwarte do wnętrza, przy ościeżach
fin = Fr(gfr.W(0, 0, -THICK), nrm)  # płaszczyzna ściany wewnętrznej
Lw = (UR - UL) / 2 - 0.25
Hd = Z_SPRING - Z_SILL - 0.2
for u in (UL + 0.28, UR - 0.28):
    fin.box(doors, u, Z_SILL + Hd / 2 + 0.02, -Lw / 2, (0.26, Lw, Hd), "hamlet_timber")
    for zz in (0.18, 0.5, 0.82):
        for sx in (-1, 1):
            fin.box(doors, u + sx * 0.15, Z_SILL + Hd * zz, -Lw / 2, (0.05, Lw - 0.15, 0.3), "forged_iron")
    for zz in (0.12, 0.5, 0.88):
        fin.box(doors, u, Z_SILL + Hd * zz, 0.05, (0.34, 0.4, 0.2), "forged_iron")  # zawiasy
    for i in range(1, 6):
        for sx in (-1, 1):
            fin.box(doors, u + sx * 0.14, Z_SILL + Hd * 0.5, -Lw * i / 6, (0.04, 0.12, 0.12), "forged_iron")

# schody na zewnątrz i wewnątrz (wizualnie stopnie, kolizja = rampa <= 35 st.)
NST = 3
rise = (Z_SILL - GROUND) / NST
SW = (UR - UL) + 2 * offs[3] + 0.9
UC = (UL + UR) / 2
if rise > 1e-3:
    for i in range(NST):
        zt = Z_SILL - i * rise
        d0 = -0.1 if i == 0 else 0.9 + (i - 1) * 0.75
        d1 = 0.9 + i * 0.75
        steps.box(gfr.W(UC, (zt + GROUND - 0.3) / 2, (d0 + d1) / 2), (SW, d1 - d0, zt - GROUND + 0.3), "castle_stone", gfr.rot())
    D_END = 0.9 + (NST - 1) * 0.75
    ramps.profile(gfr, [(0.0, Z_SILL), (D_END, GROUND), (D_END, GROUND - 0.3), (0.0, GROUND - 0.3)], UC - SW / 2, UC + SW / 2, "castle_stone")
    # wewnątrz: schodki w dół do posadzki
    for i in range(NST):
        zt = Z_SILL - (i + 1) * rise if i < NST - 1 else FLOOR_IN
        steps.box(fin.W(UC, (Z_SILL - i * rise + GROUND - 0.3) / 2, -(0.5 + i * 0.75)), (UR - UL - 0.2, 0.75, Z_SILL - i * rise - GROUND + 0.3), "castle_stone", fin.rot())
    ramps.profile(fin, [(0.0, Z_SILL), (-(0.5 + NST * 0.75), GROUND), (-(0.5 + NST * 0.75), GROUND - 0.3), (0.0, GROUND - 0.3)], UC - (UR - UL) / 2, UC + (UR - UL) / 2, "castle_stone")
# policzki schodów
for sgn in (-1, 1):
    u = UC + sgn * (SW / 2 + 0.3)
    gfr.box(por, u, (GROUND - 0.3 + Z_SILL + 0.6) / 2, 1.25, (0.6, 2.9, Z_SILL + 0.9 - GROUND), "castle_stone")
# płyta przed bramą (bruk)
APRON_D = 11.0 if SXY >= 0.99 else 6.0
gfr.box(por, UC, GROUND - 0.2, APRON_D / 2, (SW + 7.0, APRON_D, 0.4), "cobblestone")


def brazier(b, p, flame=True):
    p = Vector(p)
    for i in range(3):
        a = 2 * math.pi * i / 3
        b.beam(p + Vector((0.34 * math.cos(a), 0.34 * math.sin(a), 0.0)), p + Vector((0.12 * math.cos(a), 0.12 * math.sin(a), 1.0)), 0.07, 0.07, "forged_iron")
    b.frustum(p + Vector((0, 0, 0.95)), 0.2, 0.42, 0.34, 12, "forged_iron")
    if flame:
        b.frustum(p + Vector((0, 0, 1.25)), 0.3, 0.0, 0.55, 8, "warm_window", bottom=False)


for i, sgn in enumerate((-1, 1)):
    pw = gfr.W(UC + sgn * (SW / 2 + 2.6), GROUND, 3.2)
    brazier(props, pw)
    empty("LIGHT_torch_gate_%s" % ("l" if sgn < 0 else "r"), (pw.x, pw.y, GROUND))
    steps.frustum(pw - Vector((0, 0, 0.18)), 0.55, 0.45, 0.2, 8, "castle_stone")
empty("MARK_entrance", tuple(gfr.W(UC, GROUND, 8.0)))

# chorągwie wiszące po bokach portalu
bnr = Builder("Banners")


def banner(b, fr, u, ztop, w, h, d=0.35, sun=True):
    fr.box(b, u, ztop + 0.06, d * 0.6, (w + 0.5, 0.07, 0.07), "forged_iron")
    for s in (-1, 1):
        fr.box(b, u + s * (w / 2 + 0.2), ztop + 0.06, d * 0.3, (0.06, d * 0.6 + 0.1, 0.06), "forged_iron")
    rows = 9
    for k in range(rows):
        z0, z1 = ztop - h * k / rows, ztop - h * (k + 1) / rows
        w0 = w * (1.0 if k < rows - 2 else 1.0 - 0.45 * (k - rows + 2))
        w1 = w * (1.0 if k + 1 < rows - 2 else 1.0 - 0.45 * (k + 1 - rows + 2))
        d0, d1 = d + math.sin(k * 0.9) * 0.04, d + math.sin((k + 1) * 0.9) * 0.04
        b.flat([fr.W(u - w0 / 2, z0, d0), fr.W(u + w0 / 2, z0, d0), fr.W(u + w1 / 2, z1, d1), fr.W(u - w1 / 2, z1, d1)], "banner_cloth")
    if sun:
        zc = ztop - h * 0.4
        b.prism(fr, circle_pts(u, zc, w * 0.2, 12), d + 0.02, d + 0.05, "bronze") if False else None
        ring = [fr.W(u + w * 0.2 * math.cos(2 * math.pi * i / 12), zc + w * 0.2 * math.sin(2 * math.pi * i / 12), d + 0.05) for i in range(12)]
        b.flat(ring, "bronze")
        for i in range(8):
            a = 2 * math.pi * i / 8
            b.flat([fr.W(u + w * 0.2 * math.cos(a - 0.2), zc + w * 0.2 * math.sin(a - 0.2), d + 0.05),
                    fr.W(u + w * 0.34 * math.cos(a), zc + w * 0.34 * math.sin(a), d + 0.05),
                    fr.W(u + w * 0.2 * math.cos(a + 0.2), zc + w * 0.2 * math.sin(a + 0.2), d + 0.05)], "bronze")


for sgn in (-1, 1):
    banner(bnr, gfr, UC + sgn * (SW / 2 + 1.0 + 0.9), Z_APEX - 0.4, 1.5, 6.5, d=0.55)

# =================================================================================================
# 8. Wieża dzwonna (kolizja)
# =================================================================================================
tow = Builder("BellTower-col")
RIDGE_MAX = max((ridge_at(x).z for x in (X0 + 5, 0, X1 - 5) if ridge_at(x)), default=30.0)
TZ0 = GROUND - 1.4
Z_SHAFT = math.ceil(RIDGE_MAX + 3.0)
BH = 7.4
H2 = TW_HS
# trzon
tow.box((TCX, TCY, (TZ0 + Z_SHAFT) / 2), (2 * H2, 2 * H2, Z_SHAFT - TZ0), "plaster_stone")
# cokół z mchem i pasy
tow.box((TCX, TCY, TZ0 + 1.5), (2 * H2 + 0.6, 2 * H2 + 0.6, 3.0), "mossy_stone")
for zc in (12.0 * SZ, 22.0 * SZ, Z_SHAFT - 1.0):
    tow.box((TCX, TCY, zc), (2 * H2 + 0.7, 2 * H2 + 0.7, 0.5), "castle_stone")
# narożne ciosy
for sx in (-1, 1):
    for sy in (-1, 1):
        tow.box((TCX + sx * (H2 - 0.5), TCY + sy * (H2 - 0.5), (TZ0 + Z_SHAFT) / 2), (1.3, 1.3, Z_SHAFT - TZ0), "castle_stone")
# okna trzonu
TFACES = {"N": (Vector((TCX, TCY + H2, 0)), Vector((0, 1, 0))), "S": (Vector((TCX, TCY - H2, 0)), Vector((0, -1, 0))),
          "E": (Vector((TCX + H2, TCY, 0)), Vector((1, 0, 0))), "W": (Vector((TCX - H2, TCY, 0)), Vector((-1, 0, 0)))}
for fk, (p0, n) in TFACES.items():
    fr = Fr(p0, n)
    if (n.y * nGS.y > 0.5 and False):
        pass
    for zb in (4.0, 14.0):
        if fk == ("S" if GATE_SIDE == "N" else "N") and False:
            continue
        if n.dot(-nGS) > 0.5 and zb < Z_WALL + 1.0:
            continue       # ściana przy hali
        lancet(fr, 0.0, zb, 0.55, zb + 4.5, glass="slit_dark", bars=False)
    if n.dot(-nGS) < 0.5:
        lancet(fr, 0.0, Z_SHAFT - 11.0, 1.1, Z_SHAFT - 5.5)
# belkowanie dzwonnicy
zb0 = Z_SHAFT + 0.25
tow.box((TCX, TCY, Z_SHAFT + 0.15), (2 * H2 + 0.5, 2 * H2 + 0.5, 0.5), "castle_stone")
PIER = 1.7
for sx in (-1, 1):
    for sy in (-1, 1):
        tow.box((TCX + sx * (H2 - PIER / 2), TCY + sy * (H2 - PIER / 2), Z_SHAFT + BH / 2 + 0.2), (PIER, PIER, BH), "plaster_stone")
span = 2 * (H2 - PIER)
for fk, (p0, n) in TFACES.items():
    fr = Fr(p0, n)
    ap, _ = lancet_profile(span, zb0 + 0.2, zb0 + BH * 0.72, rr=1.1)
    tow.prism(fr, ap + [(span / 2, zb0 + BH), (-span / 2, zb0 + BH)], -1.1, -0.1, "castle_stone")
    fr.box(tow, 0.0, zb0 + 0.55, -0.6, (span, 1.2, 0.55), "castle_stone")
# dzwon i jarzmo
tow.beam((TCX - H2 + PIER, TCY, zb0 + BH * 0.8), (TCX + H2 - PIER, TCY, zb0 + BH * 0.8), 0.28, 0.28, "dark_timber_beam")
tow.frustum((TCX, TCY, zb0 + BH * 0.8 - 2.35), 1.15, 0.5, 2.1, 14, "bronze")
tow.frustum((TCX, TCY, zb0 + BH * 0.8 - 0.25), 0.5, 0.35, 0.25, 10, "bronze")
tow.frustum((TCX, TCY, zb0 + BH * 0.8 - 2.9), 0.1, 0.0, 0.6, 6, "forged_iron")
# okap i iglica
tow.box((TCX, TCY, zb0 + BH + 0.3), (2 * H2 + 1.2, 2 * H2 + 1.2, 0.6), "castle_stone")
tow.frustum((TCX, TCY, zb0 + BH + 0.6), (H2 + 0.9) * math.sqrt(2), 0.0, 13.5, 4, "roof_slate", phase=math.pi / 4)
for sx in (-1, 1):
    for sy in (-1, 1):
        px, py = TCX + sx * (H2 + 0.25), TCY + sy * (H2 + 0.25)
        tow.box((px, py, zb0 + BH + 1.4), (0.8, 0.8, 1.6), "castle_stone")
        tow.frustum((px, py, zb0 + BH + 2.2), 0.7, 0.0, 1.1, 4, "roof_slate", phase=math.pi / 4)
zt_sp = zb0 + BH + 0.6 + 13.5
tow.frustum((TCX, TCY, zt_sp - 0.4), 0.16, 0.0, 1.7, 6, "forged_iron")
tow.frustum((TCX, TCY, zt_sp + 1.3), 0.0, 0.0, 0.0, 4, "bronze") if False else None
tow.box((TCX, TCY, zt_sp + 0.9), (0.9, 0.1, 0.12), "bronze")
tow.box((TCX, TCY, zt_sp + 0.9), (0.1, 0.9, 0.12), "bronze")
fen.flat([(TCX, TCY, zt_sp + 0.4), (TCX, TCY, zt_sp - 0.5), (TCX + 1.8, TCY + 0.2, zt_sp - 0.05)], "banner_cloth")
# drzwiczki wieży u podstawy (strona dziedzińca / od bramy)
log("tower z0 %.1f shaft %.1f spire %.1f" % (TZ0, Z_SHAFT, zt_sp))

# =================================================================================================
# 9. Krużganek i studnia (kolizja) po przeciwnej stronie niż brama
# =================================================================================================
clo = Builder("Cloister-col")
cfr0 = side_fr(CLOISTER_SIDE, (X0 + X1) / 2)
CL0, CL1 = X0 + SPAN * 0.75, X1 - SPAN * 0.75
ua = cfr0.u_of(Vector((CL0, PLANE[CLOISTER_SIDE], 0)))
ub = cfr0.u_of(Vector((CL1, PLANE[CLOISTER_SIDE], 0)))
CU0, CU1 = min(ua, ub), max(ua, ub)
CD = 4.7                      # oś rzędu kolumn
cfr0_u = lambda x: cfr0.u_of(Vector((x, PLANE[CLOISTER_SIDE], 0)))
cols_u = sorted({cfr0_u(X0 + k * SPAN / 2) for k in range(1, 2 * NBAY) if CL0 - 0.01 <= X0 + k * SPAN / 2 <= CL1 + 0.01})
# posadzka i dach pulpitowy
clo.box(cfr0.W((CU0 + CU1) / 2, 0, 2.8), (CU1 - CU0 + 1.0, 5.6, 0.4), "cobblestone") if False else None
clo.profile(cfr0, [(-0.1, GROUND - 0.4), (5.6, GROUND - 0.4), (5.6, GROUND), (-0.1, GROUND)], CU0 - 0.5, CU1 + 0.5, "cobblestone")
clo.profile(cfr0, [(-0.1, 6.0), (5.5, 4.62), (5.5, 4.9), (-0.1, 6.3)], CU0 - 0.5, CU1 + 0.5, "roof_slate")
clo.profile(cfr0, [(CD - 0.35, 3.55), (CD + 0.35, 3.55), (CD + 0.35, 4.0), (CD - 0.35, 4.0)], CU0, CU1, "castle_stone")
for i, u in enumerate(cols_u):
    p = cfr0.W(u, GROUND, CD)
    clo.box((p.x, p.y, 0.15), (0.85, 0.85, 0.3), "castle_stone")
    clo.frustum((p.x, p.y, 0.3), 0.30, 0.26, 3.0, 8, "castle_stone", phase=math.pi / 8)
    clo.box((p.x, p.y, 3.4), (0.8, 0.8, 0.3), "castle_stone")
    if i < len(cols_u) - 1:
        s = cols_u[i + 1] - u
        ap, _ = lancet_profile(s - 0.9, 3.55, 4.45, rr=1.2, uc=(u + cols_u[i + 1]) / 2)
        clo.prism(cfr0, ap + [((u + cols_u[i + 1]) / 2 + (s - 0.9) / 2, 4.62), ((u + cols_u[i + 1]) / 2 - (s - 0.9) / 2, 4.62)], CD - 0.2, CD + 0.2, "plaster_stone")
# lampy zwisające
ncl = 0
for i in range(1, len(cols_u) - 1, 3):
    u = (cols_u[i] + cols_u[i + 1]) / 2
    p = cfr0.W(u, 3.2, CD - 0.1)
    props.box(p, (0.28, 0.28, 0.4), "forged_iron")
    props.box(p, (0.2, 0.2, 0.3), "warm_window")
    props.beam(p + Vector((0, 0, 0.2)), p + Vector((0, 0, 0.9)), 0.03, 0.03, "forged_iron")
    g = cfr0.W(u, GROUND, CD - 0.1)
    empty("LIGHT_lantern_cloister_%d" % ncl, (g.x, g.y, GROUND))
    ncl += 1
# dziedziniec z studnią
WELL = cfr0.W((CU0 + CU1) / 2, GROUND, CD + 7.5)
clo.frustum((WELL.x, WELL.y, GROUND - 0.4), 5.6, 5.6, 0.4, 24, "cobblestone")
clo.frustum((WELL.x, WELL.y, GROUND - 0.2), 1.35, 1.25, 1.2, 14, "castle_stone")
clo.frustum((WELL.x, WELL.y, GROUND + 1.0), 1.5, 1.5, 0.2, 14, "castle_stone")
for sx in (-1, 1):
    clo.box((WELL.x + sx * 1.15, WELL.y, GROUND + 2.0), (0.16, 0.16, 2.2), "dark_timber_beam")
clo.box((WELL.x, WELL.y, GROUND + 3.0), (2.7, 0.2, 0.2), "dark_timber_beam")
clo.profile(Fr(WELL, (0, 1, 0)), [(-1.0, GROUND + 3.0), (1.0, GROUND + 3.0), (0.0, GROUND + 3.9)], -1.9, 1.9, "roof_slate") if False else None
for sy_ in (-1, 1):
    clo.beam((WELL.x - 1.5, WELL.y, GROUND + 3.0), (WELL.x, WELL.y + sy_ * 0.9, GROUND + 3.8), 0.1, 0.1, "dark_timber_beam") if False else None
clo.box((WELL.x, WELL.y, GROUND + 3.2), (3.0, 1.6, 0.14), "roof_slate", Matrix.Rotation(0.0, 3, "Z"))
props.frustum((WELL.x, WELL.y - 0.2, GROUND + 1.9), 0.17, 0.2, 0.28, 8, "dark_timber_beam")
props.beam((WELL.x, WELL.y - 0.2, GROUND + 2.2), (WELL.x, WELL.y - 0.2, GROUND + 2.95), 0.02, 0.02, "forged_iron")
empty("PROP_CYL_well", (WELL.x, WELL.y, GROUND + 2.0), (1.6, 1.6, 2.0), 0, "SPHERE")
yawc = math.atan2(SIDE_N[CLOISTER_SIDE].y, SIDE_N[CLOISTER_SIDE].x)
cc = cfr0.W((CU0 + CU1) / 2, 3.0, 2.9)
empty("PROP_OBB_cloister", (cc.x, cc.y, 3.0), ((CU1 - CU0) / 2 + 0.5, 2.9, 3.0), 0, "CUBE")
log("cloister columns", len(cols_u))

# =================================================================================================
# 10. Dach: kalenica, lukarny
# =================================================================================================
rd = Builder("RoofDetails")
rp = []
x = RX0 + 1.0
while x < RX1 - 0.9:
    r = ridge_at(x)
    if r is not None:
        rp.append(r.copy())
    x += 3.6
log("ridge pts", [(round(q.x, 1), round(q.y, 2), round(q.z, 2)) for q in rp])
for a, b in zip(rp, rp[1:]):
    rd.beam(a + Vector((0, 0, 0.02)), b + Vector((0, 0, 0.02)), 0.9, 0.55, "castle_stone")
for p in (rp[0], rp[-1]):
    rd.frustum(p + Vector((0, 0, 0.2)), 0.2, 0.0, 1.6, 6, "forged_iron")
    rd.box(p + Vector((0, 0, 1.0)), (0.55, 0.08, 0.1), "bronze")
    rd.box(p + Vector((0, 0, 1.0)), (0.08, 0.55, 0.1), "bronze")
ndorm = 0
for sgn in (-1, 1):
    for x in BAY_X:
        if abs(x - X0) < 6 or abs(x - X1) < 6:
            continue
        if sgn == nGS.y and (in_gate(x, 3.0) or in_tower(x, 3.0)):
            continue
        yd = sgn * Y1 * 0.56
        h = roof_top(x, yd)
        if h is None:
            continue
        p = h[0]
        out = Vector((0, sgn, 0))
        fr = Fr(Vector((x, p.y, p.z)), out)
        base = p.z - 0.4
        # korpus, daszek dwuspadowy, okienko lancetowe
        fr.box(rd, 0.0, base + 1.5, -1.7, (2.0, 3.6, 3.0), "castle_stone")
        rd.profile(fr, [(0.45, base + 3.0), (-3.4, base + 3.0), (-3.4, base + 3.9), (0.45, base + 3.0)], -1.2, 1.2, "roof_slate") if False else None
        rd.profile(Fr(Vector((x, p.y, p.z)), Vector((1, 0, 0))), [(-0.0, 0.0), (0.0, 0.0), (0.0, 0.0)], 0, 0, "roof_slate") if False else None
        # daszek: pryzmat trójkątny wzdłuż osi głębokości (profile w (u,z), wyciągnięcie po d)
        rd.prism(fr, [(-1.3, base + 3.0), (1.3, base + 3.0), (0.0, base + 4.1)], -3.4, 0.5, "roof_slate")
        gp, _ = lancet_profile(0.8, base + 0.5, base + 2.7, uc=0.0)
        rd.flat([fr.W(u, z, 0.02) for u, z in gp], "warm_window")
        fp, _ = lancet_profile(1.1, base + 0.35, base + 2.9, uc=0.0)
        rd.prism(fr, fp, -0.05, 0.1, "castle_stone")
        ndorm += 1
log("dormers", ndorm)

# =================================================================================================
# 11. Wnętrze: żyrandole, świeczniki, chorągwie, popiersie
# =================================================================================================
inn = Builder("Interior")
nave_center_y = (Y0 + Y1) / 2
for i, x in enumerate([X0 + SPAN * k for k in (3.0, 5.0, 8.0, 10.0, 12.0)]):
    if floor_z(x, 0.0) is None:
        continue
    up = ray(RT, Vector((x, 0, 12.0)), (0, 0, 1))
    zc = 11.0
    zr = up[0].z if up else zc + 4.0
    R_ = 2.0
    for k in range(12):
        a0, a1 = 2 * math.pi * k / 12, 2 * math.pi * (k + 1) / 12
        inn.beam(Vector((x + R_ * math.cos(a0), R_ * math.sin(a0), zc)), Vector((x + R_ * math.cos(a1), R_ * math.sin(a1), zc)), 0.14, 0.14, "forged_iron")
        inn.box((x + R_ * math.cos(a0), R_ * math.sin(a0), zc + 0.28), (0.12, 0.12, 0.45), "plaster_stone")
        inn.box((x + R_ * math.cos(a0), R_ * math.sin(a0), zc + 0.62), (0.08, 0.08, 0.2), "warm_window")
    for k in range(4):
        a = math.pi / 2 * k
        inn.beam(Vector((x + R_ * math.cos(a), R_ * math.sin(a), zc)), Vector((x, 0, zr - 0.3)), 0.05, 0.05, "forged_iron")
    inn.box((x, 0, zr - 0.15), (0.4, 0.4, 0.3), "forged_iron")


def candelabrum(b, p, h=2.1):
    p = Vector(p)
    b.frustum(p, 0.3, 0.14, 0.3, 8, "forged_iron")
    b.frustum(p + Vector((0, 0, 0.3)), 0.06, 0.05, h - 0.5, 6, "forged_iron")
    b.frustum(p + Vector((0, 0, h - 0.25)), 0.1, 0.3, 0.22, 10, "forged_iron")
    b.frustum(p + Vector((0, 0, h - 0.03)), 0.2, 0.0, 0.5, 8, "warm_window", bottom=False)


ncand = 0
for x in [X0 + SPAN * k for k in (1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0)]:
    z = floor_z(x, 0.0)
    if z is None or abs(z - GROUND) > 0.05 or ncand >= 8:
        continue
    if ncand % 2 == 0 or True:
        candelabrum(inn, (x, 0.0, z))
        empty("LIGHT_lantern_nave_%d" % ncand, (x, 0.0, z))
        ncand += 1
# chorągwie na ścianach wewnętrznych nawy
nbi = 0
for sgn in (-1, 1):
    side = "N" if sgn > 0 else "S"
    for k in range(1, NBAY):
        x = BUTT_X[k]
        if k % 2 == 0:
            continue
        if side == GATE_SIDE and in_gate(x, 3.2):
            continue
        o = Vector((x, sgn * (Y1 - 8.0 * SXY), 9.0 * SZ))
        h = ray(HT, o, (0, sgn, 0))
        if h is None or h[1].dot(Vector((0, -sgn, 0))) < 0.5:
            continue
        fr = Fr(h[0], Vector((0, -sgn, 0)))
        banner(inn, fr, 0.0, 12.8 * SZ, 1.5, 6.2 * SZ, d=0.1)
        nbi += 1
log("interior banners", nbi)

# --- ławy w skali człowieka: siedzisko 0,45 m, głębokość 0,42 m, oparcie 0,95 m, skok rzędów 1,05 m ----------
PEW_L, PEW_SEAT_H, PEW_PITCH, PEW_GAP = 4.4, 0.45, 1.05, 1.1
SEATS_PER_PEW = 3
_he = ray(HT, Vector((0, 0, 2.0)), (1, 0, 0))
NAVE_E = _he[0].x if _he else X1 - 2.2            # wewnętrzna ściana wschodnia nawy
_hn = ray(HT, Vector((0, 0, 2.0)), (0, nrm.y, 0))
NAVE_SIDE = abs(_hn[0].y) if _hn else Y1 - 1.8     # wewnętrzna ściana boczna
AISLE_HALF = 2.2 if SXY >= 0.99 else 1.0           # nawa środkowa 4,4 m (w pomniejszonym budynku 2,0 m), wzdłuż osi hali
CROSS_HALF = 2.2 if SXY >= 0.99 else 1.2                                   # przejście od bramy do nawy środkowej (oś bramy)
PEW_Y0 = AISLE_HALF
PEW_Y1 = NAVE_SIDE - Lw - 0.5                      # za końcem otwartego skrzydła wrót
PEW_X_E = NAVE_E - (4.5 if SXY >= 0.99 else 2.2)
PEW_X_W = -22.0 if SXY >= 0.99 else X0 + 0.30 * (X1 - X0)
pews = Builder("Pews-col")
pew_prof = [(-0.21, 0.40), (0.26, 0.40), (0.30, 0.95), (0.25, 0.95), (0.21, PEW_SEAT_H), (-0.21, PEW_SEAT_H)]
npews = nrows = nseats = 0
n_per_side = max(1, int((PEW_Y1 - PEW_Y0 + PEW_GAP) // (PEW_L + PEW_GAP)))
span_y = n_per_side * PEW_L + (n_per_side - 1) * PEW_GAP
y_start = PEW_Y0 + (PEW_Y1 - PEW_Y0 - span_y) / 2
xrow = PEW_X_E
while xrow >= PEW_X_W:
    xr = xrow
    xrow -= PEW_PITCH
    if abs(xr - GXC) < CROSS_HALF + 0.35:
        continue
    nrows += 1
    fr = Fr((xr, 0, 0), (1, 0, 0))
    for sgn in (-1, 1):
        for j in range(n_per_side):
            ya = sgn * (y_start + j * (PEW_L + PEW_GAP))
            yb = sgn * (y_start + j * (PEW_L + PEW_GAP) + PEW_L)
            u0, u1 = sorted((ya, yb))
            pews.profile(fr, pew_prof, u0, u1, "hamlet_timber")
            for u in (u0 + 0.03, u1 - 0.03):
                fr.box(pews, u, 0.2, 0.05, (0.06, 0.5, 0.4), "dark_timber_beam")
            npews += 1
            for k in range(SEATS_PER_PEW):
                uu = u0 + PEW_L * (k + 0.5) / SEATS_PER_PEW
                empty("SEAT_r%02d_%s%d_%d" % (nrows, "n" if sgn > 0 else "s", j, k), (xr, uu, PEW_SEAT_H), yaw=math.pi / 2)
                nseats += 1
log("pews", npews, "rows", nrows, "per side", n_per_side, "seats", nseats, "nave east %.2f side %.2f" % (NAVE_E, NAVE_SIDE))
pews.finish()

# popiersie paladyna przy wejściu (wewnątrz, po stronie dalszej od ościeża), twarzą do osi bramy
bfr = Fr(gfr.W(0, 0, -THICK), nrm)
bx_u = UR + 2.5 if abs(UR) > abs(UL) else UL - 2.5
bx_u = UL - 2.6
bp = bfr.W(bx_u, FLOOR_IN, -1.6)
look = bfr.W(UC, FLOOR_IN, -6.0) - bp
yaw_b = math.atan2(-look.x, look.y)
place_bust(Vector((bp.x, bp.y, FLOOR_IN)), yaw_b)
empty("PROP_CYL_paladin_bust", (bp.x, bp.y, FLOOR_IN + 0.75), (0.6, 0.6, 0.75), 0, "SPHERE")
empty("MARK_paladin_bust", (bp.x, bp.y, FLOOR_IN))
log("bust at", tuple(round(v, 2) for v in bp), "yaw %.0f" % math.degrees(yaw_b))

# =================================================================================================
# 12. Przeszkody dla rekwizytów, wykończenie siatek, eksport
# =================================================================================================
empty("PROP_OBB_hall", ((X0 + X1) / 2, (Y0 + Y1) / 2, 15.0), ((X1 - X0) / 2 + 2.0, (Y1 - Y0) / 2 + 2.0, 15.0), 0, "CUBE")
empty("PROP_OBB_tower", (TCX, TCY, 20.0), (TW_HS + 0.8, TW_HS + 0.8, 20.0), 0, "CUBE")
ap = gfr.W(UC, 0.0, APRON_D / 2)
empty("PROP_OBB_apron", (ap.x, ap.y, 1.0), ((SW + 7.0) / 2 if GATE_SIDE in "NS" else APRON_D / 2, (APRON_D / 2 if GATE_SIDE in "NS" else (SW + 7.0) / 2), 1.0), 0, "CUBE")

for b_, col in ((mas, True), (por, True), (doors, True), (tow, True), (clo, True), (steps, False), (ramps, True), (fen, False),
                (props, False), (bnr, False), (rd, False), (inn, False)):
    ob = b_.finish()
    if ob is not None:
        log("part", ob.name, len(ob.data.polygons), "tris")

os.makedirs(os.path.dirname(OUT), exist_ok=True)
for o in bpy.context.scene.objects:
    o.select_set(False)
bpy.ops.export_scene.gltf(filepath=OUT, export_format="GLB", export_apply=True, export_yup=True,
                          export_lights=False, export_cameras=False)
tris = sum(len(o.data.polygons) for o in bpy.context.scene.objects if o.type == "MESH")
tris_vis = sum(len(o.data.polygons) for o in bpy.context.scene.objects if o.type == "MESH" and "colonly" not in o.name)
log("exported", OUT, "triangles total", tris, "visible", tris_vis)

# =================================================================================================
# 13. Podglądy (Workbench, kolory materiałów)
# =================================================================================================
if PREVIEW:
    os.makedirs(PREVIEW, exist_ok=True)
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_WORKBENCH"
    sc.display.shading.light = "STUDIO"
    sc.display.shading.color_type = "MATERIAL"
    sc.display.shading.show_cavity = True
    sc.display.shading.show_shadows = True
    sc.display.shading.show_backface_culling = True
    sc.render.resolution_x, sc.render.resolution_y = 1200, 800
    for o in sc.objects:
        if "colonly" in o.name:
            o.hide_render = True
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
    sc.collection.objects.link(cam)
    sc.camera = cam
    cam.data.clip_end = 600
    gp_ = gfr.W(UC, GROUND, 0)
    gt = lambda u, z, d: tuple(gfr.W(u, z, d))
    shots = {
        "iso": ((95, -110, 62), (-18, 8, 10), 28),
        "gate_front": (gt(UC, 7.0, 40), gt(UC, 7.0, 0), 40),
        "iso2": ((-110, 100, 55), (-10, -5, 8), 28),
        "entrance": (gt(UC + 6, 4.5, 22), gt(UC, 6.0, 0), 32),
        "entrance_close": (gt(UC + 3, 2.2, 8), gt(UC, 4.5, 0), 34),
        "interior": ((38.0, 0.0, 1.7), (-10.0, 0.0, 2.0), 30),
        "pews_gate": (tuple(bfr.W(UC, 1.7, -2.0)), (GXC, 8.0, 0.8), 30),
        "pews_top": ((8.0, 6.0, 12.0), (8.0, 14.0, 0.5), 38),
        "interior_gate": ((X0 + SPAN * 7, 2.0, 2.4), tuple(gfr.W(UC, 6, -1.0)), 26),
        "tower": ((TCX + 30, TCY + 22, 14), (TCX, TCY, 26), 30),
        "cloister": (tuple(cfr0.W(cfr0_u(X0 + SPAN * 8) + 10, 2.2, 14)), tuple(cfr0.W(cfr0_u(X0 + SPAN * 8), 3.0, 2.0)), 28),
        "well": (tuple(cfr0.W((CU0 + CU1) / 2 + 9, 3.5, CD + 15)), tuple(WELL + Vector((0, 0, 1.5))), 30),
        "bust": ((bp.x - 2.2 * math.sin(yaw_b + 0.0) * -1, bp.y + 2.2, FLOOR_IN + 1.6), (bp.x, bp.y, FLOOR_IN + 1.45), 40),
        "roof": ((X0 + 20, 40, 45), (X0 + 20, 0, 24), 32),
    }
    # kamera popiersia: przed twarzą
    fwd = Vector((-math.sin(yaw_b), math.cos(yaw_b), 0))
    shots["bust"] = (tuple(Vector((bp.x, bp.y, FLOOR_IN + 1.7)) + fwd * 2.0), (bp.x, bp.y, FLOOR_IN + 1.5), 38)
    shots["bust_wide"] = ((bp.x + 1.5, bp.y - 7.0, FLOOR_IN + 2.0), (bp.x - 1.0, bp.y, FLOOR_IN + 2.5), 30)
    for name, (loc, tgt, lens) in shots.items():
        cam.location = loc
        cam.data.lens = lens
        cam.rotation_euler = (Vector(tgt) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        sc.render.filepath = os.path.join(PREVIEW, name + ".png")
        bpy.ops.render.render(write_still=True)
    # samodzielne popiersie: załaduj do sceny osobno
    for o in list(sc.objects):
        o.hide_render = True
    place_bust(Vector((200, 200, 0)), 0.0)
    for name, loc, tgt, lens in (("bust_front", (200, 196.8, 1.9), (200, 200, 1.3), 40), ("bust_3q", (203.2, 197.6, 2.4), (200, 200, 1.2), 40), ("bust_back", (198, 203.8, 2.2), (200, 200, 1.3), 40)):
        cam.location = loc
        cam.data.lens = lens
        cam.rotation_euler = (Vector(tgt) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        sc.render.filepath = os.path.join(PREVIEW, name + ".png")
        bpy.ops.render.render(write_still=True)
