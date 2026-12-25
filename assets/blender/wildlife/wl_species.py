# Parametry gatunków: punkty szkieletu (pozycja spoczynkowa, stojąca), bryły ciała (metaballe),
# akcesoria i parametry chodu. Wymiary w metrach. Osie: +Y przód, +Z góra, lewa strona x < 0
# (punkty "_L" podaje się dla lewej strony, prawa jest lustrzana).
import math

from mathutils import Vector

import numpy as np

from wl_common import smoothstep, sstep

V = Vector


# ------------------------------------------------------------------ maski przestrzenne (numpy) dla futra i tekstur

def seg_dist(P, a, b):
    a = np.asarray(a, dtype=np.float64)
    b = np.asarray(b, dtype=np.float64)
    d = b - a
    t = np.clip(((P - a) @ d) / max(d @ d, 1e-12), 0.0, 1.0)
    return np.linalg.norm(P - (a + t[:, None] * d), axis=1)


def poly_dist(P, pts):
    return np.min(np.stack([seg_dist(P, pts[i], pts[i + 1]) for i in range(len(pts) - 1)], 0), 0)


def sph(P, c, r, inner=0.45, scale=(1.0, 1.0, 1.0), mirror=False):
    """Miękka kula/elipsoida: 1 w środku, 0 od promienia r. mirror=True -> obie strony (|x|)."""
    Q = P.copy()
    if mirror:
        Q[:, 0] = np.abs(Q[:, 0])
    d = np.linalg.norm((Q - np.asarray(c)) / np.asarray(scale), axis=1)
    return smoothstep(r, r * inner, d)


def mirror_joints(J):
    out = dict(J)
    for k, v in J.items():
        if k.endswith("_L"):
            out[k[:-2] + "_R"] = V((-v[0], v[1], v[2]))
    return {k: ([V(p) for p in v] if isinstance(v, list) else V(v)) for k, v in out.items()}


# ------------------------------------------------------------------ wspólne bryły kończyn

def front_leg(mb, J, s, R):
    """Przednia kończyna: ramię (triceps), łokieć, przedramię, nadgarstek, śródręcze, łapa.
    R: słownik promieni gatunku."""
    sh, el, wr, pw, tt = J["shoulder" + s], J["elbow" + s], J["wrist" + s], J["fpaw" + s], J["ftoe" + s]
    lat = 1.0 if s == "_R" else -1.0
    # ramię: mięsień trójgłowy za kością ramienną, mięsień naramienny z przodu
    mid = sh.lerp(el, 0.5)
    mb.ellip(mid + V((0, -R["arm_back"], 0.0)), (R["arm"] * 0.78, R["arm"] * 1.15, R["arm"] * 1.45), dir_y=el - sh, stiff=2.4)
    mb.ellip(sh + V((lat * 0.004, 0.012, -0.01)), (R["arm"] * 0.72, R["arm"] * 0.8, R["arm"] * 0.9), stiff=2.6)
    mb.ball(el + V((0, -R["elbow"] * 0.35, 0)), R["elbow"], stiff=3.0)
    # przedramię: grube u góry, zwężone do nadgarstka (flat = spłaszczenie boczne)
    mb.limb(el + (wr - el) * 0.05, wr, R["fore0"], R["fore1"], stiff=3.2, flat=R.get("fore_flat", 0.85))
    mb.ellip(el.lerp(wr, 0.22) + V((0, 0.006, 0)), (R["fore0"] * 0.95, R["fore0"] * 1.8, R["fore0"] * 1.05), dir_y=wr - el, stiff=2.6)
    mb.ball(wr, R["wrist"], stiff=3.6)
    mb.limb(wr, pw, R["meta0"], R["meta1"], stiff=3.6, flat=R.get("meta_flat", 0.9))
    if R.get("paw"):
        pr = R["paw"]
        c = pw.lerp(tt, 0.35) + V((0, 0, pr[2] * 0.15))
        mb.ellip(c, pr, dir_y=V((0, 1, 0)), stiff=3.0)
        if R.get("toes"):
            n, tr = R["toes"]
            for i in range(n):
                a = (i - (n - 1) / 2.0) / max(n - 1, 1)
                mb.ball(c + V((a * pr[0] * 1.5, pr[1] * 0.7 - abs(a) * pr[1] * 0.35, -pr[2] * 0.25)), tr, stiff=3.4)


def hind_leg(mb, J, s, R):
    hp, kn, hk, pw, tt = J["hip" + s], J["knee" + s], J["hock" + s], J["hpaw" + s], J["htoe" + s]
    lat = 1.0 if s == "_R" else -1.0
    # udo: szeroki płat mięśni od biodra do kolana, pośladek (tylne mięśnie uda) za kością
    mid = hp.lerp(kn, 0.45)
    mb.ellip(mid + V((lat * 0.01, 0.0, 0.0)), (R["thigh"] * 0.72, R["thigh"] * 1.25, R["thigh"] * 1.5), dir_y=kn - hp, stiff=2.2)
    mb.ellip(hp.lerp(kn, 0.4) + V((lat * 0.005, -R["ham_back"], -0.02)), (R["thigh"] * 0.62, R["thigh"] * 0.85, R["thigh"] * 1.25), dir_y=V((0, -0.3, -1)), stiff=2.4)
    mb.ball(kn + V((0, 0.01, 0)), R["knee"], stiff=3.0)
    # podudzie: łydka z tyłu, ścięgno Achillesa do guza piętowego
    mb.limb(kn, hk, R["shank0"], R["shank1"], stiff=3.2, flat=0.8)
    calf = kn.lerp(hk, 0.3) + (V((0, -1, 0)) * R["calf_back"])
    mb.ellip(calf, (R["shank0"] * 0.75, R["shank0"] * 1.0, R["shank0"] * 1.6), dir_y=hk - kn, stiff=2.6)
    heel = hk + V((0, -R["hock"] * 0.9, R["hock"] * 0.6))
    mb.limb(calf, heel, R["shank1"] * 0.8, R["hock"] * 0.75, stiff=3.4, flat=0.6)
    mb.ball(hk, R["hock"], stiff=3.6)
    mb.limb(hk, pw, R["mt0"], R["mt1"], stiff=3.6, flat=R.get("meta_flat", 0.9))
    if R.get("hpaw"):
        pr = R["hpaw"]
        c = pw.lerp(tt, 0.35) + V((0, 0, pr[2] * 0.15))
        mb.ellip(c, pr, dir_y=V((0, 1, 0)), stiff=3.0)
        if R.get("toes"):
            n, tr = R["toes"]
            for i in range(n):
                a = (i - (n - 1) / 2.0) / max(n - 1, 1)
                mb.ball(c + V((a * pr[0] * 1.5, pr[1] * 0.7 - abs(a) * pr[1] * 0.35, -pr[2] * 0.25)), tr * 0.95, stiff=3.4)


def chain(mb, pts, radii, stiff=2.4, flat=1.0, n_per=3, depth=None):
    """Łańcuch elipsoid po punktach pts z promieniami radii (gładka interpolacja)."""
    for i in range(len(pts) - 1):
        a, b = V(pts[i]), V(pts[i + 1])
        ra, rb = radii[i], radii[i + 1]
        for k in range(n_per):
            t = k / n_per
            c = a.lerp(b, t)
            r = ra + (rb - ra) * t
            L = (b - a).length
            mb.ellip(c, (r * flat, max(r * 1.2, L / n_per * 0.9), r * (depth or 1.0)), dir_y=b - a, stiff=stiff)
    mb.ellip(V(pts[-1]), (radii[-1] * flat, radii[-1] * 1.1, radii[-1] * (depth or 1.0)), dir_y=V(pts[-1]) - V(pts[-2]), stiff=stiff)


# ================================================================== CZARNY WILK

def leg_lofts(mb, J, s, F, H, stiff=3.0, f_start=0.45, h_start=0.5):
    """Kończyny jako lofty po łańcuchach kości: F/H = (lat[], fa[]) dla przedniej (połowa ramienia..łapa)
    i tylnej (połowa uda..łapa). Górne części kończyn tworzą miękkie bryły mięśni zlewające się z tułowiem."""
    sh, el = J["shoulder" + s], J["elbow" + s]
    hp, kn = J["hip" + s], J["knee" + s]
    mb.loft([sh.lerp(el, f_start), el, J["wrist" + s], J["fpaw" + s]], F[0], F[1], stiff=stiff)
    mb.loft([hp.lerp(kn, h_start), kn, J["hock" + s], J["hpaw" + s]], H[0], H[1], stiff=stiff)


def paw(mb, pw, tt, half, toes, toe_r, stiff=3.0):
    c = V(pw).lerp(V(tt), 0.3) + V((0, 0, half[2] * 0.1))
    mb.ellip(c, half, stiff=stiff)
    for i in range(toes):
        a = (i - (toes - 1) / 2.0) / max(toes - 1, 1)
        mb.ball(c + V((a * half[0] * 1.45, half[1] * 0.62 - abs(a) * half[1] * 0.38, -half[2] * 0.2)), toe_r, stiff=stiff + 0.5)
    mb.ball(c + V((0, -half[1] * 0.35, -half[2] * 0.15)), toe_r * 1.2, stiff=stiff + 0.5)  # poduszka śródstopia


def wolf():
    J = mirror_joints({
        "pelvis": (0, -0.14, 0.67), "pelvis_end": (0, -0.38, 0.665),
        "sp1": (0, -0.02, 0.675), "sp2": (0, 0.10, 0.685), "sp3": (0, 0.21, 0.69), "chest": (0, 0.31, 0.70),
        "neck1": (0, 0.42, 0.765), "neck2": (0, 0.515, 0.84), "nose": (0, 0.79, 0.818),
        "jaw_hinge": (0, 0.585, 0.80), "jaw_tip": (0, 0.762, 0.79), "lip_L": (-0.026, 0.725, 0.81),
        "ear_base_L": (-0.05, 0.565, 0.915), "ear_tip_L": (-0.07, 0.55, 1.025),
        "tail": [(0, -0.40, 0.665), (0, -0.475, 0.62), (0, -0.53, 0.55), (0, -0.565, 0.47), (0, -0.585, 0.385), (0, -0.595, 0.30)],
        "scap_L": (-0.07, 0.24, 0.755), "shoulder_L": (-0.10, 0.355, 0.55), "elbow_L": (-0.093, 0.27, 0.40),
        "wrist_L": (-0.085, 0.29, 0.135), "fpaw_L": (-0.085, 0.305, 0.032), "ftoe_L": (-0.085, 0.355, 0.012),
        "hip_L": (-0.085, -0.32, 0.60), "knee_L": (-0.095, -0.21, 0.40), "hock_L": (-0.085, -0.40, 0.17),
        "hpaw_L": (-0.08, -0.37, 0.032), "htoe_L": (-0.08, -0.32, 0.012),
    })
    # przekroje pionowe tułowia, szyi i głowy: (y, z_góra, z_dół, półszerokość)
    ST = [
        (-0.455, 0.625, 0.585, 0.03), (-0.43, 0.67, 0.555, 0.062), (-0.38, 0.705, 0.535, 0.088), (-0.30, 0.735, 0.54, 0.097),
        (-0.20, 0.745, 0.545, 0.094), (-0.10, 0.75, 0.515, 0.10), (0.0, 0.756, 0.47, 0.112), (0.10, 0.772, 0.425, 0.123),
        (0.19, 0.792, 0.395, 0.127), (0.27, 0.807, 0.395, 0.124), (0.34, 0.815, 0.425, 0.117), (0.395, 0.825, 0.49, 0.11),
        (0.44, 0.855, 0.565, 0.108), (0.49, 0.89, 0.635, 0.10), (0.54, 0.915, 0.70, 0.09), (0.585, 0.924, 0.75, 0.084),
        (0.625, 0.912, 0.772, 0.073), (0.66, 0.893, 0.782, 0.055), (0.70, 0.877, 0.786, 0.042), (0.74, 0.866, 0.79, 0.034),
        (0.775, 0.858, 0.794, 0.031), (0.797, 0.85, 0.80, 0.021),
    ]
    F = ([0.036, 0.033, 0.021, 0.02], [0.044, 0.042, 0.025, 0.022])
    H = ([0.04, 0.037, 0.017, 0.019], [0.06, 0.05, 0.027, 0.022])

    def body(mb, J):
        mb.profile(ST, stiff=3.0)
        for s, lat in (("_L", -1), ("_R", 1)):
            sc, sh, el = J["scap" + s], J["shoulder" + s], J["elbow" + s]
            hp, kn, hk = J["hip" + s], J["knee" + s], J["hock" + s]
            # łopatka i mięśnie barku przylegające do klatki (miękkie zlanie)
            mb.ellip(sc.lerp(sh, 0.5) + V((lat * -0.018, 0, 0)), (0.03, 0.11, 0.06), dir_y=sh - sc, side=(1, 0, 0), stiff=1.4)
            mb.ellip(sh + V((lat * -0.012, 0.0, -0.01)), (0.034, 0.06, 0.05), dir_y=el - sh, side=(1, 0, 0), stiff=1.5)  # staw barkowy
            # ramię: triceps za kością ramienną (wypełnia kąt łokcia)
            mb.ellip(sh.lerp(el, 0.45) + V((lat * -0.004, -0.022, 0.015)), (0.033, 0.07, 0.045), dir_y=el - sh, side=(1, 0, 0), stiff=1.6)
            mb.ball(el + V((0, -0.014, 0.012)), 0.019, stiff=2.6)  # wyrostek łokciowy
            # udo: szeroki płat od zadu do kolana, mięśnie tylne uda do podudzia
            mb.ellip(hp.lerp(kn, 0.42) + V((lat * -0.002, 0.0, 0.0)), (0.046, 0.14, 0.09), dir_y=kn - hp, side=(1, 0, 0), stiff=1.4)
            mb.ellip(V((hp.x, -0.395, 0.55)), (0.036, 0.12, 0.048), dir_y=(0, 0.45, -1), side=(1, 0, 0), stiff=1.6)
            mb.ball(kn + V((0, 0.012, 0)), 0.026, stiff=2.6)  # rzepka
            mb.ellip(kn.lerp(hk, 0.32) + V((0, -0.022, 0)), (0.024, 0.075, 0.034), dir_y=hk - kn, side=(1, 0, 0), stiff=2.0)  # łydka
            mb.loft([kn.lerp(hk, 0.4) + V((0, -0.038, 0)), hk + V((0, -0.022, 0.012))], [0.011, 0.009], [0.017, 0.011], stiff=3.4)  # ścięgno
            mb.ball(hk + V((0, -0.012, 0.006)), 0.017, stiff=3.4)
            mb.ball(J["wrist" + s] + V((0, -0.008, 0)), 0.021, stiff=3.6)
            leg_lofts(mb, J, s, F, H)
            paw(mb, J["fpaw" + s], J["ftoe" + s], (0.033, 0.045, 0.021), 4, 0.0125)
            paw(mb, J["hpaw" + s], J["htoe" + s], (0.03, 0.041, 0.02), 4, 0.0115)
            # głowa: łuki jarzmowe i policzki z futrem, łuki brwiowe, boki kufy (wargi górne)
            mb.ellip((lat * 0.052, 0.612, 0.835), (0.03, 0.05, 0.036), stiff=2.0)
            mb.ellip((lat * 0.068, 0.57, 0.795), (0.034, 0.055, 0.058), stiff=1.7)   # kreza policzkowa
            mb.ellip((lat * 0.062, 0.49, 0.75), (0.05, 0.08, 0.085), dir_y=(0, 1, 0.6), stiff=1.5)   # boczna grzywa szyi
            mb.ball((lat * 0.027, 0.645, 0.882), 0.018, stiff=2.6)
            mb.ellip((lat * 0.025, 0.71, 0.806), (0.019, 0.058, 0.024), stiff=2.6)
        # grzywa na karku i kreza: uniesione futro szyi
        mb.ellip((0, 0.43, 0.81), (0.09, 0.14, 0.065), dir_y=(0, 1, 0.75), stiff=1.6)
        mb.ellip((0, 0.47, 0.63), (0.075, 0.1, 0.08), dir_y=(0, 1, 0.4), stiff=1.5)   # kreza pod gardłem i na piersi
        mb.ellip((0, 0.786, 0.826), (0.021, 0.02, 0.019), stiff=3.0)  # nos
        # ogon puszysty, najgrubszy w 1/3 długości
        T = J["tail"]
        mb.loft(T, [0.026, 0.036, 0.046, 0.048, 0.04, 0.024], [0.03, 0.042, 0.052, 0.054, 0.045, 0.026], stiff=2.6)

    def jaw(mb, J):
        mb.loft([(0, 0.59, 0.797), (0, 0.68, 0.788), (0, 0.762, 0.79)], [0.042, 0.029, 0.018], [0.027, 0.022, 0.015], stiff=3.0, side=(1, 0, 0))
        mb.ellip((0, 0.65, 0.775), (0.032, 0.06, 0.018), stiff=2.4)

    return dict(
        id="black_wolf", J=J, body=body, jaw=jaw, res=0.005,
        withers=0.80, length=1.30, tail_len=0.46,
        tris_body=9800, tris_jaw=700,
        eyes=dict(center=(0.034, 0.655, 0.876), dir=(0.45, 0.88, 0.10), r=0.0125, squash=(1.0, 0.78)),
        ears=dict(height=0.10, width=0.08, depth=0.032, cup=0.55, front=(0.3, 1.0, 0.05), up=(0.2, -0.12, 1.0)),
        teeth=dict(zm=0.797, cx=0.016, cy=0.026, up=0.019, lo=0.015, premolars=3),
        claws=dict(front=(4, 0.016, 0.0034, (0.033, 0.045, 0.021), 0.0125), hind=(4, 0.014, 0.0032, (0.03, 0.041, 0.02), 0.0115)),
        fur_len=wolf_fur,
        mouth=dict(zm=0.797, y0=0.60, y1=0.765, hw=0.032), nose_c=(0, 0.786, 0.826), nose_r=0.026,
        breath_r=(0.15, 0.24, 0.2), lip_r=0.04,
        anim=dict(
            idle_neck=-0.05, idle_head=0.02, ears_rest=0.05, tail_rest=0.05, tail_idle_wave=0.12, pant=1.0,
            gaits=dict(
                walk=dict(name="stepa", frames=15, speed=2.2, duty=0.58, phases=dict(HL=0.0, FL=0.25, HR=0.5, FR=0.75),
                          lift_f=0.07, lift_h=0.06, flex_f=70, flex_h=35, bob=0.006, pitch=0.02, roll=0.03, yaw=0.025, sway=0.006,
                          nod=0.025, neck=-0.08, head=0.04, tail_pitch=0.05, tail_wave=0.25, scap=16, narrow=0.85, bias_f=0.01, crouch=0.03),
                trot=dict(name="klus", frames=14, speed=3.2, duty=0.42, phases=dict(HL=0.0, FR=0.02, HR=0.5, FL=0.52),
                          lift_f=0.09, lift_h=0.08, flex_f=85, flex_h=40, bob=0.012, pitch=0.02, roll=0.02, yaw=0.015, sway=0.004,
                          nod=0.01, neck=-0.12, head=0.06, tail_pitch=0.1, tail_wave=0.12, scap=18, narrow=0.7, crouch=0.035),
                run=dict(name="galop", frames=12, speed=6.4, duty=0.28, phases=dict(HL=0.0, HR=0.09, FR=0.44, FL=0.54),
                         lift_f=0.16, lift_h=0.13, flex_f=110, flex_h=50, bob=0.03, pitch=0.09, roll=0.0, yaw=0.0, flex=0.22,
                         neck=-0.15, head=0.1, tail_pitch=0.25, tail_bob=0.05, ears_back=0.5, scap=24, narrow=0.9, crouch=0.06,
                         meta_in=12, meta_out=30, toe_roll=45),
            ),
            lying="sphinx", lie_pitch=-0.08, lie_neck=0.2, lie_head=-0.1, lie_tail_yaw=0.9,
            graze="sniff", attack="bite", attack_frames=20, hit_frac=0.4, alert_tail=0.25,
            extras=("Howl", "Snarl", "Eat"),
        ),
        attack_point=lambda J, sp: (V((0, J["jaw_tip"].y + 0.01, J["jaw_tip"].z + 0.01)), "head"),
    )


def wolf_fur(P, N, J):
    """Długość futra [m] dla przemieszczenia kępek: kreza na szyi i piersi, puszysty ogon, portki na udach."""
    y, z = P[:, 1], P[:, 2]
    L = np.full(len(P), 0.0105)
    L = np.maximum(L, 0.04 * smoothstep(0.19, 0.07, seg_dist(P, (0, 0.30, 0.76), (0, 0.55, 0.86))))   # grzywa karku
    L = np.maximum(L, 0.03 * sph(P, (0, 0.45, 0.60), 0.15))                                          # kreza piersi
    L = np.maximum(L, 0.028 * sph(P, (0.068, 0.57, 0.795), 0.065, mirror=True))                      # bokobrody
    L = np.maximum(L, 0.032 * smoothstep(0.08, 0.03, poly_dist(P, J["tail"])) * smoothstep(-0.40, -0.44, y))
    L = np.maximum(L, 0.022 * sph(P, (0.07, -0.42, 0.50), 0.11, mirror=True))
    L = np.maximum(L, 0.011 * smoothstep(0.50, 0.44, z) * smoothstep(-0.18, -0.08, y) * smoothstep(0.34, 0.26, y))
    L *= 0.12 + 0.88 * smoothstep(0.70, 0.645, y)          # krótki włos na kufie
    legs = smoothstep(0.34, 0.22, z) * smoothstep(-0.44, -0.40, -np.abs(y + 0.0) * 0 - 0.5)
    L = np.where(z < 0.34, L * (0.25 + 0.75 * smoothstep(0.12, 0.34, z)), L)
    L = np.where(z < 0.06, 0.0, L)
    return L


# ------------------------------------------------------------------ wspólne akcesoria gatunkowe (poroże, rogi, broda, wąsy)

def antlers(spec, surf, parts):
    """Poroże jelenia szlachetnego: tyka z różą u nasady, oczniak, nadoczniak, opierak i korona (12 odnóg)."""
    import wl_common as C
    from wl_build import PART_ANTLER
    for sx in (-1.0, 1.0):
        loc, _ = surf.hit(V((sx * 0.055, 0.77, 2.2)), V((0, 0, -1)), 3.0)
        b = loc - V((0, 0, 0.012))
        beam = C.bezier(b, b + V((sx * 0.10, -0.12, 0.30)), b + V((sx * 0.32, -0.30, 0.62)), b + V((sx * 0.24, -0.16, 0.96)), 22)
        rad = [0.03 * (1 - 0.62 * (i / 21.0)) for i in range(22)]
        v, f, _ = C.tube(beam, rad, sides=9, cap_start=True, tip=True,
                         section=lambda i, a: 1.0 + 0.08 * math.sin(a * 3 + i * 1.7) + 0.05 * math.sin(i * 2.3))
        parts.append(C.Part("antler", v, f, PART_ANTLER, bone="head", aux=[V((min((p - b).length / 1.0, 1.0), 0, 0)) for p in v]))
        # róża (pierścień perełek u nasady)
        ring = C.bezier(b + V((0, 0, 0.012)), b + V((0, 0, 0.016)), b + V((0, 0, 0.02)), b + V((0, 0, 0.024)), 4)
        v, f, _ = C.tube(ring, [0.042, 0.046, 0.044, 0.034], sides=12, tip=False,
                         section=lambda i, a: 1.0 + 0.1 * math.sin(a * 9))
        parts.append(C.Part("burr", v, f, PART_ANTLER, bone="head", aux=[V((0.0, 0, 0)) for _ in v]))
        tines = [(0.07, V((sx * 0.06, 0.95, 0.30)), 0.30, 0.017, 0.35), (0.16, V((sx * 0.05, 0.92, 0.42)), 0.24, 0.015, 0.3),
                 (0.47, V((sx * -0.05, 0.85, 0.55)), 0.25, 0.014, 0.35), (0.83, V((sx * -0.25, 0.55, 0.75)), 0.17, 0.011, 0.3),
                 (0.90, V((sx * 0.25, 0.45, 0.85)), 0.15, 0.01, 0.25), (0.95, V((sx * -0.1, -0.35, 0.9)), 0.12, 0.009, 0.2)]
        for t, d, length, r0, curve in tines:
            i = int(t * 21)
            base = beam[i]
            d = d.normalized()
            pts = C.bezier(base - d * 0.01, base + d * length * 0.4, base + d * length * 0.75 + V((0, 0, length * curve * 0.4)), base + d * length + V((0, 0, length * curve)), 8)
            rr = [r0 * (1 - 0.85 * (k / 7.0)) for k in range(8)]
            v, f, _ = C.tube(pts, rr, sides=7, tip=True)
            parts.append(C.Part("tine", v, f, PART_ANTLER, bone="head", aux=[V((min(0.45 + 0.55 * (p - base).length / length, 1.0), 0, 0)) for p in v]))


def goat_horns(spec, surf, parts):
    """Rogi kozy: szablaste, odgięte do tyłu, z poprzecznymi guzami (sękami) na przedniej krawędzi."""
    import wl_common as C
    from wl_build import PART_HORN
    for sx in (-1.0, 1.0):
        loc, _ = surf.hit(V((sx * 0.032, 0.52, 1.5)), V((0, 0, -1)), 2.0)
        b = loc - V((0, 0, 0.01))
        pts = C.bezier(b, b + V((sx * 0.018, -0.025, 0.14)), b + V((sx * 0.07, -0.19, 0.27)), b + V((sx * 0.095, -0.33, 0.20)), 30)
        L = sum((pts[i + 1] - pts[i]).length for i in range(29))
        rad = [0.029 * (1 - 0.8 * (i / 29.0)) ** 1.1 + 0.002 for i in range(30)]

        def sec(i, a, sx=sx):
            # przekrój zbliżony do trójkąta (płaska przednia ściana) + sęki co ~3,5 cm
            tri = 1.0 + 0.12 * math.cos(3 * a)
            knot = 0.13 * max(0.0, math.cos(a - math.pi * 0.5)) ** 2 * (0.5 + 0.5 * math.cos(i * L / 29.0 / 0.035 * 2 * math.pi))
            return tri + knot * (1 - i / 29.0)
        v, f, _ = C.tube(pts, rad, sides=12, tip=True, section=sec, twist_ref=(0, 1, 0))
        aux = []
        for p in v:
            dd = min(range(30), key=lambda k: (pts[k] - p).length)
            aux.append(V((dd / 29.0, dd * L / 29.0, 0)))
        parts.append(C.Part("horn", v, f, PART_HORN, bone="head", aux=aux))


def goat_beard(spec, surf, parts):
    import wl_common as C
    from wl_build import PART_BEARD
    for i in range(9):
        a = (i - 4) / 4.0
        b = V((a * 0.014, 0.615 - abs(a) * 0.03, 0.795))
        length = 0.11 - abs(a) * 0.04
        pts = [b + V((0, 0.005, 0.01)), b + V((a * 0.004, -0.01, -length * 0.5)), b + V((a * 0.008, -0.025, -length))]
        v, f, _ = C.tube(pts, [0.008, 0.006, 0.0015], sides=6)
        parts.append(C.Part("beard", v, f, PART_BEARD, bone="jaw"))


def whiskers(spec, surf, parts, root, n=7, length=0.075, color_part=None):
    import wl_common as C
    from wl_build import PART_TUFT
    for sx in (-1.0, 1.0):
        for i in range(n):
            a = (i - (n - 1) / 2.0) / ((n - 1) / 2.0)
            b = V((sx * root[0], root[1] + 0.006 * a, root[2] - 0.008 * a))
            d = V((sx * 0.85, -0.35 + 0.15 * a, -0.15 * a - 0.08)).normalized()
            pts = [b - d * 0.004, b + d * length * 0.5 + V((0, 0, -0.004)), b + d * length * (1 - 0.1 * abs(a)) + V((0, 0, -0.012))]
            v, f, _ = C.tube(pts, [0.0009, 0.0006, 0.0002], sides=3)
            parts.append(C.Part("whisker", v, f, PART_TUFT, bone="lip_L" if sx < 0 else "lip_R", aux=[V((0, 0, 1.0)) for _ in v]))


# ================================================================== RYŚ

def lynx():
    J = mirror_joints({
        "pelvis": (0, -0.14, 0.585), "pelvis_end": (0, -0.36, 0.585),
        "sp1": (0, -0.03, 0.575), "sp2": (0, 0.08, 0.56), "sp3": (0, 0.18, 0.55), "chest": (0, 0.27, 0.55),
        "neck1": (0, 0.35, 0.575), "neck2": (0, 0.42, 0.61), "nose": (0, 0.585, 0.565),
        "jaw_hinge": (0, 0.455, 0.575), "jaw_tip": (0, 0.565, 0.552), "lip_L": (-0.02, 0.548, 0.565),
        "ear_base_L": (-0.042, 0.455, 0.675), "ear_tip_L": (-0.05, 0.445, 0.755),
        "tail": [(0, -0.37, 0.585), (0, -0.43, 0.57), (0, -0.475, 0.535), (0, -0.505, 0.49)],
        "scap_L": (-0.055, 0.20, 0.62), "shoulder_L": (-0.08, 0.29, 0.44), "elbow_L": (-0.078, 0.215, 0.31),
        "wrist_L": (-0.072, 0.245, 0.085), "fpaw_L": (-0.072, 0.262, 0.03), "ftoe_L": (-0.072, 0.31, 0.014),
        "hip_L": (-0.072, -0.30, 0.55), "knee_L": (-0.085, -0.16, 0.35), "hock_L": (-0.072, -0.36, 0.15),
        "hpaw_L": (-0.068, -0.33, 0.03), "htoe_L": (-0.068, -0.28, 0.014),
    })
    ST = [
        (-0.40, 0.60, 0.555, 0.03), (-0.38, 0.64, 0.52, 0.06), (-0.33, 0.668, 0.50, 0.082), (-0.25, 0.672, 0.49, 0.09),
        (-0.15, 0.662, 0.47, 0.09), (-0.05, 0.648, 0.43, 0.096), (0.05, 0.634, 0.39, 0.105), (0.13, 0.628, 0.357, 0.108),
        (0.21, 0.628, 0.338, 0.106), (0.28, 0.628, 0.35, 0.098), (0.33, 0.624, 0.40, 0.088), (0.37, 0.632, 0.455, 0.08),
        (0.41, 0.66, 0.505, 0.076), (0.45, 0.686, 0.528, 0.08), (0.49, 0.692, 0.53, 0.084), (0.525, 0.678, 0.535, 0.07),
        (0.555, 0.645, 0.54, 0.046), (0.578, 0.618, 0.545, 0.03), (0.593, 0.598, 0.55, 0.016),
    ]
    F = ([0.034, 0.032, 0.022, 0.024], [0.042, 0.04, 0.027, 0.026])
    H = ([0.04, 0.034, 0.018, 0.022], [0.062, 0.048, 0.028, 0.025])

    def body(mb, J):
        mb.profile(ST, stiff=3.0)
        for s, lat in (("_L", -1), ("_R", 1)):
            sc, sh, el = J["scap" + s], J["shoulder" + s], J["elbow" + s]
            hp, kn, hk = J["hip" + s], J["knee" + s], J["hock" + s]
            mb.ellip(sc.lerp(sh, 0.5) + V((lat * -0.012, 0, 0)), (0.028, 0.095, 0.05), dir_y=sh - sc, side=(1, 0, 0), stiff=1.5)
            mb.ellip(sh + V((lat * -0.01, 0.0, -0.01)), (0.03, 0.05, 0.045), dir_y=el - sh, side=(1, 0, 0), stiff=1.5)
            mb.ellip(sh.lerp(el, 0.45) + V((lat * -0.004, -0.02, 0.012)), (0.03, 0.06, 0.04), dir_y=el - sh, side=(1, 0, 0), stiff=1.6)
            mb.ball(el + V((0, -0.012, 0.01)), 0.017, stiff=2.6)
            mb.ellip(hp.lerp(kn, 0.42), (0.045, 0.14, 0.085), dir_y=kn - hp, side=(1, 0, 0), stiff=1.4)
            mb.ellip(V((hp.x, -0.37, 0.49)), (0.035, 0.11, 0.045), dir_y=(0, 0.4, -1), side=(1, 0, 0), stiff=1.6)
            mb.ball(kn + V((0, 0.01, 0)), 0.025, stiff=2.6)
            mb.ellip(kn.lerp(hk, 0.3) + V((0, -0.02, 0)), (0.024, 0.075, 0.033), dir_y=hk - kn, side=(1, 0, 0), stiff=2.0)
            mb.loft([kn.lerp(hk, 0.4) + V((0, -0.035, 0)), hk + V((0, -0.02, 0.012))], [0.01, 0.008], [0.016, 0.01], stiff=3.4)
            mb.ball(hk + V((0, -0.012, 0.006)), 0.016, stiff=3.4)
            mb.ball(J["wrist" + s] + V((0, -0.006, 0)), 0.022, stiff=3.4)
            leg_lofts(mb, J, s, F, H)
            paw(mb, J["fpaw" + s], J["ftoe" + s], (0.037, 0.043, 0.022), 4, 0.0135)
            paw(mb, J["hpaw" + s], J["htoe" + s], (0.033, 0.041, 0.021), 4, 0.0125)
            # kocia głowa: szerokie łuki jarzmowe, kryza policzkowa (bokobrody), poduszki wąsów
            mb.ellip((lat * 0.05, 0.505, 0.59), (0.03, 0.04, 0.035), stiff=2.0)
            mb.ellip((lat * 0.068, 0.47, 0.548), (0.034, 0.045, 0.058), dir_y=(0, 0.6, -1), stiff=1.6)
            mb.ball((lat * 0.024, 0.52, 0.64), 0.016, stiff=2.6)
            mb.ellip((lat * 0.019, 0.56, 0.557), (0.02, 0.024, 0.019), stiff=2.6)
        mb.ellip((0, 0.585, 0.572), (0.013, 0.012, 0.011), stiff=3.0)
        mb.loft(J["tail"], [0.026, 0.028, 0.028, 0.022], [0.028, 0.03, 0.03, 0.024], stiff=2.8)

    def jaw(mb, J):
        mb.loft([(0, 0.46, 0.568), (0, 0.52, 0.553), (0, 0.565, 0.552)], [0.034, 0.024, 0.014], [0.018, 0.014, 0.01], stiff=3.0, side=(1, 0, 0))
        mb.ellip((0, 0.53, 0.544), (0.02, 0.03, 0.012), stiff=2.6)

    def extras(spec, surf, parts):
        whiskers(spec, surf, parts, (0.017, 0.567, 0.56), n=7, length=0.08)

    return dict(
        id="lynx", J=J, body=body, jaw=jaw, res=0.0045, extras=extras,
        withers=0.62, length=1.0, tail_len=0.18, tris_body=9600, tris_jaw=500,
        eyes=dict(center=(0.029, 0.535, 0.636), dir=(0.36, 0.92, 0.06), r=0.0125, squash=(1.0, 0.9)),
        ears=dict(height=0.088, width=0.066, depth=0.024, cup=0.6, front=(0.2, 1.0, 0.05), up=(0.2, -0.15, 1.0), tuft=(0.045, 0.0035)),
        teeth=dict(zm=0.553, cx=0.012, cy=0.012, up=0.014, lo=0.011, premolars=2, scale=0.85),
        claws=dict(front=(4, 0.008, 0.0022, (0.037, 0.043, 0.022), 0.0135), hind=(4, 0.007, 0.002, (0.033, 0.041, 0.021), 0.0125)),
        fur_len=lynx_fur,
        mouth=dict(zm=0.553, y0=0.475, y1=0.565, hw=0.024), nose_c=(0, 0.586, 0.574), nose_r=0.015,
        breath_r=(0.13, 0.22, 0.17), lip_r=0.028,
        attack_point=lambda J, sp: ((J["ftoe_L"] + J["ftoe_R"]) * 0.5 + V((0, 0.02, 0.02)), "leg_front_R_foot"),
        anim=dict(
            idle_neck=-0.1, idle_head=0.05, ears_rest=0.0, tail_rest=-0.1, tail_idle_wave=0.25,
            gaits=dict(
                walk=dict(name="stepa", frames=18, speed=1.8, duty=0.6, phases=dict(HL=0.0, FL=0.24, HR=0.5, FR=0.74),
                          lift_f=0.05, lift_h=0.045, flex_f=70, flex_h=35, bob=0.005, pitch=0.02, roll=0.02, yaw=0.03, sway=0.005,
                          nod=0.01, neck=-0.22, head=0.12, tail_pitch=-0.05, tail_wave=0.15, scap=22, narrow=0.8, crouch=0.025),
                run=dict(name="pol-skok", frames=11, speed=6.9, duty=0.27, phases=dict(HL=0.0, HR=0.05, FL=0.46, FR=0.57),
                         lift_f=0.13, lift_h=0.11, flex_f=110, flex_h=55, bob=0.03, pitch=0.1, flex=0.32, neck=-0.12, head=0.1,
                         tail_pitch=0.1, tail_bob=0.08, ears_back=0.4, scap=28, narrow=0.85, crouch=0.06, meta_in=12, meta_out=30, toe_roll=45),
                stalk=dict(name="skradanie", frames=40, speed=0.75, duty=0.72, phases=dict(HL=0.0, FL=0.26, HR=0.5, FR=0.76),
                           lift_f=0.035, lift_h=0.03, flex_f=60, flex_h=30, bob=0.003, pitch=0.0, roll=0.015, yaw=0.02, sway=0.004,
                           nod=0.0, neck=-0.45, head=0.35, tail_pitch=-0.15, tail_wave=0.1, scap=30, narrow=0.9, crouch=0.12, ears_back=-0.1),
            ),
            lying="sphinx", lie_pitch=0.13, lie_neck=0.25, lie_head=-0.1, lie_tail_yaw=0.6,
            graze="sniff", attack="pounce", attack_frames=20, hit_frac=0.4, alert_tail=0.0, alert_tail_wave=0.4,
            extras=("Eat",),
        ),
    )


def lynx_fur(P, N, J):
    y, z = P[:, 1], P[:, 2]
    L = np.full(len(P), 0.0065)
    L = np.maximum(L, 0.04 * sph(P, (0.07, 0.462, 0.535), 0.07, mirror=True))           # bokobrody (kryza)
    L = np.maximum(L, 0.014 * sph(P, (0, 0.40, 0.50), 0.09))                            # gardło
    L = np.maximum(L, 0.012 * smoothstep(0.42, 0.36, z) * smoothstep(-0.2, -0.1, y) * smoothstep(0.26, 0.18, y))
    L = np.maximum(L, 0.012 * smoothstep(0.05, 0.02, poly_dist(P, J["tail"])) * smoothstep(-0.36, -0.40, y))
    L *= 0.15 + 0.85 * smoothstep(0.56, 0.53, y)
    L = np.where(z < 0.3, L * (0.35 + 0.65 * smoothstep(0.08, 0.3, z)), L)
    L = np.where(z < 0.05, 0.0, L)
    return L


# ================================================================== NIEDŹWIEDŹ BRUNATNY

def bear():
    J = mirror_joints({
        "pelvis": (0, -0.40, 0.93), "pelvis_end": (0, -0.76, 0.90),
        "sp1": (0, -0.22, 0.95), "sp2": (0, -0.02, 0.97), "sp3": (0, 0.18, 0.99), "chest": (0, 0.36, 0.98),
        "neck1": (0, 0.52, 0.95), "neck2": (0, 0.66, 0.92), "nose": (0, 1.04, 0.845),
        "jaw_hinge": (0, 0.74, 0.86), "jaw_tip": (0, 1.0, 0.785), "lip_L": (-0.048, 0.93, 0.80),
        "ear_base_L": (-0.10, 0.71, 1.05), "ear_tip_L": (-0.12, 0.70, 1.12),
        "tail": [(0, -0.80, 0.90), (0, -0.86, 0.86), (0, -0.89, 0.80)],
        "scap_L": (-0.12, 0.30, 1.02), "shoulder_L": (-0.19, 0.46, 0.72), "elbow_L": (-0.18, 0.34, 0.50),
        "wrist_L": (-0.17, 0.40, 0.15), "fpaw_L": (-0.17, 0.50, 0.045), "ftoe_L": (-0.17, 0.60, 0.02),
        "hip_L": (-0.15, -0.56, 0.85), "knee_L": (-0.18, -0.36, 0.52), "hock_L": (-0.16, -0.62, 0.085),
        "hpaw_L": (-0.155, -0.42, 0.04), "htoe_L": (-0.155, -0.31, 0.018),
    })
    ST = [
        (-0.90, 0.87, 0.71, 0.08), (-0.86, 0.96, 0.61, 0.17), (-0.78, 1.01, 0.55, 0.235), (-0.64, 1.035, 0.51, 0.275),
        (-0.46, 1.03, 0.48, 0.295), (-0.25, 1.025, 0.46, 0.305), (-0.05, 1.045, 0.45, 0.31), (0.14, 1.09, 0.46, 0.30),
        (0.29, 1.125, 0.48, 0.28), (0.41, 1.11, 0.53, 0.255), (0.51, 1.08, 0.60, 0.228), (0.61, 1.06, 0.665, 0.205),
        (0.69, 1.055, 0.71, 0.19), (0.77, 1.045, 0.735, 0.178), (0.85, 1.0, 0.75, 0.135), (0.91, 0.955, 0.765, 0.095),
        (0.97, 0.915, 0.778, 0.07), (1.02, 0.888, 0.786, 0.055), (1.05, 0.872, 0.795, 0.038), (1.07, 0.857, 0.805, 0.02),
    ]
    F = ([0.11, 0.096, 0.076, 0.072], [0.125, 0.105, 0.08, 0.066])
    H = ([0.115, 0.094, 0.068, 0.066], [0.165, 0.115, 0.078, 0.062])

    def body(mb, J):
        mb.profile(ST, stiff=3.0)
        mb.ellip((0, 0.26, 1.06), (0.17, 0.23, 0.1), stiff=1.6)  # garb (mięśnie łopatek)
        for s, lat in (("_L", -1), ("_R", 1)):
            sc, sh, el = J["scap" + s], J["shoulder" + s], J["elbow" + s]
            hp, kn, hk = J["hip" + s], J["knee" + s], J["hock" + s]
            mb.ellip(sc.lerp(sh, 0.5) + V((lat * -0.02, 0, 0)), (0.085, 0.2, 0.14), dir_y=sh - sc, side=(1, 0, 0), stiff=1.4)
            mb.ellip(sh.lerp(el, 0.45) + V((lat * -0.01, -0.03, 0.02)), (0.095, 0.15, 0.115), dir_y=el - sh, side=(1, 0, 0), stiff=1.5)
            mb.ellip(el.lerp(J["wrist" + s], 0.25) + V((0, 0.01, 0)), (0.095, 0.15, 0.105), dir_y=J["wrist" + s] - el, side=(1, 0, 0), stiff=1.8)
            mb.ellip(hp.lerp(kn, 0.42), (0.11, 0.25, 0.17), dir_y=kn - hp, side=(1, 0, 0), stiff=1.4)
            mb.ellip(V((hp.x, -0.72, 0.72)), (0.095, 0.19, 0.115), dir_y=(0, 0.3, -1), side=(1, 0, 0), stiff=1.6)
            mb.ellip(kn.lerp(hk, 0.3) + V((0, -0.03, 0)), (0.085, 0.16, 0.095), dir_y=hk - kn, side=(1, 0, 0), stiff=1.8)
            leg_lofts(mb, J, s, F, H)
            paw(mb, J["fpaw" + s], J["ftoe" + s], (0.08, 0.095, 0.038), 5, 0.025)
            mb.ellip(V(J["hpaw" + s]).lerp(V(J["hock" + s]), 0.45) + V((0, 0, 0.0)), (0.07, 0.13, 0.04), stiff=2.6)  # stopa stopochodna
            paw(mb, J["hpaw" + s], J["htoe" + s], (0.07, 0.08, 0.034), 5, 0.023)
            # szeroka głowa: policzki, łuki brwiowe, boki pyska
            mb.ellip((lat * 0.115, 0.78, 0.865), (0.075, 0.1, 0.09), stiff=1.7)
            mb.ball((lat * 0.05, 0.87, 0.95), 0.035, stiff=2.4)
            mb.ellip((lat * 0.04, 0.96, 0.81), (0.03, 0.08, 0.035), stiff=2.6)
        mb.ellip((0, 1.05, 0.845), (0.038, 0.03, 0.03), stiff=3.0)  # nos
        mb.loft(J["tail"], [0.04, 0.035, 0.022], [0.04, 0.035, 0.022], stiff=2.6)

    def jaw(mb, J):
        mb.loft([(0, 0.76, 0.86), (0, 0.89, 0.79), (0, 1.0, 0.787)], [0.07, 0.05, 0.03], [0.04, 0.032, 0.022], stiff=3.0, side=(1, 0, 0))
        mb.ellip((0, 0.86, 0.78), (0.05, 0.1, 0.03), stiff=2.4)

    return dict(
        id="bear", J=J, body=body, jaw=jaw, res=0.008,
        withers=1.10, length=2.0, tail_len=0.1, tris_body=11000, tris_jaw=800,
        eyes=dict(center=(0.058, 0.885, 0.93), dir=(0.32, 0.94, 0.12), r=0.011, squash=(1.0, 0.85), embed=0.5),
        ears=dict(height=0.075, width=0.085, depth=0.03, cup=0.7, front=(0.3, 1.0, 0.1), up=(0.35, -0.1, 1.0), embed=0.3, round=True),
        teeth=dict(zm=0.795, cx=0.03, cy=0.035, up=0.032, lo=0.026, premolars=3, scale=1.7),
        claws=dict(front=(5, 0.07, 0.008, (0.08, 0.095, 0.038), 0.025), hind=(5, 0.034, 0.0065, (0.07, 0.08, 0.034), 0.023), curve=0.45),
        fur_len=bear_fur,
        mouth=dict(zm=0.795, y0=0.77, y1=1.0, hw=0.055), nose_c=(0, 1.06, 0.845), nose_r=0.04,
        breath_r=(0.3, 0.42, 0.33), lip_r=0.06,
        attack_point=lambda J, sp: (V(J["ftoe_R"]) + V((0, 0.04, 0.03)), "leg_front_R_foot"),
        anim=dict(
            idle_neck=-0.1, idle_head=0.05, ears_rest=0.0, tail_rest=0.0, tail_idle_wave=0.05,
            gaits=dict(
                walk=dict(name="stepa", frames=20, speed=2.0, duty=0.64, phases=dict(HL=0.0, FL=0.22, HR=0.5, FR=0.72),
                          lift_f=0.09, lift_h=0.07, flex_f=55, flex_h=35, bob=0.012, pitch=0.025, roll=0.06, yaw=0.05, sway=0.02,
                          nod=0.03, neck=-0.15, head=0.05, tail_pitch=0.0, tail_wave=0.05, scap=18, narrow=0.9, crouch=0.03,
                          hind_expl=True, meta_in=4, meta_out=18),
                run=dict(name="galop", frames=14, speed=5.4, duty=0.36, phases=dict(HL=0.0, HR=0.1, FR=0.45, FL=0.56),
                         lift_f=0.18, lift_h=0.14, flex_f=90, flex_h=50, bob=0.05, pitch=0.1, flex=0.18, neck=-0.1, head=0.05,
                         tail_pitch=0.0, ears_back=0.4, scap=24, narrow=0.95, crouch=0.06, hind_expl=True, meta_in=8, meta_out=30, toe_roll=40),
            ),
            lying="sphinx", lie_pitch=0.10, lie_neck=0.05, lie_head=-0.15, lie_tail_yaw=0.0, lie_frames=60, stand_frames=54,
            graze="root", graze_max_neck=1.2, attack="swipe", attack_frames=26, hit_frac=0.4, alert_neck=0.2, alert_tail=0.0,
            death_frames=54, hit_frames=13, extras=("Rear_Up", "Eat"),
        ),
    )


def bear_fur(P, N, J):
    y, z = P[:, 1], P[:, 2]
    L = np.full(len(P), 0.02)
    L = np.maximum(L, 0.042 * sph(P, (0, 0.26, 1.08), 0.32))                    # garb
    L = np.maximum(L, 0.034 * sph(P, (0.13, 0.70, 0.84), 0.15, mirror=True))    # kryza policzkowa i szyja
    L = np.maximum(L, 0.03 * smoothstep(0.62, 0.50, z) * smoothstep(0.0, -0.5, N[:, 2]))   # zwis futra pod brzuchem
    L = np.maximum(L, 0.03 * smoothstep(0.55, 0.3, z) * smoothstep(0.2, -0.6, N[:, 1]) * (y > 0.2))  # „pióra” za przedramieniem
    L *= 0.2 + 0.8 * smoothstep(0.93, 0.87, y)
    L = np.where(z < 0.3, L * (0.45 + 0.55 * smoothstep(0.08, 0.3, z)), L)
    L = np.where(z < 0.05, 0.0, L)
    return L


# ================================================================== JELEŃ SZLACHETNY (BYK)

def deer():
    J = mirror_joints({
        "pelvis": (0, -0.32, 1.13), "pelvis_end": (0, -0.68, 1.12),
        "sp1": (0, -0.14, 1.14), "sp2": (0, 0.04, 1.155), "sp3": (0, 0.22, 1.17), "chest": (0, 0.40, 1.18),
        "neck1": (0, 0.56, 1.36), "neck2": (0, 0.67, 1.57), "nose": (0, 1.09, 1.43),
        "jaw_hinge": (0, 0.76, 1.49), "jaw_tip": (0, 1.06, 1.385), "lip_L": (-0.03, 1.02, 1.41),
        "ear_base_L": (-0.065, 0.72, 1.65), "ear_tip_L": (-0.17, 0.68, 1.72),
        "tail": [(0, -0.72, 1.12), (0, -0.78, 1.07), (0, -0.81, 1.00)],
        "scap_L": (-0.10, 0.34, 1.30), "shoulder_L": (-0.15, 0.53, 0.99), "elbow_L": (-0.14, 0.42, 0.78),
        "wrist_L": (-0.12, 0.45, 0.42), "fpaw_L": (-0.115, 0.46, 0.13), "ftoe_L": (-0.115, 0.54, 0.0),
        "hip_L": (-0.12, -0.50, 1.06), "knee_L": (-0.14, -0.33, 0.76), "hock_L": (-0.12, -0.62, 0.52),
        "hpaw_L": (-0.115, -0.58, 0.13), "htoe_L": (-0.115, -0.50, 0.0),
    })
    ST = [
        (-0.82, 1.10, 1.03, 0.05), (-0.785, 1.17, 0.95, 0.11), (-0.72, 1.21, 0.905, 0.15), (-0.60, 1.235, 0.885, 0.17),
        (-0.44, 1.24, 0.87, 0.172), (-0.27, 1.235, 0.85, 0.168), (-0.10, 1.235, 0.80, 0.176), (0.08, 1.245, 0.755, 0.186),
        (0.24, 1.262, 0.725, 0.186), (0.36, 1.275, 0.73, 0.17), (0.46, 1.29, 0.80, 0.15), (0.53, 1.34, 0.91, 0.125),
        (0.60, 1.43, 1.08, 0.105), (0.66, 1.54, 1.25, 0.09), (0.71, 1.64, 1.39, 0.078), (0.77, 1.675, 1.45, 0.074),
        (0.84, 1.655, 1.465, 0.07), (0.92, 1.60, 1.44, 0.056), (1.0, 1.54, 1.41, 0.046), (1.06, 1.49, 1.39, 0.04),
        (1.10, 1.455, 1.385, 0.032), (1.122, 1.425, 1.39, 0.02),
    ]
    F = ([0.05, 0.04, 0.024, 0.021], [0.068, 0.05, 0.03, 0.025])
    H = ([0.058, 0.044, 0.021, 0.021], [0.1, 0.06, 0.034, 0.025])

    def body(mb, J):
        mb.profile(ST, stiff=3.0)
        for s, lat in (("_L", -1), ("_R", 1)):
            sc, sh, el = J["scap" + s], J["shoulder" + s], J["elbow" + s]
            hp, kn, hk = J["hip" + s], J["knee" + s], J["hock" + s]
            mb.ellip(sc.lerp(sh, 0.5) + V((lat * -0.02, 0, 0)), (0.045, 0.17, 0.09), dir_y=sh - sc, side=(1, 0, 0), stiff=1.4)
            mb.ellip(sh.lerp(el, 0.45) + V((lat * -0.006, -0.03, 0.02)), (0.05, 0.1, 0.07), dir_y=el - sh, side=(1, 0, 0), stiff=1.6)
            mb.ball(el + V((0, -0.02, 0.012)), 0.03, stiff=2.6)
            mb.ellip(el.lerp(J["wrist" + s], 0.25), (0.042, 0.1, 0.05), dir_y=J["wrist" + s] - el, side=(1, 0, 0), stiff=2.0)
            mb.ellip(hp.lerp(kn, 0.42), (0.065, 0.2, 0.12), dir_y=kn - hp, side=(1, 0, 0), stiff=1.4)
            mb.ellip(V((hp.x, -0.66, 0.93)), (0.05, 0.16, 0.07), dir_y=(0, 0.4, -1), side=(1, 0, 0), stiff=1.6)
            mb.ball(kn + V((0, 0.015, 0)), 0.04, stiff=2.6)
            mb.ellip(kn.lerp(hk, 0.3) + V((0, -0.03, 0)), (0.035, 0.1, 0.05), dir_y=hk - kn, side=(1, 0, 0), stiff=2.0)
            mb.loft([kn.lerp(hk, 0.4) + V((0, -0.05, 0)), hk + V((0, -0.03, 0.015))], [0.013, 0.011], [0.024, 0.014], stiff=3.4)
            mb.ball(hk + V((0, -0.018, 0.008)), 0.022, stiff=3.4)
            mb.ball(J["wrist" + s] + V((0, -0.005, 0)), 0.027, stiff=3.4)
            leg_lofts(mb, J, s, F, H)
            # pęciny: od pęciny (fetlock) do koronki racicy
            for fp, tt in (("fpaw", "ftoe"), ("hpaw", "htoe")):
                a, b = J[fp + s], J[tt + s]
                mb.loft([a, a.lerp(b, 0.6)], [0.021, 0.019], [0.025, 0.022], stiff=3.4)
            mb.ellip((lat * 0.055, 0.80, 1.56), (0.03, 0.07, 0.05), stiff=2.2)        # policzki
            mb.ball((lat * 0.05, 0.84, 1.62), 0.025, stiff=2.6)                         # łuki oczodołów
            mb.ellip((lat * 0.03, 1.02, 1.425), (0.022, 0.06, 0.028), stiff=2.6)
        # grzywa szyi (zimowa/rujowa): luźne futro pod szyją
        mb.ellip((0, 0.60, 1.20), (0.09, 0.14, 0.1), dir_y=(0, 0.5, 1), stiff=1.6)
        mb.ellip((0, 1.105, 1.41), (0.03, 0.022, 0.026), stiff=3.0)  # nos
        mb.loft(J["tail"], [0.04, 0.032, 0.02], [0.03, 0.025, 0.016], stiff=2.8)

    def jaw(mb, J):
        mb.loft([(0, 0.78, 1.47), (0, 0.94, 1.41), (0, 1.06, 1.388)], [0.045, 0.03, 0.022], [0.028, 0.02, 0.016], stiff=3.0, side=(1, 0, 0))

    return dict(
        id="deer", J=J, body=body, jaw=jaw, res=0.007, extras=antlers,
        withers=1.25, length=1.95, tail_len=0.15, tris_body=10000, tris_jaw=500,
        eyes=dict(center=(0.062, 0.86, 1.585), dir=(0.78, 0.6, 0.12), r=0.0165, squash=(1.0, 0.82)),
        ears=dict(height=0.18, width=0.10, depth=0.035, cup=0.7, front=(0.55, 0.8, 0.15), up=(0.75, -0.2, 0.62), embed=0.12),
        teeth=None, hooves=dict(front=(0.08, 0.055, 0.034, 0.006), hind=(0.075, 0.052, 0.032, 0.006)),
        fur_len=deer_fur,
        mouth=dict(zm=1.395, y0=0.85, y1=1.06, hw=0.04), nose_c=(0, 1.11, 1.415), nose_r=0.034,
        breath_r=(0.2, 0.36, 0.26), lip_r=0.04,
        attack_point=lambda J, sp: (V((0, J["neck2"].y + 0.30, J["neck2"].z + 0.52)), "head"),
        anim=dict(
            idle_neck=0.0, idle_head=0.0, ears_rest=0.0, tail_rest=0.0, tail_idle_wave=0.12,
            gaits=dict(
                walk=dict(name="stepa", frames=20, speed=2.2, duty=0.62, phases=dict(HL=0.0, FL=0.25, HR=0.5, FR=0.75),
                          lift_f=0.11, lift_h=0.09, flex_f=75, flex_h=40, bob=0.008, pitch=0.02, roll=0.025, yaw=0.02, sway=0.008,
                          nod=0.07, nod_phase=0.1, neck=0.0, head=0.0, tail_pitch=0.0, tail_wave=0.15, scap=12, narrow=0.85, crouch=0.025),
                run=dict(name="galop", frames=15, speed=6.8, duty=0.28, phases=dict(HL=0.0, HR=0.12, FL=0.42, FR=0.53),
                         lift_f=0.3, lift_h=0.22, flex_f=120, flex_h=55, bob=0.06, pitch=0.12, flex=0.12, neck=-0.15, head=0.15,
                         tail_pitch=0.6, tail_bob=0.1, ears_back=0.3, scap=22, narrow=0.9, crouch=0.06, meta_in=12, meta_out=30, toe_roll=40),
            ),
            lying="fold", lie_neck=0.15, lie_head=-0.05, lie_tail_yaw=0.0, lie_frames=60, stand_frames=48,
            graze="grass", graze_max_neck=1.6, attack="antler", attack_frames=20, hit_frac=0.4,
            alert_neck=0.2, alert_head=-0.05, alert_tail=0.9, death_frames=48, extras=(),
        ),
    )


def deer_fur(P, N, J):
    y, z = P[:, 1], P[:, 2]
    L = np.full(len(P), 0.004)
    L = np.maximum(L, 0.04 * smoothstep(0.17, 0.08, seg_dist(P, (0, 0.52, 1.0), (0, 0.70, 1.38))) * smoothstep(0.1, -0.4, N[:, 2] + 0.2))
    L = np.maximum(L, 0.018 * smoothstep(0.17, 0.08, seg_dist(P, (0, 0.50, 1.30), (0, 0.70, 1.62))))
    L *= 0.2 + 0.8 * smoothstep(0.88, 0.80, y)
    L = np.where(z < 0.7, L * 0.5, L)
    L = np.where(z < 0.1, 0.0, L)
    return L


# ================================================================== KOZA GÓRSKA (KOZIOŁ)

def goat():
    J = mirror_joints({
        "pelvis": (0, -0.22, 0.72), "pelvis_end": (0, -0.47, 0.71),
        "sp1": (0, -0.10, 0.725), "sp2": (0, 0.02, 0.73), "sp3": (0, 0.14, 0.735), "chest": (0, 0.26, 0.74),
        "neck1": (0, 0.37, 0.84), "neck2": (0, 0.44, 0.96), "nose": (0, 0.69, 0.845),
        "jaw_hinge": (0, 0.49, 0.90), "jaw_tip": (0, 0.675, 0.80), "lip_L": (-0.02, 0.645, 0.822),
        "ear_base_L": (-0.045, 0.465, 1.0), "ear_tip_L": (-0.13, 0.43, 1.0),
        "tail": [(0, -0.48, 0.715), (0, -0.525, 0.74), (0, -0.555, 0.765)],
        "scap_L": (-0.065, 0.18, 0.80), "shoulder_L": (-0.10, 0.32, 0.565), "elbow_L": (-0.095, 0.24, 0.43),
        "wrist_L": (-0.085, 0.27, 0.24), "fpaw_L": (-0.085, 0.28, 0.08), "ftoe_L": (-0.085, 0.33, 0.0),
        "hip_L": (-0.085, -0.36, 0.66), "knee_L": (-0.095, -0.24, 0.45), "hock_L": (-0.085, -0.42, 0.30),
        "hpaw_L": (-0.085, -0.39, 0.08), "htoe_L": (-0.085, -0.34, 0.0),
    })
    ST = [
        (-0.53, 0.71, 0.645, 0.04), (-0.505, 0.75, 0.585, 0.08), (-0.455, 0.775, 0.535, 0.11), (-0.35, 0.79, 0.50, 0.125),
        (-0.22, 0.79, 0.47, 0.13), (-0.08, 0.792, 0.44, 0.142), (0.06, 0.798, 0.43, 0.147), (0.18, 0.812, 0.432, 0.14),
        (0.26, 0.822, 0.455, 0.125), (0.33, 0.834, 0.525, 0.10), (0.38, 0.875, 0.625, 0.085), (0.42, 0.94, 0.72, 0.076),
        (0.46, 1.008, 0.815, 0.07), (0.50, 1.028, 0.845, 0.068), (0.55, 1.01, 0.838, 0.06), (0.60, 0.962, 0.822, 0.048),
        (0.645, 0.912, 0.812, 0.038), (0.685, 0.872, 0.81, 0.03), (0.708, 0.85, 0.815, 0.018),
    ]
    F = ([0.034, 0.03, 0.02, 0.019], [0.046, 0.04, 0.025, 0.022])
    H = ([0.04, 0.033, 0.019, 0.019], [0.068, 0.048, 0.028, 0.022])

    def body(mb, J):
        mb.profile(ST, stiff=3.0)
        for s, lat in (("_L", -1), ("_R", 1)):
            sc, sh, el = J["scap" + s], J["shoulder" + s], J["elbow" + s]
            hp, kn, hk = J["hip" + s], J["knee" + s], J["hock" + s]
            mb.ellip(sc.lerp(sh, 0.5) + V((lat * -0.015, 0, 0)), (0.035, 0.11, 0.065), dir_y=sh - sc, side=(1, 0, 0), stiff=1.4)
            mb.ellip(sh.lerp(el, 0.45) + V((lat * -0.004, -0.022, 0.012)), (0.036, 0.07, 0.05), dir_y=el - sh, side=(1, 0, 0), stiff=1.6)
            mb.ball(el + V((0, -0.014, 0.01)), 0.02, stiff=2.6)
            mb.ellip(el.lerp(J["wrist" + s], 0.25), (0.03, 0.07, 0.036), dir_y=J["wrist" + s] - el, side=(1, 0, 0), stiff=2.0)
            mb.ellip(hp.lerp(kn, 0.42), (0.05, 0.14, 0.09), dir_y=kn - hp, side=(1, 0, 0), stiff=1.4)
            mb.ellip(V((hp.x, -0.47, 0.57)), (0.038, 0.11, 0.05), dir_y=(0, 0.4, -1), side=(1, 0, 0), stiff=1.6)
            mb.ball(kn + V((0, 0.01, 0)), 0.028, stiff=2.6)
            mb.ellip(kn.lerp(hk, 0.3) + V((0, -0.02, 0)), (0.025, 0.065, 0.035), dir_y=hk - kn, side=(1, 0, 0), stiff=2.0)
            mb.ball(hk + V((0, -0.012, 0.006)), 0.017, stiff=3.4)
            mb.ball(J["wrist" + s] + V((0, -0.004, 0)), 0.022, stiff=3.4)
            leg_lofts(mb, J, s, F, H)
            for fp, tt in (("fpaw", "ftoe"), ("hpaw", "htoe")):
                a, b = J[fp + s], J[tt + s]
                mb.loft([a, a.lerp(b, 0.6)], [0.019, 0.018], [0.022, 0.02], stiff=3.4)
            mb.ellip((lat * 0.045, 0.53, 0.90), (0.026, 0.05, 0.04), stiff=2.2)
            mb.ball((lat * 0.04, 0.565, 0.97), 0.02, stiff=2.6)
            mb.ellip((lat * 0.022, 0.65, 0.83), (0.017, 0.045, 0.022), stiff=2.6)
        mb.ellip((0, 0.08, 0.80), (0.06, 0.3, 0.03), stiff=1.8)  # grzbietowa grzywka
        mb.ellip((0, 0.705, 0.838), (0.02, 0.016, 0.018), stiff=3.0)
        mb.loft(J["tail"], [0.025, 0.022, 0.014], [0.02, 0.018, 0.012], stiff=2.8)

    def jaw(mb, J):
        mb.loft([(0, 0.50, 0.885), (0, 0.60, 0.815), (0, 0.675, 0.805)], [0.036, 0.024, 0.017], [0.022, 0.016, 0.012], stiff=3.0, side=(1, 0, 0))

    def extras(spec, surf, parts):
        goat_horns(spec, surf, parts)
        goat_beard(spec, surf, parts)

    return dict(
        id="goat", J=J, body=body, jaw=jaw, res=0.005, extras=extras,
        withers=0.80, length=1.25, tail_len=0.12, tris_body=9000, tris_jaw=450,
        eyes=dict(center=(0.048, 0.56, 0.97), dir=(0.78, 0.6, 0.15), r=0.0135, squash=(1.0, 0.85)),
        ears=dict(height=0.11, width=0.052, depth=0.02, cup=0.65, front=(0.1, 0.9, -0.4), up=(1.0, -0.35, -0.05), embed=0.12),
        teeth=None, hooves=dict(front=(0.052, 0.036, 0.024, 0.005), hind=(0.05, 0.035, 0.023, 0.005)),
        fur_len=goat_fur,
        mouth=dict(zm=0.815, y0=0.53, y1=0.675, hw=0.03), nose_c=(0, 0.707, 0.838), nose_r=0.02,
        breath_r=(0.16, 0.25, 0.2), lip_r=0.03,
        attack_point=lambda J, sp: (V((0, J["neck2"].y + 0.08, J["neck2"].z + 0.10)), "head"),
        anim=dict(
            idle_neck=0.0, idle_head=0.0, ears_rest=0.0, tail_rest=0.0, tail_idle_wave=0.25,
            gaits=dict(
                walk=dict(name="stepa", frames=16, speed=1.7, duty=0.6, phases=dict(HL=0.0, FL=0.25, HR=0.5, FR=0.75),
                          lift_f=0.07, lift_h=0.06, flex_f=70, flex_h=35, bob=0.006, pitch=0.02, roll=0.025, yaw=0.02, sway=0.006,
                          nod=0.05, nod_phase=0.1, neck=0.0, head=0.0, tail_pitch=0.0, tail_wave=0.3, scap=14, narrow=0.85, crouch=0.025),
                run=dict(name="galop", frames=12, speed=5.8, duty=0.29, phases=dict(HL=0.0, HR=0.1, FL=0.43, FR=0.53),
                         lift_f=0.18, lift_h=0.14, flex_f=115, flex_h=55, bob=0.05, pitch=0.12, flex=0.14, neck=-0.1, head=0.1,
                         tail_pitch=0.4, tail_bob=0.1, ears_back=0.3, scap=22, narrow=0.9, crouch=0.06, meta_in=12, meta_out=30, toe_roll=40),
            ),
            lying="fold", lie_neck=0.12, lie_head=0.0, lie_tail_yaw=0.0,
            graze="grass", graze_max_neck=1.5, attack="butt", attack_frames=20, hit_frac=0.4, alert_neck=0.15, alert_tail=0.5,
            extras=(),
        ),
    )


def goat_fur(P, N, J):
    y, z = P[:, 1], P[:, 2]
    L = np.full(len(P), 0.007)
    L = np.maximum(L, 0.014 * smoothstep(0.06, 0.02, np.abs(P[:, 0])) * smoothstep(0.7, 0.78, z) * smoothstep(-0.45, -0.3, y) * smoothstep(0.45, 0.3, y))
    L = np.maximum(L, 0.012 * smoothstep(0.48, 0.42, z) * smoothstep(-0.25, -0.1, y) * smoothstep(0.3, 0.15, y))
    L = np.maximum(L, 0.012 * sph(P, (0, 0.40, 0.70), 0.12))
    L *= 0.2 + 0.8 * smoothstep(0.6, 0.54, y)
    L = np.where(z < 0.4, L * 0.45, L)
    L = np.where(z < 0.06, 0.0, L)
    return L


SPECIES = {"black_wolf": wolf, "deer": deer, "lynx": lynx, "bear": bear, "goat": goat}
