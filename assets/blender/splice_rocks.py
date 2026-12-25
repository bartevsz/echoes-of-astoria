"""Wstawia plan z place_rocks.gd do world_map.tscn: podmienia WYŁĄCZNIE węzły pod Skaly i wychodnie w Rivers.
Użycie: python3 splice_rocks.py plan.json scena_wejściowa scena_wyjściowa"""
import json
import re
import sys

plan = json.load(open(sys.argv[1]))
text = open(sys.argv[2], encoding="utf-8").read()

# sekcje pliku: nagłówek + [ext_resource]/[sub_resource]/[node]/[connection]
parts = re.split(r"(?m)^(?=\[)", text)
IDS = ["boulder_a", "boulder_b", "boulder_c", "slab_a", "slab_b", "outcrop_a", "outcrop_b",
       "stone_a", "scree_a", "scree_b"]
ext = ['[ext_resource type="PackedScene" path="res://assets/models/rocks/%s.tscn" id="rk_%s"]\n' % (i, i) for i in IDS]


def node(name, parent, rock, xform):
    return '[node name="%s" parent="%s" instance=ExtResource("rk_%s")]\ntransform = %s\n\n' % (name, parent, rock, xform)


new = []
n = 0
for rock, xf in plan["rocks"]:
    new.append(node("Skala_%d" % n, "Skaly", rock, xf))
    n += 1
small = []
count = {}
for kind, rock, xf in plan["loose"]:
    count[kind] = count.get(kind, 0) + 1
    small.append(node("%s_%d" % (kind, count[kind] - 1), "Skaly/Kamyki", rock, xf))

out = []
inserted = False
replaced_outcrops = 0
for p in parts:
    if p.startswith("[ext_resource") and 'id="rk_' in p:
        continue
    if p.startswith("[node"):
        head = p.split("\n", 1)[0]
        parent = re.search(r' parent="([^"]*)"', head)
        parent = parent.group(1) if parent else ""
        name = re.search(r'name="([^"]*)"', head).group(1)
        if name == "Kamyki" and parent == "Skaly":
            out.append(p)
            out.extend(small)
            continue
        if parent == "Skaly" or parent.startswith("Skaly/"):
            continue
        if name in plan["outcrops"] and parent.startswith("Rivers"):
            rock, xf = plan["outcrops"][name]
            out.append(node(name, parent, rock, xf))
            replaced_outcrops += 1
            continue
        out.append(p)
        if name == "Skaly" and parent == ".":
            out.extend(new)
            inserted = True
        continue
    out.append(p)
assert inserted, "brak węzła Skaly"
assert replaced_outcrops == len(plan["outcrops"]), "wychodnie"
last_ext = max(i for i, p in enumerate(out) if p.startswith("[ext_resource"))
out[last_ext] = out[last_ext].rstrip("\n") + "\n" + "".join(ext) + "\n"
result = "".join(out)
# nieużywane już zewnętrzne zasoby po starych skałach
for m in re.findall(r'(?m)^\[ext_resource [^\n]*path="res://[^"]*(?:Rock[ABC]\.tscn|boulder\.res)"[^\n]*id="([^"]+)"\]', result):
    if 'ExtResource("%s")' % m not in result:
        result = re.sub(r'(?m)^\[ext_resource [^\n]*id="%s"\]\n' % re.escape(m), "", result)
result = re.sub(r"load_steps=(\d+)", lambda m: "load_steps=%d" % (int(m.group(1)) + len(IDS)), result, count=1)
open(sys.argv[3], "w", encoding="utf-8").write(result)
print("skały %d, drobnica %d, wychodnie %d" % (len(plan["rocks"]), len(plan["loose"]), replaced_outcrops))
