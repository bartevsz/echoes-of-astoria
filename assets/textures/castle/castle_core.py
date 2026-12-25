"""Rdzeń generatora tekstur zamku: płótno w metrach, szum widmowy (FFT, okresowy, bez siatki), bloki muru, Voronoi,
wysokość w metrach -> normalna (OpenGL), okluzja w szczelinach, zapis PNG + .import + .tres.

Pomocnicze funkcje koloru i zapis PNG pochodzą z assets/textures/buildings/build_material_library.py.
"""
import os
import sys

import numpy as np
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
PROJECT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
MAT_DIR = os.path.join(PROJECT, "materials", "castle")
sys.path.insert(0, os.path.join(HERE, "..", "buildings"))
from build_material_library import c, mix, save_png, smooth  # noqa: E402

N = 1024
MODEL_UNIT_M = 2.0          # 1 jednostka UV modelu = 2 m

IMPORT_TEMPLATE = """[remap]

importer="texture"
type="CompressedTexture2D"

[deps]

source_file="res://assets/textures/castle/{name}"

[params]

compress/mode=2
compress/high_quality=false
compress/high_quality_mode=0
compress/lossy_quality=0.7
compress/uastc_level=0
compress/rdo_quality_loss=0.0
compress/hdr_compression=1
compress/normal_map={normal}
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
mipmaps/preserve_alpha_test_coverage=false
mipmaps/alpha_test_threshold=0.5
roughness/mode=0
roughness/src_normal=""
process/channel_remap/red=0
process/channel_remap/green=1
process/channel_remap/blue=2
process/channel_remap/alpha=3
process/fix_alpha_border=true
process/premult_alpha=false
process/normal_map_invert_y=false
process/hdr_as_srgb=false
process/hdr_clamp_exposure=false
process/size_limit=0
detect_3d/compress_to=0
"""


def lum(a):
    return a[..., 0] * 0.3 + a[..., 1] * 0.55 + a[..., 2] * 0.15


def tint(col, tone=None):
    """Jednolity kolor (0..1) razy pole jasności."""
    out = np.zeros((N, N, 3)) + col
    return out if tone is None else out * tone[..., None]


class Canvas:
    """Okresowe płótno N x N pikseli o rozmiarze w x h metrów. X w prawo, Y w dół, w metrach."""

    def __init__(self, w, h):
        self.w, self.h = w, h
        self.dx, self.dy = w / N, h / N
        r, k = np.mgrid[0:N, 0:N]
        self.X, self.Y = (k + 0.5) * self.dx, (r + 0.5) * self.dy
        self.fx = np.fft.rfftfreq(N, self.dx)[None, :]
        self.fy = np.fft.fftfreq(N, self.dy)[:, None]

    def zeros(self):
        return np.zeros((N, N))

    # --- szum ---
    def gn(self, scale, seed, beta=2.0, sx=1.0, sy=1.0, cut=0.0, ang=0.0):
        """Szum gaussowski (średnia 0, odchylenie 1) o największej skali `scale` metrów i widmie f^-beta.
        sx, sy rozciągają go wzdłuż osi (słoje, zacieki), cut wygładza szczegóły mniejsze niż `cut` metrów."""
        white = np.random.default_rng(seed).standard_normal((N, N))
        fx, fy = self.fx, self.fy
        if ang:
            ca, sa = np.cos(ang), np.sin(ang)
            fx, fy = fx * ca + fy * sa, -fx * sa + fy * ca
        f2 = (fx * sx) ** 2 + (fy * sy) ** 2
        amp = (1.0 / scale ** 2 + f2) ** (-beta / 2)
        # poniżej skali bazowej widmo opada, żeby kafel nie miał jednej wielkiej plamy
        amp = amp * (f2 / (f2 + (0.35 / scale) ** 2))
        if cut:
            amp = amp * np.exp(-f2 * cut * cut * 2.0)
        out = np.fft.irfft2(np.fft.rfft2(white) * amp, s=(N, N))
        return (out - out.mean()) / out.std()

    def blur(self, a, r):
        """Rozmycie Gaussa o promieniu r metrów (okresowe)."""
        g = np.exp(-2 * (np.pi * r) ** 2 * (self.fx ** 2 + self.fy ** 2))
        return np.fft.irfft2(np.fft.rfft2(a) * g, s=(N, N))

    def grad(self, a):
        return ((np.roll(a, -1, 1) - np.roll(a, 1, 1)) / (2 * self.dx),
                (np.roll(a, -1, 0) - np.roll(a, 1, 0)) / (2 * self.dy))

    def lines(self, g, width):
        """Linie stałej szerokości (m) wzdłuż poziomicy zero pola g: spękania, żyłki."""
        gx, gy = self.grad(g)
        d = np.abs(g) / np.maximum(np.hypot(gx, gy), 1e-6)
        aa = (self.dx + self.dy) * 0.5
        return smooth(width * 0.5 + aa, max(width * 0.5 - aa, 0.0), d)

    def sample(self, a, ox, oy):
        """Pole a odczytane w punkcie przesuniętym o (ox, oy) metrów, dwuliniowo i okresowo."""
        r, k = np.mgrid[0:N, 0:N]
        x, y = k + ox / self.dx, r + oy / self.dy
        x0, y0 = np.floor(x).astype(int), np.floor(y).astype(int)
        fx, fy = x - x0, y - y0
        if a.ndim == 3:
            fx, fy = fx[..., None], fy[..., None]
        x0, y0, x1, y1 = x0 % N, y0 % N, (x0 + 1) % N, (y0 + 1) % N
        return (a[y0, x0] * (1 - fx) + a[y0, x1] * fx) * (1 - fy) + (a[y1, x0] * (1 - fx) + a[y1, x1] * fx) * fy

    def wrapd(self, d, period):
        return (d + period / 2) % period - period / 2

    # --- bloki prostokątne ---
    def blocks(self, rects, wx=0.0, wy=0.0, radius=0.01):
        """Prostokąty (x0, y0, x1, y1) w metrach na torusie. Zwraca d (odległość do krawędzi, dodatnia w środku), id,
        lx, ly (układ lokalny bloku) oraz hw, hh (połówki boków)."""
        x, y = self.X + wx, self.Y + wy
        d = np.full((N, N), -1.0)
        ids = np.zeros((N, N), dtype=np.int32)
        lx_, ly_ = self.zeros(), self.zeros()
        half = np.zeros((len(rects), 2))
        rad = np.broadcast_to(radius, (len(rects),))
        for i, (x0, y0, x1, y1) in enumerate(rects):
            hw, hh = (x1 - x0) / 2, (y1 - y0) / 2
            half[i] = hw, hh
            lx = self.wrapd(x - (x0 + x1) / 2, self.w)
            ly = self.wrapd(y - (y0 + y1) / 2, self.h)
            m = (np.abs(lx) <= hw + 0.002) & (np.abs(ly) <= hh + 0.002)
            a, b = lx[m], ly[m]
            r = min(rad[i], hw, hh)
            qx, qy = np.abs(a) - (hw - r), np.abs(b) - (hh - r)
            s = r - np.hypot(np.maximum(qx, 0), np.maximum(qy, 0)) - np.minimum(np.maximum(qx, qy), 0)
            better = s > d[m]
            for arr, val in ((d, s), (ids, i), (lx_, a), (ly_, b)):
                old = arr[m]
                arr[m] = np.where(better, val, old)
        return d, ids, lx_, ly_, half[ids, 0], half[ids, 1]

    # --- Voronoi z dowolnych punktów ---
    def voronoi(self, pts, sx=1.0, sy=1.0, soft=0.0, wx=0.0, wy=0.0):
        """Najbliższy punkt (id), wektor do niego i odległość do granicy komórki (soft > 0 zaokrągla narożniki)."""
        x, y = self.X + wx, self.Y + wy
        best = np.full((N, N), 1e9)
        ids = np.zeros((N, N), dtype=np.int32)
        for i, (px, py) in enumerate(pts):
            d = (self.wrapd(px - x, self.w) * sx) ** 2 + (self.wrapd(py - y, self.h) * sy) ** 2
            m = d < best
            best[m] = d[m]
            ids[m] = i
        p = np.asarray(pts)
        vx = self.wrapd(p[ids, 0] - x, self.w) * sx
        vy = self.wrapd(p[ids, 1] - y, self.h) * sy
        acc = self.zeros()
        hard = np.full((N, N), 1e9)
        reach = 3.2 * np.sqrt(self.w * self.h * sx * sy / len(pts))
        for i, (px, py) in enumerate(pts):
            rx = self.wrapd(px - x, self.w) * sx
            ry = self.wrapd(py - y, self.h) * sy
            m = (ids != i) & (np.abs(rx) < reach) & (np.abs(ry) < reach)
            ax, ay, bx, by = vx[m], vy[m], rx[m], ry[m]
            ex, ey = bx - ax, by - ay
            ln = np.hypot(ex, ey) + 1e-9
            dist = ((ax + bx) * 0.5 * ex + (ay + by) * 0.5 * ey) / ln
            hard[m] = np.minimum(hard[m], dist)
            if soft:
                acc[m] += np.exp(-dist / soft)
        edge = -soft * np.log(np.maximum(acc, 1e-30)) if soft else hard
        return ids, -vx, -vy, edge

    def relaxed_points(self, count, seed, steps=6, sx=1.0, sy=1.0):
        """Równomiernie rozrzucone punkty (relaksacja Lloyda na próbce)."""
        rng = np.random.default_rng(seed)
        pts = rng.random((count, 2)) * (self.w, self.h)
        smp = rng.random((count * 60, 2)) * (self.w, self.h)
        for _ in range(steps):
            dx = self.wrapd(smp[:, None, 0] - pts[None, :, 0], self.w)
            dy = self.wrapd(smp[:, None, 1] - pts[None, :, 1], self.h)
            own = np.argmin((dx * sx) ** 2 + (dy * sy) ** 2, axis=1)
            for i in range(count):
                m = own == i
                if m.any():
                    pts[i] += (dx[m, i].mean(), dy[m, i].mean())
            pts %= (self.w, self.h)
        return pts

    # --- kreski rysowane PIL-em, zawinięte na brzegach ---
    def strokes(self, polylines, widths, values, ss=3):
        """Łamane w metrach; zwraca pole 0..1 (maksimum wartości)."""
        pad = 128
        size = (N + 2 * pad) * ss
        img = Image.new("L", (size, size), 0)
        dr = ImageDraw.Draw(img)
        for pl, wd, val in sorted(zip(polylines, widths, values), key=lambda t: t[2]):
            pts = [((x / self.dx + pad) * ss, (y / self.dy + pad) * ss) for x, y in pl]
            dr.line(pts, fill=int(np.clip(val, 0, 1) * 255), width=max(1, int(round(wd / self.dx * ss))), joint="curve")
        a = np.asarray(img.resize((N + 2 * pad, N + 2 * pad), Image.BOX), dtype=float) / 255
        out = a.copy()
        out[N:N + 2 * pad] = np.maximum(out[N:N + 2 * pad], a[0:2 * pad])
        out[0:2 * pad] = np.maximum(out[0:2 * pad], a[N:N + 2 * pad])
        b = out.copy()
        out[:, N:N + 2 * pad] = np.maximum(b[:, N:N + 2 * pad], b[:, 0:2 * pad])
        out[:, 0:2 * pad] = np.maximum(b[:, 0:2 * pad], b[:, N:N + 2 * pad])
        return out[pad:pad + N, pad:pad + N]


    def fissures(self, seed, count, length, step, turn, width, branch=0.0, heading=None, spread=np.pi, jag=0.35):
        """Pęknięcia jako błądzące łamane: utrzymują kierunek, łamią się skokami i zwężają ku końcowi; branch to
        szansa odgałęzienia na krok. Zwraca pole 0..1 (szerokości w metrach)."""
        rng = np.random.default_rng(seed)
        pl, wd, val = [], [], []

        def walk(x, y, a, left, wide, depth):
            total = left
            while left > 0:
                ln = step * rng.uniform(0.5, 1.5)
                a += rng.normal(0, turn)
                b = a + rng.choice([-1, 1]) * rng.uniform(0, jag)
                nx, ny = x + np.cos(b) * ln, y + np.sin(b) * ln
                w = wide * (0.35 + 0.65 * left / total)
                pl.append([(x, y), (nx, ny)])
                wd.append(w)
                val.append(min(1.0, 0.35 + 0.65 * w / width))
                if depth < 2 and rng.random() < branch:
                    walk(nx, ny, a + rng.choice([-1, 1]) * rng.uniform(0.5, 1.2), left * rng.uniform(0.3, 0.6), w * 0.6, depth + 1)
                x, y, left = nx, ny, left - ln
        for _ in range(count):
            head = rng.uniform(0, 2 * np.pi) if heading is None else heading + rng.uniform(-spread, spread)
            walk(rng.random() * self.w, rng.random() * self.h, head, length * rng.uniform(0.4, 1.0), width * rng.uniform(0.5, 1.0), 0)
        # łamane wychodzące poza margines: zawinięcie początku
        fixed = []
        for a, b in pl:
            ox, oy = np.floor(a[0] / self.w) * self.w, np.floor(a[1] / self.h) * self.h
            fixed.append([(a[0] - ox, a[1] - oy), (b[0] - ox, b[1] - oy)])
        return self.strokes(fixed, wd, val)


class Mat:
    """Warstwy powierzchni: albedo (sRGB 0..1), wysokość w metrach, szorstkość, metaliczność."""

    def __init__(self, k, col, rough=0.88, height=0.0):
        self.k = k
        self.alb = tint(np.asarray(col, dtype=float))
        self.h = np.full((N, N), float(height))
        self.rough = np.full((N, N), float(rough))
        self.metal = None
        self.alpha = None
        self.emission = None

    def paint(self, mask, col=None, h=None, rough=None):
        m = np.clip(mask, 0, 1)
        if col is not None:
            self.alb = self.alb + (col - self.alb) * m[..., None]
        if h is not None:
            self.h = self.h + (h - self.h) * m
        if rough is not None:
            self.rough = self.rough + (rough - self.rough) * m

    def tone(self, t):
        self.alb = self.alb * (t[..., None] if isinstance(t, np.ndarray) else t)


def cavity(k, h, r):
    """Wklęsłość względem otoczenia o promieniu r (dodatnia we wgłębieniu), w jednostkach nachylenia."""
    return (k.blur(h, r) - h) / r


def bake(m, mean=None, ao=1.0, normal=1.2, radii=(0.006, 0.02, 0.07), wear=0.25, per_channel=False, noise_seed=900):
    """Okluzja i przetarte krawędzie do albedo, wysokość -> normalna, dopasowanie średniej jasności."""
    k = m.k
    occ = np.ones((N, N))
    for r, weight in zip(radii, (0.55, 0.75, 0.6)):
        cav = cavity(k, m.h, r)
        occ *= 1 - np.clip(cav * weight * ao, 0, 0.62)
        occ *= 1 + np.clip(-cav * wear * weight, 0, 0.16)
    alb = np.clip(m.alb * occ[..., None], 0, 1)
    if mean is not None:
        mean = np.asarray(mean, dtype=float)
        for _ in range(6):
            cur = alb.reshape(-1, 3).mean(0)
            gain = mean / np.maximum(cur, 1e-4) if per_channel else (mean @ (0.3, 0.55, 0.15)) / (cur @ (0.3, 0.55, 0.15))
            alb = np.clip(alb * gain, 0, 1)
    gx, gy = k.grad(m.h)
    n = np.stack([-gx * normal, gy * normal, np.ones((N, N))], 2)     # OpenGL: +Y w górę obrazu
    n /= np.linalg.norm(n, axis=2, keepdims=True)
    rough = np.clip(m.rough, 0.05, 1.0)
    return alb, n, rough


def halve(a, fy, fx):
    """Zmniejszenie uśrednianiem bloków (zachowuje okresowość)."""
    h, w = a.shape[0] // fy, a.shape[1] // fx
    return a.reshape((h, fy, w, fx) + a.shape[2:]).mean((1, 3))


def write_png(arr, name, normal=False):
    path = os.path.join(HERE, name)
    imp = path + ".import"
    if not os.path.exists(imp):
        with open(imp, "w") as f:
            f.write(IMPORT_TEMPLATE.format(name=name, normal=1 if normal else 2))
    save_png(arr, path)


def write_maps(slug, m, alb, n, rough, size=(1024, 1024)):
    fy, fx = alb.shape[0] // size[1], alb.shape[1] // size[0]
    if fy > 1 or fx > 1:
        alb, n, rough = halve(alb, fy, fx), halve(n, fy, fx), halve(rough, fy, fx)
        n = n / np.linalg.norm(n, axis=2, keepdims=True)
    if m.alpha is not None:
        alb = np.concatenate([alb, halve(np.clip(m.alpha, 0, 1), fy, fx)[..., None]], 2)
    write_png(alb, slug + "_albedo.png")
    write_png(n * 0.5 + 0.5, slug + "_normal.png", True)
    write_png(rough, slug + "_roughness.png")
    if m.metal is not None:
        write_png(np.clip(halve(m.metal, fy, fx), 0, 1), slug + "_metallic.png")
    if m.emission is not None:
        write_png(halve(np.clip(m.emission, 0, 1), fy, fx), slug + "_emission.png")


def write_tres(slot, slug, uv, metal=False, metallic=0.0, emission=None, two_sided=False, alpha=False, extra=""):
    """StandardMaterial3D w układzie materials/buildings/M_Wall_Fieldstone.tres. uv: rozmiar kafla w metrach albo None
    (układ 0..1 na całą powierzchnię). emission: (mnożnik energii, czy osobna tekstura)."""
    base = "res://assets/textures/castle/" + slug
    ext = [("a", "albedo"), ("n", "normal"), ("r", "roughness")]
    if metal:
        ext.append(("m", "metallic"))
    if emission is not None:
        ext.append(("e", "emission"))
    out = ['[gd_resource type="StandardMaterial3D" load_steps=%d format=3]\n' % (len(ext) + 1)]
    out += ['[ext_resource type="Texture2D" path="%s_%s.png" id="%s"]' % (base, kind, i) for i, kind in ext]
    out += ["", "[resource]", 'resource_name = "%s"' % slot]
    if alpha:
        out.append("transparency = 1")
    if two_sided:
        out.append("cull_mode = 2")
    # kolory wierzchołków (COLOR_0, liniowe) niosą wypaloną okluzję i różnice odcienia rekwizytów i architektury
    out += ["vertex_color_use_as_albedo = true", "vertex_color_is_srgb = false", 'albedo_texture = ExtResource("a")']
    if metal:
        out += ["metallic = 1.0", 'metallic_texture = ExtResource("m")']
    elif metallic:
        out.append("metallic = %.2f" % metallic)
    out += ["roughness = 1.0", 'roughness_texture = ExtResource("r")']
    if emission is not None:
        out += ["emission_enabled = true", "emission = Color(0, 0, 0, 1)", "emission_energy_multiplier = %.2f" % emission,
                'emission_texture = ExtResource("e")']
    out += ["normal_enabled = true", 'normal_texture = ExtResource("n")']
    if extra:
        out.append(extra)
    if uv is not None:
        out.append("uv1_scale = Vector3(%.4f, %.4f, 1.0000)" % (MODEL_UNIT_M / uv[0], MODEL_UNIT_M / uv[1]))
    out.append("texture_filter = 5")
    path = os.path.join(MAT_DIR, slot + ".tres")
    text = "\n".join(out) + "\n"
    if os.path.exists(path):
        with open(path) as f:
            if f.read() == text:
                return
    os.makedirs(MAT_DIR, exist_ok=True)
    with open(path + ".tmp", "w") as f:
        f.write(text)
    os.replace(path + ".tmp", path)
