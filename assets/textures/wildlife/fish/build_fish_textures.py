#!/usr/bin/env python3
"""Tekstury ryb rzecznych (umowa: claude/ryby.md): pstrag, lipien, strzebla.

Wszystko rysowane od zera (numpy + PIL): żadnych pikseli ze zdjęć, konceptów ani atlasów.
Rzut z boku: x = U (0 nos, 1 koniec ogona), y = (0,5 - V) * 0,5 długości ryby, więc piksele są kwadratowe.
Wynik: <id>_albedo.png (RGBA), <id>_normal.png (OpenGL, Y+), <id>_roughness.png (szarość).
Użycie: python3 build_fish_textures.py [id ...]   (ten sam wynik przy każdym uruchomieniu)
"""
import os
import sys

import numpy as np
from PIL import Image

OUT = os.path.dirname(os.path.abspath(__file__))
W, H = 2048, 1024                      # płótno robocze; zapis pomniejszony
X, Y = np.meshgrid((np.arange(W) + 0.5) / W, 0.25 - (np.arange(H) + 0.5) / H * 0.5)
X = X.astype(np.float32)
Y = Y.astype(np.float32)


# --- narzędzia -------------------------------------------------------------------------------------------------

def rgb(*c):
    return np.array(c, np.float32)


def smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def mix(a, b, m):
    """Mieszanie koloru (…,3) lub skalara maską m."""
    if np.ndim(a) == 3 or np.ndim(b) == 3 or np.shape(b) == (3,):
        m = np.asarray(m)[..., None]
    return a * (1.0 - m) + b * m


def curve(points, x, blur=0.006):
    """Gładka krzywa przez punkty (x, y): łamana wygładzona splotem."""
    pts = np.array(points, np.float64)
    g = np.linspace(-0.2, 1.2, 5601)
    v = np.interp(g, pts[:, 0], pts[:, 1])
    if blur > 0:
        r = np.arange(-200, 201) * (g[1] - g[0])
        k = np.exp(-0.5 * (r / blur) ** 2)
        v = np.convolve(np.pad(v, 200, mode="edge"), k / k.sum(), mode="valid")
    return np.interp(x, g, v).astype(np.float32)


def blur(img, sigma):
    """Rozmycie Gaussa (piksele płótna) przez FFT."""
    fy = np.fft.fftfreq(img.shape[0])[:, None]
    fx = np.fft.rfftfreq(img.shape[1])[None, :]
    k = np.exp(-2.0 * (np.pi * sigma) ** 2 * (fx ** 2 + fy ** 2))
    return np.fft.irfft2(np.fft.rfft2(img) * k, img.shape).astype(np.float32)


def noise(rng, scale, u=None, v=None, octaves=3):
    """Szum wartości 0..1; scale = liczba komórek na długość ryby."""
    u = X if u is None else u
    v = Y if v is None else v
    out = np.zeros(np.shape(u), np.float32)
    amp, total = 1.0, 0.0
    for _ in range(octaves):
        g = rng.random((64, 64)).astype(np.float32)
        a, b = u * scale + 7.3, v * scale + 31.7
        i, j = np.floor(a).astype(int), np.floor(b).astype(int)
        f, h = a - i, b - j
        f, h = f * f * (3 - 2 * f), h * h * (3 - 2 * h)
        p = lambda di, dj: g[(j + dj) % 64, (i + di) % 64]
        out += amp * ((p(0, 0) * (1 - f) + p(1, 0) * f) * (1 - h) + (p(0, 1) * (1 - f) + p(1, 1) * f) * h)
        total += amp
        amp *= 0.5
        scale *= 2.03
    return out / total


def scatter(rng, n, box, dist, accept):
    """Punkty o odstępie co najmniej dist (losowanie z odrzucaniem)."""
    pts = []
    for _ in range(n * 60):
        if len(pts) >= n:
            break
        p = np.array([rng.uniform(box[0], box[1]), rng.uniform(box[2], box[3])])
        if accept(p) and all(np.hypot(*(p - q)) > dist for q in pts):
            pts.append(p)
    return pts


def spot_field(rng, pts, radii, ya, warp=0.35):
    """ya = wysokość rozwinięta na obłym przekroju. Odległość do najbliższej plamki w jej promieniach (1 = brzeg); brzegi nierówne."""
    d = np.full(X.shape, 9.0, np.float32)
    wob = (noise(rng, 70.0, octaves=2) - 0.5) * 2.0 * warp
    for (px, py), r in zip(pts, radii):
        k = r * 4.0
        x0, x1 = int((px - k) * W), int((px + k) * W) + 1
        sl = (slice(None), slice(max(x0, 0), max(x1, 0)))
        a = rng.uniform(0.8, 1.2)
        e = np.hypot((X[sl] - px) * a, (ya[sl] - py) / a) / r
        d[sl] = np.minimum(d[sl], e + wob[sl])
    return d


def segments(path):
    """Odległość do łamanej i położenie 0..1 wzdłuż niej."""
    best = np.full(X.shape, 9.0, np.float32)
    where = np.zeros(X.shape, np.float32)
    p = np.array(path, np.float32)
    for i in range(len(p) - 1):
        a, b = p[i], p[i + 1]
        d = b - a
        t = np.clip(((X - a[0]) * d[0] + (Y - a[1]) * d[1]) / (d @ d), 0, 1)
        e = np.hypot(X - a[0] - t * d[0], Y - a[1] - t * d[1])
        m = e < best
        best = np.where(m, e, best)
        where = np.where(m, (i + t) / (len(p) - 1), where)
    return best, where


def arc(points, n=24):
    """Łamana wygładzona (Catmull-Rom) do rysowania krawędzi."""
    p = np.array(points, np.float64)
    p = np.vstack([2 * p[0] - p[1], p, 2 * p[-1] - p[-2]])
    out = []
    for i in range(1, len(p) - 2):
        for t in np.linspace(0, 1, n, endpoint=False):
            a, b, c, d = p[i - 1:i + 3]
            out.append(0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t
                              + (3 * b - a - 3 * c + d) * t ** 3))
    out.append(p[-2])
    return np.array(out)


def fill_outside(col, mask):
    """Rozlanie kolorów poza rysunek (piramida), żeby mipmapy i drobne zmiany kształtu nie łapały pustki."""
    levels = [(col * mask[..., None], mask)]
    while min(levels[-1][1].shape) > 1:
        c, m = levels[-1]
        c = c.reshape(c.shape[0] // 2, 2, c.shape[1] // 2, 2, c.shape[2]).sum((1, 3))
        m = m.reshape(m.shape[0] // 2, 2, m.shape[1] // 2, 2).sum((1, 3))
        s = np.maximum(m, 1.0)
        levels.append((c / s[..., None], m / s))
    c, m = levels[-1]
    out = c / np.maximum(m, 1e-6)[..., None]
    for c, m in reversed(levels[:-1]):
        up = out.repeat(2, 0).repeat(2, 1)
        out = c + up * (1.0 - m[..., None])
    return out


# --- łuski i płetwy --------------------------------------------------------------------------------------------

def scales(s, r):
    """Zachodzące łuski w układzie (s wzdłuż, r w poprzek, komórka = 1): wysokość, brzeg 0..1, losowość."""
    R = 0.86
    height = np.zeros(X.shape, np.float32)
    edge = np.zeros(X.shape, np.float32)
    rnd = np.zeros(X.shape, np.float32)
    best = np.full(X.shape, 1e9, np.float32)
    k0 = np.floor(r)
    for dk in (-1, 0, 1):
        k = k0 + dk
        off = np.mod(k, 2) * 0.5
        i0 = np.floor(s - off)
        for di in (-1, 0, 1):
            ci = i0 + di + off
            a, b = s - ci, r - k - 0.5
            d = np.hypot(a, b) / R
            m = (d < 1.0) & (ci < best)      # łuska bliżej głowy leży na wierzchu
            best = np.where(m, ci, best)
            height = np.where(m, 0.45 + 0.55 * a / R, height)
            edge = np.where(m, d, edge)
            rnd = np.where(m, np.mod(np.sin(ci * 12.9898 + k * 78.233) * 43758.5, 1.0), rnd)
    return height, edge, rnd


class Fin:
    """Płetwa między krzywą nasady a krzywą końców promieni; każdy piksel dostaje (u wzdłuż nasady, v do końca)."""

    def __init__(self, base, tip, rays, margin=0.22):
        self.rays = rays
        b, t = arc(base, 40), arc(tip, 40)
        g = np.linspace(-0.08, 1.08, 1700)
        q = np.linspace(-0.12, 1.0 + margin, 1000)[:, None]

        def at(p):
            f = np.linspace(0, 1, len(p))
            return np.stack([np.interp(g, f, p[:, k]) + (np.clip(g, None, 0) * (p[1, k] - p[0, k])
                             + np.clip(g - 1, 0, None) * (p[-1, k] - p[-2, k])) * (len(p) - 1) for k in (0, 1)], -1)

        pb, pt = at(b), at(t)
        px = pb[None, :, 0] * (1 - q) + pt[None, :, 0] * q
        py = pb[None, :, 1] * (1 - q) + pt[None, :, 1] * q
        ix = np.floor(px * W).astype(int)
        iy = np.floor((0.25 - py) * 2 * H).astype(int)
        ok = (ix >= 0) & (ix < W) & (iy >= 0) & (iy < H)
        gg = np.broadcast_to(g, px.shape)
        qq = np.broadcast_to(q, px.shape)
        idx = (iy * W + ix)[ok]
        cnt = np.bincount(idx, minlength=W * H).astype(np.float32).reshape(H, W)
        n = np.maximum(cnt, 1)
        self.u = (np.bincount(idx, gg[ok], W * H).reshape(H, W) / n).astype(np.float32)
        self.v = (np.bincount(idx, qq[ok], W * H).reshape(H, W) / n).astype(np.float32)
        self.hit = cnt > 0
        # dziury próbkowania: średnia z sąsiadów
        for _ in range(2):
            c = np.zeros_like(cnt)
            su, sv = np.zeros_like(cnt), np.zeros_like(cnt)
            for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0)):
                h = np.roll(self.hit, (dy, dx), (0, 1))
                c += h
                su += np.roll(self.u, (dy, dx), (0, 1)) * h
                sv += np.roll(self.v, (dy, dx), (0, 1)) * h
            m = ~self.hit & (c >= 3)
            self.u = np.where(m, su / np.maximum(c, 1), self.u)
            self.v = np.where(m, sv / np.maximum(c, 1), self.v)
            self.hit |= m
        self.inside = self.hit & (self.v <= 1.0) & (self.u >= -0.005) & (self.u <= 1.005)

    def ray_mask(self):
        """Promienie: pojedyncze u nasady, rozwidlone ku końcowi, człony poprzeczne."""
        f = self.u * self.rays
        c = np.abs(f - np.floor(f) - 0.5)
        split = np.clip(self.v - 0.4, 0, 1) * 0.38
        w = 0.17 - 0.07 * np.clip(self.v, 0, 1)
        ray = 1.0 - smooth(w * 0.5, w * 1.5, np.abs(c - split))
        joints = 0.5 + 0.5 * np.cos(self.v * 2 * np.pi * 16.0)
        return ray * (0.82 + 0.18 * joints * smooth(0.2, 0.5, self.v))


# --- gatunki ---------------------------------------------------------------------------------------------------

# Obrys, oko, wieczko, pysk i płetwy zmierzone na siatkach z assets/models/wildlife/fish (ułamki długości ryby).
# profile: (x, góra, dół); eye: (x, y, promień); gill: (x u góry, wysunięcie łuku); mouth: (y nosa, x i y kącika).
SPECIES = {
    "pstrag": dict(
        size=(1024, 512), seed=2101, ped=.882, cap=.022,
        profile=[(0, .004, -.016), (.012, .014, -.025), (.04, .031, -.041), (.08, .047, -.056), (.13, .062, -.070),
                 (.18, .074, -.081), (.22, .082, -.088), (.30, .094, -.099), (.38, .100, -.104), (.47, .098, -.102),
                 (.56, .088, -.092), (.65, .071, -.075), (.73, .055, -.057), (.80, .045, -.045), (.85, .042, -.042),
                 (.882, .042, -.042)],
        eye=(.080, .013, .0165), gill=(.196, .034), mouth=(-.010, .112, -.034),
        scale_len=.0092, rows=17, scale_k=1.0,
        fins=dict(
            tail=dict(base=[(.868, .039), (.868, .0), (.868, -.039)],
                      tip=[(.978, .112), (1., .092), (.990, .055), (.977, .020), (.977, -.020), (.990, -.055),
                           (1., -.092), (.978, -.112)], rays=21),
            dorsal=dict(base=[(.405, .094), (.48, .091), (.555, .083)],
                        tip=[(.432, .128), (.452, .176), (.490, .177), (.532, .162), (.566, .143), (.590, .124)], rays=13),
            adipose=dict(base=[(.700, .055), (.714, .052), (.728, .050)],
                         tip=[(.716, .076), (.738, .089), (.756, .078)], rays=0),
            anal=dict(base=[(.655, -.068), (.695, -.060), (.735, -.050)],
                      tip=[(.690, -.120), (.712, -.142), (.740, -.133), (.764, -.108)], rays=11),
            pelvic=dict(base=[(.500, -.090), (.515, -.086), (.530, -.082)],
                        tip=[(.536, -.134), (.570, -.140), (.592, -.127), (.588, -.106)], rays=9),
            pectoral=dict(base=[(.236, -.086), (.250, -.084), (.264, -.081)],
                          tip=[(.282, -.134), (.319, -.144), (.349, -.133), (.340, -.113)], rays=12),
        )),
    "lipien": dict(
        size=(1024, 512), seed=2202, ped=.860, cap=.022,
        profile=[(0, -.004, -.020), (.011, .009, -.026), (.036, .027, -.037), (.07, .045, -.050), (.11, .062, -.062),
                 (.15, .075, -.071), (.19, .086, -.079), (.27, .098, -.089), (.34, .099, -.093), (.43, .092, -.091),
                 (.53, .079, -.082), (.63, .062, -.066), (.71, .047, -.050), (.78, .036, -.037), (.83, .032, -.032),
                 (.86, .033, -.033)],
        eye=(.066, .011, .0165), gill=(.160, .030), mouth=(-.018, .062, -.029),
        scale_len=.0118, rows=11, scale_k=1.05,
        fins=dict(
            tail=dict(base=[(.848, .030), (.848, .0), (.848, -.030)],
                      tip=[(.982, .116), (1., .106), (.968, .058), (.938, .018), (.938, -.018), (.968, -.058),
                           (1., -.106), (.982, -.116)], rays=21),
            dorsal=dict(base=[(.285, .092), (.405, .088), (.525, .074)],
                        tip=[(.292, .128), (.325, .172), (.375, .193), (.435, .205), (.500, .213), (.560, .203),
                             (.588, .162), (.560, .112)], rays=22),
            adipose=dict(base=[(.690, .045), (.702, .043), (.715, .040)],
                         tip=[(.704, .064), (.724, .075), (.740, .065)], rays=0),
            anal=dict(base=[(.640, -.058), (.678, -.052), (.715, -.043)],
                      tip=[(.668, -.108), (.690, -.125), (.718, -.113), (.738, -.088)], rays=12),
            pelvic=dict(base=[(.440, -.084), (.454, -.080), (.468, -.077)],
                        tip=[(.480, -.130), (.515, -.137), (.539, -.123), (.530, -.101)], rays=10),
            pectoral=dict(base=[(.198, -.074), (.210, -.071), (.222, -.069)],
                          tip=[(.242, -.122), (.276, -.132), (.300, -.118), (.288, -.101)], rays=13),
        )),
    "strzebla": dict(
        size=(512, 256), seed=2303, ped=.855, cap=.0,
        profile=[(0, .004, -.018), (.022, .028, -.036), (.08, .056, -.058), (.14, .072, -.071), (.20, .081, -.080),
                 (.32, .088, -.090), (.44, .084, -.087), (.56, .070, -.072), (.68, .052, -.053), (.78, .040, -.040),
                 (.855, .036, -.036)],
        eye=(.080, .014, .024), gill=(.180, .030), mouth=(-.006, .048, -.020),
        scale_len=.0155, rows=8, scale_k=.55, relief=2.6,   # mała tekstura gubi relief przy pomniejszeniu
        fins=dict(
            tail=dict(base=[(.835, .034), (.835, .0), (.835, -.034)],
                      tip=[(.985, .108), (1., .090), (.945, 0), (1., -.090), (.985, -.108)], rays=17),
            dorsal=dict(base=[(.490, .074), (.54, .067), (.590, .060)],
                        tip=[(.545, .166), (.590, .150), (.640, .098)], rays=9),
            anal=dict(base=[(.600, -.060), (.645, -.053), (.690, -.046)],
                      tip=[(.650, -.146), (.690, -.132), (.730, -.080)], rays=9),
            pelvic=dict(base=[(.455, -.078), (.467, -.075), (.480, -.072)],
                        tip=[(.509, -.134), (.530, -.119), (.548, -.102)], rays=7),
            pectoral=dict(base=[(.225, -.074), (.237, -.072), (.250, -.070)],
                          tip=[(.291, -.140), (.331, -.118), (.318, -.100)], rays=10),
        )),
}


def paint_body(sp, cfg, rng, B):
    """Barwa ciała (bez głowy szczegółowej); B: s, t, r, łuski itd. Zwraca kolor i dopisuje maski do B."""
    t = B["t"]
    n1, n2 = noise(rng, 9.0), noise(rng, 34.0)
    tt = t + (n1 - 0.5) * 0.22 + (n2 - 0.5) * 0.10         # nierówne granice stref
    body = B["body_x"]
    ya = B["ya"]
    if sp == "pstrag":
        back, upper = rgb(.285, .260, .165), rgb(.420, .365, .215)
        flank, low, belly = rgb(.590, .490, .280), rgb(.705, .610, .410), rgb(.800, .745, .615)
        c = mix(np.broadcast_to(belly, X.shape + (3,)), low, smooth(-.92, -.62, tt))
        c = mix(c, flank, smooth(-.62, -.15, tt))
        c = mix(c, upper, smooth(.05, .50, tt))
        c = mix(c, back, smooth(.45, .86, tt))
        c = c * (0.90 + 0.20 * n2)[..., None]
        # wężykowate cętki grzbietu
        worm = smooth(.52, .60, noise(rng, 46.0, v=ya, octaves=2)) * smooth(.45, .8, t)
        c = mix(c, back * 0.62, worm * 0.55)
        # słabe plamy młodociane na boku
        parr = np.cos((X - .24) * 2 * np.pi / .072) * 0.5 + 0.5
        c = mix(c, upper * 0.85, smooth(.45, .95, parr) * np.exp(-(t / .42) ** 2) * smooth(.24, .32, X) * 0.22)

        def ok_black(p):
            tn = p[1] / B["half"][int(np.clip(p[0], 0, .999) * W)]   # kąt na przekroju: 1,57 = szczyt grzbietu
            return -.12 < tn < 1.42 and (p[0] > .135 or tn > .35) and rng.random() < smooth(-.35, .45, tn) and \
                (p[0] < .62 or rng.random() < .55)

        def ok_red(p):
            tn = p[1] / B["half"][int(np.clip(p[0], 0, .999) * W)]   # kąt na przekroju: 1,57 = szczyt grzbietu
            return -.42 < tn < .22

        red = scatter(rng, 21, (.235, .82, -.05, .03), .030, ok_red)
        black = [p for p in scatter(rng, 112, (.05, .86, -.02, .15), .0185, ok_black)
                 if all(np.hypot(*(p - q)) > .022 for q in red)
                 and np.hypot(p[0] - cfg["eye"][0], p[1] - cfg["eye"][1]) > .030]
        db = spot_field(rng, black, [rng.uniform(.0036, .0082) for _ in black], ya)
        dr = spot_field(rng, red, [rng.uniform(.0052, .0076) for _ in red], ya)
        halo = rgb(.745, .665, .465)
        side = .45 + .55 * smooth(.95, .55, t)
        c = mix(c, halo, (1 - smooth(1.35, 2.05, db)) * 0.46 * side)
        c = mix(c, rgb(.075, .062, .050), (1 - smooth(.80, 1.18, db)) * 0.94)
        c = mix(c, rgb(.775, .735, .600), (1 - smooth(1.45, 2.15, dr)) * 0.80)
        c = mix(c, rgb(.610, .165, .085), (1 - smooth(.82, 1.18, dr)) * 0.95)
    elif sp == "lipien":
        back, upper = rgb(.265, .290, .300), rgb(.400, .425, .440)
        flank, low, belly = rgb(.560, .570, .585), rgb(.690, .685, .670), rgb(.815, .800, .760)
        c = mix(np.broadcast_to(belly, X.shape + (3,)), low, smooth(-.92, -.60, tt))
        c = mix(c, flank, smooth(-.62, -.10, tt))
        c = mix(c, upper, smooth(.10, .55, tt))
        c = mix(c, back, smooth(.50, .88, tt))
        c = c * (0.92 + 0.16 * n2)[..., None]
        # fioletowy i lekko złoty połysk
        c = mix(c, rgb(.470, .415, .560), np.exp(-((tt - .22) / .34) ** 2) * (.25 + .45 * n1))
        c = mix(c, rgb(.620, .545, .370), np.exp(-((tt + .74) / .13) ** 2) * .38 * body)
        # ciemne smugi między rzędami łusek
        line = np.abs(B["r"] - np.floor(B["r"]) - .5) * 2.0
        c = mix(c, back, smooth(.55, 1.0, line) * .30 * smooth(-.6, .1, t) * body)

        def ok(p):
            tn = p[1] / B["half"][int(np.clip(p[0], 0, .999) * W)]   # kąt na przekroju: 1,57 = szczyt grzbietu
            return -.30 < tn < .72 and rng.random() < smooth(.60, .18, p[0])

        pts = scatter(rng, 24, (.185, .60, -.035, .06), .022, ok)
        d = spot_field(rng, pts, [rng.uniform(.0032, .0052) for _ in pts], ya, .3)
        c = mix(c, rgb(.075, .070, .085), (1 - smooth(.8, 1.2, d)) * .92)
    else:
        back, upper = rgb(.310, .285, .185), rgb(.420, .380, .240)
        flank, belly = rgb(.640, .570, .390), rgb(.825, .790, .690)
        c = mix(np.broadcast_to(belly, X.shape + (3,)), flank, smooth(-.62, -.12, tt))
        c = mix(c, upper, smooth(.18, .52, tt))
        c = mix(c, back, smooth(.50, .85, tt))
        # złota smuga nad ciemnym pasem
        c = mix(c, rgb(.720, .600, .310), np.exp(-((t - .34) / .10) ** 2) * .55 * smooth(.12, .22, X))
        # ciemny pas: ciągły z tyłu, z przodu rozpada się na plamy
        blot = np.cos((X + (n1 - .5) * .03) * 2 * np.pi / .058) * .5 + .5
        width = (.17 + .15 * blot) * (1.0 + .45 * smooth(.6, .85, X))
        band = 1 - smooth(.75, 1.25, np.abs(t - .04 + (n2 - .5) * .10) / width)
        band *= mix(.55 + .45 * blot, 1.0, smooth(.45, .72, X)) * smooth(.085, .13, X)
        c = mix(c, rgb(.115, .100, .070), band * .88)
        # plamisty grzbiet
        mot = smooth(.50, .60, noise(rng, 30.0, v=ya, octaves=2)) * smooth(.30, .55, t)
        c = mix(c, rgb(.125, .115, .070), mot * .72)
        bars = smooth(.45, .9, np.cos((X + (n1 - .5) * .05) * 2 * np.pi / .066) * .5 + .5) * smooth(.62, .9, t)
        c = mix(c, rgb(.120, .110, .070), bars * .55)
        c = mix(c, rgb(.085, .075, .060), np.exp(-(((X - cfg["ped"] + .006) / .016) ** 2 + (Y / .015) ** 2)) * .85)
    return c


def paint_head(sp, cfg, rng, B, c, h, rough):
    """Głowa: wieczko skrzelowe, policzek, pysk, nozdrze, oko."""
    ex, ey, er = cfg["eye"]
    g = sum(cfg["gill"])
    half = float(np.interp(g - .02, X[0], B["half"]))
    mid = float(np.interp(g - .02, X[0], B["mid"]))
    at = lambda x, t: (x, mid + t * half)
    head = B["head"]
    tint = dict(pstrag=rgb(.430, .370, .215), lipien=rgb(.430, .440, .455), strzebla=rgb(.430, .385, .235))[sp]
    cheek = dict(pstrag=rgb(.645, .550, .345), lipien=rgb(.660, .655, .650), strzebla=rgb(.690, .620, .440))[sp]
    dark = dict(pstrag=rgb(.150, .125, .070), lipien=rgb(.150, .160, .175), strzebla=rgb(.150, .130, .080))[sp]
    t = B["t"]
    c = mix(c, mix(np.broadcast_to(cheek, c.shape), tint, smooth(-.1, .55, t)),
            head * smooth(-.85, -.45, t) * smooth(.80, .45, t) * .62)
    # brzeg wieczka i jego cień na barku
    edge = np.array([(g - cfg["gill"][1] * q * q, np.interp(g, X[0], B["mid"]) + q * np.interp(g, X[0], B["half"]))
                     for q in np.linspace(.84, -.90, 60)])
    d, w = segments(edge)
    behind = smooth(-.0005, .0015, X - np.interp(Y[:, 0], edge[::-1, 1], edge[::-1, 0])[:, None].astype(np.float32))
    ends = smooth(0, .12, w) * smooth(1, .88, w)
    c = mix(c, dark * .55, np.exp(-(d / .0042) ** 2) * behind * ends * .85)
    c = mix(c, dark, np.exp(-(d / .013) ** 2) * behind * ends * .40)
    c = mix(c, cheek * 1.12, np.exp(-((d - .0035) / .0028) ** 2) * (1 - behind) * ends * .45)
    h += (1 - smooth(0, .006, d)) * (1 - behind) * ends * 2.2 - np.exp(-(d / .003) ** 2) * behind * ends * 2.5
    # wieczko przednie i promienie podskrzelowe
    pre, w = segments(arc([at(g - .083, .42), at(g - .072, .0), at(g - .080, -.42), at(g - .110, -.66)]))
    e2 = smooth(0, .15, w) * smooth(1, .8, w)
    c = mix(c, dark, np.exp(-(pre / .0022) ** 2) * e2 * .50)
    h -= np.exp(-(pre / .0025) ** 2) * e2 * 1.3
    sub, w = segments(arc([at(g - .062, -.10), at(g - .040, -.22), at(g - .016, -.30)]))
    c = mix(c, dark, np.exp(-(sub / .0018) ** 2) * .38)
    h -= np.exp(-(sub / .002) ** 2) * .8
    if sp == "pstrag":         # ciemna plama na wieczku
        c = mix(c, rgb(.09, .075, .055), np.exp(-(((X - .150) / .008) ** 2 + ((Y - .014) / .009) ** 2) ** 2) * .85)
    # połysk wieczka
    c = mix(c, mix(np.broadcast_to(cheek * 1.15, c.shape), rgb(.55, .50, .62), .35 if sp == "lipien" else .0),
            np.exp(-(((X - g + .040) / .024) ** 2 + ((Y + .004) / .022) ** 2)) * .35)
    # pysk
    y0, ml, y1 = cfg["mouth"]
    drop = y0 - y1
    mouth, w = segments(arc([(-.004, y0 - .001), (ml * .35, y0 - drop * .32), (ml * .72, y0 - drop * .70), (ml, y0 - drop)]))
    c = mix(c, dark * .45, np.exp(-(mouth / .0021) ** 2) * smooth(1.0, .9, w) * .92)
    lip, w = segments(arc([(.004, y0 + .004), (ml * .4, y0 - drop * .15), (ml, y0 - drop * .72)]))
    c = mix(c, tint * 1.18, np.exp(-(lip / .0030) ** 2) * .40)
    h += np.exp(-(lip / .0035) ** 2) * 1.0 - np.exp(-(mouth / .0024) ** 2) * 2.4
    # nozdrze
    nx = ex * .52
    ny = float(np.interp(nx, X[0], B["mid"] + B["half"] * .42))
    c = mix(c, dark * .5, np.exp(-(((X - nx) / .0032) ** 2 + ((Y - ny) / .0022) ** 2)) * .85)
    # oko: oprawa, złota tęczówka, czarna źrenica, błysk rogówki
    q = np.hypot(X - ex, Y - ey) / er
    ang = np.arctan2(Y - ey, X - ex)
    c = mix(c, dark * .8, np.exp(-((q - 1.06) / .15) ** 2) * .80)
    iris = dict(pstrag=rgb(.700, .530, .215), lipien=rgb(.690, .600, .330), strzebla=rgb(.735, .660, .430))[sp]
    fib = .88 + .12 * np.cos(ang * 26 + 3 * noise(rng, 60.0, octaves=1))
    ic = iris * (fib * (1.12 - .42 * smooth(.62, 1.0, q)) * (1 - .38 * smooth(.2, .9, (Y - ey) / er)))[..., None]
    m = 1 - smooth(.95, 1.03, q)
    c = c * (1 - m[..., None]) + ic * m[..., None]
    pup = np.hypot(X - ex + (.10 * er if sp == "lipien" else 0), Y - ey) / er
    if sp == "lipien":         # źrenica lipienia zwęża się ku przodowi
        pup = pup - .16 * np.clip(-np.cos(ang), 0, 1) ** 6
    c = mix(c, rgb(.018, .018, .020), 1 - smooth(.50, .58, pup))
    c = mix(c, rgb(.86, .87, .85), np.exp(-(((X - ex + .28 * er) / (.15 * er)) ** 2 + ((Y - ey - .34 * er) / (.13 * er)) ** 2)) * .75)
    h = h * (1 - m) + m * (3.2 * np.sqrt(np.clip(1 - (q * .9) ** 2, 0, 1)) + 1.0)
    rough = rough * (1 - m) + .07 * m
    return c, h, rough


def paint_fin(sp, name, f, rng, dark_back):
    """Kolor, alfa, wysokość i chropowatość jednej płetwy."""
    u, v = f.u, np.clip(f.v, 0, 1.3)
    base = dict(
        pstrag=dict(tail=(.415, .345, .215), dorsal=(.450, .385, .240), adipose=(.455, .360, .210),
                    anal=(.560, .440, .270), pelvic=(.580, .455, .280), pectoral=(.565, .455, .280)),
        lipien=dict(tail=(.400, .395, .430), dorsal=(.435, .405, .440), adipose=(.440, .430, .460),
                    anal=(.480, .450, .475), pelvic=(.560, .500, .480), pectoral=(.620, .580, .480)),
        strzebla=dict(tail=(.545, .485, .330), dorsal=(.530, .470, .310), anal=(.640, .570, .420),
                      pelvic=(.660, .590, .440), pectoral=(.640, .570, .410)),
    )[sp][name]
    col = np.broadcast_to(rgb(*base), X.shape + (3,)) * (0.92 + .16 * noise(rng, 30.0, octaves=2))[..., None]
    if f.rays == 0:            # płetwa tłuszczowa: mięsista, bez promieni
        if sp == "pstrag":
            col = mix(col, rgb(.530, .205, .120), smooth(.50, .85, v))
        return col, np.full(X.shape, .85, np.float32), v * 1.2, np.full(X.shape, .34, np.float32)
    ray = f.ray_mask()
    dark_ray = name in ("tail", "dorsal")
    col = mix(col, rgb(*base) * (.52 if dark_ray else .72), ray * .62)
    col = mix(col, rgb(*base) * 1.22, (1 - ray) * .22 * smooth(.2, .8, v))
    edge = smooth(.80, 1.0, v)
    lead = 1 - smooth(.030, .060, u)
    if sp == "pstrag":
        if name == "dorsal":
            pts_u = (u * 6.0 + np.floor(v * 4.2) * .5)
            q = np.hypot((pts_u - np.floor(pts_u) - .5) * 1.1, (v * 4.2 - np.floor(v * 4.2) - .5) * 1.25)
            q += (noise(rng, 80.0, octaves=1) - .5) * .16
            col = mix(col, rgb(.090, .070, .050), (1 - smooth(.20, .30, q)) * smooth(.98, .85, v) * .85)
        if name in ("anal", "pelvic", "dorsal"):          # jasny brzeg natarcia z ciemną linią
            col = mix(col, rgb(.150, .110, .070), np.exp(-((u - .10) / .035) ** 2) * .55)
            col = mix(col, rgb(.830, .790, .680), lead * (.30 if name == "dorsal" else .80))
        if name == "tail":
            col = mix(col, rgb(.235, .170, .090), edge * .55)
            col = mix(col, rgb(.500, .270, .160), np.maximum(1 - smooth(.02, .09, u), smooth(.91, .98, u)) * .55)
    elif sp == "lipien":
        if name == "dorsal":   # pręgi: rzędy ciemnych i czerwonych plam, czerwony brzeg
            row = v * 5.2 - .15
            k = row - np.floor(row) - .5
            band = 1 - smooth(.16, .32, np.abs(k) + (noise(rng, 60.0, octaves=1) - .5) * .12)
            cell = (.30 + .70 * (1 - ray)) * (.55 + .45 * smooth(.35, .55, noise(rng, 38.0, octaves=1)))
            band = band * cell * smooth(.10, .20, v)
            red = np.mod(np.floor(row), 2)
            col = mix(col, rgb(.170, .135, .190), band * (1 - red) * .82)
            col = mix(col, rgb(.430, .215, .220), band * red * .62)
            col = mix(col, rgb(.490, .235, .205), smooth(.90, .98, v) * .70)
        if name == "pelvic":
            col = mix(col, rgb(.330, .255, .345), smooth(.2, .7, np.cos(u * 2 * np.pi * 4) * .5 + .5) * .45)
        if name == "tail":
            col = mix(col, rgb(.215, .205, .250), edge * .60)
    else:
        if name in ("tail", "dorsal"):
            col = mix(col, rgb(.250, .215, .130), edge * .35)
    if name in ("tail", "dorsal"):
        col = mix(col, dark_back, (1 - smooth(.0, .22, v)) * .75)
    alpha = .57 + .24 * ray + .06 * smooth(.35, .0, v)
    if name != "tail":
        alpha = np.maximum(alpha, lead * .84)
    alpha = np.minimum(alpha, .85)
    alpha = np.maximum(alpha, 1 - smooth(.08, .24, v))     # nasada bez prześwitu
    return col, alpha, ray * 1.6 * (1 - .4 * v), .40 - .08 * ray


def build(sp):
    cfg = SPECIES[sp]
    rng = np.random.default_rng(cfg["seed"])
    x1 = X[0]
    pr = np.array(cfg["profile"])
    pr = np.vstack([(-.2, *pr[0, 1:]), pr, (1.2, *pr[-1, 1:])])
    top, bot = curve(pr[:, (0, 1)], x1, .004), curve(pr[:, (0, 2)], x1, .004)
    mid, half = (top + bot) / 2, (top - bot) / 2
    t = (Y - mid[None]) / half[None]
    ya = np.arcsin(np.clip(t, -1, 1)) * half[None]
    B = dict(t=t, mid=mid, half=half, ya=ya)
    # łuski: długość komórki maleje z wysokością ciała ku ogonowi; asin = równe łuski na przekroju kołowym
    step = cfg["scale_len"] * (half / half.max()) ** .55
    s = np.broadcast_to(np.cumsum(1.0 / (W * step)).astype(np.float32), X.shape)
    tc = np.clip(t, -.995, .995)
    arcs = np.arcsin(tc) / (np.pi / 2)
    arcs = np.where(arcs < 0, -np.abs(arcs) ** .90, arcs)       # brzuch: drobniejsze rzędy
    B["r"] = r = arcs * cfg["rows"] + .5
    g = sum(cfg["gill"])
    gx = g - cfg["gill"][1] * np.clip(np.abs(t), 0, 1) ** 2
    B["head"] = head = 1 - smooth(-.002, .003, X - gx)
    B["body_x"] = body_x = 1 - head
    h_sc, e_sc, rnd = scales(s, r)
    n_lo = noise(rng, 14.0)

    c = paint_body(sp, cfg, rng, B)
    k = cfg["scale_k"] * body_x * smooth(1.0, .975, np.abs(t))
    rim = smooth(.74, .98, e_sc)
    c = c * (1 - .23 * k * rim)[..., None] * (1 + .13 * k * (rnd - .5))[..., None]
    c = c * (1 + .16 * k * np.exp(-((e_sc - .62) / .14) ** 2) * smooth(-.9, .2, t))[..., None]
    h = h_sc * 2.3 * k - rim * 1.0 * k
    rough = .24 + .13 * n_lo + .16 * rim * k + .05 * head

    # linia boczna: ciąg porów, nad wieczkiem lekko uniesiona
    ll = mid + half * (.05 + .30 * np.exp(-np.clip(x1 - g, 0, 1) / .10))
    dl = np.abs(Y - ll[None])
    pore = .55 + .45 * smooth(-.2, .6, np.cos(s * 2 * np.pi))
    m = np.exp(-(dl / .0020) ** 2) * pore * body_x * (1 - smooth(cfg["ped"] - .01, cfg["ped"] + .01, X))
    ll_k = dict(pstrag=.62, lipien=.62, strzebla=.25)[sp]
    c = mix(c, c * .42, m * ll_k)
    c = mix(c, np.minimum(c * 1.25, 1), np.exp(-((dl - .0042) / .0016) ** 2) * body_x * .28)
    h -= m * 1.5

    c, h, rough = paint_head(sp, cfg, rng, B, c, h, rough)
    dark_back = dict(pstrag=rgb(.300, .270, .170), lipien=rgb(.285, .300, .315), strzebla=rgb(.320, .290, .190))[sp]

    ped = cfg["ped"]
    end = ped + cfg["cap"] * (1 - np.clip(t, -1, 1) ** 2)
    body = (np.abs(t) <= 1) & (X <= end)
    near = (blur(body.astype(np.float32), 26.0) > .02) & (X < .93)            # zapas ciała poza obrysem
    alpha = near.astype(np.float32)
    drawn = near.astype(np.float32)
    order = [n for n in ("tail", "dorsal", "adipose", "anal", "pelvic", "pectoral") if n in cfg["fins"]]
    for name in order:
        f = Fin(**cfg["fins"][name])
        fc, fa, fh, fr = paint_fin(sp, name, f, rng, dark_back)
        over = f.hit * smooth(-.02, .06, f.u) * smooth(1.02, .94, f.u)
        if name == "tail":     # przejście trzonu w płetwę bez ostrej granicy
            w = smooth(-.10, .16, f.v + .05 * np.cos(f.u * 40)) * f.hit
            fa = np.where((X < end + .005) & (np.abs(t) < 1.12), 1.0, fa)
        elif name in ("pelvic", "pectoral"):   # nasada leży w rzucie na brzuchu: tam tylko miękki odcień płetwy
            w = np.where(body, .80 * over * smooth(.0, .30, f.v) * smooth(1.05, .95, f.v), f.hit)
            fa = np.where(body, 1.0, fa)
        else:
            w = (f.hit & ~body).astype(np.float32)
        w = w.astype(np.float32)
        c = mix(c, fc, w)
        alpha = np.where(w > 0, np.where(w >= 1, fa, np.maximum(fa, alpha * (1 - w))), alpha)
        h = h * (1 - w) + fh * w
        rough = rough * (1 - w) + fr * w
        drawn = np.maximum(drawn * (1 - w), w * (fa > .02))
    c = np.clip(c, 0, 1)
    # obrys ciała z zapasem 0,004 długości zostaje pełny także pod nasadami płetw
    alpha = np.where((blur(body.astype(np.float32), 4.0) > .025) & (X < end + .008), 1.0, alpha)
    # poza rysunkiem nie ma pustki: kolor i alfa rozlane, więc mipmapy nie robią dziur w grzbiecie
    full = fill_outside(np.dstack([c, alpha]), drawn)
    c, alpha = full[..., :3], np.clip(full[..., 3], .55, 1.0)

    # zapis: albedo i chropowatość uśredniane, normalna liczona z pomniejszonej wysokości
    w_out, h_out = cfg["size"]
    q = W // w_out
    down = lambda a: a.reshape(h_out, q, w_out, q, -1).mean((1, 3))
    lin = down(c.astype(np.float32) ** 2.2) ** (1 / 2.2)
    a8 = down(alpha)[..., 0]
    img = np.dstack([lin, a8])
    Image.fromarray((np.clip(img, 0, 1) * 255 + .5).astype(np.uint8), "RGBA").save(f"{OUT}/{sp}_albedo.png")
    hs = down(blur(h.astype(np.float32), .8))[..., 0] / q * 1.1 * cfg.get("relief", 1.0)
    dx = np.gradient(hs, axis=1)
    dy = np.gradient(hs, axis=0)
    n = np.dstack([-dx, dy, np.ones_like(dx)])                  # OpenGL: Y+ do góry obrazu
    n /= np.linalg.norm(n, axis=2, keepdims=True)
    Image.fromarray(((n * .5 + .5) * 255 + .5).astype(np.uint8), "RGB").save(f"{OUT}/{sp}_normal.png")
    Image.fromarray((np.clip(down(rough)[..., 0], .04, 1) * 255 + .5).astype(np.uint8), "L").save(
        f"{OUT}/{sp}_roughness.png")
    print(sp, "najmniejsza alfa", round(float(a8.min()), 2), "średnia",
          img[..., :3][a8 > .9].mean(0).round(3))


def write_material(sp):
    """Materiał podglądowy. Prześwit przez wycinanie alfy, nie mieszanie: przezroczysta ryba sortowałaby się z wodą."""
    path = os.path.normpath(os.path.join(OUT, "../../../../materials/wildlife", f"M_Fish_{sp}.tres"))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    maps = "".join(f'[ext_resource type="Texture2D" path="res://assets/textures/wildlife/fish/{sp}_{k}.png" id="{i}"]\n'
                   for i, k in enumerate(("albedo", "normal", "roughness"), 1))
    with open(path, "w") as f:
        f.write(f"""[gd_resource type="StandardMaterial3D" format=3]

{maps}
[resource]
resource_name = "M_Fish_{sp}"
transparency = 2
alpha_scissor_threshold = 0.4
cull_mode = 2
vertex_color_use_as_albedo = false
albedo_texture = ExtResource("1")
metallic_specular = 0.45
roughness_texture = ExtResource("3")
roughness_texture_channel = 0
normal_enabled = true
normal_scale = 0.9
normal_texture = ExtResource("2")
texture_filter = 5
texture_repeat = false
""")


if __name__ == "__main__":
    for name in sys.argv[1:] or SPECIES:
        build(name)
        write_material(name)
