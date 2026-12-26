"""Wężolud (snake-man) dla gry: model użytkownika snake_dlonie.blend (snake.blend + dłonie) + tekstury, szkielet i klipy.

Uruchomienie (oryginał jest tylko czytany, nigdy zapisywany):
    blender -b --factory-startup --python assets/blender/generate_wezoludz.py -- \
        --src /home/bartevsz/snake_dlonie.blend [--out assets/models/monsters] [--blend /poza/projektem/podglad.blend]

Co robi:
  1. bierze części źródła (bez zmiany kształtu): stosuje modyfikatory, domyka dziury, dokłada pętle na ogonie,
     układa zwisający ogon na ziemi, łączy w jedną siatkę i obraca przodem na +Y (w Godot: -Z);
  2. głowę źródła zastępuje własną (wezoludz_glowa.py, wg rysunku; kaptur zostaje źródłowy); maluje od zera albedo, normal i ORM
     (czarna łuska, płyty brzuszne, łeb, wnętrze kaptura, szpony);
  3. buduje szkielet o nazwach kości z umowy (27 kości) i wagi liczone z położenia, żeby łączenia części się
     nie otwierały;
  4. liczy klipy (30 kl./s) własną kinematyką, sprawdza zanurzenie pod ziemię w każdej klatce i zapisuje GLB.

Prędkości klipów ruchu są w SPEEDS i muszą się zgadzać z data/monsters.json -> wezoludz.clips.
"""
import math
import os
import sys

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Quaternion, Vector

sys.path.append(os.path.dirname(os.path.abspath(__file__)))
from mathutils.bvhtree import BVHTree  # noqa: E402
import wezoludz_glowa  # noqa: E402
import wezoludz_chwyt  # noqa: E402
import wezoludz_pancerz  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = "/home/bartevsz/snake_dlonie.blend"
OUT_DIR = os.path.join(ROOT, "assets", "models", "monsters")
HEIGHT = 2.3
GROUND_SRC = -7.08  # miednica co najmniej 0,6 m nad ziemią (test_monster_ragdoll: po resecie stoi)
## Punkt źródła (x), pod którym leży początek układu gry (środek kapsuły).
ORIGIN_X = -0.3
FPS = 30
NT = 14
TAIL = ["Tail%02d" % (i + 1) for i in range(NT)]
## Prędkość, przy której fala ciała w klipie stoi w miejscu względem ziemi (m/s).
SPEEDS = {"walk": 1.7, "run": 4.4, "back": 2.0}

rad = math.radians


# ---------------------------------------------------------------- mały rachunek obrotów (kolumnowo, numpy)


def rx(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[1, 0, 0], [0, c, -s], [0, s, c]], float)


def ry(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]], float)


def rz(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]], float)


def lean(fwd=0.0, yaw=0.0, roll=0.0):
    """Obrót w osiach postaci (stopnie): fwd = pochylenie w przód, yaw = skręt w lewo, roll = przechył w prawo."""
    return rz(rad(yaw)) @ rx(rad(-fwd)) @ ry(rad(roll))


def unit(v):
    return v / max(np.linalg.norm(v), 1e-9)


def frame_from(direction, hint):
    """Baza o osi Y wzdłuż `direction`, a osi X najbliżej prostopadłej do `hint`."""
    y = unit(direction)
    x = unit(np.cross(y, hint))
    return np.stack([x, y, np.cross(x, y)], 1)


def smooth(x, a=0.0, b=1.0):
    t = min(1.0, max(0.0, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)


def key(t, pts):
    """Przebieg przez punkty (czas, wartość) bez przeregulowania (sześcienna monotoniczna); wartości także wektorowe."""
    ts = [p[0] for p in pts]
    vs = [np.asarray(p[1], float) for p in pts]
    if t <= ts[0]:
        return vs[0] * 1.0
    if t >= ts[-1]:
        return vs[-1] * 1.0
    k = max(i for i in range(len(ts)) if ts[i] <= t)
    h = ts[k + 1] - ts[k]
    slope = [(vs[i + 1] - vs[i]) / (ts[i + 1] - ts[i]) for i in range(len(ts) - 1)]

    def tangent(i):
        if i == 0 or i == len(ts) - 1:
            return np.zeros_like(vs[0])
        a, b = slope[i - 1], slope[i]
        same = (a * b) > 0
        return np.where(same, 2 * a * b / np.where(np.abs(a + b) > 1e-12, a + b, 1.0), 0.0)

    m0, m1 = tangent(k), tangent(k + 1)
    u = (t - ts[k]) / h
    return ((2 * u**3 - 3 * u**2 + 1) * vs[k] + (u**3 - 2 * u**2 + u) * h * m0
            + (-2 * u**3 + 3 * u**2) * vs[k + 1] + (u**3 - u**2) * h * m1)


# ---------------------------------------------------------------- model: przygotowanie części
#
# Współrzędne źródła: przód +X, lewo postaci +Y, góra +Z. Kształt z pliku użytkownika zostaje; skrypt stosuje
# modyfikatory, domyka dziury, dokłada pętle na ogonie i ręce nie są ruszane. Ogon, który w źródle zwisa, jest
# układany na ziemi (przekroje bez zmian).

## Części źródła: nazwa obiektu -> numer części (przyrost numeru nic nie znaczy poza wagami i malowaniem).
PARTS = {"Cube": 0, "Cube.002": 1, "Cube.003": 2, "Cylinder": 3, "Cylinder.001": 4, "Sphere.001": 5}
BODY, HEAD, HOOD, ARMS, NECK, PADS, CLAW, PLATE = 0, 1, 2, 3, 4, 5, 6, 7
FACE_Y = wezoludz_glowa.FY  # środek twarzy w osi y
MOUTH = 0.87              # wysokość linii ust
HINGE = (0.15, FACE_Y, 1.0)
PELVIS_Z = -4.6


def swatch_image():
    """Mała tekstura wnętrza paszczy: cztery pasy (podniebienie, dno, kły, język), malowana od zera."""
    n = 64
    rng = np.random.default_rng(7)
    px = np.ones((n, n, 4), np.float32)
    bands = [((0.16, 0.022, 0.028), 0.25), ((0.10, 0.014, 0.020), 0.25), ((0.72, 0.62, 0.43), 0.12), ((0.12, 0.010, 0.022), 0.2)]
    v = np.linspace(0, 1, n)[:, None]
    for i, (c, amp) in enumerate(bands):
        x0, x1 = i * n // 4, (i + 1) * n // 4
        noise = rng.random((n, x1 - x0)) * amp
        shade = (0.55 + 0.45 * v) * (1.0 - noise)
        for k in range(3):
            px[:, x0:x1, k] = c[k] * shade
    img = bpy.data.images.new("paszcza", n, n)
    img.pixels.foreach_set(np.power(px, np.array([1 / 2.2] * 3 + [1.0])).astype(np.float32).ravel())
    img.pack()
    return img


def mouth_material():
    return tex_material("wezoludz_paszcza", swatch_image(), 0.38)


def tex_material(name, img, rough, glow=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    b = nt.nodes["Principled BSDF"]
    t = nt.nodes.new("ShaderNodeTexImage")
    t.image = img
    nt.links.new(t.outputs["Color"], b.inputs["Base Color"])
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = 0.0
    if glow:
        nt.links.new(t.outputs["Color"], b.inputs["Emission Color"])
        b.inputs["Emission Strength"].default_value = glow
    return m


def eye_image():
    """Ślepie gada: bursztynowa tęczówka, pionowa źrenica; brzeg tylko lekko przygaszony (bez obwódki)."""
    w, h = 128, 64
    u, v = np.meshgrid(np.linspace(-1, 1, w), np.linspace(-1, 1, h))
    r = np.sqrt(u * u + (v * 0.8) ** 2)
    rng = np.random.default_rng(11)
    ang = np.arctan2(v, u)
    streak = 0.85 + 0.15 * np.sin(ang * 23 + rng.random() * 6) * np.sin(ang * 7)
    iris = np.stack([1.0 - 0.25 * r, 0.72 - 0.45 * r, 0.06 * np.ones_like(r)], -1) * streak[..., None]
    pupil = np.clip(1.3 - np.sqrt((u / 0.11) ** 2 + (v / 0.85) ** 2), 0, 1) ** 0.3
    iris *= (1.0 - np.clip(pupil * 1.2, 0, 1))[..., None]
    rim = np.clip((np.abs(v) - 0.7) / 0.3, 0, 1)
    iris *= (1.0 - rim * 0.45)[..., None]
    spark = np.exp(-(((u + 0.28) / 0.07) ** 2 + ((v - 0.35) / 0.12) ** 2))
    iris = np.clip(iris + spark[..., None] * 0.8, 0, 1)
    px = np.ones((h, w, 4), np.float32)
    px[..., :3] = iris
    img = bpy.data.images.new("oko", w, h)
    img.pixels.foreach_set(px.ravel())
    img.pack()
    return img


class Spine:
    """Środki przekrojów tułowia i ogona w źródle oraz nowy tor ogona leżącego na ziemi."""

    def __init__(self, me):
        V = np.array([v.co[:] for v in me.vertices])
        E = np.array([e.vertices[:] for e in me.edges])
        a, b = V[E[:, 0]], V[E[:, 1]]
        zmin = V[:, 2].min()
        zs = np.concatenate([np.arange(0.2, zmin + 0.35, -0.3), [zmin + 0.3, zmin]])
        cs = []
        for z in zs[:-1]:
            sel = (a[:, 2] - z) * (b[:, 2] - z) < 0
            t = ((z - a[sel, 2]) / (b[sel, 2] - a[sel, 2]))[:, None]
            p = a[sel] + (b[sel] - a[sel]) * t
            cs.append([(p[:, 0].min() + p[:, 0].max()) / 2, (p[:, 1].min() + p[:, 1].max()) / 2, z])
        cs.append(V[V[:, 2].argmin()].tolist())
        cs = np.array(cs)
        for _ in range(2):  # wygładzenie osi
            cs[1:-1, :2] = (cs[:-2, :2] + 2 * cs[1:-1, :2] + cs[2:, :2]) / 4
        self.cz = cs[::-1, 2]
        self.cx = cs[::-1, 0]
        self.cy = cs[::-1, 1]
        # oś ogona gęsto: s = długość od miednicy
        z = np.linspace(PELVIS_Z, zmin, 400)
        c = np.stack([np.interp(z, self.cz, self.cx), np.interp(z, self.cz, self.cy), z], 1)
        s = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(c, axis=0), axis=1))])
        self.total = float(s[-1])
        self.s = np.linspace(0, self.total, 400)
        self.c = np.stack([np.interp(self.s, s, c[:, k]) for k in range(3)], 1)
        T = np.gradient(self.c, axis=0)
        self.T = T / np.linalg.norm(T, axis=1)[:, None]
        side = np.array([0.0, 1.0, 0.0]) - self.T * self.T[:, 1:2]
        self.side = side / np.linalg.norm(side, axis=1)[:, None]
        self.front = np.cross(self.T, self.side)
        self.new = None

    def center(self, z):
        return np.interp(z, self.cz, self.cx), np.interp(z, self.cz, self.cy)

    def coords(self, P):
        """(s, a, b): długość po osi i odchyłki w bok / w przód dla punktów ogona."""
        s = np.interp(-P[:, 2], -self.c[:, 2], self.s)
        for _ in range(4):
            i = np.clip(np.searchsorted(self.s, s), 0, len(self.s) - 1)
            d = ((P - self.c[i]) * self.T[i]).sum(1)
            s = np.clip(s + d * 0.7, 0, self.total)
        i = np.clip(np.searchsorted(self.s, s), 0, len(self.s) - 1)
        rel = P - self.c[i]
        return s, (rel * self.side[i]).sum(1), (rel * self.front[i]).sum(1)

    def lay(self, P, ground):
        """Układa ogon na ziemi: wierzchołki poniżej miednicy dostają nowe miejsce na nowym torze."""
        sel = P[:, 2] < PELVIS_Z
        s, a, b = self.coords(P[sel])
        # promień od strony brzucha wzdłuż osi (z zapasem i wygładzony)
        bins = np.linspace(0, self.total, 27)
        r = np.array([max([0.0] + list(b[(s >= bins[k] - 0.2) & (s < bins[k] + 0.2)])) for k in range(27)])
        r[-1] = 0.03
        r = np.convolve(np.pad(r, 2, "edge"), np.ones(5) / 5, "valid")
        radius = np.maximum(np.interp(self.s, bins, r), 0.03)
        th0 = math.atan2(-self.T[0, 2], -self.T[0, 0])  # kąt opadania przy miednicy (tył = -x)
        p0 = self.c[0]
        drop_to = p0[2] - (ground + np.interp(2.6, self.s, radius))
        ds = self.s[1]

        def path(sb):
            th = np.array([th0 * (1.0 - smooth(x / sb)) for x in self.s])
            x = p0[0] - np.cumsum(np.cos(th) * ds) + math.cos(th0) * ds
            z = p0[2] - np.cumsum(np.sin(th) * ds) + math.sin(th0) * ds
            return x, z

        lo, hi = 0.5, 7.0
        for _ in range(30):
            mid = (lo + hi) / 2
            if p0[2] - path(mid)[1][-1] > drop_to:
                hi = mid
            else:
                lo = mid
        x, z = path(lo)
        floor = ground + radius
        k = smooth_np(self.s, lo * 0.55, lo)
        z = z * (1 - k) + floor * k
        z = np.maximum(z, floor)
        self.new = np.stack([x, np.full_like(x, p0[1]), z], 1)
        T = np.gradient(self.new, axis=0)
        T /= np.linalg.norm(T, axis=1)[:, None]
        front = np.cross(T, np.array([0.0, 1.0, 0.0]))
        at = np.stack([np.interp(s, self.s, self.new[:, k]) for k in range(3)], 1)
        fr = np.stack([np.interp(s, self.s, front[:, k]) for k in range(3)], 1)
        moved = at + fr * b[:, None]
        moved[:, 1] += a
        out = P.copy()
        out[sel] = moved
        low = out[:, 2] < ground
        out[low, 2] = ground
        print("OGON: długość %.2f, zgięcie %.2f, przyciętych wierzchołków %d" % (self.total, lo, low.sum()))
        return out

    def at(self, s):
        return np.array([np.interp(s, self.s, self.new[:, k]) for k in range(3)])


def smooth_np(x, a=0.0, b=1.0):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def load_part(name):
    """Kopia części z zastosowanymi modyfikatorami, w układzie świata, z domkniętymi dziurami."""
    src = bpy.data.objects[name]
    dg = bpy.context.evaluated_depsgraph_get()
    me = bpy.data.meshes.new_from_object(src.evaluated_get(dg), preserve_all_data_layers=True, depsgraph=dg)
    me.transform(src.matrix_world)
    bm = bmesh.new()
    bm.from_mesh(me)
    if src.matrix_world.determinant() < 0:
        bmesh.ops.reverse_faces(bm, faces=bm.faces)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.002)
    if name == "Cube":  # wewnętrzne denka w pasie (ściany w środku bryły) psuły normalne: ciemna pręga
        bm.normal_update()
        caps = [f for f in bm.faces if -5.0 < f.calc_center_median().z < -3.5 and abs(f.normal.z) > 0.85]
        bmesh.ops.delete(bm, geom=caps, context="FACES_ONLY")
        print("CZĘŚĆ Cube: usunięte ściany wewnętrzne %d, krawędzie >2 ścian %d" % (len(caps), sum(len(e.link_faces) > 2 for e in bm.edges)))
    if name == "Sphere.001":  # fałdka na szczycie każdego naramiennika zostawiała szczelinę: łata od nowa
        bad = {f for e in bm.edges if len(e.link_faces) != 2 for f in e.link_faces}
        bmesh.ops.delete(bm, geom=list(bad), context="FACES_ONLY")
        bmesh.ops.delete(bm, geom=[e for e in bm.edges if not e.link_faces], context="EDGES")
    before = sum(e.is_boundary for e in bm.edges)
    if before:
        bmesh.ops.holes_fill(bm, edges=[e for e in bm.edges if e.is_boundary], sides=0)
    if name == "Sphere.001":  # holes_fill nie bierze tej wygiętej pętli: wachlarz od środka
        left = {e for e in bm.edges if e.is_boundary}
        while left:
            stack, loop = [left.pop()], []
            while stack:
                e = stack.pop()
                loop.append(e)
                for v in e.verts:
                    for o in v.link_edges:
                        if o in left:
                            left.remove(o)
                            stack.append(o)
            verts = {v for e in loop for v in e.verts}
            mid = bm.verts.new(sum((v.co for v in verts), Vector()) / len(verts))
            for e in loop:
                bm.faces.new((e.verts[0], e.verts[1], mid))
    print("CZĘŚĆ %s: dziury (krawędzie brzegu) %d -> %d" % (name, before, sum(e.is_boundary for e in bm.edges)))
    for f in bm.faces:
        f.smooth = True
        if name != "Cylinder":
            f.material_index = 0
        else:  # numer 1 = szpony (materiał „Szpony” w źródle)
            f.material_index = 1 if f.material_index < len(me.materials) and me.materials[f.material_index] and me.materials[f.material_index].name.startswith("Szpony") else 0
    for e in bm.edges:
        e.smooth = True
    if name == "Cube":  # pętle na ogonie i w pasie, żeby zginanie nie łamało siatki (nowe punkty na starych krawędziach)
        for _ in range(2):
            long = [e for e in bm.edges if min(v.co.z for v in e.verts) < -2.0
                    and abs(e.verts[0].co.z - e.verts[1].co.z) > 0.42]
            if not long:
                break
            bmesh.ops.subdivide_edges(bm, edges=long, cuts=1, use_grid_fill=True)
    if name in ("Cube.003", "Sphere.001"):
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
    bm.to_mesh(me)
    bm.free()
    me.validate(clean_customdata=False)
    while me.uv_layers:
        me.uv_layers.remove(me.uv_layers[0])
    me.uv_layers.new(name="UVMap")
    me.materials.clear()
    for a in [a.name for a in me.attributes if a.name in ("sharp_face", "sharp_edge", "custom_normal")]:
        me.attributes.remove(me.attributes[a])
    ob = bpy.data.objects.new("cz_" + name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


# ---------------------------------------------------------------- tekstury (od zera, liczone z położenia na modelu)

TEX = 2048


def _hash(i, j, k=0):
    h = np.sin(i * 127.1 + j * 311.7 + k * 74.7) * 43758.5453
    return h - np.floor(h)


def _noise(P, scale, seed=0):
    q = P / scale
    i = np.floor(q)
    f = q - i
    f = f * f * (3 - 2 * f)
    out = 0.0
    for dx in (0, 1):
        for dy in (0, 1):
            for dz in (0, 1):
                w = (f[:, 0] if dx else 1 - f[:, 0]) * (f[:, 1] if dy else 1 - f[:, 1]) * (f[:, 2] if dz else 1 - f[:, 2])
                out = out + w * _hash(i[:, 0] + dx, i[:, 1] + dy, i[:, 2] + dz + seed)
    return out


def _cells(u, v, period=0):
    """Łuski w układzie „cegiełkowym”: (brzeg 0..1, uniesienie dolnej krawędzi, stępka, losowość łuski)."""
    j0 = np.floor(v / 0.85)
    d1 = np.full(u.shape, 9.0)
    d2 = np.full(u.shape, 9.0)
    bu = np.zeros(u.shape)
    bv = np.zeros(u.shape)
    rnd = np.zeros(u.shape)
    for dj in (-1, 0, 1):
        j = j0 + dj
        off = 0.5 * np.mod(j, 2)
        i0 = np.floor(u - off + 0.5)
        for di in (-1, 0, 1):
            i = i0 + di
            du = u - (i + off)
            dv = v - (j * 0.85 + 0.42)
            d = np.sqrt(du * du + dv * dv * 0.85)
            near = d < d1
            d2 = np.where(near, d1, np.minimum(d2, d))
            bu = np.where(near, du, bu)
            bv = np.where(near, dv, bv)
            rnd = np.where(near, _hash(np.mod(i, period) if period else i, j), rnd)
            d1 = np.where(near, d, d1)
    edge = smooth_np(d2 - d1, 0.0, 0.3)
    return edge, np.clip(0.5 - bv, 0.0, 1.0), np.exp(-(bu / 0.09) ** 2) * smooth_np(-bv, -0.35, 0.2), rnd


def _mix(a, b, t):
    return a + (b - a) * t[:, None]


def _col(c, n):
    return np.broadcast_to(np.array(c, float), (n, 3))


def _scales(u, v, period, size, dark=(0.085, 0.095, 0.105), lite=(0.19, 0.205, 0.20), keel=0.35):
    """Czarna łuska: (kolor, szorstkość, wysokość w jedn. źródła, AO)."""
    edge, rise, k, rnd = _cells(u, v, period)
    n = len(u)
    base = _mix(_col(dark, n), _col(lite, n), np.clip(rnd * 0.55 + rise * 0.35 + k * keel - 0.15, 0, 1))
    base = base * np.where(rnd > 0.86, 1.25, 1.0)[:, None]
    col = _mix(_col((0.022, 0.022, 0.026), n), base, edge)
    rough = 0.62 - edge * (0.28 + 0.08 * rnd)
    h = size * (0.11 * edge * (0.55 + 0.45 * rise) + 0.035 * k * edge)
    return col, rough, h, 0.55 + 0.45 * edge


def _plates(P, v, theta, step):
    """Płyty brzuszne: szerokie poprzeczne pasy rogowe."""
    n = len(v)
    q = (v + 0.10 * theta * theta) / step
    j = np.floor(q)
    f = q - j
    groove = smooth_np(f, 0.0, 0.10) * (1.0 - smooth_np(f, 0.93, 1.0))
    grain = _noise(P, 0.05, 3)
    tone = 0.85 + 0.3 * _hash(j, 3.0) + 0.25 * (_noise(P, 0.3, 5) - 0.5) + 0.12 * (grain - 0.5)
    col = _mix(_col((0.50, 0.41, 0.24), n), _col((0.33, 0.25, 0.14), n), smooth_np(np.abs(theta), 0.35, 1.0)) * tone[:, None]
    col = _mix(_col((0.10, 0.065, 0.035), n), col, groove * (0.55 + 0.45 * smooth_np(f, 0.0, 0.35)))
    rough = 0.55 - groove * 0.17
    h = step * (0.10 * groove * (1.0 - 0.45 * f)) + 0.004 * grain
    return col, rough, h, 0.6 + 0.4 * groove


def _blend(a, b, t):
    return (_mix(a[0], b[0], t), a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t)


def _seg(y, z, a, b):
    """Odległość (y, z) od odcinka i parametr wzdłuż niego."""
    ay, az = a
    by, bz = b
    dy, dz = by - ay, bz - az
    t = np.clip(((y - ay) * dy + (z - az) * dz) / (dy * dy + dz * dz), 0, 1)
    return np.hypot(y - ay - t * dy, z - az - t * dz), t


def shade(P, N, part, spine, kant):
    """Kolor, szorstkość, wysokość i AO dla punktów jednej części. P, N w układzie źródła; `kant`: wezoludz_glowa."""
    n = len(P)
    x, y, z = P[:, 0], P[:, 1], P[:, 2]
    tau = math.tau
    if part == BODY:
        cx, cy = spine.center(z)
        theta = np.arctan2(y - cy, x - cx)
        v = z.copy()
        low = z < PELVIS_Z
        if low.any():
            s, a, b = spine.coords(P[low])
            theta = theta.copy()
            theta[low] = np.arctan2(a, b)
            v[low] = PELVIS_Z - s
        rows = 34
        skin = _scales((theta / tau + 0.5) * rows, v / 0.17, rows, 0.17)
        width = np.interp(z, [-12, -7, -4, -2, -0.6, 0.45], [1.15, 1.05, 0.95, 0.85, 0.55, 0.45])
        width = np.where(low, np.interp(v, [-12, -8, -4.6], [1.2, 1.1, 0.95]), width)
        mask = 1.0 - smooth_np(np.abs(theta) - width, -0.03, 0.03)
        out = _blend(skin, _plates(P, v, theta, 0.25), mask)
        # ciemniejszy grzbiet i rdzawe nakrapiane boki (czytelne z daleka)
        flank = np.exp(-((np.abs(theta) - width - 0.45) / 0.3) ** 2) * (1 - mask) * smooth_np(_noise(P, 0.35, 9), 0.42, 0.7)
        col = _mix(out[0], out[0] * np.array([2.3, 1.6, 0.9]), flank)
        back = smooth_np(np.abs(theta), 2.5, 2.9)
        return col * (1.0 - 0.35 * back)[:, None], out[1], out[2], out[3]
    if part in (ARMS, CLAW):
        side = np.sign(y)
        ax = np.interp(-z, [0, 1.65, 3.2, 4.0], [0.05, 0.15, 0.15, 0.22])
        ay = side * np.interp(-z, [0, 1.65, 3.2, 4.0], [1.95, 2.15, 2.08, 2.07])
        theta = np.arctan2((y - ay) * side, x - ax)
        if part == CLAW:
            t = smooth_np(-z, 4.05, 4.9)
            col = _mix(_col((0.13, 0.085, 0.05), n), _col((0.80, 0.72, 0.52), n), t)
            streak = _noise(P * np.array([6.0, 6.0, 1.0]), 0.12, 2)
            col = col * (0.82 + 0.36 * streak)[:, None]
            return col, np.full(n, 0.28), 0.006 * streak, np.ones(n)
        hand = smooth_np(-z, 3.1, 3.4)
        rows = 26
        u = (theta / tau + 0.5) * rows
        skin = _blend(_scales(u, z / 0.13, rows, 0.13), _scales((theta / tau + 0.5) * 30, z / 0.085, 30, 0.085), hand)
        inner = np.exp(-((theta + 1.57) / 0.75) ** 2)  # strona dłoni do ciała: jasna, miękka skóra
        pale = _mix(skin[0], _col((0.30, 0.22, 0.14), n) * (0.6 + 0.4 * skin[3])[:, None], inner * (0.45 + 0.4 * hand))
        knuckle = hand * np.exp(-((-z - 3.95) / 0.09) ** 2) * (1 - inner)
        pale = _mix(pale, _col((0.33, 0.28, 0.20), n), knuckle * 0.7)
        base = smooth_np(-z, 4.55, 4.8)  # opuszki ciemnieją przy szponach
        return _mix(pale, _col((0.07, 0.05, 0.035), n), base * 0.8), skin[1], skin[2] + 0.02 * knuckle, skin[3]
    if part == PADS:
        cy = np.sign(y) * 1.70
        dx, dy, dz = x + 0.05, (y - cy) * np.sign(y), z + 0.05
        az = np.arctan2(dx, dy)
        el = np.arctan2(dz, np.hypot(dx, dy))
        big = _scales((az / tau + 0.5) * 18, el * 0.9 / 0.25, 18, 0.34, (0.09, 0.09, 0.095), (0.24, 0.22, 0.17), 0.9)
        low = smooth_np(-z, 0.25, 0.6)
        fine = _scales((az / tau + 0.5) * 30, el * 0.9 / 0.14, 30, 0.14)
        return _blend(big, fine, low)
    if part == NECK:
        theta = np.arctan2(y - FACE_Y, x + 0.02)
        skin = _scales((theta / tau + 0.5) * 26, z / 0.09, 26, 0.09)
        mask = 1.0 - smooth_np(np.abs(theta), 0.9, 1.0)
        return _blend(skin, _plates(P, z, theta, 0.13), mask)
    if part == HOOD:
        inside = smooth_np(N[:, 0], 0.0, 0.3)
        skin = _scales(y / 0.16, z / 0.16, 0, 0.16)
        # zewnątrz: dwa jasne poprzeczne pasy
        bands = np.exp(-((z - 0.55 + 0.35 * np.abs(y)) / 0.13) ** 2) + np.exp(-((z + 0.0 + 0.35 * np.abs(y)) / 0.09) ** 2)
        outer = (_mix(skin[0], skin[0] * np.array([1.8, 1.45, 1.0]), np.clip(bands, 0, 1)), skin[1], skin[2], skin[3])
        # wewnątrz: ciemnoczerwona błona z żebrami rozchodzącymi się od karku
        ang = np.arctan2(y - FACE_Y, z + 1.2)
        rib = np.exp(-((np.mod(ang * 9.0 + 0.5, 1.0) - 0.5) / 0.16) ** 2)
        cross = smooth_np(np.mod(z / 0.19 + 0.25 * np.abs(y), 1.0), 0.0, 0.3)
        col = _mix(_col((0.27, 0.045, 0.030), n), _col((0.66, 0.42, 0.15), n), rib * 0.8)
        col = col * (0.62 + 0.38 * cross + 0.3 * (_noise(P, 0.12, 4) - 0.5))[:, None]
        rim = smooth_np(np.hypot((y - FACE_Y) / 1.0, (z - 0.8) / 1.45), 0.74, 0.90)
        membrane = (col, np.full(n, 0.45), 0.045 * rib + 0.012 * cross, 0.75 + 0.25 * cross)
        return _blend(outer, _blend(membrane, skin, rim), inside)
    if part == PLATE:  # wypukła tarcza: jaśniejszy grzbiet, ciemny brzeg
        grain = _noise(P, 0.025, 6)
        edge = smooth_np(kant, 0.3, 1.0)
        col = _mix(_col((0.215, 0.225, 0.205), n), _col((0.045, 0.048, 0.052), n), edge) * (0.82 + 0.36 * grain)[:, None]
        return col, 0.46 + 0.18 * edge, 0.005 * grain, 1.0 - 0.4 * edge
    return _shade_head(P, N)


def _lip(table, x):
    """Wysokość linii paszczy z tabeli przekrojów (kolumna 2 czaszki i żuchwy)."""
    return np.interp(x, [r[0] for r in table], [r[2] for r in table])


def _shade_head(P, N):
    """Łeb: duże płytki na czubku i grzbiecie pyska, średnie na szczęce, drobne wokół oczu i na policzkach."""
    n = len(P)
    x, y, z = P[:, 0], P[:, 1], P[:, 2]
    ay = np.abs(y - FACE_Y)
    ex, ey, ez = wezoludz_glowa.EYE_C
    theta = np.arctan2(y - FACE_Y, z - 1.35) * 0.55
    dark, lite = (0.085, 0.092, 0.098), (0.20, 0.21, 0.19)

    def cells(size, u, v):
        return _scales(u / size, v / size, 0, size, dark, lite)

    out = cells(0.092, theta, x)
    # łuska rośnie ku czubkowi dwoma stopniami z miękką, lekko falującą granicą (bez ostrego poziomego szwu na skroni)
    over = z - np.interp(x, [-0.4, 0.2, 0.5, 0.7, 1.15], [1.80, 1.90, 1.66, 1.38, 1.18]) + 0.022 * np.sin(x * 37 + theta * 23)
    out = _blend(out, cells(0.119, theta, x), smooth_np(over, -0.11, -0.05))
    top = smooth_np(over, 0.01, 0.07)
    out = _blend(out, cells(0.15, theta, x), top)
    d_eye = np.sqrt((x - ex - 0.04) ** 2 + (ay - ey) ** 2 + (z - ez) ** 2)
    cheek = np.sqrt(((x - 0.40) / 1.5) ** 2 + (z - 1.16) ** 2)
    fine = np.maximum(1.0 - smooth_np(d_eye, 0.20, 0.24), (1.0 - smooth_np(cheek, 0.15, 0.19)) * smooth_np(ay, 0.30, 0.36))
    out = _blend(out, cells(0.050, theta, x), fine)
    out = _blend(out, cells(0.110, ay, z), smooth_np(-x + 0.035 * np.sin(z * 31 + ay * 23) + 0.02 * np.sin(z * 67), 0.08, 0.27))  # potylica: łuska rzutowana od tyłu
    up, low = _lip(wezoludz_glowa.SKULL, x), _lip(wezoludz_glowa.JAW, x)
    lips = smooth_np(x, 0.20, 0.32) * np.maximum(smooth_np(z - up, -0.02, 0.0) * (1.0 - smooth_np(z - up, 0.085, 0.10)),
                                                 smooth_np(low - z, -0.02, 0.0) * (1.0 - smooth_np(low - z, 0.085, 0.10)))
    out = _blend(out, cells(0.090, x, z * 0.6 + 0.3), lips)
    under = smooth_np(0.66 - z, -0.015, 0.015)
    out = _blend(out, _plates(P, x, theta, 0.085), under * 0.85)
    col, rough, h, ao = out
    col = col * np.where(under > 0.5, 0.62, 1.0)[:, None]
    q = np.stack([x, ay, z], 1)

    def near_seg(a, b, r):
        a, b = np.array(a), np.array(b)
        d = b - a
        t = np.clip(((q - a) @ d) / (d @ d), 0, 1)
        return np.exp(-(np.linalg.norm(q - a - t[:, None] * d, axis=1) / r) ** 2)

    ridge = near_seg((0.70, 0.13, 1.60), (0.36, 0.60, 1.62), 0.055) + near_seg((0.24, 0.58, 1.31), (0.82, 0.32, 1.135), 0.042)
    col = _mix(col, col * 1.6 + 0.035, np.clip(ridge, 0, 1))
    hollow = near_seg((0.22, 0.57, 1.09), (0.60, 0.44, 1.045), 0.085)
    col = col * (1.0 - 0.68 * hollow)[:, None]
    # powieki i zmarszczki: współśrodkowe fałdy wokół oka, cień tylko w głębi oczodołu
    fold = np.exp(-((np.mod((d_eye + 0.012 * np.sin(z * 31)) / 0.042, 1.0) - 0.5) / 0.13) ** 2)
    fold *= smooth_np(d_eye, 0.10, 0.13) * (1.0 - smooth_np(d_eye, 0.19, 0.25))
    col = col * (1.0 - 0.30 * fold - 0.22 * np.exp(-(d_eye / 0.13) ** 2))[:, None]
    h = h - 0.010 * fold
    # nozdrza: dwie ukośne szczeliny na końcu pyska
    nose = ((ay - 0.125 - 0.45 * (z - 1.11)) / 0.030) ** 2 + ((z - 1.11) / 0.062) ** 2
    col = col * (1.0 + 0.5 * np.exp(-((nose - 2.2) / 0.9) ** 2) * smooth_np(x, 0.98, 1.02))[:, None]  # wałek wokół nozdrza
    nostril = np.exp(-nose ** 2) * smooth_np(x, 1.0, 1.04)
    col = _mix(col, _col((0.004, 0.003, 0.003), n), nostril)
    h = h - 0.035 * nostril
    # brzeg paszczy: cienka, ciemna krawędź warg
    line = smooth_np(x, 0.25, 0.35) * (np.exp(-((z - up) / 0.014) ** 2) + np.exp(-((z - low) / 0.014) ** 2))
    col = col * (1.0 - 0.55 * np.clip(line, 0, 1))[:, None]
    return col, np.clip(rough + 0.07, 0.34, 0.85), h, ao


def paint(me, spine):
    """Rasteryzuje siatkę w UV i maluje albedo, normal i ORM. Zwraca trzy obrazy."""
    me.calc_loop_triangles()
    V = np.array([v.co[:] for v in me.vertices])
    VN = np.array([v.normal[:] for v in me.vertices])
    part_v = np.zeros(len(V), np.int32)
    me.attributes["part"].data.foreach_get("value", part_v)
    uv = np.empty(len(me.loops) * 2)
    me.uv_layers[0].data.foreach_get("uv", uv)
    uv = uv.reshape(-1, 2) * TEX
    owner = np.full((TEX, TEX), -1, np.int32)
    bary = np.zeros((TEX, TEX, 2), np.float32)
    tv = []
    jac = []
    for lt in me.loop_triangles:
        if lt.material_index != 0:
            continue
        a, b, c = (uv[i] for i in lt.loops)
        ids = list(lt.vertices)
        M = np.array([b - a, c - a]).T
        det = M[0, 0] * M[1, 1] - M[0, 1] * M[1, 0]
        if abs(det) < 1e-9:
            continue
        Mi = np.array([[M[1, 1], -M[0, 1]], [-M[1, 0], M[0, 0]]]) / det
        lo = np.floor(np.minimum(np.minimum(a, b), c) - 1).astype(int).clip(0, TEX - 1)
        hi = np.ceil(np.maximum(np.maximum(a, b), c) + 1).astype(int).clip(0, TEX - 1)
        X, Y = np.meshgrid(np.arange(lo[0], hi[0] + 1), np.arange(lo[1], hi[1] + 1))
        rel = np.stack([X + 0.5 - a[0], Y + 0.5 - a[1]])
        w = np.tensordot(Mi, rel, 1)
        eps = 1.2 / max(math.sqrt(abs(det)), 1.0)
        inside = (w[0] >= -eps) & (w[1] >= -eps) & (w[0] + w[1] <= 1 + eps)
        strict = (w[0] >= 0) & (w[1] >= 0) & (w[0] + w[1] <= 1)
        inside &= strict | (owner[Y, X] < 0)
        owner[Y[inside], X[inside]] = len(tv)
        bary[Y[inside], X[inside], 0] = w[0][inside]
        bary[Y[inside], X[inside], 1] = w[1][inside]
        tv.append(ids)
        jac.append(np.array([V[ids[1]] - V[ids[0]], V[ids[2]] - V[ids[0]]]).T @ Mi)  # [dP/dpx, dP/dpy]
    tv = np.array(tv)
    jac = np.array(jac)
    mask = owner >= 0
    tri = owner[mask]
    w1, w2 = bary[mask, 0].astype(float), bary[mask, 1].astype(float)
    ids = tv[tri]
    P = V[ids[:, 0]] * (1 - w1 - w2)[:, None] + V[ids[:, 1]] * w1[:, None] + V[ids[:, 2]] * w2[:, None]
    N = VN[ids[:, 0]] * (1 - w1 - w2)[:, None] + VN[ids[:, 1]] * w1[:, None] + VN[ids[:, 2]] * w2[:, None]
    parts = part_v[ids[:, 0]]
    if "p0" in me.attributes:  # łeb maluje się w układzie sprzed miksu
        raw = np.zeros(len(V) * 3, np.float32)
        me.attributes["p0"].data.foreach_get("vector", raw)
        V0 = raw.reshape(-1, 3).astype(float)
        P0 = V0[ids[:, 0]] * (1 - w1 - w2)[:, None] + V0[ids[:, 1]] * w1[:, None] + V0[ids[:, 2]] * w2[:, None]
        P = np.where(np.isin(parts, (HEAD, PLATE))[:, None], P0, P)
    kant_v = np.zeros(len(V))
    if "kant" in me.attributes:
        raw = np.zeros(len(V), np.float32)
        me.attributes["kant"].data.foreach_get("value", raw)
        kant_v = raw.astype(float)
    kant = kant_v[ids[:, 0]] * (1 - w1 - w2) + kant_v[ids[:, 1]] * w1 + kant_v[ids[:, 2]] * w2
    dpx, dpy = jac[tri, :, 0], jac[tri, :, 1]
    lx = np.maximum(np.linalg.norm(dpx, axis=1), 1e-6)
    ly = np.maximum(np.linalg.norm(dpy, axis=1), 1e-6)
    n = len(P)
    col = np.zeros((n, 3))
    rough = np.zeros(n)
    nm = np.zeros((n, 3))
    ao = np.zeros(n)
    step = 0.008  # krok różnicy w jednostkach źródła
    for part in np.unique(parts):
        idx = np.nonzero(parts == part)[0]
        for k in range(0, len(idx), 200000):
            i = idx[k:k + 200000]
            c, r, h, o = shade(P[i], N[i], int(part), spine, kant[i])
            tx, ty = dpx[i] / lx[i, None], dpy[i] / ly[i, None]
            hx = shade(P[i] + tx * step, N[i], int(part), spine, kant[i])[2]
            hy = shade(P[i] + ty * step, N[i], int(part), spine, kant[i])[2]
            gx = np.clip((hx - h) / step, -1.4, 1.4)
            gy = np.clip((hy - h) / step, -1.4, 1.4)
            v = np.stack([-gx, -gy, np.ones(len(i))], 1)
            nm[i] = v / np.linalg.norm(v, axis=1)[:, None]
            col[i], rough[i], ao[i] = c, r, o
    print("TEKSTURY: pokrycie UV %.0f%%" % (100.0 * mask.mean()))

    def image(name, values, data):
        out = np.zeros((TEX, TEX, 3), np.float32)
        out[mask] = values
        have = mask.copy()
        for _ in range(10):  # margines wokół wysp
            for axis, d in ((0, 1), (0, -1), (1, 1), (1, -1)):
                grow = ~have & np.roll(have, d, axis)
                out[grow] = np.roll(out, d, axis)[grow]
                have |= grow
        out[~have] = (0.5, 0.5, 1.0) if name == "normal" else (0.08, 0.08, 0.09) if name == "albedo" else (1.0, 0.6, 0.0)
        px = np.ones((TEX, TEX, 4), np.float32)
        px[..., :3] = np.clip(out, 0, 1)
        img = bpy.data.images.new(name, TEX, TEX, is_data=data)
        img.pixels.foreach_set(px.ravel())
        img.pack()
        return img

    # rozjaśnione cienie i gładsza łuska: czarne ciało ma być czytelne na ciemnych murach lochu przy pochodniach
    albedo = image("albedo", np.power(np.clip(col, 0, 1), 0.8) * (0.75 + 0.25 * ao)[:, None], False)
    normal = image("normal", nm * 0.5 + 0.5, True)
    orm = image("orm", np.stack([ao, np.clip(rough - 0.05, 0.22, 1.0), np.zeros(n)], 1), True)
    return albedo, normal, orm


def skin_material(albedo, normal, orm):
    m = bpy.data.materials.new("wezoludz_skora")
    m.use_nodes = True
    nt = m.node_tree
    b = nt.nodes["Principled BSDF"]

    def tex(img):
        t = nt.nodes.new("ShaderNodeTexImage")
        t.image = img
        return t.outputs["Color"]

    nt.links.new(tex(albedo), b.inputs["Base Color"])
    nm = nt.nodes.new("ShaderNodeNormalMap")
    nt.links.new(tex(normal), nm.inputs["Color"])
    nt.links.new(nm.outputs["Normal"], b.inputs["Normal"])
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(tex(orm), sep.inputs["Color"])
    nt.links.new(sep.outputs["Green"], b.inputs["Roughness"])
    nt.links.new(sep.outputs["Blue"], b.inputs["Metallic"])
    return m


# ---------------------------------------------------------------- złożenie modelu, szkielet, wagi


def set_attr_int(me, name, values):
    a = me.attributes.get(name) or me.attributes.new(name, "INT", "POINT")
    a.data.foreach_set("value", np.asarray(values, np.int32))


def unwrap(obj, head_boost=1.7):
    """UV tylko dla skóry (materiał 0); wyspy głowy dostają więcej pikseli."""
    me = obj.data
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.context.tool_settings.mesh_select_mode = (False, False, True)
    bpy.ops.mesh.select_all(action="DESELECT")
    bpy.ops.object.mode_set(mode="OBJECT")
    part = np.zeros(len(me.vertices), np.int32)
    me.attributes["part"].data.foreach_get("value", part)
    for p in me.polygons:
        p.select = p.material_index == 0
    for e in me.edges:
        e.select = False
    for v in me.vertices:
        v.select = False
    for p in me.polygons:
        if p.select:
            for i in p.vertices:
                me.vertices[i].select = True
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.uv.smart_project(angle_limit=rad(62), island_margin=0.003, area_weight=0.0)
    bpy.ops.object.mode_set(mode="OBJECT")
    layer = me.uv_layers[0].data
    for p in me.polygons:
        if p.material_index == 0 and part[p.vertices[0]] in (HEAD, PLATE):
            for li in p.loop_indices:
                layer[li].uv = (layer[li].uv[0] * head_boost + 2.0, layer[li].uv[1] * head_boost)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.context.scene.tool_settings.use_uv_select_sync = True
    bpy.ops.uv.pack_islands(margin=0.004, rotate=True)
    bpy.ops.object.mode_set(mode="OBJECT")


def weights(obj, spine):
    """Wagi liczone z położenia w źródle, więc części zachodzące na siebie ruszają się razem (szwy się nie otwierają)."""
    me = obj.data
    V = np.array([v.co[:] for v in me.vertices])
    part = np.zeros(len(V), np.int32)
    me.attributes["part"].data.foreach_get("value", part)
    names = {g.index: g.name for g in obj.vertex_groups}
    cut = [{names[g.group]: g.weight for g in v.groups} for v in me.vertices]
    obj.vertex_groups.clear()
    L = spine.total / NT
    s_all, _a, _b = spine.coords(V)
    out = []
    for i, p in enumerate(V):
        x, y, z = p
        k = part[i]
        w = {}

        def upper(zz):
            a = smooth(zz, PELVIS_Z + 0.1, PELVIS_Z + 1.0)
            b = smooth(zz, -3.2, -2.1)  # pod sztywnym kirysem (od -2.06 w górę) tylko Torso
            c = smooth(zz, 0.25, 0.7)
            return {"Pelvis": 1 - a, "Waist": a * (1 - b), "Torso": a * b * (1 - c), "Neck": a * b * c}

        if k == BODY:
            if z > PELVIS_Z + 0.3:
                w = upper(z)
            else:
                s = s_all[i] if z < PELVIS_Z else PELVIS_Z - z
                if s < L * 0.5:
                    t = smooth(s, -0.35, L * 0.5)
                    w = {n: v * (1 - t) for n, v in upper(z).items()}
                    w["Tail01"] = t
                else:
                    q = min(s / L - 0.5, NT - 1.0)
                    j = int(q)
                    t = q - j
                    w[TAIL[j]] = 1 - t
                    if t > 0:
                        w[TAIL[min(j + 1, NT - 1)]] = w.get(TAIL[min(j + 1, NT - 1)], 0) + t
        elif k in (HEAD, PLATE):
            w = cut[i] or {"Head": 1.0}
        elif k in (NECK, HOOD):
            lo, hi = (0.25, 0.75) if k == NECK else (0.1, 0.65)
            a = smooth(z, lo - 0.1, hi - 0.15)
            b = smooth(z, hi - 0.1, hi + 0.35)
            w = {"Torso": 1 - a, "Neck": a * (1 - b), "Head": a * b}
        elif k in (ARMS, CLAW):
            s = "R" if y < 0 else "L"
            a = smooth(-z, 1.35, 1.95)
            b = smooth(-z, 2.98, 3.38)
            w = {"Arm" + s: 1 - a, "Fore" + s: a * (1 - b), "Hand" + s: a * b}
            if k == CLAW:
                w = {"Hand" + s: 1.0}
        elif k == PADS:
            a = smooth(abs(y), 1.15, 2.05) * (0.6 + 0.4 * smooth(-z, -0.35, 0.35))
            w = {"Torso": 1 - a, "Arm" + ("R" if y < 0 else "L"): a}
        out.append(w)
    groups = {}
    for i, w in enumerate(out):
        tot = sum(w.values())
        for n, v in w.items():
            if v / tot > 0.001:
                if n not in groups:
                    groups[n] = obj.vertex_groups.new(name=n)
                groups[n].add([i], v / tot, "REPLACE")


## Kości w układzie źródła: nazwa -> (głowa, ogon, rodzic).
def bone_table(spine):
    t = {"Pelvis": ((-0.42, 0, PELVIS_Z), (-0.42, 0, -3.8), None),
         "Waist": ((-0.42, 0, PELVIS_Z), (-0.05, 0, -2.2), "Pelvis"),
         "Torso": ((-0.05, 0, -2.2), (-0.02, 0, 0.25), "Waist"),
         "Neck": ((-0.02, 0, 0.25), (0.0, FACE_Y, 0.8), "Torso"),
         "Head": ((0.0, FACE_Y, 0.8), (0.0, FACE_Y, 2.3), "Neck"),
         "Jaw": (wezoludz_glowa.warp(HINGE), wezoludz_glowa.warp((0.66, FACE_Y, 0.72)), "Head"),
         "Tongue": (wezoludz_glowa.warp((0.32, FACE_Y, MOUTH - 0.008)),
                    wezoludz_glowa.warp((0.62, FACE_Y, MOUTH - 0.008)), "Jaw")}
    for s, sg in (("R", -1.0), ("L", 1.0)):
        t["Arm" + s] = ((0.0, sg * 1.82, 0.0), (0.15, sg * 2.15, -1.65), "Torso")
        t["Fore" + s] = ((0.15, sg * 2.15, -1.65), (0.15, sg * 2.08, -3.2), "Arm" + s)
        t["Hand" + s] = ((0.15, sg * 2.08, -3.2), (0.22, sg * 2.07, -4.0), "Fore" + s)
    L = spine.total / NT
    for i, n in enumerate(TAIL):
        t[n] = (tuple(spine.at(i * L)), tuple(spine.at((i + 1) * L)), TAIL[i - 1] if i else "Pelvis")
    return t


def prepare(src):
    """Wczytuje źródło (tylko odczyt) i zwraca (siatka, szkielet, przekształcenie) w układzie gry."""
    bpy.ops.wm.open_mainfile(filepath=src, load_ui=False)
    originals = list(bpy.data.objects)
    parts = {PARTS[n]: load_part(n) for n in PARTS}
    for o in originals:
        bpy.data.objects.remove(o)
    for a in list(bpy.data.actions):
        bpy.data.actions.remove(a)
    mouth = mouth_material()
    dummy = bpy.data.materials.new("tymczasowy")
    eye_mat = tex_material("wezoludz_eye", eye_image(), 0.12, 2.2)
    for k, ob in parts.items():
        claw = None
        if k == ARMS:
            claw = {i for p in ob.data.polygons if p.material_index == 1 for i in p.vertices}
            for p in ob.data.polygons:
                p.material_index = 0
        ob.data.materials.append(dummy)
        ids = np.full(len(ob.data.vertices), k)
        if claw:
            ids[list(claw)] = CLAW
        set_attr_int(ob.data, "part", ids)
    # kirys dopasowany do kaptura źródła (pancerz bez zmian), dopiero potem łeb z wezoludz_glowa (kaptur zostaje źródłowy)
    armour = wezoludz_pancerz.make(parts, Spine(parts[BODY].data), {"PELVIS_Z": PELVIS_Z})
    def bvh(ob):
        return BVHTree.FromPolygons([v.co.copy() for v in ob.data.vertices], [list(p.vertices) for p in ob.data.polygons])

    # głowa z pliku użytkownika daje obrys do miksu, sama siatka powstaje od nowa
    old_head = bvh(parts[HEAD])
    bpy.data.objects.remove(parts.pop(HEAD))
    parts[HEAD], parts[PLATE], eyes = wezoludz_glowa.build_head(dummy, mouth, bvh(parts[HOOD]), old_head)
    for k in (HEAD, PLATE):
        set_attr_int(parts[k].data, "part", np.full(len(parts[k].data.vertices), k))
    eyes.data.materials.append(eye_mat)
    set_attr_int(eyes.data, "part", np.full(len(eyes.data.vertices), HEAD))
    bpy.ops.object.select_all(action="DESELECT")
    obj = parts[BODY]
    for ob in list(parts.values()) + [eyes]:
        ob.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.join()
    me = obj.data
    me.calc_loop_triangles()
    obj.name = me.name = "Wezoludz"
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    if me.validate(clean_customdata=False):
        print("UWAGA: siatka poprawiona przez validate()")
    spine = Spine(me_part(me, BODY))
    ground = GROUND_SRC
    flat = spine.lay(np.array([v.co[:] for v in me.vertices]), ground)
    part = np.zeros(len(me.vertices), np.int32)
    me.attributes["part"].data.foreach_get("value", part)
    # ogon to tylko tułów; ręce, choć sięgają poniżej miednicy, zostają na miejscu
    src_co = np.array([v.co[:] for v in me.vertices])
    laid = np.where((part == BODY)[:, None], flat, src_co)
    unwrap(obj)
    albedo, normal, orm = paint(me, spine)
    me.materials[0] = skin_material(albedo, normal, orm)
    bpy.data.materials.remove(dummy)
    weights(obj, spine)
    me.vertices.foreach_set("co", laid.ravel())
    me.update()
    plates = armour.build()  # napierśnik, karwasze i pasy (osobna siatka)
    # początek układu pod środkiem tułowia; przód +X -> +Y, ziemia -> 0
    top = max(v.co.z for v in me.vertices)
    scale = HEIGHT / (top - ground)
    m = Matrix.Scale(scale, 4) @ Matrix.Rotation(math.pi / 2, 4, "Z") @ Matrix.Translation((-ORIGIN_X, 0.0, -ground))
    me.transform(m)
    plates.data.transform(m)
    for p in me.polygons:
        p.use_smooth = True
    print("SKALA %.4f, ogon %.2f m" % (scale, spine.total * scale))
    arm = bpy.data.armatures.new("Szkielet")
    rig = bpy.data.objects.new("Szkielet", arm)
    bpy.context.scene.collection.objects.link(rig)
    bpy.context.view_layer.objects.active = rig
    bpy.ops.object.mode_set(mode="EDIT")
    for name, (head, tail, parent) in bone_table(spine).items():
        b = arm.edit_bones.new(name)
        b.head = m @ Vector(head)
        b.tail = m @ Vector(tail)
        if parent:
            b.parent = arm.edit_bones[parent]
    bpy.ops.object.mode_set(mode="OBJECT")
    obj.parent = rig
    mod = obj.modifiers.new("Szkielet", "ARMATURE")
    mod.object = rig
    plates.parent = rig
    plates.modifiers.new("Szkielet", "ARMATURE").object = rig
    return obj, rig, m


def me_part(me, part):
    """Sama siatka wybranej części (do wyznaczenia osi)."""
    out = me.copy()
    bm = bmesh.new()
    bm.from_mesh(out)
    layer = bm.verts.layers.int["part"]
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if v[layer] != part], context="VERTS")
    bm.to_mesh(out)
    bm.free()
    return out


def markers(rig, m):
    """Puste węzły jak w ghulu: usta, oczy, szpony, środek trafień."""
    spots = {"Marker_Mouth": ("Head", wezoludz_glowa.warp((1.05, FACE_Y, MOUTH))),
             "Marker_Eyes": ("Head", wezoludz_glowa.warp((0.82, FACE_Y, wezoludz_glowa.EYE_C[2]))),
             "Marker_Hit": ("Torso", (0.3, 0.0, -1.2)),
             "Marker_Claw_R": ("HandR", (0.45, -2.07, -4.55)), "Marker_Claw_L": ("HandL", (0.45, 2.07, -4.55))}
    for name, (bone, co) in spots.items():
        e = bpy.data.objects.new(name, None)
        e.empty_display_size = 0.05
        bpy.context.scene.collection.objects.link(e)
        e.parent = rig
        e.parent_type = "BONE"
        e.parent_bone = bone
        b = rig.data.bones[bone]
        # układ dziecka kości w Blenderze zaczyna się na jej końcu
        tail = b.matrix_local @ Matrix.Translation((0, b.length, 0))
        e.matrix_parent_inverse = Matrix()
        e.matrix_basis = tail.inverted() @ Matrix.Translation(m @ Vector(co))


# ---------------------------------------------------------------- kinematyka klatki


class Rig:
    """Poza spoczynkowa kości w układzie gry i złożenie pozy z parametrów klatki."""

    def __init__(self, rig, obj):
        self.names = [b.name for b in rig.data.bones]
        self.parent = {b.name: (b.parent.name if b.parent else None) for b in rig.data.bones}
        self.r0 = {b.name: np.array(b.matrix_local.to_3x3()) for b in rig.data.bones}
        self.p0 = {b.name: np.array(b.head_local) for b in rig.data.bones}
        self.end0 = {b.name: np.array(b.tail_local) for b in rig.data.bones}
        self.H0 = [self.p0[n][2] for n in TAIL] + [self.end0[TAIL[-1]][2]]
        self.L = [np.linalg.norm(self.end0[n] - self.p0[n]) for n in TAIL]
        self.e0 = [math.asin((self.H0[i + 1] - self.H0[i]) / self.L[i]) for i in range(NT)]
        # siatka do kontroli podłoża
        me = obj.data
        self.V = np.array([v.co[:] for v in me.vertices])
        idx = {g.index: g.name for g in obj.vertex_groups}
        self.W = np.zeros((len(self.V), len(self.names)))
        col = {n: i for i, n in enumerate(self.names)}
        for v in me.vertices:
            for g in v.groups:
                self.W[v.index, col[idx[g.group]]] += g.weight
        self.W /= self.W.sum(1, keepdims=True)
        self.used = [i for i in range(len(self.names)) if self.W[:, i].any()]

    def heights(self, dz, lift):
        """Wysokości środków członów ogona przy miednicy przesuniętej o dz (ziemia pod resztą bez zmian)."""
        low = min(self.H0[:-1])  # człony nad ziemią idą za miednicą tym mocniej, im są wyżej
        f = [max(0.0, (z - low - 0.02) / (self.H0[0] - low - 0.02)) ** (2.5 if dz > 0 else 1.2) for z in self.H0]
        h = [self.H0[i] + dz * f[i] + lift[i] for i in range(NT + 1)]
        h[0] = self.H0[0] + dz
        for i in range(NT):  # człon nie może być stromszy niż jego długość
            d = 0.985 * self.L[i]
            h[i + 1] = min(max(h[i + 1], h[i] - d), h[i] + d)
        return h

    def solve(self, f):
        """f: słownik parametrów klatki (patrz `base`). Zwraca {kość: (obrót świata delta, położenie)}."""
        D, P = {}, {}
        D["Pelvis"] = lean(*f["pelvis"])
        P["Pelvis"] = self.p0["Pelvis"] + np.array(f["pos"])
        for b in ("Waist", "Torso", "Neck", "Head", "Jaw", "Tongue"):
            up = self.parent[b]
            P[b] = P[up] + D[up] @ (self.p0[b] - self.p0[up])
            if b == "Jaw":
                D[b] = D[up] @ lean(f["jaw"])
            elif b == "Tongue":
                D[b] = D[up] @ lean(f["tongue"][1])
                P[b] = P[b] + D[up] @ np.array([0, f["tongue"][0], 0])
            else:
                D[b] = D[up] @ lean(*f[b.lower()])
        for s, sg in (("R", 1.0), ("L", -1.0)):
            self.arm(D, P, s, sg, f)
        # ogon
        h = self.heights(f["pos"][2], f["lift"])
        p = P["Pelvis"].copy()
        for i, n in enumerate(TAIL):
            e = math.asin(max(-1.0, min(1.0, (h[i + 1] - h[i]) / self.L[i])))
            psi = f["tail"][i]
            D[n] = rz(psi) @ rx(self.e0[i] - e)
            P[n] = p.copy()
            p = p + self.L[i] * np.array([math.sin(psi) * math.cos(e), -math.cos(psi) * math.cos(e), math.sin(e)])
        P["_end"] = p
        return D, P

    def arm(self, D, P, s, sg, f):
        """IK ręki: cel dłoni względem barku w osiach tułowia (na zewnątrz, w przód, w górę), łokieć wg kierunku."""
        up, fo, ha = "Arm" + s, "Fore" + s, "Hand" + s
        T = D["Torso"]
        sh = P["Torso"] + T @ (self.p0[up] - self.p0["Torso"])
        t = np.array(f["hand" + s], float)
        goal = sh + T @ np.array([t[0] * sg, t[1], t[2]]) + np.array([0, 0, f.get("raise" + s, 0.0)])
        l1 = np.linalg.norm(self.p0[fo] - self.p0[up])
        l2 = np.linalg.norm(self.p0[ha] - self.p0[fo])
        v = goal - sh
        d = min(max(np.linalg.norm(v), abs(l1 - l2) + 0.02), (l1 + l2) * 0.995)
        v = unit(v)
        el = np.array(f["elbow" + s], float)
        pole = T @ np.array([el[0] * sg, el[1], el[2]])
        pole = unit(pole - v * pole.dot(v))
        c = (l1 * l1 + d * d - l2 * l2) / (2 * l1 * d)
        a = math.acos(max(-1, min(1, c)))
        elbow = sh + l1 * (v * math.cos(a) + pole * math.sin(a))
        wrist = sh + v * d
        P[up], P[fo], P[ha] = sh, elbow, wrist
        # bazy: oś kości + strona zgięcia łokcia, jednakowo policzona w spoczynku i w pozie
        n_pose = np.cross(v, pole)
        r_u = unit(self.p0[fo] - self.p0[up])
        r_f = unit(self.p0[ha] - self.p0[fo])
        rest_n = np.array([-1.0, 0.0, 0.0])  # w spoczynku łokieć z tyłu: kierunek ręki x łokieć = -X
        n_pose = unit(n_pose)
        D[up] = frame_from(elbow - sh, n_pose) @ frame_from(r_u, rest_n).T
        Df = frame_from(wrist - elbow, n_pose) @ frame_from(r_f, rest_n).T
        # skręt przedramienia (dłoń w dół / do środka) rozłożony: połowa na ramię, reszta na przedramię
        tw = rad(f["twist" + s]) * sg
        axis = unit(wrist - elbow)
        q = np.array(Quaternion(Vector(axis), tw).to_matrix())
        D[fo] = q @ Df
        hp, hy = f["palm" + s]
        # zgięcie nadgarstka w osiach przedramienia: w spoczynku przód dłoni = +Y
        D[ha] = D[fo] @ lean(-hp, hy * sg)

    def skin(self, D, P):
        out = np.zeros_like(self.V)
        for i in self.used:
            n = self.names[i]
            w = self.W[:, i]
            sel = w > 0
            out[sel] += w[sel, None] * ((self.V[sel] - self.p0[n]) @ D[n].T + P[n])
        return out


def base():
    """Parametry klatki w spoczynku."""
    return {"pos": [0.0, 0.0, 0.0], "pelvis": (0, 0, 0), "waist": (0, 0, 0), "torso": (0, 0, 0), "neck": (0, 0, 0),
            "head": (0, 0, 0), "jaw": 0.0, "tongue": (0.0, 0.0),
            "handR": (0.16, 0.13, -0.68), "handL": (0.16, 0.13, -0.68), "elbowR": (0.55, -1.0, -0.1), "elbowL": (0.55, -1.0, -0.1),
            "twistR": 10.0, "twistL": 10.0, "palmR": (12, 0), "palmL": (12, 0),
            "tail": [0.0] * NT, "lift": [0.0] * (NT + 1)}


def tail_wave(R, amp, lam, phase, base_amp=0.0, grow=1.0, tip=1.0):
    """Kierunki członów leżących na sinusoidzie nieruchomej względem ziemi.

    phase w obrotach: o tyle długości fali ciało przesunęło się po torze. Amplituda rośnie od base_amp do amp na
    odcinku `grow` m. Zwraca (kierunki, wychylenie miednicy w bok, skręt miednicy)."""
    k = math.tau / lam

    def side(d):
        a = base_amp + (amp - base_amp) * smooth(d, 0.0, grow)
        a *= 1.0 + (tip - 1.0) * smooth(d, 1.6, 3.0)
        return a * math.sin(math.tau * phase - k * d)

    psi, d = [], 0.0
    for i in range(NT):
        flat = R.L[i] * math.cos(R.e0[i])
        nd = d + flat
        for _ in range(12):  # punkt na krzywej w odległości członu
            dist = math.hypot(nd - d, side(nd) - side(d))
            nd += (flat - dist) * 0.9
        psi.append(math.atan2(side(nd) - side(d), nd - d))
        d = nd
    slope = (side(0.02) - side(-0.02)) / 0.04 if base_amp else 0.0
    return psi, side(0.0), math.atan(slope)


def ramp(values, n=NT):
    """Kierunki członów z przyrostów (stopnie)."""
    out, s = [], 0.0
    for v in values:
        s += rad(v)
        out.append(s)
    return out


#<KLIPY
# ---------------------------------------------------------------- klipy (czas w s, kąty w stopniach, m)
#
# Oś postaci: przód +Y, lewo -X. Skręt dodatni = w lewo (przeciwnie do zegara z góry). Dłonie: (na zewnątrz,
# w przód, w górę) od barku w osiach tułowia, więc skręt i pochylenie tułowia niosą cały cios.
# Chwile uderzeń (HITS) muszą się zgadzać z data/monsters.json -> wezoludz.attacks (windup, second_hit, ...).


def swing(t, period, shift=0.0):
    return math.sin(math.tau * (t / period + shift))


def bump(t, a, b, soft=0.08):
    """1 między a i b, z miękkimi brzegami."""
    return smooth(t, a, a + soft) * (1.0 - smooth(t, b - soft, b))


def rest_tail(R, t=0.0, period=4.0):
    """Ogon stojącego: leniwe S i powolny ruch końcówki."""
    psi, _, _ = tail_wave(R, 0.17, 1.9, 0.12, 0.0, 1.0)
    return [p + rad(3.0 * smooth(i, 5, 13)) * swing(t, period, 0.1 - i * 0.05) * (1 + i * 0.12) for i, p in enumerate(psi)]


def stand(R, t, period=4.0):
    """Postawa bojowego spokoju: oddech, kołysanie, ręce ugięte przed sobą."""
    f = base()
    br, sw = swing(t, period / 2), swing(t, period)
    f["pos"] = [0.018 * sw, 0.0, 0.008 * br]
    f["waist"] = (2.0 + 0.8 * br, 2.0 * sw, 1.4 * sw)
    f["torso"] = (1.5 - 1.8 * br, -3.0 * sw, -1.6 * sw)
    f["neck"] = (0.8 * br, 1.5 * swing(t, period, 0.1), 0.0)
    f["head"] = (1.0 + 0.8 * br, 4.0 * swing(t, period, 0.17), 2.0 * swing(t, period, 0.3))
    for s, q in (("R", 0.0), ("L", 0.5)):
        g = swing(t, period / 2, -0.12)
        f["hand" + s] = (0.20 + 0.012 * g, 0.20 + 0.02 * swing(t, period, q), -0.60 + 0.018 * g)
        f["palm" + s] = (16 + 5 * swing(t, period, q + 0.2), 0)
    f["tail"] = rest_tail(R, t, period)
    return f


def flick(t, a):
    """Wysunięcie języka: dwa szybkie drgnięcia zaczęte w chwili a. Zwraca (rozwarcie, (wysunięcie, uniesienie))."""
    e = bump(t, a, a + 0.62, 0.12)
    return 5.0 * e, (0.085 * e * (0.8 + 0.2 * math.cos(math.tau * (t - a) / 0.2)), 16.0 * e * math.sin(math.tau * (t - a) / 0.2))


def clip_idle(R, t):
    f = stand(R, t)
    f["jaw"], f["tongue"] = flick(t, 1.1)
    return f


COIL_TAIL = [0, 0, 26, 40, 34, 33, 33, 32, 31, 30, 28, 27, 25, 22]


def clip_coil(R, t):
    """Spokojny posterunek: zwinięty wokół siebie, głowa nisko, oddech."""
    T = 5.0
    br, sw = swing(t, T / 2), swing(t, T)
    f = base()
    f["pos"] = [0.0, -0.02 + 0.008 * sw, -0.17 + 0.012 * br]
    f["waist"] = (7.0 + 1.0 * br, 3.0 * sw, 1.2 * sw)
    f["torso"] = (7.0 - 2.0 * br, -2.0 * sw, -1.0 * sw)
    f["neck"] = (6.0 + br, 2.0 * sw, 0)
    f["head"] = (6.0 + 1.5 * br, 7.0 * swing(t, T, 0.1), 0)
    for s in "RL":
        f["hand" + s] = (0.05, 0.30 + 0.01 * br, -0.50 + 0.012 * br)
        f["elbow" + s] = (0.9, -0.9, -0.2)
        f["palm" + s] = (8, -20)
        f["twist" + s] = 35.0
    f["tail"] = ramp([a + (2.0 * swing(t, T, -i * 0.04) if i > 9 else 0.0) for i, a in enumerate(COIL_TAIL)])
    f["jaw"], f["tongue"] = flick(t, 3.2)
    return f


def clip_alert(R, t):
    """Groźba: uniesiony i odchylony jak kobra, szpony rozstawione przed sobą, syk, kołysanie na boki."""
    T = 2.4
    f = base()
    sw, quick = swing(t, T), swing(t, T / 4)
    f["pos"] = [0.055 * sw, -0.03, 0.07 + 0.012 * swing(t, T / 2)]  # krótszy ogon: niższe uniesienie
    f["waist"] = (-9.0, 4.0 * sw, 5.0 * sw)
    f["torso"] = (3.0 + 1.0 * quick, -7.0 * sw, -7.0 * sw)
    f["neck"] = (9.0, 2.0 * sw, 0)
    f["head"] = (7.0, 3.0 * sw, 2.5 * sw)
    f["jaw"] = 19.0 + 2.5 * quick
    e = max(0.0, swing(t, T / 2, 0.1))
    f["tongue"] = (0.10 * e, 12.0 * swing(t, 0.2) * e)
    for s, sg in (("R", 1), ("L", -1)):
        f["hand" + s] = (0.34 + 0.015 * quick, 0.34 + 0.03 * sw * sg, -0.26 + 0.03 * swing(t, T / 2, 0.1 * sg))
        f["elbow" + s] = (1.0, -0.6, -0.55)
        f["palm" + s] = (34, 0)
        f["twist" + s] = 48.0
    f["tail"], _, _ = tail_wave(R, 0.24, 1.75, 0.03 * sw, 0.0, 0.8)
    return f


def slither(R, t, lam, speed, amp, sway):
    """Wspólna część pełzania: tor fali stoi względem ziemi, miednica i tułów idą za nią."""
    ph = t * speed / lam
    psi, x, yaw = tail_wave(R, amp, lam, ph, sway, 0.9, 1.15)
    return ph, psi, -x, yaw


def clip_walk(R, t):
    v = SPEEDS["walk"]
    ph, psi, x, yaw = slither(R, t, 1.7, v, 0.21, 0.035)
    f = base()
    s, c = math.sin(math.tau * ph), math.cos(math.tau * ph)
    f["tail"] = psi
    f["pos"] = [x, 0.02, -0.015 + 0.008 * math.cos(2 * math.tau * ph)]
    f["pelvis"] = (0, math.degrees(yaw) * 0.6, 0)
    f["waist"] = (7.0, 5.0 * c, -3.0 * s)
    f["torso"] = (4.0, -9.0 * c, 4.0 * s)
    f["neck"] = (-3.0, 3.0 * c, 0)
    f["head"] = (-4.0, 4.0 * c, -2.0 * s)
    for h, sg in (("R", 1), ("L", -1)):
        f["hand" + h] = (0.21, 0.20 + 0.07 * c * sg, -0.58 + 0.02 * s * sg)
        f["palm" + h] = (18 + 6 * c * sg, 0)
    return f


def clip_run(R, t):
    v = SPEEDS["run"]
    ph, psi, x, yaw = slither(R, t, 2.2, v, 0.27, 0.05)
    f = base()
    s, c = math.sin(math.tau * ph), math.cos(math.tau * ph)
    f["tail"] = psi
    f["pos"] = [x, 0.09, -0.13 + 0.015 * math.cos(2 * math.tau * ph)]
    f["pelvis"] = (0, math.degrees(yaw) * 0.7, 0)
    f["waist"] = (24.0, 8.0 * c, -6.0 * s)
    f["torso"] = (12.0, -15.0 * c, 7.0 * s)
    f["neck"] = (-13.0, 4.0 * c, 0)
    f["head"] = (-17.0, 5.0 * c, -3.0 * s)
    f["jaw"] = 7.0
    for h, sg in (("R", 1), ("L", -1)):
        f["hand" + h] = (0.30, 0.16 + 0.10 * c * sg, -0.48 + 0.04 * s * sg)
        f["elbow" + h] = (0.9, -1.0, 0.1)
        f["palm" + h] = (26 + 8 * c * sg, 0)
        f["twist" + h] = 25.0
    return f


def clip_back(R, t):
    """Odwrót: tułów cofnięty, szpony w gotowości, fala biegnie w drugą stronę."""
    v = -SPEEDS["back"]
    ph, psi, x, yaw = slither(R, t, 1.8, v, 0.17, 0.04)
    f = base()
    s, c = math.sin(math.tau * ph), math.cos(math.tau * ph)
    f["tail"] = psi
    f["pos"] = [x, -0.06, 0.05 + 0.01 * math.cos(2 * math.tau * ph)]
    f["pelvis"] = (0, math.degrees(yaw) * 0.6, 0)
    f["waist"] = (-10.0, 5.0 * c, -3.0 * s)
    f["torso"] = (8.0, -8.0 * c, 4.0 * s)
    f["neck"] = (4.0, 2.0 * c, 0)
    f["head"] = (2.0, 3.0 * c, 0)
    f["jaw"] = 10.0
    for h, sg in (("R", 1), ("L", -1)):
        f["hand" + h] = (0.24, 0.36 + 0.04 * c * sg, -0.30 + 0.03 * s * sg)
        f["elbow" + h] = (1.0, -0.5, -0.6)
        f["palm" + h] = (28, 0)
        f["twist" + h] = 35.0
    return f


def clip_turn(R, t, sg):
    """Obrót w miejscu: tułów prowadzi, biodra dociągają, ogon przesuwa się łukiem po ziemi."""
    T = 0.9
    f = stand(R, 0.0)
    c, s = math.cos(math.tau * t / T), math.sin(math.tau * t / T)
    f["pos"] = [0.02 * s, 0.0, -0.02 + 0.012 * c]
    f["waist"] = (4.0, sg * (9.0 + 4.0 * s), sg * -3.0)
    f["torso"] = (3.0, sg * (12.0 + 4.0 * c), sg * -4.0)
    f["neck"] = (0, sg * 5.0, 0)
    f["head"] = (0, sg * 8.0, 0)
    out, inn = ("R", "L") if sg > 0 else ("L", "R")
    f["hand" + out] = (0.17, 0.30 + 0.03 * s, -0.56)
    f["hand" + inn] = (0.30, 0.10 - 0.03 * s, -0.58)
    psi, _, _ = tail_wave(R, 0.15, 1.7, t / T, 0.0, 0.8)
    f["tail"] = [p - sg * rad(3.0) * i for i, p in enumerate(psi)]
    return f


def tail_brace(R, t, pts):
    """Ogon w ataku: zapiera się w S; `pts` = przebieg amplitudy (zebrany w zamachu, prostowany w uderzeniu)."""
    psi, _, _ = tail_wave(R, float(key(t, pts)), 1.55, 0.18, 0.0, 0.7)
    return psi


HITS = {"claws": (0.95, 1.55), "bite": (1.10,), "sweep": (1.27,)}


def clip_claws(R, t):
    """Dwa ukośne cięcia: prawą z góry w lewo, lewą w odpowiedzi. Napęd: biodra -> talia -> barki -> dłoń."""
    f = stand(R, 0.0)
    a, b = HITS["claws"]
    K = lambda pts, d=0.0: key(t - d, pts)
    end = 2.5
    f["pos"] = list(K([(0, (0, 0, 0)), (0.45, (0.05, -0.13, 0.05)), (0.80, (0.06, -0.15, 0.07)), (a, (-0.03, 0.20, -0.17)),
                       (1.12, (-0.05, 0.24, -0.20)), (1.36, (-0.05, 0.12, -0.04)), (b, (0.04, 0.28, -0.19)),
                       (1.75, (0.05, 0.30, -0.22)), (2.1, (0.02, 0.10, -0.10)), (end, (0, 0, 0))]))
    f["pelvis"] = (0, float(K([(0, 0), (0.45, -11), (0.78, -13), (a - 0.03, 11), (1.12, 14), (1.36, 14), (b - 0.03, -10), (1.75, -13), (end, 0)])), 0)
    w = K([(0, (2, 0, 0)), (0.48, (-9, 0, -5)), (0.82, (-12, 0, -7)), (a, (18, 0, 5)), (1.14, (21, 0, 6)),
           (1.38, (0, 0, 8)), (b, (20, 0, -5)), (1.78, (23, 0, -6)), (2.1, (10, 0, 0)), (end, (2, 0, 0))])
    f["waist"] = tuple(w)
    f["torso"] = tuple(K([(0, (1.5, 0, 0)), (0.50, (-8, 0, -7)), (0.83, (-11, 0, -9)), (a + 0.01, (15, 0, 7)), (1.15, (17, 0, 8)),
                          (1.39, (-7, 0, 10)), (b + 0.01, (15, 0, -7)), (1.78, (17, 0, -8)), (2.15, (7, 0, 0)), (end, (1.5, 0, 0))]))
    # pierś zostaje przy graczu (najwyżej kilkanaście stopni): siłę dają biodra i ręce, talia i tułów oddają skręt
    chest = float(K([(0, 0), (0.45, -13), (0.80, -16), (a, 10), (1.14, 15), (1.38, 9), (b, -10), (1.78, -14), (2.15, -5), (end, 0)]))
    split_yaw(f, chest)
    f["neck"] = tuple(K([(0, (0, 0, 0)), (0.5, (6, 0, 0)), (0.82, (8, 0, 0)), (a, (-12, 0, 0)), (1.38, (3, 0, 0)), (b, (-12, 0, 0)), (1.8, (-12, 0, 0)), (end, (0, 0, 0))]))
    f["head"] = tuple(K([(0, (1, 0, 0)), (0.5, (8, 0, 3)), (0.82, (9, 0, 4)), (a, (-17, 0, -4)), (1.38, (3, 0, -4)), (b, (-17, 0, 4)), (1.8, (-17, 0, 4)), (end, (1, 0, 0))]))
    face_ahead(f, chest)
    f["jaw"] = float(K([(0, 0), (0.5, 9), (0.8, 13), (a, 26), (1.2, 14), (b, 26), (1.8, 12), (end, 0)]))
    r0 = f["handR"]
    f["handR"] = tuple(K([(0, r0), (0.42, (0.50, -0.04, 0.10)), (0.80, (0.46, -0.10, 0.44)), (0.88, (0.34, 0.32, 0.40)), (a, (-0.10, 0.60, 0.02)),
                          (1.06, (-0.36, 0.34, -0.36)), (1.20, (-0.30, 0.22, -0.46)), (b, (0.24, -0.02, -0.42)), (1.85, (0.26, 0.02, -0.48)), (end, r0)]))
    f["elbowR"] = tuple(K([(0, (0.55, -1, -0.1)), (0.45, (1.0, -0.7, 0.1)), (0.85, (1.0, -0.3, 0.3)), (a, (1.0, -0.1, 0.35)), (1.15, (0.9, 0.2, 0.0)), (b, (0.6, -1, 0)), (end, (0.55, -1, -0.1))]))
    f["palmR"] = tuple(K([(0, (16, 0)), (0.5, (-22, 0)), (0.83, (-34, 0)), (a, (34, 0)), (1.12, (48, 0)), (b, (16, 0)), (end, (16, 0))]))
    f["twistR"] = float(K([(0, 10), (0.5, 40), (0.83, 55), (a, 80), (1.15, 90), (b, 20), (end, 10)]))
    l0 = f["handL"]
    f["handL"] = tuple(K([(0, l0), (0.45, (0.10, 0.48, -0.18)), (0.82, (0.12, 0.50, -0.12)), (a, (0.30, -0.05, -0.36)), (1.18, (0.50, -0.06, 0.06)),
                          (1.40, (0.46, -0.10, 0.44)), (1.48, (0.34, 0.32, 0.40)), (b, (-0.10, 0.60, 0.02)), (1.67, (-0.36, 0.34, -0.36)),
                          (1.85, (-0.30, 0.22, -0.46)), (2.2, (0.10, 0.22, -0.55)), (end, l0)]))
    f["elbowL"] = tuple(K([(0, (0.55, -1, -0.1)), (0.5, (1.0, -0.4, -0.5)), (a, (1, -0.8, 0)), (1.42, (1.0, -0.3, 0.3)), (b, (1.0, -0.1, 0.35)), (1.75, (0.9, 0.2, 0)), (end, (0.55, -1, -0.1))]))
    f["palmL"] = tuple(K([(0, (16, 0)), (0.5, (26, 0)), (a, (0, 0)), (1.42, (-34, 0)), (b, (34, 0)), (1.72, (48, 0)), (end, (16, 0))]))
    f["twistL"] = float(K([(0, 10), (0.5, 45), (1.1, 30), (1.42, 55), (b, 80), (1.75, 90), (end, 10)]))
    f["tail"] = blend_tail(R, tail_brace(R, t, [(0, 0.17), (0.7, 0.27), (a, 0.15), (1.36, 0.22), (b, 0.13), (end, 0.17)]), t, end)
    return f


def blend_tail(R, psi, t, end):
    """Początek i koniec ataku w ogonie postawy (przejścia bez szarpnięcia)."""
    k = smooth(t, 0.0, 0.35) * (1.0 - smooth(t, end - 0.45, end))
    r = rest_tail(R, 0.0)
    return [a * k + b * (1 - k) for a, b in zip(psi, r)]


def clip_bite(R, t):
    """Rzut z ukąszeniem: ciało cofa się i składa w S jak sprężyna, potem cała masa idzie w przód za głową."""
    f = stand(R, 0.0)
    h = HITS["bite"][0]
    end = 2.6
    K = lambda pts, d=0.0: key(t - d, pts)
    f["pos"] = list(K([(0, (0, 0, 0)), (0.5, (0, -0.24, 0.02)), (0.88, (0, -0.30, 0.0)), (0.95, (0, -0.28, -0.03)), (h, (0, 0.40, -0.09)),
                       (1.26, (0, 0.42, -0.12)), (1.7, (0, 0.16, -0.10)), (2.1, (0, 0.0, -0.02)), (end, (0, 0, 0))]))
    f["waist"] = tuple(K([(0, (2, 0, 0)), (0.55, (-22, 3, 0)), (0.92, (-27, 3, 0)), (h, (30, 0, 0)), (1.26, (34, 0, 0)), (1.7, (15, 0, 3)), (2.15, (2, 0, 0)), (end, (2, 0, 0))]))
    f["torso"] = tuple(K([(0, (1.5, 0, 0)), (0.55, (4, -4, 0)), (0.93, (6, -5, 0)), (h, (15, 0, 0)), (1.28, (19, 0, 0)), (1.7, (8, 0, 3)), (end, (1.5, 0, 0))]))
    f["neck"] = tuple(K([(0, (0, 0, 0)), (0.55, (13, 0, 0)), (0.93, (16, 0, 0)), (h - 0.02, (-20, 0, 0)), (1.28, (-18, 0, 0)), (1.75, (-4, 0, 0)), (end, (0, 0, 0))]))
    f["head"] = tuple(K([(0, (1, 0, 0)), (0.55, (12, 0, 0)), (0.90, (6, 0, 0)), (h - 0.05, (-40, 0, 0)), (h + 0.05, (-22, 0, 4)), (1.32, (-22, 0, -7)), (1.45, (-22, 0, 6)), (1.75, (-6, 0, 0)), (end, (1, 0, 0))]))
    f["jaw"] = float(K([(0, 0), (0.45, 5), (0.85, 17), (h - 0.10, 38), (h - 0.02, 38), (h + 0.06, 7), (1.45, 6), (1.6, 12), (2.0, 9), (end, 0)]))
    for s, sg in (("R", 1), ("L", -1)):
        q0 = f["hand" + s]
        f["hand" + s] = tuple(K([(0, q0), (0.5, (0.30, -0.12, -0.34)), (0.92, (0.33, -0.20, -0.28)), (h, (0.28, 0.46, -0.26)), (1.3, (0.20, 0.44, -0.34)), (1.75, (0.24, 0.22, -0.52)), (end, q0)], 0.02 if sg < 0 else 0.0))
        f["elbow" + s] = tuple(K([(0, (0.55, -1, -0.1)), (0.5, (0.9, -1, 0.2)), (h, (1, -0.4, 0.1)), (end, (0.55, -1, -0.1))]))
        f["palm" + s] = tuple(K([(0, (16, 0)), (0.6, (-15, 0)), (h, (30, 0)), (1.4, (42, 0)), (end, (16, 0))]))
        f["twist" + s] = float(K([(0, 10), (0.6, 45), (h, 70), (1.5, 40), (end, 10)]))
    f["tail"] = blend_tail(R, tail_brace(R, t, [(0, 0.17), (0.85, 0.34), (0.95, 0.34), (h, 0.05), (1.4, 0.06), (2.2, 0.17), (end, 0.17)]), t, end)
    return f


def split_yaw(f, chest):
    """Talia i tułów po równo, tak by pierś (suma z miednicą) miała skręt `chest`."""
    half = (chest - f["pelvis"][1]) * 0.5
    for b in ("waist", "torso"):
        f[b] = (f[b][0], half, f[b][2])


def face_ahead(f, chest):
    """Szyja i głowa oddają skręt piersi: twarz zostaje na wprost."""
    f["neck"] = (f["neck"][0], -chest * 0.4, f["neck"][2])
    f["head"] = (f["head"][0], -chest * 0.6, f["head"][2])


def clip_sweep(R, t):
    """Bicie ogonem bez obrotu: biodra skręcają się, ogon wychodzi prawym bokiem, zagina się w hak i przechodzi
    łukiem przed ciałem (chwila uderzenia: środek przed piersią). Pierś i twarz zostają przy ofierze."""
    f = stand(R, 0.0)
    end = 2.8
    K = lambda pts, d=0.0: key(t - d, pts)

    f["pos"] = list(K([(0, (0, 0, 0)), (0.6, (0.04, -0.04, -0.13)), (0.95, (0.05, -0.05, -0.17)), (1.27, (0, 0, -0.20)), (1.8, (0, 0.02, -0.13)), (2.3, (0, 0, -0.02)), (end, (0, 0, 0))]))
    # biodra skręcają mniej niż ogon: z oczu gracza nie widać przekręconego pasa (kierunki ogona są od bioder niezależne)
    f["pelvis"] = (0, float(K([(0, 0), (0.55, -14), (0.95, -17), (1.12, 10), (1.27, 28), (1.45, 34), (1.8, 18), (2.35, 0), (end, 0)])), 0)
    chest = float(K([(0, 0), (0.55, -12), (0.95, -16), (1.12, -2), (1.27, 12), (1.45, 18), (1.8, 6), (2.3, 0), (end, 0)]))
    f["waist"] = (float(K([(0, 2), (0.6, 12), (0.95, 15), (1.27, 18), (1.8, 11), (2.3, 3), (end, 2)])), 0,
                  float(K([(0, 0), (0.9, -7), (1.27, 9), (1.8, 4), (end, 0)])))
    f["torso"] = (float(K([(0, 1.5), (0.6, 6), (0.95, 8), (1.27, 9), (1.8, 6), (end, 1.5)])), 0, float(K([(0, 0), (0.9, -5), (1.27, 6), (end, 0)])))
    split_yaw(f, chest)
    f["neck"] = (float(K([(0, 0), (0.7, -8), (1.27, -10), (end, 0)])), 0, 0)
    f["head"] = (float(K([(0, 1), (0.7, -10), (1.27, -12), (1.8, -8), (end, 1)])), 0, 0)
    face_ahead(f, chest)
    f["jaw"] = float(K([(0, 0), (0.6, 12), (0.95, 20), (1.33, 24), (1.9, 8), (end, 0)]))
    for s, sg in (("R", 1), ("L", -1)):
        q0 = f["hand" + s]
        f["hand" + s] = tuple(K([(0, q0), (0.55, (0.34, 0.10, -0.42)), (0.95, (0.36, 0.14, -0.36)), (1.33, (0.52, 0.02, -0.28)), (1.65, (0.48, 0.12, -0.36)), (2.1, (0.28, 0.24, -0.52)), (end, q0)]))
        f["elbow" + s] = tuple(K([(0, (0.55, -1, -0.1)), (0.7, (0.8, -0.8, 0.2)), (1.33, (0.4, -1, 0.3)), (end, (0.55, -1, -0.1))]))
        f["palm" + s] = tuple(K([(0, (16, 0)), (0.7, (24, 0)), (1.33, (10, 0)), (end, (16, 0))]))
        f["twist" + s] = float(K([(0, 10), (0.7, 40), (1.33, 60), (end, 10)]))
    # ogon: kierunek członu = początek haka + zagięcie na człon (dodatnie w prawo, 180 = w przód);
    # każdy człon spóźniony względem poprzedniego, jak bat
    r = rest_tail(R, 0.0)
    calm = 1.0 - smooth(t, 0.0, 0.4) + smooth(t, end - 0.6, end)
    psi = []
    for i in range(NT):
        u = t - 0.008 * i
        start = float(key(u, [(0, 0), (0.55, 8), (0.95, 20), (1.12, 45), (1.27, 90), (1.45, 128), (1.7, 115), (2.3, 20), (end, 0)]))
        bend = float(key(u, [(0, 0), (0.55, 5), (0.95, 8), (1.12, 11), (1.27, 12.5), (1.45, 11), (1.8, 8), (2.4, 0), (end, 0)]))
        psi.append(rad(start + bend * i) + r[i] * min(1.0, calm))
    f["tail"] = psi
    # końcówka lekko uniesiona, gdy bije (kostki i łydki gracza), środek ciężaru zostaje na ziemi
    up = float(K([(0.6, 0), (0.95, 0.10), (1.15, 0.16), (1.45, 0.16), (1.75, 0.0)]))
    f["lift"] = [up * smooth(i, 6.0, 14.0) for i in range(NT + 1)]
    return f


def clip_hit_light(R, t):
    f = stand(R, 0.0)
    K = lambda pts: key(t, pts)
    end = 0.5
    f["pos"] = list(K([(0, (0, 0, 0)), (0.08, (0.02, -0.06, -0.02)), (0.25, (0.01, -0.03, -0.02)), (end, (0, 0, 0))]))
    f["waist"] = tuple(K([(0, (2, 0, 0)), (0.08, (-9, 8, 4)), (0.25, (-1, 3, 1)), (end, (2, 0, 0))]))
    f["torso"] = tuple(K([(0, (1.5, 0, 0)), (0.10, (-12, 15, 6)), (0.27, (5, 4, 2)), (end, (1.5, 0, 0))]))
    f["neck"] = tuple(K([(0, (0, 0, 0)), (0.12, (-9, 6, 0)), (0.30, (6, 0, 0)), (end, (0, 0, 0))]))
    f["head"] = tuple(K([(0, (1, 0, 0)), (0.13, (-15, 12, 7)), (0.32, (8, -3, 0)), (end, (1, 0, 0))]))
    f["jaw"] = float(K([(0, 0), (0.1, 15), (0.3, 6), (end, 0)]))
    for s in "RL":
        q0 = f["hand" + s]
        f["hand" + s] = tuple(K([(0, q0), (0.12, (0.32, 0.12, -0.44)), (0.3, (0.24, 0.26, -0.50)), (end, q0)]))
    return f


def clip_hit_heavy(R, t):
    f = stand(R, 0.0)
    K = lambda pts: key(t, pts)
    end = 0.95
    f["pos"] = list(K([(0, (0, 0, 0)), (0.12, (0.05, -0.20, -0.05)), (0.35, (0.06, -0.24, -0.16)), (0.6, (0.02, -0.10, -0.12)), (end, (0, 0, 0))]))
    f["waist"] = tuple(K([(0, (2, 0, 0)), (0.12, (-24, 12, 9)), (0.38, (6, 10, 10)), (0.6, (14, 2, 3)), (end, (2, 0, 0))]))
    f["torso"] = tuple(K([(0, (1.5, 0, 0)), (0.14, (-22, 24, 12)), (0.42, (16, 12, 10)), (0.62, (14, 0, 2)), (end, (1.5, 0, 0))]))
    f["neck"] = tuple(K([(0, (0, 0, 0)), (0.17, (-18, 8, 0)), (0.42, (14, 0, 0)), (end, (0, 0, 0))]))
    f["head"] = tuple(K([(0, (1, 0, 0)), (0.18, (-26, 16, 12)), (0.45, (20, -6, -4)), (0.68, (6, 0, 0)), (end, (1, 0, 0))]))
    f["jaw"] = float(K([(0, 0), (0.12, 26), (0.45, 14), (end, 0)]))
    for s, sg in (("R", 1), ("L", -1)):
        q0 = f["hand" + s]
        f["hand" + s] = tuple(K([(0, q0), (0.16, (0.50, 0.10, -0.24)), (0.4, (0.36, 0.26, -0.42)), (0.65, (0.24, 0.30, -0.50)), (end, q0)]))
        f["elbow" + s] = (0.9, -0.8, 0.0)
        f["palm" + s] = tuple(K([(0, (16, 0)), (0.16, (-20, 0)), (0.45, (22, 0)), (end, (16, 0))]))
    f["tail"] = blend_tail(R, tail_brace(R, t, [(0, 0.17), (0.2, 0.30), (0.6, 0.26), (end, 0.17)]), t + 0.25, end + 0.25)
    return f


def clip_stagger(R, t):
    """Długie ogłuszenie (sparowany cios): zgięty wpół, głowa opada, ręce szukają oparcia, zbiera się powoli."""
    f = stand(R, 0.0)
    K = lambda pts: key(t, pts)
    end = 1.5
    f["pos"] = list(K([(0, (0, 0, 0)), (0.14, (-0.05, -0.18, 0.0)), (0.5, (-0.05, -0.12, -0.24)), (0.85, (0.05, -0.08, -0.25)), (1.15, (0.03, -0.03, -0.12)), (end, (0, 0, 0))]))
    f["waist"] = tuple(K([(0, (2, 0, 0)), (0.14, (-20, -10, -8)), (0.5, (30, -4, -10)), (0.85, (32, 4, 8)), (1.15, (14, 2, 3)), (end, (2, 0, 0))]))
    f["torso"] = tuple(K([(0, (1.5, 0, 0)), (0.16, (-20, -20, -8)), (0.55, (26, -8, -7)), (0.9, (28, 6, 7)), (1.2, (10, 0, 0)), (end, (1.5, 0, 0))]))
    f["neck"] = tuple(K([(0, (0, 0, 0)), (0.2, (-16, -6, 0)), (0.6, (14, 0, 0)), (0.95, (12, 4, 0)), (end, (0, 0, 0))]))
    f["head"] = tuple(K([(0, (1, 0, 0)), (0.2, (-24, -14, -8)), (0.62, (22, 6, -10)), (0.95, (18, -8, 10)), (1.25, (-2, 0, 0)), (end, (1, 0, 0))]))
    f["jaw"] = float(K([(0, 0), (0.14, 24), (0.6, 15), (1.0, 12), (end, 0)]))
    f["handR"] = tuple(K([(0, f["handR"]), (0.18, (0.48, -0.05, -0.20)), (0.6, (0.22, 0.42, -0.50)), (0.95, (0.26, 0.38, -0.54)), (end, f["handR"])]))
    f["handL"] = tuple(K([(0, f["handL"]), (0.18, (0.48, 0.12, -0.16)), (0.6, (0.02, 0.45, -0.05)), (0.95, (0.04, 0.45, -0.11)), (1.25, (0.18, 0.3, -0.42)), (end, f["handL"])]))
    f["elbowL"] = tuple(K([(0, (0.55, -1, -0.1)), (0.5, (1, 0.1, -0.6)), (1.0, (1, 0.0, -0.6)), (end, (0.55, -1, -0.1))]))
    f["tail"] = blend_tail(R, tail_brace(R, t, [(0, 0.17), (0.4, 0.30), (0.95, 0.27), (end, 0.17)]), t + 0.25, end + 0.25)
    return f


def clip_death(R, t):
    """Śmierć bez ragdolla (wyłączony w danych): skurcz w górę, zwiotczenie i upadek na bok."""
    f = stand(R, 0.0)
    K = lambda pts: key(t, pts)
    end = 2.0
    f["pos"] = list(K([(0, (0, 0, 0)), (0.22, (0.0, -0.12, 0.12)), (0.55, (0.04, -0.06, -0.10)), (0.95, (0.10, 0.02, -0.40)), (1.15, (0.12, 0.03, -0.42)), (end, (0.12, 0.03, -0.425))]))
    f["waist"] = tuple(K([(0, (2, 0, 0)), (0.22, (-22, 8, 0)), (0.55, (6, 0, 14)), (1.0, (2, 0, 60)), (1.2, (4, 0, 55)), (end, (4, 0, 56))]))
    f["torso"] = tuple(K([(0, (1.5, 0, 0)), (0.24, (-20, 14, 0)), (0.6, (16, 0, 10)), (1.02, (8, 0, 16)), (1.2, (10, 0, 12)), (end, (10, 0, 13))]))
    f["neck"] = tuple(K([(0, (0, 0, 0)), (0.26, (-18, 0, 0)), (0.65, (16, 0, 0)), (1.1, (6, 0, 4)), (end, (8, 0, 4))]))
    f["head"] = tuple(K([(0, (1, 0, 0)), (0.26, (-28, 10, 0)), (0.7, (24, 0, 0)), (1.08, (4, 0, -6)), (1.2, (8, 0, 2)), (end, (8, 0, 0))]))
    f["jaw"] = float(K([(0, 0), (0.2, 30), (0.7, 16), (1.1, 22), (end, 15)]))
    f["handR"] = tuple(K([(0, f["handR"]), (0.25, (0.46, 0.10, -0.10)), (0.65, (0.30, 0.20, -0.55)), (1.05, (-0.05, 0.55, -0.30)), (end, (-0.05, 0.56, -0.30))]))
    f["handL"] = tuple(K([(0, f["handL"]), (0.25, (0.46, 0.05, -0.05)), (0.65, (0.24, 0.26, -0.55)), (1.05, (-0.05, 0.45, -0.52)), (end, (-0.06, 0.42, -0.55))]))
    r = rest_tail(R, 0.0)
    k = smooth(t, 0.1, 1.2)
    f["tail"] = [p + rad(-16 * k * smooth(i, 0, 6)) + rad(26 * k * smooth(i, 6, 13)) for i, p in enumerate(r)]
    return f


CLIPS = {
    "idle": (4.0, True, clip_idle),
    "coil": (5.0, True, clip_coil),
    "alert": (2.4, True, clip_alert),
    "walk": (1.7 / SPEEDS["walk"], True, clip_walk),
    "run": (2.2 / SPEEDS["run"], True, clip_run),
    "back": (1.8 / SPEEDS["back"], True, clip_back),
    "turn_l": (0.9, True, lambda R, t: clip_turn(R, t, 1)),
    "turn_r": (0.9, True, lambda R, t: clip_turn(R, t, -1)),
    "claws": (2.5, False, clip_claws),
    "bite": (2.6, False, clip_bite),
    "sweep": (2.8, False, clip_sweep),
    "hit_light": (0.5, False, clip_hit_light),
    "hit_heavy": (0.95, False, clip_hit_heavy),
    "stagger": (1.5, False, clip_stagger),
    "death": (2.0, False, clip_death),
}
#KLIPY>


# ---------------------------------------------------------------- zapis klipów i eksport


def settle(R, f):
    """Podnosi wysokości członów tam, gdzie skóra wchodzi w ziemię, i opuszcza wiszące. Zwraca (D, P, min z)."""
    tail_col = [R.names.index(n) for n in TAIL]
    f = dict(f)
    f["lift"] = list(f["lift"])
    own = R.W[:, tail_col]
    seg = own.argmax(1)
    on_tail = own.sum(1) > 0.6
    arms = {s: R.W[:, [R.names.index("Fore" + s), R.names.index("Hand" + s)]].sum(1) > 0.6 for s in "RL"}
    for _ in range(5):
        D, P = R.solve(f)
        z = R.skin(D, P)[:, 2]
        worst = 0.0
        for s, sel in arms.items():  # dłoń opiera się o ziemię, zamiast w nią wchodzić
            low = z[sel].min()
            if low < 0.0:
                worst = min(worst, low)
                f["raise" + s] = f.get("raise" + s, 0.0) - low
        for i in range(1, NT):
            sel = on_tail & (seg == i)
            low = z[sel].min()
            if low < 0.0:
                worst = min(worst, low)
                f["lift"][i] -= low * 0.7
                f["lift"][i + 1] -= low * 0.7
        if worst > -0.003:
            break
    D, P = R.solve(f)
    z = R.skin(D, P)[:, 2]
    k = int(z.argmin())
    if z[k] < -0.02:
        print("  pod ziemią %.3f m: %s" % (z[k], R.names[int(R.W[k].argmax())]))
    return D, P, float(z[k])


def stiff_chest(fn):
    """Sztywny kirys i obręcz szyi: pierś pochyla się w przód słabiej (płyta zostaje widoczna), szyja zostaje w
    obręczy, podbródek nad nią. Czasy kluczy bez zmian; zabrany skłon częściowo oddaje ruch miednicy w przód."""
    def limited(R, t):
        f = fn(R, t)
        taken = 0.0
        out = {}
        for bone, keep, low in (("waist", 0.45, -20.0), ("torso", 0.45, -14.0)):
            pitch, yaw, roll = f[bone]
            new = pitch * keep if pitch > 4.0 else max(pitch, low)
            if pitch > 4.0:
                new = max(new, 4.0 * min(1.0, keep + (pitch - 4.0) / 8.0))
                taken += pitch - new
            out[bone] = (new, yaw, roll)
        neck = [max(-8.0, min(8.0, v)) for v in f["neck"]]
        head = list(f["head"])
        head[0] += f["neck"][0] - neck[0]
        head[1] += f["neck"][1] - neck[1]
        head[2] += f["neck"][2] - neck[2]
        out["neck"] = tuple(neck)
        out["head"] = (max(-24.0, min(9.0, head[0])), head[1], max(-10.0, min(10.0, head[2])))
        f.update(out)
        f["pos"] = [f["pos"][0], f["pos"][1] + 0.004 * taken, f["pos"][2]]
        return f

    return limited


def bake(rig, R, name, length, loop, fn):
    act = bpy.data.actions.new(name)
    act.use_fake_user = True
    rig.animation_data_create()
    rig.animation_data.action = act
    count = int(round(length * FPS))
    low = 1.0
    last = {}
    for k in range(count + 1):
        t = 0.0 if (loop and k == count) else k / FPS
        D, P, mn = settle(R, fn(R, t))
        low = min(low, mn)
        for n in R.names:
            pb = rig.pose.bones[n]
            up = R.parent[n]
            G = D[n] @ R.r0[n]
            if up is None:
                loc = R.r0[n].T @ (P[n] - R.p0[n])
                L = R.r0[n].T @ G
            else:
                Gu = D[up] @ R.r0[up]
                L = (R.r0[up].T @ R.r0[n]).T @ (Gu.T @ G)
                loc = (R.r0[up].T @ R.r0[n]).T @ (Gu.T @ (P[n] - P[up]) - R.r0[up].T @ (R.p0[n] - R.p0[up]))
            q = Matrix(L.tolist()).to_quaternion()
            if n in last and last[n].dot(q) < 0:
                q.negate()
            last[n] = q
            pb.rotation_mode = "QUATERNION"
            pb.rotation_quaternion = q
            pb.keyframe_insert("rotation_quaternion", frame=k)
            if n in ("Pelvis", "Tongue"):
                pb.location = loc
                pb.keyframe_insert("location", frame=k)
    print("KLIP %-10s %.2f s%s, najniżej %.3f m" % (name, length, " pętla" if loop else "", low))
    return low


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    opt = lambda k, d=None: argv[argv.index(k) + 1] if k in argv else d
    copy = opt("--blend")
    if copy and (not os.path.isabs(copy) or os.path.realpath(copy).startswith(os.path.realpath(ROOT) + os.sep)):
        sys.exit("--blend: podaj ścieżkę bezwzględną poza projektem (plik .blend w projekcie zatrzymuje import Godota)")
    obj, rig, m = prepare(opt("--src", SRC))
    markers(rig, m)
    R = Rig(rig, obj)
    clear = wezoludz_pancerz.Clearance(bpy.data.objects["Zbroja"])
    bpy.context.scene.render.fps = FPS
    me = obj.data
    me.calc_loop_triangles()
    print("TRÓJKĄTY", len(me.loop_triangles), "min", R.V.min(0).round(3), "max", R.V.max(0).round(3))
    for n in ("Pelvis", "Torso", "Head", "ArmR", "ForeR", "HandR", "Tail03", "Tail14"):
        print("KOŚĆ", n, R.p0[n].round(3))
    only = opt("--only")
    for name, (length, loop, fn) in CLIPS.items():
        if only and name not in only.split(","):
            continue
        fn = stiff_chest(fn)
        if name in ("claws", "stagger"):  # ręce omijają napierśnik i pasy
            fn = clear.adjust(R, fn, length, settle, FPS)
        bake(rig, R, name + ("-loop" if loop else ""), length, loop, fn)
    rig.animation_data.action = None
    for pb in rig.pose.bones:
        pb.matrix_basis = Matrix()
    if copy:
        bpy.ops.wm.save_as_mainfile(filepath=copy, copy=True)
    path = os.path.join(opt("--out", OUT_DIR), "wezoludz.glb")
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", export_yup=True, export_apply=False, export_skins=True,
                              export_def_bones=False, export_materials="EXPORT", export_cameras=False, export_lights=False,
                              export_tangents=True, export_image_format="AUTO", export_animations=True,
                              export_animation_mode="ACTIONS", export_force_sampling=True, export_frame_step=1,
                              export_optimize_animation_size=False, export_vertex_color="NONE")
    wezoludz_chwyt.add(path)  # kształty docelowe „chwyt_R”, „chwyt_L”
    print("ZAPISANO", path)


if __name__ == "__main__":
    main()
