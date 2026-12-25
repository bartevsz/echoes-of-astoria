"""Klipy uskoku (unik, uwaga G4 z 23.12): assets/models/evade_clips.glb.

Uruchomienie: blender -b --python assets/blender/generate_evade_clips.py
Używa narzędzi z generate_stage1a_assets.py (ten sam rig UAL 1, IK nóg i kontrola QA), ale zapisuje wyłącznie własny
plik: nie przebudowuje broni, character_rig_clips.glb, behaviour_clips.json ani anim_map.json.

Fazy: ugięcie i dociążenie nogi odbicia -> odbicie -> niski lot (biodra prowadzą, tułów pochylony w stronę ruchu)
-> lądowanie na drugiej nodze z ugięciem kolana -> dostawienie nogi -> powrót do gardy.
W prawo: odbicie lewą, lądowanie na prawej; w lewo odwrotnie; w przód i w tył oba warianty (PushL / PushR).
Ciało jest ustawiane w świecie, a kapsuła jedzie dokładnie tą samą krzywą co LocomotionState.evade_speed_at,
więc stopa odbicia i stopa lądowania stoją w miejscu. Zmiana krzywej, czasu albo dystansu wymaga przebudowy klipów.
Ręce w grze pochodzą z postawy broni (CharacterAnimator._build_evade_clip); w pliku są w gardzie miecza 1H.
"""
import json
import os
import shutil
import sys
import tempfile

import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import generate_stage1a_assets as g  # noqa: E402

FPS = 60
# Krzywa ruchu: te same liczby co data/combat_feel.json "dodge" i locomotion_state.gd (B266).
DIST = 3.4          # m
MOVE_F = 30         # klatki ruchu kapsuły (0,50 s)
PUSH_END = 0.24
LAND_START = 0.72
END_F = 40          # klatki całego klipu; po MOVE_F tylko dostawienie nogi i powrót do gardy
F_OFF = 6.0         # stopa odbicia odrywa się od ziemi
F_LAND = 21.0       # stopa lądowania dotyka ziemi
F_CATCH = 32.0      # druga stopa na miejscu

REACH_PUSH = 0.56   # m, kostka za biodrami w chwili oderwania
REACH = 0.62        # m, kostka przed biodrami przy lądowaniu (przód, tył)

OUT = os.path.join(g.MODELS_DIR, "evade_clips.glb")
NAMES = {}


def travel(f):
    """Droga kapsuły [m] po f klatkach: liniowy rozpęd, stała prędkość w locie, liniowe hamowanie."""
    u = min(max(f / float(MOVE_F), 0.0), 1.0)
    a, b = PUSH_END, LAND_START
    n = 0.5 + 0.5 * (b - a)
    if u < a:
        s = u * u / (2.0 * a)
    elif u < b:
        s = a * 0.5 + (u - a)
    else:
        s = a * 0.5 + (b - a) + (1.0 - b) * 0.5 - (1.0 - u) ** 2 / (2.0 * (1.0 - b))
    return DIST * s / n


def curve(keys, f):
    """Gładka krzywa przez klucze [(klatka, wartość)] (Hermite, pochodna z sąsiadów, płasko na końcach)."""
    if f <= keys[0][0]:
        return keys[0][1]
    if f >= keys[-1][0]:
        return keys[-1][1]
    i = 0
    while keys[i + 1][0] < f:
        i += 1

    def slope(k):
        if k == 0 or k == len(keys) - 1:
            return 0.0
        l, m, r = keys[k - 1], keys[k], keys[k + 1]
        d0 = (m[1] - l[1]) / (m[0] - l[0])
        d1 = (r[1] - m[1]) / (r[0] - m[0])
        return 0.0 if d0 * d1 <= 0.0 else 2.0 * d0 * d1 / (d0 + d1)
    (x0, y0), (x1, y1) = keys[i], keys[i + 1]
    h = x1 - x0
    t = (f - x0) / h
    return ((1 + 2 * t) * (1 - t) ** 2 * y0 + t * (1 - t) ** 2 * h * slope(i)
            + t * t * (3 - 2 * t) * y1 + t * t * (t - 1) * h * slope(i + 1))


def beh_evade(B):
    V = B.V
    rest = B.probe("sword_1h", {})
    foot0 = {sd: rest["DEF-foot." + sd].copy() for sd in "LR"}
    print("EVADE stopy L %s P %s, noga %.3f, biodra %s, udo P %s" % (
        [round(c, 3) for c in foot0["L"]], [round(c, 3) for c in foot0["R"]], B.leg_len["L"],
        [round(c, 3) for c in rest["DEF-hips"]], [round(c, 3) for c in rest["DEF-shin.R"]]))

    def dodge(name, d, push):
        dv = V(d)
        land = "R" if push == "L" else "L"
        side = dv.x            # +1 w prawo, -1 w lewo
        fwd = -dv.z            # +1 w przód, -1 w tył
        ps = -1.0 if push == "L" else 1.0   # strona nogi odbicia
        # Położenie stopy wzdłuż ruchu względem kapsuły (0 = miejsce w gardzie), wysokość i przetoczenie.
        # W przód i w tył garda ma jedną stopę przed biodrami, drugą za nimi: chwila oderwania stopy odbicia i długość
        # wykroku wynikają z zasięgu nogi liczonego od bioder, a końcowe dostawienie (F_CATCH..END_F) przestawia
        # stopę lądowania na miejsce w gardzie (ex).
        hip0 = rest["DEF-hips"].dot(dv)
        off = F_OFF
        ap = al = ex = 0.0
        if fwd:
            ap, al = foot0[push].dot(dv) - hip0, foot0[land].dot(dv) - hip0
            off = 4.0
            while off < 9.0 and travel(off) + 0.09 - ap < REACH_PUSH:
                off += 0.25
            ex = min(max(REACH - (DIST - travel(F_LAND)) - al, -0.24), 0.24)
        rel_land = DIST - travel(F_LAND) + ex
        push_rel = [(off, -travel(off)), (off + 3, -0.52), (15, -0.36), (F_LAND, -0.40), (27, -0.22), (F_CATCH, 0.0)]
        land_rel = [(1.5, -travel(1.5)), (off, 0.16), (14, 0.42), (F_LAND, rel_land)]
        if fwd:
            push_rel = [(off, -travel(off)), (off + 3, -0.66 - ap), (15, -0.52 - ap), (F_LAND, -0.50 - ap), (27, -0.24 - ap), (F_CATCH, 0.0)]
            land_rel = [(1.5, -travel(1.5)), (off, 0.24 - al), (13, 0.50 - al), (F_LAND, rel_land)]
        push_y = [(off, 0.0), (13, 0.11 if side else 0.15), (F_LAND, 0.10), (27, 0.085), (29.5, 0.045), (F_CATCH, 0.0)]
        land_y = [(1.5, 0.0), (off, 0.09 if side else 0.15), (12, 0.13 if side else 0.17), (17, 0.09), (F_LAND, 0.0)]
        print("EVADE %s: odbicie do klatki %.2f, wykrok %.2f, dostawienie %.2f" % (name, off, rel_land, ex))

        def layer(f, p):
            p = dict(p)
            s = travel(f)
            root = dv * s
            feet = {}
            if f <= off:
                feet[push] = foot0[push].copy()
            else:
                feet[push] = foot0[push] + dv * (s + curve(push_rel, f)) + V((0.0, curve(push_y, f), 0.0))
            if f <= 1.5:
                feet[land] = foot0[land].copy()
            elif f < F_LAND:
                feet[land] = foot0[land] + dv * (s + curve(land_rel, f)) + V((0.0, curve(land_y, f), 0.0))
            else:
                k = curve([(F_CATCH - 1, 1.0), (END_F - 1, 0.0)], f)
                feet[land] = foot0[land] + dv * (DIST + ex * k) + V((0.0, abs(ex) * 0.7 * k * (1.0 - k), 0.0))
            for sd in "LR":
                p["foot_" + sd] = tuple(feet[sd])
            # Pięta w górę przy odbiciu; lądowanie: w przód na pięcie, w tył i w bok na śródstopiu.
            p["froll_" + push] = curve([(1, 0.0), (off, 44.0 if fwd >= 0 else 30.0), (15, 26.0), (26, 16.0), (F_CATCH, 0.0)], f)
            p["froll_" + land] = curve([(1.5, 0.0), (6, 14.0), (15, 4.0 if fwd <= 0 else -8.0),
                                        (F_LAND, -14.0 if fwd > 0 else (22.0 if fwd < 0 else 9.0)), (F_LAND + 3, 0.0)], f)
            # Biodra: krótki przysiad na nodze odbicia, wyprzedzają tułów w locie, przysiad po lądowaniu.
            lead = curve([(0, 0.0), (2, -0.01), (off, 0.09), (15, 0.17), (F_LAND, 0.17), (27, 0.09), (34, 0.02), (END_F, 0.0)], f)
            hy = curve([(0, 0.0), (0.6 * off, -0.065), (off, -0.09), (14, 0.0), (F_LAND, -0.10), (26, -0.175), (33, -0.065), (END_F, 0.0)], f)
            shift = curve([(0, 0.0), (3, 0.03), (off, 0.02), (15, 0.0), (END_F, 0.0)], f) * ps
            shift += curve([(15, 0.0), (F_LAND, 0.02), (26, 0.035), (END_F, 0.0)], f) * -ps
            p["hips"] = tuple(root + dv * lead + V((0.0 if side else shift, hy, 0.0)))
            tilt = curve([(0, 0.0), (0.6 * off, 8.0), (off + 1, 17.0), (15, 13.0), (F_LAND, 3.0), (26, -5.0), (33, 1.0), (END_F, 0.0)], f)
            crouch = curve([(0, 0.0), (0.7 * off, 5.0), (off + 1, 3.0), (15, 2.0), (F_LAND, 6.0), (26, 9.0), (34, 3.0), (END_F, 0.0)], f)
            p["roll"] = tilt * side
            p["hips_roll"] = -0.3 * tilt * side
            p["lean"] = crouch + (tilt * 1.1 if fwd > 0 else (-0.5 * tilt if fwd < 0 else 0.0))
            # Miednica skręca za nogą, która wykracza; tułów kontruje, barki zostają na wprost przeciwnika.
            tw = curve([(0, 0.0), (off, 9.0), (15, 11.0), (F_LAND, 8.0), (28, 2.0), (END_F, 0.0)], f)
            hyaw = tw * (ps if fwd else 0.7 * side) * (1.0 if fwd >= 0 else -1.0)
            p["hips_yaw"] = hyaw
            p["yaw"] = -0.85 * hyaw
            p["head_yaw"] = -0.1 * hyaw
            p["head_roll"] = -0.4 * tilt * side
            p["head_pitch"] = -0.35 * crouch
            return p

        B.bake_b(name, "sword_1h", [(0, {}, B.GUARD, "lin"), (END_F, {}, None, "lin")], layer=layer,
                 root_fn=lambda f: dv * travel(f), snap_fn=lambda f, p: B.DENSE[0], auto_lift=False,
                 meta=dict(weapon="any", family="evade", pose_in="guard", pose_out="guard",
                           push=push, land=land, events=dict(push=off, land=F_LAND, catch=F_CATCH, move_end=MOVE_F)))
        NAMES[name] = dict(B.META[name])

    dodge("Dodge_Right_PushL", (1.0, 0.0, 0.0), "L")
    dodge("Dodge_Left_PushR", (-1.0, 0.0, 0.0), "R")
    for push in "LR":
        dodge("Dodge_Fwd_Push" + push, (0.0, 0.0, -1.0), push)
        dodge("Dodge_Back_Push" + push, (0.0, 0.0, 1.0), push)


def main():
    tmp = tempfile.mkdtemp(prefix="evade_")
    try:
        os.makedirs(os.path.join(tmp, "assets", "blender"))
        with open(os.path.join(tmp, "anim_map.json"), "w") as fh:
            fh.write("{}")
        real_create = g.create_clip

        def create_clip(arm, name, keyframes, fps=24):
            if name.startswith("Dodge_") and "_Push" in name:
                real_create(arm, name, keyframes, FPS)
                return
            # Inne klipy pomijane; pierwsza klatka tylko ustala cele dłoni gardy TPP, a pasek NLA jest pusty.
            if name.endswith("_Idle_TPP"):
                keyframes[0][1](arm)
            real_create(arm, name, [(0, lambda _a: None), (1, lambda _a: None)])

        g.create_clip = create_clip
        g.BEH_FPS = FPS
        g.BEH_CLIP_DEFS[:] = [beh_evade]
        g.BEH_JSON = os.path.join(tmp, "beh.json")
        g.ANIM_MAP_JSON = os.path.join(tmp, "anim_map.json")
        g.PROJECT_DIR = tmp
        g.MODELS_DIR = tmp
        g.build_extended_character_clips()

        arm = [o for o in bpy.data.objects if o.type == "ARMATURE"][0]
        for t in list(arm.animation_data.nla_tracks):
            if t.name not in NAMES:
                arm.animation_data.nla_tracks.remove(t)
        for a in list(bpy.data.actions):
            if a.name not in NAMES:
                bpy.data.actions.remove(a)
        # Bez materiałów i prawie bez siatki: zostaje kilka trójkątów, żeby importer rozpoznał skórę i szkielet.
        import bmesh
        for o in [o for o in bpy.data.objects if o.type == "MESH"]:
            if o.parent != arm:
                bpy.data.objects.remove(o)
                continue
            o.data.materials.clear()
            bm = bmesh.new()
            bm.from_mesh(o.data)
            bmesh.ops.delete(bm, geom=list(bm.faces)[4:], context="FACES")
            bm.to_mesh(o.data)
            bm.free()
        bpy.context.scene.render.fps = FPS
        bpy.ops.export_scene.gltf(filepath=OUT, export_format="GLB", export_yup=True, export_animations=True,
                                  export_animation_mode="NLA_TRACKS")
        print("EVADE_META " + json.dumps(NAMES))
        print("Zapisano", OUT)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
