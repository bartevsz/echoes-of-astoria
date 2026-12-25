"""Generator terenu z karty wyspy „Terra Incognita” (assets/maps/terra_incognita_map.jpg).

Etapy:
 1. Segmentacja koloru mapy: ląd / morze, góry, lasy, woda (rzeki, jeziora), obszary podziemi.
 2. Heightmapa 1024x1024 (rozmycie + szum fBm dla realistycznych zboczy).
 3. Mapa biomów (splatmap RGBA): R = trawa/łąki, G = las/ściółka, B = skała/góry, A = piasek/plaża.
 4. Zapis: data/terrain/terra_incognita_height.png (16-bit), *_splat.png, *_water.png, *_meta.json.
"""

import json
import os
import sys

import numpy as np
from PIL import Image, ImageFilter

PROJECT_DIR = "/home/bartevsz/echoes-of-astoria"
SRC = os.path.join(PROJECT_DIR, "assets", "maps", "terra_incognita_map.jpg")
OUT_DIR = os.path.join(PROJECT_DIR, "data", "terrain")
PREVIEW_DIR = sys.argv[1] if len(sys.argv) > 1 else OUT_DIR
os.makedirs(OUT_DIR, exist_ok=True)
os.makedirs(PREVIEW_DIR, exist_ok=True)

RES = 1024
# Wymiary świata w metrach (karta ma proporcje 1309:736).
WORLD_SIZE_X = 2048.0
WORLD_SIZE_Z = WORLD_SIZE_X * 736.0 / 1309.0
MAX_HEIGHT = 140.0
# Szerokość łagodnego brzegu rzek i jezior [px heightmapy, 1 px = 2 m] i poziom dna koryta (jedn. znormalizowane).
BANK_PX = 12
BANK_PX_MAX = 45
BANK_MAX_SLOPE = 24.0
RIVER_BED = 0.079
SEA_LEVEL = 0.0


def blur(arr: np.ndarray, radius: float) -> np.ndarray:
    img = Image.fromarray(np.clip(arr * 255.0, 0, 255).astype(np.uint8), mode="L")
    return np.asarray(img.filter(ImageFilter.GaussianBlur(radius))).astype(np.float32) / 255.0


def fbm(res_x: int, res_y: int, base: int, octaves: int, seed: int) -> np.ndarray:
    rng = np.random.default_rng(seed)
    acc = np.zeros((res_y, res_x), dtype=np.float32)
    amp, norm = 1.0, 0.0
    for o in range(octaves):
        g = max(2, base * (2 ** o))
        small = rng.random((g + 1, int(g * res_x / res_y) + 1)).astype(np.float32)
        img = Image.fromarray((small * 255).astype(np.uint8), mode="L").resize((res_x, res_y), Image.BICUBIC)
        acc += (np.asarray(img).astype(np.float32) / 255.0) * amp
        norm += amp
        amp *= 0.5
    return acc / norm


def main() -> None:
    src = Image.open(SRC).convert("RGB")
    sw, sh = src.size
    rgb = np.asarray(src).astype(np.float32)
    R, G, B = rgb[..., 0], rgb[..., 1], rgb[..., 2]

    # ---------- 1. Maska lądu (morze = jasny pergamin, B ~ 200; ląd ciemniejszy w kanale B) ----------
    b_smooth = np.asarray(src.split()[2].filter(ImageFilter.GaussianBlur(3.0))).astype(np.float32)
    land = b_smooth < 188.0
    # Odetnij ramkę i legendę karty.
    land[:38, :] = False
    land[-38:, :] = False
    land[:, :38] = False
    land[:, -38:] = False
    land[540:, :270] = False  # legenda i tytuł (lewy dolny róg)
    land[:150, :150] = False  # róża wiatrów

    land_img = Image.fromarray((land * 255).astype(np.uint8), mode="L")
    land_img = land_img.filter(ImageFilter.MaxFilter(5)).filter(ImageFilter.MinFilter(5))
    land_img = land_img.filter(ImageFilter.MinFilter(9)).filter(ImageFilter.MaxFilter(9))
    land = np.asarray(land_img) > 127

    # Największa spójna składowa (BFS na siatce zredukowanej).
    from collections import deque

    lab = np.zeros(land.shape, dtype=np.int32)
    best_label, best_size, cur = 0, 0, 0
    H, W = land.shape
    for y0 in range(0, H, 2):
        for x0 in range(0, W, 2):
            if land[y0, x0] and lab[y0, x0] == 0:
                cur += 1
                q = deque([(y0, x0)])
                lab[y0, x0] = cur
                size = 0
                while q:
                    y, x = q.popleft()
                    size += 1
                    for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                        ny, nx = y + dy, x + dx
                        if 0 <= ny < H and 0 <= nx < W and land[ny, nx] and lab[ny, nx] == 0:
                            lab[ny, nx] = cur
                            q.append((ny, nx))
                if size > best_size:
                    best_size, best_label = size, cur
    island = lab == best_label
    # Wypełnij dziury (jeziora i rzeki są częścią wyspy).
    inv = Image.fromarray((~island * 255).astype(np.uint8), mode="L")
    ff = inv.copy()
    from PIL import ImageDraw

    ImageDraw.floodfill(ff, (2, 2), 128)
    ff_arr = np.asarray(ff)
    island = ff_arr != 128

    # ---------- 2. Klasy terenu z koloru ----------
    sat = (np.max(rgb, axis=-1) - np.min(rgb, axis=-1))
    lum = (R + G + B) / 3.0
    blue_raw = (B > R + 2) & (B > 90) & island               # rzeki i jeziora (niebieskawe)
    # Domknięcie maski wody, żeby rzeki były ciągłe (zamiast poszarpanych fragmentów).
    wimg = Image.fromarray((blue_raw * 255).astype(np.uint8), mode="L")
    wimg = wimg.filter(ImageFilter.MaxFilter(9)).filter(ImageFilter.MinFilter(7))
    blue_water = (np.asarray(wimg) > 127) & island
    green = (G > R - 8) & (G > B + 18) & island & ~blue_water    # lasy i zieleni
    grey_dark = (lum < 178) & (sat < 42) & island & ~blue_water & ~green  # góry, skały, podziemia

    def smooth(mask: np.ndarray, r: float) -> np.ndarray:
        return blur(mask.astype(np.float32), r)

    # Góry i lasy wyznacza GESTOŚĆ regionu, więc pojedyncze ikony i napisy nie robią skał.
    mountain = np.clip((smooth(grey_dark, 13.0) - 0.20) / 0.26, 0.0, 1.0)
    forest = np.clip((smooth(green, 9.0) - 0.22) / 0.30, 0.0, 1.0)
    water = smooth(blue_water, 1.4)
    # Brzegi rzek i jezior nie są skalne (ciemne obwiedzie map nie tworzą gór).
    near_water = smooth(blue_water, 6.0)
    mountain = mountain * (1.0 - np.clip(near_water * 2.2, 0.0, 1.0))
    # Regionów górskich szukamy tylko tam, gdzie karta je opisuje (Góry Mgliste/Smocze na wschodzie,
    # Zapomniane Podziemia na południu); szare ikony ruin i zamków nie tworzą gór.
    prior_img = Image.new("L", (sw, sh), 0)
    _pd = ImageDraw.Draw(prior_img)
    _pd.ellipse([950 - 200, 240 - 200, 950 + 200, 240 + 200], fill=255)
    _pd.ellipse([520 - 170, 555 - 110, 520 + 170, 555 + 110], fill=255)
    prior = blur(np.asarray(prior_img).astype(np.float32) / 255.0, 20.0)
    loose = np.clip((smooth(grey_dark, 13.0) - 0.08) / 0.22, 0.0, 1.0) * (1.0 - np.clip(near_water * 2.2, 0.0, 1.0))
    mountain = np.maximum(mountain, loose * 0.85) * np.clip(prior * 1.6, 0.0, 1.0)
    island_f = smooth(island, 5.0)

    # ---------- 3. Heightmapa ----------
    # Dystans od wybrzeża (przybliżenie przez wielokrotne rozmycie maski lądu).
    coast = np.zeros_like(island_f)
    d = island.astype(np.float32)
    for r in (6, 14, 28, 48):
        coast += blur(d, r)
    coast /= 4.0
    coast = np.clip(coast * 1.15 - 0.15, 0.0, 1.0)

    base = coast * 0.09 + island_f * 0.03
    hills = smooth(~(green | grey_dark) & island, 14.0) * 0.07
    mount_h = blur(np.clip(mountain * 1.4, 0.0, 1.0), 14.0) ** 1.15
    mount_wide = blur(np.clip(mountain * 1.6, 0.0, 1.0), 26.0)
    h_big = base + hills + mount_h * 0.66 + mount_wide * 0.28

    # Wszystko na rozdzielczość docelową.
    def up(a: np.ndarray, resample=Image.BICUBIC) -> np.ndarray:
        im = Image.fromarray(np.clip(a * 255.0, 0, 255).astype(np.uint8), mode="L").resize((RES, int(RES * sh / sw)), resample)
        return np.asarray(im).astype(np.float32) / 255.0

    RES_Y = int(RES * sh / sw)
    hgt = up(h_big)
    isl = up(island_f)
    mnt = up(mountain)
    frs = up(forest)
    wtr = up(water)

    # Ciągłe koryta rzek (współrzędne w pikselach heightmapy 1024x575 wg przebiegu z mapy).
    from PIL import ImageDraw as _ID
    rivers = Image.new("L", (RES, RES_Y), 0)
    rd = _ID.Draw(rivers)
    main_river = [(482, 85), (478, 120), (490, 160), (510, 200), (540, 235), (570, 255), (600, 275),
                  (640, 282), (690, 272), (720, 285), (745, 320), (780, 350), (810, 385)]
    west_branch = [(490, 165), (470, 200), (450, 230), (437, 248), (422, 290), (414, 320), (380, 350),
                   (340, 372), (300, 392), (262, 402)]
    rd.line(main_river, fill=255, width=6, joint="curve")
    rd.line(west_branch, fill=255, width=5, joint="curve")
    wtr = np.maximum(wtr, blur(np.asarray(rivers).astype(np.float32) / 255.0, 1.3))

    # Szum fBm: gładkie niziny, ostre grzbiety w górach.
    n1 = fbm(RES, RES_Y, 4, 6, 11)
    ridge = 1.0 - np.abs(fbm(RES, RES_Y, 6, 5, 23) * 2.0 - 1.0)
    ridge = ridge * ridge
    peaks = 1.0 - np.abs(fbm(RES, RES_Y, 14, 4, 37) * 2.0 - 1.0)
    hgt = hgt + (n1 - 0.5) * (0.025 + mnt * 0.16) + ridge * mnt * 0.30 + peaks * mnt * 0.10

    # Rzeki i jeziora wycinają koryta względem otoczenia.
    wtr_sharp = np.clip(wtr * 1.6, 0.0, 1.0)
    # Koryto: płaskie dno poniżej poziomu wody, a brzegi łagodnie wznoszą się na odcinku BANK_PX
    # (pole odległości od lustra wody), zamiast pionowych, schodkowych ścian z twardej maski.
    core = wtr_sharp > 0.5
    dist = np.full(core.shape, np.inf, dtype=np.float32)
    dist[core] = 0.0
    cur = core.copy()
    for k in range(1, BANK_PX_MAX + 1):
        grown = cur.copy()
        grown[1:, :] |= cur[:-1, :]
        grown[:-1, :] |= cur[1:, :]
        grown[:, 1:] |= cur[:, :-1]
        grown[:, :-1] |= cur[:, 1:]
        if k % 2 == 0:  # co drugi krok także po przekątnej — kształt bliższy okręgowi
            grown[1:, 1:] |= cur[:-1, :-1]
            grown[:-1, :-1] |= cur[1:, 1:]
            grown[1:, :-1] |= cur[:-1, 1:]
            grown[:-1, 1:] |= cur[1:, :-1]
        dist[grown & ~cur] = float(k)
        cur = grown
    # Szerokość brzegu rośnie z wysokością otoczenia, by nachylenie nie przekraczało ok. BANK_MAX_SLOPE.
    m_per_unit = MAX_HEIGHT / max(float(np.percentile(hgt[up(island_f) > 0.5], 99.7)) - 0.085, 1e-3)
    rise_m = np.maximum(hgt - RIVER_BED, 0.0) * m_per_unit
    bank_px = np.clip(rise_m / (np.tan(np.radians(BANK_MAX_SLOPE)) * 2.0) * 1.5, float(BANK_PX), float(BANK_PX_MAX))
    t = np.clip(dist / bank_px, 0.0, 1.0)
    t = blur(t * t * (3.0 - 2.0 * t), 1.5)
    t[core] = 0.0
    hgt = np.where(hgt > RIVER_BED, RIVER_BED + (hgt - RIVER_BED) * t, hgt)

    # Morze: krawędź mapy opada poniżej poziomu wody.
    sea_depth = (1.0 - np.clip(isl * 1.25, 0.0, 1.0))
    hgt = hgt * np.clip(isl * 1.4, 0.0, 1.0) - sea_depth * 0.09
    hgt = np.clip(hgt, -0.09, None)

    # Normalizacja percentylem (bez przycinania do płaskich plateau): szczyty = MAX_HEIGHT.
    water_ref = 0.085
    top = float(np.percentile(hgt[isl > 0.5], 99.7))
    hgt_m = (hgt - water_ref) * MAX_HEIGHT / max(top - water_ref, 1e-3)
    hgt_m = np.minimum(hgt_m, MAX_HEIGHT)
    min_h = float(hgt_m.min())
    max_h = float(hgt_m.max())
    hgt_norm = (hgt_m - min_h) / (max_h - min_h)

    # ---------- 4. Splatmap ----------
    slope_y, slope_x = np.gradient(hgt_m)
    slope = np.sqrt(slope_x ** 2 + slope_y ** 2)
    rock = np.clip(mnt * 1.7 + slope * 0.22, 0.0, 1.0)
    height_rel = np.clip(hgt_m / 60.0, 0.0, 1.0)
    rock = np.clip(rock + height_rel * 0.35, 0.0, 1.0)
    sand = np.clip(1.0 - (hgt_m + 0.2) / 3.2, 0.0, 1.0) * (1.0 - rock)
    sand = np.clip(sand + np.clip(wtr * 1.2, 0, 1) * 0.5, 0.0, 1.0) * (1.0 - rock)
    forest_w = np.clip(frs * 1.8, 0.0, 1.0) * (1.0 - rock) * (1.0 - sand)
    grass = np.clip(1.0 - rock - sand - forest_w, 0.0, 1.0)

    total = grass + forest_w + rock + sand + 1e-5
    splat = np.stack([grass / total, forest_w / total, rock / total, sand / total], axis=-1)

    # ---------- 5. Zapis ----------
    h16 = np.clip(hgt_norm * 65535.0, 0, 65535).astype(np.uint16)
    # Surowa wysokość 16-bit (little-endian, wiersz po wierszu) — odczyt bez strat w Godocie przez FileAccess.
    with open(os.path.join(OUT_DIR, "terra_incognita_height.r16"), "wb") as f:
        f.write(h16.astype("<u2").tobytes())
    # Podgląd 8-bit (do edycji ręcznej w GIMP-ie).
    Image.fromarray((h16 >> 8).astype(np.uint8), mode="L").save(os.path.join(OUT_DIR, "terra_incognita_height_preview.png"))
    Image.fromarray(np.clip(splat * 255.0, 0, 255).astype(np.uint8), mode="RGBA").save(
        os.path.join(OUT_DIR, "terra_incognita_splat.png")
    )
    Image.fromarray(np.clip(wtr_sharp * 255.0, 0, 255).astype(np.uint8), mode="L").save(
        os.path.join(OUT_DIR, "terra_incognita_water.png")
    )
    Image.fromarray((np.clip(isl, 0, 1) * 255).astype(np.uint8), mode="L").save(
        os.path.join(OUT_DIR, "terra_incognita_land.png")
    )
    meta = {
        "source_map": "res://assets/maps/terra_incognita_map.jpg",
        "heightmap": "res://data/terrain/terra_incognita_height.r16",
        "splatmap": "res://data/terrain/terra_incognita_splat.png",
        "watermap": "res://data/terrain/terra_incognita_water.png",
        "landmap": "res://data/terrain/terra_incognita_land.png",
        "resolution": [RES, RES_Y],
        "world_size_x": WORLD_SIZE_X,
        "world_size_z": WORLD_SIZE_Z,
        "height_min_m": min_h,
        "height_max_m": max_h,
        "sea_level_m": SEA_LEVEL,
        "splat_channels": {"R": "trawa", "G": "las", "B": "skala", "A": "piasek"},
    }
    with open(os.path.join(OUT_DIR, "terra_incognita_meta.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, indent=2, ensure_ascii=False)

    # Podgląd kontrolny (kolorowy) do weryfikacji segmentacji.
    prev = np.zeros((RES_Y, RES, 3), dtype=np.float32)
    prev += splat[..., 0:1] * np.array([0.45, 0.58, 0.28])
    prev += splat[..., 1:2] * np.array([0.12, 0.33, 0.14])
    prev += splat[..., 2:3] * np.array([0.5, 0.48, 0.46])
    prev += splat[..., 3:4] * np.array([0.85, 0.78, 0.55])
    shade = np.clip(0.75 + (np.gradient(hgt_m, axis=1) * -0.05), 0.4, 1.2)[..., None]
    prev = prev * shade
    sea = hgt_m < 0.0
    prev[sea] = np.array([0.10, 0.22, 0.38])
    prev[(wtr_sharp > 0.5) & ~sea] = np.array([0.18, 0.40, 0.62])
    Image.fromarray(np.clip(prev * 255, 0, 255).astype(np.uint8)).save(os.path.join(PREVIEW_DIR, "terrain_preview.png"))
    print("OK", RES, RES_Y, "wysokosc [m]:", round(min_h, 1), round(max_h, 1), "ladu %:", round(float(island.mean()) * 100, 1))


if __name__ == "__main__":
    main()
