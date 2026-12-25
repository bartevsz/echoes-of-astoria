"""Wyposażenie wnętrz zamku: rozstawienie rekwizytów i świateł według data/world/castle_plan.json.

Uruchomienie (deterministyczne, bez Blendera):  python3 -B assets/blender/castle_interiors.py  ->  data/world/castle_interiors.json
Układ jak w planie: metry Blendera, x wschód, y północ, z góra; Godot = (x, z, -y). Obrót w stopniach przeciwnie do zegara,
0 = przód ku -Y. Skrypt sam sprawdza: granice pokoju, zderzenia, drzwi, okna, pasy schodów i drogę kapsuły 0.45 m (siatka 0.1 m).
Kod wyjścia 1 = są błędy; JSON i tak powstaje, żeby praca nie ginęła.
"""
import ast
import json
import math
import os
import struct
import sys
from collections import deque

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from castle_plan import ANNEX_STAIR, DONJON_STAIR, TOWERS, tower_stair  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
PLAN = json.load(open(os.path.join(ROOT, "data", "world", "castle_plan.json"), encoding="utf-8"))
OUT = os.path.join(ROOT, "data", "world", "castle_interiors.json")
ROOMS = {r["id"]: r for r in PLAN["pokoje"]}

MAX_PROPS, MAX_LIGHTS, MAX_SHADOWS = 420, 75, 10
RADIUS = 0.45                                   # promień kapsuły gracza
DOOR_FREE = 0.9
BRIGHT = 1.35                                   # wspólny mnożnik energii świateł, dobrany w podglądzie FPP
FIRE, CANDLE, COLD, GREEN, EMBER = "#ff9a4a", "#ffb066", "#9fb8e0", "#93cf7a", "#ff8a44"

# --- wymiary rekwizytów ----------------------------------------------------------------------------------------------
FOLDERS = ("castle/props", "village", "farm", "props")
WALL_SPAN = {"tapestry_a": (-3.0, 0.0), "tapestry_b": (-3.0, 0.0), "tapestry_c": (-3.0, 0.0), "banner_long": (-4.0, 0.0), "shield_wall": (-0.45, 0.45),
             "kitchen_shelf": (0.0, 1.2), "hanging_pots": (-0.8, 0.0), "stained_window": (0.0, 3.0), "wall_relief": (-0.7, 0.7), "shackles": (-1.2, 0.0),
             "skeleton_sitting": (0.0, 0.9), "gargoyle": (-0.35, 0.35), "wall_torch": (-0.2, 0.4), "wall_sconce": (-0.1, 0.25)}
FLAME = {"wall_torch": (0, -0.27, 0.42), "wall_sconce": (0, -0.18, 0.28), "lantern_hanging": (0, 0, -0.5), "candelabra": (0, 0, 1.75), "candles_cluster": (0, 0, 0.3),
         "chandelier": (0, 0, -1.2), "fireplace_great": (0, -0.35, 0.6), "forge": (0, -0.3, 1.2), "stone_brazier": (0, 0, 1.05), "lantern_post": (0.42, 0, 1.75),
         "cauldron": (0, 0, 0.75)}


def _sizes():
    """Tabela SIZES z generatora rekwizytów (bez uruchamiania Blendera)."""
    tree = ast.parse(open(os.path.join(HERE, "generate_castle_props.py"), encoding="utf-8").read())
    for n in tree.body:
        if isinstance(n, ast.Assign) and getattr(n.targets[0], "id", "") == "SIZES":
            return ast.literal_eval(n.value)
    return {}


SIZES = _sizes()
SIZES.setdefault("wall_relief", (0.9, 0.12, 1.4, "w"))
_cache = {}


def _glb(path):
    """Granice siatek i znaczniki ognia z nagłówka GLB, w układzie Blendera."""
    with open(path, "rb") as h:
        n = struct.unpack("<I", h.read(16)[12:16])[0]
        h.read(4)
        j = json.loads(h.read(n))
    lo, hi = [1e9] * 3, [-1e9] * 3
    for m in j["meshes"]:
        if m["name"].startswith("col"):
            continue
        for p in m["primitives"]:
            a = j["accessors"][p["attributes"]["POSITION"]]
            for i in range(3):
                lo[i], hi[i] = min(lo[i], a["min"][i]), max(hi[i], a["max"][i])
    fl = [q.get("translation", [0, 0, 0]) for q in j["nodes"] if q.get("name", "").startswith("MARK_flame")]
    fl = [sum(q[0] for q in fl) / len(fl), -sum(q[2] for q in fl) / len(fl), max(q[1] for q in fl)] if fl else None
    return (lo[0], hi[0], -hi[2], -lo[2], lo[1], hi[1]), fl


def model(name):
    """(ścieżka res://, granice x0 x1 y0 y1 z0 z1, rodzaj f/w/h, płomień, czy plik istnieje)."""
    if name in _cache:
        return _cache[name]
    folder, _, base = name.rpartition("/")
    kind = SIZES[base][3] if base in SIZES and not folder else "f"
    rel = "assets/models/%s/%s.glb" % (folder or "castle/props", base)
    path = os.path.join(ROOT, rel)
    if os.path.exists(path):
        b, fl = _glb(path)
    else:
        w, d, h, kind = SIZES[base]
        z = (0.0, h) if kind == "f" else ((-h, 0.0) if kind == "h" else WALL_SPAN[base])
        b, fl = ((-w / 2, w / 2, -d, 0.0) if kind == "w" else (-w / 2, w / 2, -d / 2, d / 2)) + z, None
    _cache[name] = ("res://" + rel, b, kind, fl or FLAME.get(base), os.path.exists(path))
    return _cache[name]


# --- pokoje i ustawianie ---------------------------------------------------------------------------------------------
PROPS, LIGHTS, ERRORS = [], [], []


def facing(x, y, tx, ty):
    """Obrót, przy którym przód rekwizytu z (x, y) patrzy na (tx, ty)."""
    return math.degrees(math.atan2(tx - x, -(ty - y))) % 360.0


class Prop:
    def __init__(self, room, name, x, y, z, rot, s, flags):
        self.room, self.name, self.x, self.y, self.z, self.rot, self.s = room, name, x, y, z, rot % 360.0, s
        self.path, self.b, self.kind, self.flame, self.exists = model(name)
        self.flags = flags
        base = name.rpartition("/")[2]
        self.base = base
        self.id = "%s_%s_%d" % (room.id, base, sum(1 for p in PROPS if p.room is room and p.base == base) + 1)
        PROPS.append(self)

    def world(self, lx, ly, lz=0.0):
        a = math.radians(self.rot)
        c, s = math.cos(a), math.sin(a)
        return (self.x + (lx * c - ly * s) * self.s, self.y + (lx * s + ly * c) * self.s, self.z + lz * self.s)

    def corners(self):
        x0, x1, y0, y1 = self.b[:4]
        return [self.world(*q)[:2] for q in ((x0, y0), (x1, y0), (x1, y1), (x0, y1))]

    def span(self):
        return self.z + self.b[4] * self.s, self.z + self.b[5] * self.s

    def light(self, colour=FIRE, reach=6.0, energy=1.6, shadow=False, flicker=True, up=0.08):
        fx, fy, fz = self.flame
        if self.base == "fireplace_great":                  # przed węgarami, żeby żar oświetlał pokój, a nie tylko wnętrze paleniska
            fy, fz = self.b[2] - 0.12, 0.75
        p = self.world(fx, fy, fz)
        LIGHTS.append(dict(pokoj=self.room.id, poz=[round(p[0], 3), round(p[1], 3), round(p[2] + up, 3)], kolor=colour, zasieg=reach, energia=round(energy * BRIGHT, 2),
                           cien=shadow, migotanie=flicker, zrodlo=self.id))
        return self


SIDES = {"N": (0, 1), "S": (0, -1), "E": (1, 0), "W": (-1, 0)}


class Room:
    """Pokój: rect [x0, y0, x1, y1] albo ośmiobok (środek, apotema)."""

    def __init__(self, rid):
        r = ROOMS[rid]
        self.id, self.z, self.h, self.r = rid, r["z"], r["wysokosc"], r
        self.oct = None
        if "prostokat" in r:
            self.rect = r["prostokat"]
        elif "wieza" in r or "oktagon" in r:
            self.c = r.get("srodek") or r["oktagon"]
            self.a = r["apotema"]
            self.oct = True
            self.rect = [self.c[0] - self.a, self.c[1] - self.a, self.c[0] + self.a, self.c[1] + self.a]
        elif "pas" in r:
            self.rect = None
        self.cx, self.cy = ((self.rect[0] + self.rect[2]) / 2, (self.rect[1] + self.rect[3]) / 2) if self.rect else (0, 0)

    def poly(self):
        if self.oct:
            R = self.a / math.cos(math.pi / 8)
            return [(self.c[0] + R * math.cos(math.radians(22.5 + 45 * i)), self.c[1] + R * math.sin(math.radians(22.5 + 45 * i))) for i in range(8)]
        if self.rect:
            x0, y0, x1, y1 = self.rect
            return [(x0, y0), (x1, y0), (x1, y1), (x0, y1)]
        (ax, ay), (bx, by) = self.r["pas"]
        L = math.hypot(bx - ax, by - ay)
        n = (-(by - ay) / L * self.r["glebokosc"], (bx - ax) / L * self.r["glebokosc"])
        return [(ax, ay), (bx, by), (bx + n[0], by + n[1]), (ax + n[0], ay + n[1])]

    # -- ustawianie: f = na podłodze, w = na ścianie, s = tyłem do ściany, h = pod sufitem
    def f(self, name, x, y, rot=0.0, na=0.0, s=1.0, **fl):
        return Prop(self, name, x, y, self.z + na, rot, s, fl)

    def _wall(self, side, t):
        """Punkt ściany i kierunek do wnętrza. Prostokąt: side N/S/E/W, t = współrzędna planu; ośmiobok: side = kąt, t = przesunięcie."""
        if isinstance(side, str):
            nx, ny = SIDES[side]
            x0, y0, x1, y1 = self.rect
            p = {"N": (t, y1), "S": (t, y0), "E": (x1, t), "W": (x0, t)}[side]
        else:
            nx, ny = math.cos(math.radians(side)), math.sin(math.radians(side))
            if self.oct:
                p = (self.c[0] + nx * self.a - ny * t, self.c[1] + ny * self.a + nx * t)
            else:                                           # pas stajni: ściana p0-p1, t = odległość od p0
                (ax, ay), (bx, by) = self.r["pas"]
                L = math.hypot(bx - ax, by - ay)
                p = (ax + (bx - ax) * t / L, ay + (by - ay) * t / L)
        return p, (-nx, -ny)

    def w(self, side, name, t, up, s=1.0, **fl):
        (px, py), n = self._wall(side, t)
        return Prop(self, name, px + n[0] * 0.004, py + n[1] * 0.004, self.z + up, math.degrees(math.atan2(n[0], -n[1])), s, dict(fl, side=side, t=t))

    def s(self, side, name, t, gap=0.03, turn=0.0, na=0.0, s=1.0, **fl):
        (px, py), n = self._wall(side, t)
        b, a = model(name)[1], math.radians(turn)            # najdalej wysunięty ku ścianie narożnik obróconej podstawy
        d = gap + max(x * math.sin(a) + y * math.cos(a) for x in b[:2] for y in b[2:4]) * s
        return Prop(self, name, px + n[0] * d, py + n[1] * d, self.z + na, math.degrees(math.atan2(n[0], -n[1])) + turn, s, dict(fl, side=side, t=t))

    def h_(self, name, x, y, up, rot=0.0, s=1.0, **fl):
        return Prop(self, name, x, y, self.z + up, rot, s, fl)

    def p(self, name, r, ang, rot=0.0, na=0.0, s=1.0, **fl):
        """Ośmiobok: biegunowo od osi."""
        return self.f(name, self.c[0] + r * math.cos(math.radians(ang)), self.c[1] + r * math.sin(math.radians(ang)), rot, na, s, **fl)


USED = {}


def R(rid):
    USED[rid] = Room(rid)
    return USED[rid]


# --- dom główny: parter ----------------------------------------------------------------------------------------------
def wielka_sala():
    r = R("wielka_sala")
    r.f("throne", -8.75, -12.5, 90, na=0.4)
    r.w("W", "tapestry_b", -12.5, 3.5)
    r.f("candelabra", -8.95, -13.95, 0, na=0.4).light(CANDLE, 6.0, 1.6)
    r.f("high_chair", -8.9, -10.95, 78, na=0.4)                     # krzesło doradcy, lekko odwrócone ku tronowi
    r.s("W", "armor_stand", -9.45, turn=-12)
    r.f("carpet_runner", -1.75, -12.5, 90, na=0.022)
    # ława północna: ktoś odszedł od stołu, krzesło stoi bokiem
    r.f("long_table", -2.35, -10.45, 0)
    r.f("village/bench", -3.3, -9.72, 0)
    r.f("high_chair", -3.4, -11.28, 176)
    r.f("high_chair", -1.7, -11.36, 214)
    r.f("candles_cluster", -2.0, -10.5, 40, na=0.735, stol=1)
    # stoły południowe, przy kominku
    r.f("long_table", -3.55, -15.05, 0)
    r.f("high_chair", -4.7, -14.22, 2)
    r.f("high_chair", -2.6, -14.2, 354)
    r.f("village/bench", -3.9, -15.8, 180)
    r.f("high_chair", -2.2, -15.92, 187)
    r.f("candles_cluster", -4.4, -15.1, 0, na=0.737, stol=1)
    r.f("long_table", 1.05, -15.2, 3)
    r.f("village/bench", 0.6, -14.46, 2)
    r.f("high_chair", 2.4, -14.36, 14)
    r.s("S", "fireplace_great", -1.9, gap=0.0).light(EMBER, 8.0, 3.2, shadow=True)
    r.s("S", "village/woodpile", -4.75, s=0.8)
    r.h_("chandelier", -4.1, -13.0, 6.3, 10).light(CANDLE, 9.0, 3.0, shadow=True)
    r.h_("chandelier", 1.6, -13.0, 6.1, 37).light(CANDLE, 9.0, 2.6)
    # ściana północna pod galerią
    r.w("N", "tapestry_a", -4.0, 3.45)
    r.w("N", "wall_torch", -7.4, 2.0).light(FIRE, 6.0, 1.5)
    # ściana południowa: chorągwie między oknami, tarcze w blendach
    r.w("S", "banner_long", -5.9, 5.75)
    r.w("S", "banner_long", 2.1, 5.75)
    r.w("S", "shield_wall", 3.4, 2.1)
    r.s("S", "village/bench", -7.2)
    r.s("S", "village/barrel", 4.25)
    # przy wejściu
    r.w("E", "wall_torch", -10.55, 2.1).light(FIRE, 6.0, 1.5)
    r.w("E", "wall_torch", -14.45, 2.1)
    r.w("E", "tapestry_a", -16.6, 4.3)


def kuchnia():
    r = R("kuchnia")
    r.s("N", "fireplace_great", -13.2, gap=0.0, s=0.93).light(EMBER, 7.0, 3.0, shadow=True)
    r.f("kitchen_table", -12.75, -16.25, 8)
    r.f("village/bench", -12.9, -16.98, 184)
    r.s("W", "cask_rack", -17.24, s=0.84)
    r.s("W", "village/barrel", -14.42, s=0.88)
    r.w("E", "kitchen_shelf", -17.1, 1.35)
    r.w("E", "hanging_pots", -13.95, 2.3)
    r.h_("hams_herbs", -14.0, -16.0, 3.45, 80)
    r.f("props/grain_sacks", -10.95, -13.85, 285, s=0.85)
    r.f("candles_cluster", -13.68, -16.13, 20, na=0.81, s=0.62, stol=1).light(CANDLE, 4.5, 0.9)


def klatka():
    r = R("klatka")
    r.h_("chandelier", -13.05, -9.55, 12.4, 15, wysoko=1).light(CANDLE, 9.0, 3.0, shadow=True)
    r.w("N", "wall_torch", -11.6, 2.0).light(FIRE, 6.0, 1.5)
    r.w("N", "shield_wall", -14.75, 2.0)
    r.w("N", "wall_torch", -11.6, -2.0, poza=1).light(FIRE, 6.0, 1.3)
    r.w("N", "tapestry_c", -11.4, 7.3, poza=1, wysoko=1)
    r.w("N", "banner_long", -11.3, 12.0 - 0.45, s=0.85, poza=1)


# --- dom główny: piętra ----------------------------------------------------------------------------------------------
def galeria():
    r = R("galeria")
    r.w("N", "tapestry_a", -5.4, 3.3)
    r.s("N", "armor_stand", -1.4, turn=10)
    r.w("N", "shield_wall", 2.1, 1.9)
    r.w("W", "tapestry_b", -12.2, 3.3)
    r.w("W", "wall_sconce", -10.3, 1.7).light(CANDLE, 6.0, 1.3)
    r.s("W", "bookshelf_low", -13.8)
    r.f("high_chair", -8.4, -17.55, 160)                            # krzesło odwrócone ku sali: dobre miejsce do podsłuchiwania


def biblioteka():
    r = R("biblioteka")
    r.s("W", "bookshelf", -17.08)
    r.s("W", "bookshelf", -13.92)
    r.s("N", "bookshelf", -14.45)
    r.s("S", "bookshelf", -14.5)
    r.s("E", "bookshelf_low", -17.2)
    r.s("E", "bookshelf", -13.95)
    r.f("rug", -12.95, -15.95, 12)
    r.f("desk", -12.7, -16.1, 14)
    r.f("high_chair", -12.55, -15.3, 335)
    r.f("candles_cluster", -13.2, -16.15, 70, na=0.713, stol=1).light(CANDLE, 6.0, 1.6)
    r.s("S", "chest_iron", -12.35)


def korytarz():
    r = R("korytarz")
    r.f("carpet_runner", -4.9, -8.05, 90)
    r.w("S", "tapestry_c", -3.4, 3.35)
    r.w("S", "tapestry_a", -0.4, 3.35)
    r.s("S", "village/bench", -3.4)
    r.w("S", "wall_sconce", -5.1, 1.7).light(CANDLE, 5.5, 1.3)
    r.w("S", "wall_sconce", 2.85, 1.7).light(CANDLE, 5.5, 1.3)
    r.s("N", "armor_stand", -6.1, turn=-6)
    r.w("E", "tapestry_b", -8.1, 3.35)


def rada():
    r = R("rada")
    r.f("rug", -6.35, -14.3, 92, s=1.25)
    r.f("map_table", -6.35, -14.3, 90)
    r.f("high_chair", -5.4, -14.9, 268)
    r.f("high_chair", -5.42, -13.85, 280)
    r.f("high_chair", -7.28, -14.75, 90)
    r.f("high_chair", -7.55, -13.55, 62)                            # odsunięte, jakby ktoś wstał w gniewie
    r.h_("chandelier", -6.35, -14.3, 3.45, 22, s=0.85).light(CANDLE, 8.0, 2.6, shadow=True)
    r.w("E", "tapestry_b", -14.3, 3.35)
    r.w("E", "shield_wall", -12.4, 2.0)
    r.s("E", "chest_iron", -16.7)
    r.s("N", "bookshelf", -8.5)


def komnata_pana():
    r = R("komnata_pana")
    r.s("W", "bed_canopy", -13.3)
    r.s("W", "wardrobe", -15.9)
    r.f("chest_iron", 1.42, -13.35, 92)
    r.s("E", "fireplace_great", -16.55, gap=0.0, s=0.8).light(EMBER, 7.0, 2.8, shadow=True)
    r.f("rug", 2.45, -16.45, 88)
    r.f("high_chair", 1.75, -15.95, 98)
    r.s("S", "desk", 0.95, gap=0.1)
    r.f("high_chair", 1.2, -16.95, 194)
    r.f("candles_cluster", 0.45, -17.8, 0, na=0.713, stol=1).light(CANDLE, 5.5, 1.3)
    r.s("W", "washstand", -11.7)
    r.w("N", "tapestry_a", -0.25, 3.35)
    r.s("N", "bookshelf_low", 3.5)
    r.s("E", "armor_stand", -12.7, turn=-15)


def kaplica():
    """Sala pamięci rodu: stół pamięci pod rzeźbionym herbem, kroniki, sztandar, tarcza i posąg przodka; nic religijnego."""
    r = R("kaplica")
    r.s("S", "memorial_table", -13.05, gap=0.05, na=0.02)
    r.w("S", "wall_relief", -13.05, 2.3)
    r.f("candelabra", -14.55, -17.5, 0, na=0.02).light(CANDLE, 6.5, 1.8, shadow=True)
    r.f("stone_vase", -11.6, -17.8, 0, na=0.02, s=0.8)
    r.f("knight_statue", -15.1, -13.75, 42, na=0.02, s=0.62)
    r.w("W", "banner_long", -17.2, 3.35, s=0.78)
    r.s("E", "bookshelf_low", -17.25, na=0.02)
    r.f("bench_low", -12.75, -14.55, 184, na=0.02)
    r.s("N", "village/bench", -11.4, na=0.02)
    r.w("N", "tapestry_c", -13.1, 3.4)
    r.w("N", "shield_wall", -11.3, 1.95)
    r.w("E", "wall_sconce", -13.9, 1.7).light(CANDLE, 5.0, 1.1)


def dormer(r, x):
    """Słaby zimny poblask z północnej lukarny, bez cienia."""
    LIGHTS.append(dict(pokoj=r.id, poz=[x, -9.0, r.z + 3.75], kolor=COLD, zasieg=6.0, energia=1.1, cien=False, migotanie=False, zrodlo="lukarna"))


def strych():
    r = R("strych")
    r.h_("lantern_hanging", -6.0, -13.4, 2.75).light(CANDLE, 8.5, 2.9)
    dormer(r, -7.2)
    r.s("S", "wardrobe", -8.4, turn=9, gap=0.15)
    r.f("props/crate", -4.6, -7.5, 12)
    r.f("village/barrel", -8.95, -10.3, 0)
    r.s("E", "props/cart_wheel", -14.4, gap=0.12)
    r.s("E", "armor_stand", -12.3, turn=33)
    r.f("bookshelf_low", -5.0, -16.4, 215)
    r.f("chest_iron", -8.9, -14.2, 70)
    r.f("props/grain_sacks", -6.4, -17.5, 200, s=0.9)
    r.f("high_chair", -6.4, -14.9, 118)


def ukryta_komnata():
    """Ktoś ukrywał się tu z dzieckiem: duże i małe posłanie, warta przy schodach, spakowany kufer."""
    r = R("ukryta_komnata")
    r.s("E", "cell_cot", -8.6)
    r.f("cell_cot", 4.35, -10.6, 90, s=0.62)                        # małe posłanie tuż przy dużym
    r.f("candles_cluster", 3.55, -10.0, 0, s=0.7).light(CANDLE, 5.5, 1.3)
    r.s("E", "desk", -14.9)
    r.f("high_chair", 3.6, -14.75, 65)
    r.f("candles_cluster", 4.35, -14.45, 0, na=0.713, stol=1).light(CANDLE, 8.0, 2.2)
    r.f("high_chair", 0.9, -8.6, 285)                               # krzesło warty, twarzą do włazu
    dormer(r, -1.8)
    r.f("arrow_barrel", 1.35, -7.75, 0)
    r.f("chest_iron", -0.9, -13.6, 262)                             # spakowany kufer tuż przy zejściu
    r.s("S", "bookshelf_low", 2.6)
    r.f("bucket", 1.6, -17.8, 0)
    r.f("props/amphora", -0.9, -17.5, 0)


# --- loch i sekrety przybudówki --------------------------------------------------------------------------------------
def loch():
    r = R("straznica_lochu")
    r.f("warden_table", -7.0, -9.3, 96)
    r.f("high_chair", -7.75, -9.15, 97)
    r.f("high_chair", -6.75, -8.05, 340)
    r.w("E", "wall_torch", -10.95, 2.0).light(FIRE, 6.5, 1.7)
    r.s("W", "props/weapon_rack", -11.6)
    r.f("stocks", -7.35, -16.9, 28)
    r.w("S", "shackles", -8.9, 2.1)
    r.s("W", "bucket", -17.6)
    r.s("E", "village/barrel", -14.5)

    r = R("korytarz_cel")
    r.w("E", "wall_torch", -12.0, 2.42).light(FIRE, 8.0, 2.6)
    r.h_("lantern_hanging", -3.0, -12.5, 3.45).light(CANDLE, 8.0, 3.2)

    r = R("cela_1")
    r.s("W", "cell_cot", -16.8)
    r.s("S", "bucket", -2.75)
    r.w("S", "shackles", -4.1, 1.9)
    r = R("cela_2")
    r.w("S", "skeleton_sitting", -0.9, 0.0)
    r.w("S", "shackles", 0.45, 1.9)
    r = R("cela_3")
    r.h_("hanging_cage", 3.5, -16.75, 3.45, 24)
    r.w("E", "shackles", -15.2, 1.9)
    r.f("bucket", 2.0, -17.9, 0, s=0.9)
    r = R("cela_4")
    r.f("bucket", -5.2, -7.15, 0)
    r.w("W", "shackles", -9.0, 1.9)
    r = R("cela_5")
    r.s("N", "cell_cot", -0.7)
    r.f("bucket", 0.95, -7.05, 0)
    r = R("cela_6")
    r.s("N", "cell_cot", 2.6)

    r = R("klucznik")
    r.s("S", "warden_table", -12.6)
    r.f("high_chair", -12.4, -17.1, 192)
    r.f("candles_cluster", -13.0, -17.9, 0, na=0.757, s=0.9, stol=1).light(CANDLE, 6.0, 1.6)
    r.s("N", "cell_cot", -14.5)
    r.s("N", "chest_iron", -12.7)
    r.s("N", "bookshelf_low", -11.2)


def przybudowka():
    r = R("skarbiec")
    r.s("E", "treasure_open", -13.72)
    r.s("E", "chest_iron", -12.52, turn=-5)
    r.s("S", "treasure_open", -18.95, turn=6)
    r.f("gold_pile", -20.3, -15.86, 0)
    r.s("S", "treasure_open", -21.72, turn=-5)
    r.f("gold_pile", -21.0, -13.0, 95, s=1.2)
    r.f("armor_stand", -21.8, -11.6, 60)
    r.f("knight_statue", -22.0, -14.75, 80, s=0.6)
    r.w("S", "shield_wall", -20.4, 1.9)
    r.f("candles_cluster", -20.05, -13.9, 0, s=0.7).light(CANDLE, 6.5, 3.0)
    r.h_("lantern_hanging", -19.9, -12.9, 3.45).light(COLD, 8.0, 2.2, shadow=True, flicker=False)

    r = R("relikwiarz")
    r.f("props/crate", -17.6, -13.3, 6)
    r.f("props/crate", -17.62, -13.26, 24, na=0.817, s=0.8)
    r.s("S", "wardrobe", -19.0, turn=-7, gap=0.12)
    r.s("S", "bookshelf", -21.2)
    r.f("cask_rack", -20.4, -12.0, 5)
    r.f("props/amphora", -21.9, -13.0, 0)
    r.f("props/grain_sacks", -20.4, -13.6, 160, s=0.9)
    r.f("candles_cluster", -18.45, -12.75, 0).light(CANDLE, 6.0, 1.3)  # ktoś tu był niedawno

    r = R("tajne_studium")
    r.f("rug", -20.0, -13.5, 95, s=1.1)
    r.f("desk", -19.85, -13.3, 268)
    r.f("high_chair", -19.0, -13.45, 262)
    r.f("candles_cluster", -19.95, -12.75, 0, na=0.716, stol=1).light(CANDLE, 6.5, 1.8)
    r.s("E", "bookshelf", -13.35)
    r.s("S", "bookshelf", -18.75)
    r.s("S", "bookshelf", -20.4)
    r.s("S", "chest_iron", -21.85)
    r.f("armillary", -21.75, -11.75, 20)


def cysterna():
    r = R("cysterna")
    r.f("bucket", 9.0, 5.7, 20)
    r.w(315, "skeleton_sitting", 0.6, 0.0)
    r.w(135, "shackles", 0.0, 1.9)
    r.w(45, "wall_torch", 0.0, 2.0).light(FIRE, 5.0, 0.8)
    LIGHTS.append(dict(pokoj=r.id, poz=[9.5, 2.5, -1.1], kolor=COLD, zasieg=8.0, energia=3.2, cien=True, migotanie=False, zrodlo="studnia"))


# --- donżon ----------------------------------------------------------------------------------------------------------
def donzon():
    r = R("donzon_0")
    r.s("S", "props/weapon_rack", -22.7)
    r.s("S", "props/weapon_rack", -20.9)
    r.w("S", "shield_wall", -21.8, 2.55)
    r.w("S", "wall_torch", -19.0, 2.0).light(FIRE, 8.5, 3.0)
    r.s("E", "armor_stand", -5.9)
    r.s("E", "armor_stand", -3.8, turn=12)
    r.f("arrow_barrel", -23.75, -6.9, 0)
    r.f("props/anvil_stump", -21.4, -5.1, 40)
    r.f("warden_table", -22.2, -3.65, 2)

    r = R("donzon_4")
    r.f("warden_table", -21.3, -4.9, 12)
    r.f("village/bench", -21.5, -4.2, 14)
    r.f("village/bench", -21.0, -5.72, 187)
    r.s("S", "bunk_bed", -21.95)
    r.w("S", "wall_torch", -20.0, 2.0).light(FIRE, 7.0, 2.0)
    r.f("village/barrel", -18.85, -5.95, 0)
    r.s("E", "village/bench", -4.6)

    r = R("donzon_8")
    r.f("rug", -21.2, -4.6, 6)
    r.f("desk", -21.2, -4.5, 0)
    r.f("high_chair", -21.05, -3.72, 352)
    r.f("candles_cluster", -21.7, -4.45, 0, na=0.713, stol=1).light(CANDLE, 6.5, 1.9)
    r.s("S", "bookshelf", -22.6)
    r.s("S", "bookshelf", -20.75)
    r.s("E", "chest_iron", -4.6)
    r.w("E", "shield_wall", -5.9, 1.9)

    r = R("donzon_12")
    r.f("map_table", -21.2, -5.0, 0, s=1.15)
    r.h_("chandelier", -21.2, -5.0, 3.45, 5, s=0.85).light(CANDLE, 8.0, 2.4)
    r.f("high_chair", -22.75, -4.9, 95)
    r.f("high_chair", -20.6, -4.05, 0)
    r.f("high_chair", -21.5, -5.98, 170)
    r.s("S", "bookshelf", -22.9)
    r.s("E", "armillary", -6.15)
    r.w("S", "tapestry_b", -19.2, 3.3, s=0.6)

    r = R("donzon_16")
    r.s("S", "bookshelf", -22.7)
    r.f("bookshelf", -22.35, -5.3, 90)
    r.f("bookshelf", -22.78, -5.3, 270)
    r.f("bookshelf", -21.0, -4.6, 90)
    r.s("E", "bookshelf_low", -6.35)
    r.s("E", "desk", -4.6, gap=0.05)
    r.f("high_chair", -19.42, -4.75, 80)
    r.f("candles_cluster", -18.8, -4.2, 0, na=0.713, stol=1).light(CANDLE, 6.5, 1.8)
    r.s("S", "chest_iron", -19.1)

    r = R("donzon_20")
    r.s("S", "alchemy_table", -22.5)
    r.f("props/cauldron", -21.1, -4.6, 0).light(GREEN, 5.5, 1.5, flicker=False, up=0.25)
    r.w("E", "kitchen_shelf", -6.0, 1.3, s=0.9)
    r.h_("hams_herbs", -20.0, -3.2, 3.45, 8)
    r.f("armillary", -18.95, -4.5, 0, okno=1)
    r.f("desk", -22.9, -5.2, 80)
    r.f("candles_cluster", -22.95, -4.8, 0, na=0.713, s=0.9, stol=1).light(CANDLE, 5.5, 1.5)
    r.f("props/amphora", -19.7, -6.2, 0)
    r.s("S", "chest_iron", -19.4)

    r = R("donzon_24")
    r.h_("lantern_hanging", -21.0, -5.4, 3.45).light(CANDLE, 7.0, 2.3)
    r.s("S", "cell_cot", -22.6)
    r.s("E", "arrow_barrel", -5.8)
    r.f("chest_iron", -23.6, -5.3, 95)
    r.f("props/crate", -20.8, -3.2, 20, s=0.9)

    r = R("donzon_szczyt")
    r.f("banner_pole", -20.6, -5.0, 60)
    r.f("props/crate", -18.95, -7.55, 10, s=0.9)
    r.s("E", "village/bench", -4.0)


# --- wieże -----------------------------------------------------------------------------------------------------------
def wieza_se():
    r = R("wieza_SE_0")
    r.s(0, "village/barrel", 0.85)
    r.s(0, "village/barrel", 0.06, turn=12)
    r.s(45, "props/crate", 0.5, turn=6)
    r.s(90, "props/grain_sacks", -0.5, turn=8)
    r.p("farm/wheelbarrow", 1.35, 262, 20, s=0.85)
    r.h_("lantern_hanging", r.cx, r.cy, 3.45).light(CANDLE, 7.0, 2.3)

    r = R("wieza_SE_4")
    r.s(225, "props/weapon_rack", 0.0)
    r.s(180, "arrow_barrel", -0.85)
    r.p("archery_target", 1.45, 285, 105, s=0.85)
    r.w(225, "wall_torch", -1.15, 2.0).light(FIRE, 7.0, 2.0)

    r = R("wieza_SE_8")
    r.s(315, "village/bench", 0.4)
    r.w(315, "wall_torch", -0.35, 2.0).light(FIRE, 7.0, 2.0)
    r.s(45, "props/weapon_rack", 0.0)
    r.p("arrow_barrel", 2.0, 250, 0)

    r = R("wieza_SE_12")
    r.s(135, "bunk_bed", 0.0)
    r.s(180, "cell_cot", 0.1)
    r.p("chest_iron", 2.05, 60, 150)
    r.p("candles_cluster", 2.05, 60, 0, na=0.626, s=0.8, stol=1).light(CANDLE, 6.0, 1.7)
    r.p("high_chair", 1.6, 105, 200)

    r = R("wieza_SE_16")
    r.s(315, "props/crate", -0.8, turn=8)
    r.s(270, "arrow_barrel", 0.65)
    r.s(270, "arrow_barrel", 1.22, turn=10, s=0.95)
    r.p("winch", 1.2, 160, 160, s=0.8)
    r.h_("lantern_hanging", r.cx + 0.3, r.cy, 3.45).light(CANDLE, 7.0, 2.2)

    r = R("wieza_SE_szczyt")
    r.f("ballista", 24.55, -14.2, 45)
    r.s(0, "arrow_barrel", 0.0)


def wieza_ne():
    r = R("wieza_NE_-4")
    r.s(0, "props/crate", 0.4, turn=14)
    r.s(0, "village/barrel", -0.7)
    r.s(45, "props/amphora", 0.0)
    r.w(90, "skeleton_sitting", 0.3, 0.0)
    r.w(90, "wall_torch", -0.9, 2.0).light(FIRE, 5.0, 0.9)

    r = R("wieza_NE_0")
    r.s(315, "props/crate", -0.4, turn=5)
    r.s(0, "props/crate", -0.75, turn=85, s=0.9)
    r.w(315, "shield_wall", 0.8, 1.9)
    r.w(315, "wall_torch", -1.1, 2.0).light(FIRE, 7.0, 1.9)
    r.p("chest_iron", 1.75, 62, 240)

    r = R("wieza_NE_4")
    r.s(135, "props/grain_sacks", 0.1, turn=6)
    r.s(135, "village/barrel", -1.1)
    r.s(180, "village/barrel", 0.9, turn=30)
    r.h_("hams_herbs", r.cx - 1.4, r.cy + 1.0, 3.45, 30)
    r.h_("lantern_hanging", r.cx, r.cy - 0.2, 3.45).light(CANDLE, 6.5, 2.1)

    r = R("wieza_NE_8")
    r.s(45, "village/bench", -0.35)
    r.s(315, "armor_stand", 0.4, turn=-8)
    r.w(45, "wall_torch", 0.45, 2.0).light(FIRE, 7.0, 1.9)
    r.p("warden_table", 1.35, 140, 50)

    r = R("wieza_NE_12")
    r.s(180, "bed_canopy", 0.0, s=0.9)
    r.s(225, "washstand", 0.55)
    r.p("rug", 1.0, 340, 95, s=0.8)
    r.p("desk", 1.75, 335, 65, s=0.9)
    r.p("high_chair", 1.1, 343, 72)
    r.p("candles_cluster", 1.75, 322, 0, na=0.642, s=0.8, stol=1).light(CANDLE, 6.0, 1.7)

    r = R("wieza_NE_16")
    r.p("map_table", 0.55, 10, 100, s=0.9)
    r.p("high_chair", 1.15, 200, 85)
    r.p("candles_cluster", 0.75, 50, 0, na=0.72, s=0.8, stol=1).light(CANDLE, 6.5, 1.8)
    r.s(90, "armor_stand", -0.25, turn=10)
    r.s(0, "chest_iron", 0.0)
    r.s(45, "bookshelf_low", 0.0, okno=1)

    r = R("wieza_NE_20")
    r.s(225, "arrow_barrel", 0.8)
    r.s(270, "village/bench", 0.0)
    r.s(225, "chest_iron", -0.85)
    r.p("bucket", 1.7, 20, 0)
    r.h_("lantern_hanging", r.cx, r.cy, 3.45).light(CANDLE, 6.5, 2.1)

    r = R("wieza_NE_szczyt")
    r.f("banner_pole", r.cx, r.cy, 45)
    r.s(180, "props/stone_brazier", 0.0, gap=0.25).light(FIRE, 8.0, 2.4)
    r.s(90, "village/bench", 0.0)


def wieza_nw():
    r = R("wieza_NW_0")
    r.s(0, "village/woodpile", 0.2)
    r.s(45, "village/woodpile", 0.1, turn=4, s=0.9)
    r.s(90, "props/crate", 0.5, turn=10)
    r.w(0, "wall_torch", -0.95, 2.0).light(FIRE, 7.0, 1.9)
    r.p("props/chopping_block", 1.7, 160, 40)

    r = R("wieza_NW_4")
    r.w(225, "kitchen_shelf", 0.0, 1.2)
    r.s(225, "kitchen_table", 0.0, s=0.8)
    r.h_("hams_herbs", r.cx - 1.5, r.cy - 1.4, 3.45, 315)
    r.h_("hams_herbs", r.cx + 0.4, r.cy + 1.3, 3.45, 10)
    r.s(270, "chest_iron", 0.2)
    r.p("props/amphora", 2.0, 5, 0, s=0.9)
    r.s(225, "candles_cluster", 0.4, gap=0.25, na=0.65, s=0.7, stol=1).light(CANDLE, 6.5, 1.7)

    r = R("wieza_NW_8")
    r.s(45, "village/bench", 0.0)
    r.s(135, "props/weapon_rack", -0.25)
    r.w(45, "wall_torch", 0.0, 2.1).light(FIRE, 7.0, 1.9)
    r.p("village/barrel", 1.8, 215, 0)

    r = R("wieza_NW_12")
    r.s(270, "cell_cot", 0.0, s=1.05)
    r.s(315, "bookshelf_low", 0.0, okno=1)
    r.p("desk", 1.3, 70, 160)
    r.p("high_chair", 0.55, 65, 160)
    r.p("candles_cluster", 1.35, 48, 0, na=0.713, s=0.85, stol=1).light(CANDLE, 6.0, 1.7)
    r.p("chest_iron", 1.9, 215, 125)

    r = R("wieza_NW_16")
    r.p("armillary", 0.5, 300, 0)
    r.s(180, "desk", -0.55, okno=1)
    r.p("high_chair", 2.0, 190, 95)
    r.s(180, "candles_cluster", -0.15, gap=0.2, na=0.713, s=0.85, stol=1).light(CANDLE, 6.5, 1.8)
    r.p("map_table", 1.6, 20, 20, s=0.75)

    r = R("wieza_NW_20")
    r.s(0, "bookshelf", 0.0)
    r.s(315, "chest_iron", -0.5)
    r.p("armillary", 1.75, 60, 30, s=0.8)
    r.p("telescope", 1.6, 225, 200, s=0.75)
    r.h_("lantern_hanging", r.cx, r.cy, 3.45).light(CANDLE, 6.0, 2.0)

    r = R("wieza_NW_szczyt")
    r.f("telescope", r.cx + 0.1, r.cy + 0.2, 225)
    r.s(180, "desk", 0.0, okno=1)
    r.p("high_chair", 2.15, 178, 95)
    r.s(180, "candles_cluster", 0.45, gap=0.2, na=0.713, s=0.8, stol=1).light(CANDLE, 6.0, 1.5)


# --- brama, koszary, dziedziniec -------------------------------------------------------------------------------------
def brama():
    r = R("wartownia")
    r.s("S", "village/bench", 32.4)
    r.w("S", "shield_wall", 32.4, 1.9)
    r.s("S", "props/weapon_rack", 30.45)
    r.w("S", "wall_torch", 31.55, 2.0).light(FIRE, 6.0, 1.7)

    r = R("odzwierny")
    r.s("N", "cell_cot", 32.63)
    r.s("N", "warden_table", 30.45, s=0.9)
    r.f("high_chair", 31.36, 0.08, 262)
    r.s("N", "candles_cluster", 30.1, gap=0.26, na=0.686, s=0.8, stol=1).light(CANDLE, 5.5, 1.6)
    r.s("W", "bookshelf_low", -0.5)

    r = R("mechanizm")
    r.f("winch", 31.6, -4.4, 90)
    r.w("E", "wall_torch", -3.2, 2.0).light(FIRE, 8.0, 2.2)
    r.w("E", "wall_torch", -5.9, 2.0)
    r.s("E", "arrow_barrel", -6.7)
    r.s("E", "props/crate", -8.75, turn=6)
    r.f("props/cauldron", 30.4, -7.2, 0)

    r = R("taras_bramy")
    r.f("ballista", 31.35, -4.4, 90)
    r.f("arrow_barrel", 31.0, -2.4, 0)
    r.f("props/stone_brazier", 32.6, -7.0, 0)


def koszary():
    r = R("koszary")
    r.s("N", "bunk_bed", -11.4)
    r.s("N", "bunk_bed", -9.0, turn=1.5)
    r.s("N", "bunk_bed", -6.75)
    r.s("W", "props/weapon_rack", 12.6)
    r.s("E", "fireplace_great", 13.65, gap=0.0, s=0.8).light(EMBER, 7.0, 2.6, shadow=True)
    r.f("long_table", -8.1, 13.6, 2, s=0.8)
    r.f("village/bench", -8.6, 14.22, 2)
    r.f("village/bench", -7.6, 12.98, 183)
    r.h_("lantern_hanging", -9.9, 13.6, 2.95).light(CANDLE, 6.5, 2.0)


def dwor():
    r = R("kuznia")
    r.s("N", "forge", -1.0, gap=0.05).light(EMBER, 7.0, 2.6)
    r.f("props/anvil_stump", -0.6, 17.2, 20)
    r.f("village/barrel", 0.55, 18.95, 0)
    r.s("N", "props/weapon_rack", 1.9)
    r.f("warden_table", 2.4, 16.9, 95)

    r = R("stajnia")
    r.s(290, "village/trough", 1.8)                                 # kąt ściany = 19,3 - 90
    r.s(290, "village/trough", 5.2)
    r.s(290, "farm/haystack", 9.1, s=0.85)
    r.f("farm/lantern_post", 12.6, -16.0, 200, poza=1).light(FIRE, 7.0, 1.6)

    r = R("dziedziniec")
    r.f("knight_statue", 12.6, -4.4, 90)
    r.f("training_dummy", -11.6, 6.6, 20)
    r.f("training_dummy", -9.4, 7.4, 340)
    r.f("archery_target", -14.9, 8.3, 95)
    r.f("arrow_barrel", -6.9, 8.6, 0)
    r.f("farm/cart", 2.4, 10.4, 25)
    r.f("props/crate", 0.2, 11.6, 12)
    r.f("props/crate", 0.9, 12.5, 60, s=0.9)
    r.f("farm/wheelbarrow", 11.4, 6.6, 160)
    r.f("props/stone_brazier", 11.0, -8.9, 0, poza=1).light(FIRE, 9.0, 2.6)
    r.f("props/stone_brazier", 11.0, -16.3, 30, poza=1)
    r.f("banner_pole", 11.4, -10.2, 90, poza=1)
    r.f("banner_pole", 11.4, -14.6, 90, poza=1)
    r.f("props/stone_brazier", 24.6, -0.9, 0).light(FIRE, 9.0, 2.4)
    r.f("props/stone_brazier", -5.2, 9.7, 0).light(FIRE, 8.0, 2.2)
    r.f("props/stone_bench", 13.9, 1.0, 250)

    r = R("ogrod")
    r.f("props/stone_bench", -20.2, 3.9, 200)
    r.f("monks/herb_bed", -25.9, 3.1, 82, na=0.08)
    r.f("monks/herb_bed", -23.9, 2.9, 96, na=0.08)
    r.f("monks/skep", -22.2, 4.2, 5, na=0.05)
    r.f("farm/lantern_post", -19.2, 1.8, 120).light(FIRE, 6.5, 1.4)

    r = R("zaulek")
    r.f("village/woodpile", -8.6, -20.2, 0)
    r.f("village/barrel", -10.0, -20.1, 0)
    r.f("props/chopping_block", -5.0, -20.7, 0)
    Prop(r, "wall_torch", -10.7, -19.504, 2.0, 0, 1.0, dict(poza=1)).light(FIRE, 6.0, 1.5)

    r = R("taras_kaplicy")
    r.f("stone_vase", -23.5, -10.3, 40, s=0.85)
    r.f("props/stone_bench", -20.5, -16.5, 180)

    r = R("taras_ganku")
    r.f("stone_vase", 9.0, -7.1, 0)
    r.f("village/bench", 6.35, -12.2, 90)


for _f in (wielka_sala, kuchnia, klatka, galeria, biblioteka, korytarz, rada, komnata_pana, kaplica, strych, ukryta_komnata, loch, przybudowka, cysterna,
           donzon, wieza_se, wieza_ne, wieza_nw, brama, koszary, dwor):
    _f()


# --- sprawdzanie -----------------------------------------------------------------------------------------------------
CHAIRS = {"high_chair", "bench", "wooden_bench", "bench_low", "bucket"}
TABLES = {"long_table", "desk", "map_table", "kitchen_table", "warden_table", "alchemy_table"}


def sat(a, b):
    """Głębokość wzajemnego wejścia dwóch wielokątów wypukłych (<= 0: rozłączne)."""
    best = 1e9
    for poly in (a, b):
        for i in range(len(poly)):
            (x0, y0), (x1, y1) = poly[i], poly[(i + 1) % len(poly)]
            L = math.hypot(x1 - x0, y1 - y0)
            if L < 1e-9:
                continue
            nx, ny = (y1 - y0) / L, -(x1 - x0) / L
            pa, pb = [x * nx + y * ny for x, y in a], [x * nx + y * ny for x, y in b]
            best = min(best, min(max(pa) - min(pb), max(pb) - min(pa)))
    return best


def inside(poly, x, y, margin=0.0):
    """Punkt w wielokącie wypukłym (przeciwnie do zegara), z marginesem do środka."""
    for i in range(len(poly)):
        (x0, y0), (x1, y1) = poly[i], poly[(i + 1) % len(poly)]
        L = math.hypot(x1 - x0, y1 - y0)
        if ((x1 - x0) * (y - y0) - (y1 - y0) * (x - x0)) / L < margin:
            return False
    return True


def rect_poly(x0, y0, x1, y1):
    return [(x0, y0), (x1, y0), (x1, y1), (x0, y1)]


def oriented(cx, cy, nx, ny, w, d):
    """Prostokąt szerokości w, od (cx, cy) na głębokość d w kierunku (nx, ny)."""
    tx, ty = -ny, nx
    q = [(cx - tx * w / 2, cy - ty * w / 2), (cx + tx * w / 2, cy + ty * w / 2), (cx + tx * w / 2 + nx * d, cy + ty * w / 2 + ny * d), (cx - tx * w / 2 + nx * d, cy - ty * w / 2 + ny * d)]
    area = sum(q[i][0] * q[(i + 1) % 4][1] - q[(i + 1) % 4][0] * q[i][1] for i in range(4))
    return q if area > 0 else q[::-1]


def dist_poly(poly, x, y):
    """Odległość punktu od wielokąta (0 w środku)."""
    if inside(poly, x, y):
        return 0.0
    best = 1e9
    for i in range(len(poly)):
        (x0, y0), (x1, y1) = poly[i], poly[(i + 1) % len(poly)]
        L2 = (x1 - x0) ** 2 + (y1 - y0) ** 2
        t = max(0.0, min(1.0, ((x - x0) * (x1 - x0) + (y - y0) * (y1 - y0)) / L2))
        best = min(best, math.hypot(x - x0 - t * (x1 - x0), y - y0 - t * (y1 - y0)))
    return best


def doors_of(room):
    """Drzwi pokoju: (drzwi, punkt na licu ściany, kierunek do wnętrza)."""
    out = []
    for d in PLAN["drzwi"]:
        if abs(d["z"] - room.z) > 0.1:
            continue
        if room.oct:
            if "kierunek" in d and room.r.get("wieza") and d["id"].startswith("wieza_%s_" % room.r["wieza"]):
                a = math.radians(d["kierunek"])
                out.append((d, (room.c[0] + room.a * math.cos(a), room.c[1] + room.a * math.sin(a)), (-math.cos(a), -math.sin(a))))
            continue
        if not room.rect or "kierunek" in d:
            continue
        x0, y0, x1, y1 = room.rect
        x, y = d["x"], d["y"]
        for side, gap, along, lo, hi in (("N", y - y1, x, x0, x1), ("S", y0 - y, x, x0, x1), ("E", x - x1, y, y0, y1), ("W", x0 - x, y, y0, y1)):
            if -0.05 < gap < 1.0 and lo - 0.2 < along < hi + 0.2:
                n = SIDES[side]
                p = {"N": (x, y1), "S": (x, y0), "E": (x1, y), "W": (x0, y)}[side]
                out.append((d, p, (-n[0], -n[1])))
    return out


def windows_of(room):
    """Okna pokoju: (okno, środek na licu, kierunek do wnętrza, szerokość, spód, góra)."""
    out = []
    top = room.z + max(room.h, 2.5) + 0.6
    for w in PLAN["okna"]:
        if room.oct:
            if w.get("wieza") == room.r.get("wieza") and w.get("pietro") == room.z and "wieza" in w:
                a = math.radians(w["kierunek"])
                out.append((w, (room.c[0] + room.a * math.cos(a), room.c[1] + room.a * math.sin(a)), (-math.cos(a), -math.sin(a)), 0.9, room.z + 1.0, room.z + 2.9))
            continue
        if not room.rect or "wieza" in w or not (room.z - 0.1 < w["z"] < top):
            continue
        x0, y0, x1, y1 = room.rect
        for side, gap, along, lo, hi in (("N", w["y"] - y1, w["x"], x0, x1), ("S", y0 - w["y"], w["x"], x0, x1), ("E", w["x"] - x1, w["y"], y0, y1), ("W", x0 - w["x"], w["y"], y0, y1)):
            if -0.05 < gap < 1.0 and lo < along < hi:
                n = SIDES[side]
                p = {"N": (w["x"], y1), "S": (w["x"], y0), "E": (x1, w["y"]), "W": (x0, w["y"])}[side]
                out.append((w, p, (-n[0], -n[1]), w["szer"], w["z"], w["z"] + w["wys"]))
    return out


def solids(room):
    """Nieruchome przeszkody architektury w pokoju: słupy galerii, biegi schodów, otwory, balustrady."""
    out = []
    g = PLAN["galeria"]
    out += [rect_poly(*r) for rid, r, _ in SEATS if rid == room.id]
    if room.id == "wielka_sala":
        posts = [(x, g["north_y0"]) for x in g["posts_n"]] + [(g["west_x1"], y) for y in g["posts_w"]] + [(g["west_x1"], g["north_y0"])]
        out += [rect_poly(x - 0.17, y - 0.17, x + 0.17, y + 0.17) for x, y in posts]
    if room.id == "cysterna":                                # filary i misa z wodą (gracz może z niej wyjść, ale droga idzie brzegiem)
        for a in (45, 135, 225, 315):
            x, y = room.c[0] + 2.95 * math.cos(math.radians(a)), room.c[1] + 2.95 * math.sin(math.radians(a))
            out.append(rect_poly(x - 0.36, y - 0.36, x + 0.36, y + 0.36))
    if room.id == "galeria":
        out.append(rect_poly(g["west_x1"] - 0.1, room.rect[1], room.rect[2], g["north_y0"] + 0.1))
    for k in PLAN["trzymaj_wolne"]:
        if k["z"][0] <= room.z + 0.1 < k["z"][1] and k["co"].startswith(("schody", "tajne")):
            poly = k.get("poly") or rect_poly(*k["rect"])
            if room.id == "strych" or room.id.startswith("komnata"):
                continue
            if room.id.startswith("donzon") and "północny" in k["co"]:
                poly = rect_poly(poly[0][0], poly[0][1], DONJON_STAIR["start_x"], poly[2][1])
            if "przybudówki" in k["co"] and "północny" in k["co"]:
                poly = rect_poly(poly[0][0], poly[0][1], ANNEX_STAIR["start_x"], poly[2][1])
            out.append(poly)
    return out


def landings(room):
    """Miejsca, gdzie schody dochodzą i ruszają: muszą być osiągalne."""
    i, z, out = room.id, room.z, []
    if i.startswith("donzon"):
        out = [(-18.9, -1.7)] if z < 28 else []
        if z > 0:
            out.append((-24.85, -7.2))
    if i == "cysterna":                                      # tunele: środek boku południowego i wschodniego
        out = [(room.c[0], room.c[1] - 3.8), (room.c[0] + 3.8, room.c[1])]
    if i in ("skarbiec", "relikwiarz"):
        out.append((-17.6, -10.2))
    if i in ("relikwiarz", "tajne_studium"):
        out.append((-23.2, -15.5))
    return out


def tower_block(room):
    """Wieża: funkcja (kąt, promień) -> czy pierścień schodów zajmuje to miejsce; i punkty podestów."""
    t = TOWERS[room.r["wieza"]]
    lo, hi = room.r["wolny_wycinek_przy_scianie"]
    s, _ = tower_stair(t, room.z)
    prev, arc = tower_stair(t, room.z - 4)
    end = (prev + arc) % 360.0
    pts = []
    if t["base"] <= room.z:
        mid = (s - 10 * t["turn"]) % 360.0
        if room.z < t["top"] or room.z > t["base"]:
            pts.append(mid)

    def blocked(ang, r):
        if r <= room.r["promien_wolny"]:
            return False
        if (ang - lo) % 360.0 <= (hi - lo) % 360.0:
            return False
        for p in pts:                                       # podest między końcem biegu z dołu i startem biegu w górę
            if abs((ang - p + 180) % 360.0 - 180) <= 11:
                return False
        return True
    return blocked, [(room.c[0] + 3.0 * math.cos(math.radians(p)), room.c[1] + 3.0 * math.sin(math.radians(p))) for p in pts]


# Siedziska pod oknami (bryły robi generate_castle_interior_trim.py): pokój, prostokąt, wysokość.
SEATS = [("komnata_pana", [2.35, -18.3, 3.65, -17.9], 0.45), ("rada", [-8.65, -18.3, -7.35, -17.88], 0.45), ("rada", [-5.85, -18.3, -4.55, -17.88], 0.45),
         ("korytarz", [-8.0, -7.08, -6.8, -6.7], 0.45), ("donzon_12", [-21.2, -8.1, -20.0, -7.7], 0.45), ("biblioteka", [-13.55, -18.3, -12.95, -17.9], 0.45)]
NAMES = {"kaplica": "Sala pamięci rodu"}                   # nazwa pokazywana graczowi zamiast nazwy z planu (id pokoju bez zmian)
OUTDOOR = {"dziedziniec", "ogrod", "zaulek", "taras_kaplicy", "taras_ganku", "kuznia", "stajnia"}


def flat(p):
    lo, hi = p.span()
    return hi - lo < 0.06


def check_room(room, props):
    err = lambda t: ERRORS.append("%s: %s" % (room.id, t))
    poly = room.poly()
    ds, ws = doors_of(room), windows_of(room)
    zone = [(d["id"], oriented(p[0] - n[0] * 0.02, p[1] - n[1] * 0.02, n[0], n[1], d["szer"], DOOR_FREE), d) for d, p, n in ds]
    keep = [(k["co"], k.get("poly") or rect_poly(*k["rect"])) for k in PLAN["trzymaj_wolne"] if k["z"][0] - 0.1 <= room.z < k["z"][1]]
    blocked, tpts = tower_block(room) if room.r.get("wieza") else (None, [])
    for p in props:
        c = p.corners()
        lo, hi = p.span()
        if "poza" not in p.flags:
            for x, y in c:
                if not inside(poly, x, y, -0.03):
                    err("%s wystaje poza pokój (%.2f, %.2f)" % (p.id, x, y))
                    break
            if room.h and hi > room.z + room.h + 0.35 and "wysoko" not in p.flags:
                err("%s sięga ponad sufit (%.2f)" % (p.id, hi))
            if lo < room.z - 0.06:
                err("%s pod podłogą (%.2f)" % (p.id, lo))
        if blocked and lo < room.z + 2.0 and not flat(p):
            pts = c + [((c[i][0] + c[i - 1][0]) / 2, (c[i][1] + c[i - 1][1]) / 2) for i in range(4)]
            for x, y in pts:
                if blocked(math.degrees(math.atan2(y - room.c[1], x - room.c[0])), math.hypot(x - room.c[0], y - room.c[1]) - 0.05):
                    err("%s stoi w pasie schodów wieży" % p.id)
                    break
        if flat(p):
            continue
        for did, q, d in zone:
            if lo < room.z + d["wys"] and sat(c, q) > 0.01 and "poza" not in p.flags:
                err("%s zastawia drzwi %s" % (p.id, did))
        for co, q in keep:
            if sat(c, q) > 0.02 and lo < room.z + 2.05 and not (co.startswith("klatka") and p.kind == "w") and "poza" not in p.flags:
                err("%s w strefie: %s" % (p.id, co))
        for w, wp, n, ww, wz0, wz1 in ws:
            band = oriented(wp[0], wp[1], n[0], n[1], ww, 0.5 if p.kind != "w" else 0.12)
            if min(hi, wz1) - max(lo, wz0) > 0.3 and sat(c, band) > 0.02 and "okno" not in p.flags and p.base not in ("candles_cluster", "candelabra", "high_chair", "chandelier", "lantern_hanging"):
                err("%s zasłania okno" % p.id)
    for i, p in enumerate(props):
        for q in props[i + 1:]:
            (a0, a1), (b0, b1) = p.span(), q.span()
            if min(a1, b1) - max(a0, b0) < 0.03 or flat(p) or flat(q):
                continue
            if ("stol" in p.flags) != ("stol" in q.flags):       # drobiazg postawiony na meblu
                continue
            tol = 0.03 if "w" not in (p.kind, q.kind) else 0.07
            if (p.base in CHAIRS and q.base in TABLES) or (q.base in CHAIRS and p.base in TABLES):
                tol = 0.36
            k = sat(p.corners(), q.corners())
            if k > tol:
                err("%s i %s zachodzą na siebie (%.2f m)" % (p.id, q.id, k))
    if room.id in OUTDOOR or room.id == "klatka":
        return
    # droga gracza
    obst = [p.corners() for p in props if not flat(p) and p.span()[0] < room.z + 1.8 and p.span()[1] > room.z + 0.25 and "poza" not in p.flags] + solids(room)
    x0, y0, x1, y1 = room.rect
    nx, ny = int(round((x1 - x0) / 0.1)) + 1, int(round((y1 - y0) / 0.1)) + 1
    free = [[False] * nx for _ in range(ny)]
    for j in range(ny):
        for i in range(nx):
            x, y = x0 + i * 0.1, y0 + j * 0.1
            if not inside(poly, x, y, RADIUS - 0.02):
                continue
            if blocked and blocked(math.degrees(math.atan2(y - room.c[1], x - room.c[0])), math.hypot(x - room.c[0], y - room.c[1]) + RADIUS * 0.5):
                if not any(inside(q, x, y) for _, q, _ in zone):
                    continue
            if any(dist_poly(o, x, y) < RADIUS for o in obst):
                continue
            free[j][i] = True

    def near(x, y, r):
        best = None
        for j in range(ny):
            for i in range(nx):
                if free[j][i]:
                    d = math.hypot(x0 + i * 0.1 - x, y0 + j * 0.1 - y)
                    if d <= r and (best is None or d < best[0]):
                        best = (d, j, i)
        return best and best[1:]
    goals = [(d["id"], p[0] + n[0] * 0.5, p[1] + n[1] * 0.5, 0.35) for d, p, n in ds]
    goals += [("schody", x, y, 0.75) for x, y in landings(room)] + [("podest", x, y, 0.8) for x, y in tpts]
    if room.id == "ukryta_komnata":
        goals.append(("tajne schody", -2.4, -9.4, 0.7))
    goals.append(("środek", room.cx, room.cy, 2.2 if room.id not in ("galeria",) else 6.0))
    seen, start = None, None
    for name, x, y, r in goals:
        g = near(x, y, r)
        if g is None:
            err("brak miejsca dla kapsuły przy: %s" % name)
            continue
        if seen is None:
            seen, start = {g}, name
            dq = deque([g])
            while dq:
                j, i = dq.popleft()
                for a, b in ((j + 1, i), (j - 1, i), (j, i + 1), (j, i - 1)):
                    if 0 <= a < ny and 0 <= b < nx and free[a][b] and (a, b) not in seen:
                        seen.add((a, b))
                        dq.append((a, b))
        elif g not in seen:
            err("brak przejścia %s -> %s" % (start, name))
    room.free = (free, seen)


def check():
    for rid in ROOMS:
        room = USED.get(rid)
        if room is None:
            ERRORS.append("%s: pokój bez wyposażenia" % rid)
            continue
        check_room(room, [p for p in PROPS if p.room is room])
    if len(PROPS) > MAX_PROPS:
        ERRORS.append("za dużo rekwizytów: %d" % len(PROPS))
    if len(LIGHTS) > MAX_LIGHTS:
        ERRORS.append("za dużo świateł: %d" % len(LIGHTS))
    sh = [l for l in LIGHTS if l["cien"]]
    if len(sh) > MAX_SHADOWS:
        ERRORS.append("za dużo świateł z cieniem: %d" % len(sh))
    for l in LIGHTS:
        if not 4.0 <= l["zasieg"] <= 9.0:
            ERRORS.append("zasięg światła poza 4-9 m: %s" % l["zrodlo"])


def preview(path):
    """Rzuty pokoi (podgląd dla autora): jeden obraz z siatką małych planów."""
    from PIL import Image, ImageDraw
    k, tiles = 34, []
    for room in USED.values():
        poly = room.poly()
        x0, y1 = min(p[0] for p in poly) - 0.5, max(p[1] for p in poly) + 0.5
        w, h = int((max(p[0] for p in poly) + 0.5 - x0) * k), int((y1 - min(p[1] for p in poly) + 0.5) * k)
        im = Image.new("RGB", (max(w, 150), h + 14), (24, 24, 28))
        d = ImageDraw.Draw(im)
        T = lambda p: ((p[0] - x0) * k, (y1 - p[1]) * k + 14)
        d.polygon([T(p) for p in poly], fill=(70, 66, 60), outline=(200, 200, 200))
        for s in solids(room):
            d.polygon([T(p) for p in s], fill=(50, 50, 90))
        if getattr(room, "free", None):
            fr, seen = room.free
            for j in range(len(fr)):
                for i in range(len(fr[0])):
                    if fr[j][i]:
                        d.point(T((room.rect[0] + i * 0.1, room.rect[1] + j * 0.1)), fill=(90, 200, 90) if seen and (j, i) in seen else (230, 60, 60))
        for dd, p, n in doors_of(room):
            d.polygon([T(q) for q in oriented(p[0], p[1], n[0], n[1], dd["szer"], 0.9)], outline=(230, 80, 80) if dd["sekret"] else (90, 160, 250))
        for w_, p, n, ww, _, _ in windows_of(room):
            d.polygon([T(q) for q in oriented(p[0], p[1], n[0], n[1], ww, 0.12)], fill=(130, 220, 250))
        for p in sorted([p for p in PROPS if p.room is room], key=lambda p: p.span()[1]):
            c = [T(q) for q in p.corners()]
            d.polygon(c, fill=None if flat(p) or p.kind == "h" else (150, 110, 60), outline=(240, 210, 120) if p.kind == "f" else (230, 130, 230))
            a, b = T(p.world(0, (p.b[2] + p.b[3]) / 2)[:2]), T(p.world(0, p.b[2])[:2])
            d.line([a, b], fill=(255, 255, 255))
            d.text((a[0] - 12, a[1] - 5), p.base[:7], fill=(255, 255, 255))
        for l in LIGHTS:
            if l["pokoj"] == room.id:
                q = T(l["poz"][:2])
                d.ellipse([q[0] - 4, q[1] - 4, q[0] + 4, q[1] + 4], fill=(255, 230, 60) if not l["cien"] else (255, 120, 30))
        d.text((2, 1), room.id, fill=(255, 255, 160))
        tiles.append(im)
    W, rows, x, y, rh = 2400, [], 0, 0, 0
    for im in tiles:
        if x + im.width > W:
            x, y, rh = 0, y + rh + 4, 0
        rows.append((im, x, y))
        x, rh = x + im.width + 4, max(rh, im.height)
    big = Image.new("RGB", (W, y + rh))
    for im, x, y in rows:
        big.paste(im, (x, y))
    big.save(path)


def brighten():
    """Pokój z jednym światłem dostaje je mocniejsze; loch i podziemia zostają mroczne."""
    for l in LIGHTS:
        if l["pokoj"].startswith(("donzon_", "wieza_")) and l["pokoj"] != "wieza_NE_-4" and sum(q["pokoj"] == l["pokoj"] for q in LIGHTS) == 1:
            l["energia"], l["zasieg"] = round(l["energia"] * 1.35, 2), min(9.0, l["zasieg"] + 1.5)


def main():
    brighten()
    check()
    out = dict(opis="Wyposażenie zamku (assets/blender/castle_interiors.py). Układ planu: x wschód, y północ, z góra; Godot = (x, z, -y), obrót wokół osi pionowej.",
               rekwizyty=[dict(id=p.id, pokoj=p.room.id, model=p.path, poz=[round(p.x, 3), round(p.y, 3), round(p.z, 3)], obrot=round(p.rot, 2), skala=p.s) for p in PROPS],
               nazwy=NAMES, swiatla=LIGHTS)
    json.dump(out, open(OUT, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    print("wnętrza: %d rekwizytów, %d świateł (%d z cieniem), %d pokoi" % (len(PROPS), len(LIGHTS), sum(l["cien"] for l in LIGHTS), len({p.room.id for p in PROPS})))
    missing = sorted({p.name for p in PROPS if not p.exists})
    if missing:
        print("modele jeszcze nieobecne:", ", ".join(missing))
    for e in ERRORS:
        print("BŁĄD", e)
    if len(sys.argv) > 1:
        preview(sys.argv[1])
    return 1 if ERRORS else 0


if __name__ == "__main__":
    sys.exit(main())
