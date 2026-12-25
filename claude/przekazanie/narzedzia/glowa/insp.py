import bpy, sys
sys.path.append('/home/bartevsz/echoes-of-astoria/assets/blender')
import generate_wezoludz as g
for n,k in g.PARTS.items():
    ob=g.load_part(n); me=ob.data
    V=[v.co for v in me.vertices]
    me.calc_loop_triangles()
    print('OBJ',n,k,[round(min(v[i] for v in V),2) for i in range(3)],[round(max(v[i] for v in V),2) for i in range(3)],len(me.loop_triangles))
