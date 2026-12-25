extends GutTest

## Materiały zamku (assets/textures/castle/build_castle_textures.py): komplet slotów, mapy, rozmiary, skala kafla,
## brak szwów i jasność w rozsądnym zakresie.

const DIR := "res://materials/castle/M_Castle_%s.tres"
const TEX := "res://assets/textures/castle/"
const SEAM_MAX := 0.09          # średnia różnica (0..1) między przeciwległymi krawędziami
const SEAM_VS_INNER := 1.8      # ...i najwyżej tyle razy typowa różnica sąsiednich linii

## slot: [rozmiar px, kafel w metrach (ZERO: układ 0..1), min. i maks. średnia jasność albedo]
const TILING := {
	"Ashlar": [Vector2i(1024, 1024), Vector2(3.2, 3.2), 0.25, 0.45], "AshlarInner": [Vector2i(1024, 1024), Vector2(3.2, 3.2), 0.28, 0.48],
	"Plaster": [Vector2i(1024, 1024), Vector2(3.2, 3.2), 0.38, 0.62], "Flagstone": [Vector2i(1024, 1024), Vector2(3.2, 3.2), 0.20, 0.42],
	"Cobble": [Vector2i(1024, 1024), Vector2(2.4, 2.4), 0.16, 0.36], "Planks": [Vector2i(1024, 1024), Vector2(2.4, 3.2), 0.16, 0.36],
	"Beam": [Vector2i(1024, 1024), Vector2(1.2, 2.4), 0.12, 0.32], "Rubble": [Vector2i(1024, 1024), Vector2(2.4, 2.4), 0.14, 0.34],
	"TileFloor": [Vector2i(1024, 1024), Vector2(2.0, 2.0), 0.14, 0.36], "Lead": [Vector2i(1024, 1024), Vector2(2.4, 2.4), 0.24, 0.46],
	"Slate": [Vector2i(1024, 1024), Vector2(2.0, 2.0), 0.20, 0.40], "Water": [Vector2i(1024, 1024), Vector2(3.0, 3.0), 0.02, 0.10],
	"LeadedGlass": [Vector2i(1024, 1024), Vector2(0.96, 0.96), 0.20, 0.50], "Iron": [Vector2i(512, 512), Vector2(0.8, 0.8), 0.15, 0.35],
	"Steel": [Vector2i(512, 512), Vector2(0.8, 0.8), 0.42, 0.66], "Gold": [Vector2i(512, 512), Vector2(0.5, 0.5), 0.26, 0.50],
	"Oak": [Vector2i(512, 512), Vector2(0.8, 1.6), 0.12, 0.30], "Cloth_Red": [Vector2i(512, 512), Vector2(0.6, 0.6), 0.10, 0.28],
	"Cloth_Blue": [Vector2i(512, 512), Vector2(0.6, 0.6), 0.12, 0.30], "Linen": [Vector2i(512, 512), Vector2(0.6, 0.6), 0.38, 0.62],
	"Leather": [Vector2i(512, 512), Vector2(0.32, 0.32), 0.12, 0.32], "Paper": [Vector2i(512, 512), Vector2(0.5, 0.5), 0.36, 0.60],
	"Bone": [Vector2i(512, 512), Vector2(0.3, 0.3), 0.36, 0.60], "Wax": [Vector2i(512, 512), Vector2(0.3, 0.3), 0.45, 0.70],
	"Marble": [Vector2i(512, 512), Vector2(1.0, 1.0), 0.40, 0.64], "Ember": [Vector2i(512, 512), Vector2(0.5, 0.5), 0.05, 0.30],
}
const FIXED := {
	"Flame": [Vector2i(512, 512), 0.02, 0.20], "Tapestry_A": [Vector2i(1024, 1024), 0.16, 0.40],
	"Tapestry_B": [Vector2i(1024, 1024), 0.20, 0.45], "Tapestry_C": [Vector2i(1024, 1024), 0.14, 0.36],
	"Banner": [Vector2i(512, 1024), 0.10, 0.32], "Carpet": [Vector2i(1024, 2048), 0.10, 0.32],
	"Rug": [Vector2i(1024, 1024), 0.12, 0.34], "StainedGlass": [Vector2i(512, 1024), 0.10, 0.35],
	"Map": [Vector2i(1024, 1024), 0.32, 0.60], "Books": [Vector2i(1024, 1024), 0.12, 0.34], "Arms": [Vector2i(1024, 1024), 0.20, 0.42],
}
## Brzegi, na których z projektu leży spoina (LR: lewy-prawy, TB: góra-dół). Ostra krawędź jest tam prawdziwa, więc
## zamiast porównania ze średnią sprawdzamy, że to naprawdę spoina: ciemna (w ołowiu: jasny wałek) i nie mocniejsza
## niż najmocniejsza linia wewnątrz. Na kaflach celowo uciętych reguła przepuściła 2 ze 192 (szew3.py, 23.12).
const JOINT_ON_EDGE := {"Ashlar": "TB", "AshlarInner": "TB", "Flagstone": "LR", "Planks": "LR", "TileFloor": "LR TB", "Lead": "LR", "Slate": "TB"}
const JOINT_DARK := 0.86        # jasność spoiny względem średniej albedo
const LEAD_ROLL_BRIGHT := 1.08
const TWO_SIDED := ["Tapestry_A", "Tapestry_B", "Tapestry_C", "Banner", "Cloth_Red", "Cloth_Blue", "Linen", "Paper", "Map", "Carpet", "Rug", "LeadedGlass"]


func _material(slot: String) -> StandardMaterial3D:
	return load(DIR % slot) as StandardMaterial3D


func _image(tex: Texture2D) -> Image:
	var img := Image.load_from_file(ProjectSettings.globalize_path(tex.resource_path))
	img.convert(Image.FORMAT_RGB8)
	return img


func _line_diff(data: PackedByteArray, w: int, h: int, a: int, b: int, columns: bool) -> float:
	var sum := 0
	var n := h if columns else w
	for i in range(0, n, 2):
		var pa := (i * w + a if columns else a * w + i) * 3
		var pb := (i * w + b if columns else b * w + i) * 3
		for c in 3:
			sum += absi(data[pa + c] - data[pb + c])
	return float(sum) / (n / 2 * 3 * 255.0)


func _all_slots() -> Array:
	return TILING.keys() + FIXED.keys()


func test_every_slot_has_material_with_maps() -> void:
	assert_eq(_all_slots().size(), 37)
	for slot: String in _all_slots():
		var m := _material(slot)
		assert_not_null(m, slot + ": brak materiału")
		if m == null:
			continue
		assert_eq(m.resource_name, "M_Castle_" + slot)
		assert_not_null(m.albedo_texture, slot + " albedo")
		assert_true(m.normal_enabled and m.normal_texture != null, slot + " normal")
		assert_not_null(m.roughness_texture, slot + " roughness")
		assert_true(m.vertex_color_use_as_albedo and not m.vertex_color_is_srgb, slot + ": kolory wierzchołków")
		assert_eq(m.texture_filter, BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC, slot + " filtr")
		assert_eq(m.cull_mode == BaseMaterial3D.CULL_DISABLED, slot in TWO_SIDED, slot + " dwustronność")
		for t: Texture2D in [m.albedo_texture, m.normal_texture, m.roughness_texture]:
			if t != null:
				assert_true(t.resource_path.begins_with(TEX), slot + ": tekstura spoza katalogu zamku")


func test_sizes_and_real_world_scale() -> void:
	for slot: String in _all_slots():
		var m := _material(slot)
		if m == null:
			assert_true(false, slot + ": brak materiału")
			continue
		var want: Vector2i = (TILING[slot] if TILING.has(slot) else FIXED[slot])[0]
		for t: Texture2D in [m.albedo_texture, m.normal_texture, m.roughness_texture]:
			assert_eq(Vector2i(t.get_width(), t.get_height()), want, slot)
		var uv := Vector3.ONE
		if TILING.has(slot):  # UV modelu: 1 jednostka = 2 m
			var tile: Vector2 = TILING[slot][1]
			uv = Vector3(2.0 / tile.x, 2.0 / tile.y, 1.0)
		assert_true((m.uv1_scale - uv).length() < 0.001, "%s uv1_scale %s, oczekiwane %s" % [slot, m.uv1_scale, uv])


func _line_mean(data: PackedByteArray, w: int, h: int, a: int, columns: bool) -> float:
	var sum := 0
	var n := h if columns else w
	for i in n:
		var p := (i * w + a if columns else a * w + i) * 3
		sum += data[p] + data[p + 1] + data[p + 2]
	return float(sum) / (n * 3 * 255.0)


func test_tileable_edges() -> void:
	for slot: String in TILING:
		var m := _material(slot)
		for t: Texture2D in [m.albedo_texture, m.normal_texture, m.roughness_texture]:
			var img := _image(t)
			var w := img.get_width()
			var h := img.get_height()
			var d := img.get_data()
			for columns: bool in [true, false]:
				var size := w if columns else h
				var axis := "LR" if columns else "TB"
				var seam := _line_diff(d, w, h, 0, size - 1, columns)
				var joint: bool = axis in String(JOINT_ON_EDGE.get(slot, ""))
				var inner := 0.0
				var strongest := 0.0
				var step := 1 if joint else size / 24
				var count := 0
				for k in range(step, size - 1, step):
					var v := _line_diff(d, w, h, k, k + 1, columns)
					inner += v
					strongest = maxf(strongest, v)
					count += 1
				inner /= count
				var msg := "%s %s seam=%.4f inner=%.4f max=%.4f" % [t.resource_path.get_file(), axis, seam, inner, strongest]
				if joint:
					assert_le(seam, strongest, msg)
				else:
					# Bardzo ziarniste mapy (żar) mają typową różnicę linii blisko progu, stąd inner * 1.1.
					assert_lt(seam, maxf(SEAM_MAX, inner * 1.1), msg)
					assert_lt(seam, maxf(inner * SEAM_VS_INNER, 0.02), msg)


func test_joints_lie_on_tile_edges() -> void:
	for slot: String in JOINT_ON_EDGE:
		var img := _image(_material(slot).albedo_texture)
		var w := img.get_width()
		var h := img.get_height()
		var d := img.get_data()
		for axis: String in String(JOINT_ON_EDGE[slot]).split(" "):
			var columns := axis == "LR"
			var size := w if columns else h
			var mean := 0.0
			for k in range(0, size, 8):
				mean += _line_mean(d, w, h, k, columns) / (size / 8)
			var darkest := INF
			for k: int in [0, 1, size - 2, size - 1]:
				darkest = minf(darkest, _line_mean(d, w, h, k, columns) / mean)
			if slot == "Lead":
				assert_gt(darkest, LEAD_ROLL_BRIGHT, "Lead: na brzegu kafla ma leżeć wałek")
			else:
				assert_lt(darkest, JOINT_DARK, "%s %s: na brzegu kafla ma leżeć spoina" % [slot, axis])


func test_mean_brightness() -> void:
	for slot: String in _all_slots():
		var d := _image(_material(slot).albedo_texture).get_data()
		var sum := 0.0
		var n := 0
		for i in range(0, d.size() - 2, 51):  # co 17. piksel
			sum += d[i] * 0.3 + d[i + 1] * 0.55 + d[i + 2] * 0.15
			n += 1
		var mean := sum / n / 255.0
		var row: Array = TILING[slot].slice(2) if TILING.has(slot) else FIXED[slot].slice(1)
		assert_true(mean >= row[0] and mean <= row[1], "%s jasność %.3f poza %.2f..%.2f" % [slot, mean, row[0], row[1]])


func test_special_slots() -> void:
	for slot: String in ["Flame", "Ember", "StainedGlass"]:
		var m := _material(slot)
		assert_true(m.emission_enabled and m.emission_texture != null and m.emission_energy_multiplier > 0.0, slot + " emisja")
	for slot: String in ["Iron", "Steel", "Gold", "Lead"]:
		assert_not_null(_material(slot).metallic_texture, slot + " metaliczność")
	var glass := _material("LeadedGlass")
	assert_eq(glass.transparency, BaseMaterial3D.TRANSPARENCY_ALPHA, "szyby przezroczyste")
	var img := Image.load_from_file(ProjectSettings.globalize_path(glass.albedo_texture.resource_path))
	var lo := 1.0
	var hi := 0.0
	for y in range(0, img.get_height(), 7):
		for x in range(0, img.get_width(), 7):
			var a := img.get_pixel(x, y).a
			lo = minf(lo, a)
			hi = maxf(hi, a)
	assert_lt(lo, 0.45, "szkło prześwituje")
	assert_gt(hi, 0.95, "ołów kryje")


func test_import_settings() -> void:
	for slot: String in _all_slots():
		var m := _material(slot)
		for t: Texture2D in [m.albedo_texture, m.normal_texture, m.roughness_texture]:
			var cfg := ConfigFile.new()
			assert_eq(cfg.load(t.resource_path + ".import"), OK, t.resource_path)
			assert_true(cfg.get_value("params", "mipmaps/generate", false), t.resource_path + " mipmapy")
			assert_eq(cfg.get_value("params", "compress/normal_map", 0), 1 if t == m.normal_texture else 2, t.resource_path + " tryb normalnej")
