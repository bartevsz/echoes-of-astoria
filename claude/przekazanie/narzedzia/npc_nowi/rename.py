import json, re
MAP = {"bronisz": "torsten", "lutobor": "hyn", "przemko": "vit", "dobrochna": "astrid", "racibor": "hajib",
       "swietoslawa": "sigrid", "mscigniew": "knut", "kuba": "matr", "warcislaw": "radek_smolarz", "halina": "biela",
       "maciej": "sven", "jasiek": "leif", "anzelm": "vojt", "ambrozy": "haldor", "tymek": "einar", "klara": "prokop",
       "florian": "ulf"}
def rename(s):
    for a, b in MAP.items():
        s = s.replace('"%s"' % a, '"%s"' % b).replace("def build_%s(" % a, "def build_%s(" % b).replace("build_%s," % a, "build_%s," % b).replace("build_%s}" % a, "build_%s}" % b)
        s = s.replace("\n    %s=dict(" % a, "\n    %s=dict(" % b)
    return s

p = 'assets/textures/npc/build_npc_folk_library.py'
s = open(p).read()
s = rename(s)
s = s.replace('''    "prokop": dict(skin="#b69280", age=0.25, female=True, hair="#2e1c12", iris="#5a4a38", frown=0.45, tired=0.55,
                  lip="#8e564e", gaunt=0.35, dirt=0.05, brow=0.0046, mouth_w=0.021),''',
'''    "prokop": dict(skin="#b89682", age=0.4, hair="#3a2c22", iris="#4a5260", frown=0.55, tired=0.85, stubble=0.2,
                   gaunt=0.9, dirt=0.05, brow=0.0050, mouth_w=0.020, droop=0.0014),''')
s = s.replace('''                    brow=0.0058, dirt=0.3, open=0.9),
}''', '''                    brow=0.0058, dirt=0.3, open=0.9),
    "alstr": dict(skin="#b28670", age=0.6, hair="#6c6258", iris="#515a50", frown=0.6, open=0.86, droop=0.0020,
                  brow=0.0058, mouth_w=0.024, gaunt=0.25, tired=0.5, dirt=0.08),
}''')
s = s.replace('"alstr": dict', '"alstr": dict')
# warstwy: bez nieużywanych, z godłami i polem herbowym
s = s.replace('LEATHERS = ["Worn", "Patched", "DarkOiled", "Suede", "Woven", "Cracked"]',
              'LEATHERS = ["Worn", "Patched", "DarkOiled", "Suede", "Woven"]\nUNUSED = ("M_Fabric_FrayedWraps", "M_Fabric_TatteredRags")')
s = s.replace("import faces  # noqa: E402\n", "import faces  # noqa: E402\nimport heraldry  # noqa: E402\n")
s = s.replace('''    skins = {}
    for n, key''', '''    for i in reversed([i for i, l in enumerate(lay.layers) if l["name"] in UNUSED]):
        for part in (lay.layers, lay.albedo, lay.normals, lay.roughs):
            del part[i]
    add_heraldry(lay, rng)
    skins = {}
    for n, key''')
s = s.replace('''def main():''', '''def add_heraldry(lay, rng):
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


def main():''')
open(p, 'w').write(s)

p = 'assets/blender/generate_npc_folk.py'
s = open(p).read()
s = rename(s)
s = s.replace('KNIGHTS = ("bronisz", "lutobor", "przemko")', 'KNIGHTS = ("torsten", "hyn", "vit")')
s = s.replace('("racibor", "swietoslawa")', '("hajib", "sigrid")')
for a, b in (("radek_smolarz", "build_radek_smolarz"),):
    pass
s = s.replace('start("klara", 216)', 'start("prokop", 216)')
s = s.replace('"leather@Cracked"', '"leather@Patched"').replace('"leather_mid@Cracked"', '"leather_mid@Patched"')
open(p, 'w').write(s)

p = 'data/npc_villagers.json'
d = json.load(open(p))
names = {"torsten": "Torsten", "hyn": "Hyn", "vit": "Vít", "astrid": "Astrid", "hajib": "Hajib", "sigrid": "Sigrid",
         "knut": "Knut", "matr": "Matr", "radek_smolarz": "Radek", "biela": "Biela", "sven": "Sven", "leif": "Leif",
         "vojt": "Vojt", "haldor": "Haldor", "einar": "Einar", "prokop": "Prokop", "ulf": "Ulf"}
heraldry = {"torsten": "martialis", "hyn": "martialis", "vit": "radialis", "alstr": "radialis", "hajib": "ascendens",
            "sigrid": "ascendens", "vojt": "dimidiatio", "haldor": "curvata"}
folk = {}
for old, cfg in d["folk"].items():
    new = MAP.get(old, old)
    cfg["name"] = names[new]
    cfg["model"] = "res://assets/models/npc/folk/%s.glb" % new
    folk[new] = cfg
    if new == "vit":
        folk["alstr"] = {"name": "Alstr", "role": "kasztelan", "group": "zamek", "height": 0.99,
                         "model": "res://assets/models/npc/folk/alstr.glb",
                         "variants": [{"parts": ["ledger"]}, {"parts": ["cloak"], "tint": {"cloth": "#c8c0d8"}}]}
folk["astrid"]["role"] = "służąca"
folk["prokop"].update(role="skryba (świecki)")
folk["radek_smolarz"]["role"] = "smolarz"
folk["prokop"]["variants"] = [{"parts": ["book"]}, {"parts": ["scroll"], "tint": {"cloak": "#d8c0c0", "cloth": "#d8d0c4"}}]
for k, v in heraldry.items():
    folk[k]["heraldry"] = v
d["folk"] = folk
d["folk_note"] = ("Nowe postacie (25.12): imiona wg claude/npc-imiona-i-herb.md. TODO(blocker: B278): Radek dubluje "
                  "imię mieszkańca. heraldry: odmiana godła Ala Solus, przypisanie robocze TODO(blocker: B280).")
d["heraldry_fields"] = {"dimidiatio": ["#86887f", "#d6ceba"], "ascendens": ["#4a3826", "#4a3826"],
                        "aquilinus": ["#26345a", "#26345a"], "radialis": ["#8e2c22", "#8e2c22"],
                        "martialis": ["#2c2927", "#2c2927"], "curvata": ["#566e4c", "#566e4c"]}
open(p, 'w').write(json.dumps(d, ensure_ascii=False, indent=1) + "\n")
