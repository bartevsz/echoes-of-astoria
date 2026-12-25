extends GutTest

## Testy nowych lokacji wyspy (M-01..M-12, Z-01..Z-06, J-01..J-30): dane, położenie na lądzie, odstępy,
## rzeźba terenu (płaskie miasta, zamki na wzniesieniach), zabudowa i roślinność (WorldDressing),
## mapa w grze (WorldMapOverlay), woda oraz start sceny świata z Terrain3D bez błędów.

const PAD := {"city": 34.0, "town": 24.0, "castle": 26.0, "cave": 10.0}
const MIN_DISTANCE_M: float = 20.0


## Zbiera błędy silnika i skryptów podczas testu sceny.
class ErrorCollector:
	extends Logger
	var errors: Array[String] = []

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _script_backtrace: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_WARNING:
			return
		var msg := "%s (%s:%d %s)" % [rationale if not rationale.is_empty() else code, file, line, function]
		# Terrain3D w trybie headless nie ma aktywnej kamery przy starcie — to nie błąd gry.
		if msg.contains("_grab_camera"):
			return
		errors.append(msg)

	func _log_message(_message: String, _error: bool) -> void:
		pass


func _data() -> TerrainData:
	var data := TerrainData.new()
	data.load_from_disk()
	return data


func _water_image() -> Image:
	var tex := load("res://data/terrain/terra_incognita_water.png") as Texture2D
	var img := tex.get_image()
	if img.is_compressed():
		img.decompress()
	return img


func test_all_48_codes_with_types() -> void:
	var data := _data()
	assert_eq(data.locations.size(), 48, "48 lokacji")
	var counts := {"town": 0, "castle": 0, "cave": 0}
	for loc: Dictionary in data.locations:
		counts[String(loc["type"])] = int(counts.get(String(loc["type"]), 0)) + 1
		assert_false(loc.has("name"), "lokacja %s bez nazwy (tylko kod)" % loc["code"])
	assert_eq(counts["town"], 12, "12 miast/miasteczek")
	assert_eq(counts["castle"], 6, "6 zamków")
	assert_eq(counts["cave"], 30, "30 jaskiń")
	for i in range(1, 13):
		assert_false(data.find_location("M-%02d" % i).is_empty(), "jest M-%02d" % i)
	for i in range(1, 7):
		assert_eq(String(data.find_location("Z-%02d" % i).get("type", "")), "castle", "Z-%02d to zamek" % i)
	for i in range(1, 31):
		var cave := data.find_location("J-%02d" % i)
		assert_eq(String(cave.get("type", "")), "cave", "J-%02d to jaskinia" % i)
		assert_true(cave.has("facing_deg"), "J-%02d ma kierunek wylotu" % i)


func test_locations_on_land_not_in_water() -> void:
	var data := _data()
	var water := _water_image()
	for loc: Dictionary in data.locations:
		var pos := data.location_world_position(loc)
		assert_gt(data.height_at_world(pos.x, pos.z), 1.0, "%s nad poziomem wody" % loc["code"])
		var u := pos.x / data.world_size_x + 0.5
		var v := pos.z / data.world_size_z + 0.5
		var w := water.get_pixel(int(u * float(water.get_width() - 1)), int(v * float(water.get_height() - 1))).r
		assert_lt(w, 0.3, "%s nie leży w wodzie" % loc["code"])


func test_minimum_spacing_between_locations() -> void:
	var data := _data()
	var pts: Array[Vector2] = []
	for loc: Dictionary in data.locations:
		var p := data.location_world_position(loc)
		pts.append(Vector2(p.x, p.z))
	var min_d := INF
	for i in range(pts.size()):
		for j in range(i + 1, pts.size()):
			min_d = minf(min_d, pts[i].distance_to(pts[j]))
	assert_gt(min_d, MIN_DISTANCE_M, "najmniejszy odstęp między lokacjami > %.0f m" % MIN_DISTANCE_M)


func test_towns_flat_and_castles_raised() -> void:
	var data := _data()
	for loc: Dictionary in data.locations:
		var c := data.location_world_position(loc)
		var r: float = PAD[String(loc["size"])]
		if String(loc["type"]) == "town":
			var lo := INF
			var hi := -INF
			for k in range(16):
				var a := TAU * float(k) / 16.0
				for f: float in [0.0, 0.3, 0.6]:
					var h := data.height_at_world(c.x + cos(a) * r * f, c.z + sin(a) * r * f)
					lo = minf(lo, h)
					hi = maxf(hi, h)
			assert_lt(hi - lo, 3.0, "%s płaskie (różnica %.2f m)" % [loc["code"], hi - lo])
		elif String(loc["type"]) == "castle":
			var ring := 0.0
			for k in range(16):
				var a := TAU * float(k) / 16.0
				ring += data.height_at_world(c.x + cos(a) * r * 3.0, c.z + sin(a) * r * 3.0)
			ring /= 16.0
			var top := data.height_at_world(c.x, c.z)
			assert_gt(top - ring, 3.0, "%s wyżej niż otoczenie (%.1f m)" % [loc["code"], top - ring])


func test_dressing_markers_vegetation_and_town_pads_clear() -> void:
	var terrain := TerraIncognitaTerrain.new()
	tree.root.add_child(terrain)
	await tree.physics_frame
	var dressing := terrain.dressing
	assert_not_null(dressing, "WorldDressing zbudowany")
	if dressing == null:
		terrain.queue_free()
		return
	var markers := dressing.location_markers()
	assert_eq(markers.size(), 48, "48 znaczników w grupie location")
	var codes := {}
	for m: Node in markers:
		codes[String(m.get_meta("code", ""))] = true
		assert_true(m.has_meta("type") and m.has_meta("size"), "znacznik %s ma meta type/size" % m.name)
		var label := m.get_node_or_null("Code") as Label3D
		assert_true(label != null and label.text == String(m.get_meta("code")), "Label3D %s pokazuje tylko kod" % m.name)
	assert_eq(codes.size(), 48, "kody znaczników unikalne")
	assert_gt(float(dressing.total_instances()), 0.0, "roślinność i skały > 0")
	assert_gt(float(int(dressing.instance_counts.get("conifer", 0)) + int(dressing.instance_counts.get("deciduous", 0))), 0.0, "są drzewa")
	# Żadne drzewo na placu miasta/miasteczka.
	var trees := dressing.tree_positions()
	var bad := 0
	for loc: Dictionary in terrain.data.locations:
		if String(loc["type"]) != "town":
			continue
		var c := terrain.data.location_world_position(loc)
		var r: float = PAD[String(loc["size"])]
		for t: Vector3 in trees:
			if Vector2(t.x, t.z).distance_to(Vector2(c.x, c.z)) < r:
				bad += 1
	assert_eq(bad, 0, "brak drzew na placach miast")
	# Budynki i mury mają kolizję.
	var town_body := dressing.locations_root.get_node("M-03/Body") as StaticBody3D
	assert_gt(float(town_body.get_child_count()), 11.0, "miasto M-03 ma 12+ domów z kolizją")
	terrain.queue_free()
	await tree.process_frame


func test_map_overlay_has_48_icons() -> void:
	var packed := load("res://scenes/ui/world_map_overlay.tscn") as PackedScene
	var overlay := packed.instantiate() as WorldMapOverlay
	tree.root.add_child(overlay)
	await tree.process_frame
	assert_eq(overlay.icon_count(), 48, "48 ikon na mapie")
	assert_eq(overlay.labels.size(), 48, "48 kodów na mapie")
	assert_true(InputMap.has_action("mapa"), "akcja „mapa” istnieje")
	assert_false(overlay.visible, "mapa domyślnie zamknięta")
	# Etykiety kodów nie nachodzą na siebie.
	var overlaps := 0
	for i in range(overlay.labels.size()):
		var a := Rect2(overlay.labels[i].position, overlay.labels[i].get_minimum_size())
		for j in range(i + 1, overlay.labels.size()):
			if a.grow(-1.0).intersects(Rect2(overlay.labels[j].position, overlay.labels[j].get_minimum_size()).grow(-1.0)):
				overlaps += 1
	assert_eq(overlaps, 0, "etykiety nie nachodzą na siebie")
	overlay.queue_free()
	await tree.process_frame


func test_world_scene_starts_with_terrain3d_and_water_without_errors() -> void:
	var collector := ErrorCollector.new()
	OS.add_logger(collector)
	var packed := load("res://scenes/world/start_region.tscn") as PackedScene
	var world := packed.instantiate() as TerraIncognitaWorld
	tree.root.add_child(world)
	for _i in range(5):
		await tree.physics_frame
	OS.remove_logger(collector)
	var terrain := world.terrain
	assert_not_null(terrain.terrain3d, "scena używa Terrain3D")
	if terrain.terrain3d != null:
		assert_not_null(terrain.terrain3d.get("material"), "Terrain3D.material != null")
		assert_not_null(terrain.terrain3d.get("assets"), "Terrain3D.assets != null")
	assert_eq(collector.errors.size(), 0, "brak błędów przy starcie sceny: %s" % str(collector.errors))
	# Woda: widoczna, półprzezroczysta, inna niż piasek, gładka.
	var water := terrain.water_instance
	assert_true(water != null and water.visible, "woda istnieje i jest widoczna")
	if water != null:
		var info := _water_material_info(water)
		assert_lt(float(info["alpha"]), 1.0, "woda ma alfa < 1")
		assert_lt(float(info["roughness"]), 0.3, "szorstkość wody < 0,3")
		var sand := Color(0.76, 0.68, 0.5)
		var col: Color = info["color"]
		assert_gt(Vector3(col.r - sand.r, col.g - sand.g, col.b - sand.b).length(), 0.25, "kolor wody różny od piasku")
		assert_true(col.b >= col.r, "woda niebiesko-zielona")
	var overlay := world.get_node_or_null("WorldMapOverlay") as WorldMapOverlay
	assert_not_null(overlay, "mapa w scenie świata")
	world.queue_free()
	await tree.process_frame


## Kolor (z alfą) i szorstkość materiału wody — StandardMaterial3D lub ShaderMaterial (parametry kolorów/roughness).
func _water_material_info(water: MeshInstance3D) -> Dictionary:
	var mat: Material = water.material_override
	if mat == null and water.mesh != null:
		mat = water.mesh.surface_get_material(0)
	var info := {"alpha": 1.0, "roughness": 1.0, "color": Color.WHITE}
	if mat is BaseMaterial3D:
		var bm := mat as BaseMaterial3D
		info["alpha"] = bm.albedo_color.a if bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED else 1.0
		info["roughness"] = bm.roughness
		info["color"] = bm.albedo_color
	elif mat is ShaderMaterial:
		var sm := mat as ShaderMaterial
		var found_color := false
		for u: Dictionary in sm.shader.get_shader_uniform_list():
			var uname := String(u["name"])
			var val: Variant = sm.get_shader_parameter(uname)
			if val == null:
				val = RenderingServer.shader_get_parameter_default(sm.shader.get_rid(), uname)
			if val is Color and not found_color and (uname.contains("color") or uname.contains("albedo")):
				info["color"] = val
				info["alpha"] = (val as Color).a
				found_color = true
			elif (val is float or val is int) and uname.contains("rough"):
				info["roughness"] = float(val)
	return info
