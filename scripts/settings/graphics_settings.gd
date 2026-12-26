extends Node

## Ustawienia grafiki: profile (data/graphics_profiles.json), ręczne zmiany, zapis w user:// i menu pauzy.
## Węzeł autoload „UstawieniaGry”. Nie zależy od żadnej sceny: po każdej zmianie przechodzi po drzewie i ustawia to,
## co w nim jest (środowiska, światła, zasięgi, roślinność, woda, futro), a nowe sceny łapie z node_added.
## Zasada: poziom „Wysokie” jest pusty. Zanim coś się zmieni, wartość sceny trafia do metadanych „gfx_*” obiektu;
## brak wartości w profilu przywraca ją. Dzięki temu Wysokie to dokładnie wygląd ze scen i z projektu.
## Zasobów na dysku nigdy nie zapisuje. Inne skrypty (bez autoloadu też) używają statycznych funkcji przez preload.

signal changed

const DATA_PATH := "res://data/graphics_profiles.json"
const WATER_PATH := "res://data/world/world_map_water.tres"
const WaterQuality := preload("res://scripts/world/water_quality.gd")
const PauseMenu := preload("res://scripts/ui/pause_menu.gd")
const AUTOLOAD_NAME := &"UstawieniaGry"
const CUSTOM := "wlasne"
const CUSTOM_NAME := "Własne"
const LEVEL_KEYS: Array[String] = ["tekstury", "cienie", "efekty", "roslinnosc", "zasieg"]
const SECTION := "grafika"
const GROUP := &"graphics_listeners"
const BOOL_EFFECTS: Array[String] = ["ssao_enabled", "ssil_enabled", "sdfgi_enabled", "glow_enabled", "volumetric_fog_enabled"]
const WATER_PARAMS: Array[String] = ["ssr_steps", "ssr_strength", "ssr_max_distance", "wave_quality"]

static var instance: Node = null
## Kopie środowisk (jaskinia, zamek, areny) zgłoszone przez adopt_environment().
static var _envs: Array[WeakRef] = []
static var _dof: Dictionary = {}

var save_path: String = "user://ustawienia_grafiki.cfg"
var add_menu: bool = true
## Autoload w narzędziu „-s” (testy, rendery) albo w edytorze: nic nie robi.
var passive: bool = false
var data: Dictionary = {}
var values: Dictionary = {}
var menu: CanvasLayer = null
## Ostatnio wysłane do RenderingServer (silnik nie pozwala ich odczytać): dla testów i podglądu.
var applied: Dictionary = {}

var _pending: Array[Node] = []
var _scene_delay: int = 0
var _rs_dirty: bool = false
var _base_fps: int = 0
var _base_vsync: bool = true


func _init() -> void:
	data = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH)) as Dictionary
	values = defaults()


## Edytor albo uruchomienie skryptu przez „-s”: tam autoload nie zmienia V-Sync, okna ani zapisu i nie ma menu.
## Testy, które sprawdzają ustawienia, tworzą własny węzeł z własną ścieżką zapisu.
static func is_tool_run() -> bool:
	var args := OS.get_cmdline_args()
	return Engine.is_editor_hint() or args.has("-s") or args.has("--script")


func _enter_tree() -> void:
	passive = name == AUTOLOAD_NAME and is_tool_run()
	if not passive:
		instance = self


func _ready() -> void:
	if passive:
		set_process(false)
		return
	process_mode = Node.PROCESS_MODE_ALWAYS
	_base_fps = int(ProjectSettings.get_setting_with_override("application/run/max_fps"))
	_base_vsync = int(ProjectSettings.get_setting_with_override("display/window/vsync/vsync_mode")) != DisplayServer.VSYNC_DISABLED
	values = defaults()
	load_settings()
	# Jedno menu w drzewie: drugi węzeł ustawień (test, narzędzie) nie dokłada swojego.
	if add_menu and get_tree().get_first_node_in_group(PauseMenu.GROUP) == null:
		menu = PauseMenu.new()
		menu.settings = self
		add_child(menu)
	get_tree().node_added.connect(_on_node_added)
	apply_all()
	print_verbose("Ustawienia grafiki: profil %s, menu pauzy %s" % [values["profil"], "gotowe" if menu != null else "brak"])


func _exit_tree() -> void:
	if instance == self:
		instance = null


# --- wartości -------------------------------------------------------------------------------------

func defaults() -> Dictionary:
	var out := profile_values(String(data["domyslny"]))
	out["limit_fps"] = _base_fps
	out["vsync"] = _base_vsync
	return out


func profile_values(id: String) -> Dictionary:
	for p: Dictionary in data["profile"]:
		if p["id"] == id:
			var out := {"profil": id, "skala": float(p["skala"])}
			for key in LEVEL_KEYS:
				out[key] = int(p[key])
			return out
	return {}


func profile_name() -> String:
	for p: Dictionary in data["profile"]:
		if p["id"] == values["profil"]:
			return p["nazwa"]
	return CUSTOM_NAME


## Wybór profilu przez gracza: nadpisuje wszystkie ustawienia jakości (limit FPS i V-Sync zostają).
func set_profile(id: String) -> bool:
	var preset := profile_values(id)
	if preset.is_empty():
		return false
	values.merge(preset, true)
	_commit()
	return true


## Ręczna zmiana jednej opcji. Zmiana jakości daje profil „Własne”.
func set_value(key: String, value: Variant) -> bool:
	var checked: Variant = _checked(key, value)
	if checked == null or key == "profil":
		return false
	if values[key] == checked:
		return true
	values[key] = checked
	if key != "limit_fps" and key != "vsync":
		values["profil"] = CUSTOM
	_commit()
	return true


func restore_defaults() -> void:
	values = defaults()
	_commit()


func _commit() -> void:
	save_settings()
	apply_all()
	changed.emit()


## Wartość w poprawnym typie i zakresie albo null.
func _checked(key: String, value: Variant) -> Variant:
	var number := value is int or value is float
	match key:
		"profil":
			if not value is String:
				return null
			return value if value == CUSTOM or not profile_values(value).is_empty() else null
		"vsync":
			return value if value is bool else null
		"limit_fps":
			if not number or not is_finite(float(value)):
				return null
			for f: float in data["limity_fps"]:
				if int(f) == int(value):
					return int(f)
			return null
		"skala":
			if not number or not is_finite(float(value)):
				return null
			for s: float in data["skale"]:
				if absf(s - float(value)) < 0.001:
					return s
			return null
	if key in LEVEL_KEYS:
		if not number or not is_finite(float(value)) or float(value) != floorf(float(value)):
			return null
		return int(value) if int(value) >= 0 and int(value) <= 4 else null
	return null


# --- zapis ------------------------------------------------------------------------------------------

func save_settings() -> Error:
	var cfg := ConfigFile.new()
	for key: String in values:
		cfg.set_value(SECTION, key, values[key])
	return cfg.save(save_path)


## Brak pliku albo śmieci: zostają domyślne. Zły typ lub wartość spoza zakresu: tylko ta pozycja domyślna.
func load_settings() -> void:
	values = defaults()
	if not FileAccess.file_exists(save_path):
		return
	# Śmieci (także binarne) odrzucamy przed parserem ConfigFile, który zgłaszałby błędy silnika.
	var bytes := FileAccess.get_file_as_bytes(save_path)
	if bytes.size() > 16384 or bytes.has(0) or not _looks_like_config(bytes.get_string_from_utf8()):
		push_warning("Ustawienia grafiki: uszkodzony plik %s, wartości domyślne" % save_path)
		return
	var cfg := ConfigFile.new()
	if cfg.load(save_path) != OK:
		return
	var saved: Variant = _checked("profil", cfg.get_value(SECTION, "profil", values["profil"]))
	if saved != null and saved != CUSTOM:
		values.merge(profile_values(saved), true)
	for key: String in values.keys():
		if not cfg.has_section_key(SECTION, key):
			continue
		var checked: Variant = _checked(key, cfg.get_value(SECTION, key))
		# Nazwany profil bierze jakość z JSON; ręczne wartości czytane tylko dla „Własne”.
		if checked != null and (key == "limit_fps" or key == "vsync" or key == "profil" or saved == CUSTOM):
			values[key] = checked


static func _looks_like_config(text: String) -> bool:
	var line_ok := RegEx.create_from_string("^\\s*($|;.*|\\[[A-Za-z_]+\\]\\s*|[A-Za-z_]+=(true|false|-?[0-9.]+|\"[A-Za-z_]*\")\\s*)$")
	for line in text.split("\n"):
		if line_ok.search(line) == null:
			return false
	return true


# --- dla innych skryptów ----------------------------------------------------------------------------

## Kopia Environment (duplicate kopiuje też metadane „gfx_*”): ma reagować na późniejsze zmiany profilu.
static func adopt_environment(env: Environment) -> void:
	if env == null:
		return
	for w in _envs:
		if w.get_ref() == env:
			return
	_envs.append(weakref(env))
	if instance != null:
		instance._environment(env)


## Jakość rozmycia tła (dialog_camera po rozmowie): {ksztalt, jakosc} z profilu albo z projektu.
static func dof_quality() -> Dictionary:
	var base := "rendering/camera/depth_of_field/depth_of_field_"
	return {"ksztalt": int(_dof.get("ksztalt", ProjectSettings.get_setting_with_override(base + "bokeh_shape"))),
			"jakosc": int(_dof.get("jakosc", ProjectSettings.get_setting_with_override(base + "bokeh_quality")))}


# --- stosowanie -------------------------------------------------------------------------------------

func _level(key: String) -> Dictionary:
	return data[key][int(values[key])]


func apply_all() -> void:
	if not is_inside_tree():
		return
	var tree := get_tree()
	tree.call_group(GROUP, "graphics_release")
	if Engine.max_fps != int(values["limit_fps"]):
		Engine.max_fps = int(values["limit_fps"])
	if (DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED) != bool(values["vsync"]):
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if values["vsync"] else DisplayServer.VSYNC_DISABLED)
	_viewport(tree.root)
	_server()
	var fur := String(_level("efekty").get("futro", ""))
	if FurCoat.quality_override != fur:
		FurCoat.quality_override = fur
		FurCoat.refresh_all()
	_water()
	_envs = _envs.filter(func(w: WeakRef) -> bool: return w.get_ref() != null)
	for w in _envs:
		_environment(w.get_ref() as Environment)
	for n: Node in tree.root.find_children("*", "", true, false):
		_node(n)
	tree.call_group(GROUP, "graphics_changed")


## Ustawia `prop` na `value`; null przywraca wartość sprzed pierwszej zmiany (albo nic, gdy jej nie było).
static func _put(obj: Object, prop: String, value: Variant) -> void:
	var meta := "gfx_" + prop
	if value == null:
		if obj.has_meta(meta):
			obj.set(prop, obj.get_meta(meta))
		return
	if not obj.has_meta(meta):
		obj.set_meta(meta, obj.get(prop))
	obj.set(prop, type_convert(value, typeof(obj.get_meta(meta))))


## Jak _put, ale wartość = zapamiętana * k.
static func _scale(obj: Object, prop: String, k: float) -> void:
	var meta := "gfx_" + prop
	if is_equal_approx(k, 1.0):
		_put(obj, prop, null)
		return
	_put(obj, prop, float(obj.get_meta(meta) if obj.has_meta(meta) else obj.get(prop)) * k)


func _viewport(view: Viewport) -> void:
	var scale := float(values["skala"])
	_put(view, "scaling_3d_mode", null if scale >= 1.0 else Viewport.SCALING_3D_MODE_FSR)
	_put(view, "scaling_3d_scale", null if scale >= 1.0 else scale)
	var tex := _level("tekstury")
	_put(view, "texture_mipmap_bias", tex.get("mipmap_bias"))
	_put(view, "anisotropic_filtering_level", tex.get("anizotropia"))
	var fx := _level("efekty")
	_put(view, "use_taa", fx.get("taa"))
	_put(view, "screen_space_aa", Viewport.SCREEN_SPACE_AA_FXAA if fx.get("fxaa", false) else null)
	_put(view, "mesh_lod_threshold", _level("zasieg").get("lod_px"))
	_put(view, "positional_shadow_atlas_size", _level("cienie").get("atlas_punktowy"))


## Ustawienia globalne RenderingServer: brak wartości w profilu = wartość z ustawień projektu.
func _server() -> void:
	var shadows := _level("cienie")
	var fx := _level("efekty")
	_dof = fx.get("dof", {})
	var custom := shadows.has("atlas_kierunkowy") or fx.has("ssao") or fx.has("mgla") or fx.has("sdfgi") or fx.has("dof") or fx.has("glow_bicubic")
	if not custom and not _rs_dirty:
		applied = {}
		return
	_rs_dirty = custom
	var light := "rendering/lights_and_shadows/"
	var env := "rendering/environment/"
	var gi := "rendering/global_illumination/sdfgi/"
	var p := func(path: String) -> Variant: return ProjectSettings.get_setting_with_override(path)
	applied["atlas_kierunkowy"] = int(shadows.get("atlas_kierunkowy", p.call(light + "directional_shadow/size")))
	applied["filtr_kierunkowy"] = int(shadows.get("filtr_kierunkowy", p.call(light + "directional_shadow/soft_shadow_filter_quality")))
	applied["filtr_punktowy"] = int(shadows.get("filtr_punktowy", p.call(light + "positional_shadow/soft_shadow_filter_quality")))
	RenderingServer.directional_shadow_atlas_set_size(applied["atlas_kierunkowy"], bool(p.call(light + "directional_shadow/16_bits")))
	RenderingServer.directional_soft_shadow_filter_set_quality(applied["filtr_kierunkowy"])
	RenderingServer.positional_soft_shadow_filter_set_quality(applied["filtr_punktowy"])
	for name: String in ["ssao", "ssil"]:
		var own: Dictionary = fx.get(name, {})
		var quality := int(own.get("jakosc", p.call(env + name + "/quality")))
		var half := bool(own.get("polowa", p.call(env + name + "/half_size")))
		var blur := int(own.get("rozmycie", p.call(env + name + "/blur_passes")))
		var args := [quality, half, float(p.call(env + name + "/adaptive_target")), blur,
				float(p.call(env + name + "/fadeout_from")), float(p.call(env + name + "/fadeout_to"))]
		RenderingServer.callv("environment_set_%s_quality" % name, args)
		applied[name] = args
	var sdfgi: Dictionary = fx.get("sdfgi", {})
	applied["sdfgi"] = [int(sdfgi.get("promienie", p.call(gi + "probe_ray_count"))), int(sdfgi.get("zbieznosc", p.call(gi + "frames_to_converge"))),
			int(sdfgi.get("odswiezanie", p.call(gi + "frames_to_update_lights")))]
	RenderingServer.environment_set_sdfgi_ray_count(applied["sdfgi"][0])
	RenderingServer.environment_set_sdfgi_frames_to_converge(applied["sdfgi"][1])
	RenderingServer.environment_set_sdfgi_frames_to_update_light(applied["sdfgi"][2])
	var fog: Dictionary = fx.get("mgla", {})
	applied["mgla"] = [int(fog.get("rozmiar", p.call(env + "volumetric_fog/volume_size"))), int(fog.get("glebia", p.call(env + "volumetric_fog/volume_depth")))]
	RenderingServer.environment_set_volumetric_fog_volume_size(applied["mgla"][0], applied["mgla"][1])
	RenderingServer.environment_glow_set_use_bicubic_upscale(bool(fx.get("glow_bicubic", int(p.call(env + "glow/upscale_mode")) == 1)))
	var dof := dof_quality()
	RenderingServer.camera_attributes_set_dof_blur_bokeh_shape(dof["ksztalt"])
	RenderingServer.camera_attributes_set_dof_blur_quality(dof["jakosc"],
			bool(p.call("rendering/camera/depth_of_field/depth_of_field_use_jitter")))


func _environment(env: Environment) -> void:
	if env == null:
		return
	var fx := _level("efekty")
	var off: Array = fx.get("wylacz", [])
	for prop in BOOL_EFFECTS:
		# Profil tylko wyłącza; niczego nie włącza scenie, która sama tego nie ma.
		_put(env, prop, false if prop in off else null)
	var own: Dictionary = fx.get("env", {})
	_put(env, "sdfgi_cascades", own.get("sdfgi_cascades"))


func _node(n: Node) -> void:
	if n is WorldEnvironment:
		_environment((n as WorldEnvironment).environment)
		return
	if n.get_viewport() != get_tree().root:
		return  # podgląd postaci w oknie postaci ma własne oświetlenie
	if n is Camera3D:
		_environment((n as Camera3D).environment)
	elif n is DirectionalLight3D:
		var sun := n as DirectionalLight3D
		if not sun.shadow_enabled:
			return
		var own: Dictionary = _level("cienie").get("slonce", {})
		for prop: String in ["directional_shadow_mode", "directional_shadow_max_distance", "light_angular_distance", "directional_shadow_blend_splits"]:
			_put(sun, prop, own.get(prop))
	elif n is OmniLight3D or n is SpotLight3D:
		if (n as Light3D).distance_fade_enabled:
			_scale(n, "distance_fade_shadow", float(_level("cienie").get("zasieg_punktowych", 1.0)))
	elif n is SunRays:
		var fx := _level("efekty")
		_put(n, "enabled", false if not fx.get("smugi", true) else null)
		_put(n, "screen_samples", fx.get("smugi_probki"))
	elif n is LightShafts:
		_shafts(n as LightShafts)
	elif n is GroundFoliage:
		var density := float(_level("roslinnosc").get("gestosc", 1.0))
		for chunk in (n as GroundFoliage).chunk_nodes:
			if is_instance_valid(chunk):
				chunk.multimesh.visible_instance_count = -1 if density >= 1.0 else int(ceil(chunk.multimesh.instance_count * density))
	elif n is GeometryInstance3D:
		_range(n as GeometryInstance3D)


func _shafts(shafts: LightShafts) -> void:
	var fx := _level("efekty")
	_put(shafts, "enabled", false if not fx.get("snopy", true) else null)
	for pair: Array in [["limit", "snopy_limit"], ["limit_okien", "snopy_okien"]]:
		var meta := "gfx_" + String(pair[0])
		if fx.has(pair[1]):
			if not shafts.has_meta(meta):
				shafts.set_meta(meta, shafts.config[pair[0]])
			shafts.config[pair[0]] = fx[pair[1]]
		elif shafts.has_meta(meta):
			shafts.config[pair[0]] = shafts.get_meta(meta)


## Zasięgi widoczności: roślinność i drzewa mają własne mnożniki, reszta „zasięg rysowania”.
func _range(g: GeometryInstance3D) -> void:
	var holder := g.get_parent()
	if holder != null and holder.name == &"RoslinnoscLod" and g is MultiMeshInstance3D:
		_tree_cell(g as MultiMeshInstance3D)
		return
	if g.visibility_range_end <= 0.0 and g.visibility_range_begin <= 0.0 and not g.has_meta("gfx_visibility_range_end"):
		return
	var veg := _level("roslinnosc")
	var k := float(_level("zasieg").get("zasieg", 1.0))
	if holder is GroundFoliage or holder is CropPlot:
		k = float(veg.get("zasieg", 1.0))
	elif g is MeshInstance3D and (g as MeshInstance3D).mesh != null and (g as MeshInstance3D).mesh.resource_path.begins_with("res://assets/models/vegetation/"):
		k = float(veg.get("drzewa", 1.0))
	for prop: String in ["visibility_range_begin", "visibility_range_end"]:
		_scale(g, prop, k)


## Kwartał drzew (środek albo impostor): przesuwa próg przejścia w materiale i zasięg kwartału o tyle samo metrów.
func _tree_cell(cell: MultiMeshInstance3D) -> void:
	var is_far := String(cell.name).begins_with("Daleko_")
	var mat := (cell.multimesh.mesh.surface_get_material(0) if is_far else cell.material_override) as ShaderMaterial
	if mat == null:
		return
	var k := float(_level("roslinnosc").get("drzewa", 1.0))
	if not mat.has_meta("gfx_near_end"):
		if is_equal_approx(k, 1.0):
			return
		mat.set_meta("gfx_near_end", mat.get_shader_parameter("near_end"))
		mat.set_meta("gfx_far_begin", mat.get_shader_parameter("far_begin"))
	var far := float(mat.get_meta("gfx_far_begin"))
	mat.set_shader_parameter("near_end", float(mat.get_meta("gfx_near_end")) * k)
	mat.set_shader_parameter("far_begin", far * k)
	var prop := "visibility_range_begin" if is_far else "visibility_range_end"
	var meta := "gfx_" + prop
	if not cell.has_meta(meta):
		cell.set_meta(meta, cell.get(prop))
	var base := float(cell.get_meta(meta))
	cell.set(prop, maxf(0.0, base + far * (k - 1.0)))


## Woda: bez odbić (ssr_steps 0) lżejszy shader, i tylko parametry, które shader naprawdę ma.
func _water() -> void:
	if not ResourceLoader.exists(WATER_PATH):
		return
	var mat := load(WATER_PATH) as ShaderMaterial
	if mat == null or mat.shader == null:
		return
	var own: Dictionary = _level("efekty").get("woda", {})
	var scene_steps: Variant = mat.get_shader_parameter("ssr_steps")
	if mat.has_meta("gfx_ssr_steps"):
		scene_steps = (mat.get_meta("gfx_ssr_steps") as Array)[0]
	WaterQuality.apply(int(own.get("ssr_steps", 24 if scene_steps == null else scene_steps)))
	for uniform: Dictionary in mat.shader.get_shader_uniform_list():
		var name := String(uniform["name"])
		if not name in WATER_PARAMS:
			continue
		var meta := "gfx_" + name
		if own.has(name):
			if not mat.has_meta(meta):
				# null = wartość domyślna z shadera (metadane nie przechowują null).
				var now: Variant = mat.get_shader_parameter(name)
				mat.set_meta(meta, [now])
			mat.set_shader_parameter(name, type_convert(own[name], int(uniform["type"])))
		elif mat.has_meta(meta):
			mat.set_shader_parameter(name, (mat.get_meta(meta) as Array)[0])


# --- sceny i węzły dodane później -------------------------------------------------------------------

func _on_node_added(n: Node) -> void:
	if not is_inside_tree():
		return
	if n.get_parent() == get_tree().root:
		# Nowa scena: świat ustawia się w _ready i kilka klatek po nim (snopy, futro).
		_scene_delay = 4
	elif values["profil"] != data["domyslny"] and (n is WorldEnvironment or n is Camera3D or n is Light3D or n is GeometryInstance3D):
		_pending.append(n)


func _process(_delta: float) -> void:
	if _scene_delay > 0:
		_scene_delay -= 1
		if _scene_delay == 0:
			_pending.clear()
			apply_all()
		return
	if _pending.is_empty():
		return
	for n in _pending:
		if is_instance_valid(n) and n.is_inside_tree():
			_node(n)
	_pending.clear()
