"""Generator 18 niskopoligonowych rekwizytów 3D PBR (.glb) dla wyspy Terra Incognita
(Echoes of Astoria, dark-fantasy). Każdy model ma:
- punkt początkowy (0, 0, 0) na podstawie (min Z == 0.0 w Blenderze -> Y == 0.0 w Godocie),
- realistyczną skalę dla gracza FPP 1.8 m,
- dokładnie jeden scalony Mesh z wieloma slotami materiałów PBR (idealny pod MultiMeshInstance3D),
- istniejące tekstury PBR projektu z assets/textures/ i assets/textures/terrain_v2/.
"""

import math
import os
import bpy
import bmesh
from mathutils import Matrix, Vector, Euler
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from smooth_shading import smooth_object  # noqa: E402

PROJECT_DIR = "/home/bartevsz/echoes-of-astoria"
TEX_DIR = os.path.join(PROJECT_DIR, "assets", "textures")
TEX_V2_DIR = os.path.join(TEX_DIR, "terrain_v2")
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "models", "props")
os.makedirs(OUT_DIR, exist_ok=True)


def make_pbr_mat(
    name: str,
    tex_prefix: str,
    from_v2: bool = False,
    metallic: float = 0.0,
    roughness: float = 0.78,
    tint: tuple = (1.0, 1.0, 1.0, 1.0),
    normal_strength: float = 1.0,
):
    """Buduje materiał Principled BSDF z tekstur projektu (assets/textures lub terrain_v2)."""
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nodes = mat.node_tree.nodes
    links = mat.node_tree.links
    bsdf = nodes.get("Principled BSDF")
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness

    if from_v2:
        alb_path = os.path.join(TEX_V2_DIR, f"{tex_prefix}_alb_ht.png")
        nrm_path = os.path.join(TEX_V2_DIR, f"{tex_prefix}_nrm_rgh.png")
        rgh_path = ""
    else:
        alb_path = os.path.join(TEX_DIR, f"{tex_prefix}_albedo.png")
        nrm_path = os.path.join(TEX_DIR, f"{tex_prefix}_normal.png")
        rgh_path = os.path.join(TEX_DIR, f"{tex_prefix}_roughness.png")

    if os.path.exists(alb_path):
        t_alb = nodes.new("ShaderNodeTexImage")
        t_alb.image = bpy.data.images.load(alb_path, check_existing=True)
        if tint != (1.0, 1.0, 1.0, 1.0):
            mix = nodes.new("ShaderNodeMix")
            mix.data_type = "RGBA"
            mix.blend_type = "MULTIPLY"
            mix.inputs["Factor"].default_value = 1.0
            mix.inputs[7].default_value = tint
            links.new(t_alb.outputs["Color"], mix.inputs[6])
            links.new(mix.outputs[2], bsdf.inputs["Base Color"])
        else:
            links.new(t_alb.outputs["Color"], bsdf.inputs["Base Color"])
    else:
        bsdf.inputs["Base Color"].default_value = tint

    if rgh_path and os.path.exists(rgh_path):
        t_rgh = nodes.new("ShaderNodeTexImage")
        t_rgh.image = bpy.data.images.load(rgh_path, check_existing=True)
        t_rgh.image.colorspace_settings.name = "Non-Color"
        links.new(t_rgh.outputs["Color"], bsdf.inputs["Roughness"])

    if os.path.exists(nrm_path):
        t_nrm = nodes.new("ShaderNodeTexImage")
        t_nrm.image = bpy.data.images.load(nrm_path, check_existing=True)
        t_nrm.image.colorspace_settings.name = "Non-Color"
        nmap = nodes.new("ShaderNodeNormalMap")
        nmap.inputs["Strength"].default_value = normal_strength
        links.new(t_nrm.outputs["Color"], nmap.inputs["Color"])
        links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])

    return mat


def make_emissive_mat(name: str, color_rgba: tuple, strength: float = 5.5):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = color_rgba
    bsdf.inputs["Roughness"].default_value = 0.35
    if "Emission Color" in bsdf.inputs:
        bsdf.inputs["Emission Color"].default_value = color_rgba
    if "Emission Strength" in bsdf.inputs:
        bsdf.inputs["Emission Strength"].default_value = strength
    return mat


class PropBuilder:
    """Buduje pojedynczy rekwizyt w jednym wspólnym BMesh z wieloma slotami materiałów."""

    def __init__(self, name: str):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        self.name = name
        self.bm = bmesh.new()
        self.materials = []
        self.mat_map = {}
        self.palette = self._build_palette()

    def _build_palette(self) -> dict:
        return {
            "dark_wood": make_pbr_mat("PropDarkAshWood", "dark_ash_wood", False, 0.0, 0.78, (0.95, 0.92, 0.88, 1.0)),
            "timber": make_pbr_mat("PropHamletTimber", "hamlet_timber", True, 0.0, 0.84, (1.05, 0.98, 0.90, 1.0)),
            "stone": make_pbr_mat("PropCastleStone", "castle_stone", True, 0.0, 0.88, (1.05, 1.05, 1.08, 1.0)),
            "runestone": make_pbr_mat("PropRunestone", "barrow_runestone", True, 0.0, 0.86, (1.08, 1.10, 1.12, 1.0)),
            "moss": make_pbr_mat("PropMossLichen", "moss_lichen", True, 0.0, 0.94, (0.92, 1.02, 0.85, 1.0), 0.8),
            "iron": make_pbr_mat("PropBlackenedIron", "blackened_iron", False, 0.85, 0.52),
            "steel": make_pbr_mat("PropForgedSteel", "forged_steel", False, 0.90, 0.36, (1.12, 1.14, 1.18, 1.0)),
            "bronze": make_pbr_mat("PropTarnishedBronze", "tarnished_bronze", False, 0.78, 0.48),
            "terracotta": make_pbr_mat("PropTerracotta", "tarnished_bronze", False, 0.06, 0.82, (0.95, 0.56, 0.36, 1.0), 0.7),
            "leather": make_pbr_mat("PropStitchedLeather", "stitched_leather", False, 0.0, 0.82, (1.05, 0.92, 0.76, 1.0)),
            "burlap": make_pbr_mat("PropBurlap", "dark_thatch", True, 0.0, 0.92, (1.28, 1.15, 0.90, 1.0), 0.85),
            "grain": make_pbr_mat("PropGrain", "dark_thatch", True, 0.0, 0.90, (1.45, 1.24, 0.78, 1.0), 0.6),
            "embers": make_emissive_mat("PropEmbers", (1.0, 0.34, 0.06, 1.0), 5.2),
            "brew": make_pbr_mat("PropBrew", "moss_lichen", True, 0.05, 0.22, (0.28, 0.38, 0.24, 1.0), 0.3),
        }

    def mat_idx(self, key: str) -> int:
        if key not in self.mat_map:
            self.mat_map[key] = len(self.materials)
            self.materials.append(self.palette[key])
        return self.mat_map[key]

    def _apply_geom(self, geom: dict, mat_key: str, matrix: Matrix):
        verts = [e for e in geom["verts"]]
        bmesh.ops.transform(self.bm, matrix=matrix, verts=verts)
        m_idx = self.mat_idx(mat_key)
        vert_set = set(verts)
        for f in self.bm.faces:
            if all(v in vert_set for v in f.verts):
                f.material_index = m_idx

    def add_box(self, center: tuple, size: tuple, mat_key: str, rot: tuple = (0.0, 0.0, 0.0)):
        res = bmesh.ops.create_cube(self.bm, size=1.0)
        m = (
            Matrix.Translation(center)
            @ Euler(rot, "XYZ").to_matrix().to_4x4()
            @ Matrix.Diagonal((size[0], size[1], size[2], 1.0))
        )
        self._apply_geom(res, mat_key, m)

    def add_cyl(
        self,
        center: tuple,
        r_bot: float,
        r_top: float,
        height: float,
        segs: int,
        mat_key: str,
        rot: tuple = (0.0, 0.0, 0.0),
        cap: bool = True,
    ):
        res = bmesh.ops.create_cone(
            self.bm,
            cap_ends=cap,
            cap_tris=False,
            segments=segs,
            radius1=r_bot,
            radius2=r_top,
            depth=height,
        )
        m = Matrix.Translation(center) @ Euler(rot, "XYZ").to_matrix().to_4x4()
        self._apply_geom(res, mat_key, m)

    def add_lathe(self, profile: list, segs: int, mat_key: str, offset: tuple = (0.0, 0.0, 0.0), rot: tuple = (0.0, 0.0, 0.0), cap_bot: bool = True, cap_top: bool = True):
        """Tworzy bryłę obrotową z listy (r, z) wzdłuż osi Z."""
        rings = []
        created_verts = []
        for r, z in profile:
            ring = []
            for i in range(segs):
                a = 2.0 * math.pi * i / segs
                v = self.bm.verts.new((math.cos(a) * r, math.sin(a) * r, z))
                ring.append(v)
                created_verts.append(v)
            rings.append(ring)

        m_idx = self.mat_idx(mat_key)
        for k in range(len(rings) - 1):
            r0, r1 = rings[k], rings[k + 1]
            for i in range(segs):
                j = (i + 1) % segs
                f = self.bm.faces.new((r0[i], r0[j], r1[j], r1[i]))
                f.material_index = m_idx
        if cap_bot and profile[0][0] > 1e-4:
            f = self.bm.faces.new(list(reversed(rings[0])))
            f.material_index = m_idx
        if cap_top and profile[-1][0] > 1e-4:
            f = self.bm.faces.new(rings[-1])
            f.material_index = m_idx

        m = Matrix.Translation(offset) @ Euler(rot, "XYZ").to_matrix().to_4x4()
        bmesh.ops.transform(self.bm, matrix=m, verts=created_verts)

    def add_sphere(self, center: tuple, radius: float, scale: tuple, mat_key: str, segs: int = 10, rings: int = 6, rot: tuple = (0.0, 0.0, 0.0)):
        res = bmesh.ops.create_uvsphere(self.bm, u_segments=segs, v_segments=rings, radius=radius)
        m = (
            Matrix.Translation(center)
            @ Euler(rot, "XYZ").to_matrix().to_4x4()
            @ Matrix.Diagonal((scale[0], scale[1], scale[2], 1.0))
        )
        self._apply_geom(res, mat_key, m)

    def add_ring(self, center: tuple, major_r: float, minor_r: float, major_segs: int, minor_segs: int, mat_key: str, rot: tuple = (0.0, 0.0, 0.0)):
        """Torus / obręcz w płaszczyźnie XY."""
        rings = []
        created_verts = []
        for i in range(major_segs):
            a = 2.0 * math.pi * i / major_segs
            ca, sa = math.cos(a), math.sin(a)
            ring = []
            for j in range(minor_segs):
                b = 2.0 * math.pi * j / minor_segs
                rr = major_r + math.cos(b) * minor_r
                zz = math.sin(b) * minor_r
                v = self.bm.verts.new((ca * rr, sa * rr, zz))
                ring.append(v)
                created_verts.append(v)
            rings.append(ring)
        m_idx = self.mat_idx(mat_key)
        for i in range(major_segs):
            ni = (i + 1) % major_segs
            for j in range(minor_segs):
                nj = (j + 1) % minor_segs
                f = self.bm.faces.new((rings[i][j], rings[ni][j], rings[ni][nj], rings[i][nj]))
                f.material_index = m_idx
        m = Matrix.Translation(center) @ Euler(rot, "XYZ").to_matrix().to_4x4()
        bmesh.ops.transform(self.bm, matrix=m, verts=created_verts)

    def export(self, filename: str, uv_scale: float = 1.2):
        # Wyrównanie podstawy dokładnie do Z = 0.0 (brak lewitacji i zakopania).
        if len(self.bm.verts) > 0:
            min_z = min(v.co.z for v in self.bm.verts)
            if abs(min_z) > 1e-4:
                bmesh.ops.transform(self.bm, matrix=Matrix.Translation((0.0, 0.0, -min_z)), verts=self.bm.verts)

        bmesh.ops.recalc_face_normals(self.bm, faces=self.bm.faces)
        uv_layer = self.bm.loops.layers.uv.verify()
        inv = 1.0 / max(uv_scale, 0.2)
        for f in self.bm.faces:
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

        mesh = bpy.data.meshes.new(self.name + "_Mesh")
        self.bm.to_mesh(mesh)
        self.bm.free()
        for mat in self.materials:
            mesh.materials.append(mat)
        obj = bpy.data.objects.new(self.name, mesh)
        bpy.context.collection.objects.link(obj)
        bpy.context.view_layer.objects.active = obj
        obj.select_set(True)

        # Gładko całość: walce i bryły obłe cieniowane gładko, narożniki >= 65° z fazką 1,2 cm.
        smooth_object(obj, bevel=0.012)

        path = os.path.join(OUT_DIR, filename)
        bpy.ops.export_scene.gltf(
            filepath=path,
            export_format="GLB",
            export_yup=True,
            export_apply=True,
            use_selection=True,
        )
        print(f"  [GLB] {filename} (verts={len(mesh.vertices)}, faces={len(mesh.polygons)}, mats={len(mesh.materials)})")


def build_barrel():
    b = PropBuilder("Barrel")
    # Pękaty korpus beczki (0.92 m wys.)
    profile = [
        (0.27, 0.00),
        (0.32, 0.20),
        (0.35, 0.46),
        (0.32, 0.72),
        (0.27, 0.92),
        (0.24, 0.92),
        (0.24, 0.87),
    ]
    b.add_lathe(profile, 12, "dark_wood")
    # 4 żelazne obręcze
    for z, r in [(0.11, 0.305), (0.31, 0.345), (0.61, 0.345), (0.81, 0.305)]:
        b.add_cyl((0.0, 0.0, z), r, r, 0.05, 12, "iron", cap=False)
    b.export("barrel.glb", 1.1)


def build_crate():
    b = PropBuilder("Crate")
    # Rdzeń skrzyni
    b.add_box((0.0, 0.0, 0.41), (0.74, 0.74, 0.74), "timber")
    # Zewnętrzna rama na 12 krawędziach
    d = 0.375
    t = 0.075
    for sx in (-d, d):
        for sy in (-d, d):
            b.add_box((sx, sy, 0.41), (t, t, 0.82), "dark_wood")
    for sz in (0.04, 0.78):
        for s in (-d, d):
            b.add_box((0.0, s, sz), (0.82, t, t), "dark_wood")
            b.add_box((s, 0.0, sz), (t, 0.82, t), "dark_wood")
    # Przekątne listwy wzmacniające na 4 bokach
    for s in (-0.37, 0.37):
        b.add_box((0.0, s, 0.41), (0.88, 0.04, 0.075), "dark_wood", (0.0, math.radians(45), 0.0))
        b.add_box((s, 0.0, 0.41), (0.04, 0.88, 0.075), "dark_wood", (math.radians(45), 0.0, 0.0))
    # Okucia narożne z żelaza
    for sx in (-0.39, 0.39):
        for sy in (-0.39, 0.39):
            for sz in (0.05, 0.77):
                b.add_box((sx, sy, sz), (0.09, 0.09, 0.09), "iron")
    b.export("crate.glb", 1.1)


def build_chest():
    b = PropBuilder("Chest")
    # Dolna skrzynia
    b.add_box((0.0, 0.0, 0.23), (1.02, 0.58, 0.46), "dark_wood")
    # Zaokrąglone wieko (połowa walca leżącego wzdłuż X)
    b.add_cyl((0.0, 0.0, 0.46), 0.285, 0.285, 1.02, 10, "dark_wood", (0.0, math.radians(90), 0.0))
    # 3 żelazne pasy okuć obejmujące korpus i wieko
    for x in (-0.46, 0.0, 0.46):
        b.add_box((x, 0.0, 0.23), (0.08, 0.62, 0.47), "iron")
        b.add_cyl((x, 0.0, 0.46), 0.305, 0.305, 0.08, 10, "iron", (0.0, math.radians(90), 0.0))
    # Dolna i środkowa listwa żelazna
    b.add_box((0.0, 0.0, 0.03), (1.06, 0.62, 0.06), "iron")
    b.add_box((0.0, 0.0, 0.45), (1.06, 0.62, 0.05), "iron")
    # Zamek z brązu z przodu i uchwyty po bokach
    b.add_box((0.0, -0.315, 0.42), (0.14, 0.04, 0.16), "bronze")
    for sx in (-0.53, 0.53):
        b.add_ring((sx, 0.0, 0.28), 0.07, 0.018, 8, 5, "bronze", (0.0, math.radians(90), 0.0))
    b.export("chest.glb", 1.0)


def build_wooden_bench():
    b = PropBuilder("WoodenBench")
    # Deski siedziska
    b.add_box((0.0, -0.09, 0.46), (1.72, 0.20, 0.055), "timber")
    b.add_box((0.0, 0.13, 0.46), (1.72, 0.20, 0.055), "timber")
    # Deski oparcia
    b.add_box((0.0, 0.28, 0.68), (1.70, 0.045, 0.14), "timber", (math.radians(-12), 0.0, 0.0))
    b.add_box((0.0, 0.32, 0.85), (1.70, 0.045, 0.14), "timber", (math.radians(-12), 0.0, 0.0))
    # Dwie boczne ramy nóg i wsporniki oparcia
    for sx in (-0.68, 0.68):
        b.add_box((sx, -0.18, 0.23), (0.09, 0.09, 0.46), "dark_wood", (math.radians(8), 0.0, 0.0))
        b.add_box((sx, 0.18, 0.23), (0.09, 0.09, 0.46), "dark_wood", (math.radians(-8), 0.0, 0.0))
        b.add_box((sx, 0.0, 0.41), (0.08, 0.48, 0.07), "dark_wood")
        b.add_box((sx, 0.27, 0.68), (0.075, 0.075, 0.52), "dark_wood", (math.radians(-12), 0.0, 0.0))
    # Dolna belka łącząca nogi
    b.add_box((0.0, 0.0, 0.18), (1.42, 0.07, 0.07), "dark_wood")
    b.export("wooden_bench.glb", 1.2)


def build_stone_bench():
    b = PropBuilder("StoneBench")
    # Masywne kamienne nogi z cokołem
    for sx in (-0.70, 0.70):
        b.add_box((sx, 0.0, 0.05), (0.28, 0.62, 0.10), "stone")
        b.add_box((sx, 0.0, 0.26), (0.20, 0.50, 0.34), "stone")
        b.add_box((sx, 0.0, 0.44), (0.26, 0.58, 0.06), "stone")
    # Płyta siedziska
    b.add_box((0.0, 0.0, 0.50), (1.82, 0.60, 0.11), "stone")
    # Rzeźbione oparcie z kolumienkami i gzymsem
    b.add_box((0.0, 0.24, 0.74), (1.72, 0.10, 0.40), "stone")
    for sx in (-0.80, -0.27, 0.27, 0.80):
        b.add_box((sx, 0.20, 0.75), (0.11, 0.14, 0.44), "stone")
    b.add_box((0.0, 0.23, 0.96), (1.80, 0.18, 0.09), "stone")
    # Boczne podłokietniki
    for sx in (-0.84, 0.84):
        b.add_box((sx, 0.02, 0.65), (0.12, 0.52, 0.22), "stone")
    # Plamy mchu na oparciu i siedzisku
    b.add_box((-0.42, 0.23, 1.01), (0.48, 0.14, 0.03), "moss")
    b.add_box((0.46, -0.05, 0.56), (0.42, 0.28, 0.025), "moss")
    b.export("stone_bench.glb", 1.3)


def build_grain_sacks():
    b = PropBuilder("GrainSacks")
    # Dwa leżące worki w podstawie
    b.add_sphere((-0.18, 0.05, 0.18), 0.36, (1.15, 0.78, 0.52), "burlap", 10, 6, (0.0, 0.0, 0.2))
    b.add_sphere((-0.14, 0.02, 0.44), 0.34, (1.10, 0.75, 0.50), "burlap", 10, 6, (0.0, 0.0, -0.15))
    # Trzeci stojący, lekko oparty worek
    b.add_sphere((0.32, -0.06, 0.30), 0.30, (0.85, 0.80, 1.15), "burlap", 10, 6, (0.12, -0.18, 0.3))
    # Zawiązana szyjka stojącego worka + sznurek
    b.add_cyl((0.26, -0.08, 0.63), 0.12, 0.06, 0.12, 8, "burlap", (0.12, -0.18, 0.0))
    b.add_cyl((0.25, -0.09, 0.68), 0.06, 0.11, 0.09, 8, "burlap", (0.12, -0.18, 0.0))
    b.add_ring((0.26, -0.08, 0.64), 0.075, 0.02, 8, 5, "leather", (0.12, -0.18, 0.0))
    # Kopczyk wysypanego ziarna na ziemi
    b.add_cyl((0.08, -0.34, 0.035), 0.26, 0.04, 0.07, 10, "grain")
    b.export("grain_sacks.glb", 0.9)


def build_firewood_pile():
    b = PropBuilder("FirewoodPile")
    # Piramida polan (4 warstwy: 5, 4, 3, 2)
    rows = [
        (0.09, [-0.40, -0.20, 0.00, 0.20, 0.40]),
        (0.24, [-0.30, -0.10, 0.10, 0.30]),
        (0.39, [-0.20, 0.00, 0.20]),
        (0.53, [-0.10, 0.10]),
    ]
    idx = 0
    for z, xs in rows:
        for x in xs:
            idx += 1
            jitter_y = ((idx * 37) % 11 - 5) * 0.012
            jitter_z = ((idx * 19) % 7 - 3) * 0.006
            length = 0.82 + ((idx * 23) % 5) * 0.03
            r = 0.082 + ((idx * 13) % 3) * 0.008
            # Kora na zewnątrz (bok walca) + jasne przekroje drewna
            b.add_cyl((x, jitter_y, z + jitter_z), r, r * 0.94, length, 7, "dark_wood", (math.radians(90), 0.0, jitter_y * 0.6))
            b.add_cyl((x, jitter_y - length * 0.49, z + jitter_z), r * 0.86, r * 0.86, 0.03, 7, "timber", (math.radians(90), 0.0, 0.0))
            b.add_cyl((x, jitter_y + length * 0.49, z + jitter_z), r * 0.82, r * 0.82, 0.03, 7, "timber", (math.radians(90), 0.0, 0.0))
    b.export("firewood_pile.glb", 0.9)


def build_stone_brazier():
    b = PropBuilder("StoneBrazier")
    # Kamienna misa na postumencie (0.88 m wys.)
    profile = [
        (0.42, 0.00),
        (0.42, 0.10),
        (0.34, 0.16),
        (0.24, 0.24),
        (0.22, 0.42),
        (0.30, 0.50),
        (0.50, 0.66),
        (0.54, 0.78),
        (0.52, 0.86),
        (0.44, 0.86),
        (0.38, 0.68),
    ]
    b.add_lathe(profile, 10, "stone")
    # Żelazna obręcz i ruszt
    b.add_ring((0.0, 0.0, 0.77), 0.535, 0.025, 10, 5, "iron")
    # Żarzące się węgle w misie
    b.add_sphere((0.0, 0.0, 0.74), 0.40, (1.0, 1.0, 0.35), "embers", 10, 5)
    for ang in (0.4, 1.8, 3.3, 4.9):
        b.add_box((math.cos(ang) * 0.18, math.sin(ang) * 0.18, 0.82), (0.14, 0.11, 0.09), "iron", (0.3, 0.4, ang))
    b.export("stone_brazier.glb", 1.1)


def build_runestone():
    b = PropBuilder("Runestone")
    # Główny obelisk runiczny (1.76 m wys.) — zwężający się, lekko asymetryczny
    profile = [
        (0.44, 0.00),
        (0.46, 0.35),
        (0.42, 0.95),
        (0.34, 1.45),
        (0.18, 1.72),
        (0.06, 1.78),
    ]
    b.add_lathe(profile, 7, "runestone")
    # Spłaszczenie w osi Y (płyta kamienna) przez skalowanie wierzchołków
    for v in b.bm.verts:
        v.co.y *= 0.56
        v.co.x += math.sin(v.co.z * 2.1) * 0.04
    # Cokół i kamienie przy podstawie + mech
    b.add_sphere((-0.26, 0.06, 0.12), 0.22, (1.2, 0.9, 0.6), "stone", 7, 4)
    b.add_sphere((0.28, -0.08, 0.10), 0.20, (1.1, 0.85, 0.55), "moss", 7, 4)
    b.add_sphere((-0.18, 0.14, 1.15), 0.16, (0.9, 0.6, 1.3), "moss", 6, 4)
    b.export("runestone.glb", 1.2)


def build_wheelbarrow():
    b = PropBuilder("Wheelbarrow")
    # Przednie koło (promień 0.24 m, środek Y = -0.60, Z = 0.24)
    wy = -0.58
    wz = 0.24
    b.add_ring((0.0, wy, wz), 0.23, 0.03, 12, 5, "dark_wood", (0.0, math.radians(90), 0.0))
    b.add_ring((0.0, wy, wz), 0.255, 0.012, 12, 4, "iron", (0.0, math.radians(90), 0.0))
    b.add_cyl((0.0, wy, wz), 0.055, 0.055, 0.12, 8, "iron", (0.0, math.radians(90), 0.0))
    for i in range(6):
        ang = i * math.pi / 3.0
        b.add_box((0.0, wy, wz), (0.03, 0.44, 0.03), "timber", (ang, 0.0, 0.0))
    # Dwie długie rączki / płozy
    for sx in (-0.23, 0.23):
        b.add_box((sx, 0.12, 0.39), (0.055, 1.58, 0.055), "dark_wood", (math.radians(12), 0.0, 0.0))
    # Tylne nogi opierające się na ziemi (Z = 0)
    for sx in (-0.23, 0.23):
        b.add_box((sx, 0.34, 0.21), (0.055, 0.06, 0.44), "dark_wood", (math.radians(-10), 0.0, 0.0))
    # Skrzynia taczki (spód + 4 nachylone burty)
    b.add_box((0.0, -0.02, 0.44), (0.52, 0.72, 0.045), "timber", (math.radians(8), 0.0, 0.0))
    for sx, tilt in ((-0.28, -0.22), (0.28, 0.22)):
        b.add_box((sx, -0.02, 0.58), (0.045, 0.76, 0.30), "timber", (math.radians(8), tilt, 0.0))
    b.add_box((0.0, -0.39, 0.56), (0.58, 0.045, 0.32), "timber", (math.radians(-22), 0.0, 0.0))
    b.add_box((0.0, 0.33, 0.62), (0.56, 0.045, 0.28), "timber", (math.radians(18), 0.0, 0.0))
    b.export("wheelbarrow.glb", 1.1)


def build_anvil_stump():
    b = PropBuilder("AnvilStump")
    # Masywny pień kowalski (0.56 m wys.) z rozszerzoną podstawą i żelazną obręczą
    b.add_cyl((0.0, 0.0, 0.28), 0.38, 0.30, 0.56, 10, "dark_wood")
    b.add_cyl((0.0, 0.0, 0.555), 0.29, 0.29, 0.02, 10, "timber")
    b.add_cyl((0.0, 0.0, 0.45), 0.325, 0.325, 0.05, 10, "iron", cap=False)
    # Kowadło na pniu (od Z = 0.56 do 0.92)
    b.add_box((0.0, 0.0, 0.60), (0.40, 0.26, 0.08), "iron")  # stopa
    b.add_box((0.0, 0.0, 0.70), (0.26, 0.16, 0.14), "iron")  # talia
    b.add_box((0.0, 0.0, 0.83), (0.48, 0.22, 0.13), "iron")  # główny blok
    b.add_box((0.0, 0.0, 0.90), (0.49, 0.225, 0.03), "steel")  # stalowa gładź
    # Róg kowadła (+X) i piętka (-X)
    b.add_cyl((0.38, 0.0, 0.84), 0.095, 0.02, 0.30, 8, "iron", (0.0, math.radians(90), 0.0))
    b.add_box((-0.30, 0.0, 0.85), (0.16, 0.18, 0.08), "iron")
    b.export("anvil_stump.glb", 1.0)


def build_chopping_block():
    b = PropBuilder("ChoppingBlock")
    # Pień do rąbania drewna (0.64 m wys.)
    b.add_cyl((0.0, 0.0, 0.32), 0.36, 0.29, 0.64, 10, "dark_wood")
    b.add_cyl((0.0, 0.0, 0.635), 0.28, 0.28, 0.02, 10, "timber")
    # Korzenie przy ziemi
    for i in range(4):
        a = i * math.pi * 0.5 + 0.35
        b.add_box((math.cos(a) * 0.33, math.sin(a) * 0.33, 0.08), (0.18, 0.12, 0.16), "dark_wood", (0.0, 0.0, a))
    # Siekiera wbita w pień pod kątem
    b.add_box((-0.02, 0.0, 0.69), (0.18, 0.035, 0.16), "steel", (0.0, math.radians(-22), 0.0))
    b.add_box((-0.08, 0.0, 0.73), (0.07, 0.06, 0.09), "iron", (0.0, math.radians(-22), 0.0))
    b.add_box((0.18, 0.0, 0.86), (0.66, 0.045, 0.055), "dark_wood", (0.0, math.radians(-28), 0.0))
    b.export("chopping_block.glb", 1.0)


def build_cart_wheel():
    b = PropBuilder("CartWheel")
    # Koło wozu stojące lekko ukośnie (średnica 1.14 m)
    r = 0.55
    cy = 0.0
    cz = 0.57
    b.add_ring((0.0, cy, cz), r, 0.055, 16, 6, "dark_wood", (math.radians(90), 0.0, 0.0))
    b.add_ring((0.0, cy, cz), r + 0.048, 0.018, 16, 5, "iron", (math.radians(90), 0.0, 0.0))
    # Piasta centralna
    b.add_cyl((0.0, cy, cz), 0.11, 0.095, 0.26, 10, "dark_wood", (math.radians(90), 0.0, 0.0))
    b.add_cyl((0.0, cy, cz), 0.118, 0.118, 0.06, 10, "iron", (math.radians(90), 0.0, 0.0), cap=False)
    # 10 szprych
    for i in range(10):
        ang = i * (2.0 * math.pi / 10.0)
        b.add_box((math.cos(ang) * 0.28, cy, cz + math.sin(ang) * 0.28), (0.48, 0.04, 0.045), "timber", (0.0, -ang, 0.0))
    b.export("cart_wheel.glb", 1.1)


def build_signpost():
    b = PropBuilder("Signpost")
    # Główny słupek (2.25 m wys.) + kamienna podstawa
    b.add_cyl((0.0, 0.0, 0.10), 0.24, 0.18, 0.20, 7, "stone")
    b.add_box((0.0, 0.0, 1.12), (0.15, 0.15, 2.24), "dark_wood")
    # 3 tabliczki-drogowskazy
    signs = [
        (1.94, 0.22, 0.0, 0.0),
        (1.66, -0.20, 0.0, math.radians(15)),
        (1.38, 0.18, 0.0, math.radians(-18)),
    ]
    for z, x_off, _, yaw in signs:
        b.add_box((x_off, -0.09, z), (0.86, 0.04, 0.20), "timber", (0.0, 0.0, yaw))
        # Grot tabliczki
        tip_x = x_off + (0.45 if x_off >= 0 else -0.45)
        b.add_box((tip_x, -0.09, z), (0.14, 0.04, 0.14), "timber", (0.0, math.radians(45), yaw))
        b.add_box((0.0, -0.11, z), (0.09, 0.02, 0.09), "iron")
    b.export("signpost.glb", 1.2)


def build_wooden_fence():
    b = PropBuilder("WoodenFence")
    # Dwa słupki (rozstaw 2.10 m, wys. 1.15 m)
    for sx in (-1.05, 1.05):
        b.add_box((sx, 0.0, 0.57), (0.15, 0.15, 1.14), "dark_wood")
        b.add_cyl((sx, 0.0, 1.17), 0.10, 0.02, 0.08, 4, "dark_wood", (0.0, 0.0, math.radians(45)))
    # 3 poziome żerdzie
    for z in (0.28, 0.62, 0.94):
        b.add_box((0.0, 0.0, z), (2.38, 0.065, 0.11), "timber")
        for sx in (-1.05, 1.05):
            b.add_box((sx, -0.085, z), (0.06, 0.025, 0.06), "iron")
    b.export("wooden_fence.glb", 1.4)


def build_cauldron():
    b = PropBuilder("Cauldron")
    # Pękaty żeliwny kocioł na 3 nóżkach (wys. 0.64 m)
    profile = [
        (0.18, 0.09),
        (0.38, 0.18),
        (0.45, 0.36),
        (0.39, 0.54),
        (0.44, 0.62),
        (0.41, 0.64),
        (0.35, 0.55),
    ]
    b.add_lathe(profile, 12, "iron")
    # 3 nóżki stojące na Z = 0
    for i in range(3):
        a = i * (2.0 * math.pi / 3.0)
        b.add_cyl((math.cos(a) * 0.24, math.sin(a) * 0.24, 0.08), 0.045, 0.06, 0.16, 6, "iron", (math.sin(a) * 0.2, -math.cos(a) * 0.2, 0.0))
    # Dwa uchwyty po bokach
    for sx in (-0.44, 0.44):
        b.add_ring((sx, 0.0, 0.50), 0.075, 0.018, 8, 5, "bronze", (math.radians(90), 0.0, 0.0))
    # Powierzchnia wywaru wewnątrz
    b.add_cyl((0.0, 0.0, 0.53), 0.35, 0.35, 0.02, 12, "brew")
    b.export("cauldron.glb", 1.0)


def build_weapon_rack():
    b = PropBuilder("WeaponRack")
    # Drewniany stojak (szer. 1.42 m, wys. 1.24 m; broń do 1.78 m)
    for sx in (-0.64, 0.64):
        b.add_box((sx, 0.0, 0.04), (0.10, 0.54, 0.08), "dark_wood")  # stopa
        b.add_box((sx, 0.04, 0.60), (0.09, 0.10, 1.18), "dark_wood")  # pionowy słupek
        b.add_box((sx, -0.14, 0.24), (0.07, 0.32, 0.07), "dark_wood", (math.radians(45), 0.0, 0.0))
    # Dolna półka i górna belka z wycięciami
    b.add_box((0.0, -0.04, 0.16), (1.38, 0.22, 0.07), "timber")
    b.add_box((0.0, 0.04, 1.08), (1.42, 0.10, 0.09), "timber")
    # 1. Halabarda (x = -0.42)
    b.add_cyl((-0.42, -0.02, 0.96), 0.024, 0.022, 1.66, 6, "dark_wood", (math.radians(5), 0.0, 0.0))
    b.add_box((-0.34, -0.06, 1.56), (0.18, 0.025, 0.24), "steel")
    b.add_cyl((-0.42, -0.07, 1.82), 0.028, 0.004, 0.22, 4, "steel")
    # 2. Włócznia (x = -0.14)
    b.add_cyl((-0.14, -0.02, 0.94), 0.022, 0.020, 1.58, 6, "timber", (math.radians(5), 0.0, 0.0))
    b.add_cyl((-0.14, -0.07, 1.78), 0.036, 0.004, 0.26, 4, "steel")
    # 3. Miecz dwuręczny (x = 0.16)
    b.add_box((0.16, -0.02, 0.72), (0.055, 0.018, 0.96), "steel", (math.radians(6), 0.0, 0.0))
    b.add_box((0.16, -0.05, 1.20), (0.28, 0.035, 0.04), "bronze")
    b.add_cyl((0.16, -0.06, 1.34), 0.022, 0.020, 0.24, 6, "leather")
    b.add_sphere((0.16, -0.06, 1.47), 0.035, (1.0, 1.0, 1.0), "bronze", 6, 4)
    # 4. Krótki miecz (x = 0.44)
    b.add_box((0.44, -0.02, 0.62), (0.05, 0.016, 0.76), "steel", (math.radians(6), 0.0, 0.0))
    b.add_box((0.44, -0.04, 1.00), (0.22, 0.03, 0.035), "iron")
    b.add_cyl((0.44, -0.05, 1.12), 0.02, 0.018, 0.20, 6, "leather")
    b.export("weapon_rack.glb", 1.1)


def build_amphora():
    b = PropBuilder("Amphora")
    # Klasyczna amfora gliniana (0.82 m wys.)
    profile = [
        (0.14, 0.00),
        (0.16, 0.05),
        (0.13, 0.10),
        (0.24, 0.26),
        (0.29, 0.44),
        (0.23, 0.60),
        (0.12, 0.68),
        (0.11, 0.76),
        (0.16, 0.81),
        (0.13, 0.82),
        (0.10, 0.74),
    ]
    b.add_lathe(profile, 12, "terracotta")
    # Dwa wygięte ucha po bokach
    for sx in (-1.0, 1.0):
        b.add_ring((sx * 0.17, 0.0, 0.65), 0.095, 0.022, 10, 5, "terracotta", (math.radians(90), 0.0, 0.0))
    b.export("amphora.glb", 0.9)


def build_all():
    builders = [
        build_barrel,
        build_crate,
        build_chest,
        build_wooden_bench,
        build_stone_bench,
        build_grain_sacks,
        build_firewood_pile,
        build_stone_brazier,
        build_runestone,
        build_wheelbarrow,
        build_anvil_stump,
        build_chopping_block,
        build_cart_wheel,
        build_signpost,
        build_wooden_fence,
        build_cauldron,
        build_weapon_rack,
        build_amphora,
    ]
    for fn in builders:
        fn()
    print(f"WSZYSTKIE {len(builders)} REKWIZYTÓW 3D WYGENEROWANE W {OUT_DIR}.")


if __name__ == "__main__":
    build_all()
