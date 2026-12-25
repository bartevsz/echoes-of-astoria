#!/usr/bin/env python3
"""Tkaniny, metal, skóra i twarze przeciwników malowane od zera (assets/textures/proc) + warstwy strojów.
Atlasy użytkownika są tylko inspiracją: żadne ich piksele nie trafiają do tekstur.

Uruchomienie (po build_leather_library.py):  nice -n 15 python3 assets/textures/fabric/build_fabric_library.py
Wynik: assets/textures/fabric/*.png, materials/fabric/M_Fabric_*.tres, materials/characters/M_EnemyOutfit.tres
(tablice tekstur dla shaders/enemy_outfit.gdshader), data/materials/enemy_layers.json.
Potem: godot --headless --path . --import, a po zmianie kolorów także generate_enemy_archetypes.py.
"""
import json
import os
import sys

import numpy as np
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "proc"))
import faces  # noqa: E402
import proctex as P  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
MAT_DIR = os.path.join(ROOT, "materials/fabric")
SIZE = P.S
GRID = 6
TILE_M = 0.42  # metry kafla skóry ciała
LEATHERS = ["Worn", "Studded", "Patched", "DarkOiled", "Suede", "Quilted", "Cracked", "Woven", "Scarred"]


def fringe(rng):
    """Frędzle: gęsta tkanina u góry, niżej pojedyncze nitki; alfa do alpha-scissor."""
    height, tone = P.weave(rng, 46, fuzz=1.0, slub=0.8)
    rgb = np.repeat(np.clip(0.62 * tone + 0.16 + 0.08 * P.noise(rng, 1.2, 22.0), 0.35, 1.0)[..., None], 3, axis=2)
    mask = Image.new("L", (SIZE, SIZE), 0)
    d = ImageDraw.Draw(mask)
    d.rectangle([0, 0, SIZE, int(SIZE * 0.22)], fill=255)
    x = 0.0
    while x < SIZE:
        width = rng.uniform(9, 22)
        length = SIZE * rng.uniform(0.3, 0.98) ** 1.3 + SIZE * 0.18
        lean = rng.uniform(-18, 18)
        d.polygon([(x, SIZE * 0.2), (x + width, SIZE * 0.2), (x + width * 0.5 + lean, length)], fill=255)
        x += width * rng.uniform(0.7, 1.1)
    return np.dstack([rgb, np.asarray(mask) / 255.0])


class Layers:
    """Warstwy tablicy tekstur jednego materiału stroju."""

    def __init__(self):
        self.layers, self.albedo, self.normals, self.roughs = [], [], [], []

    def add(self, name, rgb, normal, rough, metres, boost, metallic=0.0):
        if rgb.shape[2] == 3:
            rgb = np.dstack([rgb, np.ones((SIZE, SIZE))])
        solid = rgb[..., 3] > 0.5
        mean = P.to_linear(rgb[..., :3][solid]).mean(0)
        self.layers.append(dict(name=name, metres=[round(float(m), 4) for m in metres], boost=boost,
                                metallic=metallic, mean_linear=[round(float(m), 4) for m in mean]))
        self.albedo.append(rgb)
        self.normals.append(normal)
        self.roughs.append(np.repeat(rough[..., None], 3, axis=2))

    def add_common(self, rng, leathers):
        # Warstwa drobiazgów (włosy, brody, szwy): pasma i włókna, żeby też miała relief.
        strand = P.noise(rng, 1.1, 14.0) * 0.6 + P.noise(rng, 2.4, 30.0) * 0.4
        self.add("M_EnemyCloth", np.repeat((0.9 + 0.09 * strand)[..., None], 3, axis=2).clip(0, 1),
                 P.normal_map(strand, 0.9), np.full((SIZE, SIZE), 0.82), (0.2, 0.2), 1.1)
        # Kute żelazo z biblioteki zbroi (assets/textures/armor, proceduralne).
        maps = [np.asarray(Image.open(os.path.join(ROOT, "assets/textures/armor/metal_wroughtiron_%s.png" % k))
                           .convert("RGB").resize((SIZE, SIZE), Image.LANCZOS)).astype(float) / 255.0
                for k in ("albedo", "normal", "roughness")]
        self.add("M_EnemyMetal", maps[0], maps[1], maps[2][..., 0], (0.3, 0.3), 1.3, 0.65)
        with open(os.path.join(ROOT, "data/materials/leather_palette.json"), encoding="utf-8") as f:
            by_name = {t["material"]: t for t in json.load(f)["tiles"].values()}
        for short in leathers:
            t = by_name["M_Leather_" + short]
            maps = [np.asarray(Image.open(os.path.join(ROOT, t["texture_prefix"] + "_%s.png" % k)).convert("RGB"))
                    .astype(float) / 255.0 for k in ("albedo", "normal", "roughness")]
            self.add("M_Leather_" + short, maps[0], maps[1], maps[2][..., 0], t["metres_per_tile"], 1.9)
        for i, kind in enumerate(P.FABRIC):
            rgb, normal, rough, metres = P.fabric(kind, np.random.default_rng(5200 + i))
            if kind == "Chainmail":  # kolczuga z biblioteki zbroi
                rgb, normal, rough = [np.asarray(Image.open(os.path.join(ROOT, "assets/textures/armor/metal_chainmail_%s.png" % k))
                                                 .convert("RGB").resize((SIZE, SIZE), Image.LANCZOS)).astype(float) / 255.0
                                      for k in ("albedo", "normal", "roughness")]
                rough, metres = rough[..., 0], (0.16, 0.16)
            self.add("M_Fabric_" + kind, rgb, normal, rough, metres, 1.7, 0.55 if kind == "Chainmail" else 0.0)

    def add_person(self, key, seed, out_dir):
        c = faces.CHARACTERS[key]
        rng = np.random.default_rng(seed)
        tile, nrm, rough = P.skin_tile(c["skin"], rng, scars=7 if key == "thug" else 0)
        P.save_png(tile, os.path.join(out_dir, "skin_%s_albedo.png" % key))
        self.add("M_Skin_" + key, tile, nrm, rough, (TILE_M, TILE_M), 1.25)
        rgb, n, r = faces.face_texture(c, rng, tile, TILE_M)
        P.save_png(rgb, os.path.join(out_dir, "face_%s_albedo.png" % key))
        self.add("M_Face_" + key, rgb, n, r, (1, 1), 1.0)

    def add_fringe(self, rng, out_dir):
        f = fringe(rng)
        Image.fromarray((f * 255 + 0.5).astype(np.uint8)).save(os.path.join(out_dir, "fringe_albedo.png"))
        threads = P.noise(rng, 1.4, 24.0)
        self.add("M_Fringe", f, P.normal_map(threads, 1.0), np.full((SIZE, SIZE), 0.95), (0.16, 1.0), 1.7)

    def write(self, array_prefix, material_path, material_name, layers_json, source, skins):
        assert len(self.layers) <= GRID * GRID, "za dużo warstw"
        for name, slices, is_normal in (("albedo", self.albedo, False), ("normal", self.normals, True),
                                        ("roughness", self.roughs, False)):
            save_array(slices, array_prefix + name + ".png", is_normal)
        params = ", ".join("%.4f, %.4f, %.2f, %.2f" % (1 / l["metres"][0], 1 / l["metres"][1], l["metallic"], l["boost"])
                           for l in self.layers)
        params += ", 1, 1, 0, 1" * (GRID * GRID - len(self.layers))
        res = "res://" + os.path.relpath(array_prefix, ROOT)
        open(material_path, "w").write(
            '[gd_resource type="ShaderMaterial" load_steps=5 format=3]\n\n'
            '[ext_resource type="Shader" path="res://shaders/enemy_outfit.gdshader" id="s"]\n'
            + "".join('[ext_resource type="CompressedTexture2DArray" path="%s%s.png" id="%s"]\n' % (res, k, k[0])
                      for k in ("albedo", "normal", "roughness"))
            + '\n[resource]\nresource_name = "%s"\nshader = ExtResource("s")\n' % material_name +
            'shader_parameter/albedo_tex = ExtResource("a")\nshader_parameter/normal_tex = ExtResource("n")\n'
            'shader_parameter/roughness_tex = ExtResource("r")\n'
            'shader_parameter/layers = PackedVector4Array(%s)\n' % params)
        with open(layers_json, "w") as fh:
            json.dump({"source": source, "skin": skins, "layers": self.layers}, fh, indent=1)


def tres(mat, slug, metres):
    res = "res://assets/textures/fabric/%s_" % slug
    text = ('[gd_resource type="StandardMaterial3D" load_steps=4 format=3]\n\n'
            '[ext_resource type="Texture2D" path="%salbedo.png" id="a"]\n'
            '[ext_resource type="Texture2D" path="%snormal.png" id="n"]\n'
            '[ext_resource type="Texture2D" path="%sroughness.png" id="r"]\n' % (res, res, res))
    text += ('\n[resource]\nresource_name = "%s"\nalbedo_texture = ExtResource("a")\nroughness = 1.0\n'
             'roughness_texture = ExtResource("r")\nnormal_enabled = true\nnormal_texture = ExtResource("n")\n'
             'uv1_scale = Vector3(%.4f, %.4f, 1)\ntexture_filter = 5\n' % (mat, 1 / metres[0], 1 / metres[1]))
    open(os.path.join(MAT_DIR, mat + ".tres"), "w").write(text)


def save_array(slices, path, normal=False):
    """Siatka GRID x GRID warstw w jednym PNG, importowana jako Texture2DArray."""
    channels = slices[0].shape[2]
    sheet = np.ones((SIZE * GRID, SIZE * GRID, channels))
    for i, s in enumerate(slices):
        y, x = divmod(i, GRID)
        sheet[y * SIZE:(y + 1) * SIZE, x * SIZE:(x + 1) * SIZE] = s
    tmp = path + ".tmp"
    Image.fromarray((np.clip(sheet, 0, 1) * 255 + 0.5).astype(np.uint8)).save(tmp, format="PNG")
    os.replace(tmp, path)
    if not os.path.exists(path + ".import"):
        open(path + ".import", "w").write(
            '[remap]\n\nimporter="2d_array_texture"\ntype="CompressedTexture2DArray"\n\n[params]\n\n'
            'compress/mode=2\ncompress/high_quality=false\ncompress/lossy_quality=0.7\ncompress/hdr_compression=1\n'
            'compress/channel_pack=0\nmipmaps/generate=true\nmipmaps/limit=-1\nslices/horizontal=%d\nslices/vertical=%d\n'
            % (GRID, GRID))


def main():
    os.makedirs(MAT_DIR, exist_ok=True)
    rng = np.random.default_rng(2312)
    lay = Layers()
    lay.add_common(rng, LEATHERS)
    for kind in P.FABRIC:
        slug = "fabric_" + kind.lower()
        i = [l["name"] for l in lay.layers].index("M_Fabric_" + kind)
        P.save_png(lay.albedo[i][..., :3], os.path.join(HERE, slug + "_albedo.png"))
        P.save_png(lay.normals[i], os.path.join(HERE, slug + "_normal.png"), True)
        P.save_png(lay.roughs[i][..., 0], os.path.join(HERE, slug + "_roughness.png"))
        tres("M_Fabric_" + kind, slug, P.FABRIC[kind][3])
    skins = {}
    for n, kind in enumerate(("bandit", "rogue", "thug")):
        skins[kind] = faces.CHARACTERS[kind]["skin"]
        lay.add_person(kind, 7000 + n, HERE)
    stubbled, nrm, rough = P.skin_tile(skins["thug"], rng, stubble=0.45)
    P.save_png(stubbled, os.path.join(HERE, "skin_stubble_albedo.png"))
    lay.add("M_Skin_stubble", stubbled, nrm, rough, (TILE_M, TILE_M), 1.25)
    lay.add_fringe(rng, HERE)
    lay.write(os.path.join(HERE, "outfit_array_"), os.path.join(ROOT, "materials/characters/M_EnemyOutfit.tres"),
              "M_EnemyOutfit", os.path.join(ROOT, "data/materials/enemy_layers.json"),
              "procedural (assets/textures/proc)", skins)
    print("warstwy:", len(lay.layers), "skóra:", skins)


if __name__ == "__main__":
    main()
