class_name NpcActor
extends Node3D

signal footstep_played(surface: StringName, variant: int)

## NPC tłumu do testu wydajności: model grywalnej postaci (manekin) z własnym AnimationPlayer
## i prostą maszyną zachowań (spacer, rozmowa, siedzenie, praca, taniec, pochodnia, sparing, czary).
## Nie ma własnego _process: aktualizuje go NpcStressTest.tick(), żeby koszt był mierzalny w jednym miejscu.
## Klipy grane są bez zmiany loop_mode (zasoby Animation są współdzielone z graczem) — pętle robimy ręcznie.

enum Behavior { WANDER, TALK, SIT, WORK, DANCE, TORCH, SPAR, SPELL, CROUCH }

const BEHAVIOR_NAMES := ["spacer", "rozmowa", "siedzenie", "praca", "taniec", "pochodnia", "sparing", "czar", "skradanie"]
## Klipy na zachowanie: [klip główny (pętla), klip wejścia (opcjonalny), klip wyjścia (opcjonalny)].
const LOOP_CLIPS := {
	Behavior.TALK: ["Idle_Talking", "Idle"],
	Behavior.WORK: ["Fixing_Kneeling", "PickUp_Table", "Interact", "Push"],
	Behavior.DANCE: ["Dance"],
	Behavior.TORCH: ["Idle_Torch"],
	Behavior.SPAR: ["Sword_Attack", "Sword1H_Light_01", "Sword1H_Light_03", "TwoHand_Light_02", "Axe_Light_01", "Punch_Jab", "Punch_Cross", "Sword_Idle"],
	Behavior.SPELL: ["Spell_Simple_Idle", "Spell_Simple_Shoot"],
}
const WALK_CLIPS := [["Walk", 1.35], ["Walk_Formal", 1.2], ["Jog_Fwd", 3.0]]
const CROUCH_CLIP := ["Crouch_Fwd", 1.0]
const BLEND := 0.25
## Znormalizowane fazy zetknięcia stóp z podłożem w cyklu chodu/biegu (lewa i prawa stopa).
const FOOTFALL_PHASES: Array[float] = [0.22, 0.72]

## Wagi losowania zachowań (kolejność jak w Behavior). Wioski podają własne (np. bez czarów — magia poza zakresem).
var behavior_weights: Array = [30, 18, 10, 12, 4, 6, 10, 4, 6]
## Opcjonalnie: wysokość gruntu w świecie, Callable(x: float, z: float) -> float. Puste = płaski grunt y = 0.
var ground_height: Callable = Callable()
## Strefa wokół środka, której NPC unika (np. studnia na placu) [m].
var avoid_center_radius: float = 0.0
## Przestrzenne kroki 3D (włączane dla mieszkańców wiosek; wyłączone w testach tłumu).
var footsteps_enabled: bool = false
var footstep_max_distance: float = WorldSFX.NPC_MAX_DISTANCE
var footstep_count: int = 0
var last_footstep_surface: StringName = &""
var last_footstep_variant: int = -1
var last_footstep_volume_db: float = -80.0

var anim: AnimationPlayer = null
var behavior: Behavior = Behavior.TALK
var arena_radius: float = 20.0
var rng := RandomNumberGenerator.new()

var _time_left: float = 0.0
var _target: Vector3 = Vector3.ZERO
var _speed: float = 0.0
var _move_clip: String = ""
var _loop_pool: Array = []
var _sit_phase: int = 0
var _step_player_3d: AudioStreamPlayer3D = null
var _recent_steps: Dictionary = {}  # StringName -> Array[int]
var _prev_anim_phase: float = -1.0
var _prev_anim_name: String = ""
var _before_talk: Dictionary = {}  # zajęcie przerwane rozmową


func setup(model: PackedScene, seed_value: int, radius: float) -> void:
	rng.seed = seed_value
	arena_radius = radius
	var rig := model.instantiate() as Node3D
	rig.name = "Rig"
	add_child(rig)
	anim = rig.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
	rotation.y = rng.randf() * TAU
	_pick_behavior()


## Rozmowa z graczem: postać staje w miejscu w klipie `clip`; end_talk() przywraca przerwane zajęcie.
func begin_talk(clip: String = "Idle") -> void:
	if _before_talk.is_empty():
		_before_talk = {"behavior": behavior, "pool": _loop_pool.duplicate()}
	behavior = Behavior.TALK
	play_loop(clip)


## Zapętla wskazany klip w zachowaniach stacjonarnych (np. rozmowa).
func play_loop(clip: String) -> void:
	_loop_pool = [clip]
	_play(clip, true)


func is_in_talk() -> bool:
	return not _before_talk.is_empty()


func end_talk() -> void:
	if _before_talk.is_empty():
		return
	behavior = _before_talk["behavior"]
	_loop_pool = _before_talk["pool"]
	_before_talk = {}
	match behavior:
		Behavior.WANDER, Behavior.CROUCH:
			_play(_resume_move_clip(), true)
		Behavior.SIT:
			_sit_phase = 0
			_play("Sitting_Enter", false)
		_:
			if not _loop_pool.is_empty():
				_play(_loop_pool[0], true)


func _resume_move_clip() -> String:
	return _move_clip


func behavior_name() -> String:
	return BEHAVIOR_NAMES[behavior]


## Dalej niż LOD_DISTANCE od kamery zachowanie i animacja liczone co LOD_STEP zamiast co klatkę.
const LOD_DISTANCE: float = 40.0
const LOD_STEP: float = 0.1
var _lod_time: float = 0.0


func tick_lod(delta: float, camera_pos: Vector3) -> void:
	var far := camera_pos.is_finite() and global_position.distance_squared_to(camera_pos) > LOD_DISTANCE * LOD_DISTANCE
	# Tryb ustawiany raz: przełączanie w grze kasowało pamięć ścieżek animacji i przycinało.
	if anim.callback_mode_process != AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL:
		anim.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	if not far:
		_lod_time = 0.0
		tick(delta, camera_pos)
		anim.advance(delta)
		return
	_lod_time += delta
	if _lod_time < LOD_STEP:
		return
	tick(_lod_time, camera_pos)
	anim.advance(_lod_time)
	_lod_time = 0.0


func tick(delta: float, listener_pos: Vector3 = Vector3.INF) -> void:
	_time_left -= delta
	match behavior:
		Behavior.WANDER, Behavior.CROUCH:
			_tick_move(delta, listener_pos)
		Behavior.SIT:
			_prev_anim_phase = -1.0
			_tick_sit()
		_:
			_prev_anim_phase = -1.0
			if not anim.is_playing():
				_play(_loop_pool[rng.randi() % _loop_pool.size()], true)
	if _time_left <= 0.0 and behavior != Behavior.SIT:
		_pick_behavior()


func _pick_behavior() -> void:
	snap_to_ground()
	# Wagi: większość spaceruje i rozmawia, rzadziej taniec czy czary (realistyczny plac).
	var weights := behavior_weights
	var total := 0
	for w: int in weights:
		total += w
	var roll := rng.randi() % total
	var idx := 0
	while roll >= weights[idx]:
		roll -= weights[idx]
		idx += 1
	behavior = idx as Behavior
	_time_left = rng.randf_range(5.0, 14.0)
	match behavior:
		Behavior.WANDER:
			var w: Array = WALK_CLIPS[rng.randi() % WALK_CLIPS.size()]
			_move_clip = w[0]
			_speed = float(w[1]) * rng.randf_range(0.9, 1.1)
			_new_target()
			_play(_move_clip, true)
		Behavior.CROUCH:
			_move_clip = CROUCH_CLIP[0]
			_speed = float(CROUCH_CLIP[1])
			_new_target()
			_play(_move_clip, true)
		Behavior.SIT:
			_sit_phase = 0
			_play("Sitting_Enter", false)
		_:
			_loop_pool = LOOP_CLIPS[behavior]
			_play(_loop_pool[rng.randi() % _loop_pool.size()], true)


func _tick_move(delta: float, listener_pos: Vector3 = Vector3.INF) -> void:
	var to := _target - position
	to.y = 0.0
	if to.length() < 0.6:
		_new_target()
		return
	var dir := to.normalized()
	var want_yaw := atan2(dir.x, dir.z)
	rotation.y = lerp_angle(rotation.y, want_yaw, 1.0 - exp(-5.0 * delta))
	var fwd := Vector3(sin(rotation.y), 0.0, cos(rotation.y))
	position += fwd * _speed * delta
	snap_to_ground()
	if not anim.is_playing():
		_play(_move_clip, false)
	if footsteps_enabled:
		_update_footstep_sync(listener_pos)


func _update_footstep_sync(listener_pos: Vector3) -> void:
	if anim == null or not anim.is_playing() or anim.current_animation_length <= 0.05:
		_prev_anim_phase = -1.0
		return
	var cur_name := String(anim.current_animation)
	var phase := clampf(anim.current_animation_position / anim.current_animation_length, 0.0, 1.0)
	if cur_name != _prev_anim_name or _prev_anim_phase < 0.0:
		_prev_anim_name = cur_name
		_prev_anim_phase = phase
		return
	var prev := _prev_anim_phase
	_prev_anim_phase = phase
	var crossed := false
	for mark: float in FOOTFALL_PHASES:
		if (prev < mark and phase >= mark) or (phase < prev and (prev < mark or phase >= mark)):
			crossed = true
			break
	if not crossed:
		return
	if listener_pos.is_finite():
		var max_d2 := footstep_max_distance * footstep_max_distance
		if global_position.distance_squared_to(listener_pos) > max_d2:
			return
	if _step_player_3d == null:
		_step_player_3d = AudioStreamPlayer3D.new()
		_step_player_3d.name = "NpcFootstepSFX"
		_step_player_3d.position = Vector3(0.0, 0.12, 0.0)
		WorldSFX.configure_npc_player_3d(_step_player_3d)
		add_child(_step_player_3d)
	var gait := &"walk"
	if behavior == Behavior.CROUCH:
		gait = &"crouch"
	elif _move_clip == "Jog_Fwd":
		gait = &"run"
	var surf := WorldSFX.detect_surface_static(global_position)
	if not _recent_steps.has(surf):
		var arr: Array[int] = []
		_recent_steps[surf] = arr
	var res := WorldSFX.play_3d_footstep(_step_player_3d, global_position, gait, _recent_steps[surf] as Array[int], rng)
	footstep_count += 1
	last_footstep_surface = res["surface"] as StringName
	last_footstep_variant = int(res["variant"])
	last_footstep_volume_db = float(res["volume_db"])
	footstep_played.emit(last_footstep_surface, last_footstep_variant)


func _tick_sit() -> void:
	if anim.is_playing():
		return
	match _sit_phase:
		0:
			_sit_phase = 1
			_play("Sitting_Idle" if rng.randf() < 0.5 else "Sitting_Talking", false)
		1:
			if _time_left > 0.0:
				_play(String(anim.current_animation) if not anim.current_animation.is_empty() else "Sitting_Idle", false)
			else:
				_sit_phase = 2
				_play("Sitting_Exit", false)
		_:
			_pick_behavior()


## Ustawia NPC na gruncie (gdy podano ground_height); pozycja jest lokalna względem rodzica.
func snap_to_ground() -> void:
	if not ground_height.is_valid() or not is_inside_tree():
		return
	var parent_3d := get_parent_node_3d()
	var origin := parent_3d.global_position if parent_3d != null else Vector3.ZERO
	position.y = float(ground_height.call(origin.x + position.x, origin.z + position.z)) - origin.y


func _new_target() -> void:
	var a := rng.randf() * TAU
	var r := lerpf(avoid_center_radius, arena_radius, sqrt(rng.randf()))
	_target = Vector3(cos(a) * r, 0.0, sin(a) * r)


## Odtwarza klip z przenikaniem; desync: losowa prędkość i (dla pętli) losowy punkt startu.
func _play(clip: String, random_offset: bool) -> void:
	if not anim.has_animation(clip):
		clip = "Idle"
	anim.play(clip, BLEND, rng.randf_range(0.9, 1.1))
	if random_offset:
		var length := anim.get_animation(clip).length
		anim.seek(rng.randf() * length * 0.8, false)
