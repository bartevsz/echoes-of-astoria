extends GutTest

## Tekstury ryb rzecznych (claude/ryby.md): komplet plików i rozmiary, import (normalna, mipmapy), zakres alfy
## na prawdziwych siatkach (ciało pełne, błony 0,55-0,85), brak pustki poza obrysem, jasność i cieniowanie ochronne.

const SIZES := {
	"pstrag": Vector2i(1024, 512),
	"lipien": Vector2i(1024, 512),
	"strzebla": Vector2i(512, 256),
}
const TEX := "res://assets/textures/wildlife/fish/%s_%s.png"
const MODEL := "res://assets/models/wildlife/fish/%s.glb"


func _image(id: String, kind: String) -> Image:
	return Image.load_from_file(ProjectSettings.globalize_path(TEX % [id, kind]))


func _luma(c: Color) -> float:
	return c.r * 0.299 + c.g * 0.587 + c.b * 0.114


## Tablice pierwszej powierzchni modelu albo pusta tablica, gdy modelu nie ma.
func _model_arrays(id: String) -> Array:
	if not ResourceLoader.exists(MODEL % id):
		return []
	var root := (load(MODEL % id) as PackedScene).instantiate()
	var found := root.find_children("*", "MeshInstance3D", true, false)
	var arrays: Array = []
	if not found.is_empty():
		arrays = (found[0] as MeshInstance3D).mesh.surface_get_arrays(0)
	root.free()
	return arrays


func test_files_sizes_and_mipmaps() -> void:
	for id: String in SIZES:
		for kind: String in ["albedo", "normal", "roughness"]:
			var path: String = TEX % [id, kind]
			assert_true(ResourceLoader.exists(path), "istnieje " + path)
			var t := load(path) as Texture2D
			assert_not_null(t, path)
			if t == null:
				continue
			assert_eq(Vector2i(t.get_size()), SIZES[id], path + " rozmiar")
			assert_true(t.get_image().has_mipmaps(), path + " mipmapy")


func test_normal_is_imported_as_normal_map() -> void:
	for id: String in SIZES:
		for kind: String in ["albedo", "normal", "roughness"]:
			var cfg := ConfigFile.new()
			assert_eq(cfg.load(TEX % [id, kind] + ".import"), OK, id + " " + kind + " import")
			assert_eq(int(cfg.get_value("params", "compress/normal_map", 0)) == 1, kind == "normal", id + " " + kind)
			assert_true(bool(cfg.get_value("params", "mipmaps/generate", false)), id + " " + kind + " mipmapy w imporcie")


func test_normals_are_unit_and_face_out() -> void:
	for id: String in SIZES:
		var img := _image(id, "normal")
		var worst := 0.0
		var min_z := 1.0
		for y in range(0, img.get_height(), 4):
			for x in range(0, img.get_width(), 4):
				var n := _normal_at(img, x, y)
				worst = maxf(worst, absf(n.length() - 1.0))
				min_z = minf(min_z, n.z)
		assert_lt(worst, 0.02, id + " długość normalnej")
		assert_gt(min_z, 0.1, id + " normalna na zewnątrz")
		# łuski na boku: udział tekseli nachylonych o ponad 3 stopnie, niezależnie od rozmiaru obrazu
		var tilted := 0
		var all := 0
		for y in range(int(img.get_height() * 0.36), int(img.get_height() * 0.64)):
			for x in range(int(img.get_width() * 0.27), int(img.get_width() * 0.60)):
				tilted += int(_normal_at(img, x, y).z < 0.9986)
				all += 1
		assert_gt(float(tilted) / all, 0.2, id + " relief łusek")


func _normal_at(img: Image, x: int, y: int) -> Vector3:
	var c := img.get_pixel(x, y)
	return Vector3(c.r, c.g, c.b) * 2.0 - Vector3.ONE


func test_alpha_on_real_mesh() -> void:
	for id: String in SIZES:
		var a := _model_arrays(id)
		assert_false(a.is_empty(), "model " + id)
		if a.is_empty():
			continue
		var img := _image(id, "albedo")
		var uv: PackedVector2Array = a[Mesh.ARRAY_TEX_UV]
		var col: PackedColorArray = a[Mesh.ARRAY_COLOR]
		var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
		var body_min := 1.0
		var fin_min := 1.0
		var fin_sum := 0.0
		var fins := 0
		for t in range(0, idx.size(), 3):
			var fin := col[idx[t]].g > 0.5
			# próbki w środku trójkąta i przy wierzchołkach
			for w: Vector3 in [Vector3(1, 1, 1) / 3.0, Vector3(0.9, 0.05, 0.05), Vector3(0.05, 0.9, 0.05), Vector3(0.05, 0.05, 0.9)]:
				var p := uv[idx[t]] * w.x + uv[idx[t + 1]] * w.y + uv[idx[t + 2]] * w.z
				var alpha := img.get_pixel(clampi(int(p.x * img.get_width()), 0, img.get_width() - 1),
						clampi(int(p.y * img.get_height()), 0, img.get_height() - 1)).a
				if fin:
					fin_min = minf(fin_min, alpha)
					fin_sum += alpha
					fins += 1
				else:
					body_min = minf(body_min, alpha)
		assert_gt(body_min, 0.99, id + " ciało nieprzezroczyste")
		assert_ge(fin_min, 0.54, id + " błony nie znikają")
		assert_gt(float(fins), 0.0, id + " są błony")
		assert_lt(fin_sum / maxf(fins, 1.0), 0.90, id + " błony prześwitują")


func test_no_holes_in_mipmaps() -> void:
	for id: String in SIZES:
		var img := _image(id, "albedo")
		var low := 1.0
		for y in img.get_height():
			for x in img.get_width():
				low = minf(low, img.get_pixel(x, y).a)
		assert_ge(low, 0.54, id + " żadnej pustki poza obrysem")
		img.generate_mipmaps()
		var lv := 4
		var w := img.get_width() >> lv
		var h := img.get_height() >> lv
		var data := img.get_data()
		var start := img.get_mipmap_offset(lv)
		# linia grzbietu przed płetwą i linia brzucha: rzadkie mipmapy zostają pełne
		for p: Vector2 in [Vector2(0.15, 0.36), Vector2(0.22, 0.34), Vector2(0.38, 0.68)]:
			var i := start + (int(p.y * h) * w + int(p.x * w)) * 4 + 3
			assert_gt(data[i] / 255.0, 0.95, "%s mipmapa %d w %s" % [id, lv, p])


func test_brightness_and_countershading() -> void:
	for id: String in SIZES:
		var img := _image(id, "albedo")
		var w := img.get_width()
		var h := img.get_height()
		var sum := Vector3.ZERO
		var n := 0
		var back := 0.0
		var belly := 0.0
		var m := 0
		for x in range(int(w * 0.25), int(w * 0.40), 2):
			for y in range(int(h * 0.34), int(h * 0.66), 2):
				var c := img.get_pixel(x, y)
				sum += Vector3(c.r, c.g, c.b)
				n += 1
			for k in 6:
				back += _luma(img.get_pixel(x, int(h * (0.33 + 0.01 * k))))
				belly += _luma(img.get_pixel(x, int(h * (0.63 + 0.005 * k))))
				m += 1
		sum /= n
		var mean := Color(sum.x, sum.y, sum.z)
		assert_true(_luma(mean) > 0.30 and _luma(mean) < 0.60, "%s średnia jasność %.3f" % [id, _luma(mean)])
		assert_lt(mean.s, 0.62, "%s stonowane nasycenie %.3f" % [id, mean.s])
		assert_gt(belly / m, back / m * 1.8, "%s jasny brzuch %.2f, ciemny grzbiet %.2f" % [id, belly / m, back / m])


func test_eye_sits_where_the_mesh_has_it() -> void:
	# środek źrenicy z generatora modeli; tam ma być czerń, a wokół jaśniejsza tęczówka
	var eyes := {"pstrag": Vector3(0.080, 0.013, 0.0165), "lipien": Vector3(0.066, 0.011, 0.0165), "strzebla": Vector3(0.080, 0.014, 0.024)}
	for id: String in eyes:
		var e: Vector3 = eyes[id]
		var img := _image(id, "albedo")
		var at := func(dx: float, dy: float) -> float:
			return _luma(img.get_pixel(int((e.x + dx) * img.get_width()), int((0.5 - (e.y + dy) * 2.0) * img.get_height())))
		assert_lt(at.call(0.0, 0.0), 0.08, id + " czarna źrenica")
		assert_gt(at.call(e.z * 0.78, -e.z * 0.1), 0.25, id + " złota tęczówka")


func test_materials() -> void:
	for id: String in SIZES:
		var m := load("res://materials/wildlife/M_Fish_%s.tres" % id) as StandardMaterial3D
		assert_not_null(m, "M_Fish_" + id)
		if m == null:
			continue
		assert_true(m.albedo_texture != null and m.roughness_texture != null, id + " mapy")
		assert_true(m.normal_enabled and m.normal_texture != null, id + " normalna")
		assert_eq(m.cull_mode, BaseMaterial3D.CULL_DISABLED, id + " płetwy z obu stron")
		assert_false(m.vertex_color_use_as_albedo, id + " kolor wierzchołka nie barwi")
		# mieszanie alfy przeniosłoby rybę do kolejki wody
		assert_eq(m.transparency, BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR, id + " wycinanie alfy")
