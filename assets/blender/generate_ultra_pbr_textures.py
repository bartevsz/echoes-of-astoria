"""Generator fotorealistycznych, bezszwowych tekstur PBR 1024x1024 (Albedo, Normal, Roughness, AO, ORM)
w oparciu o wielooktawowy szum gradientowy Perlina, komórkowy Worley/Voronoi (F1, F2-F1), domain warping
oraz mikro-relief Sobela 3x3 + wielopromieniowe Ambient Occlusion."""

import os
import numpy as np
from PIL import Image

PROJECT_DIR = "/home/bartevsz/echoes-of-astoria"
TEX_DIR = os.path.join(PROJECT_DIR, "assets", "textures")
os.makedirs(TEX_DIR, exist_ok=True)

RES = 1024


def _quintic(t: np.ndarray) -> np.ndarray:
    return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)


def perlin_periodic(res: int, freq: int, seed: int) -> np.ndarray:
    """Bezszwowy (okresowy) szum gradientowy Perlina 2D w rozdzielczości res x res."""
    rng = np.random.default_rng(seed)
    angles = rng.uniform(0.0, 2.0 * np.pi, size=(freq, freq)).astype(np.float32)
    gx = np.cos(angles)
    gy = np.sin(angles)

    lin = np.linspace(0.0, float(freq), res, endpoint=False, dtype=np.float32)
    x, y = np.meshgrid(lin, lin)
    xi = np.floor(x).astype(np.int32)
    yi = np.floor(y).astype(np.int32)
    xf = x - xi
    yf = y - yi

    x0 = xi % freq
    x1 = (xi + 1) % freq
    y0 = yi % freq
    y1 = (yi + 1) % freq

    n00 = gx[y0, x0] * xf + gy[y0, x0] * yf
    n10 = gx[y0, x1] * (xf - 1.0) + gy[y0, x1] * yf
    n01 = gx[y1, x0] * xf + gy[y1, x0] * (yf - 1.0)
    n11 = gx[y1, x1] * (xf - 1.0) + gy[y1, x1] * (yf - 1.0)

    u = _quintic(xf)
    v = _quintic(yf)
    nx0 = n00 * (1.0 - u) + n10 * u
    nx1 = n01 * (1.0 - u) + n11 * u
    out = nx0 * (1.0 - v) + nx1 * v
    return np.clip(out * 0.7071 + 0.5, 0.0, 1.0)


def fbm_periodic(res: int, base_freq: int, octaves: int, seed: int, persistence: float = 0.52, ridged: bool = False) -> np.ndarray:
    acc = np.zeros((res, res), dtype=np.float32)
    amp = 1.0
    norm = 0.0
    freq = base_freq
    for i in range(octaves):
        if freq > res // 2:
            break
        n = perlin_periodic(res, freq, seed + i * 97)
        if ridged:
            n = 1.0 - np.abs(n * 2.0 - 1.0)
            n = n * n
        acc += n * amp
        norm += amp
        amp *= persistence
        freq *= 2
    return acc / max(norm, 1e-6)


def voronoi_periodic(res: int, cells_x: int, cells_y: int, seed: int, jitter: float = 0.85, warp_u=None, warp_v=None):
    """Bezszwowy Worley/Voronoi 2D zwracający (F1, edge_dist = F2 - F1, cell_random_val)."""
    rng = np.random.default_rng(seed)
    jx = rng.uniform(0.5 - 0.5 * jitter, 0.5 + 0.5 * jitter, size=(cells_y, cells_x)).astype(np.float32)
    jy = rng.uniform(0.5 - 0.5 * jitter, 0.5 + 0.5 * jitter, size=(cells_y, cells_x)).astype(np.float32)
    cval = rng.uniform(0.0, 1.0, size=(cells_y, cells_x)).astype(np.float32)

    u = np.linspace(0.0, 1.0, res, endpoint=False, dtype=np.float32)
    uu, vv = np.meshgrid(u, u)
    if warp_u is not None:
        uu = (uu + warp_u) % 1.0
    if warp_v is not None:
        vv = (vv + warp_v) % 1.0

    gx = uu * cells_x
    gy = vv * cells_y
    ix = np.floor(gx).astype(np.int32)
    iy = np.floor(gy).astype(np.int32)
    fx = gx - ix
    fy = gy - iy

    f1 = np.full((res, res), 1e9, dtype=np.float32)
    f2 = np.full((res, res), 1e9, dtype=np.float32)
    best_val = np.zeros((res, res), dtype=np.float32)

    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            cx = (ix + dx) % cells_x
            cy = (iy + dy) % cells_y
            px = dx + jx[cy, cx] - fx
            py = dy + jy[cy, cx] - fy
            d = np.sqrt(px * px + py * py)
            mask1 = d < f1
            f2 = np.where(mask1, f1, np.minimum(f2, d))
            f1 = np.where(mask1, d, f1)
            best_val = np.where(mask1, cval[cy, cx], best_val)

    return f1, np.clip(f2 - f1, 0.0, 1.0), best_val


def ashlar_bricks_periodic(res: int, rows: int, cols: int, seed: int, warp_u: np.ndarray, warp_v: np.ndarray):
    """Bezszwowy mur ciosowy (running bond) z przesunięciem co drugi rząd, fazowanymi krawędziami i spoiną."""
    rng = np.random.default_rng(seed)
    block_tint = rng.uniform(0.0, 1.0, size=(rows, cols)).astype(np.float32)

    u = np.linspace(0.0, 1.0, res, endpoint=False, dtype=np.float32)
    uu, vv = np.meshgrid(u, u)
    uu = (uu + warp_u) % 1.0
    vv = (vv + warp_v) % 1.0

    ry = vv * rows
    row_idx = np.floor(ry).astype(np.int32) % rows
    fy = ry - np.floor(ry)

    stagger = (row_idx % 2).astype(np.float32) * 0.5
    rx = (uu * cols + stagger) % cols
    col_idx = np.floor(rx).astype(np.int32) % cols
    fx = rx - np.floor(rx)

    # Odległość od krawędzi bloku (spoina)
    edge_x = np.minimum(fx, 1.0 - fx) * (float(rows) / float(cols) * 1.6)
    edge_y = np.minimum(fy, 1.0 - fy)
    edge = np.minimum(edge_x, edge_y)
    bevel = np.clip((edge - 0.045) / 0.095, 0.0, 1.0)
    bevel = bevel * bevel * (3.0 - 2.0 * bevel)
    return bevel, block_tint[row_idx, col_idx]


def height_to_normal(height: np.ndarray, strength: float) -> np.ndarray:
    """Filtr Sobela 3x3 przekształcający pole wysokości w mapę normalnych OpenGL (RGB uint8)."""
    h_ul = np.roll(np.roll(height, 1, axis=0), 1, axis=1)
    h_u  = np.roll(height, 1, axis=0)
    h_ur = np.roll(np.roll(height, 1, axis=0), -1, axis=1)
    h_l  = np.roll(height, 1, axis=1)
    h_r  = np.roll(height, -1, axis=1)
    h_dl = np.roll(np.roll(height, -1, axis=0), 1, axis=1)
    h_d  = np.roll(height, -1, axis=0)
    h_dr = np.roll(np.roll(height, -1, axis=0), -1, axis=1)

    dx = (h_ur + 2.0 * h_r + h_dr) - (h_ul + 2.0 * h_l + h_dl)
    dy = (h_dl + 2.0 * h_d + h_dr) - (h_ul + 2.0 * h_u + h_ur)

    nx = -dx * strength
    ny = -dy * strength
    nz = np.ones_like(height, dtype=np.float32)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz)
    rgb = np.stack([
        (nx * inv_len) * 0.5 + 0.5,
        (ny * inv_len) * 0.5 + 0.5,
        (nz * inv_len) * 0.5 + 0.5,
    ], axis=-1)
    return np.clip(rgb * 255.0, 0.0, 255.0).astype(np.uint8)


def height_to_cavity_ao(height: np.ndarray, strength: float = 1.8) -> np.ndarray:
    """Wielopromieniowe Ambient Occlusion z zagłębień pola wysokości."""
    acc = np.zeros_like(height, dtype=np.float32)
    radii = [1, 3, 7, 15]
    dirs = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)]
    total_w = 0.0
    for r in radii:
        w = 1.0 / float(r)
        for dx, dy in dirs:
            nb = np.roll(np.roll(height, dy * r, axis=0), dx * r, axis=1)
            occ = np.maximum(0.0, nb - height)
            acc += occ * w
            total_w += w
    ao = 1.0 - np.clip((acc / total_w) * strength * 6.0, 0.0, 0.82)
    return ao


def save_pbr_maps(prefix: str, albedo_rgb: np.ndarray, height: np.ndarray, roughness: np.ndarray, metallic_val: float, normal_strength: float):
    albedo_u8 = np.clip(albedo_rgb * 255.0, 0.0, 255.0).astype(np.uint8)
    normal_u8 = height_to_normal(height, normal_strength)
    ao = height_to_cavity_ao(height, strength=2.2)

    # Wypal subtelny mikro-cień wnęk również w Albedo dla głębi stylu Morrowind/Dark Messiah
    albedo_shaded = np.clip(albedo_rgb * (0.55 + 0.45 * ao[..., None]), 0.0, 1.0)
    albedo_u8 = np.clip(albedo_shaded * 255.0, 0.0, 255.0).astype(np.uint8)

    rough_clamped = np.clip(roughness, 0.06, 0.98)
    rough_u8 = np.clip(rough_clamped * 255.0, 0.0, 255.0).astype(np.uint8)
    ao_u8 = np.clip(ao * 255.0, 0.0, 255.0).astype(np.uint8)
    met_u8 = np.full_like(ao_u8, int(round(np.clip(metallic_val, 0.0, 1.0) * 255.0)))

    # glTF 2.0 ORM: R = Occlusion, G = Roughness, B = Metallic
    orm_u8 = np.stack([ao_u8, rough_u8, met_u8], axis=-1)
    rough_rgb_u8 = np.stack([rough_u8, rough_u8, rough_u8], axis=-1)
    ao_rgb_u8 = np.stack([ao_u8, ao_u8, ao_u8], axis=-1)

    Image.fromarray(albedo_u8, mode="RGB").save(os.path.join(TEX_DIR, f"{prefix}_albedo.png"))
    Image.fromarray(normal_u8, mode="RGB").save(os.path.join(TEX_DIR, f"{prefix}_normal.png"))
    Image.fromarray(rough_rgb_u8, mode="RGB").save(os.path.join(TEX_DIR, f"{prefix}_roughness.png"))
    Image.fromarray(ao_rgb_u8, mode="RGB").save(os.path.join(TEX_DIR, f"{prefix}_ao.png"))
    Image.fromarray(orm_u8, mode="RGB").save(os.path.join(TEX_DIR, f"{prefix}_orm.png"))
    print(f"  [OK] {prefix} (1024x1024 Albedo + Normal + Roughness + AO + ORM)")


def build_all_realistic_textures():
    u = np.linspace(0.0, 1.0, RES, endpoint=False, dtype=np.float32)
    uu, vv = np.meshgrid(u, u)

    # 1. KUTA STAL DAMASCEŃSKA / SZLIFOWANA (forged_steel)
    n_macro = fbm_periodic(RES, 6, 6, 101)
    n_fine = fbm_periodic(RES, 32, 4, 203)
    scratches_v = perlin_periodic(RES, 128, 307)
    # Anizotropowy szlif ostrzałki wzdłuż osi V + fale skuwanej stali
    grind = 0.5 * (np.sin((vv * 96.0 + n_macro * 2.5) * 2.0 * np.pi) * 0.08) + (np.mean([np.roll(scratches_v, k, axis=0) for k in range(-6, 7)], axis=0) - 0.5) * 0.45
    damascus = np.sin((uu * 10.0 + vv * 4.0 + n_macro * 3.8) * 2.0 * np.pi) * 0.08
    pits = np.where(n_fine < 0.23, -(0.23 - n_fine) * 0.9, 0.0)
    h_steel = 0.55 + (n_macro - 0.5) * 0.28 + grind + damascus * 0.4 + pits
    base_steel = np.stack([
        0.56 + damascus * 0.35 + grind * 0.25 + pits * 0.6,
        0.59 + damascus * 0.35 + grind * 0.25 + pits * 0.6,
        0.63 + damascus * 0.32 + grind * 0.24 + pits * 0.5,
    ], axis=-1)
    r_steel = 0.24 - grind * 0.22 - damascus * 0.06 - pits * 1.4 + (1.0 - n_macro) * 0.10
    save_pbr_maps("forged_steel", base_steel, h_steel, r_steel, metallic_val=0.92, normal_strength=2.6)

    # 2. CZERNIONE KUTE ŻELAZO (blackened_iron)
    n_iron = fbm_periodic(RES, 8, 6, 401)
    _, hammer_edge, hammer_cell = voronoi_periodic(RES, 18, 18, 419, jitter=0.9)
    slag = fbm_periodic(RES, 48, 3, 433, ridged=True)
    pit_mask = np.where(slag < 0.34, -(0.34 - slag) * 0.85, 0.0)
    hammer_facet = np.clip(hammer_edge * 1.8, 0.0, 1.0) * 0.12 + hammer_cell * 0.05
    h_iron = 0.5 + (n_iron - 0.5) * 0.35 + hammer_facet + pit_mask
    wear = np.clip((h_iron - 0.56) * 3.2, 0.0, 1.0)
    base_iron = np.stack([
        0.16 + wear * 0.20 + (n_iron - 0.5) * 0.06,
        0.17 + wear * 0.21 + (n_iron - 0.5) * 0.06,
        0.20 + wear * 0.22 + (n_iron - 0.5) * 0.07,
    ], axis=-1)
    r_iron = 0.52 - wear * 0.24 - pit_mask * 0.7
    save_pbr_maps("blackened_iron", base_iron, h_iron, r_iron, metallic_val=0.88, normal_strength=3.1)

    # 3. PATYNOWANY ANTYCZNY BRĄZ (tarnished_bronze)
    n_brz = fbm_periodic(RES, 8, 6, 503)
    n_pat = fbm_periodic(RES, 20, 5, 521)
    h_brz = 0.5 + (n_brz - 0.5) * 0.42 + (n_pat - 0.5) * 0.22
    patina_mask = np.clip((0.48 - h_brz) * 4.0, 0.0, 1.0)
    polish_mask = np.clip((h_brz - 0.53) * 3.5, 0.0, 1.0)
    base_brz = np.stack([
        0.58 * (1.0 - patina_mask) + 0.22 * patina_mask + polish_mask * 0.18,
        0.44 * (1.0 - patina_mask) + 0.28 * patina_mask + polish_mask * 0.15,
        0.21 * (1.0 - patina_mask) + 0.22 * patina_mask + polish_mask * 0.07,
    ], axis=-1)
    r_brz = 0.36 + patina_mask * 0.38 - polish_mask * 0.16
    save_pbr_maps("tarnished_bronze", base_brz, h_brz, r_brz, metallic_val=0.84, normal_strength=2.5)

    # 4. NATURALNA PRZESZYWANA SKÓRA LICOWA Z PORAMI (stitched_leather)
    w_l1 = (fbm_periodic(RES, 6, 4, 601) - 0.5) * 0.03
    w_l2 = (fbm_periodic(RES, 6, 4, 613) - 0.5) * 0.03
    _, pore_edge, pore_id = voronoi_periodic(RES, 64, 64, 631, jitter=0.92, warp_u=w_l1, warp_v=w_l2)
    creases = fbm_periodic(RES, 12, 5, 647, ridged=True)
    # Pasy rzemienia krzyżowego
    strap_a = np.clip(1.0 - np.abs(np.sin((uu + vv * 2.0) * np.pi * 4.0)) * 2.8, 0.0, 1.0)
    strap_b = np.clip(1.0 - np.abs(np.sin((uu - vv * 2.0) * np.pi * 4.0)) * 2.8, 0.0, 1.0)
    strap = np.maximum(strap_a, strap_b)
    pores = np.clip(pore_edge * 2.4, 0.0, 1.0) * 0.18
    h_leath = 0.32 + pores + creases * 0.16 + strap * 0.34
    sheen = np.clip((h_leath - 0.55) * 2.2, 0.0, 1.0)
    base_leath = np.stack([
        0.24 + sheen * 0.13 + (pore_id - 0.5) * 0.04 + creases * 0.04,
        0.14 + sheen * 0.08 + (pore_id - 0.5) * 0.03 + creases * 0.02,
        0.09 + sheen * 0.05 + (pore_id - 0.5) * 0.02,
    ], axis=-1)
    r_leath = 0.78 - sheen * 0.28 + (1.0 - pores) * 0.08
    save_pbr_maps("stitched_leather", base_leath, h_leath, r_leath, metallic_val=0.03, normal_strength=3.2)

    # 5. CIEMNY OLEJOWANY JESION ZE SŁOJAMI (dark_ash_wood)
    wood_warp = fbm_periodic(RES, 4, 5, 701)
    wood_pores = perlin_periodic(RES, 96, 719)
    wood_pores_long = np.mean([np.roll(wood_pores, k, axis=0) for k in range(-8, 9)], axis=0)
    rings_phase = (uu * 14.0 + wood_warp * 3.2) * 2.0 * np.pi
    rings = 0.5 + 0.5 * np.sin(rings_phase)
    rings = np.power(rings, 0.65)
    vessels = np.where(wood_pores_long < 0.38, -(0.38 - wood_pores_long) * 0.55, 0.0)
    h_wood = 0.45 + rings * 0.28 + vessels + (wood_warp - 0.5) * 0.12
    base_wood = np.stack([
        0.20 + rings * 0.14 + vessels * 0.25,
        0.13 + rings * 0.09 + vessels * 0.18,
        0.08 + rings * 0.05 + vessels * 0.12,
    ], axis=-1)
    r_wood = 0.74 - rings * 0.18 - vessels * 0.4
    save_pbr_maps("dark_ash_wood", base_wood, h_wood, r_wood, metallic_val=0.02, normal_strength=2.9)

    # 6. NITOWANA KOLCZUGA 4-W-1 (chainmail_iron)
    tiles = 24.0
    row_f = vv * tiles
    row_i = np.floor(row_f).astype(np.int32)
    shift = (row_i % 2).astype(np.float32) * 0.5
    cx = (uu * tiles + shift) % 1.0 - 0.5
    cy = (row_f % 1.0) - 0.5
    r_dist = np.sqrt(cx * cx + cy * cy)
    # Profil torusa pierścienia kolczugi + nakładający się sąsiedni rząd
    wire = np.clip(1.0 - np.abs(r_dist - 0.34) / 0.14, 0.0, 1.0)
    wire = np.sqrt(wire)
    cx2 = ((uu * tiles + shift + 0.5) % 1.0) - 0.5
    cy2 = ((row_f + 0.5) % 1.0) - 0.5
    r_dist2 = np.sqrt(cx2 * cx2 + cy2 * cy2)
    wire2 = np.sqrt(np.clip(1.0 - np.abs(r_dist2 - 0.34) / 0.14, 0.0, 1.0)) * 0.88
    n_rust = fbm_periodic(RES, 16, 4, 809)
    h_mail = np.maximum(wire, wire2) * 0.85 + (n_rust - 0.5) * 0.08
    hole_mask = (h_mail < 0.15).astype(np.float32)
    base_mail = np.stack([
        (0.46 + h_mail * 0.22 - n_rust * 0.08) * (1.0 - hole_mask) + 0.04 * hole_mask,
        (0.48 + h_mail * 0.22 - n_rust * 0.10) * (1.0 - hole_mask) + 0.04 * hole_mask,
        (0.51 + h_mail * 0.23 - n_rust * 0.11) * (1.0 - hole_mask) + 0.05 * hole_mask,
    ], axis=-1)
    r_mail = 0.34 + (1.0 - h_mail) * 0.45 + n_rust * 0.12
    save_pbr_maps("chainmail_iron", base_mail, h_mail, r_mail, metallic_val=0.85, normal_strength=3.8)

    # 7 & 8. TKANINA LNIANA ZWIADOWCY I PIKOWANY SZKARŁATNY GAMBESON (scout_tunic, crimson_gambeson)
    warp_threads = np.sin(uu * 2.0 * np.pi * 160.0) * 0.5 + 0.5
    weft_threads = np.sin(vv * 2.0 * np.pi * 160.0) * 0.5 + 0.5
    weave = (warp_threads * 0.5 + weft_threads * 0.5) * 0.12
    cloth_folds = fbm_periodic(RES, 6, 5, 907)

    h_scout = 0.4 + cloth_folds * 0.35 + weave
    base_scout = np.stack([
        0.16 + cloth_folds * 0.08 + weave * 0.25,
        0.19 + cloth_folds * 0.09 + weave * 0.25,
        0.15 + cloth_folds * 0.07 + weave * 0.22,
    ], axis=-1)
    r_scout = 0.86 - weave * 0.3
    save_pbr_maps("scout_tunic", base_scout, h_scout, r_scout, metallic_val=0.01, normal_strength=2.6)

    quilt_u = np.abs(np.sin((uu + vv) * np.pi * 8.0))
    quilt_v = np.abs(np.sin((uu - vv) * np.pi * 8.0))
    puff = np.power(quilt_u * quilt_v, 0.38)
    h_gamb = 0.22 + puff * 0.56 + weave + (cloth_folds - 0.5) * 0.14
    base_gamb = np.stack([
        0.34 + puff * 0.16 + (cloth_folds - 0.5) * 0.08 + weave * 0.2,
        0.09 + puff * 0.05 + (cloth_folds - 0.5) * 0.03 + weave * 0.1,
        0.09 + puff * 0.05 + (cloth_folds - 0.5) * 0.03 + weave * 0.1,
    ], axis=-1)
    r_gamb = 0.84 - puff * 0.14
    save_pbr_maps("crimson_gambeson", base_gamb, h_gamb, r_gamb, metallic_val=0.01, normal_strength=3.2)

    # 9. KAMIENNY BRUK DZIEDZIŃCA (cobblestone_floor — do sceny test_stage_1a.tscn)
    cw_u = (fbm_periodic(RES, 6, 4, 1009) - 0.5) * 0.045
    cw_v = (fbm_periodic(RES, 6, 4, 1021) - 0.5) * 0.045
    _, cob_edge, cob_id = voronoi_periodic(RES, 10, 10, 1033, jitter=0.78, warp_u=cw_u, warp_v=cw_v)
    granite_macro = fbm_periodic(RES, 12, 5, 1049)
    granite_speck = fbm_periodic(RES, 64, 3, 1061)
    stone_dome = np.clip((cob_edge - 0.035) / 0.14, 0.0, 1.0)
    stone_dome = np.power(stone_dome, 0.55)
    mortar_mask = 1.0 - np.clip(cob_edge / 0.055, 0.0, 1.0)
    moss = np.clip((granite_macro - 0.52) * 3.5, 0.0, 1.0) * mortar_mask
    h_cob = stone_dome * (0.68 + granite_macro * 0.22 + (granite_speck - 0.5) * 0.08) + mortar_mask * 0.08
    tone = 0.24 + (cob_id - 0.5) * 0.10 + (granite_macro - 0.5) * 0.09 + (granite_speck - 0.5) * 0.07
    base_cob = np.stack([
        tone * (1.0 - mortar_mask) + (0.11 + moss * 0.06) * mortar_mask,
        (tone * 1.01) * (1.0 - mortar_mask) + (0.11 + moss * 0.16) * mortar_mask,
        (tone * 1.05) * (1.0 - mortar_mask) + (0.10 + moss * 0.05) * mortar_mask,
    ], axis=-1)
    r_cob = 0.62 * (1.0 - mortar_mask) + 0.93 * mortar_mask - (stone_dome * 0.10)
    save_pbr_maps("cobblestone_floor", base_cob, h_cob, r_cob, metallic_val=0.02, normal_strength=4.2)

    # 10. MUR CIOSOWY TWIERDZY / KLASZTORU (castle_wall_stone — do sceny test_stage_1a.tscn)
    bw_u = (fbm_periodic(RES, 8, 4, 1103) - 0.5) * 0.018
    bw_v = (fbm_periodic(RES, 8, 4, 1117) - 0.5) * 0.018
    brick_bevel, brick_id = ashlar_bricks_periodic(RES, rows=8, cols=4, seed=1129, warp_u=bw_u, warp_v=bw_v)
    chisel = fbm_periodic(RES, 24, 5, 1151, ridged=True)
    fine_grain = fbm_periodic(RES, 64, 3, 1163)
    h_wall = brick_bevel * (0.72 + (chisel - 0.5) * 0.18 + (fine_grain - 0.5) * 0.08) + (1.0 - brick_bevel) * 0.10
    wtone = 0.27 + (brick_id - 0.5) * 0.11 + (chisel - 0.5) * 0.08 + (fine_grain - 0.5) * 0.05
    w_mortar = 1.0 - brick_bevel
    base_wall = np.stack([
        wtone * brick_bevel + 0.13 * w_mortar,
        (wtone * 0.99) * brick_bevel + 0.13 * w_mortar,
        (wtone * 1.02) * brick_bevel + 0.12 * w_mortar,
    ], axis=-1)
    r_wall = 0.72 * brick_bevel + 0.94 * w_mortar
    save_pbr_maps("castle_wall_stone", base_wall, h_wall, r_wall, metallic_val=0.01, normal_strength=4.0)


if __name__ == "__main__":
    print("Generowanie 10 fotorealistycznych zestawów PBR 1024x1024...")
    build_all_realistic_textures()
    print("ZAKOŃCZONO GENEROWANIE TEKSTUR PBR 1024x1024.")
