extends GutTest

## Scena zamku do zwiedzania (scenes/world/fort_castle.tscn), postawiona jak na mapie: przesunięta, podniesiona
## i obrócona o kąt niewielokrotny 90° (PLACE). Punkty w testach są w układzie zamku. Sprawdza: fizyczne zalewanie kapsułą gracza z mostu, sekrety,
## przejścia, brak pułapek i dziur w świecie, budżety trójkątów i świateł. Całość trwa ok. minuty.

const SCENE := "res://scenes/world/fort_castle.tscn"
const PLAN := "res://data/world/castle_plan.json"
const PREVIEW := "res://scenes/tools/castle_preview.tscn"
const PLACE_YAW: float = 37.0
const PLACE := Vector3(412.0, 5.3, -260.0)
## Koniec mostu: dalej na mapie jest teren, a w tej scenie nic.
const BRIDGE_END_X: float = 48.8
const BRIDGE := Vector3(46.0, 0.5, 4.4)
## Pokoje dostępne wyłącznie przez tajne przejścia (piwnica wieży NE ma też zwykłe schody z parteru).
const SECRET_ROOMS := ["skarbiec", "relikwiarz", "tajne_studium", "ukryta_komnata", "cysterna"]
const MIN_ROOM_SHARE: float = 0.25          # tyle podłogi pokoju musi być dostępne (reszta: schody i meble)
const MAX_SCENE_TRIANGLES: int = 900000
const MAX_ZONE_TRIANGLES: int = 200000      # same strefy zamku
const MAX_LIGHTS: int = 90
const MAX_SHADOW_LIGHTS: int = 12         # tyle świeci naraz

static var _world: Node3D = null
static var _flood: CastleFlood = null
static var _plan: Dictionary = {}


func _load_world() -> bool:
	if _world != null and is_instance_valid(_world):
		return true
	_plan = JSON.parse_string(FileAccess.get_file_as_string(PLAN))
	var packed := load(SCENE) as PackedScene
	assert_not_null(packed, "scena zamku wczytana")
	if packed == null:
		return false
	_world = packed.instantiate() as Node3D
	_world.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(PLACE_YAW)), PLACE)
	tree.root.add_child(_world)
	await tree.physics_frame
	await tree.physics_frame
	return true


func _doors() -> CastleDoors:
	return _world.get_node("Przejscia") as CastleDoors


func _set_doors(open: bool, secrets_open: bool) -> void:
	for id: String in _doors().doors:
		var d := _doors().doors[id] as CastleDoor
		d.snap_open(secrets_open if d.secret else open, 1 if d.free_angle(1) >= d.free_angle(-1) else -1)
	await tree.physics_frame
	await tree.physics_frame


## Zamek i most, bez okolicy.
func _inside(p: Vector3) -> bool:
	return p.y > -4.4 and not (p.y < -3.0 and _outside_wall(p)) and p.x < 49.3


func _outside_wall(p: Vector3) -> bool:
	var poly: PackedVector2Array = []
	for q: Array in _plan["obrys_muru"]:
		poly.append(Vector2(q[0], q[1]))
	return not Geometry2D.is_point_in_polygon(Vector2(p.x, -p.z), poly)


func _room_cells(flood: CastleFlood) -> Dictionary:
	var out := {}
	for r: Dictionary in _plan["pokoje"]:
		out[r["id"]] = 0
	for p in flood.points:
		for r: Dictionary in _plan["pokoje"]:
			if absf(p.y - float(r["z"])) <= 0.4 and CastleFlood.in_footprint(r, p):
				out[r["id"]] += 1
	return out


func _area(r: Dictionary) -> float:
	if r.has("prostokat"):
		var b: Array = r["prostokat"]
		return (float(b[2]) - float(b[0])) * (float(b[3]) - float(b[1]))
	if r.has("pas"):
		return 10.6 * float(r["glebokosc"])
	return 3.3137 * float(r["apotema"]) * float(r["apotema"])


static func _pl(p: Vector3) -> String:
	return "(%.1f, %.1f, z %.1f)" % [p.x, -p.z, p.y]


func test_1_secret_rooms_need_secret_doors() -> void:
	if not await _load_world():
		return
	await _set_doors(true, false)
	_flood = CastleFlood.new()
	_flood.setup(_world)
	_flood.run(BRIDGE, _inside)
	var cells := _room_cells(_flood)
	for r: Dictionary in _plan["pokoje"]:
		if r["id"] in SECRET_ROOMS:
			assert_eq(cells[r["id"]], 0, "%s przy zamkniętych tajnych drzwiach" % r["id"])
		else:
			assert_gt(float(cells[r["id"]]), 0.0, "%s bez sekretów" % r["id"])


func _add_player() -> PlayerController:
	var pl := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	_world.add_child(pl)
	pl.set_physics_process(false)
	_doors().bind_player(pl)
	await tree.physics_frame
	return pl


func _drop_player(pl: PlayerController) -> void:
	_doors().player = null
	pl.queue_free()
	await tree.process_frame


func _remove_from_way(pl: PlayerController) -> void:
	pl.position = Vector3(46.0, 0.1, 4.4)


## Strona przejścia (+1/-1 względem osi), na której są już zalane punkty; z obu stron wygrywa bliższa liczebnie.
func _known_side(d: CastleDoor) -> float:
	var score := 0
	for p in _flood.points:
		if absf(p.y - d.middle.y) < 0.4 and Vector2(p.x - d.middle.x, p.z - d.middle.z).length() < 1.9:
			score += 1 if (p - d.middle).dot(d.axis) > 0.0 else -1
	return 1.0 if score >= 0 else -1.0


func _stand_before(pl: PlayerController, d: CastleDoor, side: float, dist: float) -> void:
	var into := d.axis * side
	var face := _world.global_transform.affine_inverse() * d.nearest_point(_world.global_transform * (d.middle + Vector3(0.0, 1.56, 0.0) + into * 4.0))
	pl.position = Vector3(face.x, d.middle.y, face.z) + into * dist
	pl.rotation.y = atan2(into.x, into.z)


## Dalszy ciąg tego samego zalewania po otwarciu sekretów.
func test_2_every_room_and_top_reached_from_bridge() -> void:
	if not await _load_world() or _flood == null:
		return
	var spots: Array[Vector3] = []
	var pl := await _add_player()
	for id: String in _doors().doors:
		var d := _doors().doors[id] as CastleDoor
		if not d.secret:
			continue
		spots.append(d.middle)
		# Gracz staje przed skrzydłem po stronie dostępnej bez sekretu i naciska F.
		_stand_before(pl, d, _known_side(d), 0.9)
		await tree.physics_frame
		_doors().use()
		assert_true(d.want_open, "%s: mechanizm działa klawiszem F" % id)
		_remove_from_way(pl)
	await _drop_player(pl)
	await _wait_doors()
	for id: String in _doors().doors:
		assert_true((_doors().doors[id] as CastleDoor).is_open(), id + ": otwarte")
	_flood.resume(func(p: Vector3) -> bool: return spots.any(func(s: Vector3) -> bool: return s.distance_to(p) < 3.0), _inside)
	var cells := _room_cells(_flood)
	for r: Dictionary in _plan["pokoje"]:
		var m2 := float(cells[r["id"]]) * CastleFlood.CELL * CastleFlood.CELL
		# Galeria to sam pas nad salą, a klatka jest cała zajęta biegami.
		var need := MIN_ROOM_SHARE * _area(r) * (0.6 if r["id"] in ["galeria", "klatka"] else 1.0)
		assert_ge(m2, need, "%s: dostępna podłoga m2" % r["id"])
		if OS.get_environment("CASTLE_REPORT") != "":
			print("      %-20s z=%3d %7.1f m2 z %6.1f" % [r["id"], r["z"], m2, _area(r)])
	print("      punktów %d, ruchów %d, zeskoków %d" % [_flood.points.size(), _flood.moves, _flood.drops.size()])


func test_3_no_holes_and_no_traps() -> void:
	if not await _load_world() or _flood == null:
		return
	var holes := _flood.lost.filter(func(p: Vector3) -> bool: return p.x < BRIDGE_END_X)
	assert_eq(holes.size(), 0, "miejsca, z których wypada się ze świata: %s" % [holes.slice(0, 5).map(_pl)])
	var home := _flood.walked()
	for d: Array in _flood.drops:
		if home.has(CastleFlood.key_of(d[1])):
			continue
		var back := CastleFlood.new()
		back.setup(_world)
		var ok := back.run(d[1], Callable(), func(p: Vector3) -> bool: return home.has(CastleFlood.key_of(p)), 20000)
		back.free_body()
		assert_true(ok, "pułapka: zeskok %s -> %s bez powrotu" % [_pl(d[0]), _pl(d[1])])


func test_4_moat_can_be_left_and_world_has_edge() -> void:
	if not await _load_world():
		return
	# Grunt, fosę i granicę ma tylko scena podglądu; zamek w środku jest tu niepotrzebny.
	var ground := (load(PREVIEW) as PackedScene).instantiate() as Node3D
	for n: String in ["Player", "BasicHUD", "FortCastle", "WorldEnvironment", "Sun", "SkyBounceFill"]:
		var node := ground.get_node_or_null(n)
		assert_not_null(node, "podgląd ma węzeł " + n)
		if node != null:
			node.free()
	tree.root.add_child(ground)
	await tree.physics_frame
	await tree.physics_frame
	var f := CastleFlood.new()
	f.setup(ground)
	f._dt = 1.0 / float(Engine.physics_ticks_per_second)
	for i in 24:
		var a := TAU * i / 24.0
		var dir := Vector3(cos(a), 0.0, sin(a))
		var p := f.drop_to_floor(dir * 39.0 + Vector3(0.0, 12.0, 0.0))
		assert_true(p.is_finite(), "grunt pod kierunkiem %d" % i)
		for k in 120:
			if not p.is_finite() or p.y > -0.3:
				break
			p = f.step(p, dir)["p"]
		assert_true(p.is_finite() and p.y > -0.3, "z fosy da się wyjść w kierunku %d°: %s" % [roundi(rad_to_deg(a)), _pl(p)])
		p = f.drop_to_floor(dir * 88.0 + Vector3(0.0, 30.0, 0.0))
		for k in 40:
			if p.is_finite():
				p = f.step(p, dir)["p"]
		assert_true(p.is_finite() and Vector2(p.x, p.z).length() < 93.0, "granica świata w kierunku %d°" % roundi(rad_to_deg(a)))
	f.free_body()
	ground.free()


## Kapsuła mieści się w świetle przejścia (true) albo zatrzymuje ją skrzydło (false).
func _passage_clear(d: CastleDoor) -> bool:
	var space := _world.get_world_3d().direct_space_state
	var cap := CapsuleShape3D.new()
	cap.radius = 0.36
	cap.height = 1.72
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = cap
	for s: float in [-0.45, -0.2, 0.0, 0.2, 0.45]:
		q.transform = _world.global_transform * Transform3D(Basis.IDENTITY, d.middle + d.axis * s + Vector3(0.0, 0.92, 0.0))
		for h in space.intersect_shape(q, 16):
			if h["collider"] is AnimatableBody3D:
				return false
	return true


func test_every_door_opens_and_closes() -> void:
	if not await _load_world():
		return
	assert_eq(_doors().missing.size(), 0, "brak skrzydeł: %s" % [_doors().missing])
	assert_eq(_doors().doors.size(), (_plan["drzwi"] as Array).size(), "liczba przejść jak w planie")
	await _set_doors(false, false)
	for id: String in _doors().doors:
		assert_false(_passage_clear(_doors().doors[id]), id + ": zamknięte zatrzymuje gracza")
	for user_side: float in [1.0, -1.0]:
		for id: String in _doors().doors:
			var d := _doors().doors[id] as CastleDoor
			d.toggle(_world.global_transform * (d.middle + d.axis * user_side))
		await _wait_doors()
		for id: String in _doors().doors:
			var d := _doors().doors[id] as CastleDoor
			assert_true(d.is_open(), id + ": otwiera się")
			assert_true(_passage_clear(d), id + ": po otwarciu wolne przejście (kąt %.0f)" % d.free_angle(d.side))
			d.toggle(_world.global_transform * (d.middle + d.axis * user_side))
		await _wait_doors()
		for id: String in _doors().doors:
			assert_true((_doors().doors[id] as CastleDoor).is_closed(), id + ": zamyka się")


func _wait_doors() -> void:
	for i in 260:
		await tree.physics_frame
		var busy := false
		for id: String in _doors().doors:
			busy = busy or (_doors().doors[id] as CastleDoor).is_physics_processing()
		if not busy:
			return


func _dummy(at: Vector3) -> CharacterBody3D:
	var f := CastleFlood.new()
	f.setup(_world)
	f.body.collision_layer = 1
	f.body.position = at
	return f.body


func test_leaves_never_crush_the_player() -> void:
	if not await _load_world():
		return
	await _set_doors(false, false)
	var gate := _doors().doors["brama_wjazd"] as CastleDoor
	gate.snap_open(true)
	var under := gate.middle + Vector3(-0.08, 0.02, 0.0)
	var body := _dummy(under)
	await tree.physics_frame
	gate.set_open(false)
	for i in 240:
		await tree.physics_frame
	var leaf := gate.leaves[0]["body"] as AnimatableBody3D
	assert_gt(leaf.position.y, under.y + 1.76, "brona zatrzymuje się nad głową")
	assert_lt(body.position.distance_to(under), 0.02, "brona nie rusza gracza")
	body.position += Vector3(4.0, 0.0, 0.0)
	for i in 240:
		await tree.physics_frame
	assert_true(gate.is_closed(), "po zejściu brona opada do końca")
	# Zamykane drzwi cofają się przed kimś, kto stoi w przejściu.
	var door := _doors().doors["sala_klatka"] as CastleDoor
	door.snap_open(true, 1)
	var spot := door.middle + door.axis * 0.3 + Vector3(0.0, 0.02, 0.0)
	body.position = spot
	await tree.physics_frame
	door.set_open(false)
	for i in 200:
		await tree.physics_frame
	assert_true(door.want_open, "drzwi wracają")
	assert_lt(body.position.distance_to(spot), 0.02, "drzwi nie pchają gracza")
	# Przejście od strony, na którą skrzydło się odchyla: otwieranie czeka, nie przesuwa.
	door.snap_open(false)
	spot = door.middle + door.axis * 0.62 + Vector3(0.0, 0.02, 0.0)
	body.position = spot
	await tree.physics_frame
	door.set_open(true, _world.global_transform * (door.middle + door.axis * -1.0))
	for i in 90:
		await tree.physics_frame
	assert_lt(body.position.distance_to(spot), 0.02, "otwierane skrzydło nie przesuwa stojącego za nim")
	body.free()


func test_prompt_range_and_secret_hint() -> void:
	if not await _load_world():
		return
	await _set_doors(false, false)
	var doors := _doors()
	var pl := await _add_player()
	# [przejście, odległość od lica skrzydła, czy ma reagować]
	for row: Array in [["sala_klatka", 1.5, true], ["sala_klatka", 3.2, false], ["sekret_cela", 1.1, true], ["sekret_cela", 1.9, false], ["sekret_biblioteka", 1.1, true], ["sekret_szafa", 1.1, true], ["sekret_szafa", 2.0, false]]:
		var d := doors.doors[row[0]] as CastleDoor
		_stand_before(pl, d, -1.0 if row[0] == "sekret_cela" else 1.0, float(row[1]))
		await tree.physics_frame
		var got := doors.find_target()
		assert_eq(got == d, row[2], "%s z %.1f m" % [row[0], row[1]])
		if row[2] and d.secret and got == d:
			assert_eq(d.prompt(), "F - zbadaj")
		pl.rotation.y += PI
		await tree.physics_frame
		assert_true(doors.find_target() != d, "%s za plecami nie reaguje" % row[0])
	# Brona: dźwignia w przejeździe i kołowrót w izbie mechanizmu.
	for at: Vector3 in [Vector3(32.55, 0.0, 5.2), Vector3(31.6, 8.0, 5.9)]:
		pl.position = at
		var goal := CastleDoors.LEVER_AT if at.y < 1.0 else CastleDoors.WINCH_AT
		var to := goal - at
		pl.rotation.y = atan2(-to.x, -to.z)
		pl.fpp_camera.rotation.x = 0.0 if at.y < 1.0 else -0.4
		await tree.physics_frame
		assert_true(doors.find_target() == doors.doors["brama_wjazd"], "brona reaguje z %s" % _pl(at))
	await _drop_player(pl)


func _triangles(root: Node) -> int:
	var sum := 0
	for n: Node in root.find_children("*", "MeshInstance3D", true, false):
		var m := (n as MeshInstance3D).mesh
		if m == null:
			continue
		for i in m.get_surface_count():
			var am := m as ArrayMesh
			if am != null:
				sum += (am.surface_get_array_index_len(i) if am.surface_get_array_index_len(i) > 0 else am.surface_get_array_len(i)) / 3
	for n: Node in root.find_children("*", "MultiMeshInstance3D", true, false):
		var mm := (n as MultiMeshInstance3D).multimesh
		for i in mm.mesh.get_surface_count():
			sum += (mm.mesh as ArrayMesh).surface_get_array_index_len(i) / 3 * mm.instance_count
	return sum


func test_scene_has_only_the_castle() -> void:
	var fresh := (load(SCENE) as PackedScene).instantiate()
	for type: String in ["WorldEnvironment", "DirectionalLight3D", "Camera3D", "CharacterBody3D", "CanvasModulate"]:
		assert_eq(fresh.find_children("*", type, true, false).size(), 0, "zamek na mapę bez węzłów " + type)
	for part: String in ["Strefy", "Wykonczenie", "Przejscia", "Wyposazenie", "Swiatla", "Sondy"]:
		assert_not_null(fresh.get_node_or_null(part), "węzeł " + part)
	fresh.free()


## Pokoje chowają się na innych piętrach, a świateł naraz jest najwyżej MAX_SHADOW_LIGHTS i każde ma cień.
func test_rooms_and_lights_follow_the_camera() -> void:
	if not await _load_world():
		return
	var v := (_world as FortCastle).visibility
	assert_not_null(v, "CastleVisibility działa w grze")
	if v == null:
		return
	# [oko w układzie zamku, pokoje widoczne, pokoje schowane]
	for row: Array in [
			[Vector3(46.0, 1.6, 4.4), ["dziedziniec"], ["wielka_sala", "skarbiec", "donzon_12", "cela_1"]],
			[Vector3(-2.0, 1.6, 12.0), ["wielka_sala", "galeria", "kuchnia"], ["donzon_16", "wieza_NE_12", "komnata_pana"]],
			[Vector3(-1.0, -2.4, 12.5), ["korytarz_cel", "cela_1", "cela_6", "straznica_lochu"], ["komnata_pana", "biblioteka", "wieza_SE_4"]],
			[Vector3(-22.0, 13.6, 4.5), ["donzon_12", "donzon_8", "donzon_16"], ["donzon_0", "donzon_24", "wielka_sala", "skarbiec"]]]:
		v.update(row[0])
		v.apply_lights(INF)
		for id: String in row[1]:
			assert_true(v.rooms[id]["shown"], "%s widać z %s" % [id, _pl(row[0])])
		for id: String in row[2]:
			assert_false(v.rooms[id]["shown"], "%s schowane z %s" % [id, _pl(row[0])])
			for n: Node3D in v.rooms[id]["nodes"]:
				assert_false(n.visible, "%s: węzeł %s schowany" % [id, n.name])
		var on := v.lights.filter(func(l: Dictionary) -> bool: return (l["node"] as OmniLight3D).is_visible_in_tree())
		assert_gt(float(on.size()), 0.0, "coś świeci przy %s" % _pl(row[0]))
		assert_lt(on.size(), MAX_SHADOW_LIGHTS + 1, "światła naraz przy %s" % _pl(row[0]))
		for l: Dictionary in on:
			assert_true((l["node"] as OmniLight3D).shadow_enabled, "światło bez cienia prześwieca przez mur: %s" % l["node"])
	# Drzwi podziemi nie rysują się ze szczytu donżonu, a drzwi przed kamerą są zawsze.
	v.update(Vector3(-22.0, 29.6, 4.5))
	var hidden := v.doors.filter(func(d: Dictionary) -> bool: return not v.door_visible(d, v.focus))
	assert_gt(float(hidden.size()), 0.0, "ze szczytu donżonu część drzwi schowana")
	for d: Dictionary in v.doors:
		var at: Vector3 = d["at"]
		v.update(at + Vector3(0.0, 1.56, 0.0))
		assert_true(v.door_visible(d, v.focus), "drzwi %s widać z bliska" % (d["door"] as CastleDoor).id)
	# Pokój, w którym stoi kamera, jest zawsze widoczny.
	for id: String in v.rooms:
		var box: AABB = v.rooms[id]["box"]
		assert_true(v.room_visible(id, box.position + Vector3(box.size.x * 0.5, 1.56, box.size.z * 0.5)), "%s od środka" % id)
	# Zasięgi zamku wracają po LightingRig świata.
	(preload("res://scripts/world/lighting_rig.gd")).tune_lights(_world)
	v.retune()
	for l in v.lights:
		var o := l["node"] as OmniLight3D
		assert_true(o.distance_fade_shadow >= o.distance_fade_begin + o.distance_fade_length, "%s: cień gaśnie przed światłem" % o.name)


func test_budgets_and_materials() -> void:
	if not await _load_world():
		return
	assert_eq((_world as FortCastle).missing_materials.size(), 0, "brak materiałów: %s" % [(_world as FortCastle).missing_materials.keys()])
	var zones := _triangles(_world.get_node("Strefy"))
	var props := _triangles(_world.get_node("Wyposazenie"))
	var all := _triangles(_world)
	var lights := _world.find_children("*", "OmniLight3D", true, false)
	print("      trójkąty: strefy %d, rekwizyty %d, razem %d; światła %d, sztuk w MultiMesh %d" % [zones, props, all, lights.size(), (_world as FortCastle).batched])
	assert_lt(zones, MAX_ZONE_TRIANGLES, "trójkąty stref")
	assert_lt(all, MAX_SCENE_TRIANGLES, "trójkąty sceny")
	assert_lt(lights.size(), MAX_LIGHTS, "liczba świateł")
	for l: Node in lights:
		assert_true((l as OmniLight3D).distance_fade_enabled, "%s gaśnie z odległością" % l.get_path())
	for n: Node in _world.get_node("Wyposazenie").find_children("*", "GeometryInstance3D", true, false):
		assert_gt((n as GeometryInstance3D).visibility_range_end, 1.0, "%s: zasięg widoczności" % n.name)
	for n: Node in _world.find_children("*", "CollisionShape3D", true, false):
		var c := (n as CollisionShape3D).shape as ConcavePolygonShape3D
		if c != null:
			assert_true(c.backface_collision, "%s: zderzenia dwustronne" % n.get_path())
