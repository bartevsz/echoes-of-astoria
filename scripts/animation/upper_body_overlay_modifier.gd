class_name UpperBodyOverlayModifier
extends SkeletonModifier3D

## Warstwa tułowia (22.12, system zachowań): nakłada klip „upper_body_only” (np. poprawianie ekwipunku,
## drapanie się, ciężki oddech) na pozę z lokomocji. Nogi i biodra zostają z klipu ruchu, więc postać
## może iść i jednocześnie wykonywać gest. Waga (influence) narasta i opada płynnie — ustawia ją
## CharacterAnimator, który też przesuwa czas klipu. Kości: wszystko poza nogami, biodrami i Root.

var anim: Animation = null
var time: float = 0.0
## Ścieżki ścieżek animacji → indeksy kości (liczone raz na klip).
var _tracks: PackedInt32Array = PackedInt32Array()
var _bones: PackedInt32Array = PackedInt32Array()
var _skipped_parts: Array[String] = ["UpperLeg", "LowerLeg", "Foot", "Toes", "Hips", "Root"]


func set_overlay(a: Animation) -> void:
	anim = a
	time = 0.0
	_tracks = PackedInt32Array()
	_bones = PackedInt32Array()
	var skel := get_skeleton()
	if a == null or skel == null:
		return
	for t in a.get_track_count():
		if a.track_get_type(t) != Animation.TYPE_ROTATION_3D:
			continue
		var tp := a.track_get_path(t)
		if tp.get_subname_count() == 0:
			continue
		var bone := String(tp.get_subname(0))
		var skip := false
		for part in _skipped_parts:
			if bone.contains(part):
				skip = true
				break
		if skip:
			continue
		var idx := skel.find_bone(bone)
		if idx >= 0:
			_tracks.append(t)
			_bones.append(idx)


func clear_overlay() -> void:
	anim = null
	_tracks = PackedInt32Array()
	_bones = PackedInt32Array()
	influence = 0.0
	active = false


func _process_modification() -> void:
	var skel := get_skeleton()
	if skel == null or anim == null or _tracks.is_empty():
		return
	var t := clampf(time, 0.0, anim.length)
	for i in _tracks.size():
		skel.set_bone_pose_rotation(_bones[i], anim.rotation_track_interpolate(_tracks[i], t))
