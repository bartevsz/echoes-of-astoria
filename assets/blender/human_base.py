"""Wspólna baza anatomii człowieka (gracz, NPC, wrogowie) na szkielecie UAL 1 z character_rig_clips.glb.

Proporcje ok. 7,4 głowy (postać 1,83 m, głowa 0,248 m). Różnice postaci daje Preset (szerokości, obwody, żuchwa,
pochylenie) i ubiór; kości zostają bez zmian, więc wszystkie klipy, ragdoll i gniazda broni działają.

Importowanie z innego generatora (Blender --python):
    sys.path.insert(0, "<repo>/assets/blender")
    import human_base as hb
    hb.set_skin("player", "#a9765a")                      # ton skóry pod klucz twarzy (kolor wierzchołków)
    parts = hb.character(seed=1, face="player")           # core.Parts: parts.meshes["Body"], parts.acc("nazwa")
    m = parts.meshes["Body"]
    p = hb.PRESETS["average"]                             # lean, average, massive, elderly, heavy, female, female_elderly
    head_t = hb.head(m, p)                                # rzeźbiona głowa, uszy, szyja; zwraca tabelę czaszki
    table = hb.torso(m, p, "linen", grow=0.008)           # tułów z mięśniami; tabela (z, rx, ry, cy) do pasów itp.
    hb.arms(m, p, "linen", grow=0.006)                    # ramiona (bark, biceps, przedramię)
    hb.hands(m, bones, p, "skin", "skin")                 # dłonie z pięcioma palcami (kości palców z riga)
    hb.legs(m, p, "olive")                                # uda, kolana, łydki; buty: hb.boots(m, p, ...)
    hb.export(parts, "res_path/out.glb")                  # ładuje rig, przygarbienie, AO/zużycie/błoto, GLB
Kolory: nazwy z core.PAL ("nazwa@Rodzaj" wybiera skórę/tkaninę); sloty materiałów M_Leather_*, M_Fabric_*,
M_EnemyCloth, M_EnemyMetal, M_Skin_<face>, M_Face_<face>. Układ Blendera: przód -Y, lewa strona +X, góra +Z.
Metal z biblioteki materials/armor/ można nałożyć po stronie gry po nazwie slotu M_EnemyMetal.
"""
import dataclasses
import math
import os
import random
import sys

import bpy
from mathutils import Vector, noise
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "textures", "proc"))
import face_layout as FL  # noqa: E402
import generate_enemy_archetypes as core  # noqa: E402

g01 = core.smooth01


@dataclasses.dataclass(frozen=True)
class Preset:
    chest: float = 1.0      # szerokość klatki i barków tułowia
    waist: float = 1.0
    hips: float = 1.0
    depth: float = 1.0      # grubość tułowia przód-tył
    belly: float = 0.0      # wysunięcie brzucha [m]
    muscle: float = 1.0     # rzeźba mięśni
    arm: float = 1.0        # obwód ramion
    forearm: float = 1.0
    leg: float = 1.0
    neck: float = 0.056     # promień szyi [m]
    hand: float = 1.0
    head: float = 1.0       # szerokość czaszki
    jaw: float = 1.0
    nose: float = 1.0
    brow: float = 1.0       # wał brwiowy
    hollow: float = 0.0     # zapadnięte policzki
    hunch: float = 0.0      # przygarbienie barków i głowy w przód [m]
    bust: float = 0.0


PRESETS = {
    "lean": Preset(chest=0.93, waist=0.90, hips=0.92, depth=0.92, muscle=0.8, arm=0.90, forearm=0.92, leg=0.92,
                   neck=0.052, head=0.97, jaw=0.95, hollow=0.6, hunch=0.028),
    "average": Preset(),
    "massive": Preset(chest=1.30, waist=1.34, hips=1.14, depth=1.22, belly=0.022, muscle=1.5, arm=1.48,
                      forearm=1.36, leg=1.24, neck=0.080, hand=1.16, head=1.08, jaw=1.15, nose=1.25, brow=1.5),
    "elderly": Preset(chest=0.94, waist=0.95, hips=0.95, muscle=0.4, arm=0.86, forearm=0.86, leg=0.88, neck=0.048,
                      head=0.97, jaw=0.94, nose=1.1, hollow=1.0, hunch=0.045),
    "heavy": Preset(chest=1.14, waist=1.08, hips=1.06, depth=1.08, muscle=1.2, arm=1.18, forearm=1.14, leg=1.12,
                    neck=0.068, hand=1.08, head=1.03, jaw=1.10, brow=1.2),
    "female": Preset(chest=0.86, waist=0.82, hips=1.04, depth=0.92, muscle=0.3, arm=0.82, forearm=0.82, leg=0.94,
                     neck=0.045, hand=0.90, head=0.95, jaw=0.86, nose=0.9, brow=0.5, bust=0.028),
}
PRESETS["female_elderly"] = dataclasses.replace(PRESETS["female"], bust=0.016, hollow=1.0, hunch=0.045, nose=1.15)


def set_skin(face: str, tone_hex: str):
    """Ton skóry dla klucza twarzy; dokłada zastępczą warstwę, gdy generator nie ma własnej biblioteki."""
    core.SKINS[face] = tone_hex
    name = "M_Skin_" + face
    if name not in core.LAYERS:
        mean = [core.to_linear(c) for c in core.hex_rgb(tone_hex)]
        core.LAYERS[name] = {"name": name, "metres": [0.42, 0.42], "boost": 1.25, "metallic": 0.0, "mean_linear": mean}


def character(seed: int, face: str):
    return core.Parts(seed, face)


def bump(d: float, w: float) -> float:
    return math.exp(-(d / w) ** 2)


# --- tułów ------------------------------------------------------------------------------------------

_TORSO = [(0.86, 0.128, 0.092, 0.012), (0.93, 0.158, 0.108, 0.016), (1.00, 0.146, 0.102, 0.014),
          (1.08, 0.130, 0.096, 0.010), (1.17, 0.136, 0.100, 0.006), (1.27, 0.156, 0.110, 0.004),
          (1.36, 0.174, 0.118, 0.006), (1.43, 0.180, 0.108, 0.016), (1.475, 0.160, 0.092, 0.022),
          (1.505, 0.112, 0.078, 0.020), (1.54, 0.060, 0.058, 0.012)]


def torso_table(p: Preset, grow: float = 0.0) -> list:
    out = []
    for z, rx, ry, cy in _TORSO:
        upper = g01((z - 1.10) / 0.22)
        lower = g01((1.02 - z) / 0.12)
        w = p.waist + (p.chest - p.waist) * upper
        w = w + (p.hips - w) * lower
        ry2 = ry * p.depth + p.belly * bump(z - 1.11, 0.11)
        out.append((z, rx * w + grow, ry2 + grow, cy - p.belly * bump(z - 1.11, 0.11) * 0.8))
    return out


def torso_point(table: list, p: Preset, z: float, a: float, grow: float = 0.0) -> Vector:
    """Punkt skóry/ubrania na tułowiu; a: 0 = przód, +90° = lewy bok. Z mięśniami (piersiowe, łopatki...)."""
    v = core.surf(table, z, a, grow)
    aa = abs(math.atan2(math.sin(a), math.cos(a)))
    m = p.muscle
    d = 0.010 * m * bump(z - 1.355, 0.050) * bump(aa - 0.50, 0.36)         # piersiowe
    d -= 0.004 * m * bump(z - 1.34, 0.07) * bump(aa, 0.10)                  # mostek
    d += 0.008 * m * bump(z - 1.36, 0.07) * bump(aa - 2.55, 0.30)           # łopatki
    d -= 0.008 * bump(aa - math.pi, 0.14) * bump(z - 1.22, 0.20)            # rowek kręgosłupa
    d += 0.007 * m * bump(z - 1.30, 0.08) * bump(aa - 1.65, 0.35)           # najszerszy grzbietu
    d += p.bust * bump(z - 1.33, 0.034) * bump(aa - 0.52, 0.30)
    nr = Vector((math.sin(a), -math.cos(a), 0.0))
    return v + nr * d


def torso(m, p: Preset, col, grow: float = 0.0, z0: float = 0.90, z1: float = 1.54, sides: int = 28,
          steps: int = 20, part=core.BODY, mat=core.CLOTH, wfn=None) -> list:
    table = torso_table(p)
    rings = []
    for i in range(steps + 1):
        z = z0 + (z1 - z0) * i / steps
        rings.append([torso_point(table, p, z, math.tau * j / sides, grow) for j in range(sides)])
    m.loft(rings, wfn or core.w_torso, col, part, mat, cap0=True)
    return torso_table(p, grow)


# --- głowa ------------------------------------------------------------------------------------------

def head_table(p: Preset) -> list:
    out = []
    for z, rx, ry, cy in core.HEAD_T:
        jaw = p.jaw if z < 1.66 else (1.0 + (p.jaw - 1.0) * 0.4 if z < 1.68 else 1.0)
        out.append((z, rx * p.head * jaw, ry * (1.0 + (p.head - 1.0) * 0.5), cy))
    return out


def face_relief(p: Preset, x: float, z: float) -> float:
    """Wypukłość twarzy [m] w punkcie (x, z) przodu głowy."""
    ax = abs(x)
    d = 0.0062 * p.brow * bump(z - FL.BROW_Z - 0.001, 0.0075) * g01((0.062 - ax) / 0.02) * (1.0 - 0.35 * bump(ax, 0.008))
    d -= 0.0105 * bump(ax - FL.EYE_X, 0.0145) * bump(z - FL.EYE_Z, 0.0095)    # oczodół
    d += 0.0045 * bump(ax - FL.EYE_X, 0.0085) * bump(z - FL.EYE_Z + 0.001, 0.0055)  # gałka
    if FL.NOSTRIL_Z - 0.004 <= z <= FL.EYE_Z + 0.012:                          # grzbiet i czubek nosa
        k = g01((FL.EYE_Z + 0.008 - z) / (FL.EYE_Z + 0.008 - FL.NOSE_TIP_Z))
        under = g01((z - (FL.NOSTRIL_Z - 0.004)) / 0.009)
        d += (0.004 + 0.019 * k ** 1.4) * p.nose * under * bump(x, 0.0068 + 0.0048 * k)
        d += 0.0065 * p.nose * bump(ax - 0.0115, 0.0052) * bump(z - FL.NOSE_TIP_Z + 0.003, 0.0060)  # skrzydełka
    d += 0.0062 * bump(ax - 0.052, 0.016) * bump(z - 1.677, 0.013)             # kości policzkowe
    d -= (0.0022 + 0.0050 * p.hollow) * bump(ax - 0.044, 0.014) * bump(z - 1.640, 0.015)
    d += 0.0042 * bump(x, 0.017) * bump(z - FL.MOUTH_Z - 0.0045, 0.0038)       # wargi
    d += 0.0046 * bump(x, 0.015) * bump(z - FL.MOUTH_Z + 0.0065, 0.0042)
    d -= 0.0032 * bump(x, 0.019) * bump(z - FL.MOUTH_Z, 0.0022)
    d -= 0.0030 * bump(x, 0.018) * bump(z - 1.6145, 0.0045)                    # bruzda podwargowa
    d += 0.0068 * bump(x, 0.021 * p.jaw) * bump(z - FL.CHIN_Z - 0.002, 0.010)  # broda
    d += 0.0035 * p.jaw * bump(ax - 0.055, 0.012) * bump(z - 1.622, 0.014)     # kąt żuchwy
    return d


def _head_angles(n: int) -> list:
    """Gęściej z przodu (nos, oczy, usta), rzadziej z tyłu."""
    out = []
    for j in range(n):
        t = 2.0 * j / n - 1.0
        out.append(math.pi * math.copysign(abs(t) ** 1.55, t))
    return out


def head(m, p: Preset, skin: str = "skin", hair: str = None, neck: bool = True, ears: bool = True) -> list:
    """Rzeźbiona głowa na DEF-head. `hair`: kolor przyciętych włosów na czaszce (None = sama skóra).
    Zwraca tabelę czaszki (z, rx, ry, cy) do nakryć głowy, włosów i bród."""
    t = head_table(p)
    zs = [FL.HEAD_Z0, 1.586, 1.593, 1.601, 1.609, 1.6155, 1.622, 1.628, 1.634, 1.641, 1.649, 1.656, 1.663, 1.671,
          1.680, 1.688, 1.694, 1.700, 1.706, 1.712, 1.719, 1.728, 1.742, 1.760, 1.780, 1.800, 1.815, FL.HEAD_Z1]
    angles = _head_angles(34)
    rings = []
    for z in zs:
        rx, ry, cy = core.interp(t, z)
        ring = []
        for a in angles:
            s, c = math.sin(a), math.cos(a)
            v = Vector((rx * math.copysign(abs(s) ** 0.92, s), cy - ry * math.copysign(abs(c) ** 0.92, c), z))
            if c > 0.25:
                v.y -= face_relief(p, v.x, z) * g01((c - 0.25) / 0.35)
            ring.append(v)
        rings.append(ring)

    def col(c):
        if hair and (c.z > 1.758 or (c.y > 0.02 and c.z > 1.635)):
            return hair
        return skin

    m.loft(rings, core.W_HEAD, col, core.HEAD, cap0=True, cap1=True)
    if ears:
        for s in (1.0, -1.0):
            rx = core.interp(t, 1.685)[0]
            base = Vector((s * (rx - 0.002), 0.010, 1.684))
            pts = [base + Vector((s * dx, dy, dz)) for dx, dy, dz in
                   ((0.002, -0.010, -0.014), (0.006, -0.012, 0.006), (0.010, -0.004, 0.022), (0.012, 0.008, 0.022),
                    (0.011, 0.014, 0.008), (0.007, 0.009, -0.012), (0.004, 0.000, -0.024))]
            m.strap(pts, 0.0095, 0.0085, lambda q, s=s: Vector((s, 0.0, 0.0)), core.W_HEAD, skin, core.HEAD, sub=2)
            m.blob(base + Vector((s * 0.003, 0.001, 0.0)), (0.008, 0.018, 0.032), core.W_HEAD, skin, core.HEAD, sides=7)
    if neck:
        r = p.neck
        rows = ((1.475, 1.42, 0.020, 0.86), (1.505, 1.16, 0.016, 0.92), (1.535, 1.02, 0.008, 1.0), (1.565, 0.98, 0.002, 1.0),
                (1.595, 0.99, -0.002, 1.0), (1.630, 0.94, 0.004, 1.0))
        nrings = []
        for z, k, cy, ky in rows:
            ring = []
            for j in range(14):
                a = math.tau * j / 14
                side = 1.0 + 0.07 * bump(abs(math.sin(a)) - 0.6, 0.2) * (1.0 if math.cos(a) > 0 else 0.0)  # mięśnie szyi
                adam = 0.005 * bump(z - 1.545, 0.014) * bump(a - 0.0, 0.25) * (1.0 - min(1.0, p.bust * 100))
                ring.append(Vector((r * k * side * math.sin(a), cy - (r * k * ky * side + adam) * math.cos(a), z)))
            nrings.append(ring)
        m.loft(nrings, core.w_torso, skin, core.HEAD)
    return t


# --- kończyny ---------------------------------------------------------------------------------------

# x, promień, wypukłość przodu (biceps), tyłu (triceps), spłaszczenie w z
_ARM = [(0.125, 0.064, 0.000, 0.000, 1.00), (0.165, 0.069, 0.002, 0.002, 1.04), (0.215, 0.066, 0.002, 0.003, 1.06),
        (0.265, 0.052, 0.004, 0.003, 1.00), (0.325, 0.047, 0.011, 0.005, 1.00), (0.385, 0.045, 0.006, 0.006, 1.00),
        (0.440, 0.039, 0.000, 0.002, 0.98), (0.466, 0.040, -0.001, 0.005, 0.95), (0.505, 0.047, 0.003, 0.002, 0.94),
        (0.560, 0.043, 0.002, 0.000, 0.90), (0.630, 0.035, 0.000, 0.000, 0.84), (0.695, 0.028, 0.000, 0.000, 0.78),
        (0.738, 0.028, 0.000, 0.000, 0.74)]


def arm_radius(p: Preset, x: float, grow: float = 0.0) -> float:
    r = core.interp([(a[0], a[1]) for a in _ARM], x)[0]
    k = p.arm if x < 0.46 else p.forearm
    if x > 0.66:
        k = 1.0 + (k - 1.0) * 0.45  # nadgarstek rośnie słabiej
    return r * k + grow


def arm_ring(p: Preset, side: int, x: float, grow: float = 0.0, sides: int = 14, wrinkle: float = 0.0) -> list:
    r = arm_radius(p, x, grow)
    front, back, flat = core.interp([(a[0], a[2], a[3], a[4]) for a in _ARM], x)
    cy = 0.040 + 0.026 * g01((x - 0.13) / 0.12)
    ring = []
    for i in range(sides):
        a = math.tau * i / sides
        ca, sa = math.cos(a), math.sin(a)  # ca: +Y (tył), sa: +Z (góra)
        k = 1.0 + wrinkle * noise.noise(Vector((x * 42.0, a * 2.2, side * 3.0)))
        d = (front * max(0.0, -ca) ** 2 + back * max(0.0, ca) ** 2) * p.muscle
        ring.append(Vector((side * x, cy + ca * (r + d) * k, 1.441 + sa * (r + d * 0.3) * flat * k)))
    return ring


def arms(m, p: Preset, col, grow: float = 0.0, x0: float = 0.125, x1: float = 0.738, wrinkle: float = 0.0,
         sides: int = 14, part=core.BODY, mat=core.CLOTH, sleeve_flare: float = 0.0):
    xs = [x0] + [a[0] for a in _ARM if x0 < a[0] < x1] + [x1]
    for s, name in ((1, "L"), (-1, "R")):
        rings = [arm_ring(p, s, x, grow + sleeve_flare * g01((x - 0.45) / 0.25), sides, wrinkle) for x in xs]
        m.loft(rings, lambda q, n=name: core.w_arm(q, n), col, part, mat, cap0=True, seam=0.75)


def hands(m, bones: dict, p: Preset, palm_col: str = "skin", finger_col: str = "skin", thumb_r: float = 0.0128,
          thumb_tip: float = 1.0, web: bool = False):
    # thumb_tip < 1 skraca ostatni człon kciuka (koniec kości liścia wystaje poza palec), web = gruby kłąb u nasady
    # (bez niego zgięty kciuk widać jako pętlę z prześwitem)
    """Dłoń: śródręcze z kłębem kciuka i kłykciami, pięć palców po trzy człony z pogrubionymi stawami."""
    k = p.hand
    for s, name in ((1, "L"), (-1, "R")):
        wfn = lambda q, n=name: core.w_arm(q, n)
        palm = []
        for x, ry, rz, dy in ((0.728, 0.027, 0.020, 0.0), (0.752, 0.036, 0.019, 0.0), (0.785, 0.044, 0.017, 0.0),
                              (0.820, 0.047, 0.015, 0.0), (0.845, 0.046, 0.0135, 0.0), (0.858, 0.040, 0.009, 0.0)):
            ring = []
            for i in range(12):
                a = math.tau * i / 12
                ring.append(Vector((s * x, 0.062 + dy + math.cos(a) * ry * k, 1.440 + math.sin(a) * rz * k)))
            palm.append(ring)
        m.loft(palm, core.rigid("DEF-hand." + name), palm_col, core.HAND, cap0=True, cap1=True)
        thumb = bones["DEF-thumb.01." + name]
        mid = thumb[0].lerp(thumb[1], 0.45)
        m.blob(mid + Vector((0.0, 0.004, -0.003)), (0.042 * k, 0.026 * k, 0.022 * k), core.rigid("DEF-thumb.01." + name),
               palm_col, core.HAND, sides=8, power=0.9)
        for finger in ("f_index", "f_middle", "f_ring", "f_pinky", "thumb"):
            segs = [bones["DEF-%s.%02d.%s" % (finger, i, name)] for i in (1, 2, 3)]
            r = {"thumb": thumb_r, "f_pinky": 0.0090}.get(finger, 0.0104) * k
            end = segs[2][0].lerp(segs[2][1], thumb_tip) if finger == "thumb" else segs[2][1]
            pts = [segs[0][0], segs[1][0], segs[2][0], end]
            names = ["DEF-hand." + name] + ["DEF-%s.%02d.%s" % (finger, i, name) for i in (1, 2, 3)]
            d0 = (pts[1] - pts[0]).normalized()
            rows = [(pts[0] - d0 * 0.018, r * 1.12, {names[0]: 0.6, names[1]: 0.4}),
                    (pts[0] + d0 * 0.003, r * 1.22, {names[1]: 1.0}),                       # kłykieć
                    (pts[0].lerp(pts[1], 0.55), r * 0.95, {names[1]: 1.0}),
                    (pts[1], r * 1.07, {names[1]: 0.5, names[2]: 0.5}),
                    (pts[1].lerp(pts[2], 0.5), r * 0.86, {names[2]: 1.0}),
                    (pts[2], r * 0.96, {names[2]: 0.5, names[3]: 0.5}),
                    (pts[2].lerp(pts[3], 0.7), r * 0.80, {names[3]: 1.0}),
                    (pts[3], r * 0.55, {names[3]: 1.0})]
            if web and finger == "thumb":
                rows = [(q, rad * (2.1, 1.9, 1.6, 1.25, 1.0, 1.0, 1.0, 1.0)[n], w) for n, (q, rad, w) in enumerate(rows)]
            prev = None
            for q, rad, w in rows:
                u = Vector((0, 0, 1))
                u = (u - d0 * u.dot(d0)).normalized()
                v = d0.cross(u)
                ids = [m.v(q + (u * math.cos(math.tau * i / 7) * 0.92 + v * math.sin(math.tau * i / 7)) * rad,
                           lambda _q, wt=w: dict(wt), core.HAND) for i in range(7)]
                if prev is not None:
                    c = finger_col if (q - pts[1]).length < (pts[3] - pts[1]).length + 1e-4 else palm_col
                    for i in range(7):
                        j = (i + 1) % 7
                        m.f([prev[i], prev[j], ids[j], ids[i]], c)
                prev = ids
            tip = m.v(pts[3] + d0 * 0.006, lambda _q, n3=names[3]: {n3: 1.0}, core.HAND)
            for i in range(7):
                m.f([prev[i], prev[(i + 1) % 7], tip], finger_col)


# z, promień, przód (czworogłowy/kolano), tył (łydka)
_LEG = [(0.10, 0.039, 0.000, 0.000), (0.17, 0.040, 0.000, 0.000), (0.27, 0.046, 0.000, 0.008),
        (0.37, 0.054, -0.002, 0.014), (0.45, 0.052, 0.000, 0.005), (0.505, 0.050, 0.006, -0.002),
        (0.54, 0.054, 0.008, -0.004), (0.60, 0.058, 0.004, 0.000), (0.70, 0.070, 0.008, 0.002),
        (0.80, 0.081, 0.006, 0.004), (0.89, 0.087, 0.002, 0.008), (0.95, 0.088, 0.000, 0.010),
        (0.99, 0.076, 0.000, 0.004)]


def leg_radius(p: Preset, z: float, grow: float = 0.0) -> float:
    return core.interp([(a[0], a[1]) for a in _LEG], z)[0] * p.leg + grow


def leg_ring(p: Preset, s: int, z: float, grow: float = 0.0, sides: int = 14, wrinkle: float = 0.0) -> list:
    c = core.leg_center(s, z)
    r = leg_radius(p, z, grow)
    front, back = core.interp([(a[0], a[2], a[3]) for a in _LEG], z)
    out = []
    for i in range(sides):
        a = math.tau * i / sides  # 0 = przód (-Y)
        k = 1.0 + wrinkle * noise.noise(Vector((z * 40.0, a * 2.4, s * 3.0)))
        d = (front * max(0.0, math.cos(a)) ** 3 + back * max(0.0, -math.cos(a)) ** 2) * (0.5 + 0.5 * p.muscle)
        out.append(c + Vector((math.sin(a) * r * k, -math.cos(a) * (r * 1.03 + d) * k, 0.0)))
    return out


def legs(m, p: Preset, col, grow: float = 0.0, z0: float = 0.11, z1: float = 0.99, wrinkle: float = 0.12,
         sides: int = 14):
    zs = [z0 + (z1 - z0) * i / 22 for i in range(23)]
    for s, name in ((1, "L"), (-1, "R")):
        m.loft([leg_ring(p, s, z, grow, sides, wrinkle) for z in zs], lambda q, n=name: core.w_leg(q, n), col,
               cap0=True, cap1=True, seam=0.75 if s > 0 else 0.25)


def boots(m, p: Preset, col: str = "leather_dark", top: float = 0.42, cuff: str = None, straps: int = 0,
          sole: str = "soot", toe_cap: str = None):
    core.add_boots(m, col, top=top, scale=0.5 + 0.5 * p.leg, cuff=cuff, sole=sole, toe_cap=toe_cap)
    for s, name in ((1, "L"), (-1, "R")):
        wfn = lambda q, n=name: core.w_leg(q, n)
        for i in range(straps):
            z = 0.14 + (top - 0.20) * i / max(1, straps - 1)
            r = (core.interp(core.LEG, z)[0] + 0.020) * (0.5 + 0.5 * p.leg)
            c = core.leg_center(s, z)
            ring = [c + Vector((math.sin(a) * r, -math.cos(a) * r * 1.04, 0.0))
                    for a in (math.tau * j / 12 for j in range(13))]
            m.strap(ring, 0.022, 0.007, lambda q, c=c: Vector((q.x - c.x, q.y - c.y, 0.0)).normalized(), wfn,
                    "strap@Woven", sub=1)


# --- wykończenie ------------------------------------------------------------------------------------

def hunch(parts, p: Preset):
    """Przygarbienie: barki, tułów i głowa lekko w przód (kształt, nie kości)."""
    if p.hunch <= 0.0:
        return
    for m in parts.meshes.values():
        for v in m.verts:
            v.y -= p.hunch * g01((v.z - 1.12) / 0.42)


def _rays(n: int = 20) -> list:
    out = []
    for i in range(n):
        u = (i + 0.5) / n
        r, phi = math.sqrt(u), i * 2.39996323
        out.append(Vector((r * math.cos(phi), r * math.sin(phi), math.sqrt(1.0 - u))))
    return out


def _tree(objs: list) -> BVHTree:
    verts, polys = [], []
    for o in objs:
        base = len(verts)
        verts += [v.co.copy() for v in o.data.vertices]
        polys += [[base + i for i in f.vertices] for f in o.data.polygons
                  if not o.data.materials[f.material_index].name.startswith("M_Fringe")]
    return BVHTree.FromPolygons(verts, polys)


def weather(objs: list, ao_strength=0.62, wear=0.20, mud=1.0, seed=0.0):
    """Okluzja, przetarte krawędzie, błoto i plamy wypalone w kolorach wierzchołków (objs[0] = ciało)."""
    rays = _rays()
    body = objs[0]
    for obj in objs:
        me = obj.data
        tree = _tree([body] if obj is body else [body, obj])
        normals = [v.normal.copy() for v in me.vertices]
        neigh = [[] for _ in me.vertices]
        for e in me.edges:
            a, b = e.vertices
            neigh[a].append(b)
            neigh[b].append(a)
        shade = []
        for i, v in enumerate(me.vertices):
            n = normals[i]
            t = n.orthogonal().normalized()
            b = n.cross(t)
            origin = v.co + n * 0.0025
            occ = 0.0
            for r in rays:
                d = t * r.x + b * r.y + n * r.z
                hit = tree.ray_cast(origin, d, 0.14)
                if hit[0] is not None:
                    occ += 1.0 - 0.6 * hit[3] / 0.14
            occ /= len(rays)
            curv = 0.0
            for j in neigh[i]:
                delta = v.co - me.vertices[j].co
                if delta.length > 1e-5:
                    curv += n.dot(delta.normalized())
            curv /= max(1, len(neigh[i]))
            shade.append((1.0 - min(1.0, occ), curv))
        col = me.color_attributes["Col"]
        for poly in me.polygons:
            name = me.materials[poly.material_index].name
            face = name.startswith("M_Face") or name.startswith("M_Skin")
            metal = name.startswith("M_EnemyMetal") or name.startswith("M_Fabric_Chainmail")
            for li in poly.loop_indices:
                vi = me.loops[li].vertex_index
                ao, curv = shade[vi]
                q = me.vertices[vi].co
                c = list(col.data[li].color_srgb)
                k = 1.0 - ao_strength * (1.0 - ao) * (0.45 if face else 1.0)
                if not face:
                    edge = g01((curv - 0.10) / 0.45)
                    k *= 1.0 + wear * edge * (1.6 if metal else 1.0)
                    k *= 1.0 - 0.22 * g01((-curv - 0.05) / 0.3)
                    k *= 1.0 + 0.10 * noise.noise(q * 9.0 + Vector((seed, 0, 0))) + 0.07 * noise.noise(q * 34.0)
                m = 0.0
                if not face:
                    h = g01((0.62 - q.z) / 0.55)
                    splash = noise.noise(q * 17.0 + Vector((0, seed, 0)))
                    m = mud * g01(h * 1.15 + splash * 0.55 * g01((0.75 - q.z) / 0.3) - 0.08)
                rust = 0.0
                if metal:
                    rust = g01(noise.noise(q * 26.0 + Vector((0, 0, seed))) * 1.6 - 0.35 + (1.0 - ao) * 0.8 - 0.25)
                for ch, (mud_c, rust_c) in enumerate(zip((0.74, 0.62, 0.48), (1.0, 0.68, 0.48))):
                    c[ch] = core.clamp01(c[ch] * k * (1.0 + (mud_c - 1.0) * m) * (1.0 + (rust_c - 1.0) * rust))
                col.data[li].color_srgb = c


def build(parts, p: Preset = None, mud=1.0):
    """Ładuje rig, zamienia siatki na obiekty i postarza je. Zwraca (armatura, obiekty; ciało pierwsze)."""
    arm, _bones = core.load_rig()
    mats = {}

    def mat(n):
        if n not in mats:
            mats[n] = core.make_material(n, False)
        return mats[n]

    if p is not None:
        hunch(parts, p)
    objs = [m.to_object(name, arm, mat) for name, m in parts.meshes.items()]
    weather(objs, mud=mud, seed=float(parts.seed))
    return arm, objs


def rig_bones() -> dict:
    """Pozycje (głowa, ogon) kości w pozie spoczynkowej; potrzebne do dłoni. Czyści scenę Blendera."""
    return core.load_rig()[1]


def export(parts, out_path: str, p: Preset = None, mud=1.0):
    _arm, objs = build(parts, p, mud)
    total = 0
    for o in objs:
        tris = sum(len(f.vertices) - 2 for f in o.data.polygons)
        total += tris
        print("TRIS %s %s %d" % (os.path.basename(out_path), o.name, tris))
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=out_path, export_format="GLB", export_animations=False, export_skins=True,
                              export_yup=True, export_apply=False, export_vertex_color="MATERIAL",
                              export_all_influences=False, export_tangents=True)
    return total
