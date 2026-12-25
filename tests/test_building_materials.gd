extends GutTest

## Biblioteka materiałów budynków: 15 materiałów z albedo/normal/roughness, tekstury POT, brak szwów,
## średni kolor zgodny z kaflem arkusza.

const PALETTE := "res://data/materials/building_palette.json"
const SHEET := "res://assets/concepts/tekstury_budynkow_arkusz.png"
const SEAM_MAX := 0.09          # średnia różnica RGB (0..1) między przeciwległymi krawędziami
const SEAM_VS_INNER := 1.8      # ...i najwyżej tyle razy typowa różnica sąsiednich rzędów
const COLOR_TOL := 0.04         # różnica średniego koloru na kanał (0..1)


func _image(path: String) -> Image:
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	img.convert(Image.FORMAT_RGB8)
	return img


func _entries() -> Dictionary:
	return (JSON.parse_string(FileAccess.get_file_as_string(PALETTE)) as Dictionary)["tiles"]


func _sheet_path() -> String:
	return SHEET


func _expected_colour_checks() -> int:
	return 15


func _line_diff(data: PackedByteArray, w: int, h: int, a: int, b: int, columns: bool) -> float:
	var sum := 0
	var n := h if columns else w
	for i in n:
		var pa := (i * w + a if columns else a * w + i) * 3
		var pb := (i * w + b if columns else b * w + i) * 3
		for c in 3:
			sum += absi(data[pa + c] - data[pb + c])
	return float(sum) / (n * 3 * 255.0)


func test_fifteen_materials_have_maps() -> void:
	assert_eq(BuildingMaterials.LIBRARY.size(), 15)
	for n in BuildingMaterials.LIBRARY:
		var m := BuildingMaterials.get_material(n) as StandardMaterial3D
		assert_not_null(m, n)
		if m == null:
			continue
		assert_not_null(m.albedo_texture, n + " albedo")
		assert_true(m.normal_enabled and m.normal_texture != null, n + " normal")
		assert_not_null(m.roughness_texture, n + " roughness")
		var tri := BuildingMaterials.get_material(n, false, true) as StandardMaterial3D
		assert_true(tri != null and tri.uv1_triplanar, n + " triplanar")
		var worn := BuildingMaterials.get_material(n, true) as ShaderMaterial
		assert_true(worn != null and worn.shader != null and worn.get_shader_parameter("albedo_tex") != null, n + " worn")


func test_textures_are_power_of_two() -> void:
	for entry in _entries().values():
		for kind in ["albedo", "normal", "roughness"]:
			var t := load("res://%s_%s.png" % [entry["texture_prefix"], kind]) as Texture2D
			assert_not_null(t, entry["material"] + " " + kind)
			if t != null:
				assert_eq(nearest_po2(t.get_width()), t.get_width(), entry["material"] + " width")
				assert_eq(nearest_po2(t.get_height()), t.get_height(), entry["material"] + " height")


func test_tileable_edges() -> void:
	for entry in _entries().values():
		if entry["material"] == "M_Door_Oak_Panel":
			continue  # pojedyncze skrzydło drzwi, z założenia nie kafelkowane
		for kind in ["albedo", "normal", "roughness"]:
			var img := _image("res://%s_%s.png" % [entry["texture_prefix"], kind])
			var w := img.get_width()
			var h := img.get_height()
			var d := img.get_data()
			for columns in [true, false]:
				var size := w if columns else h
				var seam := _line_diff(d, w, h, 0, size - 1, columns)
				var inner := 0.0
				for k in range(1, 32):
					inner += _line_diff(d, w, h, k * size / 32, k * size / 32 + 1, columns) / 31.0
				var msg := "%s %s %s seam=%.4f inner=%.4f" % [entry["material"], kind, "LR" if columns else "TB", seam, inner]
				assert_lt(seam, SEAM_MAX, msg)
				assert_lt(seam, maxf(inner * SEAM_VS_INNER, 0.02), msg)


func _mean(img: Image) -> Vector3:
	var d := img.get_data()
	var s := Vector3.ZERO
	for i in range(0, d.size(), 3):
		s += Vector3(d[i], d[i + 1], d[i + 2])
	return s / (d.size() / 3) / 255.0


func test_mean_colour_matches_sheet() -> void:
	var sheet := _image(_sheet_path())
	var checked := 0
	for entry in _entries().values():
		if not entry.has("tile_rect_px"):
			continue
		# Kafel 11: tekstura to same deski z okuciami (bez ciemnej ościeżnicy i kołatki), więc wzorcem jest ten wycinek.
		var r: Array = entry["source_crop_px" if entry["material"] == "M_Door_Oak" else "tile_rect_px"]
		var ref := _mean(sheet.get_region(Rect2i(r[0], r[1], r[2], r[3])))
		var got := _mean(_image("res://%s_albedo.png" % entry["texture_prefix"]))
		var diff := (got - ref).abs()
		assert_lt(maxf(diff.x, maxf(diff.y, diff.z)), COLOR_TOL, "%s got %s sheet %s" % [entry["material"], got, ref])
		assert_eq((entry["colors"] as Array).size(), 8, entry["material"] + " palette")
		checked += 1
	assert_eq(checked, _expected_colour_checks())


func test_apply_to_swaps_model_slots() -> void:
	var src := StandardMaterial3D.new()
	src.resource_name = "M_Wall_PlasterStone"
	var mesh := BoxMesh.new()
	mesh.material = src
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	assert_eq(BuildingMaterials.apply_to(mi), 1)
	assert_eq(mi.get_surface_override_material(0), BuildingMaterials.get_material("M_Wall_CrumblingPlaster"))
	mi.free()
