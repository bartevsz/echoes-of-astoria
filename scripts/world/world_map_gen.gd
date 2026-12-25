class_name WorldMapGen
extends RefCounted

## Generatory zawartości świata „world.blend” (reguły §14: czyść kontener przed generowaniem, owner po add_child).
## Każdy generator zajmuje WŁASNY kontener (Rivers, Las, Pola, Skaly) — ręcznie dodane węzły poza nimi
## (np. w kontenerze Rekwizyty) nigdy nie są ruszane. Wysokości czytane z Terrain3D (to, co widzi gracz),
## strefy z masek zapisanych w data/world/.

const WATER_MATERIAL := "res://data/world/world_map_water.tres"  # własna kopia, shared water.tres bez zmian
const VEG := "res://assets/models/vegetation/%s.res"
const BRIDGE_SCENE := "res://assets/models/farm/bridge.glb"
const REEDS_SCENE := "res://assets/models/farm/reeds.glb"
const ROCK_SCENES := [
	"res://assets/terrain3d/models/RockA.tscn",
	"res://assets/terrain3d/models/RockB.tscn",
	"res://assets/terrain3d/models/RockC.tscn",
]
const ROCK_HALF_HEIGHT: Array[float] = [3.7, 5.4, 7.3]
const SEED: int = 23122026


static func clear_container(c: Node) -> void:
	for ch in c.get_children():
		c.remove_child(ch)
		ch.free()


static func container(root: Node, name: String) -> Node3D:
	var c := root.get_node_or_null(name) as Node3D
	if c == null:
		c = Node3D.new()
		c.name = name
		root.add_child(c)
		c.owner = root
	clear_container(c)
	return c


static func own_tree(node: Node, owner_root: Node) -> void:
	node.owner = owner_root
	if node.scene_file_path.is_empty():
		for ch in node.get_children():
			own_tree(ch, owner_root)


static func ground(t3d: Node3D, data: WorldMapData, x: float, z: float) -> float:
	if t3d != null:
		var h: float = float((t3d.get("data") as Object).call("get_height", Vector3(x, 0.0, z)))
		if not is_nan(h):
			return h
	return data.height_at(x, z)


static func normal_at(t3d: Node3D, data: WorldMapData, x: float, z: float) -> Vector3:
	var e := 0.8
	var dx := ground(t3d, data, x + e, z) - ground(t3d, data, x - e, z)
	var dz := ground(t3d, data, x, z + e) - ground(t3d, data, x, z - e)
	return Vector3(-dx, 2.0 * e, -dz).normalized()


static func _in_bounds(x: float, z: float, margin: float = 3.0) -> bool:
	return absf(x) < 100.0 - margin and absf(z) < 100.0 - margin


## Czy punkt jest wolny od rzek (z brzegiem), platformy klasztoru i granicy mapy.
static func _free_of_water_and_monastery(data: WorldMapData, x: float, z: float, river_margin: float, mon_margin: float) -> bool:
	if not _in_bounds(x, z):
		return false
	if data.river_distance_exact(x, z) < 3.0 + river_margin:
		return false
	var l := WorldMapData.mon_local(Vector2(x, z), data.monastery["center"], float(data.monastery["yaw"]))
	return WorldMapData.platform_distance(l) > mon_margin


## Lustro wody jako siatka na węzłach terenu: tylko tam, gdzie teren leży pod poziomem wody (z marginesem jednego
## oczka, który chowa się pod brzegiem). Jeden węzeł na rzekę; każde oczko należy do bliższej rzeki (bez nakładania).
static func generate_rivers(root: Node3D, data: WorldMapData) -> int:
	var cont := container(root, "Rivers")
	var mat := load(WATER_MATERIAL) as Material
	var n := WorldMapData.N
	var level := PackedFloat32Array()
	level.resize(n * n)
	var owner_r := PackedInt32Array()
	owner_r.resize(n * n)
	owner_r.fill(-1)
	for j in range(n):
		for i in range(n):
			var idx := j * n + i
			if data.river_dist[idx] == INF:
				continue
			var p := WorldMapData.grid_to_world(i, j)
			var in_body := false
			for b: Dictionary in data.bodies:
				if WorldMapData.body_distance(b, p) <= 1.5:
					owner_r[idx] = int(b["river"])
					level[idx] = float(b["level"])
					in_body = true
					break
			if in_body:
				continue
			var sum := 0.0
			var weight := 0.0
			var best := INF
			for ri in range(data.rivers.size()):
				var pts: PackedVector2Array = data.rivers[ri]["points"]
				var d := INF
				var lvl := 0.0
				var near_k := 0
				for k in range(pts.size() - 1):
					var ab := pts[k + 1] - pts[k]
					var t := clampf((p - pts[k]).dot(ab) / maxf(ab.length_squared(), 1e-6), 0.0, 1.0)
					var dd := p.distance_to(pts[k] + ab * t)
					if dd < d:
						d = dd
						lvl = lerpf(data.water_level(ri, k), data.water_level(ri, k + 1), t)
						near_k = k
				var reach := WorldMapData.STREAM_FILL_M if ri == 0 and near_k < data.stream_count else float(data.rivers[ri]["width_m"]) * 0.5 + 4.5
				if d > reach:
					continue
				var w := 1.0 / pow(maxf(d, 0.3), 4.0)
				sum += lvl * w
				weight += w
				if d < best:
					best = d
					owner_r[idx] = ri
			if weight > 0.0:
				level[idx] = sum / weight
	for ri in range(data.rivers.size()):
		var verts := PackedVector3Array()
		var norms := PackedVector3Array()
		var uvs := PackedVector2Array()
		var indices := PackedInt32Array()
		var at := {}
		for j in range(n - 1):
			for i in range(n - 1):
				var c := [j * n + i, j * n + i + 1, (j + 1) * n + i, (j + 1) * n + i + 1]
				if owner_r[c[0]] != ri:
					continue
				var wet := false
				var all_in := true
				for q: int in c:
					if owner_r[q] < 0:
						all_in = false
					elif data.height[q] < level[q] + 0.02:
						wet = true
				if not (wet and all_in):
					continue
				var ids: Array[int] = []
				for q: int in c:
					if not at.has(q):
						at[q] = verts.size()
						@warning_ignore("integer_division")
						var p := WorldMapData.grid_to_world(q % n, q / n)
						verts.append(Vector3(p.x, level[q], p.y))
						norms.append(Vector3.UP)
						uvs.append(p / 8.0)
					ids.append(at[q])
				indices.append_array(PackedInt32Array([ids[0], ids[1], ids[2], ids[1], ids[3], ids[2]]))
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = norms
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_INDEX] = indices
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, mat)
		var mi := MeshInstance3D.new()
		mi.name = "Woda_" + String(data.rivers[ri]["id"])
		mi.mesh = mesh
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.set_meta("flow", "od źródła do ujścia: kolejne punkty ścieżki, poziom wody maleje")
		cont.add_child(mi)
		mi.owner = root
	_dress_water(cont, root, data)
	return data.rivers.size()


## Trzciny i kamienie na brzegach zbiorników; przy źródłach dodatkowo wychodnia skalna od strony „pod prąd”,
## spod której wypływa woda. Wysokości z danych (te same, które trafiają do Terrain3D).
static func _dress_water(cont: Node3D, root: Node, data: WorldMapData) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 7
	var reed := load(REEDS_SCENE) as PackedScene
	var boulder := load(VEG % "boulder") as Mesh  # „stone” to obsydian, na brzegu błyszczałby na czarno
	var n := 0
	for b: Dictionary in data.bodies:
		var c: Vector2 = b["center"]
		var pts: PackedVector2Array = data.rivers[int(b["river"])]["points"]
		var hw := float(data.rivers[int(b["river"])]["width_m"]) * 0.5
		var lake := String(b["id"]) == "jezioro"
		for i in range(150 if lake else 28):
			var a := rng.randf() * TAU
			var dir := Vector2(cos(a), sin(a))
			var r := 0.5
			while WorldMapData.body_distance(b, c + dir * r) < 0.0:
				r += 0.25
			var is_reed := rng.randf() < 0.68
			var p := c + dir * (r + (rng.randf_range(-1.0, 0.1) if is_reed else rng.randf_range(-0.3, 1.4)))
			# trzciny w kępach, a przy wpływie rzeki przerwa
			if WorldMapData.polyline_distance(pts, p) < hw + 1.2 or (is_reed and sin(a * 4.0 + float(b["wob"])) < -0.2):
				continue
			var inst: Node3D
			var y := data.height_at(p.x, p.y)
			var sc := rng.randf_range(0.75, 1.25)
			if is_reed:
				inst = reed.instantiate() as Node3D
				inst.name = "Trzciny_%d" % n
				y -= 0.05
			else:
				var mi := MeshInstance3D.new()
				mi.mesh = boulder
				mi.name = "Kamien_%d" % n
				mi.visibility_range_end = 150.0
				inst = mi
				y -= 0.08
			inst.transform = Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc, sc)), Vector3(p.x, y, p.y))
			cont.add_child(inst)
			inst.owner = root
			n += 1
		if lake:
			continue
		var up := (pts[0] - pts[3]).normalized()
		for i in range(5):
			var side := Vector2(-up.y, up.x) * (float(i) - 2.0) * 1.5
			var p2 := c + up * (float(b["rx"]) + 0.4 - absf(float(i) - 2.0) * 0.5) + side
			var model := 0 if i != 2 else 1
			var sc2 := rng.randf_range(0.2, 0.26) if i == 2 else rng.randf_range(0.13, 0.2)
			var rock := (load(ROCK_SCENES[model]) as PackedScene).instantiate() as Node3D
			rock.name = "Wychodnia_%s_%d" % [String(b["id"]), i]
			rock.transform = Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc2, sc2, sc2)),
					Vector3(p2.x, data.height_at(p2.x, p2.y) + ROCK_HALF_HEIGHT[model] * sc2 * 0.3, p2.y))
			cont.add_child(rock)
			rock.owner = root


# --- las -------------------------------------------------------------------------------------------

## Instancje jako zwykłe węzły MeshInstance3D pod węzłem-grupą (edytowalne pojedynczo w edytorze, testowalne bez GPU;
## MultiMesh zapisany z trybu headless traci bufor transformacji, bo serwer renderowania jest atrapą).
static func _multimesh(name: String, mesh: Mesh, xforms: Array[Transform3D], vis_end: float, shadows: bool) -> Node3D:
	var group := Node3D.new()
	group.name = name
	for i in range(xforms.size()):
		var mi := MeshInstance3D.new()
		mi.name = "%s_%d" % [name, i]
		mi.mesh = mesh
		mi.transform = xforms[i]
		mi.visibility_range_end = vis_end
		mi.visibility_range_end_margin = 20.0
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		if not shadows:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		group.add_child(mi)
	return group


## Dodaje grupę do kontenera i ustawia owner wszystkich dzieci (reguła §14).
static func _attach(cont: Node, group: Node3D, root: Node) -> void:
	cont.add_child(group)
	group.owner = root
	for ch in group.get_children():
		ch.owner = root


static func _jitter_points(data: WorldMapData, mask: String, spacing: float, rng: RandomNumberGenerator, erode_m: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var m: PackedByteArray = data.masks[mask]
	var x := -100.0 + spacing * 0.5
	while x < 100.0:
		var z := -100.0 + spacing * 0.5
		while z < 100.0:
			var p := Vector2(x + rng.randf_range(-0.45, 0.45) * spacing, z + rng.randf_range(-0.45, 0.45) * spacing)
			var ok := WorldMapData.mask_at(m, p.x, p.y)
			if ok and erode_m > 0.0:
				for off: Vector2 in [Vector2(erode_m, 0), Vector2(-erode_m, 0), Vector2(0, erode_m), Vector2(0, -erode_m)]:
					if not WorldMapData.mask_at(m, p.x + off.x, p.y + off.y):
						ok = false
						break
			if ok:
				out.append(p)
			z += spacing
		x += spacing
	return out


## Las w strefie zielonej: drzewa (iglaste, liściaste, jesienne, martwe) z pniami-kolizją, podszycie i kłody/kamienie.
static func generate_forest(root: Node3D, t3d: Node3D, data: WorldMapData) -> Dictionary:
	# Zagajniki pochodzą z build_world_village_forest.gd (forest_layout.json), a nie z maski: zostają bez zmian.
	# Po regeneracji lasu uruchom to narzędzie ponownie, bo ono robi polany, przecinki i miejsce pod fort.
	var groves := root.get_node_or_null("Las/Zagajniki")
	if groves != null:
		groves.get_parent().remove_child(groves)
	var cont := container(root, "Las")
	if groves != null:
		_attach(cont, groves, root)
		for c: Node in groves.get_children():
			c.owner = root
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 1
	var kinds := {"conifer": [] as Array[Transform3D], "deciduous": [] as Array[Transform3D], "autumn_tree": [] as Array[Transform3D], "dead_tree": [] as Array[Transform3D]}
	var trunks: Array[Vector3] = []
	for p in _jitter_points(data, "forest", 3.4, rng, 1.0):
		if not _free_of_water_and_monastery(data, p.x, p.y, 3.0, 8.0):
			continue
		var gy := ground(t3d, data, p.x, p.y)
		if data.slope_deg(p.x, p.y) > 30.0:
			continue
		var roll := rng.randf()
		var kind := "conifer" if roll < 0.55 else ("deciduous" if roll < 0.80 else ("autumn_tree" if roll < 0.92 else "dead_tree"))
		var sc := rng.randf_range(0.85, 1.3)
		var xf := Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc * rng.randf_range(0.92, 1.1), sc)), Vector3(p.x, gy - 0.15, p.y))
		(kinds[kind] as Array[Transform3D]).append(xf)
		trunks.append(Vector3(p.x, gy, p.y))
	var count := 0
	for kind: String in kinds:
		var arr: Array[Transform3D] = kinds[kind]
		if arr.is_empty():
			continue
		var mmi: Node3D = _multimesh("Drzewa_" + kind, load(VEG % kind) as Mesh, arr, 520.0, true)
		_attach(cont, mmi, root)
		count += arr.size()
	# pnie: jedna bryła statyczna, wspólny kształt walca
	var body := StaticBody3D.new()
	body.name = "Pnie"
	cont.add_child(body)
	body.owner = root
	var cyl := CylinderShape3D.new()
	cyl.radius = 0.38
	cyl.height = 4.0
	for i in range(trunks.size()):
		var cs := CollisionShape3D.new()
		cs.name = "Pien_%d" % i
		cs.shape = cyl
		cs.position = trunks[i] + Vector3(0.0, 2.0, 0.0)
		body.add_child(cs)
		cs.owner = root
	# podszycie: krzewy, kłody, kamienie
	var bushes: Array[Transform3D] = []
	var logs: Array[Transform3D] = []
	var stones: Array[Transform3D] = []
	for p in _jitter_points(data, "forest", 2.6, rng, 0.5):
		if not _free_of_water_and_monastery(data, p.x, p.y, 2.0, 6.0) or data.slope_deg(p.x, p.y) > 34.0:
			continue
		var gy2 := ground(t3d, data, p.x, p.y)
		var roll2 := rng.randf()
		var sc2 := rng.randf_range(0.8, 1.4)
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc2, sc2, sc2))
		var xf2 := Transform3D(basis, Vector3(p.x, gy2 - 0.05, p.y))
		if roll2 < 0.62:
			bushes.append(xf2)
		elif roll2 < 0.70:
			logs.append(xf2)
		elif roll2 < 0.80:
			stones.append(xf2)
	for pair: Array in [["Krzewy", "bush", bushes, 190.0], ["Kloda", "fallen_log", logs, 175.0], ["Kamienie", "stone", stones, 150.0]]:
		var a: Array[Transform3D] = pair[2]
		if a.is_empty():
			continue
		var mmi2: Node3D = _multimesh(String(pair[0]), load(VEG % String(pair[1])) as Mesh, a, float(pair[3]), false)
		_attach(cont, mmi2, root)
	return {"trees": count, "understory": bushes.size() + logs.size() + stones.size()}


## Spójne składowe maski (4-sąsiedztwo): etykiety i lista identyfikatorów.
static func _components(m: PackedByteArray) -> Dictionary:
	var n := WorldMapData.N
	var labels := PackedInt32Array()
	labels.resize(n * n)
	var ids: Array[int] = []
	var cur := 0
	for start in range(n * n):
		if m[start] == 0 or labels[start] != 0:
			continue
		cur += 1
		ids.append(cur)
		var stack: Array[int] = [start]
		labels[start] = cur
		while not stack.is_empty():
			var a: int = stack.pop_back()
			var ai := a % n
			@warning_ignore("integer_division")
			var aj := a / n
			for off: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var bi := ai + off.x
				var bj := aj + off.y
				if bi < 0 or bj < 0 or bi >= n or bj >= n:
					continue
				var b := bj * n + bi
				if m[b] != 0 and labels[b] == 0:
					labels[b] = cur
					stack.append(b)
	return {"labels": labels, "ids": ids}


# --- skały i góry (czerwone znaczniki, B50) --------------------------------------------------------------

## Głazy i odsłonięcia skalne w strefie czerwonej: modele RockA/B/C (z własną kolizją) + drobne kamienie.
static func generate_rocks(root: Node3D, t3d: Node3D, data: WorldMapData) -> int:
	var cont := container(root, "Skaly")
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 3
	var scenes: Array[PackedScene] = []
	for p: String in ROCK_SCENES:
		scenes.append(load(p) as PackedScene)
	var n := 0
	for p in _jitter_points(data, "rocks", 6.5, rng, 0.0):
		if rng.randf() > 0.55 or not _free_of_water_and_monastery(data, p.x, p.y, 2.0, 12.0):
			continue
		var model := rng.randi() % 3
		var sc := rng.randf_range(0.22, 0.62)
		if data.farm.road_distance(p) < 2.0 + sc * 6.0:
			continue  # głazy nie zastawiają drogi
		if data.bridge_distance(p) < 3.0 + sc * 6.0:
			continue
		var centre_y := ground(t3d, data, p.x, p.y)
		var gy := centre_y
		for off: Vector2 in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
			gy = minf(gy, ground(t3d, data, p.x + off.x * sc * 4.0, p.y + off.y * sc * 4.0) + sc * 1.0)
		gy = maxf(gy, centre_y - sc * 1.5)  # na stromym zboczu wkopany, ale nie schowany cały
		var inst := scenes[model].instantiate() as Node3D
		inst.name = "Skala_%d" % n
		inst.transform = Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc * rng.randf_range(0.8, 1.2), sc)), Vector3(p.x, gy + ROCK_HALF_HEIGHT[model] * sc * 0.45, p.y))
		cont.add_child(inst)
		inst.owner = root
		n += 1
	var stones: Array[Transform3D] = []
	for p in _jitter_points(data, "rocks", 2.4, rng, 0.0):
		if rng.randf() > 0.4 or not _free_of_water_and_monastery(data, p.x, p.y, 2.0, 10.0):
			continue
		var sc2 := rng.randf_range(0.7, 1.7)
		if data.farm.road_distance(p) < 1.4 + sc2 or data.bridge_distance(p) < 3.5:
			continue
		stones.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc2, sc2, sc2)), Vector3(p.x, ground(t3d, data, p.x, p.y) - 0.05, p.y)))
	if not stones.is_empty():
		var mmi: Node3D = _multimesh("Kamyki", load(VEG % "boulder") as Mesh, stones, 300.0, true)
		_attach(cont, mmi, root)
	return n


# --- most do klasztoru ------------------------------------------------------------------------------

static func place_bridge(root: Node3D) -> Node3D:
	var cont := container(root, "Most")
	var d := WorldMapData.BRIDGE_E - WorldMapData.BRIDGE_W
	var flat := Vector2(d.x, d.z).length()
	var inst := (load(BRIDGE_SCENE) as PackedScene).instantiate() as Node3D
	inst.name = "MostDoKlasztoru"
	inst.transform = Transform3D(Basis(Vector3.UP, atan2(-d.z, d.x)) * Basis(Vector3(0, 0, 1), atan2(d.y, flat)), WorldMapData.BRIDGE_W)
	cont.add_child(inst)
	inst.owner = root
	return inst


# --- klasztor, punkt startu, granica -------------------------------------------------------------------

static func place_monastery(root: Node3D, data: WorldMapData) -> Node3D:
	var old := root.get_node_or_null("KlasztorAlaSol")
	if old != null:
		root.remove_child(old)
		old.free()
	var dressing := WorldDressing.new()
	var pos: Vector3 = data.monastery["position"]
	var mon := dressing.bake_monastery(root, root, {"position": pos, "yaw": float(data.monastery["yaw"])})
	dressing.free()
	return mon


## Spawn: płasko, na otwartym terenie (poza lasem, polami, skałami, rzekami i platformą), blisko środka mapy.
static func find_spawn(data: WorldMapData) -> Vector3:
	var best := Vector3.ZERO
	var best_score := INF
	var x := -50.0
	while x <= 50.0:
		var z := -50.0
		while z <= 50.0:
			var ok := true
			for k: String in ["forest", "fields", "rocks", "monastery"]:
				if WorldMapData.mask_at(data.masks[k], x, z):
					ok = false
			if ok and data.river_distance_exact(x, z) > 14.0:
				var worst := 0.0
				for a in range(8):
					var ang := float(a) * TAU / 8.0
					worst = maxf(worst, data.slope_deg(x + cos(ang) * 5.0, z + sin(ang) * 5.0))
				worst = maxf(worst, data.slope_deg(x, z))
				var score := worst * 4.0 + Vector2(x, z).length() * 0.15
				if worst < 8.0 and score < best_score:
					best_score = score
					best = Vector3(x, data.height_at(x, z), z)
			z += 2.0
		x += 2.0
	return best


static func build_boundary(root: Node3D) -> StaticBody3D:
	var old := root.get_node_or_null("WorldBoundary")
	if old != null:
		root.remove_child(old)
		old.free()
	var body := StaticBody3D.new()
	body.name = "WorldBoundary"
	root.add_child(body)
	body.owner = root
	var defs := [
		["Polnoc", Vector3(0, 40, -101.5), Vector3(206, 120, 3)],
		["Poludnie", Vector3(0, 40, 101.5), Vector3(206, 120, 3)],
		["Wschod", Vector3(101.5, 40, 0), Vector3(3, 120, 206)],
		["Zachod", Vector3(-101.5, 40, 0), Vector3(3, 120, 206)],
		["Dno", Vector3(0, -40, 0), Vector3(240, 2, 240)],
	]
	for d: Array in defs:
		var cs := CollisionShape3D.new()
		cs.name = String(d[0])
		var bx := BoxShape3D.new()
		bx.size = d[2]
		cs.shape = bx
		cs.position = d[1]
		body.add_child(cs)
		cs.owner = root
	return body
