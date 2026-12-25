# Klipy pośrednie, przejściowe, reakcyjne i sytuacyjne czworonogów (rozszerzenie wl_anim, 22.12, B34).
# Percepcja (węszenie, tropienie, nasłuchiwanie, rozglądanie, zauważenie, wzdrygnięcie, obrót w miejscu),
# przejścia ruchu (ruszanie i zatrzymanie stępa i galopu, hamowanie, krążenie bokiem, cofanie, przeskok,
# zeskok, kulenie, zmęczony chód), przygotowanie do walki, ataki gatunkowe, reakcje na trafienia
# (kierunkowe, ciężkie, zachwianie, odrzut, powalenie i wstawanie, ogłuszenie), życie w bezczynności,
# emocje i kondycja oraz dwie sekwencje umierania. Wszystko deterministyczne, w miejscu (bez root motion),
# z tymi samymi narzędziami co wl_anim (FK/IK nóg, osiadanie na gruncie przy wypiekaniu klatek).
# Zasada płynności: każdy klip jednorazowy zaczyna i kończy się pozą, z której/do której AI go łączy
# (Idle, Alert, Rest, poza siadu, poza leżenia na boku), więc przenikanie w Godocie nie szarpie.
import math

from mathutils import Vector

import wl_anim as A
from wl_anim import (FPS, LEGS, add_rot, deep_copy, deep_lerp, ease, ease5, lerp, pulse, set_ears, set_neck,
                     set_spine, set_tail, settle_pelvis, leg_floor, solve_angle, stand_pose, transition, win)

V = Vector

# Parametry gatunkowe nowych klipów: prędkość obrotu w miejscu [rad/s], kąt krążenia bokiem [°],
# szerokość ruchów (0..1 = sztywny ciężki .. sprężysty lekki). TODO(blocker: B34) — do strojenia z gry.
SP = {
    "black_wolf": dict(turn_rate=1.9, pace_angle=50.0, spring=0.8, pant=1.0, jaw_open=0.7),
    "lynx": dict(turn_rate=2.2, pace_angle=55.0, spring=1.0, pant=0.5, jaw_open=0.75),
    "bear": dict(turn_rate=1.1, pace_angle=40.0, spring=0.35, pant=0.8, jaw_open=0.7),
    "deer": dict(turn_rate=1.6, pace_angle=45.0, spring=0.9, pant=0.25, jaw_open=0.35),
    "goat": dict(turn_rate=2.2, pace_angle=45.0, spring=1.0, pant=0.3, jaw_open=0.4),
}


def sp(spec):
    return SP.get(spec["id"], SP["black_wolf"])


def is_ung(spec):
    return spec["anim"]["lying"] == "fold"


def env(t, a, b, c, d):
    """Obwiednia: narasta w [a, b], opada w [c, d]."""
    return win(t, a, b) * (1.0 - win(t, c, d))


def osc(t, cycles, ph=0.0):
    return math.sin(2.0 * math.pi * (t * cycles + ph))


def nfr(sec):
    return max(6, int(round(sec * FPS)))


def oneshot(n, fn):
    return [fn(f / n) for f in range(n + 1)]


def looped(n, fn):
    return [fn((f % n) / n) for f in range(n + 1)]


def tipadd(L, x=0.0, y=0.0, z=0.0):
    L["tip"] = V(L["tip"]) + V((x, y, z))


def offadd(p, x=0.0, y=0.0, z=0.0):
    p["pel_off"] = V(p["pel_off"]) + V((x, y, z))


def lift_paw(L, k, w, up=0.12, fwd=0.03, fold=55.0, flex=-35.0):
    """Unosi łapę (k = 0..1): czubek w górę i w przód, śródstopie zgięte, palce podwinięte."""
    if k <= 0.0:
        return
    tipadd(L, 0.0, fwd * w * k, up * w * k)
    L["theta"] = L["theta"] + math.radians(fold) * k
    L["toe_rel"] = max(L.get("toe_rel", 0.0), k)
    L["toe_flex"] = L.get("toe_flex", 0.0) + math.radians(flex) * k


def tail_up(p, rig, up=0.0, **kw):
    """Ogon: up>0 unosi, up<0 opuszcza i podkula (set_tail: dodatni pitch = w dół, ku brzuchowi)."""
    set_tail(p, rig, pitch=-up, **kw)


def ev(n, frac):
    return round(frac * n / FPS, 3)


# ------------------------------------------------------------------ pozy odniesienia


def idle_frame(rig, spec, t):
    """Poza klipu Idle w fazie t (kopia wzoru clip_idle) — początek i koniec klipów bezczynności."""
    Aa = spec["anim"]
    p = stand_pose(rig)
    br = math.sin(2 * math.pi * t * 3)
    p["breath"] = 1.0 + 0.035 * br
    sh = math.sin(2 * math.pi * t)
    p["pel_off"] = V((0.012 * sh * spec["withers"] / 0.8, 0.004 * math.sin(4 * math.pi * t), 0.003 * br - 0.002))
    p["pel_rot"] = [0.008 * br, 0.025 * sh, 0.0]
    set_spine(p, pitch=0.01 * br, roll=-0.02 * sh)
    look = math.sin(2 * math.pi * t) * 0.6 + math.sin(4 * math.pi * t + 1.0) * 0.4
    set_neck(p, pitch=Aa.get("idle_neck", 0.0) + 0.04 * math.sin(2 * math.pi * t + 0.7), yaw=0.22 * look,
             head_pitch=Aa.get("idle_head", 0.0) + 0.05 * math.sin(4 * math.pi * t), head_yaw=0.12 * look)
    set_ears(p, back=Aa.get("ears_rest", 0.1), l_extra=-0.5 * pulse(t, 0.31, 0.02) + 0.35 * pulse(t, 0.77, 0.03),
             r_extra=-0.55 * pulse(t, 0.55, 0.02) + 0.3 * pulse(t, 0.12, 0.03))
    set_tail(p, rig, pitch=Aa.get("tail_rest", 0.0), wave=Aa.get("tail_idle_wave", 0.15), phase=2 * math.pi * t)
    p["rot"]["jaw"][0] = -0.03 * max(0.0, br) * Aa.get("pant", 0.0)
    return p


def alert_frame(rig, spec, t):
    """Poza klipu Alert w fazie t (kopia wzoru clip_alert)."""
    Aa = spec["anim"]
    p = stand_pose(rig)
    br = math.sin(2 * math.pi * t * 4)
    p["breath"] = 1.0 + 0.04 * br
    p["pel_off"] = V((0, -0.012 * spec["withers"], 0.004))
    p["pel_rot"][0] = 0.03
    scan = math.sin(2 * math.pi * t) * 0.8 + 0.2 * math.sin(6 * math.pi * t)
    set_neck(p, pitch=Aa.get("alert_neck", 0.3), yaw=0.22 * scan, head_pitch=Aa.get("alert_head", -0.12), head_yaw=0.1 * scan)
    set_ears(p, back=-0.22, l_extra=0.12 * math.sin(2 * math.pi * t * 2), r_extra=0.12 * math.sin(2 * math.pi * t * 2 + 1.3))
    set_tail(p, rig, pitch=Aa.get("alert_tail", 0.25), wave=Aa.get("alert_tail_wave", 0.05), phase=2 * math.pi * t * 3)
    return p


def rest_frame(rig, spec, t):
    """Poza klipu Rest w fazie t (kopia wzoru clip_rest)."""
    p = deep_copy(spec["_lie"])
    br = math.sin(2 * math.pi * t * 4)
    p["breath"] = 1.0 + 0.045 * br
    p["pel_off"] = V(p["pel_off"]) + V((0, 0, 0.002 * br))
    look = math.sin(2 * math.pi * t) * 0.7 + 0.3 * math.sin(6 * math.pi * t)
    set_neck(p, pitch=0.03 * math.sin(2 * math.pi * t + 1.0), yaw=0.18 * look, head_yaw=0.1 * look)
    set_ears(p, l_extra=-0.5 * pulse(t, 0.4, 0.015), r_extra=-0.5 * pulse(t, 0.72, 0.015))
    set_tail(p, rig, wave=0.08, phase=2 * math.pi * t)
    return p


def idle0(rig, spec):
    if "_idle0" not in spec:
        spec["_idle0"] = idle_frame(rig, spec, 0.0)
    return deep_copy(spec["_idle0"])


def alert0(rig, spec):
    if "_alert0" not in spec:
        spec["_alert0"] = alert_frame(rig, spec, 0.0)
    return deep_copy(spec["_alert0"])


def death_pose_s(rig, spec, side=1.0, alive=False):
    """Leżenie na boku (side=+1 jak Death, -1 lustrzanie). alive: głowa uniesiona, nogi mniej bezwładne
    (poza po powaleniu). Wzór jak wl_anim.death_pose, z kierunkiem przewrotu jako parametrem."""
    w = spec["withers"]
    p = stand_pose(rig)
    roll = math.radians(86) * side
    p["pel_rot"] = [0.0, roll, 0.05 * side]
    p["pel_off"] = V((0.0, 0.0, -0.4 * w))
    set_spine(p, flex=0.08 if not alive else 0.03, yaw=0.05 * side)
    lr = rig.legrest
    for k in LEGS:
        L = p["legs"][k]
        info = lr[k]
        L["mode"] = "expl"
        L["toe_rel"] = 1.0
        L["toe_flex"] = math.radians(15 if not alive else 28)
        L["theta"] = info["theta"] + math.radians((18 if k[0] == "F" else 30) + (12 if alive else 0))
    _, P = rig.evaluate(p)
    upper_side = "L" if side > 0 else "R"
    for k in LEGS:
        L = p["legs"][k]
        root = rig.leg_bones[k][1 if k[0] == "F" else 0]
        H = rig.unrot(P, root).translation
        upper = k[1] == upper_side
        reach = (lr[k]["L1"] + lr[k]["L2"] + lr[k]["Lfoot"]) * ((0.78 if upper else 0.86) - (0.08 if alive else 0.0))
        dy = (0.10 if k[0] == "F" else -0.08) * w + (0.06 * w if upper else -0.02 * w) * (1 if k[0] == "F" else -1)
        L["tip"] = V((H.x + reach * side, H.y + dy, 0.02 * w + (0.05 * w if upper else 0.0)))
    set_ears(p, back=0.6 if not alive else 0.35)
    settle_pelvis(rig, p, "torso", 0.003)

    def head_apply(q, x):
        add_rot(q, "neck_01", 0.0, 0.0, x * 0.5 * side)
        add_rot(q, "neck_02", -0.1, 0.0, x * 0.5 * side)
        add_rot(q, "head", -0.15, 0.0, x * 0.3 * side)
    x = solve_angle(rig, p, head_apply, "head", 0.004, 0.0, 1.2)
    head_apply(p, x * (0.55 if alive else 1.0))
    if alive:
        set_neck(p, pitch=0.12)

    def tail_apply(q, x):
        for i in range(rig.n_tail):
            add_rot(q, "tail_%02d" % (i + 1), 0.0, 0.0, x * side / rig.n_tail)
    if rig.n_tail:
        x = solve_angle(rig, p, tail_apply, "tail", 0.004, 0.0, 1.3)
        tail_apply(p, x)
    p["rot"]["jaw"][0] -= 0.12 if not alive else 0.06
    p["breath"] = 0.985 if not alive else 1.0
    for _ in range(2):
        leg_floor(rig, p)
        settle_pelvis(rig, p, "body", 0.003)
    return p


# ------------------------------------------------------------------ chód uogólniony (dowolny kierunek, amplituda)


def gait2_pose(rig, G, t, amp=1.0):
    """Jak wl_anim.gait_pose, ale przesuw stopy w podporze to wektor G['disp'][noga] (krok w bok, w tył,
    obrót w miejscu), a amp∈[0,1] skaluje cały ruch (amp=0: zwykłe stanie) — ruszanie i zatrzymanie."""
    pose = stand_pose(rig)
    loads, sep = {}, {}
    for k in LEGS:
        info = rig.legrest[k]
        L = pose["legs"][k]
        front = k[0] == "F"
        duty = G.get("duty_" + k, G["duty"])
        u = (t - G["phases"][k]) % 1.0
        D = V(G["disp"][k]) * amp
        Dl = D.length
        fy = (D.y / Dl) if Dl > 1e-6 else 0.0
        tip0 = info["tip"].copy()
        tip0.y += G.get("bias_f" if front else "bias_h", 0.0) * amp
        tip0.x *= lerp(1.0, G.get("narrow", 1.0), amp)
        roll_max = math.radians(G.get("toe_roll", 35.0)) * amp * abs(fy)
        th_rest = info["theta"]
        a0, a1 = math.radians(G.get("meta_in", 6.0)) * fy * amp, math.radians(G.get("meta_out", 22.0)) * fy * amp
        flex = math.radians(G["flex_f"] if front else G.get("flex_h", 40.0)) * amp * G.get("flex_k_" + k, 1.0)
        hh = (G["lift_f"] if front else G["lift_h"]) * amp * G.get("lift_k_" + k, 1.0)
        if u < duty:
            s = u / duty
            off = D * (0.5 - s)
            z = tip0.z
            theta = th_rest + lerp(a0, -a1, s)
            loads[k] = math.sin(math.pi * s)
            toe_a = roll_max * max(0.0, (s - 0.72) / 0.28) ** 1.5
        else:
            s = (u - duty) / (1 - duty)
            e = ease5(s) * 1.06 - 0.06 * s ** 3
            off = D * (-0.5 + e)
            z = tip0.z + hh * math.sin(math.pi * min(s * 1.08, 1.0)) ** 0.9 * (1.0 + 0.3 * (0.5 - s))
            theta = th_rest + lerp(-a1, a0, ease(s)) - flex * math.sin(math.pi * min(s * 1.15, 1.0)) ** 1.2
            loads[k] = 0.0
            toe_a = roll_max * (1.0 - ease(s * 1.6)) + math.radians(G.get("toe_curl", 25.0)) * amp * math.sin(math.pi * s)
        L["tip"] = V((tip0.x + off.x, tip0.y + off.y, z))
        L["theta"] = theta
        L["toe_a"] = toe_a
        L["mode"] = "expl" if (front or G.get("hind_expl")) else "panto"
        if front:
            L["scap"] = math.radians(G.get("scap", 12.0)) * amp * (off.y / max(Dl * 0.5, 1e-3)) if Dl > 1e-6 else 0.0
        sep[k] = off.y
    return pose, loads, sep


def gait2_stats(rig, G):
    n = G["frames"]
    acc = dict(lf=0.0, lh=0.0, sp=0.0)
    for f in range(n):
        _, ld, sp_ = gait2_pose(rig, G, f / n, 1.0)
        acc["lf"] += ld["FL"] + ld["FR"]
        acc["lh"] += ld["HL"] + ld["HR"]
        acc["sp"] += (sp_["FL"] + sp_["FR"]) * 0.5 - (sp_["HL"] + sp_["HR"]) * 0.5
    return {k: v / n for k, v in acc.items()}


def gait2_frame(rig, G, t, amp, st):
    """Poza chodu z ruchem tułowia (wzory wl_anim.gait_clip), cały ruch skalowany przez amp."""
    pose, ld, sp_ = gait2_pose(rig, G, t, amp)
    lf = ld["FL"] + ld["FR"]
    lh = ld["HL"] + ld["HR"]
    side = (ld["FR"] + ld["HR"]) - (ld["FL"] + ld["HL"])
    tot = lf + lh - (st["lf"] + st["lh"])
    dfh = (lf - st["lf"]) - (lh - st["lh"])
    S = max(G.get("S_norm", G["speed"] * G["duty"] * G["period"]), 1e-3)
    gather = ((sp_["FL"] + sp_["FR"]) * 0.5 - (sp_["HL"] + sp_["HR"]) * 0.5 - st["sp"] * amp) / S
    bob = -G["bob"] * tot * amp
    pose["pel_off"] = V((G.get("sway", 0.0) * side * amp, G.get("surge", 0.0) * math.sin(2 * math.pi * (t * 2 + 0.1)) * amp,
                         bob - G.get("crouch", 0.0) * amp))
    pitch = -G["pitch"] * dfh * amp
    fl = G.get("flex", 0.0) * amp
    pose["pel_rot"] = [pitch + fl * gather * 0.5, G.get("roll", 0.0) * side * amp, G.get("yaw", 0.0) * side * amp]
    set_spine(pose, flex=-fl * gather, yaw=-G.get("yaw", 0.0) * side * 1.2 * amp)
    nod = G.get("nod", 0.0) * math.cos(4 * math.pi * (t + G.get("nod_phase", 0.0))) * amp
    limp = 0.0
    if G.get("limp"):
        limp = ld[G["limp"]] * G.get("limp_nod", 0.2) * amp  # chora łapa obciążona -> głowa w górę
        pose["pel_off"] = V(pose["pel_off"]) + V((0, 0, 0.012 * G.get("w", 1.0) * ld[G["limp"]] * amp))
    set_neck(pose, pitch=G.get("neck", 0.0) * amp - pitch * 0.7 + nod - fl * gather * 0.4 + limp,
             head_pitch=G.get("head", 0.0) * amp - nod * 0.4 - limp * 0.3,
             yaw=G.get("yaw", 0.0) * side * 0.8 * amp + G.get("look_yaw", 0.0) * amp,
             head_yaw=G.get("look_head", 0.0) * amp)
    set_ears(pose, back=G.get("ears_back", 0.0) * amp)
    set_tail(pose, rig, pitch=G.get("tail_pitch", 0.0) * amp + G.get("tail_bob", 0.0) * tot * amp, wave=G.get("tail_wave", 0.0) * amp,
             phase=2 * math.pi * t * G.get("tail_freq", 1.0))
    pose["breath"] = 1.0 + G.get("breath", 0.02) * math.sin(2 * math.pi * t * 2) * amp
    if G.get("pant_jaw"):
        pose["rot"]["jaw"][0] -= G["pant_jaw"] * amp * (0.75 + 0.25 * math.sin(2 * math.pi * t * 2))
    return pose


def gait2_metrics(rig, poses, G, n):
    """Prędkość czubków palców w podporze wzdłuż kierunku ruchu ciała (ground_speed) i poślizg pionowy."""
    tips = []
    for p in poses[:n]:
        _, P = rig.evaluate(p)
        tips.append({k: rig.tail_of(P, rig.leg_bones[k][-1]) for k in LEGS})
    speeds, slips = [], []
    for k in LEGS:
        D = V(G["disp"][k])
        if D.length < 1e-6:
            continue
        d = D.normalized()
        duty = G.get("duty_" + k, G["duty"])
        for f in range(n):
            u = (f / n - G["phases"][k]) % 1.0
            u2 = ((f + 1) / n - G["phases"][k]) % 1.0
            if u < duty * 0.7 and u2 < duty * 0.7 and u2 > u:
                a, b = tips[f][k], tips[(f + 1) % n][k]
                v = (b - a) * FPS
                speeds.append(-(v.x * d.x + v.y * d.y))
                slips.append(abs(v.z))
    if not speeds:
        return 0.0, 0.0
    return float(sum(speeds) / len(speeds)), float(max(slips) if slips else 0.0)


def base_gait(spec, key="walk"):
    G = dict(spec["anim"]["gaits"][key])
    G["phases"] = dict(G["phases"])
    G["period"] = G["frames"] / FPS
    G["w"] = spec["withers"]
    return G


def set_disp(G, ang_deg=0.0, scale=1.0):
    """Przesuw w podporze wzdłuż kierunku ang (0° = przód, +90° = w lewo), dla wszystkich łap."""
    S = G["speed"] * G["duty"] * G["period"] * scale
    a = math.radians(ang_deg)
    D = (-math.sin(a) * S, math.cos(a) * S, 0.0)  # +X = prawa strona, więc w lewo = -X
    G["disp"] = {k: D for k in LEGS}
    G["S_norm"] = abs(S)
    return G


def gait_loop_clip(rig, spec, G, post=None, gait_name=None, extra=None):
    n = G["frames"]
    st = gait2_stats(rig, G)

    def make(g):
        out = []
        for f in range(n + 1):
            t = (f % n) / n
            p = gait2_frame(rig, g, t, 1.0, st)
            if post:
                post(p, t)
            out.append(p)
        g["_poses"] = out
        return A.stance_error(rig, g, out, n)
    A.fit_gait(rig, spec, G, make)
    poses = G.pop("_poses")
    gs, slip = gait2_metrics(rig, poses, G, n)
    contacts = {k: round((G["phases"][k] % 1.0) * G["period"], 4) for k in LEGS}
    r = dict(poses=poses, loop=True, ground_speed=round(abs(gs), 4), slip=round(slip, 4), foot_contacts=contacts,
             gait=gait_name or G.get("name", "stepa"), clamp=False)
    if extra:
        r.update(extra)
    return r


# ------------------------------------------------------------------ percepcja


def sniff_base(rig, spec):
    """Węszenie przy ziemi: przód lekko obniżony, szyja w dół (bisekcja do wysokości nosa), nos do przodu
    — kufa przed przednimi łapami, nie pod klatką piersiową."""
    if "_sniff_base" in spec:
        return deep_copy(spec["_sniff_base"])
    w = spec["withers"]
    sub = "snout" if len(rig.sub["snout"]) > 20 else "muzzle"
    p = stand_pose(rig)
    for k in ("FL", "FR"):
        tipadd(p["legs"][k], y=0.03 * w)
        p["legs"][k]["tip"].x *= 1.08
    offadd(p, z=-0.04 * w)
    p["pel_rot"][0] = -0.06
    set_spine(p, pitch=-0.04)
    set_ears(p, back=-0.1)

    def ap(q, x):
        set_neck(q, pitch=x, head_pitch=0.32)
    lo, hi = -1.4, 0.0
    for _ in range(12):
        mid = 0.5 * (lo + hi)
        q = deep_copy(p)
        ap(q, mid)
        _, P = rig.evaluate(q)
        if rig.min_z(P, sub) < 0.05 * w:
            lo = mid
        else:
            hi = mid
    ap(p, hi)
    spec["_sniff_base"] = p
    return deep_copy(p)


def c_sniff_ground(rig, spec):
    w = spec["withers"]
    base = sniff_base(rig, spec)
    Aa = spec["anim"]

    def fr(t):
        p = deep_copy(base)
        sweep = math.sin(2 * math.pi * t) * 0.7 + 0.3 * math.sin(4 * math.pi * t + 0.5)
        sn = max(0.0, osc(t, 14)) ** 2 * (0.6 + 0.4 * osc(t, 3))
        set_neck(p, yaw=0.28 * sweep, head_yaw=0.12 * sweep, pitch=0.025 * sn, head_pitch=0.03 * sn)
        p["breath"] = 1.0 + 0.025 * sn + 0.02 * osc(t, 3)
        s = env(t, 0.35, 0.45, 0.75, 0.85)
        L = p["legs"]["FL"]
        tipadd(L, y=0.06 * w * s, z=0.04 * w * (math.sin(math.pi * win(t, 0.35, 0.45)) + math.sin(math.pi * win(t, 0.75, 0.85))))
        offadd(p, y=0.02 * w * s)
        set_ears(p, back=-0.1, l_extra=-0.3 * pulse(t, 0.2, 0.02), r_extra=-0.3 * pulse(t, 0.62, 0.02))
        set_tail(p, rig, pitch=Aa.get("tail_rest", 0.0) - 0.1, wave=0.18, phase=2 * math.pi * t * 2)
        return p
    return dict(poses=looped(nfr(3.0), fr), loop=True)


def c_track(rig, spec):
    """Tropienie: wolny stęp z nosem przy ziemi, kufa omiata ślad na boki."""
    w = spec["withers"]
    G = base_gait(spec)
    G["speed"] *= 0.6
    G["frames"] = int(round(G["frames"] * 1.35))
    G["period"] = G["frames"] / FPS
    set_disp(G)
    G["nod"] = 0.0
    G["head"] = 0.28
    G["ears_back"] = -0.08
    G["tail_pitch"] = spec["anim"].get("tail_rest", 0.0) - 0.05
    st = gait2_stats(rig, G)
    sub = "snout" if len(rig.sub["snout"]) > 20 else "muzzle"

    def low(x):
        G["neck"] = x
        m = 9.0
        for t in (0.0, 0.25, 0.5, 0.75):
            _, P = rig.evaluate(gait2_frame(rig, G, t, 1.0, st))
            m = min(m, rig.min_z(P, sub))
        return m
    lo, hi = -1.3, 0.0
    target = 0.07 * w
    for _ in range(12):
        mid = 0.5 * (lo + hi)
        if low(mid) < target:
            lo = mid
        else:
            hi = mid
    G["neck"] = hi
    spec["_track_G"] = (G, st)  # wejście i wyjście z tropienia (wl_anim3)

    def post(p, t):
        set_neck(p, yaw=0.16 * osc(t, 1), head_yaw=0.08 * osc(t, 1, 0.1))
        sn = max(0.0, osc(t, 6)) ** 2
        add_rot(p, "head", 0.03 * sn, 0.0, 0.0)
        p["breath"] = p["breath"] + 0.02 * sn
    return gait_loop_clip(rig, spec, G, post, "tropienie")


def c_sniff_air(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)

    def fr(t):
        p = deep_copy(base)
        up = env(t, 0.0, 0.22, 0.8, 1.0)
        sn = max(0.0, osc(t, 11)) ** 2 * env(t, 0.2, 0.3, 0.72, 0.8)
        drift = math.sin(2 * math.pi * t) * up
        set_neck(p, pitch=0.42 * up + 0.03 * sn, yaw=0.25 * drift, head_pitch=0.3 * up + 0.05 * sn, head_yaw=0.12 * drift)
        p["breath"] += 0.03 * sn
        p["rot"]["jaw"][0] -= 0.02 * sn
        set_ears(p, back=-0.25 * up, l_extra=0.15 * osc(t, 3) * up, r_extra=-0.15 * osc(t, 3, 0.2) * up)
        offadd(p, y=-0.01 * w * up, z=0.01 * w * up)
        p["pel_rot"][0] += 0.03 * up
        return p
    return dict(poses=oneshot(nfr(2.4), fr), loop=False)


def c_look_around(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)

    def fr(t):
        p = deep_copy(base)
        y = 0.75 * win(t, 0.1, 0.28) - 1.5 * win(t, 0.42, 0.6) + 0.75 * win(t, 0.74, 0.92)
        up = env(t, 0.05, 0.2, 0.85, 1.0)
        set_neck(p, pitch=0.12 * up, yaw=0.55 * y, head_yaw=0.35 * y, roll=0.05 * y)
        set_spine(p, yaw=0.12 * y)
        p["pel_rot"][2] += 0.04 * y
        set_ears(p, back=-0.15 * up, l_extra=-0.2 * max(0.0, y), r_extra=-0.2 * max(0.0, -y))
        # przestąpienie przednią łapą w stronę spojrzenia
        for k, c in (("FL", 0.28), ("FR", 0.6)):
            s = math.sin(math.pi * win(t, c - 0.08, c + 0.06))
            tipadd(p["legs"][k], x=-0.02 * w * y, z=0.035 * w * s)
        set_tail(p, rig, wave=0.05 * up, phase=2 * math.pi * t * 2)
        return p
    return dict(poses=oneshot(nfr(3.2), fr), loop=False)


def c_listen(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)

    def fr(t):
        p = deep_copy(base)
        up = env(t, 0.0, 0.15, 0.85, 1.0)
        tilt = 0.18 * (win(t, 0.18, 0.3) - 2.0 * win(t, 0.5, 0.62) + win(t, 0.78, 0.9))
        set_neck(p, pitch=0.18 * up, roll=tilt, head_yaw=0.25 * tilt, yaw=0.4 * tilt)
        # uszy obracają się niezależnie (łyżka ucha w stronę dźwięku)
        add_rot(p, "ear_L", -0.2 * up, 0.0, 0.35 * osc(t, 2.0) * up)
        add_rot(p, "ear_R", -0.2 * up, 0.0, -0.35 * osc(t, 2.0, 0.3) * up)
        p["breath"] = 1.0 + 0.008 * osc(t, 2)  # wstrzymany oddech
        offadd(p, z=0.004 * w * up)
        tail_up(p, rig, 0.05 * up)
        return p
    return dict(poses=oneshot(nfr(2.6), fr), loop=False)


def c_startle(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)
    end = alert0(rig, spec)
    Aa = spec["anim"]
    k_sp = sp(spec)["spring"]

    def fr(t):
        p = deep_copy(base)
        j = win(t, 0.0, 0.1) * (1.0 - 0.7 * win(t, 0.12, 0.55))
        hop = math.sin(math.pi * win(t, 0.02, 0.22)) * k_sp
        offadd(p, y=-0.07 * w * j, z=-0.06 * w * j + 0.05 * w * hop)
        p["pel_rot"][0] += 0.05 * j
        for k in LEGS:
            tipadd(p["legs"][k], z=0.04 * w * hop, y=(0.04 if k[0] == "F" else -0.02) * w * j)
        set_neck(p, pitch=0.45 * j, head_pitch=-0.1 * j)
        set_ears(p, back=-0.35 * j)
        set_tail(p, rig, pitch=Aa.get("alert_tail", 0.25) * j)
        p["breath"] = 1.0 + 0.05 * j
        return deep_lerp(p, end, win(t, 0.5, 1.0))
    return dict(poses=oneshot(nfr(0.8), fr), loop=False)


def c_notice(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)
    end = alert0(rig, spec)

    def fr(t):
        p = deep_copy(base)
        up = win(t, 0.0, 0.18)
        paw = env(t, 0.04, 0.2, 0.62, 0.85)
        lift_paw(p["legs"]["FL"], paw, w, up=0.11, fwd=0.02)
        set_neck(p, pitch=0.4 * up, head_pitch=-0.08 * up)
        set_ears(p, back=-0.3 * up)
        p["breath"] = 1.0 + 0.01 * up
        offadd(p, x=0.015 * w * paw)  # ciężar na trzech łapach
        return deep_lerp(p, end, win(t, 0.72, 1.0))
    return dict(poses=oneshot(nfr(1.3), fr), loop=False)


def c_turn(sign):
    """Obrót w miejscu (sign +1 = w lewo): łapy przestępują po łukach wokół środka ciała."""
    def fn(rig, spec):
        G = base_gait(spec)
        G["frames"] = int(round(G["frames"] * 1.5))
        G["period"] = G["frames"] / FPS
        G["duty"] = 0.66
        G["lift_f"] *= 0.7
        G["lift_h"] *= 0.7
        om = sp(spec)["turn_rate"] * sign
        tips = {k: rig.legrest[k]["tip"] for k in LEGS}
        cy = sum(tips[k].y for k in LEGS) / 4.0
        disp = {}
        for k in LEGS:
            p = tips[k]
            v = V((-om * (p.y - cy), om * p.x, 0.0))
            disp[k] = tuple(v * G["duty"] * G["period"])
        G["disp"] = disp
        G["S_norm"] = sum(V(d).length for d in disp.values()) / 4.0
        G["speed"] = G["S_norm"] / (G["duty"] * G["period"])
        G["bob"] *= 0.6
        G["nod"] = 0.0

        def post(p, t):
            set_neck(p, yaw=0.3 * sign, head_yaw=0.15 * sign)
            p["pel_rot"][2] += 0.05 * sign
            set_spine(p, yaw=0.06 * sign)
        s0 = G["S_norm"]
        r = gait_loop_clip(rig, spec, G, post, "obrot")
        om *= G["S_norm"] / s0  # krok skrócony do długości kończyn: wolniejszy obrót
        r.pop("ground_speed", None)
        r["turn_rate"] = round(abs(om), 4)
        return r
    return fn


# ------------------------------------------------------------------ przejścia ruchu


def ramp_clip(rig, spec, key, sec, start, extra=None):
    """Ruszanie (start=True: amp 0->1, kończy w fazie 0 pętli chodu) albo zatrzymanie (amp 1->0 od fazy 0)."""
    G = base_gait(spec, key)
    set_disp(G)
    st = gait2_stats(rig, G)
    n = nfr(sec)
    Nc = G["frames"]
    poses = []
    for f in range(n + 1):
        u = f / n
        if start:
            t = ((f - n) / Nc) % 1.0
            amp = ease(u)
        else:
            t = (f / Nc) % 1.0
            amp = 1.0 - ease(u)
        p = gait2_frame(rig, G, t, amp, st)
        if extra:
            extra(p, u, amp)
        poses.append(p)
    gs = round(G["speed"] * 0.5, 4)
    return dict(poses=poses, loop=False, ground_speed=gs, clamp=False,
                events=dict(full_speed=round(n / FPS, 3)) if start else dict(stopped=round(n / FPS, 3)))


def c_walk_start(rig, spec):
    w = spec["withers"]

    def ex(p, u, amp):
        offadd(p, y=0.015 * w * math.sin(math.pi * u))  # przeniesienie ciężaru w przód
    return ramp_clip(rig, spec, "walk", 0.5, True, ex)


def c_walk_stop(rig, spec):
    w = spec["withers"]

    def ex(p, u, amp):
        offadd(p, y=-0.012 * w * math.sin(math.pi * u))
        set_neck(p, pitch=0.06 * math.sin(math.pi * u))
    return ramp_clip(rig, spec, "walk", 0.55, False, ex)


def c_run_start(rig, spec):
    w = spec["withers"]
    k_sp = sp(spec)["spring"]

    def ex(p, u, amp):
        push = pulse(u, 0.15, 0.12)
        offadd(p, y=-0.04 * w * push, z=-0.07 * w * push * (0.6 + 0.4 * k_sp))
        p["pel_rot"][0] -= 0.05 * push
        set_neck(p, pitch=-0.15 * push)
        set_ears(p, back=0.3 * win(u, 0.0, 0.3))
    return ramp_clip(rig, spec, "run", 0.55, True, ex)


def c_run_stop(rig, spec):
    """Hamowanie z poślizgiem: przednie łapy wysunięte i zaparte, zad przysiada, głowa w górę."""
    w = spec["withers"]
    base = idle0(rig, spec)

    def ex(p, u, amp):
        b = env(u, 0.0, 0.25, 0.55, 0.95)
        for k in ("FL", "FR"):
            L = p["legs"][k]
            tipadd(L, y=0.16 * w * b)
            L["theta"] = L["theta"] + math.radians(28) * b
        for k in ("HL", "HR"):
            tipadd(p["legs"][k], y=0.05 * w * b)
        offadd(p, y=-0.07 * w * b, z=-0.06 * w * b)
        p["pel_rot"][0] += 0.09 * b
        set_neck(p, pitch=0.25 * b, head_pitch=-0.1 * b)
        set_ears(p, back=-0.15 * b)
        tail_up(p, rig, 0.2 * b)
    r = ramp_clip(rig, spec, "run", 0.75, False, ex)
    n = len(r["poses"]) - 1
    for f, p in enumerate(r["poses"]):
        r["poses"][f] = deep_lerp(p, base, win(f / n, 0.75, 1.0))
    r["events"]["skid"] = ev(n, 0.12)
    return r


def c_pace(sign):
    """Krążenie bokiem wokół celu (sign +1 = w lewo): krok ukośny, głowa zwrócona do środka okręgu."""
    def fn(rig, spec):
        G = base_gait(spec)
        G["speed"] *= 0.75
        G["frames"] = int(round(G["frames"] * 1.2))
        G["period"] = G["frames"] / FPS
        ang = sp(spec)["pace_angle"]
        set_disp(G, ang * sign)
        G["crouch"] = G.get("crouch", 0.0) + 0.04
        G["neck"] = G.get("neck", 0.0) - 0.12
        G["look_yaw"] = -0.42 * sign
        G["look_head"] = -0.2 * sign
        G["ears_back"] = 0.15 if spec["id"] != "lynx" else 0.35
        G["tail_pitch"] = {"black_wolf": -0.15, "lynx": 0.1, "bear": 0.0}.get(spec["id"], -0.2)
        G["nod"] = 0.0
        G["narrow"] = 1.0
        r = gait_loop_clip(rig, spec, G, None, "krazenie")
        r["pace_angle"] = round(ang, 2)
        return r
    return fn


def c_back_off(rig, spec):
    G = base_gait(spec)
    G["speed"] *= 0.5
    G["frames"] = int(round(G["frames"] * 1.3))
    G["period"] = G["frames"] / FPS
    G["phases"] = dict(FL=0.0, HL=0.25, FR=0.5, HR=0.75)
    set_disp(G, 180.0)
    G["crouch"] = G.get("crouch", 0.0) + 0.05
    G["neck"] = -0.15
    G["head"] = 0.12
    G["ears_back"] = 0.5
    G["tail_pitch"] = 0.35
    G["nod"] = 0.0
    lips = 0.008 * spec["withers"] if not is_ung(spec) else 0.0

    def post(p, t):
        p["lip"] = [lips, lips]
    r = gait_loop_clip(rig, spec, G, post, "cofanie")
    r["direction"] = "back"
    return r


def c_limp(rig, spec):
    G = base_gait(spec)
    G["speed"] *= 0.6
    G["frames"] = int(round(G["frames"] * 1.3))
    G["period"] = G["frames"] / FPS
    G["duty_FR"] = G["duty"] * 0.72
    G["lift_k_FR"] = 1.7
    G["flex_k_FR"] = 1.3
    set_disp(G)
    G["limp"] = "FR"
    G["limp_nod"] = 0.22
    G["neck"] = -0.12
    G["ears_back"] = 0.3
    G["tail_pitch"] = 0.2
    G["nod"] = 0.0
    G["roll"] = G.get("roll", 0.02) * 1.6
    return gait_loop_clip(rig, spec, G, None, "kulenie")


def c_walk_tired(rig, spec):
    G = base_gait(spec)
    G["speed"] *= 0.65
    G["frames"] = int(round(G["frames"] * 1.3))
    G["period"] = G["frames"] / FPS
    set_disp(G)
    G["neck"] = G.get("neck", 0.0) - 0.28
    G["head"] = G.get("head", 0.0) + 0.12
    G["bob"] *= 1.7
    G["roll"] = G.get("roll", 0.02) * 1.5
    G["ears_back"] = 0.25
    G["tail_pitch"] = 0.2
    G["breath"] = 0.06
    G["pant_jaw"] = 0.2 * sp(spec)["pant"]
    return gait_loop_clip(rig, spec, G, None, "zmeczony")


def c_leap(rig, spec):
    """Przeskok niskiej przeszkody: przysiad, odbicie, lot z podkulonymi łapami, lądowanie na przód.
    Tor lotu (wysokość, przesuw) nadaje aktor w grze — klip zostaje w miejscu."""
    w = spec["withers"]
    base = idle0(rig, spec)

    def fr(t):
        p = deep_copy(base)
        crouch = env(t, 0.0, 0.25, 0.3, 0.38)
        air = env(t, 0.3, 0.42, 0.7, 0.82)
        land = env(t, 0.78, 0.84, 0.88, 1.0)
        offadd(p, y=-0.04 * w * crouch, z=-0.12 * w * crouch - 0.08 * w * land)
        p["pel_rot"][0] += -0.04 * crouch + 0.12 * env(t, 0.28, 0.36, 0.5, 0.65) - 0.12 * env(t, 0.6, 0.72, 0.8, 0.95)
        for k in ("FL", "FR"):
            L = p["legs"][k]
            tipadd(L, y=0.12 * w * air, z=0.3 * w * air)
            L["theta"] = L["theta"] + math.radians(70) * air
            L["toe_rel"] = air
            L["toe_flex"] = math.radians(-35) * air
        for k in ("HL", "HR"):
            L = p["legs"][k]
            tipadd(L, y=0.06 * w * crouch - 0.14 * w * air, z=0.22 * w * env(t, 0.36, 0.48, 0.72, 0.86))
        set_neck(p, pitch=0.15 * air - 0.12 * crouch - 0.1 * land, head_pitch=-0.05 * air)
        set_ears(p, back=0.35 * air)
        tail_up(p, rig, 0.35 * air)
        return p
    n = nfr(1.0)
    return dict(poses=oneshot(n, fr), loop=False, events=dict(takeoff=ev(n, 0.32), land=ev(n, 0.8)))


def c_jump_down(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)

    def fr(t):
        p = deep_copy(base)
        reach = env(t, 0.0, 0.22, 0.45, 0.55)
        air = env(t, 0.22, 0.32, 0.45, 0.55)
        land = env(t, 0.5, 0.58, 0.65, 0.95)
        for k in ("FL", "FR"):
            L = p["legs"][k]
            tipadd(L, y=0.16 * w * (reach * 0.5 + air), z=0.12 * w * air)
            L["theta"] = L["theta"] + math.radians(25) * air
        for k in ("HL", "HR"):
            tipadd(p["legs"][k], y=0.1 * w * reach * (1 - air), z=0.2 * w * air)
        offadd(p, y=0.03 * w * reach, z=-0.05 * w * reach - 0.11 * w * land)
        p["pel_rot"][0] += -0.1 * reach - 0.08 * air - 0.14 * land
        set_neck(p, pitch=-0.3 * reach + 0.12 * air + 0.1 * land, head_pitch=0.1 * reach)
        set_ears(p, back=0.2 * air)
        tail_up(p, rig, 0.3 * air)
        return p
    n = nfr(0.85)
    return dict(poses=oneshot(n, fr), loop=False, events=dict(takeoff=ev(n, 0.24), land=ev(n, 0.52)))


# ------------------------------------------------------------------ przygotowanie do walki


def crouch_base(rig, spec):
    if "_crouch" in spec:
        return deep_copy(spec["_crouch"])
    w = spec["withers"]
    p = stand_pose(rig)
    offadd(p, y=-0.06 * w, z=-0.22 * w)
    p["pel_rot"][0] = -0.03
    for k in ("FL", "FR"):
        tipadd(p["legs"][k], y=0.08 * w)
        p["legs"][k]["tip"].x *= 1.08
    for k in ("HL", "HR"):
        tipadd(p["legs"][k], y=0.07 * w)
        p["legs"][k]["tip"].x *= 1.12
    set_spine(p, flex=0.05)
    set_neck(p, pitch=-0.35, head_pitch=0.32)
    set_ears(p, back=-0.08)
    tail_up(p, rig, -0.25)
    settle_pelvis(rig, p, "body", 0.02 * w, up_only=True)
    spec["_crouch"] = p
    return deep_copy(p)


def c_crouch(rig, spec):
    """Ryś: przyczajenie przed skokiem — nisko, łapy podkurczone, przestępowanie tylnymi, drganie ogona."""
    w = spec["withers"]
    base = crouch_base(rig, spec)

    def fr(t):
        p = deep_copy(base)
        wig = env(t, 0.45, 0.55, 0.85, 0.95)
        offadd(p, x=0.012 * w * osc(t, 8) * wig)
        p["pel_rot"][2] += 0.03 * osc(t, 8) * wig
        for k, ph in (("HL", 0.0), ("HR", 0.5)):
            tipadd(p["legs"][k], z=0.015 * w * max(0.0, osc(t, 8, ph)) * wig)
        p["breath"] = 1.0 + 0.02 * osc(t, 6)
        if rig.n_tail:
            add_rot(p, "tail_%02d" % rig.n_tail, 0.0, 0.25 * osc(t, 3), 0.0)
        set_neck(p, yaw=0.03 * osc(t, 1))
        return p
    return dict(poses=looped(nfr(2.0), fr), loop=True)


def c_bluff_stop(rig, spec):
    """Niedźwiedź: szarża pozorowana — gwałtowne zatrzymanie, uderzenie łapami o ziemię, sapnięcie."""
    w = spec["withers"]
    G = base_gait(spec, "run")
    set_disp(G)
    st = gait2_stats(rig, G)
    run0 = gait2_frame(rig, G, 0.0, 1.0, st)
    base = idle0(rig, spec)
    brake = deep_copy(base)
    for k in ("FL", "FR"):
        tipadd(brake["legs"][k], y=0.3 * w)
        brake["legs"][k]["theta"] += math.radians(30)
    for k in ("HL", "HR"):
        tipadd(brake["legs"][k], y=0.08 * w)
    offadd(brake, y=-0.02 * w, z=-0.09 * w)
    brake["pel_rot"][0] = 0.05
    set_neck(brake, pitch=-0.35, head_pitch=0.15)
    set_ears(brake, back=0.6)
    n = nfr(1.5)
    keys = [(0.0, run0, {}), (0.2, brake, {"FL": (0.0, 0.6), "FR": (0.1, 0.7), "HL": (0.3, 1.0), "HR": (0.35, 1.0)}),
            (0.42, brake, {}), (1.0, base, {"FL": (0.3, 0.7), "FR": (0.35, 0.75), "HL": (0.5, 0.9), "HR": (0.55, 0.95)})]
    poses = transition(rig, keys, n)
    for f, p in enumerate(poses):
        t = f / n
        slam = env(t, 0.42, 0.52, 0.55, 0.6)
        for k in ("FL", "FR"):
            tipadd(p["legs"][k], z=0.14 * w * slam)
        p["pel_rot"][0] += 0.14 * slam
        pop = pulse(t, 0.66, 0.03) + pulse(t, 0.76, 0.03)
        p["rot"]["jaw"][0] -= 0.3 * pop
        p["breath"] = p.get("breath", 1.0) + 0.06 * pulse(t, 0.6, 0.05) - 0.05 * pulse(t, 0.68, 0.04)
    return dict(poses=poses, loop=False, events=dict(slam=ev(n, 0.6), huff=ev(n, 0.68)))


def c_paw_slam(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)

    def fr(t):
        p = deep_copy(base)
        rise = win(t, 0.05, 0.38) * (1.0 - win(t, 0.4, 0.47))
        after = env(t, 0.47, 0.52, 0.75, 1.0)
        p["pel_rot"][0] += 0.24 * rise - 0.04 * after
        for k in ("FL", "FR"):
            lift_paw(p["legs"][k], rise, w, up=0.22, fwd=0.06, fold=40.0, flex=-20.0)
        offadd(p, z=-0.04 * w * after)
        set_neck(p, pitch=0.1 * rise - 0.3 * after, head_pitch=0.15 * after)
        p["rot"]["jaw"][0] -= 0.35 * pulse(t, 0.52, 0.05) + 0.2 * pulse(t, 0.64, 0.03)
        p["lip"] = [0.015 * w * after] * 2
        set_ears(p, back=0.6 * (rise + after))
        p["breath"] = 1.0 + 0.06 * rise - 0.05 * pulse(t, 0.52, 0.05)
        return p
    n = nfr(1.3)
    return dict(poses=oneshot(n, fr), loop=False, events=dict(slam=ev(n, 0.47)))


def c_stomp(rig, spec):
    """Kopytne: tupnięcie ostrzegawcze przednią racicą (dwa razy), głowa wysoko, ogon w górze."""
    w = spec["withers"]
    base = idle0(rig, spec)
    Aa = spec["anim"]

    def fr(t):
        p = deep_copy(base)
        e = env(t, 0.0, 0.15, 0.85, 1.0)
        for c in (0.35, 0.68):
            k = win(t, c - 0.18, c - 0.06) * (1.0 - win(t, c - 0.03, c))
            lift_paw(p["legs"]["FR"], k, w, up=0.16, fwd=0.04, fold=70.0, flex=-20.0)
            offadd(p, z=-0.012 * w * pulse(t, c, 0.02))
        offadd(p, x=-0.02 * w * e)
        set_neck(p, pitch=0.32 * e, head_pitch=-0.1 * e)
        set_ears(p, back=-0.25 * e)
        set_tail(p, rig, pitch=Aa.get("alert_tail", 0.3) * e)
        return p
    n = nfr(1.2)
    return dict(poses=oneshot(n, fr), loop=False, events=dict(stomp_1=ev(n, 0.35), stomp_2=ev(n, 0.68)))


def c_horn_threat(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)
    deep = 0.75 if spec["id"] == "deer" else 0.6

    def fr(t):
        p = deep_copy(base)
        low = env(t, 0.0, 0.22, 0.82, 1.0)
        shake = env(t, 0.22, 0.3, 0.48, 0.55)
        feint = pulse(t, 0.62, 0.06)
        set_neck(p, pitch=-deep * low, head_pitch=-0.25 * low, yaw=0.2 * osc(t, 6) * shake, roll=0.1 * osc(t, 6) * shake)
        for k in ("FL", "FR"):
            p["legs"][k]["tip"].x *= 1.0 + 0.12 * low
            tipadd(p["legs"][k], y=0.04 * w * low)
        offadd(p, y=0.1 * w * feint - 0.02 * w * low, z=-0.03 * w * low)
        p["pel_rot"][0] -= 0.04 * low
        set_ears(p, back=0.35 * low)
        tail_up(p, rig, 0.4 * low)
        tipadd(p["legs"]["FL"], z=0.06 * w * math.sin(math.pi * win(t, 0.56, 0.66)))
        p["breath"] = 1.0 + 0.04 * low - 0.05 * pulse(t, 0.62, 0.04)
        return p
    n = nfr(1.6)
    return dict(poses=oneshot(n, fr), loop=False, events=dict(feint=ev(n, 0.62)))


def c_growl(rig, spec):
    w = spec["withers"]

    def fr(t):
        p = stand_pose(rig)
        tr = osc(t, 18) * 0.5 + osc(t, 26) * 0.5
        rum = 0.5 + 0.5 * osc(t, 2)
        offadd(p, y=-0.02 * w, z=-0.035 * w)
        p["pel_rot"][0] = -0.04
        set_spine(p, flex=0.03)
        set_neck(p, pitch=-0.3 + 0.01 * tr * rum, head_pitch=0.13, yaw=0.04 * osc(t, 1))
        p["rot"]["jaw"][0] -= 0.06 + 0.02 * tr * rum
        lift = 0.009 * w * (0.7 + 0.3 * rum)
        p["lip"] = [lift, lift]
        set_ears(p, back=0.4)
        tail_up(p, rig, 0.05)
        p["breath"] = 1.0 + 0.025 * osc(t, 2) + 0.006 * tr
        return p
    return dict(poses=looped(nfr(2.0), fr), loop=True)


def c_hackles(rig, spec):
    """Wilk: postawa dominacji — sztywne nogi, wyprostowany, ogon wysoko, uszy do przodu, krok naprzód."""
    w = spec["withers"]
    base = idle0(rig, spec)

    def fr(t):
        p = deep_copy(base)
        e = env(t, 0.0, 0.2, 0.8, 1.0)
        offadd(p, z=0.012 * w * e, y=0.03 * w * win(t, 0.3, 0.55) * (1 - win(t, 0.8, 1.0)))
        p["pel_rot"][0] += 0.04 * e
        for k, c in (("FL", 0.32), ("FR", 0.48)):
            s = math.sin(math.pi * win(t, c - 0.08, c + 0.06))
            tipadd(p["legs"][k], y=0.05 * w * win(t, c - 0.08, c + 0.06) * (1 - win(t, 0.82, 1.0)), z=0.05 * w * s)
        set_neck(p, pitch=0.25 * e, head_pitch=-0.05 * e)
        set_ears(p, back=-0.3 * e)
        tail_up(p, rig, 0.75 * e, wave=0.0)
        p["lip"] = [0.004 * w * e] * 2
        p["breath"] = 1.0 + 0.015 * e
        return p
    return dict(poses=oneshot(nfr(1.8), fr), loop=False)


def c_hiss(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)
    jo = sp(spec)["jaw_open"]

    def fr(t):
        p = deep_copy(base)
        e = env(t, 0.0, 0.18, 0.82, 1.0)
        hs = env(t, 0.15, 0.25, 0.6, 0.72)
        offadd(p, y=-0.08 * w * e, z=-0.12 * w * e)
        for k in ("FL", "FR"):
            tipadd(p["legs"][k], y=0.05 * w * e)
        set_neck(p, pitch=-0.15 * e, head_pitch=0.25 * e)
        set_ears(p, back=1.0 * e)
        p["rot"]["jaw"][0] -= jo * 0.85 * hs
        p["lip"] = [0.02 * w * e] * 2
        swat = env(t, 0.45, 0.55, 0.62, 0.75)
        lift_paw(p["legs"]["FR"], swat, w, up=0.15, fwd=0.08, fold=60.0, flex=-35.0)
        tail_up(p, rig, -0.15 * e, wave=0.4 * e, phase=2 * math.pi * t * 5)
        p["breath"] = 1.0 + 0.05 * win(t, 0.05, 0.15) - 0.07 * hs
        return p
    n = nfr(1.4)
    return dict(poses=oneshot(n, fr), loop=False, events=dict(hiss=ev(n, 0.2)))


def c_roar(rig, spec):
    """Niedźwiedź na czterech łapach: ryk wściekłości z wysuniętym łbem i potrząsaniem."""
    w = spec["withers"]
    base = idle0(rig, spec)
    jo = sp(spec)["jaw_open"]

    def fr(t):
        p = deep_copy(base)
        low = env(t, 0.0, 0.18, 0.22, 0.32)
        roar = env(t, 0.24, 0.34, 0.68, 0.78)
        shake = osc(t, 5) * roar
        set_neck(p, pitch=-0.35 * low + 0.12 * roar, head_pitch=0.22 * roar, yaw=0.12 * shake, roll=0.08 * shake)
        offadd(p, y=0.06 * w * roar - 0.03 * w * low, z=-0.03 * w * low)
        for k in ("FL", "FR"):
            p["legs"][k]["tip"].x *= 1.0 + 0.1 * roar
        p["rot"]["jaw"][0] -= jo * roar + 0.04 * osc(t, 9) * roar
        p["lip"] = [0.025 * w * roar] * 2
        set_ears(p, back=0.7 * (roar + low))
        p["breath"] = 1.0 + 0.08 * win(t, 0.08, 0.26) * (1 - roar) - 0.04 * roar
        return p
    n = nfr(2.2)
    return dict(poses=oneshot(n, fr), loop=False, events=dict(roar_start=ev(n, 0.27), roar_end=ev(n, 0.72)))


def c_snort(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)

    def fr(t):
        p = deep_copy(base)
        toss = pulse(t, 0.3, 0.07)
        e = env(t, 0.0, 0.15, 0.8, 1.0)
        set_neck(p, pitch=0.25 * e + 0.25 * toss, head_pitch=0.15 * toss, yaw=0.05 * toss)
        p["breath"] = 1.0 + 0.05 * win(t, 0.1, 0.27) * (1 - win(t, 0.3, 0.36)) - 0.04 * pulse(t, 0.33, 0.04)
        p["rot"]["jaw"][0] -= 0.04 * pulse(t, 0.33, 0.04)
        set_ears(p, back=-0.25 * e)
        tipadd(p["legs"]["FL"], z=0.05 * w * math.sin(math.pi * win(t, 0.55, 0.67)))
        set_tail(p, rig, pitch=spec["anim"].get("alert_tail", 0.3) * e)
        return p
    n = nfr(1.1)
    return dict(poses=oneshot(n, fr), loop=False, events=dict(snort=ev(n, 0.33)))


# ------------------------------------------------------------------ ataki


def c_bite_quick(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)
    sec = {"bear": 0.6, "lynx": 0.42}.get(spec["id"], 0.45)
    hit = 0.42

    def fr(t):
        p = deep_copy(base)
        prep = env(t, 0.0, hit * 0.6, hit * 0.6, hit)
        strike = win(t, hit * 0.6, hit) * (1 - win(t, hit + 0.05, 1.0))
        offadd(p, y=-0.03 * w * prep + 0.12 * w * strike, z=-0.03 * w * prep)
        p["pel_rot"][0] += -0.04 * prep + 0.02 * strike
        set_neck(p, pitch=-0.18 * prep + 0.05 * strike, head_pitch=-0.05 * prep)
        p["rot"]["jaw"][0] -= 0.5 * win(t, 0.05, hit * 0.85) * (1 - win(t, hit * 0.88, hit))
        p["lip"] = [0.012 * w * (prep + strike)] * 2
        set_ears(p, back=0.5 * (prep + strike))
        tipadd(p["legs"]["FL"], y=0.06 * w * strike, z=0.04 * w * math.sin(math.pi * win(t, hit * 0.5, hit)))
        return p
    n = nfr(sec)
    return dict(poses=oneshot(n, fr), loop=False, hit_time=ev(n, hit))


def c_bite_lunge(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)
    hit = 0.5

    def fr(t):
        p = deep_copy(base)
        prep = env(t, 0.0, 0.28, 0.3, 0.38)
        leap = env(t, 0.3, 0.46, 0.55, 0.85)
        offadd(p, y=-0.05 * w * prep + 0.32 * w * leap, z=-0.08 * w * prep + 0.04 * w * leap)
        p["pel_rot"][0] += -0.05 * prep + 0.06 * env(t, 0.3, 0.42, 0.45, 0.55)
        for k in ("FL", "FR"):
            tipadd(p["legs"][k], y=0.3 * w * leap, z=0.12 * w * math.sin(math.pi * win(t, 0.3, 0.52)))
            p["legs"][k]["theta"] += math.radians(30) * math.sin(math.pi * win(t, 0.3, 0.52))
        for k in ("HL", "HR"):
            tipadd(p["legs"][k], y=0.14 * w * win(t, 0.4, 0.62) * (1 - win(t, 0.7, 0.95)), z=0.06 * w * math.sin(math.pi * win(t, 0.38, 0.62)))
        set_neck(p, pitch=-0.25 * prep + 0.1 * leap, head_pitch=-0.1 * prep)
        p["rot"]["jaw"][0] -= 0.6 * win(t, 0.25, hit * 0.9) * (1 - win(t, hit * 0.92, hit))
        p["lip"] = [0.014 * w * (prep + leap)] * 2
        set_ears(p, back=0.6 * (prep + leap))
        tail_up(p, rig, 0.3 * leap)
        return p
    n = nfr(0.9)
    return dict(poses=oneshot(n, fr), loop=False, hit_time=ev(n, hit), events=dict(takeoff=ev(n, 0.32), land=ev(n, 0.55)))


def c_bite_shake(rig, spec):
    """Wilk: chwyt i szarpanie — ugryzienie, potrząsanie łbem z odciąganiem, drugi kontakt."""
    w = spec["withers"]
    base = idle0(rig, spec)
    h1, h2 = 0.25, 0.55

    def fr(t):
        p = deep_copy(base)
        go = win(t, 0.08, h1)
        hold = env(t, h1, h1 + 0.05, 0.78, 0.95)
        shake = env(t, 0.3, 0.36, 0.72, 0.78)
        offadd(p, y=0.14 * w * go * (1 - win(t, 0.3, 0.6)) - 0.08 * w * hold * win(t, 0.3, 0.6), z=-0.04 * w * hold)
        for k in ("FL", "FR"):
            tipadd(p["legs"][k], y=0.06 * w * hold)
        for k in ("HL", "HR"):
            tipadd(p["legs"][k], y=-0.04 * w * hold)
        p["pel_rot"][0] += -0.03 * hold
        set_neck(p, pitch=-0.2 * hold - 0.1 * go * (1 - hold), yaw=0.35 * osc(t, 7) * shake, roll=0.2 * osc(t, 7) * shake, head_pitch=0.05 * hold)
        p["rot"]["jaw"][0] -= 0.5 * win(t, 0.0, h1 * 0.85) * (1 - win(t, h1 * 0.9, h1)) + 0.06 * hold
        p["lip"] = [0.016 * w * (go + hold) * 0.6] * 2
        set_ears(p, back=0.7 * (go + hold) * 0.6)
        tail_up(p, rig, 0.2 * hold, wave=0.1 * shake, phase=2 * math.pi * t * 7)
        return p
    n = nfr(1.4)
    return dict(poses=oneshot(n, fr), loop=False, hit_time=ev(n, h1), hit_times=[ev(n, h1), ev(n, h2)])


def c_pounce(rig, spec):
    """Ryś: skok z przyczajenia — eksplozja z zadu, lot z wyciągniętymi przednimi łapami, uderzenie przy
    lądowaniu (hit_time), przytrzymanie i powrót do stania. Zaczyna się pozą klipu Crouch."""
    w = spec["withers"]
    cr = crouch_base(rig, spec)
    base = idle0(rig, spec)
    hit = 0.6

    def fr(t):
        p = deep_lerp(cr, base, win(t, 0.25, 0.42))
        load = env(t, 0.0, 0.2, 0.22, 0.28)
        fly = env(t, 0.22, 0.32, 0.56, 0.62)
        grab = env(t, 0.58, 0.62, 0.72, 0.95)
        offadd(p, y=-0.03 * w * load + 0.2 * w * fly + 0.06 * w * grab, z=-0.04 * w * load + 0.08 * w * fly - 0.05 * w * grab)
        p["pel_rot"][0] += 0.22 * env(t, 0.22, 0.3, 0.38, 0.5) - 0.1 * env(t, 0.45, 0.55, 0.62, 0.75)
        for k in ("FL", "FR"):
            L = p["legs"][k]
            tipadd(L, y=0.34 * w * fly + 0.12 * w * grab, z=0.22 * w * fly * (1 - win(t, 0.48, 0.6)))
            L["theta"] = L["theta"] + math.radians(65) * fly
            L["toe_rel"] = max(L.get("toe_rel", 0.0), fly)
            L["toe_flex"] = L.get("toe_flex", 0.0) + math.radians(-35) * (fly + grab)
        for k in ("HL", "HR"):
            tipadd(p["legs"][k], y=0.06 * w * load - 0.2 * w * fly, z=0.16 * w * env(t, 0.28, 0.36, 0.52, 0.62))
        set_neck(p, pitch=-0.1 * load + 0.1 * fly - 0.2 * grab, head_pitch=0.1 * grab)
        p["rot"]["jaw"][0] -= 0.65 * env(t, 0.4, 0.5, 0.62, 0.68)
        p["lip"] = [0.015 * w * (fly + grab)] * 2
        set_ears(p, back=0.8 * (fly + grab + load) / 1.5)
        tail_up(p, rig, 0.4 * fly)
        return p
    n = nfr(1.1)
    return dict(poses=oneshot(n, fr), loop=False, hit_time=ev(n, hit), events=dict(takeoff=ev(n, 0.24), land=ev(n, 0.58)))


def c_swipe_quick(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)
    hit = 0.42

    def fr(t):
        p = deep_copy(base)
        raise_ = env(t, 0.0, 0.32, 0.35, 0.45)
        strike = env(t, 0.32, hit, hit + 0.05, 0.9)
        L = p["legs"]["FR"]
        tipadd(L, x=-0.06 * w * strike, y=0.1 * w * raise_ + 0.28 * w * strike, z=0.25 * w * raise_ + 0.05 * w * strike)
        L["theta"] = L["theta"] + math.radians(80) * raise_ + math.radians(35) * strike
        L["toe_rel"] = max(raise_, strike)
        L["toe_flex"] = math.radians(-35) * (raise_ + strike)
        p["pel_rot"][0] += 0.1 * raise_
        offadd(p, x=-0.015 * w * raise_, y=0.06 * w * strike)
        set_neck(p, pitch=-0.1 * strike, yaw=-0.15 * strike)
        set_ears(p, back=0.9 * (raise_ + strike))
        p["rot"]["jaw"][0] -= 0.35 * (raise_ + strike) * 0.6
        p["lip"] = [0.015 * w * (raise_ + strike)] * 2
        return p
    n = nfr(0.55)
    return dict(poses=oneshot(n, fr), loop=False, hit_time=ev(n, hit))


def c_maul(rig, spec):
    """Niedźwiedź: kombinacja trzech zamachów (prawa, lewa, prawa), każdy z naciskiem całego cielska."""
    w = spec["withers"]
    base = idle0(rig, spec)
    hits = (0.27, 0.52, 0.77)

    def fr(t):
        p = deep_copy(base)
        tot = env(t, 0.0, 0.12, 0.85, 1.0)
        prog = 0.0
        for i, c in enumerate(hits):
            k = "FR" if i % 2 == 0 else "FL"
            sx = -1.0 if k == "FR" else 1.0
            r = win(t, c - 0.17, c - 0.05) * (1 - win(t, c - 0.05, c))
            d = win(t, c - 0.05, c) * (1 - win(t, c + 0.03, c + 0.12))
            L = p["legs"][k]
            tipadd(L, x=0.06 * w * sx * d, y=0.12 * w * r + 0.24 * w * d, z=0.42 * w * r)
            L["theta"] = L["theta"] + math.radians(70) * r
            L["toe_rel"] = max(L.get("toe_rel", 0.0), r)
            p["pel_rot"][0] += 0.18 * r
            p["pel_rot"][1] += 0.06 * sx * (r + d)
            set_neck(p, yaw=-0.2 * sx * d, pitch=-0.15 * d)
            prog += win(t, c - 0.05, c)
        offadd(p, y=0.05 * w * prog * (1 - win(t, 0.85, 1.0)), z=-0.03 * w * tot)
        p["rot"]["jaw"][0] -= 0.55 * tot
        p["lip"] = [0.02 * w * tot] * 2
        set_ears(p, back=0.7 * tot)
        p["breath"] = 1.0 + 0.05 * tot
        return p
    n = nfr(1.8)
    hl = [ev(n, h) for h in hits]
    return dict(poses=oneshot(n, fr), loop=False, hit_time=hl[0], hit_times=hl)


def c_headbutt_charge(rig, spec):
    """Koza: wspięcie na tylne nogi i spadające uderzenie rogami (cios ciężki)."""
    w = spec["withers"]
    base = idle0(rig, spec)
    hit = 0.55

    def fr(t):
        p = deep_copy(base)
        rear = win(t, 0.05, 0.38) * (1 - win(t, 0.4, hit))
        strike = win(t, 0.42, hit) * (1 - win(t, 0.62, 0.95))
        p["pel_rot"][0] += 0.5 * rear - 0.12 * strike
        offadd(p, y=-0.06 * w * rear + 0.26 * w * strike, z=0.02 * w * rear - 0.04 * w * strike)
        for k in ("HL", "HR"):
            tipadd(p["legs"][k], y=0.08 * w * rear)
        for k in ("FL", "FR"):
            L = p["legs"][k]
            tipadd(L, y=0.14 * w * win(t, 0.3, hit) * (1 - win(t, 0.65, 0.95)))
            L["theta"] = L["theta"] - math.radians(65) * rear
            L["toe_rel"] = rear
        set_neck(p, pitch=0.3 * rear - 0.85 * strike, head_pitch=-0.45 * strike)
        set_ears(p, back=0.5 * (rear + strike))
        tail_up(p, rig, 0.4 * (rear + strike))
        p["breath"] = 1.0 + 0.05 * rear - 0.05 * pulse(t, hit, 0.04)
        return p
    n = nfr(1.3)
    return dict(poses=oneshot(n, fr), loop=False, hit_time=ev(n, hit))


def c_hoof_strike(rig, spec):
    """Jeleń: stanięcie dęba i cios przednimi racicami (najpierw lewa, potem prawa)."""
    w = spec["withers"]
    base = idle0(rig, spec)
    hit = 0.55

    def fr(t):
        p = deep_copy(base)
        rear = win(t, 0.05, 0.36) * (1 - win(t, 0.5, 0.68))
        p["pel_rot"][0] += 0.4 * rear
        offadd(p, y=-0.05 * w * rear)
        for k in ("HL", "HR"):
            tipadd(p["legs"][k], y=0.06 * w * rear)
        for k, c in (("FL", 0.48), ("FR", 0.56)):
            L = p["legs"][k]
            up = rear * (1 - win(t, c - 0.08, c))
            down = win(t, c - 0.08, c) * (1 - win(t, 0.62, 0.9))
            tipadd(L, y=0.12 * w * up + 0.3 * w * down, z=0.1 * w * up)
            L["theta"] = L["theta"] + math.radians(75) * up + math.radians(20) * down
            L["toe_rel"] = max(up, down)
        set_neck(p, pitch=-0.25 * rear - 0.15 * env(t, 0.5, 0.58, 0.65, 0.9), head_pitch=0.1 * rear)
        set_ears(p, back=0.8 * rear)
        tail_up(p, rig, 0.6 * rear)
        return p
    n = nfr(1.2)
    return dict(poses=oneshot(n, fr), loop=False, hit_time=ev(n, hit))


def c_attack_miss(rig, spec):
    """Chybienie: wypad przestrzelony za cel, potknięcie przednią łapą, otrząśnięcie i powrót."""
    w = spec["withers"]
    base = idle0(rig, spec)
    kind = spec["anim"]["attack"]
    wh = 0.35

    def fr(t):
        p = deep_copy(base)
        go = win(t, 0.08, wh) * (1 - win(t, 0.5, 0.95))
        trip = env(t, 0.38, 0.48, 0.55, 0.7)
        offadd(p, y=0.26 * w * go, z=-0.05 * w * trip)
        p["pel_rot"][0] += -0.1 * trip
        tipadd(p["legs"]["FL"], y=0.2 * w * win(t, 0.3, 0.5) * (1 - win(t, 0.65, 0.95)), z=0.06 * w * math.sin(math.pi * win(t, 0.3, 0.5)))
        tipadd(p["legs"]["FR"], y=0.15 * w * win(t, 0.4, 0.58) * (1 - win(t, 0.7, 0.98)), z=0.05 * w * math.sin(math.pi * win(t, 0.4, 0.58)))
        sh = env(t, 0.62, 0.68, 0.85, 0.92)
        if kind in ("bite", "pounce"):
            p["rot"]["jaw"][0] -= 0.5 * win(t, 0.05, wh * 0.85) * (1 - win(t, wh * 0.9, wh))
            set_neck(p, pitch=-0.15 * go)
        elif kind == "swipe":
            L = p["legs"]["FR"]
            r = env(t, 0.05, 0.25, 0.25, wh)
            tipadd(L, x=-0.12 * w * win(t, 0.25, wh) * (1 - win(t, 0.5, 0.8)), z=0.4 * w * r)
            L["theta"] = L["theta"] + math.radians(70) * r
            p["pel_rot"][0] += 0.2 * r
        else:
            set_neck(p, pitch=-0.6 * env(t, 0.1, 0.3, 0.4, 0.6), head_pitch=-0.3 * env(t, 0.1, 0.3, 0.4, 0.6))
        set_neck(p, yaw=0.25 * osc(t, 10) * sh, roll=0.15 * osc(t, 10) * sh)
        set_ears(p, back=0.5 * go + 0.3 * sh)
        return p
    n = nfr(0.95)
    return dict(poses=oneshot(n, fr), loop=False, events=dict(whiff=ev(n, wh)))


def c_attack_recoil(rig, spec):
    """Atak przerwany (sparowany, odbity): odrzut łba i tułowia, krok w tył, otrząśnięcie."""
    w = spec["withers"]
    base = idle0(rig, spec)

    def fr(t):
        p = deep_copy(base)
        k = win(t, 0.0, 0.1) * (1 - win(t, 0.18, 0.75))
        offadd(p, y=-0.12 * w * k, z=-0.03 * w * k)
        p["pel_rot"][0] += 0.06 * k
        for leg, c in (("FL", 0.22), ("FR", 0.32)):
            tipadd(p["legs"][leg], y=-0.06 * w * win(t, c - 0.1, c) * (1 - win(t, 0.6, 0.95)), z=0.04 * w * math.sin(math.pi * win(t, c - 0.1, c)))
        sh = env(t, 0.4, 0.46, 0.66, 0.75)
        set_neck(p, pitch=0.35 * k, head_pitch=0.15 * k, yaw=0.25 * osc(t, 9) * sh, roll=0.12 * osc(t, 9) * sh)
        set_ears(p, back=0.8 * k + 0.3 * sh)
        p["rot"]["jaw"][0] -= 0.1 * k
        tail_up(p, rig, -0.3 * k)
        return p
    return dict(poses=oneshot(nfr(0.7), fr), loop=False)


# ------------------------------------------------------------------ reakcje na trafienia


def hit_profile(t):
    return math.sin(math.pi * min(t / 0.25, 1.0) * 0.5) * (1 - ease((t - 0.2) / 0.8)) if t > 0 else 0.0


def c_hit_dir(direction):
    """Trafienie z boku (left/right) albo od tyłu (back); Hit z wl_anim = z przodu."""
    def fn(rig, spec):
        w = spec["withers"]
        n = spec["anim"].get("hit_frames", 12)
        sx = {"left": 1.0, "right": -1.0}.get(direction, 0.0)  # cios z lewej spycha w prawo (+X)

        def fr(t):
            k = hit_profile(t)
            p = stand_pose(rig)
            if direction == "back":
                offadd(p, y=0.05 * w * k, z=-0.02 * w * k)
                p["pel_rot"] = [-0.08 * k, 0.03 * k, 0.0]
                set_spine(p, flex=0.06 * k, yaw=0.08 * k)
                set_neck(p, pitch=0.12 * k, yaw=0.55 * k, head_yaw=0.25 * k)
                tail_up(p, rig, -0.8 * k)
                for leg in ("HL", "HR"):
                    tipadd(p["legs"][leg], z=0.06 * w * math.sin(math.pi * min(t / 0.4, 1.0)))
            else:
                offadd(p, x=0.06 * w * k * sx, y=-0.01 * w * k, z=-0.02 * w * k)
                p["pel_rot"] = [0.02 * k, 0.14 * k * sx, 0.06 * k * sx]
                set_spine(p, yaw=-0.18 * k * sx, roll=0.08 * k * sx)
                set_neck(p, pitch=0.1 * k, yaw=0.45 * k * sx, head_yaw=0.15 * k * sx, roll=0.15 * k * sx)
                tail_up(p, rig, -0.4 * k, yaw=0.3 * k * sx)
                for leg in ("FR", "HR") if sx > 0 else ("FL", "HL"):
                    tipadd(p["legs"][leg], x=0.05 * w * sx * win(t, 0.05, 0.3) * (1 - win(t, 0.55, 1.0)),
                           z=0.04 * w * math.sin(math.pi * win(t, 0.05, 0.3)))
            set_ears(p, back=0.7 * k)
            p["rot"]["jaw"][0] -= 0.22 * k
            p["lip"] = [0.008 * w * k, 0.008 * w * k]
            return p
        return dict(poses=oneshot(n, fr), loop=False)
    return fn


def c_hit_heavy(rig, spec):
    w = spec["withers"]

    def fr(t):
        k = win(t, 0.0, 0.12) * (1 - win(t, 0.3, 0.95))
        p = stand_pose(rig)
        offadd(p, y=-0.08 * w * k, z=-0.1 * w * k)
        p["pel_rot"] = [0.05 * k, -0.1 * k, 0.05 * k]
        for leg in ("FL", "FR"):
            tipadd(p["legs"][leg], y=0.04 * w * k)
        for leg, c in (("FR", 0.35), ("FL", 0.48)):
            tipadd(p["legs"][leg], y=-0.06 * w * win(t, c - 0.12, c) * (1 - win(t, 0.65, 0.95)), z=0.04 * w * math.sin(math.pi * win(t, c - 0.12, c)))
        set_spine(p, flex=0.08 * k, roll=0.06 * k)
        set_neck(p, pitch=-0.35 * k, yaw=-0.3 * k, roll=0.2 * k)
        set_ears(p, back=0.9 * k)
        tail_up(p, rig, -0.6 * k)
        p["rot"]["jaw"][0] -= 0.35 * env(t, 0.02, 0.1, 0.3, 0.45)
        return p
    n = nfr(0.75)
    return dict(poses=oneshot(n, fr), loop=False)


def c_stagger(rig, spec):
    """Zachwianie: zatoczenie w bok z przestawianiem łap, chwianie się i odzyskanie równowagi."""
    w = spec["withers"]
    base = idle0(rig, spec)

    def fr(t):
        p = deep_copy(base)
        sw = win(t, 0.0, 0.3) * (1 - win(t, 0.55, 0.95))
        offadd(p, x=0.1 * w * sw, z=-0.05 * w * sw)
        p["pel_rot"][1] += 0.12 * sw * math.cos(math.pi * win(t, 0.1, 0.7))
        steps = (("FR", 0.12, 0.27), ("HR", 0.18, 0.33), ("FL", 0.3, 0.45), ("HL", 0.36, 0.5),
                 ("FR", 0.58, 0.72), ("HR", 0.64, 0.78), ("FL", 0.72, 0.86), ("HL", 0.78, 0.92))
        for leg, a, b in steps:
            tipadd(p["legs"][leg], z=0.045 * w * math.sin(math.pi * win(t, a, b)))
        for leg, a, b in steps[:4]:
            tipadd(p["legs"][leg], x=0.1 * w * win(t, a, b) * (1 - win(t, a + 0.46, b + 0.46)))
        set_neck(p, pitch=-0.25 * sw, yaw=0.25 * osc(t, 1.5) * sw, roll=-0.15 * sw)
        set_ears(p, back=0.5 * sw)
        tail_up(p, rig, -0.3 * sw, yaw=-0.3 * sw)
        return p
    return dict(poses=oneshot(nfr(1.1), fr), loop=False)


def c_knockback(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)

    def fr(t):
        p = deep_copy(base)
        k = win(t, 0.0, 0.1) * (1 - win(t, 0.45, 0.85))
        offadd(p, y=-0.12 * w * k, z=-0.05 * w * k)
        p["pel_rot"][0] += 0.08 * k
        for leg in ("FL", "FR"):
            tipadd(p["legs"][leg], y=0.12 * w * k)
            p["legs"][leg]["theta"] += math.radians(22) * k
        for leg in ("HL", "HR"):
            tipadd(p["legs"][leg], y=-0.03 * w * k)
        tipadd(p["legs"]["FL"], z=0.05 * w * math.sin(math.pi * win(t, 0.5, 0.68)))
        tipadd(p["legs"]["FR"], z=0.05 * w * math.sin(math.pi * win(t, 0.6, 0.78)))
        set_neck(p, pitch=0.3 * k, head_pitch=0.1 * k)
        set_ears(p, back=0.8 * k)
        tail_up(p, rig, -0.4 * k)
        p["rot"]["jaw"][0] -= 0.2 * k
        return p
    return dict(poses=oneshot(nfr(0.8), fr), loop=False)


def knock_pose(rig, spec):
    if "_knock" not in spec:
        spec["_knock"] = death_pose_s(rig, spec, 1.0, alive=True)
    return deep_copy(spec["_knock"])


def c_knockdown(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)
    kp = knock_pose(rig, spec)
    stg = deep_copy(base)
    offadd(stg, x=0.04 * w, y=-0.03 * w, z=-0.12 * w)
    stg["pel_rot"] = [-0.06, 0.3, 0.05]
    for k in LEGS:
        tipadd(stg["legs"][k], x=0.06 * w * (1 if k[1] == "R" else 0.4))
    set_neck(stg, pitch=-0.3, yaw=0.2, roll=0.25)
    set_ears(stg, back=0.7)
    tail_up(stg, rig, -0.5)
    stg["rot"]["jaw"][0] -= 0.25
    stg = A.ground_clamp(rig, stg)
    n = nfr(1.0)
    tf = 0.62
    nf = int(n * tf)
    keys = [(0.0, base, {}), (0.3, stg, {"FR": (0.0, 0.7), "HR": (0.1, 0.8), "FL": (0.3, 1.0), "HL": (0.35, 1.0)}),
            (1.0, kp, {"FR": (0.0, 0.7), "HR": (0.05, 0.75), "FL": (0.15, 0.95), "HL": (0.2, 1.0)})]
    poses = transition(rig, keys, nf, arcs=0.0)
    for f in range(nf + 1, n + 1):
        u = (f - nf) / max(n - nf, 1)
        p = deep_copy(kp)
        offadd(p, z=math.sin(math.pi * min(u / 0.4, 1.0)) * (1 - u) * 0.03 * w)
        set_neck(p, pitch=0.1 * math.sin(math.pi * min(u / 0.5, 1.0)) * (1 - u))
        poses.append(p)
    return dict(poses=poses, loop=False, events=dict(ground=ev(n, tf)))


def c_down(rig, spec):
    """Leżenie po powaleniu: ciężki oddech, słabe przebieranie łapami, próby uniesienia łba."""
    w = spec["withers"]
    kp = knock_pose(rig, spec)

    def fr(t):
        p = deep_copy(kp)
        p["breath"] = 1.0 + 0.06 * osc(t, 3)
        offadd(p, z=0.003 * w * osc(t, 3))
        for k, ph in (("FL", 0.0), ("HL", 0.3)):
            tipadd(p["legs"][k], y=0.03 * w * osc(t, 2, ph), z=0.015 * w * max(0.0, osc(t, 2, ph)))
        set_neck(p, pitch=0.08 * env(t, 0.3, 0.45, 0.6, 0.8))
        p["rot"]["jaw"][0] -= 0.05 * (0.5 + 0.5 * osc(t, 3))
        return p
    return dict(poses=looped(nfr(2.0), fr), loop=True)


def c_get_up(rig, spec):
    """Wstawanie po upadku: przetoczenie z boku na mostek, przednie łapy, zad, otrząśnięcie."""
    w = spec["withers"]
    kp = knock_pose(rig, spec)
    lie = deep_copy(spec["_lie"])
    mid = deep_copy(spec["_mid"])
    base = idle0(rig, spec)
    st = stand_pose(rig)
    n = nfr(1.5)
    if spec["anim"]["lying"] == "sphinx":
        keys = [(0.0, kp, {}), (0.3, lie, {"HL": (0.1, 0.9), "HR": (0.0, 0.8), "FL": (0.2, 1.0), "FR": (0.1, 0.9)}),
                (0.6, mid, {"FL": (0.0, 0.7), "FR": (0.1, 0.8)}),
                (0.86, st, {"HL": (0.0, 0.75), "HR": (0.1, 0.85), "FL": (0.0, 0.6), "FR": (0.0, 0.6)}), (1.0, base, {})]
    else:
        keys = [(0.0, kp, {}), (0.3, lie, {"HL": (0.1, 0.9), "HR": (0.0, 0.8), "FL": (0.2, 1.0), "FR": (0.1, 0.9)}),
                (0.6, mid, {"HL": (0.0, 0.85), "HR": (0.1, 0.95)}),
                (0.86, st, {"FL": (0.0, 0.7), "FR": (0.2, 0.9)}), (1.0, base, {})]
    poses = transition(rig, keys, n)
    for f, p in enumerate(poses):
        t = f / n
        sh = env(t, 0.86, 0.9, 0.95, 1.0)
        set_neck(p, yaw=0.15 * osc(t, 12) * sh)
    return dict(poses=poses, loop=False)


def stun_frame(rig, spec, t):
    w = spec["withers"]
    p = stand_pose(rig)
    for k in LEGS:
        p["legs"][k]["tip"].x *= 1.2
    offadd(p, x=0.02 * w * osc(t, 1), z=-0.04 * w)
    p["pel_rot"][1] += 0.05 * osc(t, 1, 0.1)
    set_neck(p, pitch=-0.35 + 0.05 * osc(t, 1, 0.25), roll=0.25 * osc(t, 1), yaw=0.2 * osc(t, 1, 0.25), head_pitch=0.05)
    set_ears(p, back=0.4, out=0.3)
    p["rot"]["jaw"][0] -= 0.08
    tail_up(p, rig, -0.3)
    p["breath"] = 1.0 + 0.05 * osc(t, 2)
    return p


def c_stun(rig, spec):
    return dict(poses=looped(nfr(2.0), lambda t: stun_frame(rig, spec, t)), loop=True)


def c_stun_recover(rig, spec):
    s0 = stun_frame(rig, spec, 0.0)
    base = idle0(rig, spec)

    def fr(t):
        p = deep_lerp(s0, base, win(t, 0.1, 0.85))
        sh = env(t, 0.22, 0.28, 0.62, 0.72)
        set_neck(p, yaw=0.35 * osc(t, 8) * sh, roll=0.25 * osc(t, 8, 0.25) * sh)
        add_rot(p, "ear_L", 0.0, 0.0, 0.4 * osc(t, 8) * sh)
        add_rot(p, "ear_R", 0.0, 0.0, -0.4 * osc(t, 8) * sh)
        return p
    return dict(poses=oneshot(nfr(1.1), fr), loop=False)


def c_yelp(rig, spec):
    w = spec["withers"]
    jo = sp(spec)["jaw_open"]

    def fr(t):
        k = win(t, 0.0, 0.12) * (1 - win(t, 0.25, 0.95))
        p = stand_pose(rig)
        hop = math.sin(math.pi * win(t, 0.05, 0.35))
        for leg in ("HL", "HR"):
            tipadd(p["legs"][leg], z=0.1 * w * hop)
        p["pel_rot"][0] += -0.08 * hop
        offadd(p, z=0.02 * w * hop, y=-0.03 * w * k)
        set_neck(p, yaw=0.5 * k, pitch=0.1 * k, head_yaw=0.2 * k)
        tail_up(p, rig, -0.8 * k)
        set_ears(p, back=0.9 * k)
        p["rot"]["jaw"][0] -= jo * 0.5 * env(t, 0.08, 0.15, 0.3, 0.42)
        return p
    n = nfr(0.55)
    return dict(poses=oneshot(n, fr), loop=False, events=dict(yelp=ev(n, 0.18)))


def c_stumble(rig, spec):
    """Utrata równowagi: przednia łapa ugina się, pierś opada, łapa łapie podparcie, stabilizacja."""
    w = spec["withers"]
    base = idle0(rig, spec)

    def fr(t):
        p = deep_copy(base)
        buck = env(t, 0.1, 0.3, 0.38, 0.55)
        L = p["legs"]["FL"]
        L["theta"] = L["theta"] + math.radians(45) * buck
        tipadd(L, y=-0.03 * w * buck + 0.1 * w * win(t, 0.38, 0.52) * (1 - win(t, 0.7, 0.95)),
               z=0.05 * w * math.sin(math.pi * win(t, 0.38, 0.52)))
        p["pel_rot"][0] -= 0.12 * buck
        p["pel_rot"][1] -= 0.06 * buck
        offadd(p, z=-0.06 * w * buck, x=-0.02 * w * buck)
        set_neck(p, pitch=-0.25 * buck + 0.15 * env(t, 0.5, 0.6, 0.7, 0.9))
        set_ears(p, back=0.4 * buck)
        return p
    return dict(poses=oneshot(nfr(0.9), fr), loop=False)


# ------------------------------------------------------------------ bezczynność


def c_idle_2(rig, spec):
    """Drugi wariant Idle: przeniesienie ciężaru z przestawieniem tylnej łapy, wolniejszy oddech."""
    w = spec["withers"]
    Aa = spec["anim"]

    def fr(t):
        p = stand_pose(rig)
        br = osc(t, 4)
        p["breath"] = 1.0 + 0.03 * br
        sh = osc(t, 1, 0.1)
        offadd(p, x=0.02 * w * sh, z=0.002 * br - 0.004 * w)
        p["pel_rot"] = [0.006 * br, 0.035 * sh, 0.01 * sh]
        set_spine(p, roll=-0.03 * sh)
        s = env(t, 0.22, 0.32, 0.7, 0.8)
        tipadd(p["legs"]["HR"], x=0.03 * w * s, y=-0.03 * w * s,
               z=0.035 * w * (math.sin(math.pi * win(t, 0.22, 0.32)) + math.sin(math.pi * win(t, 0.7, 0.8))))
        look = 0.6 * osc(t, 1, 0.3) + 0.4 * osc(t, 2, 0.6)
        set_neck(p, pitch=Aa.get("idle_neck", 0.0) - 0.08 + 0.03 * osc(t, 2), yaw=0.3 * look, head_yaw=0.12 * look,
                 head_pitch=Aa.get("idle_head", 0.0) + 0.03 * osc(t, 3))
        set_ears(p, back=Aa.get("ears_rest", 0.1) + 0.05, l_extra=-0.4 * pulse(t, 0.45, 0.02), r_extra=0.25 * osc(t, 1))
        tail_up(p, rig, Aa.get("tail_rest", 0.0), wave=Aa.get("tail_idle_wave", 0.15) * 0.7, phase=2 * math.pi * t * 2)
        return p
    return dict(poses=looped(nfr(5.0), fr), loop=True)


def c_idle_flick(rig, spec):
    """Strzygnięcia uszami i ogonem, potrząśnięcie łbem (owady), tupnięcie tylną łapą."""
    w = spec["withers"]
    base = idle0(rig, spec)

    def fr(t):
        p = deep_copy(base)
        add_rot(p, "ear_L", -0.6 * pulse(t, 0.15, 0.015) - 0.5 * pulse(t, 0.21, 0.015), 0.0, 0.2 * pulse(t, 0.15, 0.02))
        add_rot(p, "ear_R", -0.6 * pulse(t, 0.5, 0.015), 0.0, -0.25 * pulse(t, 0.5, 0.02))
        sh = env(t, 0.55, 0.58, 0.66, 0.7)
        set_neck(p, roll=0.12 * osc(t, 18) * sh, yaw=0.05 * osc(t, 18) * sh)
        set_tail(p, rig, yaw=0.6 * (pulse(t, 0.3, 0.03) - pulse(t, 0.8, 0.03)), pitch=0.15 * pulse(t, 0.3, 0.03))
        p["breath"] = p["breath"] + 0.01 * pulse(t, 0.4, 0.02)
        tipadd(p["legs"]["HL"], z=0.04 * w * math.sin(math.pi * win(t, 0.84, 0.92)))
        return p
    return dict(poses=oneshot(nfr(2.0), fr), loop=False)


def c_pant(rig, spec):
    w = spec["withers"]
    pa = sp(spec)["pant"]

    def fr(t):
        p = stand_pose(rig)
        br = osc(t, 3)
        p["breath"] = 1.0 + 0.07 * br
        offadd(p, z=0.006 * w * br - 0.01 * w)
        p["pel_rot"][0] = 0.01 * br
        set_spine(p, pitch=0.015 * br)
        set_neck(p, pitch=-0.18 + 0.02 * br, head_pitch=0.05, yaw=0.08 * osc(t, 1))
        p["rot"]["jaw"][0] -= (0.22 + 0.06 * osc(t, 6)) * pa
        p["lip"] = [-0.002 * w * pa] * 2
        set_ears(p, back=0.15)
        tail_up(p, rig, -0.1, wave=0.05, phase=2 * math.pi * t)
        return p
    return dict(poses=looped(nfr(2.0), fr), loop=True)


def c_scratch(rig, spec):
    """Drapanie tylną łapą (szyja, ucho); kopytne sięgają racicą łba, głowa wychodzi łapie naprzeciw."""
    w = spec["withers"]
    base = idle0(rig, spec)
    ung = is_ung(spec)

    def fr(t):
        p = deep_copy(base)
        e = env(t, 0.05, 0.25, 0.78, 0.95)
        sc = env(t, 0.25, 0.3, 0.72, 0.78)
        L = p["legs"]["HR"]
        tipadd(L, x=0.02 * w * e, y=(0.28 + 0.05 * osc(t, 9) * sc) * w * e, z=(0.28 + 0.03 * osc(t, 9, 0.25) * sc) * w * e)
        L["mode"] = "expl"
        L["theta"] = L["theta"] + math.radians(60) * e
        L["toe_rel"] = e
        offadd(p, x=-0.03 * w * e, z=-0.03 * w * e)
        p["pel_rot"][1] -= 0.06 * e
        set_neck(p, pitch=(-0.4 if ung else -0.2) * e, yaw=(-0.9 if ung else -0.45) * e, roll=0.25 * e, head_yaw=-0.2 * e)
        add_rot(p, "ear_R", -0.3 * sc * (0.5 + 0.5 * osc(t, 9)), 0.0, 0.0)
        set_spine(p, yaw=-0.12 * e)
        return p
    return dict(poses=oneshot(nfr(2.4), fr), loop=False)


def c_tree_rub(rig, spec):
    """Niedźwiedź: ocieranie grzbietu (o pień) — półwspięcie i kołysanie, łeb uniesiony."""
    w = spec["withers"]
    base = idle0(rig, spec)

    def fr(t):
        p = deep_copy(base)
        up = env(t, 0.0, 0.2, 0.82, 1.0)
        sw = osc(t, 3) * env(t, 0.2, 0.28, 0.75, 0.82)
        p["pel_rot"][0] += 0.45 * up
        p["pel_rot"][1] += 0.08 * sw
        offadd(p, x=0.05 * w * sw, y=-0.04 * w * up)
        for k in ("FL", "FR"):
            lift_paw(p["legs"][k], up, w, up=0.32, fwd=0.08, fold=40.0, flex=10.0)
        for k in ("HL", "HR"):
            tipadd(p["legs"][k], y=0.08 * w * up)
        set_neck(p, pitch=-0.25 * up, head_pitch=0.3 * up, roll=-0.1 * sw)
        p["rot"]["jaw"][0] -= 0.08 * up
        set_ears(p, back=0.2 * up)
        return p
    return dict(poses=oneshot(nfr(3.2), fr), loop=False)


def c_shake_off(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)

    def fr(t):
        p = deep_copy(base)
        brace = env(t, 0.0, 0.12, 0.85, 1.0)
        for k in LEGS:
            p["legs"][k]["tip"].x *= 1.0 + 0.12 * brace
        offadd(p, z=-0.03 * w * brace)
        a_h = env(t, 0.12, 0.2, 0.5, 0.6)
        a_c = env(t, 0.2, 0.28, 0.6, 0.7)
        a_p = env(t, 0.28, 0.36, 0.68, 0.78)
        a_t = env(t, 0.36, 0.44, 0.76, 0.86)
        set_neck(p, roll=0.35 * osc(t, 12) * a_h, yaw=0.12 * osc(t, 12, 0.25) * a_h)
        set_spine(p, roll=0.25 * osc(t, 12, 0.15) * a_c)
        p["pel_rot"][1] += 0.12 * osc(t, 12, 0.3) * a_p
        offadd(p, x=0.01 * w * osc(t, 12, 0.3) * a_p)
        set_tail(p, rig, yaw=0.6 * osc(t, 12, 0.45) * a_t)
        add_rot(p, "ear_L", 0.0, 0.0, 0.6 * osc(t, 12, 0.1) * a_h)
        add_rot(p, "ear_R", 0.0, 0.0, -0.6 * osc(t, 12, 0.1) * a_h)
        return p
    return dict(poses=oneshot(nfr(1.4), fr), loop=False)


def c_stretch(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)
    ung = is_ung(spec)

    def fr(t):
        p = deep_copy(base)
        if not ung:
            bow = env(t, 0.08, 0.35, 0.52, 0.68)
            for k in ("FL", "FR"):
                L = p["legs"][k]
                tipadd(L, y=0.3 * w * bow, z=0.03 * w * math.sin(math.pi * win(t, 0.08, 0.3)))
                L["theta"] = L["theta"] + math.radians(60) * bow
                L["toe_rel"] = bow
            p["pel_rot"][0] -= 0.3 * bow
            offadd(p, y=0.08 * w * bow, z=-0.05 * w * bow)
            set_neck(p, pitch=0.3 * bow, head_pitch=0.05 * bow)
            p["rot"]["jaw"][0] -= 0.15 * env(t, 0.3, 0.4, 0.48, 0.55)
            tail_up(p, rig, 0.4 * bow)
            hs = env(t, 0.7, 0.8, 0.88, 0.97)
            tipadd(p["legs"]["HL"], y=-0.22 * w * hs, z=0.06 * w * hs)
            offadd(p, y=0.06 * w * hs)
            set_ears(p, back=0.3 * bow)
        else:
            nk = env(t, 0.05, 0.3, 0.45, 0.6)
            set_neck(p, pitch=-0.3 * nk, head_pitch=0.35 * nk)
            set_spine(p, flex=-0.08 * nk)
            offadd(p, y=0.03 * w * nk)
            hs = env(t, 0.45, 0.6, 0.72, 0.88)
            tipadd(p["legs"]["HR"], y=-0.22 * w * hs, z=0.06 * w * hs)
            p["legs"]["HR"]["mode"] = "expl"
            offadd(p, y=0.05 * w * hs, x=-0.02 * w * hs)
            set_ears(p, back=0.3 * (nk + hs))
        return p
    return dict(poses=oneshot(nfr(2.6), fr), loop=False)


def c_yawn(rig, spec):
    base = idle0(rig, spec)
    jo = sp(spec)["jaw_open"] * (1.05 if not is_ung(spec) else 1.2)

    def fr(t):
        p = deep_copy(base)
        op = win(t, 0.15, 0.45) * (1 - win(t, 0.6, 0.72))
        set_neck(p, pitch=0.25 * op, head_pitch=0.25 * op)
        p["rot"]["jaw"][0] -= jo * op
        set_ears(p, back=0.5 * op)
        p["breath"] = p["breath"] + 0.06 * win(t, 0.1, 0.45) * (1 - win(t, 0.5, 0.75))
        sh = env(t, 0.72, 0.76, 0.82, 0.86)
        set_neck(p, roll=0.1 * osc(t, 16) * sh)
        return p
    return dict(poses=oneshot(nfr(2.0), fr), loop=False)


def c_groom(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)
    bear = spec["id"] == "bear"

    def fr(t):
        p = deep_copy(base)
        e = env(t, 0.05, 0.25, 0.75, 0.95)
        lk = env(t, 0.25, 0.3, 0.7, 0.75)
        if bear:
            lift_paw(p["legs"]["FL"], e, w, up=0.25, fwd=0.15, fold=60.0, flex=-10.0)
            tipadd(p["legs"]["FL"], x=0.04 * w * e)
            offadd(p, x=0.03 * w * e)
            set_neck(p, pitch=-0.4 * e, yaw=0.3 * e, head_pitch=-0.1 * e + 0.06 * osc(t, 8) * lk)
        else:
            set_neck(p, pitch=-0.25 * e, yaw=1.2 * e, head_yaw=0.4 * e, roll=0.15 * e, head_pitch=0.06 * osc(t, 8) * lk)
            set_spine(p, yaw=0.35 * e)
            offadd(p, x=-0.015 * w * e)
        p["rot"]["jaw"][0] -= 0.08 * lk * (0.5 + 0.5 * osc(t, 8))
        set_ears(p, back=0.2 * e)
        return p
    return dict(poses=oneshot(nfr(2.6), fr), loop=False)


def c_sit_down(rig, spec):
    st = stand_pose(rig)
    mid = deep_copy(spec["_mid"])
    keys = [(0.0, st, {}), (1.0, mid, {"HL": (0.0, 0.8), "HR": (0.1, 0.9), "FL": (0.3, 1.0), "FR": (0.3, 1.0)})]
    return dict(poses=transition(rig, keys, nfr(1.0)), loop=False)


def c_sit(rig, spec):
    w = spec["withers"]
    mid = spec["_mid"]
    pa = sp(spec)["pant"] if spec["id"] == "black_wolf" else 0.0

    def fr(t):
        p = deep_copy(mid)
        br = osc(t, 4)
        p["breath"] = 1.0 + 0.035 * br
        offadd(p, z=0.002 * w * br)
        look = 0.7 * osc(t, 1) + 0.3 * osc(t, 3)
        set_neck(p, yaw=0.3 * look, head_yaw=0.12 * look, pitch=0.03 * osc(t, 2))
        add_rot(p, "ear_L", -0.5 * pulse(t, 0.3, 0.015), 0.0, 0.0)
        add_rot(p, "ear_R", -0.5 * pulse(t, 0.66, 0.015), 0.0, 0.0)
        set_tail(p, rig, wave=0.08, phase=2 * math.pi * t)
        p["rot"]["jaw"][0] -= 0.12 * pa * max(0.0, br)
        return p
    return dict(poses=looped(nfr(4.0), fr), loop=True)


def c_sit_up(rig, spec):
    st = stand_pose(rig)
    mid = deep_copy(spec["_mid"])
    base = idle0(rig, spec)
    keys = [(0.0, mid, {}), (0.85, st, {"FL": (0.0, 0.5), "FR": (0.0, 0.5), "HL": (0.1, 0.85), "HR": (0.2, 0.95)}), (1.0, base, {})]
    return dict(poses=transition(rig, keys, nfr(0.8)), loop=False)


def doze_drop(rig, spec):
    if "_doze_drop" not in spec:
        lie = spec["_lie"]

        def ap(q, x):
            add_rot(q, "neck_01", x * 0.55, 0.0, 0.0)
            add_rot(q, "neck_02", x * 0.45, 0.0, 0.0)
        x = solve_angle(rig, lie, ap, "head", 0.012, -0.6, 0.0)
        spec["_doze_drop"] = max(x * 0.9, -0.35)
    return spec["_doze_drop"]


def c_doze(rig, spec):
    """Drzemka na leżąco: łeb powoli opada, raz na pętlę zrywa się (czujność), głęboki wolny oddech."""
    w = spec["withers"]
    drop = doze_drop(rig, spec)

    def fr(t):
        p = deep_copy(spec["_lie"])
        d = drop * (win(t, 0.05, 0.68) - win(t, 0.72, 0.77))
        set_neck(p, pitch=d, head_pitch=-0.3 * d)
        br = osc(t, 2)
        p["breath"] = 1.0 + 0.05 * br
        offadd(p, z=0.002 * w * br)
        set_ears(p, back=0.15 + 0.15 * win(t, 0.1, 0.6) * (1 - win(t, 0.72, 0.77)), out=0.12)
        add_rot(p, "ear_L", -0.4 * pulse(t, 0.42, 0.012), 0.0, 0.0)
        set_tail(p, rig, wave=0.04, phase=2 * math.pi * t)
        return p
    return dict(poses=looped(nfr(5.0), fr), loop=True)


def c_wake(rig, spec):
    drop = doze_drop(rig, spec)
    end = rest_frame(rig, spec, 0.0)

    def fr(t):
        p = deep_copy(spec["_lie"])
        u = win(t, 0.0, 0.35)
        set_neck(p, pitch=drop * 0.8 * (1 - u) + 0.22 * u * (1 - win(t, 0.55, 1.0)), head_pitch=-0.05 * u)
        set_ears(p, back=-0.3 * u * (1 - win(t, 0.6, 1.0)))
        p["breath"] = 1.0 + 0.04 * env(t, 0.0, 0.2, 0.3, 0.5)
        return deep_lerp(p, end, win(t, 0.6, 1.0))
    return dict(poses=oneshot(nfr(0.8), fr), loop=False)


# ------------------------------------------------------------------ emocje i kondycja


def c_cower(rig, spec):
    w = spec["withers"]
    ung = is_ung(spec)
    s = 0.6 if ung else 1.0

    def fr(t):
        p = stand_pose(rig)
        offadd(p, y=-0.06 * w * s, z=-0.12 * w * s + 0.004 * w * osc(t, 6), x=0.004 * w * osc(t, 16))
        p["pel_rot"][0] = 0.08 * s
        for k in ("HL", "HR"):
            tipadd(p["legs"][k], y=0.05 * w * s)
        set_spine(p, flex=0.08 * s)
        set_neck(p, pitch=-0.28 * s, head_pitch=0.1 * s, yaw=0.15 * osc(t, 1))
        set_ears(p, back=1.0)
        tail_up(p, rig, -1.3 * s, curl=-0.4 * s)
        p["breath"] = 1.0 + 0.03 * osc(t, 6)
        return p
    return dict(poses=looped(nfr(2.0), fr), loop=True)


def c_lick_wound(rig, spec):
    w = spec["withers"]
    base = idle0(rig, spec)

    def fr(t):
        p = deep_copy(base)
        e = env(t, 0.05, 0.25, 0.75, 0.95)
        lk = env(t, 0.25, 0.3, 0.7, 0.75)
        L = p["legs"]["FL"]
        tipadd(L, y=0.06 * w * e, z=0.03 * w * e)
        set_neck(p, pitch=-0.6 * e, yaw=0.25 * e, head_pitch=-0.15 * e + 0.07 * osc(t, 9) * lk)
        p["rot"]["jaw"][0] -= 0.08 * lk * (0.5 + 0.5 * osc(t, 9))
        offadd(p, z=-0.03 * w * e, y=-0.02 * w * e)
        set_ears(p, back=0.3 * e)
        tail_up(p, rig, -0.2 * e)
        return p
    return dict(poses=oneshot(nfr(2.6), fr), loop=False)


def c_stare(rig, spec):
    w = spec["withers"]
    tail = {"black_wolf": 0.3, "bear": 0.0, "lynx": -0.1}.get(spec["id"], 0.2)

    def fr(t):
        p = stand_pose(rig)
        br = osc(t, 2)
        p["breath"] = 1.0 + 0.025 * br
        offadd(p, y=0.015 * w, z=0.002 * w * br)
        p["pel_rot"][1] = 0.01 * osc(t, 1)
        set_neck(p, pitch=0.15 + 0.01 * br, head_pitch=-0.05, yaw=0.02 * osc(t, 1))
        set_ears(p, back=-0.2)
        tail_up(p, rig, tail, wave=0.03, phase=2 * math.pi * t)
        if rig.n_tail and spec["id"] == "lynx":
            add_rot(p, "tail_%02d" % rig.n_tail, 0.0, 0.2 * pulse(t, 0.5, 0.04), 0.0)
        return p
    return dict(poses=looped(nfr(3.0), fr), loop=True)


# ------------------------------------------------------------------ śmierć (sekwencje)


def c_death_seq(side, variant):
    """Śmiertelne zachwianie, próba utrzymania się na nogach, upadek na pierś, ostatni oddech,
    przewrót na bok (side), wiotczenie, krótkie drgnięcie i całkowity bezruch."""
    def fn(rig, spec):
        w = spec["withers"]
        base = idle0(rig, spec)
        lie = deep_copy(spec["_lie"])
        dp = death_pose_s(rig, spec, side)
        sway = deep_copy(base)
        offadd(sway, x=0.03 * w * side, y=-0.02 * w, z=-0.1 * w)
        sway["pel_rot"] = [-0.06, 0.14 * side, 0.03 * side]
        for k in LEGS:
            tipadd(sway["legs"][k], x=0.04 * w * side * (1 if (k[1] == "R") == (side > 0) else 0.4))
        set_neck(sway, pitch=-0.3, roll=0.2 * side)
        set_ears(sway, back=0.5)
        tail_up(sway, rig, -0.4)
        sway["rot"]["jaw"][0] -= 0.15
        sway = A.ground_clamp(rig, sway)
        attempt = deep_copy(base)
        for k in LEGS:
            attempt["legs"][k]["tip"].x *= 1.22
        offadd(attempt, z=-0.05 * w)
        set_neck(attempt, pitch=-0.12)
        set_ears(attempt, back=0.45)
        attempt["rot"]["jaw"][0] -= 0.1
        knees = A.ground_clamp(rig, deep_copy(spec["_mid"]))
        set_neck(knees, pitch=-0.25)
        last = deep_copy(lie)
        set_neck(last, pitch=0.25)
        last["breath"] = 1.07
        drop = deep_copy(lie)
        set_neck(drop, pitch=-0.05)
        drop["breath"] = 0.97
        if variant == 1:
            T = dict(sway=0.12, attempt=0.24, knees=0.34, chest=0.44, last=0.54, drop=0.62, side=0.76)
            sec = 3.4
        else:
            T = dict(sway=0.1, attempt=0.2, knees=0.32, chest=0.4, last=0.5, drop=0.58, side=0.72)
            sec = 3.0
        if spec["id"] == "bear":
            sec += 0.5
        fall_w = {"FR": (0.0, 0.7), "HR": (0.05, 0.75), "FL": (0.15, 0.95), "HL": (0.2, 1.0)}
        if side < 0:
            fall_w = {"FL": (0.0, 0.7), "HL": (0.05, 0.75), "FR": (0.15, 0.95), "HR": (0.2, 1.0)}
        if is_ung(spec):
            knee_w = {"FL": (0.0, 0.75), "FR": (0.15, 0.9)}
            chest_w = {"HL": (0.0, 0.85), "HR": (0.1, 0.95)}
        else:
            knee_w = {"HL": (0.0, 0.8), "HR": (0.1, 0.9)}
            chest_w = {"FL": (0.0, 0.8), "FR": (0.15, 0.95)}
        n = nfr(sec)
        ts = T["side"]
        nf = int(n * ts)
        keys = [(0.0, base, {}), (T["sway"] / ts, sway, {}), (T["attempt"] / ts, attempt, {"FL": (0.2, 0.8), "HR": (0.3, 0.9)}),
                (T["knees"] / ts, knees, knee_w), (T["chest"] / ts, lie, chest_w), (T["last"] / ts, last, {}),
                (T["drop"] / ts, drop, {}), (1.0, dp, fall_w)]
        poses = transition(rig, keys, nf, arcs=0.02)
        tw_leg = "HL" if variant == 1 else "FR"
        for f in range(nf + 1, n + 1):
            u = (f - nf) / max(n - nf, 1)
            p = deep_copy(dp)
            if u < 0.55:
                slack = 1.0 - win(u, 0.0, 0.55)
                offadd(p, z=0.01 * w * slack)
                set_neck(p, pitch=0.06 * slack)
                tw = env(u, 0.3, 0.34, 0.38, 0.46)
                tipadd(p["legs"][tw_leg], y=0.025 * w * tw * osc(u, 18), z=0.012 * w * tw)
                p["breath"] = 0.985 + 0.01 * slack * pulse(u, 0.12, 0.05)
            poses.append(p)
        return dict(poses=poses, loop=False, clamp=True, fall_side=side,
                    events=dict(knees=ev(n, T["knees"]), last_breath=ev(n, T["last"]), on_side=ev(n, ts),
                                still=ev(n, ts + (1 - ts) * 0.55)))
    return fn


# ------------------------------------------------------------------ lista klipów


def extra_clips(spec):
    """(nazwa, funkcja) nowych klipów gatunku, w kolejności wypiekania (po klipach bazowych)."""
    sid = spec["id"]
    L = [("Sniff_Ground", c_sniff_ground), ("Sniff_Air", c_sniff_air), ("Look_Around", c_look_around), ("Listen", c_listen),
         ("Startle", c_startle), ("Notice", c_notice), ("Turn_L", c_turn(1.0)), ("Turn_R", c_turn(-1.0)),
         ("Walk_Start", c_walk_start), ("Walk_Stop", c_walk_stop), ("Run_Start", c_run_start), ("Run_Stop", c_run_stop),
         ("Back_Off", c_back_off), ("Leap", c_leap), ("Jump_Down", c_jump_down), ("Limp", c_limp), ("Walk_Tired", c_walk_tired),
         ("Attack_Miss", c_attack_miss), ("Attack_Recoil", c_attack_recoil),
         ("Hit_L", c_hit_dir("left")), ("Hit_R", c_hit_dir("right")), ("Hit_Back", c_hit_dir("back")), ("Hit_Heavy", c_hit_heavy),
         ("Stagger", c_stagger), ("Knockback", c_knockback), ("Knockdown", c_knockdown), ("Down", c_down), ("Get_Up", c_get_up),
         ("Stun", c_stun), ("Stun_Recover", c_stun_recover), ("Yelp", c_yelp), ("Stumble", c_stumble),
         ("Idle_2", c_idle_2), ("Idle_Flick", c_idle_flick), ("Pant", c_pant), ("Scratch", c_scratch), ("Shake_Off", c_shake_off),
         ("Stretch", c_stretch), ("Yawn", c_yawn), ("Groom", c_groom), ("Doze", c_doze), ("Wake", c_wake),
         ("Cower", c_cower), ("Lick_Wound", c_lick_wound), ("Stare", c_stare),
         ("Death_2", c_death_seq(-1.0, 1)), ("Death_3", c_death_seq(1.0, 2))]
    if sid in ("black_wolf", "lynx", "bear"):
        L += [("Track", c_track), ("Pace_L", c_pace(1.0)), ("Pace_R", c_pace(-1.0))]
    if sid in ("black_wolf", "lynx"):
        import wl_anim3 as W3
        L += [("Sit_Down", W3.c_sit_down), ("Sit", W3.c_sit), ("Sit_Up", W3.c_sit_up), ("Bite_Quick", c_bite_quick)]
    if sid == "black_wolf":
        L += [("Growl", c_growl), ("Hackles", c_hackles), ("Bite_Lunge", c_bite_lunge), ("Bite_Shake", c_bite_shake)]
    if sid == "lynx":
        L += [("Crouch", c_crouch), ("Pounce", c_pounce), ("Hiss", c_hiss), ("Swipe_Quick", c_swipe_quick)]
    if sid == "bear":
        L += [("Bluff_Stop", c_bluff_stop), ("Paw_Slam", c_paw_slam), ("Roar", c_roar), ("Maul", c_maul),
              ("Bite_Quick", c_bite_quick), ("Tree_Rub", c_tree_rub)]
    if sid in ("deer", "goat"):
        L += [("Stomp", c_stomp), ("Horn_Threat", c_horn_threat), ("Snort", c_snort)]
    if sid == "deer":
        L += [("Hoof_Strike", c_hoof_strike)]
    if sid == "goat":
        L += [("Headbutt_Charge", c_headbutt_charge)]
    import wl_anim3
    L += wl_anim3.behaviour_clips(spec)
    return L



# ------------------------------------------------------------------ rendery kontrolne (arkusze klatek)


def render_frames(arm, spec, clips, names, out_dir, per=6, size=(300, 220)):
    """Klatki kontrolne klipów (Workbench, tekstury): <out_dir>/<gatunek>/<klip>_<i>.png, widok 3/4 z boku
    i (dla upadków) z góry. Arkusze składa skrypt make_sheets.py (PIL)."""
    import os
    import bpy
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_WORKBENCH"
    sc.display.shading.light = "STUDIO"
    sc.display.shading.color_type = "TEXTURE"
    sc.display.shading.show_shadows = True
    sc.render.resolution_x, sc.render.resolution_y = size
    sc.render.film_transparent = False
    import wl_preview as PV
    if "WLGround" not in bpy.data.objects:
        PV.setup_lookdev(size)
        sc.render.engine = "BLENDER_WORKBENCH"
        sc.render.resolution_x, sc.render.resolution_y = size
    w, ln = spec["withers"], spec["length"]
    tracks = {t.name: t for t in arm.animation_data.nla_tracks}
    d = os.path.join(out_dir, spec["id"])
    os.makedirs(d, exist_ok=True)
    for name in names:
        m = clips.get(name)
        tr = tracks.get(name)
        if m is None or tr is None:
            continue
        act = tr.strips[0].action
        for t in tracks.values():
            t.mute = True
        arm.animation_data.action = act
        if hasattr(arm.animation_data, "action_slot"):
            arm.animation_data.action_slot = act.slots[0]
        nf = int(round(m["length"] * FPS))
        picks = [int(round(nf * i / (per - 1))) for i in range(per)] if not m["loop"] else [int(round(nf * i / per)) for i in range(per)]
        top = name.startswith(("Death", "Knockdown", "Down", "Get_Up", "Turn", "Pace", "Stagger"))
        for i, f in enumerate(picks):
            sc.frame_set(f)
            PV.shot(os.path.join(d, "%s_%d.png" % (name, i)), (0, ln * 0.1, w * 0.45), max(w, ln) * 2.3, 65, 10, ortho=max(w, ln) * 1.7)
            if top:
                PV.shot(os.path.join(d, "%s_top_%d.png" % (name, i)), (0, ln * 0.1, 0.0), max(w, ln) * 3.0, 90, 89, ortho=max(w, ln) * 2.0)
        arm.animation_data.action = None
    for t in tracks.values():
        t.mute = False
