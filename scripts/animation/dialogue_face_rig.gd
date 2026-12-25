class_name DialogueFaceRig
extends RefCounted

## Twarz dialogowa: z gotowej siatki postaci robi jej kopię z rozciętymi wargami, wnętrzem ust (zęby, język),
## powiekami i blend shape'ami. Podział trójkątów jest liniowy, więc w spoczynku powierzchnia jest ta sama.
## Kopia żyje tylko na czas rozmowy (DialoguePerformer); oryginał i sklejanie strojów zostają nietknięte.
## Układ siatki: model patrzy w +Z, y w górę; punkty twarzy jak w assets/textures/proc/face_layout.py.

const MOUTH_Y: float = 1.628
const EYE_X: float = 0.033
const EYE_Y: float = 1.700
const BROW_Y: float = 1.716
const EYE_HALF: Vector2 = Vector2(0.0154, 0.0062)
const SHAPES: Array[StringName] = [&"A", &"E", &"O", &"MBP", &"FV", &"SZ", &"blink", &"brow_up", &"brow_down",
	&"sad", &"smile", &"look_l", &"look_r"]
## Grupy krawędzi do zagęszczenia: [prostokąt (|x| od, |x| do, y od, y do), docelowa długość krawędzi].
const REFINE: Array = [[0.0, 0.040, 1.604, 1.652, 0.0042], [0.018, 0.050, 1.690, 1.710, 0.0045],
	[0.0, 0.058, 1.708, 1.730, 0.008]]
const UNIT := 100000.0

static var _cache: Dictionary = {}


## Jedna powierzchnia w trakcie przeróbki: tablice wierzchołków i trójkąty.
class Surf:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var tangents := PackedFloat32Array()
	var colours := PackedColorArray()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var indices := PackedInt32Array()
	var skin := PackedByteArray()  # 1 = skóra twarzy (tylko ją ruszają miny)
	var lower := PackedByteArray()  # 1 = dolna warga (wierzchołki rozcięcia)
	var per: int = 4
	var movable := PackedInt32Array()
	var near := PackedInt32Array()  # trójkąty twarzy przy oczach i ustach (sondy)

	func index_face() -> void:
		near.clear()
		for t in range(0, indices.size(), 3):
			var a := verts[indices[t]]
			if a.y > 1.60 and a.y < 1.74 and absf(a.x) < 0.07 and a.z > 0.04 \
					and skin[indices[t]] + skin[indices[t + 1]] + skin[indices[t + 2]] == 3:
				near.append(t)

	func add_from(src: Surf, i: int) -> int:
		var at := verts.size()
		verts.append(src.verts[i])
		normals.append(src.normals[i])
		for k in 4:
			if not src.tangents.is_empty():
				tangents.append(src.tangents[i * 4 + k])
		if not src.colours.is_empty():
			colours.append(src.colours[i])
		if not src.uv.is_empty():
			uv.append(src.uv[i])
		if not src.uv2.is_empty():
			uv2.append(src.uv2[i])
		for k in per:
			bones.append(src.bones[i * per + k])
			weights.append(src.weights[i * per + k])
		skin.append(src.skin[i])
		lower.append(src.lower[i])
		return at

	## Nowy wierzchołek na krawędzi a-b w ułamku t (wagi i kości z bliższego końca).
	func mix(a: int, b: int, t: float) -> int:
		var at := add_from(self, a if t < 0.5 else b)
		verts[at] = verts[a].lerp(verts[b], t)
		normals[at] = normals[a].lerp(normals[b], t).normalized()
		if not tangents.is_empty():
			var ta := Vector3(tangents[a * 4], tangents[a * 4 + 1], tangents[a * 4 + 2])
			var tb := Vector3(tangents[b * 4], tangents[b * 4 + 1], tangents[b * 4 + 2])
			var tm := ta.lerp(tb, t).normalized()
			tangents[at * 4] = tm.x
			tangents[at * 4 + 1] = tm.y
			tangents[at * 4 + 2] = tm.z
		if not colours.is_empty():
			colours[at] = colours[a].lerp(colours[b], t)
		if not uv.is_empty():
			uv[at] = uv[a].lerp(uv[b], t)
		if not uv2.is_empty():
			uv2[at] = uv2[a].lerp(uv2[b], t)
		skin[at] = mini(skin[a], skin[b])
		return at


## Kształt ust postaci: {"w": połowa szerokości, "droop": opad kącików} (data/dialogue/faces.json).
static func mouth_line(x: float, spec: Dictionary) -> float:
	var w := float(spec.get("w", 0.023))
	var droop := float(spec.get("droop", 0.0012))
	var k := minf(absf(x) / w, 1.0)
	var y := MOUTH_Y - 0.0002
	if k < 0.4:
		return y + 0.0008 * (k / 0.4)
	return lerpf(MOUTH_Y + 0.0006, MOUTH_Y - droop, (k - 0.4) / 0.6)


## mesh: siatka postaci (wszystkie powierzchnie), is_skin: Callable(powierzchnia, UV2) -> bool.
## Zwraca ArrayMesh z blend shape'ami (ostatnia powierzchnia = wnętrze ust) albo null, gdy brak twarzy.
static func build(mesh: ArrayMesh, is_skin: Callable, spec: Dictionary, head_bind: int, key: String) -> ArrayMesh:
	if _cache.has(key):
		return _cache[key]
	var surfs: Array[Surf] = []
	var face_surfs: Array[Surf] = []
	for s in mesh.get_surface_count():
		var surf := _read(mesh, s, is_skin)
		surfs.append(surf)
		if surf.skin.has(1):
			face_surfs.append(surf)
	if face_surfs.is_empty():
		push_warning("DialogueFaceRig: %s bez skóry twarzy — usta zostają zamknięte" % key)
		return null
	for surf in face_surfs:
		for i in 3:
			_refine(surf)
		_cut_mouth(surf, spec)
		surf.index_face()
	var out := ArrayMesh.new()
	out.blend_shape_mode = Mesh.BLEND_SHAPE_MODE_NORMALIZED
	for shape in SHAPES:
		out.add_blend_shape(shape)
	var lips := _add_eyelids(face_surfs, spec)
	for s in surfs.size():
		var surf := surfs[s]
		surf.movable.clear()
		for i in surf.verts.size():
			var p := surf.verts[i]
			if surf.skin[i] == 1 and surf.lower[i] != 2 and p.y > 1.57 and p.y < 1.75 and p.z > 0.035:
				surf.movable.append(i)
		var shapes: Array = []
		for shape in SHAPES:
			shapes.append(_shape_arrays(surf, shape, spec, lips))
		var flags := Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS if surf.per == 8 else 0
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _arrays(surf), shapes, {}, flags)
		out.surface_set_material(out.get_surface_count() - 1, mesh.surface_get_material(s))
		out.surface_set_name(out.get_surface_count() - 1, "s%d" % s)
	_add_mouth(out, face_surfs, spec, head_bind)
	_cache[key] = out
	return out


static func _read(mesh: ArrayMesh, s: int, is_skin: Callable) -> Surf:
	var a := mesh.surface_get_arrays(s)
	var out := Surf.new()
	out.verts = a[Mesh.ARRAY_VERTEX]
	out.normals = a[Mesh.ARRAY_NORMAL]
	if a[Mesh.ARRAY_TANGENT] != null:
		out.tangents = a[Mesh.ARRAY_TANGENT]
	if a[Mesh.ARRAY_COLOR] != null:
		out.colours = a[Mesh.ARRAY_COLOR]
	if a[Mesh.ARRAY_TEX_UV] != null:
		out.uv = a[Mesh.ARRAY_TEX_UV]
	if a[Mesh.ARRAY_TEX_UV2] != null:
		out.uv2 = a[Mesh.ARRAY_TEX_UV2]
	out.bones = a[Mesh.ARRAY_BONES]
	out.weights = a[Mesh.ARRAY_WEIGHTS]
	out.indices = a[Mesh.ARRAY_INDEX]
	@warning_ignore("integer_division")
	out.per = out.bones.size() / maxi(1, out.verts.size())
	out.skin.resize(out.verts.size())
	out.lower.resize(out.verts.size())
	for i in out.verts.size():
		var p := out.verts[i]
		if p.y > 1.56 and p.y < 1.79 and absf(p.x) < 0.085 and p.z > 0.0:
			var layer := out.uv2[i] if not out.uv2.is_empty() else Vector2.ZERO
			out.skin[i] = 1 if bool(is_skin.call(s, layer)) else 0
	return out


static func _arrays(s: Surf) -> Array:
	var a: Array = []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = s.verts
	a[Mesh.ARRAY_NORMAL] = s.normals
	if not s.tangents.is_empty():
		a[Mesh.ARRAY_TANGENT] = s.tangents
	if not s.colours.is_empty():
		a[Mesh.ARRAY_COLOR] = s.colours
	if not s.uv.is_empty():
		a[Mesh.ARRAY_TEX_UV] = s.uv
	if not s.uv2.is_empty():
		a[Mesh.ARRAY_TEX_UV2] = s.uv2
	a[Mesh.ARRAY_BONES] = s.bones
	a[Mesh.ARRAY_WEIGHTS] = s.weights
	a[Mesh.ARRAY_INDEX] = s.indices
	return a


static func _key(p: Vector3) -> Vector3i:
	return Vector3i(roundi(p.x * UNIT), roundi(p.y * UNIT), roundi(p.z * UNIT))


static func _edge(a: Vector3i, b: Vector3i) -> Array:
	return [a, b] if a < b else [b, a]


static func _front(s: Surf, i: int, j: int, k: int) -> bool:
	return s.skin[i] == 1 and s.skin[j] == 1 and s.skin[k] == 1 and s.verts[i].z + s.verts[j].z + s.verts[k].z > 0.12


static func _refine(s: Surf) -> void:
	var marks := {}
	for t in range(0, s.indices.size(), 3):
		var tri := [s.indices[t], s.indices[t + 1], s.indices[t + 2]]
		if not _front(s, tri[0], tri[1], tri[2]):
			continue
		for e in 3:
			var a := s.verts[tri[e]]
			var b := s.verts[tri[(e + 1) % 3]]
			var mid := (a + b) * 0.5
			for r: Array in REFINE:
				if absf(mid.x) >= float(r[0]) and absf(mid.x) < float(r[1]) and mid.y > float(r[2]) and mid.y < float(r[3]) \
						and a.distance_to(b) > float(r[4]):
					marks[_edge(_key(a), _key(b))] = 0.5
					break
	_split(s, marks)


## Dzieli trójkąty na oznaczonych krawędziach (klucz = para pozycji, t liczone od mniejszej), bez szczelin.
static func _split(s: Surf, marks: Dictionary) -> void:
	if marks.is_empty():
		return
	var made := {}
	var out := PackedInt32Array()
	for t in range(0, s.indices.size(), 3):
		var v := [s.indices[t], s.indices[t + 1], s.indices[t + 2]]
		var m := [-1, -1, -1]
		if s.skin[v[0]] + s.skin[v[1]] + s.skin[v[2]] == 0:
			out.append_array(v)
			continue
		for e in 3:
			var a: int = v[e]
			var b: int = v[(e + 1) % 3]
			var ka := _key(s.verts[a])
			var kb := _key(s.verts[b])
			var edge := _edge(ka, kb)
			if not marks.has(edge):
				continue
			var pair := Vector2i(mini(a, b), maxi(a, b))
			if not made.has(pair):
				var from := a if ka == edge[0] else b
				made[pair] = s.mix(from, b if from == a else a, float(marks[edge]))
			m[e] = made[pair]
		var count := 0
		for e in 3:
			count += 1 if m[e] >= 0 else 0
		if count == 0:
			out.append_array(v)
		elif count == 3:
			out.append_array([v[0], m[0], m[2], m[0], v[1], m[1], m[2], m[1], v[2], m[0], m[1], m[2]])
		else:
			# Obrót tak, by krawędź 0 była oznaczona, a przy dwóch — krawędzie 0 i 1.
			var r := 0
			for e in 3:
				if m[e] >= 0 and (count == 1 or m[(e + 1) % 3] >= 0):
					r = e
					break
			var a: int = v[r]
			var b: int = v[(r + 1) % 3]
			var c: int = v[(r + 2) % 3]
			var ab: int = m[r]
			if count == 1:
				out.append_array([a, ab, c, ab, b, c])
			else:
				var bc: int = m[(r + 1) % 3]
				out.append_array([ab, b, bc])
				if s.verts[a].distance_squared_to(s.verts[bc]) < s.verts[ab].distance_squared_to(s.verts[c]):
					out.append_array([a, ab, bc, a, bc, c])
				else:
					out.append_array([a, ab, c, ab, bc, c])
	s.indices = out


static func _cut_mouth(s: Surf, spec: Dictionary) -> void:
	var w := float(spec.get("w", 0.023))
	var marks := {}
	for t in range(0, s.indices.size(), 3):
		if not _front(s, s.indices[t], s.indices[t + 1], s.indices[t + 2]):
			continue
		for e in 3:
			var a := s.verts[s.indices[t + e]]
			var b := s.verts[s.indices[t + (e + 1) % 3]]
			if absf(a.x) > w + 0.008 and absf(b.x) > w + 0.008:
				continue
			var edge := _edge(_key(a), _key(b))
			var p := Vector3(edge[0]) / UNIT
			var q := Vector3(edge[1]) / UNIT
			var fp := p.y - mouth_line(p.x, spec)
			var fq := q.y - mouth_line(q.x, spec)
			if fp * fq < 0.0 and absf(fp) > 0.00025 and absf(fq) > 0.00025:
				marks[edge] = clampf(fp / (fp - fq), 0.05, 0.95)
	_split(s, marks)
	# Wierzchołki tuż przy linii dosuwamy na linię, żeby rozcięcie było równe.
	for i in s.verts.size():
		var p := s.verts[i]
		if s.skin[i] == 1 and absf(p.x) < w + 0.008 and p.z > 0.04:
			var line := mouth_line(p.x, spec)
			if absf(p.y - line) <= 0.00045:
				s.verts[i] = Vector3(p.x, line, p.z)
	var dup := {}
	for t in range(0, s.indices.size(), 3):
		var i0 := s.indices[t]
		var i1 := s.indices[t + 1]
		var i2 := s.indices[t + 2]
		if not _front(s, i0, i1, i2):
			continue
		var c := (s.verts[i0] + s.verts[i1] + s.verts[i2]) / 3.0
		if c.y >= mouth_line(c.x, spec) or absf(c.x) > w + 0.004 or c.y < MOUTH_Y - 0.03:
			continue
		for e in 3:
			var i := s.indices[t + e]
			var p := s.verts[i]
			if absf(p.x) < w - 0.0006 and absf(p.y - mouth_line(p.x, spec)) < 0.00005:
				if not dup.has(i):
					var j := s.add_from(s, i)
					s.lower[j] = 1
					dup[i] = j
				s.indices[t + e] = dup[i]


static func _smooth(e0: float, e1: float, x: float) -> float:
	return smoothstep(e0, e1, x)


## Przesunięcie punktu skóry dla danej miny. below: punkt należy do dolnej wargi i żuchwy.
static func displace(p: Vector3, below: bool, shape: StringName, spec: Dictionary) -> Vector3:
	var w := float(spec.get("w", 0.023))
	var line := mouth_line(p.x, spec)
	var d := Vector3.ZERO
	var ax := absf(p.x)
	var sx := signf(p.x)
	var front := _smooth(0.035, 0.065, p.z)
	if front <= 0.0:
		return d
	var dy := p.y - line
	# Profile ust: otwarcie przy linii warg, szeroki ruch żuchwy niżej, wpływ przy kącikach.
	var lens := pow(maxf(0.0, 1.0 - pow(ax / w, 2.0)), 0.65)
	var jaw := lerpf(lens, 1.0 - _smooth(0.018, 0.052, ax), _smooth(0.0, 0.017, -dy)) * _smooth(1.572, 1.596, p.y)
	var lip := exp(-pow(dy / 0.0075, 2.0))
	var across := exp(-pow(ax / (w * 1.15), 4.0))
	var corner := exp(-pow((ax - w) / 0.008, 2.0)) * exp(-pow(dy / 0.009, 2.0))
	var upper := (1.0 - _smooth(0.001, 0.012, dy)) * lens
	var open := 0.0
	var lift := 0.0
	match shape:
		&"A":
			open = 0.0138
			lift = 0.0017
			d.x -= sx * corner * 0.0012
		&"E":
			open = 0.0064
			lift = 0.0012
			d.x += sx * corner * 0.0030
			d.z -= corner * 0.0012
		&"O":
			var k := exp(-pow(ax / (w * 1.25), 4.0)) * exp(-pow(dy / 0.012, 2.0))
			d.x -= p.x * 0.34 * k
			d.z += 0.0040 * k
			open = 0.0100
			lift = 0.0022
			lens = pow(maxf(0.0, 1.0 - pow(ax / (w * 0.8), 2.0)), 0.5)
			jaw = lerpf(lens, 1.0 - _smooth(0.015, 0.048, ax), _smooth(0.0, 0.017, -dy)) * _smooth(1.572, 1.596, p.y)
			upper = (1.0 - _smooth(0.001, 0.012, dy)) * lens
		&"MBP":
			d.y += (1.0 if below else -1.0) * 0.0011 * lip * across
			d.z -= 0.0016 * lip * across
			d.x += sx * corner * 0.0006
		&"FV":
			open = 0.0040
			lift = 0.0026
			if below:
				d.z -= 0.0042 * lip * across
				d.y += 0.0016 * lip * across
		&"SZ":
			open = 0.0044
			lift = 0.0016
			d.x += sx * corner * 0.0018
		&"sad":
			d.y -= corner * 0.0042
			d.y += 0.0009 * exp(-pow(ax / 0.012, 2.0)) * exp(-pow((dy + 0.011) / 0.008, 2.0))
			var bx := exp(-pow((ax - 0.012) / 0.012, 2.0)) * exp(-pow((p.y - BROW_Y - 0.002) / 0.010, 2.0))
			var bo := exp(-pow((ax - 0.048) / 0.012, 2.0)) * exp(-pow((p.y - BROW_Y) / 0.009, 2.0))
			d.y += 0.0058 * bx - 0.0022 * bo
		&"smile":
			d.y += corner * 0.0030
			d.x += sx * corner * 0.0022
			d.y += 0.0016 * exp(-pow((ax - 0.042) / 0.014, 2.0)) * exp(-pow((p.y - 1.660) / 0.014, 2.0))
		&"brow_up":
			d.y += 0.0062 * exp(-pow((p.y - BROW_Y - 0.003) / 0.011, 2.0)) * (1.0 - _smooth(0.042, 0.062, ax))
		&"brow_down":
			var b := exp(-pow((p.y - BROW_Y) / 0.0085, 2.0)) * exp(-pow((ax - 0.014) / 0.017, 2.0))
			d.y -= 0.0052 * b
			d.x -= sx * 0.0018 * b
		&"look_l", &"look_r":
			# Przesunięcie rysunku tęczówki po powiece: kąciki stoją, środek oka jedzie w bok.
			var ex := (ax - EYE_X) if sx >= 0.0 else (EYE_X - ax)
			var eye := exp(-pow(ex / 0.0060, 4.0) - pow((p.y - EYE_Y) / 0.0050, 4.0))
			d.x += (0.0024 if shape == &"look_l" else -0.0024) * eye
	if open > 0.0:
		if below:
			d.y -= open * jaw
			d.z -= open * jaw * 0.22
		else:
			d.y += lift * upper
	return d * front


static func _is_below(s: Surf, i: int, spec: Dictionary) -> bool:
	var p := s.verts[i]
	if s.lower[i] == 1:
		return true
	var line := mouth_line(p.x, spec)
	# Sam punkt na linii (bez duplikatu) to kąciki i górna warga.
	return p.y < line - 0.00005


static func _shape_arrays(s: Surf, shape: StringName, spec: Dictionary, lids: Dictionary) -> Array:
	var verts := s.verts.duplicate()
	for i in s.movable:
		var p := verts[i]
		verts[i] = p + displace(p, _is_below(s, i, spec), shape, spec)
	if shape == &"blink":
		for i: int in lids.get(s, {}):
			verts[i] = lids[s][i]
	var a: Array = []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = verts
	a[Mesh.ARRAY_NORMAL] = s.normals
	if not s.tangents.is_empty():
		a[Mesh.ARRAY_TANGENT] = s.tangents
	return a


## Punkt powierzchni skóry pod rzutem (x, y): [wierzchołki trójkąta, współrzędne barycentryczne, z] albo [].
static func _probe(s: Surf, x: float, y: float) -> Array:
	var best: Array = []
	var p := Vector2(x, y)
	for t in s.near:
		var i := s.indices[t]
		var j := s.indices[t + 1]
		var k := s.indices[t + 2]
		var a := Vector2(s.verts[i].x, s.verts[i].y)
		var b := Vector2(s.verts[j].x, s.verts[j].y)
		var c := Vector2(s.verts[k].x, s.verts[k].y)
		var den := (b - a).cross(c - a)
		if absf(den) < 1e-10:
			continue
		var u := (p - a).cross(c - a) / den
		var v := (b - a).cross(p - a) / den
		if u < -0.001 or v < -0.001 or u + v > 1.001:
			continue
		var z := s.verts[i].z * (1.0 - u - v) + s.verts[j].z * u + s.verts[k].z * v
		if best.is_empty() or z > float(best[2]):
			best = [[i, j, k], Vector3(1.0 - u - v, u, v), z]
	return best


static func _sample_normal(s: Surf, hit: Array, at: int) -> void:
	var t: Array = hit[0]
	var w: Vector3 = hit[1]
	s.normals[at] = (s.normals[t[0]] * w.x + s.normals[t[1]] * w.y + s.normals[t[2]] * w.z).normalized()


static func _sample(s: Surf, hit: Array, at: int) -> void:
	var t: Array = hit[0]
	var w: Vector3 = hit[1]
	_sample_normal(s, hit, at)
	if not s.uv.is_empty():
		s.uv[at] = s.uv[t[0]] * w.x + s.uv[t[1]] * w.y + s.uv[t[2]] * w.z
	if not s.uv2.is_empty():
		s.uv2[at] = s.uv2[t[0]] * w.x + s.uv2[t[1]] * w.y + s.uv2[t[2]] * w.z
	if not s.colours.is_empty():
		s.colours[at] = s.colours[t[0]] * w.x + s.colours[t[1]] * w.y + s.colours[t[2]] * w.z


## Powieki: w spoczynku zwinięte i schowane pod skórą, w "blink" zsunięte na oko. Skóra brana znad oka.
## Zwraca {Surf: {indeks: pozycja przy zamkniętym oku}}.
static func _add_eyelids(surfs: Array[Surf], spec: Dictionary) -> Dictionary:
	var out := {}
	var rgb: Array = spec.get("lid", [1.0, 1.0, 1.0])
	var tint := Color(float(rgb[0]), float(rgb[1]), float(rgb[2]))
	const COLS := 8
	const ROWS := 5
	for s in surfs:
		for side: float in [1.0, -1.0]:
			if _probe(s, side * EYE_X, EYE_Y).is_empty():
				continue
			var grid: Array = []
			for r in ROWS:
				var row: Array = []
				for c in COLS + 1:
					var u := lerpf(-1.0, 1.0, float(c) / COLS)
					var arch := sqrt(maxf(0.0, 1.0 - u * u * 0.92))
					var x := side * EYE_X + u * EYE_HALF.x
					var top := EYE_Y + EYE_HALF.y * arch
					var bottom := EYE_Y - EYE_HALF.y * 0.80 * arch
					var f := float(r) / (ROWS - 1)
					var surf_hit := _probe(s, x, lerpf(top, bottom, f))
					var top_hit := _probe(s, x, top + 0.0004)
					# "lid_from" [wysokość, rozrzut]: skąd (względem oka) brać skórę powieki; gracz bierze spod oka, bo nad
					# okiem na atlasie są włoski brwi.
					var from: Array = spec.get("lid_from", [0.0078, 0.0058])
					var skin_hit := _probe(s, x, EYE_Y + float(from[0]) + float(from[1]) * f)
					if surf_hit.is_empty() or top_hit.is_empty() or skin_hit.is_empty():
						return out
					var at := s.add_from(s, (skin_hit[0] as Array)[0])
					_sample(s, skin_hit, at)
					if not s.colours.is_empty():
						s.colours[at] = s.colours[at] * tint
					var front_z := float(surf_hit[2])
					_sample_normal(s, surf_hit, at)
					s.normals[at] = (s.normals[at] * 0.75 + Vector3(u * 0.10, 0.12 - f * 0.22, 0.25)).normalized()
					if r == ROWS - 2 and not s.colours.is_empty():
						s.colours[at] = s.colours[at] * Color(0.75, 0.70, 0.68)
					if r == ROWS - 1 and not s.colours.is_empty():
						s.colours[at] = s.colours[at] * Color(0.22, 0.17, 0.16)
					s.verts[at] = Vector3(x, top, float(top_hit[2]) - 0.0024)
					s.lower[at] = 2
					var lid: Dictionary = out.get_or_add(s, {})
					lid[at] = Vector3(x, lerpf(top + 0.0004, bottom, f), front_z + 0.0021 + 0.0005 * arch * sin(f * PI))
					row.append(at)
				grid.append(row)
			for r in ROWS - 1:
				for c in COLS:
					var a: int = grid[r][c]
					var b: int = grid[r][c + 1]
					var d: int = grid[r + 1][c]
					var e: int = grid[r + 1][c + 1]
					# Godot: przód = zgodnie z ruchem wskazówek zegara patrząc z przodu.
					s.indices.append_array([a, b, e, a, e, d])
	return out


## Wnętrze ust: worek za wargami, zęby i język, w całości na kości głowy.
@warning_ignore("integer_division")
static func _add_mouth(out: ArrayMesh, surfs: Array[Surf], spec: Dictionary, head_bind: int) -> void:
	var w := float(spec.get("w", 0.023))
	# Głębokość warg wzdłuż linii (z siatki).
	var depth := {}
	const N := 12
	for i in N + 1:
		var x := lerpf(-w, w, float(i) / N)
		var z := -1.0
		for surf in surfs:
			for dy: float in [0.0004, -0.0004, 0.0012, -0.0012]:
				var hit := _probe(surf, x * 0.995, mouth_line(x, spec) + dy)
				if not hit.is_empty():
					z = maxf(z, float(hit[2]))
					break
		if z < 0.0:
			return
		depth[i] = z
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colours := PackedColorArray()
	var indices := PackedInt32Array()
	var follow: Array = []  # sposób ruchu wierzchołka: [punkt odniesienia, czy dolny, udział]
	var add := func(p: Vector3, col: Color, ref: Vector3, below: bool, share: float) -> int:
		verts.append(p)
		normals.append(Vector3(0.0, 0.0, 1.0))
		colours.append(col)
		follow.append([ref, below, share])
		return verts.size() - 1
	var strip := func(a: Array, b: Array) -> void:
		for i in a.size() - 1:
			indices.append_array([a[i], a[i + 1], b[i + 1], a[i], b[i + 1], b[i]])
	var yellow := float(spec.get("teeth_age", 0.0))
	var enamel := Color(0.80, 0.75, 0.63).lerp(Color(0.64, 0.52, 0.32), yellow)
	# Worek: brzeg warg → wnętrze → tylna ściana.
	var rings: Array = []
	for lower: bool in [false, true]:
		var side := -1.0 if lower else 1.0
		var steps := [[0.0005, 0.0, Color(0.20, 0.070, 0.062)], [0.0065, 0.0055, Color(0.11, 0.036, 0.032)],
				[0.0190, 0.0068, Color(0.045, 0.016, 0.015)], [0.0250, 0.0005, Color(0.014, 0.006, 0.006)]]
		var cols: Array = []
		for step: Array in steps:
			var ring: Array = []
			for i in N + 1:
				var x := lerpf(-w, w, float(i) / N)
				var line := mouth_line(x, spec)
				var k := sqrt(maxf(0.0, 1.0 - pow(x / w, 2.0)))
				var lip := Vector3(x, line, depth[i])
				var inner := float(step[0]) > 0.02
				ring.append(add.call(Vector3(x * (1.0 - float(step[0]) * 6.0), line + side * float(step[1]) * k,
						float(depth[i]) - float(step[0])), step[2], lip, lower, 0.55 if inner else 1.0))
			cols.append(ring)
		rings.append(cols)
	for half in 2:
		for r in (rings[half] as Array).size() - 1:
			if half == 0:
				strip.call(rings[0][r + 1], rings[0][r])
			else:
				strip.call(rings[1][r], rings[1][r + 1])
	strip.call(rings[0][3], rings[1][3])
	# Zęby: łuk tuż za wargami; co drugi słupek ciemniejszy rysuje szpary.
	for lower: bool in [false, true]:
		var top: Array = []
		var bottom: Array = []
		const T := 24
		for i in T + 1:
			var u := lerpf(-1.0, 1.0, float(i) / T)
			var x := u * w * (0.70 if lower else 0.76)
			var line := mouth_line(x, spec)
			var z := float(depth[N >> 1]) - 0.0036 - 0.0075 * u * u - (0.0014 if lower else 0.0)
			var gap := i % 3 == 0
			var col := enamel * (0.40 if gap else 1.0 - 0.25 * absf(u))
			if yellow > 0.6 and not lower and i >= 15 and i <= 17:
				col = Color(0.03, 0.012, 0.01)  # brak zęba
			col.a = 1.0
			var ya := line - 0.0026 if lower else line + 0.0044
			var yb := line - 0.0080 if lower else line - 0.0028 - (0.0004 if gap else 0.0)
			var ref := Vector3(0.0, line - 0.012, float(depth[N >> 1]))
			top.append(add.call(Vector3(x, ya, z), col * (0.75 if not lower else 1.0), ref, lower, 1.0))
			bottom.append(add.call(Vector3(x, yb, z), col * (0.75 if lower else 1.0), ref, lower, 1.0))
		strip.call(top, bottom)
	# Język: wypukły płat na dnie.
	var tongue: Array = []
	for r in 4:
		var row: Array = []
		for i in 9:
			var u := lerpf(-1.0, 1.0, float(i) / 8)
			var f := float(r) / 3.0
			var line := mouth_line(0.0, spec)
			var y := line - 0.0078 + 0.0034 * (1.0 - u * u) * sin(PI * (0.25 + 0.6 * f))
			var z := float(depth[N >> 1]) - 0.0090 - 0.012 * f - 0.003 * u * u
			var col := Color(0.34, 0.11, 0.10).lerp(Color(0.13, 0.04, 0.04), f) * (1.0 - 0.35 * absf(u))
			if i == 4:
				col *= 0.8
			col.a = 1.0
			row.append(add.call(Vector3(u * w * 0.62, y, z), col, Vector3(0.0, line - 0.012, float(depth[N >> 1])), true, 0.82))
		tongue.append(row)
	for r in 3:
		strip.call(tongue[r + 1], tongue[r])
	var shapes: Array = []
	for shape in SHAPES:
		var moved := verts.duplicate()
		for i in moved.size():
			var ref: Vector3 = follow[i][0]
			var d := displace(ref, follow[i][1], shape, spec)
			if shape in [&"look_l", &"look_r", &"brow_up", &"brow_down"]:
				d = Vector3.ZERO
			moved[i] = verts[i] + d * float(follow[i][2])
		var a: Array = []
		a.resize(Mesh.ARRAY_MAX)
		a[Mesh.ARRAY_VERTEX] = moved
		a[Mesh.ARRAY_NORMAL] = normals
		shapes.append(a)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colours
	arrays[Mesh.ARRAY_INDEX] = indices
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	for i in verts.size():
		bones.append_array([head_bind, 0, 0, 0])
		weights.append_array([1.0, 0.0, 0.0, 0.0])
	arrays[Mesh.ARRAY_BONES] = bones
	arrays[Mesh.ARRAY_WEIGHTS] = weights
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, shapes)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 0.55
	mat.metallic_specular = 0.25
	out.surface_set_material(out.get_surface_count() - 1, mat)
	out.surface_set_name(out.get_surface_count() - 1, "usta")
