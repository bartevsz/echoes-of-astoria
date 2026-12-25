"""Kafelkowana ubita ziemia ścieżek (albedo + normalna), rysowana od nowa. python3 generate_path_textures.py"""
import os
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
N = 512
rng = np.random.default_rng(2323)


def noise(cells):
    """Gładki szum kafelkowany 0..1."""
    g = rng.random((cells, cells))
    t = np.arange(N) * cells / N
    i = t.astype(int)
    f = t - i
    f = f * f * (3 - 2 * f)
    a, b = i % cells, (i + 1) % cells
    row = lambda r: g[r][:, a] * (1 - f) + g[r][:, b] * f
    return row(a) * (1 - f[:, None]) + row(b) * f[:, None]


h = noise(6) * 0.5 + noise(17) * 0.3 + noise(53) * 0.15 + noise(160) * 0.08
col = np.array([78, 62, 45])[None, None] + (noise(9) - 0.5)[..., None] * np.array([34, 27, 18])
col = col + (noise(48) - 0.5)[..., None] * 26 + (noise(200) - 0.5)[..., None] * 16
yy, xx = np.mgrid[0:N, 0:N]
for _ in range(620):                       # kamyki wdeptane w ziemię
    cx, cy = rng.integers(0, N, 2)
    rx, ry = rng.uniform(2.0, 8.5), rng.uniform(1.6, 6.0)
    dx = (xx - cx + N // 2) % N - N // 2
    dy = (yy - cy + N // 2) % N - N // 2
    d = (dx / rx) ** 2 + (dy / ry) ** 2
    m = d < 1
    dome = np.sqrt(np.clip(1 - d, 0, 1))
    tone = rng.uniform(78, 128)
    col[m] = col[m] * 0.25 + np.array([tone, tone * 0.93, tone * 0.82]) * 0.75 * (0.75 + 0.3 * dome[m][:, None])
    col[(d >= 1) & (d < 1.6)] *= 0.82
    h[m] += dome[m] * 0.09 * ry / 6.0
Image.fromarray(np.clip(col, 0, 255).astype(np.uint8)).save(os.path.join(HERE, "path_albedo.png"))
gx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 14
gy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 14
n = np.stack([-gx, gy, np.ones_like(h)], -1)
n /= np.linalg.norm(n, axis=-1, keepdims=True)
Image.fromarray(((n * 0.5 + 0.5) * 255).astype(np.uint8)).save(os.path.join(HERE, "path_normal.png"))
