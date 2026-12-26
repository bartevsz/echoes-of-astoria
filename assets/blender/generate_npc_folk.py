"""Nowe postacie: rycerze i służba zamku, szlachta, drwale, smolarz, rolnicy, mnisi i świeccy klasztoru.

Ta sama anatomia (human_base), szkielet i potok materiałów co dziewięcioro mieszkańców, więc wszystkie klipy
działają bez zmian; mieszkańcy nie są przebudowywani. Imiona i role są robocze. TODO(blocker: B278)
Dane: data/npc_villagers.json klucz "folk" (warianty, wzrost). Tekstury: najpierw
assets/textures/npc/build_npc_folk_library.py.

Uruchomienie:  nice -n 15 blender -b --factory-startup --python assets/blender/generate_npc_folk.py [-- --only a,b]
Zapisuje wyłącznie assets/models/npc/folk/<id>.glb (siatki "Var_<n>": strój wariantu w całości).
"""
import dataclasses
import json
import math
import os
import sys

from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
import generate_npc_villagers as v  # noqa: E402
import npc_folk_parts as k  # noqa: E402

g, hb = v.g, v.hb
STEEL, W_HEAD = k.STEEL, g.W_HEAD
BUDGET = 18000
BUDGET_KNIGHT = 19500

with open(os.path.join(g.ROOT, "data/materials/npc_folk_layers.json"), encoding="utf-8") as _f:
    _folk = json.load(_f)
g.LAYERS = {t["name"]: t for t in _folk["layers"]}
g.SKINS = _folk["skin"]
g.OUT_DIR = os.path.join(g.ROOT, "assets/models/npc/folk")

# --- barwy i tkaniny (nowe nazwy; paleta zgaszona) ------------------------------------------------------
_CLOTH = {
    "oxblood": ("#5a2a24", "QuiltedPadded"), "gamb": ("#8a7a5c", "QuiltedPadded"), "castle_red": ("#6a2620", "WoolCloak"),
    "ash": ("#55544f", "WoolCloak"), "forest": ("#3b4a34", "WoolCloak"), "night": ("#27303f", "WoolCloak"),
    "habit": ("#4c3b2c", "WoolCloak"), "habit_dark": ("#342a22", "DarkCowl"), "habit_grey": ("#56514a", "WoolCloak"),
    "habit_green": ("#4a4a34", "WoolCloak"), "scribe": ("#2f3d4c", "WoolCloak"), "char_black": ("#34302c", "Burlap"),
    "linen_white": ("#bdb29a", "TunicLinen"), "linen_grey": ("#938a78", "TunicLinen"), "rust": ("#8a4a2c", "TunicLinen"),
    "madder": ("#7e3a30", "TunicLinen"), "woad": ("#46586a", "TunicLinen"), "leaf": ("#5c6340", "TunicLinen"),
    "earth": ("#6b5238", "TunicLinen"), "hose": ("#4a4038", "TunicLinen"), "turnip": ("#a58c9c", "TunicLinen"),
    "parchment": ("#b8a47c", "TunicLinen"), "clay_pot": ("#7d5238", "Burlap"), "rope_cloth": ("#9a8660", "Burlap"),
    "v_green": ("#24453a", "Velvet"), "v_wine": ("#5c1c2c", "Velvet"), "v_blue": ("#22305a", "Velvet"),
    "v_black": ("#26222a", "Velvet"), "kerchief_white": ("#c2b79c", "Velvet"), "kerchief_blue": ("#5b6e80", "Velvet"),
    "v_gold": ("#8c6c28", "Velvet"),
    "fur_brown": ("#4e3b2a", "Fur"), "fur_white": ("#b9ae98", "Fur"), "fur_grey": ("#6e675c", "Fur"),
    "fur": ("#4a3b2c", "Fur"), "fur_tip": ("#6e5a44", "Fur"), "straw": ("#a98c4c", "Straw"),
}
for _name, (_hex, _fabric) in _CLOTH.items():
    g.PAL[_name] = _hex
    g.FABRICS[_name] = _fabric
g.FABRIC_COLOURS = tuple(g.FABRIC_COLOURS) + tuple(n for n in _CLOTH if n not in g.FABRIC_COLOURS)
g.PAL.update({"gold_cloth": "#b4903c", "hair_red": "#7a3c1c", "hair_sand": "#a27c46", "hair_black": "#181210",
              "hair_steel": "#8d867d", "hair_auburn": "#5a2e18",
              "hair_copper": "#8e421c", "hair_wheat": "#b48e4e", "hair_ash": "#b59c74"})

# --- budowa ciała -----------------------------------------------------------------------------------------
_P = hb.PRESETS
_R = dataclasses.replace
PRESETS = {
    "torsten": _R(_P["heavy"], chest=1.17, hollow=0.7, nose=1.2, jaw=1.14, brow=1.4, hunch=0.008),
    "hyn": _R(_P["heavy"], chest=1.18, jaw=1.12, nose=1.05),
    "vit": _R(_P["lean"], chest=0.92, jaw=0.90, nose=0.92, brow=0.8, hollow=0.2, hunch=0.0),
    "astrid": _R(_P["female"], waist=0.86, bust=0.030, jaw=0.82, nose=0.40, brow=0.04, hollow=0.0, head=0.965, neck=0.040),
    "hajib": _R(_P["lean"], chest=0.98, head=0.96, jaw=0.93, nose=1.22, brow=0.8, hollow=0.8, hunch=0.0),
    "sigrid": _R(_P["female"], waist=0.76, jaw=0.78, head=0.94, nose=0.48, brow=0.06, hollow=0.12, neck=0.040),
    "knut": _R(_P["massive"], belly=0.012, muscle=1.6, nose=1.1, jaw=1.12),
    "matr": _R(_P["massive"], chest=1.24, waist=1.14, belly=0.0, arm=1.38, forearm=1.30, jaw=1.20, nose=0.95, brow=1.1,
               head=1.02, neck=0.076),
    "radek_smolarz": _R(_P["elderly"], chest=1.0, arm=0.98, forearm=1.0, jaw=1.0, nose=1.25, brow=1.3, hunch=0.040),
    "biela": _R(_P["female"], waist=0.98, hips=1.12, chest=0.92, arm=0.98, forearm=0.96, jaw=0.84, nose=0.46, brow=0.06, hollow=0.04, head=0.98, neck=0.042, bust=0.028),
    "sven": _R(_P["elderly"], jaw=0.90, nose=1.35, brow=1.1, hollow=1.0, hunch=0.060, head=0.96),
    "leif": _R(_P["lean"], chest=0.84, waist=0.84, hips=0.88, arm=0.80, forearm=0.80, leg=0.86, neck=0.047, hand=0.90,
                 head=1.03, jaw=0.84, nose=0.78, brow=0.5, hollow=0.0, hunch=0.0),
    "vojt": _R(_P["elderly"], chest=1.02, waist=1.06, belly=0.012, head=1.04, jaw=1.06, nose=1.15, hollow=0.5, hunch=0.035),
    "einar": _R(_P["lean"], chest=0.90, head=1.0, jaw=0.88, nose=0.90, brow=0.6, hollow=0.1, hunch=0.012),
    "haldor": _R(_P["average"], chest=0.98, waist=1.04, belly=0.010, jaw=1.0, nose=1.3, brow=1.0, hollow=0.5, hunch=0.030),
    "prokop": _R(_P["lean"], chest=0.90, jaw=0.90, nose=1.30, brow=0.8, hollow=1.0, head=1.02, hunch=0.034),
    "alstr": _R(_P["average"], chest=1.04, waist=1.12, belly=0.016, jaw=1.04, nose=1.18, brow=1.0, hollow=0.3, hunch=0.015),
    "ulf": _R(_P["massive"], chest=1.14, waist=1.42, hips=1.20, depth=1.30, belly=0.055, muscle=0.6, arm=1.28,
                  forearm=1.18, leg=1.14, jaw=1.18, nose=1.15, brow=0.8),
}
for _name, _preset in PRESETS.items():
    hb.PRESETS["folk_" + _name] = _preset
    v.PRESET[_name] = "folk_" + _name


def start(name: str, seed: int):
    p = v.use(name)
    k.LIGHT[0] = 2 if name in ("hajib", "sigrid") else (1 if name in ("hyn", "alstr") else 0)
    parts = g.Parts(seed, name)
    return p, parts, parts.meshes["Body"]


# Krągły obrys twarzy kobiet (życzenie użytkownika): (połowa szerokości owalu [m], kości policzkowe [m],
# wypukłość policzka [m]).
FACE_SHAPE = {"astrid": (0.0785, 0.0008, 0.0052), "biela": (0.0815, 0.0012, 0.0058), "sigrid": (0.0760, 0.0012, 0.0044)}
FACE_MID, FACE_LOW = 1.684, 1.574  # środek i dół owalu


def woman_head(m, name: str, hair: str):
    """v.head z obrysem dolnej połowy twarzy sprowadzonym do owalu, pełnymi policzkami i płytszymi oczodołami
    (rysunek rzutowany od przodu, więc przesunięcia tylko w poziomie i w głąb)."""
    n0 = len(m.verts)
    t = v.head(m, hair, bald=False)
    wide, bone, puff = FACE_SHAPE[name]
    for i in range(n0, len(m.verts)):
        q = m.verts[i]
        if m.parts[i] == g.HEAD and q.z > 1.585:
            if q.z < FACE_MID:
                oval = wide * math.sqrt(max(0.0, 1.0 - ((FACE_MID - q.z) / (FACE_MID - FACE_LOW)) ** 2))
                side = min(1.0, abs(q.x) / 0.030)  # usta i broda zostają na miejscu
                fade = min(1.0, (FACE_MID - q.z) / 0.020)
                q.x *= 1.0 + side * fade * (oval / g.interp(t, q.z)[0] - 1.0)
            if q.y < -0.04:
                ax = abs(q.x)
                q.y -= 0.0034 * hb.bump(ax - 0.033, 0.015) * hb.bump(q.z - 1.701, 0.010)
                q.y -= bone * hb.bump(ax - 0.049, 0.013) * hb.bump(q.z - 1.674, 0.012)
                q.y -= puff * hb.bump(ax - 0.040, 0.018) * hb.bump(q.z - 1.645, 0.020)
    return t


def hose_boots(m, hose, boot="leather_dark@Worn", top=0.40, cuff="leather_dark@Worn", z1=0.99, z0=0.11):
    p = k.cur()
    hb.legs(m, p, hose, grow=0.006, wrinkle=0.16, sides=16, z0=z0, z1=z1)
    hb.boots(m, p, boot, top=top, cuff=cuff)


def shoes_under_gown(m, col="leather_dark", stockings="hose"):
    """Pod długą szatą widać tylko łydki i trzewiki."""
    p = k.cur()
    hb.legs(m, p, stockings, grow=0.006, wrinkle=0.10, sides=12, z0=0.11, z1=0.62)
    hb.boots(m, p, col, top=0.20, cuff=None)


# --- zamek ------------------------------------------------------------------------------------------------

def build_torsten(bones):
    """Stary dowódca: blizna przez twarz, bez hełmu; przeszywanica w barwie krwi, kolczuga, naramiennik."""
    p, parts, m = start("torsten", 201)
    t = v.head(m, "hair_steel", bald=False)
    v.short_hair(m, t, "hair_steel", 1.672, 0.006, 1.776)
    v.swept(m, t, "hair_grey", 0.052, 0.010)
    # Wąsy opadające do żuchwy (zarost na brodzie jest w skórze, blizna zostaje widoczna).
    for s in (1.0, -1.0):
        rx, ry, cy = g.interp(t, 1.642)
        m.strap([Vector((s * 0.003, cy - ry - 0.022, 1.643)), Vector((s * 0.026, cy - ry - 0.015, 1.636)),
                 Vector((s * 0.040, cy - ry - 0.004, 1.618)), Vector((s * 0.043, cy - ry + 0.008, 1.592))],
                0.016, 0.012, lambda q: Vector((0, -1, 0)), W_HEAD, "hair_steel", g.HEADGEAR, sub=3)
    table = k.quilted(m, "oxblood", grow=0.024, z0=0.98, channels=20)
    k.quilt_skirt(m, table, 0.64, "oxblood", channels=20, split=0.12)
    g.add_skirt(m, table, 0.90, 0.60, "mail", grow=0.020, flare=0.046, ragged=0.004, split_front=0.14)
    k.sleeves(m, "oxblood", grow=0.012, x1=0.56, wrinkle=0.12, fold=0.010)
    k.sleeves(m, "mail", grow=0.006, x0=0.50, x1=0.735, wrinkle=0.04, fold=0.0)
    hb.hands(m, bones, p, "skin", "skin", thumb_r=0.0158, thumb_tip=0.62, web=True)
    hose_boots(m, "night", "leather_dark@Worn", top=0.46)
    g.add_boot_buckles(m, [0.20, 0.36])
    k.collar_stand(m, "oxblood", 1.522, h=0.055)
    k.belt(m, table, "leather_dark@Worn", "bronze", 0.062, 1.02, 0.040)
    k.sword(m, table, 1)
    nf = g.surf_normal(table)
    m.strap([g.surf(table, z, math.radians(a), 0.024) for z, a in
             ((1.47, -52), (1.40, -36), (1.30, -12), (1.20, 16), (1.10, 44), (1.03, 72))], 0.038, 0.012, nf, g.w_torso,
            "leather_dark@Woven", g.GEAR, sub=4)
    k.disc(m, g.surf(table, 1.34, math.radians(-22), 0.036), (-0.35, -1, 0), 0.022, "bronze", g.w_torso)
    # Jeden stalowy naramiennik na lewym barku (stary wojownik nosi, co mu zostało).
    v.pauldron(m, 1, "iron", "bronze", 1.02)
    k.bracers(m, "leather_dark@DarkOiled", 0.57, 0.722)
    a = parts.acc("cloak")
    k.cloak(a, "ash", 0.36, 0.22, 0.34, clasp="iron", link=0.019)
    k.neck_fur(a, 1.515, 0.150, 0.110, 0.045, 0.032, front_gap=52)
    k.badge(a, table, 1.33, -22.0, 0.048, 0.085, field=True, n=4)  # mały znak także w wariancie bez tabardu
    a = parts.acc("tabard")
    for a0, a1 in ((-32, 32), (148, 212)):
        k.herald_panel(a, table, [(1.41, 0.028), (1.26, 0.034), (1.10, 0.038), (1.05, 0.054), (0.90, 0.072), (0.72, 0.088),
                                  (0.56, 0.097)], a0, a1)
    k.badge(a, table, 1.245, 0.0, 0.042, 0.235)
    k.badge(a, table, 1.245, 180.0, 0.042, 0.235)
    k.belt(a, table, "leather_dark@Woven", "bronze", 0.040, 1.015, 0.064, tail=False)
    return parts


def build_hyn(bones):
    """Rycerz w pełnej zbroi płytowej i łebce z podniesioną zasłoną."""
    p, parts, m = start("hyn", 202)
    t = v.head(m, "hair_brown", bald=False)
    table = hb.torso_table(p, 0.016)
    hb.torso(m, p, "mail", grow=0.012, z0=0.90, sides=18, steps=10)
    g.add_skirt(m, table, 1.02, 0.70, "mail", grow=0.030, flare=0.030, ragged=0.004, split_front=0.10)
    k.sleeves(m, "mail", grow=0.006, x1=0.735, wrinkle=0.04, fold=0.0, sides=10)
    hb.legs(m, p, "hose", grow=0.006, wrinkle=0.05, sides=9, z0=0.11, z1=0.99)  # prawie całe pod płytą
    hb.boots(m, p, "leather_dark@Worn", top=0.30, cuff=None)
    hb.hands(m, bones, p, "leather_dark@DarkOiled", "leather_dark@DarkOiled", thumb_r=0.0158, thumb_tip=0.62, web=True)
    k.plate_torso(m, table)
    k.tassets(m, table)
    k.plate_limbs(m)
    # Czepiec kolczy pod łebką (twarz odsłonięta) i kołnierz płytowy.
    k.coif(m, t, "mail", open_deg=60, grow=0.012, tie="steel", neck_to=1.548)
    k.sallet(m, t)
    gorget = [g.ring_z(z, rx, ry, cy, 20) for z, rx, ry, cy in
              ((1.556, 0.078, 0.078, 0.012), (1.535, 0.100, 0.096, 0.012), (1.505, 0.150, 0.130, 0.016),
               (1.478, 0.192, 0.158, 0.018))]
    m.loft(gorget, g.w_torso, "steel", g.DRAPE, STEEL)
    k.rim(m, gorget[0] + gorget[0][:1], g.w_torso, "gold", g.DRAPE, 0.009, STEEL)
    k.belt(m, table, "leather_dark@Woven", "bronze", 0.046, 1.065, 0.050, tail=False)
    k.sword(m, table, 1)
    a = parts.acc("tabard")
    for a0, a1 in ((-34, 34), (146, 214)):
        k.herald_panel(a, table, [(1.43, 0.042), (1.28, 0.050), (1.14, 0.050), (1.06, 0.068), (0.90, 0.102), (0.74, 0.114),
                                  (0.58, 0.122)], a0, a1)
    k.badge(a, table, 1.245, 0.0, 0.057, 0.265)
    k.badge(a, table, 1.245, 180.0, 0.057, 0.265)
    k.belt(a, table, "leather_dark@Woven", "bronze", 0.040, 1.05, 0.076, tail=False)
    a = parts.acc("cloak")
    k.cloak(a, "ash", 0.30, 0.22, 0.36)
    k.badge(a, table, 1.33, -22.0, 0.048, 0.085, field=True)
    return parts


def build_vit(bones):
    """Młody strażnik: przeszywanica, kapalin na czepcu, włócznia."""
    p, parts, m = start("vit", 203)
    t = v.head(m, "hair_blond", bald=False)
    for i in range(5):  # grzywka wystająca spod czepca
        x = -0.040 + i * 0.020
        rx, ry, cy = g.interp(t, 1.755)
        m.strap([Vector((x, cy - ry - 0.004, 1.768)), Vector((x + 0.010, cy - ry - 0.016, 1.748)),
                 Vector((x + 0.024, cy - ry - 0.012, 1.734))], 0.015, 0.007, lambda q: Vector((0, -1, 0)), W_HEAD,
                "hair_blond", g.HEADGEAR, sub=2)
    table = k.quilted(m, "gamb", grow=0.022, z0=0.98, channels=16, depth=0.009)
    k.quilt_skirt(m, table, 0.68, "gamb", channels=16, split=0.08, flare=0.055)
    k.sleeves(m, "gamb", grow=0.010, x1=0.722, wrinkle=0.10, fold=0.012, cuff="leather_dark@Worn")
    for s, name in ((1, "L"), (-1, "R")):  # szwy pikowania na rękawach
        for x in (0.24, 0.31, 0.38, 0.54, 0.61):
            r = hb.arm_radius(p, x, 0.013)
            k.arm_tube(m, [(x - 0.008, r - 0.003), (x, r + 0.004), (x + 0.008, r - 0.003)], "gamb", g.GEAR,
                       sides_only=name)
    hb.hands(m, bones, p, "skin", "skin", thumb_r=0.0158, thumb_tip=0.62, web=True)
    hose_boots(m, "forest", "leather@Patched", top=0.36)
    k.collar_stand(m, "gamb", 1.522, h=0.06)
    k.buttons(m, table, (1.14, 1.21, 1.28, 1.35, 1.42), "iron")
    k.belt(m, table, "leather_dark@Woven", "iron", 0.052, 1.02, 0.034)
    k.pouch(m, table, -68.0)
    g.add_knife(m, g.surf(table, 0.99, math.radians(62), 0.060), Vector((0.08, -0.05, -1.0)), g.w_skirt, 0.24)
    k.coif(m, t, "linen_grey", open_deg=58, grow=0.007, tie="linen_grey")
    k.dome(m, t, [(1.766, 0.026), (1.800, 0.027), (1.832, 0.022), (1.854, 0.014), (1.866, 0.006)], "steel", STEEL)
    k.brim(m, 1.768, 0.104, 0.124, 0.070, 0.026, "steel", STEEL)
    crown = g.ring_z(1.778, 0.106, 0.126, 0.002, 32)
    m.strap(crown + crown[:1], 0.020, 0.008, lambda q: Vector((q.x, q.y, 0)).normalized(), W_HEAD, "iron", g.HEADGEAR, g.METAL, sub=1)
    for s in (1, -1):  # rzemień pod brodą
        m.strap([Vector((s * 0.092, -0.014, 1.74)), Vector((s * 0.084, -0.040, 1.64)), Vector((s * 0.048, -0.090, 1.580)),
                 Vector((0.0, -0.104, 1.566))], 0.012, 0.008, lambda q: Vector((q.x, -0.05, 0)).normalized(), W_HEAD,
                "leather_dark@Woven", g.HEADGEAR, sub=3)
    a = parts.acc("spear")
    k.spear(a, "R")
    a = parts.acc("patch")  # mały znak na przeszywanicy: tylko w wariancie bez tabardu (inaczej przebija przez herb)
    k.badge(a, table, 1.325, 27.0, 0.030, 0.095, field=True)
    a = parts.acc("tabard")
    for a0, a1 in ((-34, 34), (146, 214)):
        k.herald_panel(a, table, [(1.45, 0.028), (1.30, 0.038), (1.16, 0.040), (1.05, 0.056), (0.90, 0.078), (0.74, 0.094)],
                       a0, a1)
    k.badge(a, table, 1.255, 0.0, 0.046, 0.225)
    k.badge(a, table, 1.255, 180.0, 0.046, 0.225)
    k.belt(a, table, "leather_dark@Woven", "iron", 0.044, 1.02, 0.068, tail=False)
    return parts


def build_alstr(bones):
    """Kasztelan: ok. 50 lat, długa suknia z futrzanym obszyciem, pęk kluczy, księga rachunkowa."""
    p, parts, m = start("alstr", 218)
    t = v.head(m, "hair_steel", bald=True)
    k.balding(m, t, "hair_steel", 1.650, 0.012)  # łysina z wieńcem włosów, zakryta czapką
    v.beard(m, t, "hair_grey", 0.042, True, 1.601, spread=62.0)
    table = hb.torso_table(p, 0.018)
    hb.torso(m, p, "night", grow=0.018, sides=36, steps=22)
    k.pleated(m, table, 1.04, 0.44, "night", grow=0.018, flare=0.070, pleats=12, depth=0.080, hem="v_black", split=0.05)
    k.sleeves(m, "night", grow=0.015, x1=0.72, wrinkle=0.14, fold=0.010, cuff="fur_grey", cuff_w=0.055)
    hb.hands(m, bones, p, thumb_r=0.0158, thumb_tip=0.62, web=True)
    hose_boots(m, "v_black", "leather_dark@DarkOiled", top=0.36)
    k.collar_stand(m, "linen_white", 1.520, h=0.04, open_deg=26)
    for s in (1, -1):
        k.fur_roll(m, [g.surf(table, z, math.radians(an) * s, gr) for z, an, gr in
                       ((1.50, 60, 0.026), (1.44, 34, 0.022), (1.33, 17, 0.020), (1.19, 8, 0.020), (1.07, 6, 0.024))],
                   g.w_torso, 0.019, "fur_grey", "fur_grey", sides=8, sub=3, tufts=False)
    k.buttons(m, table, (1.12, 1.19, 1.26, 1.33), "bronze", grow=0.004)
    k.belt(m, table, "leather_dark@Worn", "bronze", 0.056, 1.02, 0.040)
    # Kółko z kluczami.
    q = g.surf(table, 0.99, math.radians(-46), 0.105)
    ring = [q + Vector((math.cos(a) * 0.026, math.cos(a) * 0.012, math.sin(a) * 0.030)) for a in (math.tau * i / 12 for i in range(13))]
    m.strap(ring, 0.007, 0.007, lambda x: Vector((0, -1, 0)), g.w_skirt, "iron", g.GEAR, g.METAL, sub=1)
    m.strap([q + Vector((0, 0, 0.028)), g.surf(table, 1.02, math.radians(-46), 0.050)], 0.022, 0.008, lambda x: Vector((0, -1, 0)),
            g.w_skirt, "leather_dark@Woven", sub=2)
    for dx, ln, dy in ((-0.022, 0.11, 0.0), (-0.006, 0.14, -0.010), (0.011, 0.12, 0.004), (0.026, 0.095, -0.006)):
        top = q + Vector((dx * 0.6, dy, -0.028))
        low = q + Vector((dx * 1.6, dy - 0.008, -ln))
        k.rod(m, [top, low], 0.0048, "iron", g.w_skirt, mat=g.METAL, sides=6)
        for dz in (0.004, 0.020):
            m.blob(low + Vector((0.010, 0, dz)), (0.018, 0.006, 0.010), g.w_skirt, "iron", g.GEAR, g.METAL, sides=6)
    k.pouch(m, table, 66.0, 0.93, (0.10, 0.06, 0.12), "leather_mid@Worn", 0.085)
    k.badge(m, table, 1.310, 24.0, 0.028, 0.085, field=True)
    k.dome(m, t, [(1.750, 0.018), (1.792, 0.024), (1.828, 0.022), (1.850, 0.008)], "v_black", centre_y=0.004)
    band = g.ring_z(1.754, 0.099, 0.119, 0.004, 28)
    k.rod(m, band + band[:2], 0.016, "v_black", W_HEAD, g.HEADGEAR)
    a = parts.acc("ledger")
    k.book(a, "L", col="leather@Worn", size=(0.050, 0.23, 0.32))
    q = g.surf(table, 1.00, math.radians(32), 0.085)
    k.rod(a, [q, q + Vector((0.012, -0.016, 0.12))], 0.006, "linen_white", g.w_skirt, radii=[0.003, 0.010])
    a = parts.acc("cloak")
    k.cloak(a, "v_black", 0.42, 0.21, 0.32)
    k.neck_fur(a, 1.508, 0.160, 0.120, 0.055, 0.036, front_gap=40)
    return parts


def build_astrid(bones):
    """Służąca zamkowa: suknia ze sznurowanym gorsetem, fartuch, chustka, warkocz."""
    p, parts, m = start("astrid", 204)
    t = woman_head(m, "astrid", "hair_copper")
    table = hb.torso_table(p, 0.012)
    hb.torso(m, p, "rust", grow=0.008, sides=34, steps=22)
    hb.torso(m, p, "linen_white", grow=0.011, z0=1.385, z1=1.50, sides=34, steps=5)
    k.rim(m, k.ring_path(table, 1.386, 0.006), g.w_torso, "leather_dark", g.BODY, 0.009)
    k.pleated(m, table, 1.05, 0.13, "rust", grow=0.012, flare=0.12, pleats=15, depth=0.075, hem="earth")
    k.lacing(m, table, 1.10, 1.34, 6, 0.026, "leather_dark@Woven", 0.008)
    k.rolled_sleeves(m, "linen_white", to=0.53, grow=0.010)
    hb.hands(m, bones, p, thumb_r=0.0158, thumb_tip=0.62, web=True)
    shoes_under_gown(m)
    k.belt(m, table, "leather_dark@Woven", "bronze", 0.032, 1.05, 0.024, tail=False)
    # Pęk kluczy na pasie.
    q = g.surf(table, 1.00, math.radians(48), 0.085)
    k.disc(m, q, (0.7, -0.7, 0), 0.022, "iron", g.w_skirt)
    for dx, ln in ((-0.014, 0.085), (0.002, 0.11), (0.017, 0.075)):
        k.rod(m, [q + Vector((dx * 0.4, -0.006, -0.015)), q + Vector((dx, -0.014, -ln))], 0.0045, "iron", g.w_skirt, mat=g.METAL, sides=6)
        m.blob(q + Vector((dx + 0.008, -0.014, -ln + 0.008)), (0.016, 0.006, 0.012), g.w_skirt, "iron", g.GEAR, g.METAL, sides=6)
    k.hair_cap(m, t, "hair_copper", length=1.42)
    a = parts.acc("apron")
    k.panel(a, table, [(1.05, 0.040), (0.93, 0.072), (0.76, 0.108), (0.56, 0.138), (0.36, 0.165)], "linen_white",
            -40, 40, 14, trim="linen_grey", fold=0.006)
    k.belt(a, table, "linen_grey", "bronze", 0.030, 1.055, 0.046, tail=False)
    k.jug(a, "R")
    a = parts.acc("shawl")
    g.add_capelet(a, "forest", z_bottom=1.36, width=0.86, neck=0.082, ragged=0.012, seed=14)
    k.basket(a, "L", content="turnip")
    return parts


# --- szlachta -----------------------------------------------------------------------------------------------

def build_hajib(bones):
    """Szlachcic: aksamitna szuba do łydek, futrzany kołnierz i mankiety, złoty łańcuch, wysoka czapka."""
    p, parts, m = start("hajib", 205)
    t = v.head(m, "hair_black", bald=False)
    v.short_hair(m, t, "hair_black", 1.640, 0.012, 1.770)
    k.shag(m, t, "hair_black", 1.650, n=10, grow=0.006)
    v.beard(m, t, "hair_black", 0.022, True, 1.602, spread=64.0)
    table = hb.torso_table(p, 0.022)
    hb.torso(m, p, "v_green", grow=0.022, sides=22, steps=14)
    k.pleated(m, table, 1.04, 0.36, "v_green", grow=0.022, flare=0.085, pleats=13, depth=0.090, split=0.07, steps=10, n=52)
    k.sleeves(m, "v_green", grow=0.014, x1=0.52, wrinkle=0.08, fold=0.008, sides=10)
    # Szerokie, zwisające rękawy z futrzanym obszyciem.
    r = hb.arm_radius(p, 0.50, 0.016)
    k.arm_tube(m, [(0.44, r), (0.52, r + 0.018), (0.60, r + 0.034), (0.66, r + 0.040)], "v_green", droop=0.075,
               edges=(False, True), trim="v_green", sides=14)
    for s, name in ((1, "L"), (-1, "R")):
        x, rr = 0.66, r + 0.040
        ring = [Vector((s * x, 0.066 + math.cos(a) * rr, 1.441 + math.sin(a) * rr - 0.075 * max(0.0, -math.sin(a)) ** 2))
                for a in (math.tau * i / 16 for i in range(16))]
        k.fur_roll(m, ring, lambda q, n=name: g.w_arm(q, n), 0.017, "fur_brown", "fur_brown", g.GEAR, sides=8, sub=1,
                   closed=True)
    k.sleeves(m, "v_black", grow=0.004, x0=0.56, x1=0.735, wrinkle=0.08, fold=0.0, cuff="v_gold", cuff_w=0.04, sides=9)
    hb.hands(m, bones, p, "leather@Suede", "leather@Suede", thumb_r=0.0158, thumb_tip=0.62, web=True)
    hb.legs(m, p, "v_black", grow=0.006, wrinkle=0.10, sides=9, z0=0.11, z1=0.62)
    hb.boots(m, p, "leather_dark@DarkOiled", top=0.46, cuff="leather_mid@Suede")
    for s in (1, -1):  # spiczaste noski
        k.rod(m, [(s * 0.093, -0.215, 0.040), (s * 0.093, -0.285, 0.032), (s * 0.095, -0.330, 0.050)], 0.02,
              "leather_dark@DarkOiled", lambda q, n="L" if s > 0 else "R": {"DEF-toe." + n: 1.0}, radii=[0.028, 0.014, 0.004])
    # Futrzane wyłogi: od karku do pasa.
    for s in (1, -1):
        path = [g.surf(table, z, math.radians(a) * s, gr) for z, a, gr in
                ((1.50, 62, 0.030), (1.45, 40, 0.026), (1.36, 22, 0.024), (1.22, 11, 0.022), (1.07, 7, 0.026))]
        k.fur_roll(m, path, g.w_torso, 0.027, "fur_brown", "fur_brown", sides=9, sub=4)
    k.neck_fur(m, 1.522, 0.118, 0.092, 0.02, 0.030, front_gap=50)
    k.pleated(m, table, 0.40, 0.355, "fur_brown", grow=0.022 + 0.085, flare=0.006, pleats=13, depth=0.090, split=0.07, steps=2)
    k.belt(m, table, "leather_dark@DarkOiled", "gold", 0.050, 1.02, 0.042)
    k.pouch(m, table, -64.0, 0.90, (0.095, 0.058, 0.12), "v_wine", 0.085)
    g.add_knife(m, g.surf(table, 0.99, math.radians(58), 0.085), Vector((0.1, -0.06, -1.0)), g.w_skirt, 0.24)
    a = parts.acc("chain")
    pts = [g.surf(table, z, math.radians(ang), 0.052) for z, ang in
           ((1.485, -58), (1.42, -44), (1.33, -27), (1.26, -12), (1.235, 0), (1.26, 12), (1.33, 27), (1.42, 44), (1.485, 58))]
    k.chain(a, pts, g.w_torso, "gold", 0.022)
    c = g.surf(table, 1.195, 0.0, 0.060)
    k.disc(a, c, (0, -1, 0), 0.040, "gold", g.w_torso, STEEL, depth=0.010)
    k.badge(a, table, 1.190, 0.0, 0.072, 0.085, field=True, n=8)
    k.dome(a, t, [(1.756, 0.016), (1.800, 0.024), (1.850, 0.026), (1.880, 0.016), (1.894, 0.004)], "v_wine", centre_y=0.004)
    band = g.ring_z(1.766, 0.098, 0.118, 0.004, 26)
    k.fur_roll(a, band, W_HEAD, 0.022, "fur_brown", "fur_brown", g.HEADGEAR, sides=8, sub=1, closed=True, tufts=False)
    k.disc(a, Vector((0.040, -0.128, 1.778)), (0.3, -1, 0.1), 0.016, "gold", W_HEAD, STEEL, part=g.HEADGEAR)
    k.rod(a, [(0.046, -0.122, 1.785), (0.085, -0.070, 1.870), (0.120, 0.030, 1.920)], 0.008, "linen_white", W_HEAD,
          g.HEADGEAR, radii=[0.004, 0.015, 0.003])
    a = parts.acc("cloak")
    k.cloak(a, "v_black", 0.24, 0.23, 0.37, "gold")
    k.neck_fur(a, 1.505, 0.175, 0.135, 0.075, 0.045, front_gap=34)
    return parts


def build_sigrid(bones):
    """Szlachcianka: aksamitna suknia z wysokim stanem, długie zwisające rękawy, diadem i welon."""
    p, parts, m = start("sigrid", 206)
    t = woman_head(m, "sigrid", "hair_ash")
    table = hb.torso_table(p, 0.008)
    hb.torso(m, p, "v_wine", grow=0.008, z1=1.425, sides=24, steps=13)
    hb.torso(m, p, "skin", grow=0.001, z0=1.40, z1=1.54, sides=24, steps=5)
    hb.torso(m, p, "linen_white", grow=0.006, z0=1.40, z1=1.442, sides=24, steps=2)
    k.rim(m, k.ring_path(table, 1.428, 0.006, n=30), g.w_torso, "v_gold", g.BODY, 0.015)
    k.pleated(m, table, 1.19, 0.035, "v_wine", grow=0.010, flare=0.190, pleats=14, depth=0.085, steps=12, hem="v_gold", hem_h=0.045, n=56)
    k.band(m, table, 1.20, 0.055, "v_gold", 0.016, wfn=g.w_torso)
    k.disc(m, g.surf(table, 1.20, 0.0, 0.026), (0, -1, 0), 0.026, "gold", g.w_torso, STEEL)
    k.sleeves(m, "v_wine", grow=0.005, x1=0.52, wrinkle=0.06, fold=0.006, sides=10)
    k.sleeves(m, "v_black", grow=0.003, x0=0.48, x1=0.735, wrinkle=0.06, fold=0.004, cuff="v_gold", cuff_w=0.028, sides=10)
    for s, name in ((1, "L"), (-1, "R")):  # zwisające skrzydła rękawów z futrzanym brzegiem
        wa = lambda q, n=name: g.w_arm(q, n)
        rows = []
        for x, drop, rad in ((0.40, 0.02, 0.052), (0.48, 0.09, 0.056), (0.56, 0.21, 0.062), (0.63, 0.30, 0.064)):
            rows.append([Vector((s * (x + 0.05 * max(0.0, -math.sin(a))), 0.063 + math.cos(a) * rad,
                                 1.441 + math.sin(a) * rad - drop * max(0.0, -math.sin(a)) ** 3))
                         for a in (math.tau * i / 18 for i in range(18))])
        m.loft(rows, wa, "v_wine", g.BODY)
        k.fur_roll(m, rows[-1], wa, 0.014, "fur_white", "fur_white", g.GEAR, sides=7, sub=1, closed=True, tufts=False)
    hb.hands(m, bones, p, thumb_r=0.0158, thumb_tip=0.62, web=True)
    hb.boots(m, p, "leather_dark@DarkOiled", top=0.20, cuff=None)  # nóg pod suknią do ziemi nie widać
    # Włosy w dwóch zwojach przy uszach, w złotej siatce; przedziałek i pasma.
    for s in (1.0, -1.0):
        rx = g.interp(t, 1.685)[0]
        c = Vector((s * (rx + 0.020), 0.014, 1.686))
        for i, rr in enumerate((0.036, 0.022, 0.009)):
            loop = [c + Vector((s * 0.010 * i, math.cos(a) * rr, math.sin(a) * rr)) for a in (math.tau * j / 14 for j in range(15))]
            m.strap(loop, 0.022, 0.018, lambda q, s=s: Vector((s, 0, 0)), W_HEAD, "hair_ash", g.HEADGEAR, sub=1)
        for a in (0.0, math.pi / 3, -math.pi / 3):
            d = Vector((0, math.cos(a), math.sin(a)))
            m.strap([c - d * 0.052 + Vector((s * 0.012, 0, 0)), c + Vector((s * 0.040, 0, 0)), c + d * 0.052 + Vector((s * 0.012, 0, 0))],
                    0.005, 0.005, lambda q, s=s: Vector((s, 0, 0)), W_HEAD, "gold", g.HEADGEAR, STEEL, sub=1)
        for dz in (0.0, 0.016):
            m.strap([Vector((s * 0.004, -0.096, 1.790 + dz * 0.3)), Vector((s * 0.052, -0.080, 1.772 + dz)),
                     Vector((s * (rx + 0.012), -0.030, 1.735 + dz)), Vector((s * (rx + 0.022), 0.010, 1.714 + dz))],
                    0.020, 0.010, lambda q: Vector((q.x, q.y, q.z - 1.72)).normalized(), W_HEAD, "hair_ash", g.HEADGEAR, sub=3)
    k.locks(m, t, "hair_ash", 1.585)
    k.dome(m, t, [(1.762, 0.004), (1.795, 0.009), (1.824, 0.009), (1.842, 0.003)], "hair_ash", centre_y=0.004)
    a = parts.acc("veil")
    rx, ry, cy = g.interp(t, 1.790)
    crown = g.ring_z(1.792, rx + 0.014, ry + 0.014, cy, 32)
    a.strap(crown + crown[:1], 0.020, 0.010, lambda q: Vector((q.x, q.y, 0)).normalized(), W_HEAD, "gold", g.HEADGEAR, STEEL, sub=1)
    for i in range(-2, 3):
        ang = i * 0.38
        q = Vector(((rx + 0.022) * math.sin(ang), cy - (ry + 0.022) * math.cos(ang), 1.793))
        k.disc(a, q, (math.sin(ang), -math.cos(ang), 0.1), 0.010 if i else 0.014, "v_wine" if i % 2 else "gold", W_HEAD, STEEL,
               part=g.HEADGEAR)
    k.veil(a, t, "linen_white", 1.30)
    k.chain(a, [g.surf(table, z, math.radians(ang), 0.012) for z, ang in
                ((1.47, -30), (1.415, -14), (1.385, 0), (1.415, 14), (1.47, 30))], g.w_torso, "gold", 0.012)
    k.badge(a, table, 1.335, 0.0, 0.020, 0.060, field=True, n=8)
    a = parts.acc("mantle")
    k.cloak(a, "night", 0.10, 0.21, 0.38, "gold")
    k.neck_fur(a, 1.468, 0.190, 0.130, 0.055, 0.034, front_gap=40)
    path = k.ring_path(table, 1.19, 0.030, -20, 20, 8)
    k.chain(a, [path[0], g.surf(table, 1.05, 0.0, 0.040), g.surf(table, 0.95, 0.0, 0.085), g.surf(table, 0.70, 0.0, 0.135)],
            g.w_skirt, "gold", 0.020)
    return parts


# --- las ------------------------------------------------------------------------------------------------------

def build_knut(bones):
    """Drwal: barczysty, rudobrody, skórzany fartuch, topór za pasem."""
    p, parts, m = start("knut", 207)
    t = v.head(m, "hair_red", bald=False)
    v.short_hair(m, t, "hair_red", 1.632, 0.014, 1.772)
    k.shag(m, t, "hair_red", 1.640, n=22, grow=0.008)
    v.beard(m, t, "hair_red", 0.070, True, 1.608, spread=100.0)
    for i in range(11):  # kosmyki brody: gęste, zaokrąglone u dołu
        x = -0.050 + i * 0.010
        m.strap([Vector((x, -0.098 + abs(x) * 0.5, 1.598)), Vector((x * 1.10, -0.120 + abs(x) * 0.6, 1.566)),
                 Vector((x * 0.95, -0.106 + abs(x) * 0.5, 1.530 + abs(x) * 0.35))], 0.022, 0.016,
                lambda q: Vector((0, -1, 0)), W_HEAD, "hair_red", g.HEADGEAR, sub=2)
    table = hb.torso_table(p, 0.012)
    hb.torso(m, p, "earth", grow=0.010, sides=40, steps=24)
    k.collar_stand(m, "earth", 1.508, h=0.032, open_deg=46.0, trim="leather_dark")
    g.add_skirt(m, table, 1.03, 0.74, "earth", grow=0.012, flare=0.040, ragged=0.010, split_front=0.06)
    k.rolled_sleeves(m, "earth", to=0.49, grow=0.012)
    hb.hands(m, bones, p, thumb_r=0.0158, thumb_tip=0.62, web=True)
    k.bracers(m, "leather_dark@Patched", 0.63, 0.722)
    hose_boots(m, "hose", "leather@Patched", top=0.42)
    k.lacing(m, table, 1.28, 1.40, 3, 0.022, "leather_dark@Woven", 0.008)
    k.belt(m, table, "leather_dark@Worn", "iron", 0.075, 1.02, 0.046)
    k.belt_axe(m, table, -66.0)
    k.pouch(m, table, 112.0)
    a = parts.acc("apron")
    k.panel(a, table, [(1.38, 0.028), (1.24, 0.034), (1.08, 0.056), (0.92, 0.078), (0.74, 0.096), (0.54, 0.106)],
            "leather_mid@Patched", -40, 40, 14, trim="leather_dark@Worn", fold=0.004)
    for s in (1.0, -1.0):
        a.strap([g.surf(table, 1.38, math.radians(36) * s, 0.032), g.surf(table, 1.47, math.radians(50) * s, 0.030),
                 g.surf(table, 1.50, math.radians(110) * s, 0.024), g.surf(table, 1.36, math.radians(160) * s, 0.024),
                 g.surf(table, 1.08, math.radians(150) * s, 0.030)], 0.034, 0.012, g.surf_normal(table), g.w_torso,
                "leather_dark@Woven", g.GEAR, sub=3)
        for z in (1.36, 1.08):
            k.disc(a, g.surf(table, z, math.radians(34) * s, 0.040 if z > 1.2 else 0.066), (s * 0.5, -1, 0), 0.012, "iron", g.w_torso)
    k.belt(a, table, "leather_dark@Worn", "iron", 0.050, 1.02, 0.066, tail=False)
    a = parts.acc("fur")
    hb.torso(a, p, lambda c: "fur_brown" if (abs(c.x) > 0.075 or c.y > 0) else "earth", grow=0.030, z0=1.04, z1=1.50, sides=36)
    for s in (1, -1):
        k.fur_roll(a, [g.surf(table, z, math.radians(an) * s, 0.040) for z, an in ((1.49, 70), (1.40, 34), (1.22, 27), (1.06, 30))],
                   g.w_torso, 0.020, "fur_tip", "fur_tip")
    k.dome(a, t, [(1.750, 0.024), (1.790, 0.028), (1.830, 0.022), (1.858, 0.008)], "leather_mid@Suede")
    k.fur_roll(a, g.ring_z(1.756, 0.108, 0.128, 0.0, 24), W_HEAD, 0.022, "fur_brown", "fur_tip", g.HEADGEAR, sub=1, closed=True)
    return parts


def build_matr(bones):
    """Młody drwal: kaftan bez rękawów, dziana czapka, zwój liny, topór."""
    p, parts, m = start("matr", 208)
    t = v.head(m, "hair_auburn", bald=False)
    v.short_hair(m, t, "hair_auburn", 1.668, 0.006, 1.758)
    table = hb.torso_table(p, 0.012)
    hb.torso(m, p, "leaf", grow=0.009, sides=36, steps=22)
    k.rolled_sleeves(m, "leaf", to=0.52, grow=0.010)
    hb.torso(m, p, "leather@Worn", grow=0.024, z0=1.00, z1=1.485, sides=44, steps=20)
    for z in (1.485, 1.002):
        k.rim(m, k.ring_path(table, z, 0.016, n=30), g.w_torso, "leather_dark@Worn", g.BODY, 0.012)
    g.add_skirt(m, table, 1.03, 0.80, "leather@Worn", grow=0.026, flare=0.035, ragged=0.012, split_front=0.20)
    k.buttons(m, table, (1.14, 1.22, 1.30, 1.38), "bronze", grow=0.024)
    hb.hands(m, bones, p, thumb_r=0.0158, thumb_tip=0.62, web=True)
    k.bracers(m, "leather_dark@Worn", 0.62, 0.722)
    hose_boots(m, "earth", "leather_dark@Patched", top=0.40)
    k.belt(m, table, "leather_dark@Worn", "iron", 0.065, 1.02, 0.046)
    k.belt_axe(m, table, 68.0)
    k.collar_stand(m, "leaf", 1.518, h=0.045, open_deg=36)
    k.dome(m, t, [(1.742, 0.012), (1.770, 0.018), (1.810, 0.018), (1.845, 0.012), (1.868, 0.003)], "madder")
    roll = g.ring_z(1.750, 0.097, 0.117, 0.002, 30)
    k.rod(m, roll + roll[:2], 0.015, "madder", W_HEAD, g.HEADGEAR)
    a = parts.acc("rope")
    for i in range(5):
        off = 0.012 * (i % 3) - 0.012
        pts = [g.surf(table, z + off * 0.6, math.radians(an), 0.050 + 0.006 * (i % 2)) for z, an in
               ((1.495, 58), (1.43, 40), (1.30, 12), (1.16, -24), (1.07, -62), (1.10, -115), (1.27, -165), (1.43, 150),
                (1.50, 105), (1.495, 58))]
        k.rod(a, pts, 0.011, "rope_cloth", g.w_torso, sides=7)
    k.pouch(a, table, -112.0)
    a = parts.acc("pad")
    for s in (1,):  # skórzana nakładka na lewy bark do noszenia kłód
        rings = [[Vector((s * x, 0.050 + math.cos(an) * r, 1.446 + math.sin(an) * r))
                  for an in (math.radians(-20 + 220 * j / 10) for j in range(11))]
                 for x, r in ((0.11, 0.092), (0.17, 0.108), (0.25, 0.098), (0.30, 0.078))]
        wfn = lambda q: g.w_arm(q, "L")
        k.shell(a, rings, wfn, "leather_mid@Patched", g.GEAR, closed=False, trim="leather_dark@Worn", thick=0.012)
        a.strap([g.surf(table, z, math.radians(an), 0.040) for z, an in ((1.47, 62), (1.36, 20), (1.24, -26), (1.16, -70))],
                0.036, 0.012, g.surf_normal(table), g.w_torso, "leather_dark@Woven", g.GEAR, sub=4)
    k.neck_fur(a, 1.515, 0.140, 0.105, 0.05, 0.028, front_gap=60)
    return parts


def build_radek_smolarz(bones):
    """Smolarz: okopcony, w zgrzebnej opończy, z drągiem do mielerza i workiem węgla."""
    p, parts, m = start("radek_smolarz", 209)
    t = v.head(m, "hair_dark", bald=False)
    v.short_hair(m, t, "hair_dark", 1.645, 0.010, 1.764)
    v.beard(m, t, "hair_grey", 0.075, True, 1.606, spread=96.0)
    table = hb.torso_table(p, 0.016)
    hb.torso(m, p, "char_black", grow=0.016, sides=36, steps=22)
    k.pleated(m, table, 1.03, 0.52, "char_black", grow=0.016, flare=0.055, pleats=9, depth=0.070, split=0.05)
    k.sleeves(m, "char_black", grow=0.014, x1=0.69, wrinkle=0.24, fold=0.012, cuff="rope_cloth")
    hb.hands(m, bones, p, thumb_r=0.0158, thumb_tip=0.62, web=True)
    hose_boots(m, "habit_dark", "leather_dark@Patched", top=0.30, cuff=None)
    for s, name in ((1, "L"), (-1, "R")):  # onuce przewiązane rzemieniami
        wl = lambda q, n=name: g.w_leg(q, n)
        m.loft([hb.leg_ring(p, s, z, 0.016 + 0.004 * (i % 2), 16, 0.12) for i, z in
                enumerate((0.28, 0.32, 0.36, 0.40, 0.44, 0.48))], wl, "rope_cloth", g.GEAR)
        for z in (0.30, 0.38, 0.46):
            r = hb.leg_ring(p, s, z, 0.024, 16)
            m.strap(r + r[:1], 0.014, 0.008, lambda q, s=s: Vector((q.x - s * 0.09, q.y, 0)).normalized(), wl,
                    "leather_dark@Woven", g.GEAR, sub=1)
    k.cord(m, table, "rope_cloth", 1.02, knots=1)
    a = parts.acc("apron")
    k.panel(a, table, [(1.36, 0.026), (1.20, 0.034), (1.04, 0.056), (0.88, 0.078), (0.62, 0.096)], "leather_dark@Patched",
            -36, 36, 12, trim="leather_dark@Worn", fold=0.006)
    for s in (1.0, -1.0):
        a.strap([g.surf(table, 1.36, math.radians(33) * s, 0.030), g.surf(table, 1.49, math.radians(70) * s, 0.024),
                 g.surf(table, 1.44, math.radians(140) * s, 0.024)], 0.028, 0.010, g.surf_normal(table), g.w_torso,
                "rope_cloth", g.GEAR, sub=3)
    # Worek na plecach ze sznurem przez bark.
    for z, sx, sy, sz, y in ((1.20, 0.30, 0.17, 0.30, 0.215), (1.37, 0.20, 0.13, 0.12, 0.200)):
        a.blob((0.03, y, z), (sx, sy, sz), g.w_torso, "rope_cloth", g.GEAR, sides=18, power=0.75)
    a.strap([Vector((0.03, 0.20, 1.45)), Vector((0.14, 0.09, 1.52)), g.surf(table, 1.42, math.radians(32), 0.040),
             g.surf(table, 1.22, math.radians(62), 0.052), Vector((0.14, 0.17, 1.10))], 0.026, 0.020,
            lambda q: Vector((q.x * 0.5, q.y, 0.4)).normalized(), g.w_torso, "leather_dark@Woven", g.GEAR, sub=4)
    k.dome(a, t, [(1.750, 0.016), (1.788, 0.022), (1.826, 0.016), (1.848, 0.004)], "char_black")
    k.brim(a, 1.754, 0.096, 0.116, 0.026, 0.008, "char_black", wave=0.006)
    a = parts.acc("hood")
    g.add_hood(a, t, "habit_dark", "char_black", True)
    g.add_capelet(a, "habit_dark", z_bottom=1.38, width=0.92, neck=p.neck + 0.034, ragged=0.03, seed=21)
    a = parts.acc("poker")
    h, tip, d = k.staff(a, "R", 1.55, (0.14, -0.14), 0.020)
    k.rod(a, [tip, tip + Vector((0, -0.09, 0.02)), tip + Vector((0, -0.14, -0.03))], 0.017, "soot", h.wfn, radii=[0.020, 0.015, 0.006])
    h.done()
    return parts


# --- pola --------------------------------------------------------------------------------------------------

def build_biela(bones):
    """Rolniczka w chuście wiązanej pod brodą, z sierpem albo koszem."""
    p, parts, m = start("biela", 210)
    t = woman_head(m, "biela", "hair_wheat")
    table = hb.torso_table(p, 0.014)
    hb.torso(m, p, "linen_grey", grow=0.010, sides=30, steps=18)
    hb.torso(m, p, "leaf", grow=0.020, z0=1.02, z1=1.36, sides=36, steps=12)
    k.rim(m, k.ring_path(table, 1.36, 0.010, n=30), g.w_torso, "earth", g.BODY, 0.012)
    k.lacing(m, table, 1.10, 1.33, 5, 0.024, "leather_dark@Woven", 0.016)
    k.pleated(m, table, 1.05, 0.20, "madder", grow=0.016, flare=0.11, pleats=13, depth=0.080, hem="earth")
    k.rolled_sleeves(m, "linen_grey", to=0.52, grow=0.012)
    hb.hands(m, bones, p, thumb_r=0.0158, thumb_tip=0.62, web=True)
    shoes_under_gown(m, "leather@Patched", "earth")
    k.belt(m, table, "rope_cloth", "iron", 0.030, 1.045, 0.028, tail=False)
    k.scarf(m, t, "kerchief_blue", "nape")
    k.front_hair(m, t, "hair_wheat")
    k.braid(m, [(0.070, 0.050, 1.625), (0.088, -0.020, 1.560), (0.092, -0.108, 1.480), (0.088, -0.165, 1.400), (0.080, -0.185, 1.310)],
            "hair_wheat", 0.027)
    a = parts.acc("apron")
    k.panel(a, table, [(1.04, 0.044), (0.90, 0.074), (0.72, 0.104), (0.52, 0.128), (0.40, 0.140)], "linen_white", -42, 42, 14,
            trim="linen_grey", fold=0.007)
    k.panel(a, table, [(0.86, 0.090), (0.72, 0.114)], "linen_grey", 12, 34, 6)
    g.add_capelet(a, "forest", z_bottom=1.34, width=0.88, neck=0.086, ragged=0.02, seed=8)
    k.sickle(a, "R")
    a = parts.acc("basket")
    g.add_capelet(a, "woad", z_bottom=1.37, width=0.84, neck=0.082, ragged=0.012, seed=18)
    k.basket(a, "L", content="turnip")
    k.pouch(a, table, -70.0, 0.93)
    return parts


def build_sven(bones):
    """Stary rolnik w słomianym kapeluszu, z drewnianymi widłami."""
    p, parts, m = start("sven", 211)
    t = v.head(m, "hair_white", bald=False)
    v.short_hair(m, t, "hair_white", 1.640, 0.010, 1.758)
    k.shag(m, t, "hair_white", 1.615, n=18)
    table = hb.torso_table(p, 0.016)
    hb.torso(m, p, "linen_white", grow=0.016, sides=36, steps=22)
    k.pleated(m, table, 1.03, 0.60, "linen_white", grow=0.016, flare=0.050, pleats=10, depth=0.060, split=0.05)
    k.sleeves(m, "linen_white", grow=0.016, x1=0.70, wrinkle=0.24, fold=0.012, cuff="linen_grey")
    hb.hands(m, bones, p, thumb_r=0.0158, thumb_tip=0.62, web=True)
    hose_boots(m, "earth", "leather@Patched", top=0.24, cuff=None)
    for s, name in ((1, "L"), (-1, "R")):
        wl = lambda q, n=name: g.w_leg(q, n)
        m.loft([hb.leg_ring(p, s, z, 0.014 + 0.005 * (i % 2), 16, 0.10) for i, z in
                enumerate((0.22, 0.27, 0.32, 0.37, 0.42, 0.47))], wl, "rope_cloth", g.GEAR)
        for z0 in (0.24, 0.34):
            pts = [hb.leg_ring(p, s, z0 + 0.10 * j / 8, 0.024, 16)[(j * 2) % 16] for j in range(9)]
            m.strap(pts, 0.012, 0.007, lambda q, s=s: Vector((q.x - s * 0.09, q.y, 0)).normalized(), wl,
                    "leather_dark@Woven", g.GEAR, sub=1)
    k.collar_stand(m, "linen_grey", 1.516, h=0.035, open_deg=34)
    k.cord(m, table, "rope_cloth", 1.02, knots=1)
    k.dome(m, t, [(1.752, 0.016), (1.790, 0.020), (1.826, 0.016), (1.852, 0.008)], "straw")
    k.brim(m, 1.756, 0.096, 0.116, 0.135, 0.040, "straw", wave=0.010)
    for z, gr in ((1.760, 0.024), (1.772, 0.025)):
        rx, ry, cy = g.interp(t, z)
        ring = g.ring_z(z, rx + gr, ry + gr, cy, 28)
        m.strap(ring + ring[:1], 0.014, 0.008, lambda q: Vector((q.x, q.y, 0)).normalized(), W_HEAD, "earth", g.HEADGEAR, sub=1)
    a = parts.acc("fork")
    k.pitchfork(a, "R")
    k.pouch(a, table, 66.0, 0.94, (0.11, 0.06, 0.12), "rope_cloth", 0.06)
    a = parts.acc("vest")
    hb.torso(a, p, lambda c: "leather_mid@Patched" if (abs(c.x) > 0.060 or c.y > 0) else "linen_white", grow=0.030,
             z0=1.04, z1=1.485, sides=44)
    for s in (1, -1):
        k.rim(a, [g.surf(table, z, math.radians(an) * s, 0.022) for z, an in ((1.485, 40), (1.36, 22), (1.20, 25), (1.045, 28))],
              g.w_torso, "leather_dark@Worn", g.BODY, 0.014)
    h, tip, d = k.staff(a, "R", 1.30, (0.12, -0.14), 0.018)
    k.rod(a, [tip, tip + Vector((0, -0.02, 0.05)), tip + Vector((0, -0.08, 0.06))], 0.018, "wood", h.wfn)
    h.done()
    return parts


def build_leif(bones):
    """Chłopak od kóz: za duża, łatana koszula, futrzana kamizela, kij."""
    p, parts, m = start("leif", 212)
    t = v.head(m, "hair_sand", bald=False)
    v.short_hair(m, t, "hair_sand", 1.650, 0.014, 1.778)
    k.shag(m, t, "hair_sand", 1.670, n=22, grow=0.009)
    table = hb.torso_table(p, 0.020)
    hb.torso(m, p, "woad", grow=0.020, sides=36, steps=22)
    g.add_skirt(m, table, 1.03, 0.66, "woad", grow=0.020, flare=0.055, ragged=0.028, split_front=0.04)
    k.sleeves(m, "woad", grow=0.018, x1=0.66, wrinkle=0.30, fold=0.014, cuff="woad", cuff_w=0.06)
    g.add_elbow_patches(m, [(x, hb.arm_radius(p, x, 0.022)) for x in (0.38, 0.41, 0.46, 0.50)], "rope_cloth")
    hb.hands(m, bones, p, thumb_r=0.0158, thumb_tip=0.62, web=True)
    hose_boots(m, "earth", "leather@Patched", top=0.24, cuff=None)
    for s, name in ((1, "L"), (-1, "R")):
        g.add_band_leg(m, s, 0.52, 0.07, "rope_cloth", p.leg, 0.016)
    k.collar_stand(m, "linen_grey", 1.512, h=0.03, open_deg=40)
    k.cord(m, table, "rope_cloth", 1.02, knots=1)
    k.panel(m, table, [(0.94, 0.052), (0.80, 0.066)], "earth", 20, 48, 6)
    a = parts.acc("vest")
    hb.torso(a, p, lambda c: "fur_grey" if (abs(c.x) > 0.055 or c.y > 0) else "woad", grow=0.034, z0=1.04, z1=1.48, sides=44)
    for s in (1, -1):
        k.fur_roll(a, [g.surf(table, z, math.radians(an) * s, 0.024) for z, an in ((1.485, 52), (1.36, 24), (1.20, 25), (1.05, 28))],
                   g.w_torso, 0.018, "fur_white", "fur_white")
    h, tip, d = k.staff(a, "R", 1.62, (0.14, -0.14), 0.017)
    k.rod(a, [tip, tip + Vector((-0.02, -0.02, 0.07)), tip + Vector((-0.09, -0.02, 0.06)), tip + Vector((-0.10, -0.02, 0.0))],
          0.015, "wood", h.wfn)
    h.done()
    k.pouch(a, table, 70.0, 0.93, (0.12, 0.07, 0.13), "rope_cloth", 0.065)
    a.strap([g.surf(table, z, math.radians(an), 0.046) for z, an in ((1.47, -55), (1.34, -24), (1.22, 8), (1.10, 40), (1.01, 68))],
            0.026, 0.012, g.surf_normal(table), g.w_torso, "leather@Worn", g.GEAR, sub=4)
    a = parts.acc("cap")
    k.dome(a, t, [(1.754, 0.026), (1.795, 0.030), (1.835, 0.022), (1.866, 0.008)], "earth")
    k.brim(a, 1.758, 0.106, 0.126, 0.018, 0.004, "earth")
    g.add_capelet(a, "forest", z_bottom=1.38, width=0.86, neck=0.082, ragged=0.03, seed=33)
    return parts


# --- klasztor ----------------------------------------------------------------------------------------------

def habit(m, bones, col, hem=None, z0=0.10, wide=0.060, pleats=12):
    """Habit: tułów, poła w głębokich fałdach do kostek, szerokie rękawy."""
    p = k.cur()
    table = hb.torso_table(p, 0.020)
    hb.torso(m, p, col, grow=0.020, sides=30, steps=18)
    k.pleated(m, table, 1.04, z0, col, grow=0.022, flare=0.10, pleats=pleats, depth=0.085, steps=13, hem=hem)
    k.sleeves(m, col, grow=0.014, x1=0.50, wrinkle=0.16, fold=0.012)
    r = hb.arm_radius(p, 0.48, 0.016)
    k.arm_tube(m, [(0.40, r), (0.50, r + 0.012), (0.60, r + wide * 0.55), (0.67, r + wide * 0.75), (0.705, r + wide * 0.8)],
               col, droop=0.090, edges=(False, True), trim=hem or col, sides=16, wrinkle=0.10)
    k.sleeves(m, "habit_dark", grow=0.002, x0=0.54, x1=0.735, wrinkle=0.1, fold=0.006, cuff="habit_dark", cuff_w=0.035)
    hb.hands(m, bones, p, thumb_r=0.0158, thumb_tip=0.62, web=True)
    shoes_under_gown(m, "leather@Worn", "habit_dark")
    return table


def build_vojt(bones):
    """Opat: tonsura, ciemny habit, szkaplerz, kaptur na plecach, księga albo laska."""
    p, parts, m = start("vojt", 213)
    t = v.head(m, "hair_white", bald=True)
    k.tonsure(m, t, "hair_white")
    table = habit(m, bones, "habit_dark", hem="habit_dark", wide=0.075)
    k.scapular(m, table, "v_black", 0.30, 0.120, 0.042, trim="v_gold")
    k.cowl(m, "habit_dark", False, t, z_bottom=1.35)
    k.band(m, table, 1.03, 0.070, "v_black", 0.056)
    k.cord(m, table, "rope_cloth", 1.02, knots=3, grow=0.070)
    k.badge(m, table, 1.215, 0.0, 0.047, 0.150, field=True)
    a = parts.acc("book")
    k.book(a, "L", col="leather@Worn", size=(0.062, 0.21, 0.27))
    k.pouch(a, table, -72.0, 0.93, (0.085, 0.055, 0.095), "leather_mid@Worn", 0.095)
    a = parts.acc("cane")
    h, tip, d = k.staff(a, "R", 1.12, (0.10, -0.12), 0.019)
    a.blob(tip + d * 0.02, (0.052, 0.052, 0.060), h.wfn, "wood", g.GEAR, sides=12, power=0.9)
    h.done()
    return parts


def build_einar(bones):
    """Nowicjusz: szarobury habit ze sznurem, tonsura albo kaptur; z księgami albo miotłą."""
    p, parts, m = start("einar", 214)
    t = v.head(m, "hair_brown", bald=True)
    table = habit(m, bones, "habit_grey", hem="habit", wide=0.040, pleats=11)
    k.cord(m, table, "linen_white", 1.02, knots=2, grow=0.036)
    a = parts.acc("books")
    k.tonsure(a, t, "hair_brown", 1.650, 0.016)
    k.cowl(a, "habit_grey", False, t, z_bottom=1.38)
    k.book(a, "L", col="leather_dark@Worn", size=(0.055, 0.17, 0.22))
    k.book(a, "L", col="leather@Suede", size=(0.02, 0.19, 0.24))
    a = parts.acc("broom")
    k.cowl(a, "habit_grey", True, t, z_bottom=1.38)
    for i in range(6):  # grzywka pod kapturem
        x = -0.040 + i * 0.016
        rx, ry, cy = g.interp(t, 1.752)
        a.strap([Vector((x, cy - ry + 0.002, 1.772)), Vector((x + 0.006, cy - ry - 0.010, 1.748))], 0.016, 0.008,
                lambda q: Vector((0, -1, 0)), W_HEAD, "hair_brown", g.HEADGEAR, sub=2)
    h, tip, d = k.staff(a, "R", 1.38, (0.13, -0.14), 0.017)
    low = h.palm - d * ((h.palm.z - 0.20) / d.z)
    for i in range(26):  # wiechcie z witek
        an = i * 2.4
        off = Vector((math.cos(an), math.sin(an), 0)) * (0.02 + 0.05 * (i % 4) / 3)
        k.rod(a, [low + off * 0.3 + Vector((0, 0, 0.06)), Vector((low.x + off.x * 1.6, low.y + off.y * 1.6, 0.012))], 0.004,
              "straw", h.wfn, sides=4)
    k.rod(a, [low + Vector((0, 0, 0.02)), low + Vector((0, 0, 0.06))], 0.030, "rope_cloth", h.wfn)
    h.done()
    return parts


def build_haldor(bones):
    """Zielarz: zielonkawy habit, skórzany fartuch z kieszeniami, wiązki ziół, torba."""
    p, parts, m = start("haldor", 215)
    t = v.head(m, "hair_grey", bald=True)
    k.tonsure(m, t, "hair_grey", 1.645, 0.010)
    v.beard(m, t, "hair_grey", 0.115, True, 1.606, spread=88.0)
    for i in range(7):
        x = -0.036 + i * 0.012
        m.strap([Vector((x, -0.100 + abs(x) * 0.5, 1.592)), Vector((x * 0.9, -0.122 + abs(x) * 0.5, 1.540)),
                 Vector((x * 0.5, -0.130 + abs(x) * 0.4, 1.480 + abs(x)))], 0.016, 0.011, lambda q: Vector((0, -1, 0)), W_HEAD,
                "hair_white" if i % 2 else "hair_grey", g.HEADGEAR, sub=3)
    table = habit(m, bones, "habit_green", hem="habit_dark", wide=0.050)
    k.cowl(m, "habit_green", False, t, z_bottom=1.36)
    k.panel(m, table, [(1.05, 0.060), (0.90, 0.092), (0.72, 0.118), (0.52, 0.132)], "leather@Patched", -44, 44, 14,
            trim="leather_dark@Worn", fold=0.004)
    for a0 in (-36, 6):
        k.panel(m, table, [(0.86, 0.112), (0.72, 0.134), (0.66, 0.138)], "leather_mid@Worn", a0, a0 + 30, 7, trim="leather_dark@Worn")
    k.belt(m, table, "leather_dark@Woven", "bronze", 0.050, 1.035, 0.070)
    # Wiązki ziół u pasa i torba na ukos.
    for an, sd in ((-58, 0.3), (52, 1.7)):
        k.herbs(m, g.surf(table, 0.99, math.radians(an), 0.115), g.w_skirt, 7, 0.17, sd)
    m.strap([g.surf(table, z, math.radians(an), 0.055) for z, an in ((1.47, 55), (1.34, 24), (1.22, -8), (1.10, -40), (1.01, -72))],
            0.034, 0.012, g.surf_normal(table), g.w_torso, "leather@Worn", g.GEAR, sub=4)
    k.pouch(m, table, -92.0, 0.90, (0.17, 0.08, 0.17), "leather@Suede", 0.105)
    k.badge(m, table, 1.235, 19.0, 0.045, 0.110, field=True, rim_col="leather_dark")
    a = parts.acc("herbs")
    h = k.Held(a, "L")
    k.herbs(a, h.palm + Vector((0, -0.012, -0.01)), h.wfn, 9, 0.26, 0.9)
    h.done()
    a = parts.acc("mortar")
    h = k.Held(a, "L")
    c = h.palm + Vector((0.02, -0.03, -0.01))
    rings = [[c + Vector((math.cos(an) * r, math.sin(an) * r, z)) for an in (math.tau * i / 16 for i in range(16))]
             for z, r in ((-0.075, 0.042), (-0.062, 0.052), (-0.02, 0.062), (0.035, 0.078), (0.045, 0.082))]
    a.loft(rings, h.wfn, "wood", g.GEAR, cap0=True)
    k.rim(a, rings[-1] + rings[-1][:1], h.wfn, "wood", g.GEAR, 0.012)
    k.rod(a, [c + Vector((-0.02, 0, -0.01)), c + Vector((0.055, -0.02, 0.11))], 0.014, "wood", h.wfn, radii=[0.024, 0.012])
    h.done()
    k.dome(a, t, [(1.766, 0.012), (1.800, 0.016), (1.834, 0.010), (1.850, 0.002)], "habit_dark")
    return parts


def build_prokop(bones):
    """Skryba i bibliotekarz (świecki): długa suknia, czepek pisarski, okulary nitowane, księga albo zwój."""
    p, parts, m = start("prokop", 216)
    t = v.head(m, "hair_brown", bald=False)
    v.short_hair(m, t, "hair_brown", 1.650, 0.008, 1.762)
    table = hb.torso_table(p, 0.016)
    hb.torso(m, p, "scribe", grow=0.016, sides=36, steps=22)
    k.pleated(m, table, 1.04, 0.20, "scribe", grow=0.016, flare=0.085, pleats=12, depth=0.075, steps=20, hem="night")
    k.sleeves(m, "scribe", grow=0.014, x1=0.722, wrinkle=0.18, fold=0.012)
    k.sleeves(m, "v_black", grow=0.019, x0=0.53, x1=0.718, wrinkle=0.04, fold=0.0, cuff="leather_dark@Woven", cuff_w=0.022)
    hb.hands(m, bones, p, thumb_r=0.0158, thumb_tip=0.62, web=True)
    shoes_under_gown(m, "leather_dark@Worn", "hose")
    k.collar_stand(m, "linen_white", 1.520, h=0.045, open_deg=16)
    g.add_capelet(m, "night", z_bottom=1.38, width=0.82, neck=p.neck + 0.026, ragged=0.002, seed=2)
    k.buttons(m, table, (1.14, 1.20, 1.26, 1.32), "bronze", grow=0.005)
    k.belt(m, table, "leather_dark@Woven", "bronze", 0.042, 1.03, 0.030)
    k.coif(m, t, "linen_grey", open_deg=80, grow=0.010, neck_to=1.62)
    k.dome(m, t, [(1.764, 0.016), (1.802, 0.022), (1.838, 0.018), (1.858, 0.005)], "v_black", centre_y=0.006)
    # Kałamarz i pióra u pasa.
    q = g.surf(table, 0.99, math.radians(-58), 0.095)
    m.blob(q, (0.045, 0.045, 0.055), g.w_skirt, "leather_dark@Worn", g.GEAR, sides=10)
    for dx in (-0.012, 0.012):
        k.rod(m, [q + Vector((dx, 0, 0.02)), q + Vector((dx * 2.5, -0.02, 0.17))], 0.006, "linen_white", g.w_skirt, radii=[0.003, 0.009])
    k.pouch(m, table, 66.0, 0.95)
    a = parts.acc("book")
    k.spectacles(a)
    k.book(a, "L", col="leather@Suede", size=(0.050, 0.18, 0.24))
    a = parts.acc("scroll")
    h = k.Held(a, "R")
    c = h.palm + Vector((0, -0.01, -0.01))
    k.rod(a, [c + Vector((0, -0.17, 0)), c + Vector((0, 0.11, 0))], 0.026, "parchment", h.wfn, sides=12)
    for y in (-0.17, 0.11):
        k.rod(a, [c + Vector((0, y - 0.03, 0)), c + Vector((0, y + 0.03, 0))], 0.010, "wood", h.wfn)
    h.done()
    return parts


def build_ulf(bones):
    """Kucharz klasztorny: brzuchaty, podwinięte rękawy, czepek, fartuch, chochla."""
    p, parts, m = start("ulf", 217)
    t = v.head(m, "hair_red", bald=True)
    for s in (1.0, -1.0):  # bokobrody i wąsik
        rx, ry, cy = g.interp(t, 1.68)
        m.strap([Vector((s * (rx + 0.002), -0.020, 1.730)), Vector((s * (rx + 0.004), -0.030, 1.680)),
                 Vector((s * (rx - 0.006), -0.048, 1.632))], 0.026, 0.009, lambda q, s=s: Vector((s, -0.3, 0)).normalized(),
                W_HEAD, "hair_red", g.HEADGEAR, sub=3)
    table = hb.torso_table(p, 0.012)
    hb.torso(m, p, "rust", grow=0.012, sides=40, steps=26)
    g.add_skirt(m, table, 1.03, 0.68, "rust", grow=0.014, flare=0.045, ragged=0.006, split_front=0.04)
    k.rolled_sleeves(m, "rust", to=0.50, grow=0.012)
    hb.hands(m, bones, p, thumb_r=0.0158, thumb_tip=0.62, web=True)
    hose_boots(m, "hose", "leather@Patched", top=0.26, cuff="leather_dark@Worn")
    k.collar_stand(m, "linen_grey", 1.514, h=0.035, open_deg=40)
    k.belt(m, table, "leather_dark@Worn", "iron", 0.052, 1.02, 0.026)
    k.coif(m, t, "linen_white", open_deg=84, grow=0.009, neck_to=1.625)
    k.dome(m, t, [(1.768, 0.020), (1.812, 0.030), (1.848, 0.026), (1.866, 0.008)], "linen_white", centre_y=0.008)
    a = parts.acc("apron")
    k.panel(a, table, [(1.36, 0.022), (1.22, 0.028), (1.08, 0.038), (0.92, 0.072), (0.72, 0.100), (0.52, 0.112), (0.42, 0.118)],
            "linen_white", -46, 46, 16, trim="linen_grey", fold=0.006)
    for s in (1.0, -1.0):
        a.strap([g.surf(table, 1.36, math.radians(42) * s, 0.026), g.surf(table, 1.49, math.radians(80) * s, 0.022),
                 g.surf(table, 1.47, math.radians(150) * s, 0.020)], 0.022, 0.009, g.surf_normal(table), g.w_torso,
                "linen_grey", g.GEAR, sub=3)
    k.belt(a, table, "linen_grey", "iron", 0.032, 1.04, 0.052, tail=False)
    # Ścierka na ramieniu.
    rows = [[Vector((x, cy + 0.012 * math.sin(i * 1.7), z)) for i, x in enumerate((0.095, 0.130, 0.165, 0.195))]
            for cy, z in ((-0.165, 1.25), (-0.150, 1.38), (-0.085, 1.505), (0.020, 1.548), (0.130, 1.50), (0.165, 1.36))]
    k.shell(a, rows, g.w_torso, "linen_grey", g.GEAR, closed=False, trim="madder", thick=0.009)
    k.ladle(a, "R")
    a = parts.acc("smock")
    k.panel(a, table, [(1.10, 0.040), (0.92, 0.072), (0.70, 0.100), (0.55, 0.108)], "leather@Worn", -52, 52, 16,
            trim="leather_dark@Worn", fold=0.005)
    k.pouch(a, table, 62.0, 0.90, (0.12, 0.07, 0.13), "leather_mid@Patched", 0.095)
    k.herbs(a, g.surf(table, 0.99, math.radians(-64), 0.085), g.w_skirt, 9, 0.14, 2.2)
    k.ladle(a, "R")
    return parts


BUILDERS = {
    "torsten": build_torsten, "alstr": build_alstr, "hyn": build_hyn, "vit": build_vit, "astrid": build_astrid,
    "hajib": build_hajib, "sigrid": build_sigrid, "knut": build_knut, "matr": build_matr,
    "radek_smolarz": build_radek_smolarz, "biela": build_biela, "sven": build_sven, "leif": build_leif,
    "vojt": build_vojt, "einar": build_einar, "haldor": build_haldor, "prokop": build_prokop, "ulf": build_ulf,
}
KNIGHTS = ("torsten", "hyn", "vit")


def merged(parts, names: list):
    """Jedna siatka wariantu: ciało i dodatki bez przelepiania w bryłę (warstwy zostają warstwami)."""
    out = g.Mesh(parts.seed)
    out.face = parts.meshes["Body"].face
    for name in names:
        src = parts.meshes[name]
        base = len(out.verts)
        out.verts += [p.copy() for p in src.verts]
        out.weights += src.weights
        out.parts += src.parts
        out.faces += [([base + i for i in idx], colour, mat, uvs) for idx, colour, mat, uvs in src.faces]
        out.hard += src.hard
    return out


def export(kind: str, variants: list):
    import bpy
    arm, bones = g.load_rig()
    mats = {}

    def mat(n):
        if n not in mats:
            mats[n] = g.make_material(n, False)
        return mats[n]

    parts = BUILDERS[kind](bones)
    v._hunch_torso(parts, PRESETS[kind])  # bez dłoni: kości zostają w miejscu
    objs = []
    for i, variant in enumerate(variants):
        obj = merged(parts, ["Body"] + ["Acc_" + n for n in variant.get("parts", [])]).to_object("Var_%d" % i, arm, mat)
        hb.weather([obj], ao_strength=0.55, wear=0.16, mud=0.45 if kind in ("hajib", "sigrid") else 0.9,
                   seed=float(parts.seed))
        objs.append(obj)
        tris = sum(len(p.vertices) - 2 for p in obj.data.polygons)
        limit = BUDGET_KNIGHT if kind in KNIGHTS else BUDGET
        print("TRIS %s Var_%d %d%s" % (kind, i, tris, "  PONAD LIMIT %d" % limit if tris > limit else ""))
    os.makedirs(g.OUT_DIR, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=os.path.join(g.OUT_DIR, kind + ".glb"), export_format="GLB",
                              export_animations=False, export_skins=True, export_yup=True, export_apply=False,
                              export_vertex_color="MATERIAL", export_all_influences=False, export_tangents=True)
    retarget_import(os.path.join(g.OUT_DIR, kind + ".glb"))


def retarget_import(path: str):
    """Ustawienia importu jak u mieszkańców: kości DEF-* przemianowane na szkielet riga (inaczej strój się rozsypuje)."""
    params = ('nodes/apply_root_scale=true\nnodes/root_scale=1.0\nmeshes/ensure_tangents=true\nmeshes/generate_lods=true\n'
              'skins/use_named_skins=true\nanimation/import=false\n'
              '_subresources={\n"nodes": {\n"PATH:Rig/Skeleton3D": {\n'
              '"retarget/bone_map": Resource("res://assets/retarget/quaternius_ual1_bone_map.tres")\n}\n}\n}\n')
    target = path + ".import"
    if not os.path.exists(target):
        with open(target, "w", encoding="utf-8") as f:
            f.write('[remap]\n\nimporter="scene"\ntype="PackedScene"\n\n[params]\n\n' + params)
        return
    with open(target, encoding="utf-8") as f:
        text = f.read()
    if "retarget/bone_map" in text:
        return
    block = params[params.index("_subresources="):].rstrip("\n")
    text = text.replace("_subresources={}", block).replace("animation/import=true", "animation/import=false")
    with open(target, "w", encoding="utf-8") as f:
        f.write(text)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    only = argv[argv.index("--only") + 1].split(",") if "--only" in argv else list(BUILDERS)
    with open(os.path.join(g.ROOT, "data/npc_villagers.json"), encoding="utf-8") as f:
        folk = json.load(f)["folk"]
    k.load_poses(g.RIG_PATH, ["Idle"])
    for kind in only:
        export(kind, folk[kind]["variants"])


if __name__ == "__main__":
    main()
