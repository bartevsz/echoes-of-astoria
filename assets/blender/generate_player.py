"""Model postaci gracza: bezimienny, zużyty wojną wojownik w przeszywanicy, kolczudze i zszywanej skórze.

Uruchomienie:  nice -n 15 blender -b -P assets/blender/generate_player.py [-- --render KATALOG] [-- --no-bake]
Wynik: assets/models/player/player.glb (szkielet UAL 1 + siatki "Arms", "Body", "Head", bez animacji)
oraz assets/textures/player/player_{arms,body,head}_sculpt.png (normalna rzeźby w RG, okluzja w B, UV2).

"Jeden kawałek gliny" (claude/kierunek-artystyczny-postaci.md): zamknięte masy -> voxel remesh w jedną
powierzchnię -> wygładzenie -> fałdy, wcięcia pasów i szwy jako przemieszczenie -> decymacja do budżetu
-> cięcia na granicach materiałów -> wagi na szkielet -> wypalenie normalnych i AO z rzeźby wysokiej.
Sloty nazywają się jak biblioteki (M_Metal_*, M_Leather_*, M_Player_*); UV1 w metrach pod kafle bibliotek.
Anatomia tułowia i twarzy ze wspólnej bazy assets/blender/human_base.py.
"""
import math
import os
import sys

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector, noise
from mathutils.bvhtree import BVHTree

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(ROOT, "assets/blender"))
import human_base as hb  # noqa: E402

RIG_PATH = os.path.join(ROOT, "assets/models/character_rig_clips.glb")
OUT = os.path.join(ROOT, "assets/models/player/player.glb")
TEX = os.path.join(ROOT, "assets/textures/player")
TAU = math.tau

MAIL, IRON, STEEL, BRASS = "M_Metal_Chainmail", "M_Metal_WroughtIron", "M_Metal_BlackenedSteel", "M_Metal_Brass"
L_WORN, L_DARK, L_SUEDE, L_PATCH, L_SCAR = ("M_Leather_Worn", "M_Leather_DarkOiled", "M_Leather_Suede",
                                            "M_Leather_Patched", "M_Leather_Scarred")
GAMB, WOOL, SKIN, GLOVE = "M_Player_Gambeson", "M_Player_Wool", "M_Player_Skin", "M_Player_Glove"
TILE = {MAIL: 0.16, IRON: 0.30, STEEL: 0.35, BRASS: 0.25, L_WORN: 0.50, L_DARK: 0.50, L_SUEDE: 0.40,
        L_PATCH: 0.50, L_SCAR: 0.50, GAMB: 0.24, WOOL: 0.20, SKIN: 0.22, GLOVE: 0.22}
W = (1.0, 1.0, 1.0)
ARM_Z, ARM_Y = 1.441, 0.066
PRESET = hb.PRESETS["average"]
TRIS = {"arm": 3800, "body": 5600, "head": 3000}  # cele decymacji; cięcia granic dodają kilkanaście %


def clamp01(v):
    return max(0.0, min(1.0, v))


def smooth01(v):
    v = clamp01(v)
    return v * v * (3.0 - 2.0 * v)


def mul(c, k):
    return (c[0] * k, c[1] * k, c[2] * k)


def lerp3(a, b, k):
    k = clamp01(k)
    return tuple(x + (y - x) * k for x, y in zip(a, b))


def bump(x, c, w):
    return math.exp(-((x - c) / w) ** 2)


def nz(p, f, seed=0.0):
    return noise.noise(Vector(p) * f + Vector((seed, seed * 1.7, seed * 2.3)))


# --- wagi -----------------------------------------------------------------------------------------
def chain(t, bones, edges, widths):
    out = {bones[0]: 1.0}
    for i, e in enumerate(edges):
        k = smooth01((t - e) / (2.0 * widths[i]) + 0.5)
        if k <= 0.0:
            break
        out = {b: w * (1 - k) for b, w in out.items()}
        out[bones[i + 1]] = out.get(bones[i + 1], 0.0) + k
    return out


def blend(a, b, k):
    k = clamp01(k)
    out = {n: w * (1 - k) for n, w in a.items()}
    for n, w in b.items():
        out[n] = out.get(n, 0.0) + w * k
    return out


def side(p):
    return "L" if p.x >= 0 else "R"


def w_torso(p):
    w = chain(p.z, ["DEF-hips", "DEF-spine.001", "DEF-spine.002", "DEF-spine.003", "DEF-neck", "DEF-head"],
              [1.05, 1.17, 1.31, 1.515, 1.59], [0.05, 0.055, 0.06, 0.022, 0.02])
    sh = smooth01((abs(p.x) - 0.09) / 0.12) * smooth01((p.z - 1.34) / 0.1)
    if sh > 0 and p.z < 1.53:
        w = blend(w, {"DEF-shoulder." + side(p): 1.0}, sh * 0.7)
    leg = smooth01((0.99 - p.z) / 0.16) * smooth01(abs(p.x) / 0.09)
    if leg > 0:
        w = blend(w, {"DEF-thigh." + side(p): 1.0}, leg * 0.75)
    return w


def w_arm(p):
    s = side(p)
    return chain(abs(p.x), ["DEF-spine.003", "DEF-shoulder." + s, "DEF-upper_arm." + s, "DEF-forearm." + s,
                            "DEF-hand." + s], [0.13, 0.215, 0.466, 0.737], [0.03, 0.045, 0.055, 0.02])


def w_skirt(p):
    w = chain(p.z, ["DEF-hips", "DEF-spine.001"], [1.05], [0.05])
    leg = smooth01((0.97 - p.z) / 0.24) * (0.35 + 0.65 * smooth01(abs(p.x) / 0.1))
    if leg > 0:
        r = smooth01(p.x / 0.1 + 0.5)
        w = blend(w, {"DEF-thigh.L": r, "DEF-thigh.R": 1 - r}, leg * 0.92)
    return w


def w_leg(p):
    s = side(p)
    if p.z > 0.2:
        return chain(-p.z, ["DEF-hips", "DEF-thigh." + s, "DEF-shin." + s], [-0.91, -0.525], [0.07, 0.065])
    foot = chain(-p.z, ["DEF-shin." + s, "DEF-foot." + s], [-0.11], [0.04])
    return blend(foot, {"DEF-toe." + s: 1.0}, smooth01((-0.115 - p.y) / 0.05 + 0.5))


def fixed(w):
    return lambda p: dict(w)




class Mesh:
    def __init__(self):
        self.v, self.w, self.c, self.f = [], [], [], []

    def add(self, p, wfn, col):
        p = Vector(p)
        self.v.append(p)
        self.w.append(wfn(p))
        self.c.append(col(p) if callable(col) else col)
        return len(self.v) - 1

    def face(self, idx, mat, uvs, away=None):
        """away: punkt wewnątrz bryły; ściana jest obracana normalną od niego."""
        if away is not None:
            pts = [self.v[i] for i in idx]
            n = Vector((0, 0, 0))
            for a, b in zip(pts, pts[1:] + pts[:1]):
                n += a.cross(b)
            centre = sum(pts, Vector()) / len(pts)
            if n.dot(centre - away) < 0:
                idx, uvs = idx[::-1], uvs[::-1]
        self.f.append((idx, mat, uvs))

    def loft(self, rings, wfn, mat, col=W, closed=True, cap0=False, cap1=False, skip=None, v0=0.0, out_from=None):
        """rings: listy punktów o tej samej długości. UV: u po obwodzie (całkowita liczba kafli), v wzdłuż (m)."""
        n = len(rings[0])
        ids = [[self.add(p, wfn, col) for p in r] for r in rings]
        centres = [sum((Vector(p) for p in r), Vector()) / n for r in rings]
        segs = n if closed else n - 1
        circ = sum(sum((Vector(r[(i + 1) % n]) - Vector(r[i])).length for i in range(segs)) for r in rings) / len(rings)
        tile = TILE[mat]
        total = max(1, round(circ / tile)) * tile if closed else circ
        v = v0
        for k in range(len(rings) - 1):
            step = sum((Vector(rings[k + 1][i]) - Vector(rings[k][i])).length for i in range(n)) / n
            mid = (centres[k] + centres[k + 1]) / 2 if out_from is None else out_from
            for i in range(segs):
                j = (i + 1) % n
                if skip and skip((Vector(rings[k][i]) + Vector(rings[k + 1][j])) / 2):
                    continue
                u0, u1 = total * i / segs, total * (i + 1) / segs
                self.face([ids[k][i], ids[k][j], ids[k + 1][j], ids[k + 1][i]], mat,
                          [(u0, v), (u1, v), (u1, v + step), (u0, v + step)], mid)
            v += step
        for on, k, other in ((cap0, 0, 1), (cap1, -1, -2)):
            if on:
                away = centres[other]
                pts = [self.v[i] for i in ids[k]]
                self.face(list(ids[k]), mat, [(p.x + p.y, p.z + p.y) for p in pts], away)
        return ids

    def tube(self, pts, radii, wfns, mat, col=W, sides=6, cap0=False, cap1=True):
        pts = [Vector(p) for p in pts]
        d0 = (pts[1] - pts[0]).normalized()
        u = Vector((0, 0, 1)) if abs(d0.z) < 0.9 else Vector((0, 1, 0))
        rings, ws = [], []
        for k, p in enumerate(pts):
            d = (pts[min(k + 1, len(pts) - 1)] - pts[max(k - 1, 0)]).normalized()
            u = (u - d * u.dot(d)).normalized()
            s = d.cross(u)
            rings.append([p + (u * math.cos(TAU * i / sides) + s * math.sin(TAU * i / sides)) * radii[k]
                          for i in range(sides)])
            ws.append(wfns[k] if isinstance(wfns, list) else wfns)
        ids = [[self.add(q, ws[k], col) for q in r] for k, r in enumerate(rings)]
        tile = TILE[mat]
        v = 0.0
        circ = max(TAU * max(radii), 0.001)
        for k in range(len(pts) - 1):
            step = (pts[k + 1] - pts[k]).length
            for i in range(sides):
                j = (i + 1) % sides
                self.face([ids[k][i], ids[k][j], ids[k + 1][j], ids[k + 1][i]], mat,
                          [(circ * i / sides, v), (circ * (i + 1) / sides, v),
                           (circ * (i + 1) / sides, v + step), (circ * i / sides, v + step)], (pts[k] + pts[k + 1]) / 2)
            v += step
        for on, k, other in ((cap0, 0, 1), (cap1, len(pts) - 1, len(pts) - 2)):
            if on:
                d = (pts[k] - pts[other]).normalized()
                apex = self.add(pts[k] + d * radii[k] * 0.5, ws[k], col)
                for i in range(sides):
                    j = (i + 1) % sides
                    self.face([ids[k][i], ids[k][j], apex], mat,
                              [(circ * i / sides, v), (circ * (i + 1) / sides, v), (circ * i / sides, v + radii[k])],
                              pts[k] - d * 0.02)

    def blob(self, c, size, wfn, mat, col=W, sides=8, rows=4, rot=None, power=0.8):
        c = Vector(c)
        rot = rot or Matrix.Identity(3)
        rings = []
        for k in range(rows + 1):
            t = -math.pi / 2 + math.pi * (0.08 + 0.84 * k / rows)
            r, z = math.cos(t) ** power, math.copysign(abs(math.sin(t)) ** power, math.sin(t))
            rings.append([c + rot @ Vector((math.cos(TAU * i / sides) * r * size[0] / 2,
                                            math.sin(TAU * i / sides) * r * size[1] / 2, z * size[2] / 2))
                          for i in range(sides)])
        self.loft(rings, wfn, mat, col, cap0=True, cap1=True, out_from=c)

PREVIEW = False
_mats = {}


def material(name):
    if name in _mats:
        return _mats[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    bsdf.inputs["Roughness"].default_value = 0.8
    attr = nt.nodes.new("ShaderNodeVertexColor")
    attr.layer_name = "Col"
    colour = attr.outputs["Color"]
    if PREVIEW:
        folder, slug = {"M_Metal": ("armor", "metal_"), "M_Leath": ("leather", "leather_"),
                        "M_Playe": ("player", "player_")}[name[:7]]
        slug += name.split("_")[2].lower()
        base = os.path.join(ROOT, "assets/textures", folder, slug + "_")
        mapping = nt.nodes.new("ShaderNodeMapping")
        mapping.inputs["Scale"].default_value = (1 / TILE[name], 1 / TILE[name], 1)
        coords = nt.nodes.new("ShaderNodeUVMap")
        nt.links.new(coords.outputs["UV"], mapping.inputs["Vector"])

        def tex(kind, data):
            n = nt.nodes.new("ShaderNodeTexImage")
            n.image = bpy.data.images.load(base + kind + ".png")
            if data:
                n.image.colorspace_settings.name = "Non-Color"
            nt.links.new(mapping.outputs["Vector"], n.inputs["Vector"])
            return n

        mix = nt.nodes.new("ShaderNodeMix")
        mix.data_type, mix.blend_type = "RGBA", "MULTIPLY"
        mix.inputs["Factor"].default_value = 1.0
        nt.links.new(tex("albedo", False).outputs["Color"], mix.inputs[6])
        nt.links.new(colour, mix.inputs[7])
        colour = mix.outputs[2]
        nt.links.new(tex("roughness", True).outputs["Color"], bsdf.inputs["Roughness"])
        nmap = nt.nodes.new("ShaderNodeNormalMap")
        nt.links.new(tex("normal", True).outputs["Color"], nmap.inputs["Color"])
        nt.links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])
        if name.startswith("M_Metal"):
            nt.links.new(tex("metallic", True).outputs["Color"], bsdf.inputs["Metallic"])
    nt.links.new(colour, bsdf.inputs["Base Color"])
    _mats[name] = m
    return m



def interp(table, z):
    if z <= table[0][0]:
        return list(table[0][1:])
    for a, b in zip(table, table[1:]):
        if z <= b[0]:
            k = (z - a[0]) / (b[0] - a[0])
            return [x + (y - x) * k for x, y in zip(a[1:], b[1:])]
    return list(table[-1][1:])


def ang_diff(a, b):
    return math.atan2(math.sin(a - b), math.cos(a - b))


def band(x, c, half, soft):
    """1 wewnątrz pasa |x-c| < half, miękki brzeg o szerokości soft."""
    return smooth01((half - abs(x - c)) / soft + 0.5)


def lofted(m, rings, mat=GLOVE):
    m.loft(rings, fixed({"root": 1.0}), mat, W, cap0=True, cap1=True)


# =================================================================================================
# potok gliny
# =================================================================================================
def make_object(name, verts, faces):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in verts], [], faces)
    obj = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(obj)
    return obj


def apply_modifier(obj, mod):
    with bpy.context.temp_override(object=obj, active_object=obj, selected_objects=[obj]):
        bpy.ops.object.modifier_apply(modifier=mod.name)


def clay(name, src, voxel, smooth_iters, detail):
    """Zamknięte masy z `src` -> jedna powierzchnia + detal rzeźbiarski (przemieszczenie wzdłuż normalnych)."""
    obj = make_object(name + "_high", src.v, [f[0] for f in src.f])
    mod = obj.modifiers.new("r", "REMESH")
    mod.mode = "VOXEL"
    mod.voxel_size = voxel
    apply_modifier(obj, mod)
    mod = obj.modifiers.new("s", "SMOOTH")
    mod.factor, mod.iterations = 0.6, smooth_iters
    apply_modifier(obj, mod)
    me = obj.data
    normals = [v.normal.copy() for v in me.vertices]
    for v, n in zip(me.vertices, normals):
        v.co += n * detail(v.co, n)
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    me.update()
    return obj


def paint(high, col_fn):
    """Kolor (odcień, przetarcia, ściegi, brud) na wierzchołkach gęstej rzeźby; potem wypalany w teksturę."""
    me = high.data
    attr = me.color_attributes.new("Paint", "FLOAT_COLOR", "POINT")
    values = np.empty(len(me.vertices) * 4, dtype=np.float32)
    for i, v in enumerate(me.vertices):
        p = v.co
        c = col_fn(p)
        k = 1.0 + nz(p, 26.0) * 0.07 + nz(p, 8.0, 3.0) * 0.07
        dust = smooth01((0.6 - p.z) / 0.55) * clamp01(0.6 + nz(p, 11.0, 5.0))
        rgb = (clamp01(c[0] * k * (1 + 0.04 * dust)), clamp01(c[1] * k * (1 - 0.10 * dust)),
               clamp01(c[2] * k * (1 - 0.24 * dust)))
        values[i * 4:i * 4 + 4] = (*[x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in rgb], 1.0)
    attr.data.foreach_set("color", values)
    mat = bpy.data.materials.new("paint_" + high.name)
    mat.use_nodes = True
    nt = mat.node_tree
    node = nt.nodes.new("ShaderNodeAttribute")
    node.attribute_name = "Paint"
    emit = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(node.outputs["Color"], emit.inputs["Color"])
    nt.links.new(emit.outputs["Emission"], nt.nodes["Material Output"].inputs["Surface"])
    me.materials.clear()
    me.materials.append(mat)


def decimate(high, target, planes):
    """Kopia niskopoligonowa + czyste cięcia (punkt, normalna, warunek na środek ściany)."""
    low = high.copy()
    low.data = high.data.copy()
    low.name = high.name.replace("_high", "")
    bpy.context.scene.collection.objects.link(low)
    tris = sum(len(p.vertices) - 2 for p in low.data.polygons)
    mod = low.modifiers.new("d", "DECIMATE")
    mod.ratio = target / tris
    mod.use_collapse_triangulate = True
    apply_modifier(low, mod)
    bm = bmesh.new()
    bm.from_mesh(low.data)
    for co, no, cond in planes:
        faces = [f for f in bm.faces if cond(f.calc_center_median())]
        geom = faces + list({e for f in faces for e in f.edges}) + list({v for f in faces for v in f.verts})
        if geom:
            bmesh.ops.bisect_plane(bm, geom=geom, plane_co=co, plane_no=no, dist=0.0012)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.to_mesh(low.data)
    bm.free()
    return low


def finish(low, weight_fn, mat_fn, uv_fn):
    """Atrybuty siatki: sloty, UV w metrach, kolory wierzchołków, wagi."""
    me = low.data
    me.materials.clear()
    mats = [mat_fn(p.center) for p in me.polygons]
    slots = sorted(set(mats))
    for s in slots:
        me.materials.append(material(s))
    for a in list(me.color_attributes):
        me.color_attributes.remove(a)
    while me.uv_layers:
        me.uv_layers.remove(me.uv_layers[0])
    col = me.color_attributes.new("Col", "BYTE_COLOR", "CORNER")
    uv = me.uv_layers.new(name="UVMap")
    for poly, mat in zip(me.polygons, mats):
        poly.material_index = slots.index(mat)
        poly.use_smooth = True
        uvs = uv_fn(poly.center, [me.vertices[i].co for i in poly.vertices])
        for li, t in zip(poly.loop_indices, uvs):
            col.data[li].color_srgb = (1.0, 1.0, 1.0, 1.0)  # kolor jest w teksturze malowania (UV2)
            uv.data[li].uv = (t[0], 1.0 - t[1])
    me.color_attributes.active_color = col
    low.vertex_groups.clear()
    groups = {}
    for i, v in enumerate(me.vertices):
        top = sorted(weight_fn(v.co).items(), key=lambda kv: -kv[1])[:4]
        total = sum(x for _, x in top)
        for bone, x in top:
            if x / total < 0.001:
                continue
            if bone not in groups:
                groups[bone] = low.vertex_groups.new(name=bone)
            groups[bone].add([i], x / total, "REPLACE")
    me.update()


def unwrap_bake(low):
    me = low.data
    layer = me.uv_layers.new(name="Bake")
    me.uv_layers.active = layer
    bpy.ops.object.select_all(action="DESELECT")
    low.select_set(True)
    bpy.context.view_layer.objects.active = low
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(62), island_margin=0.004, area_weight=0.0)
    bpy.ops.uv.pack_islands(margin=0.004)
    bpy.ops.object.mode_set(mode="OBJECT")
    me.uv_layers.active = me.uv_layers["UVMap"]


def bake(low, high, part, size, ao_dist):
    """Normalna (styczna, UV "Bake") i AO z high na low; zapis: RG = normalna, B = okluzja."""
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.render.threads_mode, sc.render.threads = "FIXED", 8
    if sc.world is None:
        sc.world = bpy.data.worlds.new("w")
    sc.world.light_settings.distance = ao_dist
    me = low.data
    me.uv_layers.active = me.uv_layers["Bake"]
    for o in sc.collection.objects:
        o.hide_render = o not in (low, high)
    images = {}
    for kind, samples in (("NORMAL", 8), ("AO", 48), ("EMIT", 1)):
        img = bpy.data.images.new("%s_%s" % (part, kind), size, size, alpha=False, float_buffer=False)
        img.colorspace_settings.name = "sRGB" if kind == "EMIT" else "Non-Color"
        for slot in me.materials:
            nt = slot.node_tree
            node = nt.nodes.get("bake") or nt.nodes.new("ShaderNodeTexImage")
            node.name = "bake"
            node.image = img
            nt.nodes.active = node
        bpy.ops.object.select_all(action="DESELECT")
        high.select_set(True)
        low.select_set(True)
        bpy.context.view_layer.objects.active = low
        sc.cycles.samples = samples
        bpy.ops.object.bake(type=kind, use_selected_to_active=True, cage_extrusion=0.0035, max_ray_distance=0.011,
                            margin=6, use_clear=True)
        a = np.empty(size * size * 4, dtype=np.float32)
        img.pixels.foreach_get(a)
        images[kind] = a.reshape(size, size, 4)
    out = images["NORMAL"].copy()
    out[..., 2] = images["AO"][..., 0]
    out[..., 3] = 1.0
    for kind, pixels, space in (("sculpt", out, "Non-Color"), ("paint", images["EMIT"], "sRGB")):
        res = bpy.data.images.new(part + "_" + kind, size, size, alpha=False)
        res.colorspace_settings.name = space
        res.pixels.foreach_set(pixels.ravel())
        path = os.path.join(TEX, "player_%s_%s.png" % (part, kind))
        res.filepath_raw, res.file_format = path + ".tmp.png", "PNG"
        res.save()
        os.replace(path + ".tmp.png", path)
        if not os.path.exists(path + ".import"):  # bez trybu "normal map": kanał B (AO) musi zostać
            open(path + ".import", "w").write(
                '[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[params]\n\ncompress/mode=2\n'
                'compress/high_quality=true\nmipmaps/generate=true\ncompress/normal_map=2\ndetect_3d/compress_to=0\n')
    for slot in me.materials:  # węzeł wypieku nie może trafić do eksportu
        slot.node_tree.nodes.remove(slot.node_tree.nodes["bake"])
    me.uv_layers.active = me.uv_layers["UVMap"]
    for o in sc.collection.objects:
        o.hide_render = False


# =================================================================================================
# ręka (lewa; prawa to lustro)
# =================================================================================================
# x, półoś y, półoś z, przesunięcie y
ARM_T = [(0.130, 0.068, 0.066, 0.0), (0.200, 0.064, 0.064, 0.0), (0.300, 0.053, 0.053, 0.0),
         (0.400, 0.0495, 0.0495, 0.0), (0.470, 0.0485, 0.0485, 0.0), (0.520, 0.0455, 0.0445, 0.0),
         (0.560, 0.0450, 0.0430, 0.0), (0.620, 0.0420, 0.0395, 0.0), (0.660, 0.0392, 0.0355, 0.0),
         (0.695, 0.0362, 0.0312, 0.0), (0.720, 0.0345, 0.0285, 0.0), (0.745, 0.0325, 0.0230, 0.000),
         (0.765, 0.0385, 0.0215, 0.001), (0.785, 0.0440, 0.0202, 0.002), (0.808, 0.0480, 0.0192, 0.004),
         (0.832, 0.0505, 0.0174, 0.005), (0.852, 0.0510, 0.0152, 0.005), (0.864, 0.0485, 0.0118, 0.005),
         (0.871, 0.0430, 0.0072, 0.005)]
RADII = {"f_index": 0.0114, "f_middle": 0.0116, "f_ring": 0.0110, "f_pinky": 0.0097, "thumb": 0.0142}
STRAPS = (0.570, 0.676)
SPLINTS = (58.0, 90.0, 122.0)
BUCKLE_A = math.radians(160)
FINGERS = {}  # nazwa -> (punkty, promień)


def arm_angle(p):
    return math.atan2(p.z - ARM_Z, p.y - ARM_Y)


def mail_edge(a):
    return 0.447 + 0.0055 * math.sin(a * 11.0) + 0.006 * nz((a * 2.0, 0.3, 0.0), 1.0)


def arm_relief(x, a):
    """Przemieszczenie promieniowe rzeźby ręki [m]: fałdy, pikowanie, karwasz, rzemienie, mankiet."""
    d = 0.0
    edge = mail_edge(a)
    if x < edge:  # kolczuga: zwisające fałdy, zgrubiały brzeg
        d += 0.0032 + 0.0022 * nz((x * 26, a * 1.5, 1.0), 1.0)
        d += 0.0030 * math.sin(x * 190 + a * 2.0 + 1.6 * nz((a, x * 9, 2.0), 1.0)) * band(x, 0.40, 0.045, 0.04)
        d += 0.0016 * bump(x, edge - 0.004, 0.004)
    elif x < 0.548:  # przeszywanica: sześć wałków i zgniecione fałdy
        k = smooth01((x - edge) / 0.008) * smooth01((0.548 - x) / 0.006)
        d += k * (0.0052 * (abs(math.sin(a * 3.0)) ** 0.5 - 0.62))
        for c, amp, skew in ((0.470, 0.0038, 0.9), (0.492, -0.0032, -0.6), (0.512, 0.0040, 0.5), (0.531, -0.0030, -0.9)):
            d += amp * bump(x, c + skew * 0.006 * math.sin(a + c * 90), 0.0062) * (0.55 + 0.45 * math.sin(a * 2 + c * 300))
    # karwasz: relief narastający z rękawa, zawinięte brzegi
    d += 0.0026 * band(x, 0.630, 0.082, 0.004)
    d += 0.0036 * bump(x, 0.5515, 0.0036) + 0.0032 * bump(x, 0.7085, 0.0034)
    d -= 0.0020 * bump(x, 0.5458, 0.0022) + 0.0018 * bump(x, 0.5590, 0.0020) + 0.0016 * bump(x, 0.7015, 0.0020)
    for s in STRAPS:  # rzemień wcina się w formę: rowki po bokach, płaski grzbiet
        d += 0.0022 * band(x, s, 0.0082, 0.003)
        d -= 0.0024 * (bump(x, s - 0.0108, 0.0024) + bump(x, s + 0.0108, 0.0024))
        da = ang_diff(a, BUCKLE_A) * 0.042
        ring = max(band(x, s, 0.0125, 0.002) * band(da, 0.0, 0.0105, 0.002)
                   - band(x, s, 0.0075, 0.002) * band(da, 0.0, 0.0055, 0.002), 0.0)
        d += 0.0030 * ring + 0.0022 * bump(x, s, 0.009) * bump(da, 0.0, 0.0018)
    if 0.585 < x < 0.701:  # listwy stalowe jako żebra z fazą
        ends = smooth01((x - 0.588) / 0.010) * smooth01((0.698 - x) / 0.010)
        for deg in SPLINTS:
            da = ang_diff(a, math.radians(deg)) * 0.040
            d += 0.0028 * band(da, 0.0, 0.0050, 0.0035) * ends
            d -= 0.0009 * bump(abs(da), 0.0076, 0.0016) * ends
            for rx in (0.601, 0.643, 0.685):
                d += 0.0019 * bump(math.hypot(x - rx, da), 0.0, 0.0032)
    under = ang_diff(a, math.radians(270))  # sznurowanie od spodu
    if 0.583 < x < 0.665 and abs(under) < 0.42:
        tri = abs(((x - 0.583) / 0.022) % 1.0 - 0.5) * 2.0 - 0.5
        d += 0.0017 * bump(under * 0.040 - tri * 0.022, 0.0, 0.0022)
        d -= 0.0022 * bump(under, 0.0, 0.07)
    # mankiet rękawicy wyrasta spod karwasza
    d += 0.0040 * bump(x, 0.7165, 0.0042) - 0.0012 * bump(x, 0.7235, 0.0020)
    d += 0.0017 * math.sin((x + 0.004 * math.sin(a * 2)) * 620) * band(x, 0.737, 0.011, 0.006) * (0.6 + 0.4 * math.sin(a * 3))
    return d


def build_arm_sources(bones):
    m = Mesh()
    xs = []
    x = 0.130
    while x < 0.8705:
        xs.append(x)
        x += 0.0017 if 0.44 < x < 0.75 else 0.0045
    xs.append(0.871)
    rings = []
    for x in xs:
        ry, rz, dy = interp(ARM_T, x)
        power = 1.0 - 0.28 * smooth01((x - 0.73) / 0.04)
        row = []
        for i in range(120):
            a = TAU * i / 120
            c, sn = math.cos(a), math.sin(a)
            p = Vector((x, ARM_Y + dy + math.copysign(abs(c) ** power, c) * ry, ARM_Z + math.copysign(abs(sn) ** power, sn) * rz))
            r = Vector((0, p.y - ARM_Y, p.z - ARM_Z)).normalized()
            p += r * arm_relief(x, a)
            thumb = 0.010 * bump(x, 0.783, 0.025) * max(0.0, -c) * max(0.0, -sn) * 2.0
            p += r * thumb
            row.append(p)
        rings.append(row)
    lofted(m, rings)
    for finger, r in RADII.items():
        segs = [bones["DEF-%s.%02d.L" % (finger, i)] for i in (1, 2, 3)]
        p1, p2, p3, p4 = segs[0][0], segs[1][0], segs[2][0], segs[2][1]
        d0 = (p2 - p1).normalized()
        thumb = finger == "thumb"
        pts = [p1 - d0 * (0.028 if thumb else 0.020), p1, p1.lerp(p2, 0.5), p2, p2.lerp(p3, 0.5), p3,
               p3.lerp(p4, 0.55), p4 - d0 * 0.006, p4 - d0 * 0.001]
        radii = [r * (1.30 if thumb else 1.02), r * (1.18 if thumb else 1.09), r * 0.95, r * 1.06, r * 0.90, r * 0.99,
                 r * 0.90, r * 0.80, r * 0.56]
        m.tube(pts, radii, fixed({"root": 1.0}), GLOVE, W, sides=20, cap0=True, cap1=True)
        FINGERS[finger] = ([p1, p2, p3, p4], r)
        if not thumb:  # knykieć: nabrzmienie, nie doklejka
            m.blob(p1 + Vector((-0.005, 0, 0.0074)), (0.024, 0.0165, 0.0115), fixed({"root": 1.0}), GLOVE, W,
                   sides=16, rows=8, power=1.0)
    return m


def near_finger(p):
    """(nazwa, odległość od powierzchni palca, droga od nasady, punkt osi, kierunek) najbliższego palca."""
    best = ("", 1.0, -1.0, p, Vector((1, 0, 0)))
    for name, (pts, r) in FINGERS.items():
        run = 0.0
        for k in range(3):
            a, b = pts[k], pts[k + 1]
            ab = b - a
            t = (p - a).dot(ab) / ab.length_squared
            tc = min(max(t, -0.6 if k == 0 else 0.0), 1.0 if k < 2 else 1.25)
            q = a + ab * tc
            d = (p - q).length - r
            if d < best[1]:
                best = (name, d, run + ab.length * tc, q, ab.normalized())
            run += ab.length
    return best


def on_finger(p):
    f = near_finger(p)
    thumb = f[0] == "thumb"
    return f if f[1] < 0.0045 and f[2] > (-0.006 if thumb else 0.004) and (thumb or p.x > 0.858) else None


def arm_detail(p, n):
    """Drobny detal na przetopionej powierzchni: zagięcia palców, szwy, łata na grzbiecie, ściegi."""
    d = 0.00035 * nz(p, 190.0, 7.0) * smooth01((p.x - 0.70) / 0.02)
    f = on_finger(p)
    if f:
        name, _d, run, q, axis = f
        pts = FINGERS[name][0]
        j2 = (pts[1] - pts[0]).length
        j3 = j2 + (pts[2] - pts[1]).length
        top = max(0.0, n.z)
        for j in (j2, j3):
            for off in (-0.0036, 0.0, 0.0036):
                d -= (0.00085 if off == 0.0 else 0.0006) * bump(run + 0.0016 * n.y - (j + off), 0.0, 0.0011) * (0.4 + 0.6 * top)
        side_dir = axis.cross(Vector((0, 0, 1))).normalized()
        for edge in (-1.0, 1.0):  # wypustka szwu po bokach palca
            off = (p - q).dot(side_dir) * edge
            d += 0.0009 * bump(p.z - q.z - 0.0012, 0.0, 0.0014) * smooth01(off / 0.006)
    a = arm_angle(p)
    # grzbiet dłoni: naszyta łata o wciętym brzegu i ściegach
    if 0.755 < p.x < 0.852 and n.z > 0.35:
        u = (p.y - ARM_Y - 0.004)
        inside = band(p.x, 0.804, 0.033, 0.003) * band(u, 0.0, 0.031, 0.003)
        rim = max(abs(p.x - 0.804) - 0.033, abs(u) - 0.031)
        d += 0.0016 * inside - 0.0008 * bump(rim, 0.001, 0.0016)
        dots = max(0.0, math.sin((p.x + u) * TAU / 0.0085)) ** 2
        d += 0.0010 * bump(rim, 0.0042, 0.0016) * dots
    for x0 in (0.557, 0.700, 0.713):  # rzędy ściegów na karwaszu i mankiecie
        if abs(p.x - x0) < 0.004:
            d += 0.0008 * bump(p.x - x0, 0.0, 0.0013) * max(0.0, math.sin(a * 0.040 * TAU / 0.0075)) ** 2
    return d


def arm_weights(p):
    base = w_arm(p)
    name, dist, run, _q, _axis = near_finger(p)
    if dist > 0.008 or (name != "thumb" and p.x < 0.835) or (name == "thumb" and run < -0.012):
        return base
    pts = FINGERS[name][0]
    j2 = (pts[1] - pts[0]).length
    j3 = j2 + (pts[2] - pts[1]).length
    names = ["DEF-hand.L"] + ["DEF-%s.%02d.L" % (name, i) for i in (1, 2, 3)]
    chain_w = chain(run, names, [0.0, j2, j3], [0.007, 0.006, 0.005])
    k = smooth01((0.008 - dist) / 0.006) * (1.0 if name != "thumb" else smooth01((run + 0.012) / 0.012))
    return blend(base, chain_w, k)


def buckle_at(x, a):
    da = ang_diff(a, BUCKLE_A) * 0.042
    return any(abs(x - s) < 0.0135 and abs(da) < 0.0115 and not (abs(x - s) < 0.0062 and abs(da) < 0.0045) for s in STRAPS)


def arm_material(c):
    x, a = c.x, arm_angle(c)
    if on_finger(c):
        return GLOVE
    if x < mail_edge(a):
        return MAIL
    if x < 0.5475:
        return GAMB
    if x < 0.7125:
        if buckle_at(x, a):
            return BRASS
        if any(abs(x - s) < 0.0098 for s in STRAPS):
            return L_DARK
        if 0.590 < x < 0.696 and any(abs(ang_diff(a, math.radians(d))) < 0.155 for d in SPLINTS):
            return IRON
        return L_SCAR
    if 0.771 < x < 0.837 and c.z > ARM_Z and abs(c.y - ARM_Y - 0.004) < 0.031:
        return L_SCAR
    for name, (pts, _r) in FINGERS.items():
        if name != "thumb" and (c - (pts[0] + Vector((-0.005, 0, 0.012)))).length < 0.0105:
            return L_SCAR
    return GLOVE


def arm_colour(p):
    x, a = p.x, arm_angle(p)
    f = on_finger(p)
    if f:
        name, _d, run, _q, _axis = f
        pts = FINGERS[name][0]
        j2 = (pts[1] - pts[0]).length
        j3 = j2 + (pts[2] - pts[1]).length
        length = j3 + (pts[3] - pts[2]).length
        top = smooth01((p.z - ARM_Z + 0.001) / 0.008) if name != "thumb" else 0.6
        joint = max(bump(run, j2, 0.008), bump(run, j3, 0.007) * 0.7, bump(run, 0.0, 0.008))
        tip = bump(run, length, 0.012)
        base = (0.82, 0.76, 0.71) if p.z > ARM_Z - 0.004 or name == "thumb" else (0.66, 0.60, 0.55)
        wear = clamp01((joint * top * 1.1 + tip * 0.8) * clamp01(0.75 + nz(p, 70.0, 4.0)))
        crease = 1.0 - 0.22 * max(bump(run, j2, 0.0016), bump(run, j3, 0.0016))
        return mul(lerp3(base, (1.0, 0.94, 0.84), wear), crease)
    if x < mail_edge(a):
        return mul((0.92, 0.90, 0.88), 1.0 - 0.45 * bump(x, mail_edge(a), 0.0025))
    if x < 0.5475:
        groove = 1.0 - 0.28 * (1.0 - smooth01(abs(math.sin(3.0 * a)) / 0.5))
        k = 1.0 - 0.34 * bump(x, mail_edge(a) + 0.006, 0.006) - 0.3 * bump(x, 0.546, 0.004)
        k *= 1.0 - 0.2 * (bump(x, 0.492, 0.004) + bump(x, 0.531, 0.004))
        return mul((0.97, 0.95, 0.92), groove * k)
    if x < 0.7125:
        ao = 1.0 - 0.35 * (bump(x, 0.5590, 0.0022) + bump(x, 0.7015, 0.0022))
        for s in STRAPS:
            ao -= 0.40 * (bump(x, s - 0.0108, 0.0024) + bump(x, s + 0.0108, 0.0024))
        rim = bump(x, 0.5515, 0.004) + bump(x, 0.7085, 0.004)
        top = smooth01((p.z - ARM_Z) / 0.035)
        wear = clamp01(rim * 0.9 + top * clamp01(0.35 + 1.4 * nz(p, 40.0, 9.0)) * 0.55)
        if buckle_at(x, a):
            return mul((0.95, 0.89, 0.76), ao)
        if 0.590 < x < 0.696 and any(abs(ang_diff(a, math.radians(d))) < 0.16 for d in SPLINTS):
            return mul((1.0, 0.98, 0.95), ao * (1.0 - 0.3 * max(bump(abs(ang_diff(a, math.radians(d))), 0.14, 0.03) for d in SPLINTS)))
        if any(abs(x - s) < 0.0098 for s in STRAPS):
            return mul((0.9, 0.84, 0.78), ao)
        lace = 1.0
        under = ang_diff(a, math.radians(270))
        if 0.583 < x < 0.665 and abs(under) < 0.42:
            tri = abs(((x - 0.583) / 0.022) % 1.0 - 0.5) * 2.0 - 0.5
            lace = 1.0 - 0.45 * bump(under * 0.040 - tri * 0.022, 0.0, 0.0024)
        return mul(lerp3((0.78, 0.70, 0.64), (1.0, 0.92, 0.80), wear), ao * lace)
    if x < 0.744:
        return mul((0.92, 0.86, 0.78), 1.0 - 0.3 * bump(x, 0.7235, 0.002) - 0.2 * bump(x, 0.746, 0.003))
    top = p.z - ARM_Z
    base = (0.90, 0.84, 0.78) if top > -0.004 else (0.70, 0.64, 0.58)
    if arm_material(p) == L_SCAR:
        base = (0.66, 0.56, 0.47)
    u = p.y - ARM_Y - 0.004
    rim = max(abs(x - 0.804) - 0.033, abs(u) - 0.031)
    if top > 0 and abs(rim - 0.0042) < 0.002 and math.sin((x + u) * TAU / 0.0085) > 0.3:
        return (1.0, 0.92, 0.72)
    wear = smooth01((x - 0.835) / 0.03) * clamp01(0.5 + 1.5 * nz(p, 55.0, 2.0))
    return mul(lerp3(base, (1.0, 0.95, 0.85), wear), 1.0 - 0.28 * bump(rim, 0.001, 0.002) * (1.0 if top > 0 else 0.0))


def arm_uv(c, pts):
    f = on_finger(c)
    if f:
        _name, _d, _run, q, axis = f
        e1 = (Vector((0, 0, -1)) - axis * axis.dot(Vector((0, 0, -1)))).normalized()
        e2 = axis.cross(e1)
        origin, r = q, FINGERS[_name][1]

        def angle(p):
            v = p - origin
            return math.atan2(v.dot(e2), v.dot(e1))
        ac = angle(c)
        return [((ac + ang_diff(angle(p), ac)) * r, (p - origin).dot(axis) + origin.dot(axis)) for p in pts]
    r = (interp(ARM_T, c.x)[0] + interp(ARM_T, c.x)[1]) / 2.0

    def angle(p):  # szew UV od spodu
        return math.atan2(-(p.y - ARM_Y), -(p.z - ARM_Z))
    ac = angle(c)
    return [((ac + ang_diff(angle(p), ac)) * r, p.x) for p in pts]


def arm_planes():
    planes = []
    for x in (0.447, 0.5475, 0.5607, 0.5802, 0.6662, 0.6858, 0.7125):
        planes.append((Vector((x, 0, 0)), Vector((1, 0, 0)), lambda c, x=x: abs(c.x - x) < 0.03))
    for d in SPLINTS:
        for off in (-0.155, 0.155):
            t = math.radians(d) + off
            planes.append((Vector((0, ARM_Y, ARM_Z)), Vector((0, -math.sin(t), math.cos(t))),
                           lambda c, t=t: 0.588 < c.x < 0.698 and abs(ang_diff(arm_angle(c), t)) < 0.3))
    top = lambda c: 0.755 < c.x < 0.855 and c.z > ARM_Z
    for x in (0.771, 0.837):
        planes.append((Vector((x, 0, 0)), Vector((1, 0, 0)), top))
    for y in (ARM_Y + 0.004 - 0.031, ARM_Y + 0.004 + 0.031):
        planes.append((Vector((0, y, 0)), Vector((0, 1, 0)), top))
    return planes


def mirror(obj, name):
    other = obj.copy()
    other.data = obj.data.copy()
    other.name = name
    bpy.context.scene.collection.objects.link(other)
    bm = bmesh.new()
    bm.from_mesh(other.data)
    for v in bm.verts:
        v.co.x = -v.co.x
    bmesh.ops.reverse_faces(bm, faces=bm.faces)
    bm.to_mesh(other.data)
    bm.free()
    for g in other.vertex_groups:
        if g.name.endswith(".L"):
            g.name = g.name[:-2] + ".R"
    return other


# =================================================================================================
# tułów, nogi
# =================================================================================================
TORSO_T = hb.torso_table(PRESET)
POUCHES = []  # (środek, półosie, kąt)
TREES = {}  # "spaulder" -> BVH źródła
SPAULDER = ((0.128, 0.218, 0.090, 0.084), (0.196, 0.268, 0.082, 0.074), (0.248, 0.322, 0.072, 0.062))


def torso_angle(p):
    return math.atan2(p.x, -(p.y - 0.012))


def v_open(p):
    return p.z > 1.33 and p.y < 0.01 and abs(p.x) < (p.z - 1.32) * 0.55 + 0.004


def v_dist(p):
    return abs(p.x) - ((p.z - 1.32) * 0.55 + 0.004)


def strap_dist(p):
    """Odległość od osi rzemienia na skos (przód i plecy, od lewego barku do prawego biodra)."""
    a = torso_angle(p)
    if p.y > 0.02:
        a = math.pi - a if a > 0 else -math.pi - a
    u = a * 0.17
    u0, z0, u1, z1 = 0.17, 1.47, -0.17, 1.04
    dx, dz = u1 - u0, z1 - z0
    L = math.hypot(dx, dz)
    return abs((u - u0) * dz - (p.z - z0) * dx) / L


def torso_relief(z, a, p):
    """Ubranie na tułowiu: brzeg kaftana, pas wcięty w tunikę, rzemień, szwy, fałdy, kolczy kołnierz."""
    d = 0.0
    front = math.cos(a) > 0
    if 1.057 < z < 1.468:
        if v_open(p):
            d -= 0.0045 + 0.0016 * math.sin(z * 520)
            d += 0.0026 * bump(math.sin((z + p.x * 1.0) * 224), 0.0, 0.25) * bump(p.x, 0.0, 0.028)  # sznurowanie
            d += 0.0026 * bump(math.sin((z - p.x * 1.0) * 224), 0.0, 0.25) * bump(p.x, 0.0, 0.028)
        elif front and z > 1.32:
            d += 0.0060 * bump(v_dist(p), 0.009, 0.006)
        sd = strap_dist(p)
        d += 0.0058 * band(sd, 0.0, 0.019, 0.004) - 0.0040 * bump(sd, 0.0235, 0.004)
        for deg in (34, -34, 150, -150, 180):  # szwy jako bruzdy
            da = ang_diff(a, math.radians(deg)) * 0.16
            if z < 1.32:
                d -= 0.0026 * bump(da, 0.0, 0.0035)
                d += 0.0016 * bump(abs(da), 0.007, 0.003) * max(0.0, math.sin(z * TAU / 0.017)) ** 2
        # fałdy kaftana nad pasem
        d += 0.0042 * math.sin(a * 13 + 2.2 * nz((z * 14, a, 3.0), 1.0)) * bump(z, 1.085, 0.026)
        d += 0.0032 * nz((p.x * 17, p.y * 17, z * 30), 1.0)
        # łata
        if front:
            u, w = p.x - 0.062, z - 1.155
            rim = max(abs(u) - 0.035, abs(w) - 0.040)
            d += 0.0022 * smooth01(-rim / 0.004 + 0.5) - 0.0012 * bump(rim, 0.001, 0.002)
    if 1.0 <= z <= 1.06:  # pas
        d += 0.0075 * band(z, 1.029, 0.026, 0.004)
    d -= 0.0052 * (bump(z, 0.996, 0.0045) + bump(z, 1.064, 0.0048))
    if front and abs(p.x) < 0.04:  # sprzączka wtopiona w pas
        ring = max(band(p.x, 0.0, 0.034, 0.003) * band(z, 1.029, 0.030, 0.003)
                   - band(p.x, 0.0, 0.020, 0.003) * band(z, 1.029, 0.016, 0.003), 0.0)
        d += 0.0062 * ring + 0.0038 * bump(z, 1.029, 0.004) * band(p.x, 0.008, 0.022, 0.003)
    if z > 1.462:  # kołnierz kolczy: grube fałdy
        d += 0.006 * band(z, 1.515, 0.042, 0.015) + 0.0028 * math.sin(z * 330 + 2 * math.sin(a * 2))
        d += 0.0035 * bump(z, 1.556, 0.005) - 0.003 * bump(z, 1.466, 0.004)
    return d


def torso_base(z, a):
    if z <= 1.475:
        v = hb.torso_point(TORSO_T, PRESET, z, a, 0.015)
    else:
        k = smooth01((z - 1.475) / 0.05)
        rows = ((1.475, 0.160, 0.092, 0.022), (1.50, 0.112, 0.086, 0.016), (1.53, 0.070, 0.070, 0.008),
                (1.555, 0.060, 0.062, 0.004), (1.568, 0.052, 0.054, 0.002))
        rx, ry, cy = interp(rows, z)
        grow = 0.015 * (1.0 - k)
        v = Vector(((rx + grow) * math.sin(a), cy - (ry + grow) * math.cos(a), z))
    return v


def skirt_radius(z, a, inner=False):
    """(promień x, promień y) pół przeszywanicy, kolczugi i klap kaftana jako jednej grubej formy."""
    k = clamp01((1.02 - z) / 0.33)
    rx, ry = 0.158 + 0.052 * k, 0.118 + 0.050 * k
    fold = 1.0 + 0.055 * k * math.sin(a * 11) + 0.035 * k * nz((a * 3, z * 9, 1.0), 1.0)
    fold += 0.030 * abs(math.sin(a * 15)) ** 0.5 * (1.0 if z < 0.80 else 0.0) - 0.02 * (1.0 if z < 0.80 else 0.0)
    step = 0.0
    if z > 0.80 + 0.012 * math.sin(a * 17):
        step += 0.008      # brzeg kolczugi
    if z > 0.905 + 0.006 * math.sin(a * 5) and flap(a):
        step += 0.009      # klapy kaftana
    grow = -0.016 if inner else step
    return (rx + grow) * fold, (ry + grow) * fold


def flap(a):
    d = math.degrees(a) % 360
    return 14 < d < 82 or 98 < d < 166 or 194 < d < 262 or 278 < d < 346


def build_body_sources():
    m = Mesh()
    zs = []
    z = 0.875
    while z < 1.5675:
        zs.append(z)
        z += 0.0035
    rings = []
    for z in zs:
        row = []
        for i in range(150):
            a = TAU * i / 150
            v = torso_base(z, a)
            n = Vector((math.sin(a), -math.cos(a), 0))
            v += n * (torso_relief(z, a, v) - (0.02 if z < 0.95 else 0.0))
            row.append(v)
        rings.append(row)
    lofted(m, rings)
    # Poły: dwie grube, zamknięte formy (rozcięcie z przodu i z tyłu).
    for a0, a1 in ((4.0, 176.0), (184.0, 356.0)):
        loops = []
        for i in range(61):
            a = math.radians(a0 + (a1 - a0) * i / 60)
            outer, inner = [], []
            for k in range(26):
                z = 1.035 - (1.035 - 0.69) * k / 25
                ragged = 0.010 * nz((a * 9, 0.4, 0.0), 1.0) * (k / 25) ** 4
                for dst, is_inner in ((outer, False), (inner, True)):
                    rx, ry = skirt_radius(z, a, is_inner)
                    s, c = math.sin(a), math.cos(a)
                    dst.append(Vector((rx * math.copysign(abs(s) ** 0.85, s), 0.012 - ry * math.copysign(abs(c) ** 0.85, c),
                                       z + ragged)))
            loops.append(outer + inner[::-1])
        lofted(m, loops)
    for s in (1, -1):
        rows = []
        for i in range(70):
            z = 0.38 + (0.975 - 0.38) * i / 69
            r = interp([(0.38, 0.060), (0.47, 0.054), (0.51, 0.058), (0.54, 0.053), (0.59, 0.059), (0.70, 0.071),
                        (0.83, 0.084), (0.93, 0.090), (0.975, 0.078)], z)[0]
            c = leg_center(s, z)
            row = []
            for j in range(48):
                a = TAU * j / 48
                k = r + 0.0045 * math.sin(z * 190 + 2.0 * math.sin(a + s)) * (bump(z, 0.49, 0.03) + bump(z, 0.90, 0.05))
                k += 0.003 * nz((z * 22, a, s * 2.0), 1.0)
                front = ang_diff(a, 0.0)
                pz = band(z, 0.538, 0.052, 0.004) * band(front * r, 0.0, 0.046, 0.005)
                k += 0.0055 * pz - 0.002 * bump(abs(z - 0.538), 0.056, 0.004) * band(front * r, 0.0, 0.05, 0.005)
                row.append(c + Vector((math.sin(a) * k, -math.cos(a) * k * 1.05, 0)))
            rows.append(row)
        lofted(m, rows)
        # But z cholewą, wywinięciem i wciętymi paskami, stopa w tej samej glinie.
        rows = []
        for i in range(110):
            z = 0.05 + (0.466 - 0.05) * i / 109
            r = interp([(0.05, 0.052), (0.14, 0.050), (0.22, 0.054), (0.33, 0.063), (0.43, 0.066), (0.466, 0.067)], z)[0]
            r += 0.008 * band(z, 0.445, 0.020, 0.004) - 0.0035 * bump(z, 0.421, 0.004)
            for zz in (0.17, 0.33):
                r += 0.0045 * band(z, zz, 0.015, 0.004) - 0.0032 * (bump(z, zz - 0.019, 0.004) + bump(z, zz + 0.019, 0.004))
            c = leg_center(s, z)
            row = []
            for j in range(48):
                a = TAU * j / 48
                k = r + 0.004 * math.sin(z * 260 + a * 2 + s) * bump(z, 0.115, 0.022) + 0.0025 * nz((z * 30, a, s * 3.0), 1.0)
                outer = ang_diff(a, s * math.pi / 2)
                for zz in (0.17, 0.33):
                    ring = max(band(z, zz, 0.019, 0.003) * band(outer * r, -s * 0.014, 0.017, 0.003)
                               - band(z, zz, 0.009, 0.003) * band(outer * r, -s * 0.014, 0.008, 0.003), 0.0)
                    k += 0.0055 * ring
                row.append(c + Vector((math.sin(a) * k, -math.cos(a) * k * 1.06, 0)))
            rows.append(row)
        lofted(m, rows)
        foot = []
        for y, rx, top in ((0.095, 0.028, 0.080), (0.078, 0.049, 0.108), (0.035, 0.056, 0.132), (-0.02, 0.055, 0.108),
                           (-0.08, 0.057, 0.084), (-0.14, 0.058, 0.068), (-0.19, 0.047, 0.056), (-0.215, 0.022, 0.040)):
            row = []
            for i in range(32):
                a = TAU * i / 32
                sn, cs = math.sin(a), math.cos(a)
                z = max(0.004, top / 2 + math.copysign(abs(cs) ** 0.65, cs) * top / 2)
                k = 1.0 - 0.07 * bump(z, 0.022, 0.005)
                row.append(Vector((s * 0.093 + math.copysign(abs(sn) ** 0.8, sn) * rx * k, y, z)))
            foot.append(row)
        lofted(m, foot)
    # Sakwy wtopione w biodro (miękkie bryły z klapą).
    POUCHES.clear()
    for deg, size, zc in ((-68.0, (0.095, 0.060, 0.11), 0.962), (-108.0, (0.062, 0.050, 0.082), 0.968)):
        a = math.radians(deg)
        rx, ry = skirt_radius(zc, a)
        c = Vector((math.sin(a) * (rx + 0.012), 0.012 - math.cos(a) * (ry + 0.012), zc))
        rot = Matrix.Rotation(a, 3, "Z")
        POUCHES.append((c, size, a))
        m.blob(c, size, fixed({"root": 1.0}), L_WORN, W, sides=28, rows=14, rot=rot, power=0.5)
        m.blob(c + Vector((math.sin(a), -math.cos(a), 0)) * 0.006 + Vector((0, 0, size[2] * 0.28)),
               (size[0] * 1.06, size[1] * 1.08, size[2] * 0.42), fixed({"root": 1.0}), L_DARK, W, sides=28, rows=10,
               rot=rot, power=0.5)
    # Naramiennik: trzy zachodzące płaty skóry wyrastające z barku.
    first_face = len(m.f)
    for x0, x1, r0, r1 in SPAULDER:
        loops = []
        for i in range(41):
            a = math.radians(-14 + 208 * i / 40)
            outer, inner = [], []
            for k in range(14):
                t = k / 13
                x = x0 + (x1 - x0) * t
                r = r0 + (r1 - r0) * t + 0.004 * math.sin(math.pi * t) + 0.0042 * bump(t, 0.93, 0.07) - 0.002 * bump(t, 0.80, 0.05)
                for rx in (20, 55, 90, 125, 160):
                    r += 0.0042 * bump(math.hypot(x - (x1 - 0.019), ang_diff(a, math.radians(rx)) * r0), 0.0, 0.0045)
                outer.append(arm_point(1, x, r, r, a))
                inner.append(arm_point(1, x, r - 0.016, r - 0.016, a))
            loops.append(outer + inner[::-1])
        lofted(m, loops)
    TREES["spaulder"] = BVHTree.FromPolygons(m.v, [f[0] for f in m.f[first_face:]])
    return m


def arm_point(s, x, ry, rz, a):
    return Vector((s * x, ARM_Y + math.cos(a) * ry, ARM_Z + math.sin(a) * rz))


def leg_center(s, z):
    y = 0.036 + (0.001 - 0.036) * smooth01((z - 0.104) / 0.43) if z < 0.53 else 0.0
    return Vector((s * (0.089 + 0.004 * smooth01((0.3 - z) / 0.3)), y, z))


def pouch_of(p):
    for i, (c, size, a) in enumerate(POUCHES):
        q = Matrix.Rotation(-a, 3, "Z") @ (p - c)
        if abs(q.x) < size[0] * 0.56 and abs(q.z) < size[2] * 0.56 and -size[1] * 0.25 < -q.y < size[1] * 0.75:
            return i + 1, q.z / size[2]
    return 0, 0.0


def is_spaulder(p):
    if p.x < 0.125 or p.x > 0.34 or p.z < 1.36:
        return False
    hit = TREES["spaulder"].find_nearest(p)
    return hit[0] is not None and hit[3] < 0.007


def body_zone(p):
    if pouch_of(p)[0]:
        return "pouch"
    if p.z < 0.468 and abs(p.x) < 0.2:
        return "boot"
    if is_spaulder(p):
        return "spaulder"
    if p.z < 1.0:
        k = clamp01((1.02 - p.z) / 0.33)
        e = math.hypot(p.x / (0.158 + 0.052 * k), (p.y - 0.012) / (0.118 + 0.050 * k))
        if p.z > 0.68 and e > 0.86:
            return "skirt"
        if p.z < 0.93:
            return "leg"
        return "skirt"
    return "torso"


def body_material(c):
    zone, a = body_zone(c), torso_angle(c)
    if zone == "pouch":
        return L_DARK if pouch_of(c)[1] > 0.08 else L_WORN
    if zone == "boot":
        return L_WORN if any(abs(c.z - z) < 0.017 for z in (0.17, 0.33)) else L_DARK
    if zone == "spaulder":
        return L_SCAR
    if zone == "leg":
        if 0.486 < c.z < 0.590 and c.y < -0.02 and abs(c.x - math.copysign(0.089, c.x)) < 0.048:
            return L_SCAR
        return WOOL
    if zone == "skirt":
        if c.z < 0.80 + 0.012 * math.sin(a * 17):
            return GAMB
        if c.z > 0.905 + 0.006 * math.sin(a * 5) and flap(a):
            return L_PATCH
        return MAIL
    front = math.cos(a) > 0
    if 1.0 <= c.z <= 1.060:
        if front and abs(c.x) < 0.036 and abs(c.z - 1.029) < 0.031 and (abs(c.x) > 0.018 or abs(c.z - 1.029) > 0.014):
            return BRASS
        return L_DARK
    if c.z > 1.466 or v_open(c) or (abs(c.x) > 0.158 and c.z > 1.352):
        return MAIL
    if strap_dist(c) < 0.0205:
        return L_DARK
    if front and c.z > 1.32 and 0.001 < v_dist(c) < 0.017:
        return L_DARK
    if front and abs(c.x - 0.062) < 0.035 and abs(c.z - 1.155) < 0.040:
        return L_WORN
    if c.z < 0.998:
        return MAIL
    return L_PATCH


def body_colour(p):
    zone, mat = body_zone(p), body_material(p)
    z = p.z
    if zone == "pouch":
        k = 1.0 - 0.45 * bump(pouch_of(p)[1], 0.07, 0.04)
        return mul((0.85, 0.74, 0.62) if mat == L_WORN else (0.9, 0.82, 0.74), k)
    if zone == "boot":
        k = 1.0 - 0.2 * bump(z, 0.14, 0.03) - 0.45 * bump(z, 0.421, 0.004)
        for zz in (0.17, 0.33):
            k -= 0.45 * (bump(z, zz - 0.019, 0.004) + bump(z, zz + 0.019, 0.004))
        if z < 0.022:
            return (0.35, 0.30, 0.26)
        return mul((0.62, 0.52, 0.44) if mat == L_WORN else (0.82, 0.73, 0.65), k)
    if zone == "spaulder":
        k = 1.0
        for x0, x1, _r0, _r1 in SPAULDER:
            k -= 0.4 * bump(p.x, x1 + 0.006, 0.006) - 0.18 * bump(p.x, x1 - 0.005, 0.005)
        return mul((0.76, 0.64, 0.54), k)
    if zone == "leg":
        k = 1.0 - 0.3 * bump(z, 0.47, 0.02) - 0.25 * smooth01((z - 0.88) / 0.08)
        return mul((0.72, 0.60, 0.50) if mat == L_SCAR else (0.95, 0.93, 0.9), k)
    if zone == "skirt":
        a = torso_angle(p)
        k = 1.0 - 0.35 * bump(z, 0.99, 0.04) - 0.3 * bump(z, 0.80 + 0.012 * math.sin(a * 17) - 0.008, 0.008)
        if flap(a):
            k -= 0.3 * bump(z, 0.897 + 0.006 * math.sin(a * 5), 0.008)
        if mat == GAMB:
            k *= 1.0 - 0.3 * (1.0 - smooth01(abs(math.sin(a * 15)) / 0.5))
        base = {GAMB: (0.86, 0.83, 0.78), MAIL: (0.82, 0.80, 0.78), L_PATCH: (0.72, 0.62, 0.54)}.get(mat, W)
        return mul(base, k)
    k = 1.0 - 0.5 * (bump(z, 0.996, 0.0045) + bump(z, 1.064, 0.005)) - 0.45 * bump(strap_dist(p), 0.0235, 0.004)
    k -= 0.16 * smooth01((abs(p.x) - 0.12) / 0.07) * (1.0 if z < 1.40 else 0.0)
    for deg in (34, -34, 150, -150, 180):
        if 1.06 < z < 1.32:
            da = ang_diff(torso_angle(p), math.radians(deg)) * 0.16
            k -= 0.3 * bump(da, 0.0, 0.004)
            if abs(abs(da) - 0.007) < 0.0028 and math.sin(z * TAU / 0.017) > 0.35 and mat == L_PATCH:
                return (1.0, 0.90, 0.70)
    if mat == BRASS:
        return (0.95, 0.9, 0.78)
    if mat == MAIL:
        return mul((0.84, 0.82, 0.80), k * (1.0 - 0.3 * bump(z, 1.466, 0.006)))
    if mat == L_DARK:
        return mul((0.92, 0.85, 0.77), k)
    return mul((0.80, 0.70, 0.62), k * (1.0 - 0.25 * bump(z, 1.075, 0.02)))


def body_weights(p):
    zone = body_zone(p)
    if zone == "pouch":
        return w_skirt(p)
    if zone == "boot" or zone == "leg":
        return w_leg(p)
    if zone == "spaulder":  # szeroko mieszane: płaty nie mogą się rozrywać na stawie barku
        k = smooth01((p.x - 0.15) / 0.15)
        return {"DEF-shoulder.L": 0.75 * (1 - k) + 0.1, "DEF-upper_arm.L": 0.15 + 0.75 * k}
    if zone == "skirt":
        return w_skirt(p)
    return w_torso(p)


def body_uv(c, pts):
    zone = body_zone(c)
    if zone == "spaulder":
        def angle(p):
            return math.atan2(-(p.y - ARM_Y), -(p.z - ARM_Z))
        ac = angle(c)
        return [((ac + ang_diff(angle(p), ac)) * 0.075, p.x) for p in pts]
    if zone in ("boot", "leg"):
        sx = math.copysign(0.091, c.x)
        r = 0.062

        def angle(p):
            return math.atan2(-(p.x - sx), p.y)
        ac = angle(c)
        return [((ac + ang_diff(angle(p), ac)) * r, 1.6 - p.z + p.y * (0.6 if c.z < 0.09 else 0.0)) for p in pts]
    r = 0.17

    def angle(p):  # szew na plecach
        return math.atan2(p.x, -(p.y - 0.012))
    ac = angle(c)
    return [((ac + ang_diff(angle(p), ac)) * r, 1.6 - p.z) for p in pts]


def body_planes():
    planes = []
    for z, lim in ((0.468, 0.02), (0.998, 0.025), (1.060, 0.025), (1.466, 0.025)):
        planes.append((Vector((0, 0, z)), Vector((0, 0, 1)), lambda c, z=z, lim=lim: abs(c.z - z) < lim))
    return planes


# =================================================================================================
# głowa
# =================================================================================================
def hairline(a):
    aa = abs(math.atan2(math.sin(a), math.cos(a)))
    return interp(((0.0, 1.772), (0.6, 1.766), (1.05, 1.730), (1.25, 1.692), (1.45, 1.718), (1.9, 1.660),
                   (2.4, 1.625), (3.15, 1.618)), aa)[0]


def head_angle(p):
    return math.atan2(p.x, -p.y)


def is_hair(p):
    a = head_angle(p)
    return p.z > hairline(a) + 0.006 * nz((a * 7, p.z * 40, 0.0), 1.0)


FL = hb.FL


def build_head_sources():
    m = Mesh()
    table = hb.head_table(PRESET)
    zs = []
    z = FL.HEAD_Z0
    while z < FL.HEAD_Z1:
        zs.append(z)
        z += 0.0024
    zs.append(FL.HEAD_Z1)
    rings = []
    for z in zs:
        rx, ry, cy = interp(table, z)
        row = []
        for i in range(120):
            a = TAU * i / 120
            s, c = math.sin(a), math.cos(a)
            v = Vector((rx * math.copysign(abs(s) ** 0.92, s), cy - ry * math.copysign(abs(c) ** 0.92, c), z))
            if c > 0.25:
                v.y -= 1.2 * hb.face_relief(PRESET, v.x, z) * smooth01((c - 0.25) / 0.35)
                # Płytsze oczodoły: otwarte oko ma być czytelne z odległości rozmowy.
                v.y -= 0.0034 * bump(abs(v.x), FL.EYE_X, 0.0135) * bump(z, FL.EYE_Z + 0.001, 0.0085)
            if is_hair(v):
                n = Vector((s, -c, max(0.0, z - 1.76) * 14)).normalized()
                v += n * (0.0048 + 0.0028 * nz((a * 11, z * 70, 2.0), 1.0))
            row.append(v)
        rings.append(row)
    # Kopuła czubka: bez niej ostatni pierścień zamykał się płaską płytą (jasna plama we włosach).
    top = rings[-1]
    mid = sum(top, Vector()) / len(top)
    for k, rise in ((0.80, 0.0030), (0.55, 0.0054), (0.28, 0.0068)):
        rings.append([Vector((mid.x + (v.x - mid.x) * k, mid.y + (v.y - mid.y) * k, v.z + rise)) for v in top])
    lofted(m, rings, SKIN)
    neck = []
    for z, r, cy in ((1.49, 0.056, 0.014), (1.53, 0.054, 0.008), (1.57, 0.052, 0.002), (1.605, 0.052, 0.0), (1.64, 0.044, 0.004)):
        neck.append([Vector((r * math.sin(TAU * j / 40), cy - r * 1.02 * math.cos(TAU * j / 40), z)) for j in range(40)])
    lofted(m, neck, SKIN)
    for s in (1.0, -1.0):
        rx = interp(table, 1.685)[0]
        base = Vector((s * (rx - 0.002), 0.010, 1.684))
        pts = [base + Vector((s * dx, dy, dz)) for dx, dy, dz in
               ((0.002, -0.010, -0.014), (0.006, -0.012, 0.006), (0.010, -0.004, 0.022), (0.012, 0.008, 0.022),
                (0.011, 0.014, 0.008), (0.007, 0.009, -0.012), (0.004, 0.000, -0.024))]
        m.tube(pts, [0.0052] * len(pts), fixed({"root": 1.0}), SKIN, W, sides=10, cap0=True, cap1=True)
        m.blob(base + Vector((s * 0.003, 0.001, 0.0)), (0.008, 0.018, 0.032), fixed({"root": 1.0}), SKIN, W, sides=12, rows=8)
    return m


def head_detail(p, n):
    d = 0.0
    if p.y < 0:
        ax = abs(p.x)
        d += 0.0006 * bump(p.z - FL.EYE_Z - 0.0064, 0.0, 0.0022) * bump(ax - FL.EYE_X, 0.0, 0.012)   # fałd powieki górnej
        d += 0.0004 * bump(p.z - FL.EYE_Z + 0.0054, 0.0, 0.0018) * bump(ax - FL.EYE_X, 0.0, 0.010)  # powieka dolna
        d -= 0.0009 * bump(p.z - 1.7385 - 0.002 * math.sin(ax * 90), 0.0, 0.0012) * bump(ax, 0.02, 0.028)  # zmarszczka
        d -= 0.0007 * bump(ax - (0.014 + (1.668 - p.z) * 0.55), 0.0, 0.0022) * band(p.z, 1.650, 0.014, 0.006)
    d += (0.0007 * nz((p.x * 900, p.y * 900, p.z * 220), 1.0) if is_hair(p) else 0.00008 * nz(p, 320.0, 1.0))
    return d


def head_colour(p):
    if is_hair(p):  # krótko przycięte pasma, miejscami siwe
        strand = noise.noise(Vector((p.x * 900, p.y * 900, p.z * 160)))
        base = lerp3((0.20, 0.17, 0.15), (0.46, 0.38, 0.31), 0.5 + strand * 1.1)
        return lerp3(base, (0.72, 0.72, 0.74), smooth01((noise.noise(p * 700.0) - 0.45) * 4))
    a = abs(head_angle(p))
    z = p.z
    ax = abs(p.x)
    col = (1.0, 0.97, 0.95)
    front = p.y < 0.0
    stub = smooth01((1.650 - z) / 0.02) * smooth01((1.9 - a) / 0.5) * smooth01((z - 1.572) / 0.008)
    col = lerp3(col, (0.62, 0.62, 0.64), stub * (0.55 + 0.45 * nz(p, 400.0)))
    if front:
        # Sam delikatny cień oczodołu — oczy i powieki maluje assets/textures/player/build_player_eyes.py.
        col = lerp3(col, (0.88, 0.82, 0.79), bump(ax, FL.EYE_X, 0.018) * bump(z, FL.EYE_Z, 0.012))
        brow = bump(z - FL.BROW_Z - 0.0015 * math.sin((ax - 0.01) * 80), 0.0, 0.0032) * band(ax, 0.031, 0.020, 0.006)
        col = lerp3(col, (0.30, 0.23, 0.19), brow * clamp01(0.85 + nz(p, 500.0, 3.0)))
        col = lerp3(col, (0.82, 0.57, 0.54), bump(ax, 0.0, 0.019) * bump(z, FL.MOUTH_Z, 0.0068))
        col = lerp3(col, (0.45, 0.30, 0.28), bump(ax, 0.0, 0.021) * bump(z, FL.MOUTH_Z, 0.0016))
        col = lerp3(col, (1.0, 0.83, 0.78), bump(ax, 0.0, 0.016) * bump(z, FL.NOSE_TIP_Z, 0.014))
        if p.x > 0:  # blizna przez lewy policzek
            line = abs((z - 1.668) - (p.x - 0.05) * 0.55)
            if 0.028 < p.x < 0.066:
                col = lerp3(col, (1.0, 0.72, 0.70), bump(line, 0.0, 0.0022))
    return mul(col, 1.0 - 0.18 * bump(z, 1.585, 0.02))


def head_weights(p):
    return blend(w_torso(p), {"DEF-head": 1.0}, smooth01((p.z - 1.565) / 0.035))


def head_uv(c, pts):
    def angle(p):  # szew z tyłu
        return math.atan2(p.x, -p.y)
    ac = angle(c)
    return [((ac + ang_diff(angle(p), ac)) * 0.085, 1.9 - p.z + max(0.0, p.z - 1.79) * p.y * 4) for p in pts]


# =================================================================================================
def load_rig():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=RIG_PATH)
    arm = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    for o in list(bpy.data.objects):
        if o != arm:
            bpy.data.objects.remove(o, do_unlink=True)
    if arm.animation_data:
        arm.animation_data_clear()
    for a in list(bpy.data.actions):
        bpy.data.actions.remove(a)
    for pb in arm.pose.bones:
        pb.location, pb.rotation_quaternion, pb.scale, pb.custom_shape = (0, 0, 0), (1, 0, 0, 0), (1, 1, 1), None
    bpy.context.view_layer.update()
    return arm, {b.name: (arm.matrix_world @ b.head_local, arm.matrix_world @ b.tail_local) for b in arm.data.bones}


def build(do_bake=True):
    arm, bones = load_rig()
    _mats.clear()
    arm_src = build_arm_sources(bones)
    parts = (("arms", arm_src, 0.0013, 3, arm_detail, TRIS["arm"], arm_planes(), arm_weights, arm_material, arm_colour, arm_uv, 2048, 0.03),
             ("body", build_body_sources(), 0.0035, 2, lambda p, n: 0.0006 * nz(p, 90.0, 2.0), TRIS["body"], body_planes(),
              body_weights, body_material, body_colour, body_uv, 2048, 0.06),
             ("head", build_head_sources(), 0.0016, 2, head_detail, TRIS["head"], [], head_weights,
              lambda c: SKIN, head_colour, head_uv, 1024, 0.025))
    objs = []
    for part, src, voxel, iters, detail, target, planes, wf, mf, cf, uf, size, ao in parts:
        high = clay(part, src, voxel, iters, detail)
        low = decimate(high, target, planes)
        finish(low, wf, mf, uf)
        paint(high, cf)
        unwrap_bake(low)
        if do_bake:
            bake(low, high, part, size, ao)
        bpy.data.objects.remove(high, do_unlink=True)
        low.name = part.capitalize()
        low.data.name = part.capitalize()
        if part == "arms":
            right = mirror(low, "ArmR")
            bpy.ops.object.select_all(action="DESELECT")
            low.select_set(True)
            right.select_set(True)
            bpy.context.view_layer.objects.active = low
            bpy.ops.object.join()
            low.name = low.data.name = "Arms"
        low.parent = arm
        low.modifiers.new("Armature", "ARMATURE").object = arm
        objs.append(low)
        print("TRIS %s %d" % (low.name, sum(len(p.vertices) - 2 for p in low.data.polygons)))
    return arm, objs


def pose_down(arm, angle=68):
    for s, sgn in (("L", 1.0), ("R", -1.0)):
        pb = arm.pose.bones["DEF-upper_arm." + s]
        head = pb.head.copy()
        rot = Matrix.Translation(head) @ Matrix.Rotation(sgn * math.radians(angle), 4, "Y") @ Matrix.Translation(-head)
        pb.matrix = rot @ pb.matrix
        bpy.context.view_layer.update()


def preview_paint(objs):
    for obj in objs:
        part = obj.name.lower()
        for slot in obj.material_slots:
            mat = slot.material.copy()
            slot.material = mat
            nt = mat.node_tree
            bsdf = nt.nodes["Principled BSDF"]
            src = bsdf.inputs["Base Color"].links[0].from_socket
            uv = nt.nodes.new("ShaderNodeUVMap")
            uv.uv_map = "Bake"
            tex = nt.nodes.new("ShaderNodeTexImage")
            tex.image = bpy.data.images.load(os.path.join(TEX, "player_%s_paint.png" % part), check_existing=True)
            nt.links.new(uv.outputs["UV"], tex.inputs["Vector"])
            mix = nt.nodes.new("ShaderNodeMix")
            mix.data_type, mix.blend_type = "RGBA", "MULTIPLY"
            mix.inputs["Factor"].default_value = 1.0
            nt.links.new(src, mix.inputs[6])
            nt.links.new(tex.outputs["Color"], mix.inputs[7])
            nt.links.new(mix.outputs[2], bsdf.inputs["Base Color"])
            first = next(n for n in nt.nodes if n.type == "UVMAP" and n != uv)
            first.uv_map = "UVMap"
            normal = next((n for n in nt.nodes if n.type == "NORMAL_MAP"), None)
            if normal:
                normal.uv_map = "UVMap"


def render(out_dir, do_bake):
    arm, _objs = build(do_bake)
    if do_bake:
        preview_paint(_objs)
    pose_down(arm)
    sc = bpy.context.scene
    cam = bpy.data.cameras.new("c")
    co = bpy.data.objects.new("c", cam)
    sc.collection.objects.link(co)
    sc.camera = co
    sc.render.engine = "BLENDER_EEVEE"
    if sc.world is None:
        sc.world = bpy.data.worlds.new("w")
    sc.world.use_nodes = True
    bg = sc.world.node_tree.nodes["Background"]
    bg.inputs["Color"].default_value = (0.22, 0.23, 0.26, 1)
    for name, energy, rot in (("key", 3.6, (50, 0, -35)), ("fill", 1.4, (65, 0, 60)), ("rim", 2.4, (55, 0, 170))):
        l = bpy.data.lights.new(name, "SUN")
        l.energy = energy
        lo = bpy.data.objects.new(name, l)
        lo.rotation_euler = [math.radians(a) for a in rot]
        sc.collection.objects.link(lo)
    sc.view_settings.view_transform = "Standard"

    def shot(name, target, dist, yaw, pitch=0.0, scale=None, res=(600, 900)):
        cam.type = "ORTHO" if scale else "PERSP"
        if scale:
            cam.ortho_scale = scale
        cam.lens = 70
        t = Vector(target)
        d = Vector((math.sin(math.radians(yaw)) * math.cos(math.radians(pitch)),
                    -math.cos(math.radians(yaw)) * math.cos(math.radians(pitch)), math.sin(math.radians(pitch))))
        co.location = t + d * dist
        co.rotation_euler = (-d).to_track_quat("-Z", "Y").to_euler()
        sc.render.resolution_x, sc.render.resolution_y = res
        sc.render.filepath = os.path.join(out_dir, name + ".png")
        bpy.ops.render.render(write_still=True)

    for name, yaw in (("front", 0), ("three", 35), ("back", 180)):
        shot(name, (0, 0, 0.93), 5, yaw, scale=1.95)
    shot("face", (0, -0.02, 1.68), 0.95, 22, 3, res=(700, 700))
    shot("hand", (0.36, 0.06, 0.92), 0.95, 62, 15, res=(700, 900))


def main():
    global PREVIEW
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    do_bake = "--no-bake" not in argv
    if "--render" in argv:
        PREVIEW = True
        render(argv[argv.index("--render") + 1], do_bake)
        return
    arm, _objs = build(do_bake)
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    tmp = OUT + ".tmp.glb"
    bpy.ops.export_scene.gltf(filepath=tmp, export_format="GLB", export_animations=False, export_skins=True,
                              export_yup=True, export_apply=False, export_vertex_color="ACTIVE",
                              export_all_influences=False, export_tangents=True)
    os.replace(tmp, OUT)


if __name__ == "__main__":
    main()
