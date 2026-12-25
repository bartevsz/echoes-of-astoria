"""Zwietrzałe bale chaty drwala, rysowane od zera: słoje wzdłuż osi U (poziomo na ścianie).
Kafel 2 x 2 m, bezszwowy (szum filtrowany w dziedzinie częstotliwości). Uruchomienie: python3 build_log_textures.py"""
import os
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
N = 1024
rng = np.random.default_rng(2512)


def noise(len_u, len_v):
    """Szum okresowy o cechach długich na len_u i szerokich na len_v pikseli, znormalizowany (odch. std = 1)."""
    fu = np.fft.fftfreq(N)[None, :]
    fv = np.fft.fftfreq(N)[:, None]
    spec = np.fft.fft2(rng.standard_normal((N, N))) * np.exp(-((fu * len_u) ** 2 + (fv * len_v) ** 2))
    spec[0, 0] = 0.0
    a = np.real(np.fft.ifft2(spec))
    return a / a.std()


def smooth(lo, hi, x):
    t = np.clip((x - lo) / (hi - lo), 0.0, 1.0)
    return t * t * (3 - 2 * t)


warp = noise(220, 90) * 5.0
rows = (np.arange(N)[:, None] + warp).astype(int) % N
cols = np.arange(N)[None, :].repeat(N, 0)
grain = noise(170, 3.0)[rows, cols]
fine = noise(40, 1.2)[rows, cols]
cracks = smooth(1.9, 2.7, noise(120, 2.2)[rows, cols])
grey = smooth(-0.8, 2.0, noise(340, 45)[rows, cols])          # plamy zszarzenia
tone = noise(300, 120)

brown = np.array([92.0, 79.0, 66.0])
silver = np.array([108.0, 101.0, 91.0])
col = brown + (silver - brown) * grey[..., None]
col *= (1.0 + 0.085 * grain + 0.04 * fine + 0.045 * tone)[..., None]
col = col * (1 - 0.8 * cracks[..., None]) + np.array([42.0, 36.0, 31.0]) * 0.8 * cracks[..., None]
Image.fromarray(np.clip(col, 0, 255).astype(np.uint8), "RGB").save(os.path.join(HERE, "log_weathered_albedo.png"))

height = 0.5 * grain + 0.2 * fine - 3.0 * cracks
du = (np.roll(height, -1, 1) - np.roll(height, 1, 1)) * 0.5
dv = (np.roll(height, -1, 0) - np.roll(height, 1, 0)) * 0.5
n = np.dstack((-du * 0.6, dv * 0.6, np.ones_like(height)))       # OpenGL: zielony w górę obrazu
n /= np.linalg.norm(n, axis=2, keepdims=True)
Image.fromarray(((n * 0.5 + 0.5) * 255).astype(np.uint8), "RGB").save(os.path.join(HERE, "log_weathered_normal.png"))
