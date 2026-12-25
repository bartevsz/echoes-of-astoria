# Rendery kontrolne w Blenderze (Eevee): kilka widoków modelu i klatki kluczowe klipów.
import math
import os

import bpy
from mathutils import Vector


def setup_lookdev(size=(900, 700)):
    sc = bpy.context.scene
    for eng in ("BLENDER_EEVEE", "BLENDER_EEVEE_NEXT"):
        try:
            sc.render.engine = eng
            break
        except TypeError:
            continue
    sc.render.resolution_x, sc.render.resolution_y = size
    sc.render.film_transparent = False
    sc.view_settings.view_transform = "AgX" if "AgX" in [i.identifier for i in sc.view_settings.bl_rna.properties["view_transform"].enum_items] else "Filmic"
    w = bpy.data.worlds.get("WLSky") or bpy.data.worlds.new("WLSky")
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs["Color"].default_value = (0.32, 0.36, 0.42, 1)
    bg.inputs["Strength"].default_value = 0.55
    sc.world = w
    if "WLKey" not in bpy.data.objects:
        for nm, rot, energy, col in (("WLKey", (math.radians(50), 0, math.radians(35)), 3.2, (1.0, 0.93, 0.82)),
                                     ("WLRim", (math.radians(60), 0, math.radians(200)), 1.6, (0.7, 0.8, 1.0))):
            ld = bpy.data.lights.new(nm, "SUN")
            ld.energy = energy
            ld.color = col
            ld.angle = math.radians(6)
            lo = bpy.data.objects.new(nm, ld)
            bpy.context.collection.objects.link(lo)
            lo.rotation_euler = rot
    if "WLGround" not in bpy.data.objects:
        me = bpy.data.meshes.new("WLGround")
        s = 6.0
        me.from_pydata([(-s, -s, 0), (s, -s, 0), (s, s, 0), (-s, s, 0)], [], [(0, 1, 2, 3)])
        g = bpy.data.objects.new("WLGround", me)
        bpy.context.collection.objects.link(g)
        m = bpy.data.materials.new("WLGroundMat")
        m.use_nodes = True
        m.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.16, 0.15, 0.12, 1)
        m.node_tree.nodes["Principled BSDF"].inputs["Roughness"].default_value = 0.95
        me.materials.append(m)


def shot(path, target, dist, yaw_deg, pitch_deg=8.0, lens=50.0, ortho=None):
    sc = bpy.context.scene
    cd = bpy.data.cameras.new("WLCam")
    if ortho:
        cd.type = "ORTHO"
        cd.ortho_scale = ortho
    else:
        cd.lens = lens
    cam = bpy.data.objects.new("WLCam", cd)
    bpy.context.collection.objects.link(cam)
    t = Vector(target)
    yaw, pit = math.radians(yaw_deg), math.radians(pitch_deg)
    cam.location = t + Vector((math.sin(yaw) * math.cos(pit), math.cos(yaw) * math.cos(pit), math.sin(pit))) * dist
    cam.rotation_euler = (t - cam.location).to_track_quat("-Z", "Y").to_euler()
    sc.camera = cam
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    bpy.data.objects.remove(cam)
    bpy.data.cameras.remove(cd)


def views(prefix, height, length):
    """Bok, przód 3/4, tył 3/4, przód, góra (orto) - ścieżki prefix_<widok>.png."""
    c = (0, 0, height * 0.55)
    d = max(length, height) * 2.6
    out = []
    for nm, yaw, pit, orth in (("side", 90, 4, max(length, height) * 1.45), ("front34", 35, 12, None), ("back34", 215, 14, None),
                               ("front", 0, 5, None), ("top", 90, 88, max(length, height) * 1.45), ("head", 50, 10, None)):
        p = f"{prefix}_{nm}.png"
        if nm == "head":
            shot(p, (0, length * 0.55, height * 1.02), height * 1.25, yaw, pit, lens=60)
        else:
            shot(p, c, d, yaw, pit, ortho=orth)
        out.append(p)
    return out
