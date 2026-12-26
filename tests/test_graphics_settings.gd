extends GutTest

## Ustawienia grafiki: profile zmieniają prawdziwe wartości silnika, Wysokie niczego nie rusza, przełączanie w
## trakcie gry działa w obie strony, zapis i odczyt, uszkodzone pliki. Zapis w osobnej ścieżce testowej.

const Gfx := preload("res://scripts/settings/graphics_settings.gd")
const LodPolicy := preload("res://scripts/world/lod_policy.gd")
const PATH := "user://test_ustawienia_grafiki.cfg"
const WORLD_ENV := "res://data/world/world_map_environment.tres"
const ARENA_ENV := "res://scenes/world/pentagram/pentagram_environment.tres"
const FLAGS: Array[String] = ["ssao_enabled", "ssil_enabled", "sdfgi_enabled", "glow_enabled", "volumetric_fog_enabled"]

var _nodes: Array[Node] = []


func _make(keep_file: bool = false) -> Node:
	if not keep_file:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))
	var s := Gfx.new()
	s.save_path = PATH
	s.add_menu = false
	tree.root.add_child(s)
	return s


func _done(s: Node) -> void:
	s.restore_defaults()
	s.free()
	for n in _nodes:
		if is_instance_valid(n):
			n.free()
	_nodes.clear()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))


func _add(n: Node, parent: Node = null) -> Node:
	(parent if parent != null else tree.root).add_child(n)
	if parent == null:
		_nodes.append(n)
	return n


## Mała scena z tym, co moduł przestawia: środowisko, słońce, światło punktowe, siatka z zasięgiem, pole i kamera.
func _stage(env: Environment) -> Dictionary:
	var world := _add(Node3D.new()) as Node3D
	var we := WorldEnvironment.new()
	we.environment = env
	_add(we, world)
	var sun := DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 170.0
	sun.light_angular_distance = 1.0
	_add(sun, world)
	var omni := OmniLight3D.new()
	omni.distance_fade_enabled = true
	omni.distance_fade_shadow = 30.0
	_add(omni, world)
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	mesh.visibility_range_end = 60.0
	_add(mesh, world)
	var crop := CropPlot.new()
	crop.kind = "corn"
	crop.plants = PackedVector3Array([Vector3.ZERO, Vector3.RIGHT])
	crop.scales = PackedFloat32Array([1.0, 1.0])
	_add(crop, world)
	var rays := (load("res://scenes/world/sun_rays.tscn") as PackedScene).instantiate() as SunRays
	_add(rays, world)
	var shafts := LightShafts.new()
	_add(shafts, world)
	return {"env": env, "sun": sun, "omni": omni, "mesh": mesh, "crop": crop, "rays": rays, "shafts": shafts}


func _state(d: Dictionary) -> Dictionary:
	var view := tree.root
	var out := {}
	for p: String in ["scaling_3d_scale", "scaling_3d_mode", "texture_mipmap_bias", "anisotropic_filtering_level", "use_taa",
			"screen_space_aa", "mesh_lod_threshold", "positional_shadow_atlas_size"]:
		out[p] = view.get(p)
	var env: Environment = d["env"]
	for p: String in FLAGS + (["sdfgi_cascades", "volumetric_fog_density", "ambient_light_energy", "tonemap_mode", "adjustment_enabled", "ssr_enabled"] as Array[String]):
		out[p] = env.get(p)
	var sun: DirectionalLight3D = d["sun"]
	out["sun"] = [sun.directional_shadow_max_distance, sun.directional_shadow_mode, sun.light_angular_distance, sun.directional_shadow_blend_splits]
	out["omni"] = (d["omni"] as OmniLight3D).distance_fade_shadow
	out["mesh"] = (d["mesh"] as MeshInstance3D).visibility_range_end
	out["crop"] = (d["crop"] as CropPlot).get_child(0, true).visibility_range_end
	out["rays"] = [(d["rays"] as SunRays).enabled, (d["rays"] as SunRays).screen_samples]
	out["shafts"] = [(d["shafts"] as LightShafts).enabled, (d["shafts"] as LightShafts).config["limit"]]
	out["futro"] = FurCoat.quality_override
	return out


func test_high_is_default_and_changes_nothing() -> void:
	var d := _stage(load(WORLD_ENV) as Environment)
	await tree.process_frame
	var before := _state(d)
	var s := _make()
	await tree.process_frame
	assert_eq(s.values["profil"], "wysokie", "domyślnie Wysokie")
	assert_eq(_state(d), before, "Wysokie: te same wartości co bez modułu")
	assert_true(s.applied.is_empty(), "nic nie wysłane do RenderingServer")
	assert_false((d["env"] as Environment).has_meta("gfx_sdfgi_cascades") and before["sdfgi_cascades"] != (d["env"] as Environment).sdfgi_cascades, "kaskady bez zmian")
	s.set_profile("ultra")
	s.set_profile("wylaczone")
	s.set_profile("wysokie")
	assert_eq(_state(d), before, "powrót na Wysokie przywraca wszystko")
	_done(s)


func test_every_profile_changes_engine_values() -> void:
	var d := _stage(load(WORLD_ENV) as Environment)
	await tree.process_frame
	var s := _make()
	var states := {}
	for id: String in ["wylaczone", "niskie", "srednie", "wysokie", "ultra"]:
		assert_true(s.set_profile(id), id)
		states[id] = _state(d)
		assert_eq(states[id]["tonemap_mode"], Environment.TONE_MAPPER_AGX, id + ": AgX zostaje")
		assert_true(states[id]["adjustment_enabled"], id + ": korekcja barw zostaje")
		assert_false(states[id]["ssr_enabled"], id + ": SSR w Environment wyłączone")
	var off: Dictionary = states["wylaczone"]
	for p in FLAGS:
		assert_false(off[p], "Wyłączone: " + p)
	assert_false(off["rays"][0], "Wyłączone: bez promieni")
	assert_false(off["shafts"][0], "Wyłączone: bez snopów")
	assert_eq(off["positional_shadow_atlas_size"], 1024, "Wyłączone: mały atlas")
	assert_eq(off["sun"][1], DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, "Wyłączone: 2 kaskady")
	assert_lt(off["scaling_3d_scale"], 1.0, "Wyłączone: mniejsza skala")
	var low: Dictionary = states["niskie"]
	assert_false(low["volumetric_fog_enabled"], "Niskie: zwykła mgła")
	assert_true(low["glow_enabled"], "Niskie: glow zostaje")
	assert_eq(low["mesh_lod_threshold"], 2.5, "Niskie: agresywne LOD")
	assert_almost_eq(low["mesh"], 45.0, 0.01, "Niskie: krótszy zasięg")
	assert_almost_eq(low["crop"], 170.0 * 0.65, 0.1, "Niskie: krótsza roślinność")
	var mid: Dictionary = states["srednie"]
	assert_true(mid["ssao_enabled"] and mid["ssil_enabled"] and mid["volumetric_fog_enabled"], "Średnie: SSAO, SSIL, mgła")
	assert_false(mid["sdfgi_enabled"], "Średnie: bez SDFGI")
	assert_true(mid["rays"][0] and mid["rays"][1] == 16, "Średnie: podstawowe promienie")
	var ultra: Dictionary = states["ultra"]
	assert_eq(ultra["sdfgi_cascades"], 6, "Ultra: 6 kaskad SDFGI")
	assert_eq(ultra["positional_shadow_atlas_size"], 8192, "Ultra: atlas")
	assert_eq(ultra["anisotropic_filtering_level"], Viewport.ANISOTROPY_16X, "Ultra: anizotropia")
	assert_eq(ultra["mesh_lod_threshold"], 0.5, "Ultra: LOD")
	assert_gt(ultra["mesh"], 60.0, "Ultra: dalszy zasięg")
	assert_eq(ultra["rays"][1], 48, "Ultra: próbki promieni")
	for pair: Array in [["wylaczone", "niskie"], ["niskie", "srednie"], ["srednie", "wysokie"], ["wysokie", "ultra"]]:
		assert_ne(states[pair[0]], states[pair[1]], "różne: %s / %s" % pair)
	s.set_profile("ultra")
	assert_eq(s.applied["ssao"][0], 4, "Ultra: SSAO ultra")
	assert_eq(s.applied["atlas_kierunkowy"], 8192, "Ultra: cienie słońca")
	assert_eq(s.applied["mgla"], [128, 96], "Ultra: mgła")
	s.set_profile("wysokie")
	assert_eq(s.applied["ssao"].slice(0, 2), [2, true], "Wysokie: SSAO z projektu")
	assert_eq(s.applied["atlas_kierunkowy"], 4096, "Wysokie: cienie z projektu")
	assert_eq(s.applied["mgla"], [64, 64], "Wysokie: mgła z projektu")
	_done(s)


func test_arena_and_adopted_copies_follow_profile() -> void:
	var base := load(ARENA_ENV) as Environment
	var d := _stage(base)
	var cam := Camera3D.new()
	_add(cam)
	var s := _make()
	s.set_profile("wylaczone")
	var copy := base.duplicate() as Environment
	Gfx.adopt_environment(copy)
	assert_false(copy.ssao_enabled, "kopia zrobiona przy Wyłączone")
	s.set_profile("wysokie")
	assert_true(copy.ssao_enabled and copy.volumetric_fog_enabled, "kopia wraca razem z profilem")
	assert_false(copy.sdfgi_enabled, "arena nie dostaje SDFGI, którego nie ma")
	s.set_profile("ultra")
	assert_false((d["env"] as Environment).sdfgi_enabled, "Ultra też nie włącza SDFGI arenie")
	_done(s)


func test_nodes_added_later_get_profile() -> void:
	var s := _make()
	s.set_profile("niskie")
	var world := _add(Node3D.new()) as Node3D
	for i in 8:
		await tree.process_frame
	var mesh := MeshInstance3D.new()
	mesh.visibility_range_end = 100.0
	_add(mesh, world)
	await tree.process_frame
	await tree.process_frame
	assert_almost_eq(mesh.visibility_range_end, 75.0, 0.01, "siatka dodana później")
	_done(s)


func test_manual_change_gives_custom_and_survives_restart() -> void:
	var s := _make()
	s.set_profile("srednie")
	assert_true(s.set_value("cienie", 4), "ręczna zmiana")
	assert_eq(s.values["profil"], "wlasne")
	assert_eq(s.profile_name(), "Własne")
	assert_true(s.set_value("skala", 0.67))
	assert_true(s.set_value("limit_fps", 90))
	assert_eq(Engine.max_fps, 90, "limit FPS w silniku")
	assert_almost_eq(tree.root.scaling_3d_scale, 0.67, 0.001, "skala w silniku")
	s.set_value("vsync", false)
	var kept: Dictionary = s.values.duplicate()
	s.free()
	var again := _make(true)
	assert_eq(again.values, kept, "po restarcie to samo")
	assert_eq(Engine.max_fps, 90)
	again.set_profile("niskie")
	assert_eq(again.values["limit_fps"], 90, "profil nie rusza limitu FPS")
	assert_eq(again.values["cienie"], 1, "wybór profilu nadpisuje ręczne")
	again.free()
	var third := _make(true)
	assert_eq(third.values["profil"], "niskie", "profil zapamiętany")
	third.restore_defaults()
	assert_eq(third.values["profil"], "wysokie")
	assert_eq(third.values["limit_fps"], 0, "przywrócone bez limitu")
	assert_eq(Engine.max_fps, 0)
	_done(third)


func test_broken_save_falls_back_to_defaults() -> void:
	var s := _make()
	var defaults: Dictionary = s.values.duplicate()
	var cases := {
		"śmieci": "}{ to nie jest [ config ===\n\u0001\u0002",
		"pusty": "",
		"złe typy": "[grafika]\nprofil=12\ncienie=\"duzo\"\nskala=\"x\"\nlimit_fps=true\nvsync=3\n",
		"poza zakresem": "[grafika]\nprofil=\"kosmos\"\ncienie=99\nefekty=-1\nskala=7.5\nlimit_fps=1000\nzasieg=2.5\n",
		"obca sekcja": "[inne]\nprofil=\"ultra\"\n",
	}
	for name: String in cases:
		var f := FileAccess.open(PATH, FileAccess.WRITE)
		f.store_string(cases[name])
		f.close()
		s.load_settings()
		assert_eq(s.values, defaults, name)
	var file := FileAccess.open(PATH, FileAccess.WRITE)
	file.store_buffer(PackedByteArray([0, 255, 13, 0, 91, 200]))
	file.close()
	s.load_settings()
	assert_eq(s.values, defaults, "plik binarny")
	file = FileAccess.open(PATH, FileAccess.WRITE)
	file.store_string("[grafika]\nprofil=\"wlasne\"\ncienie=1\nefekty=99\nlimit_fps=60\n")
	file.close()
	s.load_settings()
	assert_eq([s.values["cienie"], s.values["efekty"], s.values["limit_fps"]], [1, 3, 60], "dobre pozycje zostają, zła domyślna")
	assert_false(s.set_value("cienie", "x"), "zły typ odrzucony")
	assert_false(s.set_value("limit_fps", 75), "limit spoza listy odrzucony")
	_done(s)


func test_water_follows_profile() -> void:
	var mat := load("res://data/world/world_map_water.tres") as ShaderMaterial
	var shader := mat.shader
	var steps: int = mat.get_shader_parameter("ssr_steps")
	var reach: float = mat.get_shader_parameter("ssr_max_distance")
	var s := _make()
	s.set_profile("wylaczone")
	assert_ne(mat.shader, shader, "Wyłączone: lekki shader bez odczytu ekranu")
	s.set_profile("srednie")
	assert_eq(mat.shader, shader, "Średnie: odbicia")
	assert_eq(mat.get_shader_parameter("ssr_steps"), 16)
	s.set_profile("ultra")
	assert_eq(mat.get_shader_parameter("ssr_steps"), 48)
	s.set_profile("niskie")
	s.set_profile("wysokie")
	assert_eq([mat.shader, mat.get_shader_parameter("ssr_steps"), mat.get_shader_parameter("ssr_max_distance")], [shader, steps, reach], "Wysokie: jak w pliku")
	_done(s)


func test_environment_file_is_not_written() -> void:
	var before := FileAccess.get_md5(WORLD_ENV)
	var d := _stage(load(WORLD_ENV) as Environment)
	var s := _make()
	s.set_profile("wylaczone")
	s.set_profile("ultra")
	assert_eq(FileAccess.get_md5(WORLD_ENV), before, "plik środowiska bez zmian")
	assert_true(d["env"] != null)
	_done(s)


func test_fur_rebuilds_when_quality_changes() -> void:
	var s := _make()
	s.set_profile("niskie")
	var wolf := WildlifeActor.new()
	_add(wolf)
	wolf.setup_species(&"black_wolf", 3)
	wolf.set_physics_process(false)
	assert_true(wolf.fur == null, "Niskie: bez futra")
	s.set_profile("ultra")
	assert_true(wolf.fur != null, "Ultra: futro dołożone żywemu zwierzęciu")
	await tree.process_frame
	s.set_profile("niskie")
	assert_true(wolf.fur == null, "z powrotem bez futra")
	await tree.process_frame
	assert_eq(wolf.find_children("Fur*", "MeshInstance3D", true, false).size(), 0, "bez resztek siatek")
	_done(s)


func test_autoload_stays_passive_in_tools() -> void:
	assert_true(Gfx.is_tool_run(), "testy działają przez -s")
	var auto := tree.root.get_node_or_null("UstawieniaGry")
	if auto != null:
		assert_true(auto.passive and auto.menu == null, "autoload z projektu nic nie robi")
		assert_ne(Gfx.instance, auto)
	var fresh := Gfx.new()
	fresh.name = "UstawieniaGry2"
	fresh.save_path = PATH
	tree.root.add_child(fresh)
	assert_false(fresh.passive, "własny węzeł testu działa")
	_done(fresh)
