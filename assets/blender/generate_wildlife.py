# Generator dzikich zwierząt (Echoes of Astoria): czarny wilk, jeleń, ryś, niedźwiedź brunatny, koza górska.
# Jeden parametryczny generator czworonoga (assets/blender/wildlife/*) + parametry gatunków.
# Uruchomienie (Blender 5.3, tryb wsadowy, deterministyczny):
#   blender -b --python assets/blender/generate_wildlife.py -- [--species black_wolf,deer,...] [--preview <katalog>]
#                                                            [--tex 2048] [--work <katalog roboczy tekstur>]
#                                                            [--sheets <katalog klatek kontrolnych>] [--only Klip1,Klip2]
#   --only (z --no-export): wypieka tylko wskazane nowe klipy (szybka iteracja)
# Wynik: assets/models/wildlife/<id>.glb (siatka ze skinningiem, tekstury PBR osadzone, klipy NLA, markery)
#        data/wildlife_anim.json (kontrakt klipów dla AI: długości, pętle, ground_speed, hit_time, kroki).
import json
import os
import sys
import tempfile
import time

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "wildlife"))

import bpy  # noqa: E402
from mathutils import Vector  # noqa: E402

import wl_anim as A  # noqa: E402
import wl_build as B  # noqa: E402
import wl_common as C  # noqa: E402
import wl_paint as PT  # noqa: E402
import wl_rig as R  # noqa: E402
import wl_species as S  # noqa: E402
import wl_tex as T  # noqa: E402

PROJECT_DIR = os.path.dirname(os.path.dirname(HERE))
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "models", "wildlife")
ANIM_JSON = os.path.join(PROJECT_DIR, "data", "wildlife_anim.json")
ORDER = ["black_wolf", "deer", "lynx", "bear", "goat"]


def _args():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []

    def opt(name, default=None):
        return argv[argv.index(name) + 1] if name in argv else default
    sp = opt("--species")
    return dict(species=sp.split(",") if sp else ORDER, preview=opt("--preview"), tex=int(opt("--tex", "2048")),
                work=opt("--work"), no_anim="--no-anim" in argv, no_export="--no-export" in argv,
                sheets=opt("--sheets"), only=opt("--only"))


def _shift(J, dz):
    for k, v in J.items():
        if isinstance(v, list):
            for p in v:
                p.z -= dz
        else:
            v.z -= dz


def build_species(sid, args):
    t0 = time.time()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.render.fps = A.FPS
    spec = S.SPECIES[sid]()
    if args.get("only") and args.get("no_export"):
        spec["_only"] = args["only"].split(",")
    J = spec["J"]
    n_tail = len(J["tail"]) - 1
    me_body, me_jaw = B.build_dense(spec)
    Bd = R.bone_defs(J, n_tail)
    B.fur_displace(me_body, spec, Bd)
    ob = C.obj_from_mesh("Body", me_body)
    oj = C.obj_from_mesh("Jaw", me_jaw)
    B.decimate_to(ob, spec["tris_body"])
    B.decimate_to(oj, spec["tris_jaw"])
    surf = B.Surface(ob.data)
    parts = []
    B.make_eyes(spec, surf, parts)
    B.make_ears(spec, surf, parts)
    B.make_teeth(spec, parts)
    B.make_claws(spec, parts)
    B.make_hooves(spec, parts)
    if spec.get("extras"):
        spec["extras"](spec, surf, parts)
    o, rigid, n_body = B.assemble(sid, ob.data, oj.data, parts)
    bpy.data.objects.remove(ob)
    bpy.data.objects.remove(oj)
    B.triangulate(o)
    B.uv_unwrap(o)
    Bd = R.bone_defs(J, n_tail)  # uszy przesunięte na powierzchnię głowy
    B.set_flow_attr(o, Bd)
    # tekstury w układzie projektowym (maski gatunkowe używają współrzędnych z wl_species)
    spec["paint"] = PT.PAINT[sid]
    work = args["work"] or tempfile.mkdtemp(prefix="wl_tex_")
    pa, pn, pr = T.make_textures(o, spec, work, size=args["tex"], rough_size=args["tex"] // 2, scratch=args["preview"])
    mat = T.final_material(sid + "_fur", pa, pn, pr)
    o.data.materials.clear()
    o.data.materials.append(mat)
    # stopy na gruncie: najniższy wierzchołek na z = 0
    co = C.mesh_np(o.data)
    dz = float(co[:, 2].min())
    co[:, 2] -= dz
    C.mesh_set_np(o.data, co)
    _shift(J, dz)
    for sd in spec.get("eye_pos", {}):
        spec["eye_pos"][sd] = spec["eye_pos"][sd] - Vector((0, 0, dz))
    spec["dz"] = dz
    Bd = R.bone_defs(J, n_tail)
    arm = R.build_armature(sid, Bd)
    R.assign_weights(arm, o)
    R.rigid_and_breath(o, rigid, spec, J, n_body)
    R.limit_normalize(o)
    markers = R.add_markers(arm, spec, J)
    clips = {}
    if not args["no_anim"]:
        clips = A.build_clips(arm, o, spec, J)
    stats = dict(tris=C.tri_count(o.data), tex=args["tex"], markers=markers)
    if not args["no_export"]:
        export(os.path.join(OUT_DIR, sid + ".glb"))
        write_import(os.path.join(OUT_DIR, sid + ".glb.import"), [n for n, m in clips.items() if m["loop"]])
    print("WILDLIFE %s: tris=%d czas=%.1fs" % (sid, stats["tris"], time.time() - t0))
    if args["preview"]:
        A.preview(arm, o, spec, clips, args["preview"])
    if args["sheets"]:
        import wl_anim2
        names = [n for n, _ in wl_anim2.extra_clips(spec)] + ["Death", "Hit", "Attack"]
        if args["only"]:
            names = [n for n in names if n in args["only"].split(",")]
        wl_anim2.render_frames(arm, spec, clips, names, args["sheets"])
    rig = spec.get("_rig")
    if rig is not None:
        # czubki palców w spoczynku w układzie Godota (przód -Z) i długość palców: stawianie łap w wildlife_feet.gd
        stats["feet"] = {k: dict(tip=[round(r["tip"].x, 4), round(r["tip"].z, 4), round(-r["tip"].y, 4)],
                                 toe_len=round(rig.length[rig.leg_bones[k][-1]], 4)) for k, r in rig.legrest.items()}
    return clips, stats


def export(path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    for ob in bpy.data.objects:
        ob.select_set(ob.type in ("MESH", "ARMATURE", "EMPTY") and not ob.name.startswith("WL"))
    bpy.ops.export_scene.gltf(
        filepath=path, export_format="GLB", use_selection=True, export_yup=True, export_apply=False,
        export_normals=True, export_tangents=True, export_skins=True, export_animations=True,
        export_animation_mode="NLA_TRACKS", export_def_bones=False, export_optimize_animation_size=False,
        export_force_sampling=True, export_frame_step=1, export_image_format="AUTO",
        export_reset_pose_bones=True, export_extras=False)


IMPORT_PARAMS = """[remap]

importer="scene"
importer_version=1
type="PackedScene"

[params]

nodes/root_type=""
nodes/root_name=""
nodes/apply_root_scale=true
nodes/root_scale=1.0
nodes/import_as_skeleton_bones=false
nodes/use_name_suffixes=true
nodes/use_node_type_suffixes=true
meshes/ensure_tangents=true
meshes/generate_lods=true
meshes/create_shadow_meshes=true
meshes/light_baking=1
skins/use_named_skins=true
animation/import=true
animation/fps=30
animation/trimming=false
animation/remove_immutable_tracks=true
animation/import_rest_as_RESET=false
materials/extract=0
_subresources={}
gltf/naming_version=2
gltf/embedded_image_handling=1
gltf/texture_map_mode=1
"""


def write_import(path, loops):
    """Plik .import z pętlami klipów (loop_mode=1). Istniejący plik (z uid nadanym przez Godota) jest
    zachowany; podmieniany jest tylko blok _subresources."""
    import re
    anims = ",\n".join('"%s": {\n"settings/loop_mode": 1\n}' % n for n in sorted(loops))
    sub = '_subresources={\n"animations": {\n%s\n}\n}' % anims
    if os.path.exists(path):
        with open(path) as f:
            txt = f.read()
    else:
        txt = IMPORT_PARAMS
    m = re.search(r"^_subresources=\{", txt, re.M)
    if m:
        # wycięcie zbalansowanego bloku {...}
        i = m.end() - 1
        depth = 0
        for j in range(i, len(txt)):
            depth += {"{": 1, "}": -1}.get(txt[j], 0)
            if depth == 0:
                break
        txt = txt[:m.start()] + sub + txt[j + 1:]
    else:
        txt = txt.rstrip("\n") + "\n" + sub + "\n"
    with open(path, "w") as f:
        f.write(txt)


def main():
    args = _args()
    data = {}
    if os.path.exists(ANIM_JSON):
        with open(ANIM_JSON) as f:
            data = json.load(f)
    data.setdefault("species", {})
    for sid in args["species"]:
        clips, stats = build_species(sid, args)
        if clips and not args["no_export"]:
            data["species"][sid] = dict(model="res://assets/models/wildlife/%s.glb" % sid, triangles=stats["tris"],
                                        texture_size=stats["tex"], markers=stats["markers"], feet=stats.get("feet", {}), clips=clips)
    data["version"] = "2026-12-24"
    data["fps"] = A.FPS
    data["note"] = ("Kontrakt klipów zwierząt (generate_wildlife.py). Klipy w miejscu (bez root motion), przód -Z. "
                    "speed_scale klipu ruchu = prędkość_aktora / ground_speed (stopy bez poślizgu). hit_time = moment kontaktu ataku. "
                    "foot_contacts = czasy postawienia łap (s) w pętli. Sekwencja leżenia: Lie_Down -> Rest (pętla) -> Stand_Up.")
    if any(data["species"].values()) and not args["no_export"]:
        os.makedirs(os.path.dirname(ANIM_JSON), exist_ok=True)
        with open(ANIM_JSON, "w") as f:
            json.dump(data, f, indent=2, ensure_ascii=False)
            f.write("\n")
    print("WILDLIFE GOTOWE:", ", ".join(args["species"]))


if __name__ == "__main__":
    main()
