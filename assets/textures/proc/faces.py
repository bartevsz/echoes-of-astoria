"""Malowane od zera twarze postaci (rzut od przodu na prostokąt FACE_BOX), zgrane z rzeźbą głowy (face_layout).

Koncepty użytkownika są tylko opisem postaci (wiek, włosy, blizny, przepaska) — żadnych pikseli z plików.
"""
import math

import numpy as np
from PIL import Image, ImageDraw

import face_layout as FL
import proctex as P

N = 1024  # rysowane w 1024, zapis w 512
X0, X1, Z0, Z1 = FL.FACE_BOX
PX = N / (X1 - X0)  # px na metr

_yy, _xx = np.mgrid[0:N, 0:N].astype(float)
XM = X0 + (_xx + 0.5) / PX
ZM = Z1 - (_yy + 0.5) / PX


def to_px(x, z):
    return ((x - X0) * PX, (Z1 - z) * PX)


def soft(x, z, rx, rz, power=2.0):
    """Miękka plama (gauss) w metrach."""
    return np.exp(-((np.abs(XM - x) / rx) ** power + (np.abs(ZM - z) / rz) ** power))


def blur(a, metres):
    s = metres * PX
    img = Image.fromarray((np.clip(a, 0, 1) * 255).astype(np.uint8))
    from PIL import ImageFilter
    return np.asarray(img.filter(ImageFilter.GaussianBlur(s))).astype(float) / 255.0


def stroke(pts, widths, soft_m=0.0005):
    """Łamana [(x, z)] o zmiennej grubości [m] jako maska."""
    img = Image.new("L", (N, N), 0)
    d = ImageDraw.Draw(img)
    dense = []
    for i, ((x0, z0), (x1, z1)) in enumerate(zip(pts, pts[1:])):
        w0 = widths[min(i, len(widths) - 1)]
        w1 = widths[min(i + 1, len(widths) - 1)]
        for k in range(24):
            t = k / 23.0
            dense.append((x0 + (x1 - x0) * t, z0 + (z1 - z0) * t, w0 + (w1 - w0) * t))
    for x, z, w in dense:
        px, py = to_px(x, z)
        r = max(0.6, w * PX * 0.5)
        d.ellipse([px - r, py - r, px + r, py + r], fill=255)
    a = np.asarray(img).astype(float) / 255.0
    return blur(a, soft_m) if soft_m else a


def poly(pts, soft_m=0.0004):
    img = Image.new("L", (N, N), 0)
    ImageDraw.Draw(img).polygon([to_px(x, z) for x, z in pts], fill=255)
    return blur(np.asarray(img).astype(float) / 255.0, soft_m)


def hairs(rng, region, count, length, angle_fn, width=0.00045):
    """Włoski: krótkie kreski wylosowane wewnątrz maski `region`."""
    img = Image.new("L", (N, N), 0)
    d = ImageDraw.Draw(img)
    ys, xs = np.nonzero(region > 0.25)
    if not len(xs):
        return np.zeros((N, N))
    for _ in range(count):
        i = rng.integers(len(xs))
        x, z = XM[ys[i], xs[i]], ZM[ys[i], xs[i]]
        a = angle_fn(x, z) + rng.normal(0, 0.18)
        ln = length * rng.uniform(0.6, 1.3)
        d.line([to_px(x, z), to_px(x + math.cos(a) * ln, z + math.sin(a) * ln)],
               fill=int(rng.uniform(150, 255)), width=max(1, int(width * PX)))
    return np.asarray(img).astype(float) / 255.0


def mirror(pts, s):
    return [(x * s, z) for x, z in pts]


def paint(c: dict, rng) -> tuple:
    """c: cechy postaci. Zwraca (albedo 512x512x3, normal, roughness)."""
    tone = P.hex_rgb(c["skin"])
    age = c.get("age", 0.3)
    female = c.get("female", False)
    pale = c.get("pale", False)
    hair = P.hex_rgb(c.get("hair", "#2d1e15"))
    mott = P.fbm(rng, 34, 4, N)
    rough_skin = 1.0 - 0.75 * c.get("smooth", 0.0)
    rgb = tone * (1.0 + (0.030 * mott + 0.018 * P.noise(rng, 3.0, size=N)) * rough_skin)[..., None]
    height = np.zeros((N, N))

    def shade(mask, colour_mul):
        nonlocal rgb
        rgb = rgb * (1.0 + np.clip(mask, 0, 1)[..., None] * (np.asarray(colour_mul) - 1.0))

    def paint_col(mask, colour, k=1.0):
        nonlocal rgb
        rgb = P.mix(rgb, colour, np.clip(mask, 0, 1) * k)

    soft_f = c.get("soft", 0.0)  # łagodna twarz: słabsze cienie nosa, policzków i bruzd

    def mild(m):
        return tuple(1.0 - (1.0 - v) * (1.0 - 0.6 * soft_f) for v in m)

    warm = (0.98, 0.84, 0.82) if not pale else (0.93, 0.88, 0.93)
    warm = mild(warm)
    ex, ez = FL.EYE_X, FL.EYE_Z
    # Rumieniec: nos, policzki; chłodniejsze skronie i żuchwa.
    shade(soft(0, FL.NOSE_TIP_Z + 0.002, 0.014, 0.012), warm)
    for s in (1, -1):
        shade(soft(s * 0.047, 1.662, 0.024, 0.016) * 0.75, warm)
        shade(soft(s * 0.074, 1.712, 0.016, 0.040), mild((0.90, 0.90, 0.92)))
        shade(soft(s * 0.044, 1.640 - 0.004, 0.014, 0.016) * (0.5 + 0.6 * c.get("gaunt", age)), mild((0.84, 0.82, 0.82)))
        # Oczodół i cienie przy nosie.
        shade(soft(s * ex, ez + 0.003, 0.019, 0.0115, 2.6) * 0.9 * c.get("socket", 1.0), (0.74, 0.69, 0.68) if not pale else (0.46, 0.40, 0.46))
        shade(soft(s * 0.0125, 1.690, 0.0055, 0.022), mild((0.82, 0.78, 0.77)))
        shade(soft(s * ex, ez - 0.0125, 0.013, 0.0038) * (age * 0.9 + c.get("tired", 0.0)), (0.80, 0.72, 0.74))
        shade(soft(s * 0.012, FL.NOSE_TIP_Z - 0.001, 0.0038, 0.0060), mild((0.72, 0.62, 0.60)))       # skrzydełko
    paint_col(soft(0, 1.694, 0.0042, 0.026), np.clip(tone * 1.13, 0, 1), 0.55)                      # grzbiet nosa
    shade(soft(0, FL.NOSTRIL_Z - 0.0030, 0.014, 0.0036), mild((0.62, 0.52, 0.50)))                        # cień pod nosem
    for s in (1, -1):
        shade(soft(s * 0.0066, FL.NOSTRIL_Z - 0.0002, 0.0042, 0.0021), mild((0.40, 0.30, 0.28)))           # nozdrza
    shade(soft(0, 1.6145, 0.015, 0.0038), mild((0.74, 0.68, 0.66)))                                        # pod wargą
    shade(soft(0, 1.585, 0.05, 0.008), mild((0.80, 0.76, 0.76)))
    paint_col(soft(0, FL.CHIN_Z + 0.001, 0.012, 0.007), np.clip(tone * 1.10, 0, 1), 0.5)
    paint_col(soft(0, 1.745, 0.035, 0.014), np.clip(tone * 1.09, 0, 1), 0.4)
    if c.get("blush"):
        for s in (1, -1):
            paint_col(soft(s * 0.045, 1.664, 0.017, 0.012), np.array([0.72, 0.34, 0.30]), c["blush"])

    # Oczy.
    iris = P.hex_rgb(c.get("iris", "#4a3a28"))
    patch = c.get("eyepatch", 0)
    for s in (1, -1):
        ew = c.get("eye_w", 1.0)
        inner, outer = (s * (ex - 0.0150 * ew), ez - 0.0008), (s * (ex + 0.0162 * ew), ez + 0.0004 + c.get("slant", 0.0008))
        top = 0.0055 * c.get("open", 1.0)
        upper = [inner, (s * (ex - 0.006), ez + top * 0.85), (s * (ex + 0.002), ez + top), (s * (ex + 0.009), ez + top * 0.72), outer]
        lower = [outer, (s * (ex + 0.007), ez - top * 0.62), (s * (ex - 0.001), ez - top * 0.78), (s * (ex - 0.008), ez - top * 0.55), inner]
        white = poly(upper + lower[1:-1], 0.0003)
        paint_col(white, np.array([0.62, 0.57, 0.52]) if not pale else np.array([0.70, 0.70, 0.66]), 0.95)
        cx = s * (ex - 0.0008)
        d = np.hypot(XM - cx, ZM - ez)
        kr = c.get("iris_r", 1.0)
        ir = P.step(0.0052 * kr, 0.0046 * kr, d) * white
        paint_col(ir, iris, 1.0)
        paint_col(ir * P.step(0.0036 * kr, 0.0052 * kr, d), iris * 0.45, 0.9)
        paint_col(P.step(0.0022 * kr, 0.0017 * kr, d) * white, np.array([0.03, 0.02, 0.02]), 1.0)
        gk = c.get("glint", 1.0)
        paint_col(soft(cx - 0.0016, ez + 0.0017, 0.0007 * gk, 0.0007 * gk), np.array([0.92, 0.92, 0.90]) if gk == 1.0 else np.array([1.0, 1.0, 0.98]), 0.85 if gk == 1.0 else 1.0)
        shade(white * P.step(ez - 0.001, ez + top, ZM) * c.get("lid_shade", 1.0), (0.55, 0.52, 0.52))                        # cień powieki
        lid = stroke(upper, [0.0014, 0.0024, 0.0026, 0.0022, 0.0012], 0.00035)
        paint_col(lid, np.array([0.10, 0.06, 0.05]), 0.92)
        if c.get("lashes"):
            lash = [(x, z + 0.0006) for x, z in upper[1:]] + [(outer[0] + s * 0.004, outer[1] + 0.0028)]
            paint_col(stroke(lash, [0.0010, 0.0022, 0.0022, 0.0018, 0.0006], 0.0003), np.array([0.07, 0.04, 0.03]), 0.9)
        paint_col(stroke(lower, [0.0007, 0.0010, 0.0010, 0.0008, 0.0005], 0.0004), tone * 0.45, 0.8)
        fold = [(x, z + 0.0042) for x, z in upper]
        paint_col(stroke(fold, [0.0006, 0.0014, 0.0014, 0.0010, 0.0005], 0.0006), tone * 0.55, 0.75)

    # Brwi: cień i pojedyncze włoski.
    thick = c.get("brow", 0.0062) * c.get("brow_w", 0.6 if female else 1.0)
    frown = c.get("frown", 0.5)
    brow_col = P.hex_rgb(c.get("brow_hair", c.get("hair", "#2d1e15")))
    for s in (1, -1):
        dz = c.get("brow_shape", (0.0, 0.0005, 0.0030, -0.0012))
        line = mirror([(0.010, FL.BROW_Z + dz[0] - 0.0045 * frown), (0.024, FL.BROW_Z + dz[1]), (0.040, FL.BROW_Z + dz[2]),
                       (0.056, FL.BROW_Z + dz[3])], s)
        m = stroke(line, [thick, thick * 1.05, thick * 0.8, thick * 0.3], 0.0009)
        paint_col(m, brow_col * 0.75, c.get("brow_a", 0.55))
        h = hairs(rng, m, c.get("brow_hairs", 260), 0.0062, lambda x, z, s=s: (0.45 if s > 0 else math.pi - 0.45), 0.00042)
        paint_col(h, brow_col, 0.95)
        height += m * 0.5

    # Usta.
    mz = FL.MOUTH_Z
    w = c.get("mouth_w", 0.023)
    droop = c.get("droop", 0.0012)
    lip = P.hex_rgb(c.get("lip", "#8a5348"))
    lh = c.get("lip_h", 1.0)
    up_l = [(-w, mz - droop), (-w * 0.45, mz + 0.0046 * lh), (-0.003, mz + 0.0058 * lh), (0, mz + 0.0048 * lh),
            (0.003, mz + 0.0058 * lh), (w * 0.45, mz + 0.0046 * lh), (w, mz - droop)]
    mid = [(w, mz - droop), (w * 0.4, mz + 0.0006), (0, mz - 0.0002), (-w * 0.4, mz + 0.0006), (-w, mz - droop)]
    lo_l = [(-w, mz - droop), (-w * 0.45, mz - 0.0062 * lh), (0, mz - 0.0074 * lh), (w * 0.45, mz - 0.0062 * lh),
            (w, mz - droop)]
    paint_col(poly(up_l + mid[1:-1], 0.0006), lip * 0.82, 0.78)
    paint_col(poly(lo_l + mid[1:-1], 0.0008), lip, 0.62)
    paint_col(soft(0, mz - 0.0040, 0.009, 0.0016), np.clip(lip * 1.35, 0, 1), 0.35)
    paint_col(stroke(list(reversed(mid)), [0.0009, 0.0018, 0.0016, 0.0018, 0.0009], 0.00035), np.array([0.13, 0.06, 0.05]), 0.92)

    # Zmarszczki i bruzdy (rysunek i wysokość).
    lines = []
    if age > 0.15:
        for s in (1, -1):
            lines.append((mirror([(0.016, 1.657), (0.026, 1.644), (0.031, 1.630), (0.032, 1.616)], s), 0.0017,
                          min(1.0, 0.35 + age) * c.get("folds", 1.0)))
    if age > 0.4:
        for k, z in enumerate((1.736, 1.747, 1.757)):
            wav = [(x, z + 0.0016 * math.sin(x * 130 + k * 2) - abs(x) * 0.02) for x in (-0.045, -0.025, -0.006, 0.012, 0.03, 0.046)]
            lines.append((wav, 0.0011, (age - 0.3) * (1.0 - 0.25 * k)))
        for s in (1, -1):
            for dz, ang in ((0.004, 0.004), (0.0, -0.001), (-0.004, -0.006)):
                lines.append((mirror([(ex + 0.017, ez + dz), (ex + 0.029, ez + dz + ang)], s), 0.0007, age))
            lines.append((mirror([(ex - 0.012, ez - 0.009), (ex, ez - 0.0135), (ex + 0.013, ez - 0.010)], s), 0.0008, age * 0.8))
            lines.append((mirror([(0.020, mz - 0.006), (0.024, mz - 0.016)], s), 0.0012, age * 0.7))
    if frown > 0.4:
        for s in (1, -1):
            lines.append((mirror([(0.0045, FL.BROW_Z - 0.006), (0.0075, FL.BROW_Z + 0.011)], s), 0.0011, frown * 0.7))
    for pts, width, k in lines:
        m = stroke(pts, [width * 0.4, width, width, width * 0.3], 0.0006)
        paint_col(m, tone * 0.55, 0.62 * k)
        height -= m * 1.0 * k

    # Blizny: jaśniejszy rowek z zaczerwienionym brzegiem.
    for pts in c.get("scars", []):
        edge = stroke(pts, [0.0016, 0.0042, 0.0036, 0.0012], 0.001)
        core_ = stroke(pts, [0.0006, 0.0018, 0.0015, 0.0005], 0.0003)
        shade(edge * 0.8, (0.97, 0.74, 0.72))
        paint_col(core_, np.clip(tone * (1.22 if not pale else 0.55), 0, 1), 0.85)
        height += core_ * 0.8 - edge * 0.3
    if c.get("cracks"):
        for _ in range(9):
            x, z = rng.uniform(-0.055, 0.055), rng.uniform(1.63, 1.76)
            pts = [(x, z)]
            for _k in range(4):
                x, z = x + rng.uniform(-0.006, 0.006), z - rng.uniform(0.002, 0.010)
                pts.append((x, z))
            if any(abs(abs(px) - ex) < 0.016 and abs(pz - ez) < 0.008 for px, pz in pts):
                continue
            m = stroke(pts, [0.0007, 0.0006, 0.0004, 0.0003, 0.0002], 0.0003)
            paint_col(m, np.array([0.30, 0.20, 0.24]), 0.65)
            height -= m * 0.8

    # Zarost, broda i wąsy (pod geometrią brody, żeby nie prześwitywała goła skóra).
    jaw = np.clip(soft(0, 1.605, 0.066, 0.030, 4.0) + soft(0, 1.640, 0.022, 0.006, 4.0), 0, 1)
    jaw *= 1.0 - np.clip(soft(0, mz - 0.001, w * 1.05, 0.0085, 4.0) * 1.3, 0, 1)
    stubble = c.get("stubble", 0.0)
    if stubble:
        shade(jaw * stubble, (0.80, 0.80, 0.84))
        h = hairs(rng, jaw, int(5200 * stubble), 0.0017, lambda x, z: -1.57, 0.00042)
        paint_col(h, hair * 0.6, 0.75)
    if c.get("beard"):
        area = np.clip(soft(0, 1.596, 0.068, 0.030, 4.0) + soft(0, 1.640, 0.026, 0.0055, 4.0), 0, 1)
        area *= 1.0 - np.clip(soft(0, mz - 0.002, w * 0.95, 0.0080, 4.0) * 1.4, 0, 1)
        paint_col(area, hair * 0.7, 0.75)
        h = hairs(rng, area, 2600, 0.009, lambda x, z: -1.57 + x * 9.0, 0.0006)
        paint_col(h, np.clip(hair * 1.35, 0, 1), 0.85)

    # Przepaska na oko: rzemień i skórzana klapka.
    if patch:
        s = patch
        strap = stroke([(s * 0.095, 1.700), (s * 0.048, 1.712), (s * 0.010, 1.729), (-s * 0.035, 1.747), (-s * 0.095, 1.757)],
                       [0.007, 0.0065, 0.006, 0.006, 0.006], 0.0005)
        flap = poly([(s * 0.011, 1.711), (s * 0.030, 1.716), (s * 0.052, 1.711), (s * 0.052, 1.694), (s * 0.040, 1.684),
                     (s * 0.022, 1.685), (s * 0.012, 1.697)], 0.0005)
        cloth = np.array([0.085, 0.062, 0.048]) * (1 + 0.25 * P.noise(rng, 6.0, size=N))[..., None]
        shade(blur(np.maximum(strap, flap), 0.003), (0.72, 0.68, 0.68))
        rgb = rgb + (cloth - rgb) * np.maximum(strap, flap)[..., None]
        paint_col(stroke([(s * 0.015, 1.709), (s * 0.031, 1.713), (s * 0.049, 1.709)], [0.0012], 0.0003), np.array([0.24, 0.18, 0.13]), 0.8)
        height += flap * 1.2 + strap * 0.6

    # Brud, sadza i plamy.
    dirt = c.get("dirt", 0.25)
    grime = P.step(-0.6, 3.6, P.fbm(rng, 90, 5, N)) * dirt * 0.6
    grime *= 0.35 + soft(0, 1.745, 0.07, 0.02) + soft(0.055, 1.652, 0.02, 0.025) + soft(-0.055, 1.652, 0.02, 0.025) + soft(0, 1.60, 0.05, 0.02)
    paint_col(grime, np.array([0.19, 0.14, 0.10]), 0.55)
    freck = P.step(2.1, 2.9, P.noise(rng, 1.6, size=N))
    paint_col(freck * (soft(0, 1.66, 0.06, 0.035) + age * 0.5), tone * 0.6, 0.55)

    if c.get("freckles"):
        spots = P.step(1.2, 2.0, P.noise(rng, 1.8, size=N))
        area = soft(0, 1.668, 0.030, 0.014) + soft(0.040, 1.668, 0.022, 0.016) + soft(-0.040, 1.668, 0.022, 0.016)
        paint_col(spots * np.clip(area, 0, 1), tone * np.array([0.72, 0.55, 0.45]), c["freckles"])
    for x, z, r in c.get("moles", []):
        paint_col(soft(x, z, r, r), np.array([0.18, 0.10, 0.08]), 0.95)

    def small(a):
        img = Image.fromarray((np.clip(a, 0, 1) * 255 + 0.5).astype(np.uint8))
        return np.asarray(img.resize((P.S, P.S), Image.LANCZOS)).astype(float) / 255.0

    alb = small(rgb)
    h = np.asarray(Image.fromarray(height.astype(np.float32), "F").resize((P.S, P.S), Image.BILINEAR))
    # Pory i drobna faktura skóry nakładają się na bruzdy i blizny.
    f1, f2, _ = P.worley(rng, 90, warp=1.5)
    pores = (1.0 - P.step(0.0, 0.25, f2 - f1)) * 0.10 * rough_skin
    normal = P.normal_map(P.gauss(h.astype(float), 1.0) * 1.6 - P.gauss(pores, 0.6) + P.noise(rng, 2.0) * 0.02, 1.5)
    rough = np.full((P.S, P.S), 0.66)
    return alb, normal, rough


def face_texture(c: dict, rng, tile: np.ndarray, tile_m: float) -> tuple:
    """Twarz wtopiona na brzegach w ten sam kafel skóry, którym pokryte są szyja i czaszka."""
    alb, normal, rough = paint(c, rng)
    n = P.S
    u, v = np.meshgrid((np.arange(n) + 0.5) / n, (np.arange(n) + 0.5) / n)
    x = X0 + u * (X1 - X0)
    z = Z1 - v * (Z1 - Z0)
    r = (np.abs(x / 0.082) ** 3.0 + np.abs((z - 1.676) / 0.098) ** 4.0) ** (1 / 3.0)
    alpha = np.clip((1.12 - r) / 0.30, 0, 1)
    alpha = alpha * alpha * (3 - 2 * alpha)
    iu = (((x - X0) / tile_m) % 1.0 * n).astype(int)
    iv = (((Z1 - z) / tile_m) % 1.0 * n).astype(int)
    out = alb * alpha[..., None] + tile[iv, iu] * (1 - alpha[..., None])
    return out, normal, rough


def _scar(*pts):
    return list(pts)


# Cechy postaci (opis wg konceptów: wiek, włosy, blizny, przepaska; kolory dobrane z palety).
CHARACTERS = {
    "bandit": dict(skin="#9a6a50", age=0.35, hair="#2d1e15", iris="#4a3420", frown=0.8, stubble=0.5, dirt=0.5,
                   scars=[_scar((0.050, 1.737), (0.042, 1.722), (0.036, 1.712), (0.032, 1.705))]),
    "rogue": dict(skin="#8c6a58", age=0.2, hair="#1b1410", iris="#5a6258", frown=0.7, open=0.82, slant=0.0022, tired=0.7,
                  brow=0.0048, dirt=0.55, gaunt=0.9),
    "thug": dict(skin="#a2735c", age=0.45, hair="#3a2a20", iris="#3c2c1e", frown=1.0, brow=0.0078, stubble=0.9, open=0.8,
                 droop=0.0035, mouth_w=0.027, dirt=0.6,
                 scars=[_scar((-0.052, 1.730), (-0.036, 1.712), (-0.030, 1.690), (-0.026, 1.672)),
                        _scar((0.018, 1.652), (0.030, 1.640), (0.040, 1.628), (0.046, 1.614)),
                        _scar((-0.012, 1.690), (0.002, 1.682), (0.008, 1.678), (0.014, 1.672))]),
    "bogumil": dict(skin="#a5765a", age=0.75, hair="#8a847c", iris="#56646a", frown=0.8, beard=True, dirt=0.2,
                    scars=[_scar((0.030, 1.750), (0.027, 1.730), (0.022, 1.716), (0.018, 1.708))]),
    "radek": dict(skin="#966449", age=0.45, hair="#33241a", iris="#4e3a24", frown=0.8, stubble=0.95, eyepatch=-1,
                  dirt=0.5, scars=[_scar((0.006, 1.690), (0.014, 1.680), (0.022, 1.676), (0.030, 1.668)),
                                   _scar((0.020, 1.638), (0.024, 1.630), (0.027, 1.622), (0.030, 1.616))]),
    "milosz": dict(skin="#ac8068", age=0.08, hair="#231a14", iris="#515b56", frown=0.55, stubble=0.15, slant=0.0016,
                   dirt=0.2, brow=0.0058),
    "dobromir": dict(skin="#ac7a62", age=0.5, hair="#4a3a2e", iris="#48504c", frown=1.0, brow=0.0075, stubble=0.55,
                     droop=0.0036, mouth_w=0.028, open=0.82, dirt=0.3,
                     scars=[_scar((-0.008, 1.686), (0.000, 1.680), (0.007, 1.678), (0.012, 1.673))]),
    "jagna": dict(skin="#a5836c", age=1.0, female=True, hair="#9c968c", brow_hair="#8f8a80", iris="#76848a", frown=0.6,
                  lip="#80554e", droop=0.0028, tired=0.6, gaunt=1.0, dirt=0.2,
                  scars=[_scar((-0.040, 1.690), (-0.037, 1.676), (-0.036, 1.664), (-0.033, 1.655))]),
    "wojtek": dict(skin="#a06e54", age=0.55, hair="#6e5134", iris="#566050", frown=0.35, beard=True, tired=0.5, dirt=0.55),
    "zygfryd": dict(skin="#a4765c", age=0.85, hair="#9a958c", iris="#4c3828", frown=0.7, beard=True, dirt=0.25,
                    scars=[_scar((-0.050, 1.668), (-0.044, 1.654), (-0.040, 1.646), (-0.034, 1.638))]),
    "sulimir": dict(skin="#a49a92", age=0.55, hair="#3a3438", brow_hair="#4a4248", iris="#2a1c1c", frown=0.75, pale=True,
                    lip="#6e5a60", gaunt=1.0, tired=1.0, brow=0.0035, cracks=True, dirt=0.15),
    "jarek": dict(skin="#a3724f", age=0.2, hair="#54391f", iris="#4a5a62", frown=0.35, stubble=0.8, droop=-0.0018,
                  dirt=0.3, scars=[_scar((0.044, 1.742), (0.036, 1.730), (0.030, 1.720), (0.026, 1.712)),
                                   _scar((0.028, 1.744), (0.038, 1.732), (0.042, 1.724), (0.046, 1.716)),
                                   _scar((-0.020, 1.690), (-0.008, 1.682), (0.004, 1.678), (0.010, 1.674))]),
}
