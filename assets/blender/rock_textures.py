"""Tekstury skał rysowane od nowa (szum okresowy, numpy) — nic nie jest kopiowane z konceptów; arkusz budynków
dał tylko kierunek palety (chłodny, brudny kamień z oliwkowym mchem).

Wynik:
- assets/textures/terrain_v2/{alpine_crag,cliff_slate,coastal_cliff}_{alb_ht,nrm_rgh}.png (klify Terrain3D),
- assets/textures/rocks/rock_{albedo,normal,rough}.png (głazy, shaders/rock.gdshader).
Uruchomienie: python3 assets/blender/rock_textures.py
"""
import os
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import terrain_v2_textures as tv  # noqa: E402  (szum okresowy i zapis par Terrain3D)

N = tv.N
ROCK_DIR = os.path.join(tv.PROJECT_DIR, "assets", "textures", "rocks")


def ridged(base, octaves, seed):
    """Ostre grzbiety/rysy: 1 - |2n - 1|."""
    out, amp, tot = np.zeros((N, N)), 1.0, 0.0
    for o in range(octaves):
        out += (1.0 - np.abs(tv.vnoise(base * 2 ** o, seed + o * 57) * 2.0 - 1.0)) * amp
        tot += amp
        amp *= 0.55
    return out / tot


def stone(seed, strata_count, strata_weight, crack_scale, stops, lichen, moss):
    """Wspólny kamień: warstwy, bryłowatość, cienkie spękania, pory, porosty, zacieki."""
    y = np.mgrid[0:N, 0:N][0] / N
    bend = tv.fbm(3, 5, seed) * 1.8 + tv.fbm(12, 3, seed + 1) * 0.25
    s = y * strata_count + bend
    ledge = np.clip((s % 1.0) * 3.0, 0, 1) * (1.0 - np.clip((s % 1.0 - 0.85) * 6.0, 0, 1))
    band = tv.vnoise_aniso(1, strata_count * 3, seed + 2)
    mass = tv.fbm(5, 6, seed + 3, 0.55)
    grain = tv.fbm(64, 3, seed + 4)
    r = tv.warp(ridged(crack_scale, 5, seed + 5), 60, seed + 6)
    crack = np.clip((r - 0.86) * 9.0, 0, 1) * np.clip((tv.fbm(6, 3, seed + 7) - 0.38) * 4.0, 0, 1)
    pits = np.clip((tv.fbm(48, 2, seed + 8) - 0.68) * 7.0, 0, 1)
    # Bryły spękań: mocno pozaginane komórki, linie przerywane maską (bez regularnej „siatki”).
    f1, f2, ids = tv.voronoi(4, seed + 20, 1.0)
    gap = tv.warp(tv.warp(f2 - f1, 150, seed + 21), 34, seed + 22)
    ids_w = tv.warp(tv.warp(ids, 150, seed + 21), 34, seed + 22)
    keep = np.clip((tv.fbm(7, 4, seed + 23) - 0.40) * 5.0, 0, 1)
    fracture = np.clip(1.0 - gap / 0.035, 0, 1) * keep
    facet = np.random.default_rng(seed + 24).random(64)[ids_w % 64]
    crack = np.maximum(crack, fracture)

    mass = tv.warp(mass, 110, seed + 25)
    h = mass * 1.1 + ledge * strata_weight + grain * 0.12 - crack * 0.45 - pits * 0.12 + facet * 0.22 * keep
    h = tv.warp(h, 14, seed + 9)

    tone = tv.norm01(mass * 0.65 + tv.warp(band, 60, seed + 26) * 0.22 * strata_weight + grain * 0.25
                     + tv.warp(tv.fbm(16, 4, seed + 10), 90, seed + 27) * 0.3 + facet * 0.18)
    alb = tv.colorize(tone, stops)
    alb *= (1.0 - crack * 0.6)[..., None] * (1.0 - pits * 0.25)[..., None]
    alb *= (0.86 + 0.2 * ledge)[..., None]
    # rdzawe wytrącenia
    rust = np.clip((tv.fbm(6, 5, seed + 11) - 0.60) * 5.0, 0, 1) * 0.35
    alb = alb * (1 - rust[..., None]) + np.array([0.23, 0.17, 0.11]) * rust[..., None]
    # porosty (drobne, przygaszone plamki) i mech w spękaniach
    li = np.clip((tv.fbm(9, 5, seed + 12, 0.65) - 0.66) * 9.0, 0, 1) * (grain > 0.42) * lichen
    alb = alb * (1 - li[..., None]) + np.array([0.36, 0.38, 0.30]) * li[..., None]
    mo = np.clip((tv.fbm(7, 5, seed + 13) - 0.55) * 6.0, 0, 1) * np.clip(crack * 2.0 + (1 - ledge) * 0.5, 0, 1) * moss
    moss_col = tv.colorize(tv.fbm(40, 3, seed + 14), [(0.3, (0.07, 0.09, 0.04)), (0.7, (0.17, 0.20, 0.09))])
    alb = alb * (1 - mo[..., None]) + moss_col * mo[..., None]
    # zacieki: wilgoć ciemnieje i lekko błyszczy, reszta mat
    wet = np.clip((tv.vnoise_aniso(24, 3, seed + 15) * 0.6 + tv.fbm(5, 3, seed + 16) * 0.4 - 0.55) * 4.0, 0, 1)
    alb *= (1.0 - wet * 0.18)[..., None]
    rough = 0.88 - wet * 0.22 + (grain - 0.5) * 0.08 + mo * 0.06
    return alb, h, rough


def save_rock(alb, h, rough):
    os.makedirs(ROCK_DIR, exist_ok=True)
    hn = tv.norm01(h)
    dx = (np.roll(hn, -1, 1) - np.roll(hn, 1, 1)) * 9.0
    dy = (np.roll(hn, -1, 0) - np.roll(hn, 1, 0)) * 9.0
    nrm = np.dstack([-dx, dy, np.ones_like(hn)])
    nrm /= np.linalg.norm(nrm, axis=-1, keepdims=True)
    for name, arr, mode in (("albedo", alb, "RGB"), ("normal", nrm * 0.5 + 0.5, "RGB"), ("rough", rough, "L")):
        path = os.path.join(ROCK_DIR, "rock_%s.png" % name)
        Image.fromarray((np.clip(arr, 0, 1) * 255).round().astype(np.uint8), mode=mode).save(path)


def main():
    a, h, r = stone(301, 7, 0.35, 5, [(0, (0.14, 0.15, 0.15)), (0.5, (0.25, 0.26, 0.26)), (1, (0.38, 0.38, 0.36))], 0.55, 0.6)
    tv.save("alpine_crag", a, h, r, 9.0)
    a, h, r = stone(401, 11, 0.7, 4, [(0, (0.11, 0.12, 0.13)), (0.5, (0.21, 0.22, 0.23)), (1, (0.33, 0.33, 0.33))], 0.35, 0.5)
    tv.save("cliff_slate", a, h, r, 9.0)
    a, h, r = stone(501, 8, 0.55, 4, [(0, (0.09, 0.10, 0.09)), (0.5, (0.19, 0.20, 0.18)), (1, (0.31, 0.31, 0.27))], 0.3, 0.9)
    tv.save("coastal_cliff", a, h, r, 9.0)
    a, h, r = stone(601, 6, 0.3, 5, [(0, (0.17, 0.17, 0.16)), (0.5, (0.30, 0.30, 0.28)), (1, (0.44, 0.43, 0.39))], 0.7, 0.45)
    save_rock(a, h, r)


if __name__ == "__main__":
    main()
