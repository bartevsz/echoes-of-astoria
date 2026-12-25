# Pochodna maski kamieni dna rzeki: assets/textures/source/riverbed_stones_mask.png (źródło, bez zmian)
# -> assets/textures/riverbed_mask.png (8 bit, kafelkowalna). Jasne = kamienie, czarne = muł/piasek.
# Bezszwowość: przesunięcie o pół kafla + mieszanie z oknem (krawędzie biorą środek przesuniętej kopii).
# Uruchomienie: python3 assets/blender/riverbed_mask.py
import os
import numpy as np
from PIL import Image

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "textures")
SRC = os.path.join(ROOT, "source", "riverbed_stones_mask.png")
OUT = os.path.join(ROOT, "riverbed_mask.png")


def main():
    a = np.array(Image.open(SRC).convert("L")).astype(np.float32) / 255.0
    n = a.shape[0]
    rolled = np.roll(a, (n // 2, n // 2), axis=(0, 1))
    t = np.linspace(0.0, 1.0, n, dtype=np.float32)
    win1 = np.sin(t * np.pi) ** 2  # 0 na krawędziach, 1 w środku
    w = np.outer(win1, win1)
    m = a * w + rolled * (1.0 - w)
    hi = np.percentile(m, 99.5)
    m = np.clip(m / max(hi, 1e-4), 0.0, 1.0)
    img = (m * 255.0 + 0.5).astype(np.uint8)
    edge = np.abs(img[:, 0].astype(int) - img[:, -1].astype(int)).mean() + np.abs(img[0].astype(int) - img[-1].astype(int)).mean()
    inner = np.abs(img[:, 1].astype(int) - img[:, 0].astype(int)).mean() * 2
    print(f"seam edge={edge:.2f} inner={inner:.2f} mean={img.mean():.1f}")
    Image.fromarray(img, "L").save(os.path.normpath(OUT))
    print("zapisano", os.path.normpath(OUT))


if __name__ == "__main__":
    main()
