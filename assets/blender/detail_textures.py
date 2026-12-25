#!/usr/bin/env python3
"""Kafelkowane mapy detalu (normalna OpenGL + szorstkość z plamami wilgoci) dla materiałów świata bez tekstur
(rekwizyty o płaskich kolorach). Rysowane od nowa (szum okresowy); przypisuje je scripts/world/world_normals.gd.
Uruchomienie: python3 assets/blender/detail_textures.py
"""
import os

import numpy as np
from PIL import Image

import terrain_v2_textures as tv

N = 512
OUT = os.path.join(tv.PROJECT_DIR, "assets/textures/world_detail")


def half(a):
    return (a[0::2, 0::2] + a[1::2, 0::2] + a[0::2, 1::2] + a[1::2, 1::2]) / 4.0


def fbm(base, seed, octaves=4):
    return half(tv.fbm(base, octaves, seed, 0.55))


def aniso(x, y, seed, octaves=3):
    return half(tv.fbm_aniso(x, y, octaves, seed))


def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def lines(a, lo=0.9, hi=0.975):
    return smooth(lo, hi, 1 - np.abs(a * 2 - 1))


V, U = np.mgrid[0:N, 0:N] / N


def wood():          # słoje pionowe, pęknięcia
    g = half(tv.warp(tv.fbm_aniso(48, 3, 4, 11), 20, 12))
    split = lines(aniso(24, 2, 13)) * smooth(0.5, 0.65, fbm(4, 14))
    return g * 0.55 + fbm(48, 15, 2) * 0.1 - split * 0.6, 3.0


def bark():          # głębokie pionowe bruzdy
    g = half(tv.warp(tv.fbm_aniso(20, 4, 4, 21), 45, 22))
    return lines(g, 0.6, 0.95) * -0.9 + fbm(20, 23) * 0.7, 5.0


def metal():         # ślady młotka i drobne wżery
    return fbm(9, 31) * 0.55 - smooth(0.68, 0.8, fbm(40, 32, 2)) * 0.18 + fbm(64, 33, 2) * 0.04, 2.2


def stone():         # bryłowatość, pory, spękania
    crack = lines(half(tv.warp(tv.fbm(5, 4, 41), 50, 42)), 0.9, 0.98)
    return fbm(7, 43, 5) * 0.8 + fbm(48, 44, 2) * 0.12 - crack * 0.25 - smooth(0.68, 0.8, fbm(40, 45, 2)) * 0.12, 4.0


def straw():         # źdźbła
    a = half(tv.warp(tv.fbm_aniso(64, 4, 3, 51), 40, 52))
    b = half(tv.warp(tv.fbm_aniso(48, 6, 3, 53), 70, 54))
    return np.maximum(smooth(0.5, 0.75, a), smooth(0.55, 0.78, b) * 0.8), 2.5


def cloth():         # splot i fałdki
    weave = (np.sin(U * 2 * np.pi * 96) * np.sin(V * 2 * np.pi * 96)) * 0.5 + 0.5
    return weave * 0.16 + fbm(5, 61, 4) * 0.5 + fbm(48, 62, 2) * 0.06, 2.0


def plaster():       # nierówny tynk/wosk z drobnymi rysami
    crack = lines(half(tv.warp(tv.fbm(6, 4, 71), 60, 72)), 0.93, 0.99) * smooth(0.45, 0.62, fbm(4, 73))
    return fbm(8, 74, 5) * 0.5 + fbm(64, 75, 2) * 0.08 - crack * 0.2, 3.0


def main():
    os.makedirs(OUT, exist_ok=True)
    for i, fn in enumerate((wood, bark, metal, stone, straw, cloth, plaster)):
        h, strength = fn()
        dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * strength * 3.0
        dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * strength * 3.0
        n = np.stack([-dx, dy, np.ones_like(dx)], 2)
        n /= np.linalg.norm(n, axis=2, keepdims=True)
        # szorstkość (średnio ok. 0,8): wilgoć w zagłębieniach i plamami, wypukłości matowe
        cav = np.clip((h.mean() - h) / (h.std() * 2 + 1e-5), 0, 1)
        wet = smooth(0.50, 0.68, fbm(4, 100 + i, 5) * 0.7 + cav * 0.25 + aniso(12, 2, 120 + i) * 0.15 - 0.05)
        rough = np.clip(0.86 + (fbm(48, 140 + i, 2) - 0.5) * 0.14 - wet * 0.36, 0.35, 1.0)
        for kind, arr in (("normal", n * 0.5 + 0.5), ("rough", rough)):
            Image.fromarray((np.clip(arr, 0, 1) * 255 + 0.5).astype(np.uint8)).save(os.path.join(OUT, "%s_%s.png" % (fn.__name__, kind)))
        print(fn.__name__, "rough %.2f" % rough.mean())


if __name__ == "__main__":
    main()
