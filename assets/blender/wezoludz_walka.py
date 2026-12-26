"""Klipy wężoluda z podwójnym mieczem (etap 1) i łagodniejsze biodra w „sweep”.

    blender -b --python assets/blender/wezoludz_walka.py

Czyta wdrożony wezoludz.glb (kości i wagi), liczy klipy kinematyką generatora i zapisuje
data/wezoludz_walka.json (dane, więc trafia do eksportu): lokalne obroty kości (i przesunięcia miednicy, języka) co 1/30 s.
glb modelu nie jest ruszany, więc działa z każdym wariantem głowy. TODO(blocker: B252): czasy ciosów są własne.
"""
import json
import math
import os
import sys

import numpy as np
from mathutils import Matrix, Quaternion, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.append(HERE)
import generate_wezoludz as G  # noqa: E402
from wezoludz_chwyt import Glb  # noqa: E402

MODELS = os.path.join(HERE, "..", "models", "monsters")
M = np.array([[1.0, 0, 0], [0, 0, 1], [0, -1, 0]])  # gra Blendera (x, przód, góra) -> glTF (x, góra, tył)
## Dłoń prawa i lewa trzymają rękojeść w tych punktach osi broni (od jej środka, ku przedniemu ostrzu) [m].
HOLD_R, HOLD_L = 0.09, -0.12
## Ostrza: od końca rękojeści do czubka, liczone od środka broni [m].
BLADE_FROM, BLADE_TO = 0.29, 0.90
## Cel trafienia: gracz tyle przed potworem (walec o promieniu i wysokości gracza).
PLAYER_AT, PLAYER_R = 2.0, 0.35
HITS = {"miecz_lekki": (0.85,), "miecz_ciezki": (1.35,), "miecz_kombo": (0.80, 1.40, 2.15)}
LENGTHS = {"miecz_lekki": 2.0, "miecz_ciezki": 2.8, "miecz_kombo": 3.2}


class GlbRig(G.Rig):
    def __init__(self, path):
        g = Glb(path)
        j = g.j
        nodes = j["nodes"]
        up = {c: i for i, n in enumerate(nodes) for c in n.get("children", [])}

        def local(n):
            x, y, z, w = n.get("rotation", [0, 0, 0, 1])
            R = np.array(Quaternion((w, x, y, z)).to_matrix())
            return R, np.array(n.get("translation", [0, 0, 0]), float)

        def world(i):
            R, t = local(nodes[i])
            if i not in up:
                return R, t
            Rp, tp = world(up[i])
            return Rp @ R, tp + Rp @ t

        joints = j["skins"][0]["joints"]
        self.names = [nodes[i]["name"] for i in joints]
        inside = {i: nodes[i]["name"] for i in joints}
        self.parent = {inside[i]: inside.get(up.get(i)) for i in joints}
        self.world0 = {inside[i]: world(i)[0] for i in joints}
        self.above = {inside[i]: (world(up[i]) if i in up else (np.eye(3), np.zeros(3))) for i in joints}
        self.p0 = {inside[i]: M.T @ world(i)[1] for i in joints}
        self.end0 = {n: self.p0[n] for n in self.names}
        last = self.p0["Tail14"] - self.p0["Tail13"]
        self.end0.update({a: self.p0[b] for a, b in zip(G.TAIL[:-1], G.TAIL[1:])})
        self.end0["Tail14"] = self.p0["Tail14"] + last / np.linalg.norm(last) * 0.136
        self.H0 = [self.p0[n][2] for n in G.TAIL] + [self.end0[G.TAIL[-1]][2]]
        self.L = [np.linalg.norm(self.end0[n] - self.p0[n]) for n in G.TAIL]
        self.e0 = [math.asin((self.H0[i + 1] - self.H0[i]) / self.L[i]) for i in range(G.NT)]
        meshes = {}
        for mesh in j["meshes"]:
            V, W = [], []
            for p in mesh["primitives"]:
                a = p["attributes"]
                V.append(g.read(a["POSITION"]).astype(float) @ M)
                jo, we = g.read(a["JOINTS_0"]).astype(int), g.read(a["WEIGHTS_0"]).astype(float)
                w = np.zeros((len(jo), len(self.names)))
                for c in range(4):
                    np.add.at(w, (np.arange(len(jo)), jo[:, c]), we[:, c])
                W.append(w)
            W = np.vstack(W)
            meshes[mesh["name"]] = (np.vstack(V), W / W.sum(1, keepdims=True))
        self.V, self.W = meshes["Wezoludz"]
        self.meshes = meshes
        self.used = [i for i in range(len(self.names)) if self.W[:, i].any()]
        probe_v = np.vstack([v for v, _w in meshes.values()])
        probe_w = np.vstack([w for _v, w in meshes.values()])
        core = probe_w[:, [self.names.index(n) for n in ("Waist", "Torso", "Neck", "Head", "ArmL")]].sum(1) > 0.6
        self.skin_probe = (probe_v[core][::3], probe_w[core][::3])
        mesh = next(m for m in j["meshes"] if m["name"] == "Wezoludz")
        self.grip = {s: np.array([a[0], 0.0, a[1]]) for s, a in zip("RL", mesh["extras"]["chwyt_os"])}
        self.reach_err = 0.0

    def solve(self, f):
        D, P = super().solve(f)
        if "weapon" in f:
            c, d = f["weapon"]
            dc, dd = f.get("fix", (0.0, 0.0))
            c = np.asarray(c, float) + dc
            d = G.unit(G.unit(np.asarray(d, float)) + dd)
            self.hold(D, P, f, "R", 1.0, np.asarray(c, float) + d * HOLD_R, d)
            both = float(f.get("both", 0.0))
            if both > 0.001:  # druga dłoń dochodzi płynnie na rękojeść i może się po niej przesunąć
                at, c = HOLD_L, np.asarray(c, float)
                arm = {s: (D[s + "L"].copy(), P[s + "L"].copy()) for s in ("Arm", "Fore", "Hand")}
                for _ in range(2):
                    for s, (dd_, pp_) in arm.items():
                        D[s + "L"], P[s + "L"] = dd_.copy(), pp_.copy()
                    self.hold(D, P, f, "L", -1.0, c + d * at, d, both)
                    got = P["HandL"] + D["HandL"] @ self.grip["L"]
                    at = float(np.clip((got - c) @ d, -0.23, -0.07))
                f["miss"] = got - (c + d * at)
                if both >= 0.999:
                    self.reach_err = max(self.reach_err, float(np.linalg.norm(f["miss"])))
        return D, P

    def hold(self, D, P, f, s, sg, at, d, weight=1.0):
        """Ręka `s` tak, by oś chwytu dłoni leżała w `at` wzdłuż `d`."""
        up, fo, ha = "Arm" + s, "Fore" + s, "Hand" + s
        sh = P["Torso"] + D["Torso"] @ (self.p0[up] - self.p0["Torso"])
        rest = D["Torso"] @ np.array([f["hand" + s][0] * sg, f["hand" + s][1], f["hand" + s][2]]) + sh
        fore = G.unit(at - sh)
        for _ in range(4):
            fing = fore - d * fore.dot(d) + 0.35 * (np.array([0, 0, -1.0]) - d * -d[2])
            z = -G.unit(fing)
            H = np.column_stack([np.cross(d, z), d, z])
            wrist = at - H @ self.grip[s]
            goal = rest + (wrist - rest) * weight
            g = dict(f)
            rel = D["Torso"].T @ (goal - sh)
            g["hand" + s] = (rel[0] * sg, rel[1], rel[2])
            g["raise" + s] = 0.0
            g["twist" + s] = 0.0
            self.arm(D, P, s, sg, g)
            fore = G.unit(P[ha] - P[fo])
        f["_err"] = float(np.linalg.norm(P[ha] - goal))
        if weight < 1.0:
            q0 = Matrix(D[ha].tolist()).to_quaternion()
            H = np.array(q0.slerp(Matrix(H.tolist()).to_quaternion(), weight).to_matrix())
        # skręt przedramienia idzie za dłonią (bez „cukierka” w nadgarstku)
        q = Matrix((H @ D[fo].T).tolist()).to_quaternion()
        ang = 2.0 * math.atan2(Vector((q.x, q.y, q.z)).dot(Vector(fore)), q.w)
        ang = (ang + math.pi) % math.tau - math.pi
        D[fo] = np.array(Quaternion(Vector(fore), ang * 0.75).to_matrix()) @ D[fo]
        D[ha] = H


def local_pose(R, D, P):
    """Lokalne obroty kości i przesunięcia w przestrzeni glTF (to samo co pozy kości w Godocie)."""
    world, out, pos = {}, {}, {}
    for n in R.names:  # rodzice są przed dziećmi
        world[n] = M @ D[n] @ M.T @ R.world0[n]
    for n in R.names:
        up = R.parent[n]
        Rp = world[up] if up else R.above[n][0]
        out[n] = Matrix((Rp.T @ world[n]).tolist()).to_quaternion()
        if n in ("Pelvis", "Tongue"):
            tp = M @ P[up] if up else R.above[n][1]
            pos[n] = Rp.T @ (M @ P[n] - tp)
    return out, pos


def capsules(R, D, P):
    """Uproszczone ciało, którego broń nie może przecinać: (początek, koniec, promień z zapasem)."""
    head = P["Head"] + D["Head"] @ (0.0, 0.04, 0.12)
    out = [(P["Waist"], P["Torso"], 0.29), (P["Torso"], P["Neck"], 0.42), (head, head, 0.34)]
    out += [(P[a], P[b], 0.22) for a, b in zip(G.TAIL[:5], G.TAIL[1:6])]
    out += [(P["ArmL"], P["ForeL"], 0.14), (P["ArmR"], P["ForeR"], 0.14)]
    return out


def push_out(R, D, P):
    """O ile przesunąć środek broni i obrócić jej oś, żeby wyszła z ciała."""
    d = D["HandR"][:, 1]
    centre = P["HandR"] + D["HandR"] @ R.grip["R"] - d * HOLD_R
    dc, dd = np.zeros(3), np.zeros(3)
    ends = np.linspace(BLADE_FROM, BLADE_TO, 12)
    us = np.concatenate([ends, -ends, np.linspace(-0.27, 0.0, 4)])
    for a, b, r in capsules(R, D, P):
        pts = centre + d * us[:, None]
        ab = b - a
        t = np.clip((pts - a) @ ab / max(ab @ ab, 1e-9), 0.0, 1.0)
        if r == 0.14 and np.allclose(a, P["ArmR"]):  # własne ramię: tylko klingi, rękojeść jest w dłoni
            pts = np.where((np.abs(us) > 0.2)[:, None], pts, 1e3)
        away = pts - (a + ab * t[:, None])
        dist = np.linalg.norm(away, axis=1)
        k = int(np.argmin(dist - r))
        if dist[k] < r:
            push = away[k] / max(dist[k], 1e-6) * (r - dist[k])
            dc += push * 0.55
            dd += push * (us[k] / (us[k] ** 2 + 0.2)) * 0.45
    # skóra i zbroja tułowia: przy barkach i kapturze są szersze niż kapsuły
    V, W = R.skin_probe
    out = np.zeros_like(V)
    for i, n in enumerate(R.names):
        sel = W[:, i] > 0
        if sel.any():
            out[sel] += W[sel, i, None] * ((V[sel] - R.p0[n]) @ D[n].T + P[n])
    pts = centre + d * us[:, None]
    gap = np.sqrt(((pts[:, None] - out[None]) ** 2).sum(-1)).min(1)
    k = int(np.argmin(gap))
    if gap[k] < 0.08:
        axis = P["Neck"] - P["Waist"]
        h = np.clip((pts[k] - P["Waist"]) @ axis / (axis @ axis), 0.0, 1.0)
        away = G.unit(pts[k] - P["Waist"] - axis * h)
        push = away * (0.08 - gap[k]) * 1.6
        dc += push * 0.55
        dd += push * (us[k] / (us[k] ** 2 + 0.2)) * 0.45
    return dc, dd


def correct(R, fn, times):
    """Poprawki broni na całą oś czasu: omijanie ciała i zasięg drugiej ręki, wygładzone między klatkami."""
    n = len(times)
    fix = np.zeros((n, 2, 3))
    for _ in range(28):
        add = np.zeros((n, 2, 3))
        for k, t in enumerate(times):
            f = fn(R, t)
            f["fix"] = (fix[k, 0], fix[k, 1])
            D, P = R.solve(f)
            add[k] = push_out(R, D, P)
            both = float(f.get("both", 0.0))
            if both > 0.5:  # lewa dłoń nie sięga: rękojeść idzie do niej
                add[k, 0] += f["miss"] * 0.8 * both
        wide = add.copy()
        for j in (-2, -1, 1, 2):  # sąsiednie klatki zaczynają omijać wcześniej
            rolled = np.roll(add, j, axis=0) * (1.0 - abs(j) / 3.5)
            if j > 0:
                rolled[:j] = 0
            else:
                rolled[j:] = 0
            wide = np.where(np.abs(rolled) > np.abs(wide), rolled, wide)
        fix += wide * 0.6
        fix[1:-1] = (fix[:-2] + 2 * fix[1:-1] + fix[2:]) / 4
    for _ in range(10):  # domknięcie: poprawki, które wygładzanie zjadło
        add = np.zeros((n, 2, 3))
        for k, t in enumerate(times):
            f = fn(R, t)
            f["fix"] = (fix[k, 0], fix[k, 1])
            D, P = R.solve(f)
            add[k] = push_out(R, D, P)
            if float(f.get("both", 0.0)) > 0.5:
                add[k, 0] += f["miss"] * 0.8
        add[1:-1] = (add[:-2] + 4 * add[1:-1] + add[2:]) / 6
        fix += add
    return fix


def bake(R, fn, length, loop):
    count = int(round(length * G.FPS))
    times = [0.0 if (loop and k == count) else k / G.FPS for k in range(count + 1)]
    if "weapon" in fn(R, 0.0):
        fix = correct(R, fn, times)
        R.reach_err = 0.0
        plain = fn

        def fn(R, t):
            f = plain(R, t)
            k = min(count, max(0, int(round(t * G.FPS))))
            f["fix"] = (fix[k, 0], fix[k, 1])
            return f
    rot = {n: [] for n in R.names}
    pos = {"Pelvis": [], "Tongue": []}
    frames, last = [], {}
    for k in range(count + 1):
        t = times[k]
        D, P, _low = G.settle(R, fn(R, t))
        frames.append((D, P, fn(R, t)))
        q, p = local_pose(R, D, P)
        for n in R.names:
            if n in last and last[n].dot(q[n]) < 0:
                q[n].negate()
            last[n] = q[n]
            rot[n].append([round(v, 5) for v in (q[n].x, q[n].y, q[n].z, q[n].w)])
        for n in pos:
            pos[n].append([round(float(v), 5) for v in p[n]])
    return {"length": length, "loop": loop, "rot": rot, "pos": pos}, frames


# --- pozy broni -------------------------------------------------------------------------------------

## Postawa: przednie ostrze w górę na ukos przed lewym barkiem, tylne nisko za prawym biodrem.
GUARD_C = (0.30, 0.50, 1.22)
GUARD_D = (-0.30, 0.42, 0.86)


def armed(fn, sway=1.0):
    """Klip ruchu z bronią: nogi i tułów z oryginału, prawa ręka trzyma gardę."""
    def out(R, t):
        f = fn(R, t)
        dp = np.array(f["pos"])
        f["weapon"] = (np.array(GUARD_C) + dp * (1.0, sway, 1.0), GUARD_D)
        f["handL"] = (0.24, 0.34, -0.46)
        f["palmL"] = (26, 0)
        return f
    return out


def attack(t, end, pos, hips, chest, pitch, weapon, both, left, jaw, roll):
    """Wspólny szkielet ciosu: klucze (czas, wartość). Twarz zostaje na graczu, ogon zapiera się w S."""
    K = G.key
    f = G.stand(R_, 0.0)
    f["pos"] = list(K(t, pos))
    f["pelvis"] = (0, float(K(t, hips)), 0)
    lean = float(K(t, pitch))
    tilt = float(K(t, roll))
    f["waist"] = (lean * 0.55, 0.0, tilt * 0.55)
    f["torso"] = (lean * 0.45, 0.0, tilt * 0.45)
    c = float(K(t, chest))
    G.split_yaw(f, c)
    f["neck"] = (-lean * 0.3, 0, -tilt * 0.4)
    f["head"] = (-lean * 0.45, 0, -tilt * 0.4)
    G.face_ahead(f, c)
    f["weapon"] = (K(t, [(a, b) for a, b, _d in weapon]), K(t, [(a, d) for a, _b, d in weapon]))
    f["both"] = float(K(t, both))
    f["handL"] = tuple(K(t, left))
    f["elbowL"] = (0.9, -0.7, -0.3)
    f["elbowR"] = (1.0, -0.6, -0.25)
    f["jaw"] = float(K(t, jaw))
    f["tail"] = G.blend_tail(R_, G.tail_brace(R_, t, [(0, 0.17), (end * 0.3, 0.32), (end * 0.5, 0.08), (end * 0.75, 0.2), (end, 0.17)]), t, end)
    return f


GUARD = (GUARD_C, GUARD_D)


def clip_lekki(R, t):
    """Szybkie cięcie z prawej: zamach szeroko w bok (ostrze na tle nieba), zawieszenie, biodra ruszają pierwsze,
    klinga idzie poziomo w poprzek gracza, zatrzymuje się po lewej i dopiero wtedy wraca."""
    end = LENGTHS["miecz_lekki"]
    return attack(
        t, end,
        pos=[(0, (0, 0, 0)), (0.45, (0.09, -0.20, 0.05)), (0.66, (0.10, -0.23, 0.06)), (0.85, (-0.04, 0.22, -0.16)), (0.98, (-0.09, 0.25, -0.21)), (1.18, (-0.09, 0.25, -0.21)), (1.6, (-0.02, 0.07, -0.06)), (end, (0, 0, 0))],
        hips=[(0, 0), (0.45, -18), (0.62, -21), (0.78, 14), (0.98, 22), (1.18, 22), (1.6, 6), (end, 0)],
        chest=[(0, 0), (0.45, -24), (0.66, -28), (0.85, 4), (0.98, 26), (1.18, 25), (1.6, 8), (end, 0)],
        pitch=[(0, 3), (0.5, -14), (0.66, -17), (0.85, 20), (0.98, 28), (1.18, 28), (1.6, 10), (end, 3)],
        roll=[(0, 0), (0.55, 12), (0.85, -6), (1.0, -13), (1.2, -12), (end, 0)],
        weapon=[(0, *GUARD), (0.45, (0.72, 0.20, 1.92), (0.62, -0.35, 0.70)), (0.68, (0.76, 0.14, 1.98), (0.66, -0.45, 0.60)),
                (0.77, (0.70, 0.62, 1.90), (0.35, 0.35, 0.87)), (0.85, (0.32, 1.10, 1.52), (-0.55, 0.83, 0.05)),
                (0.95, (-0.08, 0.90, 1.28), (-0.93, 0.30, -0.20)), (1.18, (-0.18, 0.72, 1.10), (-0.90, 0.20, -0.38)),
                (1.65, (0.24, 0.52, 1.12), (-0.5, 0.5, 0.6)), (end, *GUARD)],
        both=[(0, 0), (end, 0)],
        left=[(0, (0.24, 0.34, -0.46)), (0.55, (0.12, 0.54, -0.16)), (0.85, (0.48, -0.06, -0.34)), (1.1, (0.56, -0.16, -0.26)), (end, (0.24, 0.34, -0.46))],
        jaw=[(0, 0), (0.55, 8), (0.85, 26), (1.3, 8), (end, 0)])


def clip_ciezki(R, t):
    """Ciężki cios oburącz znad głowy: ciało wyrasta i odchyla się, zamiera, potem całą masą w dół i w przód."""
    end = LENGTHS["miecz_ciezki"]
    return attack(
        t, end,
        pos=[(0, (0, 0, 0)), (0.65, (0.02, -0.20, 0.07)), (1.05, (0.02, -0.24, 0.09)), (1.35, (0, 0.30, -0.22)), (1.55, (0, 0.34, -0.27)), (2.1, (0, 0.14, -0.12)), (end, (0, 0, 0))],
        hips=[(0, 0), (0.65, -13), (1.05, -15), (1.28, 6), (1.55, 9), (2.1, 3), (end, 0)],
        chest=[(0, 0), (0.65, -12), (1.05, -13), (1.35, 3), (1.55, 9), (2.1, 3), (end, 0)],
        pitch=[(0, 3), (0.65, -20), (1.08, -24), (1.35, 36), (1.55, 44), (2.0, 26), (end, 3)],
        roll=[(0, 0), (0.65, 6), (1.35, -4), (end, 0)],
        weapon=[(0, *GUARD), (0.35, (0.26, 0.48, 1.7), (-0.25, 0.15, 0.95)), (0.7, (0.20, 0.20, 2.30), (-0.45, -0.75, 0.48)),
                (1.08, (0.20, 0.12, 2.34), (-0.5, -0.82, 0.3)), (1.22, (0.14, 0.50, 2.15), (-0.25, 0.25, 0.93)),
                (1.35, (0.06, 0.95, 1.38), (-0.12, 0.97, -0.2)), (1.52, (0.02, 0.84, 0.95), (-0.25, 0.80, -0.55)),
                (1.9, (0.05, 0.70, 0.98), (-0.35, 0.78, -0.50)), (2.35, (0.24, 0.52, 1.12), (-0.4, 0.55, 0.65)), (end, *GUARD)],
        both=[(0, 0), (0.45, 1), (1.95, 1), (2.45, 0), (end, 0)],
        left=[(0, (0.24, 0.34, -0.46)), (end, (0.24, 0.34, -0.46))],
        jaw=[(0, 0), (0.7, 14), (1.1, 20), (1.35, 32), (1.9, 10), (end, 0)])


def clip_kombo(R, t):
    """Trzy ciosy oburącz, raz jednym, raz drugim ostrzem: z prawej przednim, z lewej tylnym, pchnięcie z góry."""
    end = LENGTHS["miecz_kombo"]
    return attack(
        t, end,
        pos=[(0, (0, 0, 0)), (0.5, (0.07, -0.13, 0.02)), (0.8, (0.0, 0.06, -0.14)), (1.12, (-0.07, 0.04, -0.08)), (1.40, (0.0, 0.06, -0.15)),
             (1.80, (0.02, -0.16, 0.06)), (2.15, (0, 0.08, -0.24)), (2.45, (0, 0.06, -0.21)), (end, (0, 0, 0))],
        hips=[(0, 0), (0.5, -16), (0.8, 8), (1.05, 16), (1.40, -8), (1.65, -12), (1.85, -8), (2.15, 5), (end, 0)],
        chest=[(0, 0), (0.5, -22), (0.8, 2), (1.05, 22), (1.40, -4), (1.65, -20), (1.85, -12), (2.15, 3), (end, 0)],
        pitch=[(0, 3), (0.5, -8), (0.8, 20), (1.1, 6), (1.40, 22), (1.80, -18), (2.15, 22), (2.45, 20), (end, 3)],
        roll=[(0, 0), (0.5, 8), (0.8, -5), (1.1, -8), (1.40, 6), (1.8, 0), (end, 0)],
        weapon=[(0, *GUARD), (0.5, (0.50, 0.26, 1.72), (0.72, -0.35, 0.60)), (0.66, (0.42, 0.55, 1.62), (0.75, 0.62, 0.22)),
                (0.8, (0.20, 0.88, 1.40), (-0.48, 0.87, -0.10)), (1.02, (-0.10, 0.60, 1.30), (-0.97, 0.22, 0.05)),
                (1.22, (-0.06, 0.62, 1.40), (-0.80, -0.55, 0.22)), (1.40, (-0.08, 0.80, 1.36), (0.48, -0.87, 0.10)),
                (1.58, (0.34, 0.56, 1.36), (0.90, -0.42, 0.05)), (1.85, (0.24, 0.30, 2.05), (0.15, 0.1, 0.98)),
                (2.15, (0.20, 0.96, 1.34), (-0.42, 0.89, -0.18)), (2.45, (0.18, 0.82, 1.15), (-0.5, 0.82, -0.28)), (end, *GUARD)],
        both=[(0, 0), (0.45, 1), (2.45, 1), (2.95, 0), (end, 0)],
        left=[(0, (0.24, 0.34, -0.46)), (end, (0.24, 0.34, -0.46))],
        jaw=[(0, 0), (0.5, 10), (0.8, 22), (1.1, 8), (1.4, 22), (1.8, 14), (2.15, 30), (2.7, 6), (end, 0)])


ATTACKS = {"miecz_lekki": clip_lekki, "miecz_ciezki": clip_ciezki, "miecz_kombo": clip_kombo}


def blade_points(D, P, grip):
    d = D["HandR"][:, 1]
    centre = P["HandR"] + D["HandR"] @ grip - d * HOLD_R
    along = np.linspace(BLADE_FROM, BLADE_TO, 14)
    return np.vstack([centre + d * along[:, None], centre - d * along[:, None]]), centre, d


def report(R, name, frames):
    """Czy ostrze przechodzi przez gracza w chwili ciosu i jak blisko ciała przechodzi broń."""
    for hit in HITS[name]:
        best = 9.0
        for k in range(int(round(hit * G.FPS)) - 2, int(round(hit * G.FPS)) + 3):
            D, P, _f = frames[k]
            pts, _c, _d = blade_points(D, P, R.grip["R"])
            z = pts[:, 2]
            gap = np.hypot(pts[:, 0], pts[:, 1] - PLAYER_AT) - PLAYER_R + np.maximum(0, np.maximum(0.2 - z, z - 1.75))
            best = min(best, gap.min())
        D, P, f = frames[int(round(hit * G.FPS))]
        chest = math.degrees(math.atan2(-(D["Torso"] @ (0, 1, 0))[0], (D["Torso"] @ (0, 1, 0))[1]))
        head = math.degrees(math.atan2(-(D["Head"] @ (0, 1, 0))[0], (D["Head"] @ (0, 1, 0))[1]))
        pts, _c, _d = blade_points(D, P, R.grip["R"])
        print("  %s %.2f s: ostrze od gracza %.2f m (<=0 trafia), czubek y %.2f, pierś %.0f, twarz %.0f st." % (name, hit, best, pts[:, 1].max(), chest, head))
    worst, when, part, bad = 9.0, 0, "", []
    hands = [R.names.index(n + s) for n in ("Fore", "Hand") for s in "RL"]
    for k, (D, P, _f) in enumerate(frames):
        pts, centre, d = blade_points(D, P, R.grip["R"])
        pts = np.vstack([pts, centre + d * np.linspace(-0.27, 0.0, 5)[:, None]])
        for mesh, (V, W) in R.meshes.items():
            keep = W[:, hands].sum(1) < 0.4
            out = np.zeros_like(V)
            for i in range(len(R.names)):
                n = R.names[i]
                sel = W[:, i] > 0
                if sel.any():
                    out[sel] += W[sel, i, None] * ((V[sel] - R.p0[n]) @ D[n].T + P[n])
            out = out[keep]
            dist = np.sqrt(((pts[:, None] - out[None]) ** 2).sum(-1))
            j = np.unravel_index(dist.argmin(), dist.shape)
            if dist[j] < 0.02:
                bad.append((k, R.names[int(W[keep][j[1]].argmax())], round(float((pts[j[0]] - centre) @ d), 2)))
            if dist[j] < worst:
                worst, when = dist[j], k
                part = "%s/%s" % (mesh, R.names[int(W[keep][j[1]].argmax())])
    print("  %s: broń najbliżej ciała %.3f m (%.2f s, %s), błąd lewej dłoni %.3f m" % (name, worst, when / G.FPS, part, R.reach_err))
    print("  %s: klatek z bronią bliżej niż 2 cm od skóry: %d/%d %s" % (name, len({b[0] for b in bad}), len(frames), sorted(bad)[::3][:14]))
    R.reach_err = 0.0


R_ = None


def main():
    global R_
    path = os.path.join(MODELS, "wezoludz.glb")
    R_ = R = GlbRig(path)
    j = Glb(path).j
    length = {a["name"].replace("-loop", ""): max(j["accessors"][s["input"]]["max"][0] for s in a["samplers"]) for a in j["animations"]}
    clips = {}
    moves = {"idle": G.clip_idle, "alert": G.clip_alert, "walk": G.clip_walk, "run": G.clip_run, "back": G.clip_back,
             "turn_l": lambda r, t: G.clip_turn(r, t, 1.0), "turn_r": lambda r, t: G.clip_turn(r, t, -1.0)}
    for name, fn in moves.items():
        clips["miecz_" + name], _ = bake(R, G.stiff_chest(armed(fn)), length[name], True)
    for name, fn in ATTACKS.items():
        clips[name], frames = bake(R, G.stiff_chest(fn), LENGTHS[name], False)
        report(R, name, frames)
    clips["sweep"], _ = bake(R, G.stiff_chest(G.clip_sweep), length["sweep"], False)
    clips["miecz_sweep"], _ = bake(R, G.stiff_chest(armed(G.clip_sweep)), length["sweep"], False)
    out = os.path.normpath(os.path.join(HERE, "..", "..", "data", "wezoludz_walka.json"))
    with open(out, "w") as fh:
        json.dump({"fps": G.FPS, "clips": clips}, fh, separators=(",", ":"))
    print("ZAPISANO", out, os.path.getsize(out) // 1024, "KB")


if __name__ == "__main__":
    main()
