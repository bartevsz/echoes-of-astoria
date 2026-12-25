class_name WorldMapWildlife
extends WildlifeDirector

## Zwierzęta na world_map: stałe stanowiska z data/world/world_map_wildlife.json zamiast planu biomów wyspy,
## teren z Terrain3D, woda z siatek węzła Rivers. Wioska i dziedziniec klasztoru są dla zwierząt zamknięte.
## Wataha z „patrol” przenosi spokojne terytorium po kolejnych punktach.

const DATA_PATH := "res://data/world/world_map_wildlife.json"
## Woda głębsza niż tyle [m] zatrzymuje zwierzę (brzeg i płycizny są dostępne).
const WADE_DEPTH: float = 0.45

var layout: Dictionary = {}

var _water: Dictionary = {}  # Vector2i (komórka 1 m) -> głębokość
var _village := Vector2.ZERO
var _monastery := Vector2.INF
## Obrys murów zamku (świat, z zapasem 3 m): zwierzęta nie wchodzą na dziedziniec ani między budynki.
var _castle := PackedVector2Array()
var _patrol_t: float = 0.0
## Vector2i (komórka 16 m) -> pnie {"pos", "radius", "body"} (drapanie i znakowanie drzew).
var _trunks: Dictionary = {}
var _patrol_i: Dictionary = {}  # pack -> indeks punktu


static func load_layout() -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	return parsed if parsed is Dictionary else {}


func cfg(key: String, fallback: float) -> float:
	if layout.is_empty():
		layout = load_layout()
	var own: Dictionary = layout.get("director", {})
	return float(own[key]) if own.has(key) else super(key, fallback)


## world: korzeń world_map (Terrain/Terrain3D, Rivers, KlasztorAlaSol).
func build_world(world: Node3D, player_node: PlayerController) -> void:
	layout = load_layout()
	var t3d := world.get_node("Terrain/Terrain3D")
	var tdata: Object = t3d.get("data")
	# get_height zwraca wysokość jednego wierzchołka (schodki co vertex_spacing): łapy tonęłyby lub wisiały
	# nawet o 7 cm, więc wysokość jest interpolowana z czterech wierzchołków oczka.
	var sp := float(t3d.get("vertex_spacing"))
	var at := func(x: float, z: float) -> float:
		var h: float = tdata.call("get_height", Vector3(x, 0.0, z))
		return 0.0 if is_nan(h) else h
	height_fn = func(x: float, z: float) -> float:
		var gx := x / sp
		var gz := z / sp
		var x0 := (floorf(gx) + 0.001) * sp
		var z0 := (floorf(gz) + 0.001) * sp
		var fx := gx - floorf(gx)
		var fz := gz - floorf(gz)
		return lerpf(lerpf(at.call(x0, z0), at.call(x0 + sp, z0), fx), lerpf(at.call(x0, z0 + sp), at.call(x0 + sp, z0 + sp), fx), fz)
	_water.clear()
	for mi: MeshInstance3D in world.get_node("Rivers").find_children("Woda_*", "MeshInstance3D", false, false):
		for v: Vector3 in (mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
			var depth := v.y - float(height_fn.call(v.x, v.z))
			var key := Vector2i(roundi(v.x), roundi(v.z))
			_water[key] = maxf(float(_water.get(key, 0.0)), depth)
	var vc: Array = layout.get("village_center", [0, 0])
	_village = Vector2(vc[0], vc[1])
	var mon := world.get_node_or_null("KlasztorAlaSol") as Node3D
	_monastery = Vector2(mon.global_position.x, mon.global_position.z) if mon != null else Vector2.INF
	_index_castle(world)
	blocked_fn = is_blocked
	_index_trunks(world)
	build(null, player_node)
	records = plan_records(20262323)


## Pnie z Las/Pnie; promień kory z rodzaju i skali drzewa (kolizja ma stałe 0,38 m).
func _index_trunks(world: Node3D) -> void:
	_trunks.clear()
	var body := world.get_node_or_null("Las/Pnie") as StaticBody3D
	if body == null:
		return
	var bark := {}
	var radii := {"conifer": 0.33, "deciduous": 0.4, "autumn_tree": 0.36, "dead_tree": 0.34}
	for mmi: MultiMeshInstance3D in world.get_node("Las").find_children("*", "MultiMeshInstance3D", true, false):
		var mm := mmi.multimesh
		if mm == null or mm.mesh == null:
			continue
		var kind := mm.mesh.resource_path.get_file().get_basename()
		if not radii.has(kind):
			continue
		var base := _global_of(mmi)
		for i in mm.instance_count:
			var xf := base * mm.get_instance_transform(i)
			bark[Vector2i(roundi(xf.origin.x), roundi(xf.origin.z))] = float(radii[kind]) * xf.basis.get_scale().x
	for cs: CollisionShape3D in body.find_children("*", "CollisionShape3D", false, false):
		var p := _global_of(cs).origin
		var r := float(bark.get(Vector2i(roundi(p.x), roundi(p.z)), 0.38))
		var key := Vector2i(floori(p.x / 16.0), floori(p.z / 16.0))
		if not _trunks.has(key):
			_trunks[key] = []
		(_trunks[key] as Array).append({"pos": Vector3(p.x, p.y - 2.0, p.z), "radius": r, "body": body})


static func _global_of(n: Node3D) -> Transform3D:
	if n.is_inside_tree():
		return n.global_transform
	var t := n.transform
	var p := n.get_parent()
	while p is Node3D:
		t = (p as Node3D).transform * t
		p = p.get_parent()
	return t


func trunks_near(pos: Vector3, radius: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var c := Vector2i(floori(pos.x / 16.0), floori(pos.z / 16.0))
	var k := ceili(radius / 16.0)
	for dz in range(-k, k + 1):
		for dx in range(-k, k + 1):
			for t: Dictionary in _trunks.get(c + Vector2i(dx, dz), []):
				var p: Vector3 = t["pos"]
				if Vector2(p.x - pos.x, p.z - pos.z).length() <= radius:
					out.append(t)
	return out


func spawn_at(sp_id: StringName, pos: Vector3, yaw: float, seed_value: int = 1, pack: int = -1) -> WildlifeActor:
	var a := super(sp_id, pos, yaw, seed_value, pack)
	a.site_fn = trunks_near
	return a


func _index_castle(world: Node3D) -> void:
	_castle = PackedVector2Array()
	var node := world.get_node_or_null("Zamek") as Node3D
	var plan: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/world/castle_plan.json"))
	if node == null or not (plan is Dictionary):
		return
	var xf := _global_of(node)
	var poly := PackedVector2Array()
	for p: Array in (plan as Dictionary).get("obrys_muru", []):
		# Plan we współrzędnych Blendera: y na północ = -z w Godocie.
		var w := xf * Vector3(float(p[0]), 0.0, -float(p[1]))
		poly.append(Vector2(w.x, w.z))
	var grown := Geometry2D.offset_polygon(poly, 3.0)
	_castle = grown[0] if not grown.is_empty() else poly


func in_castle(x: float, z: float) -> bool:
	return not _castle.is_empty() and Geometry2D.is_point_in_polygon(Vector2(x, z), _castle)


func ground_height(x: float, z: float) -> float:
	return float(height_fn.call(x, z)) if height_fn.is_valid() else 0.0


func water_depth(x: float, z: float) -> float:
	return float(_water.get(Vector2i(roundi(x), roundi(z)), 0.0))


func in_enclave(x: float, z: float) -> bool:
	var p := Vector2(x, z)
	return p.distance_to(_village) < float(layout.get("village_radius", 30.0)) \
			or p.distance_to(_monastery) < float(layout.get("monastery_radius", 30.0))


func is_blocked(x: float, z: float) -> bool:
	return in_enclave(x, z) or in_castle(x, z) or water_depth(x, z) > WADE_DEPTH or absf(x) > 97.0 or absf(z) > 97.0


## Rekordy w formacie WildlifeDirector: członkowie grupy w spirali wokół stanowiska.
func plan_records(seed_value: int) -> Array[Dictionary]:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var out: Array[Dictionary] = []
	var pack := 0
	for g: Dictionary in layout.get("groups", []):
		var c := Vector2(g["pos"][0], g["pos"][1])
		var yaw := rng.randf() * TAU
		var placed := 0
		var i := 0
		while placed < int(g["count"]) and i < 60:
			var p := c + Vector2.from_angle(float(i) * 2.4) * (2.2 * sqrt(float(i)))
			i += 1
			if is_blocked(p.x, p.y):
				continue
			out.append({
				"species": StringName(String(g["species"])), "pos": Vector3(p.x, float(height_fn.call(p.x, p.y)), p.y),
				"yaw": yaw + rng.randf_range(-0.8, 0.8), "seed": rng.randi(), "pack": pack, "group": String(g["id"]),
				"biome": &"", "state": &"dormant", "respawn_at": 0.0, "node": null,
			})
			placed += 1
		pack += 1
	return out


func _physics_process(delta: float) -> void:
	super(delta)
	_patrol_t += delta
	if _patrol_t >= float(layout.get("patrol_every_sec", 45.0)):
		_patrol_t = 0.0
		advance_patrols()


## Spokojna wataha dostaje następny punkt terytorium (WildlifeActor wędruje wokół home_pos).
func advance_patrols() -> void:
	var groups: Array = layout.get("groups", [])
	for pack in groups.size():
		var pts: Array = (groups[pack] as Dictionary).get("patrol", [])
		if pts.size() < 2:
			continue
		var i := (int(_patrol_i.get(pack, 0)) + 1) % pts.size()
		_patrol_i[pack] = i
		var goal := Vector3(pts[i][0], float(height_fn.call(pts[i][0], pts[i][1])), pts[i][1])
		for a in active:
			if a.pack_id == pack and not a.is_dead and a.is_peaceful():
				a.home_pos = goal
