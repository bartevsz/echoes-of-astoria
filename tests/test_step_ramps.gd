extends GutTest

## Rampy przy progach (scripts/world/step_ramps.gd): kapsuła gracza przechodzi każdy próg w obie strony chodem i biegiem,
## środkiem i przy bokach, a bez rampy próg ją zatrzymuje (inaczej wpis jest zbędny).

const SPEEDS: Array[float] = [3.2, 5.2]
var _body: CharacterBody3D = null


func _drive(from: Vector3, to: Vector3, speed: float) -> bool:
	_body.global_position = from + Vector3.UP * 0.35
	_body.velocity = Vector3.ZERO
	for _i in 25:
		_body.velocity.y -= 14.5 / 60.0
		_body.move_and_slide()
	for _i in int((to - from).length() / speed * 60.0 * 1.8) + 10:
		var d := (to - _body.global_position) * Vector3(1.0, 0.0, 1.0)
		if d.length() < 0.12:
			return true
		var vy := -0.1 if _body.is_on_floor() else _body.velocity.y - 14.5 / 60.0
		_body.velocity = d.normalized() * speed + Vector3.UP * vy
		_body.move_and_slide()
	return false


func _occupied(w: Node3D, host: Node3D, from: Vector3, to: Vector3) -> bool:
	var q := PhysicsShapeQueryParameters3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.4
	cap.height = 1.4
	q.shape = cap
	q.collision_mask = 1
	for k in 9:
		q.transform = Transform3D(Basis.IDENTITY, from.lerp(to, k / 8.0) + Vector3.UP * (maxf(to.y - from.lerp(to, k / 8.0).y, 0.0) + 1.1))
		for hit in w.get_world_3d().direct_space_state.intersect_shape(q, 6):
			var c := hit["collider"] as Node
			if not host.is_ancestor_of(c) and not w.get_node("Terrain").is_ancestor_of(c):
				return true
	return false


func test_capsule_crosses_every_threshold() -> void:
	var w := (load("res://scenes/world/world_map.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(w)
	for _i in 8:
		await tree.physics_frame
	_body = CharacterBody3D.new()
	_body.collision_layer = 0
	_body.collision_mask = 1
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.36
	cap.height = 1.76
	cs.shape = cap
	cs.position.y = 0.88
	_body.add_child(cs)
	w.add_child(_body)
	await tree.physics_frame
	var ramps := StepRamps.load_ramps()
	assert_gt(ramps.size(), 3, "dane ramp")
	for r: Dictionary in ramps:
		var host := w.get_node_or_null(NodePath(String(r["wezel"]))) as Node3D
		assert_true(host != null, "%s: jest węzeł %s" % [r["nazwa"], r["wezel"]])
		if host == null:
			continue
		var body := host.get_node_or_null("RampaProg_%s" % r["nazwa"]) as StaticBody3D
		assert_true(body != null, "%s: rampa stoi" % r["nazwa"])
		if body == null:
			continue
		assert_lt(rad_to_deg(atan2(float(r["height"]), float(r["run"]))), 30.0, "%s: łagodna" % r["nazwa"])
		var at := host.global_transform.orthonormalized()
		var up := (at.basis * Vector3(r["up"][0], 0.0, r["up"][1])).normalized()
		var side := Vector3(-up.z, 0.0, up.x)
		var e := at * Vector3(r["edge"][0], r["edge"][1], r["edge"][2])
		var low := e - up * (float(r["run"]) + StepRamps.CREST + 0.3)
		# W dół do końca pochylni: tuż za stopą klasztor_5 stoi kapliczka.
		var down := e - up * (float(r["run"]) * 0.7 + StepRamps.CREST)
		var high := e + up * 0.5
		var free := 0
		for f: float in [-0.25, 0.0, 0.25]:
			var o := side * f * maxf(0.0, float(r["width"]) - 0.9)
			# Przedmiot postawiony w przejściu (np. kapliczka) to nie wada rampy: ten tor pomijamy, choć jeden musi zostać.
			if _occupied(w, host, low + o, high + o):
				continue
			free += 1
			for v in SPEEDS:
				assert_true(_drive(low + o, high + o, v), "%s: w górę %.1f m/s, bok %.2f" % [r["nazwa"], v, f])
				assert_true(_drive(high + o, down + o, v), "%s: w dół %.1f m/s, bok %.2f" % [r["nazwa"], v, f])
		assert_gt(free, 0, "%s: choć jeden tor wolny" % r["nazwa"])
		body.collision_layer = 0
		await tree.physics_frame
		assert_false(_drive(low, high, SPEEDS[0]), "%s: bez rampy próg zatrzymuje" % r["nazwa"])
	w.queue_free()
	await tree.process_frame
