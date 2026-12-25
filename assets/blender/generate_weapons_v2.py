# Generator broni gracza v2 (low poly, dark fantasy) - sztylet, miecz 1H, miecz 2H (claymore), topór.
# Uruchomienie: blender -b --python assets/blender/generate_weapons_v2.py [-- --preview <katalog>]
# Konwencja osi (Blender, eksport Y-up): ostrze wzdłuż +Z (glTF +Y), krawędź tnąca / ostrze topora w +Y
# (glTF -Z, czyli "do przodu"), grubość płazu w X. Punkt (0,0,0) = GripRight (chwyt głównej dłoni).
# Ścieżki wyjściowe nie mogą się zmienić: assets/models/{dagger,sword_1h,sword_2h,axe}.glb.
import math
import os
import sys

import bpy
import bmesh
from mathutils import Vector
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import generate_dark_fantasy_models_pbr as pbr  # noqa: E402  (tekstury, materiały, loft, markery, eksport)

PROJECT_DIR = "/home/bartevsz/echoes-of-astoria"
MODELS_DIR = os.path.join(PROJECT_DIR, "assets", "models")
WEAPON_TEX_DIR = os.path.join(PROJECT_DIR, "assets", "textures", "weapons")
os.makedirs(WEAPON_TEX_DIR, exist_ok=True)
pbr.TEX_DIR = WEAPON_TEX_DIR  # tekstury broni v2 trafiają do assets/textures/weapons/

# ================================================================ tekstury v2 (numpy)
# Konwencja UV: oś V (pion tekstury) = oś broni (Z) -> słoje drewna i szlif stali biegną w pionie,
# pasy oplotu po skosie. Wszystkie mapy kafelkowalne, bez okresowych prążków.


def _fnoise(size, sx, sy, seed):
    """Kafelkowalny szum (filtr gaussowski w dziedzinie częstotliwości). sx/sy = długość korelacji w px."""
    r = np.random.default_rng(seed)
    w = r.standard_normal((size, size))
    fy = np.fft.fftfreq(size)[:, None]
    fx = np.fft.fftfreq(size)[None, :]
    filt = np.exp(-2.0 * (np.pi ** 2) * ((fx * sx) ** 2 + (fy * sy) ** 2))
    n = np.real(np.fft.ifft2(np.fft.fft2(w) * filt))
    n -= n.mean()
    return n / (n.std() + 1e-9)


def _normal_from_height(h, strength):
    dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 0.5 * strength
    dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 0.5 * strength
    n = np.stack([-dx, -dy, np.ones_like(h)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    return n * 0.5 + 0.5


def _save(path, rgb, srgb=True):
    size = rgb.shape[0]
    if rgb.ndim == 2:
        rgb = np.repeat(rgb[..., None], 3, -1)
    rgba = np.concatenate([np.clip(rgb, 0, 1), np.ones((size, size, 1))], -1).astype(np.float32)
    name = os.path.basename(path)
    img = bpy.data.images.new(name, size, size, alpha=False, float_buffer=False)
    if not srgb:
        img.colorspace_settings.name = "Non-Color"
    img.pixels.foreach_set(rgba.ravel())
    img.filepath_raw = path
    img.file_format = "PNG"
    img.save()
    bpy.data.images.remove(img)
    return path


def _lin(c):
    """sRGB -> liniowe (bpy zapisuje bufor 8-bit jako sRGB dla obrazów kolorowych)."""
    return np.array(c, dtype=np.float64)


def _scratches(size, count, length, seed, vertical=True):
    """Krótkie, nieregularne rysy (głównie wzdłuż V) - zawijane, więc kafelkowalne."""
    r = np.random.default_rng(seed)
    m = np.zeros((size, size))
    for _ in range(count):
        x, y = r.uniform(0, size, 2)
        ang = (np.pi / 2 if vertical else 0) + r.normal(0, 0.12)
        L = r.uniform(0.3, 1.0) * length
        t = np.linspace(0, L, int(L) + 2)
        xs = (x + np.cos(ang) * t).astype(int) % size
        ys = (y + np.sin(ang) * t).astype(int) % size
        m[ys, xs] = np.maximum(m[ys, xs], r.uniform(0.3, 1.0))
    return m


def _write_set(d, prefix, alb, rough, height, nstr, metal=None):
    out = {
        "albedo": _save(os.path.join(d, f"{prefix}_albedo.png"), alb),
        "roughness": _save(os.path.join(d, f"{prefix}_roughness.png"), rough, False),
        "normal": _save(os.path.join(d, f"{prefix}_normal.png"), _normal_from_height(height, nstr), False),
    }
    if metal is not None:
        out["metallic"] = _save(os.path.join(d, f"{prefix}_metallic.png"), metal, False)
    return out


def _steel_set(d, prefix, size, grey, r_lo, r_hi, seed, scale_marks=0.0, nstr=0.35):
    """Prawdziwa kuta stal: metallic=1, jasnoszare albedo, cała praca w mapie roughness."""
    brush = _fnoise(size, 0.5, 60, seed) * 0.6 + _fnoise(size, 1.5, 160, seed + 1) * 0.4   # szlif wzdłuż V
    dull = np.clip(_fnoise(size, 70, 70, seed + 2) - 1.2, 0, 1)                            # matowe plamy / lekka oksydacja
    sc = _scratches(size, 300, size * 0.07, seed + 3)
    nick = _scratches(size, 25, size * 0.01, seed + 4, vertical=False)
    forge = np.clip(_fnoise(size, 25, 25, seed + 5) * 0.5 + 0.5, 0, 1) * scale_marks
    v = grey + brush * 0.012 + sc * 0.03 - dull * 0.04 - forge * 0.05
    alb = np.stack([v * 0.97, v * 0.99, v * 1.03], -1)
    rough = np.clip((r_lo + r_hi) / 2 + brush * (r_hi - r_lo) * 0.35 + dull * 0.18 + forge * 0.08 + sc * 0.06, 0.1, 0.6)
    return _write_set(d, prefix, alb, rough, -sc * 0.4 - nick * 0.8, nstr, np.ones((size, size)))


def steel(d):
    return _steel_set(d, "weapon_forged_steel", 1024, 0.72, 0.30, 0.45, 1)


def edge_steel(d):
    return _steel_set(d, "weapon_edge_steel", 512, 0.78, 0.15, 0.24, 11, nstr=0.25)


def dark_steel(d):
    # ostrze topora: ta sama prawdziwa stal, nieco ciemniejsza i matowsza z delikatną zgorzeliną kuźniczą
    return _steel_set(d, "weapon_dark_steel", 1024, 0.64, 0.38, 0.50, 21, scale_marks=1.0, nstr=0.4)


def bronze(d, size=512):
    low = _fnoise(size, 50, 50, 31)
    mid = _fnoise(size, 10, 10, 32)
    grime = np.clip(_fnoise(size, 25, 25, 33) * 0.8 + 0.2, 0, 1)            # ciemny brud w zagłębieniach
    worn = np.clip(_fnoise(size, 18, 18, 34) - 0.9, 0, 1)                   # wytarte, jasne miejsca
    verd = np.clip((_fnoise(size, 5, 5, 35) + _fnoise(size, 30, 30, 36) * 0.8 - 2.0) * 1.6, 0, 1)  # patyna
    base = _lin((0.33, 0.25, 0.13)) * (1 + low[..., None] * 0.08)
    alb = base * (1 - grime[..., None] * 0.35)
    alb = alb + worn[..., None] * _lin((0.30, 0.22, 0.10))
    alb = alb * (1 - verd[..., None]) + _lin((0.30, 0.46, 0.38)) * verd[..., None]
    rough = np.clip(0.42 + grime * 0.18 - worn * 0.22 + verd * 0.35 + mid * 0.03, 0.15, 0.9)
    metal = np.clip(0.92 - verd * 0.85 - grime * 0.15, 0, 1)
    return _write_set(d, "weapon_tarnished_bronze", alb, rough, mid * 0.3 + verd * 0.6 - grime * 0.2, 0.9, metal)


def wood(d, size=512):
    u = np.arange(size)[None, :] / size
    vv = np.arange(size)[:, None] / size
    warp = _fnoise(size, 2, 160, 41) * 0.010 + _fnoise(size, 40, 200, 42) * 0.02
    # długie, proste słoje wzdłuż V z lekką zmiennością (częstotliwość całkowita = kafelkowalne)
    g = np.sin((u + warp) * np.pi * 2 * 22)
    g2 = np.sin((u + warp * 1.7) * np.pi * 2 * 57)
    rings = np.zeros((size, size))
    r = np.random.default_rng(43)
    for _ in range(3):  # kilka sęków
        cx, cy = r.uniform(0, 1, 2)
        dx = (u - cx + 0.5) % 1 - 0.5
        dy = ((vv - cy + 0.5) % 1 - 0.5) * 0.35
        dist = np.sqrt(dx ** 2 + dy ** 2)
        k = np.exp(-(dist / 0.025) ** 2)
        rings += k * (0.6 + 0.4 * np.sin(dist * 600))
    streak = _fnoise(size, 1.5, 90, 44)
    t = np.clip(0.5 + g * 0.22 + g2 * 0.08 + streak * 0.10 - rings * 0.5, 0, 1)
    dark = _lin((0.10, 0.055, 0.030))
    light = _lin((0.34, 0.20, 0.11))
    alb = dark + (light - dark) * t[..., None]
    rough = np.clip(0.48 + (1 - t) * 0.18 + streak * 0.04, 0.3, 0.8)   # olejowane drewno, ciemniejsze słoje bardziej matowe
    return _write_set(d, "weapon_dark_wood", alb, rough, t * 0.6 - rings * 0.4, 1.6)


def _wrap(d, prefix, base_dark, base_light, size=512, bands=6, seed=51):
    u = np.arange(size)[None, :] / size
    vv = np.arange(size)[:, None] / size
    s = (u * 1 + vv * bands) % 1.0          # skośne pasy (spirala na tubie), kafelkowalne
    prof = np.sin(s * np.pi)                # zaokrąglony przekrój paska
    seam = np.clip(1 - prof / 0.35, 0, 1)   # szew między pasami (AO)
    grain = _fnoise(size, 2.5, 2.5, seed) * 0.5 + _fnoise(size, 8, 8, seed + 1) * 0.5
    wear = np.clip(_fnoise(size, 30, 30, seed + 2) * 0.5 + prof - 0.9, 0, 1)
    t = np.clip(0.55 + grain * 0.10 + wear * 0.5, 0, 1)
    a = _lin(base_dark) + (_lin(base_light) - _lin(base_dark)) * t[..., None]
    alb = a * (1 - seam[..., None] * 0.75)
    rough = np.clip(0.70 + grain * 0.05 - wear * 0.20 + seam * 0.15, 0.35, 0.95)
    height = prof * 1.0 + grain * 0.08
    return _write_set(d, prefix, alb, rough, height, 3.0)


def leather(d):
    return _wrap(d, "weapon_worn_leather", (0.17, 0.10, 0.055), (0.42, 0.26, 0.15), seed=51)


def black_wrap(d):
    return _wrap(d, "weapon_black_wrap", (0.05, 0.045, 0.042), (0.16, 0.15, 0.135), bands=7, seed=61)


def generate_all(d):
    os.makedirs(d, exist_ok=True)
    return {
        "steel": steel(d), "edge": edge_steel(d), "dark": dark_steel(d), "bronze": bronze(d),
        "wood": wood(d), "leather": leather(d), "black": black_wrap(d),
    }


ring = pbr.octagon_ring
loft = pbr.add_lofted_profile
marker = pbr.add_marker


# ---------------------------------------------------------------- pomocnicze bryły
def ngon_ring(rx, ry, n, phase=0.0, cx=0.0, cy=0.0):
    return [(cx + math.cos(phase + i * math.tau / n) * rx, cy + math.sin(phase + i * math.tau / n) * ry) for i in range(n)]


def tube(name, pts, radii, mat, parent, sides=6, flat=1.0):
    """Rurka wzdłuż łamanej (transport równoległy ramki). flat<1 spłaszcza przekrój w osi bocznej."""
    bm = bmesh.new()
    pts = [Vector(p) for p in pts]
    tangents = []
    for i in range(len(pts)):
        a = pts[max(i - 1, 0)]
        b = pts[min(i + 1, len(pts) - 1)]
        tangents.append((b - a).normalized())
    ref = Vector((1, 0, 0)) if abs(tangents[0].x) < 0.9 else Vector((0, 1, 0))
    nrm = tangents[0].cross(ref).normalized()
    rings = []
    for i, (p, t) in enumerate(zip(pts, tangents)):
        nrm = (nrm - t * nrm.dot(t)).normalized()
        bin_ = t.cross(nrm).normalized()
        r = radii[i]
        rings.append([bm.verts.new(p + nrm * math.cos(k * math.tau / sides) * r
                                   + bin_ * math.sin(k * math.tau / sides) * r * flat) for k in range(sides)])
    for r0, r1 in zip(rings, rings[1:]):
        for k in range(sides):
            j = (k + 1) % sides
            bm.faces.new((r0[k], r0[j], r1[j], r1[k]))
    bm.faces.new(tuple(reversed(rings[0])))
    bm.faces.new(tuple(rings[-1]))
    return pbr._finalize_mesh_object(name, bm, mat, parent, 4.0)


def blob(name, center, r, mat, parent, segs=6, rings_n=4, scale=(1, 1, 1)):
    """Fasetowana kula low poly (głowice, końcówki jelców)."""
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=rings_n, radius=r)
    for v in bm.verts:
        v.co = Vector((v.co.x * scale[0], v.co.y * scale[1], v.co.z * scale[2])) + Vector(center)
    return pbr._finalize_mesh_object(name, bm, mat, parent, 6.0)


def disc_x(name, center, r, half_t, mat, parent, sides=10):
    """Krążek o osi X (głowica tarczowa / wkładka) - przekrój w płaszczyźnie YZ."""
    cx, cy, cz = center
    bm = bmesh.new()
    a = [bm.verts.new((cx - half_t, cy + math.cos(k * math.tau / sides) * r, cz + math.sin(k * math.tau / sides) * r)) for k in range(sides)]
    b = [bm.verts.new((cx + half_t, cy + math.cos(k * math.tau / sides) * r, cz + math.sin(k * math.tau / sides) * r)) for k in range(sides)]
    for k in range(sides):
        j = (k + 1) % sides
        bm.faces.new((a[k], a[j], b[j], b[k]))
    bm.faces.new(tuple(reversed(a)))
    bm.faces.new(tuple(b))
    return pbr._finalize_mesh_object(name, bm, mat, parent, 6.0)


def plate_yz(name, outline, sharp, half_t, bevel, mat, parent, center, edge_mat=None):
    """Płaska płyta (ostrze topora) z obrysu (y,z). Punkty sharp=True dostają zbieżny szlif do x=0."""
    cy, cz = center
    bm = bmesh.new()
    ebm = bmesh.new() if edge_mat is not None else bm  # osobna bryła polerowanej krawędzi
    outer, inner_p, inner_n = [], [], []
    for (y, z), s in zip(outline, sharp):
        if s:
            d = Vector((y - cy, z - cz))
            d = d.normalized() * min(bevel, d.length * 0.5)
            iy, iz = y - d.x, z - d.y
            outer.append((0.0, y, z))
        else:
            iy, iz = y, z
            outer.append(None)
        inner_p.append(bm.verts.new((half_t, iy, iz)))
        inner_n.append(bm.verts.new((-half_t, iy, iz)))
    n = len(outline)
    bm.faces.new(inner_p)
    bm.faces.new(tuple(reversed(inner_n)))
    for i in range(n):
        j = (i + 1) % n
        if outer[i] is not None and outer[j] is not None:
            ip, jp, i_n, j_n = (ebm.verts.new(v.co) for v in (inner_p[i], inner_p[j], inner_n[i], inner_n[j]))
            oi, oj = ebm.verts.new(outer[i]), ebm.verts.new(outer[j])
            ebm.faces.new((ip, oi, oj, jp))
            ebm.faces.new((j_n, oj, oi, i_n))
        elif outer[i] is None and outer[j] is None:
            bm.faces.new((inner_p[i], inner_p[j], inner_n[j], inner_n[i]))
        else:  # przejście tępy grzbiet -> szlif
            o = bm.verts.new(outer[i] if outer[i] is not None else outer[j])
            bm.faces.new((inner_p[i], inner_p[j], o))
            bm.faces.new((inner_n[j], inner_n[i], o))
            if outer[i] is None:
                bm.faces.new((inner_p[i], o, inner_n[i]))
            else:
                bm.faces.new((inner_n[j], o, inner_p[j]))
    if edge_mat is not None:
        bmesh.ops.remove_doubles(ebm, verts=ebm.verts, dist=1e-6)
        pbr._finalize_mesh_object(name + "_Edge", ebm, edge_mat, parent, 3.0)
    return pbr._finalize_mesh_object(name, bm, mat, parent, 3.0)


def diamond_blade(half_w, half_t, flat_ridge=0.0):
    """Przekrój rombowy z grzbietem pośrodku (sztylet); flat_ridge>0 daje spłaszczony szlif."""
    if flat_ridge <= 0.0:
        return [(0.0, half_w), (half_t, 0.0), (0.0, -half_w), (-half_t, 0.0)]
    return [(0.0, half_w), (half_t, flat_ridge), (half_t, -flat_ridge), (0.0, -half_w), (-half_t, -flat_ridge), (-half_t, flat_ridge)]


def make_mat(name, tex, metallic, nstr=1.0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    bsdf.inputs["Metallic"].default_value = metallic

    def img(key, non_color):
        n = nt.nodes.new("ShaderNodeTexImage")
        n.image = bpy.data.images.load(tex[key], check_existing=True)
        if non_color:
            n.image.colorspace_settings.name = "Non-Color"
        return n
    nt.links.new(img("albedo", False).outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(img("roughness", True).outputs["Color"], bsdf.inputs["Roughness"])
    if "metallic" in tex:
        nt.links.new(img("metallic", True).outputs["Color"], bsdf.inputs["Metallic"])
    nm = nt.nodes.new("ShaderNodeNormalMap")
    nm.inputs["Strength"].default_value = nstr
    nt.links.new(img("normal", True).outputs["Color"], nm.inputs["Color"])
    nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
    return mat


def materials(ts):
    return {
        "steel": make_mat("ForgedSteel", ts["steel"], 1.0),
        "edge": make_mat("PolishedEdge", ts["edge"], 1.0),
        "dark": make_mat("AxeSteel", ts["dark"], 1.0),
        "bronze": make_mat("AgedBronze", ts["bronze"], 0.9),
        "leather": make_mat("WornLeatherWrap", ts["leather"], 0.0),
        "black": make_mat("BlackLeatherWrap", ts["black"], 0.0),
        "wood": make_mat("OiledDarkWood", ts["wood"], 0.0),
    }


# ---------------------------------------------------------------- 1. sztylet (para, ref. 4)
def build_dagger(ts):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    m = materials(ts)
    root = bpy.data.objects.new("DaggerRoot", None)
    bpy.context.collection.objects.link(root)
    # Fasetowana głowica w kształcie grotu + okrągła wkładka po obu stronach.
    loft("Pommel", [
        (-0.100, ngon_ring(0.003, 0.003, 6)),
        (-0.090, ngon_ring(0.012, 0.022, 6)),
        (-0.078, ngon_ring(0.014, 0.024, 6)),
        (-0.066, ngon_ring(0.008, 0.010, 6)),
    ], m["bronze"], root)
    for sx in (-1, 1):
        disc_x(f"PommelInset_{sx}", (sx * 0.0135, 0.0, -0.082), 0.007, 0.002, m["dark"], root, 8)
    # Skręcana rękojeść: ośmiokąt obracany co sekcję + spiralny drut z brązu.
    secs = []
    for i in range(9):
        z = -0.066 + i * (0.126 / 8)
        r = 0.0115 + 0.002 * math.sin(i / 8 * math.pi)
        secs.append((z, ngon_ring(r, r * 1.15, 6, phase=i * 0.35)))
    loft("TwistedGrip", secs, m["wood"], root)
    helix = [(math.cos(t * 0.5) * 0.0135, math.sin(t * 0.5) * 0.0155, -0.064 + t * (0.122 / 24)) for t in range(25)]
    tube("GripWire", helix, [0.0022] * 25, m["bronze"], root, sides=4)
    # Jelec: centralny klin + ramiona zagięte w dół (ku ostrzu, +Z).
    loft("GuardBlock", [
        (0.058, ngon_ring(0.012, 0.020, 6)),
        (0.072, ngon_ring(0.010, 0.026, 6)),
    ], m["bronze"], root)
    for s in (-1, 1):
        arm = [(0.0, s * 0.018, 0.066), (0.0, s * 0.040, 0.064), (0.0, s * 0.058, 0.074), (0.0, s * 0.066, 0.092), (0.0, s * 0.064, 0.106)]
        tube(f"GuardArm_{s}", arm, [0.0065, 0.0055, 0.0045, 0.0035, 0.0018], m["bronze"], root, sides=5, flat=0.8)
    # Smukła głownia z grzbietem środkowym, zbieżna do sztychu.
    loft("Blade", [
        (0.070, diamond_blade(0.016, 0.0055, 0.002)),
        (0.150, diamond_blade(0.0145, 0.0050, 0.0015)),
        (0.250, diamond_blade(0.0105, 0.0040, 0.0008)),
        (0.310, diamond_blade(0.0055, 0.0025, 0.0003)),
        (0.340, diamond_blade(0.0006, 0.0004, 0.0001)),
    ], m["steel"], root)
    marker("GripRight", (0.0, 0.0, 0.0), root)
    marker("BladeBase", (0.0, 0.0, 0.070), root)
    marker("BladeTip", (0.0, 0.0, 0.340), root)
    return root


# ---------------------------------------------------------------- 2. miecz 1H (ref. 3)
def build_sword_1h(ts):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    m = materials(ts)
    root = bpy.data.objects.new("Sword1HRoot", None)
    bpy.context.collection.objects.link(root)
    # Głowica tarczowa (wheel) z wypukłym środkiem.
    disc_x("WheelPommel", (0.0, 0.0, -0.118), 0.028, 0.010, m["steel"], root, 10)
    for sx in (-1, 1):
        disc_x(f"PommelBoss_{sx}", (sx * 0.011, 0.0, -0.118), 0.012, 0.003, m["dark"], root, 8)
    loft("PommelNeck", [(-0.095, ring(0.008, 0.009)), (-0.086, ring(0.011, 0.012))], m["steel"], root)
    # Czarny oplot z karbami.
    secs = []
    for i in range(7):
        z = -0.086 + i * (0.164 / 6)
        r = 0.0125 + (0.0012 if i % 2 else 0.0) + 0.0015 * math.sin(i / 6 * math.pi)
        secs.append((z, ring(r, r * 1.12)))
    loft("BlackGrip", secs, m["black"], root)
    # Cienki jelec łukowato wygięty ku głowni (ref. 3).
    loft("GuardBlock", [(0.076, ring(0.011, 0.020)), (0.090, ring(0.010, 0.024))], m["steel"], root)
    for s in (-1, 1):
        arm = [(0.0, s * 0.020, 0.084), (0.0, s * 0.060, 0.086), (0.0, s * 0.095, 0.096), (0.0, s * 0.118, 0.112)]
        tube(f"GuardArm_{s}", arm, [0.0062, 0.0055, 0.0045, 0.0040], m["steel"], root, sides=6, flat=0.8)
        blob(f"GuardTip_{s}", (0.0, s * 0.119, 0.114), 0.0055, m["steel"], root, 6, 3)
    # Głownia ze zbroczem.
    hb = pbr.hex_blade_ring
    loft("Blade", [
        (0.092, hb(0.026, 0.0055, 0.0025)),
        (0.400, hb(0.022, 0.0050, 0.0022)),
        (0.700, hb(0.015, 0.0040, 0.0012)),
        (0.810, hb(0.008, 0.0030, 0.0005)),
        (0.855, ring(0.0008, 0.0008)),
    ], m["steel"], root)
    marker("GripRight", (0.0, 0.0, 0.0), root)
    marker("BladeBase", (0.0, 0.0, 0.092), root)
    marker("BladeTip", (0.0, 0.0, 0.855), root)
    return root


# ---------------------------------------------------------------- 3. miecz 2H - claymore (ref. 2)
def build_sword_2h(ts):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    m = materials(ts)
    root = bpy.data.objects.new("Sword2HRoot", None)
    bpy.context.collection.objects.link(root)
    # Okrągła, fasetowana głowica.
    blob("Pommel", (0.0, 0.0, -0.300), 0.026, m["steel"], root, 8, 5, (1.0, 1.0, 0.9))
    loft("PommelCollar", [(-0.282, ring(0.010, 0.011)), (-0.268, ring(0.016, 0.017))], m["steel"], root)
    # Dolna część: drewno + metalowe pierścienie; górna: ciemna skóra (jak na zdjęciu).
    loft("WoodHandle", [
        (-0.268, ring(0.0150, 0.0165)),
        (-0.170, ring(0.0160, 0.0175)),
        (-0.070, ring(0.0150, 0.0165)),
    ], m["wood"], root)
    for rz in (-0.215, -0.120):
        loft(f"HandleRing_{rz:.3f}", [(rz - 0.004, ring(0.0172, 0.0188)), (rz + 0.004, ring(0.0172, 0.0188))], m["steel"], root)
    loft("LeatherGrip", [
        (-0.070, ring(0.0155, 0.0170)),
        (0.000, ring(0.0165, 0.0180)),
        (0.085, ring(0.0150, 0.0165)),
    ], m["leather"], root)
    # Jelec: ramiona pochylone ku sztychowi, zakończone czwórliśćmi (quatrefoil).
    loft("GuardBlock", [(0.085, ring(0.016, 0.028)), (0.110, ring(0.014, 0.034))], m["steel"], root)
    for s in (-1, 1):
        end = Vector((0.0, s * 0.190, 0.215))
        tube(f"GuardArm_{s}", [(0.0, s * 0.025, 0.100), (0.0, s * 0.110, 0.150), end],
             [0.0085, 0.0075, 0.0065], m["steel"], root, sides=6, flat=0.85)
        blob(f"Quatrefoil_{s}_c", end, 0.010, m["dark"], root, 6, 3)
        for k in range(4):
            a = k * math.tau / 4 + math.pi / 4
            off = Vector((0.0, math.cos(a) * 0.017, math.sin(a) * 0.017))
            blob(f"Quatrefoil_{s}_{k}", end + off, 0.0105, m["steel"], root, 6, 3, (0.55, 1.0, 1.0))
    # Długa prosta głownia z płytkim zbroczem.
    hb = pbr.hex_blade_ring
    loft("Blade", [
        (0.115, hb(0.030, 0.0065, 0.0025)),
        (0.600, hb(0.027, 0.0060, 0.0022)),
        (1.100, hb(0.021, 0.0050, 0.0015)),
        (1.220, hb(0.011, 0.0035, 0.0006)),
        (1.270, ring(0.0010, 0.0010)),
    ], m["steel"], root)
    marker("GripRight", (0.0, 0.0, 0.0), root)
    marker("GripLeft", (0.0, 0.0, -0.170), root)
    marker("BladeBase", (0.0, 0.0, 0.125), root)
    marker("BladeTip", (0.0, 0.0, 1.270), root)
    return root


# ---------------------------------------------------------------- 4. topór dwuręczny (styl wg ref. 1, projekt własny)
def haft_y(z):
    """Lekkie wygięcie stylisko w osi Y (w przód przy dolnym chwycie, w tył pośrodku). y(0)=0."""
    return 0.12 * z * (z - 0.75)


def build_axe(ts):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    m = materials(ts)
    root = bpy.data.objects.new("AxeRoot", None)
    bpy.context.collection.objects.link(root)
    # Wygięte, ciemne drewniane stylisko.
    zs = [-0.300 + i * (1.235 / 12) for i in range(13)]
    tube("CurvedHaft", [(0.0, haft_y(z), z) for z in zs],
         [0.0175 + 0.003 * max(0.0, (z - 0.45) / 0.5) for z in zs], m["wood"], root, sides=8, flat=1.2)
    # Skórzany oplot przy dole (oba chwyty) - wyraźne zwoje.
    wz = [-0.290 + i * 0.022 for i in range(16)]
    tube("LeatherWrap", [(0.0, haft_y(z), z) for z in wz],
         [0.0198 + (0.0012 if i % 2 else 0.0) for i in range(16)], m["leather"], root, sides=8, flat=1.2)
    # Metalowe okucie końca stylisko (gałka zamiast kolca).
    blob("ButtCap", (0.0, haft_y(-0.315), -0.315), 0.024, m["dark"], root, 8, 4, (1.0, 1.15, 0.9))
    # Tuleja z brązu z grawerowanymi pierścieniami (zamiast oryginalnego motywu z kamieniami).
    loft("BronzeSocket", [
        (0.600, ring(0.021, 0.027)),
        (0.700, ring(0.024, 0.032)),
        (0.880, ring(0.024, 0.032)),
        (0.925, ring(0.016, 0.020)),
    ], m["bronze"], root)
    for rz in (0.640, 0.700, 0.880):
        loft(f"SocketBand_{rz:.2f}", [(rz - 0.004, ring(0.0255, 0.0335)), (rz + 0.004, ring(0.0255, 0.0335))], m["dark"], root)
    # Krótki młotek obucha z tyłu (-Y).
    tube("RearPoll", [(0.0, -0.025, 0.790), (0.0, -0.055, 0.790), (0.0, -0.072, 0.790)],
         [0.020, 0.017, 0.021], m["dark"], root, sides=6, flat=1.3)
    # Podwójnie wygięte, brodate ostrze z ciemnej stali (+Y = przód).
    outline = [
        (0.028, 0.865), (0.080, 0.880), (0.150, 0.925), (0.195, 0.965),  # górny róg
        (0.235, 0.930), (0.262, 0.860), (0.272, 0.780), (0.262, 0.700),  # krawędź tnąca
        (0.236, 0.625), (0.200, 0.560),                                   # broda
        (0.160, 0.585), (0.120, 0.640), (0.080, 0.690), (0.028, 0.715),   # wycięcie pod brodą
    ]
    sharp = [False, False, False, True, True, True, True, True, True, True, False, False, False, False]
    plate_yz("BeardedBlade", outline, sharp, 0.008, 0.030, m["dark"], root, (0.12, 0.78), edge_mat=m["edge"])
    # Grawer: własny prosty wzór - pas równoległy do krawędzi + trzy ukośne kreski "plecionki" (inkrustacja z brązu).
    for sx in (-1, 1):
        x = sx * 0.0086
        band = [(x, 0.212, 0.910), (x, 0.235, 0.850), (x, 0.243, 0.780), (x, 0.235, 0.705), (x, 0.212, 0.640)]
        tube(f"EngraveBand_{sx}", band, [0.0022] * 5, m["bronze"], root, sides=4, flat=0.35)
        for k, (y0, z0) in enumerate([(0.105, 0.845), (0.130, 0.780), (0.105, 0.715)]):
            tube(f"EngraveKnot_{sx}_{k}", [(x, y0, z0 - 0.025), (x, y0 + 0.045, z0), (x, y0, z0 + 0.025)],
                 [0.0018] * 3, m["bronze"], root, sides=4, flat=0.35)
    marker("GripRight", (0.0, 0.0, 0.0), root)
    marker("GripLeft", (0.0, haft_y(-0.210), -0.210), root)
    marker("BladeBase", (0.0, 0.140, 0.680), root)
    marker("BladeTip", (0.0, 0.245, 0.930), root)
    return root


# ---------------------------------------------------------------- statystyki i podgląd
def stats(label):
    tris = 0
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    dg = bpy.context.evaluated_depsgraph_get()
    for o in bpy.data.objects:
        if o.type != "MESH":
            continue
        me = o.evaluated_get(dg).to_mesh()
        me.calc_loop_triangles()
        tris += len(me.loop_triangles)
        for v in me.vertices:
            w = o.matrix_world @ v.co
            lo = Vector(map(min, lo, w))
            hi = Vector(map(max, hi, w))
    mk = {o.name: tuple(round(c, 3) for c in o.matrix_world.translation) for o in bpy.data.objects if o.type == "EMPTY" and o.parent}
    size = hi - lo
    print(f"STATS {label}: tris={tris} aabb(x,y,z blender)=({size.x:.3f},{size.y:.3f},{size.z:.3f}) markers={mk}")


def _setup_lookdev():
    """Eevee + świat z gradientem nieba (odbicia dla metalu) + światło kluczowe i kontrowe."""
    sc = bpy.context.scene
    try:
        sc.render.engine = "BLENDER_EEVEE"
    except TypeError:
        sc.render.engine = "BLENDER_EEVEE_NEXT"
    sc.render.resolution_x, sc.render.resolution_y = 700, 1000
    sc.view_settings.view_transform = "Standard"
    w = bpy.data.worlds.new("LookdevSky")
    w.use_nodes = True
    nt = w.node_tree
    bg = nt.nodes["Background"]
    tc = nt.nodes.new("ShaderNodeTexCoord")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    nt.links.new(tc.outputs["Generated"], sep.inputs[0])
    nt.links.new(sep.outputs["Z"], ramp.inputs["Fac"])
    ramp.color_ramp.elements[0].position = 0.45
    ramp.color_ramp.elements[0].color = (0.035, 0.03, 0.028, 1)
    ramp.color_ramp.elements[1].position = 0.62
    ramp.color_ramp.elements[1].color = (0.30, 0.32, 0.36, 1)
    nt.links.new(ramp.outputs["Color"], bg.inputs["Color"])
    bg.inputs["Strength"].default_value = 1.0
    sc.world = w
    for nm, loc, energy, size in (("Key", (1.2, 1.0, 1.2), 70, 0.6), ("Rim", (-1.0, -1.2, 0.8), 50, 0.4), ("Fill", (1.2, -0.8, -0.3), 15, 1.0)):
        ld = bpy.data.lights.new(nm, "AREA")
        ld.energy, ld.size = energy, size
        lo = bpy.data.objects.new(nm, ld)
        bpy.context.collection.objects.link(lo)
        lo.location = loc
        lo.rotation_euler = (Vector((0, 0, 0.3)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()


def _shot(path, z_lo, z_hi, yaw_deg=70.0):
    sc = bpy.context.scene
    cam_data = bpy.data.cameras.new("Cam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = (z_hi - z_lo) * 1.1
    cam = bpy.data.objects.new("Cam", cam_data)
    bpy.context.collection.objects.link(cam)
    yaw = math.radians(yaw_deg)
    c = Vector((0.0, 0.06, (z_lo + z_hi) * 0.5))
    cam.location = c + Vector((math.cos(yaw) * 1.5, math.sin(yaw) * 1.5 * -0.4, 0.15))
    cam.rotation_euler = (c - cam.location).to_track_quat("-Z", "Y").to_euler()
    sc.camera = cam
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    bpy.data.objects.remove(cam)


def render_preview(path):
    _setup_lookdev()
    zs = [o.matrix_world.translation.z for o in bpy.data.objects if o.type == "EMPTY" and o.parent]
    _shot(path, min(zs) - 0.15, max(zs) + 0.08)
    # zbliżenie: rękojeść + jelec (dla topora: tuleja i ostrze)
    if max(zs) > 1.0 or "BladeBase" not in bpy.data.objects or bpy.data.objects["BladeBase"].matrix_world.translation.y < 0.05:
        _shot(path.replace(".png", "_closeup.png"), -0.35 if max(zs) > 1.0 else -0.13, 0.25)
    else:
        _shot(path.replace(".png", "_closeup.png"), 0.55, 1.0)


# ================================================================ gładkie cieniowanie
# Części obłe (drzewce, oplot, głowice, ramiona jelca, tuleje) wygładzane do 61° (sześciokąt = 60°,
# więc pierścień przekroju jest gładki, a denka 90° zostają ostre). Głownie, ostrze topora i bloki
# jelca: ostre krawędzie od 30° (szlif, zbrocze, krawędź tnąca nie robią się „mydlane”).
SHARP_PREFIXES = ("Blade", "BeardedBlade", "RearPoll", "GuardBlock")
ROUND_ANGLE_DEG = 61.0
SHARP_ANGLE_DEG = 30.0


def apply_smooth_shading():
    for o in bpy.data.objects:
        if o.type != "MESH":
            continue
        me = o.data
        me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
        sharp = o.name.startswith(SHARP_PREFIXES)
        me.set_sharp_from_angle(angle=math.radians(SHARP_ANGLE_DEG if sharp else ROUND_ANGLE_DEG))
        # Ważone normalne: duże płaskie ściany (płaz, szlif) bez gradientów, ostre krawędzie zachowane.
        wn = o.modifiers.new("WeightedNormal", "WEIGHTED_NORMAL")
        wn.keep_sharp = True
        wn.mode = "FACE_AREA"
        wn.weight = 50


def export_weapon(filepath):
    """Eksport GLB z normalnymi i tangentami (pod mapy normalnych z assets/textures/weapons/)."""
    bpy.ops.export_scene.gltf(filepath=filepath, export_format="GLB", export_yup=True, export_apply=True,
                              export_normals=True, export_tangents=True)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    preview_dir = argv[argv.index("--preview") + 1] if "--preview" in argv else None
    bpy.ops.wm.read_factory_settings(use_empty=True)
    ts = generate_all(WEAPON_TEX_DIR)
    for name, fn in (("dagger", build_dagger), ("sword_1h", build_sword_1h), ("sword_2h", build_sword_2h), ("axe", build_axe)):
        fn(ts)
        apply_smooth_shading()
        stats(name)
        export_weapon(os.path.join(MODELS_DIR, name + ".glb"))
        if preview_dir:
            render_preview(os.path.join(preview_dir, f"preview_{name}.png"))
    print("BRONIE V2 GOTOWE.")


if __name__ == "__main__":
    main()
