"""Szara bryła głowy i kaptura (układ źródła) w ujęciach jak na rysunku. argv: katalog wyjściowy."""
import bpy, sys, math, faulthandler
faulthandler.dump_traceback_later(90, exit=True)
from mathutils import Vector
sys.path.append('/home/bartevsz/echoes-of-astoria/assets/blender')
import importlib
import generate_wezoludz as g
import wezoludz_glowa as h
out = sys.argv[-1]
bpy.ops.wm.open_mainfile(filepath='/home/bartevsz/snake_dlonie.blend', load_ui=False)
originals = list(bpy.data.objects)
parts = [g.load_part(n) for n in ("Cube", "Cylinder.001", "Sphere.001")]
for o in originals: bpy.data.objects.remove(o)
skin = bpy.data.materials.new("glina"); skin.diffuse_color = (0.55, 0.55, 0.55, 1)
mouth = bpy.data.materials.new("usta"); mouth.diffuse_color = (0.12, 0.08, 0.08, 1)
eye = bpy.data.materials.new("oko"); eye.diffuse_color = (0.75, 0.45, 0.05, 1)
for p in parts: p.data.materials.clear(); p.data.materials.append(skin)
head, plates, eyes = h.build_head(skin, mouth)
eyes.data.materials.append(eye)
hood = h.build_hood(skin)
tris = 0
for o in (head, plates, eyes, hood):
    o.data.calc_loop_triangles(); n = len(o.data.loop_triangles); tris += n; print("TRIS", o.name, n)
print("TRIS razem", tris)
sc = bpy.context.scene
sc.render.engine = 'BLENDER_WORKBENCH'
sh = sc.display.shading
sh.light = 'STUDIO'; sh.color_type = 'MATERIAL'; sh.show_cavity = True; sh.cavity_type = 'BOTH'; sh.show_shadows = False
sc.display.render_aa = '8'
sc.render.resolution_x, sc.render.resolution_y = 1043, 960
sc.world = bpy.data.worlds.new("w"); sc.world.color = (0.85, 0.84, 0.80)
sc.view_settings.view_transform = 'Standard'
cam = bpy.data.cameras.new("c"); cam.type = 'ORTHO'; cam.ortho_scale = 2.75
co = bpy.data.objects.new("c", cam); sc.collection.objects.link(co); sc.camera = co
at = Vector((0.1, -0.03, 1.27))
for name, az, el in (("skos", -28, 4), ("przod", 0, 0), ("profil", -90, 0), ("gora", -5, 70)):
    a, e = math.radians(az), math.radians(el)
    d = Vector((math.cos(a) * math.cos(e), math.sin(a) * math.cos(e), math.sin(e)))
    co.location = at + d * 12
    co.rotation_euler = (-d).to_track_quat('-Z', 'Y').to_euler()
    sc.render.filepath = f"{out}/{name}.png"
    bpy.ops.render.render(write_still=True)
