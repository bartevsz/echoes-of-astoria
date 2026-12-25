class_name FurMesh
extends RefCounted

## Buduje z siatki zwierzęcia dane futra: siatkę powłok (te same wierzchołki + CUSTOM0/1) i siatkę
## kosmyków na sylwetce. Długość włosa wynika z kości (anatomia), kierunek włosa też.
## Oczy, zęby i pazury to osobne wyspy siatki — dostają długość 0. Wynik jest wspólny dla gatunku.

const SKIP_LEN := 0.0015
const CUSTOM_FLAGS: int = (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) \
		| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)

static var _cache: Dictionary = {}


static func clear_cache() -> void:
	_cache.clear()


## Zwraca {"shell": ArrayMesh, "fins": ArrayMesh, "lengths": PackedFloat32Array, "material": Material}
## albo pusty słownik, gdy siatka nie ma wymaganych danych.
static func build(mi: MeshInstance3D, skeleton: Skeleton3D, profile: Dictionary) -> Dictionary:
	if mi == null or skeleton == null or mi.mesh == null or mi.skin == null or mi.mesh.get_surface_count() < 1:
		return {}
	var key := "%s|%s" % [mi.mesh.get_rid(), profile.hash()]
	if _cache.has(key):
		return _cache[key]
	var arrays := mi.mesh.surface_get_arrays(0)
	if arrays[Mesh.ARRAY_INDEX] == null or arrays[Mesh.ARRAY_TANGENT] == null or arrays[Mesh.ARRAY_BONES] == null \
			or arrays[Mesh.ARRAY_NORMAL] == null or arrays[Mesh.ARRAY_TEX_UV] == null:
		return {}
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var count := verts.size()
	@warning_ignore("integer_division")
	var per := weights.size() / count

	var names := PackedStringArray()
	var bone_dir := PackedVector3Array()
	var table: Dictionary = profile.get("length", {})
	var bone_len := PackedFloat32Array()
	var skin := mi.skin
	for b in skin.get_bind_count():
		var bn := String(skin.get_bind_name(b))
		if bn.is_empty() and skin.get_bind_bone(b) >= 0:
			bn = skeleton.get_bone_name(skin.get_bind_bone(b))
		names.append(bn)
		bone_len.append(_length_for(bn, table))
		bone_dir.append(_hair_dir(skeleton, bn))

	var dominant := PackedInt32Array()
	dominant.resize(count)
	for i in count:
		var best := 0
		for k in per:
			if weights[i * per + k] > weights[i * per + best]:
				best = k
		dominant[i] = bones[i * per + best]

	var fur := _fur_vertices(verts, indices, dominant, names)
	var holes: PackedVector3Array = fur["holes"]
	var is_fur: PackedByteArray = fur["mask"]

	var nose_z := INF
	for i in count:
		if is_fur[i] == 1 and _is_face(names[dominant[i]]):
			nose_z = minf(nose_z, verts[i].z)
	var muzzle: float = profile.get("muzzle_m", 0.12)
	var belly: float = profile.get("belly_scale", 1.1)

	var lengths := PackedFloat32Array()
	lengths.resize(count)
	var flows := PackedVector3Array()
	flows.resize(count)
	var custom0 := PackedFloat32Array()
	custom0.resize(count * 4)
	var custom1 := PackedFloat32Array()
	custom1.resize(count * 4)
	for i in count:
		var n := normals[i]
		var p := verts[i]
		var length := 0.0
		var dir := Vector3.ZERO
		var mane := 0.0
		var torso := 0.0
		for k in per:
			var w := weights[i * per + k]
			if w <= 0.0:
				continue
			var b := bones[i * per + k]
			length += bone_len[b] * w
			dir += bone_dir[b] * w
			var bn := names[b]
			if bn.begins_with("neck"):
				mane += w
			elif bn.begins_with("spine") or bn == "chest" or bn == "pelvis" or bn == "breath":
				torso += w
				mane += w * 0.6 * clampf(n.y, 0.0, 1.0)
		if n.y < -0.5:
			length *= lerpf(1.0, belly, torso)
		# boki tułowia krótsze i gładsze niż grzbiet; tył ud ("portki") dłuższy
		var side := smoothstep(0.45, 0.8, absf(n.x)) * clampf(torso, 0.0, 1.0) * (1.0 - clampf(mane, 0.0, 1.0))
		length *= lerpf(1.0, float(profile.get("flank_scale", 1.0)), side)
		var dom := names[dominant[i]]
		if dom.begins_with("leg_back") and dom.ends_with("upper"):
			length *= lerpf(1.0, float(profile.get("breeches_scale", 1.0)), smoothstep(0.15, 0.7, n.z))
		if _is_face(names[dominant[i]]) and nose_z < INF:
			var along := p.z - nose_z
			length *= 0.0 if along < 0.03 else lerpf(0.18, 1.0, smoothstep(0.03, muzzle, along))
			for h in holes:
				length *= smoothstep(0.012, 0.04, p.distance_to(h))
		# łapy przy ziemi zawsze gładkie
		length *= smoothstep(0.02, 0.09, p.y)
		if is_fur[i] == 0:
			length = 0.0
		var flow := dir - n * dir.dot(n)
		if flow.length_squared() < 0.0001:
			flow = n.cross(Vector3.RIGHT)
		flow = flow.normalized()
		lengths[i] = length
		flows[i] = flow
		var t := Vector3(tangents[i * 4], tangents[i * 4 + 1], tangents[i * 4 + 2])
		var bt := n.cross(t) * tangents[i * 4 + 3]
		custom0[i * 4] = p.x
		custom0[i * 4 + 1] = p.y
		custom0[i * 4 + 2] = p.z
		custom0[i * 4 + 3] = length
		custom1[i * 4] = flow.dot(t)
		custom1[i * 4 + 1] = flow.dot(bt)
		custom1[i * 4 + 2] = clampf(mane, 0.0, 1.0)

	var shell_index := PackedInt32Array()
	for tri in range(0, indices.size(), 3):
		if maxf(lengths[indices[tri]], maxf(lengths[indices[tri + 1]], lengths[indices[tri + 2]])) > SKIP_LEN:
			shell_index.append(indices[tri])
			shell_index.append(indices[tri + 1])
			shell_index.append(indices[tri + 2])
	if shell_index.is_empty():
		return {}
	var flags := CUSTOM_FLAGS
	if per == 8:
		flags |= Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	for slot in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TANGENT, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_BONES, Mesh.ARRAY_WEIGHTS]:
		out[slot] = arrays[slot]
	out[Mesh.ARRAY_INDEX] = shell_index
	out[Mesh.ARRAY_CUSTOM0] = custom0
	out[Mesh.ARRAY_CUSTOM1] = custom1
	var shell := ArrayMesh.new()
	shell.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out, [], {}, flags)

	var fins := _build_fins(arrays, shell_index, lengths, flows, custom1, per, profile, flags)
	var result := {"shell": shell, "fins": fins, "lengths": lengths, "material": mi.get_active_material(0)}
	_cache[key] = result
	return result


static func _length_for(bone: String, table: Dictionary) -> float:
	for part: String in ["shoulder", "upper", "lower", "foot", "toe", "tail", "neck", "head", "jaw", "ear", "lip", "chest", "breath", "spine", "pelvis", "root"]:
		if bone.contains(part):
			return float(table.get(part, 0.01))
	return 0.01


static func _is_face(bone: String) -> bool:
	return bone == "head" or bone == "jaw" or bone.begins_with("lip")


## Kierunek włosa przy kości w układzie spoczynkowym (przód zwierzęcia to -Z).
static func _hair_dir(skeleton: Skeleton3D, bone: String) -> Vector3:
	if bone.begins_with("leg_"):
		return Vector3(0.0, -1.0, 0.2).normalized()
	if bone.begins_with("ear"):
		return Vector3(0.0, 0.9, 0.45).normalized()
	if bone.begins_with("tail"):
		var idx := skeleton.find_bone(bone)
		if idx >= 0:
			var here := skeleton.get_bone_global_rest(idx).origin
			var children := skeleton.get_bone_children(idx)
			var parent := skeleton.get_bone_parent(idx)
			var d := Vector3.ZERO
			if not children.is_empty():
				d = skeleton.get_bone_global_rest(children[0]).origin - here
			elif parent >= 0:
				d = here - skeleton.get_bone_global_rest(parent).origin
			if d.length_squared() > 0.0001:
				return d.normalized()
		return Vector3.BACK
	if _is_face(bone):
		return Vector3(0.0, -0.1, 1.0).normalized()
	return Vector3(0.0, -0.45, 1.0).normalized()


## Wyspy siatki (po sklejeniu wierzchołków o tej samej pozycji): tułów, żuchwa i uszy mają futro,
## małe wyspy (oczy, zęby, pazury) nie. "holes" = środki wysp bez futra na głowie (odsłaniane oczy).
static func _fur_vertices(verts: PackedVector3Array, indices: PackedInt32Array, dominant: PackedInt32Array,
		names: PackedStringArray) -> Dictionary:
	var count := verts.size()
	var parent := PackedInt32Array()
	parent.resize(count)
	var weld: Dictionary = {}
	for i in count:
		var k := Vector3i((verts[i] * 10000.0).round())
		if weld.has(k):
			parent[i] = weld[k]
		else:
			weld[k] = i
			parent[i] = i
	for tri in range(0, indices.size(), 3):
		var a := island_root(parent, indices[tri])
		for j in [1, 2]:
			var b := island_root(parent, indices[tri + j])
			if a != b:
				parent[b] = a
	var size: Dictionary = {}
	var sum: Dictionary = {}
	for i in count:
		var r := island_root(parent, i)
		size[r] = int(size.get(r, 0)) + 1
		sum[r] = (sum.get(r, Vector3.ZERO) as Vector3) + verts[i]
	var body := -1
	for r: int in size:
		if body < 0 or size[r] > size[body]:
			body = r
	var jaw := -1
	for r: int in size:
		if r != body and names[dominant[r]] == "jaw" and (jaw < 0 or size[r] > size[jaw]):
			jaw = r
	var mask := PackedByteArray()
	mask.resize(count)
	for i in count:
		var r := island_root(parent, i)
		mask[i] = 1 if r == body or r == jaw or (names[dominant[r]].begins_with("ear") and size[r] > 60) else 0
	var holes := PackedVector3Array()
	for r: int in size:
		var bn := names[dominant[r]]
		if r != body and r != jaw and (bn == "head" or bn == "jaw") and size[r] > 20:
			holes.append((sum[r] as Vector3) / float(size[r]))
	return {"mask": mask, "holes": holes}


## Korzeń zbioru (union-find) dla wysp siatki; używa go też HairMesh.
static func island_root(parent: PackedInt32Array, i: int) -> int:
	while parent[i] != i:
		parent[i] = parent[parent[i]]
		i = parent[i]
	return i


## Karty kosmyków rozsiane po powierzchni proporcjonalnie do pola trójkątów (ziarno stałe).
static func _build_fins(arrays: Array, index: PackedInt32Array, lengths: PackedFloat32Array, flows: PackedVector3Array,
		custom1: PackedFloat32Array, per: int, profile: Dictionary, flags: int) -> ArrayMesh:
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var spacing: float = maxf(float(profile.get("fin_spacing", 0.022)), 0.008)
	var min_len: float = profile.get("fin_min_length", 0.018)
	var len_mult: float = profile.get("fin_length", 1.3)
	var width: float = profile.get("fin_width", 0.03)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4711

	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var tg := PackedFloat32Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var bo := PackedInt32Array()
	var we := PackedFloat32Array()
	var c0 := PackedFloat32Array()
	var c1 := PackedFloat32Array()
	var idx := PackedInt32Array()
	var carry := 0.0
	for tri in range(0, index.size(), 3):
		var a := index[tri]
		var b := index[tri + 1]
		var c := index[tri + 2]
		if (lengths[a] + lengths[b] + lengths[c]) / 3.0 < min_len:
			continue
		carry += (verts[b] - verts[a]).cross(verts[c] - verts[a]).length() * 0.5 / (spacing * spacing)
		while carry >= 1.0:
			carry -= 1.0
			var r1 := sqrt(rng.randf())
			var r2 := rng.randf()
			var wa := 1.0 - r1
			var wb := r1 * (1.0 - r2)
			var wc := r1 * r2
			var near := a if wa >= wb and wa >= wc else (b if wb >= wc else c)
			var p := verts[a] * wa + verts[b] * wb + verts[c] * wc
			var nor := (normals[a] * wa + normals[b] * wb + normals[c] * wc).normalized()
			var flow := flows[near] - nor * flows[near].dot(nor)
			if flow.length_squared() < 0.0001:
				continue
			# każdy kosmyk inny: kierunek, długość, szerokość, odstawanie i pochylenie na boki
			flow = flow.normalized().rotated(nor, rng.randf_range(-0.75, 0.75))
			var l := (lengths[a] * wa + lengths[b] * wb + lengths[c] * wc) * len_mult * lerpf(0.55, 1.55, pow(rng.randf(), 1.6))
			var w := width * clampf(l / 0.05, 0.35, 1.2) * rng.randf_range(0.6, 1.45)
			var tip := nor * l * rng.randf_range(0.35, 1.0) + flow * l * rng.randf_range(0.65, 1.05) \
					+ nor.cross(flow) * l * rng.randf_range(-0.3, 0.3)
			var tex := uvs[a] * wa + uvs[b] * wb + uvs[c] * wc
			var col := float(rng.randi_range(0, 3))
			var first := v.size()
			for seg in 3:
				var h := seg / 2.0
				for side in 2:
					var pos := p - nor * 0.005 + flow * (side - 0.5) * w * (1.0 - 0.25 * h) \
							+ tip * h - nor * l * 0.18 * h * h
					v.append(pos)
					n.append(nor)
					tg.append(flow.x)
					tg.append(flow.y)
					tg.append(flow.z)
					tg.append(1.0)
					uv.append(Vector2((col + side) * 0.25, 1.0 - h))
					uv2.append(tex)
					for k in per:
						bo.append(bones[near * per + k])
						we.append(weights[near * per + k])
					c0.append(p.x)
					c0.append(p.y)
					c0.append(p.z)
					c0.append(l)
					c1.append(0.0)
					c1.append(0.0)
					c1.append(custom1[near * 4 + 2])
					c1.append(0.0)
			for seg in 2:
				var q := first + seg * 2
				for o: int in [0, 1, 2, 1, 3, 2]:
					idx.append(q + o)
	var mesh := ArrayMesh.new()
	if idx.is_empty():
		return mesh
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = v
	out[Mesh.ARRAY_NORMAL] = n
	out[Mesh.ARRAY_TANGENT] = tg
	out[Mesh.ARRAY_TEX_UV] = uv
	out[Mesh.ARRAY_TEX_UV2] = uv2
	out[Mesh.ARRAY_BONES] = bo
	out[Mesh.ARRAY_WEIGHTS] = we
	out[Mesh.ARRAY_CUSTOM0] = c0
	out[Mesh.ARRAY_CUSTOM1] = c1
	out[Mesh.ARRAY_INDEX] = idx
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out, [], {}, flags)
	return mesh
