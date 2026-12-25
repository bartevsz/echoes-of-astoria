extends GutTest

## Kusza w FPP (23.12): zbieżność toru bełtu z celownikiem, podnoszenie broni przy celowaniu, broń w całości
## przed płaszczyzną near i nie zasłaniająca ekranu, trafienie w punkt pod celownikiem, brak przenikania
## przez świat (materiały ze ściśniętą głębią).

const ViewModel := preload("res://scripts/combat/viewmodel.gd")
const SIZES: Array[Vector2i] = [Vector2i(1152, 648), Vector2i(1920, 1080)]


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame
	await tree.process_frame
	await tree.process_frame


func _arena(size: Vector2i = Vector2i(1152, 648)) -> Dictionary:
	var vp := SubViewport.new()
	vp.size = size
	vp.own_world_3d = true
	tree.root.add_child(vp)
	var root := Node3D.new()
	vp.add_child(root)
	_box(root, Vector3(0.0, -0.5, 0.0), Vector3(160.0, 1.0, 160.0))
	var p := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	root.add_child(p)
	p.god_mode = true
	await tree.process_frame
	p.global_position = Vector3(0.0, 0.05, 0.0)
	p.fpp_camera.camera.make_current()
	var wc := p.weapon_controller as MeleeWeaponController
	wc.select_weapon_slot(4)
	await _frames(50)
	return {"vp": vp, "root": root, "player": p, "wc": wc, "size": size}


func _box(parent: Node, pos: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)
	parent.add_child(body)
	body.position = pos
	return body


func _cleanup(a: Dictionary) -> void:
	Input.action_release("attack_heavy")
	(a["vp"] as Node).queue_free()
	await tree.process_frame


func _model(wc: MeleeWeaponController) -> Node3D:
	return (wc.get("_right_weapon_node") as Node3D).get_child(0) as Node3D


## Punkt modelu w układzie kamery (z BoneAttachment po modyfikatorach).
func _cam_point(a: Dictionary, node_name: String, extra: Vector3 = Vector3.ZERO) -> Vector3:
	var model := _model(a["wc"])
	var n := model.find_child(node_name, true, false) as Node3D
	var cam: Camera3D = (a["player"] as PlayerController).fpp_camera.camera
	return cam.global_transform.affine_inverse() * (model.global_transform * (n.position + extra))


func _tip(a: Dictionary) -> Vector3:
	return _cam_point(a, "Muzzle", Vector3(0.0, 0.0415, 0.0))


## Rzut punktu kamery na ekran, względem środka, w pikselach (+Y w dół).
func _px(a: Dictionary, v: Vector3) -> Vector2:
	var cam: Camera3D = (a["player"] as PlayerController).fpp_camera.camera
	return cam.unproject_position(cam.global_transform * v) - Vector2(a["size"] as Vector2i) * 0.5


## Ułamek ekranu zasłonięty przez kuszę (siatka 96×54) i najmniejsza głębokość jej wierzchołków.
func _coverage(a: Dictionary) -> Vector2:
	var cam: Camera3D = (a["player"] as PlayerController).fpp_camera.camera
	var size := Vector2(a["size"] as Vector2i)
	var grid := Vector2i(96, 54)
	var cells := {}
	var min_depth := INF
	for n in _model(a["wc"]).find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if not mi.visible or mi.mesh == null:
			continue
		var xf := cam.global_transform.affine_inverse() * mi.global_transform
		var faces := mi.mesh.get_faces()
		for i in range(0, faces.size(), 3):
			var tri: Array[Vector2] = []
			for k in 3:
				var v := xf * faces[i + k]
				min_depth = minf(min_depth, -v.z)
				if -v.z > cam.near:
					tri.append(cam.unproject_position(cam.global_transform * v) / size * Vector2(grid))
			if tri.size() < 3:
				continue
			var lo := tri[0].min(tri[1]).min(tri[2])
			var hi := tri[0].max(tri[1]).max(tri[2])
			for y in range(clampi(int(lo.y), 0, grid.y), clampi(int(hi.y) + 1, 0, grid.y)):
				for x in range(clampi(int(lo.x), 0, grid.x), clampi(int(hi.x) + 1, 0, grid.x)):
					if Geometry2D.point_is_inside_triangle(Vector2(x + 0.5, y + 0.5), tri[0], tri[1], tri[2]):
						cells[y * grid.x + x] = true
	return Vector2(float(cells.size()) / float(grid.x * grid.y), min_depth)


func _check_view(a: Dictionary, label: String, max_cover: float) -> void:
	var c := _coverage(a)
	var p := a["player"] as PlayerController
	var cam := p.fpp_camera.camera
	assert_gt(c.x, 0.005, "%s: kusza widoczna" % label)
	assert_lt(c.x, max_cover, "%s: pokrycie ekranu %.3f" % [label, c.x])
	assert_gt(c.y, cam.near, "%s: cała kusza przed near (najbliżej %.3f m)" % [label, c.y])
	var skel := p.body_animator.skeleton
	for bone: String in ["RightHand", "LeftHand"]:
		var socket := p.body_animator.get_right_hand_socket() if bone == "RightHand" else p.body_animator.get_left_hand_socket()
		assert_gt(socket.global_position.distance_to(cam.global_position), 0.2, "%s: dłoń %s nie przy obiektywie" % [label, bone])
	assert_not_null(skel)


func test_ads_rail_converges_on_crosshair() -> void:
	for size in SIZES:
		var a := await _arena(size)
		var k := float(size.y) / 648.0
		var hip_tip := _px(a, _tip(a))
		var hip_nock := _px(a, _cam_point(a, "BoltNock"))
		Input.action_press("attack_heavy")
		await _frames(50)
		var tip := _px(a, _tip(a))
		var muzzle := _px(a, _cam_point(a, "Muzzle"))
		var nock := _px(a, _cam_point(a, "BoltNock"))
		print("     %s hip tip %s nock %s | ads tip %s muzzle %s nock %s" % [size, hip_tip, hip_nock, tip, muzzle, nock])
		assert_lt(tip.length(), 8.0 * k, "%s: grot przy celowniku %s" % [size, tip])
		assert_lt(absf(muzzle.x), 3.0 * k, "%s: rowek w osi (wylot)" % size)
		assert_lt(absf(nock.x), 3.0 * k, "%s: rowek w osi (osada)" % size)
		assert_lt(absf(muzzle.y), 14.0 * k, "%s: wylot przy środku" % size)
		assert_gt(nock.y, muzzle.y, "%s: rowek biegnie od dołu w górę do celownika" % size)
		assert_lt(nock.y, 70.0 * k, "%s: rowek tuż pod środkiem" % size)
		# Celowanie podnosi kuszę do środka, nie opuszcza.
		assert_lt(tip.length(), hip_tip.length() - 40.0 * k, "%s: grot bliżej środka niż z biodra" % size)
		assert_lt(nock.y, hip_nock.y - 40.0 * k, "%s: celowanie podnosi kuszę" % size)
		await _cleanup(a)


func test_weapon_in_front_and_not_filling_screen() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := a["wc"] as MeleeWeaponController
	_check_view(a, "biodro", 0.12)
	# Z biodra cały łuk w kadrze.
	for x: float in [-0.337, 0.337]:
		var end := _cam_point(a, "Muzzle", Vector3(x, -0.03, 0.0))
		var s := _px(a, end)
		assert_true(absf(s.x) < 570.0 and absf(s.y) < 318.0, "koniec łuczyska w kadrze %s" % s)
	for pitch: float in [-1.4, -0.7, 1.4]:
		p.fpp_camera.pitch = pitch
		p.fpp_camera.rotation.x = pitch
		await _frames(30)
		_check_view(a, "pochylenie %.1f" % pitch, 0.12)
	p.fpp_camera.pitch = 0.0
	p.fpp_camera.rotation.x = 0.0
	Input.action_press("attack_heavy")
	await _frames(40)
	_check_view(a, "celowanie", 0.2)
	Input.action_release("attack_heavy")
	await _frames(30)
	assert_true(wc.fire_ranged(), "strzał")
	await _frames(2)
	_check_view(a, "strzał", 0.14)
	var samples := 0
	for i in 40:
		await _frames(5)
		if wc.reloading:
			_check_view(a, "przeładowanie %.2f" % wc.reload_elapsed, 0.14)
			samples += 1
	assert_gt(float(samples), 10.0, "próbki z przeładowania")
	await _cleanup(a)


func test_bolt_hits_crosshair_point() -> void:
	for dist: float in [6.0, 20.0, 45.0]:
		for aim: bool in [true, false]:
			if not aim and dist > 6.0:
				continue
			var a := await _arena()
			var p := a["player"] as PlayerController
			var wc := a["wc"] as MeleeWeaponController
			_box(a["root"], Vector3(0.0, 3.0, -dist - 0.25), Vector3(12.0, 10.0, 0.5))
			if aim:
				Input.action_press("attack_heavy")
			await _frames(40)
			var target := p.get_aim_point(140.0)
			assert_true(wc.fire_ranged(), "strzał %.0f m" % dist)
			var sys: BoltProjectiles = BoltProjectiles.get_or_create(wc)
			for _i in 90:
				await tree.physics_frame
				if sys.world_hits > 0:
					break
			assert_eq(sys.world_hits, 1, "bełt w ścianie")
			var spread := 0.2 if aim else 1.6
			var tol := dist * tan(deg_to_rad(spread)) + 0.05
			var miss := sys.last_stuck_position.distance_to(target)
			print("     %.0f m %s: chybienie %.3f m (granica %.3f)" % [dist, "celowanie" if aim else "biodro", miss, tol])
			assert_lt(miss, tol, "bełt w punkcie celownika (%.0f m)" % dist)
			await _cleanup(a)


func test_viewmodel_clipping_protection() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := a["wc"] as MeleeWeaponController
	assert_true(ViewModel.is_protected(wc.get("_right_weapon_node")), "kusza nie przenika świata")
	assert_true(ViewModel.is_protected(p.body_animator.rig_instance), "ręce nie przenikają świata")
	for slot in 4:
		wc.select_weapon_slot(slot)
		await _frames(40)
		assert_true(ViewModel.is_protected(wc.get("_right_weapon_node")), "slot %d chroniony" % slot)
	var e := (load("res://scenes/enemies/enemy_combatant.tscn") as PackedScene).instantiate() as EnemyCombatant
	(a["root"] as Node).add_child(e)
	e.reset_for_spawn(Vector3(0.0, 0.05, -20.0), 0.0, WeaponDatabase.CROSSBOW, 1, 4242)
	await _frames(3)
	var ewc := e.weapon_controller as MeleeWeaponController
	assert_false(ViewModel.is_protected(ewc.get("_right_weapon_node")), "broń przeciwnika bez zmian")
	assert_null(e.body_animator.skeleton.get_node_or_null("CrossbowFpp"), "przeciwnik bez pozy FPP")
	await _cleanup(a)
