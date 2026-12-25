# Malowanie proceduralne sierści per gatunek (numpy, liczone w punktach powierzchni teksela).
# Każda funkcja paint_<gatunek>(D, spec) zwraca (albedo liniowe (M,3), szorstkość (M,), funkcja wysokości h(P, D),
# siła normalnych). D: P, N, F (kierunek włosa), part (kod części), aux (współrzędne pomocnicze).
import numpy as np

import wl_common as C
from wl_common import smoothstep
from wl_tex import PART_ANTLER, PART_BEARD, PART_CLAW, PART_EAR, PART_EYE, PART_FUR, PART_HOOF, PART_HORN, PART_JAW, PART_TEETH, PART_TUFT, strands
from wl_species import poly_dist, seg_dist, sph


def col(c):
    return np.asarray(c, dtype=np.float64)[None, :]


def mix(a, b, t):
    t = np.clip(t, 0.0, 1.0)[:, None]
    return a * (1.0 - t) + b * t


def srgb2lin(c):
    c = np.asarray(c, dtype=np.float64)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def L(*c):
    """Kolor podany w sRGB (0..1) -> liniowy wiersz."""
    return col(srgb2lin(c))


class Fur:
    """Wspólne pola szumu sierści dla danego zestawu tekseli."""

    def __init__(self, D, fine=(520.0, 30.0), lock=(150.0, 15.0), clump=(38.0, 9.0), seed=0):
        P, F = D["P"], D["F"]
        self.fine = strands(P, F, fine[0], fine[1], seed + 1)
        self.lock = strands(P, F, lock[0], lock[1], seed + 2)
        al = (P * F).sum(1)
        proj = P - al[:, None] * F
        q = proj * clump[0] + F * (al * clump[1])[:, None]
        self.clump = C.fbm3(q, 3, seed + 3)
        self.big = C.fbm3(P * 6.0, 3, seed + 4)
        self.params = (fine, lock, clump, seed)


def fur_height(P, D, fine=(520.0, 30.0), lock=(150.0, 15.0), clump=(38.0, 9.0), seed=0, amp=(0.00011, 0.00028, 0.0007), amp_map=None):
    F = D["F"]
    h = amp[0] * strands(P, F, fine[0], fine[1], seed + 1)
    h += amp[1] * strands(P, F, lock[0], lock[1], seed + 2)
    al = (P * F).sum(1)
    proj = P - al[:, None] * F
    q = proj * clump[0] + F * (al * clump[1])[:, None]
    h += amp[2] * C.fbm3(q, 3, seed + 3)
    if amp_map is not None:
        h *= amp_map
    return h


def eye_color(aux, iris, iris_dark, pupil_fn, iris_size=0.62):
    """Oko: tęczówka z promienistym wzorem, źrenica (pupil_fn(lx, ly) -> maska), ciemny rąbek."""
    lx, ly, lz = aux[:, 0], aux[:, 1], aux[:, 2]
    ang = np.arccos(np.clip(lz, -1, 1))
    iris_m = smoothstep(iris_size + 0.06, iris_size - 0.04, ang)
    rad = np.arctan2(ly, lx)
    streak = 0.5 + 0.5 * np.sin(rad * 37.0 + np.sin(rad * 11.0) * 2.0)
    ring = smoothstep(iris_size * 0.55, iris_size, ang)
    c = mix(iris, iris_dark, 0.35 * streak + 0.55 * ring)
    c = mix(L(0.06, 0.045, 0.035), c, iris_m)
    c = mix(c, L(0.0, 0.0, 0.0), pupil_fn(lx, ly, lz))
    return c


def round_pupil(r):
    return lambda lx, ly, lz: smoothstep(r + 0.04, r - 0.02, np.arccos(np.clip(lz, -1, 1)))


def slit_pupil(w, h):
    return lambda lx, ly, lz: smoothstep(1.0, 0.85, np.sqrt((lx / w) ** 2 + (ly / h) ** 2)) * (lz > 0.3)


def common_parts(D, alb, rough, spec, eye_iris, eye_dark, pupil, teeth=(0.72, 0.68, 0.58), claw=(0.06, 0.055, 0.05),
                 hoof=(0.07, 0.06, 0.05), iris_size=0.62):
    part, aux = D["part"], D["aux"]
    m = part == PART_EYE
    if m.any():
        alb[m] = eye_color(aux[m], eye_iris, eye_dark, pupil, iris_size)
        rough[m] = 0.06
    m = part == PART_TEETH
    if m.any():
        t = smoothstep(-0.02, 0.02, D["P"][m, 2] - spec["teeth"]["zm"])
        alb[m] = L(*teeth) * (0.85 + 0.15 * C.fbm3(D["P"][m] * 300.0, 2, 9)[:, None])
        rough[m] = 0.32
    m = part == PART_CLAW
    if m.any():
        alb[m] = L(*claw) * (0.8 + 0.25 * C.fbm3(D["P"][m] * 200.0, 2, 8)[:, None])
        rough[m] = 0.42
    m = part == PART_HOOF
    if m.any():
        lines = 0.5 + 0.5 * np.sin(D["P"][m, 2] * 900.0 + C.fbm3(D["P"][m] * 80.0, 2, 3) * 3.0)
        alb[m] = L(*hoof) * (0.8 + 0.3 * lines[:, None])
        rough[m] = 0.45 + 0.1 * lines
    return alb, rough


def mouth_masks(P, N, part, spec):
    """Wnętrze pyska (podniebienie i górna strona żuchwy), wargi (pas przy szparze ust), nos."""
    M = spec["mouth"]
    y, z, x = P[:, 1], P[:, 2], P[:, 0]
    iny = smoothstep(M["y0"], M["y0"] + 0.02, y) * smoothstep(M["y1"] + 0.004, M["y1"] - 0.006, y)
    inner_body = (part == PART_FUR) & (N[:, 2] < -0.25) & (z < M["zm"] + 0.012) & (np.abs(x) < M["hw"])
    inner_jaw = (part == PART_JAW) & (N[:, 2] > 0.2) & (z > M["zm"] - 0.008)
    inner = (inner_body | inner_jaw) * iny
    lip = smoothstep(0.012, 0.004, np.abs(z - M["zm"])) * smoothstep(M["y0"] - 0.01, M["y0"] + 0.03, y) * ((part == PART_FUR) | (part == PART_JAW))
    nose = sph(P, spec["nose_c"], spec["nose_r"], inner=0.75) * (part == PART_FUR)
    return inner, lip, nose


def dorsal_mask(P, N, spec, lo=None, hi=None):
    """0 na brzuchu .. 1 na grzbiecie (z wysokości względnej i normalnej)."""
    z = P[:, 2]
    w = spec["withers"]
    lo = lo if lo is not None else w * 0.55
    hi = hi if hi is not None else w * 0.92
    return np.clip(0.55 * smoothstep(lo, hi, z) + 0.45 * smoothstep(-0.3, 0.8, N[:, 2]), 0, 1)


# ================================================================== CZARNY WILK

def paint_wolf(D, spec):
    P, N, F, part, aux = D["P"], D["N"], D["F"], D["part"], D["aux"]
    x, y, z = P[:, 0], P[:, 1], P[:, 2]
    fu = Fur(D, seed=10)
    furm = np.isin(part, (PART_FUR, PART_JAW, PART_EAR, PART_TUFT))
    dors = dorsal_mask(P, N, spec)
    # podszerstek grafitowy prześwitujący między pasmami włosa okrywowego
    under = smoothstep(0.15, -0.55, fu.lock + 0.35 * fu.clump)
    base = mix(L(0.075, 0.075, 0.08), L(0.035, 0.035, 0.04), smoothstep(-0.2, 0.6, fu.fine))
    alb = mix(base, L(0.20, 0.20, 0.215), under * (0.45 + 0.35 * (1 - dors)))
    # szpakowate końce włosa na karku, łopatkach i grzbiecie
    griz = dors * smoothstep(0.25, 0.9, 0.6 * fu.fine + 0.6 * fu.clump) * (0.35 + 0.65 * sph(P, (0, 0.40, 0.80), 0.32))
    alb = mix(alb, L(0.27, 0.235, 0.20), griz * 0.55)
    # jaśniejszy grafit: brzuch, wnętrze ud, gardło i policzki
    belly = smoothstep(0.1, -0.6, N[:, 2]) * smoothstep(0.62, 0.42, z)
    throat = sph(P, (0, 0.50, 0.68), 0.12) + sph(P, (0.06, 0.59, 0.79), 0.05, mirror=True) * 0.7
    alb = mix(alb, L(0.17, 0.17, 0.18) * (0.8 + 0.4 * fu.fine[:, None]), np.clip(belly * 0.7 + throat * 0.55, 0, 1))
    # kufa: krótki, przyprószony siwizną włos; ciemniejszy grzbiet nosa
    muz = smoothstep(0.66, 0.70, y) * furm
    alb = mix(alb, L(0.13, 0.125, 0.125) * (0.75 + 0.5 * smoothstep(-0.4, 0.8, fu.fine)[:, None]), muz * (0.6 - 0.4 * smoothstep(0.3, 0.9, N[:, 2])))
    # obwódka oka
    for sd in ("_L", "_R"):
        ec = np.array(spec["eye_pos"][sd])
        d = np.linalg.norm(P - ec, axis=1)
        r = spec["eyes"]["r"]
        alb = mix(alb, L(0.02, 0.02, 0.022), smoothstep(r * 2.1, r * 1.2, d) * furm)
    # ogon: ciemniejszy koniec
    tip = smoothstep(0.08, 0.03, np.linalg.norm(P - np.array(spec["J"]["tail"][-1]), axis=1))
    alb = mix(alb, L(0.03, 0.03, 0.03), tip)
    # wnętrze ucha: jaśniejsze, długie włosy
    ear_in = (part == PART_EAR) & (aux[:, 0] > 0.5)
    alb[ear_in] = mix(L(0.07, 0.065, 0.065).repeat(ear_in.sum(), 0), L(0.30, 0.29, 0.28), smoothstep(0.0, 0.9, fu.lock[ear_in]) * 0.6)
    inner, lip, nose = mouth_masks(P, N, part, spec)
    alb = mix(alb, L(0.018, 0.016, 0.016), lip)
    alb = mix(alb, L(0.36, 0.12, 0.13), inner)
    alb = mix(alb, L(0.025, 0.023, 0.024), nose)
    alb *= (0.92 + 0.12 * fu.big)[:, None]
    rough = np.full(len(P), 0.86) - 0.06 * dors * smoothstep(0.0, 0.8, fu.fine) + 0.04 * fu.clump
    rough = np.where(inner > 0.5, 0.42, rough)
    rough = rough * (1 - nose) + 0.34 * nose
    rough = rough * (1 - lip) + 0.55 * lip
    alb, rough = common_parts(D, alb, rough, spec, L(0.78, 0.50, 0.12), L(0.45, 0.24, 0.04), round_pupil(0.22), claw=(0.07, 0.065, 0.06))

    nose_c = np.array(spec["nose_c"])

    def height(Pq, Dq):
        h = fur_height(Pq, Dq, seed=10, amp_map=np.where(np.isin(Dq["part"], (PART_FUR, PART_JAW, PART_EAR, PART_TUFT)), 1.0, 0.0))
        nz = sph(Pq, nose_c, spec["nose_r"], inner=0.75) * (Dq["part"] == PART_FUR)
        f1, f2, _ = C.worley3(Pq * 900.0, 4)
        h = h * (1 - nz) + nz * (f2 - f1) * 0.00025
        return h

    return alb, np.clip(rough, 0.03, 1.0), height, 1.0


def _eye_ring(P, alb, spec, furm, color, k1=2.2, k2=1.2):
    for sd in ("_L", "_R"):
        ec = np.array(spec["eye_pos"][sd])
        d = np.linalg.norm(P - ec, axis=1)
        r = spec["eyes"]["r"]
        alb = mix(alb, color, smoothstep(r * k1, r * k2, d) * furm)
    return alb


def _fur_height_fn(spec, seed, amp=(0.00011, 0.00028, 0.0007), fine=(520.0, 30.0), lock=(150.0, 15.0), extra=None):
    nose_c = np.array(spec["nose_c"])

    def height(Pq, Dq):
        part = Dq["part"]
        furm = np.isin(part, (PART_FUR, PART_JAW, PART_EAR, PART_TUFT, PART_BEARD))
        h = fur_height(Pq, Dq, fine=fine, lock=lock, seed=seed, amp=amp, amp_map=np.where(furm, 1.0, 0.0))
        nz = sph(Pq, nose_c, spec["nose_r"], inner=0.75) * (part == PART_FUR)
        f1, f2, _ = C.worley3(Pq * 900.0, 4)
        h = h * (1 - nz) + nz * (f2 - f1) * 0.00025
        if extra is not None:
            h = h + extra(Pq, Dq)
        return h
    return height


def _mouth_nose(alb, rough, P, N, part, spec, lip_col, inner_col, nose_col, nose_rough=0.3):
    inner, lip, nose = mouth_masks(P, N, part, spec)
    alb = mix(alb, lip_col, lip)
    alb = mix(alb, inner_col, inner)
    alb = mix(alb, nose_col, nose)
    rough = np.where(inner > 0.5, 0.42, rough)
    rough = rough * (1 - nose) + nose_rough * nose
    rough = rough * (1 - lip) + 0.55 * lip
    return alb, rough


# ================================================================== RYŚ

def paint_lynx(D, spec):
    P, N, F, part, aux = D["P"], D["N"], D["F"], D["part"], D["aux"]
    x, y, z = P[:, 0], P[:, 1], P[:, 2]
    J = spec["J"]
    fu = Fur(D, seed=20)
    furm = np.isin(part, (PART_FUR, PART_JAW, PART_EAR, PART_TUFT))
    dors = dorsal_mask(P, N, spec)
    # płowo-szara sierść z rudawym nalotem na grzbiecie, siwe końce włosa
    base = mix(L(0.60, 0.54, 0.46), L(0.55, 0.43, 0.31), dors * 0.8)
    base = mix(base, L(0.74, 0.70, 0.64), smoothstep(0.3, 0.9, fu.fine) * 0.4)
    alb = base * (0.86 + 0.2 * smoothstep(-0.6, 0.6, fu.lock)[:, None])
    # biały brzuch, podbródek, wnętrze nóg, gardło
    belly = smoothstep(0.05, -0.55, N[:, 2]) * smoothstep(0.50, 0.36, z)
    inner_leg = smoothstep(0.55, 0.9, -np.sign(x) * N[:, 0]) * smoothstep(0.40, 0.28, z) * (np.abs(x) < 0.11) * 0.7
    chin = sph(P, (0, 0.52, 0.53), 0.07) + sph(P, (0, 0.45, 0.50), 0.09) * 0.8
    white = np.clip(belly + inner_leg * 0.9 + chin, 0, 1)
    alb = mix(alb, L(0.86, 0.83, 0.77) * (0.92 + 0.1 * fu.fine[:, None]), white * smoothstep(0.4, -0.2, fu.lock * 0.3 - white * 0.6))
    # cętki: komórki Worleya w 3D, gęstsze i mniejsze na nogach, rzadkie na grzbiecie
    q = P * np.array([21.0, 17.0, 21.0])
    f1, f2, cid = C.worley3(q, 31)
    size = 0.2 + 0.1 * ((cid % 7) / 6.0)
    spot = smoothstep(size + 0.05, size - 0.08, f1 + 0.08 * fu.clump)
    legspot = smoothstep(0.38, 0.2, z)
    q2 = P * 36.0
    g1, _, cid2 = C.worley3(q2, 33)
    spot2 = smoothstep(0.24, 0.12, g1 + 0.06 * fu.clump) * legspot
    spot_mask = np.clip(spot * (1 - 0.65 * smoothstep(0.6, 0.66, z) * (np.abs(x) < 0.03)) + spot2, 0, 1)
    spot_mask *= furm * (1 - smoothstep(0.3, 0.75, white)) * smoothstep(0.50, 0.46, y)
    alb = mix(alb, L(0.27, 0.19, 0.13), spot_mask * 0.62)
    # twarz: ciemne kreski na policzkach i czole, biała obwódka oka i warg
    face = smoothstep(0.43, 0.47, y) * furm
    stripes = smoothstep(0.004, 0.0, np.abs(z - 0.575 + (y - 0.47) * 0.35 - 0.01 * np.sin(y * 80)) - 0.003) * smoothstep(0.035, 0.07, np.abs(x)) * smoothstep(0.52, 0.46, y)
    fore = smoothstep(0.004, 0.0, np.abs(np.abs(x) - 0.012 - (y - 0.5) * 0.1) - 0.002) * smoothstep(0.64, 0.665, z) * smoothstep(0.43, 0.47, y) * smoothstep(0.54, 0.5, y)
    alb = mix(alb, L(0.16, 0.11, 0.08), np.clip(stripes + fore, 0, 1) * face)
    alb = _eye_ring(P, alb, spec, furm, L(0.80, 0.77, 0.71), 1.6, 1.3)
    alb = _eye_ring(P, alb, spec, furm, L(0.07, 0.055, 0.045), 1.22, 1.04)
    muzzle = smoothstep(0.54, 0.565, y) * smoothstep(0.585, 0.55, z) * furm
    alb = mix(alb, L(0.86, 0.84, 0.78), muzzle * 0.8)
    # uszy: tył czarny z jasną plamką, wnętrze jasne; pędzelki czarne
    ear = part == PART_EAR
    back = ear & (aux[:, 0] < 0.5)
    spotm = smoothstep(0.25, 0.1, np.abs(aux[:, 1] - 0.55))
    alb[back] = mix(L(0.06, 0.05, 0.045).repeat(back.sum(), 0), L(0.62, 0.60, 0.56), spotm[back] * 0.8)
    front = ear & (aux[:, 0] > 0.5)
    alb[front] = mix(L(0.55, 0.45, 0.36).repeat(front.sum(), 0), L(0.88, 0.86, 0.82), smoothstep(-0.2, 0.7, fu.lock[front]))
    alb[part == PART_TUFT] = L(0.03, 0.028, 0.026)
    wh = (part == PART_TUFT) & (aux[:, 2] > 0.5)
    alb[wh] = L(0.92, 0.91, 0.88)
    # czarny koniec ogona
    tip = smoothstep(0.075, 0.03, np.linalg.norm(P - np.array(J["tail"][-1]), axis=1))
    alb = mix(alb, L(0.04, 0.035, 0.03), tip)
    rough = np.full(len(P), 0.84) + 0.05 * fu.clump
    alb, rough = _mouth_nose(alb, rough, P, N, part, spec, L(0.12, 0.08, 0.07), L(0.45, 0.2, 0.2), L(0.55, 0.33, 0.30), 0.38)
    alb *= (0.94 + 0.1 * fu.big)[:, None]
    alb, rough = common_parts(D, alb, rough, spec, L(0.80, 0.62, 0.20), L(0.55, 0.38, 0.08), round_pupil(0.2), claw=(0.55, 0.52, 0.48))
    return alb, np.clip(rough, 0.03, 1.0), _fur_height_fn(spec, 20), 1.0


# ================================================================== NIEDŹWIEDŹ

def paint_bear(D, spec):
    P, N, F, part, aux = D["P"], D["N"], D["F"], D["part"], D["aux"]
    x, y, z = P[:, 0], P[:, 1], P[:, 2]
    fu = Fur(D, fine=(380.0, 22.0), lock=(110.0, 11.0), clump=(26.0, 7.0), seed=30)
    furm = np.isin(part, (PART_FUR, PART_JAW, PART_EAR))
    dors = dorsal_mask(P, N, spec)
    base = mix(L(0.27, 0.17, 0.10), L(0.22, 0.135, 0.075), smoothstep(-0.3, 0.6, fu.lock))
    alb = base * (0.85 + 0.22 * smoothstep(-0.5, 0.8, fu.fine)[:, None])
    # siwe/płowe końce włosa na garbie, karku i grzbiecie (grizzly)
    griz = dors * smoothstep(0.2, 0.85, 0.6 * fu.fine + 0.5 * fu.clump) * (0.4 + 0.6 * sph(P, (0, 0.25, 1.05), 0.45))
    alb = mix(alb, L(0.48, 0.36, 0.24), griz * 0.6)
    # ciemne łapy (od łokcia/kolana w dół), ciemniejszy brzuch
    legs = smoothstep(0.55, 0.32, z)
    alb = mix(alb, L(0.09, 0.06, 0.045) * (0.85 + 0.25 * fu.fine[:, None]), legs * 0.9)
    belly = smoothstep(0.0, -0.6, N[:, 2]) * smoothstep(0.65, 0.5, z)
    alb = mix(alb, L(0.14, 0.09, 0.06), belly * 0.6)
    # jaśniejszy pysk, ciemne oczodoły
    muz = smoothstep(0.9, 0.97, y) * furm
    alb = mix(alb, L(0.40, 0.30, 0.21) * (0.85 + 0.25 * fu.fine[:, None]), muz * 0.8)
    alb = _eye_ring(P, alb, spec, furm, L(0.08, 0.055, 0.04), 2.6, 1.2)
    ear_in = (part == PART_EAR) & (aux[:, 0] > 0.5)
    alb[ear_in] = alb[ear_in] * 0.6
    rough = np.full(len(P), 0.86) + 0.05 * fu.clump - 0.05 * griz
    alb, rough = _mouth_nose(alb, rough, P, N, part, spec, L(0.04, 0.03, 0.03), L(0.30, 0.10, 0.10), L(0.03, 0.025, 0.025), 0.35)
    alb *= (0.92 + 0.12 * fu.big)[:, None]
    alb, rough = common_parts(D, alb, rough, spec, L(0.30, 0.17, 0.08), L(0.15, 0.08, 0.03), round_pupil(0.28), claw=(0.52, 0.47, 0.38))
    return alb, np.clip(rough, 0.03, 1.0), _fur_height_fn(spec, 30, amp=(0.00014, 0.00035, 0.001), fine=(380.0, 22.0), lock=(110.0, 11.0)), 1.0


# ================================================================== JELEŃ

def paint_deer(D, spec):
    P, N, F, part, aux = D["P"], D["N"], D["F"], D["part"], D["aux"]
    x, y, z = P[:, 0], P[:, 1], P[:, 2]
    J = spec["J"]
    fu = Fur(D, fine=(700.0, 40.0), lock=(200.0, 20.0), clump=(45.0, 10.0), seed=40)
    furm = np.isin(part, (PART_FUR, PART_JAW, PART_EAR))
    dors = dorsal_mask(P, N, spec, lo=0.85, hi=1.2)
    base = mix(L(0.52, 0.34, 0.21), L(0.44, 0.27, 0.15), dors)
    alb = base * (0.88 + 0.16 * smoothstep(-0.6, 0.6, fu.lock)[:, None])
    # szyja z ciemniejszą, szarobrązową grzywą
    neck = smoothstep(0.2, 0.1, seg_dist(P, (0, 0.50, 1.15), (0, 0.72, 1.55)))
    alb = mix(alb, L(0.26, 0.19, 0.13) * (0.85 + 0.25 * fu.fine[:, None]), neck * 0.85)
    # brzuch i wnętrze ud szarokremowe, nogi szarobrązowe
    belly = smoothstep(0.05, -0.6, N[:, 2]) * smoothstep(0.92, 0.78, z) * (y < 0.4)
    alb = mix(alb, L(0.50, 0.44, 0.37), belly * 0.7)
    legs = smoothstep(0.75, 0.55, z)
    alb = mix(alb, L(0.33, 0.25, 0.18) * (0.9 + 0.2 * fu.fine[:, None]), legs * 0.8)
    # lustro: jasna łata na zadzie wokół ogona, z ciemnym obramowaniem
    tb = np.array(J["tail"][0])
    rd = np.linalg.norm((P - tb - np.array([0, 0.02, -0.12])) / np.array([1.0, 0.7, 1.1]), axis=1)
    rump = smoothstep(0.21, 0.17, rd + 0.02 * fu.clump) * smoothstep(-0.62, -0.68, y)
    edge = smoothstep(0.24, 0.21, rd) * (1 - rump) * smoothstep(-0.6, -0.66, y)
    alb = mix(alb, L(0.82, 0.73, 0.56), rump)
    alb = mix(alb, L(0.24, 0.16, 0.10), edge * 0.6)
    # głowa: ciemniejsza kufa, jasna obwódka pyska, ciemny grzbiet nosa
    face = smoothstep(0.80, 0.86, y) * furm
    alb = mix(alb, L(0.36, 0.26, 0.18), face * 0.6)
    ring = smoothstep(0.03, 0.012, np.abs(z - spec["mouth"]["zm"] - 0.004)) * smoothstep(0.98, 1.06, y) * furm
    alb = mix(alb, L(0.72, 0.66, 0.58), ring * 0.8)
    alb = _eye_ring(P, alb, spec, furm, L(0.62, 0.55, 0.46), 1.9, 1.3)
    ear_in = (part == PART_EAR) & (aux[:, 0] > 0.5)
    alb[ear_in] = mix(L(0.55, 0.45, 0.38).repeat(ear_in.sum(), 0), L(0.82, 0.78, 0.72), smoothstep(-0.3, 0.6, fu.lock[ear_in]))
    rough = np.full(len(P), 0.82) + 0.05 * fu.clump
    alb, rough = _mouth_nose(alb, rough, P, N, part, spec, L(0.10, 0.08, 0.07), L(0.35, 0.16, 0.16), L(0.06, 0.05, 0.05), 0.28)
    # poroże: ciemnobrązowa, chropowata tyka, jasne wypolerowane końce odnóg
    m = part == PART_ANTLER
    if m.any():
        t = aux[m, 0]
        rr = C.fbm3(P[m] * np.array([90.0, 90.0, 30.0]), 3, 41)
        a = mix(L(0.24, 0.18, 0.12).repeat(m.sum(), 0), L(0.40, 0.32, 0.22), smoothstep(-0.3, 0.6, rr))
        a = mix(a, L(0.86, 0.80, 0.68), smoothstep(0.72, 0.95, t))
        alb[m] = a
        rough[m] = 0.78 - 0.35 * smoothstep(0.75, 0.95, t)
    alb *= (0.93 + 0.1 * fu.big)[:, None]
    alb, rough = common_parts(D, alb, rough, spec, L(0.16, 0.09, 0.05), L(0.06, 0.035, 0.02), slit_pupil(0.55, 0.32), hoof=(0.09, 0.075, 0.06), iris_size=0.9)

    def antler_h(Pq, Dq):
        m = Dq["part"] == PART_ANTLER
        h = np.zeros(len(Pq))
        if m.any():
            g = C.fbm3(Pq[m] * np.array([140.0, 140.0, 40.0]), 3, 42)
            h[m] = 0.0007 * g * (1 - smoothstep(0.75, 0.95, Dq["aux"][m, 0]))
        return h
    return alb, np.clip(rough, 0.03, 1.0), _fur_height_fn(spec, 40, amp=(0.00007, 0.00018, 0.0004), fine=(700.0, 40.0), lock=(200.0, 20.0), extra=antler_h), 1.0


# ================================================================== KOZA GÓRSKA

def paint_goat(D, spec):
    P, N, F, part, aux = D["P"], D["N"], D["F"], D["part"], D["aux"]
    x, y, z = P[:, 0], P[:, 1], P[:, 2]
    fu = Fur(D, fine=(450.0, 24.0), lock=(130.0, 12.0), clump=(32.0, 8.0), seed=50)
    furm = np.isin(part, (PART_FUR, PART_JAW, PART_EAR, PART_BEARD))
    dors = dorsal_mask(P, N, spec)
    base = mix(L(0.60, 0.53, 0.44), L(0.52, 0.44, 0.35), dors)
    alb = base * (0.86 + 0.2 * smoothstep(-0.6, 0.6, fu.lock)[:, None])
    # ciemna pręga grzbietowa, pręga barkowa i dolna linia boku (bezoar), ciemny przód nóg
    dstripe = smoothstep(0.03, 0.012, np.abs(x) + 0.006 * fu.clump) * smoothstep(0.7, 0.76, z) * smoothstep(-0.5, -0.4, y) * smoothstep(0.42, 0.34, y)
    shoulder = smoothstep(0.035, 0.015, np.abs(y - 0.30 + (z - 0.6) * 0.45)) * smoothstep(0.45, 0.55, z) * smoothstep(0.8, 0.7, z)
    flank = smoothstep(0.03, 0.01, np.abs(z - 0.50 - 0.05 * np.sin(y * 3))) * smoothstep(-0.3, -0.15, y) * smoothstep(0.3, 0.2, y) * (N[:, 2] < 0.2)
    legfront = smoothstep(0.45, 0.3, z) * smoothstep(0.2, 0.7, N[:, 1] * np.sign(y + 1e-6) * 0 + N[:, 1] + 0.3)
    dark = np.clip(dstripe + shoulder * 0.9 + flank * 0.8 + legfront * 0.8, 0, 1)
    alb = mix(alb, L(0.13, 0.10, 0.08) * (0.85 + 0.25 * fu.fine[:, None]), dark)
    belly = smoothstep(0.05, -0.6, N[:, 2]) * smoothstep(0.52, 0.42, z)
    alb = mix(alb, L(0.82, 0.78, 0.70), belly * 0.8)
    # twarz: ciemny pas na nosie, jaśniejsze policzki
    blaze = smoothstep(0.025, 0.01, np.abs(x)) * smoothstep(0.55, 0.6, y) * smoothstep(-0.2, 0.5, N[:, 2]) * furm
    alb = mix(alb, L(0.12, 0.10, 0.09), blaze * 0.8)
    alb = _eye_ring(P, alb, spec, furm, L(0.72, 0.68, 0.60), 1.9, 1.25)
    alb[part == PART_BEARD] = L(0.10, 0.085, 0.075) * (0.85 + 0.3 * fu.fine[part == PART_BEARD][:, None])
    ear_in = (part == PART_EAR) & (aux[:, 0] > 0.5)
    alb[ear_in] = mix(L(0.55, 0.48, 0.42).repeat(ear_in.sum(), 0), L(0.84, 0.80, 0.74), smoothstep(-0.3, 0.6, fu.lock[ear_in]))
    rough = np.full(len(P), 0.85) + 0.05 * fu.clump
    alb, rough = _mouth_nose(alb, rough, P, N, part, spec, L(0.12, 0.10, 0.09), L(0.35, 0.16, 0.16), L(0.10, 0.09, 0.085), 0.35)
    # rogi: ciemnoszare/brązowe, poprzeczne pierścienie przyrostu i sęki
    m = part == PART_HORN
    if m.any():
        sdist = aux[m, 1]
        rings = 0.5 + 0.5 * np.sin(sdist * 2 * np.pi / 0.011 + C.fbm3(P[m] * 60.0, 2, 51) * 1.5)
        a = mix(L(0.26, 0.23, 0.19).repeat(m.sum(), 0), L(0.44, 0.40, 0.33), rings * 0.6 + 0.3 * smoothstep(0.6, 1.0, aux[m, 0]))
        alb[m] = a
        rough[m] = 0.55 + 0.15 * rings
    alb *= (0.93 + 0.1 * fu.big)[:, None]
    pupil = lambda lx, ly, lz: smoothstep(1.0, 0.8, np.maximum(np.abs(lx) / 0.42, np.abs(ly) / 0.12)) * (lz > 0.3)
    alb, rough = common_parts(D, alb, rough, spec, L(0.78, 0.60, 0.22), L(0.52, 0.36, 0.10), pupil, hoof=(0.08, 0.07, 0.06), iris_size=0.85)

    def horn_h(Pq, Dq):
        m = Dq["part"] == PART_HORN
        h = np.zeros(len(Pq))
        if m.any():
            h[m] = 0.0006 * np.sin(Dq["aux"][m, 1] * 2 * np.pi / 0.011)
        return h
    return alb, np.clip(rough, 0.03, 1.0), _fur_height_fn(spec, 50, amp=(0.0001, 0.00025, 0.0006), fine=(450.0, 24.0), lock=(130.0, 12.0), extra=horn_h), 1.0


PAINT = {"black_wolf": paint_wolf, "lynx": paint_lynx, "bear": paint_bear, "deer": paint_deer, "goat": paint_goat}
