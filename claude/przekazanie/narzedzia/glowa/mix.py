p = '/home/bartevsz/echoes-of-astoria/assets/blender/wezoludz_glowa.py'; s = open(p).read()
def rep(a, b):
    global s
    assert s.count(a) == 1, a
    s = s.replace(a, b)
rep('import math\n', 'import math\nimport os\n')
rep('def _smooth(t, a, b):', '''# udział głowy użytkownika w miksie (0 = sama nowa czaszka, 1 = jego sylwetka i proporcje); wybór tymczasowy 50/50
MIX = float(os.environ.get("WEZ_MIX", "0.5"))
_PROFILE = None  # (wysokości nowej, wysokości jego, stosunek przodu, stosunek szerokości); ustawia build_head


def warp(p):
    """Gładkie przekształcenie przestrzeni: punkt nowej głowy -> miks z sylwetką i proporcjami głowy użytkownika.
    Ta sama funkcja przesuwa siatkę, kości szczęki i języka oraz znaczniki, więc wszystko pozostaje spójne."""
    if _PROFILE is None:
        return Vector(p)
    zn, zo, rx, ry = _PROFILE
    x, y, z = p
    anchors_new, anchors_old = (0.0, 0.87, 1.47, TOP, 3.0), (0.0, 0.87, 1.385, 2.06, 2.76)
    kx = 1.0 - MIX * (1.0 - float(np.interp(z, zn, rx))) * _smooth(x, -0.15, 0.35)
    ky = 1.0 - MIX * (1.0 - float(np.interp(z, zn, ry)))
    return Vector((x * kx, FY + (y - FY) * ky, z + MIX * (float(np.interp(z, anchors_new, anchors_old)) - z)))


def _measure(new, old):
    """Porównuje obrys obu głów w poziomych przekrojach (przód i szerokość) i zapamiętuje gładkie stosunki."""
    global _PROFILE

    def far(tree, origin, d):
        o, at, best = Vector(origin), Vector(origin), None
        for _ in range(6):
            hit = tree.ray_cast(at, d)[0]
            if hit is None:
                break
            best = (hit - o).length
            at = hit + d * 0.002
        return best

    def extent(tree, z, side):
        hits = []
        for dz in (-0.05, 0.0, 0.05):
            for a in ((0.0, 0.2, 0.4) if side else (-0.1, 0.0, 0.1)):
                h = far(tree, (a, FY, z + dz), Vector((0, 1, 0))) if side else far(tree, (0.0, FY + a, z + dz), Vector((1, 0, 0)))
                if h is not None:
                    hits.append(h)
        return max(hits) if hits else None

    zn = np.linspace(0.92, 2.18, 22)
    zo = np.interp(zn, (0.87, 1.47, TOP), (0.87, 1.385, 2.06))
    out = []
    for side in (False, True):
        r = []
        for a, b in zip(zn, zo):
            n, o = extent(new, a, side), extent(old, b, side)
            r.append(min(1.12, max(0.62, o / n)) if n and o else (r[-1] if r else 1.0))
        k = np.exp(-0.5 * (np.arange(-4, 5) / 2.0) ** 2)
        out.append(np.convolve(np.pad(r, 4, "edge"), k / k.sum(), "valid"))
    _PROFILE = (zn, zo, out[0], out[1])
    print("MIKS %.2f: przód %s, szerokość %s" % (MIX, np.round(out[0][::3], 2).tolist(), np.round(out[1][::3], 2).tolist()))


def _smooth(t, a, b):''')
# rzeźba i tarcze: z rosnącym udziałem jego głowy płaskorzeźba łagodnieje
rep('        push += 0.125 * brow\n        lift += 0.045 * brow\n', '        push += 0.125 * (1 - 0.35 * MIX) * brow\n        lift += 0.045 * (1 - 0.35 * MIX) * brow\n')
rep('    def plate(at, aim, r, high, turn=0.0):\n', '    def plate(at, aim, r, high, turn=0.0):\n        high *= 1.0 - 0.35 * MIX\n')
rep('Vector((0.22, 0.09, 0.23))', 'Vector((0.22, 0.09, 0.23)) * (1.0 - 0.3 * MIX)')
rep('''        me.attributes.new("kant", "FLOAT", "POINT").data.foreach_set("value", np.asarray(self.k, np.float32))\n''',
    '''        me.attributes.new("kant", "FLOAT", "POINT").data.foreach_set("value", np.asarray(self.k, np.float32))
        # położenie przed miksem: z niego liczy się malowanie, więc łuska i linia ust jadą razem z siatką
        src = np.array([v[:] for v in (self.src or self.v)], np.float32)
        me.attributes.new("p0", "FLOAT_VECTOR", "POINT").data.foreach_set("vector", src.ravel())\n''')
rep('def build_head(skin_slot_material, mouth_material, hood):', 'def build_head(skin_slot_material, mouth_material, hood, old):')
rep('pod który dopasowany jest czubek i tył czaszki."""\n', 'pod który dopasowany jest czubek i tył czaszki.\n    `old`: drzewo BVH głowy użytkownika, z której obrysu bierze się miks."""\n    global _PROFILE\n    _PROFILE = None\n')
rep('    _fit_hood(head, 0, hood, 0.012, True)\n    skull_tree', '    skull_tree')
rep('''    _nape(head)
    eyes = _eyes(head, skull_tree)
    _mouth(head)
    plates = Mesh()
    _plates(plates, skull_tree)
    _fit_hood(plates, 0, hood, 0.008)
''', '''    _measure(head.tree(), old)
    eyes = _eyes(head, skull_tree)
    _mouth(head)
    plates = Mesh()
    _plates(plates, skull_tree)
    for M in (head, plates):
        M.src = [v.copy() for v in M.v]
        M.v = [warp(v) for v in M.v]
    for v in eyes.data.vertices:
        v.co = warp(v.co)
    _fit_hood(head, 0, hood, 0.012, True)
    _fit_hood(plates, 0, hood, 0.008)
    first = len(head.v)
    _nape(head)  # kark zostaje przy szyi i kapturze
    head.src += head.v[first:]
''')
rep('hit.z - p.z < 0.16', 'hit.z - p.z < 0.08')
open(p, 'w').write(s)
