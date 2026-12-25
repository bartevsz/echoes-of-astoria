extends SceneTree

## Składa dwie sceny:
##   scenes/world/fort_castle.tscn: sam zamek do wstawienia na mapę (strefy, wykończenie, przejścia, rekwizyty i światła
##   z data/world/castle_interiors.json, sondy); bez słońca, środowiska, gruntu i gracza, wszystko względem korzenia;
##   scenes/tools/castle_preview.tscn: podgląd = instancja zamku + środowisko world_map, grunt z fosą, gracz i HUD.
## Brakujące pliki innych agentów pomija i wypisuje. Można uruchamiać wielokrotnie:
##   godot --headless --path . -s res://scripts/tools/build_castle_scene.gd
## Gdy scena zamku była od ostatniego składania zmieniona ręcznie (inny skrót niż w data/world/fort_castle_scene.lock),
## skrypt odmawia; OVERWRITE=1 nadpisuje, a poprzednia wersja trafia obok jako fort_castle.tscn.bak.

const TARGET := "res://scenes/world/fort_castle.tscn"
const PREVIEW := "res://scenes/tools/castle_preview.tscn"
const LOCK := "res://data/world/fort_castle_scene.lock"
const GROUND_MESH := "res://data/world/fort_castle_ground.res"
const PATH_MESH := "res://data/world/fort_castle_path.res"
const PLAN := "res://data/world/castle_plan.json"
const INTERIORS := "res://data/world/castle_interiors.json"
const DIR := "res://assets/models/castle/"
const ENV := "res://data/world/world_map_environment.tres"
const CASTLE_ENV := "res://data/world/fort_castle_environment.tres"
const TRIMS := "res://data/world/fort_castle_trims/"
const CAMERA_ATTRIBUTES := "res://data/world/world_map_camera_attributes.tres"
const SceneParts := preload("res://scripts/tools/scene_parts.gd")
const LightingRig := preload("res://scripts/world/lighting_rig.gd")

const SPAWN := Vector3(46.0, 0.02, 4.4)
## Fosa: dno -4 m do FLOOR_T od lica muru, dalej skarpa ok. 32° (da się z niej wyjść wszędzie) do poziomu gruntu.
const MOAT_Y: float = -4.0
const FLOOR_T: float = 10.0
const BANK_T: float = 16.5
const WORLD_R: float = 92.0
## Płomienie dokładane do modeli, które mają tylko żar: model -> [podstawa względem MARK_flame, promień, wysokość].
const FLAMES := {"wall_torch": [-0.10, 0.12, 0.42], "fireplace_great": [-0.40, 0.30, 0.70], "forge": [-0.12, 0.17, 0.34], "stone_brazier": [-0.08, 0.30, 0.72]}
const FLAME_SHADER := "res://shaders/castle_flame.gdshader"
const FLAME_MATERIAL := "res://data/world/fort_castle_flame.tres"
## Wnętrza: [nazwa, prostokąt planu x0 y0 x1 y1, z0, z1, kolor półmroku, siła].
const PROBES := [
	["Palas", [-16.0, -18.5, 5.2, -6.5], -0.1, 7.9, "#8a7458", 0.10], ["PalasKomnaty", [-16.0, -18.5, 5.2, -6.5], 7.95, 11.8, "#8a7458", 0.09],
	["PalasStrych", [-16.0, -18.5, 5.2, -6.5], 11.9, 19.8, "#6a625a", 0.05], ["Loch", [-16.0, -18.5, 5.2, -6.5], -4.1, -0.35, "#5a6268", 0.035],
	["Donzon", [-25.8, -8.3, -18.2, -0.7], -0.1, 27.8, "#7d7468", 0.08], ["Przybudowka", [-24.2, -16.7, -17.0, -9.5], -4.1, 7.6, "#5f6468", 0.04],
	["WiezaSE", [20.2, -18.05, 28.4, -9.85], -0.1, 19.8, "#7d7468", 0.08], ["WiezaNE", [20.1, 3.7, 28.3, 11.9], -4.1, 23.8, "#7d7468", 0.07],
	["WiezaNW", [-26.3, 6.2, -18.1, 14.4], -0.1, 23.8, "#7d7468", 0.08], ["Mechanizm", [27.7, -9.5, 33.8, 0.7], 7.9, 11.6, "#7d7468", 0.08],
	["Wartownia", [27.8, -9.4, 33.7, -7.2], -0.1, 3.6, "#7d7468", 0.07], ["Odzwierny", [27.8, -1.6, 33.7, 0.6], -0.1, 3.6, "#7d7468", 0.07],
	["Koszary", [-12.7, 11.3, -4.3, 16.1], -0.1, 3.2, "#8a7458", 0.09], ["Cysterna", [5.0, -2.0, 14.0, 7.0], -4.6, -0.4, "#4e6270", 0.04],
	["TunelZachod", [5.5, -9.8, 10.4, -1.9], -4.1, -1.6, "#4e5a60", 0.025], ["TunelWschod", [13.8, 1.6, 19.6, 8.7], -4.1, -1.6, "#4e5a60", 0.025]]

var scene: Node3D
var plan: Dictionary
var skipped: Dictionary = {}
var flame_meshes: Dictionary = {}
var flame_material: ShaderMaterial = null


func _initialize() -> void:
	await process_frame
	var old := FileAccess.get_md5(TARGET) if FileAccess.file_exists(TARGET) else ""
	if old != "" and OS.get_environment("OVERWRITE") != "1" and FileAccess.file_exists(LOCK) and FileAccess.get_file_as_string(LOCK).strip_edges() != old:
		print("scena zmieniona ręcznie od ostatniego składania; OVERWRITE=1 nadpisuje (kopia: %s.bak)" % TARGET)
		quit(1)
		return
	plan = JSON.parse_string(FileAccess.get_file_as_string(PLAN))
	scene = Node3D.new()
	scene.name = "FortCastle"
	scene.set_script(load("res://scripts/world/fort_castle.gd"))
	flame_material = ShaderMaterial.new()
	flame_material.shader = load(FLAME_SHADER)
	ResourceSaver.save(flame_material, FLAME_MATERIAL)
	flame_material.take_over_path(FLAME_MATERIAL)
	_zones()
	_trims()
	_doors()
	_interiors()
	_probes()
	if old != "":
		DirAccess.copy_absolute(ProjectSettings.globalize_path(TARGET), ProjectSettings.globalize_path(TARGET + ".bak"))
	var err := _save(TARGET)
	if err == OK:
		var f := FileAccess.open(LOCK, FileAccess.WRITE)
		f.store_string(FileAccess.get_md5(TARGET))
		f.close()
		scene.free()
		scene = Node3D.new()
		scene.name = "CastlePreview"
		scene.set_script(load("res://scripts/world/castle_preview.gd"))
		_lighting()
		_ground()
		_add(scene, (load(TARGET) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE), "FortCastle")
		_player()
		err = _save(PREVIEW)
	for path: String in skipped:
		print("BRAK %s (pominięto x%d)" % [path, skipped[path]])
	scene.free()
	quit(0 if err == OK else 1)


func _save(path: String) -> int:
	var packed := PackedScene.new()
	var err := packed.pack(scene)
	if err == OK:
		err = ResourceSaver.save(packed, path)
	if err == OK:
		packed.take_over_path(path)
	print("zapis %s: %s, węzłów %d" % [path, error_string(err), _count(scene)])
	return err


func _count(n: Node) -> int:
	var c := 1
	for k in n.get_children():
		c += _count(k)
	return c


func _add(parent: Node, node: Node, node_name: String) -> Node:
	node.name = node_name.validate_node_name()
	parent.add_child(node)
	node.owner = scene
	return node


func _group(node_name: String, parent: Node = null) -> Node3D:
	return _add(parent if parent != null else scene, Node3D.new(), node_name) as Node3D


## Układ planu (x wschód, y północ, z góra) -> Godot.
static func at(x: float, y: float, z: float) -> Vector3:
	return Vector3(x, z, -y)


func _instance(path: String) -> Node3D:
	var packed: PackedScene = null
	if ResourceLoader.exists(path):
		packed = load(path) as PackedScene
	if packed == null:
		skipped[path] = int(skipped.get(path, 0)) + 1
		return null
	return packed.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE) as Node3D


# --- światło dzienne ---------------------------------------------------------------------------------------------------
func _lighting() -> void:
	var env := WorldEnvironment.new()
	# Środowisko world_map z jedną różnicą: bez mgły wysokościowej, która zaczyna się na -1 m i zalewa loch (-4 m)
	# jasnym oparem. Na world_map tę samą mgłę usuwa pod ziemią castle_grounds.gd.
	var own := (load(ENV) as Environment).duplicate() as Environment
	own.fog_height_density = 0.0
	ResourceSaver.save(own, CASTLE_ENV)
	own.take_over_path(CASTLE_ENV)
	env.environment = own
	env.camera_attributes = load(CAMERA_ATTRIBUTES) as CameraAttributes
	_add(scene, env, "WorldEnvironment")
	# Te same wartości, które world_map dostaje w grze z LightingRig.
	var sun := SceneParts.sun()
	LightingRig.apply_sun(sun)
	_add(scene, sun, "Sun")
	var fill := SceneParts.sky_bounce_fill()
	fill.light_energy = LightingRig.FILL_ENERGY
	_add(scene, fill, "SkyBounceFill")


# --- otoczenie ---------------------------------------------------------------------------------------------------------
## Odległość zewnętrznego obrysu muru od środka zamku w kierunku phi (układ planu).
func _outline_r(phi: float) -> float:
	var d := Vector2(cos(phi), sin(phi))
	var poly: Array = plan["obrys_muru"]
	var best := 0.0
	for i in poly.size():
		var a := Vector2(poly[i - 1][0], poly[i - 1][1])
		var b := Vector2(poly[i][0], poly[i][1])
		var hit: Variant = Geometry2D.segment_intersects_segment(Vector2.ZERO, d * 200.0, a, b)
		if hit != null:
			best = maxf(best, (hit as Vector2).length())
	return best


func _height(p: Vector2, t: float, noise: FastNoiseLite) -> float:
	if t <= FLOOR_T:
		return MOAT_Y + noise.get_noise_2d(p.x * 3.0, p.y * 3.0) * 0.12 * clampf(t, 0.0, 1.0)
	if t < BANK_T:
		return lerpf(MOAT_Y, -0.02, (t - FLOOR_T) / (BANK_T - FLOOR_T))
	var far := smoothstep(BANK_T + 6.0, 60.0, t)
	# Droga z mostu wychodzi na równy grunt.
	var road := smoothstep(4.0, 14.0, absf(p.y + 4.4)) if p.x > 0.0 else 1.0
	return -0.02 + (noise.get_noise_2d(p.x, p.y) * 4.5 + 2.0) * far * lerpf(0.25, 1.0, road) + smoothstep(60.0, 140.0, t) * 9.0


func _ground() -> void:
	var holder := _group("Otoczenie")
	var noise := FastNoiseLite.new()
	noise.seed = 1212
	noise.frequency = 0.018
	noise.fractal_octaves = 3
	var rings: Array[float] = [-0.6, 2.0, 5.0, 8.0, FLOOR_T, 11.6, 13.3, 15.0, BANK_T, 18.0, 21.0, 26.0, 32.0, 40.0, 50.0, 62.0, 78.0, 100.0, 135.0, 190.0]
	const N := 144
	var pts: PackedVector3Array = []
	for t: float in rings:
		for i in N:
			var phi := TAU * i / N
			var p := Vector2(cos(phi), sin(phi)) * (_outline_r(phi) + t)
			pts.append(at(p.x, p.y, _height(p, t, noise)))
	var mesh := ArrayMesh.new()
	var bank := rings.find(BANK_T)
	for part in 2:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for k in range(0 if part == 0 else bank, bank if part == 0 else rings.size() - 1):
			for i in N:
				var j := (i + 1) % N
				for v: int in [k * N + i, k * N + j, (k + 1) * N + i, k * N + j, (k + 1) * N + j, (k + 1) * N + i]:
					st.set_smooth_group(0)
					st.set_uv(Vector2(pts[v].x, pts[v].z) / 3.0)
					st.add_vertex(pts[v])
		st.index()
		st.generate_normals()
		st.generate_tangents()
		st.set_material(_ground_material("dirt" if part == 0 else "grass"))
		st.commit(mesh)
	ResourceSaver.save(mesh, GROUND_MESH)
	mesh.take_over_path(GROUND_MESH)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	_add(holder, mi, "Grunt")
	var body := StaticBody3D.new()
	_add(holder, body, "GruntZderzenia")
	var cs := CollisionShape3D.new()
	cs.shape = mesh.create_trimesh_shape()
	_add(body, cs, "Ksztalt")
	_road(holder, noise)
	# Niewidzialna granica świata.
	var edge := StaticBody3D.new()
	_add(holder, edge, "GranicaSwiata")
	for i in 24:
		var a := TAU * i / 24.0
		var wall := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(1.0, 60.0, TAU * WORLD_R / 24.0 + 1.0)
		wall.shape = box
		wall.position = Vector3(cos(a) * WORLD_R, 15.0, sin(a) * WORLD_R)
		wall.rotation.y = -a
		_add(edge, wall, "Sciana_%02d" % i)


## Ubita droga od mostu na wschód.
func _road(holder: Node3D, noise: FastNoiseLite) -> void:
	const N := 24
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in N:
		for side: float in [-1.0, 1.0]:
			var p := Vector2(48.95 + i * 1.8, -4.4 + side * (2.1 + 0.25 * sin(i * 1.7 + side)))
			st.set_uv(Vector2(side * 0.9, i * 0.75))
			st.set_normal(Vector3.UP)
			st.add_vertex(at(p.x, p.y, _height(p, p.length() - _outline_r(p.angle()), noise) + 0.04))
	for i in N - 1:
		for v: int in [i * 2, i * 2 + 1, i * 2 + 2, i * 2 + 1, i * 2 + 3, i * 2 + 2]:
			st.add_index(v)
	st.generate_tangents()
	st.set_material(_ground_material("dirt"))
	var mesh := st.commit()
	ResourceSaver.save(mesh, PATH_MESH)
	mesh.take_over_path(PATH_MESH)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_add(holder, mi, "Droga")


func _ground_material(kind: String) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	var base := "res://assets/textures/ground/path" if kind == "dirt" else "res://assets/textures/terrain_grass"
	m.resource_name = "FortCastle_" + kind
	m.albedo_texture = load(base + "_albedo.png") as Texture2D
	m.normal_enabled = true
	m.normal_texture = load(base + "_normal.png") as Texture2D
	m.roughness = 0.95
	m.albedo_color = Color(0.62, 0.6, 0.56) if kind == "dirt" else Color(0.72, 0.74, 0.68)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


# --- modele zamku ------------------------------------------------------------------------------------------------------
func _zones() -> void:
	var zones := _group("Strefy")
	for f in _models("castle_"):
		var node := _instance(DIR + f)
		if node != null and f != "castle_doors.glb":
			_add(zones, node, f.trim_suffix(".glb").trim_prefix("castle_"))


func _models(prefix: String) -> Array[String]:
	var out: Array[String] = []
	for f in ResourceLoader.list_directory(DIR):
		if f.begins_with(prefix) and f.ends_with(".glb"):
			out.append(f)
	out.sort()
	return out


## Wykończenie jest w GLB jedną siatką na budynek (wieze: na trzy wieże). Tu dzieli się je na pokoje, żeby
## CastleVisibility mogło chować piętra; każdy trójkąt trafia do pokoju najbliższego swojemu środkowi.
func _trims() -> void:
	var holder := _group("Wykonczenie")
	var rooms := CastleVisibility.read_rooms()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TRIMS))
	for f in _models("interior_trim_"):
		var src := _instance(DIR + f)
		if src == null:
			continue
		var tag := f.trim_suffix(".glb").trim_prefix("interior_trim_")
		for n: Node in src.find_children("*", "MeshInstance3D", true, false):
			_split_trim(holder, rooms, n as MeshInstance3D, tag)
		for n: Node in src.find_children("*", "CollisionShape3D", true, false):
			var body := (n as CollisionShape3D).get_parent() as Node3D
			var xf := body.transform * (n as CollisionShape3D).transform
			var points := ((n as CollisionShape3D).shape as ConvexPolygonShape3D).points
			var box := AABB(xf * points[0], Vector3.ZERO)
			for p in points:
				box = box.expand(xf * p)
			var room := _room_group(holder, CastleVisibility.room_at(rooms, box.get_center()))
			var own := StaticBody3D.new()
			own.transform = body.transform
			_add(room, own, "Zderzenie_%s_%d" % [tag, room.get_child_count()])
			var cs := CollisionShape3D.new()
			cs.shape = (n as CollisionShape3D).shape.duplicate()
			cs.transform = (n as CollisionShape3D).transform
			_add(own, cs, "Ksztalt")
		src.free()


func _room_group(holder: Node3D, room: String) -> Node3D:
	var node_name := room.validate_node_name()
	var out := holder.get_node_or_null(NodePath(node_name)) as Node3D
	return out if out != null else _group(room, holder)


func _split_trim(holder: Node3D, rooms: Dictionary, mi: MeshInstance3D, tag: String) -> void:
	var parts := {}                                      # pokój -> ArrayMesh
	for s in mi.mesh.get_surface_count():
		var arrays := mi.mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var by_room := {}
		for t in range(0, index.size(), 3):
			var c := mi.transform * ((verts[index[t]] + verts[index[t + 1]] + verts[index[t + 2]]) / 3.0)
			var room := CastleVisibility.room_at(rooms, c)
			if not by_room.has(room):
				by_room[room] = PackedInt32Array()
			var list: PackedInt32Array = by_room[room]
			list.append_array([index[t], index[t + 1], index[t + 2]])
			by_room[room] = list
		for room: String in by_room:
			if not parts.has(room):
				parts[room] = ArrayMesh.new()
			var mesh := parts[room] as ArrayMesh
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _pick(arrays, by_room[room]))
			mesh.surface_set_material(mesh.get_surface_count() - 1, mi.mesh.surface_get_material(s))
	for room: String in parts:
		var path := TRIMS + "%s_%s.res" % [tag, room]
		ResourceSaver.save(parts[room], path)
		(parts[room] as ArrayMesh).take_over_path(path)
		var out := MeshInstance3D.new()
		out.mesh = parts[room]
		out.transform = mi.transform
		_add(_room_group(holder, room), out, "Wykonczenie_" + tag)


## Tablice powierzchni ograniczone do podanych trójkątów, bez nieużywanych wierzchołków.
static func _pick(arrays: Array, index: PackedInt32Array) -> Array:
	var index_map := {}
	var used: PackedInt32Array = []
	var fresh: PackedInt32Array = []
	for i in index:
		if not index_map.has(i):
			index_map[i] = used.size()
			used.append(i)
		fresh.append(index_map[i])
	var total := (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	for k in Mesh.ARRAY_MAX:
		if arrays[k] == null or k == Mesh.ARRAY_INDEX:
			continue
		@warning_ignore("integer_division")
		var step: int = arrays[k].size() / total
		var part: Variant = arrays[k].duplicate()
		part.resize(used.size() * step)
		for v in used.size():
			for c in step:
				part[v * step + c] = arrays[k][used[v] * step + c]
		out[k] = part
	out[Mesh.ARRAY_INDEX] = fresh
	return out


func _doors() -> void:
	var d := Node3D.new()
	d.set_script(load("res://scripts/world/castle_doors.gd"))
	_add(scene, d, "Przejscia")


# --- wyposażenie i światła ---------------------------------------------------------------------------------------------
func _interiors() -> void:
	var props := _group("Wyposazenie")
	var lights := _group("Swiatla")
	if not FileAccess.file_exists(INTERIORS):
		skipped[INTERIORS] = 1
		return
	var data := JSON.parse_string(FileAccess.get_file_as_string(INTERIORS)) as Dictionary
	var by_id := {}
	var lit := {}
	for l: Dictionary in data.get("swiatla", []):
		lit[String(l["zrodlo"])] = true
	for r: Dictionary in data.get("rekwizyty", []):
		var room := String(r["pokoj"])
		var group := _room_group(props, room)
		var path := String(r["model"])
		var node := _instance(path)
		if node == null:
			continue
		node.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(float(r["obrot"]))).scaled(Vector3.ONE * float(r["skala"])), at(r["poz"][0], r["poz"][1], r["poz"][2]))
		_add(group, node, String(r["id"]))
		by_id[String(r["id"])] = node
		_flames(node, path.get_file().get_basename(), lit.has(String(r["id"])))
	var n := 0
	for l: Dictionary in data.get("swiatla", []):
		var src := by_id.get(String(l["zrodlo"])) as Node3D
		var light: OmniLight3D = FlickerLight.new() if bool(l["migotanie"]) else OmniLight3D.new()
		var pos := at(l["poz"][0], l["poz"][1], l["poz"][2])
		light.light_color = Color(String(l["kolor"]))
		light.light_energy = float(l["energia"])
		light.omni_range = float(l["zasieg"])
		light.omni_attenuation = 1.25
		light.light_volumetric_fog_energy = 0.6
		# Każde świecące światło rzuca cień (bez cienia prześwieca przez mury); ile świeci naraz, pilnuje
		# CastleVisibility, dlatego pole „cien” z JSON nie jest tu używane.
		light.shadow_blur = 1.4
		CastleVisibility.tune(light)
		if light is FlickerLight:
			(light as FlickerLight).base_energy = float(l["energia"])
			(light as FlickerLight).phase = fmod(n * 2.399, TAU)
		# Światło jest dzieckiem swojego rekwizytu, więc przesuwa się razem z nim.
		if src != null:
			light.transform = src.transform.affine_inverse() * Transform3D(Basis.IDENTITY, pos)
			_add(src, light, "Swiatlo")
		else:
			light.position = pos
			_add(_room_group(lights, String(l["pokoj"])), light, "Swiatlo_%s_%d" % [l["zrodlo"], n])
		n += 1


## Płomienie tam, gdzie model ma sam żar (świece mają własne płomienie w siatce).
func _flames(prop: Node3D, model: String, is_lit: bool) -> void:
	if not FLAMES.has(model) or (model == "stone_brazier" and not is_lit):
		return
	if not flame_meshes.has(model):
		var spots: Array[Vector3] = []
		for m: Node in prop.find_children("MARK_flame*", "Node3D", true, false):
			spots.append((m as Node3D).position)
		if spots.is_empty():
			var top := 0.0
			for m: Node in prop.find_children("*", "MeshInstance3D", true, false):
				var part := m as MeshInstance3D
				top = maxf(top, (part.transform * part.get_aabb()).end.y)
			spots.append(Vector3(0.0, top, 0.0))
		var spec: Array = FLAMES[model]
		var up := float(spec[0])
		var r := float(spec[1])
		var h := float(spec[2])
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for s in spots:
			_tongue(st, s + Vector3(0.0, up, 0.0), r, h, 0.0)
			if r > 0.15:                             # większy ogień: kilka języków obok siebie
				_tongue(st, s + Vector3(r * 0.85, up - 0.02, 0.05), r * 0.72, h * 0.70, 0.31)
				_tongue(st, s + Vector3(r * -0.80, up - 0.02, -0.04), r * 0.76, h * 0.80, 0.63)
				_tongue(st, s + Vector3(r * 0.10, up - 0.03, 0.12), r * 0.60, h * 0.52, 0.87)
		st.set_material(flame_material)
		var mesh := st.commit()
		mesh.resource_name = "Plomien_" + model
		flame_meshes[model] = mesh
	var fl := MeshInstance3D.new()
	fl.mesh = flame_meshes[model]
	fl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_add(prop, fl, "Plomien")


## Język ognia dla shaders/castle_flame.gdshader: płaski pasek, który shader obraca do kamery. W UV2.x jest
## odległość od osi języka, w COLOR.r faza ruchu.
func _tongue(st: SurfaceTool, base: Vector3, r: float, h: float, phase: float) -> void:
	const ROWS := 4
	for k in ROWS:
		for c: Vector2i in [Vector2i(0, 0), Vector2i(1, 1), Vector2i(1, 0), Vector2i(0, 0), Vector2i(0, 1), Vector2i(1, 1)]:
			var v := float(k + c.y) / ROWS
			var side := (c.x - 0.5) * 2.0 * r
			st.set_color(Color(phase, 0.0, 0.0))
			st.set_uv(Vector2(c.x, v))
			st.set_uv2(Vector2(side, 0.0))
			st.set_normal(Vector3.UP)
			st.add_vertex(base + Vector3(side, v * h, side * 0.5))


# --- sondy, gracz ------------------------------------------------------------------------------------------------------
func _probes() -> void:
	var holder := _group("Sondy")
	for row: Array in PROBES:
		var b: Array = row[1]
		var p := ReflectionProbe.new()
		p.size = Vector3(float(b[2]) - float(b[0]), float(row[3]) - float(row[2]), float(b[3]) - float(b[1]))
		p.position = at((float(b[0]) + float(b[2])) * 0.5, (float(b[1]) + float(b[3])) * 0.5, (float(row[2]) + float(row[3])) * 0.5)
		p.interior = true
		p.box_projection = true
		p.update_mode = ReflectionProbe.UPDATE_ONCE
		p.enable_shadows = false
		p.max_distance = 40.0
		p.ambient_mode = ReflectionProbe.AMBIENT_COLOR
		p.ambient_color = Color(String(row[4]))
		p.ambient_color_energy = float(row[5])
		_add(holder, p, "Sonda_" + String(row[0]))


func _player() -> void:
	var spawn := Marker3D.new()
	spawn.position = SPAWN
	spawn.rotation.y = PI / 2.0                          # przodem do bramy (-X)
	_add(scene, spawn, "PlayerSpawn")
	var p := SceneParts.player() as Node3D
	p.transform = spawn.transform
	_add(scene, p, "Player")
	_add(scene, SceneParts.hud(), "BasicHUD")
