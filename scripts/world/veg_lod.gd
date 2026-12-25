extends RefCounted

## Trzy poziomy drzew i krzewów na world_map, nakładane w grze (bez zapisu do world_map.tscn). Blisko węzły ze
## sceny (pełny model, cienie); pośrodku uproszczona siatka, daleko impostor 2D wypalony z tego samego modelu
## (scripts/tools/bake_vegetation_impostors.gd) — oba w MultiMesh na kwartały mapy. Rośliny nie znikają.
## Bliski model przenika (visibility_range) nad już widoczną siatką środkową; siatka środkowa i impostor
## wymieniają się wzorem pikseli liczonym w shaderze dla każdej instancji (kwartał nie przełącza się naraz).
## Kolizje pni (Las/Pnie) zostają. Używane przez preload (bez class_name).
## TODO(blocker: B240): odległości przełączania to wartości startowe.

const MODEL_DIR := "res://assets/models/vegetation/"
const TEXTURE_DIR := "res://assets/textures/vegetation/"
const MID_SHADER := "res://shaders/veg_mid.gdshader"
const FAR_SHADER := "res://shaders/veg_impostor.gdshader"
const HOLDER := "RoslinnoscLod"
const CELL_M: float = 50.0
## near: koniec pełnego modelu, far: początek impostora, margin: połowa przenikania [m].
## shadows: siatka środkowa rzuca cień (daleki poziom nigdy).
const SPECIES := {
	&"conifer": {"near": 45.0, "far": 100.0, "margin": 6.0, "shadows": true, "cell": 96},
	&"deciduous": {"near": 45.0, "far": 100.0, "margin": 6.0, "shadows": true, "cell": 96},
	&"autumn_tree": {"near": 45.0, "far": 100.0, "margin": 6.0, "shadows": true, "cell": 96},
	&"dead_tree": {"near": 45.0, "far": 100.0, "margin": 6.0, "shadows": true, "cell": 96},
	&"bush": {"near": 35.0, "far": 90.0, "margin": 4.0, "shadows": false, "cell": 64},
}
## Widoki w atlasie: kolumny = azymut, wiersze = elewacja (0, 30, 60 stopni).
const AZIMUTHS: int = 8
const ELEVATIONS_DEG: Array[float] = [0.0, 30.0, 60.0]

static var _mid: Dictionary = {}
static var _far: Dictionary = {}


static func model_path(kind: StringName) -> String:
	return MODEL_DIR + String(kind) + ".res"


static func albedo_path(kind: StringName) -> String:
	return TEXTURE_DIR + String(kind) + "_impostor_albedo.png"


static func normal_path(kind: StringName) -> String:
	return TEXTURE_DIR + String(kind) + "_impostor_normal.png"


static func kind_of(mesh: Mesh) -> StringName:
	if mesh == null or not mesh.resource_path.begins_with(MODEL_DIR):
		return &""
	var kind := StringName(mesh.resource_path.get_file().get_basename())
	return kind if SPECIES.has(kind) else &""


## Środek siatki i promień kuli obejmującej (bok kwadratu impostora; to samo przy pieczeniu i w grze).
static func bounds(mesh: Mesh) -> Array:
	var center := mesh.get_aabb().get_center()
	var radius := 0.0
	for s in mesh.get_surface_count():
		for v: Vector3 in mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
			radius = maxf(radius, v.distance_to(center))
	return [center, radius * 1.02]


## Kolory wierzchołków powierzchni tak, jak je widać na modelu, liniowo: kolor wierzchołka (z sRGB, gdy materiał
## tak mówi) × kolor materiału × średni kolor tekstury (kora pni).
static func surface_colours(mesh: Mesh, surface: int) -> PackedColorArray:
	var mat := mesh.surface_get_material(surface) as BaseMaterial3D
	var base := mat.albedo_color.srgb_to_linear()
	if mat.albedo_texture != null:
		var image := mat.albedo_texture.get_image()
		if image.is_compressed():
			image.decompress()
		var sum := Color(0, 0, 0)
		var samples := 0
		for y in range(0, image.get_height(), 8):
			for x in range(0, image.get_width(), 8):
				sum += image.get_pixel(x, y).srgb_to_linear()
				samples += 1
		base *= Color(sum.r / samples, sum.g / samples, sum.b / samples)
	var out: PackedColorArray = mesh.surface_get_arrays(surface)[Mesh.ARRAY_COLOR]
	for i in out.size():
		var c := out[i].srgb_to_linear() if mat.vertex_color_is_srgb else out[i]
		out[i] = Color(c.r * base.r, c.g * base.g, c.b * base.b)
	return out


## Spójne bryły powierzchni (kępy, pnie): listy numerów trójkątów.
static func clumps(vertices: PackedVector3Array) -> Array:
	var parent := {}
	var find := func(k: Vector3i) -> Vector3i:
		while parent[k] != k:
			parent[k] = parent[parent[k]]
			k = parent[k]
		return k
	var keys: Array[Vector3i] = []
	for v in vertices:
		var k := Vector3i((v * 1000.0).round())
		keys.append(k)
		if not parent.has(k):
			parent[k] = k
	for t in range(0, vertices.size() - 2, 3):
		for i in [1, 2]:
			var a: Vector3i = find.call(keys[t])
			var b: Vector3i = find.call(keys[t + i])
			if a != b:
				parent[b] = a
	var groups := {}
	for t in range(0, vertices.size() - 2, 3):
		var root_key: Vector3i = find.call(keys[t])
		if not groups.has(root_key):
			groups[root_key] = []
		(groups[root_key] as Array).append(t)
	return groups.values()


## Siatka środkowa: jedna powierzchnia; każda bryła powyżej 20 trójkątów staje się dwudziestościanem rozpiętym na
## jej skrajnych wierzchołkach (z ich kolorem i normalną), mniejsze zostają bez zmian.
static func mid_mesh(kind: StringName) -> ArrayMesh:
	if _mid.has(kind):
		return _mid[kind]
	var source := load(model_path(kind)) as Mesh
	var p := (1.0 + sqrt(5.0)) * 0.5
	var dirs: Array[Vector3] = []
	for d: Vector3 in [Vector3(-1, p, 0), Vector3(1, p, 0), Vector3(-1, -p, 0), Vector3(1, -p, 0), Vector3(0, -1, p),
			Vector3(0, 1, p), Vector3(0, -1, -p), Vector3(0, 1, -p), Vector3(p, 0, -1), Vector3(p, 0, 1),
			Vector3(-p, 0, -1), Vector3(-p, 0, 1)]:
		# Dwa naroża na biegunach, żeby wysokość bryły (czubek i spód) zostawała.
		dirs.append(Quaternion(Vector3(0, 1, p).normalized(), Vector3.UP) * d.normalized())
	var faces := [0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11, 1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
			3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9, 4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for s in source.get_surface_count():
		var arrays := source.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var colours := surface_colours(source, s)
		var add := func(i: int) -> void:
			# Zapis w sRGB (8 bitów wystarcza też na ciemne kolory); shader przelicza z powrotem.
			st.set_color(colours[i].linear_to_srgb())
			st.set_normal(normals[i])
			st.add_vertex(verts[i])
		for clump: Array in clumps(verts):
			if clump.size() <= 20:
				for t: int in clump:
					for k in 3:
						add.call(t + k)
				continue
			var center := Vector3.ZERO
			for t: int in clump:
				for k in 3:
					center += verts[t + k]
			center /= float(clump.size() * 3)
			# Skrajny wierzchołek w każdym kierunku.
			var corners := PackedInt32Array()
			for d in dirs:
				var best := -1
				var reach := -INF
				for t: int in clump:
					for k in 3:
						var r := (verts[t + k] - center).dot(d)
						if r > reach:
							reach = r
							best = t + k
				corners.append(best)
			for f in range(0, faces.size(), 3):
				var a := corners[faces[f]]
				var b := corners[faces[f + 1]]
				var c := corners[faces[f + 2]]
				var geo := (verts[c] - verts[a]).cross(verts[b] - verts[a])
				if geo.length_squared() < 1e-8:
					continue
				if geo.dot((verts[a] + verts[b] + verts[c]) / 3.0 - center) < 0.0:
					var swap := b
					b = c
					c = swap
				add.call(a)
				add.call(b)
				add.call(c)
	st.index()
	var mesh := st.commit()
	_mid[kind] = mesh
	return mesh


## Jeden kwadrat; shader obraca go do kamery i wybiera widok z atlasu.
static func far_mesh(kind: StringName) -> ArrayMesh:
	if _far.has(kind):
		return _far[kind]
	var b := bounds(load(model_path(kind)) as Mesh)
	var center: Vector3 = b[0]
	var radius: float = b[1]
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-1, -1, 0), Vector3(-1, 1, 0), Vector3(1, 1, 0), Vector3(1, -1, 0)])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 1), Vector2(0, 0), Vector2(1, 0), Vector2(1, 1)])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = AABB(center - Vector3.ONE * radius, Vector3.ONE * radius * 2.0)
	var mat := _material(FAR_SHADER, kind, center)
	mat.set_shader_parameter("albedo_atlas", load(albedo_path(kind)))
	mat.set_shader_parameter("normal_atlas", load(normal_path(kind)))
	mat.set_shader_parameter("radius", radius)
	mesh.surface_set_material(0, mat)
	_far[kind] = mesh
	return mesh


static func _material(shader: String, kind: StringName, center: Vector3) -> ShaderMaterial:
	var spec: Dictionary = SPECIES[kind]
	var mat := ShaderMaterial.new()
	mat.shader = load(shader) as Shader
	mat.set_shader_parameter("center", center)
	mat.set_shader_parameter("near_end", spec["near"])
	mat.set_shader_parameter("far_begin", spec["far"])
	mat.set_shader_parameter("margin", spec["margin"])
	return mat


## Rośliny sceny: MeshInstance3D z siatką gatunku z SPECIES, także dodane później.
static func apply(world: Node3D) -> int:
	if world.has_node(HOLDER):
		return 0
	var cells: Dictionary = {}  # [gatunek, Vector2i] -> Array[Transform3D]
	var count := 0
	var to_world := world.global_transform.affine_inverse()
	for n: Node in world.find_children("*", "MeshInstance3D", true, false):
		var near := n as MeshInstance3D
		var kind := kind_of(near.mesh)
		if kind == &"":
			continue
		var spec: Dictionary = SPECIES[kind]
		near.visibility_range_begin = 0.0
		near.visibility_range_begin_margin = 0.0
		near.visibility_range_end = spec["near"]
		near.visibility_range_end_margin = spec["margin"]
		near.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		var xf := to_world * near.global_transform
		var key := [kind, Vector2i((Vector2(xf.origin.x, xf.origin.z) / CELL_M).floor())]
		if not cells.has(key):
			cells[key] = []
		(cells[key] as Array).append(xf)
		count += 1
	var holder := Node3D.new()
	holder.name = HOLDER
	world.add_child(holder)
	var materials: Dictionary = {}
	for key: Array in cells:
		var kind: StringName = key[0]
		var spec: Dictionary = SPECIES[kind]
		var list: Array = cells[key]
		var center := Vector3.ZERO
		for xf: Transform3D in list:
			center += xf.origin / float(list.size())
		var spread := 0.0
		for xf: Transform3D in list:
			spread = maxf(spread, xf.origin.distance_to(center))
		if not materials.has(kind):
			materials[kind] = _material(MID_SHADER, kind, bounds(load(model_path(kind)) as Mesh)[0])
		var label := "%s_%d_%d" % [kind, (key[1] as Vector2i).x, (key[1] as Vector2i).y]
		# Zasięg kwartału tylko odcina całe MultiMesh-e; o instancjach decyduje shader.
		var slack: float = spread + float(spec["margin"]) + 8.0
		var mid := _cell(holder, "Srodek_" + label, mid_mesh(kind), list, center)
		mid.material_override = materials[kind]
		mid.cast_shadow = (GeometryInstance3D.SHADOW_CASTING_SETTING_ON if spec["shadows"]
				else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		mid.visibility_range_end = float(spec["far"]) + slack
		var far := _cell(holder, "Daleko_" + label, far_mesh(kind), list, center)
		far.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		far.visibility_range_begin = maxf(0.0, float(spec["far"]) - slack)
	return count


static func _cell(holder: Node3D, node_name: String, mesh: Mesh, list: Array, center: Vector3) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = list.size()
	for i in list.size():
		var xf: Transform3D = list[i]
		xf.origin -= center
		mm.set_instance_transform(i, xf)
	var node := MultiMeshInstance3D.new()
	node.name = node_name
	node.multimesh = mm
	node.position = center
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	holder.add_child(node)
	return node
