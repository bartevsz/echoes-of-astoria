import math
import os
import bpy
from mathutils import Euler, Matrix, Quaternion, Vector

PROJECT_DIR = "/home/bartevsz/echoes-of-astoria"
MODELS_DIR = os.path.join(PROJECT_DIR, "assets", "models")
TEX_DIR = os.path.join(PROJECT_DIR, "assets", "textures")
UAL1_PATH = os.path.join(MODELS_DIR, "AnimationLibrary_Godot_Standard.glb")

os.makedirs(MODELS_DIR, exist_ok=True)
os.makedirs(TEX_DIR, exist_ok=True)


def make_procedural_texture(filename: str, base_rgb: tuple, noise_amp: float, stripe_axis: int = 1) -> str:
    path = os.path.join(TEX_DIR, filename)
    size = 64
    img = bpy.data.images.new(name=filename, width=size, height=size, alpha=False)
    pixels = [1.0] * (size * size * 4)
    for y in range(size):
        for x in range(size):
            coord = y if stripe_axis == 1 else x
            grain = math.sin(coord * 0.55) * 0.5 + math.cos((x * 13 + y * 7) * 0.37) * 0.5
            delta = grain * noise_amp
            idx = (y * size + x) * 4
            pixels[idx + 0] = max(0.0, min(1.0, base_rgb[0] + delta))
            pixels[idx + 1] = max(0.0, min(1.0, base_rgb[1] + delta))
            pixels[idx + 2] = max(0.0, min(1.0, base_rgb[2] + delta))
            pixels[idx + 3] = 1.0
    img.pixels[:] = pixels
    img.filepath_raw = path
    img.file_format = "PNG"
    img.save()
    return path


def make_pbr_material(name: str, tex_path: str, metallic: float, roughness: float):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nodes = mat.node_tree.nodes
    links = mat.node_tree.links
    bsdf = nodes.get("Principled BSDF")
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    tex_node = nodes.new("ShaderNodeTexImage")
    tex_node.image = bpy.data.images.load(tex_path, check_existing=True)
    links.new(tex_node.outputs["Color"], bsdf.inputs["Base Color"])
    return mat


def add_box_part(name: str, size_xyz: tuple, loc_xyz: tuple, mat, parent=None, bevel_top: float = 1.0):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=loc_xyz)
    obj = bpy.context.active_object
    obj.name = name
    mesh = obj.data
    sx, sy, sz = size_xyz
    for v in mesh.vertices:
        top_scale = bevel_top if v.co.y > 0.0 else 1.0
        v.co.x *= sx * top_scale
        v.co.y *= sy
        v.co.z *= sz * top_scale
    mesh.materials.append(mat)
    if parent is not None:
        obj.parent = parent
    return obj


def add_axe_blade_mesh(name: str, loc_xyz: tuple, mat, parent=None):
    """Ostrze topora skierowane ściśle w stronę -Z (przód ruchu/ciosu w Godot glTF)."""
    mesh = bpy.data.meshes.new(name + "_mesh")
    # W Blenderze przed eksportem glTF (+Y -> +Z_godot lub z +Y_up=True: Blender (X, -Z, Y) -> glTF (X, Y, -Z)?
    # Uwaga: Blender glTF exporter z export_yup=True mapuje:
    #   Blender +X -> glTF +X
    #   Blender +Z -> glTF +Y (wzdłuż osi rękojeści w górę)
    #   Blender +Y -> glTF -Z (przód w Godot!)
    # Zbudujmy wszystkie bronie w konwencji:
    #   Blender +Z -> glTF +Y (oś wzdłuż broni od głowicy do sztychu)
    #   Blender +Y -> glTF -Z (kierunek ostrza / przód zamachu w Godot!)
    verts = [
        # Obuch przy drzewcu (tył, Blender -Y -> Godot +Z)
        (-0.014, -0.055, -0.06),
        ( 0.014, -0.055, -0.06),
        ( 0.014, -0.055,  0.07),
        (-0.014, -0.055,  0.07),
        # Szyjka ostrza (środek, Blender +Y)
        (-0.011,  0.080, -0.07),
        ( 0.011,  0.080, -0.07),
        ( 0.011,  0.080,  0.09),
        (-0.011,  0.080,  0.09),
        # Krawędź tnąca brodatego topora (przód, Blender +Y = +0.23 -> Godot -Z!)
        ( 0.000,  0.220, -0.14),
        ( 0.000,  0.240,  0.01),
        ( 0.000,  0.215,  0.13),
    ]
    faces = [
        (0, 1, 2, 3),
        (0, 4, 5, 1),
        (3, 2, 6, 7),
        (1, 5, 6, 2),
        (0, 3, 7, 4),
        # Prawa płaszczyzna szlifu ostrza
        (5, 8, 9),
        (5, 9, 6),
        (6, 9, 10),
        # Lewa płaszczyzna szlifu ostrza
        (4, 9, 8),
        (4, 7, 9),
        (7, 10, 9),
        # Dolna i górna krawędź ostrza
        (4, 8, 5),
        (7, 6, 10),
    ]
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    mesh.materials.append(mat)
    obj = bpy.data.objects.new(name, mesh)
    obj.location = loc_xyz
    bpy.context.collection.objects.link(obj)
    if parent is not None:
        obj.parent = parent
    return obj


def add_blade_prism(name: str, width_y: float, thick_x: float, length_z: float, base_z: float, mat, parent=None):
    """Ostrze miecza/sztyletu wzdłuż Blender +Z (Godot +Y), krawędź tnąca w Blender +Y/-Y (Godot -Z/+Z)."""
    mesh = bpy.data.meshes.new(name + "_mesh")
    hw = width_y * 0.5
    ht = thick_x * 0.5
    z0 = base_z
    z_mid = base_z + length_z * 0.82
    z_tip = base_z + length_z
    verts = [
        # Nasada ostrza
        ( 0.0,  hw, z0),
        (  ht, 0.0, z0),
        ( 0.0, -hw, z0),
        ( -ht, 0.0, z0),
        # Zwężenie przed sztychem
        ( 0.0,  hw * 0.68, z_mid),
        (  ht * 0.65, 0.0, z_mid),
        ( 0.0, -hw * 0.68, z_mid),
        ( -ht * 0.65, 0.0, z_mid),
        # Sztych
        ( 0.0, 0.0, z_tip),
    ]
    faces = [
        (0, 1, 5, 4),
        (1, 2, 6, 5),
        (2, 3, 7, 6),
        (3, 0, 4, 7),
        (4, 5, 8),
        (5, 6, 8),
        (6, 7, 8),
        (7, 4, 8),
        (3, 2, 1, 0),
    ]
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    mesh.materials.append(mat)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    if parent is not None:
        obj.parent = parent
    return obj


def add_marker(name: str, loc_xyz: tuple, parent):
    empty = bpy.data.objects.new(name, None)
    empty.empty_display_size = 0.05
    empty.location = loc_xyz
    bpy.context.collection.objects.link(empty)
    empty.parent = parent
    return empty


def add_shaft(name: str, sx: float, sy: float, sz: float, loc_xyz: tuple, mat, parent):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=loc_xyz)
    obj = bpy.context.active_object
    obj.name = name
    for v in obj.data.vertices:
        v.co.x *= sx
        v.co.y *= sy
        v.co.z *= sz
    obj.data.materials.append(mat)
    obj.parent = parent
    return obj


def export_clean_glb(filepath: str):
    bpy.ops.export_scene.gltf(
        filepath=filepath,
        export_format="GLB",
        export_yup=True,
        export_apply=True,
    )


def build_all_weapons(iron_path: str, wood_path: str, leather_path: str):
    # 1. Sztylet (ID 1)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    iron = make_pbr_material("DarkIron", iron_path, 0.82, 0.38)
    leather = make_pbr_material("WornLeather", leather_path, 0.05, 0.78)
    root = bpy.data.objects.new("DaggerRoot", None)
    bpy.context.collection.objects.link(root)
    add_shaft("Pommel", 0.026, 0.030, 0.024, (0.0, 0.0, -0.075), iron, root)
    add_shaft("Grip", 0.020, 0.026, 0.115, (0.0, 0.0, -0.005), leather, root)
    add_shaft("Crossguard", 0.022, 0.110, 0.018, (0.0, 0.0, 0.060), iron, root)
    add_blade_prism("Blade", 0.040, 0.012, 0.270, 0.068, iron, root)
    add_marker("GripRight", (0.0, 0.0, 0.0), root)
    add_marker("BladeBase", (0.0, 0.0, 0.070), root)
    add_marker("BladeTip", (0.0, 0.0, 0.338), root)
    export_clean_glb(os.path.join(MODELS_DIR, "dagger.glb"))

    # 2. Miecz 1H (ID 2)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    iron = make_pbr_material("DarkIron", iron_path, 0.85, 0.35)
    leather = make_pbr_material("WornLeather", leather_path, 0.05, 0.78)
    root = bpy.data.objects.new("Sword1HRoot", None)
    bpy.context.collection.objects.link(root)
    add_shaft("Pommel", 0.034, 0.040, 0.034, (0.0, 0.0, -0.105), iron, root)
    add_shaft("Grip", 0.024, 0.032, 0.160, (0.0, 0.0, -0.010), leather, root)
    add_shaft("Crossguard", 0.026, 0.210, 0.022, (0.0, 0.0, 0.080), iron, root)
    add_blade_prism("Blade", 0.056, 0.015, 0.760, 0.090, iron, root)
    add_marker("GripRight", (0.0, 0.0, 0.0), root)
    add_marker("BladeBase", (0.0, 0.0, 0.092), root)
    add_marker("BladeTip", (0.0, 0.0, 0.850), root)
    export_clean_glb(os.path.join(MODELS_DIR, "sword_1h.glb"))

    # 3. Miecz 2H (ID 3) — dwa punkty chwytu: GripRight i GripLeft
    bpy.ops.wm.read_factory_settings(use_empty=True)
    iron = make_pbr_material("DarkIron", iron_path, 0.86, 0.34)
    leather = make_pbr_material("WornLeather", leather_path, 0.05, 0.78)
    root = bpy.data.objects.new("Sword2HRoot", None)
    bpy.context.collection.objects.link(root)
    add_shaft("Pommel", 0.042, 0.048, 0.044, (0.0, 0.0, -0.255), iron, root)
    add_shaft("Grip", 0.028, 0.036, 0.330, (0.0, 0.0, -0.070), leather, root)
    add_shaft("Crossguard", 0.032, 0.320, 0.028, (0.0, 0.0, 0.108), iron, root)
    add_shaft("Ricasso", 0.024, 0.058, 0.110, (0.0, 0.0, 0.175), leather, root)
    add_blade_prism("Blade", 0.072, 0.018, 1.040, 0.225, iron, root)
    add_marker("GripRight", (0.0, 0.0, 0.0), root)
    add_marker("GripLeft", (0.0, 0.0, -0.170), root)
    add_marker("BladeBase", (0.0, 0.0, 0.125), root)
    add_marker("BladeTip", (0.0, 0.0, 1.265), root)
    export_clean_glb(os.path.join(MODELS_DIR, "sword_2h.glb"))

    # 4. Topór 2H (ID 4) — dwa punkty chwytu: GripRight i GripLeft, ostrze ściśle do przodu (-Z w Godot)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    iron = make_pbr_material("DarkIron", iron_path, 0.84, 0.38)
    wood = make_pbr_material("AgedWood", wood_path, 0.02, 0.82)
    leather = make_pbr_material("WornLeather", leather_path, 0.05, 0.76)
    root = bpy.data.objects.new("AxeRoot", None)
    bpy.context.collection.objects.link(root)
    add_shaft("Shaft", 0.032, 0.042, 1.180, (0.0, 0.0, 0.320), wood, root)
    add_shaft("GripWrapUpper", 0.036, 0.046, 0.180, (0.0, 0.0, 0.020), leather, root)
    add_shaft("GripWrapLower", 0.036, 0.046, 0.180, (0.0, 0.0, -0.200), leather, root)
    add_shaft("ButtCap", 0.040, 0.048, 0.036, (0.0, 0.0, -0.280), iron, root)
    add_shaft("HeadCollar", 0.042, 0.058, 0.150, (0.0, 0.0, 0.790), iron, root)
    add_axe_blade_mesh("AxeBladeForward", (0.0, 0.0, 0.800), iron, root)
    add_marker("GripRight", (0.0, 0.0, 0.0), root)
    add_marker("GripLeft", (0.0, 0.0, -0.210), root)
    add_marker("BladeBase", (0.0, 0.140, 0.680), root)
    add_marker("BladeTip", (0.0, 0.230, 0.930), root)
    export_clean_glb(os.path.join(MODELS_DIR, "axe.glb"))


def sample_pose_from_action(arm, action_name: str, frame: int) -> dict:
    act = bpy.data.actions.get(action_name)
    if act is None:
        for candidate in bpy.data.actions:
            if action_name in candidate.name:
                act = candidate
                break
    arm.animation_data.action = act
    if hasattr(arm.animation_data, "action_slot") and len(act.slots) > 0:
        arm.animation_data.action_slot = act.slots[0]
    bpy.context.scene.frame_set(frame)
    snapshot = {}
    for pb in arm.pose.bones:
        snapshot[pb.name] = (
            pb.location.copy(),
            pb.rotation_quaternion.copy(),
            pb.scale.copy(),
        )
    return snapshot


def apply_pose_snapshot(arm, snapshot: dict):
    for bname, (loc, rot, scl) in snapshot.items():
        pb = arm.pose.bones.get(bname)
        if pb is not None:
            pb.rotation_mode = "QUATERNION"
            pb.location = loc.copy()
            pb.rotation_quaternion = rot.copy()
            pb.scale = scl.copy()


def rot_delta(pb, rx_deg: float, ry_deg: float, rz_deg: float):
    dq = Euler((math.radians(rx_deg), math.radians(ry_deg), math.radians(rz_deg)), "XYZ").to_quaternion()
    pb.rotation_quaternion = (pb.rotation_quaternion @ dq).normalized()


def keyframe_all_bones(arm, frame: int, bone_subset=None):
    names = bone_subset if bone_subset is not None else [pb.name for pb in arm.pose.bones]
    for bname in names:
        pb = arm.pose.bones.get(bname)
        if pb is None:
            continue
        pb.keyframe_insert(data_path="location", frame=frame)
        pb.keyframe_insert(data_path="rotation_quaternion", frame=frame)


def create_clip(arm, clip_name: str, keyframes: list, fps: int = 24):
    """keyframes: lista krotek (frame_int, pose_fn) budująca klip w Blenderze 5.3 i dodająca go do NLA."""
    bpy.context.scene.render.fps = fps
    act = bpy.data.actions.new(name=clip_name)
    arm.animation_data.action = act
    slot = act.slots.new(id_type="OBJECT", name="Rig")
    arm.animation_data.action_slot = slot

    prev_q = {}
    for frame_num, pose_fn in keyframes:
        bpy.context.scene.frame_set(frame_num)
        pose_fn(arm)
        # Ciągłość kwaternionów (q i -q to ten sam obrót): bez tego interpolacja kręci kość dookoła.
        for pb in arm.pose.bones:
            q = pb.rotation_quaternion
            if pb.name in prev_q and prev_q[pb.name].dot(q) < 0.0:
                pb.rotation_quaternion = -q
            prev_q[pb.name] = pb.rotation_quaternion.copy()
        keyframe_all_bones(arm, frame_num)

    track = arm.animation_data.nla_tracks.new()
    track.name = clip_name
    end_frame = max(k[0] for k in keyframes)
    strip = track.strips.new(clip_name, 0, act)
    strip.action_frame_start = 0
    strip.action_frame_end = end_frame
    if hasattr(strip, "action_slot"):
        strip.action_slot = slot
    arm.animation_data.action = None


# ---------------------------------------------------------------------------
# Pozowanie celami (IK 2-kościowe + orientacja dłoni = orientacja broni).
# Układ gracza (Godot): -Z przód, +Y góra, +X prawo. Blender (świat rigu UAL 1): przód -Y, prawo -X, góra +Z.
# Zmierzone 21.12: oprawka broni w Godot = obrót kości DEF-hand w świecie (po hand_mount_rotation_deg),
# więc ostrze (+Y glTF broni) leży wzdłuż osi Y kości dłoni, a krawędź topora (-Z glTF) wzdłuż -Z kości dłoni.
# ---------------------------------------------------------------------------
def _p2b(v) -> Vector:
    """Wektor z układu gracza (x prawo, y góra, -z przód) do świata Blendera rigu."""
    return Vector((-v[0], v[2], v[1]))


def _b2p(v) -> Vector:
    return Vector((-v[0], v[2], v[1]))


def _set_world_matrix(arm, pb, world):
    pb.matrix = arm.matrix_world.inverted() @ world
    bpy.context.view_layer.update()


def _world(arm, pb):
    return arm.matrix_world @ pb.matrix


def _aim_bone(arm, pb, child_head_world: Vector, new_dir_world: Vector):
    """Obraca kość minimalnie tak, by odcinek głowa→głowa dziecka wskazywał new_dir_world."""
    w = _world(arm, pb)
    head = w.to_translation()
    q = (child_head_world - head).rotation_difference(new_dir_world)
    rot = q.to_matrix().to_4x4() @ Matrix.Translation(-head) @ w
    _set_world_matrix(arm, pb, Matrix.Translation(head) @ rot)


# Chwyt broni w pięści (data/anim_map.json: hand_mount_rotation_deg = (90, ±90, 0), hand_mount_offset):
# w układzie kości DEF-hand ostrze (+Y broni) wychodzi wzdłuż +Z dłoni (strona kciuka i palca wskazującego),
# krawędź (-Z broni) wzdłuż +Y dłoni (knykcie), środek chwytu w środku zaciśniętej pięści.
GRIP_ROT = Matrix.Rotation(math.radians(90.0), 3, "X")
GRIP_OFF = {"R": Vector((-0.02, 0.085, 0.03)), "L": Vector((0.02, 0.085, 0.03))}


def solve_arm(arm, side: str, target_p, blade_p, edge_p, pole_p, grip: bool = True):
    """IK 2-kościowe ramienia (side 'R'/'L') do punktu target_p (układ gracza, metry względem rigu)
    i ustawienie dłoni: oś Y kości = kierunek ostrza blade_p, oś -Z kości = kierunek krawędzi edge_p."""
    bpy.context.view_layer.update()
    up = arm.pose.bones["DEF-upper_arm." + side]
    fo = arm.pose.bones["DEF-forearm." + side]
    ha = arm.pose.bones["DEF-hand." + side]
    s = _world(arm, up).to_translation()
    e0 = _world(arm, fo).to_translation()
    h0 = _world(arm, ha).to_translation()
    l1 = (e0 - s).length
    l2 = (h0 - e0).length
    y = _p2b(blade_p).normalized()
    z = -_p2b(edge_p)
    z = (z - y * z.dot(y)).normalized()
    x = y.cross(z).normalized()
    rot3 = Matrix((x, y, z)).transposed()
    if grip:
        rot3 = rot3 @ GRIP_ROT.inverted()
    t = _p2b(target_p)
    if grip:
        t = t - rot3 @ GRIP_OFF[side]
    d = t - s
    dist = max(min(d.length, (l1 + l2) * 0.995), abs(l1 - l2) + 0.02)
    dn = d.normalized()
    pole = _p2b(pole_p)
    pole = (pole - dn * pole.dot(dn)).normalized()
    a = (l1 * l1 - l2 * l2 + dist * dist) / (2.0 * dist)
    h = math.sqrt(max(l1 * l1 - a * a, 0.0))
    elbow = s + dn * a + pole * h
    hand_pos = s + dn * dist
    _aim_bone(arm, up, e0, elbow - s)
    e1 = _world(arm, fo).to_translation()
    h1 = _world(arm, ha).to_translation()
    _aim_bone(arm, fo, h1, hand_pos - e1)
    rot = rot3.to_4x4()
    hw = _world(arm, ha)
    scl = hw.to_scale()
    _set_world_matrix(arm, ha, Matrix.Translation(hw.to_translation()) @ rot @ Matrix.Diagonal(scl).to_4x4())
    # Rozłóż połowę skrętu dłoni na przedramię, żeby nadgarstek nie był wykręcony.
    fw = _world(arm, fo)
    axis = (fw.to_3x3() @ Vector((0, 1, 0))).normalized()
    rel = fw.to_3x3().inverted() @ _world(arm, ha).to_3x3()
    twist = rel.to_quaternion().to_swing_twist("Y")[1]
    if 0.05 < abs(twist) < 2.3:
        hw = _world(arm, ha)
        q = Quaternion(axis, twist * 0.5)
        fh = fw.to_translation()
        _set_world_matrix(arm, fo, Matrix.Translation(fh) @ q.to_matrix().to_4x4() @ Matrix.Translation(-fh) @ fw)
        _set_world_matrix(arm, ha, hw)


def shoulder_p(arm, side: str) -> Vector:
    bpy.context.view_layer.update()
    return _b2p(_world(arm, arm.pose.bones["DEF-upper_arm." + side]).to_translation())


def _n(v):
    return Vector(v).normalized()


# ---------------------------------------------------------------------------
# Kusza (B20 zamknięte 22.12: broń dystansowa gracza i przeciwników AI). Model assets/models/crossbow.glb
# w konwencji pozostałych broni (glTF): (0,0,0) = GripRight, łoże wzdłuż +Y (przód = łuczysko), rowek na bełt
# w stronę -Z, łuczysko wzdłuż X. W chwycie prawej dłoni łoże gra rolę "ostrza" (D), a rowek rolę "krawędzi" (E).
# Położenia węzłów z assets/models/crossbow.glb (22.12, agent modeli).
# ---------------------------------------------------------------------------
XB_GRIP_L = (0.0, 0.245, 0.0325)      # lewa dłoń pod przodem łoża
XB_NOCK = (0.0, 0.1365, -0.0252)      # tył bełtu przy orzechu (tu zaczepia się naciągnięta cięciwa)
XB_MUZZLE = (0.0, 0.455, -0.0252)
XB_STRING_REST = (0.0, 0.3506, -0.0244)  # środek zwolnionej cięciwy (przy łuczysku)
XB_BUTT = (0.0, -0.30, 0.022)
# cele lewej pięści przy przeładowaniu (punkty modelu): nad cięciwą, na cięciwie, przed orzechem, bełt w rowku
XB_L_STRING_UP = (0.0, 0.33, -0.10)
XB_L_STRING = (0.0, 0.35, -0.035)
XB_L_NOCK = (0.0, 0.165, -0.045)
XB_L_BOLT_FRONT = (0.0, 0.36, -0.075)
XB_L_BOLT_SEAT = (0.0, 0.23, -0.065)


def xb_axes(d, e):
    """Osie modelu kuszy (x = łuczysko, y = łoże do przodu, z = od rowka w dół) w układzie gracza."""
    y = _n(d)
    z = -Vector(e)
    z = (z - y * z.dot(y)).normalized()
    return y.cross(z).normalized(), y, z


def xb_point(g, d, e, local):
    """Punkt modelu kuszy (układ glTF broni) w układzie gracza, gdy GripRight leży w g."""
    x, y, z = xb_axes(d, e)
    return Vector(g) + x * local[0] + y * local[1] + z * local[2]


def xb_dir(d, e, local):
    x, y, z = xb_axes(d, e)
    return (x * local[0] + y * local[1] + z * local[2]).normalized()


def build_extended_character_clips():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=UAL1_PATH)
    arm = [o for o in bpy.data.objects if o.type == "ARMATURE"][0]

    sword_guard = sample_pose_from_action(arm, "Sword_Idle", 0)
    neutral = sample_pose_from_action(arm, "Idle_Loop", 0)
    # Baza póz walki: tułów i nogi przodem (Idle_Loop), palce zaciśnięte jak w Sword_Idle.
    combat_base = dict(neutral)
    # Pięść: zgięcie palców prawej dłoni z Sword_Idle (x1.15) dla obu dłoni (lewa w Sword_Idle jest otwarta).
    for bname, (loc, rot, scl) in sword_guard.items():
        if ("f_" in bname or "thumb" in bname) and bname.endswith(".R"):
            ang = rot.angle * (1.0 if "thumb" in bname else 1.15)
            q = Quaternion(rot.axis, ang)
            combat_base[bname] = (loc, q, scl)
            combat_base[bname[:-2] + ".L"] = (loc, Quaternion((q.w, q.x, -q.y, -q.z)), scl)

    # Klatki Idle_Loop (oddech, przenoszenie ciężaru) dla postaw TPP; pięści jak w combat_base.
    TPP_IDLE_STEP = 3
    tpp_snaps = {}
    for f in range(0, 60, TPP_IDLE_STEP):
        s = dict(sample_pose_from_action(arm, "Idle_Loop", f))
        for bname in combat_base:
            if "f_" in bname or "thumb" in bname:
                s[bname] = combat_base[bname]
        tpp_snaps[f] = s

    # Kamera FPP (układ gracza) i przesunięcie tułowia pod kamerę: bark manekina siedzi ~0,37 m za kamerą,
    # więc bez tego dłoń nie sięga przed płaszczyznę kamery (zasięg ręki ~0,54 m).
    CAM_P = Vector((0.0, 1.56, -0.22))  # kamera względem FPPBody (FPPBody stoi na z=+0,08)
    BODY_FWD = 0.15
    LEAN_DEG = 6.0
    SHOULDER_DROP_DEG = 30.0

    def body_forward(a):
        bpy.context.view_layer.update()
        hips = a.pose.bones["DEF-hips"]
        _set_world_matrix(a, hips, Matrix.Translation(_p2b((0.0, 0.0, -BODY_FWD))) @ _world(a, hips))
        sp = a.pose.bones["DEF-spine.002"]
        w = _world(a, sp)
        h = w.to_translation()
        q = Quaternion(_p2b((1.0, 0.0, 0.0)), math.radians(-LEAN_DEG))
        _set_world_matrix(a, sp, Matrix.Translation(h) @ q.to_matrix().to_4x4() @ Matrix.Translation(-h) @ w)
        # Obniżone barki (opuszczone obojczyki): staw barkowy dalej od obiektywu kamery FPP.
        for side, ax in (("R", (0.0, 0.0, -1.0)), ("L", (0.0, 0.0, 1.0))):
            sh = a.pose.bones["DEF-shoulder." + side]
            w = _world(a, sh)
            h = w.to_translation()
            q = Quaternion(_p2b(ax), math.radians(SHOULDER_DROP_DEG))
            _set_world_matrix(a, sh, Matrix.Translation(h) @ q.to_matrix().to_4x4() @ Matrix.Translation(-h) @ w)

    def arm_len(a, side):
        up = a.pose.bones["DEF-upper_arm." + side]
        fo = a.pose.bones["DEF-forearm." + side]
        ha = a.pose.bones["DEF-hand." + side]
        return (fo.head - up.head).length + (ha.head - fo.head).length

    def _rot_world(a, bname, axis_p, deg, pivot=None):
        pb = a.pose.bones[bname]
        w = _world(a, pb)
        h = w.to_translation() if pivot is None else pivot
        q = Quaternion(_p2b(axis_p), math.radians(deg))
        _set_world_matrix(a, pb, Matrix.Translation(h) @ q.to_matrix().to_4x4() @ Matrix.Translation(-h) @ w)

    def apply_body(a, body):
        """Ciężar ciała: yaw (+ = tułów w prawo), lean (+ = do przodu), roll (+ = przechył w prawo),
        hips (przesunięcie bioder, układ gracza), step (wykrok lewą nogą, stopnie)."""
        if not body:
            return
        bpy.context.view_layer.update()
        hips = a.pose.bones["DEF-hips"]
        off = Vector(body.get("hips", (0.0, 0.0, 0.0)))
        # Górna klatka (kołnierz) zostaje pod kamerą: pochylenie do przodu cofa biodra (ciężar na nogach),
        # a wysunięcie bioder do przodu jest ograniczone, by tułów nie wchodził w obiektyw.
        off.z = max(off.z, -0.03) + 0.42 * math.sin(math.radians(max(body.get("lean", 0.0), 0.0)))
        _set_world_matrix(a, hips, Matrix.Translation(_p2b(off)) @ _world(a, hips))
        if body.get("hips_yaw", 0.0):
            _rot_world(a, "DEF-hips", (0.0, 1.0, 0.0), -body["hips_yaw"])
        for bname, k in (("DEF-spine.002", 0.55), ("DEF-spine.003", 0.45)):
            if body.get("yaw", 0.0):
                _rot_world(a, bname, (0.0, 1.0, 0.0), -body["yaw"] * k)
            if body.get("lean", 0.0):
                _rot_world(a, bname, (1.0, 0.0, 0.0), -body["lean"] * k)
            if body.get("roll", 0.0):
                _rot_world(a, bname, (0.0, 0.0, 1.0), -body["roll"] * k)
        st = body.get("step", 0.0)
        if st:
            _rot_world(a, "DEF-thigh.L", (1.0, 0.0, 0.0), st)
            _rot_world(a, "DEF-shin.L", (1.0, 0.0, 0.0), -st * 0.8)
            _rot_world(a, "DEF-thigh.R", (1.0, 0.0, 0.0), -st * 0.45)
        cr = body.get("crouch", 0.0)
        if cr:
            for sd in "LR":
                _rot_world(a, "DEF-thigh." + sd, (1.0, 0.0, 0.0), cr * 0.6)
                _rot_world(a, "DEF-shin." + sd, (1.0, 0.0, 0.0), -cr * 1.2)

    def pose(right=None, left=None, grip2=None, spine=None, body=None):
        """right/left: (kierunek od barku, zasięg 0..1, ostrze, krawędź, biegun łokcia) w układzie gracza.
        grip2: odległość lewej dłoni od prawej wzdłuż trzonka (broń dwuręczna)."""
        def fn(a):
            apply_pose_snapshot(a, combat_base)
            body_forward(a)
            apply_body(a, body)
            if spine is not None:
                rot_delta(a.pose.bones["DEF-spine.002"], *spine)
            t_r = None
            if right is not None:
                u, r, blade, edge, pole = right
                # r=None: u to punkt dłoni względem kamery FPP (układ gracza).
                t_r = CAM_P + Vector(u) if r is None else shoulder_p(a, "R") + _n(u) * (r * arm_len(a, "R"))
                solve_arm(a, "R", t_r, _n(blade), _n(edge), pole)
            if grip2 is not None and t_r is not None:
                blade = _n(right[2])
                t_l = t_r - blade * grip2
                solve_arm(a, "L", t_l, blade, _n(right[3]), (-1.0, -0.6, 0.3))
            elif left is not None:
                u, r, blade, edge, pole = left
                t_l = CAM_P + Vector(u) if r is None else shoulder_p(a, "L") + _n(u) * (r * arm_len(a, "L"))
                solve_arm(a, "L", t_l, _n(blade), _n(edge), pole)
            else:
                # Wolna lewa dłoń przed brzuchem (FPP, nie za plecami).
                t_l = shoulder_p(a, "L") + _n((-0.25, -0.95, -0.2)) * (0.92 * arm_len(a, "L"))
                solve_arm(a, "L", t_l, _n((0.0, -0.3, -0.95)), _n((0.95, 0.0, 0.3)), (-1.0, -0.5, 0.4), grip=False)
        return fn

    POLE_R = (1.0, -0.7, 0.4)
    POLE_L = (-1.0, -0.7, 0.4)
    GRIP2 = 0.19

    # Postawy FPP (broń przed kamerą)
    # Postawy FPP: dłoń ~0,32 m przed kamerą, w prawym dolnym rogu kadru; ostrze w prawo-w górę-do przodu,
    # tak by nie przecinało środka ekranu (celownik) i nie zasłaniało kadru.
    def guard_1h(dy=0.0):
        return pose(right=((0.24, -0.17 + dy, -0.44), None, (0.3, 0.75, -0.59), (-0.9, 0.3, 0.0), POLE_R))

    def guard_2h(dy=0.0):
        return pose(right=((0.24, -0.2 + dy, -0.44), None, (0.35, 0.38, -0.86), (-0.6, 0.8, 0.0), POLE_R), grip2=GRIP2)

    def guard_axe(dy=0.0):
        # Krawędź topora (-Z kości dłoni) do przodu (-Z kamery); trzonek pionowo, lekko w prawo.
        return pose(right=((0.26, -0.27 + dy, -0.44), None, (0.55, 0.7, -0.45), (0.0, 0.0, -1.0), POLE_R), grip2=GRIP2 + 0.02)

    def guard_dagger(dy=0.0):
        return pose(
            right=((0.25, -0.14 + dy, -0.34), None, (-0.12, 0.65, -0.75), (-0.95, 0.0, 0.2), POLE_R),
            left=((-0.21, -0.25 + dy * 0.6, -0.37), None, (0.25, 0.8, -0.55), (0.85, -0.1, 0.45), POLE_L),
        )

    make_fpp_1h_guard = guard_1h()
    make_fpp_2h_guard = guard_2h()
    make_fpp_axe_guard = guard_axe()
    make_fpp_dagger_guard = guard_dagger()

    # ------------------------------------------------------------------
    # Ruch z ciężarem: przygotowanie (anticipation) → zamach → cios → wybrzmienie → overshoot → powrót.
    # Interpolacja Bezier w Blenderze daje slow-in/fast-out między kluczami; klucz overshoot daje
    # krótkie przytrzymanie na końcu. Każdy wariant zaczyna się i kończy pozą gardy (jak idle_clip).
    # ------------------------------------------------------------------
    HIT_WINDOWS = {}
    HEAVY_VARIANTS = {}

    # Postawy w danych: (chwyt względem kamery, ostrze, krawędź).
    GUARD = {
        "sword_1h": ((0.24, -0.17, -0.44), (0.3, 0.75, -0.59), (-0.9, 0.3, 0.0)),
        "sword_2h": ((0.24, -0.20, -0.44), (0.35, 0.38, -0.86), (-0.6, 0.8, 0.0)),
        "axe": ((0.26, -0.27, -0.44), (0.55, 0.7, -0.45), (0.0, 0.0, -1.0)),
        "dagger_R": ((0.25, -0.14, -0.34), (-0.12, 0.65, -0.75), (-0.95, 0.0, 0.2)),
        "dagger_L": ((-0.21, -0.25, -0.37), (0.25, 0.8, -0.55), (0.85, -0.1, 0.45)),
    }
    D_GUARD_R = (GUARD["dagger_R"][0], None, GUARD["dagger_R"][1], GUARD["dagger_R"][2], POLE_R)
    D_GUARD_L = (GUARD["dagger_L"][0], None, GUARD["dagger_L"][1], GUARD["dagger_L"][2], POLE_L)
    WEAPON_GRIP2 = {"sword_2h": GRIP2, "axe": GRIP2 + 0.02}
    SPEC = {
        # waga ciała, promień łuku, klatki (antic, zamach, cios, wybrzmienie, overshoot, koniec), wykrok
        "sword_1h": dict(hf=1.0, rad=0.20, fr=(2, 5, 8, 11, 13, 18), step=0.0),
        # Miecz 2H: szybki i zwarty (dźwignia między dłońmi, siła z bioder), krótszy niż wcześniej.
        "sword_2h": dict(hf=1.1, rad=0.16, fr=(2, 4, 7, 9, 10, 14), step=10.0),
        "axe": dict(hf=1.7, rad=0.22, fr=(3, 9, 12, 15, 17, 22), step=20.0),
        "dagger": dict(hf=1.15, rad=0.19, fr=(2, 3, 6, 8, 10, 14), step=16.0),
    }

    def V(*c):
        return Vector(c)

    def frame_q(d, e):
        y = _n(d)
        z = -Vector(e)
        z = (z - y * z.dot(y)).normalized()
        x = y.cross(z).normalized()
        return Matrix((x, y, z)).transposed().to_quaternion()

    def q_de(q):
        return q @ Vector((0.0, 1.0, 0.0)), -(q @ Vector((0.0, 0.0, 1.0)))

    def ease(t, kind):
        if kind == "in":      # wolny start, szybki koniec (zamach → cios)
            return t * t * (1.5 - 0.5 * t)
        if kind == "out":     # szybki start, wolny koniec (wybrzmienie)
            return 1.0 - (1.0 - t) ** 2
        if kind == "lin":
            return t
        return t * t * (3.0 - 2.0 * t)

    def lerp_body(b0, b1, t):
        out = {}
        for k in set(b0) | set(b1):
            v0 = b0.get(k, (0.0, 0.0, 0.0) if k == "hips" else 0.0)
            v1 = b1.get(k, (0.0, 0.0, 0.0) if k == "hips" else 0.0)
            if k == "hips":
                out[k] = tuple(Vector(v0).lerp(Vector(v1), t))
            else:
                out[k] = v0 + (v1 - v0) * t
        return out

    def bake(name, weapon, keys, side="R", edge_mode="transport"):
        """keys: (klatka, chwyt [kamera], ostrze, krawędź|None, ciało, druga_dłoń|None, ease).
        Każda klatka liczona osobno (IK + orientacja), więc dłoń nie skręca się przy interpolacji kości.
        edge_mode 'transport': krawędź przenoszona równolegle po ścieżce ostrza (zero skrętu wokół trzonka),
        na ostatnim odcinku wraca do krawędzi gardy; 'given': krawędź z kluczy (topór: w kierunku ruchu)."""
        last = keys[-1][0]
        q_given = []
        for k in keys:
            q_given.append(frame_q(k[2], k[3] if k[3] is not None else (0.0, 0.0, -1.0)))
        fns = []
        q_cur = q_given[0]
        q_back = None
        d_prev = _n(keys[0][2])
        for f in range(0, last + 1):
            i = 0
            while i < len(keys) - 2 and keys[i + 1][0] <= f:
                i += 1
            k0, k1 = keys[i], keys[i + 1]
            t = 0.0 if k1[0] == k0[0] else (f - k0[0]) / float(k1[0] - k0[0])
            te = ease(min(max(t, 0.0), 1.0), k1[6])
            grip = Vector(k0[1]).lerp(Vector(k1[1]), te)
            if edge_mode == "given":
                q = q_given[i].slerp(q_given[i + 1], te)
            elif i < len(keys) - 2:
                d = _n(k0[2]).lerp(_n(k1[2]), te).normalized()
                q = d_prev.rotation_difference(d) @ q_cur
                d_prev = d
            else:
                # powrót do gardy: od orientacji przeniesionej do orientacji gardy
                if q_back is None:
                    q_back = q_cur.copy()
                    if q_back.dot(q_given[-1]) < 0.0:
                        q_back.negate()
                q = q_back.slerp(q_given[-1], te)
            q_cur = q
            body = lerp_body(k0[4] or {}, k1[4] or {}, te)
            other = None
            if k0[5] is not None and k1[5] is not None:
                og = Vector(k0[5][0]).lerp(Vector(k1[5][0]), te)
                oq = frame_q(k0[5][1], k0[5][2]).slerp(frame_q(k1[5][1], k1[5][2]), te)
                od, oe = q_de(oq)
                other = (tuple(og), tuple(od), tuple(oe))
            fns.append((f, _bake_pose(weapon, side, tuple(grip), q, body, other)))
        create_clip(arm, name, fns)

    def _bake_pose(weapon, side, grip, q, body, other):
        d, e = q_de(q)
        pole = POLE_R if side == "R" else POLE_L
        main = (grip, None, tuple(d), tuple(e), pole)
        if weapon == "dagger":
            o = (other[0], None, other[1], other[2], POLE_L if side == "R" else POLE_R) if other else (D_GUARD_L if side == "R" else D_GUARD_R)
            return pose(right=main, left=o, body=body) if side == "R" else pose(right=o, left=main, body=body)
        return pose(right=main, grip2=WEAPON_GRIP2.get(weapon), body=body)

    def gkey(weapon, side="R"):
        g = GUARD["dagger_" + side] if weapon == "dagger" else GUARD[weapon]
        return g

    def other_guard(side):
        g = GUARD["dagger_L" if side == "R" else "dagger_R"]
        return g

    def free_guard(dx=0.0, dy=0.0, dz=0.0):
        """Wolna lewa dłoń sztyletu (układ kamery), przesunięta od gardy."""
        g, gd, ge = GUARD["dagger_L"]
        return ((g[0] + dx, g[1] + dy, g[2] + dz), gd, ge)

    def free_hand_counter(keys, fr):
        """Przy zamachu wolna dłoń idzie przed siebie (osłona, równowaga), przy ciosie cofa się do żeber."""
        moves = {fr[0]: (0.0, 0.01, -0.03), fr[1]: (0.03, 0.05, -0.12), fr[2]: (-0.04, -0.03, 0.05),
                 fr[3]: (-0.07, -0.08, 0.12), fr[4]: (-0.07, -0.08, 0.11)}
        return [(k[0], k[1], k[2], k[3], k[4], free_guard(*moves.get(k[0], (0.0, 0.0, 0.0))), k[6]) for k in keys]

    def make_swing(name, weapon, theta_deg, side="R", edge_mode="transport"):
        """Cięcie w płaszczyźnie przed kamerą. theta = strona startu zamachu
        (0: z prawej, 90: z góry, 180: z lewej, 270: od dołu); cios biegnie w stronę przeciwną."""
        sp = SPEC[weapon]
        hf = sp["hf"]
        t = math.radians(theta_deg)
        ax, ay = math.cos(t), math.sin(t)
        sx = 1.0 if side == "R" else -1.0
        g, gd, ge = gkey(weapon, side)
        c = V(0.10 * sx, -0.12, -0.42)
        r = sp["rad"]
        a3 = V(ax, ay, 0.0)
        fwd = V(0.0, 0.0, -1.0)

        def blade(phi_deg):
            ph = math.radians(phi_deg)
            return tuple(a3 * math.cos(ph) + fwd * math.sin(ph) + V(0.0, 0.15, 0.0))

        def edge(phi_deg):
            ph = math.radians(phi_deg)
            return tuple(a3 * -math.sin(ph) + fwd * math.cos(ph))
        st = sp["step"]
        oth = other_guard(side) if weapon == "dagger" else None
        fr = sp["fr"]
        keys = [
            (0, g, gd, ge, {}, oth, "smooth"),
            (fr[0], tuple(V(*g) + a3 * -0.03 + V(0.0, 0.0, 0.03)), gd, ge, dict(yaw=-4 * ax * hf, lean=2 * ay * hf), oth, "smooth"),
            (fr[1], tuple(c + a3 * r + V(0.0, 0.0, 0.08)), blade(35.0), edge(35.0),
             dict(yaw=16 * ax * hf, lean=-5 * ay * hf, roll=4 * ax * hf, hips=(0.02 * ax, -0.01 * hf, 0.02)), oth, "smooth"),
            (fr[2], tuple(c + V(0.0, 0.0, -0.06)), blade(90.0), edge(90.0),
             dict(lean=6 * hf, step=st * 0.7, hips=(0.0, -0.02 * hf, -0.04 * hf)), oth, "in"),
            (fr[3], tuple(c - a3 * r), blade(140.0), edge(140.0),
             dict(yaw=-20 * ax * hf, lean=(6 + 6 * ay) * hf, roll=-5 * ax * hf, step=st, hips=(-0.02 * ax, -0.03 * hf, -0.05 * hf)), oth, "out"),
            (fr[4], tuple(c - a3 * (r + 0.03)), blade(146.0), edge(146.0),
             dict(yaw=-23 * ax * hf, lean=(7 + 7 * ay) * hf, roll=-6 * ax * hf, step=st, hips=(-0.02 * ax, -0.035 * hf, -0.05 * hf)), oth, "out"),
            (fr[5], g, gd, ge, {}, oth, "smooth"),
        ]
        if weapon == "dagger":
            keys = free_hand_counter(keys, fr)
        bake(name, weapon, keys, side, edge_mode)
        L = float(fr[5])
        HIT_WINDOWS[name] = [[round((fr[1] + fr[2]) * 0.5 / L, 3), round((fr[2] + fr[3]) * 0.5 / L, 3)]]

    def make_thrust(name, weapon, side="R", dy=0.0):
        sp = SPEC[weapon]
        hf = max(sp["hf"], 1.3)  # pchnięcie: bark i biodro idą za ręką (zasięg)
        sx = 1.0 if side == "R" else -1.0
        g, gd, ge = gkey(weapon, side)
        oth = other_guard(side) if weapon == "dagger" else None
        dag = weapon == "dagger"
        d_hit = (-0.22 * sx, 0.28, -0.93) if dag else (-0.06 * sx, 0.05, -1.0)
        fr = sp["fr"]
        keys = [
            (0, g, gd, ge, {}, oth, "smooth"),
            (fr[0], tuple(V(*g) + V(0.02 * sx, 0.02, -0.02)), gd, ge, dict(yaw=4 * sx * hf), oth, "smooth"),
            (fr[1], (0.24 * sx, -0.28 + dy, 0.06 if dag else 0.0), (0.05 * sx, 0.25, -0.97), ge, dict(yaw=14 * sx * hf, lean=-3 * hf, hips=(0.0, -0.02, 0.03)), oth, "smooth"),
            (fr[2], (0.12 * sx, -0.18 + dy, -0.62), d_hit, ge, dict(yaw=-10 * sx * hf, lean=8 * hf, step=sp["step"], hips=(0.0, -0.03, -0.07 * hf)), oth, "in"),
            (fr[3], (0.12 * sx, -0.19 + dy, -0.64), d_hit, ge, dict(yaw=-12 * sx * hf, lean=9 * hf, step=sp["step"], hips=(0.0, -0.035, -0.08 * hf)), oth, "out"),
            (fr[4], (0.13 * sx, -0.19 + dy, -0.58), d_hit, ge, dict(yaw=-8 * sx * hf, lean=6 * hf, step=sp["step"] * 0.7), oth, "out"),
            (fr[5], g, gd, ge, {}, oth, "smooth"),
        ]
        if dag:
            keys = free_hand_counter(keys, fr)
        bake(name, weapon, keys, side)
        L = float(fr[5])
        HIT_WINDOWS[name] = [[round((fr[1] + fr[2]) * 0.5 / L, 3), round((fr[2] + fr[3]) * 0.5 / L, 3)]]

    # 1–4. Uniki: przysiad przy wybiciu, przechył w stronę uniku, odrzut rąk przy lądowaniu (asymetria L/P).
    def make_dodge(name, dx, dz, asym):
        lean = -dz * 14.0
        roll = dx * 14.0 * asym
        g1 = V(*GUARD["sword_1h"][0])
        d1 = (0.3, 0.75, -0.59)
        e1 = (-0.9, 0.3, 0.0)

        def k(grip, body):
            return pose(right=(tuple(grip), None, d1, e1, POLE_R), body=body)
        keys = [
            (0, make_fpp_1h_guard),
            (1, k(g1 + V(0.0, -0.02, 0.0), dict(crouch=14, hips=(0.0, -0.07, 0.0), lean=lean * 0.4 + 4, roll=roll * 0.4))),
            (4, k(g1 + V(-0.03 * dx, 0.02, 0.02), dict(lean=lean, roll=roll, yaw=6 * dx * asym, hips=(0.08 * dx, -0.03, 0.08 * dz)))),
            (7, k(g1 + V(0.02 * dx, 0.05, 0.04), dict(crouch=18, lean=lean * 0.5 + 5, roll=roll * 0.5, hips=(0.04 * dx, -0.09, 0.04 * dz)))),
            (10, make_fpp_1h_guard),
        ]
        create_clip(arm, name, keys)

    make_dodge("Dodge_Fwd", 0.0, -1.0, 1.0)
    make_dodge("Dodge_Back", 0.0, 1.0, 1.0)
    make_dodge("Dodge_Left", -1.0, 0.0, 1.15)
    make_dodge("Dodge_Right", 1.0, 0.0, 0.9)

    # Przewrót do przodu (Roll_FPP, 16 klatek = 0,667 s): bark w przód, ciało zwinięte, broń przy klatce.
    # Obrót o 360° między 12% a 80% czasu (zgodnie z fpp_camera.gd/update_evade_follow).
    def roll_key(angle, tuck):
        base = pose(right=((0.16, -0.36, -0.22), None, (0.2, 0.8, -0.5), (-0.9, 0.3, 0.0), POLE_R),
                    left=((-0.12, -0.38, -0.20), None, (0.0, -0.3, -0.95), (0.95, 0.0, 0.3), POLE_L),
                    body=dict(lean=30 * tuck, roll=8 * tuck, yaw=10 * tuck, crouch=45 * tuck, hips=(0.0, -0.22 * tuck, 0.0)))

        def fn(a):
            base(a)
            if angle:
                bpy.context.view_layer.update()
                piv = _world(a, a.pose.bones["DEF-hips"]).to_translation() + _p2b((0.0, 0.12, 0.0))
                _rot_world(a, "DEF-hips", (1.0, 0.0, 0.0), -angle, piv)
                _rot_world(a, "DEF-hips", (0.0, 0.0, 1.0), -12.0 * math.sin(math.radians(angle)), piv)
        return fn

    create_clip(arm, "Roll_FPP", [(0, make_fpp_1h_guard), (2, roll_key(0.0, 1.0)), (5, roll_key(110.0, 1.0)),
                                  (8, roll_key(220.0, 1.0)), (11, roll_key(310.0, 1.0)), (13, roll_key(360.0, 0.7)),
                                  (16, make_fpp_1h_guard)])

    # 5–6. Wyciąganie i chowanie broni (Z2.3): od biodra, przez bark, do postawy przed kamerą
    def pose_holstered(a):
        apply_pose_snapshot(a, sword_guard)
        body_forward(a)
        rot_delta(a.pose.bones["DEF-upper_arm.R"], -35.0, 0.0, 12.0)
        rot_delta(a.pose.bones["DEF-forearm.R"], -25.0, 0.0, 0.0)
        rot_delta(a.pose.bones["DEF-upper_arm.L"], -30.0, 0.0, -10.0)

    pose_draw_peak = pose(right=((0.55, -0.3, -0.6), 0.6, (0.2, 0.9, -0.3), (-0.9, 0.1, -0.3), POLE_R), body=dict(yaw=10))
    create_clip(arm, "Weapon_Draw", [(0, pose_holstered), (5, pose_draw_peak), (10, make_fpp_1h_guard)])
    create_clip(arm, "Weapon_Holster", [(0, make_fpp_1h_guard), (4, pose_draw_peak), (9, pose_holstered)])

    # Postawy (idle_clip) z oddechem
    create_clip(arm, "Sword_Idle_FPP", [(0, make_fpp_1h_guard), (18, guard_1h(0.012)), (36, make_fpp_1h_guard)])
    create_clip(arm, "TwoHand_Idle", [(0, make_fpp_2h_guard), (18, guard_2h(0.012)), (36, make_fpp_2h_guard)])
    create_clip(arm, "Axe_Idle", [(0, make_fpp_axe_guard), (18, guard_axe(0.012)), (36, make_fpp_axe_guard)])
    create_clip(arm, "Dagger_Idle", [(0, make_fpp_dagger_guard), (14, guard_dagger(0.01)), (28, make_fpp_dagger_guard)])

    # Lekkie ataki: 5 różnych wariantów na broń (losowane w CharacterAnimator.pick_attack_variant).
    make_swing("Sword1H_Light_01", "sword_1h", 30.0)     # skos z prawej-góry w lewo-dół
    make_swing("Sword1H_Light_02", "sword_1h", 150.0)    # skos z lewej-góry w prawo-dół
    make_swing("Sword1H_Light_03", "sword_1h", 0.0)      # poziome cięcie z prawej
    make_swing("Sword1H_Light_04", "sword_1h", 285.0)    # cięcie w górę od dołu
    make_thrust("Sword1H_Light_05", "sword_1h")          # krótkie pchnięcie
    make_swing("TwoHand_Light_01", "sword_2h", 35.0)     # skos z prawej
    make_swing("TwoHand_Light_02", "sword_2h", 145.0)    # cięcie powrotne z lewej
    make_swing("TwoHand_Light_03", "sword_2h", 0.0)
    make_swing("TwoHand_Light_04", "sword_2h", 180.0)
    make_swing("TwoHand_Light_05", "sword_2h", 300.0)    # podcięcie w górę
    make_swing("TwoHand_Light_Slash", "sword_2h", 0.0)   # zgodność: poziome cięcie z prawej
    # Topór: tylko cięcia, bez pchnięcia (O1)
    make_swing("Axe_Light_01", "axe", 90.0)              # z góry
    make_swing("Axe_Light_02", "axe", 40.0)
    make_swing("Axe_Light_03", "axe", 140.0)
    make_swing("Axe_Light_04", "axe", 0.0)
    make_swing("Axe_Light_05", "axe", 115.0)             # stromo z góry-lewej
    # Jeden sztylet (W4): wszystkie ciosy prawą ręką, całym ciałem; lewa dłoń wolna.
    make_thrust("Dagger_Light_01", "dagger", "R")
    make_swing("Dagger_Light_02", "dagger", 165.0)        # cięcie od lewej (bekhend)
    make_swing("Dagger_Light_03", "dagger", 15.0)         # cięcie od prawej
    make_swing("Dagger_Light_04", "dagger", 300.0)        # podcięcie w górę
    make_thrust("Dagger_Light_05", "dagger", "R", dy=-0.07)  # niski sztych
    make_thrust("Dagger_Light_R", "dagger", "R")

    # Seria RMB (26 klatek = 1,08 s): sztych, cięcie na zewnątrz, cięcie powrotne, sztych kończący z wykrokiem.
    edge_in = (-0.95, 0.0, 0.2)

    def d_hit(p, d, e=edge_in):
        return (p, d, e)

    for i, (ox, oy, yw, ln) in enumerate(((0.0, 0.0, 0.0, 0.0), (0.03, 0.04, 3.0, 2.0), (-0.03, -0.03, -2.0, -1.0)), 1):
        nm = "Dagger_Heavy_Flurry4" if i == 1 else "Dagger_Heavy_Flurry4_%02d" % i
        fwd = (-0.16, 0.22, -0.96)
        chamber = d_hit((0.26, -0.29, -0.08), (-0.02, 0.3, -0.95))
        stab = d_hit((0.11 + ox, -0.19 + oy, -0.64), fwd)
        out_a = ((-0.10, -0.12 + oy, -0.46), (-0.85, 0.3, -0.45), (0.45, 0.0, -0.9))
        out_b = ((0.30 + ox, -0.20 + oy, -0.50), (0.75, 0.25, -0.62), (0.62, 0.0, 0.78))
        back_a = ((0.32 + ox, -0.11 - oy, -0.42), (0.85, 0.4, -0.35), (-0.4, 0.0, -0.92))
        back_b = ((-0.06, -0.24 - oy, -0.52), (-0.8, 0.1, -0.6), (-0.6, 0.0, 0.8))
        load = d_hit((0.27, -0.27, 0.02), (-0.03, 0.22, -0.97))
        finish = d_hit((0.08 + ox, -0.17 - oy, -0.70), (-0.12, 0.14, -0.98))
        g0 = GUARD["dagger_R"]
        g1 = free_guard(0.02, 0.04, -0.11)    # dłoń przed sobą
        g2 = free_guard(-0.07, -0.08, 0.11)   # przy żebrach
        seq = [  # (klatka, prawa, lewa, yaw, lean, wykrok, biodra w przód, ease)
            (0, g0, free_guard(), 0.0, 0.0, 0.0, 0.0, "smooth"),
            (2, chamber, g1, 16.0, -3.0, 0.0, 0.02, "smooth"),
            (5, stab, g2, -16.0, 9.0, 10.0, -0.07, "in"),
            (6, stab, g2, -17.0, 9.0, 10.0, -0.07, "out"),
            (8, out_a, free_guard(-0.04, -0.02, 0.02), -22.0, 6.0, 10.0, -0.05, "smooth"),
            (11, out_b, g1, 18.0, 6.0, 12.0, -0.06, "lin"),
            (14, back_a, free_guard(0.0, 0.02, -0.08), 24.0, 4.0, 12.0, -0.05, "smooth"),
            (17, back_b, g2, -22.0, 8.0, 12.0, -0.07, "lin"),
            (19, load, g1, 24.0, -2.0, 8.0, 0.0, "smooth"),
            (22, finish, g2, -24.0, 15.0, 30.0, -0.13, "in"),
            (23, finish, g2, -26.0, 16.0, 30.0, -0.13, "out"),
            (26, g0, free_guard(), 0.0, 0.0, 0.0, 0.0, "smooth"),
        ]
        keys = []
        for f, rr, ll, y, le, st, hz, ez in seq:
            mid = 0 < f < 26
            body = dict(yaw=y + (yw if y > 0 else -yw) * mid, lean=le + ln * mid, step=st,
                        hips=(0.0, -0.035 * mid, hz), roll=-y * 0.2)
            keys.append((f, rr[0], rr[1], rr[2], body, ll, ez))
        bake(nm, "dagger", keys, "R")  # krawędź przenoszona po ścieżce ostrza: bez skręcania nadgarstka
        HIT_WINDOWS[nm] = [[0.096, 0.19], [0.31, 0.42], [0.54, 0.65], [0.77, 0.87]]
        HEAVY_VARIANTS.setdefault("Dagger_Heavy_Flurry4", []).append(nm)

    # Ciężkie pchnięcia (miecz 1H i 2H): wspólna poza ładowania, warianty od puszczenia RMB.
    for two, base, charge_name, fr in ((False, "Sword_Heavy_Thrust", "Sword_Heavy_Charge", (2, 5, 7, 9, 14)),
                                        (True, "TwoHand_Heavy_Thrust", "TwoHand_Heavy_Charge", (2, 6, 8, 10, 16))):
        w = "sword_2h" if two else "sword_1h"
        g, gd, ge = GUARD[w]
        k = 1.15 if two else 1.0
        ch = ((0.28, -0.30, -0.18) if two else (0.30, -0.24, -0.20), (-0.12, 0.1, -1.0), ge, dict(yaw=20 * k, lean=-5, hips=(0.0, -0.03, 0.03)))
        bake(charge_name, w, [(0, g, gd, ge, {}, None, "smooth"), (10, ch[0], ch[1], ch[2], ch[3], None, "smooth"),
                              (14, ch[0], ch[1], ch[2], ch[3], None, "smooth")])
        for i, (dx, dy, dyaw, dln) in enumerate(((0.0, 0.0, 0.0, 0.0), (0.03, 0.05, 8.0, -2.0), (-0.03, -0.05, -8.0, 3.0), (0.0, 0.03, 4.0, 1.5)), 1):
            nm = base if i == 1 else "%s_%02d" % (base, i)
            d_hit = (-0.03 - dx, 0.04 + dy * 0.5, -1.0)
            keys = [
                (0, ch[0], ch[1], ch[2], ch[3], None, "smooth"),
                (fr[0], tuple(V(*ch[0]) + V(0.03, -0.01, 0.05)), (-0.1, 0.12, -1.0), ge, dict(yaw=(22 + dyaw * 0.5) * k, lean=-6 * k, hips=(0.0, -0.03, 0.05)), None, "smooth"),
                (fr[1], (0.05 + dx, -0.13 + dy, -0.66), d_hit, ge, dict(yaw=(-12 + dyaw) * k, lean=(10 + dln) * k, step=22 * k, hips=(0.0, -0.04 * k, -0.09 * k)), None, "in"),
                (fr[2], (0.05 + dx, -0.14 + dy, -0.68), d_hit, ge, dict(yaw=(-14 + dyaw) * k, lean=(12 + dln) * k, step=24 * k, hips=(0.0, -0.05 * k, -0.10 * k)), None, "out"),
                (fr[3], (0.06 + dx, -0.13 + dy, -0.64), (-0.03, 0.06, -1.0), ge, dict(yaw=(-10 + dyaw) * k, lean=(9 + dln) * k, step=20 * k, hips=(0.0, -0.04, -0.08)), None, "out"),
                (fr[4], g, gd, ge, {}, None, "smooth"),
            ]
            bake(nm, w, keys, "R", "given")
            HEAVY_VARIANTS.setdefault(base, []).append(nm)
    sword_1h_thrust_peak = pose(right=((0.05, -0.13, -0.66), None, (-0.03, 0.04, -1.0), GUARD["sword_1h"][2], POLE_R), body=dict(yaw=-12, lean=10, step=20, hips=(0.0, -0.04, -0.09)))

    # Topór RMB: zamach nad głową i zamaszysty cios przed postacią (O1 — tylko cięcia z góry i po skosie).
    # Krawędź (-Z broni) w kierunku ruchu ostrza; głowica jak najdłużej w kadrze (krótki zamach, nie za plecy).
    def axe_de(d, tilt):
        q = Quaternion(Vector((0.0, 0.0, 1.0)), math.radians(-tilt))
        dn = _n(d)
        return tuple(q @ dn), tuple(q @ Vector((0.0, dn.z, -dn.y)))

    def axe_g(p, tilt):
        q = Quaternion(Vector((0.0, 0.0, 1.0)), math.radians(-tilt))
        return tuple(q @ Vector(p))

    ag, agd, age = GUARD["axe"]
    charge_d, charge_e = axe_de((0.0, 0.95, 0.25), 0.0)
    axe_charge = ((0.18, -0.08, -0.42), charge_d, charge_e, dict(lean=-6, yaw=8, hips=(0.0, 0.0, 0.03)))
    bake("Axe_Heavy_Charge", "axe", [(0, ag, agd, age, {}, None, "smooth"), (11, *axe_charge, None, "smooth"), (15, *axe_charge, None, "smooth")], "R", "given")
    for i, (tilt, dln, dyaw) in enumerate(((0.0, 0.0, 0.0), (16.0, 2.0, 6.0), (-14.0, -1.0, -6.0), (8.0, 3.0, 3.0)), 1):
        nm = "Axe_Heavy_Overhead" if i == 1 else "Axe_Heavy_Overhead_%02d" % i
        keys = [
            (0, *axe_charge, None, "smooth"),
            (3, axe_g((0.18, -0.06, -0.40), tilt * 0.5), *axe_de((0.0, 0.93, 0.35), tilt * 0.5), dict(lean=-9, yaw=10 + dyaw, hips=(0.0, 0.01, 0.04)), None, "smooth"),
            (7, axe_g((0.10, -0.02, -0.50), tilt), *axe_de((0.0, 0.8, -0.6), tilt), dict(lean=2 + dln, yaw=4 + dyaw * 0.5), None, "in"),
            (10, axe_g((0.06, -0.20, -0.62), tilt), *axe_de((0.0, -0.05, -1.0), tilt), dict(lean=18 + dln, step=22, yaw=-dyaw, hips=(0.0, -0.06, -0.08)), None, "in"),
            (13, axe_g((0.06, -0.24, -0.58), tilt), *axe_de((0.0, -0.40, -0.92), tilt), dict(lean=22 + dln, step=24, yaw=-dyaw * 1.3, hips=(0.0, -0.08, -0.09)), None, "out"),
            (16, axe_g((0.07, -0.25, -0.57), tilt), *axe_de((0.0, -0.42, -0.91), tilt), dict(lean=22 + dln, step=24, yaw=-dyaw * 1.3, hips=(0.0, -0.08, -0.09)), None, "out"),
            (22, ag, agd, age, {}, None, "smooth"),
        ]
        bake(nm, "axe", keys, "R", "given")
        HEAVY_VARIANTS.setdefault("Axe_Heavy_Overhead", []).append(nm)

    # Parry i riposta (Z3.3): odbicie ostrzem w górę-lewo przed twarzą, potem pchnięcie
    parry_deflect = pose(right=((-0.02, -0.02, -0.40), None, (-0.35, 0.85, -0.3), (-0.9, -0.35, 0.0), POLE_R), body=dict(yaw=-10, lean=-3))
    create_clip(arm, "Parry_Counter", [(0, make_fpp_1h_guard), (3, parry_deflect), (7, sword_1h_thrust_peak), (11, make_fpp_1h_guard)])

    # ------------------------------------------------------------------
    # Kusza FPP (B25): Crossbow_Idle (gotowość), Crossbow_Aim (oś łoża równoległa do osi kamery, wylot 3 cm pod
    # celownikiem), Crossbow_Fire (odrzut z Aim), Crossbow_Reload (opuszczenie, naciąg cięciwy, bełt, powrót do Idle).
    # Prawa dłoń trzyma GripRight i niesie kuszę (oprawka w prawym gnieździe), więc przy naciągu lewa dłoń ciągnie
    # cięciwę do orzecha, a prawa odpycha łoże. Cele prawej dłoni względem kamery FPP (jak postawy broni białej),
    # lewej: punkt modelu kuszy (GripLeft, cięciwa, rowek) albo punkt względem kamery (pas z bełtami).
    # ------------------------------------------------------------------
    XB_POLE_L = (-0.7, -1.0, 0.2)
    XB_UP = (0.0, 1.0, 0.0)
    # lewa dłoń pod łożem: kciuk wzdłuż łoża, knykcie w prawo-w górę (łoże leży na dłoni, palce obejmują prawy bok)
    XB_SUPPORT = ("grip", (0.0, 1.0, 0.0), (-0.8, 0.0, -0.6))
    XB_IDLE = ((0.16, -0.20, -0.20), (-0.25, -0.10, -0.96), XB_UP)
    # wylot = chwyt + 2,5 cm rowka -> 3 cm pod osią kamery; prawa pięść tuż pod kamerą (poza kadrem),
    # lewa trzyma lewy bok przedniej części łoża, przy łuczysku: w kadrze tylko mała pięść w lewo-dół od celownika
    XB_AIM = ((0.0, -0.055, 0.02), (0.0, 0.0, -1.0), XB_UP)
    XB_AIM_SUPPORT = ("local", (0.03, 0.31, 0.04), (0.0, 1.0, 0.0), (-0.5, 0.0, -0.87))
    XB_AIM_BODY = dict(yaw=6.0)  # lewy bark lekko do przodu: lewa dłoń sięga GripLeft
    XB_AIM_POLE_L = (-0.15, -1.0, 0.1)   # łokcie w dół: przedramiona pionowo pod łożem, nie w poprzek kadru
    XB_AIM_POLE_R = (0.5, -1.0, 0.2)

    def xb_left(g, d, e, spec):
        """Cel lewej dłoni: ('grip', kciuk, knykcie) = GripLeft; ('local', punkt, kciuk, knykcie) = punkt modelu
        (kierunki w układzie kuszy); ('abs', punkt, kciuk, knykcie) = względem kamery."""
        if spec[0] == "abs":
            return Vector(spec[1]), _n(spec[2]), _n(spec[3])
        pt, dl, el = (XB_GRIP_L, spec[1], spec[2]) if spec[0] == "grip" else (spec[1], spec[2], spec[3])
        return xb_point(g, d, e, pt), xb_dir(d, e, dl), xb_dir(d, e, el)

    def slerp_de(d0, e0, d1, e1, t):
        q0, q1 = frame_q(d0, e0), frame_q(d1, e1)
        if q0.dot(q1) < 0.0:
            q1.negate()
        return q_de(q0.slerp(q1, t))

    def xb_seg(keys, f):
        i = 0
        while i < len(keys) - 2 and keys[i + 1][0] <= f:
            i += 1
        k0, k1 = keys[i], keys[i + 1]
        t = 0.0 if k1[0] == k0[0] else (f - k0[0]) / float(k1[0] - k0[0])
        return k0, k1, ease(min(max(t, 0.0), 1.0), k1[-1])

    def xb_reach_check(fn, name, f, targets):
        """XB_DEBUG: czy dłonie trafiły w cele (IK obcina zasięg ramienia)."""
        def w(a):
            fn(a)
            if os.environ.get("XB_DEBUG"):
                bpy.context.view_layer.update()
                for side, tp in targets.items():
                    hw = _world(a, a.pose.bones["DEF-hand." + side])
                    grip = hw.to_translation() + hw.to_3x3().normalized() @ GRIP_OFF[side]
                    miss = (grip - _p2b(CAM_P + Vector(tp))).length
                    if miss > 0.01:
                        print("XB_MISS %s f=%d %s %.3f" % (name, f, side, miss))
        return w

    def bake_xb_fpp(name, keys, poles=(POLE_R, XB_POLE_L)):
        """keys: (klatka, (chwyt prawej [kamera], łoże D, rowek E), lewa dłoń, ciało, ease)."""
        fns = []
        for f in range(keys[-1][0] + 1):
            k0, k1, te = xb_seg(keys, f)
            g = Vector(k0[1][0]).lerp(Vector(k1[1][0]), te)
            d, e = slerp_de(k0[1][1], k0[1][2], k1[1][1], k1[1][2], te)
            p0, dl0, el0 = xb_left(g, d, e, k0[2])
            p1, dl1, el1 = xb_left(g, d, e, k1[2])
            dl, el = slerp_de(dl0, el0, dl1, el1, te)
            pl = p0.lerp(p1, te)
            body = lerp_body(k0[3] or {}, k1[3] or {}, te)
            fn = pose(right=(tuple(g), None, tuple(d), tuple(e), poles[0]), left=(tuple(pl), None, tuple(dl), tuple(el), poles[1]), body=body)
            fns.append((f, xb_reach_check(fn, name, f, {"R": g, "L": pl})))
        create_clip(arm, name, fns)

    def xb_shift(k, dy=0.0, dz=0.0, pitch=0.0):
        """Klucz kuszy przesunięty (dy w górę, dz do tyłu) i obrócony wylotem w górę o pitch stopni."""
        g, d, e = k
        q = Quaternion(Vector((1.0, 0.0, 0.0)), math.radians(pitch))
        return ((g[0], g[1] + dy, g[2] + dz), tuple(q @ _n(d)), tuple(q @ _n(e)))

    bake_xb_fpp("Crossbow_Idle", [(0, XB_IDLE, XB_SUPPORT, None, "smooth"), (18, xb_shift(XB_IDLE, 0.012), XB_SUPPORT, None, "smooth"),
                                  (36, XB_IDLE, XB_SUPPORT, None, "smooth")])
    # Celowanie: poza stabilna (oddech 2 mm), wylot ~3 cm pod celownikiem.
    bake_xb_fpp("Crossbow_Aim", [(0, XB_AIM, XB_AIM_SUPPORT, XB_AIM_BODY, "smooth"), (24, xb_shift(XB_AIM, 0.002), XB_AIM_SUPPORT, XB_AIM_BODY, "smooth"),
                                 (48, XB_AIM, XB_AIM_SUPPORT, XB_AIM_BODY, "smooth")], (XB_AIM_POLE_R, XB_AIM_POLE_L))
    # Strzał (6 klatek = 0,25 s): kopnięcie łoża w tył i wylotu w górę, powrót do Aim.
    bake_xb_fpp("Crossbow_Fire", [(0, XB_AIM, XB_AIM_SUPPORT, XB_AIM_BODY, "smooth"),
                                  (1, xb_shift(XB_AIM, 0.012, 0.035, 5.0), XB_AIM_SUPPORT, dict(XB_AIM_BODY, lean=-2.0), "out"),
                                  (3, xb_shift(XB_AIM, 0.005, 0.012, 1.5), XB_AIM_SUPPORT, XB_AIM_BODY, "smooth"),
                                  (6, XB_AIM, XB_AIM_SUPPORT, XB_AIM_BODY, "smooth")], (XB_AIM_POLE_R, XB_AIM_POLE_L))
    # Przeładowanie (53 klatki = 2,21 s; kod skaluje tempo do reload_sec z data/weapons.json):
    # kusza pochylona przed kamerą, lewa pięść łapie cięciwę przy łuczysku i ciągnie ją do orzecha, prawa odpycha łoże;
    # lewa dłoń sięga do pasa po bełt, kładzie go na przodzie rowka i dosuwa do orzecha; powrót do Crossbow_Idle.
    XB_SPAN = ((0.05, -0.12, -0.06), (-0.12, -0.38, -0.92), XB_UP)
    XB_SPAN_PUSH = ((0.05, -0.14, -0.09), (-0.12, -0.42, -0.90), XB_UP)
    XB_LOAD = ((0.06, -0.14, -0.08), (-0.15, -0.20, -0.97), XB_UP)
    HOOK = ((-1.0, 0.0, 0.0), (0.0, 0.7, -0.7))      # pięść wzdłuż cięciwy, knykcie do przodu-w górę
    BOLT = ((0.0, 1.0, 0.0), (0.0, 0.0, -1.0))       # bełt w pięści wzdłuż rowka, knykcie w górę
    L_STRING_UP = ("local", XB_L_STRING_UP) + HOOK
    L_STRING = ("local", XB_L_STRING) + HOOK
    L_NOCK = ("local", XB_L_NOCK) + HOOK
    L_BELT = ("abs", (-0.20, -0.62, 0.05), (0.2, -0.3, -0.93), (0.0, -1.0, 0.0))
    L_BOLT_FRONT = ("local", XB_L_BOLT_FRONT) + BOLT
    L_BOLT_SEAT = ("local", XB_L_BOLT_SEAT) + BOLT
    # Klatki zgodne z melee_weapon_controller._update_crossbow_visuals (cięciwa naciągnięta od 60%, bełt od 85%):
    # dłoń trzyma cięciwę na orzechu w klatkach 30-33 (57-62%), bełt dosunięty do orzecha w klatce 45 (85%).
    XB_RELOAD_FRAMES = dict(grab=11, at_nut=30, release=33, bolt_take=37, bolt_seat=45, end=53)
    bake_xb_fpp("Crossbow_Reload", [
        (0, XB_IDLE, XB_SUPPORT, None, "smooth"),
        (7, XB_SPAN, L_STRING_UP, dict(lean=4.0), "smooth"),
        (11, XB_SPAN, L_STRING, dict(lean=4.0), "smooth"),
        (13, XB_SPAN, L_STRING, dict(lean=4.0), "smooth"),
        (30, XB_SPAN_PUSH, L_NOCK, dict(lean=7.0, yaw=-4.0), "in"),
        (33, XB_SPAN_PUSH, L_NOCK, dict(lean=7.0, yaw=-4.0), "out"),
        (37, XB_LOAD, L_BELT, dict(lean=3.0, yaw=-8.0), "smooth"),
        (38, XB_LOAD, L_BELT, dict(lean=3.0, yaw=-8.0), "smooth"),
        (42, XB_LOAD, L_BOLT_FRONT, dict(lean=3.0), "smooth"),
        (45, XB_LOAD, L_BOLT_SEAT, dict(lean=3.0), "smooth"),
        (53, XB_IDLE, XB_SUPPORT, None, "smooth"),
    ])
    n_rel = float(XB_RELOAD_FRAMES["end"])
    xb_info = {
        "fpp": {"idle_clip": "Crossbow_Idle", "aim_clip": "Crossbow_Aim", "fire_clip": "Crossbow_Fire", "reload_clip": "Crossbow_Reload"},
        # chwile przeładowania (ułamek długości klipu): cięciwa na orzechu, bełt w lewej dłoni (od-do), bełt w rowku
        "reload_events": {"string_drawn": round((XB_RELOAD_FRAMES["at_nut"] + XB_RELOAD_FRAMES["release"]) * 0.5 / n_rel, 3),
                          "bolt_in_hand": [round(XB_RELOAD_FRAMES["bolt_take"] / n_rel, 3), round(XB_RELOAD_FRAMES["bolt_seat"] / n_rel, 3)],
                          "bolt_loaded": round(XB_RELOAD_FRAMES["bolt_seat"] / n_rel, 3)},
    }

    tpp_info = build_tpp_clips(arm, tpp_snaps, arm_len, _rot_world, ease, GRIP2)
    tpp_info["crossbow"] = dict(xb_info, **tpp_info.get("crossbow", {}))

    import json as _json
    dagger_out = os.environ.get("DAGGER_OUT")
    if dagger_out:  # tylko klipy sztyletu (W4): własny plik, bez character_rig_clips.glb i plików JSON
        for t in list(arm.animation_data.nla_tracks):
            if not t.name.startswith("Dagger_"):
                arm.animation_data.nla_tracks.remove(t)
        bpy.ops.export_scene.gltf(filepath=dagger_out, export_format="GLB", export_yup=True, export_animations=True,
                                  export_animation_mode="NLA_TRACKS", export_materials="NONE")
        print("SZTYLET_OKNA " + _json.dumps({k: v for k, v in HIT_WINDOWS.items() if k.startswith("Dagger_")}))
        print("Zapisano", dagger_out, [t.name for t in arm.animation_data.nla_tracks])
        return
    with open(os.path.join(PROJECT_DIR, "assets", "blender", "combat_clip_windows.json"), "w") as fh:
        _json.dump({"hit_windows": HIT_WINDOWS, "heavy_variants": HEAVY_VARIANTS, "tpp": tpp_info}, fh, indent=1, sort_keys=True)

    out_rig_path = os.path.join(MODELS_DIR, "character_rig_clips.glb")
    bpy.ops.export_scene.gltf(
        filepath=out_rig_path,
        export_format="GLB",
        export_yup=True,
        export_animations=True,
        export_animation_mode="NLA_TRACKS",
    )
    print("Zapisano rozszerzony rig:", out_rig_path, "liczba ścieżek NLA:", len(arm.animation_data.nla_tracks))


# ---------------------------------------------------------------------------
# TPP: przeciwnicy AI (ten sam rig, kontroler i klipy ataków co gracz) widziani z zewnątrz.
# Postawa bez przesunięcia tułowia pod kamerę FPP; ciało z klatek Idle_Loop (oddech), biodra na wprost
# (warstwa nóg z Jog/Sprint biegnie wtedy prosto), stopy przypięte IK nóg, ręce liczone względem klatki
# piersiowej (jadą razem z tułowiem przy oddechu, trafieniu i upadku).
# ---------------------------------------------------------------------------
TPP_WEAPONS = (("sword_1h", "Sword1H"), ("sword_2h", "TwoHand"), ("axe", "Axe"), ("dagger", "Dagger"), ("crossbow", "Crossbow"))


def build_tpp_clips(arm, snaps, arm_len, _rot_world, ease, grip2):
    import numpy as np

    body_mesh = [o for o in bpy.data.objects if o.type == "MESH" and o.parent == arm]
    POLE_TR = (0.6, -1.0, 0.3)
    POLE_TL = (-0.6, -1.0, 0.3)
    # (kierunek od barku, zasięg 0..1, ostrze, krawędź/knykcie, biegun łokcia[, chwyt broni])
    SPEC = {
        "sword_1h": dict(yaw=12.0, R=((0.15, -0.75, -0.65), 0.78, (-0.15, 0.62, -0.77), (0.0, -0.77, -0.62), POLE_TR),
                         L=((-0.2, -0.8, -0.55), 0.72, (0.2, -0.3, -0.93), (0.95, 0.0, 0.3), POLE_TL, False)),
        # dwuręczne: zasięg None = punkt chwytu prawej dłoni w układzie postaci; lewa dłoń (niżej na trzonku)
        # zostaje ~0,15 m przed brzuchem, więc przedramię nie wchodzi w tułów
        "sword_2h": dict(yaw=-4.0, R=((0.08, 1.08, -0.38), None, (-0.05, 0.75, -0.66), (0.0, -0.66, -0.75), POLE_TR), grip2=grip2),
        "axe": dict(yaw=4.0, R=((0.11, 1.05, -0.40), None, (0.25, 0.65, -0.72), (0.0, 0.0, -1.0), POLE_TR), grip2=grip2 + 0.02),
        "dagger": dict(yaw=0.0, R=((0.2, -0.5, -0.85), 0.68, (-0.15, 0.55, -0.82), (-0.3, -0.8, -0.5), POLE_TR),
                       L=((-0.22, -0.62, -0.75), 0.74, (0.15, 0.6, -0.8), (0.9, 0.0, 0.35), POLE_TL, False)),
        # kusza w gotowości: chwyt przy prawym biodrze, wylot w dół-do przodu-w lewo, rowek w górę;
        # lewa dłoń pod przodem łoża (GripLeft): kciuk wzdłuż łoża, knykcie w prawo-w górę
        "crossbow": dict(yaw=15.0, R=((0.16, 1.10, -0.08), None, (-0.35, -0.5, -0.8), (0.0, 1.0, 0.0), POLE_TR),
                         xb_left=((0.0, 1.0, 0.0), (-0.8, 0.0, -0.6), (-0.5, -1.0, 0.1))),
    }
    STANCE_DROP = 0.025   # biodra ~0,85 m: blisko średniej wysokości bioder w Jog_Fwd_Loop/Sprint_Loop
    STANCE_LEAN = 8.0
    HAND_Y = 0.08         # środek pięści leżącej na ziemi
    HAND_Y_XB = 0.12      # pięść na kolbie kuszy leżącej rowkiem w górę (spust pod łożem)
    ref = {}
    snap0 = snaps[0]
    leg_len = {}
    for sd in "LR":
        th, sh, ft = (arm.pose.bones["DEF-%s.%s" % (b, sd)] for b in ("thigh", "shin", "foot"))
        leg_len[sd] = (sh.head - th.head).length + (ft.head - sh.head).length

    def bone_p(name):
        return _b2p(_world(arm, arm.pose.bones[name]).to_translation())

    def chest_frame():
        bpy.context.view_layer.update()
        o = bone_p("DEF-spine.003")
        up = (bone_p("DEF-neck") - bone_p("DEF-spine.002")).normalized()
        rt = bone_p("DEF-upper_arm.R") - bone_p("DEF-upper_arm.L")
        rt = (rt - up * rt.dot(up)).normalized()
        return o, Matrix((rt, up, rt.cross(up))).transposed()

    def shift_hips(dp):
        hips = arm.pose.bones["DEF-hips"]
        _set_world_matrix(arm, hips, Matrix.Translation(_p2b(dp)) @ _world(arm, hips))

    # Wierzchołki tułowia/nóg/głowy (bez rąk): do ułożenia ciała na ziemi zanim dłonie dostaną cele.
    arm_parts = ("upper_arm", "forearm", "hand", "f_", "thumb")
    body_only = {}
    for o in body_mesh:
        names = [vg.name for vg in o.vertex_groups]
        keep = np.ones(len(o.data.vertices), dtype=bool)
        for v in o.data.vertices:
            if v.groups:
                gmax = max(v.groups, key=lambda gr: gr.weight)
                if any(part in names[gmax.group] for part in arm_parts):
                    keep[v.index] = False
        body_only[o.name] = keep

    def mesh_min_y(no_arms=False):
        bpy.context.view_layer.update()
        dg = bpy.context.evaluated_depsgraph_get()
        lo = 1e9
        for o in body_mesh:
            e = o.evaluated_get(dg)
            me = e.to_mesh()
            co = np.empty(len(me.vertices) * 3, dtype=np.float32)
            me.vertices.foreach_get("co", co)
            w = np.array(e.matrix_world)
            z = co.reshape(-1, 3).astype(np.float64) @ w[2, :3] + w[2, 3]
            if no_arms and len(z) == len(body_only[o.name]):
                z = z[body_only[o.name]]
            lo = min(lo, float(z.min()))
            e.to_mesh_clear()
        return lo

    def spine_rot(lean=0.0, yaw=0.0, roll=0.0):
        for bname, k in (("DEF-spine.001", 0.25), ("DEF-spine.002", 0.4), ("DEF-spine.003", 0.35)):
            if yaw:
                _rot_world(arm, bname, (0.0, 1.0, 0.0), -yaw * k)
            if lean:
                _rot_world(arm, bname, (1.0, 0.0, 0.0), -lean * k)
            if roll:
                _rot_world(arm, bname, (0.0, 0.0, 1.0), -roll * k)

    def head_rot(pitch=0.0, yaw=0.0, roll=0.0):
        for bname, k in (("DEF-neck", 0.4), ("DEF-head", 0.6)):
            if yaw:
                _rot_world(arm, bname, (0.0, 1.0, 0.0), -yaw * k)
            if pitch:
                _rot_world(arm, bname, (1.0, 0.0, 0.0), -pitch * k)
            if roll:
                _rot_world(arm, bname, (0.0, 0.0, 1.0), -roll * k)

    def solve_leg(side, ankle_p, foot_rot):
        """IK nogi: kostka do ankle_p (układ gracza), kolano w dotychczasowej płaszczyźnie, stopa płasko."""
        th = arm.pose.bones["DEF-thigh." + side]
        sh = arm.pose.bones["DEF-shin." + side]
        ft = arm.pose.bones["DEF-foot." + side]
        bpy.context.view_layer.update()
        s = _world(arm, th).to_translation()
        k0 = _world(arm, sh).to_translation()
        f0 = _world(arm, ft).to_translation()
        l1 = (k0 - s).length
        l2 = (f0 - k0).length
        d = _p2b(ankle_p) - s
        dist = max(min(d.length, (l1 + l2) * 0.999), abs(l1 - l2) + 0.02)
        dn = d.normalized()
        pole = (k0 - s) + _p2b((0.0, 0.0, -0.03))
        pole = (pole - dn * pole.dot(dn)).normalized()
        a_ = (l1 * l1 - l2 * l2 + dist * dist) / (2.0 * dist)
        h = math.sqrt(max(l1 * l1 - a_ * a_, 0.0))
        _aim_bone(arm, th, k0, s + dn * a_ + pole * h - s)
        k1 = _world(arm, sh).to_translation()
        f1 = _world(arm, ft).to_translation()
        _aim_bone(arm, sh, f1, s + dn * dist - k1)
        fw = _world(arm, ft)
        _set_world_matrix(arm, ft, Matrix.Translation(fw.to_translation()) @ foot_rot)

    def frame_q(d, e):
        y = _n(d)
        z = -Vector(e)
        z = (z - y * z.dot(y)).normalized()
        return Matrix((y.cross(z).normalized(), y, z)).transposed().to_quaternion()

    def make_ref(weapon, o, rot):
        sp = SPEC[weapon]
        ri = rot.transposed()
        out = {}
        u, r, d, e, pole = sp["R"]
        t = Vector(u) if r is None else shoulder_p(arm, "R") + _n(u) * (r * arm_len(arm, "R"))
        out["R"] = (ri @ (t - o), ri @ _n(d), ri @ _n(e), ri @ _n(pole), True)
        if "xb_left" in sp:
            dl, el, pl = sp["xb_left"]
            tl = xb_point(t, d, e, XB_GRIP_L)
            out["L"] = (ri @ (tl - o), ri @ xb_dir(d, e, dl), ri @ xb_dir(d, e, el), ri @ _n(pl), True)
        elif "grip2" in sp:
            tl = t - _n(d) * sp["grip2"]
            # lewy łokieć odsunięty od żeber (dłoń trzyma trzonek przed brzuchem)
            out["L"] = (ri @ (tl - o), ri @ _n(d), ri @ _n(e), ri @ _n((-1.0, -0.5, 0.1)), True)
        else:
            u, r, d, e, pole, g = sp["L"]
            t = shoulder_p(arm, "L") + _n(u) * (r * arm_len(arm, "L"))
            out["L"] = (ri @ (t - o), ri @ _n(d), ri @ _n(e), ri @ _n(pole), g)
        return out

    def tpp_pose(weapon, snap, p=None, final=None, death=False, fit_no_arms=False, arms=None):
        """p: hips (przesunięcie), lean/yaw/roll (tułów), head_pitch/head_yaw/head_roll, step_R/step_L (stopy),
        arm_R/arm_L (przesunięcie dłoni w układzie klatki); śmierć: knee, fall_x (+ w tył), fall_z (+ w lewo),
        turn, plant (ile stopy trzymają miejsce), arm_t (0 garda → 1 dłonie na ziemi).
        arms(o, rot): własne cele dłoni (kusza: celowanie, strzał, przeładowanie) zamiast postawy z SPEC."""
        p = p or {}
        sp = SPEC[weapon]

        def g(k, dflt=0.0):
            return p.get(k, dflt)

        def fall_q():
            return (Quaternion((0.0, 1.0, 0.0), math.radians(g("turn"))) @ Quaternion((1.0, 0.0, 0.0), math.radians(g("fall_x")))
                    @ Quaternion((0.0, 0.0, 1.0), math.radians(g("fall_z"))))

        def fn(a):
            apply_pose_snapshot(arm, snap)
            bpy.context.view_layer.update()
            feet = {sd: bone_p("DEF-foot." + sd) for sd in "LR"}
            frot = {sd: _world(arm, arm.pose.bones["DEF-foot." + sd]).to_3x3().to_4x4() for sd in "LR"}
            thr = bone_p("DEF-thigh.R") - bone_p("DEF-thigh.L")
            _rot_world(arm, "DEF-hips", (0.0, 1.0, 0.0), math.degrees(math.atan2(thr.z, thr.x)))
            # przy upadku postawa (pochylenie, skręt tułowia) wygasa razem z prostowaniem nóg
            sk_ = 1.0 - g("legs_t") if death else 1.0
            shift_hips(Vector((0.0, -STANCE_DROP, 0.0)) + Vector(g("hips", (0.0, 0.0, 0.0))))
            spine_rot(lean=STANCE_LEAN * sk_ + g("lean"), yaw=sp["yaw"] * sk_ + g("yaw"), roll=g("roll"))
            head_rot(pitch=(-STANCE_LEAN * 0.85 - g("lean") * 0.5) * sk_ + g("head_pitch"), yaw=(-sp["yaw"] * 0.8 - g("yaw") * 0.4) * sk_ + g("head_yaw"),
                     roll=g("head_roll"))
            lt_ = g("legs_t")
            for sd in "LR":
                tgt = feet[sd] + Vector(g("step_" + sd, (0.0, 0.0, 0.0)))
                if death and lt_ > 0.0:
                    # leżenie: nogi prosto wzdłuż miednicy (lekko rozstawione) zamiast wykroku z postawy;
                    # legs_tilt pochyla je w stronę podłoża po upadku (stawy biodrowe leżą wyżej niż pośladki)
                    hj = bone_p("DEF-thigh." + sd)
                    sx = 1.0 if sd == "R" else -1.0
                    down = Vector((0.0, -1.0, 0.0))
                    if g("legs_tilt"):
                        gd_ = fall_q().inverted() @ Vector((0.0, -1.0, 0.0))
                        gd_.y = 0.0
                        if gd_.length > 0.3:
                            down = (down + gd_.normalized() * math.tan(math.radians(g("legs_tilt")))).normalized()
                    straight = hj + Vector((0.07 * sx, 0.0, 0.0)) + down * (0.97 * leg_len[sd])
                    tgt = tgt.lerp(straight, lt_)
                solve_leg(sd, tgt, frot[sd])
            if death:
                for sd in "LR":
                    kn = g("knee") + g("knee_" + sd)
                    if kn:
                        _rot_world(arm, "DEF-thigh." + sd, (1.0, 0.0, 0.0), kn * 0.6)
                        _rot_world(arm, "DEF-shin." + sd, (1.0, 0.0, 0.0), -kn * 1.2)
                        _rot_world(arm, "DEF-foot." + sd, (1.0, 0.0, 0.0), kn * 0.6)
                    if g("shin"):
                        _rot_world(arm, "DEF-shin." + sd, (1.0, 0.0, 0.0), -g("shin"))
                q = fall_q()
                if q.angle > 1e-5:
                    hips = arm.pose.bones["DEF-hips"]
                    w = _world(arm, hips)
                    h = w.to_translation()
                    qb = Quaternion(_p2b(q.axis), q.angle)
                    _set_world_matrix(arm, hips, Matrix.Translation(h) @ qb.to_matrix().to_4x4() @ Matrix.Translation(-h) @ w)
            o, rot = chest_frame()
            if weapon not in ref:
                ref[weapon] = make_ref(weapon, o, rot)
            at = g("arm_t")
            for side in (("R", "L") if arms is None else ()):
                lt, ld, le, lpole, grip = ref[weapon][side]
                if final is not None and at > 0.0:
                    ft_, fd, fe, fp = final[side]
                    lt = lt.lerp(ft_, at)
                    qd = frame_q(ld, le).slerp(frame_q(fd, fe), at)
                    ld, le = qd @ Vector((0.0, 1.0, 0.0)), -(qd @ Vector((0.0, 0.0, 1.0)))
                    lpole = lpole.lerp(fp, at).normalized()
                t = o + rot @ (lt + Vector(g("arm_" + side, (0.0, 0.0, 0.0))))
                if os.environ.get("TPP_DEBUG") and final is not None and at >= 1.0:
                    print("ARM", side, "t", tuple(round(x, 2) for x in t), "d", tuple(round(x, 2) for x in rot @ ld), "e",
                          tuple(round(x, 2) for x in rot @ le), "o", tuple(round(x, 2) for x in o), "grip", grip)
                solve_arm(arm, side, t, rot @ ld, rot @ le, rot @ lpole, grip)
            if arms is not None:
                arms(o, rot)
            if death:
                c0 = (feet["L"] + feet["R"]) * 0.5
                c1 = (bone_p("DEF-foot.L") + bone_p("DEF-foot.R")) * 0.5
                dlt = (c0 - c1) * g("plant", 1.0)
                shift_hips((dlt.x, 0.0, dlt.z))
                # 1 cm zapasu: skinning w Godot różni się od Blendera o kilka mm
                shift_hips((0.0, 0.012 - mesh_min_y(fit_no_arms), 0.0))
        return fn

    def death_targets(hands, weapon="sword_1h"):
        o, rot = chest_frame()
        ri = rot.transposed()
        out = {}
        for side in "RL":
            lp, ldir = hands[side]
            t = o + rot @ Vector(lp)
            t.y = HAND_Y
            d = rot @ _n(ldir)
            d.y = 0.0
            d.normalize()
            e = Vector((d.z, 0.0, -d.x))
            if weapon == "crossbow" and side == "R":
                # kusza leży płasko: rowek w górę, łuczysko poziomo (płaz miecza leży inaczej: oś X pionowo);
                # pięść wyżej, bo pod łożem wisi spust
                e = Vector((0.0, 1.0, 0.0))
                t.y = HAND_Y_XB
            # łokieć na zewnątrz i lekko w górę: ramię nie podpiera tułowia nad ziemią
            outw = Vector((t.x - o.x, 0.0, t.z - o.z))
            pole = (outw.normalized() if outw.length > 1e-4 else Vector((0.0, 0.0, 1.0))) + Vector((0.0, 0.6, 0.0))
            out[side] = (ri @ (t - o), ri @ d, ri @ e, ri @ pole.normalized())
            if os.environ.get("TPP_DEBUG"):
                print("DT", side, "t", tuple(round(x, 2) for x in t), "d", tuple(round(x, 2) for x in d), "e", tuple(round(x, 2) for x in e),
                      "o", tuple(round(x, 2) for x in o))
        return out

    def lerp_p(p0, p1, t):
        out = {}
        for k in set(p0) | set(p1):
            v0, v1 = p0.get(k), p1.get(k)
            if isinstance(v0 if v0 is not None else v1, tuple):
                z = (0.0, 0.0, 0.0)
                out[k] = tuple(Vector(v0 or z).lerp(Vector(v1 or z), t))
            else:
                dflt = 1.0 if k == "plant" else 0.0
                a0 = dflt if v0 is None else v0
                a1 = dflt if v1 is None else v1
                out[k] = a0 + (a1 - a0) * t
        return out

    def bake_tpp(name, weapon, keys, hands=None):
        """keys: (klatka, parametry, ease). hands: cele dłoni na ziemi (śmierć) w układzie klatki końcowej."""
        death = hands is not None
        final = None
        if death:
            # Ciało (bez rąk) kładzione na ziemi, potem cele dłoni na ziemi obok niego.
            # Najpierw jedno przeliczenie sceny: po dodaniu ścieżki NLA pierwsza aktualizacja nadpisałaby pozę klipem z NLA.
            bpy.context.scene.frame_set(0)
            bpy.context.view_layer.update()
            tpp_pose(weapon, snap0, keys[-1][1], None, True, True)(arm)
            final = death_targets(hands, weapon)
        fns = []
        for f in range(keys[-1][0] + 1):
            i = 0
            while i < len(keys) - 2 and keys[i + 1][0] <= f:
                i += 1
            k0, k1 = keys[i], keys[i + 1]
            te = ease(min(max((f - k0[0]) / float(k1[0] - k0[0]), 0.0), 1.0), k1[2])
            fns.append((f, tpp_pose(weapon, snap0, lerp_p(k0[1], k1[1], te), final, death)))
        create_clip(arm, name, fns)

    info = {"tpp_idle_clip": {}, "reactions_by_weapon": {}}
    # Postawy (pętla 60 klatek = 2,5 s, oddech z Idle_Loop)
    for wid, pre in TPP_WEAPONS:
        fns = [(f, tpp_pose(wid, snaps[f])) for f in sorted(snaps)] + [(60, tpp_pose(wid, snap0))]
        create_clip(arm, pre + "_Idle_TPP", fns)
        info["tpp_idle_clip"][wid] = pre + "_Idle_TPP"

    # Trafienia: lekkie 9 klatek (0,375 s), ciężkie (zachwianie z krokiem) 17 klatek (0,71 s); start i koniec = postawa TPP.
    hit_light = [
        [(0, {}, "smooth"),
         (2, dict(hips=(0.0, -0.01, 0.035), lean=-11.0, yaw=6.0, head_pitch=-14.0, arm_R=(0.02, 0.04, 0.05)), "out"),
         (5, dict(hips=(0.0, -0.005, 0.02), lean=-5.0, yaw=3.0, head_pitch=-5.0, arm_R=(0.01, 0.02, 0.02)), "smooth"),
         (9, {}, "smooth")],
        [(0, {}, "smooth"),
         (2, dict(hips=(0.015, -0.01, 0.02), lean=-5.0, yaw=-9.0, roll=8.0, head_pitch=-6.0, head_yaw=-18.0, head_roll=12.0,
                  arm_R=(0.04, 0.03, 0.03)), "out"),
         (5, dict(hips=(0.008, -0.005, 0.01), lean=-2.0, yaw=-4.0, roll=4.0, head_yaw=-7.0, head_roll=5.0), "smooth"),
         (9, {}, "smooth")],
    ]
    hit_heavy = [
        [(0, {}, "smooth"),
         (3, dict(hips=(0.0, -0.03, 0.09), lean=-18.0, yaw=10.0, head_pitch=-18.0, step_R=(0.0, 0.06, 0.08), arm_R=(0.06, 0.08, 0.08)), "out"),
         (7, dict(hips=(0.0, -0.05, 0.14), lean=-10.0, yaw=6.0, head_pitch=-6.0, step_R=(0.0, 0.0, 0.22), step_L=(0.0, 0.0, 0.04),
                  arm_R=(0.04, 0.05, 0.05)), "smooth"),
         (11, dict(hips=(0.0, -0.04, 0.10), lean=-2.0, yaw=2.0, step_R=(0.0, 0.0, 0.22), step_L=(0.0, 0.0, 0.04)), "smooth"),
         (14, dict(hips=(0.0, -0.01, 0.04), step_R=(0.0, 0.05, 0.10)), "smooth"),
         (17, {}, "smooth")],
        [(0, {}, "smooth"),
         (3, dict(hips=(0.05, -0.03, 0.06), lean=-10.0, yaw=-20.0, roll=10.0, head_yaw=-20.0, head_pitch=-10.0,
                  step_L=(0.03, 0.05, 0.05), arm_R=(0.08, 0.06, 0.04)), "out"),
         (7, dict(hips=(0.07, -0.05, 0.08), lean=-6.0, yaw=-12.0, roll=5.0, head_yaw=-8.0, step_L=(0.12, 0.0, 0.12),
                  arm_R=(0.05, 0.03, 0.02)), "smooth"),
         (11, dict(hips=(0.05, -0.04, 0.05), lean=-2.0, yaw=-5.0, step_L=(0.12, 0.0, 0.12)), "smooth"),
         (14, dict(hips=(0.02, -0.01, 0.02), step_L=(0.05, 0.05, 0.05)), "smooth"),
         (17, {}, "smooth")],
    ]

    def per_weapon(keys, wid):
        out = []
        for f, p, e in keys:
            p = dict(p)
            if "arm_R" in p:
                ar = p["arm_R"]
                if "grip2" in SPEC[wid] or "xb_left" in SPEC[wid]:
                    p["arm_L"] = ar          # obie dłonie na trzonku jadą razem
                else:
                    p["arm_L"] = (-ar[0], ar[1], ar[2])
            out.append((f, p, e))
        return out

    for wid, pre in TPP_WEAPONS:
        r = {"hit_light": [], "hit_heavy": []}
        for kind, lst, tag in (("hit_light", hit_light, "Light"), ("hit_heavy", hit_heavy, "Heavy")):
            for i, keys in enumerate(lst, 1):
                nm = "%s_Hit_%s_%02d" % (pre, tag, i)
                bake_tpp(nm, wid, per_weapon(keys, wid))
                r[kind].append(nm)
        info["reactions_by_weapon"][wid] = r

    # Śmierć: 32 klatki (1,33 s), od postawy TPP do leżenia bez ruchu (ostatnie klatki = ta sama poza).
    # Każda klatka dopasowana do podłoża (najniższy wierzchołek siatki na y=0), stopy trzymają miejsce.
    deaths = {
        "Death_Back": ([
            (0, {}, "smooth"),
            (3, dict(lean=-16.0, head_pitch=-18.0, hips=(0.0, 0.0, 0.04), arm_R=(0.05, 0.1, 0.08), arm_L=(-0.05, 0.1, 0.08)), "out"),
            (9, dict(knee=40.0, lean=-8.0, fall_x=12.0, head_pitch=-8.0, arm_t=0.15, arm_R=(0.1, 0.15, 0.1), arm_L=(-0.1, 0.15, 0.1)), "smooth"),
            (16, dict(knee=45.0, fall_x=50.0, lean=-4.0, head_pitch=8.0, arm_t=0.45, arm_R=(0.12, 0.2, 0.05), arm_L=(-0.12, 0.2, 0.05), plant=0.8, legs_t=0.5), "in"),
            (20, dict(knee=16.0, knee_L=10.0, fall_x=90.0, head_pitch=14.0, arm_t=1.0, plant=0.65, legs_t=1.0, legs_tilt=5.0), "in"),
            (23, dict(knee=20.0, knee_L=12.0, fall_x=86.0, head_pitch=-4.0, arm_t=1.0, plant=0.65, legs_t=1.0, legs_tilt=6.0), "out"),
            (27, dict(knee=12.0, knee_L=14.0, fall_x=90.0, head_yaw=30.0, arm_t=1.0, plant=0.65, legs_t=1.0, legs_tilt=6.0), "smooth"),
            (32, dict(knee=12.0, knee_L=14.0, fall_x=90.0, head_yaw=30.0, arm_t=1.0, plant=0.65, legs_t=1.0, legs_tilt=6.0), "smooth"),
        ], {"R": ((0.62, 0.1, 0.0), (0.35, 0.9, 0.0)), "L": ((-0.5, -0.2, 0.0), (-0.3, -0.9, 0.0))}),
        "Death_Forward": ([
            (0, {}, "smooth"),
            (3, dict(lean=22.0, head_pitch=20.0, hips=(0.0, 0.0, -0.02), arm_R=(-0.03, -0.05, 0.0), arm_L=(0.03, -0.05, 0.0)), "out"),
            (10, dict(knee=75.0, lean=18.0, fall_x=-8.0, arm_t=0.15), "smooth"),
            (17, dict(knee=50.0, fall_x=-50.0, lean=10.0, arm_t=0.5, plant=0.85, legs_t=0.5), "in"),
            (21, dict(shin=12.0, fall_x=-90.0, head_pitch=-15.0, arm_t=1.0, plant=0.75, legs_t=1.0), "in"),
            (24, dict(shin=18.0, fall_x=-87.0, head_pitch=-10.0, arm_t=1.0, plant=0.75, legs_t=1.0), "out"),
            (28, dict(shin=12.0, lean=12.0, head_pitch=-14.0, fall_x=-90.0, head_yaw=75.0, arm_t=1.0, plant=0.75, legs_t=1.0), "smooth"),
            (32, dict(shin=12.0, lean=12.0, head_pitch=-14.0, fall_x=-90.0, head_yaw=75.0, arm_t=1.0, plant=0.75, legs_t=1.0), "smooth"),
        ], {"R": ((0.5, 0.35, 0.0), (0.3, 0.95, 0.0)), "L": ((-0.45, 0.05, 0.0), (-0.4, 0.9, 0.0))}),
        "Death_Side": ([
            (0, {}, "smooth"),
            (3, dict(yaw=-12.0, roll=10.0, lean=-8.0, head_yaw=-20.0, head_pitch=-10.0, arm_R=(0.08, 0.08, 0.04)), "out"),
            (9, dict(knee=30.0, fall_z=-15.0, turn=10.0, lean=-5.0, arm_t=0.15, arm_R=(0.1, 0.12, 0.04)), "smooth"),
            (16, dict(knee=30.0, fall_z=-55.0, turn=25.0, fall_x=25.0, arm_t=0.5, plant=0.85, legs_t=0.5), "in"),
            # ląduje od razu na boku-plecach (przewrót w powietrzu), więc broń leży płasko już w chwili uderzenia
            (20, dict(knee=12.0, knee_L=25.0, fall_z=-90.0, turn=35.0, fall_x=52.0, arm_t=1.0, plant=0.75, legs_t=1.0), "in"),
            (24, dict(knee=12.0, knee_L=30.0, fall_z=-88.0, turn=35.0, fall_x=57.0, arm_t=1.0, plant=0.75, legs_t=1.0), "out"),
            (28, dict(knee=10.0, knee_L=30.0, fall_z=-90.0, turn=35.0, fall_x=55.0, head_yaw=-30.0, arm_t=1.0, plant=0.75, legs_t=1.0), "smooth"),
            (32, dict(knee=10.0, knee_L=30.0, fall_z=-90.0, turn=35.0, fall_x=55.0, head_yaw=-30.0, arm_t=1.0, plant=0.75, legs_t=1.0), "smooth"),
        ], {"R": ((0.15, 0.65, 0.1), (0.1, 1.0, 0.0)), "L": ((-0.3, -0.05, -0.35), (-0.2, 0.3, -0.9))}),
    }
    info["death"] = []
    for nm, (keys, hands) in deaths.items():
        bake_tpp(nm, "sword_1h", keys, hands)
        info["death"].append(nm)
    # Kusza: te same upadki, ale broń ląduje płasko (łuczysko 0,68 m poziomo, nie w ziemię).
    info["reactions_by_weapon"]["crossbow"]["death"] = []
    for nm, (keys, hands) in deaths.items():
        bake_tpp("Crossbow_" + nm, "crossbow", keys, hands)
        info["reactions_by_weapon"]["crossbow"]["death"].append("Crossbow_" + nm)

    # ------------------------------------------------------------------
    # Kusza TPP (przeciwnicy AI): celowanie (kolba w prawym barku, łoże na wprost na wysokości klatki piersiowej),
    # strzał (odrzut) i przeładowanie (pochylenie, naciąg cięciwy, bełt z pasa), jak klipy FPP, ale widziane z zewnątrz.
    # Klucz kuszy: fn(o, rot) -> ((chwyt, łoże D, rowek E, biegun łokcia R), lewa dłoń, biegun łokcia L), układ gracza.
    # ------------------------------------------------------------------
    def q_de(q):
        return q @ Vector((0.0, 1.0, 0.0)), -(q @ Vector((0.0, 0.0, 1.0)))

    def slerp_de(d0, e0, d1, e1, t):
        q0, q1 = frame_q(d0, e0), frame_q(d1, e1)
        if q0.dot(q1) < 0.0:
            q1.negate()
        return q_de(q0.slerp(q1, t))

    XB_SUPPORT = ("grip",) + SPEC["crossbow"]["xb_left"][:2]
    XB_POLE_TL = _n(SPEC["crossbow"]["xb_left"][2])

    def left_world(g, d, e, spec):
        if spec[0] == "world":
            return Vector(spec[1]), _n(spec[2]), _n(spec[3])
        pt, dl, el = (XB_GRIP_L, spec[1], spec[2]) if spec[0] == "grip" else (spec[1], spec[2], spec[3])
        return xb_point(g, d, e, pt), xb_dir(d, e, dl), xb_dir(d, e, el)

    def xk_idle():
        """Postawa Crossbow_Idle_TPP (cele z SPEC w układzie klatki piersiowej)."""
        def fn(o, rot):
            lt, ld, le, lpole, _g = ref["crossbow"]["R"]
            return (o + rot @ lt, rot @ ld, rot @ le, rot @ lpole), XB_SUPPORT, rot @ ref["crossbow"]["L"][3]
        return fn

    def xk_aim(up=0.0, back=0.0, pitch=0.0):
        """Kolba przy prawym barku (za stawem, przyśrodkowo), łoże na wprost w układzie gracza (niezależnie od skrętu
        tułowia w postawie strzeleckiej); pitch + = wylot w górę (odrzut)."""
        def fn(o, rot):
            q = Quaternion(Vector((1.0, 0.0, 0.0)), math.radians(pitch))
            d = q @ Vector((0.0, 0.0, -1.0))
            e = q @ Vector((0.0, 1.0, 0.0))
            butt = bone_p("DEF-upper_arm.R") + rot @ Vector((-0.07, 0.045 + up, -0.06 + back))
            g = butt - xb_dir(d, e, (0.0, 1.0, 0.0)) * XB_BUTT[1]
            return (g, d, e, rot @ _n((1.0, -0.5, 0.25))), XB_SUPPORT, rot @ _n((-0.4, -1.0, 0.0))
        return fn

    def xk_abs(g, d, e, left, pole_r=POLE_TR, pole_l=(-0.5, -1.0, 0.1)):
        """Cele w układzie gracza (przeładowanie: pochylenie tułowia, dłoń przy pasie)."""
        def fn(o, rot):
            return (Vector(g), _n(d), _n(e), _n(pole_r)), left, _n(pole_l)
        return fn

    def bake_xb_tpp(name, keys, snaps_loop=False):
        """keys: (klatka, parametry ciała tpp_pose, klucz kuszy, ease). snaps_loop: oddech z klatek Idle_Loop."""
        fns = []
        # pętla oddechu: klucze tylko w klatkach Idle_Loop (jak postawy TPP), resztę interpoluje Blender
        frames = sorted(snaps) + [60] if snaps_loop else range(keys[-1][0] + 1)
        for f in frames:
            i = 0
            while i < len(keys) - 2 and keys[i + 1][0] <= f:
                i += 1
            k0, k1 = keys[i], keys[i + 1]
            te = ease(min(max((f - k0[0]) / float(k1[0] - k0[0]), 0.0), 1.0), k1[3])

            def arms(o, rot, k0=k0, k1=k1, te=te):
                r0, l0, pl0 = k0[2](o, rot)
                r1, l1, pl1 = k1[2](o, rot)
                g = r0[0].lerp(r1[0], te)
                d, e = slerp_de(r0[1], r0[2], r1[1], r1[2], te)
                a0 = left_world(g, d, e, l0)
                a1 = left_world(g, d, e, l1)
                dl, el = slerp_de(a0[1], a0[2], a1[1], a1[2], te)
                tl = a0[0].lerp(a1[0], te)
                solve_arm(arm, "R", g, d, e, r0[3].lerp(r1[3], te).normalized(), True)
                solve_arm(arm, "L", tl, dl, el, pl0.lerp(pl1, te).normalized(), True)
                if os.environ.get("XB_DEBUG"):
                    bpy.context.view_layer.update()
                    for side, tp in (("R", g), ("L", tl)):
                        hw = _world(arm, arm.pose.bones["DEF-hand." + side])
                        miss = (hw.to_translation() + hw.to_3x3().normalized() @ GRIP_OFF[side] - _p2b(tp)).length
                        if miss > 0.01:
                            print("XB_MISS %s %s %.3f f=%s" % (name, side, miss, k0[0]))
            snap = snaps.get(f, snap0) if snaps_loop else snap0
            fns.append((f, tpp_pose("crossbow", snap, lerp_p(k0[1], k1[1], te), arms=arms)))
        create_clip(arm, name, fns)

    # postawa strzelecka: tułów skręcony w prawo (lewy bark do przodu), głowa na wprost, policzek nad łożem
    AIM_BODY = dict(yaw=12.0, lean=3.0, head_yaw=-14.0, head_pitch=6.0, head_roll=12.0)
    aim_keys = [(f, AIM_BODY, xk_aim(), "smooth") for f in sorted(snaps)] + [(60, AIM_BODY, xk_aim(), "smooth")]
    bake_xb_tpp("Crossbow_Aim_TPP", aim_keys, snaps_loop=True)
    bake_xb_tpp("Crossbow_Fire_TPP", [
        (0, AIM_BODY, xk_aim(), "smooth"),
        (1, dict(AIM_BODY, lean=0.0, hips=(0.0, 0.0, 0.015)), xk_aim(0.01, 0.03, 5.0), "out"),
        (3, dict(AIM_BODY, lean=2.0), xk_aim(0.004, 0.01, 1.5), "smooth"),
        (6, AIM_BODY, xk_aim(), "smooth"),
    ])
    # Przeładowanie (53 klatki jak w FPP): skłon nad kuszą skierowaną w ziemię, lewa pięść ciągnie cięciwę od łuczyska
    # do orzecha (prawa dociska łoże), bełt z pasa po lewej, do rowka, powrót do postawy.
    HOOK = ((-1.0, 0.0, 0.0), (0.0, 0.7, -0.7))
    BOLT = ((0.0, 1.0, 0.0), (0.0, 0.0, -1.0))
    SPAN = ((0.10, 1.02, -0.18), (-0.18, -0.58, -0.79), (0.0, 1.0, 0.0))
    SPAN_PUSH = ((0.12, 0.97, -0.18), (-0.15, -0.66, -0.74), (0.0, 1.0, 0.0))
    LOAD = ((0.10, 1.08, -0.10), (-0.48, -0.30, -0.82), (0.0, 1.0, 0.0))
    BELT = ("world", (-0.23, 1.00, 0.02), (0.2, -0.3, -0.93), (0.0, -1.0, 0.0))
    bend = dict(lean=31.0, yaw=12.0, hips=(0.0, -0.11, 0.08), head_pitch=12.0, head_yaw=-8.0)
    # te same klatki co Crossbow_Reload (cięciwa 60%, bełt 85% w melee_weapon_controller)
    bake_xb_tpp("Crossbow_Reload_TPP", [
        (0, {}, xk_idle(), "smooth"),
        (7, dict(lean=16.0, hips=(0.0, -0.05, 0.04), head_pitch=10.0), xk_abs(*SPAN, ("local", XB_L_STRING_UP) + HOOK), "smooth"),
        (11, bend, xk_abs(*SPAN, ("local", XB_L_STRING) + HOOK), "smooth"),
        (13, bend, xk_abs(*SPAN, ("local", XB_L_STRING) + HOOK), "smooth"),
        (30, dict(lean=10.0, hips=(0.0, -0.04, 0.03), head_pitch=8.0), xk_abs(*SPAN_PUSH, ("local", XB_L_NOCK) + HOOK), "in"),
        (33, dict(lean=10.0, hips=(0.0, -0.04, 0.03), head_pitch=8.0), xk_abs(*SPAN_PUSH, ("local", XB_L_NOCK) + HOOK), "out"),
        (37, dict(lean=6.0, yaw=-10.0, head_yaw=-15.0), xk_abs(*LOAD, BELT), "smooth"),
        (38, dict(lean=6.0, yaw=-10.0, head_yaw=-15.0), xk_abs(*LOAD, BELT), "smooth"),
        (42, dict(lean=6.0, head_pitch=6.0), xk_abs(*LOAD, ("local", XB_L_BOLT_FRONT) + BOLT), "smooth"),
        (45, dict(lean=5.0, head_pitch=6.0), xk_abs(*LOAD, ("local", XB_L_BOLT_SEAT) + BOLT), "smooth"),
        (53, {}, xk_idle(), "smooth"),
    ])
    info["crossbow"] = {"tpp_aim_clip": "Crossbow_Aim_TPP", "tpp_fire_clip": "Crossbow_Fire_TPP", "tpp_reload_clip": "Crossbow_Reload_TPP"}
    info["hit_light"] = list(info["reactions_by_weapon"]["sword_1h"]["hit_light"])
    info["hit_heavy"] = list(info["reactions_by_weapon"]["sword_1h"]["hit_heavy"])
    # Klipy zachowań (kontrakt 22.12): budowane po wszystkich istniejących klipach, więc tamte zostają bez zmian.
    build_behaviour_clips(arm, dict(
        snaps=snaps, ref=ref, SPEC=SPEC, STANCE_DROP=STANCE_DROP, STANCE_LEAN=STANCE_LEAN, HAND_Y=HAND_Y,
        bone_p=bone_p, chest_frame=chest_frame, shift_hips=shift_hips, spine_rot=spine_rot, head_rot=head_rot,
        solve_leg=solve_leg, mesh_min_y=mesh_min_y, frame_q=frame_q, q_de=q_de, slerp_de=slerp_de, lerp_p=lerp_p,
        ease=ease, arm_len=arm_len, rot_world=_rot_world, leg_len=leg_len, grip2=grip2, body_mesh=body_mesh))
    return info


# ===========================================================================
# KLIPY ZACHOWAŃ HUMANOIDÓW (kontrakt agent klipów <-> agent zachowań, 22.12)
# Wszystkie klipy na tym samym rigu (UAL 1), budowane z kluczy parametrów ciała (biodra, tułów, głowa, stopy IK)
# i celów dłoni (IK solve_arm z chwytem broni). Dłonie zawsze w trybie chwytu (środek pięści + oś broni), więc
# broń trzymana jest tak samo jak w *_Idle_TPP; lewa dłoń broni dwuręcznej/kuszy jest wyliczana z prawej
# (trzonek, przednie łoże), więc nie zsuwa się z broni w żadnej klatce.
# Rodziny klipów:
#  - "guard": postawa broni (start i koniec = <Broń>_Idle_TPP), osobny klip na każdą broń (klucz@broń),
#  - "calm": spokojna postawa z bronią opuszczoną przed sobą (start i koniec = Hum_Idle_Calm_01, klatka 0),
#    jeden klip dla każdej broni (orientacja broni bezpieczna dla wszystkich długości, sprawdzana w QA),
#  - "floor": leżenie, wstawanie, śmierć (ciało kładzione na ziemi jak w Death_*).
# Klipy z przemieszczeniem: ciało autorowane w świecie, kapsuła AI jedzie liniowo o root_travel przez cały
# klip (albo między zdarzeniami travel_start/travel_end), więc stopy na ziemi nie ślizgają się.
# Pętle w miejscu: meta "speed" (m/s), przy której stopy w fazie podporu nie ślizgają się.
# ===========================================================================
BEH_FPS = 24
BEH_WEAPONS = (("sword_1h", "Sword1H"), ("sword_2h", "TwoHand"), ("axe", "Axe"), ("dagger", "Dagger"), ("crossbow", "Crossbow"))
BEH_MELEE = ("sword_1h", "sword_2h", "axe", "dagger")
# Zasięg broni od GripRight wzdłuż osi broni (sztych/głowica, koniec trzonka/kolby), m — kontrola QA w Blenderze.
WEAPON_EXTENT = {"dagger": (0.34, -0.09), "sword_1h": (0.85, -0.12), "sword_2h": (1.27, -0.28), "axe": (0.95, -0.30), "crossbow": (0.46, -0.30)}
# Narożniki AABB siatek modeli broni (assets/models/<broń>.glb, układ korzenia broni = układ kości dłoni:
# Z = ostrze/kciuk, Y = krawędź/palce), zredukowane do punktów skrajnych; jak _weapon_min_y w testach Godota.
WEAPON_PTS = {
    "dagger": ((-0.014, -0.021, -0.1), (-0.014, 0.021, -0.1), (-0.005, -0.069, 0.06), (-0.005, -0.069, 0.106), (-0.005, -0.016, 0.34), (-0.005, 0.016, 0.34), (-0.005, 0.069, 0.059), (-0.005, 0.069, 0.106), (0.005, -0.069, 0.06), (0.005, -0.069, 0.106), (0.005, -0.016, 0.34), (0.005, 0.016, 0.34), (0.005, 0.069, 0.059), (0.005, 0.069, 0.106), (0.014, -0.021, -0.1), (0.014, 0.021, -0.1), (0.016, -0.018, -0.066)),
    "sword_1h": ((-0.014, -0.012, -0.13), (-0.014, 0.012, -0.13), (-0.01, -0.028, -0.145), (-0.01, 0.028, -0.145), (-0.005, -0.026, 0.855), (-0.005, 0.026, 0.855), (-0.004, -0.124, 0.108), (-0.004, -0.124, 0.119), (-0.004, -0.12, 0.078), (-0.004, 0.12, 0.078), (-0.004, 0.124, 0.108), (-0.004, 0.124, 0.119), (0.004, -0.124, 0.108), (0.004, -0.124, 0.119), (0.004, -0.12, 0.078), (0.004, 0.12, 0.078), (0.004, 0.124, 0.108), (0.004, 0.124, 0.119), (0.005, -0.026, 0.855), (0.005, 0.026, 0.855), (0.01, -0.028, -0.145), (0.01, 0.028, -0.145), (0.014, -0.012, -0.13), (0.014, 0.012, -0.13)),
    "sword_2h": ((-0.025, -0.025, -0.323), (-0.025, 0.025, -0.323), (-0.007, 0.199, 0.225), (-0.006, -0.194, 0.093), (-0.006, -0.03, 1.27), (-0.006, 0.03, 1.27), (-0.006, 0.194, 0.093), (-0.004, -0.211, 0.193), (-0.004, -0.211, 0.237), (-0.004, 0.211, 0.193), (-0.004, 0.211, 0.237), (0.004, -0.211, 0.193), (0.004, -0.211, 0.237), (0.004, 0.211, 0.193), (0.004, 0.211, 0.237), (0.006, -0.194, 0.093), (0.006, -0.03, 1.27), (0.006, 0.03, 1.27), (0.006, 0.194, 0.093), (0.007, -0.199, 0.205), (0.025, -0.025, -0.323), (0.025, 0.025, -0.323)),
    "axe": ((-0.025, -0.034, -0.303), (-0.025, -0.034, 0.938), (-0.025, 0.055, 0.938), (-0.024, -0.072, 0.811), (-0.024, 0.013, -0.337), (-0.024, 0.068, -0.337), (-0.008, 0.028, 0.965), (-0.008, 0.272, 0.56), (-0.008, 0.272, 0.965), (0.008, 0.028, 0.965), (0.008, 0.272, 0.56), (0.008, 0.272, 0.965), (0.024, -0.072, 0.811), (0.024, 0.013, -0.337), (0.024, 0.068, -0.337), (0.025, -0.034, -0.303), (0.025, -0.034, 0.938), (0.025, 0.055, 0.938)),
    "crossbow": ((-0.337, -0.059, -0.3), (-0.337, -0.059, 0.542), (-0.337, 0.022, -0.3), (-0.337, 0.022, 0.542), (0.326, 0.027, 0.132), (0.337, -0.059, -0.3), (0.337, -0.059, 0.542), (0.337, 0.022, -0.3), (0.337, 0.022, 0.542)),
}
# Linia ostrza BladeBase -> BladeTip (jak _min_clip_r w testach Godota); kusza bez znaczników.
WEAPON_BLADE = {"dagger": ((0.0, 0.0, 0.07), (0.0, 0.0, 0.34)), "sword_1h": ((0.0, 0.0, 0.092), (0.0, 0.0, 0.855)), "sword_2h": ((0.0, 0.0, 0.125), (0.0, 0.0, 1.27)), "axe": ((0.0, 0.14, 0.68), (0.0, 0.245, 0.93))}
# Tempo (mnożnik długości klipu) i masa broni (mnożnik amplitudy ciała) dla klipów zależnych od broni.
# TODO(blocker: B32) wartości dobrane na oko (czytelność ruchu), do potwierdzenia w grze.
BEH_TEMPO = {"dagger": 0.8, "sword_1h": 1.0, "sword_2h": 1.15, "axe": 1.3, "crossbow": 1.0}
BEH_MASS = {"dagger": 0.75, "sword_1h": 1.0, "sword_2h": 1.25, "axe": 1.4, "crossbow": 1.0}
BEH_JSON = os.path.join(PROJECT_DIR, "assets", "blender", "behaviour_clips.json")
ANIM_MAP_JSON = os.path.join(PROJECT_DIR, "data", "anim_map.json")


def build_behaviour_clips(arm, C):
    import json as _json
    snaps = C["snaps"]
    ref = C["ref"]
    TSPEC = C["SPEC"]
    bone_p = C["bone_p"]
    chest_frame = C["chest_frame"]
    shift_hips = C["shift_hips"]
    spine_rot = C["spine_rot"]
    head_rot = C["head_rot"]
    solve_leg = C["solve_leg"]
    mesh_min_y = C["mesh_min_y"]
    slerp_de = C["slerp_de"]
    lerp_p = C["lerp_p"]
    ease = C["ease"]
    _rot_world = C["rot_world"]
    leg_len = C["leg_len"]
    STANCE_DROP, STANCE_LEAN, HAND_Y = C["STANCE_DROP"], C["STANCE_LEAN"], C["HAND_Y"]
    GRIP2W = {"sword_2h": C["grip2"], "axe": C["grip2"] + 0.02}
    V = Vector

    # Ścieżki NLA wyciszone na czas pieczenia (próbkowanie Idle_Loop i frame_set bez nakładania gotowych klipów).
    tracks = list(arm.animation_data.nla_tracks)
    mute0 = [t.mute for t in tracks]
    for t in tracks:
        t.mute = True
    raw0 = sample_pose_from_action(arm, "Idle_Loop", 0)
    fing = {b: v for b, v in snaps[0].items() if "f_" in b or "thumb" in b}
    DENSE = {}
    for f in range(60):
        s = dict(sample_pose_from_action(arm, "Idle_Loop", f))
        s.update(fing)
        DENSE[f] = s
    arm.animation_data.action = None
    NEUTRAL_F = {b: raw0[b][1].copy() for b in fing}
    d0 = max((DENSE[0][b][1].rotation_difference(snaps[0][b][1]).angle for b in snaps[0]), default=0.0)
    print("BEH dense snap vs tpp snap0: %.5f rad" % d0)

    def snap_at(phase, amp=1.0):
        """Poza Idle_Loop (oddech) w fazie 0..1; amp != 1 skaluje odchylenie od klatki 0 (ciężki oddech)."""
        i = int(round(phase * 60.0)) % 60
        if abs(amp - 1.0) < 1e-6:
            return DENSE[i]
        out = {}
        for b, (l1, q1, s1) in DENSE[i].items():
            l0, q0, s0 = DENSE[0][b]
            dq = q0.rotation_difference(q1)
            dq = Quaternion(dq.axis, dq.angle * amp) if dq.angle > 1e-7 else Quaternion()
            out[b] = (l0 + (l1 - l0) * amp, q0 @ dq, s1)
        return out

    def eul(deg):
        return Euler((math.radians(deg[0]), math.radians(deg[1]), math.radians(deg[2])), "XYZ").to_quaternion()

    def to_grip(side, lt, ld, le, lpole, grip):
        """Cel dłoni z make_ref (grip=False: głowa kości dłoni) w postaci chwytu (środek pięści, kciuk, palce)."""
        if grip:
            return (V(lt), _n(ld), _n(le), _n(lpole))
        y = _n(ld)
        z = -V(le)
        z = (z - y * z.dot(y)).normalized()
        x = y.cross(z).normalized()
        r3 = Matrix((x, y, z)).transposed()
        return (V(lt) + r3 @ GRIP_OFF[side], z.copy(), y.copy(), _n(lpole))

    REFG = {w: {sd: to_grip(sd, *ref[w][sd]) for sd in "RL"} for w, _p in BEH_WEAPONS}

    def fh_dirs(side, fingers, palm):
        """Wolna dłoń: kierunek palców i wnętrza dłoni -> (kciuk, palce) w konwencji chwytu solve_arm."""
        y = _n(fingers)
        pm = _n(palm)
        pm = (pm - y * pm.dot(y)).normalized()
        xh = -pm if side == "R" else pm  # oś X kości dłoni: grzbiet (prawa) / wnętrze (lewa), zmierzone 22.12
        return xh.cross(y).normalized(), y

    def companion(w, rb, o, rot):
        t, d, e, pole = rb
        if w in GRIP2W:
            return (t - d * GRIP2W[w], d, e, rot @ REFG[w]["L"][3])
        if w == "crossbow":
            dl, el, _pl = TSPEC["crossbow"]["xb_left"]
            return (xb_point(t, d, e, XB_GRIP_L), xb_dir(d, e, dl), xb_dir(d, e, el), rot @ REFG[w]["L"][3])
        lt, ld, le, lp = REFG[w]["L"]
        return (o + rot @ lt, rot @ ld, rot @ le, rot @ lp)

    def fk_target(side):
        bpy.context.view_layer.update()
        hw = _world(arm, arm.pose.bones["DEF-hand." + side])
        r3 = hw.to_3x3().normalized()
        t = hw.to_translation() + r3 @ GRIP_OFF[side]
        el = _world(arm, arm.pose.bones["DEF-forearm." + side]).to_translation()
        s = _world(arm, arm.pose.bones["DEF-upper_arm." + side]).to_translation()
        pole = el - (s + hw.to_translation()) * 0.5
        return (_b2p(t), _b2p(r3 @ V((0.0, 0.0, 1.0))).normalized(), _b2p(r3 @ V((0.0, 1.0, 0.0))).normalized(),
                _b2p(pole).normalized() if pole.length > 1e-5 else V((0.0, -1.0, 0.0)))

    def resolve(spec, side, w, o, rot, root, fk, rb=None):
        k = spec[0]
        if k == "g":
            # postawa broni (REFG) + przesunięcie w układzie klatki + obrót broni wokół chwytu (stopnie, układ klatki)
            lt, ld, le, lp = REFG[w][side]
            dp = V(spec[1]) if len(spec) > 1 and spec[1] else V((0.0, 0.0, 0.0))
            q = eul(spec[2]) if len(spec) > 2 and spec[2] else Quaternion()
            pole = rot @ (_n(spec[3]) if len(spec) > 3 and spec[3] else lp)
            return (o + rot @ (lt + dp), rot @ (q @ ld), rot @ (q @ le), pole)
        if k == "c":
            return (o + rot @ V(spec[1]), rot @ _n(spec[2]), rot @ _n(spec[3]), rot @ _n(spec[4]))
        if k == "w":
            return (V(spec[1]) - root, _n(spec[2]), _n(spec[3]), _n(spec[4]))
        if k == "fc":
            z, y = fh_dirs(side, rot @ _n(spec[2]), rot @ _n(spec[3]))
            return (o + rot @ V(spec[1]), z, y, rot @ _n(spec[4]))
        if k == "fw":
            z, y = fh_dirs(side, _n(spec[2]), _n(spec[3]))
            return (V(spec[1]) - root, z, y, _n(spec[4]))
        if k == "cg":
            # dłoń (pięść z bronią) na ziemi: punkt w układzie klatki rzutowany na podłoże, broń płasko (jak Death_*)
            t = o + rot @ V(spec[1])
            t.y = HAND_Y if w != "crossbow" or side == "L" else 0.12
            d = rot @ _n(spec[2])
            d.y = 0.0
            d.normalize()
            e = V((d.z, 0.0, -d.x)) if not (w == "crossbow" and side == "R") else V((0.0, 1.0, 0.0))
            ow = V((t.x - o.x, 0.0, t.z - o.z))
            pole = (ow.normalized() if ow.length > 1e-4 else V((0.0, 0.0, 1.0))) + V((0.0, 0.6, 0.0))
            if len(spec) > 3 and spec[3] == "nogrip":
                # jak Death_*: cel = głowa kości dłoni (wolna lewa dłoń miecza 1H)
                tt, dd_, ee_, pp_ = to_grip(side, t, d, e, pole, False)
                return (tt, dd_, ee_, pp_)
            return (t, d, e, pole.normalized())
        if k == "fk":
            if side not in fk:
                fk[side] = fk_target(side)
            return fk[side]
        if k == "auto":
            return companion(w, rb, o, rot)
        raise ValueError(spec)

    def blend_t(a, b, t):
        if t <= 0.0:
            return a
        if t >= 1.0:
            return b
        d, e = slerp_de(a[1], a[2], b[1], b[2], t)
        return (a[0].lerp(b[0], t), V(d), V(e), a[3].lerp(b[3], t).normalized())

    def ground_clamp(tg, tip, butt, m=0.02):
        """Broń nie wchodzi w ziemię: obrót wokół chwytu (pochylenie ostrza/trzonka), aż koniec dotknie podłoża.
        Ciągłe względem pozy (fizycznie: ostrze opiera się o ziemię)."""
        t, d, e, pole = tg
        lo = (m - t.y) / tip
        hi = (t.y - m) / max(-butt, 1e-3)
        y = d.y
        if lo > hi:
            y = 0.5 * (lo + hi)
        elif y < lo:
            y = lo
        elif y > hi:
            y = hi
        y = min(max(y, -0.995), 0.995)
        if abs(y - d.y) < 1e-6:
            return tg
        h = V((d.x, 0.0, d.z))
        h = h.normalized() if h.length > 1e-4 else V((0.0, 0.0, -1.0))
        dn = h * math.sqrt(1.0 - y * y) + V((0.0, y, 0.0))
        q = d.rotation_difference(dn)
        return (t, dn, (q @ e).normalized(), pole)

    def arms_blend(w, a0, a1, te, chk=None, lfree=False):
        """Funkcja celów dłoni dla klatki między kluczami (a0, a1 = (spec prawej, spec lewej)).
        chk: bronie, dla których klip musi być poprawny (klipy wspólne: wszystkie) -> zasięg ostrza przy ziemi."""
        chk = tuple(chk) if chk else (w,)
        tip = max(WEAPON_EXTENT[x][0] for x in chk)
        butt = min(WEAPON_EXTENT[x][1] for x in chk)
        coupled = a0[1][0] == "auto" and a1[1][0] == "auto" and (w in GRIP2W or w == "crossbow")

        def fn(o, rot, root):
            fk = {}
            for sd in "RL":
                for a in (a0, a1):
                    if a[0 if sd == "R" else 1][0] == "fk":
                        fk[sd] = fk_target(sd)
            r = blend_t(resolve(a0[0], "R", w, o, rot, root, fk), resolve(a1[0], "R", w, o, rot, root, fk), te)
            if not (a0[0][0] == "cg" and a1[0][0] == "cg"):
                r = ground_clamp(r, tip, butt)
            l = blend_t(resolve(a0[1], "L", w, o, rot, root, fk, r), resolve(a1[1], "L", w, o, rot, root, fk, r), te)
            return {"R": r, "L": l, "coupled": coupled, "chk": chk, "lfree": lfree}
        return fn

    def torso_frame():
        hb, nk = bone_p("DEF-hips"), bone_p("DEF-neck")
        up = (nk - hb).normalized()
        rt = bone_p("DEF-upper_arm.R") - bone_p("DEF-upper_arm.L")
        rt = (rt - up * rt.dot(up)).normalized()
        return hb, up, rt, rt.cross(up), (nk - hb).length

    def hand_frame(side):
        """Środek pięści i osie dłoni (układ gracza): X, Y = krawędź/palce, Z = ostrze/kciuk (= układ korzenia broni)."""
        hw = _world(arm, arm.pose.bones["DEF-hand." + side])
        r3 = hw.to_3x3().normalized()
        gp = _b2p(hw.to_translation() + r3 @ GRIP_OFF[side])
        return gp, _b2p(r3 @ V((1.0, 0.0, 0.0))), _b2p(r3 @ V((0.0, 1.0, 0.0))), _b2p(r3 @ V((0.0, 0.0, 1.0)))

    def weapon_geo(side, wid):
        """(narożniki siatek broni, punkty osi/ostrza do kolizji z tułowiem, punkty ostrza do kolizji z głową)."""
        gp, X, Y, Z = hand_frame(side)
        corners = [gp + X * c[0] + Y * c[1] + Z * c[2] for c in WEAPON_PTS[wid]]
        tip_, butt_ = WEAPON_EXTENT[wid]
        line, head = [], []
        for k in range(11):
            sv = butt_ + (tip_ - butt_) * k / 10.0
            pt = gp + Z * sv
            if abs(sv) > 0.12:
                line.append(pt)
            if sv > 0.15:
                head.append(pt)
        if wid in WEAPON_BLADE:
            b0, b1 = (V(x) for x in WEAPON_BLADE[wid])
            for k in range(11):
                c = b0.lerp(b1, k / 10.0)
                pt = gp + X * c.x + Y * c.y + Z * c.z
                line.append(pt)
                head.append(pt)
        return corners, line, head

    def solve_arms_safe(tg, ground=True, ground_y=0.0):
        """IK obu rąk + korekty: przedramiona i broń poza tułowiem (elipsa 0,16 x 0,12 m jak w testach),
        ostrze z dala od głowy, broń (narożniki siatek modeli) i przedramiona nad ziemią, lewa dłoń broni dwuręcznej
        na trzonku mimo granicy zasięgu. Przesunięcia celu dłoni (sprzężone dla broni dwuręcznej i kuszy), iteracyjnie.
        tg["push"] (0..1) osłabia korekty (pozy końcowe Death_* zostają bez zmian)."""
        tg = {k: (list(v) if k in ("R", "L") else v) for k, v in tg.items()}
        coupled = tg.get("coupled", False)
        chk = tg.get("chk") or ()
        lfree = tg.get("lfree", False)
        wpush = tg.get("push", 1.0)
        NIT = 12 if wpush > 1e-3 else 1
        for it in range(NIT):
            for side in "RL":
                t, d, e, pole = tg[side]
                solve_arm(arm, side, t, d, e, pole, True)
            if it == NIT - 1:
                break
            bpy.context.view_layer.update()
            hb, up, rt, bk, hl = torso_frame()
            hd = bone_p("DEF-head") + V((0.0, 0.10, 0.0))
            delta = {"R": V((0.0, 0.0, 0.0)), "L": V((0.0, 0.0, 0.0))}
            for side in "RL":
                pts = []
                e_ = bone_p("DEF-forearm." + side)
                h_ = bone_p("DEF-hand." + side)
                pts += [(e_.lerp(h_, k / 5.0), k / 5.0) for k in range(1, 6)]
                gp = hand_frame(side)[0]
                wpts, hpts, lows = [], [], 9.0
                for wid in chk:
                    if side == "L":
                        continue
                    corners, line, head = weapon_geo(side, wid)
                    lows = min([lows] + [c.y for c in corners])
                    wpts += [(pt, 1.0) for pt in line]
                    hpts += head
                arm_low = min(pt.y for pt, _f in pts)
                best, bp, bf = 1.0, None, 1.0
                for pt, fr_ in pts + wpts:
                    dd = pt - hb
                    hh = dd.dot(up)
                    if hh < -0.05 or hh > hl:
                        continue
                    r = math.hypot(dd.dot(rt) / 0.16, dd.dot(bk) / 0.12)
                    if r < best:
                        best, bp, bf = r, dd - up * hh, fr_
                if bp is not None:
                    if bp.length < 1e-3:
                        bp = -bk * 0.01
                    # punkt blisko łokcia przesuwa się z dłonią słabiej: większy krok celu dłoni
                    dv = bp * (1.05 / max(best, 0.2) - 1.0) / max(bf, 0.4)
                    delta[side] += dv
                if hpts:
                    pt = min(hpts, key=lambda q_: (q_ - hd).length)
                    dist = (pt - hd).length
                    if dist < 0.135:
                        dd = pt - hd
                        delta[side] += (dd.normalized() if dd.length > 1e-4 else V((0.0, 0.0, -1.0))) * (0.145 - dist)
                if ground:
                    if lows < ground_y + 0.01:
                        delta[side] += V((0.0, ground_y + 0.015 - lows, 0.0))
                    elif arm_low < ground_y + 0.035:
                        delta[side] += V((0.0, ground_y + 0.04 - arm_low, 0.0))
                miss = gp - V(tg[side][0])
                if ground and coupled and miss.length > 0.008:
                    delta[side] += miss
                delta[side] *= wpush
            if coupled:
                s_ = delta["R"] + delta["L"]
                delta = {"R": s_, "L": s_}
            done = True
            for side in "RL":
                dv = delta[side]
                if dv.length > 0.004:
                    done = False
                    if dv.length > 0.15:
                        dv = dv * (0.15 / dv.length)
                    tg[side][0] = V(tg[side][0]) + dv
            if done:
                break

    def fall_q(g):
        return (Quaternion((0.0, 1.0, 0.0), math.radians(g("turn"))) @ Quaternion((1.0, 0.0, 0.0), math.radians(g("fall_x")))
                @ Quaternion((0.0, 0.0, 1.0), math.radians(g("fall_z"))))

    def bpose(w, snap, p, arms_fn, floor=False):
        """p: hips (przesunięcie), hips_yaw/hips_pitch/hips_roll, lean/yaw/roll (tułów), head_pitch/head_yaw/head_roll,
        foot_L/foot_R (cel kostki w układzie gracza; domyślnie z Idle_Loop), step_L/step_R (przesunięcie stopy),
        fyaw_L/R (obrót stopy), froll_L/R (+ pięta w górę wokół palców, - palce w górę wokół pięty),
        fk_L/fk_R (wymach ramienia FK: przód, odwiedzenie, łokieć), open_L/open_R (0 pięść .. 1 luźna dłoń),
        point_L (palec wskazujący), root (przesunięcie kapsuły AI w tej klatce: ciało autorowane w świecie),
        lift_ground (podniesienie ciała, gdy coś schodzi pod ziemię).
        floor: knee/knee_L/knee_R/shin, fall_x/fall_z/turn, legs_t/legs_tilt, plant, fit (jak Death_*)."""
        sp = TSPEC[w]

        def g(k, dflt=0.0):
            return p.get(k, dflt)
        root = V(g("root", (0.0, 0.0, 0.0)))

        def fn(a):
            apply_pose_snapshot(arm, snap)
            for side in "LR":
                op, pt = g("open_" + side), g("point_" + side)
                if op or pt:
                    for b, q0 in NEUTRAL_F.items():
                        if not b.endswith("." + side):
                            continue
                        pb = arm.pose.bones[b]
                        q = pb.rotation_quaternion.copy()
                        if op:
                            q = q.slerp(q0 if q.dot(q0) >= 0.0 else -q0, min(op, 1.0))
                        if pt and "f_index" in b:
                            q = q.slerp(Quaternion(), pt)
                        if pt and "thumb" in b:
                            q = q.slerp(q0 if q.dot(q0) >= 0.0 else -q0, pt * 0.6)
                        pb.rotation_quaternion = q
            bpy.context.view_layer.update()
            feet = {sd: bone_p("DEF-foot." + sd) for sd in "LR"}
            toes = {sd: bone_p("DEF-toe." + sd) for sd in "LR"}
            frot = {sd: _world(arm, arm.pose.bones["DEF-foot." + sd]).to_3x3().to_4x4() for sd in "LR"}
            thr = bone_p("DEF-thigh.R") - bone_p("DEF-thigh.L")
            _rot_world(arm, "DEF-hips", (0.0, 1.0, 0.0), math.degrees(math.atan2(thr.z, thr.x)))
            sk_ = 1.0 - g("legs_t") if floor else 1.0
            shift_hips(V((0.0, -STANCE_DROP, 0.0)) + V(g("hips", (0.0, 0.0, 0.0))) - root)
            bt = g("body_turn")
            piv = V(g("turn_pivot", (0.0, 0.0, 0.06))) - root
            q_bt = Quaternion(V((0.0, 1.0, 0.0)), math.radians(-bt))
            if bt:
                _rot_world(arm, "DEF-hips", (0.0, 1.0, 0.0), -bt, _p2b(piv))
            for kk, ax in (("hips_yaw", (0.0, 1.0, 0.0)), ("hips_pitch", (1.0, 0.0, 0.0)), ("hips_roll", (0.0, 0.0, 1.0))):
                if g(kk):
                    _rot_world(arm, "DEF-hips", ax, -g(kk))
            spine_rot(lean=STANCE_LEAN * sk_ + g("lean"), yaw=sp["yaw"] * sk_ + g("yaw"), roll=g("roll"))
            head_rot(pitch=(-STANCE_LEAN * 0.85 - g("lean") * 0.5) * sk_ + g("head_pitch"),
                     yaw=(-sp["yaw"] * 0.8 - g("yaw") * 0.4) * sk_ + g("head_yaw"), roll=g("head_roll"))
            for side in "LR":
                sw = p.get("fk_" + side)
                if sw:
                    sx = 1.0 if side == "R" else -1.0
                    if sw[0]:
                        _rot_world(arm, "DEF-upper_arm." + side, (1.0, 0.0, 0.0), sw[0])
                    if len(sw) > 1 and sw[1]:
                        _rot_world(arm, "DEF-upper_arm." + side, (0.0, 0.0, 1.0), sw[1] * sx)
                    if len(sw) > 2 and sw[2]:
                        bpy.context.view_layer.update()
                        _rot_world(arm, "DEF-forearm." + side, (1.0, 0.0, 0.0), sw[2])
            lt_ = g("legs_t")
            for sd in "LR":
                base = V(p["foot_" + sd]) if ("foot_" + sd) in p else feet[sd]
                tgt = base + V(g("step_" + sd, (0.0, 0.0, 0.0))) - root
                rot4 = frot[sd]
                if bt:
                    tgt = piv + q_bt @ (tgt - piv)
                    rot4 = Quaternion(_p2b((0.0, 1.0, 0.0)), math.radians(-bt)).to_matrix().to_4x4() @ rot4
                fy = g("fyaw_" + sd)
                fwd = toes[sd] - feet[sd]
                fwd.y = 0.0
                if ("fhead_" + sd) in p:
                    # kierunek stopy bezwzględnie: 0 = na wprost, + = palce na zewnątrz
                    fn_ = fwd.normalized()
                    cur = math.degrees(math.atan2(fn_.x if sd == "R" else -fn_.x, -fn_.z))
                    fy += (cur - p["fhead_" + sd]) * (1.0 if sd == "R" else -1.0)
                if bt:
                    fwd = q_bt @ fwd
                if fy:
                    qy = Quaternion(V((0.0, 1.0, 0.0)), math.radians(fy))
                    fwd = qy @ fwd
                    rot4 = Quaternion(_p2b((0.0, 1.0, 0.0)), math.radians(fy)).to_matrix().to_4x4() @ rot4
                fr = g("froll_" + sd)
                if fr:
                    fwd.normalize()
                    lat = V((0.0, 1.0, 0.0)).cross(fwd).normalized()
                    down = V((0.0, -0.09, 0.0))
                    toe_pt, heel_pt = tgt + fwd * 0.14 + down, tgt - fwd * 0.06 + down
                    piv, far = (toe_pt, heel_pt) if fr > 0.0 else (heel_pt, toe_pt)
                    ang = math.radians(abs(fr))
                    q = Quaternion(lat, ang)
                    if (piv + q @ (far - piv)).y < far.y:
                        q = Quaternion(-lat, ang)
                    tgt = piv + q @ (tgt - piv)
                    rot4 = Quaternion(_p2b(q.axis), q.angle).to_matrix().to_4x4() @ rot4
                if floor and lt_ > 0.0:
                    hj = bone_p("DEF-thigh." + sd)
                    sx = 1.0 if sd == "R" else -1.0
                    dn = V((0.0, -1.0, 0.0))
                    if g("legs_tilt"):
                        gd_ = fall_q(g).inverted() @ V((0.0, -1.0, 0.0))
                        gd_.y = 0.0
                        if gd_.length > 0.3:
                            dn = (dn + gd_.normalized() * math.tan(math.radians(g("legs_tilt")))).normalized()
                    tgt = tgt.lerp(hj + V((0.07 * sx, 0.0, 0.0)) + dn * (0.97 * leg_len[sd]), lt_)
                solve_leg(sd, tgt, rot4)
                if fr > 0.0 and not (floor and lt_ > 0.0):
                    # pięta w górę: palce zginają się w stawie śródstopia i zostają płasko na ziemi (nie wchodzą w podłoże)
                    bpy.context.view_layer.update()
                    tb = arm.pose.bones["DEF-toe." + sd]
                    th = _b2p(arm.matrix_world @ tb.head)
                    tt = _b2p(arm.matrix_world @ tb.tail)
                    tv = tt - th
                    if th.y < 0.06 and tv.y < 0.0 and tv.length > 1e-4:
                        ang = min(math.degrees(math.asin(min(-tv.y / tv.length, 1.0))), abs(fr) * 1.1)
                        hz = V((tv.x, 0.0, tv.z))
                        lat_ = V((0.0, 1.0, 0.0)).cross(hz).normalized() if hz.length > 1e-4 else V((1.0, 0.0, 0.0))
                        _rot_world(arm, "DEF-toe." + sd, tuple(lat_), ang)
                        bpy.context.view_layer.update()
                        tt2 = _b2p(arm.matrix_world @ arm.pose.bones["DEF-toe." + sd].tail)
                        if tt2.y < tt.y:
                            _rot_world(arm, "DEF-toe." + sd, tuple(lat_), -2.0 * ang)
            if floor:
                for sd in "LR":
                    kn = g("knee") + g("knee_" + sd)
                    if kn:
                        _rot_world(arm, "DEF-thigh." + sd, (1.0, 0.0, 0.0), kn * 0.6)
                        _rot_world(arm, "DEF-shin." + sd, (1.0, 0.0, 0.0), -kn * 1.2)
                        _rot_world(arm, "DEF-foot." + sd, (1.0, 0.0, 0.0), kn * 0.6)
                    if g("shin"):
                        _rot_world(arm, "DEF-shin." + sd, (1.0, 0.0, 0.0), -g("shin"))
                q = fall_q(g)
                if q.angle > 1e-5:
                    hips = arm.pose.bones["DEF-hips"]
                    wm = _world(arm, hips)
                    h = wm.to_translation()
                    qb = Quaternion(_p2b(q.axis), q.angle)
                    _set_world_matrix(arm, hips, Matrix.Translation(h) @ qb.to_matrix().to_4x4() @ Matrix.Translation(-h) @ wm)
                c0 = (feet["L"] + feet["R"]) * 0.5 + V(g("plant_off", (0.0, 0.0, 0.0))) - root
                c1 = (bone_p("DEF-foot.L") + bone_p("DEF-foot.R")) * 0.5
                dlt = (c0 - c1) * g("plant", 1.0)
                if g("death_compat"):
                    # kolejność jak w bake_tpp (Death_*): cele dłoni z pozy po dopasowaniu ciała bez rąk, ręce przed
                    # przesunięciem, potem przesunięcie z rękami -> ta sama poza końcowa co Death_Back/Forward/Side
                    o, rot = chest_frame()
                    shift_hips((dlt.x, 0.0, dlt.z))
                    lna = 0.012 - mesh_min_y(True)
                    shift_hips((-dlt.x, 0.0, -dlt.z))
                    off = V((dlt.x, lna, dlt.z))
                    tg = dict(arms_fn(o + off, rot, root))
                    for side in "RL":
                        t, d, e, pole = tg[side]
                        tg[side] = (t - off, d, e, pole)
                    tg["push"] = 1.0 - g("no_push")
                    # ciało zostanie podniesione o off.y: ziemia w tej chwili leży na y = -off.y
                    solve_arms_safe(tg, ground=True, ground_y=-off.y)
                    shift_hips((dlt.x, 0.0, dlt.z))
                    shift_hips((0.0, 0.012 - mesh_min_y(False), 0.0))
                    return
                shift_hips((dlt.x, 0.0, dlt.z))
                lift = 0.012 - mesh_min_y(not g("fit_arms"))
                shift_hips((0.0, max(lift, 0.0) + g("fit", 1.0) * min(lift, 0.0), 0.0))
            elif g("lift_ground"):
                lift = 0.006 - mesh_min_y(True)
                if lift > 0.0:
                    shift_hips((0.0, lift * g("lift_ground"), 0.0))
            o, rot = chest_frame()
            tg = dict(arms_fn(o, rot, root))
            tg["push"] = 1.0 - g("no_push")
            solve_arms_safe(tg)
        return fn

    # ------------------------------------------------------------------
    # QA w Blenderze (ziemia, broń, tułów, poślizg stóp): ostrzeżenia w logu, poprawiane przed eksportem.
    # ------------------------------------------------------------------
    QA = {}

    def torso_r(pt):
        hb, nk = bone_p("DEF-hips"), bone_p("DEF-neck")
        up = (nk - hb).normalized()
        rt = bone_p("DEF-upper_arm.R") - bone_p("DEF-upper_arm.L")
        rt = (rt - up * rt.dot(up)).normalized()
        bk = rt.cross(up)
        dd = pt - hb
        hh = dd.dot(up)
        if hh < -0.05 or hh > (nk - hb).length:
            return 9.0
        return math.hypot(dd.dot(rt) / 0.16, dd.dot(bk) / 0.12)

    def hand_axis(side):
        hw = _world(arm, arm.pose.bones["DEF-hand." + side])
        r3 = hw.to_3x3().normalized()
        return _b2p(hw.to_translation() + r3 @ GRIP_OFF[side]), _b2p(r3 @ V((0.0, 0.0, 1.0))).normalized()

    def qa_frame(name, f, weapons, with_mesh, haft_on=True, lfree=False):
        bpy.context.view_layer.update()
        q = QA.setdefault(name, dict(mesh=9.0, wy=9.0, wy_w="", torso=9.0, torso_w="", feet={}, haft=0.0))
        if with_mesh:
            q["mesh"] = min(q["mesh"], mesh_min_y(False))
        for sd in "LR":
            q["feet"].setdefault(sd, []).append((f, bone_p("DEF-foot." + sd)))
            e = bone_p("DEF-forearm." + sd)
            h = bone_p("DEF-hand." + sd)
            for k in range(1, 6):
                r = torso_r(e.lerp(h, k / 5.0))
                if r < q["torso"]:
                    q["torso"], q["torso_w"] = r, "arm%s f%d" % (sd, f)
        hd = bone_p("DEF-head") + V((0.0, 0.10, 0.0))
        for wid in weapons:
            sides = ("R",)
            for sd in sides:
                corners, line, head = weapon_geo(sd, wid)
                for pt in corners:
                    if pt.y < q["wy"]:
                        q["wy"], q["wy_w"] = pt.y, "%s%s f%d" % (wid, sd, f)
                for pt in head:
                    if (pt - hd).length < 0.13:
                        q["torso"], q["torso_w"] = min(q["torso"], 0.5), "%s%s head f%d" % (wid, sd, f)
                for pt in line:
                    r = torso_r(pt)
                    if r < q["torso"]:
                        q["torso"], q["torso_w"] = r, "%s%s f%d" % (wid, sd, f)
            if wid in GRIP2W and haft_on:
                gp, ax = hand_axis("R")
                gl, _a = hand_axis("L")
                dd = gl - gp
                q["haft"] = max(q["haft"], (dd - ax * dd.dot(ax)).length)

    META = {}
    CLIPS = {}

    def probe(w, p, arms=None, floor=False):
        """Pozuje klatkę i zwraca położenia kości (układ gracza) oraz układ klatki: do celów stałych w świecie."""
        a = arms or (("g",), ("auto",))
        bpose(w, DENSE[0], dict({"plant": 1.0, "fit": 1.0}, **p), arms_blend(w, a, a, 0.0), floor)(arm)
        bpy.context.view_layer.update()
        o, rot = chest_frame()
        out = {b: bone_p(b) for b in ("DEF-hips", "DEF-head", "DEF-neck", "DEF-foot.L", "DEF-foot.R", "DEF-shin.L", "DEF-shin.R",
                                       "DEF-hand.L", "DEF-hand.R", "DEF-upper_arm.L", "DEF-upper_arm.R")}
        out["o"], out["rot"] = o, rot
        return out

    def root_lin(D, f_end, f_start=0):
        """Kapsuła AI: ruch liniowy o wektor D od f_start do f_end (zdarzenie recover), potem stoi."""
        Dv = V(D)
        return lambda f: Dv * min(max((f - f_start) / float(max(f_end - f_start, 1)), 0.0), 1.0)

    def reg(key, clip, w=None):
        k = key if w is None else "%s@%s" % (key, w)
        lst = CLIPS.setdefault(k, [])
        if clip not in lst:
            lst.append(clip)

    def bake_b(name, w, keys, meta=None, floor=False, loop=False, layer=None, breath=1.0, check=None,
               root_fn=None, slide_v=None, snap_fn=None, auto_lift=True):
        """keys: (klatka, parametry, (spec prawej, spec lewej) | None = jak poprzedni, ease).
        layer(f, p) -> p: warstwa proceduralna (chód, drżenie). root_fn(f) -> przesunięcie kapsuły (m, układ gracza).
        check: bronie do QA (domyślnie broń klipu; klipy wspólne: wszystkie)."""
        nf = keys[-1][0]
        arms_k = []
        last = None
        for k in keys:
            a = k[2] if k[2] is not None else last
            arms_k.append(a)
            last = a
        if nf >= 40 or loop:
            cyc = max(1, int(round(nf / 60.0)))
        else:
            cyc = 0
        dflt = {"plant": 1.0, "fit": 1.0, "breath": breath}
        keys = [(k[0], dict({kk: vv for kk, vv in dflt.items() if kk in set().union(*[set(x[1]) for x in keys])}, **k[1]), k[2], k[3]) for k in keys]
        fns = []
        for f in range(nf + 1):
            i = 0
            while i < len(keys) - 2 and keys[i + 1][0] <= f:
                i += 1
            k0, k1 = keys[i], keys[i + 1]
            span = float(k1[0] - k0[0])
            te = ease(min(max((f - k0[0]) / span, 0.0), 1.0), k1[3]) if span > 0 else 1.0
            p = lerp_p(k0[1], k1[1], te)
            if auto_lift and span > 0:
                tr = min(max((f - k0[0]) / span, 0.0), 1.0)
                for sd in "LR":
                    for kk in ("step_" + sd, "foot_" + sd):
                        if kk in k0[1] or kk in k1[1]:
                            a0 = V(k0[1].get(kk, (0.0, 0.0, 0.0)))
                            a1 = V(k1[1].get(kk, (0.0, 0.0, 0.0)))
                            dd = a1 - a0
                            dd.y = 0.0
                            if dd.length > 0.01 and kk in p:
                                lift_h = max(0.035, 0.3 * dd.length) * math.sin(math.pi * tr)
                                p[kk] = (p[kk][0], p[kk][1] + lift_h, p[kk][2])
            if layer is not None:
                p = layer(f, p)
            if root_fn is not None:
                p["root"] = tuple(root_fn(f))
            if snap_fn is not None:
                snap = snap_fn(f, p)
            elif cyc:
                snap = snap_at((f * cyc / float(nf)) % 1.0, p.get("breath", breath))
            else:
                snap = DENSE[0]
            chk = check if check is not None else (w,)
            lfree = bool((meta or {}).get("left_hand_free"))
            pf = bpose(w, snap, p, arms_blend(w, arms_k[i], arms_k[i + 1], te, chk, lfree), floor)
            haft_on = arms_k[i][1][0] == "auto" and arms_k[i + 1][1][0] == "auto"

            def wrapped(a, pf=pf, f=f, chk=chk, haft_on=haft_on, lfree=lfree):
                pf(a)
                qa_frame(name, f, chk, f % (2 if floor else 4) == 0 or f == nf, haft_on, lfree)
            fns.append((f, wrapped))
        create_clip(arm, name, fns)
        arm.animation_data.nla_tracks[-1].mute = True
        m = dict(loop=loop, length=round(nf / float(BEH_FPS), 4), events={}, root_travel=0.0,
                 upper_body_only=False, weapon_safe=True)
        if meta:
            m.update(meta)
        # broń, dla której klip jest autorowany ("any" = klip wspólny, sprawdzony ze wszystkimi broniami)
        m.setdefault("weapon", "any" if check is not None and len(check) > 1 else w)
        m["events"] = {k: round(v / float(BEH_FPS), 4) if isinstance(v, (int, float)) else v for k, v in m.get("events", {}).items()}
        META[name] = m
        q = QA[name]
        # poślizg stóp: kostka nisko (planted) w dwóch kolejnych klatkach -> przesunięcie poziome
        slide = 0.0
        for sd, pts in q["feet"].items():
            y0 = min(pt.y for _f, pt in pts)
            for (fa, pa), (fb, pb) in zip(pts, pts[1:]):
                if pa.y < y0 + 0.012 and pb.y < y0 + 0.012:
                    dv = pb - pa
                    dv.y = 0.0
                    if slide_v is not None:
                        dv = dv - V(slide_v) * (-(fb - fa) / float(BEH_FPS))
                    if root_fn is not None:
                        dv = dv + (V(root_fn(fb)) - V(root_fn(fa)))
                    if dv.length > slide:
                        slide, q["slide_w"] = dv.length, "%s f%d" % (sd, fa)
        q["slide"] = slide
        bad = []
        if q["mesh"] < -0.02:
            bad.append("mesh %.3f" % q["mesh"])
        if q["wy"] < -0.03:
            bad.append("weapon_y %.3f (%s)" % (q["wy"], q["wy_w"]))
        if q["torso"] < 1.0:
            bad.append("torso %.2f (%s)" % (q["torso"], q["torso_w"]))
        if q["haft"] > 0.03:
            bad.append("haft %.3f" % q["haft"])
        if slide > 0.012:
            bad.append("slide %.3f (%s)" % (slide, q.get("slide_w", "")))
        print("BEH_QA %-34s %s" % (name, ("WARN " + ", ".join(bad)) if bad else "ok"))
        return name

    # ------------------------------------------------------------------
    # Pozy bazowe
    # ------------------------------------------------------------------
    GUARD = (("g",), ("auto",))
    # broń opuszczona przed sobą: pięść przy prawym biodrze, ostrze/łoże w przód-w dół, krawędź/rowek w górę
    CARRY_R = ("c", (0.23, -0.33, -0.17), (0.08, -0.42, -0.9), (0.0, 0.9, -0.42), (0.5, 0.0, 1.0))
    CALM = (CARRY_R, ("fk",))
    P_CALM = dict(lean=-6.0, yaw=-9.0, head_yaw=2.0, open_L=0.8)
    def calm_p(w, **kw):
        """P_CALM dla klipu broni w: wypadkowy skręt tułowia i głowy jak w klipach wspólnych (W_GEN)."""
        yw = TSPEC[w]["yaw"]
        d = dict(P_CALM, yaw=3.0 - yw, head_yaw=-2.8 + 0.4 * yw)
        for kk, vv in kw.items():
            d[kk] = d.get(kk, 0.0) + vv if kk in ("yaw", "head_yaw") else vv
        return d

    MELEE = BEH_MELEE
    W_GEN = "sword_1h"       # klipy wspólne: układ ciała jak dla miecza 1H (bez broni przy ciele)
    ALLW = tuple(w for w, _p in BEH_WEAPONS)

    def per_weapon(key, suffix, build, weapons=ALLW):
        """Klip na każdą broń: <Prefiks>_<suffix>; klucz@broń + klucz bez broni = wariant miecza 1H."""
        out = {}
        for w, pre in BEH_WEAPONS:
            if w not in weapons:
                continue
            nm = "%s_%s" % (pre, suffix)
            build(nm, w)
            reg(key, nm, w)
            if w == "sword_1h":
                reg(key, nm)
            out[w] = nm
        return out

    from types import SimpleNamespace
    B = SimpleNamespace(**{k: v for k, v in locals().items() if k != "B"})
    for fn_def in BEH_CLIP_DEFS:
        fn_def(B)

    # klipy istniejące użyte w kluczach (reakcje TPP, Death_*, PickUp_Table, Push_Loop, Interact, Weapon_*):
    # meta z długości paska NLA, żeby AI miało jeden format dla wszystkich klipów
    fps = bpy.context.scene.render.fps / bpy.context.scene.render.fps_base
    strips = {t.name: t.strips[0] for t in arm.animation_data.nla_tracks if len(t.strips)}
    pre_w = {pre: w_ for w_, pre in BEH_WEAPONS}
    death_out = {"Death_Back": "dead_back", "Death_Forward": "dead_forward", "Death_Side": "dead_side"}
    for key in sorted(CLIPS):
        for c in CLIPS[key]:
            if c in META or c not in strips:
                continue
            st = strips[c]
            ln = round((st.frame_end - st.frame_start) / fps, 4)
            pre = c.split("_")[0]
            m = dict(loop=c.endswith("_Loop"), length=ln, events={}, root_travel=0.0, upper_body_only=False, weapon_safe=True,
                     existing=True, weapon=pre_w.get(pre, "any"))
            if "_Hit_" in c:
                m.update(pose_in="guard", pose_out="guard", family="guard", events={"recover": round(ln * 0.8, 4)})
            elif c in death_out:
                m.update(pose_in="guard", pose_out=death_out[c], family="floor", events={"still": ln},
                         twitch={"Death_Back": "Hum_Death_Twitch_Back", "Death_Forward": "Hum_Death_Twitch_Forward",
                                 "Death_Side": "Hum_Death_Twitch_Side"}[c])
            else:
                # klipy UAL bez broni w dłoni (podniesienie, pchanie, interakcja, dobycie/schowanie z pleców)
                m.update(pose_in="any", pose_out="any", family="ual", left_hand_free=True,
                         note="klip UAL; zdarzenia nieustalone - TODO(blocker: B32)")
            if c.lower().endswith("_loop"):
                # import Godot (nodes/use_name_suffixes) obcina sufiks _Loop i włącza pętlę: nazwa klipu w AnimationPlayer
                gname = c[:-5]
                CLIPS[key] = [gname if x == c else x for x in CLIPS[key]]
                m["loop"] = True
                META[gname] = m
            else:
                META[c] = m

    for t, m in zip(tracks, mute0):
        t.mute = m
    for t in arm.animation_data.nla_tracks[len(tracks):]:
        t.mute = False

    out = {"behaviour_clips": {k: CLIPS[k] for k in sorted(CLIPS)}, "behaviour_meta": {k: META[k] for k in sorted(META)}}
    if os.environ.get("DAGGER_OUT"):  # tylko klipy sztyletu: bez zapisu JSON-ów
        print("BEH_STRAZNIK " + _json.dumps({k: {kk: vv for kk, vv in v.items() if kk in ("length", "events")} for k, v in META.items() if k.startswith("Dagger_")}))
        return
    with open(BEH_JSON, "w") as fh:
        _json.dump(dict(out, qa={k: {kk: (round(vv, 4) if isinstance(vv, float) else vv) for kk, vv in v.items() if kk != "feet"} for k, v in QA.items()}),
                   fh, indent=1, sort_keys=True, ensure_ascii=False)
    with open(ANIM_MAP_JSON) as fh:
        am = _json.load(fh)
    am.update(out)
    with open(ANIM_MAP_JSON, "w") as fh:
        fh.write(_json.dumps(am, indent=2, ensure_ascii=False) + "\n")
    print("BEH klipów:", len(META), "kluczy:", len(CLIPS))



BEH_CLIP_DEFS = []
BEH_ANK = 0.104   # wysokość kostki stojącej postaci (Idle_Loop), m


def beh_def(fn):
    BEH_CLIP_DEFS.append(fn)
    return fn


def _sm(t):
    t = min(max(t, 0.0), 1.0)
    return t * t * (3.0 - 2.0 * t)


def _bump(t, a, b):
    """0 poza [a, b], 1 w środku, gładko (sin^2)."""
    if t <= a or t >= b:
        return 0.0
    return math.sin(math.pi * (t - a) / (b - a)) ** 2


def beh_gait(n, cycles, dirv, stride, lift, duty=0.62, bob=0.018, sway=0.02, hip_rot=5.0, width=0.10, z0=0.06,
             heel=16.0, toe=10.0, swing=12.0, phase0=0.0, fyaw=6.0, limp=0.0, zoff=(0.0, 0.0), xoff=(0.0, 0.0),
             torso_bob=0.0):
    """Chód w miejscu (pętla n klatek, cycles kroków podwójnych): stopy IK po torze (podpór: ruch liniowy wstecz z
    prędkością speed, przenoszenie: łuk z uniesieniem lift), przetaczanie stopy (pięta/palce), bujanie i skręt
    miednicy, przeciwskręt tułowia, wymach wolnej ręki. Zwraca (warstwa, zdarzenia kroków, prędkość m/s)."""
    dv = Vector(dirv).normalized()
    fwdness = -dv.z          # 1 przód, -1 tył, 0 bok
    T = n / float(BEH_FPS) / cycles
    speed = stride / (duty * T)

    def foot(sd, f):
        off = 0.0 if sd == "L" else 0.5
        ph = (f / float(n) * cycles + phase0 + off) % 1.0
        sx = -1.0 if sd == "L" else 1.0
        base = Vector((sx * width + (xoff[0] if sd == "L" else xoff[1]), BEH_ANK, z0 + (zoff[0] if sd == "L" else zoff[1])))
        st = stride * (1.0 - limp * 0.35) if sd == "R" else stride
        if ph < duty:
            u = ph / duty
            s = 0.5 - u
            y = 0.0
            roll = heel * ((u - 0.65) / 0.35) ** 1.5 if u > 0.65 else (-toe * (1.0 - u / 0.12) if u < 0.12 else 0.0)
        else:
            u = (ph - duty) / (1.0 - duty)
            s = -0.5 + _sm(u)
            y = lift * math.sin(math.pi * u)
            roll = heel * (1.0 - u / 0.35) if u < 0.35 else (-toe * (u - 0.7) / 0.3 if u > 0.7 else 0.0)
        roll *= fwdness if fwdness > 0.0 else -0.6 * fwdness
        if fwdness < 0.0:
            roll = -roll
        pos = base + dv * (st * s) + Vector((0.0, y, 0.0))
        return pos, roll, ph

    def layer(f, p):
        p = dict(p)
        pl, rl, phl = foot("L", f)
        pr, rr, phr = foot("R", f)
        p["foot_L"], p["foot_R"] = tuple(pl), tuple(pr)
        p["froll_L"], p["froll_R"] = p.get("froll_L", 0.0) + rl, p.get("froll_R", 0.0) + rr
        p["fhead_L"], p["fhead_R"] = fyaw, fyaw
        a = 2.0 * math.pi * phl
        h = Vector(p.get("hips", (0.0, 0.0, 0.0)))
        hy = -bob * (0.5 + 0.5 * math.cos(2.0 * a))
        if limp:
            # utykanie: prawa noga oszczędzana, biodra opadają i tułów pochyla się nad zdrową nogą
            u = (phr % 1.0) / duty if phr < duty else 0.0
            hy -= limp * 0.035 * math.sin(math.pi * u) if u else 0.0
            p["roll"] = p.get("roll", 0.0) - limp * 7.0 * (math.sin(math.pi * u) if u else 0.0)
        p["hips"] = (h.x - sway * math.sin(a), h.y + hy, h.z)
        hr = hip_rot * math.cos(a) * fwdness
        p["hips_yaw"] = p.get("hips_yaw", 0.0) + hr
        p["yaw"] = p.get("yaw", 0.0) - 0.75 * hr
        p["lean"] = p.get("lean", 0.0) + torso_bob * math.cos(2.0 * a)
        if swing:
            fk = p.get("fk_L", (0.0, 0.0, 0.0))
            p["fk_L"] = (fk[0] - swing * math.cos(a) * fwdness, fk[1], fk[2] + 0.5 * swing * max(0.0, -math.cos(a)) * abs(fwdness))
        return p

    ev = {}
    for sd, off in (("step_l", 0.0), ("step_r", 0.5)):
        f = ((1.0 - (phase0 + off) % 1.0) % 1.0) * n / cycles
        ev[sd] = int(round(f)) % n
    return layer, ev, speed


@beh_def
def beh_idle_calm(B):
    """Spokojna postawa (bezczynność, patrol): Hum_Idle_Calm_01 = poza bazowa rodziny "calm"."""
    def lay1(f, p):
        a = 2.0 * math.pi * f / 120.0
        p = dict(p)
        p["hips"] = (0.018 * math.sin(a), -0.004 * (1.0 - math.cos(2.0 * a)) * 0.5, 0.0)
        p["hips_roll"] = 1.2 * math.sin(a)
        p["head_yaw"] = p.get("head_yaw", 0.0) + 9.0 * math.sin(a + 0.6) * math.sin(0.5 * a) ** 2
        p["head_pitch"] = p.get("head_pitch", 0.0) + 2.0 * math.sin(2.0 * a)
        return p
    n = 120
    B.bake_b("Hum_Idle_Calm_01", B.W_GEN, [(0, B.P_CALM, B.CALM, "lin"), (n, B.P_CALM, B.CALM, "lin")], loop=True, layer=lay1,
             check=B.ALLW, meta=dict(upper_body_only=False, pose_in="calm", pose_out="calm", family="calm"))
    B.reg("idle_calm", "Hum_Idle_Calm_01")
    # wariant 2: ciężar na prawej nodze, lewe kolano luźno, lewa dłoń zaczepiona o pas
    belt = ("fc", (-0.17, -0.47, -0.10), (0.3, -0.85, -0.4), (0.8, 0.1, 0.55), (-1.0, -0.2, 0.3))
    P2 = dict(B.P_CALM, hips=(0.045, -0.008, 0.0), hips_roll=-3.0, roll=2.5, step_L=(-0.03, 0.0, -0.04), head_roll=-3.0, open_L=0.4)

    def lay2(f, p):
        a = 2.0 * math.pi * f / 120.0
        p = dict(p)
        h = p["hips"]
        p["hips"] = (h[0] + 0.01 * math.sin(a), h[1], h[2])
        p["head_yaw"] = p.get("head_yaw", 0.0) - 14.0 * math.sin(0.5 * a) ** 2 * math.sin(a)
        p["head_pitch"] = p.get("head_pitch", 0.0) - 4.0 * math.sin(0.5 * a) ** 2
        return p
    B.bake_b("Hum_Idle_Calm_02", B.W_GEN, [(0, P2, (B.CARRY_R, belt), "lin"), (n, P2, (B.CARRY_R, belt), "lin")], loop=True, layer=lay2,
             check=B.ALLW, meta=dict(pose_in="calm_belt", pose_out="calm_belt", family="calm", left_hand_free=True))
    B.reg("idle_calm", "Hum_Idle_Calm_02")


@beh_def
def beh_walk_patrol(B):
    """Chód patrolowy (pętla w miejscu): wariant 1 swobodny, wariant 2 wolniejszy, z rozglądaniem."""
    lay, ev, v = beh_gait(24, 1, (0.0, 0.0, -1.0), 0.68, 0.075, duty=0.6, bob=0.024, sway=0.022, hip_rot=7.0, swing=18.0)
    P = dict(B.P_CALM, lean=-4.0, head_pitch=-2.0)
    B.bake_b("Hum_Patrol_Walk_01", B.W_GEN, [(0, P, B.CALM, "lin"), (24, P, B.CALM, "lin")], loop=True, layer=lay, check=B.ALLW,
             slide_v=(0.0, 0.0, -v), meta=dict(speed=round(v, 3), events=ev, pose_in="calm", pose_out="calm", family="calm"))
    lay2, ev2, v2 = beh_gait(52, 2, (0.0, 0.0, -1.0), 0.6, 0.06, duty=0.62, bob=0.016, sway=0.026, hip_rot=4.0, swing=9.0, width=0.105)

    def lay2b(f, p):
        p = lay2(f, p)
        a = 2.0 * math.pi * f / 52.0
        p["head_yaw"] = p.get("head_yaw", 0.0) + 32.0 * math.sin(a)
        p["yaw"] = p.get("yaw", 0.0) + 7.0 * math.sin(a)
        p["head_pitch"] = p.get("head_pitch", 0.0) + 3.0 * math.sin(2.0 * a)
        return p
    P2 = dict(B.P_CALM, lean=-2.0)
    B.bake_b("Hum_Patrol_Walk_02", B.W_GEN, [(0, P2, B.CALM, "lin"), (52, P2, B.CALM, "lin")], loop=True, layer=lay2b, check=B.ALLW,
             slide_v=(0.0, 0.0, -v2), meta=dict(speed=round(v2, 3), events=ev2, cycles=2, pose_in="calm", pose_out="calm", family="calm"))
    for nm in ("Hum_Patrol_Walk_01", "Hum_Patrol_Walk_02"):
        B.reg("walk_patrol", nm)
        B.reg("return_patrol", nm)


@beh_def
def beh_look_around(B):
    P, A = B.P_CALM, B.CALM

    def k(f, ease="smooth", **kw):
        return (f, dict(P, **kw), A, ease)
    # 1: powolne, szerokie rozejrzenie (głowa prowadzi, tułów i biodra dochodzą)
    B.bake_b("Hum_Look_Around_01", B.W_GEN, [
        k(0), k(10, head_yaw=20.0), k(26, head_yaw=58.0, yaw=8.0, hips_yaw=10.0, hips=(0.02, 0.0, 0.0)),
        k(40, head_yaw=60.0, yaw=10.0, hips_yaw=12.0, hips=(0.025, 0.0, 0.0), head_pitch=-4.0),
        k(58, head_yaw=-50.0, yaw=-10.0, hips_yaw=-10.0, hips=(-0.025, 0.0, 0.0)),
        k(72, head_yaw=-58.0, yaw=-12.0, hips_yaw=-12.0, hips=(-0.03, 0.0, 0.0), head_pitch=3.0),
        k(86, head_yaw=-8.0, yaw=-2.0), k(96)], check=B.ALLW,
        meta=dict(upper_body_only=True, pose_in="calm", pose_out="calm", family="calm"))
    # 2: szybkie zerknięcia w obie strony (krótkie zatrzymania, brak skrętu bioder)
    B.bake_b("Hum_Look_Around_02", B.W_GEN, [
        k(0), k(5, "out", head_yaw=38.0, yaw=4.0), k(14, head_yaw=40.0, yaw=5.0, head_pitch=-3.0),
        k(20, "out", head_yaw=-36.0, yaw=-5.0), k(30, head_yaw=-38.0, yaw=-6.0, head_pitch=2.0),
        k(36, head_yaw=12.0), k(44)], check=B.ALLW,
        meta=dict(upper_body_only=True, pose_in="calm", pose_out="calm", family="calm"))
    # 3: spojrzenie przez ramię za siebie (skręt bioder i tułowia, przeniesienie ciężaru na prawą nogę)
    B.bake_b("Hum_Look_Around_03", B.W_GEN, [
        k(0), k(8, hips=(0.03, -0.01, 0.0)),
        k(22, head_yaw=75.0, yaw=24.0, hips_yaw=20.0, hips=(0.04, -0.015, 0.01), head_pitch=-6.0, froll_L=10.0),
        k(44, head_yaw=80.0, yaw=26.0, hips_yaw=22.0, hips=(0.04, -0.015, 0.01), head_pitch=-2.0, froll_L=10.0),
        k(58, head_yaw=10.0, yaw=4.0, hips=(0.01, 0.0, 0.0)), k(70)], check=B.ALLW,
        meta=dict(upper_body_only=False, pose_in="calm", pose_out="calm", family="calm"))
    for i in (1, 2, 3):
        B.reg("look_around", "Hum_Look_Around_%02d" % i)


@beh_def
def beh_combat_enter(B):
    """Przejście ze spokojnej postawy w postawę bojową (koniec = <Broń>_Idle_TPP)."""
    def build1(nm, w):
        t = BEH_TEMPO[w]
        m = BEH_MASS[w]
        f = lambda x: int(round(x * t))
        B.bake_b(nm, w, [
            (0, B.calm_p(w), B.CALM, "smooth"),
            (f(4), B.calm_p(w, hips=(0.0, -0.03, 0.02), lean=-8.0, head_pitch=-4.0), (("c", (0.22, -0.3, -0.25), (0.1, -0.1, -1.0), (0.0, 1.0, 0.0), (0.5, 0.0, 1.0)), ("fk",)), "out"),
            (f(9), dict(hips=(0.0, -0.05 * m, -0.01), lean=4.0, head_pitch=-2.0, step_L=(0.0, 0.0, -0.03)), (("g", (0.0, 0.04, 0.03), (8.0, 0.0, 0.0)), ("auto",)), "smooth"),
            (f(12), dict(hips=(0.0, -0.012, 0.0), lean=1.0), B.GUARD, "out"),
            (f(16), {}, B.GUARD, "smooth")],
            meta=dict(pose_in="calm", pose_out="guard", family="guard", events=dict(recover=f(12))))

    def build2(nm, w):
        t = BEH_TEMPO[w]
        m = BEH_MASS[w]
        f = lambda x: int(round(x * t))
        B.bake_b(nm, w, [
            (0, B.calm_p(w), B.CALM, "smooth"),
            (f(6), B.calm_p(w, head_pitch=-6.0, lean=-2.0, hips=(0.0, 0.0, 0.03)), B.CALM, "smooth"),
            (f(14), dict(hips=(0.0, -0.06 * m, 0.06), lean=-2.0, step_R=(0.02, 0.0, 0.06), head_pitch=-4.0), (("g", (0.0, 0.06, 0.05), (-10.0, 0.0, 0.0)), ("auto",)), "smooth"),
            (f(20), dict(hips=(0.0, -0.035, 0.04), lean=3.0, step_R=(0.02, 0.0, 0.06)), B.GUARD, "out"),
            (f(26), dict(hips=(0.0, -0.01, 0.015), step_R=(0.0, 0.0, 0.0)), B.GUARD, "smooth"),
            (f(30), {}, B.GUARD, "smooth")],
            meta=dict(pose_in="calm", pose_out="guard", family="guard", events=dict(recover=f(26))))
    B.per_weapon("combat_enter", "Combat_Enter_01", build1)
    B.per_weapon("combat_enter", "Combat_Enter_02", build2)


def _G(w, dR=None, rR=None, dL=None, rL=None, poleR=None):
    """Ręce w postawie broni w z przesunięciem dR (układ klatki: x prawo, y góra, z tył) i obrotem broni rR
    (stopnie, osie klatki; +X = sztych do tyłu/w górę). Lewa dłoń: na broni (dwuręczne, kusza) albo lustrzanie
    (sztylety) / łagodniej (wolna dłoń miecza 1H)."""
    R = ("g", dR, rR, poleR) if (dR or rR or poleR) else ("g",)
    if w in ("sword_2h", "axe", "crossbow"):
        return (R, ("auto",))
    if dL is None and dR is not None:
        dL = (dR[0] * 0.3, dR[1] * 0.4, dR[2] * 0.4)
    rL = None
    return (R, ("g", dL, rL) if (dL or rL) else ("g",))


def _long(w):
    return w in ("sword_2h", "axe")


def _loopsin(f, n, k=1.0, ph=0.0):
    return math.sin(2.0 * math.pi * (k * f / float(n)) + ph)


@beh_def
def beh_move_guard(B):
    """Ruch z bronią w gardzie: ostrożny chód, krok w bok, cofanie (pętle w miejscu, meta speed)."""
    def cautious1(nm, w):
        m = BEH_MASS[w]
        lay, ev, v = beh_gait(36, 1, (0.0, 0.0, -1.0), 0.40, 0.055, duty=0.66, bob=0.012, sway=0.018, hip_rot=3.0, swing=0.0,
                              width=0.12, heel=10.0, toe=6.0, fyaw=10.0)
        P = dict(hips=(0.0, -0.10 - 0.02 * m, 0.02), lean=10.0, head_pitch=-6.0)
        A = _G(w, dR=(0.0, 0.03, -0.05), rR=(-8.0, 0.0, 0.0))

        def lay2(f, p):
            p = lay(f, p)
            p["head_yaw"] = p.get("head_yaw", 0.0) + 8.0 * _loopsin(f, 36)
            return p
        B.bake_b(nm, w, [(0, P, A, "lin"), (36, P, A, "lin")], loop=True, layer=lay2, slide_v=(0.0, 0.0, -v),
                 meta=dict(speed=round(v, 3), events=ev, pose_in="guard", pose_out="guard", family="guard"))

    def cautious2(nm, w):
        lay, ev, v = beh_gait(64, 2, (0.0, 0.0, -1.0), 0.46, 0.06, duty=0.64, bob=0.014, sway=0.02, hip_rot=3.5, swing=0.0,
                              width=0.11, heel=12.0, toe=8.0, fyaw=8.0)
        P = dict(hips=(0.0, -0.04, 0.0), lean=4.0)
        A = _G(w, dR=(0.0, -0.02, 0.0))

        def lay2(f, p):
            p = lay(f, p)
            p["head_yaw"] = p.get("head_yaw", 0.0) + 30.0 * _loopsin(f, 64)
            p["yaw"] = p.get("yaw", 0.0) + 6.0 * _loopsin(f, 64)
            p["head_pitch"] = p.get("head_pitch", 0.0) - 3.0 + 3.0 * _loopsin(f, 64, 2.0)
            return p
        B.bake_b(nm, w, [(0, P, A, "lin"), (64, P, A, "lin")], loop=True, layer=lay2, slide_v=(0.0, 0.0, -v),
                 meta=dict(speed=round(v, 3), events=ev, cycles=2, pose_in="guard", pose_out="guard", family="guard"))
    B.per_weapon("walk_cautious", "Walk_Cautious_01", cautious1)
    B.per_weapon("walk_cautious", "Walk_Cautious_02", cautious2)

    def strafe(sx):
        def build(nm, w):
            lay, ev, v = beh_gait(30, 1, (sx, 0.0, 0.0), 0.30, 0.05, duty=0.62, bob=0.012, sway=0.0, hip_rot=0.0, swing=0.0,
                                  width=0.14, z0=0.07, zoff=(-0.17, 0.17), heel=0.0, toe=0.0, fyaw=14.0)
            P = dict(hips=(0.0, -0.035, 0.0), lean=3.0, head_yaw=-6.0 * sx, yaw=-4.0 * sx)
            A = _G(w, dR=(0.0, 0.02, -0.02))
            B.bake_b(nm, w, [(0, P, A, "lin"), (30, P, A, "lin")], loop=True, layer=lay, slide_v=(sx * v, 0.0, 0.0),
                     meta=dict(speed=round(v, 3), events=ev, pose_in="guard", pose_out="guard", family="guard", direction="left" if sx < 0 else "right"))
        return build
    B.per_weapon("strafe_left", "Strafe_L", strafe(-1.0))
    B.per_weapon("strafe_right", "Strafe_R", strafe(1.0))

    def back(nm, w):
        lay, ev, v = beh_gait(32, 1, (0.0, 0.0, 1.0), 0.34, 0.045, duty=0.64, bob=0.012, sway=0.016, hip_rot=2.0, swing=0.0,
                              width=0.12, z0=0.07, zoff=(-0.08, 0.08), heel=8.0, toe=6.0, fyaw=12.0)
        P = dict(hips=(0.0, -0.04, 0.0), lean=5.0, head_pitch=-3.0)
        A = _G(w, dR=(0.0, 0.03, -0.03), rR=(-5.0, 0.0, 0.0))
        B.bake_b(nm, w, [(0, P, A, "lin"), (32, P, A, "lin")], loop=True, layer=lay, slide_v=(0.0, 0.0, v),
                 meta=dict(speed=round(v, 3), events=ev, pose_in="guard", pose_out="guard", family="guard", direction="back"))
    B.per_weapon("walk_back", "Walk_Back", back)


@beh_def
def beh_turns(B):
    """Obrót w miejscu o 90°: kapsuła AI obraca się liniowo przez cały klip (meta root_turn_deg); w klipie głowa
    i tułów prowadzą obrót, stopy stoją w świecie i przestawiają się dwoma krokami."""
    n = 22
    # stopy startują i kończą w ustawieniu z Idle (spokój): pierwsza i ostatnia klatka = Hum_Idle_Calm_01
    pr = B.probe(B.W_GEN, B.P_CALM, B.CALM)
    idle_feet = {sd: pr["DEF-foot." + sd].copy() for sd in "LR"}
    for nm, sgn in (("Hum_Turn_L90", -1.0), ("Hum_Turn_R90", 1.0)):
        lead, trail = ("L", "R") if sgn < 0 else ("R", "L")

        def fn_for(f, sgn=sgn, lead=lead, trail=trail):
            t = f / float(n)
            th = 90.0 * t                      # kąt kapsuły (świat)
            # świat: głowa i tułów wyprzedzają, biodra doganiają, na końcu wszystko = 90
            head_w = 90.0 * _sm(t / 0.55)
            torso_w = 90.0 * _sm((t - 0.05) / 0.7)
            hips_w = 90.0 * _sm((t - 0.15) / 0.75)
            p = dict(B.P_CALM)
            p["hips_yaw"] = sgn * (hips_w - th)
            p["yaw"] = B.P_CALM["yaw"] + sgn * (torso_w - hips_w)
            p["head_yaw"] = B.P_CALM["head_yaw"] + sgn * (head_w - torso_w) * 0.9
            # stopy: kąt w świecie (0 przed krokiem, 90 po kroku); lokalnie = świat - kapsuła
            for sd, (a, b) in ((lead, (0.12, 0.45)), (trail, (0.45, 0.85))):
                u = min(max((t - a) / (b - a), 0.0), 1.0)
                ww = 90.0 * _sm(u)
                phi = math.radians(sgn * (ww - th))
                base = idle_feet[sd]
                piv = Vector((0.0, base.y, 0.0))         # oś obrotu kapsuły AI
                q = Quaternion(Vector((0.0, 1.0, 0.0)), -phi)
                pos = piv + q @ (base - piv)
                pos.y += 0.07 * math.sin(math.pi * u) if 0.0 < u < 1.0 else 0.0
                p["foot_" + sd] = tuple(pos)
                p["fyaw_" + sd] = -math.degrees(phi)
                p["froll_" + sd] = 10.0 * math.sin(math.pi * u) if 0.0 < u < 0.5 else 0.0
            p["hips"] = (sgn * 0.02 * math.sin(math.pi * t), -0.01 * math.sin(math.pi * t), 0.0)
            return p
        keys = [(0, B.P_CALM, B.CALM, "lin"), (n, B.P_CALM, B.CALM, "lin")]
        B.bake_b(nm, B.W_GEN, keys, layer=lambda f, p, fn_for=fn_for: dict(fn_for(f), **{k: v for k, v in p.items() if k.startswith("open")}),
                 check=B.ALLW, meta=dict(root_turn_deg=-90.0 if sgn < 0 else 90.0, pose_in="calm", pose_out="calm", family="calm",
                                         events=dict(step_l=int(n * (0.3 if lead == "L" else 0.65)), step_r=int(n * (0.3 if lead == "R" else 0.65)))),
                 auto_lift=False)
        B.reg("turn_left" if sgn < 0 else "turn_right", nm)


def _calm_keys(B, seq):
    """seq: (klatka, przyrost parametrów, ręce|None, ease) -> klucze z bazą P_CALM i rękami CALM."""
    out = []
    for f, dp, arms, e in seq:
        p = dict(B.P_CALM)
        for k, v in dp.items():
            if k in ("yaw", "head_yaw") and k in p:
                p[k] = p[k] + v
            else:
                p[k] = v
        out.append((f, p, arms if arms is not None else B.CALM, e))
    return out


@beh_def
def beh_perception(B):
    C = B.CALM
    gen = dict(check=B.ALLW)
    calm = dict(pose_in="calm", pose_out="calm", family="calm")
    # --- zatrzymanie i nasłuch ---
    B.bake_b("Hum_Stop_Listen_01", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (6, dict(hips=(0.0, -0.015, 0.02), lean=-3.0), None, "out"),          # wyhamowanie (ciężar do tyłu)
        (14, dict(hips=(0.0, -0.02, 0.0), head_roll=14.0, head_yaw=28.0, head_pitch=4.0, yaw=4.0), None, "smooth"),
        (40, dict(hips=(0.0, -0.02, 0.0), head_roll=16.0, head_yaw=32.0, head_pitch=6.0, yaw=5.0, breath=0.4), None, "smooth"),
        (50, dict(hips=(0.0, -0.02, 0.0), head_roll=6.0, head_yaw=-12.0, head_pitch=2.0, breath=0.4), None, "smooth"),
        (62, dict(head_yaw=-4.0), None, "smooth"), (70, {}, None, "smooth")]), meta=dict(calm, upper_body_only=True, events=dict(recover=62)), **gen)
    # 2: przyklęk na pół kolana, uniesiona lewa dłoń ("cisza"), nasłuch w lewo
    hush = ("fc", (-0.18, -0.12, -0.32), (0.0, 1.0, -0.15), (0.0, 0.0, -1.0), (-1.0, -0.4, 0.2))
    B.bake_b("Hum_Stop_Listen_02", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (8, dict(hips=(0.0, -0.08, 0.02), lean=4.0, head_pitch=-2.0, open_L=1.0), (B.CARRY_R, hush), "smooth"),
        (16, dict(hips=(0.0, -0.13, 0.03), lean=8.0, head_yaw=-34.0, head_roll=-12.0, open_L=1.0, yaw=-6.0), (B.CARRY_R, hush), "smooth"),
        (44, dict(hips=(0.0, -0.13, 0.03), lean=8.0, head_yaw=-38.0, head_roll=-14.0, open_L=1.0, yaw=-7.0, breath=0.3), (B.CARRY_R, hush), "smooth"),
        (56, dict(hips=(0.0, -0.06, 0.01), lean=2.0, head_yaw=-10.0), None, "smooth"),
        (66, {}, None, "smooth")]), meta=dict(calm, left_hand_free=True, events=dict(recover=56)), **gen)
    for i in (1, 2):
        B.reg("stop_listen", "Hum_Stop_Listen_%02d" % i)
        B.reg("idle_listen", "Hum_Stop_Listen_%02d" % i) if i == 1 else None
    # --- zauważenie podejrzanego ruchu: drgnięcie i zwrot głowy ---
    for nm, sx, amp in (("Hum_Notice_01", 1.0, 1.0), ("Hum_Notice_02", -1.0, 0.7)):
        B.bake_b(nm, B.W_GEN, _calm_keys(B, [
            (0, {}, None, "smooth"),
            (2, dict(hips=(0.0, -0.012 * amp, 0.0), lean=-3.0 * amp, head_pitch=-3.0), None, "out"),       # drgnięcie
            (6, dict(head_yaw=48.0 * sx * amp, head_pitch=-4.0, yaw=8.0 * sx, hips=(0.0, -0.01, 0.0), roll=-2.0 * sx), None, "out"),
            (18, dict(head_yaw=52.0 * sx * amp, head_pitch=-6.0 + 4.0 * (sx < 0), yaw=10.0 * sx, lean=2.0 + 4.0 * (sx < 0), hips=(0.0, -0.01, 0.0)), None, "smooth"),
            (28, dict(head_yaw=20.0 * sx, yaw=4.0 * sx), None, "smooth"), (34, {}, None, "smooth")]),
            meta=dict(calm, upper_body_only=True, events=dict(commit=2, recover=28)), **gen)
        B.reg("notice", nm)
    # --- wykrycie przeciwnika: wzdrygnięcie, zwrot ciała (AI obraca kapsułę do celu), przyczajenie ---
    B.bake_b("Hum_Spot_Enemy_01", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (2, dict(hips=(0.0, 0.01, 0.02), lean=-6.0, head_pitch=-6.0, fk_L=(0.0, 12.0, 20.0)), None, "out"),
        (7, dict(hips=(0.0, -0.06, 0.0), lean=8.0, head_pitch=-6.0, step_L=(-0.03, 0.0, -0.06), fk_L=(15.0, 10.0, 30.0)), None, "smooth"),
        (20, dict(hips=(0.0, -0.06, 0.0), lean=8.0, head_pitch=-8.0, step_L=(-0.03, 0.0, -0.06), fk_L=(15.0, 10.0, 30.0)), None, "smooth"),
        (30, dict(step_L=(0.0, 0.0, 0.0)), None, "smooth")]), meta=dict(calm, events=dict(commit=2, recover=20)), **gen)
    B.bake_b("Hum_Spot_Enemy_02", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (3, dict(head_yaw=30.0, yaw=6.0, hips=(0.0, 0.0, 0.0)), None, "out"),
        (8, dict(head_yaw=0.0, hips_yaw=-6.0, hips=(0.0, -0.03, 0.03), lean=-4.0, step_R=(0.02, 0.0, 0.08)), None, "out"),  # cofnięcie o pół kroku
        (14, dict(hips=(0.0, -0.05, 0.04), lean=6.0, head_pitch=-8.0, step_R=(0.02, 0.0, 0.08)), None, "smooth"),
        (24, dict(hips=(0.0, -0.05, 0.04), lean=6.0, head_pitch=-8.0, step_R=(0.02, 0.0, 0.08)), None, "smooth"),
        (34, {}, None, "smooth")]), meta=dict(calm, events=dict(commit=3, recover=24)), **gen)
    B.reg("spot_enemy", "Hum_Spot_Enemy_01")
    B.reg("spot_enemy", "Hum_Spot_Enemy_02")
    # --- poszukiwanie ---
    B.bake_b("Hum_Search_01", B.W_GEN, _calm_keys(B, [          # zaglądanie: wychylenie w lewo do przodu
        (0, {}, None, "smooth"),
        (12, dict(hips=(-0.04, -0.04, -0.02), lean=14.0, roll=-10.0, head_yaw=-25.0, head_pitch=6.0, step_L=(-0.06, 0.0, -0.1)), None, "smooth"),
        (30, dict(hips=(-0.05, -0.05, -0.03), lean=18.0, roll=-12.0, head_yaw=-35.0, head_pitch=10.0, step_L=(-0.06, 0.0, -0.1)), None, "smooth"),
        (40, dict(hips=(-0.04, -0.04, -0.02), lean=14.0, roll=-8.0, head_yaw=10.0, head_pitch=6.0, step_L=(-0.06, 0.0, -0.1)), None, "smooth"),
        (54, {}, None, "smooth")]), meta=dict(calm, events=dict(recover=46)), **gen)
    B.bake_b("Hum_Search_02", B.W_GEN, _calm_keys(B, [          # gwałtowne odwrócenie się za siebie i powrót
        (0, {}, None, "smooth"),
        (4, dict(hips=(0.0, -0.02, 0.0), head_yaw=40.0), None, "smooth"),
        (11, dict(hips=(0.03, -0.04, 0.0), hips_yaw=40.0, yaw=26.0, head_yaw=50.0, froll_L=14.0, fhead_L=30.0), None, "out"),
        (28, dict(hips=(0.03, -0.04, 0.0), hips_yaw=42.0, yaw=28.0, head_yaw=40.0, head_pitch=-4.0, froll_L=14.0, fhead_L=30.0), None, "smooth"),
        (38, dict(hips=(0.0, -0.02, 0.0), hips_yaw=5.0, head_yaw=-20.0), None, "smooth"),
        (48, {}, None, "smooth")]), meta=dict(calm, events=dict(recover=40)), **gen)
    B.bake_b("Hum_Search_03", B.W_GEN, _calm_keys(B, [          # przykucnięcie i wypatrywanie nisko (pod krzaki)
        (0, {}, None, "smooth"),
        (12, dict(hips=(0.0, -0.24, 0.06), lean=24.0, head_pitch=-14.0, step_L=(0.0, 0.0, -0.06)), None, "smooth"),
        (24, dict(hips=(0.0, -0.26, 0.06), lean=26.0, head_pitch=-16.0, head_yaw=-30.0, step_L=(0.0, 0.0, -0.06)), None, "smooth"),
        (38, dict(hips=(0.0, -0.26, 0.06), lean=26.0, head_pitch=-16.0, head_yaw=30.0, step_L=(0.0, 0.0, -0.06)), None, "smooth"),
        (52, dict(hips=(0.0, -0.06, 0.02), lean=6.0), None, "smooth"),
        (60, {}, None, "smooth")]), meta=dict(calm, events=dict(recover=52)), **gen)
    for i in (1, 2, 3):
        B.reg("search_look", "Hum_Search_%02d" % i)
    # --- tropienie: przyklęk i dotknięcie śladu / pochylenie nad tropem ---
    touch = ("fc", (-0.05, -0.62, -0.42), (0.1, -0.9, -0.4), (0.0, -1.0, 0.0), (-1.0, 0.2, 0.3))
    kneel = dict(hips=(0.0, -0.40, 0.10), lean=30.0, head_pitch=-20.0, step_R=(0.0, 0.03, 0.22), froll_R=55.0, step_L=(0.0, 0.0, -0.08),
                 open_L=1.0, lift_ground=1.0)
    B.bake_b("Hum_Track_Ground_01", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (14, kneel, (B.CARRY_R, ("fk",)), "smooth"),
        (22, dict(kneel, lean=34.0), (B.CARRY_R, touch), "smooth"),
        (40, dict(kneel, lean=34.0, head_yaw=-14.0), (B.CARRY_R, ("fc", (-0.08, -0.62, -0.38), (0.2, -0.9, -0.3), (0.0, -1.0, 0.0), (-1.0, 0.2, 0.3))), "smooth"),
        (50, dict(kneel, lean=26.0, head_pitch=-6.0, head_yaw=20.0), (B.CARRY_R, ("fk",)), "smooth"),
        (64, {}, None, "smooth")]), meta=dict(calm, left_hand_free=True, events=dict(recover=58, rise=50)), **gen)
    B.bake_b("Hum_Track_Ground_02", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (12, dict(hips=(0.0, -0.10, 0.10), lean=30.0, head_pitch=-22.0, hips_pitch=12.0, fk_L=(20.0, 8.0, 40.0)), None, "smooth"),
        (26, dict(hips=(0.0, -0.10, 0.10), lean=30.0, head_pitch=-24.0, head_yaw=18.0, hips_pitch=12.0, fk_L=(20.0, 8.0, 40.0)), None, "smooth"),
        (40, dict(hips=(0.0, -0.10, 0.10), lean=28.0, head_pitch=-20.0, head_yaw=-16.0, hips_pitch=12.0, yaw=-6.0, fk_L=(20.0, 8.0, 40.0)), None, "smooth"),
        (54, {}, None, "smooth")]), meta=dict(calm, events=dict(recover=48)), **gen)
    B.reg("track_ground", "Hum_Track_Ground_01")
    B.reg("track_ground", "Hum_Track_Ground_02")
    # --- zgubienie celu: frustracja ---
    spread = ("fc", (-0.45, -0.25, -0.2), (-0.6, -0.3, -0.6), (0.0, 1.0, -0.2), (-0.6, -1.0, 0.2))
    B.bake_b("Hum_Lost_Target_01", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (10, dict(lean=-6.0, head_pitch=-6.0, roll=2.0, open_L=1.0, hips=(0.0, 0.0, 0.01)), (("c", (0.32, -0.25, -0.22), (0.5, -0.3, -0.8), (0.0, 1.0, -0.3), (0.8, -0.5, 0.5)), spread), "out"),
        (26, dict(lean=-4.0, head_pitch=-4.0, roll=2.0, open_L=1.0, head_yaw=14.0), (("c", (0.32, -0.25, -0.22), (0.5, -0.3, -0.8), (0.0, 1.0, -0.3), (0.8, -0.5, 0.5)), spread), "smooth"),
        (36, dict(lean=6.0, head_pitch=10.0, head_yaw=-6.0, hips=(0.0, -0.02, 0.0)), None, "smooth"),
        (50, dict(head_yaw=20.0, lean=0.0), None, "smooth"), (58, {}, None, "smooth")]),
        meta=dict(calm, left_hand_free=True, events=dict(recover=50)), **gen)
    B.bake_b("Hum_Lost_Target_02", B.W_GEN, _calm_keys(B, [     # tupnięcie i splunięcie
        (0, {}, None, "smooth"),
        (6, dict(step_L=(0.0, 0.10, -0.03), hips=(0.03, 0.0, 0.0), head_pitch=-4.0), None, "smooth"),
        (9, dict(step_L=(0.0, 0.0, -0.03), hips=(0.0, -0.04, 0.0), lean=6.0, head_pitch=8.0), None, "in"),        # tupnięcie
        (18, dict(step_L=(0.0, 0.0, -0.03), hips=(0.0, -0.02, 0.0), lean=4.0, head_pitch=4.0, head_yaw=-30.0), None, "smooth"),
        (22, dict(step_L=(0.0, 0.0, -0.03), lean=10.0, head_pitch=16.0, head_yaw=-34.0, hips=(0.0, -0.02, -0.02)), None, "out"),   # splunięcie
        (32, dict(step_L=(0.0, 0.0, -0.03), lean=2.0, head_yaw=-10.0), None, "smooth"),
        (44, {}, None, "smooth")]), meta=dict(calm, events=dict(impact=9, recover=36)), **gen)
    B.reg("lost_target", "Hum_Lost_Target_01")
    B.reg("lost_target", "Hum_Lost_Target_02")
    # --- odnalezienie tropu: zryw "mam cię" (koniec w pochyleniu do biegu) ---
    B.bake_b("Hum_Resume_Chase_01", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (4, dict(head_yaw=-20.0, head_pitch=-6.0, hips=(0.0, 0.0, 0.0), lean=-4.0), None, "out"),
        (9, dict(head_yaw=0.0, head_pitch=-10.0, hips=(0.0, -0.08, 0.04), lean=16.0, fk_L=(-20.0, 8.0, 50.0), step_R=(0.0, 0.0, 0.1), froll_R=20.0), None, "smooth"),
        (14, dict(head_pitch=-12.0, hips=(0.0, -0.06, -0.02), lean=20.0, fk_L=(-30.0, 8.0, 60.0), step_R=(0.0, 0.0, 0.1), froll_R=25.0), None, "smooth"),
        (18, dict(head_pitch=-10.0, lean=12.0, hips=(0.0, -0.03, 0.0), fk_L=(-10.0, 5.0, 40.0)), None, "smooth")]),
        meta=dict(calm, pose_out="run", events=dict(commit=4, recover=14)), **gen)
    B.reg("resume_chase", "Hum_Resume_Chase_01")


@beh_def
def beh_combat_prep(B):
    def tf(w):
        t = BEH_TEMPO[w]
        return lambda x: int(round(x * t))

    # --- postawy (pętle) ---
    def aggr1(nm, w):
        m = BEH_MASS[w]
        P = dict(hips=(0.0, -0.04, -0.02), lean=7.0 * m, head_pitch=-6.0)
        A = _G(w, dR=(0.0, 0.05, -0.07), rR=(-12.0, 0.0, 0.0))

        def lay(f, p):
            p = dict(p)
            h = p["hips"]
            p["hips"] = (h[0] + 0.01 * _loopsin(f, 48), h[1] - 0.012 * (0.5 + 0.5 * _loopsin(f, 48, 2.0)), h[2] + 0.015 * _loopsin(f, 48))
            p["lean"] = p["lean"] + 2.0 * _loopsin(f, 48)
            p["head_pitch"] = p["head_pitch"] - 1.5 * _loopsin(f, 48)
            return p
        B.bake_b(nm, w, [(0, P, A, "lin"), (48, P, A, "lin")], loop=True, layer=lay,
                 meta=dict(pose_in="guard", pose_out="guard", family="guard"))

    def aggr2(nm, w):
        P = dict(hips=(0.0, -0.05, -0.01), lean=9.0, head_pitch=-8.0)

        def lay(f, p):
            p = dict(p)
            s = _loopsin(f, 72)
            p["hips"] = (0.035 * s, p["hips"][1] - 0.008 * abs(s), p["hips"][2])
            p["hips_roll"] = -2.5 * s
            p["roll"] = 3.0 * s
            p["head_roll"] = -2.0 * s
            p["head_yaw"] = -4.0 * _loopsin(f, 72, 1.0, 0.8)
            return p
        A0 = _G(w, dR=(0.02, 0.04, -0.06), rR=(-10.0, 4.0, 0.0))
        B.bake_b(nm, w, [(0, P, A0, "lin"), (72, P, A0, "lin")], loop=True, layer=lay,
                 meta=dict(pose_in="guard", pose_out="guard", family="guard"))
    B.per_weapon("stance_aggressive", "Stance_Aggressive_01", aggr1)
    B.per_weapon("stance_aggressive", "Stance_Aggressive_02", aggr2)

    def defen1(nm, w):
        P = dict(hips=(0.0, -0.07, 0.04), lean=1.0, head_pitch=-4.0, step_R=(0.02, 0.0, 0.05))
        A = _G(w, dR=(-0.03, 0.08, 0.0 if _long(w) else 0.03), rR=(8.0, 0.0, 0.0))

        def lay(f, p):
            p = dict(p)
            h = p["hips"]
            p["hips"] = (h[0], h[1] - 0.006 * _loopsin(f, 60, 2.0), h[2] + 0.008 * _loopsin(f, 60))
            p["head_yaw"] = 5.0 * _loopsin(f, 60, 1.0, 1.3)
            return p
        B.bake_b(nm, w, [(0, P, A, "lin"), (60, P, A, "lin")], loop=True, layer=lay, auto_lift=False,
                 meta=dict(pose_in="guard_defensive", pose_out="guard_defensive", family="guard"))

    def defen2(nm, w):
        P = dict(hips=(0.0, -0.11, 0.05), lean=6.0, head_pitch=-10.0, yaw=-6.0)
        A = _G(w, dR=(-0.06, 0.12, -0.02), rR=(0.0, 0.0, 22.0), dL=(0.05, 0.12, -0.04) if w == "sword_1h" else None)

        def lay(f, p):
            p = dict(p)
            p["yaw"] = p["yaw"] + 3.0 * _loopsin(f, 56)
            p["lean"] = p["lean"] + 1.5 * _loopsin(f, 56, 2.0)
            return p
        B.bake_b(nm, w, [(0, P, A, "lin"), (56, P, A, "lin")], loop=True, layer=lay,
                 meta=dict(pose_in="guard_defensive", pose_out="guard_defensive", family="guard"))
    B.per_weapon("stance_defensive", "Stance_Defensive_01", defen1)
    B.per_weapon("stance_defensive", "Stance_Defensive_02", defen2)

    def switch(nm, w):
        f = tf(w)
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(6), dict(hips=(0.0, -0.06, 0.03), lean=3.0, yaw=-10.0), _G(w, dR=(-0.05, 0.06, 0.0), rR=(0.0, 0.0, 25.0)), "smooth"),
            (f(12), dict(hips=(0.0, -0.08, 0.02), lean=6.0, yaw=8.0, step_L=(0.0, 0.0, -0.05)), _G(w, dR=(0.04, 0.02, -0.06), rR=(-10.0, 0.0, -10.0)), "smooth"),
            (f(18), dict(hips=(0.0, -0.03, 0.0), step_L=(0.0, 0.0, -0.05)), B.GUARD, "out"),
            (f(24), {}, B.GUARD, "smooth")], meta=dict(pose_in="guard", pose_out="guard", family="guard", events=dict(recover=f(18))))
    B.per_weapon("stance_switch", "Stance_Switch", switch)

    def wait1(nm, w):
        P = dict(hips=(0.0, -0.05, 0.0), lean=5.0, froll_L=8.0, froll_R=8.0, head_pitch=-4.0)
        A = _G(w, dR=(0.0, 0.03, -0.03))

        def lay(f, p):
            p = dict(p)
            s = _loopsin(f, 40)
            p["hips"] = (p["hips"][0], p["hips"][1] + 0.012 * s, p["hips"][2] - 0.01 * s)
            p["froll_L"] = p["froll_L"] + 3.0 * s
            p["froll_R"] = p["froll_R"] + 3.0 * s
            return p
        B.bake_b(nm, w, [(0, P, A, "lin"), (40, P, A, "lin")], loop=True, layer=lay, auto_lift=False,
                 meta=dict(pose_in="guard", pose_out="guard", family="guard"))

    def wait2(nm, w):
        P = dict(hips=(0.0, -0.06, 0.0), lean=6.0, head_pitch=-5.0)
        A = _G(w, dR=(0.0, 0.02, -0.04))

        def lay(f, p):
            p = dict(p)
            s = _loopsin(f, 64)
            p["hips"] = (0.03 * s, p["hips"][1] - 0.006 * abs(s), p["hips"][2])
            p["froll_L"] = max(0.0, -s) * 12.0
            p["froll_R"] = max(0.0, s) * 12.0
            p["yaw"] = -3.0 * s
            p["head_yaw"] = 3.0 * s
            return p
        B.bake_b(nm, w, [(0, P, A, "lin"), (64, P, A, "lin")], loop=True, layer=lay, auto_lift=False,
                 meta=dict(pose_in="guard", pose_out="guard", family="guard"))
    B.per_weapon("wait_ready", "Wait_Ready_01", wait1)
    B.per_weapon("wait_ready", "Wait_Ready_02", wait2)

    # --- prowokacje ---
    def taunt1(nm, w):                       # przywołanie gestem lewej dłoni
        f = tf(w)
        come = lambda up: ("fc", (-0.14, -0.10 + 0.05 * up, -0.48), (0.0, 0.25 + 0.75 * up, -1.0 + 0.6 * up), (0.0, 1.0, 0.25), (-0.8, -0.8, 0.2))
        R = ("g", (0.04, -0.04, 0.02), (6.0, 0.0, 0.0))
        P = dict(hips=(0.0, -0.02, 0.03), lean=-4.0, head_pitch=-10.0, yaw=-6.0)
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(8), dict(P, open_L=1.0), (R, come(0.0)), "smooth"),
            (f(14), dict(P, open_L=0.25), (R, come(1.0)), "smooth"),
            (f(20), dict(P, open_L=1.0), (R, come(0.0)), "smooth"),
            (f(26), dict(P, open_L=0.25, head_roll=6.0), (R, come(1.0)), "smooth"),
            (f(34), dict(P, open_L=0.8, head_roll=4.0), (R, come(0.2)), "smooth"),
            (f(44), {}, B.GUARD, "smooth")], meta=dict(pose_in="guard", pose_out="guard", family="guard", left_hand_free=True, events=dict(recover=f(40))))

    def taunt2(nm, w):                       # uderzenie bronią (rękojeścią) o pierś
        f = tf(w)
        long_ = _long(w) or w == "crossbow"
        chest = ("c", (0.10, -0.10, -0.24), (0.45, 0.75, -0.45), (0.0, 0.5, 0.8), (0.9, -0.4, 0.3)) if not long_ else \
            ("c", (0.10, -0.06, -0.30), (0.55, 0.75, -0.35), (0.0, 0.4, 0.9), (0.9, -0.4, 0.3))
        away = ("c", (0.22, -0.02, -0.40), (0.45, 0.8, -0.4), (0.0, 0.5, 0.8), (0.9, -0.4, 0.3)) if not long_ else \
            ("c", (0.20, 0.0, -0.44), (0.55, 0.75, -0.35), (0.0, 0.4, 0.9), (0.9, -0.4, 0.3))
        L = ("auto",) if w in ("sword_2h", "axe", "crossbow") else ("g", (0.0, 0.0, 0.0))
        P = dict(lean=-8.0, head_pitch=-12.0, hips=(0.0, -0.01, 0.02))
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(7), P, (away, L), "smooth"),
            (f(10), dict(P, lean=-10.0), (chest, L), "in"),
            (f(15), P, (away, L), "out"),
            (f(18), dict(P, lean=-11.0, head_pitch=-14.0), (chest, L), "in"),
            (f(28), dict(P, lean=-6.0, head_pitch=-8.0), (away, L), "smooth"),
            (f(38), {}, B.GUARD, "smooth")], meta=dict(pose_in="guard", pose_out="guard", family="guard", events=dict(impact=f(10), recover=f(32))))

    def taunt3(nm, w):                       # rozłożenie ramion: "no chodź!"
        f = tf(w)
        Rw = ("c", (0.42, -0.05, -0.12), (0.55, 0.75, -0.3), (0.0, 0.3, 0.95), (0.6, -0.8, 0.4))
        Lw = ("fc", (-0.45, -0.06, -0.14), (-0.75, 0.2, -0.6), (0.0, 0.5, -0.85), (-0.6, -0.8, 0.4))
        P = dict(lean=-9.0, head_pitch=-14.0, hips=(0.0, 0.0, 0.03), open_L=1.0)
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(10), P, (Rw, Lw), "smooth"),
            (f(16), dict(P, lean=-12.0, head_pitch=-18.0, hips=(0.0, 0.01, 0.04)), (Rw, Lw), "smooth"),
            (f(26), dict(P, lean=-10.0, head_pitch=-12.0, head_yaw=10.0), (Rw, Lw), "smooth"),
            (f(32), dict(P, step_L=(0.0, 0.0, -0.06), lean=2.0, head_pitch=-6.0), (Rw, Lw), "smooth"),
            (f(42), {}, B.GUARD, "smooth")], meta=dict(pose_in="guard", pose_out="guard", family="guard", left_hand_free=True, events=dict(recover=f(38))))
    B.per_weapon("taunt", "Taunt_01", taunt1)
    B.per_weapon("taunt", "Taunt_02", taunt2)
    B.per_weapon("taunt", "Taunt_03", taunt3)

    # --- zastraszanie: ryk z napięciem ciała ---
    def intim1(nm, w):
        f = tf(w)
        up = ("c", (0.20, 0.22, -0.14), (0.25, 0.9, 0.25), (0.0, 0.25, -0.95), (0.9, 0.1, 0.3))
        fist = ("fc", (-0.38, -0.12, -0.18), (-0.3, 0.6, -0.6), (0.6, 0.2, -0.7), (-0.6, -0.8, 0.4))
        L = ("auto",) if w in ("sword_2h", "axe", "crossbow") else fist
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(8), dict(hips=(0.0, -0.06, 0.03), lean=10.0, head_pitch=6.0), B.GUARD, "smooth"),      # nabranie powietrza, pochylenie
            (f(16), dict(hips=(0.0, 0.0, 0.02), lean=-12.0, head_pitch=-22.0, breath=2.0), (up, L), "out"),
            (f(34), dict(hips=(0.0, -0.01, 0.02), lean=-14.0, head_pitch=-24.0, head_roll=4.0, breath=2.0), (up, L), "smooth"),
            (f(42), dict(hips=(0.0, -0.04, 0.0), lean=6.0, head_pitch=-6.0), B.GUARD, "smooth"),
            (f(50), {}, B.GUARD, "smooth")], meta=dict(pose_in="guard", pose_out="guard", family="guard", events=dict(release=f(16), recover=f(44))))

    def intim2(nm, w):
        f = tf(w)
        low = ("g", (0.10, -0.12, -0.04), (-25.0, 0.0, -20.0))
        L = ("auto",) if w in ("sword_2h", "axe", "crossbow") else ("fc", (-0.36, -0.28, -0.26), (-0.4, -0.5, -0.75), (0.6, 0.0, -0.8), (-0.6, -0.6, 0.5))
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(6), dict(hips=(0.0, -0.03, 0.02), lean=4.0), B.GUARD, "smooth"),
            (f(14), dict(hips=(0.0, -0.12, -0.03), lean=22.0, head_pitch=4.0, roll=-3.0, step_L=(0.0, 0.0, -0.08), breath=2.0), (low, L), "out"),
            (f(30), dict(hips=(0.0, -0.13, -0.03), lean=24.0, head_pitch=6.0, roll=3.0, step_L=(0.0, 0.0, -0.08), breath=2.0), (low, L), "smooth"),
            (f(40), dict(hips=(0.0, -0.04, 0.0), lean=6.0, step_L=(0.0, 0.0, -0.08)), B.GUARD, "smooth"),
            (f(48), dict(step_L=(0.0, 0.0, 0.0)), B.GUARD, "smooth")], meta=dict(pose_in="guard", pose_out="guard", family="guard", events=dict(release=f(14), recover=f(42))))
    B.per_weapon("intimidate", "Intimidate_01", intim1)
    B.per_weapon("intimidate", "Intimidate_02", intim2)

    # --- zasłonięcie się ramieniem / bronią ---
    def cover1(nm, w):
        f = tf(w)
        arm_up = ("fc", (-0.05, 0.12, -0.30), (0.9, 0.35, -0.1), (0.0, 0.0, 1.0), (-1.0, 0.0, 0.2))
        L = ("auto",) if w in ("sword_2h", "axe", "crossbow") else arm_up
        R = ("g", (0.02, 0.10, 0.0), (10.0, 0.0, 0.0))
        P = dict(hips=(0.0, -0.08, 0.05), lean=12.0, head_pitch=14.0, head_yaw=-10.0, yaw=-8.0)
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(3), P, (R, L), "out"),
            (f(12), dict(P, hips=(0.0, -0.09, 0.05)), (R, L), "smooth"),
            (f(20), {}, B.GUARD, "smooth")], meta=dict(pose_in="guard", pose_out="guard", family="guard", left_hand_free=w in ("sword_1h", "dagger"),
                                                         events=dict(commit=0, recover=f(14))))

    def cover2(nm, w):
        f = tf(w)
        hz = ("c", (0.20, 0.16, -0.36), (-0.95, 0.15, -0.2), (0.0, 1.0, 0.0), (0.9, -0.3, 0.3))
        L = ("auto",) if w in ("sword_2h", "axe", "crossbow") else ("fc", (-0.10, 0.10, -0.38), (0.6, 0.6, -0.4), (0.0, 0.0, -1.0), (-1.0, -0.3, 0.3))
        P = dict(hips=(0.0, -0.10, 0.04), lean=8.0, head_pitch=6.0, step_R=(0.02, 0.0, 0.05))
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(4), P, (hz, L), "out"),
            (f(14), dict(P, hips=(0.0, -0.12, 0.05)), (hz, L), "smooth"),
            (f(22), dict(step_R=(0.0, 0.0, 0.0)), B.GUARD, "smooth")], meta=dict(pose_in="guard", pose_out="guard", family="guard", events=dict(commit=0, recover=f(16))))
    B.per_weapon("guard_cover", "Guard_Cover_01", cover1)
    B.per_weapon("guard_cover", "Guard_Cover_02", cover2)

    # --- wyjście z walki (postawa -> spokój) ---
    def exit1(nm, w):
        f = tf(w)
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(8), dict(hips=(0.0, -0.01, 0.01), lean=2.0, head_pitch=-2.0), _G(w, dR=(0.02, -0.06, 0.0), rR=(-20.0, 0.0, 0.0)), "smooth"),
            (f(18), B.calm_p(w, lean=-7.0), B.CALM, "smooth"),
            (f(26), B.calm_p(w), B.CALM, "smooth")], meta=dict(pose_in="guard", pose_out="calm", family="guard", events=dict(recover=f(20))))
    B.per_weapon("combat_exit", "Combat_Exit", exit1)

    # --- dobycie i schowanie broni (TPP): pochwa przy lewym biodrze (1H, sztylet) lub na plecach (2H, topór, kusza) ---
    def sheath(w):
        if w in ("sword_1h", "dagger"):
            return ("c", (-0.20, -0.44, -0.10), (-0.15, -0.85, 0.5), (0.0, 0.5, 0.85), (0.6, -0.5, -0.6))
        return ("c", (0.16, 0.26, 0.06), (-0.35, -0.55, 0.75), (0.0, 0.8, 0.6), (0.9, 0.2, 0.2))

    def draw(nm, w):
        f = tf(w)
        hip = w in ("sword_1h", "dagger")
        Lfree = ("g", (0.0, 0.0, 0.0)) if w in ("sword_1h", "dagger") else ("fk",)
        mid = ("c", (0.25, -0.05, -0.30), (0.6, 0.6, -0.5), (0.0, 0.6, 0.8), (0.9, -0.4, 0.3)) if hip else \
            ("c", (0.28, 0.20, -0.20), (0.2, 0.9, 0.3), (0.0, 0.3, -0.95), (0.9, 0.1, 0.3))
        Ldr = Lfree
        B.bake_b(nm, w, [
            (0, B.calm_p(w), B.CALM, "smooth"),
            (f(8), dict(hips=(0.0, -0.02, 0.0), yaw=-14.0 if hip else 6.0, head_yaw=10.0 if hip else -6.0, lean=2.0), (sheath(w), Ldr), "smooth"),
            (f(11), dict(hips=(0.0, -0.02, 0.0), yaw=-12.0 if hip else 6.0, lean=2.0), (sheath(w), Ldr), "smooth"),
            (f(17), dict(hips=(0.0, -0.03, 0.0), yaw=6.0, lean=3.0), (mid, ("auto",) if w in ("sword_2h", "axe", "crossbow") else Ldr), "out"),
            (f(24), dict(hips=(0.0, -0.015, 0.0)), B.GUARD, "smooth"),
            (f(28), {}, B.GUARD, "smooth")], meta=dict(pose_in="calm", pose_out="guard", family="guard", left_hand_free=w in ("sword_1h", "dagger"),
                                                         events=dict(grab=f(9), release=f(17), recover=f(24))))

    def holster(nm, w):
        f = tf(w)
        hip = w in ("sword_1h", "dagger")
        mid = ("c", (0.25, -0.05, -0.30), (0.6, 0.6, -0.5), (0.0, 0.6, 0.8), (0.9, -0.4, 0.3)) if hip else \
            ("c", (0.28, 0.20, -0.20), (0.2, 0.9, 0.3), (0.0, 0.3, -0.95), (0.9, 0.1, 0.3))
        Lh = ("fk",)
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(6), dict(hips=(0.0, -0.01, 0.0), yaw=4.0), (mid, ("auto",) if w in ("sword_2h", "axe", "crossbow") else ("g",)), "smooth"),
            (f(13), dict(yaw=-14.0 if hip else 6.0, head_yaw=10.0 if hip else -6.0, lean=2.0), (sheath(w), Lh), "smooth"),
            (f(16), dict(yaw=-12.0 if hip else 6.0, lean=1.0), (sheath(w), Lh), "smooth"),
            (f(24), B.calm_p(w, lean=-7.0), (("c", (0.22, -0.36, -0.14), (0.0, -1.0, 0.0), (0.0, 0.0, -1.0), (0.5, 0.0, 1.0)), ("fk",)), "smooth"),
            (f(30), B.calm_p(w), (("c", (0.20, -0.40, -0.10), (0.0, -1.0, 0.0), (0.0, 0.0, -1.0), (0.5, 0.0, 1.0)), ("fk",)), "smooth")],
            meta=dict(pose_in="guard", pose_out="calm_unarmed", family="guard", left_hand_free=w in ("sword_1h", "dagger"), events=dict(release=f(15), recover=f(26))))
    dr = B.per_weapon("draw", "Draw_TPP", draw)
    ho = B.per_weapon("holster", "Holster_TPP", holster)
    B.CLIPS["draw"].insert(0, "Weapon_Draw")
    B.CLIPS["holster"].insert(0, "Weapon_Holster")

    # --- przygotowanie szarży i zbieranie sił (tylko broń biała) ---
    def charge_wu(nm, w):
        f = tf(w)
        m = BEH_MASS[w]
        back = _G(w, dR=(0.10, -0.08, 0.04 if _long(w) else 0.12), rR=(-30.0, 0.0, -15.0))
        P = dict(hips=(0.0, -0.14 * m, 0.04), lean=20.0, head_pitch=-14.0, step_R=(0.04, 0.0, 0.12))
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(8), P, back, "smooth"),
            (f(12), dict(P, step_R=(0.04, 0.0, 0.20), froll_R=20.0), back, "smooth"),      # skrobnięcie stopą
            (f(16), dict(P, step_R=(0.04, 0.0, 0.12)), back, "smooth"),
            (f(20), dict(P, step_R=(0.04, 0.0, 0.20), froll_R=20.0, breath=1.8), back, "smooth"),
            (f(28), dict(P, hips=(0.0, -0.16 * m, 0.0), lean=24.0, step_R=(0.04, 0.0, 0.20), froll_R=30.0, breath=1.8), back, "smooth")],
            meta=dict(pose_in="guard", pose_out="run", family="guard", events=dict(release=f(28), commit=f(20))))

    def power_wu(nm, w):
        f = tf(w)
        hi = _special_start(w)
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(8), dict(hips=(0.0, -0.05, 0.03), lean=2.0, head_pitch=-4.0), _G(w, dR=(0.0, 0.08, 0.04)), "smooth"),
            (f(22), dict(hi[0], breath=2.2), hi[1], "smooth"),
            (f(30), dict(hi[0], breath=2.2, hips=(hi[0]["hips"][0], hi[0]["hips"][1] - 0.015, hi[0]["hips"][2])), hi[1], "smooth")],
            meta=dict(pose_in="guard", pose_out="special_ready", family="guard", events=dict(release=f(30), commit=f(22))),
            layer=lambda fr, p: dict(p, head_roll=p.get("head_roll", 0.0) + (0.8 * math.sin(fr * 2.7) if fr > 14 else 0.0),
                                     roll=p.get("roll", 0.0) + (0.6 * math.sin(fr * 3.3) if fr > 14 else 0.0)))
    B.per_weapon("charge_windup", "Charge_Windup", charge_wu, B.MELEE)
    B.per_weapon("power_windup", "Power_Windup", power_wu, B.MELEE)


@beh_def
def beh_idles(B):
    """Bezczynność (rodzina calm): oddech, przenoszenie ciężaru, nerwowość, drobne czynności."""
    gen = dict(check=B.ALLW)
    calm = dict(pose_in="calm", pose_out="calm", family="calm")
    CR = B.CARRY_R
    # ciężki oddech: pochylenie, opuszczona głowa, szybszy i głębszy oddech (pętla)
    P = dict(B.P_CALM, lean=10.0, head_pitch=10.0, hips=(0.0, -0.03, 0.02), open_L=0.9)

    def heavy(f, p):
        p = dict(p)
        s = _loopsin(f, 48, 3.0)
        p["lean"] = p["lean"] + 3.0 * s
        p["head_pitch"] = p["head_pitch"] - 3.0 * s
        p["hips"] = (p["hips"][0], p["hips"][1] - 0.006 * s, p["hips"][2])
        p["fk_L"] = (2.0 * s, 4.0, 4.0)
        return p
    B.bake_b("Hum_Idle_Heavy_Breath", B.W_GEN, [(0, P, B.CALM, "lin"), (48, P, B.CALM, "lin")], loop=True, layer=heavy,
             breath=2.0, meta=dict(calm, pose_in="calm_tired", pose_out="calm_tired", upper_body_only=True), **gen)
    B.reg("idle_heavy_breath", "Hum_Idle_Heavy_Breath")
    # przenoszenie ciężaru: na prawą nogę i z powrotem (1), krok poprawiający ustawienie stóp (2)
    B.bake_b("Hum_Idle_Weight_Shift_01", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (18, dict(hips=(0.05, -0.012, 0.0), hips_roll=-3.5, roll=3.0, head_roll=-2.0, froll_L=6.0), None, "smooth"),
        (44, dict(hips=(0.055, -0.014, 0.0), hips_roll=-4.0, roll=3.5, head_roll=-3.0, head_yaw=8.0, froll_L=8.0), None, "smooth"),
        (64, {}, None, "smooth")]), meta=dict(calm, events=dict(recover=58)), auto_lift=False, **gen)
    B.bake_b("Hum_Idle_Weight_Shift_02", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (10, dict(hips=(-0.04, -0.01, 0.0), hips_roll=3.0, roll=-2.0), None, "smooth"),
        (18, dict(hips=(-0.045, -0.012, 0.0), hips_roll=3.0, roll=-2.0, step_R=(0.03, 0.0, -0.05), head_pitch=4.0), None, "smooth"),
        (30, dict(hips=(-0.01, -0.005, 0.0), step_R=(0.03, 0.0, -0.05), head_pitch=2.0), None, "smooth"),
        (40, dict(step_R=(0.0, 0.0, 0.0)), None, "smooth"), (50, {}, None, "smooth")]),
        meta=dict(calm, events=dict(step_r=18, recover=44)), **gen)
    B.reg("idle_weight_shift", "Hum_Idle_Weight_Shift_01")
    B.reg("idle_weight_shift", "Hum_Idle_Weight_Shift_02")
    # nerwowe rozglądanie: szybkie, krótkie zwroty głowy, ciało napięte (pętla)
    Pn = dict(B.P_CALM, hips=(0.0, -0.03, 0.0), lean=2.0, open_L=0.3)

    def nerv(f, p):
        p = dict(p)
        seq = (0.0, 38.0, 30.0, -34.0, -40.0, 8.0, 46.0, -12.0, 0.0)
        u = f / 72.0 * 8.0
        i = min(int(u), 7)
        t = _sm((u - i) * 2.2)
        p["head_yaw"] = p["head_yaw"] + seq[i] + (seq[i + 1] - seq[i]) * t
        p["yaw"] = p["yaw"] + 0.18 * (seq[i] + (seq[i + 1] - seq[i]) * t)
        p["head_pitch"] = 2.0 * _loopsin(f, 72, 3.0)
        p["hips"] = (0.012 * _loopsin(f, 72, 2.0), p["hips"][1], p["hips"][2])
        return p
    B.bake_b("Hum_Idle_Nervous", B.W_GEN, [(0, Pn, B.CALM, "lin"), (72, Pn, B.CALM, "lin")], loop=True, layer=nerv, breath=1.5,
             meta=dict(calm, pose_in="calm_tense", pose_out="calm_tense", upper_body_only=True), **gen)
    B.reg("idle_nervous", "Hum_Idle_Nervous")
    B.reg("fear_look", "Hum_Idle_Nervous")
    # nasłuchiwanie otoczenia (pętla): głowa przechylona, znieruchomienie, wolny oddech
    Pl = dict(B.P_CALM, head_roll=12.0, head_yaw=22.0, head_pitch=4.0)

    def listen(f, p):
        p = dict(p)
        p["head_yaw"] = p["head_yaw"] + 6.0 * _loopsin(f, 96)
        p["head_roll"] = p["head_roll"] + 3.0 * _loopsin(f, 96, 1.0, 1.0)
        return p
    B.bake_b("Hum_Idle_Listen_Hold", B.W_GEN, [(0, Pl, B.CALM, "lin"), (96, Pl, B.CALM, "lin")], loop=True, layer=listen, breath=0.5,
             meta=dict(calm, pose_in="calm_listen", pose_out="calm_listen", upper_body_only=True), **gen)
    B.reg("idle_listen", "Hum_Idle_Listen_Hold")
    # poprawianie ekwipunku: pas (1), naramiennik/pasek na lewym barku (2)
    belt = ("fc", (-0.12, -0.46, -0.14), (0.4, -0.6, -0.7), (0.6, 0.0, 0.8), (-1.0, -0.2, 0.3))
    belt2 = ("fc", (-0.02, -0.48, -0.16), (0.6, -0.5, -0.6), (0.6, 0.0, 0.8), (-1.0, -0.2, 0.3))
    B.bake_b("Hum_Idle_Fix_Gear_01", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (10, dict(head_pitch=14.0, head_yaw=-10.0, lean=4.0, open_L=0.6), (CR, belt), "smooth"),
        (16, dict(head_pitch=16.0, head_yaw=-8.0, lean=5.0, open_L=0.1, hips=(0.0, 0.006, 0.0)), (CR, belt2), "smooth"),   # podciągnięcie pasa
        (22, dict(head_pitch=16.0, head_yaw=-6.0, lean=4.0, open_L=0.1), (CR, belt), "smooth"),
        (28, dict(head_pitch=14.0, head_yaw=-8.0, lean=4.0, open_L=0.1, hips=(0.0, 0.006, 0.0)), (CR, belt2), "smooth"),
        (38, dict(head_pitch=4.0, open_L=0.8), None, "smooth"), (46, {}, None, "smooth")]),
        meta=dict(calm, left_hand_free=True, upper_body_only=True, events=dict(recover=40)), **gen)
    strap = ("fc", (-0.14, 0.10, -0.10), (0.3, 0.9, 0.2), (0.7, 0.0, -0.7), (-1.0, -0.6, 0.0))
    strap2 = ("fc", (-0.15, 0.05, -0.12), (0.2, 0.95, 0.2), (0.7, 0.0, -0.7), (-1.0, -0.6, 0.0))
    B.bake_b("Hum_Idle_Fix_Gear_02", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (12, dict(head_yaw=-28.0, head_pitch=8.0, head_roll=-6.0, roll=-3.0, open_L=0.2), (CR, strap), "smooth"),
        (20, dict(head_yaw=-30.0, head_pitch=10.0, head_roll=-6.0, roll=-5.0, open_L=0.1, hips_roll=1.5), (CR, strap2), "smooth"),
        (28, dict(head_yaw=-26.0, head_pitch=8.0, head_roll=-4.0, roll=-2.0, open_L=0.1), (CR, strap), "smooth"),
        (34, dict(head_yaw=-26.0, head_pitch=8.0, roll=-4.0, open_L=0.1), (CR, strap2), "smooth"),
        (46, dict(head_yaw=-6.0, open_L=0.8), None, "smooth"), (54, {}, None, "smooth")]),
        meta=dict(calm, left_hand_free=True, upper_body_only=True, events=dict(recover=48)), **gen)
    B.reg("idle_fix_gear", "Hum_Idle_Fix_Gear_01")
    B.reg("idle_fix_gear", "Hum_Idle_Fix_Gear_02")
    # drapanie się po karku
    nape = lambda a: ("fc", (-0.06 + 0.02 * a, 0.20, 0.04), (0.6, 0.3, 0.7), (0.0, 0.0, 1.0), (-0.6, 0.6, -0.3))
    B.bake_b("Hum_Idle_Scratch", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (12, dict(head_pitch=12.0, head_roll=-10.0, open_L=0.5), (CR, nape(0.0)), "smooth"),
        (16, dict(head_pitch=13.0, head_roll=-11.0, open_L=0.6), (CR, nape(1.0)), "smooth"),
        (20, dict(head_pitch=13.0, head_roll=-11.0, open_L=0.5), (CR, nape(0.0)), "smooth"),
        (24, dict(head_pitch=14.0, head_roll=-12.0, open_L=0.6), (CR, nape(1.0)), "smooth"),
        (28, dict(head_pitch=13.0, head_roll=-10.0, open_L=0.5), (CR, nape(0.0)), "smooth"),
        (40, dict(head_pitch=2.0, open_L=0.8), None, "smooth"), (48, {}, None, "smooth")]),
        meta=dict(calm, left_hand_free=True, upper_body_only=True, events=dict(recover=42)), **gen)
    B.reg("idle_scratch", "Hum_Idle_Scratch")
    # otrzepywanie: lewa dłoń klepie prawe ramię i udo
    sh = lambda a: ("fc", (0.10 + 0.03 * a, 0.02 - 0.05 * a, -0.14), (0.6, -0.5, -0.6), (0.6, 0.0, 0.8), (-1.0, -0.6, 0.0))
    th = lambda a: ("fc", (0.02, -0.52 - 0.06 * a, -0.18), (0.3, -0.9, -0.2), (0.0, 0.0, 1.0), (-1.0, 0.0, 0.3))
    B.bake_b("Hum_Idle_Dust_Off", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (8, dict(head_yaw=18.0, head_pitch=10.0, yaw=-6.0, open_L=1.0), (CR, sh(0.0)), "smooth"),
        (11, dict(head_yaw=20.0, head_pitch=12.0, yaw=-6.0, open_L=1.0), (CR, sh(1.0)), "in"),
        (14, dict(head_yaw=18.0, head_pitch=10.0, yaw=-6.0, open_L=1.0), (CR, sh(0.0)), "smooth"),
        (17, dict(head_yaw=20.0, head_pitch=12.0, yaw=-6.0, open_L=1.0), (CR, sh(1.0)), "in"),
        (26, dict(head_pitch=22.0, lean=16.0, hips=(0.0, -0.03, 0.05), open_L=1.0), (CR, th(0.0)), "smooth"),
        (29, dict(head_pitch=22.0, lean=17.0, hips=(0.0, -0.03, 0.05), open_L=1.0), (CR, th(1.0)), "in"),
        (32, dict(head_pitch=22.0, lean=16.0, hips=(0.0, -0.03, 0.05), open_L=1.0), (CR, th(0.0)), "smooth"),
        (35, dict(head_pitch=22.0, lean=17.0, hips=(0.0, -0.03, 0.05), open_L=1.0), (CR, th(1.0)), "in"),
        (46, dict(open_L=0.8), None, "smooth"), (54, {}, None, "smooth")]),
        meta=dict(calm, left_hand_free=True, events=dict(recover=48)), **gen)
    B.reg("idle_dust_off", "Hum_Idle_Dust_Off")
    # rozprostowanie: przeciąganie z rękami w górę, broń w prawej dłoni sztychem w górę
    upR = ("c", (0.22, 0.42, -0.02), (0.15, 0.95, -0.1), (0.0, 0.1, -1.0), (0.9, 0.0, 0.3))
    upL = ("fc", (-0.22, 0.44, -0.02), (-0.15, 0.95, 0.0), (0.0, 0.0, -1.0), (-0.9, 0.0, 0.3))
    B.bake_b("Hum_Idle_Stretch", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (14, dict(lean=-10.0, head_pitch=-16.0, hips=(0.0, 0.01, 0.02), froll_L=10.0, froll_R=10.0, open_L=1.0, breath=1.8), (upR, upL), "smooth"),
        (30, dict(lean=-14.0, head_pitch=-20.0, roll=6.0, hips=(0.0, 0.015, 0.03), froll_L=14.0, froll_R=14.0, open_L=1.0, breath=1.8), (upR, upL), "smooth"),
        (40, dict(lean=-10.0, head_pitch=-12.0, roll=-6.0, hips=(0.0, 0.01, 0.02), froll_L=6.0, froll_R=6.0, open_L=1.0), (upR, upL), "smooth"),
        (56, dict(lean=4.0, head_pitch=4.0, open_L=0.8), None, "smooth"), (66, {}, None, "smooth")]),
        meta=dict(calm, left_hand_free=True, events=dict(recover=58)), auto_lift=False, **gen)
    B.reg("idle_stretch", "Hum_Idle_Stretch")
    # ziewanie: zasłonięcie ust lewą dłonią
    mouth = ("fc", (-0.02, 0.24, -0.20), (0.7, 0.4, 0.2), (0.3, 0.0, 0.95), (-0.9, -0.4, 0.2))
    B.bake_b("Hum_Idle_Yawn", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (10, dict(lean=-4.0, head_pitch=-14.0, breath=2.0), None, "smooth"),
        (20, dict(lean=-6.0, head_pitch=-20.0, open_L=1.0, breath=2.0), (CR, mouth), "smooth"),
        (36, dict(lean=-5.0, head_pitch=-18.0, head_roll=4.0, open_L=1.0, breath=2.0), (CR, mouth), "smooth"),
        (46, dict(lean=2.0, head_pitch=4.0, head_roll=-4.0, open_L=0.8), None, "smooth"),
        (52, dict(head_roll=4.0), None, "smooth"), (60, {}, None, "smooth")]),
        meta=dict(calm, left_hand_free=True, upper_body_only=True, events=dict(recover=50)), **gen)
    B.reg("idle_yawn", "Hum_Idle_Yawn")
    # drzemka na stojąco (pętla): głowa opada i podrywa się lekko, kolana luźne, wolny głęboki oddech
    Pd = dict(B.P_CALM, head_pitch=26.0, lean=6.0, hips=(0.0, -0.035, 0.02), head_roll=6.0, open_L=1.0)

    def doze(f, p):
        p = dict(p)
        s = _loopsin(f, 120)
        nod = max(0.0, math.sin(2.0 * math.pi * f / 120.0 * 2.0)) ** 6
        p["head_pitch"] = p["head_pitch"] + 6.0 * s - 10.0 * nod
        p["lean"] = p["lean"] + 2.0 * s
        p["hips"] = (0.012 * _loopsin(f, 120, 1.0, 0.7), p["hips"][1] - 0.006 * s, p["hips"][2])
        return p
    B.bake_b("Hum_Idle_Doze", B.W_GEN, [(0, Pd, B.CALM, "lin"), (120, Pd, B.CALM, "lin")], loop=True, layer=doze, breath=1.6,
             meta=dict(calm, pose_in="doze", pose_out="doze"), **gen)
    B.reg("idle_doze", "Hum_Idle_Doze")
    B.bake_b("Hum_Idle_Doze_Wake", B.W_GEN, [
        (0, Pd, B.CALM, "smooth"),
        (3, dict(Pd, head_pitch=-10.0, lean=-8.0, hips=(0.0, 0.0, 0.03), head_roll=0.0, open_L=0.2, fk_L=(5.0, 20.0, 30.0)), B.CALM, "out"),   # zerwanie się
        (8, dict(B.P_CALM, head_yaw=B.P_CALM["head_yaw"] + 40.0, head_pitch=-4.0, lean=-4.0, hips=(0.0, -0.03, 0.02), open_L=0.3), B.CALM, "smooth"),
        (16, dict(B.P_CALM, head_yaw=B.P_CALM["head_yaw"] - 36.0, head_pitch=-2.0, hips=(0.0, -0.03, 0.01), open_L=0.3), B.CALM, "smooth"),
        (24, dict(B.P_CALM, head_pitch=6.0, head_roll=8.0), B.CALM, "smooth"),
        (34, B.P_CALM, B.CALM, "smooth")], meta=dict(calm, pose_in="doze", events=dict(commit=0, recover=24)), **gen)
    B.reg("idle_doze_wake", "Hum_Idle_Doze_Wake")


@beh_def
def beh_environment(B):
    gen = dict(check=B.ALLW)
    calm = dict(pose_in="calm", pose_out="calm", family="calm")
    CR = B.CARRY_R
    # podniesienie przedmiotu z ziemi lewą dłonią (przysiad z wykrokiem), upuszczenie
    grab = ("fc", (-0.10, -0.66, -0.50), (0.1, -0.95, -0.3), (0.0, -0.3, -1.0), (-1.0, 0.0, 0.4))
    squat = dict(hips=(0.0, -0.36, 0.10), lean=34.0, head_pitch=-12.0, step_L=(-0.02, 0.0, -0.10), step_R=(0.03, 0.0, 0.06), froll_R=20.0, open_L=1.0,
                 lift_ground=1.0)
    B.bake_b("Hum_Pickup_Ground", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (12, squat, (CR, grab), "smooth"),
        (16, dict(squat, open_L=0.15), (CR, grab), "smooth"),
        (30, dict(open_L=0.15, head_pitch=6.0), (CR, ("fc", (-0.20, -0.30, -0.30), (0.2, -0.3, -0.9), (0.6, 0.6, -0.3), (-1.0, -0.4, 0.3))), "smooth"),
        (40, dict(open_L=0.15), (CR, ("fc", (-0.22, -0.32, -0.26), (0.2, -0.4, -0.9), (0.6, 0.6, -0.3), (-1.0, -0.4, 0.3))), "smooth")]),
        meta=dict(calm, pose_out="calm_holding", left_hand_free=True, events=dict(grab=15, recover=34)), **gen)
    B.CLIPS.setdefault("pickup", []).extend(["PickUp_Table", "Hum_Pickup_Ground"])
    B.bake_b("Hum_Drop_Item", B.W_GEN, _calm_keys(B, [
        (0, dict(open_L=0.15), (CR, ("fc", (-0.22, -0.32, -0.26), (0.2, -0.4, -0.9), (0.6, 0.6, -0.3), (-1.0, -0.4, 0.3))), "smooth"),
        (8, dict(open_L=0.15, head_pitch=10.0, lean=6.0), (CR, ("fc", (-0.28, -0.28, -0.40), (0.0, -0.3, -0.95), (0.0, -1.0, 0.0), (-1.0, -0.4, 0.3))), "smooth"),
        (11, dict(open_L=1.0, head_pitch=12.0, lean=6.0), (CR, ("fc", (-0.28, -0.30, -0.40), (0.0, -0.3, -0.95), (0.0, -1.0, 0.0), (-1.0, -0.4, 0.3))), "out"),
        (22, dict(head_pitch=4.0), None, "smooth"), (28, {}, None, "smooth")]),
        meta=dict(calm, pose_in="calm_holding", left_hand_free=True, events=dict(release=11, recover=22)), **gen)
    B.reg("drop", "Hum_Drop_Item")
    # przeskok przez niską przeszkodę (~0,6 m): podparcie lewą dłonią, nogi bokiem, lądowanie (root_travel 1,6 m)
    D = 1.6
    nf = 30
    sup = ("fw", (-0.15, 0.62, -0.75), (0.0, -0.2, -1.0), (0.0, -1.0, 0.0), (-1.0, 0.3, 0.3))
    B.bake_b("Hum_Vault_Low", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (6, dict(hips=(0.0, -0.10, -0.25), lean=18.0, step_L=(0.0, 0.0, -0.45), open_L=1.0), (CR, sup), "smooth"),
        (10, dict(hips=(0.05, 0.30, -0.70), lean=26.0, roll=-14.0, step_L=(0.10, 0.62, -0.75), step_R=(0.12, 0.66, -0.55), froll_R=30.0, open_L=1.0), (CR, sup), "smooth"),
        (14, dict(hips=(0.10, 0.34, -1.00), lean=16.0, roll=-10.0, step_L=(0.18, 0.66, -1.20), step_R=(0.05, 0.62, -1.10), open_L=1.0), (CR, ("fk",)), "smooth"),
        (19, dict(hips=(0.02, -0.12, -1.55), lean=14.0, step_L=(0.0, 0.0, -1.60), step_R=(0.0, 0.0, -1.50), head_pitch=6.0), None, "in"),
        (24, dict(hips=(0.0, -0.05, -1.60), lean=6.0, step_L=(0.0, 0.0, -1.60), step_R=(0.0, 0.0, -1.60)), None, "smooth"),
        (nf, dict(hips=(0.0, 0.0, -D), step_L=(0.0, 0.0, -D), step_R=(0.0, 0.0, -D)), None, "smooth")]),
        root_fn=B.root_lin((0.0, 0.0, -D), nf - 4), meta=dict(calm, root_travel=D, root_dir=1, left_hand_free=True,
                                                               events=dict(commit=0, impact=19, recover=nf - 4)), **gen)
    B.reg("vault_low", "Hum_Vault_Low")
    # wspięcie na występ ~1,2 m (root: 0,7 m w przód; AI podnosi kapsułę o 1,2 m w zdarzeniu "rise")
    nf = 44
    H = 1.2
    ledgeL = ("fw", (-0.20, H + 0.04, -0.42), (0.0, -0.3, -1.0), (0.0, -1.0, 0.0), (-1.0, 0.5, 0.2))
    ledgeR = ("w", (0.22, H + 0.08, -0.38), (0.2, -0.15, -1.0), (0.0, 1.0, 0.0), (1.0, 0.5, 0.2))
    B.bake_b("Hum_Climb_Up", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (6, dict(hips=(0.0, -0.12, 0.0), lean=6.0, head_pitch=-20.0, open_L=1.0), (CR, ("fk",)), "smooth"),
        (12, dict(hips=(0.0, 0.10, -0.10), lean=8.0, head_pitch=-12.0, step_L=(0.0, 0.20, -0.18), froll_R=30.0, open_L=1.0), (ledgeR, ledgeL), "smooth"),
        (20, dict(hips=(0.0, 0.42, -0.22), lean=20.0, head_pitch=-4.0, step_L=(0.0, 0.62, -0.30), step_R=(0.0, 0.45, -0.20), open_L=1.0), (ledgeR, ledgeL), "smooth"),
        (28, dict(hips=(0.0, 0.92, -0.45), lean=36.0, head_pitch=-2.0, step_L=(-0.02, H, -0.52), step_R=(0.05, 0.95, -0.35), froll_R=20.0, open_L=1.0), (ledgeR, ledgeL), "smooth"),
        (36, dict(hips=(0.0, H - 0.08, -0.62), lean=14.0, step_L=(0.0, H, -0.62), step_R=(0.0, H, -0.66)), None, "smooth"),
        (nf, dict(hips=(0.0, H, -0.7), step_L=(0.0, H, -0.7), step_R=(0.0, H, -0.7)), None, "smooth")]),
        root_fn=lambda f: Vector((0.0, H * _sm((f - 20) / 16.0), -0.7 * min(f / 40.0, 1.0))),
        meta=dict(calm, root_travel=0.7, root_dir=1, root_rise=H, left_hand_free=True, events=dict(commit=0, rise=20, recover=40)), **gen)
    B.reg("climb_up", "Hum_Climb_Up")
    # zeskok (do ~1,5 m): wybicie, lot, lądowanie z amortyzacją (root 0,8 m w przód; AI opuszcza kapsułę)
    nf = 30
    B.bake_b("Hum_Jump_Down", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (5, dict(hips=(0.0, -0.10, 0.02), lean=12.0, head_pitch=10.0, froll_L=10.0, froll_R=10.0), None, "smooth"),
        (9, dict(hips=(0.0, 0.06, -0.30), lean=4.0, step_L=(0.0, 0.22, -0.32), step_R=(0.0, 0.18, -0.26), fk_L=(10.0, 35.0, 20.0)), None, "out"),
        (15, dict(hips=(0.0, -0.02, -0.70), lean=2.0, step_L=(0.0, 0.10, -0.80), step_R=(0.0, 0.10, -0.76), fk_L=(10.0, 30.0, 20.0)), None, "smooth"),
        (17, dict(hips=(0.0, -0.30, -0.78), lean=26.0, head_pitch=6.0, step_L=(0.0, 0.0, -0.82), step_R=(0.0, 0.0, -0.76), fk_L=(25.0, 20.0, 40.0)), None, "in"),
        (23, dict(hips=(0.0, -0.18, -0.80), lean=16.0, step_L=(0.0, 0.0, -0.82), step_R=(0.0, 0.0, -0.76)), None, "out"),
        (nf, dict(hips=(0.0, 0.0, -0.80), step_L=(0.0, 0.0, -0.80), step_R=(0.0, 0.0, -0.80)), None, "smooth")]),
        root_fn=B.root_lin((0.0, 0.0, -0.8), 26), auto_lift=False,
        meta=dict(calm, root_travel=0.8, root_dir=1, root_drop=True, events=dict(commit=5, impact=17, recover=26)), **gen)
    B.reg("jump_down", "Hum_Jump_Down")
    # przeciskanie bokiem (pętla w miejscu, ruch w lewo; AI obraca postać bokiem do szczeliny)
    lay, ev, v = beh_gait(36, 1, (-1.0, 0.0, 0.0), 0.24, 0.035, duty=0.68, bob=0.008, sway=0.0, hip_rot=0.0, swing=0.0,
                          width=0.13, heel=0.0, toe=0.0, fyaw=0.0)
    Ps = dict(B.P_CALM, hips_yaw=-70.0, yaw=B.P_CALM["yaw"] - 5.0, head_yaw=B.P_CALM["head_yaw"] - 18.0, lean=0.0, hips=(0.0, -0.05, 0.0),
              open_L=1.0)
    flat = ("fc", (-0.30, -0.05, -0.05), (-0.6, 0.3, -0.7), (0.0, 0.0, -1.0), (-0.6, -0.8, 0.3))
    Rflat = ("c", (0.16, -0.10, 0.10), (0.1, -0.5, 0.85), (0.0, 0.85, 0.5), (0.8, -0.5, 0.2))

    def sq_lay(f, p):
        p = lay(f, p)
        for sd in "LR":
            x, y, z = p["foot_" + sd]
            q = Quaternion(Vector((0.0, 1.0, 0.0)), math.radians(70.0))
            pos = q @ Vector((x, y, z - 0.06)) + Vector((0.0, 0.0, 0.06))
            p["foot_" + sd] = tuple(pos)
            p["fyaw_" + sd] = 70.0
        p["hips_yaw"] = Ps["hips_yaw"]
        p["yaw"] = Ps["yaw"]
        return p
    B.bake_b("Hum_Squeeze_Side", B.W_GEN, [(0, Ps, (Rflat, flat), "lin"), (36, Ps, (Rflat, flat), "lin")], loop=True, layer=sq_lay,
             meta=dict(calm, speed=round(v, 3), events=ev, pose_in="squeeze", pose_out="squeeze", left_hand_free=True,
                       note="ruch w lewo względem postaci: tułów obrócony o 70° w lewo, AI ustawia kapsułę przodem do szczeliny"),
             slide_v=(-v, 0.0, 0.0), **gen)
    B.reg("squeeze", "Hum_Squeeze_Side")
    # kopnięcie (front kick) prawą nogą
    B.bake_b("Hum_Kick", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (5, dict(hips=(-0.05, -0.03, 0.03), lean=-4.0, hips_roll=3.0, step_R=(0.0, 0.25, -0.12), froll_R=-10.0, fk_L=(10.0, 25.0, 30.0)), None, "smooth"),
        (8, dict(hips=(-0.04, -0.01, 0.06), lean=-14.0, hips_pitch=-10.0, step_R=(0.0, 0.42, -0.62), froll_R=-35.0, fk_L=(-5.0, 30.0, 40.0)), None, "in"),
        (11, dict(hips=(-0.05, -0.02, 0.05), lean=-10.0, hips_pitch=-6.0, step_R=(0.0, 0.30, -0.40), froll_R=-15.0, fk_L=(5.0, 25.0, 35.0)), None, "out"),
        (16, dict(hips=(-0.02, -0.03, 0.0), lean=2.0, step_R=(0.0, 0.0, -0.10)), None, "smooth"),
        (20, dict(hips=(-0.01, -0.02, 0.0), step_R=(0.0, 0.045, -0.05), froll_R=12.0), None, "smooth"),   # dostawienie nogi z uniesieniem
        (24, dict(step_R=(0.0, 0.0, 0.0)), None, "smooth")]),
        meta=dict(calm, pose_in="any", pose_out="calm", events=dict(commit=3, hit=8, recover=16)), auto_lift=False, **gen)
    B.reg("kick", "Hum_Kick")
    B.CLIPS.setdefault("push", []).append("Push_Loop")
    B.CLIPS.setdefault("open", []).append("Interact")
    # powitanie (uniesienie lewej dłoni, skinienie głową), wskazanie kierunku, przywołanie sojuszników
    wave = lambda a: ("fc", (-0.30, 0.22, -0.20), (-0.2 + 0.25 * a, 1.0, -0.1), (0.0, 0.0, -1.0), (-1.0, -0.3, 0.2))
    B.bake_b("Hum_Greet", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (10, dict(open_L=1.0, head_pitch=-4.0), (CR, wave(0.0)), "smooth"),
        (16, dict(open_L=1.0, head_pitch=10.0), (CR, wave(1.0)), "smooth"),            # skinienie głową
        (22, dict(open_L=1.0, head_pitch=0.0), (CR, wave(0.0)), "smooth"),
        (28, dict(open_L=1.0, head_pitch=4.0), (CR, wave(0.8)), "smooth"),
        (40, dict(open_L=0.8), None, "smooth"), (46, {}, None, "smooth")]),
        meta=dict(calm, left_hand_free=True, upper_body_only=True, events=dict(recover=40)), **gen)
    B.reg("greet", "Hum_Greet")
    pt = ("fc", (-0.30, 0.10, -0.52), (-0.35, 0.05, -0.95), (0.0, -1.0, 0.0), (-1.0, -0.4, 0.2))
    B.bake_b("Hum_Point", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (6, dict(head_yaw=-16.0, yaw=-8.0), None, "smooth"),
        (12, dict(head_yaw=-20.0, yaw=-12.0, point_L=1.0, lean=4.0), (CR, pt), "out"),
        (28, dict(head_yaw=-6.0, yaw=-10.0, point_L=1.0, lean=4.0), (CR, pt), "smooth"),         # zerknięcie na sojusznika
        (34, dict(head_yaw=-22.0, yaw=-12.0, point_L=1.0, lean=5.0), (CR, ("fc", (-0.30, 0.12, -0.54), (-0.35, 0.1, -0.95), (0.0, -1.0, 0.0), (-1.0, -0.4, 0.2))), "smooth"),
        (44, {}, None, "smooth")]), meta=dict(calm, left_hand_free=True, upper_body_only=True, events=dict(release=12, recover=38)), **gen)
    B.reg("point", "Hum_Point")
    callf = lambda a: ("fc", (-0.36, 0.30 + 0.06 * a, -0.05 - 0.1 * a), (-0.3, 0.8, -0.5 + 0.6 * a), (0.0, 0.3, 1.0), (-1.0, -0.2, 0.2))
    B.bake_b("Hum_Call_Allies", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (8, dict(head_yaw=-30.0, yaw=-10.0, lean=-6.0, head_pitch=-8.0, open_L=1.0, breath=2.0), (CR, callf(0.0)), "smooth"),
        (14, dict(head_yaw=-34.0, yaw=-12.0, lean=-8.0, head_pitch=-12.0, open_L=1.0, breath=2.0), (CR, callf(1.0)), "smooth"),   # zamach ręką ku sobie
        (20, dict(head_yaw=-32.0, yaw=-12.0, lean=-6.0, head_pitch=-8.0, open_L=1.0), (CR, callf(0.0)), "smooth"),
        (26, dict(head_yaw=-34.0, yaw=-12.0, lean=-9.0, head_pitch=-14.0, open_L=1.0), (CR, callf(1.0)), "smooth"),
        (40, dict(head_yaw=-6.0), None, "smooth"), (48, {}, None, "smooth")]),
        meta=dict(calm, left_hand_free=True, upper_body_only=True, events=dict(release=10, recover=40)), **gen)
    B.reg("call_allies", "Hum_Call_Allies")


@beh_def
def beh_emotions(B):
    gen = dict(check=B.ALLW)
    CR = B.CARRY_R
    # strach: cofanie się (pętla), broń wyciągnięta przed siebie drżącą ręką, nerwowe spojrzenia
    lay, ev, v = beh_gait(30, 1, (0.0, 0.0, 1.0), 0.30, 0.04, duty=0.62, bob=0.010, sway=0.02, hip_rot=2.0, swing=0.0, width=0.11,
                          heel=6.0, toe=4.0, fyaw=10.0)
    Rf = ("c", (0.20, -0.18, -0.38), (0.0, 0.25, -1.0), (0.0, 1.0, 0.2), (0.6, -0.8, 0.4))
    Lf = ("fc", (-0.20, -0.10, -0.32), (0.0, 0.5, -0.9), (0.0, 0.0, -1.0), (-0.6, -0.8, 0.4))
    Pf = dict(B.P_CALM, hips=(0.0, -0.06, 0.03), lean=-2.0, head_pitch=-2.0, open_L=1.0)

    def fear(f, p):
        p = lay(f, p)
        p["head_yaw"] = p["head_yaw"] + 14.0 * _loopsin(f, 30, 1.0) * _loopsin(f, 30, 2.0)
        p["roll"] = p.get("roll", 0.0) + 0.8 * math.sin(f * 2.1)
        return p
    B.bake_b("Hum_Fear_Backpedal", B.W_GEN, [(0, Pf, (Rf, Lf), "lin"), (30, Pf, (Rf, Lf), "lin")], loop=True, layer=fear, breath=2.0,
             slide_v=(0.0, 0.0, v), meta=dict(speed=round(v, 3), events=ev, pose_in="fear", pose_out="fear", family="calm", left_hand_free=True), **gen)
    B.reg("fear_backpedal", "Hum_Fear_Backpedal")
    # skulenie się ze strachu: przysiad, ręce nad głową, broń sztychem od siebie
    cowR = ("c", (0.14, 0.10, -0.30), (0.6, 0.6, -0.5), (0.0, 0.6, 0.8), (0.8, 0.3, 0.3))
    cowL = ("fc", (-0.06, 0.18, -0.24), (0.9, 0.3, -0.1), (0.0, -0.5, 0.85), (-1.0, 0.3, 0.2))
    Pc = dict(B.P_CALM, hips=(0.0, -0.34, 0.12), lean=36.0, head_pitch=28.0, step_L=(-0.04, 0.0, -0.08), open_L=1.0, lift_ground=1.0)
    B.bake_b("Hum_Fear_Cower", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (6, Pc, (cowR, cowL), "out"),
        (30, dict(Pc, hips=(0.0, -0.35, 0.12), breath=2.5), (cowR, cowL), "smooth"),
        (44, dict(Pc, hips=(0.0, -0.33, 0.12), head_pitch=18.0, head_yaw=B.P_CALM["head_yaw"] + 20.0, breath=2.5), (cowR, cowL), "smooth"),
        (56, dict(hips=(0.0, -0.08, 0.03), lean=6.0), None, "smooth"), (64, {}, None, "smooth")]),
        meta=dict(pose_in="calm", pose_out="calm", family="calm", left_hand_free=True, events=dict(commit=0, recover=56)),
        layer=lambda f, p: dict(p, roll=p.get("roll", 0.0) + (0.9 * math.sin(f * 2.3) if 6 < f < 50 else 0.0)), **gen)
    B.reg("fear_cower", "Hum_Fear_Cower")
    # wściekłość: ryk (pierś do przodu, broń i pięść rozłożone), zaciskanie pięści i gwałtowne potrząśnięcie
    rR = ("c", (0.40, -0.12, -0.10), (0.6, 0.6, -0.5), (0.0, 0.6, 0.8), (0.6, -0.8, 0.4))
    rL = ("fc", (-0.40, -0.14, -0.10), (-0.5, -0.4, -0.75), (0.0, 1.0, 0.0), (-0.6, -0.8, 0.4))
    B.bake_b("Hum_Rage_Roar", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (8, dict(hips=(0.0, -0.08, 0.02), lean=16.0, head_pitch=10.0, breath=2.0), None, "smooth"),
        (14, dict(hips=(0.0, -0.06, 0.0), lean=-10.0, head_pitch=-24.0, breath=2.5, step_L=(0.0, 0.0, -0.08)), (rR, rL), "out"),
        (34, dict(hips=(0.0, -0.07, 0.0), lean=-12.0, head_pitch=-26.0, breath=2.5, step_L=(0.0, 0.0, -0.08), head_roll=3.0), (rR, rL), "smooth"),
        (42, dict(hips=(0.0, -0.05, 0.0), lean=10.0, head_pitch=-4.0, step_L=(0.0, 0.0, -0.08)), None, "smooth"),
        (52, dict(step_L=(0.0, 0.0, 0.0)), None, "smooth")]),
        meta=dict(pose_in="calm", pose_out="calm", family="calm", left_hand_free=True, events=dict(release=14, recover=44)),
        layer=lambda f, p: dict(p, head_roll=p.get("head_roll", 0.0) + (2.0 * math.sin(f * 2.9) if 14 < f < 36 else 0.0)), **gen)
    B.reg("rage_roar", "Hum_Rage_Roar")
    fistL = lambda a: ("fc", (-0.18, -0.20 + 0.1 * a, -0.30), (0.0, 0.3, -0.95), (0.95, 0.0, 0.3), (-1.0, -0.5, 0.3))
    B.bake_b("Hum_Rage_Fist", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (8, dict(head_pitch=14.0, lean=6.0, hips=(0.0, -0.03, 0.0), open_L=0.0), (CR, fistL(0.0)), "smooth"),
        (14, dict(head_pitch=16.0, lean=8.0, hips=(0.0, -0.04, 0.0), roll=-3.0), (CR, fistL(1.0)), "smooth"),
        (17, dict(head_pitch=16.0, lean=8.0, hips=(0.0, -0.04, 0.0), roll=3.0), (CR, fistL(0.6)), "in"),
        (20, dict(head_pitch=16.0, lean=8.0, hips=(0.0, -0.04, 0.0), roll=-3.0), (CR, fistL(1.0)), "in"),
        (30, dict(head_pitch=6.0, lean=12.0, hips=(0.0, -0.06, 0.0), step_L=(0.0, 0.0, -0.05)), (("c", (0.24, -0.25, -0.30), (0.2, 0.2, -1.0), (0.0, 1.0, 0.2), (0.6, -0.8, 0.4)), fistL(0.3)), "out"),
        (42, dict(step_L=(0.0, 0.0, 0.0)), None, "smooth")]),
        meta=dict(pose_in="calm", pose_out="calm", family="calm", left_hand_free=True, events=dict(recover=36)), **gen)
    B.reg("rage_fist", "Hum_Rage_Fist")
    # zmęczenie: pochylenie, dłoń na kolanie, broń opuszczona do ziemi (pętla); chwiejny chód (pętla)
    knee = ("fc", (-0.02, -0.68, -0.20), (0.2, -0.6, -0.8), (0.0, -1.0, 0.0), (-1.0, 0.2, 0.3))
    Rlow = ("c", (0.24, -0.50, -0.18), (0.05, -0.55, -0.85), (0.0, 0.85, -0.55), (0.6, -0.2, 0.8))
    Pt = dict(B.P_CALM, hips=(0.0, -0.09, 0.10), lean=30.0, head_pitch=4.0, step_L=(0.0, 0.0, -0.06), open_L=0.9, hips_pitch=8.0)

    def tired(f, p):
        p = dict(p)
        s = _loopsin(f, 40, 2.0)
        p["lean"] = p["lean"] + 3.0 * s
        p["head_pitch"] = p["head_pitch"] - 4.0 * s
        p["hips"] = (p["hips"][0], p["hips"][1] - 0.008 * s, p["hips"][2])
        return p
    B.bake_b("Hum_Tired_Idle", B.W_GEN, [(0, Pt, (Rlow, knee), "lin"), (40, Pt, (Rlow, knee), "lin")], loop=True, layer=tired, breath=2.5,
             auto_lift=False, meta=dict(pose_in="tired", pose_out="tired", family="calm", left_hand_free=True), **gen)
    B.reg("tired_idle", "Hum_Tired_Idle")
    lay2, ev2, v2 = beh_gait(64, 2, (0.0, 0.0, -1.0), 0.44, 0.04, duty=0.66, bob=0.025, sway=0.035, hip_rot=4.0, swing=6.0, width=0.12,
                             heel=10.0, toe=6.0, fyaw=10.0)
    Ptw = dict(B.P_CALM, lean=10.0, head_pitch=14.0, hips=(0.0, -0.03, 0.02), open_L=1.0)

    def tired_w(f, p):
        p = lay2(f, p)
        p["roll"] = p.get("roll", 0.0) + 5.0 * _loopsin(f, 64, 1.0) + 2.0 * _loopsin(f, 64, 2.0, 0.5)    # chwianie
        p["head_roll"] = -3.0 * _loopsin(f, 64)
        h = p["hips"]
        p["hips"] = (h[0] + 0.02 * _loopsin(f, 64, 1.0), h[1], h[2])
        return p
    B.bake_b("Hum_Tired_Walk", B.W_GEN, [(0, Ptw, (Rlow, ("fk",)), "lin"), (64, Ptw, (Rlow, ("fk",)), "lin")], loop=True, layer=tired_w,
             breath=2.5, slide_v=(0.0, 0.0, -v2), meta=dict(speed=round(v2, 3), events=ev2, cycles=2, pose_in="tired", pose_out="tired", family="calm"), **gen)
    B.reg("tired_walk", "Hum_Tired_Walk")
    # ból: utykanie na prawą nogę, lewa dłoń przyciska ranę na boku
    wound = ("fc", (0.06, -0.30, -0.10), (0.8, -0.3, 0.3), (0.3, 0.0, 0.95), (-0.9, -0.6, 0.3))
    lay3, ev3, v3 = beh_gait(36, 1, (0.0, 0.0, -1.0), 0.40, 0.05, duty=0.62, bob=0.02, sway=0.03, hip_rot=4.0, swing=0.0, width=0.11,
                             heel=10.0, toe=6.0, fyaw=8.0, limp=1.0)
    Pp = dict(B.P_CALM, lean=10.0, roll=-4.0, head_pitch=6.0, open_L=0.7)
    B.bake_b("Hum_Pain_Walk", B.W_GEN, [(0, Pp, (CR, wound), "lin"), (36, Pp, (CR, wound), "lin")], loop=True, layer=lay3, breath=2.0,
             slide_v=(0.0, 0.0, -v3), meta=dict(speed=round(v3, 3), events=ev3, pose_in="pain", pose_out="pain", family="calm", left_hand_free=True), **gen)
    B.reg("pain_walk", "Hum_Pain_Walk")
    # arogancja: lekceważące machnięcie ręką z parsknięciem (1), demonstracyjne odwrócenie i zerknięcie przez ramię (2)
    flick = lambda a: ("fc", (-0.22 - 0.12 * a, -0.10 + 0.04 * a, -0.30 + 0.05 * a), (-0.2 - 0.6 * a, 0.5, -0.8 + 0.4 * a), (0.0, -0.3 + 0.8 * a, -0.6), (-1.0, -0.5, 0.2))
    B.bake_b("Hum_Arrogant_01", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (8, dict(lean=-6.0, head_pitch=-10.0, head_roll=6.0, hips=(0.03, 0.0, 0.02), open_L=0.8), (CR, flick(0.0)), "smooth"),
        (13, dict(lean=-7.0, head_pitch=-12.0, head_roll=8.0, head_yaw=-12.0, hips=(0.03, 0.0, 0.02), open_L=1.0), (CR, flick(1.0)), "out"),
        (16, dict(lean=-9.0, head_pitch=-16.0, head_roll=6.0, head_yaw=-14.0, hips=(0.03, 0.0, 0.02), open_L=1.0, breath=2.0), (CR, flick(1.0)), "out"),   # parsknięcie
        (30, dict(lean=-6.0, head_pitch=-8.0, head_yaw=-10.0, hips=(0.03, 0.0, 0.02)), None, "smooth"), (42, {}, None, "smooth")]),
        meta=dict(pose_in="calm", pose_out="calm", family="calm", left_hand_free=True, upper_body_only=True, events=dict(release=16, recover=36)), **gen)
    B.bake_b("Hum_Arrogant_02", B.W_GEN, _calm_keys(B, [
        (0, {}, None, "smooth"),
        (12, dict(hips_yaw=-30.0, yaw=-20.0, head_yaw=40.0, lean=-6.0, head_pitch=-6.0, hips=(-0.03, 0.0, 0.0), froll_R=12.0, fhead_R=30.0,
                  fk_L=(-25.0, 10.0, 70.0)), None, "smooth"),
        (34, dict(hips_yaw=-32.0, yaw=-22.0, head_yaw=50.0, lean=-8.0, head_pitch=-10.0, hips=(-0.03, 0.0, 0.0), froll_R=12.0, fhead_R=30.0,
                  fk_L=(-25.0, 10.0, 70.0), breath=1.6), None, "smooth"),
        (48, {}, None, "smooth")]),
        meta=dict(pose_in="calm", pose_out="calm", family="calm", events=dict(recover=42)), **gen)
    B.reg("arrogant_gesture", "Hum_Arrogant_01")
    B.reg("arrogant_gesture", "Hum_Arrogant_02")


def _floor_arms(w, R_lp, R_dir, L_lp, L_dir, nogrip_L=False):
    R = ("cg", R_lp, R_dir)
    L = ("cg", L_lp, L_dir, "nogrip") if nogrip_L else ("cg", L_lp, L_dir)
    return (R, L)


# Pozy końcowe Death_* (generate: deaths w build_tpp_clips) — wspólne zakończenia nowych śmierci i drgawek.
DEATH_END = {
    "Back": (dict(knee=12.0, knee_L=14.0, fall_x=90.0, head_yaw=30.0, plant=0.65, legs_t=1.0, legs_tilt=6.0),
             ((0.62, 0.1, 0.0), (0.35, 0.9, 0.0)), ((-0.5, -0.2, 0.0), (-0.3, -0.9, 0.0))),
    "Forward": (dict(shin=12.0, lean=12.0, head_pitch=-14.0, fall_x=-90.0, head_yaw=75.0, plant=0.75, legs_t=1.0),
                ((0.5, 0.35, 0.0), (0.3, 0.95, 0.0)), ((-0.45, 0.05, 0.0), (-0.4, 0.9, 0.0))),
    "Side": (dict(knee=10.0, knee_L=30.0, fall_z=-90.0, turn=35.0, fall_x=55.0, head_yaw=-30.0, plant=0.75, legs_t=1.0),
             ((0.15, 0.65, 0.1), (0.1, 1.0, 0.0)), ((-0.3, -0.05, -0.35), (-0.2, 0.3, -0.9))),
}
# Leżenie żywej postaci po powaleniu (na plecach / na brzuchu): głowa uniesiona, ręce przy ciele.
LIE_BACK = dict(knee=24.0, knee_L=18.0, fall_x=88.0, head_pitch=-14.0, plant=0.65, legs_t=1.0, legs_tilt=6.0, fit=1.0)
LIE_BACK_ARMS = (((0.50, -0.05, 0.05), (0.3, 0.95, 0.0)), ((-0.48, -0.10, 0.05), (-0.3, 0.95, 0.0)))
LIE_FRONT = dict(shin=16.0, lean=8.0, head_pitch=-20.0, fall_x=-88.0, head_yaw=60.0, plant=0.75, legs_t=1.0, fit=1.0)
LIE_FRONT_ARMS = (((0.36, 0.16, -0.05), (0.2, 0.95, 0.0)), ((-0.36, 0.12, -0.05), (-0.2, 0.95, 0.0)))


@beh_def
def beh_reactions(B):
    def tf(w):
        t = BEH_TEMPO[w] ** 0.5
        return lambda x: int(round(x * t))

    # --- trafienia kierunkowe (lekkie) i od tyłu ---
    def hit_side(sx):
        def build(nm, w):
            # sx = +1: cios z lewej -> ciało odrzucone w prawo; -1: cios z prawej
            B.bake_b(nm, w, [
                (0, {}, B.GUARD, "smooth"),
                (2, dict(hips=(0.025 * sx, -0.01, 0.01), roll=9.0 * sx, yaw=8.0 * sx, head_yaw=18.0 * sx, head_roll=10.0 * sx, head_pitch=-4.0),
                 _G(w, dR=(0.03 * sx, 0.03, 0.02)), "out"),
                (5, dict(hips=(0.012 * sx, -0.005, 0.005), roll=4.0 * sx, yaw=3.0 * sx, head_yaw=6.0 * sx, head_roll=4.0 * sx), _G(w, dR=(0.01 * sx, 0.01, 0.01)), "smooth"),
                (9, {}, B.GUARD, "smooth")], meta=dict(pose_in="guard", pose_out="guard", family="guard", events=dict(commit=0, recover=6)))
        return build
    B.per_weapon("hit_light_left", "Hit_Light_Left", hit_side(1.0))
    B.per_weapon("hit_light_right", "Hit_Light_Right", hit_side(-1.0))
    for w, pre in BEH_WEAPONS:
        for i in (1, 2):
            B.reg("hit_light", "%s_Hit_Light_%02d" % (pre, i), w)
            B.reg("hit_heavy", "%s_Hit_Heavy_%02d" % (pre, i), w)
            if w == "sword_1h":
                B.reg("hit_light", "%s_Hit_Light_%02d" % (pre, i))
                B.reg("hit_heavy", "%s_Hit_Heavy_%02d" % (pre, i))

    def hit_back(nm, w):
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (2, dict(hips=(0.0, -0.02, -0.05), lean=16.0, head_pitch=-16.0), _G(w, dR=(0.0, -0.03, -0.04)), "out"),
            (5, dict(hips=(0.0, -0.03, -0.07), lean=12.0, head_pitch=6.0, step_L=(0.0, 0.0, -0.10)), _G(w, dR=(0.0, -0.02, -0.03)), "smooth"),
            (9, dict(hips=(0.0, -0.02, -0.05), lean=6.0, step_L=(0.0, 0.0, -0.10)), B.GUARD, "smooth"),
            (14, dict(step_L=(0.0, 0.0, 0.0)), B.GUARD, "smooth")], meta=dict(pose_in="guard", pose_out="guard", family="guard", events=dict(commit=0, step_l=5, recover=10)))
    B.per_weapon("hit_back", "Hit_Back", hit_back)

    # --- zachwianie z odzyskaniem równowagi ---
    def stagger1(nm, w):
        f = tf(w)
        flail = _G(w, dR=(0.06, 0.10, 0.06 if not _long(w) else 0.0), rR=(10.0, 0.0, -10.0),
                   dL=(-0.12, 0.12, 0.06) if w == "sword_1h" else None)
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(3), dict(hips=(0.0, -0.02, 0.08), lean=-16.0, head_pitch=-16.0, yaw=6.0), flail, "out"),
            (f(7), dict(hips=(0.01, -0.05, 0.16), lean=-8.0, head_pitch=-8.0, step_R=(0.03, 0.0, 0.24)), flail, "smooth"),
            (f(12), dict(hips=(-0.01, -0.06, 0.26), lean=-4.0, step_R=(0.03, 0.0, 0.24), step_L=(-0.02, 0.0, 0.30), roll=-4.0), flail, "smooth"),
            (f(17), dict(hips=(0.0, -0.05, 0.27), lean=6.0, head_pitch=4.0, step_R=(0.03, 0.0, 0.24), step_L=(-0.02, 0.0, 0.30)), B.GUARD, "out"),
            (f(23), dict(hips=(0.0, -0.01, 0.28), step_R=(0.0, 0.0, 0.28), step_L=(0.0, 0.0, 0.28)), B.GUARD, "smooth"),
            (f(28), dict(hips=(0.0, 0.0, 0.28), step_R=(0.0, 0.0, 0.28), step_L=(0.0, 0.0, 0.28)), B.GUARD, "smooth")],
            root_fn=B.root_lin((0.0, 0.0, 0.28), f(24)),
            meta=dict(pose_in="guard", pose_out="guard", family="guard", root_travel=0.28, root_dir=-1, events=dict(commit=0, step_r=f(7), step_l=f(12), recover=f(24))))

    def stagger2(nm, w):
        f = tf(w)
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(3), dict(hips=(-0.06, -0.02, 0.02), roll=-12.0, yaw=-14.0, head_yaw=-20.0, head_roll=-10.0), _G(w, dR=(0.08, 0.06, 0.04), rR=(0.0, 0.0, -15.0)), "out"),
            (f(8), dict(hips=(-0.12, -0.06, 0.03), roll=-8.0, yaw=-8.0, step_L=(-0.22, 0.0, 0.04), hips_roll=4.0), _G(w, dR=(0.06, 0.04, 0.02)), "smooth"),
            (f(13), dict(hips=(-0.15, -0.05, 0.02), roll=4.0, yaw=-2.0, step_L=(-0.22, 0.0, 0.04), step_R=(-0.12, 0.0, 0.02), head_roll=4.0), B.GUARD, "smooth"),
            (f(19), dict(hips=(-0.16, -0.02, 0.02), step_L=(-0.16, 0.0, 0.02), step_R=(-0.16, 0.0, 0.02)), B.GUARD, "smooth"),
            (f(26), dict(hips=(-0.16, 0.0, 0.02), step_L=(-0.16, 0.0, 0.02), step_R=(-0.16, 0.0, 0.02)), B.GUARD, "smooth")],
            root_fn=B.root_lin((-0.16, 0.0, 0.02), f(21)),
            meta=dict(pose_in="guard", pose_out="guard", family="guard", root_travel=0.16, root_dir=0, root_vector=[-0.16, 0.0, 0.02],
                      events=dict(commit=0, step_l=f(8), step_r=f(13), recover=f(21))))
    B.per_weapon("stagger", "Stagger_01", stagger1)
    B.per_weapon("stagger", "Stagger_02", stagger2)

    # --- cofnięcie pod wpływem siły (2 kroki, root 0,7 m w tył) ---
    def pushback(nm, w):
        f = tf(w)
        D = 0.7
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(3), dict(hips=(0.0, -0.03, 0.10), lean=-12.0, head_pitch=-10.0), _G(w, dR=(0.0, 0.05, 0.05 if not _long(w) else 0.0)), "out"),
            (f(8), dict(hips=(0.0, -0.06, 0.30), lean=-6.0, step_R=(0.0, 0.0, 0.36)), _G(w, dR=(0.0, 0.03, 0.03 if not _long(w) else 0.0)), "smooth"),
            (f(13), dict(hips=(0.0, -0.06, 0.58), lean=0.0, step_R=(0.0, 0.0, 0.36), step_L=(0.0, 0.0, 0.66)), B.GUARD, "smooth"),
            (f(18), dict(hips=(0.0, -0.04, 0.68), lean=4.0, step_R=(0.0, 0.0, D), step_L=(0.0, 0.0, 0.66)), B.GUARD, "smooth"),
            (f(24), dict(hips=(0.0, 0.0, D), step_R=(0.0, 0.0, D), step_L=(0.0, 0.0, D)), B.GUARD, "smooth")],
            root_fn=B.root_lin((0.0, 0.0, D), f(20)),
            meta=dict(pose_in="guard", pose_out="guard", family="guard", root_travel=D, root_dir=-1, events=dict(commit=0, step_r=f(8), step_l=f(13), recover=f(20))))
    B.per_weapon("pushback", "Pushback", pushback)

    # --- przyklęknięcie po ciosie i powstanie ---
    def kneel_hit(nm, w):
        f = tf(w)
        kneel = dict(hips=(0.0, -0.40, 0.10), lean=16.0, head_pitch=10.0, step_R=(0.0, 0.03, 0.24), froll_R=55.0, step_L=(0.0, 0.0, -0.04), lift_ground=1.0)
        A_low = _G(w, dR=(0.02, -0.12, -0.02), rR=(-30.0, 0.0, 0.0))
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(3), dict(hips=(0.0, -0.06, 0.04), lean=-8.0, head_pitch=-12.0), _G(w, dR=(0.0, 0.04, 0.02)), "out"),
            (f(9), kneel, A_low, "in"),
            (f(12), dict(kneel, hips=(0.0, -0.42, 0.10), lean=20.0, head_pitch=16.0), A_low, "out"),
            (f(26), dict(kneel, lean=14.0, head_pitch=4.0, breath=2.0), A_low, "smooth"),
            (f(34), dict(hips=(0.0, -0.14, 0.04), lean=10.0, step_R=(0.0, 0.0, 0.05)), _G(w, dR=(0.0, -0.03, 0.0)), "smooth"),
            (f(42), {}, B.GUARD, "smooth")],
            meta=dict(pose_in="guard", pose_out="guard", family="guard", events=dict(commit=0, impact=f(9), rise=f(26), recover=f(38))))
    B.per_weapon("kneel_hit", "Kneel_Hit", kneel_hit)

    # --- utrata i odzyskanie równowagi (przechył do przodu, wymach ramion, stabilizacja) ---
    def balance(nm, w):
        f = tf(w)
        wide = _G(w, dR=(0.14, 0.12, 0.04 if not _long(w) else -0.02), rR=(0.0, 0.0, -25.0), dL=(-0.25, 0.15, 0.04) if w == "sword_1h" else None)
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(5), dict(hips=(0.0, -0.02, -0.05), lean=18.0, head_pitch=-10.0, froll_L=8.0, froll_R=18.0), wide, "smooth"),
            (f(10), dict(hips=(0.03, -0.03, -0.07), lean=22.0, roll=8.0, head_pitch=-14.0, froll_L=10.0, froll_R=24.0), wide, "smooth"),
            (f(15), dict(hips=(-0.02, -0.05, -0.04), lean=12.0, roll=-6.0, step_R=(0.0, 0.0, -0.18)), wide, "smooth"),
            (f(21), dict(hips=(0.0, -0.05, -0.08), lean=4.0, roll=2.0, step_R=(0.0, 0.0, -0.18)), B.GUARD, "smooth"),
            (f(27), dict(hips=(0.0, -0.01, -0.09), step_R=(0.0, 0.0, -0.09), step_L=(0.0, 0.0, -0.09)), B.GUARD, "smooth"),
            (f(30), dict(hips=(0.0, 0.0, -0.09), step_R=(0.0, 0.0, -0.09), step_L=(0.0, 0.0, -0.09)), B.GUARD, "smooth")],
            root_fn=B.root_lin((0.0, 0.0, -0.09), f(27)),
            meta=dict(pose_in="guard", pose_out="guard", family="guard", root_travel=0.09, root_dir=1, events=dict(step_r=f(15), recover=f(27))))
    B.per_weapon("balance_recover", "Balance_Recover", balance)

    # --- ogłuszenie (pętla) i odzyskanie przytomności ---
    def stun_p(w):
        return dict(hips=(0.0, -0.07, 0.03), lean=16.0, head_pitch=22.0, head_roll=8.0), _G(w, dR=(0.02, -0.14, 0.02), rR=(-38.0, 0.0, 0.0))

    def stun_loop(nm, w):
        P, A = stun_p(w)

        def lay(f, p):
            p = dict(p)
            a = 2.0 * math.pi * f / 72.0
            p["hips"] = (0.03 * math.sin(a), p["hips"][1] - 0.01 * math.sin(2.0 * a), p["hips"][2] + 0.02 * math.cos(a))
            p["roll"] = 5.0 * math.sin(a)
            p["head_roll"] = p["head_roll"] + 8.0 * math.sin(a + 0.6)
            p["head_yaw"] = 10.0 * math.cos(a + 0.6)
            p["lean"] = p["lean"] + 4.0 * math.cos(a)
            p["froll_L"] = max(0.0, math.sin(a)) * 6.0
            p["froll_R"] = max(0.0, -math.sin(a)) * 6.0
            return p
        B.bake_b(nm, w, [(0, P, A, "lin"), (72, P, A, "lin")], loop=True, layer=lay, breath=1.5, auto_lift=False,
                 meta=dict(pose_in="stun", pose_out="stun", family="guard"))

    def stun_rec(nm, w):
        f = tf(w)
        P, A = stun_p(w)
        B.bake_b(nm, w, [
            (0, P, A, "smooth"),
            (f(6), dict(P, head_pitch=10.0, head_yaw=20.0), A, "smooth"),
            (f(9), dict(P, head_pitch=8.0, head_yaw=-20.0), A, "smooth"),       # potrząśnięcie głową
            (f(12), dict(P, head_pitch=6.0, head_yaw=14.0), A, "smooth"),
            (f(15), dict(P, head_pitch=4.0, head_yaw=-6.0, lean=10.0), A, "smooth"),
            (f(22), dict(hips=(0.0, -0.04, 0.01), lean=4.0, head_pitch=-4.0), _G(w, dR=(0.0, -0.03, 0.0)), "smooth"),
            (f(30), {}, B.GUARD, "smooth")], meta=dict(pose_in="stun", pose_out="guard", family="guard", events=dict(recover=f(24))))
    B.per_weapon("stun_loop", "Stunned", stun_loop)
    B.per_weapon("stun_recover", "Stun_Recover", stun_rec)

    # --- ból: chwytanie zranionego miejsca (bok, udo) ---
    def pain1(nm, w):
        f = tf(w)
        wound = ("fc", (0.04, -0.30, -0.12), (0.8, -0.3, 0.3), (0.3, 0.0, 0.95), (-0.9, -0.6, 0.3))
        R = ("g", (0.04, -0.08, 0.02), (-20.0, 0.0, 0.0))
        P = dict(hips=(0.03, -0.06, 0.04), lean=18.0, roll=-8.0, head_pitch=10.0, head_roll=-8.0, open_L=0.7)
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(4), P, (R, wound), "out"),
            (f(20), dict(P, lean=20.0, breath=2.2), (R, wound), "smooth"),
            (f(30), dict(P, lean=14.0, head_pitch=4.0), (R, wound), "smooth"),
            (f(40), {}, B.GUARD, "smooth")], meta=dict(pose_in="guard", pose_out="guard", family="guard", left_hand_free=True, events=dict(commit=0, recover=f(34))))

    def pain2(nm, w):
        f = tf(w)
        thigh = ("fc", (-0.10, -0.62, -0.20), (0.2, -0.95, 0.0), (0.95, 0.0, -0.2), (-1.0, 0.0, 0.3))
        R = ("g", (0.02, -0.10, 0.0), (-25.0, 0.0, 0.0))
        P = dict(hips=(0.04, -0.10, 0.06), lean=26.0, head_pitch=12.0, step_L=(0.0, 0.03, -0.04), froll_L=-8.0, open_L=0.8, hips_roll=-3.0)
        B.bake_b(nm, w, [
            (0, {}, B.GUARD, "smooth"),
            (f(5), P, (R, thigh), "out"),
            (f(22), dict(P, lean=28.0, breath=2.2), (R, thigh), "smooth"),
            (f(32), dict(P, lean=20.0, head_pitch=4.0, step_L=(0.0, 0.0, -0.02), froll_L=0.0), (R, thigh), "smooth"),
            (f(42), {}, B.GUARD, "smooth")], meta=dict(pose_in="guard", pose_out="guard", family="guard", left_hand_free=True, events=dict(commit=0, recover=f(36))))
    B.per_weapon("pain", "Pain_01", pain1)
    B.per_weapon("pain", "Pain_02", pain2)

    # --- powalenia i wstawanie (ciało na ziemi, broń płasko pod dłonią) ---
    LBR, LBL = LIE_BACK_ARMS
    LFR, LFL = LIE_FRONT_ARMS
    ARM_LB = lambda w: _floor_arms(w, LBR[0], LBR[1], LBL[0], LBL[1])
    ARM_LF = lambda w: _floor_arms(w, LFR[0], LFR[1], LFL[0], LFL[1])

    def kd_back(nm, w):
        flail = _G(w, dR=(0.06, 0.12, 0.04 if not _long(w) else -0.02), rR=(15.0, 0.0, -15.0))
        B.bake_b(nm, w, [
            (0, dict(fit=0.0), B.GUARD, "smooth"),
            (3, dict(lean=-20.0, head_pitch=-20.0, hips=(0.0, -0.01, 0.06), fit=0.0, plant=0.0), flail, "out"),
            (8, dict(knee=35.0, lean=-10.0, fall_x=14.0, head_pitch=-6.0, step_R=(0.0, 0.0, 0.20), fit=0.0, plant=0.0, hips=(0.0, 0.0, 0.12)), flail, "smooth"),
            (14, dict(knee=42.0, fall_x=58.0, lean=-4.0, head_pitch=-20.0, legs_t=0.5, fit=0.3, plant=0.8), ARM_LB(w), "in"),
            (18, dict(LIE_BACK, fall_x=92.0, knee=20.0, head_pitch=-6.0), ARM_LB(w), "in"),
            (21, dict(LIE_BACK, fall_x=86.0, knee=28.0, head_pitch=-22.0), ARM_LB(w), "out"),
            (28, LIE_BACK, ARM_LB(w), "smooth"),
            (34, LIE_BACK, ARM_LB(w), "smooth")], floor=True,
            meta=dict(pose_in="guard", pose_out="floor_back", family="floor", events=dict(commit=0, impact=18, recover=28)))

    def gu_back(nm, w):
        B.bake_b(nm, w, [
            (0, LIE_BACK, ARM_LB(w), "smooth"),
            (8, dict(fall_x=58.0, knee=58.0, legs_t=0.55, lean=14.0, head_pitch=4.0, plant=0.7, fit=1.0),
             _floor_arms(w, (0.32, -0.30, 0.25), (0.2, 0.5, 0.8), (-0.32, -0.30, 0.25), (-0.2, 0.5, 0.8)), "smooth"),
            (15, dict(fall_x=26.0, knee=70.0, legs_t=0.18, lean=26.0, head_pitch=6.0, plant=0.85, fit=1.0, hips=(0.0, -0.05, 0.0)),
             _floor_arms(w, (0.36, -0.40, -0.05), (0.2, 0.3, -0.9), (-0.34, -0.40, 0.10), (-0.2, 0.3, -0.9)), "smooth"),
            (21, dict(hips=(0.0, -0.42, 0.06), lean=32.0, head_pitch=-8.0, plant=1.0, fit=0.5),
             (("g", (0.02, -0.15, -0.04), (-35.0, 0.0, 0.0)), ("cg", (-0.30, -0.45, -0.35), (-0.1, 0.3, -0.95))), "smooth"),
            (28, dict(hips=(0.0, -0.16, 0.03), lean=14.0, head_pitch=-4.0, fit=0.0), _G(w, dR=(0.0, -0.05, 0.0)), "smooth"),
            (36, dict(fit=0.0), B.GUARD, "smooth")], floor=True,
            meta=dict(pose_in="floor_back", pose_out="guard", family="floor", events=dict(rise=15, recover=30)))

    def kd_front(nm, w):
        reach = (("g", (0.02, -0.05, -0.12), (-35.0, 0.0, 0.0)), ("auto",) if w in ("sword_2h", "axe", "crossbow") else ("g", (0.0, -0.05, -0.15)))
        B.bake_b(nm, w, [
            (0, dict(fit=0.0), B.GUARD, "smooth"),
            (3, dict(lean=20.0, head_pitch=-14.0, hips=(0.0, -0.02, -0.06), fit=0.0, plant=0.0), _G(w, dR=(0.0, -0.03, -0.05)), "out"),
            (8, dict(knee=50.0, lean=18.0, fall_x=-12.0, step_L=(0.0, 0.0, -0.18), fit=0.0, plant=0.0, hips=(0.0, 0.0, -0.10)), reach, "smooth"),
            (13, dict(knee=40.0, fall_x=-55.0, lean=10.0, legs_t=0.5, fit=0.4, plant=0.85, head_pitch=-20.0), ARM_LF(w), "in"),
            (17, dict(LIE_FRONT, fall_x=-90.0, head_yaw=20.0), ARM_LF(w), "in"),
            (21, dict(LIE_FRONT, fall_x=-86.0, head_yaw=40.0, head_pitch=-26.0), ARM_LF(w), "out"),
            (28, LIE_FRONT, ARM_LF(w), "smooth"),
            (34, LIE_FRONT, ARM_LF(w), "smooth")], floor=True,
            meta=dict(pose_in="guard", pose_out="floor_front", family="floor", events=dict(commit=0, impact=17, recover=28)))

    def gu_front(nm, w):
        B.bake_b(nm, w, [
            (0, LIE_FRONT, ARM_LF(w), "smooth"),
            (8, dict(LIE_FRONT, fall_x=-70.0, head_yaw=10.0, head_pitch=-30.0, lean=4.0), ARM_LF(w), "smooth"),          # pchnięcie rękami
            (15, dict(fall_x=-42.0, knee=85.0, legs_t=0.3, lean=10.0, head_pitch=-20.0, plant=0.8, fit=1.0),
             _floor_arms(w, (0.30, -0.12, -0.32), (0.2, 0.3, -0.95), (-0.30, -0.12, -0.32), (-0.2, 0.3, -0.95)), "smooth"),
            (22, dict(hips=(0.0, -0.40, 0.10), lean=22.0, head_pitch=-6.0, step_R=(0.0, 0.03, 0.22), froll_R=55.0, plant=1.0, fit=0.6),
             (("g", (0.02, -0.14, -0.04), (-30.0, 0.0, 0.0)), ("cg", (-0.25, -0.5, -0.4), (-0.1, 0.3, -0.95))), "smooth"),     # przyklęk
            (30, dict(hips=(0.0, -0.14, 0.04), lean=10.0, step_R=(0.0, 0.0, 0.05), fit=0.0), _G(w, dR=(0.0, -0.04, 0.0)), "smooth"),
            (38, dict(fit=0.0), B.GUARD, "smooth")], floor=True,
            meta=dict(pose_in="floor_front", pose_out="guard", family="floor", events=dict(rise=22, recover=32)))

    def knockback(nm, w):
        D = 1.5
        B.bake_b(nm, w, [
            (0, dict(fit=0.0), B.GUARD, "smooth"),
            (2, dict(lean=-24.0, head_pitch=-22.0, hips=(0.0, -0.02, 0.10), fit=0.0, plant=0.0), _G(w, dR=(0.06, 0.12, 0.0), rR=(15.0, 0.0, -20.0)), "out"),
            (6, dict(fall_x=30.0, knee=30.0, legs_t=0.5, hips=(0.0, 0.22, 0.55), head_pitch=-10.0, fit=0.0, plant=0.0, step_L=(0.0, 0.20, 0.5), step_R=(0.0, 0.14, 0.48)),
             _G(w, dR=(0.10, 0.15, 0.0), rR=(25.0, 0.0, -25.0)), "smooth"),
            # w locie ramiona wyrzucone w górę i na boki (bez podpierania o ziemię), lądowanie dopiero w f14
            (11, dict(fall_x=72.0, knee=26.0, legs_t=0.9, hips=(0.0, 0.10, 1.15), head_pitch=-24.0, fit=0.0, plant=0.0, step_L=(0.0, 0.0, 1.1), step_R=(0.0, 0.0, 1.1)),
             _G(w, dR=(0.12, 0.14, 0.06), rR=(30.0, 0.0, -30.0)), "smooth"),
            (14, dict(LIE_BACK, fall_x=94.0, knee=20.0, hips=(0.0, 0.0, 1.38), plant=0.0, step_L=(0.0, 0.0, 1.3), step_R=(0.0, 0.0, 1.3)), ARM_LB(w), "in"),
            (20, dict(LIE_BACK, fall_x=87.0, knee=30.0, head_pitch=-22.0, hips=(0.0, 0.0, D), plant=0.65, plant_off=(0.0, 0.0, D), step_L=(0.0, 0.0, D), step_R=(0.0, 0.0, D)), ARM_LB(w), "out"),
            (30, dict(LIE_BACK, hips=(0.0, 0.0, D), plant_off=(0.0, 0.0, D), step_L=(0.0, 0.0, D), step_R=(0.0, 0.0, D)), ARM_LB(w), "smooth"),
            (36, dict(LIE_BACK, hips=(0.0, 0.0, D), plant_off=(0.0, 0.0, D), step_L=(0.0, 0.0, D), step_R=(0.0, 0.0, D)), ARM_LB(w), "smooth")],
            floor=True, root_fn=B.root_lin((0.0, 0.0, D), 20), auto_lift=False,
            meta=dict(pose_in="guard", pose_out="floor_back", family="floor", root_travel=D, root_dir=-1, events=dict(commit=0, impact=14, recover=30)))
    B.per_weapon("knockdown_back", "Knockdown_Back", kd_back)
    B.per_weapon("getup_back", "Getup_Back", gu_back)
    B.per_weapon("knockdown_front", "Knockdown_Front", kd_front)
    B.per_weapon("getup_front", "Getup_Front", gu_front)
    B.per_weapon("knockback", "Knockback", knockback)


@beh_def
def beh_deaths(B):
    """Śmierci (rodzina floor, wspólne): kończą się dokładnie pozą Death_Back / Death_Forward / Death_Side, więc
    drgawki (death_twitch, meta twitch) pasują do każdej; ostatnie klatki bez ruchu (zdarzenie still)."""
    gen = dict(check=B.ALLW)

    def end_keys(kind, f0, f1):
        p, r, l = DEATH_END[kind]
        A = (("cg", r[0], r[1]), ("cg", l[0], l[1], "nogrip"))
        # bez oddechu i bez korekt rąk: dokładnie poza końcowa Death_<kind> (drgawki i bezruch pasują 1:1)
        p = dict(p, death_compat=1.0, breath=0.0, no_push=1.0)
        return [(f0, p, A, "smooth"), (f1, p, A, "smooth")], A, p
    G0 = (("g",), ("g",))
    # 1: śmiertelne zachwianie w tył, próba utrzymania się (krok do przodu, pochylenie), upadek na plecy
    ek, A, pe = end_keys("Back", 52, 60)
    B.bake_b("Hum_Death_Stagger_Fall_01", B.W_GEN, [
        (0, dict(plant=0.0, fit=0.0), G0, "smooth"),
        (3, dict(lean=-14.0, head_pitch=-16.0, hips=(0.0, -0.02, 0.05), plant=0.0, fit=0.0), _G("sword_1h", dR=(0.04, 0.08, 0.04)), "out"),
        (9, dict(lean=-6.0, hips=(0.0, -0.05, 0.14), step_R=(0.02, 0.0, 0.22), plant=0.0, fit=0.0, head_pitch=-6.0), _G("sword_1h", dR=(0.03, 0.04, 0.03)), "smooth"),
        (16, dict(lean=14.0, hips=(0.0, -0.10, 0.08), step_R=(0.02, 0.0, 0.22), step_L=(0.0, 0.0, -0.06), head_pitch=16.0, plant=0.0, fit=0.0),
         _G("sword_1h", dR=(0.02, -0.10, -0.02), rR=(-35.0, 0.0, 0.0)), "smooth"),           # próba utrzymania się, broń opada
        (24, dict(lean=20.0, hips=(0.0, -0.20, 0.06), step_R=(0.02, 0.0, 0.22), step_L=(0.0, 0.0, -0.06), head_pitch=22.0, plant=0.0, fit=0.0, breath=2.0),
         _G("sword_1h", dR=(0.02, -0.14, -0.02), rR=(-45.0, 0.0, 0.0)), "smooth"),
        (30, dict(lean=6.0, knee=30.0, fall_x=10.0, hips=(0.0, -0.18, 0.08), step_R=(0.02, 0.0, 0.22), plant=0.0, fit=0.0, head_pitch=-6.0),
         _G("sword_1h", dR=(0.05, -0.05, 0.0)), "smooth"),
        (38, dict(knee=40.0, fall_x=52.0, lean=-4.0, legs_t=0.5, plant=0.5, fit=0.4, head_pitch=6.0, death_compat=1.0), A, "in"),
        (43, dict(pe, fall_x=92.0, head_yaw=10.0), A, "in"),
        (47, dict(pe, fall_x=87.0, head_yaw=20.0, knee=18.0), A, "out")] + ek, floor=True,
        meta=dict(pose_in="guard", pose_out="dead_back", family="floor", twitch="Hum_Death_Twitch_Back", events=dict(commit=0, impact=43, still=52)), **gen)
    # 2: zachwianie w bok i do przodu, opadnięcie na kolano, upadek twarzą do ziemi
    ek, A, pe = end_keys("Forward", 50, 58)
    B.bake_b("Hum_Death_Stagger_Fall_02", B.W_GEN, [
        (0, dict(plant=0.0, fit=0.0), G0, "smooth"),
        (3, dict(roll=-10.0, yaw=-12.0, head_yaw=-16.0, hips=(-0.04, -0.02, 0.0), plant=0.0, fit=0.0), _G("sword_1h", dR=(0.06, 0.06, 0.02)), "out"),
        (10, dict(roll=-6.0, hips=(-0.10, -0.06, 0.0), step_L=(-0.18, 0.0, 0.02), lean=10.0, plant=0.0, fit=0.0, head_pitch=12.0), _G("sword_1h", dR=(0.02, -0.06, 0.0), rR=(-20.0, 0.0, 0.0)), "smooth"),
        (18, dict(roll=4.0, hips=(-0.08, -0.14, -0.04), step_L=(-0.18, 0.0, 0.02), step_R=(-0.06, 0.0, -0.12), lean=20.0, plant=0.0, fit=0.0, head_pitch=20.0, breath=2.0),
         _G("sword_1h", dR=(0.02, -0.12, -0.02), rR=(-40.0, 0.0, 0.0)), "smooth"),
        (26, dict(knee=70.0, lean=20.0, fall_x=-8.0, hips=(-0.06, -0.10, -0.04), plant=0.0, fit=0.3, head_pitch=24.0, death_compat=1.0), _G("sword_1h", dR=(0.0, -0.10, -0.06), rR=(-40.0, 0.0, 0.0)), "smooth"),
        (34, dict(knee=55.0, fall_x=-50.0, lean=10.0, legs_t=0.5, plant=0.6, fit=0.6, death_compat=1.0), A, "in"),
        (39, dict(pe, fall_x=-91.0, head_yaw=40.0), A, "in"),
        (44, dict(pe, fall_x=-87.0, head_yaw=60.0), A, "out")] + ek, floor=True,
        meta=dict(pose_in="guard", pose_out="dead_front", family="floor", twitch="Hum_Death_Twitch_Forward", events=dict(commit=0, impact=39, still=50)), **gen)
    for nm in ("Hum_Death_Stagger_Fall_01", "Hum_Death_Stagger_Fall_02"):
        B.reg("death_stagger_fall", nm)
    # 3: upadek na kolana, ostatni oddech, przewrócenie na bok
    ek, A, pe = end_keys("Side", 66, 74)
    kn = dict(knee=88.0, lean=12.0, head_pitch=20.0, plant=1.0, fit=1.0, death_compat=1.0)
    B.bake_b("Hum_Death_Knees_Fall", B.W_GEN, [
        (0, dict(plant=0.0, fit=0.0), G0, "smooth"),
        (3, dict(lean=12.0, head_pitch=14.0, hips=(0.0, -0.03, 0.02), plant=0.0, fit=0.0), _G("sword_1h", dR=(0.0, -0.04, -0.02)), "out"),
        (10, dict(knee=50.0, lean=14.0, head_pitch=18.0, plant=1.0, fit=0.4, death_compat=1.0), _G("sword_1h", dR=(0.0, -0.12, 0.0), rR=(-40.0, 0.0, 0.0)), "in"),
        (14, dict(kn, knee=92.0), _G("sword_1h", dR=(0.0, -0.18, 0.0), rR=(-55.0, 0.0, 0.0)), "in"),       # kolana uderzają o ziemię
        (18, kn, _G("sword_1h", dR=(0.0, -0.18, 0.0), rR=(-55.0, 0.0, 0.0)), "out"),
        (30, dict(kn, lean=6.0, head_pitch=-6.0, breath=2.5), _G("sword_1h", dR=(0.0, -0.18, 0.0), rR=(-55.0, 0.0, 0.0)), "smooth"),   # ostatni oddech
        (38, dict(kn, lean=18.0, head_pitch=26.0, breath=0.0), _G("sword_1h", dR=(0.0, -0.20, 0.0), rR=(-60.0, 0.0, 0.0)), "smooth"),
        (46, dict(knee=60.0, fall_z=-40.0, turn=20.0, fall_x=20.0, legs_t=0.4, plant=0.85, death_compat=1.0), A, "in"),
        (52, dict(pe, fall_z=-92.0), A, "in"),
        (57, dict(pe, fall_z=-87.0), A, "out")] + ek, floor=True,
        meta=dict(pose_in="guard", pose_out="dead_side", family="floor", twitch="Hum_Death_Twitch_Side", events=dict(commit=0, impact=14, release=30, still=66)), **gen)
    B.reg("death_knees_fall", "Hum_Death_Knees_Fall")
    # drgawki po upadku: start i koniec = poza końcowa Death_<kind>, krótkie skurcze i wiotczenie
    for kind in ("Back", "Forward", "Side"):
        p, r, l = DEATH_END[kind]
        A = (("cg", r[0], r[1]), ("cg", l[0], l[1], "nogrip"))
        pe = dict(p, death_compat=1.0, breath=0.0, no_push=1.0)
        kj = dict(pe, knee=pe.get("knee", 0.0) + 10.0, knee_L=pe.get("knee_L", 0.0) + 6.0, head_roll=6.0)
        kj2 = dict(pe, knee=pe.get("knee", 0.0) + 4.0, head_roll=-4.0, shin=pe.get("shin", 0.0) + 6.0)
        A2 = (("cg", (r[0][0] + 0.06, r[0][1] + 0.03, r[0][2]), r[1]), ("cg", l[0], l[1], "nogrip"))
        nm = "Hum_Death_Twitch_" + kind
        B.bake_b(nm, B.W_GEN, [
            (0, pe, A, "smooth"), (3, kj, A2, "out"), (6, pe, A, "smooth"), (10, kj2, A, "out"), (13, pe, A, "smooth"),
            (16, dict(kj, knee=pe.get("knee", 0.0) + 5.0), A2, "out"), (22, pe, A, "smooth"), (34, pe, A, "smooth")], floor=True,
            meta=dict(pose_in="dead_" + kind.lower(), pose_out="dead_" + kind.lower(), family="floor", follows=["Death_" + kind], events=dict(still=22)), **gen)
        B.reg("death_twitch", nm)
    B.META["Hum_Death_Twitch_Back"]["follows"].append("Hum_Death_Stagger_Fall_01")
    B.META["Hum_Death_Twitch_Forward"]["follows"].append("Hum_Death_Stagger_Fall_02")
    B.META["Hum_Death_Twitch_Side"]["follows"].append("Hum_Death_Knees_Fall")
    for kind in ("Back", "Forward", "Side"):
        B.reg("death", "Death_" + kind)


POLE_HI = (0.9, 0.2, 0.3)
POLE_LO = (0.7, -0.7, 0.3)


def _arc(theta, phi, r=0.24, c=(0.06, -0.18, -0.42), up=0.12, reach=0.0, pole=None, dz=0.0):
    """Cel prawej dłoni na łuku cięcia (układ klatki): theta = strona startu (0 prawa, 90 góra, 180 lewa, 270 dół),
    phi = faza (ok. -30 zamach za bark, 90 kontakt przed sobą, 150 wybrzmienie po drugiej stronie).
    Krawędź = kierunek ruchu ostrza (topór tnie ostrzem, nie płazem)."""
    t, ph = math.radians(theta), math.radians(phi)
    a3 = Vector((math.cos(t), math.sin(t), 0.0))
    fwd = Vector((0.0, 0.0, -1.0))
    blade = a3 * math.cos(ph) + fwd * math.sin(ph) + Vector((0.0, up, 0.0))
    edge = -a3 * math.sin(ph) + fwd * math.cos(ph)
    grip = Vector(c) + a3 * (r * math.cos(ph)) + fwd * (0.10 * math.sin(ph) + reach) + Vector((0.0, 0.0, dz))
    if pole is None:
        pole = POLE_HI if (math.sin(t) > 0.5 and math.cos(ph) > 0.2) else POLE_LO
    return ("c", tuple(grip), tuple(blade.normalized()), tuple(edge.normalized()), pole)


def _mirror_spec(spec):
    """Lustrzane odbicie celu prawej dłoni dla lewej (sztylety oburęczne)."""
    k, g, d, e, pole = spec
    return ("c", (-g[0], g[1], g[2]), (-d[0], d[1], d[2]), (-e[0], e[1], e[2]), (-pole[0], pole[1], pole[2]))


def _armsw(w, R, L=None):
    """Ręce ataku: prawa wg R, lewa na trzonku/łożu albo L (sztylet: lustrzanie do R, gdy None)."""
    if w in ("sword_2h", "axe", "crossbow"):
        return (R, ("auto",))
    if L is None:
        L = ("g", (0.0, 0.0, 0.0))
    return (R, L)


def _special_start(w):
    """Poza końcowa power_windup = poza początkowa attack_special (broń wysoko nad prawym barkiem)."""
    m = BEH_MASS[w]
    body = dict(hips=(0.0, -0.08 * m, 0.06), lean=-6.0, yaw=18.0, head_pitch=-4.0, head_yaw=-8.0, step_R=(0.03, 0.0, 0.08))
    R = _arc(110.0, -30.0, r=0.26, c=(0.08, -0.12, -0.34))
    return body, _armsw(w, R, ("fc", (-0.30, -0.10, -0.36), (-0.2, 0.4, -0.9), (0.6, 0.0, -0.8), (-0.7, -0.7, 0.2)) if w == "sword_1h" else None)


@beh_def
def beh_attacks(B):
    G = B.GUARD

    def tf(w):
        t = BEH_TEMPO[w]
        return lambda x: int(round(x * t))

    def follow_phi(w):
        return {"sword_2h": 128.0, "axe": 132.0, "sword_1h": 150.0, "dagger": 150.0}[w]

    def atk_meta(f_hit, f_rec, pin="guard", **kw):
        ev = dict(commit=max(f_hit - 4, 0), hit=f_hit, recover=f_rec)
        ev.update(kw.pop("events", {}))
        return dict(pose_in=pin, pose_out="guard", family="attack", events=ev, **kw)

    # --- atak z wyskoku: przysiad, wybicie, cios z góry przy lądowaniu (root 1,2 m) ---
    def jump(nm, w):
        f = tf(w)
        m = BEH_MASS[w]
        D = 1.2
        fo = follow_phi(w) - 20.0
        B.bake_b(nm, w, [
            (0, {}, G, "smooth"),
            (f(6), dict(hips=(0.0, -0.16, 0.02), lean=12.0, head_pitch=-6.0), _armsw(w, _arc(90.0, 0.0, r=0.2)), "smooth"),
            (f(10), dict(hips=(0.0, 0.08, -0.30), lean=-6.0, step_L=(0.0, 0.20, -0.36), step_R=(0.0, 0.26, -0.26), froll_R=25.0), _armsw(w, _arc(90.0, -35.0, r=0.26)), "out"),
            (f(14), dict(hips=(0.0, 0.20, -0.70), lean=-8.0, step_L=(0.0, 0.30, -0.78), step_R=(0.0, 0.32, -0.66)), _armsw(w, _arc(90.0, -38.0, r=0.27)), "smooth"),
            (f(18), dict(hips=(0.0, -0.16 * m, -1.18), lean=20.0, head_pitch=4.0, step_L=(0.0, 0.0, -1.30), step_R=(0.0, 0.0, -1.06)), _armsw(w, _arc(90.0, 95.0, r=0.24)), "in"),
            (f(22), dict(hips=(0.0, -0.20 * m, -1.18), lean=24.0, head_pitch=6.0, step_L=(0.0, 0.0, -1.30), step_R=(0.0, 0.0, -1.06)), _armsw(w, _arc(90.0, fo, r=0.22)), "out"),
            (f(30), dict(hips=(0.0, -0.06, -1.2), lean=6.0, step_L=(0.0, 0.0, -1.24), step_R=(0.0, 0.0, -1.14)), _armsw(w, _arc(90.0, 60.0, r=0.1)), "smooth"),
            (f(38), dict(hips=(0.0, 0.0, -D), step_L=(0.0, 0.0, -D), step_R=(0.0, 0.0, -D)), G, "smooth")],
            root_fn=B.root_lin((0.0, 0.0, -D), f(30)), auto_lift=True,
            meta=atk_meta(f(18), f(30), root_travel=D, root_dir=1, events=dict(commit=f(8), impact=f(18), step_l=f(18))))
    B.per_weapon("attack_jump", "Attack_Jump", jump, B.MELEE)

    # --- atak z obrotu: przeciwskręt, obrót o 360° na lewej stopie, cięcie poziome ---
    def spin(nm, w):
        f = tf(w)
        piv = (-0.19, 0.0, -0.13)
        ext = lambda ph: _arc(0.0, ph, r=0.30, c=(0.10, -0.10, -0.40), up=0.04)
        B.bake_b(nm, w, [
            (0, {}, G, "smooth"),
            # prawa stopa odrywa się już w zamachu (ciężar na lewej) i ląduje dopiero po pełnym obrocie: bez szurania
            (f(5), dict(yaw=22.0, hips=(0.0, -0.06, 0.02), lean=4.0, turn_pivot=piv, step_R=(0.0, 0.05, 0.0), froll_L=6.0), _armsw(w, ext(-25.0)), "smooth"),
            (f(9), dict(body_turn=-110.0, yaw=10.0, hips=(0.0, -0.08, 0.0), lean=4.0, step_R=(0.0, 0.11, 0.0), froll_L=10.0, turn_pivot=piv), _armsw(w, ext(10.0)), "in"),
            (f(13), dict(body_turn=-240.0, yaw=0.0, hips=(0.0, -0.08, 0.0), lean=6.0, step_R=(0.0, 0.12, 0.0), froll_L=10.0, turn_pivot=piv), _armsw(w, ext(40.0)), "lin"),
            (f(17), dict(body_turn=-345.0, yaw=-8.0, hips=(0.0, -0.10, -0.02), lean=8.0, step_R=(0.0, 0.07, 0.0), froll_L=6.0, turn_pivot=piv), _armsw(w, ext(90.0)), "lin"),
            (f(19), dict(body_turn=-360.0, yaw=-14.0, hips=(0.0, -0.10, -0.03), lean=9.0, step_R=(0.0, 0.025, 0.0), turn_pivot=piv), _armsw(w, ext(0.5 * (90.0 + follow_phi(w)))), "out"),
            (f(21), dict(body_turn=-360.0, yaw=-20.0, hips=(0.0, -0.10, -0.03), lean=10.0, turn_pivot=piv), _armsw(w, ext(follow_phi(w))), "out"),
            (f(31), dict(body_turn=-360.0, turn_pivot=piv), G, "smooth")], auto_lift=False,
            meta=atk_meta(f(17), f(27), events=dict(commit=f(7))))
    B.per_weapon("attack_spin", "Attack_Spin", spin, B.MELEE)

    # --- szarża z dobiegu: trzy kroki i pchnięcie (1H, sztylet) albo cięcie skośne (2H, topór); root 1,6 m ---
    def charge(nm, w):
        f = tf(w)
        D = 1.6
        thrust = w in ("sword_1h", "dagger")
        back = ("c", (0.24, -0.26, 0.02), (0.05, 0.25, -0.97), (0.0, 1.0, 0.2), POLE_LO) if thrust else _arc(30.0, -20.0)
        hitp = ("c", (0.10, -0.16, -0.64), (-0.06, 0.05, -1.0), (0.0, 1.0, 0.0), POLE_LO) if thrust else _arc(30.0, 92.0)
        fol = ("c", (0.11, -0.17, -0.62), (-0.05, 0.03, -1.0), (0.0, 1.0, 0.0), POLE_LO) if thrust else _arc(30.0, follow_phi(w))
        B.bake_b(nm, w, [
            (0, {}, G, "smooth"),
            (f(6), dict(hips=(0.0, -0.06, -0.35), lean=14.0, step_L=(0.0, 0.0, -0.56)), _armsw(w, back), "smooth"),
            (f(11), dict(hips=(0.0, -0.07, -0.92), lean=16.0, step_L=(0.0, 0.0, -0.56), step_R=(0.0, 0.0, -1.16)), _armsw(w, back), "smooth"),
            (f(15), dict(hips=(0.0, -0.12, -1.42), lean=18.0, step_L=(0.0, 0.0, -1.78), step_R=(0.0, 0.0, -1.16), head_pitch=-4.0), _armsw(w, hitp), "in"),
            (f(20), dict(hips=(0.0, -0.12, -1.50), lean=16.0, step_L=(0.0, 0.0, -1.78), step_R=(0.0, 0.0, -1.16)), _armsw(w, fol), "out"),
            (f(28), dict(hips=(0.0, -0.03, -1.60), step_L=(0.0, 0.0, -1.66), step_R=(0.0, 0.0, -1.54)), _G(w, dR=(0.0, -0.02, 0.0)), "smooth"),
            (f(34), dict(hips=(0.0, 0.0, -D), step_L=(0.0, 0.0, -D), step_R=(0.0, 0.0, -D)), G, "smooth")],
            root_fn=B.root_lin((0.0, 0.0, -D), f(28)),
            meta=atk_meta(f(15), f(28), root_travel=D, root_dir=1, events=dict(step_l=f(6), step_r=f(11))))
    B.per_weapon("attack_charge", "Attack_Charge", charge, B.MELEE)

    # --- atak obszarowy: zamach nad głową i uderzenie w ziemię (impact = broń dotyka podłoża) ---
    SLAM = {"sword_1h": ((0.06, -0.62, -0.50), (0.0, -0.62, -0.78), -0.24), "dagger": ((0.10, -0.74, -0.42), (0.0, -0.9, -0.42), -0.36),
            "sword_2h": ((0.04, -0.42, -0.58), (0.0, -0.45, -0.89), -0.20), "axe": ((0.04, -0.50, -0.58), (0.0, -0.55, -0.83), -0.24)}

    def slam(nm, w):
        f = tf(w)
        g, d, hdrop = SLAM[w]
        hitR = ("c", g, d, (0.0, -0.83, 0.55), POLE_LO)
        L = None
        if w == "dagger":
            hitR = ("c", (0.12, g[1], g[2]), d, (0.0, -0.4, 0.9), POLE_LO)
        up_ = _arc(90.0, -40.0, r=0.28) if w != "dagger" else ("c", (0.14, 0.20, -0.20), (0.0, -0.3, -0.95), (0.0, 0.95, -0.3), POLE_HI)
        Lup = None
        B.bake_b(nm, w, [
            (0, {}, G, "smooth"),
            (f(8), dict(hips=(0.0, -0.02, 0.04), lean=-10.0, head_pitch=-10.0, froll_L=6.0, froll_R=6.0), _armsw(w, up_, Lup), "smooth"),
            (f(12), dict(hips=(0.0, 0.0, 0.04), lean=-12.0, head_pitch=-12.0, froll_L=8.0, froll_R=8.0, breath=2.0), _armsw(w, up_, Lup), "smooth"),
            (f(16), dict(hips=(0.0, hdrop, -0.04), lean=34.0, head_pitch=6.0, step_L=(0.0, 0.0, -0.12), lift_ground=1.0), _armsw(w, hitR, L), "in"),
            (f(22), dict(hips=(0.0, hdrop - 0.02, -0.04), lean=36.0, head_pitch=8.0, step_L=(0.0, 0.0, -0.12), lift_ground=1.0), _armsw(w, hitR, L), "out"),
            (f(32), dict(hips=(0.0, -0.08, 0.0), lean=10.0, step_L=(0.0, 0.0, -0.12)), _G(w, dR=(0.0, -0.06, 0.0), rR=(-20.0, 0.0, 0.0)), "smooth"),
            (f(40), dict(step_L=(0.0, 0.0, 0.0)), G, "smooth")],
            meta=atk_meta(f(16), f(34), events=dict(commit=f(12), impact=f(16))))
    B.per_weapon("attack_slam", "Attack_Slam", slam, B.MELEE)

    # --- zmyłka: zamach i początek ciosu, zatrzymanie i powrót do gardy (bez trafienia) ---
    def feint(nm, w):
        f = tf(w)
        B.bake_b(nm, w, [
            (0, {}, G, "smooth"),
            (f(5), dict(yaw=16.0, hips=(0.0, -0.03, 0.03), lean=-4.0), _armsw(w, _arc(35.0, -25.0)), "smooth"),
            (f(8), dict(yaw=4.0, hips=(0.0, -0.05, -0.03), lean=6.0, step_L=(0.0, 0.0, -0.08)), _armsw(w, _arc(35.0, 18.0)), "in"),
            (f(11), dict(yaw=6.0, hips=(0.0, -0.05, 0.0), lean=2.0, step_L=(0.0, 0.0, -0.08)), _armsw(w, _arc(35.0, 5.0)), "out"),     # zatrzymanie
            (f(18), dict(hips=(0.0, -0.03, 0.02), step_L=(0.0, 0.0, -0.03), head_pitch=-4.0), _G(w, dR=(0.0, 0.02, 0.02)), "smooth"),
            (f(24), {}, G, "smooth")], meta=dict(pose_in="guard", pose_out="guard", family="attack", events=dict(release=f(8), feint=f(11), recover=f(18))))
    B.per_weapon("attack_feint", "Attack_Feint", feint, B.MELEE)

    # --- chybienie: przeciągnięcie ciosu, wypad za ciężarem broni, odzyskanie równowagi ---
    def whiff(nm, w):
        f = tf(w)
        m = BEH_MASS[w]
        B.bake_b(nm, w, [
            (0, {}, G, "smooth"),
            (f(5), dict(yaw=22.0 * m, hips=(0.0, -0.03, 0.03)), _armsw(w, _arc(5.0, -25.0)), "smooth"),
            (f(10), dict(yaw=-6.0, hips=(0.0, -0.08, -0.06), lean=10.0, step_L=(0.0, 0.0, -0.12)), _armsw(w, _arc(5.0, 90.0)), "in"),
            (f(14), dict(yaw=-30.0 * m, hips=(-0.04, -0.10, -0.12), lean=18.0, roll=-6.0, step_L=(0.0, 0.0, -0.12)), _armsw(w, _arc(5.0, follow_phi(w) + 22.0)), "out"),
            (f(19), dict(yaw=-26.0 * m, hips=(-0.03, -0.10, -0.24), lean=16.0, roll=-4.0, step_L=(0.0, 0.0, -0.12), step_R=(0.0, 0.0, -0.30)), _armsw(w, _arc(5.0, follow_phi(w) + 10.0)), "smooth"),
            (f(26), dict(hips=(0.0, -0.05, -0.20), lean=6.0, step_L=(0.0, 0.0, -0.20), step_R=(0.0, 0.0, -0.22), head_pitch=-4.0), _G(w, dR=(0.0, -0.03, 0.0)), "smooth"),
            (f(32), dict(hips=(0.0, 0.0, -0.21), step_L=(0.0, 0.0, -0.21), step_R=(0.0, 0.0, -0.21)), G, "smooth")],
            root_fn=B.root_lin((0.0, 0.0, -0.21), f(28)),
            meta=atk_meta(f(10), f(28), root_travel=0.21, root_dir=1, events=dict(step_r=f(19))))
    B.per_weapon("attack_whiff_recover", "Attack_Whiff_Recover", whiff, B.MELEE)

    # --- przerwany atak: broń odbita w chwili kontaktu (start = poza kontaktu), cofnięcie, powrót do gardy ---
    def interrupted(nm, w):
        f = tf(w)
        B.bake_b(nm, w, [
            (0, dict(yaw=-4.0, hips=(0.0, -0.06, -0.04), lean=8.0), _armsw(w, _arc(35.0, 80.0)), "smooth"),
            (f(3), dict(yaw=12.0, hips=(0.0, -0.04, 0.06), lean=-10.0, head_pitch=-10.0), _armsw(w, _arc(35.0, 5.0, r=0.28)), "out"),
            (f(8), dict(yaw=10.0, hips=(0.0, -0.05, 0.14), lean=-6.0, step_R=(0.0, 0.0, 0.16)), _armsw(w, _arc(35.0, -12.0, r=0.28)), "smooth"),
            (f(16), dict(hips=(0.0, -0.03, 0.15), lean=2.0, step_R=(0.0, 0.0, 0.16), head_pitch=-2.0), _G(w, dR=(0.0, 0.03, 0.0)), "smooth"),
            (f(22), dict(hips=(0.0, 0.0, 0.15), step_R=(0.0, 0.0, 0.15), step_L=(0.0, 0.0, 0.15)), G, "smooth")],
            root_fn=B.root_lin((0.0, 0.0, 0.15), f(18)),
            meta=dict(pose_in="attack_contact", pose_out="guard", family="attack", root_travel=0.15, root_dir=-1,
                      events=dict(impact=0, step_r=f(8), recover=f(18))))
    B.per_weapon("attack_interrupted", "Attack_Interrupted", interrupted, B.MELEE)

    # --- atak specjalny (po power_windup): potężny cios skośny z góry i cięcie powrotne od dołu ---
    def special(nm, w):
        f = tf(w)
        m = BEH_MASS[w]
        body0, arms0 = _special_start(w)
        a1 = _arc(110.0, 92.0, r=0.26)
        a1f = _arc(110.0, follow_phi(w) - 10.0, r=0.24)
        a2w = _arc(250.0, -10.0, r=0.24)
        a2 = _arc(250.0, 92.0, r=0.26)
        a2f = _arc(250.0, 140.0, r=0.24)
        B.bake_b(nm, w, [
            (0, body0, arms0, "smooth"),
            (f(6), dict(yaw=-14.0, hips=(0.0, -0.12 * m, -0.10), lean=16.0, step_L=(0.0, 0.0, -0.16), head_pitch=2.0), _armsw(w, a1), "in"),
            (f(10), dict(yaw=-22.0, hips=(0.0, -0.14 * m, -0.12), lean=20.0, step_L=(0.0, 0.0, -0.16)), _armsw(w, a1f), "out"),
            (f(14), dict(yaw=-18.0, hips=(0.0, -0.12 * m, -0.12), lean=14.0, step_L=(0.0, 0.0, -0.16)), _armsw(w, a2w), "smooth"),
            (f(18), dict(yaw=10.0, hips=(0.0, -0.06, -0.14), lean=4.0, step_L=(0.0, 0.0, -0.16), head_pitch=-6.0), _armsw(w, a2), "in"),
            (f(22), dict(yaw=18.0, hips=(0.0, -0.05, -0.14), lean=-2.0, step_L=(0.0, 0.0, -0.16)), _armsw(w, a2f), "out"),
            (f(32), dict(hips=(0.0, -0.03, -0.08), step_L=(0.0, 0.0, -0.08)), _G(w, dR=(0.0, 0.02, 0.0)), "smooth"),
            (f(40), {}, G, "smooth")],
            meta=atk_meta(f(6), f(34), pin="special_ready", events=dict(commit=0, hit2=f(18), impact=f(6))))
    B.per_weapon("attack_special", "Attack_Special", special, B.MELEE)

    # --- atak kończący: wypad i cios w dół w powalonego/ogłuszonego przeciwnika (cel ~0,5 m nad ziemią) ---
    def finisher(nm, w):
        f = tf(w)
        thrust = w in ("sword_1h", "dagger")
        if thrust:
            up_ = ("c", (0.20, 0.12, -0.20), (0.05, -0.55, -0.83), (0.0, 0.83, -0.55), POLE_HI)
            hit = ("c", (0.10, -0.50, -0.62), (0.0, -0.75, -0.66), (0.0, 0.66, -0.75), POLE_LO)
            hold = ("c", (0.10, -0.56, -0.60), (0.0, -0.78, -0.62), (0.0, 0.62, -0.78), POLE_LO)
        else:
            up_ = _arc(90.0, -40.0, r=0.28)
            hit = ("c", (0.05, -0.38, -0.60), (0.0, -0.35, -0.94), (0.0, -0.94, 0.35), POLE_LO)
            hold = ("c", (0.05, -0.42, -0.58), (0.0, -0.42, -0.91), (0.0, -0.91, 0.42), POLE_LO)
        grabL = ("fc", (-0.10, -0.42, -0.56), (0.0, -0.6, -0.8), (0.0, -1.0, 0.0), (-0.8, -0.3, 0.5))
        L = grabL if w == "sword_1h" else None
        Lup = ("fc", (-0.18, -0.20, -0.50), (0.0, -0.3, -0.95), (0.0, -1.0, 0.0), (-0.8, -0.5, 0.3)) if w == "sword_1h" else None
        if w == "dagger":
            L = ("g", (0.0, -0.10, 0.0), (-30.0, 0.0, 0.0))
            Lup = L
        P1 = dict(hips=(0.0, -0.04, -0.10), lean=6.0, step_L=(0.0, 0.0, -0.30), head_pitch=12.0)
        P2 = dict(hips=(0.0, -0.30, -0.20), lean=30.0, step_L=(0.0, 0.0, -0.30), head_pitch=14.0, lift_ground=1.0)
        B.bake_b(nm, w, [
            (0, {}, G, "smooth"),
            (f(8), dict(P1, open_L=1.0 if w == "sword_1h" else 0.0), _armsw(w, up_, Lup), "smooth"),
            (f(12), dict(P1, hips=(0.0, -0.02, -0.12), lean=2.0, open_L=1.0 if w == "sword_1h" else 0.0, breath=2.0), _armsw(w, up_, Lup), "smooth"),
            (f(16), P2, _armsw(w, hit, L), "in"),
            (f(26), dict(P2, hips=(0.0, -0.32, -0.20)), _armsw(w, hold, L), "smooth"),
            (f(32), dict(P2, hips=(0.0, -0.22, -0.16), lean=20.0), _armsw(w, hit, L), "smooth"),     # wyrwanie broni
            (f(40), dict(hips=(0.0, -0.05, -0.04), lean=6.0, step_L=(0.0, 0.0, -0.10)), _G(w, dR=(0.0, -0.02, 0.0)), "smooth"),
            (f(48), dict(step_L=(0.0, 0.0, 0.0)), G, "smooth")],
            meta=atk_meta(f(16), f(42), events=dict(commit=f(10), release=f(30))))
    B.per_weapon("attack_finisher", "Attack_Finisher", finisher, B.MELEE)

    # --- kontra po uniku/parowaniu: szybkie cięcie odwrotne z półkroku ---
    def counter(nm, w):
        f = tf(w)
        B.bake_b(nm, w, [
            (0, {}, G, "smooth"),
            (f(3), dict(yaw=-16.0, hips=(-0.03, -0.05, 0.0), step_R=(0.06, 0.0, -0.06)), _armsw(w, _arc(160.0, -15.0)), "out"),
            (f(6), dict(yaw=12.0, hips=(0.0, -0.07, -0.06), lean=8.0, step_R=(0.06, 0.0, -0.06), step_L=(0.0, 0.0, -0.10)), _armsw(w, _arc(160.0, 92.0)), "in"),
            (f(10), dict(yaw=22.0, hips=(0.0, -0.07, -0.06), lean=10.0, step_R=(0.06, 0.0, -0.06), step_L=(0.0, 0.0, -0.10)), _armsw(w, _arc(160.0, follow_phi(w))), "out"),
            (f(17), dict(hips=(0.0, -0.03, -0.04), step_R=(0.03, 0.0, -0.05), step_L=(0.0, 0.0, -0.06)), _G(w, dR=(0.0, 0.0, 0.0)), "smooth"),
            (f(22), dict(hips=(0.0, 0.0, -0.06), step_R=(0.0, 0.0, -0.06), step_L=(0.0, 0.0, -0.06)), G, "smooth")],
            root_fn=B.root_lin((0.0, 0.0, -0.06), f(18)),
            meta=atk_meta(f(6), f(18), root_travel=0.06, root_dir=1, events=dict(commit=0)))
    B.per_weapon("counter_attack", "Counter_Attack", counter, B.MELEE)

    # --- pewność siebie: obrót bronią w dłoni (1H, sztylet: koło z boku ciała; 2H, topór: młynek nad głową) ---
    def twirl(nm, w):
        f = tf(w)
        keys = [(0, {}, G, "smooth")]
        if w in ("sword_1h", "dagger"):
            hand = (0.30, -0.12, -0.26) if w == "sword_1h" else (0.28, -0.10, -0.30)
            dirs = [(0.0, 1.0, -0.2), (0.0, 0.2, -1.0), (0.0, -1.0, -0.2), (0.0, -0.2, 1.0), (0.0, 1.0, -0.2), (0.0, 0.2, -1.0)]
            for i, d in enumerate(dirs):
                dv = Vector(d).normalized()
                e = Vector((0.0, -dv.z, dv.y))       # krawędź w kierunku obrotu (w przód-w dół)
                L = ("g",) if w != "dagger" else ("g", (0.0, 0.0, 0.0))
                keys.append((f(6 + 4 * i), dict(lean=-4.0, head_yaw=18.0, head_pitch=6.0, hips=(0.02, 0.0, 0.0)),
                             (("c", hand, tuple(dv), tuple(e), (0.9, -0.5, 0.2)), L), "lin"))
        else:
            hand = (0.10, 0.30, -0.18)
            for i, a in enumerate((0.0, 90.0, 180.0, 270.0, 360.0, 450.0)):
                r = math.radians(a)
                dv = Vector((math.sin(r), 0.18, -math.cos(r))).normalized()
                e = Vector((math.cos(r), 0.0, math.sin(r)))
                keys.append((f(8 + 4 * i), dict(lean=-6.0, head_pitch=-8.0, hips=(0.0, -0.02, 0.0)),
                             (("c", hand, tuple(dv), tuple(e), (0.9, 0.3, 0.3)), ("auto",)), "lin"))
        last = keys[-1][0]
        keys.append((last + f(10), {}, G, "smooth"))
        B.bake_b(nm, w, keys, meta=dict(pose_in="guard", pose_out="guard", family="guard", events=dict(recover=last + f(6))))
    B.per_weapon("confident_twirl", "Confident_Twirl", twirl, B.MELEE)


def main():
    iron_tex = make_procedural_texture("dark_iron_albedo.png", (0.27, 0.28, 0.31), 0.06, stripe_axis=1)
    wood_tex = make_procedural_texture("aged_wood_albedo.png", (0.26, 0.17, 0.10), 0.05, stripe_axis=1)
    leather_tex = make_procedural_texture("worn_leather_albedo.png", (0.16, 0.11, 0.08), 0.03, stripe_axis=0)
    build_all_weapons(iron_tex, wood_tex, leather_tex)
    build_extended_character_clips()
    print("WSZYSTKIE MODELE BRONI I KLIPY WYGENEROWANE POMYŚLNIE.")


if __name__ == "__main__":
    main()
