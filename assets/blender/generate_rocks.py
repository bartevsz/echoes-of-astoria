"""Zestaw skał world_map (10 wariantów): assets/models/rocks/<nazwa>.glb.

Bryła: ikosfera przycięta losowymi płaszczyznami (odłupane ściany), warstwy (półki), szum i rysy, potem decymacja.
Gładkie cieniowanie; ostre krawędzie tylko na przełamach (kąt > 52°). Początek układu = linia zakopania: część
poniżej y = 0 (w Godocie) siedzi w ziemi. Bez UV i tekstur w pliku — materiał daje shaders/rock.gdshader.
Uruchomienie: blender -b --factory-startup --python assets/blender/generate_rocks.py
"""
import math
import os
import random

import bmesh
import bpy
from mathutils import Matrix, Vector, noise

OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "models", "rocks")
BURY = 0.42  # ułamek wysokości pod linią gruntu
SHARP_DEG = 52.0

# nazwa: (rozmiar x, y, z [m, z = góra], liczba cięć, siła warstw, siła szumu, trójkąty, ziarno)
ROCKS = {
    "boulder_a": ((2.8, 2.4, 2.1), 11, 0.05, 0.16, 780, 11),
    "boulder_b": ((2.2, 2.6, 2.4), 14, 0.03, 0.13, 720, 23),
    "boulder_c": ((3.4, 2.6, 1.8), 9, 0.07, 0.18, 840, 37),
    "slab_a": ((4.2, 3.0, 1.3), 10, 0.10, 0.12, 780, 41),
    "slab_b": ((3.0, 4.4, 1.6), 12, 0.12, 0.14, 840, 53),
    "outcrop_a": ((5.0, 3.4, 3.6), 13, 0.13, 0.20, 1350, 61),
    "outcrop_b": ((4.0, 4.0, 4.4), 15, 0.11, 0.22, 1350, 79),
    "stone_a": ((0.9, 0.7, 0.6), 9, 0.02, 0.14, 190, 83),
}
SCREE = {"scree_a": (9, 1.6, 97), "scree_b": (13, 2.3, 101)}  # nazwa: (kamieni, promień, ziarno)


def rock_bmesh(size, cuts, strata, rough, seed, subdiv=6, chips=26):
    rng = random.Random(seed)
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=subdiv, radius=1.0)
    half = Vector(size) * 0.5
    planes = []
    for i in range(cuts):
        n = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-0.6, 1.0))).normalized()
        planes.append((n, rng.uniform(0.62, 0.9)))
    off = Vector((seed * 1.7, seed * 0.9, seed * 2.3))
    for v in bm.verts:
        d = v.co.normalized()
        r = 1.0 + noise.fractal(d * 1.3 + off, 1.0, 2.0, 4) * rough * 1.8
        p = d * r
        for n, dist in planes:
            over = p.dot(n) - dist
            if over > 0.0:
                p -= n * over * 0.96
        p = Vector((p.x * half.x, p.y * half.y, p.z * half.z))
        # warstwy: lekko pochyłe półki, wysuwane i cofane na przemian
        s = (p.z + p.x * 0.14 + noise.noise(p * 0.7 + off) * 0.25) * 2.3
        ledge = min((s % 1.0) * 3.0, 1.0) - (0.5 if int(math.floor(s)) % 2 else 0.9)
        side = 1.0 - abs(d.z)
        radial = Vector((p.x, p.y, 0.0))
        if radial.length > 1e-4:
            p += radial.normalized() * ledge * strata * min(size) * side
        # rysy i drobna chropowatość
        ridge = 1.0 - abs(noise.noise(p * 1.4 + off * 2.0))
        p -= d * max(ridge - 0.86, 0.0) * min(size) * 0.35
        p += d * noise.fractal(p * 2.6 + off, 0.8, 2.0, 3) * min(size) * rough * 0.07
        v.co = p
    fracture(bm, rng, min(size), chips)
    for _ in range(3):   # wygładza drobny szum (po decymacji dawał „zmięty papier”); duże ściany, półki i wyrwy zostają
        bmesh.ops.smooth_vert(bm, verts=bm.verts[:], factor=0.5, use_axis_x=True, use_axis_y=True, use_axis_z=True)
    return bm


def fracture(bm, rng, small, chips):
    """Prawdziwa geometria uszkodzeń: odłupane narożniki (płaskie wyrwy tam, gdzie bryła wystaje) i kilka głębokich
    szczelin biegnących przez całą skałę wzdłuż płaszczyzn pęknięć."""
    bm.normal_update()
    bm.verts.ensure_lookup_table()
    verts = bm.verts[:]
    for i in range(chips):
        # z kilku losowych punktów bierzemy najbardziej wystający: wyrwy trafiają w narożniki i krawędzie
        c = max((verts[rng.randrange(len(verts))] for _ in range(6)), key=lambda v: v.co.length)
        n = (c.co.normalized() + Vector((rng.uniform(-0.25, 0.25), rng.uniform(-0.25, 0.25), rng.uniform(-0.25, 0.25)))).normalized()
        radius = small * rng.uniform(0.12, 0.28)
        depth = radius * rng.uniform(0.12, 0.28)
        centre = c.co.copy()
        for v in verts:
            rel = v.co - centre
            if rel.length < radius:
                over = rel.dot(n) + depth
                if over > 0.0:
                    v.co -= n * over
    for i in range(max(chips // 9, 1)):
        n = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-0.35, 0.35))).normalized()
        d = rng.uniform(-0.28, 0.28) * small
        width = small * rng.uniform(0.045, 0.07)
        off = Vector((i * 3.1, rng.uniform(0, 9), 0.0))
        bm.normal_update()
        for v in verts:
            dist = abs(v.co.dot(n) - d + noise.noise(v.co * 1.8 + off) * small * 0.09)
            if dist < width:
                v.co -= v.normal * (1.0 - dist / width) * small * 0.028


def make_object(name, bm, tris):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(ob)
    bpy.context.view_layer.objects.active = ob
    n_tris = sum(len(p.vertices) - 2 for p in me.polygons)
    if n_tris > tris:
        mod = ob.modifiers.new("dec", "DECIMATE")
        mod.ratio = tris / n_tris
        bpy.ops.object.modifier_apply(modifier=mod.name)
    return ob


def finish(ob, path):
    me = ob.data
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.normal_update()
    for f in bm.faces:
        f.smooth = True
    for e in bm.edges:
        if len(e.link_faces) == 2:
            e.smooth = e.calc_face_angle(0.0) < math.radians(SHARP_DEG)
    bm.to_mesh(me)
    bm.free()
    bpy.ops.object.select_all(action="DESELECT")
    ob.select_set(True)
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_materials="NONE",
                              export_normals=True, export_texcoords=False, export_yup=True)
    zs = [v.co.z for v in me.vertices]
    print("ROCK %s tris=%d z=%.2f..%.2f" % (ob.name, len(me.polygons), min(zs), max(zs)))


def bury_line(ob, fraction):
    zs = [v.co.z for v in ob.data.vertices]
    ob.data.transform(Matrix.Translation((0.0, 0.0, -(min(zs) + (max(zs) - min(zs)) * fraction))))


def main():
    os.makedirs(OUT, exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    for name, (size, cuts, strata, rough, tris, seed) in ROCKS.items():
        ob = make_object(name, rock_bmesh(size, cuts, strata, rough, seed), tris)
        bury_line(ob, BURY)
        finish(ob, os.path.join(OUT, name + ".glb"))
        bpy.data.objects.remove(ob)
    for name, (count, radius, seed) in SCREE.items():
        rng = random.Random(seed)
        parts = []
        for i in range(count):
            s = rng.uniform(0.16, 0.55) * (1.4 if i < 2 else 1.0)
            size = (s * rng.uniform(0.8, 1.5), s * rng.uniform(0.7, 1.2), s * rng.uniform(0.45, 0.8))
            ob = make_object("%s_%d" % (name, i), rock_bmesh(size, 8, 0.02, 0.14, seed * 31 + i, 4, 4), 66)
            bury_line(ob, 0.45)
            a, r = rng.uniform(0, math.tau), math.sqrt(rng.random()) * radius * (0.3 if i < 2 else 1.0)
            ob.data.transform(Matrix.Translation((math.cos(a) * r, math.sin(a) * r, 0.0))
                              @ Matrix.Rotation(rng.uniform(0, math.tau), 4, "Z"))
            parts.append(ob)
        bpy.ops.object.select_all(action="DESELECT")
        for ob in parts:
            ob.select_set(True)
        bpy.context.view_layer.objects.active = parts[0]
        bpy.ops.object.join()
        parts[0].name = name
        finish(parts[0], os.path.join(OUT, name + ".glb"))
        bpy.data.objects.remove(parts[0])


main()
