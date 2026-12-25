"""Dopracowanie zamku użytkownika (Untitled.glb, 22.12) do gry — lokacja Z-01.

Geometria użytkownika (mury z dziedzińcem, donżon) zostaje bez zmian kształtu: dostaje materiały,
wygładzone cieniowanie i kolizję. Schody z pomostem (postrzępione, bez prześwitu) i słupy są
odbudowane po tym samym torze wokół donżonu. Dochodzą: blanki, brama z łukiem, broną i wrotami,
korona donżonu z wieżyczką, okna, strzelnice, drzwi, chorągwie, fundament, znaczniki świateł
(LIGHT_*) i przeszkód dla rekwizytów (PROP_*).

Uruchomienie:
  blender -b --factory-startup -P assets/blender/refine_user_castle.py -- [src.glb] [out.glb] [preview_dir]
"""
import bpy, bmesh, math, os, sys, random
from mathutils import Vector, Matrix
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
SRC = argv[0] if len(argv) > 0 and argv[0] else os.path.join(ROOT, "assets/models/structures/source/castle_user_source.glb")
OUT = argv[1] if len(argv) > 1 and argv[1] else os.path.join(ROOT, "assets/models/structures/castle_user.glb")
PREVIEW = argv[2] if len(argv) > 2 else ""
rnd = random.Random(22122026)
UP = Vector((0, 0, 1))


def log(*a):
    print("[castle]", *a)


MAT_DEFS = {
    "castle_stone": ((0.50, 0.49, 0.47), 0.88, 0.0, None, False),
    "cobblestone": ((0.40, 0.38, 0.35), 0.92, 0.0, None, False),
    "dark_timber_beam": ((0.27, 0.20, 0.14), 0.85, 0.0, None, False),
    "hamlet_timber": ((0.42, 0.31, 0.20), 0.82, 0.0, None, False),
    "forged_iron": ((0.16, 0.16, 0.18), 0.5, 0.8, None, False),
    "roof_slate": ((0.22, 0.25, 0.30), 0.75, 0.0, None, False),
    "warm_window": ((0.58, 0.38, 0.16), 0.3, 0.0, (1.0, 0.68, 0.28), False),
    "slit_dark": ((0.015, 0.014, 0.013), 1.0, 0.0, None, False),
    "banner_cloth": ((0.42, 0.06, 0.06), 0.9, 0.0, None, True),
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
    def __init__(self, name):
        self.name = name
        self.bm = bmesh.new()
        self.mats = []

    def slot(self, m):
        if m not in self.mats:
            self.mats.append(m)
        return self.mats.index(m)

    def face(self, pts, m):
        vs = [self.bm.verts.new(Vector(p)) for p in pts]
        try:
            f = self.bm.faces.new(vs)
        except ValueError:
            return None
        f.material_index = self.slot(m)
        return f

    def box(self, c, size, m, rot=None):
        hx, hy, hz = size[0] / 2, size[1] / 2, size[2] / 2
        R = rot if rot is not None else Matrix.Identity(3)
        c = Vector(c)
        k = [c + R @ Vector((sx * hx, sy * hy, sz * hz)) for sz in (-1, 1) for sy in (-1, 1) for sx in (-1, 1)]
        for q in [(0, 2, 3, 1), (4, 5, 7, 6), (0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5)]:
            self.face([k[i] for i in q], m)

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

    def frustum(self, base, r0, r1, h, segs, m, top=True, phase=0.0):
        base = Vector(base)
        ring0 = [base + Vector((r0 * math.cos(phase + 2 * math.pi * i / segs), r0 * math.sin(phase + 2 * math.pi * i / segs), 0)) for i in range(segs)]
        if r1 <= 1e-4:
            apex = base + Vector((0, 0, h))
            for i in range(segs):
                self.face([ring0[i], ring0[(i + 1) % segs], apex], m)
            return
        ring1 = [base + Vector((r1 * math.cos(phase + 2 * math.pi * i / segs), r1 * math.sin(phase + 2 * math.pi * i / segs), h)) for i in range(segs)]
        for i in range(segs):
            j = (i + 1) % segs
            self.face([ring0[i], ring0[j], ring1[j], ring1[i]], m)
        if top:
            self.face(ring1, m)

    def finish(self, recalc=True, collection=None):
        if not self.bm.faces:
            return None
        bmesh.ops.remove_doubles(self.bm, verts=self.bm.verts, dist=1e-5)
        bmesh.ops.recalc_face_normals(self.bm, faces=self.bm.faces)
        orient_outward(self.bm)
        bmesh.ops.triangulate(self.bm, faces=self.bm.faces, quad_method="BEAUTY", ngon_method="EAR_CLIP")
        box_uv(self.bm)
        me = bpy.data.meshes.new(self.name)
        self.bm.to_mesh(me)
        # gładkie cieniowanie; ostre zostają tylko narożniki murów i stopni (>= 50°)
        me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
        me.set_sharp_from_angle(angle=math.radians(50))
        for m in self.mats:
            me.materials.append(get_mat(m))
        ob = bpy.data.objects.new(self.name, me)
        bpy.context.scene.collection.objects.link(ob)
        return ob


def orient_outward(bm):
    """Każda spójna bryła z ujemną objętością ze znakiem (normalne do środka) zostaje odwrócona.
    Kolizja siatkowa w Godot działa tylko od strony normalnych."""
    bm.faces.ensure_lookup_table()
    seen = set()
    for f in bm.faces:
        if f.index in seen:
            continue
        comp, stack = [], [f]
        while stack:
            x = stack.pop()
            if x.index in seen:
                continue
            seen.add(x.index)
            comp.append(x)
            for e in x.edges:
                for g in e.link_faces:
                    if g.index not in seen:
                        stack.append(g)
        vol = sum(g.calc_center_median().dot(g.normal) * g.calc_area() for g in comp)
        if vol < 0:
            for g in comp:
                g.normal_flip()
    bm.normal_update()


def empty(name, loc, scale=(1, 1, 1), yaw=0.0, kind="PLAIN_AXES"):
    e = bpy.data.objects.new(name, None)
    e.empty_display_type = kind
    e.location = loc
    e.scale = scale
    e.rotation_euler = (0, 0, yaw)
    bpy.context.scene.collection.objects.link(e)
    return e


# --- 1. Wczytanie i podział siatki użytkownika ------------------------------------------------

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=SRC)
cube = bpy.data.objects["Cube"]
src = bmesh.new()
src.from_mesh(cube.data)
src.transform(cube.matrix_world)
bmesh.ops.remove_doubles(src, verts=src.verts, dist=0.0005)
src.faces.ensure_lookup_table()
seen, parts = set(), []
for f in src.faces:
    if f.index in seen:
        continue
    comp, stack = [], [f]
    while stack:
        x = stack.pop()
        if x.index in seen:
            continue
        seen.add(x.index)
        comp.append(x)
        for e in x.edges:
            for g in e.link_faces:
                if g.index not in seen:
                    stack.append(g)
    parts.append(comp)


def bbox(faces):
    vs = [v.co for f in faces for v in f.verts]
    return Vector([min(p[i] for p in vs) for i in range(3)]), Vector([max(p[i] for p in vs) for i in range(3)])


keep_faces = max(parts, key=lambda c: bbox(c)[1].z)
walls_faces = max([p for p in parts if p is not keep_faces], key=lambda c: (bbox(c)[1] - bbox(c)[0]).xy.length)
old_gallery = [p for p in parts if p is not keep_faces and p is not walls_faces]
old_g = [f for p in old_gallery for f in p]


def sub_bm(faces):
    b = bmesh.new()
    vm = {}
    for f in faces:
        vs = []
        for v in f.verts:
            if v.index not in vm:
                vm[v.index] = b.verts.new(v.co)
            vs.append(vm[v.index])
        try:
            b.faces.new(vs)
        except ValueError:
            pass
    b.normal_update()
    return b


walls_bm = sub_bm(walls_faces)
keep_bm = sub_bm(keep_faces)
T_WALL = BVHTree.FromBMesh(walls_bm)
T_KEEP = BVHTree.FromBMesh(keep_bm)
kmn, kmx = bbox(keep_faces)
C = Vector(((kmn.x + kmx.x) / 2, (kmn.y + kmx.y) / 2, 0))
KEEP_TOP = kmx.z
log("keep center", C, "top", KEEP_TOP)

# Pomiary dawnej galerii: poziom pomostu, wejście do donżonu, góra schodów.
up_g = [f for f in old_g if f.normal.z > 0.6]
deck_pts = [f.calc_center_median() for f in up_g if 5.3 < f.calc_center_median().z < 6.0]
DECK_Z = sorted(p.z for p in deck_pts)[len(deck_pts) // 2] if deck_pts else 5.7
door_pts = [v.co for f in old_g for v in f.verts if v.co.z > 7.6]
DOOR_Z = max((p.z for p in door_pts), default=8.0)
dp = sum((p for p in door_pts), Vector()) / max(len(door_pts), 1)
TH_DOOR = math.atan2(dp.y - C.y, dp.x - C.x)
top_pts = [f.calc_center_median() for f in up_g if 3.5 < f.calc_center_median().z < 5.0]
tp = sum(top_pts, Vector()) / max(len(top_pts), 1)
TH_TOP = math.atan2(tp.y - C.y, tp.x - C.x)
log("deck z %.2f door z %.2f th_door %.1f th_top %.1f" % (DECK_Z, DOOR_Z, math.degrees(TH_DOOR), math.degrees(TH_TOP)))

for ob in list(bpy.context.scene.objects):
    bpy.data.objects.remove(ob, do_unlink=True)


def ray_down(tree, x, y, z0=40.0):
    h = tree.ray_cast(Vector((x, y, z0)), Vector((0, 0, -1)), 80.0)
    return h[0]


def keep_r(th, z):
    d = Vector((math.cos(th), math.sin(th), 0))
    o = Vector((C.x, C.y, z)) + d * 30
    h = T_KEEP.ray_cast(o, -d, 40)
    return None if h[0] is None else 30 - h[3]


# --- 2. Mury i donżon użytkownika: materiały, cieniowanie -------------------------------------

def fix_top_faces(b):
    """Siatka użytkownika: górna powierzchnia posadzki dziedzińca jest odwrócona (normalna w dół).
    Ściana widoczna z góry (pierwsze trafienie promienia pionowego) z normalną w dół zostaje odwrócona."""
    b.normal_update()
    b.faces.ensure_lookup_table()
    tree = BVHTree.FromBMesh(b)
    flip = []
    for f in b.faces:
        if f.normal.z < -0.3:
            c = f.calc_center_median()
            h = tree.ray_cast(Vector((c.x, c.y, c.z + 40)), Vector((0, 0, -1)), 50)
            if h[2] == f.index:
                flip.append(f)
    for f in flip:
        f.normal_flip()
    b.normal_update()
    return len(flip)


def finish_user(b, name, interior_floor=False):
    log(name, "flipped top faces", fix_top_faces(b))
    for f in b.faces:
        c = f.calc_center_median()
        f.material_index = 1 if (interior_floor and f.normal.z > 0.7 and c.z < 1.2) else 0
    sharp = [e for e in b.edges if len(e.link_faces) == 2 and e.calc_face_angle(0) > math.radians(50)]
    bmesh.ops.split_edges(b, edges=sharp)
    for f in b.faces:
        f.smooth = True
    box_uv(b, 2.5)
    me = bpy.data.meshes.new(name)
    b.to_mesh(me)
    me.materials.append(get_mat("castle_stone"))
    me.materials.append(get_mat("cobblestone"))
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


finish_user(walls_bm.copy(), "Walls-col", True)
finish_user(keep_bm.copy(), "Keep-col", False)

# --- 3. Blanki na murach ------------------------------------------------------------------------
mer = Builder("Merlons-col")


def wall_edge(axis, sign, t):
    # marsz od zewnątrz do środka; pierwszy punkt, w którym korona muru > 5 m
    for k in range(0, 120):
        s = sign * (19.5 - k * 0.1)
        x, y = (t, s) if axis == "y" else (s, t)
        h = ray_down(T_WALL, x, y)
        if h is not None and h.z > 5.0:
            return Vector((x, y, h.z))
    return None


def merlon(p, inward, along_yaw):
    c = p + inward * 0.4
    zs = []
    for a in (-0.5, 0.5):
        for b in (-0.3, 0.3):
            q = c + Vector((math.cos(along_yaw), math.sin(along_yaw), 0)) * a + inward * b
            h = ray_down(T_WALL, q.x, q.y)
            if h is not None:
                zs.append(h.z)
    if not zs:
        return
    z0 = min(zs) - 0.12
    z1 = max(zs) + 1.05 + rnd.uniform(-0.05, 0.05)
    R = Matrix.Rotation(along_yaw + rnd.uniform(-0.03, 0.03), 3, "Z")
    mer.box((c.x, c.y, (z0 + z1) / 2), (1.0, 0.6, z1 - z0), "castle_stone", R)


count = 0
for axis, sign in (("y", -1), ("y", 1), ("x", -1), ("x", 1)):
    rng_t = 15.6 if axis == "y" else 12.6
    t = -rng_t
    pts = []
    while t <= rng_t + 1e-3:
        pts.append(wall_edge(axis, sign, t))
        t += 2.1
    for i, p in enumerate(pts):
        if p is None:
            continue
        q0 = pts[i - 1] if i > 0 and pts[i - 1] is not None else p
        q1 = pts[i + 1] if i + 1 < len(pts) and pts[i + 1] is not None else p
        d = (q1 - q0).xy
        yaw = math.atan2(d.y, d.x) if d.length > 0.1 else (0.0 if axis == "y" else math.pi / 2)
        inward = Vector((0, -sign, 0)) if axis == "y" else Vector((-sign, 0, 0))
        merlon(p, inward, yaw)
        count += 1
for sx in (-1, 1):
    for sy in (-1, 1):
        d = Vector((-sx, -sy, 0)).normalized()
        for k in range(120):
            p = Vector((sx * 19.5, sy * 17.5, 0)) + d * (k * 0.1)
            h = ray_down(T_WALL, p.x, p.y)
            if h is not None and h.z > 5.0:
                merlon(Vector((p.x, p.y, h.z)), d, math.atan2(d.y, d.x) + math.pi / 2)
                count += 1
                break
log("merlons", count)
mer.finish()

# --- 4. Brama we wschodnim murze --------------------------------------------------------------
gap = [y / 10 for y in range(-90, 91) if (lambda h: h is None or h.z < 2.5)(ray_down(T_WALL, 15.0, y / 10))]
gate = None
if gap:
    # najdłuższy ciągły odcinek
    runs, cur = [], [gap[0]]
    for y in gap[1:]:
        if y - cur[-1] < 0.15:
            cur.append(y)
        else:
            runs.append(cur)
            cur = [y]
    runs.append(cur)
    run = max(runs, key=len)
    y_lo, y_hi = run[0], run[-1]
    if 3.0 < y_hi - y_lo < 9.0:
        def face_x(y, outer):
            rngx = [20 - k * 0.1 for k in range(130)] if outer else [8 + k * 0.1 for k in range(130)]
            for x in rngx:
                h = ray_down(T_WALL, x, y)
                if h is not None and h.z > 4.0:
                    return x, h.z
            return None, None
        xi = [face_x(y, False) for y in (y_lo - 1.0, y_hi + 1.0)]
        xo = [face_x(y, True) for y in (y_lo - 1.0, y_hi + 1.0)]
        x_in = sum(v[0] for v in xi) / 2
        x_out = sum(v[0] for v in xo) / 2
        z_wt = min(ray_down(T_WALL, (x_in + x_out) / 2, y).z for y in (y_lo - 1.0, y_hi + 1.0))
        gate = dict(y_lo=y_lo, y_hi=y_hi, x_in=x_in, x_out=x_out, z_top=z_wt)
log("gate", gate)

if gate:
    g = Builder("GateArch-col")
    y_lo, y_hi, x_in, x_out, zt = gate["y_lo"], gate["y_hi"], gate["x_in"], gate["x_out"], gate["z_top"]
    ym, w = (y_lo + y_hi) / 2, (y_hi - y_lo)
    zs, zc = 3.7, min(4.9, zt - 1.3)
    prof = [(y_lo - 0.8, zt), (y_lo - 0.8, zs), (y_lo, zs)]
    for k in range(1, 12):
        ph = math.pi * k / 12
        prof.append((ym - w / 2 * math.cos(ph), zs + (zc - zs) * math.sin(ph)))
    prof += [(y_hi, zs), (y_hi + 0.8, zs), (y_hi + 0.8, zt)]
    front = [(x_out, y, z) for y, z in prof]
    back = [(x_in, y, z) for y, z in prof]
    g.face(front, "castle_stone")
    g.face(list(reversed(back)), "castle_stone")
    n = len(prof)
    for i in range(n):
        j = (i + 1) % n
        g.face([front[i], back[i], back[j], front[j]], "castle_stone")
    bmesh.ops.recalc_face_normals(g.bm, faces=g.bm.faces)
    for k in (-1, 0, 1):
        g.box((x_out - 0.35, ym + k * w / 3, zt + 0.5), (0.6, 1.0, 1.2), "castle_stone")
    # kamienne obramienie łuku (archiwolta) od zewnątrz
    for k in range(0, 13):
        ph = math.pi * k / 12
        g.box((x_out + 0.06, ym - (w / 2 + 0.2) * math.cos(ph), zs + (zc - zs + 0.2) * math.sin(ph)), (0.14, 0.5, 0.42), "castle_stone",
              Matrix.Rotation(-(ph - math.pi / 2), 3, "X"))
    g.finish(recalc=False)

    pc = Builder("Portcullis")
    xp = x_out - 0.5
    y = y_lo + 0.2
    while y < y_hi - 0.1:
        pc.box((xp, y, 4.2), (0.09, 0.09, 1.6), "forged_iron")
        pc.frustum((xp, y, 3.4), 0.0, 0.0, 0.0, 4, "forged_iron")
        pc.face([(xp - 0.05, y - 0.05, 3.4), (xp + 0.05, y - 0.05, 3.4), (xp, y, 3.2)], "forged_iron")
        pc.face([(xp + 0.05, y + 0.05, 3.4), (xp - 0.05, y + 0.05, 3.4), (xp, y, 3.2)], "forged_iron")
        y += 0.42
    for z in (3.55, 4.05, 4.55):
        pc.box((xp, ym, z), (0.08, w - 0.3, 0.08), "forged_iron")
    pc.finish(recalc=False)

    gd = Builder("GateDoors-col")
    lw = w / 2 - 0.15
    xh = x_out - 1.1

    def side_y(sign):
        best = None
        for k in range(6):
            x = xh - lw * k / 5
            o = Vector((x, ym, 1.6))
            h = T_WALL.ray_cast(o, Vector((0, sign, 0)), 10)
            if h[0] is not None:
                v = h[0].y
                best = v if best is None else (max(best, v) if sign < 0 else min(best, v))
        return best if best is not None else (y_lo if sign < 0 else y_hi)

    for sign in (-1, 1):
        yy = side_y(sign) - sign * 0.14
        gd.box((xh - lw / 2, yy, 1.68), (lw, 0.16, 3.35), "hamlet_timber")
        for z in (0.6, 1.7, 2.8):
            gd.box((xh - lw / 2, yy - sign * 0.1, z), (lw - 0.1, 0.04, 0.12), "forged_iron")
    gd.finish()

    # pochodnie przed bramą: zewnętrzna stopa muru
    def base_out(y):
        h = T_WALL.ray_cast(Vector((30, y, 0.3)), Vector((-1, 0, 0)), 40)
        return h[0].x if h[0] is not None else x_out
    empty("LIGHT_torch_gate_l", (base_out(y_lo - 0.9) + 1.0, y_lo - 0.9, 0.0))
    empty("LIGHT_torch_gate_r", (base_out(y_hi + 0.9) + 1.0, y_hi + 0.9, 0.0))
    empty("MARK_gate", (x_out + 4.0, ym, 0.0))

# --- 5. Galeria i schody wokół donżonu -------------------------------------------------------
STEP = math.radians(2.0)
_rk = {}


def rk_max(th):
    key = round(th / STEP)
    if key not in _rk:
        vals = [keep_r(th, z) for z in (0.5, 2, 4, 6, 8, 9.5)]
        vals = [v for v in vals if v is not None]
        _rk[key] = max(vals) if vals else 7.0
    return _rk[key]


def R0(th):
    return max(rk_max(th + d * STEP) for d in (-2, -1, 0, 1, 2)) + 0.12


def Rw(th):
    return R0(th) + 1.9


def Rs_in(th):
    return Rw(th) + 0.06


def Rs_out(th):
    return Rs_in(th) + 1.5


def P(th, r, z):
    return Vector((C.x + r * math.cos(th), C.y + r * math.sin(th), z))


N_STEPS = max(8, round(DECK_Z / 0.19))
RISE = DECK_Z / N_STEPS
r_mid = Rs_in(TH_TOP) + 0.75
TH_FOOT = TH_TOP + (DECK_Z / math.tan(math.radians(32))) / r_mid
DTH = (TH_FOOT - TH_TOP) / N_STEPS
TH_L = TH_TOP - 1.6 / r_mid
TH_R0 = TH_FOOT + math.radians(4)

# koniec pomostu: zachodni mur (korona > 5 m) za drzwiami
TH_END, Z_END = None, DOOR_Z
th = TH_DOOR + STEP
while th < TH_DOOR + math.radians(90):
    p = P(th, R0(th) + 0.95, 0)
    h = ray_down(T_WALL, p.x, p.y)
    if h is not None and h.z > 5.0:
        TH_END, Z_END = th + math.radians(3), h.z
        break
    th += STEP
WALL_LINK = TH_END is not None
if not WALL_LINK:
    TH_END = TH_DOOR + math.radians(8)
log("stair foot %.1f top %.1f landing %.1f end %.1f (wall link %s, z %.2f) steps %d" % (
    math.degrees(TH_FOOT), math.degrees(TH_TOP), math.degrees(TH_L), math.degrees(TH_END), WALL_LINK, Z_END, N_STEPS))


def z_deck(th):
    if th <= TH_R0:
        return DECK_Z
    if th <= TH_DOOR:
        return DECK_Z + (DOOR_Z - DECK_Z) * (th - TH_R0) / max(TH_DOOR - TH_R0, 1e-3)
    if WALL_LINK:
        t = min(1.0, (th - TH_DOOR) / max(TH_END - math.radians(3) - TH_DOOR, 1e-3))
        return DOOR_Z + (Z_END + 0.03 - DOOR_Z) * t
    return DOOR_Z


def z_ramp(th):
    return max(0.0, min(DECK_Z, DECK_Z * (TH_FOOT - th) / (TH_FOOT - TH_TOP)))


def z_col(th):
    return max(0.0, min(DECK_Z, DECK_Z * (TH_FOOT + 0.5 * DTH - th) / (TH_FOOT - TH_TOP)))


def ths(a, b, step=STEP):
    n = max(1, int(math.ceil(abs(b - a) / step)))
    return [a + (b - a) * i / n for i in range(n + 1)]


def strip_solid(bld, a, b, rin, rout, ztop, zbot, m):
    """Zamknięta bryła pierścieniowa między kątami a..b (rin/rout/ztop/zbot to funkcje kąta)."""
    ts = ths(a, b)
    for i in range(len(ts) - 1):
        t0, t1 = ts[i], ts[i + 1]
        i0, o0, i1, o1 = rin(t0), rout(t0), rin(t1), rout(t1)
        a0 = [P(t0, i0, zbot(t0)), P(t0, o0, zbot(t0)), P(t0, o0, ztop(t0)), P(t0, i0, ztop(t0))]
        a1 = [P(t1, i1, zbot(t1)), P(t1, o1, zbot(t1)), P(t1, o1, ztop(t1)), P(t1, i1, ztop(t1))]
        bld.face([a0[3], a0[2], a1[2], a1[3]], m)  # góra
        bld.face([a0[0], a1[0], a1[1], a0[1]], m)  # dół
        bld.face([a0[1], a1[1], a1[2], a0[2]], m)  # zewn.
        bld.face([a0[0], a0[3], a1[3], a1[0]], m)  # wewn.
        if i == 0:
            bld.face(a0, m)
        if i == len(ts) - 2:
            bld.face(list(reversed(a1)), m)


gal = Builder("Gallery")
col = Builder("GalleryCollision-colonly")


def deck_in(th):
    r = keep_r(th, z_deck(th) - 0.1)
    return (r if r is not None else R0(th)) - 0.25


def deck_out(th):
    return Rs_in(th) + 0.1 if th < TH_TOP else Rw(th)


# pomost (drewno), łącznie z wewnętrznym pasem podestu
for bld, m in ((gal, "hamlet_timber"), (col, "castle_stone")):
    strip_solid(bld, TH_L, TH_END, deck_in, deck_out, z_deck, lambda t: z_deck(t) - 0.22, m)
# podest od strony schodów: kamienny filar
for bld in (gal, col):
    strip_solid(bld, TH_L, TH_TOP, Rs_in, Rs_out, lambda t: DECK_Z, lambda t: -0.3, "castle_stone")
# stopnie (wizualnie) i rampa (kolizja)
for i in range(N_STEPS):
    a, b = TH_FOOT - i * DTH, TH_FOOT - (i + 1) * DTH
    zt = (i + 1) * RISE
    strip_solid(gal, b, a, Rs_in, Rs_out, lambda t, zt=zt: zt, lambda t: -0.3, "castle_stone")
strip_solid(col, TH_TOP, TH_FOOT + 0.5 * DTH, Rs_in, Rs_out, z_col, lambda t: -0.3, "castle_stone")


def rail(path, m, h=1.05, post_every=1.7, stone=False):
    """path: lista punktów (Vector, z podstawy). Słupki + poręcze; kolizja: ścianka."""
    acc = 0.0
    for i in range(len(path) - 1):
        p0, p1 = path[i], path[i + 1]
        if stone:
            gal.beam(p0 + Vector((0, 0, h / 2)), p1 + Vector((0, 0, h / 2)), 0.36, h, "castle_stone")
        else:
            gal.beam(p0 + Vector((0, 0, h - 0.04)), p1 + Vector((0, 0, h - 0.04)), 0.09, 0.08, m)
            gal.beam(p0 + Vector((0, 0, h * 0.5)), p1 + Vector((0, 0, h * 0.5)), 0.07, 0.06, m)
        col.beam(p0 + Vector((0, 0, h / 2)), p1 + Vector((0, 0, h / 2)), 0.12 if not stone else 0.36, h, "castle_stone")
        if not stone:
            seg = (p1 - p0).length
            if acc <= 0.0:
                gal.box(p0 + Vector((0, 0, h / 2)), (0.11, 0.11, h), m)
                acc = post_every
            acc -= seg
    if not stone and path:
        gal.box(path[-1] + Vector((0, 0, h / 2)), (0.11, 0.11, h), m)


T = "dark_timber_beam"
rail([P(t, Rw(t) - 0.06, z_deck(t)) for t in ths(TH_TOP, TH_END - (math.radians(3) if WALL_LINK else 0))], T)
rail([P(t, Rs_out(t) - 0.06, DECK_Z) for t in ths(TH_L, TH_TOP)], T)
rail([P(TH_L, r, DECK_Z) for r in (deck_in(TH_L) + 0.25, Rs_out(TH_L) - 0.06)], T)
if not WALL_LINK:
    rail([P(TH_END, r, DOOR_Z) for r in (deck_in(TH_END) + 0.25, Rw(TH_END) - 0.06)], T)
rail([P(t, Rs_in(t) + 0.08, z_ramp(t) + RISE * 0.5) for t in ths(TH_TOP, TH_FOOT)], T)
rail([P(t, Rs_out(t) - 0.18, z_ramp(t)) for t in ths(TH_TOP, TH_FOOT)], T, h=0.95, stone=True)

# słupy i legary pod pomostem
s_len = 2.8
t = TH_L + 0.3 / 8.0
nposts = 0
while t < TH_END - math.radians(2):
    zt = z_deck(t) - 0.22
    for r in (R0(t) + 0.22, deck_out(t) - 0.18):
        p = P(t, r, 0)
        h = ray_down(T_WALL, p.x, p.y, zt - 0.05)
        if h is None or h.z > 1.5:
            continue
        gal.frustum((p.x, p.y, h.z - 0.2), 0.14, 0.14, zt - h.z + 0.2, 10, T)
        col.box((p.x, p.y, (h.z + zt) / 2), (0.28, 0.28, zt - h.z), "castle_stone")
        nposts += 1
    gal.beam(P(t, deck_in(t) + 0.3, zt - 0.1), P(t, deck_out(t) - 0.05, zt - 0.1), 0.16, 0.2, T)
    t += s_len / (R0(t) + 1.0)
log("posts", nposts)
gal.finish()
col.finish()
# trasa schodów (dla testów i AI): od dziedzińca przed stopą do środka podestu
path_th = [TH_FOOT + math.radians(8)] + [TH_FOOT - (TH_FOOT - TH_TOP) * k / 6 for k in range(7)] + [(TH_L + TH_TOP) / 2]
for k, th in enumerate(path_th):
    r = (Rs_in(th) + Rs_out(th)) / 2
    empty("MARK_path_%02d" % k, P(th, r, z_col(th) if th <= TH_FOOT else 0.0))
empty("LIGHT_lantern_landing", P((TH_L + TH_TOP) / 2, (Rs_in(TH_L) + Rs_out(TH_L)) / 2, DECK_Z))
hf = ray_down(T_WALL, *P(TH_FOOT + math.radians(10), Rs_out(TH_FOOT) + 0.8, 0).xy)
empty("LIGHT_torch_stair", P(TH_FOOT + math.radians(10), Rs_out(TH_FOOT) + 0.8, hf.z if hf else 0.0))
hc = ray_down(T_WALL, 6.0, 7.0)
empty("LIGHT_torch_court", (6.0, 7.0, hc.z if hc and hc.z < 1.5 else 0.0))

# --- 6. Donżon: korona, wieżyczka, okna, strzelnice, drzwi, chorągwie --------------------------
crown = Builder("KeepCrown")
NB = 36
for i in range(NB):
    th = 2 * math.pi * i / NB
    r = keep_r(th, KEEP_TOP - 1.2)
    if r is None:
        continue
    p = P(th, r - 0.32, 0)
    h = ray_down(T_KEEP, p.x, p.y)
    if h is None:
        continue
    tall = i % 2 == 0
    zt = h.z + (1.15 if tall else 0.5)
    arc = 2 * math.pi * (r - 0.32) / NB + 0.04
    crown.box((p.x, p.y, (h.z - 0.25 + zt) / 2), (0.55, arc, zt - h.z + 0.25), "castle_stone", Matrix.Rotation(th, 3, "Z"))
tt = math.radians(205)
tp = P(tt, 2.6, 0)
hr = ray_down(T_KEEP, tp.x, tp.y)
tz = hr.z - 0.2 if hr else KEEP_TOP - 1.0
crown.frustum((tp.x, tp.y, tz), 1.45, 1.4, 3.2, 14, "castle_stone")
crown.frustum((tp.x, tp.y, tz + 3.15), 1.85, 0.0, 3.0, 14, "roof_slate")
crown.box((tp.x, tp.y, tz + 6.6), (0.07, 0.07, 1.6), "forged_iron")
crown.finish(recalc=False)

det = Builder("Details")


def on_keep(th, z):
    d = Vector((math.cos(th), math.sin(th), 0))
    o = Vector((C.x, C.y, z)) + d * 30
    h = T_KEEP.ray_cast(o, -d, 40)
    if h[0] is None:
        return None
    n = h[1].copy()
    n.z = 0
    n = n.normalized() if n.length > 1e-3 else d
    # zasłonięte przez mur?
    hw = T_WALL.ray_cast(h[0] + n * 0.3, n, 3.0)
    if hw[0] is not None:
        return None
    return h[0], n


def frame_basis(n):
    x = UP.cross(n).normalized()
    return Matrix((x, n, UP)).transposed()


def window(th, z, wdt, hgt, glass):
    r = on_keep(th, z)
    if r is None:
        return False
    p, n = r
    R = frame_basis(n)
    det.box(p + n * 0.02, (wdt, 0.12, hgt), glass, R)
    det.box(p + n * 0.08 + Vector((0, 0, hgt / 2 + 0.1)), (wdt + 0.4, 0.2, 0.2), "castle_stone", R)
    det.box(p + n * 0.08 - Vector((0, 0, hgt / 2 + 0.08)), (wdt + 0.3, 0.26, 0.14), "castle_stone", R)
    for s in (-1, 1):
        det.box(p + n * 0.08 + R @ Vector((s * (wdt / 2 + 0.1), 0, 0)), (0.18, 0.2, hgt), "castle_stone", R)
    return True


def in_gallery(th, z):
    a = (th - TH_L) % (2 * math.pi)
    return z < DOOR_Z + 2.5 and a < (TH_END - TH_L) + math.radians(8)


nw = 0
for z, cnt, off in ((3.2, 10, 0.0), (11.0, 12, 0.13), (15.0, 12, 0.39)):
    for i in range(cnt):
        th = 2 * math.pi * (i / cnt) + off
        if in_gallery(th, z):
            continue
        nw += window(th, z, 0.16, 1.05, "slit_dark")
for i in range(6):
    th = 2 * math.pi * i / 6 + 0.25
    nw += window(th, KEEP_TOP - 3.6, 0.7, 1.5, "warm_window")
for th in (TH_DOOR - math.radians(35), math.radians(-60)):
    nw += window(th, 10.4, 0.6, 1.2, "warm_window")
log("windows/slits", nw)

# drzwi donżonu na końcu galerii
r = None
for d in (0, -2, 2, -4, 4):
    r = on_keep(TH_DOOR + math.radians(d), DOOR_Z + 1.3)
    if r:
        break
if r:
    p, n = r
    R = frame_basis(n)
    base = Vector((p.x, p.y, DOOR_Z))
    det.box(base + n * 0.05 + Vector((0, 0, 1.2)), (1.4, 0.14, 2.4), "hamlet_timber", R)
    for zz in (0.5, 1.4, 2.1):
        det.box(base + n * 0.13 + Vector((0, 0, zz)), (1.3, 0.04, 0.1), "forged_iron", R)
    for s in (-1, 1):
        det.box(base + n * 0.1 + R @ Vector((s * 0.85, 0, 1.25)), (0.3, 0.24, 2.5), "castle_stone", R)
    for k in range(9):
        ph = math.pi * k / 8
        det.box(base + n * 0.1 + R @ Vector((-0.85 * math.cos(ph), 0, 2.45 + 0.55 * math.sin(ph))), (0.34, 0.26, 0.3), "castle_stone", R)

# chorągwie na donżonie od strony bramy (oś +X) i proporzec na wieżyczce
for dth in (-0.32, 0.32):
    rr = on_keep(dth, KEEP_TOP - 4.5)
    if rr is None:
        continue
    p, n = rr
    R = frame_basis(n)
    top = p + n * 0.35 + Vector((0, 0, 2.2))
    det.box(top, (1.3, 0.08, 0.08), "forged_iron", R)
    xs = R @ Vector((1, 0, 0))
    rows = 8
    for k in range(rows):
        z0, z1 = 2.2 - 3.6 * k / rows, 2.2 - 3.6 * (k + 1) / rows
        w0, w1 = math.sin(k * 0.9) * 0.06, math.sin((k + 1) * 0.9) * 0.06
        a = p + n * (0.3 + w0) + Vector((0, 0, z0))
        b = p + n * (0.3 + w1) + Vector((0, 0, z1))
        det.face([a - xs * 0.55, a + xs * 0.55, b + xs * 0.55, b - xs * 0.55], "banner_cloth")
fz = tz + 6.9
det.face([(tp.x, tp.y, fz), (tp.x, tp.y, fz - 0.6), (tp.x + 1.3, tp.y + 0.15, fz - 0.35)], "banner_cloth")
det.finish(recalc=False)

# --- 7. Fundament: kamienny cokół od stopy muru w dół (na stokach zasłania szczelinę) -----------
fnd = Builder("Foundation-col")
ring = []
for i in range(120):
    a = 2 * math.pi * i / 120
    d = Vector((math.cos(a), math.sin(a), 0))
    h = T_WALL.ray_cast(Vector((0, 0, -0.5)) + d * 40, -d, 40)
    if h[0] is not None:
        ring.append((h[0].copy(), d))
for i in range(len(ring)):
    (p0, d0), (p1, d1) = ring[i], ring[(i + 1) % len(ring)]
    t0, t1 = p0 - d0 * 0.3 + Vector((0, 0, 0.1)), p1 - d1 * 0.3 + Vector((0, 0, 0.1))
    b0, b1 = p0 + d0 * 1.0 - Vector((0, 0, 8.0)), p1 + d1 * 1.0 - Vector((0, 0, 8.0))
    fnd.face([b0, b1, t1, t0], "castle_stone")
fnd.finish(recalc=False)

# --- 8. Przeszkody dla rekwizytów (prostopadłościany zgodne z obrysem) --------------------------
wmn, wmx = bbox(walls_faces)
empty("PROP_OBB_wall_s", ((wmn.x + wmx.x) / 2, wmn.y + 2.2, 4), ((wmx.x - wmn.x) / 2, 2.2, 4), 0, "CUBE")
empty("PROP_OBB_wall_n", ((wmn.x + wmx.x) / 2, wmx.y - 2.2, 4), ((wmx.x - wmn.x) / 2, 2.2, 4), 0, "CUBE")
empty("PROP_OBB_wall_w", (wmn.x + 2.4, (wmn.y + wmx.y) / 2, 4), (2.4, (wmx.y - wmn.y) / 2, 4), 0, "CUBE")
if gate:
    ye = gate["y_lo"] - (wmn.y)
    empty("PROP_OBB_wall_e1", (wmx.x - 2.6, (wmn.y + gate["y_lo"]) / 2, 4), (2.6, (gate["y_lo"] - wmn.y) / 2, 4), 0, "CUBE")
    empty("PROP_OBB_wall_e2", (wmx.x - 2.6, (gate["y_hi"] + wmx.y) / 2, 4), (2.6, (wmx.y - gate["y_hi"]) / 2, 4), 0, "CUBE")
empty("PROP_CYL_keep", (C.x, C.y, 10), (max(kmx.x - kmn.x, kmx.y - kmn.y) / 2, max(kmx.x - kmn.x, kmx.y - kmn.y) / 2, 10), 0, "SPHERE")
mid = (TH_FOOT + TH_L) / 2
for k, (a, b) in enumerate([(TH_L, TH_FOOT), (TH_FOOT, TH_END)]):
    tm = (a + b) / 2
    rm = (R0(tm) + (Rs_out(tm) if k == 0 else Rw(tm))) / 2
    pm = P(tm, rm, 3)
    L = abs(b - a) * rm
    empty("PROP_OBB_gallery_%d" % k, pm, (L / 2, (Rs_out(tm) - R0(tm)) / 2 if k == 0 else 1.0, 3), tm + math.pi / 2, "CUBE")

# --- 9. Eksport ---------------------------------------------------------------------------------
os.makedirs(os.path.dirname(OUT), exist_ok=True)
bpy.ops.export_scene.gltf(filepath=OUT, export_format="GLB", export_apply=True, export_yup=True,
                          export_lights=False, export_cameras=False)
tris = sum(len(o.data.polygons) for o in bpy.context.scene.objects if o.type == "MESH")
log("exported", OUT, "triangles", tris)

if PREVIEW:
    os.makedirs(PREVIEW, exist_ok=True)
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_WORKBENCH"
    sc.display.shading.light = "STUDIO"
    sc.display.shading.color_type = "MATERIAL"
    sc.display.shading.show_cavity = True
    sc.display.shading.show_shadows = True
    sc.render.resolution_x, sc.render.resolution_y = 1100, 800
    for o in sc.objects:
        if "colonly" in o.name:
            o.hide_render = True
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
    sc.collection.objects.link(cam)
    sc.camera = cam
    cam.data.lens = 30
    shots = {"iso": ((46, -40, 30), (0, 0, 5)), "gate": ((34, 6, 6), (12, 0, 4)), "gallery": ((14, 14, 11), (0, -1, 5)),
             "gallery2": ((12, -12, 9), (1, -3, 4)), "back": ((-40, 38, 26), (0, 0, 6)), "court": ((9, 3, 3), (-2, -3, 6))}
    for name, (loc, tgt) in shots.items():
        cam.location = loc
        cam.rotation_euler = (Vector(tgt) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        sc.render.filepath = os.path.join(PREVIEW, name + ".png")
        bpy.ops.render.render(write_still=True)
