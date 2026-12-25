"""Generator 5 kultowych modeli PBR (pocztówki z Isle of Eldon -> Terra Incognita)
dla Echoes of Astoria w Blenderze 5.3.

Wyjście: assets/models/landmarks/*.glb
  - stone_bridge.glb
  - coastal_watchtower.glb
  - monolith_circle.glb
  - forgotten_shrine.glb
  - wooden_rowboat.glb
"""

import math
import os
import random
import bpy
import bmesh
from mathutils import Matrix, Vector
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from smooth_shading import smooth_object  # noqa: E402

PROJECT_DIR = "/home/bartevsz/echoes-of-astoria"
TEX_DIR = os.path.join(PROJECT_DIR, "assets", "textures")
TEX_V2_DIR = os.path.join(TEX_DIR, "terrain_v2")
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "models", "landmarks")
os.makedirs(OUT_DIR, exist_ok=True)


def load_pbr_mat(name: str, tex_prefix: str, metallic: float = 0.0, rough_mult: float = 0.72, wet_coat: float = 0.25):
    """Buduje materiał PBR z istniejących tekstur 1024x1024 w assets/textures/."""
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nodes = mat.node_tree.nodes
    links = mat.node_tree.links
    bsdf = nodes.get("Principled BSDF")
    bsdf.inputs["Metallic"].default_value = metallic
    if "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = wet_coat
    if "Coat Roughness" in bsdf.inputs:
        bsdf.inputs["Coat Roughness"].default_value = 0.16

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
        bsdf.inputs["Roughness"].default_value = 0.62 * rough_mult

    if os.path.exists(nrm_path):
        t_nrm = nodes.new("ShaderNodeTexImage")
        t_nrm.image = bpy.data.images.load(nrm_path, check_existing=True)
        t_nrm.image.colorspace_settings.name = "Non-Color"
        nmap = nodes.new("ShaderNodeNormalMap")
        nmap.inputs["Strength"].default_value = 1.0
        links.new(t_nrm.outputs["Color"], nmap.inputs["Color"])
        links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])

    return mat


def load_terrain_v2_mat(name: str, tex_prefix: str, rough_mult: float = 0.85, wet_coat: float = 0.18):
    """Buduje materiał PBR z tekstur 1024x1024 w assets/textures/terrain_v2/ (alb_ht + nrm_rgh)."""
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nodes = mat.node_tree.nodes
    links = mat.node_tree.links
    bsdf = nodes.get("Principled BSDF")
    bsdf.inputs["Metallic"].default_value = 0.02
    if "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = wet_coat
    if "Coat Roughness" in bsdf.inputs:
        bsdf.inputs["Coat Roughness"].default_value = 0.20

    alb_path = os.path.join(TEX_V2_DIR, f"{tex_prefix}_alb_ht.png")
    nrm_path = os.path.join(TEX_V2_DIR, f"{tex_prefix}_nrm_rgh.png")

    if os.path.exists(alb_path):
        t_alb = nodes.new("ShaderNodeTexImage")
        t_alb.image = bpy.data.images.load(alb_path, check_existing=True)
        links.new(t_alb.outputs["Color"], bsdf.inputs["Base Color"])

    if os.path.exists(nrm_path):
        t_nrm = nodes.new("ShaderNodeTexImage")
        t_nrm.image = bpy.data.images.load(nrm_path, check_existing=True)
        t_nrm.image.colorspace_settings.name = "Non-Color"

        nmap = nodes.new("ShaderNodeNormalMap")
        nmap.inputs["Strength"].default_value = 1.0
        links.new(t_nrm.outputs["Color"], nmap.inputs["Color"])
        links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])

        mul = nodes.new("ShaderNodeMath")
        mul.operation = "MULTIPLY"
        mul.inputs[1].default_value = rough_mult
        links.new(t_nrm.outputs["Alpha"], mul.inputs[0])
        links.new(mul.outputs["Value"], bsdf.inputs["Roughness"])
    else:
        bsdf.inputs["Roughness"].default_value = 0.72 * rough_mult

    return mat


def make_emissive_mat(name: str, color_rgba: tuple, strength: float = 6.0):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = color_rgba
    bsdf.inputs["Roughness"].default_value = 0.2
    if "Emission Color" in bsdf.inputs:
        bsdf.inputs["Emission Color"].default_value = color_rgba
    if "Emission Strength" in bsdf.inputs:
        bsdf.inputs["Emission Strength"].default_value = strength
    return mat


def make_dark_void_mat(name: str):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (0.02, 0.02, 0.025, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.95
    return mat


def box_uv_scale(bm: bmesh.types.BMesh, uv_meters: float = 2.6):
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
    mat_t = (
        Matrix.Translation(center)
        @ Matrix.Rotation(rot_euler[2], 4, "Z")
        @ Matrix.Rotation(rot_euler[1], 4, "Y")
        @ Matrix.Rotation(rot_euler[0], 4, "X")
        @ Matrix.Diagonal((sx, sy, sz, 1.0))
    )
    bmesh.ops.transform(bm, matrix=mat_t, verts=bm.verts)
    return create_mesh_obj(name, bm, mat, parent, uv_meters)


def add_tapered_prism(
    name: str,
    center_xy: tuple,
    z_bot: float,
    z_top: float,
    size_bot: tuple,
    size_top: tuple,
    mat,
    parent,
    uv_meters: float = 2.6,
):
    bm = bmesh.new()
    cx, cy = center_xy
    bx, by = size_bot[0] * 0.5, size_bot[1] * 0.5
    tx, ty = size_top[0] * 0.5, size_top[1] * 0.5
    vb = [
        bm.verts.new((cx - bx, cy - by, z_bot)),
        bm.verts.new((cx + bx, cy - by, z_bot)),
        bm.verts.new((cx + bx, cy + by, z_bot)),
        bm.verts.new((cx - bx, cy + by, z_bot)),
    ]
    vt = [
        bm.verts.new((cx - tx, cy - ty, z_top)),
        bm.verts.new((cx + tx, cy - ty, z_top)),
        bm.verts.new((cx + tx, cy + ty, z_top)),
        bm.verts.new((cx - tx, cy + ty, z_top)),
    ]
    bm.faces.new((vb[3], vb[2], vb[1], vb[0]))
    bm.faces.new((vt[0], vt[1], vt[2], vt[3]))
    for i in range(4):
        ni = (i + 1) % 4
        bm.faces.new((vb[i], vb[ni], vt[ni], vt[i]))
    return create_mesh_obj(name, bm, mat, parent, uv_meters)


def add_cylinder(
    name: str,
    center: tuple,
    radius_bot: float,
    radius_top: float,
    height: float,
    segs: int,
    mat,
    parent,
    rot_euler=(0.0, 0.0, 0.0),
    uv_meters: float = 2.4,
):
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
    mat_t = (
        Matrix.Translation(center)
        @ Matrix.Rotation(rot_euler[2], 4, "Z")
        @ Matrix.Rotation(rot_euler[1], 4, "Y")
        @ Matrix.Rotation(rot_euler[0], 4, "X")
    )
    bmesh.ops.transform(bm, matrix=mat_t, verts=bm.verts)
    return create_mesh_obj(name, bm, mat, parent, uv_meters)


def new_scene_with_mats():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    mats = {
        "stone": load_pbr_mat("WetCastleStone", "castle_wall_stone", 0.02, 0.70, 0.30),
        "cobble": load_pbr_mat("WetCobble", "cobblestone_floor", 0.02, 0.58, 0.38),
        "cliff": load_pbr_mat("WetCliffRock", "terrain_cliff_rock", 0.02, 0.65, 0.32),
        "runestone": load_terrain_v2_mat("BarrowRunestone", "barrow_runestone", 0.80, 0.22),
        "moss": load_terrain_v2_mat("MossLichen", "moss_lichen", 0.88, 0.14),
        "wood": load_pbr_mat("WetDarkWood", "dark_ash_wood", 0.02, 0.66, 0.28),
        "timber": load_terrain_v2_mat("HamletTimber", "hamlet_timber", 0.78, 0.22),
        "iron": load_pbr_mat("BlackIron", "blackened_iron", 0.85, 0.55, 0.25),
        "bronze": load_pbr_mat("TarnishedBronze", "tarnished_bronze", 0.82, 0.52, 0.22),
        "flame": make_emissive_mat("BeaconFlame", (1.0, 0.52, 0.12, 1.0), 9.0),
        "ember": make_emissive_mat("ShrineEmber", (1.0, 0.34, 0.08, 1.0), 6.5),
        "window_glow": make_emissive_mat("TowerWindowGlow", (1.0, 0.72, 0.28, 1.0), 5.5),
        "rune_glow": make_emissive_mat("RuneGlow", (0.72, 0.20, 0.14, 1.0), 2.6),
        "void": make_dark_void_mat("DarkVoid"),
    }
    root = bpy.data.objects.new("LandmarkRoot", None)
    bpy.context.collection.objects.link(root)
    return root, mats


def export_glb(filename: str):
    path = os.path.join(OUT_DIR, filename)
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", export_yup=True, export_apply=True)
    print(f"  [GLB] {filename}")


# ---------------------------------------------------------------------------
# 1. STONE BRIDGE (kamienny most łukowy, ~18 m x 4.4 m, filary -4.2 m)
# ---------------------------------------------------------------------------
def bridge_deck_z(x: float) -> float:
    ax = abs(x)
    if ax <= 9.0:
        return 0.25 + 1.40 * (math.cos((ax / 9.0) * (math.pi * 0.5)) ** 1.35)
    t = min((ax - 9.0) / 1.2, 1.0)
    return 0.25 - 0.35 * t


def bridge_arch_underside_z(x: float) -> float:
    """Wysokość spodu łuków mostu — jeden duży łuk centralny i dwa mniejsze boczne."""
    # Główny łuk centralny: x w [-3.8, +3.8]
    if abs(x) < 3.8:
        u = x / 3.8
        return -0.35 + 1.48 * math.sqrt(max(0.0, 1.0 - u * u))
    # Dwa boczne łuki: |x| w [5.1, 7.7]
    if 5.1 < abs(x) < 7.7:
        u = (abs(x) - 6.4) / 1.3
        return -0.55 + 0.95 * math.sqrt(max(0.0, 1.0 - u * u))
    return -4.2


def build_stone_bridge():
    root, m = new_scene_with_mats()
    half_w = 2.20  # całkowita szerokość 4.4 m

    # Brukowana jezdnia (ciągła wstęga podążająca za bridge_deck_z)
    bm_deck = bmesh.new()
    xs = [-10.0 + i * (20.0 / 28.0) for i in range(29)]
    rings = []
    for x in xs:
        zt = bridge_deck_z(x)
        zb = zt - 0.32
        r = [
            bm_deck.verts.new((x, -half_w + 0.18, zb)),
            bm_deck.verts.new((x, half_w - 0.18, zb)),
            bm_deck.verts.new((x, half_w - 0.18, zt)),
            bm_deck.verts.new((x, -half_w + 0.18, zt)),
        ]
        rings.append(r)
    for i in range(len(rings) - 1):
        a, b = rings[i], rings[i + 1]
        for k in range(4):
            nk = (k + 1) % 4
            bm_deck.faces.new((a[k], b[k], b[nk], a[nk]))
    bm_deck.faces.new((rings[0][3], rings[0][2], rings[0][1], rings[0][0]))
    bm_deck.faces.new((rings[-1][0], rings[-1][1], rings[-1][2], rings[-1][3]))
    create_mesh_obj("BridgeRoadway", bm_deck, m["cobble"], root, 2.2)

    # Korpus łukowy i przyczółki (pomiędzy deck_z a underside_z)
    bm_body = bmesh.new()
    xs_body = [-9.6 + i * (19.2 / 48.0) for i in range(49)]
    body_rings = []
    for x in xs_body:
        zt = bridge_deck_z(x) - 0.08
        zb = bridge_arch_underside_z(x)
        if zb > zt - 0.35:
            zb = zt - 0.35
        r = [
            bm_body.verts.new((x, -half_w, zb)),
            bm_body.verts.new((x, half_w, zb)),
            bm_body.verts.new((x, half_w, zt)),
            bm_body.verts.new((x, -half_w, zt)),
        ]
        body_rings.append(r)
    for i in range(len(body_rings) - 1):
        a, b = body_rings[i], body_rings[i + 1]
        for k in range(4):
            nk = (k + 1) % 4
            bm_body.faces.new((a[k], b[k], b[nk], a[nk]))
    bm_body.faces.new((body_rings[0][3], body_rings[0][2], body_rings[0][1], body_rings[0][0]))
    bm_body.faces.new((body_rings[-1][0], body_rings[-1][1], body_rings[-1][2], body_rings[-1][3]))
    create_mesh_obj("BridgeArchBody", bm_body, m["stone"], root, 2.6)

    # Masywne filary w głąb wody (-4.2 m) + trójkątne izbice (cutwaters)
    for px, pw in [(-8.65, 2.0), (-4.45, 1.55), (4.45, 1.55), (8.65, 2.0)]:
        z_top = bridge_deck_z(px) - 0.25
        add_tapered_prism(
            f"Pier_{px:.1f}",
            (px, 0.0),
            -4.2,
            z_top,
            (pw + 0.45, half_w * 2.0 + 0.65),
            (pw, half_w * 2.0 + 0.18),
            m["cliff"],
            root,
            2.4,
        )
        # Izbice na filarach pośrednich
        if abs(px) < 6.0:
            for side in (-1.0, 1.0):
                bm_cw = bmesh.new()
                yb = side * (half_w + 0.05)
                yt = side * (half_w + 1.05)
                zcw_top = 0.65
                v0 = bm_cw.verts.new((px - 0.62, yb, -4.2))
                v1 = bm_cw.verts.new((px + 0.62, yb, -4.2))
                v2 = bm_cw.verts.new((px, yt, -4.2))
                v3 = bm_cw.verts.new((px - 0.52, yb, zcw_top))
                v4 = bm_cw.verts.new((px + 0.52, yb, zcw_top))
                v5 = bm_cw.verts.new((px, yt - side * 0.18, zcw_top))
                bm_cw.faces.new((v0, v1, v4, v3))
                bm_cw.faces.new((v1, v2, v5, v4))
                bm_cw.faces.new((v2, v0, v3, v5))
                bm_cw.faces.new((v3, v4, v5))
                bm_cw.faces.new((v2, v1, v0))
                create_mesh_obj(f"Cutwater_{px:.1f}_{int(side)}", bm_cw, m["stone"], root, 2.2)

    # Klińce (voussoirs) podkreślające główny łuk po obu stronach
    for idx in range(13):
        ang = math.pi * (0.08 + 0.84 * idx / 12.0)
        vx = math.cos(ang) * 3.85
        vz = -0.35 + math.sin(ang) * 1.56
        rot_y = -(ang - math.pi * 0.5)
        for side in (-1.0, 1.0):
            add_box(
                f"Voussoir_{idx}_{int(side)}",
                (vx, side * (half_w + 0.07), vz),
                (0.46, 0.22, 0.36),
                m["cobble"],
                root,
                (0.0, rot_y, 0.0),
                1.8,
            )

    # Kamienne balustrady po obu stronach + gzymsy czapowe
    for side in (-1.0, 1.0):
        y_in = side * (half_w - 0.36)
        y_out = side * (half_w + 0.06)
        bm_par = bmesh.new()
        p_xs = [-9.2 + i * (18.4 / 24.0) for i in range(25)]
        p_rings = []
        for x in p_xs:
            zb = bridge_deck_z(x) - 0.08
            zt = zb + 1.10
            ya, yb = (y_in, y_out) if side > 0 else (y_out, y_in)
            r = [
                bm_par.verts.new((x, ya, zb)),
                bm_par.verts.new((x, yb, zb)),
                bm_par.verts.new((x, yb, zt)),
                bm_par.verts.new((x, ya, zt)),
            ]
            p_rings.append(r)
        for i in range(len(p_rings) - 1):
            a, b = p_rings[i], p_rings[i + 1]
            for k in range(4):
                nk = (k + 1) % 4
                bm_par.faces.new((a[k], b[k], b[nk], a[nk]))
        bm_par.faces.new((p_rings[0][3], p_rings[0][2], p_rings[0][1], p_rings[0][0]))
        bm_par.faces.new((p_rings[-1][0], p_rings[-1][1], p_rings[-1][2], p_rings[-1][3]))
        create_mesh_obj(f"Parapet_{int(side)}", bm_par, m["stone"], root, 2.2)

        # Słupki końcowe i środkowe na balustradzie
        for sx in (-9.15, -4.45, 0.0, 4.45, 9.15):
            zd = bridge_deck_z(sx)
            add_box(
                f"Post_{sx:.1f}_{int(side)}",
                (sx, side * (half_w - 0.15), zd + 0.62),
                (0.62, 0.56, 1.32),
                m["cobble"],
                root,
                uv_meters=2.0,
            )
            add_box(
                f"PostCap_{sx:.1f}_{int(side)}",
                (sx, side * (half_w - 0.15), zd + 1.31),
                (0.72, 0.66, 0.14),
                m["stone"],
                root,
                uv_meters=2.0,
            )

    # Kępki mchu na balustradzie i przyczółkach
    for mx, my, ms in [
        (-6.2, half_w - 0.15, (1.4, 0.52, 0.14)),
        (2.3, -half_w + 0.15, (1.7, 0.52, 0.15)),
        (-1.4, half_w - 0.15, (1.2, 0.50, 0.13)),
        (7.1, -half_w + 0.15, (1.5, 0.52, 0.14)),
    ]:
        add_box(
            f"Moss_{mx:.1f}",
            (mx, my, bridge_deck_z(mx) + 1.04),
            ms,
            m["moss"],
            root,
            uv_meters=1.6,
        )

    export_glb("stone_bridge.glb")


# ---------------------------------------------------------------------------
# 2. COASTAL WATCHTOWER (kamienna wieża na klifie, ~13 m, fundament -3.6 m)
# ---------------------------------------------------------------------------
def build_coastal_watchtower():
    root, m = new_scene_with_mats()

    # Głęboki fundament klifowy (-3.6 m do +1.2 m)
    add_tapered_prism("Plinth", (0.0, 0.0), -3.6, 1.2, (6.8, 6.8), (5.5, 5.5), m["cliff"], root, 2.8)

    # Główny trzon wieży (+1.0 m do +10.6 m, lekko zwężany)
    add_tapered_prism("Shaft", (0.0, 0.0), 1.0, 10.6, (5.2, 5.2), (4.5, 4.5), m["stone"], root, 2.6)

    # Kamienny pas gzymsowy w połowie wysokości
    add_box("MidBelt", (0.0, 0.0, 5.8), (5.15, 5.15, 0.38), m["cobble"], root, uv_meters=2.2)

    # 4 narożne przypory wzmacniające u podstawy
    for sx in (-1.0, 1.0):
        for sy in (-1.0, 1.0):
            add_tapered_prism(
                f"Buttress_{int(sx)}_{int(sy)}",
                (sx * 2.55, sy * 2.55),
                -3.4,
                5.5,
                (1.15, 1.15),
                (0.55, 0.55),
                m["stone"],
                root,
                2.4,
            )

    # Wejście (portal z drewnianymi drzwiami i 2 stopniami od strony -Y)
    add_box("Step1", (0.0, -3.15, 0.18), (2.2, 1.1, 0.36), m["cobble"], root, uv_meters=2.0)
    add_box("Step2", (0.0, -2.85, 0.52), (1.9, 0.75, 0.36), m["cobble"], root, uv_meters=2.0)
    add_box("DoorFrame", (0.0, -2.62, 1.75), (1.75, 0.45, 2.55), m["cobble"], root, uv_meters=2.0)
    add_box("DoorWood", (0.0, -2.72, 1.65), (1.28, 0.18, 2.25), m["wood"], root, uv_meters=1.8)
    for bz in (1.1, 1.7, 2.3):
        add_box(f"DoorBand_{bz:.1f}", (0.0, -2.82, bz), (1.26, 0.06, 0.12), m["iron"], root, uv_meters=1.2)

    # Strzelnice (2 ze światłem, 2 ciemne)
    for idx, (wx, wy, wz, rot_z, lit) in enumerate([
        (0.0, -2.42, 4.4, 0.0, True),
        (2.42, 0.0, 7.6, math.pi * 0.5, True),
        (0.0, 2.42, 7.6, 0.0, False),
        (-2.42, 0.0, 4.4, math.pi * 0.5, False),
    ]):
        add_box(f"WinFrame_{idx}", (wx, wy, wz), (0.68, 0.24, 1.25), m["cobble"], root, (0.0, 0.0, rot_z), 1.6)
        add_box(
            f"WinPane_{idx}",
            (wx, wy, wz),
            (0.32, 0.28, 0.92),
            m["window_glow"] if lit else m["void"],
            root,
            (0.0, 0.0, rot_z),
            1.2,
        )

    # Wsporniki machikułowe (corbels) + poszerzona korona tarasu
    for side in (-1.0, 1.0):
        for t in (-1.55, 0.0, 1.55):
            add_box(f"CorbelX_{int(side)}_{t:.1f}", (t, side * 2.42, 10.75), (0.45, 0.58, 0.72), m["cobble"], root, uv_meters=1.8)
            add_box(f"CorbelY_{int(side)}_{t:.1f}", (side * 2.42, t, 10.75), (0.58, 0.45, 0.72), m["cobble"], root, uv_meters=1.8)

    add_box("CrownDeck", (0.0, 0.0, 11.30), (5.55, 5.55, 0.62), m["stone"], root, uv_meters=2.4)
    add_box("ParapetBase", (0.0, 0.0, 11.78), (5.45, 5.45, 0.36), m["cobble"], root, uv_meters=2.4)

    # Blanki (merlony) dookoła szczytu (z = 11.95..13.05)
    for i, t in enumerate([-2.25, -0.75, 0.75, 2.25]):
        add_box(f"MerlonN_{i}", (t, 2.42, 12.48), (0.88, 0.56, 1.12), m["stone"], root, uv_meters=2.0)
        add_box(f"MerlonS_{i}", (t, -2.42, 12.48), (0.88, 0.56, 1.12), m["stone"], root, uv_meters=2.0)
    for j, t in enumerate([-0.75, 0.75]):
        add_box(f"MerlonE_{j}", (2.42, t, 12.48), (0.56, 0.88, 1.12), m["stone"], root, uv_meters=2.0)
        add_box(f"MerlonW_{j}", (-2.42, t, 12.48), (0.56, 0.88, 1.12), m["stone"], root, uv_meters=2.0)

    # Palenisko sygnałowe (brazier) na szczycie wieży
    add_cylinder("BrazierPedestal", (0.0, 0.0, 12.05), 0.72, 0.62, 0.90, 8, m["cobble"], root, uv_meters=1.8)
    add_cylinder("BrazierBowl", (0.0, 0.0, 12.72), 0.48, 0.88, 0.52, 8, m["iron"], root, uv_meters=1.5)
    add_cylinder("BrazierRing", (0.0, 0.0, 12.96), 0.92, 0.92, 0.09, 8, m["bronze"], root, uv_meters=1.5)
    add_cylinder("BrazierEmbers", (0.0, 0.0, 12.92), 0.72, 0.65, 0.24, 8, m["ember"], root, uv_meters=1.2)
    add_cylinder("BrazierFlame1", (0.0, 0.0, 13.42), 0.52, 0.06, 0.95, 7, m["flame"], root, uv_meters=1.2)
    add_cylinder("BrazierFlame2", (0.18, -0.14, 13.30), 0.30, 0.04, 0.72, 6, m["flame"], root, (0.12, 0.14, 0.0), 1.2)

    export_glb("coastal_watchtower.glb")


# ---------------------------------------------------------------------------
# 3. MONOLITH CIRCLE (krąg 7 omszałych monolitów runicznych, R ~ 7.5 m)
# ---------------------------------------------------------------------------
def add_menhir(name: str, base_xy: tuple, height: float, w: float, d: float, yaw: float, tilt_rad: float, rng: random.Random, mats, parent):
    bm = bmesh.new()
    z_levels = [-1.6, 0.0, height * 0.35, height * 0.72, height * 0.92, height]
    scale_levels = [1.12, 1.04, 0.96, 0.82, 0.58, 0.22]
    n_sides = 7
    rings = []
    for li, (zl, sc) in enumerate(zip(z_levels, scale_levels)):
        ring = []
        for s in range(n_sides):
            ang = (2.0 * math.pi * s) / n_sides
            jitter = 1.0 + rng.uniform(-0.12, 0.12)
            rx = (w * 0.5) * sc * jitter
            ry = (d * 0.5) * sc * jitter
            vx = math.cos(ang) * rx
            vy = math.sin(ang) * ry
            # Lekkie asymetryczne ścięcie szczytu
            vz = zl + (rng.uniform(-0.18, 0.22) if li >= 4 else 0.0)
            ring.append(bm.verts.new((vx, vy, vz)))
        rings.append(ring)

    for li in range(len(rings) - 1):
        a, b = rings[li], rings[li + 1]
        for s in range(n_sides):
            ns = (s + 1) % n_sides
            bm.faces.new((a[s], a[ns], b[ns], b[s]))
    bm.faces.new(list(reversed(rings[0])))
    bm.faces.new(rings[-1])

    # Obrót w stronę środka + pochylenie + przesunięcie na okrąg
    mat_t = (
        Matrix.Translation((base_xy[0], base_xy[1], 0.0))
        @ Matrix.Rotation(yaw, 4, "Z")
        @ Matrix.Rotation(tilt_rad, 4, "X")
    )
    bmesh.ops.transform(bm, matrix=mat_t, verts=bm.verts)
    create_mesh_obj(name, bm, mats["runestone"], parent, 2.4)

    # Omszały kołnierz u podstawy
    add_cylinder(
        f"{name}_Moss",
        (base_xy[0], base_xy[1], 0.18),
        w * 0.68,
        w * 0.48,
        0.58,
        7,
        mats["moss"],
        parent,
        (0.0, 0.0, yaw),
        1.8,
    )

    # Subtelna wyryta runa na wewnętrznej ścianie (co drugi monolit lekko żarzy)
    if rng.random() < 0.55:
        inward = Vector((-math.sin(yaw), math.cos(yaw), 0.0)) * (d * 0.42)
        add_box(
            f"{name}_Rune",
            (base_xy[0] + inward.x, base_xy[1] + inward.y, height * 0.48),
            (0.16, 0.08, height * 0.34),
            mats["rune_glow"],
            parent,
            (tilt_rad, 0.0, yaw),
            1.0,
        )


def build_monolith_circle():
    root, m = new_scene_with_mats()
    rng = random.Random(7331)
    radius = 7.5
    heights = [4.9, 3.8, 5.4, 4.2, 5.1, 3.6, 4.6]

    for i in range(7):
        ang = (2.0 * math.pi * i) / 7.0 + rng.uniform(-0.08, 0.08)
        r = radius + rng.uniform(-0.45, 0.45)
        bx = math.cos(ang) * r
        by = math.sin(ang) * r
        # skieruj wewnętrzną ścianę do środka
        yaw = ang + math.pi * 0.5
        tilt = math.radians(rng.uniform(-9.0, 10.0))
        add_menhir(
            f"Monolith_{i}",
            (bx, by),
            heights[i],
            rng.uniform(1.15, 1.55),
            rng.uniform(0.72, 0.98),
            yaw,
            tilt,
            rng,
            m,
            root,
        )

    # Centralny kamień ofiarny (z fundamentem -1.2 m)
    add_cylinder("CenterAltarBase", (0.0, 0.0, -0.45), 2.15, 1.85, 1.55, 8, m["cliff"], root, uv_meters=2.4)
    add_cylinder("CenterAltarSlab", (0.0, 0.0, 0.42), 1.65, 1.55, 0.36, 8, m["runestone"], root, uv_meters=2.2)
    add_box("CenterMoss", (0.45, -0.35, 0.58), (0.85, 0.65, 0.14), m["moss"], root, (0.0, 0.0, 0.5), 1.6)

    # Kilka mniejszych omszałych głazów wokół środka
    for k in range(5):
        a = (2.0 * math.pi * k) / 5.0 + 0.4
        rr = 3.2 + rng.uniform(-0.4, 0.6)
        add_box(
            f"StoneScatter_{k}",
            (math.cos(a) * rr, math.sin(a) * rr, 0.10),
            (rng.uniform(0.6, 1.1), rng.uniform(0.5, 0.9), rng.uniform(0.45, 0.75)),
            m["cliff"],
            root,
            (rng.uniform(-0.15, 0.15), rng.uniform(-0.15, 0.15), a),
            1.8,
        )

    export_glb("monolith_circle.glb")


# ---------------------------------------------------------------------------
# 4. FORGOTTEN SHRINE (zapomniana omszała kapliczka ze schodkami, stelą i misą)
# ---------------------------------------------------------------------------
def build_forgotten_shrine():
    root, m = new_scene_with_mats()

    # Głęboki fundament (-2.0 m do 0.05 m)
    add_tapered_prism("Foundation", (0.0, 0.0), -2.0, 0.05, (5.8, 5.8), (5.2, 5.2), m["cliff"], root, 2.6)

    # 3 kamienne stopnie wejściowe od frontu (-Y) i platforma
    add_box("Tier1", (0.0, -0.10, 0.15), (4.8, 4.9, 0.30), m["cobble"], root, uv_meters=2.2)
    add_box("Tier2", (0.0, 0.20, 0.42), (4.1, 4.1, 0.28), m["cobble"], root, uv_meters=2.2)
    add_box("Tier3", (0.0, 0.50, 0.68), (3.4, 3.3, 0.26), m["stone"], root, uv_meters=2.2)

    # Ołtarz centralny
    add_box("AltarBase", (0.0, 0.35, 1.24), (2.05, 1.05, 0.92), m["stone"], root, uv_meters=2.0)
    add_box("AltarMensa", (0.0, 0.35, 1.76), (2.35, 1.28, 0.18), m["cobble"], root, uv_meters=2.0)

    # Rzeźbiona stela za ołtarzem (wys. ~4.2 m, łukowe zwieńczenie)
    bm_stela = bmesh.new()
    pts = [
        (-0.82, 0.80),
        (0.82, 0.80),
        (0.76, 3.25),
        (0.55, 3.85),
        (0.0, 4.22),
        (-0.55, 3.85),
        (-0.76, 3.25),
    ]
    y_front, y_back = 1.15, 1.62
    vf = [bm_stela.verts.new((px, y_front, pz)) for px, pz in pts]
    vb = [bm_stela.verts.new((px, y_back, pz)) for px, pz in pts]
    bm_stela.faces.new(vf)
    bm_stela.faces.new(list(reversed(vb)))
    for i in range(len(pts)):
        ni = (i + 1) % len(pts)
        bm_stela.faces.new((vf[i], vb[i], vb[ni], vf[ni]))
    create_mesh_obj("CarvedStela", bm_stela, m["runestone"], root, 2.0)

    # Subtelna runa/relief na steli
    add_box("StelaRelief", (0.0, 1.12, 2.65), (0.28, 0.08, 1.35), m["bronze"], root, uv_meters=1.4)
    add_box("StelaCross", (0.0, 1.11, 2.95), (0.78, 0.08, 0.18), m["bronze"], root, uv_meters=1.4)

    # Dwa boczne kamienne filarki z czapami
    for sx in (-1.38, 1.38):
        add_box(f"Pillar_{int(sx)}", (sx, 1.32, 1.68), (0.58, 0.58, 1.85), m["stone"], root, uv_meters=2.0)
        add_box(f"PillarCap_{int(sx)}", (sx, 1.32, 2.68), (0.72, 0.72, 0.22), m["cobble"], root, uv_meters=1.8)

    # Misa z żarem na ołtarzu
    add_cylinder("BowlStand", (0.0, 0.35, 1.94), 0.24, 0.18, 0.20, 8, m["bronze"], root, uv_meters=1.2)
    add_cylinder("BowlBody", (0.0, 0.35, 2.14), 0.22, 0.44, 0.24, 10, m["iron"], root, uv_meters=1.2)
    add_cylinder("BowlEmber", (0.0, 0.35, 2.24), 0.34, 0.28, 0.10, 8, m["ember"], root, uv_meters=1.0)
    add_cylinder("BowlFlame", (0.0, 0.35, 2.42), 0.18, 0.03, 0.32, 6, m["flame"], root, uv_meters=1.0)

    # Omszałe kamienie i kępy mchu
    for idx, (mx, my, mz, ms) in enumerate([
        (-1.45, 0.85, 0.84, (0.95, 0.80, 0.22)),
        (1.32, -0.45, 0.56, (1.10, 0.65, 0.18)),
        (-0.55, 1.35, 3.82, (0.75, 0.52, 0.16)),
        (1.85, 1.55, 0.32, (0.90, 0.85, 0.62)),
        (-1.95, -1.25, 0.25, (0.85, 0.75, 0.48)),
    ]):
        add_box(f"ShrineMoss_{idx}", (mx, my, mz), ms, m["moss"], root, (0.0, 0.0, idx * 0.4), 1.6)

    export_glb("forgotten_shrine.glb")


# ---------------------------------------------------------------------------
# 5. WOODEN ROWBOAT (drewniana łódź rybacka ~3.8 m, ławki i wiosła)
# ---------------------------------------------------------------------------
def build_wooden_rowboat():
    root, m = new_scene_with_mats()

    # Kadłub z 9 przekrojów wzdłuż osi Y (-1.90 rufa -> +1.90 dziób)
    # (y, half_width_top, half_width_bot, z_bot, z_top)
    stations = [
        (-1.90, 0.44, 0.24, 0.14, 0.64),
        (-1.55, 0.58, 0.35, 0.05, 0.58),
        (-1.05, 0.69, 0.45, 0.00, 0.54),
        (-0.45, 0.74, 0.49, -0.02, 0.52),
        (0.15, 0.73, 0.48, -0.02, 0.53),
        (0.75, 0.64, 0.40, 0.02, 0.56),
        (1.28, 0.44, 0.24, 0.08, 0.62),
        (1.68, 0.20, 0.08, 0.18, 0.70),
        (1.92, 0.03, 0.02, 0.30, 0.78),
    ]

    bm_hull = bmesh.new()
    outer_rings = []
    inner_rings = []
    wall = 0.065

    def make_profile(y, hw_t, hw_b, zb, zt, inset):
        hwt = max(0.01, hw_t - inset)
        hwb = max(0.01, hw_b - inset * 0.9)
        z_mid = (zb + zt) * 0.45
        hwm = (hwt + hwb) * 0.56
        zb_i = zb + inset * 0.85
        pts = [
            (-hwt, y, zt),
            (-hwm, y, z_mid),
            (-hwb, y, zb_i),
            (0.0, y, zb_i - 0.04),
            (hwb, y, zb_i),
            (hwm, y, z_mid),
            (hwt, y, zt),
        ]
        return [bm_hull.verts.new(p) for p in pts]

    for st in stations:
        outer_rings.append(make_profile(*st, 0.0))
        inner_rings.append(make_profile(*st, wall))

    n_pts = 7
    for i in range(len(stations) - 1):
        oa, ob = outer_rings[i], outer_rings[i + 1]
        ia, ib = inner_rings[i], inner_rings[i + 1]
        for k in range(n_pts - 1):
            # zewnętrzne poszycie
            bm_hull.faces.new((oa[k], oa[k + 1], ob[k + 1], ob[k]))
            # wewnętrzne poszycie
            bm_hull.faces.new((ia[k + 1], ia[k], ib[k], ib[k + 1]))
        # górna listwa burty (gunwale) lewa i prawa
        bm_hull.faces.new((oa[0], ob[0], ib[0], ia[0]))
        bm_hull.faces.new((oa[-1], ia[-1], ib[-1], ob[-1]))

    # Zamknięcie rufy (pawęż)
    o0, i0 = outer_rings[0], inner_rings[0]
    for k in range(n_pts - 1):
        bm_hull.faces.new((o0[k + 1], o0[k], i0[k], i0[k + 1]))
    # Wypełnienie pawęży
    bm_hull.faces.new(list(reversed(o0)))
    bm_hull.faces.new(i0)

    # Zamknięcie dziobu
    o_end, i_end = outer_rings[-1], inner_rings[-1]
    for k in range(n_pts - 1):
        bm_hull.faces.new((o_end[k], o_end[k + 1], i_end[k + 1], i_end[k]))

    create_mesh_obj("BoatHull", bm_hull, m["wood"], root, 1.6)

    # Kil pod dnem
    add_box("Keel", (0.0, -0.05, -0.06), (0.08, 3.25, 0.10), m["timber"], root, uv_meters=1.4)

    # 3 ławki (thwarts)
    for idx, (ly, lw, lz) in enumerate([
        (-1.25, 1.16, 0.36),
        (0.0, 1.36, 0.34),
        (1.05, 0.96, 0.38),
    ]):
        add_box(f"Bench_{idx}", (0.0, ly, lz), (lw, 0.28, 0.055), m["timber"], root, uv_meters=1.4)

    # Kratownica podłogowa
    for lx in (-0.22, 0.0, 0.22):
        add_box(f"FloorPlank_{lx:.2f}", (lx, -0.10, 0.08), (0.14, 2.25, 0.035), m["timber"], root, uv_meters=1.4)

    # Dulki żelazne na burtach
    for side in (-1.0, 1.0):
        add_cylinder(f"Oarlock_{int(side)}", (side * 0.71, -0.15, 0.58), 0.025, 0.035, 0.14, 6, m["iron"], root, uv_meters=0.8)

    # 2 wiosła spoczywające skośnie na ławkach
    for idx, (ox, oy, rot_z) in enumerate([(-0.22, -0.05, 0.11), (0.24, 0.08, -0.09)]):
        # drążek wiosła (długość ~2.45 m)
        add_cylinder(
            f"OarShaft_{idx}",
            (ox, oy, 0.42),
            0.024,
            0.022,
            2.45,
            6,
            m["timber"],
            root,
            (math.pi * 0.5, 0.0, rot_z),
            1.2,
        )
        # pióro wiosła
        bx = ox - math.sin(rot_z) * 1.12
        by = oy + math.cos(rot_z) * 1.12
        add_box(
            f"OarBlade_{idx}",
            (bx, by, 0.42),
            (0.14, 0.56, 0.024),
            m["wood"],
            root,
            (0.0, 0.0, rot_z),
            1.0,
        )

    # Mała skrzynka rybacka na rufie
    add_box("FishCrate", (-0.12, -1.48, 0.28), (0.42, 0.32, 0.26), m["timber"], root, (0.0, 0.0, 0.22), 1.2)

    export_glb("wooden_rowboat.glb")


def build_all():
    build_stone_bridge()
    build_coastal_watchtower()
    build_monolith_circle()
    build_forgotten_shrine()
    build_wooden_rowboat()
    print("WSZYSTKIE 5 MODELI LANDMARKÓW GOTOWE.")


if __name__ == "__main__":
    build_all()
