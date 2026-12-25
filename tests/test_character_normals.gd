extends GutTest

## 23.12: "normal maps on everything". Każda warstwa stroju przeciwników i mieszkańców ma niepłaską normalną,
## a każda siatka wariantu ma styczne (bez nich normalna nie działa).

## Minimalne średnie odchylenie nachylenia normalnej w kaflu (0 = płaska).
const MIN_RELIEF := 0.008
const SETS := [
	["res://data/materials/enemy_layers.json", "res://assets/textures/fabric/outfit_array_normal.png"],
	["res://data/materials/npc_layers.json", "res://assets/textures/npc/npc_array_normal.png"],
]
const GRID := 6


func _relief(img: Image) -> float:
	var sum := Vector2.ZERO
	var sq := 0.0
	var n := 0
	for y in range(0, img.get_height(), 2):
		for x in range(0, img.get_width(), 2):
			var c := img.get_pixel(x, y)
			var v := Vector2(c.r, c.g)
			sum += v
			sq += v.length_squared()
			n += 1
	return sqrt(maxf(0.0, sq / n - (sum / n).length_squared()))


func test_every_character_layer_has_relief() -> void:
	for set_: Array in SETS:
		var layers: Array = (JSON.parse_string(FileAccess.get_file_as_string(set_[0])) as Dictionary)["layers"]
		var sheet := Image.load_from_file(ProjectSettings.globalize_path(set_[1]))
		assert_not_null(sheet, set_[1])
		if sheet == null:
			continue
		var w := sheet.get_width() / GRID
		var h := sheet.get_height() / GRID
		for i in layers.size():
			var tile := sheet.get_region(Rect2i((i % GRID) * w, (i / GRID) * h, w, h))
			var relief := _relief(tile)
			assert_gt(relief, MIN_RELIEF, "%s: płaska normalna (%.4f)" % [layers[i]["name"], relief])


func _check_tangents(mesh: ArrayMesh, label: String) -> void:
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
		assert_eq(tangents.size(), verts.size() * 4, label + ": styczne")
		var material := mesh.surface_get_material(s) as ShaderMaterial
		assert_not_null(material.get_shader_parameter("normal_tex"), label + ": tablica normalnych w materiale")


func test_every_character_mesh_has_tangents_and_normal_array() -> void:
	for kind: StringName in [&"bandit", &"rogue", &"thug"]:
		for v in EnemyAppearance.variant_count(kind):
			_check_tangents(EnemyAppearance.composed(kind, v)[0], "%s/%d" % [kind, v])
	for id: String in NpcAppearance.ids():
		for v in NpcAppearance.variant_count(id):
			_check_tangents(NpcAppearance.composed(id, v)[0], "%s/%d" % [id, v])
