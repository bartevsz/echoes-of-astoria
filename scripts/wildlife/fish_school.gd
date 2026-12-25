class_name FishSchool
extends Node3D

## Ryby w rzekach mapy: jeden węzeł na całą mapę, bez węzła na rybę (MultiMesh na gatunek i poziom szczegółów).
## Umowa: claude/ryby.md, liczby: data/fish.json, woda i dno: fish_water.gd (mierzone z siatek i terenu).
##
## Zachowanie: pstrąg i lipień stoją pod prąd z drobnymi poprawkami, zmieniają miejsca i robią zrywy; strzeble pływają
## ławicą na płyciźnie (rozdzielanie, wspólny kierunek i spójność liczone z kilku sąsiadów). Płoszą je gracz,
## brodzący przeciwnicy i zwierzęta oraz bełty; po chwili wracają. Rzadko pstrąg wyskakuje po owada (kręgi na wodzie).
##
## Koszt: położenie i faza ogona co klatkę (dalsze ryby co kilka klatek), decyzje 6-12 razy na sekundę rozłożone na
## klatki; poza zasięgiem `lod.far_m` ryba jest zamrożona i nierysowana.

const Water := preload("res://scripts/wildlife/fish_water.gd")
const SHADER := preload("res://shaders/fish_swim.gdshader")
const MODEL := "res://assets/models/wildlife/fish/%s.glb"
const MODEL_FAR := "res://assets/models/wildlife/fish/%s_lod1.glb"
const TEXTURE := "res://assets/textures/wildlife/fish/%s_%s.png"
## Liczby na jedno wystąpienie w buforze MultiMesh: macierz 3x4 i cztery dane własne.
const STRIDE: int = 16
const SCAN_PER_FRAME: int = 6

enum State { HOLD, MOVE, FLEE, JUMP }


class Species extends RefCounted:
	var id: String = ""
	var length: float = 0.28
	var up: float = 0.05        # od środka do grzbietu z płetwą [m]
	var down: float = 0.04      # od środka do brzucha [m]
	var schooling: bool = false
	var count: int = 0
	var min_depth: float = 0.3
	var max_depth: float = 2.0
	var min_room: float = 0.4
	var level := Vector2(0.1, 0.5)
	var cruise: float = 0.4
	var burst: float = 2.0
	var burst_sec: float = 0.9
	var accel: float = 8.0
	var turn_rate: float = 5.0
	var beat_max: float = 9.0
	var beat_k: float = 1.5
	var move_sec := Vector2(10.0, 30.0)
	var move_dist := Vector2(0.8, 4.0)
	var dart_chance: float = 0.3
	var calm_sec := Vector2(7.0, 16.0)
	var flee_dist: float = 4.0
	var threat_scale: float = 1.0
	var separation: float = 0.0
	var group_radius: float = 1.0
	var far2: float = 2025.0       # kwadrat zasięgu rysowania i symulacji
	var cfg: Dictionary = {}
	var near: Layer = null
	var far: Layer = null


## Jeden MultiMesh (gatunek i poziom szczegółów); ryby zajmują kolejne miejsca bez dziur.
class Layer extends RefCounted:
	var node: MultiMeshInstance3D = null
	var mesh: MultiMesh = null
	var buf := PackedFloat32Array()
	var fish: Array[Fish] = []


class Fish extends RefCounted:
	var sp: Species = null
	var group: Group = null
	var pos := Vector3.ZERO
	var vel := Vector3.ZERO
	var yaw: float = 0.0
	var pitch: float = 0.0
	var turn: float = 0.0          # prędkość skrętu [rad/s], dodatnia w lewo
	var bend: float = 0.0
	var bend_to: float = 0.0
	var phase: float = 0.0
	var beat: float = 1.0          # uderzenia ogona [Hz]
	var effort: float = 0.2
	var size: float = 1.0
	var shade: float = 0.5
	var state: int = State.HOLD
	var station := Vector2.ZERO
	var slot := Vector2.ZERO       # miejsce w ławicy względem jej środka
	var level: float = 0.3         # 0 = przy dnie, 1 = pod lustrem
	var run_dir := Vector2.ZERO
	var speed: float = 0.0
	var state_t: float = 0.0
	var act_t: float = 0.0
	var calm_t: float = 0.0
	var step_t: float = 0.0        # kiedy następna decyzja
	var last_t: float = 0.0        # kiedy ostatnio przesunięta
	var think_t: float = 0.0       # kiedy ostatnia decyzja
	var mate: Fish = null          # najbliższy znany sąsiad
	var layer: Layer = null
	var place: int = -1
	var air: int = 0               # etap wyskoku: 0 rozbieg, 1 powietrze, 2 zanurzenie


class Group extends RefCounted:
	var sp: Species = null
	var fish: Array[Fish] = []
	var home := Vector2.ZERO
	# Środek ławicy (tylko gatunki ławicowe).
	var pos := Vector2.ZERO
	var vel := Vector2.ZERO
	var station := Vector2.ZERO
	var act_t: float = 0.0
	var calm_t: float = -1.0
	var step_t: float = 0.0
	var fleeing: bool = false


## Węzeł z lustrami wody (dzieci Woda_*) i kamieniami.
@export var rivers_path: NodePath = NodePath("../Rivers")
@export var terrain_path: NodePath = NodePath("../Terrain/Terrain3D")
## Dodatkowe węzły z bryłami stojącymi w wodzie.
@export var obstacle_paths: Array[NodePath] = [NodePath("../Miejsca/Zrodlo")]
@export_file("*.json") var config_path: String = "res://data/fish.json"
@export_file("*.json") var river_axes_path: String = "res://data/world/rivers.json"
## Plusk wyskoku. W projekcie nie ma jeszcze nagrania plusku, więc puste = cisza.
@export var splash_sound: AudioStream = null

var config: Dictionary = {}
## Wysokość gruntu (x, z) -> y; pusta = Terrain3D z terrain_path.
var height_fn: Callable = Callable()
var terrain_spacing: float = 0.78125
var water: Water = null
var species: Array[Species] = []
var groups: Array[Group] = []
var fish: Array[Fish] = []
## Symuluj wszystkie ryby niezależnie od odległości (testy i pomiary).
var simulate_all: bool = false
## Punkt, od którego liczy się odległość; INF = kamera widoku.
var focus_override := Vector3.INF
var clock: float = 0.0
## Czas procesora ostatniej klatki [us] i licznik decyzji.
var last_usec: int = 0
var step_count: int = 0
var flee_count: int = 0
var jump_count: int = 0

var _rng := RandomNumberGenerator.new()
var _task: int = -1
var _near2: float = 144.0
var _far2: float = 2025.0
var _back2: float = 225.0
var _near_h: float = 0.083
var _far_h: float = 0.166
var _skip: int = 3
var _bed_margin: float = 0.05
var _top_margin: float = 0.06
var _stop_room: float = 0.3
var _focus := Vector3.ZERO
var _frame: int = 0
var _scan_i: int = 0
var _threats: Array[Vector4] = []       # x, y, z, promień
var _alarms: Array[Dictionary] = []     # krótkie zagrożenia: bełty, scare()
var _threat_t: float = 0.0
var _bolt_node: BoltProjectiles = null
var _jump_t: float = 0.0
var _rings: Array[MeshInstance3D] = []
var _ring_age := PackedFloat32Array()
var _drops: Array[CPUParticles3D] = []
var _fx_i: int = 0
var _audio: AudioStreamPlayer3D = null


func _ready() -> void:
	if config.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(config_path))
		if not parsed is Dictionary:
			push_error("FishSchool: brak albo błąd pliku " + config_path)
			set_process(false)
			return
		config = parsed
	_start.call_deferred()


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func is_built() -> bool:
	return not fish.is_empty()


## Kończy budowę od razu (testy, podgląd); w grze siatka wody liczy się w wątku roboczym.
func build_now() -> void:
	if is_built():
		return
	if water == null:
		_start()
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_populate()


func _start() -> void:
	if water != null or not is_inside_tree():
		return
	water = Water.new()
	var rivers := get_node_or_null(rivers_path)
	var terrain := get_node_or_null(terrain_path)
	if not height_fn.is_valid() and terrain != null:
		var data: Object = terrain.get("data")
		terrain_spacing = float(terrain.get("vertex_spacing"))
		height_fn = func(x: float, z: float) -> float: return float(data.call("get_height", Vector3(x, 0.0, z)))
	if rivers == null or not height_fn.is_valid():
		push_warning("FishSchool: brak wody (%s) albo terenu (%s), ryb nie będzie" % [rivers_path, terrain_path])
		set_process(false)
		return
	var meshes: Array[MeshInstance3D] = []
	for n: Node in rivers.find_children("Woda_*", "MeshInstance3D", true, false):
		meshes.append(n as MeshInstance3D)
	var stones: Array[MeshInstance3D] = []
	var roots: Array[Node] = [rivers]
	for path: NodePath in obstacle_paths:
		var extra := get_node_or_null(path)
		if extra != null:
			roots.append(extra)
	for r: Node in roots:
		for child: Node in r.get_children():
			# Trzciny ryby omijać nie muszą, lustra wody nie są przeszkodą.
			if String(child.name).begins_with("Woda_") or String(child.name).begins_with("Trzc"):
				continue
			if child is MeshInstance3D:
				stones.append(child as MeshInstance3D)
			for n: Node in child.find_children("*", "MeshInstance3D", true, false):
				stones.append(n as MeshInstance3D)
	var paths: Array[PackedVector2Array] = []
	var reach := PackedFloat32Array()
	var wcfg: Dictionary = config.get("water", {})
	var axes: Variant = JSON.parse_string(FileAccess.get_file_as_string(river_axes_path)) if river_axes_path != "" else null
	if axes is Dictionary:
		for r: Dictionary in (axes as Dictionary).get("rivers", []):
			var pts := PackedVector2Array()
			for p: Array in r["points"]:
				pts.append(Vector2(p[0], p[1]))
			paths.append(pts)
			reach.append(float(r["width_m"]) * 0.5 + float(wcfg.get("path_margin_m", 3.0)))
	if not water.gather(meshes, stones, height_fn, terrain_spacing, paths, reach, wcfg):
		push_warning("FishSchool: węzeł %s nie ma luster Woda_*" % rivers_path)
		set_process(false)
		return
	_task = WorkerThreadPool.add_task(water.compute, false, "Ryby: siatka wody")


# --- budowa ---------------------------------------------------------------------------------------------------

func _populate() -> void:
	_rng.seed = int(config.get("seed", 1))
	var lod: Dictionary = config.get("lod", {})
	_near2 = pow(float(lod.get("near_m", 12.0)), 2.0)
	_far2 = pow(float(lod.get("far_m", 45.0)), 2.0)
	_back2 = pow(float(lod.get("near_m", 12.0)) + float(lod.get("hysteresis_m", 3.0)), 2.0)
	_near_h = 1.0 / float(lod.get("near_hz", 12.0))
	_far_h = 1.0 / float(lod.get("far_hz", 6.0))
	_skip = maxi(int(lod.get("far_frame_skip", 3)), 1)
	var margins: Dictionary = config.get("margins", {})
	_bed_margin = float(margins.get("bed_m", 0.05))
	_top_margin = float(margins.get("surface_m", 0.06))
	_stop_room = float(margins.get("stop_at_m", 0.3))
	for id: String in (config["species"] as Dictionary):
		var sp := _make_species(id, config["species"][id])
		species.append(sp)
		_place_groups(sp)
	_jump_t = _pick(config.get("jump", {}).get("every_sec", [35.0, 80.0]))
	_build_effects()


static func _v2(a: Variant, fallback: Vector2) -> Vector2:
	return Vector2(float(a[0]), float(a[1])) if a is Array and (a as Array).size() == 2 else fallback


func _pick(a: Variant) -> float:
	var r: Vector2 = a if a is Vector2 else _v2(a, Vector2.ONE)
	return _rng.randf_range(r.x, r.y)


func _make_species(id: String, c: Dictionary) -> Species:
	var sp := Species.new()
	sp.id = id
	sp.cfg = c
	sp.length = float(c["length_m"])
	sp.count = int(c["count"])
	sp.schooling = bool(c.get("schooling", false))
	sp.min_depth = float(c["min_depth_m"])
	sp.max_depth = float(c["max_depth_m"])
	sp.min_room = float(c["min_room_m"])
	sp.level = _v2(c.get("level"), sp.level)
	sp.cruise = float(c["cruise_ms"])
	sp.burst = float(c["burst_ms"])
	sp.burst_sec = float(c["burst_sec"])
	sp.accel = float(c["accel"])
	sp.turn_rate = float(c["turn_rate"])
	sp.beat_max = float(c["beat_max_hz"])
	sp.beat_k = float(c["beat_per_length"]) / sp.length
	sp.move_sec = _v2(c.get("move_sec"), sp.move_sec)
	sp.move_dist = _v2(c.get("move_dist_m"), sp.move_dist)
	sp.dart_chance = float(c.get("dart_chance", 0.0))
	sp.calm_sec = _v2(c.get("calm_sec"), sp.calm_sec)
	sp.flee_dist = float(c["flee_dist_m"])
	sp.threat_scale = float(c.get("threat_scale", 1.0))
	sp.separation = float(c.get("separation_m", 0.0))
	sp.group_radius = float(c["group_radius_m"])
	sp.far2 = minf(pow(float(c.get("far_m", 1000.0)), 2.0), _far2)
	var mat := _make_material(sp)
	var near_mesh := model_mesh(MODEL % id)
	var far_mesh := model_mesh(MODEL_FAR % id)
	if near_mesh == null:
		near_mesh = stand_in_mesh(sp.length)
	if far_mesh == null:
		far_mesh = near_mesh
	var box := near_mesh.get_aabb()
	sp.up = maxf(box.end.y, 0.0)
	sp.down = maxf(-box.position.y, 0.0)
	sp.near = _make_layer(sp, near_mesh, mat, "")
	sp.far = _make_layer(sp, far_mesh, mat, "_daleko")
	return sp


func _make_material(sp: Species) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mat.set_shader_parameter("body_length", sp.length)
	for key: String in ["wave_count", "tail_amplitude", "underwater_gain"]:
		if sp.cfg.has(key):
			mat.set_shader_parameter(key, float(sp.cfg[key]))
	for kind: String in ["albedo", "normal", "roughness"]:
		var path := TEXTURE % [sp.id, kind]
		if ResourceLoader.exists(path):
			mat.set_shader_parameter(kind + "_tex", load(path))
	return mat


## Siatka z pliku glb (pierwszy MeshInstance3D) albo null.
static func model_mesh(path: String) -> Mesh:
	if not ResourceLoader.exists(path):
		return null
	var root := (load(path) as PackedScene).instantiate()
	var found: Array[Node] = root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		found.push_front(root)
	var mesh: Mesh = (found[0] as MeshInstance3D).mesh if not found.is_empty() else null
	root.free()
	return mesh


## Zastępcza ryba o osiach i kolorach wierzchołków z umowy, gdy brakuje modelu.
static func stand_in_mesh(length: float) -> ArrayMesh:
	const RINGS := 10
	const SIDES := 8
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for r: int in RINGS + 1:
		var b := float(r) / RINGS
		var tail := smoothstep(0.82, 1.0, b)
		var half_h := 0.13 * sin(PI * pow(b, 0.7) * 0.96) + 0.012 + 0.12 * tail
		var half_w := 0.075 * sin(PI * pow(b, 0.65) * 0.96) * (1.0 - tail) + 0.004
		for s: int in SIDES + 1:
			var a := TAU * s / SIDES
			var p := Vector3(cos(a) * half_w, sin(a) * half_h, b - 0.4) * length
			st.set_color(Color(1.0, 1.0 if b > 0.86 else 0.0, b))
			st.set_uv(Vector2(b, 0.5 - p.y / length * 2.0))
			st.set_normal(Vector3(cos(a) / half_w, sin(a) / half_h, 0.0).normalized())
			st.add_vertex(p)
	for r: int in RINGS:
		for s: int in SIDES:
			var k := r * (SIDES + 1) + s
			for i: int in [k, k + 1, k + SIDES + 1, k + 1, k + SIDES + 2, k + SIDES + 1]:
				st.add_index(i)
	return st.commit()


func _make_layer(sp: Species, mesh: Mesh, mat: Material, suffix: String) -> Layer:
	var l := Layer.new()
	l.mesh = MultiMesh.new()
	l.mesh.transform_format = MultiMesh.TRANSFORM_3D
	l.mesh.use_custom_data = true
	l.mesh.mesh = mesh
	l.mesh.instance_count = sp.count
	l.mesh.visible_instance_count = 0
	l.buf.resize(sp.count * STRIDE)
	# Pudełko całej wody: bez niego silnik przeliczałby zasięg po każdej zmianie bufora.
	var size := Vector3(water.w * water.cell, 40.0, water.h * water.cell)
	l.mesh.custom_aabb = AABB(Vector3(water.origin.x, -20.0, water.origin.y), size)
	l.node = MultiMeshInstance3D.new()
	l.node.name = "Ryby_" + sp.id + suffix
	l.node.multimesh = l.mesh
	l.node.material_override = mat
	l.node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	l.node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	l.node.top_level = true
	l.node.visible = false
	add_child(l.node)
	l.node.global_transform = Transform3D.IDENTITY
	return l


## Punkt, w którym ryba gatunku może stać.
func _good(sp: Species, x: float, z: float) -> bool:
	if not water.fits(x, z, sp.min_depth, sp.min_room):
		return false
	return water.depth_at(x, z) <= sp.max_depth and water.slope_at(x, z) <= float(config["water"].get("max_slope", 0.03))


func _place_groups(sp: Species) -> void:
	var river: PackedVector2Array = []
	var lake: PackedVector2Array = []
	for j: int in range(2, water.h - 2, 2):
		for i: int in range(2, water.w - 2, 2):
			if water.room[j * water.w + i] < sp.min_room:
				continue
			var p := water.origin + Vector2(i, j) * water.cell
			if not _good(sp, p.x, p.y):
				continue
			if water.flow_at(p.x, p.y).length() > 0.05:
				river.append(p)
			else:
				lake.append(p)
	if river.is_empty() and lake.is_empty():
		push_warning("FishSchool: nigdzie nie jest dość głęboko dla gatunku " + sp.id)
		return
	var size_range := _v2(sp.cfg.get("group"), Vector2(1, 4))
	var spacing := float(sp.cfg.get("group_spacing_m", 8.0))
	var share := float(sp.cfg.get("lake_share", 0.3))
	var homes: PackedVector2Array = []
	var left := sp.count
	while left > 0:
		var n := mini(_rng.randi_range(int(size_range.x), int(size_range.y)), left)
		if n < left and left - n < int(size_range.x):  # reszta byłaby za mała na osobną grupę
			n = left if left <= int(size_range.y) else left - int(size_range.x)
		left -= n
		var pool := lake if (_rng.randf() < share and not lake.is_empty()) or river.is_empty() else river
		var best := pool[_rng.randi() % pool.size()]
		var best_d := -1.0
		for t: int in 24:
			var p := pool[_rng.randi() % pool.size()]
			var d := INF
			for q: Vector2 in homes:
				d = minf(d, p.distance_to(q))
			if d > best_d:
				best_d = d
				best = p
			if d >= spacing:
				break
		homes.append(best)
		_make_group(sp, best, n)


func _make_group(sp: Species, home: Vector2, n: int) -> void:
	var g := Group.new()
	g.sp = sp
	g.home = home
	g.pos = home
	g.station = home
	g.act_t = _pick(sp.move_sec) * _rng.randf()
	g.step_t = _rng.randf() * 0.1
	groups.append(g)
	var size_range := _v2(sp.cfg.get("scale"), Vector2(0.9, 1.1))
	for i: int in n:
		var f := Fish.new()
		f.sp = sp
		f.group = g
		f.size = _rng.randf_range(size_range.x, size_range.y)
		f.shade = _rng.randf()
		f.phase = _rng.randf() * TAU
		f.level = _pick(sp.level)
		if sp.schooling:
			f.slot = _random_slot(sp, n)
			f.station = home + f.slot
			if not _good(sp, f.station.x, f.station.y):
				f.station = home
		else:
			f.station = _find_spot(sp, home, Vector2(0.0, sp.group_radius), g)
		var y0 := water.bed_at(f.station.x, f.station.y) + sp.down * f.size + _bed_margin
		var y1 := water.surface_at(f.station.x, f.station.y) - sp.up * f.size - _top_margin
		f.pos = Vector3(f.station.x, lerpf(y0, maxf(y1, y0), f.level), f.station.y)
		var fl := water.flow_at(f.station.x, f.station.y)
		f.yaw = atan2(fl.x, fl.y) if fl.length() > 0.05 else _rng.randf() * TAU
		f.act_t = _pick(sp.move_sec) * _rng.randf()
		g.fish.append(f)
		fish.append(f)


func _random_slot(sp: Species, n: int) -> Vector2:
	var r := sp.group_radius * sqrt(n / 16.0) * sqrt(_rng.randf())
	return Vector2.from_angle(_rng.randf() * TAU) * r


## Losowe dobre miejsce w pierścieniu `dist` wokół punktu, z wolną drogą i z dala od stanowisk reszty grupy.
func _find_spot(sp: Species, from: Vector2, dist: Vector2, g: Group) -> Vector2:
	for t: int in 8:
		var p := from + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf_range(dist.x, dist.y)
		if not _good(sp, p.x, p.y) or not _path_clear(sp, from, p):
			continue
		var taken := false
		if not sp.schooling:
			for o: Fish in g.fish:
				if o.station.distance_squared_to(p) < 0.12:
					taken = true
					break
		if not taken:
			return p
	return from


func _path_clear(sp: Species, a: Vector2, b: Vector2) -> bool:
	var n := ceili(a.distance_to(b) / 0.4)
	for i: int in range(1, n):
		var p := a.lerp(b, float(i) / n)
		if not water.fits(p.x, p.y, sp.min_depth, _stop_room):
			return false
	return true


# --- klatka ---------------------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_populate()
		return
	if fish.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	advance(delta)
	last_usec = Time.get_ticks_usec() - t0


## Jeden krok symulacji (w grze z _process, w testach i podglądzie także ręcznie).
func advance(delta: float) -> void:
	if focus_override.is_finite():
		_focus = focus_override
	else:
		var cam := get_viewport().get_camera_3d()
		if cam == null:
			return
		_focus = cam.global_position
	clock += delta
	_frame += 1
	_update_membership()
	if clock >= _threat_t:
		_threat_t = clock + 1.0 / float(config["threat"].get("scan_hz", 10.0))
		_scan_threats()
	for g: Group in groups:
		if clock >= g.step_t and g.sp.schooling:
			_step_group(g)
	if clock >= _jump_t:
		_try_jump()
	for sp: Species in species:
		if not sp.near.fish.is_empty():
			_move_layer(sp.near, 1, _near_h)
		if not sp.far.fish.is_empty():
			_move_layer(sp.far, _skip, _far_h)
	_update_rings(delta)


## Kilka ryb na klatkę (cała lista w niecałą sekundę): która jest blisko (pełny model), dalej (uproszczony), a która poza zasięgiem.
func _update_membership() -> void:
	var n := fish.size()
	for i: int in mini(SCAN_PER_FRAME, n):
		_scan_i = (_scan_i + 1) % n
		var f := fish[_scan_i]
		if f.state == State.JUMP:
			continue
		var d2 := f.pos.distance_squared_to(_focus)
		var to: Layer = null
		if d2 < _near2 or (f.layer == f.sp.near and d2 < _back2):
			to = f.sp.near
		elif d2 < f.sp.far2 or simulate_all:
			to = f.sp.far
		if to != f.layer:
			_set_layer(f, to)


func _set_layer(f: Fish, to: Layer) -> void:
	var old := f.layer
	if old != null:
		var last: Fish = old.fish.pop_back()
		if last != f:
			old.fish[f.place] = last
			last.place = f.place
			_write_all(last)
			old.mesh.buffer = old.buf
		old.mesh.visible_instance_count = old.fish.size()
		old.node.visible = not old.fish.is_empty()
	f.layer = to
	if to == null:
		f.vel = Vector3.ZERO
		return
	f.place = to.fish.size()
	to.fish.append(f)
	if old == null:
		f.last_t = clock
		f.think_t = clock
		f.step_t = clock + _rng.randf() * _near_h
	_write_all(f)
	to.mesh.buffer = to.buf
	to.mesh.visible_instance_count = to.fish.size()
	to.node.visible = true


func _write_all(f: Fish) -> void:
	var o := f.place * STRIDE
	var b := f.layer.buf
	_write_basis(f, b, o)
	b[o + 3] = f.pos.x
	b[o + 7] = f.pos.y
	b[o + 11] = f.pos.z
	b[o + 12] = f.phase
	b[o + 13] = f.effort
	b[o + 14] = f.bend
	b[o + 15] = f.shade


## Macierz obrotu ryby (nos w -Z) razem ze skalą osobnika. Tablica idzie przez referencję.
static func _write_basis(f: Fish, b: PackedFloat32Array, o: int) -> void:
	var sy := sin(f.yaw)
	var cy := cos(f.yaw)
	var sp := sin(f.pitch)
	var cp := cos(f.pitch)
	var s := f.size
	b[o] = cy * s
	b[o + 1] = sp * sy * s
	b[o + 2] = sy * cp * s
	b[o + 4] = 0.0
	b[o + 5] = cp * s
	b[o + 6] = -sp * s
	b[o + 8] = -sy * s
	b[o + 9] = sp * cy * s
	b[o + 10] = cy * cp * s


## Przesunięcie ryb warstwy i te decyzje, na które przyszła pora.
func _move_layer(l: Layer, skip: int, h: float) -> void:
	var b := l.buf
	var now := clock
	for i: int in range(_frame % skip, l.fish.size(), skip):
		var f := l.fish[i]
		var o := i * STRIDE
		var dt := now - f.last_t
		f.last_t = now
		if f.state == State.JUMP:
			_fly(f, minf(dt, 0.05))
			_write_basis(f, b, o)
			b[o + 13] = f.effort
			b[o + 14] = f.bend
			b[o + 15] = -f.shade - 0.001 if f.air == 1 and f.state == State.JUMP else f.shade
		else:
			if dt > 0.1:
				dt = 0.1  # po przycięciu gry ryba nie przeskakuje brzegu
			f.pos += f.vel * dt
			var turned := f.turn * dt
			f.yaw += turned
			if now >= f.step_t:
				_step(f, h if f.state != State.FLEE else h * 0.6)
				_write_basis(f, b, o)
				b[o + 13] = f.effort
			elif turned > 0.02 or turned < -0.02:
				_write_basis(f, b, o)
			var db := f.bend_to - f.bend
			if db > 0.01 or db < -0.01:
				f.bend += db * minf(dt * 9.0, 1.0)
				b[o + 14] = f.bend
		f.phase = fmod(f.phase + f.beat * dt * TAU, TAU * 100.0)
		var p := f.pos
		b[o + 3] = p.x
		b[o + 7] = p.y
		b[o + 11] = p.z
		b[o + 12] = f.phase
	l.mesh.buffer = b


# --- decyzje pojedynczej ryby ---------------------------------------------------------------------------------

func _step(f: Fish, h: float) -> void:
	step_count += 1
	var now := clock
	var dt := clampf(now - f.think_t, 0.01, 0.25)
	f.think_t = now
	f.step_t = now + h * (0.9 + 0.2 * _rng.randf())
	var sp := f.sp
	var p := Vector2(f.pos.x, f.pos.z)

	for t: Vector4 in _threats:
		var dx := t.x - p.x
		var dz := t.z - p.y
		var r := t.w * sp.threat_scale
		if dx * dx + dz * dz < r * r and (f.state != State.FLEE or now - f.state_t > sp.burst_sec * 0.7):
			_scare(f, Vector2(t.x, t.z), true)
			break

	var fl := water.flow_at(p.x, p.y)
	var want := Vector2.ZERO
	var vy_max := 0.2
	match f.state:
		State.HOLD:
			if sp.schooling:
				want = _school_velocity(f, p)
			else:
				# Drobne poprawki: powolne kołysanie w bok wokół stanowiska.
				var sway := Vector2(-fl.y, fl.x) * (sin(now * 0.7 + f.shade * 40.0) * 0.18 + sin(now * 1.9 + f.shade * 90.0) * 0.07)
				want = ((f.station - p) * 1.2).limit_length(0.25) + sway
				if now >= f.act_t and now >= f.calm_t:
					_change_place(f, p, fl)
		State.MOVE:
			var to := f.station - p
			var d := to.length()
			if d < 0.12 or now - f.state_t > 14.0:
				f.state = State.HOLD
				f.station = f.station if d < 0.12 else p
			else:
				want = to / d * minf(f.speed, d * 2.5 + 0.06)
		State.FLEE:
			vy_max = 0.7
			var a := (now - f.state_t) / sp.burst_sec
			want = f.run_dir * lerpf(sp.burst, sp.cruise * 1.3, smoothstep(0.35, 1.3, a))
			if a > 1.6 and (sp.schooling or p.distance_squared_to(f.station) > sp.flee_dist * sp.flee_dist or a > 3.0):
				f.state = State.HOLD
				f.station = p
				f.act_t = f.calm_t

	# Brzeg i kamienie: pierwszy wolny kierunek w pobliżu zamierzonego.
	var speed := want.length()
	if speed > 0.04:
		var dir := _steer(sp, p, want / speed, clampf(speed * 0.35, 0.25, 0.8))
		if f.state == State.FLEE and dir != Vector2.ZERO:
			f.run_dir = dir
		if f.state != State.HOLD or sp.schooling:
			# Ryba płynie przodem: zanim się obróci, prawie nie nabiera prędkości.
			var ahead := -sin(f.yaw) * dir.x - cos(f.yaw) * dir.y
			speed *= lerpf(0.3, 1.0, clampf(ahead, 0.0, 1.0))
		want = dir * speed
	var v := Vector2(f.vel.x, f.vel.z).move_toward(want, sp.accel * dt)
	var ahead_t := h + 0.1
	v = _keep_inside(sp, p, v, ahead_t)

	# Kierunek ciała wynika z ruchu względem wody, więc ryba stojąca w prądzie sama ustawia się pod prąd.
	var rel := v - fl
	var s := rel.length()
	if s > 0.05:
		var diff := wrapf(atan2(-rel.x, -rel.y) - f.yaw, -PI, PI)
		var limit := sp.turn_rate * (1.6 if f.state == State.FLEE else (0.5 if s < sp.cruise else 0.8))
		f.turn = clampf(diff * 5.0, -limit, limit)
	else:
		f.turn = sin(now * 0.6 + f.shade * 60.0) * 0.25
	f.bend_to = clampf(f.turn / sp.turn_rate * 1.2, -1.0, 1.0)
	f.beat = clampf(s * sp.beat_k / f.size, 0.7, sp.beat_max)
	f.effort = clampf(sqrt(s / sp.burst), 0.12, 1.0)

	# Wysokość: między dnem a lustrem w miejscu obecnym i następnym.
	var q := p + v * ahead_t
	var tilt := absf(sin(f.pitch)) * sp.length * f.size * 0.5
	var here := water.column(p.x, p.y)
	var there := water.column(q.x, q.y)
	var lo := maxf(here.x, there.x) + sp.down * f.size + _bed_margin + tilt
	var hi := minf(here.y, there.y) - sp.up * f.size - _top_margin - tilt
	if hi < lo:
		hi = (hi + lo) * 0.5
		lo = hi
	var bob := sin(now * 0.45 + f.shade * 30.0) * 0.06
	var goal := lerpf(lo, hi, clampf((f.level if f.state != State.FLEE else 0.05) + bob, 0.0, 1.0))
	var y := clampf(f.pos.y + clampf((goal - f.pos.y) * 1.5, -vy_max, vy_max) * ahead_t, lo, hi)
	var vy := (y - f.pos.y) / ahead_t
	f.vel = Vector3(v.x, vy, v.y)
	f.pitch = move_toward(f.pitch, clampf(atan2(vy, maxf(s, 0.3)), -0.4, 0.4), 2.0 * dt)


## Pierwszy kierunek, w którym jest miejsce; ZERO, gdy ryba jest zamknięta.
func _steer(sp: Species, p: Vector2, dir: Vector2, look: float) -> Vector2:
	var a := p + dir * look
	if water.fits(a.x, a.y, sp.min_depth, _stop_room):
		return dir
	for ang: float in [0.6, -0.6, 1.2, -1.2, 1.9, -1.9, PI]:
		var d := dir.rotated(ang)
		a = p + d * look
		if water.fits(a.x, a.y, sp.min_depth, _stop_room):
			return d
	return Vector2.ZERO


## Prędkość, z którą ryba do następnej decyzji na pewno zostanie w wodzie dość głębokiej.
func _keep_inside(sp: Species, p: Vector2, v: Vector2, t: float) -> Vector2:
	if _way_ok(sp, p, v * t):
		return v
	if _way_ok(sp, p, Vector2(v.x, 0.0) * t):
		return Vector2(v.x, 0.0)
	if _way_ok(sp, p, Vector2(0.0, v.y) * t):
		return Vector2(0.0, v.y)
	return Vector2.ZERO


func _way_ok(sp: Species, p: Vector2, step: Vector2) -> bool:
	if not water.fits(p.x + step.x, p.y + step.y, sp.min_depth, _stop_room):
		return false
	return step.length_squared() < 0.05 or water.fits(p.x + step.x * 0.5, p.y + step.y * 0.5, sp.min_depth, _stop_room)


func _change_place(f: Fish, p: Vector2, fl: Vector2) -> void:
	var sp := f.sp
	f.act_t = clock + _pick(sp.move_sec) * (0.4 if fl.length() < 0.05 else 1.0)
	f.level = _pick(sp.level)
	# Zwykle nowe miejsce wokół domu grupy; czasem krótki zryw obok.
	var dart := _rng.randf() < sp.dart_chance
	var center := p if dart else f.group.home
	var spot := _find_spot(sp, center, sp.move_dist if dart else Vector2(0.2, sp.group_radius + sp.move_dist.x), f.group)
	if spot.distance_squared_to(p) < 0.04 or not _path_clear(sp, p, spot):
		return
	f.station = spot
	f.state = State.MOVE
	f.state_t = clock
	f.speed = sp.burst * _rng.randf_range(0.4, 0.7) if dart else sp.cruise * _rng.randf_range(0.7, 1.2)


# --- ławica ---------------------------------------------------------------------------------------------------

## Środek ławicy: stoi, przepływa do następnego płytkiego miejsca, ucieka i wraca.
func _step_group(g: Group) -> void:
	g.step_t = clock + 0.12
	var awake := false
	for f: Fish in g.fish:
		if f.layer != null:
			awake = true
			break
	if not awake:
		g.step_t = clock + 0.5
		g.vel = Vector2.ZERO
		return
	var sp := g.sp
	if g.calm_t > 0.0 and clock >= g.calm_t:
		g.calm_t = -1.0
		g.fleeing = false
		if _threat_near(g.home, sp.threat_scale):
			g.home = g.pos  # w dawnym miejscu nadal ktoś stoi
		g.station = g.home if _path_clear(sp, g.pos, g.home) else _find_spot(sp, g.pos, sp.move_dist, g)
		g.act_t = clock + _pick(sp.move_sec)
	elif not g.fleeing and clock >= g.act_t:
		g.act_t = clock + _pick(sp.move_sec)
		var spot := _find_spot(sp, g.pos, sp.move_dist, g)
		if spot.distance_to(g.home) < 8.0:
			g.station = spot
		elif _path_clear(sp, g.pos, g.home):
			g.station = g.home
	var to := g.station - g.pos
	var d := to.length()
	var want := Vector2.ZERO
	if d > 0.05:
		want = _steer(sp, g.pos, to / d, 0.3) * minf(sp.cruise * (2.6 if g.fleeing else 1.0), d * 1.5)
	g.vel = _keep_inside(sp, g.pos, g.vel.move_toward(want, 0.25), 0.13)
	g.pos += g.vel * 0.12


## Rozdzielanie, wspólny kierunek i spójność z najbliższego znanego sąsiada i trzech losowych.
func _school_velocity(f: Fish, p: Vector2) -> Vector2:
	var g := f.group
	var sp := f.sp
	var goal := g.pos + f.slot
	if not water.fits(goal.x, goal.y, sp.min_depth, _stop_room):
		goal = g.pos
	var want := g.vel + ((goal - p) * 0.8).limit_length(sp.cruise * 1.5)
	var n := g.fish.size()
	if n < 2:
		return want
	var near2 := INF
	if f.mate != null:
		near2 = f.pos.distance_squared_to(f.mate.pos)
	var mean_v := Vector2.ZERO
	var mean_p := Vector2.ZERO
	var seen := 0
	for i: int in 3:
		var o: Fish = g.fish[_rng.randi() % n]
		if o == f:
			continue
		var d2 := f.pos.distance_squared_to(o.pos)
		if d2 < near2:
			near2 = d2
			f.mate = o
		if d2 < 1.0:
			seen += 1
			mean_v += Vector2(o.vel.x, o.vel.z)
			mean_p += Vector2(o.pos.x, o.pos.z)
	if seen > 0:
		want += (mean_v / seen - Vector2(f.vel.x, f.vel.z)) * 0.25 + (mean_p / seen - p) * 0.15
	var gap := sp.separation * f.size
	if near2 < gap * gap:
		var away := Vector2(p.x - f.mate.pos.x, p.y - f.mate.pos.z)
		if away.length_squared() < 1e-6:
			away = Vector2.from_angle(f.shade * TAU)
		want += away.normalized() * sp.cruise * (1.0 - sqrt(near2) / gap)
	# Pojedyncze ryby co chwilę zmieniają miejsce w ławicy, więc ławica się miesza.
	if clock >= f.act_t:
		f.act_t = clock + _rng.randf_range(2.0, 7.0)
		f.slot = _random_slot(sp, n)
		f.level = _pick(sp.level)
	want += Vector2(sin(clock * 1.3 + f.shade * 50.0), cos(clock * 1.1 + f.shade * 70.0)) * 0.03
	return want.limit_length(sp.cruise * 1.8)


# --- płoszenie ------------------------------------------------------------------------------------------------

## Płoszy ryby w promieniu (publiczne: np. wybuch albo skok gracza do wody).
func scare(at: Vector3, radius: float, seconds: float = 0.3) -> void:
	_alarms.append({"at": Vector4(at.x, at.y, at.z, radius), "until": clock + seconds})
	_threat_t = clock


func _scan_threats() -> void:
	_threats.clear()
	var c: Dictionary = config["threat"]
	var top := float(c.get("max_height_m", 3.5))
	for n: Node in get_tree().get_nodes_in_group(&"player"):
		var body := n as Node3D
		if body == null:
			continue
		var at := body.global_position
		var v: Vector3 = body.get("velocity") if "velocity" in body else Vector3.ZERO
		var speed := Vector2(v.x, v.z).length()
		var r := lerpf(float(c["still_m"]), float(c["walk_m"]), clampf(speed / 2.5, 0.0, 1.0))
		r = lerpf(r, float(c["run_m"]), clampf((speed - 2.5) / 3.0, 0.0, 1.0))
		var level := water.surface_at(at.x, at.z)
		if level > Water.DRY and at.y < level:
			r += float(c["wading_bonus_m"]) * clampf(speed, 0.0, 1.0)
		elif level > Water.DRY and at.y > level + top:
			continue  # wysoko na moście
		_threats.append(Vector4(at.x, at.y, at.z, r))
	# Przeciwnicy i zwierzęta tylko wtedy, gdy stoją w wodzie.
	for n: Node in get_tree().get_nodes_in_group(&"enemies"):
		var body := n as Node3D
		if body == null or not body.is_visible_in_tree() or ("is_dead" in body and bool(body.get("is_dead"))):
			continue
		var at := body.global_position
		if at.distance_squared_to(_focus) > _far2:
			continue
		var level := water.surface_at(at.x, at.z)
		if level > Water.DRY and at.y < level - 0.05 and at.y > level - 4.0:
			_threats.append(Vector4(at.x, at.y, at.z, float(c["enemy_m"])))
	_scan_bolts(c)
	for i: int in range(_alarms.size() - 1, -1, -1):
		if clock > float(_alarms[i]["until"]):
			_alarms.remove_at(i)
		else:
			_threats.append(_alarms[i]["at"])


## Bełty: uderzenie w dno lub taflę oraz bełt lecący tuż nad wodą.
func _scan_bolts(c: Dictionary) -> void:
	if _bolt_node == null or not is_instance_valid(_bolt_node):
		_bolt_node = null
		for n: Node in get_tree().get_nodes_in_group(BoltProjectiles.GROUP):
			if n is BoltProjectiles and not n.is_queued_for_deletion():
				_bolt_node = n as BoltProjectiles
				if not _bolt_node.impact.is_connected(_on_bolt_impact):
					_bolt_node.impact.connect(_on_bolt_impact)
				break
	if _bolt_node == null:
		return
	for b: BoltProjectiles.Bolt in _bolt_node.flying:
		var level := water.surface_at(b.pos.x, b.pos.z)
		if level > Water.DRY and b.pos.y < level + 0.4:
			_threats.append(Vector4(b.pos.x, b.pos.y, b.pos.z, float(c["bolt_m"])))


func _on_bolt_impact(at: Vector3, _on_character: bool) -> void:
	if water == null or not water.ready:
		return
	var level := water.surface_at(at.x, at.z)
	if level > Water.DRY and at.y < level + 0.3:
		var c: Dictionary = config["threat"]
		scare(at, float(c["bolt_m"]), float(c["bolt_sec"]))


func _threat_near(p: Vector2, scale_r: float) -> bool:
	for t: Vector4 in _threats:
		if Vector2(t.x, t.z).distance_to(p) < t.w * scale_r:
			return true
	return false


func _scare(f: Fish, from: Vector2, alarm: bool) -> void:
	var sp := f.sp
	flee_count += 1
	var p := Vector2(f.pos.x, f.pos.z)
	var away := p - from
	away = away.normalized() if away.length_squared() > 1e-4 else Vector2.from_angle(_rng.randf() * TAU)
	var dir := _steer(sp, p, away.rotated(_rng.randf_range(-0.5, 0.5)), 1.0)
	f.run_dir = dir if dir != Vector2.ZERO else away
	f.state = State.FLEE
	f.state_t = clock
	f.station = p  # do mierzenia, jak daleko już odpłynęła
	f.calm_t = clock + _pick(sp.calm_sec)
	var g := f.group
	if sp.schooling:
		g.calm_t = f.calm_t
		if not g.fleeing:
			g.fleeing = true
			var gd := g.pos - from
			gd = gd.normalized() if gd.length_squared() > 1e-4 else f.run_dir
			var best := g.pos
			for ang: float in [0.0, 0.7, -0.7, 1.4, -1.4]:
				var q := g.pos + gd.rotated(ang) * sp.flee_dist
				if _good(sp, q.x, q.y) and _path_clear(sp, g.pos, q):
					best = q
					break
			g.station = best
	elif _threat_near(g.home, 1.0) and _rng.randf() < 0.3:
		g.home = p  # miejsce jest niespokojne: grupa z czasem przenosi się dalej
	if alarm:
		for o: Fish in g.fish:
			if o != f and o.layer != null and o.state != State.FLEE and o.state != State.JUMP \
					and o.pos.distance_squared_to(f.pos) < (0.35 if sp.schooling else 1.4):
				_scare(o, from, false)


# --- wyskok pstrąga -------------------------------------------------------------------------------------------

func _try_jump() -> void:
	var c: Dictionary = config.get("jump", {})
	_jump_t = clock + 2.0
	var list: Array[Fish] = []
	for sp: Species in species:
		if sp.id == "pstrag":
			list.append_array(sp.near.fish)
			list.append_array(sp.far.fish)
	for t: int in 6:
		if list.is_empty():
			return
		var f: Fish = list[_rng.randi() % list.size()]
		var d := f.pos.distance_to(_focus)
		if d >= float(c.get("min_dist_m", 4.0)) and d <= float(c.get("max_dist_m", 28.0)) and jump(f):
			_jump_t = clock + _pick(c.get("every_sec", [35.0, 80.0]))
			return


## Wyskok, o ile przed rybą jest dość głębokiej wody. Zwraca, czy ryba ruszyła.
func jump(f: Fish) -> bool:
	var c: Dictionary = config.get("jump", {})
	if f.state != State.HOLD or f.layer == null or clock < f.calm_t:
		return false
	var p := Vector2(f.pos.x, f.pos.z)
	var dir := Vector2(-sin(f.yaw), -cos(f.yaw))
	var speed := _pick(c.get("forward_ms", [0.7, 1.1]))
	var room_need := float(c.get("min_room_m", 1.2))
	for t: float in [0.0, 0.4, 0.8, 1.2]:
		var q := p + dir * speed * t
		if not water.fits(q.x, q.y, float(c.get("min_depth_m", 0.5)), room_need * (1.0 if t < 1.0 else 0.6)):
			return false
	if f.layer != f.sp.near:
		_set_layer(f, f.sp.near)  # lot liczony co klatkę
	f.state = State.JUMP
	f.state_t = clock
	f.air = 0
	f.speed = _pick(c.get("up_ms", [1.7, 2.3]))
	f.vel = Vector3(dir.x * speed * 0.6, 0.4, dir.y * speed * 0.6)
	f.run_dir = dir * speed
	f.turn = 0.0
	f.beat = f.sp.beat_max
	f.effort = 1.0
	jump_count += 1
	return true


## Rozbieg do tafli, parabola nad wodą, zanurzenie.
func _fly(f: Fish, dt: float) -> void:
	var level := water.surface_at(f.pos.x, f.pos.z)
	match f.air:
		0:
			f.vel = f.vel.move_toward(Vector3(f.run_dir.x, f.speed, f.run_dir.y), 14.0 * dt)
			if f.pos.y > level - 0.02:
				f.vel.y = f.speed
				f.air = 1
				_splash(Vector3(f.pos.x, level, f.pos.z), 0.6)
		1:
			f.vel.y -= 9.81 * dt
			f.effort = 0.7
			if f.vel.y < 0.0 and f.pos.y < level:
				f.air = 2
				_splash(Vector3(f.pos.x, level, f.pos.z), 1.0)
		2:
			f.vel = f.vel.move_toward(Vector3(f.run_dir.x * 0.4, -0.15, f.run_dir.y * 0.4), 11.0 * dt)
			var floor_y := water.bed_at(f.pos.x, f.pos.z) + f.sp.down * f.size + _bed_margin + 0.05
			if f.pos.y + f.vel.y * dt < floor_y:
				f.vel.y = 0.0
			if f.vel.y > -0.2 and f.pos.y < level - f.sp.up * f.size - _top_margin:
				f.state = State.HOLD
				f.station = Vector2(f.pos.x, f.pos.z)
				f.act_t = clock + _rng.randf_range(3.0, 8.0)
				f.think_t = clock
				f.step_t = clock
	f.pos += f.vel * dt
	f.bend = sin(f.phase) * 0.25 if f.air == 1 else f.bend * 0.9
	var goal := atan2(f.vel.y, maxf(Vector2(f.vel.x, f.vel.z).length(), 0.35))
	f.pitch = move_toward(f.pitch, goal, 9.0 * dt)


## Kręgi z gradientu i krople z miękkiego punktu używanego już przez efekty statusów (bez nowych cząstek i shaderów).
func _build_effects() -> void:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.34, 0.44, 0.54, 0.74, 0.86, 0.95, 1.0])
	var tones := PackedColorArray()
	for a: float in [0.0, 0.0, 0.32, 0.0, 0.0, 0.6, 0.0, 0.0]:
		tones.append(Color(1.0, 1.0, 1.0, a))
	grad.colors = tones
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.width = 128
	tex.height = 128
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_texture = tex
	mat.albedo_color = Color(0.62, 0.66, 0.64, 0.8)
	mat.roughness = 0.3
	mat.render_priority = 1  # po tafli wody
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE
	plane.material = mat
	for i: int in 4:
		var ring := MeshInstance3D.new()
		ring.name = "Krag_%d" % i
		ring.mesh = plane
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ring.top_level = true
		ring.visible = false
		add_child(ring)
		_rings.append(ring)
		_ring_age.append(-1.0)
	for i: int in 2:
		var d := CPUParticles3D.new()
		d.name = "Krople_%d" % i
		d.emitting = false
		d.one_shot = true
		d.explosiveness = 0.95
		d.amount = 14
		d.lifetime = 0.55
		d.mesh = StatusEffectSystem.soft_quad()
		d.direction = Vector3.UP
		d.spread = 38.0
		d.initial_velocity_min = 0.7
		d.initial_velocity_max = 1.9
		d.gravity = Vector3(0.0, -9.81, 0.0)
		d.scale_amount_min = 0.012
		d.scale_amount_max = 0.035
		d.color = Color(0.5, 0.56, 0.56, 0.8)
		d.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		d.top_level = true
		add_child(d)
		_drops.append(d)
	if splash_sound != null:
		_audio = AudioStreamPlayer3D.new()
		_audio.name = "Plusk"
		_audio.stream = splash_sound
		_audio.max_distance = 30.0
		_audio.unit_size = 3.0
		add_child(_audio)


func _splash(at: Vector3, strength: float) -> void:
	if _rings.is_empty():
		return
	_fx_i += 1
	var k := _fx_i % _rings.size()
	_rings[k].global_position = at + Vector3(0.0, 0.012 + 0.002 * k, 0.0)
	_rings[k].set_meta(&"sila", strength)
	_ring_age[k] = 0.0
	var d := _drops[_fx_i % _drops.size()]
	d.global_position = at + Vector3(0.0, 0.02, 0.0)
	d.restart()
	if _audio != null:
		_audio.global_position = at
		_audio.play()


func _update_rings(delta: float) -> void:
	for k: int in _ring_age.size():
		if _ring_age[k] < 0.0:
			continue
		_ring_age[k] += delta
		var a := _ring_age[k] / float(config["jump"].get("ring_life_sec", 1.7))
		var ring := _rings[k]
		ring.visible = a < 1.0
		if a >= 1.0:
			_ring_age[k] = -1.0
			continue
		var full := float(config["jump"].get("ring_size_m", 1.5)) * float(ring.get_meta(&"sila", 1.0))
		var s := lerpf(0.12, full, 1.0 - pow(1.0 - a, 1.7))
		ring.scale = Vector3(s, 1.0, s)
		ring.transparency = smoothstep(0.15, 1.0, a)


# --- pomiary --------------------------------------------------------------------------------------------------

func count_of(id: String) -> int:
	var n := 0
	for f: Fish in fish:
		if f.sp.id == id:
			n += 1
	return n


func active_count() -> int:
	var n := 0
	for sp: Species in species:
		n += sp.near.fish.size() + sp.far.fish.size()
	return n
