#!/usr/bin/env python3
"""Twarze, skóry i warstwy strojów mieszkańców klasztoru, malowane od zera (assets/textures/proc).

Koncept assets/concepts/npc_twarze.png jest tylko opisem postaci (wiek, włosy, przepaska, kaptur): żadne jego
piksele nie trafiają do tekstur. Osobna tablica, bo 9 twarzy i 9 skór nie mieści się w tablicy przeciwników.
Uruchomienie (po build_leather_library.py):  nice -n 15 python3 assets/textures/npc/build_npc_library.py
Wynik: assets/textures/npc/*.png, materials/npc/M_NpcOutfit.tres, data/materials/npc_layers.json.
Potem: godot --headless --path . --import i assets/blender/generate_npc_villagers.py.
"""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "proc"))
sys.path.insert(0, os.path.join(HERE, "..", "fabric"))
import build_fabric_library as fb  # noqa: E402
import faces  # noqa: E402
import proctex as P  # noqa: E402

# Podzbiór skór, żeby zmieścić się w 36 warstwach shadera.
LEATHERS = ["Worn", "Patched", "DarkOiled", "Suede", "Woven", "Cracked"]
PEOPLE = ["bogumil", "radek", "milosz", "dobromir", "jagna", "wojtek", "zygfryd", "sulimir", "jarek"]


def main():
    os.makedirs(os.path.join(fb.ROOT, "materials/npc"), exist_ok=True)
    rng = np.random.default_rng(912)
    lay = fb.Layers()
    lay.add_common(rng, LEATHERS)
    rgb, normal, rough = P.chainmail(rng)
    P.save_png(rgb, os.path.join(HERE, "chainmail_albedo.png"))
    lay.add("M_Fabric_Chainmail", rgb, normal, rough, (0.16, 0.16), 1.9, 0.65)
    skins = {}
    for n, key in enumerate(PEOPLE):
        skins[key] = faces.CHARACTERS[key]["skin"]
        lay.add_person(key, 8000 + n, HERE)
    lay.add_fringe(rng, HERE)
    lay.write(os.path.join(HERE, "npc_array_"), os.path.join(fb.ROOT, "materials/npc/M_NpcOutfit.tres"), "M_NpcOutfit",
              os.path.join(fb.ROOT, "data/materials/npc_layers.json"), "procedural (assets/textures/proc)", skins)
    print("warstwy:", len(lay.layers))


if __name__ == "__main__":
    main()
