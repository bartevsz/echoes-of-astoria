extends SceneTree
# OUT=<katalog> MODE=stills|run|perf FUR=high|off SP=black_wolf
var w: Node
var cam: Camera3D
var out := ""

func ground(x: float, z: float) -> float:
	return w.enemies.ground_height(x, z)

func wolf(sp: String, pos: Vector3, yaw: float) -> WildlifeActor:
	var a := WildlifeActor.new()
	w.add_child(a)
	a.setup_species(StringName(sp), 3)
	a.global_position = Vector3(pos.x, ground(pos.x, pos.z), pos.z)
	a.rotation.y = yaw
	a.set_physics_process(false)
	return a

func look(from: Vector3, at: Vector3) -> void:
	from.y = ground(from.x, from.z) + 1.56
	cam.global_position = from
	cam.look_at(at)
	w.player.global_position = from - Vector3(0, 1.56, 0)

func shot(n: String) -> void:
	for i in 24: await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out + "/" + n + ".png")

func _initialize() -> void:
	out = OS.get_environment("OUT")
	var mode := OS.get_environment("MODE")
	var fur := OS.get_environment("FUR")
	if not fur.is_empty(): FurCoat.quality_override = fur
	var sp := OS.get_environment("SP"); if sp.is_empty(): sp = "black_wolf"
	w = (load("res://scenes/world/world_map.tscn") as PackedScene).instantiate()
	root.add_child(w)
	for i in 30: await process_frame
	w.player.god_mode = true; w.enemies.set_enemies_enabled(false); w.get_node("BasicHUD").visible = false; w.player.visible = false; w.player.set_physics_process(false)
	for n in w.find_children("*", "Node", true, false):
		if n is WildlifeDirector:
			n.process_mode = Node.PROCESS_MODE_DISABLED
			(n as Node).set("visible", false)
	for n in root.find_children("*", "Label", true, false): n.visible = false
	cam = Camera3D.new(); cam.far = 1500; cam.fov = 78; w.add_child(cam); cam.current = true
	var sun: DirectionalLight3D = null
	for l in root.find_children("*", "DirectionalLight3D", true, false):
		if sun == null or (l as DirectionalLight3D).light_energy > sun.light_energy: sun = l
	var sd := sun.global_transform.basis.z; sd.y = 0; sd = sd.normalized()
	var px := OS.get_environment("AT")
	var c: Vector3 = w.player.global_position
	if not px.is_empty():
		var f := px.split_floats(","); c = Vector3(f[0], 0, f[1])
	if mode == "perf": c = flat_spot(c, 7.0)
	c.y = ground(c.x, c.z)
	print("srodek ", c, " slonce ", sd)
	var side := Vector3(-sd.z, 0, sd.x)
	var a := wolf(sp, c, atan2(-side.x, -side.z) + 0.35)
	var mid := c + Vector3(0, 0.6, 0)
	if mode == "stills":
		for d: float in [2.0, 5.0, 12.0]:
			look(c + sd * d, mid)
			await shot("slonce_%dm" % int(d))
			look(c - sd * d, mid)
			await shot("podswiatlo_%dm" % int(d))
		look(c + sd * 1.2 + side * 0.5, mid + Vector3(0, 0.15, 0))
		await shot("bliz")
	elif mode == "lod":
		root.scaling_3d_scale = 1.0
		for d: float in [7.8, 9.2, 9.8, 20.0, 22.5, 24.0, 26.0]:
			var from := c - sd * d
			from.y = maxf(ground(from.x, from.z), c.y) + 1.56 + d * 0.16
			cam.global_position = from; cam.look_at(mid); w.player.global_position = from - Vector3(0, 1.56, 0)
			for i in 40: await process_frame
			await RenderingServer.frame_post_draw
			var full := root.get_texture().get_image()
			var half := int(1000.0 / d)
			var img := full.get_region(Rect2i(full.get_width() / 2 - half, full.get_height() / 2 - half * 3 / 4, half * 2, half * 3 / 2))
			img.resize(520, 390, Image.INTERPOLATE_NEAREST)
			img.save_png(out + "/lod_%04.1f.png" % d)
			print("lod ", d, " tier ", a.fur.tier, " state ", a.fur.shell.get_instance_shader_parameter("fur_state"))
		var t0 := Time.get_ticks_usec()
		FurMesh.clear_cache()
		var mi := a.find_children("*", "Skeleton3D", true, false)[0].find_children("*", "MeshInstance3D", false, false)[0] as MeshInstance3D
		FurMesh.build(mi, mi.get_parent() as Skeleton3D, FurCoat.data()["species"]["black_wolf"])
		print("budowa siatki futra ms ", (Time.get_ticks_usec() - t0) / 1000.0, " ", mi.name)
	elif mode == "run":
		# bieg w bok przed graczem, ostry zwrot, zatrzymanie; klatki co 1/30 s
		look(c + sd * 3.6, mid)
		var dir := side
		var p := c - side * 6.0
		var yaw := atan2(-dir.x, -dir.z)
		Engine.max_fps = 30
		a.call("_play_anim", &"Run")
		a.set_process(false)
		if a.fur != null: a.fur.set_process(false)
		var run_yaw := yaw
		var frame := 0
		var speed := 4.8
		for i in 120:
			var dt := 1.0 / 30.0
			if i > 45 and i <= 60: run_yaw += PI / 15.0
			if i == 80: speed = 0.0; a.call("_play_anim", &"Idle")
			p += Vector3(-sin(run_yaw), 0, -cos(run_yaw)) * speed * dt
			a.global_position = Vector3(p.x, ground(p.x, p.z), p.z)
			a.rotation.y = run_yaw
			cam.look_at(a.global_position + Vector3(0, 0.55, 0))
			a._process(dt)
			if a.fur != null:
				a.fur.set_tier(1); a.fur.simulate(dt); a.fur.apply(cam.global_position.distance_to(a.global_position))
			await process_frame
			await RenderingServer.frame_post_draw
			var img := root.get_texture().get_image()
			img.save_png(out + "/f%03d.png" % frame); frame += 1
			if i % 20 == 0 and a.fur != null: print("f ", i, " ", a.global_position.y, " tier=", a.fur.tier, " wet=", a.fur.wet, " br=", a.fur.bristle, " st=", a.fur.shell.get_instance_shader_parameter("fur_state"), " sway=", a.fur.sway, " d=", cam.global_position.distance_to(a.global_position))
			if i % 20 == 0: print("f", i, " y=", a.global_position.y, " tier=", a.fur.tier, " wet=", a.fur.wet, " br=", a.fur.bristle, " st=", a.fur.shell.get_instance_shader_parameter("fur_state"), " sway=", a.fur.sway, " d=", cam.global_position.distance_to(a.global_position))
	quit()

# szuka płaskiego, suchego miejsca na bieg (promień r)
func flat_spot(around: Vector3, r: float) -> Vector3:
	var best := around
	var best_score := INF
	for ix in range(-12, 13):
		for iz in range(-12, 13):
			var p := around + Vector3(ix * 5.0, 0, iz * 5.0)
			var lo := INF
			var hi := -INF
			for k in 17:
				var q := p + (Vector3.ZERO if k == 16 else Vector3(cos(k * PI / 8.0), 0, sin(k * PI / 8.0)) * r)
				var h := ground(q.x, q.z)
				lo = minf(lo, h); hi = maxf(hi, h)
			var q := PhysicsShapeQueryParameters3D.new()
			var bx := BoxShape3D.new(); bx.size = Vector3(r * 2.4, 4.0, r * 2.4); q.shape = bx
			q.transform = Transform3D(Basis.IDENTITY, Vector3(p.x, hi + 3.0, p.z))
			var hits := cam.get_world_3d().direct_space_state.intersect_shape(q, 4).size()
			var score := (hi - lo) + Vector2(ix, iz).length() * 0.02 + (100.0 if lo < 0.8 else 0.0) + hits * 50.0
			if score < best_score:
				best_score = score; best = p
	best.y = ground(best.x, best.z)
	print("plasko ", best, " ", best_score)
	return best
