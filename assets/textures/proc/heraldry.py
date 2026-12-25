"""Godło „Ala Solus” (słońce i skrzydło) rysowane od zera: sześć odmian o różnych kształtach znaku.

Układ współrzędnych znaku: x w prawo, y w górę, zakres -1..1. Wzór autora (claude/npc-imiona-i-herb.md) jest
tylko opisem układu; żadne jego piksele nie trafiają do tekstur. Która odmiana należy do kogo: TODO(blocker: B280).
"""
import math

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

GOLD, GOLD_DARK = (201, 156, 60), (138, 100, 34)
BLACK, IVORY, STEEL, INK = (26, 23, 22), (213, 198, 160), (132, 130, 126), (24, 17, 10)
# Tło odmiany (dwa kolory = pole dzielone pionowo).
FIELDS = {
    "dimidiatio": ((134, 136, 130), (214, 206, 186)), "ascendens": ((66, 50, 36),) * 2,
    "aquilinus": ((34, 45, 76),) * 2, "radialis": ((142, 44, 34),) * 2, "martialis": ((32, 30, 29),) * 2,
    "curvata": ((86, 110, 76),) * 2,
}
VARIANTS = list(FIELDS)


class Canvas:
    def __init__(self, size=1536):
        self.n = size
        self.img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        self.d = ImageDraw.Draw(self.img)

    scale = 1.0  # nowe kompozycje rysują się pomniejszone i są potem dopasowane do pola

    def px(self, p):
        return ((p[0] * self.scale + 1.0) * 0.5 * self.n, (1.0 - p[1] * self.scale) * 0.5 * self.n)

    def poly(self, pts, fill, line=INK, w=0.012):
        q = [self.px(p) for p in pts]
        self.d.polygon(q, fill=tuple(fill) + (255,))
        if line:
            self.d.line(q + q[:2], fill=tuple(line) + (255,), width=max(1, int(w * self.n / 2 * self.scale)), joint="curve")

    def line(self, pts, fill, w):
        q = [self.px(p) for p in pts]
        self.d.line(q, fill=tuple(fill) + (255,), width=max(1, int(w * self.n / 2 * self.scale)), joint="curve")

    def disc(self, c, r, fill, line=INK, w=0.014):
        self.poly([(c[0] + r * math.cos(a), c[1] + r * math.sin(a)) for a in np.linspace(0, math.tau, 90)], fill, line, w)


def _bez(p0, p1, p2, n=22):
    out = []
    for i in range(n + 1):
        t = i / n
        out.append(tuple((1 - t) ** 2 * a + 2 * t * (1 - t) * b + t * t * c for a, b, c in zip(p0, p1, p2)))
    return out


def blade(c, base, tip, bend, width, fill, sharp=False, quill=True, line=INK):
    """Pióro albo płomień: od nasady do końca, wygięte o `bend` (prostopadle), zwężone."""
    bx, by = base
    dx, dy = tip[0] - bx, tip[1] - by
    ln = math.hypot(dx, dy) or 1.0
    nx, ny = -dy / ln, dx / ln
    mid = (bx + dx * 0.5 + nx * bend, by + dy * 0.5 + ny * bend)
    spine = _bez(base, mid, tip)
    left, right = [], []
    for i, p in enumerate(spine):
        t = i / (len(spine) - 1)
        if sharp:
            w = width * (1.0 - t) ** 0.8 * (0.6 + 0.4 * min(1.0, t * 5))
        else:
            w = width * (min(1.0, 0.45 + t * 2.2)) * max(0.0, 1.0 - t ** 3.2) ** 0.55
        a, b = spine[max(0, i - 1)], spine[min(len(spine) - 1, i + 1)]
        tx, ty = b[0] - a[0], b[1] - a[1]
        tl = math.hypot(tx, ty) or 1.0
        ox, oy = -ty / tl * w, tx / tl * w
        left.append((p[0] + ox, p[1] + oy))
        right.append((p[0] - ox, p[1] - oy))
    c.poly(left + right[::-1], fill, line, 0.010)
    if quill:
        dark = tuple(int(v * 0.55) for v in fill) if sum(fill) > 200 else tuple(min(255, v + 60) for v in fill)
        c.line(spine[2:-4], dark, 0.008)


def rays(c, centre, r0, lengths, a0, a1, count, style, width=0.055, fill=GOLD):
    cx, cy = centre
    for i in range(count):
        a = math.radians(a0 + (a1 - a0) * (i + 0.5) / count)
        ln = lengths[i % len(lengths)]
        d = (math.cos(a), math.sin(a))
        base = (cx + d[0] * r0 * 0.92, cy + d[1] * r0 * 0.92)
        tip = (cx + d[0] * (r0 + ln), cy + d[1] * (r0 + ln))
        kind = style if style != "mixed" else ("wavy" if i % 2 else "straight")
        if kind == "straight":
            blade(c, base, tip, 0.0, width, fill, sharp=True, quill=False)
        elif kind == "spike":
            blade(c, base, tip, 0.0, width * 0.85, fill, sharp=True, quill=True)
            if ln == max(lengths):  # grot z zadziorami
                m = (base[0] + (tip[0] - base[0]) * 0.62, base[1] + (tip[1] - base[1]) * 0.62)
                for s in (1, -1):
                    side = (m[0] - d[1] * s * 0.070 - d[0] * 0.040, m[1] + d[0] * s * 0.070 - d[1] * 0.040)
                    c.poly([m, side, (m[0] + d[0] * 0.075, m[1] + d[1] * 0.075)], fill, INK, 0.008)
        else:  # falisty płomień
            left, right = [], []
            for k in range(25):
                t = k / 24.0
                wob = math.sin(t * math.pi * 2.2) * 0.045 * (0.4 + t)
                w = width * (1.0 - t) ** 0.75
                p = (base[0] + (tip[0] - base[0]) * t - d[1] * wob, base[1] + (tip[1] - base[1]) * t + d[0] * wob)
                left.append((p[0] - d[1] * w, p[1] + d[0] * w))
                right.append((p[0] + d[1] * w, p[1] - d[0] * w))
            c.poly(left + right[::-1], fill, INK, 0.010)


def sun_disc(c, centre, r, ring=True):
    c.disc(centre, r, GOLD)
    if ring:
        c.disc(centre, r * 0.78, GOLD, INK, 0.012)


def wing(c, shoulder, elbow, wrist, fill, primaries, secondaries=9, coverts=14, sharp=False, width=0.062):
    """Skrzydło: kość od barku przez łokieć do nadgarstka; lotki I i II rzędu oraz pokrywy w warstwach.
    primaries: lista końców lotek (od dolnej do górnej)."""
    bone = _bez(shoulder, elbow, wrist, 40)
    n = len(primaries)
    for i, tip in enumerate(primaries):
        base = bone[int(24 + 16 * i / max(1, n - 1))]
        blade(c, base, tip, 0.05, width * (1.0 - 0.02 * i), fill, sharp=sharp)
    first = primaries[0]
    for i in range(secondaries):
        k = i / max(1, secondaries - 1)
        base = bone[int(4 + 22 * k)]
        tip = (base[0] + (first[0] - bone[24][0]) * (0.55 + 0.35 * k), base[1] + (first[1] - bone[24][1]) * (0.55 + 0.35 * k))
        blade(c, base, tip, 0.03, width * 0.95, fill, sharp=sharp)
    # Pokrywy: dwa rzędy krótkich piór wzdłuż kości.
    for row, scale in ((0, 0.40), (1, 0.22)):
        for i in range(coverts):
            j = int(1 + 37 * i / (coverts - 1))
            base = bone[j]
            src = first if j < 26 else primaries[min(n - 1, int((j - 24) / 16 * n))]
            ref = bone[24] if j < 26 else base
            tip = (base[0] + (src[0] - ref[0]) * scale, base[1] + (src[1] - ref[1]) * scale)
            blade(c, base, tip, 0.015, width * (0.75 - 0.18 * row), fill, sharp=sharp, quill=row == 0)
    spine = bone
    c.line(spine, INK, 0.075)
    c.line(spine, fill, 0.052)


def _fan(centre, r, a0, a1, n):
    return [(centre[0] + r[i % len(r)] * math.cos(math.radians(a0 + (a1 - a0) * i / (n - 1))),
             centre[1] + r[i % len(r)] * math.sin(math.radians(a0 + (a1 - a0) * i / (n - 1)))) for i in range(n)]


def _curl(c, start, a0, turns, r, fill=GOLD, w=0.055):
    """Zwój (wolut) malowany pasem o malejącej grubości."""
    pts = []
    x, y = start
    cx, cy = x - r * math.cos(a0), y - r * math.sin(a0)
    for i in range(60):
        t = i / 59
        a = a0 + turns * math.tau * t
        rr = r * (1.0 - 0.75 * t)
        pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
    dense = []
    for i in range(len(pts) - 1):
        for k in range(12):
            t = k / 12.0
            dense.append((pts[i][0] + (pts[i + 1][0] - pts[i][0]) * t, pts[i][1] + (pts[i + 1][1] - pts[i][1]) * t,
                          w * (1.0 - 0.6 * (i + t) / 59)))
    for extra, colour in ((0.024, INK), (0.0, fill)):
        for px, py, wd in dense:
            q = c.px((px, py))
            r = (wd + extra) * c.n / 4.0 * c.scale
            c.d.ellipse([q[0] - r, q[1] - r, q[0] + r, q[1] + r], fill=tuple(colour) + (255,))


# --- słońce przechodzące w skrzydło (Dimidiatio, Aquilinus, Martialis) -----------------------------------------
# Jeden środek: każdy promień wyrasta z tarczy, a kolejne wydłużają się, wyginają i stają się piórami.
# Klucz: (kąt [°], stopień pióra 0..1, promień łuku czubków, wygięcie [°], połowa szerokości, barwa).

GOLD_DEEP, BROWN = (168, 122, 40), (114, 80, 44)
DARK = (54, 46, 42)  # czerń na tyle jasna, że kontur piór nie ginie
LINE_W = 0.012


def _key(keys, a):
    """Wartość z kluczy w kącie `a` (okresowo, płynnie)."""
    n = len(keys)
    for i in range(n):
        k0, k1 = keys[i], keys[(i + 1) % n]
        span = (k1[0] - k0[0]) % 360.0 or 360.0
        d = (a - k0[0]) % 360.0
        if d <= span:
            t = d / span
            t = t * t * (3.0 - 2.0 * t) * 0.5 + t * 0.5
            vals = [x + (y - x) * t for x, y in zip(k0[1:5], k1[1:5])]
            colour = tuple(int(round(x + (y - x) * t)) for x, y in zip(k0[5], k1[5]))
            return vals + [colour]
    return list(keys[0][1:])


def _spine(centre, r0, angle, sweep, reach, wave, n=48):
    """Oś pióra/promienia: start na tarczy, kierunek obraca się o `sweep`; czubek na promieniu `reach`."""
    a0 = math.radians(angle)
    pts = [(0.0, 0.0)]
    for i in range(n):
        t = (i + 0.5) / n
        a = a0 + math.radians(sweep) * t ** 1.25 + wave * math.sin(t * math.tau)
        pts.append((pts[-1][0] + math.cos(a) / n, pts[-1][1] + math.sin(a) / n))
    s = (r0 * math.cos(a0), r0 * math.sin(a0))
    u = pts[-1]
    uu = u[0] ** 2 + u[1] ** 2
    su = s[0] * u[0] + s[1] * u[1]
    length = (-su + math.sqrt(max(0.0, su * su - uu * (r0 * r0 - reach * reach)))) / uu
    return [(centre[0] + s[0] + p[0] * length, centre[1] + s[1] + p[1] * length) for p in pts]


def _shape(c, spine, f, width, colour, sharp=False):
    n = len(spine)
    left, right = [], []
    for i, p in enumerate(spine):
        t = i / (n - 1)
        ray = (1.0 - t) ** 0.85
        if sharp:  # pióro-ostrze: proste boki, ostry czubek
            feather = min(1.0, 0.70 + 1.2 * t) * min(1.0, (1.0 - t) * 2.4)
        else:
            feather = min(1.0, 0.55 + 1.8 * t) * max(0.0, 1.0 - t ** 3.4) ** 0.62
        w = width * (ray + (feather - ray) * f)
        a, b = spine[max(0, i - 1)], spine[min(n - 1, i + 1)]
        tx, ty = b[0] - a[0], b[1] - a[1]
        tl = math.hypot(tx, ty) or 1.0
        left.append((p[0] - ty / tl * w, p[1] + tx / tl * w))
        right.append((p[0] + ty / tl * w, p[1] - tx / tl * w))
    c.poly(left + right[::-1], colour, INK, LINE_W)
    if f > 0.55:  # stosina: ta sama grubość linii we wszystkich piórach
        lum = colour[0] * 0.3 + colour[1] * 0.59 + colour[2] * 0.11
        quill = tuple(int(v * 0.55) for v in colour) if lum > 90 else tuple(min(255, v + 46) for v in colour)
        c.line(spine[int(n * 0.42):int(n * 0.74)], quill, 0.009)


def _corona(c, centre, r, keys, start=-90.0, ray_step=19.0, feather_step=13.0, layers=(1.0, 0.60), sharp=False,
            barbs=False, alt=0.20, lift=0.30, peak=62.0):
    """Wieniec promieni i piór wokół tarczy: warstwa lotek, potem dwie warstwy pokryw tam, gdzie są już pióra."""
    angles, a = [], start
    while a < start + 360.0 - 1.0:
        angles.append(a)
        f = _key(keys, a)[0]
        a += ray_step + (feather_step - ray_step) * f
    k = 360.0 / (a - start)  # domknięcie koła bez szpary
    angles = [start + (x - start) * k for x in angles]
    order = sorted(range(len(angles)), key=lambda i: (_key(keys, angles[i])[0] > 0.5, math.sin(math.radians(angles[i]))))
    for level, scale in enumerate(layers):
        for i in order:
            ang = angles[i]
            if level:
                ang += (angles[1] - angles[0]) * (0.5 if level == 1 else 0.0)
            f, reach, sweep, width, colour = _key(keys, ang)
            if level and f < 0.50:
                continue
            if level == 0 and i % 2:
                reach = r + (reach - r) * (1.0 - alt * (1.0 - f))
            swell = max(0.0, math.cos(math.radians((ang - peak) * 1.1))) ** 2 if abs(ang - peak) < 81.0 else 0.0
            reach = r + (reach - r) * (1.0 + lift * swell * f) * scale
            wave = 0.0 if sharp else 0.62 * max(0.0, 1.0 - f * 1.5) * (1 if i % 2 else 0.35)
            spine = _spine(centre, r * 0.86, ang, sweep * (scale ** 0.5), reach, wave)
            w = width * (1.14 if level == 0 else 0.86)
            _shape(c, spine, f, w, colour, sharp)
            if barbs and level == 0 and f < 0.25 and i % 2 == 0:  # zadziory na długich kolcach
                m, nxt = spine[int(len(spine) * 0.56)], spine[int(len(spine) * 0.56) + 3]
                dx, dy = nxt[0] - m[0], nxt[1] - m[1]
                dl = math.hypot(dx, dy)
                dx, dy = dx / dl, dy / dl
                for side in (1, -1):
                    q = (m[0] - dy * side * 0.075 - dx * 0.050, m[1] + dx * side * 0.075 - dy * 0.050)
                    c.poly([m, q, (m[0] + dx * 0.095, m[1] + dy * 0.095)], colour, INK, LINE_W * 0.8)


def _band(c, pts, widths, fill):
    """Gładki pas o zmiennej grubości z konturem (obręcz przechodząca w kość, plecionka)."""
    dense = []
    for i in range(len(pts) - 1):
        for k in range(10):
            t = k / 10.0
            dense.append((pts[i][0] + (pts[i + 1][0] - pts[i][0]) * t, pts[i][1] + (pts[i + 1][1] - pts[i][1]) * t,
                          widths[i] + (widths[i + 1] - widths[i]) * t))
    for extra, colour in ((LINE_W, INK), (0.0, fill)):
        for x, y, wd in dense:
            q = c.px((x, y))
            rr = (wd * 0.5 + extra * 0.5) * c.n / 2.0 * c.scale
            c.d.ellipse([q[0] - rr, q[1] - rr, q[0] + rr, q[1] + rr], fill=tuple(colour) + (255,))


def _plait(c, pts, amp, colour=(236, 224, 188), strand=0.030):
    """Plecionka z dwóch taśm na ciemnym podkładzie; `amp` to rozchylenie w każdym punkcie."""
    dense, s = [], 0.0
    for i in range(len(pts) - 1):
        for k in range(8):
            t = k / 8.0
            x, y = (pts[i][j] + (pts[i + 1][j] - pts[i][j]) * t for j in (0, 1))
            a = amp[i] + (amp[i + 1] - amp[i]) * t
            tx, ty = pts[i + 1][0] - pts[i][0], pts[i + 1][1] - pts[i][1]
            tl = math.hypot(tx, ty) or 1.0
            s += tl / 8.0
            dense.append((x, y, -ty / tl, tx / tl, a, s))
    _band(c, [(d[0], d[1]) for d in dense], [d[4] * 2.0 + strand for d in dense], (84, 62, 30))
    for half in range(2):
        for phase in (0.0, math.pi) if half == 0 else (math.pi, 0.0):
            run = []
            for x, y, nx, ny, a, d in dense:
                wob = math.sin(d / 0.25 * math.tau + phase)
                if (math.cos(d / 0.25 * math.tau) > 0.0) == (half == 0):
                    run.append((x + nx * wob * a, y + ny * wob * a, strand * min(1.0, 0.4 + a * 14.0)))
                elif run:
                    if len(run) > 2:
                        _band(c, [(p[0], p[1]) for p in run], [p[2] for p in run], colour)
                    run = []
            if len(run) > 2:
                _band(c, [(p[0], p[1]) for p in run], [p[2] for p in run], colour)


def _arc(centre, radius, a0, a1, n=60):
    return [(centre[0] + radius * math.cos(math.radians(a0 + (a1 - a0) * i / (n - 1))),
             centre[1] + radius * math.sin(math.radians(a0 + (a1 - a0) * i / (n - 1)))) for i in range(n)]


def dimidiatio(c, k):
    """Słońce na linii podziału; lewa strona złote płomienie, które górą i dołem stają się piórami prawego skrzydła."""
    g, d, b, n = GOLD, GOLD_DEEP, BROWN, DARK
    centre, r = (0.0, 0.0), 0.29
    if k == 0:   # skrzydło uniesione: czubki na łuku rosnącym ku górze
        keys = [(-90, 0.70, 0.64, 14, 0.066, b), (-55, 0.92, 0.66, 30, 0.072, n), (-10, 1.0, 0.80, 36, 0.078, n),
                (35, 1.0, 1.02, 34, 0.080, n), (70, 0.95, 1.12, 20, 0.074, n), (95, 0.72, 0.90, 6, 0.068, b),
                (118, 0.40, 0.72, -4, 0.066, d), (145, 0.0, 0.76, 0, 0.078, g), (215, 0.0, 0.76, 0, 0.078, g),
                (245, 0.30, 0.64, 6, 0.066, d)]
        _corona(c, centre, r, keys)
    elif k == 1:  # wir: wszystko skręca w jedną stronę
        keys = [(-90, 0.55, 0.66, 40, 0.066, d), (-45, 0.82, 0.76, 52, 0.072, b), (0, 1.0, 0.90, 56, 0.078, n),
                (45, 1.0, 1.04, 52, 0.078, n), (85, 0.90, 0.98, 46, 0.072, n), (120, 0.55, 0.80, 38, 0.064, b),
                (160, 0.10, 0.70, 30, 0.064, g), (230, 0.0, 0.64, 30, 0.064, g), (265, 0.25, 0.62, 34, 0.064, g)]
        _corona(c, centre, r, keys, alt=0.16, peak=48.0)
    else:         # półksiężyc: długie lotki zbierają się w jeden szpic u góry
        keys = [(-90, 0.45, 0.60, 8, 0.064, d), (-55, 0.80, 0.68, 34, 0.070, b), (-15, 1.0, 0.84, 58, 0.076, n),
                (25, 1.0, 1.02, 56, 0.078, n), (60, 0.95, 1.16, 34, 0.072, n), (92, 0.60, 0.82, 12, 0.066, b),
                (125, 0.15, 0.68, 0, 0.066, g), (235, 0.0, 0.62, 0, 0.066, g), (262, 0.20, 0.60, 4, 0.064, g)]
        _corona(c, centre, r, keys)
    sun_disc(c, centre, r)


def aquilinus(c, k):
    """Orle skrzydło z tarczy słońca: plecionka biegnie obwodem tarczy i przechodzi w przednią krawędź skrzydła."""
    g, m1, m2, iv = GOLD, (207, 172, 92), (211, 188, 128), IVORY
    centre, r = (-0.12, -0.14), 0.28
    if k == 0:    # lotki w górę i w prawo, plecionka od dołu przez prawą stronę ku szczytowi
        keys = [(-90, 0.20, 0.62, 10, 0.064, g), (-40, 0.75, 0.74, 42, 0.070, m2), (0, 1.0, 0.92, 46, 0.076, iv),
                (40, 1.0, 1.14, 34, 0.078, iv), (68, 0.95, 1.26, 10, 0.072, iv), (90, 0.70, 1.00, -6, 0.066, m2),
                (112, 0.35, 0.76, -6, 0.064, m1), (140, 0.0, 0.68, 0, 0.068, g), (240, 0.0, 0.66, 0, 0.068, g)]
        _corona(c, centre, r, keys, start=-100.0)
        edge = _spine(centre, r * 1.05, 62, 8, 1.14, 0.0)
        path = _arc(centre, r * 1.05, -150, 62) + edge[1:-14]
    elif k == 1:  # skrzydło szerokie w prawo, słońce wysoko po lewej
        centre, r = (-0.24, 0.08), 0.28
        keys = [(-90, 0.55, 0.78, 36, 0.068, m2), (-55, 0.92, 0.96, 52, 0.074, iv), (-15, 1.0, 1.18, 46, 0.080, iv),
                (20, 1.0, 1.26, 30, 0.078, iv), (50, 0.80, 1.02, 16, 0.070, m2), (75, 0.40, 0.78, 6, 0.064, m1),
                (110, 0.0, 0.68, 0, 0.068, g), (230, 0.0, 0.66, 0, 0.068, g), (258, 0.20, 0.68, 14, 0.066, m1)]
        _corona(c, centre, r, keys, start=-110.0, peak=25.0)
        edge = _spine(centre, r * 1.05, 28, 26, 1.20, 0.0)
        path = _arc(centre, r * 1.05, -255, 28) + edge[1:-6]
    else:         # skrzydło w łuku nad słońcem
        centre, r = (-0.02, -0.10), 0.27
        keys = [(-90, 0.30, 0.64, 20, 0.064, g), (-35, 0.80, 0.80, 56, 0.070, m2), (10, 1.0, 0.98, 66, 0.076, iv),
                (50, 1.0, 1.10, 64, 0.076, iv), (90, 0.90, 1.08, 56, 0.072, iv), (125, 0.55, 0.88, 40, 0.066, m2),
                (160, 0.10, 0.70, 14, 0.066, m1), (210, 0.0, 0.66, 0, 0.068, g), (250, 0.0, 0.64, 6, 0.066, g)]
        _corona(c, centre, r, keys, start=-100.0, alt=0.16, peak=80.0)
        edge = _spine(centre, r * 1.05, 105, 58, 1.04, 0.0)
        path = _arc(centre, r * 1.05, -120, 105) + edge[1:-8]
    sun_disc(c, centre, r)
    n = len(path)
    _plait(c, path, [0.036 * min(1.0, 0.15 + i / (n * 0.25)) * min(1.0, 0.12 + (n - i) / (n * 0.28)) for i in range(n)])


def martialis(c, k):
    """Kolce przechodzą w stalowe pióra-ostrza; obręcz z nitami rozwija się w kość skrzydła."""
    g, d, s0, s1, s2 = GOLD, GOLD_DEEP, (150, 134, 98), (164, 162, 156), (192, 190, 184)
    centre, r = (-0.10, -0.08), 0.27
    if k == 0:    # skrzydło w górę w prawo, spirala wychodzi szczytem
        keys = [(-90, 0.45, 0.72, 4, 0.066, s0), (-50, 0.85, 0.80, 30, 0.072, s1), (-5, 1.0, 0.98, 40, 0.078, s2),
                (35, 1.0, 1.18, 30, 0.078, s1), (65, 0.92, 1.20, 12, 0.072, s2), (92, 0.62, 0.92, 0, 0.066, s0),
                (118, 0.28, 0.76, 0, 0.066, d), (148, 0.0, 0.74, 0, 0.068, g), (236, 0.0, 0.70, 0, 0.068, g),
                (262, 0.22, 0.68, 0, 0.066, d)]
        bone = _arc(centre, r * 1.12, -48, -300) + _spine(centre, r * 1.12, 60, 4, 1.02, 0.0)[1:-4]
    elif k == 1:  # skrzydło w bok, obręcz otwiera się u dołu
        centre = (-0.22, 0.0)
        keys = [(-90, 0.55, 0.78, 32, 0.068, s0), (-55, 0.92, 0.98, 44, 0.074, s1), (-15, 1.0, 1.20, 34, 0.080, s2),
                (20, 1.0, 1.24, 18, 0.078, s1), (52, 0.82, 1.00, 8, 0.070, s2), (80, 0.45, 0.80, 0, 0.066, s0),
                (112, 0.0, 0.76, 0, 0.068, g), (230, 0.0, 0.72, 0, 0.068, g), (260, 0.25, 0.70, 14, 0.066, d)]
        bone = _arc(centre, r * 1.12, -40, -318) + _spine(centre, r * 1.12, 42, 16, 1.08, 0.0)[1:-4]
    else:         # skrzydło opadające: ostrza w dół, kość od góry
        centre = (-0.12, 0.10)
        keys = [(-105, 0.55, 0.76, -12, 0.066, s0), (-70, 0.95, 1.10, -8, 0.074, s1), (-35, 1.0, 1.18, -30, 0.078, s2),
                (0, 1.0, 1.06, -44, 0.076, s1), (35, 0.90, 0.92, -40, 0.070, s2), (68, 0.55, 0.78, -20, 0.066, s0),
                (100, 0.0, 0.74, 0, 0.068, g), (225, 0.0, 0.72, 0, 0.068, g), (250, 0.25, 0.70, -4, 0.066, d)]
        bone = _arc(centre, r * 1.12, 250, 62) + _spine(centre, r * 1.12, 58, -62, 0.96, 0.0)[1:-6]
    _corona(c, centre, r, keys, start=-105.0 if k == 2 else -95.0, sharp=True, barbs=True, alt=0.34, ray_step=18.0, feather_step=14.0,
            peak=(58.0, 18.0, -42.0)[k])
    sun_disc(c, centre, r)
    # Obręcz -> kość: ten sam pas, od nitowanego pierścienia po zwężający się grzbiet skrzydła.
    n = len(bone)
    _band(c, bone, [0.030 + 0.066 * min(1.0, i / (n * 0.20)) * min(1.0, (n - i) / (n * 0.30)) for i in range(n)], s1)
    for i in range(4, int(n * 0.84), max(1, n // 13)):
        c.disc(bone[i], 0.020, GOLD, INK, LINE_W * 0.8)


DESIGNS = {"dimidiatio": dimidiatio, "aquilinus": aquilinus, "martialis": martialis}
NAMES = {"dimidiatio": ("A uniesione", "B wir", "C półksiężyc"), "aquilinus": ("A wzlot", "B rozpostarte", "C łuk"),
         "martialis": ("A spirala w górę", "B w bok", "C opadające")}
# Wybrany wariant kompozycji (pozostałe zostają do wyboru przez autora).
CHOSEN = {"dimidiatio": 0, "aquilinus": 0, "martialis": 1}


def _fit(img: Image.Image, keep_x: bool) -> Image.Image:
    """Znak w polu: skala do 0,96 i wyśrodkowanie; dla pola dzielonego oś słońca zostaje na linii podziału."""
    n = img.width
    x0, y0, x1, y1 = img.getbbox()
    cx = n / 2 if keep_x else (x0 + x1) / 2
    half = max(cx - x0, x1 - cx, (y1 - y0) / 2)
    scale = 0.48 * n / half
    part = img.crop((int(cx - half), int((y0 + y1) / 2 - half), int(cx + half), int((y0 + y1) / 2 + half)))
    side = int(round(part.width * scale))
    out = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    out.paste(part.resize((side, side), Image.LANCZOS), ((n - side) // 2, (n - side) // 2))
    return out


def draw(variant: str, banner=False, composition=None) -> Image.Image:
    if variant in DESIGNS:  # Martialis, Aquilinus i Dimidiatio rysowane w większej przestrzeni i dopasowane do pola
        c = Canvas()
        c.scale = 0.70
        DESIGNS[variant](c, CHOSEN[variant] if composition is None else composition)
        return _fit(c.img, variant == "dimidiatio")
    c = Canvas()
    if variant == "ascendens":
        if banner:
            rays(c, (0.0, 0.46), 0.22, [0.30, 0.18], 0, 360, 16, "mixed", 0.050)
            sun_disc(c, (0.0, 0.46), 0.22)
            for s in (-1, 1):
                wing(c, (0.05 * s, -0.78), (0.62 * s, -0.66), (0.60 * s, -0.12), GOLD,
                     [(s * 0.78, -0.45), (s * 0.90, -0.22), (s * 0.90, 0.02), (s * 0.84, 0.22), (s * 0.70, 0.40), (s * 0.54, 0.48)],
                     secondaries=6, coverts=11, width=0.064)
        else:
            rays(c, (0.20, 0.42), 0.24, [0.32, 0.19], 0, 360, 16, "mixed", 0.052)
            sun_disc(c, (0.20, 0.42), 0.24)
            wing(c, (0.55, -0.55), (-0.05, -0.78), (-0.50, -0.22), GOLD,
                 [(-0.82, -0.34), (-0.94, -0.10), (-0.96, 0.18), (-0.92, 0.45), (-0.82, 0.68), (-0.68, 0.84)],
                 secondaries=10, coverts=16, width=0.070)
    elif variant == "radialis":
        rays(c, (-0.10, -0.02), 0.34, [0.52, 0.30, 0.42, 0.28], 80, 285, 13, "mixed", 0.058)
        cen = (-0.10, -0.02)
        for i, tip in enumerate(_fan(cen, [0.98, 0.95, 1.0, 0.92], -58, 74, 11)):
            a = math.radians(-58 + 132 * i / 10)
            blade(c, (cen[0] + 0.22 * math.cos(a), cen[1] + 0.22 * math.sin(a)), tip, 0.14, 0.070, GOLD)
        for i, tip in enumerate(_fan(cen, [0.64], -70, 78, 12)):
            a = math.radians(-70 + 148 * i / 11)
            blade(c, (cen[0] + 0.2 * math.cos(a), cen[1] + 0.2 * math.sin(a)), tip, 0.08, 0.052, GOLD)
        sun_disc(c, cen, 0.34, ring=False)
    else:  # curvata
        cen = (-0.05, 0.0)
        for i, a in enumerate(range(-80, 101, 15)):
            r = math.radians(a)
            r2 = math.radians(a + 46)
            blade(c, (cen[0] + 0.45 * math.cos(r), cen[1] + 0.45 * math.sin(r)),
                  (cen[0] + 0.98 * math.cos(r2), cen[1] + 0.98 * math.sin(r2)), -0.13, 0.078, IVORY)
        for a in range(-80, 101, 18):
            r = math.radians(a)
            r2 = math.radians(a + 30)
            blade(c, (cen[0] + 0.36 * math.cos(r), cen[1] + 0.36 * math.sin(r)),
                  (cen[0] + 0.70 * math.cos(r2), cen[1] + 0.70 * math.sin(r2)), -0.07, 0.056, IVORY, quill=False)
        ring = [(cen[0] + 0.80 * math.cos(a), cen[1] + 0.80 * math.sin(a)) for a in np.linspace(math.radians(95), math.radians(292), 60)]
        c.line(ring, INK, 0.090)
        c.line(ring, IVORY, 0.060)
        for a in (110, 160, 210, 260):
            r = math.radians(a)
            _curl(c, (cen[0] + 0.78 * math.cos(r), cen[1] + 0.78 * math.sin(r)), r, 0.95, 0.19, IVORY, 0.058)
        for a in range(0, 360, 45):
            r = math.radians(a + 12)
            _curl(c, (cen[0] + 0.44 * math.cos(r), cen[1] + 0.44 * math.sin(r)), r + 0.6, 0.6, 0.16, GOLD, 0.060)
        sun_disc(c, cen, 0.23)
        c.disc(cen, 0.09, FIELDS["curvata"][0])
    return c.img


def emblem(variant: str, size=512, banner=False) -> np.ndarray:
    """RGBA 0..1, rozmiar size x size; kolory pod przezroczystością rozlane, żeby mipmapy nie ciemniały."""
    img = draw(variant, banner).resize((size, size), Image.LANCZOS)
    a = np.asarray(img).astype(float) / 255.0
    pre = a[..., :3] * a[..., 3:]
    spread_c = np.asarray(Image.fromarray((pre * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(4))).astype(float) / 255.0
    spread_a = np.asarray(Image.fromarray((a[..., 3] * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(4))).astype(float) / 255.0
    fill = spread_c / np.maximum(spread_a[..., None], 1e-3)
    rgb = np.where(a[..., 3:] > 0.02, a[..., :3], np.clip(fill, 0, 1))
    return np.dstack([rgb, a[..., 3]])
