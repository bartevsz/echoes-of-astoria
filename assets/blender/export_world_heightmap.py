"""Eksport rzeźby z world.blend do mapy wysokości gry (tylko ODCZYT pliku .blend, nic nie zapisuje).

UWAGA: od 23.12 teren jest rzeźbiony bezpośrednio w Godocie (Terrain3D) i TO ON JEST ŹRÓDŁEM PRAWDY. Po rzeźbieniu
w Godocie NIE importuj ponownie wysokości z Blendera. Dopóki istnieje data/world/user_sculpt.lock, przyciski
„reimport_heights” i „repaint_textures_from_masks” oraz build_world_map.gd niczego nie nadpisują. Opis niżej dotyczy
tylko świadomego porzucenia rzeźby z Godota (usunięcie blokady po zrobieniu kopii data/terrain/world).

JAK PRZEJŚĆ PO ZMIANIE RZEŹBY (powtarzalny re-import):
  1. Zapisz rzeźbę w Blenderze (plik ~/world.blend).
  2. W katalogu projektu:  nice -n 15 blender -b ~/world.blend --python assets/blender/export_world_heightmap.py
     (opcjonalnie: ... --python assets/blender/export_world_heightmap.py -- /inna/sciezka/katalog_wyjsciowy)
  3. W edytorze Godot otwórz scenes/world/world_map.tscn, zaznacz węzeł WorldMapTool i kliknij
     „reimport_heights” (zmienia TYLKO wysokości Terrain3D; ręcznie postawione węzły, malowanie tekstur
     i rośliność zostają). Potem „regenerate_*” dla lasu/pól/rzek, jeśli zmienił się teren.
  Maski stref (rzeki, las, pola, skały, klasztor) są zapisane w data/world/*.png i nie wymagają zrzutu ekranu.

Wyjście (data/world/):
  world_height.r32  - 256 x 256 float32 (little endian), wiersz j = Godot Z = -100 + j*0,78125 m,
                      kolumna i = Godot X = -100 + i*0,78125 m. Wysokość w metrach (Blender Z).
  world_height_meta.json - rozmiar, zakres, krok.
Układ: Blender (x, y, z) -> Godot (x, z, -y). Wysokości próbkowane promieniem z góry na siatce po scalonym
obiekcie `Plane` (modyfikatory uwzględnione); brakujące próbki przy krawędzi dopełniane najbliższym sąsiadem.
"""
import json
import os
import struct
import sys

import bpy
import mathutils
from mathutils.bvhtree import BVHTree

N = 256
STEP = 0.78125
HALF = 100.0

out_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "data", "world")
if "--" in sys.argv:
    rest = sys.argv[sys.argv.index("--") + 1:]
    if rest:
        out_dir = rest[0]
out_dir = os.path.abspath(out_dir)
os.makedirs(out_dir, exist_ok=True)

obj = bpy.data.objects.get("Plane")
if obj is None:
    meshes = [o for o in bpy.data.objects if o.type == "MESH"]
    obj = max(meshes, key=lambda o: len(o.data.vertices))
dg = bpy.context.evaluated_depsgraph_get()
ev = obj.evaluated_get(dg)
me = ev.to_mesh()
me.transform(obj.matrix_world)
bvh = BVHTree.FromPolygons([v.co.copy() for v in me.vertices], [tuple(p.vertices) for p in me.polygons])

H = [[None] * N for _ in range(N)]
for j in range(N):
    gz = -HALF + j * STEP
    by = -gz
    for i in range(N):
        gx = -HALF + i * STEP
        hit = bvh.ray_cast(mathutils.Vector((gx, by, 1000.0)), mathutils.Vector((0.0, 0.0, -1.0)))
        if hit[0] is not None:
            H[j][i] = hit[0].z
missing = sum(1 for row in H for v in row if v is None)
for _ in range(8):
    if missing == 0:
        break
    G = [row[:] for row in H]
    for j in range(N):
        for i in range(N):
            if G[j][i] is None:
                for dj, di in ((0, 1), (0, -1), (1, 0), (-1, 0)):
                    jj, ii = j + dj, i + di
                    if 0 <= jj < N and 0 <= ii < N and H[jj][ii] is not None:
                        G[j][i] = H[jj][ii]
                        break
    H = G
    missing = sum(1 for row in H for v in row if v is None)
flat = [v for row in H for v in row]
with open(os.path.join(out_dir, "world_height.r32"), "wb") as f:
    f.write(struct.pack("<%df" % len(flat), *flat))
meta = {
    "source": bpy.data.filepath,
    "size": N,
    "step_m": STEP,
    "origin_m": [-HALF, -HALF],
    "height_min_m": min(flat),
    "height_max_m": max(flat),
    "mapping": "Godot x = Blender x, Godot z = -Blender y, Godot y = Blender z",
}
with open(os.path.join(out_dir, "world_height_meta.json"), "w") as f:
    json.dump(meta, f, indent=2)
print("export_world_heightmap: OK", meta["height_min_m"], meta["height_max_m"], "->", out_dir)
