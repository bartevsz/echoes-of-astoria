class_name NpcStressTest
extends Node3D

## Test wydajności tłumu NPC: wiele animowanych postaci (model grywalnej postaci) z różnymi zachowaniami.
## Sterowanie (akcje InputMap): npc_dodaj (+ / =), npc_usun (-), npc_auto (P) — automatyczny ramp.
## Ramp: co `ramp_step_seconds` dodaje `step` NPC-ów; po rozgrzewce zbiera czasy klatek i zapisuje CSV
## do user://npc_benchmark_<czas>.csv (ścieżka w konsoli). Z linii poleceń:
##   godot --path . res://scenes/world/npc_stress_test.tscn -- --npc-ramp=25,50,100,200,400
## uruchamia ramp z tymi liczbami NPC i kończy grę po ostatnim kroku.

signal sample_recorded(row: Dictionary)
signal ramp_finished(csv_path: String)

const MODEL_PATH := "res://assets/models/character_rig_clips.glb"
const CSV_HEADER := "npc,fps_avg,frame_ms_avg,frame_ms_p95,frame_ms_max,process_ms,physics_ms,npc_tick_ms,draw_calls,objects,primitives"

@export var initial_count: int = 25
@export var step: int = 25
@export var max_count: int = 2000
## Gęstość tłumu: promień placu rośnie z pierwiastkiem liczby NPC.
@export var area_per_npc_m2: float = 9.0
@export var ramp_step_seconds: float = 6.0
@export var ramp_warmup_seconds: float = 2.0
@export var orbit_camera: bool = true

var actors: Array[NpcActor] = []
var model: PackedScene = null
var last_tick_usec: int = 0
var ramp_active: bool = false
var ramp_counts: Array[int] = []
var ramp_rows: Array[Dictionary] = []
var quit_after_ramp: bool = false

var _seed_counter: int = 1
var _ramp_index: int = 0
var _ramp_timer: float = 0.0
var _frame_samples: PackedFloat32Array = PackedFloat32Array()
var _process_samples: PackedFloat32Array = PackedFloat32Array()
var _physics_samples: PackedFloat32Array = PackedFloat32Array()
var _tick_samples: PackedFloat32Array = PackedFloat32Array()
var _cam_angle: float = 0.0

@onready var crowd_root: Node3D = $Crowd
@onready var camera: Camera3D = $Camera3D
@onready var hud_label: Label = $HUD/Stats


func _ready() -> void:
	model = load(MODEL_PATH) as PackedScene
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--npc-ramp="):
			var counts: Array[int] = []
			for part in arg.trim_prefix("--npc-ramp=").split(","):
				if part.is_valid_int():
					counts.append(int(part))
			start_ramp(counts)
			quit_after_ramp = true
	if not ramp_active:
		set_count(initial_count)


func arena_radius() -> float:
	return maxf(8.0, sqrt(float(maxi(actors.size(), 1)) * area_per_npc_m2 / PI))


func set_count(n: int) -> void:
	n = clampi(n, 0, max_count)
	while actors.size() > n:
		var a: NpcActor = actors.pop_back()
		a.queue_free()
	var radius := sqrt(float(maxi(n, 1)) * area_per_npc_m2 / PI)
	while actors.size() < n:
		var a := NpcActor.new()
		a.name = "Npc%04d" % _seed_counter
		crowd_root.add_child(a)
		a.setup(model, _seed_counter * 7919, maxf(radius, 8.0))
		var ang := float(_seed_counter) * 2.39996  # złoty kąt: równomierny rozkład startowy
		var r := sqrt(float(actors.size()) / float(maxi(n, 1))) * radius
		a.position = Vector3(cos(ang) * r, 0.0, sin(ang) * r)
		_seed_counter += 1
		actors.append(a)
	for a in actors:
		a.arena_radius = maxf(radius, 8.0)


func start_ramp(counts: Array[int] = []) -> void:
	if counts.is_empty():
		counts = []
		var c := maxi(step, 1)
		while c <= max_count:
			counts.append(c)
			c += step
	ramp_counts = counts
	ramp_rows.clear()
	_ramp_index = 0
	ramp_active = true
	_begin_ramp_step()


func stop_ramp() -> String:
	ramp_active = false
	var path := _write_csv()
	ramp_finished.emit(path)
	return path


func _begin_ramp_step() -> void:
	set_count(ramp_counts[_ramp_index])
	_ramp_timer = 0.0
	_clear_samples()


func _clear_samples() -> void:
	_frame_samples.clear()
	_process_samples.clear()
	_physics_samples.clear()
	_tick_samples.clear()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("npc_dodaj"):
		set_count(actors.size() + step)
	elif event.is_action_pressed("npc_usun"):
		set_count(actors.size() - step)
	elif event.is_action_pressed("npc_auto"):
		if ramp_active:
			print("NPC ramp przerwany, CSV: ", stop_ramp())
		else:
			start_ramp()


func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	for a in actors:
		a.tick(delta)
	last_tick_usec = Time.get_ticks_usec() - t0

	if orbit_camera and camera != null:
		_cam_angle += delta * 0.12
		var r := arena_radius() * 1.25 + 6.0
		camera.position = Vector3(cos(_cam_angle) * r, r * 0.45 + 3.0, sin(_cam_angle) * r)
		camera.look_at(Vector3(0.0, 1.0, 0.0))

	if ramp_active:
		_ramp_timer += delta
		if _ramp_timer > ramp_warmup_seconds:
			_frame_samples.append(delta * 1000.0)
			_process_samples.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
			_physics_samples.append(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0)
			_tick_samples.append(float(last_tick_usec) / 1000.0)
		if _ramp_timer >= ramp_step_seconds:
			_record_row()
			_ramp_index += 1
			if _ramp_index >= ramp_counts.size():
				var path := stop_ramp()
				print("NPC ramp zakończony, CSV: ", path)
				if quit_after_ramp:
					get_tree().quit()
			else:
				_begin_ramp_step()
	_update_hud(delta)


func _record_row() -> void:
	var frames := _frame_samples.duplicate()
	frames.sort()
	var n := frames.size()
	var row := {
		"npc": actors.size(),
		"fps_avg": 1000.0 / maxf(_mean(_frame_samples), 0.001),
		"frame_ms_avg": _mean(_frame_samples),
		"frame_ms_p95": frames[mini(n - 1, int(n * 0.95))] if n > 0 else 0.0,
		"frame_ms_max": frames[n - 1] if n > 0 else 0.0,
		"process_ms": _mean(_process_samples),
		"physics_ms": _mean(_physics_samples),
		"npc_tick_ms": _mean(_tick_samples),
		"draw_calls": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"objects": Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
		"primitives": Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
	}
	ramp_rows.append(row)
	sample_recorded.emit(row)
	print("NPC %4d | FPS %6.1f | klatka %.2f ms (p95 %.2f) | process %.2f ms | tick NPC %.2f ms | draw %d" % [
		row.npc, row.fps_avg, row.frame_ms_avg, row.frame_ms_p95, row.process_ms, row.npc_tick_ms, int(row.draw_calls)])


func _write_csv() -> String:
	var path := "user://npc_benchmark_%s.csv" % Time.get_datetime_string_from_system().replace(":", "-")
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_line(CSV_HEADER)
	for row in ramp_rows:
		var cells: PackedStringArray = []
		for key in CSV_HEADER.split(","):
			cells.append(str(snappedf(float(row[key]), 0.001)))
		f.store_line(",".join(cells))
	f.close()
	return ProjectSettings.globalize_path(path)


func _update_hud(delta: float) -> void:
	if hud_label == null:
		return
	var counts := {}
	for a in actors:
		counts[a.behavior_name()] = int(counts.get(a.behavior_name(), 0)) + 1
	var parts: PackedStringArray = []
	for k in counts:
		parts.append("%s %d" % [k, counts[k]])
	hud_label.text = "NPC: %d   FPS: %d   klatka: %.2f ms\nprocess: %.2f ms   tick NPC: %.2f ms   draw calls: %d\n%s\n[+/-] ±%d NPC   [P] ramp %s" % [
		actors.size(), Engine.get_frames_per_second(), delta * 1000.0,
		Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0, float(last_tick_usec) / 1000.0,
		int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		"  ".join(parts), step, ("WŁ. (%d/%d)" % [_ramp_index + 1, ramp_counts.size()]) if ramp_active else "wył."]


static func _mean(arr: PackedFloat32Array) -> float:
	if arr.is_empty():
		return 0.0
	var s := 0.0
	for v in arr:
		s += v
	return s / float(arr.size())
