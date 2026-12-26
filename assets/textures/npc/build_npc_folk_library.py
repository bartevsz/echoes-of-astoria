#!/usr/bin/env python3
"""Twarze, skóry i warstwy strojów nowych postaci (rycerze, szlachta, drwale, rolnicy, klasztor).

Ten sam potok co build_npc_library.py (twarze malowane od zera przez assets/textures/proc/faces.py), ale osobna
tablica 8x8: tablica mieszkańców (36 warstw) jest pełna, a ich tekstury mają zostać bez zmian.
Dodatkowe warstwy: aksamit, futro, słoma i polerowana stal.

Uruchomienie:  nice -n 15 python3 assets/textures/npc/build_npc_folk_library.py
Wynik: assets/textures/npc/folk/*.png, materials/npc/M_NpcFolk.tres, data/materials/npc_folk_layers.json.
Potem: godot --headless --path . --import i assets/blender/generate_npc_folk.py.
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
import heraldry  # noqa: E402
import proctex as P  # noqa: E402

OUT = os.path.join(HERE, "folk")
LEATHERS = ["Worn", "Patched", "DarkOiled", "Suede", "Woven"]
UNUSED = ("M_Fabric_FrayedWraps", "M_Fabric_TatteredRags")
SHADER = "res://shaders/npc_folk_outfit.gdshader"


def _s(*pts):
    return list(pts)


# Cechy twarzy (postacie wymyślone). Kolejność kluczy = kolejność warstw.
FACES = {
    "torsten": dict(skin="#a8765c", age=0.8, hair="#8d867d", iris="#5d7078", frown=0.95, stubble=0.7, dirt=0.25,
                    brow=0.0074, droop=0.0032, mouth_w=0.026, open=0.86, tired=0.5,
                    scars=[_s((0.052, 1.742), (0.040, 1.720), (0.030, 1.694), (0.024, 1.668), (0.022, 1.646)),
                           _s((-0.030, 1.632), (-0.018, 1.626), (-0.008, 1.618))]),
    "hyn": dict(skin="#a2725a", age=0.4, hair="#3a2618", iris="#3f4a34", frown=0.8, stubble=0.85, brow=0.0068,
                    dirt=0.25, scars=[_s((-0.046, 1.652), (-0.036, 1.644), (-0.028, 1.640))]),
    "vit": dict(skin="#b5866c", age=0.05, hair="#8a6436", iris="#5a7488", frown=0.2, stubble=0.12, open=1.08,
                    droop=-0.0006, brow=0.0050, dirt=0.3, slant=0.0004),
    "astrid": dict(skin="#c2957c", age=0.08, female=True, hair="#6a3818", iris="#4f7040", frown=0.0, open=1.22,
                      eye_w=1.10, soft=1.0, folds=0.0, lip="#aa5750", lip_h=1.2, mouth_w=0.021, droop=-0.0016,
                      brow=0.0060, brow_w=0.62, brow_shape=(0.001, 0.0028, 0.0034, 0.0004), brow_hairs=150, lashes=True,
                      blush=0.22, freckles=0.8, slant=0.0006, dirt=0.08),
    "hajib": dict(skin="#b08872", age=0.55, hair="#2b1d16", iris="#3a3440", frown=0.75, open=0.80, slant=0.0024,
                    brow=0.0055, mouth_w=0.022, droop=0.0022, gaunt=0.7, dirt=0.0, lip="#8a5650"),
    "sigrid": dict(skin="#c6a08c", age=0.12, female=True, hair="#1a110c", iris="#4a6a80", frown=0.25, open=0.92,
                        eye_w=1.04, soft=0.9, folds=0.25, slant=0.0019, lip="#984448", lip_h=1.15, mouth_w=0.0185,
                        brow=0.0050, brow_w=0.42, brow_shape=(0.0, 0.0022, 0.0062, 0.0006), brow_hairs=170, lashes=True,
                        droop=0.0002, gaunt=0.35, dirt=0.0, moles=[(0.026, 1.640, 0.0016)]),
    "knut": dict(skin="#9c664a", age=0.45, hair="#4a2c18", iris="#4c3a22", frown=0.7, beard=True, brow=0.0080,
                      mouth_w=0.028, dirt=0.55, scars=[_s((0.036, 1.752), (0.046, 1.736), (0.052, 1.724))]),
    "matr": dict(skin="#a87256", age=0.18, hair="#7a4a22", iris="#566a60", frown=0.3, stubble=0.55, droop=-0.0014,
                 brow=0.0066, mouth_w=0.027, dirt=0.5),
    "radek_smolarz": dict(skin="#8a6250", age=0.65, hair="#38332e", iris="#5a4630", frown=0.6, beard=True, tired=0.9,
                      gaunt=0.8, dirt=1.0, brow=0.0064, open=0.9),
    "biela": dict(skin="#a9775a", age=0.6, female=True, hair="#8a7c6c", brow_hair="#77685a", iris="#5a3c24", frown=0.1,
                   tired=0.35, soft=0.5, folds=0.55, lip="#9a5c52", lip_h=0.78, mouth_w=0.027, droop=-0.0014,
                   brow=0.0062, brow_w=0.95, brow_shape=(-0.0012, -0.0008, 0.0004, -0.0024), open=0.84, eye_w=0.96,
                   blush=0.30, gaunt=0.2, freckles=0.3, dirt=0.3, moles=[(-0.040, 1.646, 0.0024)]),
    "sven": dict(skin="#a66c50", age=0.95, hair="#b4ada2", brow_hair="#a8a196", iris="#62747c", frown=0.3,
                   stubble=0.9, droop=0.0008, gaunt=0.9, dirt=0.3, open=0.82, brow=0.0068),
    "leif": dict(skin="#b07c5e", age=0.0, hair="#a27c46", iris="#4e6a7c", frown=0.1, open=1.15, droop=-0.0022,
                   brow=0.0044, mouth_w=0.022, dirt=0.6),
    "vojt": dict(skin="#ac8470", age=0.9, hair="#a8a39a", brow_hair="#b6b0a6", iris="#56606e", frown=0.45,
                   gaunt=0.6, tired=0.4, droop=0.0016, brow=0.0078, dirt=0.05),
    "einar": dict(skin="#bc9076", age=0.02, hair="#3c2a1a", iris="#6a4c2c", frown=0.15, open=1.1, brow=0.0052,
                  lip="#946058", dirt=0.1, slant=0.0002),
    "haldor": dict(skin="#a87a5e", age=0.7, hair="#6a5c4c", iris="#4a6444", frown=0.15, beard=True, droop=-0.0012,
                    brow=0.0060, dirt=0.3, open=0.94),
    "prokop": dict(skin="#b89682", age=0.4, hair="#3a2c22", iris="#4a5260", frown=0.55, tired=0.85, stubble=0.2,
                   gaunt=0.9, dirt=0.05, brow=0.0050, mouth_w=0.020, droop=0.0014),
    "ulf": dict(skin="#b47a62", age=0.48, hair="#7a3c1e", iris="#4a5c6c", frown=0.1, stubble=0.6, droop=-0.0020,
                    mouth_w=0.028, brow=0.0058, dirt=0.3, open=0.9),
    "alstr": dict(skin="#b28670", age=0.6, hair="#6c6258", iris="#515a50", frown=0.6, open=0.86, droop=0.0020,
                  brow=0.0058, mouth_w=0.024, gaunt=0.25, tired=0.5, dirt=0.08),
}


def steel(rng):
    """Polerowana stal płytowa: delikatne wklepania i rysy; jasna, barwę nadaje kolor wierzchołka."""
    dents = P.fbm(rng, 90, 4)
    scratch = P.noise(rng, 0.7, 26.0) * P.step(1.2, 2.4, P.noise(rng, 14.0))
    tone = 0.66 + 0.055 * dents + 0.07 * scratch + 0.02 * P.noise(rng, 1.0)
    pit = P.step(2.4, 3.2, P.noise(rng, 2.2))
    tone = tone - 0.14 * pit
    rgb = np.clip(np.repeat(tone[..., None], 3, axis=2), 0, 1)
    height = dents * 1.4 + scratch * 0.25 - pit * 0.8
    rough = np.clip(0.34 + 0.06 * dents + 0.10 * scratch + 0.3 * pit, 0.2, 0.8)
    return rgb, P.normal_map(height, 0.9), rough


def velvet(rng):
    """Aksamit: gęsty krótki włos, miękkie przebłyski na fałdach."""
    pile = P.noise(rng, 0.9)
    sheen = P.fbm(rng, 110, 3)
    tone = 0.58 + 0.018 * sheen + 0.04 * pile
    rgb = np.clip(np.repeat(tone[..., None], 3, axis=2), 0, 1)
    height = pile * 0.35 + P.noise(rng, 6.0) * 0.08
    return rgb, P.normal_map(height, 1.3), np.clip(0.84 - 0.025 * sheen, 0.5, 0.95)


def fur(rng):
    """Futro: pasma włosia w dół kafla z jaśniejszymi końcami."""
    strand = P.noise(rng, 1.2, 9.0)
    tuft = P.noise(rng, 7.0, 16.0)
    tone = 0.56 + 0.14 * strand + 0.11 * tuft
    rgb = np.clip(np.repeat(tone[..., None], 3, axis=2), 0, 1)
    return rgb, P.normal_map(strand * 0.9 + tuft * 1.6, 2.4), np.full((P.S, P.S), 0.9)


def straw(rng):
    """Plecionka słomy (kapelusz, kosz)."""
    height, tone = P.weave(rng, 22, fuzz=0.35, slub=0.9, gap=0.10)
    t = np.clip(0.68 * tone + 0.12 + 0.08 * P.noise(rng, 1.0, 9.0), 0, 1)
    rgb = np.repeat(t[..., None], 3, axis=2)
    return rgb, P.normal_map(height, 3.2), np.full((P.S, P.S), 0.72)


def add_heraldry(lay, rng):
    """Pole herbowe (jasna wełna, barwę nadaje gra z data/npc_villagers.json) i sześć godeł jako naszywki."""
    weave, tone = P.weave(rng, 44, fuzz=1.1, slub=0.5, twill=True)
    cloth = np.clip(0.80 + 0.18 * (tone - tone.mean()) + 0.05 * P.fbm(rng, 90, 4), 0, 1)
    normal = P.normal_map(weave, 2.4)
    rough = np.full((P.S, P.S), 0.93)
    lay.add("M_HerbField", np.repeat(cloth[..., None], 3, axis=2), normal, rough, (0.18, 0.18), 1.3)
    for variant in heraldry.VARIANTS:
        e = heraldry.emblem(variant, P.S)
        wear = P.step(1.5, 2.4, P.noise(rng, 2.0) + P.fbm(rng, 60, 4))
        rgb = np.clip(e[..., :3] * (0.82 + 0.20 * cloth)[..., None] * (1.0 - 0.18 * wear)[..., None], 0, 1)
        relief = P.gauss((e[..., 3] > 0.5).astype(float), 1.2) * 1.5 + weave * 0.6
        lay.add("M_Herb_" + variant, np.dstack([rgb, e[..., 3]]), P.normal_map(relief, 1.6), rough * 0.9, (1.0, 1.0), 1.0)


def main():
    os.makedirs(OUT, exist_ok=True)
    os.makedirs(os.path.join(fb.ROOT, "materials/npc"), exist_ok=True)
    fb.GRID = 8  # dotyczy save_array() i write() tylko w tym procesie
    faces.CHARACTERS.update(FACES)
    rng = np.random.default_rng(2512)
    lay = fb.Layers()
    lay.add_common(rng, LEATHERS)
    if "M_Fabric_Chainmail" not in [l["name"] for l in lay.layers]:
        rgb, normal, rough = P.chainmail(rng)
        lay.add("M_Fabric_Chainmail", rgb, normal, rough, (0.16, 0.16), 1.9, 0.65)
    for name, fn, metres, boost, metallic in (("M_Fabric_Velvet", velvet, (0.22, 0.22), 1.7, 0.0),
                                              ("M_Fabric_Fur", fur, (0.16, 0.16), 1.7, 0.0),
                                              ("M_Fabric_Straw", straw, (0.14, 0.14), 1.6, 0.0),
                                              ("M_Steel", steel, (0.45, 0.45), 1.35, 0.78)):
        rgb, normal, rough = fn(rng)
        lay.add(name, rgb, normal, rough, metres, boost, metallic)
    for i in reversed([i for i, l in enumerate(lay.layers) if l["name"] in UNUSED]):
        for part in (lay.layers, lay.albedo, lay.normals, lay.roughs):
            del part[i]
    add_heraldry(lay, rng)
    skins = {}
    for n, key in enumerate(FACES):
        skins[key] = FACES[key]["skin"]
        lay.add_person(key, 9100 + n, OUT)
    lay.add_fringe(rng, OUT)
    material = os.path.join(fb.ROOT, "materials/npc/M_NpcFolk.tres")
    lay.write(os.path.join(OUT, "folk_array_"), material, "M_NpcFolk",
              os.path.join(fb.ROOT, "data/materials/npc_folk_layers.json"), "procedural (assets/textures/proc)", skins)
    with open(material, encoding="utf-8") as fh:
        text = fh.read()
    with open(material, "w", encoding="utf-8") as fh:
        fh.write(text.replace("res://shaders/enemy_outfit.gdshader", SHADER))
    print("warstwy:", len(lay.layers))


if __name__ == "__main__":
    main()
