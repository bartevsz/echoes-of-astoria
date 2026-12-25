# Wspólna reguła stylu: low poly = mało trójkątów, ale gładkie cieniowanie (dokument projektowy, "Styl i inspiracje").
# Zwykłe bryły: smooth + fazka na ostrych narożnikach + ważone normalne (duże ściany zostają płaskie, bez gradientów).
# Krawędzie, które mają zostać ostre (ostrza, narożniki murów), podaje się przez sharp_angle zamiast fazki.
import math

import bpy


def smooth_object(obj, bevel=0.0, bevel_angle=65.0, sharp_angle=None):
    """Modyfikatory są nakładane od razu, więc wynik nie zależy od export_apply.
    bevel_angle 65°: graniastosłupy sześciokątne (60°) są wygładzane, narożniki 90° dostają fazkę."""
    me = obj.data
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    if sharp_angle is not None:
        me.set_sharp_from_angle(angle=math.radians(sharp_angle))
    if bevel <= 0.0:
        me.update()
        return obj
    mod = obj.modifiers.new("Bevel", "BEVEL")
    mod.limit_method = "ANGLE"
    mod.angle_limit = math.radians(bevel_angle)
    mod.width = bevel
    mod.segments = 1
    mod.use_clamp_overlap = True
    mod.harden_normals = False
    wn = obj.modifiers.new("WeightedNormal", "WEIGHTED_NORMAL")
    wn.mode = "FACE_AREA"
    wn.weight = 50
    wn.keep_sharp = True
    for name in (mod.name, wn.name):
        with bpy.context.temp_override(object=obj, active_object=obj):
            bpy.ops.object.modifier_apply(modifier=name)
    return obj
