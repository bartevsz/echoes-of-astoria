extends GutTest

## 23.12: stroje przeciwników (bandyta, łotr, zbir) na wspólnym szkielecie: broń → strój, zmiana przy
## odrodzeniu z puli, skin na kościach ragdolla, budżet trójkątów, brak przenikania głowy / maski / kaptura
## w klatkach klipów, odróżnienie od NPC.

const EXPECTED := {&"dagger": &"rogue", &"sword_1h": &"bandit", &"sword_2h": &"thug", &"axe": &"thug", &"crossbow": &"bandit"}
const KINDS: Array[StringName] = [&"bandit", &"rogue", &"thug"]
const PART_HEAD := 1
const PART_HEADGEAR := 2
## Dopuszczalne przesunięcie maski / kaptura / kapelusza względem głowy [m].
const DRIFT_TOL := 0.005
## Dopuszczalne wejście innych części stroju w twarz [m] i udział takich wierzchołków.
const PENETRATION_TOL := 0.012


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


func _arena() -> Dictionary:
	var root := Node3D.new()
	tree.root.add_child(root)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(80.0, 1.0, 80.0)
	col.shape = box
	col.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(col)
	root.add_child(floor_body)
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	root.add_child(player)
	var director := EnemyDirector.new()
	director.height_fn = func(_x: float, _z: float) -> float: return 0.0
	root.add_child(director)
	await tree.process_frame
	player.global_position = Vector3(0.0, 0.05, 0.0)
	director.build(null, player)
	director.nav.exclude_nodes.append(floor_body)
	return {"root": root, "player": player, "director": director}


func _close(a: Dictionary) -> void:
	(a["root"] as Node).queue_free()
	await tree.process_frame


func _spawn(a: Dictionary, weapon: StringName, x: float = 0.0) -> EnemyCombatant:
	return (a["director"] as EnemyDirector).spawn_at(Vector3(x, 0.05, -30.0), 0.0, weapon)


func _tris(mesh: Mesh) -> int:
	var n := 0
	for s in mesh.get_surface_count():
		n += (mesh.surface_get_arrays(s)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	return n


func test_every_weapon_gets_its_archetype() -> void:
	var a := await _arena()
	var x := 0.0
	for weapon: StringName in EXPECTED:
		var e := _spawn(a, weapon, x)
		x += 3.0
		await _frames(1)
		assert_eq(e.appearance.archetype, EXPECTED[weapon], "%s → %s" % [weapon, EXPECTED[weapon]])
		assert_not_null(e.appearance.body.mesh, "siatka ciała")
		assert_true(e.appearance.body.is_visible_in_tree(), "ciało widoczne")
		var meshes := e.body_animator.skeleton.find_children("Mannequin", "MeshInstance3D", false, false)
		assert_eq(meshes.size(), 0, "wróg bez siatki manekina")
		assert_not_null(e.appearance.body.material_overlay, "błysk trafienia podpięty")
		for mesh in e.appearance.meshes():
			assert_eq(mesh.material_overlay, e.appearance.body.material_overlay, "błysk trafienia na " + String(mesh.name))
	for weapon: StringName in EnemyCombatant.config().get("weapons", {}):
		assert_true(EXPECTED.has(weapon), "broń %s ma przewidziany strój" % weapon)
	await _close(a)


func test_pooled_enemy_switches_appearance_on_respawn() -> void:
	var a := await _arena()
	var d := a["director"] as EnemyDirector
	var e := _spawn(a, &"sword_1h")
	await _frames(1)
	assert_eq(e.appearance.archetype, &"bandit")
	_assert_stowed(e, &"crossbow")
	var body := e.appearance.body
	for step: Array in [[&"dagger", &"rogue", &""], [&"axe", &"thug", &""], [&"crossbow", &"bandit", &"sword_1h"],
			[&"sword_1h", &"bandit", &"crossbow"]]:
		d._release(e)
		var again := _spawn(a, step[0])
		await _frames(1)
		assert_eq(again, e, "ten sam przeciwnik z puli")
		assert_eq(e.appearance.archetype, step[1], "%s → %s" % [step[0], step[1]])
		_assert_stowed(e, step[2])
		assert_eq(e.appearance.body, body, "węzeł ciała ten sam (bez duplikatów)")
	assert_eq(e.appearance.body.mesh, EnemyAppearance.composed(&"bandit", e.appearance.variant)[0], "zasób siatki wspólny (cache)")
	await _close(a)


func test_skin_is_bound_to_shared_skeleton_with_weights() -> void:
	var a := await _arena()
	var rig := (load("res://assets/models/character_rig_clips.glb") as PackedScene).instantiate()
	var rig_skel := rig.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var x := 0.0
	for weapon: StringName in [&"sword_1h", &"dagger", &"axe"]:
		var e := _spawn(a, weapon, x)
		x += 3.0
		await _frames(1)
		var skel := e.body_animator.skeleton
		var mi := e.appearance.body
		assert_eq(mi.get_node(mi.skeleton), skel, "siatka pod wspólnym szkieletem")
		# Archetyp ma tę samą pozę spoczynkową co rig (inaczej klipy by go zniekształcały).
		var src := (load(String(EnemyAppearance.archetype_config(e.appearance.archetype)["model"])) as PackedScene).instantiate()
		var src_skel := src.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
		assert_eq(src_skel.get_bone_count(), rig_skel.get_bone_count(), "liczba kości")
		var worst := 0.0
		for i in rig_skel.get_bone_count():
			var j := src_skel.find_bone(rig_skel.get_bone_name(i))
			assert_ge(j, 0, "kość " + rig_skel.get_bone_name(i))
			if j >= 0:
				var r0 := rig_skel.get_bone_global_rest(i)
				var r1 := src_skel.get_bone_global_rest(j)
				worst = maxf(worst, r0.origin.distance_to(r1.origin) + r0.basis.x.distance_to(r1.basis.x) + r0.basis.y.distance_to(r1.basis.y))
		assert_lt(worst, 0.001, "poza spoczynkowa zgodna z rigiem (%s)" % e.appearance.archetype)
		src.free()
		# Wagi: każdy wierzchołek przypisany, kości ragdolla faktycznie deformują siatkę.
		var used := {}
		var bad := 0
		for s in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(s)
			var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			var per := weights.size() / (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
			for v in weights.size() / per:
				var total := 0.0
				for k in per:
					total += weights[v * per + k]
					if weights[v * per + k] > 0.05:
						used[String(mi.skin.get_bind_name(bones[v * per + k]))] = true
				bad += int(absf(total - 1.0) > 0.02)
		assert_eq(bad, 0, "wagi znormalizowane")
		for def: Array in CharacterAnimator.RAGDOLL_BONES:
			assert_ge(skel.find_bone(String(def[0])), 0, "kość ragdolla " + String(def[0]))
			assert_true(used.has(String(def[0])), "%s: siatka ma wagi na %s" % [e.appearance.archetype, def[0]])
	rig.free()
	await _close(a)


func test_ragdoll_still_works_with_outfit() -> void:
	var a := await _arena()
	var x := 0.0
	for weapon: StringName in [&"sword_1h", &"dagger", &"axe"]:
		var e := _spawn(a, weapon, x)
		x += 3.0
		await _frames(2)
		var skel := e.body_animator.skeleton
		var hips := skel.find_bone("Hips")
		var seen := {"y": INF}
		var cb := func() -> void: seen["y"] = (skel.global_transform * skel.get_bone_global_pose(hips)).origin.y
		e.take_hit(e.max_hp * 10.0, 1, true, Vector3(0.0, 0.0, -1.0), a["player"] as Node, false)
		skel.skeleton_updated.connect(cb)
		await _frames(150)
		await tree.process_frame
		skel.skeleton_updated.disconnect(cb)
		assert_true(e.body_animator.is_ragdolling(), "ragdoll")
		assert_lt(float(seen["y"]), 0.5, "%s leży" % e.appearance.archetype)
		assert_true(e.appearance.body.is_visible_in_tree(), "strój widoczny na ciele")
	await _close(a)


func test_triangle_budget() -> void:
	for kind in KINDS:
		var look := EnemyAppearance.new()
		var rig := (load("res://assets/models/character_rig_clips.glb") as PackedScene).instantiate()
		var skel := rig.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
		look.attach(skel)
		assert_ge(EnemyAppearance.variant_count(kind), 4, "%s: warianty" % kind)
		for v in EnemyAppearance.variant_count(kind):
			look.variant = v
			look.apply_archetype(kind)
			# Z odłożoną bronią (bandyta nosi zawsze jedną z dwóch, liczymy większą).
			var extra := 0
			for s: Dictionary in look.stowed:
				if s["kind"] == kind:
					extra = maxi(extra, _tris((s["node"] as MeshInstance3D).mesh))
			var n := _tris(look.body.mesh) + extra
			print("%s/%d: %d trójkątów" % [kind, v, n])
			assert_true(n >= 6000 and n <= 18000, "%s/%d: %d trójkątów (6–18 tys.)" % [kind, v, n])
			assert_eq(look.body.mesh.get_surface_count(), 1, "jedna powierzchnia = jeden draw call")
		rig.free()


func test_group_gets_different_variants_and_keeps_it_when_switching() -> void:
	var a := await _arena()
	var x := 0.0
	for weapon: StringName in [&"sword_1h", &"dagger", &"axe"]:
		var meshes := {}
		for i in 4:
			var e := _spawn(a, weapon, x)
			x += 2.0
			await _frames(1)
			meshes[e.appearance.body.mesh] = true
			if weapon == &"sword_1h":
				var before := e.appearance.body.mesh
				e.appearance.apply(&"crossbow")
				assert_eq(e.appearance.body.mesh, before, "zmiana broni nie zmienia wyglądu")
		assert_eq(meshes.size(), 4, "%s: czterech różnych z czterech" % weapon)
	await _close(a)


## Skinowanie na CPU (to samo równanie co w silniku) w próbkowanych klatkach klipów.
## Maska / kaptur / kapelusz muszą trzymać się głowy, a reszta stroju nie może wchodzić w twarz.
func test_no_head_or_mask_clipping_in_clip_frames() -> void:
	var a := await _arena()
	var x := 0.0
	for weapon: StringName in [&"sword_1h", &"dagger", &"axe", &"crossbow"]:
		var e := _spawn(a, weapon, x)
		x += 3.0
		await _frames(1)
		e.set_physics_process(false)
		var an := e.body_animator
		var skel := an.skeleton
		var ap := an.anim_player
		var clips := _sample_clips(an, weapon)
		assert_ge(clips.size(), 6, "%s: klipy do próbkowania" % weapon)
		var verts := _collect(e.appearance.body)
		var head := skel.find_bone("Head")
		# Elipsoida twarzy w układzie spoczynkowym (z wierzchołków głowy powyżej podbródka).
		var box := AABB()
		var first := true
		for v: Dictionary in verts:
			var p: Vector3 = v["p"]
			if v["part"] == PART_HEAD and p.y > 1.6:
				box = AABB(p, Vector3.ZERO) if first else box.expand(p)
				first = false
		var c := box.get_center()
		var r := box.size * 0.5
		# Próbka: pełne sprawdzenie maski, co 3. wierzchołek reszty.
		var frames := 0
		var worst_drift := 0.0
		var worst_in := 0
		var worst_clip := ""
		for clip: String in clips:
			var length := ap.get_animation(clip).length
			for f in [0.0, 0.25, 0.5, 0.75, 0.98]:
				ap.play(clip)
				ap.seek(length * f, true)
				skel.force_update_all_bone_transforms()
				frames += 1
				var mats := _bone_matrices(e.appearance.body.skin, skel)
				var to_rest := skel.get_bone_global_rest(head) * skel.get_bone_global_pose(head).affine_inverse()
				var inside := 0
				for i in verts.size():
					var v: Dictionary = verts[i]
					var gear: bool = v["part"] == PART_HEADGEAR
					if not gear and (i % 3 != 0 or v["part"] == PART_HEAD):
						continue
					var q := Vector3.ZERO
					for k in (v["b"] as Array).size():
						q += (mats[v["b"][k]] as Transform3D) * (v["p"] as Vector3) * float(v["w"][k])
					var local := to_rest * q
					if gear:
						worst_drift = maxf(worst_drift, local.distance_to(v["p"]))
					else:
						# Przód twarzy (oczy, nos): układ glTF, przód to +Z.
						var d := (local - c) / (r - Vector3.ONE * PENETRATION_TOL)
						if d.length() < 1.0 and local.z > c.z + 0.02 and local.y > 1.64:
							inside += 1
				if inside > worst_in:
					worst_in = inside
					worst_clip = "%s @%.2f" % [clip, f]
		print("%s (%s): %d klatek, maks. dryf nakrycia %.4f m, wierzchołki w twarzy %d %s" % [
				e.appearance.archetype, weapon, frames, worst_drift, worst_in, worst_clip])
		assert_ge(frames, 30, "liczba klatek")
		assert_lt(worst_drift, DRIFT_TOL, "%s: maska i nakrycie nie odjeżdżają od głowy" % weapon)
		assert_le(worst_in, 0, "%s: nic nie wchodzi w twarz (%s)" % [weapon, worst_clip])
	await _close(a)


## Śmierci, wstawanie (klipy śmierci / powalenia), ataki, celowanie z kuszy, unik — z anim_map i zestawu broni.
func _sample_clips(an: CharacterAnimator, weapon: StringName) -> Array:
	var ap := an.anim_player
	var wanted: Array = []
	var w: Dictionary = (an.anim_map.get("weapons", {}) as Dictionary).get(String(weapon), {})
	_strings(w, wanted)
	_strings((an.anim_map.get("reactions", {}) as Dictionary), wanted)
	var out: Array = []
	var quota := {"Death": 5, "death": 5, "Getup": 3, "getup": 3, "ttack": 6, "Aim": 3, "aim": 3, "Dodge": 2, "Hit": 2}
	var pool: Array = wanted.duplicate()
	for c in ap.get_animation_list():
		if String(c).contains("Getup") or String(c).begins_with("Hum_Death"):
			pool.append(String(c))
	var got := {}
	for c: String in pool:
		if not ap.has_animation(c) or c in out:
			continue
		for key: String in quota:
			if c.contains(key) and int(got.get(key, 0)) < int(quota[key]):
				got[key] = int(got.get(key, 0)) + 1
				out.append(c)
				break
	return out


func _strings(v: Variant, out: Array) -> void:
	if v is String:
		out.append(v)
	elif v is Array:
		for x in v:
			_strings(x, out)
	elif v is Dictionary:
		for x in (v as Dictionary).values():
			_strings(x, out)


func _collect(mi: MeshInstance3D) -> Array:
	var out: Array = []
	for s in mi.mesh.get_surface_count():
		var arrays := mi.mesh.surface_get_arrays(s)
		var pos: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var per := weights.size() / pos.size()
		for i in pos.size():
			var b: Array = []
			var w: Array = []
			for k in per:
				if weights[i * per + k] > 0.001:
					b.append(bones[i * per + k])
					w.append(weights[i * per + k])
			out.append({"p": pos[i], "part": int(floor(uv[i].x * 8.0)), "b": b, "w": w})
	return out


func _bone_matrices(skin: Skin, skel: Skeleton3D) -> Array:
	var out: Array = []
	for i in skin.get_bind_count():
		var bone := skel.find_bone(skin.get_bind_name(i))
		out.append(skel.get_bone_global_pose(bone) * skin.get_bind_pose(i) if bone >= 0 else skin.get_bind_pose(i))
	return out


func test_enemies_distinct_from_npc_mannequin() -> void:
	var npc := (load("res://assets/models/character_rig_clips.glb") as PackedScene).instantiate()
	var npc_mesh := (npc.find_children("Mannequin", "MeshInstance3D", true, false)[0] as MeshInstance3D).mesh
	var a := await _arena()
	var e := _spawn(a, &"sword_1h")
	await _frames(1)
	assert_ne(e.appearance.body.mesh, npc_mesh, "inna siatka niż NPC")
	var player := a["player"] as PlayerController
	assert_eq(player.body_animator.skeleton.find_children("EnemyBody", "MeshInstance3D", false, false).size(), 0,
			"gracz bez stroju wroga")
	# Średnia jasność tego, co widać: kolor wierzchołka (liniowy) × średnia tekstury warstwy × rozjaśnienie.
	var layers: Array = (JSON.parse_string(FileAccess.get_file_as_string(EnemyAppearance.LAYERS_PATH)) as Dictionary)["layers"]
	var arrays := e.appearance.body.mesh.surface_get_arrays(0)
	var colours: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var bright := 0.0
	for i in colours.size():
		var layer: Dictionary = layers[int(uv2[i].y + 0.5)]
		var m: Array = layer["mean_linear"]
		var albedo := Color(float(m[0]), float(m[1]), float(m[2])) * float(layer["boost"])
		bright += (colours[i] * albedo).linear_to_srgb().get_luminance()
	assert_gt(colours.size(), 0, "kolory wierzchołków")
	print("średnia jasność stroju %.3f" % (bright / colours.size()))
	assert_lt(bright / colours.size(), 0.45, "stonowana paleta, nie żółto-fioletowy manekin")
	assert_true(e.appearance.body.get_active_material(0) is ShaderMaterial, "materiał stroju")
	npc.free()
	await _close(a)


# --- bandyta: kusza ↔ miecz ---------------------------------------------------------------------

func _assert_stowed(e: EnemyCombatant, expected: StringName) -> void:
	for weapon: StringName in [&"crossbow", &"sword_1h"]:
		var n := e.appearance.stowed_node(weapon)
		assert_not_null(n, "rekwizyt " + String(weapon))
		assert_eq(n.visible, weapon == expected, "%s w ręku: odłożona %s widoczna = %s" % [e.weapon_id, weapon, weapon == expected])


## Trzyma gracza w zadanej odległości od przeciwnika (przed nim) przez zadany czas; zwraca klatki z atakiem
## w trakcie zmiany broni. Gracz jest leczony, żeby bełty i ciosy nie przerwały testu.
func _hold(e: EnemyCombatant, player: PlayerController, dist: float, seconds: float, until: Callable = Callable()) -> Dictionary:
	var wc := e.weapon_controller as MeleeWeaponController
	var out := {"attacks_in_switch": 0, "switch_frames": 0, "elapsed": 0.0, "done": false}
	var step := 1.0 / Engine.physics_ticks_per_second
	var fwd := Vector3(0.0, 0.0, 1.0)
	while float(out["elapsed"]) < seconds:
		var p := e.global_position + fwd * dist
		player.global_position = Vector3(p.x, 0.05, p.z)
		player.velocity = Vector3.ZERO
		player.current_hp = player.max_hp
		var shots := wc.shots_fired
		var attacks := e.attacks_started
		var was := e.switch_phase
		await tree.physics_frame
		out["elapsed"] = float(out["elapsed"]) + step
		if was != &"" and e.switch_phase != &"":
			out["switch_frames"] = int(out["switch_frames"]) + 1
			if wc.shots_fired != shots or e.attacks_started != attacks or wc.is_swinging():
				out["attacks_in_switch"] = int(out["attacks_in_switch"]) + 1
		if until.is_valid() and bool(until.call()):
			out["done"] = true
			break
	return out


## Bandyta w walce, twarzą do gracza (+Z).
func _engage(a: Dictionary, weapon: StringName) -> EnemyCombatant:
	var e := (a["director"] as EnemyDirector).spawn_at(Vector3(0.0, 0.05, -14.0), PI, weapon, 5, 3, 100000.0)
	e.patrol_points = PackedVector3Array()
	e.brain = EnemyCombatant.Brain.IDLE
	await _frames(2)
	e.take_hit(1.0, 77, false, Vector3(0.0, 0.0, -1.0), null, false)
	return e


func _damage_of(e: EnemyCombatant) -> float:
	return (e.weapon_controller as MeleeWeaponController).damage_cache.cached_base


func test_bandit_switches_between_crossbow_and_sword_with_hysteresis() -> void:
	var a := await _arena()
	var player := a["player"] as PlayerController
	var e := await _engage(a, &"crossbow")
	var wc := e.weapon_controller as MeleeWeaponController
	var bandit_mesh := e.appearance.body.mesh
	var xbow_damage := _damage_of(e)
	await _hold(e, player, 14.0, 1.5)
	assert_eq(e.weapon_id, &"crossbow", "z dystansu kusza")
	assert_true(wc.is_ranged_equipped())
	assert_false(wc.can_block(), "z kuszą bez bloku")
	_assert_stowed(e, &"sword_1h")

	var r := await _hold(e, player, 3.0, 5.0, func() -> bool: return e.weapon_id == &"sword_1h" and e.switch_phase == &"")
	assert_true(r["done"], "gracz blisko → miecz")
	assert_eq(wc.equipped_weapon_id, &"sword_1h", "broń w dłoni naprawdę się zmieniła")
	assert_gt(int(r["switch_frames"]), 20, "zmiana trwa (schowanie i dobycie)")
	assert_eq(int(r["attacks_in_switch"]), 0, "bez ataków w trakcie zmiany")
	assert_false(wc.is_ranged_equipped())
	assert_true(wc.can_block(), "z mieczem blok")
	assert_ne(_damage_of(e), xbow_damage, "obrażenia wg broni w ręku")
	assert_almost_eq(e.get_attack_range(), 1.9, 0.01, "zasięg miecza")
	assert_eq(e.appearance.body.mesh, bandit_mesh, "ten sam strój")
	_assert_stowed(e, &"crossbow")

	# Histereza: w paśmie 5–9 m zostaje przy mieczu.
	await _hold(e, player, 7.0, 4.0)
	assert_eq(e.weapon_id, &"sword_1h", "7 m: bez zmiany")

	r = await _hold(e, player, 14.0, 5.0, func() -> bool: return e.weapon_id == &"crossbow" and e.switch_phase == &"")
	assert_true(r["done"], "dystans → z powrotem kusza")
	assert_eq(int(r["attacks_in_switch"]), 0)
	assert_almost_eq(_damage_of(e), xbow_damage, 0.001, "obrażenia kuszy wróciły")
	assert_eq(e.weapon_switches, 2)

	# Minimalny czas w trybie: gracz od razu znów blisko, zmiana dopiero po min_mode_sec.
	var min_mode := float((EnemyCombatant.config()["weapon_switch"] as Dictionary)["min_mode_sec"])
	r = await _hold(e, player, 3.0, min_mode - 0.8)
	assert_eq(e.weapon_id, &"crossbow", "przed upływem %.1f s bez zmiany" % min_mode)
	assert_eq(e.switch_phase, &"")
	r = await _hold(e, player, 3.0, 4.0, func() -> bool: return e.weapon_id == &"sword_1h")
	assert_true(r["done"], "po minimalnym czasie zmiana")
	await _close(a)


func test_hit_interrupts_switch_and_respawn_resets_starting_mode() -> void:
	var a := await _arena()
	var player := a["player"] as PlayerController
	var e := await _engage(a, &"crossbow")
	await _hold(e, player, 14.0, 0.8)
	var r := await _hold(e, player, 3.0, 4.0, func() -> bool: return e.switch_phase == &"stow")
	assert_true(r["done"], "zaczął chować kuszę")
	e.take_hit(1.0, 99, false, Vector3(0.0, 0.0, -1.0), player, false)
	assert_eq(e.switch_phase, &"", "trafienie przerywa zmianę")
	assert_eq(e.weapon_id, &"crossbow", "przed dobyciem zostaje stara broń")
	r = await _hold(e, player, 3.0, 6.0, func() -> bool: return e.weapon_id == &"sword_1h" and e.switch_phase == &"")
	assert_true(r["done"], "ponawia po chwili")

	var d := a["director"] as EnemyDirector
	d._release(e)
	var again := _spawn(a, &"crossbow")
	await _frames(2)
	assert_eq(again, e)
	assert_eq(e.weapon_id, &"crossbow", "odrodzenie: tryb startowy")
	assert_eq((e.weapon_controller as MeleeWeaponController).equipped_weapon_id, &"crossbow")
	assert_eq(e.switch_phase, &"")
	assert_eq(e.weapon_switches, 0)
	await _close(a)


func test_switch_rules_bolts_reload_risk_and_other_weapons() -> void:
	var a := await _arena()
	var player := a["player"] as PlayerController
	var e := await _engage(a, &"crossbow")
	var wc := e.weapon_controller as MeleeWeaponController
	await _hold(e, player, 6.0, 0.6)
	e.weapon_switching = false
	await _hold(e, player, 6.0, 0.4)
	var limit := int((EnemyCombatant.config()["weapon_switch"] as Dictionary)["bolts_before_melee"])
	wc.refill_ranged()
	e.body_animator.cancel_action_clip(true)  # klip strzału z ostatniej chwili wstrzymuje zmianę broni
	e._mode_shots_base = wc.shots_fired
	e._mode_t = 10.0
	assert_eq(e._wanted_weapon(wc), &"", "6 m z naładowaną kuszą: strzela dalej")
	e._mode_shots_base = wc.shots_fired - limit
	assert_eq(e._wanted_weapon(wc), &"sword_1h", "po %d bełtach miecz" % limit)
	e._mode_shots_base = wc.shots_fired
	wc.bolt_loaded = false
	assert_eq(e._wanted_weapon(wc), &"sword_1h", "przeładowanie pod nosem gracza zbyt ryzykowne")
	# Nienaładowana kusza odłożona zostaje nienaładowana.
	e.weapon_switching = true
	var r := await _hold(e, player, 6.0, 4.0, func() -> bool: return e.weapon_id == &"sword_1h" and e.switch_phase == &"")
	assert_true(r["done"])
	assert_false(e._stowed_bolt_loaded, "stan cięciwy zapamiętany")

	var thug := _spawn(a, &"axe", 8.0)
	await _frames(2)
	assert_eq(thug.weapon_pair(), {}, "zbir nie zmienia broni")
	assert_eq(_spawn(a, &"dagger", 12.0).weapon_pair(), {}, "łotr nie zmienia broni")
	await _close(a)


func test_sword_spawn_draws_crossbow_at_range() -> void:
	var a := await _arena()
	var player := a["player"] as PlayerController
	var e := await _engage(a, &"sword_1h")
	var r := await _hold(e, player, 16.0, 4.0, func() -> bool: return e.weapon_id == &"crossbow" and e.switch_phase == &"")
	assert_true(r["done"], "bandyta z mieczem z dystansu sięga po kuszę")
	await _close(a)


## Sloty glb: skóry, tkaniny i twarz wg przydziału, UV w metrach o stałej gęstości, każdy slot ma warstwę.
func test_leather_fabric_face_slots_and_uvs() -> void:
	var expected := {
		&"bandit": ["Leather_Studded", "Leather_Woven", "Leather_Worn", "Leather_Patched", "Leather_Cracked",
				"Leather_Suede", "Leather_Quilted", "Fabric_WoolCloak", "Fabric_TunicLinen", "Fabric_Burlap",
				"Face_bandit", "Skin_bandit"],
		&"rogue": ["Leather_DarkOiled", "Leather_Woven", "Leather_Quilted", "Leather_Scarred", "Fabric_DarkCowl",
				"Fabric_FrayedWraps", "Face_rogue", "Skin_rogue"],
		&"thug": ["Leather_Studded", "Leather_Worn", "Leather_Scarred", "Leather_Cracked", "Leather_Woven",
				"Leather_Patched", "Leather_Quilted", "Fabric_QuiltedPadded", "Fabric_TatteredRags", "Face_thug", "Skin_thug", "Skin_stubble"],
	}
	for kind: StringName in KINDS:
		var found := {}
		var uv_area := 0.0
		var area := 0.0
		var face_uv_bad := 0
		var parts := EnemyAppearance.parts_of(kind)
		for part: String in parts:
			var mesh: Mesh = parts[part][0]
			for s in mesh.get_surface_count():
				var slot := mesh.surface_get_material(s).resource_name
				EnemyAppearance.layer_of(slot)
				found[slot.trim_prefix("M_")] = true
				var arrays := mesh.surface_get_arrays(s)
				var pos: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
				var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
				if slot.begins_with("M_Face"):
					for q in uv:
						face_uv_bad += int(q.x < 0.0 or q.x > 1.0 or q.y < 0.0 or q.y > 1.0)
				if not (slot.begins_with("M_Leather_") or slot.begins_with("M_Fabric_")):
					continue
				for t in range(0, index.size(), 3):
					var i0 := index[t]
					var i1 := index[t + 1]
					var i2 := index[t + 2]
					area += (pos[i1] - pos[i0]).cross(pos[i2] - pos[i0]).length()
					uv_area += absf((uv[i1] - uv[i0]).cross(uv[i2] - uv[i0]))
		for slot: String in expected[kind]:
			assert_true(found.has(slot), "%s: slot %s" % [kind, slot])
		assert_eq(face_uv_bad, 0, "%s: UV twarzy w obrazku" % kind)
		var density := uv_area / maxf(area, 1e-6)
		print("%s: gęstość UV skór i tkanin %.2f (1 = metry)" % [kind, density])
		assert_true(density > 0.6 and density < 1.5, "stała gęstość texeli (%.2f)" % density)
	var material := load(EnemyAppearance.OUTFIT_MATERIAL) as ShaderMaterial
	for key in ["albedo_tex", "normal_tex", "roughness_tex"]:
		var tex := material.get_shader_parameter(key) as TextureLayered
		assert_not_null(tex, key)
		if tex != null:
			assert_eq(tex.get_layers(), 36, key + ": warstwy")


## Każdy wierzchołek wszystkich wariantów trafia w istniejącą warstwę, a skóra (szyja, ręce, dłonie, czaszka,
## twarz) ma warstwę skóry o tonie ciała, nie białą zaślepkę.
func test_no_missing_layer_and_skin_is_not_white() -> void:
	var layers: Array = (JSON.parse_string(FileAccess.get_file_as_string(EnemyAppearance.LAYERS_PATH)) as Dictionary)["layers"]
	for kind: StringName in KINDS:
		for v in EnemyAppearance.variant_count(kind):
			var mesh: ArrayMesh = EnemyAppearance.composed(kind, v)[0]
			var arrays := mesh.surface_get_arrays(0)
			var colours: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
			var uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
			var missing := 0
			var white := 0
			var skin := 0
			var bright := 0.0
			for i in colours.size():
				var index := int(uv2[i].y + 0.5)
				if index < 0 or index >= layers.size():
					missing += 1
					continue
				var layer: Dictionary = layers[index]
				var m: Array = layer["mean_linear"]
				var albedo := (colours[i] * (Color(float(m[0]), float(m[1]), float(m[2])) * float(layer["boost"]))).linear_to_srgb()
				var lum := albedo.get_luminance()
				var name := String(layer["name"])
				if name.begins_with("M_Skin") or name.begins_with("M_Face"):
					skin += 1
					bright = maxf(bright, lum) if name.begins_with("M_Skin") else bright
				elif name == "M_EnemyCloth":
					white += int(lum > 0.68)  # na białej warstwie tylko ciemne drobiazgi (włosy, drewno, nici)
			assert_eq(missing, 0, "%s/%d: warstwa istnieje" % [kind, v])
			assert_gt(skin, 200, "%s/%d: skóra na warstwach skóry" % [kind, v])
			assert_lt(bright, 0.70, "%s/%d: skóra nie jest prawie biała (%.2f)" % [kind, v, bright])
			assert_eq(white, 0, "%s/%d: nic jasnego na warstwie bez tekstury" % [kind, v])

