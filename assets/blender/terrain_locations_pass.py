"""Przebieg lokacji dla terenu „Terra Incognita” (uruchamiać PO terrain_from_map.py).

1. Rozmieszcza 48 lokacji z kodami (M-01..M-12, Z-01..Z-06, J-01..J-30) względem punktów z karty.
   Punkt docelowy = punkt odniesienia + przesunięcie; skrypt szuka najbliższego miejsca spełniającego
   warunki terenu (ląd, nie woda, wysokość/nachylenie wg typu) i odstępu od innych punktów.
2. Rzeźbi teren pod lokacje: miasta = wyrównany plac, zamki = kopiec/wzgórze ze spłaszczonym szczytem,
   jaskinie = skalny występ z wnęką wejścia. Aktualizuje splatmapę (skała przy jaskiniach i zamkach,
   piasek/ubita ziemia na placach miast).
3. Zapisuje data/terrain/locations.json, heightmapę .r16, podgląd, splat oraz ikony mapy wycięte z legendy karty.

Pracuje zawsze na kopii bazowej (data/terrain/base/), więc wielokrotne uruchomienie daje ten sam wynik.
Uruchomienie: python3 assets/blender/terrain_locations_pass.py
"""

import json
import math
import os
import shutil

import numpy as np
from PIL import Image, ImageFilter

PROJECT_DIR = "/home/bartevsz/echoes-of-astoria"
T_DIR = os.path.join(PROJECT_DIR, "data", "terrain")
BASE_DIR = os.path.join(T_DIR, "base")
ICON_DIR = os.path.join(PROJECT_DIR, "assets", "maps", "icons")
MAP_W, MAP_H = 1309.0, 736.0

# kod: (typ, rozmiar, opis położenia, punkt odniesienia [px karty], przesunięcie [px karty])
# typ: town / castle / cave; rozmiar miasta: "city" (miasto) lub "town" (miasteczko).
LOCATIONS = [
    ("M-01", "town", "town", "Przy brzegu, między Złotym Portem a Warownią Północną", (455, 150), (0, -12)),
    ("M-02", "town", "town", "Nad Wielką Rzeką Srebrzystą, przy Dolnych Młynach", (560, 280), (40, -28)),
    ("M-03", "town", "city", "Przy Błękitnym Rozwidleniu", (640, 265), (-22, -26)),
    ("M-04", "town", "town", "Na skraju Puszczy Cieni, przy Zamku Kasztelana", (440, 250), (25, 45)),
    ("M-05", "town", "city", "Przy Ruinach Starej Wieży, na drodze do Przystani Rzecznej", (640, 380), (45, -20)),
    ("M-06", "town", "town", "Nad Rzeką Bystrą, przy Zamku Cierni", (880, 390), (-30, -30)),
    ("M-07", "town", "town", "Przy Podziemnym Jeziorze Głębokim", (635, 485), (-45, -10)),
    ("M-08", "town", "city", "Przy Jeziorze Lazurowym, obok Osady Rybackiej", (740, 535), (38, 18)),
    ("M-09", "town", "town", "Przy Srebrnym Rogu, na drodze do Rybackiej Przystani", (265, 345), (25, 55)),
    ("M-10", "town", "city", "Przy Strażnicy Granicznej", (1065, 455), (-40, -20)),
    ("M-11", "town", "town", "U podnóża Gór Mglistych, przy Osadzie Leśnej", (755, 265), (30, -35)),
    ("M-12", "town", "town", "U podnóża Gór Smoczych, przy Wiosce Wichrowych Szczytów", (800, 350), (40, -35)),
    ("Z-01", "castle", "castle", "Na wzgórzu nad Srebrnym Rogiem", (265, 345), (-10, -40)),
    ("Z-02", "castle", "castle", "Nad doliną przy Przełęczy Cieni", (375, 340), (10, -35)),
    ("Z-03", "castle", "castle", "Na wzgórzu, nad Zamczyskiem Cieni", (640, 380), (-15, -45)),
    ("Z-04", "castle", "castle", "Przy przełęczy między Górami Mglistymi a Smoczymi", (955, 230), (0, 0)),
    ("Z-05", "castle", "castle", "Nad brzegiem Rzeki Bystrej, za Zamkiem Cierni", (880, 390), (55, 25)),
    ("Z-06", "castle", "castle", "Na klifie nad Jeziorem Lazurowym", (790, 560), (60, 25)),
    ("J-01", "cave", "cave", "Zbocze nad Przełęczą Wichrów", (870, 100), (20, -25)),
    ("J-02", "cave", "cave", "Przy Twierdzy Orłów", (1015, 110), (-30, 25)),
    ("J-03", "cave", "cave", "Pod Warownią Podniebną", (1070, 190), (-10, 30)),
    ("J-04", "cave", "cave", "Przy Kryształowych Grotach", (885, 290), (-30, 15)),
    ("J-05", "cave", "cave", "Przy Srebrnych Labiryntach", (940, 350), (25, 25)),
    ("J-06", "cave", "cave", "Przy Zapomnianym Tunelu", (1000, 400), (30, -10)),
    ("J-07", "cave", "cave", "Przy Smoczych Czeluściach", (1060, 370), (-10, -35)),
    ("J-08", "cave", "cave", "Na południowym zboczu Gór Smoczych", (990, 300), (-15, 45)),
    ("J-09", "cave", "cave", "Przy Ukrytej Grocie", (1000, 265), (30, -15)),
    ("J-10", "cave", "cave", "Przy Osadzie Leśnej", (755, 265), (20, 25)),
    ("J-11", "cave", "cave", "Przy Jaskini Kryształów", (430, 405), (-30, 20)),
    ("J-12", "cave", "cave", "Przy Kurhanach Przodków", (300, 415), (30, 25)),
    ("J-13", "cave", "cave", "Nad Błękitnym Rozwidleniem", (640, 265), (15, -45)),
    ("J-14", "cave", "cave", "Przy Dolnych Młynach", (560, 280), (-25, 30)),
    ("J-15", "cave", "cave", "Przy Zaginionej Świątyni Cieni", (500, 500), (-30, 25)),
    ("J-16", "cave", "cave", "Przy Zatopionych Grotach", (720, 470), (30, -20)),
    ("J-17", "cave", "cave", "Przy Przystani Rzecznej", (730, 340), (-25, 35)),
    ("J-18", "cave", "cave", "Nad Zapomnianymi Podziemiami", (540, 435), (25, -25)),
    ("J-19", "cave", "cave", "Przy Ruinach Starej Wieży", (640, 380), (-45, 25)),
    ("J-20", "cave", "cave", "Przy Głębinach Wieczności", (520, 625), (35, 15)),
    ("J-21", "cave", "cave", "Nad Podziemnym Jeziorem Głębokim", (635, 485), (10, -40)),
    ("J-22", "cave", "cave", "Przy Labiryncie Jaskiń (zachodnim)", (505, 570), (-35, -10)),
    ("J-23", "cave", "cave", "Przy Labiryncie Jaskiń (wschodnim)", (585, 600), (20, -25)),
    ("J-24", "cave", "cave", "Przy Osadzie Mostowej", (400, 610), (25, -30)),
    ("J-25", "cave", "cave", "Przy Labiryncie Maukłari", (650, 590), (25, 15)),
    ("J-26", "cave", "cave", "Przy Jaskini Szeptów", (1035, 505), (-25, 25)),
    ("J-27", "cave", "cave", "Przy Kręgu Pradawnych", (930, 520), (-35, 20)),
    ("J-28", "cave", "cave", "Przy Sztolni Pradawnych", (910, 445), (-35, -5)),
    ("J-29", "cave", "cave", "Przy Jeziorze Lazurowym", (790, 560), (-50, 35)),
    ("J-30", "cave", "cave", "Przy Strażnicy Granicznej", (1065, 455), (10, 35)),
]

# Promień rzeźby [m] i minimalny odstęp od innych punktów [px karty] wg typu/rozmiaru.
PAD_RADIUS_M = {"city": 34.0, "town": 24.0, "castle": 26.0, "cave": 10.0}
MIN_GAP_PX = {"city": 26.0, "town": 22.0, "castle": 22.0, "cave": 16.0}
SEARCH_MAX_PX = 60.0


def load_base():
    os.makedirs(BASE_DIR, exist_ok=True)
    for name in ("terra_incognita_height.r16", "terra_incognita_splat.png"):
        if not os.path.exists(os.path.join(BASE_DIR, name)):
            shutil.copy2(os.path.join(T_DIR, name), os.path.join(BASE_DIR, name))
    meta = json.load(open(os.path.join(T_DIR, "terra_incognita_meta.json"), encoding="utf-8"))
    w, d = meta["resolution"]
    raw = np.fromfile(os.path.join(BASE_DIR, "terra_incognita_height.r16"), dtype="<u2").reshape(d, w)
    hmin, hmax = meta["height_min_m"], meta["height_max_m"]
    h = hmin + raw.astype(np.float64) / 65535.0 * (hmax - hmin)
    splat = np.asarray(Image.open(os.path.join(BASE_DIR, "terra_incognita_splat.png")).convert("RGBA")).astype(np.float64) / 255.0
    water = np.asarray(Image.open(os.path.join(T_DIR, "terra_incognita_water.png")).convert("L")).astype(np.float64) / 255.0
    return meta, h, splat, water


def main():
    meta, h, splat, water = load_base()
    d, w = h.shape
    sx, sz = (w - 1) / MAP_W, (d - 1) / MAP_H
    m_per_px = meta["world_size_x"] / (w - 1)
    gy, gx = np.gradient(h, m_per_px)
    slope = np.degrees(np.arctan(np.hypot(gx, gy)))
    water_near = np.asarray(Image.fromarray((water > 0.3).astype(np.uint8) * 255).filter(ImageFilter.MaxFilter(5))) > 0
    poi = json.load(open(os.path.join(T_DIR, "poi.json"), encoding="utf-8"))["poi"]
    occupied = [(float(p["px"][0]), float(p["px"][1]), 14.0) for p in poi]

    def sample(arr, mx, my):
        return arr[int(round(np.clip(my * sz, 0, d - 1))), int(round(np.clip(mx * sx, 0, w - 1)))]

    def ok(kind, size, mx, my):
        if not (0 <= mx < MAP_W and 0 <= my < MAP_H):
            return False
        hh = sample(h, mx, my)
        if hh < 1.5 or sample(water_near, mx, my):
            return False
        sl = sample(slope, mx, my)
        if kind == "town" and (hh > 60.0 or sl > 18.0):
            return False
        if kind == "castle" and hh < 4.0:
            return False
        if kind == "cave" and hh < 4.0:
            return False
        gap = MIN_GAP_PX[size]
        return all(math.hypot(mx - ox, my - oy) >= max(gap, og) for ox, oy, og in occupied)

    def score(kind, mx, my, tx, ty):
        dist = math.hypot(mx - tx, my - ty)
        hh, sl = sample(h, mx, my), sample(slope, mx, my)
        if kind == "town":
            return dist + sl * 0.8
        if kind == "castle":  # zamki na wzniesieniu
            return dist - hh * 0.25
        return dist - min(sl, 35.0) * 0.3 - hh * 0.05  # jaskinie w zboczach

    placed = []
    for code, kind, size, desc, ref, off in LOCATIONS:
        tx, ty = ref[0] + off[0], ref[1] + off[1]
        best = None
        for r in np.arange(0.0, SEARCH_MAX_PX + 0.1, 2.0):
            steps = max(1, int(2 * math.pi * r / 3.0))
            for k in range(steps):
                a = 2 * math.pi * k / steps
                mx, my = tx + r * math.cos(a), ty + r * math.sin(a)
                if ok(kind, size, mx, my):
                    s = score(kind, mx, my, tx, ty)
                    if best is None or s < best[0]:
                        best = (s, mx, my)
            if best is not None and r >= 8.0:
                break
        if best is None:
            raise SystemExit("Nie znaleziono miejsca dla %s" % code)
        _, mx, my = best
        occupied.append((mx, my, MIN_GAP_PX[size]))
        placed.append({"code": code, "type": kind, "size": size, "where": desc,
                       "ref_px": list(ref), "px": [round(mx, 1), round(my, 1)]})

    # --- rzeźba terenu ---
    yy, xx = np.mgrid[0:d, 0:w]
    rng = np.random.default_rng(4821)
    for loc in placed:
        cx, cy = loc["px"][0] * sx, loc["px"][1] * sz
        r_px = PAD_RADIUS_M[loc["size"]] / m_per_px
        dist = np.hypot(xx - cx, yy - cy)
        win = dist < r_px * 2.6
        h0 = float(h[int(round(cy)), int(round(cx))])
        if loc["type"] == "town":
            inner = np.clip((r_px * 2.0 - dist) / r_px, 0.0, 1.0)  # 1 w środku, łagodne wygaszenie
            target = np.median(h[dist < r_px])
            target = max(target, 1.8)
            blend = inner ** 1.5
            h[win] = h[win] * (1 - blend[win]) + target * blend[win]
            plaza = np.clip(1.0 - dist / r_px, 0, 1) ** 0.7
            _paint(splat, win, plaza, 3, 0.55)  # ubita ziemia/piasek placu
            loc["ground_m"] = round(float(target), 2)
        elif loc["type"] == "castle":
            lift = max(0.0, 14.0 - max(0.0, h0 - np.min(h[dist < r_px * 2.5])))  # wzgórze min. ok. 14 m nad otoczeniem
            mound = np.clip(1.0 - dist / (r_px * 2.4), 0, 1)
            mound = mound * mound * (3 - 2 * mound)
            h[win] += lift * mound[win]
            top = float(h[int(round(cy)), int(round(cx))])
            flat = np.clip((r_px * 1.6 - dist) / (r_px * 0.6), 0, 1)
            h[win] = h[win] * (1 - flat[win]) + top * flat[win]
            _paint(splat, win, np.clip(1.0 - dist / (r_px * 2.2), 0, 1), 2, 0.6)
            loc["ground_m"] = round(top, 2)
        else:  # jaskinia: skalny występ z wnęką wejścia od strony niższego terenu
            gxv, gyv = gx[int(round(cy)), int(round(cx))], gy[int(round(cy)), int(round(cx))]
            ang = math.atan2(-gyv, -gxv) if abs(gxv) + abs(gyv) > 1e-6 else rng.uniform(0, 2 * math.pi)
            bx, by = cx - math.cos(ang) * r_px * 1.7, cy - math.sin(ang) * r_px * 1.7  # występ za wejściem
            db = np.hypot(xx - bx, yy - by)
            bump = np.clip(1.0 - db / (r_px * 2.0), 0, 1) ** 2
            h[win] += 9.0 * bump[win]
            # Wnęka przed wylotem: wydłużona w kierunku wylotu, żeby wejście nie było w dołku.
            ux, uy = math.cos(ang), math.sin(ang)
            along = np.clip((xx - cx) * ux + (yy - cy) * uy, 0.0, r_px * 2.5)
            seg_d = np.hypot(xx - (cx + ux * along), yy - (cy + uy * along))
            notch = np.clip(1.0 - seg_d / (r_px * 0.8), 0, 1)
            h[win] = h[win] * (1 - notch[win]) + h0 * notch[win]
            _paint(splat, win, np.clip(1.0 - dist / (r_px * 2.4), 0, 1), 2, 0.85)
            loc["ground_m"] = round(h0, 2)
            loc["facing_deg"] = round(math.degrees(ang), 1)  # kierunek wylotu w płaszczyźnie mapy (x, z)

    # Koryta rzek i jezior zostają nietknięte (bez podnoszenia dna przez place/kopce lokacji).
    h_base = load_base()[1]
    keep = np.asarray(Image.fromarray(((water > 0.5) * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(3))).astype(np.float64) / 255.0
    keep = np.clip(keep * 2.0, 0.0, 1.0)
    h = h_base * keep + h * (1.0 - keep)

    # --- zapis ---
    hmin, hmax = meta["height_min_m"], meta["height_max_m"]
    h = np.minimum(h, hmax)  # występ jaskini na szczycie nie może przekroczyć zakresu heightmapy
    raw = np.clip((h - hmin) / (hmax - hmin) * 65535.0, 0, 65535).round().astype("<u2")
    raw.tofile(os.path.join(T_DIR, "terra_incognita_height.r16"))
    Image.fromarray(raw.astype(np.uint16).view(np.uint16) >> 8).convert("L").save(os.path.join(T_DIR, "terra_incognita_height_preview.png"))
    total = splat.sum(axis=-1, keepdims=True)
    splat = splat / np.maximum(total, 1e-6)
    Image.fromarray(np.clip(splat * 255.0, 0, 255).astype(np.uint8), mode="RGBA").save(os.path.join(T_DIR, "terra_incognita_splat.png"))
    out = {"map_size_px": [int(MAP_W), int(MAP_H)],
           "note": "Nowe lokacje oznaczone wyłącznie kodami (bez nazw). Generuje assets/blender/terrain_locations_pass.py.",
           "locations": placed}
    with open(os.path.join(T_DIR, "locations.json"), "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, indent=1)
    cut_icons()
    print("OK: %d lokacji" % len(placed))


def _paint(splat, win, weight, channel, strength):
    wgt = (weight * strength)[win][:, None]
    target = np.zeros(4)
    target[channel] = 1.0
    splat[win] = splat[win] * (1 - wgt) + target * wgt


def cut_icons():
    """Ikony z legendy karty (Miasto, Zamek, Jaskinia) z przezroczystym tłem pergaminu."""
    os.makedirs(ICON_DIR, exist_ok=True)
    src = Image.open(os.path.join(PROJECT_DIR, "assets", "maps", "terra_incognita_map.jpg")).convert("RGBA")
    boxes = {"town": (53, 603, 76, 621), "castle": (53, 624, 76, 645), "cave": (141, 626, 164, 645)}
    for name, box in boxes.items():
        icon = np.asarray(src.crop(box).resize(((box[2] - box[0]) * 3, (box[3] - box[1]) * 3), Image.LANCZOS)).copy()
        lum = icon[..., :3].astype(np.float64).mean(axis=-1)
        alpha = np.clip((215.0 - lum) / 60.0, 0, 1)  # jasny pergamin -> przezroczysty
        icon[..., 3] = (alpha * 255).astype(np.uint8)
        Image.fromarray(icon).save(os.path.join(ICON_DIR, "icon_%s.png" % name))


if __name__ == "__main__":
    main()
