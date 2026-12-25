# Tekstury PBR sierści: wypalenie danych powierzchni (pozycja, normalna, kierunek włosa, kod części)
# do obrazów float (Cycles, EMIT), synteza albedo/szorstkości/normalnych w numpy (kierunkowe pasma włosa,
# kępki, gradient grzbiet-brzuch, wzory gatunkowe), konwersja normalnych obiektowych do przestrzeni
# stycznej (Cycles, bake NORMAL/TANGENT) i materiał końcowy pod eksport glTF.
import math
import os

import bpy
import numpy as np

import wl_common as C

PART_FUR, PART_EYE, PART_NOSE, PART_TEETH, PART_CLAW, PART_HOOF, PART_ANTLER, PART_HORN, PART_EAR, PART_JAW, PART_TUFT, PART_BEARD, PART_INNER = range(13)


def _cycles(samples):
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = samples
    sc.cycles.use_denoising = False
    sc.render.bake.use_selected_to_active = False
    sc.render.bake.target = "IMAGE_TEXTURES"


def _select_only(o):
    bpy.context.view_layer.objects.active = o
    for ob in bpy.context.view_layer.objects:
        ob.select_set(False)
    o.select_set(True)


def _bake_material(name, img):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(em.outputs[0], out.inputs[0])
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = img
    nt.nodes.active = tex
    return m, nt, em


def bake_data(o, size):
    """Zwraca słownik tablic (size, size, k): P, N, F, part, aux, cov."""
    _cycles(1)
    _select_only(o)
    me = o.data
    keep = list(me.materials)
    img = bpy.data.images.new("wl_data", size, size, alpha=True, float_buffer=True)
    img.colorspace_settings.name = "Non-Color"
    m, nt, em = _bake_material("wl_bake_data", img)
    me.materials.clear()
    me.materials.append(m)
    out = {}

    def run(src_socket=None, const=None):
        img.generated_color = (0, 0, 0, 0)
        img.source = "GENERATED"
        img.generated_width = size
        img.generated_height = size
        img.use_generated_float = True
        for l in list(nt.links):
            if l.to_socket == em.inputs["Color"]:
                nt.links.remove(l)
        if src_socket is not None:
            nt.links.new(src_socket, em.inputs["Color"])
        else:
            em.inputs["Color"].default_value = const
        em.inputs["Strength"].default_value = 1.0
        bpy.ops.object.bake(type="EMIT", margin=0, use_clear=True)
        a = np.empty(size * size * 4, dtype=np.float32)
        img.pixels.foreach_get(a)
        return a.reshape(size, size, 4)

    geo = nt.nodes.new("ShaderNodeNewGeometry")
    out["cov"] = run(const=(1, 1, 1, 1))[..., 0]
    out["P"] = run(geo.outputs["Position"])[..., :3]
    out["N"] = run(geo.outputs["Normal"])[..., :3]
    at = nt.nodes.new("ShaderNodeAttribute")
    at.attribute_type = "GEOMETRY"
    at.attribute_name = "flow"
    out["F"] = run(at.outputs["Color"])[..., :3]
    at2 = nt.nodes.new("ShaderNodeAttribute")
    at2.attribute_type = "GEOMETRY"
    at2.attribute_name = "partc"
    pc = run(at2.outputs["Color"])
    # kanał alfa koloru atrybutu nie przechodzi przez emisję: aux.z wypalany osobno
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(at2.outputs["Color"], sep.inputs[0])
    comb = nt.nodes.new("ShaderNodeCombineColor")
    nt.links.new(at2.outputs["Alpha"], comb.inputs[0])
    az = run(comb.outputs[0])[..., 0]
    out["part"] = np.rint(pc[..., 0] * 10.0).astype(np.int32)
    out["aux"] = np.stack([pc[..., 1], pc[..., 2], az], -1)
    me.materials.clear()
    for mm in keep:
        me.materials.append(mm)
    bpy.data.images.remove(img)
    bpy.data.materials.remove(m)
    return out


def dilate(arr, cov, iters=24):
    """Rozlewa wartości poza wyspy UV (margines przeciw szwom przy mipmapach)."""
    a = arr.copy()
    m = cov > 0.5
    for _ in range(iters):
        if m.all():
            break
        acc = np.zeros_like(a)
        cnt = np.zeros(m.shape, dtype=np.float32)
        for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            sm = np.roll(m, (dy, dx), (0, 1))
            sa = np.roll(a, (dy, dx), (0, 1))
            acc += np.where(sm[..., None] if a.ndim == 3 else sm, sa, 0)
            cnt += sm
        new = (~m) & (cnt > 0)
        if a.ndim == 3:
            a[new] = acc[new] / cnt[new][:, None]
        else:
            a[new] = acc[new] / cnt[new]
        m = m | new
    return a


def to_srgb(lin):
    lin = np.clip(lin, 0.0, 1.0)
    return np.where(lin <= 0.0031308, lin * 12.92, 1.055 * np.power(lin, 1 / 2.4) - 0.055)


def save_png(path, arr, srgb):
    h, w = arr.shape[:2]
    if arr.ndim == 2:
        arr = np.repeat(arr[..., None], 3, -1)
    rgba = np.concatenate([np.clip(arr, 0, 1), np.ones((h, w, 1))], -1).astype(np.float32)
    name = os.path.basename(path)
    img = bpy.data.images.new(name, w, h, alpha=False, float_buffer=False)
    if not srgb:
        img.colorspace_settings.name = "Non-Color"
    img.pixels.foreach_set(rgba.ravel())
    img.filepath_raw = path
    img.file_format = "PNG"
    img.save()
    bpy.data.images.remove(img)
    return path


def resize(arr, size):
    """Zmniejszenie 2x (średnia blokowa) do size."""
    while arr.shape[0] > size:
        arr = 0.25 * (arr[0::2, 0::2] + arr[1::2, 0::2] + arr[0::2, 1::2] + arr[1::2, 1::2])
    return arr


def bake_tangent_normal(o, os_normal_img, size, out_path):
    """Normalna obiektowa (obraz) -> mapa normalnych w przestrzeni stycznej (MikkTSpace, jak glTF)."""
    _cycles(4)
    _select_only(o)
    me = o.data
    keep = list(me.materials)
    target = bpy.data.images.new("wl_tn", size, size, alpha=False, float_buffer=False)
    target.colorspace_settings.name = "Non-Color"
    m = bpy.data.materials.new("wl_bake_nrm")
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    src = nt.nodes.new("ShaderNodeTexImage")
    src.image = os_normal_img
    src.interpolation = "Linear"
    nm = nt.nodes.new("ShaderNodeNormalMap")
    nm.space = "OBJECT"
    nt.links.new(src.outputs["Color"], nm.inputs["Color"])
    nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = target
    nt.nodes.active = tex
    me.materials.clear()
    me.materials.append(m)
    bpy.ops.object.bake(type="NORMAL", normal_space="TANGENT", margin=16, use_clear=True)
    target.filepath_raw = out_path
    target.file_format = "PNG"
    target.save()
    me.materials.clear()
    for mm in keep:
        me.materials.append(mm)
    bpy.data.materials.remove(m)
    bpy.data.images.remove(target)
    return out_path


def final_material(name, albedo_path, normal_path, rough_path, normal_strength=1.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    bsdf.inputs["Metallic"].default_value = 0.0

    def img(path, non_color):
        n = nt.nodes.new("ShaderNodeTexImage")
        n.image = bpy.data.images.load(path, check_existing=True)
        if non_color:
            n.image.colorspace_settings.name = "Non-Color"
        return n
    nt.links.new(img(albedo_path, False).outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(img(rough_path, True).outputs["Color"], bsdf.inputs["Roughness"])
    nmap = nt.nodes.new("ShaderNodeNormalMap")
    nmap.inputs["Strength"].default_value = normal_strength
    nt.links.new(img(normal_path, True).outputs["Color"], nmap.inputs["Color"])
    nt.links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])
    return m


# ------------------------------------------------------------------ synteza (wspólna)

def strands(P, F, f_across, f_along, seed):
    """Pasma włosa: szum silnie rozciągnięty wzdłuż F."""
    al = (P * F).sum(1)
    proj = P - al[:, None] * F
    q = proj * f_across + F * (al * f_along)[:, None]
    return C.gnoise3(q, seed)


def tangent_frame(N, F):
    F = F - (F * N).sum(1)[:, None] * N
    n = np.linalg.norm(F, axis=1, keepdims=True)
    alt = np.cross(N, np.array([0.0, 0.0, 1.0]))
    alt_n = np.linalg.norm(alt, axis=1, keepdims=True)
    alt = np.where(alt_n > 1e-3, alt / np.maximum(alt_n, 1e-9), np.cross(N, np.array([1.0, 0, 0])))
    F = np.where(n > 1e-3, F / np.maximum(n, 1e-9), alt)
    S = np.cross(N, F)
    return F, S


def perturbed_normal(P, N, F, height_fn, eps=0.0007, strength=1.0):
    """Normalna zaburzona polem wysokości h(P) (różnice skończone w płaszczyźnie stycznej)."""
    F, S = tangent_frame(N, F)
    hS = (height_fn(P + S * eps) - height_fn(P - S * eps)) / (2 * eps)
    hF = (height_fn(P + F * eps) - height_fn(P - F * eps)) / (2 * eps)
    n = N - strength * (hS[:, None] * S + hF[:, None] * F)
    return n / np.linalg.norm(n, axis=1, keepdims=True)


def make_textures(o, spec, out_dir, size=2048, rough_size=1024, scratch=None):
    """Pełny proces tekstur obiektu o. spec['paint'](D) zwraca (albedo_lin (M,3), rough (M,), height_fn, nstrength)."""
    D = bake_data(o, size)
    cov = D["cov"] > 0.5
    idx = np.nonzero(cov.ravel())[0]
    flat = {k: (v.reshape(-1, v.shape[-1])[idx] if v.ndim == 3 else v.reshape(-1)[idx]) for k, v in D.items() if k != "cov"}
    N = flat["N"]
    N = N / np.maximum(np.linalg.norm(N, axis=1, keepdims=True), 1e-9)
    flat["N"] = N
    Fv = flat["F"]
    flat["F"] = Fv / np.maximum(np.linalg.norm(Fv, axis=1, keepdims=True), 1e-9)
    alb, rough, hfn, nstr = spec["paint"](flat, spec)
    nrm = perturbed_normal(flat["P"], N, flat["F"], lambda q: hfn(q, flat), strength=nstr)
    S2 = size * size
    A = np.zeros((S2, 3), dtype=np.float32)
    A[idx] = alb
    Rg = np.full(S2, 0.85, dtype=np.float32)
    Rg[idx] = rough
    On = np.zeros((S2, 3), dtype=np.float32)
    On[:, 2] = 1.0
    On[idx] = nrm
    A = dilate(A.reshape(size, size, 3), cov)
    Rg = dilate(Rg.reshape(size, size), cov)
    On = dilate(On.reshape(size, size, 3), cov)
    sid = spec["id"]
    tex_dir = os.path.join(out_dir, "textures")
    os.makedirs(tex_dir, exist_ok=True)
    pa = save_png(os.path.join(tex_dir, sid + "_albedo.png"), to_srgb(A), True)
    pr = save_png(os.path.join(tex_dir, sid + "_roughness.png"), resize(Rg, rough_size), False)
    # obraz normalnych obiektowych (float, bez zapisu na dysk) -> wypalenie normalnych stycznych
    osn = bpy.data.images.new("wl_osn", size, size, alpha=True, float_buffer=True)
    osn.colorspace_settings.name = "Non-Color"
    rgba = np.concatenate([On * 0.5 + 0.5, np.ones((size, size, 1), dtype=np.float32)], -1)
    osn.pixels.foreach_set(rgba.astype(np.float32).ravel())
    osn.pack()
    pn = bake_tangent_normal(o, osn, size, os.path.join(tex_dir, sid + "_normal.png"))
    bpy.data.images.remove(osn)
    if scratch:
        save_png(os.path.join(scratch, sid + "_os_normal.png"), On * 0.5 + 0.5, False)
    return pa, pn, pr
