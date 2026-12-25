extends GutTest

## Materiały świata: każdy nieświecący ma mapę normalnych, rekwizyty mają mapy szorstkości z wilgocią,
## kałuże tylko na płaskim, budynki ze zużyciem mokną od deszczu. Postacie i pliki źródłowe są poza zakresem.

const DIRS := ["props", "structures", "landmarks", "farm", "caves", "vegetation", "wildlife", "rocks"]


func _world_files() -> Array[String]:
	var out: Array[String] = []
	for d: String in DIRS:
		for f in DirAccess.get_files_at("res://assets/models/" + d):
			# skały: glb nie ma materiału, nadaje go scena .tscn
			var ext := f.get_extension()
			if (d == "rocks" and ext == "tscn") or (d != "rocks" and ext in ["glb", "res"]):
				out.append("res://assets/models/%s/%s" % [d, f])
	return out


func _materials(path: String) -> Array[Material]:
	var out: Array[Material] = []
	var res: Resource = load(path)
	if res is Mesh:
		for i in (res as Mesh).get_surface_count():
			out.append((res as Mesh).surface_get_material(i))
	elif res is PackedScene:
		var n := (res as PackedScene).instantiate()
		var list := n.find_children("*", "MeshInstance3D", true, false)
		if n is MeshInstance3D:
			list.append(n)
		for mi: MeshInstance3D in list:
			for i in (mi.mesh.get_surface_count() if mi.mesh else 0):
				out.append(mi.get_active_material(i))
		n.free()
	return out


func _has_normal(m: Material) -> bool:
	if m is ShaderMaterial:
		var code := (m as ShaderMaterial).shader.code
		# efekty niecieniowane (portale, mgła) świecą same; mapa nic by nie zmieniła
		return code.contains("unshaded") or code.contains("NORMAL_MAP") or code.contains("normal_tex") \
				or (code.contains(": hint_normal") and code.contains("NORMAL = "))  # mapy nakładane triplanarnie
	var b := m as BaseMaterial3D
	if b.emission_enabled or b.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
		return true
	if b.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED and b.albedo_color.a < 0.99:
		return true
	return b.normal_enabled and b.normal_texture != null


func test_every_world_material_has_a_normal_map() -> void:
	var missing: Array[String] = []
	var checked := 0
	for path in _world_files():
		for m in _materials(path):
			if m == null:
				continue
			checked += 1
			if not _has_normal(m):
				missing.append("%s: %s" % [path.get_file(), m.resource_name])
	for f in DirAccess.get_files_at("res://scenes/world/pentagram/materials"):
		var m := load("res://scenes/world/pentagram/materials/" + f) as Material
		checked += 1
		if not _has_normal(m):
			missing.append("pentagram: " + f)
	assert_gt(float(checked), 150.0, "sprawdzone materiały (%d)" % checked)
	assert_eq(missing.size(), 0, "bez mapy normalnych:\n" + "\n".join(missing))


func test_prop_materials_keep_colour_and_get_wet_roughness() -> void:
	var m := StandardMaterial3D.new()
	m.resource_name = "farm_wood"
	m.albedo_color = Color(0.3, 0.2, 0.1)
	m.roughness = 0.9
	assert_true(WorldNormals.dress(m), "drewno dostaje mapy")
	assert_eq(m.albedo_color, Color(0.3, 0.2, 0.1), "kolor bez zmian")
	assert_true(m.roughness_texture != null and m.normal_texture != null, "mapy przypisane")
	assert_false(m.uv1_world_triplanar, "triplanar w układzie obiektu")
	var glow := StandardMaterial3D.new()
	glow.emission_enabled = true
	assert_false(WorldNormals.dress(glow), "świecące pomijane")
	assert_false(WorldNormals.moisten(glow), "świecące nie mokną")
	for cls: String in WorldNormals.CLASSES:
		for kind: String in ["normal", "rough"]:
			var tex := load(WorldNormals.DIR + cls + "_" + kind + ".png") as Texture2D
			assert_true(tex != null and tex.get_image().has_mipmaps(), "%s_%s z mipmapami" % [cls, kind])


func test_rain_on_buildings_and_no_gloss_on_slopes() -> void:
	var wear := FileAccess.get_file_as_string("res://shaders/building_wear.gdshader")
	assert_true(wear.contains("rain_wet") and wear.contains("sheltered"), "deszcz i suche miejsca pod okapem")
	var wet := FileAccess.get_file_as_string("res://shaders/wetness.gdshaderinc")
	assert_true(wet.contains("flatness"), "kałuże zależą od płaskości")


## Rekwizyty na dworze mokną od góry: płaski kolor zamienia się w shader z wilgocią zależną od normalnej.
func test_outdoor_props_get_directional_wetness() -> void:
	var m := StandardMaterial3D.new()
	m.resource_name = "farm_wood"
	m.albedo_color = Color(0.3, 0.2, 0.1)
	var s := WorldNormals.wet_prop(m)
	assert_not_null(s, "płaski kolor dostaje shader")
	assert_eq(s.get_shader_parameter("albedo_color"), Color(0.3, 0.2, 0.1), "kolor bez zmian")
	var found := 0
	for f in DirAccess.get_files_at("res://assets/models/farm"):
		if not f.ends_with(".glb"):
			continue
		for mat in _materials("res://assets/models/farm/" + f):
			if mat is ShaderMaterial and (mat as ShaderMaterial).shader.resource_path == WorldNormals.WET_PROP:
				found += 1
	assert_gt(float(found), 20.0, "powierzchnie farmy z shaderem wilgoci (%d)" % found)
