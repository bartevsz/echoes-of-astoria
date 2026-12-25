class_name CaveGate
extends Node3D

## Wejście do jaskini na world_map (claude/enemies.md §6, wariant B). F przy wylocie: ściemnienie, wnętrze z osobnej
## sceny (wczytywane w tle, gdy gracz się zbliża), wrogowie na zewnątrz wstrzymani. F przy świetle dnia: powrót
## przed wylot. Pokonani w środku zostają pokonani do śmierci gracza; po śmierci świat odradza go na starcie.

signal entered
signal left

@export_file("*.tscn") var interior_path: String = "res://scenes/world/cave_ghuls.tscn"
## Miejsce wnętrza w świecie: daleko za mapą 200 x 200 m.
@export var interior_origin: Vector3 = Vector3(1000.0, 0.0, 1000.0)
@export var use_range: float = 3.4
@export var preload_range: float = 30.0

const FADE_SEC: float = 0.35
const ACTIVE_SETTINGS := {"director": {"activate_radius": 90.0, "despawn_radius": 120.0, "max_active": 16, "spawns_per_tick": 2, "pressure_min_engaged": 0}, "return_radius": 60.0}

var interior: Node3D = null
var cave: GhoulCave = null
var director: EnemyDirector = null
var inside: bool = false

var _world: WorldMapWorld = null
var _busy: bool = false
var _requested: bool = false
var _state: Dictionary = {}
var _hidden: Array[Node3D] = []
var _fade: ColorRect = null
var _prompt: Label = null


func _ready() -> void:
	var n := get_parent()
	while n != null and not n is WorldMapWorld:
		n = n.get_parent()
	_world = n as WorldMapWorld
	if _world == null:
		set_process(false)
		return
	_build_ui()
	_connect_player.call_deferred()


func _connect_player() -> void:
	if _world.player == null:
		return
	_world.player.interact_requested.connect(use)
	if _world.enemies != null:
		_world.enemies.player_respawned.connect(_on_player_respawned)


func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 8
	add_child(layer)
	_prompt = Label.new()
	_prompt.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_prompt.offset_left = -260.0
	_prompt.offset_right = 260.0
	_prompt.offset_top = -192.0
	_prompt.offset_bottom = -164.0
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.add_theme_font_size_override("font_size", 20)
	_prompt.add_theme_color_override("font_color", Color(0.96, 0.9, 0.72))
	_prompt.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_prompt.add_theme_constant_override("outline_size", 5)
	layer.add_child(_prompt)
	_fade = ColorRect.new()
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade.color = Color(0, 0, 0, 0)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_fade)


func _process(_delta: float) -> void:
	var p := _world.player
	if p == null:
		return
	if not inside and not _requested and p.global_position.distance_to(global_position) < preload_range:
		_requested = ResourceLoader.load_threaded_request(interior_path) == OK
	var text := ""
	if can_use():
		text = "F - wyjdź z jaskini" if inside else "F - wejdź do jaskini"
	_prompt.text = text


func exit_point() -> Vector3:
	return interior_origin + Vector3(0.0, 0.0, 1.0)


func can_use() -> bool:
	var p := _world.player
	if _busy or p == null or p.is_dead:
		return false
	var spot := exit_point() if inside else global_position
	var to := spot - p.global_position
	to.y = 0.0
	return to.length() <= use_range and (to.length() < 1.0 or to.normalized().dot(-p.global_basis.z) > 0.2)


func use() -> void:
	if not can_use():
		return
	_busy = true
	await _fade_to(1.0)
	if not _world.player.is_dead:  # cios mógł zabić w czasie ściemnienia
		if inside:
			leave()
		else:
			enter()
	await _fade_to(0.0)
	_busy = false


func _fade_to(alpha: float) -> void:
	var tw := create_tween()
	tw.tween_property(_fade, "color:a", alpha, FADE_SEC)
	await tw.finished


func enter() -> void:
	if inside:
		return
	var packed: PackedScene = null
	if _requested:
		packed = ResourceLoader.load_threaded_get(interior_path) as PackedScene
		_requested = false
	if packed == null:
		packed = load(interior_path) as PackedScene
	inside = true
	interior = packed.instantiate() as Node3D
	interior.position = interior_origin
	_world.add_child(interior)
	cave = interior.get_node("Jaskinia") as GhoulCave
	if _world.enemies != null:
		_world.enemies.set_suspended(true)
	# Światło słońca nie dociera pod ziemię.
	_hidden.clear()
	for n: Node in _world.find_children("*", "DirectionalLight3D", true, false):
		if (n as Node3D).visible:
			_hidden.append(n)
	if _world.sun_rays != null and _world.sun_rays.visible:
		_hidden.append(_world.sun_rays)
	for n in _hidden:
		n.visible = false
	var start := Vector3(-0.3, 0.0, 4.5) + interior_origin
	start.y = cave.ground_floor_at(start.x, start.z) + 0.15
	_teleport(start, PI)
	_start_director()
	entered.emit()


func _start_director() -> void:
	director = EnemyDirector.new()
	director.name = "RezyserJaskini"
	director.manages_player = false
	director.height_fn = func(x: float, z: float) -> float:
		var f := cave.ground_floor_at(x, z) if is_instance_valid(cave) else NAN
		return interior_origin.y - 8.0 if is_nan(f) else f
	interior.add_child(director)
	director.build(null, _world.player)
	# Nawigacja z trójkątów skały, nie z siatki wysokości.
	director.nav.height_fn = func(_x: float, _z: float) -> float: return -1000.0
	director.nav.fixed_center = interior_origin + Vector3(-15.0, 0.0, 30.0)
	director.nav.rebake_distance = INF
	director.load_layout(interior.get_node("Wrogowie") as EnemySpawns, ACTIVE_SETTINGS)
	director.apply_layout_state(_state)
	director.set_process_unhandled_input(false)  # klawisze kodów obsługuje reżyser świata
	director._ui.visible = false
	if _world.enemies != null:
		director.enemies_enabled = _world.enemies.enemies_enabled
	if _world.player.fpp_camera != null:
		director.tracked_camera = _world.player.fpp_camera.camera


func leave() -> void:
	if not inside:
		return
	_state = director.layout_state()
	_close()
	var back := get_node("Powrot") as Node3D
	_teleport(back.global_position + Vector3(0.0, 0.15, 0.0), back.global_rotation.y)
	left.emit()


## Świat już odrodził gracza na starcie: sprzątamy wnętrze i zapominamy pokonanych.
func _on_player_respawned() -> void:
	_state = {}
	if inside:
		_close()
		left.emit()


func _close() -> void:
	inside = false
	cave.release_camera()
	for n in _hidden:
		if is_instance_valid(n):
			n.visible = true
	_hidden.clear()
	interior.queue_free()
	interior = null
	cave = null
	director = null
	if _world.enemies != null:
		_world.enemies.set_suspended(false)


func _teleport(pos: Vector3, yaw: float) -> void:
	var p := _world.player
	p.global_position = pos
	p.velocity = Vector3.ZERO
	p.rotation.y = yaw
	p.reset_physics_interpolation()
