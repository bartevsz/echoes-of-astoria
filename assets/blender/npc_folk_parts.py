"""Części strojów i rekwizytów dla nowych postaci (generate_npc_folk.py).

Stroje są warstwowe (bez przelepiania w jedną bryłę gliny): każda warstwa to osobna powłoka z obrzeżem,
które daje jej grubość, a warstwy leżą z odstępem i mają te same wagi, więc nie przenikają się w ruchu.
"""
import math

import bpy
from mathutils import Matrix, Vector, noise

import generate_npc_villagers as v

g, hb = v.g, v.hb
STEEL = "M_Steel"
HERB, HERB_FIELD = "M_Herb", "M_HerbField"
W_HEAD = g.W_HEAD
_POSES: dict = {}

_orig_f = g.Mesh.f
g.PAL["white"] = "#ffffff"


def _f(self, idx, col, mat=g.CLOTH, uvs=None):
    if mat in (HERB, HERB_FIELD):  # biel: barwę daje tekstura (godło) albo gra (pole)
        self.faces.append((idx, (1.0, 1.0, 1.0), mat, uvs or g.box_uv([self.verts[i] for i in idx])))
        self.hard.append(False)
        return
    """Polerowana stal ma własną warstwę (M_Steel); reszta jak w g.Mesh.f."""
    if mat == STEEL:
        name = col.partition("@")[0]
        self.faces.append((idx, g.over_texture(g.rgb(name), STEEL), STEEL, uvs or g.box_uv([self.verts[i] for i in idx])))
        self.hard.append(True)
        return
    _orig_f(self, idx, col, mat, uvs)
    if col == "mail":  # kolczuga w świetle gry świeciła na biało: przyciemniona, zmatowiona brudem
        i, colour, m2, uv = self.faces[-1]
        self.faces[-1] = (i, (colour[0] * 0.55, colour[1] * 0.55, colour[2] * 0.55), m2, uv)


g.Mesh.f = _f

# Postacie z dużą liczbą obrzeży (płyta, futro) rysują lamówki i rzemienie co drugim punktem.
LIGHT = [False]
_orig_rim, _orig_strap = g.add_rim, g.Mesh.strap


def _thin(pts):
    pts = list(pts)
    return pts[:-1:2] + [pts[-1]] if LIGHT[0] and len(pts) > 9 else pts




def _rim(m, pts, wfn, col, part=g.BODY, thick=0.009, mat=g.CLOTH):
    """Jak g.add_rim; w trybie LIGHT przekrój ma trzy boki zamiast czterech."""
    if not LIGHT[0]:
        _orig_rim(m, pts, wfn, col, part, thick, mat)
        return
    pts = [Vector(q) for q in _thin(pts)]
    rings = []
    for i, q in enumerate(pts):
        d = pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]
        d = d.normalized() if d.length > 1e-5 else Vector((1, 0, 0))
        out = Vector((q.x, q.y - 0.02, 0.0))
        out = out - d * out.dot(d)
        out = out.normalized() if out.length > 1e-5 else d.orthogonal().normalized()
        side = d.cross(out).normalized()
        rings.append([q + out * thick * 0.7, q - out * thick * 0.3 + side * thick * 0.6,
                      q - out * thick * 0.3 - side * thick * 0.6])
    m.loft(rings, wfn, col, part, mat, cap0=True, cap1=True, seam=0.5)


g.add_rim = _rim
g.Mesh.strap = lambda self, pts, *a, **kw: _orig_strap(self, _thin(pts), *a, **kw)


def cur() -> "hb.Preset":
    return v._current


def rz(i):
    return Vector((0.0, -1.0, 0.0))


# --- powłoki ------------------------------------------------------------------------------------------

def rim(m, pts, wfn, col, part=g.BODY, thick=0.010, mat=g.CLOTH):
    g.add_rim(m, [Vector(p) for p in pts], wfn, col, part, thick, mat)


def shell(m, rings, wfn, col, part=g.DRAPE, mat=g.CLOTH, closed=True, edges=(True, True), trim=None, thick=0.010):
    """Powłoka tkaniny z obrzeżem na brzegach: dół/góra (`edges`) i boki, gdy otwarta."""
    ids = m.loft(rings, wfn, col, part, mat, closed=closed)
    edge = trim or (col if isinstance(col, str) else "leather_dark")
    for on, ring in zip(edges, (rings[0], rings[-1])):
        if on:
            rim(m, list(ring) + ([ring[0]] if closed else []), wfn, edge, part, thick, mat)
    if not closed:
        for k in (0, -1):
            rim(m, [r[k] for r in rings], wfn, edge, part, thick * 0.85, mat)
    return ids


def panel(m, table, levels, col, a0, a1, n=10, wfn=None, trim=None, part=g.DRAPE, mat=g.CLOTH, fold=0.0):
    """Płat tkaniny/płyty na tułowiu: levels = [(z, odstęp)], kąty w stopniach (0 = przód)."""
    wfn = wfn or (lambda p: w_gown(p) if p.z < 1.05 else g.w_torso(p))
    rings = []
    for i, (z, gr) in enumerate(levels):
        rx, ry, cy = g.interp(table, max(z, 0.95))
        ring = g.ring_z(z, rx + gr, ry + gr, cy, n, power=0.85, a0=math.radians(a0), a1=math.radians(a1))
        if fold:
            for j, p in enumerate(ring):
                p.y += fold * math.sin(j * 2.1 + i * 0.3) * min(1.0, i / 2.0)
        rings.append(ring)
    shell(m, rings, wfn, col, part, mat, closed=False, trim=trim)
    return rings


def w_gown(p):
    """Długa suknia: poniżej kolan idzie za goleniami (siad, chód), środek przodu i tyłu dzieli się na obie nogi."""
    w = dict(g.w_skirt(p))
    knee = g.smooth01((0.60 - p.z) / 0.18) * 0.92
    if knee > 0.0:
        for side in ("L", "R"):
            thigh = w.get("DEF-thigh." + side, 0.0)
            w["DEF-thigh." + side] = thigh * (1.0 - knee)
            w["DEF-shin." + side] = thigh * knee
        # Reszta wagi miednicy przy dole też przechodzi na golenie, inaczej brzeg zostaje i buty go przebijają.
        rest = sum(v_ for b, v_ in w.items() if "thigh" not in b and "shin" not in b) * knee
        for b in list(w):
            if "thigh" not in b and "shin" not in b:
                w[b] *= 1.0 - knee
        r = g.smooth01(p.x / 0.1 + 0.5)
        w["DEF-shin.L"] = w.get("DEF-shin.L", 0.0) + rest * r
        w["DEF-shin.R"] = w.get("DEF-shin.R", 0.0) + rest * (1.0 - r)
    return w


def pleated(m, table, z_top, z_bottom, col, grow=0.016, flare=0.07, pleats=14, depth=0.085, split=0.0,
            hem=None, steps=16, wfn=None, hem_h=0.05, n=None):
    """Suknia, habit, szata: głębokie fałdy narastające ku dołowi, obrąbek i grubość brzegu."""
    wfn = wfn or (w_gown if z_bottom < 0.45 else g.w_skirt)
    n = n or pleats * 5
    phase = m.rng.uniform(0.0, math.tau)
    zs = [z_top + (z_bottom - z_top) * i / steps for i in range(steps + 1)]
    if hem:
        zs[-1:] = [z_bottom + hem_h, z_bottom]
    rings = []
    for i, z in enumerate(zs):
        k = (z_top - z) / (z_top - z_bottom)
        rx, ry, cy = g.interp(table, max(z, 0.95))
        gr = grow + flare * k ** 1.15
        a0, a1 = split, math.tau - split
        ring = g.ring_z(z, rx + gr, ry + gr, cy, n, power=0.9, a0=a0, a1=a1)
        for j, p in enumerate(ring):
            a = a0 + (a1 - a0) * j / (n if split <= 0 else n - 1)
            wave = math.sin(a * pleats + phase + 0.6 * math.sin(a * 3.0))
            f = 1.0 + depth * g.smooth01(k * 1.25) * (wave + 0.25 * math.sin(a * 5.0 + phase * 2.0))
            p.x *= f
            p.y = cy + (p.y - cy) * f
            if k > 0.92:
                p.z += 0.008 * math.sin(a * 7.0 + phase)
        rings.append(ring)

    def fcol(c):
        return hem if hem and c.z < z_bottom + hem_h else col

    closed = split <= 0.0
    m.loft(rings, wfn, fcol, g.DRAPE, closed=closed)
    rim(m, rings[-1] + ([rings[-1][0]] if closed else []), wfn, hem or col, g.DRAPE, 0.012)
    if not closed:
        for k in (0, -1):
            rim(m, [r[k] for r in rings], wfn, hem or col, g.DRAPE, 0.010)
    return rings


def quilted(m, col, grow=0.022, z0=0.98, z1=1.52, channels=18, depth=0.007, sides=60):
    """Przeszywanica: tułów z pionowymi wałkami pikowania i poziomym szwem w pasie."""
    p = cur()
    table = hb.torso_table(p)
    rings = []
    for i in range(15):
        z = z0 + (z1 - z0) * i / 14
        ring = []
        for j in range(sides):
            a = math.tau * j / sides
            bulge = depth * abs(math.sin(a * channels / 2.0)) ** 0.5 * (1.0 - g.smooth01((z - 1.45) / 0.07))
            ring.append(hb.torso_point(table, p, z, a, grow - depth * 0.6 + bulge))
        rings.append(ring)
    m.loft(rings, g.w_torso, col, g.BODY, cap0=True)
    return hb.torso_table(p, grow)


def quilt_skirt(m, table, z_bottom, col, channels=18, depth=0.008, grow=0.008, flare=0.05, split=0.10):
    n = 60
    rings = []
    for i in range(9):
        z = 1.03 + (z_bottom - 1.03) * i / 8
        rx, ry, cy = g.interp(table, max(z, 0.95))
        gr = grow + flare * i / 8
        ring = g.ring_z(z, rx + gr, ry + gr, cy, n, power=0.85, a0=split, a1=math.tau - split)
        for j, q in enumerate(ring):
            a = split + (math.tau - 2 * split) * j / (n - 1)
            f = 1.0 + depth * 6.0 * (abs(math.sin(a * channels / 2.0)) ** 0.5 - 0.6)
            q.x *= f
            q.y = cy + (q.y - cy) * f
        rings.append(ring)
    shell(m, rings, g.w_skirt, col, g.DRAPE, closed=False, edges=(False, True), trim="leather_dark", thick=0.012)


def arm_tube(m, rows, col, part=g.BODY, mat=g.CLOTH, sides=16, wrinkle=0.0, edges=(False, False), trim=None,
             sides_only=None, droop=0.0):
    """Rękaw/naręczak o zadanym profilu: rows = [(x, promień)]; droop: zwis dolnej strony (szerokie rękawy)."""
    for s, name in ((1, "L"), (-1, "R")):
        if sides_only and name not in sides_only:
            continue
        wfn = lambda q, n=name: g.w_arm(q, n)
        rings = []
        for i, (x, r) in enumerate(rows):
            cy = 0.040 + 0.026 * g.smooth01((x - 0.13) / 0.12)
            ring = []
            for j in range(sides):
                a = math.tau * j / sides
                ca, sa = math.cos(a), math.sin(a)
                k = 1.0 + wrinkle * noise.noise(Vector((x * 45.0, a * 2.3, s * 3.0)))
                sag = droop * max(0.0, -sa) ** 2 * (i / max(1, len(rows) - 1)) ** 2
                ring.append(Vector((s * x, cy + ca * r * k, 1.441 + sa * r * k - sag)))
            rings.append(ring)
        m.loft(rings, wfn, col, part, mat, seam=0.75)
        for on, ring in zip(edges, (rings[0], rings[-1])):
            if on:
                rim(m, ring + [ring[0]], wfn, trim or col, part, 0.009, mat)


def sleeves(m, col, grow=0.006, x0=0.125, x1=0.735, wrinkle=0.16, fold=0.006, sides=14, cuff=None, cuff_w=0.05):
    """Rękawy z bryłą ramienia; zmarszczki w łokciu, mankiet z grubością."""
    p = cur()
    xs = [x0] + [x0 + (x1 - x0) * i / 16 for i in range(1, 16)] + [x1]
    rows = [(x, hb.arm_radius(p, x, grow) + fold * math.exp(-((x - 0.45) / 0.07) ** 2) * math.sin(x * 260.0)) for x in xs]
    arm_tube(m, rows, col, sides=sides, wrinkle=wrinkle)
    if cuff:
        x = x1
        arm_tube(m, [(x - cuff_w, hb.arm_radius(p, x - cuff_w, grow + 0.001)), (x - cuff_w + 0.006, hb.arm_radius(p, x - cuff_w, grow + 0.009)),
                     (x - 0.006, hb.arm_radius(p, x, grow + 0.010)), (x + 0.004, hb.arm_radius(p, x, grow + 0.004))], cuff, g.GEAR,
                 sides=sides)


def rolled_sleeves(m, col, to=0.50, grow=0.008):
    """Podwinięte rękawy: tkanina do łokcia z wałkiem, dalej gołe przedramię."""
    p = cur()
    sleeves(m, col, grow=grow, x1=to, wrinkle=0.2)
    r = hb.arm_radius(p, to, grow)
    arm_tube(m, [(to - 0.045, r), (to - 0.030, r + 0.012), (to - 0.015, r + 0.004), (to + 0.002, r + 0.013),
                 (to + 0.016, r - 0.004)], col, g.GEAR, wrinkle=0.12)
    hb.arms(m, p, "skin", x0=to - 0.02, x1=0.738, sides=16)


def bracers(m, col="leather_dark", x0=0.56, x1=0.725, mat=g.CLOTH, straps="strap@Woven"):
    p = cur()
    rows = [(x0, hb.arm_radius(p, x0, 0.004)), (x0 + 0.008, hb.arm_radius(p, x0, 0.013)),
            (x1 - 0.008, hb.arm_radius(p, x1, 0.012)), (x1, hb.arm_radius(p, x1, 0.005))]
    arm_tube(m, rows, col, g.GEAR, mat)
    for k in (0.22, 0.55, 0.84):
        x = x0 + (x1 - x0) * k
        r = hb.arm_radius(p, x, 0.013)
        arm_tube(m, [(x - 0.010, r - 0.002), (x - 0.007, r + 0.006), (x + 0.007, r + 0.006), (x + 0.010, r - 0.002)], straps, g.GEAR)


def collar_stand(m, col, z=1.515, r=None, h=0.05, open_deg=24.0, trim=None):
    """Stójka/kołnierz przy szyi z rozcięciem z przodu."""
    r = r or cur().neck + 0.016
    rings = [g.ring_z(z + dz, r + dr, (r + dr) * 0.98, 0.008, 26, a0=math.radians(open_deg), a1=math.radians(360 - open_deg))
             for dz, dr in ((-h * 0.6, 0.050), (-h * 0.1, 0.020), (h * 0.3, 0.006), (h * 0.8, 0.004))]
    shell(m, rings, g.w_torso, col, closed=False, edges=(False, True), trim=trim, thick=0.008)


def buttons(m, table, zs, col="bronze", a=0.0, grow=0.008):
    for z in zs:
        q = g.surf(table, z, math.radians(a), grow)
        m.blob(q, (0.017, 0.012, 0.017), g.w_torso, col, g.GEAR, g.METAL, sides=7, power=0.9)


def lacing(m, table, z0, z1, rows=5, half=0.030, col="leather_dark@Woven", grow=0.010):
    """Sznurowanie: dwie lamówki i krzyżujące się rzemyki na skos (bez pionowej belki)."""
    def at(x, z):
        rx, ry, cy = g.interp(table, z)
        return Vector((x, cy - (ry + grow) * math.sqrt(max(0.0, 1.0 - (x / (rx + grow)) ** 2)) - 0.004, z))
    for s in (1.0, -1.0):
        m.strap([at(s * half, z0 + (z1 - z0) * i / 4) for i in range(5)], 0.012, 0.009, lambda q: Vector((0, -1, 0)),
                g.w_torso, col, sub=2)
    step = (z1 - z0) / rows
    for i in range(rows):
        d = 1.0 if i % 2 else -1.0
        m.strap([at(-half * d, z0 + i * step), at(0.0, z0 + (i + 0.5) * step) + Vector((0, -0.006, 0)),
                 at(half * d, z0 + (i + 1) * step)], 0.007, 0.006, lambda q: Vector((0, -1, 0)), g.w_torso, col, sub=2)


def band(m, table, z, h, col, grow=0.012, mat=g.CLOTH, wfn=None):
    g.add_band_torso(m, table, z, h, col, grow, mat=mat, wfn=wfn or g.w_skirt)


def belt(m, table, col="leather_dark@Woven", buckle="bronze", width=0.055, z=1.02, grow=0.022, tail=True):
    band(m, table, z, width, col, grow)
    q = g.surf(table, z, 0.0, grow + 0.006)
    # Sprzączka: ramka z trzpieniem, nie klocek.
    w, hh = 0.034, width * 0.62
    frame = [q + Vector((x, -0.004, zz)) for x, zz in ((-w, hh), (w, hh), (w, -hh), (-w, -hh), (-w, hh))]
    m.strap(frame, 0.012, 0.010, lambda p: Vector((0, -1, 0)), g.w_skirt, buckle, g.GEAR, g.METAL, sub=1)
    m.strap([q + Vector((-w, -0.009, 0)), q + Vector((w * 0.7, -0.012, 0))], 0.008, 0.008, lambda p: Vector((0, -1, 0)),
            g.w_skirt, buckle, g.GEAR, g.METAL, sub=1)
    if tail:
        t = g.surf(table, z - 0.01, math.radians(16), grow + 0.010)
        m.strap([t, t + Vector((0.008, -0.012, -0.08)), t + Vector((0.006, -0.018, -0.18))], 0.030, 0.008,
                lambda p: Vector((0, -1, 0)), g.w_skirt, col, sub=3)
        for k in (0.05, 0.09):
            m.blob(t + Vector((0.007, -0.020, -k)), (0.007, 0.006, 0.007), g.w_skirt, buckle, g.GEAR, g.METAL, sides=6)


def cord(m, table, col="sack", z=1.02, knots=3, grow=0.026):
    band(m, table, z, 0.024, col, grow)
    a = math.radians(24)
    q = g.surf(table, z, a, grow + 0.010)
    for dx, ln in ((-0.012, 0.42), (0.016, 0.34)):
        pts = [q, q + Vector((dx, -0.030, -0.10)), q + Vector((dx * 1.5, -0.055, -0.24)), q + Vector((dx * 2.0, -0.075, -ln))]
        m.strap(pts, 0.018, 0.016, lambda p: Vector((0, -1, 0)), g.w_skirt, col, sub=4)
        for k in range(knots):
            c = pts[1].lerp(pts[3], 0.2 + 0.36 * k)
            m.blob(c, (0.028, 0.026, 0.028), g.w_skirt, col, sides=8, power=0.9)


def pouch(m, table, a_deg, z=0.95, size=(0.09, 0.055, 0.10), col="leather_mid@Patched", grow=0.055):
    """Sakwa: worek, klapa, rzemień z guzikiem i szlufka przy pasie."""
    a = math.radians(a_deg)
    q = g.surf(table, z, a, grow)
    rot = Matrix.Rotation(a, 3, "Z")
    sx, sy, sz = size
    m.blob(q, size, g.w_skirt, col, g.GEAR, sides=12, power=0.55, rot=rot)
    m.blob(q + rot @ Vector((0, -sy * 0.14, sz * 0.26)), (sx * 1.08, sy * 0.92, sz * 0.46), g.w_skirt,
           "leather_dark@Worn", g.GEAR, sides=12, power=0.5, rot=rot)
    for dz in (-0.02, 0.16):
        m.blob(q + rot @ Vector((0, -sy * 0.62, sz * dz)), (0.012, 0.010, 0.016), g.w_skirt, "bronze", g.GEAR, g.METAL, sides=6)
    m.strap([q + rot @ Vector((0, 0.0, sz * 0.45)), g.surf(table, 1.03, a, 0.030)], 0.028, 0.008,
            lambda p: rot @ Vector((0, -1, 0)), g.w_skirt, "leather_dark@Woven", sub=2)


# --- futro, łańcuch, herb -------------------------------------------------------------------------------

def fur_roll(m, path, wfn, radius=0.030, col="fur", tip="fur_tip", part=g.DRAPE, sides=8, sub=3, closed=False, tufts=True):
    """Futrzany wałek wzdłuż łamanej: nierówny przekrój i kępki włosia."""
    if LIGHT[0] == 2:
        sides, sub, tufts = min(sides, 6), min(sub, 2), False
    pts = [Vector(p) for p in path]
    if closed:
        pts.append(pts[0])
    dense = []
    for a, b in zip(pts, pts[1:]):
        for s in range(sub):
            dense.append(a.lerp(b, s / sub))
    dense.append(pts[-1])
    rings = []
    for i, q in enumerate(dense):
        d = (dense[min(i + 1, len(dense) - 1)] - dense[max(i - 1, 0)]).normalized()
        u = d.orthogonal().normalized() if abs(d.z) > 0.9 else (Vector((0, 0, 1)) - d * d.z).normalized()
        w = d.cross(u)
        ring = []
        for j in range(sides):
            a = math.tau * j / sides
            r = radius * (1.0 + 0.30 * noise.noise(Vector((q.x * 60.0 + j, q.y * 60.0, q.z * 60.0))))
            ring.append(q + (u * math.cos(a) + w * math.sin(a)) * r)
        rings.append(ring)
    m.loft(rings, wfn, col, part, cap0=not closed, cap1=not closed)
    if tufts:
        for i in range(0, len(rings) - 1, 1):
            for j in range(i % 3, sides, 3):
                base = rings[i][j]
                out = (base - dense[i]).normalized()
                m.cone(base - out * 0.006, base + out * 0.014 + Vector((0, 0, -0.022)), 0.011, wfn, tip, part, g.CLOTH, 4)


def ring_path(table, z, grow, a0=-180, a1=180, n=20, dip=0.0):
    """Łamana wokół tułowia/szyi; dip: obniżenie z przodu."""
    out = []
    for i in range(n):
        a = math.radians(a0 + (a1 - a0) * i / (n - 1))
        q = g.surf(table, z, a, grow)
        q.z -= dip * max(0.0, math.cos(a)) ** 4
        out.append(q)
    return out


def neck_fur(m, z=1.505, rx=0.15, ry=0.115, dip=0.07, radius=0.038, front_gap=0.0):
    a0 = front_gap
    path = []
    for i in range(22):
        a = math.radians(a0 + (360 - 2 * a0) * i / 21)
        path.append(Vector((rx * math.sin(a), 0.012 - ry * math.cos(a), z - dip * max(0.0, math.cos(a)) ** 3 - 0.012 * math.sin(a) ** 2)))
    fur_roll(m, path, g.w_torso, radius, sides=6 if LIGHT[0] else 8, sub=1 if LIGHT[0] else 2)


def herald_panel(m, table, levels, a0, a1, trim="gold_cloth", fold=0.004, n=9):
    """Płat tuniki w polu herbowym; dwie połowy (dla godła dzielonego), barwę nadaje gra z danych."""
    mid = (a0 + a1) / 2.0
    for lo, hi, part in ((a0, mid, g.GEAR), (mid, a1, g.CAPE)):
        rings = []
        for i, (z, gr) in enumerate(levels):
            rx, ry, cy = g.interp(table, max(z, 0.95))
            ring = g.ring_z(z, rx + gr, ry + gr, cy, n, power=0.85, a0=math.radians(lo), a1=math.radians(hi))
            for j, p in enumerate(ring):
                p.y += fold * math.sin((j + (0 if part == g.GEAR else n - 1)) * 1.9 + i * 0.3) * min(1.0, i / 2.0)
            rings.append(ring)
        wfn = lambda p: g.w_skirt(p) if p.z < 1.05 else g.w_torso(p)
        m.loft(rings, wfn, "white", part, HERB_FIELD, closed=False)
        outer = 0 if part == g.GEAR else -1
        rim(m, [r[outer] for r in rings], wfn, trim, g.DRAPE, 0.009)
        for ring in (rings[0], rings[-1]):
            rim(m, ring, wfn, trim, g.DRAPE, 0.011)


def badge(m, table, z, a_deg, grow, size, field=False, rim_col="gold_cloth", n=10):
    """Godło: naszywka z warstwy M_Herb (odmianę wybiera data/npc_villagers.json), opcjonalnie na płatku pola."""
    a = math.radians(a_deg)
    out = Vector((math.sin(a), -math.cos(a), 0.0))

    def at(u, v, lift):
        zz = z + (v - 0.5) * size
        rx = g.interp(table, max(zz, 0.95))[0]
        return g.surf(table, max(zz, 0.95), a + (u - 0.5) * size / (rx + grow), grow + lift) + Vector((0, 0, zz - max(zz, 0.95))) \
            + out * 0.002

    def wfn(p):
        return g.w_skirt(p) if p.z < 1.05 else g.w_torso(p)

    def grid(lift, mat, u0, u1, part, pad=1.0):
        cols = max(2, int(round(n * (u1 - u0))))
        ids = [[m.v(at(0.5 + (u0 + (u1 - u0) * i / cols - 0.5) * pad, 0.5 + (j / n - 0.5) * pad, lift), wfn, part)
                for i in range(cols + 1)] for j in range(n + 1)]
        for j in range(n):
            for i in range(cols):
                quad = [ids[j][i], ids[j][i + 1], ids[j + 1][i + 1], ids[j + 1][i]]
                uvs = [(u0 + (u1 - u0) * (i + di) / cols, (j + dj) / n) for di, dj in ((0, 0), (1, 0), (1, 1), (0, 1))]
                m.f(quad, "white", mat, uvs)
        return ids

    if field:
        grid(0.0, HERB_FIELD, 0.0, 0.5, g.GEAR, 1.08)
        ids = grid(0.0, HERB_FIELD, 0.5, 1.0, g.CAPE, 1.08)
        edge = [at(0.5 + (u - 0.5) * 1.08, 0.5 + (v - 0.5) * 1.08, 0.002) for u, v in
                ((0, 0), (0.25, 0), (0.5, 0), (0.75, 0), (1, 0), (1, 0.5), (1, 1), (0.75, 1), (0.5, 1), (0.25, 1), (0, 1), (0, 0.5), (0, 0))]
        rim(m, edge, wfn, rim_col, g.GEAR, 0.007)
    grid(0.004, HERB, 0.0, 1.0, g.GEAR)


def chain(m, pts, wfn, col="gold", link=0.017):
    """Łańcuch: ogniwa na przemian płasko i na sztorc."""
    link *= 1.5 if LIGHT[0] == 2 else 1.0
    pts = [Vector(p) for p in pts]
    dense = []
    for a, b in zip(pts, pts[1:]):
        k = max(1, int((b - a).length / (link * 0.82)))
        for s in range(k):
            dense.append((a.lerp(b, s / k), (b - a).normalized()))
    for i, (q, d) in enumerate(dense):
        u = Vector((0, -1, 0))
        u = (u - d * u.dot(d)).normalized()
        w = d.cross(u)
        side = w if i % 2 == 0 else u
        loop = [q + d * math.cos(t) * link * 0.55 + side * math.sin(t) * link * 0.34 for t in (math.tau * j / 6 for j in range(7))]
        nrm = u if i % 2 == 0 else w
        m.strap(loop, 0.005, 0.005, lambda p, n=nrm: n, wfn, col, g.GEAR, STEEL, sub=1)


def disc(m, centre, normal, r, col, wfn, mat=None, depth=0.008, n=16, part=g.GEAR):
    c, nr = Vector(centre), Vector(normal).normalized()
    u = nr.orthogonal().normalized()
    w = nr.cross(u)
    rings = [[c + nr * dz + (u * math.cos(math.tau * i / n) + w * math.sin(math.tau * i / n)) * rr for i in range(n)]
             for dz, rr in ((-depth, r), (0.0, r * 1.04), (depth * 0.6, r * 0.86), (depth * 0.2, r * 0.45))]
    m.loft(rings, wfn, col, part, mat or g.METAL, cap1=True)


# --- włosy i nakrycia głowy -----------------------------------------------------------------------------

def shag(m, t, col, z_low=1.66, length=0.05, n=26, grow=0.012):
    """Kosmyki na czapie włosów: czytelna fryzura zamiast gładkiego hełmu."""
    for i in range(n):
        a = math.radians(78 + (282 - 78) * i / (n - 1)) if i % 3 else math.radians(-60 + 120 * m.rng.random())
        front = math.cos(a) > 0.5
        z0 = 1.79 + m.rng.uniform(-0.01, 0.015)
        z1 = 1.765 if front else z_low + m.rng.uniform(-0.01, 0.035)
        pts = []
        for k in range(4):
            z = z0 + (z1 - z0) * k / 3
            rx, ry, cy = g.interp(t, min(z, 1.80))
            gr = grow + 0.004 + (0.006 if k == 3 else 0.0)
            aa = a + 0.10 * k * (1 if i % 2 else -1) / 3
            pts.append(Vector(((rx + gr) * math.sin(aa), cy - (ry + gr) * math.cos(aa), z)))
        m.strap(pts, 0.016, 0.009, lambda p: Vector((p.x, p.y, 0.2)).normalized(), W_HEAD, col, g.HEADGEAR, sub=2)


def tonsure(m, t, col, z_low=1.668, grow=0.009):
    """Tonsura: gruby wianek włosów dookoła (nad czołem też), czubek goły."""
    n = 34
    lift = lambda a: max(0.0, math.cos(a)) ** 3  # z przodu brzeg nad czołem, z boków schodzi do z_low

    def ring(z_back, z_front, gr, jag=0.0):
        pts = []
        for j in range(n):
            a = math.tau * j / n
            f = min(1.0, max(0.0, (math.cos(a) - 0.25) / 0.45))
            z = z_back + (z_front - z_back) * f * f * (3 - 2 * f) + jag * (j % 2)
            rx, ry, cy = g.interp(t, min(z, 1.812))
            pts.append(Vector(((rx + gr) * math.sin(a), cy - (ry + gr) * math.cos(a), z)))
        return pts

    rings = [ring(z_low, 1.752, 0.003, -0.006), ring(z_low + 0.034, 1.764, grow + 0.008),
             ring(1.752, 1.781, grow + 0.009), ring(1.779, 1.795, grow + 0.006, 0.004), ring(1.783, 1.797, 0.001)]
    m.loft(rings, W_HEAD, col, g.HEADGEAR)
    for i in range(30):  # kosmyki rozbijające gładki brzeg
        a = math.tau * i / 30 + 0.05
        f = max(0.0, math.cos(a)) ** 2
        pts = []
        for z, gr in ((1.784 + 0.008 * f, grow + 0.004), (1.752 + 0.022 * f, grow + 0.013 - 0.006 * f),
                      (1.716 + 0.044 * f - 0.008 * (i % 3) * (1 - f), grow + 0.006 - 0.003 * f)):
            rx, ry, cy = g.interp(t, z)
            pts.append(Vector(((rx + gr) * math.sin(a), cy - (ry + gr) * math.cos(a), z)))
        m.strap(pts, 0.014, 0.004, lambda p: Vector((p.x, p.y, 0.1)).normalized(), W_HEAD, col, g.HEADGEAR, sub=1)


def balding(m, t, col, z_low=1.668, grow=0.009):
    """Łysina pod czapką: cienki wieniec włosów wokół wygolonego ciemienia: czubek goły, brzegi postrzępione kosmykami."""
    rings = []
    for z, a0, gr in ((z_low, 100, grow), (1.700, 84, grow + 0.002), (1.728, 68, grow), (1.742, 54, 0.001)):
        rx, ry, cy = g.interp(t, z)
        rings.append(g.ring_z(z, rx + gr, ry + gr, cy, 28, a0=math.radians(a0), a1=math.radians(360 - a0)))
    m.loft(rings, W_HEAD, col, g.HEADGEAR, closed=False)
    for i in range(22):
        a = math.radians(80 + 200 * i / 21)
        pts = []
        for z, gr in ((1.736, 0.002), (1.708, grow + 0.003), (z_low - 0.008 - 0.006 * (i % 3), grow * 0.6)):
            rx, ry, cy = g.interp(t, z)
            pts.append(Vector(((rx + gr) * math.sin(a), cy - (ry + gr) * math.cos(a), z)))
        m.strap(pts, 0.015, 0.003, lambda p: Vector((p.x, p.y, 0.1)).normalized(), W_HEAD, col, g.HEADGEAR, sub=1)


def braid(m, pts, col, r=0.030, wfn=None):
    """Warkocz: łańcuszek zazębionych splotów."""
    wfn = wfn or v._hair_weights
    pts = [Vector(p) for p in pts]
    dense = []
    for a, b in zip(pts, pts[1:]):
        k = max(1, int((b - a).length / (r * 0.75)))
        for s in range(k):
            dense.append(a.lerp(b, s / k))
    for i, q in enumerate(dense):
        taper = 1.0 - 0.45 * i / len(dense)
        dx = r * 0.28 * (1 if i % 2 else -1)
        m.blob(q + Vector((dx, 0, 0)), (r * 1.6 * taper, r * 1.3 * taper, r * 1.7 * taper), wfn, col, g.HEADGEAR, sides=8,
               power=0.9, rot=Matrix.Rotation(0.5 if i % 2 else -0.5, 3, "Y"))
    m.blob(dense[-1] + Vector((0, 0, -r)), (r * 0.8, r * 0.8, r * 0.9), wfn, "leather_dark", g.HEADGEAR, sides=8)


def dome(m, t, levels, col, mat=g.CLOTH, n=30, centre_y=0.002):
    """Czapka/dzwon hełmu: levels = [(z, odstęp od czaszki)] od brzegu do czubka."""
    rings = []
    for z, gr in levels:
        rx, ry, cy = g.interp(t, min(z, 1.812))
        k = 1.0 if z < 1.83 else max(0.05, (levels[-1][0] + 0.012 - z) / (levels[-1][0] + 0.012 - 1.812))
        rings.append(g.ring_z(z, (rx + gr) * k, (ry + gr) * k, cy + centre_y, n))
    m.loft(rings, W_HEAD, col, g.HEADGEAR, mat, cap1=True)
    return rings


def brim(m, z, rx, ry, out, drop, col, mat=g.CLOTH, n=36, cy=0.0, wave=0.0, trim=None):
    """Rondo z grubością (kapalin, kapelusz)."""
    phase = m.rng.uniform(0, 6)
    rings = []
    for k, dz in ((0.0, 0.004), (0.55, -drop * 0.35), (1.0, -drop)):
        ring = g.ring_z(z + dz, rx + out * k, ry + out * k, cy, n)
        if wave:
            for j, p in enumerate(ring):
                p.z += wave * k * math.sin(j * math.tau / n * 3 + phase)
        rings.append(ring)
    m.loft(rings, W_HEAD, col, g.HEADGEAR, mat)
    rim(m, rings[-1] + rings[-1][:1], W_HEAD, trim or col, g.HEADGEAR, 0.010, mat)
    under = [[p - Vector((0, 0, 0.009)) for p in r] for r in rings]
    m.loft(under, W_HEAD, col, g.HEADGEAR, mat)


def coif(m, t, col, open_deg=52, grow=0.012, tie=None, neck_to=1.55):
    """Czepek/czepiec przylegający do głowy, twarz odsłonięta."""
    rings = []
    for z, gr, o in ((neck_to, 0.012, open_deg * 0.5), (1.60, grow + 0.004, open_deg * 0.85), (1.645, grow, open_deg),
                     (1.70, grow, open_deg + 6), (1.745, grow, open_deg), (1.762, grow, open_deg - 14)):
        rx, ry, cy = g.interp(t, max(z, 1.60))
        rings.append(g.ring_z(z, rx + gr, ry + gr, cy, 30, a0=math.radians(o), a1=math.radians(360 - o)))
    m.loft(rings, W_HEAD, col, g.HEADGEAR, closed=False)
    top = dome(m, t, [(1.762, grow), (1.793, grow + 0.001), (1.820, grow + 0.001), (1.838, grow * 0.3)], col, centre_y=0.0)
    edge = [r[0] for r in rings] + [p for p in _front_arc(top[0], rings[-1][0].x, rings[-1][-1].x)] + [r[-1] for r in reversed(rings)]
    rim(m, edge, W_HEAD, tie or col, g.HEADGEAR, 0.009)


def _front_arc(ring, x0, x1):
    pts = [p for p in ring if p.y < 0.0 and min(x0, x1) < p.x < max(x0, x1)]
    return sorted(pts, key=lambda p: -p.x if x0 > x1 else p.x)


def kerchief(m, t, col, knot="nape", grow=0.014):
    """Chusta na głowie: czoło zakryte do linii włosów, końce związane na karku albo pod brodą."""
    coif(m, t, col, open_deg=54 if knot == "chin" else 62, grow=grow, neck_to=1.575)
    if knot == "chin":
        rx, ry, cy = g.interp(t, 1.60)
        c = Vector((0.0, cy - ry - 0.014, 1.572))
        for s in (1, -1):
            m.strap([Vector((s * (rx + 0.018), cy - 0.02, 1.63)), Vector((s * 0.045, cy - ry + 0.002, 1.578)), c], 0.030,
                    0.012, lambda p: Vector((0, -1, 0)), W_HEAD, col, g.HEADGEAR, sub=3)
            m.strap([c, c + Vector((s * 0.035, -0.020, -0.075))], 0.028, 0.008, lambda p: Vector((0, -1, 0)), g.w_torso, col,
                    g.DRAPE, sub=3)
        m.blob(c, (0.036, 0.030, 0.028), W_HEAD, col, g.HEADGEAR, sides=8)
    else:
        c = Vector((0.0, 0.112, 1.655))
        m.blob(c, (0.055, 0.040, 0.038), W_HEAD, col, g.HEADGEAR, sides=10)
        for s in (1, -1):
            m.strap([c, c + Vector((s * 0.04, 0.02, -0.07)), c + Vector((s * 0.055, 0.03, -0.15))], 0.048, 0.010,
                    lambda p: Vector((0, 1, 0)), v._hair_weights, col, g.HEADGEAR, sub=3)


def front_hair(m, t, col, z_side=1.700):
    """Włosy z przedziałkiem, widoczne przed chustą: od czoła ku skroniom."""
    for s in (1, -1):
        for dz, w in ((0.0, 0.020), (-0.009, 0.016)):
            pts = []
            for a, z in ((2, 1.778), (24, 1.772), (44, 1.756), (58, 1.730), (68, z_side)):
                z += dz
                rx, ry, cy = g.interp(t, min(z, 1.812))
                an = math.radians(a) * s
                pts.append(Vector(((rx + 0.009) * math.sin(an), cy - (ry + 0.009) * math.cos(an), z)))
            m.strap(pts, w, 0.006, lambda p: Vector((p.x, p.y, 0.25)).normalized(), W_HEAD, col, g.HEADGEAR, sub=3)


def locks(m, t, col, z_end):
    """Luźne pasmo przy każdej skroni, od linii włosów do brody."""
    for s in (1, -1):
        pts = []
        for a, z, gr in ((38, 1.774, 0.006), (60, 1.735, 0.010), (66, 1.690, 0.012), (60, 1.640, 0.014), (66, z_end, 0.016)):
            rx, ry, cy = g.interp(t, min(max(z, 1.62), 1.812))
            an = math.radians(a) * s
            pts.append(Vector(((rx + gr) * math.sin(an), cy - (ry + gr) * math.cos(an), z)))
        m.strap(pts, 0.011, 0.005, lambda p: Vector((p.x, p.y, 0.0)).normalized(), v._hair_weights, col, g.HEADGEAR, sub=3)


def hair_cap(m, t, col, length=1.42):
    """Prosta bryła długich włosów: czapa z linią czoła i przedziałkiem, boki i plecy spływają do `length`."""
    def ring(z, gr, o, n=28):
        rx, ry, cy = g.interp(t, min(max(z, 1.62), 1.812))
        return g.ring_z(z, rx + gr, ry + gr, cy + 0.006, n, a0=math.radians(o), a1=math.radians(360 - o))

    rows = [ring(1.640, 0.016, 100), ring(1.690, 0.013, 86), ring(1.735, 0.011, 66), ring(1.762, 0.010, 50), ring(1.778, 0.010, 30)]
    m.loft(rows, v._hair_weights, col, g.HEADGEAR, closed=False)
    top = []
    for z, gr, k in ((1.778, 0.010, 1.0), (1.806, 0.012, 0.98), (1.826, 0.012, 0.78), (1.838, 0.006, 0.30)):
        rx, ry, cy = g.interp(t, min(z, 1.812))
        top.append(g.ring_z(z, (rx + gr) * k, (ry + gr) * k, cy + 0.006, 28))
    m.loft(top, W_HEAD, col, g.HEADGEAR, cap1=True)
    front_hair(m, t, col, 1.700)
    locks(m, t, col, 1.56)
    for i in range(7):  # fale na plecach
        k = (i - 3) / 3.0
        pts = [Vector((k * 0.075, 0.085 - 0.02 * k * k, 1.690)), Vector((k * 0.092 + 0.006, 0.120 - 0.02 * k * k, 1.600)),
               Vector((k * 0.100 - 0.006, 0.142 - 0.02 * k * k, 1.515)), Vector((k * 0.090 + 0.004, 0.150 - 0.02 * k * k, length))]
        m.strap(pts, 0.036, 0.014, lambda p: Vector((0, 1, 0)), v._hair_weights, col, g.HEADGEAR, sub=3)


def headband(m, t, col):
    """Wąska chustka-przepaska za linią czoła, z węzłem na karku."""
    pts = []
    for a, z in ((-180, 1.700), (-130, 1.730), (-90, 1.775), (-50, 1.812), (0, 1.826), (50, 1.812), (90, 1.775), (130, 1.730), (180, 1.700)):
        rx, ry, cy = g.interp(t, min(z, 1.812))
        an = math.radians(a)
        k = 1.0 if abs(a) > 60 else 0.55 + abs(a) / 133.0
        pts.append(Vector(((rx + 0.019) * math.sin(an) * k, cy + 0.012 - (ry + 0.019) * math.cos(an) * 0.35, z)))
    m.strap(pts, 0.036, 0.008, lambda p: Vector((p.x, p.y * 0.3, p.z - 1.72)).normalized(), W_HEAD, col, g.HEADGEAR, sub=3)


def scarf(m, t, col, knot="nape"):
    """Płócienna chusta: luźna, z fałdami, odsunięta z czoła; węzeł na karku albo luźno na piersi."""
    def ring(z, gr, o, n=30):
        rx, ry, cy = g.interp(t, min(max(z, 1.62), 1.812))
        pts = g.ring_z(z, rx + gr, ry + gr, cy + 0.006, n, a0=math.radians(o), a1=math.radians(360 - o))
        for j, p in enumerate(pts):
            f = 1.0 + 0.055 * math.sin(j * 2.3 + z * 70.0) * min(1.0, (1.80 - z) * 9.0)
            p.x *= f
            p.y = cy + (p.y - cy) * f
        return pts

    rows = [ring(*r) for r in ((1.578, 0.052, 128), (1.625, 0.040, 112), (1.675, 0.028, 94), (1.720, 0.022, 80),
                               (1.755, 0.021, 62), (1.782, 0.022, 40))]
    m.loft(rows, v._hair_weights, col, g.HEADGEAR, closed=False)
    top = []
    for z, gr in ((1.782, 0.022), (1.808, 0.025), (1.828, 0.025), (1.840, 0.012)):
        rx, ry, cy = g.interp(t, min(z, 1.812))
        k = 1.0 if z < 1.80 else 0.94 if z < 1.82 else 0.74 if z < 1.835 else 0.30
        top.append(g.ring_z(z, (rx + gr) * k, (ry + gr) * k, cy + 0.006, 30))
    m.loft(top, W_HEAD, col, g.HEADGEAR, cap1=True)
    edge = [r[0] for r in rows] + _front_arc(top[0], rows[-1][0].x, rows[-1][-1].x) + [r[-1] for r in reversed(rows)]
    rim(m, edge, v._hair_weights, col, g.HEADGEAR, 0.005)
    if knot == "nape":
        c = Vector((0.0, 0.128, 1.640))
        m.blob(c, (0.070, 0.048, 0.046), W_HEAD, col, g.HEADGEAR, sides=10)
        for s in (1, -1):
            m.strap([c, c + Vector((s * 0.050, 0.030, -0.070)), c + Vector((s * 0.085, 0.022, -0.165))], 0.058, 0.008,
                    lambda p: Vector((0, 1, 0)), v._hair_weights, col, g.HEADGEAR, sub=3)
    else:
        c = Vector((0.014, -0.112, 1.530))  # węzeł pod brodą, końce krótkie (bez skrzyżowania na piersi)
        for s in (1, -1):
            rx, ry, cy = g.interp(t, 1.625)
            m.strap([Vector((s * (rx + 0.030), cy - 0.010, 1.650)), Vector((s * 0.072, -0.066, 1.562)), c], 0.060, 0.009,
                    lambda p: Vector((p.x * 3.0, -1, -0.2)).normalized(), g.w_torso, col, g.DRAPE, sub=4)
        m.blob(c, (0.038, 0.028, 0.026), g.w_torso, col, g.DRAPE, sides=8)
        m.strap([c, c + Vector((0.010, -0.022, -0.050)), c + Vector((0.014, -0.024, -0.095))], 0.046, 0.008,
                lambda p: Vector((0, -1, 0)), g.w_torso, col, g.DRAPE, sub=3)


def veil(m, t, col, z_to=1.36, grow=0.020):
    """Welon z czubka głowy na plecy."""
    n = 17
    rings = []
    for z, half, back, gr in ((1.842, 40, 0.0, 0.004), (1.815, 70, 0.006, grow), (1.76, 88, 0.012, grow + 0.004),
                              (1.68, 90, 0.028, grow + 0.010), (1.60, 86, 0.058, 0.034), (1.50, 82, 0.098, 0.064),
                              (z_to, 76, 0.110, 0.085)):
        rx, ry, cy = g.interp(t, min(max(z, 1.62), 1.815))
        ring = g.ring_z(z, rx + gr, ry + gr, cy + back, n, a0=math.radians(180 - half), a1=math.radians(180 + half))
        for j, p in enumerate(ring):
            p.y += 0.008 * math.sin(j * 1.9) * min(1.0, (1.82 - z) / 0.2)
        rings.append(ring)
    shell(m, rings, v._hair_weights, col, g.HEADGEAR, closed=False, edges=(False, True), thick=0.007)


def spectacles(m, col="iron"):
    """Okulary nitowane na nosie (bez zauszników)."""
    y = -0.122
    for s in (1, -1):
        c = Vector((s * 0.033, y, 1.699))
        loop = [c + Vector((0.020 * math.cos(a), 0, 0.016 * math.sin(a))) for a in (math.tau * i / 12 for i in range(13))]
        m.strap(loop, 0.004, 0.004, lambda p: Vector((0, -1, 0)), W_HEAD, col, g.HEADGEAR, STEEL, sub=1)
    m.strap([Vector((-0.014, y, 1.703)), Vector((0, y - 0.004, 1.712)), Vector((0.014, y, 1.703))], 0.005, 0.004,
            lambda p: Vector((0, -1, 0)), W_HEAD, col, g.HEADGEAR, STEEL, sub=1)


# --- zbroja płytowa -------------------------------------------------------------------------------------

def plate_torso(m, table, col="steel"):
    levels = ((1.075, 0.012), (1.12, 0.016), (1.18, 0.022), (1.26, 0.028), (1.34, 0.030), (1.41, 0.025), (1.46, 0.014),
              (1.495, 0.004))
    rings = []
    for z, gr in levels:
        rx, ry, cy = g.interp(table, z)
        ring = g.ring_z(z, rx + gr, ry + gr, cy, 26, power=0.88)
        for p in ring:  # łagodna grań napierśnika
            if p.y < cy:
                p.y -= 0.014 * math.exp(-(p.x / 0.045) ** 2) * math.exp(-((z - 1.27) / 0.13) ** 2)
        rings.append(ring)
    m.loft(rings, g.w_torso, col, g.GEAR, STEEL)
    for ring in (rings[0], rings[-1]):
        rim(m, ring + ring[:1], g.w_torso, col, g.GEAR, 0.012, STEEL)
    for a in (-62, 62, -118, 118):
        for z in (1.16, 1.36):
            q = g.surf(table, z, math.radians(a), 0.032)
            m.blob(q, (0.014, 0.014, 0.014), g.w_torso, "bronze", g.GEAR, g.METAL, sides=4)
    for i in range(4):  # folgi fartucha
        z = 1.075 - i * 0.045
        out = 0.020 + i * 0.016
        rs = []
        for dz, gr in ((0.0, out - 0.006), (-0.030, out + 0.008), (-0.058, out + 0.012)):
            rx, ry, cy = g.interp(table, max(z + dz, 0.95))
            rs.append(g.ring_z(z + dz, rx + gr, ry + gr, cy, 26, power=0.88))
        m.loft(rs, g.w_skirt, col, g.GEAR, STEEL)
        rim(m, rs[-1] + rs[-1][:1], g.w_skirt, col, g.GEAR, 0.009, STEEL)


def tassets(m, table, col="steel"):
    for a0, a1 in ((10, 56), (-56, -10)):
        for i, (z0, z1) in enumerate(((0.91, 0.84), (0.855, 0.785), (0.80, 0.72))):
            panel(m, table, [(z0, 0.062 + i * 0.008), (z1, 0.080 + i * 0.008)], col, a0 + i * 3, a1 - i * 3, 5,
                  mat=STEEL, part=g.GEAR)


def plate_limbs(m, col="steel", mail_gap=True):
    """Obojczyki-naramienniki, opachy, nałokietki, zarękawia, rękawice, nabiodrki, nakolanki, nagolennice."""
    p = cur()
    for s, name in ((1, "L"), (-1, "R")):
        wa = lambda q, n=name: g.w_arm(q, n)
        for i in range(3):
            x0 = 0.150 + i * 0.048
            r = 0.110 - i * 0.012
            rings = [[Vector((s * x, 0.052 + math.cos(a) * r * k, 1.444 + math.sin(a) * r * k))
                      for a in (math.radians(-35 + 250 * j / 12) for j in range(13))]
                     for x, k in ((x0, 0.90), (x0 + 0.014, 1.04), (x0 + 0.050, 1.03), (x0 + 0.064, 0.96))]
            m.loft(rings, wa, col, g.GEAR, STEEL, closed=False)
            rim(m, rings[-1], wa, "gold" if i == 2 else col, g.GEAR, 0.010, STEEL)
            m.blob(Vector((s * (x0 + 0.032), 0.052, 1.444 + r * 1.04)), (0.014, 0.014, 0.012), wa, "bronze", g.GEAR, g.METAL, sides=4)
    arm_tube(m, [(x, hb.arm_radius(p, x, 0.016)) for x in (0.27, 0.31, 0.36, 0.42)], col, g.GEAR, STEEL, edges=(True, True), sides=11)
    r = hb.arm_radius(p, 0.466, 0.020)
    arm_tube(m, [(0.425, r - 0.006), (0.445, r + 0.010), (0.468, r + 0.018), (0.492, r + 0.010), (0.512, r - 0.004)], col, g.GEAR, STEEL, sides=11)
    arm_tube(m, [(0.520, hb.arm_radius(p, 0.52, 0.016)), (0.58, hb.arm_radius(p, 0.58, 0.017)),
                 (0.64, hb.arm_radius(p, 0.64, 0.014)), (0.695, hb.arm_radius(p, 0.695, 0.012))], col, g.GEAR, STEEL, edges=(True, True), sides=11)
    arm_tube(m, [(0.69, hb.arm_radius(p, 0.69, 0.020)), (0.715, hb.arm_radius(p, 0.715, 0.016)),
                 (0.742, hb.arm_radius(p, 0.74, 0.010))], col, g.GEAR, STEEL, edges=(True, False), sides=11)
    for s, name in ((1, "L"), (-1, "R")):
        wl = lambda q, n=name: g.w_leg(q, n)
        wa = lambda q, n=name: g.w_arm(q, n)
        disc(m, (s * 0.470, 0.112, 1.441), (0, 1, 0), 0.040, col, wa, STEEL)
        for x in (0.765, 0.795, 0.825):  # folgi na wierzchu dłoni
            ring = [Vector((s * (x + dx), 0.062 + math.cos(a) * 0.049, 1.442 + math.sin(a) * 0.024))
                    for dx, a in ((0, math.radians(20 + 140 * j / 8)) for j in range(9))]
            m.strap(ring, 0.028, 0.008, lambda q: Vector((0, 0, 1)), core_hand(name), col, g.HAND, STEEL, sub=1)
        _leg_plate(m, p, s, wl, col, 0.60, 0.90, (0, 1))
        _leg_plate(m, p, s, wl, col, 0.13, 0.47, None)
        # Nakolannik z muszlą.
        rs = [hb.leg_ring(p, s, z, gr, 18) for z, gr in ((0.475, 0.016), (0.50, 0.030), (0.535, 0.038), (0.57, 0.030), (0.595, 0.016))]
        m.loft(rs, wl, col, g.GEAR, STEEL)
        c = g.leg_center(s, 0.535)
        disc(m, (c.x + s * (hb.leg_radius(p, 0.535, 0.038)), c.y - 0.012, 0.535), (s, -0.25, 0), 0.036, col, wl, STEEL)
        for y, zt, hw in ((-0.055, 0.112, 0.064), (-0.095, 0.096, 0.066), (-0.135, 0.086, 0.066), (-0.175, 0.078, 0.064)):
            cx = s * 0.093
            arch = [Vector((cx + x * hw, y, z)) for x, z in ((-1.0, 0.03), (-0.8, zt * 0.82), (-0.35, zt), (0.35, zt), (0.8, zt * 0.82), (1.0, 0.03))]
            m.strap(arch, 0.040, 0.008, lambda q, cx=cx: Vector((q.x - cx, 0, q.z - 0.02)).normalized(), wl, col, g.GEAR, STEEL, sub=1)


def core_hand(name):
    return g.rigid("DEF-hand." + name)


def _leg_plate(m, p, s, wfn, col, z0, z1, _front):
    zs = [z0 + (z1 - z0) * i / 6 for i in range(7)]
    rings = [hb.leg_ring(p, s, z, 0.018, 14) for z in zs]
    m.loft(rings, wfn, col, g.GEAR, STEEL)
    for ring in (rings[0], rings[-1]):
        rim(m, ring + ring[:1], wfn, col, g.GEAR, 0.010, STEEL)
    for k in (1, 5):
        r2 = hb.leg_ring(p, s, zs[k], 0.024, 14)
        m.strap(r2 + r2[:1], 0.022, 0.008, lambda q: Vector((q.x - s * 0.09, q.y, 0)).normalized(), wfn, "leather_dark@Woven", g.GEAR, sub=1)


def sallet(m, t, col="steel"):
    """Łebka z okapem na kark i podniesioną zasłoną (twarz odsłonięta, bez wzmocnień w kształcie krzyża)."""
    rings = []
    for z, gr, o in ((1.738, 0.018, 48), (1.765, 0.024, 0)):
        rx, ry, cy = g.interp(t, z)
        rings.append((z, rx + gr, ry + gr, cy))
    dome(m, t, [(1.750, 0.022), (1.778, 0.027), (1.805, 0.027), (1.830, 0.022), (1.850, 0.014), (1.862, 0.008)], col, STEEL)
    low = []
    for z, gr, flare in ((1.755, 0.022, 0.0), (1.700, 0.024, 0.004), (1.645, 0.026, 0.014), (1.605, 0.032, 0.038)):
        rx, ry, cy = g.interp(t, max(z, 1.66))
        ring = g.ring_z(z, rx + gr, ry + gr, cy, 25, a0=math.radians(74), a1=math.radians(286))
        for j, q in enumerate(ring):
            q.y += flare * math.exp(-((j - 12) / 5.0) ** 2) * 1.4
            q.z -= flare * math.exp(-((j - 12) / 6.0) ** 2)
        low.append(ring)
    shell(m, low, W_HEAD, col, g.HEADGEAR, STEEL, closed=False, edges=(False, True), thick=0.010)
    # Podniesiona zasłona nad czołem.
    visor = []
    for z, gr, half in ((1.768, 0.030, 66), (1.795, 0.040, 60), (1.830, 0.040, 48), (1.856, 0.030, 34)):
        rx, ry, cy = g.interp(t, min(z, 1.80))
        visor.append(g.ring_z(z, rx + gr, ry + gr, cy - 0.004, 19, a0=math.radians(-half), a1=math.radians(half)))
    shell(m, visor, W_HEAD, col, g.HEADGEAR, STEEL, closed=False, thick=0.008)
    for s in (1, -1):
        rx = g.interp(t, 1.77)[0]
        disc(m, (s * (rx + 0.032), -0.012, 1.772), (s, 0, 0), 0.016, "bronze", W_HEAD, part=g.HEADGEAR)


# --- broń i narzędzia ------------------------------------------------------------------------------------

def rod(m, pts, r, col, wfn, part=g.GEAR, mat=g.CLOTH, sides=8, radii=None):
    pts = [Vector(p) for p in pts]
    rings = []
    for i, q in enumerate(pts):
        d = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]).normalized()
        u = d.orthogonal().normalized()
        w = d.cross(u)
        rr = radii[i] if radii else r
        rings.append([q + (u * math.cos(math.tau * j / sides) + w * math.sin(math.tau * j / sides)) * rr for j in range(sides)])
    m.loft(rings, wfn, col, part, mat, cap0=True, cap1=True)


def sword(m, table, side=1):
    """Miecz w pochwie u pasa; jelec wygięty w łuk (bez sylwetki krzyża)."""
    hip = g.surf(table, 0.99, math.radians(100 * side), 0.075)
    d = Vector((side * 0.10, 0.34, -0.93)).normalized()
    wfn = g.rigid("DEF-hips")
    n = Vector((side, 0, 0))
    m.strap([hip, hip + d * 0.40, hip + d * 0.80], 0.052, 0.026, lambda q: n, wfn, "leather_dark@Worn", sub=3)
    m.strap([hip + d * 0.76, hip + d * 0.86], 0.040, 0.032, lambda q: n, wfn, "bronze", mat=g.METAL, sub=1)
    u = (Vector((0, 1, 0)) - d * d.y).normalized()
    guard = [hip + u * k * 0.085 - d * (0.012 - 0.045 * k * k) for k in (-1.0, -0.6, -0.2, 0.2, 0.6, 1.0)]
    rod(m, guard, 0.010, "steel", wfn, mat=STEEL, radii=[0.007, 0.010, 0.013, 0.013, 0.010, 0.007])
    grip = [hip - d * k for k in (0.02, 0.06, 0.11, 0.15)]
    rod(m, grip, 0.016, "leather_dark@Woven", wfn, radii=[0.017, 0.015, 0.016, 0.014])
    disc(m, hip - d * 0.175, n, 0.027, "bronze", wfn, depth=0.014)
    m.strap([g.surf(table, 1.03, math.radians(100 * side), 0.028), hip + d * 0.06], 0.030, 0.012, lambda q: n, wfn,
            "leather_dark@Woven", sub=2)


def axe_head(m, top, d, face, wfn, size=1.0):
    """Głowa topora na końcu trzonka: top = osada, d = oś trzonka, face = kierunek ostrza."""
    d, face = d.normalized(), (face - d * face.dot(d)).normalized()
    side = d.cross(face)
    prof = ((0.000, 0.040, -0.035), (0.050, 0.030, -0.030), (0.095, 0.052, -0.058), (0.125, 0.062, -0.085))
    rings = []
    for out, up, down in prof:
        th = 0.020 * size * max(0.10, 1.0 - out / 0.13)
        c = top + face * out * size
        rings.append([c + d * up * size + side * th, c + d * up * size - side * th,
                      c + d * down * size - side * th, c + d * down * size + side * th])
    m.loft(rings, wfn, "steel", g.GEAR, STEEL, cap0=True, cap1=True)
    m.blob(top - face * 0.028 * size, (0.046 * size, 0.046 * size, 0.046 * size), wfn, "iron_dark", g.GEAR, g.METAL, sides=8)


def belt_axe(m, table, a_deg=-62):
    wfn = g.rigid("DEF-hips")
    a = math.radians(a_deg)
    top = g.surf(table, 1.075, a, 0.070)
    d = Vector((math.sin(a) * 0.12, 0.10, -1.0)).normalized()
    rod(m, [top + d * k for k in (-0.02, 0.15, 0.32, 0.46)], 0.017, "wood", wfn, radii=[0.017, 0.015, 0.017, 0.021])
    face = Vector((math.cos(a), math.sin(a), 0))  # ostrze wzdłuż pasa, płasko do ciała
    axe_head(m, top, d, face, wfn, 0.95)


def load_poses(rig_path, clips):
    """Macierze dłoni w wybranych klipach: rekwizyt w ręku buduje się w pozie, a zapisuje w pozie spoczynkowej."""
    g.load_rig()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=rig_path)
    arm = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    arm.animation_data_create()
    for clip in clips:
        act = bpy.data.actions.get(clip) or bpy.data.actions.get(clip + "_Loop")
        if act is None:
            matches = [a for a in bpy.data.actions if a.name.startswith(clip + "_Loop") or a.name == clip]
            act = matches[0]
        arm.animation_data.action = act
        if hasattr(arm.animation_data, "action_slot") and act.slots:
            arm.animation_data.action_slot = act.slots[0]
        bpy.context.scene.frame_set(int(act.frame_range[0]) + 2)
        bpy.context.view_layer.update()
        for bone in ("DEF-hand.L", "DEF-hand.R"):
            posed = arm.matrix_world @ arm.pose.bones[bone].matrix
            rest = arm.matrix_world @ arm.data.bones[bone].matrix_local
            _POSES[(clip, bone[-1])] = (posed.copy(), rest.copy())
        s = ["%s %s" % (b, tuple(round(c, 3) for c in _POSES[(clip, b)][0].translation)) for b in ("L", "R")]
        print("POSE", clip, s)


class Held:
    """Rekwizyt trzymany w dłoni `side` w klipie `clip`: punkty podaje się w przestrzeni pozy (świat)."""

    def __init__(self, m, side: str, clip: str = "Idle"):
        self.m, self.side = m, side
        posed, rest = _POSES[(clip, side)]
        s = 1.0 if side == "L" else -1.0
        self.palm = posed @ (rest.inverted() @ Vector((s * 0.800, 0.058, 1.425)))
        self.back = rest @ posed.inverted()
        self.wfn = g.rigid("DEF-hand." + side)
        self.first = len(m.verts)

    def done(self):
        for i in range(self.first, len(self.m.verts)):
            self.m.verts[i] = self.back @ self.m.verts[i]


def staff(m, side, top=1.75, lean=(0.10, -0.12), r=0.019, clip="Idle"):
    """Drzewce od ziemi przez dłoń; zwraca (Held, punkt szczytu, oś)."""
    h = Held(m, side, clip)
    s = 1.0 if side == "L" else -1.0
    d = Vector((s * lean[0], lean[1], 1.0)).normalized()
    low = h.palm - d * ((h.palm.z - 0.03) / d.z)
    high = h.palm + d * ((top - h.palm.z) / d.z)
    pts = [low.lerp(high, k / 8) for k in range(9)]
    for i in range(1, 8):
        pts[i] += Vector((m.rng.uniform(-0.003, 0.003), m.rng.uniform(-0.003, 0.003), 0))
    rod(m, pts, r, "wood", h.wfn)
    return h, high, d


def spear(m, side="R", clip="Idle"):
    h, tip, d = staff(m, side, 1.98, (0.09, -0.10), 0.018, clip)
    rod(m, [tip - d * 0.06, tip + d * 0.02], 0.024, "iron", h.wfn, mat=g.METAL)
    u = d.orthogonal().normalized()
    w = d.cross(u)
    rings = [[tip + d * k + u * a * 0.5, tip + d * k + w * b * 0.5, tip + d * k - u * a * 0.5, tip + d * k - w * b * 0.5]
             for k, a, b in ((0.02, 0.040, 0.014), (0.09, 0.070, 0.016), (0.20, 0.040, 0.010), (0.27, 0.004, 0.003))]
    m.loft(rings, h.wfn, "steel", g.GEAR, STEEL, cap0=True, cap1=True)
    h.done()


def pitchfork(m, side="R", clip="Idle"):
    h, tip, d = staff(m, side, 1.55, (0.14, -0.14), 0.019, clip)
    u = Vector((1, 0, 0)) - d * d.x
    u.normalize()
    rod(m, [tip + u * k * 0.11 + d * 0.02 for k in (-1, -0.5, 0, 0.5, 1)], 0.015, "wood", h.wfn)
    for k in (-1, 0, 1):
        base = tip + u * k * 0.10 + d * 0.02
        rod(m, [base, base + d * 0.14 + u * k * 0.012, base + d * 0.30 - u * k * 0.006], 0.011, "wood", h.wfn,
            radii=[0.013, 0.011, 0.003])
    h.done()


def sickle(m, side="R", clip="Idle"):
    h = Held(m, side, clip)
    q = h.palm
    rod(m, [q + Vector((0, 0.06, 0.01)), q + Vector((0, -0.01, 0.0)), q + Vector((0, -0.07, -0.01))], 0.017, "wood", h.wfn)
    start = q + Vector((0, -0.08, -0.01))
    pts = [start + Vector((0, -0.13 * math.sin(a), -0.13 * (1 - math.cos(a)))) for a in (math.radians(k) for k in range(0, 226, 25))]
    for i, (a, b) in enumerate(zip(pts, pts[1:])):
        w = 0.030 * (1.0 - i / len(pts) * 0.85)
        m.strap([a, b], w, 0.006, lambda p: Vector((1, 0, 0)), h.wfn, "steel", g.GEAR, STEEL, sub=1)
    h.done()


def basket(m, side="L", clip="Idle", content="herb"):
    """Kosz z kabłąkiem w dłoni, z zawartością."""
    h = Held(m, side, clip)
    q = h.palm + Vector((0, 0, -0.012))
    s = 1.0 if side == "L" else -1.0
    c = q + Vector((s * 0.035, 0, -0.27))
    rings = []
    for z, r in ((-0.085, 0.085), (-0.05, 0.110), (0.0, 0.125), (0.05, 0.135), (0.062, 0.140)):
        rings.append([c + Vector((math.cos(a) * r, math.sin(a) * r * 1.15, z)) for a in (math.tau * i / 22 for i in range(22))])
    m.loft(rings, h.wfn, "straw", g.GEAR, cap0=True)
    for ring in (rings[1], rings[3], rings[4]):
        m.strap(ring + ring[:1], 0.016, 0.012, lambda p, c=c: Vector((p.x - c.x, p.y - c.y, 0)).normalized(), h.wfn, "wood", sub=1)
    arc = [c + Vector((0, math.cos(a) * 0.150, 0.055 + math.sin(a) * (q.z - c.z - 0.055))) for a in (math.radians(k) for k in range(0, 181, 20))]
    rod(m, arc, 0.010, "wood", h.wfn)
    for i in range(9):
        a = i * 2.4
        pos = c + Vector((math.cos(a) * 0.07 * (i % 3) / 2, math.sin(a) * 0.08 * (i % 3) / 2, 0.045))
        if content == "herb":
            m.blob(pos, (0.07, 0.06, 0.045), h.wfn, ["olive", "habit_green", "moss"][i % 3], g.GEAR, sides=7)
        else:
            m.blob(pos, (0.062, 0.062, 0.050), h.wfn, ["turnip", "linen", "rust"][i % 3], g.GEAR, sides=9, power=0.9)
    h.done()


def jug(m, side="R", clip="Idle"):
    h = Held(m, side, clip)
    s = 1.0 if side == "L" else -1.0
    c = h.palm + Vector((s * 0.02, -0.02, -0.15))
    rings = [[c + Vector((math.cos(a) * r, math.sin(a) * r, z)) for a in (math.tau * i / 18 for i in range(18))]
             for z, r in ((-0.11, 0.050), (-0.075, 0.082), (-0.02, 0.088), (0.04, 0.062), (0.085, 0.036), (0.125, 0.044), (0.135, 0.040))]
    m.loft(rings, h.wfn, "clay_pot", g.GEAR, cap0=True)
    rod(m, [c + Vector((0, 0, 0.12)), h.palm + Vector((0, 0, 0.012)), c + Vector((s * 0.0, -0.11, 0.045)), c + Vector((0, -0.07, 0.0))],
        0.013, "clay_pot", h.wfn)
    h.done()


def book(m, side="L", clip="Idle", col="leather@Worn", size=(0.055, 0.19, 0.25)):
    """Oprawna księga trzymana u boku."""
    h = Held(m, side, clip)
    s = 1.0 if side == "L" else -1.0
    c = h.palm + Vector((s * 0.005, -0.02, 0.085))
    tx, ty, tz = size
    for dx, grow, colour in ((0.0, -0.012, "parchment"), (tx * 0.5, 0.0, col), (-tx * 0.5, 0.0, col)):
        rows = []
        for z in (-tz / 2 - grow, tz / 2 + grow):
            w = 0.012 if dx else tx - 0.014
            rows.append([c + Vector((dx - w / 2, -ty / 2 - grow, z)), c + Vector((dx + w / 2, -ty / 2 - grow, z)),
                         c + Vector((dx + w / 2, ty / 2 + grow, z)), c + Vector((dx - w / 2, ty / 2 + grow, z))])
        m.loft(rows, h.wfn, colour, g.GEAR, cap0=True, cap1=True)
    rod(m, [c + Vector((0, ty / 2, -tz / 2)), c + Vector((0, ty / 2, tz / 2))], tx * 0.55, col, h.wfn)
    for dz in (-0.07, 0.0, 0.07):
        m.strap([c + Vector((-tx * 0.62, ty / 2 + 0.012, dz)), c + Vector((tx * 0.62, ty / 2 + 0.012, dz))], 0.016, 0.014,
                lambda p: Vector((0, 1, 0)), h.wfn, "leather_dark@Woven", sub=1)
    for dz in (-0.09, 0.09):
        m.strap([c + Vector((-tx * 0.56, -ty / 2 - 0.004, dz)), c + Vector((tx * 0.56, -ty / 2 - 0.004, dz))], 0.018, 0.008,
                lambda p: Vector((0, -1, 0)), h.wfn, "bronze", g.GEAR, g.METAL, sub=1)
    h.done()


def herbs(m, at, wfn, n=14, length=0.16, seed=0):
    """Wiązka ziół: łodygi z listkami, przewiązana sznurkiem, zwisa w dół."""
    at = Vector(at)
    for i in range(n):
        a = math.tau * i / n + seed
        sp = 0.028 + 0.016 * (i % 3)
        end = at + Vector((math.cos(a) * sp, math.sin(a) * sp * 0.6, -length * (0.75 + 0.3 * m.rng.random())))
        rod(m, [at + Vector((math.cos(a) * 0.008, math.sin(a) * 0.008, 0.03)), at.lerp(end, 0.5), end], 0.003, "habit_green", wfn, sides=4)
        for k in (0.55, 0.72, 0.88, 1.0):  # płaskie listki (dwustronne), po cztery trójkąty
            c = at.lerp(end, k)
            side = Vector((-math.sin(a), math.cos(a), 0.0)) * 0.013
            tip = c + Vector((math.cos(a) * 0.006, math.sin(a) * 0.006, -0.024))
            top = c + Vector((0, 0, 0.012))
            colour = ["olive", "moss", "habit_green"][(i + int(k * 7)) % 3]
            for order in (1, -1):
                pts = [top, c + side * order, tip, c - side * order]
                m.f([m.v(q, wfn, g.GEAR) for q in pts], colour)
    m.strap([at + Vector((math.cos(a) * 0.020, math.sin(a) * 0.020, 0)) for a in (math.tau * j / 8 for j in range(9))], 0.012, 0.010,
            lambda p: Vector((p.x - at.x, p.y - at.y, 0)).normalized(), wfn, "sack", sub=1)


def ladle(m, side="R", clip="Idle"):
    h = Held(m, side, clip)
    q = h.palm
    end = q + Vector((0, -0.27, -0.10))
    rod(m, [q + Vector((0, 0.05, 0.02)), q, q.lerp(end, 0.5), end], 0.012, "wood", h.wfn)
    rings = [[end + Vector((math.cos(a) * r, math.sin(a) * r - 0.035, z)) for a in (math.tau * i / 14 for i in range(14))]
             for z, r in ((-0.040, 0.020), (-0.028, 0.040), (0.0, 0.050))]
    m.loft(rings, h.wfn, "wood", g.GEAR, cap0=True)
    rim(m, rings[-1] + rings[-1][:1], h.wfn, "wood", g.GEAR, 0.010)
    h.done()


def cloak(m, col, z_bottom, half_top=0.21, half_bottom=0.34, clasp="bronze", hem=None, link=None):
    """Płaszcz na plecach z fałdami, spięty na piersi."""
    g.add_cloak(m, col, z_bottom, half_top, half_bottom, 0.015)
    pts = []
    for s in (1, -1):
        q = Vector((s * 0.115, -0.108, 1.452))
        disc(m, q, (s * 0.25, -1, 0.2), 0.024, clasp, g.w_torso)
        m.strap([Vector((s * 0.20, 0.055, 1.515)), Vector((s * 0.165, -0.055, 1.505)), q], 0.026, 0.010,
                lambda p: Vector((p.x * 0.3, -0.5, 1)).normalized(), g.w_torso, "leather_dark@Woven", sub=3)
        pts.append(q)
    chain(m, [pts[0], Vector((0, -0.150, 1.395)), pts[1]], g.w_torso, clasp, link or (0.028 if LIGHT[0] else 0.014))


def scapular(m, table, col, z_bottom=0.34, half=0.115, grow=0.040, trim=None):
    """Szkaplerz: dwa płaty (przód i tył) od barków po łydki."""
    for front in (True, False):
        sgn = -1.0 if front else 1.0
        rows = []
        for z, gr in ((1.505, 0.012), (1.47, 0.024), (1.40, grow - 0.006), (1.30, grow - 0.006), (1.15, grow - 0.004), (1.02, grow + 0.008),
                      (0.85, 0.085), (0.65, 0.105), (0.48, 0.118), (z_bottom, 0.128)):
            rx, ry, cy = g.interp(table, max(z, 0.95))
            w = half * (0.80 if z > 1.45 else 1.0)
            rows.append([Vector((w * k, cy + sgn * ((ry + gr) * math.sqrt(max(0.15, 1.0 - (w * k / (rx + gr)) ** 2))), z))
                         for k in (-1.0, -0.6, -0.2, 0.2, 0.6, 1.0)])
        shell(m, rows, lambda p: g.w_skirt(p) if p.z < 1.05 else g.w_torso(p), col, closed=False, edges=(False, True), trim=trim, thick=0.009)


def cowl(m, col, up, t=None, inner=None, z_bottom=1.36):
    """Kaptur mnisi: kołnierz na barkach; kaptur na głowie (up) albo zwinięty na plecach."""
    g.add_capelet(m, col, z_bottom=z_bottom, width=0.93, neck=cur().neck + 0.030, ragged=0.004, seed=5)
    if up:
        g.add_hood(m, t, col, inner or col, True)
        return
    g.add_hood(m, t, col, inner or col, False)
    path = []
    for i in range(19):
        a = math.radians(-160 + 320 * i / 18)
        path.append(Vector((0.098 * math.sin(a), 0.018 + 0.092 * math.cos(a), 1.545 - 0.045 * (1 - math.cos(a)))))
    rod(m, path, 0.026, col, g.w_torso, g.DRAPE, sides=8, radii=[0.012 + 0.020 * math.sin(math.pi * i / 18) for i in range(19)])
