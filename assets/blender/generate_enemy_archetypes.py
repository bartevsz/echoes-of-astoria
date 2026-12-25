"""Trzy archetypy przeciwników (bandyta, łotr, zbir) wg assets/concepts/wrogowie_bandyta_lotr_zbir.png.

Siatki są budowane od zera wokół wspólnego szkieletu (assets/models/character_rig_clips.glb) i skinowane
do jego kości: te same nazwy i ta sama poza spoczynkowa, więc wszystkie klipy, ragdoll i gniazda broni
działają bez zmian. Eksport: sam szkielet + siatki, bez animacji. W Godocie import z tą samą mapą kości
co rig (retarget na SkeletonProfileHumanoid), a EnemyAppearance podpina siatki pod szkielet postaci.

Uruchomienie: blender -b --python assets/blender/generate_enemy_archetypes.py [-- --render KATALOG]
Zapisuje wyłącznie assets/models/enemies/{bandit,rogue,thug}.glb (i rendery kontrolne).

Każdy glb ma siatkę "Body" (część wspólna archetypu) i dodatki "Acc_<nazwa>" (kapelusz, kaptur, peleryna,
naramiennik, sakwy...). Które dodatki i jaki odcień dostaje przeciwnik, mówi data/ai_enemies.json
appearances.<strój>.variants; EnemyAppearance skleja je w jedną powierzchnię (jeden draw call).

Sloty materiałów: M_Leather_* (skóry), M_Fabric_* (tkaniny), M_Face_<strój>, M_Fringe (frędzle), M_EnemyCloth
(włosy, drobiazgi) i M_EnemyMetal. Kolor "nazwa@Rodzaj" wybiera skórę albo tkaninę dla ściany; "edge" to
jaśniejsza lamówka (starte krawędzie).

UV (TEXCOORD_0) to współrzędne tekstury w METRACH (stała gęstość texeli; szwy z tyłu, pod pachą,
po wewnętrznej stronie nóg). UV2.x koduje część ciała (test_enemy_archetypes.gd sprawdza po niej przenikanie).

Skóra trafia do osobnych slotów M_Leather_* (atlas assets/concepts/tekstury_skory_atlas.png). Tekstury i średnie
barwy warstw: assets/textures/fabric/build_fabric_library.py (data/materials/enemy_layers.json). Kolor
wierzchołków to barwa stroju podzielona przez barwę tekstury, więc jedna paleta dla skór i tkanin.
"""
import math
import os
import random
import sys

import json

import bpy
from mathutils import Matrix, Vector, noise

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
RIG_PATH = os.path.join(ROOT, "assets/models/character_rig_clips.glb")
OUT_DIR = os.path.join(ROOT, "assets/models/enemies")

# Części (UV.x = (id + 0.5) / 8).
BODY, HEAD, HEADGEAR, DRAPE, CAPE, GEAR, HAND, LEG_PART = range(8)
CLOTH, METAL = "M_EnemyCloth", "M_EnemyMetal"
# Kolory z PAL oznaczające skórę (na materiale tkaninowym trafiają do slotu skóry).
LEATHER_COLOURS = ("leather", "leather_dark", "leather_mid", "strap", "rogue_leather", "edge")
FABRIC_COLOURS = ("olive", "olive_dark", "linen", "cloak", "rogue", "soot", "quilt")
FABRICS = {"olive": "TunicLinen", "olive_dark": "TatteredRags", "linen": "TunicLinen", "cloak": "WoolCloak",
           "rogue": "DarkCowl", "soot": "DarkCowl", "quilt": "QuiltedPadded"}
# Wierzchołki skóry są mnożnikiem tekstury; lamówka dostaje pełną jasność, reszta LEATHER_TONE.
LEATHER_TONE = 0.74
FACE_Z0, FACE_SIZE = 1.57, 0.26  # prostokąt tekstury twarzy [m]; jak FACE_BOX w build_fabric_library.py

# Barwa odniesienia slotu: ciemniejszy kolor stroju przyciemnia wierzchołki (odcień) na teksturze skóry.
LEATHER_REF = {
    "M_Leather_Worn": "#6b3f27", "M_Leather_Studded": "#4a3224", "M_Leather_Patched": "#6e4a2f",
    "M_Leather_DarkOiled": "#322925", "M_Leather_Suede": "#9a764f", "M_Leather_Quilted": "#6e4429",
    "M_Leather_Cracked": "#7a5333", "M_Leather_Woven": "#523424", "M_Leather_Scarred": "#744a2c",
}
# Biblioteka skór (assets/textures/leather): tekstury i rozmiary kafli, tylko do renderów kontrolnych.
with open(os.path.join(ROOT, "data/materials/enemy_layers.json"), encoding="utf-8") as _f:
    _layers = json.load(_f)
LAYERS = {t["name"]: t for t in _layers["layers"]}
SKINS = _layers["skin"]


def hex_rgb(h: str) -> tuple:
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4))


def to_linear(c: float) -> float:
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def to_srgb(c: float) -> float:
    return c * 12.92 if c <= 0.0031308 else 1.055 * c ** (1.0 / 2.4) - 0.055


def over_texture(colour: tuple, slot: str) -> tuple:
    """Barwa wierzchołka, która po pomnożeniu przez teksturę warstwy daje średnio `colour`."""
    layer = LAYERS[slot]
    return tuple(to_srgb(min(1.0, to_linear(c) / (max(m, 0.004) * layer["boost"])))
                 for c, m in zip(colour, layer["mean_linear"]))


def lum(c: tuple) -> float:
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]

PAL = {
    "leather": "#5e412b", "leather_dark": "#3d2a1d", "leather_mid": "#74512f", "strap": "#2c1e15",
    "olive": "#676240", "olive_dark": "#524a30", "linen": "#8f8060", "quilt": "#8c775a",
    "iron": "#77736c", "iron_dark": "#484540", "steel": "#9a9893", "bronze": "#8c6b39",
    "cloak": "#5c452e", "soot": "#2b2826", "rogue": "#3a3532", "rogue_leather": "#43302a",
    "skin": "#b4856a", "skin_thug": "#bb896c", "stubble": "#76594a", "hair": "#2d1e15",
    "eye": "#14100d", "brow": "#2a1c13", "lip": "#8a5a4c",
    "edge": "#9a7a52", "thread": "#a89470", "wood": "#7a5c3a", "feather": "#7d2f24",
    "fur": "#4a3b2c", "fur_tip": "#6e5a44",
}


def rgb(name: str) -> tuple:
    return hex_rgb(PAL[name])


def box_uv(points: list) -> list:
    """Rzut pudełkowy w metrach wg dominującej osi normalnej ściany."""
    n = (points[1] - points[0]).cross(points[-1] - points[0])
    axis = max(range(3), key=lambda i: abs(n[i]))
    a, b = [(1, 2), (0, 2), (0, 1)][axis]
    return [(p[a], p[b]) for p in points]


def clamp01(v: float) -> float:
    return max(0.0, min(1.0, v))


def smooth01(v: float) -> float:
    v = clamp01(v)
    return v * v * (3.0 - 2.0 * v)


# --- wagi -----------------------------------------------------------------------------------------

def chain_weights(t: float, bones: list, edges: list, widths: list) -> dict:
    """Wagi wzdłuż łańcucha kości: bones[i] działa między edges[i-1] a edges[i], przejście o szerokości widths[i]."""
    out = {bones[0]: 1.0}
    for i, edge in enumerate(edges):
        k = smooth01((t - edge) / (2.0 * widths[i]) + 0.5)
        if k <= 0.0:
            break
        out = {b: w * (1.0 - k) for b, w in out.items()}
        out[bones[i + 1]] = out.get(bones[i + 1], 0.0) + k
    return out


def mix_weights(a: dict, b: dict, k: float) -> dict:
    k = clamp01(k)
    out = {n: w * (1.0 - k) for n, w in a.items()}
    for n, w in b.items():
        out[n] = out.get(n, 0.0) + w * k
    return out


def side_of(p) -> str:
    return "L" if p.x >= 0.0 else "R"


def w_torso(p: Vector) -> dict:
    w = chain_weights(p.z, ["DEF-hips", "DEF-spine.001", "DEF-spine.002", "DEF-spine.003", "DEF-neck", "DEF-head"],
                      [1.05, 1.17, 1.31, 1.505, 1.585], [0.05, 0.055, 0.06, 0.025, 0.02])
    # Barki: góra klatki przy ramionach idzie z obojczykiem.
    sh = smooth01((abs(p.x) - 0.09) / 0.12) * smooth01((p.z - 1.34) / 0.1)
    if sh > 0.0 and p.z < 1.53:
        w = mix_weights(w, {"DEF-shoulder." + side_of(p): 1.0}, sh * 0.7)
    # Biodra: dół tułowia częściowo za udami.
    leg = smooth01((0.99 - p.z) / 0.16) * smooth01(abs(p.x) / 0.09)
    if leg > 0.0:
        w = mix_weights(w, {"DEF-thigh." + side_of(p): 1.0}, leg * 0.75)
    return w


def w_leg(p: Vector, side: str) -> dict:
    if p.z > 0.2:
        return chain_weights(-p.z, ["DEF-hips", "DEF-thigh." + side, "DEF-shin." + side], [-0.91, -0.525], [0.07, 0.065])
    foot = chain_weights(-p.z, ["DEF-shin." + side, "DEF-foot." + side], [-0.11], [0.04])
    toe = smooth01((-0.115 - p.y) / 0.05 + 0.5)
    return mix_weights(foot, {"DEF-toe." + side: 1.0}, toe)


def w_arm(p: Vector, side: str) -> dict:
    return chain_weights(abs(p.x), ["DEF-spine.003", "DEF-shoulder." + side, "DEF-upper_arm." + side,
                                    "DEF-forearm." + side, "DEF-hand." + side],
                         [0.13, 0.215, 0.466, 0.737], [0.03, 0.045, 0.055, 0.02])


def w_skirt(p: Vector) -> dict:
    w = chain_weights(p.z, ["DEF-hips", "DEF-spine.001"], [1.05], [0.05])
    leg = smooth01((0.97 - p.z) / 0.24) * (0.35 + 0.65 * smooth01(abs(p.x) / 0.1))
    if leg > 0.0:
        # Środek przodu i tyłu dzieli się między oba uda.
        r = smooth01(p.x / 0.1 + 0.5)
        w = mix_weights(w, {"DEF-thigh.L": r, "DEF-thigh.R": 1.0 - r}, leg * 0.9)
    return w


def w_cape(p: Vector) -> dict:
    w = chain_weights(p.z, ["DEF-hips", "DEF-spine.001", "DEF-spine.002", "DEF-spine.003"],
                      [1.04, 1.17, 1.32], [0.06, 0.07, 0.08])
    sh = smooth01((abs(p.x) - 0.1) / 0.16) * smooth01((p.z - 1.28) / 0.14)
    if sh > 0.0:
        side = side_of(p)
        arm = smooth01((abs(p.x) - 0.2) / 0.1)
        w = mix_weights(w, {"DEF-shoulder." + side: 1.0 - arm, "DEF-upper_arm." + side: arm}, sh)
    leg = smooth01((0.93 - p.z) / 0.35)
    if leg > 0.0:
        r = smooth01(p.x / 0.2 + 0.5)
        w = mix_weights(w, {"DEF-thigh.L": r, "DEF-thigh.R": 1.0 - r}, leg * 0.7)
    return w


def rigid(bone: str):
    return lambda p: {bone: 1.0}


W_HEAD = rigid("DEF-head")


# --- budowniczy siatki ----------------------------------------------------------------------------

class Mesh:
    def __init__(self, seed: int):
        self.verts: list = []
        self.weights: list = []
        self.parts: list = []
        self.faces: list = []  # (indeksy, kolor, materiał, uv w metrach)
        self.rng = random.Random(seed)
        self.leather = "Worn"
        self.straps = "Woven"
        self.fabric = dict(FABRICS)
        self.face = ""
        self.hard_flag = 0
        self.hard: list = []  # per ściana: twarda płyta (nie jest lepiona, zostaje ostra)

    def use(self, leather: str, straps: str = "Woven"):
        """Rodzaj skóry dla kolejnych części (M_Leather_<nazwa>); straps: rzemienie (kolor "strap")."""
        self.leather, self.straps = leather, straps

    def v(self, p, wfn, part) -> int:
        p = Vector(p)
        if wfn is W_HEAD and part == GEAR:
            part = HEADGEAR  # nity i ozdoby na nakryciu głowy
        self.verts.append(p)
        self.weights.append(wfn(p))
        self.parts.append(part)
        return len(self.verts) - 1

    def f(self, idx: list, col: str, mat: str = CLOTH, uvs: list = None):
        col, _, kind = col.partition("@")
        colour = rgb(col)
        if mat == CLOTH and col in LEATHER_COLOURS:
            mat = "M_Leather_" + (kind or (self.straps if col == "strap" else self.leather))
            if col == "edge":
                colour = (1.0, 0.97, 0.9)
            else:
                tone = max(0.45, min(1.0, lum(colour) / lum(hex_rgb(LEATHER_REF[mat])))) * LEATHER_TONE
                colour = (tone, tone, tone)
        elif mat == CLOTH and col in FABRIC_COLOURS:
            mat = "M_Fabric_" + (kind or self.fabric[col])
            colour = over_texture(colour, mat)
        elif mat == CLOTH and col in ("skin", "skin_thug", "stubble"):
            mat = "M_Skin_" + self.face
            colour = over_texture(hex_rgb(SKINS[self.face]), mat)
            if self.parts[idx[0]] == HEAD:  # front głowy dostaje rysunek twarzy (to_object)
                mat, colour = "M_Face_" + self.face, (1.0, 1.0, 1.0)
        elif mat == METAL:
            colour = over_texture(colour, METAL)
        self.faces.append((idx, colour, mat, uvs or box_uv([self.verts[i] for i in idx])))
        self.hard.append(bool(self.hard_flag) or mat == METAL)

    def loft(self, rings: list, wfn, col, part=BODY, mat=CLOTH, closed=True, cap0=False, cap1=False, seam=0.5):
        """rings: listy punktów o tej samej długości. col: nazwa albo funkcja(środek ściany) -> nazwa.
        Orientacja ścian dobierana tak, by normalne wskazywały na zewnątrz."""
        ids = [[self.v(p, wfn, part) for p in r] for r in rings]
        n = len(rings[0])
        first = len(self.faces)
        # Rozwinięcie: u = średni obwód liczony od szwu (ułamek pierścienia), v = droga wzdłuż rurki [m].
        cols = n if closed else n - 1
        start = int(round(seam * n)) % n if closed else 0
        width = [sum((self.verts[r[(i + 1) % n]] - self.verts[r[i]]).length for r in ids) / len(ids) for i in range(cols)]
        u_at = [0.0] * cols
        total = 0.0
        for k in range(cols):
            u_at[(start + k) % cols] = total
            total += width[(start + k) % cols]
        v = 0.0
        for a, b in zip(ids, ids[1:]):
            dv = sum((self.verts[b[i]] - self.verts[a[i]]).length for i in range(n)) / n
            for i in range(cols):
                j = (i + 1) % n
                quad = [a[i], a[j], b[j], b[i]]
                c = sum((self.verts[q] for q in quad), Vector()) / 4.0
                u0, u1 = u_at[i], u_at[i] + width[i]
                self.f(quad, col(c) if callable(col) else col, mat, [(u0, v), (u1, v), (u1, v + dv), (u0, v + dv)])
            v += dv
        # Orientacja: ściany względem osi rurki.
        score = 0.0
        for k in range(first, len(self.faces)):
            idx = self.faces[k][0]
            c = sum((self.verts[q] for q in idx), Vector()) / 4.0
            ring_i = (k - first) // (n if closed else n - 1)
            axis = sum((self.verts[q] for q in ids[ring_i] + ids[ring_i + 1]), Vector()) / (2 * n)
            nrm = (self.verts[idx[1]] - self.verts[idx[0]]).cross(self.verts[idx[3]] - self.verts[idx[0]])
            score += nrm.dot(c - axis)
        flip = score < 0.0
        if flip:
            for k in range(first, len(self.faces)):
                idx, c, m, uvs = self.faces[k]
                self.faces[k] = (idx[::-1], c, m, uvs[::-1])
        for cap, ring_ids, ring, order in ((cap0, ids[0], rings[0], False), (cap1, ids[-1], rings[-1], True)):
            if not cap:
                continue
            centre = sum((Vector(p) for p in ring), Vector()) / n
            other = sum((Vector(p) for p in (rings[1] if ring_ids is ids[0] else rings[-2])), Vector()) / n
            out = centre - other
            tip = self.v(centre + out.normalized() * 0.006, wfn, part)
            for i in range(n):
                j = (i + 1) % n
                tri = [ring_ids[i], ring_ids[j], tip]
                nrm = (self.verts[tri[1]] - self.verts[tri[0]]).cross(self.verts[tri[2]] - self.verts[tri[0]])
                if nrm.dot(out) < 0.0:
                    tri.reverse()
                self.f(tri, col(centre) if callable(col) else col, mat)
        return ids

    def strap(self, pts: list, width: float, thick: float, normal_fn, wfn, col, part=GEAR, mat=CLOTH, sub=4):
        """Pas/rzemień po powierzchni: łamana zagęszczona, spłaszczony przekrój czworokątny."""
        sub = max(1, (sub + 1) // 2)
        dense = []
        for a, b in zip(pts, pts[1:]):
            for s in range(sub):
                dense.append(Vector(a).lerp(Vector(b), s / sub))
        dense.append(Vector(pts[-1]))
        rings = []
        for i, p in enumerate(dense):
            d = (dense[min(i + 1, len(dense) - 1)] - dense[max(i - 1, 0)]).normalized()
            n = normal_fn(p)
            n = (n - d * n.dot(d)).normalized()
            s = d.cross(n).normalized()
            w, t = max(width, 0.012) * 0.5, max(thick, 0.012) * 0.5  # relief w bryle, nie wstążka
            if width >= 0.018:  # fazowane brzegi: pas ma grubość i łapie światło na krawędziach
                rings.append([p + s * w, p + s * w * 0.72 + n * t, p - s * w * 0.72 + n * t, p - s * w, p - n * t * 0.6])
            else:
                rings.append([p + s * w, p + n * t, p - s * w, p - n * t])
        self.loft(rings, wfn, col, part, mat, cap0=True, cap1=True, seam=0.75)

    def blob(self, centre, size, wfn, col, part=GEAR, mat=CLOTH, sides=8, power=0.6, rot: Matrix = None):
        """Zaokrąglona bryła (sakwa, klamra): pierścienie superelipsy wzdłuż osi Z."""
        c = Vector(centre)
        rot = rot or Matrix.Identity(3)
        sx, sy, sz = (s * 0.5 for s in size)
        rings = []
        for zf, k in ((-1.0, 0.75), (-0.72, 1.0), (0.72, 1.0), (1.0, 0.75)):
            ring = []
            for i in range(sides):
                a = math.tau * (i + 0.5) / sides
                ca, sa = math.cos(a), math.sin(a)
                x = math.copysign(abs(ca) ** power, ca) * sx * k
                y = math.copysign(abs(sa) ** power, sa) * sy * k
                ring.append(c + rot @ Vector((x, y, zf * sz)))
            rings.append(ring)
        self.loft(rings, wfn, col, part, mat, cap0=True, cap1=True, seam=0.25)

    def cone(self, base, tip, radius, wfn, col, part=GEAR, mat=METAL, sides=5):
        base, tip = Vector(base), Vector(tip)
        d = (tip - base).normalized()
        u = d.orthogonal().normalized()
        v = d.cross(u)
        ring = [base + (u * math.cos(math.tau * i / sides) + v * math.sin(math.tau * i / sides)) * radius
                for i in range(sides)]
        ids = [self.v(p, wfn, part) for p in ring]
        t = self.v(tip, wfn, part)
        for i in range(sides):
            self.f([ids[i], ids[(i + 1) % sides], t], col, mat)

    def stud(self, pos, normal, r, wfn, col="iron", spike=0.6):
        """Nity, ćwieki: bez geometrii (bryła z jednej gliny); detal niosą tekstury."""

    def stitches(self, pts: list, normal_fn, wfn, step=0.028, col="thread", part=GEAR):
        """Szwy są w teksturach (normalna), nie w geometrii."""

    def rivets(self, pts: list, normal_fn, wfn, r=0.007, col="iron"):
        for p in pts:
            self.stud(Vector(p), normal_fn(Vector(p)), r, wfn, col, 0.8)

    def buckle(self, centre, normal, w: float, h: float, wfn, col="bronze"):
        """Klamra: płaska, fazowana płytka na pasie."""
        c, n = Vector(centre), Vector(normal).normalized()
        u = Vector((0, 0, 1)) - n * n.z
        u.normalize()
        self.strap([c + u * h * 0.4, c - u * h * 0.4], w, 0.014, lambda p: n, wfn, col, mat=METAL, sub=1)

    def fringe(self, ids: list, col: str, wfn, part, drop=0.05, closed=False):
        """Postrzępione nitki pod brzegiem (alpha scissor): czworokąt na każdy odcinek łamanej wierzchołków."""
        pts = [self.verts[i].copy() for i in ids]
        if closed:
            pts.append(pts[0])
        colour = over_texture(rgb(col), "M_Fringe")
        u = 0.0
        for a, b in zip(pts, pts[1:]):
            step = (b - a).length / 0.16
            quad = [a + Vector((0, 0, 0.006)), b + Vector((0, 0, 0.006)), b - Vector((0, 0, drop)), a - Vector((0, 0, drop))]
            new = [self.v(q, wfn, part) for q in quad]
            self.faces.append((new, colour, "M_Fringe", [(u, 0.98), (u + step, 0.98), (u + step, 0.02), (u, 0.02)]))
            self.hard.append(False)
            u += step

    def to_object(self, name: str, arm, make_mat):
        me = bpy.data.meshes.new(name)
        me.from_pydata([tuple(p) for p in self.verts], [], [f[0] for f in self.faces])
        used = {f[2] for f in self.faces}
        if any(m.startswith("M_Face") for m in used):
            used |= {"M_Skin_" + self.face} | ({"M_Skin_stubble"} if self.face == "thug" else set())
        slots = [CLOTH, METAL] + sorted(used - {CLOTH, METAL})
        for slot in slots:
            me.materials.append(make_mat(slot))
        col = me.color_attributes.new("Col", "BYTE_COLOR", "CORNER")
        uv = me.uv_layers.new(name="UVMap")
        part_uv = me.uv_layers.new(name="Part")
        wear = []
        for p in self.verts:
            n = noise.noise(p * 23.0) * 0.10 + noise.noise(p * 7.0) * 0.09
            mud = smooth01((0.45 - p.z) / 0.45) * 0.22
            wear.append(1.0 + n - mud)
        me.update()
        for poly, (idx, base, mat, uvs) in zip(me.polygons, self.faces):
            poly.material_index = slots.index(mat)
            poly.use_smooth = True
            if mat.startswith("M_Face"):
                # Rysunek twarzy rzutowany od przodu; boki, tył i szyja próbkują gładką skórę z marginesu.
                nose = abs(poly.center.x) < 0.02 and poly.center.y < -0.085 and 1.64 < poly.center.z < 1.72
                front = (nose or poly.normal.y < -0.2) and poly.center.z > FACE_Z0 + 0.012
                pts0 = [self.verts[me.loops[li].vertex_index] for li in poly.loop_indices]
                # Tylko to, co mieści się w kwadracie rysunku twarzy.
                front = front and all(abs(q.x) < FACE_SIZE * 0.495 and FACE_Z0 < q.z < FACE_Z0 + FACE_SIZE for q in pts0)
                pts = [self.verts[me.loops[li].vertex_index] for li in poly.loop_indices]
                if front:
                    uvs = [(q.x / FACE_SIZE + 0.5, (q.z - FACE_Z0) / FACE_SIZE) for q in pts]
                else:
                    neck = poly.center.z < 1.625 and poly.center.y < 0.02
                    mat = "M_Skin_stubble" if neck and self.face == "thug" else "M_Skin_" + self.face
                    poly.material_index = slots.index(mat)
                    base = over_texture(hex_rgb(SKINS[self.face]), mat)
                    uvs = box_uv(pts)
            for li, corner_uv in zip(poly.loop_indices, uvs):
                vi = me.loops[li].vertex_index
                k = wear[vi]
                # Kurz i błoto: buty i doły ubrania brązowieją.
                z = self.verts[vi].z
                if mat.startswith("M_Face"):
                    k = 1.0
                elif mat.startswith("M_Skin"):
                    # Łagodna zmienność i cień pod brodą (przejście twarz-szyja).
                    q = self.verts[vi]
                    k = 1.0 + noise.noise(q * 31.0) * 0.06
                    if q.y < 0.02:
                        k *= 1.0 - 0.10 * smooth01(1.0 - abs(q.z - 1.565) / 0.055)
                dust = smooth01((0.55 - z) / 0.5) * clamp01(0.55 + noise.noise(self.verts[vi] * 11.0))
                tint = (1.0, 1.0 - 0.12 * dust, 1.0 - 0.28 * dust)
                if isinstance(base, list):  # ulepiona siatka: barwa osobno na narożnik
                    base_c = base[list(poly.loop_indices).index(li)]
                else:
                    base_c = base
                col.data[li].color_srgb = (clamp01(base_c[0] * k * tint[0]), clamp01(base_c[1] * k * tint[1]),
                                           clamp01(base_c[2] * k * tint[2]), 1.0)
                uv.data[li].uv = corner_uv
                part_uv.data[li].uv = ((self.parts[vi] + 0.5) / 8.0, 0.5)
        me.color_attributes.active_color = col
        # Ostre zostają tylko naprawdę ostre krawędzie (szpice, denka).
        me.set_sharp_from_angle(angle=math.radians(100.0))
        # Twarde płyty: wyraźne krawędzie (fazy łapią światło).
        if any(self.hard):
            faces_of = {}
            for poly in me.polygons:
                if self.hard[poly.index]:
                    for key in poly.edge_keys:
                        faces_of.setdefault(key, []).append(poly.normal.copy())
            sharp = me.attributes.get("sharp_edge") or me.attributes.new("sharp_edge", "BOOLEAN", "EDGE")
            for edge in me.edges:
                pair = faces_of.get(edge.key)
                if pair and len(pair) == 2 and pair[0].angle(pair[1], 0.0) > math.radians(42.0):
                    sharp.data[edge.index].value = True
        obj = bpy.data.objects.new(name, me)
        bpy.context.scene.collection.objects.link(obj)
        groups = {}
        for i, w in enumerate(self.weights):
            top = sorted(w.items(), key=lambda kv: -kv[1])[:4]
            total = sum(v for _, v in top)
            for bone, val in top:
                if val / total < 0.001:
                    continue
                if bone not in groups:
                    groups[bone] = obj.vertex_groups.new(name=bone)
                groups[bone].add([i], val / total, "REPLACE")
        obj.parent = arm
        mod = obj.modifiers.new("Armature", "ARMATURE")
        mod.object = arm
        return obj


# --- kształty ciała -------------------------------------------------------------------------------

def interp(table: list, z: float) -> list:
    """Interpolacja wierszy (klucz, v1, v2, ...) rosnących po kluczu."""
    if z <= table[0][0]:
        return list(table[0][1:])
    for a, b in zip(table, table[1:]):
        if z <= b[0]:
            k = (z - a[0]) / (b[0] - a[0])
            return [x + (y - x) * k for x, y in zip(a[1:], b[1:])]
    return list(table[-1][1:])


def ring_z(z, rx, ry, cy, n, cx=0.0, power=1.0, a0=0.0, a1=math.tau):
    """Pierścień poziomy. Kąt 0 = przód (-Y), 90° = lewa strona (+X). Łuk otwarty, gdy a1-a0 < 360°."""
    closed = a1 - a0 >= math.tau - 1e-6
    out = []
    for i in range(n):
        a = a0 + (a1 - a0) * i / (n if closed else n - 1)
        s, c = math.sin(a), math.cos(a)
        out.append(Vector((cx + rx * math.copysign(abs(s) ** power, s), cy - ry * math.copysign(abs(c) ** power, c), z)))
    return out


def surf(table, z, a, grow=0.0, power=0.85) -> Vector:
    """Punkt na powierzchni bryły opisanej tabelą (z, rx, ry, cy)."""
    rx, ry, cy = interp(table, z)
    s, c = math.sin(a), math.cos(a)
    return Vector(((rx + grow) * math.copysign(abs(s) ** power, s), cy - (ry + grow) * math.copysign(abs(c) ** power, c), z))


def surf_normal(table):
    def fn(p: Vector) -> Vector:
        rx, ry, cy = interp(table, p.z)
        return Vector((p.x / (rx * rx), (p.y - cy) / (ry * ry), 0.0)).normalized()
    return fn


TORSO = [(0.88, 0.140, 0.098, 0.012), (0.95, 0.158, 0.112, 0.014), (1.05, 0.134, 0.101, 0.012),
         (1.15, 0.137, 0.102, 0.008), (1.26, 0.160, 0.115, 0.004), (1.36, 0.180, 0.126, 0.006),
         (1.44, 0.184, 0.112, 0.018), (1.49, 0.142, 0.092, 0.022), (1.53, 0.066, 0.064, 0.012)]

TORSO_THUG = [(0.88, 0.170, 0.125, 0.008), (0.95, 0.196, 0.148, 0.004), (1.05, 0.190, 0.146, -0.002),
              (1.15, 0.198, 0.150, -0.004), (1.26, 0.222, 0.156, 0.000), (1.36, 0.248, 0.164, 0.006),
              (1.44, 0.256, 0.142, 0.018), (1.50, 0.196, 0.112, 0.024), (1.545, 0.090, 0.082, 0.014)]

HEAD_T = [(1.578, 0.030, 0.034, -0.052), (1.598, 0.058, 0.068, -0.028), (1.628, 0.071, 0.087, -0.014),
          (1.663, 0.077, 0.096, -0.006), (1.700, 0.079, 0.099, -0.003), (1.737, 0.080, 0.100, 0.000),
          (1.775, 0.073, 0.092, 0.003), (1.806, 0.055, 0.070, 0.005), (1.826, 0.022, 0.028, 0.005)]


def head_table(wide: float, jaw: float) -> list:
    return [(z, rx * wide * (jaw if z < 1.66 else 1.0), ry * wide, cy) for z, rx, ry, cy in HEAD_T]


def add_torso(m: Mesh, table, col, z0=0.90, sides=22, steps=15):
    z1 = table[-1][0]
    rings = []
    for i in range(steps + 1):
        z = z0 + (z1 - z0) * i / steps
        rx, ry, cy = interp(table, z)
        rings.append(ring_z(z, rx, ry, cy, sides, power=0.85))
    m.loft(rings, w_torso, col, cap0=True)


def add_head(m: Mesh, skin: str, wide=1.0, jaw=1.0, neck_r=0.052, nose=1.0, stubble=False, bald=True):
    t = head_table(wide, jaw)

    def col(c):
        if stubble and c.z < 1.652 and c.y < 0.03:
            return "stubble"
        if not bald and (c.z > 1.765 or (c.y > 0.015 and c.z > 1.64)):
            return "hair"
        return skin

    rings = []
    for i in range(14):
        z = 1.578 + (1.826 - 1.578) * i / 13
        rx, ry, cy = interp(t, z)
        rings.append(ring_z(z, rx, ry, cy, 18))
    m.loft(rings, W_HEAD, col, HEAD, cap0=True, cap1=True)
    # Szyja.
    neck = [ring_z(z, neck_r * k, neck_r * k, cy, 12) for z, k, cy in
            ((1.47, 1.3, 0.018), (1.51, 1.05, 0.012), (1.55, 1.0, 0.004), (1.60, 1.0, -0.002), (1.64, 0.9, 0.0))]
    m.loft(neck, w_torso, skin, HEAD)

    def front(z, x=0.0):
        rx, ry, cy = interp(t, z)
        return cy - ry * math.sqrt(max(0.0, 1.0 - (x / rx) ** 2))

    # Nos.
    bridge = Vector((0.0, front(1.708) - 0.001, 1.708))
    tip = Vector((0.0, front(1.665) - 0.022 * nose, 1.664))
    under = Vector((0.0, front(1.648) + 0.001, 1.650))
    nl = Vector((0.017 * nose, front(1.66) + 0.004, 1.660))
    nr = Vector((-nl.x, nl.y, nl.z))
    ids = [m.v(p, W_HEAD, HEAD) for p in (bridge, tip, under, nl, nr)]
    b, tp, u, lft, rgt = ids
    for tri in ([b, lft, tp], [b, tp, rgt], [tp, lft, u], [tp, u, rgt]):
        m.f(tri, skin)
    for s in (1.0, -1.0):
        # Ucho.
        rx = interp(t, 1.685)[0]
        m.blob(((rx + 0.004) * s, 0.008, 1.683), (0.016, 0.030, 0.048), W_HEAD, skin, HEAD, sides=8)
    return t


def arm_rings(profile: list, side: int, sides=11, wrinkle=0.0, seed=0.0):
    rings = []
    for x, r in profile:
        cy = 0.040 + 0.026 * smooth01((x - 0.13) / 0.12)
        ring = []
        for i in range(sides):
            a = math.tau * i / sides
            k = 1.0 + wrinkle * noise.noise(Vector((x * 40.0 + seed, a * 2.0, side)))
            ring.append(Vector((side * x, cy + math.cos(a) * r * k, 1.441 + math.sin(a) * r * k)))
        rings.append(ring)
    return rings


def add_arms(m: Mesh, profile, col, wrinkle=0.0):
    for s, name in ((1, "L"), (-1, "R")):
        dense = []
        for (xa, ra), (xb, rb) in zip(profile, profile[1:]):
            for k in range(2 if 0.4 < xa < 0.55 else 1):
                dense.append((xa + (xb - xa) * k / 2, ra + (rb - ra) * k / 2))
        dense.append(profile[-1])
        m.loft(arm_rings(dense, s, 12, wrinkle, 3.0), lambda p, n=name: w_arm(p, n), col, cap0=True, seam=0.75)


def add_hands(m: Mesh, bones: dict, palm_col: str, finger_col: str, scale=1.0):
    # Palce i śródręcze grubsze niż szkielet sugeruje: cienkie wyglądały na rękojeści jak patyki.
    for s, name in ((1, "L"), (-1, "R")):
        hand_w = lambda p, n=name: w_arm(p, n)
        palm = []
        for x, ry, rz in ((0.730, 0.030, 0.024), (0.760, 0.038, 0.022), (0.800, 0.047, 0.020), (0.845, 0.050, 0.017),
                          (0.862, 0.046, 0.012)):
            ring = []
            for i in range(10):
                a = math.tau * i / 10
                ring.append(Vector((s * x, 0.062 + math.cos(a) * ry * 1.05 * scale, 1.440 + math.sin(a) * rz * 1.25 * scale)))
            palm.append(ring)
        m.loft(palm, rigid("DEF-hand." + name), palm_col, HAND, cap0=True, cap1=True)
        for finger in ("f_index", "f_middle", "f_ring", "f_pinky", "thumb"):
            segs = [bones["DEF-%s.%02d.%s" % (finger, i, name)] for i in (1, 2, 3)]
            r = (0.0165 if finger == "thumb" else 0.0138) * scale
            pts = [segs[0][0], segs[1][0], segs[2][0], segs[2][1]]
            names = ["DEF-hand." + name] + ["DEF-%s.%02d.%s" % (finger, i, name) for i in (1, 2, 3)]
            d0 = (pts[1] - pts[0]).normalized()
            rings_def = [(pts[0] - d0 * 0.02, r * 1.15, {names[0]: 0.6, names[1]: 0.4}),
                         (pts[0] + d0 * 0.004, r * 1.08, {names[1]: 1.0}),
                         (pts[1], r, {names[1]: 0.5, names[2]: 0.5}),
                         (pts[2], r * 0.92, {names[2]: 0.5, names[3]: 0.5}),
                         (pts[3], r * 0.66, {names[3]: 1.0})]
            prev = None
            u0 = Vector((0, 0, 1))
            for p, rad, w in rings_def:
                u = (u0 - d0 * u0.dot(d0)).normalized()
                v = d0.cross(u)
                ids = [m.v(p + (u * math.cos(math.tau * i / 6) + v * math.sin(math.tau * i / 6)) * rad,
                           lambda _p, wt=w: dict(wt), HAND) for i in range(6)]
                if prev is not None:
                    col = finger_col if (p - pts[2]).length < 0.03 or (p - pts[3]).length < 1e-4 else palm_col
                    for i in range(6):
                        j = (i + 1) % 6
                        m.f([prev[i], prev[j], ids[j], ids[i]], col)
                prev = ids
            tip = m.v(pts[3] + d0 * 0.008, lambda _p, n3=names[3]: {n3: 1.0}, HAND)
            for i in range(6):
                m.f([prev[i], prev[(i + 1) % 6], tip], finger_col)


LEG = [(0.10, 0.042), (0.16, 0.043), (0.25, 0.049), (0.38, 0.061), (0.47, 0.058), (0.53, 0.055), (0.59, 0.059),
       (0.70, 0.072), (0.83, 0.085), (0.93, 0.088), (0.98, 0.080)]


def leg_center(s: int, z: float) -> Vector:
    y = 0.036 + (0.001 - 0.036) * smooth01((z - 0.104) / 0.43) if z < 0.53 else 0.0
    return Vector((s * (0.089 + 0.004 * smooth01((0.3 - z) / 0.3)), y, z))


def leg_ring(s, z, r, n=16, wrinkle=0.0, ry_k=1.04):
    c = leg_center(s, z)
    out = []
    for i in range(n):
        a = math.tau * i / n
        k = 1.0 + wrinkle * noise.noise(Vector((z * 38.0, a * 2.3, s * 3.0)))
        out.append(c + Vector((math.sin(a) * r * k, -math.cos(a) * r * ry_k * k, 0.0)))
    return out


def add_legs(m: Mesh, col: str, scale=1.0, wrinkle=0.16):
    for s, name in ((1, "L"), (-1, "R")):
        rings = []
        for i in range(19):
            z = 0.12 + (0.98 - 0.12) * i / 18
            rings.append(leg_ring(s, z, interp(LEG, z)[0] * scale, 12, wrinkle))
        m.loft(rings, lambda p, n=name: w_leg(p, n), col, cap0=True, cap1=True, seam=0.75 if s > 0 else 0.25)


def add_boots(m: Mesh, col: str, top=0.42, scale=1.0, cuff: str = None, sole="soot", toe_cap: str = None):
    for s, name in ((1, "L"), (-1, "R")):
        wfn = lambda p, n=name: w_leg(p, n)
        rings = []
        for i in range(8):
            z = 0.075 + (top - 0.075) * i / 7
            rings.append(leg_ring(s, z, (interp(LEG, z)[0] + 0.012) * scale, 12, 0.07))
        m.loft(rings, wfn, col, cap1=False, seam=0.75 if s > 0 else 0.25)
        if cuff:
            cr = [leg_ring(s, z, (interp(LEG, z)[0] + 0.012 + add) * scale, 12, 0.05)
                  for z, add in ((top - 0.075, 0.006), (top - 0.06, 0.016), (top - 0.01, 0.014), (top + 0.012, 0.006),
                                 (top - 0.005, -0.008))]
            m.loft(cr, wfn, cuff, seam=0.75 if s > 0 else 0.25)
        # Stopa: przekroje wzdłuż -Y.
        foot = []
        for y, hw, zt in ((0.098, 0.030, 0.075), (0.080, 0.048, 0.120), (0.040, 0.052, 0.145), (-0.010, 0.050, 0.125),
                          (-0.060, 0.052, 0.098), (-0.115, 0.056, 0.078), (-0.170, 0.057, 0.068),
                          (-0.215, 0.050, 0.060), (-0.245, 0.030, 0.046)):
            hw *= scale
            cx = s * 0.093
            ring = []
            for x, z in ((-0.95, 0.004), (-1.0, 0.022), (-0.9, zt * 0.66), (-0.55, zt * 0.95), (0.0, zt * scale),
                         (0.55, zt * 0.95), (0.9, zt * 0.66), (1.0, 0.022), (0.95, 0.004), (0.0, 0.0)):
                ring.append(Vector((cx + x * hw, y, z)))
            foot.append(ring)

        def fcol(c, col=col):
            if c.z < 0.022:
                return sole
            if toe_cap and c.y < -0.13:
                return toe_cap
            return col

        m.loft(foot, wfn, fcol, cap0=True, cap1=True)
        if toe_cap:
            m.strap([(s * 0.093 - 0.056 * scale, -0.13, 0.035), (s * 0.093, -0.13, 0.082 * scale),
                     (s * 0.093 + 0.056 * scale, -0.13, 0.035)], 0.016, 0.01,
                    lambda p, cx=s * 0.093: Vector((p.x - cx, 0.0, p.z - 0.02)).normalized(), wfn, "iron_dark",
                    mat=METAL, sub=3)


def add_laces(m: Mesh, z0: float, z1: float, rows: int, scale=1.0, col="strap"):
    for s, name in ((1, "L"), (-1, "R")):
        wfn = lambda p, n=name: w_leg(p, n)

        def front(z, dx):
            r = (interp(LEG, z)[0] + 0.012) * scale
            c = leg_center(s, z)
            return Vector((c.x + dx, c.y - r * 1.04 * math.sqrt(max(0.0, 1.0 - (dx / r) ** 2)) - 0.004, z))

        step = (z1 - z0) / rows
        for i in range(rows):
            z = z0 + i * step
            for d in (1.0, -1.0):
                m.strap([front(z, -0.026 * d), front(z + step * 0.5, 0.0), front(z + step, 0.026 * d)], 0.009, 0.006,
                        lambda p: Vector((0, -1, 0)), wfn, col, sub=2)


def add_band_leg(m: Mesh, s: int, z: float, width: float, col: str, scale=1.0, grow=0.008, mat=CLOTH):
    name = "L" if s > 0 else "R"
    rings = [leg_ring(s, z + dz, (interp(LEG, z + dz)[0] + g) * scale, 12, 0.0)
             for dz, g in ((-width * 0.5, -0.004), (-width * 0.4, grow), (width * 0.4, grow), (width * 0.5, -0.004))]
    m.loft(rings, lambda p, n=name: w_leg(p, n), col, GEAR, mat, seam=0.75 if s > 0 else 0.25)


def add_band_torso(m: Mesh, table, z: float, width: float, col: str, grow=0.012, part=GEAR, mat=CLOTH, wfn=w_torso):
    rings = []
    for dz, g in ((-width * 0.5, 0.0), (-width * 0.4, grow), (width * 0.4, grow), (width * 0.5, 0.0)):
        rx, ry, cy = interp(table, z + dz)
        rings.append(ring_z(z + dz, rx + g, ry + g, cy, 22, power=0.85))
    m.loft(rings, wfn, col, part, mat)


def add_skirt(m: Mesh, table, z_top, z_bottom, col, grow=0.014, flare=0.04, ragged=0.03, split_front=0.0, hem=None, fringe=None):
    """Poła kurtki / fartuch: stożkowa powłoka od pasa w dół, fałdy, poszarpany brzeg z grubością."""
    n, steps = 40, 9
    phase = m.rng.uniform(0.0, 6.0)
    a0, a1 = split_front, math.tau - split_front
    rings = []
    for i in range(steps + 1):
        k = i / steps
        z = z_top + (z_bottom - z_top) * k
        rx, ry, cy = interp(table, max(z, 0.95))
        g = grow + flare * k
        ring = ring_z(z, rx + g, ry + g, cy, n, power=0.85, a0=a0, a1=a1)
        for j, p in enumerate(ring):
            fold = 1.0 + (0.075 * math.sin(j * 1.13 + phase) + 0.028 * math.sin(j * 2.9 + phase * 2.0)) * smooth01(k * 1.4)
            p.x *= fold
            p.y = cy + (p.y - cy) * fold
            if i == steps:
                p.z += m.rng.uniform(-ragged, ragged)
        rings.append(ring)

    def fcol(c):
        if hem and c.z < z_bottom + (z_top - z_bottom) / steps + 0.01:
            return hem
        return col(math.atan2(c.x, -c.y)) if callable(col) else col

    ids = m.loft(rings, w_skirt, fcol, closed=split_front <= 0.0)
    rim_pts = [m.verts[i].copy() for i in ids[-1]] + ([m.verts[ids[-1][0]].copy()] if split_front <= 0.0 else [])
    add_rim(m, rim_pts, w_skirt, hem or (col(0.0) if callable(col) else col), BODY)
    if fringe:
        m.fringe(ids[-1], fringe, w_skirt, BODY, 0.045, closed=split_front <= 0.0)


def hard_piece(fn):
    """Elementy zbroi: cała część powstaje jako twarda (patrz clay.py)."""
    def build(m, *args, **kw):
        m.hard_flag += 1
        try:
            return fn(m, *args, **kw)
        finally:
            m.hard_flag -= 1
    return build


@hard_piece
def add_bracers(m: Mesh, col: str, x0: float, x1: float, r0: float, r1: float, straps="strap", mat=CLOTH, spikes=0):
    for s, name in ((1, "L"), (-1, "R")):
        wfn = lambda p, n=name: w_arm(p, n)
        prof = [(x0, r0 * 0.9), (x0 + 0.008, r0 + 0.006), (x0 + (x1 - x0) * 0.35, r0), (x0 + (x1 - x0) * 0.68, (r0 + r1) * 0.5),
                (x1 - 0.008, r1 + 0.004), (x1, r1 * 0.88)]
        m.loft(arm_rings(prof, s, 11), wfn, col, GEAR, mat, seam=0.75)
        for f in (0.2, 0.52, 0.82):
            x = x0 + (x1 - x0) * f
            r = r0 + (r1 - r0) * f
            m.loft(arm_rings([(x - 0.011, r - 0.002), (x - 0.008, r + 0.008), (x + 0.008, r + 0.008), (x + 0.011, r - 0.002)],
                             s, 11), wfn, straps, GEAR, seam=0.75)
        for i in range(spikes):
            f = 0.36 + 0.32 * (i % 2)
            x = x0 + (x1 - x0) * f
            r = r0 + (r1 - r0) * f
            a = math.radians(30 + 75 * (i // 2))
            nrm = Vector((0.0, math.cos(a), math.sin(a)))
            base = Vector((s * x, 0.066, 1.441)) + nrm * (r - 0.004)
            m.cone(base, base + nrm * 0.036, 0.013, wfn, "steel")


def add_face_mask(m: Mesh, t: list, col: str, z_top=1.680, drop=0.012):
    n = 22
    rings = []
    zs = [1.568, 1.590, 1.612, 1.636, 1.660, z_top - 0.008, z_top]
    for i, z in enumerate(zs):
        rx, ry, cy = interp(t, max(z, 1.60))
        ring = ring_z(z, rx + 0.009, ry + 0.009, cy, n)
        for p in ring:
            f = clamp01((cy - p.y) / (ry + 0.009))  # 1 = przód
            nose = math.exp(-(p.x / 0.024) ** 2) * f ** 4 * clamp01(1.0 - abs(z - 1.662) / 0.04)
            p.y -= 0.022 * nose
            if i == 0:
                p.z -= drop * f
                p.y += 0.012 * f
            if i >= len(zs) - 2:
                p.z += 0.006 * nose - 0.012 * (1.0 - f)
            p.y -= 0.002 * f * math.sin(z * 260.0)  # fałdy tkaniny
        rings.append(ring)
    m.loft(rings, W_HEAD, col, HEADGEAR)


def add_rim(m: Mesh, pts: list, wfn, col, part=BODY, thick=0.009, mat=CLOTH):
    """Zgrubiony brzeg (lamówka/obrzeże): trójkątny przekrój wzdłuż łamanej, więc tkanina i płyta mają grubość."""
    if len(pts) < 2:
        return
    pts = [Vector(p) for p in pts]
    rings = []
    for i, p in enumerate(pts):
        d = pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]
        d = d.normalized() if d.length > 1e-5 else Vector((1, 0, 0))
        out = Vector((p.x, p.y - 0.02, 0.0))
        out = (out - d * out.dot(d))
        out = out.normalized() if out.length > 1e-5 else d.orthogonal().normalized()
        side = d.cross(out).normalized()
        rings.append([p + out * thick * 0.7, p + side * thick * 0.6, p - out * thick * 0.4, p - side * thick * 0.6])
    m.loft(rings, wfn, col, part, mat, cap0=True, cap1=True, seam=0.5)


def add_capelet(m: Mesh, col: str, z_bottom=1.33, width=1.0, neck=0.085, ragged=0.02, seed=1):
    """Pelerynka na barkach (stożek od szyi przez ramiona)."""
    n = 40
    levels = [(1.555, neck, neck * 0.95, 0.010), (1.530, neck * 1.45, neck * 1.25, 0.018),
              (1.505, 0.180, 0.135, 0.026), (1.480, 0.248, 0.156, 0.032), (1.455, 0.282, 0.166, 0.034),
              (z_bottom, 0.292, 0.176, 0.034)]
    rings = []
    for li, (z, rx, ry, cy) in enumerate(levels):
        ring = ring_z(z, rx * width if li > 1 else rx, ry, cy, n, power=0.9)
        for j, p in enumerate(ring):
            a = math.tau * j / n
            fold = 1.0 + (li / len(levels)) * (0.060 * math.sin(a * 9.0 + seed) + 0.022 * math.sin(a * 17.0 + seed * 3))
            p.x *= fold
            p.y = cy + (p.y - cy) * fold
            if li == len(levels) - 1:
                # Z przodu i z tyłu dłuższy szpic, nad ramionami krótszy.
                p.z += m.rng.uniform(-ragged, ragged) - 0.07 * max(0.0, math.cos(a)) ** 6 - 0.04 * max(0.0, -math.cos(a)) ** 2
        rings.append(ring)
    ids = m.loft(rings, w_cape, col, DRAPE)
    add_rim(m, [m.verts[i].copy() for i in ids[-1] + ids[-1][:1]], w_cape, col, DRAPE, 0.011)
    add_rim(m, [m.verts[i].copy() for i in ids[0] + ids[0][:1]], w_cape, col, DRAPE, 0.014)
    m.fringe(ids[-1], col, w_cape, DRAPE, 0.045, closed=True)


def add_cloak(m: Mesh, col: str, z_bottom: float, half_top=0.19, half_bottom=0.30, tatters=0.06, strips=False):
    """Peleryna na plecach: od łopatek w dół, fałdy i poszarpany dół."""
    n, steps = 27, 18
    phase = m.rng.uniform(0.0, 6.0)
    rings = []
    for i in range(steps + 1):
        k = i / steps
        z = 1.47 + (z_bottom - 1.47) * k
        half = half_top + (half_bottom - half_top) * smooth01(k)
        ring = []
        for j in range(n):
            u = j / (n - 1) * 2.0 - 1.0
            y = interp([(z_bottom, 0.215), (0.75, 0.190), (0.95, 0.168), (1.15, 0.140), (1.30, 0.155), (1.38, 0.178),
                        (1.47, 0.135)], z)[0]
            y -= 0.055 * abs(u) ** 2.2
            y += (0.030 * math.sin(u * 8.5 + phase + k * 1.5) + 0.011 * math.sin(u * 19.0 - k * 3.0)) * smooth01(k * 1.6)
            p = Vector((u * half, y, z))
            if i == steps:
                p.z += m.rng.uniform(-tatters, tatters) + (tatters * 1.4 if strips and j % 3 == 0 else 0.0)
            ring.append(p)
        rings.append(ring)
    ids = m.loft(rings, w_cape, col, CAPE, closed=False)
    for edge in ([r[0] for r in ids], [r[-1] for r in ids], ids[-1]):
        add_rim(m, [m.verts[i].copy() for i in edge], w_cape, col, CAPE, 0.012)
    m.fringe(ids[-1], col, w_cape, CAPE, 0.07)


def add_hood(m: Mesh, t: list, col: str, inner: str, up: bool):
    if not up:
        # Kaptur zsunięty na plecy.
        rings = []
        for z, rx, ry, cy in ((1.548, 0.085, 0.040, 0.075), (1.515, 0.135, 0.075, 0.110), (1.465, 0.130, 0.080, 0.130),
                              (1.405, 0.095, 0.062, 0.140), (1.345, 0.040, 0.030, 0.150)):
            rings.append(ring_z(z, rx, ry, cy, 20))
        m.loft(rings, w_cape, col, DRAPE, cap0=True, cap1=True)
        return
    n = 30
    face = math.radians(56.0)
    levels = [(1.548, 0.016, 0.030), (1.585, 0.030, 0.042), (1.630, 0.036, 0.046), (1.680, 0.038, 0.048),
              (1.725, 0.039, 0.050), (1.762, 0.038, 0.052)]
    rings = []
    edge = []
    for z, g, back in levels:
        rx, ry, cy = interp(t, z)
        ry2 = ry + (g + back) * 0.5
        cy2 = cy + (back - g) * 0.5
        opening = face * (0.55 if z < 1.56 else 1.0)
        ring = ring_z(z, rx + g + 0.006, ry2 + 0.004, cy2, n, a0=opening, a1=math.tau - opening)
        for j, p in enumerate(ring):  # fałdy kaptura
            side = math.sin(math.pi * j / (n - 1))
            p.x *= 1.0 + 0.045 * side * math.sin(j * 1.7 + z * 40.0)
            p.y += 0.006 * side * math.sin(j * 1.1 + z * 70.0)
        rings.append(ring)
        edge.append((ring[0].copy(), ring[-1].copy()))
    m.loft(rings, W_HEAD, col, HEADGEAR, closed=False)
    # Czubek: pełne pierścienie nad czołem, szpic odchylony do tyłu.
    top = []
    for z, g, back, sharpen in ((1.762, 0.038, 0.052, 0.0), (1.797, 0.040, 0.062, 0.004), (1.840, 0.030, 0.070, 0.016),
                                (1.878, 0.004, 0.056, 0.042)):
        rx, ry, cy = interp(t, min(z, 1.806))
        ry2 = ry + (g + back) * 0.5
        cy2 = cy + (back - g) * 0.5 + sharpen
        top.append(ring_z(z, max(rx + g + 0.006, 0.03), ry2 + 0.004, cy2, n))
    m.loft(top, W_HEAD, col, HEADGEAR, cap1=True)
    # Lamówka wokół twarzy (ciemniejsza).
    pts = [e[0] for e in edge] + [ring_z(1.778, 0.070, 0.128, 0.008, 5, a0=0.85, a1=-0.85)[i] for i in range(5)] \
        + [e[1] for e in reversed(edge)]
    m.strap(pts, 0.028, 0.022, lambda p: Vector((p.x, p.y + 0.02, 0.3 * (p.z - 1.66))).normalized(), W_HEAD, inner,
            HEADGEAR, sub=2)


def add_hat(m: Mesh, col: str, band: str):
    n = 24
    brim = []
    for r, dz, lift in ((0.088, 0.010, 0.0), (0.140, -0.002, 0.3), (0.188, -0.008, 0.8), (0.207, -0.006, 1.0),
                        (0.190, -0.020, 0.8), (0.140, -0.016, 0.3), (0.086, -0.008, 0.0)):
        ring = ring_z(1.757 + dz, r, r * 1.08, 0.004, n)
        for j, p in enumerate(ring):
            a = math.tau * j / n
            p.z += lift * (0.022 * math.sin(a) ** 2 - 0.006 * max(0.0, -math.cos(a)) + 0.004 * math.sin(a * 3.0))
        brim.append(ring)
    m.loft(brim, W_HEAD, col, HEADGEAR)
    crown = [ring_z(z, rx, ry, 0.006, n) for z, rx, ry in
             ((1.742, 0.090, 0.111), (1.790, 0.087, 0.107), (1.835, 0.082, 0.097), (1.868, 0.074, 0.086),
              (1.878, 0.052, 0.060), (1.866, 0.020, 0.024))]

    def ccol(c):
        return band if c.z < 1.792 else col

    m.loft(crown, W_HEAD, ccol, HEADGEAR, cap1=True)


def add_studs_grid(m: Mesh, table, zs: list, angles: list, r: float, col="iron", grow=0.004):
    nf = surf_normal(table)
    for z in zs:
        for a in angles:
            p = surf(table, z, math.radians(a), grow)
            m.stud(p, nf(p), r, w_torso, col, 0.75)


def add_cross_straps(m: Mesh, table, col="strap", width=0.038, grow=0.012, buckle="bronze"):
    nf = surf_normal(table)
    for d in (1, -1):
        front = [surf(table, z, math.radians(a) * d, grow) for z, a in
                 ((1.46, -55), (1.40, -36), (1.32, -12), (1.24, 14), (1.16, 36), (1.08, 58))]
        m.strap(front, width, 0.012, nf, w_torso, col, sub=4)
        back = [surf(table, z, math.radians(a) * d, grow) for z, a in
                ((1.46, -125), (1.34, -165), (1.22, -195), (1.08, -238))]
        m.strap(back, width, 0.012, nf, w_torso, col, sub=4)
    p = surf(table, 1.285, 0.0, grow + 0.012)
    m.blob(p, (0.048, 0.018, 0.052), w_torso, buckle, mat=METAL, power=0.35)


@hard_piece
def add_belt(m: Mesh, table, z=1.025, width=0.062, col="leather_dark", buckle="bronze", grow=0.022):
    add_band_torso(m, table, z, width, col, grow, wfn=w_skirt)
    p = surf(table, z, 0.0, grow + 0.008)
    m.blob(p, (0.070, 0.020, width * 1.15), w_skirt, buckle, mat=METAL, power=0.35)
    m.blob(p + Vector((0, -0.010, 0)), (0.030, 0.012, width * 0.55), w_skirt, col, power=0.35)
    # Zwisający koniec pasa.
    m.strap([p + Vector((0.05, -0.002, -0.01)), p + Vector((0.058, -0.012, -0.09)), p + Vector((0.056, -0.016, -0.17))],
            0.034, 0.010, lambda q: Vector((0, -1, 0)), w_skirt, col, sub=3)


def add_pouch(m: Mesh, table, a_deg: float, z=0.97, size=(0.085, 0.052, 0.095), col="leather_mid", grow=0.05):
    a = math.radians(a_deg)
    p = surf(table, z, a, grow)
    rot = Matrix.Rotation(a, 3, "Z")
    m.blob(p, size, w_skirt, col, power=0.45, rot=rot)
    m.blob(p + rot @ Vector((0, -size[1] * 0.42, size[2] * 0.22)), (size[0] * 1.04, size[1] * 0.3, size[2] * 0.46),
           w_skirt, "leather_dark", power=0.45, rot=rot)
    m.stud(p + rot @ Vector((0, -size[1] * 0.6, size[2] * 0.08)), rot @ Vector((0, -1, 0)), 0.009, w_skirt, "bronze")


@hard_piece
def add_knife(m: Mesh, pos: Vector, direction: Vector, wfn, length=0.2, normal=Vector((0, -1, 0))):
    """Nóż w pochwie: pochwa, jelec, rękojeść."""
    d = direction.normalized()
    n = (normal - d * normal.dot(d)).normalized()
    tip = pos + d * length * 0.62
    m.strap([pos, pos + d * length * 0.34, tip], 0.030, 0.018, lambda q: n, wfn, "leather_dark", sub=2)
    m.cone(tip, tip + d * 0.03, 0.012, wfn, "iron_dark")
    s = d.cross(n)
    m.strap([pos - s * 0.026, pos + s * 0.026], 0.014, 0.018, lambda q: n, wfn, "iron", mat=METAL, sub=1)
    m.strap([pos, pos - d * length * 0.34], 0.022, 0.020, lambda q: n, wfn, "strap", sub=2)
    m.blob(pos - d * length * 0.37, (0.026, 0.026, 0.026), wfn, "iron", mat=METAL, sides=6)


@hard_piece
def add_shoulder_guards(m: Mesh, col: str, layers: int, size=1.0, studs="iron", mat=CLOTH):
    for s, name in ((1, "L"), (-1, "R")):
        wfn = lambda p, n=name: w_arm(p, n)
        for i in range(layers):
            x0 = 0.175 + i * 0.052
            r = (0.092 - i * 0.008) * size
            rings = []
            for x, k in ((x0, 0.90), (x0 + 0.012, 1.02), (x0 + 0.045, 1.0), (x0 + 0.072, 0.90)):
                ring = []
                for j in range(8):
                    a = math.radians(-20 + 220 * j / 7)
                    ring.append(Vector((s * x, 0.060 + math.cos(a) * r * k, 1.443 + math.sin(a) * r * k)))
                rings.append(ring)
            m.loft(rings, wfn, col, GEAR, mat, closed=False)
            for a in (50.0, 90.0, 130.0):
                nrm = Vector((0.0, math.cos(math.radians(a)), math.sin(math.radians(a))))
                p = Vector((s * (x0 + 0.044), 0.060, 1.443)) + nrm * r
                m.stud(p, nrm, 0.010, wfn, studs)


def add_hair(m: Mesh, t: list):
    """Włosy pod kapeluszem (tył i boki)."""
    rings = []
    for z, g in ((1.625, 0.004), (1.66, 0.012), (1.70, 0.012), (1.745, 0.008)):
        rx, ry, cy = interp(t, z)
        ring = ring_z(z, rx + g, ry + g, cy, 20, a0=math.radians(95), a1=math.radians(265))
        if z < 1.63:
            for j, p in enumerate(ring):
                p.z += m.rng.uniform(-0.02, 0.012)
        rings.append(ring)
    m.loft(rings, W_HEAD, "hair", HEADGEAR, closed=False)


# --- zdobienia wspólne ----------------------------------------------------------------------------

def torso_line(table, zs_angles: list, grow=0.004) -> list:
    return [surf(table, z, math.radians(a), grow) for z, a in zs_angles]


def hem_stitches(m: Mesh, table, z, a0, a1, grow, col="thread", step=0.03):
    pts = [surf(table, z, math.radians(a0 + (a1 - a0) * i / 16), grow) for i in range(17)]
    m.stitches(pts, surf_normal(table), w_skirt, step, col)


def add_boot_buckles(m: Mesh, zs: list, scale=1.0, rivet=True):
    for s, name in ((1, "L"), (-1, "R")):
        wfn = lambda p, n=name: w_leg(p, n)
        for z in zs:
            r = (interp(LEG, z)[0] + 0.022) * scale
            c = leg_center(s, z)
            a = s * math.radians(55)
            nrm = Vector((math.sin(a), -math.cos(a), 0.0))
            m.buckle(c + Vector((nrm.x * r, nrm.y * r * 1.04, 0.0)), nrm, 0.030, 0.034, wfn, "iron")
            if rivet:
                for da in (-30, 0, 30):
                    b = math.radians(da)
                    n2 = Vector((math.sin(b), -math.cos(b), 0.0))
                    m.stud(c + Vector((n2.x * r, n2.y * r * 1.04, 0.0)), n2, 0.0065, wfn, "iron_dark", 0.8)


def add_elbow_patches(m: Mesh, profile, col: str, x0=0.405, x1=0.475, grow=0.009):
    for s, name in ((1, "L"), (-1, "R")):
        prof = [(x, interp(profile, x)[0] + g) for x, g in ((x0, 0.0), (x0 + 0.01, grow), (x1 - 0.01, grow), (x1, 0.0))]
        m.loft(arm_rings(prof, s, 9), lambda p, n=name: w_arm(p, n), col, GEAR, seam=0.75)


def add_bracer_rivets(m: Mesh, xs: list, r: float, count=3):
    for s, name in ((1, "L"), (-1, "R")):
        wfn = lambda p, n=name: w_arm(p, n)
        for x in xs:
            for i in range(count):
                a = math.radians(20 + 140 * i / max(1, count - 1))
                nrm = Vector((0.0, math.cos(a), math.sin(a)))
                m.stud(Vector((s * x, 0.066, 1.441)) + nrm * r, nrm, 0.0065, wfn, "bronze", 0.8)


@hard_piece
def add_quiver(m: Mesh, table, a_deg: float):
    """Kołczan z bełtami u biodra."""
    hips = rigid("DEF-hips")
    base = surf(table, 0.98, math.radians(a_deg), 0.075)
    out = Vector((base.x, base.y, 0.0)).normalized()
    top = base + Vector((0.0, 0.02, 0.03))
    low = base + out * 0.02 + Vector((0.0, 0.09, -0.24))
    d = (top - low).normalized()
    m.strap([low, top], 0.085, 0.055, lambda q: out, hips, "leather_dark@Patched", sub=1)
    for k in (0.12, 0.88):
        p = low.lerp(top, k)
        m.strap([p - d * 0.014, p + d * 0.014], 0.095, 0.064, lambda q: out, hips, "strap@Woven", sub=1)
    side = d.cross(out).normalized()
    for i in range(5):
        p = top + side * (i - 2) * 0.014 + out * (0.008 * (i % 2))
        e = p + d * (0.11 + 0.012 * (i % 3))
        m.strap([p, e], 0.008, 0.008, lambda q: out, hips, "wood", sub=1)
        m.cone(e - d * 0.045, e + d * 0.012, 0.011, hips, "feather" if i % 2 else "thread", mat=CLOTH, sides=4)


@hard_piece
def add_pauldron(m: Mesh, s: int, col: str, layers=3, size=1.1, edge="edge@Worn", spikes=0):
    """Dodatkowy naramiennik z jednej strony: zachodzące płaty z jasną lamówką i nitami."""
    name = "L" if s > 0 else "R"
    wfn = lambda p, n=name: w_arm(p, n)
    for i in range(layers):
        x0 = 0.150 + i * 0.050
        r = (0.108 - i * 0.008) * size
        rings = []
        for x, k in ((x0, 0.90), (x0 + 0.014, 1.03), (x0 + 0.050, 1.02), (x0 + 0.064, 0.98)):
            rings.append([Vector((s * x, 0.055 + math.cos(a) * r * k, 1.447 + math.sin(a) * r * k))
                          for a in (math.radians(-15 + 210 * j / 8) for j in range(9))])
        m.loft(rings[:3], wfn, col, GEAR, closed=False)
        m.loft(rings[2:], wfn, edge, GEAR, closed=False)
        for ring in (rings[0], rings[-1]):
            add_rim(m, ring, wfn, edge, GEAR, 0.013)
        for a in (35.0, 72.0, 108.0, 145.0):
            nrm = Vector((0.0, math.cos(math.radians(a)), math.sin(math.radians(a))))
            m.stud(Vector((s * (x0 + 0.034), 0.055, 1.447)) + nrm * r, nrm, 0.010, wfn, "iron")
    for i in range(spikes):
        nrm = Vector((0.0, math.cos(math.radians(60 + 30 * i)), math.sin(math.radians(60 + 30 * i))))
        base = Vector((s * 0.185, 0.055, 1.447)) + nrm * (0.108 * size)
        m.cone(base, base + nrm * 0.05 + Vector((s * 0.012, 0, 0)), 0.015, wfn, "steel")


# --- archetypy ------------------------------------------------------------------------------------

ARM = [(0.13, 0.066), (0.20, 0.070), (0.27, 0.060), (0.36, 0.052), (0.45, 0.043), (0.50, 0.049), (0.57, 0.045),
       (0.66, 0.035), (0.738, 0.029)]
ARM_THUG = [(0.13, 0.095), (0.21, 0.114), (0.285, 0.085), (0.355, 0.101), (0.45, 0.062), (0.505, 0.085),
            (0.575, 0.073), (0.66, 0.050), (0.738, 0.040)]


def torso_grow(table, g: float) -> list:
    return [(z, rx + g, ry + g, cy) for z, rx, ry, cy in table]


class Parts:
    """Siatka wspólna i nazwane dodatki (każdy to osobna siatka w glb)."""

    def __init__(self, seed: int, face: str):
        self.seed = seed
        self.meshes = {"Body": Mesh(seed)}
        self.meshes["Body"].face = face

    def acc(self, name: str, leather="Worn") -> Mesh:
        m = Mesh(self.seed + len(self.meshes) * 7)
        m.face = self.meshes["Body"].face
        m.use(leather)
        self.meshes["Acc_" + name] = m
        return m


def add_fur(m: Mesh, table, z_top: float, z_bottom: float, rows: int, per_row: int, length: float, wfn, part=DRAPE):
    """Futrzany kołnierz: rzędy kęp (stożków) zwisających z barków; mocny, poszarpany zarys."""
    for r in range(rows):
        z = z_top + (z_bottom - z_top) * r / max(1, rows - 1)
        rx, ry, cy = interp(table, min(z, 1.50))
        grow = 0.020 + 0.016 * r
        for i in range(per_row):
            a = math.tau * (i + 0.5 * (r % 2)) / per_row
            side = abs(math.sin(a))
            base = Vector(((rx + grow + 0.055 * side * (r > 0)) * math.sin(a), cy - (ry + grow) * math.cos(a),
                           z + 0.012 * side))
            out = Vector((math.sin(a), -math.cos(a), 0.0))
            tip = base + out * (0.020 + m.rng.uniform(0.0, 0.020)) + Vector((0, 0, -length * m.rng.uniform(0.6, 1.3)))
            m.cone(base + Vector((0, 0, 0.012)), tip, m.rng.uniform(0.020, 0.030), wfn,
                   "fur" if (i + r) % 3 else "fur_tip", part, CLOTH, 4)


def build_bandit(bones: dict):
    """Średni, krępy zarys: szeroki kapelusz albo kaptur, płaszcz, półpeleryna, sakwy."""
    import human_base as hb
    p = hb.PRESETS["average"]
    parts = Parts(11, "bandit")
    m = parts.meshes["Body"]
    t = hb.head(m, p, "skin", hair="hair")
    add_hair(m, t)
    add_face_mask(m, t, "olive_dark@Burlap")
    jerkin = hb.torso_table(p, 0.016)
    nf = surf_normal(jerkin)
    m.use("Studded")

    def coat(c):
        if c.y < 0.0 and 1.19 < c.z < 1.43 and abs(c.x) < 0.095:
            return "leather_mid@Quilted"
        if c.z < 1.07 or (1.14 < c.z < 1.36 and abs(c.x) > 0.125):
            return "leather_mid@Patched"
        return "linen" if c.z > 1.47 else "leather"

    hb.torso(m, p, coat, grow=0.013, sides=34, steps=24)
    m.stitches(torso_line(jerkin, [(1.44, -34), (1.30, -37), (1.18, -40), (1.18, 0), (1.18, 40), (1.30, 37), (1.44, 34)], 0.008),
               nf, w_torso)
    m.stitches(torso_line(jerkin, [(1.45, 180), (1.30, 180), (1.12, 180)], 0.008), nf, w_torso)

    def panels(a):
        return "leather_mid@Patched" if int((a + math.pi) / (math.pi / 3.0)) % 2 else "leather"

    add_skirt(m, jerkin, 1.03, 0.76, panels, grow=0.012, flare=0.042, ragged=0.016, split_front=0.16, hem="edge@Worn",
              fringe="linen")
    hem_stitches(m, jerkin, 0.82, 14, 346, 0.052)
    hb.arms(m, p, "linen", grow=0.010, wrinkle=0.20, sides=16)
    add_elbow_patches(m, [(x, hb.arm_radius(p, x, 0.010)) for x in (0.13, 0.405, 0.475, 0.74)], "leather_mid@Patched")
    m.use("Worn")
    add_shoulder_guards(m, "leather_mid", 2, 0.94)
    m.use("Cracked")
    add_bracers(m, "leather", 0.505, 0.728, 0.056, 0.038, straps="strap@Woven")
    add_bracer_rivets(m, [0.515, 0.712], 0.057)
    m.use("Worn")
    hb.hands(m, bones, p, "leather_dark", "skin")
    hb.legs(m, p, "olive", grow=0.007, wrinkle=0.18, sides=16)
    hb.boots(m, p, "leather_mid", top=0.43, cuff="leather_dark@Worn")
    add_laces(m, 0.13, 0.35, 5)
    add_boot_buckles(m, [0.37])
    for s, z, a in ((1, 0.66, 0.35), (-1, 0.52, -0.2), (1, 0.45, 2.6)):
        name = "L" if s > 0 else "R"
        rings = []
        for dz in (-0.045, 0.0, 0.045):
            r = hb.leg_radius(p, z + dz, 0.014)
            c = leg_center(s, z + dz)
            rings.append([c + Vector((math.sin(a + da) * r, -math.cos(a + da) * r * 1.05, 0.0)) for da in (-0.5, -0.17, 0.17, 0.5)])
        m.loft(rings, lambda q, n=name: w_leg(q, n), "olive_dark" if s > 0 else "cloak@Burlap", closed=False)
    add_cross_straps(m, jerkin)
    for a, z in ((-36, 1.40), (36, 1.16)):
        q = surf(jerkin, z, math.radians(a), 0.022)
        m.buckle(q, nf(q), 0.046, 0.040, w_torso)
    add_belt(m, jerkin, col="leather_dark@Woven")
    add_band_torso(m, jerkin, 1.10, 0.026, "strap@Woven", 0.010)
    m.rivets([surf(jerkin, 1.025, math.radians(a), 0.033) for a in (-150, -115, -80, -48, -22, 22, 48, 80, 115, 150)], nf,
             w_skirt, 0.008, "bronze")
    add_studs_grid(m, jerkin, [1.15, 1.215, 1.34, 1.40], [-48, 48], 0.009)
    add_studs_grid(m, jerkin, [1.40, 1.31, 1.22], [-9, 9], 0.008, "bronze")
    mouth = Vector((0.222, -0.03, 1.0))
    d = Vector((0.10, 0.36, -1.0)).normalized()
    side = Vector((1.0, 0.0, 0.10)).normalized()
    hips = rigid("DEF-hips")
    m.strap([mouth + d * 0.082, mouth + d * 0.45, mouth + d * 0.80, mouth + d * 0.885], 0.072, 0.030,
            lambda q: side, hips, "leather_dark", sub=2)
    for k in (0.09, 0.30, 0.86):
        m.strap([mouth + d * (k - 0.014), mouth + d * (k + 0.014)], 0.082, 0.038, lambda q: side, hips, "iron_dark",
                mat=METAL, sub=1)
    m.strap([mouth + d * 0.12, Vector((0.19, -0.03, 1.035))], 0.028, 0.012, lambda q: side, hips, "strap", sub=2)

    a = parts.acc("hat", "Suede")
    add_hat(a, "leather_dark", "strap@Woven")
    for i in range(8):
        ang = math.tau * i / 8
        n = Vector((math.sin(ang), -math.cos(ang), 0.0))
        a.stud(Vector((n.x * 0.090, 0.006 + n.y * 0.111, 1.768)), n, 0.0065, W_HEAD, "bronze", 0.8)
    a = parts.acc("feather")
    quill = [Vector((0.088, -0.01, 1.775)), Vector((0.125, 0.04, 1.85)), Vector((0.135, 0.11, 1.90)), Vector((0.125, 0.17, 1.915))]
    a.strap(quill[:3], 0.030, 0.004, lambda q: Vector((1, 0, 0)), W_HEAD, "feather", HEADGEAR, sub=2)
    a.cone(quill[2], quill[3], 0.012, W_HEAD, "feather", HEADGEAR, CLOTH, 4)
    a = parts.acc("hood_up")
    add_hood(a, t, "cloak", "strap@Woven", up=True)
    a = parts.acc("hood_down")
    add_hood(a, t, "cloak", "strap@Woven", up=False)
    a = parts.acc("capelet")
    add_capelet(a, "cloak", z_bottom=1.40, width=1.06, neck=0.084, ragged=0.022, seed=2)
    a = parts.acc("cloak")
    add_cloak(a, "cloak", 0.52, 0.215, 0.36, 0.055)
    a = parts.acc("pauldron")
    add_pauldron(a, 1, "leather@Studded")
    a = parts.acc("pouches", "Patched")
    add_pouch(a, jerkin, 52.0, 0.955)
    add_pouch(a, jerkin, -48.0, 0.965, (0.072, 0.048, 0.082), "leather_dark")
    add_pouch(a, jerkin, 135.0, 0.96, (0.095, 0.055, 0.09))
    a.use("Worn")
    add_knife(a, surf(jerkin, 1.0, math.radians(-22), 0.052), Vector((-0.12, -0.02, -1.0)), w_skirt, 0.24)
    a = parts.acc("quiver")
    add_quiver(a, jerkin, -112.0)
    hb.hunch(parts, p)
    return parts


def build_rogue(bones: dict):
    """Smukły i pochylony: kaptur z długim szpicem, poszarpana pelerynka, noże."""
    import human_base as hb
    p = hb.PRESETS["lean"]
    parts = Parts(21, "rogue")
    m = parts.meshes["Body"]
    t = hb.head(m, p, "skin", hair="hair")
    add_face_mask(m, t, "soot", z_top=1.682, drop=0.02)
    suit = hb.torso_table(p, 0.010)
    nf = surf_normal(suit)
    m.use("DarkOiled")

    def armour(c):
        if 1.0 < c.z < 1.12:
            return "leather_mid@Woven"
        return "rogue_leather" if 1.0 < c.z < 1.45 else "rogue"

    hb.torso(m, p, armour, grow=0.008, sides=34, steps=24)
    for a in (-22, 22):
        m.stitches(torso_line(suit, [(1.44, a), (1.30, a), (1.14, a)], 0.008), nf, w_torso)
    m.stitches(torso_line(suit, [(1.43, 180), (1.28, 180), (1.13, 180)], 0.008), nf, w_torso)

    def tails(ang):
        return "rogue_leather@Scarred" if int((ang + math.pi) / (math.pi / 4.0)) % 2 else "rogue_leather"

    add_skirt(m, suit, 1.02, 0.80, tails, grow=0.009, flare=0.022, ragged=0.04, split_front=0.34, hem="edge@DarkOiled",
              fringe="rogue")
    hb.arms(m, p, "rogue", grow=0.005, wrinkle=0.14, sides=16)
    m.use("Scarred")
    add_shoulder_guards(m, "leather_dark", 3, 0.82, "iron")
    for s, name in ((1, "L"), (-1, "R")):
        wfn = lambda q, n=name: w_arm(q, n)
        xs = (0.485, 0.50, 0.53, 0.56, 0.60, 0.64, 0.68, 0.715, 0.732)
        m.loft([hb.arm_ring(p, s, x, 0.004 if x in (xs[0], xs[-1]) else 0.011, 14, 0.12) for x in xs], wfn,
               "linen@FrayedWraps", GEAR, seam=0.75)
        for x in (0.505, 0.62, 0.70):
            m.loft([hb.arm_ring(p, s, x + dx, g, 14) for dx, g in ((-0.008, 0.010), (-0.006, 0.017), (0.006, 0.017),
                                                                  (0.008, 0.010))], wfn, "strap@Woven", GEAR)
    add_bracer_rivets(m, [0.505, 0.70], 0.052)
    m.use("DarkOiled")
    hb.hands(m, bones, p, "soot", "skin")
    hb.legs(m, p, "rogue", grow=0.005, wrinkle=0.12, sides=16)
    hb.boots(m, p, "leather_dark", top=0.40, cuff="leather_dark@Worn")
    add_boot_buckles(m, [0.20], 0.96, rivet=False)
    for s, name in ((1, "L"), (-1, "R")):
        rings = [hb.leg_ring(p, s, z, g, 14, 0.08)
                 for z, g in ((0.385, 0.012), (0.40, 0.022), (0.44, 0.019), (0.47, 0.018), (0.53, 0.016), (0.545, 0.006))]
        m.loft(rings, lambda q, n=name: w_leg(q, n), "linen@FrayedWraps", GEAR, seam=0.75 if s > 0 else 0.25)
        rings = [[leg_center(s, z) + Vector((math.sin(a) * r, -math.cos(a) * r * 1.05, 0.0))
                  for a in (math.radians(-65 + 130 * j / 8) for j in range(9))]
                 for z, r in ((z, hb.leg_radius(p, z, g)) for z, g in ((0.66, 0.006), (0.69, 0.017), (0.82, 0.017), (0.85, 0.006)))]
        m.loft(rings, lambda q, n=name: w_leg(q, n), "leather_mid@Quilted", GEAR, closed=False)
    for s in (1, -1):
        for z in (0.67, 0.84):
            add_band_leg(m, s, z, 0.028, "strap@Woven", scale=0.94, grow=0.022)
            q = leg_center(s, z) + Vector((0.0, -(hb.leg_radius(p, z, 0.024)), 0.0))
            m.buckle(q, Vector((0, -1, 0)), 0.032, 0.034, lambda u, n=("L" if s > 0 else "R"): w_leg(u, n), "iron")
    add_cross_straps(m, suit, "leather_dark@Woven", 0.036, 0.012, "iron")
    add_belt(m, suit, 1.02, 0.055, "strap@Woven", "iron", 0.018)
    add_band_torso(m, suit, 1.17, 0.018, "strap@Woven", 0.010)
    m.rivets([surf(suit, 1.02, math.radians(a), 0.029) for a in (-140, -100, -65, -35, 35, 65, 100, 140)], nf, w_skirt, 0.007)
    add_studs_grid(m, suit, [1.22, 1.42], [-50, -28, 28, 50], 0.007, grow=0.010)

    a = parts.acc("hood")
    add_hood(a, t, "rogue", "soot", up=True)
    # Długi, opadający na plecy szpic kaptura.
    a.loft([ring_z(z, rx, ry, cy, 12) for z, rx, ry, cy in
            ((1.845, 0.040, 0.040, 0.070), (1.800, 0.034, 0.030, 0.130), (1.720, 0.022, 0.020, 0.165),
             (1.620, 0.006, 0.006, 0.175))], W_HEAD, "rogue", HEADGEAR, cap1=True)
    a = parts.acc("headband")
    band = [ring_z(z, rx + 0.008, ry + 0.008, cy, 24) for z, (rx, ry, cy) in ((z, interp(t, z)) for z in (1.740, 1.750, 1.772, 1.782))]
    a.loft(band, W_HEAD, "soot", HEADGEAR)
    a.strap([(0.03, 0.105, 1.76), (0.07, 0.135, 1.68), (0.075, 0.15, 1.58)], 0.026, 0.006, lambda q: Vector((0, 1, 0)), W_HEAD,
            "soot", HEADGEAR, sub=2)
    a.stud((0.0, -0.110, 1.762), (0, -1, 0), 0.012, W_HEAD, "bronze")
    a = parts.acc("scarf")
    add_capelet(a, "soot", z_bottom=1.38, width=0.95, neck=0.076, ragged=0.045, seed=5)
    for z, r, dy in ((1.548, 0.082, 0.004), (1.524, 0.104, 0.012)):
        rings = [ring_z(z + dz, r + g, (r + g) * 0.98, dy, 24) for dz, g in ((-0.016, -0.006), (-0.008, 0.010), (0.008, 0.010), (0.016, -0.006))]
        a.loft(rings, w_torso if z < 1.53 else rigid("DEF-neck"), "rogue", DRAPE)
    a = parts.acc("cloak")
    add_cloak(a, "soot", 0.55, 0.19, 0.31, 0.11, strips=True)
    a = parts.acc("knives")
    for k, z in ((-38, 1.385), (-24, 1.345), (-10, 1.305), (26, 1.19), (40, 1.155)):
        q = surf(suit, z, math.radians(k), 0.032)
        add_knife(a, q, Vector((0.45, 0.0, -1.0)), w_torso, 0.12, nf(q))
    a = parts.acc("pouches", "Patched")
    add_pouch(a, suit, 130.0, 0.965, (0.08, 0.048, 0.078), "leather_dark", 0.04)
    add_pouch(a, suit, -118.0, 0.965, (0.066, 0.042, 0.07), "leather_mid", 0.038)
    for k in (58.0, -62.0):
        add_knife(a, surf(suit, 0.99, math.radians(k), 0.046), Vector((0.05 * (1 if k > 0 else -1), -0.1, -1.0)), w_skirt,
                  0.22, nf(surf(suit, 0.99, math.radians(k))))
    a = parts.acc("pauldron", "Scarred")
    add_pauldron(a, -1, "leather_dark@Scarred", 3, 0.95, "edge@DarkOiled")
    a = parts.acc("kneepads", "Scarred")
    for s, name in ((1, "L"), (-1, "R")):
        wfn = lambda q, n=name: w_leg(q, n)
        c = leg_center(s, 0.545)
        a.hard_flag = 1
        a.blob(c + Vector((0.0, -0.064, 0.0)), (0.090, 0.040, 0.095), wfn, "leather_mid", sides=12, power=0.7)
        a.stud(c + Vector((0.0, -0.086, 0.0)), (0, -1, 0), 0.016, wfn, "iron")
    hb.hunch(parts, p)
    return parts


def build_thug(bones: dict):
    """Masywny, szeroki w barkach: futrzany kołnierz, ciężkie naramienniki, żelazo na przedramionach."""
    import human_base as hb
    p = hb.PRESETS["massive"]
    parts = Parts(31, "thug")
    m = parts.meshes["Body"]
    t = hb.head(m, p, "skin")
    m.use("Studded")
    brig = hb.torso_table(p, 0.014)
    nf = surf_normal(brig)

    def vest(c):
        if c.z > 1.485:
            return "leather_dark@Worn"
        if abs(c.x) > 0.19 and c.z < 1.40:
            return "leather@Cracked"
        if c.y > 0.05 and c.z > 1.32:
            return "leather_dark@Scarred"
        return "quilt" if c.z > 1.05 else "leather_dark@Worn"

    hb.torso(m, p, vest, grow=0.012, sides=36, steps=24)
    hb.arms(m, p, "skin", sides=18)
    hb.hands(m, bones, p, "skin", "skin")
    for s in (1, -1):
        name = "L" if s > 0 else "R"
        rings = [[Vector((s * x, 0.045 + math.cos(a) * r, 1.441 + math.sin(a) * r))
                  for a in [math.radians(-15 + 210 * j / 12) for j in range(13)]]
                 for x, r in ((0.150, 0.104), (0.190, 0.119), (0.235, 0.114), (0.262, 0.096))]
        m.loft(rings, lambda q, n=name: w_arm(q, n), "leather_dark", GEAR, closed=False)
        add_rim(m, rings[-1], lambda q, n=name: w_arm(q, n), "leather_dark", GEAR, 0.012)
        for a in (55.0, 90.0, 125.0):
            nrm = Vector((0.0, math.cos(math.radians(a)), math.sin(math.radians(a))))
            m.stud(Vector((s * 0.215, 0.045, 1.441)) + nrm * 0.118, nrm, 0.013, lambda q, n=name: w_arm(q, n))
    add_fur(m, brig, 1.515, 1.43, 3, 30, 0.075, w_cape)
    front = ((1.46, -52), (1.38, -28), (1.29, 0), (1.21, 24), (1.14, 46))
    back = ((1.46, 128), (1.38, 152), (1.29, 180), (1.21, 204), (1.14, 226))
    for d in (1, -1):
        for line in (front, back):
            pts = [surf(brig, z, math.radians(a if d > 0 else -a), 0.022) for z, a in line]
            m.strap(pts, 0.060, 0.016, nf, w_torso, "leather_dark@Studded", sub=4)
            m.stitches([q + nf(q) * 0.006 + Vector((0, 0, 0.026)) for q in pts], nf, w_torso)
            m.rivets([q + nf(q) * 0.008 for q in pts[1:-1]], nf, w_torso, 0.012)
    hub = surf(brig, 1.29, 0.0, 0.036)
    ring = [hub + Vector((math.sin(k) * 0.045, 0.0, math.cos(k) * 0.045)) for k in (math.tau * i / 14 for i in range(15))]
    m.strap(ring, 0.016, 0.014, lambda q: Vector((0, -1, 0)), w_torso, "iron", mat=METAL, sub=1)
    belly = [ring_z(z, rx + g, ry + g, cy, 20, power=0.85, a0=math.radians(-80), a1=math.radians(80))
             for z, g, (rx, ry, cy) in ((z, g, interp(brig, z)) for z, g in
                                        ((1.045, 0.006), (1.065, 0.030), (1.11, 0.036), (1.17, 0.028), (1.19, 0.004)))]
    m.loft(belly, w_torso, "leather_mid@Quilted", GEAR, closed=False)
    hem_stitches(m, torso_grow(brig, 0.032), 1.168, -76, 76, 0.0)
    m.use("Scarred")
    add_skirt(m, brig, 1.02, 0.64, "olive_dark", grow=0.012, flare=0.035, ragged=0.034, fringe="olive_dark")

    def apron(ang):
        return "leather@Cracked" if int((ang + math.pi) / (math.pi / 3.0)) % 2 else "leather@Scarred"

    add_skirt(m, brig, 1.02, 0.78, apron, grow=0.030, flare=0.034, ragged=0.026, split_front=0.30, hem="edge@Scarred")
    m.use("Worn")
    add_belt(m, brig, 1.025, 0.095, "leather_dark", "iron", 0.040)
    add_band_torso(m, brig, 1.092, 0.022, "strap@Woven", 0.016)
    m.rivets([surf(brig, 1.0, math.radians(a), 0.064) for a in (-130, -90, -55, -28, 28, 55, 90, 130, 180)], nf, w_skirt, 0.010,
             "bronze")
    m.use("Scarred")
    m.strap([surf(brig, 1.0, 0.0, 0.075), surf(brig, 0.93, 0.0, 0.082), surf(brig, 0.83, 0.0, 0.092),
             surf(brig, 0.74, 0.0, 0.098)], 0.075, 0.012, lambda q: Vector((0, -1, 0)), w_skirt, "leather_mid", sub=4)
    m.cone(surf(brig, 0.745, 0.0, 0.098), surf(brig, 0.69, 0.0, 0.10), 0.030, w_skirt, "iron")
    m.use("Cracked")
    add_bracers(m, "iron_dark", 0.515, 0.722, 0.080, 0.050, "leather_dark", METAL, spikes=8)
    add_bracer_rivets(m, [0.522, 0.712], 0.079, 4)
    m.use("Worn")
    hb.legs(m, p, "olive_dark", grow=0.008, wrinkle=0.18, sides=16)
    hb.boots(m, p, "leather_dark", top=0.40, cuff="leather_dark@Worn", toe_cap="iron_dark")
    add_boot_buckles(m, [0.33], 1.20)
    for s in (1, -1):
        for z in (0.17, 0.27):
            add_band_leg(m, s, z, 0.030, "strap@Woven", scale=1.20, grow=0.022)

    a = parts.acc("gorget")
    gorget = [ring_z(z, rx, ry, cy, 32, power=0.95) for z, rx, ry, cy in
              ((1.530, 0.100, 0.098, 0.010), (1.546, 0.118, 0.116, 0.010), (1.528, 0.160, 0.152, 0.014),
               (1.498, 0.225, 0.188, 0.014), (1.470, 0.250, 0.196, 0.014), (1.458, 0.232, 0.180, 0.014))]
    a.loft(gorget, w_torso, "iron_dark", DRAPE, METAL)
    add_rim(a, gorget[-2] + gorget[-2][:1], w_torso, "iron", DRAPE, 0.011, METAL)
    for k in (-60, -20, 20, 60):
        r = math.radians(k)
        q = Vector((math.sin(r) * 0.236, 0.014 - math.cos(r) * 0.194, 1.484))
        a.stud(q, Vector((math.sin(r), -math.cos(r), 0.8)), 0.012, w_torso, "iron")
    a = parts.acc("pauldron_l", "Scarred")
    add_pauldron(a, 1, "leather@Scarred", 3, 1.26, "edge@Cracked", spikes=3)
    a = parts.acc("pauldron_r", "Cracked")
    add_pauldron(a, -1, "leather_mid@Cracked", 2, 1.24, "edge@Scarred")
    a = parts.acc("cap", "Cracked")
    cap = [ring_z(z, rx + g, ry + g, cy, 24) for z, g, (rx, ry, cy) in
           ((z, g, interp(t, z)) for z, g in ((1.745, 0.006), (1.772, 0.010), (1.794, 0.010), (1.812, 0.011), (1.828, 0.011)))]
    a.loft(cap[:2], W_HEAD, "iron_dark", HEADGEAR, METAL)
    a.loft(cap[1:], W_HEAD, "leather_dark", HEADGEAR, cap1=True)
    for i in range(10):
        ang = math.tau * i / 10
        rx, ry, cy = interp(t, 1.758)
        n = Vector((math.sin(ang), -math.cos(ang), 0.0))
        a.stud(Vector((n.x * (rx + 0.009), cy + n.y * (ry + 0.009), 1.758)), n, 0.0065, W_HEAD, "iron", 0.8)
    a = parts.acc("hide", "Scarred")
    add_cloak(a, "olive", 0.86, 0.26, 0.33, 0.07)
    a.faces = [(i, c, "M_Fabric_TatteredRags" if mt == "M_Fabric_TunicLinen" else mt, u) for i, c, mt, u in a.faces]
    a = parts.acc("pouches", "Patched")
    add_pouch(a, brig, -58.0, 0.945, (0.11, 0.07, 0.125), "cloak@Burlap", 0.085)
    add_pouch(a, brig, 120.0, 0.96, (0.09, 0.055, 0.095), "leather_mid", 0.072)
    hb.hunch(parts, p)
    return parts


# --- eksport ----------------------------------------------------------------------------------------

def make_material(name: str, preview: bool):
    """preview: rendery kontrolne nakładają teksturę warstwy (w grze robi to shaders/enemy_outfit.gdshader,
    więc do glb trafiają same nazwy slotów, UV i kolory wierzchołków)."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    mat.use_backface_culling = False
    nt = mat.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    bsdf.inputs["Metallic"].default_value = 0.55 if name == METAL else 0.0
    bsdf.inputs["Roughness"].default_value = 0.48 if name == METAL else 0.8
    att = nt.nodes.new("ShaderNodeVertexColor")
    att.layer_name = "Col"
    colour = att.outputs["Color"]
    if preview and name != CLOTH:
        if name.startswith("M_Leather_"):
            path = "assets/textures/leather/leather_%s_albedo.png" % name[10:].lower()
        elif name.startswith("M_Fabric_"):
            path = "assets/textures/fabric/%s_albedo.png" % name[2:].lower()
        elif name.startswith("M_Skin_"):
            path = "assets/textures/fabric/skin_%s_albedo.png" % name[7:]
        elif name.startswith("M_Face_"):
            path = "assets/textures/fabric/face_%s_albedo.png" % name[7:]
        elif name == "M_Fringe":
            path = "assets/textures/fabric/fringe_albedo.png"
        else:
            path = "assets/textures/armor/metal_wroughtiron_albedo.png" if name == METAL else ""

        def multiply(a_out, b_socket_value=None, b_out=None):
            mix = nt.nodes.new("ShaderNodeMix")
            mix.data_type = "RGBA"
            mix.blend_type = "MULTIPLY"
            mix.clamp_result = False
            mix.inputs["Factor"].default_value = 1.0
            nt.links.new(a_out, mix.inputs["A"])
            if b_out is not None:
                nt.links.new(b_out, mix.inputs["B"])
            else:
                mix.inputs["B"].default_value = b_socket_value
            return mix.outputs["Result"]

        boost = LAYERS[name]["boost"]
        colour = multiply(colour, (boost, boost, boost, 1.0))
        if path:
            tex = nt.nodes.new("ShaderNodeTexImage")
            tex.image = bpy.data.images.load(os.path.join(ROOT, path), check_existing=True)
            coords = nt.nodes.new("ShaderNodeUVMap")
            coords.uv_map = "UVMap"
            mapping = nt.nodes.new("ShaderNodeMapping")
            metres = LAYERS[name]["metres"]
            mapping.inputs["Scale"].default_value = (1.0 / metres[0], 1.0 / metres[1], 1.0)
            nt.links.new(coords.outputs["UV"], mapping.inputs["Vector"])
            nt.links.new(mapping.outputs["Vector"], tex.inputs["Vector"])
            colour = multiply(colour, b_out=tex.outputs["Color"])
            if name == "M_Fringe":
                nt.links.new(tex.outputs["Alpha"], bsdf.inputs["Alpha"])
    nt.links.new(colour, bsdf.inputs["Base Color"])
    return mat


def load_rig():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=RIG_PATH)
    arm = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    for o in list(bpy.data.objects):
        if o != arm:
            bpy.data.objects.remove(o, do_unlink=True)
    if arm.animation_data:
        arm.animation_data_clear()
    for a in list(bpy.data.actions):
        bpy.data.actions.remove(a)
    for pb in arm.pose.bones:
        pb.location = (0, 0, 0)
        pb.rotation_quaternion = (1, 0, 0, 0)
        pb.scale = (1, 1, 1)
        pb.custom_shape = None
    bpy.context.view_layer.update()  # bez tego głowy kości w pozie pochodzą jeszcze z ostatniej klatki animacji
    bones = {b.name: (arm.matrix_world @ b.head_local, arm.matrix_world @ b.tail_local) for b in arm.data.bones}
    return arm, bones


BUILDERS = {"bandit": build_bandit, "rogue": build_rogue, "thug": build_thug}


def VARIANTS(kind: str) -> list:
    with open(os.path.join(ROOT, "data/ai_enemies.json"), encoding="utf-8") as f:
        return json.load(f)["appearances"][kind]["variants"]


BUDGET = 14800  # trójkątów na postać (z odłożoną bronią razem ≤ 18 tys.)


def build(kind: str, preview: bool = False, only: int = None):
    arm, bones = load_rig()
    mats = {}

    def mat(n):
        if n not in mats:
            mats[n] = make_material(n, preview)
        return mats[n]

    import clay
    import human_base as hb
    parts = BUILDERS[kind](bones)
    objs = []
    # Każdy wariant to osobna, w całości ulepiona siatka "Var_<n>" (dodatki wtopione w bryłę).
    for i, variant in enumerate(VARIANTS(kind)):
        if only is not None and i != only:
            continue
        names = ["Body"] + ["Acc_" + n for n in variant.get("parts", [])]
        obj = clay.sculpt(parts, names, BUDGET).to_object("Var_%d" % i, arm, mat)
        hb.weather([obj], wear=0.14, seed=float(parts.seed))
        objs.append(obj)
    for o in objs:
        tris = sum(len(p.vertices) - 2 for p in o.data.polygons)
        print("TRIS %s %s %d" % (kind, o.name, tris))
    return arm, objs


def export(kind: str):
    arm, objs = build(kind)
    os.makedirs(OUT_DIR, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT_DIR, kind + ".glb"), export_format="GLB",
                              export_animations=False, export_skins=True, export_yup=True, export_apply=False,
                              export_vertex_color="MATERIAL", export_all_influences=False, export_tangents=True)


def render_sheet(out_dir: str):
    """Rendery kontrolne przód/bok (ortograficzne) w pozie z opuszczonymi rękami."""
    for kind in BUILDERS:
        arm, _objs = build(kind, preview=True, only=0)
        # Ręce w dół (jak na koncepcie).
        for s, sgn in (("L", 1.0), ("R", -1.0)):
            pb = arm.pose.bones["DEF-upper_arm." + s]
            head = pb.head.copy()
            rot = Matrix.Translation(head) @ Matrix.Rotation(sgn * math.radians(68), 4, "Y") @ Matrix.Translation(-head)
            pb.matrix = rot @ pb.matrix
            bpy.context.view_layer.update()
        sc = bpy.context.scene
        cam = bpy.data.cameras.new("c")
        cam.type = "ORTHO"
        cam.ortho_scale = 2.15
        co = bpy.data.objects.new("c", cam)
        sc.collection.objects.link(co)
        sc.camera = co
        sc.render.engine = "BLENDER_EEVEE"
        sc.world = bpy.data.worlds.new("w")
        sc.world.use_nodes = True
        bg = sc.world.node_tree.nodes["Background"]
        bg.inputs["Color"].default_value = (0.09, 0.095, 0.11, 1)
        bg.inputs["Strength"].default_value = 1.0
        for name, energy, rot in (("key", 3.2, (50, 0, -35)), ("fill", 1.3, (65, 0, 60)), ("rim", 2.2, (55, 0, 170))):
            l = bpy.data.lights.new(name, "SUN")
            l.energy = energy
            lo = bpy.data.objects.new(name, l)
            lo.rotation_euler = [math.radians(a) for a in rot]
            sc.collection.objects.link(lo)
        sc.view_settings.view_transform = "Standard"
        sc.render.resolution_x = 560
        sc.render.resolution_y = 900
        for view, loc, rz in (("front", (0, -5, 0.96), 0), ("three", (3.0, -4.0, 0.96), 37), ("side", (5, 0, 0.96), 90),
                              ("back", (0, 5, 0.96), 180)):
            co.location = loc
            co.rotation_euler = (math.radians(90), 0, math.radians(rz))
            sc.render.filepath = os.path.join(out_dir, "%s_%s.png" % (kind, view))
            bpy.ops.render.render(write_still=True)
        # Zbliżenia: twarz i dłoń.
        hand = arm.matrix_world @ arm.pose.bones["DEF-hand.L"].tail
        for view, at, scale, rz in (("head", Vector((0, 0, 1.68)), 0.46, 20), ("hand", hand, 0.30, 70)):
            a = math.radians(rz)
            co.location = at + Vector((math.sin(a) * 4.0, -math.cos(a) * 4.0, 0.0))
            co.rotation_euler = (math.radians(90), 0, a)
            cam.ortho_scale = scale
            sc.render.resolution_x = 460
            sc.render.resolution_y = 460
            sc.render.filepath = os.path.join(out_dir, "%s_%s.png" % (kind, view))
            bpy.ops.render.render(write_still=True)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    if "--render" in argv:
        render_sheet(argv[argv.index("--render") + 1])
        return
    only = argv[argv.index("--only") + 1].split(",") if "--only" in argv else list(BUILDERS)
    for kind in only:
        export(kind)


if __name__ == "__main__":
    # human_base importuje ten moduł pod nazwą pliku: ma to być ta sama instancja, co uruchomiony skrypt.
    sys.modules.setdefault("generate_enemy_archetypes", sys.modules[__name__])
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    main()
