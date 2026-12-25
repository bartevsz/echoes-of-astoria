"""Mapa kontrolna Terrain3D dla wyspy „Terra Incognita” (uruchamiać PO terrain_locations_pass.py).

Zamienia splatmapę (R trawa, G las, B skała, A piasek) na identyfikatory tekstur Terrain3D z mieszaniem:
- strome zbocza (wg nachylenia z heightmapy) → skała, niezależnie od splatu (koniec z rozciągniętym piaskiem),
- piasek tylko na płaskim gruncie tuż przy wodzie; wyżej kanał A (place lokacji) → ubita ziemia,
- dwie tekstury skały i łaty ziemi na trawie wg szumu (mniej powtarzalności).
Zapis: data/terrain/terra_incognita_color.rgba8 (mapa kolorów: żleby, makro-wariacja) oraz
data/terrain/terra_incognita_control.r32 (uint32 LE, format bitowy Terrain3D 1.1:
baza << 27, nakładka << 22, mieszanie << 14, obrót UV << 10).
Uruchomienie: python3 assets/blender/terrain3d_control_pass.py
"""
import json
import os

import numpy as np
from PIL import Image, ImageFilter

PROJECT_DIR = "/home/bartevsz/echoes-of-astoria"
T_DIR = os.path.join(PROJECT_DIR, "data", "terrain")

# Identyfikatory tekstur — zgodne z TEXTURE_IDS w scripts/world/terra_incognita_terrain.gd.
TEX_GRASS, TEX_FOREST, TEX_CLIFF, TEX_SAND, TEX_DIRT, TEX_COASTAL_CLIFF = 0, 1, 2, 3, 4, 5
TEX_ALPINE, TEX_PEBBLES, TEX_PEAT, TEX_MOSS, TEX_COBBLE = 6, 7, 8, 9, 10
TEX_OBSIDIAN, TEX_RUNESTONE = 11, 12
STEEP_FROM_DEG, STEEP_FULL_DEG = 27.0, 38.0
SAND_MAX_H, SAND_MAX_SLOPE = 2.5, 12.0
# Przyciemnienie RGB mapy kolorów w miejscach mokrych (dawniej 0,34; mokrość przyciemnia też shader).
WETNESS_RGB_DARKEN = 0.08


def _build_road_mask(settlements, sx, sz, w, d, m_per_px, land, water, h, slope, n_dirt):
    """Buduje sieć krętych błotnistych i częściowo brukowanych dróg łączących osady (MST + pętle).

    Pomija obszary wodne i strome urwiska, wygina odcinki organicznym szumem przy zachowaniu
    ciągłego połączenia z placami wiosek, miast i bramami zamków.
    """
    n_pts = len(settlements)
    if n_pts < 2:
        return np.zeros((d, w)), np.zeros((d, w))

    pts = np.array([[s["px"][0] * sx, s["px"][1] * sz] for s in settlements], dtype=np.float64)
    # Prim's MST po odległości euklidesowej w pikselach
    in_tree = [False] * n_pts
    in_tree[0] = True
    edges = []
    edge_set = set()
    for _ in range(n_pts - 1):
        best_d = 1e18
        best_e = None
        for i in range(n_pts):
            if not in_tree[i]:
                continue
            for j in range(n_pts):
                if in_tree[j]:
                    continue
                dist = float(np.hypot(pts[i, 0] - pts[j, 0], pts[i, 1] - pts[j, 1]))
                if dist < best_d:
                    best_d = dist
                    best_e = (i, j)
        if best_e is not None:
            in_tree[best_e[1]] = True
            key = (min(best_e), max(best_e))
            edges.append((best_e[0], best_e[1], best_d))
            edge_set.add(key)

    # Dodaj 4 krótkie połączenia tworzące naturalne pętle dróg regionalnych
    candidates = []
    for i in range(n_pts):
        for j in range(i + 1, n_pts):
            if (i, j) in edge_set:
                continue
            dist = float(np.hypot(pts[i, 0] - pts[j, 0], pts[i, 1] - pts[j, 1]))
            if dist < 240.0:
                candidates.append((dist, i, j))
    candidates.sort()
    for dist, i, j in candidates[:4]:
        edges.append((i, j, dist))

    # Odległość minimalna do krętej osi drogi
    min_dist_m = np.full((d, w), 1e6, dtype=np.float64)
    road_cobble_hint = np.zeros((d, w), dtype=np.float64)

    for e_idx, (i, j, dist_px) in enumerate(edges):
        p0, p1 = pts[i], pts[j]
        vec = p1 - p0
        length = max(float(np.hypot(vec[0], vec[1])), 1.0)
        perp = np.array([-vec[1] / length, vec[0] / length])
        steps = max(int(length * 1.4), 24)
        ts = np.linspace(0.0, 1.0, steps)
        # Organiczne wygięcie sinusoidą o dwóch częstotliwościach (zanika na końcach)
        amp1 = min(length * 0.14, 34.0) * (1.0 if (e_idx % 2 == 0) else -1.0)
        amp2 = min(length * 0.06, 14.0) * (1.0 if ((e_idx // 2) % 2 == 0) else -1.0)
        bend = np.sin(ts * np.pi) * (amp1 * np.sin(ts * np.pi * 1.5 + e_idx * 1.1) + amp2 * np.sin(ts * np.pi * 3.5 + e_idx * 2.3))
        xs = p0[0] + vec[0] * ts + perp[0] * bend
        ys = p0[1] + vec[1] * ts + perp[1] * bend

        is_major = (settlements[i]["size"] in ("city", "castle")) or (settlements[j]["size"] in ("city", "castle"))
        rad_px = int(np.ceil(7.5 / m_per_px))
        for k in range(steps):
            cx, cy = xs[k], ys[k]
            ix, iy = int(round(cx)), int(round(cy))
            if ix < 0 or ix >= w or iy < 0 or iy >= d:
                continue
            # Pomijamy otwartą wodę / głębokie rzeki
            if land[iy, ix] < 0.5 or water[iy, ix] > 0.55 or h[iy, ix] < 0.45:
                continue
            x0, x1 = max(0, ix - rad_px), min(w, ix + rad_px + 1)
            y0, y1 = max(0, iy - rad_px), min(d, iy + rad_px + 1)
            gy_sub, gx_sub = np.mgrid[y0:y1, x0:x1]
            dm = np.hypot(gx_sub - cx, gy_sub - cy) * m_per_px
            min_dist_m[y0:y1, x0:x1] = np.minimum(min_dist_m[y0:y1, x0:x1], dm)
            if is_major:
                # Przy końcach (wjazdy do miast/zamków) oraz na głównych traktach częstszy bruk
                end_prox = max(1.0 - ts[k] * 5.0, 1.0 - (1.0 - ts[k]) * 5.0, 0.0)
                c_val = np.clip((4.0 - dm) / 2.5, 0.0, 1.0) * (0.35 + 0.65 * end_prox)
                road_cobble_hint[y0:y1, x0:x1] = np.maximum(road_cobble_hint[y0:y1, x0:x1], c_val)

    # Miękkie, poszarpane krawędzie traktu; brak dróg w wodzie i na urwiskach
    width_m = 4.6 + (n_dirt - 0.5) * 2.4
    dry_land = (land > 0.5) & (water < 0.45) & (h > 0.55)
    slope_ok = np.clip((34.0 - slope) / 10.0, 0.0, 1.0)
    road = np.clip((width_m - min_dist_m) / 2.2, 0.0, 1.0) * dry_land.astype(np.float64) * slope_ok
    road_cobble = road * np.clip(road_cobble_hint * (0.45 + n_dirt * 0.9), 0.0, 0.85)
    return road, road_cobble


def value_noise(w, h, cell, seed):
    rng = np.random.default_rng(seed)
    gw, gh = w // cell + 2, h // cell + 2
    grid = rng.random((gh, gw)).astype(np.float32)
    im = Image.fromarray((grid * 255).astype(np.uint8)).resize((gw * cell, gh * cell), Image.BICUBIC)
    return np.asarray(im).astype(np.float32)[:h, :w] / 255.0


def box_blur(a, r):
    """Rozmycie (3 przebiegi filtra pudełkowego ≈ gauss) bez scipy."""
    out = a.astype(np.float64)
    for _ in range(3):
        for axis in (0, 1):
            c = np.cumsum(np.pad(out, [(r + 1, r) if i == axis else (0, 0) for i in range(2)], mode="edge"), axis=axis)
            hi = np.take(c, np.arange(2 * r + 1, c.shape[axis]), axis=axis)
            lo = np.take(c, np.arange(0, c.shape[axis] - 2 * r - 1), axis=axis)
            out = (hi - lo) / (2 * r + 1)
    return out


def main():
    meta = json.load(open(os.path.join(T_DIR, "terra_incognita_meta.json"), encoding="utf-8"))
    w, d = meta["resolution"]
    raw = np.fromfile(os.path.join(T_DIR, "terra_incognita_height.r16"), dtype="<u2").reshape(d, w)
    h = meta["height_min_m"] + raw.astype(np.float64) / 65535.0 * (meta["height_max_m"] - meta["height_min_m"])
    splat = np.asarray(Image.open(os.path.join(T_DIR, "terra_incognita_splat.png")).convert("RGBA")).astype(np.float64) / 255.0
    m_per_px = meta["world_size_x"] / (w - 1)
    gy, gx = np.gradient(h, m_per_px)
    slope = np.degrees(np.arctan(np.hypot(gx, gy)))

    n_rock = value_noise(w, d, 48, 11)
    n_dirt = value_noise(w, d, 20, 12) * 0.6 + value_noise(w, d, 7, 13) * 0.4
    n_rot = value_noise(w, d, 5, 14)

    grass, forest, rock, sand = (splat[..., i].copy() for i in range(4))
    # Piasek tylko na płaskim przy wodzie; wyżej (place lokacji) to ubita ziemia.
    beach = (h < SAND_MAX_H) & (slope < SAND_MAX_SLOPE)
    dirt = np.where(beach, 0.0, sand)
    sand = np.where(beach, sand, 0.0)
    # Łaty ziemi na trawie (makro-wariacja).
    patch = np.clip((n_dirt - 0.62) * 4.0, 0.0, 1.0) * grass * 0.6
    dirt += patch
    grass -= patch
    # Niższe, łagodne partie gór: część skały przechodzi w trawę i las (wg szumu).
    gentle_low = np.clip((22.0 - slope) / 10.0, 0.0, 1.0) * np.clip((60.0 - h) / 20.0, 0.0, 1.0)
    green_share = gentle_low * np.clip(0.35 + (n_rock - 0.5) * 1.2, 0.0, 0.8)
    moved = rock * green_share
    rock -= moved
    forest += moved * np.clip(n_dirt * 1.4, 0.0, 1.0)
    grass += moved * (1.0 - np.clip(n_dirt * 1.4, 0.0, 1.0))
    # Strome zbocza → skała.
    steep = np.clip((slope - STEEP_FROM_DEG) / (STEEP_FULL_DEG - STEEP_FROM_DEG), 0.0, 1.0)
    keep = 1.0 - steep
    grass, forest, sand, dirt = grass * keep, forest * keep, sand * keep, dirt * keep
    rock = rock * keep + steep
    # Dwie skały klifowe: łupek klifowy (ID 2) dominuje w głębi lądu i wyżej,
    # natomiast klif nadmorski (ID 5) pokrywa strome wybrzeża oraz łaty urozmaicające skarpy.
    water = np.asarray(Image.open(os.path.join(T_DIR, "terra_incognita_water.png")).convert("L")).astype(np.float64) / 255.0
    land = np.asarray(Image.open(os.path.join(T_DIR, "terra_incognita_land.png")).convert("L")).astype(np.float64) / 255.0
    ocean = (land < 0.5).astype(np.float64)
    coast_near = np.clip(box_blur(ocean, 20) * 2.8, 0.0, 1.0)
    coastal_share = np.clip(
        coast_near * 0.88 * np.clip((68.0 - h) / 25.0, 0.25, 1.0)
        + np.clip((n_rock - 0.56) * 1.4, 0.0, 0.55) * np.clip((75.0 - h) / 35.0, 0.0, 1.0),
        0.0, 0.92,
    )
    coastal_cliff = rock * coastal_share
    rock = rock * (1.0 - coastal_share)

    # Wysokie szczyty: granit ze szronem (ID 6).
    alp = np.clip((h - 92.0) / 22.0 + (n_rock - 0.5) * 0.4, 0.0, 1.0)
    alpine = (rock + coastal_cliff) * alp
    rock, coastal_cliff = rock * (1.0 - alp), coastal_cliff * (1.0 - alp)

    # Woda śródlądowa (rzeki, jeziora): dno z otoczaków (ID 7), brzegi z mokrego torfu (ID 8).
    inland = (water > 0.5) & (land > 0.5)
    bed = np.clip(box_blur(inland.astype(np.float64), 1) * 2.0, 0.0, 1.0) * (h < 0.6)
    near = np.clip(box_blur(inland.astype(np.float64), 7) * 3.0, 0.0, 1.0)
    bank = near * (h < 3.5) * (slope < 18.0) * (1.0 - bed) * np.clip(0.55 + (n_dirt - 0.5) * 1.2, 0.0, 1.0)
    peat = (grass + sand + dirt + forest) * bank
    grass, sand, dirt, forest = (a * (1.0 - bank) for a in (grass, sand, dirt, forest))
    pebbles = bed.copy()
    grass, forest, rock, sand, dirt, coastal_cliff, alpine, peat = (
        a * (1.0 - bed) for a in (grass, forest, rock, sand, dirt, coastal_cliff, alpine, peat)
    )

    # Lokacje: jaskinie, miasta, zamki — mech, obsydian, kamień runiczny, bruk i sieć dróg.
    locs = json.load(open(os.path.join(T_DIR, "locations.json"), encoding="utf-8"))["locations"]
    sx, sz = (w - 1) / 1309.0, (d - 1) / 736.0
    yy, xx = np.mgrid[0:d, 0:w]
    cave_near = np.zeros((d, w))
    cave_obsidian = np.zeros((d, w))
    cobble = np.zeros((d, w))
    runestone = np.zeros((d, w))
    ruin_keywords = ("kurhan", "świątyn", "ruin", "kręg", "krąg", "pradawn", "wież")
    settlements = []

    for loc in locs:
        cx, cy = loc["px"][0] * sx, loc["px"][1] * sz
        dist_m = np.hypot(xx - cx, yy - cy) * m_per_px
        where_l = str(loc.get("where", "")).lower()
        if loc["type"] == "cave":
            cave_near = np.maximum(cave_near, np.clip(1.0 - dist_m / 40.0, 0.0, 1.0))
            # Obsydian wokół wylotów głębokich i południowych jaskiń
            south_boost = 1.0 if (loc["px"][1] > 460 or float(loc.get("ground_m", 0.0)) > 30.0) else 0.65
            cave_obsidian = np.maximum(cave_obsidian, np.clip((26.0 - dist_m) / 12.0, 0.0, 1.0) * south_boost)
            if any(kw in where_l for kw in ruin_keywords):
                runestone = np.maximum(runestone, np.clip((22.0 - dist_m) / 8.0, 0.0, 1.0) * 0.85)
        else:
            settlements.append(loc)
            # Bruk: plac miasta/miasteczka i dziedziniec zamku (promień [m]).
            r = {"city": 13.0, "town": 8.5, "castle": 13.0}[loc["size"]]
            cobble = np.maximum(cobble, np.clip((r - dist_m) / 3.0, 0.0, 1.0))
            # Omszałe płyty runiczne w pierścieniu wokół zamków i starych miast
            if loc["type"] == "castle":
                ring = np.clip((dist_m - 10.0) / 3.5, 0.0, 1.0) * np.clip((28.0 - dist_m) / 6.0, 0.0, 1.0)
                runestone = np.maximum(runestone, ring * 0.85)
            elif loc["size"] == "city":
                ring = np.clip((dist_m - 11.5) / 3.0, 0.0, 1.0) * np.clip((22.0 - dist_m) / 5.0, 0.0, 1.0)
                runestone = np.maximum(runestone, ring * 0.65)

    # Dodatkowo akcenty runiczne przy ruinach/świątyniach z POI (jeśli plik istnieje)
    poi_path = os.path.join(T_DIR, "terra_incognita_poi.json")
    if os.path.exists(poi_path):
        poi_data = json.load(open(poi_path, encoding="utf-8"))
        pois = poi_data.get("poi", poi_data) if isinstance(poi_data, dict) else poi_data
        for p in pois:
            pname = str(p.get("name", "")).lower()
            ptype = str(p.get("type", "")).lower()
            if ptype in ("ruins", "temple", "shrine", "barrow") or any(kw in pname for kw in ruin_keywords):
                if "px" in p:
                    px_x, px_y = p["px"][0] * sx, p["px"][1] * sz
                    dist_m = np.hypot(xx - px_x, yy - px_y) * m_per_px
                    runestone = np.maximum(runestone, np.clip((24.0 - dist_m) / 8.0, 0.0, 1.0) * 0.90)

    # Organiczna modulacja runestone (pęknięcia, wtapianie w trawę/ziemię, brak w wodzie)
    runestone = np.clip(runestone * np.clip(0.55 + (n_dirt - 0.45) * 1.3, 0.0, 1.0), 0.0, 0.95) * (land > 0.5) * (water < 0.45) * (1.0 - bed)

    # Południowy masyw podziemi i jaskiń: obsydian wulkaniczny (ID 11)
    u_norm = xx / float(w - 1)
    v_norm = yy / float(d - 1)
    south_massif = (
        np.clip((v_norm - 0.60) / 0.14, 0.0, 1.0)
        * np.clip((u_norm - 0.25) / 0.12, 0.0, 1.0)
        * np.clip((0.72 - u_norm) / 0.12, 0.0, 1.0)
    )
    obs_noise = np.clip(0.35 + (n_rock - 0.45) * 1.4, 0.0, 1.0)
    obsidian_mask = np.clip(
        south_massif * obs_noise * np.clip((h - 14.0) / 22.0 + steep * 0.7, 0.2, 1.0) * 0.88
        + cave_obsidian * np.clip(0.45 + (n_rock - 0.5) * 1.2, 0.0, 1.0) * 0.78,
        0.0, 0.92,
    ) * (land > 0.5) * (water < 0.45) * (1.0 - alp * 0.75)

    obsidian = (rock + coastal_cliff + grass * 0.35 + dirt * 0.35) * obsidian_mask
    rock *= (1.0 - obsidian_mask)
    coastal_cliff *= (1.0 - obsidian_mask)
    grass *= (1.0 - obsidian_mask * 0.35)
    dirt *= (1.0 - obsidian_mask * 0.35)

    # Mech i porosty (ID 9) na skałach przy lasach i wokół wejść jaskiń.
    forest_near = np.clip(box_blur(splat[..., 1], 8) * 2.5, 0.0, 1.0)
    moss_amt = np.clip(forest_near + cave_near, 0.0, 1.0) * np.clip(0.3 + (n_dirt - 0.5) * 1.5, 0.0, 0.75)
    moss = (rock + coastal_cliff) * moss_amt
    rock, coastal_cliff = rock * (1.0 - moss_amt), coastal_cliff * (1.0 - moss_amt)

    # Sieć krętych dróg błotnistych (ID 4) + fragmenty bruku (ID 10) między osadami.
    road, road_cobble = _build_road_mask(settlements, sx, sz, w, d, m_per_px, land, water, h, slope, n_dirt)
    road_dirt = np.clip(road * (1.0 - road_cobble), 0.0, 1.0)
    cobble = np.maximum(cobble, road_cobble)

    # Nakładanie dróg, runestone i bruku na podłoże
    road_cut = np.clip(road_dirt * 0.88, 0.0, 0.92)
    grass, forest, rock, sand, coastal_cliff, alpine, peat, moss, obsidian = (
        a * (1.0 - road_cut) for a in (grass, forest, rock, sand, coastal_cliff, alpine, peat, moss, obsidian)
    )
    dirt = dirt * (1.0 - road_cut) + road_cut

    grass, forest, rock, sand, dirt, coastal_cliff, alpine, peat, moss, obsidian = (
        a * (1.0 - runestone) for a in (grass, forest, rock, sand, dirt, coastal_cliff, alpine, peat, moss, obsidian)
    )
    grass, forest, rock, sand, dirt, coastal_cliff, alpine, peat, moss, obsidian, runestone = (
        a * (1.0 - cobble) for a in (grass, forest, rock, sand, dirt, coastal_cliff, alpine, peat, moss, obsidian, runestone)
    )

    weights = np.stack(
        [grass, forest, rock, sand, dirt, coastal_cliff, alpine, pebbles, peat, moss, cobble, obsidian, runestone],
        axis=-1,
    )  # kolejność = ID tekstur 0..12
    order = np.argsort(-weights, axis=-1)
    base = order[..., 0]
    over = order[..., 1]
    w1 = np.take_along_axis(weights, base[..., None], -1)[..., 0]
    w2 = np.take_along_axis(weights, over[..., None], -1)[..., 0]
    blend = np.clip(w2 / np.maximum(w1 + w2, 1e-6), 0.0, 1.0)
    blend = np.where(w2 < 0.02, 0.0, blend)
    blend8 = np.round(blend * 255.0).astype(np.uint32)
    rot = (n_rot * 15.99).astype(np.uint32)  # losowy obrót UV (detiling)

    ctrl = (base.astype(np.uint32) << 27) | (over.astype(np.uint32) << 22) | (blend8 << 14) | (rot << 10)
    ctrl.astype("<u4").tofile(os.path.join(T_DIR, "terra_incognita_control.r32"))
    # Mapa kolorów Terrain3D: ciemniejsze żleby (wklęsłości z laplasjanu), makro-wariacja jasności
    # oraz wyraźny efekt mokrości (brzegi, rzeki, mokry torf, mokry bruk, błotniste drogi, kałuże i wilgotne żleby).
    # W Terrain3D kanał alfa = modyfikator szorstkości (0,5 = bez zmian; < 0,5 = mokry połysk).
    hb = box_blur(h, 3)
    lap = (np.roll(hb, 1, 0) + np.roll(hb, -1, 0) + np.roll(hb, 1, 1) + np.roll(hb, -1, 1) - 4.0 * hb) / (m_per_px ** 2)
    hb2 = box_blur(h, 10)
    lap2 = (np.roll(hb2, 1, 0) + np.roll(hb2, -1, 0) + np.roll(hb2, 1, 1) + np.roll(hb2, -1, 1) - 4.0 * hb2) / (m_per_px ** 2)
    mountain = np.clip((h - 15.0) / 25.0, 0.0, 1.0)
    gully = np.clip(lap * 6.0 + lap2 * 25.0, 0.0, 1.0) * mountain
    ridge_l = np.clip(-(lap * 6.0 + lap2 * 25.0), 0.0, 1.0) * mountain
    macro = 0.86 + 0.24 * (value_noise(w, d, 60, 15) * 0.6 + value_noise(w, d, 18, 16) * 0.4)

    # Maska mokrości: linia brzegowa, rzeki/torf, deszczowe kałuże, mokry bruk, błotniste drogi i obsydian.
    shore_wet = np.clip((3.6 - h) / 3.8, 0.0, 1.0) * (land > 0.2)
    river_wet = np.clip(bed * 1.0 + bank * 0.95 + near * 0.55, 0.0, 1.0)
    puddle_noise = value_noise(w, d, 26, 21) * 0.65 + value_noise(w, d, 11, 22) * 0.35
    flatness = np.clip((14.0 - slope) / 10.0, 0.0, 1.0)
    lowland = np.clip((32.0 - h) / 22.0, 0.0, 1.0)
    puddles = np.clip((puddle_noise - 0.50) / 0.22, 0.0, 1.0) * flatness * lowland * (land > 0.5)
    wet_cobble = np.clip(cobble * (0.65 + 0.35 * puddle_noise), 0.0, 1.0)
    wet_roads = np.clip(road * (0.45 + 0.55 * puddle_noise), 0.0, 0.90)
    wet_obsidian = np.clip(obsidian * 0.65, 0.0, 0.75)
    wet_moss_gully = np.clip(gully * 0.75 + moss * 0.45, 0.0, 0.85)
    wetness = np.clip(
        np.maximum.reduce([shore_wet, river_wet, puddles * 0.92, wet_cobble * 0.85, wet_roads, wet_obsidian, wet_moss_gully])
        + 0.14 * (land > 0.3),
        0.0, 1.0,
    )
    # Na ośnieżonych szczytach brak mokrego połysku kałuż.
    wetness = wetness * (1.0 - alp * 0.85)

    # Przyciemnienie RGB od wilgoci jest tu tylko śladowe: mokrość przyciemnia już shader terenu
    # (shaders/wetness.gdshaderinc, wetness_darken), a 0,34 dawało podwójnie ciemne brzegi.
    # TODO(blocker: B23): wartość do potwierdzenia razem z terrain_albedo_gamma i wetness_darken.
    bright = np.clip(macro * (1.0 - gully * 0.38) * (1.0 + ridge_l * 0.10) * (1.0 - mountain * 0.18) * (1.0 - wetness * WETNESS_RGB_DARKEN), 0.0, 1.0)
    warm = 1.0 + (value_noise(w, d, 80, 17) - 0.5) * 0.08
    rough_mod = np.clip(0.50 - wetness * 0.46 + gully * 0.06 * (1.0 - wetness), 0.04, 0.65)
    col = np.stack([bright * warm, bright, bright / warm, rough_mod], axis=-1)
    (np.clip(col, 0.0, 1.0) * 255.0).round().astype(np.uint8).tofile(os.path.join(T_DIR, "terra_incognita_color.rgba8"))
    counts = np.bincount(base.ravel(), minlength=13)
    print(
        "OK control", w, d,
        "udział baz (0..12):", (counts / counts.sum()).round(4).tolist(),
        "mokrych pikseli (a<0.30) %:", round(float((rough_mod < 0.30).mean()) * 100.0, 1),
    )


if __name__ == "__main__":
    main()
