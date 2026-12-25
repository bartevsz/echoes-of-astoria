class_name PlayerBodyView
extends Node

## Głowa gracza (decyzja użytkownika 23.12, B160): niewidoczna w FPP, ale obecna w cieniu i widoczna po śmierci.
## Widoczne siatki zostają na szkielecie z HeadHiderModifier (szyja i głowa zwinięte, jak dotąd) i nie rzucają
## cienia. Cień rzuca kopia siatek na osobnym szkielecie, który co klatkę przejmuje tę samą pozę z pełną szyją
## i głową (SHADOWS_ONLY, kamera jej nie rysuje). Po śmierci: klip upadku, kamera odsuwa się od ciała,
## HeadHider wyłączony; po ożywieniu wszystko wraca. Tylko gracz FPP, przeciwnicy i NPC bez zmian.

const ViewModel := preload("res://scripts/combat/viewmodel.gd")
const BLEND_SEC: float = 0.9
## Od tej części przejścia kamera jest już poza głową i można ją odsłonić.
const HEAD_SHOW_AT: float = 0.3
const DISTANCE: float = 2.6
const HEIGHT: float = 1.6

var animator: CharacterAnimator = null
var shadow_skeleton: Skeleton3D = null

var _player: PlayerController = null
var _hider: HeadHiderModifier = null
var _hidden_bone: int = -1
var _dead: bool = false
var _t: float = 0.0
var _dir: Vector3 = Vector3.BACK
var _camera_home: Transform3D
var _from: Transform3D


func _ready() -> void:
	_player = animator.get_parent() as PlayerController
	var skel := animator.skeleton
	_hider = skel.get_node_or_null("HeadHider") as HeadHiderModifier
	if _hider == null:
		return
	_hidden_bone = skel.find_bone(String(_hider.bone_name))
	_build_shadow(skel)
	skel.skeleton_updated.connect(_copy_pose)


func _build_shadow(skel: Skeleton3D) -> void:
	shadow_skeleton = Skeleton3D.new()
	shadow_skeleton.name = "ShadowSkeleton"
	for i in skel.get_bone_count():
		shadow_skeleton.add_bone(skel.get_bone_name(i))
	for i in skel.get_bone_count():
		shadow_skeleton.set_bone_parent(i, skel.get_bone_parent(i))
		shadow_skeleton.set_bone_rest(i, skel.get_bone_rest(i))
	shadow_skeleton.reset_bone_poses()
	shadow_skeleton.motion_scale = skel.motion_scale
	shadow_skeleton.transform = skel.transform
	skel.get_parent().add_child(shadow_skeleton)
	var plain := StandardMaterial3D.new()
	for n in skel.get_children():
		var src := n as MeshInstance3D
		if src == null:
			continue
		var mi := MeshInstance3D.new()
		mi.name = String(src.name) + "Shadow"
		mi.mesh = src.mesh
		mi.skin = src.skin
		mi.layers = src.layers
		mi.material_override = plain
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		shadow_skeleton.add_child(mi)
		mi.skeleton = NodePath("..")
		src.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## W sygnale skeleton_updated poza zawiera wynik modyfikatorów (blok, kusza, przejścia).
func _copy_pose() -> void:
	var skel := animator.skeleton
	for i in skel.get_bone_count():
		shadow_skeleton.set_bone_pose_position(i, skel.get_bone_pose_position(i))
		shadow_skeleton.set_bone_pose_rotation(i, skel.get_bone_pose_rotation(i))
		shadow_skeleton.set_bone_pose_scale(i, Vector3.ONE if i == _hidden_bone else skel.get_bone_pose_scale(i))


func _process(delta: float) -> void:
	if _player == null or _player.fpp_camera == null or _player.fpp_camera.camera == null:
		return
	var camera := _player.fpp_camera.camera
	if _player.is_dead != _dead:
		_dead = _player.is_dead
		if _dead:
			_enter_death(camera)
		else:
			_leave_death(camera)
	if not _dead:
		return
	_t = minf(_t + delta / BLEND_SEC, 1.0)
	if _hider != null and _t >= HEAD_SHOW_AT:
		_hider.active = false
	var target := _focus()
	var to := Transform3D(Basis.IDENTITY, _clear_position(target, _dir)).looking_at(target, Vector3.UP)
	camera.global_transform = _from.interpolate_with(to, smoothstep(0.0, 1.0, _t))


func _enter_death(camera: Camera3D) -> void:
	_t = 0.0
	_camera_home = camera.transform
	_from = camera.global_transform
	animator.play_death(Vector2(0.0, -1.0), true)
	ViewModel.set_weapons_clipped(false)
	# Za plecami i trochę z boku; przy ścianie wybieramy stronę z wyraźnie większym wolnym miejscem.
	var back := _player.global_basis.z.rotated(Vector3.UP, 0.5)
	var target := _focus()
	var best := -1.0
	for yaw: float in [0.0, -1.0, 1.6, -2.6, PI]:
		var dir := back.rotated(Vector3.UP, yaw)
		var room := _clear_position(target, dir).distance_to(target)
		if room > best + 0.3:
			best = room
			_dir = dir


func _leave_death(camera: Camera3D) -> void:
	camera.transform = _camera_home
	ViewModel.set_weapons_clipped(true)
	if _hider != null:
		_hider.active = true


func _focus() -> Vector3:
	var skel := animator.skeleton
	var hips := skel.find_bone("Hips")
	if hips < 0:
		return _player.global_position + Vector3(0.0, 0.5, 0.0)
	return skel.global_transform * skel.get_bone_global_pose(hips).origin


func _clear_position(target: Vector3, dir: Vector3) -> Vector3:
	var desired := target + dir.normalized() * DISTANCE + Vector3.UP * HEIGHT
	var query := PhysicsRayQueryParameters3D.create(target + Vector3.UP * 0.3, desired, _player.collision_mask,
			[_player.get_rid()])
	var hit := _player.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return desired
	return (hit["position"] as Vector3).move_toward(target, 0.25)
