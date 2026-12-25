"""Bryła "z jednego kawałka gliny" (claude/kierunek-artystyczny-postaci.md): klocki generatora służą tylko
jako forma wyjściowa i etykiety (materiał, barwa, wagi). Widoczna siatka powstaje od nowa: suma objętości
(voxel remesh) z zaokrąglonymi stykami, wygładzenie, fałdy modelowane w powierzchni, decymacja do budżetu
i przeniesienie wag, materiałów i UV. Dłonie są ulepione osobno (palce nie zlewają się w rękawicę bez palców)
i wchodzą w mankiet rękawa.
"""
import math

import bmesh
import bpy
import numpy as np
from mathutils import Vector, noise
from mathutils.bvhtree import BVHTree
from mathutils.geometry import barycentric_transform

import generate_enemy_archetypes as g

THICK = 0.015        # grubość tkanin (poły, płaszcz, kaptur, rondo)
FILLET = 0.010       # promień zaokrąglenia styków brył
HEAD_TRIS = 3400     # trójkątów na głowę z nakryciem


# --- forma wyjściowa --------------------------------------------------------------------------------

LEG_BONES = ("DEF-thigh.", "DEF-shin.", "DEF-foot.", "DEF-toe.")


def _source(meshes: list):
    """Trójkąty ze wszystkich siatek: (verts, weights, parts, tris, etykiety (materiał, barwa), twarde, uv)."""
    verts, weights, parts, tris, labels, hard, uvs = [], [], [], [], [], [], []
    for m in meshes:
        base = len(verts)
        verts += [p.copy() for p in m.verts]
        weights += m.weights
        parts += m.parts
        for (idx, colour, mat, uv), h in zip(m.faces, m.hard):
            if mat == "M_Fringe":
                continue
            for k in range(1, len(idx) - 1):
                tris.append((base + idx[0], base + idx[k], base + idx[k + 1]))
                labels.append((mat, tuple(colour)))
                hard.append(h)
                uvs.append((uv[0], uv[k], uv[k + 1]))
    return verts, weights, parts, tris, labels, hard, uvs


def _groups(verts, weights, parts, tris, hard) -> dict:
    """Numery trójkątów według brył lepionych osobno: "body" (tułów, ręce, głowa, kaptur), "drape" (poły,
    płaszcz), "legL"/"legR" (nogi z butami; nie sklejają się ze sobą), "hand", "hard" (płyty zbroi)."""
    out = {k: [] for k in ("body", "drape", "legL", "legR", "hand", "hard")}
    number = {t: i for i, t in enumerate(tris)}
    for comp in _components(len(verts), tris):
        soft = []
        for t in comp:
            (out["hard"] if hard[number[t]] else soft).append(number[t])
        if not soft:
            continue
        ids = {i for t in comp for i in t}
        side = {"L": 0.0, "R": 0.0}
        total = 0.0
        for i in ids:
            for bone, w in weights[i].items():
                total += w
                if bone.startswith(LEG_BONES):
                    side[bone[-1]] += w
        both = min(side.values()) > 0.02 * total
        top = max(verts[i].z for i in ids)
        if parts[comp[0][0]] == g.HAND:
            key = "hand"
        elif both:
            key = "drape"
        elif top < 1.06 and max(side.values()) > 0.6 * total:
            key = "legL" if side["L"] > side["R"] else "legR"
        else:
            key = "body"
        out[key] += soft
    return out


def _components(n: int, tris: list) -> list:
    root = list(range(n))

    def find(a):
        while root[a] != a:
            root[a] = root[root[a]]
            a = root[a]
        return a

    for a, b, c in tris:
        ra = find(a)
        root[find(b)] = ra
        root[find(c)] = ra
    out = {}
    for t in tris:
        out.setdefault(find(t[0]), []).append(t)
    return list(out.values())


def _solid(verts: list, parts: list, tris: list):
    """Każdy kawałek staje się zamkniętą objętością: otwory kończyn są zaślepiane, tkaniny dostają grubość."""
    out_v = [tuple(v) for v in verts]
    out_t = []
    for comp in _components(len(verts), tris):
        edges = {}
        for t in comp:
            for a, b in ((t[0], t[1]), (t[1], t[2]), (t[2], t[0])):
                key = (min(a, b), max(a, b))
                edges[key] = None if key in edges else (a, b)
        border = [e for e in edges.values() if e is not None]
        if not border:
            out_t += comp
            continue
        loops, nxt = [], dict(border)
        while nxt:
            a, b = nxt.popitem()
            loop = [a, b]
            while loop[-1] in nxt:
                loop.append(nxt.pop(loop[-1]))
            loops.append(loop)
        part = parts[comp[0][0]]
        closed = all(lp[0] == lp[-1] for lp in loops)
        small = closed and part not in (g.HEADGEAR, g.DRAPE, g.CAPE)
        if small:
            for lp in loops:
                pts = [verts[i] for i in lp[:-1]]
                c = sum(pts, Vector()) / len(pts)
                if max((p - c).length for p in pts) > 0.135:
                    small = False
        if small:
            out_t += comp
            for lp in loops:
                pts = [verts[i] for i in lp[:-1]]
                tip = len(out_v)
                out_v.append(tuple(sum(pts, Vector()) / len(pts)))
                out_t += [(b, a, tip) for a, b in zip(lp, lp[1:])]
            continue
        normal = {}
        for t in comp:
            n = (verts[t[1]] - verts[t[0]]).cross(verts[t[2]] - verts[t[0]])
            for i in t:
                normal[i] = normal.get(i, Vector()) + n
        front, back = {}, {}
        for i, n in normal.items():
            n = n.normalized() * (THICK * 0.5)
            front[i] = len(out_v)
            out_v.append(tuple(verts[i] + n))
            back[i] = len(out_v)
            out_v.append(tuple(verts[i] - n))
        for t in comp:
            out_t.append(tuple(front[i] for i in t))
            out_t.append(tuple(back[i] for i in reversed(t)))
        for a, b in border:
            out_t.append((front[b], front[a], back[a]))
            out_t.append((front[b], back[a], back[b]))
    return out_v, out_t


# --- operacje na siatce -----------------------------------------------------------------------------

def _object(verts, tris, name="clay"):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in verts], [], [tuple(int(i) for i in t) for t in tris])
    me.update()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def _evaluate(ob):
    """Siatka po modyfikatorach jako (V: ndarray, T: ndarray); obiekt jest usuwany."""
    dg = bpy.context.evaluated_depsgraph_get()
    me = bpy.data.meshes.new_from_object(ob.evaluated_get(dg))
    me.calc_loop_triangles()
    v = np.empty(len(me.vertices) * 3)
    me.vertices.foreach_get("co", v)
    t = np.empty(len(me.loop_triangles) * 3, dtype=np.int32)
    me.loop_triangles.foreach_get("vertices", t)
    old = ob.data
    bpy.data.objects.remove(ob)
    bpy.data.meshes.remove(old)
    bpy.data.meshes.remove(me)
    return v.reshape(-1, 3), t.reshape(-1, 3)


def _drop_cavities(v, t):
    """Usuwa wewnętrzne pęcherze (ściany do środka) i drobne odpryski."""
    comps = _components(len(v), t.tolist())
    keep = []
    for comp in comps:
        a = np.array(comp)
        vol = np.einsum("ij,ij->i", v[a[:, 0]], np.cross(v[a[:, 1]], v[a[:, 2]])).sum()
        if vol > 0.0 and len(a) > 80:
            keep.append(a)
    t = np.concatenate(keep)
    used = np.unique(t)
    remap = np.full(len(v), -1)
    remap[used] = np.arange(len(used))
    return v[used], remap[t]


def _remesh(v, t, voxel):
    ob = _object(v, t)
    mod = ob.modifiers.new("r", "REMESH")
    mod.mode = "VOXEL"
    mod.voxel_size = voxel
    mod.adaptivity = 0.0
    return _drop_cavities(*_evaluate(ob))


def _normals(v, t):
    fn = np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]])
    n = np.zeros_like(v)
    for k in range(3):
        np.add.at(n, t[:, k], fn)
    return n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)


def _smooth(v, t, steps, factor):
    """Wygładzanie Taubina (bez kurczenia palców i nosa); factor: tablica na wierzchołek."""
    e = np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]])
    deg = np.bincount(e[:, 0], minlength=len(v)).astype(float)[:, None]
    for _ in range(steps):
        for lam in (0.55, -0.57):
            s = np.zeros_like(v)
            np.add.at(s, e[:, 0], v[e[:, 1]])
            v = v + (s / np.maximum(deg, 1.0) - v) * (lam * factor[:, None])
    return v


def _decimate(v, t, target, keep=None):
    """Collapse do `target` trójkątów; keep: maska wierzchołków, których zwijanie nie rusza."""
    ob = _object(v, t)
    mod = ob.modifiers.new("d", "DECIMATE")
    mod.ratio = min(1.0, target / len(t))
    if keep is not None and keep.any():
        group = ob.vertex_groups.new(name="keep")
        group.add([int(i) for i in np.nonzero(keep)[0]], 1.0, "REPLACE")
        mod.vertex_group = "keep"
        mod.invert_vertex_group = True
    return _evaluate(ob)


def _face_of(look, v):
    """Maska: głowa (twarz, czaszka, nakrycie przy niej), która ma zostać gęstsza od reszty."""
    out = np.zeros(len(v), dtype=bool)
    for i in np.nonzero((v[:, 2] > 1.555) & (np.hypot(v[:, 0], v[:, 1]) < 0.17))[0]:
        out[i] = look.at(Vector(v[i]))[2] in (g.HEAD, g.HEADGEAR)
    return out


def _folds(v, t, parts, seed: float, belt: float = 1.025):
    """Fałdy i wcięcia modelowane w powierzchni (nie dokładane kształty)."""
    n = _normals(v, t)
    d = np.zeros(len(v))
    for i, p in enumerate(v):
        part = parts[i]
        if part in (g.HEAD, g.HAND, g.HEADGEAR):
            continue
        x, y, z = p
        q = Vector((x, y, z))
        k = noise.noise(q * 14.0 + Vector((seed, 0, 0)))
        lump = 0.0028 * noise.noise(q * 24.0 + Vector((0, seed, 0))) + 0.0016 * noise.noise(q * 55.0)
        a = math.atan2(x, -y)
        if abs(x) > 0.21 and z > 1.30:                                # rękawy: zgięcie łokcia i mankiet
            env = math.exp(-((abs(x) - 0.46) / 0.085) ** 2) + 0.6 * math.exp(-((abs(x) - 0.25) / 0.05) ** 2)
            lump += 0.0050 * env * math.sin(abs(x) * 170.0 + k * 4.0 + (z - 1.44) * 40.0)
        elif z < belt - 0.035 and part in (g.DRAPE, g.CAPE, g.BODY) and z > 0.56 and math.hypot(x, y) > 0.12:
            fall = min(1.0, (belt - z) / 0.20)                        # pionowe fałdy poły i płaszcza
            amp = 0.0095 if part == g.CAPE else 0.0062
            lump += amp * fall * math.sin(a * 13.0 + k * 3.5 + z * 7.0)
        elif z < 0.66:                                                # spodnie: nad butem i pod kolanem
            env = math.exp(-((z - 0.52) / 0.07) ** 2) + math.exp(-((z - 0.20) / 0.09) ** 2)
            lump += 0.0042 * env * math.sin(z * 190.0 + k * 5.0 + x * 40.0)
        elif z < 1.45:                                                # tułów: marszczenie przy pasie
            lump += 0.0038 * math.exp(-((z - belt - 0.09) / 0.07) ** 2) * math.sin(a * 17.0 + k * 4.0)
            lump += 0.0030 * math.exp(-((z - 1.30) / 0.10) ** 2) * math.sin((abs(x) * 0.8 + z) * 95.0 + k * 4.0)
        if abs(x) < 0.24:                                             # pas wcina się w tunikę
            lump -= 0.0065 * math.exp(-((abs(z - belt) - 0.047) / 0.012) ** 2)
        d[i] = lump
    return v + n * d[:, None]


# --- przenoszenie etykiet ---------------------------------------------------------------------------

class _Lookup:
    def __init__(self, verts, weights, parts, tris, labels):
        self.verts, self.weights, self.parts, self.tris, self.labels = verts, weights, parts, tris, labels
        self.tree = BVHTree.FromPolygons(verts, tris)

    def at(self, p):
        loc, _n, i, _d = self.tree.find_nearest(p)
        t = self.tris[i]
        a, b, c = (self.verts[k] for k in t)
        bary = barycentric_transform(loc, a, b, c, Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, 1)))
        bary = [max(0.0, min(1.0, x)) for x in bary]
        total = sum(bary) or 1.0
        w = {}
        for k, x in zip(t, bary):
            for bone, val in self.weights[k].items():
                w[bone] = w.get(bone, 0.0) + val * x / total
        main = t[max(range(3), key=lambda j: bary[j])]
        return i, w, self.parts[main]


def _uvs(points: list, mat: str) -> list:
    """UV w metrach: walec wokół osi ręki, nogi, głowy albo tułowia (szew z tyłu)."""
    c = sum(points, Vector()) / len(points)
    n = (points[1] - points[0]).cross(points[2] - points[0])
    if abs(c.x) > 0.215 and c.z > 1.30 and abs(c.z - 1.44) < 0.14:
        axis = lambda p: (math.atan2(p.z - 1.44, p.y - 0.055), 0.055, abs(p.x))
    elif c.z < 0.60:
        s = 1.0 if c.x >= 0 else -1.0
        centre = g.leg_center(int(s), c.z)
        axis = lambda p: (math.atan2(p.x - centre.x, -(p.y - centre.y)), 0.07, p.z)
    elif c.z > 1.54:
        axis = lambda p: (math.atan2(p.x, -(p.y - 0.01)), 0.105, p.z)
    else:
        axis = lambda p: (math.atan2(p.x, -(p.y - 0.01)), 0.17, p.z)
    values = [axis(p) for p in points]
    flat = sum((abs(n.x), abs(n.y), abs(n.z)))
    if abs(n.z) > 0.75 * flat or (c.z > 1.30 and abs(c.x) > 0.215 and abs(n.x) > 0.75 * flat):
        return g.box_uv(points)
    ref = values[0][0]
    out = []
    for a, r, v in values:
        a = ref + math.atan2(math.sin(a - ref), math.cos(a - ref))
        out.append((a * r, v))
    return out


def _emit(out, src, look, v, t, smooth_weights=True, forced=None):
    """Dopisuje ulepioną siatkę (v, t) do g.Mesh `out` z etykietami z formy wyjściowej."""
    n = _normals(v, t)
    weights, parts = [], []
    for i, p in enumerate(v):
        q = Vector(p) + Vector(n[i]) * 0.004
        _i, w, part = look.at(q)
        weights.append(w)
        parts.append(part)
    e = np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]])
    neigh = [[] for _ in range(len(v))]
    for a, b in e:
        neigh[a].append(int(b))
    if smooth_weights:
        for _ in range(3):
            new = list(weights)
            for i in range(len(v)):
                if parts[i] in (g.HEAD, g.HEADGEAR, g.HAND) or not neigh[i]:
                    continue
                acc = {k: x * 0.5 for k, x in weights[i].items()}
                f = 0.5 / len(neigh[i])
                for j in neigh[i]:
                    for k, x in weights[j].items():
                        acc[k] = acc.get(k, 0.0) + x * f
                new[i] = acc
            weights = new
    labels = []
    for tri in t:
        a, b, c = (Vector(v[k]) for k in tri)
        nrm = (b - a).cross(c - a).normalized()
        mid = (a + b + c) / 3.0
        i, _w, _p = look.at(mid + nrm * 0.004)
        if src[i][0] == g.METAL:
            d = look.tree.find_nearest(mid)[3]
            if d > 0.006:
                i = look.at(mid)[0] if look.tree.find_nearest(mid)[3] < 0.006 else look.at(mid - nrm * 0.012)[0]
        labels.append(src[i])
    # Równe granice materiałów: trójkąt otoczony innym materiałem przejmuje go.
    by_edge = {}
    for fi, tri in enumerate(t):
        for k in range(3):
            a, b = int(tri[k]), int(tri[(k + 1) % 3])
            by_edge.setdefault((min(a, b), max(a, b)), []).append(fi)
    adj = [[] for _ in range(len(t))]
    for pair in by_edge.values():
        if len(pair) == 2:
            adj[pair[0]].append(pair[1])
            adj[pair[1]].append(pair[0])
    for _ in range(3):
        new = list(labels)
        for fi in range(len(t)):
            mats = [labels[j][0] for j in adj[fi]]
            for m in set(mats):
                if m != labels[fi][0] and mats.count(m) >= 2:
                    new[fi] = next(labels[j] for j in adj[fi] if labels[j][0] == m)
        labels = new
    # Granice materiałów jako gładkie linie (bez zębów trójkątów).
    line = {}
    for (a, b), pair in by_edge.items():
        if len(pair) == 2 and labels[pair[0]][0] != labels[pair[1]][0]:
            line.setdefault(a, []).append(b)
            line.setdefault(b, []).append(a)
    for _ in range(5):
        moved = {a: 0.4 * v[a] + 0.3 * (v[nb[0]] + v[nb[1]]) for a, nb in line.items() if len(nb) == 2}
        for a, p in moved.items():
            v[a] = p
    # Barwa miękko w obrębie materiału.
    acc = {}
    for fi, tri in enumerate(t):
        mat, col = labels[fi]
        for k in tri:
            s = acc.setdefault((int(k), mat), [0.0, 0.0, 0.0, 0])
            for ch in range(3):
                s[ch] += col[ch]
            s[3] += 1
    base = len(out.verts)
    for i, p in enumerate(v):
        out.verts.append(Vector(p))
        out.weights.append(weights[i])
        out.parts.append(forced if forced is not None and p[2] < 0.99 else parts[i])
    for fi, tri in enumerate(t):
        mat = labels[fi][0]
        colour = [tuple(acc[(int(k), mat)][ch] / acc[(int(k), mat)][3] for ch in range(3)) for k in tri]
        out.faces.append(([base + int(k) for k in tri], colour, mat, _uvs([Vector(v[k]) for k in tri], mat)))
        out.hard.append(False)


def _subset(verts, tris, ids):
    """Zamknięta forma z wybranych trójkątów: (V, T) jako tablice."""
    hv, ht = _solid(verts[0], verts[1], [tris[i] for i in ids])
    used = sorted({i for tri in ht for i in tri})
    remap = {old: k for k, old in enumerate(used)}
    return np.array([hv[i] for i in used]), np.array([[remap[i] for i in tri] for tri in ht])


def _area(v, t):
    return np.linalg.norm(np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]]), axis=1).sum() * 0.5


def sculpt(parts, names: list, budget: int = 14500) -> "g.Mesh":
    """Siatka (g.Mesh) z części `names` (kluczy parts.meshes): bryły z gliny i ostre płyty zbroi."""
    verts, weights, pid, tris, labels, hard, uvs = _source([parts.meshes[n] for n in names])
    groups = _groups(verts, weights, pid, tris, hard)
    out = g.Mesh(parts.seed)
    out.face = parts.meshes["Body"].face
    geo = (verts, pid)

    def look_of(ids):
        return _Lookup(verts, weights, pid, [tris[i] for i in ids], None), [labels[i] for i in ids]

    masses = {}
    # Tułów z rękami i kapturem: domknięcie morfologiczne daje miękkie przejścia; głowa dołącza po nim.
    soft = [i for i in groups["body"] if pid[tris[i][0]] != g.HEAD]
    head = [i for i in groups["body"] if pid[tris[i][0]] == g.HEAD]
    v, t = _remesh(*_subset(geo, tris, soft), 0.008)
    v = v + _normals(v, t) * FILLET
    v, t = _remesh(v, t, 0.008)
    v = v - _normals(v, t) * FILLET
    hv, ht = _subset(geo, tris, head)
    v, t = _remesh(np.concatenate([v, hv]), np.concatenate([t, ht + len(v)]), 0.0052)
    masses["body"] = (v, t)
    for key in ("drape", "legL", "legR"):
        if groups[key]:
            masses[key] = _remesh(*_subset(geo, tris, groups[key]), 0.0056)

    # Budżet: płyty i dłonie mają stałe liczby, reszta dzieli się wg powierzchni (poły oszczędniej).
    rest = budget - len(groups["hard"]) - 2400
    weight = {k: _area(*m) * (0.6 if k == "drape" else 1.0) for k, m in masses.items()}
    for key, (v, t) in masses.items():
        look, own = look_of(groups[key])
        vpart = [look.at(Vector(p))[2] for p in v]
        factor = np.array([0.22 if p == g.HEAD else (0.45 if p == g.HEADGEAR else 1.0) for p in vpart])
        v = _smooth(v, t, 7, factor)
        v = _folds(v, t, vpart, float(parts.seed))
        if key.startswith("leg"):  # szczelina między nogami poniżej kroku
            s = 1.0 if key == "legL" else -1.0
            inner = v[:, 2] < 0.90
            v[inner, 0] = s * np.maximum(v[inner, 0] * s, 0.006)
        target = max(600, int(rest * weight[key] / sum(weight.values())))
        if key == "body":
            # Najpierw równo do gęstości, jaką ma mieć głowa, potem reszta przy chronionej głowie.
            head_mask = _face_of(look, v)
            share = head_mask[t].all(axis=1).mean()
            v, t = _decimate(v, t, max(target, HEAD_TRIS / max(share, 0.01)))
            head_mask = _face_of(look, v)
            kept = int(head_mask[t].all(axis=1).sum())
            v, t = _decimate(v, t, max(target, kept + target * 0.45), head_mask)
        else:
            v, t = _decimate(v, t, target)
        _emit(out, own, look, v, t, forced=g.LEG_PART if key.startswith("leg") else None)

    hlook, hand_labels = look_of(groups["hand"])
    for s in (1.0, -1.0):
        own = [i for i in groups["hand"] if verts[tris[i][0]].x * s > 0.0]
        hv, ht = _remesh(*_subset(geo, tris, own), 0.0034)
        hv = _smooth(hv, ht, 3, np.full(len(hv), 0.8))
        hv, ht = _decimate(hv, ht, 1200)
        _emit(out, hand_labels, hlook, hv, ht, smooth_weights=False)

    # Płyty zbroi i metal: oryginalne, fazowane kształty z ostrą granicą.
    index = {}
    for i in groups["hard"]:
        for k in tris[i]:
            if k not in index:
                index[k] = len(out.verts)
                out.verts.append(verts[k].copy())
                out.weights.append(weights[k])
                out.parts.append(pid[k])
        out.faces.append(([index[k] for k in tris[i]], labels[i][1], labels[i][0], list(uvs[i])))
        out.hard.append(True)
    return out
