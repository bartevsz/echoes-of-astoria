"""Generator proceduralnych, bezszwowych tekstur PBR terenu v2 (styl dark fantasy) dla Terrain3D.

Własne tekstury generowane z szumu (numpy + PIL) — plansza referencyjna służyła wyłącznie jako
inspiracja kolorystyki i charakteru (nic z niej nie jest wycinane ani kopiowane).
Każda tekstura: <nazwa>_alb_ht.png (RGB albedo + A wysokość) i <nazwa>_nrm_rgh.png (RGB normalna OpenGL
+ A szorstkość), 1024 px, bezszwowe (cały szum okresowy). Paleta: ciemna, zdesaturowana, chłodna
szaroniebieska i brązowa, wilgotne powierzchnie.
Uruchomienie: python3 assets/blender/terrain_v2_textures.py
"""
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

PROJECT_DIR = "/home/bartevsz/echoes-of-astoria"
PROJECT_TEX_DIR = os.path.join(PROJECT_DIR, "assets", "textures", "terrain_v2")
# Katalog wyjściowy można podmienić (TERRAIN_V2_OUT) — np. do porównania z bieżącym zestawem bez nadpisywania.
OUT_DIR = os.environ.get("TERRAIN_V2_OUT", PROJECT_TEX_DIR)
N = 1024

# Szablon .import (VRAM BPTC + mipmapy, jak wymaga Terrain3D); compress/normal_map=2 = wyłączone wykrywanie.
IMPORT_TEMPLATE = """[remap]

importer="texture"
type="CompressedTexture2D"

[deps]

source_file="{src}"

[params]

compress/mode=2
compress/high_quality=true
compress/high_quality_mode=0
compress/lossy_quality=0.7
compress/uastc_level=0
compress/rdo_quality_loss=0.0
compress/hdr_compression=1
compress/normal_map=2
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
mipmaps/preserve_alpha_test_coverage=false
mipmaps/alpha_test_threshold=0.5
roughness/mode=0
roughness/src_normal=""
process/channel_remap/red=0
process/channel_remap/green=1
process/channel_remap/blue=2
process/channel_remap/alpha=3
process/fix_alpha_border=true
process/premult_alpha=false
process/normal_map_invert_y=false
process/hdr_as_srgb=false
process/hdr_clamp_exposure=false
process/size_limit=0
detect_3d/compress_to=1
"""

# Matowe zakresy szorstkości gruntu (liniowe przemapowanie percentyli 1–99 % do [lo, hi]): wzór fug i kałuż
# zostaje, ale bez lustrzanych plam. Wartości przeniesione z ręcznego matowania agenta shaderów
# (scratchpad/cob/matte.py; średnie: bruk 0,74, droga 0,83, piasek 0,70, otoczaki 0,68).
# TODO(blocker: B22): zakresy do potwierdzenia w grze (oświetlenie + shader wilgoci).
ROUGH_RANGES = {
    "cobblestone": (0.72, 0.88),
    "muddy_road_dirt": (0.62, 0.86),
    "damp_shore_sand": (0.60, 0.80),
    "river_pebbles": (0.55, 0.75),
}

# Rozjaśnienie gruntu przy wodzie (torf, mokry piasek, muł między otoczakami): mnożnik luminancji
# przy lekkim zmniejszeniu nasycenia (SHORE_DESAT). Brzegi były zbyt ciemne (średnio ok. 0,1 sRGB).
# Shader terenu dodatkowo podnosi ciemne albedo (terrain_albedo_gamma) — nie podwajać rozjaśnienia.
# TODO(blocker: B23): mnożniki do potwierdzenia razem z wartością terrain_albedo_gamma.
SHORE_ALBEDO_GAIN = {"wetland_peat": 1.25, "damp_shore_sand": 1.22, "silt": 1.25}
SHORE_DESAT = 0.2  # ≈ 1 − 1/gain: chroma (nasycenie bezwzględne) zostaje na dawnym poziomie


# --- szum okresowy ------------------------------------------------------------

def vnoise(cells, seed, n=N):
    """Okresowy szum wartości (interpolacja kubiczna Hermite'a), wynik 0..1."""
    rng = np.random.default_rng(seed)
    g = rng.random((cells, cells))
    t = np.arange(n) * cells / n
    i0 = np.floor(t).astype(int)
    f = t - i0
    f = f * f * (3 - 2 * f)
    i1 = (i0 + 1) % cells
    a = g[i0][:, i0] * (1 - f)[None, :] + g[i0][:, i1] * f[None, :]
    b = g[i1][:, i0] * (1 - f)[None, :] + g[i1][:, i1] * f[None, :]
    return a * (1 - f)[:, None] + b * f[:, None]


def vnoise_aniso(cells_x, cells_y, seed, n=N):
    """Okresowy szum wartości o różnej skali w X i Y (słoje drewna, kora, koleiny)."""
    rng = np.random.default_rng(seed)
    g = rng.random((cells_y, cells_x))
    tx = np.arange(n) * cells_x / n
    ty = np.arange(n) * cells_y / n
    ix0, iy0 = np.floor(tx).astype(int), np.floor(ty).astype(int)
    fx, fy = tx - ix0, ty - iy0
    fx = fx * fx * (3 - 2 * fx)
    fy = fy * fy * (3 - 2 * fy)
    ix1, iy1 = (ix0 + 1) % cells_x, (iy0 + 1) % cells_y
    a = g[iy0][:, ix0] * (1 - fx)[None, :] + g[iy0][:, ix1] * fx[None, :]
    b = g[iy1][:, ix0] * (1 - fx)[None, :] + g[iy1][:, ix1] * fx[None, :]
    return a * (1 - fy)[:, None] + b * fy[:, None]


def fbm_aniso(base_x, base_y, octaves, seed, gain=0.5):
    out = np.zeros((N, N))
    amp, tot = 1.0, 0.0
    for o in range(octaves):
        out += vnoise_aniso(base_x * 2 ** o, base_y * 2 ** o, seed + o * 101) * amp
        tot += amp
        amp *= gain
    return out / tot


def fbm(base, octaves, seed, gain=0.5):
    out = np.zeros((N, N))
    amp, tot = 1.0, 0.0
    for o in range(octaves):
        out += vnoise(base * 2 ** o, seed + o * 101) * amp
        tot += amp
        amp *= gain
    return out / tot


def voronoi(cells, seed, jitter=0.9):
    """Okresowy Voronoi z jednym punktem na komórkę: (F1, F2, id komórki), odległości w jednostkach komórki."""
    rng = np.random.default_rng(seed)
    pts = 0.5 + (rng.random((cells, cells, 2)) - 0.5) * jitter
    y, x = np.mgrid[0:N, 0:N] * (cells / N)
    cx, cy = np.floor(x).astype(int), np.floor(y).astype(int)
    f1 = np.full((N, N), 9.0)
    f2 = np.full((N, N), 9.0)
    ids = np.zeros((N, N), dtype=int)
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            nx, ny = (cx + dx) % cells, (cy + dy) % cells
            p = pts[ny, nx]
            d = np.hypot(cx + dx + p[..., 0] - x, cy + dy + p[..., 1] - y)
            idv = ny * cells + nx
            closer = d < f1
            f2 = np.where(closer, f1, np.minimum(f2, d))
            ids = np.where(closer, idv, ids)
            f1 = np.where(closer, d, f1)
    return f1, f2, ids


def warp(arr, amount, seed):
    """Okresowe zaburzenie domeny (przesunięcie pikseli wg szumu)."""
    wx = (fbm(4, 3, seed) - 0.5) * amount
    wy = (fbm(4, 3, seed + 7) - 0.5) * amount
    y, x = np.mgrid[0:N, 0:N]
    return arr[(y + wy).astype(int) % N, (x + wx).astype(int) % N]


def norm01(a):
    return (a - a.min()) / max(a.max() - a.min(), 1e-9)


def colorize(t, stops):
    """Mapa koloru z listy (pozycja, (r, g, b)) dla t w 0..1."""
    pos = np.array([s[0] for s in stops])
    cols = np.array([s[1] for s in stops], dtype=np.float64)
    out = np.zeros(t.shape + (3,))
    for c in range(3):
        out[..., c] = np.interp(t, pos, cols[:, c])
    return out


def lift_albedo(alb, gain, desat=SHORE_DESAT):
    """Podnosi luminancję albedo o `gain` i lekko odbarwia (desat 0..1), bez przesterowania."""
    lum = (alb[..., 0] * 0.2126 + alb[..., 1] * 0.7152 + alb[..., 2] * 0.0722)[..., None]
    return np.clip((lum + (alb - lum) * (1.0 - desat)) * gain, 0.0, 1.0)


def save(name, albedo, height, rough, strength, flat_mask=None):
    """Zapis pary tekstur Terrain3D. `flat_mask` (0..1) spłaszcza normalne (np. dawne obrzeża kałuż),
    a dla nazw z ROUGH_RANGES szorstkość jest matowana do zadanego zakresu."""
    os.makedirs(OUT_DIR, exist_ok=True)
    h = norm01(height)
    dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * strength
    dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * strength
    nrm = np.dstack([-dx, dy, np.ones_like(h)])
    nrm /= np.linalg.norm(nrm, axis=-1, keepdims=True)
    nrm_enc = nrm * 0.5 + 0.5
    if flat_mask is not None:
        k = np.clip(flat_mask, 0.0, 1.0)[..., None]
        nrm_enc = nrm_enc * (1.0 - k) + np.array([0.5, 0.5, 1.0]) * k
    rough = np.clip(rough, 0.0, 1.0)
    if name in ROUGH_RANGES:
        lo, hi = ROUGH_RANGES[name]
        q0, q1 = np.percentile(rough, 1), np.percentile(rough, 99)
        rough = lo + (hi - lo) * np.clip((rough - q0) / max(q1 - q0, 1e-4), 0.0, 1.0)
    alb = np.dstack([np.clip(albedo, 0, 1), h])
    nr = np.dstack([nrm_enc, rough])
    for suffix, arr in (("alb_ht", alb), ("nrm_rgh", nr)):
        path = os.path.join(OUT_DIR, "%s_%s.png" % (name, suffix))
        Image.fromarray((arr * 255).round().astype(np.uint8), mode="RGBA").save(path)
        imp = path + ".import"
        if OUT_DIR == PROJECT_TEX_DIR and not os.path.exists(imp):
            src = "res://" + os.path.relpath(path, PROJECT_DIR)
            open(imp, "w", encoding="utf-8").write(IMPORT_TEMPLATE.format(src=src))
    print("OK", name, "szorstkość śr. %.3f" % float(rough.mean()))


# --- tekstury -----------------------------------------------------------------

def cliff_slate():
    """Warstwowy łupek klifowy z pęknięciami (zastępuje dawną skałę klifu)."""
    y = np.mgrid[0:N, 0:N][0] / N
    n = fbm(4, 5, 11)
    layers = (y * 9.0 + n * 1.6) % 1.0  # 9 warstw na kafel (okresowe)
    step = np.clip(layers * 4.0, 0, 1) * 0.35 + np.floor((y * 9.0 + n * 1.6)) % 3 * 0.12
    f1, f2, ids = voronoi(6, 12, 1.0)
    cracks = np.clip((f2 - f1) * 22.0, 0, 1)
    detail = fbm(32, 4, 13)
    h = step * 1.7 + detail * 0.3 + cracks * 0.2 + fbm(8, 3, 14) * 0.25
    h = warp(h, 20, 15)
    tone = norm01(fbm(6, 4, 16) * 0.6 + (ids % 7) / 7.0 * 0.25 + detail * 0.3)
    alb = colorize(tone, [(0, (0.10, 0.11, 0.13)), (0.5, (0.21, 0.23, 0.26)), (1, (0.33, 0.34, 0.36))])
    alb *= (0.7 + 0.3 * cracks)[..., None] * (0.8 + 0.35 * norm01(step))[..., None]
    wet = np.clip((fbm(5, 3, 17) - 0.55) * 4, 0, 1)
    alb *= (1 - wet * 0.25)[..., None]
    save("cliff_slate", alb, h, 0.78 - wet * 0.35 - (1 - cracks) * 0.1, 6.0)


def alpine_crag():
    """Kanciasty granit z szronem na wypukłościach."""
    f1, f2, ids = voronoi(7, 21, 1.0)
    rng = np.random.default_rng(22)
    k = 7 * 7
    ax, ay, base = rng.normal(size=k), rng.normal(size=k), rng.random(k)
    y, x = np.mgrid[0:N, 0:N] / N * 7
    facet = base[ids] + (ax[ids] * (x % 1) + ay[ids] * (y % 1)) * 0.25
    edges = np.clip((f2 - f1) * 6.0, 0, 1)
    h = facet * 0.5 + edges * 0.3 + fbm(24, 4, 23) * 0.3
    tone = norm01(fbm(8, 4, 24) + base[ids] * 0.5)
    alb = colorize(tone, [(0, (0.17, 0.19, 0.22)), (0.6, (0.34, 0.37, 0.41)), (1, (0.48, 0.50, 0.53))])
    alb *= (0.6 + 0.4 * edges)[..., None]
    hn = norm01(h)
    frost = np.clip((hn - 0.72) * 3.5 + (fbm(16, 3, 25) - 0.55) * 2.0, 0, 1) * 0.85
    alb = alb * (1 - frost[..., None]) + np.array([0.78, 0.82, 0.86]) * frost[..., None]
    save("alpine_crag", alb, h, 0.7 - frost * 0.25, 5.0)


def river_pebbles():
    """Mokre otoczaki korytowe: kopuły w komórkach Voronoi, ciemne szczeliny z mułem."""
    f1, f2, ids = voronoi(20, 31, 0.8)
    f1b, f2b, idsb = voronoi(34, 32, 0.8)
    big = np.clip(1 - (f1 / 0.40) ** 2, 0, 1)
    gap = np.clip((f2 - f1) * 5, 0, 1)
    small = np.clip(1 - (f1b / 0.38) ** 2, 0, 1) * 0.5
    dome = np.maximum(np.sqrt(big) * gap, np.sqrt(small) * np.clip((f2b - f1b) * 5, 0, 1) * (gap < 0.5))
    h = dome + fbm(40, 3, 33) * 0.08
    rng = np.random.default_rng(34)
    pal = np.array([(0.18, 0.18, 0.19), (0.25, 0.24, 0.23), (0.14, 0.15, 0.17), (0.30, 0.28, 0.25), (0.21, 0.22, 0.24)])
    col = pal[rng.integers(0, len(pal), 20 * 20)][ids] * (0.75 + 0.5 * rng.random(20 * 20))[ids][..., None]
    silt = lift_albedo(np.array([0.10, 0.09, 0.08]), SHORE_ALBEDO_GAIN["silt"])  # muł w szczelinach
    m = np.clip(dome * 6, 0, 1)[..., None]
    alb = col * m + silt * (1 - m)
    alb *= (0.85 + 0.3 * fbm(32, 3, 35))[..., None]
    save("river_pebbles", alb, h, 0.25 + (1 - m[..., 0]) * 0.2 + dome * 0.15, 7.0)


def wetland_peat():
    """Mokry torf i błoto: włókniste smugi i płytkie zagłębienia (dawne kałuże).
    Wilgoć i połysk daje teraz shader (maska wilgoci + odległość od wody), więc tekstura jest matowa:
    szorstkość ok. 0,74–0,84 bez „soczewek” kałuż, a normalne na obrzeżach zagłębień są spłaszczone."""
    base = fbm(6, 5, 41)
    fibers = vnoise(8, 42)
    streak = fbm(64, 3, 43) * np.clip((fibers - 0.4) * 3, 0, 1)
    puddle = np.clip((0.38 - fbm(5, 4, 44)) * 8, 0, 1)
    h = base * 0.6 + streak * 0.2 + fbm(48, 3, 45) * 0.2 - puddle * 0.4
    tone = norm01(base + streak * 0.3)
    alb = colorize(tone, [(0, (0.06, 0.05, 0.04)), (0.5, (0.13, 0.10, 0.07)), (1, (0.22, 0.18, 0.12))])
    grass = np.clip((fbm(12, 3, 46) - 0.6) * 5, 0, 1) * (1 - puddle)
    alb = alb * (1 - grass[..., None] * 0.6) + np.array([0.16, 0.17, 0.09]) * grass[..., None] * 0.6
    # Zagłębienia tylko lekko ciemniejsze (dawniej 0,5) — bez ciemnych plam-soczewek.
    alb = alb * (1 - puddle[..., None] * 0.25) + np.array([0.05, 0.06, 0.07]) * puddle[..., None] * 0.25
    alb = lift_albedo(alb, SHORE_ALBEDO_GAIN["wetland_peat"])
    # Matowanie (port z scratchpad/cob/matte.py agenta shaderów): z pierwotnej szorstkości wyznacza
    # obszar kałuż, wygładza kanał i podnosi go do 0,74–0,84; normalne spłaszczone na obrzeżach.
    r = np.round(np.clip(0.85 - puddle * 0.75 - (1 - tone) * 0.15, 0, 1) * 255.0) / 255.0
    pud = np.clip((0.6 - r) / 0.3, 0.0, 1.0)
    pm = np.asarray(Image.fromarray((pud * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(12))).astype(np.float64) / 255.0
    pm = np.clip(pm * 1.6, 0.0, 1.0)
    rr = np.maximum(r, 0.78)
    rr = np.asarray(Image.fromarray((rr * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(6))).astype(np.float64) / 255.0
    rough = 0.74 + (np.clip(rr, 0.78, 0.9) - 0.78) / 0.12 * 0.1
    save("wetland_peat", alb, h, rough, 4.0, flat_mask=pm * 0.85)


def forest_needles():
    """Ściółka iglasta: igły, gałązki, kępki mchu na ciemnej wilgotnej ziemi."""
    img = Image.new("L", (N, N), 0)
    d = ImageDraw.Draw(img)
    rng = np.random.default_rng(51)
    for _ in range(9000):
        x0, y0 = rng.random(2) * N
        a = rng.random() * np.pi
        ln = rng.uniform(8, 22)
        c = int(rng.uniform(120, 255))
        for ox in (-N, 0, N):
            for oy in (-N, 0, N):
                if -30 < x0 + ox < N + 30 and -30 < y0 + oy < N + 30:
                    d.line([(x0 + ox, y0 + oy), (x0 + ox + np.cos(a) * ln, y0 + oy + np.sin(a) * ln)], fill=c, width=1)
    for _ in range(60):  # gałązki
        x0, y0 = rng.random(2) * N
        a = rng.random() * np.pi
        ln = rng.uniform(40, 120)
        for ox in (-N, 0, N):
            for oy in (-N, 0, N):
                d.line([(x0 + ox, y0 + oy), (x0 + ox + np.cos(a) * ln, y0 + oy + np.sin(a) * ln)], fill=200, width=3)
    needles = np.asarray(img).astype(np.float64) / 255.0
    soil = fbm(8, 5, 52)
    moss = np.clip((fbm(6, 4, 53) - 0.58) * 5, 0, 1)
    h = soil * 0.4 + needles * 0.45 + moss * 0.25 + fbm(64, 2, 54) * 0.1
    alb = colorize(norm01(soil), [(0, (0.05, 0.04, 0.03)), (1, (0.14, 0.10, 0.07))])
    ncol = colorize(norm01(fbm(16, 3, 55)), [(0, (0.22, 0.13, 0.07)), (1, (0.37, 0.23, 0.12))])
    alb = alb * (1 - needles[..., None]) + ncol * needles[..., None]
    alb = alb * (1 - moss[..., None]) + np.array([0.13, 0.19, 0.07]) * moss[..., None]
    save("forest_needles", alb, h, 0.85 - moss * 0.12 - (1 - norm01(soil)) * 0.1, 5.0)


def moss_lichen():
    """Mech i porosty na kamieniu (nakładka na skały przy lasach i jaskiniach)."""
    stone = fbm(8, 5, 61)
    moss = np.clip((fbm(5, 5, 62) - 0.45) * 4, 0, 1)
    f1, f2, ids = voronoi(26, 63, 1.0)
    rng = np.random.default_rng(64)
    keep = rng.random(26 * 26) < 0.35
    lichen = np.clip((0.33 - f1) * 8, 0, 1) * keep[ids] * (1 - moss)
    tuft = fbm(48, 3, 65)
    h = stone * 0.4 + moss * (0.35 + tuft * 0.3) + lichen * 0.1
    alb = colorize(norm01(stone), [(0, (0.15, 0.16, 0.17)), (1, (0.29, 0.30, 0.30))])
    mcol = colorize(tuft, [(0, (0.09, 0.13, 0.05)), (1, (0.25, 0.32, 0.12))])
    alb = alb * (1 - moss[..., None]) + mcol * moss[..., None]
    alb = alb * (1 - lichen[..., None]) + np.array([0.52, 0.55, 0.45]) * lichen[..., None]
    save("moss_lichen", alb, h, 0.8 + moss * 0.15, 5.0)


def cobblestone():
    """Bruk twierdzy: kamienie w ciemnej, błotnistej spoinie."""
    y, x = np.mgrid[0:N, 0:N] / N
    rows = 14
    row = np.floor(y * rows).astype(int)
    xs = (x * 12 + (row % 2) * 0.5 + (fbm(4, 2, 71) - 0.5) * 0.4) % 12
    f1, f2, ids = voronoi(14, 72, 0.5)
    cellx = (xs % 1.0 - 0.5) * 2
    celly = ((y * rows) % 1.0 - 0.5) * 2
    box = 1 - np.maximum(np.abs(cellx) ** 3, np.abs(celly) ** 3)
    stone_id = row * 12 + np.floor(xs).astype(int)
    rng = np.random.default_rng(73)
    jit = rng.random(rows * 12 + 12)
    h = np.clip(box * 1.6, 0, 1) ** 0.6 * (0.8 + 0.2 * jit[stone_id]) + fbm(32, 3, 74) * 0.12
    mortar = np.clip(1 - box * 2.5, 0, 1)
    tone = norm01(jit[stone_id] * 0.6 + fbm(16, 4, 75) * 0.6)
    alb = colorize(tone, [(0, (0.12, 0.12, 0.13)), (0.6, (0.22, 0.22, 0.23)), (1, (0.32, 0.31, 0.30))])
    alb = alb * (1 - mortar[..., None]) + np.array([0.07, 0.06, 0.05]) * mortar[..., None]
    moss = np.clip((fbm(10, 3, 76) - 0.62) * 5, 0, 1) * mortar
    alb = alb * (1 - moss[..., None]) + np.array([0.12, 0.16, 0.07]) * moss[..., None]
    save("cobblestone", alb, h, 0.62 + mortar * 0.3, 7.0)


def damp_meadow_grass():
    """Wilgotna, mroczna trawa łąkowa dark-fantasy (zastępuje jasną t3d_grass)."""
    soil = fbm(6, 5, 81)
    tuft = fbm(16, 4, 82)
    fine = fbm(48, 3, 83)
    img = Image.new("L", (N, N), 0)
    d = ImageDraw.Draw(img)
    rng = np.random.default_rng(84)
    for _ in range(11000):
        x0, y0 = rng.random(2) * N
        a = rng.uniform(-np.pi, np.pi)
        ln = rng.uniform(7, 19)
        c = int(rng.uniform(110, 255))
        for ox in (-N, 0, N):
            for oy in (-N, 0, N):
                if -24 < x0 + ox < N + 24 and -24 < y0 + oy < N + 24:
                    d.line([(x0 + ox, y0 + oy), (x0 + ox + np.cos(a) * ln, y0 + oy + np.sin(a) * ln)], fill=c, width=1)
    blades = np.asarray(img).astype(np.float64) / 255.0
    damp = np.clip((0.46 - fbm(5, 3, 85)) * 4.5, 0, 1)
    dry = np.clip((fbm(10, 3, 86) - 0.62) * 4.5, 0, 1) * (1 - damp)
    h = soil * 0.35 + tuft * 0.30 + blades * 0.25 + fine * 0.10 - damp * 0.12
    tone = norm01(tuft * 0.65 + fine * 0.35)
    grass_col = colorize(tone, [
        (0.0, (0.07, 0.10, 0.05)),
        (0.45, (0.13, 0.18, 0.08)),
        (0.8, (0.18, 0.23, 0.10)),
        (1.0, (0.22, 0.26, 0.12)),
    ])
    soil_col = colorize(norm01(soil), [(0, (0.06, 0.05, 0.04)), (1, (0.13, 0.10, 0.07))])
    cover = np.clip(0.55 + blades * 0.45 + (tuft - 0.4) * 0.5, 0.25, 1.0)
    alb = soil_col * (1 - cover[..., None]) + grass_col * cover[..., None]
    alb = alb * (1 - dry[..., None] * 0.45) + np.array([0.22, 0.19, 0.11]) * (dry[..., None] * 0.45)
    alb *= (1 - damp * 0.28)[..., None]
    rough = 0.84 - damp * 0.36 - blades * 0.05
    save("damp_meadow_grass", alb, h, rough, 3.8)


def damp_shore_sand():
    """Mokry, ciemny piasek i drobny żwir nadmorski z falami i kamykami."""
    y, x = np.mgrid[0:N, 0:N] / N
    n_warp = fbm(4, 3, 91)
    ripples = 0.5 + 0.5 * np.sin((y * 12.0 + n_warp * 1.4) * 2.0 * np.pi)
    grain = fbm(64, 4, 92)
    f1, f2, ids = voronoi(36, 93, 0.85)
    rng = np.random.default_rng(94)
    keep = rng.random(36 * 36) < 0.28
    pebble = np.clip(1.0 - (f1 / 0.26) ** 2, 0, 1) * keep[ids]
    wet = np.clip(0.55 + (fbm(6, 3, 95) - 0.45) * 1.8, 0.2, 1.0)
    h = ripples * 0.32 + fbm(8, 4, 96) * 0.28 + grain * 0.18 + np.sqrt(pebble) * 0.32
    tone = norm01(fbm(12, 4, 97) * 0.55 + grain * 0.35 + ripples * 0.10)
    alb = colorize(tone, [
        (0.0, (0.11, 0.11, 0.10)),
        (0.5, (0.18, 0.17, 0.15)),
        (1.0, (0.25, 0.23, 0.20)),
    ])
    pcol = colorize((ids % 9) / 8.0, [(0, (0.09, 0.09, 0.10)), (1, (0.24, 0.23, 0.21))])
    pm = np.clip(pebble * 3.0, 0, 1)[..., None]
    alb = alb * (1 - pm) + pcol * pm
    alb *= (1 - wet * 0.22)[..., None]
    alb = lift_albedo(alb, SHORE_ALBEDO_GAIN["damp_shore_sand"])
    rough = 0.58 - wet * 0.34 - pm[..., 0] * 0.08
    save("damp_shore_sand", alb, h, rough, 4.2)


def muddy_road_dirt():
    """Błotnista ziemia i wydeptane drogi z koleinami, drobnym żwirem i kałużami."""
    y, x = np.mgrid[0:N, 0:N] / N
    ruts = fbm_aniso(16, 4, 4, 101)
    base = fbm(6, 5, 102)
    fine = fbm(48, 3, 103)
    f1, f2, ids = voronoi(28, 104, 0.9)
    rng = np.random.default_rng(105)
    keep = rng.random(28 * 28) < 0.25
    gravel = np.clip(1.0 - (f1 / 0.28) ** 2, 0, 1) * keep[ids]
    puddle = np.clip((0.40 - (base * 0.65 + ruts * 0.35)) * 7.0, 0, 1)
    h = base * 0.45 + ruts * 0.35 + fine * 0.15 + np.sqrt(gravel) * 0.25 - puddle * 0.35
    tone = norm01(base * 0.5 + ruts * 0.35 + fine * 0.25)
    alb = colorize(tone, [
        (0.0, (0.07, 0.055, 0.04)),
        (0.45, (0.14, 0.11, 0.08)),
        (0.85, (0.21, 0.17, 0.12)),
        (1.0, (0.26, 0.22, 0.16)),
    ])
    gcol = colorize((ids % 7) / 6.0, [(0, (0.16, 0.16, 0.16)), (1, (0.30, 0.28, 0.25))])
    gm = np.clip(gravel * 3.5, 0, 1)[..., None] * (1 - puddle[..., None] * 0.7)
    alb = alb * (1 - gm) + gcol * gm
    alb = alb * (1 - puddle[..., None] * 0.45) + np.array([0.05, 0.045, 0.04]) * (puddle[..., None] * 0.45)
    rough = 0.84 - puddle * 0.68 - (1 - tone) * 0.12
    save("muddy_road_dirt", alb, h, rough, 5.2)


def coastal_cliff():
    """Coastal Cliff Rock: ciężkie warstwowe skały klifowe z pionowymi pęknięciami i algami."""
    y = np.mgrid[0:N, 0:N][0] / N
    n = fbm(4, 5, 111)
    strata = (y * 6.0 + n * 1.35) % 1.0
    ledge = np.clip(strata * 3.0, 0, 1) * 0.45 + (np.floor(y * 6.0 + n * 1.35) % 4) * 0.10
    f1, f2, ids = voronoi(5, 112, 0.95)
    cracks = np.clip((f2 - f1) * 14.0, 0, 1)
    rough_rock = fbm(24, 4, 113)
    h = ledge * 1.3 + rough_rock * 0.45 + cracks * 0.35 + fbm(8, 3, 114) * 0.3
    h = warp(h, 24, 115)
    tone = norm01(fbm(6, 4, 116) * 0.55 + rough_rock * 0.3 + (ids % 6) / 6.0 * 0.25)
    alb = colorize(tone, [
        (0.0, (0.09, 0.10, 0.10)),
        (0.5, (0.19, 0.20, 0.19)),
        (1.0, (0.31, 0.31, 0.29)),
    ])
    alb *= (0.62 + 0.38 * cracks)[..., None] * (0.78 + 0.30 * norm01(ledge))[..., None]
    algae = np.clip((fbm(8, 3, 117) - 0.62) * 5.0, 0, 1) * (1 - norm01(ledge) * 0.5)
    alb = alb * (1 - algae[..., None] * 0.45) + np.array([0.11, 0.15, 0.08]) * (algae[..., None] * 0.45)
    wet = np.clip((fbm(5, 3, 118) - 0.48) * 3.5, 0, 1)
    alb *= (1 - wet * 0.22)[..., None]
    rough = 0.80 - wet * 0.32 - (1 - cracks) * 0.12
    save("coastal_cliff", alb, h, rough, 6.5)


def volcanic_obsidian():
    """Volcanic Obsidian Rock: ostry, szklisty czarny obsydian z przełamem muszlowym."""
    f1, f2, ids = voronoi(7, 121, 1.0)
    f1b, f2b, idsb = voronoi(15, 122, 0.95)
    rng = np.random.default_rng(123)
    k = 7 * 7
    ax, ay, base = rng.normal(size=k), rng.normal(size=k), rng.random(k)
    y, x = np.mgrid[0:N, 0:N] / N * 7.0
    facet = base[ids] * 0.6 + (ax[ids] * (x % 1.0) + ay[ids] * (y % 1.0)) * 0.28
    conchoidal = 0.5 + 0.5 * np.sin(f1 * 18.0 + fbm(12, 3, 124) * 4.0)
    crevice = np.clip((f2 - f1) * 14.0, 0, 1)
    sub_crevice = np.clip((f2b - f1b) * 12.0, 0, 1)
    h = facet * 0.65 + crevice * 0.45 + sub_crevice * 0.18 + conchoidal * 0.12 + fbm(32, 3, 125) * 0.08
    tone = norm01(facet * 0.5 + conchoidal * 0.25 + fbm(12, 3, 126) * 0.35)
    alb = colorize(tone, [
        (0.0, (0.025, 0.028, 0.036)),
        (0.55, (0.065, 0.072, 0.088)),
        (1.0, (0.14, 0.15, 0.18)),
    ])
    ash = np.clip((1.0 - crevice) * 1.4, 0, 1)
    alb = alb * (1 - ash[..., None] * 0.6) + np.array([0.08, 0.08, 0.09]) * (ash[..., None] * 0.6)
    # Szklisty połysk na gładkich płaszczyznach, matowy pył w szczelinach
    rough = 0.16 + conchoidal * 0.10 + ash * 0.62 + (1 - sub_crevice) * 0.15
    save("volcanic_obsidian", alb, h, rough, 7.5)


def barrow_runestone():
    """Ancient Barrow Runestone: omszałe kamienne płyty z rytymi runami."""
    y, x = np.mgrid[0:N, 0:N] / N
    cols, rows = 2, 2
    gx = (x * cols) % 1.0
    gy = (y * rows) % 1.0
    bx = np.minimum(gx, 1.0 - gx)
    by = np.minimum(gy, 1.0 - gy)
    edge = np.minimum(bx, by)
    slab = np.clip(edge * 22.0, 0, 1) ** 0.55
    joint = 1.0 - slab

    # Wyryte ramki i runy w stylu Elder Futhark (okresowe, na każdej płycie)
    carve_img = Image.new("L", (N, N), 0)
    d = ImageDraw.Draw(carve_img)
    # Proste geometryczne runy w siatce [0..1] x [0..1]
    runes = [
        [((0.2, 0.0), (0.2, 1.0)), ((0.2, 0.15), (0.85, 0.35)), ((0.2, 0.45), (0.78, 0.62))],  # Fehu
        [((0.15, 0.0), (0.15, 1.0)), ((0.15, 0.15), (0.85, 0.5)), ((0.85, 0.5), (0.15, 0.85))],  # Thurisaz
        [((0.2, 0.0), (0.2, 1.0)), ((0.2, 0.05), (0.8, 0.32)), ((0.8, 0.32), (0.2, 0.55)), ((0.2, 0.55), (0.85, 1.0))],  # Raido
        [((0.15, 0.05), (0.85, 0.95)), ((0.85, 0.05), (0.15, 0.95))],  # Gebo
        [((0.5, 0.0), (0.5, 1.0)), ((0.15, 0.3), (0.5, 0.0)), ((0.85, 0.3), (0.5, 0.0))],  # Tiwaz
        [((0.15, 0.0), (0.15, 1.0)), ((0.85, 0.0), (0.85, 1.0)), ((0.15, 0.1), (0.85, 0.9)), ((0.85, 0.1), (0.15, 0.9))],  # Dagaz
        [((0.5, 0.0), (0.5, 1.0)), ((0.5, 0.45), (0.15, 0.08)), ((0.5, 0.45), (0.85, 0.08))],  # Algiz
        [((0.2, 0.0), (0.2, 1.0)), ((0.8, 0.0), (0.8, 1.0)), ((0.2, 0.15), (0.5, 0.48)), ((0.8, 0.15), (0.5, 0.48))],  # Ehwaz
    ]
    sw, sh = N // cols, N // rows
    for ry in range(rows):
        for rx in range(cols):
            ox, oy = rx * sw, ry * sh
            pad = 44
            d.rectangle([ox + pad, oy + pad, ox + sw - pad, oy + sh - pad], outline=210, width=7)
            d.rectangle([ox + pad + 18, oy + pad + 18, ox + sw - pad - 18, oy + sh - pad - 18], outline=150, width=4)
            # Rząd 4 run pośrodku płyty
            inner_w = sw - 2 * (pad + 34)
            cell_w = inner_w // 4
            for k in range(4):
                glyph = runes[(ry * 5 + rx * 3 + k) % len(runes)]
                gx0 = ox + pad + 34 + k * cell_w + 10
                gy0 = oy + sh // 2 - 58
                gw, gh = cell_w - 20, 116
                for (p0, p1) in glyph:
                    d.line([(gx0 + p0[0] * gw, gy0 + p0[1] * gh), (gx0 + p1[0] * gw, gy0 + p1[1] * gh)], fill=235, width=7)

    carve = np.asarray(carve_img).astype(np.float64) / 255.0
    carve = warp(carve, 5, 131)
    stone = fbm(8, 5, 132)
    f1, f2, _ = voronoi(10, 133, 1.0)
    cracks = np.clip((f2 - f1) * 18.0, 0, 1)
    moss = np.clip((fbm(6, 4, 134) - 0.52) * 3.5 + joint * 0.85, 0, 1) * np.clip(joint * 2.2 + (fbm(10, 3, 135) - 0.45) * 1.4, 0, 1)
    h = slab * 0.65 + stone * 0.25 + cracks * 0.12 - carve * 0.32 + moss * 0.14
    tone = norm01(stone * 0.7 + fbm(24, 3, 136) * 0.3)
    alb = colorize(tone, [
        (0.0, (0.14, 0.15, 0.14)),
        (0.55, (0.23, 0.25, 0.23)),
        (1.0, (0.32, 0.33, 0.30)),
    ])
    alb *= (0.55 + 0.45 * cracks)[..., None] * (1.0 - carve * 0.48)[..., None] * (1.0 - joint * 0.55)[..., None]
    mcol = colorize(fbm(32, 3, 137), [(0, (0.09, 0.14, 0.05)), (1, (0.20, 0.27, 0.09))])
    alb = alb * (1 - moss[..., None]) + mcol * moss[..., None]
    rough = 0.78 - carve * 0.12 + moss * 0.14 - joint * 0.10
    save("barrow_runestone", alb, h, rough, 6.2)


def castle_stone():
    """Stagshead Castle Stone: ciosany ciemny kamień zamkowy z zaprawą i zaciekami."""
    y, x = np.mgrid[0:N, 0:N] / N
    rows = 8
    cols = 4
    row = np.floor(y * rows).astype(int)
    xs = (x * cols + (row % 2) * 0.5 + (fbm(4, 2, 141) - 0.5) * 0.06) % cols
    cx = (xs % 1.0 - 0.5) * 2.0
    cy = ((y * rows) % 1.0 - 0.5) * 2.0
    bevel = 1.0 - np.maximum(np.abs(cx) ** 6, np.abs(cy) ** 5)
    mortar = np.clip(1.0 - bevel * 4.5, 0, 1)
    block_id = row * cols + np.floor(xs).astype(int)
    rng = np.random.default_rng(142)
    b_val = rng.random(rows * cols + cols)
    pit = fbm(24, 4, 143)
    h = np.clip(bevel * 2.2, 0, 1) ** 0.5 * (0.78 + 0.22 * b_val[block_id]) + pit * 0.18 - mortar * 0.45
    tone = norm01(b_val[block_id] * 0.5 + fbm(12, 4, 144) * 0.4 + pit * 0.25)
    alb = colorize(tone, [
        (0.0, (0.12, 0.13, 0.14)),
        (0.55, (0.21, 0.22, 0.23)),
        (1.0, (0.31, 0.32, 0.32)),
    ])
    alb = alb * (1 - mortar[..., None]) + np.array([0.07, 0.07, 0.065]) * mortar[..., None]
    stain = np.clip((fbm_aniso(8, 3, 3, 145) - 0.58) * 3.5, 0, 1)
    alb = alb * (1 - stain[..., None] * 0.35) + np.array([0.10, 0.13, 0.08]) * (stain[..., None] * 0.35)
    rough = 0.72 + mortar * 0.22 - stain * 0.15
    save("castle_stone", alb, h, rough, 6.5)


def hamlet_timber():
    """Weathered Hamlet Timber: stare, ciemne deski dębowe z wyraźnymi słojami."""
    y, x = np.mgrid[0:N, 0:N] / N
    planks = 6
    pid = np.floor(y * planks).astype(int)
    py = (y * planks) % 1.0
    seam_h = np.clip(1.0 - np.minimum(py, 1.0 - py) * 28.0, 0, 1)
    rng = np.random.default_rng(151)
    p_off = rng.random(planks)
    p_tone = rng.random(planks)
    # Pionowe łączenia desek przesunięte dla każdej deski
    px = (x + p_off[pid]) % 1.0
    seam_v = np.clip(1.0 - np.minimum(px, 1.0 - px) * 75.0, 0, 1)
    seam = np.maximum(seam_h, seam_v)

    grain = fbm_aniso(4, 36, 4, 152)
    fine = fbm_aniso(8, 72, 3, 153)
    rings = 0.5 + 0.5 * np.sin((y * 28.0 + fbm_aniso(3, 12, 3, 154) * 3.2) * np.pi)
    wood = grain * 0.55 + rings * 0.25 + fine * 0.20
    h = wood * 0.55 + (1 - seam) * 0.45
    tone = norm01(wood * 0.65 + p_tone[pid] * 0.35)
    alb = colorize(tone, [
        (0.0, (0.09, 0.065, 0.045)),
        (0.5, (0.18, 0.135, 0.09)),
        (1.0, (0.29, 0.23, 0.16)),
    ])
    alb *= (1.0 - seam * 0.75)[..., None]
    weather = np.clip((fbm(8, 3, 155) - 0.58) * 3.5, 0, 1)
    alb = alb * (1 - weather[..., None] * 0.3) + np.array([0.16, 0.15, 0.14]) * (weather[..., None] * 0.3)
    rough = 0.80 + seam * 0.15 - weather * 0.08
    save("hamlet_timber", alb, h, rough, 5.5)


def dark_thatch():
    """Dark Thatch & Reed: warstwowa, ciemna strzecha z wiązek trzciny i słomy."""
    y, x = np.mgrid[0:N, 0:N] / N
    tiers = 6
    ty = (y * tiers) % 1.0
    tier_step = np.clip(ty * 1.4, 0, 1)
    eave_shadow = np.clip(1.0 - ty * 5.0, 0, 1)

    img = Image.new("L", (N, N), 0)
    d = ImageDraw.Draw(img)
    rng = np.random.default_rng(161)
    for _ in range(14000):
        x0, y0 = rng.random(2) * N
        ang = np.pi * 0.5 + rng.uniform(-0.18, 0.18)
        ln = rng.uniform(22, 58)
        c = int(rng.uniform(100, 255))
        for ox in (-N, 0, N):
            for oy in (-N, 0, N):
                if -64 < x0 + ox < N + 64 and -64 < y0 + oy < N + 64:
                    d.line([(x0 + ox, y0 + oy), (x0 + ox + np.cos(ang) * ln, y0 + oy + np.sin(ang) * ln)], fill=c, width=2)
    straw = np.asarray(img).astype(np.float64) / 255.0
    bundles = fbm_aniso(24, 6, 4, 162)
    h = tier_step * 0.35 + straw * 0.45 + bundles * 0.25 - eave_shadow * 0.30
    tone = norm01(straw * 0.55 + bundles * 0.45)
    alb = colorize(tone, [
        (0.0, (0.09, 0.07, 0.045)),
        (0.5, (0.21, 0.17, 0.11)),
        (1.0, (0.35, 0.29, 0.19)),
    ])
    alb *= (1.0 - eave_shadow * 0.55)[..., None]
    damp = np.clip((fbm(6, 3, 163) - 0.55) * 3.0, 0, 1)
    alb *= (1.0 - damp * 0.22)[..., None]
    rough = 0.88 - damp * 0.12
    save("dark_thatch", alb, h, rough, 6.0)


def roof_slate():
    """Overlapping Roof Slate: ciemnoniebieska dachówka łupkowa w rzędach."""
    y, x = np.mgrid[0:N, 0:N] / N
    rows, cols = 10, 10
    row = np.floor(y * rows).astype(int)
    xs = (x * cols + (row % 2) * 0.5) % cols
    col_id = np.floor(xs).astype(int)
    tid = row * cols + col_id
    rng = np.random.default_rng(171)
    t_var = rng.random(rows * cols + cols)
    tx = xs % 1.0
    ty = (y * rows) % 1.0
    # Lekki skos dachówki (wyższa u dołu zakładki) + szczeliny boczne
    side_gap = np.clip(1.0 - np.minimum(tx, 1.0 - tx) * 24.0, 0, 1)
    bot_edge = np.clip(1.0 - (1.0 - ty) * 18.0, 0, 1)
    chip = fbm(24, 3, 172)
    slope_h = ty * 0.55 + t_var[tid] * 0.18 + chip * 0.10
    h = slope_h * (1.0 - side_gap * 0.65) - bot_edge * 0.25
    tone = norm01(t_var[tid] * 0.55 + fbm(12, 4, 173) * 0.35 + chip * 0.15)
    alb = colorize(tone, [
        (0.0, (0.09, 0.11, 0.14)),
        (0.55, (0.17, 0.20, 0.24)),
        (1.0, (0.27, 0.30, 0.34)),
    ])
    alb *= (1.0 - side_gap * 0.60)[..., None] * (1.0 - bot_edge * 0.45)[..., None]
    wet = np.clip((fbm(6, 3, 174) - 0.50) * 3.0, 0, 1)
    rough = 0.58 - wet * 0.22 + side_gap * 0.25
    save("roof_slate", alb, h, rough, 5.5)


def dark_oak_bark():
    """Gnarled Dark Oak Bark: głęboko spękana kora ciemnego dębu z porostami."""
    ridges = fbm_aniso(20, 4, 5, 181)
    ridges = warp(ridges, 18, 182)
    fine = fbm_aniso(48, 10, 3, 183)
    fissure = np.clip((ridges - 0.32) * 2.4, 0, 1)
    h = fissure * 0.72 + fine * 0.28
    tone = norm01(fissure * 0.7 + fine * 0.3)
    alb = colorize(tone, [
        (0.0, (0.05, 0.04, 0.03)),
        (0.45, (0.13, 0.10, 0.075)),
        (0.85, (0.21, 0.17, 0.125)),
        (1.0, (0.26, 0.22, 0.17)),
    ])
    lichen = np.clip((fbm(10, 3, 184) - 0.64) * 4.5, 0, 1) * (1.0 - fissure * 0.4)
    alb = alb * (1 - lichen[..., None] * 0.55) + np.array([0.20, 0.24, 0.16]) * (lichen[..., None] * 0.55)
    rough = 0.88 - lichen * 0.08 + (1 - fissure) * 0.06
    save("dark_oak_bark", alb, h, rough, 7.0)


def main():
    # 13 warstw Terrain3D (0..12)
    damp_meadow_grass()
    forest_needles()
    # cliff_slate, coastal_cliff, alpine_crag: rysuje teraz assets/blender/rock_textures.py (nie nadpisywać)
    damp_shore_sand()
    muddy_road_dirt()
    river_pebbles()
    wetland_peat()
    moss_lichen()
    cobblestone()
    volcanic_obsidian()
    barrow_runestone()
    # 5 tekstur architektury i pni dla WorldDressing
    castle_stone()
    hamlet_timber()
    dark_thatch()
    roof_slate()
    dark_oak_bark()


if __name__ == "__main__":
    main()
