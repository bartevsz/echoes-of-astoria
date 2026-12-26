#!/usr/bin/env python3
"""Tekstury słomy (stogi): źdźbła powłok i karty sterczących źdźbeł. Rysowane od zera, ziarno stałe.
Uruchomienie: python3 generate_straw_textures.py [katalog_wyjściowy]"""
import math
import random
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw

OUT = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).parent)
SS = 2  # nadpróbkowanie


def strands(size=512):
    """R = jasność źdźbła, G = gęstość (próg wycinania warstw). Kafelkuje się w obu osiach; źdźbła pionowe."""
    rng = random.Random(77)
    big = size * SS
    tone = Image.new("L", (big, big), 90)
    cover = Image.new("L", (big, big), 0)
    dt, dc = ImageDraw.Draw(tone), ImageDraw.Draw(cover)
    for _ in range(620):
        x, y = rng.uniform(0, big), rng.uniform(0, big)
        length = rng.uniform(0.25, 0.7) * big
        lean = rng.uniform(-0.09, 0.09)
        width = int(rng.uniform(3.0, 7.0) * SS)
        value = int(rng.uniform(105, 250))
        height = int(rng.uniform(70, 255))
        for ox in (-big, 0, big):
            for oy in (-big, 0, big):
                line = [(x + ox, y + oy), (x + ox + lean * length, y + oy + length)]
                dt.line(line, fill=value, width=width)
                dt.line([(px + width * 0.28, py) for px, py in line], fill=int(value * 0.72), width=max(1, width // 3))
                dc.line(line, fill=height, width=width)
    img = Image.merge("RGB", (tone, cover, Image.new("L", (big, big), 0)))
    img.resize((size, size), Image.LANCZOS).save(OUT / "straw_strands.png")


def cards(size=256):
    """4 kolumny po kilka sztywnych źdźbeł; nasada u góry obrazu (v = 0), alfa = pokrycie."""
    rng = random.Random(31)
    w, h = size * 4 * SS, size * 2 * SS
    tone = Image.new("L", (w, h), 170)
    alpha = Image.new("L", (w, h), 0)
    dt, da = ImageDraw.Draw(tone), ImageDraw.Draw(alpha)
    cw = size * SS
    for col in range(4):
        for _ in range(9):
            x0 = col * cw + rng.uniform(0.28, 0.72) * cw
            x1 = x0 + rng.uniform(-0.25, 0.25) * cw
            x1 = min(max(x1, col * cw + 14), (col + 1) * cw - 14)
            y1 = rng.uniform(0.45, 0.98) * h
            width = rng.uniform(5.0, 9.0) * SS
            value = int(rng.uniform(130, 250))
            n = 16
            for i in range(n):
                t0, t1 = i / n, (i + 1) / n
                seg = [(x0 + (x1 - x0) * t0, y1 * t0), (x0 + (x1 - x0) * t1, y1 * t1)]
                wd = max(2, int(width * (1.0 - 0.6 * t0 * t0)))
                dt.line(seg, fill=value, width=wd)
                da.line(seg, fill=255, width=wd)
    rgba = Image.merge("RGBA", (tone, tone, tone, alpha))
    rgba.resize((size * 4, size * 2), Image.LANCZOS).save(OUT / "straw_card.png")


strands()
cards()
