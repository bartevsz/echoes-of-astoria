class_name NameTag
extends Label3D

## Podpis z imieniem nad głową postaci: billboard o stałym rozmiarze na ekranie, trzyma się kości Head,
## zasłonięty ścianą znika (test głębi), zanika między FADE_FROM a FADE_TO metrów od kamery. Bez tła i świecenia.

const Style := preload("res://scripts/ui/hud_style.gd")
const COLOR := Color(0.96, 0.9, 0.72)
const FADE_FROM: float = 9.5
const FADE_TO: float = 12.0
## Odstęp dołu napisu od czubka głowy, kaptura albo fryzury [m].
const CLEARANCE: float = 0.26
## Gdy siatki nie da się zmierzyć: czubek głowy nad kością Head [m].
const DEFAULT_CROWN: float = 0.25

## Wymuszone ukrycie (np. kadr rozmowy).
var suppressed: bool = false:
	set(v):
		suppressed = v
		if v:
			visible = false

var _target: Node3D = null
var _skeleton: Skeleton3D = null
var _head: int = -1
var _crown: float = DEFAULT_CROWN


func _init() -> void:
	name = "NameTag"
	billboard = BaseMaterial3D.BILLBOARD_ENABLED
	fixed_size = true
	pixel_size = 0.00105
	font = Style.font()
	font_size = 44
	outline_size = 11
	vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	shaded = false
	double_sided = true
	no_depth_test = false
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	visible = false
	_set_alpha(0.0)
	process_priority = 10  # po animacji postaci


func follow(target: Node3D, label: String) -> void:
	_target = target
	text = label
	_skeleton = null
	_head = -1
	_crown = DEFAULT_CROWN
	if target == null:
		return
	var found := target.find_children("*", "Skeleton3D", true, false)
	if found.is_empty():
		return
	_skeleton = found[0] as Skeleton3D
	_head = _skeleton.find_bone("Head")
	if _head < 0:
		return
	var top := -INF
	for n: Node in _skeleton.get_children():
		var mi := n as MeshInstance3D
		if mi != null and mi.mesh != null and not mi.is_queued_for_deletion():
			top = maxf(top, mi.mesh.get_aabb().end.y)
	if top > -INF:
		_crown = maxf(top - _skeleton.get_bone_global_rest(_head).origin.y, 0.1)


## Widoczność 0..1 zależnie od odległości.
static func alpha_at(distance: float) -> float:
	return clampf((FADE_TO - distance) / (FADE_TO - FADE_FROM), 0.0, 1.0)


func _set_alpha(a: float) -> void:
	modulate = Color(COLOR, a)
	outline_modulate = Color(0.0, 0.0, 0.0, 0.85 * a)


func _process(_delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if suppressed or cam == null or not is_instance_valid(_target) or not _target.is_visible_in_tree():
		visible = false
		return
	var a := alpha_at(_target.global_position.distance_to(cam.global_position))
	visible = a > 0.0
	if not visible:
		return
	_set_alpha(a)
	var top := _target.global_position + Vector3.UP * 1.8
	if _skeleton != null and _head >= 0:
		var head := _skeleton.global_transform * _skeleton.get_bone_global_pose(_head)
		top = head.origin + Vector3.UP * _crown * _skeleton.global_basis.get_scale().y
	global_position = top + Vector3.UP * CLEARANCE
