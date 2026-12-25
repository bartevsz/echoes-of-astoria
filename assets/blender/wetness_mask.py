# Generator maski wilgoci (kafelkowalna, 2048x2048, 8 bit, skala szarości).
# Semantyka: CZARNY = pełna wilgoć, BIAŁY = sucho, szary = pośrednio.
# Okresowy fbm (szum wartości na siatce zawijanej) + domain warp -> miękkie, kłębiaste plamy.
# Uruchomienie: python3 assets/blender/wetness_mask.py  (bez Blendera; tylko numpy + Pillow)
import os
import numpy as np
from PIL import Image

SIZE = 2048
SEED = 4127
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "textures", "wetness_mask.png")


def periodic_value_noise(size, cells, rng):
    """Szum wartości o okresie = size (siatka cells x cells zawijana), interpolacja kwintyczna."""
    grid = rng.random((cells, cells)).astype(np.float32)
    coords = np.arange(size, dtype=np.float32) * cells / size
    i0 = np.floor(coords).astype(np.int64)
    f = coords - i0
    f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0)
    i0 %= cells
    i1 = (i0 + 1) % cells
    a = grid[np.ix_(i0, i0)]
    b = grid[np.ix_(i0, i1)]
    c = grid[np.ix_(i1, i0)]
    d = grid[np.ix_(i1, i1)]
    fy = f[:, None]
    fx = f[None, :]
    return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy


def fbm(size, base_cells, octaves, rng, gain=0.5):
    out = np.zeros((size, size), np.float32)
    amp, total = 1.0, 0.0
    cells = base_cells
    for _ in range(octaves):
        out += amp * periodic_value_noise(size, cells, rng)
        total += amp
        amp *= gain
        cells *= 2
    return out / total


def sample_wrapped(img, y, x):
    """Próbkowanie biliniowe z zawijaniem (dla domain warp zachowuje kafelkowalność)."""
    size = img.shape[0]
    x0 = np.floor(x).astype(np.int64)
    y0 = np.floor(y).astype(np.int64)
    fx = x - x0
    fy = y - y0
    x0 %= size
    y0 %= size
    x1 = (x0 + 1) % size
    y1 = (y0 + 1) % size
    return ((img[y0, x0] * (1 - fx) + img[y0, x1] * fx) * (1 - fy)
            + (img[y1, x0] * (1 - fx) + img[y1, x1] * fx) * fy)


def main():
    rng = np.random.default_rng(SEED)
    base = fbm(SIZE, 4, 8, rng, 0.52)
    wx = fbm(SIZE, 3, 5, rng)
    wy = fbm(SIZE, 3, 5, rng)
    yy, xx = np.mgrid[0:SIZE, 0:SIZE].astype(np.float32)
    warp = SIZE * 0.09
    m = sample_wrapped(base, yy + (wy - 0.5) * warp * 2, xx + (wx - 0.5) * warp * 2)
    # Drobniejsze kłęby na krawędziach plam.
    detail = fbm(SIZE, 16, 5, rng)
    m = m * 0.85 + detail * 0.15
    lo, hi = np.percentile(m, 1), np.percentile(m, 99)
    m = np.clip((m - lo) / (hi - lo), 0.0, 1.0)
    m = m * m * (3.0 - 2.0 * m)  # miękki kontrast
    img = (m * 255.0 + 0.5).astype(np.uint8)
    # Kontrola bezszwowości: różnica na krawędziach kafla ~ jak między sąsiednimi pikselami w środku.
    edge = np.abs(img[:, 0].astype(int) - img[:, -1].astype(int)).mean() + np.abs(img[0].astype(int) - img[-1].astype(int)).mean()
    inner = np.abs(img[:, 1].astype(int) - img[:, 0].astype(int)).mean() * 2
    print(f"seam edge={edge:.2f} inner={inner:.2f} mean={img.mean():.1f}")
    Image.fromarray(img, "L").save(os.path.normpath(OUT))
    print("zapisano", os.path.normpath(OUT))


if __name__ == "__main__":
    main()
