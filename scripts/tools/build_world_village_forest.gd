extends SceneTree

## Wpisuje do scenes/world/world_map.tscn: przerzedzony las z polanami i zagajnikami (data/world/forest_layout.json),
## wioskę przy Zagrodzie (village_layout.json), ścieżki (paths.json) i nowe pozycje grup wrogów (forest_layout.json →
## enemy_moves), miejsca z B141 (places_layout.json: fort, legowisko, wylot jaskini, posterunki i ich grupy LOK_, które
## powstają od nowa — ręczne poprawki tych grup trzeba przenieść do JSON). Rusza tylko te poddrzewa; powtórne uruchomienie daje ten sam wynik. Scena czytana z dysku tuż przed
## zapisem. Uruchomienie: godot --headless --path . -s res://scripts/tools/build_world_village_forest.gd [-- <cel.tscn>]

const SCENE := "res://scenes/world/world_map.tscn"
const PATH_MESH := "res://data/world/paths_mesh.res"
const PATH_MAT := "res://data/world/path_material.tres"
const MODELS := "res://assets/models/village/%s.glb"
const VEG := "res://assets/models/vegetation/%s.res"
const HOUSE_SIZE := {"house_thatch": Vector2(5.4, 4.2), "house_stone": Vector2(6.2, 4.6), "house_cottage": Vector2(4.4, 3.8), "house_long": Vector2(7.4, 4.2)}
## Mieszkańcy wioski: [marker, postać, wariant, zachowanie, klipy, pozycja, punkt, na który patrzy, punkty spaceru].
const VILLAGERS := [
	["Jagna_Studnia", "jagna", 1, 1, ["Idle_Talking", "Hum_Idle_Weight_Shift_01"], Vector2(-34.6, -46.2), Vector2(-34.5, -48.0), []],
	["Milosz_Studnia", "milosz", 1, 1, ["Idle_Talking", "Hum_Idle_Listen_Hold"], Vector2(-33.6, -45.9), Vector2(-34.6, -46.2), []],
	["Jarek_Podworze", "jarek", 1, 0, [], Vector2(-25.0, -57.0), Vector2(-20.0, -57.0), [Vector2(-25.0, -57.0), Vector2(-19.0, -56.4), Vector2(-18.0, -58.8), Vector2(-25.5, -59.0)]],
	["Bogumil_Plac", "bogumil", 1, 3, ["Fixing_Kneeling", "Hum_Idle_Dust_Off"], Vector2(-36.6, -46.8), Vector2(-38.0, -46.0), []],
	["Radek_Stog", "radek", 1, 3, ["Fixing_Kneeling"], Vector2(-18.6, -59.8), Vector2(-16.4, -59.0), []],
]

## Mnisi z pustelni pod mostem (kolumny jak wyżej).
const HERMITS := [
	["Sulimir_Pustelnia", "sulimir", 1, 3, ["Fixing_Kneeling"], Vector2(1.0, -63.3), Vector2(1.2, -64.9), []],
	["Bogumil_Pustelnia", "bogumil", 0, 3, ["Fixing_Kneeling", "Hum_Idle_Dust_Off"], Vector2(2.6, -60.5), Vector2(2.6, -59.4), []],
	["Milosz_Pustelnia", "milosz", 0, 1, ["Hum_Idle_Calm_01", "Hum_Look_Around_01"], Vector2(-0.4, -66.6), Vector2(1.2, -64.9), []],
]
## Początek modelu schodów pod most (STAIRS_AT w assets/blender/generate_hermitage.py).
const STAIRS_AT := Vector3(-11.0, 0.0, -74.0)
## Ściany graniczne sięgają tyle do środka mapy [m]: postać nie wciska się w szczelinę między terenem a ścianą.
const BOUNDARY_INSET := 0.9

var _clear: Array = []  # prostokąty bez roślin (places_layout.json)
var _h: Object = null  # Terrain3DData z kopii sceny w drzewie (kolizje i wysokości)


func _initialize() -> void:
	# Od 23.12 (19:00) użytkownik ustawia obiekty w world_map.tscn ręcznie: przebudowa skasowałaby tę pracę.
	if OS.get_cmdline_user_args().is_empty() and FileAccess.file_exists("res://data/world/user_scene.lock"):
		push_error("nie zapisano mapy: data/world/user_scene.lock chroni ręczne ustawienia użytkownika (podaj inny plik docelowy)")
		quit(1)
		return
	# Skrypt sceny z błędem kompilacji wypadłby z niej przy zapisie, więc bez kompletu skryptów niczego nie zapisujemy.
	for path: String in ["res://scripts/world/world_map_world.gd", "res://scripts/world/cave_gate.gd", "res://scripts/ai/enemy_director.gd"]:
		var script := load(path) as GDScript
		if script == null or not script.can_instantiate():
			push_error("nie zapisano mapy: %s się nie kompiluje" % path)
			quit(1)
			return
	var probe := (load(SCENE) as PackedScene).instantiate() as Node3D
	root.add_child(probe)
	for i in 3:
		await physics_frame
	_h = probe.get_node("Terrain/Terrain3D").get("data")
	var scene := (ResourceLoader.load(SCENE, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_MAIN) as Node3D
	var forest: Dictionary = _json("res://data/world/forest_layout.json")
	var village: Dictionary = _json("res://data/world/village_layout.json")
	var paths: Dictionary = _json("res://data/world/paths.json")
	var places: Dictionary = _json("res://data/world/places_layout.json")
	_clear = places["clear"]
	_forest(scene, forest)
	_village(scene, village)
	_paths(scene, paths)
	_enemies(scene, forest["enemy_moves"])
	_places(scene, places)
	_place_groups(scene, places)
	_boundary(scene)
	var packed := PackedScene.new()
	var err := packed.pack(scene)
	var args := OS.get_cmdline_user_args()
	var target: String = args[0] if not args.is_empty() else SCENE
	if err == OK:
		err = ResourceSaver.save(packed, target)
	print("zapis %s: %s" % [target, error_string(err)])
	if target == SCENE:
		(scene.get_node("Wrogowie") as EnemySpawns).save_json()
	scene.free()
	probe.free()
	quit(0 if err == OK else 1)


func _json(path: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(path))


func _y(x: float, z: float) -> float:
	var h: float = _h.call("get_height", Vector3(x, 0.0, z))
	return 0.0 if is_nan(h) else h


func _add(parent: Node, node: Node, owner_root: Node, node_name: String) -> Node:
	node.name = node_name
	parent.add_child(node)
	node.owner = owner_root
	return node


func _fresh(parent: Node, owner_root: Node, node_name: String) -> Node3D:
	var old := parent.get_node_or_null(node_name)
	if old != null:
		parent.remove_child(old)
		old.free()
	return _add(parent, Node3D.new(), owner_root, node_name) as Node3D


func _range(node: Node, end: float) -> void:
	var list: Array[Node] = node.find_children("*", "GeometryInstance3D", true, false)
	if node is GeometryInstance3D:
		list.append(node)
	for g: GeometryInstance3D in list:
		g.visibility_range_end = end
		g.visibility_range_end_margin = 10.0
		g.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF


# --- las -------------------------------------------------------------------------------------------

func _tree_xf(rng: RandomNumberGenerator, x: float, z: float, sink: float = 0.15) -> Transform3D:
	var sc := rng.randf_range(0.8, 1.35)
	return Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc * rng.randf_range(0.92, 1.12), sc)), Vector3(x, _y(x, z) - sink, z))


func _forest(scene: Node3D, layout: Dictionary) -> void:
	var las := scene.get_node("Las") as Node3D
	var removed := 0
	for e: Array in layout["remove"]:
		var group := las.get_node_or_null(String(e[0]))
		if group == null:
			continue
		for c: Node3D in group.get_children():
			if Vector2(c.position.x - float(e[1]), c.position.z - float(e[2])).length() < 0.05:
				group.remove_child(c)
				c.free()
				removed += 1
				break
	for group: Node in las.get_children():
		for c: Node in group.get_children():
			if String(c.name).begins_with("Gest_"):
				group.remove_child(c)
				c.free()
	var rng := RandomNumberGenerator.new()
	rng.seed = 232323
	var n := 0
	for p: Array in layout["add_forest"]:
		var kind := "conifer" if rng.randf() < 0.7 else "deciduous"
		var group := las.get_node("Drzewa_" + kind)
		var mi := group.get_child(0).duplicate() as MeshInstance3D
		mi.transform = _tree_xf(rng, p[0], p[1])
		_add(group, mi, scene, "Gest_%d" % n)
		n += 1
	var groves := _fresh(las, scene, "Zagajniki")
	n = 0
	for p: Array in layout["groves"]:
		var mi := MeshInstance3D.new()
		mi.mesh = load(VEG % String(p[0]))
		mi.transform = _tree_xf(rng, p[1], p[2], p[3] if p.size() > 3 else 0.15)
		mi.visibility_range_end = 520.0
		_add(groves, mi, scene, "Drzewo_%s_%d" % [p[0], n])
		n += 1
	n = 0
	for p: Array in layout["under"]:
		if String(p[0]) == "reeds":
			var r := (load("res://assets/models/farm/reeds.glb") as PackedScene).instantiate() as Node3D
			r.transform = _tree_xf(rng, p[1], p[2], 0.05)
			_add(groves, r, scene, "Trzcina_%d" % n)
		else:
			var mi := MeshInstance3D.new()
			mi.mesh = load(VEG % String(p[0]))
			mi.transform = _tree_xf(rng, p[1], p[2], p[3] if p.size() > 3 else 0.05)
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.visibility_range_end = 75.0
			mi.visibility_range_end_margin = 10.0
			mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			_add(groves, mi, scene, "Podszyt_%d" % n)
		n += 1
	for group: Node in las.get_children():
		if group.name == &"Pnie":
			continue
		for c: Node in group.get_children():
			if c is Node3D and _is_clear((c as Node3D).position.x, (c as Node3D).position.z):
				group.remove_child(c)
				c.free()
	# pnie: kolizja pod każdym drzewem (zielona strefa i zagajniki)
	var body := las.get_node("Pnie") as StaticBody3D
	var shape: Shape3D = (body.get_child(0) as CollisionShape3D).shape
	for c: Node in body.get_children():
		body.remove_child(c)
		c.free()
	var trees: Array[Node3D] = []
	for group: Node in las.get_children():
		for c: Node in group.get_children():
			if String(group.name).begins_with("Drzewa_") or (group == groves and String(c.name).begins_with("Drzewo_")):
				trees.append(c as Node3D)
	for i in trees.size():
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.position = Vector3(trees[i].position.x, trees[i].position.y + 2.15, trees[i].position.z)
		_add(body, cs, scene, "Pien_%d" % i)
	print("las: usunięte %d, drzewa %d" % [removed, trees.size()])


# --- wioska ----------------------------------------------------------------------------------------

func _inst(parent: Node3D, scene: Node3D, model: String, pos: Vector3, basis: Basis, node_name: String) -> Node3D:
	var n := (load(MODELS % model) as PackedScene).instantiate() as Node3D
	n.transform = Transform3D(basis, pos)
	_add(parent, n, scene, node_name)
	return n


func _village(scene: Node3D, layout: Dictionary) -> void:
	var old := scene.get_node_or_null("Wioska")
	if old != null:
		scene.remove_child(old)
		old.free()
	var v := Node3D.new()
	v.set_script(load("res://scripts/world/village_dress.gd"))
	_add(scene, v, scene, "Wioska")
	var homes := _fresh(v, scene, "Domy")
	var lights := _fresh(v, scene, "Swiatla")
	for item: Dictionary in layout["items"]:
		var model: String = item["model"]
		var x: float = item["x"]
		var z: float = item["z"]
		var yaw: float = item["yaw"]
		var size: Vector2 = HOUSE_SIZE.get(model, Vector2(2.0, 2.0))
		var front := Vector2(x, z) + Vector2(sin(yaw), cos(yaw)) * size.y * 0.5
		var y := _y(front.x, front.y) if HOUSE_SIZE.has(model) else _y(x, z) - 0.03
		_inst(homes, scene, model, Vector3(x, y, z), Basis(Vector3.UP, yaw), String(item["name"]))
		if HOUSE_SIZE.has(model):
			var l := OmniLight3D.new()
			var lp := Vector2(x, z) + Vector2(sin(yaw), cos(yaw)) * (size.y * 0.5 + 0.55)
			l.position = Vector3(lp.x, y + 1.75, lp.y)
			l.light_color = Color(1.0, 0.66, 0.3)
			l.light_energy = 1.1
			l.omni_range = 5.5
			l.omni_attenuation = 1.3
			l.shadow_enabled = false
			l.distance_fade_enabled = true
			l.distance_fade_begin = 45.0
			l.distance_fade_length = 15.0
			_add(lights, l, scene, "Okno_" + String(item["name"]))
	var fences := _fresh(v, scene, "Ploty")
	var n := 0
	for f: Array in layout["fences"]:
		var a := Vector3(f[0], _y(f[0], f[1]), f[1])
		var b := Vector3(f[2], _y(f[2], f[3]), f[3])
		var ax := (b - a).normalized()
		var az := ax.cross(Vector3.UP).normalized()
		var basis := Basis(ax, az.cross(ax).normalized(), az)
		basis.x *= a.distance_to(b) / 2.0
		_range(_inst(fences, scene, "wattle_fence", (a + b) * 0.5 - Vector3(0, 0.03, 0), basis, "plot_%d" % n), 70.0)
		n += 1
	var props := _fresh(v, scene, "Sprzety")
	n = 0
	for p: Dictionary in layout["props"]:
		var x: float = p["x"]
		var z: float = p["z"]
		_range(_inst(props, scene, p["model"], Vector3(x, _y(x, z) - 0.03, z), Basis(Vector3.UP, p["yaw"]), "%s_%d" % [p["model"], n]), 60.0)
		n += 1
	_people(v, scene, "Ludnosc", VILLAGERS)
	print("wioska: %d budynków, %d płotów, %d sprzętów" % [layout["items"].size(), layout["fences"].size(), layout["props"].size()])


func _people(parent: Node, scene: Node3D, node_name: String, rows: Array) -> void:
	var people := Node3D.new()
	people.set_script(load("res://scripts/world/monastery_residents.gd"))
	_add(parent, people, scene, node_name)
	for row: Array in rows:
		var m := Node3D.new()
		m.set_script(load("res://scripts/world/npc_marker.gd"))
		var at: Vector2 = row[5]
		var look: Vector2 = row[6]
		m.transform = Transform3D(Basis(Vector3.UP, atan2(look.x - at.x, look.y - at.y)), Vector3(at.x, _y(at.x, at.y), at.y))
		m.set("villager", row[1])
		m.set("variant", row[2])
		m.set("behavior", row[3])
		m.set("clips", PackedStringArray(row[4]))
		_add(people, m, scene, "NPC_" + String(row[0]))
		var i := 0
		for wp: Vector2 in row[7]:
			var w := Marker3D.new()
			w.position = m.transform.affine_inverse() * Vector3(wp.x, _y(wp.x, wp.y), wp.y)
			_add(m, w, scene, "WP_%d" % i)
			i += 1


# --- ścieżki ---------------------------------------------------------------------------------------

func _wetness(x: float, z: float) -> float:
	var around := 0.0
	for k in 8:
		var a := float(k) * TAU / 8.0
		around += _y(x + cos(a) * 2.5, z + sin(a) * 2.5)
	var hollow := clampf((around / 8.0 - _y(x, z)) * 7.0, 0.0, 1.0)
	return hollow


func _paths(scene: Node3D, layout: Dictionary) -> void:
	const ACROSS := 6
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for path: Dictionary in layout["paths"]:
		var raw: Array = path["points"]
		var line := PackedVector2Array()
		for i in raw.size() - 1:
			var a := Vector2(raw[i][0], raw[i][1])
			var b := Vector2(raw[i + 1][0], raw[i + 1][1])
			var steps := maxi(int(ceil(a.distance_to(b) / 0.5)), 1)
			for k in steps:
				line.append(a.lerp(b, float(k) / float(steps)))
		line.append(Vector2(raw[-1][0], raw[-1][1]))
		var half := float(path["width"]) * 0.5 + 0.4
		var base := verts.size()
		for i in line.size():
			var p := line[i]
			var t := (line[mini(i + 1, line.size() - 1)] - line[maxi(i - 1, 0)]).normalized()
			var side := Vector2(-t.y, t.x)
			var wet := _wetness(p.x, p.y)
			var fade := clampf(float(mini(i, line.size() - 1 - i)) / 3.0, 0.25, 1.0)
			for k in ACROSS + 1:
				var u := float(k) / float(ACROSS) * 2.0 - 1.0
				var q := p + side * u * half
				var y := _y(q.x, q.y)
				verts.append(Vector3(q.x, y + 0.035, q.y))
				normals.append(Vector3(_y(q.x - 0.5, q.y) - _y(q.x + 0.5, q.y), 1.0, _y(q.x, q.y - 0.5) - _y(q.x, q.y + 0.5)).normalized())
				uvs.append(Vector2(u, float(i) * 0.5))
				colors.append(Color(wet, 1.0 if wet > 0.15 else 0.45, 0.0, fade))
		for i in line.size() - 1:
			for k in ACROSS:
				var a0 := base + i * (ACROSS + 1) + k
				var a1 := a0 + ACROSS + 1
				indices.append_array(PackedInt32Array([a0, a1, a0 + 1, a0 + 1, a1, a1 + 1]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var st := SurfaceTool.new()
	st.create_from_arrays(arrays)
	st.generate_tangents()
	var mesh := st.commit()
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/path_overlay.gdshader")
	mat.set_shader_parameter("albedo_tex", load("res://assets/textures/ground/path_albedo.png"))
	mat.set_shader_parameter("normal_tex", load("res://assets/textures/ground/path_normal.png"))
	var noise := FastNoiseLite.new()
	noise.frequency = 0.03
	noise.fractal_octaves = 3
	noise.seed = 23
	var tex := NoiseTexture2D.new()
	tex.seamless = true
	tex.noise = noise
	mat.set_shader_parameter("noise_tex", tex)
	mat.render_priority = -1
	ResourceSaver.save(mat, PATH_MAT)
	mesh.surface_set_material(0, load(PATH_MAT))
	ResourceSaver.save(mesh, PATH_MESH)
	var holder := _fresh(scene, scene, "Sciezki")
	var mi := MeshInstance3D.new()
	mi.mesh = ResourceLoader.load(PATH_MESH, "", ResourceLoader.CACHE_MODE_REPLACE)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_add(holder, mi, scene, "Siec")
	print("ścieżki: %d, wierzchołki %d" % [layout["paths"].size(), verts.size()])


# --- wrogowie --------------------------------------------------------------------------------------

## Przesuwa całą grupę tak, by jej pierwszy marker stał w „anchor” (układ formacji bez zmian); patrol wg listy.
func _enemies(scene: Node3D, moves: Dictionary) -> void:
	var spawns := scene.get_node("Wrogowie") as EnemySpawns
	for g in spawns.groups():
		if not moves.has(String(g.name)):
			continue
		var move: Dictionary = moves[String(g.name)]
		var markers := g.markers()
		var parent_xf := spawns.transform * g.transform
		var inv := parent_xf.affine_inverse()
		var first := parent_xf * markers[0].position
		var delta := Vector3(float(move["anchor"][0]) - first.x, 0.0, float(move["anchor"][1]) - first.z)
		for m in markers:
			var p := parent_xf * m.position + delta
			m.position = inv * Vector3(p.x, _y(p.x, p.z), p.z)
		if g.trigger() != null:
			var p := parent_xf * g.trigger().position + delta
			g.trigger().position = inv * Vector3(p.x, _y(p.x, p.z), p.z)
		var patrol := g.patrol_nodes()
		var pts: Array = move.get("patrol", [])
		for i in mini(patrol.size(), pts.size()):
			patrol[i].position = inv * Vector3(pts[i][0], _y(pts[i][0], pts[i][1]), pts[i][1])


# --- miejsca z B141: fort, legowisko, jaskinia, dawne posterunki ------------------------------------

func _is_clear(x: float, z: float) -> bool:
	for c: Array in _clear:
		if x >= float(c[0]) and x <= float(c[2]) and z >= float(c[1]) and z <= float(c[3]):
			return true
	return false


func _places(scene: Node3D, layout: Dictionary) -> void:
	var old := scene.get_node_or_null("Miejsca")
	if old != null:
		scene.remove_child(old)
		old.free()
	var holder := Node3D.new()
	holder.set_script(load("res://scripts/world/village_dress.gd"))
	_add(scene, holder, scene, "Miejsca")
	var n := 0
	for item: Dictionary in layout["items"]:
		var place := holder.get_node_or_null(String(item["place"]))
		if place == null:
			place = _add(holder, Node3D.new(), scene, String(item["place"]))
		var at := Vector2(item["x"], item["z"])
		var yaw: float = item["yaw"]
		# Długie elementy (mur, wieża) stoją na najniższym gruncie pod sobą; cokół sięga 1,6 m w dół.
		var along := Vector2(cos(yaw), -sin(yaw)) * float(item["span"])
		var y := minf(_y(at.x, at.y), minf(_y(at.x + along.x, at.y + along.y), _y(at.x - along.x, at.y - along.y)))
		var model := String(item["model"])
		var file := "res://assets/models/" + (model if model.ends_with(".tscn") else model + ".glb")
		var node := (load(file) as PackedScene).instantiate() as Node3D
		node.transform = Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * float(item.get("scale", 1.0))), Vector3(at.x, y - float(item["sink"]), at.y))
		_add(place, node, scene, "%s_%d" % [model.get_file().get_basename(), n])
		if float(item["range"]) > 0.0:
			_range(node, float(item["range"]))
		n += 1
	# Plamy trawy i mchu na nagiej skale za klasztorem: [x, z, bok, obrót, 0 trawa / 1 mech].
	var patches := _add(holder, Node3D.new(), scene, "Plamy")
	for d: Array in layout["decals"]:
		var decal := Decal.new()
		decal.texture_albedo = load("res://assets/textures/terrain_v2/patch_%s.png" % ["grass", "moss"][int(d[4])])
		decal.size = Vector3(d[2], 5.0, d[2])
		decal.transform = Transform3D(Basis(Vector3.UP, d[3]), Vector3(d[0], _y(d[0], d[1]), d[1]))
		decal.upper_fade = 0.6
		decal.lower_fade = 0.6
		decal.normal_fade = 0.2
		decal.distance_fade_enabled = true
		decal.distance_fade_begin = 120.0
		decal.distance_fade_length = 30.0
		_add(patches, decal, scene, "Plama_%d" % patches.get_child_count())
	var fire := FlickerLight.new()
	fire.position = Vector3(78.0, _y(78.0, 54.0) + 0.7, 54.0)
	fire.light_color = Color(1.0, 0.55, 0.22)
	fire.base_energy = 2.4
	fire.omni_range = 9.0
	fire.shadow_enabled = false
	fire.distance_fade_enabled = true
	fire.distance_fade_begin = 50.0
	fire.distance_fade_length = 15.0
	_add(holder.get_node("Fort"), fire, scene, "Ognisko")
	_people(holder.get_node("Pustelnia"), scene, "Mnisi", HERMITS)
	var stairs := (load("res://assets/models/monks/monastery_stairs.glb") as PackedScene).instantiate() as Node3D
	stairs.position = STAIRS_AT
	_add(_add(holder, Node3D.new(), scene, "PodejscieDoMostu"), stairs, scene, "Schody")
	var cave: Dictionary = layout["cave"]
	var gate := Node3D.new()
	gate.set_script(load("res://scripts/world/cave_gate.gd"))
	gate.position = Vector3(cave["pos"][0], _y(cave["pos"][0], cave["pos"][1]), cave["pos"][1])
	_add(holder.get_node("Jaskinia"), gate, scene, "WejscieDoJaskini")
	var back := Marker3D.new()
	var bp := Vector3(cave["return"][0], _y(cave["return"][0], cave["return"][1]), cave["return"][1])
	back.transform = Transform3D(Basis(Vector3.UP, PI), bp - gate.position)
	_add(gate, back, scene, "Powrot")
	print("miejsca: %d elementów" % n)


func _boundary(scene: Node3D) -> void:
	for wall_name: String in ["Polnoc", "Poludnie", "Wschod", "Zachod"]:
		var wall := scene.get_node("WorldBoundary/" + wall_name) as CollisionShape3D
		var along_x := wall_name in ["Polnoc", "Poludnie"]
		var size := Vector3(206.0, 140.0, 3.0 + BOUNDARY_INSET) if along_x else Vector3(3.0 + BOUNDARY_INSET, 140.0, 206.0)
		(wall.shape as BoxShape3D).size = size
		var center := 100.0 - BOUNDARY_INSET + size[2 if along_x else 0] * 0.5
		var s := -1.0 if wall_name in ["Polnoc", "Zachod"] else 1.0
		wall.position = Vector3(0.0, 30.0, s * center) if along_x else Vector3(s * center, 30.0, 0.0)


## Grupy LOK_ z places_layout.json od nowa; grupy z „remove_groups” znikają.
func _place_groups(scene: Node3D, layout: Dictionary) -> void:
	var spawns := scene.get_node("Wrogowie") as EnemySpawns
	var drop: Array = (layout["remove_groups"] as Array).duplicate()
	for g: Dictionary in layout["groups"]:
		drop.append(g["name"])
	for name: String in drop:
		var old := spawns.get_node_or_null(name)
		if old != null:
			spawns.remove_child(old)
			old.free()
	for g: Dictionary in layout["groups"]:
		var node := EnemyGroup.new()
		node.template = g["template"]
		node.level = int(g["level"])
		node.level_min = int(g["band"][0])
		node.level_max = int(g["band"][1])
		_add(spawns, node, scene, String(g["name"]))
		var inv := (spawns.transform * node.transform).affine_inverse()
		for row: Array in g["markers"]:
			var m := EnemyMarker.new()
			var x: float = row[2]
			var z: float = row[3]
			m.enemy_class = String(row[0]).get_slice("_", 1)
			m.level = int(row[1])
			m.transform = inv * Transform3D(Basis(Vector3.UP, atan2(x - float(row[4]), z - float(row[5]))), Vector3(x, _y(x, z), z))
			_add(node, m, scene, String(row[0]))
		var i := 1
		for pt: Array in g.get("patrol", []):
			var pm := Marker3D.new()
			pm.position = inv * Vector3(pt[0], _y(pt[0], pt[1]), pt[1])
			_add(node, pm, scene, "PATROL_%d" % i)
			i += 1
