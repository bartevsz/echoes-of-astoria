import re
p='/home/bartevsz/echoes-of-astoria/assets/blender/generate_wezoludz.py'
s=open(p,encoding='utf-8').read()
def sub(a,b,n=1):
    global s
    assert s.count(a)==n,(a[:60],s.count(a))
    s=s.replace(a,b)
def cut(start,end,new=''):
    global s
    i=s.index(start); j=s.index(end)
    s=s[:i]+new+s[j:]

sub('import wezoludz_pancerz  # noqa: E402\n','import wezoludz_glowa  # noqa: E402\nimport wezoludz_pancerz  # noqa: E402\n')
sub('''  1. bierze części źródła (bez zmiany kształtu): stosuje modyfikatory, domyka dziury, dokłada pętle na ogonie,
     układa zwisający ogon na ziemi, łączy w jedną siatkę i obraca przodem na +Y (w Godot: -Z);
  2. rozcina usta (wnętrze paszczy, kły, język), dokłada płatki ślepi; maluje od zera albedo, normal i ORM
     (czarna łuska, płyty brzuszne, twarz, wnętrze kaptura, szpony);''','''  1. bierze części źródła (bez zmiany kształtu): stosuje modyfikatory, domyka dziury, dokłada pętle na ogonie,
     układa zwisający ogon na ziemi, łączy w jedną siatkę i obraca przodem na +Y (w Godot: -Z);
  2. głowę i kaptur źródła zastępuje własnymi (wezoludz_glowa.py, wg rysunku); maluje od zera albedo, normal i ORM
     (czarna łuska, płyty brzuszne, łeb, wnętrze kaptura, szpony);''')
sub('BODY, HEAD, HOOD, ARMS, NECK, PADS, CLAW = 0, 1, 2, 3, 4, 5, 6','BODY, HEAD, HOOD, ARMS, NECK, PADS, CLAW, PLATE = 0, 1, 2, 3, 4, 5, 6, 7')
cut('FACE_Y = -0.03            # środek twarzy w osi y','def swatch_image():','''FACE_Y = wezoludz_glowa.FY  # środek twarzy w osi y
MOUTH = 0.87              # wysokość linii ust
HINGE = (0.15, FACE_Y, 1.0)
PELVIS_Z = -4.6


''')
sub('''def tex_material(name, img, rough, glow=0.0):''','''def tex_material(name, img, rough, glow=0.0):''')
cut('def cut_mouth(obj, slot):','def eye_image():')
sub('''    """Ślepie gada: bursztynowa tęczówka, pionowa źrenica, ciemna obwódka."""''','''    """Ślepie gada: bursztynowa tęczówka, pionowa źrenica; brzeg tylko lekko przygaszony (bez obwódki)."""''')
sub('''    rim = np.clip((np.abs(v) - 0.62) / 0.3, 0, 1)
    iris *= (1.0 - rim * 0.9)[..., None]''','''    rim = np.clip((np.abs(v) - 0.7) / 0.3, 0, 1)
    iris *= (1.0 - rim * 0.45)[..., None]''')

# malowanie
sub('def shade(P, N, part, spine):','def shade(P, N, part, spine, kant):')
sub('''    """Kolor, szorstkość, wysokość i AO dla punktów jednej części. P, N w układzie źródła."""''','''    """Kolor, szorstkość, wysokość i AO dla punktów jednej części. P, N w układzie źródła; `kant`: wezoludz_glowa."""''')
i=s.index('    if part == HOOD:\n        inside'); j=s.index('def paint(me, spine):')
s=s[:i]+'''    if part == HOOD:
        return _shade_hood(P, kant)
    if part == PLATE:  # wypukła tarcza: jaśniejszy grzbiet, ciemny brzeg
        grain = _noise(P, 0.025, 6)
        edge = smooth_np(kant, 0.3, 1.0)
        col = _mix(_col((0.215, 0.225, 0.205), n), _col((0.045, 0.048, 0.052), n), edge) * (0.82 + 0.36 * grain)[:, None]
        return col, 0.34 + 0.22 * edge, 0.005 * grain, 1.0 - 0.4 * edge
    return _shade_head(P, N)


def _shade_hood(P, kant):
    """Kaptur kobry: z tyłu łuska z dwoma przygaszonymi pasami, z przodu ciemna wklęsła błona z żebrami."""
    n = len(P)
    y, z = P[:, 1], P[:, 2]
    ay = np.abs(y - FACE_Y)
    v = np.abs(kant)
    skin = _scales(ay / 0.105, z / 0.105, 0, 0.105, (0.075, 0.08, 0.088), (0.18, 0.19, 0.19))
    bands = np.exp(-((z - 1.15 + 0.35 * ay) / 0.12) ** 2) + np.exp(-((z - 0.62 + 0.35 * ay) / 0.08) ** 2)
    outer = (_mix(skin[0], skin[0] * np.array([1.6, 1.35, 1.05]), np.clip(bands, 0, 1)), skin[1], skin[2], skin[3])
    ribs = wezoludz_glowa.rib(y, z, v)
    fibre = _noise(P * np.array([1.0, 1.0, 7.0]), 0.09, 4)
    grain = _noise(P, 0.035, 12)
    col = _mix(_col((0.050, 0.028, 0.028), n), _col((0.135, 0.115, 0.100), n), ribs * 0.85)
    col = col * (0.72 + 0.34 * fibre + 0.26 * grain)[:, None]
    col = col * (0.55 + 0.45 * smooth_np(v, 0.05, 0.45))[:, None]  # głębia przy głowie
    membrane = (col, 0.50 - 0.1 * ribs, 0.030 * ribs + 0.006 * fibre, 0.6 + 0.4 * smooth_np(v, 0.05, 0.5))
    front = _blend(membrane, skin, smooth_np(v, 0.80, 0.92) + (1.0 - smooth_np(v, 0.02, 0.10)))
    out = _blend(outer, front, (kant > 0).astype(float))
    frayed = smooth_np(v, 0.93, 1.0) * smooth_np(_noise(P, 0.05, 7), 0.45, 0.7)
    return _mix(out[0], _col((0.26, 0.23, 0.18), n), frayed * 0.7), out[1], out[2], out[3]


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
    top = smooth_np(z - np.interp(x, [-0.4, 0.2, 0.5, 0.7, 1.15], [1.80, 1.90, 1.66, 1.38, 1.18]), -0.02, 0.02)
    out = _blend(out, cells(0.15, theta, x), top)
    d_eye = np.sqrt((x - ex - 0.04) ** 2 + (ay - ey) ** 2 + (z - ez) ** 2)
    cheek = np.sqrt(((x - 0.40) / 1.5) ** 2 + (z - 1.16) ** 2)
    fine = np.maximum(1.0 - smooth_np(d_eye, 0.20, 0.24), (1.0 - smooth_np(cheek, 0.15, 0.19)) * smooth_np(ay, 0.30, 0.36))
    out = _blend(out, cells(0.050, theta, x), fine)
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

    ridge = near_seg((0.70, 0.13, 1.60), (0.36, 0.60, 1.62), 0.055) + near_seg((0.24, 0.58, 1.31), (0.82, 0.31, 1.135), 0.035)
    col = col * (1.0 + 0.45 * np.clip(ridge, 0, 1))[:, None]
    hollow = near_seg((0.22, 0.57, 1.09), (0.56, 0.44, 1.045), 0.075)
    col = col * (1.0 - 0.45 * hollow)[:, None]
    # powieki i zmarszczki: współśrodkowe fałdy wokół oka, cień tylko w głębi oczodołu
    fold = np.exp(-((np.mod((d_eye + 0.012 * np.sin(z * 31)) / 0.042, 1.0) - 0.5) / 0.13) ** 2)
    fold *= smooth_np(d_eye, 0.10, 0.13) * (1.0 - smooth_np(d_eye, 0.19, 0.25))
    col = col * (1.0 - 0.30 * fold - 0.22 * np.exp(-(d_eye / 0.13) ** 2))[:, None]
    h = h - 0.010 * fold
    # nozdrza: dwie ukośne szczeliny na końcu pyska
    nose = ((ay - 0.115 - 0.35 * (z - 1.105)) / 0.018) ** 2 + ((z - 1.105) / 0.042) ** 2
    nostril = np.exp(-nose ** 2) * smooth_np(x, 1.0, 1.04)
    col = _mix(col, _col((0.004, 0.003, 0.003), n), nostril)
    h = h - 0.035 * nostril
    # brzeg paszczy: cienka, ciemna krawędź warg
    line = smooth_np(x, 0.25, 0.35) * (np.exp(-((z - up) / 0.014) ** 2) + np.exp(-((z - low) / 0.014) ** 2))
    col = col * (1.0 - 0.55 * np.clip(line, 0, 1))[:, None]
    return col, np.clip(rough - 0.03, 0.25, 0.8), h, ao


'''+s[j:]
sub('''    parts = part_v[ids[:, 0]]
''','''    parts = part_v[ids[:, 0]]
    kant_v = np.zeros(len(V))
    if "kant" in me.attributes:
        raw = np.zeros(len(V), np.float32)
        me.attributes["kant"].data.foreach_get("value", raw)
        kant_v = raw.astype(float)
    kant = kant_v[ids[:, 0]] * (1 - w1 - w2) + kant_v[ids[:, 1]] * w1 + kant_v[ids[:, 2]] * w2
''')
sub('c, r, h, o = shade(P[i], N[i], int(part), spine)','c, r, h, o = shade(P[i], N[i], int(part), spine, kant[i])')
sub('hx = shade(P[i] + tx * step, N[i], int(part), spine)[2]','hx = shade(P[i] + tx * step, N[i], int(part), spine, kant[i])[2]')
sub('hy = shade(P[i] + ty * step, N[i], int(part), spine)[2]','hy = shade(P[i] + ty * step, N[i], int(part), spine, kant[i])[2]')
sub('if p.material_index == 0 and part[p.vertices[0]] == HEAD:','if p.material_index == 0 and part[p.vertices[0]] in (HEAD, PLATE):')
sub('''        elif k == HEAD:
            w = cut[i] or {"Head": 1.0}''','''        elif k in (HEAD, PLATE):
            w = cut[i] or {"Head": 1.0}''')
sub('        if k == HEAD:\n            ob.data.materials.append(mouth)\n            eyes = eye_patches(ob)\n            cut_mouth(ob, 1)\n','')
sub('''    armour = wezoludz_pancerz.make(parts, Spine(parts[BODY].data), {"PELVIS_Z": PELVIS_Z})
''','''    # kirys dopasowany do kaptura źródła (pancerz bez zmian), dopiero potem łeb i kaptur z wezoludz_glowa
    armour = wezoludz_pancerz.make(parts, Spine(parts[BODY].data), {"PELVIS_Z": PELVIS_Z})
    for k in (HEAD, HOOD):
        bpy.data.objects.remove(parts.pop(k))
    parts[HEAD], parts[PLATE], eyes = wezoludz_glowa.build_head(dummy, mouth)
    parts[HOOD] = wezoludz_glowa.build_hood(dummy)
    for k in (HEAD, PLATE, HOOD):
        set_attr_int(parts[k].data, "part", np.full(len(parts[k].data.vertices), k))
''')
sub('"Marker_Mouth": ("Head", (0.70, FACE_Y, MOUTH)), "Marker_Eyes": ("Head", (0.82, FACE_Y, EYE[1])),','''"Marker_Mouth": ("Head", (1.05, FACE_Y, MOUTH)),
             "Marker_Eyes": ("Head", (0.82, FACE_Y, wezoludz_glowa.EYE_C[2])),''')
open(p,'w',encoding='utf-8').write(s)
