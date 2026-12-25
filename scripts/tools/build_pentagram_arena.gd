extends SceneTree

## Headless: OVERWRITE=1 godot --headless --path . -s scripts/tools/build_pentagram_arena.gd
## Jednorazowe zbudowanie scenes/world/pentagram_arena.tscn: korzen PentagramArena (skrypt), srodowisko nocne (shader nieba
## sky_world), ksiezyc, gracz, BasicHUD, rezyser wrogow (bez losowych spawnow) oraz wezel `Geometria` wygenerowany przez
## PentagramBuilder (drogi, hub, sciany, sale, rekwizyty, swiatla, tablice). Bez OVERWRITE=1 nie nadpisuje istniejacej sceny —
## po pracy w edytorze uzywaj przycisku „generuj_geometrie” na wezle PentagramArena (czysci tylko `Geometria`).

const OUT_DIR := "res://scenes/world/pentagram"
const SCENE_PATH := "res://scenes/world/pentagram_arena.tscn"


func _initialize() -> void:
	if ResourceLoader.exists(SCENE_PATH) and OS.get_environment("OVERWRITE") != "1":
		push_error("Scena %s juz istnieje — ustaw OVERWRITE=1, aby ja zbudowac od nowa." % SCENE_PATH)
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var arena := PentagramArena.new()
	arena.name = "PentagramArena"
	get_root().add_child(arena)

	var env_node := WorldEnvironment.new()
	env_node.name = "Environment"
	env_node.environment = _environment()
	arena.add_child(env_node)

	var moon := DirectionalLight3D.new()
	moon.name = "Moon"
	moon.rotation_degrees = Vector3(-52.0, 28.0, 0.0)
	moon.light_color = Color(0.62, 0.72, 1.0)
	moon.light_energy = 0.55
	moon.shadow_enabled = true
	moon.directional_shadow_max_distance = 140.0
	moon.light_angular_distance = 1.5
	arena.add_child(moon)

	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as Node3D
	player.name = "Player"
	player.position = Vector3(0.0, 0.1, 0.0)
	arena.add_child(player)

	var hud := (load("res://scenes/ui/basic_hud.tscn") as PackedScene).instantiate()
	hud.name = "BasicHUD"
	arena.add_child(hud)

	var director := EnemyDirector.new()
	director.name = "Enemies"
	arena.add_child(director)

	var monsters := Node3D.new()
	monsters.name = "Monsters"
	arena.add_child(monsters)

	var extras := Node3D.new()
	extras.name = "Dodatki"
	arena.add_child(extras)

	var stats := arena.generate_geometry(arena)
	print("Geometria: ", stats)

	_own_top(arena, arena)
	var packed := PackedScene.new()
	var err := packed.pack(arena)
	if err != OK:
		push_error("pack: %d" % err)
		quit(1)
		return
	err = ResourceSaver.save(packed, SCENE_PATH)
	print("zapis ", SCENE_PATH, " -> ", err)
	arena.free()
	quit(0 if err == OK else 1)


func _own_top(top: Node, owner_node: Node) -> void:
	for c in top.get_children():
		if c.owner == null:
			c.owner = owner_node


func _environment() -> Environment:
	var path := OUT_DIR + "/pentagram_environment.tres"
	if ResourceLoader.exists(path):
		return load(path) as Environment
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = load("res://shaders/sky_world.gdshader") as Shader
	sky_mat.set_shader_parameter("sky_top_color", Color(0.015, 0.025, 0.07))
	sky_mat.set_shader_parameter("sky_horizon_color", Color(0.07, 0.09, 0.16))
	sky_mat.set_shader_parameter("ground_color", Color(0.02, 0.02, 0.03))
	sky_mat.set_shader_parameter("cloud_dark_color", Color(0.03, 0.04, 0.08))
	sky_mat.set_shader_parameter("cloud_light_color", Color(0.20, 0.24, 0.36))
	sky_mat.set_shader_parameter("star_intensity", 1.1)
	sky_mat.set_shader_parameter("star_density", 0.08)
	ResourceSaver.save(sky_mat, OUT_DIR + "/sky_night_material.tres")
	var sky := Sky.new()
	sky.sky_material = load(OUT_DIR + "/sky_night_material.tres") as Material
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	var e := Environment.new()
	e.background_mode = Environment.BG_SKY
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.30, 0.34, 0.50)
	e.ambient_light_energy = 1.3
	e.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	e.tonemap_mode = Environment.TONE_MAPPER_ACES
	e.tonemap_exposure = 1.2
	e.tonemap_white = 6.0
	e.ssao_enabled = true
	e.ssao_radius = 2.5
	e.ssao_intensity = 0.9
	e.glow_enabled = true
	e.glow_intensity = 0.4
	e.glow_bloom = 0.05
	e.glow_hdr_threshold = 1.3
	e.fog_enabled = true
	e.fog_light_color = Color(0.16, 0.19, 0.27)
	e.fog_density = 0.004
	e.fog_sky_affect = 0.2
	e.adjustment_enabled = true
	e.adjustment_contrast = 1.06
	e.adjustment_saturation = 0.95
	ResourceSaver.save(e, path)
	return load(path) as Environment
