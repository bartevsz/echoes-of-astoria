"""Obrazy zamku o stałym układzie 0..1: gobeliny, chorągiew, chodnik, dywan, witraż, mapa, grzbiety ksiąg, herb.

Rysunek powstaje z krzywych i zwężających się kończyn w metrach (Pic), a potem dostaje splot, spłowienie i brud.
TODO(blocker: heraldyka zamku nie jest zdefiniowana w claude/dokument-projektowy.md): użyty jest neutralny motyw,
wieża i trzy gwiazdy, do podmiany po decyzji użytkownika. Bez napisów i bez prawdziwych godeł.
Bez symboli religijnych (decyzja użytkownika): żadnych krzyży, aureol, świętych, półksiężyców; gwiazdy mają 7 albo 12
ramion, a drobny wzór to romby, bo gwiazdka czteroramienna czyta się jak krzyżyk, a sześcioramienna jak znak wiary.
"""
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

import castle_core as cc
from castle_core import N, Canvas, Mat, c, mix, smooth, tint

SS = 2
INK = c(34, 27, 24)
CREAM, OCHRE, GOLD = c(190, 172, 132), c(164, 124, 66), c(172, 136, 72)
RED, WINE, BLUE = c(124, 48, 40), c(84, 34, 34), c(50, 64, 88)
NIGHT, GREEN, MOSS = c(32, 40, 54), c(62, 76, 52), c(92, 100, 62)
BROWN, FAWN, GREY = c(96, 68, 46), c(150, 110, 70), c(130, 128, 118)


# --- krzywe -----------------------------------------------------------------------------------------
def spline(pts, closed=False, steps=8):
    """Catmull-Rom przez punkty (także z dodatkowymi współrzędnymi, np. szerokością)."""
    p = np.asarray(pts, dtype=float)
    n = len(p)
    if n < 3 and not closed:
        t = np.linspace(0, 1, steps + 1)[:, None]
        return p[0] * (1 - t) + p[-1] * t
    out = []
    for i in range(n if closed else n - 1):
        if closed:
            a, b, d, e = p[(i - 1) % n], p[i], p[(i + 1) % n], p[(i + 2) % n]
        else:
            a, b, d, e = p[max(i - 1, 0)], p[i], p[i + 1], p[min(i + 2, n - 1)]
        t = np.linspace(0, 1, steps, endpoint=False)[:, None]
        out.append(0.5 * (2 * b + (d - a) * t + (2 * a - 5 * b + 4 * d - e) * t ** 2 + (3 * b - a - 3 * d + e) * t ** 3))
    out = np.concatenate(out)
    return out if closed else np.concatenate([out, p[-1:]])


def at(x, y, s=1.0, flip=False, rot=0.0):
    """Przekształcenie kształtu lokalnego na metry obrazu."""
    ca, sa = np.cos(rot), np.sin(rot)

    def f(p):
        p = np.asarray(p, dtype=float)
        px, py = p[:, 0] * (-1 if flip else 1) * s, p[:, 1] * s
        return np.stack([x + px * ca - py * sa, y + px * sa + py * ca], 1)
    f.s = s
    return f


ID = at(0, 0)


class Pic:
    """Obraz w metrach na N x N pikseli (piksel może nie być kwadratowy)."""

    def __init__(self, w, h, col):
        self.w, self.h = w, h
        self.kx, self.ky = N / w, N / h
        self.img = np.zeros((N, N, 3)) + col
        self.relief = np.zeros((N, N))
        self.tag = np.zeros((N, N))
        self.hatch = True

    def mask(self, shapes, T=ID, grow=0.0):
        """Suma kształtów: ('p', punkty) wielokąt, ('s', punkty) gładki zamknięty, ('l', punkty, szerokości) kończyna,
        ('e', cx, cy, rx, ry) elipsa. Zwraca wycinek i maskę 0..1."""
        polys = []
        for sh in shapes:
            if sh[0] == "p":
                polys.append(T(sh[1]))
            elif sh[0] == "s":
                polys.append(T(spline(sh[1], True)))
            elif sh[0] == "e":
                a = np.linspace(0, 2 * np.pi, 40, endpoint=False)
                polys.append(T(np.stack([sh[1] + np.cos(a) * sh[3], sh[2] + np.sin(a) * sh[4]], 1)))
            else:
                wd = np.broadcast_to(sh[2], (len(sh[1]),))
                q = spline(np.column_stack([np.asarray(sh[1], float), wd]))
                xy, r = T(q[:, :2]), q[:, 2] * T.s / 2
                polys.append((xy, r))
        lo, hi = np.array([1e9, 1e9]), -np.array([1e9, 1e9])
        for q in polys:
            xy, pad = q if isinstance(q, tuple) else (q, np.zeros(len(q)))
            lo = np.minimum(lo, (xy - pad[:, None]).min(0))
            hi = np.maximum(hi, (xy + pad[:, None]).max(0))
        m = 0.03 + grow
        x0, x1 = int(np.floor((lo[0] - m) * self.kx)), int(np.ceil((hi[0] + m) * self.kx))
        y0, y1 = int(np.floor((lo[1] - m) * self.ky)), int(np.ceil((hi[1] + m) * self.ky))
        x0, y0, x1, y1 = max(x0, 0), max(y0, 0), min(x1, N), min(y1, N)
        if x1 <= x0 or y1 <= y0:
            return None
        im = Image.new("L", ((x1 - x0) * SS, (y1 - y0) * SS), 0)
        dr = ImageDraw.Draw(im)

        def px(xy):
            return [((a * self.kx - x0) * SS, (b * self.ky - y0) * SS) for a, b in xy]
        for q in polys:
            if isinstance(q, tuple):
                xy, r = q
                d = np.gradient(xy, axis=0)
                d /= np.maximum(np.hypot(d[:, 0], d[:, 1]), 1e-9)[:, None]
                nrm = np.stack([-d[:, 1], d[:, 0]], 1) * r[:, None]
                for i in range(len(xy) - 1):
                    dr.polygon(px([xy[i] + nrm[i], xy[i + 1] + nrm[i + 1], xy[i + 1] - nrm[i + 1], xy[i] - nrm[i]]), fill=255)
                for (a, b), rr in zip(xy, r):
                    rx, ry = rr * self.kx * SS, rr * self.ky * SS
                    u, v = px([(a, b)])[0]
                    dr.ellipse((u - rx, v - ry, u + rx, v + ry), fill=255)
            elif len(q) > 2:
                dr.polygon(px(q), fill=255)
        a = np.asarray(im.resize((x1 - x0, y1 - y0), Image.BOX), dtype=float) / 255
        return (slice(y0, y1), slice(x0, x1)), a

    def _blur(self, a, r):
        im = Image.fromarray((np.clip(a, 0, 1) * 255).astype(np.uint8))
        return np.asarray(im.filter(ImageFilter.GaussianBlur((r * self.kx, r * self.ky))), dtype=float) / 255

    def put(self, shapes, col, T=ID, vol=0.02, light=0.30, edge=0.006, ink=INK, lift=0.0, tag=None, op=1.0):
        """Kształt z miękką bryłą (światło z lewej góry), obwódką i opcjonalnym uniesieniem reliefu."""
        got = self.mask(shapes, T)
        if got is None:
            return
        box, m = got
        if m.shape[0] < 3 or m.shape[1] < 3:
            return
        if edge:
            out = np.clip(self._blur(m, edge) * 3.0, 0, 1) * op
            self.img[box] = mix(self.img[box], np.asarray(ink), np.clip(out - m * 0.0, 0, 1) * 0.85)
        body = tint3(col, m.shape)
        if light and vol:
            b = self._blur(m, vol)
            gy, gx = np.gradient(b)
            lit = np.clip((gx * self.kx + gy * self.ky) * vol * 1.6, -1, 1)
            if self.hatch:                                                    # tkacki cień: kilka tonów z kreskowaniem na granicach
                xs = (np.arange(m.shape[1]) + box[1].start) / self.kx
                tri = np.abs((xs / 0.014) % 1.0 - 0.5) * 2 - 0.5
                lit = np.round((lit * 0.62 + tri[None] * 0.16 * (np.abs(lit) > 0.08)) * 6) / 6
            body = np.clip(body * (1 + lit * light * 1.5)[..., None], 0, 1)
        if edge:                                                             # obwódka zjada brzeg wypełnienia
            m2 = np.clip(self._blur(m, edge * 0.45) * 2 - 1, 0, 1)
        else:
            m2 = m
        self.img[box] = mix(self.img[box], body, m2 * op)
        if lift:
            self.relief[box] = np.maximum(self.relief[box], self._blur(m, vol) * lift * m)
        if tag is not None:
            self.tag[box] = np.where(m > 0.5, tag, self.tag[box])

    def line(self, pts, width, col, T=ID, op=1.0):
        self.put([("l", pts, width)], col, T, 0, 0, 0, op=op)


def tint3(col, shape):
    return np.zeros(shape + (3,)) + np.asarray(col, dtype=float)


# --- figury (jednostka: długość tułowia, przód w prawo, y w dół) -------------------------------------
def legs(p, T, col, sets, edge):
    for pts, wd in sets:
        p.put([("l", pts, wd)], col, T, 0.012 * T.s, 0.25, edge)


def stag(p, x, y, s, flip=False, rot=0.0, col=FAWN, edge=0.006, horn=CREAM):
    T = at(x, y, s, flip, rot)
    far = np.asarray(col) * 0.70
    legs(p, T, far, [([(0.26, 0.05), (0.40, 0.26), (0.60, 0.30), (0.66, 0.42)], [0.15, 0.08, 0.05, 0.045]),
                     ([(-0.36, 0.02), (-0.44, 0.24), (-0.62, 0.38), (-0.68, 0.54)], [0.22, 0.12, 0.055, 0.045])], edge)
    for beam in ([(0.54, -0.55), (0.40, -0.72), (0.42, -0.92), (0.54, -1.06)], [(0.60, -0.56), (0.62, -0.74), (0.72, -0.88), (0.86, -0.96)]):
        p.put([("l", beam, [0.045, 0.040, 0.032, 0.018])] +
              [("l", [beam[i], (beam[i][0] + 0.15, beam[i][1] - 0.10 + 0.02 * i)], [0.030, 0.012]) for i in (0, 1, 2)] +
              [("l", [beam[2], (beam[2][0] - 0.12, beam[2][1] - 0.08)], [0.026, 0.012])], horn, T, 0.01 * s, 0.2, edge * 0.8)
    p.put([("l", [(-0.44, -0.02), (0.0, 0.03), (0.34, -0.03)], [0.29, 0.26, 0.32]),
           ("l", [(0.34, -0.08), (0.50, -0.30), (0.57, -0.47)], [0.30, 0.19, 0.13]),
           ("l", [(0.55, -0.50), (0.68, -0.46), (0.80, -0.40)], [0.14, 0.105, 0.055]),
           ("s", [(0.50, -0.50), (0.36, -0.60), (0.34, -0.52), (0.44, -0.46)]),
           ("s", [(-0.54, -0.10), (-0.66, -0.12), (-0.62, 0.02), (-0.54, 0.04)]),
           ("l", [(0.36, 0.04), (0.54, 0.20), (0.46, 0.35), (0.54, 0.44)], [0.16, 0.085, 0.05, 0.045]),
           ("l", [(-0.44, 0.02), (-0.56, 0.20), (-0.74, 0.28), (-0.88, 0.42)], [0.26, 0.13, 0.055, 0.045])],
          col, T, 0.055 * s, 0.42, edge)
    p.put([("l", [(-0.24, 0.13), (0.04, 0.15), (0.24, 0.12)], [0.02, 0.05, 0.02])], CREAM, T, 0, 0, 0, op=0.6)
    p.put([("e", 0.645, -0.485, 0.014, 0.012)], INK, T, 0, 0, 0)
    for a, b in ((-0.3, -0.08), (-0.18, -0.03), (-0.05, -0.06), (0.08, -0.02), (0.2, -0.07)):
        p.put([("e", a, b, 0.013, 0.011)], CREAM, T, 0, 0, 0, op=0.55)


def hound(p, x, y, s, flip=False, rot=0.0, col=GREY, edge=0.005, collar=RED):
    T = at(x, y, s, flip, rot)
    legs(p, T, np.asarray(col) * 0.68, [([(0.30, 0.02), (0.52, 0.16), (0.68, 0.14)], [0.12, 0.06, 0.04]),
                                        ([(-0.36, 0.0), (-0.48, 0.18), (-0.66, 0.24), (-0.76, 0.34)], [0.18, 0.09, 0.045, 0.04])], edge)
    p.put([("l", [(-0.42, -0.02), (-0.12, -0.04), (0.10, 0.0), (0.34, 0.0)], [0.20, 0.15, 0.20, 0.25]),
           ("l", [(0.36, -0.06), (0.50, -0.18), (0.58, -0.22)], [0.18, 0.12, 0.12]),
           ("l", [(0.58, -0.23), (0.70, -0.20), (0.82, -0.16)], [0.13, 0.085, 0.04]),
           ("s", [(0.54, -0.27), (0.42, -0.24), (0.38, -0.16), (0.48, -0.17)]),
           ("l", [(-0.50, -0.06), (-0.66, -0.16), (-0.84, -0.30)], [0.05, 0.035, 0.015]),
           ("l", [(0.34, 0.04), (0.50, 0.22), (0.64, 0.26), (0.72, 0.24)], [0.13, 0.065, 0.042, 0.035]),
           ("l", [(-0.42, 0.0), (-0.58, 0.14), (-0.78, 0.16), (-0.90, 0.24)], [0.20, 0.10, 0.045, 0.04])],
          col, T, 0.045 * s, 0.42, edge)
    p.line([(0.42, -0.20), (0.52, -0.09)], 0.035, collar, T)
    p.put([("e", 0.645, -0.225, 0.013, 0.012)], INK, T, 0, 0, 0)


def boar(p, x, y, s, flip=False, col=BROWN, edge=0.005):
    T = at(x, y, s, flip)
    legs(p, T, np.asarray(col) * 0.6, [([(0.24, 0.10), (0.28, 0.32), (0.32, 0.40)], [0.14, 0.06, 0.05]),
                                       ([(-0.30, 0.10), (-0.24, 0.30), (-0.22, 0.40)], [0.16, 0.06, 0.05])], edge)
    p.put([("l", [(-0.40, 0.0), (0.0, -0.06), (0.26, -0.04), (0.50, 0.06), (0.74, 0.16)], [0.32, 0.44, 0.44, 0.28, 0.10]),
           ("l", [(0.30, 0.10), (0.38, 0.30), (0.42, 0.40)], [0.15, 0.065, 0.05]),
           ("l", [(-0.40, 0.08), (-0.38, 0.28), (-0.34, 0.40)], [0.18, 0.07, 0.05]),
           ("p", [(0.38, -0.14), (0.40, -0.30), (0.50, -0.12)]),
           ("l", [(-0.54, -0.06), (-0.66, -0.02), (-0.62, 0.08)], [0.03, 0.025, 0.015])], col, T, 0.06 * s, 0.4, edge)
    for i in range(9):
        a = -0.34 + i * 0.085
        yb = -0.20 - 0.07 * np.sin((a + 0.4) * 2.3)
        p.line([(a, yb + 0.03), (a - 0.05, yb - 0.07)], 0.022, np.asarray(col) * 0.5, T)
    p.line([(0.62, 0.16), (0.66, 0.08), (0.63, 0.03)], 0.028, CREAM, T)
    p.put([("e", 0.52, 0.0, 0.016, 0.014)], CREAM, T, 0, 0, 0)


def lion(p, x, y, s, flip=False, col=OCHRE, edge=0.006):
    """Wspięta bestia z grzywą (pionowy tułów)."""
    T = at(x, y, s, flip)
    legs(p, T, np.asarray(col) * 0.72, [([(0.10, -0.12), (0.30, -0.10), (0.42, -0.02)], [0.13, 0.08, 0.08]),
                                        ([(-0.06, 0.30), (0.10, 0.40), (0.06, 0.58), (0.18, 0.62)], [0.18, 0.12, 0.06, 0.07])], edge)
    p.put([("l", [(-0.24, 0.40), (-0.46, 0.30), (-0.50, 0.02), (-0.36, -0.16), (-0.46, -0.34)], [0.05, 0.045, 0.04, 0.04, 0.05]),
           ("s", [(-0.46, -0.30), (-0.38, -0.42), (-0.46, -0.56), (-0.56, -0.42)])], col, T, 0.02 * s, 0.3, edge)
    p.put([("l", [(-0.16, 0.36), (-0.10, 0.10), (0.02, -0.16)], [0.28, 0.20, 0.30]),
           ("l", [(0.02, -0.22), (0.22, -0.32), (0.38, -0.44)], [0.15, 0.085, 0.09]),
           ("l", [(-0.18, 0.40), (-0.20, 0.58), (-0.32, 0.72), (-0.18, 0.78)], [0.22, 0.12, 0.065, 0.075])], col, T, 0.05 * s, 0.42, edge)
    a = np.linspace(0, 2 * np.pi, 22, endpoint=False)
    r = np.where(np.arange(22) % 2, 0.235, 0.165)
    p.put([("p", np.stack([0.04 + np.cos(a) * r, -0.42 + np.sin(a) * r * 1.08], 1))], np.asarray(col) * 0.62, T, 0.03 * s, 0.3, edge)
    p.put([("l", [(0.05, -0.45), (0.16, -0.42), (0.23, -0.39)], [0.21, 0.15, 0.09]), ("e", -0.03, -0.55, 0.035, 0.04)], col, T, 0.03 * s, 0.4, edge * 0.7)
    p.put([("e", 0.12, -0.47, 0.015, 0.015)], INK, T, 0, 0, 0)
    p.line([(0.14, -0.375), (0.24, -0.36)], 0.014, INK, T)


def raven(p, x, y, s, flip=False, col=c(48, 50, 58), edge=0.005):
    T = at(x, y, s, flip)
    p.put([("l", [(-0.50, 0.26), (-0.18, 0.06), (0.14, -0.04), (0.26, -0.22)], [0.10, 0.30, 0.34, 0.20]),
           ("p", [(0.32, -0.30), (0.56, -0.20), (0.32, -0.16)]),
           ("l", [(-0.02, 0.18), (0.0, 0.40)], [0.05, 0.03]), ("l", [(0.12, 0.16), (0.14, 0.40)], [0.05, 0.03])], col, T, 0.05 * s, 0.45, edge)
    for i in range(3):
        p.put([("s", [(0.14 - i * 0.06, -0.10 + i * 0.03), (-0.20 - i * 0.05, -0.38 + i * 0.13), (-0.58, -0.44 + i * 0.20), (-0.22 - i * 0.04, -0.06 + i * 0.07)])],
              np.asarray(col) * (1.5 - i * 0.18), T, 0.03 * s, 0.4, edge)
    p.put([("e", 0.28, -0.25, 0.018, 0.018)], CREAM, T, 0, 0, 0)


def horse(p, x, y, s, flip=False, col=BROWN, edge=0.006, gallop=True, trap=RED):
    T = at(x, y, s, flip)
    far = np.asarray(col) * 0.62
    if gallop:
        a = [([(0.30, 0.10), (0.52, 0.28), (0.72, 0.26), (0.78, 0.36)], [0.17, 0.09, 0.06, 0.07]),
             ([(-0.36, 0.08), (-0.44, 0.34), (-0.64, 0.46), (-0.72, 0.60)], [0.22, 0.12, 0.06, 0.07])]
        b = [("l", [(0.36, 0.10), (0.62, 0.20), (0.60, 0.40), (0.70, 0.50)], [0.18, 0.095, 0.06, 0.07]),
             ("l", [(-0.42, 0.06), (-0.60, 0.28), (-0.80, 0.34), (-0.92, 0.46)], [0.26, 0.13, 0.065, 0.07])]
    else:
        a = [([(0.26, 0.12), (0.26, 0.38), (0.24, 0.62), (0.29, 0.66)], [0.15, 0.08, 0.055, 0.075]),
             ([(-0.30, 0.10), (-0.26, 0.36), (-0.32, 0.62), (-0.27, 0.66)], [0.22, 0.10, 0.055, 0.075])]
        b = [("l", [(0.34, 0.12), (0.46, 0.32), (0.40, 0.50), (0.46, 0.54)], [0.17, 0.09, 0.055, 0.075]),
             ("l", [(-0.40, 0.08), (-0.44, 0.36), (-0.50, 0.62), (-0.45, 0.66)], [0.24, 0.11, 0.055, 0.075])]
    legs(p, T, far, a, edge)
    p.put([("l", [(-0.52, -0.08), (-0.74, 0.0), (-0.84, 0.20), (-0.80, 0.36)], [0.06, 0.12, 0.10, 0.02])], far, T, 0.02 * s, 0.3, edge)
    p.put([("l", [(-0.40, 0.0), (0.0, 0.04), (0.32, 0.0)], [0.36, 0.32, 0.36]),
           ("l", [(0.34, -0.06), (0.52, -0.30), (0.60, -0.46)], [0.32, 0.20, 0.16]),
           ("l", [(0.58, -0.50), (0.72, -0.40), (0.84, -0.28)], [0.16, 0.125, 0.085]),
           ("p", [(0.54, -0.54), (0.55, -0.68), (0.62, -0.55)])] + b, col, T, 0.06 * s, 0.42, edge)
    p.put([("l", [(0.52, -0.56), (0.42, -0.36), (0.26, -0.18)], [0.05, 0.11, 0.05])], far * 0.8, T, 0.02 * s, 0.3, edge * 0.6)
    p.put([("e", 0.66, -0.48, 0.016, 0.014)], INK, T, 0, 0, 0)
    p.put([("s", [(-0.20, -0.19), (0.18, -0.17), (0.22, 0.12), (-0.02, 0.17), (-0.24, 0.12)])], trap, T, 0.03 * s, 0.25, edge)
    p.line([(0.76, -0.38), (0.48, -0.20), (0.16, -0.26)], 0.018, c(60, 40, 28), T)
    p.line([(0.70, -0.52), (0.76, -0.33)], 0.018, c(60, 40, 28), T)
    p.line([(0.20, -0.04), (0.42, 0.04), (0.50, -0.02)], 0.028, c(60, 40, 28), T)
    return T


def rider(p, x, y, s, flip=False, coat=BLUE, hood=RED, horse_col=BROWN, gallop=True, tool="wlocznia", trap=WINE, edge=0.006):
    T = at(x, y, s, flip)
    horse(p, x, y, s, flip, horse_col, edge, gallop, trap)
    # płaszcz za plecami, tułów, noga, ramię, głowa w kapturze
    p.put([("s", [(-0.06, -0.62), (-0.30, -0.46), (-0.52, -0.26), (-0.56, -0.10), (-0.30, -0.14), (-0.10, -0.22)])], np.asarray(hood) * 0.8, T, 0.04 * s, 0.4, edge)
    p.put([("l", [(0.0, -0.16), (0.10, 0.06), (0.06, 0.28)], [0.16, 0.11, 0.075]), ("l", [(0.05, 0.28), (0.18, 0.30)], [0.07, 0.04])],
          c(84, 62, 46), T, 0.03 * s, 0.35, edge)
    p.put([("l", [(-0.02, -0.14), (-0.01, -0.36), (0.0, -0.54)], [0.25, 0.20, 0.23]), ("s", [(-0.16, -0.16), (0.14, -0.16), (0.18, 0.02), (-0.18, 0.02)])],
          coat, T, 0.045 * s, 0.4, edge)
    p.line([(-0.12, -0.20), (0.13, -0.20)], 0.03, GOLD, T)
    p.put([("l", [(0.0, -0.52), (0.14, -0.38), (0.30, -0.38)], [0.10, 0.085, 0.06])], np.asarray(coat) * 1.15, T, 0.02 * s, 0.35, edge)
    p.put([("s", [(-0.13, -0.58), (-0.10, -0.80), (0.03, -0.86), (0.12, -0.74), (0.10, -0.60), (0.0, -0.54)])], hood, T, 0.03 * s, 0.35, edge)
    p.put([("e", 0.055, -0.70, 0.052, 0.070)], c(188, 146, 112), T, 0.02 * s, 0.25, 0)
    if tool == "wlocznia":
        p.put([("l", [(-0.55, -0.50), (0.98, -0.29)], 0.030)], c(150, 112, 70), T, 0, 0, edge * 0.7)
        p.put([("p", [(0.94, -0.345), (1.18, -0.262), (0.94, -0.245)])], c(176, 176, 166), T, 0.01 * s, 0.3, edge * 0.7)
    p.put([("e", 0.31, -0.385, 0.036, 0.036)], c(180, 138, 104), T, 0, 0, edge * 0.5)


def tree(p, x, y, h, rng, col=GREEN, edge=0.006, wide=0.42, fruit=None):
    """Drzewo: pień z korzeniami i korona z kęp liści, jaśniejszych od lewej góry."""
    T = at(x, y, h)
    p.put([("l", [(0.0, 0.02), (0.01, -0.25), (-0.01, -0.55)], [0.085, 0.055, 0.04]),
           ("l", [(0.0, -0.32), (0.10, -0.50), (0.16, -0.62)], [0.035, 0.028, 0.016]),
           ("l", [(0.0, -0.36), (-0.10, -0.52), (-0.17, -0.64)], [0.035, 0.028, 0.016]),
           ("p", [(-0.09, 0.03), (0.0, -0.10), (0.09, 0.03)])], c(88, 68, 50), T, 0.015 * h, 0.4, edge)
    clumps = []
    for i in range(15):
        a = rng.uniform(0, 2 * np.pi)
        r = np.sqrt(rng.random())
        clumps.append((np.cos(a) * r * wide * 0.62, -0.70 + np.sin(a) * r * 0.24, rng.uniform(0.10, 0.15)))
    for cx, cy, r in sorted(clumps, key=lambda t: t[1] - t[0] * 0.2):
        a = np.linspace(0, 2 * np.pi, 18, endpoint=False)
        rr = r * (1 + 0.16 * np.cos(a * 9) * np.where(np.arange(18) % 2, 1, -1))
        tone = 0.80 + 0.35 * np.clip((-cy - 0.45) / 0.5, 0, 1) + rng.uniform(-0.05, 0.05)
        p.put([("s", np.stack([cx + np.cos(a) * rr, cy + np.sin(a) * rr], 1))], np.asarray(col) * tone, T, 0.045 * h, 0.55, edge * 0.8)
    for _ in range(int(120 * min(1.0, h))):
        cx, cy, r = clumps[rng.integers(len(clumps))]
        a, d = rng.uniform(0, 2 * np.pi), rng.uniform(0.1, 0.95) * r
        lx, ly = cx + np.cos(a) * d, cy + np.sin(a) * d
        ln = 0.030
        p.line([(lx, ly), (lx + ln * np.cos(a), ly + ln * 0.6)], 0.010 + 0.004 * rng.random(), mix3(col, c(150, 152, 98), rng.uniform(0.25, 0.7)), T)
    if fruit is not None:
        for _ in range(16):
            cx, cy, r = clumps[rng.integers(len(clumps))]
            p.put([("e", cx + rng.uniform(-r, r) * 0.7, cy + rng.uniform(-r, r) * 0.7, 0.014, 0.014)], fruit, T, 0, 0, edge * 0.3)


def mix3(a, b, t):
    return np.asarray(a) * (1 - t) + np.asarray(b) * t


def plant(p, x, y, s, rng, col):
    """Kwiat na łące: łodyga, liście, główka z płatkami."""
    lean = rng.uniform(-0.25, 0.25)
    T = at(x, y, s, rng.random() < 0.5)
    leaf = mix3(MOSS, c(128, 130, 80), rng.random() * 0.6)
    for k in range(rng.integers(2, 4)):
        tx, ty = (k - 0.8) * 0.34 + lean, -0.85 + abs(k - 1) * 0.28
        p.line([(0, 0), (tx * 0.4, ty * 0.55), (tx, ty)], [0.07, 0.055, 0.04], leaf, T)
        for q in range(5):
            a = q * 2 * np.pi / 5 + 0.3
            p.put([("e", tx + np.cos(a) * 0.12, ty + np.sin(a) * 0.12, 0.085, 0.085)], col, T, 0, 0, 0)
        p.put([("e", tx, ty, 0.055, 0.055)], OCHRE, T, 0, 0, 0)
    for sg in (-1, 1):
        p.put([("s", [(0, 0), (sg * 0.16, -0.20), (sg * 0.42, -0.24), (sg * 0.20, -0.04)])], leaf, T, 0, 0, 0)


def meadow(p, rng, count, area, size, cols, avoid=None):
    for i in range(count):
        x, y = rng.uniform(area[0], area[2]), rng.uniform(area[1], area[3])
        if avoid is None or not avoid(x, y):
            plant(p, x, y, size * rng.uniform(0.75, 1.25), rng, cols[rng.integers(len(cols))])


def star(x, y, r, points=7, inner=0.45, rot=0.0):
    if points == 4:                                                           # drobny wzór: romb zamiast gwiazdki-krzyżyka
        return ("p", np.array([(x, y - r), (x + r * 0.72, y), (x, y + r), (x - r * 0.72, y)]))
    if points in (6, 8):
        points, inner = (7, inner) if points == 6 else (12, 0.62)
    a = np.arange(points * 2) * np.pi / points - np.pi / 2 + rot
    rr = np.where(np.arange(points * 2) % 2, r * inner, r)
    return ("p", np.stack([x + np.cos(a) * rr, y + np.sin(a) * rr], 1))


def tower(p, x, y, s, col, dark, edge=0.006, vol=0.03, lift=0.0, light=0.35):
    """Neutralne godło: wieża z blankami, bramą i dwoma oknami (szerokość ok. 0.62 s, wysokość s)."""
    T = at(x, y, s)
    top = [(-0.31, -0.30), (-0.31, -0.50), (-0.19, -0.50), (-0.19, -0.41), (-0.065, -0.41), (-0.065, -0.50), (0.065, -0.50),
           (0.065, -0.41), (0.19, -0.41), (0.19, -0.50), (0.31, -0.50), (0.31, -0.30), (0.23, -0.22)]
    p.put([("p", top + [(0.23, 0.38), (0.32, 0.50), (-0.32, 0.50), (-0.23, 0.38), (-0.23, -0.22)])], col, T, vol, light, edge, lift=lift)
    if lift:
        return T
    p.line([(-0.24, -0.215), (0.24, -0.215)], 0.022, dark, T)
    p.line([(-0.25, 0.385), (0.25, 0.385)], 0.018, dark, T)
    p.put([("p", [(-0.10, 0.50), (-0.10, 0.27), (-0.07, 0.19), (0.0, 0.14), (0.07, 0.19), (0.10, 0.27), (0.10, 0.50)])], dark, T, 0, 0, 0)
    for sx in (-0.11, 0.11):
        p.put([("p", [(sx - 0.013, -0.13), (sx, -0.15), (sx + 0.013, -0.13), (sx + 0.013, 0.05), (sx - 0.013, 0.05)])], dark, T, 0, 0, 0)
    for r in range(5):
        yy = -0.13 + r * 0.10
        for q in range(4):
            xx = -0.17 + q * 0.115 + (r % 2) * 0.055
            if abs(xx) < 0.21 and not (abs(xx) < 0.14 and yy > 0.12) and not (abs(abs(xx) - 0.11) < 0.05 and -0.12 < yy < 0.04):
                p.line([(xx - 0.02, yy), (xx + 0.03, yy)], 0.010, mix3(col, dark, 0.5), T)
    return T


def castle(p, x, y, s, rng, wall=c(158, 146, 118), roof=c(96, 52, 44), edge=0.006):
    """Zamek na wzgórzu (szerokość ok. 1.5 s): wieże od najdalszej do najbliższej."""
    T = at(x, y, s)

    def tow(cx, base, w, h, cone, tone=1.0):
        col = np.asarray(wall) * tone
        p.put([("p", [(cx - w / 2, base), (cx - w / 2, base - h), (cx + w / 2, base - h), (cx + w / 2, base)])], col, T, 0.05 * s, 0.6, edge)
        hw = w * 0.62
        cren = []
        k = 5
        for i in range(k):
            a = cx - hw + 2 * hw * i / k
            cren += [(a, base - h - 0.075), (a + 2 * hw / k * 0.55, base - h - 0.075), (a + 2 * hw / k * 0.55, base - h - 0.04), (a + 2 * hw / k, base - h - 0.04)]
        p.put([("p", [(cx - hw, base - h + 0.02)] + cren + [(cx + hw, base - h + 0.02)])], col * 1.08, T, 0.03 * s, 0.3, edge)
        if cone:
            p.put([("p", [(cx - hw * 0.95, base - h - 0.05), (cx, base - h - 0.05 - cone), (cx + hw * 0.95, base - h - 0.05)])], np.asarray(roof) * tone, T, 0.05 * s, 0.7, edge)
            top = base - h - 0.05 - cone
            p.line([(cx, top + 0.01), (cx, top - 0.10)], 0.010, INK, T)
            p.put([("p", [(cx, top - 0.10), (cx + 0.13, top - 0.075), (cx + 0.09, top - 0.06), (cx + 0.13, top - 0.035), (cx, top - 0.04)])], RED, T, 0, 0, edge * 0.4)
        for i in range(int(h / 0.16)):
            yy = base - h + 0.10 + i * 0.16
            if yy < base - 0.05:
                p.put([("p", [(cx - 0.012, yy), (cx + 0.012, yy), (cx + 0.012, yy + 0.055), (cx - 0.012, yy + 0.055)])], INK, T, 0, 0, 0)
        for _ in range(int(h * w * 160)):
            a, b = cx + rng.uniform(-0.42, 0.36) * w, base - rng.uniform(0.02, h)
            p.line([(a, b), (a + 0.022, b)], 0.006, col * 0.72, T, op=0.8)
    tow(-0.12, 0.0, 0.22, 0.95, 0.34, 0.86)
    tow(0.26, 0.0, 0.18, 0.72, 0.28, 0.82)
    tow(-0.48, 0.0, 0.17, 0.62, 0.26, 0.84)
    tow(0.05, 0.0, 0.42, 0.55, 0, 0.96)
    tow(0.56, 0.05, 0.20, 0.52, 0.26, 1.0)
    tow(-0.66, 0.05, 0.20, 0.46, 0.24, 1.0)
    p.put([("p", [(-0.60, 0.06), (-0.60, -0.24), (0.50, -0.24), (0.50, 0.06)])], np.asarray(wall) * 1.02, T, 0.04 * s, 0.4, edge)
    for i in range(11):
        a = -0.60 + i * 0.102
        p.put([("p", [(a, -0.23), (a, -0.29), (a + 0.055, -0.29), (a + 0.055, -0.23)])], np.asarray(wall) * 1.02, T, 0, 0, edge * 0.7)
    for _ in range(60):
        a, b = rng.uniform(-0.57, 0.45), rng.uniform(-0.20, 0.03)
        p.line([(a, b), (a + 0.03, b)], 0.006, np.asarray(wall) * 0.74, T, op=0.8)
    tow(-0.16, 0.08, 0.15, 0.36, 0, 1.08)
    tow(0.10, 0.08, 0.15, 0.36, 0, 1.08)
    p.put([("p", [(-0.095, 0.08), (-0.095, -0.08), (-0.03, -0.15), (0.035, -0.08), (0.035, 0.08)])], INK, T, 0, 0, edge)
    for i in range(3):
        p.line([(-0.075 + i * 0.045, 0.07), (-0.075 + i * 0.045, -0.09)], 0.006, GREY, T)


def vine_border(p, width, ground, line, leaf, flower, seed, inset=0.0):
    """Bordiura: tło, dwa paski, falująca wić z liśćmi i rozetami; narożniki zajmują kwadraty z gwiazdą."""
    rng = np.random.default_rng(seed)
    w, h, b = p.w - inset * 2, p.h - inset * 2, width
    o = inset

    def rect(x0, y0, x1, y1, col):
        p.put([("p", [(o + x0, o + y0), (o + x1, o + y0), (o + x1, o + y1), (o + x0, o + y1)])], col, vol=0, light=0, edge=0)
    for r in ((0, 0, w, b), (0, h - b, w, h), (0, 0, b, h), (w - b, 0, w, h)):
        rect(*r, ground)
    for side in range(4):
        ln = (w if side < 2 else h) - 2 * b
        waves = max(2, int(round(ln / (b * 2.6))))

        def pt(t, off, side=side, ln=ln):
            a = b + t * ln
            q = [b / 2 + off, h - b / 2 + off, b / 2 + off, w - b / 2 + off][side]
            return (o + a, o + q) if side < 2 else (o + q, o + a)
        ts = np.linspace(0, 1, waves * 8 + 1)
        p.line([pt(t, np.sin(t * waves * 2 * np.pi) * b * 0.22) for t in ts], b * 0.055, mix3(leaf, line, 0.35))
        for i in range(waves * 2):
            t = (i + 0.5) / (waves * 2)
            sg = 1 if i % 2 == 0 else -1
            x, y = pt(t, -sg * b * 0.10)
            col = flower[i % len(flower)]
            for q in range(6):
                a = q * np.pi / 3
                p.put([("e", x + np.cos(a) * b * 0.105, y + np.sin(a) * b * 0.105, b * 0.075, b * 0.075)], col, vol=0, light=0, edge=b * 0.012)
            p.put([("e", x, y, b * 0.06, b * 0.06)], GOLD, vol=0, light=0, edge=0)
            for dt in (-0.30, 0.30):
                bx, by = pt(t + dt / (waves * 2), sg * b * 0.10)
                ex, ey = pt(t + dt * 1.9 / (waves * 2), sg * b * rng.uniform(0.28, 0.36) * (1 if dt < 0 else -0.6))
                p.put([("l", [(bx, by), ((bx + ex) / 2, (by + ey) / 2), (ex, ey)], [b * 0.03, b * 0.13, b * 0.02])], leaf, vol=b * 0.05, light=0.3, edge=b * 0.012)
    for x0 in (0, w - b):
        for y0 in (0, h - b):
            rect(x0, y0, x0 + b, y0 + b, mix3(ground, INK, 0.35))
            p.put([star(o + x0 + b / 2, o + y0 + b / 2, b * 0.36, 8, 0.5)], GOLD, vol=b * 0.06, light=0.3, edge=b * 0.02)
            p.put([("e", o + x0 + b / 2, o + y0 + b / 2, b * 0.10, b * 0.10)], ground, vol=0, light=0, edge=0)
    for e, col in ((b, line), (b * 0.05, line)):
        t = b * 0.045
        for r in ((e - t, e - t, w - e + t, e + t), (e - t, h - e - t, w - e + t, h - e + t), (e - t, e - t, e + t, h - e + t), (w - e - t, e - t, w - e + t, h - e + t)):
            rect(*r, col)


# --- wykończenie tkanin -----------------------------------------------------------------------------
def woven(p, seed, mean, rib=(0.0060, 0.0050), pile=0.0, fade=0.35, dirt=0.35, warp=0.004, foot=0.0, thick=0.0010, sat=0.78):
    """Rysunek -> tkanina: nierówny ścieg, żeberka splotu, zmienność przędzy, spłowienie, kurz. pile > 0: dywan strzyżony."""
    k = Canvas(p.w, p.h)
    rng = np.random.default_rng(seed)
    nx, ny = int(round(p.w / rib[0])), int(round(p.h / rib[1]))
    # krawędzie rysunku idą schodkami nici
    ox, oy = k.gn(0.30, seed + 1, 3.0) * warp, k.gn(0.30, seed + 2, 3.0) * warp
    cx = (np.floor(k.X / p.w * nx) + 0.5) * p.w / nx - k.X
    cy = (np.floor(k.Y / p.h * ny) + 0.5) * p.h / ny - k.Y
    img = k.sample(p.img, ox + cx * 0.7, oy + cy * 0.7)
    u, v = k.X / p.w * nx, k.Y / p.h * ny
    iu, iv = np.floor(u).astype(int), np.floor(v).astype(int)
    prof_u, prof_v = np.sin((u - iu) * np.pi), np.sin((v - iv) * np.pi)
    yarn = rng.normal(0, 1, (ny, 8))[iv % ny, (iu * 8 // nx) % 8]
    knot = rng.normal(0, 1, (ny, nx))[iv % ny, iu % nx]
    h = (prof_v * 0.65 + prof_u * 0.35) if not pile else prof_u * prof_v
    grey = cc.lum(img)[..., None]
    img = grey + (img - grey) * sat
    img = img * (0.86 + 0.20 * h + yarn * 0.030 + knot * (0.030 + pile * 8))[..., None]
    f = smooth(-1.2, 2.2, k.gn(0.6, seed + 3, 2.2))
    img = mix(img, grey * c(255, 238, 205) * 0.80 + 0.06, f * fade)
    d = smooth(-0.2, 2.4, k.gn(0.5, seed + 4, 1.9))
    img = mix(img, img * c(150, 134, 112), d * dirt)
    if foot:
        img = img * (1 - foot * smooth(p.h * 0.80, p.h, k.Y + k.gn(0.3, seed + 5) * 0.05))[..., None]
    m = Mat(k, (0, 0, 0), 0.92)
    m.alb = np.clip(img, 0, 1)
    m.h = h * thick + p.relief + knot * thick * 0.15 + k.gn(0.35, seed + 6, 2.8) * 0.0015
    m.rough = 0.92 - f * 0.04
    return m, dict(mean=mean, ao=0.45, normal=0.8, radii=(0.003, 0.010, 0.05), wear=0.05)


def hills(p, tiers, seed):
    """Piętra łąki jak na gobelinach: każde niższe zasłania wyższe. tiers: (y, amplituda, kolor)."""
    for i, (y, amp, col) in enumerate(tiers):
        rng = np.random.default_rng(seed + i)
        f = rng.uniform(1.2, 2.6)
        a = rng.uniform(0, 6)
        xs = np.linspace(-0.1, p.w + 0.1, 26)
        top = [(x, y + amp * np.sin(x * f + a) + amp * 0.35 * np.sin(x * f * 2.7 + a * 2)) for x in xs]
        p.put([("p", top + [(p.w + 0.1, p.h + 0.1), (-0.1, p.h + 0.1)])], col, vol=0.05, light=0.5, edge=0.006)


def tapestry_a():
    """Polowanie na jelenia w lesie."""
    p = Pic(2.0, 3.0, c(112, 116, 98))
    rng = np.random.default_rng(41)
    hills(p, [(0.62, 0.05, c(74, 88, 78)), (0.95, 0.06, c(58, 72, 58))], 42)
    for x, y, h in ((0.36, 0.95, 0.62), (1.68, 0.92, 0.66), (1.02, 0.86, 0.50), (0.68, 0.98, 0.56), (1.36, 0.98, 0.58)):
        tree(p, x, y, h, rng, mix3(GREEN, c(70, 92, 92), 0.55))
    hills(p, [(1.22, 0.05, c(48, 62, 46))], 45)
    tree(p, 0.33, 1.62, 1.05, rng, c(74, 88, 54), fruit=c(150, 60, 44))
    tree(p, 1.72, 1.70, 1.10, rng, c(66, 80, 56))
    rider(p, 1.02, 1.34, 0.50, coat=c(58, 74, 100), hood=RED, horse_col=c(176, 160, 134))
    hills(p, [(1.78, 0.04, c(40, 52, 40))], 47)
    stag(p, 1.17, 2.13, 0.54, rot=-0.10, col=c(140, 104, 72))
    hound(p, 0.47, 2.20, 0.30, rot=-0.08, col=c(172, 160, 136))
    hills(p, [(2.46, 0.03, c(33, 43, 35))], 49)
    hound(p, 1.20, 2.56, 0.38, rot=0.02, col=c(112, 84, 60), collar=CREAM)
    boxes = [(1.17, 2.06, 0.56, 0.50), (0.47, 2.20, 0.32, 0.18), (1.20, 2.56, 0.42, 0.18), (1.02, 1.30, 0.56, 0.48)]

    def busy(x, y):
        return any(abs(x - a) < w and abs(y - b) < h for a, b, w, h in boxes)
    cols = [c(176, 88, 72), CREAM, c(112, 122, 142), c(186, 146, 84)]
    meadow(p, rng, 190, (0.24, 1.82, 1.78, 2.78), 0.085, cols, busy)
    meadow(p, rng, 60, (0.24, 1.30, 1.78, 1.76), 0.060, cols, busy)
    vine_border(p, 0.19, WINE, GOLD, MOSS, [CREAM, c(116, 126, 146)], 51)
    return woven(p, 60, (0.285, 0.262, 0.205), foot=0.22)


def tapestry_b():
    """Zamek na wzgórzu i jeźdźcy na drodze."""
    p = Pic(2.0, 3.0, c(158, 148, 122))
    rng = np.random.default_rng(71)
    for i in range(7):                                                        # smugi chmur
        x, y = rng.uniform(0.2, 1.8), rng.uniform(0.28, 0.8)
        p.put([("l", [(x - 0.3, y), (x, y - 0.03), (x + 0.32, y + 0.01)], [0.02, 0.09, 0.02])], c(186, 176, 148), vol=0.02, light=0.3, edge=0.004)
    hills(p, [(1.10, 0.07, c(104, 116, 112)), (1.32, 0.06, c(84, 98, 82))], 72)
    p.put([("s", [(-0.2, 2.1), (0.25, 1.72), (0.52, 1.30), (0.85, 1.10), (1.25, 1.10), (1.55, 1.32), (1.80, 1.75), (2.3, 2.1), (1.0, 2.5)])], c(78, 90, 58), vol=0.12, light=0.7, edge=0.007)
    castle(p, 1.04, 1.18, 0.74, rng)
    # kręta droga od bramy na dół
    road = [(1.02, 1.24), (1.12, 1.36), (0.82, 1.52), (0.74, 1.68), (1.20, 1.84), (1.38, 2.02), (0.98, 2.24), (0.70, 2.50), (0.80, 2.9)]
    p.put([("l", road, [0.06, 0.07, 0.09, 0.11, 0.14, 0.18, 0.22, 0.28, 0.34])], c(166, 146, 106), vol=0.05, light=0.3, edge=0.006)
    for x, y, h in ((0.40, 1.60, 0.42), (1.56, 1.52, 0.40), (0.52, 1.86, 0.50), (1.62, 1.90, 0.56), (0.32, 2.28, 0.72), (1.70, 2.42, 0.82)):
        tree(p, x, y, h, rng, mix3(c(82, 94, 58), GREEN, rng.random()))
    rider(p, 1.02, 1.72, 0.20, coat=RED, hood=NIGHT, horse_col=c(110, 78, 54), gallop=False, tool="", edge=0.004)
    rider(p, 1.30, 1.98, 0.28, flip=True, coat=BLUE, hood=OCHRE, horse_col=c(178, 166, 142), gallop=False, tool="", edge=0.005)
    rider(p, 0.90, 2.34, 0.44, flip=False, coat=c(120, 44, 38), hood=c(60, 72, 96), horse_col=c(92, 66, 46), gallop=False, trap=OCHRE, tool="")
    hound(p, 1.44, 2.58, 0.26, col=c(168, 156, 132))
    cols = [c(170, 84, 68), CREAM, c(186, 150, 88), c(104, 116, 140)]
    meadow(p, rng, 34, (0.24, 2.42, 0.54, 2.78), 0.075, cols)
    meadow(p, rng, 60, (1.20, 2.36, 1.78, 2.78), 0.075, cols, lambda x, y: abs(x - 1.44) < 0.3 and abs(y - 2.58) < 0.14)
    vine_border(p, 0.19, c(44, 56, 78), GOLD, MOSS, [c(168, 80, 64), CREAM], 81)
    return woven(p, 90, (0.352, 0.312, 0.232), foot=0.18)


def tapestry_c():
    """Medaliony z bestiami na granatowym polu, w środku wieża i trzy gwiazdy."""
    p = Pic(2.0, 3.0, c(40, 50, 70))
    x0, y0, x1, y1 = 0.24, 0.24, 1.76, 2.76
    for i in range(-2, 24):                                                   # romby w tle
        for j in range(-2, 40):
            x, y = x0 + (i + (j % 2) * 0.5) * 0.105, y0 + j * 0.075
            if x0 - 0.02 < x < x1 + 0.02 and y0 - 0.02 < y < y1 + 0.02:
                p.put([("p", [(x, y - 0.020), (x + 0.015, y), (x, y + 0.020), (x - 0.015, y)])], c(94, 92, 84), vol=0, light=0, edge=0)
    cen = [(0.62, 0.66), (1.38, 0.66), (0.62, 2.34), (1.38, 2.34)]
    beasts = [lambda x, y: stag(p, x - 0.02, y + 0.10, 0.27, edge=0.005), lambda x, y: lion(p, x + 0.01, y - 0.02, 0.34, True, edge=0.005),
              lambda x, y: boar(p, x - 0.02, y + 0.0, 0.36), lambda x, y: raven(p, x + 0.02, y + 0.0, 0.42, True, c(58, 60, 72))]
    for (x, y), beast, field in zip(cen, beasts, (WINE, c(62, 76, 58), c(62, 76, 58), c(128, 100, 66))):
        for r, col in ((0.345, GOLD), (0.318, NIGHT), (0.290, GOLD), (0.272, field)):
            p.put([("e", x, y, r, r)], col, vol=0.02, light=0.25, edge=0.004)
        for q in range(20):
            a = q * np.pi / 10
            p.put([("e", x + np.cos(a) * 0.304, y + np.sin(a) * 0.304, 0.012, 0.012)], CREAM, vol=0, light=0, edge=0)
        beast(x, y)
    # tarcza pośrodku, po bokach wspięte bestie
    sh = [(-0.30, -0.36), (0.0, -0.40), (0.30, -0.36), (0.30, 0.0), (0.20, 0.26), (0.0, 0.42), (-0.20, 0.26), (-0.30, 0.0)]
    p.put([("p", spline([(a * 1.08, b * 1.07) for a, b in sh], True))], GOLD, at(1.0, 1.50, 1.0), 0.03, 0.3, 0.007)
    p.put([("p", spline(sh, True))], c(116, 40, 36), at(1.0, 1.50, 1.0), 0.05, 0.3, 0.005)
    tower(p, 1.0, 1.60, 0.40, CREAM, WINE)
    p.put([star(0.83, 1.29, 0.050), star(1.0, 1.25, 0.056), star(1.17, 1.29, 0.050)], GOLD, vol=0.01, light=0.3, edge=0.005)
    lion(p, 0.50, 1.50, 0.42)
    lion(p, 1.50, 1.50, 0.42, True)
    for x, y in ((1.0, 0.44), (1.0, 0.92), (1.0, 2.10), (1.0, 2.56), (0.32, 1.06), (1.68, 1.06), (0.32, 1.94), (1.68, 1.94)):
        p.put([star(x, y, 0.062, 8, 0.45)], GOLD, vol=0.012, light=0.3, edge=0.005)
        p.put([("e", x, y, 0.016, 0.016)], RED, vol=0, light=0, edge=0)
    vine_border(p, 0.19, c(88, 38, 34), GOLD, c(110, 112, 70), [CREAM, c(104, 116, 138)], 101)
    return woven(p, 110, (0.262, 0.215, 0.178), foot=0.2)


def banner():
    """Długa chorągiew 0.9 x 3.6 m: wieża i trzy gwiazdy, niżej romby; dół na jaskółczy ogon wycina siatka."""
    p = Pic(0.9, 3.6, c(116, 38, 36))
    for j in range(60):                                                       # tło tkane we wzór ton w ton
        for i in range(12):
            x, y = (i + (j % 2) * 0.5) * 0.082, j * 0.062
            p.put([star(x, y, 0.017, 4, 0.35)], c(136, 54, 46), vol=0, light=0, edge=0)
    b = 0.062
    for e, wd, col in ((b, 0.022, GOLD), (0.022, 0.044, c(52, 32, 34)), (b + 0.030, 0.006, GOLD)):
        for q in ([(e, -0.1), (e, 3.7)], [(0.9 - e, -0.1), (0.9 - e, 3.7)], [(0, e), (0.9, e)]):
            p.line(q, wd, col)
    p.put([star(0.45, 0.46, 0.092), star(0.225, 0.60, 0.076), star(0.675, 0.60, 0.076)], GOLD, vol=0.02, light=0.35, edge=0.008, lift=0.0008)
    tower(p, 0.45, 1.26, 0.92, c(196, 178, 140), c(62, 28, 28), 0.009, 0.04)
    p.line([(0.13, 1.86), (0.77, 1.86)], 0.018, GOLD)
    for j in range(7):
        y = 2.08 + j * 0.22
        s = 0.085 * (1 - j * 0.06)
        for x in ((0.45,) if j % 2 else (0.27, 0.63)):
            p.put([("p", [(x, y - s * 1.25), (x + s, y), (x, y + s * 1.25), (x - s, y)])], GOLD, vol=0.015, light=0.3, edge=0.006)
            p.put([("p", [(x, y - s * 0.8), (x + s * 0.62, y), (x, y + s * 0.8), (x - s * 0.62, y)])], c(58, 30, 32), vol=0, light=0, edge=0)
            p.put([star(x, y, s * 0.36, 4, 0.4)], CREAM, vol=0, light=0, edge=0)
    return woven(p, 130, (0.315, 0.150, 0.118), rib=(0.0045, 0.0085), fade=0.25, dirt=0.40, foot=0.38, thick=0.0007, sat=0.85)


def carpet():
    """Połowa chodnika 2 x 8 m (4 m, środek na dolnej krawędzi); druga połowa to odbicie, stąd 1024 x 2048 px."""
    p = Pic(2.0, 4.0, c(100, 36, 34))
    vb = Pic(2.0, 8.0, c(0, 0, 0))                                            # tylko proporcje bordiury
    del vb
    for j in range(24):
        for i in range(11):
            x, y = 0.38 + (i + (j % 2) * 0.5) * 0.125, 0.42 + j * 0.155
            if 0.36 < x < 1.64:
                p.put([star(x, y, 0.030, 4, 0.38)], c(140, 98, 58), vol=0, light=0, edge=0)
    for j in range(4):                                                        # medaliony co 1 m, ostatni na osi odbicia
        y = 1.0 + j
        ring = [(np.cos(a) * r, np.sin(a) * r * 1.12) for a, r in zip(np.arange(20) * np.pi / 10, np.tile([0.50, 0.42], 10))]
        for s, col in ((1.0, GOLD), (0.93, NIGHT), (0.72, GOLD), (0.66, c(118, 46, 38)), (0.40, CREAM), (0.34, c(48, 60, 80))):
            p.put([("p", [(a * s, b * s) for a, b in ring])], col, at(1.0, y), 0.02, 0.15, 0.007)
        for q in range(10):
            a = q * np.pi / 5 + np.pi / 10
            p.put([("s", [(np.cos(a) * 0.265, np.sin(a) * 0.29), (np.cos(a + 0.14) * 0.32, np.sin(a + 0.14) * 0.355),
                          (np.cos(a) * 0.395, np.sin(a) * 0.44), (np.cos(a - 0.14) * 0.32, np.sin(a - 0.14) * 0.355)])], c(142, 60, 46), at(1.0, y), 0.01, 0.2, 0.006)
        p.put([star(0, 0, 0.13, 8, 0.45)], GOLD, at(1.0, y), 0.02, 0.2, 0.006)
        for sx in (-0.52, 0.52):
            p.put([("p", [(sx, 0.36), (sx + 0.10, 0.50), (sx, 0.64), (sx - 0.10, 0.50)])], c(52, 64, 82), at(1.0, y - 1.0), 0.01, 0.2, 0.007)
            p.put([star(sx, 0.50, 0.05, 4, 0.4)], CREAM, at(1.0, y - 1.0), 0, 0, 0)
    # bordiura z trzech stron: pasy i ząbkowane romby
    for e, wd, col in ((0.155, 0.31, c(44, 48, 60)), (0.020, 0.040, c(66, 30, 30)), (0.055, 0.016, GOLD), (0.262, 0.016, GOLD), (0.300, 0.030, c(136, 74, 52))):
        for q in ([(e, e), (e, 4.2)], [(2.0 - e, e), (2.0 - e, 4.2)], [(e, e), (2.0 - e, e)]):
            p.line(q, wd, col)
    spots = [(0.158, 0.158 + i * 0.1601) for i in range(25)] + [(1.842, 0.158 + i * 0.1601) for i in range(25)] + [(0.158 + i * 0.1684, 0.158) for i in range(1, 10)]
    for i, (x, y) in enumerate(spots):
        col = (c(150, 66, 50), CREAM)[(i + (i // 25)) % 2]
        p.put([("p", [(x, y - 0.066), (x + 0.058, y), (x, y + 0.066), (x - 0.058, y)])], col, vol=0, light=0, edge=0.006)
        p.put([("p", [(x, y - 0.028), (x + 0.024, y), (x, y + 0.028), (x - 0.024, y)])], c(48, 56, 72), vol=0, light=0, edge=0)
    m, how = woven(p, 150, (0.272, 0.165, 0.128), rib=(0.0085, 0.0170), pile=0.004, fade=0.30, dirt=0.35, warp=0.006, thick=0.0016)
    lane = np.exp(-((m.k.X - 1.0 + m.k.gn(0.9, 171) * 0.05) / 0.36) ** 2)      # wydeptany środek
    grey = cc.lum(m.alb)[..., None]
    m.alb = mix(m.alb, grey * c(255, 232, 198) + 0.02, lane * smooth(-1.6, 1.4, m.k.gn(0.4, 172)) * 0.34)
    return m, how


def rug():
    """Dywan 2.6 x 1.8 m: pole z kratą rombów, medalion i potrójna bordiura."""
    p = Pic(2.6, 1.8, c(58, 66, 84))
    for j in range(12):
        for i in range(17):
            x, y = 0.36 + (i + (j % 2) * 0.5) * 0.118, 0.36 + j * 0.10
            if 0.33 < x < 2.27 and 0.33 < y < 1.47:
                p.put([("p", [(x, y - 0.030), (x + 0.030, y), (x, y + 0.030), (x - 0.030, y)])], (c(140, 62, 48), c(160, 126, 78))[(i + j) % 2], vol=0, light=0, edge=0.005)
                p.put([("e", x, y, 0.009, 0.009)], CREAM, vol=0, light=0, edge=0)
    for s, col in ((1.0, GOLD), (0.94, c(108, 40, 36)), (0.74, CREAM), (0.69, NIGHT), (0.42, GOLD), (0.36, c(128, 56, 44))):
        a = np.arange(24) * np.pi / 12
        r = np.tile([1.0, 0.86], 12) * s
        p.put([("p", np.stack([1.3 + np.cos(a) * r * 0.62, 0.9 + np.sin(a) * r * 0.42], 1))], col, vol=0.015, light=0.15, edge=0.006)
    for q in range(12):
        a = q * np.pi / 6
        p.put([star(1.3 + np.cos(a) * 0.52, 0.9 + np.sin(a) * 0.35, 0.028, 4, 0.4)], GOLD, vol=0, light=0, edge=0.004)
        p.put([("l", [(1.3 + np.cos(a) * 0.27, 0.9 + np.sin(a) * 0.185), (1.3 + np.cos(a) * 0.40, 0.9 + np.sin(a) * 0.27)], [0.045, 0.012])], c(150, 68, 52), vol=0.01, light=0.2, edge=0.005)
    p.put([star(1.3, 0.9, 0.12, 8, 0.45)], CREAM, vol=0.01, light=0.2, edge=0.006)
    vine_border(p, 0.27, c(96, 38, 34), GOLD, c(104, 104, 66), [CREAM, c(100, 112, 132)], 181)
    for e, wd, col in ((0.018, 0.036, c(46, 34, 34)), (0.30, 0.030, c(48, 56, 74))):
        for q in ([(e, e), (e, 1.8 - e)], [(2.6 - e, e), (2.6 - e, 1.8 - e)], [(e, e), (2.6 - e, e)], [(e, 1.8 - e), (2.6 - e, 1.8 - e)]):
            p.line(q, wd, col)
    return woven(p, 190, (0.275, 0.190, 0.150), rib=(0.0095, 0.0070), pile=0.004, fade=0.32, dirt=0.35, warp=0.006, thick=0.0016)


# --- witraż -----------------------------------------------------------------------------------------
def stained_glass():
    """Okno 1.2 x 3.0 m: wieża na wzgórzu, słońce i księżyc, trzy gwiazdy, kwitnące pędy; każda szybka ma własny odcień."""
    p = Pic(1.2, 3.0, c(70, 92, 96))
    rng = np.random.default_rng(201)
    lead, L = c(24, 24, 25), 0.0075
    leads = Pic(1.2, 3.0, c(0, 0, 0))
    tone = np.ones((N, N))

    def pane(shapes, col, T=ID, vary=0.14):
        got = p.mask(shapes, T)
        if got is None:
            return
        box, m = got
        p.img[box] = mix(p.img[box], np.asarray(col) * rng.uniform(1 - vary, 1 + vary), m)
        out = np.clip(p._blur(m, L) * 4, 0, 1) * np.clip((1 - p._blur(m, L)) * 4, 0, 1)
        leads.img[box] = np.maximum(leads.img[box] * (1 - (m > 0.9) * (out < 0.5))[..., None], (out > 0.75)[..., None] * 1.0)

    def quarry(x0, y0, x1, y1, cols, d=0.075):
        for j in range(int((y1 - y0) / d) + 2):
            for i in range(int((x1 - x0) / d) + 2):
                x, y = x0 + (i + (j % 2) * 0.5) * d, y0 + j * d * 0.68
                if x < x1 + d and y < y1 + d:
                    pane([("p", [(x, y - d * 0.68), (x + d / 2, y), (x, y + d * 0.68), (x - d / 2, y)])], cols[rng.integers(len(cols))], vary=0.2)
    sky = [c(66, 94, 118), c(54, 78, 108), c(84, 110, 122), c(60, 88, 104)]
    quarry(0, 0, 1.2, 3.0, sky)
    # słońce z promieniami i księżyc w kwadrze (pół tarczy jasne, pół w cieniu)
    for q in range(10):
        a = q * np.pi / 5 + 0.16
        pane([("p", [(0.41 + np.cos(a + o) * rr, 0.60 + np.sin(a + o) * rr) for o, rr in ((-0.30, 0.078), (0.0, 0.074), (0.30, 0.078), (0.0, 0.150))])],
             (c(206, 128, 60), c(220, 172, 82))[q % 2], vary=0.05)
    pane([("e", 0.41, 0.60, 0.078, 0.078)], c(226, 178, 88))
    ha = np.linspace(-np.pi / 2, np.pi / 2, 18)
    pane([("p", np.stack([0.79 + np.cos(ha) * 0.092, 0.60 + np.sin(ha) * 0.092], 1))], c(196, 200, 186))
    pane([("p", np.stack([0.79 - np.cos(ha) * 0.092, 0.60 + np.sin(ha) * 0.092], 1))], c(74, 82, 112))
    for x, y, r_ in ((0.37, 1.10, 0.080), (0.60, 0.99, 0.090), (0.83, 1.10, 0.080)):
        pane([star(x, y, r_, 7, 0.5)], c(218, 180, 96))
    # wzgórza i kręta droga
    pane([("p", [(0.12, 2.12), (0.36, 1.98), (0.60, 1.93), (0.60, 2.62), (0.12, 2.62)])], c(74, 104, 66))
    pane([("p", [(0.60, 1.93), (0.86, 1.98), (1.08, 2.10), (1.08, 2.62), (0.60, 2.62)])], c(92, 116, 64))
    pane([("p", [(0.12, 2.40), (0.40, 2.30), (0.72, 2.34), (1.08, 2.26), (1.08, 2.62), (0.12, 2.62)])], c(54, 82, 58))
    pane([("l", [(0.60, 2.04), (0.68, 2.16), (0.54, 2.30), (0.62, 2.62)], [0.08, 0.10, 0.14, 0.22])], c(190, 166, 118))
    # wieża z pojedynczych kamieni
    stone = [c(206, 186, 140), c(190, 172, 132), c(214, 198, 156), c(178, 160, 124)]
    pane([("p", [(0.405, 2.06), (0.44, 1.98), (0.76, 1.98), (0.795, 2.06)])], stone[3])
    for q in range(6):
        y0 = 1.50 + q * 0.08
        cuts = [0.44, 0.545, 0.655, 0.76] if q % 2 else [0.44, 0.50, 0.60, 0.70, 0.76]
        for a, b in zip(cuts, cuts[1:]):
            pane([("p", [(a, y0), (b, y0), (b, y0 + 0.08), (a, y0 + 0.08)])], stone[rng.integers(4)], vary=0.10)
    pane([("p", [(0.40, 1.44), (0.80, 1.44), (0.76, 1.50), (0.44, 1.50)])], stone[1])
    for q in range(3):
        x0 = 0.40 + q * 0.15
        pane([("p", [(x0, 1.29), (x0 + 0.10, 1.29), (x0 + 0.10, 1.37), (x0, 1.37)])], stone[(q * 2) % 4], vary=0.08)
        pane([("p", [(0.40 + q * 0.1333, 1.37), (0.40 + (q + 1) * 0.1333, 1.37), (0.40 + (q + 1) * 0.1333, 1.44), (0.40 + q * 0.1333, 1.44)])], stone[(q + 1) % 4], vary=0.08)
    pane([("p", [(0.535, 1.98), (0.535, 1.82), (0.56, 1.765), (0.60, 1.74), (0.64, 1.765), (0.665, 1.82), (0.665, 1.98)])], c(120, 52, 44))
    for x in (0.52, 0.68):
        pane([("p", [(x - 0.018, 1.67), (x - 0.018, 1.58), (x, 1.555), (x + 0.018, 1.58), (x + 0.018, 1.67)])], c(228, 176, 84), vary=0.02)
    # kwitnące pędy po bokach
    for sg, x0 in ((1, 0.235), (-1, 0.965)):
        stem = [(x0, 2.60), (x0 + sg * 0.035, 2.25), (x0 - sg * 0.02, 1.90), (x0 + sg * 0.02, 1.38)]
        for q, (y, side) in enumerate(((2.40, 1), (2.22, -1), (2.02, 1), (1.84, -1), (1.68, 1))):
            xs = np.interp(y, [1.38, 1.90, 2.25, 2.60], [stem[3][0], stem[2][0], stem[1][0], stem[0][0]])
            d = sg * side
            pane([("s", [(xs, y), (xs + d * 0.045, y - 0.075), (xs + d * 0.085, y - 0.115), (xs + d * 0.075, y - 0.03)])], (c(84, 122, 74), c(112, 136, 72))[q % 2])
        pane([("l", stem, [0.030, 0.026, 0.022, 0.018])], c(70, 102, 60))
        for q in range(7):
            a = q * 2 * np.pi / 7
            pane([("e", stem[3][0] + np.cos(a) * 0.050, 1.33 + np.sin(a) * 0.054, 0.032, 0.032)], c(176, 62, 58), vary=0.12)
        pane([("e", stem[3][0], 1.33, 0.032, 0.032)], c(222, 178, 92))
    # architektoniczny łuk i kolumny
    for sx in (0, 1):
        def mx(q, sx=sx):
            return [(1.2 - a, b) if sx else (a, b) for a, b in q]
        for j in range(8):
            y0 = 0.86 + j * 0.2175
            pane([("p", mx([(0.055, y0), (0.13, y0), (0.13, y0 + 0.2175), (0.055, y0 + 0.2175)]))], (c(186, 160, 104), c(166, 140, 92))[j % 2])
        arc = [(0.055 + 0.0, 0.86), (0.09, 0.62), (0.22, 0.40), (0.42, 0.24), (0.60, 0.17)]
        inn = [(0.60, 0.27), (0.44, 0.34), (0.27, 0.48), (0.16, 0.66), (0.13, 0.86)]
        o, n = spline(arc), spline(inn)[::-1]
        cut = np.linspace(0, len(o) - 1, 6).astype(int)
        for i in range(5):
            pane([("p", mx(list(o[cut[i]:cut[i + 1] + 1]) + list(n[cut[i]:cut[i + 1] + 1][::-1])))], (c(150, 48, 44), c(196, 164, 98))[i % 2])
    pane([("e", 0.60, 0.13, 0.115, 0.115)], c(52, 60, 100))
    # dolne pole z godłem
    pane([("p", [(0.055, 2.60), (1.145, 2.60), (1.145, 2.68), (0.055, 2.68)])], c(190, 158, 94))
    pane([("p", [(0.055, 2.68), (1.145, 2.68), (1.145, 3.02), (0.055, 3.02)])], c(134, 42, 42))
    for q in range(7):                                                        # geometryczny cokół i rozeta
        x = 0.15 + q * 0.15
        pane([("p", [(x, 2.705), (x + 0.066, 2.835), (x, 2.965), (x - 0.066, 2.835)])], (c(200, 164, 92), c(72, 86, 128))[q % 2])
    for q in range(9):
        a = q * 2 * np.pi / 9
        pane([("e", 0.60 + np.cos(a) * 0.062, 0.13 + np.sin(a) * 0.062, 0.025, 0.025)], (c(196, 84, 60), c(214, 172, 90))[q % 2])
    pane([("e", 0.60, 0.13, 0.034, 0.034)], c(228, 190, 104))
    # pas obwodowy z małych szybek
    ring = [c(150, 50, 46), c(60, 74, 122), c(196, 164, 90), c(70, 106, 78)]
    for i in range(24):
        for x0 in (0.0, 1.145):
            pane([("p", [(x0, i * 0.125), (x0 + 0.055, i * 0.125), (x0 + 0.055, i * 0.125 + 0.125), (x0, i * 0.125 + 0.125)])], ring[(i + (x0 > 0)) % 4])
    k = Canvas(1.2, 3.0)
    p.img = cc.lum(p.img)[..., None] * 0.18 + p.img * 0.82
    glass = p.img * (1 + k.gn(0.10, 210, 2.0, sy=2.5) * 0.10 + k.gn(0.02, 211, 1.6, sy=3.0) * 0.05)[..., None] * tone[..., None]
    ld = leads.img[..., 0]
    # przybrudzenie przy ołowiu i poprzeczki okienne
    grime = smooth(-0.3, 2.2, k.gn(0.4, 212, 1.8)) * 0.35 + k.blur(ld, 0.012) * 0.9
    bars = np.max([smooth(0.011, 0.008, np.abs(k.Y - y)) for y in (0.75, 1.5, 2.25)], axis=0)
    ld = np.maximum(ld, bars)
    m = Mat(k, (0, 0, 0))
    dark = np.clip(1 - grime * 0.45, 0.2, 1)[..., None]
    m.alb = mix(glass * 0.62 * dark, tint(lead, 1 + k.gn(0.01, 213) * 0.1) * 1.6, ld)
    m.emission = np.clip(glass ** 1.25 * dark * (1 - ld)[..., None], 0, 1)
    m.h = k.blur(ld, 0.003) * 0.0035 + k.gn(0.06, 214, 2.8) * 0.0005 + bars * 0.003
    m.rough = 0.16 + np.clip(grime, 0, 1) * 0.22 + ld * 0.35
    return m, dict(mean=None, ao=0.3, normal=0.9, radii=(0.003, 0.01, 0.03), wear=0.0)


# --- mapa -------------------------------------------------------------------------------------------
def island_map():
    """Pergamin 1.5 x 1.0 m: wyspa z brzegiem kreskowanym jak na starych mapach, góry, las, rzeki, róża wiatrów."""
    k = Canvas(1.5, 1.0)
    x, y = (k.X - 0.76) / 0.54, (k.Y - 0.50) / 0.35
    r = np.hypot(x, y)
    land = 0.62 - r * 0.82 + k.gn(0.42, 301, 2.6) * 0.16 + k.gn(0.06, 302, 1.9) * 0.022
    land = land - smooth(0.85, 1.35, r) * 0.55
    gx, gy = k.grad(land)
    dist = land / np.maximum(k.blur(np.hypot(gx, gy), 0.004), 0.4)             # przybliżona odległość do brzegu (m)
    sea = smooth(0.0008, -0.0008, dist)
    p = Pic(1.5, 1.0, c(196, 174, 128))
    p.img *= (1 + k.gn(0.20, 303, 2.0) * 0.045 + k.gn(0.010, 304, 1.4) * 0.03)[..., None]
    wash = mix(p.img, p.img * c(188, 200, 186), sea * 0.75 * np.exp(np.minimum(dist, 0) / 0.09))
    wash = mix(wash, wash * c(226, 214, 166), (1 - sea) * 0.6)
    p.img = wash
    ink = np.zeros((N, N))
    ink = np.maximum(ink, smooth(0.0028, 0.0010, np.abs(dist)))
    soft = k.blur(land, 0.010)
    sx_, sy_ = k.grad(soft)
    ds = soft / np.maximum(k.blur(np.hypot(sx_, sy_), 0.01), 0.4)
    for i, off in enumerate((0.009, 0.019, 0.031, 0.046)):
        ink = np.maximum(ink, smooth(0.0016, 0.0006, np.abs(ds + off)) * (0.62 - i * 0.13) * smooth(-1.4, 0.2, k.gn(0.10, 305 + i)))
    p.hatch = False
    p.img = mix(p.img, tint(c(72, 48, 32)), ink * 0.85)
    rng = np.random.default_rng(310)
    IK = c(74, 50, 34)

    def on_land(a, b, need=0.035):
        i, j = int(np.clip(b * p.ky, 0, N - 1)), int(np.clip(a * p.kx, 0, N - 1))
        return dist[i, j] > need
    used = []

    def free(a, b, r_):
        return all((a - u) ** 2 + (b - v) ** 2 > (r_ + q) ** 2 for u, v, q in used)
    # rzeki spływające z gór do brzegu
    for sx, sy, hd in ((0.72, 0.42, 2.4), (0.84, 0.46, 0.7), (0.70, 0.50, -2.6)):
        pts, a = [(sx, sy)], hd
        while len(pts) < 60 and on_land(*pts[-1], 0.0):
            a += rng.normal(0, 0.45) + (hd - a) * 0.3
            pts.append((pts[-1][0] + np.cos(a) * 0.014, pts[-1][1] + np.sin(a) * 0.014))
            used.append((*pts[-1], 0.004))
        p.line(pts, list(np.linspace(0.0014, 0.0055, len(pts))), c(86, 98, 100))
    # góry w paśmie, od tyłu
    peaks = []
    for _ in range(400):
        t = rng.random()
        a, b = 0.48 + t * 0.52 + rng.normal(0, 0.03), 0.52 - t * 0.16 + rng.normal(0, 0.035)
        s = rng.uniform(0.024, 0.044)
        if on_land(a, b, 0.05) and all(np.hypot((a - u), (b - v) * 1.6) > (s + q) * 0.72 for u, v, q in peaks):
            peaks.append((a, b, s))
    for a, b, s in sorted(peaks, key=lambda q: q[1]):
        T = at(a, b, s)
        p.put([("p", [(-0.9, 0.5), (-0.45, -0.25), (-0.08, -0.95), (0.12, -0.7), (0.45, -0.15), (0.95, 0.5)])], c(184, 160, 114), T, 0, 0, 0)
        p.line([(-0.9, 0.5), (-0.45, -0.25), (-0.08, -0.95), (0.12, -0.7), (0.45, -0.15), (0.95, 0.5)], 0.0021 / s, IK, T)
        for q in range(5):
            u = 0.0 + q * 0.16
            p.line([(u - 0.02, -0.72 + q * 0.20), (u + 0.02 + q * 0.02, -0.38 + q * 0.17), (u - 0.06, 0.05 + q * 0.09)], 0.0012 / s, IK, T, op=0.75)
        used.append((a, b, s * 0.9))
    # las: małe korony w skupiskach
    for ca, cb, n_, sp in ((0.52, 0.66, 60, 0.07), (0.98, 0.62, 55, 0.07), (0.60, 0.34, 34, 0.05), (1.06, 0.36, 26, 0.04)):
        trees = [(ca + rng.normal(0, sp), cb + rng.normal(0, sp * 0.62)) for _ in range(n_)]
        for a, b in sorted(trees, key=lambda q: q[1]):
            if on_land(a, b, 0.018) and free(a, b, 0.006):
                T = at(a, b, 0.012)
                p.line([(0, 0.2), (0, 0.9)], 0.13, IK, T)
                p.put([("s", [(-0.7, 0.1), (-0.5, -0.6), (0.0, -0.95), (0.55, -0.55), (0.7, 0.1), (0.0, 0.35)])], c(142, 140, 92), T, 0, 0, 0.0011, IK)
                p.line([(0.15, 0.2), (0.45, -0.1)], 0.10, IK, T, op=0.7)
    # osady: wieżyczki i ścieżki kropkowane
    spots = []
    for _ in range(4000):
        a, b = rng.uniform(0.35, 1.2), rng.uniform(0.2, 0.8)
        if len(spots) < 5 and on_land(a, b, 0.030) and free(a, b, 0.022) and all(np.hypot(a - u, b - v) > 0.17 for u, v in spots):
            spots.append((a, b))
    spots.sort()
    for (a, b), (a2, b2) in zip(spots, spots[1:]):
        for t in np.linspace(0.06, 0.94, 26):
            bend = np.sin(t * np.pi) * 0.03
            p.put([("e", a + (a2 - a) * t + bend, b + (b2 - b) * t + bend, 0.0019, 0.0019)], c(130, 48, 34), vol=0, light=0, edge=0)
    for a, b in spots:
        T = at(a, b, 0.05)
        for cx, h_ in ((-0.28, 0.42), (0.28, 0.42), (0.0, 0.72)):
            p.put([("p", [(cx - 0.13, 0.25), (cx - 0.13, 0.25 - h_), (cx, -0.05 - h_), (cx + 0.13, 0.25 - h_), (cx + 0.13, 0.25)])], c(172, 86, 62), T, 0, 0, 0.0014, IK)
    # róża wiatrów i statek
    for s, col in ((1.0, IK), (0.86, c(196, 172, 124))):
        p.put([("e", 0, 0, s, s)], col, at(0.215, 0.755, 0.070), 0, 0, 0)
    T = at(0.215, 0.755, 0.088)
    p.put([star(0, 0, 0.98, 16, 0.52)], c(150, 116, 74), T, 0, 0, 0.0010, IK)
    p.put([star(0, 0, 0.60, 16, 0.55)], c(196, 168, 116), T, 0, 0, 0.0010, IK)
    p.put([("p", [(0, -1.42), (0.15, -0.30), (0, -0.12), (-0.15, -0.30)])], c(128, 50, 36), T, 0, 0, 0.0012, IK)
    p.put([("e", 0, 0, 0.09, 0.09)], c(196, 160, 90), T, 0, 0, 0.0010, IK)
    for q in range(8):                                                        # linie kursowe
        a = q * np.pi / 4 + 0.2
        got = [(0.215 + np.cos(a) * d, 0.755 + np.sin(a) * d) for d in (0.12, 1.4)]
        layer = Pic(1.5, 1.0, c(0, 0, 0))
        layer.line(got, 0.0011, c(255, 255, 255))
        p.img = mix(p.img, tint(IK), layer.img[..., 0] * sea * 0.35)
    T = at(1.29, 0.215, 0.060)
    p.put([("s", [(-0.8, 0.25), (0.8, 0.2), (0.55, 0.62), (-0.5, 0.62)])], c(140, 98, 60), T, 0, 0, 0.0014, IK)
    p.line([(0, 0.25), (0, -0.95)], 0.05, IK, T)
    p.put([("s", [(-0.45, -0.75), (0.5, -0.72), (0.62, -0.1), (-0.42, 0.0)])], c(206, 188, 148), T, 0, 0, 0.0014, IK)
    for q in range(3):
        p.line([(-1.0 + q * 0.3, 0.78 + q * 0.12), (-0.4 + q * 0.3, 0.70 + q * 0.12), (0.3 + q * 0.3, 0.78 + q * 0.12)], 0.035, IK, T, op=0.7)
    # ramka z podziałką
    for e, wd in ((0.040, 0.0030), (0.054, 0.0014)):
        for q in ([(e, e), (1.5 - e, e)], [(e, 1 - e), (1.5 - e, 1 - e)], [(e, e), (e, 1 - e)], [(1.5 - e, e), (1.5 - e, 1 - e)]):
            p.line(q, wd, IK)
    for i in range(0, 34, 2):
        a = 0.054 + i * 0.0409
        for yy in (0.047, 0.953):
            p.line([(a, yy), (a + 0.0409, yy)], 0.011, IK)
    for i in range(0, 22, 2):
        b = 0.054 + i * 0.0405
        for xx in (0.047, 1.453):
            p.line([(xx, b), (xx, b + 0.0405)], 0.011, IK)
    m = Mat(k, (0, 0, 0))
    edge = np.minimum(np.minimum(k.X, 1.5 - k.X), np.minimum(k.Y, 1.0 - k.Y))
    burn = smooth(0.055, 0.0, edge + k.gn(0.08, 320, 1.8) * 0.010)
    tide = np.exp(-((k.gn(0.40, 321, 2.4) - 1.25) / 0.05) ** 2)
    fox = smooth(1.7, 2.5, k.gn(0.03, 322, 2.2)) * smooth(-0.2, 1.4, k.gn(0.3, 323))
    fold = np.max([np.exp(-(np.abs(k.X - a) / 0.0022)) for a in (0.375, 0.75, 1.125)] + [np.exp(-(np.abs(k.Y - 0.5) / 0.0022))], axis=0)
    fold_w = np.max([np.exp(-(np.abs(k.X - a) / 0.014)) for a in (0.375, 0.75, 1.125)] + [np.exp(-(np.abs(k.Y - 0.5) / 0.014))], axis=0)
    worn = smooth(0.5, 2.0, k.gn(0.05, 324, 1.6) + fold_w * 1.6)
    alb = mix(p.img, tint(c(190, 168, 124)), worn * 0.32)
    alb = mix(alb, alb * c(170, 128, 82), np.clip(burn * 0.75 + tide * 0.35 + fox * 0.45, 0, 1))
    m.alb = alb * (1 - fold * 0.30)[..., None]
    m.h = -fold * 0.0010 + k.gn(0.14, 325, 2.6) * 0.0012 + k.gn(0.008, 326, 1.2) * 0.00004
    m.rough = 0.80 + burn * 0.08 + k.gn(0.01, 327) * 0.02
    return m, dict(mean=(0.545, 0.462, 0.330), ao=0.5, normal=1.0, radii=(0.002, 0.006, 0.03), wear=0.05)


# --- księgi -----------------------------------------------------------------------------------------
def books():
    """Atlas 8 x 2 grzbietów: komórka 5 x 25 cm, skóra, zwięzy, złocone linie i ornament, wytarte końce."""
    k = Canvas(0.40, 0.50)
    p = Pic(0.40, 0.50, INK)
    rng = np.random.default_rng(401)
    w, h = 0.05, 0.25
    dyes = [c(104, 58, 40), c(72, 40, 34), c(58, 66, 52), c(112, 82, 52), c(46, 54, 72), c(92, 34, 32), c(132, 108, 72), c(62, 48, 40),
            c(84, 62, 44), c(100, 40, 36), c(50, 44, 42), c(64, 74, 62), c(122, 74, 44), c(54, 62, 80), c(146, 124, 88), c(78, 44, 36)]
    m = Mat(k, (0, 0, 0), 0.62)
    cx, cy = np.floor(k.X / w).astype(int), np.floor(k.Y / h).astype(int)
    ids = cy * 8 + cx
    lx, ly = (k.X % w) - w / 2, (k.Y % h)
    base = np.array(dyes)[ids]
    alb = base * (1 + k.gn(0.05, 402, 1.9) * 0.10 + k.gn(0.004, 403, 1.1) * 0.05)[..., None]
    hgt = np.sqrt(np.clip(1 - (lx / (w * 0.56)) ** 2, 0, 1)) * 0.010 + k.gn(0.004, 404, 1.2) * 0.00005
    gild = np.zeros((N, N))
    band_all = np.zeros((N, N))
    for i in range(16):
        me = ids == i
        nb = int(rng.integers(3, 7))
        lo, hi = 0.030, 0.220
        ys = np.linspace(lo, hi, nb)
        d = np.min([np.abs(ly - y) for y in ys], axis=0)
        style = i % 4
        band = np.sqrt(np.clip(1 - (d / (0.0042 if style != 2 else 0.0028)) ** 2, 0, 1))
        band_all = np.where(me, band, band_all)
        g = smooth(0.0006, 0.0002, np.abs(d - 0.0068)) * (style != 2)
        g = np.maximum(g, smooth(0.0007, 0.0002, np.abs(d - 0.0090)) * (style == 0))
        gild = np.where(me, np.maximum(gild, g), gild)
        pan = np.diff(ys).mean()
        x0, y0 = (i % 8 + 0.5) * w, (i // 8) * h
        for a, b in zip(ys, ys[1:]):
            yc = y0 + (a + b) / 2
            r = min(0.011, pan * 0.24)
            if style == 0:
                p.put([star(x0, yc, r, 8, 0.4)], c(255, 255, 255), vol=0, light=0, edge=0)
                p.put([("e", x0, yc, r * 0.25, r * 0.25)], c(0, 0, 0), vol=0, light=0, edge=0)
            elif style == 1:
                p.put([("p", [(x0, yc - r * 1.4), (x0 + r, yc), (x0, yc + r * 1.4), (x0 - r, yc)])], c(255, 255, 255), vol=0, light=0, edge=0)
                p.put([("p", [(x0, yc - r * 1.0), (x0 + r * 0.7, yc), (x0, yc + r * 1.0), (x0 - r * 0.7, yc)])], c(0, 0, 0), vol=0, light=0, edge=0)
                p.put([("e", x0, yc, r * 0.22, r * 0.22)], c(255, 255, 255), vol=0, light=0, edge=0)
            elif style == 3 and (b < hi * 0.6):
                p.line([(x0 - r, yc - r * 0.5), (x0, yc - r), (x0 + r, yc - r * 0.5)], 0.0012, c(255, 255, 255))
                p.line([(x0 - r, yc + r * 0.5), (x0, yc + r), (x0 + r, yc + r * 0.5)], 0.0012, c(255, 255, 255))
    gild = np.maximum(gild, np.where(p.img[..., 0] > INK[0] + 0.02, p.img[..., 0], 0))
    hold = smooth(-1.6, 0.4, k.gn(0.012, 405, 1.5))                          # złocenie wytarte
    gild = gild * hold * smooth(w * 0.46, w * 0.38, np.abs(lx))
    ends = np.exp(-np.minimum(ly, h - ly) / 0.008)
    rub = np.clip(band_all * 0.55 + ends * 0.8 + smooth(1.0, 2.4, k.gn(0.03, 406, 1.7)) * 0.7, 0, 1) * smooth(-1.5, 1.0, k.gn(0.01, 407, 1.4))
    alb = mix(alb, base * 0.5 + c(150, 118, 84) * 0.5, rub * 0.55)
    alb = mix(alb, tint(c(178, 138, 72)), gild * 0.85)
    crack = k.fissures(408, 110, 0.05, 0.006, 0.12, 0.0007, 0.05, np.pi / 2, 0.25)
    alb = alb * (1 - crack * 0.4)[..., None]
    dust = smooth(0.030, 0.0, ly) * 0.25
    alb = mix(alb, tint(c(132, 122, 104)), dust)
    side = smooth(w * 0.40, w * 0.50, np.abs(lx))
    m.alb = alb * (1 - side * 0.72)[..., None] * (1 - smooth(0.004, 0.0, np.minimum(ly, h - ly)) * 0.5)[..., None]
    m.h = hgt + band_all * 0.0024 - crack * 0.0005 - gild * 0.0002
    m.rough = 0.60 + rub * 0.16 - gild * 0.18 + dust * 0.3
    return m, dict(mean=(0.262, 0.190, 0.140), ao=0.7, normal=0.8, radii=(0.0012, 0.004, 0.012), wear=0.15)


# --- herb -------------------------------------------------------------------------------------------
def arms():
    """Herb kuty w kamieniu 1 x 1 m ze śladami polichromii: tarcza, wieża, trzy gwiazdy, rama z wałkiem."""
    from build_castle_textures import stone_face, streaks
    k = Canvas(1.0, 1.0)

    def lay(shapes, T=ID, r=0.006):
        q = Pic(1.0, 1.0, c(0, 0, 0))
        q.put(shapes, c(255, 255, 255), T, 0, 0, 0)
        a = q.img[..., 0]
        return a, k.blur(a, r) * a
    sh = [(-0.33, -0.37), (0.0, -0.345), (0.33, -0.37), (0.345, 0.0), (0.24, 0.25), (0.0, 0.41), (-0.24, 0.25), (-0.345, 0.0)]
    S = at(0.5, 0.49, 1.0)
    outer, oh = lay([("p", spline(sh, True, 14))], S, 0.010)
    inner, ih = lay([("p", spline([(a * 0.90, b * 0.90) for a, b in sh], True, 14))], S, 0.006)
    tw = [(-0.31, -0.30), (-0.31, -0.50), (-0.19, -0.50), (-0.19, -0.41), (-0.065, -0.41), (-0.065, -0.50), (0.065, -0.50), (0.065, -0.41),
          (0.19, -0.41), (0.19, -0.50), (0.31, -0.50), (0.31, -0.30), (0.23, -0.22), (0.23, 0.38), (0.32, 0.50), (-0.32, 0.50), (-0.23, 0.38), (-0.23, -0.22)]
    TW = at(0.5, 0.575, 0.42)
    tower_m, th = lay([("p", tw)], TW, 0.007)
    gate, _g = lay([("p", [(-0.10, 0.52), (-0.10, 0.27), (-0.07, 0.19), (0.0, 0.14), (0.07, 0.19), (0.10, 0.27), (0.10, 0.52)])] +
                   [("p", [(s - 0.015, -0.11), (s, -0.13), (s + 0.015, -0.11), (s + 0.015, 0.07), (s - 0.015, 0.07)]) for s in (-0.11, 0.11)], TW)
    course = [("l", [(-0.25, -0.215), (0.25, -0.215)], 0.03), ("l", [(-0.26, 0.385), (0.26, 0.385)], 0.03)]
    band, bh = lay(course, TW, 0.004)
    stars_, sth = lay([star(0.29, 0.285, 0.058), star(0.5, 0.262, 0.064), star(0.71, 0.285, 0.058)], ID, 0.008)
    e = np.minimum(np.minimum(k.X, 1 - k.X), np.minimum(k.Y, 1 - k.Y))
    frame = smooth(0.062, 0.058, e)
    roll = np.sqrt(np.clip(1 - ((e - 0.078) / 0.016) ** 2, 0, 1))
    tone, sh_ = stone_face(k, 420, 0.4)
    tool = np.sin(2 * np.pi * (k.X * 0.72 + k.Y * 0.70 + k.gn(0.1, 430) * 0.004) / 0.016) * smooth(-0.6, 0.8, k.gn(0.15, 431))
    joints = np.zeros((N, N))
    h = sh_ + tool * 0.0004 * (1 - outer) + frame * 0.012 + roll * 0.010
    h = h + oh * 0.026 - ih * 0.012 + th * 0.022 + bh * 0.004 + sth * 0.020 - gate * tower_m * 0.013
    lines = np.zeros((N, N))
    for r in range(8):                                                        # ryte spoiny wieży
        y = 0.575 + (-0.13 + r * 0.066) * 0.42
        lines = np.maximum(lines, smooth(0.0020, 0.0008, np.abs(k.Y - y)))
        for q in range(-3, 4):
            x = 0.5 + (q + (r % 2) * 0.5) * 0.115 * 0.42
            lines = np.maximum(lines, smooth(0.0020, 0.0008, np.abs(k.X - x)) * (k.Y > y) * (k.Y < y + 0.066 * 0.42))
    lines = lines * tower_m * (1 - gate) * (np.abs(k.X - 0.5) < 0.092) * (k.Y > 0.575 - 0.2 * 0.42) * (k.Y < 0.575 + 0.36 * 0.42)
    h -= lines * 0.0018
    chip = smooth(1.5, 2.2, k.gn(0.05, 432, 1.9))
    h = mix(h[..., None], k.blur(h, 0.008)[..., None] - 0.002, chip)[..., 0]
    crack = k.fissures(433, 3, 0.45, 0.03, 0.12, 0.004, 0.08)
    h -= crack * 0.004
    m = Mat(k, (0, 0, 0))
    m.alb = tint(c(146, 138, 120), tone + tool * 0.02 * (1 - outer))
    keep = smooth(-2.0, 0.6, k.gn(0.10, 434, 1.5) + k.gn(0.01, 435, 1.2) * 0.25) * (1 - chip)
    field = inner * (1 - tower_m) * (1 - stars_)
    m.alb = mix(m.alb, tint(c(116, 44, 36), tone), field * keep * 0.80)
    m.alb = mix(m.alb, tint(c(176, 138, 72), tone), np.clip(stars_ + (outer - inner) * 0.8, 0, 1) * keep * 0.70)
    m.alb = mix(m.alb, tint(c(186, 174, 146), tone), tower_m * keep * 0.45)
    m.tone(1 - gate * tower_m * 0.55 - crack * 0.4)
    m.alb = mix(m.alb, m.alb * c(150, 146, 132), streaks(k, 436, 6.0, 0.06) * 0.6)
    m.h = h
    m.rough = 0.84 - field * keep * 0.10 + joints
    return m, dict(mean=(0.385, 0.305, 0.245), ao=1.0, normal=1.2, radii=(0.003, 0.010, 0.035), wear=0.45)


# slot: (slug, funkcja, kafel, rozmiar px (szer., wys.), opcje .tres)
CLOTH = {"two_sided": True}
PICTURES = {
    "M_Castle_Tapestry_A": ("tapestry_a", tapestry_a, None, (1024, 1024), CLOTH),
    "M_Castle_Tapestry_B": ("tapestry_b", tapestry_b, None, (1024, 1024), CLOTH),
    "M_Castle_Tapestry_C": ("tapestry_c", tapestry_c, None, (1024, 1024), CLOTH),
    "M_Castle_Banner": ("banner", banner, None, (512, 1024), CLOTH),
    "M_Castle_Carpet": ("carpet", carpet, None, (1024, 2048), CLOTH),
    "M_Castle_Rug": ("rug", rug, None, (1024, 1024), CLOTH),
    "M_Castle_StainedGlass": ("stained_glass", stained_glass, None, (512, 1024), {"emission": 0.5}),
    "M_Castle_Map": ("map", island_map, None, (1024, 1024), CLOTH),
    "M_Castle_Books": ("books", books, None, (1024, 1024), {}),
    "M_Castle_Arms": ("arms", arms, None, (1024, 1024), {}),
}
