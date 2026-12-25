"""Maski stref świata z adnotowanego zrzutu ekranu Blendera -> data/world/*.png + rivers.json.

Uruchamiane RAZ (maski są zapisane i wersjonowane; re-import rzeźby ich NIE potrzebuje):
    python3 -I assets/blender/build_world_masks.py [zrzut.png] [katalog_wyjsciowy]
Wymaga: numpy, Pillow oraz data/world/world_height.r32 (assets/blender/export_world_heightmap.py).

Metoda: kamera perspektywiczna dopasowana do widoku zrzutu (4 narożniki płaszczyzny + osie siatki, błąd ~1,5 px,
sylwetka zgodna co do piksela), każdy kolorowy piksel -> promień -> pierwsze trafienie w pole wysokości.
Układ zrzutu: dalej = Blender +X (Godot +X, wschód), lewo = Blender +Y (Godot -Z, północ), bliżej = -X, prawo = +Y.
Kolory: różowy = klasztor Ala Sol, niebieski = rzeki, zielony = las, brązowy = pola, czerwony = góry/skały,
żółty = kursor pędzla Blendera (ignorowany).
Siatka masek: 256 x 256, piksel (i, j) = Godot (x, z) = (-100 + i*0,78125, -100 + j*0,78125) m.
"""
import json
import os
import sys

import numpy as np
from PIL import Image

N, S, HALF = 256, 0.78125, 100.0
ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
SHOT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "data", "world", "source_annotation.png")
OUT = os.path.abspath(sys.argv[2]) if len(sys.argv) > 2 else os.path.join(ROOT, "data", "world")

# Kamera dopasowana do zrzutu (współrzędne Blendera): pozycja, yaw/pitch/roll [rad], ogniskowa [px] przy 617 x 292.
CAM = np.array([-260.5176, -10.1802, 216.4406, -0.0279, 0.7317, 0.0515, 580.9659])
PP = (308.5, 146.0)

H = np.fromfile(os.path.join(OUT, "world_height.r32"), dtype="<f4").reshape(N, N).astype(np.float64)


def height_blender(xb, yb):
    fx = (xb + HALF) / S
    fy = (-yb + HALF) / S
    ok = (fx >= 0) & (fx <= N - 1) & (fy >= 0) & (fy <= N - 1)
    fx = np.clip(fx, 0, N - 1.001)
    fy = np.clip(fy, 0, N - 1.001)
    i = fx.astype(int)
    j = fy.astype(int)
    u = fx - i
    v = fy - j
    z = H[j, i] * (1 - u) * (1 - v) + H[j, i + 1] * u * (1 - v) + H[j + 1, i] * (1 - u) * v + H[j + 1, i + 1] * u * v
    return z, ok


def classify(img):
    mx = img.max(-1)
    mn = img.min(-1)
    sat = (mx - mn) / (mx + 1e-9)
    r, g, b = img[..., 0], img[..., 1], img[..., 2]
    d = mx - mn + 1e-9
    h = np.where(mx == r, ((g - b) / d) % 6, np.where(mx == g, (b - r) / d + 2, (r - g) / d + 4)) * 60
    col = (sat > 0.22) & (mx > 0.3)
    return {
        "pink": col & (h >= 305) & (h < 346) & (mx > 0.6),
        "red": col & ((h >= 346) | (h <= 12)),
        "brown": col & (h > 12) & (h < 45),
        "yellow": col & (h >= 45) & (h < 75),
        "green": col & (h >= 90) & (h < 160),
        "blue": col & (h >= 185) & (h < 235),
    }


def unproject(mask):
    yaw, pitch, roll, f = CAM[3], CAM[4], CAM[5], CAM[6]
    C = CAM[:3]
    cy, sy, cp, sp, cr, sr = np.cos(yaw), np.sin(yaw), np.cos(pitch), np.sin(pitch), np.cos(roll), np.sin(roll)
    fwd = np.array([cy * cp, sy * cp, -sp])
    right0 = np.array([sy, -cy, 0.0])
    up0 = np.cross(right0, fwd)
    right = cr * right0 + sr * up0
    up = -sr * right0 + cr * up0
    ys, xs = np.nonzero(mask)
    dirs = fwd[None] + ((xs + 0.5 - PP[0]) / f)[:, None] * right[None] - ((ys + 0.5 - PP[1]) / f)[:, None] * up[None]
    dirs /= np.linalg.norm(dirs, axis=1)[:, None]
    res = np.full((len(xs), 3), np.nan)
    done = np.zeros(len(xs), bool)
    for t in np.arange(50, 900, 0.25):
        P = C[None] + dirs * t
        z, ok = height_blender(P[:, 0], P[:, 1])
        hit = (~done) & ok & (P[:, 2] <= z)
        res[hit] = P[hit]
        res[hit, 2] = z[hit]
        done |= hit
        if done.all():
            break
    res = res[done]
    return np.stack([res[:, 0], -res[:, 1]], axis=1)  # Godot (x, z)


def denoise(P, radius=9.0, min_n=2):
    if len(P) == 0:
        return P
    d = np.hypot(P[:, None, 0] - P[None, :, 0], P[:, None, 1] - P[None, :, 1])
    return P[((d < radius).sum(1) - 1) >= min_n]


def stamp(P, r_m):
    m = np.zeros((N, N), bool)
    r = int(np.ceil(r_m / S))
    yy, xx = np.mgrid[-r:r + 1, -r:r + 1]
    disc = (xx * xx + yy * yy) <= (r_m / S) ** 2
    for x, z in P:
        i = int(round((x + HALF) / S))
        j = int(round((z + HALF) / S))
        j0, j1, i0, i1 = max(j - r, 0), min(j + r + 1, N), max(i - r, 0), min(i + r + 1, N)
        m[j0:j1, i0:i1] |= disc[j0 - (j - r):j1 - (j - r), i0 - (i - r):i1 - (i - r)]
    return m


def dilate(m, r_m):
    r = int(round(r_m / S))
    out = np.zeros_like(m)
    pad = np.pad(m, r)
    for dy in range(-r, r + 1):
        for dx in range(-r, r + 1):
            if dx * dx + dy * dy <= r * r:
                out |= pad[r + dy:r + dy + N, r + dx:r + dx + N]
    return out


def erode(m, r_m):
    return ~dilate(~m, r_m)


def save_mask(name, m):
    Image.fromarray((m * 255).astype(np.uint8), "L").save(os.path.join(OUT, name))


def smooth_field(a, sigma_cells):
    k = int(sigma_cells * 3)
    x = np.arange(-k, k + 1)
    g = np.exp(-x * x / (2 * sigma_cells ** 2))
    g /= g.sum()
    a = np.apply_along_axis(lambda v: np.convolve(np.pad(v, k, mode="edge"), g, mode="valid"), 0, a)
    return np.apply_along_axis(lambda v: np.convolve(np.pad(v, k, mode="edge"), g, mode="valid"), 1, a)


def ground(x, z):
    fx = np.clip((x + HALF) / S, 0, N - 1.001)
    fz = np.clip((z + HALF) / S, 0, N - 1.001)
    i, j = int(fx), int(fz)
    u, v = fx - i, fz - j
    return H[j, i] * (1 - u) * (1 - v) + H[j, i + 1] * u * (1 - v) + H[j + 1, i] * (1 - u) * v + H[j + 1, i + 1] * u * v


def cluster(P, thr):
    n = len(P)
    lab = -np.ones(n, int)
    c = 0
    for i in range(n):
        if lab[i] >= 0:
            continue
        st = [i]
        lab[i] = c
        while st:
            a = st.pop()
            d = np.hypot(*(P - P[a]).T)
            for b in np.nonzero((d < thr) & (lab < 0))[0]:
                lab[b] = c
                st.append(b)
        c += 1
    return lab, c


def centerline(P, bin_m=5.0):
    """Uporządkowana linia środkowa po punktach pociągnięcia (PCA + średnie w przedziałach)."""
    c = P.mean(0)
    u, s, vt = np.linalg.svd(P - c)
    ax = vt[0]
    t = (P - c) @ ax
    out = []
    for lo in np.arange(t.min(), t.max() + bin_m, bin_m):
        sel = (t >= lo) & (t < lo + bin_m)
        if sel.any():
            out.append(P[sel].mean(0))
    return np.array(out)


def descend(start, heading, Hs, bias=(0.0, 1.0), max_steps=400):
    """Dalszy bieg rzeki w dół zbocza (gradient wygładzonego terenu + lekkie ciążenie ku krawędzi), do krawędzi mapy."""
    gz, gx = np.gradient(Hs, S)
    p = np.array(start, float)
    d = np.array(heading, float)
    d /= np.linalg.norm(d)
    pts = []
    for _ in range(max_steps):
        i = int(np.clip(round((p[0] + HALF) / S), 0, N - 1))
        j = int(np.clip(round((p[1] + HALF) / S), 0, N - 1))
        g = -np.array([gx[j, i], gz[j, i]])
        n = np.linalg.norm(g)
        g = g / n if n > 1e-6 else d
        want = 0.5 * g + 0.5 * np.array(bias)
        d = 0.93 * d + 0.07 * want / np.linalg.norm(want)
        d /= np.linalg.norm(d)
        p = p + d * 2.0
        pts.append(p.copy())
        if abs(p[0]) > HALF - 1.5 or abs(p[1]) > HALF - 1.5:
            break
    return np.array(pts)


def join_curve(a, tan_a, b, tan_b, n=30):
    """Krzywa Béziera z a (styczna tan_a) do b (styczna tan_b): dopływ wpadający do rzeki głównej."""
    L = np.linalg.norm(b - a) * 0.45
    p1 = a + tan_a / np.linalg.norm(tan_a) * L
    p2 = b - tan_b / np.linalg.norm(tan_b) * L
    t = np.linspace(0, 1, n)[:, None]
    return (1 - t) ** 3 * a + 3 * (1 - t) ** 2 * t * p1 + 3 * (1 - t) * t ** 2 * p2 + t ** 3 * b


def resample(poly, step=2.0):
    seg = np.hypot(*np.diff(poly, axis=0).T)
    s = np.concatenate([[0], np.cumsum(seg)])
    t = np.arange(0, s[-1], step)
    return np.stack([np.interp(t, s, poly[:, 0]), np.interp(t, s, poly[:, 1])], 1)


def chaikin(p, it=3):
    for _ in range(it):
        q = []
        for a, b in zip(p[:-1], p[1:]):
            q += [0.75 * a + 0.25 * b, 0.25 * a + 0.75 * b]
        p = np.array([p[0]] + q + [p[-1]])
    return p


def main():
    img = np.array(Image.open(SHOT).convert("RGB"))[:292, :617].astype(float) / 255
    pts = {k: unproject(m) for k, m in classify(img).items()}
    Hs = smooth_field(H, 4.0 / S)

    # klasztor: wypukła otoczka oczyszczonych punktów różowych -> elipsa (PCA)
    pk = pts["pink"]
    med = np.median(pk, 0)
    pk = pk[np.hypot(*(pk - med).T) < 24.0]
    pk = denoise(pk, 8.0, 3)
    c = pk.mean(0)
    u, s, vt = np.linalg.svd(pk - c)
    a = vt @ (pk - c).T
    ra, rb = np.percentile(np.abs(a[0]), 96), np.percentile(np.abs(a[1]), 96)
    yy, xx = np.mgrid[0:N, 0:N]
    wx, wz = -HALF + xx * S, -HALF + yy * S
    q = np.stack([wx - c[0], wz - c[1]], -1) @ vt.T
    mon = (q[..., 0] / ra) ** 2 + (q[..., 1] / rb) ** 2 <= 1.0
    save_mask("zone_monastery.png", mon)
    mon_meta = {"center": [float(c[0]), float(c[1])], "semi_axes_m": [float(ra), float(rb)],
                "axis_dir": [float(vt[0][0]), float(vt[0][1])], "pink_points": int(len(pk))}

    forest = erode(dilate(stamp(denoise(pts["green"], 10.0, 2), 1.5), 11.0), 4.0)
    fields = erode(dilate(stamp(denoise(pts["brown"], 12.0, 2), 1.5), 10.0), 4.0)
    rocks = erode(dilate(stamp(denoise(pts["red"], 8.0, 2), 1.5), 4.5), 1.0)
    save_mask("zone_forest.png", forest)
    save_mask("zone_fields.png", fields)
    save_mask("zone_rocks.png", rocks)

    # rzeki: dwa pociągnięcia; kierunek biegu = w dół zbocza (niższy koniec = ujście)
    bl = denoise(pts["blue"], 14.0, 2)
    lab, nc = cluster(bl, 16.0)
    groups = sorted([bl[lab == k] for k in range(nc) if (lab == k).sum() >= 12], key=lambda g: -len(g))[:2]
    lines = []
    for g in groups:
        cl = centerline(g)
        if ground(*cl[0]) < ground(*cl[-1]):
            cl = cl[::-1]  # początek = wyżej
        lines.append(cl)
    # rzeka główna = dłuższe pociągnięcie; dopływ wpada do niej
    lines.sort(key=lambda cl: -len(cl))
    main_cl, trib_cl = lines[0], lines[1]
    mh = main_cl[-1] - main_cl[-3]
    main_full = np.vstack([main_cl, descend(main_cl[-1], mh, Hs)])
    main_s = resample(chaikin(main_full), 1.0)
    th = trib_cl[-1] - trib_cl[-3]
    probe = trib_cl[-1] + th / np.linalg.norm(th) * 25.0
    k = int(np.argmin(np.hypot(*(main_s - probe).T)))
    tgt = main_s[k]
    tgt_tan = main_s[min(k + 3, len(main_s) - 1)] - main_s[max(k - 3, 0)]
    join = join_curve(trib_cl[-1], th, tgt, tgt_tan)
    trib_full = np.vstack([trib_cl, join[1:]])
    ext = [main_full, trib_full]
    rivers = []
    for k, full in enumerate(ext):
        sm = resample(chaikin(full), 2.0)
        rivers.append({"id": "river_%d" % (k + 1), "width_m": 5.0 if k == 0 else 4.0,
                       "points": [[round(float(x), 2), round(float(z), 2)] for x, z in sm]})
    with open(os.path.join(OUT, "rivers.json"), "w") as f:
        json.dump({"note": "punkty od źródła do ujścia (w dół zbocza), Godot (x, z)", "rivers": rivers}, f, indent=1)
    rv = np.zeros((N, N), bool)
    for r in rivers:
        rv |= stamp(np.array(r["points"]), r["width_m"] * 0.5 + 1.0)
    save_mask("zone_river.png", rv)

    with open(os.path.join(OUT, "zones_meta.json"), "w") as f:
        json.dump({"monastery": mon_meta,
                   "ignored": "żółty okrąg = kursor pędzla Blendera (B51), nie jest strefą",
                   "points": {k: int(len(v)) for k, v in pts.items()}}, f, indent=1)

    # podgląd z góry (north = góra obrazu)
    gz_, gx_ = np.gradient(H, S)
    shade = np.clip(0.55 + (-gx_ * 0.6 - gz_ * 0.6) * 0.5, 0, 1)
    base = (0.35 + 0.4 * (H - H.min()) / (H.max() - H.min())) * shade
    rgb = np.stack([base] * 3, -1)
    for m, col in [(fields, (0.65, 0.45, 0.15)), (forest, (0.1, 0.55, 0.15)), (rocks, (0.75, 0.2, 0.2)),
                   (mon, (1.0, 0.2, 0.8)), (rv, (0.15, 0.45, 1.0))]:
        rgb[m] = rgb[m] * 0.45 + np.array(col) * 0.55
    big = Image.fromarray((rgb * 255).astype(np.uint8)).resize((768, 768), Image.BILINEAR)
    big.save(os.path.join(OUT, "zones_preview.png"))
    print("maski zapisane w", OUT, {k: int(v.sum()) for k, v in [("forest", forest), ("fields", fields), ("rocks", rocks), ("monastery", mon), ("river", rv)]})
    print("rzeki:", [(r["id"], len(r["points"]), r["points"][0], r["points"][-1]) for r in rivers])
    print("monastyr:", mon_meta)


main()
