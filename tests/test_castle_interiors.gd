extends GutTest

## Wyposażenie zamku (castle_interiors.py -> castle_interiors.json) i wykończenie wnętrz (interior_trim_<strefa>.glb).

const DATA := "res://data/world/castle_interiors.json"
const PLAN := "res://data/world/castle_plan.json"
const TRIM := "res://assets/models/castle/interior_trim_%s.glb"
const ZONES := ["palas", "loch", "piwnice", "donzon", "wieze", "brama", "koszary"]
const MAX_PROPS: int = 420
const MAX_LIGHTS: int = 75
const MAX_SHADOW_LIGHTS: int = 10
const MAX_ROOM_LIGHTS: int = 3
const MAX_BIG_ROOM_LIGHTS: int = 6                     # wielka sala, dziedziniec
const MAX_TRIM_TRIANGLES: int = 60000
## W zamku nie ma przedmiotów kultu.
const FORBIDDEN := ["altar", "prayer_stool", "holy_cross", "yard_cross", "shrine"]
const DORMERS := [-7.2, -1.8, 3.0]

static var _data: Dictionary = {}
static var _plan: Dictionary = {}


func _load_data() -> void:
	if _data.is_empty():
		_data = JSON.parse_string(FileAccess.get_file_as_string(DATA))
		_plan = JSON.parse_string(FileAccess.get_file_as_string(PLAN))


func _rooms() -> Dictionary:
	var out := {}
	for r: Dictionary in _plan["pokoje"]:
		out[r["id"]] = r
	return out


## Punkt układu planu w obrysie pokoju powiększonym o `margin`; pokoje bez prostego obrysu dają prawdę.
func _in_room(room: Dictionary, x: float, y: float, margin: float) -> bool:
	if room.has("prostokat"):
		var q: Array = room["prostokat"]
		return x > q[0] - margin and x < q[2] + margin and y > q[1] - margin and y < q[3] + margin
	var c: Array = room.get("srodek", room.get("oktagon", []))
	if c.is_empty():
		return true
	return Vector2(x - c[0], y - c[1]).length() < float(room["apotema"]) * 1.09 + margin


func _meshes(node: Node, out: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		out.append(node as MeshInstance3D)
	for ch: Node in node.get_children():
		_meshes(ch, out)


func test_props_have_models_known_rooms_and_unique_ids() -> void:
	_load_data()
	var rooms := _rooms()
	var ids := {}
	var props: Array = _data["rekwizyty"]
	assert_gt(props.size(), 200, "zamek jest umeblowany")
	assert_le(props.size(), MAX_PROPS, "liczba rekwizytów w budżecie")
	for p: Dictionary in props:
		var id: String = p["id"]
		assert_false(ids.has(id), "id %s jest jedno" % id)
		ids[id] = true
		assert_true(rooms.has(p["pokoj"]), "%s: pokój %s jest w planie" % [id, p["pokoj"]])
		assert_true(ResourceLoader.exists(p["model"]), "%s: model %s istnieje" % [id, p["model"]])
		assert_gt(float(p["skala"]), 0.3, "%s ma sensowną skalę" % id)
		assert_false((p["model"] as String).get_file().get_basename() in FORBIDDEN, "%s nie jest przedmiotem kultu" % id)


func test_props_stay_in_their_rooms() -> void:
	_load_data()
	var rooms := _rooms()
	for p: Dictionary in _data["rekwizyty"]:
		var room: Dictionary = rooms.get(p["pokoj"], {})
		if room.is_empty():
			continue
		var pos: Array = p["poz"]
		# prostokąt dziedzińca w planie nie obejmuje placu przed gankiem (y do -17), a klatka schodowa ma szyb przez 5 pięter
		var margin := 12.0 if p["pokoj"] == "dziedziniec" else 0.6
		assert_true(_in_room(room, pos[0], pos[1], margin), "%s stoi w pokoju %s" % [p["id"], p["pokoj"]])
		var z: float = float(pos[2]) - float(room["z"])
		var top := 16.0 if p["pokoj"] == "klatka" else maxf(float(room["wysokosc"]), 4.0) + 0.5
		assert_true(z > (-4.1 if p["pokoj"] == "klatka" else -0.1) and z < top, "%s jest na wysokości pokoju (%.2f)" % [p["id"], z])


func test_every_room_of_the_plan_is_furnished() -> void:
	_load_data()
	var count := {}
	for p: Dictionary in _data["rekwizyty"]:
		count[p["pokoj"]] = int(count.get(p["pokoj"], 0)) + 1
	for id: String in _rooms():
		assert_gt(int(count.get(id, 0)), 0, "pokój %s ma wyposażenie" % id)


func test_lights_within_budget_and_with_a_source() -> void:
	_load_data()
	var ids := {}
	for p: Dictionary in _data["rekwizyty"]:
		ids[p["id"]] = true
	var rooms := _rooms()
	var per_room := {}
	var shadow_rooms := {}
	var shadows := 0
	var lights: Array = _data["swiatla"]
	assert_le(lights.size(), MAX_LIGHTS, "liczba świateł w budżecie")
	for l: Dictionary in lights:
		var room: String = l["pokoj"]
		assert_true(rooms.has(room), "światło należy do pokoju z planu: %s" % room)
		per_room[room] = int(per_room.get(room, 0)) + 1
		assert_true(ids.has(l["zrodlo"]) or l["zrodlo"] in ["studnia", "lukarna"], "światło ma widoczne źródło: %s" % l["zrodlo"])
		assert_true(Color.html_is_valid(l["kolor"]), "kolor światła %s" % l["kolor"])
		assert_true(float(l["zasieg"]) >= 4.0 and float(l["zasieg"]) <= 9.0, "zasięg światła 4-9 m: %s" % l["zrodlo"])
		assert_gt(float(l["energia"]), 0.0, "energia światła %s" % l["zrodlo"])
		if l["cien"]:
			shadows += 1
			assert_false(shadow_rooms.has(room) and room != "wielka_sala", "najwyżej jedno światło z cieniem: %s" % room)
			shadow_rooms[room] = true
	assert_le(shadows, MAX_SHADOW_LIGHTS, "światła z cieniem w budżecie")
	for room: String in per_room:
		assert_le(int(per_room[room]), MAX_BIG_ROOM_LIGHTS if room in ["wielka_sala", "dziedziniec"] else MAX_ROOM_LIGHTS, "liczba świateł w pokoju %s" % room)


func test_trim_models_load_with_materials_within_budget() -> void:
	var triangles := 0
	for zone: String in ZONES:
		var path := TRIM % zone
		assert_true(ResourceLoader.exists(path), "model %s istnieje" % path)
		var packed := load(path) as PackedScene
		assert_not_null(packed, "załadowano %s" % path)
		if packed == null:
			continue
		var inst := packed.instantiate()
		var missing := {}
		var replaced := CastleMaterials.apply_to(inst, missing)
		assert_true(missing.is_empty(), "%s: sloty bez materiału: %s" % [zone, missing.keys()])
		var meshes: Array[MeshInstance3D] = []
		_meshes(inst, meshes)
		assert_gt(meshes.size(), 0, "%s ma siatkę" % zone)
		var surfaces := 0
		for mi: MeshInstance3D in meshes:
			for s in mi.mesh.get_surface_count():
				surfaces += 1
				var arrays := mi.mesh.surface_get_arrays(s)
				triangles += (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
				assert_true(arrays[Mesh.ARRAY_COLOR] != null, "%s ma kolory wierzchołków" % zone)
		assert_eq(replaced, surfaces, "%s: każda powierzchnia dostaje materiał z biblioteki" % zone)
		inst.free()
	assert_gt(triangles, 10000, "wykończenie ma geometrię")
	assert_le(triangles, MAX_TRIM_TRIANGLES, "trójkąty wykończenia w budżecie")


## Więźba nie przebija dachu (deskowanie: 19,6 - |y + 12,5|) i zostawia wolne światło północnych lukarn.
func test_attic_timbers_stay_under_the_roof_and_clear_of_dormers() -> void:
	var inst := (load(TRIM % "palas") as PackedScene).instantiate()
	var meshes: Array[MeshInstance3D] = []
	_meshes(inst, meshes)
	var above := 0
	var in_dormer := 0
	for mi: MeshInstance3D in meshes:
		for s in mi.mesh.get_surface_count():
			for v: Vector3 in mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX] as PackedVector3Array:
				var p := mi.transform * v
				var y := -p.z
				if p.y < 12.0:
					continue
				if p.x > -9.6 and p.y > 19.62 - absf(y + 12.5) and absf(y + 12.5) < 5.75:
					above += 1
				for x: float in DORMERS:
					if absf(p.x - x) < 0.55 and y > -11.6 and y < -7.72 and p.y > 15.6 and p.y < 16.95:
						in_dormer += 1
	inst.free()
	assert_eq(above, 0, "żaden wierzchołek więźby nie wychodzi nad deskowanie")
	assert_eq(in_dormer, 0, "lukarny są wolne")
