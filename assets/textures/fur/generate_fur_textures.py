# Tekstury futra i włosów rysowane od zera (numpy + PIL). python3 assets/textures/fur/generate_fur_textures.py
# fur_noise.png: atlas 8x8 plastrów 64^3 (R = pojedyncze włosy, G = kępki), kafelkowy w 3D.
# fur_tuft.png: 4 kosmyki obok siebie (A = krycie, R = jasność pasm), nasada u dołu.
import os, numpy as np
from PIL import Image, ImageDraw
HERE = os.path.dirname(os.path.abspath(__file__))
N = 64

def cells(k, seed, radius):
    """Kafelkowe komórki 3D: k^3 punktów, wartość = losowa wysokość włosa * profil od środka."""
    rng = np.random.default_rng(seed)
    pts = (np.stack(np.meshgrid(*[np.arange(k)] * 3, indexing="ij"), -1) + rng.random((k, k, k, 3))) / k
    hgt = rng.random((k, k, k))
    g = (np.arange(N) + 0.5) / N
    X = np.stack(np.meshgrid(g, g, g, indexing="ij"), -1)
    c = np.floor(X * k).astype(int)
    out = np.zeros((N, N, N))
    for dx in (-1, 0, 1):
        for dy in (-1, 0, 1):
            for dz in (-1, 0, 1):
                n = c + (dx, dy, dz)
                w = n % k
                p = pts[w[..., 0], w[..., 1], w[..., 2]] + (n - w) / k
                d = np.linalg.norm(X - p, axis=-1) * k
                h = 0.35 + 0.65 * hgt[w[..., 0], w[..., 1], w[..., 2]]
                out = np.maximum(out, h * np.clip(1.0 - (d / radius) ** 2, 0.0, 1.0))
    return out

def stretch(v):
    lo, hi = np.percentile(v, 2), np.percentile(v, 99.5)
    return np.clip((v - lo) / (hi - lo), 0, 1)

fine = stretch(cells(20, 3, 1.15))
clump = stretch(cells(5, 7, 1.25) * 0.8 + cells(10, 9, 1.2) * 0.35)
atlas = np.zeros((N * 8, N * 8, 3), np.uint8)
for z in range(N):
    r, c = divmod(z, 8)
    atlas[r * N:(r + 1) * N, c * N:(c + 1) * N, 0] = (fine[:, :, z] * 255).astype(np.uint8)
    atlas[r * N:(r + 1) * N, c * N:(c + 1) * N, 1] = (clump[:, :, z] * 255).astype(np.uint8)
Image.fromarray(atlas).save(os.path.join(HERE, "fur_noise.png"))

S, W, H = 4, 128, 256
rng = np.random.default_rng(11)
img = Image.new("LA", (W * 4 * S, H * S), (112, 0))
dr = ImageDraw.Draw(img)
for t in range(4):
    cx = (t + 0.5) * W * S
    count = (70, 95, 55, 80)[t]
    lean = (-0.12, 0.05, 0.16, -0.03)[t]
    for i in range(count):
        u = rng.uniform(-1, 1)
        x0 = cx + u * W * S * 0.34
        reach = rng.uniform(0.25, 1.0) * (1.0 - 0.3 * abs(u))  # postrzępione końce: bardzo różne długości
        tip_x = cx + u * W * S * 0.22 + (lean + rng.uniform(-0.2, 0.2)) * reach * W * S
        tip_x = min(max(tip_x, t * W * S + 4 * S), (t + 1) * W * S - 4 * S)
        top = H * S * (1.0 - reach * 0.97)
        bend = rng.uniform(-0.16, 0.16) * W * S
        lum = int(rng.uniform(190, 235)) if rng.random() < 0.07 else int(rng.uniform(88, 130))  # jaśniejsze tylko pojedyncze włosy
        w0 = rng.uniform(1.6, 3.4) * S
        prev = (x0, H * S)
        for k in range(1, 13):
            f = k / 12.0
            p = (x0 + (tip_x - x0) * f + bend * f * (1 - f) * 2, H * S + (top - H * S) * f)
            dr.line([prev, p], fill=(lum, 255), width=max(int(w0 * (1 - f * 0.85)), S))
            prev = p
img = img.resize((W * 4, H), Image.LANCZOS)
l, a = img.split()
Image.merge("RGBA", (l, l, l, a)).save(os.path.join(HERE, "fur_tuft.png"))
print("ok")

