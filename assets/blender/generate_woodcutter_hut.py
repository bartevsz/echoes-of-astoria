"""Chata drwala z pliku ~/chatadrwala.glb.blend (model z dwóch siatek: Cube = ściany z bali, podmurówka, łuk drzwi,
palenisko; Cube.001 = dach z kominem). Kształt i proporcje zostają bez zmian: skrypt nakłada modyfikatory, skaluje
(światło drzwi = DOOR_CLEAR_M), ustawia początek na gruncie pośrodku domu, przypisuje materiały, domyka szczyty
i dach od środka oraz dokłada osobne części (drzwi, poddasze, schody, poręcze, kolizje).

Uruchomienie (czyta KOPIĘ pliku, oryginału nie zapisuje):
  nice -n 15 blender -b --factory-startup -P assets/blender/generate_woodcutter_hut.py -- [plik.blend]
Wynik: assets/models/woodcutter_hut/woodcutter_hut.glb, woodcutter_door.glb i data/world/woodcutter_hut.json (wymiary
dla scripts/tools/build_woodcutter_hut.gd). Układ: Z góra, przód = -Y (Godot +Z).
Sloty: M_Castle_* z materials/castle, pozostałe M_* z materials/buildings.
"""
import hashlib
import json
import math
import os
import shutil
import sys
import tempfile

import bmesh
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__))
ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
SOURCE = os.path.abspath(ARGS[0] if ARGS else os.path.expanduser("~/chatadrwala.glb.blend"))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
OUT = os.path.join(ROOT, "assets", "models", "woodcutter_hut")
DATA = os.path.join(ROOT, "data", "world", "woodcutter_hut.json")

_src = open(os.path.join(HERE, "generate_farm_props.py"), encoding="utf-8").read()
exec(_src[:_src.index("\ndef fence():")].replace('OUT = argv[0] if argv else', 'OUT_FARM = argv[0] if argv else'))
rnd.seed(2512)
for _n in ["M_Castle_Beam", "M_Castle_Planks", "M_Castle_Flagstone", "M_Castle_Oak", "M_Castle_Iron", "M_Castle_Plaster", "M_Castle_Linen", "M_Castle_Cloth_Red"]:
    COLORS[_n] = ((0.30, 0.22, 0.15), 0)
COLORS["M_Wall_Fieldstone"] = ((0.40, 0.40, 0.36), 0)

DOOR_CLEAR_M = 2.1
PLINTH_M = 0.6              # kamienna podmurówka: dolny pas ścian
LOGS = "M_Castle_Oak"       # bale ścian
STEP_RISE_M = 2.4           # od podłogi do podłogi poddasza
STAIR_W = 0.9
GOING = 0.23
WINDER_RISE_M = 0.36       # tyle pochylni przypada na zabieg: przy słupie zostaje poniżej 30 stopni
KNEE_FRONT_M, KNEE_BACK_M = 1.65, 1.75  # ścianki kolankowe od środka domu
FLIGHT1, WINDERS, FLIGHT2 = 5, 3, 4                # 12 stopni i 13. podniesienie na poddasze


def components(bm):
    seen, out = set(), []
    for v in bm.verts:
        if v in seen:
            continue
        stack, verts = [v], []
        seen.add(v)
        while stack:
            a = stack.pop()
            verts.append(a)
            for e in a.link_edges:
                b = e.other_vert(a)
                if b not in seen:
                    seen.add(b)
                    stack.append(b)
        out.append((verts, list({f for q in verts for f in q.link_faces})))
    return out


def bounds(verts):
    lo = Vector([min(v.co[i] for v in verts) for i in range(3)])
    hi = Vector([max(v.co[i] for v in verts) for i in range(3)])
    return lo, hi


def evaluated(name):
    o = bpy.data.objects[name]
    dg = bpy.context.evaluated_depsgraph_get()
    e = o.evaluated_get(dg)
    m = e.to_mesh()
    bm = bmesh.new()
    bm.from_mesh(m)
    bm.transform(o.matrix_world)
    e.to_mesh_clear()
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
    bm.normal_update()
    return bm


def read_source():
    """Siatki użytkownika w metrach, z początkiem na gruncie pośrodku ścian."""
    tmp = os.path.join(tempfile.mkdtemp(prefix="chata_"), "kopia.blend")
    shutil.copyfile(SOURCE, tmp)
    md5 = hashlib.md5(open(tmp, "rb").read()).hexdigest()
    bpy.ops.wm.open_mainfile(filepath=tmp)
    walls, roof = evaluated("Cube"), evaluated("Cube.001")
    comps = components(walls)
    main = max(comps, key=lambda c: len(c[0]))
    mlo, mhi = bounds(main[0])
    step = floor = hearth = None
    inner = []
    for c in comps:
        if c is main:
            continue
        lo, hi = bounds(c[0])
        size = hi - lo
        if size.z < 0.01:
            floor = c
        elif lo.y < mlo.y - 0.2:
            step = c
        elif min(size.x, size.y) < 0.6:
            inner.append(c)
        else:
            hearth = c
    assert step and floor and hearth and inner, "nieznany układ siatki Cube: sprawdź części"
    floor_z, thresh_z = bounds(floor[0])[0].z, bounds(step[0])[1].z
    # Otwór drzwi: promienie ze środka domu ku ścianie frontowej; dziury to kolumny i wiersze drzwi.
    bvh = BVHTree.FromBMesh(walls)
    cy = (mlo.y + mhi.y) / 2

    def hole(x, z):
        return bvh.ray_cast(Vector((x, mlo.y + 2.5, z)), Vector((0, -1, 0)), 3.0)[0] is None
    zm = thresh_z + (mhi.z - thresh_z) * 0.25
    xs = [mlo.x + 1.0 + k * 0.02 for k in range(int((mhi.x - mlo.x - 2.0) / 0.02))]
    holes = [x for x in xs if hole(x, zm)]
    door_x0, door_x1 = min(holes), max(holes) + 0.02
    z = zm
    while hole((door_x0 + door_x1) / 2, z):
        z += 0.01
    door_top = z
    scale = DOOR_CLEAR_M / (door_top - thresh_z)
    origin = Vector(((mlo.x + mhi.x) / 2, cy, mlo.z))

    def to_m(p):
        return (Vector(p) - origin) * scale
    for bm in (walls, roof):
        for v in bm.verts:
            v.co = to_m(v.co)
        bm.normal_update()

    def box(c):
        lo, hi = bounds(c[0])
        return [[round(q, 4) for q in lo], [round(q, 4) for q in hi]]
    xs_in = [bounds(c[0]) for c in inner]
    dims = {
        "source_md5": md5, "scale": scale,
        "outer": box(main), "floor_z": to_m((0, 0, floor_z)).z, "threshold_z": to_m((0, 0, thresh_z)).z,
        "door": [to_m((door_x0, 0, 0)).x, to_m((door_x1, 0, 0)).x], "door_top": to_m((0, 0, door_top)).z,
        "step": box(step), "hearth": box(hearth),
        "inner": [[min(b[0].x for b in xs_in if b[1].x - b[0].x < 0.2), max(b[1].y for b in xs_in) * 0], [0, 0]],
    }
    west = max(b[1].x for b in xs_in if b[1].x < 0)
    east = min(b[0].x for b in xs_in if b[0].x > 0)
    north = min(b[0].y for b in xs_in if b[1].x - b[0].x > 1.0)
    front = dims["outer"][0][1] + (dims["outer"][1][1] - north)
    dims["inner"] = [[west, front], [east, north]]
    return walls, roof, main, step, floor, hearth, inner, dims


def paint(bm, rule):
    """Materiał każdej ściany siatki użytkownika; zwraca obiekt po gładkim cieniowaniu i UV w skali świata."""
    mats, out = [], []
    for f in bm.faces:
        name = rule(f)
        if name not in mats:
            mats.append(name)
        f.material_index = mats.index(name)
    return mats


def publish(name, bm, mats):
    smooth_mesh(bm, 0.0)
    box_uv(bm)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    for m in mats:
        me.materials.append(mat(m))
    o = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(o)
    weighted_normals(o)
    return o


def collider(name, verts, faces, concave=False):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in verts], [], faces)
    o = bpy.data.objects.new(name + ("-colonly" if concave else "-convcolonly"), me)
    bpy.context.scene.collection.objects.link(o)
    return o


def cbox(name, lo, hi):
    lo, hi = Vector(lo), Vector(hi)
    v = [Vector((x, y, z)) for z in (lo.z, hi.z) for y in (lo.y, hi.y) for x in (lo.x, hi.x)]
    collider(name, v, [(0, 2, 3, 1), (4, 5, 7, 6), (0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5)])


# --- części dokładane ------------------------------------------------------------------------------------------------
def lining(roof_comp, dims):
    """Deskowanie od środka: kopia połaci przesunięta o 6 cm pod spód, z domkniętymi brzegami."""
    verts, faces = roof_comp
    bm = bmesh.new()
    index = {v: i for i, v in enumerate(verts)}
    centre = Vector((0.0, 0.0, dims["floor_z"] + 1.5))
    top, low = [], []
    normals = {}
    for v in verts:
        n = Vector()
        for f in v.link_faces:
            fn = f.normal.copy()
            if fn.dot(f.calc_center_median() - centre) < 0:
                fn.negate()
            n += fn
        normals[v] = n.normalized() if n.length > 1e-6 else Vector((0, 0, 1))
    for v in verts:
        top.append(bm.verts.new(v.co))
        low.append(bm.verts.new(v.co - normals[v] * 0.06))
    for f in faces:
        ids = [index[v] for v in f.verts]
        fn = f.normal.dot(f.calc_center_median() - centre)
        if fn > 0:
            ids = ids[::-1]
        bm.faces.new([low[i] for i in ids])
    for e in {e for f in faces for e in f.edges if len(e.link_faces) == 1}:
        a, b = index[e.verts[0]], index[e.verts[1]]
        bm.faces.new((top[a], top[b], low[b], low[a]))
    bm.normal_update()
    return bm


def roof_height(tree, x, y, z0):
    hit = tree.ray_cast(Vector((x, y, z0)), Vector((0, 0, 1)), 12.0)[0]
    return hit.z if hit else None


def gables(p, tree, dims):
    """Ściany szczytowe i pas pod okapami: od wierzchu bali do spodu dachu."""
    (ox0, oy0, _), (ox1, oy1, wall_top) = dims["outer"]
    (ix0, iy0), (ix1, iy1) = dims["inner"]
    for x0, x1 in ((ox0 + 0.02, ix0), (ix1, ox1 - 0.02)):
        n = 24
        for k in range(n):
            a, b = oy0 + 0.02 + (oy1 - oy0 - 0.04) * k / n, oy0 + 0.02 + (oy1 - oy0 - 0.04) * (k + 1) / n
            za = roof_height(tree, (x0 + x1) / 2, a, wall_top - 0.4) or wall_top
            zb = roof_height(tree, (x0 + x1) / 2, b, wall_top - 0.4) or wall_top
            if max(za, zb) > wall_top + 0.01:
                p.prism([(x0, a, wall_top - 0.02), (x0, b, wall_top - 0.02), (x0, b, max(zb, wall_top)), (x0, a, max(za, wall_top))],
                        (x1 - x0, 0, 0), "M_Castle_Planks")
    for y0, y1 in ((oy0 + 0.02, iy0), (iy1, oy1 - 0.02)):
        n = 16
        for k in range(n):
            a, b = ix0 + (ix1 - ix0) * k / n, ix0 + (ix1 - ix0) * (k + 1) / n
            za = roof_height(tree, a, (y0 + y1) / 2, wall_top - 0.4) or wall_top
            zb = roof_height(tree, b, (y0 + y1) / 2, wall_top - 0.4) or wall_top
            if max(za, zb) > wall_top + 0.01:
                p.prism([(a, y0, wall_top - 0.02), (b, y0, wall_top - 0.02), (b, y0, max(zb, wall_top)), (a, y0, max(za, wall_top))],
                        (0, y1 - y0, 0), "M_Castle_Planks")


def stair_layout(dims):
    (ix0, iy0), (ix1, iy1) = dims["inner"]
    floor = dims["floor_z"]
    rise = STEP_RISE_M / (FLIGHT1 + WINDERS + FLIGHT2 + 1)
    pivot = Vector((ix0 + STAIR_W, iy1 - STAIR_W, 0.0))
    start_y = pivot.y - FLIGHT1 * GOING
    top_x = pivot.x + FLIGHT2 * GOING
    return {"rise": rise, "pivot": pivot, "start_y": start_y, "top_x": top_x, "loft_z": floor + STEP_RISE_M,
            "wall_x": ix0, "wall_y": iy1}


def winder_point(st, deg, rho):
    a = math.radians(deg)
    return Vector((st["pivot"].x - rho * math.cos(a), st["pivot"].y + rho * math.sin(a), 0.0))


def winder_edge(deg):
    a = math.radians(deg)
    return STAIR_W / max(math.cos(a), math.sin(a))


def stairs(p, dims, st):
    floor, r, piv = dims["floor_z"], st["rise"], st["pivot"]
    x0, y1 = st["wall_x"], st["wall_y"]
    tread = "M_Castle_Oak"
    for k in range(FLIGHT1):
        z = floor + (k + 1) * r
        y = st["start_y"] + k * GOING
        p.box(((x0 + piv.x) / 2, y + GOING / 2 + 0.01, z - 0.035), (STAIR_W - 0.02, GOING + 0.05, 0.07), tread, jit=0.004)
    for k in range(WINDERS):
        z = floor + (FLIGHT1 + k + 1) * r
        a, b = 90.0 * k / WINDERS, 90.0 * (k + 1) / WINDERS
        degs = [a] + ([45.0] if a < 45.0 < b else []) + [b]
        poly = [winder_point(st, a, 0.07)] + [winder_point(st, d, winder_edge(d) - 0.01) for d in degs] + [winder_point(st, b, 0.07)]
        p.prism([Vector((q.x, q.y, z - 0.07)) for q in poly], (0, 0, 0.07), tread)
    for k in range(FLIGHT2):
        z = floor + (FLIGHT1 + WINDERS + k + 1) * r
        x = piv.x + k * GOING
        p.box((x + GOING / 2 + 0.01, (piv.y + y1) / 2, z - 0.035), (GOING + 0.05, STAIR_W - 0.02, 0.07), tread, jit=0.004)
    # Wangi: ukośne belki przy ścianie i od środka, pod stopniami.
    wood = "M_Castle_Beam"
    low1, high1 = floor + 0.02, floor + FLIGHT1 * r
    for x in (x0 + 0.05, piv.x - 0.03):
        p.beam((x, st["start_y"] - 0.02, low1), (x, piv.y, high1), 0.06, 0.16, wood)
    low2, high2 = floor + (FLIGHT1 + WINDERS) * r, st["loft_z"] - r
    for y in (y1 - 0.05, piv.y + 0.03):
        p.beam((piv.x, y, low2), (st["top_x"] + 0.02, y, high2), 0.06, 0.16, wood)
    # Słup w wewnętrznym narożniku i poręcze po wewnętrznej stronie.
    p.box((piv.x, piv.y, (floor + st["loft_z"] + 1.0) / 2), (0.11, 0.11, st["loft_z"] + 1.0 - floor), wood, jit=0.003)
    h = 0.92
    a = Vector((piv.x, st["start_y"], floor + r + h))
    b = Vector((piv.x, piv.y, floor + (FLIGHT1 + 1) * r + h))
    p.beam(a, b, 0.07, 0.06, tread)
    p.box((a.x, a.y, (floor + a.z) / 2), (0.09, 0.09, a.z - floor), wood, jit=0.003)
    c = Vector((piv.x, piv.y, floor + (FLIGHT1 + WINDERS + 1) * r + h))
    d = Vector((st["top_x"], piv.y, st["loft_z"] + h))
    p.beam(c, d, 0.07, 0.06, tread)


def stair_colliders(dims, st):
    """Gładka pochylnia przez noski stopni (także przez zabiegi) i niewidoczne ścianki po wewnętrznej stronie."""
    floor, r, piv = dims["floor_z"], st["rise"], st["pivot"]
    x0, y1 = st["wall_x"], st["wall_y"]
    run1 = FLIGHT1 * GOING
    arc = WINDERS * GOING

    end = FLIGHT2 * GOING
    # Pochylnia zaczyna się na posadzce, dwa i pół stopnia przed pierwszym. Nachylenie biegów musi zostać wyraźnie pod
    # 45 stopni (ok. 38): Jolt zgłasza styk z załamaniem pochylni o kilka stopni stromiej i brałby go za ścianę.
    lead = 2.5 * GOING
    share = (st["loft_z"] - floor - WINDER_RISE_M) / (run1 + lead + end)

    def h(s):                                   # s: droga od pierwszego noska
        if s <= run1:
            return floor + share * (s + lead)
        if s <= run1 + arc:
            return h(run1) + WINDER_RISE_M * (s - run1) / arc
        return h(run1) + WINDER_RISE_M + share * (s - run1 - arc)
    verts, faces = [], []

    def rows(list_of_rows):
        base = len(verts)
        for row in list_of_rows:
            verts.extend(row)
        n = len(list_of_rows[0])
        for i in range(len(list_of_rows) - 1):
            for j in range(n - 1):
                a = base + i * n + j
                faces.append((a, a + 1, a + n + 1))
                faces.append((a, a + n + 1, a + n))

    def at(x, y, z):
        return Vector((x, y, z))
    rows([[at(x0, st["start_y"] + s, h(s)), at(piv.x, st["start_y"] + s, h(s))] for s in (-lead, 0.0, run1)])
    # Zabiegi jako śruba: wysokość zależy tylko od kąta, a punkty leżą na stałych promieniach.
    slices = []
    for i in range(31):
        deg = 3.0 * i
        z = h(run1 + arc * i / 30.0)
        row = []
        for rho in (1.3, 1.1, 0.95, 0.8, 0.68, 0.58, 0.5, 0.43, 0.37, 0.31, 0.26, 0.2, 0.13, 0.06):
            q = winder_point(st, deg, min(rho, winder_edge(deg)))
            row.append(at(q.x, q.y, z))
        slices.append(row)
    rows(slices)
    rows([[at(piv.x + s, y1, h(run1 + arc + s)), at(piv.x + s, piv.y, h(run1 + arc + s))] for s in (0.0, end)])
    # Bez trójkątów o zerowym polu (zlane punkty w zewnętrznym narożniku): fizyka daje dla nich błędne normalne.
    faces = [f for f in faces if (verts[f[1]] - verts[f[0]]).cross(verts[f[2]] - verts[f[0]]).length > 1e-4]
    collider("col_schody", verts, faces, True)

    # Nad górą drugiego biegu połać schodzi nisko: cienka, skośnie zaczęta ścianka odsuwa kapsułę od tylnej
    # ściany o 10 cm (przejście dalej ma co najmniej 0,8 m), żeby głowa nie klinowała się o dach.
    gx0, gx1, gy = piv.x + 0.2, piv.x + end + 0.76, y1 - 0.1
    plan = [(gx0, y1), (gx0 + 0.3, gy), (gx1, gy), (gx1, y1)]
    za, zb = st["loft_z"] - 0.3, st["loft_z"] + 1.3
    collider("col_skos", [Vector((x, y, z)) for z in (za, zb) for x, y in plan],
             [(0, 1, 2, 3), (7, 6, 5, 4), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)])
    # Ścianka wewnętrzna stoi 7 cm w głąb schodów (kapsuła nie zbliża się do słupa, gdzie zabiegi są najstromsze);
    # do ściany chaty zostaje 0,8 m. Jedna łamana z zaokrąglonym narożnikiem i skośnym początkiem: nie ma
    # wystających końcówek, o które kapsuła haczyła.
    px = piv.x - 0.07
    low, mid = floor + 0.9, h(run1) + 0.9
    line = [(piv.x, st["start_y"] - lead, low), (px, st["start_y"] - lead + 0.25, low),
            (px, piv.y - 0.1, mid), (px + 0.03, piv.y - 0.03, mid), (px + 0.1, piv.y, mid),
            (piv.x + 0.3, piv.y, h(run1 + arc) + 0.9), (st["top_x"], piv.y, st["loft_z"] + 1.0)]
    k = (piv.x + 0.05, piv.y - 0.12)
    for i in range(len(line) - 1):
        (ax, ay, az), (bx, by, bz) = line[i], line[i + 1]
        v = [Vector((k[0], k[1], floor)), Vector((ax, ay, floor)), Vector((bx, by, floor)),
             Vector((k[0], k[1], max(az, bz))), Vector((ax, ay, az)), Vector((bx, by, bz))]
        collider("col_porecz%d" % (i + 1), v, [(0, 2, 1), (3, 4, 5), (0, 1, 4, 3), (1, 2, 5, 4), (2, 0, 3, 5)])
    # Pod górnym biegiem nie ma przejścia (za nisko, żeby stanąć).
    cbox("col_pod_schodami", (st["top_x"] - 0.06, piv.y, floor), (st["top_x"], y1, st["loft_z"] - 0.35))


def bed(p, z):
    """Posłanie na poddaszu przy przedniej ściance kolankowej: rama, siennik z płótna, koc i poduszka."""
    cx, cy = 1.75, -1.15                                  # głową do ściany szczytowej
    for x in (cx - 0.95, cx + 0.95):
        for y in (cy - 0.4, cy + 0.4):
            top = 0.75 if x > cx else 0.5
            p.box((x, y, z + top / 2), (0.09, 0.09, top), "M_Castle_Beam", jit=0.004)
        p.box((x, cy, z + (0.58 if x > cx else 0.36)), (0.05, 0.74, 0.2), "M_Castle_Oak", jit=0.003)
    for y in (cy - 0.4, cy + 0.4):
        p.box((cx, y, z + 0.26), (1.84, 0.06, 0.14), "M_Castle_Oak", jit=0.003)
    p.box((cx, cy, z + 0.36), (1.82, 0.74, 0.14), "M_Castle_Linen", jit=0.012)
    p.box((cx - 0.3, cy, z + 0.455), (1.24, 0.8, 0.07), "M_Castle_Cloth_Red", jit=0.014)
    p.box((cx + 0.66, cy, z + 0.48), (0.34, 0.6, 0.11), "M_Castle_Linen", jit=0.018)
    cbox("col_lozko", (cx - 1.0, cy - 0.45, z), (cx + 1.0, cy + 0.45, z + 0.52))


def loft(p, dims, st):
    (ix0, iy0), (ix1, iy1) = dims["inner"]
    floor, z = dims["floor_z"], st["loft_z"]
    top_x = st["top_x"]
    (hx0, hy0, _), (hx1, hy1, _) = dims["hearth"]
    cut = (hx0 + 0.06, hy0 - 0.02, hx1 - 0.06)
    # Deski wzdłuż X; przy kominie przerwane.
    y = iy0
    while y < iy1 - 0.01:
        w = min(0.22, iy1 - y)
        spans = [(top_x, ix1)] if y + w <= cut[1] else [(top_x, cut[0]), (cut[2], ix1)]
        for a, b in spans:
            p.box(((a + b) / 2, y + w / 2, z - 0.035), (b - a, w - 0.008, 0.07), "M_Castle_Planks", jit=0.002)
        y += 0.22
    # Ślepy pułap tuż pod deskami: bez niego światło paleniska przebijało szparami jako cienkie linie.
    for a_x, b_x, b_y in ((top_x, cut[0], iy1), (cut[0], cut[2], cut[1]), (cut[2], ix1 + 0.03, iy1)):
        p.box(((a_x + b_x) / 2, (iy0 - 0.03 + b_y) / 2, z - 0.068), (b_x - a_x, b_y - iy0 + 0.03, 0.096),
              "M_Castle_Beam", jit=0.0)
    x = top_x + 0.06
    while x < ix1 - 0.03:
        end = cut[1] if cut[0] - 0.06 < x < cut[2] + 0.06 else iy1
        p.box((x, (iy0 + end) / 2, z - 0.13), (0.1, end - iy0, 0.12), "M_Castle_Beam", jit=0.004)
        x += 0.78
    cbox("col_poddasze1", (top_x, iy0, z - 0.12), (cut[0], iy1, z))
    cbox("col_poddasze2", (cut[0], iy0, z - 0.12), (cut[2], cut[1], z))
    cbox("col_poddasze3", (cut[2], iy0, z - 0.12), (ix1, iy1, z))
    # Balustrada na brzegu, od ściany frontowej do schodów.
    end = st["pivot"].y
    n = 5
    for k in range(n + 1):
        y = iy0 + 0.05 + (end - iy0 - 0.05) * k / n
        p.box((top_x + 0.05, y, z + 0.5), (0.08, 0.08, 1.0), "M_Castle_Beam", jit=0.003)
    for hh, t in ((0.98, 0.08), (0.55, 0.05)):
        p.beam((top_x + 0.05, iy0 + 0.02, z + hh), (top_x + 0.05, end, z + hh), 0.07, t, "M_Castle_Oak")
    cbox("col_balustrada", (top_x, iy0, z), (top_x + 0.09, end - 0.01, z + 1.05))
    # Niskie boki: ścianki kolankowe tam, gdzie pod połacią nie da się już stanąć (za nimi schowek pod okapem).
    for y, a in ((-KNEE_FRONT_M, top_x + 0.09), (KNEE_BACK_M, top_x + 0.75)):
        x = a
        while x < ix1 - 0.02:
            w = min(0.24, ix1 - x)
            p.box((x + w / 2, y, z + 0.45), (w - 0.008, 0.04, 0.9), "M_Castle_Planks", jit=0.003)
            x += 0.24
        p.box(((a + ix1) / 2, y, z + 0.93), (ix1 - a, 0.09, 0.07), "M_Castle_Beam", jit=0.003)
        for x in (a + 0.045, ix1 - 0.05):
            p.box((x, y, z + 0.47), (0.09, 0.09, 0.94), "M_Castle_Beam", jit=0.003)
        # niewidzialnie aż pod dach: nie da się wskoczyć za ściankę i utknąć
        cbox("col_kolanko_%s" % ("przod" if y < 0 else "tyl"), (a, y - 0.03, z), (ix1, y + 0.03, z + 2.0))
    bed(p, z)
    # Słup podpierający brzeg poddasza.
    p.box((top_x + 0.07, (iy0 + end) / 2, (floor + z) / 2 - 0.07), (0.13, 0.13, z - floor - 0.14), "M_Castle_Beam", jit=0.004)
    cbox("col_slup", (top_x, (iy0 + end) / 2 - 0.07, floor), (top_x + 0.14, (iy0 + end) / 2 + 0.07, z - 0.12))


def wall_lining(p, dims):
    """Deski od środka: siatka ścian jest jednostronna (od wewnątrz i przez szpary między balami byłoby widać świat)."""
    (ix0, iy0), (ix1, iy1) = dims["inner"]
    d0, d1 = dims["door"]
    z0, z1 = dims["floor_z"] - 0.05, dims["outer"][1][2] + 0.02
    top = dims["door_top"]
    t = 0.035

    def wall(a0, a1, at, along_x, z_from=z0):
        n = max(1, int(round((a1 - a0) / 0.24)))
        w = (a1 - a0) / n
        for k in range(n):
            c = a0 + (k + 0.5) * w
            pos = (c, at, (z_from + z1) / 2) if along_x else (at, c, (z_from + z1) / 2)
            size = (w - 0.006, t, z1 - z_from) if along_x else (t, w - 0.006, z1 - z_from)
            p.box(pos, size, "M_Castle_Planks", jit=0.002)
        # ciągłe tło za deskami, żeby szpary między nimi nie prześwitywały
        pos = ((a0 + a1) / 2, at, (z_from + z1) / 2) if along_x else (at, (a0 + a1) / 2, (z_from + z1) / 2)
        back = -0.012 if at < 0 else 0.012
        pos = (pos[0], pos[1] + back, pos[2]) if along_x else (pos[0] + back, pos[1], pos[2])
        p.box(pos, (a1 - a0, 0.008, z1 - z_from) if along_x else (0.008, a1 - a0, z1 - z_from), "M_Castle_Beam")
    wall(ix0, ix1, iy1 - t / 2, True)
    wall(iy0, iy1, ix0 + t / 2, False)
    wall(iy0, iy1, ix1 - t / 2, False)
    wall(ix0, d0, iy0 + t / 2, True)
    wall(d1, ix1, iy0 + t / 2, True)
    wall(d0, d1, iy0 + t / 2, True, top)
    # Podłoga: czworokąt z pliku jest odwrócony (od góry niewidoczny), więc na nim leży płyta z desek kamiennych.
    p.box(((ix0 + ix1) / 2, (iy0 + iy1) / 2, dims["floor_z"] - 0.05), (ix1 - ix0, iy1 - iy0, 0.1), "M_Castle_Flagstone")
    # Pachy łuku nad skrzydłem (otwór w ścianie jest wyższy w narożnikach niż drzwi).
    w, h = d1 - d0 - 0.02, dims["door_top"] - dims["threshold_z"] - 0.02
    base, y_out = dims["threshold_z"] + 0.008, -2.22 - 0.047
    for k in range(10):
        a, b = w * k / 10, w * (k + 1) / 10
        za, zb = [base + arch_top(x, w, h) - 0.02 for x in (a, b)]
        xa, xb = d0 + 0.008 + a - (0.03 if k == 0 else 0.0), d0 + 0.008 + b + (0.03 if k == 9 else 0.0)
        p.prism([(xa, y_out, za), (xb, y_out, zb), (xb, y_out, top + 0.05), (xa, y_out, top + 0.05)], (0, 0.022, 0), "M_Castle_Beam")
    # Ościeża: od lica bali do desek.
    out = dims["outer"][0][1]
    for x in (d0 - 0.035, d1 + 0.035):
        p.box((x, (out + 0.04 + iy0) / 2, (z0 + top) / 2), (0.07, iy0 - out - 0.02, top - z0), "M_Castle_Beam", jit=0.002)


def chinking(p, dims):
    """Uszczelnienie styków bali gliną i narożniki: z zewnątrz i od środka nie ma prześwitów."""
    (ox0, oy0, _), (ox1, oy1, wall_top) = dims["outer"]
    d0, d1 = dims["door"]
    m = "M_Castle_Plaster"
    for z in (0.6, 1.19, 1.8, 2.39, 2.99, wall_top - 0.04):
        for x in (ox0 + 0.045, ox1 - 0.045):
            p.box((x, (oy0 + oy1) / 2, z), (0.03, oy1 - oy0 - 0.12, 0.075), m, jit=0.004)
        p.box(((ox0 + ox1) / 2, oy1 - 0.02, z), (ox1 - ox0 - 0.12, 0.03, 0.075), m, jit=0.004)
        spans = [(ox0 + 0.06, ox1 - 0.06)] if z > dims["door_top"] + 0.05 else [(ox0 + 0.06, d0 - 0.07), (d1 + 0.07, ox1 - 0.06)]
        for a, b in spans:
            p.box(((a + b) / 2, oy0 + 0.02, z), (b - a, 0.03, 0.075), m, jit=0.004)
    for x in (ox0 + 0.11, ox1 - 0.11):
        for y in (oy0 + 0.09, oy1 - 0.09):
            p.box((x, y, (PLINTH_M + wall_top) / 2), (0.11, 0.11, wall_top - PLINTH_M), "M_Castle_Beam", jit=0.004)


def house_colliders(dims, tree):
    (ox0, oy0, _), (ox1, oy1, wall_top) = dims["outer"]
    (ix0, iy0), (ix1, iy1) = dims["inner"]
    floor, thresh = dims["floor_z"], dims["threshold_z"]
    d0, d1 = dims["door"]
    low = -1.2
    cbox("col_podloga", (ix0, iy0, low), (ix1, iy1, floor))
    # Ściany: od lica bali do środka, grubsze niż siatka, żeby kapsuła nie przeszła.
    cbox("col_sciana_w", (ox0 + 0.05, oy0, low), (ix0, oy1, wall_top))
    cbox("col_sciana_e", (ix1, oy0, low), (ox1 - 0.05, oy1, wall_top))
    cbox("col_sciana_n", (ox0, iy1, low), (ox1, oy1 - 0.02, wall_top))
    cbox("col_front_l", (ox0, oy0 + 0.02, low), (d0, iy0, wall_top))
    cbox("col_front_p", (d1, oy0 + 0.02, low), (ox1, iy0, wall_top))
    cbox("col_nadproze", (d0, oy0 + 0.02, dims["door_top"]), (d1, iy0, wall_top))
    (hx0, hy0, _), (hx1, hy1, hz) = dims["hearth"]
    cbox("col_palenisko", (hx0, hy0, floor), (hx1, hy1, hz))
    # Próg: płasko na progu, do środka i na zewnątrz łagodne pochylnie (gracz sam wchodzi tylko na ok. 10 cm).
    step_y = dims["step"][0][1]
    w0, w1 = d0 + 0.01, d1 - 0.01

    def ramp(name, ya, za, yb, zb):
        v = [Vector((w0, ya, za)), Vector((w1, ya, za)), Vector((w1, yb, zb)), Vector((w0, yb, zb))]
        v += [Vector((q.x, q.y, low)) for q in v]
        collider(name, v, [(0, 1, 2, 3), (4, 7, 6, 5), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)])
    ramp("col_prog", step_y, thresh, iy0 + 0.02, thresh)
    ramp("col_prog_wew", iy0 + 0.02, thresh, iy0 + 0.35, floor)
    ramp("col_prog_zew", step_y - 1.15, -0.5, step_y, thresh)
    # Dach: cienkie płyty pod połaciami (kamera i kapsuła na poddaszu nie wychodzą przez strzechę).
    n, m = 8, 10
    verts, faces = [], []
    for i in range(n + 1):
        x = ix0 + (ix1 - ix0) * i / n
        for j in range(m + 1):
            y = oy0 + 0.1 + (oy1 - oy0 - 0.2) * j / m
            z = roof_height(tree, x, y, wall_top - 0.4) or wall_top
            verts.append(Vector((x, y, z - 0.07)))
    for i in range(n):
        for j in range(m):
            a = i * (m + 1) + j
            faces += [(a, a + 1, a + m + 2), (a, a + m + 2, a + m + 1)]
    collider("col_dach", verts, faces, True)


def extra_details(p, tree, dims, st):
    """Fundament schodzący pod grunt (dom stoi na lekkim stoku bez zmiany terenu), krokwie i ramy drzwi."""
    (ox0, oy0, _), (ox1, oy1, wall_top) = dims["outer"]
    (ix0, iy0), (ix1, iy1) = dims["inner"]
    for cx, cy, sx, sy in (((ox0 + ox1) / 2, oy1 - 0.11, ox1 - ox0 - 0.1, 0.16), ((ox0 + ox1) / 2, oy0 + 0.11, ox1 - ox0 - 0.1, 0.16),
                           (ox0 + 0.11, (oy0 + oy1) / 2, 0.16, oy1 - oy0 - 0.3), (ox1 - 0.11, (oy0 + oy1) / 2, 0.16, oy1 - oy0 - 0.3)):
        p.box((cx, cy, -0.6), (sx, sy, 1.2), "M_Foundation", jit=0.008)
    # Stopień przed progiem w dół, pod grunt.
    (sx0, sy0, _), (sx1, sy1, _) = dims["step"]
    p.box(((sx0 + sx1) / 2, (sy0 + sy1) / 2 + 0.01, -0.55), (sx1 - sx0 - 0.02, sy1 - sy0 - 0.04, 1.1), "M_Foundation", jit=0.006)
    # Drugi, niższy stopień: grunt przed drzwiami bywa do ok. 25 cm poniżej początku domu.
    p.box(((sx0 + sx1) / 2, sy0 - 0.14, -0.59), (sx1 - sx0 + 0.1, 0.32, 1.16), "M_Foundation", jit=0.006)
    for x in (ix0 + 0.3, -1.75, 0.3, ix1 - 0.3):
        ys = [iy0 + 0.02 + (iy1 - iy0 - 0.04) * k / 12 for k in range(13)]
        zs = [(roof_height(tree, x, y, wall_top - 0.4) or wall_top) - 0.12 for y in ys]
        (hx0, hy0, _), (hx1, _, _) = dims["hearth"]
        for k in range(12):
            if hx0 - 0.1 < x < hx1 + 0.1 and ys[k + 1] > hy0:
                continue
            p.beam((x, ys[k], zs[k]), (x, ys[k + 1], zs[k + 1]), 0.09, 0.11, "M_Castle_Beam")


def ridge_and_lantern(p, tree, dims):
    (ix0, _), (ix1, _) = dims["inner"]
    z = min(roof_height(tree, x, 0.0, 3.3) or 6.0 for x in (ix0 + 0.1, 0.0, ix1 - 0.1))
    p.box(((ix0 + ix1) / 2, 0.0, z - 0.3), (ix1 - ix0, 0.14, 0.16), "M_Castle_Beam", jit=0.004)
    y = dims["outer"][0][1]
    x = dims["door"][0] - 0.42
    p.box((x, y + 0.01, 2.2), (0.09, 0.05, 0.32), "M_Castle_Iron")
    p.beam((x, y, 2.3), (x, y - 0.24, 2.3), 0.035, 0.035, "M_Castle_Iron")
    p.beam((x, y, 2.1), (x, y - 0.2, 2.29), 0.022, 0.022, "M_Castle_Iron")


def arch_top(x, w, h):
    """Wysokość łuku skrzydła o szerokości w i wysokości h w punkcie x od zawiasu."""
    spring = h - 0.34
    t = abs(x / w - 0.5) * 2.0
    return spring + (h - spring) * math.sqrt(max(0.0, 1.0 - t ** 2.2))


def door_leaf(dims):
    """Skrzydło z łukiem: zawias w x = 0, deski w stronę +X, zewnętrzna strona -Y, dół na z = 0."""
    d0, d1 = dims["door"]
    w = d1 - d0 - 0.02
    h = dims["door_top"] - dims["threshold_z"] - 0.02
    spring = h - 0.34
    p = Part()

    def top(x):
        return arch_top(x, w, h)
    n = 6
    for k in range(n):
        a, b = w * k / n + 0.004, w * (k + 1) / n - 0.004
        p.prism([(a, -0.025, 0.01), (b, -0.025, 0.01), (b, -0.025, top(b)), ((a + b) / 2, -0.025, top((a + b) / 2)), (a, -0.025, top(a))],
                (0, 0.05, 0), "M_Door_Oak")
    for z in (0.32, spring - 0.12):
        for y in (-0.033, 0.033):
            p.box((w * 0.42, y, z), (w * 0.8, 0.012, 0.07), "M_Castle_Iron")
        for k in range(5):
            p.box((w * (0.1 + 0.16 * k), -0.043, z), (0.022, 0.012, 0.022), "M_Castle_Iron")
    for y in (-0.055, 0.055):
        p.cone((w - 0.13, y, 1.02), (w - 0.13, y * 0.7, 1.02), 0.02, 0.02, 6, "M_Castle_Iron")
        ring = [Vector((w - 0.13 + 0.055 * math.sin(i * math.tau / 10), y, 0.97 + 0.055 * math.cos(i * math.tau / 10))) for i in range(11)]
        for i in range(10):
            p.beam(ring[i], ring[i + 1], 0.012, 0.012, "M_Castle_Iron")
    return p, w, h


def gltf(path):
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", export_yup=True, export_apply=True, export_normals=True,
                              export_lights=False, export_cameras=False)


def loft_clearance(tree, dims, st):
    """Prześwit nad ewentualnym poddaszem (podłoga na STEP_RISE_M) do spodu deskowania, mierzony w połowie
    długości części z poddaszem: największa wysokość i szerokość pasa, w którym da się stać (co najmniej 1,9 m)."""
    (ix0, iy0), (ix1, iy1) = dims["inner"]
    z, x = st["loft_z"], (st["top_x"] + ix1) / 2
    heights, ys = [], []
    y = iy0 + 0.05
    while y < iy1 - 0.05:
        h = (roof_height(tree, x, y, z - 0.3) or z) - 0.06 - z
        heights.append(h)
        if h >= 1.9:
            ys.append(y)
        y += 0.05
    return {"floor_above_floor": STEP_RISE_M, "max_clear": round(max(heights), 2), "min_clear": round(min(heights), 2),
            "width_over_1_9": round(max(ys) - min(ys), 2) if ys else 0.0}


def main():
    walls, roof, main_c, step, floor, hearth, inner, dims = read_source()
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o, do_unlink=True)
    for m in list(bpy.data.materials):
        bpy.data.materials.remove(m)
    os.makedirs(OUT, exist_ok=True)
    walls.faces.ensure_lookup_table()
    group = {}
    for f in main_c[1]:
        group[f] = "M_Foundation" if max(v.co.z for v in f.verts) <= PLINTH_M + 0.03 else LOGS
    for c in inner:
        for f in c[1]:
            group[f] = "M_Castle_Planks"
    for f in floor[1]:
        group[f] = "M_Castle_Flagstone"
    for f in step[1]:
        group[f] = "M_Foundation"
    for f in hearth[1]:
        group[f] = "M_Wall_Fieldstone"
    # Płaski spód dachu (zamknięty strych w pliku) wypada tylko w wersji dla gry; z zewnątrz dach bez zmian,
    # a od środka i pod okapami zamyka go deskowanie (lining).
    bmesh.ops.delete(roof, geom=[f for f in roof.faces if abs(f.normal.z) > 0.9 and f.calc_center_median().z < 3.8],
                     context="FACES")
    roof.normal_update()
    rcomps = components(roof)
    cap = [c for c in rcomps if bounds(c[0])[1].z > 5.0 and bounds(c[0])[1].x - bounds(c[0])[0].x < 1.5]
    shell_parts = [c for c in rcomps if c not in cap]
    shell = ([v for c in shell_parts for v in c[0]], [f for c in shell_parts for f in c[1]])
    rmat = {}
    for c in rcomps:
        for f in c[1]:
            rmat[f] = "M_Wall_Fieldstone" if c in cap else "M_Roof_Thatch"
    dims["chimney_top"] = max(bounds(c[0])[1].z for c in cap) if cap else 0.0
    if cap:
        lo, hi = bounds(cap[0][0])
        dims["chimney"] = [(lo.x + hi.x) / 2, (lo.y + hi.y) / 2, hi.z]
    tree = BVHTree.FromPolygons([v.co.copy() for v in shell[0]], [[shell[0].index(v) for v in f.verts] for f in shell[1]])
    under = lining(shell, dims)
    dims["ridge_z"] = max(v.co.z for v in shell[0])
    st = stair_layout(dims)
    # Siatka ścian ma też płaską „pokrywę” na wierzchu bali (widać ją dopiero z poddasza): wypada tylko w grze.
    lid = [f for f in walls.faces if f.normal.z > 0.9 and f.calc_center_median().z > dims["outer"][1][2] - 0.1
           and f.calc_area() > 0.5]
    print("[chata] pokrywa ścian: %d ścian, %.1f m2" % (len(lid), sum(f.calc_area() for f in lid)))
    for f in lid:
        del group[f]
    bmesh.ops.delete(walls, geom=lid, context="FACES")
    mats = paint(walls, lambda f: group[f])
    publish("Sciany", walls, mats)
    mats = paint(roof, lambda f: rmat[f])
    publish("Dach", roof, mats)
    publish("Deskowanie", under, paint(under, lambda f: "M_Castle_Planks"))
    p = Part()
    gables(p, tree, dims)
    p.obj("Szczyty", 0.0)
    p = Part()
    wall_lining(p, dims)
    p.obj("Boazeria", 0.0)
    p = Part()
    extra_details(p, tree, dims, st)
    ridge_and_lantern(p, tree, dims)
    p.obj("Fundament_krokwie", 0.012)
    p = Part()
    stairs(p, dims, st)
    p.obj("Schody", 0.012)
    p = Part()
    loft(p, dims, st)
    p.obj("Poddasze", 0.01)
    stair_colliders(dims, st)
    p = Part()
    chinking(p, dims)
    p.obj("Mszenie", 0.0)
    dims["loft"] = loft_clearance(tree, dims, st)
    house_colliders(dims, tree)
    gltf(os.path.join(OUT, "woodcutter_hut.glb"))
    tris = sum(len(o.evaluated_get(bpy.context.evaluated_depsgraph_get()).data.loop_triangles) or len(o.data.polygons)
               for o in bpy.data.objects if o.type == "MESH" and "col" not in o.name)
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o, do_unlink=True)
    leaf, w, h = door_leaf(dims)
    leaf.obj("Drzwi", 0.006)
    gltf(os.path.join(OUT, "woodcutter_door.glb"))
    dims["door_leaf"] = [w, h]
    dims["stair"] = {"rise": st["rise"], "going": GOING, "width": STAIR_W, "pivot": [st["pivot"].x, st["pivot"].y],
                     "start_y": st["start_y"], "top_x": st["top_x"], "loft_z": st["loft_z"], "wall_x": st["wall_x"], "wall_y": st["wall_y"]}
    with open(DATA, "w", encoding="utf-8") as f:
        json.dump(dims, f, ensure_ascii=False, indent=1)
    print("[chata] skala %.4f  obrys %s  drzwi %s góra %.2f  podłoga %.3f  kalenica %.2f  trójkątów %d" % (
        dims["scale"], dims["outer"], dims["door"], dims["door_top"], dims["floor_z"], dims["ridge_z"], tris))


main()
