extends GutTest

## Klasztor Ala Sol (assets/blender/build_monastery_small.py): ala_sol_monastery.glb + paladin_bust.glb.
## Blender (x, y, z) -> Godot (x, z, -y). Wejście w północnym murze, MARK_entrance na zewnątrz.

const MONASTERY := "res://assets/models/structures/ala_sol_monastery.glb"
const BUST := "res://assets/models/structures/paladin_bust.glb"
const TRI_BUDGET := 80000  # 23.12: budżety siatek ok. 1,5 x (dokument projektowy, "Low poly")
const BUST_TRI_BUDGET := 15000  # popiersie + cokół (w glb także słup pod spodem)
const ALTAR_TOP := 1.1


const PLAYER_SCENE := "res://scenes/player/player.tscn"
const MIN_SEATS := 54  # mały kościół (build_monastery_small.py): 54 miejsca, 18 ław, 9 rzędów co 1,5 m
const PEW_SEATS := 3


## Wejście sterowane z testu (zamiast InputMap).
class FakeInput extends CombatInput:
	var pressed_once: Dictionary = {}
	var move: Vector2 = Vector2.ZERO

	func get_move_vector() -> Vector2:
		return move

	func is_pressed(_a: StringName) -> bool:
		return false

	func just_pressed(a: StringName) -> bool:
		if pressed_once.has(a):
			pressed_once.erase(a)
			return true
		return false


func _seats_of(root: Node) -> Array[Node3D]:
	var out: Array[Node3D] = []
	for n: Node in root.find_children("SEAT_*", "Node3D", true, false):
		out.append(n as Node3D)
	return out


func _scan(root: Node) -> Dictionary:
	var mats := {}
	var shapes := 0
	var tris := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
			var mesh := (n as MeshInstance3D).mesh
			for i in range(mesh.get_surface_count()):
				var m := mesh.surface_get_material(i)
				if m != null:
					mats[m.resource_name] = true
				tris += mesh.surface_get_arrays(i)[Mesh.ARRAY_INDEX].size() / 3
				if m is BaseMaterial3D and (m as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
					mats["PRZEZROCZYSTY"] = true
		if n is CollisionShape3D:
			shapes += 1
	return {"mats": mats, "shapes": shapes, "tris": tris}


func test_both_scenes_load_with_materials_collision_and_budget() -> void:
	var pm := load(MONASTERY) as PackedScene
	var pb := load(BUST) as PackedScene
	assert_not_null(pm, "ala_sol_monastery.glb wczytany")
	assert_not_null(pb, "paladin_bust.glb wczytany")
	if pm == null or pb == null:
		return
	var m := pm.instantiate() as Node3D
	var b := pb.instantiate() as Node3D
	tree.root.add_child(m)
	tree.root.add_child(b)
	var sm := _scan(m)
	var sb := _scan(b)
	# sloty o nazwach kafli z arkusza tekstur budynków
	for key: String in ["M_Wall_Fieldstone", "M_Wall_CrumblingPlaster", "M_Foundation", "M_Roof_Slate", "M_Door_Oak_Panel",
			"M_Timber_Charred", "M_Window_Glass", "forged_iron"]:
		assert_true(sm["mats"].has(key), "klasztor: materiał %s" % key)
	for key: String in ["bust_steel", "bust_gold", "bust_red", "bust_mail", "bust_dark", "bust_plinth"]:
		assert_true(sb["mats"].has(key), "popiersie: materiał %s" % key)
	assert_false(sm["mats"].has("PRZEZROCZYSTY"), "żaden materiał klasztoru nie jest przezroczysty")
	assert_ge(int(sm["shapes"]), 8, "kolizje klasztoru")
	assert_ge(int(sb["shapes"]), 1, "kolizja popiersia")
	assert_le(int(sm["tris"]), TRI_BUDGET, "budżet trójkątów klasztoru (%d)" % int(sm["tris"]))
	assert_le(int(sb["tris"]), BUST_TRI_BUDGET, "budżet popiersia (%d)" % int(sb["tris"]))
	var h := _bust_height(b)
	m.queue_free()
	b.queue_free()
	assert_ge(h, 1.8, "popiersie z cokołem >= 1,8 m (%.2f)" % h)
	assert_le(h, 2.4, "popiersie z cokołem <= 2,4 m (%.2f)" % h)


func _bust_height(root: Node) -> float:
	var top := -INF
	var low := INF
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if n is MeshInstance3D:
			var bb := (n as MeshInstance3D).transform * (n as MeshInstance3D).get_aabb()  # siatki są dziećmi korzenia
			top = maxf(top, bb.end.y)
			low = minf(low, bb.position.y)
	return top - low


func test_bust_present_in_monastery_and_markers() -> void:
	var m := (load(MONASTERY) as PackedScene).instantiate() as Node3D
	tree.root.add_child(m)
	assert_not_null(m.find_child("PaladinBust*", true, false), "popiersie w klasztorze")
	assert_not_null(m.get_node_or_null("PROP_CYL_paladin_bust"), "przeszkoda popiersia")
	assert_not_null(m.get_node_or_null("MARK_entrance"), "znacznik wejścia")
	var lights := 0
	for c in m.get_children():
		if String(c.name).begins_with("LIGHT_"):
			lights += 1
	m.queue_free()
	assert_ge(lights, 6, "punkty świateł")


func test_entrance_ray_at_1_2m_is_clear_and_walls_solid() -> void:
	var m := (load(MONASTERY) as PackedScene).instantiate() as Node3D
	tree.root.add_child(m)
	await tree.physics_frame
	await tree.physics_frame
	var mark := m.get_node("MARK_entrance") as Node3D
	var space := m.get_world_3d().direct_space_state
	var p := mark.global_position
	# wejście: północ (Blender +Y) = Godot -Z, do wnętrza = +Z
	var from := Vector3(p.x, 1.2, p.z)
	var to := Vector3(p.x, 1.2, p.z + 8.0 + 1.76 + 2.5)
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to))
	assert_true(hit.is_empty(), "portal przejezdny na 1,2 m")
	var wall := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(p.x - 7.0, 1.2, p.z), Vector3(p.x - 7.0, 1.2, p.z + 12.0)))
	assert_false(wall.is_empty(), "obok portalu jest mur")
	# schodki: na zewnątrz próg 0,46 m, rampa kolizyjna daje podłoże
	var floor_hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(p.x, 3.0, p.z + 6.0), Vector3(p.x, -2.0, p.z + 6.0)))
	m.queue_free()
	assert_false(floor_hit.is_empty(), "przed portalem jest płyta")


func test_human_scale_pews_seats_and_clear_aisle() -> void:
	var m := (load(MONASTERY) as PackedScene).instantiate() as Node3D
	tree.root.add_child(m)
	await tree.physics_frame
	await tree.physics_frame
	var seats := _seats_of(m)
	var pews := seats.size() / PEW_SEATS
	assert_ge(float(seats.size()), float(MIN_SEATS), "punkty siedzące SEAT_* (%d)" % seats.size())
	assert_ge(float(pews), 18.0, "liczba ław (%d)" % pews)
	var rows := {}
	var bad_h := 0
	var bad_face := 0
	for s: Node3D in seats:
		if s.position.y < 0.40 or s.position.y > 0.50:
			bad_h += 1
		rows[snappedf(s.position.x, 0.01)] = true
		var f := -s.global_basis.z  # przód ku ołtarzowi (zachód = -X)
		if f.x > -0.95:
			bad_face += 1
	assert_eq(bad_h, 0, "wysokość siedziska 0,40-0.50 m")
	assert_eq(bad_face, 0, "siedziska patrzą na ołtarz (-X)")
	assert_ge(float(rows.size()), 9.0, "rzędy ław (%d)" % rows.size())
	var space := m.get_world_3d().direct_space_state
	var mark := m.get_node("MARK_entrance") as Node3D
	# oś bramy od wejścia do nawy środkowej, potem nawa środkowa aż do apsydy (wszystko na 1,2 m)
	var a := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(mark.position.x, 1.2, mark.position.z), Vector3(mark.position.x, 1.2, 0.0)))
	assert_true(a.is_empty(), "oś bramy do nawy środkowej wolna")
	var b := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(mark.position.x, 1.2, 0.0), Vector3(-8.0, 1.2, 0.0)))
	assert_true(b.is_empty(), "nawa środkowa wolna (2,0 m)")
	# szerokość przejść: ławy w odległości >= 0,95 m od osi nawy
	var near_axis := 0
	for s2: Node3D in seats:
		if absf(s2.position.z) < 0.95:
			near_axis += 1
	assert_eq(near_axis, 0, "ławy nie wchodzą w nawę środkową")
	m.queue_free()


## Mała arena: podłoga, gracz i dwa punkty siedzące.
func _arena() -> Dictionary:
	var root := Node3D.new()
	tree.root.add_child(root)
	var floor_body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = Vector3(40, 1, 40)
	cs.shape = bx
	cs.position.y = -0.5
	floor_body.add_child(cs)
	root.add_child(floor_body)
	var seat := Node3D.new()
	seat.name = "SEAT_test"
	seat.add_to_group("seat_points")
	root.add_child(seat)
	seat.global_position = Vector3(0.0, 0.45, -1.0)
	seat.rotation.y = PI / 2.0  # przód (-Z) -> -X, jak w klasztorze
	var player := (load(PLAYER_SCENE) as PackedScene).instantiate() as PlayerController
	root.add_child(player)
	player.global_position = Vector3(1.2, 0.0, -1.0)
	player.rotation.y = PI / 2.0  # twarzą (-X) do siedziska
	var fi := FakeInput.new()
	player.combat_input = fi
	return {"root": root, "player": player, "input": fi, "seat": seat}


func test_player_sits_lowers_camera_blocks_actions_and_stands() -> void:
	var ar := _arena()
	var player := ar["player"] as PlayerController
	var fi := ar["input"] as FakeInput
	var seat := ar["seat"] as Node3D
	await tree.physics_frame
	await tree.physics_frame
	var stand_cam_y := player.fpp_camera.camera.global_position.y
	assert_false(player.is_seated(), "na starcie nie siedzi")
	fi.pressed_once[&"interact"] = true
	await tree.physics_frame
	assert_true(player.is_seated(), "interact przy siedzisku sadza gracza")
	assert_lt(player.global_position.distance_to(Vector3(0.0, 0.0, -1.0)), 0.05, "gracz na siedzisku (posadzka pod nim)")
	var fwd := -player.global_basis.z
	assert_gt(fwd.dot(Vector3(-1, 0, 0)), 0.98, "gracz patrzy w stronę ołtarza (-X)")
	for i in range(40):
		await tree.physics_frame
	var seated_cam_y := player.fpp_camera.camera.global_position.y
	assert_lt(seated_cam_y, stand_cam_y - 0.3, "kamera opada (%.2f -> %.2f)" % [stand_cam_y, seated_cam_y])
	assert_almost_eq(seated_cam_y - player.global_position.y, SeatPoint.EYE_HEIGHT_M, 0.08, "oczy ok. 1,15 m")
	# bez ruchu: nacisk ruchu mniejszy niż próg wstawania nie przesuwa, a prędkość i tak jest zerowa
	var pos0 := player.global_position
	fi.move = Vector2(0.0, -0.2)
	for i in range(10):
		await tree.physics_frame
	assert_true(player.is_seated(), "lekkie muśnięcie ruchu nie wstaje")
	assert_lt(player.global_position.distance_to(pos0), 0.001, "siedząc nie porusza się")
	assert_eq(player.velocity, Vector3.ZERO, "prędkość zerowa")
	# ataki zablokowane
	var wc := player.weapon_controller
	if wc != null:
		var before := bool(wc.call("is_attacking")) if wc.has_method("is_attacking") else false
		assert_false(before, "nie atakuje siedząc")
	# wstawanie ruchem
	fi.move = Vector2(0.0, -1.0)
	await tree.physics_frame
	await tree.physics_frame
	fi.move = Vector2.ZERO
	assert_false(player.is_seated(), "ruch wstaje")
	assert_gt(player.global_position.distance_to(Vector3(0.0, 0.0, -1.0)), 0.5, "stoi obok siedziska")
	for i in range(60):
		await tree.physics_frame
	var back_y := player.fpp_camera.camera.global_position.y - player.global_position.y
	assert_almost_eq(back_y, stand_cam_y - 0.0, 0.2, "wysokość kamery przywrócona (%.2f)" % back_y)
	# interact wstaje także z siedzenia: usiądź ponownie i wstań klawiszem
	player.global_position = Vector3(1.2, 0.0, -1.0)
	fi.pressed_once[&"interact"] = true
	await tree.physics_frame
	assert_true(player.is_seated(), "ponowne usiadanie")
	for i in range(30):
		await tree.physics_frame
	fi.pressed_once[&"interact"] = true
	await tree.physics_frame
	assert_false(player.is_seated(), "interact wstaje")
	# skok też wstaje
	player.global_position = Vector3(1.2, 0.0, -1.0)
	fi.pressed_once[&"interact"] = true
	await tree.physics_frame
	for i in range(30):
		await tree.physics_frame
	fi.pressed_once[&"jump"] = true
	await tree.physics_frame
	assert_false(player.is_seated(), "skok wstaje")
	seat.queue_free()
	(ar["root"] as Node).queue_free()


func test_player_sits_on_real_monastery_pew_and_stands_in_aisle() -> void:
	var m := (load(MONASTERY) as PackedScene).instantiate() as Node3D
	tree.root.add_child(m)
	m.add_to_group("klasztor")
	var player := (load(PLAYER_SCENE) as PackedScene).instantiate() as PlayerController
	tree.root.add_child(player)
	var fi := FakeInput.new()
	player.combat_input = fi
	await tree.physics_frame
	# ławka tuż przy nawie środkowej: wybierz siedzisko o najmniejszym |z| (Godot z = -y Blendera)
	var best: Node3D = null
	for s: Node3D in _seats_of(m):
		if s.position.x > 0.0 and s.position.x < 4.0 and s.position.z < 0.0:
			if best == null or absf(s.position.z) < absf(best.position.z):
				best = s
	assert_not_null(best, "znaleziono siedzisko przy nawie")
	if best == null:
		return
	player.global_position = Vector3(best.global_position.x, 0.02, -0.6)  # nawa środkowa, obok siedziska
	player.rotation.y = 0.0  # twarzą (-Z) do ławy
	await tree.physics_frame
	await tree.physics_frame
	fi.pressed_once[&"interact"] = true
	await tree.physics_frame
	assert_true(player.is_seated(), "gracz siedzi na ławie klasztoru")
	for i in range(30):
		await tree.physics_frame
	fi.pressed_once[&"interact"] = true
	await tree.physics_frame
	assert_false(player.is_seated(), "wstał")
	var cap_clear := player.global_position.y < 0.2 and absf(player.global_position.z - best.global_position.z) < 9.0
	assert_true(cap_clear, "stoi na posadzce obok ławy")
	player.queue_free()
	m.queue_free()


func test_seat_prompt_needs_short_reach_same_height_view_and_no_wall() -> void:
	var ar := _arena()
	var player := ar["player"] as PlayerController
	var root := ar["root"] as Node3D
	var sitter := player.seat_sitter
	for i in range(5):
		await tree.physics_frame
	assert_not_null(sitter.find_seat_in_reach(), "blisko i przed kamerą: jest siedzisko")
	player.global_position = Vector3(2.0, 0.0, -1.0)
	await tree.physics_frame
	assert_true(sitter.find_seat_in_reach() == null, "2 m to za daleko")
	player.global_position = Vector3(1.2, 1.0, -1.0)
	assert_true(sitter.find_seat_in_reach() == null, "1 m wyżej: bez podpowiedzi")
	player.global_position = Vector3(1.2, 0.0, -1.0)
	player.rotation.y = -PI / 2.0
	await tree.physics_frame
	assert_true(sitter.find_seat_in_reach() == null, "tyłem do siedziska")
	player.rotation.y = 0.0
	await tree.physics_frame
	assert_true(sitter.find_seat_in_reach() == null, "bokiem do siedziska")
	player.rotation.y = PI / 2.0
	var wall := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = Vector3(0.1, 3.0, 2.0)
	cs.shape = bx
	wall.add_child(cs)
	root.add_child(wall)
	wall.global_position = Vector3(0.7, 1.5, -1.0)
	await tree.physics_frame
	await tree.physics_frame
	assert_true(sitter.find_seat_in_reach() == null, "za ścianą")
	root.queue_free()


## Z wnętrza nie widać nieba: promienie z wielu punktów we wszystkie strony trafiają w przednie ściany modelu
## w obrębie hali. Wyjątek: promień przechodzący przez otwartą bramę.
func test_hall_is_watertight_from_inside() -> void:
	var m := (load(MONASTERY) as PackedScene).instantiate() as Node3D
	tree.root.add_child(m)
	await tree.physics_frame
	await tree.physics_frame
	var space := m.get_world_3d().direct_space_state
	var points: Array[Vector3] = []
	for x: float in [-10.4, -7.0, -3.0, 1.0, 6.0, 10.4]:
		for z: float in [-5.0, -3.0, 0.0, 3.0, 5.0]:  # nawa boczna, ławy, nawa środkowa
			for y: float in [1.6, 3.5]:
				points.append(Vector3(x, y, z))
	points.append(Vector3(10.2, 2.6, -4.0))   # nad popiersiem
	points.append(Vector3(9.0, 1.6, -4.0))    # przy popiersiu
	points.append(Vector3(-9.5, 1.7, 0.0))    # ołtarz
	points.append(Vector3(0.0, 9.0, 0.0))     # pod dachem
	points.append(Vector3(-8.0, -1.4, 2.8))   # krypta
	points.append(Vector3(-10.0, -1.0, 1.5))
	points.append(Vector3(-7.8, -1.2, 4.3))
	points.append(Vector3(-7.8, -0.6, -1.0))  # zejście
	var rays := 0
	var escaped := 0
	var first := ""
	for p: Vector3 in points:
		for iy in range(-1, 10):
			var el := deg_to_rad(10.0 * iy)
			for ia in range(36):
				var az := deg_to_rad(10.0 * ia + 3.0)
				var d := Vector3(cos(el) * cos(az), sin(el), cos(el) * sin(az))
				if iy == 9 and ia > 0:
					continue
				var q := PhysicsRayQueryParameters3D.create(p, p + d * 60.0)
				q.hit_back_faces = false
				q.hit_from_inside = false
				var hit := space.intersect_ray(q)
				rays += 1
				if d.z < -0.001:  # brama w północnym murze (Godot -Z)
					var t := (-5.9 - p.z) / d.z
					var g := p + d * t
					if t > 0.0 and g.x > 4.8 and g.x < 7.2 and g.y < 3.8 and (hit.is_empty() or (hit["position"] as Vector3).z < -5.45):
						continue
				var inside := false
				if not hit.is_empty():
					var h: Vector3 = hit["position"]
					inside = absf(h.x) <= 11.9 and absf(h.z) <= 7.0 and h.y <= 14.6 and h.y >= -3.4
				if not inside:
					escaped += 1
					if first.is_empty():
						first = "z %s w %s -> %s" % [p, d, hit.get("position", "niebo")]
	m.queue_free()
	assert_gt(float(rays), 20000.0, "liczba promieni (%d)" % rays)
	assert_eq(escaped, 0, "promienie uciekające z wnętrza (%d, np. %s)" % [escaped, first])


## Styl projektu: low poly, ale cieniowanie gładkie. W modelach z tej serii pozycje wierzchołków z rozciętymi
## normalnymi (twardymi kantami) to wyjątek, nie reguła. Mury i posadzki klasztoru (ostre narożniki) pominięte.
func test_models_are_smooth_shaded() -> void:
	var files: Array[String] = [MONASTERY]
	for f: String in DirAccess.get_files_at("res://assets/models/farm"):
		if f.ends_with(".glb"):
			files.append("res://assets/models/farm/" + f)
	assert_ge(float(files.size()), 19.0, "modele do sprawdzenia")
	for path in files:
		var m := (load(path) as PackedScene).instantiate() as Node3D
		var positions := 0
		var split := 0
		for n: Node in m.find_children("*", "MeshInstance3D", true, false):
			var nm := String(n.name)
			if path == MONASTERY and not (nm.begins_with("Pews") or nm.begins_with("Furnishing") or nm.begins_with("Cloister") or nm.begins_with("Decor")):
				continue
			var mesh := (n as MeshInstance3D).mesh
			for i in range(mesh.get_surface_count()):
				var arr := mesh.surface_get_arrays(i)
				var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var nr: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
				var seen := {}
				var hard := {}
				for k in range(v.size()):
					var key := v[k].snappedf(0.001)
					if not seen.has(key):
						seen[key] = nr[k]
					elif (seen[key] as Vector3).dot(nr[k]) < 0.9:
						hard[key] = true
				positions += seen.size()
				split += hard.size()
		m.free()
		var share := float(split) / float(maxi(positions, 1))
		assert_gt(float(positions), 0.0, "%s: ma siatkę" % path.get_file())
		assert_lt(share, 0.25, "%s: twarde kanty w %.0f%% wierzchołków" % [path.get_file(), share * 100.0])


## Budowle gospodarstwa mają sloty z arkusza i rozwinięcie UV w skali świata (pod kafelkowane tekstury).
func test_building_material_slots_and_uvs() -> void:
	var want := {
		"farmhouse": ["M_Wall_HalfTimber", "M_Roof_Thatch", "M_Door_Oak", "M_Foundation", "M_Window_Glass", "M_Wall_Fieldstone"],
		"windmill": ["M_Wall_Fieldstone", "M_Foundation", "M_Wall_Shingle", "M_Roof_Shingle", "M_Door_Oak", "M_Window_Glass"],
		"stone_wall": ["M_Wall_Fieldstone", "M_Foundation"],
		"shrine": ["M_Wall_Fieldstone", "M_Foundation"],
	}
	for file: String in want:
		var m := (load("res://assets/models/farm/%s.glb" % file) as PackedScene).instantiate() as Node3D
		var slots: Dictionary = _scan(m)["mats"]
		for key: String in want[file]:
			assert_true(slots.has(key), "%s: slot %s" % [file, key])
		for n: Node in m.find_children("*", "MeshInstance3D", true, false):
			var mesh := (n as MeshInstance3D).mesh
			for i in range(mesh.get_surface_count()):
				var uvs: Variant = mesh.surface_get_arrays(i)[Mesh.ARRAY_TEX_UV]
				assert_true(uvs != null and (uvs as PackedVector2Array).size() > 0, "%s: UV na powierzchni %d" % [file, i])
		m.free()


## Popiersie Ala Solusa stoi na płycie ołtarza, pośrodku, tabliczką do nawy i ław; zejście do krypty pozostaje wolne.
func test_bust_stands_on_altar_facing_nave() -> void:
	var m := (load(MONASTERY) as PackedScene).instantiate() as Node3D
	tree.root.add_child(m)
	await tree.physics_frame
	await tree.physics_frame
	var bust := m.find_child("PaladinBust*", true, false) as MeshInstance3D
	var text := m.find_child("AlaSolus_Inscription*", true, false) as MeshInstance3D
	assert_not_null(bust, "popiersie")
	assert_not_null(text, "napis ALA SOLUS")
	if bust == null or text == null:
		m.queue_free()
		return
	var box := bust.global_transform * bust.get_aabb()
	var q := PhysicsRayQueryParameters3D.create(Vector3(-9.5, 3.0, 1.3), Vector3(-9.5, -1.0, 1.3))
	var hit := m.get_world_3d().direct_space_state.intersect_ray(q)
	assert_false(hit.is_empty(), "płyta ołtarza pod promieniem")
	if not hit.is_empty():
		assert_almost_eq((hit["position"] as Vector3).y, box.position.y, 0.02, "podstawa popiersia na płycie")
	assert_almost_eq(box.position.y, ALTAR_TOP, 0.02, "płyta ołtarza na 1,1 m")
	assert_almost_eq(box.get_center().z, 0.0, 0.05, "na osi nawy")
	assert_true(box.position.x >= -10.1 and box.end.x <= -8.9 and box.position.z >= -1.4 and box.end.z <= 1.4, "nie wystaje poza płytę %s" % box)
	# tabliczka z napisem jest z przodu: po stronie nawy (+X), na dole cokołu, pośrodku, czytelnej wielkości
	var tb := text.global_transform * text.get_aabb()
	assert_gt(tb.get_center().x, -9.5 + 0.2, "napis patrzy na nawę (+X)")
	assert_almost_eq(tb.get_center().z, 0.0, 0.03, "napis pośrodku")
	assert_true(tb.size.y >= 0.05 and tb.size.y <= 0.09, "wysokość liter %.3f m" % tb.size.y)
	assert_true(tb.size.z >= 0.30 and tb.size.z <= 0.55, "szerokość napisu %.3f m" % tb.size.z)
	assert_lt(tb.end.y, box.position.y + 0.2, "napis na cokole")
	# czerwony pióropusz sięga nad hełm, głowy lwów rozszerzają naramienniki
	var plume_top := 0.0
	for i in range(bust.mesh.get_surface_count()):
		if bust.mesh.surface_get_material(i).resource_name == "bust_red":
			for v: Vector3 in (bust.mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
				plume_top = maxf(plume_top, (bust.global_transform * v).y)
	assert_gt(plume_top, ALTAR_TOP + 1.35, "pióropusz (%.2f)" % plume_top)
	assert_gt(box.size.z, 0.85, "szerokie naramienniki (%.2f)" % box.size.z)
	var tris := 0
	for n: Node in [bust, text]:
		var mesh := (n as MeshInstance3D).mesh
		for i in range(mesh.get_surface_count()):
			tris += mesh.surface_get_arrays(i)[Mesh.ARRAY_INDEX].size() / 3
	assert_le(tris, BUST_TRI_BUDGET, "trójkąty popiersia z cokołem (%d)" % tris)
	m.queue_free()


## Kolory wierzchołków (zużycie, fasety, kolczuga) muszą przejść przez import, inaczej popiersie jest jednolite.
func test_bust_materials_use_vertex_colors() -> void:
	var m := (load(MONASTERY) as PackedScene).instantiate() as Node3D
	var bust := m.find_child("PaladinBust*", true, false) as MeshInstance3D
	for i in range(bust.mesh.get_surface_count()):
		var mat := bust.mesh.surface_get_material(i) as BaseMaterial3D
		assert_true(mat.vertex_color_use_as_albedo, "%s: kolory wierzchołków" % mat.resource_name)
	m.free()


## Gracz (ta sama kapsuła i prędkość skoku) skacze na popiersie z posadzki i z płyty ołtarza, z każdej strony,
## skacząc dalej przy każdym oparciu: nigdy nie staje powyżej płyty ołtarza.
func test_player_capsule_cannot_stand_on_bust() -> void:
	var m := (load(MONASTERY) as PackedScene).instantiate() as Node3D
	tree.root.add_child(m)
	var starts: Array[Vector3] = []
	for z: float in [-1.0, 1.0]:  # z płyty ołtarza, z boków
		for x: float in [-9.75, -9.5, -9.2]:
			starts.append(Vector3(x, ALTAR_TOP + 0.02, z * 1.02))
	for z: float in [-1.6, -0.6, -0.2, 0.0, 0.2, 0.6, 1.6]:  # z posadzki od nawy
		starts.append(Vector3(-8.3, 0.05, z))
	for z: float in [-0.4, 0.0, 0.4]:  # zza ołtarza
		starts.append(Vector3(-10.55, 0.05, z))
	var bodies: Array[CharacterBody3D] = []
	for p: Vector3 in starts:
		var body := CharacterBody3D.new()
		var cs := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.36
		cap.height = 1.76
		cs.shape = cap
		cs.position.y = 0.88
		body.add_child(cs)
		body.collision_layer = 0  # kapsuły nie widzą się nawzajem
		tree.root.add_child(body)
		body.global_position = p
		bodies.append(body)
	await tree.physics_frame
	var delta := 1.0 / Engine.physics_ticks_per_second
	var standing := 0
	var highest := 0.0
	var jumps := 0
	for frame in range(420):
		for b: CharacterBody3D in bodies:
			var to := Vector2(-9.5 - b.global_position.x, -b.global_position.z)
			var v := to.normalized() * minf(4.0, to.length() * 10.0)
			b.velocity.x = v.x
			b.velocity.z = v.y
			b.velocity.y -= 9.8 * delta
			if b.is_on_floor():
				b.velocity.y = LocomotionState.JUMP_VELOCITY
				jumps += 1
			b.move_and_slide()
			highest = maxf(highest, b.global_position.y)
			var over := absf(b.global_position.x + 9.5) < 0.5 and absf(b.global_position.z) < 0.7
			if b.is_on_floor() and over and b.global_position.y > ALTAR_TOP + 0.12:
				standing += 1
		await tree.physics_frame
	for b: CharacterBody3D in bodies:
		b.queue_free()
	m.queue_free()
	assert_gt(float(jumps), 100.0, "kapsuły faktycznie skakały (%d)" % jumps)
	assert_gt(highest, ALTAR_TOP + 1.2, "skoki sięgały popiersia (%.2f)" % highest)
	assert_eq(standing, 0, "klatki stania na popiersiu (najwyżej %.2f m)" % highest)


## Kapsuła o wymiarach gracza idąca po prostej do punktu; zwraca odległość poziomą, na której stanęła.
func _walk(body: CharacterBody3D, to: Vector3, stop: float) -> float:
	var frames := 0
	while frames < 900:
		var d := Vector2(to.x - body.global_position.x, to.z - body.global_position.z)
		if d.length() <= stop:
			break
		var v := d.normalized() * minf(3.0, d.length() * 60.0)
		body.velocity = Vector3(v.x, -1.0, v.y)
		var before := body.global_position
		body.move_and_slide()
		await tree.physics_frame
		frames += 1
		if frames > 5 and body.global_position.distance_to(before) < 0.001:
			break
	return Vector2(to.x - body.global_position.x, to.z - body.global_position.z).length()


func test_capsule_walks_aisles_and_into_every_pew_row() -> void:
	var m := (load(MONASTERY) as PackedScene).instantiate() as Node3D
	tree.root.add_child(m)
	var body := CharacterBody3D.new()
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.36
	cap.height = 1.76
	cs.shape = cap
	cs.position.y = 0.88
	body.add_child(cs)
	tree.root.add_child(body)
	await tree.physics_frame
	await tree.physics_frame
	# nawa środkowa do ołtarza (południowa połowa: północną przy ołtarzu zajmuje zejście do krypty)
	body.global_position = Vector3(10.3, 0.05, 0.5)
	assert_lt(await _walk(body, Vector3(-8.0, 0.0, 0.5), 0.1), 0.15, "nawa środkowa aż do ołtarza")
	var rows := {}
	for s: Node3D in _seats_of(m):
		var key := Vector2(snappedf(s.position.x, 0.01), signf(s.position.z))
		if not rows.has(key):
			rows[key] = []
		(rows[key] as Array).append(s.position)
	assert_eq(rows.size(), 18, "rzędy po obu stronach nawy")
	var xs: Array[float] = []
	for key: Vector2 in rows:
		if not xs.has(key.x):
			xs.append(key.x)
		var seats: Array = rows[key]
		seats.sort_custom(func(a: Vector3, b: Vector3) -> bool: return absf(a.z) < absf(b.z))
		var lane := (seats[0] as Vector3).x - 0.62  # przed siedziskiem (ławy patrzą na -X)
		body.global_position = Vector3(lane, 0.05, key.y * 0.45)
		for seat: Vector3 in seats:
			await _walk(body, Vector3(lane, 0.0, seat.z), 0.08)
			await _walk(body, Vector3(seat.x, 0.0, seat.z), 0.45)
			var reached := Vector2(seat.x - body.global_position.x, seat.z - body.global_position.z).length()
			assert_lt(reached, 0.5, "dojście do siedziska %s (%.2f m)" % [seat, reached])
			assert_lt(await _walk(body, Vector3(lane, 0.0, seat.z), 0.08), 0.15, "bez zakleszczenia przy %s" % seat)
		assert_lt(await _walk(body, Vector3(lane, 0.0, key.y * 0.45), 0.1), 0.15, "powrót na nawę z rzędu %s" % key)
	xs.sort()
	for i in range(1, xs.size()):
		assert_ge(xs[i] - xs[i - 1] - 0.51, 0.95, "prześwit między rzędami")
	# boczne przejścia na całej długości ław (co najmniej 1,2 m)
	for z: float in [-4.87, 4.87]:
		body.global_position = Vector3(-5.9, 0.05, z)
		assert_lt(await _walk(body, Vector3(10.4, 0.0, z), 0.1), 0.15, "boczne przejście z = %.1f" % z)
	var space := m.get_world_3d().direct_space_state
	for x: float in xs:
		for side: float in [-1.0, 1.0]:
			var q := PhysicsRayQueryParameters3D.create(Vector3(x, 0.3, side * 5.45), Vector3(x, 0.3, side * 3.0))
			var hit := space.intersect_ray(q)
			assert_true(hit.is_empty() or 5.5 - absf((hit["position"] as Vector3).z) >= 1.2, "przejście boczne przy x = %.1f ma 1,2 m" % x)
	body.queue_free()
	m.queue_free()


## Widoczne powierzchnie budowli korzystają z biblioteki materiałów z arkusza (materials/buildings/), nie z kolorów zastępczych.
func test_buildings_use_material_library() -> void:
	var files: Array[String] = [MONASTERY]
	for f: String in ["farmhouse", "windmill", "bridge", "stone_wall", "shrine", "headstone_0", "headstone_1", "headstone_2"]:
		files.append("res://assets/models/farm/%s.glb" % f)
	for path in files:
		var m := (load(path) as PackedScene).instantiate() as Node3D
		var lib := 0
		var worn := 0
		for n: Node in m.find_children("*", "MeshInstance3D", true, false):
			var mesh := (n as MeshInstance3D).mesh
			for i in range(mesh.get_surface_count()):
				var mat := mesh.surface_get_material(i)
				if not mat.resource_name.begins_with("M_"):
					continue  # detale spoza arkusza (żelazo, świece, sukno, ławy)
				assert_true(mat.resource_path.begins_with("res://materials/buildings/"), "%s: %s z biblioteki (%s)" % [path.get_file(), mat.resource_name, mat.resource_path])
				lib += 1
				if mat.resource_path.contains("/worn/"):
					worn += 1
		assert_gt(lib, 0, "%s: ma powierzchnie z biblioteki" % path.get_file())
		if path.get_file() != "bridge.glb":
			assert_gt(worn, 0, "%s: warianty zużyte" % path.get_file())
		m.free()
