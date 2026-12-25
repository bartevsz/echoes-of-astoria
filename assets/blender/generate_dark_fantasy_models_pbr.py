import math
import os
import bpy
import bmesh
from mathutils import Euler, Matrix, Vector

# Reużycie funkcji animacji FPP z bazowego generatora, aby character_rig_clips.glb zachował wszystkie 65 klipów.
import sys
sys.path.insert(0, "/home/bartevsz/echoes-of-astoria/assets/blender")
import generate_stage1a_assets as base_gen
from smooth_shading import smooth_object  # noqa: E402

PROJECT_DIR = "/home/bartevsz/echoes-of-astoria"
MODELS_DIR = os.path.join(PROJECT_DIR, "assets", "models")
TEX_DIR = os.path.join(PROJECT_DIR, "assets", "textures")
UAL1_PATH = os.path.join(MODELS_DIR, "AnimationLibrary_Godot_Standard.glb")

os.makedirs(MODELS_DIR, exist_ok=True)
os.makedirs(TEX_DIR, exist_ok=True)


def _hash2(x: int, y: int, seed: int = 17) -> float:
    n = (x * 374761393 + y * 668265263 + seed * 1442695041) & 0xFFFFFFFF
    n = (n ^ (n >> 13)) * 1274126177 & 0xFFFFFFFF
    return ((n ^ (n >> 16)) & 0xFFFF) / 65535.0


def _smooth_noise(u: float, v: float, freq: int, seed: int) -> float:
    gx = u * freq
    gy = v * freq
    x0 = int(math.floor(gx))
    y0 = int(math.floor(gy))
    fx = gx - x0
    fy = gy - y0
    fx = fx * fx * (3.0 - 2.0 * fx)
    fy = fy * fy * (3.0 - 2.0 * fy)
    v00 = _hash2(x0 % freq, y0 % freq, seed)
    v10 = _hash2((x0 + 1) % freq, y0 % freq, seed)
    v01 = _hash2(x0 % freq, (y0 + 1) % freq, seed)
    v11 = _hash2((x0 + 1) % freq, (y0 + 1) % freq, seed)
    nx0 = v00 * (1.0 - fx) + v10 * fx
    nx1 = v01 * (1.0 - fx) + v11 * fx
    return nx0 * (1.0 - fy) + nx1 * fy


def _fbm(u: float, v: float, base_freq: int, seed: int) -> float:
    return (
        0.55 * _smooth_noise(u, v, base_freq, seed)
        + 0.30 * _smooth_noise(u, v, base_freq * 2, seed + 31)
        + 0.15 * _smooth_noise(u, v, base_freq * 4, seed + 73)
    )


def _save_image_rgba(name: str, size: int, buf: list) -> str:
    path = os.path.join(TEX_DIR, name)
    img = bpy.data.images.new(name=name, width=size, height=size, alpha=False)
    img.pixels[:] = buf
    img.filepath_raw = path
    img.file_format = "PNG"
    img.save()
    return path


def generate_pbr_texture_set(prefix: str, pattern: str, base_rgb: tuple, rough_range: tuple, normal_strength: float) -> dict:
    """Generuje spójny zestaw tekstur PBR: Albedo, Tangent-Space Normal oraz Roughness (128x128 PNG)."""
    size = 128
    heights = [[0.0] * size for _ in range(size)]
    albedo = [1.0] * (size * size * 4)
    rough = [1.0] * (size * size * 4)

    for y in range(size):
        v = y / float(size)
        for x in range(size):
            u = x / float(size)
            n1 = _fbm(u, v, 8, 11)
            n2 = _fbm(u, v, 20, 59)

            if pattern == "steel":
                # Kuta stal z drobnym szlifem wzdłużnym i młotkowaniem
                grind = math.sin(v * math.tau * 28.0 + n2 * 1.6) * 0.18
                hammer = (n1 - 0.5) * 0.75
                h = 0.5 + hammer + grind
                tint = (n1 - 0.5) * 0.14 + grind * 0.10
            elif pattern == "black_iron":
                # Kute czernione żelazo z wżerami
                pits = -0.35 if n2 < 0.24 else 0.0
                h = 0.5 + (n1 - 0.5) * 0.8 + pits
                tint = (n1 - 0.5) * 0.10 + pits * 0.12
            elif pattern == "bronze":
                # Patynowany brąz / mosiądz z przetarciami
                patina = (n1 - 0.5) * 0.7 + (n2 - 0.5) * 0.3
                h = 0.5 + patina
                tint = patina * 0.18
            elif pattern == "leather":
                # Skóra z krzyżowym przeszyciem / oplotem rzemienia
                wrap_a = abs(math.sin((u + v * 2.0) * math.tau * 4.0))
                wrap_b = abs(math.sin((u - v * 2.0) * math.tau * 4.0))
                cord = max(wrap_a, wrap_b)
                h = 0.25 + cord * 0.55 + (n2 - 0.5) * 0.20
                tint = (cord - 0.5) * 0.12 + (n1 - 0.5) * 0.08
            elif pattern == "wood":
                # Ciemny jesion ze słojami wzdłuż drzewca
                grain_wave = math.sin((u * 14.0 + n1 * 2.2) * math.tau)
                fibers = math.sin(u * math.tau * 42.0 + n2 * 2.0) * 0.15
                h = 0.5 + grain_wave * 0.32 + fibers
                tint = grain_wave * 0.09 + (n1 - 0.5) * 0.07
            elif pattern == "chainmail":
                # Kolczuga: przeplatane pierścienie metalu
                rx = math.sin(u * math.tau * 18.0 + (0.5 if (y // 4) % 2 else 0.0) * math.pi)
                ry = math.sin(v * math.tau * 18.0)
                ring = max(0.0, 1.0 - abs(rx * ry - 0.35) * 2.2)
                h = 0.2 + ring * 0.75
                tint = (ring - 0.45) * 0.22
            else:
                # Gruba tkanina / pikowany przeszywanicowy gambeson
                quilt = abs(math.sin((u + v) * math.tau * 6.0)) * abs(math.sin((u - v) * math.tau * 6.0))
                weave = (math.sin(u * math.tau * 40.0) + math.sin(v * math.tau * 40.0)) * 0.06
                h = 0.3 + quilt * 0.55 + weave
                tint = (quilt - 0.4) * 0.12 + (n1 - 0.5) * 0.08

            heights[y][x] = h
            idx = (y * size + x) * 4
            albedo[idx + 0] = max(0.0, min(1.0, base_rgb[0] + tint))
            albedo[idx + 1] = max(0.0, min(1.0, base_rgb[1] + tint * 0.92))
            albedo[idx + 2] = max(0.0, min(1.0, base_rgb[2] + tint * 0.85))
            albedo[idx + 3] = 1.0

            r_t = max(0.0, min(1.0, 1.0 - (h - 0.15) * 0.85))
            r_val = rough_range[0] + (rough_range[1] - rough_range[0]) * r_t
            rough[idx + 0] = r_val
            rough[idx + 1] = r_val
            rough[idx + 2] = r_val
            rough[idx + 3] = 1.0

    normal = [1.0] * (size * size * 4)
    for y in range(size):
        ym = (y - 1) % size
        yp = (y + 1) % size
        for x in range(size):
            xm = (x - 1) % size
            xp = (x + 1) % size
            dh_dx = (heights[y][xp] - heights[y][xm]) * normal_strength
            dh_dy = (heights[yp][x] - heights[ym][x]) * normal_strength
            nx, ny, nz = -dh_dx, -dh_dy, 1.0
            inv_len = 1.0 / math.sqrt(nx * nx + ny * ny + nz * nz)
            idx = (y * size + x) * 4
            normal[idx + 0] = (nx * inv_len) * 0.5 + 0.5
            normal[idx + 1] = (ny * inv_len) * 0.5 + 0.5
            normal[idx + 2] = (nz * inv_len) * 0.5 + 0.5
            normal[idx + 3] = 1.0

    return {
        "albedo": _save_image_rgba(f"{prefix}_albedo.png", size, albedo),
        "normal": _save_image_rgba(f"{prefix}_normal.png", size, normal),
        "roughness": _save_image_rgba(f"{prefix}_roughness.png", size, rough),
    }


def make_full_pbr_material(name: str, tex_set: dict, metallic: float):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nodes = mat.node_tree.nodes
    links = mat.node_tree.links
    bsdf = nodes.get("Principled BSDF")
    bsdf.inputs["Metallic"].default_value = metallic

    tex_alb = nodes.new("ShaderNodeTexImage")
    tex_alb.image = bpy.data.images.load(tex_set["albedo"], check_existing=True)
    links.new(tex_alb.outputs["Color"], bsdf.inputs["Base Color"])

    tex_rgh = nodes.new("ShaderNodeTexImage")
    tex_rgh.image = bpy.data.images.load(tex_set["roughness"], check_existing=True)
    tex_rgh.image.colorspace_settings.name = "Non-Color"
    links.new(tex_rgh.outputs["Color"], bsdf.inputs["Roughness"])

    tex_nrm = nodes.new("ShaderNodeTexImage")
    tex_nrm.image = bpy.data.images.load(tex_set["normal"], check_existing=True)
    tex_nrm.image.colorspace_settings.name = "Non-Color"
    nrm_map = nodes.new("ShaderNodeNormalMap")
    nrm_map.inputs["Strength"].default_value = 1.0
    links.new(tex_nrm.outputs["Color"], nrm_map.inputs["Color"])
    links.new(nrm_map.outputs["Normal"], bsdf.inputs["Normal"])
    return mat


def _finalize_mesh_object(name: str, bm: bmesh.types.BMesh, mat, parent=None, uv_scale: float = 3.0):
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    uv_layer = bm.loops.layers.uv.verify()
    for f in bm.faces:
        n = f.normal
        ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
        for loop in f.loops:
            co = loop.vert.co
            if ax >= ay and ax >= az:
                loop[uv_layer].uv = (co.y * uv_scale, co.z * uv_scale)
            elif ay >= ax and ay >= az:
                loop[uv_layer].uv = (co.x * uv_scale, co.z * uv_scale)
            else:
                loop[uv_layer].uv = (co.x * uv_scale, co.y * uv_scale)

    mesh = bpy.data.meshes.new(name + "_mesh")
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(mat)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    if parent is not None:
        obj.parent = parent
    return obj


def add_lofted_profile(name: str, sections: list, mat, parent=None, cap_ends: bool = True, uv_scale: float = 3.5):
    """Buduje wieloboczną bryłę low-poly przez łączenie kolejnych przekrojów [(z, [(x, y), ...]), ...]."""
    bm = bmesh.new()
    rings = []
    for z_val, pts in sections:
        ring = [bm.verts.new((px, py, z_val)) for (px, py) in pts]
        rings.append(ring)

    n_pts = len(rings[0])
    for r_idx in range(len(rings) - 1):
        r0 = rings[r_idx]
        r1 = rings[r_idx + 1]
        for i in range(n_pts):
            j = (i + 1) % n_pts
            bm.faces.new((r0[i], r0[j], r1[j], r1[i]))

    if cap_ends and n_pts >= 3:
        bm.faces.new(tuple(reversed(rings[0])))
        bm.faces.new(tuple(rings[-1]))

    return _finalize_mesh_object(name, bm, mat, parent, uv_scale)


def octagon_ring(rx: float, ry: float, cx: float = 0.0, cy: float = 0.0) -> list:
    pts = []
    for i in range(8):
        ang = i * (math.tau / 8.0) + (math.pi / 8.0)
        pts.append((cx + math.cos(ang) * rx, cy + math.sin(ang) * ry))
    return pts


def hex_blade_ring(half_width_y: float, half_thick_x: float, fuller_depth_x: float = 0.003) -> list:
    """Przekrój głowni ze zbroczem (fuller) pośrodku i ostrymi krawędziami tnącymi w +Y / -Y."""
    fw = half_width_y * 0.42
    ft = max(0.002, half_thick_x - fuller_depth_x)
    return [
        (0.0, half_width_y),            # przednia krawędź tnąca (+Y -> Godot -Z)
        (half_thick_x, fw),             # grzbiet szlifu
        (ft, 0.0),                      # wklęsłe zbrocze prawe
        (half_thick_x, -fw),            # grzbiet szlifu tylny
        (0.0, -half_width_y),           # tylna krawędź tnąca (-Y -> Godot +Z)
        (-half_thick_x, -fw),
        (-ft, 0.0),                     # wklęsłe zbrocze lewe
        (-half_thick_x, fw),
    ]


def add_swept_crossguard(name: str, z_center: float, half_span_y: float, thick_x: float, height_z: float, drop_z: float, mat, parent):
    """Profilowany jelec krzyżowy z rozszerzonymi końcówkami i centralnym blokiem."""
    bm = bmesh.new()
    # Tworzymy symetryczne ramiona wzdłuż osi Y (-half_span_y .. +half_span_y)
    y_steps = [-half_span_y, -half_span_y * 0.65, -0.025, 0.0, 0.025, half_span_y * 0.65, half_span_y]
    profiles = [
        (1.35, 1.35, -drop_z),
        (0.85, 0.80, -drop_z * 0.25),
        (1.25, 1.30, 0.0),
        (1.45, 1.55, 0.004),
        (1.25, 1.30, 0.0),
        (0.85, 0.80, -drop_z * 0.25),
        (1.35, 1.35, -drop_z),
    ]
    rings = []
    for y_pos, (sx, sz, dz) in zip(y_steps, profiles):
        hx = thick_x * 0.5 * sx
        hz = height_z * 0.5 * sz
        cz = z_center + dz
        ring = [
            bm.verts.new((-hx, y_pos, cz - hz)),
            bm.verts.new(( hx, y_pos, cz - hz)),
            bm.verts.new(( hx, y_pos, cz + hz)),
            bm.verts.new((-hx, y_pos, cz + hz)),
        ]
        rings.append(ring)
    for r_idx in range(len(rings) - 1):
        r0, r1 = rings[r_idx], rings[r_idx + 1]
        for i in range(4):
            j = (i + 1) % 4
            bm.faces.new((r0[i], r1[i], r1[j], r0[j]))
    bm.faces.new((rings[0][0], rings[0][1], rings[0][2], rings[0][3]))
    bm.faces.new((rings[-1][3], rings[-1][2], rings[-1][1], rings[-1][0]))
    return _finalize_mesh_object(name, bm, mat, parent, uv_scale=4.0)


def add_bearded_greataxe_head(name: str, mat_edge, mat_body, parent):
    """Bogate low-poly ostrze topora dwuręcznego: brodate półksiężycowe ostrze w +Y (Godot -Z!) + obuch z tyłu."""
    # 1) Korpus osady i tylny obuch/kolec (-Y)
    add_lofted_profile(
        name + "_SocketAndPoll",
        [
            (0.71, octagon_ring(0.025, 0.036, 0.0, -0.005)),
            (0.77, octagon_ring(0.028, 0.055, 0.0, -0.025)),
            (0.83, octagon_ring(0.028, 0.062, 0.0, -0.035)),
            (0.89, octagon_ring(0.024, 0.042, 0.0, -0.010)),
        ],
        mat_body,
        parent,
    )
    # Tylny kolec obucha (-Y -> Godot +Z)
    add_lofted_profile(
        name + "_RearSpike",
        [
            (0.81, [(-0.014, -0.05, ), (0.014, -0.05)] if False else octagon_ring(0.016, 0.018, 0.0, -0.055)),
            (0.825, octagon_ring(0.010, 0.012, 0.0, -0.105)),
            (0.830, octagon_ring(0.003, 0.003, 0.0, -0.145)),
        ],
        mat_body,
        parent,
    )

    # 2) Szerokie brodate ostrze skierowane ściśle do przodu (+Y -> Godot -Z!)
    bm = bmesh.new()
    # Szyjka od obsady do łuku ostrza (górne i dolne ramię tworzące mroczne wycięcie pośrodku)
    z_levels = [0.64, 0.70, 0.77, 0.84, 0.91, 0.96]
    y_back =   [0.11, 0.09, 0.05, 0.05, 0.08, 0.12]
    y_bevel =  [0.16, 0.18, 0.19, 0.19, 0.18, 0.17]
    y_edge =   [0.21, 0.235, 0.250, 0.248, 0.232, 0.205]
    thick =    [0.009, 0.012, 0.015, 0.015, 0.012, 0.008]

    rings = []
    for zl, yb, ybv, ye, th in zip(z_levels, y_back, y_bevel, y_edge, thick):
        ring = [
            bm.verts.new((0.0, ye, zl)),             # ostra krawędź przednia (+Y)
            bm.verts.new((th * 0.65, ybv, zl)),      # szlif prawy
            bm.verts.new((th, yb, zl)),              # grzbiet prawy
            bm.verts.new((-th, yb, zl)),             # grzbiet lewy
            bm.verts.new((-th * 0.65, ybv, zl)),     # szlif lewy
        ]
        rings.append(ring)

    for r_idx in range(len(rings) - 1):
        r0, r1 = rings[r_idx], rings[r_idx + 1]
        for i in range(5):
            j = (i + 1) % 5
            bm.faces.new((r0[i], r0[j], r1[j], r1[i]))
    bm.faces.new(tuple(reversed(rings[0])))
    bm.faces.new(tuple(rings[-1]))
    return _finalize_mesh_object(name + "_Edge", bm, mat_edge, parent, uv_scale=3.2)


def add_marker(name: str, loc_xyz: tuple, parent):
    empty = bpy.data.objects.new(name, None)
    empty.empty_display_size = 0.04
    empty.location = loc_xyz
    bpy.context.collection.objects.link(empty)
    empty.parent = parent
    return empty


def export_glb(filepath: str, with_anims: bool = False):
    kwargs = dict(
        filepath=filepath,
        export_format="GLB",
        export_yup=True,
        export_apply=not with_anims,
    )
    if with_anims:
        kwargs["export_animations"] = True
        kwargs["export_animation_mode"] = "NLA_TRACKS"
    bpy.ops.export_scene.gltf(**kwargs)


def build_detailed_weapons(tex_sets: dict):
    # --- 1. SZTYLET (dagger.glb) ---
    bpy.ops.wm.read_factory_settings(use_empty=True)
    m_steel = make_full_pbr_material("ForgedSteel", tex_sets["steel"], 0.88)
    m_iron = make_full_pbr_material("BlackIron", tex_sets["black_iron"], 0.84)
    m_bronze = make_full_pbr_material("TarnishedBronze", tex_sets["bronze"], 0.82)
    m_leather = make_full_pbr_material("StitchedLeather", tex_sets["leather"], 0.04)

    root = bpy.data.objects.new("DaggerRoot", None)
    bpy.context.collection.objects.link(root)

    # Fasetowana głowica z brązu
    add_lofted_profile("Pommel", [
        (-0.095, octagon_ring(0.008, 0.009)),
        (-0.080, octagon_ring(0.017, 0.020)),
        (-0.064, octagon_ring(0.013, 0.015)),
    ], m_bronze, root)
    # Profilowana skórzana rękojeść z karbami
    add_lofted_profile("Grip", [
        (-0.064, octagon_ring(0.011, 0.014)),
        (-0.030, octagon_ring(0.013, 0.016)),
        ( 0.000, octagon_ring(0.014, 0.017)),
        ( 0.030, octagon_ring(0.013, 0.016)),
        ( 0.056, octagon_ring(0.012, 0.015)),
    ], m_leather, root)
    for rz in [-0.032, 0.0, 0.032]:
        add_lofted_profile(f"GripRing_{rz:.2f}", [
            (rz - 0.003, octagon_ring(0.0145, 0.0178)),
            (rz + 0.003, octagon_ring(0.0145, 0.0178)),
        ], m_bronze, root)
    # Wygięty jelec sztyletu
    add_swept_crossguard("Crossguard", 0.063, 0.068, 0.020, 0.016, -0.012, m_bronze, root)
    # Głownia ze zbroczem i ostrym sztychem
    add_lofted_profile("Blade", [
        (0.068, hex_blade_ring(0.023, 0.007, 0.0025)),
        (0.160, hex_blade_ring(0.021, 0.0065, 0.0025)),
        (0.265, hex_blade_ring(0.015, 0.005, 0.0015)),
        (0.320, hex_blade_ring(0.006, 0.0025, 0.0005)),
        (0.340, octagon_ring(0.0008, 0.0008)),
    ], m_steel, root)
    add_marker("GripRight", (0.0, 0.0, 0.0), root)
    add_marker("BladeBase", (0.0, 0.0, 0.070), root)
    add_marker("BladeTip", (0.0, 0.0, 0.340), root)
    export_glb(os.path.join(MODELS_DIR, "dagger.glb"))

    # --- 2. MIECZ 1H (sword_1h.glb) ---
    bpy.ops.wm.read_factory_settings(use_empty=True)
    m_steel = make_full_pbr_material("ForgedSteel", tex_sets["steel"], 0.90)
    m_iron = make_full_pbr_material("BlackIron", tex_sets["black_iron"], 0.85)
    m_bronze = make_full_pbr_material("TarnishedBronze", tex_sets["bronze"], 0.82)
    m_leather = make_full_pbr_material("StitchedLeather", tex_sets["leather"], 0.04)

    root = bpy.data.objects.new("Sword1HRoot", None)
    bpy.context.collection.objects.link(root)

    # Głowica dyskowa (wheel pommel) z medalionem z brązu
    add_lofted_profile("PommelWheel", [
        (-0.132, octagon_ring(0.010, 0.012)),
        (-0.118, octagon_ring(0.019, 0.026)),
        (-0.098, octagon_ring(0.020, 0.028)),
        (-0.084, octagon_ring(0.014, 0.018)),
    ], m_iron, root)
    add_lofted_profile("PommelBoss", [
        (-0.116, octagon_ring(0.023, 0.016)),
        (-0.100, octagon_ring(0.023, 0.016)),
    ], m_bronze, root)
    add_lofted_profile("Grip", [
        (-0.084, octagon_ring(0.013, 0.017)),
        (-0.020, octagon_ring(0.015, 0.020)),
        ( 0.000, octagon_ring(0.016, 0.021)),
        ( 0.035, octagon_ring(0.015, 0.019)),
        ( 0.072, octagon_ring(0.014, 0.018)),
    ], m_leather, root)
    add_swept_crossguard("Crossguard", 0.082, 0.125, 0.024, 0.022, 0.014, m_iron, root)
    add_lofted_profile("GuardEscutcheon", [
        (0.072, octagon_ring(0.017, 0.024)),
        (0.102, octagon_ring(0.012, 0.018)),
    ], m_bronze, root)
    add_lofted_profile("Blade", [
        (0.090, hex_blade_ring(0.031, 0.0085, 0.0035)),
        (0.340, hex_blade_ring(0.028, 0.0078, 0.0032)),
        (0.620, hex_blade_ring(0.023, 0.0065, 0.0020)),
        (0.785, hex_blade_ring(0.012, 0.0040, 0.0005)),
        (0.855, octagon_ring(0.001, 0.001)),
    ], m_steel, root)
    add_marker("GripRight", (0.0, 0.0, 0.0), root)
    add_marker("BladeBase", (0.0, 0.0, 0.092), root)
    add_marker("BladeTip", (0.0, 0.0, 0.855), root)
    export_glb(os.path.join(MODELS_DIR, "sword_1h.glb"))

    # --- 3. MIECZ 2H (sword_2h.glb — Zweihänder z hakami parującymi i dwoma punktami chwytu) ---
    bpy.ops.wm.read_factory_settings(use_empty=True)
    m_steel = make_full_pbr_material("ForgedSteel", tex_sets["steel"], 0.90)
    m_iron = make_full_pbr_material("BlackIron", tex_sets["black_iron"], 0.86)
    m_bronze = make_full_pbr_material("TarnishedBronze", tex_sets["bronze"], 0.82)
    m_leather = make_full_pbr_material("StitchedLeather", tex_sets["leather"], 0.04)

    root = bpy.data.objects.new("Sword2HRoot", None)
    bpy.context.collection.objects.link(root)

    add_lofted_profile("Pommel", [
        (-0.290, octagon_ring(0.010, 0.010)),
        (-0.268, octagon_ring(0.023, 0.027)),
        (-0.244, octagon_ring(0.024, 0.028)),
        (-0.225, octagon_ring(0.016, 0.019)),
    ], m_bronze, root)
    add_lofted_profile("HiltTwoHand", [
        (-0.225, octagon_ring(0.015, 0.019)),
        (-0.170, octagon_ring(0.016, 0.021)),
        (-0.090, octagon_ring(0.019, 0.024)),
        ( 0.000, octagon_ring(0.017, 0.022)),
        ( 0.095, octagon_ring(0.016, 0.021)),
    ], m_leather, root)
    add_lofted_profile("HiltWaistRing", [
        (-0.096, octagon_ring(0.021, 0.026)),
        (-0.084, octagon_ring(0.021, 0.026)),
    ], m_bronze, root)
    add_swept_crossguard("GreatCrossguard", 0.108, 0.190, 0.030, 0.026, -0.022, m_iron, root)
    # Boczny pierścień jelca (anneau)
    add_lofted_profile("SideGuardRing", [
        (0.098, octagon_ring(0.048, 0.036)),
        (0.116, octagon_ring(0.048, 0.036)),
    ], m_bronze, root)
    # Skórzane ricasso + haki parujące (Parierhaken)
    add_lofted_profile("Ricasso", [
        (0.118, octagon_ring(0.013, 0.030)),
        (0.235, octagon_ring(0.013, 0.029)),
    ], m_leather, root)
    add_swept_crossguard("ParryingHooks", 0.242, 0.072, 0.018, 0.016, -0.015, m_iron, root)
    add_lofted_profile("GreatBlade", [
        (0.245, hex_blade_ring(0.038, 0.010, 0.004)),
        (0.580, hex_blade_ring(0.035, 0.009, 0.0038)),
        (0.950, hex_blade_ring(0.029, 0.0075, 0.0025)),
        (1.185, hex_blade_ring(0.015, 0.0045, 0.0008)),
        (1.270, octagon_ring(0.0012, 0.0012)),
    ], m_steel, root)
    add_marker("GripRight", (0.0, 0.0, 0.0), root)
    add_marker("GripLeft", (0.0, 0.0, -0.170), root)
    add_marker("BladeBase", (0.0, 0.0, 0.125), root)
    add_marker("BladeTip", (0.0, 0.0, 1.270), root)
    export_glb(os.path.join(MODELS_DIR, "sword_2h.glb"))

    # --- 4. TOPÓR 2H (axe.glb — ostrze ściśle do przodu -Z w Godot, dwa punkty chwytu) ---
    bpy.ops.wm.read_factory_settings(use_empty=True)
    m_steel = make_full_pbr_material("ForgedSteel", tex_sets["steel"], 0.90)
    m_iron = make_full_pbr_material("BlackIron", tex_sets["black_iron"], 0.85)
    m_bronze = make_full_pbr_material("TarnishedBronze", tex_sets["bronze"], 0.82)
    m_wood = make_full_pbr_material("DarkAshWood", tex_sets["wood"], 0.02)
    m_leather = make_full_pbr_material("StitchedLeather", tex_sets["leather"], 0.04)

    root = bpy.data.objects.new("AxeRoot", None)
    bpy.context.collection.objects.link(root)

    # Okucie dolne drzewca
    add_lofted_profile("ButtSpike", [
        (-0.325, octagon_ring(0.004, 0.004)),
        (-0.295, octagon_ring(0.021, 0.025)),
        (-0.268, octagon_ring(0.019, 0.023)),
    ], m_iron, root)
    # Jesionowe stylisko o przekroju ośmiokątnym
    add_lofted_profile("AshHaft", [
        (-0.270, octagon_ring(0.017, 0.021)),
        ( 0.000, octagon_ring(0.018, 0.023)),
        ( 0.380, octagon_ring(0.017, 0.022)),
        ( 0.720, octagon_ring(0.020, 0.026)),
        ( 0.920, octagon_ring(0.018, 0.023)),
    ], m_wood, root)
    # Dwa skórzane oploty chwytu (prawa i lewa dłoń) + pierścienie z brązu
    for gz in [0.0, -0.210]:
        add_lofted_profile(f"LeatherWrap_{gz:.2f}", [
            (gz - 0.075, octagon_ring(0.0195, 0.0245)),
            (gz + 0.075, octagon_ring(0.0195, 0.0245)),
        ], m_leather, root)
        for rz in [gz - 0.076, gz + 0.076]:
            add_lofted_profile(f"BronzeBand_{rz:.3f}", [
                (rz - 0.005, octagon_ring(0.021, 0.026)),
                (rz + 0.005, octagon_ring(0.021, 0.026)),
            ], m_bronze, root)
    # Wąsy wzmacniające szyjkę pod żeleźcem (langets)
    add_lofted_profile("NeckLangets", [
        (0.540, octagon_ring(0.021, 0.012)),
        (0.720, octagon_ring(0.023, 0.015)),
    ], m_iron, root)
    add_lofted_profile("TopCap", [
        (0.895, octagon_ring(0.022, 0.027)),
        (0.935, octagon_ring(0.012, 0.015)),
    ], m_bronze, root)
    add_bearded_greataxe_head("BeardedHead", m_steel, m_iron, root)

    add_marker("GripRight", (0.0, 0.0, 0.0), root)
    add_marker("GripLeft", (0.0, 0.0, -0.210), root)
    add_marker("BladeBase", (0.0, 0.140, 0.680), root)
    add_marker("BladeTip", (0.0, 0.245, 0.930), root)
    export_glb(os.path.join(MODELS_DIR, "axe.glb"))


def attach_weighted_armor_piece(arm, name: str, bone_name: str, sections: list, axis: str, mat):
    """Buduje element pancerza w pozycji T-pose, podpina pod Armature Rig i przypisuje wagę 1.0 do kości DEF-*."""
    bm = bmesh.new()
    rings = []
    for pos_along, pts in sections:
        ring = []
        for a, b in pts:
            if axis == "Z":
                ring.append(bm.verts.new((a, b, pos_along)))
            elif axis == "X":
                ring.append(bm.verts.new((pos_along, a, b)))
            else:
                ring.append(bm.verts.new((a, pos_along, b)))
        rings.append(ring)

    n_pts = len(rings[0])
    for r_idx in range(len(rings) - 1):
        r0, r1 = rings[r_idx], rings[r_idx + 1]
        for i in range(n_pts):
            j = (i + 1) % n_pts
            bm.faces.new((r0[i], r0[j], r1[j], r1[i]))
    if n_pts >= 3:
        bm.faces.new(tuple(reversed(rings[0])))
        bm.faces.new(tuple(rings[-1]))

    obj = _finalize_mesh_object(name, bm, mat, parent=arm, uv_scale=2.8)
    smooth_object(obj, bevel=0.006)  # przed wagami: fazka dodaje wierzchołki
    vg = obj.vertex_groups.new(name=bone_name)
    vg.add(list(range(len(obj.data.vertices))), 1.0, "REPLACE")
    mod = obj.modifiers.new(name="Armature", type="ARMATURE")
    mod.object = arm
    return obj


def _replace_mannequin_materials(mat_main, mat_joints):
    for obj in list(bpy.data.objects):
        if obj.type == "MESH" and obj.name == "Icosphere":
            bpy.data.objects.remove(obj, do_unlink=True)
    mannequin = bpy.data.objects.get("Mannequin")
    if mannequin is not None and mannequin.type == "MESH":
        if len(mannequin.data.materials) >= 1:
            mannequin.data.materials[0] = mat_main
        if len(mannequin.data.materials) >= 2:
            mannequin.data.materials[1] = mat_joints


def upgrade_fpp_character_rig(tex_sets: dict):
    """Przebudowuje character_rig_clips.glb z wszystkimi 65 klipami oraz materiałami PBR skórzano-kolczych karwaszy FPP."""
    base_gen.build_extended_character_clips()
    # Scena Blendera ma teraz załadowany i rozszerzony Rig z 65 ścieżkami NLA — dodajmy materiały PBR i karwasze FPP!
    arm = [o for o in bpy.data.objects if o.type == "ARMATURE"][0]
    bpy.context.scene.frame_set(0)
    arm.animation_data.action = None
    for pb in arm.pose.bones:
        pb.location = Vector((0.0, 0.0, 0.0))
        pb.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        pb.scale = Vector((1.0, 1.0, 1.0))

    m_leather = make_full_pbr_material("FPPStitchedLeather", tex_sets["leather"], 0.04)
    m_mail = make_full_pbr_material("FPPChainmail", tex_sets["chainmail"], 0.78)
    m_bronze = make_full_pbr_material("FPPBronzeTrim", tex_sets["bronze"], 0.82)
    _replace_mannequin_materials(m_leather, m_mail)

    for side, sgn in [("L", 1.0), ("R", -1.0)]:
        va = sorted([sgn * 0.49, sgn * 0.72])
        attach_weighted_armor_piece(arm, f"FPPBracer_{side}", f"DEF-forearm.{side}", [
            (va[0], octagon_ring(0.060, 0.060, 0.066, 1.441)),
            (va[1], octagon_ring(0.052, 0.052, 0.066, 1.441)),
        ], "X", m_leather)
        ca = sorted([sgn * 0.705, sgn * 0.725])
        attach_weighted_armor_piece(arm, f"FPPBracerCuff_{side}", f"DEF-forearm.{side}", [
            (ca[0], octagon_ring(0.055, 0.055, 0.066, 1.441)),
            (ca[1], octagon_ring(0.055, 0.055, 0.066, 1.441)),
        ], "X", m_bronze)

    out_rig_path = os.path.join(MODELS_DIR, "character_rig_clips.glb")
    export_glb(out_rig_path, with_anims=True)
    print("Zaktualizowano FPP character_rig_clips.glb z karwaszami PBR.")


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    tex_sets = {
        "steel": generate_pbr_texture_set("forged_steel", "steel", (0.50, 0.53, 0.57), (0.24, 0.44), 2.4),
        "black_iron": generate_pbr_texture_set("blackened_iron", "black_iron", (0.17, 0.18, 0.21), (0.34, 0.56), 2.8),
        "bronze": generate_pbr_texture_set("tarnished_bronze", "bronze", (0.54, 0.41, 0.22), (0.30, 0.52), 2.2),
        "leather": generate_pbr_texture_set("stitched_leather", "leather", (0.23, 0.14, 0.09), (0.64, 0.86), 3.0),
        "wood": generate_pbr_texture_set("dark_ash_wood", "wood", (0.26, 0.17, 0.10), (0.60, 0.82), 2.6),
        "chainmail": generate_pbr_texture_set("chainmail_iron", "chainmail", (0.34, 0.36, 0.39), (0.38, 0.58), 3.4),
    }
    build_detailed_weapons(tex_sets)
    upgrade_fpp_character_rig(tex_sets)
    print("WSZYSTKIE MODELE LOW-POLY DARK-FANTASY I TEKSTURY PBR GOTOWE.")


if __name__ == "__main__":
    main()
