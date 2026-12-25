"""Narzędzia bryły zamku dla generate_castle.py: wycinanie pomieszczeń z pełnych brył, łuki, schody, balustrady, blanki,
UV z położenia w świecie (1 UV = 2 m), okluzja w kolorach wierzchołków i eksport stref do GLB."""
import math
import os

import bmesh
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

ASHLAR, INNER, PLASTER, FLAG, COBBLE = "M_Castle_Ashlar", "M_Castle_AshlarInner", "M_Castle_Plaster", "M_Castle_Flagstone", "M_Castle_Cobble"
PLANKS, BEAM, RUBBLE, TILE, IRON = "M_Castle_Planks", "M_Castle_Beam", "M_Castle_Rubble", "M_Castle_TileFloor", "M_Castle_Iron"
LEAD, SLATE, WATER, GLASS, STAINED = "M_Castle_Lead", "M_Castle_Slate", "M_Castle_Water", "M_Castle_LeadedGlass", "M_Castle_StainedGlass"
OAK, BANNER = "M_Castle_Oak", "M_Castle_Banner"
UP = Vector((0, 0, 1))
GRID = 1.0                    # siatka podziału dużych płaszczyzn (okluzja i nierówność muru)
SHARP = math.radians(38)
COLORS = {ASHLAR: (.45, .43, .38), INNER: (.42, .39, .34), PLASTER: (.6, .55, .44), FLAG: (.35, .33, .3), COBBLE: (.3, .28, .25), PLANKS: (.32, .23, .15),
          BEAM: (.25, .18, .12), RUBBLE: (.24, .23, .21), TILE: (.4, .22, .17), IRON: (.12, .12, .12), LEAD: (.35, .36, .38), SLATE: (.2, .22, .26), WATER: (.03, .06, .05),
          GLASS: (.4, .45, .4), STAINED: (.3, .3, .5), OAK: (.3, .2, .12), BANNER: (.35, .08, .08)}


# --- kształty 2D -----------------------------------------------------------------------------------------------------
def rect(x0, y0, x1, y1):
    return [(x0, y0), (x1, y0), (x1, y1), (x0, y1)]


def octagon(c, a):
    r = a / math.cos(math.pi / 8)
    return [(c[0] + r * math.cos(math.radians(22.5 + 45 * i)), c[1] + r * math.sin(math.radians(22.5 + 45 * i))) for i in range(8)]


def ngon(c, r, n, off=0.0):
    return [(c[0] + r * math.cos(math.tau * i / n + off), c[1] + r * math.sin(math.tau * i / n + off)) for i in range(n)]


def oct_r(a, deg):
    """Odległość od osi do ściany ośmioboku o apotemie a w kierunku deg."""
    return a / math.cos(math.radians((deg + 22.5) % 45 - 22.5))


def area(poly):
    return sum(poly[i - 1][0] * poly[i][1] - poly[i][0] * poly[i - 1][1] for i in range(len(poly))) / 2


def ccw(poly):
    return list(poly) if area(poly) > 0 else list(reversed(poly))


def in_poly(p, poly):
    c = False
    for i in range(len(poly)):
        (x0, y0), (x1, y1) = poly[i - 1], poly[i]
        if (y0 > p[1]) != (y1 > p[1]) and p[0] < (x1 - x0) * (p[1] - y0) / (y1 - y0) + x0:
            c = not c
    return c


def seg_dist(p, a, b):
    ax, ay, bx, by = a[0], a[1], b[0], b[1]
    l2 = (bx - ax) ** 2 + (by - ay) ** 2
    t = max(0, min(1, ((p[0] - ax) * (bx - ax) + (p[1] - ay) * (by - ay)) / l2)) if l2 else 0
    return math.hypot(p[0] - ax - t * (bx - ax), p[1] - ay - t * (by - ay))


def offset_path(pts, d, closed=False):
    """Równoległa linia po lewej stronie kierunku (d < 0: po prawej), z uciosami."""
    n = len(pts)
    out = []
    for i in range(n):
        dirs = []
        if closed or i > 0:
            a, b = pts[i - 1], pts[i]
            dirs.append(Vector((b[0] - a[0], b[1] - a[1])).normalized())
        if closed or i < n - 1:
            a, b = pts[i], pts[(i + 1) % n]
            dirs.append(Vector((b[0] - a[0], b[1] - a[1])).normalized())
        ns = [Vector((-q.y, q.x)) for q in dirs]
        m = (ns[0] + ns[-1]).normalized()
        k = d / max(0.35, m.dot(ns[0]))
        out.append((pts[i][0] + m.x * k, pts[i][1] + m.y * k))
    return out


def arch(w, h, rise, n=5):
    """Obrys otworu (u, z) od lewego dołu przeciwnie do zegara. rise >= w/2: ostrołuk, mniejszy: łuk odcinkowy, 0: prosty."""
    if rise <= 0.001:
        return [(-w / 2, 0), (w / 2, 0), (w / 2, h), (-w / 2, h)]
    s = h - rise
    if rise >= w / 2:
        cx = (rise * rise - w * w / 4) / w
        r = w / 2 + cx
        a1 = math.acos(max(-1.0, min(1.0, cx / r)))
        right = [(-cx + r * math.cos(a1 * i / n), s + r * math.sin(a1 * i / n)) for i in range(n + 1)]
        right[-1] = (0.0, h)
        left = [(-x, z) for x, z in reversed(right[:-1])]
        return [(-w / 2, 0), (w / 2, 0)] + right + left if s > 0.001 else right + left
    r = (w * w / 4 + rise * rise) / (2 * rise)
    a = math.asin(w / 2 / r)
    top = [(r * math.sin(a - 2 * a * i / (2 * n)), h - r + r * math.cos(a - 2 * a * i / (2 * n))) for i in range(2 * n + 1)]
    return [(-w / 2, 0), (w / 2, 0)] + top


# --- część (zbiór ścian) ---------------------------------------------------------------------------------------------
class Part:
    """Ściany z nazwami slotów. grid: podział płaszczyzn co GRID; rough: drobna nierówność muru; smooth: gładkie cieniowanie; col: bryła zderzeń."""

    def __init__(self, grid=False, rough=0.0, col=True, vis=True, smooth=False, tone=1.0):
        self.v, self.f, self.s = [], [], []
        self.grid, self.rough, self.col, self.vis, self.smooth, self.tone = grid, rough, col, vis, smooth, tone

    def face(self, pts, slot):
        b = len(self.v)
        self.v += [Vector(p) for p in pts]
        self.f.append(list(range(b, b + len(pts))))
        self.s.append(slot)

    def mesh(self, pts, faces, slot):
        b = len(self.v)
        self.v += [Vector(p) for p in pts]
        for k, f in enumerate(faces):
            self.f.append([b + i for i in f])
            self.s.append(slot if isinstance(slot, str) else slot[k])

    def prism(self, poly, z0, z1, slot, top=None, ends=True):
        """Graniastosłup pionowy. poly przeciwnie do zegara; z0/z1 liczba albo lista wysokości wierzchołków."""
        poly = ccw(poly)
        n = len(poly)
        lo = z0 if isinstance(z0, (list, tuple)) else [z0] * n
        hi = z1 if isinstance(z1, (list, tuple)) else [z1] * n
        pts = [(p[0], p[1], lo[i]) for i, p in enumerate(poly)] + [(p[0], p[1], hi[i]) for i, p in enumerate(poly)]
        fs = [[i, (i + 1) % n, (i + 1) % n + n, i + n] for i in range(n)]
        sl = [slot] * n
        if ends:
            fs += [list(range(n - 1, -1, -1)), list(range(n, 2 * n))]
            sl += [slot, top or slot]
        self.mesh(pts, fs, sl)

    def box(self, x0, y0, z0, x1, y1, z1, slot, top=None):
        self.prism(rect(min(x0, x1), min(y0, y1), max(x0, x1), max(y0, y1)), z0, z1, slot, top)

    def extrude(self, prof, o, u, d, slot, slots=None):
        """Profil (u, z) wyciągnięty o wektor d; o = początek układu, u = poziomy kierunek osi u."""
        o, u, d = Vector(o), Vector(u), Vector(d)
        n = len(prof)
        if area(prof) < 0:
            prof = list(reversed(prof))
            slots = [slots[(n - 2 - i) % n] for i in range(n)] if slots else None
        a = [o + u * p[0] + UP * p[1] for p in prof]
        if (u.cross(UP)).dot(d) > 0:                          # normalna profilu ma patrzeć przeciwnie do wyciągania
            prof = list(reversed(prof))
            a.reverse()
            if slots:
                slots = [slots[(n - 2 - i) % n] for i in range(n)]
        pts = a + [p + d for p in a]
        fs = [list(range(n)), list(range(2 * n - 1, n - 1, -1))] + [[(i + 1) % n, i, i + n, (i + 1) % n + n] for i in range(n)]
        self.mesh(pts, fs, [slot, slot] + (slots or [slot] * n))

    def beam(self, a, b, w, h, slot=BEAM, ref=UP):
        """Belka prostokątna od a do b."""
        a, b = Vector(a), Vector(b)
        d = (b - a).normalized()
        r = Vector(ref)
        if abs(d.dot(r)) > 0.95:
            r = Vector((1, 0, 0))
        s = d.cross(r).normalized() * (w / 2)
        t = s.cross(d).normalized() * (h / 2)
        q = [-s - t, s - t, s + t, -s + t]
        pts = [a + k for k in q] + [b + k for k in q]
        self.mesh(pts, [[0, 1, 2, 3], [7, 6, 5, 4]] + [[(i + 1) % 4, i, i + 4, (i + 1) % 4 + 4] for i in range(4)], slot)

    def lathe(self, c, prof, n, slot, cap=True, off=None):
        """Bryła obrotowa: prof = [(r, z)...] od dołu; r = 0 zamyka stożkiem."""
        off = math.pi / n if off is None else off
        rings = [[Vector((c[0] + r * math.cos(math.tau * i / n + off), c[1] + r * math.sin(math.tau * i / n + off), z)) for i in range(n)] for r, z in prof]
        for k in range(len(prof) - 1):
            for i in range(n):
                j = (i + 1) % n
                q = [rings[k][i], rings[k][j], rings[k + 1][j], rings[k + 1][i]]
                if prof[k][0] < 1e-4:
                    q = [q[0], q[2], q[3]]
                elif prof[k + 1][0] < 1e-4:
                    q = q[:3]
                self.face(q, slot)
        if cap:
            if prof[0][0] > 1e-4:
                self.face(list(reversed(rings[0])), slot)
            if prof[-1][0] > 1e-4:
                self.face(rings[-1], slot)


# --- wycinanie -------------------------------------------------------------------------------------------------------
def _object(part, name):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in part.v], [], part.f)
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    o = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(o)
    return o


def carve(solid, cutters, slot_of, **kw):
    """solid minus cutters (listy Part, po jednej bryle). slot_of(środek, normalna) -> slot albo None (ściana usunięta)."""
    base = _object(solid, "bryla")
    coll = bpy.data.collections.new("noze")
    bpy.context.scene.collection.children.link(coll)
    for i, c in enumerate(cutters):
        o = _object(c, "noz%d" % i)
        bpy.context.scene.collection.objects.unlink(o)
        coll.objects.link(o)
    if cutters:
        m = base.modifiers.new("b", "BOOLEAN")
        m.operation = "DIFFERENCE"
        m.operand_type = "COLLECTION"
        m.collection = coll
        m.solver = "MANIFOLD"
    dg = bpy.context.evaluated_depsgraph_get()
    me = bpy.data.meshes.new_from_object(base.evaluated_get(dg))
    if cutters and (len(me.polygons) == 0 or len(me.polygons) <= len(base.data.polygons)):
        raise RuntimeError("wycinanie nie powiodło się: %d ścian z %d" % (len(me.polygons), len(base.data.polygons)))
    out = Part(**kw)
    out.v = [v.co.copy() for v in me.vertices]
    for p in me.polygons:
        s = slot_of(p.center, p.normal)
        if s:
            out.f.append(list(p.vertices))
            out.s.append(s)
    for o in list(coll.objects) + [base]:
        bpy.data.objects.remove(o, do_unlink=True)
    bpy.data.collections.remove(coll)
    return out


# --- elementy --------------------------------------------------------------------------------------------------------
def straight_stairs(vis, col, a, d, width, run, rise, n, slot, z_solid=None, side=1):
    """Schody proste: a = dolny narożnik przy ścianie (x, y, z), d = kierunek 2D, szerokość w stronę side*lewo. z_solid: pełne do tej wysokości."""
    a = Vector(a)
    d = Vector((d[0], d[1], 0)).normalized()
    w = Vector((-d.y, d.x, 0)) * (width * side)
    t, h = run / n, rise / n
    prof = []
    for i in range(n):
        prof += [(i * t, i * h), (i * t, (i + 1) * h)]
    prof.append((run, rise))
    if z_solid is None:
        prof += [(run, rise - 0.38), (0.45, 0.0)] if rise > 0.8 else [(run, 0)]
    else:
        prof += [(run, z_solid - a.z)] + ([(0, z_solid - a.z)] if z_solid < a.z - 0.01 else [])
    vis.extrude(prof, a, d, w, slot)
    p = Part(vis=False)
    s = t * 0.5
    lo = [(run + 0.02, rise - 0.5), (0.4, -0.05)] if z_solid is None else [(run + 0.02, z_solid - a.z), (-s, z_solid - a.z)]
    p.extrude([(-s, 0), (run - s, rise), (run + 0.02, rise)] + lo, a, d, w, slot)
    col.append(p)


def spiral_stairs(vis, colp, c, z, s0, arc, r_in, wall_a, rise, n, slot):
    """Bieg kręcony wspornikowych stopni wzdłuż ośmiobocznej ściany; arc ze znakiem."""
    da = arc / n
    h = rise / n
    for i in range(n):
        a0, a1 = s0 + da * i, s0 + da * (i + 1) + math.copysign(1.6, da)
        ps = []
        for a in ((a0, a1) if arc > 0 else (a1, a0)):
            ps.append((a, r_in))
        q = [(c[0] + r * math.cos(math.radians(a)), c[1] + r * math.sin(math.radians(a))) for a, r in
             [(ps[0][0], r_in), (ps[0][0], oct_r(wall_a, ps[0][0]) + 0.05), (ps[1][0], oct_r(wall_a, ps[1][0]) + 0.05), (ps[1][0], r_in)]]
        top = z + h * (i + 1)
        vis.prism(q, max(z, top - 0.30), top - (0.002 if i == n - 1 else 0), slot)
    p = Part(vis=False)
    k = n * 2
    prev = None
    for i in range(k + 1):
        a = s0 + arc * i / k - da * 0.5
        zz = z + rise * i / k
        o = Vector((math.cos(math.radians(a)), math.sin(math.radians(a)), 0))
        e = [Vector((c[0], c[1], 0)) + o * r + UP * zz for r in (r_in, oct_r(wall_a, a) + 0.05)]
        if prev:
            q = [prev[0], prev[1], e[1], e[0]]
            p.face(q if arc > 0 else list(reversed(q)), slot)
            lo = [v - UP * 0.3 for v in q]
            p.face(list(reversed(lo)) if arc > 0 else lo, slot)
        prev = e
    colp.append(p)


def railing(vis, colp, pts, slot=BEAM, h=1.0, step=1.15, iron=False):
    """Balustrada po łamanej 3D (punkty na podłodze)."""
    t = 0.05 if iron else 0.10
    p3 = [Vector(p) for p in pts]
    for a, b in zip(p3, p3[1:]):
        L = (b - a).length
        if L < 0.05:
            continue
        m = max(1, round(L / step))
        for i in range(m + 1):
            q = a.lerp(b, i / m)
            vis.beam(q, q + UP * h, t, t, slot)
        for k, th in ((h, 0.07), (h * 0.55, 0.05)):
            vis.beam(a + UP * k, b + UP * k, t * 1.1, th, slot)
        c = Part(vis=False)
        d = (b - a).normalized()
        s = d.cross(UP).normalized() * 0.05
        lo, hi = Vector((0, 0, 0)), UP * (h + 0.1)
        q = [a - s, a + s, b + s, b - s]
        c.mesh([v + lo for v in q] + [v + hi for v in q], [[3, 2, 1, 0], [4, 5, 6, 7]] + [[i, (i + 1) % 4, (i + 1) % 4 + 4, i + 4] for i in range(4)], slot)
        colp.append(c)


def crenels(vis, pts, z, slot=ASHLAR, closed=False, skip=None, out=0.35, inner=-0.18, low=1.0, high=1.95, pitch=1.6, frac=0.6, corbels=True, drop=0.4, slits=True):
    """Przedpiersie z blankami po PRAWEJ stronie kierunku ścieżki (na zewnątrz), nadwieszone na wspornikach."""
    n = len(pts)
    A, B = offset_path(pts, -inner, closed), offset_path(pts, -out, closed)
    for i in range(n if closed else n - 1):
        j = (i + 1) % n
        a0, a1, b0, b1 = (Vector((*q, 0)) for q in (A[i], A[j], B[i], B[j]))
        L = (Vector((*pts[j], 0)) - Vector((*pts[i], 0))).length
        m = max(1, round(L / pitch))
        ok = []
        for k in range(m):
            c = (a0.lerp(a1, (k + .5) / m) + b0.lerp(b1, (k + .5) / m)) / 2
            ok.append(not (skip and skip(c.x, c.y)))
        for k in range(m):
            if not ok[k]:
                continue
            q = [a0.lerp(a1, k / m), b0.lerp(b1, k / m), b0.lerp(b1, (k + 1) / m), a0.lerp(a1, (k + 1) / m)]
            v = [p + UP * (z - drop) for p in q] + [p + UP * (z + low) for p in q]
            fs = [[3, 2, 1, 0], [4, 5, 6, 7], [1, 2, 6, 5], [3, 0, 4, 7]]
            if k == 0 or not ok[k - 1]:
                fs.append([0, 1, 5, 4])
            if k == m - 1 or not ok[k + 1]:
                fs.append([2, 3, 7, 6])
            vis.mesh(v, fs, slot)
            # ząb z daszkiem
            e = (1 - frac) / 2
            f = lambda p, r, t: p.lerp(r, t)
            q2 = [f(q[0], q[3], e), f(q[1], q[2], e), f(q[1], q[2], 1 - e), f(q[0], q[3], 1 - e)]
            zt = z + high
            v = [p + UP * (z + low) for p in q2] + [p + UP * zt for p in q2]
            vis.mesh(v, [[0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]], slot)
            cc = sum(q2, Vector()) / 4
            ov = [p + (p - cc).normalized() * 0.07 for p in q2]
            r0, r1 = (q2[0] + q2[1]) / 2, (q2[2] + q2[3]) / 2
            vis.mesh([p + UP * zt for p in ov] + [r0 + UP * (zt + 0.24), r1 + UP * (zt + 0.24)],
                     [[3, 2, 1, 0], [0, 1, 4], [1, 2, 5, 4], [2, 3, 5], [3, 0, 4, 5]], slot)
            if corbels and out > 0.1:
                for t in (0.25, 0.75):
                    p0 = (Vector((*pts[i], 0))).lerp(Vector((*pts[j], 0)), (k + t) / m)
                    o = (b1 - b0).normalized().cross(UP) * -1
                    o = (b0.lerp(b1, (k + t) / m) - p0).normalized()
                    s = (b1 - b0).normalized() * 0.13
                    zt2, zb = z - drop, z - drop - 0.55
                    w = [p0 - o * .05 - s + UP * zb, p0 - o * .05 + s + UP * zb, p0 + o * out + s + UP * zt2, p0 + o * out - s + UP * zt2,
                         p0 - o * .05 + s + UP * zt2, p0 - o * .05 - s + UP * zt2, p0 + o * out * .9 + s + UP * (zt2 - .2), p0 + o * out * .9 - s + UP * (zt2 - .2)]
                    vis.mesh(w, [[0, 1, 6, 7], [7, 6, 2, 3], [1, 4, 2, 6], [0, 7, 3, 5]], slot)


def ring_band(vis, pts, z0, z1, out, slot=ASHLAR, closed=True, skip=None):
    """Gzyms po prawej stronie ścieżki; dolna krawędź skośna."""
    n = len(pts)
    A, B = offset_path(pts, 0.03, closed), offset_path(pts, -out, closed)
    for i in range(n if closed else n - 1):
        j = (i + 1) % n
        c = ((A[i][0] + A[j][0]) / 2, (A[i][1] + A[j][1]) / 2)
        if skip and skip(*c):
            continue
        v = [(*A[i], z0), (*A[j], z0), (*B[j], z0 + out * .7), (*B[i], z0 + out * .7), (*A[i], z1), (*A[j], z1), (*B[j], z1 - out * .3), (*B[i], z1 - out * .3)]
        vis.mesh(v, [[0, 1, 2, 3], [6, 7, 3, 2], [5, 4, 7, 6], [3, 7, 4, 0], [5, 6, 2, 1]], slot)


def frame(vis, o, u, nrm, prof, width, depth, slot, sill=False):
    """Kamienna opaska wokół otworu: o = środek dołu otworu na licu, u = kierunek poziomy, nrm = normalna lica."""
    o, u, nrm = Vector(o), Vector(u), Vector(nrm)
    pts = prof[1:] + [prof[0]]                                   # od prawego dołu przez łuk do lewego dołu
    outer = []
    m = len(pts)
    cz = max(p[1] for p in pts) * 0.45
    for i, p in enumerate(pts):
        if i == 0:
            q = (p[0] + width, p[1])
        elif i == m - 1:
            q = (p[0] - width, p[1])
        else:
            a, b = Vector(pts[i - 1]), Vector(pts[i + 1])
            t = (b - a).normalized()
            q = (p[0] + t.y * width, p[1] - t.x * width)
        outer.append(q)
    P = lambda q, k: o + u * q[0] + UP * q[1] + nrm * k
    flip = u.cross(UP).dot(nrm) < 0
    for i in range(m - 1):
        a, b, c, d = pts[i], outer[i], outer[i + 1], pts[i + 1]
        for f in ([P(a, depth), P(b, depth), P(c, depth), P(d, depth)], [P(b, depth), P(b, -.02), P(c, -.02), P(c, depth)], [P(a, -.02), P(a, depth), P(d, depth), P(d, -.02)]):
            vis.face(list(reversed(f)) if flip else f, slot)
    if sill:
        w = abs(prof[0][0]) + width + 0.06
        c = o - UP * 0.07
        vis.beam(c - u * w + nrm * 0.02, c + u * w + nrm * 0.02, 0.3, 0.14, slot)


# --- strefa: obróbka i eksport ---------------------------------------------------------------------------------------
_G = math.pi * (3 - math.sqrt(5))
HEMI = [(math.sqrt((i + .5) / 28) * math.cos(i * _G), math.sqrt((i + .5) / 28) * math.sin(i * _G), math.sqrt(1 - (i + .5) / 28)) for i in range(28)]


def material(name):
    m = bpy.data.materials.get(name)
    if m is None:
        m = bpy.data.materials.new(name)
        m.use_nodes = True
        b = m.node_tree.nodes.get("Principled BSDF")
        b.inputs["Base Color"].default_value = (*COLORS[name], 1)
        b.inputs["Roughness"].default_value = 0.9
        m.use_backface_culling = name not in (GLASS, STAINED, BANNER)
    return m


def _hash(x, y, z, k):
    v = math.sin(x * 12.9898 + y * 78.233 + z * 37.719 + k * 53.17) * 43758.5453
    return (v - math.floor(v)) * 2 - 1


def build_mesh(name, parts, cull=None):
    """Łączy widoczne części w jedną siatkę: podział siatką, usunięcie ścian zakrytych (cull), nierówność muru, UV."""
    slots = sorted({s for p in parts if p.vis for s in p.s})
    total = bmesh.new()
    lay = total.loops.layers.uv.new("UVMap")
    tone = total.faces.layers.float.new("tone")
    sm = total.faces.layers.int.new("gladkie")
    for p in parts:
        if not p.vis or not p.f:
            continue
        bm = bmesh.new()
        vs = [bm.verts.new(v) for v in p.v]
        lt, ls = bm.faces.layers.float.new("tone"), bm.faces.layers.int.new("gladkie")
        for f, s in zip(p.f, p.s):
            if len(set(f)) < 3:
                continue
            try:
                q = bm.faces.new([vs[i] for i in f])
            except ValueError:
                continue
            q.material_index = slots.index(s)
            q[lt] = p.tone
            q[ls] = 1 if p.smooth else 0
        bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=2e-4)
        if p.grid:
            for ax in range(3):
                lo = min(v.co[ax] for v in bm.verts)
                hi = max(v.co[ax] for v in bm.verts)
                k = math.floor(lo / GRID) + 1
                while k * GRID < hi - 1e-3:
                    co, no = Vector((0, 0, 0)), Vector((0, 0, 0))
                    co[ax], no[ax] = k * GRID + 0.0007, 1
                    # tylko długie ściany: drobne elementy łuków zostają w całości
                    fs = [f for f in bm.faces if min(v.co[ax] for v in f.verts) < co[ax] - 0.12 and max(v.co[ax] for v in f.verts) > co[ax] + 0.12]
                    if fs:
                        es = {e for f in fs for e in f.edges}
                        vv = {v for f in fs for v in f.verts}
                        bmesh.ops.bisect_plane(bm, geom=list(fs) + list(es) + list(vv), dist=1e-4, plane_co=co, plane_no=no)
                    k += 1
        if cull:
            bm.normal_update()
            def hidden(f):                                       # zakryta tylko wtedy, gdy zakryty jest środek, wierzchołki i środki krawędzi
                c, o = f.calc_center_median(), f.normal * 0.04
                if not cull(c + o):
                    return False
                vs = [v.co for v in f.verts]
                return all(cull(c.lerp(p, .97) + o) for p in vs) and all(cull(c.lerp((a + b) / 2, .97) + o) for a, b in zip(vs, vs[1:] + vs[:1]))
            dead = [f for f in bm.faces if hidden(f)]
            bmesh.ops.delete(bm, geom=dead, context="FACES")
        if p.rough:
            bm.normal_update()
            inner = {slots.index(s) for s in slots if s != ASHLAR}
            for v in bm.verts:
                if v.link_faces and not any(f.material_index in inner for f in v.link_faces) and not any(e.is_boundary for e in v.link_edges):
                    c = v.co
                    v.co = c + Vector((_hash(c.x, c.y, c.z, 1), _hash(c.x, c.y, c.z, 2), _hash(c.x, c.y, c.z, 3) * .4)) * p.rough
        me = bpy.data.meshes.new("t")
        bm.to_mesh(me)
        bm.free()
        total.from_mesh(me)
        bpy.data.meshes.remove(me)
    bmesh.ops.triangulate(total, faces=[f for f in total.faces if len(f.verts) > 4])
    bmesh.ops.dissolve_degenerate(total, edges=total.edges, dist=1e-5)
    total.normal_update()
    lay = total.loops.layers.uv["UVMap"]
    grain = {slots.index(s) for s in slots if s in (BEAM, OAK)}
    fit = {slots.index(s) for s in slots if s in (STAINED, BANNER)}
    done = set()
    for f0 in total.faces:                                       # obraz 0..1 na całej szybie (spójna grupa ścian)
        if f0.material_index not in fit or f0 in done:
            continue
        grp, st = [], [f0]
        done.add(f0)
        while st:
            q = st.pop()
            grp.append(q)
            for e in q.edges:
                for h in e.link_faces:
                    if h not in done and h.material_index == f0.material_index:
                        done.add(h)
                        st.append(h)
        t = UP.cross(f0.normal).normalized()
        us, vz = [l.vert.co.dot(t) for q in grp for l in q.loops], [l.vert.co.z for q in grp for l in q.loops]
        for q in grp:
            for l in q.loops:
                l[lay].uv = ((l.vert.co.dot(t) - min(us)) / (max(us) - min(us)), (l.vert.co.z - min(vz)) / (max(vz) - min(vz)))
    for f in total.faces:
        if f.material_index in fit:
            continue
        n = f.normal
        if abs(n.z) > 0.92:
            t, b = Vector((1, 0, 0)), Vector((0, 1, 0))
        else:
            t = UP.cross(n).normalized()
            b = n.cross(t)
        if f.material_index in grain:                            # słoje wzdłuż najdłuższej krawędzi
            e = max(f.edges, key=lambda q: q.calc_length())
            b = (e.verts[1].co - e.verts[0].co).normalized()
            t = b.cross(n)
        for l in f.loops:
            l[lay].uv = (l.vert.co.dot(t) / 2, l.vert.co.dot(b) / 2)
    sm = total.faces.layers.int["gladkie"]
    for f in total.faces:
        f.smooth = True
    for e in total.edges:
        k = len(e.link_faces) == 2 and e.calc_face_angle(9) <= (math.radians(62) if all(f[sm] for f in e.link_faces) else SHARP)
        e.smooth = k
    me = bpy.data.meshes.new(name)
    total.to_mesh(me)
    total.free()
    for s in slots:
        me.materials.append(material(s))
    return me


def shade(meshes, reach=2.6, damp=None, workers=6):
    """Okluzja z promieni (kolor wierzchołka) policzona na wspólnej geometrii wszystkich stref, w kilku procesach."""
    vs, fs = [], []
    skip = (GLASS, STAINED, WATER)
    for me in meshes:
        b = len(vs)
        vs += [v.co.copy() for v in me.vertices]
        bad = {i for i, m in enumerate(me.materials) if m.name in skip}
        fs += [[b + i for i in p.vertices] for p in me.polygons if p.material_index not in bad]
    tree = BVHTree.FromPolygons(vs, fs)
    cast = tree.ray_cast
    for me in meshes:
        co = [v.co.copy() for v in me.vertices]
        jobs = [(p.index, p.normal.copy(), p.center.copy(), list(p.loop_indices), [me.loops[i].vertex_index for i in p.loop_indices]) for p in me.polygons]
        tone = [d.value for d in me.attributes["tone"].data]
        pipes = []
        for w in range(workers):
            r, wr = os.pipe()
            pid = os.fork()
            if pid == 0:
                os.close(r)
                out = bytearray()
                import struct
                cache = {}
                for idx, n, c, ls, vi in jobs[w::workers]:
                    a = n.orthogonal().normalized()
                    b = n.cross(a)
                    dirs = [a * h[0] + b * h[1] + n * h[2] for h in HEMI]
                    for li, v in zip(ls, vi):
                        key = (v, round(n.x, 2), round(n.y, 2), round(n.z, 2))
                        k = cache.get(key)
                        if k is None:
                            o = co[v].lerp(c, min(0.4, 0.12 / max(0.12, (co[v] - c).length))) + n * 0.01
                            s = 0.0
                            for d in dirs:
                                hit = cast(o, d, reach)[3]
                                if hit is not None:
                                    s += 1 - (hit / reach) ** 0.7
                            k = cache[key] = 0.30 + 0.70 * (1 - s / len(dirs)) ** 1.15
                        out += struct.pack("<If", li, k)
                with os.fdopen(wr, "wb") as f:
                    f.write(out)
                os._exit(0)
            os.close(wr)
            pipes.append((r, pid))
        val = [1.0] * len(me.loops)
        import struct
        for r, pid in pipes:
            with os.fdopen(r, "rb") as f:
                data = f.read()
            os.waitpid(pid, 0)
            for li, k in struct.iter_unpack("<If", data):
                val[li] = k
        col = me.color_attributes.new("Col", "FLOAT_COLOR", "CORNER")
        for p in me.polygons:
            for li in p.loop_indices:
                k = val[li] * tone[p.index]
                c = co[me.loops[li].vertex_index]
                k *= 1.0 + 0.05 * _hash(round(c.x), round(c.y), round(c.z), 7)
                t = damp(c) if damp else (1, 1, 1)
                col.data[li].color = (min(1, k * t[0]), min(1, k * t[1]), min(1, k * t[2]), 1)
        me.color_attributes.active_color = col


def col_mesh(name, parts):
    bm = bmesh.new()
    for p in parts:
        if not p.col:
            continue
        vs = [bm.verts.new(v) for v in p.v]
        for f in p.f:
            if len(set(f)) >= 3:
                try:
                    bm.faces.new([vs[i] for i in f])
                except ValueError:
                    pass
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=2e-4)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    return me


def export(path, items):
    """items: [(nazwa węzła, siatka, położenie)]"""
    objs = []
    for n, me, loc in items:
        o = bpy.data.objects.new(n, me)
        o.location = loc
        bpy.context.scene.collection.objects.link(o)
        objs.append(o)
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path[:-4] + ".tmp.glb"
    bpy.ops.export_scene.gltf(filepath=tmp, export_format="GLB", use_selection=True, export_yup=True, export_apply=True, export_animations=False,
                              export_vertex_color="ACTIVE", export_all_vertex_colors=False, export_tangents=False)
    os.replace(tmp, path)
    for o in objs:
        bpy.data.objects.remove(o, do_unlink=True)
