# Zachowania naturalne czworonogów (24.12, B256): znaczenie terenu, wycie, wylizywanie się w siadzie, mycie pyska,
# drapanie za uchem, sen, drapanie pnia, stanie na dwóch łapach, tropienie. Każde ma część wejścia (_In),
# pętlę i wyjście (_Out); pętla zaczyna się pozą, którą kończy wejście i od której zaczyna wyjście.
import math

from mathutils import Vector

import wl_anim as A
from wl_anim import (FPS, LEGS, add_rot, deep_copy, deep_lerp, ease, leg_floor, pulse, set_ears, set_neck, set_spine,
                     set_tail, settle_pelvis, solve_angle, stand_pose, transition, win)
from wl_anim2 import (base_gait, env, gait2_frame, gait2_stats, idle0, lift_paw, looped, nfr, offadd, osc, rest_frame,
                      set_disp, sp, tail_up, tipadd)

V = Vector
STEP_H = {"HL": (0.0, 0.7), "HR": (0.15, 0.85)}

# Odległość płaszczyzny pnia od środka niedźwiedzia [m] przy drapaniu (trunk_dist w kontrakcie; aktor ustawia ciało).
TRUNK_DIST = 0.95


def rad(d):
    return math.radians(d)


def limb_root(rig, P, k):
    return rig.unrot(P, rig.leg_bones[k][1 if k[0] == "F" else 0]).translation.copy()


def ground_tail(rig, p, yaw=0.0, target=0.012, lo=-2.4, hi=0.6):
    """Ogon ułożony na ziemi: najniższy punkt tuż nad gruntem (lo = w górę), yaw owija go wokół ciała."""
    set_tail(p, rig, yaw=yaw)

    def ap(q, x):
        set_tail(q, rig, pitch=x)
    x = solve_angle(rig, p, ap, "tail", target, lo, hi)
    ap(p, x)
    return p


def seq(rig, a, b, sec, wins, arcs=0.06, shape=None):
    n = nfr(sec)
    poses = transition(rig, [(0.0, a, {}), (1.0, b, wins)], n, arcs)
    if shape:
        for f, p in enumerate(poses):
            shape(p, f / n)
    return dict(poses=poses, loop=False)


def triple(name, base_in, fr, sec_in, sec_loop, sec_out, wins_in=None, wins_out=None, base_out=None, arcs=0.06,
           shape_in=None, shape_out=None, extra=None, arcs_out=None):
    """Trójka klipów zachowania z funkcji pętli fr(rig, spec) -> (t -> poza)."""
    def c_in(rig, spec):
        f = fr(rig, spec)
        return seq(rig, base_in(rig, spec), f(0.0), sec_in, wins_in or {}, arcs, shape_in and shape_in(rig, spec))

    def c_loop(rig, spec):
        r = dict(poses=looped(nfr(sec_loop), fr(rig, spec)), loop=True)
        if extra:
            r.update(extra(rig, spec, nfr(sec_loop)))
        return r

    def c_out(rig, spec):
        f = fr(rig, spec)
        return seq(rig, f(0.0), (base_out or base_in)(rig, spec), sec_out, wins_out or {}, arcs_out or arcs,
                   shape_out and shape_out(rig, spec))
    return [(name + "_In", c_in), (name, c_loop), (name + "_Out", c_out)]


# ------------------------------------------------------------------ siad

SIT = {"black_wolf": dict(out=0.05, hind=0.30, neck=0.75, tail=0.9),
       "lynx": dict(out=0.05, hind=0.28, neck=0.8, tail=1.2),
       "bear": dict(out=0.16, hind=0.52, neck=0.7, tail=0.0)}


def sit_pose(rig, spec):
    """Siad na zadzie: kość krzyżowa przy ziemi, stopy tylne płasko przed zadem, przednie łapy pionowo pod barkiem."""
    if "_sit" in spec:
        return deep_copy(spec["_sit"])
    w = spec["withers"]
    c = SIT[spec["id"]]
    lr = rig.legrest
    hip0 = rig.head_rest(rig.leg_bones["HL"][0])
    sh0 = rig.head_rest(rig.leg_bones["FL"][1])

    def build(pitch):
        p = stand_pose(rig)
        p["pel_rot"][0] = pitch
        p["pel_off"] = V((0, -0.02 * w, -0.35 * w))
        set_spine(p, pitch=-0.12)
        for k in ("HL", "HR"):
            L = p["legs"][k]
            sx = 1.0 if k[1] == "R" else -1.0
            L.update(mode="expl", toe_rel=1.0, theta=rad(84), toe_flex=rad(-8))
            L["tip"] = V((sx * (abs(lr[k]["tip"].x) + c["out"] * w), hip0.y + c["hind"] * w, lr[k]["tip"].z + 0.01))
        settle_pelvis(rig, p, "rump", 0.006, iters=8)
        return p
    lo, hi = 0.35, 1.25
    for _ in range(12):
        mid = 0.5 * (lo + hi)
        p = build(mid)
        _, P = rig.evaluate(p)
        z = limb_root(rig, P, "FL").z
        if z < sh0.z * 1.0:
            lo = mid
        else:
            hi = mid
    p = build(lo)
    _, P = rig.evaluate(p)
    for k in ("FL", "FR"):
        s = limb_root(rig, P, k)
        L = p["legs"][k]
        L["tip"] = V((lr[k]["tip"].x * 0.9, s.y + (lr[k]["tip"].y - sh0.y) * 0.9, lr[k]["tip"].z))
    pt = p["pel_rot"][0]
    set_neck(p, pitch=-pt * c["neck"] + 0.12, head_pitch=-pt * 0.12)
    set_ears(p, back=0.05)
    if rig.n_tail and len(rig.sub["tail"]):
        ground_tail(rig, p, yaw=c["tail"])
    leg_floor(rig, p)
    spec["_sit"] = p
    return deep_copy(p)


def sit_frame(rig, spec, t):
    w = spec["withers"]
    p = sit_pose(rig, spec)
    br = osc(t, 4)
    p["breath"] = 1.0 + 0.035 * br
    look = 0.7 * osc(t, 1) + 0.3 * osc(t, 3)
    set_neck(p, yaw=0.3 * look, head_yaw=0.12 * look, pitch=0.03 * osc(t, 2))
    add_rot(p, "ear_L", -0.5 * pulse(t, 0.3, 0.015), 0.0, 0.0)
    add_rot(p, "ear_R", -0.5 * pulse(t, 0.66, 0.015), 0.0, 0.0)
    if spec["id"] == "black_wolf":
        p["rot"]["jaw"][0] -= 0.12 * max(0.0, br)
    offadd(p, x=0.004 * w * osc(t, 1))
    return p


SIT_IN = {"HL": (0.0, 0.75), "HR": (0.12, 0.88), "FL": (0.35, 0.8), "FR": (0.5, 0.95)}
SIT_OUT = {"FL": (0.0, 0.35), "FR": (0.08, 0.45), "HL": (0.2, 0.85), "HR": (0.35, 1.0)}


def c_sit_down(rig, spec):
    return seq(rig, idle0(rig, spec), sit_frame(rig, spec, 0.0), 1.1, SIT_IN)


def c_sit(rig, spec):
    return dict(poses=looped(nfr(4.0), lambda t: sit_frame(rig, spec, t)), loop=True)


def c_sit_up(rig, spec):
    return seq(rig, sit_frame(rig, spec, 0.0), idle0(rig, spec), 0.9, SIT_OUT)


# ------------------------------------------------------------------ A1: znaczenie terenu


def fr_mark_leg(rig, spec):
    """Wilk: uniesiona prawa tylna łapa, ciężar na lewej stronie, spojrzenie przed siebie i na boki."""
    w = spec["withers"]
    hip = rig.head_rest(rig.leg_bones["HR"][0])

    def fr(t):
        p = idle0(rig, spec)
        L = p["legs"]["HR"]
        L.update(mode="expl", toe_rel=0.9, toe_flex=rad(20), theta=L["theta"] - rad(38), pole=(0.9, 0.55, 0.25))
        L["tip"] = V((hip.x + 0.30 * w, hip.y - 0.17 * w, 0.40 * w + 0.004 * w * osc(t, 2)))
        offadd(p, x=-0.055 * w, y=0.03 * w, z=-0.015 * w)
        p["pel_rot"][1] -= 0.16
        set_spine(p, roll=0.12)
        set_neck(p, pitch=0.08, yaw=0.22 * osc(t, 1), head_yaw=0.12 * osc(t, 1, 0.05), head_pitch=0.03 * osc(t, 2))
        set_ears(p, back=0.12, l_extra=0.15 * osc(t, 2), r_extra=-0.12 * osc(t, 2, 0.2))
        tail_up(p, rig, 0.75, wave=0.05, phase=2 * math.pi * t)
        p["breath"] = 1.0 + 0.025 * osc(t, 1)
        return p
    return fr


def fr_mark_spray(rig, spec):
    """Ryś: tyłem do krzaka, zad uniesiony, krótki ogon pionowo i drży, tylne łapy przestępują."""
    w = spec["withers"]

    def fr(t):
        p = idle0(rig, spec)
        for k, ph in (("HL", 0.0), ("HR", 0.5)):
            tr = max(0.0, osc(t, 3, ph))
            tipadd(p["legs"][k], y=-0.04 * w, z=0.022 * w * tr)
        offadd(p, y=-0.03 * w, z=0.012 * w)
        p["pel_rot"][0] -= 0.05
        set_neck(p, pitch=0.12, yaw=0.15 * osc(t, 1), head_yaw=0.15 * osc(t, 1))
        set_ears(p, back=0.35)
        tail_up(p, rig, 1.55, yaw=0.10 * osc(t, 12))
        p["breath"] = 1.0 + 0.02 * osc(t, 1)
        return p
    return fr


def fr_squat(rig, spec):
    """Kucnięcie: zad nisko, tylne łapy szerzej i ugięte, przód prawie bez zmian."""
    w = spec["withers"]
    bear = spec["id"] == "bear"
    drop = 0.26 if bear else 0.24

    def fr(t):
        p = idle0(rig, spec)
        for k in ("HL", "HR"):
            L = p["legs"][k]
            sx = 1.0 if k[1] == "R" else -1.0
            tipadd(L, x=0.07 * w * sx, y=(0.16 if bear else 0.13) * w)
        p["pel_rot"][0] += 0.26
        offadd(p, y=-0.03 * w, z=-drop * w + 0.004 * w * osc(t, 1))
        set_spine(p, flex=0.10)
        set_neck(p, pitch=-0.18, yaw=0.16 * osc(t, 1), head_pitch=0.0, head_yaw=0.08 * osc(t, 1, 0.1))
        set_ears(p, back=0.15, l_extra=0.12 * osc(t, 2), r_extra=-0.12 * osc(t, 2, 0.3))
        tail_up(p, rig, 0.9 if not bear else 0.4)
        p["breath"] = 1.0 + 0.025 * osc(t, 1)
        return p
    return fr


# ------------------------------------------------------------------ A2: wycie


def howl_shape(rig, spec, base):
    w = spec["withers"]

    def fr(t):
        p = base()
        set_neck(p, pitch=0.93 + 0.05 * osc(t, 1), head_pitch=0.36 + 0.03 * osc(t, 2), yaw=0.05 * osc(t, 1, 0.3))
        p["rot"]["jaw"][0] -= 0.24 + 0.05 * osc(t, 2)
        p["lip"] = [-0.003, -0.003]
        p["breath"] = 1.02 - 0.04 * osc(t, 1, -0.25)
        offadd(p, y=-0.03 * w, z=-0.01 * w)
        set_ears(p, back=0.5)
        tail_up(p, rig, -0.12)
        return p
    return fr


def fr_howl(rig, spec):
    return howl_shape(rig, spec, lambda: idle0(rig, spec))


def fr_howl_sit(rig, spec):
    return howl_shape(rig, spec, lambda: sit_pose(rig, spec))


# ------------------------------------------------------------------ A3, A6, A10: pielęgnacja w siadzie


def hip_lean(p, w, side, k=1.0):
    """Oparcie ciężaru na jednym biodrze (side: +1 = na prawym, lewa noga wolna)."""
    offadd(p, x=0.05 * w * side * k)
    p["pel_rot"][1] += 0.20 * side * k


def fr_groom(rig, spec):
    """Wylizywanie w siadzie: jedna tylna łapa uniesiona, głowa sięga w tył do uda i boku."""
    w = spec["withers"]
    cat = spec["id"] == "lynx"

    def fr(t):
        p = sit_pose(rig, spec)
        hip_lean(p, w, -1.0)
        _, P = rig.evaluate(p)
        h = limb_root(rig, P, "HR")
        L = p["legs"]["HR"]
        L.update(mode="expl", toe_rel=1.0, toe_flex=rad(12), pole=(0.6, 0.7, 0.2))
        L["theta"] = rad(150 if cat else 118)
        L["tip"] = h + (V((0.17, 0.46, 0.62)) if cat else V((0.30, 0.48, 0.36))) * w + V((0, 0, 0.006 * w * osc(t, 2)))
        lk = 0.5 + 0.5 * osc(t, 7)
        set_spine(p, yaw=-0.42, pitch=-0.30, flex=0.10)
        set_neck(p, pitch=-0.62 - 0.06 * osc(t, 7, 0.1), yaw=-1.15, head_yaw=-0.42, head_pitch=-0.32 - 0.10 * osc(t, 7), roll=-0.12)
        p["rot"]["jaw"][0] -= 0.06 + 0.07 * lk
        set_ears(p, back=0.3, l_extra=-0.3 * pulse(t, 0.6, 0.02))
        p["breath"] = 1.0 + 0.03 * osc(t, 2)
        return p
    return fr


def fr_ear_scratch(rig, spec):
    """Drapanie za uchem: siad na lewym biodrze, prawa tylna łapa szybko drapie za prawym uchem, łeb przechylony."""
    w = spec["withers"]
    bear = spec["id"] == "bear"
    cyc = 9 if not bear else 6

    def fr(t):
        p = sit_pose(rig, spec)
        hip_lean(p, w, -1.0, 1.1)
        a = 0.75 + 0.25 * osc(t, 1, -0.25)  # drapanie nasila się i słabnie
        s = osc(t, cyc)
        set_spine(p, yaw=-0.42, pitch=-0.22, roll=0.10, flex=0.06)
        set_neck(p, pitch=-0.60 + 0.05 * s, yaw=-0.75, head_yaw=-0.28, head_pitch=-0.16, roll=0.80 + 0.09 * s)
        _, P = rig.evaluate(p)
        ear = P["ear_R"].translation * 0.8 + P["neck_02"].translation * 0.2
        h = limb_root(rig, P, "HR")
        L = p["legs"]["HR"]
        L.update(mode="expl", toe_rel=1.0, toe_flex=rad(-25), pole=(0.75, 0.35, 0.35), theta=rad(128) + 0.10 * s * a)
        tgt = ear + V((0.06 * w, -0.02 * w, 0.02 * w)) + V((0.02 * w * s * a, 0.07 * w * s * a, 0.11 * w * osc(t, cyc, 0.2) * a))
        d = tgt - h
        mx = (rig.legrest["HR"]["L1"] + rig.legrest["HR"]["L2"] + rig.legrest["HR"]["Lfoot"]) * 0.93
        L["tip"] = h + d * min(1.0, mx / max(d.length, 1e-4))
        offadd(p, x=0.004 * w * s * a, z=0.003 * w * abs(s) * a)
        add_rot(p, "ear_R", -0.45 * a * (0.5 + 0.5 * s), 0.0, 0.0)
        set_ears(p, back=0.35)
        if not bear:
            p["rot"]["jaw"][0] -= 0.08
        p["breath"] = 1.0 + 0.03 * osc(t, 3)
        return p
    return fr


def fr_wash(rig, spec):
    """Ryś: siedzi, liże lewą łapę (0–0,45), potem przeciąga nią od ucha po policzku (0,5–0,95)."""
    w = spec["withers"]

    def fr(t):
        p = sit_pose(rig, spec)
        lick = env(t, 0.0, 0.05, 0.42, 0.5) + win(t, 0.95, 1.0)
        lick = min(lick + (1.0 if t < 0.02 else 0.0), 1.0)
        wipe = 1.0 - lick
        s = osc(t, 14)
        # trzy przetarcia: łapa idzie za ucho i ściera w dół po policzku
        u = min(max((t - 0.5) / 0.45, 0.0), 1.0) * 3.0
        st = u - math.floor(u) if 0.0 < u < 3.0 else 0.0
        down = ease(min(st / 0.65, 1.0)) * (1.0 - ease((st - 0.72) / 0.28))
        offadd(p, x=0.03 * w)
        p["pel_rot"][1] += 0.05
        set_spine(p, pitch=-0.08, yaw=0.05)
        set_neck(p, pitch=-0.55 - 0.10 * wipe * down + (0.05 * s) * lick, yaw=0.16 * lick + 0.10 * wipe,
                 head_pitch=-0.42 * lick - 0.40 * wipe - 0.05 * s * lick, head_yaw=0.05,
                 roll=-0.34 * wipe * (0.5 + 0.5 * down))
        _, P = rig.evaluate(p)
        H = P["head"]
        m = rig.rest["head"].inverted()
        muz = H @ (m @ (rig.J["nose"] + V((-0.012, 0.012, -0.055)) * (w / 0.62)))
        ear = H @ (m @ (rig.J["ear_base_L"] + V((-0.03, 0.02, 0.03)) * (w / 0.62)))
        chk = H @ (m @ (rig.J["nose"] + V((-0.065, -0.05, -0.01)) * (w / 0.62)))
        tgt = muz * lick + ear.lerp(chk, down) * wipe
        L = p["legs"]["FL"]
        L.update(toe_rel=1.0, toe_flex=rad(-30 - 25 * wipe), theta=rad(100 + 25 * wipe * (1 - down)), pole=(-0.35, -1.0, -0.35))
        L["tip"] = tgt
        p["rot"]["jaw"][0] -= (0.05 + 0.06 * (0.5 + 0.5 * s)) * lick
        set_ears(p, back=0.15, l_extra=-0.7 * wipe * (1.0 - down))
        p["breath"] = 1.0 + 0.02 * osc(t, 2)
        return p
    return fr


# ------------------------------------------------------------------ A4: sen


def sleep_pose(rig, spec):
    if "_sleep" in spec:
        return deep_copy(spec["_sleep"])
    w = spec["withers"]
    p = deep_copy(spec["_lie"])
    lr = rig.legrest
    cat = spec["id"] == "lynx"
    if cat:  # zwinięty w kłębek: kręgosłup w łuk w lewo, nos przy tylnych łapach, ogon dookoła
        p["pel_rot"][1] = -0.42
        set_spine(p, yaw=1.05, pitch=-0.05)
        set_neck(p, pitch=-0.25, yaw=1.05, head_yaw=0.35)
    else:  # niedźwiedź: na brzuchu i biodrze, łeb na boku przy łapach
        p["pel_rot"][1] = -0.30
        set_spine(p, yaw=0.30, roll=0.10)
        set_neck(p, pitch=-0.10, yaw=0.45, head_yaw=0.15)
    set_ears(p, back=0.25, out=0.15)
    p["rot"]["jaw"] = [0.0, 0.0, 0.0]
    for _ in range(3):
        _, P = rig.evaluate(p)
        dirs = {}
        for k in LEGS:
            L = p["legs"][k]
            h = limb_root(rig, P, k)
            _lat, fwd, _up = rig.frame_of(P, "chest" if k[0] == "F" else "pelvis")
            f = V((fwd.x, fwd.y, 0)).normalized()
            r = V((f.y, -f.x, 0))
            sx = 1.0 if k[1] == "R" else -1.0
            # ciężar na prawym boku: nogi wysunięte w lewo, do wnętrza łuku ciała
            if k[0] == "F":
                dirs[k] = (f, sx * 0.02 - 0.08)
            else:
                L["theta"] = A.flat_theta(rig, P, k)
                A.flat_toe(rig, L, k)
                t = V((h.x, h.y, 0)) + f * (0.36 * w) + r * ((0.05 * sx - 0.10) * w)
                L["tip"] = V((t.x, t.y, lr[k]["tip"].z + 0.012))
        A.forelegs_flat(rig, p, w, 0.60 if cat else 0.75, dirs)
        settle_pelvis(rig, p, "lie", 0.0)
        leg_floor(rig, p)

    def drop(q, x):
        add_rot(q, "neck_01", x * 0.6, 0.0, 0.0)
        add_rot(q, "neck_02", x * 0.4, 0.0, 0.0)
        add_rot(q, "head", -x * 0.35, 0.0, 0.0)
    x = solve_angle(rig, p, drop, "head", 0.012, -1.3, 0.3)
    drop(p, x)
    if cat and rig.n_tail:
        ground_tail(rig, p, yaw=1.6)
    spec["_sleep"] = p
    return deep_copy(p)


def fr_sleep(rig, spec):
    """Sen: wolny głęboki oddech, drgnięcie ucha i łapy raz na pętlę."""
    w = spec["withers"]

    def fr(t):
        p = sleep_pose(rig, spec)
        br = osc(t, 2, -0.25)
        p["breath"] = 1.0 + 0.055 * br
        offadd(p, z=0.0025 * w * (br + 1.0))
        add_rot(p, "ear_L", -0.45 * pulse(t, 0.38, 0.012) - 0.3 * pulse(t, 0.43, 0.012), 0.0, 0.0)
        tw = env(t, 0.70, 0.72, 0.76, 0.80)
        tipadd(p["legs"]["FR"], z=0.010 * w * tw * abs(osc(t, 26)))
        add_rot(p, "neck_01", 0.006 * (br + 1.0), 0.0, 0.0)
        return p
    return fr


def shape_wake(rig, spec):
    """Przebudzenie: łeb podrywa się i nasłuchuje, dopiero potem ciało wraca do leżenia czujnego."""
    def f(p, t):
        k = env(t, 0.08, 0.35, 0.6, 1.0)
        set_neck(p, pitch=0.32 * k, head_pitch=0.05 * k)
        set_ears(p, back=-0.45 * k)
    return f


def shape_ground(rig, spec):
    """Przejście do snu: mieszanie póz nie może wepchnąć tułowia ani łap pod ziemię."""
    def f(p, t):
        A.ground_clamp(rig, p)
        for _ in range(3):  # także ramiona i uda, których clamp nie obejmuje
            _, P = rig.evaluate(p)
            m = rig.min_z(P, "all")
            if m >= -0.02:
                break
            offadd(p, z=-0.02 - m)
    return f


def rest0(rig, spec):
    return rest_frame(rig, spec, 0.0)


# ------------------------------------------------------------------ A9, A12: niedźwiedź na dwóch łapach


def upright_pose(rig, spec, pitch=70.0, fwd=0.18, neck=-0.62):
    """Stanie na tylnych łapach (wzór wl_anim.clip_rear_up): tylne łapy pod środkiem ciężkości, przednie zwisają."""
    w = spec["withers"]
    up = stand_pose(rig)
    for k in ("HL", "HR"):
        tipadd(up["legs"][k], x=0.04 * (1 if k[1] == "R" else -1), y=fwd * w)
    up["pel_rot"][0] = rad(pitch)
    up["pel_off"] = V((0, -0.05 * w, 0.0))
    set_spine(up, pitch=-0.05)
    set_neck(up, pitch=neck, head_pitch=-0.25)

    def apply(q, x):
        q["pel_off"] = V((0, q["pel_off"].y, x))
    lo, hi = -0.5 * w, 0.5 * w
    for _ in range(14):  # najwyższe biodra, przy których tylne łapy jeszcze sięgają ziemi
        mid = 0.5 * (lo + hi)
        q = deep_copy(up)
        apply(q, mid)
        if A.leg_reach(rig, q, ("HL", "HR")) < 0.004:
            lo = mid
        else:
            hi = mid
    apply(up, lo - 0.03 * w)
    return up


def hang_paws(rig, up, w, fwd=0.30, down=0.46):
    _, P = rig.evaluate(up)
    for k in ("FL", "FR"):
        s = limb_root(rig, P, k)
        up["legs"][k].update(tip=V((s.x * 1.05, s.y + fwd * w, s.z - down * w)), theta=rad(38), toe_rel=1.0, toe_flex=rad(25))
    return up


def fr_stand_two(rig, spec):
    """Niedźwiedź stoi na dwóch łapach: rozgląda się i węszy, tułów lekko się kołysze."""
    w = spec["withers"]
    if "_up2" not in spec:
        spec["_up2"] = upright_pose(rig, spec)
    up = spec["_up2"]

    def fr(t):
        p = deep_copy(up)
        look = 0.75 * osc(t, 1) + 0.25 * osc(t, 3)
        p["pel_rot"][2] += 0.05 * osc(t, 1, -0.08)
        p["pel_rot"][1] += 0.025 * osc(t, 2)
        offadd(p, x=0.012 * w * osc(t, 1), z=-0.006 * w * (1 + osc(t, 2)))
        set_spine(p, yaw=0.12 * look)
        sn = max(0.0, osc(t, 10)) ** 2 * env(t, 0.55, 0.6, 0.85, 0.9)
        set_neck(p, yaw=0.42 * look, head_yaw=0.22 * look, pitch=0.05 * osc(t, 2) + 0.12 * env(t, 0.5, 0.6, 0.85, 0.95), head_pitch=0.04 * sn)
        hang_paws(rig, p, w, fwd=0.30 + 0.01 * osc(t, 2), down=0.46 + 0.01 * osc(t, 2, 0.2))
        set_ears(p, back=-0.1, l_extra=0.12 * osc(t, 2), r_extra=-0.12 * osc(t, 2, 0.3))
        p["breath"] = 1.0 + 0.045 * osc(t, 3)
        return p
    return fr


def fr_tree_scratch(rig, spec):
    """Niedźwiedź oparty o pień (płaszczyzna y = TRUNK_DIST): łapy sięgają wysoko i na zmianę zdzierają korę w dół."""
    w = spec["withers"]
    if "_tree" not in spec:
        up = upright_pose(rig, spec, pitch=66.0, fwd=0.42, neck=-0.30)
        offadd(up, y=0.38 * w - 0.02 * w)
        # biodra po przesunięciu: jeszcze raz najwyższe sięgające
        z0 = up["pel_off"].z
        for i in range(40):
            up["pel_off"].z = z0 + 0.08 * w - i * 0.01 * w
            if A.leg_reach(rig, up, ("HL", "HR")) < 0.004:
                break
        up["pel_off"].z -= 0.03 * w
        spec["_tree"] = up
    up = spec["_tree"]

    def stroke(u):
        """0..1: 1 = łapa wysoko, spada przy zdzieraniu, wraca odsunięta od kory."""
        u = u % 1.0
        if u < 0.45:
            return 1.0 - ease(u / 0.45), 0.0
        r = (u - 0.45) / 0.55
        return ease(r), math.sin(math.pi * r)

    def fr(t):
        p = deep_copy(up)
        a, la = stroke(t * 2 + 0.0)
        b, lb = stroke(t * 2 + 0.5)
        p["pel_rot"][2] += 0.05 * (a - b)
        p["pel_rot"][1] += 0.04 * (a - b)
        offadd(p, x=0.02 * w * (a - b), z=-0.02 * w * (1 - 0.5 * (a + b)))
        set_spine(p, roll=0.05 * (a - b))
        _, P = rig.evaluate(p)
        for k, h, lift in (("FL", a, la), ("FR", b, lb)):
            s = limb_root(rig, P, k)
            sx = 1.0 if k[1] == "R" else -1.0
            L = p["legs"][k]
            L.update(theta=rad(128), toe_rel=1.0, toe_flex=rad(-22), pole=(0.55 * sx, -0.5, -0.8))
            L["tip"] = V((sx * 0.17 * w, TRUNK_DIST - 0.05 * w * lift, s.z + (-0.08 + 0.42 * h) * w))
        set_neck(p, pitch=0.10 + 0.04 * osc(t, 2), yaw=0.42, head_yaw=0.2 + 0.06 * osc(t, 2), roll=0.12)
        set_ears(p, back=0.35)
        p["rot"]["jaw"][0] -= 0.10
        p["breath"] = 1.0 + 0.04 * osc(t, 2)
        return p
    return fr


def tree_extra(rig, spec, n):
    per = n / FPS / 2.0
    return dict(trunk_dist=TRUNK_DIST, events=dict(scrape_1=round(0.02, 3), scrape_2=round(per * 0.5, 3),
                                                   scrape_3=round(per, 3), scrape_4=round(per * 1.5, 3)))


def shape_climb(rig, spec):
    """Wspinanie na pień: łapy najpierw opierają się nisko, tułów podnosi się i dosuwa."""
    w = spec["withers"]

    def f(p, t):
        offadd(p, y=-0.06 * w * math.sin(math.pi * win(t, 0.0, 0.6)), z=-0.03 * w * pulse(t, 0.12, 0.1))
        for k in ("FL", "FR"):
            L = p["legs"][k]
            L["tip"].y = min(L["tip"].y, TRUNK_DIST)
    return f


# ------------------------------------------------------------------ A11: tropienie (wejście i wyjście)


def track_gait(rig, spec):
    if "_track_G" in spec:
        return spec["_track_G"]
    import wl_anim2 as W2
    W2.c_track(rig, spec)  # zapisuje parametry chodu tropienia w spec["_track_G"]
    return spec["_track_G"]


def track_ramp(start):
    def fn(rig, spec):
        G, st = track_gait(rig, spec)
        base = idle0(rig, spec)
        n = nfr(0.8)
        Nc = G["frames"]
        poses = []
        for f in range(n + 1):
            u = f / n
            amp = ease(win(u, 0.25, 1.0)) if start else 1.0 - ease(win(u, 0.0, 0.7))
            t = (((f - n) if start else f) / Nc) % 1.0
            p = gait2_frame(rig, G, t, amp, st)
            nk = 1.0 - amp
            low = win(u, 0.0, 0.6) if start else 1.0 - win(u, 0.35, 1.0)
            set_neck(p, pitch=G["neck"] * (low - amp), head_pitch=G["head"] * (low - amp))
            poses.append(deep_lerp(base, p, win(u, 0.0, 0.25)) if start else deep_lerp(p, base, win(u, 0.75, 1.0)) if nk > 0 else p)
        return dict(poses=poses, loop=False, clamp=False, ground_speed=round(G["speed"] * 0.5, 4))
    return fn


# ------------------------------------------------------------------ lista


def behaviour_clips(spec):
    sid = spec["id"]
    legs1 = {"HR": (0.1, 0.9), "HL": (0.0, 0.5)}
    lie_w = {"FL": (0.1, 0.8), "FR": (0.2, 0.9), "HL": (0.0, 0.7), "HR": (0.05, 0.75)}
    groom_in = {"HR": (0.2, 0.95)}
    L = []
    if sid == "black_wolf":
        L += triple("Mark", idle0, fr_mark_leg, 0.8, 3.0, 0.7, legs1, {"HR": (0.0, 0.8), "HL": (0.4, 1.0)})
        L += triple("Howl_Call", idle0, fr_howl, 1.1, 2.6, 1.0)
        L += triple("Howl_Sit", sit_pose, fr_howl_sit, 1.1, 2.6, 1.0)
        L += [("Track_In", track_ramp(True)), ("Track_Out", track_ramp(False))]
    if sid == "lynx":
        L += triple("Mark", idle0, fr_mark_spray, 0.7, 2.4, 0.6, {}, {})
        L += triple("Wash", sit_pose, fr_wash, 0.7, 5.0, 0.7, {"FL": (0.0, 0.9)}, {"FL": (0.1, 1.0)})
    if sid in ("lynx", "bear"):
        L += triple("Squat", idle0, fr_squat, 0.9, 3.0, 0.8, STEP_H, STEP_H, arcs=0.04)
        L += triple("Sleep", rest0, fr_sleep, 1.8, 6.0, 1.3, lie_w, lie_w, arcs=0.02, shape_in=shape_ground, shape_out=shape_wake)
    if sid in ("black_wolf", "lynx"):
        L += triple("Groom_Sit", sit_pose, fr_groom, 0.9, 3.0, 0.8, groom_in, {"HR": (0.0, 0.8)}, arcs=0.02)
    if sid in ("black_wolf", "bear"):
        L += triple("Ear_Scratch", sit_pose, fr_ear_scratch, 0.7, 2.4, 0.7, {"HR": (0.1, 1.0)}, {"HR": (0.0, 0.85)}, arcs=0.02)
    if sid == "bear":
        L += [("Sit_Down", c_sit_down), ("Sit", c_sit), ("Sit_Up", c_sit_up)]
        L += triple("Stand_Two", idle0, fr_stand_two, 1.3, 4.0, 1.2, {"HL": (0.0, 0.45), "HR": (0.12, 0.6)},
                    {"HL": (0.45, 0.9), "HR": (0.55, 1.0), "FL": (0.1, 0.8), "FR": (0.1, 0.85)})
        L += triple("Tree_Scratch", idle0, fr_tree_scratch, 1.6, 2.4, 1.4,
                    {"FL": (0.05, 0.6), "FR": (0.15, 0.7), "HL": (0.35, 0.75), "HR": (0.55, 0.95)},
                    {"FL": (0.25, 0.95), "FR": (0.3, 1.0), "HL": (0.1, 0.5), "HR": (0.3, 0.7)}, arcs=0.08,
                    shape_in=shape_climb, shape_out=shape_climb, extra=tree_extra)
    return L
