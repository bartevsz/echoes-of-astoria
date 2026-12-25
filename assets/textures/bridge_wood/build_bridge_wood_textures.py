"""Drewno mostku, rysowane od zera: słoje wzdłuż osi U, bezszwowo (szum filtrowany w dziedzinie częstotliwości).
Uruchomienie: python3 build_bridge_wood_textures.py"""
import os
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
N = 1024
rng = np.random.default_rng(1906)


def noise(len_u, len_v):
    fu = np.fft.fftfreq(N)[None, :]
    fv = np.fft.fftfreq(N)[:, None]
    spec = np.fft.fft2(rng.standard_normal((N, N))) * np.exp(-((fu * len_u) ** 2 + (fv * len_v) ** 2))
    spec[0, 0] = 0.0
    a = np.real(np.fft.ifft2(spec))
    return a / a.std()


def smooth(lo, hi, x):
    t = np.clip((x - lo) / (hi - lo), 0.0, 1.0)
    return t * t * (3 - 2 * t)


rows = (np.arange(N)[:, None] + noise(200, 80) * 6.0).astype(int) % N
cols = np.arange(N)[None, :].repeat(N, 0)
grain = noise(160, 3.2)[rows, cols]
fine = noise(36, 1.3)[rows, cols]
cracks = smooth(2.0, 2.8, noise(110, 2.4)[rows, cols])
grey = smooth(-0.8, 2.0, noise(300, 50)[rows, cols])

brown = np.array([92.0, 78.0, 64.0])
silver = np.array([108.0, 101.0, 91.0])
col = brown + (silver - brown) * grey[..., None]
col *= (1.0 + 0.10 * grain + 0.05 * fine)[..., None]
col = col * (1 - 0.8 * cracks[..., None]) + np.array([40.0, 34.0, 29.0]) * 0.8 * cracks[..., None]
Image.fromarray(np.clip(col, 0, 255).astype(np.uint8), "RGB").save(os.path.join(HERE, "wood_grain_albedo.png"))

height = 0.5 * grain + 0.2 * fine - 3.0 * cracks
du = (np.roll(height, -1, 1) - np.roll(height, 1, 1)) * 0.5
dv = (np.roll(height, -1, 0) - np.roll(height, 1, 0)) * 0.5
n = np.dstack((-du * 0.7, dv * 0.7, np.ones_like(height)))
n /= np.linalg.norm(n, axis=2, keepdims=True)
Image.fromarray(((n * 0.5 + 0.5) * 255).astype(np.uint8), "RGB").save(os.path.join(HERE, "wood_grain_normal.png"))
