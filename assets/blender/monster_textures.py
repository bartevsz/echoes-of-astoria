# Tekstury potworów rysowane od nowa (claude/kierunek-artystyczny-postaci.md, „Tekstury rysowane od nowa”): wszystko
# liczone z szumów i pól analitycznych w przestrzeni 3D modelu (bez pikseli z konceptów i bibliotek z nich zrobionych),
# potem rasteryzowane do atlasu UV: albedo, normalna (z pola wysokości), ORM (szorstkość). Używane przez
# generate_monsters.py. Moduł czysto numeryczny (numpy), bez bpy.
import numpy as np

# rodzaje powierzchni (atrybut „tag” na ściankach)
SKIN, BONE, CLAW, TOOTH, CLOTH, LEATHER, FIN, FINSPINE, HAIR, NET, MOUTH, TONGUE, SINEW, BARNACLE, LIP = range(15)


# ---------------------------------------------------------------- szumy


def _hash(ix, iy, iz, seed):
    h = (ix * 374761393 + iy * 668265263 + iz * 1440662683 + int(seed * 1013) * 92821) & 0xFFFFFFFF
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
    return h ^ (h >> 16)


def vnoise(p, seed=0):
    """Gradientowy szum 3D w [-1, 1]; p: (N, 3)."""
    i = np.floor(p).astype(np.int64)
    f = p - i
    u = f * f * f * (f * (f * 6 - 15) + 10)
    out = np.zeros(len(p))
    for dx in (0, 1):
        wx = u[:, 0] if dx else 1 - u[:, 0]
        for dy in (0, 1):
            wy = u[:, 1] if dy else 1 - u[:, 1]
            for dz in (0, 1):
                wz = u[:, 2] if dz else 1 - u[:, 2]
                h = _hash(i[:, 0] + dx, i[:, 1] + dy, i[:, 2] + dz, seed)
                gx = (h & 1023) / 511.5 - 1
                gy = ((h >> 10) & 1023) / 511.5 - 1
                gz = ((h >> 20) & 1023) / 511.5 - 1
                out += wx * wy * wz * (gx * (f[:, 0] - dx) + gy * (f[:, 1] - dy) + gz * (f[:, 2] - dz))
    return np.clip(out * 1.5, -1, 1)


def fbm(p, freq, seed=0, octaves=3, stretch=None):
    q = p * freq
    if stretch is not None:
        q = q * np.asarray(stretch)
    out, amp, norm = 0.0, 1.0, 0.0
    for o in range(octaves):
        out = out + vnoise(q * (2.03 ** o) + o * 17.31, seed + o) * amp
        norm += amp
        amp *= 0.55
    return out / norm


def worley(p, freq, seed=0):
    """(F1, F2) odległości do punktów komórkowych."""
    q = p * freq
    i = np.floor(q).astype(np.int64)
    f1 = np.full(len(p), 9.0)
    f2 = np.full(len(p), 9.0)
    for dx in (-1, 0, 1):
        for dy in (-1, 0, 1):
            for dz in (-1, 0, 1):
                cx, cy, cz = i[:, 0] + dx, i[:, 1] + dy, i[:, 2] + dz
                h = _hash(cx, cy, cz, seed)
                d = np.sqrt((cx + (h & 1023) / 1023.0 - q[:, 0]) ** 2 + (cy + ((h >> 10) & 1023) / 1023.0 - q[:, 1]) ** 2
                            + (cz + ((h >> 20) & 1023) / 1023.0 - q[:, 2]) ** 2)
                nf1 = np.minimum(f1, d)
                f2 = np.minimum(f2, np.maximum(f1, d))
                f1 = nf1
    return f1, f2


def smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def blend(c, col, t):
    """c: (N,3); col: kolor sRGB 0-255; t: (N,) 0..1."""
    t = np.clip(t, 0, 1)[:, None]
    return c * (1 - t) + np.asarray(col, dtype=float) / 255.0 * t


def seg_dist(p, a, b):
    """Odległość i parametr rzutu punktów na odcinek."""
    a = np.asarray(a, dtype=float)
    ab = np.asarray(b, dtype=float) - a
    t = np.clip((p - a) @ ab / max(ab @ ab, 1e-9), 0, 1)
    return np.linalg.norm(p - (a + ab * t[:, None]), axis=1), t


def poly_dist(p, pts):
    d = np.full(len(p), 1e9)
    for a, b in zip(pts, pts[1:]):
        d = np.minimum(d, seg_dist(p, a, b)[0])
    return d


def ellip(p, c, r):
    """Znormalizowana odległość od środka elipsoidy (1 = brzeg)."""
    return np.linalg.norm((p - np.asarray(c)) / np.asarray(r), axis=1)


# ---------------------------------------------------------------- wspólne warstwy


def veins(p, freq, seed, width=0.045):
    """Cienkie, poskręcane żyły (grzbiety szumu), tylko płatami."""
    warp = np.stack([vnoise(p * freq * 1.7, seed + 20 + k) for k in range(3)], axis=1) * (0.45 / freq)
    n = np.abs(vnoise((p + warp) * freq, seed))
    mask = smooth(-0.05, 0.35, vnoise(p * freq * 0.45, seed + 3))
    return smooth(width, 0.0, n) * mask


def wrinkles(p, freq, seed, stretch=(1, 1, 3.5)):
    n = np.abs(fbm(p, freq, seed, 2, stretch))
    return smooth(0.09, 0.0, n)


def pores(p, seed):
    f1, _ = worley(p, 190.0, seed)
    return smooth(0.45, 0.1, f1)


# ---------------------------------------------------------------- materiały inne niż skóra
# Każda funkcja: (p, n, base_rgb01) -> (albedo (N,3), wysokość w metrach (N,), szorstkość (N,))


def m_bone(p, n, base, seed):
    c = base.copy()
    c = blend(c, (104, 80, 52), smooth(-0.1, 0.55, fbm(p, 38, seed)) * 0.75)
    f1, f2 = worley(p, 75, seed + 1)
    crack = smooth(0.09, 0.0, f2 - f1) * smooth(0.0, 0.3, fbm(p, 18, seed + 2))
    c = blend(c, (52, 34, 24), crack * 0.85)
    h = -crack * 0.0012 + fbm(p, 90, seed + 3) * 0.0006
    return c, h, 0.5 + 0.2 * fbm(p, 25, seed + 4)


def m_claw(p, n, base, seed):
    c = base.copy()
    ridge = fbm(p, 60, seed, 3, (1.0, 1.0, 0.25))
    c = blend(c, (30, 20, 14), smooth(-0.1, 0.4, ridge) * 0.7)
    c = blend(c, (92, 30, 20), smooth(0.25, 0.55, fbm(p, 24, seed + 2)) * 0.65)  # zaschnięta krew
    return c, ridge * 0.0009, 0.36 + 0.2 * ridge


def m_tooth(p, n, base, seed):
    c = base.copy()
    c = blend(c, (126, 92, 44), smooth(-0.2, 0.5, fbm(p, 55, seed)) * 0.8)
    c = blend(c, (74, 30, 20), smooth(0.2, 0.55, fbm(p, 34, seed + 1)) * 0.7)
    return c, fbm(p, 160, seed + 2) * 0.0003, 0.3 + 0.2 * fbm(p, 40, seed + 3)


def m_cloth(p, n, base, seed, weed=False):
    # splot: dwie osie nitek, rzutowane wzdłuż dominującej normalnej
    ax = np.argmax(np.abs(n), axis=1)
    u = np.where(ax == 0, p[:, 1], p[:, 0])
    v = np.where(ax == 2, p[:, 1], p[:, 2])
    jit = vnoise(p * 35, seed) * 0.0018
    wu = np.abs(np.sin((u + jit) * np.pi / 0.0065))
    wv = np.abs(np.sin((v - jit) * np.pi / 0.0065))
    weave = np.where((np.floor((u + jit) / 0.0065) + np.floor((v - jit) / 0.0065)) % 2 == 0, wu, wv)
    c = base * (0.86 + 0.2 * weave)[:, None]
    c = blend(c, (38, 28, 20), smooth(-0.05, 0.5, fbm(p, 9, seed + 1)) * 0.75)  # brud
    c = blend(c, (58, 20, 14), smooth(0.25, 0.5, fbm(p, 13, seed + 2)) * 0.8)  # stare plamy krwi
    c = blend(c, (110, 98, 76), smooth(0.2, 0.55, fbm(p, 22, seed + 3)) * 0.45)  # wytarcia
    if weed:
        c = blend(c, (40, 58, 36), smooth(0.0, 0.45, fbm(p, 11, seed + 4)) * 0.8)
    f1, _ = worley(p, 30, seed + 5)
    hole = smooth(0.2, 0.08, f1)
    c = blend(c, (20, 14, 10), hole * 0.8)
    h = weave * 0.0006 + fbm(p, 26, seed + 6, 3, (1, 1, 0.3)) * 0.006 - hole * 0.001
    rough = np.full(len(p), 0.62 if weed else 0.92)
    return c, h, rough


def m_leather(p, n, base, seed):
    f1, f2 = worley(p, 110, seed)
    crack = smooth(0.12, 0.0, f2 - f1)
    c = base * (0.85 + 0.3 * fbm(p, 30, seed + 1))[:, None]
    c = blend(c, (30, 20, 12), crack * 0.6)
    c = blend(c, (128, 96, 66), smooth(0.2, 0.5, fbm(p, 16, seed + 2)) * 0.6)
    return c, -crack * 0.001, 0.66 + 0.2 * fbm(p, 40, seed + 3)


def m_fin(p, n, base, seed):
    c = base.copy()
    v = veins(p, 34, seed, 0.09)
    c = blend(c, (66, 40, 56), v * 0.7)
    c = blend(c, (44, 56, 44), smooth(-0.1, 0.45, fbm(p, 17, seed + 1)) * 0.75)
    c = blend(c, (170, 158, 118), smooth(0.3, 0.6, fbm(p, 45, seed + 2)) * 0.5)
    f1, _ = worley(p, 48, seed + 3)
    c = blend(c, (26, 30, 24), smooth(0.18, 0.08, f1) * 0.8)
    return c, v * 0.0012 + fbm(p, 60, seed + 4) * 0.0008, 0.32 + 0.3 * smooth(-0.3, 0.4, fbm(p, 20, seed + 5))


def m_hair(p, n, base, seed):
    if seed > 200:  # topielec: zlepione, śliskie wodorosty z żyłkami zamiast równych pasków
        fibre = fbm(p, 210, seed, 2, (1.0, 1.0, 0.06))
        clump = fbm(p, 42, seed + 4, 3, (1.0, 1.0, 0.2))
        c = base * (0.85 + 0.55 * fibre + 0.5 * clump)[:, None]
        c = blend(c, (20, 30, 14), smooth(0.0, 0.45, fbm(p, 17, seed + 1)) * 0.75)
        c = blend(c, (146, 138, 66), smooth(0.25, 0.55, fbm(p, 26, seed + 2)) * 0.55)
        return c, fibre * 0.0022 + clump * 0.003, 0.36 + 0.2 * smooth(-0.3, 0.3, fbm(p, 14, seed + 3))
    streak = fbm(p, 130, seed, 2, (1.0, 1.0, 0.07))
    c = base * (0.8 + 0.7 * streak)[:, None]
    c = blend(c, (26, 32, 18), smooth(0.0, 0.45, fbm(p, 14, seed + 1)) * 0.8)
    c = blend(c, (112, 104, 60), smooth(0.3, 0.6, fbm(p, 30, seed + 2)) * 0.5)
    return c, streak * 0.0015, 0.3 + 0.25 * smooth(-0.3, 0.3, fbm(p, 9, seed + 3))


def m_net(p, n, base, seed):
    twist = np.sin((p[:, 0] + p[:, 1] + p[:, 2]) * np.pi / 0.0045)
    c = base * (0.8 + 0.22 * twist)[:, None]
    c = blend(c, (44, 52, 30), smooth(-0.1, 0.45, fbm(p, 12, seed)) * 0.8)
    return c, twist * 0.0009, np.full(len(p), 0.8)


def m_mouth(p, n, base, seed):
    c = base.copy()
    c = blend(c, (30, 4, 6), smooth(-0.1, 0.4, fbm(p, 28, seed)) * 0.85)
    c = blend(c, (132, 46, 44), smooth(0.2, 0.5, fbm(p, 55, seed + 1)) * 0.6)
    return c, fbm(p, 80, seed + 2) * 0.0018, 0.22 + 0.2 * fbm(p, 30, seed + 3)


def m_sinew(p, n, base, seed):
    streak = fbm(p, 90, seed, 2, (1.0, 1.0, 0.12))
    c = base * (0.85 + 0.6 * streak)[:, None]
    c = blend(c, (58, 18, 16), smooth(0.0, 0.4, fbm(p, 24, seed + 1)) * 0.7)
    return c, streak * 0.0014, 0.38 + 0.2 * streak


def m_barnacle(p, n, base, seed):
    f1, f2 = worley(p, 120, seed)
    c = base * (0.75 + 0.6 * f1)[:, None]
    c = blend(c, (52, 56, 40), smooth(0.0, 0.4, fbm(p, 25, seed + 1)) * 0.6)
    return c, f1 * 0.0022, np.full(len(p), 0.7)


def paint_other(tag, p, n, base, creature_seed):
    s = creature_seed
    if tag == BONE:
        return m_bone(p, n, base, s + 30)
    if tag == CLAW:
        return m_claw(p, n, base, s + 40)
    if tag == TOOTH:
        return m_tooth(p, n, base, s + 50)
    if tag == CLOTH:
        return m_cloth(p, n, base, s + 60, weed=s > 100)
    if tag == LEATHER:
        return m_leather(p, n, base, s + 70)
    if tag in (FIN, FINSPINE):
        return m_fin(p, n, base, s + 80)
    if tag == HAIR:
        return m_hair(p, n, base, s + 90)
    if tag == NET:
        return m_net(p, n, base, s + 95)
    if tag in (MOUTH, TONGUE):
        return m_mouth(p, n, base, s + 100)
    if tag in (SINEW, LIP):
        return m_sinew(p, n, base, s + 110)
    return m_barnacle(p, n, base, s + 120)


# ---------------------------------------------------------------- rasteryzacja i zapis


def rasterize(uv, size):
    """uv: (T,3,2) w 0..1. Zwraca (tri (size,size) int, bary (size,size,3)); tri = -1 poza wyspami.
    Próg lekko ujemny (konserwatywnie o ok. 1 px), żeby wąskie ścianki (kosmyki, liny) dostały texele."""
    tri = np.full((size, size), -1, dtype=np.int32)
    bary = np.zeros((size, size, 3))
    score = np.full((size, size), -1e9)
    for t in range(len(uv)):
        q = uv[t] * size - 0.5
        lo = np.maximum(np.floor(q.min(axis=0) - 1).astype(int), 0)
        hi = np.minimum(np.ceil(q.max(axis=0) + 1).astype(int), size - 1)
        if hi[0] < lo[0] or hi[1] < lo[1]:
            continue
        xs, ys = np.meshgrid(np.arange(lo[0], hi[0] + 1), np.arange(lo[1], hi[1] + 1))
        a, b, c = q
        den = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
        if abs(den) < 1e-9:
            continue
        w0 = ((b[1] - c[1]) * (xs - c[0]) + (c[0] - b[0]) * (ys - c[1])) / den
        w1 = ((c[1] - a[1]) * (xs - c[0]) + (a[0] - c[0]) * (ys - c[1])) / den
        w2 = 1 - w0 - w1
        # odległość (px) od wnętrza trójkąta: w_i * wysokość_i
        area = abs(den)
        hs = [area / max(np.linalg.norm(e), 1e-6) for e in (c - b, a - c, b - a)]
        inside = np.minimum(np.minimum(w0 * hs[0], w1 * hs[1]), w2 * hs[2])
        sel = (inside > -1.0) & (inside > score[ys, xs])
        if not sel.any():
            continue
        yy, xx = ys[sel], xs[sel]
        score[yy, xx] = np.where(inside[sel] > 0, 1.0, inside[sel])
        tri[yy, xx] = t
        w = np.clip(np.stack([w0[sel], w1[sel], w2[sel]], axis=1), 0, 1)
        bary[yy, xx] = w / w.sum(axis=1, keepdims=True)
    return tri, bary


def dilate(img, filled, steps=8):
    """Rozlewa kolory wysp na margines (bez szwów na mipmapach)."""
    img = img.copy()
    filled = filled.copy()
    for _ in range(steps):
        acc = np.zeros_like(img)
        cnt = np.zeros(filled.shape)
        for ax, sh in ((0, 1), (0, -1), (1, 1), (1, -1)):
            f = np.roll(filled, sh, ax)
            acc += np.roll(img, sh, ax) * f[..., None]
            cnt += f
        new = (~filled) & (cnt > 0)
        img[new] = acc[new] / cnt[new][:, None]
        filled |= new
    if (~filled).any():
        img[~filled] = img[filled].mean(axis=0)
    return img
