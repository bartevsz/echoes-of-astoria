class_name HairMesh
extends RefCounted

## Znaczy włosy w sklejonym stroju postaci (COLOR.a = udział w bujaniu) i daje mu kopię dzisiejszego
## materiału z dołożonym ruchem (hair_sway.gdshaderinc). Tekstura, UV, barwy i liczba powierzchni bez zmian.
## Włosy rozpoznaje po części ciała HEADGEAR/DRAPE, warstwie M_EnemyCloth i barwie z palety.
## Sklejanie (EnemyAppearance.compose) i pliki modeli zostają nietknięte.

## Części w UV2.x = (część + 0.5) / 8: HEADGEAR i DRAPE (długie pasma leżące na piersi).
const HAIR_PARTS: Array[int] = [2, 3]
const SWAY_INCLUDE := "res://shaders/hair_sway.gdshaderinc"
const VERTEX_HOOK := "void vertex() {"
const LONG_M := 0.2 ## wyspy włosów wyższe niż to bujają się jak pasma
const ROOT_Y := 1.52 ## powyżej (twarz, kaptur) długie włosy stoją; broda modelu to ok. 1.55
const TIP_M := 0.3 ## droga od nasady do pełnego bujania
const MIN_SWAY := 0.2 ## poniżej ruch byłby mniejszy niż 2 mm
const BACK_Z := -0.05 ## dalej w tył to włosy na karku
const BACK_ROOT_Y := 1.66
## Dopuszczalne odejście barwy wierzchołka od palety (zużycie i błoto przesuwają odcień).
const TONE_TOLERANCE := 0.25

static var _cache: Dictionary = {}
static var _materials: Dictionary = {}


static func clear_cache() -> void:
	_cache.clear()
	_materials.clear()


## 1 = wierzchołek włosów; tones = barwy włosów postaci (sRGB).
static func hair_mask(colours: PackedColorArray, uv2: PackedVector2Array, layer: int, tones: Array[Color]) -> PackedByteArray:
	var linear: Array[Vector3] = []
	for t in tones:
		var l := t.srgb_to_linear()
		linear.append(Vector3(l.r, l.g, l.b))
	var mask := PackedByteArray()
	mask.resize(colours.size())
	for i in colours.size():
		if not HAIR_PARTS.has(int(uv2[i].x * 8.0)) or int(round(uv2[i].y)) != layer:
			continue
		var c := Vector3(colours[i].r, colours[i].g, colours[i].b)
		for t in linear:
			var k := c.dot(t) / maxf(t.length_squared(), 0.000001)
			if k > 0.06 and k < 1.5 and c.distance_to(t * k) <= maxf(TONE_TOLERANCE * t.length() * k, 0.012):
				mask[i] = 1
				break
	return mask


## Zużycie i błoto zmieniają barwę pojedynczych wierzchołków, więc o włosach decyduje cała wyspa siatki:
## jest włosami, gdy leży w warstwie tkaniny i co najmniej połowa jej wierzchołków ma barwę włosów.
static func whole_islands(mask: PackedByteArray, verts: PackedVector3Array, indices: PackedInt32Array,
		uv2: PackedVector2Array, layer: int) -> PackedByteArray:
	var count := verts.size()
	# tylko po trójkątach: łączenie po pozycji zlewa włosy z resztą stroju w jedną wyspę
	var parent := _weld(verts, indices, PackedInt32Array(range(count)), false)
	var size: Dictionary = {}
	var hits: Dictionary = {}
	for i in count:
		var r := FurMesh.island_root(parent, i)
		size[r] = int(size.get(r, 0)) + 1
		hits[r] = int(hits.get(r, 0)) + mask[i]
	var out := PackedByteArray()
	out.resize(count)
	for i in count:
		var r := FurMesh.island_root(parent, i)
		out[i] = 1 if int(round(uv2[i].y)) == layer and int(hits[r]) * 2 >= int(size[r]) else 0
	return out


## Union-find wierzchołków order[] połączonych trójkątami (i z by_position: leżących w tym samym punkcie).
static func _weld(verts: PackedVector3Array, index: PackedInt32Array, order: PackedInt32Array,
		by_position: bool = true) -> PackedInt32Array:
	var count := order.size()
	var parent := PackedInt32Array()
	parent.resize(count)
	var weld: Dictionary = {}
	for i in count:
		var k := Vector3i((verts[order[i]] * 2000.0).round())
		if by_position and weld.has(k):
			parent[i] = weld[k]
		else:
			weld[k] = i
			parent[i] = i
	for tri in range(0, index.size(), 3):
		var a := FurMesh.island_root(parent, index[tri])
		for j in [1, 2]:
			var b := FurMesh.island_root(parent, index[tri + j])
			if a != b:
				parent[b] = a
	return parent


## Kopia stroju z wagami bujania i materiałem z ruchem; null, gdy postać nie ma rozpoznanych włosów
## albo materiału stroju nie da się rozszerzyć.
static func with_sway(mesh: ArrayMesh, skin: Skin, tones: Array[Color], layer: int) -> ArrayMesh:
	if mesh == null or skin == null or mesh.get_surface_count() != 1 or tones.is_empty():
		return null
	var key := "%d|%s|%d" % [mesh.get_instance_id(), tones, layer]
	if _cache.has(key):
		return _cache[key]
	var arrays := mesh.surface_get_arrays(0)
	if arrays[Mesh.ARRAY_COLOR] == null or arrays[Mesh.ARRAY_TEX_UV2] == null or arrays[Mesh.ARRAY_INDEX] == null \
			or arrays[Mesh.ARRAY_BONES] == null:
		return null
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var colours: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var mask := whole_islands(hair_mask(colours, arrays[Mesh.ARRAY_TEX_UV2], layer, tones),
			verts, indices, arrays[Mesh.ARRAY_TEX_UV2], layer)
	var remap := PackedInt32Array()
	remap.resize(verts.size())
	remap.fill(-1)
	var order := PackedInt32Array()
	var hair_index := PackedInt32Array()
	for tri in range(0, indices.size(), 3):
		if mask[indices[tri]] + mask[indices[tri + 1]] + mask[indices[tri + 2]] < 3:
			continue
		for j in 3:
			var i := indices[tri + j]
			if remap[i] < 0:
				remap[i] = order.size()
				order.append(i)
			hair_index.append(remap[i])
	var material := material_for(mesh.surface_get_material(0) as ShaderMaterial)
	if order.is_empty() or material == null:
		_cache[key] = null
		return null

	var sway := sway_weights(verts, order, hair_index)
	var most := 0.0
	for w in sway:
		most = maxf(most, w)
	if most < MIN_SWAY:
		_cache[key] = null  # krótkie włosy i broda pod kapturem: nie ma czym ruszać
		return null
	for i in colours.size():
		colours[i].a = 0.0
	for k in order.size():
		colours[order[k]].a = sway[k]
	arrays[Mesh.ARRAY_COLOR] = colours
	var flags := 0
	if (arrays[Mesh.ARRAY_WEIGHTS] as PackedFloat32Array).size() == verts.size() * 8:
		flags = Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
	var bone_transforms: Array = []
	for i in skin.get_bind_count():
		bone_transforms.append(skin.get_bind_pose(i).affine_inverse())
	var importer := ImporterMesh.new()
	importer.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, material, "", flags)
	importer.generate_lods(60.0, 25.0, bone_transforms)
	var out := importer.get_mesh()
	_cache[key] = out
	return out


## Materiał stroju z tym samym wyglądem i parametrami, w którym vertex() dodatkowo buja włosami.
static func material_for(source: ShaderMaterial) -> ShaderMaterial:
	if source == null or source.shader == null or not source.shader.code.contains(VERTEX_HOOK):
		return null
	if _materials.has(source):
		return _materials[source]
	var shader := Shader.new()
	shader.code = source.shader.code.replace(VERTEX_HOOK, "#include \"%s\"\n\n%s\n\tVERTEX = hair_motion(VERTEX, COLOR.a, MODEL_MATRIX, TIME);" % [SWAY_INCLUDE, VERTEX_HOOK])
	var out := ShaderMaterial.new()
	out.resource_name = source.resource_name  # po nazwie twarz rozmowy rozpoznaje skórę
	out.shader = shader
	for uniform: Dictionary in source.shader.get_shader_uniform_list():
		var name := StringName(uniform["name"])
		out.set_shader_parameter(name, source.get_shader_parameter(name))
	_materials[source] = out
	return out


## Waga bujania z kształtu wyspy włosów: długie (warkocz, pasma) od nasady (0) do końca (1),
## czapa na czaszce stoi, broda ledwie drga.
static func sway_weights(verts: PackedVector3Array, order: PackedInt32Array, index: PackedInt32Array) -> PackedFloat32Array:
	var count := order.size()
	var parent := _weld(verts, index, order)
	var top: Dictionary = {}
	var bottom: Dictionary = {}
	for i in count:
		var r := FurMesh.island_root(parent, i)
		var y := verts[order[i]].y
		top[r] = maxf(y, float(top.get(r, -INF)))
		bottom[r] = minf(y, float(bottom.get(r, INF)))
	var out := PackedFloat32Array()
	out.resize(count)
	for i in count:
		var r := FurMesh.island_root(parent, i)
		var p := verts[order[i]]
		var height: float = float(top[r]) - float(bottom[r])
		if height > LONG_M:
			# pasma z przodu od brody w dół; warkocz na plecach już od potylicy
			var root_y := ROOT_Y if p.z > BACK_Z else BACK_ROOT_Y
			out[i] = clampf((root_y - p.y) / TIP_M, 0.0, 1.0)
		else:
			# broda pod ustami (przód postaci to +Z)
			out[i] = 0.25 * clampf((1.62 - p.y) / 0.08, 0.0, 1.0) if p.z > 0.0 else 0.0
	return out
