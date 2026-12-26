"""Podwójny miecz wężoluda: ciemny brąz, dwa węże połykające nasady falistych kling, rękojeść w skórze.

    blender -b --python assets/blender/wezoludz_bron.py

Zapisuje assets/models/monsters/wezoludz_miecz.glb (tekstury malowane od zera). Początek układu w środku rękojeści,
oś broni = +Y Blendera (w glTF -Z), szerokość klingi = Z. Wymiary zgodne z wezoludz_walka.py (BLADE_TO, HOLD_*).
"""
import math
import os

import bpy
import numpy as np

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "models", "monsters", "wezoludz_miecz.glb")
GRIP_R, GRIP_HALF, TIP = 0.018, 0.26, 0.90
SIZE = 512
## Pasy atlasu (u od, u do): skóra, brąz z łuską, klinga.
LEATHER, BRONZE, STEEL = (0.0, 0.25), (0.25, 0.5), (0.5, 1.0)

verts, faces, uvs, sharp = [], [], [], []


def loft(rings, strip, v0, v1, hard=False):
    """Powłoka przez pierścienie punktów (tej samej długości); UV w pasie `strip`."""
    n = len(rings[0])
    base = len(verts)
    for r in rings:
        verts.extend(r)
    for i in range(len(rings) - 1):
        a, b = v0 + (v1 - v0) * i / (len(rings) - 1), v0 + (v1 - v0) * (i + 1) / (len(rings) - 1)
        for k in range(n):
            l = (k + 1) % n
            faces.append((base + i * n + k, base + i * n + l, base + (i + 1) * n + l, base + (i + 1) * n + k))
            u0 = strip[0] + 0.004 + (strip[1] - strip[0] - 0.008) * k / n
            u1 = strip[0] + 0.004 + (strip[1] - strip[0] - 0.008) * (k + 1) / n
            uvs.append(((u0, a), (u1, a), (u1, b), (u0, b)))
            sharp.append(hard)


def ring(y, rx, rz, n, cz=0.0):
    return [(rx * math.cos(math.tau * k / n), y, cz + rz * math.sin(math.tau * k / n)) for k in range(n)]


def build():
    # rękojeść: lekko pogrubiona w miejscach owinięcia
    loft([ring(y, GRIP_R * (1 + 0.05 * (i % 2)), GRIP_R * (1 + 0.05 * (i % 2)), 10)
          for i, y in enumerate(np.linspace(-GRIP_HALF, GRIP_HALF, 27))], LEATHER, 0.0, 1.0)
    for sg in (1.0, -1.0):
        # łeb węża: szyja, skronie, pysk spłaszczony, z którego wychodzi klinga (żadnego jelca w poprzek)
        prof = [(0.235, 0.019, 0.019), (0.25, 0.028, 0.028), (0.265, 0.023, 0.025), (0.29, 0.026, 0.034),
                (0.315, 0.024, 0.040), (0.335, 0.017, 0.036), (0.355, 0.012, 0.031), (0.368, 0.006, 0.027)]
        rings = [ring(sg * y, x, z, 12) for y, x, z in prof]
        if sg < 0:
            rings = [r[::-1] for r in rings]
        loft(rings, BRONZE, 0.0 if sg > 0 else 0.5, 0.5 if sg > 0 else 1.0)
        for side in (-1.0, 1.0):  # oczy i łuki brwiowe
            c = (side * 0.022, sg * 0.305, 0.014)
            eye = [ring(c[1] + sg * d, r, r, 6, c[2]) for d, r in ((-0.008, 0.001), (-0.004, 0.006), (0.004, 0.006), (0.008, 0.001))]
            eye = [[(p[0] + c[0], p[1], p[2]) for p in r] for r in eye]
            loft(eye if sg > 0 else [r[::-1] for r in eye], BRONZE, 0.93, 0.99)
        # klinga: przekrój rombowy, fala jak u pełznącego węża, czubek w ostrze
        rings = []
        for i in range(29):
            s = i / 28.0
            y = 0.33 + (TIP - 0.33) * s
            w = 0.060 * (1.0 - s ** 3 * 0.55) * min(1.0, (1.0 - s) * 4.0) + 0.001
            t = 0.010 * (1.0 - 0.6 * s) * min(1.0, (1.0 - s) * 5.0) + 0.0004
            cz = sg * 0.028 * math.sin(math.tau * 2.0 * s) * (1.0 - s * 0.5) * min(1.0, s * 5.0)
            rings.append([(t, sg * y, cz), (0.0, sg * y, cz + w), (-t, sg * y, cz), (0.0, sg * y, cz - w)])
        if sg < 0:
            rings = [r[::-1] for r in rings]
        loft(rings, STEEL, 0.0, 1.0, True)


def smooth(x, a, b):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def paint():
    rng = np.random.default_rng(7)
    u, v = np.meshgrid((np.arange(SIZE) + 0.5) / SIZE, (np.arange(SIZE) + 0.5) / SIZE)

    def noise(cells):
        g = rng.random((cells + 2, cells + 2))
        x, y = u * cells, v * cells
        i, j = x.astype(int), y.astype(int)
        fx, fy = smooth(x - i, 0, 1), smooth(y - j, 0, 1)
        return (g[j, i] * (1 - fx) + g[j, i + 1] * fx) * (1 - fy) + (g[j + 1, i] * (1 - fx) + g[j + 1, i + 1] * fx) * fy

    n1, n2, n3 = noise(24), noise(96), noise(200)
    alb = np.zeros((SIZE, SIZE, 3))
    orm = np.zeros((SIZE, SIZE, 3))
    h = np.zeros((SIZE, SIZE))
    # skóra: ukośne pasy owijki
    m = u < 0.25
    band = np.abs(((v * 16 + u * 8) % 1.0) - 0.5) * 2
    col = np.array([0.15, 0.085, 0.052]) * (0.55 + 0.55 * smooth(1 - band, 0.0, 0.5) + 0.35 * (n2 - 0.5))[..., None]
    alb[m], h[m] = col[m], (smooth(1 - band, 0.0, 0.35) * 1.2 + n3 * 0.2)[m]
    orm[m] = np.stack([0.6 + 0.4 * smooth(1 - band, 0, 0.4), 0.62 + 0.2 * n1, np.zeros_like(u)], -1)[m]
    # brąz: zachodzące łuski, patyna w szczelinach
    m = (u >= 0.25) & (u < 0.5)
    row = v * 30
    cx = (u * 48 + 0.5 * (np.floor(row) % 2)) % 1.0 - 0.5
    cy = row % 1.0
    scale = smooth(1.0 - np.sqrt(cx ** 2 * 3.0 + (cy - 0.2) ** 2), 0.0, 0.45)
    base = np.array([0.36, 0.245, 0.125]) * (0.62 + 0.5 * scale + 0.4 * (n1 - 0.5))[..., None]
    pat = (smooth(1 - scale, 0.45, 0.9) * smooth(n1, 0.4, 0.7))[..., None]
    col = base * (1 - pat) + np.array([0.11, 0.21, 0.17]) * pat
    alb[m], h[m] = col[m], (scale * 1.4 + n3 * 0.15)[m]
    orm[m] = np.stack([0.55 + 0.45 * scale, 0.34 + 0.3 * pat[..., 0] + 0.12 * n2, 0.9 - 0.6 * pat[..., 0]], -1)[m]
    # klinga: cztery ściany; ostrze jasne od szlifu, przy grzbiecie wyryty kręty wąż
    m = u >= 0.5
    q = ((u - 0.5) * 8.0) % 2.0  # 0 = grzbiet, 1 = ostrze
    edge = 1.0 - np.abs(q - 1.0)
    groove = np.exp(-(((edge - 0.28 - 0.11 * np.sin(v * math.tau * 9)) / 0.045) ** 2)) * (v < 0.82)
    col = np.array([0.50, 0.37, 0.22]) * (0.8 + 0.35 * (n1 - 0.5) + 0.2 * (n3 - 0.5))[..., None]
    hone = smooth(edge, 0.55, 0.82)[..., None]
    col = col * (1 - hone) + np.array([0.97, 0.87, 0.66]) * hone
    col = col * (1 - 0.6 * groove[..., None])
    alb[m], h[m] = col[m], (-groove * 1.2 + n3 * 0.08)[m]
    orm[m] = np.stack([1.0 - 0.3 * groove, 0.42 - 0.2 * hone[..., 0] + 0.15 * n2 + 0.2 * groove, np.full_like(u, 0.82)], -1)[m]
    gy, gx = np.gradient(h)
    nrm = np.stack([-gx * 0.9, -gy * 0.9, np.ones_like(h)], -1)
    nrm = nrm / np.linalg.norm(nrm, axis=-1, keepdims=True) * 0.5 + 0.5
    return alb, orm, nrm


def image(name, rgb, data):
    im = bpy.data.images.new(name, SIZE, SIZE, alpha=False)
    if data:
        im.colorspace_settings.name = "Non-Color"
    px = np.ones((SIZE, SIZE, 4), np.float32)
    px[..., :3] = np.clip(rgb, 0, 1)
    im.pixels.foreach_set(px.ravel())
    im.pack()
    return im


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    build()
    me = bpy.data.meshes.new("Miecz")
    me.from_pydata(verts, [], faces)
    layer = me.uv_layers.new(name="UVMap")
    for poly, uv, hard in zip(me.polygons, uvs, sharp):
        poly.use_smooth = not hard
        for li, c in zip(poly.loop_indices, uv):
            layer.data[li].uv = c
    me.update()
    alb, orm, nrm = paint()
    mat = bpy.data.materials.new("MieczWeza")
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes["Principled BSDF"]

    def tex(im):
        node = nt.nodes.new("ShaderNodeTexImage")
        node.image = im
        return node

    nt.links.new(tex(image("albedo", alb, False)).outputs["Color"], bsdf.inputs["Base Color"])
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(tex(image("orm", orm, True)).outputs["Color"], sep.inputs["Color"])
    nt.links.new(sep.outputs["Green"], bsdf.inputs["Roughness"])
    nt.links.new(sep.outputs["Blue"], bsdf.inputs["Metallic"])
    nm = nt.nodes.new("ShaderNodeNormalMap")
    nt.links.new(tex(image("normal", nrm, True)).outputs["Color"], nm.inputs["Color"])
    nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
    me.materials.append(mat)
    ob = bpy.data.objects.new("Miecz", me)
    bpy.context.collection.objects.link(ob)
    bpy.ops.export_scene.gltf(filepath=OUT, export_format="GLB", export_yup=True, export_tangents=True, export_animations=False,
                              export_cameras=False, export_lights=False)
    print("ZAPISANO", OUT, "trójkąty:", sum(len(f) - 2 for f in faces))


main()
