import sys, collections, traceback
sys.path.insert(0, "/home/bartevsz/echoes-of-astoria/assets/blender")
import generate_npc_folk as F
g = F.g
import os
acc = collections.Counter()
orig = g.Mesh.f
def f(self, idx, col, mat=g.CLOTH, uvs=None):
    st = traceback.extract_stack(limit=8)[:-1]
    names = [s.name for s in st]
    lines = [s for s in st if s.filename.endswith("generate_npc_folk.py") and s.name.startswith(("build_", "habit", "hose", "shoes"))]
    key = (names[-2] if len(names) > 1 else "", lines[-1].lineno if lines else 0)
    acc[key] += len(idx) - 2
    orig(self, idx, col, mat, uvs)
g.Mesh.f = f
F.k.load_poses(g.RIG_PATH, ["Idle"])
for name in sys.argv[sys.argv.index("--") + 1].split(","):
    acc.clear()
    _a, bones = g.load_rig()
    F.BUILDERS[name](bones)
    print("== ", name, sum(acc.values()))
    for k, v in acc.most_common(22):
        print(v, k)
