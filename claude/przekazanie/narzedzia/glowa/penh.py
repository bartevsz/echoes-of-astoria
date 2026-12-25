"""Łeb i kaptur w pancerzu, naramiennikach, rękach i tułowiu: nowe przenikania względem spoczynku, każda klatka."""
import bpy, numpy as np, math
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree
sc = bpy.context.scene
rig = bpy.data.objects['Szkielet']; body = bpy.data.objects['Wezoludz']; arm = bpy.data.objects['Zbroja']
def ints(me, n):
    a = np.zeros(len(me.vertices), np.int32); me.attributes[n].data.foreach_get('value', a); return a
part = ints(body.data, 'part'); plate = ints(arm.data, 'plate'); outer = ints(arm.data, 'outer')
def co(o):
    e = o.evaluated_get(bpy.context.evaluated_depsgraph_get()); m = e.to_mesh()
    V = np.empty(len(m.vertices) * 3); m.vertices.foreach_get('co', V); e.to_mesh_clear(); return V.reshape(-1, 3)
gn = {g.index: g.name for g in body.vertex_groups}
dom = np.array([gn[max(v.groups, key=lambda g: g.weight).group] for v in body.data.vertices])
hp = np.isin(part, (1, 2, 7)) & (dom != 'Tongue')
TARGETS = {'pancerz': [list(p.vertices) for p in arm.data.polygons if all(outer[i] for i in p.vertices) and plate[p.vertices[0]] <= 5],
           'naramienniki': [list(p.vertices) for p in body.data.polygons if part[p.vertices[0]] == 5],
           'rece': [list(p.vertices) for p in body.data.polygons if part[p.vertices[0]] in (3, 6)]}
def inside():
    B, A = co(body), co(arm)
    out = {}
    for name, polys in TARGETS.items():
        V = A if name == 'pancerz' else B
        tree = BVHTree.FromPolygons(V.tolist(), polys)
        lim = 0.035 if name == 'pancerz' else 0.06
        d = {}
        for i in np.nonzero(hp)[0]:
            p = Vector(B[i]); q, n, _f, dist = tree.find_nearest(p, lim)
            if q is not None and (p - q).dot(n) < -0.006 and abs((p - q).normalized().dot(n)) > 0.6:
                d[i] = dist
        out[name] = d
    return out
if rig.animation_data: rig.animation_data.action = None
def reset():
    for pb in rig.pose.bones: pb.matrix_basis.identity()
    bpy.context.view_layer.update()
reset()
rest = inside()
print('PEN spoczynek', ' '.join('%s %d/%.0fmm' % (k, len(v), 1000 * max(v.values(), default=0)) for k, v in rest.items()))
def report(label, worst):
    print('PEN', label, ' '.join('%s %d/%.0fmm' % (k, c, 1000 * d) for k, (c, d) in worst.items() if c) or '-')
def add(worst):
    for k, v in inside().items():
        new = {i: d for i, d in v.items() if i not in rest[k]}
        c, m = worst.get(k, (0, 0.0))
        worst[k] = (max(c, len(new)), max(m, max(new.values(), default=0.0)))
rig.animation_data_create()
for a in bpy.data.actions:
    rig.animation_data.action = a
    if a.slots: rig.animation_data.action_slot = a.slots[0]
    f0, f1 = (int(x) for x in a.frame_range)
    worst = {}
    for f in list(range(f0, f1 + 1, 3)) + [f1]:
        sc.frame_set(f); add(worst)
    report(a.name, worst)
rig.animation_data.action = None
for yaw in (-80, -45, 45, 80):  # warstwa patrzenia z gry: szyja 0.4, głowa 0.6
    reset()
    for bone, share in (('Neck', 0.4), ('Head', 0.6)):
        pb = rig.pose.bones[bone]
        h = pb.matrix.translation.copy()
        pb.matrix = Matrix.Translation(h) @ Matrix.Rotation(math.radians(yaw * share), 4, 'Z') @ Matrix.Translation(-h) @ pb.matrix
        bpy.context.view_layer.update()
    worst = {}; add(worst); report('spojrzenie_%d' % yaw, worst)
