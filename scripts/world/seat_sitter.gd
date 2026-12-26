class_name SeatSitter
extends Node

## Komponent gracza: siadanie na punktach SeatPoint (klasztor Ala Sol). Klawisz akcji `interact` (F) w pobliżu
## siedziska: gracz przeskakuje na siedzisko, patrzy przed siebie (ołtarz), kamera FPP opada na ok. 1,15 m, ciało
## gra Sitting_Enter / Sitting_Idle (jeśli klipy są w bibliotece). Siedząc: bez ruchu i ataków; interact, skok albo
## ruch wstają (Sitting_Exit) i przywracają wysokość kamery. PlayerController tylko tworzy komponent i pyta is_seated().

signal seated_changed(seated: bool)

const CAMERA_EASE_SPEED: float = 7.0
const MIN_SEATED_TIME_S: float = 0.35
const PROMPT_REFRESH_S: float = 0.15

var player: PlayerController = null
var seat: Node3D = null
var camera_base_y: float = 1.56
var camera_y: float = 1.56

var _seated: bool = false
var _seated_time: float = 0.0
var _enter_left: float = 0.0
var _seats: Array[Node3D] = []
var _seats_age: float = 999.0
var _prompt: Label = null
var _prompt_timer: float = 0.0


func _ready() -> void:
	player = get_parent() as PlayerController
	if player == null:
		return
	if player.fpp_camera != null:
		camera_base_y = player.fpp_camera.position.y
		camera_y = camera_base_y
	player.interact_requested.connect(try_sit)
	_build_prompt()


func is_seated() -> bool:
	return _seated


func _build_prompt() -> void:
	var layer := CanvasLayer.new()
	layer.name = "SeatPromptLayer"
	_prompt = Label.new()
	_prompt.name = "SeatPrompt"
	_prompt.visible = false
	_prompt.add_theme_font_size_override("font_size", 20)
	_prompt.add_theme_color_override("font_color", Color(0.96, 0.9, 0.72))
	_prompt.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_prompt.add_theme_constant_override("outline_size", 5)
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_prompt.offset_left = -260.0
	_prompt.offset_right = 260.0
	_prompt.offset_top = -170.0
	_prompt.offset_bottom = -140.0
	layer.add_child(_prompt)
	add_child(layer)


func _seat_list() -> Array[Node3D]:
	if _seats_age > 2.0 or _seats.is_empty():
		_seats = SeatPoint.collect(get_tree())
		_seats_age = 0.0
	return _seats


func _eye_and_forward() -> Array:
	var eye := player.global_position + Vector3(0.0, 1.48, 0.0)
	var fwd := -player.global_basis.z
	if player.fpp_camera != null and player.fpp_camera.camera != null and player.fpp_camera.camera.is_inside_tree():
		eye = player.fpp_camera.camera.global_position
		fwd = -player.fpp_camera.camera.global_basis.z
	return [eye, fwd]


func find_seat_in_reach() -> Node3D:
	if player == null or not player.is_inside_tree():
		return null
	var ef := _eye_and_forward()
	return SeatPoint.find_best(_seat_list(), player.global_position, ef[0], ef[1], null,
			player.get_world_3d().direct_space_state, [player.get_rid()])


## Siada na najbliższym siedzisku w zasięgu (wywoływane sygnałem interact_requested).
func try_sit() -> bool:
	if _seated or player == null or player.is_dead or not player.is_inside_tree():
		return false
	if player.locomotion.is_evading():
		return false
	var wc := player.weapon_controller
	if wc != null and wc.has_method("find_pickup_target") and wc.call("find_pickup_target") != null:
		return false  # F podnosi broń ze stojaka — pierwszeństwo
	var s := find_seat_in_reach()
	if s == null:
		return false
	seat = s
	_seated = true
	_seated_time = 0.0
	player.velocity = Vector3.ZERO
	player.global_position = SeatPoint.floor_position(s)
	var f := SeatPoint.facing(s)
	player.rotation.y = atan2(-f.x, -f.z)
	if player.fpp_camera != null:
		player.fpp_camera.pitch = 0.0
		player.fpp_camera.rotation.x = 0.0
	if player.weapon_controller != null and player.weapon_controller.has_method("interrupt_attack"):
		player.weapon_controller.call("interrupt_attack")
	var anim := player.body_animator
	if anim != null:
		anim.cancel_action_clip(true)
		_enter_left = anim.play_action_clip("Sitting_Enter", 1.0, false, CharacterAnimator.P_EVADE)
		if _enter_left <= 0.0:
			anim.play_action_clip("Sitting_Idle", 1.0, false, CharacterAnimator.P_EVADE, true)
	seated_changed.emit(true)
	return true


## Wstaje na wolne miejsce obok ławy. Zwraca false, gdy nie ma gdzie stanąć (zostaje na siedzisku).
func stand_up() -> bool:
	if not _seated or player == null:
		return false
	var space := player.get_world_3d().direct_space_state
	var spot := SeatPoint.find_stand_spot(seat, space, [player.get_rid()])
	if spot == Vector3.INF:
		return false
	player.global_position = spot
	player.velocity = Vector3.ZERO
	_seated = false
	seat = null
	var anim := player.body_animator
	if anim != null:
		anim.cancel_action_clip(true)
		var exit_len := anim.play_action_clip("Sitting_Exit", 1.0, false, CharacterAnimator.P_EVADE)
		if exit_len > 0.0:
			var tm := get_tree().create_timer(exit_len, false)
			tm.timeout.connect(func() -> void:
				if not _seated and anim != null and is_instance_valid(anim):
					anim.cancel_action_clip(true)
			)
	seated_changed.emit(false)
	return true


## Co klatkę fizyki gracza: wygładza wysokość kamery i liczy czas siedzenia.
func _physics_process(delta: float) -> void:
	if player == null or player.fpp_camera == null:
		return
	var target := SeatPoint.EYE_HEIGHT_M if _seated else camera_base_y
	if absf(camera_y - target) > 0.0005:
		camera_y = lerpf(camera_y, target, 1.0 - exp(-CAMERA_EASE_SPEED * delta))
		if absf(camera_y - target) < 0.002:
			camera_y = target
		player.fpp_camera.position.y = camera_y
	if _seated:
		_seated_time += delta
		if _enter_left > 0.0:
			_enter_left -= delta
			if _enter_left <= 0.0 and player.body_animator != null:
				player.body_animator.play_action_clip("Sitting_Idle", 1.0, false, CharacterAnimator.P_EVADE, true)
	_seats_age += delta


## Wołane przez PlayerController w każdej klatce fizyki, gdy gracz siedzi.
func tick_seated(move_in: Vector2) -> void:
	if not _seated or _seated_time < MIN_SEATED_TIME_S:
		return
	var ci := player.combat_input
	if ci.just_pressed(&"interact") or ci.just_pressed(&"jump") or move_in.length() > 0.3:
		stand_up()


func _process(delta: float) -> void:
	if _prompt == null or player == null or player.team_group != &"player":
		return
	_prompt_timer -= delta
	if _prompt_timer > 0.0:
		return
	_prompt_timer = PROMPT_REFRESH_S
	if _seated:
		_prompt.text = "F — wstań"
		_prompt.visible = true
	elif not player.is_dead and find_seat_in_reach() != null:
		_prompt.text = "F — usiądź"
		_prompt.visible = true
	else:
		_prompt.visible = false
