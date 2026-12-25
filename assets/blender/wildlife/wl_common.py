# Wspólne narzędzia generatora zwierząt: szum numpy (wektorowy, deterministyczny), metaballe,
# siatki akcesoriów (rury, elipsoidy, uszy, pazury, racice) i operacje na siatkach.
# Konwencja osi Blendera w całym generatorze: +Y = przód zwierzęcia, +Z = góra, +X = prawa strona
# zwierzęcia (lewa strona ma x < 0). Eksport glTF (Y-up) daje przód w -Z Godota.
import math

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Quaternion, Vector

# ------------------------------------------------------------------ szum numpy

_PERM_CACHE = {}


def _perm(seed):
    if seed not in _PERM_CACHE:
        r = np.random.default_rng(seed)
        p = r.permutation(256).astype(np.int64)
        g = r.standard_normal((256, 3))
        g /= np.linalg.norm(g, axis=1, keepdims=True)
        _PERM_CACHE[seed] = (np.concatenate([p, p]), g)
    return _PERM_CACHE[seed]


def gnoise3(q, seed=0):
    """Szum gradientowy 3D (Perlin) dla punktów q (N,3); wynik ~[-1,1]. Liczone porcjami (pamięć)."""
    q = np.asarray(q, dtype=np.float64)
    out = np.empty(q.shape[0], dtype=np.float64)
    perm, grad = _perm(seed)
    step = 600000
    for s in range(0, q.shape[0], step):
        p = q[s:s + step]
        pi = np.floor(p).astype(np.int64)
        pf = p - pi
        pi &= 255
        f = pf * pf * pf * (pf * (pf * 6.0 - 15.0) + 10.0)
        acc = None
        for dx in (0, 1):
            for dy in (0, 1):
                for dz in (0, 1):
                    h = perm[perm[perm[pi[:, 0] + dx] + pi[:, 1] + dy] + pi[:, 2] + dz]
                    g = grad[h]
                    d = pf - np.array([dx, dy, dz], dtype=np.float64)
                    v = np.einsum("ij,ij->i", g, d)
                    w = (f[:, 0] if dx else 1.0 - f[:, 0]) * (f[:, 1] if dy else 1.0 - f[:, 1]) * (f[:, 2] if dz else 1.0 - f[:, 2])
                    acc = v * w if acc is None else acc + v * w
        out[s:s + step] = acc * 1.6
    return out


def fbm3(q, octaves=4, seed=0, lac=2.03, gain=0.5):
    q = np.asarray(q, dtype=np.float64)
    tot = np.zeros(q.shape[0])
    amp, norm, freq = 1.0, 0.0, 1.0
    for o in range(octaves):
        tot += amp * gnoise3(q * freq + o * 17.31, seed + o * 7)
        norm += amp
        amp *= gain
        freq *= lac
    return tot / norm


def worley3(q, seed=0, jitter=0.85):
    """Szum komórkowy 3D: (F1, F2, id komórki) dla punktów q (N,3)."""
    q = np.asarray(q, dtype=np.float64)
    n = q.shape[0]
    f1 = np.full(n, 1e9)
    f2 = np.full(n, 1e9)
    cid = np.zeros(n, dtype=np.int64)
    base = np.floor(q).astype(np.int64)
    for dx in (-1, 0, 1):
        for dy in (-1, 0, 1):
            for dz in (-1, 0, 1):
                c = base + np.array([dx, dy, dz])
                h = (c[:, 0] * 73856093) ^ (c[:, 1] * 19349663) ^ (c[:, 2] * 83492791) ^ (seed * 2654435761)
                h = h & 0x7FFFFFFF
                jx = ((h * 1103515245 + 12345) & 0xFFFF) / 65535.0
                jy = ((h * 22695477 + 1) & 0xFFFF) / 65535.0
                jz = ((h * 134775813 + 7) & 0xFFFF) / 65535.0
                fp = c + 0.5 + (np.stack([jx, jy, jz], 1) - 0.5) * jitter
                d = np.linalg.norm(q - fp, axis=1)
                closer = d < f1
                f2 = np.where(closer, f1, np.minimum(f2, d))
                cid = np.where(closer, h, cid)
                f1 = np.where(closer, d, f1)
    return f1, f2, cid


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def sstep(e0, e1, x):
    """Skalarny smoothstep (Python float)."""
    t = min(max((x - e0) / (e1 - e0), 0.0), 1.0)
    return t * t * (3.0 - 2.0 * t)


# ------------------------------------------------------------------ metaballe

MB_THRESHOLD = 0.6


def mb_k(stiff):
    """Promień widoczny / promień wpływu elementu metaball (pole s*(1-r²/R²)^3, próg 0.6)."""
    return math.sqrt(1.0 - (MB_THRESHOLD / stiff) ** (1.0 / 3.0))


def frame_from(dir_y, up_hint=(0, 0, 1), side=None):
    """Macierz 3x3 z osią Y wzdłuż dir_y. Gdy podano side: oś X możliwie blisko side (np. boczna osi świata X),
    w przeciwnym razie oś Z możliwie blisko up_hint."""
    y = Vector(dir_y).normalized()
    if side is not None:
        x = Vector(side)
        x = x - y * x.dot(y)
        if x.length < 1e-6:
            x = Vector((0, 0, 1)) - y * y.z
        x.normalize()
        z = x.cross(y).normalized()
        return Matrix((x, y, z)).transposed()
    up = Vector(up_hint)
    if abs(y.dot(up.normalized())) > 0.98:
        up = Vector((1, 0, 0)) if abs(y.x) < 0.9 else Vector((0, 1, 0))
    x = y.cross(up).normalized()
    z = x.cross(y).normalized()
    return Matrix((x, y, z)).transposed()


_GAIN = {}


def chain_gain(stiff, ry_over_h=2.5):
    """Widoczny promień (w jednostkach R) gęstego szeregu elementów (rozstaw h, R_y = ry_over_h*h)."""
    key = (round(stiff, 3), ry_over_h)
    if key not in _GAIN:
        res = []
        idx = np.arange(-40, 41)
        for y0 in np.linspace(0.0, 0.5, 5):
            u2 = ((y0 - idx) / ry_over_h) ** 2
            lo, hi = 0.0, 1.0
            for _ in range(50):
                m = 0.5 * (lo + hi)
                a = np.clip(1.0 - m * m - u2, 0.0, None)
                if (stiff * a ** 3).sum() > MB_THRESHOLD:
                    lo = m
                else:
                    hi = m
            res.append(lo)
        _GAIN[key] = float(np.mean(res))
    return _GAIN[key]


def catmull(vals, t):
    """Interpolacja Catmull-Rom listy wartości (równy rozstaw) w parametrze t∈[0, len-1]."""
    n = len(vals)
    i = int(min(max(math.floor(t), 0), n - 2))
    f = t - i
    p0 = vals[max(i - 1, 0)]
    p1 = vals[i]
    p2 = vals[i + 1]
    p3 = vals[min(i + 2, n - 1)]
    f2, f3 = f * f, f * f * f
    return 0.5 * ((2 * p1) + (-p0 + p2) * f + (2 * p0 - 5 * p1 + 4 * p2 - p3) * f2 + (-p0 + 3 * p1 - 3 * p2 + p3) * f3)


def interp_stations(stations, y):
    """Liniowo-gładka interpolacja stacji (y, a, b, c, ...) po y (monotoniczne y)."""
    ys = [s[0] for s in stations]
    if y <= ys[0]:
        return list(stations[0][1:])
    if y >= ys[-1]:
        return list(stations[-1][1:])
    for i in range(len(ys) - 1):
        if ys[i] <= y <= ys[i + 1]:
            f = (y - ys[i]) / (ys[i + 1] - ys[i])
            out = []
            for k in range(1, len(stations[0])):
                vals = [st[k] for st in stations]
                out.append(catmull(vals, i + f))
            return out
    return list(stations[-1][1:])


class MetaBody:
    """Zbiór elementów jednej rodziny metaballi (zlewają się ze sobą, nie z innymi rodzinami)."""

    def __init__(self, name, resolution):
        self.name = name
        self.mb = bpy.data.metaballs.new(name)
        self.mb.resolution = resolution
        self.mb.render_resolution = resolution
        self.mb.threshold = MB_THRESHOLD
        self.mb.update_method = "NEVER"
        self.obj = bpy.data.objects.new(name, self.mb)
        bpy.context.collection.objects.link(self.obj)

    def ellip(self, center, half, dir_y=(0, 1, 0), up=(0, 0, 1), stiff=2.0, neg=False, side=None):
        """Elipsoida o widocznych półosiach half=(x, y wzdłuż dir_y, z). side = podpowiedź osi x (np. boczna)."""
        k = mb_k(stiff)
        m = max(half)
        e = self.mb.elements.new(type="ELLIPSOID")
        e.co = Vector(center)
        e.radius = m / k
        e.size_x, e.size_y, e.size_z = half[0] / m, half[1] / m, half[2] / m
        e.stiffness = stiff
        e.rotation = frame_from(dir_y, up, side).to_quaternion()
        e.use_negative = neg
        return e

    def _raw(self, center, Rxyz, rot, stiff):
        R = max(Rxyz)
        e = self.mb.elements.new(type="ELLIPSOID")
        e.co = Vector(center)
        e.radius = R
        e.size_x, e.size_y, e.size_z = Rxyz[0] / R, Rxyz[1] / R, Rxyz[2] / R
        e.stiffness = stiff
        e.rotation = rot.to_quaternion()
        return e

    def profile(self, stations, step=0.007, stiff=3.0, x0=0.0, ry=4.0):
        """Loft z pionowych przekrojów eliptycznych wzdłuż osi Y: stacje (y, z_góra, z_dół, półszerokość).
        Promienie elementów skorygowane o przyrost pola gęstego szeregu, więc obrys = zadane profile."""
        g = chain_gain(stiff, ry)
        y0, y1 = stations[0][0], stations[-1][0]
        n = max(2, int(round((y1 - y0) / step)) + 1)
        h = (y1 - y0) / (n - 1)
        rot = Matrix.Identity(3)
        for i in range(n):
            y = y0 + h * i
            top, bot, w = interp_stations(stations, y)[:3]
            zc = 0.5 * (top + bot)
            hz = max(0.5 * (top - bot), 0.004)
            self._raw((x0, y, zc), (w / g, ry * h, hz / g), rot, stiff)

    def loft(self, pts, lat, fa, step=0.006, stiff=3.0, side=(1, 0, 0), ry=4.0):
        """Loft wzdłuż gładkiej krzywej (Catmull-Rom przez pts): półosie lat (boczna, wzdłuż side) i fa per punkt."""
        g = chain_gain(stiff, ry)
        P = [Vector(p) for p in pts]
        # gęste próbkowanie krzywej, potem równy rozstaw po długości łuku
        dense = []
        m = len(P)
        for i in range(m - 1):
            for k in range(12):
                t = i + k / 12.0
                dense.append((t, Vector([catmull([p[j] for p in P], t) for j in range(3)])))
        dense.append((m - 1.0, P[-1]))
        acc = [0.0]
        for i in range(1, len(dense)):
            acc.append(acc[-1] + (dense[i][1] - dense[i - 1][1]).length)
        tot = acc[-1]
        n = max(2, int(round(tot / step)) + 1)
        h = tot / (n - 1)
        j = 0
        for k in range(n):
            d = h * k
            while j < len(acc) - 2 and acc[j + 1] < d:
                j += 1
            f = 0.0 if acc[j + 1] == acc[j] else min(max((d - acc[j]) / (acc[j + 1] - acc[j]), 0.0), 1.0)
            t = dense[j][0] + (dense[j + 1][0] - dense[j][0]) * f
            c = dense[j][1].lerp(dense[j + 1][1], f)
            tan = dense[min(j + 1, len(dense) - 1)][1] - dense[max(j - 1, 0)][1]
            a = catmull(lat, t)
            b = catmull(fa, t)
            self._raw(c, (a / g, ry * h, b / g), frame_from(tan, side=side), stiff)

    def ball(self, center, r, stiff=2.0, neg=False):
        return self.ellip(center, (r, r, r), stiff=stiff, neg=neg)

    def limb(self, p0, p1, r0, r1, stiff=3.0, n=None, flat=1.0, up=(0, 0, 1), elong=1.6, depth=None):
        """Zwężający się człon: łańcuch elipsoid od p0 (promień r0) do p1 (r1).
        flat = stosunek półosi bocznej (x) do pionowej; depth = osobny stosunek osi 'z' (domyślnie 1)."""
        p0, p1 = Vector(p0), Vector(p1)
        d = p1 - p0
        L = d.length
        if n is None:
            n = max(2, int(math.ceil(L / (min(r0, r1) * 0.9))) + 1)
        for i in range(n):
            t = i / (n - 1)
            r = r0 + (r1 - r0) * t
            c = p0 + d * t
            hl = min(r * elong, L / max(n - 1, 1) * 0.9 + r * 0.5)
            self.ellip(c, (r * flat, hl, r * (depth if depth else 1.0)), dir_y=d, up=up, stiff=stiff)

    def to_mesh(self):
        dg = bpy.context.evaluated_depsgraph_get()
        self.mb.update_method = "UPDATE_ALWAYS"
        dg.update()
        ev = self.obj.evaluated_get(dg)
        me = bpy.data.meshes.new_from_object(ev)
        bpy.data.objects.remove(self.obj)
        return me


# ------------------------------------------------------------------ siatki pomocnicze (listy wierzchołków i ścian)


class Part:
    """Fragment siatki: wierzchołki (świat), ściany, kod części, kość sztywna (albo None = wagi z ciała)."""

    def __init__(self, name, verts, faces, part, bone=None, aux=None):
        self.name = name
        self.verts = [Vector(v) for v in verts]
        self.faces = [tuple(f) for f in faces]
        self.part = part
        self.bone = bone
        self.aux = aux  # opcjonalnie lista wektorów (współrzędne lokalne oka / parametr rogu)


def ellipsoid(center, radii, rot=None, segs=16, rings=10):
    rot = rot or Matrix.Identity(3)
    c = Vector(center)
    verts, faces = [], []
    verts.append(c + rot @ Vector((0, 0, -radii[2])))
    for i in range(1, rings):
        th = math.pi * i / rings - math.pi / 2
        for j in range(segs):
            ph = 2 * math.pi * j / segs
            v = Vector((math.cos(th) * math.cos(ph) * radii[0], math.cos(th) * math.sin(ph) * radii[1], math.sin(th) * radii[2]))
            verts.append(c + rot @ v)
    verts.append(c + rot @ Vector((0, 0, radii[2])))
    top = len(verts) - 1
    for j in range(segs):
        faces.append((0, 1 + (j + 1) % segs, 1 + j))
    for i in range(rings - 2):
        for j in range(segs):
            a = 1 + i * segs + j
            b = 1 + i * segs + (j + 1) % segs
            faces.append((a, b, b + segs, a + segs))
    last = 1 + (rings - 2) * segs
    for j in range(segs):
        faces.append((last + j, last + (j + 1) % segs, top))
    return verts, faces


def tube(points, radii, sides=8, cap_start=True, tip=True, ellip=None, twist_ref=None, section=None):
    """Rura po łamanej: promienie per punkt, opcjonalnie spłaszczenie ellip[i]=(sx, sy) i profil section(i, ang)->skala.
    Ramki transportowane równolegle; koniec zamknięty szpicem (tip) albo denkiem."""
    pts = [Vector(p) for p in points]
    n = len(pts)
    tans = []
    for i in range(n):
        a = pts[max(i - 1, 0)]
        b = pts[min(i + 1, n - 1)]
        tans.append((b - a).normalized())
    ref = Vector(twist_ref) if twist_ref else (Vector((1, 0, 0)) if abs(tans[0].x) < 0.9 else Vector((0, 1, 0)))
    nrm = (ref - tans[0] * ref.dot(tans[0])).normalized()
    frames = []
    for i in range(n):
        if i > 0:
            q = tans[i - 1].rotation_difference(tans[i])
            nrm = (q @ nrm)
            nrm = (nrm - tans[i] * nrm.dot(tans[i])).normalized()
        frames.append((nrm.copy(), tans[i].cross(nrm).normalized()))
    verts, faces = [], []
    last_ring = n - 1 if not tip else n - 1
    for i in range(n):
        if tip and i == n - 1:
            verts.append(pts[i])
            continue
        u, w = frames[i]
        sx, sy = (ellip[i] if ellip else (1.0, 1.0))
        for j in range(sides):
            ang = 2 * math.pi * j / sides
            sc = section(i, ang) if section else 1.0
            off = (u * math.cos(ang) * sx + w * math.sin(ang) * sy) * radii[i] * sc
            verts.append(pts[i] + off)
    rings = n - 1 if tip else n
    for i in range(rings - 1):
        for j in range(sides):
            a = i * sides + j
            b = i * sides + (j + 1) % sides
            faces.append((a, b, b + sides, a + sides))
    if tip:
        t = len(verts) - 1
        base = (rings - 1) * sides
        for j in range(sides):
            faces.append((base + j, base + (j + 1) % sides, t))
    else:
        base = (rings - 1) * sides
        faces.append(tuple(base + j for j in range(sides)))
    if cap_start:
        faces.append(tuple(reversed(range(sides))))
    return verts, faces, last_ring


def bezier(p0, p1, p2, p3, n):
    out = []
    for i in range(n):
        t = i / (n - 1)
        a = (1 - t) ** 3
        b = 3 * (1 - t) ** 2 * t
        c = 3 * (1 - t) * t * t
        d = t ** 3
        out.append(Vector(p0) * a + Vector(p1) * b + Vector(p2) * c + Vector(p3) * d)
    return out


def ear_mesh(base, up_dir, front_dir, height, width, depth, cup=0.55, tip_round=0.25, rows=8, cols=9, bend=0.0, thick=None, round_=False):
    """Ucho: miseczkowata muszla (tył wypukły, przód wklęsły) o grubości thick. front_dir = kierunek otworu.
    Wierzchołki naprzemiennie: tył (parzyste), przód (nieparzyste)."""
    up = Vector(up_dir).normalized()
    fr = Vector(front_dir)
    fr = (fr - up * fr.dot(up)).normalized()
    side = up.cross(fr).normalized()
    b = Vector(base)
    th0 = thick if thick else max(depth * 0.28, 0.003)
    verts, faces = [], []
    grid_front, grid_back = [], []
    for i in range(rows):
        t = i / (rows - 1)
        if round_:
            wprof = width * 0.5 * math.sqrt(max(1.0 - t ** 2.2, 0.0)) + width * 0.03
        else:
            wprof = width * 0.5 * (1.0 - t ** 1.15) * (1.0 + 0.18 * math.sin(math.pi * t)) + width * 0.025
        h = height * t
        rowf, rowb = [], []
        for j in range(cols):
            s = -1.0 + 2.0 * j / (cols - 1)
            x = s * wprof
            edge = 1.0 - s * s
            bulge = depth * cup * 1.8 * edge * (1.0 - t) ** 0.55
            bendo = bend * t * t * height
            pb = b + up * h + side * x - fr * (bulge + bendo)
            th = th0 * (0.35 + 0.65 * edge) * (1.0 - 0.55 * t) + depth * 0.25 * (1.0 - t) ** 3 * edge
            pf = pb + fr * th
            rowb.append(len(verts)); verts.append(pb)
            rowf.append(len(verts)); verts.append(pf)
        grid_front.append(rowf)
        grid_back.append(rowb)
    for i in range(rows - 1):
        for j in range(cols - 1):
            f = grid_front
            k = grid_back
            faces.append((f[i][j], f[i][j + 1], f[i + 1][j + 1], f[i + 1][j]))
            faces.append((k[i][j], k[i + 1][j], k[i + 1][j + 1], k[i][j + 1]))
    for i in range(rows - 1):
        faces.append((grid_back[i][0], grid_front[i][0], grid_front[i + 1][0], grid_back[i + 1][0]))
        faces.append((grid_front[i][cols - 1], grid_back[i][cols - 1], grid_back[i + 1][cols - 1], grid_front[i + 1][cols - 1]))
    for j in range(cols - 1):
        faces.append((grid_front[0][j], grid_back[0][j], grid_back[0][j + 1], grid_front[0][j + 1]))
        faces.append((grid_back[rows - 1][j], grid_front[rows - 1][j], grid_front[rows - 1][j + 1], grid_back[rows - 1][j + 1]))
    return verts, faces


def claw(base, direction, down, length, radius, curve=0.5, segs=6, sides=6):
    """Zakrzywiony pazur od base w kierunku direction, zaginany ku down."""
    d = Vector(direction).normalized()
    dn = Vector(down).normalized()
    pts, rads = [], []
    for i in range(segs):
        t = i / (segs - 1)
        p = Vector(base) + d * (length * t) + dn * (length * curve * t * t)
        pts.append(p)
        rads.append(radius * (1.0 - t) ** 0.8 + radius * 0.05)
    flat = [(0.7, 1.0)] * segs
    v, f, _ = tube(pts, rads, sides=sides, ellip=flat, twist_ref=dn)
    return v, f


def hoof_half(base, fwd, up, side, length, height, width, toe_lift=0.0):
    """Połowa racicy (jeden palec): klinowaty, zaokrąglony kształt na gruncie, podeszwa płaska na z=base.z."""
    fwd, up, side = Vector(fwd).normalized(), Vector(up).normalized(), Vector(side).normalized()
    b = Vector(base)
    verts, faces = [], []
    rows, cols = 6, 10
    for i in range(rows):
        t = i / (rows - 1)  # 0 = podeszwa, 1 = koronka
        for j in range(cols):
            a = 2 * math.pi * j / cols
            ca, sa = math.cos(a), math.sin(a)
            # obrys podeszwy: przód szpiczasty, tył zaokrąglony; wnętrze (side<0) płaskie
            ly = length * (0.62 * ca if ca > 0 else 0.42 * ca)
            lx = width * 0.5 * sa * (1.0 if sa > 0 else 0.55)
            shrink = 1.0 - 0.38 * t
            ylean = -length * 0.30 * t  # ściana przednia pochylona
            p = b + fwd * (ly * shrink * (1.0 - 0.35 * t * max(ca, 0.0)) + ylean) + side * lx * shrink + up * (height * t)
            if ca > 0.3:
                p += up * (toe_lift * ca)
            verts.append(p)
    for i in range(rows - 1):
        for j in range(cols):
            a = i * cols + j
            bb = i * cols + (j + 1) % cols
            faces.append((a, bb, bb + cols, a + cols))
    faces.append(tuple(reversed(range(cols))))
    faces.append(tuple((rows - 1) * cols + j for j in range(cols)))
    return verts, faces


# ------------------------------------------------------------------ operacje na siatkach


def mesh_from_pydata(name, verts, faces):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in verts], [], faces)
    me.update()
    return me


def keep_largest_island(me):
    bm = bmesh.new()
    bm.from_mesh(me)
    bm.verts.ensure_lookup_table()
    seen = set()
    islands = []
    for v in bm.verts:
        if v.index in seen:
            continue
        stack = [v]
        isl = []
        seen.add(v.index)
        while stack:
            x = stack.pop()
            isl.append(x)
            for e in x.link_edges:
                o = e.other_vert(x)
                if o.index not in seen:
                    seen.add(o.index)
                    stack.append(o)
        islands.append(isl)
    islands.sort(key=len, reverse=True)
    for isl in islands[1:]:
        for v in isl:
            bm.verts.remove(v)
    bm.to_mesh(me)
    bm.free()
    return len(islands)


def obj_from_mesh(name, me):
    o = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(o)
    return o


def apply_modifier(o, mod):
    bpy.context.view_layer.objects.active = o
    for ob in bpy.context.view_layer.objects:
        ob.select_set(False)
    o.select_set(True)
    bpy.ops.object.modifier_apply(modifier=mod.name)


def mesh_np(me):
    n = len(me.vertices)
    co = np.empty(n * 3)
    me.vertices.foreach_get("co", co)
    return co.reshape(n, 3)


def mesh_set_np(me, co):
    me.vertices.foreach_set("co", co.reshape(-1).astype(np.float64))
    me.update()


def vertex_normals_np(me):
    n = len(me.vertices)
    no = np.empty(n * 3)
    me.vertices.foreach_get("normal", no)
    return no.reshape(n, 3)


def tri_count(me):
    return sum(len(p.vertices) - 2 for p in me.polygons)
