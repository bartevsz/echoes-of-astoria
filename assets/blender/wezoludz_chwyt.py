"""Kształty docelowe „chwyt_R” i „chwyt_L”: palce wężoluda zaciśnięte na rękojeści. Dopisywane do gotowego
wezoludz.glb jako morph target, bez kości i bez zmiany reszty pliku (wszystkie dotychczasowe dane zostają co do
bajtu), więc działa na każdym wariancie głowy. Czysty Python z numpy, bez Blendera:

    python3 assets/blender/wezoludz_chwyt.py assets/models/monsters/wezoludz.glb [wyjście.glb]

Układ obliczeń: względem nadgarstka, w osiach gry Blendera (prawo +X, przód +Y, góra +Z); lewa dłoń to odbicie, przesunięte tak, by jej dłoń nakryła się z prawą.
Oś rękojeści biegnie wzdłuż Y przez (CX, CZ), promień R."""
import json
import math
import struct
import sys

import numpy as np

R = 0.018
CX, CZ = -0.035, -0.225  # oś rękojeści w prawej dłoni
# kąty stawów palców (od nasady), obrót kciuka wokół Y i X; dobrane tak, by rękojeść R nie wchodziła w dłoń
TH1, TH2, TH3, TT, TX = 0.569, 0.822, 0.116, 0.808, 0.005
J1, J2, J3 = -0.225, -0.290, -0.345  # wysokości stawów
TY = 0.095                           # kciuk leży przed tą głębokością (nasada)
NAMES = ["chwyt_R", "chwyt_L"]


def _smooth(t):
    t = np.clip(t, 0, 1)
    return t * t * (3 - 2 * t)


def _ry(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])


def _rx(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])


def pose(V, used):
    """V: wierzchołki względem nadgarstka prawej dłoni; used: należące do dłoni. Zwraca pozę chwytu."""
    out = V.copy()
    thumb = used & (V[:, 1] > TY + 0.55 * np.clip(-0.20 - V[:, 2], 0, 1)) & (V[:, 2] > -0.29) & (V[:, 2] < -0.06)
    fing = used & ~thumb
    base = fing & (V[:, 2] < -0.18)
    piv = [np.array([V[base & (np.abs(V[:, 2] - z) < 0.02), 0].mean(), 0.0, z]) for z in (J1, J2, J3)]
    for z, pv, a in ((J3, piv[2], TH3), (J2, piv[1], TH2), (J1, piv[0], TH1)):  # od czubka do nasady
        w = _smooth((z + 0.022 - V[:, 2]) / 0.044) * fing
        for i in np.nonzero(w > 0)[0]:
            out[i] = pv + _ry(a * w[i]) @ (out[i] - pv)
    root = np.array([-0.02, 0.10, -0.11])
    for i in np.nonzero(thumb)[0]:
        w = _smooth((-0.10 - V[i, 2]) / 0.07)
        out[i] = root + _rx(TX * w) @ _ry(TT * w) @ (V[i] - root)
    return out


class Glb:
    def __init__(self, path):
        b = open(path, "rb").read()
        assert b[:4] == b"glTF"
        n = struct.unpack("<I", b[12:16])[0]
        self.j = json.loads(b[20:20 + n])
        m = struct.unpack("<I", b[20 + n:24 + n])[0]
        self.bin = bytearray(b[28 + n:28 + n + m][:self.j["buffers"][0]["byteLength"]])

    def read(self, i):
        a = self.j["accessors"][i]
        v = self.j["bufferViews"][a["bufferView"]]
        comp = {5121: np.uint8, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}[a["componentType"]]
        width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[a["type"]]
        start = v.get("byteOffset", 0) + a.get("byteOffset", 0)
        size = width * np.dtype(comp).itemsize
        step = v.get("byteStride", size)
        raw = np.frombuffer(bytes(self.bin[start:start + step * (a["count"] - 1) + size]), np.uint8)
        rows = np.stack([raw[k * step:k * step + size] for k in range(a["count"])]) if step != size else raw.reshape(a["count"], size)
        out = np.frombuffer(rows.tobytes(), comp).reshape(a["count"], width)
        if a.get("normalized"):
            out = out / float(np.iinfo(comp).max)
        return out

    def add_vec3(self, data):
        data = np.asarray(data, np.float32)
        while len(self.bin) % 4:
            self.bin.append(0)
        self.j["bufferViews"].append({"buffer": 0, "byteOffset": len(self.bin), "byteLength": data.nbytes, "target": 34962})
        self.bin += data.tobytes()
        self.j["accessors"].append({"bufferView": len(self.j["bufferViews"]) - 1, "componentType": 5126, "count": len(data),
                                    "type": "VEC3", "min": data.min(0).tolist(), "max": data.max(0).tolist()})
        return len(self.j["accessors"]) - 1

    def save(self, path):
        while len(self.bin) % 4:
            self.bin.append(0)
        self.j["buffers"][0]["byteLength"] = len(self.bin)
        js = json.dumps(self.j, separators=(",", ":")).encode()
        js += b" " * (-len(js) % 4)
        with open(path, "wb") as f:
            f.write(struct.pack("<4sII", b"glTF", 2, 28 + len(js) + len(self.bin)))
            f.write(struct.pack("<I4s", len(js), b"JSON") + js)
            f.write(struct.pack("<I4s", len(self.bin), b"BIN\0") + bytes(self.bin))


def _normals(P, T, weld):
    """Gładkie normalne po zszytych położeniach (szwy UV nie rozrywają cieniowania)."""
    fn = np.cross(P[T[:, 1]] - P[T[:, 0]], P[T[:, 2]] - P[T[:, 0]])
    acc = np.zeros((weld.max() + 1, 3))
    for c in range(3):
        np.add.at(acc, weld[T[:, c]], fn)
    n = acc[weld]
    return n / np.maximum(np.linalg.norm(n, axis=1), 1e-12)[:, None]


def add(src, dst=None):
    g = Glb(src)
    mesh = next(m for m in g.j["meshes"] if m["name"] == "Wezoludz")
    if NAMES[0] in mesh.get("extras", {}).get("targetNames", []):
        sys.exit("%s: kształt chwytu już jest" % src)
    assert not any("targets" in p for p in mesh["primitives"])
    skin = g.j["skins"][0]
    joints = [g.j["nodes"][i]["name"] for i in skin["joints"]]
    ibm = g.read(skin["inverseBindMatrices"]).reshape(-1, 4, 4)  # kolumnami
    prims, P, T, first = mesh["primitives"], [], [], 0
    hand = {"R": [], "L": []}
    for p in prims:
        a = p["attributes"]
        pos = g.read(a["POSITION"]).astype(float)
        jo, we = g.read(a["JOINTS_0"]), g.read(a["WEIGHTS_0"])
        for s in "RL":
            hand[s].append((we * (jo == joints.index("Hand" + s))).sum(1))
        P.append(pos)
        T.append(g.read(p["indices"]).astype(int).reshape(-1, 3) + first)
        first += len(pos)
    P, T = np.vstack(P), np.vstack(T)
    _u, weld = np.unique(np.round(P, 5), axis=0, return_inverse=True)
    n0 = _normals(P, T, weld.ravel())
    deltas, grips, mid = [], [], None
    for s, sg in (("R", 1.0), ("L", -1.0)):
        used = np.concatenate(hand[s]) > 0.3
        head = np.linalg.inv(ibm[joints.index("Hand" + s)].T)[:3, 3]
        d = P - head
        V = np.stack([d[:, 0] * sg, -d[:, 2], d[:, 1]], 1)  # glTF (x, góra, tył) -> (x, przód, góra), lewa odbita
        # pozycje zszyte, żeby powtórzone wierzchołki szwów nie zmieniały osi stawów
        _k, one = np.unique(weld.ravel()[used], return_index=True)
        ids = np.nonzero(used)[0][one]
        mid = V[ids].mean(0) if mid is None else mid
        shift = mid - V[ids].mean(0)  # lewy nadgarstek leży ok. 2 cm inaczej względem dłoni niż prawy
        A = V + shift
        at = np.zeros(weld.max() + 1, bool)
        at[weld.ravel()[ids]] = True
        posed = pose(A[ids], np.ones(len(ids), bool))
        move = np.zeros((weld.max() + 1, 3))
        move[weld.ravel()[ids]] = posed - A[ids]
        moved = move[weld.ravel()]
        delta = np.stack([moved[:, 0] * sg, moved[:, 2], -moved[:, 1]], 1)
        delta[~used] = 0.0
        dn = _normals(P + delta, T, weld.ravel()) - n0
        dn[~used] = 0.0
        deltas.append((delta, dn))
        _check(s, A + moved, T, used)
        grips.append([(CX - shift[0]) * sg, CZ - shift[2], shift[1]])
    first = 0
    for p in prims:
        n = g.j["accessors"][p["attributes"]["POSITION"]]["count"]
        p["targets"] = [{"POSITION": g.add_vec3(d[first:first + n]), "NORMAL": g.add_vec3(dn[first:first + n])}
                        for d, dn in deltas]
        first += n
    mesh.setdefault("extras", {})["targetNames"] = NAMES
    mesh["weights"] = [0.0, 0.0]
    # oś rękojeści względem nadgarstka w osiach gry Blendera (x, z): dla mocowania broni
    mesh["extras"]["chwyt_os"] = [[round(float(x), 4), round(float(z), 4)] for x, z, _y in grips]
    g.save(dst or src)
    print("CHWYT zapisany:", dst or src)


def _check(side, V, T, used):
    """Najgłębsze wejście dłoni w walec rękojeści (mm) i oplot czterech palców (st.)."""
    tri = V[T[used[T].all(1)]]
    ij = np.array([(i / 6, j / 6) for i in range(7) for j in range(7 - i)])
    S = (tri[:, 0, None] * (1 - ij[None, :, :1] - ij[None, :, 1:]) + tri[:, 1, None] * ij[None, :, :1]
         + tri[:, 2, None] * ij[None, :, 1:]).reshape(-1, 3)
    S = S[(S[:, 1] > -0.13) & (S[:, 1] < 0.17)]
    d = np.hypot(S[:, 0] - CX, S[:, 2] - CZ)
    near = d < R + 0.007
    ang = np.arctan2(S[:, 2] - CZ, S[:, 0] - CX)
    cover = []
    for y0 in (-0.085, -0.02, 0.045, 0.10):
        a = ang[near & (np.abs(S[:, 1] - y0) < 0.03)]
        cover.append(len(np.unique(((a + math.pi) / (2 * math.pi) * 24).astype(int))) * 15)
    print("CHWYT dłoń %s: wejście w rękojeść %.1f mm, oplot palców %s st." % (side, max(0.0, R - d.min()) * 1000, cover))


if __name__ == "__main__":
    add(*sys.argv[1:3])
