class_name EvadeClips
extends RefCounted

## Uskok (unik) z odbiciem jedną nogą i lądowaniem na drugiej (uwaga G4). Klipy z assets/models/evade_clips.glb
## (generator: assets/blender/generate_evade_clips.py) są liczone pod krzywą LocomotionState.evade_speed_at, więc stopy
## na ziemi się nie ślizgają. Z klipu pochodzą nogi, biodra i pochylenie tułowia; barki, ramiona i dłonie trzymają
## postawę broni, więc garda jest właściwa dla każdej broni w widoku z oczu i z zewnątrz.
## Klipy warstwowe „<uskok>+<postawa>” powstają raz, przy pierwszej postaci (biblioteka jest wspólna).

const SCENE_PATH := "res://assets/models/evade_clips.glb"
## Czas klipu [s], w którym kapsuła dojeżdża do celu; reszta klipu to dostawienie nogi i powrót do gardy.
const MOVE_SEC: float = 0.5
const PUSH_SEC: float = 6.0 / 60.0
const LAND_SEC: float = 21.0 / 60.0
const STEP_SEC: float = 1.0 / 60.0
const CLIPS: Dictionary = {
	&"right/L": "Dodge_Right_PushL",
	&"left/R": "Dodge_Left_PushR",
	&"forward/L": "Dodge_Fwd_PushL",
	&"forward/R": "Dodge_Fwd_PushR",
	&"backward/L": "Dodge_Back_PushL",
	&"backward/R": "Dodge_Back_PushR",
}
## Kości prowadzone obrotem tułowia z klipu (od bioder w górę); dalsze biorą obrót lokalny z postawy broni.
const TRUNK: Array[String] = ["Spine", "Chest", "UpperChest", "Neck", "Head"]
## Boczna składowa ruchu, od której skos (W+D, S+A…) wybiera nogę odbicia.
const DIAGONAL_MIN: float = 0.3
## Różnica wysokości stóp [m], od której widać, na której nodze stoi postać w kroku.
const STANCE_MIN: float = 0.03


## Noga odbicia: „L” albo „R”. W bok zawsze noga przeciwna do kierunku; w przód i w tył przy skosie tak samo,
## w kroku noga stojąca na ziemi, w miejscu na przemian. chained = poprzedni uskok jeszcze trwa (odbija noga, na której wylądował).
static func push_foot(dir: StringName, lateral: float, left_y: float, right_y: float, last: String, chained: bool) -> String:
	if dir == &"right":
		return "L"
	if dir == &"left":
		return "R"
	if absf(lateral) >= DIAGONAL_MIN:
		return "L" if lateral > 0.0 else "R"
	if not chained and absf(left_y - right_y) >= STANCE_MIN:
		return "L" if left_y < right_y else "R"
	return "R" if last == "L" else "L"


static func clip_name(dir: StringName, push: String) -> String:
	return String(CLIPS.get(StringName("%s/%s" % [dir, push]), ""))


## Dodaje klipy uskoku i ich wersje dla postaw broni do wspólnej biblioteki.
static func prebuild(animator: CharacterAnimator) -> void:
	var lib := animator.anim_player.get_animation_library(&"")
	var skel := animator.skeleton
	if lib == null or skel == null or not ResourceLoader.exists(SCENE_PATH):
		push_error("EvadeClips: brak %s" % SCENE_PATH)
		return
	var inst := (load(SCENE_PATH) as PackedScene).instantiate()
	var found := inst.find_children("*", "AnimationPlayer", true, false)
	if found.is_empty():
		inst.free()
		return
	var src := found[0] as AnimationPlayer
	var weapons: Dictionary = animator.anim_map.get("weapons", {})
	for base: String in CLIPS.values():
		if not src.has_animation(base):
			push_error("EvadeClips: brak klipu %s" % base)
			continue
		var clip := src.get_animation(base).duplicate(true) as Animation
		clip.loop_mode = Animation.LOOP_NONE
		if not lib.has_animation(base):
			lib.add_animation(base, clip)
		var lean := _trunk_motion(skel, clip)
		for weapon_id: String in weapons:
			for key: String in ["idle_clip", "tpp_idle_clip"]:
				var idle := String((weapons[weapon_id] as Dictionary).get(key, ""))
				var name := "%s+%s" % [base, idle]
				if animator.has_clip(idle) and not lib.has_animation(name):
					lib.add_animation(name, _layer(skel, clip, animator.anim_player.get_animation(idle), lean))
	inst.free()


static func _track(anim: Animation, bone: String, type: int) -> int:
	return anim.find_track(NodePath("%%GeneralSkeleton:%s" % bone), type)


static func _rot(skel: Skeleton3D, anim: Animation, bone: int, t: float) -> Quaternion:
	var k := _track(anim, skel.get_bone_name(bone), Animation.TYPE_ROTATION_3D)
	return anim.rotation_track_interpolate(k, t) if k >= 0 else skel.get_bone_rest(bone).basis.get_rotation_quaternion()


## Obrót kości w układzie szkieletu (łańcuch od korzenia).
static func _global_rot(skel: Skeleton3D, anim: Animation, bone: int, t: float) -> Quaternion:
	var q := _rot(skel, anim, bone, t)
	var parent := skel.get_bone_parent(bone)
	return _global_rot(skel, anim, parent, t) * q if parent >= 0 else q


## Ruch tułowia z klipu uskoku: dla bioder pełny obrót, dla kości tułowia zmiana obrotu względem początku klipu.
static func _trunk_motion(skel: Skeleton3D, clip: Animation) -> Dictionary:
	var frames := int(round(clip.length / STEP_SEC)) + 1
	var out := {"frames": frames, "hips": []}
	var hips := skel.find_bone("Hips")
	for f in frames:
		(out["hips"] as Array).append(_global_rot(skel, clip, hips, f * STEP_SEC))
	for name in TRUNK:
		var bone := skel.find_bone(name)
		var first := _global_rot(skel, clip, bone, 0.0).inverse()
		var list: Array = []
		for f in frames:
			list.append(_global_rot(skel, clip, bone, f * STEP_SEC) * first)
		out[name] = list
	return out


static func _layer(skel: Skeleton3D, clip: Animation, idle: Animation, lean: Dictionary) -> Animation:
	var out := clip.duplicate(true) as Animation
	for t in range(out.get_track_count() - 1, -1, -1):
		var path := out.track_get_path(t)
		var bone := String(path.get_subname(0)) if path.get_subname_count() > 0 else ""
		if bone != "Hips" and not _is_leg(bone):
			out.remove_track(t)
	# Postawa z oczu ma tułów wysunięty pod kamerę: całe ciało (z nogami) jedzie z tym samym przesunięciem.
	var hip_idle := _track(idle, "Hips", Animation.TYPE_POSITION_3D)
	var hip_out := _track(out, "Hips", Animation.TYPE_POSITION_3D)
	if hip_idle >= 0 and hip_out >= 0:
		var shift := idle.position_track_interpolate(hip_idle, 0.0) - out.position_track_interpolate(hip_out, 0.0)
		shift.y = 0.0
		for k in out.track_get_key_count(hip_out):
			out.track_set_key_value(hip_out, k, (out.track_get_key_value(hip_out, k) as Vector3) + shift)
	# Kości postawy: jeden klucz (poza z początku klipu postawy), tułów: klucz na klatkę.
	for t in idle.get_track_count():
		var path := idle.track_get_path(t)
		var bone := String(path.get_subname(0)) if path.get_subname_count() > 0 else ""
		if bone.is_empty() or bone == "Hips" or _is_leg(bone):
			continue
		var type := idle.track_get_type(t)
		if type == Animation.TYPE_ROTATION_3D and bone in TRUNK:
			continue
		var nt := out.add_track(type)
		out.track_set_path(nt, path)
		match type:
			Animation.TYPE_ROTATION_3D:
				out.rotation_track_insert_key(nt, 0.0, idle.rotation_track_interpolate(t, 0.0))
			Animation.TYPE_POSITION_3D:
				out.position_track_insert_key(nt, 0.0, idle.position_track_interpolate(t, 0.0))
			Animation.TYPE_SCALE_3D:
				out.scale_track_insert_key(nt, 0.0, idle.scale_track_interpolate(t, 0.0))
	var frames: int = lean["frames"]
	var parent_rot: Array = lean["hips"]
	for name in TRUNK:
		var bone := skel.find_bone(name)
		var base := _global_rot(skel, idle, bone, 0.0)
		var nt := out.add_track(Animation.TYPE_ROTATION_3D)
		out.track_set_path(nt, NodePath("%%GeneralSkeleton:%s" % name))
		var here: Array = []
		for f in frames:
			var g: Quaternion = ((lean[name] as Array)[f] as Quaternion) * base
			here.append(g)
			out.rotation_track_insert_key(nt, f * STEP_SEC, ((parent_rot[f] as Quaternion).inverse() * g).normalized())
		parent_rot = here
	return out


static func _is_leg(bone: String) -> bool:
	for part in CharacterAnimator.LOWER_BODY_BONE_PARTS:
		if bone.contains(part):
			return true
	return false
