# Generator kuszy (low poly, dark fantasy): stalowe łuczysko, łoże z ciemnego drewna z okuciami z czernionego
# żelaza, orzech z brązu, dźwignia spustowa, strzemię, skórzana owijka pod lewą dłoń, bełt z grotem czworościennym.
# Uruchomienie: blender -b --python assets/blender/generate_crossbow.py [-- --preview <katalog>] [--out <plik.glb>]
#
# Buduje WYŁĄCZNIE assets/models/crossbow.glb. Helpery brył, materiały, cieniowanie i eksport pochodzą
# z generate_weapons_v2.py; tekstury są wczytywane z assets/textures/weapons/ (bez ponownego generowania),
# więc sztylet, miecze, topór i ich tekstury zostają nietknięte.
#
# Konwencja osi (Blender Z-up, eksport Y-up), zgodna z pozostałymi broniami:
#   (0,0,0) = GripRight: chwyt prawej dłoni na łożu, tuż za dźwignią spustu (środek przekroju łoża),
#   łoże wzdłuż +Z (glTF +Y): łuczysko z przodu (+Z), kolba z tyłu (-Z),
#   górna powierzchnia łoża z rowkiem na bełt w +Y (glTF -Z, jak krawędź tnąca mieczy),
#   łuczysko rozpięte wzdłuż X (jak jelec).
# Węzły w .glb (pod CrossbowRoot):
#   markery GripRight, GripLeft, BoltNock, Muzzle, ButtPlate;
#   siatki Bolt (jedna siatka, origin w połowie bełtu, grot w lokalnym +Z), StringDrawn, StringRest
#   (kod przełącza ich widoczność; w pliku wszystkie trzy są widoczne);
#   CrossbowBody (reszta kuszy), Nut (origin na osi orzecha, oś obrotu X), TriggerLever (origin na sworzniu).
import math
import os
import sys

import bpy
import bmesh
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import generate_weapons_v2 as wv2  # noqa: E402  (helpery brył, materiały PBR, cieniowanie, eksport, lookdev)

pbr = wv2.pbr
loft, tube, blob, plate_yz, marker, ngon_ring = wv2.loft, wv2.tube, wv2.blob, wv2.plate_yz, wv2.marker, wv2.ngon_ring

OUT_PATH = os.path.join(wv2.MODELS_DIR, "crossbow.glb")

# ================================================================ parametry
# Z briefu koordynatora (22.12): długość całkowita 0,75-0,85 m (kolba z=-0,30, przód łoża ok. z=+0,47),
# rozpiętość łuczyska 0,62-0,72 m, bełt 0,34-0,38 m, GripLeft z=+0,20..+0,25 lekko pod łożem.
# TODO(blocker: B25): pozostałe wartości są własne i czekają na potwierdzenie: wysokość pokładu, położenie
# orzecha (długość naciągu ok. 0,22 m), średnica cięciwy, kształt i ugięcie łuczyska, wielkość strzemienia,
# długość dźwigni, przesunięcie GripLeft w -Y. Przód łoża jest na z=+0,455 (a nie +0,47), żeby strzemię
# zmieściło się w długości całkowitej <= 0,85 m.
Z_BUTT = -0.300            # koniec kolby (zewnętrzna ściana okucia)
Z_NOSE = 0.455             # przód łoża = przód rowka (Muzzle)
Y_DECK = 0.022             # górna powierzchnia łoża (pokład) od kolby do nosa
STOCK_CH = 0.004           # fazka górnych krawędzi łoża
STOCK_CHB = 0.008          # fazka dolnych krawędzi (pod dłoń)
GROOVE_HW = 0.0045         # połowa szerokości rowka na bełt
GROOVE_D = 0.0025          # głębokość rowka
BOLT_R = 0.0055            # promień brzechwca (11 mm)
BOLT_LEN = 0.360
Y_BOLT = Y_DECK + math.sqrt(BOLT_R ** 2 - GROOVE_HW ** 2)  # oś bełtu: bełt leży na krawędziach rowka
NUT_Z, NUT_Y, NUT_R = 0.140, 0.0155, 0.0195                # orzech (oś X, śr. 39 mm), garb 0,6-0,8 cm nad pokładem
NUT_HW, NUT_SLOT = 0.0155, 0.006                          # połowa szerokości orzecha, połowa szczeliny na bełt
STRING_R = 0.0024                                         # cięciwa ok. 4,8 mm
STRING_DRAWN_Z = NUT_Z - 0.0059                           # cięciwa zaczepiona za palcami orzecha
BOLT_NOCK_Z = STRING_DRAWN_Z + STRING_R                   # tył bełtu dotyka cięciwy
BOLT_TIP_Z = BOLT_NOCK_Z + BOLT_LEN
PROD_Z, PROD_Y = 0.405, 0.0035      # środek łuczyska (oś grubości / połowa szerokości), pod pokładem
PROD_HALF = 0.336                   # pół rozpiętości łuczyska
PROD_FLAT = 0.024                   # prosta część w łożu
PROD_SWEEP = 0.052                  # ugięcie końców ku strzelcowi (łuczysko napięte)
PROD_STATIONS = (0.020, 0.115, 0.205, 0.280, PROD_HALF)
LOOP_X = 0.326                      # pętle cięciwy na końcach łuczyska
LEVER_PIVOT = (0.0, -0.019, 0.110)
GRIP_LEFT = (0.0, -0.0325, 0.245)   # pod skórzaną owijką przedniej części łoża
IRON_FACTOR = 0.38                  # czernione żelazo okuć = tekstury dark steel x baseColorFactor

# Profil łoża: (z, góra, spód, połowa szerokości, głębokość rowka). Rowek zaczyna się za orzechem.
STOCK = [
    (-0.2955, 0.0140, -0.0580, 0.0200, 0.0),
    (-0.1000, 0.0215, -0.0360, 0.0185, 0.0),
    (-0.0250, 0.0220, -0.0225, 0.0170, 0.0),   # nadgarstek łoża: środek przekroju w y=0 (GripRight)
    (0.0550, 0.0220, -0.0235, 0.0175, 0.0),
    (0.0900, 0.0220, -0.0300, 0.0215, 0.0),    # zamek: szersze łoże pod orzech i dźwignię
    (0.1220, 0.0220, -0.0300, 0.0215, GROOVE_D),
    (0.1900, 0.0220, -0.0300, 0.0215, GROOVE_D),
    (0.2080, 0.0220, -0.0270, 0.0200, GROOVE_D),
    (0.3350, 0.0220, -0.0270, 0.0200, GROOVE_D),
    (0.3650, 0.0220, -0.0380, 0.0235, GROOVE_D),  # głowica łoża z gniazdem łuczyska
    (Z_NOSE, 0.0220, -0.0380, 0.0235, GROOVE_D),
]

ROUND = wv2.ROUND_ANGLE_DEG   # 61°: części obłe (drewno, owijki, okucia, rurki)
SHARP = wv2.SHARP_ANGLE_DEG   # 30°: płaskie stalowe płyty, łuczysko, grot
CORD = 80.0                   # cienkie sznury (5 boków): gładkie, denka ostre
LOOP = 95.0                   # zamknięte pętle sznura: całe gładkie

TEX_SETS = {"steel": "weapon_forged_steel", "edge": "weapon_edge_steel", "dark": "weapon_dark_steel",
            "bronze": "weapon_tarnished_bronze", "wood": "weapon_dark_wood", "leather": "weapon_worn_leather",
            "black": "weapon_black_wrap"}
METALLIC_SETS = ("steel", "edge", "dark", "bronze")


# ================================================================ tekstury i materiały (te same zestawy co v2)
def load_texture_sets(d=wv2.WEAPON_TEX_DIR):
    """Ścieżki istniejących tekstur v2; nic nie jest generowane ani nadpisywane."""
    ts = {}
    for key, prefix in TEX_SETS.items():
        kinds = ("albedo", "roughness", "normal") + (("metallic",) if key in METALLIC_SETS else ())
        paths = {k: os.path.join(d, f"{prefix}_{k}.png") for k in kinds}
        missing = [p for p in paths.values() if not os.path.isfile(p)]
        if missing:
            raise FileNotFoundError(f"Brak tekstur broni v2 (najpierw generate_weapons_v2.py): {missing}")
        ts[key] = paths
    return ts


def crossbow_materials(ts):
    m = wv2.materials(ts)
    m["dark"].name = "DarkSteel"   # w v2 „AxeSteel” (nieużywany w kuszy, zostaje tylko w pamięci Blendera)
    # Czernione żelazo okuć: zestaw weapon_dark_steel (metallic 1, ta sama szorstkość i normalne) z albedo
    # przyciemnionym mnożnikiem. Węzeł Mix (Multiply) eksportuje się jako glTF baseColorFactor.
    iron = wv2.make_mat("BlackenedIron", ts["dark"], 1.0)
    nt = iron.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    link = bsdf.inputs["Base Color"].links[0]
    tex_out = link.from_socket
    nt.links.remove(link)
    mix = nt.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    mix.blend_type = "MULTIPLY"
    mix.inputs["Factor"].default_value = 1.0
    a_in = next(i for i in mix.inputs if i.name == "A" and i.type == "RGBA")
    b_in = next(i for i in mix.inputs if i.name == "B" and i.type == "RGBA")
    nt.links.new(tex_out, a_in)
    b_in.default_value = (IRON_FACTOR, IRON_FACTOR, IRON_FACTOR, 1.0)
    nt.links.new(next(o for o in mix.outputs if o.type == "RGBA"), bsdf.inputs["Base Color"])
    m["iron"] = iron
    return m


# ================================================================ pomocnicze bryły
def finalize_uv(name, bm, mat, parent, face_uvs, box_scale=3.5):
    """Jak pbr._finalize_mesh_object, ale z UV podanymi per ściana ({BMVert: (u, v)}); reszta: rzut pudełkowy."""
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    uvl = bm.loops.layers.uv.verify()
    mapped = dict(face_uvs)
    for f in bm.faces:
        uv = mapped.get(f)
        n = f.normal
        ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
        for loop in f.loops:
            if uv is not None:
                loop[uvl].uv = uv[loop.vert]
                continue
            co = loop.vert.co
            if ax >= ay and ax >= az:
                loop[uvl].uv = (co.y * box_scale, co.z * box_scale)
            elif ay >= ax and ay >= az:
                loop[uvl].uv = (co.x * box_scale, co.z * box_scale)
            else:
                loop[uvl].uv = (co.x * box_scale, co.y * box_scale)
    mesh = bpy.data.meshes.new(name + "_mesh")
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(mat)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.parent = parent
    return obj


def sweep(name, centers, profiles, mat, parent, up=(0.0, 1.0, 0.0), uv_scale=3.5, wrap_tiles=None, wrap_len=None):
    """Bryła z przekrojów profiles[i] = [(s, u), ...] wzdłuż łamanej centers. Ramka: T styczna, U = up
    (ortogonalizowany), S = U x T. UV: v wzdłuż bryły (szlif stali / słoje wzdłuż), u po obwodzie.
    wrap_tiles/wrap_len: UV owijki (całkowita liczba kafli po obwodzie, długość kafla wzdłuż)."""
    bm = bmesh.new()
    pts = [Vector(c) for c in centers]
    n = len(profiles[0])
    rings = []
    for i, p in enumerate(pts):
        t = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]).normalized()
        u = Vector(up)
        u = (u - t * u.dot(t)).normalized()
        s = u.cross(t).normalized()
        rings.append([bm.verts.new(p + s * a + u * b) for (a, b) in profiles[i]])
    arc = [0.0]
    for i in range(1, len(pts)):
        arc.append(arc[-1] + (pts[i] - pts[i - 1]).length)
    mid = [Vector(q) for q in profiles[len(profiles) // 2]]
    per = [0.0]
    for k in range(1, n + 1):
        per.append(per[-1] + (mid[k % n] - mid[k - 1]).length)
    if wrap_tiles:
        us = [k / n * wrap_tiles for k in range(n + 1)]
        vs = [a / wrap_len for a in arc]
    else:
        us = [q * uv_scale for q in per]
        vs = [a * uv_scale for a in arc]
    face_uvs = []
    for i in range(len(rings) - 1):
        for k in range(n):
            j = (k + 1) % n
            f = bm.faces.new((rings[i][k], rings[i][j], rings[i + 1][j], rings[i + 1][k]))
            face_uvs.append((f, {rings[i][k]: (us[k], vs[i]), rings[i][j]: (us[k + 1], vs[i]),
                                 rings[i + 1][j]: (us[k + 1], vs[i + 1]), rings[i + 1][k]: (us[k], vs[i + 1])}))
    bm.faces.new(tuple(reversed(rings[0])))
    bm.faces.new(tuple(rings[-1]))
    return finalize_uv(name, bm, mat, parent, face_uvs)


def cord(name, pts, radius, mat, parent, sides=5, closed=False, lay=0.035, strands=3):
    """Sznur (cięciwa, pętle): rurka z UV cylindrycznymi. Skośne pasy tekstury owijki (v2 _wrap) układają się
    w skręt: `strands` kafli po obwodzie, kafel `lay` m wzdłuż (odstęp pasów = lay/7)."""
    bm = bmesh.new()
    P = [Vector(p) for p in pts]
    m = len(P)
    T = []
    for i in range(m):
        if closed:
            a, b = P[(i - 1) % m], P[(i + 1) % m]
        else:
            a, b = P[max(i - 1, 0)], P[min(i + 1, m - 1)]
        T.append((b - a).normalized())
    ref = Vector((1, 0, 0)) if abs(T[0].x) < 0.9 else Vector((0, 1, 0))
    nrm = T[0].cross(ref).normalized()
    rings = []
    for p, t in zip(P, T):
        nrm = (nrm - t * nrm.dot(t)).normalized()
        bi = t.cross(nrm).normalized()
        rings.append([bm.verts.new(p + nrm * math.cos(k * math.tau / sides) * radius
                                   + bi * math.sin(k * math.tau / sides) * radius) for k in range(sides)])
    pairs = [(i, i + 1) for i in range(m - 1)] + ([(m - 1, 0)] if closed else [])
    arc = [0.0]
    for i0, i1 in pairs:
        arc.append(arc[-1] + (P[i1] - P[i0]).length)
    face_uvs = []
    for idx, (i0, i1) in enumerate(pairs):
        v0, v1 = arc[idx] / lay, arc[idx + 1] / lay
        for k in range(sides):
            j = (k + 1) % sides
            u0, u1 = k / sides * strands, (k + 1) / sides * strands
            f = bm.faces.new((rings[i0][k], rings[i0][j], rings[i1][j], rings[i1][k]))
            face_uvs.append((f, {rings[i0][k]: (u0, v0), rings[i0][j]: (u1, v0),
                                 rings[i1][j]: (u1, v1), rings[i1][k]: (u0, v1)}))
    if not closed:
        bm.faces.new(tuple(reversed(rings[0])))
        bm.faces.new(tuple(rings[-1]))
    return finalize_uv(name, bm, mat, parent, face_uvs)


def extrude_x(name, prof_zy, x0, x1, center_zy, mat, parent):
    """Bryła z profilu (dz, dy) w płaszczyźnie YZ wyciągniętego wzdłuż X (orzech)."""
    cz, cy = center_zy
    bm = bmesh.new()
    a = [bm.verts.new((x0, cy + y, cz + z)) for (z, y) in prof_zy]
    b = [bm.verts.new((x1, cy + y, cz + z)) for (z, y) in prof_zy]
    n = len(prof_zy)
    for k in range(n):
        j = (k + 1) % n
        bm.faces.new((a[k], a[j], b[j], b[k]))
    bm.faces.new(tuple(reversed(a)))
    bm.faces.new(tuple(b))
    return pbr._finalize_mesh_object(name, bm, mat, parent, 6.0)


def stock_ring(top, bot, hw, gd, grow=0.0):
    """Przekrój łoża (12 pkt): sfazowany prostokąt z rowkiem na bełt w pokładzie; grow = odsunięcie na zewnątrz."""
    ch, chb, gw = STOCK_CH + 0.586 * grow, STOCK_CHB + 0.586 * grow, GROOVE_HW
    top, bot, hw = top + grow, bot - grow, hw + grow
    return [(hw - chb, bot), (hw, bot + chb), (hw, top - ch), (hw - ch, top),
            (gw, top), (gw * 0.45, top - gd), (-gw * 0.45, top - gd), (-gw, top),
            (-hw + ch, top), (-hw, top - ch), (-hw, bot + chb), (-hw + chb, bot)]


def u_ring(top_cut, bot, hw, t, inset=0.0015):
    """Przekrój w kształcie U (boki i spód łoża): owijka i obejmy zostawiają pokład z rowkiem odkryty."""
    def side(g):
        h, b, c = hw + g, bot - g, STOCK_CHB + 0.586 * g
        return [(-h, top_cut), (-h, b + c), (-h + c, b), (h - c, b), (h, b + c), (h, top_cut)]
    return side(t) + list(reversed(side(-inset)))


def stock_dims(z):
    for (z0, t0, b0, h0, _), (z1, t1, b1, h1, _) in zip(STOCK, STOCK[1:]):
        if z0 <= z <= z1 + 1e-9:
            a = (z - z0) / (z1 - z0)
            return t0 + (t1 - t0) * a, b0 + (b1 - b0) * a, h0 + (h1 - h0) * a
    raise ValueError(z)


def prod_curve(x):
    a = max(0.0, (abs(x) - PROD_FLAT) / (PROD_HALF - PROD_FLAT))
    return Vector((x, PROD_Y, PROD_Z - PROD_SWEEP * a * a))


def prod_center(x):
    """Środek łuczyska na siatce (łamana między stacjami), żeby pętle i cięciwa trafiały w bryłę."""
    xs = [-s for s in reversed(PROD_STATIONS)] + list(PROD_STATIONS)
    x = max(min(x, xs[-1]), xs[0])
    for x0, x1 in zip(xs, xs[1:]):
        if x0 <= x <= x1:
            a = (x - x0) / (x1 - x0)
            return prod_curve(x0).lerp(prod_curve(x1), a)
    return prod_curve(x)


def prod_dims(ax):
    """(szerokość w Y, grubość wzdłuż strzału) płaskiego łuczyska, zwężającego się ku końcom."""
    a = min(max((ax - PROD_FLAT) / (PROD_HALF - PROD_FLAT), 0.0), 1.0)
    return 0.028 + (0.0120 - 0.028) * a, 0.0125 + (0.0068 - 0.0125) * a


def bar_profile(w, t, c=0.0018):
    hw, ht = w / 2, t / 2
    c = min(c, ht * 0.6)
    return [(ht, hw - c), (ht - c, hw), (-ht + c, hw), (-ht, hw - c),
            (-ht, -hw + c), (-ht + c, -hw), (ht - c, -hw), (ht, -hw + c)]


def prod_frame(x):
    """Punkt na łuczysku, styczna (rosnące x), góra (+Y) i kierunek brzuśca (ku strzelcowi, -Z)."""
    c = prod_center(x)
    t = (prod_center(x + 1e-4) - prod_center(x - 1e-4)).normalized()
    up = Vector((0.0, 1.0, 0.0))
    belly = up.cross(t).normalized()
    return c, t, up, belly


def string_anchor(s):
    """Miejsce, w którym cięciwa wychodzi z pętli na końcu łuczyska (strona brzuśca)."""
    c, _, _, belly = prod_frame(s * LOOP_X)
    _, t = prod_dims(LOOP_X)
    return c + belly * (t / 2 + STRING_R * 0.9)


# ================================================================ budowa
PARTS = {k: [] for k in ("CrossbowBody", "Nut", "TriggerLever", "Bolt", "StringDrawn", "StringRest")}


def shade(obj, angle_deg):
    me = obj.data
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    me.set_sharp_from_angle(angle=math.radians(angle_deg))
    return obj


def add(group, obj, angle_deg):
    PARTS[group].append(shade(obj, angle_deg))
    return obj


def build_crossbow(ts):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    for v in PARTS.values():
        v.clear()
    m = crossbow_materials(ts)
    root = bpy.data.objects.new("CrossbowRoot", None)
    bpy.context.collection.objects.link(root)
    body = "CrossbowBody"

    # --- łoże z ciemnego drewna (słoje wzdłuż Z), rowek na bełt od orzecha do nosa
    add(body, loft("Stock", [(z, stock_ring(t, b, h, g)) for z, t, b, h, g in STOCK], m["wood"], root), ROUND)

    # --- okucia z czernionego żelaza: płyta kolby, obejmy, blachy zamka, sworznie
    t0, b0, h0 = STOCK[0][1:4]
    add(body, loft("ButtPlateIron", [(-0.2950, stock_ring(t0, b0, h0, 0.0, 0.0010)),
                                     (Z_BUTT, stock_ring(t0, b0, h0, 0.0, 0.0010))], m["iron"], root), SHARP)
    for z0, z1 in ((-0.082, -0.072), (0.368, 0.378), (0.444, Z_NOSE + 0.0005)):
        secs = []
        for z in (z0, z1):
            t, b, h = stock_dims(min(z, Z_NOSE))
            secs.append((z, u_ring(t - STOCK_CH + 0.0005, b, h, 0.0016)))
        add(body, loft(f"IronBand_{z0:.3f}", secs, m["iron"], root), ROUND)
    lock_plate = [(0.0165, 0.098), (0.0165, 0.182), (-0.0060, 0.188), (-0.0215, 0.178), (-0.0215, 0.102), (-0.0060, 0.092)]
    for s in (-1, 1):
        p = plate_yz(f"LockPlate_{s}", lock_plate, [False] * len(lock_plate), 0.0008, 0.0, m["iron"], root, (0.0, 0.14))
        p.data.transform(Matrix.Translation((s * (0.0215 + 0.0008), 0.0, 0.0)))
        add(body, p, SHARP)
        add(body, blob(f"LeverPin_{s}", (s * 0.0235, LEVER_PIVOT[1], LEVER_PIVOT[2]), 0.0034, m["bronze"], root,
                       6, 2, (0.5, 1.0, 1.0)), ROUND)
        add(body, blob(f"StirrupPin_{s}", (s * 0.0356, -0.0133, 0.436), 0.0034, m["iron"], root, 6, 2, (0.5, 1.0, 1.0)), ROUND)

    # --- skórzana owijka pod lewą dłoń (boki i spód przedniej części łoża)
    secs = []
    for z, th in ((0.200, 0.0022), (0.248, 0.0031), (0.296, 0.0022)):
        t, b, h = stock_dims(z)
        secs.append((z, u_ring(t - STOCK_CH + 0.0005, b, h, th)))
    add(body, loft("LeatherWrap", secs, m["leather"], root), ROUND)

    # --- stalowe łuczysko: płaskie, lekko wygięte ku strzelcowi, zwężające się ku końcom (szlif wzdłuż)
    xs = [-s for s in reversed(PROD_STATIONS)] + list(PROD_STATIONS)
    add(body, sweep("Prod", [prod_curve(x) for x in xs], [bar_profile(*prod_dims(abs(x))) for x in xs],
                    m["steel"], root), SHARP)
    # wiązanie łuczyska do łoża: woskowany sznur nawinięty na nasady ramion
    for s in (-1, 1):
        st = [(0.0255, 0.0021), (0.0335, 0.0029), (0.0420, 0.0021)]   # (|x|, grubość nawoju)
        st = st if s > 0 else st[::-1]
        profs = [bar_profile(prod_dims(ax)[0] + 2 * g, prod_dims(ax)[1] + 2 * g, 0.0035) for ax, g in st]
        add(body, sweep(f"ProdBinding_{s}", [prod_center(s * ax) for ax, _ in st], profs, m["black"], root,
                        wrap_tiles=2, wrap_len=0.028), ROUND)
    # pętle cięciwy na końcach łuczyska (wspólne dla obu stanów cięciwy)
    for s in (-1, 1):
        c, _, up, belly = prod_frame(s * LOOP_X)
        w, t = prod_dims(LOOP_X)
        pts = []
        for k in range(6):
            a = k / 6 * math.tau
            ca, sa = math.cos(a), math.sin(a)
            pts.append(c + belly * math.copysign(abs(ca) ** 0.6, ca) * (t / 2 + STRING_R * 0.9)
                       + up * math.copysign(abs(sa) ** 0.6, sa) * (w / 2 + STRING_R * 0.9))
        add(body, cord(f"StringLoop_{s}", pts, STRING_R, m["black"], root, sides=4, closed=True), LOOP)

    # --- strzemię z przodu (żelazny pałąk w kształcie D, lekko opuszczony pod linię bełtu)
    ec, ea, eb = 0.503, 0.050, 0.0325                                  # łuk podestu: środek z, pół-szer., głębokość
    half = [(-0.0290, 0.433), (-0.0380, 0.462)]
    half += [(-ea * math.cos(math.radians(a)), ec + eb * math.sin(math.radians(a))) for a in (0, 30, 60)]
    loop2d = half + [(0.0, ec + eb)] + [(-x, z) for x, z in reversed(half)]
    st = [(x, -0.012 - max(0.0, z - 0.430) * 0.21, z) for x, z in loop2d]
    radii = [0.0048 if z > 0.50 else 0.0042 for x, z in loop2d]   # płaskownik, szerszy podest na stopę
    add(body, tube("Stirrup", st, radii, m["iron"], root, sides=5, flat=1.3), CORD)

    # --- orzech z brązu: dwie połówki z palcami (szczelina na bełt między nimi) i rdzeń pod szczeliną
    R = NUT_R
    nut_prof = [(R, 0.0), (R * math.cos(math.radians(40)), R * math.sin(math.radians(40))),
                (0.0090, 0.0180), (0.0048, 0.0222), (0.0010, 0.0220),      # palec (przód -> czubek)
                (-0.0034, 0.0098), (-0.0066, 0.0066),                         # zaczep cięciwy
                (R * math.cos(math.radians(132)), R * math.sin(math.radians(132)))]
    nut_prof += [(R * math.cos(math.radians(a)), R * math.sin(math.radians(a))) for a in (175, 215, 255, 295, 330)]
    for s in (-1, 1):
        x0, x1 = sorted((s * NUT_SLOT, s * NUT_HW))
        add("Nut", extrude_x(f"NutHalf_{s}", nut_prof, x0, x1, (NUT_Z, NUT_Y), m["bronze"], root), ROUND)
    a0 = math.degrees(math.asin((Y_BOLT - BOLT_R - 0.0002 - NUT_Y) / R))
    core = [(R * math.cos(math.radians(a)), R * math.sin(math.radians(a)))
            for a in [180 - a0 + (360 + 2 * a0 - 180) * k / 6 for k in range(7)]]
    add("Nut", extrude_x("NutCore", core, -NUT_SLOT - 0.0003, NUT_SLOT + 0.0003, (NUT_Z, NUT_Y), m["bronze"], root), ROUND)

    # --- dźwignia spustowa pod łożem (oś na sworzniu, koniec tuż przed chwytem prawej dłoni)
    lever = [(0.0, -0.006, 0.128), LEVER_PIVOT, (0.0, -0.0335, 0.092), (0.0, -0.0395, 0.066),
             (0.0, -0.0450, 0.040), (0.0, -0.0505, 0.018), (0.0, -0.0555, 0.005)]
    add("TriggerLever", tube("LeverBar", lever, [0.0045, 0.0052, 0.0054, 0.0053, 0.0052, 0.0050, 0.0048],
                             m["iron"], root, sides=6, flat=0.5), ROUND)
    add("TriggerLever", blob("LeverKnob", (0.0, -0.0568, 0.0020), 0.0050, m["iron"], root, 6, 3, (0.6, 1.0, 1.0)), ROUND)

    # --- bełt (jedna siatka): drewniany brzechwiec, tulejka i grot czworościenny, dwie skórzane lotki
    z0, z1 = BOLT_NOCK_Z, BOLT_TIP_Z

    def r6(r):
        return ngon_ring(r, r, 6, math.pi / 6, 0.0, Y_BOLT)

    add("Bolt", loft("BoltShaft", [(z0, r6(0.0044)), (z0 + 0.0025, r6(0.0049)), (z0 + 0.120, r6(0.0054)),
                                   (z1 - 0.110, r6(0.0055)), (z1 - 0.052, r6(0.0051))], m["wood"], root), ROUND)
    add("Bolt", loft("BoltSocket", [(z1 - 0.060, r6(0.0058)), (z1 - 0.036, r6(0.0066))], m["iron"], root), ROUND)

    def sq(a):
        return [(a, Y_BOLT), (0.0, Y_BOLT + a), (-a, Y_BOLT), (0.0, Y_BOLT - a)]

    add("Bolt", loft("BoltHead", [(z1 - 0.037, sq(0.0055)), (z1 - 0.028, sq(0.0094)), (z1, sq(0.0003))],
                     m["edge"], root), SHARP)
    vane = [(0.0042, z0 + 0.026), (0.0165, z0 + 0.031), (0.0170, z0 + 0.050), (0.0145, z0 + 0.073),
            (0.0095, z0 + 0.091), (0.0044, z0 + 0.105)]
    for s in (-1, 1):
        v = plate_yz(f"BoltVane_{s}", vane, [False] * len(vane), 0.0006, 0.0, m["leather"], root, (0.01, z0 + 0.06))
        v.data.transform(Matrix.Rotation(-s * math.pi / 2, 4, "Z"))   # płaszczyzna YZ -> XZ (lotki poziome)
        v.data.transform(Matrix.Translation((0.0, Y_BOLT, 0.0)))
        for uvd in v.data.uv_layers[0].data:
            uvd.uv = uvd.uv * 0.35   # jeden pas skóry na lotkę zamiast kilku szwów
        add("Bolt", v, SHARP)

    # --- cięciwa z ciemnego, woskowanego sznura: naciągnięta do orzecha i zwolniona przy łuczysku
    aL, aR = string_anchor(-1), string_anchor(1)
    add("StringDrawn", cord("StringDrawnCord", [aL, (-NUT_HW - 0.0004, Y_BOLT, STRING_DRAWN_Z),
                                                (NUT_HW + 0.0004, Y_BOLT, STRING_DRAWN_Z), aR],
                            STRING_R, m["black"], root), CORD)
    z_rest = aL.z
    t_r, _, h_r = stock_dims(z_rest)
    y_rest = t_r + STRING_R
    add("StringRest", cord("StringRestCord", [aL, (-(h_r - STOCK_CH), y_rest, z_rest),
                                              (h_r - STOCK_CH, y_rest, z_rest), aR],
                           STRING_R, m["black"], root), CORD)

    # --- złączenie w węzły (origin tam, gdzie przydaje się kodowi)
    origins = {
        "CrossbowBody": (0.0, 0.0, 0.0),
        "Nut": (0.0, NUT_Y, NUT_Z),
        "TriggerLever": LEVER_PIVOT,
        "Bolt": (0.0, Y_BOLT, (z0 + z1) * 0.5),
        "StringDrawn": (0.0, Y_BOLT, STRING_DRAWN_Z),
        "StringRest": (0.0, y_rest, z_rest),
    }
    for name, objs in PARTS.items():
        join(name, objs, origins[name])

    # --- markery
    marker("GripRight", (0.0, 0.0, 0.0), root)
    marker("GripLeft", GRIP_LEFT, root)
    marker("BoltNock", (0.0, Y_BOLT, z0), root)
    marker("Muzzle", (0.0, Y_BOLT, Z_NOSE), root)
    marker("ButtPlate", (0.0, (t0 + b0) * 0.5, Z_BUTT), root)
    return root


def join(name, objs, origin):
    target = objs[0]
    if len(objs) > 1:
        for o in bpy.context.view_layer.objects:
            o.select_set(o in objs)
        bpy.context.view_layer.objects.active = target
        with bpy.context.temp_override(active_object=target, object=target, selected_objects=objs,
                                       selected_editable_objects=objs):
            bpy.ops.object.join()
    target.name = name
    target.data.name = name + "_mesh"
    o = Vector(origin)
    if o.length > 0.0:
        target.data.transform(Matrix.Translation(-o))
        target.location = o
    # Tylko n-kąty (denka przekrojów) na trójkąty: bez tego eksporter glTF nie liczy tangensów dla siatki.
    tri = target.modifiers.new("TriangulateNgons", "TRIANGULATE")
    tri.min_vertices = 5
    # ważone normalne jak w v2: duże płaskie ściany bez gradientów, ostre krawędzie zachowane
    wn = target.modifiers.new("WeightedNormal", "WEIGHTED_NORMAL")
    wn.keep_sharp = True
    wn.mode = "FACE_AREA"
    wn.weight = 50
    return target


# ================================================================ raport i podgląd
def report():
    dg = bpy.context.evaluated_depsgraph_get()
    total = 0
    for o in sorted((o for o in bpy.data.objects if o.type == "MESH"), key=lambda o: o.name):
        me = o.evaluated_get(dg).to_mesh()
        me.calc_loop_triangles()
        n = len(me.loop_triangles)
        total += n
        print(f"MESH {o.name:14s} tris={n:4d} origin={tuple(round(c, 4) for c in o.matrix_world.translation)} "
              f"mats={[s.material.name for s in o.material_slots]}")
    print("TRIS TOTAL", total)
    wv2.stats("crossbow")


def W(x, y, z):
    """Punkt kuszy -> świat podglądu (kusza obrócona +90° wokół X: przód = -Y, pokład = +Z)."""
    return Vector((x, -z, y))


def _shot(path, loc, target, ortho=None, lens=50.0, res=(1400, 900)):
    sc = bpy.context.scene
    sc.render.resolution_x, sc.render.resolution_y = res
    cd = bpy.data.cameras.new("Cam")
    if ortho:
        cd.type = "ORTHO"
        cd.ortho_scale = ortho
    else:
        cd.lens = lens
    cd.clip_start = 0.005
    cam = bpy.data.objects.new("Cam", cd)
    bpy.context.collection.objects.link(cam)
    cam.location = loc
    cam.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    sc.camera = cam
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    bpy.data.objects.remove(cam)


def render_previews(d):
    os.makedirs(d, exist_ok=True)
    root = bpy.data.objects["CrossbowRoot"]
    root.rotation_euler = (math.radians(90.0), 0.0, 0.0)   # tylko podgląd (po eksporcie)
    bpy.context.view_layer.update()
    wv2._setup_lookdev()
    rest, drawn, bolt = (bpy.data.objects[n] for n in ("StringRest", "StringDrawn", "Bolt"))

    def state(loaded):
        rest.hide_render = loaded
        drawn.hide_render = not loaded
        bolt.hide_render = not loaded

    c = W(0.0, -0.01, 0.12)
    state(True)
    _shot(os.path.join(d, "crossbow_34.png"), c + Vector((0.80, -0.85, 0.75)) * 1.5, c, ortho=0.95, res=(1400, 1000))
    _shot(os.path.join(d, "crossbow_side.png"), c + Vector((2.0, 0.0, 0.0)), c, ortho=0.92, res=(1600, 700))
    _shot(os.path.join(d, "crossbow_fpp.png"), W(0.045, 0.130, -0.21), W(0.0, 0.010, 0.30), lens=24.0, res=(1400, 900))
    t = W(0.0, 0.005, 0.105)
    _shot(os.path.join(d, "crossbow_mechanism.png"), t + Vector((0.18, 0.06, 0.13)), t, lens=50.0, res=(1200, 1000))
    t = W(0.0, 0.025, 0.150)
    _shot(os.path.join(d, "crossbow_nut_closeup.png"), t + Vector((-0.09, -0.11, 0.10)), t, lens=50.0, res=(1200, 1000))
    _shot(os.path.join(d, "crossbow_loaded_top.png"), c + Vector((0.0, 0.002, 2.0)), c, ortho=0.95, res=(1000, 1300))
    _shot(os.path.join(d, "crossbow_rear34.png"), c + Vector((-0.8, 0.9, 0.6)) * 1.5, c, ortho=0.95, res=(1400, 1000))
    _shot(os.path.join(d, "crossbow_under.png"), c + Vector((0.6, -0.3, -1.2)) * 1.5, c, ortho=0.95, res=(1400, 1000))
    state(False)
    _shot(os.path.join(d, "crossbow_rest_top.png"), c + Vector((0.0, 0.002, 2.0)), c, ortho=0.95, res=(1000, 1300))
    _shot(os.path.join(d, "crossbow_rest_fpp.png"), W(0.045, 0.130, -0.21), W(0.0, 0.010, 0.30), lens=24.0, res=(1400, 900))
    state(True)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    preview_dir = argv[argv.index("--preview") + 1] if "--preview" in argv else None
    out_path = argv[argv.index("--out") + 1] if "--out" in argv else OUT_PATH   # --out: próbny eksport poza repo
    build_crossbow(load_texture_sets())
    report()
    wv2.export_weapon(out_path)
    print("ZAPISANO", out_path)
    if preview_dir:
        render_previews(preview_dir)
    print("KUSZA GOTOWA.")


if __name__ == "__main__":
    main()
