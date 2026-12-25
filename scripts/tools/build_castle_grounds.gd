extends SceneTree

## Składa scenes/world/castle_grounds.tscn: zamek (instancja fort_castle.tscn), podejście (castle_approach.glb),
## posadzki dla nawigacji i załogę. Tę jedną scenę wstawia się na world_map jako węzeł Zamek.
##   godot --headless --path . -s res://scripts/tools/build_castle_grounds.gd
## Wypieka też data/world/fort_castle_nav.res (układ zamku) i eksportuje data/world/castle_enemy_markers.json.
## Ręczne zmiany znaczników w istniejącej scenie są zachowywane; ZALOGA=1 ustawia załogę od nowa.

const TARGET := "res://scenes/world/castle_grounds.tscn"
const CASTLE := "res://scenes/world/fort_castle.tscn"
const APPROACH := "res://assets/models/castle_approach/castle_approach.glb"
const APPROACH_MESH := "res://data/world/castle_approach_mesh.res"
const NAV := "res://data/world/fort_castle_nav.res"
const OCCLUDER := "res://data/world/fort_castle_occluder.res"
const FAR := "res://data/world/fort_castle_far.res"
## Z ponad 30 m drobne materiały idą do najbliższego koloru dużego: mniej powierzchni, mniej wywołań rysowania.
const FAR_AS := {"Iron": "Beam", "Planks": "Beam", "Oak": "Beam", "Plaster": "Ashlar", "Rubble": "AshlarInner", "": "AshlarInner",
	"Lead": "Slate", "StainedGlass": "LeadedGlass", "Cobble": "Flagstone"}
const MARKERS := "res://data/world/castle_enemy_markers.json"
const BRAZIER := "res://assets/models/props/stone_brazier.glb"

## Załoga w układzie planu (x, y na północ, podłoga z). Za wężoludzia zostaje min. 3 m na ogon. TODO(blocker: B271): skład, liczebność i poziomy to propozycja.
## [nazwa, szablon, poziom, [pasmo], [[klasa, x, y, z, kierunek w stopniach planu, broń]], trasa [[x, y, z]], [wyzwalacz x, y, z, promień]]
const GARRISON := [
	["ZAMEK_Dziedziniec", "Patrol", 9, [8, 10], [["Zbir", 12.0, 0.0, 0, 180, "auto"], ["Bandyta", 12.8, 1.0, 0, 180, "sword_1h"], ["Bandyta", 12.8, -1.0, 0, 180, "crossbow"]],
		[[12.0, -8.0, 0], [16.0, 8.0, 0], [2.0, 6.0, 0], [-12.0, 4.0, 0], [2.0, 6.0, 0]], []],
	["ZAMEK_Mury", "Patrol", 8, [8, 9], [["Bandyta", -4.8, -24.3, 8, 180, "crossbow"], ["Bandyta", -3.4, -24.4, 8, 180, "sword_1h"]],
		[[-4.8, -24.3, 8], [-16.0, -22.0, 8], [-26.9, -17.2, 8], [-16.0, -22.0, 8]], []],
	["ZAMEK_Sala", "Straz", 10, [9, 10], [["Zbir", -6.4, -12.5, 0.4, 0, "sword_2h"], ["Bandyta", -1.0, -9.2, 0, 0, "sword_1h"], ["Lotr", -1.0, -16.6, 0, 0, "auto"]], [], []],
	["ZAMEK_Koszary", "Oboz", 8, [8, 9], [["Bandyta", -9.2, 12.4, 0, 0, "sword_1h"], ["Lotr", -6.0, 12.4, 0, 180, "auto"], ["Bandyta", -11.6, 13.2, 0, 0, "crossbow"]], [], [-8.0, 11.0, 0, 16.0]],
	["ZAMEK_Donzon", "Straz", 9, [9, 10], [["Bandyta", -20.0, -4.7, 4, 270, "sword_1h"], ["Zbir", -20.8, -4.7, 20, 90, "auto"]], [], []],
	["ZAMEK_Loch", "Straz", 9, [9, 10], [["Wezoludz", 0.6, -12.5, -4, 180, "auto"], ["Wezoludz", -12.3, -15.6, -4, 0, "auto"]], [], []],
	["ZAMEK_Cysterna", "Straz", 9, [9, 10], [["Wezoludz", 6.2, 0.7, -4, 270, "auto"], ["Wezoludz", 12.6, 0.7, -4, 270, "auto"]], [], []],
	["ZAMEK_Skarbiec", "Straz", 10, [10, 10], [["Wezoludz", -18.2, -13.9, -4, 0, "auto"], ["Wezoludz", -20.6, -11.5, -4, 45, "auto"], ["Wezoludz", -20.6, -14.7, -4, 315, "auto"]], [], []],
]

var scene: Node3D


func _initialize() -> void:
	await process_frame
	var old: Node = null
	if ResourceLoader.exists(TARGET) and OS.get_environment("ZALOGA") != "1":
		old = (load(TARGET) as PackedScene).instantiate()
	scene = Node3D.new()
	scene.name = "Zamek"
	scene.set_script(load("res://scripts/world/castle_grounds.gd"))
	var fort := (load(CASTLE) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE) as Node3D
	_add(scene, fort, "FortCastle")
	_approach(fort)
	_garrison(old)
	await _navigation()
	var packed := PackedScene.new()
	var err := packed.pack(scene)
	if err == OK:
		err = ResourceSaver.save(packed, TARGET)
	if err == OK:
		(scene.get_node("Zaloga") as EnemySpawns).save_json(MARKERS)
	print("zapis %s: %s" % [TARGET, error_string(err)])
	if old != null:
		old.free()
	scene.free()
	quit(0 if err == OK else 1)


func _add(parent: Node, node: Node, node_name: String) -> Node:
	node.name = node_name
	parent.add_child(node)
	node.owner = scene
	return node


static func at(x: float, y: float, z: float) -> Vector3:
	return Vector3(x, z, -y)


func _approach(fort: Node3D) -> void:
	var holder := _add(scene, Node3D.new(), "Podejscie") as Node3D
	var src := (load(APPROACH) as PackedScene).instantiate()
	var mi := src.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var mesh := mi.mesh.duplicate() as ArrayMesh
	for i in mesh.get_surface_count():
		var mat := CastleMaterials.get_material(mesh.surface_get_material(i).resource_name)
		if mat != null:
			mesh.surface_set_material(i, mat)
	ResourceSaver.save(mesh, APPROACH_MESH, ResourceSaver.FLAG_COMPRESS)
	mesh.take_over_path(APPROACH_MESH)
	var body_mesh := MeshInstance3D.new()
	body_mesh.mesh = mesh
	_add(holder, body_mesh, "Mury")
	var cs_src := src.find_children("*", "CollisionShape3D", true, false)[0] as CollisionShape3D
	var shape := cs_src.shape.duplicate() as ConcavePolygonShape3D
	shape.backface_collision = true
	var body := _add(holder, StaticBody3D.new(), "Zderzenia") as StaticBody3D
	var cs := CollisionShape3D.new()
	cs.shape = shape
	_add(body, cs, "Ksztalt")
	src.free()
	# Dwa kosze ogniowe przy wjeździe na most: gotowy rekwizyt z płomieniem ze sceny zamku.
	var flame: MeshInstance3D = null
	for n: Node in fort.find_children("Plomien*", "MeshInstance3D", true, false):
		if n.get_parent().scene_file_path == BRAZIER:
			flame = n
	print("płomień kosza: ", flame)
	for spot: Vector3 in [Vector3(48.88, 1.3, 1.9), Vector3(52.62, 1.3, 1.92)]:
		var b := (load(BRAZIER) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE) as Node3D
		b.position = spot
		b.scale = Vector3.ONE * 0.7
		_add(holder, b, "Kosz_%d" % holder.get_child_count())
		if flame != null:
			var f := MeshInstance3D.new()
			f.mesh = flame.mesh
			f.transform = flame.transform
			f.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_add(b, f, "Plomien")
		var l := FlickerLight.new()
		l.light_color = Color("#ff9a4a")
		l.light_energy = 1.6
		l.base_energy = 1.6
		l.omni_range = 9.0
		l.omni_attenuation = 1.25
		l.shadow_enabled = false
		l.position = Vector3(0.0, 1.1, 0.0)
		l.phase = spot.x
		_add(b, l, "Swiatlo")


func _garrison(old: Node) -> void:
	var holder := Node3D.new()
	holder.set_script(load("res://scripts/world/enemy_spawns.gd"))
	holder.set("markers_path", MARKERS)
	_add(scene, holder, "Zaloga")
	var kept := old.get_node_or_null("Zaloga") if old != null else null
	if kept != null:
		for g: Node in kept.get_children():
			var copy := g.duplicate()
			_add(holder, copy, String(g.name))
			for n: Node in copy.find_children("*", "", true, false):
				n.owner = scene
		return
	var numbers := {}
	for row: Array in GARRISON:
		var g := Node3D.new()
		g.set_script(load("res://scripts/world/enemy_group.gd"))
		g.set("template", row[1])
		g.set("level", row[2])
		g.set("level_min", row[3][0])
		g.set("level_max", row[3][1])
		_add(holder, g, row[0])
		for m: Array in row[4]:
			var mk := Marker3D.new()
			mk.set_script(load("res://scripts/world/enemy_marker.gd"))
			mk.set("enemy_class", m[0])
			mk.set("level", clampi(int(row[2]) + (1 if m[0] == "Zbir" else 0), row[3][0], row[3][1]))
			mk.set("weapon", m[5])
			mk.position = at(m[1], m[2], m[3])
			mk.rotation.y = deg_to_rad(float(m[4]) - 90.0)  # plan: 0 = wschód; marker patrzy w -Z
			numbers[m[0]] = int(numbers.get(m[0], 0)) + 1
			_add(g, mk, "ENEMY_%s_Z%02d" % [m[0], numbers[m[0]]])
		for i in (row[5] as Array).size():
			var p := Marker3D.new()
			p.position = at(row[5][i][0], row[5][i][1], row[5][i][2])
			_add(g, p, "PATROL_%d" % (i + 1))
		if not (row[6] as Array).is_empty():
			var area := Area3D.new()
			area.position = at(row[6][0], row[6][1], row[6][2])
			_add(g, area, "Wyzwalacz")
			var cs := CollisionShape3D.new()
			var ball := SphereShape3D.new()
			ball.radius = row[6][3]
			cs.shape = ball
			_add(area, cs, "Kula")


## Posadzki zamku w jednej siatce, dokładniej niż teren mapy (drzwi mają 1,0–1,6 m). Drzwi są pominięte: zamknięte
## zatrzymują przeciwnika zderzeniem, a otwarte przepuszczają bez nowego wypieku. Kraty cel i sekrety tak samo.
func _navigation() -> void:
	var fort := (load(CASTLE) as PackedScene).instantiate() as Node3D
	root.add_child(fort)
	for i in 3:
		await process_frame
	var baker := EnemyNavBaker.new()
	baker.obstacle_root = fort
	baker.exclude_nodes.append(fort.get_node("Przejscia"))
	baker.collect_obstacles()
	var src := NavigationMeshSourceGeometryData3D.new()
	for ob in baker._obstacles:
		src.add_faces(ob["faces"] as PackedVector3Array, ob["xform"])
	var nm := NavigationMesh.new()
	nm.cell_size = 0.125
	nm.cell_height = 0.1
	nm.agent_radius = 0.25  # przy 0,375 schody w wieżyczce donżonu się rwą i nie ma drogi na szczyt
	nm.agent_height = 1.8
	nm.agent_max_climb = 0.4
	nm.agent_max_slope = 46.0
	nm.region_min_size = 6.0
	nm.edge_max_error = 1.3
	nm.filter_baking_aabb = AABB(Vector3(-38.0, -5.2, -28.0), Vector3(87.0, 48.0, 58.0))
	var t := Time.get_ticks_msec()
	NavigationServer3D.bake_from_source_geometry_data(nm, src)
	nm.cell_size = 0.25   # mapa nawigacji świata ma komórki 0,25
	nm.cell_height = 0.25
	print("nawigacja zamku: %d przeszkód, %d wielokątów, %d ms" % [baker.obstacle_count(), nm.get_polygon_count(), Time.get_ticks_msec() - t])
	baker.free()
	nm = await _reached_only(nm)
	_occluder(fort)
	await _far_mesh(fort)
	fort.queue_free()
	ResourceSaver.save(nm, NAV, ResourceSaver.FLAG_COMPRESS)
	nm.take_over_path(NAV)
	var region := NavigationRegion3D.new()
	region.navigation_mesh = nm
	_add(scene, region, "NawigacjaZamku")
	for i in 3:                                     # styk z siatką świata: jezdnia mostu i taras przedmurza
		var link := NavigationLink3D.new()
		link.start_position = Vector3(48.2, 0.0, 3.4 + i)
		link.end_position = Vector3(50.2, 0.0, 3.4 + i)
		_add(scene, link, "Styk_%d" % i)


## Zostają tylko wielokąty, do których da się dojść z dziedzińca. Bez tego wierzchy balustrad mostu (promień 0,25)
## zostają w siatce, łączą się z siatką świata przy przedmurzu i droga prowadzi po murku zamiast po jezdni.
func _reached_only(src: NavigationMesh) -> NavigationMesh:
	var map := NavigationServer3D.map_create()
	NavigationServer3D.map_set_cell_size(map, 0.25)
	NavigationServer3D.map_set_cell_height(map, 0.25)
	NavigationServer3D.map_set_active(map, true)
	var reg := NavigationServer3D.region_create()
	NavigationServer3D.region_set_map(reg, map)
	NavigationServer3D.region_set_navigation_mesh(reg, src)
	var yard := Vector3(12.0, 0.0, 0.0)
	for i in 600:
		await physics_frame
		if not NavigationServer3D.map_get_path(map, yard, Vector3(2.0, 0.0, 0.0), true).is_empty():
			break
	var out := src.duplicate() as NavigationMesh
	out.clear_polygons()
	var verts := src.get_vertices()
	var q := NavigationPathQueryParameters3D.new()
	q.map = map
	q.start_position = yard
	q.path_search_max_polygons = 0
	var r := NavigationPathQueryResult3D.new()
	for i in src.get_polygon_count():
		var poly := src.get_polygon(i)
		var c := Vector3.ZERO
		for k in poly:
			c += verts[k]
		c /= poly.size()
		q.target_position = c
		NavigationServer3D.query_path(q, r)
		if not r.path.is_empty() and r.path[r.path.size() - 1].distance_to(c) < 0.3:
			out.add_polygon(poly)
	print("nawigacja: wielokątów osiągalnych %d z %d" % [out.get_polygon_count(), src.get_polygon_count()])
	NavigationServer3D.free_rid(reg)
	NavigationServer3D.free_rid(map)
	return out


## Okluder: pełne mury obwodowe (bez bramy) i posadzki bez otworów. Z dziedzińca nie rysuje się las za murem,
## a z lochu świat na górze. Płyta posadzki to tylko te pola, pod którymi promienie wszędzie trafiają w podłogę
## (studnia i schody zostają odkryte).
func _occluder(fort: Node3D) -> void:
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	var boxes: Array[PackedVector3Array] = []
	var plan := JSON.parse_string(FileAccess.get_file_as_string("res://data/world/castle_plan.json")) as Dictionary
	var poly := PackedVector2Array()
	for p: Array in plan["obrys_muru"]:
		poly.append(Vector2(p[0], -float(p[1])))
	var mid := Geometry2D.offset_polygon(poly, -1.3)[0]
	for i in mid.size():
		var a := mid[i - 1]
		var b := mid[i]
		if minf(a.x, b.x) > 27.0 and maxf(a.y, b.y) > -2.0 and minf(a.y, b.y) < 11.0:
			continue                                # budynek bramy ma przejazd i okna
		boxes.append(PackedVector3Array([Vector3(a.x, -5.5, a.y), Vector3(b.x, -5.5, b.y), Vector3(b.x, 7.4, b.y), Vector3(a.x, 7.4, a.y)]))
	var space := fort.get_world_3d().direct_space_state
	var inner := Geometry2D.offset_polygon(poly, -1.0)[0]
	var solid := {}
	for iz in range(-30, 31):
		for ix in range(-40, 40):
			var ok := true
			for k in 25:
				var q := Vector3(ix + (k % 5) * 0.25, 0.4, iz + floorf(k / 5.0) * 0.25)
				if not Geometry2D.is_point_in_polygon(Vector2(q.x, q.z), inner) \
						or space.intersect_ray(PhysicsRayQueryParameters3D.create(q, q + Vector3(0.0, -0.62, 0.0), 1)).is_empty():
					ok = false
					break
			if ok:
				solid[Vector2i(ix, iz)] = true
	# Pola łączone w prostokąty.
	var done := {}
	for iz in range(-30, 31):
		for ix in range(-40, 40):
			if not solid.has(Vector2i(ix, iz)) or done.has(Vector2i(ix, iz)):
				continue
			var x1 := ix
			while solid.has(Vector2i(x1 + 1, iz)) and not done.has(Vector2i(x1 + 1, iz)):
				x1 += 1
			var z1 := iz
			var grow := true
			while grow:
				for x in range(ix, x1 + 1):
					if not solid.has(Vector2i(x, z1 + 1)) or done.has(Vector2i(x, z1 + 1)):
						grow = false
				if grow:
					z1 += 1
			for z in range(iz, z1 + 1):
				for x in range(ix, x1 + 1):
					done[Vector2i(x, z)] = true
			boxes.append(PackedVector3Array([Vector3(ix, -0.2, iz), Vector3(x1 + 1, -0.2, iz), Vector3(x1 + 1, -0.2, z1 + 1), Vector3(ix, -0.2, z1 + 1)]))
	for q in boxes:
		var i := verts.size()
		verts.append_array(q)
		idx.append_array(PackedInt32Array([i, i + 1, i + 2, i, i + 2, i + 3]))
	print("okluder: pól posadzki %d, czworokątów %d" % [solid.size(), boxes.size()])
	var occ := ArrayOccluder3D.new()
	occ.set_arrays(verts, idx)
	ResourceSaver.save(occ, OCCLUDER, ResourceSaver.FLAG_COMPRESS)
	occ.take_over_path(OCCLUDER)
	var inst := OccluderInstance3D.new()
	inst.occluder = occ
	_add(scene, inst, "Okluder")


## Zamek z daleka: z murów i skrzydeł drzwi zostają tylko trójkąty, które widać z zewnątrz (promienie z 28 losowych
## miejsc dookoła do każdego trójkąta), po jednej powierzchni na materiał. Materiały nadaje CastleGrounds po nazwie.
func _far_mesh(fort: Node3D) -> void:
	const VIEWS := 28
	var parts: Array = []                           # [siatka, materiał, układ, powierzchnia]
	var holders: Array[Node] = fort.get_node("Strefy").get_children()
	for d: Node in fort.get_node("Przejscia").get_children():
		if not d.name in [&"Przejscie_brama_wjazd", &"Przejscie_brama_dziedziniec"]:
			holders.append(d)                       # brama stoi otwarta, reszta skrzydeł zamknięta
	for h in holders:
		for n: Node in h.find_children("*", "MeshInstance3D", true, false):
			var mi := n as MeshInstance3D
			if mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
				continue
			for s in mi.mesh.get_surface_count():
				parts.append([mi.mesh, mi.get_active_material(s), mi.global_transform, s])
	var solid := PackedVector3Array()
	var rows: Array = []                            # [materiał, trójkąty (punkty), tablice źródłowe...]
	for part: Array in parts:
		var arrays := (part[0] as Mesh).surface_get_arrays(part[3])
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for i in verts.size():
			verts[i] = (part[2] as Transform3D) * verts[i]
		var base := part[1] as BaseMaterial3D
		if base == null or base.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED:
			for i in idx:
				solid.append(verts[i])
		rows.append([part, verts, idx])
	var body := StaticBody3D.new()
	body.collision_layer = 1 << 20
	var cs := CollisionShape3D.new()
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(solid)
	shape.backface_collision = true
	cs.shape = shape
	body.add_child(cs)
	root.add_child(body)
	await physics_frame
	await physics_frame
	var space := body.get_world_3d().direct_space_state
	var rng := RandomNumberGenerator.new()
	rng.seed = 24122026
	var q := PhysicsRayQueryParameters3D.new()
	q.collision_mask = 1 << 20
	q.hit_back_faces = true
	var tools := {}
	var kept := 0
	var all := 0
	for row: Array in rows:
		var verts: PackedVector3Array = row[1]
		var idx: PackedInt32Array = row[2]
		var keep := PackedInt32Array()
		for i in range(0, idx.size(), 3):
			all += 1
			var a := verts[idx[i]]
			var b := verts[idx[i + 1]]
			var c := verts[idx[i + 2]]
			for k in VIEWS:
				var u := rng.randf()
				var v := rng.randf()
				if u + v > 1.0:
					u = 1.0 - u
					v = 1.0 - v
				var sample_at := (a + b + c) / 3.0 if k < 6 else a + (b - a) * u + (c - a) * v
				var az := rng.randf() * TAU
				var dist := rng.randf_range(66.0, 150.0)
				q.from = Vector3(cos(az) * dist, rng.randf_range(-4.0, 60.0), sin(az) * dist)
				q.to = sample_at + (q.from - sample_at).normalized() * 0.03
				if space.intersect_ray(q).is_empty():
					keep.append_array(PackedInt32Array([idx[i], idx[i + 1], idx[i + 2]]))
					kept += 1
					break
		if keep.is_empty():
			continue
		var part: Array = row[0]
		var arrays := (part[0] as Mesh).surface_get_arrays(part[3])
		arrays[Mesh.ARRAY_INDEX] = keep
		var piece := ArrayMesh.new()
		piece.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var mat := part[1] as Material
		var key: String = mat.resource_path.get_file().get_basename().trim_prefix("M_Castle_") if not mat.resource_path.contains("::") else ""
		key = String(FAR_AS.get(key, key))
		if not tools.has(key):
			tools[key] = SurfaceTool.new()
			(tools[key] as SurfaceTool).begin(Mesh.PRIMITIVE_TRIANGLES)
		(tools[key] as SurfaceTool).append_from(piece, 0, part[2])
	body.queue_free()
	var mesh := ArrayMesh.new()
	for key: String in tools:
		var st := tools[key] as SurfaceTool
		st.index()
		st.commit(mesh)
		mesh.surface_set_name(mesh.get_surface_count() - 1, "M_Castle_" + key)
	for s in mesh.get_surface_count():
		@warning_ignore("integer_division")
		print("   ", mesh.surface_get_name(s), " ", mesh.surface_get_array_index_len(s) / 3)
	print("zamek z daleka: trójkątów %d z %d, powierzchni %d" % [kept, all, mesh.get_surface_count()])
	ResourceSaver.save(mesh, FAR, ResourceSaver.FLAG_COMPRESS)
