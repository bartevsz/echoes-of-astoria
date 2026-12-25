import bpy, math, mathutils
P = "/home/bartevsz/echoes-of-astoria/"
S = "/tmp/claude-1000/-home-bartevsz-echoes-of-astoria/b0166c66-c83b-46f9-90b3-bf1843d34197/scratchpad/npc_nowi/"
bpy.ops.wm.read_factory_settings(use_empty=True)
mat = bpy.data.materials.new("atlas")
mat.use_nodes = True
node = mat.node_tree.nodes.new("ShaderNodeTexImage")
node.image = bpy.data.images.load(P + "assets/textures/heraldry/heraldry_albedo.png")
mat.node_tree.nodes.active = node
order = ["dimidiatio", "aquilinus", "martialis", "curvata", "ascendens", "radialis"]


def load(kind, v):
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=P + "assets/models/heraldry/%s_%s.glb" % (kind, v))
    new = [o for o in bpy.data.objects if o not in before]
    for o in new:
        if o.type == "MESH":
            o.data.materials.clear()
            o.data.materials.append(mat)
    bpy.context.view_layer.update()
    pts = [o.matrix_world @ mathutils.Vector(c) for o in new if o.type == "MESH" for c in o.bound_box]
    return new, [min(p[i] for p in pts) for i in range(3)], [max(p[i] for p in pts) for i in range(3)]


sc = bpy.context.scene
sc.render.engine = "BLENDER_WORKBENCH"
sc.display.shading.light = "STUDIO"
sc.display.shading.color_type = "TEXTURE"
sc.view_settings.view_transform = "Standard"
sc.render.film_transparent = True
cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
sc.collection.objects.link(cam)
sc.camera = cam
cam.data.type = "ORTHO"
cam.rotation_euler = (math.radians(90), 0, 0)
for kind, w, h in (("shield", 420, 520), ("banner", 420, 760)):
    for v in order:
        objs, lo, hi = load(kind, v)
        cam.location = ((lo[0] + hi[0]) / 2, -10, (lo[2] + hi[2]) / 2)
        sc.render.resolution_x, sc.render.resolution_y = w, h
        cam.data.ortho_scale = max(hi[2] - lo[2], (hi[0] - lo[0]) * h / w) * 1.06
        sc.render.filepath = S + "r_%s_%s.png" % (kind, v)
        bpy.ops.render.render(write_still=True)
        for o in objs:
            bpy.data.objects.remove(o)
