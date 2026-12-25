# Szkielet czworonoga (wspólne nazewnictwo kości dla wszystkich gatunków), kierunki włosa z kości,
# wagi skinningu (ciepło kości dla ciała + sztywne akcesoria + kość oddechu) i markery Head/Mouth/Chest.
import math

import bpy
import numpy as np
from mathutils import Vector

import wl_common as C

V = Vector

LEG_FRONT = ("shoulder", "upper", "lower", "foot", "toe")
LEG_BACK = ("upper", "lower", "foot", "toe")


def bone_defs(J, n_tail):
    """Lista (nazwa, głowa, ogon, rodzic, deform, kierunek_włosa) w kolejności hierarchii."""
    s = (J["chest"].z) / 0.70
    B = []
    B.append(("root", V((0, 0, 0)), V((0, 0.25 * s, 0)), None, False, 0))
    B.append(("pelvis", J["pelvis"], J["pelvis_end"], "root", True, +1))
    pts = [J["pelvis"], J["sp1"], J["sp2"], J["sp3"], J["chest"]]
    names = ["spine_01", "spine_02", "spine_03", "chest"]
    par = "pelvis"
    for i, nm in enumerate(names):
        B.append((nm, pts[i], pts[i + 1], par, True, -1))
        par = nm
    B.append(("neck_01", J["chest"], J["neck1"], "chest", True, -1))
    B.append(("neck_02", J["neck1"], J["neck2"], "neck_01", True, -1))
    B.append(("head", J["neck2"], J["nose"], "neck_02", True, -1))
    B.append(("jaw", J["jaw_hinge"], J["jaw_tip"], "head", True, -1))
    for sd in ("_L", "_R"):
        B.append(("ear" + sd, J["ear_base" + sd], J["ear_tip" + sd], "head", True, +1))
    for sd in ("_L", "_R"):
        lp = J["lip" + sd]
        B.append(("lip" + sd, lp, lp + V((0, 0, 0.03 * s)), "head", True, 0))
    T = J["tail"]
    par = "pelvis"
    for i in range(n_tail):
        nm = "tail_%02d" % (i + 1)
        B.append((nm, T[i], T[i + 1], par, True, +1))
        par = nm
    for sd in ("_L", "_R"):
        fp = [J["scap" + sd], J["shoulder" + sd], J["elbow" + sd], J["wrist" + sd], J["fpaw" + sd], J["ftoe" + sd]]
        par = "chest"
        for i, seg in enumerate(LEG_FRONT):
            nm = "leg_front%s_%s" % (sd, seg)
            B.append((nm, fp[i], fp[i + 1], par, True, +1))
            par = nm
        hp = [J["hip" + sd], J["knee" + sd], J["hock" + sd], J["hpaw" + sd], J["htoe" + sd]]
        par = "pelvis"
        for i, seg in enumerate(LEG_BACK):
            nm = "leg_back%s_%s" % (sd, seg)
            B.append((nm, hp[i], hp[i + 1], par, True, +1))
            par = nm
    # kość oddechu: środek klatki piersiowej (skalowana w klipach, bez dzieci)
    zc = J["sp2"].z - (J["sp2"].z - J["elbow_L"].z) * 0.45
    bc = V((0, (J["sp2"].y + J["sp3"].y) * 0.5, zc))
    B.append(("breath", bc, bc + V((0, 0, -0.08 * s)), "spine_02", True, 0))
    return B


def flow_field(P, N, B, torso_down=0.45):
    """Kierunek włosa w punktach P (N,3) z najbliższych kości; rzutowany na płaszczyznę styczną."""
    segs = [(b[1], b[2], b[5], b[0]) for b in B if b[5] != 0 and not b[0].startswith("ear") and b[0] != "jaw"]
    A = np.array([[*s[0]] for s in segs])
    Bb = np.array([[*s[1]] for s in segs])
    D = Bb - A
    L2 = (D * D).sum(1)
    hair = D / np.sqrt(L2)[:, None] * np.array([s[2] for s in segs])[:, None]
    torso = np.array([1.0 if (s[3].startswith("spine") or s[3] in ("chest", "pelvis", "neck_01", "neck_02")) else 0.0 for s in segs])
    hair = hair + torso[:, None] * np.array([0, 0, -torso_down])
    hair /= np.linalg.norm(hair, axis=1, keepdims=True)
    out = np.zeros_like(P)
    wsum = np.zeros(P.shape[0])
    for i in range(len(segs)):
        t = np.clip(((P - A[i]) @ D[i]) / L2[i], 0.0, 1.0)
        q = A[i] + t[:, None] * D[i]
        d = np.linalg.norm(P - q, axis=1)
        w = 1.0 / (d ** 6 + 1e-10)
        out += w[:, None] * hair[i]
        wsum += w
    out /= wsum[:, None]
    out -= (out * N).sum(1)[:, None] * N
    n = np.linalg.norm(out, axis=1, keepdims=True)
    fallback = np.cross(N, np.array([1.0, 0, 0]))
    out = np.where(n > 1e-4, out / np.maximum(n, 1e-9), fallback / np.maximum(np.linalg.norm(fallback, axis=1, keepdims=True), 1e-9))
    return out


def build_armature(name, B):
    arm_data = bpy.data.armatures.new(name + "_Armature")
    arm = bpy.data.objects.new(name + "_Rig", arm_data)
    bpy.context.collection.objects.link(arm)
    bpy.context.view_layer.objects.active = arm
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    arm.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    eb = arm_data.edit_bones
    for nm, h, t, par, deform, _ in B:
        b = eb.new(nm)
        b.head = h
        b.tail = t
        d = (t - h).normalized()
        # oś X kości = oś boczna świata (dla kości w płaszczyźnie strzałkowej), Z prostopadle
        zax = V((1, 0, 0)).cross(d)
        if zax.length < 1e-4:
            zax = V((0, 1, 0)).cross(d)
        b.align_roll(zax.normalized())
        b.use_deform = deform
        if par:
            b.parent = eb[par]
            b.use_connect = (eb[par].tail - b.head).length < 1e-5
    bpy.ops.object.mode_set(mode="OBJECT")
    arm.data.display_type = "STICK"
    for pb in arm.pose.bones:
        pb.rotation_mode = "QUATERNION"
    return arm


def assign_weights(arm, body, no_heat=("jaw", "ear_L", "ear_R", "breath", "root", "lip_L", "lip_R")):
    """Wagi ciała przez ciepło kości (bez kości akcesoriów, warg i oddechu). body: obiekt z całością."""
    ad = arm.data
    saved = {}
    for b in ad.bones:
        saved[b.name] = b.use_deform
        if b.name in no_heat:
            b.use_deform = False
    # tymczasowy obiekt tylko z wierzchołkami ciała (bez akcesoriów) do ciepła kości
    bpy.context.view_layer.objects.active = arm
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    body.select_set(True)
    arm.select_set(True)
    bpy.context.view_layer.objects.active = arm
    # ciepło kości bywa niestabilne przy małej skali (zwierzę ~1 m): liczymy w skali x10
    sc = 10.0
    arm.scale = (sc, sc, sc)
    body.scale = (sc, sc, sc)
    bpy.context.view_layer.update()
    bpy.ops.object.parent_set(type="ARMATURE_AUTO")
    arm.scale = (1, 1, 1)
    body.scale = (1, 1, 1)
    body.matrix_parent_inverse.identity()
    bpy.context.view_layer.update()
    for b in ad.bones:
        b.use_deform = saved[b.name]
    fill_unweighted(body)
    return body


def fill_unweighted(o, eps=1e-4):
    """Wierzchołki bez wag (np. gdy ciepło kości zawiedzie dla części kości) dostają wagi
    najbliższego poprawnie zważonego wierzchołka."""
    from mathutils import kdtree
    me = o.data
    good, bad = [], []
    for v in me.vertices:
        tot = sum(g.weight for g in v.groups)
        (good if tot > eps else bad).append(v.index)
    if not bad or not good:
        print("WEIGHTS fill: bez braków" if not bad else "WEIGHTS fill: brak jakichkolwiek wag!")
        return
    kd = kdtree.KDTree(len(good))
    for i in good:
        kd.insert(me.vertices[i].co, i)
    kd.balance()
    vgs = o.vertex_groups
    for i in bad:
        _, j, _ = kd.find(me.vertices[i].co)
        for g in me.vertices[j].groups:
            vgs[g.group].add([i], g.weight, "REPLACE")
    print("WEIGHTS fill: uzupelniono %d z %d wierzcholkow" % (len(bad), len(me.vertices)))


def limit_normalize(o, limit=4):
    bpy.context.view_layer.objects.active = o
    for ob in bpy.context.view_layer.objects:
        ob.select_set(False)
    o.select_set(True)
    bpy.ops.object.mode_set(mode="WEIGHT_PAINT")
    bpy.ops.object.vertex_group_limit_total(group_select_mode="ALL", limit=limit)
    bpy.ops.object.vertex_group_normalize_all(group_select_mode="ALL", lock_active=False)
    bpy.ops.object.mode_set(mode="OBJECT")


def rigid_and_breath(o, rigid, spec, J, n_body):
    """Części sztywne (oczy, uszy, zęby, pazury, racice, rogi) w 100% na swoich kościach; kość oddechu
    na klatce i brzuchu; kości warg (unoszenie przy warczeniu/ryku) na bokach kufy nad szparą ust."""
    me = o.data
    vgs = o.vertex_groups
    for nm in ("breath", "lip_L", "lip_R", "jaw", "ear_L", "ear_R"):
        if nm not in vgs:
            vgs.new(name=nm)
    gname = {g.index: g.name for g in vgs}
    near = rigid.pop("@near", [])
    for bone, idx in rigid.items():
        if bone not in vgs:
            vgs.new(name=bone)
        gname = {g.index: g.name for g in vgs}
        idx_set = set(idx)
        for i in idx_set:
            for g in list(me.vertices[i].groups):
                vgs[gname[g.group]].remove([i])
        vgs[bone].add(list(idx_set), 1.0, "REPLACE")
    allco = C.mesh_np(me)
    if near:
        # pazury, racice: wagi skopiowane z najbliższego wierzchołka skóry łapy (ruch razem z łapą)
        from mathutils.kdtree import KDTree
        kd = KDTree(n_body)
        for i in range(n_body):
            kd.insert(allco[i], i)
        kd.balance()
        gname = {g.index: g.name for g in vgs}
        for i in near:
            for g in list(me.vertices[i].groups):
                vgs[gname[g.group]].remove([i])
        for i in near:
            pts = kd.find_n(allco[i], 3)
            acc = {}
            for co, j, d in pts:
                for g in me.vertices[j].groups:
                    acc[g.group] = acc.get(g.group, 0.0) + g.weight / 3.0
            for gi, w in acc.items():
                vgs[gname[gi]].add([i], w, "REPLACE")
    P = allco[:n_body]
    # oddech: miękka elipsoida wokół środka klatki
    bc = np.array([0.0, (J["sp2"].y + J["sp3"].y) * 0.5, J["sp2"].z - (J["sp2"].z - J["elbow_L"].z) * 0.45])
    rib = np.array(spec.get("breath_r", (0.14, 0.25, 0.2)))
    d = np.linalg.norm((P - bc) / rib, axis=1)
    wb = 0.6 * np.clip(1.0 - d, 0.0, 1.0) ** 1.5
    # wargi: bok kufy tuż nad szparą ust, od kłów do kącika
    lw = {}
    lr = spec.get("lip_r", 0.035)
    for sd in ("_L", "_R"):
        c = np.array(J["lip" + sd])
        dd = np.linalg.norm((P - c) / np.array([1.3, 1.0, 0.8]), axis=1) / lr
        side = (P[:, 0] * np.sign(c[0])) > 0.004
        above = P[:, 2] > (spec["mouth"]["zm"] - spec["dz"] - 0.004)
        lw[sd] = np.where(side & above, 0.85 * np.clip(1.0 - dd, 0.0, 1.0) ** 1.2, 0.0)
    for i in range(n_body):
        add = {"breath": wb[i], "lip_L": lw["_L"][i], "lip_R": lw["_R"][i]}
        tot = sum(add.values())
        if tot < 1e-3:
            continue
        for g in me.vertices[i].groups:
            g.weight *= (1.0 - tot)
        for nm, w in add.items():
            if w > 1e-3:
                vgs[nm].add([i], float(w), "REPLACE")


def add_markers(arm, spec, J):
    """Markery: Head, Mouth, Chest, Withers, TailBase, AttackPoint (pozycje spoczynkowe, w Godocie: x, y=z, z=-y)."""
    import wl_build as WB
    o = [ob for ob in bpy.data.objects if ob.type == "MESH" and not ob.name.startswith("WL")][0]
    surf = WB.Surface(o.data)
    wl, _ = surf.hit(V((0, J["scap_L"].y, 3.0)), V((0, 0, -1)), 5.0)
    tb = J["tail"][0]
    eyes = spec["eye_pos"]
    head_c = (eyes["_L"] + eyes["_R"]) * 0.5 + V((0, -0.03 * spec["withers"], 0.0))
    mouth = V((0, J["jaw_tip"].y + 0.012 * spec["withers"], spec["mouth"]["zm"] - spec["dz"]))
    chest_c = V((0, J["sp3"].y, (J["sp3"].z + J["elbow_L"].z) * 0.5))
    ap_pos, ap_bone = spec["attack_point"](J, spec)
    M = [("Head", head_c, "head"), ("Mouth", mouth, "head"), ("Chest", chest_c, "chest"), ("Withers", wl, "chest"),
         ("TailBase", tb, "pelvis"), ("AttackPoint", ap_pos, ap_bone)]
    out = {}
    for nm, p, bone in M:
        add_marker(arm, nm, p, bone)
        out[nm] = dict(bone=bone, rest=[round(p.x, 4), round(p.z, 4), round(-p.y, 4)])
    return out


def add_marker(arm, name, world_pos, bone):
    """Pusty węzeł przypięty do kości (glTF: dziecko węzła kości -> w Godocie BoneAttachment3D)."""
    from mathutils import Matrix
    e = bpy.data.objects.new(name, None)
    e.empty_display_type = "PLAIN_AXES"
    e.empty_display_size = 0.05
    bpy.context.collection.objects.link(e)
    e.parent = arm
    e.parent_type = "BONE"
    e.parent_bone = bone
    b = arm.data.bones[bone]
    pm = b.matrix_local @ Matrix.Translation((0, b.length, 0))  # dziecko kości jest liczone od jej ogona
    e.matrix_parent_inverse.identity()
    m = pm.inverted() @ Matrix.Translation(V(world_pos))
    e.location = m.translation
    e.rotation_mode = "QUATERNION"
    e.rotation_quaternion = (pm.inverted().to_quaternion())
    return e
