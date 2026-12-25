@tool
class_name NpcAppearance
extends RefCounted

## Wygląd nazwanych mieszkańców (assets/concepts/npc_twarze.png): siatki z assets/models/npc/*.glb
## (assets/blender/generate_npc_villagers.py) na tym samym szkielecie co manekin, sklejane w jedną powierzchnię
## tym samym potokiem co przeciwnicy (EnemyAppearance.compose). Dane: data/npc_villagers.json.
## Postacie z klucza "folk": assets/blender/generate_npc_folk.py, imiona robocze TODO(blocker: B278).

const DATA_PATH := "res://data/npc_villagers.json"
const LAYERS_PATH := "res://data/materials/npc_layers.json"
const OUTFIT_MATERIAL := "res://materials/npc/M_NpcOutfit.tres"
## Nowe postacie (klucz "folk"): własna tablica tekstur, bo warstwy mieszkańców są zajęte.
const FOLK_LAYERS_PATH := "res://data/materials/npc_folk_layers.json"
const FOLK_OUTFIT_MATERIAL := "res://materials/npc/M_NpcFolk.tres"
const BODY_NODE := "NpcBody"
## Naszywka z godłem w modelu: warstwa M_Herb_<odmiana> wg pola "heraldry" postaci. TODO(blocker: B280)
const HERALD_SLOT := "M_Herb"
const HERALD_FIELD_SLOT := "M_HerbField"
## Druga połowa pola (godło dzielone) jest w siatce oznaczona częścią ciała CAPE (UV2.x = (4 + 0.5) / 8).
const HERALD_SECOND_PART := 4

static var _data: Dictionary = {}
static var _layers: Dictionary = {}
static var _folk_layers: Dictionary = {}
static var _cache: Dictionary = {}


static func data() -> Dictionary:
	if _data.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
		_data = parsed if parsed is Dictionary else {}
	return _data


static func ids() -> Array:
	return (data().get("villagers", {}) as Dictionary).keys()


static func folk_ids() -> Array:
	return (data().get("folk", {}) as Dictionary).keys()


static func is_folk(id: String) -> bool:
	return (data().get("folk", {}) as Dictionary).has(id)


static func config(id: String) -> Dictionary:
	var section := "folk" if is_folk(id) else "villagers"
	return (data().get(section, {}) as Dictionary).get(id, {})


static func variant_count(id: String) -> int:
	return maxi(1, (config(id).get("variants", []) as Array).size())


static func layer_of(slot: String) -> int:
	return _layer_in(_layers, LAYERS_PATH, slot)


static func folk_layer_of(slot: String) -> int:
	return _layer_in(_folk_layers, FOLK_LAYERS_PATH, slot)


static func _layer_in(cache: Dictionary, path: String, slot: String) -> int:
	if cache.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		var list: Array = (parsed as Dictionary).get("layers", []) if parsed is Dictionary else []
		for i in list.size():
			cache[String((list[i] as Dictionary).get("name", ""))] = i
	if not cache.has(slot):
		push_error("NpcAppearance: slot %s bez warstwy tekstury (%s)" % [slot, path])
	return int(cache.get(slot, 0))


## Barwi pole herbowe strojów wg "heraldry_fields": mnożnik wierzchołków na jasnej wełnie warstwy pola.
static func _paint_herald_field(composed_mesh: Array, variant_of_arms: String) -> Array:
	if composed_mesh.is_empty():
		return composed_mesh
	var field := folk_layer_of(HERALD_FIELD_SLOT)
	var source := composed_mesh[0] as ArrayMesh
	var arrays := source.surface_get_arrays(0)
	var uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var colours: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var tones: Array = (data().get("heraldry_fields", {}) as Dictionary).get(variant_of_arms, ["#8e2c22", "#8e2c22"])
	var parsed: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FOLK_LAYERS_PATH))
	var layer: Dictionary = (parsed.get("layers", []) as Array)[field]
	var mean: Array = layer.get("mean_linear", [0.6, 0.6, 0.6])
	var boost := maxf(float(layer.get("boost", 1.0)), 0.001)
	var factors: Array[Color] = []
	for tone: String in tones:
		var linear := Color(tone).srgb_to_linear()
		factors.append(Color(minf(1.0, linear.r / maxf(float(mean[0]) * boost, 0.001)),
				minf(1.0, linear.g / maxf(float(mean[1]) * boost, 0.001)),
				minf(1.0, linear.b / maxf(float(mean[2]) * boost, 0.001))))
	var touched := false
	for i in uv2.size():
		if int(round(uv2[i].y)) != field:
			continue
		var side := 1 if int(uv2[i].x * 8.0) == HERALD_SECOND_PART else 0
		colours[i] = colours[i] * factors[mini(side, factors.size() - 1)]
		touched = true
	if not touched:
		return composed_mesh
	arrays[Mesh.ARRAY_COLOR] = colours
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, source.surface_get_material(0))
	return [mesh, composed_mesh[1]]


static func parts_of(id: String) -> Dictionary:
	var path := String(config(id).get("model", ""))
	if path.is_empty() or not ResourceLoader.exists(path):
		push_error("NpcAppearance: brak modelu mieszkańca %s (%s)" % [id, path])
		return {}
	var root := (load(path) as PackedScene).instantiate()
	var out := {}
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		out[String(mi.name)] = [mi.mesh, mi.skin]
	root.free()
	return out


## [ArrayMesh, Skin] wariantu (wspólne dla wszystkich postaci z tym samym strojem); [] przy błędzie.
static func composed(id: String, variant: int) -> Array:
	var index := posmod(variant, variant_count(id))
	var key := "%s/%d" % [id, index]
	if _cache.has(key):
		return _cache[key]
	var parts := parts_of(id)
	if parts.is_empty():
		return []
	var variants: Array = config(id).get("variants", [])
	var spec: Dictionary = variants[index] if index < variants.size() else {}
	# Wariant ulepiony w całości ("Var_<n>", dodatki wtopione w bryłę) albo "Body" + dodatki "Acc_<nazwa>".
	var names: Array = ["Var_%d" % index]
	if not parts.has(names[0]):
		names = ["Body"]
		for part: String in spec.get("parts", []):
			if parts.has("Acc_" + part):
				names.append("Acc_" + part)
			else:
				push_error("NpcAppearance: %s nie ma dodatku %s" % [id, part])
	var folk := is_folk(id)
	var variant_of_arms := String(config(id).get("heraldry", "radialis"))
	var lookup: Callable = layer_of
	if folk:
		lookup = func(slot: String) -> int:
			return folk_layer_of("M_Herb_" + variant_of_arms if slot == HERALD_SLOT else slot)
	var material := load(FOLK_OUTFIT_MATERIAL if folk else OUTFIT_MATERIAL) as Material
	_cache[key] = EnemyAppearance.compose(parts, names, spec.get("tint", {}), lookup, material)
	if folk:
		_cache[key] = _paint_herald_field(_cache[key], variant_of_arms)
	return _cache[key]


## Ubiera instancję riga (character_rig_clips.glb): usuwa siatkę manekina i podpina strój pod szkielet.
static func dress(rig: Node, id: String, variant: int) -> MeshInstance3D:
	var found := rig.find_children("*", "Skeleton3D", true, false)
	var mesh := composed(id, variant)
	if found.is_empty() or mesh.is_empty():
		return null
	var skeleton := found[0] as Skeleton3D
	for n in skeleton.get_children():
		if n is MeshInstance3D:
			skeleton.remove_child(n)
			n.queue_free()
	var body := MeshInstance3D.new()
	body.name = BODY_NODE
	body.mesh = mesh[0]
	body.skin = mesh[1]
	skeleton.add_child(body)
	body.skeleton = NodePath("..")
	HairSim.attach(body, id)  # ruch włosów; null dla postaci bez wpisu w data/fur_hair.json
	# Wzrost postaci (tylko "folk"): skala riga, stopy zostają w punkcie postawienia.
	if rig is Node3D and config(id).has("height"):
		(rig as Node3D).scale = Vector3.ONE * float(config(id)["height"])
	return body
