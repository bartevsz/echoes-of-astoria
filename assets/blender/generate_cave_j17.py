"""Generator jaskini J-17 („Przy Przystani Rzecznej”) dla Echoes of Astoria.

Uruchamianie:  blender -b --python assets/blender/generate_cave_j17.py

Jaskinia powstaje z pola odległości (SDF) liczonego w numpy i zamienianego na siatkę przez OpenVDB
(convertToPolygons), a potem dopracowana w Blenderze (wygładzanie, kolory wierzchołków: mokrość, mech, AO).
Układ (lokalnie, metry; +Z w głąb jaskini, +Y w górę, początek = wylot na gruncie J-17):
  * wylot w skalnym masywie (wzgórze ~8 m nad terenem, przykrywa dziurę w Terrain3D),
  * tunel wejściowy ~31 m opadający o ~7,9 m (≈ 14°), szerokość dna ≥ 3 m, wysokość ≥ 4,3 m,
  * komora główna ~25 × 23 m, sklepienie do ~7 m, podziemne oczko wody,
  * boczny korytarz ~13 m do komory końcowej (legowisko) ~15 × 14 m.
Wnętrze w całości leży pod terenem (min. 0,6 m skały pod powierzchnią Terrain3D); dziury w terenie
są potrzebne tylko w wylocie (lista komórek w cave_j17_layout.json).

Wyjście:
  assets/models/caves/cave_j17.glb          — siatki: CaveInterior, CaveMouth, CaveExterior, Stalactites,
                                               Stalagmites, RubbleSmall, RubbleLarge, LairNest, Campfire, Embers
  assets/models/caves/cave_j17_layout.json  — ramka (początek, osie), siatka dna/stropu, dziury Terrain3D,
                                               podłoże dla WorldSFX, światła, kryształy, punkty testowe.
"""

import json
import math
import os
import sys

import numpy as np

try:
    import bpy
    import bmesh
except ImportError:  # pozwala policzyć samo pole bez Blendera (diagnostyka)
    bpy = None

import openvdb as vdb

PROJECT_DIR = "/home/bartevsz/echoes-of-astoria"
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "models", "caves")
os.makedirs(OUT_DIR, exist_ok=True)
GLB_PATH = os.path.join(OUT_DIR, "cave_j17.glb")
LAYOUT_PATH = os.path.join(OUT_DIR, "cave_j17_layout.json")

SEED = 1717
RNG = np.random.default_rng(SEED)

# --- teren (zgodnie z scripts/world/terrain_data.gd) -------------------------------------------
META = json.load(open(os.path.join(PROJECT_DIR, "data/terrain/terra_incognita_meta.json")))
HW, HD = META["resolution"]
SX, SZ = float(META["world_size_x"]), float(META["world_size_z"])
HMIN, HMAX = float(META["height_min_m"]), float(META["height_max_m"])
_raw = np.fromfile(os.path.join(PROJECT_DIR, "data/terrain/terra_incognita_height.r16"), dtype="<u2", count=HW * HD)
HEIGHTS = (HMIN + _raw.astype(np.float64) / 65535.0 * (HMAX - HMIN)).reshape(HD, HW)
POI = json.load(open(os.path.join(PROJECT_DIR, "data/terrain/poi.json")))
MAP_PX = POI.get("map_size_px", [1309, 736])
LOC = next(l for l in json.load(open(os.path.join(PROJECT_DIR, "data/terrain/locations.json")))["locations"] if l["code"] == "J-17")


def _bilinear(fx, fz):
    x0 = np.floor(fx).astype(np.int64)
    z0 = np.floor(fz).astype(np.int64)
    tx = fx - x0
    tz = fz - z0

    def hp(x, z):
        return HEIGHTS[np.clip(z, 0, HD - 1), np.clip(x, 0, HW - 1)]

    return (hp(x0, z0) * (1 - tx) + hp(x0 + 1, z0) * tx) * (1 - tz) + (hp(x0, z0 + 1) * (1 - tx) + hp(x0 + 1, z0 + 1) * tx) * tz


def height_world(wx, wz):
    """Dwuliniowa wysokość jak TerrainData.height_at_world (wektorowo) — tylko do kotwicy lokacji."""
    return _bilinear((np.asarray(wx) / SX + 0.5) * (HW - 1), (np.asarray(wz) / SZ + 0.5) * (HD - 1))


# Terrain3D ma jednakowy odstęp wierzchołków (SX / (HW - 1)) w obu osiach i początek w (-SX/2, -SZ/2),
# więc w osi Z rysowany teren jest przesunięty względem TerrainData (do ~2,4 m). Powierzchnię i dziury
# liczymy tak, jak widzi je Terrain3D (render i kolizja).
T3D_SPACING = SX / (HW - 1)


def t3d_px(wx, wz):
    return (np.asarray(wx) + SX * 0.5) / T3D_SPACING, (np.asarray(wz) + SZ * 0.5) / T3D_SPACING


def t3d_height(wx, wz):
    fx, fz = t3d_px(wx, wz)
    return _bilinear(fx, fz)


# Ramka lokalna: początek = pozycja lokacji (TerrainData.location_world_position), +Z = w głąb (przeciwnie do wylotu).
OX = (LOC["px"][0] / MAP_PX[0] - 0.5) * SX
OZ = (LOC["px"][1] / MAP_PX[1] - 0.5) * SZ
OY = max(float(height_world(OX, OZ)), 0.5)
_A = math.radians(float(LOC["facing_deg"]))
BZ = np.array([-math.cos(_A), 0.0, -math.sin(_A)])  # w głąb jaskini
BX = np.array([BZ[2], 0.0, -BZ[0]])  # Y × Z (prawoskrętnie)


def local_to_world(X, Z):
    return OX + X * BX[0] + Z * BZ[0], OZ + X * BX[2] + Z * BZ[2]


def world_to_local(wx, wz):
    dx, dz = np.asarray(wx) - OX, np.asarray(wz) - OZ
    return dx * BX[0] + dz * BX[2], dx * BZ[0] + dz * BZ[2]


def terrain_local(X, Z):
    wx, wz = local_to_world(X, Z)
    return t3d_height(wx, wz) - OY


# --- szum wartości 3D (numpy) -------------------------------------------------------------------
_PERM = np.concatenate([RNG.permutation(256)] * 2).astype(np.int64)


def _vnoise(x, y, z):
    xi, yi, zi = np.floor(x).astype(np.int64), np.floor(y).astype(np.int64), np.floor(z).astype(np.int64)
    xf, yf, zf = x - xi, y - yi, z - zi
    u, v, w = xf * xf * (3 - 2 * xf), yf * yf * (3 - 2 * yf), zf * zf * (3 - 2 * zf)
    xi &= 255
    yi &= 255
    zi &= 255

    def h(a, b, c):
        return _PERM[_PERM[_PERM[a] + b] + c] / 255.0

    x1, y1, z1 = (xi + 1) & 255, (yi + 1) & 255, (zi + 1) & 255
    c000, c100 = h(xi, yi, zi), h(x1, yi, zi)
    c010, c110 = h(xi, y1, zi), h(x1, y1, zi)
    c001, c101 = h(xi, yi, z1), h(x1, yi, z1)
    c011, c111 = h(xi, y1, z1), h(x1, y1, z1)
    a0 = c000 + (c100 - c000) * u
    a1 = c010 + (c110 - c010) * u
    a2 = c001 + (c101 - c001) * u
    a3 = c011 + (c111 - c011) * u
    b0 = a0 + (a1 - a0) * v
    b1 = a2 + (a3 - a2) * v
    return (b0 + (b1 - b0) * w) * 2.0 - 1.0


def fbm(x, y, z, freq, octaves=3):
    out = np.zeros_like(x, dtype=np.float32)
    amp, f, norm = 1.0, freq, 0.0
    for o in range(octaves):
        out += (amp * _vnoise(x * f + 17.1 * o, y * f + 3.7 * o, z * f + 9.3 * o)).astype(np.float32)
        norm += amp
        amp *= 0.5
        f *= 2.03
    return out / norm


def smin(a, b, k):
    h = np.clip(0.5 + 0.5 * (b - a) / k, 0.0, 1.0)
    return b + (a - b) * h - k * h * (1.0 - h)


# --- układ jaskini ------------------------------------------------------------------------------
# Tunel: (X, Z, dno lokalne); dno przy wylocie podąża za terenem (None).
TUNNEL = [(0.0, -7.0, None), (0.0, 1.5, 0.0), (-0.5, 8.0, -1.9), (-1.8, 15.0, -4.2), (-3.0, 22.5, -6.3), (-4.2, 29.5, -7.9), (-5.5, 33.5, -7.9)]
TUNNEL_W, TUNNEL_C, TUNNEL_RV = 3.4, 2.0, 3.0
CORRIDOR = [(-15.5, 41.0, -7.9), (-21.0, 38.5, -7.6), (-26.0, 34.5, -7.25), (-29.0, 32.0, -7.0)]
CORR_W, CORR_C, CORR_RV = 3.2, 1.9, 2.8
CHAMBER = dict(c=(-8.0, 42.0), rx=11.5, rz=10.5, floor=-7.9, cy=0.6, rv=6.5)
ALCOVE = dict(c=(-16.0, 50.5), rx=5.0, rz=4.5, floor=-7.9, cy=0.4, rv=4.6)
LAIR = dict(c=(-34.0, 29.5), rx=7.5, rz=7.0, floor=-7.0, cy=0.4, rv=5.2)
POND = dict(c=(-3.0, 46.0), r=4.4, level=-8.45, bottom=-9.6)
DEEP_COVER_M = 0.6  # min. grubość skały pod terenem nad wnętrzem (poza wylotem)
DEEP_FROM_Z = 12.0
# Własna powierzchnia pod gruntem (przed wylotem i w dziurach) leży nieco niżej niż Terrain3D, żeby
# teren (także w dalszych LOD) zawsze ją przykrywał; w wylocie daje to niski skalny próg.
APRON_SINK = 0.2

MASSIF = [
    ((0.5, 1.0, 5.5), (8.0, 6.8, 7.0)),
    ((-6.5, -0.5, 8.0), (5.5, 5.0, 6.5)),
    ((6.0, -1.0, 7.5), (5.0, 4.6, 6.0)),
    ((0.0, 0.5, 13.0), (6.5, 5.5, 6.0)),
    ((-3.0, -1.5, 1.0), (4.0, 3.4, 3.0)),
    ((4.2, -1.8, 1.4), (3.4, 3.0, 2.6)),
]

VOX = 0.33
X0, X1 = -46.0, 13.0
Z0, Z1 = -10.0, 62.0
Y0, Y1 = -11.5, 11.0


def seg_polyline_2d(X, Z, pts):
    """Najbliższy odcinek łamanej (w XZ): zwraca (odległość pozioma, parametr dna)."""
    best_d = np.full(X.shape, 1e9, dtype=np.float64)
    best_floor = np.zeros(X.shape, dtype=np.float64)
    for (ax, az, af), (bx, bz, bf) in zip(pts[:-1], pts[1:]):
        dx, dz = bx - ax, bz - az
        L2 = dx * dx + dz * dz
        t = np.clip(((X - ax) * dx + (Z - az) * dz) / L2, 0.0, 1.0)
        px, pz = ax + t * dx, az + t * dz
        d = np.hypot(X - px, Z - pz)
        if af is None or bf is None:
            fl = terrain_local(X, Z) - APRON_SINK
        else:
            fl = af + (bf - af) * t
        m = d < best_d
        best_d = np.where(m, d, best_d)
        best_floor = np.where(m, fl, best_floor)
    return best_d, best_floor


def floor_field(X, Z):
    """Dno jaskini (lokalne Y) w kolumnie (X, Z) — mieszanie cech wg odległości poziomej."""
    feats = []
    d_t, f_t = seg_polyline_2d(X, Z, TUNNEL)
    # Przy wylocie (Z < 1,5) dno = teren; dalej rampa.
    tl = terrain_local(X, Z) - APRON_SINK
    blend = np.clip((Z - 1.5) / 2.5, 0.0, 1.0)
    f_t = tl * (1 - blend) + f_t * blend
    feats.append((d_t - TUNNEL_W * 0.7, f_t))
    d_c, f_c = seg_polyline_2d(X, Z, CORRIDOR)
    feats.append((d_c - CORR_W * 0.7, f_c))
    for ch in (CHAMBER, ALCOVE, LAIR):
        cx, cz = ch["c"]
        q = np.hypot((X - cx) / ch["rx"], (Z - cz) / ch["rz"])
        feats.append(((q - 1.0) * min(ch["rx"], ch["rz"]), np.full(X.shape, ch["floor"])))
    wsum = np.zeros(X.shape)
    fsum = np.zeros(X.shape)
    for d, f in feats:
        w = np.exp(-np.maximum(d, 0.0) * 1.4)
        wsum += w
        fsum += w * f
    fl = fsum / np.maximum(wsum, 1e-9)
    # Oczko wody: misa w dnie komory.
    pr = np.hypot(X - POND["c"][0], Z - POND["c"][1]) / POND["r"]
    bowl = np.clip(1.0 - pr * pr, 0.0, 1.0)
    bowl = bowl * bowl * (3 - 2 * bowl)
    fl = fl + (POND["bottom"] - CHAMBER["floor"]) * np.where(pr < 1.0, np.sqrt(bowl), 0.0) * 1.0
    # Przy brzegu misy łagodne zejście.
    return fl


def tube_sdf(X, Y, Z, pts, w, c, rv, floor_override=None):
    d, fl = seg_polyline_2d(X, Z, pts)
    if floor_override is not None:
        fl = floor_override
    q = np.sqrt((d / w) ** 2 + ((Y - (fl + c)) / rv) ** 2)
    return (q - 1.0) * min(w, rv)


def blob_sdf(X, Y, Z, ch):
    cx, cz = ch["c"]
    cy = ch["floor"] + ch["cy"]
    q = np.sqrt(((X - cx) / ch["rx"]) ** 2 + ((Y - cy) / ch["rv"]) ** 2 + ((Z - cz) / ch["rz"]) ** 2)
    return (q - 1.0) * min(ch["rx"], ch["rz"], ch["rv"])


def air_shape(X, Y, Z):
    """Bryła powietrza jaskini bez obcięcia dnem (ujemne wewnątrz)."""
    tl2 = terrain_local(X, Z)
    # Tunel przy wylocie: środek przekroju liczony od dna-rampy (przy wylocie od terenu).
    d_t, f_t = seg_polyline_2d(X, Z, TUNNEL)
    blend = np.clip((Z - 1.5) / 2.5, 0.0, 1.0)
    f_t = (tl2 - APRON_SINK) * (1 - blend) + f_t * blend
    s = tube_sdf(X, Y, Z, TUNNEL, TUNNEL_W, TUNNEL_C, TUNNEL_RV, floor_override=f_t)
    s = smin(s, tube_sdf(X, Y, Z, CORRIDOR, CORR_W, CORR_C, CORR_RV), 1.6)
    s = smin(s, blob_sdf(X, Y, Z, CHAMBER), 2.6)
    s = smin(s, blob_sdf(X, Y, Z, ALCOVE), 2.2)
    s = smin(s, blob_sdf(X, Y, Z, LAIR), 2.2)
    return s


def build_fields():
    xs = np.arange(X0, X1 + 1e-6, VOX)
    ys = np.arange(Y0, Y1 + 1e-6, VOX)
    zs = np.arange(Z0, Z1 + 1e-6, VOX)
    X, Y, Z = np.meshgrid(xs, ys, zs, indexing="ij")
    print(f"[cave] siatka {X.shape} = {X.size / 1e6:.2f} M wokseli")
    T = terrain_local(X[:, 0, :], Z[:, 0, :])[:, None, :]
    FL = floor_field(X[:, 0, :], Z[:, 0, :])[:, None, :]
    # Ściany: duże wybrzuszenia (0,1 /m), średnie nierówności, pionowe żłobienia i drobna faktura.
    n_wall = (fbm(X, Y * 0.6, Z, 0.10, 2) * 0.95 + fbm(X, Y * 1.35, Z, 0.24, 3) * 0.5
              + fbm(X * 1.6, Y * 0.25, Z * 1.6, 0.5, 2) * 0.28 + fbm(X, Y, Z, 0.9, 2) * 0.14)
    shape = air_shape(X, Y, Z) + n_wall
    n_floor = fbm(X, np.zeros_like(Y), Z, 0.55, 2) * 0.10
    air = np.maximum(shape, (FL + n_floor) - Y)
    # Wnętrze poza wylotem zawsze pod terenem (min. DEEP_COVER_M skały).
    deep = np.clip((Z - DEEP_FROM_Z + 3.0) / 3.0, 0.0, 1.0)
    cap = Y - (T - DEEP_COVER_M - 0.3)
    air = np.where(deep > 0, np.maximum(air, cap * deep + (1 - deep) * -50.0), air)
    under = Y - (T - APRON_SINK)
    m = None
    for (c, r) in MASSIF:
        rr = np.array(r) * 0.78  # rdzeń; kształt nadają bloki skalne
        q = np.sqrt(((X - c[0]) / rr[0]) ** 2 + ((Y - c[1]) / rr[1]) ** 2 + ((Z - c[2]) / rr[2]) ** 2)
        s = (q - 1.0) * min(rr)
        m = s if m is None else smin(m, s, 1.5)
    # Skalne bloki (obrócone zaokrąglone prostopadłościany) na rdzeniu — płaskie ściany, półki, uskoki.
    brng = np.random.default_rng(SEED + 3)
    for b in range(30):
        ci = MASSIF[b % len(MASSIF)]
        c, r = np.array(ci[0]), np.array(ci[1])
        d = brng.normal(size=3)
        d[1] = abs(d[1]) * 0.8
        d /= np.linalg.norm(d)
        center = c + d * r * brng.uniform(0.5, 0.85)
        half = np.array([brng.uniform(1.4, 3.6), brng.uniform(1.0, 2.6), brng.uniform(1.4, 3.6)]) * (0.75 if b >= 24 else 1.0)
        yaw, pitch, roll = brng.uniform(-math.pi, math.pi), brng.uniform(-0.35, 0.35), brng.uniform(-0.35, 0.35)
        cy, sy, cp, sp_, cr, sr = math.cos(yaw), math.sin(yaw), math.cos(pitch), math.sin(pitch), math.cos(roll), math.sin(roll)
        Ry = np.array([[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]])
        Rx = np.array([[1, 0, 0], [0, cp, -sp_], [0, sp_, cp]])
        Rz = np.array([[cr, -sr, 0], [sr, cr, 0], [0, 0, 1]])
        R = (Ry @ Rx @ Rz).T
        px, py, pz = X - center[0], Y - center[1], Z - center[2]
        lx = R[0, 0] * px + R[0, 1] * py + R[0, 2] * pz
        ly = R[1, 0] * px + R[1, 1] * py + R[1, 2] * pz
        lz = R[2, 0] * px + R[2, 1] * py + R[2, 2] * pz
        qx, qy, qz = np.abs(lx) - half[0], np.abs(ly) - half[1], np.abs(lz) - half[2]
        outside = np.sqrt(np.maximum(qx, 0) ** 2 + np.maximum(qy, 0) ** 2 + np.maximum(qz, 0) ** 2)
        inside = np.minimum(np.maximum(qx, np.maximum(qy, qz)), 0.0)
        m = smin(m, outside + inside - 0.25, 0.45)
    strata = 0.3 * np.sin(Y * 1.7 + fbm(X, Y, Z, 0.25, 1) * 2.0)
    massif = m + fbm(X, Y, Z, 0.17, 3) * 0.45 + fbm(X, Y, Z, 0.75, 2) * 0.18 + strata
    rock = np.minimum(under, massif)
    F = np.maximum(rock, -air)
    return dict(xs=xs, ys=ys, zs=zs, F=F.astype(np.float32), air=air.astype(np.float32), massif=massif.astype(np.float32),
                shape=shape.astype(np.float32), T2=T[:, 0, :], FL2=FL[:, 0, :])


def trilinear(grid, xs, ys, zs, P):
    fx = (P[:, 0] - xs[0]) / VOX
    fy = (P[:, 1] - ys[0]) / VOX
    fz = (P[:, 2] - zs[0]) / VOX
    nx, ny, nz = grid.shape
    x0 = np.clip(np.floor(fx).astype(int), 0, nx - 2)
    y0 = np.clip(np.floor(fy).astype(int), 0, ny - 2)
    z0 = np.clip(np.floor(fz).astype(int), 0, nz - 2)
    tx, ty, tz = np.clip(fx - x0, 0, 1), np.clip(fy - y0, 0, 1), np.clip(fz - z0, 0, 1)
    out = np.zeros(len(P))
    for dx in (0, 1):
        for dy in (0, 1):
            for dz in (0, 1):
                w = (tx if dx else 1 - tx) * (ty if dy else 1 - ty) * (tz if dz else 1 - tz)
                out += w * grid[x0 + dx, y0 + dy, z0 + dz]
    return out


def extract_mesh(fields):
    F = fields["F"]
    g = vdb.FloatGrid(3.0)
    g.copyFromArray(np.clip(F, -3.0, 3.0))
    pts, tris, quads = g.convertToPolygons(isovalue=0.0, adaptivity=0.08)
    pts = np.asarray(pts, dtype=np.float64)
    P = np.stack([X0 + pts[:, 0] * VOX, Y0 + pts[:, 1] * VOX, Z0 + pts[:, 2] * VOX], axis=1)
    faces = [list(t) for t in np.asarray(tris)] + [list(q) for q in np.asarray(quads)]
    print(f"[cave] OpenVDB: {len(P)} wierzch., {len(tris)} trójk., {len(quads)} czworok.")
    return P, faces


def classify_faces(P, faces, fields):
    xs, ys, zs = fields["xs"], fields["ys"], fields["zs"]
    cent = np.array([P[f].mean(axis=0) for f in faces])
    air_c = trilinear(fields["air"], xs, ys, zs, cent)
    massif_c = trilinear(fields["massif"], xs, ys, zs, cent)
    T_c = terrain_local(cent[:, 0], cent[:, 2])
    hole_keep = fields["hole_keep_fn"](cent[:, 0], cent[:, 2])
    on_air = np.abs(air_c) < 0.45
    near_bounds = (cent[:, 0] < X0 + 0.7) | (cent[:, 0] > X1 - 0.7) | (cent[:, 2] < Z0 + 0.7) | (cent[:, 2] > Z1 - 0.7) | (cent[:, 1] < Y0 + 0.7) | (cent[:, 1] > Y1 - 0.7)
    on_terrain = (np.abs(cent[:, 1] - (T_c - APRON_SINK)) < 0.3) & (massif_c > 0.15) & ~on_air
    buried = (cent[:, 1] < T_c - 1.6) & ~on_air
    drop = near_bounds | (on_terrain & ~hole_keep) | buried
    kind = np.where(on_air & (cent[:, 2] > 5.0), 0, np.where(on_air, 1, 2))  # 0 wnętrze, 1 wylot, 2 masyw
    # Ściany tunelu przy wylocie, które wystają ponad teren poza masywem, też są „masywem” (oświetlone słońcem).
    return cent, drop, kind


def check_clearance(fields):
    """Min. szerokość (1 i 2 m nad dnem) i wysokość przejść wzdłuż tunelu i korytarza — wymaganie ≥ 3 m."""
    xs, ys, zs = fields["xs"], fields["ys"], fields["zs"]
    res = {}
    for label, pts, z_from in (("tunel", TUNNEL, 3.0), ("korytarz", CORRIDOR, -1e9)):
        min_w, min_h = 1e9, 1e9
        for (ax, az, _), (bx, bz, _) in zip(pts[:-1], pts[1:]):
            L = math.hypot(bx - ax, bz - az)
            dx, dz = (bx - ax) / L, (bz - az) / L
            nx, nz = -dz, dx
            for t in np.arange(0.0, L, 0.5):
                cx, cz = ax + dx * t, az + dz * t
                if cz < z_from:
                    continue
                fl = float(floor_field(np.array([cx]), np.array([cz]))[0])
                for hh in (1.0, 2.0):
                    w = 0.0
                    for sgn in (-1.0, 1.0):
                        d = 0.0
                        while d < 8.0:
                            q = np.array([[cx + nx * d * sgn, fl + hh, cz + nz * d * sgn]])
                            if trilinear(fields["F"], xs, ys, zs, q)[0] < 0.0:
                                break
                            d += 0.1
                        w += d
                    min_w = min(min_w, w)
                h = 0.1
                while h < 12.0 and trilinear(fields["F"], xs, ys, zs, np.array([[cx, fl + h, cz]]))[0] > 0.0:
                    h += 0.1
                min_h = min(min_h, h)
        res[label] = (min_w, min_h)
        print(f"[cave] {label}: min. szerokość {min_w:.2f} m, min. wysokość {min_h:.2f} m")
    fields["clearance"] = res
    return res


def column_grids(fields):
    """Siatka 1 m: dno (lokalne), strop wnętrza, flagi — do layoutu i decyzji o dziurach."""
    xs, ys, zs = fields["xs"], fields["ys"], fields["zs"]
    F, air = fields["F"], fields["air"]
    gx = np.arange(math.ceil(X0), math.floor(X1) + 1, 1.0)
    gz = np.arange(math.ceil(Z0), math.floor(Z1) + 1, 1.0)
    floor = np.full((len(gx), len(gz)), np.nan)
    ceil = np.full((len(gx), len(gz)), np.nan)
    for i, x in enumerate(gx):
        ix = min(int(round((x - xs[0]) / VOX)), len(xs) - 1)
        for k, z in enumerate(gz):
            iz = min(int(round((z - zs[0]) / VOX)), len(zs) - 1)
            col_air = air[ix, :, iz] < 0.0
            if not col_air.any():
                continue
            j0 = int(np.argmax(col_air))
            # Strop: pierwszy woksel skały nad dnem (albo brak — otwarte niebo).
            solid_above = F[ix, j0:, iz] < 0.0
            if solid_above.any():
                j1 = j0 + int(np.argmax(solid_above))
                ceil[i, k] = ys[j1]
            else:
                ceil[i, k] = 99.0
            floor[i, k] = float(floor_field(np.array([x]), np.array([z]))[0])
    return gx, gz, floor, ceil


def main():
    fields = build_fields()
    check_clearance(fields)
    gx, gz, floor_g, ceil_g = column_grids(fields)
    T_g = terrain_local(*np.meshgrid(gx, gz, indexing="ij"))
    has_air = ~np.isnan(floor_g)
    # Kolumny, w których teren przechodzi przez powietrze jaskini (albo tuż nad stropem) → dziura.
    through = has_air & (T_g > floor_g + APRON_SINK + 0.05) & (T_g < ceil_g + 0.9)
    print(f"[cave] kolumny z powietrzem: {int(has_air.sum())}, teren przecina wnętrze: {int(through.sum())}")

    # Wierzchołki Terrain3D (siatka wysokości 1024 × 575, ~2 m) do wycięcia.
    hole_px = set()
    for i, k in zip(*np.nonzero(through)):
        wx, wz = local_to_world(gx[i], gz[k])
        fx, fz = t3d_px(wx, wz)
        for ddx in (0, 1):
            for ddz in (0, 1):
                hole_px.add((int(math.floor(fx)) + ddx, int(math.floor(fz)) + ddz))
    hole_px = sorted(hole_px)
    hole_world = np.array([(px * T3D_SPACING - SX * 0.5, pz * T3D_SPACING - SZ * 0.5) for px, pz in hole_px]) if hole_px else np.zeros((0, 2))
    print(f"[cave] dziury Terrain3D: {len(hole_px)} wierzchołków")

    def hole_keep_fn(Xl, Zl):
        if len(hole_world) == 0:
            return np.zeros(np.shape(Xl), dtype=bool)
        wx, wz = local_to_world(np.asarray(Xl), np.asarray(Zl))
        keep = np.zeros(np.shape(Xl), dtype=bool)
        for hx, hz in hole_world:
            keep |= (np.abs(wx - hx) < 2.9) & (np.abs(wz - hz) < 2.9)
        return keep

    fields["hole_keep_fn"] = hole_keep_fn

    P, faces = extract_mesh(fields)
    cent, drop, kind = classify_faces(P, faces, fields)
    print(f"[cave] ściany: {len(faces)}, usunięte (teren/zakopane/brzegi): {int(drop.sum())}")

    layout = dict(
        code="J-17",
        origin=[OX, OY, OZ],
        basis_x=BX.tolist(),
        basis_z=BZ.tolist(),
        grid=dict(x0=float(gx[0]), z0=float(gz[0]), step=1.0, nx=len(gx), nz=len(gz),
                  floor=[round(float(v), 3) if not math.isnan(v) else None for v in floor_g.ravel()],
                  ceil=[round(float(v), 3) if not math.isnan(v) else None for v in ceil_g.ravel()]),
        hole_px=[[int(a), int(b)] for a, b in hole_px],
        pond=dict(center=list(POND["c"]), radius=POND["r"], level=POND["level"]),
        clearance={k: dict(width=round(v[0], 2), height=round(v[1], 2)) for k, v in fields["clearance"].items()},
    )

    decor = build_decor(fields, P, faces, cent, drop, kind, floor_g, ceil_g, gx, gz)
    layout.update(decor["layout"])
    layout["sfx"] = sfx_cells(floor_g, gx, gz)
    if bpy is not None:
        build_blender(P, faces, drop, kind, fields, decor)
    with open(LAYOUT_PATH, "w") as fh:
        json.dump(layout, fh, indent=1)
    print(f"[cave] zapisano {LAYOUT_PATH}")


def sfx_cells(floor_g, gx, gz):
    """Piksele mapy kontrolnej (1024 × 575) pod jaskinią: kamień, przy oczku wody — mokro."""
    stone, wet = set(), set()
    for i, k in zip(*np.nonzero(~np.isnan(floor_g))):
        wx, wz = local_to_world(gx[i], gz[k])
        ix = int(round((wx / SX + 0.5) * (HW - 1)))
        iz = int(round((wz / SZ + 0.5) * (HD - 1)))
        if math.hypot(gx[i] - POND["c"][0], gz[k] - POND["c"][1]) < POND["r"] + 1.0:
            wet.add(iz * HW + ix)
        else:
            stone.add(iz * HW + ix)
    stone -= wet
    return dict(stone=sorted(stone), wet=sorted(wet))


def grid_lookup(g, gx, gz, X, Z):
    i = int(round(X - gx[0]))
    k = int(round(Z - gz[0]))
    if 0 <= i < g.shape[0] and 0 <= k < g.shape[1]:
        return g[i, k]
    return float("nan")


def build_decor(fields, P, faces, cent, drop, kind, floor_g, ceil_g, gx, gz):
    """Stalaktyty, stalagmity, gruz, legowisko, ognisko + światła i kryształy (pozycje lokalne)."""
    xs, ys, zs = fields["xs"], fields["ys"], fields["zs"]
    rng = np.random.default_rng(SEED + 5)
    normals = []
    for f in faces:
        a, b, c = P[f[0]], P[f[1]], P[f[2]]
        n = np.cross(b - a, c - a)
        ln = np.linalg.norm(n)
        normals.append(n / ln if ln > 1e-9 else np.array([0, 1.0, 0]))
    normals = np.array(normals)
    interior = (~drop) & (kind == 0)
    ceil_idx = np.nonzero(interior & (normals[:, 1] < -0.55))[0]
    floor_idx = np.nonzero(interior & (normals[:, 1] > 0.82))[0]

    def far_from(p, lst, d):
        return all((p[0] - q[0]) ** 2 + (p[2] - q[2]) ** 2 > d * d for q in lst)

    def in_pond(p, extra=0.6):
        return math.hypot(p[0] - POND["c"][0], p[2] - POND["c"][1]) < POND["r"] + extra

    def wall_dist(p):
        # Odległość do ściany ≈ -shape na wysokości 1 m nad dnem.
        q = np.array([[p[0], p[1] + 1.0, p[2]]])
        return -float(trilinear(fields["shape"], xs, ys, zs, q)[0])

    stalactites = []
    for idx in rng.permutation(ceil_idx):
        p = cent[idx]
        fl = grid_lookup(floor_g, gx, gz, p[0], p[2])
        if math.isnan(fl):
            continue
        clearance = p[1] - fl
        wd = wall_dist(np.array([p[0], fl, p[2]]))
        max_len = clearance - (3.1 if wd > 1.2 else 1.4)
        if max_len < 0.4 or not far_from(p, stalactites, 1.3):
            continue
        in_tunnel = p[2] < 30.0 and p[0] > -9.0
        L = float(min(rng.uniform(0.35, 0.9) if in_tunnel else rng.uniform(0.45, 2.2), max_len))
        stalactites.append((p[0], p[1] + 0.2, p[2], L, float(rng.uniform(0.07, 0.16) + L * 0.06)))
        if len(stalactites) >= 120:
            break

    stalagmites, rubble = [], []
    columns = []
    path_pts = [(t[0], t[1]) for t in TUNNEL] + [(c[0], c[1]) for c in CORRIDOR]

    def on_path(p, r):
        for (ax, az), (bx, bz) in zip(path_pts[:-1], path_pts[1:]):
            dx, dz = bx - ax, bz - az
            t = max(0.0, min(1.0, ((p[0] - ax) * dx + (p[2] - az) * dz) / (dx * dx + dz * dz)))
            if math.hypot(p[0] - (ax + t * dx), p[2] - (az + t * dz)) < r:
                return True
        return False

    for idx in rng.permutation(floor_idx):
        p = cent[idx]
        if in_pond(p) or p[2] < 6.0:
            continue
        wd = wall_dist(p)
        in_tunnel = p[2] < 30.0 and p[0] > -9.0
        if wd < 0.25:
            continue
        if wd < 1.9 and not on_path(p, 1.6) and far_from(p, stalagmites, 1.5) and len(stalagmites) < 48:
            h = float(rng.uniform(0.5, 1.0) if in_tunnel else rng.uniform(0.6, 2.3))
            stalagmites.append((p[0], p[1] - 0.15, p[2], h, float(rng.uniform(0.3, 0.5) + h * 0.2)))
        elif wd < 2.6 and far_from(p, rubble, 0.7) and len(rubble) < 110:
            s = float(rng.uniform(0.14, 0.62) if wd < 1.6 else rng.uniform(0.12, 0.3))
            rubble.append((p[0], p[1] - s * 0.35, p[2], s))
    # Kolumny (stalaktyt + stalagmit) przy ścianach komory głównej.
    for idx in rng.permutation(floor_idx):
        p = cent[idx]
        cx, cz = CHAMBER["c"]
        if math.hypot(p[0] - cx, p[2] - cz) > 11.0 or in_pond(p, 1.5):
            continue
        wd = wall_dist(p)
        cl = grid_lookup(ceil_g, gx, gz, p[0], p[2]) - p[1]
        if 1.0 < wd < 2.4 and 3.0 < cl < 6.5 and far_from(p, columns, 6.0) and not on_path(p, 2.5):
            columns.append((p[0], p[1] - 0.1, p[2], float(cl + 0.4)))
        if len(columns) >= 3:
            break

    lc = LAIR["c"]
    lair = dict(center=(lc[0], LAIR["floor"], lc[1]))
    camp = (-11.5, CHAMBER["floor"], 38.5)
    def snap_to_wall(cx, cz, lo=0.7, hi=1.25, reach=3.0):
        best = None
        for dx in np.linspace(-reach, reach, 13):
            for dz in np.linspace(-reach, reach, 13):
                fl = grid_lookup(floor_g, gx, gz, cx + dx, cz + dz)
                if math.isnan(fl) or in_pond((cx + dx, fl, cz + dz), 0.8):
                    continue
                wd = wall_dist(np.array([cx + dx, fl, cz + dz]))
                if lo < wd < hi:
                    d = dx * dx + dz * dz
                    if best is None or d < best[0]:
                        best = (d, cx + dx, fl, cz + dz)
        return best

    # Pochodnie przy ścianach: tunel (2), wejście do komory, przy wnęce/oczku, korytarz do legowiska.
    torch_t = [(1.6, 10.5), (-4.3, 22.0), (-1.5, 34.0), (-14.5, 49.5), (-27.5, 31.0)]
    torches = []
    for (x, z) in torch_t:
        b = snap_to_wall(x, z)
        if b is not None:
            torches.append([float(b[1]), float(b[2]), float(b[3])])
    crystals = []
    clusters = [(3.2, 0.0, 42.5, "chamber_east"), (-18.5, 0.0, 49.5, "alcove"), (-24.0, 0.0, 39.5, "corridor"), (-39.5, 0.0, 33.0, "lair_west"), (-31.0, 0.0, 23.8, "lair_south"), (1.0, 0.0, 49.5, "pond")]
    for (cx, _, cz, tag) in clusters:
        # Przesuń skupisko do najbliższego miejsca przy ścianie (kolumna z dnem).
        best = None
        for dx in np.linspace(-3, 3, 13):
            for dz in np.linspace(-3, 3, 13):
                fl = grid_lookup(floor_g, gx, gz, cx + dx, cz + dz)
                if math.isnan(fl):
                    continue
                wd = wall_dist(np.array([cx + dx, fl, cz + dz]))
                if 0.5 < wd < 1.3:
                    d = dx * dx + dz * dz
                    if best is None or d < best[0]:
                        best = (d, cx + dx, fl, cz + dz)
        if best is None:
            continue
        _, x, fl, z = best
        items = []
        for _k in range(4):
            ox, oz = rng.uniform(-0.9, 0.9), rng.uniform(-0.9, 0.9)
            fl2 = grid_lookup(floor_g, gx, gz, x + ox, z + oz)
            if math.isnan(fl2):
                fl2 = fl
            items.append([float(x + ox), float(fl2), float(z + oz), float(rng.uniform(0.07, 0.15)), float(rng.uniform(0, math.tau)), float(rng.uniform(-0.35, 0.35))])
        crystals.append(dict(tag=tag, light=[float(x), float(fl + 1.1), float(z)], items=items))

    lights = [
        dict(kind="campfire", pos=[camp[0], camp[1] + 0.9, camp[2]], color=[1.0, 0.55, 0.22], energy=3.2, range=17.0, shadow=True, flicker=0.45),
        dict(kind="brazier", pos=[lc[0] + 2.2, LAIR["floor"] + 1.55, lc[1] - 2.0], color=[1.0, 0.5, 0.2], energy=2.6, range=12.5, shadow=False, flicker=0.4),
    ]
    for t in torches:
        lights.append(dict(kind="torch", pos=[t[0], t[1] + 2.65, t[2]], color=[1.0, 0.56, 0.2], energy=2.4, range=11.0, shadow=False, flicker=0.35))
    for c in crystals:
        lights.append(dict(kind="crystal", pos=c["light"], color=[0.35, 0.65, 1.0], energy=0.9, range=6.5, shadow=False, flicker=0.0))
    # Słaby chłodny poblask nad oczkiem wody (odbicie kryształów).
    lights.append(dict(kind="pond_glow", pos=[POND["c"][0], POND["level"] + 1.6, POND["c"][1]], color=[0.3, 0.55, 0.85], energy=1.1, range=9.0, shadow=False, flicker=0.0))

    probes = [
        dict(name="ProbeTunnel", center=[-2.0, -3.0, 17.0], size=[14.0, 14.0, 34.0]),
        dict(name="ProbeChamber", center=[-8.5, -4.2, 43.0], size=[30.0, 10.5, 28.0]),
        dict(name="ProbeLair", center=[-31.0, -4.6, 31.0], size=[22.0, 8.0, 20.0]),
    ]
    points = dict(
        outside=[0.0, float(terrain_local(0.0, -7.0)), -7.0],
        mouth=[0.0, float(terrain_local(0.0, 0.5)), 0.5],
        tunnel_mid=[-1.8, -4.2, 15.0],
        chamber=[-8.0, CHAMBER["floor"], 40.0],
        lair=[lc[0], LAIR["floor"], lc[1]],
        pond=[POND["c"][0], POND["level"], POND["c"][1]],
    )
    print(f"[cave] stalaktyty {len(stalactites)}, stalagmity {len(stalagmites)}, kolumny {len(columns)}, gruz {len(rubble)}, kryształy {len(crystals)}")
    return dict(stalactites=stalactites, stalagmites=stalagmites, columns=columns, rubble=rubble, camp=camp, lair=lair,
                layout=dict(lights=lights, torches=torches, crystals=crystals, probes=probes, points=points,
                            campfire=list(camp), brazier=[lc[0] + 2.2, LAIR["floor"], lc[1] - 2.0], chest=[lc[0] - 2.6, LAIR["floor"], lc[1] + 3.0],
                            interior_depth=[1.0, 10.0]))


# --- Blender ------------------------------------------------------------------------------------
def to_b(p):
    """Godot (X, Y, Z) → Blender (X, -Z, Y) — eksport glTF z +Y w górę odwraca to przekształcenie."""
    return (float(p[0]), float(-p[2]), float(p[1]))


def new_obj(name, bm, mat_name, recalc=True):
    if recalc:
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    mat = bpy.data.materials.get(mat_name) or bpy.data.materials.new(mat_name)
    me.materials.append(mat)
    for poly in me.polygons:
        poly.use_smooth = True
    if len(me.color_attributes) > 0:
        me.color_attributes.active_color = me.color_attributes[0]
        me.color_attributes.render_color_index = 0
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def shell_object(name, P, faces, sel, fields, mat_name):
    xs, ys, zs = fields["xs"], fields["ys"], fields["zs"]
    used = sorted({v for i in sel for v in faces[i]})
    remap = {v: n for n, v in enumerate(used)}
    bm = bmesh.new()
    verts = [bm.verts.new(to_b(P[v])) for v in used]
    for i in sel:
        f = faces[i]
        try:
            bm.faces.new([verts[remap[v]] for v in f])
        except ValueError:
            pass
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.01)
    bm.normal_update()
    # Kolory wierzchołków: R = mokrość, G = mech, B = AO (zasłonięcie z pola SDF).
    col = bm.loops.layers.color.new("Col")
    vcol = {}
    for v in bm.verts:
        g = np.array([v.co.x, v.co.z, -v.co.y])
        n = np.array([v.normal.x, v.normal.z, -v.normal.y])
        vcol[v.index] = (g, n)
    G = np.array([vcol[i][0] for i in range(len(bm.verts))])
    N = np.array([vcol[i][1] for i in range(len(bm.verts))])
    probe = trilinear(fields["F"], xs, ys, zs, G + N * 1.4)
    ao = np.clip(probe / 1.4, 0.0, 1.0) ** 0.7
    probe2 = trilinear(fields["F"], xs, ys, zs, G + N * 0.45)
    ao2 = np.clip(probe2 / 0.45, 0.0, 1.0)
    ao = np.clip(0.55 * ao + 0.45 * ao2, 0.0, 1.0)
    wet_n = fbm(G[:, 0] * 0.6, G[:, 1] * 0.15, G[:, 2] * 0.6, 1.0, 2)
    pond_d = np.hypot(G[:, 0] - POND["c"][0], G[:, 2] - POND["c"][1])
    wet = np.clip(0.35 + 0.5 * wet_n + np.clip(1.0 - (pond_d - POND["r"]) / 3.0, 0, 1) * 0.6, 0, 1)
    wet = np.where(G[:, 2] < 4.0, wet * 0.4, wet)
    drip = np.clip((fbm(G[:, 0] * 2.2, G[:, 1] * 0.25, G[:, 2] * 2.2, 1.0, 2) - 0.1) * 2.5, 0, 1) * (np.abs(N[:, 1]) < 0.5)
    wet = np.clip(np.maximum(wet, drip), 0, 1)
    T_v = terrain_local(G[:, 0], G[:, 2])
    moss = np.clip(1.0 - (G[:, 2] - 2.0) / 7.0, 0, 1) * np.clip(N[:, 1] * 0.8 + 0.4, 0, 1)
    moss = np.where(G[:, 2] < -3.0, moss * 0.3 + np.clip(N[:, 1], 0, 1) * 0.7, moss)
    moss = np.clip(moss * (0.6 + 0.6 * fbm(G[:, 0], G[:, 1], G[:, 2], 0.5, 2)), 0, 1)
    moss = np.where(np.abs(G[:, 1] - T_v) < 1.2, np.maximum(moss, 0.55), moss)
    for face in bm.faces:
        for loop in face.loops:
            i = loop.vert.index
            loop[col] = (float(wet[i]), float(moss[i]), float(ao[i]), 1.0)
    return new_obj(name, bm, mat_name, recalc=False)


def add_cone(bm, base, length, radius, down, segs, rng, bulge=0.0):
    """Naciek (stalaktyt w dół / stalagmit w górę): szeroka podstawa, falujący profil, zaokrąglony czubek."""
    rings = 7
    sgn = -1.0 if down else 1.0
    ring_verts = []
    phase = rng.uniform(0, math.tau)
    wob = rng.uniform(0, math.tau)
    lean = (rng.uniform(-0.06, 0.06), rng.uniform(-0.06, 0.06))
    for r in range(rings):
        t = r / (rings - 1) * 0.94
        prof = (1.0 - t) ** (0.75 if down else 0.9)
        rad = radius * (0.12 + 0.88 * prof) * (1.0 + bulge * math.sin(t * math.pi * 2.0 + wob) * 0.5)
        y = base[1] + sgn * length * t
        ring = []
        for k in range(segs):
            a = phase + k * math.tau / segs
            jr = rad * (1.0 + 0.16 * math.sin(a * 3.0 + wob + t * 4.0) + rng.uniform(-0.05, 0.05))
            ring.append(bm.verts.new(to_b((base[0] + math.cos(a) * jr + lean[0] * t * length, y, base[2] + math.sin(a) * jr + lean[1] * t * length))))
        ring_verts.append(ring)
    tip = bm.verts.new(to_b((base[0] + lean[0] * length, base[1] + sgn * length, base[2] + lean[1] * length)))
    for r in range(rings - 1):
        a_r, b_r = ring_verts[r], ring_verts[r + 1]
        for k in range(segs):
            k2 = (k + 1) % segs
            bm.faces.new([a_r[k], a_r[k2], b_r[k2], b_r[k]])
    last = ring_verts[-1]
    for k in range(segs):
        bm.faces.new([last[k], last[(k + 1) % segs], tip])
    bm.faces.new(list(reversed(ring_verts[0])))


def add_rock(bm, center, size, rng, squash=0.7):
    ret = bmesh.ops.create_icosphere(bm, subdivisions=1, radius=size)
    for v in ret["verts"]:
        d = v.co.normalized()
        k = 1.0 + rng.uniform(-0.22, 0.22)
        v.co = (d.x * size * k * rng.uniform(0.9, 1.1), d.y * size * k, d.z * size * k * squash)
        v.co.x += center[0]
        v.co.y += -center[2]
        v.co.z += center[1]


def add_log(bm, a, b, radius, segs=6):
    a, b = np.array(a, float), np.array(b, float)
    axis = b - a
    L = np.linalg.norm(axis)
    axis /= L
    up = np.array([0, 1.0, 0]) if abs(axis[1]) < 0.9 else np.array([1.0, 0, 0])
    u = np.cross(axis, up)
    u /= np.linalg.norm(u)
    w = np.cross(axis, u)
    ra, rb = [], []
    for s in range(segs):
        ang = s * math.tau / segs
        off = (u * math.cos(ang) + w * math.sin(ang)) * radius
        ra.append(bm.verts.new(to_b(a + off)))
        rb.append(bm.verts.new(to_b(b + off)))
    for s in range(segs):
        s2 = (s + 1) % segs
        bm.faces.new([ra[s], ra[s2], rb[s2], rb[s]])
    bm.faces.new(list(reversed(ra)))
    bm.faces.new(rb)


def build_blender(P, faces, drop, kind, fields, decor):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    keep = ~drop
    for name, k in (("CaveInterior", 0), ("CaveMouth", 1), ("CaveExterior", 2)):
        sel = list(np.nonzero(keep & (kind == k))[0])
        ob = shell_object(name, P, faces, sel, fields, "cave_rock" if k < 2 else "cave_massif")
        print(f"[cave] {name}: {len(ob.data.polygons)} ścian")
    rng = np.random.default_rng(SEED + 9)

    bm = bmesh.new()
    for (x, y, z, L, r) in decor["stalactites"]:
        add_cone(bm, (x, y, z), L, r, True, 7, rng, bulge=0.15)
    for (x, y, z, h) in decor["columns"]:
        add_cone(bm, (x, y + h + 0.2, z), h * 0.55, 0.75, True, 9, rng, bulge=0.25)
    new_obj("Stalactites", bm, "cave_speleothem")

    bm = bmesh.new()
    for (x, y, z, h, r) in decor["stalagmites"]:
        add_cone(bm, (x, y, z), h, r, False, 7, rng, bulge=0.2)
    for (x, y, z, h) in decor["columns"]:
        add_cone(bm, (x, y, z), h * 0.6, 0.85, False, 9, rng, bulge=0.25)
    new_obj("Stalagmites", bm, "cave_speleothem")

    bm_s, bm_l = bmesh.new(), bmesh.new()
    for (x, y, z, s) in decor["rubble"]:
        add_rock(bm_l if s > 0.4 else bm_s, (x, y, z), s, rng)
    new_obj("RubbleSmall", bm_s, "cave_rubble")
    new_obj("RubbleLarge", bm_l, "cave_rubble")

    # Legowisko: gniazdo z gałęzi i kości wokół środka komory końcowej.
    bm = bmesh.new()
    cx, fy, cz = decor["lair"]["center"]
    for i in range(46):
        ang = rng.uniform(0, math.tau)
        rr = rng.uniform(1.2, 2.6)
        px, pz = cx + math.cos(ang) * rr, cz + math.sin(ang) * rr
        t = ang + math.pi * 0.5 + rng.uniform(-0.5, 0.5)
        half = rng.uniform(0.5, 1.1)
        h = fy + rng.uniform(0.05, 0.35)
        add_log(bm, (px - math.cos(t) * half, h, pz - math.sin(t) * half), (px + math.cos(t) * half, h + rng.uniform(-0.1, 0.15), pz + math.sin(t) * half), rng.uniform(0.03, 0.06), 5)
    new_obj("LairNest", bm, "cave_twigs")
    bm = bmesh.new()
    for i in range(22):
        ang = rng.uniform(0, math.tau)
        rr = rng.uniform(0.3, 3.4)
        px, pz = cx + math.cos(ang) * rr, cz + math.sin(ang) * rr
        t = rng.uniform(0, math.tau)
        half = rng.uniform(0.18, 0.42)
        h = fy + 0.06
        add_log(bm, (px - math.cos(t) * half, h, pz - math.sin(t) * half), (px + math.cos(t) * half, h, pz + math.sin(t) * half), 0.035, 6)
        for sgn in (-1, 1):
            add_rock(bm, (px + sgn * math.cos(t) * half, h + 0.02, pz + sgn * math.sin(t) * half), 0.065, rng, 0.8)
    for i in range(3):
        ang = rng.uniform(0, math.tau)
        add_rock(bm, (cx + math.cos(ang) * 2.0, fy + 0.12, cz + math.sin(ang) * 2.0), 0.16, rng, 0.85)
    new_obj("LairBones", bm, "cave_bone")

    # Ognisko: krąg kamieni, zwęglone polana, żar.
    bm = bmesh.new()
    x, y, z = decor["camp"]
    for i in range(9):
        ang = i * math.tau / 9
        add_rock(bm, (x + math.cos(ang) * 0.78, y + 0.08, z + math.sin(ang) * 0.78), 0.2, rng, 0.75)
    new_obj("CampfireStones", bm, "cave_rubble")
    bm = bmesh.new()
    for i in range(4):
        ang = i * math.tau / 4 + 0.4
        add_log(bm, (x + math.cos(ang) * 0.62, y + 0.05, z + math.sin(ang) * 0.62), (x - math.cos(ang) * 0.12, y + 0.42, z - math.sin(ang) * 0.12), 0.07, 6)
    new_obj("CampfireLogs", bm, "cave_charred")
    bm = bmesh.new()
    ret = bmesh.ops.create_circle(bm, cap_ends=True, radius=0.5, segments=10)
    for v in ret["verts"]:
        v.co = (v.co.x + x, v.co.y - z, y + 0.04)
    new_obj("Embers", bm, "cave_embers")

    bpy.ops.export_scene.gltf(filepath=GLB_PATH, export_format="GLB", export_yup=True, export_apply=True,
                              export_vertex_color="ACTIVE", export_all_vertex_colors=False)
    print(f"[cave] zapisano {GLB_PATH}")


if __name__ == "__main__":
    main()
