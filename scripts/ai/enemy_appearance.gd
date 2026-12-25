@tool
class_name EnemyAppearance
extends RefCounted

## Wygląd humanoidalnych przeciwników (bandyta, łotr, zbir — assets/concepts/wrogowie_bandyta_lotr_zbir.png).
## Siatki z assets/models/enemies/*.glb (generator assets/blender/generate_enemy_archetypes.py) są skinowane
## do tego samego szkieletu co manekin (te same kości i poza spoczynkowa po retargecie), więc wystarczy je
## podpiąć pod szkielet postaci: animacje, ragdoll, gniazda broni i błysk trafienia działają bez zmian.
## Manekin (NPC i gracz) zostaje bez zmian; u przeciwnika jego siatka jest usuwana z instancji.
## Każdy glb ma po jednej ulepionej siatce "Var_<n>" na wariant; wariant (+ odcień) to JEDNA powierzchnia z
## materiałem materials/characters/M_EnemyOutfit.tres: nazwa slotu (skóra, tkanina, twarz...) staje się numerem
## warstwy tablic tekstur w UV2.y (data/materials/enemy_layers.json). Jeden draw call na przeciwnika.
## Dane: data/ai_enemies.json — "appearances" (modele, warianty) i weapons.<broń>.appearance.

const DATA_PATH := "res://data/ai_enemies.json"
const BODY_NODE := "EnemyBody"
const LAYERS_PATH := "res://data/materials/enemy_layers.json"
const OUTFIT_MATERIAL := "res://materials/characters/M_EnemyOutfit.tres"

static var _data: Dictionary = {}
## Archetyp → {nazwa węzła glb: [Mesh, Skin]}.
static var _parts: Dictionary = {}
## "archetyp/wariant" → [ArrayMesh, Skin]. Zasoby wspólne dla wszystkich przeciwników.
static var _cache: Dictionary = {}
## Ścieżka modelu broni → jedna siatka (powierzchnia na materiał) do rekwizytu odłożonej broni.
static var _stow_cache: Dictionary = {}
## Nazwa slotu → numer warstwy.
static var _layers: Dictionary = {}
## Archetyp → ile wariantów już rozdano (kolejni przeciwnicy grupy wyglądają różnie).
static var _dealt: Dictionary = {}

var archetype: StringName = &""
var variant: int = 0
var body: MeshInstance3D = null
## Odłożone bronie (kusza na plecach, miecz w pochwie): {"kind", "weapon", "node"}.
var stowed: Array[Dictionary] = []
var _built := ""


static func data() -> Dictionary:
	if _data.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
		_data = parsed if parsed is Dictionary else {}
	return _data


static func archetype_for_weapon(weapon: StringName) -> StringName:
	var w: Dictionary = (data().get("weapons", {}) as Dictionary).get(String(weapon), {})
	return StringName(w.get("appearance", data().get("default_appearance", "bandit")))


static func archetype_config(kind: StringName) -> Dictionary:
	return (data().get("appearances", {}) as Dictionary).get(String(kind), {})


static func variant_count(kind: StringName) -> int:
	return maxi(1, (archetype_config(kind).get("variants", []) as Array).size())


static func layer_of(slot: String) -> int:
	if _layers.is_empty():
		var parsed: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LAYERS_PATH))
		var list: Array = parsed["layers"]
		for i in list.size():
			_layers[String(list[i]["name"])] = i
	if not _layers.has(slot):
		push_error("EnemyAppearance: slot %s bez warstwy tekstury" % slot)
	return int(_layers.get(slot, 0))


static func parts_of(kind: StringName) -> Dictionary:
	if _parts.has(kind):
		return _parts[kind]
	var path := String(archetype_config(kind).get("model", ""))
	if path.is_empty() or not ResourceLoader.exists(path):
		push_error("EnemyAppearance: brak modelu archetypu %s (%s)" % [kind, path])
		return {}
	var root := (load(path) as PackedScene).instantiate()
	var out := {}
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		out[String(mi.name)] = [mi.mesh, mi.skin]
	root.free()
	_parts[kind] = out
	return out


## Siatka wariantu w jednej powierzchni, z odcieniem wariantu w kolorach wierzchołków.
static func composed(kind: StringName, index: int) -> Array:
	var key := "%s/%d" % [kind, index]
	if _cache.has(key):
		return _cache[key]
	var parts := parts_of(kind)
	if parts.is_empty():
		return []
	var variants: Array = archetype_config(kind).get("variants", [])
	var spec: Dictionary = variants[index] if index < variants.size() else {}
	var tints: Dictionary = spec.get("tint", {})
	# Wariant ulepiony w całości ("Var_<n>", dodatki wtopione w bryłę) albo "Body" + dodatki "Acc_<nazwa>".
	var names: Array = ["Var_%d" % index]
	if not parts.has(names[0]):
		names = ["Body"]
		for part: String in spec.get("parts", []):
			if parts.has("Acc_" + part):
				names.append("Acc_" + part)
			else:
				push_error("EnemyAppearance: %s nie ma dodatku %s" % [kind, part])
	_cache[key] = compose(parts, names, tints, layer_of, load(OUTFIT_MATERIAL) as Material)
	return _cache[key]


## Wspólne sklejanie stroju (przeciwnicy i mieszkańcy, NpcAppearance): siatki `names` z `parts` w jedną
## powierzchnię; `layer_of_slot` zamienia nazwę slotu na warstwę tablic tekstur materiału `material`.
static func compose(parts: Dictionary, names: Array, tints: Dictionary, layer_of_slot: Callable,
		material: Material) -> Array:
	var skin: Skin = parts[names[0]][1]
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var tangents := PackedFloat32Array()
	var colours := PackedColorArray()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var indices := PackedInt32Array()
	for part_name: String in names:
		var mesh: Mesh = parts[part_name][0]
		var bind_remap := _bind_remap(parts[part_name][1], skin)
		for surface in mesh.get_surface_count():
			var slot := mesh.surface_get_material(surface).resource_name
			var layer := float(layer_of_slot.call(slot))
			var group := "leather" if slot.begins_with("M_Leather_") else (
					"cloak" if slot in ["M_Fabric_WoolCloak", "M_Fabric_DarkCowl", "M_Fringe"] else (
					"cloth" if slot.begins_with("M_Fabric_") else ""))
			var tint := Color(String(tints.get(group, "#ffffff")))
			var arrays := mesh.surface_get_arrays(surface)
			var base := verts.size()
			verts.append_array(arrays[Mesh.ARRAY_VERTEX])
			normals.append_array(arrays[Mesh.ARRAY_NORMAL])
			tangents.append_array(arrays[Mesh.ARRAY_TANGENT])
			uv.append_array(arrays[Mesh.ARRAY_TEX_UV])
			for c: Color in arrays[Mesh.ARRAY_COLOR]:
				colours.append(c * tint)
			for q: Vector2 in arrays[Mesh.ARRAY_TEX_UV2]:
				uv2.append(Vector2(q.x, layer))
			var own: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			if not bind_remap.is_empty():
				for i in own.size():
					own[i] = bind_remap[own[i]]
			bones.append_array(own)
			weights.append_array(arrays[Mesh.ARRAY_WEIGHTS])
			for i: int in arrays[Mesh.ARRAY_INDEX]:
				indices.append(base + i)
	var out_arrays: Array = []
	out_arrays.resize(Mesh.ARRAY_MAX)
	out_arrays[Mesh.ARRAY_VERTEX] = verts
	out_arrays[Mesh.ARRAY_NORMAL] = normals
	out_arrays[Mesh.ARRAY_TANGENT] = tangents
	out_arrays[Mesh.ARRAY_COLOR] = colours
	out_arrays[Mesh.ARRAY_TEX_UV] = uv
	out_arrays[Mesh.ARRAY_TEX_UV2] = uv2
	out_arrays[Mesh.ARRAY_BONES] = bones
	out_arrays[Mesh.ARRAY_WEIGHTS] = weights
	out_arrays[Mesh.ARRAY_INDEX] = indices
	return [_with_lods(out_arrays, skin, material), skin]


## Jedna powierzchnia z materiałem stroju i automatycznymi LOD-ami (silnik wybiera wg rozmiaru na ekranie).
## LOD-y to same listy indeksów na tych samych wierzchołkach, więc wagi i warstwy zostają.
## Cienie rzuca zwykła siatka (materiał ma alpha scissor, więc osobna siatka cieni nie byłaby użyta).
static func _with_lods(arrays: Array, skin: Skin, material: Material) -> ArrayMesh:
	var bone_transforms: Array = []
	for i in skin.get_bind_count():
		bone_transforms.append(skin.get_bind_pose(i).affine_inverse())
	var importer := ImporterMesh.new()
	importer.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, material)
	importer.generate_lods(60.0, 25.0, bone_transforms)
	return importer.get_mesh()


## Numery kości w skórze dodatku → numery w skórze ciała (puste = takie same).
static func _bind_remap(from: Skin, to: Skin) -> PackedInt32Array:
	var by_name := {}
	for i in to.get_bind_count():
		by_name[to.get_bind_name(i)] = i
	var out := PackedInt32Array()
	var same := true
	for i in from.get_bind_count():
		var j := int(by_name.get(from.get_bind_name(i), 0))
		out.append(j)
		same = same and i == j
	return PackedInt32Array() if same else out


## Model broni (kilkanaście węzłów) scalony w jedną siatkę, żeby odłożona broń nie dokładała draw calli.
static func _stow_mesh(path: String, hidden: Array) -> ArrayMesh:
	if _stow_cache.has(path):
		return _stow_cache[path]
	var root := (load(path) as PackedScene).instantiate() as Node3D
	var tools: Dictionary = {}  # materiał → SurfaceTool
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if String(mi.name) in hidden or mi.mesh == null:
			continue
		var xf := mi.transform
		var up := mi.get_parent() as Node3D
		while up != root:
			xf = up.transform * xf
			up = up.get_parent() as Node3D
		for s in mi.mesh.get_surface_count():
			var mat := mi.get_active_material(s)
			if not tools.has(mat):
				tools[mat] = SurfaceTool.new()
			(tools[mat] as SurfaceTool).append_from(mi.mesh, s, xf)
	var out := ArrayMesh.new()
	for mat: Material in tools:
		(tools[mat] as SurfaceTool).commit(out)
		out.surface_set_material(out.get_surface_count() - 1, mat)
	root.free()
	_stow_cache[path] = out
	return out


static func _vec(v: Variant) -> Vector3:
	var a := v as Array
	return Vector3(float(a[0]), float(a[1]), float(a[2]))


## Tworzy węzły ciała i odłożonych broni pod szkieletem i usuwa siatkę manekina. Raz na postać.
func attach(skeleton: Skeleton3D) -> void:
	for n in skeleton.get_children():
		if n is MeshInstance3D:
			skeleton.remove_child(n)
			n.queue_free()
	body = _make_node(skeleton, BODY_NODE)
	# Rekwizyty wszystkich archetypów powstają od razu (ukryte), żeby objął je błysk trafienia.
	stowed.clear()
	var all: Dictionary = data().get("appearances", {})
	for kind: String in all:
		if all[kind] is Dictionary:
			for d: Dictionary in (all[kind] as Dictionary).get("stowed", []):
				_make_stowed(skeleton, kind, d)


static func _make_node(skeleton: Skeleton3D, node_name: String) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	skeleton.add_child(mi)
	mi.skeleton = NodePath("..")
	return mi


func _make_stowed(skeleton: Skeleton3D, kind: String, d: Dictionary) -> void:
	var bone := skeleton.find_bone(String(d.get("bone", "")))
	if bone < 0 or not ResourceLoader.exists(String(d.get("model", ""))):
		return
	var socket := BoneAttachment3D.new()
	socket.name = "Stow_" + String(d["weapon"])
	socket.bone_name = String(d["bone"])
	skeleton.add_child(socket)
	var mi := MeshInstance3D.new()
	mi.name = "Stowed_" + String(d["weapon"])
	mi.mesh = _stow_mesh(String(d["model"]), d.get("hide", []))
	# Położenie podane w układzie szkieletu (poza spoczynkowa), przeliczone na układ kości.
	var y := _vec(d["axis_y"]).normalized()
	var z := _vec(d["axis_z"])
	z = (z - y * z.dot(y)).normalized()
	mi.transform = skeleton.get_bone_global_rest(bone).affine_inverse() * Transform3D(Basis(y.cross(z), y, z), _vec(d["origin"]))
	mi.visible = false
	socket.add_child(mi)
	stowed.append({"kind": StringName(kind), "weapon": StringName(d["weapon"]), "node": mi})


## Ustawia strój wg broni; odłożona broń znika, gdy ta sama jest w ręku.
func apply(weapon: StringName) -> void:
	apply_archetype(archetype_for_weapon(weapon), weapon)


## Nowe wcielenie (odrodzenie z puli): następny wariant archetypu, po kolei.
func next_variant(weapon: StringName) -> void:
	var kind := archetype_for_weapon(weapon)
	var dealt := int(_dealt.get(kind, 0))
	_dealt[kind] = dealt + 1
	variant = dealt % variant_count(kind)
	apply_archetype(kind, weapon)


## Strój wprost (manekiny testowe bez broni); weapon decyduje tylko o odłożonych broniach.
func apply_archetype(kind: StringName, weapon: StringName = &"") -> void:
	if body == null:
		return
	var index := variant % variant_count(kind)
	var key := "%s/%d" % [kind, index]
	if key != _built:
		var m := composed(kind, index)
		if m.is_empty():
			return
		archetype = kind
		_built = key
		body.mesh = m[0]
		body.skin = m[1]
	for s: Dictionary in stowed:
		(s["node"] as MeshInstance3D).visible = s["kind"] == archetype and s["weapon"] != weapon


## Rekwizyt odłożonej broni (null, gdy strój go nie ma).
func stowed_node(weapon: StringName) -> MeshInstance3D:
	for s: Dictionary in stowed:
		if s["weapon"] == weapon:
			return s["node"]
	return null


func meshes() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = [body]
	for s: Dictionary in stowed:
		out.append(s["node"])
	return out
