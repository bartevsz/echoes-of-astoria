extends GutTest

## Ryby na world_map (FishSchool): liczebność, 60 s symulacji między dnem a lustrem, brak ryb na lądzie i NaN,
## ucieczka przed graczem, brodzącym przeciwnikiem i bełtem, wyskok pstrąga, zamrożenie poza zasięgiem, koszt.
## Scena świata jest tylko wczytywana. Czas symulacji przewija się ręcznie (FishSchool.advance).
## Dno i lustro sprawdzane niezależnie od siatki ryb: promieniem w kolizję i z wierzchołków siatek Woda_*.

const SCENE := "res://scenes/world/world_map.tscn"
const DT := 1.0 / 60.0
## Umowa: brzuch co najmniej 3 cm nad dnem, grzbiet 4 cm pod lustrem.
const BED_GAP := 0.03
const TOP_GAP := 0.04

var _world: WorldMapWorld = null
var _school: FishSchool = null
var _level: Dictionary = {}  # Vector2i (węzeł siatki terenu) -> najniższe lustro


func _get_school() -> FishSchool:
	if _school != null and is_instance_valid(_school):
		return _school
	_world = (load(SCENE) as PackedScene).instantiate() as WorldMapWorld
	for n: Node in _world.find_children("*", "FishSchool", true, false):
		_school = n as FishSchool
	if _school == null:  # zanim koordynator doda węzeł do sceny
		_school = FishSchool.new()
		_school.name = "Ryby"
		_world.add_child(_school)
	tree.root.add_child(_world)
	for i in 4:
		await tree.process_frame
	_world.player.god_mode = true
	_world.enemies.set_enemies_enabled(false)
	_school.build_now()
	_school.set_process(false)
	for mi: MeshInstance3D in _world.get_node("Rivers").find_children("Woda_*", "MeshInstance3D", true, false):
		for v: Vector3 in (mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
			var p := mi.global_transform * v
			var key := Vector2i(roundi(p.x / WorldMapData.STEP), roundi(p.z / WorldMapData.STEP))
			_level[key] = minf(float(_level.get(key, INF)), p.y)
	return _school


## Najniższy wierzchołek lustra wokół punktu albo -INF, gdy wody tam nie ma.
func _surface(x: float, z: float) -> float:
	var i := floori(x / WorldMapData.STEP)
	var j := floori(z / WorldMapData.STEP)
	var u := x / WorldMapData.STEP - i
	var v := z / WorldMapData.STEP - j
	var h: Array[float] = []
	for k: Vector2i in [Vector2i(i, j), Vector2i(i + 1, j), Vector2i(i, j + 1), Vector2i(i + 1, j + 1)]:
		if not _level.has(k):
			return -INF
		h.append(_level[k])
	return lerpf(lerpf(h[0], h[1], u), lerpf(h[2], h[3], u), v)


## Dno pod punktem: promień w kolizję terenu i kamieni (Terrain3D.get_height zwraca wysokość węzła bez interpolacji).
func _ground(p: Vector3) -> float:
	var q := PhysicsRayQueryParameters3D.create(p, p + Vector3.DOWN * 6.0, 1)
	var hit := _world.get_world_3d().direct_space_state.intersect_ray(q)
	return (hit["position"] as Vector3).y if not hit.is_empty() else INF  # pod dnem nie ma czego trafić


## Gracz daleko od wody, wszystkie ryby symulowane.
func _calm(s: FishSchool) -> void:
	_world.player.global_position = Vector3(60.0, 60.0, 60.0)
	_world.player.velocity = Vector3.ZERO
	s.focus_override = Vector3(-20.0, -3.0, 40.0)
	s.simulate_all = true
	for i in 60:
		s.advance(DT)


func test_counts_and_nodes() -> void:
	var s := await _get_school()
	assert_true(s.is_built(), "ryby zbudowane")
	assert_le(s.fish.size(), 250, "najwyżej 250 ryb na mapie")
	for id: String in ["pstrag", "lipien", "strzebla"]:
		assert_eq(s.count_of(id), int(s.config["species"][id]["count"]), "liczba: " + id)
	assert_true(s.find_children("*", "MeshInstance3D", true, false).size() <= 4, "bez węzła na rybę")
	assert_eq(s.find_children("*", "MultiMeshInstance3D", true, false).size(), 6, "gatunek x poziom szczegółów")
	for g in s.groups:
		if g.sp.schooling:
			assert_true(g.fish.size() >= 12 and g.fish.size() <= 30, "ławica 12-30, jest %d" % g.fish.size())


func test_sixty_seconds_in_water() -> void:
	var s := await _get_school()
	_calm(s)
	assert_eq(s.active_count(), s.fish.size(), "wszystkie ryby symulowane")
	var bad_bed := 0
	var bad_top := 0
	var land := 0
	var broken := 0
	var worst_bed := INF
	var worst_top := INF
	var moved := {}
	for i: int in 3600:
		s.advance(DT)
		if i % 1200 == 600:  # po drodze także płoszenie, bo zrywy są najtrudniejsze
			for f in s.fish:
				if f.state != FishSchool.State.JUMP:
					s._scare(f, Vector2(f.pos.x + 0.5, f.pos.z), false)
		if i % 6 != 0:
			continue
		for f in s.fish:
			if not (f.pos.is_finite() and f.vel.is_finite() and is_finite(f.yaw) and is_finite(f.phase) and is_finite(f.bend)):
				broken += 1
				continue
			if f.state == FishSchool.State.JUMP:
				continue
			moved[f] = maxf(float(moved.get(f, 0.0)), f.vel.length())
			var top := _surface(f.pos.x, f.pos.z)
			var bottom := _ground(f.pos)
			if top == -INF or top < bottom:
				land += 1
				if land <= 3:
					print("       na lądzie: ", f.sp.id, " ", f.pos, " lustro ", top, " dno ", bottom)
				continue
			var gap_top := top - f.pos.y - f.sp.up * f.size
			var gap_bed := f.pos.y - f.sp.down * f.size - bottom
			worst_top = minf(worst_top, gap_top)
			worst_bed = minf(worst_bed, gap_bed)
			bad_top += 1 if gap_top < TOP_GAP else 0
			bad_bed += 1 if gap_bed < BED_GAP else 0
	print("       najmniejszy odstęp od dna %.3f m, od lustra %.3f m; wyskoków %d" % [worst_bed, worst_top, s.jump_count])
	assert_eq(broken, 0, "NaN albo nieskończoność")
	assert_eq(land, 0, "ryby na lądzie")
	assert_eq(bad_bed, 0, "brzuch bliżej dna niż 3 cm")
	assert_eq(bad_top, 0, "grzbiet bliżej lustra niż 4 cm")
	assert_eq(moved.size(), s.fish.size(), "każda ryba żyje")


func test_schools_stay_together() -> void:
	var s := await _get_school()
	_calm(s)
	for i: int in 1800:
		s.advance(DT)
	for g in s.groups:
		if not g.sp.schooling:
			continue
		var c := Vector3.ZERO
		for f in g.fish:
			c += f.pos / g.fish.size()
		var far := 0
		for f in g.fish:
			far += 1 if f.pos.distance_to(c) > 2.0 else 0
		assert_le(far, g.fish.size() / 6, "ławica rozproszona")


func _pick_fish(s: FishSchool, id: String) -> Object:
	for f in s.fish:
		if f.sp.id == id and f.state == FishSchool.State.HOLD and s.clock > f.calm_t and s.water.room_at(f.pos.x, f.pos.z) > 1.0:
			return f
	return null


func _flees(s: FishSchool, f: Object, from: Vector3, msg: String) -> void:
	var d0: float = f.pos.distance_to(from)
	var reacted := -1.0
	for i: int in 90:
		s.advance(DT)
		if reacted < 0.0 and f.state == FishSchool.State.FLEE:
			reacted = i * DT
	assert_true(reacted >= 0.0 and reacted < 0.5, "%s: reakcja po %.2f s" % [msg, reacted])
	assert_gt(f.pos.distance_to(from), d0 + 0.4, msg + ": odpłynęła")


func test_flee_player_enemy_bolt() -> void:
	var s := await _get_school()
	_calm(s)
	for i: int in 1500:
		s.advance(DT)
	var f: Object = _pick_fish(s, "pstrag")
	assert_not_null(f, "spokojny pstrąg")
	var at: Vector3 = f.pos + Vector3(0.7, 0.0, 0.0)
	_world.player.global_position = at
	_world.player.velocity = Vector3(1.5, 0.0, 0.0)
	_flees(s, f, at, "gracz")
	_calm(s)
	for i: int in 1500:  # ryba wraca do spokoju
		s.advance(DT)
	assert_ne(f.state, FishSchool.State.FLEE, "po chwili spokój")

	f = _pick_fish(s, "strzebla")
	at = f.pos + Vector3(0.6, 0.0, 0.3)
	var foe := Node3D.new()
	foe.add_to_group(&"enemies")
	tree.root.add_child(foe)
	foe.global_position = Vector3(at.x, _ground(at + Vector3.UP * 2.0), at.z)
	s.focus_override = at
	_flees(s, f, at, "przeciwnik w wodzie")
	foe.free()

	s.focus_override = Vector3(-20.0, -3.0, 40.0)
	for i: int in 1200:
		s.advance(DT)
	f = _pick_fish(s, "lipien")
	at = f.pos + Vector3(0.0, 0.0, 0.8)
	s._on_bolt_impact(Vector3(at.x, _ground(at + Vector3.UP * 2.0), at.z), false)
	_flees(s, f, at, "bełt")


func test_jump_returns_to_water() -> void:
	var s := await _get_school()
	_calm(s)
	for i: int in 1500:
		s.advance(DT)
	var f: Object = null
	for c in s.fish:
		if c.sp.id == "pstrag" and s.jump(c):
			f = c
			break
	assert_not_null(f, "któryś pstrąg ma dość miejsca na wyskok")
	if f == null:
		return
	var best := -INF
	var top := _surface(f.pos.x, f.pos.z)
	for i: int in 180:
		s.advance(DT)
		best = maxf(best, f.pos.y - top)
	assert_true(best > 0.08 and best < 0.4, "wysokość wyskoku %.2f m" % best)
	assert_ne(f.state, FishSchool.State.JUMP, "ryba wróciła do wody")
	assert_lt(f.pos.y, _surface(f.pos.x, f.pos.z) - TOP_GAP, "pod lustrem")


func test_far_fish_frozen_and_cost() -> void:
	var s := await _get_school()
	_calm(s)
	s.simulate_all = false
	# Koszt przy rzece: najlepsza z pięciu serii, bo maszyna testowa bywa zajęta.
	for spot: Vector3 in [Vector3(-20.0, -3.0, 40.0), Vector3(-30.0, -3.0, 75.0)]:
		s.focus_override = spot
		for i: int in 120:
			s.advance(DT)
		var best := INF
		for r: int in 5:
			var t0 := Time.get_ticks_usec()
			for i: int in 120:
				s.advance(DT)
			best = minf(best, (Time.get_ticks_usec() - t0) / 120.0)
		print("       %d aktywnych ryb: %.0f us na klatkę" % [s.active_count(), best])
		assert_gt(s.active_count(), 10, "ryby w zasięgu")
		assert_lt(best, 300.0, "koszt klatki [us]")
	s.focus_override = Vector3(0.0, 500.0, 0.0)
	for i: int in 120:
		s.advance(DT)
	assert_eq(s.active_count(), 0, "poza zasięgiem nic nie jest liczone")
	var before: Array = s.fish.map(func(f: Object) -> Vector3: return f.pos)
	for i: int in 60:
		s.advance(DT)
	assert_eq(s.fish.map(func(f: Object) -> Vector3: return f.pos), before, "zamrożone")
	for l: Node in s.find_children("*", "MultiMeshInstance3D", true, false):
		assert_false((l as Node3D).visible, "nierysowane")
