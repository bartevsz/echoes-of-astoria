import bpy, sys, math
from mathutils import Vector
from mathutils.bvhtree import BVHTree
sys.path.append('/home/bartevsz/echoes-of-astoria/assets/blender')
import generate_wezoludz as g
import wezoludz_glowa as h
out = sys.argv[-1]
bpy.ops.wm.open_mainfile(filepath='/home/bartevsz/snake_dlonie.blend', load_ui=False)
originals = list(bpy.data.objects)
parts = {n: g.load_part(n) for n in ("Cube", "Cube.002", "Cube.003", "Cylinder.001", "Sphere.001")}
for o in originals: bpy.data.objects.remove(o)
def tree(o): return BVHTree.FromPolygons([v.co.copy() for v in o.data.vertices], [list(p.vertices) for p in o.data.polygons])
for n in ("Cube.002", "Cube.003", "Cylinder.001"):
    V = [v.co for v in parts[n].data.vertices]
    print("PART", n, [round(min(v[i] for v in V), 2) for i in range(3)], [round(max(v[i] for v in V), 2) for i in range(3)])
th = tree(parts["Cube.003"]); oh = tree(parts["Cube.002"])
for z in (0.6, 0.9, 1.2, 1.5, 1.8, 2.0, 2.15):
    row = []
    for ang in (0, 45, 90, 135, 180):   # 0 = przód, 90 = lewy bok, 180 = tył
        a = math.radians(ang)
        d = Vector((math.cos(a), math.sin(a), 0)); o = Vector((0, h.FY, z))
        hits = []
        for t in (th, oh):
            p = o; ds = []
            for _ in range(4):
                hit = t.ray_cast(p, d)
                if hit[0] is None: break
                ds.append(round((hit[0] - o).length, 2)); p = hit[0] + d * 0.002
            hits.append(ds)
        row.append("%d: kaptur %s stara %s" % (ang, hits[0], hits[1]))
    print("PART z=%.2f" % z, " | ".join(row))
skin = bpy.data.materials.new("glina"); skin.diffuse_color = (0.55, 0.55, 0.55, 1)
hm = bpy.data.materials.new("kaptur"); hm.diffuse_color = (0.35, 0.3, 0.45, 1)
mouth = bpy.data.materials.new("usta"); mouth.diffuse_color = (0.12, 0.08, 0.08, 1)
eye = bpy.data.materials.new("oko"); eye.diffuse_color = (0.75, 0.45, 0.05, 1)
for p in parts.values(): p.data.materials.clear(); p.data.materials.append(skin)
parts["Cube.003"].data.materials[0] = hm
bpy.data.objects.remove(parts.pop("Cube.002"))
head, plates, eyes = h.build_head(skin, mouth, th)
eyes.data.materials.append(eye)
sc = bpy.context.scene
sc.render.engine = 'BLENDER_WORKBENCH'
sh = sc.display.shading; sh.light = 'STUDIO'; sh.color_type = 'MATERIAL'; sh.show_cavity = True
sc.render.resolution_x, sc.render.resolution_y = 1043, 960
sc.world = bpy.data.worlds.new("w"); sc.world.color = (0.85, 0.84, 0.80)
sc.view_settings.view_transform = 'Standard'
cam = bpy.data.cameras.new("c"); cam.type = 'ORTHO'; cam.ortho_scale = 2.75
co = bpy.data.objects.new("c", cam); sc.collection.objects.link(co); sc.camera = co
at = Vector((0.0, -0.03, 1.27))
for name, az, el in (("skos", -32, 4), ("przod", 0, 0), ("profil", -90, 0), ("tyl", 180, 8), ("gora", 0, 75), ("tyl_skos", -140, 20)):
    a, e = math.radians(az), math.radians(el)
    d = Vector((math.cos(a) * math.cos(e), math.sin(a) * math.cos(e), math.sin(e)))
    co.location = at + d * 12
    co.rotation_euler = (-d).to_track_quat('-Z', 'Y').to_euler()
    sc.render.filepath = f"{out}/{name}.png"
    bpy.ops.render.render(write_still=True)
