#!/usr/bin/env python3
"""Tkaniny, skóra i włosy postaci gracza, w całości proceduralne (bez pikseli z assets/concepts/).

Uruchomienie:  nice -n 15 python3 assets/textures/player/build_player_textures.py
Wynik: assets/textures/player/*.png (+ .import), materials/player/M_Player_*.tres. Potem --import.
"""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "armor"))
import build_armor_library as arm  # noqa: E402

MAT_DIR = os.path.join(arm.ROOT, "materials/player")
hexc, mix, step = arm.hexc, arm.mix, arm.step


def weave(t, threads, amp):
    """Splot płócienny o całkowitej liczbie nitek na kafel, z nierówną przędzą."""
    n = t.n
    yy, xx = np.mgrid[0:n, 0:n] / n * threads * np.pi
    wob = t.noise(5) * 0.5
    a, b = np.sin(xx + wob), np.sin(yy - wob)
    over = np.where(np.sin(xx) * np.sin(yy) > 0, np.abs(a), np.abs(b))
    return (over - over.mean()) * amp * (1 + 0.35 * t.noise(3))


def gambeson(seed):
    """Przeszywanica: 6 pionowych wałków na kafel (0,24 m), ścieg nicią, splot lnu, plamy."""
    t = arm.Tex(seed, 1024)
    n = t.n
    xx = np.tile(np.arange(n) / n, (n, 1))
    yy = xx.T
    wav = t.noise(60) * 0.006
    f = ((xx + wav) * 6) % 1.0
    puff = np.sin(np.pi * f) ** 0.55                       # wałek
    seam = 1 - step(np.minimum(f, 1 - f), 0.015, 0.06)
    stitch = ((yy * 34 + t.noise(20) * 0.12) % 1.0 < 0.62).astype(float)
    thread = (1 - step(np.abs(np.minimum(f, 1 - f) - 0.0), 0.008, 0.022)) * stitch
    creases = t.noise(14, 0.35, 1.6) * (1 - seam)
    h = puff * 30 + creases * 1.6 - seam * 3 + thread * 3 + weave(t, 150, 2.0) + t.noise(22) * 1.6
    rgb = mix(hexc("#4a3f2c") * np.ones((n, n, 3)), hexc("#6d5e43"), np.clip(0.5 + 0.2 * t.noise(80) + 0.12 * t.noise(9), 0, 1))
    rgb *= (0.70 + 0.30 * puff + weave(t, 150, 0.11) + 0.03 * creases)[..., None]
    stain = step(t.noise(55) + 0.5 * t.noise(12), 0.9, 2.4)
    rgb = mix(rgb, hexc("#2c2318"), stain * 0.55)
    rgb = mix(rgb, hexc("#8a7b5c"), thread * 0.75)
    rub = step(puff, 0.9, 1.0) * step(t.noise(30), 0.3, 1.8)
    rgb = mix(rgb, hexc("#8b7c5e"), rub * 0.35)
    rgb *= (1 + 0.05 * t.noise(0.8))[..., None]
    return rgb, arm.normal_map(arm.gauss(h, 0.8), 0.55), np.clip(0.88 + 0.05 * t.noise(8) - rub * 0.05, 0.6, 1)


def wool(seed):
    t = arm.Tex(seed, 512)
    n = t.n
    w = weave(t, 72, 1.0)
    h = w * 1.6 + t.noise(14) * 2.0 + t.noise(1.0) * 0.4
    rgb = mix(hexc("#2e2a24") * np.ones((n, n, 3)), hexc("#474034"), np.clip(0.5 + 0.22 * t.noise(50) + 0.12 * t.noise(5), 0, 1))
    rgb *= (1 + 0.14 * w + 0.07 * t.noise(0.8))[..., None]
    return rgb, arm.normal_map(h, 0.6), np.clip(0.94 + 0.04 * t.noise(6), 0.6, 1)


def skin(seed):
    t = arm.Tex(seed, 512)
    n = t.n
    rgb = hexc("#9c6f57") * np.ones((n, n, 3))
    rgb *= (1 + 0.05 * t.noise(30) + 0.035 * t.noise(7) + 0.03 * t.noise(1.2))[..., None]
    red = np.clip(t.noise(18) - 0.3, 0, None)[..., None]
    rgb *= 1 + red * np.array([0.02, -0.04, -0.035])
    pores = np.clip(t.noise(0.9) - 1.5, 0, 1)
    rgb *= (1 - 0.14 * pores)[..., None]
    h = t.noise(2.5) * 0.35 + t.noise(9) * 0.5 - pores * 0.8
    return rgb, arm.normal_map(h, 0.36), np.clip(0.66 + 0.07 * t.noise(10), 0.45, 0.85)


def glove(seed):
    """Skóra rękawic: ziarno (komórki), załamania w poprzek palców (wzdłuż U), pory, przetarcia."""
    t = arm.Tex(seed, 1024)
    n = t.n
    cells = t.noise(3.2)
    grain = -np.exp(-(cells / 0.22) ** 2)                               # bruzdy między "ziarnami"
    fine = -np.exp(-(t.noise(1.6) / 0.25) ** 2)
    patches = step(t.noise(45), -0.6, 1.2)
    creases = -np.exp(-(t.noise(9, 4.0, 1.0) / 0.16) ** 2) * patches     # długie zagięcia
    folds = t.noise(16, 2.5, 1.0)
    h = grain * 1.5 + fine * 0.5 + creases * 4.5 + folds * 2.2 + t.noise(30) * 1.5
    rgb = mix(hexc("#4a3424") * np.ones((n, n, 3)), hexc("#6e533b"), np.clip(0.5 + 0.2 * t.noise(70) + 0.12 * t.noise(10), 0, 1))
    rgb *= (1 + 0.13 * grain + 0.05 * fine + 0.28 * creases + 0.03 * folds + 0.05 * t.noise(0.8))[..., None]
    rub = step(t.noise(34) + 0.4 * t.noise(5), 0.9, 2.3)
    rgb = mix(rgb, hexc("#937a5e"), rub * 0.45)
    dirt = step(t.noise(52) + 0.5 * t.noise(9), 1.0, 2.6)
    rgb = mix(rgb, hexc("#2a1a10"), dirt * 0.5)
    rough = np.clip(0.66 + 0.08 * t.noise(14) - rub * 0.10 - creases * 0.12, 0.5, 0.9)
    return rgb, arm.normal_map(arm.gauss(h, 0.7), 0.75), rough


SPECS = {"Glove": (glove, 0.22, 9), "Gambeson": (gambeson, 0.24, 5), "Wool": (wool, 0.20, 6), "Skin": (skin, 0.22, 7)}


def main():
    os.makedirs(MAT_DIR, exist_ok=True)
    for name, (fn, metres, seed) in SPECS.items():
        rgb, normal, rough = fn(seed)
        slug = "player_" + name.lower()
        arm.save_png(np.clip(rgb, 0, 1), os.path.join(HERE, slug + "_albedo.png"))
        arm.save_png(normal, os.path.join(HERE, slug + "_normal.png"), True)
        arm.save_png(rough, os.path.join(HERE, slug + "_roughness.png"))
        res = "res://assets/textures/player/%s_" % slug
        ext = "".join('[ext_resource type="Texture2D" path="%s%s.png" id="%s"]\n' % (res, k, k[0])
                      for k in ("albedo", "normal", "roughness"))
        open(os.path.join(MAT_DIR, "M_Player_%s.tres" % name), "w").write(
            '[gd_resource type="StandardMaterial3D" load_steps=4 format=3]\n\n' + ext +
            '\n[resource]\nresource_name = "M_Player_%s"\nvertex_color_use_as_albedo = true\nvertex_color_is_srgb = false\n'
            'albedo_texture = ExtResource("a")\nroughness = 1.0\nroughness_texture = ExtResource("r")\n'
            'normal_enabled = true\nnormal_texture = ExtResource("n")\nuv1_scale = Vector3(%.4f, %.4f, 1)\n'
            'texture_filter = 5\n' % (name, 1 / metres, 1 / metres))
        print(name, np.round(rgb.reshape(-1, 3).mean(0), 3))


if __name__ == "__main__":
    main()
