extends SceneTree
## Rozmieszczenie skał pod węzłem Skaly (i wychodni przy źródłach) nowym zestawem assets/models/rocks.
## Czyta scenę world_map tylko do odczytu i zapisuje plan do JSON (env ROCK_PLAN); scenę modyfikuje
## assets/blender/splice_rocks.py (tekstowo, bez przepakowywania całej sceny).

const DIR := "res://assets/models/rocks/"
const SEED := 20261223
const SOLID := ["boulder_a", "boulder_b", "boulder_c", "slab_a", "slab_b", "outcrop_a", "outcrop_b"]

var data: WorldMapData
var t3d: Node3D
var rng := RandomNumberGenerator.new()
var meshes := {}
var keep_out: Array[Vector3] = []


## Wysokość z promienia w kolizję terenu: get_height potrafi na zboczach różnić się od widocznej siatki o 0,6-0,8 m,
## przez co skały wisiały w powietrzu. Bierzemy niższą z obu wartości.
func h(x: float, z: float) -> float:
	var v := float((t3d.get("data") as Object).call("get_height", Vector3(x, 0, z)))
	v = 0.0 if is_nan(v) else v
	var q := PhysicsRayQueryParameters3D.create(Vector3(x, 150.0, z), Vector3(x, -80.0, z), 1)
	var skip: Array[RID] = []
	for i in 24:
		q.exclude = skip
		var hit := t3d.get_world_3d().direct_space_state.intersect_ray(q)
		if hit.is_empty():
			break
		if "Terrain3D" in str(hit["collider"]):
			return minf(v, (hit["position"] as Vector3).y)
		skip.append(hit["rid"])
	return v


func gh(x: float, z: float) -> float:
	var v := float((t3d.get("data") as Object).call("get_height", Vector3(x, 0, z)))
	return 0.0 if is_nan(v) else v


## Drobnica tylko tam, gdzie siatka i get_height są zgodne; inaczej wisiałaby albo „zapadała się” (test świata).
func steady(x: float, z: float) -> bool:
	return gh(x, z) - h(x, z) < 0.35


func normal_at(x: float, z: float, e: float = 1.0) -> Vector3:
	return Vector3(h(x - e, z) - h(x + e, z), 2.0 * e, h(x, z - e) - h(x, z + e)).normalized()


func verts(id: String) -> PackedVector3Array:
	if not meshes.has(id):
		var n := (load(DIR + id + ".tscn") as PackedScene).instantiate()
		var mesh := (n.get_node("Mesh") as MeshInstance3D).mesh
		meshes[id] = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		n.free()
	return meshes[id]


func basis_for(n: Vector3, blend: float, yaw: float, scale: Vector3) -> Basis:
	var up := Vector3.UP.lerp(n, blend).normalized()
	var tilt := Basis(Quaternion(Vector3.UP, up))
	return tilt * Basis(Vector3.UP, yaw) * Basis.from_scale(scale)


## Obrys przy linii gruntu: w 20 sektorach najdalszy od osi wierzchołek z dolnej połowy części nadziemnej.
func rim(id: String) -> PackedVector3Array:
	var pts := verts(id)
	var top := 0.0
	var low := 0.0
	for v in pts:
		top = maxf(top, v.y)
		low = minf(low, v.y)
	var best := {}
	for v in pts:
		if v.y < low * 0.45 or v.y > top * 0.2:
			continue
		var k := int((atan2(v.z, v.x) + PI) / TAU * 20.0) % 20
		if not best.has(k) or Vector2(v.x, v.z).length() > Vector2(best[k].x, best[k].z).length():
			best[k] = v
	return PackedVector3Array(best.values())


## Opuszcza skałę, aż cały obrys jest pod terenem. Zwraca {} gdy wymagałoby to schowania > 65% bryły.
func seat(id: String, basis: Basis, x: float, z: float) -> Dictionary:
	var origin := Vector3(x, h(x, z), z)
	var sink := 0.0
	for v in rim(id):
		var w := origin + basis * v
		sink = maxf(sink, w.y - (h(w.x, w.z) - 0.18))   # zapas na grubsze LOD terenu z daleka
	origin.y -= sink
	var lo := INF
	var hi := -INF
	for v in verts(id):
		var y := (origin + basis * v).y
		lo = minf(lo, y)
		hi = maxf(hi, y)
	var buried := (h(x, z) - lo) / maxf(hi - lo, 0.001)
	if buried > 0.65 or hi < h(x, z) + 0.25:
		return {}
	return {"xf": Transform3D(basis, origin), "buried": buried}


func radius_of(id: String, sc: float) -> float:
	var r := 0.0
	for v in verts(id):
		r = maxf(r, Vector2(v.x, v.z).length())
	return r * sc


func clear(p: Vector2, r: float) -> bool:
	if absf(p.x) > 99.0 - r or absf(p.y) > 99.0 - r:
		return false
	if data.farm.road_distance(p) < r + 1.3 or data.bridge_distance(p) < r + 2.5:
		return false
	var l := WorldMapData.mon_local(p, data.monastery["center"], float(data.monastery["yaw"]))
	if WorldMapData.platform_distance(l) < r + 1.0:
		return false
	for q in keep_out:
		if Vector2(q.x, q.z).distance_to(p) < r + q.y:
			return false
	return true


func pick(list: Array) -> String:
	return list[rng.randi() % list.size()]


func _initialize() -> void:
	rng.seed = SEED
	data = WorldMapData.new()
	data.load_all()
	var scene := (load("res://scenes/world/world_map.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	for i in 10:
		await physics_frame
	t3d = scene.get_node("Terrain/Terrain3D")
	# wrogowie i mieszkańcy: y = promień wolny wokół punktu
	for group: String in ["Wrogowie", "Mieszkancy"]:
		var g := scene.get_node_or_null(group)
		if g == null:
			continue
		for n: Node3D in g.find_children("*", "Node3D", true, false):
			if n is Marker3D or (group == "Mieszkancy" and not n.scene_file_path.is_empty()):
				keep_out.append(Vector3(n.global_position.x, 1.5, n.global_position.z))
	var sources: Array[Vector3] = []
	for n: Node3D in scene.get_node("Skaly").get_children():
		if String(n.name).begins_with("Skala_"):
			sources.append(n.global_position)
	var rocks: Array = []
	var loose: Array = []
	var placed: Array[Vector3] = []  # x, promień, z
	var buried: Array[float] = []
	for src in sources:
		var p := Vector2(src.x, src.z)
		var avg := 0.0
		for k in 8:
			var d := Vector2.from_angle(TAU * k / 8.0) * 5.0
			avg += h(p.x + d.x, p.y + d.y) / 8.0
		var ridge := h(p.x, p.y) - avg > 0.8
		var n := normal_at(p.x, p.y, 1.5)
		var slope := rad_to_deg(acos(clampf(n.y, -1.0, 1.0)))
		var done := false
		# Na grani: co druga skała znika (zostaje rumosz), reszta to niskie płyty.
		if not ridge or rng.randf() < 0.45:
			for attempt in 8:
				var id := ""
				var sc := 1.0
				if ridge:
					id = pick(["slab_a", "slab_b"])
					sc = rng.randf_range(0.45, 0.75)
				elif slope > 26.0:
					id = pick(["outcrop_a", "outcrop_b", "slab_b", "boulder_a", "boulder_c"])
					sc = rng.randf_range(0.65, 1.2)
				else:
					id = pick(["boulder_a", "boulder_b", "boulder_c", "slab_a", "boulder_a"])
					sc = exp(rng.randf_range(log(0.5), log(1.3)))
				sc *= pow(0.88, attempt)
				var basis := basis_for(n, 0.7, rng.randf() * TAU, Vector3(sc, sc * rng.randf_range(0.85, 1.12), sc))
				basis = Basis(Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized(), deg_to_rad(rng.randf_range(-7, 7))) * basis
				var at := p + Vector2(rng.randf_range(-0.7, 0.7), rng.randf_range(-0.7, 0.7))
				var r := radius_of(id, sc)
				# skała musi zostać w czerwonej strefie (test świata)
				if not WorldMapData.mask_at(data.masks["rocks"], at.x, at.y):
					at = p
				if not clear(at, r):
					continue
				var s := seat(id, basis, at.x, at.y)
				if s.is_empty():
					continue
				rocks.append([id, s["xf"]])
				buried.append(s["buried"])
				placed.append(Vector3(at.x, r, at.y))
				done = true
				break
		# Rumosz i drobne kamienie po stoku w dół od skały (albo zamiast niej na grani).
		var down := Vector2(n.x, n.z).normalized() if slope > 4.0 else Vector2.from_angle(rng.randf() * TAU)
		var main_r: float = placed[-1].y if done else 0.6
		# Na grani bez drobnicy: na tle nieba wyglądałaby na zawieszoną.
		if not ridge and rng.randf() < (0.75 if done else 0.6):
			var id := pick(["scree_a", "scree_b"])
			var sc := rng.randf_range(0.7, 1.15)
			var at := p + down.rotated(rng.randf_range(-0.5, 0.5)) * (main_r + rng.randf_range(0.6, 1.8))
			if steady(at.x, at.y) and clear(at, radius_of(id, sc) * 0.5):
				var gn := normal_at(at.x, at.y, 1.2)
				loose.append(["Rumosz", id, Transform3D(basis_for(gn, 1.0, rng.randf() * TAU, Vector3.ONE * sc), Vector3(at.x, h(at.x, at.y) - 0.03, at.y))])
		for i in (0 if ridge else rng.randi_range(0, 2 if done else 1)):
			var at := p + Vector2.from_angle(rng.randf() * TAU) * (main_r + rng.randf_range(0.1, 1.6))
			var sc := rng.randf_range(0.45, 1.25)
			if steady(at.x, at.y) and clear(at, 0.4 * sc):
				var gn := normal_at(at.x, at.y)
				loose.append(["Kamien", "stone_a", Transform3D(basis_for(gn, 0.9, rng.randf() * TAU, Vector3.ONE * sc), Vector3(at.x, h(at.x, at.y) - 0.1 * sc, at.y))])
	# wychodnie przy źródłach rzek (Rivers) — ta sama pozycja, nowe modele
	var outcrops := {}
	for n: Node3D in scene.get_node("Rivers").find_children("Wychodnia_*", "Node3D", true, false):
		var id := pick(["boulder_a", "boulder_c", "slab_b"]) if not String(n.name).ends_with("_2") else "outcrop_a"
		var sc := rng.randf_range(0.4, 0.6)
		var basis := basis_for(normal_at(n.global_position.x, n.global_position.z), 0.6, rng.randf() * TAU, Vector3.ONE * sc)
		var s := seat(id, basis, n.global_position.x, n.global_position.z)
		var xf: Transform3D = s["xf"] if not s.is_empty() else Transform3D(basis, Vector3(n.global_position.x, h(n.global_position.x, n.global_position.z), n.global_position.z))
		var parent := n.get_parent() as Node3D
		outcrops[String(n.name)] = [id, var_to_str(parent.global_transform.affine_inverse() * xf)]
	# stare „Kamyki_N” (414 brył o szerokości 1,6-4,7 m na stokach: to one wyglądały jak rozsypane głazy) splice usuwa
	var out := {"rocks": [], "loose": [], "outcrops": outcrops}
	for r in rocks:
		out["rocks"].append([r[0], var_to_str(r[1])])
	for r in loose:
		out["loose"].append([r[0], r[1], var_to_str(r[2])])
	FileAccess.open(OS.get_environment("ROCK_PLAN"), FileAccess.WRITE).store_string(JSON.stringify(out, "\t"))
	buried.sort()
	print("PLAN sources=%d rocks=%d loose=%d outcrops=%d buried=%.2f/%.2f/%.2f keep_out=%d" % [sources.size(), rocks.size(), loose.size(), outcrops.size(), buried[0], buried[buried.size() / 2], buried[-1], keep_out.size()])
	quit()
