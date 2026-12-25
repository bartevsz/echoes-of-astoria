# Animacje proceduralne czworonogów: własne FK + IK nóg (2 kości, pantograf tylnej kończyny),
# chody (stępa 4-taktowa, kłus, galop, skradanie) liczone z faz łap, przenoszenia ciężaru i pracy kręgosłupa,
# klipy stanów (Idle, Alert, Graze, leżenie, atak, trafienie, śmierć, dodatki gatunkowe).
# Osiadanie na gruncie liczone skinningiem LBS w numpy (żaden wierzchołek pod gruntem, ciało dotyka ziemi).
# Wszystkie klipy w miejscu: kość root stała w (0,0,0), ruch tułowia na kości pelvis.
import math
import os

import bpy
import numpy as np
from bpy_extras import anim_utils
from mathutils import Matrix, Quaternion, Vector

V = Vector
FPS = 30
LEGS = ("FL", "FR", "HL", "HR")


def ang_dir(beta, lat, up):
    """Kierunek w płaszczyźnie strzałkowej: beta=0 -> w dół (-up), +90° -> do przodu."""
    return Quaternion(lat, beta) @ (-up)


def beta_of(d, lat, up):
    fwd = up.cross(lat)  # up × lat = przód dla lat = +X, up = +Z
    return math.atan2(d.dot(fwd), -d.dot(up))


def ease(t):
    t = min(max(t, 0.0), 1.0)
    return t * t * (3 - 2 * t)


def ease5(t):
    t = min(max(t, 0.0), 1.0)
    return t * t * t * (t * (t * 6 - 15) + 10)


def win(t, a, b):
    """Postęp 0..1 w oknie czasu [a, b] z wygładzeniem."""
    if b <= a:
        return 1.0 if t >= b else 0.0
    return ease((t - a) / (b - a))


def pulse(t, c, w):
    """Gładki impuls (0..1..0) o środku c i półszerokości w."""
    x = (t - c) / w
    return math.exp(-x * x * 2.5) if abs(x) < 3 else 0.0


def lerp(a, b, w):
    return a + (b - a) * w


def deep_lerp(a, b, w):
    if isinstance(a, dict):
        out = {}
        for k in set(a) | set(b):
            if k in a and k in b:
                out[k] = deep_lerp(a[k], b[k], w)
            else:
                out[k] = (a.get(k) if k in a else b.get(k))
        return out
    if isinstance(a, (list, tuple)):
        return [deep_lerp(x, y, w) for x, y in zip(a, b)]
    if isinstance(a, Vector):
        return a.lerp(b, w)
    if isinstance(a, str):
        return a if w < 0.5 else b
    return a + (b - a) * w


def deep_copy(p):
    if isinstance(p, dict):
        return {k: deep_copy(v) for k, v in p.items()}
    if isinstance(p, list):
        return [deep_copy(v) for v in p]
    if isinstance(p, Vector):
        return p.copy()
    return p


# ------------------------------------------------------------------ szkielet: FK, IK, LBS


class Rig:
    def __init__(self, arm, mesh_obj, spec, J):
        self.arm = arm
        self.spec = spec
        self.J = J
        bones = arm.data.bones
        self.names = [b.name for b in bones]
        self.idx = {n: i for i, n in enumerate(self.names)}
        self.parent = {b.name: (b.parent.name if b.parent else None) for b in bones}
        self.rest = {b.name: b.matrix_local.copy() for b in bones}
        self.length = {b.name: b.length for b in bones}
        self.relrest = {}
        for n in self.names:
            p = self.parent[n]
            self.relrest[n] = (self.rest[p].inverted() @ self.rest[n]) if p else self.rest[n].copy()
        self.leg_bones = {}
        for sd, L in (("_L", "L"), ("_R", "R")):
            self.leg_bones["F" + L] = ["leg_front%s_%s" % (sd, s) for s in ("shoulder", "upper", "lower", "foot", "toe")]
            self.leg_bones["H" + L] = ["leg_back%s_%s" % (sd, s) for s in ("upper", "lower", "foot", "toe")]
        self.chain_start = {v[0]: k for k, v in self.leg_bones.items()}
        self.in_leg = {b for v in self.leg_bones.values() for b in v}
        self.n_tail = len([n for n in self.names if n.startswith("tail_")])
        self._rest_leg_info()
        self._skin_data(mesh_obj)

    # --- dane spoczynkowe nóg (kąty w konwencji beta w układzie świata spoczynkowego)
    def _rest_leg_info(self):
        X, Z = V((1, 0, 0)), V((0, 0, 1))
        self.legrest = {}
        for k, bl in self.leg_bones.items():
            foot, toe = bl[-2], bl[-1]
            up_b = bl[-3]
            d_foot = (self.rest[foot].col[1].xyz).normalized()
            d_toe = (self.rest[toe].col[1].xyz).normalized()
            info = dict(theta=beta_of(d_foot, X, Z), toe_beta=beta_of(d_toe, X, Z),
                        tip=self.tail_rest(toe), paw=self.head_rest(toe), Ltoe=self.length[toe], Lfoot=self.length[foot],
                        L1=self.length[bl[-4]], L2=self.length[up_b])
            if k[0] == "H":
                d_up = (self.rest[bl[0]].col[1].xyz).normalized()
                info["delta"] = info["theta"] - beta_of(d_up, X, Z)
            self.legrest[k] = info

    def head_rest(self, n):
        return self.rest[n].translation.copy()

    def tail_rest(self, n):
        return (self.rest[n] @ V((0, self.length[n], 0, 1))).xyz if False else (self.rest[n] @ Matrix.Translation((0, self.length[n], 0))).translation.copy()

    # --- skinning (numpy) do pomiaru gruntu
    def _skin_data(self, o):
        me = o.data
        n = len(me.vertices)
        co = np.empty(n * 3)
        me.vertices.foreach_get("co", co)
        self.vco = np.concatenate([co.reshape(n, 3), np.ones((n, 1))], 1)
        gmap = {g.index: self.idx.get(g.name, -1) for g in o.vertex_groups}
        bi = np.zeros((n, 4), dtype=np.int64)
        bw = np.zeros((n, 4))
        for v in me.vertices:
            gs = sorted([(g.weight, gmap[g.group]) for g in v.groups if gmap[g.group] >= 0], reverse=True)[:4]
            s = sum(w for w, _ in gs) or 1.0
            for k, (w, b) in enumerate(gs):
                bi[v.index, k] = b
                bw[v.index, k] = w / s
        self.bi, self.bw = bi, bw
        top = bi[:, 0]
        nm = np.array(self.names)
        topn = nm[top]
        self.sub = {
            "torso": np.nonzero(np.isin(topn, ["pelvis", "spine_01", "spine_02", "spine_03", "chest", "breath", "neck_01"]))[0],
            "head": np.nonzero(np.isin(topn, ["head", "jaw", "lip_L", "lip_R", "neck_02"]))[0],
            "muzzle": np.nonzero(np.isin(topn, ["head", "jaw", "lip_L", "lip_R"]) & (self.vco[:, 1] > self.J["neck2"].y + (self.J["nose"].y - self.J["neck2"].y) * 0.55))[0],
            "tail": np.nonzero(np.char.startswith(topn.astype(str), "tail_"))[0],
            "snout": np.nonzero(np.isin(topn, ["head", "jaw", "lip_L", "lip_R"]) & (self.vco[:, 1] > self.J["neck2"].y + (self.J["nose"].y - self.J["neck2"].y) * 0.7) & (self.vco[:, 2] < self.J["nose"].z + 0.06))[0],
            "all": np.arange(n),
        }
        for k, bl in self.leg_bones.items():
            # dolna część kończyny (bez łopatki/uda zlewających się z tułowiem)
            self.sub["leg_" + k] = np.nonzero(np.isin(topn, bl[-3:]))[0]
        legv = np.concatenate([self.sub["leg_" + k] for k in self.leg_bones])
        self.sub["body"] = np.setdiff1d(np.arange(n), legv)
        self.sub["rump"] = np.setdiff1d(np.setdiff1d(self.sub["body"], self.sub["tail"]), self.sub["head"])  # tułów z udami
        self.rest_inv = np.stack([np.array(self.rest[b].inverted()) for b in self.names])

    def skinned(self, P, subset="all"):
        sk = np.stack([np.array(P[b]) for b in self.names]) @ self.rest_inv
        ids = self.sub[subset]
        v = self.vco[ids]
        out = np.zeros((len(ids), 4))
        for k in range(4):
            M = sk[self.bi[ids, k]]
            out += self.bw[ids, k][:, None] * np.einsum("nij,nj->ni", M, v)
        return out[:, :3]

    def min_z(self, P, subset="all"):
        if len(self.sub[subset]) == 0:
            return 0.0
        return float(self.skinned(P, subset)[:, 2].min())

    # --- FK/IK
    def unrot(self, P, n):
        p = self.parent[n]
        return (P[p] @ self.relrest[n]) if p else self.relrest[n].copy()

    def aim(self, P, basis, n, d):
        M0 = self.unrot(P, n)
        R0 = M0.to_3x3()
        y0 = R0.col[1].normalized()
        q = y0.rotation_difference(d.normalized())
        Rb = R0.inverted() @ q.to_matrix() @ R0
        basis[n] = Rb.to_4x4()
        P[n] = M0 @ basis[n]

    def tail_of(self, P, n):
        return (P[n] @ Matrix.Translation((0, self.length[n], 0))).translation.copy()

    @staticmethod
    def two_bone(H, T, a, b, pole):
        d = T - H
        L = d.length
        L = min(max(L, abs(a - b) + 1e-4), a + b - 1e-4)
        e = d.normalized()
        pv = pole - e * pole.dot(e)
        if pv.length < 1e-6:
            pv = V((0, 0, 1)) - e * e.z
        pv.normalize()
        ca = (a * a + L * L - b * b) / (2 * a * L)
        ca = min(max(ca, -1.0), 1.0)
        sa = math.sqrt(1 - ca * ca)
        M = H + (e * ca + pv * sa) * a
        return M, H + e * L

    def frame_of(self, P, n):
        R = P[n].to_3x3() @ self.rest[n].to_3x3().inverted()
        return R @ V((1, 0, 0)), R @ V((0, 1, 0)), R @ V((0, 0, 1))

    def solve_leg(self, P, basis, key, L):
        bl = self.leg_bones[key]
        info = self.legrest[key]
        front = key[0] == "F"
        lat, fwd, up = self.frame_of(P, "chest" if front else "pelvis")
        if front:
            scap = bl[0]
            basis[scap] = Matrix.Rotation(L.get("scap", 0.0), 4, "X")
            P[scap] = self.unrot(P, scap) @ basis[scap]
            chain = bl[1:]
        else:
            chain = bl
        b_up, b_lo, b_ft, b_toe = chain
        H = self.unrot(P, b_up).translation.copy()
        a, b, Lf, Lt = self.length[b_up], self.length[b_lo], self.length[b_ft], self.length[b_toe]
        tip = V(L["tip"])
        # palce: kierunek świata (stopa na ziemi) albo względny (zgięcie względem śródstopia)
        X, Zw = V((1, 0, 0)), V((0, 0, 1))
        toe_w = ang_dir(info["toe_beta"] - L.get("toe_a", 0.0), X, Zw)
        wrel = L.get("toe_rel", 0.0)
        mode = L.get("mode", "expl")
        if mode == "expl":
            th = L.get("theta", info["theta"])
            d_ft = ang_dir(th, lat, up)
            toe_r = ang_dir(th + (info["toe_beta"] - info["theta"]) - L.get("toe_flex", 0.0), lat, up)
            d_toe = (toe_w.lerp(toe_r, wrel)).normalized()
            paw = tip - d_toe * Lt
            W = paw - d_ft * Lf
            pole = (-fwd if front else fwd) + lat * (0.08 if key[1] == "R" else -0.08)
            if L.get("pole") is not None:
                pole = V(L["pole"])
            M, Wc = self.two_bone(H, W, a, b, pole)
            self.aim(P, basis, b_up, M - H)
            self.aim(P, basis, b_lo, Wc - M)
            self.aim(P, basis, b_ft, d_ft)
            self.aim(P, basis, b_toe, d_toe)
            self.reach_err = max(getattr(self, "reach_err", 0.0), (Wc - W).length)
        else:  # pantograf: śródstopie równoległe do uda (+delta), palce w świecie
            d_toe = toe_w
            paw = tip - d_toe * Lt
            delta = info["delta"]
            eps = math.atan2(Lf * math.sin(delta), a + Lf * math.cos(delta))
            ap = math.sqrt(a * a + Lf * Lf + 2 * a * Lf * math.cos(delta))
            pole = fwd + lat * (0.08 if key[1] == "R" else -0.08)
            Vk, pc = self.two_bone(H, paw, ap, b, pole)
            c = (Vk - H).normalized()
            u = Quaternion(lat, -eps) @ c
            K = H + u * a
            w = (pc - Vk).normalized()
            A = K + w * b
            m = Quaternion(lat, delta) @ u
            self.aim(P, basis, b_up, u)
            self.aim(P, basis, b_lo, A - K)
            self.aim(P, basis, b_ft, m)
            self.aim(P, basis, b_toe, d_toe)
            self.reach_err = max(getattr(self, "reach_err", 0.0), (pc - paw).length)

    def evaluate(self, pose):
        """pose -> (basis dict, P dict). Bazy: lokalne macierze kości (jak pose_bone.matrix_basis)."""
        basis, P = {}, {}
        for n in self.names:
            if n in self.in_leg:
                if n in self.chain_start:
                    self.solve_leg(P, basis, self.chain_start[n], pose["legs"][self.chain_start[n]])
                continue
            if n == "root":
                basis[n] = Matrix.Identity(4)
            elif n == "pelvis":
                h = self.rest["pelvis"].translation
                pr = pose.get("pel_rot", (0, 0, 0))
                Rw = (Matrix.Rotation(pr[2], 4, "Z") @ Matrix.Rotation(pr[0], 4, "X") @ Matrix.Rotation(pr[1], 4, "Y"))
                Mw = Matrix.Translation(h + V(pose.get("pel_off", (0, 0, 0)))) @ Rw @ Matrix.Translation(-h) @ self.rest["pelvis"]
                M0 = self.unrot(P, n)
                basis[n] = M0.inverted() @ Mw
            elif n == "breath":
                s = pose.get("breath", 1.0)
                basis[n] = Matrix.Diagonal((s, 1.0 + (s - 1.0) * 0.3, s, 1.0))
            elif n.startswith("lip"):
                lift = pose.get("lip", (0.0, 0.0))[0 if n.endswith("_L") else 1]
                basis[n] = Matrix.Translation((0, lift, -lift * 0.25))
            else:
                r = pose.get("rot", {}).get(n)
                if r:
                    basis[n] = (Matrix.Rotation(r[0], 4, "X") @ Matrix.Rotation(r[1], 4, "Z") @ Matrix.Rotation(r[2] if len(r) > 2 else 0.0, 4, "Y"))
                else:
                    basis[n] = Matrix.Identity(4)
            P[n] = self.unrot(P, n) @ basis[n]
        return basis, P


# ------------------------------------------------------------------ pozy bazowe


def stand_pose(rig):
    legs = {}
    for k, info in rig.legrest.items():
        legs[k] = dict(tip=info["tip"].copy(), theta=info["theta"], toe_a=0.0, toe_rel=0.0, toe_flex=0.0, scap=0.0, mode="expl")
    rot = {n: [0.0, 0.0, 0.0] for n in rig.names if n not in rig.in_leg and n not in ("root", "pelvis", "breath", "lip_L", "lip_R")}
    return dict(pel_off=V((0, 0, 0)), pel_rot=[0.0, 0.0, 0.0], rot=rot, legs=legs, breath=1.0, lip=[0.0, 0.0])


def add_rot(pose, bone, pitch=0.0, yaw=0.0, roll=0.0):
    r = pose["rot"].setdefault(bone, [0.0, 0.0, 0.0])
    r[0] += pitch
    r[1] += yaw
    r[2] += roll


def set_tail(pose, rig, pitch=0.0, yaw=0.0, wave=0.0, phase=0.0, curl=0.0):
    n = rig.n_tail
    for i in range(n):
        f = (i + 1) / n
        add_rot(pose, "tail_%02d" % (i + 1), pitch / n * (1.4 - 0.6 * f) + curl * f / n, yaw / n + wave * math.sin(phase - i * 0.9) * (0.5 + f) / n)


def set_neck(pose, pitch=0.0, yaw=0.0, head_pitch=0.0, head_yaw=0.0, roll=0.0):
    add_rot(pose, "neck_01", pitch * 0.55, yaw * 0.45, roll * 0.3)
    add_rot(pose, "neck_02", pitch * 0.45, yaw * 0.55, roll * 0.3)
    add_rot(pose, "head", head_pitch, head_yaw, roll * 0.4)


def set_ears(pose, back=0.0, out=0.0, l_extra=0.0, r_extra=0.0):
    """back>0: uszy położone do tyłu; out: odchylenie na boki."""
    add_rot(pose, "ear_L", -back + l_extra, 0.0, -out)
    add_rot(pose, "ear_R", -back + r_extra, 0.0, out)


def set_spine(pose, pitch=0.0, yaw=0.0, roll=0.0, flex=0.0):
    """pitch/yaw/roll rozkładane na kręgosłup; flex>0 = grzbiet wygięty w łuk (zebranie w galopie)."""
    add_rot(pose, "spine_01", pitch * 0.25 + flex * 0.9, yaw * 0.25, roll * 0.25)
    add_rot(pose, "spine_02", pitch * 0.25 - flex * 0.2, yaw * 0.25, roll * 0.25)
    add_rot(pose, "spine_03", pitch * 0.25 - flex * 0.35, yaw * 0.25, roll * 0.25)
    add_rot(pose, "chest", pitch * 0.25 - flex * 0.35, yaw * 0.25, roll * 0.25)


# ------------------------------------------------------------------ chody


def gait_pose(rig, G, t_norm):
    """Poza chodu w fazie t_norm∈[0,1). G: parametry chodu (period, speed, duty, phases, ...)."""
    pose = stand_pose(rig)
    T = G["period"]
    S = G["speed"] * G["duty"] * T  # przesuw stopy w podporze
    loads = {}
    sep = {}
    for k in LEGS:
        info = rig.legrest[k]
        L = pose["legs"][k]
        front = k[0] == "F"
        u = (t_norm - G["phases"][k]) % 1.0
        duty = G["duty"]
        tip0 = info["tip"].copy()
        tip0.y += G.get("bias_f" if front else "bias_h", 0.0)
        tip0.x *= G.get("narrow", 1.0)
        roll_max = math.radians(G.get("toe_roll", 35.0))
        th_rest = info["theta"]
        a0, a1 = math.radians(G.get("meta_in", 6.0)), math.radians(G.get("meta_out", 22.0))
        flex = math.radians(G["flex_f"] if front else G.get("flex_h", 40.0))
        if u < duty:
            s = u / duty
            y = tip0.y + S * 0.5 - s * S
            z = tip0.z
            roll = roll_max * max(0.0, (s - 0.72) / 0.28) ** 1.5
            theta = th_rest + lerp(a0, -a1, s)
            loads[k] = math.sin(math.pi * s)
            toe_a = roll
        else:
            s = (u - duty) / (1 - duty)
            e = ease5(s) * 1.06 - 0.06 * s ** 3  # lekki wymach przed postawieniem
            y = tip0.y - S * 0.5 + S * e
            hh = G["lift_f"] if front else G["lift_h"]
            z = tip0.z + hh * math.sin(math.pi * min(s * 1.08, 1.0)) ** 0.9 * (1.0 + 0.3 * (0.5 - s))
            theta = th_rest + lerp(-a1, a0, ease(s)) - flex * math.sin(math.pi * min(s * 1.15, 1.0)) ** 1.2
            loads[k] = 0.0
            toe_a = roll_max * (1.0 - ease(s * 1.6)) + math.radians(G.get("toe_curl", 25.0)) * math.sin(math.pi * s)
        L["tip"] = V((tip0.x, y, z))
        L["theta"] = theta
        L["toe_a"] = toe_a
        L["mode"] = "expl" if (front or G.get("hind_expl")) else "panto"
        if front:
            L["scap"] = math.radians(G.get("scap", 12.0)) * ((y - tip0.y) / max(S * 0.5, 1e-3))
        sep[k] = y
    return pose, loads, sep


def gait_clip(rig, G, n_frames):
    """Pełny cykl: pozy klatek 0..n (ostatnia = pierwsza), z obciążeniami do ruchu tułowia."""
    raw = []
    for f in range(n_frames + 1):
        t = (f % n_frames) / n_frames
        raw.append((t,) + gait_pose(rig, G, t))
    lf = np.array([r[2]["FL"] + r[2]["FR"] for r in raw[:-1]])
    lh = np.array([r[2]["HL"] + r[2]["HR"] for r in raw[:-1]])
    ll = np.array([r[2]["FL"] + r[2]["HL"] for r in raw[:-1]])
    lr = np.array([r[2]["FR"] + r[2]["HR"] for r in raw[:-1]])
    sp = np.array([(r[3]["FL"] + r[3]["FR"]) * 0.5 - (r[3]["HL"] + r[3]["HR"]) * 0.5 for r in raw[:-1]])
    mt, mf, mh, ms = (lf + lh).mean(), lf.mean(), lh.mean(), sp.mean()
    S = G["speed"] * G["duty"] * G["period"]
    poses = []
    for i, (t, pose, loads, sepd) in enumerate(raw):
        j = i % n_frames
        tot = lf[j] + lh[j] - mt
        dfh = (lf[j] - mf) - (lh[j] - mh)
        bob = -G["bob"] * tot
        # wygładzone fazowo kołysanie (podparcie po stronie -> przechył i przesunięcie)
        side = lr[j] - ll[j]
        pose["pel_off"] = V((G.get("sway", 0.0) * side, G.get("surge", 0.0) * math.sin(2 * math.pi * (t * 2 + 0.1)), bob - G.get("crouch", 0.0)))
        pitch = -G["pitch"] * dfh
        gather = (sp[j] - ms) / max(S, 1e-3)
        pose["pel_rot"] = [pitch + G.get("flex", 0.0) * gather * 0.5, G.get("roll", 0.0) * side, G.get("yaw", 0.0) * side]
        set_spine(pose, flex=-G.get("flex", 0.0) * gather, yaw=-G.get("yaw", 0.0) * side * 1.2)
        nod = G.get("nod", 0.0) * math.cos(4 * math.pi * (t + G.get("nod_phase", 0.0)))
        set_neck(pose, pitch=G.get("neck", 0.0) - pitch * 0.7 + nod - G.get("flex", 0.0) * gather * 0.4, head_pitch=G.get("head", 0.0) - nod * 0.4,
                 yaw=G.get("yaw", 0.0) * side * 0.8)
        set_ears(pose, back=G.get("ears_back", 0.0))
        set_tail(pose, rig, pitch=G.get("tail_pitch", 0.0) + G.get("tail_bob", 0.0) * tot, wave=G.get("tail_wave", 0.0), phase=2 * math.pi * t * G.get("tail_freq", 1.0))
        pose["breath"] = 1.0 + G.get("breath", 0.02) * math.sin(2 * math.pi * t * 2)
        poses.append(pose)
    return poses


# ------------------------------------------------------------------ zapis klipów


class ClipWriter:
    def __init__(self, rig):
        self.rig = rig
        self.arm = rig.arm
        if self.arm.animation_data is None:
            self.arm.animation_data_create()

    def write(self, name, bases):
        """bases: lista słowników basis per klatka. Tworzy akcję + ścieżkę NLA o nazwie klipu."""
        arm = self.arm
        act = bpy.data.actions.new(name)
        act.use_fake_user = True
        slot = act.slots.new(id_type="OBJECT", name="Rig")
        cb = anim_utils.action_ensure_channelbag_for_slot(act, slot)
        nf = len(bases)
        frames = np.arange(nf, dtype=np.float64)
        for n in self.rig.names:
            pb = 'pose.bones["%s"]' % n
            qs, ls, ss = [], [], []
            prev = None
            for bdict in bases:
                m = bdict[n]
                loc, q, sc = m.decompose()
                if prev is not None and prev.dot(q) < 0:
                    q = -q
                prev = q
                qs.append(q)
                ls.append(loc)
                ss.append(sc)
            chans = [("rotation_quaternion", 4, [[q.w, q.x, q.y, q.z] for q in qs])]
            # translacje: root/miednica/wargi zawsze; pozostałe kości, gdy rozwiązanie FK/IK je zawiera
            # (np. dociągnięcie łańcucha nogi), żeby eksport zgadzał się z pozą użytą do osiadania na grunt
            if n in ("root", "pelvis") or n.startswith("lip") or max(l.length for l in ls) > 1e-4:
                chans.append(("location", 3, [[l.x, l.y, l.z] for l in ls]))
            if n == "breath":
                chans.append(("scale", 3, [[s.x, s.y, s.z] for s in ss]))
            for path, k, vals in chans:
                arr = np.array(vals)
                for c in range(k):
                    fc = cb.fcurves.new(pb + "." + path, index=c, group_name=n)
                    fc.keyframe_points.add(nf)
                    co = np.empty(nf * 2)
                    co[0::2] = frames
                    co[1::2] = arr[:, c]
                    fc.keyframe_points.foreach_set("co", co)
                    fc.keyframe_points.foreach_set("interpolation", [1] * nf)
                    fc.update()
        track = arm.animation_data.nla_tracks.new()
        track.name = name
        strip = track.strips.new(name, 0, act)
        strip.action_frame_start = 0
        strip.action_frame_end = nf - 1
        if hasattr(strip, "action_slot"):
            strip.action_slot = slot
        track.mute = False
        return act, slot


# ------------------------------------------------------------------ narzędzia klipów


def settle_pelvis(rig, pose, subset, target=0.004, iters=6, up_only=False):
    """Przesuwa tułów w pionie tak, by najniższy wierzchołek podzbioru był na wysokości target."""
    for _ in range(iters):
        _, P = rig.evaluate(pose)
        mz = rig.min_z(P, subset)
        dz = target - mz
        if up_only and dz < 0:
            return pose
        if abs(dz) < 0.0008:
            break
        pose["pel_off"] = V(pose["pel_off"]) + V((0, 0, dz))
    return pose


def leg_floor(rig, pose, margin=0.003, iters=4, legs=LEGS):
    """Żadna kończyna nie wchodzi w grunt: cel stopy podnoszony o głębokość zanurzenia jej siatki."""
    for k in legs:
        sub = "leg_" + k
        if len(rig.sub.get(sub, [])) == 0:
            continue
        prev = None
        for _ in range(iters):
            _, P = rig.evaluate(pose)
            m = rig.min_z(P, sub)
            L = pose["legs"][k]
            if prev and m < prev[0] + 0.35 * (margin - prev[0]):
                L["tip"] = prev[1]  # ziemi dotyka łokieć lub sierść ramienia: unoszenie łapy nic nie daje
                break
            if m >= margin - 1e-4:
                break
            prev = (m, V(L["tip"]))
            L["tip"] = V(L["tip"]) + V((0, 0, margin - m))
    return pose


def ground_clamp(rig, pose, margin=0.002):
    leg_floor(rig, pose)
    _, P = rig.evaluate(pose)
    mz = rig.min_z(P, "body")
    mh = rig.min_z(P, "head")
    mt = rig.min_z(P, "tail") if len(rig.sub["tail"]) else 1.0
    m = min(mz, mh)
    if m < margin:
        pose["pel_off"] = V(pose["pel_off"]) + V((0, 0, margin - m))
    return pose


def solve_angle(rig, pose, apply, subset, target, lo, hi, iters=14):
    """Szuka kąta x∈[lo,hi] (apply(pose_kopia, x)), przy którym min z podzbioru = target (monotonicznie)."""
    def f(x):
        p = deep_copy(pose)
        apply(p, x)
        _, P = rig.evaluate(p)
        return rig.min_z(P, subset) - target
    flo, fhi = f(lo), f(hi)
    if flo * fhi > 0:
        return lo if abs(flo) < abs(fhi) else hi
    for _ in range(iters):
        mid = 0.5 * (lo + hi)
        fm = f(mid)
        if fm * flo <= 0:
            hi, fhi = mid, fm
        else:
            lo, flo = mid, fm
    return 0.5 * (lo + hi)


def solve_first(rig, pose, apply, subset, target, start, end, steps=32):
    """Pierwszy kąt od start ku end, przy którym min z podzbioru spada do target (skan + bisekcja)."""
    def f(x):
        p = deep_copy(pose)
        apply(p, x)
        _, P = rig.evaluate(p)
        return rig.min_z(P, subset) - target
    prev = start
    fp = f(start)
    if fp <= 0:
        return start
    for i in range(1, steps + 1):
        x = start + (end - start) * i / steps
        fx = f(x)
        if fx <= 0:
            lo, hi = prev, x
            for _ in range(10):
                mid = 0.5 * (lo + hi)
                if f(mid) <= 0:
                    hi = mid
                else:
                    lo = mid
            return hi
        prev = x
    return None


def bake_poses(rig, poses, clamp=True):
    out = []
    for p in poses:
        if clamp:
            p = ground_clamp(rig, p)
        b, _ = rig.evaluate(p)
        out.append(b)
    return out


def foot_metrics(rig, poses, G, n_frames):
    """Pomiar: prędkość czubków palców w podporze (ground_speed) i poślizg (odchylenie)."""
    speeds, slips = [], []
    for k in LEGS:
        tips = []
        for p in poses[:-1]:
            _, P = rig.evaluate(p)
            tips.append(rig.tail_of(P, rig.leg_bones[k][-1]))
        for f in range(n_frames):
            t = f / n_frames
            u = (t - G["phases"][k]) % 1.0
            u2 = ((f + 1) / n_frames - G["phases"][k]) % 1.0
            if u < G["duty"] * 0.7 and u2 < G["duty"] * 0.7 and u2 > u:
                a, b = tips[f], tips[(f + 1) % n_frames]
                speeds.append(-(b.y - a.y) * FPS)
                slips.append(abs(b.z - a.z) * FPS)
    return float(np.mean(speeds)), float(np.max(slips) if slips else 0.0)


# ------------------------------------------------------------------ klipy


def clip_idle(rig, spec, n=120):
    A = spec["anim"]
    poses = []
    for f in range(n + 1):
        t = (f % n) / n
        p = stand_pose(rig)
        br = math.sin(2 * math.pi * t * 3)
        p["breath"] = 1.0 + 0.035 * br
        sh = math.sin(2 * math.pi * t)
        p["pel_off"] = V((0.012 * sh * spec["withers"] / 0.8, 0.004 * math.sin(4 * math.pi * t), 0.003 * br - 0.002))
        p["pel_rot"] = [0.008 * br, 0.025 * sh, 0.0]
        set_spine(p, pitch=0.01 * br, roll=-0.02 * sh)
        look = math.sin(2 * math.pi * t) * 0.6 + math.sin(4 * math.pi * t + 1.0) * 0.4
        set_neck(p, pitch=A.get("idle_neck", 0.0) + 0.04 * math.sin(2 * math.pi * t + 0.7), yaw=0.22 * look,
                 head_pitch=A.get("idle_head", 0.0) + 0.05 * math.sin(4 * math.pi * t), head_yaw=0.12 * look)
        set_ears(p, back=A.get("ears_rest", 0.1), l_extra=-0.5 * pulse(t, 0.31, 0.02) + 0.35 * pulse(t, 0.77, 0.03),
                 r_extra=-0.55 * pulse(t, 0.55, 0.02) + 0.3 * pulse(t, 0.12, 0.03))
        set_tail(p, rig, pitch=A.get("tail_rest", 0.0), wave=A.get("tail_idle_wave", 0.15), phase=2 * math.pi * t)
        p["rot"]["jaw"][0] = -0.03 * max(0.0, br) * A.get("pant", 0.0)
        poses.append(p)
    return dict(poses=poses, loop=True)


def build_clips(arm, mesh_obj, spec, J):
    rig = Rig(arm, mesh_obj, spec, J)
    spec["_rig"] = rig
    cw = ClipWriter(rig)
    A = spec["anim"]
    meta = {}
    fit_gaits(rig, spec)
    for name, fn in CLIP_LIST(spec):
        rig.reach_err = 0.0
        r = fn(rig, spec)
        poses = r["poses"]
        rig.reach_err = 0.0
        bases = bake_poses(rig, poses, clamp=r.get("clamp", True))
        cw.write(name, bases)
        nf = len(poses) - 1
        m = dict(length=round(nf / FPS, 4), loop=bool(r["loop"]))
        for k in ("ground_speed", "hit_time", "foot_contacts", "events", "slip", "gait", "turn_rate", "hit_times",
                  "pace_angle", "direction", "fall_side", "trunk_dist"):
            if k in r:
                m[k] = r[k]
        if name == "Death":
            m["fall_side"] = 1.0  # death_pose: przewrót jak Death_3 (wl_anim2.death_pose_s side=+1)
        meta[name] = m
        print("CLIP %s/%s: %.2fs loop=%s reach_err=%.4f %s" % (spec["id"], name, nf / FPS, r["loop"], rig.reach_err,
              ("gs=%.3f slip=%.3f" % (r["ground_speed"], r.get("slip", 0.0))) if "ground_speed" in r else ""))
    return meta


def stance_error(rig, G, poses, n):
    """Największa odległość czubka palców od celu w podporze [m]: kończyna za krótka = łapa ślizga się i unosi."""
    worst = 0.0
    for f in range(n):
        _, P = rig.evaluate(poses[f])
        for k in LEGS:
            u = (f / n - G["phases"][k]) % 1.0
            if u < G.get("duty_" + k, G["duty"]) + 0.5 / n:
                tip = rig.tail_of(P, rig.leg_bones[k][-1])
                worst = max(worst, (tip - V(poses[f]["legs"][k]["tip"])).length)
    return worst


def fit_gait(rig, spec, G, make, tol=0.004):
    """Dopasowuje chód do długości kończyn (24.12, B256): najpierw niższe biodra (do 5 % wysokości w kłębie),
    potem krótszy krok, aż łapa w podporze dosięga celu co do tol."""
    w = spec["withers"]
    c0 = G.get("crouch", 0.0)
    e0 = e = make(G)
    for i in range(40):
        if e <= tol:
            break
        if G.get("crouch", 0.0) < c0 + 0.05 * w and i % 2 == 0:
            G["crouch"] = G.get("crouch", 0.0) + 0.01 * w
        else:
            G["speed"] *= 0.97
            if "disp" in G:
                G["disp"] = {k: tuple(V(d) * 0.97) for k, d in G["disp"].items()}
                G["S_norm"] = G.get("S_norm", 1.0) * 0.97
        e = make(G)
    if e0 > tol:
        print("FIT %s %s: błąd %.4f -> %.4f, prędkość %.2f, przysiad %.3f" % (spec["id"], G.get("name"), e0, e, G["speed"], G["crouch"]))
    return G


def fit_gaits(rig, spec):
    for G in spec["anim"]["gaits"].values():
        G["period"] = G["frames"] / FPS
        fit_gait(rig, spec, G, lambda g: stance_error(rig, g, gait_clip(rig, g, g["frames"]), g["frames"]))


def clip_gait(key):
    def fn(rig, spec):
        G = dict(spec["anim"]["gaits"][key])
        n = G["frames"]
        G["period"] = n / FPS
        poses = gait_clip(rig, G, n)
        gs, slip = foot_metrics(rig, poses, G, n)
        contacts = {k: round(((G["phases"][k]) % 1.0) * G["period"], 4) for k in LEGS}
        return dict(poses=poses, loop=True, ground_speed=round(gs, 4), slip=round(slip, 4), foot_contacts=contacts, gait=G.get("name", key), clamp=False)
    return fn


def leg_reach(rig, pose, keys):
    rig.reach_err = 0.0
    errs = {}
    basis, P = {}, {}
    _, P = rig.evaluate(pose)
    tot = 0.0
    for k in keys:
        L = pose["legs"][k]
        tip = rig.tail_of(P, rig.leg_bones[k][-1])
        tot += (tip - V(L["tip"])).length
    return tot


def solve_pitch(rig, pose, keys, lo, hi, iters=12):
    """Największe pochylenie tułowia (od lo=0 ku hi), przy którym nogi keys jeszcze sięgają celów."""
    for _ in range(iters):
        mid = 0.5 * (lo + hi)
        p = deep_copy(pose)
        p["pel_rot"][0] = mid
        if leg_reach(rig, p, keys) < 0.004:
            lo = mid
        else:
            hi = mid
    p = deep_copy(pose)
    p["pel_rot"][0] = lo
    return p


def lying_pose(rig, spec):
    A = spec["anim"]
    J = rig.J
    p = stand_pose(rig)
    lr = rig.legrest
    fl = lr["FL"]["L1"] + lr["FL"]["L2"]
    hl = lr["HL"]["L1"] + lr["HL"]["L2"]
    for k in LEGS:
        L = p["legs"][k]
        info = lr[k]
        sx = 1.0 if k[1] == "R" else -1.0
        L["mode"] = "expl"
        L["toe_rel"] = 1.0
        if A["lying"] == "sphinx":
            if k[0] == "F":
                sh = rig.head_rest(rig.leg_bones[k][1])
                L["tip"] = V((sx * abs(info["tip"].x) * 1.05, sh.y + fl * 0.95, info["tip"].z))
                L["theta"] = math.radians(84)
                L["toe_flex"] = math.radians(-12)
            else:
                hp = rig.head_rest(rig.leg_bones[k][0])
                L["tip"] = V((sx * (abs(info["tip"].x) + 0.07 * spec["withers"]), hp.y + hl * 0.55, info["tip"].z))
                L["theta"] = math.radians(86)
                L["toe_flex"] = math.radians(-10)
        else:
            if k[0] == "F":
                el = rig.head_rest(rig.leg_bones[k][2])
                L["tip"] = V((sx * abs(info["tip"].x) * 1.25, el.y - 0.02 * spec["withers"], info["tip"].z + 0.01))
                L["theta"] = math.radians(-96)
                L["toe_flex"] = math.radians(-35)
            else:
                hp = rig.head_rest(rig.leg_bones[k][0])
                L["tip"] = V((sx * (abs(info["tip"].x) + 0.12 * spec["withers"]), hp.y + hl * 0.62, info["tip"].z + 0.01))
                L["theta"] = math.radians(88)
                L["toe_flex"] = math.radians(-20)
    p["pel_off"] = V((0, 0, -spec["withers"] * 0.4))
    p["pel_rot"][1] = A.get("lie_roll", 0.0)
    set_neck(p, pitch=A.get("lie_neck", 0.25), head_pitch=A.get("lie_head", -0.15))
    set_ears(p, back=0.15)
    set_tail(p, rig, pitch=A.get("lie_tail", -0.2), yaw=A.get("lie_tail_yaw", 0.9))
    if A["lying"] == "sphinx":
        level_belly(rig, spec, p)
        return p
    settle_pelvis(rig, p, "body", 0.004)
    for _ in range(2):
        leg_floor(rig, p)
        settle_pelvis(rig, p, "body", 0.004)
    return p


def level_belly(rig, spec, p):
    """Leżenie na mostku: zad i pierś na ziemi (pochylenie lie_pitch dobrane dla gatunku z obrazu, bo łopatki
    i sierść zaburzają pomiar z siatki), tylne stopy płasko przy biodrach, przednie łapy przed piersią."""
    w = spec["withers"]
    c = spec["anim"].get("lie_hind", 0.30)
    pitch = spec["anim"].get("lie_pitch", 0.10)
    p["pel_rot"][0] = pitch
    set_neck(p, pitch=-pitch * 0.7)
    ids = np.setdiff1d(rig.sub["rump"], np.nonzero(np.isin(np.array(rig.names)[rig.bi[:, 0]], ["neck_01"]))[0])
    arm = [b for k in ("FL", "FR") for b in rig.leg_bones[k]]
    limb = np.isin(np.array(rig.names)[rig.bi[ids]], arm)
    rig.sub["lie"] = ids[(rig.bw[ids] * limb).sum(1) < 0.25]  # tułów i uda bez ramion i szyi
    for _i in range(8):
        _, P = rig.evaluate(p)
        for k in ("HL", "HR"):
            L = p["legs"][k]
            h = rig.unrot(P, rig.leg_bones[k][0]).translation
            L["tip"] = V((L["tip"].x, h.y + c * w, rig.legrest[k]["tip"].z + 0.006))
            L["theta"] = flat_theta(rig, P, k)
            flat_toe(rig, L, k)
        leg_floor(rig, p, iters=3, legs=("HL", "HR"))
        settle_pelvis(rig, p, "lie", -0.006 * w)
    forelegs_flat(rig, p, w)


def flat_theta(rig, P, k, deg=87.0):
    """Kąt śródstopia leżącego płasko na ziemi: theta liczy się w układzie piersi/miednicy, więc odejmuje jej wznios."""
    _lat, fwd, _up = rig.frame_of(P, "chest" if k[0] == "F" else "pelvis")
    return math.radians(deg) - math.asin(max(-1.0, min(1.0, fwd.z)))


def flat_toe(rig, L, k):
    """Palce poziomo na ziemi przy zadanym kierunku śródstopia theta (toe_rel = 1)."""
    info = rig.legrest[k]
    L["toe_rel"] = 1.0
    L["toe_flex"] = L["theta"] + (info["toe_beta"] - info["theta"]) - math.radians(88)


def forelegs_flat(rig, p, w, far=0.80, dirs=None):
    """Przednie łapy ułożone przed piersią, przedramię na ziemi: najbliższe ułożenie, przy którym łokieć i
    przedramię jeszcze nie wchodzą w grunt. dirs: {noga: (kierunek w przód, przesunięcie w bok)} w świecie."""
    _, P = rig.evaluate(p)
    for k in ("FL", "FR"):
        L = p["legs"][k]
        h = rig.unrot(P, rig.leg_bones[k][1]).translation
        d, side = dirs[k] if dirs else (V((0, 1, 0)), 0.0)
        r = V((d.y, -d.x, 0))
        L["theta"] = flat_theta(rig, P, k)
        flat_toe(rig, L, k)
        x0 = L["tip"].x if not dirs else None
        ok = None
        reach = far
        while reach > 0.16:
            t = V((h.x, h.y, 0)) + d * reach * w + r * side * w
            L["tip"] = V((x0 if x0 is not None else t.x, t.y, rig.legrest[k]["tip"].z + 0.006))
            rig.reach_err = 0.0
            _, P2 = rig.evaluate(p)
            low = rig.min_z(P2, "leg_" + k) < -0.012 * w
            if ok is not None and (low or rig.reach_err > 0.002):
                break
            if rig.reach_err > 0.002:  # łapa jeszcze za daleko (kończyna wyprostowana)
                reach -= 0.02
                continue
            ok = V(L["tip"])
            reach -= 0.02
        L["tip"] = ok or L["tip"]


def mid_pose(rig, spec, stand, lie):
    """Poza pośrednia: siad (drapieżniki, tylne nogi złożone) albo klęk (kopytne, przednie złożone)."""
    A = spec["anim"]
    p = deep_copy(stand)
    if A["lying"] == "sphinx":
        for k in ("HL", "HR"):
            p["legs"][k] = deep_copy(lie["legs"][k])
            p["legs"][k]["tip"].y -= 0.05 * spec["withers"]
        p["pel_off"] = V((0, -0.06 * spec["withers"], lie["pel_off"].z * 0.55))
        p = solve_pitch(rig, p, ("FL", "FR"), 0.0, 0.9)
        set_neck(p, pitch=-p["pel_rot"][0] * 0.8)
        set_tail(p, rig, pitch=-0.3, yaw=0.4)
    else:
        for k in ("FL", "FR"):
            p["legs"][k] = deep_copy(lie["legs"][k])
        p["pel_off"] = V((0, 0.04 * spec["withers"], lie["pel_off"].z * 0.45))
        p = solve_pitch(rig, p, ("HL", "HR"), 0.0, -0.9)
        set_neck(p, pitch=-p["pel_rot"][0] * 0.6 + 0.1)
    p = ground_clamp(rig, p)
    return p


def transition(rig, keys, n, arcs=0.06):
    """Przejście przez pozy kluczowe keys=[(t, pose, okna_nóg)], okna nóg: {noga: (a, b)} w czasie względnym."""
    poses = []
    for f in range(n + 1):
        t = f / n
        for i in range(len(keys) - 1):
            if keys[i][0] <= t <= keys[i + 1][0]:
                break
        t0, A_, _ = keys[i]
        t1, B_, wins = keys[i + 1]
        u = (t - t0) / max(t1 - t0, 1e-6)
        wb = ease5(u)
        p = deep_lerp(A_, B_, wb)
        for k in LEGS:
            a, b = wins.get(k, (0.0, 1.0))
            wk = win(u, a, b)
            p["legs"][k] = deep_lerp(A_["legs"][k], B_["legs"][k], wk)
            d = (V(B_["legs"][k]["tip"]) - V(A_["legs"][k]["tip"])).length
            p["legs"][k]["tip"] = V(p["legs"][k]["tip"]) + V((0, 0, min(arcs, d * 0.45) * math.sin(math.pi * wk)))
        poses.append(p)
    return poses


def clip_lie(rig, spec):
    st = stand_pose(rig)
    set_ears(st, back=spec["anim"].get("ears_rest", 0.1))
    lie = lying_pose(rig, spec)
    mid = mid_pose(rig, spec, st, lie)
    spec["_lie"] = lie
    spec["_mid"] = mid
    if spec["anim"]["lying"] == "sphinx":
        keys = [(0.0, st, {}), (0.45, mid, {"HL": (0.0, 0.8), "HR": (0.1, 0.9), "FL": (0.3, 1.0), "FR": (0.3, 1.0)}),
                (1.0, lie, {"FL": (0.0, 0.8), "FR": (0.15, 0.95), "HL": (0.0, 1.0), "HR": (0.0, 1.0)})]
    else:
        keys = [(0.0, st, {}), (0.45, mid, {"FL": (0.0, 0.75), "FR": (0.15, 0.9)}),
                (1.0, lie, {"HL": (0.0, 0.85), "HR": (0.1, 0.95)})]
    n = spec["anim"].get("lie_frames", 54)
    return dict(poses=transition(rig, keys, n), loop=False)


def clip_stand_up(rig, spec):
    st = stand_pose(rig)
    lie, mid = spec["_lie"], spec["_mid"]
    if spec["anim"]["lying"] == "sphinx":
        keys = [(0.0, lie, {}), (0.45, mid, {"FL": (0.0, 0.7), "FR": (0.1, 0.8)}),
                (1.0, st, {"HL": (0.0, 0.75), "HR": (0.1, 0.85), "FL": (0.0, 0.6), "FR": (0.0, 0.6)})]
    else:
        keys = [(0.0, lie, {}), (0.45, mid, {"HL": (0.0, 0.85), "HR": (0.1, 0.95)}),
                (1.0, st, {"FL": (0.0, 0.7), "FR": (0.2, 0.9)})]
    n = spec["anim"].get("stand_frames", 45)
    return dict(poses=transition(rig, keys, n), loop=False)


def clip_rest(rig, spec, n=150):
    lie = spec["_lie"]
    poses = []
    for f in range(n + 1):
        t = (f % n) / n
        p = deep_copy(lie)
        br = math.sin(2 * math.pi * t * 4)
        p["breath"] = 1.0 + 0.045 * br
        p["pel_off"] = V(p["pel_off"]) + V((0, 0, 0.002 * br))
        look = math.sin(2 * math.pi * t) * 0.7 + 0.3 * math.sin(6 * math.pi * t)
        set_neck(p, pitch=0.03 * math.sin(2 * math.pi * t + 1.0), yaw=0.18 * look, head_yaw=0.1 * look)
        set_ears(p, l_extra=-0.5 * pulse(t, 0.4, 0.015), r_extra=-0.5 * pulse(t, 0.72, 0.015))
        set_tail(p, rig, wave=0.08, phase=2 * math.pi * t)
        poses.append(p)
    return dict(poses=poses, loop=True)


def clip_alert(rig, spec, n=90):
    A = spec["anim"]
    poses = []
    for f in range(n + 1):
        t = (f % n) / n
        p = stand_pose(rig)
        br = math.sin(2 * math.pi * t * 4)
        p["breath"] = 1.0 + 0.04 * br
        p["pel_off"] = V((0, -0.012 * spec["withers"], 0.004))
        p["pel_rot"][0] = 0.03
        scan = math.sin(2 * math.pi * t) * 0.8 + 0.2 * math.sin(6 * math.pi * t)
        set_neck(p, pitch=A.get("alert_neck", 0.3), yaw=0.22 * scan, head_pitch=A.get("alert_head", -0.12), head_yaw=0.1 * scan)
        set_ears(p, back=-0.22, l_extra=0.12 * math.sin(2 * math.pi * t * 2), r_extra=0.12 * math.sin(2 * math.pi * t * 2 + 1.3))
        set_tail(p, rig, pitch=A.get("alert_tail", 0.25), wave=A.get("alert_tail_wave", 0.05), phase=2 * math.pi * t * 3)
        poses.append(p)
    return dict(poses=poses, loop=True)


def graze_base(rig, spec, target):
    """Poza żerowania: pysk przy ziemi PRZED przednimi łapami (szyja w przód i w dół, nie pod klatkę).
    Jeśli szyja nie sięga, przód stopniowo się obniża (łokcie, rozstawione i wysunięte przednie łapy)."""
    A = spec["anim"]
    w = spec["withers"]
    kh = A.get("graze_head_k", 0.35)
    mx = A.get("graze_max_neck", 1.5)
    sub = "snout" if len(rig.sub["snout"]) > 20 else "muzzle"

    def base(level):
        p = stand_pose(rig)
        for k in ("FL", "FR"):
            p["legs"][k]["tip"].y += (A.get("graze_front", 0.03) + 0.04 * level) * w
            p["legs"][k]["tip"].x *= 1.15 + 0.08 * level
        p["pel_rot"][0] = -A.get("graze_pitch", 0.06) - 0.035 * level
        p["pel_off"] = V((0, 0.0, -(A.get("graze_crouch", 0.02) + 0.012 * level) * w))
        set_spine(p, pitch=-A.get("graze_spine", 0.05) - 0.02 * level)
        return p

    def apply(q, x):
        add_rot(q, "neck_01", x * 0.72, 0.0, 0.0)
        add_rot(q, "neck_02", x * 0.28, 0.0, 0.0)
        add_rot(q, "head", x * kh, 0.0, 0.0)

    best = None
    for level in range(8):
        p = base(level)
        _, P0 = rig.evaluate(p)
        tip_y = max(V(p["legs"][k]["tip"]).y for k in ("FL", "FR"))
        steps = 40
        for i in range(1, steps + 1):
            x = -mx * i / steps
            q = deep_copy(p)
            apply(q, x)
            _, P = rig.evaluate(q)
            pts = rig.skinned(P, sub)
            if pts[:, 2].min() <= target:
                # bisekcja kąta między poprzednim a bieżącym krokiem
                lo, hi = -mx * (i - 1) / steps, x
                for _ in range(10):
                    mid = 0.5 * (lo + hi)
                    q2 = deep_copy(p)
                    apply(q2, mid)
                    _, P2 = rig.evaluate(q2)
                    if rig.skinned(P2, sub)[:, 2].min() <= target:
                        hi = mid
                    else:
                        lo = mid
                q = deep_copy(p)
                apply(q, hi)
                _, P = rig.evaluate(q)
                cy = rig.skinned(P, sub)[:, 1].mean()
                if cy >= tip_y + 0.04 * w:
                    return q
                if best is None:
                    best = q
                break
    if best is not None:
        return best
    p = base(7)
    apply(p, -mx)
    return p


def clip_graze(rig, spec, n=120):
    A = spec["anim"]
    kind = A.get("graze", "grass")
    base = graze_base(rig, spec, 0.012 if kind == "grass" else 0.035)
    poses = []
    for f in range(n + 1):
        t = (f % n) / n
        p = deep_copy(base)
        if kind == "grass":
            chew = math.sin(2 * math.pi * t * 10)
            p["rot"]["jaw"][0] += -0.07 * (0.5 + 0.5 * chew)
            p["rot"]["jaw"][1] += 0.035 * math.cos(2 * math.pi * t * 10)
            tug = pulse(t, 0.2, 0.03) + pulse(t, 0.45, 0.03) + pulse(t, 0.7, 0.03) + pulse(t, 0.93, 0.03)
            set_neck(p, pitch=0.07 * tug, yaw=0.12 * math.sin(2 * math.pi * t), head_pitch=0.05 * tug)
        else:
            sniff = math.sin(2 * math.pi * t * 18) * (0.5 + 0.5 * math.sin(2 * math.pi * t * 3))
            set_neck(p, pitch=0.02 * sniff, yaw=0.3 * math.sin(2 * math.pi * t), head_pitch=0.025 * sniff, head_yaw=0.12 * math.sin(2 * math.pi * t))
            p["breath"] = 1.0 + 0.02 * sniff
        if kind == "root":
            # niedźwiedź: rozgrzebywanie ziemi prawą łapą przednią
            L = p["legs"]["FR"]
            for c in (0.25, 0.65):
                w = win(t, c - 0.12, c) * (1 - win(t, c + 0.02, c + 0.16))
                L["tip"] = V(L["tip"]) + V((0, 0.16 * spec["withers"] * w - 0.08 * win(t, c, c + 0.14) * (1 - win(t, c + 0.16, c + 0.2)), 0.11 * spec["withers"] * math.sin(math.pi * win(t, c - 0.12, c))))
                L["theta"] = L["theta"] + math.radians(30) * w
            p["pel_off"] = V(p["pel_off"]) + V((-0.015, 0, 0))
        set_ears(p, l_extra=-0.4 * pulse(t, 0.33, 0.02), r_extra=-0.4 * pulse(t, 0.81, 0.02))
        set_tail(p, rig, pitch=A.get("tail_rest", 0.0), wave=A.get("tail_idle_wave", 0.15) * 1.5, phase=2 * math.pi * t * 2)
        p["breath"] = p.get("breath", 1.0) + 0.02 * math.sin(2 * math.pi * t * 3)
        poses.append(p)
    return dict(poses=poses, loop=True)


def clip_hit(rig, spec):
    A = spec["anim"]
    n = A.get("hit_frames", 12)
    poses = []
    w = spec["withers"]
    for f in range(n + 1):
        t = f / n
        k = math.sin(math.pi * min(t / 0.25, 1.0) * 0.5) * (1 - ease((t - 0.2) / 0.8)) if t > 0 else 0.0
        p = stand_pose(rig)
        p["pel_off"] = V((0.035 * w * k, -0.05 * w * k, -0.02 * w * k))
        p["pel_rot"] = [0.06 * k, -0.08 * k, 0.1 * k]
        set_spine(p, yaw=0.12 * k, roll=0.05 * k)
        set_neck(p, pitch=0.18 * k, yaw=-0.25 * k, head_pitch=0.1 * k, roll=0.15 * k)
        set_ears(p, back=0.7 * k)
        set_tail(p, rig, pitch=-0.4 * k, yaw=0.3 * k)
        p["rot"]["jaw"][0] -= 0.22 * k
        p["lip"] = [0.008 * w * k, 0.008 * w * k]
        poses.append(p)
    return dict(poses=poses, loop=False)


def death_pose(rig, spec):
    """Leżenie na prawym boku: tułów obrócony o ~88°, nogi bezwładnie oparte o grunt, głowa i ogon na ziemi."""
    w = spec["withers"]
    p = stand_pose(rig)
    roll = math.radians(86)
    p["pel_rot"] = [0.0, roll, 0.05]
    p["pel_off"] = V((0.0, 0.0, -0.4 * w))
    set_spine(p, flex=0.08, yaw=0.05)
    lr = rig.legrest
    for k in LEGS:
        L = p["legs"][k]
        info = lr[k]
        L["mode"] = "expl"
        L["toe_rel"] = 1.0
        L["toe_flex"] = math.radians(15)
        L["theta"] = info["theta"] + math.radians(18 if k[0] == "F" else 30)
    # bieg nóg: wzdłuż -up ciała (w bok, ku +X po obrocie) z lekkim zgięciem; górne nogi opadają na dolne
    b, P = rig.evaluate(p)
    for k in LEGS:
        L = p["legs"][k]
        root = rig.leg_bones[k][1 if k[0] == "F" else 0]
        H = rig.unrot(P, root).translation
        upper = k[1] == "L"
        reach = (lr[k]["L1"] + lr[k]["L2"] + lr[k]["Lfoot"]) * (0.78 if upper else 0.86)
        dy = (0.10 if k[0] == "F" else -0.08) * w + (0.06 * w if upper else -0.02 * w) * (1 if k[0] == "F" else -1)
        L["tip"] = V((H.x + reach, H.y + dy, 0.02 * w + (0.05 * w if upper else 0.0)))
    set_ears(p, back=0.6)
    settle_pelvis(rig, p, "torso", 0.003)

    def head_apply(q, x):
        set_neck(q, roll=0.0, yaw=0.0, pitch=0.0, head_yaw=0.0)
        add_rot(q, "neck_01", 0.0, 0.0, x * 0.5)
        add_rot(q, "neck_02", -0.1, 0.0, x * 0.5)
        add_rot(q, "head", -0.15, 0.0, x * 0.3)
    x = solve_angle(rig, p, head_apply, "head", 0.004, 0.0, 1.2)
    head_apply(p, x)

    def tail_apply(q, x):
        for i in range(rig.n_tail):
            add_rot(q, "tail_%02d" % (i + 1), 0.0, 0.0, x / rig.n_tail)
    if rig.n_tail:
        x = solve_angle(rig, p, tail_apply, "tail", 0.004, 0.0, 1.3)
        tail_apply(p, x)
    p["rot"]["jaw"][0] -= 0.12
    p["breath"] = 0.985
    # końcowe osiadanie: kończyny nad gruntem, tułów (z klatką ważoną na ramiona) na gruncie
    for _ in range(2):
        leg_floor(rig, p)
        settle_pelvis(rig, p, "body", 0.003)
    return p


def clip_death(rig, spec):
    A = spec["anim"]
    n = A.get("death_frames", 45)
    st = stand_pose(rig)
    dp = death_pose(rig, spec)
    w = spec["withers"]
    # zachwianie: nogi uginają się, głowa opada
    stg = deep_copy(st)
    stg["pel_off"] = V((0.03 * w, -0.03 * w, -0.12 * w))
    stg["pel_rot"] = [-0.08, 0.25, 0.06]
    for k in LEGS:
        stg["legs"][k]["tip"] = V(stg["legs"][k]["tip"]) + V((0.05 * w * (1 if k[1] == "R" else 0.4), 0.0, 0.0))
    set_neck(stg, pitch=-0.35, yaw=0.2, roll=0.25)
    set_ears(stg, back=0.6)
    set_tail(stg, rig, pitch=-0.5)
    stg["rot"]["jaw"][0] -= 0.2
    stg = ground_clamp(rig, stg)
    t_fall = A.get("death_fall", 0.62)
    keys = [(0.0, st, {}), (0.22, stg, {"FR": (0.1, 0.8), "HR": (0.2, 0.9), "FL": (0.3, 1.0), "HL": (0.4, 1.0)}),
            (t_fall, dp, {"FR": (0.0, 0.7), "HR": (0.05, 0.75), "FL": (0.15, 0.95), "HL": (0.2, 1.0)})]
    nf = int(n * t_fall)
    poses = transition(rig, keys[:3], nf, arcs=0.0)
    # odbicie i osiadanie po upadku, potem bezruch
    for f in range(nf + 1, n + 1):
        u = (f - nf) / max(n - nf, 1)
        p = deep_copy(dp)
        bounce = math.sin(math.pi * min(u / 0.35, 1.0)) * (1 - u) * 0.03 * w
        p["pel_off"] = V(p["pel_off"]) + V((0, 0, bounce))
        set_neck(p, pitch=0.12 * math.sin(math.pi * min(u / 0.45, 1.0)) * (1 - u))
        poses.append(p)
    return dict(poses=poses, loop=False, clamp=True)


def clip_attack(rig, spec):
    A = spec["anim"]
    kind = A["attack"]
    w = spec["withers"]
    n = A.get("attack_frames", 20)
    hit = A.get("hit_frac", 0.4)
    poses = []
    for f in range(n + 1):
        t = f / n
        p = stand_pose(rig)
        ant = win(t, 0.0, hit * 0.55)              # przygotowanie
        go = win(t, hit * 0.55, hit)               # wypad do kontaktu
        rec = win(t, hit + 0.05, 1.0)              # powrót
        strike = go * (1 - rec)
        prep = ant * (1 - go)
        if kind == "bite":
            p["pel_off"] = V((0, -0.06 * w * prep + 0.22 * w * strike, -0.06 * w * prep + 0.02 * w * strike))
            p["pel_rot"][0] = -0.06 * prep + 0.04 * strike
            for k in ("FL", "FR"):
                p["legs"][k]["tip"] = V(p["legs"][k]["tip"]) + V((0, 0.2 * w * win(t, hit * 0.5, hit) * (1 - win(t, hit + 0.15, 0.95)),
                                                                0.08 * w * math.sin(math.pi * win(t, hit * 0.5, hit)) + 0.06 * w * math.sin(math.pi * win(t, hit + 0.15, 0.95))))
            set_neck(p, pitch=-0.25 * prep + 0.1 * strike, head_pitch=-0.1 * prep + 0.05 * strike)
            jaw = -0.55 * win(t, hit * 0.3, hit * 0.85) * (1 - win(t, hit * 0.88, hit))
            p["rot"]["jaw"][0] += jaw
            p["lip"] = [0.012 * w * (ant * (1 - rec)), 0.012 * w * (ant * (1 - rec))]
            set_ears(p, back=0.5 * ant * (1 - rec))
            set_tail(p, rig, pitch=0.25 * strike)
        elif kind == "pounce":
            p["pel_off"] = V((0, -0.05 * w * prep + 0.25 * w * strike, -0.08 * w * prep + 0.1 * w * strike))
            p["pel_rot"][0] = 0.35 * strike - 0.05 * prep
            for k in ("FL", "FR"):
                L = p["legs"][k]
                up = math.sin(math.pi * win(t, hit * 0.45, hit + 0.25))
                L["tip"] = V(L["tip"]) + V((0, 0.32 * w * win(t, hit * 0.45, hit) * (1 - win(t, hit + 0.2, 0.9)), 0.3 * w * up * (1 - win(t, hit, hit + 0.25)) + 0.04 * w * up))
                L["theta"] = L["theta"] + math.radians(70) * up
                L["toe_rel"] = up
                L["toe_flex"] = math.radians(-30) * up
            set_neck(p, pitch=-0.2 * prep - 0.3 * strike, head_pitch=0.1 * strike)
            p["rot"]["jaw"][0] -= 0.4 * strike
            p["lip"] = [0.008 * w * strike, 0.008 * w * strike]
            set_ears(p, back=0.8 * ant * (1 - rec))
            set_tail(p, rig, pitch=0.4 * strike)
        elif kind == "swipe":
            p["pel_rot"][0] = 0.3 * win(t, 0.0, hit * 0.8) * (1 - win(t, hit + 0.05, 0.85)) - 0.05 * strike
            p["pel_off"] = V((0.02 * w * strike, -0.04 * w * prep + 0.18 * w * strike, -0.02 * w * prep))
            L = p["legs"]["FR"]
            raise_ = win(t, 0.05, hit * 0.75)
            down = win(t, hit * 0.75, hit)
            L["tip"] = V(L["tip"]) + V((-0.06 * w * down, 0.12 * w * raise_ + 0.25 * w * down * (1 - rec), 0.55 * w * raise_ * (1 - down) + 0.1 * w * (1 - down) * raise_))
            L["theta"] = L["theta"] + math.radians(75) * raise_ * (1 - down * 0.6)
            L["toe_rel"] = raise_
            Lb = p["legs"]["FL"]
            Lb["tip"] = V(Lb["tip"]) + V((0, 0.08 * w * raise_ * (1 - rec), 0.12 * w * math.sin(math.pi * raise_) * (1 - down)))
            set_neck(p, pitch=0.1 * prep - 0.2 * strike, yaw=-0.25 * strike, head_pitch=0.15 * prep)
            p["rot"]["jaw"][0] -= 0.6 * ant * (1 - rec)
            p["lip"] = [0.015 * w * ant * (1 - rec)] * 2
            set_ears(p, back=0.6 * ant * (1 - rec))
        elif kind == "antler":
            p["pel_off"] = V((0, -0.05 * w * prep + 0.2 * w * strike, -0.03 * w * prep))
            p["pel_rot"][0] = -0.05 * prep
            set_neck(p, pitch=-0.9 * win(t, 0.0, hit * 0.7) * (1 - rec) + 0.45 * strike * (1 - rec), head_pitch=-0.35 * ant * (1 - rec))
            for k in ("FL", "FR"):
                p["legs"][k]["tip"] = V(p["legs"][k]["tip"]) + V((0, 0.12 * w * strike, 0.07 * w * math.sin(math.pi * go)))
            set_ears(p, back=0.6 * ant * (1 - rec))
            set_tail(p, rig, pitch=0.5 * ant * (1 - rec))
        elif kind == "butt":
            rear = win(t, 0.0, hit * 0.6) * (1 - win(t, hit * 0.6, hit))
            p["pel_rot"][0] = 0.42 * rear - 0.08 * strike
            p["pel_off"] = V((0, -0.05 * w * rear + 0.2 * w * strike, 0.03 * w * rear))
            for k in ("FL", "FR"):
                L = p["legs"][k]
                L["tip"] = V(L["tip"]) + V((0, 0.12 * w * win(t, hit * 0.3, hit) * (1 - rec), 0.0))
                L["theta"] = L["theta"] - math.radians(60) * rear
            set_neck(p, pitch=0.3 * rear - 0.75 * strike, head_pitch=-0.4 * strike)
            set_ears(p, back=0.5 * ant * (1 - rec))
        p["breath"] = 1.0 + 0.04 * ant * (1 - rec)
        poses.append(p)
    return dict(poses=poses, loop=False, hit_time=round(hit * n / FPS, 4))


def clip_howl(rig, spec):
    n = 105
    poses = []
    for f in range(n + 1):
        t = f / n
        up = win(t, 0.05, 0.3) * (1 - win(t, 0.82, 1.0))
        p = stand_pose(rig)
        p["pel_off"] = V((0, -0.03 * up, -0.02 * up))
        p["pel_rot"][0] = 0.06 * up
        set_neck(p, pitch=0.95 * up + 0.04 * math.sin(2 * math.pi * t * 3) * up, head_pitch=0.35 * up)
        voc = win(t, 0.25, 0.35) * (1 - win(t, 0.72, 0.85))
        p["rot"]["jaw"][0] -= (0.22 + 0.04 * math.sin(2 * math.pi * t * 5)) * voc
        p["lip"] = [-0.003 * voc, -0.003 * voc]
        p["breath"] = 1.0 + 0.06 * (win(t, 0.05, 0.25) - voc * 0.8)
        set_ears(p, back=0.45 * up)
        set_tail(p, rig, pitch=-0.15 * up)
        poses.append(p)
    return dict(poses=poses, loop=False, events=dict(howl_start=round(0.27 * n / FPS, 3), howl_end=round(0.8 * n / FPS, 3)))


def clip_snarl(rig, spec, n=60):
    w = spec["withers"]
    poses = []
    for f in range(n + 1):
        t = (f % n) / n
        p = stand_pose(rig)
        tr = math.sin(2 * math.pi * t * 9) * 0.5 + math.sin(2 * math.pi * t * 13) * 0.5
        p["pel_off"] = V((0, -0.035 * w, -0.06 * w))
        p["pel_rot"][0] = -0.07
        for k in ("FL", "FR"):
            p["legs"][k]["tip"] = V(p["legs"][k]["tip"]) + V((0.0, 0.03 * w, 0.0))
        set_spine(p, flex=0.06)
        set_neck(p, pitch=-0.42 + 0.02 * tr, head_pitch=0.18, yaw=0.05 * math.sin(2 * math.pi * t))
        p["rot"]["jaw"][0] -= 0.16 + 0.03 * tr
        lift = 0.016 * w * (1.0 + 0.12 * tr)
        p["lip"] = [lift, lift]
        set_ears(p, back=0.75)
        set_tail(p, rig, pitch=-0.25, wave=0.03, phase=2 * math.pi * t * 9)
        p["breath"] = 1.0 + 0.03 * tr
        poses.append(p)
    return dict(poses=poses, loop=True)


def clip_eat(rig, spec, n=96):
    base = graze_base(rig, spec, 0.03)
    poses = []
    for f in range(n + 1):
        t = (f % n) / n
        p = deep_copy(base)
        tear = pulse(t, 0.3, 0.05) + pulse(t, 0.75, 0.05)
        chew = 0.5 + 0.5 * math.sin(2 * math.pi * t * 6)
        p["rot"]["jaw"][0] -= 0.3 * chew * (1 - tear)
        set_neck(p, pitch=0.25 * tear, yaw=0.18 * (pulse(t, 0.3, 0.05) - pulse(t, 0.75, 0.05)), roll=0.25 * tear)
        p["pel_off"] = V(p["pel_off"]) + V((0, -0.05 * spec["withers"] * tear, 0))
        p["lip"] = [0.006 * spec["withers"] * chew] * 2
        set_ears(p, back=0.25)
        set_tail(p, rig, wave=0.1, phase=2 * math.pi * t * 2)
        poses.append(p)
    return dict(poses=poses, loop=True)


def clip_rear_up(rig, spec):
    """Niedźwiedź: staje na tylnych łapach, ryczy z otwartym pyskiem, opada na cztery łapy."""
    w = spec["withers"]
    n = 96
    st = stand_pose(rig)
    up = deep_copy(st)
    # tylne łapy pod środkiem ciężkości, tułów pionowo
    for k in ("HL", "HR"):
        up["legs"][k]["tip"] = V(up["legs"][k]["tip"]) + V((0.04 * (1 if k[1] == "R" else -1), 0.18 * w, 0))
    hp = rig.head_rest("pelvis")
    up["pel_rot"][0] = math.radians(68)
    up["pel_off"] = V((0, -0.05 * w, 0.0))
    for k in ("FL", "FR"):
        L = up["legs"][k]
        sh = rig.head_rest(rig.leg_bones[k][1])
        L["toe_rel"] = 1.0
        L["toe_flex"] = math.radians(25)
    set_spine(up, pitch=-0.05)
    set_neck(up, pitch=-0.75, head_pitch=-0.2)
    # wysokość: biodra tak, by tylne łapy sięgały ziemi
    def apply(q, x):
        q["pel_off"] = V((0, -0.05 * w, x))
    x = solve_angle(rig, up, apply, "all", 0.0, -0.6 * w, 0.6 * w)
    # łapy przednie wiszą przed piersią: cele z bieżącej pozy barków
    b, P = rig.evaluate(up)
    for k in ("FL", "FR"):
        L = up["legs"][k]
        sh = rig.unrot(P, rig.leg_bones[k][1]).translation
        L["tip"] = V((sh.x * 1.1, sh.y + 0.32 * w, sh.z - 0.45 * w))
        L["theta"] = math.radians(40)
    up = ground_clamp(rig, up)
    poses = []
    for f in range(n + 1):
        t = f / n
        a = win(t, 0.0, 0.3) * (1 - win(t, 0.78, 1.0))
        p = deep_lerp(st, up, a)
        for k in ("FL", "FR"):
            d = (V(up["legs"][k]["tip"]) - V(st["legs"][k]["tip"])).length
            p["legs"][k]["tip"] = V(p["legs"][k]["tip"]) + V((0, 0, 0.1 * w * math.sin(math.pi * a) * (1 - a)))
        roar = win(t, 0.34, 0.42) * (1 - win(t, 0.66, 0.74))
        p["rot"]["jaw"][0] -= 0.62 * roar + 0.03 * math.sin(2 * math.pi * t * 7) * roar
        p["lip"] = [0.02 * w * roar] * 2
        set_neck(p, pitch=0.35 * roar, yaw=0.12 * math.sin(2 * math.pi * t * 2.5) * roar, head_pitch=0.25 * roar)
        sway = math.sin(2 * math.pi * t * 2) * a
        p["pel_rot"][2] += 0.06 * sway
        set_ears(p, back=0.6 * roar)
        p["breath"] = 1.0 + 0.07 * (win(t, 0.2, 0.34) - roar * 0.8)
        poses.append(p)
    return dict(poses=poses, loop=False, events=dict(roar_start=round(0.36 * n / FPS, 3), roar_end=round(0.72 * n / FPS, 3), upright=round(0.3 * n / FPS, 3)))


def CLIP_LIST(spec):
    A = spec["anim"]
    L = [("Idle", clip_idle), ("Alert", clip_alert), ("Walk", clip_gait("walk")), ("Run", clip_gait("run")),
         ("Graze", clip_graze), ("Lie_Down", clip_lie), ("Rest", clip_rest), ("Stand_Up", clip_stand_up),
         ("Attack", clip_attack), ("Hit", clip_hit), ("Death", clip_death)]
    for g in A["gaits"]:
        if g not in ("walk", "run"):
            L.append((g.capitalize(), clip_gait(g)))
    for ex in A.get("extras", ()):
        L.append({"Howl": ("Howl", clip_howl), "Snarl": ("Snarl", clip_snarl), "Eat": ("Eat", clip_eat), "Rear_Up": ("Rear_Up", clip_rear_up)}[ex])
    # klipy pośrednie, przejściowe, reakcyjne i sytuacyjne (wl_anim2, 22.12)
    import wl_anim2
    only = spec.get("_only")
    L += [c for c in wl_anim2.extra_clips(spec) if not only or c[0] in only]
    return L


def preview(arm, o, spec, clips, out_dir):
    import wl_preview as PV
    PV.setup_lookdev((900, 650))
    sid = spec["id"]
    w, l = spec["withers"], spec["length"]
    tracks = {t.name: t for t in arm.animation_data.nla_tracks}
    for t in tracks.values():
        t.mute = True
    arm.animation_data.action = None
    for pb in arm.pose.bones:
        pb.matrix_basis.identity()
    bpy.context.scene.frame_set(0)
    PV.views(os.path.join(out_dir, sid), w, l)
    for name, m in clips.items():
        tr = tracks.get(name)
        if tr is None:
            continue
        act = tr.strips[0].action
        for t in tracks.values():
            t.mute = True
        arm.animation_data.action = act
        if hasattr(arm.animation_data, "action_slot"):
            arm.animation_data.action_slot = act.slots[0]
        nf = int(round(m["length"] * FPS))
        picks = [0, nf // 3, (2 * nf) // 3, nf] if not m["loop"] else [0, nf // 4, nf // 2, (3 * nf) // 4]
        for i, f in enumerate(picks):
            bpy.context.scene.frame_set(f)
            PV.shot(os.path.join(out_dir, "%s_clip_%s_%d.png" % (sid, name, i)), (0, 0, w * 0.5), max(w, l) * 2.4, 90 if i % 2 == 0 else 60, 6, ortho=max(w, l) * 1.6 if i % 2 == 0 else None)
        arm.animation_data.action = None
    for t in tracks.values():
        t.mute = False
