#!/usr/bin/env python3
"""Biblioteka skór malowana proceduralnie (assets/textures/proc/proctex.py). Atlas użytkownika jest tylko
inspiracją (paleta, motywy): żadne jego piksele nie trafiają do tekstur.

Uruchomienie:  nice -n 15 python3 assets/textures/leather/build_leather_library.py
Wynik: assets/textures/leather/*.png (+ .import), materials/leather/**.tres, data/materials/leather_palette.json.
Potem: godot --headless --path . --import
"""
import json
import os
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "proc"))
import proctex as P  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
TEX_DIR = os.path.join(ROOT, "assets/textures/leather")
MAT_DIR = os.path.join(ROOT, "materials/leather")
PALETTE = os.path.join(ROOT, "data/materials/leather_palette.json")


def write_materials(mat, slug, metres, mean_linear):
    res = "res://assets/textures/leather/%s_" % slug
    mx, my = metres
    ext = ('[ext_resource type="Texture2D" path="%salbedo.png" id="a"]\n'
           '[ext_resource type="Texture2D" path="%snormal.png" id="n"]\n'
           '[ext_resource type="Texture2D" path="%sroughness.png" id="r"]\n') % (res, res, res)
    # Do modeli z UV w metrach (1 UV = 1 m).
    open(os.path.join(MAT_DIR, mat + ".tres"), "w").write(
        '[gd_resource type="StandardMaterial3D" load_steps=4 format=3]\n\n' + ext +
        '\n[resource]\nresource_name = "%s"\nalbedo_texture = ExtResource("a")\nroughness = 1.0\n'
        'roughness_texture = ExtResource("r")\nnormal_enabled = true\nnormal_texture = ExtResource("n")\n'
        'uv1_scale = Vector3(%.4f, %.4f, 1)\ntexture_filter = 5\n' % (mat, 1.0 / mx, 1.0 / my))
    # Do siatek skórowanych (rzut w pozycji spoczynkowej) i jako wariant z brudem.
    for folder, suffix, grime in (("character", "_Char", 0.0), ("worn", "_Worn", 1.0)):
        open(os.path.join(MAT_DIR, folder, mat + suffix + ".tres"), "w").write(
            '[gd_resource type="ShaderMaterial" load_steps=5 format=3]\n\n'
            '[ext_resource type="Shader" path="res://shaders/leather_character.gdshader" id="s"]\n' + ext +
            '\n[resource]\nresource_name = "%s"\nshader = ExtResource("s")\n'
            'shader_parameter/albedo_tex = ExtResource("a")\nshader_parameter/normal_tex = ExtResource("n")\n'
            'shader_parameter/roughness_tex = ExtResource("r")\nshader_parameter/metres_per_tile = Vector2(%.3f, %.3f)\n'
            'shader_parameter/tex_mean = Vector3(%.4f, %.4f, %.4f)\nshader_parameter/grime_amount = %.2f\n'
            % ((mat, mx, my) + tuple(mean_linear) + (grime,)))


def quantize(rgb):
    img = Image.fromarray((rgb * 255).astype(np.uint8)).quantize(8, method=Image.Quantize.MEDIANCUT)
    pal = np.array(img.getpalette()[:24]).reshape(-1, 3)
    order = [i for _, i in sorted(img.getcolors(), reverse=True)]
    return ["#%02x%02x%02x" % tuple(pal[i]) for i in order]


def main():
    for d in (TEX_DIR, MAT_DIR, os.path.join(MAT_DIR, "worn"), os.path.join(MAT_DIR, "character")):
        os.makedirs(d, exist_ok=True)
    with open(PALETTE, encoding="utf-8") as f:
        info = json.load(f)  # nazwy, rozmiary kafli i prostokąty odniesienia palety zostają
    for i, key in enumerate(sorted(info["tiles"])):
        tile = info["tiles"][key]
        kind = tile["material"].split("_")[-1]
        rgb, normal, rough = P.leather(kind, np.random.default_rng(4100 + i))
        slug = tile["material"][2:].lower()
        P.save_png(rgb, os.path.join(TEX_DIR, slug + "_albedo.png"))
        P.save_png(normal, os.path.join(TEX_DIR, slug + "_normal.png"), True)
        P.save_png(rough, os.path.join(TEX_DIR, slug + "_roughness.png"))
        write_materials(tile["material"], slug, tile["metres_per_tile"], P.to_linear(rgb).reshape(-1, 3).mean(0))
        tile["colors"] = quantize(rgb)
        tile.pop("source_crop_px", None)
        print(key, tile["material"])
    info["note"] = "Tekstury rysowane proceduralnie; source i tile_rect_px to tylko odniesienie palety."
    with open(PALETTE, "w", encoding="utf-8") as f:
        json.dump(info, f, indent=1, ensure_ascii=False)


if __name__ == "__main__":
    main()
