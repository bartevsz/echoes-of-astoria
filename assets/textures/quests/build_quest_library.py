#!/usr/bin/env python3
"""Tekstury szczątków Jansona (zadanie „Zaginiony syn Garbatej”), wbudowywane w GLB przez Blendera.

Skóra i strój spójne z bratem (mieszkaniec „jarek”): te same proceduralne tkaniny i skóry z gry, barwione na
jego kolory; tkanka, kość, drewno i plama rysowane od zera.
Uruchomienie:  nice -n 15 python3 assets/textures/quests/build_quest_library.py
Potem: assets/blender/generate_quest_remains.py i godot --headless --path . --import.
"""
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "proc"))
import faces  # noqa: E402
import proctex as P  # noqa: E402


def _game(path: str, hex_: str, n: int = 256):
    """Faktura z tekstury używanej przez ludzi w grze (jasność względem średniej), barwiona na hex_."""
    a = np.asarray(Image.open(os.path.join(ROOT, path)).convert("RGB").resize((n, n), Image.LANCZOS)).astype(float)
    lum = a.mean(axis=2)
    return P.hex_rgb(hex_) * (lum / lum.mean())[..., None]


def _save(name, rgb, alpha=None):
    a = (np.clip(rgb, 0, 1) * 255 + 0.5).astype(np.uint8)
    img = Image.fromarray(a)
    if alpha is not None:
        img.putalpha(Image.fromarray((np.clip(alpha, 0, 1) * 255 + 0.5).astype(np.uint8)))
    img.save(os.path.join(HERE, name + ".png"))


def _normal(name, height, strength):
    _save(name, P.normal_map(height, strength))


def _gray(name, a):
    _save(name, np.repeat(np.clip(a, 0, 1)[..., None], 3, axis=2))


def build_remains():
    n = 256
    rng = np.random.default_rng(77)

    def noise(f, stretch=None):
        return P.noise(rng, f, size=n) if stretch is None else P.noise(rng, f, stretch, size=n)

    def tone(hex_, a, b=0.0):
        return P.hex_rgb(hex_) * (1.0 + a + b)[..., None]

    y, x = np.mgrid[0:n, 0:n] / n
    # Kurtka, spodnie i buty jak u brata (slate, leather_dark), kurtka szara.
    wool = _game("assets/textures/fabric/fabric_woolcloak_albedo.png", "#77756e")
    _save("remains_wool", wool * (1.0 + 0.10 * noise(3))[..., None])
    _normal("remains_wool_n", wool.mean(axis=2) * 3.0 + 0.3 * noise(6), 2.0)
    hose = _game("assets/textures/fabric/fabric_tuniclinen_albedo.png", "#3b3e44")
    _save("remains_trousers", hose * (1.0 + 0.08 * noise(4))[..., None])
    _normal("remains_trousers_n", hose.mean(axis=2) * 3.0 + 0.3 * noise(7), 2.0)
    leather = _game("assets/textures/leather/leather_darkoiled_albedo.png", "#4a3322")
    _save("remains_leather", leather)
    _normal("remains_leather_n", leather.mean(axis=2) * 3.0, 1.5)
    # Mięsień: pęczki włókien, jaśniejsze powięzie, mokre i zakrzepłe plamy.
    warp = 5.0 * noise(4)
    fibre = np.sin(x * 26.0 * np.pi + warp) * 0.5 + 0.5 * np.sin(x * 62.0 * np.pi + 1.7 * warp)
    clot = np.clip(noise(5) - 0.2, 0, 1)
    flesh = tone("#6a211d", 0.16 * fibre + 0.10 * noise(22), -0.38 * np.clip(clot, 0, 0.9))
    fascia = np.clip(noise(9) * 0.8 + fibre * 0.5 - 0.75, 0, 1)[..., None]
    flesh = flesh * (1 - fascia) + P.hex_rgb("#a8776c") * fascia
    _save("remains_flesh", flesh)
    _normal("remains_flesh_n", fibre * 0.5 + 0.5 * noise(12) + 0.25 * noise(40), 3.0)
    _gray("remains_flesh_r", 0.34 + 0.16 * noise(6) + 0.28 * clot)
    # Wnętrzności: śliska, różowoszara, naczynka.
    veins = np.clip(1.0 - np.abs(noise(9)) * 7.0, 0, 1)[..., None]
    gut = tone("#7a4844", 0.14 * noise(5) + 0.06 * noise(20))
    _save("remains_viscera", gut * (1 - veins * 0.6) + P.hex_rgb("#4a1a20") * veins * 0.6)
    _normal("remains_viscera_n", noise(8) * 0.7 + 0.2 * noise(30), 2.0)
    _gray("remains_viscera_r", 0.20 + 0.10 * noise(7))
    fat = tone("#a88a58", 0.12 * noise(14) + 0.06 * noise(40), -0.2 * np.clip(noise(4), 0, 1))
    _save("remains_fat", fat)
    _normal("remains_fat_n", noise(18), 3.0)
    bone = tone("#d8cdb0", 0.08 * noise(6) + 0.05 * noise(34), -0.06 * np.clip(noise(3), 0, 1))
    smear = np.clip(noise(4) * 1.1 - 0.35, 0, 1)[..., None]
    _save("remains_bone", bone * (1 - smear * 0.75) + P.hex_rgb("#5a201a") * smear * 0.75)
    _normal("remains_bone_n", noise(10) * 0.5 + 0.5 * noise(50), 1.2)
    grain = 0.16 * np.sin(x * 120.0 + 5.0 * noise(3)) * 0.5 + 0.08 * noise(18)
    _save("remains_wood", tone("#6a4c2e", grain))
    # Martwa skóra: szaroblada, sine plamy, smugi krwi.
    skin = tone("#a49a90", 0.06 * noise(5) + 0.04 * noise(30))
    livid = np.clip(noise(4) - 0.1, 0, 1)[..., None] * 0.5
    skin = skin * (1 - livid) + P.hex_rgb("#635a66") * livid
    gore = np.clip(noise(5) * 1.3 + noise(16) * 0.5 - 0.75, 0, 1)[..., None]
    _save("remains_skin", skin * (1 - gore) + P.hex_rgb("#4a120e") * gore)
    strands = P.noise(rng, 2.0, 0.10, size=n) * 0.5 + P.noise(rng, 30.0, 0.08, size=n) * 0.4
    _save("remains_hair", tone("#2c1d12", 0.45 * strands))
    _normal("remains_hair_n", strands, 2.5)
    build_face()
    build_ground(np.random.default_rng(991))


def build_face():
    """Martwa twarz Jansona: rysy brata (mieszkaniec „jarek”), szarobladość, mgliste oko, otwarte usta, krew."""
    c = dict(faces.CHARACTERS["jarek"], skin="#a0968d", iris="#a8afad", lip="#6c5a60", hair="#3a2a1e", dirt=0.75,
             stubble=0.4, scars=[[(0.050, 1.742), (0.040, 1.728), (0.026, 1.722), (0.016, 1.712)]])
    rgb, _n, _r = faces.paint(c, np.random.default_rng(42))
    size = rgb.shape[0]
    img = Image.fromarray((np.clip(rgb, 0, 1) * 255).astype(np.uint8)).convert("RGBA")

    def px(x, z):
        return ((x + 0.13) / 0.26 * size, (1.83 - z) / 0.26 * size)

    def layer(draw, radius=1.0):
        nonlocal img
        over = Image.new("RGBA", img.size, (0, 0, 0, 0))
        draw(ImageDraw.Draw(over))
        img = Image.alpha_composite(img, over.filter(ImageFilter.GaussianBlur(radius)))

    def ell(d, x, z, rx, rz, fill):
        (a, b), (e, f) = px(x - rx, z + rz), px(x + rx, z - rz)
        d.ellipse((a, b, e, f), fill=fill)

    for s in (1, -1):  # sine oczodoły i zmętniałe oko
        layer(lambda d: ell(d, s * 0.033, 1.699, 0.020, 0.012, (58, 40, 56, 90)), 6)
        layer(lambda d: ell(d, s * 0.032, 1.700, 0.008, 0.0042, (188, 192, 186, 185)), 1.2)
        layer(lambda d: ell(d, s * 0.032, 1.700, 0.0018, 0.0018, (90, 94, 92, 150)), 0.8)
    layer(lambda d: ell(d, 0.0, 1.622, 0.019, 0.0095, (24, 8, 8, 255)), 1.0)   # otwarte usta
    layer(lambda d: [ell(d, x, 1.6288, 0.0022, 0.0022, (168, 152, 128, 255))
                     for x in (-0.0105, -0.0052, 0.0, 0.0052, 0.0105)], 0.5)
    rng = np.random.default_rng(5)
    blood = (74, 10, 8, 235)

    def drips(d):
        for pts, w in (([(0.013, 1.619), (0.022, 1.610), (0.031, 1.596), (0.036, 1.585)], 7),
                       ([(0.006, 1.652), (0.012, 1.641), (0.020, 1.632), (0.031, 1.625)], 5),
                       ([(0.040, 1.730), (0.048, 1.712), (0.058, 1.690), (0.070, 1.668), (0.078, 1.640)], 9),
                       ([(0.020, 1.722), (0.040, 1.727), (0.052, 1.723)], 11)):
            d.line([px(*p) for p in pts], fill=blood, width=w, joint="curve")
        for _ in range(60):
            x, z = rng.uniform(-0.01, 0.085), rng.uniform(1.59, 1.76)
            r = rng.uniform(0.0006, 0.0022)
            ell(d, x, z, r, r, (70, 12, 8, int(rng.uniform(120, 230))))
    layer(drips, 0.9)
    def hairline(d):
        line = [(x, 1.752 + 0.008 * np.sin(x * 140.0) + rng.uniform(-0.006, 0.006) - 2.2 * x * x)
                for x in np.linspace(-0.085, 0.085, 40)]
        d.polygon([px(*p) for p in line] + [px(0.09, 1.83), px(-0.09, 1.83)], fill=(52, 36, 24, 255))
        for x, z in line:
            for _ in range(4):
                a, ln = x + rng.uniform(-0.004, 0.004), rng.uniform(0.006, 0.030)
                d.line([px(a, z + 0.006), px(a + rng.uniform(-0.006, 0.014), z - ln)], fill=(52, 36, 24, 220),
                       width=int(rng.integers(1, 4)))
    layer(hairline, 0.6)
    img.convert("RGB").save(os.path.join(HERE, "remains_face.png"))


def build_ground(rng):
    """Kałuża, smugi ciągnięcia, ryte palcami bruzdy i odciski łap: kolor + alfa (wycinane progiem)."""
    n = 512

    def noise(f):
        return P.noise(rng, f, size=n)

    y, x = np.mgrid[0:n, 0:n] / n
    r = np.hypot((x - 0.5) * 1.05, (y - 0.5) * 1.12)
    edge = r + 0.085 * noise(4) + 0.045 * noise(12) + 0.02 * noise(40)
    pool = (edge < 0.36).astype(float)
    drops = Image.new("L", (n, n), 0)
    d = ImageDraw.Draw(drops)
    for _ in range(170):
        ang, dist = rng.uniform(0, 6.28), rng.uniform(0.31, 0.49) if rng.random() < 0.8 else rng.uniform(0.2, 0.49)
        cx, cy = (0.5 + np.cos(ang) * dist) * n, (0.5 + np.sin(ang) * dist) * n
        rad = rng.uniform(0.7, 2.6) * (1.0 if rng.random() < 0.93 else 2.2)
        d.ellipse((cx - rad, cy - rad, cx + rad, cy + rad), fill=255)
        if rng.random() < 0.3:  # rozbryzg wydłużony od środka
            d.line((cx, cy, cx + np.cos(ang) * rad * 6, cy + np.sin(ang) * rad * 6), fill=255, width=max(1, int(rad)))
    alpha = np.maximum(pool, np.asarray(drops) / 255.0)
    wet = np.clip((0.33 - r - 0.03 * noise(3)) / 0.20, 0, 1)
    wet = wet * wet * (3.0 - 2.0 * wet)
    colour = P.hex_rgb("#1c0604") + (P.hex_rgb("#7c0d06") - P.hex_rgb("#1c0604")) * wet[..., None]
    colour = colour * (1.0 + 0.08 * noise(7))[..., None]
    _save("remains_pool", colour, alpha)
    _gray("remains_pool_r", 0.85 - 0.55 * wet)
    # Smuga: pasma wzdłuż U (długość), przerywane, ku końcowi rzadsze.
    u, v = x, y
    streaks = P.noise(rng, 2.0, 0.12, size=n) * 0.6 + P.noise(rng, 14.0, 0.06, size=n) * 0.55
    body = np.exp(-((v - 0.5) / 0.27) ** 4)
    lines = body * (0.55 + streaks + 0.25 * noise(10)) - (1.0 - u) * 0.55
    col = P.hex_rgb("#380a07") * (1.0 + 0.40 * noise(16))[..., None]
    soil = np.clip(noise(6) * 1.2 - 0.25 + np.abs(v - 0.5) * 2.0, 0, 1)[..., None]
    col = col * (1 - soil) + P.hex_rgb("#4a3824") * soil
    _save("remains_trail", col, (lines > 0.36).astype(float))
    # Odcisk łapy (w górę obrazka = kierunek ruchu).
    paw = Image.new("L", (128, 128), 0)
    d = ImageDraw.Draw(paw)
    d.polygon([(38, 100), (44, 78), (56, 66), (72, 66), (84, 78), (92, 100), (76, 108), (64, 100), (52, 108)], fill=255)
    for cx, cy, ang in ((27, 62, -0.5), (47, 40, -0.15), (79, 40, 0.15), (101, 62, 0.5)):
        d.ellipse((cx - 11, cy - 14, cx + 11, cy + 14), fill=255)
        tx, ty = cx + np.sin(ang) * 24, cy - np.cos(ang) * 24
        d.polygon([(tx - 3, ty + 7), (tx + 3, ty + 7), (tx, ty - 5)], fill=255)
    a = np.asarray(paw).astype(float) / 255.0
    a *= (P.noise(rng, 5.0, size=128) > -0.75)
    _save("remains_paw", P.hex_rgb("#3c0b08") * (1.0 + 0.25 * P.noise(rng, 8.0, size=128))[..., None], a)


if __name__ == "__main__":
    build_remains()
