"""Dziewięcioro mieszkańców wg assets/concepts/npc_twarze.png (siatka 3x3).

Te same narzędzia, szkielet, wagi i potok materiałów co przeciwnicy (generate_enemy_archetypes.py): siatki
skinowane do kości character_rig_clips.glb, sloty M_* sklejane w grze w jedną powierzchnię (NpcAppearance,
materials/npc/M_NpcOutfit.tres). Twarze i skóry: assets/textures/npc/build_npc_library.py (najpierw on).

Uruchomienie:  nice -n 15 blender -b --factory-startup --python assets/blender/generate_npc_villagers.py
Zapisuje wyłącznie assets/models/npc/<id>.glb ("Body" + dodatki "Acc_*"; warianty w data/npc_villagers.json).
"""
import json
import math
import os
import sys

from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
import generate_enemy_archetypes as g  # noqa: E402
import human_base as hb  # noqa: E402

PRESET = {"bogumil": "heavy", "radek": "average", "milosz": "lean", "dobromir": "massive", "jagna": "female_elderly",
          "wojtek": "average", "zygfryd": "elderly", "sulimir": "lean", "jarek": "average"}
_current = hb.PRESETS["average"]


def use(name: str) -> "hb.Preset":
    global _current
    _current = hb.PRESETS[PRESET[name]]
    return _current

with open(os.path.join(g.ROOT, "data/materials/npc_layers.json"), encoding="utf-8") as _f:
    _npc = json.load(_f)
g.LAYERS = {t["name"]: t for t in _npc["layers"]}
g.SKINS = _npc["skin"]
g.OUT_DIR = os.path.join(g.ROOT, "assets/models/npc")

# Barwy mieszkańców (osobne nazwy, żeby nie ruszać palety przeciwników): kolor i tkanina.
CLOTHES = {
    "navy": ("#2f3a52", "WoolCloak"), "russet": ("#6e3b28", "TunicLinen"), "ochre": ("#a5793a", "TunicLinen"),
    "cream": ("#b4a380", "TunicLinen"), "moss": ("#4f5a34", "WoolCloak"), "plum": ("#4a3640", "DarkCowl"),
    "plum_dark": ("#35262f", "DarkCowl"), "slate": ("#474b50", "WoolCloak"), "umber": ("#4e3a2a", "WoolCloak"),
    "sack": ("#8d7c5c", "Burlap"), "mail": ("#8c8a86", "Chainmail"),
}
for _name, (_hex, _fabric) in CLOTHES.items():
    g.PAL[_name] = _hex
    g.FABRICS[_name] = _fabric
g.FABRIC_COLOURS = g.FABRIC_COLOURS + tuple(CLOTHES)
g.PAL.update({"hair_grey": "#7d766d", "hair_white": "#a8a298", "hair_brown": "#4a3323", "hair_dark": "#1f1712",
              "hair_blond": "#7a5a38", "gold": "#b08a3c"})

ARM = g.ARM
W_HEAD = g.W_HEAD


# --- części wspólne -------------------------------------------------------------------------------

def head(m, hair: str, bald=True):
    g.PAL["hair"] = g.PAL.get(hair, g.PAL["hair_dark"])
    return hb.head(m, _current, "skin", hair=None if bald else "hair")


def beard(m, t, col: str, length=0.05, moustache=True, chin_z=1.606, spread=98.0):
    """Broda: powłoka żuchwy, zwężona pod brodą; usta zostają odsłonięte. spread = połowa kąta [stopnie]: 98 to
    od ucha do ucha; pod czepcem mniej niż jego otwór na twarz, a brzeg schodzi na skórę, żeby nie przebijał kolczugi."""
    rings = []
    a1 = math.radians(spread)
    n = 17
    for i, (z_front, z_side, grow, drop) in enumerate(((chin_z, 1.668, 0.004, 0.0), (chin_z - 0.012, 1.645, 0.014, 0.0),
                                                       (1.578, 1.625, 0.016, 0.35), (1.566, 1.612, 0.008, 1.0))):
        ring = []
        for j in range(n):
            a = -a1 + 2 * a1 * j / (n - 1)
            f = max(0.0, math.cos(a))
            edge = 1.0 if spread > 90.0 else min(1.0, 2.5 * (1.0 - abs(a) / a1))  # 0 na brzegu pod czepcem
            z = z_side + (z_front - z_side) * f ** 1.5
            rx, ry, cy = g.interp(t, max(z, 1.598))
            rx, ry = rx + 0.006 * edge, ry + 0.008 * edge
            p = Vector(((rx + grow * edge) * math.sin(a), cy - (ry + grow * edge) * math.cos(a), z - length * drop * f ** 6))
            if i >= 2:
                p.x *= 1.0 - 0.25 * drop * f
                p.y -= 0.006 * drop * f
            ring.append(p)
        rings.append(ring)
    m.loft(rings, W_HEAD, col, g.HEADGEAR, closed=False)
    tip = [rings[-1][j] for j in (n // 2 - 2, n // 2, n // 2 + 2)]
    m.cone(tip[1] + Vector((0, 0.008, 0.008)), tip[1] + Vector((0, -0.002, -length * 0.5)), 0.022, W_HEAD, col,
           g.HEADGEAR, g.CLOTH, 6)
    if moustache:
        def front(x, z):
            rx, ry, cy = g.interp(t, z)
            return Vector((x, cy - ry * math.sqrt(max(0.0, 1.0 - (x / rx) ** 2)) - 0.008, z))
        for s in (1.0, -1.0):
            m.strap([front(0.002 * s, 1.643), front(0.024 * s, 1.637), front(0.040 * s, 1.618), front(0.047 * s, 1.598)],
                    0.014, 0.012, lambda p: Vector((0, -1, 0)), W_HEAD, col, g.HEADGEAR, sub=2)


def short_hair(m, t, col: str, z_low=1.66, grow=0.009, fringe_z=1.765):
    """Włosy jako czapa na czaszce: czubek i tył, boki do z_low."""
    rings = []
    for z, a0 in ((z_low, 100), ((z_low + 1.74) / 2, 88), (1.74, 72), (fringe_z, 40)):
        rx, ry, cy = g.interp(t, z)
        rings.append(g.ring_z(z, rx + grow, ry + grow, cy, 20, a0=math.radians(a0), a1=math.radians(360 - a0)))
    m.loft(rings, W_HEAD, col, g.HEADGEAR, closed=False)
    top = []
    for z, gr in ((fringe_z, grow), (1.80, grow + 0.004), (1.826, grow), (1.84, 0.0)):
        rx, ry, cy = g.interp(t, min(z, 1.822))
        top.append(g.ring_z(z, rx + gr, ry + gr, cy + 0.003, 20))
    m.loft(top, W_HEAD, col, g.HEADGEAR, cap1=True)


def swept(m, t, col: str, spread=0.062, lift=0.008):
    """Pasma zaczesane z czoła do tyłu: czytelne włosy zamiast gładkiej czapy."""
    for i in range(7):
        k = (i - 3) / 3.0
        pts = []
        for z, a in ((1.772, 0.0), (1.806, 0.0), (1.826, 0.0), (1.806, 1.0), (1.765, 1.0)):
            rx, ry, cy = g.interp(t, min(z, 1.822))
            side = -ry if a == 0.0 else ry
            f = 0.92 if z < 1.79 else (0.62 if z < 1.82 else 0.15)
            x = k * spread * (1.0 if z < 1.82 else 0.85)
            pts.append(Vector((x, cy + side * f, z + lift + 0.006 * (i % 2) - abs(k) * 0.012)))
        m.strap(pts, 0.019, 0.012, lambda p: Vector((p.x, p.y, (p.z - 1.74) * 2.0)).normalized(), W_HEAD, col,
                g.HEADGEAR, sub=2)


def strands(m, col: str, length_z=1.40):
    """Długie włosy: pasma od skroni na pierś (stara kobieta)."""
    for s in (1.0, -1.0):
        for dx, dy, zl, w in ((0.066, -0.084, length_z, 0.013), (0.076, -0.064, length_z + 0.06, 0.015),
                              (0.054, -0.090, length_z + 0.13, 0.008), (0.072, -0.078, length_z + 0.20, 0.010),
                              (0.082, -0.044, length_z + 0.10, 0.014)):
            pts = [Vector((s * dx * 0.72, dy, 1.765)), Vector((s * (dx + 0.010), dy - 0.006, 1.68)),
                   Vector((s * dx, dy - 0.004, 1.58)), Vector((s * (dx + 0.018), -0.145, 1.50)),
                   Vector((s * (dx + 0.006), -0.158, zl))]
            m.strap(pts, w, 0.008, lambda p: Vector((0, -1, 0)), lambda p: _hair_weights(p), col, g.HEADGEAR, sub=3)


def _hair_weights(p) -> dict:
    k = g.smooth01((p.z - 1.50) / 0.12)
    return g.mix_weights(g.w_torso(Vector((p.x, p.y, min(p.z, 1.50)))), {"DEF-head": 1.0}, k)


def tunic(m, col: str, table=None, chest=None, skirt_to=0.72, flare=0.045, sleeves=None, arm_scale=0.006,
          hem=None, split=0.0, sides=24):
    """Koszula/suknia: tułów, rękawy i poła od pasa w dół."""
    grow = 0.010 if table is None else table
    table = hb.torso_table(_current, grow)
    hb.torso(m, _current, chest or col, grow=grow, sides=sides + 8, steps=22)
    g.add_skirt(m, table, 1.03, skirt_to, col, grow=0.012, flare=flare, ragged=0.012, split_front=split, hem=hem)
    hb.arms(m, _current, sleeves or col, grow=arm_scale + 0.003, wrinkle=0.18, sides=16)
    return table


def trousers_boots(m, bones, trousers: str, boots="leather_dark", top=0.40, cuff=None):
    hb.legs(m, _current, trousers, grow=0.006, wrinkle=0.18, sides=16)
    hb.boots(m, _current, boots, top=top, cuff=cuff)


def hands(m, bones):
    hb.hands(m, bones, _current, thumb_r=0.0158, thumb_tip=0.62, web=True)


def collar(m, col: str, z=1.515, r=0.082, height=0.05, mat=g.CLOTH, open_front=0.0):
    rings = [g.ring_z(z + dz, r + dr, (r + dr) * 0.96, 0.008, 22, a0=math.radians(open_front),
                      a1=math.radians(360 - open_front))
             for dz, dr in ((-height * 0.5, 0.040), (0.0, 0.012), (height * 0.6, 0.004), (height * 0.75, -0.004))]
    m.loft(rings, g.w_torso, col, g.DRAPE, mat, closed=open_front <= 0.0)


def rope_belt(m, table, col="sack", z=1.02):
    g.add_band_torso(m, table, z, 0.028, col, 0.026, wfn=g.w_skirt)
    p = g.surf(table, z, math.radians(14), 0.032)
    for dx in (-0.012, 0.014):
        m.strap([p, p + Vector((dx, -0.014, -0.10)), p + Vector((dx * 1.6, -0.022, -0.24))], 0.016, 0.014,
                lambda q: Vector((0, -1, 0)), g.w_skirt, col, sub=3)


def chain_links(m, pts, wfn, col="iron"):
    m.strap(pts, 0.008, 0.008, lambda p: Vector((0, -1, 0)), wfn, col, mat=g.METAL, sub=2)


def pauldron(m, s: int, col="steel", trim="gold", size=1.06):
    """Stalowy naramiennik rycerza: trzy płaty ze złotą lamówką i nitami."""
    name = "L" if s > 0 else "R"
    wfn = lambda p, n=name: g.w_arm(p, n)
    for i in range(3):
        x0 = 0.150 + i * 0.052
        r = (0.110 - i * 0.010) * size
        rings = []
        for x, k in ((x0, 0.90), (x0 + 0.016, 1.04), (x0 + 0.052, 1.02), (x0 + 0.068, 0.96)):
            rings.append([Vector((s * x, 0.055 + math.cos(a) * r * k, 1.447 + math.sin(a) * r * k))
                          for a in (math.radians(-15 + 210 * j / 8) for j in range(9))])
        m.loft(rings[:3], wfn, col, g.GEAR, g.METAL, closed=False)
        m.loft(rings[2:], wfn, trim, g.GEAR, g.METAL, closed=False)
        for a in (40.0, 90.0, 140.0):
            nrm = Vector((0.0, math.cos(math.radians(a)), math.sin(math.radians(a))))
            m.stud(Vector((s * (x0 + 0.030), 0.055, 1.447)) + nrm * r, nrm, 0.010, wfn, trim)


def hood(m, t, col: str, inner: str, up=True):
    g.add_hood(m, t, col, inner, up)


def robe(m, bones, col: str, chest=None, hem=None, sleeves=None, belt="sack"):
    """Długa szata do kostek: nogi tylko od kolan w dół pod połą."""
    table = hb.torso_table(_current, 0.014)
    hb.torso(m, _current, chest or col, grow=0.014, sides=32, steps=22)
    g.add_skirt(m, table, 1.03, 0.16, col, grow=0.014, flare=0.085, ragged=0.012, hem=hem)
    hb.arms(m, _current, sleeves or col, grow=0.013, wrinkle=0.2, sides=16, sleeve_flare=0.016)
    hands(m, bones)
    hb.legs(m, _current, col, wrinkle=0.1)
    hb.boots(m, _current, "leather_dark", top=0.24)
    if belt:
        rope_belt(m, table, belt)
    return table


# --- postacie ----------------------------------------------------------------------------------------

def build_bogumil(bones):
    """1: siwy weteran-rycerz, stalowe naramienniki ze złotem."""
    p = use("bogumil")
    parts = g.Parts(101, "bogumil")
    m = parts.meshes["Body"]
    t = head(m, "hair_grey", bald=False)
    short_hair(m, t, "hair_grey", 1.66, 0.010, 1.772)
    swept(m, t, "hair_white")
    beard(m, t, "hair_grey", 0.055)
    table = hb.torso_table(p, 0.020)
    hb.torso(m, p, "mail", grow=0.020, sides=34, steps=22)
    g.add_skirt(m, table, 1.02, 0.66, "mail", grow=0.012, flare=0.035, ragged=0.006)
    hb.arms(m, p, "mail", grow=0.010, wrinkle=0.08, sides=16)
    hands(m, bones)
    trousers_boots(m, bones, "slate", "leather_dark@Worn", top=0.44)
    # Napierśnik ze złotym brzegiem i tabard.
    plate = [g.ring_z(z, rx + gr, ry + gr, cy, 26, power=0.85) for z, gr, (rx, ry, cy) in
             ((z, gr, g.interp(table, z)) for z, gr in ((1.17, 0.006), (1.20, 0.016), (1.30, 0.022), (1.40, 0.018),
                                                        (1.47, 0.012), (1.50, 0.002)))]
    m.loft(plate, g.w_torso, "steel", g.GEAR, g.METAL)
    g.add_band_torso(m, table, 1.182, 0.022, "gold", 0.022, mat=g.METAL)
    nf = g.surf_normal(table)
    m.strap([g.surf(table, z, 0.0, 0.028) for z in (1.48, 1.40, 1.30, 1.21)], 0.014, 0.010, nf, g.w_torso, "gold",
            mat=g.METAL, sub=2)
    for a0, a1 in ((-34, 34), (146, 214)):
        rings = []
        for z, gr in ((1.02, 0.038), (0.90, 0.052), (0.76, 0.062), (0.60, 0.070)):
            rx, ry, cy = g.interp(table, max(z, 0.95))
            rings.append(g.ring_z(z, rx + gr, ry + gr, cy, 8, a0=math.radians(a0), a1=math.radians(a1)))
        m.loft(rings, g.w_skirt, lambda c: "gold" if c.z < 0.66 else "navy", closed=False)
    g.add_belt(m, table, 1.02, 0.06, "leather_dark@Woven", "gold", 0.044)
    gorget = [g.ring_z(z, rx, ry, cy, 24, power=0.95) for z, rx, ry, cy in
              ((1.545, 0.084, 0.082, 0.010), (1.553, 0.100, 0.098, 0.010), (1.525, 0.136, 0.130, 0.014),
               (1.495, 0.178, 0.156, 0.016), (1.488, 0.172, 0.150, 0.016))]
    m.loft(gorget[:2], g.w_torso, "gold", g.DRAPE, g.METAL)
    m.loft(gorget[1:], g.w_torso, "steel", g.DRAPE, g.METAL)
    for s in (1, -1):
        pauldron(m, s)
    g.add_bracers(m, "steel", 0.53, 0.722, 0.060, 0.042, "leather_dark", g.METAL)
    a = parts.acc("cloak")
    g.add_cloak(a, "navy", 0.50, 0.20, 0.32, 0.04)
    return parts


def build_radek(bones):
    """2: jednooki, brązowy beret, chusta."""
    p = use("radek")
    parts = g.Parts(102, "radek")
    m = parts.meshes["Body"]
    t = head(m, "hair_dark", bald=False)
    m.use("Worn")
    table = tunic(m, "umber", skirt_to=0.80, sleeves="sack")
    m.use("Patched")
    vest = hb.torso_table(p, 0.020)
    hb.torso(m, p, lambda c: "cream" if abs(c.x) < 0.058 and c.y < 0.0 else "leather_dark", grow=0.020, z0=1.00, sides=34)
    g.add_bracers(m, "leather", 0.55, 0.72, 0.048, 0.037)
    hands(m, bones)
    trousers_boots(m, bones, "olive_dark", "leather@Cracked", top=0.42, cuff="leather_dark@Worn")
    g.add_belt(m, vest, 1.02, 0.055, "leather_dark@Woven", "bronze", 0.020)
    # Chusta na szyi ze szpicem na piersi i węzłem z boku.
    g.add_capelet(m, "sack", z_bottom=1.44, width=0.72, neck=0.072, ragged=0.012, seed=3)
    m.blob((-0.10, -0.01, 1.535), (0.035, 0.035, 0.03), g.W_HEAD if False else g.w_torso, "sack", g.DRAPE)
    m.strap([(-0.105, -0.01, 1.535), (-0.15, 0.00, 1.50)], 0.028, 0.006, lambda p: Vector((0, -1, 0)), g.w_torso, "sack",
            g.DRAPE, sub=2)
    # Beret: płaska, przekrzywiona czapa z otokiem.
    rings = []
    for z, rx, ry, dx in ((1.752, 0.086, 0.106, 0.0), (1.768, 0.090, 0.110, 0.0), (1.790, 0.122, 0.132, 0.014),
                          (1.820, 0.128, 0.134, 0.026), (1.848, 0.090, 0.100, 0.028), (1.858, 0.030, 0.034, 0.022)):
        ring = g.ring_z(z, rx, ry, 0.002, 18, cx=dx)
        for p in ring:
            p.z -= p.x * 0.16 if z > 1.77 else 0.0
        rings.append(ring)
    m.loft(rings[:2], W_HEAD, "sack", g.HEADGEAR)
    m.loft(rings[1:], W_HEAD, "leather@Suede", g.HEADGEAR, cap1=True)
    short_hair(m, t, "hair_dark", 1.65, 0.006, 1.758)
    a = parts.acc("pouches", "Patched")
    g.add_pouch(a, vest, 55.0, 0.95)
    g.add_knife(a, g.surf(vest, 0.99, math.radians(-50), 0.05), Vector((-0.1, -0.05, -1.0)), g.w_skirt, 0.2)
    return parts


def build_milosz(bones):
    """3: młody w kapturze i ciemnej pelerynie."""
    use("milosz")
    parts = g.Parts(103, "milosz")
    m = parts.meshes["Body"]
    t = head(m, "hair_dark", bald=False)
    short_hair(m, t, "hair_dark", 1.66, 0.006, 1.762)
    m.use("DarkOiled")
    table = tunic(m, "slate", skirt_to=0.72, split=0.2)
    g.add_bracers(m, "leather_dark", 0.52, 0.72, 0.050, 0.037)
    hands(m, bones)
    trousers_boots(m, bones, "soot", "leather_dark", top=0.44)
    g.add_belt(m, table, 1.02, 0.05, "leather_dark@Woven", "iron", 0.018)
    hood(m, t, "umber", "soot")
    g.add_capelet(m, "umber", z_bottom=1.38, width=1.0, neck=0.088, ragged=0.02, seed=7)
    collar(m, "sack", 1.522, 0.074, 0.04)
    a = parts.acc("cloak")
    g.add_cloak(a, "umber", 0.42, 0.21, 0.33, 0.05)
    a = parts.acc("pouches", "Patched")
    g.add_pouch(a, table, -55.0, 0.95, (0.08, 0.05, 0.09), "leather_mid")
    return parts


def build_dobromir(bones):
    """4: łysy, ciężki, skórzana obroża. Robotnik klasztorny (piwowar), nie zbir: ochrowa koszula z długim
    rękawem, jasny fartuch, bez broni i żelaza."""
    p = use("dobromir")
    parts = g.Parts(104, "dobromir")
    m = parts.meshes["Body"]
    t = head(m, "hair_dark", bald=True)
    brig = hb.torso_table(p, 0.012)
    hb.torso(m, p, "ochre", grow=0.012, sides=36, steps=22)
    g.add_skirt(m, brig, 1.02, 0.74, "ochre", grow=0.012, flare=0.030, ragged=0.01)
    hb.arms(m, p, "ochre", grow=0.007, wrinkle=0.16, sides=16)
    hands(m, bones)
    hb.legs(m, p, "umber", grow=0.006, wrinkle=0.16, sides=16)
    hb.boots(m, p, "leather_mid@Worn", top=0.34, cuff="leather_dark@Worn")
    # Wysoka skórzana obroża z klamrą (jak na koncepcie).
    m.use("Worn")
    collar(m, "leather", 1.522, 0.108, 0.062)
    m.buckle((0.035, -0.128, 1.518), (0.28, -1.0, 0.3), 0.036, 0.034, g.w_torso, "iron")
    g.add_belt(m, brig, 1.025, 0.07, "leather_dark@Woven", "bronze", 0.030)
    a = parts.acc("apron")
    rings = []
    for z, gr, half in ((1.34, 0.012, 34), (1.18, 0.018, 40), (1.02, 0.050, 62), (0.86, 0.062, 66), (0.66, 0.070, 60)):
        rx, ry, cy = g.interp(brig, max(z, 0.95))
        rings.append(g.ring_z(z, rx + gr, ry + gr, cy, 12, power=0.85, a0=math.radians(-half), a1=math.radians(half)))
    a.loft(rings, lambda p: g.w_skirt(p) if p.z < 1.05 else g.w_torso(p), "cream", g.DRAPE, closed=False)
    for s in (1.0, -1.0):
        a.strap([g.surf(brig, 1.34, math.radians(30) * s, 0.016), g.surf(brig, 1.46, math.radians(52) * s, 0.016),
                 g.surf(brig, 1.49, math.radians(110) * s, 0.014)], 0.024, 0.008, g.surf_normal(brig), g.w_torso,
                "leather_dark@Woven", sub=3)
    a = parts.acc("pouches", "Suede")
    g.add_pouch(a, brig, 95.0, 0.95, (0.10, 0.06, 0.11), "leather_mid", 0.070)
    return parts


def build_jagna(bones):
    """5: stara kobieta w kapturze, długie siwe włosy."""
    use("jagna")
    parts = g.Parts(105, "jagna")
    m = parts.meshes["Body"]
    t = head(m, "hair_white", bald=False)
    m.use("Worn")
    robe(m, bones, "plum", hem="plum_dark", belt="sack")
    hood(m, t, "plum", "plum_dark")
    strands(m, "hair_white", 1.34)
    a = parts.acc("shawl")
    g.add_capelet(a, "plum_dark", z_bottom=1.33, width=1.02, neck=0.092, ragged=0.03, seed=9)
    a = parts.acc("beads", "Worn")
    pts = [Vector((0.075 * math.sin(k), -0.115 - 0.055 * math.cos(k) ** 2, 1.34 + 0.13 * (1 - math.cos(k))))
           for k in (math.radians(-80 + 160 * i / 16) for i in range(17))]
    for p in pts:
        a.blob(p + Vector((0, -0.028, 0)), (0.014, 0.014, 0.014), g.w_torso, "wood", g.GEAR, sides=5)
    c = pts[8] + Vector((0, -0.032, -0.02))
    a.strap([c, c + Vector((0, 0, -0.06))], 0.012, 0.01, lambda p: Vector((0, -1, 0)), g.w_torso, "wood", sub=1)
    a.strap([c + Vector((-0.022, 0, -0.018)), c + Vector((0.022, 0, -0.018))], 0.011, 0.01,
            lambda p: Vector((0, -1, 0)), g.w_torso, "wood", sub=1)
    return parts


def build_wojtek(bones):
    """6: chłop w łatanej czapce, broda, lniana koszula."""
    p = use("wojtek")
    parts = g.Parts(106, "wojtek")
    m = parts.meshes["Body"]
    t = head(m, "hair_blond", bald=False)
    short_hair(m, t, "hair_blond", 1.632, 0.012, 1.756)
    beard(m, t, "hair_blond", 0.05)
    table = tunic(m, "cream", skirt_to=0.74, flare=0.05, split=0.08)
    g.add_elbow_patches(m, [(x, r + 0.006) for x, r in ARM], "sack")
    m.strap([g.surf(table, z, 0.0, 0.006) for z in (1.51, 1.42, 1.34)], 0.024, 0.004, g.surf_normal(table), g.w_torso,
            "skin", sub=2)
    hands(m, bones)
    trousers_boots(m, bones, "umber", "leather@Patched", top=0.34)
    rope_belt(m, table, "sack")
    # Miękka czapka z łatą, czubek opada na lewo.
    rings = []
    for z, rx, ry, dx, dy in ((1.752, 0.089, 0.108, 0.0, 0.0), (1.790, 0.091, 0.108, 0.004, 0.004),
                              (1.830, 0.078, 0.090, 0.016, 0.014), (1.860, 0.050, 0.056, 0.040, 0.030),
                              (1.868, 0.020, 0.022, 0.068, 0.046)):
        rings.append(g.ring_z(z, rx, ry, 0.002 + dy, 18, cx=dx))
    m.loft(rings, W_HEAD, "sack", g.HEADGEAR, cap1=True)
    patch = [g.ring_z(z, rx, ry, cy, 5, cx=dx, a0=math.radians(20), a1=math.radians(70))
             for z, rx, ry, dx, cy in ((1.768, 0.095, 0.113, 0.001, 0.002), (1.815, 0.090, 0.104, 0.012, 0.010))]
    m.loft(patch, W_HEAD, "umber", g.HEADGEAR, closed=False)
    m.stitches([patch[0][0], patch[0][2], patch[0][4]], lambda p: Vector((p.x, p.y, 0.0)).normalized(), W_HEAD,
               part=g.HEADGEAR)
    a = parts.acc("vest", "Patched")
    hb.torso(a, p, lambda c: "leather_mid" if abs(c.x) > 0.055 or c.y > 0 else "cream", grow=0.022, z0=1.04, sides=34)
    a = parts.acc("pouches", "Patched")
    g.add_pouch(a, table, 60.0, 0.94, (0.11, 0.065, 0.12), "sack", 0.06)
    return parts


def build_zygfryd(bones):
    """7: stary w kolczym czepcu, siwe wąsy."""
    p = use("zygfryd")
    parts = g.Parts(107, "zygfryd")
    m = parts.meshes["Body"]
    t = head(m, "hair_white", bald=True)
    beard(m, t, "hair_white", 0.030, True, 1.604, spread=54.0)
    m.use("Worn")
    table = hb.torso_table(p, 0.018)
    hb.torso(m, p, "mail", grow=0.018, sides=34, steps=22)
    g.add_skirt(m, table, 1.02, 0.60, "mail", grow=0.012, flare=0.04, ragged=0.006, split_front=0.10)
    hb.arms(m, p, "mail", grow=0.012, wrinkle=0.08, sides=16)
    g.add_bracers(m, "leather", 0.56, 0.722, 0.050, 0.040)
    hands(m, bones)
    trousers_boots(m, bones, "slate", "leather@Worn", top=0.44, cuff="leather_dark@Worn")
    g.add_belt(m, table, 1.02, 0.06, "leather_dark@Woven", "bronze", 0.026)
    # Czepiec kolczy z otworem na twarz i kołnierzem na barkach.
    n = 32
    rings = []
    for z, gr, opening in ((1.540, 0.034, 40), (1.575, 0.026, 52), (1.610, 0.018, 58), (1.660, 0.014, 60),
                           (1.710, 0.013, 60), (1.748, 0.013, 56), (1.764, 0.013, 42)):
        rx, ry, cy = g.interp(t, max(z, 1.60))
        rings.append(g.ring_z(z, rx + gr, ry + gr, cy, n, a0=math.radians(opening), a1=math.radians(360 - opening)))
    m.loft(rings, W_HEAD, "mail", g.HEADGEAR, closed=False)
    top = []
    for z, gr in ((1.764, 0.013), (1.795, 0.014), (1.822, 0.014), (1.842, 0.002)):
        rx, ry, cy = g.interp(t, min(z, 1.818))
        top.append(g.ring_z(z, rx + gr, ry + gr, cy, n))
    m.loft(top, W_HEAD, "mail", g.HEADGEAR, cap1=True)
    edge = [r[0] for r in rings] + [g.ring_z(1.772, 0.070, 0.116, 0.002, 7, a0=0.8, a1=-0.8)[i] for i in range(7)] \
        + [r[-1] for r in reversed(rings)]
    m.strap(edge, 0.012, 0.010, lambda p: Vector((p.x, p.y, 0.3 * (p.z - 1.66))).normalized(), W_HEAD, "steel",
            g.HEADGEAR, mat=g.METAL, sub=2)
    g.add_capelet(m, "mail", z_bottom=1.40, width=0.94, neck=0.090, ragged=0.008, seed=4)
    a = parts.acc("tabard")
    for a0, a1 in ((-34, 34), (146, 214)):
        rings = []
        for z, gr in ((1.38, 0.030), (1.22, 0.030), (1.04, 0.040), (0.86, 0.058), (0.64, 0.070)):
            rx, ry, cy = g.interp(table, max(z, 0.95))
            rings.append(g.ring_z(z, rx + gr, ry + gr, cy, 8, a0=math.radians(a0), a1=math.radians(a1)))
        a.loft(rings, lambda p: g.w_skirt(p) if p.z < 1.05 else g.w_torso(p), "russet", g.DRAPE, closed=False)
    return parts


def build_sulimir(bones):
    """8: blady, popielaty zakapturzony (mistyk / pielgrzym)."""
    use("sulimir")
    parts = g.Parts(108, "sulimir")
    m = parts.meshes["Body"]
    t = head(m, "hair_dark", bald=True)
    m.use("DarkOiled")
    table = robe(m, bones, "plum_dark", hem="plum", belt="slate")
    hood(m, t, "plum", "plum_dark")
    g.add_capelet(m, "plum", z_bottom=1.34, width=1.0, neck=0.086, ragged=0.03, seed=11)
    a = parts.acc("cloak")
    g.add_cloak(a, "plum", 0.22, 0.21, 0.34, 0.06, strips=True)
    a = parts.acc("amulet", "Worn")
    chain_links(a, [Vector((0.075, -0.13, 1.46)), Vector((0.035, -0.19, 1.35)), Vector((0.0, -0.19, 1.29)),
                    Vector((-0.035, -0.19, 1.35)), Vector((-0.075, -0.13, 1.46))], g.w_torso)
    a.blob((0.0, -0.195, 1.27), (0.045, 0.016, 0.055), g.w_torso, "bronze", g.GEAR, g.METAL, power=0.8)
    a = parts.acc("pouches", "DarkOiled")
    g.add_pouch(a, table, 62.0, 0.94, (0.08, 0.05, 0.10), "leather_dark", 0.06)
    return parts


def build_jarek(bones):
    """9: młody z podgolonymi bokami i warkoczem, kolczyk, blizna, skórzana kurtka."""
    p = use("jarek")
    parts = g.Parts(109, "jarek")
    m = parts.meshes["Body"]
    t = head(m, "hair_brown", bald=True)
    # Góra włosów zaczesana do tyłu, boki wygolone, warkocz na kark.
    top = []
    for z, gr in ((1.764, 0.004), (1.794, 0.012), (1.826, 0.010), (1.842, 0.0)):
        rx, ry, cy = g.interp(t, min(z, 1.818))
        top.append(g.ring_z(z, rx * 0.96 + gr * 0.4, ry + gr, cy + 0.006, 20))
    m.loft(top, W_HEAD, "hair_brown", g.HEADGEAR, cap1=True)
    swept(m, t, "hair_blond", 0.046, 0.012)
    braid = [Vector((0.0, 0.070, 1.835)), Vector((0.0, 0.112, 1.77)), Vector((0.0, 0.122, 1.68)),
             Vector((0.0, 0.115, 1.60)), Vector((0.0, 0.140, 1.53))]
    m.strap(braid, 0.046, 0.030, lambda p: Vector((0, 1, 0)), _hair_weights, "hair_brown", g.HEADGEAR, sub=2)
    for i, p in enumerate(braid[1:4]):
        m.blob(p + Vector((0.012 if i % 2 else -0.012, 0.006, -0.03)), (0.036, 0.034, 0.05), _hair_weights,
               "hair_brown", g.HEADGEAR, sides=6)
    # Kolczyk w lewym uchu.
    ring = [Vector((0.092, 0.004 + 0.014 * math.sin(k), 1.652 + 0.014 * math.cos(k)))
            for k in (math.tau * i / 8 for i in range(9))]
    m.strap(ring, 0.005, 0.005, lambda p: Vector((1, 0, 0)), W_HEAD, "steel", g.HEADGEAR, mat=g.METAL, sub=1)
    m.use("Worn")
    table = tunic(m, "leather", skirt_to=0.82, flare=0.025, sleeves="leather", split=0.22, hem="edge@Worn",
                  chest=lambda c: "cream" if c.y < 0 and c.z > 1.36 and abs(c.x) < (c.z - 1.36) * 0.42 else "leather")
    collar(m, "leather_mid", 1.515, 0.078, 0.07, open_front=38.0)
    g.add_elbow_patches(m, [(x, r + 0.006) for x, r in ARM], "leather_mid@Patched")
    g.add_bracers(m, "leather_dark", 0.55, 0.722, 0.048, 0.037)
    hands(m, bones)
    trousers_boots(m, bones, "slate", "leather_dark@DarkOiled", top=0.44, cuff="leather_dark@Worn")
    g.add_boot_buckles(m, [0.30])
    g.add_belt(m, table, 1.02, 0.058, "leather_dark@Woven", "bronze", 0.022)
    nf = g.surf_normal(table)
    for s in (1, -1):
        m.stitches([g.surf(table, z, math.radians(20 * s), 0.008) for z in (1.34, 1.22, 1.10)], nf, g.w_torso)
    a = parts.acc("pouches", "Patched")
    g.add_pouch(a, table, -60.0, 0.95)
    a = parts.acc("strap", "Woven")
    g.add_cross_straps(a, table, "leather_dark@Woven", 0.032, 0.014, "iron")
    return parts


g.BUILDERS = {"bogumil": build_bogumil, "radek": build_radek, "milosz": build_milosz, "dobromir": build_dobromir,
              "jagna": build_jagna, "wojtek": build_wojtek, "zygfryd": build_zygfryd, "sulimir": build_sulimir,
              "jarek": build_jarek}


def _hunch_torso(parts, p) -> None:
    """Jak hb.hunch, ale bez rąk: przesunięta w przód dłoń rozjeżdżała się z kośćmi (palce łamały się w klipach).
    Przesunięcie wygasa od barku (|x| 0,16 m) do przedramienia (0,38 m)."""
    if p.hunch <= 0.0:
        return
    for m in parts.meshes.values():
        for v in m.verts:
            v.y -= p.hunch * hb.g01((v.z - 1.12) / 0.42) * (1.0 - hb.g01((abs(v.x) - 0.16) / 0.22))


def _with_hunch(fn, name):
    def build(bones):
        parts = fn(bones)
        _hunch_torso(parts, hb.PRESETS[PRESET[name]])
        return parts
    return build


g.BUILDERS = {k: _with_hunch(f, k) for k, f in g.BUILDERS.items()}


def _variants(kind: str) -> list:
    with open(os.path.join(g.ROOT, "data/npc_villagers.json"), encoding="utf-8") as f:
        return json.load(f)["villagers"][kind]["variants"]


g.VARIANTS = _variants
g.BUDGET = 13500


def main():
    g.main()


if __name__ == "__main__":
    main()
