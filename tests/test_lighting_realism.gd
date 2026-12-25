extends GutTest

## Oświetlenie (AgX, GI, cienie, sondy) i LOD: scripts/world/lighting_rig.gd, scripts/world/lod_policy.gd.

const LightingRig := preload("res://scripts/world/lighting_rig.gd")
const LodPolicy := preload("res://scripts/world/lod_policy.gd")


func _env(path: String) -> Environment:
	return load(path) as Environment


func test_environments_use_agx_and_grade() -> void:
	for path: String in ["res://data/world/world_map_environment.tres", "res://scenes/world/pentagram/pentagram_environment.tres", "res://environment/world_environment.tres"]:
		var env := _env(path)
		# world_environment.tres zostaje przy ACES (wymaga tego test_shaders_materials).
		assert_true(env.tonemap_mode in [Environment.TONE_MAPPER_AGX, Environment.TONE_MAPPER_ACES], path + ": AgX albo ACES")
		assert_true(env.ssao_enabled and env.glow_enabled and env.fog_enabled, path + ": SSAO, poświata, mgła")
		assert_true(env.adjustment_enabled and env.adjustment_color_correction is Texture3D, path + ": LUT 3D")
		# Niebo i światło nie przepalone: ekspozycja i próg poświaty w rozsądnym zakresie (headless nie mierzy luminancji).
		assert_true(env.tonemap_exposure >= 0.8 and env.tonemap_exposure <= 1.5, path + ": ekspozycja")
		assert_true(env.background_energy_multiplier <= 1.0, path + ": niebo bez wzmocnienia")
		assert_ge(env.glow_hdr_threshold, 1.0, path + ": poświata tylko z jasnych źródeł")
	var world := _env("res://data/world/world_map_environment.tres")
	assert_true(world.sdfgi_enabled and world.ssil_enabled and world.volumetric_fog_enabled, "GI i mgła objętościowa")


func test_auto_exposure_range_is_bounded() -> void:
	var attr := load(LightingRig.CAMERA_ATTRIBUTES) as CameraAttributesPractical
	assert_true(attr.auto_exposure_enabled)
	assert_le(attr.auto_exposure_max_sensitivity / attr.auto_exposure_min_sensitivity, 2.5, "wnętrza nie przepalają się")


func test_world_gets_lighting_and_lod_without_hiding_landmarks() -> void:
	var world := (load("res://scenes/world/world_map.tscn") as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(world)
	for i in 4:
		await tree.process_frame
	var sun := world.get_node("Sun") as DirectionalLight3D
	assert_le(sun.light_angular_distance, 2.0, "ostrzejsze (i tańsze) cienie słońca")
	assert_almost_eq(sun.directional_shadow_max_distance, LightingRig.SUN_SHADOW_MAX, 0.1)
	assert_not_null((world.get_node("WorldEnvironment") as WorldEnvironment).camera_attributes, "auto ekspozycja")
	assert_not_null(world.get_node_or_null("SondaNawa"), "sonda odbić w nawie")
	assert_not_null(world.get_node_or_null("MglaWoda_0"), "mgła nad wodą")
	for rule: Array in LodPolicy.RULES:
		var parent := world.get_node_or_null(String(rule[0]))
		assert_not_null(parent, "węzeł reguły: %s" % rule[0])
		var found := 0
		for child: Node in parent.get_children():
			if not String(child.name).match(String(rule[1])):
				continue
			var list: Array[Node] = child.find_children("*", "GeometryInstance3D", true, false)
			if child is GeometryInstance3D:
				list.append(child)
			for g: GeometryInstance3D in list:
				found += 1
				if not is_equal_approx(g.visibility_range_end, float(rule[2])):
					assert_true(false, "zasięg %s" % child.name)
					break
		assert_gt(float(found), 0.0, "reguła %s %s coś obejmuje" % [rule[0], rule[1]])
	var landmarks: Array[Node] = [world.get_node("KlasztorAlaSol/Monastery"), world.get_node("Most"),
		world.get_node("Gospodarstwo/Budynki/Wiatrak"), world.get_node("Gospodarstwo/Budynki/Zagroda/Chalupa"), world.get_node("Skaly")]
	for node in landmarks:
		var meshes: Array[Node] = node.find_children("*", "GeometryInstance3D", true, false)
		assert_gt(float(meshes.size()), 0.0, "siatki: %s" % node.name)
		# Skały mają własny zasięg 320 m (więcej niż przekątna mapy 283 m): to też „zawsze widoczne”.
		assert_true(meshes.any(func(m: Node) -> bool: return (m as GeometryInstance3D).visibility_range_end == 0.0 or (m as GeometryInstance3D).visibility_range_end >= 300.0), "nigdy nie chowany: %s" % node.name)
	world.queue_free()
	await tree.process_frame


func test_arena_gets_probes_and_few_shadow_lights() -> void:
	var arena := (load("res://scenes/world/pentagram_arena.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(arena)
	for i in 3:
		await tree.process_frame
	assert_eq(arena.find_children("Sonda*", "ReflectionProbe", false, false).size(), 6, "hub + 5 sal")
	var casting := 0
	for n: Node in arena.find_children("*", "OmniLight3D", true, false):
		if (n as OmniLight3D).shadow_enabled:
			casting += 1
	assert_true(casting >= 6 and casting <= 24, "cienie tylko tam, gdzie trzeba: %d" % casting)
	arena.queue_free()
	await tree.process_frame


func test_npc_tick_is_throttled_beyond_distance() -> void:
	var actor := NpcActor.new()
	tree.root.add_child(actor)
	actor.setup(load(NpcMarker.RIG_PATH) as PackedScene, 3, 4.0)
	actor.tick_lod(0.016, actor.global_position + Vector3(10.0, 0.0, 0.0))
	assert_eq(actor.anim.callback_mode_process, AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL, "tryb stały (bez przełączania)")
	var at := actor.anim.current_animation_position
	actor.tick_lod(0.016, actor.global_position + Vector3(10.0, 0.0, 0.0))
	assert_true(actor.anim.current_animation_position != at, "blisko: animacja co klatkę")
	var far := actor.global_position + Vector3(60.0, 0.0, 0.0)
	var before := actor._time_left
	actor.tick_lod(0.016, far)
	assert_eq(actor.anim.callback_mode_process, AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL, "daleko ten sam tryb")
	assert_almost_eq(actor._time_left, before, 0.0001, "daleko: przed upływem kroku bez obliczeń")
	for i in 8:
		actor.tick_lod(0.016, far)
	assert_true(actor._time_left < before, "daleko: liczone co LOD_STEP")
	actor.queue_free()
	await tree.process_frame


func test_enemy_director_lod_distances() -> void:
	var cfg: Dictionary = EnemyCombatant.config().get("director", {})
	assert_le(float(cfg.get("anim_full_distance", 30.0)), 40.0, "pełna animacja wrogów tylko blisko")
