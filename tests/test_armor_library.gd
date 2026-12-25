extends GutTest

## Biblioteka metali i zbroi (proceduralna): komplet map, POT, bezszwowość, brak plastiku i bieli.

const PALETTE := "res://data/materials/armor_palette.json"
const KINDS := ["albedo", "normal", "roughness", "metallic"]


func _entries() -> Dictionary:
	return (JSON.parse_string(FileAccess.get_file_as_string(PALETTE)) as Dictionary)["tiles"]


func _image(path: String) -> Image:
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	img.convert(Image.FORMAT_RGB8)
	return img


func test_library_materials_have_maps() -> void:
	assert_eq(_entries().size(), ArmorMaterials.LIBRARY.size())
	for n in ArmorMaterials.LIBRARY:
		var m := ArmorMaterials.get_material(n)
		assert_not_null(m, n)
		if m == null:
			continue
		assert_not_null(m.albedo_texture, n + " albedo")
		assert_true(m.normal_enabled and m.normal_texture != null, n + " normal")
		assert_true(m.roughness_texture != null and m.metallic_texture != null, n + " roughness/metallic")
		assert_true(m.vertex_color_use_as_albedo, n + " kolor wierzchołków")
		var t := m.albedo_texture
		assert_eq(nearest_po2(t.get_width()), t.get_width(), n + " POT")


func test_tileable_and_no_plastic() -> void:
	for entry: Dictionary in _entries().values():
		for kind: String in KINDS:
			var img := _image("res://%s_%s.png" % [entry["texture_prefix"], kind])
			var w := img.get_width()
			var d := img.get_data()
			for columns in [true, false]:
				var seam := 0.0
				var inner := 0.0
				for i in w:
					for c in 3:
						var a := (i * w if columns else i) * 3 + c
						var b := (i * w + w - 1 if columns else (w - 1) * w + i) * 3 + c
						seam += absi(d[a] - d[b])
						for k in range(1, 8):
							var p := (i * w + k * w / 8 if columns else k * w / 8 * w + i) * 3 + c
							var q := p + (3 if columns else w * 3)
							inner += absi(d[p] - d[q]) / 7.0
				assert_lt(seam, maxf(inner * 1.6, w * 3 * 5.0), "%s %s szew" % [entry["material"], kind])
		var albedo := _image("res://%s_albedo.png" % entry["texture_prefix"])
		albedo.resize(64, 64, Image.INTERPOLATE_BILINEAR)
		var mean := Color(0, 0, 0)
		for y in 64:
			for x in 64:
				mean += albedo.get_pixel(x, y) / 4096.0
		assert_lt(mean.v, 0.62, entry["material"] + " nie prawie biały")
		assert_gt(mean.v, 0.08, entry["material"] + " nie czarna dziura")
		assert_lt(mean.s, 0.68, entry["material"] + " nienasycony")
