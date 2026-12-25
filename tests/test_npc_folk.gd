extends GutTest

## Nowe postacie (data/npc_villagers.json "folk"): każda ma model, warianty w jednej powierzchni, własną twarz,
## komplet warstw tekstur, limit trójkątów, wiarygodny wzrost i istniejące klipy w propozycji rozmieszczenia.

const PLACEMENT := "res://data/npc_folk_placement.json"
const MAX_TRIS := 18000
const MAX_TRIS_KNIGHT := 19500
const KNIGHTS := ["torsten", "hyn", "vit"]
const PART_HEAD := 1
const PART_HEADGEAR := 2
const GROUPS := ["zamek", "las", "pola", "klasztor"]


func _layers() -> Array:
	var parsed: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(NpcAppearance.FOLK_LAYERS_PATH))
	return parsed["layers"]


func test_folk_is_a_separate_list_and_covers_all_groups() -> void:
	assert_eq(NpcAppearance.ids().size(), 9, "mieszkańcy bez zmian")
	assert_true(NpcAppearance.folk_ids().size() >= 16, "%d nowych postaci" % NpcAppearance.folk_ids().size())
	var groups := {}
	for id: String in NpcAppearance.folk_ids():
		assert_false(id in NpcAppearance.ids(), "%s: klucz nie dubluje mieszkańca" % id)
		var group := String(NpcAppearance.config(id).get("group", ""))
		assert_true(group in GROUPS, "%s: grupa %s" % [id, group])
		groups[group] = int(groups.get(group, 0)) + 1
		assert_ge(float(NpcAppearance.variant_count(id)), 2.0, "%s: dwa warianty" % id)
	assert_eq(groups.size(), GROUPS.size(), "każda grupa obsadzona")


func test_every_model_variant_layers_triangles_height() -> void:
	var layers := _layers()
	var parsed: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(NpcAppearance.FOLK_LAYERS_PATH))
	var names := {}
	for l: Dictionary in layers:
		names[String(l["name"])] = true
	var mat := load(NpcAppearance.FOLK_OUTFIT_MATERIAL) as ShaderMaterial
	var albedo := mat.get_shader_parameter("albedo_tex") as TextureLayered
	assert_not_null(albedo, "tablica albedo")
	assert_ge(float(albedo.get_layers()), float(layers.size()), "tablica mieści wszystkie warstwy")
	for id: String in NpcAppearance.folk_ids():
		var path := String(NpcAppearance.config(id)["model"])
		assert_true(ResourceLoader.exists(path), "%s: model" % id)
		if not ResourceLoader.exists(path):
			continue
		# Żaden slot modelu nie może spaść na warstwę zastępczą.
		var parts := NpcAppearance.parts_of(id)
		for node: String in parts:
			var source := parts[node][0] as Mesh
			for s in source.get_surface_count():
				var slot := source.surface_get_material(s).resource_name
				assert_true(names.has(slot) or slot == NpcAppearance.HERALD_SLOT, "%s: slot %s ma warstwę" % [id, slot])
		assert_lt(Color(String(parsed["skin"][id])).get_luminance(), 0.8, "%s: skóra nie jest biała" % id)
		for v in NpcAppearance.variant_count(id):
			var m := NpcAppearance.composed(id, v)
			assert_eq(m.size(), 2, "%s/%d: strój" % [id, v])
			if m.is_empty():
				continue
			var mesh := m[0] as ArrayMesh
			assert_eq(mesh.get_surface_count(), 1, "%s/%d: jedna powierzchnia" % [id, v])
			var arrays := mesh.surface_get_arrays(0)
			var tris := (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
			var limit := MAX_TRIS_KNIGHT if id in KNIGHTS else MAX_TRIS
			assert_true(tris >= 6000 and tris <= limit, "%s/%d: %d trójkątów (limit %d)" % [id, v, tris, limit])
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
			var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
			assert_eq(tangents.size(), verts.size() * 4, "%s/%d: styczne" % [id, v])
			var used := {}
			var crown := 0.0
			for i in verts.size():
				used[int(round(uv2[i].y))] = true
				if int(uv2[i].x * 8.0) == PART_HEAD:
					crown = maxf(crown, verts[i].y)
			var height := crown * float(NpcAppearance.config(id)["height"])
			assert_true(height > 1.48 and height < 1.95, "%s/%d: czubek głowy %.2f m" % [id, v, height])
			var slots := []
			for layer: int in used:
				assert_true(layer >= 0 and layer < layers.size(), "%s: warstwa %d" % [id, layer])
				slots.append(String(layers[layer]["name"]))
			assert_true("M_Face_" + id in slots, "%s/%d: własna twarz" % [id, v])


func test_names_from_author_and_heraldry_variants() -> void:
	var expected := ["Torsten", "Hyn", "Vít", "Alstr", "Hajib", "Sigrid", "Knut", "Matr", "Radek", "Biela", "Sven",
			"Leif", "Vojt", "Haldor", "Einar", "Prokop", "Ulf"]
	var names := []
	for id: String in NpcAppearance.folk_ids():
		names.append(String(NpcAppearance.config(id)["name"]))
	for n: String in expected:
		assert_true(n in names, "imię %s" % n)
	var fields: Dictionary = NpcAppearance.data()["heraldry_fields"]
	var layers := _layers()
	var layer_names := []
	for l: Dictionary in layers:
		layer_names.append(String(l["name"]))
	assert_eq(fields.size(), 6, "sześć odmian godła")
	for variant: String in fields:
		assert_true("M_Herb_" + variant in layer_names, "warstwa godła %s" % variant)
		assert_true(ResourceLoader.exists("res://assets/models/heraldry/shield_%s.tscn" % variant), "tarcza " + variant)
		assert_true(ResourceLoader.exists("res://assets/models/heraldry/banner_%s.tscn" % variant), "chorągiew " + variant)
	for id: String in NpcAppearance.folk_ids():
		var arms := String(NpcAppearance.config(id).get("heraldry", ""))
		if arms.is_empty():
			continue
		assert_true(fields.has(arms), "%s: odmiana %s" % [id, arms])
		var m := NpcAppearance.composed(id, 0)
		if m.is_empty():
			continue
		var uv2: PackedVector2Array = (m[0] as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_TEX_UV2]
		var wanted := layer_names.find("M_Herb_" + arms)
		var found := false
		for i in uv2.size():
			found = found or int(round(uv2[i].y)) == wanted
		assert_true(found, "%s: nosi znak %s" % [id, arms])


func test_dress_scales_rig_and_placement_uses_existing_clips() -> void:
	var model := load(NpcMarker.RIG_PATH) as PackedScene
	var rig := model.instantiate() as Node3D
	tree.root.add_child(rig)
	assert_not_null(NpcAppearance.dress(rig, "leif", 0), "strój na rigu")
	assert_almost_eq(rig.scale.y, float(NpcAppearance.config("leif")["height"]), 0.001, "wzrost")
	var anim := rig.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PLACEMENT))
	var placed := {}
	for m: Dictionary in data["markers"]:
		var id := String(m["villager"])
		assert_true(NpcAppearance.is_folk(id), "%s: znana postać" % id)
		placed[id] = true
		assert_lt(float(m["variant"]), float(NpcAppearance.variant_count(id)), "%s: wariant" % id)
		assert_false(String(m.get("reason", "")).is_empty(), "%s: powód miejsca" % id)
		for clip: String in m["clips"]:
			assert_true(anim.has_animation(clip), "%s: klip %s" % [id, clip])
	assert_eq(placed.size(), NpcAppearance.folk_ids().size(), "każda postać ma miejsce")
	rig.queue_free()
	await tree.process_frame
