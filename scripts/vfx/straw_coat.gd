class_name StrawCoat
extends RefCounted

## Słoma na stogach (assets/models/farm/haystack.glb) w technice futra wilka: powłoki ze źdźbłami ułożonymi
## wzdłuż stożka, kępki na dolnych brzegach obu warstw strzechy i przy ziemi, pojedyncze sterczące źdźbła.
## Jedna siatka i materiały na wszystkie stogi; LOD przez visibility_range (progi futra, data/fur_hair.json),
## więc bez skryptu co klatkę. Model, kolizje i sceny bez zmian. Wpięcie: StrawCoat.apply(świat).

const MODEL := "res://assets/models/farm/haystack.glb"
const SHELL_SHADER := "res://shaders/straw_shell.gdshader"
const CARD_SHADER := "res://shaders/straw_card.gdshader"
const STRANDS := "res://assets/textures/fur/straw_strands.png"
const CARDS := "res://assets/textures/fur/straw_card.png"
const LAYERS := {"medium": 4, "high": 6, "ultra": 6}
const LENGTH := 0.055 ## grubość luźnej słomy nad bryłą (m)
const PEG_Y := 1.86 ## wyżej wystaje drewniany kołek: bez słomy
const META := &"straw_coat"
const NODE_PREFIX := "Straw"

static var _cache: Dictionary = {}
static var _worlds: Array[WeakRef] = []


static func clear_cache() -> void:
	_cache.clear()


## Dokłada słomę wszystkim stogom pod root; zwraca ich liczbę. Jakość „off” nie dokłada nic.
static func apply(root: Node) -> int:
	_worlds.append(weakref(root))
	return _dress(root)


## Po zmianie jakości futra: zdejmuje słomę i zakłada w nowej.
static func refresh_all() -> void:
	var list := _worlds
	_worlds = []
	for ref in list:
		var root := ref.get_ref() as Node
		if root == null:
			continue
		for stack in stacks(root):
			for mi: MeshInstance3D in stack.get_meta(META, []):
				if is_instance_valid(mi):
					mi.get_parent().remove_child(mi)
					mi.queue_free()
			stack.remove_meta(META)
		apply(root)


static func stacks(root: Node) -> Array[Node]:
	var out: Array[Node] = []
	var queue: Array[Node] = [root]
	while not queue.is_empty():
		var node: Node = queue.pop_back()
		if node.scene_file_path == MODEL:
			out.append(node)
		else:
			queue.append_array(node.get_children())
	return out


static func _dress(root: Node) -> int:
	var q := FurCoat.quality()
	if not LAYERS.has(q):
		return 0
	var count := 0
	for stack in stacks(root):
		if stack.has_meta(META):
			continue
		var found := stack.find_children("*", "MeshInstance3D", true, false)
		if found.is_empty():
			continue
		var source := found[0] as MeshInstance3D
		var built := _build(source.mesh, q)
		if built.is_empty():
			continue
		var lod: Dictionary = FurCoat.data().get("lod", {})
		var half_m: float = lod.get("half_m", 9.5)
		var end_m: float = lod.get("end_m", 25.0)
		var added: Array = []
		added.append(_instance(source, built["shell"], built["full"], NODE_PREFIX + "Near", 0.0, half_m))
		added.append(_instance(source, built["shell"], built["half"], NODE_PREFIX + "Far", half_m, end_m))
		added.append(_instance(source, built["cards"], built["card_mat"], NODE_PREFIX + "Cards", 0.0, end_m + 8.0))
		stack.set_meta(META, added)
		count += 1
	return count


static func _instance(source: MeshInstance3D, mesh: Mesh, mat: Material, node_name: String, begin: float,
		end: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_begin = begin
	mi.visibility_range_end = end
	source.add_child(mi)
	return mi


static func _colour(m: Material) -> Color:
	if m is ShaderMaterial:
		return (m as ShaderMaterial).get_shader_parameter("albedo_color")
	return (m as BaseMaterial3D).albedo_color


## Siatki i materiały wspólne dla wszystkich stogów w danej jakości.
static func _build(mesh: Mesh, q: String) -> Dictionary:
	var key := "%s|%s" % [mesh.get_rid(), q]
	if _cache.has(key):
		return _cache[key]
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var index := PackedInt32Array()
	var rims: Array = []  # [a, b]: dolne krawędzie ścian bocznych
	for s in mesh.get_surface_count():
		var m := mesh.surface_get_material(s)
		var mat_name := m.resource_name.to_lower()
		if not (mat_name.contains("straw") or mat_name.contains("thatch")):
			continue
		var arrays := mesh.surface_get_arrays(s)
		var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var first := verts.size()
		for i in v.size():
			verts.append(v[i])
		for tri in range(0, idx.size(), 3):
			var p := [v[idx[tri]], v[idx[tri + 1]], v[idx[tri + 2]]]
			var face := ((p[2] as Vector3) - (p[0] as Vector3)).cross((p[1] as Vector3) - (p[0] as Vector3)).normalized()
			if absf(face.y) > 0.95:
				continue  # denka stożków
			for k in 3:
				index.append(first + idx[tri + k])
				var a: Vector3 = p[k]
				var b: Vector3 = p[(k + 1) % 3]
				var c: Vector3 = p[(k + 2) % 3]
				if absf(a.y - b.y) < 0.06 and c.y > maxf(a.y, b.y) + 0.2:
					rims.append([a, b])
	if index.is_empty():
		return {}
	# normalne uśrednione po położeniu: powłoki nie rozchodzą się na krawędziach ścian
	var sums := {}
	for tri in range(0, index.size(), 3):
		var a := verts[index[tri]]
		var face := (verts[index[tri + 2]] - a).cross(verts[index[tri + 1]] - a)
		for k in 3:
			var at := Vector3i((verts[index[tri + k]] * 500.0).round())
			sums[at] = (sums.get(at, Vector3.ZERO) as Vector3) + face
	var tangents := PackedFloat32Array()
	var custom := PackedFloat32Array()
	for i in verts.size():
		var p := verts[i]
		var n := (sums.get(Vector3i((p * 500.0).round()), Vector3.UP) as Vector3).normalized()
		normals.append(n)
		var flow := Vector3.DOWN - n * Vector3.DOWN.dot(n)
		flow = flow.normalized() if flow.length_squared() > 0.001 else Vector3.RIGHT
		tangents.append_array(PackedFloat32Array([flow.x, flow.y, flow.z, 1.0]))
		var length := LENGTH * (1.0 - smoothstep(PEG_Y - 0.22, PEG_Y, p.y))
		# przy ziemi słoma nie wchodzi pod teren
		custom.append_array(PackedFloat32Array([p.x, p.y, p.z, length * lerpf(0.5, 1.0, smoothstep(0.0, 0.25, p.y))]))
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = verts
	a[Mesh.ARRAY_NORMAL] = normals
	a[Mesh.ARRAY_TANGENT] = tangents
	a[Mesh.ARRAY_CUSTOM0] = custom
	a[Mesh.ARRAY_INDEX] = index
	var shell := ArrayMesh.new()
	shell.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a, [], {},
			Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	# barwy obu warstw strzechy różnią się: powłoka bierze barwę z wysokości (środek = thatch)
	var tones := _tones(mesh)
	var layers: int = LAYERS[q]
	var out := {"shell": shell, "cards": _cards(rims, tones), "full": _chain(layers, 1, tones),
			"half": _chain(layers, 2, tones)}
	var card := ShaderMaterial.new()
	card.shader = load(CARD_SHADER) as Shader
	card.set_shader_parameter("card_tex", load(CARDS))
	out["card_mat"] = card
	_cache[key] = out
	return out


## [barwa słomy, barwa strzechy] z materiałów modelu.
static func _tones(mesh: Mesh) -> Array[Color]:
	var out: Array[Color] = [Color(0.7, 0.55, 0.25), Color(0.6, 0.45, 0.2)]
	for s in mesh.get_surface_count():
		var m := mesh.surface_get_material(s)
		var mat_name := m.resource_name.to_lower()
		if mat_name.contains("straw"):
			out[0] = _colour(m)
		elif mat_name.contains("thatch"):
			out[1] = _colour(m)
	return out


static func _chain(layers: int, step: int, tones: Array[Color]) -> ShaderMaterial:
	var head: ShaderMaterial = null
	var tail: ShaderMaterial = null
	var priority := 0
	for i in range(layers, -1, -1):
		if step == 2 and i % 2 == 1:
			continue
		var m := ShaderMaterial.new()
		m.shader = load(SHELL_SHADER) as Shader
		m.render_priority = priority
		m.set_shader_parameter("layer", float(i) / float(layers))
		m.set_shader_parameter("straw_color", tones[0])
		m.set_shader_parameter("thatch_color", tones[1])
		m.set_shader_parameter("strand_tex", load(STRANDS))
		priority += 1
		if head == null:
			head = m
		else:
			tail.next_pass = m
		tail = m
	return head


## Kępki na krawędziach (co ok. 9 cm) i sterczące źdźbła; ziarno stałe, wspólne dla stogów.
static func _cards(rims: Array, tones: Array[Color]) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5309
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var tg := PackedFloat32Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var col := PackedColorArray()
	var custom := PackedFloat32Array()
	var idx := PackedInt32Array()
	var add := func(root: Vector3, along: Vector3, across: Vector3, up: Vector3, length: float, width: float,
			column: float, tint: Color) -> void:
		var first := v.size()
		for seg in 3:
			var h := seg / 2.0
			for side in 2:
				var half := width * 0.5 * (side * 2 - 1)
				if column < 0.0:
					half *= 1.0 - 0.8 * h  # źdźbło zwęża się ku końcowi
				v.append(root + along * length * h + across * half + Vector3.DOWN * length * 0.12 * h * h)
				n.append(up)
				tg.append_array(PackedFloat32Array([along.x, along.y, along.z, 1.0]))
				uv.append(Vector2((column + side) * 0.25 if column >= 0.0 else -1.0, h))
				uv2.append(Vector2(h, 0.0))
				col.append(tint)
				custom.append_array(PackedFloat32Array([root.x, root.y, root.z, 0.0]))
		for seg in 2:
			var q := first + seg * 2
			for o: int in [0, 2, 1, 1, 2, 3]:
				idx.append(q + o)
	for rim: Array in rims:
		var a: Vector3 = rim[0]
		var b: Vector3 = rim[1]
		var edge := b - a
		var steps := maxi(2, int(edge.length() / 0.075))
		for i in steps:
			var p := a + edge * ((i + rng.randf()) / steps)
			var out := Vector3(p.x, 0.0, p.z).normalized()
			var ground := p.y < 0.2
			# barwa warstwy, z której kępka wyrasta (pas strzechy w środku stogu)
			var tone := tones[1] if p.y > 0.3 and p.y < 0.9 else tones[0]
			var tint := tone.srgb_to_linear() * rng.randf_range(0.85, 1.12)
			var across := edge.normalized()
			var along := (out * (0.8 if ground else 0.42) + Vector3.DOWN * (0.25 if ground else 0.9)
					+ across * rng.randf_range(-0.3, 0.3)).normalized()
			var root := p + out * 0.03 + Vector3(0.0, 0.11 if ground else 0.035, 0.0)
			add.call(root, along, across, out, rng.randf_range(0.11, 0.2), rng.randf_range(0.08, 0.14),
					float(rng.randi_range(0, 3)), tint)
			if rng.randf() < 0.5:
				# pojedyncze źdźbło sterczące poza kępkę
				var stray := (out * rng.randf_range(0.5, 1.0) + Vector3.DOWN * rng.randf_range(-0.15, 0.8)
						+ across * rng.randf_range(-0.6, 0.6)).normalized()
				add.call(root, stray, stray.cross(out).normalized(), out, rng.randf_range(0.14, 0.27), 0.009, -1.0, tint * 1.1)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_NORMAL] = n
	arrays[Mesh.ARRAY_TANGENT] = tg
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = uv2
	arrays[Mesh.ARRAY_COLOR] = col
	arrays[Mesh.ARRAY_CUSTOM0] = custom
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	return mesh
