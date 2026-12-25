"""Tarcze i chorągwie „Ala Solus”: jedna geometria, odmiany przez wycinek wspólnego atlasu i drobne różnice
(Martialis: poszczerbione okucia, Curvata: mosiądz). Zawieszenie: początek układu w środku tarczy (tył przy
y = 0, przód w stronę -Y) i w punkcie zawieszenia sznura chorągwi.

Uruchomienie: blender -b --factory-startup --python assets/blender/generate_heraldry.py
(po assets/textures/heraldry/build_heraldry.py). Zapisuje assets/models/heraldry/*.glb.
"""
import math
import os
import random

import bpy
from mathutils import Vector

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, "assets/models/heraldry")
VARIANTS = ["dimidiatio", "ascendens", "aquilinus", "radialis", "martialis", "curvata"]
N = 2048.0
WOOD = (1536, 0, 512, 600)
IRON = (1536, 600, 512, 500)
LEATHER = (1536, 1100, 512, 350)
POLE = (1536, 1450, 512, 350)
BRASS = (1536, 1800, 512, 248)
ROPE = (0, 1800, 1536, 248)
W, H = 0.62, 0.78  # tarcza [m]


def uv_in(cell, u, v):
    """u, v w 0..1 (v od góry komórki) -> UV atlasu w układzie Blendera (v od dołu)."""
    x, y, w, h = cell
    u = min(0.995, max(0.005, u))
    v = min(0.995, max(0.005, v))
    return ((x + u * w) / N, 1.0 - (y + v * h) / N)


class Build:
    def __init__(self):
        self.v, self.f, self.uv, self.smooth = [], [], [], []

    def face(self, pts, uvs, smooth=True):
        base = len(self.v)
        self.v += [tuple(p) for p in pts]
        self.f.append(list(range(base, base + len(pts))))
        self.uv.append(uvs)
        self.smooth.append(smooth)

    def tube(self, pts, radius, cell, sides=8, radii=None, cap=True):
        pts = [Vector(p) for p in pts]
        rings = []
        for i, q in enumerate(pts):
            d = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]).normalized()
            a = d.orthogonal().normalized()
            b = d.cross(a)
            r = radii[i] if radii else radius
            rings.append([q + (a * math.cos(math.tau * j / sides) + b * math.sin(math.tau * j / sides)) * r for j in range(sides)])
        run = 0.0
        for i in range(len(pts) - 1):
            step = (pts[i + 1] - pts[i]).length
            v0, v1 = (run % 1.0), (run % 1.0) + min(step, 0.9)
            for j in range(sides):
                k = (j + 1) % sides
                self.face([rings[i][j], rings[i][k], rings[i + 1][k], rings[i + 1][j]],
                          [uv_in(cell, j / sides, v0), uv_in(cell, (j + 1) / sides, v0), uv_in(cell, (j + 1) / sides, v1),
                           uv_in(cell, j / sides, v1)])
            run += step
        if cap:
            for ring, order in ((rings[0], -1), (rings[-1], 1)):
                self.face(ring[::order], [uv_in(cell, 0.5 + 0.4 * math.cos(math.tau * j / sides), 0.5 + 0.4 * math.sin(math.tau * j / sides))
                                          for j in range(sides)], False)

    def rivet(self, at, normal, r, cell):
        at, n = Vector(at), Vector(normal).normalized()
        a = n.orthogonal().normalized()
        b = n.cross(a)
        rings = [[at + n * h + (a * math.cos(math.tau * j / 9) + b * math.sin(math.tau * j / 9)) * rr for j in range(9)]
                 for h, rr in ((0.0, r), (r * 0.55, r * 0.8), (r * 0.85, r * 0.4))]
        for i in range(2):
            for j in range(9):
                k = (j + 1) % 9
                self.face([rings[i][j], rings[i][k], rings[i + 1][k], rings[i + 1][j]],
                          [uv_in(cell, 0.2, 0.2), uv_in(cell, 0.3, 0.2), uv_in(cell, 0.3, 0.3), uv_in(cell, 0.2, 0.3)])
        self.face(rings[2], [uv_in(cell, 0.25 + 0.02 * math.cos(j), 0.25 + 0.02 * math.sin(j)) for j in range(9)])

    def export(self, name):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        me = bpy.data.meshes.new("Mesh")
        me.from_pydata(self.v, [], self.f)
        layer = me.uv_layers.new(name="UVMap")
        for poly, uvs, smooth in zip(me.polygons, self.uv, self.smooth):
            poly.use_smooth = smooth
            for li, uv in zip(poly.loop_indices, uvs):
                layer.data[li].uv = uv
        import bmesh
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.0002)
        bm.to_mesh(me)
        bm.free()
        me.set_sharp_from_angle(angle=math.radians(50.0))
        mat = bpy.data.materials.new("M_Heraldry")
        me.materials.append(mat)
        ob = bpy.data.objects.new("Mesh", me)
        bpy.context.scene.collection.objects.link(ob)
        os.makedirs(OUT, exist_ok=True)
        bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, name + ".glb"), export_format="GLB", export_yup=True,
                                  export_tangents=True, export_animations=False)
        print("TRIS", name, sum(len(p.vertices) - 2 for p in me.polygons))


# --- tarcza -------------------------------------------------------------------------------------------

def half_width(t):
    """Połowa szerokości tarczy (ułamek W/2) na wysokości t: 0 = góra, 1 = szpic."""
    if t < 0.36:
        return 1.0 - 0.015 * t
    k = (t - 0.36) / 0.64
    return max(0.0, 0.995 * (1.0 - k ** 2.05) ** 0.78)


def top_z(u):
    return H / 2 + 0.022 * (1.0 - u * u) - 0.008


def front(u, t, lift=0.0):
    """u w -1..1, t w 0..1; lekkie wygięcie wokół pionowej osi."""
    hw = half_width(t) * W / 2
    x = u * hw
    z = top_z(u) * (1.0 - t) + (-H / 2) * t
    y = -0.062 + 0.040 * (x / (W / 2)) ** 2 - lift
    return Vector((x, y, z))


def shield(i, variant):
    b = Build()
    cell = ((i % 3) * 512, (i // 3) * 600, 512, 600)
    rng = random.Random(900 + i)
    cols, rows = 24, 26
    thick = 0.022

    def uv(p):
        return uv_in(cell, p.x / W + 0.5, (H / 2 - p.z) / H * 0.98 + 0.01)

    ts = [r / rows for r in range(rows + 1)]
    ts[-1] = 0.985
    for r in range(rows):
        for c in range(cols):
            u0, u1 = -1 + 2 * c / cols, -1 + 2 * (c + 1) / cols
            quad = [front(u0, ts[r]), front(u0, ts[r + 1]), front(u1, ts[r + 1]), front(u1, ts[r])]
            b.face(quad, [uv(p) for p in quad])
            back = [p + Vector((0, thick, 0)) for p in quad]
            b.face(back[::-1], [uv_in(WOOD, p.x / W + 0.5, (H / 2 - p.z) / H) for p in back[::-1]])
    outline = [front(-1 + 2 * c / cols, 0.0) for c in range(cols + 1)]
    outline += [front(1.0, t) for t in ts[1:]]
    outline += [front(-1.0, t) for t in ts[::-1][:-1]]
    for a, c in zip(outline, outline[1:]):
        b.face([a, c, c + Vector((0, thick, 0)), a + Vector((0, thick, 0))],
               [uv_in(WOOD, 0.1, 0.1), uv_in(WOOD, 0.14, 0.1), uv_in(WOOD, 0.14, 0.2), uv_in(WOOD, 0.1, 0.2)], False)
    # Okucie: pas żelaza wzdłuż krawędzi, z nitami; u Martialis poszczerbiony.
    metal = BRASS if variant == "curvata" else IRON
    loop = outline[:-1]
    centre = Vector((0, 0, 0.02))
    band = []
    for j, p in enumerate(loop):
        inward = Vector((centre.x - p.x, 0, centre.z - p.z)).normalized()
        nick = 0.0
        if variant == "martialis" and rng.random() < 0.16:
            nick = rng.uniform(0.008, 0.018)
        o = p + inward * (-0.008 + nick)
        band.append((o + Vector((0, thick + 0.004, 0)), o + Vector((0, -0.009, 0)),
                     p + inward * 0.030 + Vector((0, -0.009, 0)), p + inward * 0.036 + Vector((0, 0.002, 0))))
    run = 0.0
    for j in range(len(band)):
        a, c = band[j], band[(j + 1) % len(band)]
        step = (loop[(j + 1) % len(loop)] - loop[j]).length
        v0 = run % 0.8
        for k in range(3):
            b.face([a[k], c[k], c[k + 1], a[k + 1]],
                   [uv_in(metal, v0, 0.1 + 0.2 * k), uv_in(metal, v0 + step, 0.1 + 0.2 * k),
                    uv_in(metal, v0 + step, 0.3 + 0.2 * k), uv_in(metal, v0, 0.3 + 0.2 * k)])
        run += step
    dist = 0.0
    for j in range(len(loop)):
        dist += (loop[j] - loop[j - 1]).length
        if dist > 0.135:
            dist = 0.0
            inward = Vector((centre.x - loop[j].x, 0, centre.z - loop[j].z)).normalized()
            b.rivet(loop[j] + inward * 0.013 + Vector((0, -0.009, 0)), (0, -1, 0), 0.011, metal)
    # Uchwyt i pas przedramienia od tyłu.
    back_y = lambda x: front(x / (W / 2), 0.3).y + thick
    for z0, z1, x0, x1, bulge in ((0.14, 0.02, -0.17, 0.15, 0.050), (-0.10, -0.16, -0.15, 0.17, 0.038)):
        pts = []
        for k in range(9):
            s = k / 8.0
            x = x0 + (x1 - x0) * s
            pts.append(Vector((x, back_y(x) + 0.004 + bulge * math.sin(math.pi * s), z0 + (z1 - z0) * s)))
        for p0, p1 in zip(pts, pts[1:]):
            up = Vector((0, 0, 0.024))
            b.face([p0 - up, p1 - up, p1 + up, p0 + up],
                   [uv_in(LEATHER, 0.1, 0.2), uv_in(LEATHER, 0.3, 0.2), uv_in(LEATHER, 0.3, 0.4), uv_in(LEATHER, 0.1, 0.4)])
            d = Vector((0, 0.008, 0))
            b.face([p0 + up + d, p1 + up + d, p1 - up + d, p0 - up + d],
                   [uv_in(LEATHER, 0.5, 0.2), uv_in(LEATHER, 0.7, 0.2), uv_in(LEATHER, 0.7, 0.4), uv_in(LEATHER, 0.5, 0.4)])
        for p in (pts[0], pts[-1]):
            b.rivet(p + Vector((0, 0.010, 0)), (0, 1, 0), 0.013, metal)
    b.export("shield_" + variant)


# --- chorągiew -----------------------------------------------------------------------------------------

def banner(i, variant):
    b = Build()
    cell = (i * 256, 1200, 256, 600)
    rng = random.Random(950 + i)
    bw, top, length = 0.56, -0.30, 1.22
    cols, rows = 28, 40
    point = {"ascendens": 0.20, "radialis": 0.14, "martialis": 0.18}.get(variant, 0.03)

    def bottom(u):
        z = top - length + point * abs(u) ** 1.15 + 0.02
        ragged = 0.012 if variant == "ascendens" else 0.055
        return z + rng.uniform(-ragged, ragged)

    ends = [bottom(-1 + 2 * c / cols) for c in range(cols + 1)]

    def at(c, r):
        u = -1 + 2 * c / cols
        t = r / rows
        z = top + (ends[c] - top) * t
        x = u * bw / 2 * (1.0 - 0.02 * math.sin(math.pi * t)) + rng.uniform(-0.0, 0.0)
        y = 0.017 * math.sin(u * 4.2 + i) * t + 0.006 * math.sin(u * 9.0 + t * 7.0) * t
        return Vector((x, y, z))

    grid = [[at(c, r) for c in range(cols + 1)] for r in range(rows + 1)]

    def uv(p, back):
        u = p.x / bw + 0.5
        return uv_in(cell, 1.0 - u if back else u, (top - p.z) / length * 0.98)

    for r in range(rows):
        for c in range(cols):
            quad = [grid[r][c], grid[r + 1][c], grid[r + 1][c + 1], grid[r][c + 1]]
            b.face(quad, [uv(p, False) for p in quad])
    # Grubość płótna: podwinięte brzegi; postrzępione nitki u dołu.
    for edge in ([grid[r][0] for r in range(rows + 1)], [grid[r][cols] for r in range(rows + 1)], grid[rows], grid[0]):
        b.tube(edge, 0.0042, cell if variant == "ascendens" else ROPE, 5)
    if variant != "ascendens":
        for c in range(cols):
            for k in range(2):
                p = grid[rows][c].lerp(grid[rows][c + 1], rng.random())
                b.tube([p, p + Vector((rng.uniform(-0.008, 0.008), 0, -rng.uniform(0.015, 0.055)))], 0.0017, ROPE, 3, cap=False)
    # Szlufki na poprzeczce.
    for cx in (-0.22, 0.0, 0.22):
        ring = [Vector((cx, math.sin(a) * 0.026, -0.262 + math.cos(a) * 0.036)) for a in (math.tau * k / 14 for k in range(14))]
        for k in range(14):
            p0, p1 = ring[k], ring[(k + 1) % 14]
            s = Vector((0.032, 0, 0))
            b.face([p0 - s, p1 - s, p1 + s, p0 + s], [uv(p, False) for p in (p0 - s, p1 - s, p1 + s, p0 + s)])
    wood_z = -0.252
    b.tube([(-0.35, 0, wood_z), (0.35, 0, wood_z)], 0.017, POLE, 10)
    for s in (-1, 1):
        b.tube([(s * 0.35, 0, wood_z), (s * 0.385, 0, wood_z)], 0.027, IRON, 10)
    # Sznur w trójkąt do punktu zawieszenia i drzewce z grotem z tyłu.
    b.tube([(-0.31, -0.004, wood_z), (-0.15, 0.0, -0.12), (0.0, 0.015, 0.0), (0.15, 0.0, -0.12), (0.31, -0.004, wood_z)], 0.0065, ROPE, 6)
    b.tube([(0.0, 0.055, -1.75), (0.0, 0.055, 0.14)], 0.018, POLE, 10)
    b.tube([(0.0, 0.055, 0.11), (0.0, 0.055, 0.17), (0.0, 0.055, 0.22), (0.0, 0.055, 0.31)], 0.02, IRON, 8, radii=[0.024, 0.020, 0.040, 0.002])
    b.export("banner_" + variant)


def main():
    for i, variant in enumerate(VARIANTS):
        shield(i, variant)
        banner(i, variant)


if __name__ == "__main__":
    main()
