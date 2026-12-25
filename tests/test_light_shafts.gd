extends GutTest

## Snopy światła od pochodni, latarni i okien: shader, dane, wybór źródeł i podpięcie do world_map.


func _module() -> LightShafts:
	var fx := LightShafts.new()
	fx.config = LightShafts.read_config()
	return fx


## Sztuczny snop bez światła (jak okno) albo ze światłem, w punkcie `at`.
func _fake(at: Vector3, light: OmniLight3D = null) -> Dictionary:
	var mesh := MeshInstance3D.new()
	return {"mesh": mesh, "material": ShaderMaterial.new(), "kind": "latarnia", "light": light, "at": at, "radius": 1.0,
		"level": 0.0, "on": false, "strength": 1.0, "energy": 0.0}


func _free(fx: LightShafts) -> void:
	for s in fx.shafts:
		(s["mesh"] as Node).free()
		if s["light"] != null:
			(s["light"] as Node).free()
	fx.free()


func test_shader_compiles_and_reads_only_depth() -> void:
	var shader := load(LightShafts.SHADER) as Shader
	var names: Array[String] = []
	for u: Dictionary in shader.get_shader_uniform_list():
		names.append(String(u["name"]))
	for key: String in ["strength", "peak", "half_start", "rect", "beams", "fade_in", "fade_out", "dust_noise"]:
		assert_true(names.has(key), "uniform " + key)
	assert_false(shader.code.contains("hint_screen_texture"), "bez kopii ekranu")


func test_config_is_complete_and_not_white() -> void:
	var cfg := LightShafts.read_config()
	assert_true(int(cfg["limit"]) > 0 and int(cfg["limit"]) <= 10, "limit snopów")
	for rule: Dictionary in cfg["zrodla"]:
		assert_true(cfg["rodzaje"].has(rule["rodzaj"]), "rodzaj " + String(rule["rodzaj"]))
	for kind: String in cfg["rodzaje"]:
		var k: Dictionary = cfg["rodzaje"][kind]
		assert_true(float(k["sila"]) > 0.0, kind + ": siła")
		assert_true(float(k.get("szczyt", 0.2)) <= 0.2, kind + ": bez wypalania obrazu")
		for key: String in ["barwa", "barwa_sloneczna"]:
			if k.has(key):
				assert_true(Color(String(k[key])).s > 0.3, kind + ": barwa nie jest biała ani szara")


func test_sources_are_matched_by_path() -> void:
	var cfg := LightShafts.read_config()
	assert_eq(LightShafts.kind_of("Zamek/FortCastle/Wyposazenie/wielka_sala_chandelier_1/Swiatlo", cfg), "zyrandol")
	assert_eq(LightShafts.kind_of("Zamek/FortCastle/Wyposazenie/klatka_wall_torch_1/Swiatlo", cfg), "pochodnia")
	assert_eq(LightShafts.kind_of("Gospodarstwo/Latarnie/Latarnia_3/Swiatlo", cfg), "latarnia")
	assert_eq(LightShafts.kind_of("SynGarbatej/DialogueCamera/Doswietlenie", cfg), "", "doświetlenie rozmów bez snopa")


func test_window_belongs_to_the_room_behind_the_wall() -> void:
	var plan := JSON.parse_string(FileAccess.get_file_as_string(LightShafts.PLAN)) as Dictionary
	var found := LightShafts.window_room({"x": -7.2, "y": -18.9, "z": 4.2}, plan["pokoje"])
	assert_eq(found.get("room", ""), "wielka_sala")
	assert_almost_eq((found["inward"] as Vector2).y, 1.0, 0.001, "południowe okno świeci na północ")
	assert_almost_eq((found["at"] as Vector2).y, -18.3, 0.001, "od wewnętrznego lica muru")
	assert_true(LightShafts.window_room({"x": 100.0, "y": 100.0, "z": 1.0}, plan["pokoje"]).is_empty(), "poza zamkiem")


func test_choice_keeps_limit_and_skips_far_behind_and_unlit() -> void:
	var fx := _module()
	var limit := int(fx.config["limit"])
	for i in limit + 3:
		fx.shafts.append(_fake(Vector3(0.0, 0.0, -3.0 - i), OmniLight3D.new()))
		tree.root.add_child(fx.shafts[-1]["light"])
	var behind := _fake(Vector3(0.0, 0.0, 8.0))
	var far := _fake(Vector3(0.0, 0.0, -80.0))
	var dark := OmniLight3D.new()
	dark.light_energy = 0.0
	tree.root.add_child(dark)
	var unlit := _fake(Vector3(0.0, 0.0, -1.0), dark)
	fx.shafts.append_array([behind, far, unlit])
	fx.choose(Vector3.ZERO, Vector3.FORWARD)
	assert_eq(fx.shafts.filter(func(s: Dictionary) -> bool: return s["on"]).size(), limit, "najwyżej limit")
	assert_true(fx.shafts[0]["on"], "najbliższy świeci")
	assert_false(fx.shafts[limit]["on"], "nadmiarowy zgaszony")
	assert_false(behind["on"], "za plecami")
	assert_false(far["on"], "poza zasięgiem")
	assert_false(unlit["on"], "zgaszone źródło")
	_free(fx)


func test_windows_have_their_own_smaller_limit() -> void:
	var fx := _module()
	var windows := int(fx.config["limit_okien"])
	for i in windows + 3:
		var s := _fake(Vector3(0.0, 0.0, -2.0 - i * 0.5))
		s["kind"] = "okno_dzien"
		fx.shafts.append(s)
	fx.choose(Vector3.ZERO, Vector3.FORWARD)
	assert_eq(fx.shafts.filter(func(s: Dictionary) -> bool: return s["on"]).size(), windows, "najwyżej limit okien")
	_free(fx)


func test_shaft_fades_in_gradually() -> void:
	var fx := _module()
	fx.shafts.append(_fake(Vector3(0.0, 0.0, -4.0)))
	var camera := Camera3D.new()
	tree.root.add_child(camera)
	fx.update(0.1, camera)
	var level := float(fx.shafts[0]["level"])
	assert_true(level > 0.0 and level < 1.0, "płynne wejście, nie skok")
	for i in 10:
		fx.update(0.1, camera)
	assert_almost_eq(float(fx.shafts[0]["level"]), 1.0, 0.001)
	camera.free()
	_free(fx)


func test_world_map_gets_shafts_and_switch_restores_fog() -> void:
	var world := (load("res://scenes/world/world_map.tscn") as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(world)
	for i in 5:
		await tree.process_frame
	var fx := world.get_node_or_null("LightShafts") as LightShafts
	assert_not_null(fx, "węzeł LightShafts")
	var kinds := {}
	var lit: Dictionary = {}
	for s in fx.shafts:
		kinds[s["kind"]] = int(kinds.get(s["kind"], 0)) + 1
		assert_eq((s["mesh"] as MeshInstance3D).cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		if s["kind"] == "latarnia":
			lit = s
	for kind: String in ["zyrandol", "pochodnia", "latarnia", "okno_dzien"]:
		assert_true(kinds.has(kind), "są snopy: " + kind)
	var light := lit["light"] as OmniLight3D
	assert_almost_eq(light.light_volumetric_fog_energy, float(lit["fog_on"]), 0.001)
	fx.enabled = false
	assert_almost_eq(light.light_volumetric_fog_energy, float(lit["fog_off"]), 0.001, "wyłącznik oddaje mgłę światła")
	assert_false((lit["mesh"] as MeshInstance3D).visible)
	fx.enabled = true
	assert_almost_eq(light.light_volumetric_fog_energy, float(lit["fog_on"]), 0.001)
	world.queue_free()
	await tree.process_frame
