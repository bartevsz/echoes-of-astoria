"""Generator modułowych modeli low-poly budowli, wejść do podziemi oraz pochodni i lampionów
dla wyspy Terra Incognita (Echoes of Astoria, dark-fantasy Morrowind/Oblivion).
Korzysta z istniejących tekstur PBR 1024x1024 w assets/textures/ z podbitym efektem wilgoci/mokrości."""

import math
import os
import bpy
import bmesh
from mathutils import Matrix, Vector
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from smooth_shading import smooth_object  # noqa: E402

PROJECT_DIR = "/home/bartevsz/echoes-of-astoria"
TEX_DIR = os.path.join(PROJECT_DIR, "assets", "textures")
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "models", "structures")
os.makedirs(OUT_DIR, exist_ok=True)


def load_pbr_mat(name: str, tex_prefix: str, metallic: float = 0.0, rough_mult: float = 0.72, wet_coat: float = 0.25):
    """Buduje materiał PBR z istniejących tekstur 1024x1024 z wilgotnym połyskiem (niższa szorstkość)."""
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nodes = mat.node_tree.nodes
    links = mat.node_tree.links
    bsdf = nodes.get("Principled BSDF")
    bsdf.inputs["Metallic"].default_value = metallic
    if "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = wet_coat
    if "Coat Roughness" in bsdf.inputs:
        bsdf.inputs["Coat Roughness"].default_value = 0.14

    alb_path = os.path.join(TEX_DIR, f"{tex_prefix}_albedo.png")
    rgh_path = os.path.join(TEX_DIR, f"{tex_prefix}_roughness.png")
    nrm_path = os.path.join(TEX_DIR, f"{tex_prefix}_normal.png")

    if os.path.exists(alb_path):
        t_alb = nodes.new("ShaderNodeTexImage")
        t_alb.image = bpy.data.images.load(alb_path, check_existing=True)
        links.new(t_alb.outputs["Color"], bsdf.inputs["Base Color"])

    if os.path.exists(rgh_path):
        t_rgh = nodes.new("ShaderNodeTexImage")
        t_rgh.image = bpy.data.images.load(rgh_path, check_existing=True)
        t_rgh.image.colorspace_settings.name = "Non-Color"
        mul = nodes.new("ShaderNodeMath")
        mul.operation = "MULTIPLY"
        mul.inputs[1].default_value = rough_mult
        links.new(t_rgh.outputs["Color"], mul.inputs[0])
        links.new(mul.outputs["Value"], bsdf.inputs["Roughness"])
    else:
        bsdf.inputs["Roughness"].default_value = 0.55 * rough_mult

    if os.path.exists(nrm_path):
        t_nrm = nodes.new("ShaderNodeTexImage")
        t_nrm.image = bpy.data.images.load(nrm_path, check_existing=True)
        t_nrm.image.colorspace_settings.name = "Non-Color"
        nmap = nodes.new("ShaderNodeNormalMap")
        nmap.inputs["Strength"].default_value = 1.0
        links.new(t_nrm.outputs["Color"], nmap.inputs["Color"])
        links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])

    return mat


def make_emissive_mat(name: str, color_rgba: tuple, strength: float = 6.0):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = color_rgba
    bsdf.inputs["Roughness"].default_value = 0.15
    if "Emission Color" in bsdf.inputs:
        bsdf.inputs["Emission Color"].default_value = color_rgba
    if "Emission Strength" in bsdf.inputs:
        bsdf.inputs["Emission Strength"].default_value = strength
    return mat


def make_dark_void_mat(name: str):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (0.015, 0.015, 0.02, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.95
    return mat


def box_uv_scale(bm: bmesh.types.BMesh, uv_meters: float = 2.5):
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    uv_layer = bm.loops.layers.uv.verify()
    inv = 1.0 / max(uv_meters, 0.1)
    for f in bm.faces:
        n = f.normal
        ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
        for loop in f.loops:
            c = loop.vert.co
            if ax >= ay and ax >= az:
                loop[uv_layer].uv = (c.y * inv, c.z * inv)
            elif ay >= ax and ay >= az:
                loop[uv_layer].uv = (c.x * inv, c.z * inv)
            else:
                loop[uv_layer].uv = (c.x * inv, c.y * inv)


def create_mesh_obj(name: str, bm: bmesh.types.BMesh, mat, parent, uv_meters: float = 2.6):
    box_uv_scale(bm, uv_meters)
    mesh = bpy.data.meshes.new(name + "_mesh")
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(mat)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.parent = parent
    smooth_object(obj, bevel=0.035)
    return obj


def add_box(name: str, center: tuple, size: tuple, mat, parent, rot_euler=(0.0, 0.0, 0.0), uv_meters: float = 2.6):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    sx, sy, sz = size
    mat_t = Matrix.Translation(center) @ Matrix.Euler(rot_euler) if False else (
        Matrix.Translation(center)
        @ Matrix.Rotation(rot_euler[2], 4, "Z")
        @ Matrix.Rotation(rot_euler[1], 4, "Y")
        @ Matrix.Rotation(rot_euler[0], 4, "X")
        @ Matrix.Diagonal((sx, sy, sz, 1.0))
    )
    bmesh.ops.transform(bm, matrix=mat_t, verts=bm.verts)
    return create_mesh_obj(name, bm, mat, parent, uv_meters)


def add_cylinder(name: str, center: tuple, radius_bot: float, radius_top: float, height: float, segs: int, mat, parent, uv_meters: float = 2.6):
    bm = bmesh.new()
    bmesh.ops.create_cone(
        bm,
        cap_ends=True,
        cap_tris=False,
        segments=segs,
        radius1=radius_bot,
        radius2=radius_top,
        depth=height,
    )
    bmesh.ops.transform(bm, matrix=Matrix.Translation(center), verts=bm.verts)
    return create_mesh_obj(name, bm, mat, parent, uv_meters)


def add_pitched_roof(name: str, center_base: tuple, width_x: float, depth_y: float, height_z: float, mat, parent):
    """Dwuspadowy dach (kalenica wzdłuż osi Y)."""
    bm = bmesh.new()
    cx, cy, cz = center_base
    hx, hy = width_x * 0.5, depth_y * 0.5
    v0 = bm.verts.new((cx - hx, cy - hy, cz))
    v1 = bm.verts.new((cx + hx, cy - hy, cz))
    v2 = bm.verts.new((cx + hx, cy + hy, cz))
    v3 = bm.verts.new((cx - hx, cy + hy, cz))
    r0 = bm.verts.new((cx, cy - hy, cz + height_z))
    r1 = bm.verts.new((cx, cy + hy, cz + height_z))
    bm.faces.new((v0, v1, r0))
    bm.faces.new((v2, v3, r1))
    bm.faces.new((v1, v2, r1, r0))
    bm.faces.new((v3, v0, r0, r1))
    bm.faces.new((v3, v2, v1, v0))
    return create_mesh_obj(name, bm, mat, parent, 2.2)


def add_battlements(prefix: str, cx: float, cy: float, z_base: float, wx: float, wy: float, mat, parent, step: float = 1.6):
    hx, hy = wx * 0.5 - 0.35, wy * 0.5 - 0.35
    nx = max(2, int(wx / step))
    ny = max(2, int(wy / step))
    for i in range(nx):
        t = -hx + (2.0 * hx) * (i / max(nx - 1, 1))
        add_box(f"{prefix}_N{i}", (cx + t, cy + hy, z_base + 0.55), (0.75, 0.55, 1.1), mat, parent)
        add_box(f"{prefix}_S{i}", (cx + t, cy - hy, z_base + 0.55), (0.75, 0.55, 1.1), mat, parent)
    for j in range(1, ny - 1):
        t = -hy + (2.0 * hy) * (j / max(ny - 1, 1))
        add_box(f"{prefix}_E{j}", (cx + hx, cy + t, z_base + 0.55), (0.55, 0.75, 1.1), mat, parent)
        add_box(f"{prefix}_W{j}", (cx - hx, cy + t, z_base + 0.55), (0.55, 0.75, 1.1), mat, parent)


def new_scene_with_mats():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    mats = {
        "stone": load_pbr_mat("WetCastleStone", "castle_wall_stone", 0.02, 0.68, 0.32),
        "cobble": load_pbr_mat("WetCobble", "cobblestone_floor", 0.02, 0.55, 0.42),
        "rock": load_pbr_mat("WetCliffRock", "terrain_cliff_rock", 0.02, 0.62, 0.35),
        "wood": load_pbr_mat("WetDarkWood", "dark_ash_wood", 0.02, 0.64, 0.30),
        "iron": load_pbr_mat("BlackIron", "blackened_iron", 0.85, 0.58, 0.25),
        "bronze": load_pbr_mat("TarnishedBronze", "tarnished_bronze", 0.82, 0.55, 0.22),
        "roof": load_pbr_mat("DarkRoof", "stitched_leather", 0.04, 0.72, 0.28),
        "flame": make_emissive_mat("TorchFlame", (1.0, 0.56, 0.14, 1.0), 8.0),
        "lantern_glow": make_emissive_mat("LanternGlass", (1.0, 0.78, 0.34, 1.0), 7.5),
        "void": make_dark_void_mat("CaveVoid"),
    }
    root = bpy.data.objects.new("StructureRoot", None)
    bpy.context.collection.objects.link(root)
    return root, mats


def export_glb(filename: str):
    path = os.path.join(OUT_DIR, filename)
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", export_yup=True, export_apply=True)
    print(f"  [GLB] {filename}")


def build_all():
    # 1. Dom wiejski (village_house.glb) — z głębokim fundamentem (-2.8 m), okiennicami, kominem
    root, m = new_scene_with_mats()
    add_box("Plinth", (0, 0, -1.2), (6.6, 8.6, 3.0), m["cobble"], root)
    add_box("Walls", (0, 0, 1.7), (6.0, 8.0, 3.2), m["stone"], root)
    for sx in (-2.95, 2.95):
        for sy in (-3.95, 0.0, 3.95):
            add_box(f"Beam_{sx}_{sy}", (sx, sy, 1.7), (0.32, 0.32, 3.3), m["wood"], root)
    add_box("DoorFrame", (0, -4.05, 1.15), (1.35, 0.25, 2.3), m["wood"], root)
    add_box("DoorGlow", (0, -4.08, 1.45), (0.35, 0.08, 0.45), m["lantern_glow"], root)
    add_box("WindowL", (-3.04, -1.6, 1.9), (0.12, 0.9, 0.9), m["lantern_glow"], root)
    add_box("WindowR", (3.04, 1.6, 1.9), (0.12, 0.9, 0.9), m["lantern_glow"], root)
    add_pitched_roof("Roof", (0, 0, 3.2), 7.2, 9.0, 2.8, m["roof"], root)
    add_box("Chimney", (1.6, 2.0, 4.9), (1.0, 1.0, 2.6), m["stone"], root)
    export_glb("village_house.glb")

    # 2. Młyn (windmill.glb)
    root, m = new_scene_with_mats()
    add_cylinder("Plinth", (0, 0, -1.4), 4.0, 3.8, 3.2, 10, m["cobble"], root)
    add_cylinder("MillTower", (0, 0, 4.4), 3.6, 2.4, 9.0, 10, m["stone"], root)
    add_cylinder("MillCap", (0, 0, 10.1), 2.75, 0.2, 2.6, 10, m["roof"], root)
    add_box("Hub", (0, -2.65, 7.6), (0.6, 1.2, 0.6), m["wood"], root)
    for ang_deg in (20, 110, 200, 290):
        rad = math.radians(ang_deg)
        cx = math.cos(rad) * 2.6
        cz = 7.6 + math.sin(rad) * 2.6
        add_box(f"Sail_{ang_deg}", (cx, -3.1, cz), (5.2, 0.14, 0.85), m["wood"], root, (0.0, -rad, 0.0))
    export_glb("windmill.glb")

    # 3. Wieża strażnicza (watchtower.glb)
    root, m = new_scene_with_mats()
    add_box("Plinth", (0, 0, -1.8), (6.0, 6.0, 4.0), m["cobble"], root)
    add_box("Shaft", (0, 0, 5.5), (5.0, 5.0, 11.0), m["stone"], root)
    add_box("Deck", (0, 0, 11.2), (6.0, 6.0, 0.8), m["wood"], root)
    add_battlements("WT", 0.0, 0.0, 11.6, 6.0, 6.0, m["stone"], root, 1.5)
    add_box("Brazier", (0, 0, 12.1), (1.0, 1.0, 0.6), m["iron"], root)
    add_box("BrazierFire", (0, 0, 12.6), (0.65, 0.65, 0.55), m["flame"], root)
    export_glb("watchtower.glb")

    # 4. Mur z bramą (gate_wall.glb)
    root, m = new_scene_with_mats()
    add_box("Plinth", (0, 0, -1.6), (14.5, 4.4, 3.6), m["cobble"], root)
    add_box("WallLeft", (-4.4, 0, 3.0), (5.4, 3.2, 6.0), m["stone"], root)
    add_box("WallRight", (4.4, 0, 3.0), (5.4, 3.2, 6.0), m["stone"], root)
    add_box("GateLint", (0, 0, 4.9), (3.8, 3.4, 2.2), m["stone"], root)
    add_box("Portcullis", (0, -1.4, 3.2), (3.2, 0.18, 1.6), m["iron"], root)
    add_battlements("GW", 0.0, 0.0, 6.0, 14.0, 3.2, m["stone"], root, 1.8)
    export_glb("gate_wall.glb")

    # 5. Zamek — donżon + 4 narożne wieże + mury (castle_keep.glb)
    root, m = new_scene_with_mats()
    add_box("Plinth", (0, 0, -2.5), (22.0, 22.0, 5.5), m["cobble"], root)
    add_box("Keep", (0, 1.5, 7.5), (10.5, 10.5, 15.0), m["stone"], root)
    add_battlements("KeepB", 0.0, 1.5, 15.0, 10.5, 10.5, m["stone"], root, 2.0)
    add_box("WallN", (0, 9.2, 3.8), (18.0, 2.2, 7.6), m["stone"], root)
    add_box("WallE", (9.2, 0, 3.8), (2.2, 18.0, 7.6), m["stone"], root)
    add_box("WallW", (-9.2, 0, 3.8), (2.2, 18.0, 7.6), m["stone"], root)
    add_box("WallSL", (-5.8, -9.2, 3.8), (6.6, 2.2, 7.6), m["stone"], root)
    add_box("WallSR", (5.8, -9.2, 3.8), (6.6, 2.2, 7.6), m["stone"], root)
    add_box("GateArch", (0, -9.2, 6.0), (5.2, 2.6, 3.2), m["stone"], root)
    for sx in (-9.2, 9.2):
        for sy in (-9.2, 9.2):
            add_cylinder(f"Turret_{sx}_{sy}", (sx, sy, 5.8), 2.5, 2.2, 11.6, 8, m["stone"], root)
            add_cylinder(f"TurretCap_{sx}_{sy}", (sx, sy, 13.0), 2.6, 0.15, 3.0, 8, m["roof"], root)
    export_glb("castle_keep.glb")

    # 6. Twierdza górska (mountain_fortress.glb)
    root, m = new_scene_with_mats()
    add_box("Plinth", (0, 0, -3.5), (18.0, 16.0, 7.5), m["rock"], root)
    add_box("Citadel", (0, 0, 6.2), (13.0, 11.0, 12.4), m["stone"], root)
    add_box("UpperKeep", (0, 1.5, 14.2), (7.0, 6.5, 6.0), m["stone"], root)
    add_battlements("MF", 0.0, 1.5, 17.2, 7.0, 6.5, m["stone"], root, 1.7)
    for sx in (-6.6, 6.6):
        add_box(f"Buttress_{sx}", (sx, -4.5, 4.0), (2.4, 3.2, 9.0), m["rock"], root)
        add_cylinder(f"FortTower_{sx}", (sx, -5.2, 7.2), 2.4, 2.0, 14.4, 8, m["stone"], root)
    export_glb("mountain_fortress.glb")

    # 7. Ruina wieży (ruined_tower.glb)
    root, m = new_scene_with_mats()
    add_cylinder("Plinth", (0, 0, -1.8), 4.6, 4.3, 4.0, 8, m["cobble"], root)
    add_box("WallBrokenA", (-2.6, 0.5, 4.6), (1.4, 5.0, 9.2), m["stone"], root, (0.0, 0.0, 0.18))
    add_box("WallBrokenB", (2.4, -0.8, 3.2), (1.4, 4.2, 6.4), m["stone"], root, (0.0, 0.0, -0.25))
    add_box("WallBrokenC", (0.2, 2.6, 5.8), (4.8, 1.4, 11.6), m["stone"], root)
    add_box("RubbleA", (-1.5, -2.4, 0.6), (2.2, 1.8, 1.2), m["rock"], root, (0.2, 0.1, 0.4))
    add_box("RubbleB", (1.9, 1.9, 0.5), (1.8, 1.6, 1.0), m["rock"], root, (-0.15, 0.2, 0.9))
    export_glb("ruined_tower.glb")

    # 8. Świątynia / krąg kamieni (ancient_temple.glb)
    root, m = new_scene_with_mats()
    add_cylinder("Dais", (0, 0, -1.2), 8.2, 7.4, 3.0, 12, m["cobble"], root)
    add_box("Altar", (0, 0, 0.85), (2.2, 1.2, 1.2), m["stone"], root)
    add_box("AltarBronze", (0, 0, 1.50), (1.4, 0.7, 0.12), m["bronze"], root)
    for i in range(8):
        ang = i * (math.tau / 8.0)
        rx = math.cos(ang) * 5.8
        ry = math.sin(ang) * 5.8
        h = 4.6 if i % 2 == 0 else 3.6
        add_box(f"Monolith_{i}", (rx, ry, h * 0.5), (1.1, 0.8, h), m["rock"], root, (0.04 if i % 3 == 0 else 0.0, 0.0, ang))
    export_glb("ancient_temple.glb")

    # 9. Wejście do jaskini — portal skalny (cave_portal.glb)
    root, m = new_scene_with_mats()
    add_box("FloorSkirt", (0, 0.8, -1.6), (8.4, 7.0, 3.4), m["rock"], root)
    add_box("PillarL", (-2.6, 0.0, 2.4), (2.4, 4.2, 5.2), m["rock"], root, (0.0, 0.12, 0.05))
    add_box("PillarR", (2.6, 0.0, 2.4), (2.4, 4.2, 5.2), m["rock"], root, (0.0, -0.12, -0.05))
    add_box("ArchTop", (0.0, 0.2, 5.2), (7.8, 4.6, 2.4), m["rock"], root)
    add_box("BackCap", (0.0, 2.6, 2.5), (7.6, 1.6, 5.6), m["rock"], root)
    add_box("CaveDarkness", (0.0, 1.2, 2.0), (3.4, 0.5, 4.0), m["void"], root)
    export_glb("cave_portal.glb")

    # 10. Wejście do kopalni — drewniana obudowa (mine_portal.glb)
    root, m = new_scene_with_mats()
    add_box("RockMound", (0, 1.6, 1.6), (7.2, 4.2, 5.8), m["rock"], root)
    add_box("Skirt", (0, 0.4, -1.5), (7.4, 5.8, 3.2), m["rock"], root)
    for y_pos in (-1.4, -0.2, 0.9):
        add_box(f"PostL_{y_pos}", (-1.65, y_pos, 1.75), (0.36, 0.36, 3.6), m["wood"], root)
        add_box(f"PostR_{y_pos}", (1.65, y_pos, 1.75), (0.36, 0.36, 3.6), m["wood"], root)
        add_box(f"Cross_{y_pos}", (0.0, y_pos, 3.55), (3.9, 0.38, 0.38), m["wood"], root)
    add_box("MineVoid", (0.0, 0.6, 1.7), (2.9, 0.4, 3.3), m["void"], root)
    export_glb("mine_portal.glb")

    # 11. Mały dok / przystań (wooden_dock.glb) — mokre drewno z palami w głąb wody
    root, m = new_scene_with_mats()
    add_box("Deck", (0, -3.5, 0.45), (3.4, 9.0, 0.26), m["wood"], root)
    for sx in (-1.45, 1.45):
        for sy in (0.4, -2.2, -4.8, -7.4):
            add_cylinder(f"Piling_{sx}_{sy}", (sx, sy, -1.4), 0.22, 0.20, 4.4, 6, m["wood"], root)
    add_box("Crate", (0.85, -5.2, 0.95), (0.8, 0.8, 0.8), m["wood"], root, (0.0, 0.0, 0.3))
    add_cylinder("Barrel", (-0.85, -6.1, 1.0), 0.35, 0.32, 0.9, 8, m["wood"], root)
    export_glb("wooden_dock.glb")

    # 12. Pochodnia stojąca (standing_torch.glb)
    root, m = new_scene_with_mats()
    add_cylinder("Pole", (0, 0, 0.9), 0.085, 0.065, 2.5, 6, m["wood"], root)
    add_cylinder("Basket", (0, 0, 2.22), 0.11, 0.17, 0.32, 6, m["iron"], root)
    add_cylinder("FlameCore", (0, 0, 2.48), 0.12, 0.02, 0.34, 6, m["flame"], root)
    export_glb("standing_torch.glb")

    # 13. Lampion wiejski na słupku (village_lantern.glb)
    root, m = new_scene_with_mats()
    add_cylinder("Post", (0, 0, 1.25), 0.10, 0.08, 3.2, 6, m["wood"], root)
    add_box("Arm", (0, -0.35, 2.75), (0.10, 0.85, 0.10), m["iron"], root)
    add_box("Brace", (0, -0.22, 2.52), (0.08, 0.45, 0.08), m["iron"], root, (0.7, 0.0, 0.0))
    add_cylinder("LanternCap", (0, -0.72, 2.58), 0.20, 0.04, 0.18, 6, m["iron"], root)
    add_cylinder("LanternGlass", (0, -0.72, 2.34), 0.13, 0.13, 0.32, 6, m["lantern_glow"], root)
    add_cylinder("LanternBase", (0, -0.72, 2.16), 0.16, 0.14, 0.08, 6, m["bronze"], root)
    export_glb("village_lantern.glb")

    print("WSZYSTKIE 13 MODELI BUDOWLI, POCHODNI I LAMPIONÓW GOTOWE.")


if __name__ == "__main__":
    build_all()
