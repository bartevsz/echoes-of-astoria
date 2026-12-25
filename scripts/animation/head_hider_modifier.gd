class_name HeadHiderModifier
extends SkeletonModifier3D

## Ukrywa głowę postaci przed kamerą FPP (O15, decyzja użytkownika z 21.12).
## Działa po animacji w każdej klatce, bo klipy nadpisują pozę kości. Skalowanie kości głowy
## prawie do zera zwija też wszystkie kości potomne (włosy, kapelusz, twarz, oczy, szczęka).

@export var bone_name: StringName = &"Head"
@export var hidden_scale: float = 0.0001

var _bone_idx: int = -1


func _process_modification() -> void:
	var skel := get_skeleton()
	if skel == null:
		return
	if _bone_idx < 0 or skel.get_bone_name(_bone_idx) != String(bone_name):
		_bone_idx = skel.find_bone(String(bone_name))
	if _bone_idx >= 0:
		skel.set_bone_pose_scale(_bone_idx, Vector3.ONE * hidden_scale)
