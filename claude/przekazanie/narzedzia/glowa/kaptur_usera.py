import re
p = 'wezoludz_glowa.py'; s = open(p).read()
a = s.index('# kaptur, połowa:'); b = s.index('def _smooth(')
s = s[:a] + s[b:]
a = s.index('def rib(y, z, v):')
s = s[:a].rstrip() + '\n'
fit = '''def _fit_hood(M, first, hood, margin):
    """Chowa wierzchołki od `first` pod kaptur użytkownika (kaptur się nie zmienia): od dołu pod jego dach,
    z tyłu do wnętrza jego ścianki."""
    for i in range(first, len(M.v)):
        p = M.v[i].copy()
        if p.z > 1.85:
            hit = hood.ray_cast(Vector((p.x, p.y, 1.75)), Vector((0, 0, 1)))[0]
            if hit is not None and p.z > hit.z - margin:
                p.z = hit.z - margin
        if p.x < -0.10:
            o = Vector((0, FY, p.z))
            d = Vector((p.x, p.y - FY, 0))
            r = d.length
            d.normalize()
            at, last = o, None
            for _ in range(4):
                hit = hood.ray_cast(at, d)[0]
                if hit is None:
                    break
                last = (hit - o).length
                at = hit + d * 0.002
            if last is not None and r > last - margin:
                p = o + d * (last - margin)
        M.v[i] = p


# kark pod kapturem: (wysokość, x z tyłu, x z przodu, pół szerokości)
NAPE = [(0.78, -0.36, 0.20, 0.33), (0.95, -0.43, 0.09, 0.40), (1.15, -0.48, 0.08, 0.47), (1.40, -0.51, 0.06, 0.50),
        (1.62, -0.50, 0.05, 0.47), (1.80, -0.42, 0.00, 0.36)]


def _nape(M):
    """Łączy tył czaszki z szyją i kapturem (szyja źródła kończy się nisko pod zawiasem żuchwy)."""
    rings = []
    for z, back, front, half in NAPE:
        c, rx = (back + front) / 2, (front - back) / 2
        rings.append([M.add((c + rx * math.cos(a), FY + half * math.sin(a), z), {"Head": 1.0})
                      for a in (math.tau * i / 14 for i in range(14))])
    for a, b in zip(rings, rings[1:]):
        M.strip(a, b)


def build_head(skin_slot_material, mouth_material, hood):
    """Zwraca (głowa, tarcze, ślepia): osobne obiekty w układzie źródła. Materiały: 0 skóra (zastępcza), 1 paszcza.
    `hood`: drzewo BVH kaptura użytkownika, pod który dopasowany jest czubek i tył czaszki."""
'''
s = re.sub(r'def build_head\(skin_slot_material, mouth_material\):\n    """.*?"""\n', lambda m: fit, s, flags=re.S)
s = s.replace('    _sculpt_skull(head, len(head.v))\n    skull_tree', '    _sculpt_skull(head, len(head.v))\n    _fit_hood(head, 0, hood, 0.045)\n    skull_tree')
s = s.replace('Vector((0.00, FY + sg * 0.47, 1.83)), Vector((0.24, 0.13, 0.25))', 'Vector((0.00, FY + sg * 0.46, 1.80)), Vector((0.22, 0.09, 0.23))')
s = s.replace('    eyes = _eyes(head, skull_tree)\n', '    _nape(head)\n    eyes = _eyes(head, skull_tree)\n')
s = s.replace('    _plates(plates, skull_tree)\n', '    _plates(plates, skull_tree)\n    _fit_hood(plates, 0, hood, 0.012)\n')
s = s.replace('"""Głowa i kaptur wężoluda (wg rysunku użytkownika): gadzia czaszka', '"""Głowa wężoluda (wg rysunku użytkownika): gadzia czaszka').replace('wypukłe tarcze i szeroki kaptur kobry z żebrami', 'wypukłe tarcze; kaptur zostaje z pliku użytkownika').replace('zamiast części HEAD i HOOD pliku użytkownika', 'zamiast części HEAD pliku użytkownika')
open(p, 'w').write(s)

p = 'generate_wezoludz.py'; s = open(p).read()
a = s.index('    if part == HOOD:\n        return _shade_hood'); b = s.index('def _shade_hood(P, kant):')
e = s.index('\ndef ', b + 10)
old = open('/home/bartevsz/echoes-archiwum-2026-12-25/wezoludz_glowa/przed/generate_wezoludz.py').read()
oa = old.index('    if part == HOOD:'); ob = old.index('        return _blend(outer, _blend(membrane, skin, rim), inside)\n', oa)
branch = old[oa:ob] + '        return _blend(outer, _blend(membrane, skin, rim), inside)\n'
end_line = s[a:].index('\n', s[a:].index('return _shade_hood')) + 1
s = s[:a] + branch + s[a + end_line:]
b = s.index('def _shade_hood(P, kant):'); e = s.index('\ndef ', b + 10)
s = s[:b].rstrip() + '\n\n' + s[e:]
s = s.replace('''    for k in (HEAD, HOOD):
        bpy.data.objects.remove(parts.pop(k))
    parts[HEAD], parts[PLATE], eyes = wezoludz_glowa.build_head(dummy, mouth)
    parts[HOOD] = wezoludz_glowa.build_hood(dummy)
    for k in (HEAD, PLATE, HOOD):''', '''    bpy.data.objects.remove(parts.pop(HEAD))
    hood = parts[HOOD].data
    hood_tree = BVHTree.FromPolygons([v.co.copy() for v in hood.vertices], [list(p.vertices) for p in hood.polygons])
    parts[HEAD], parts[PLATE], eyes = wezoludz_glowa.build_head(dummy, mouth, hood_tree)
    for k in (HEAD, PLATE):''').replace('dopiero potem łeb i kaptur z wezoludz_glowa', 'dopiero potem łeb z wezoludz_glowa (kaptur zostaje źródłowy)')
if 'import BVHTree' not in s:
    s = s.replace('import wezoludz_glowa  # noqa', 'from mathutils.bvhtree import BVHTree  # noqa: E402\nimport wezoludz_glowa  # noqa')
open(p, 'w').write(s)
