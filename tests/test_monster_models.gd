class_name TestMonsterModels
extends GutTest

## Modele potworow (ghul, topielec) z assets/blender/generate_monsters.py: jedna siatka na szkielecie, kosci, budzet
## trojkatow, atlas tekstur (albedo/normalna/szorstkosc) i okluzja w kolorach wierzcholkow, swiecace oczy, wymiary
## wzgledem kapsuly i zasiegow, stopy na ziemi i deformacja siatki (poza spoczynkowa, chod, ataki).

const KINDS: Array[StringName] = [&"ghul", &"topielec"]
const PARENTS := {
	"Pelvis": "Root", "Torso": "Pelvis", "Head": "Torso", "Jaw": "Head", "ArmL": "Torso", "ForeL": "ArmL",
	"ArmR": "Torso", "ForeR": "ArmR", "LegL": "Pelvis", "ShinL": "LegL", "FootL": "ShinL", "LegR": "Pelvis",
	"ShinR": "LegR", "FootR": "ShinR", "ClothF": "Pelvis", "ClothB": "Pelvis", "Marker_Mouth": "Head",
	"Marker_Eyes": "Head", "Marker_Hit": "Root", "Marker_Claw_L": "ForeL", "Marker_Claw_R": "ForeR",
}
## [min, max] wysokosci siatki w spoczynku (m): kapsula ghula 1,55, topielca 1,9 (oczy AI na 0,9 wysokosci kapsuly).
const HEIGHT := {&"ghul": [1.3, 1.65], &"topielec": [1.65, 2.0]}


func _spawn(k: StringName) -> ArenaMonster:
	await tree.process_frame  # korzen drzewa gotowy, zanim potwor dostanie pozycje
	var m := ArenaMonster.spawn(tree.root, k, Vector3.ZERO, 0.0, 5)
	await tree.process_frame
	m.set_physics_process(false)
	return m


## Wszystkie wierzcholki w ukladzie potwora, po skinningu liczonym na CPU: {lo, hi, points}.
func _bounds(m: ArenaMonster) -> Dictionary:
	var lo := Vector3.ONE * 1e9
	var hi := -lo
	var points := PackedVector3Array()
	var inv := m.global_transform.affine_inverse()
	var skel := m.skeleton
	for n in m.visual.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		var binds: Array[Transform3D] = []
		for i in mi.skin.get_bind_count():
			var bone := mi.skin.get_bind_bone(i)
			if bone < 0:
				bone = skel.find_bone(mi.skin.get_bind_name(i))
			binds.append(inv * skel.global_transform * skel.get_bone_global_pose(bone) * mi.skin.get_bind_pose(i))
		for s in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(s)
			var verts := arr[Mesh.ARRAY_VERTEX] as PackedVector3Array
			var bones := arr[Mesh.ARRAY_BONES] as PackedInt32Array
			var weights := arr[Mesh.ARRAY_WEIGHTS] as PackedFloat32Array
			var per := bones.size() / verts.size()
			for v in verts.size():
				var p := Vector3.ZERO
				var total := 0.0
				for k in per:
					var w := weights[v * per + k]
					if w > 0.0:
						p += binds[bones[v * per + k]] * verts[v] * w
						total += w
				p /= total
				points.append(p)
				lo = lo.min(p)
				hi = hi.max(p)
	return {"lo": lo, "hi": hi, "points": points}


func _pose(m: ArenaMonster, key: StringName, phase: StringName, speed: float = 0.0, gait: float = 0.0) -> void:
	m.state = ArenaMonster.State.ATTACK if key != &"" else ArenaMonster.State.IDLE
	m.attack_key = key
	m.attack_phase = phase
	m.attack_t = 1.0
	m.velocity = Vector3(0.0, 0.0, -speed)
	for _i in 40:
		m._gait = gait - (3.0 + speed * m._gait_rate()) / 60.0
		m._clock = 0.0
		m._animate(1.0 / 60.0)


func test_model_is_one_skinned_mesh_with_expected_bones() -> void:
	for k in KINDS:
		var path := String(ArenaMonster.kind_config(k)["model"])
		assert_true(ResourceLoader.exists(path), "%s: glb istnieje" % k)
		var model := (load(path) as PackedScene).instantiate() as Node3D
		var meshes := model.find_children("*", "MeshInstance3D", true, false)
		assert_eq(meshes.size(), 1, "%s: jedna siatka ciala" % k)
		var skel := model.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
		for n in PARENTS:
			if String(n).begins_with("Marker_"):
				continue
			var i := skel.find_bone(n)
			assert_ge(float(i), 0.0, "%s: kosc %s" % [k, n])
			if i >= 0:
				var up := skel.get_bone_parent(i)
				assert_eq(skel.get_bone_name(up) if up >= 0 else "", PARENTS[n], "%s: rodzic %s" % [k, n])
				assert_true(skel.get_bone_rest(i).basis.is_equal_approx(Basis.IDENTITY), "%s: %s bez obrotu spoczynkowego" % [k, n])
		model.free()
		var m := await _spawn(k)
		for p in ArenaMonster.PART_NAMES:
			assert_not_null(m.parts.get(p), "%s: wezel animacji %s" % [k, p])
		for marker in [&"Marker_Mouth", &"Marker_Eyes", &"Marker_Hit", &"Marker_Claw_L", &"Marker_Claw_R"]:
			var node := m.markers.get(marker) as Node3D
			assert_not_null(node, "%s: %s" % [k, marker])
			if node != null:
				assert_eq(String(node.get_parent().name), PARENTS[String(marker)], "%s: rodzic %s" % [k, marker])
		m.free()


## Poza ataku przesuwa wierzcholki plynnie: krawedzie siatki nie rozciagaja sie w drzazgi przy stawach.
func test_skin_deforms_without_tearing() -> void:
	var poses := {&"ghul": [&"frenzy", &"strike"], &"topielec": [&"grab", &"hold"]}
	for k in KINDS:
		var m := await _spawn(k)
		var rest := _bounds(m)["points"] as PackedVector3Array
		_pose(m, poses[k][0], poses[k][1])
		var bent := _bounds(m)["points"] as PackedVector3Array
		var moved := 0
		for i in rest.size():
			if rest[i].distance_to(bent[i]) > 0.05:
				moved += 1
		assert_gt(float(moved) / rest.size(), 0.2, "%s: siatka podaza za koscmi" % k)
		var mi := m.visual.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
		var offset := 0
		var torn := 0
		var edges := 0
		for s in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(s)
			var idx := arr[Mesh.ARRAY_INDEX] as PackedInt32Array
			for t in range(0, idx.size(), 3):
				for e in 3:
					var a := offset + idx[t + e]
					var b := offset + idx[t + (e + 1) % 3]
					edges += 1
					if bent[a].distance_to(bent[b]) > rest[a].distance_to(rest[b]) * 2.5 + 0.03:
						torn += 1
			offset += (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		assert_lt(float(torn) / edges, 0.01, "%s: rozciagniete krawedzie %d/%d" % [k, torn, edges])
		m.free()


func test_triangle_budget_materials_and_eyes() -> void:
	for k in KINDS:
		var m := await _spawn(k)
		var tris := 0
		var eyes := 0
		var painted := 0
		for n in m.visual.find_children("*", "MeshInstance3D", true, false):
			var mi := n as MeshInstance3D
			assert_not_null(mi.material_overlay, "%s: %s ma nakladke blysku trafienia" % [k, mi.name])
			for s in mi.mesh.get_surface_count():
				var arr := mi.mesh.surface_get_arrays(s)
				var idx: Variant = arr[Mesh.ARRAY_INDEX]
				tris += ((idx as PackedInt32Array).size() if idx != null else (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
				var mat := mi.mesh.surface_get_material(s) as BaseMaterial3D
				assert_not_null(mat, "%s: %s ma material" % [k, mi.name])
				if mat == null:
					continue
				if mat.resource_name.ends_with("_eye"):
					eyes += 1
					assert_true(mat.emission_enabled and mat.emission_energy_multiplier > 1.0, "%s: oczy swieca" % k)
					assert_eq(String(mi.name), "Body", "%s: oczy w siatce ciala" % k)
				else:
					painted += 1
					assert_true(mat.vertex_color_use_as_albedo, "%s: %s kolory wierzcholkow jako albedo" % [k, mi.name])
					assert_true(arr[Mesh.ARRAY_COLOR] != null, "%s: %s ma kolory wierzcholkow" % [k, mi.name])
					assert_true(arr[Mesh.ARRAY_TEX_UV] != null, "%s: %s ma UV atlasu" % [k, mi.name])
					assert_true(mat.albedo_texture != null and mat.albedo_texture.get_width() >= 1024, "%s: %s atlas albedo" % [k, mi.name])
					assert_true(mat.normal_enabled and mat.normal_texture != null, "%s: %s mapa normalnych" % [k, mi.name])
					assert_true(mat.roughness_texture != null, "%s: %s mapa szorstkosci" % [k, mi.name])
		assert_ge(float(tris), 4000.0, "%s: co najmniej 4 tys. trojkatow (%d)" % [k, tris])
		assert_le(float(tris), 20000.0, "%s: najwyzej 20 tys. trojkatow (%d)" % [k, tris])
		assert_eq(eyes, 1, "%s: jedna powierzchnia oczu" % k)
		assert_ge(float(painted), 1.0, "%s: powierzchnie malowane" % k)
		m.free()


## Mapy normalnych maja niesc relief (nie plaski kolor 0.5/0.5/1), siatki styczne, a import generuje LOD.
func test_normal_maps_are_not_flat_and_lods_enabled() -> void:
	for k in KINDS:
		var m := await _spawn(k)
		var seen := {}
		for n in m.visual.find_children("*", "MeshInstance3D", true, false):
			var mi := n as MeshInstance3D
			for s in mi.mesh.get_surface_count():
				var mat := mi.mesh.surface_get_material(s) as BaseMaterial3D
				if mat == null or mat.resource_name.ends_with("_eye"):
					continue
				assert_true(mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_TANGENT] != null, "%s: %s ma styczne" % [k, mi.name])
				if mat.normal_texture == null or seen.has(mat.normal_texture):
					continue
				seen[mat.normal_texture] = true
				var img := mat.normal_texture.get_image()
				if img.is_compressed():
					img.decompress()
				var bent := 0
				var total := 0
				for y in range(0, img.get_height(), 8):
					for x in range(0, img.get_width(), 8):
						var c := img.get_pixel(x, y)
						total += 1
						if Vector2(c.r - 0.5, c.g - 0.5).length() > 0.08:
							bent += 1
				assert_gt(float(bent) / float(total), 0.12, "%s: normalne z reliefem (%d/%d)" % [k, bent, total])
		assert_gt(float(seen.size()), 0.0, "%s: ma mape normalnych" % k)
		var path := String(m.kind_cfg["model"]) + ".import"
		assert_true(FileAccess.get_file_as_string(path).contains("meshes/generate_lods=true"), "%s: LOD z importu" % k)
		m.free()


func test_size_matches_capsule_and_reach() -> void:
	for k in KINDS:
		var m := await _spawn(k)
		var cfg := ArenaMonster.kind_config(k)
		var b := _bounds(m)
		var lo: Vector3 = b["lo"]
		var hi: Vector3 = b["hi"]
		assert_almost_eq(lo.y, 0.0, 0.02, "%s: stopy na ziemi (min y)" % k)
		assert_ge(hi.y, float(HEIGHT[k][0]), "%s: wysokosc min (%.2f)" % [k, hi.y])
		assert_le(hi.y, float(HEIGHT[k][1]), "%s: wysokosc max (%.2f)" % [k, hi.y])
		assert_le(hi.x - lo.x, 1.4, "%s: szerokosc" % k)
		assert_gt(-lo.z, float(cfg["capsule_radius"]) * 0.8, "%s: przod w -Z, pysk/szpony przed kapsula" % k)
		var eyes := m.to_local(m.marker_position(&"Marker_Eyes", Vector3.ZERO))
		assert_lt(eyes.z, -0.2, "%s: oczy z przodu" % k)
		assert_almost_eq(eyes.y, m.to_local(m.get_eye_position()).y, 0.4, "%s: oczy blisko wysokosci oczu AI" % k)
		var mouth: Vector3 = m.to_local(m.marker_position(&"Marker_Mouth", Vector3.ZERO))
		assert_lt(mouth.y, eyes.y, "%s: usta pod oczami" % k)
		m.free()


func test_attack_poses_reach_within_ai_ranges() -> void:
	var g := await _spawn(&"ghul")
	_pose(g, &"frenzy", &"strike")
	var claw := g.to_local(g.marker_position(&"Marker_Claw_L", Vector3.ZERO))
	assert_gt(-claw.z, 1.0, "ghul: ciecie siega przed siebie (%.2f)" % -claw.z)
	assert_le(-claw.z, float(g.attack_cfg(&"frenzy")["reach"]), "ghul: szpony nie dalej niz zasieg frenzy")
	assert_gt(claw.y, 0.3, "ghul: ciecie na wysokosci ofiary")
	g.free()
	var t := await _spawn(&"topielec")
	_pose(t, &"grab", &"hold")
	for n in [&"Marker_Claw_L", &"Marker_Claw_R"]:
		var c := t.to_local(t.marker_position(n, Vector3.ZERO))
		assert_gt(-c.z, float(t.attack_cfg(&"grab")["stop_distance"]) - 0.1, "topielec: chwyt siega trzymanego gracza (%.2f)" % -c.z)
		assert_le(-c.z, float(t.attack_cfg(&"grab")["reach"]), "topielec: rece nie dalej niz zasieg chwytu")
		assert_gt(c.y, 0.7, "topielec: rece na wysokosci tulowia gracza")
	_pose(t, &"spit", &"windup")
	var mouth: Vector3 = t.call("_mouth_world")
	assert_gt(mouth.y, 1.3, "topielec: plwocina wylatuje z pyska")
	assert_lt(mouth.z, -0.1, "topielec: pysk przed cialem")
	t.free()


func test_feet_stay_on_ground_in_gait_and_attacks() -> void:
	var poses := {
		&"ghul": [[&"frenzy", &"windup"], [&"frenzy", &"strike"], [&"pounce", &"windup"], [&"pounce", &"recover"], [&"feed", &"eat"]],
		&"topielec": [[&"spit", &"windup"], [&"spit", &"recover"], [&"grab", &"windup"], [&"grab", &"hold"], [&"submerge", &"exposed"]],
	}
	for k in KINDS:
		var m := await _spawn(k)
		var run := float(m.kind_cfg["run_speed"])
		for gait in [0.0, 1.57, 3.14, 4.71]:
			_pose(m, &"", &"", run, gait)
			var lo: Vector3 = _bounds(m)["lo"]
			assert_almost_eq(lo.y, 0.0, 0.07, "%s: bieg faza %.2f, najnizszy punkt" % [k, gait])
		for p in poses[k]:
			_pose(m, p[0], p[1])
			var lo: Vector3 = _bounds(m)["lo"]
			assert_almost_eq(lo.y, 0.0, 0.09, "%s: %s/%s, najnizszy punkt" % [k, p[0], p[1]])
		m.free()


func test_living_monsters_are_animated_by_physics() -> void:
	for k in KINDS:
		var m := await _spawn(k)
		m.set_physics_process(true)
		m.autonomous = false
		assert_true(m.start_attack(&"frenzy" if k == &"ghul" else &"grab"), "%s: atak startuje" % k)
		var arm := m.parts[&"ArmR"] as Node3D
		for _i in 20:
			await tree.physics_frame
		assert_gt(arm.rotation.length(), 0.3, "%s: zywy potwor przyjmuje poze ataku" % k)
		m.free()


func test_hit_flash_fades_on_corpse() -> void:
	for k in KINDS:
		var m := await _spawn(k)
		m.set_physics_process(true)
		m.take_hit(1e9, 1, true, Vector3.BACK)
		assert_true(m.is_dead, "%s: zabity" % k)
		for _i in 20:
			await tree.physics_frame
		var head := m.visual.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
		assert_almost_eq(float(head.get_instance_shader_parameter("flash_amount")), 0.0, 0.01, "%s: trup nie zostaje czerwony" % k)
		m.free()


func test_pounce_leaves_ground_and_corpse_rests_on_floor() -> void:
	var g := await _spawn(&"ghul")
	_pose(g, &"pounce", &"flight")
	assert_gt((_bounds(g)["lo"] as Vector3).y, 0.1, "ghul: w locie stopy nad ziemia")
	g.free()
	for k in KINDS:
		for sign_value in [1.0, -1.0]:
			var m := await _spawn(k)
			m.is_dead = true
			m._fall_sign = sign_value
			m._death_t = 2.0
			for _i in 60:
				m._animate(1.0 / 60.0)
			var b := _bounds(m)
			assert_lt((b["hi"] as Vector3).y, 1.1, "%s: trup lezy (%.0f)" % [k, sign_value])
			assert_gt((b["lo"] as Vector3).y, -0.25, "%s: trup nie zapada sie w podloge (%.0f): %.2f" % [k, sign_value, (b["lo"] as Vector3).y])
			m.free()
