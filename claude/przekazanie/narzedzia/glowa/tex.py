"""Model z teksturami (preview.blend, układ gry) w tych samych ujęciach co rysunek. argv: katalog wyjściowy."""
import bpy, sys, math
from mathutils import Vector
out = sys.argv[-1]
sc = bpy.context.scene
for a in [o for o in bpy.data.objects if o.type == 'ARMATURE']:
    if a.animation_data: a.animation_data.action = None
    for pb in a.pose.bones: pb.matrix_basis.identity()
sc.render.engine = 'BLENDER_EEVEE'
sc.render.resolution_x, sc.render.resolution_y = 1043, 960
sc.world = bpy.data.worlds.new("w"); sc.world.use_nodes = True
bg = sc.world.node_tree.nodes["Background"]; bg.inputs[0].default_value = (0.55, 0.55, 0.55, 1); bg.inputs[1].default_value = 0.8
for dirv, e in (((0.6, 0.8, 0.9), 3.2), ((-0.9, 0.4, 0.3), 1.4), ((0.2, -0.8, 0.6), 1.5)):
    l = bpy.data.lights.new("s", 'SUN'); l.energy = e
    o = bpy.data.objects.new("s", l); sc.collection.objects.link(o)
    o.rotation_euler = (-Vector(dirv)).to_track_quat('-Z', 'Y').to_euler()
sc.view_settings.view_transform = 'Standard'
cam = bpy.data.cameras.new("c"); cam.type = 'ORTHO'; cam.ortho_scale = 2.75 * 0.2453
co = bpy.data.objects.new("c", cam); sc.collection.objects.link(co); sc.camera = co
at = Vector((0.0074, 0.098, 2.048))
for name, az, el in (("skos", -28, 4), ("przod", 0, 0), ("profil", -90, 0), ("gora", -5, 70)):
    a, e = math.radians(az), math.radians(el)
    d = Vector((-math.sin(a) * math.cos(e), math.cos(a) * math.cos(e), math.sin(e)))
    co.location = at + d * 6
    co.rotation_euler = (-d).to_track_quat('-Z', 'Y').to_euler()
    sc.render.filepath = f"{out}/{name}.png"
    bpy.ops.render.render(write_still=True)
