extends RefCounted

## Okolica poza grywalnym kwadratem 200 x 200 m: łagodne zalesione wzgórza zamiast pustej równiny po horyzont.
## Tylko widok (bez kolizji, bez cieni, bez zmiany danych Terrain3D i bez zapisu do sceny); gracza zatrzymuje
## WorldBoundary. Najbliższy pas drzew to zwykłe węzły, więc VegLod daje im trzy poziomy; dalej same impostory.
## Używane przez preload (bez class_name).

const VegLod := preload("res://scripts/world/veg_lod.gd")
const HOLDER := "Okolica"
const MAP_HALF: float = 100.0
const OUTER: float = 460.0
const STEP: float = 14.0
## Pas drzew jako węzły [m za granicą]; dalej impostory.
const NODE_BELT: float = 45.0
## Szerokość przejścia od krawędzi terenu do wzgórz [m].
const RIM_WIDTH: float = 10.0
const SEED: int = 7421
const GROUND_ALBEDO := "res://assets/textures/terrain_v2/damp_meadow_grass_alb_ht.png"
const KINDS: Array[StringName] = [&"conifer", &"conifer", &"conifer", &"deciduous", &"autumn_tree"]


static func build(world: Node3D) -> Node3D:
	if world.has_node(HOLDER):
		return world.get_node(HOLDER) as Node3D
	var holder := Node3D.new()
	holder.name = HOLDER
	world.add_child(holder)
	var noise := FastNoiseLite.new()
	noise.seed = SEED
	noise.frequency = 0.0065
	noise.fractal_octaves = 3
	var mat := _ground_material()
	holder.add_child(_hills(noise, mat))
	var terrain := world.get_node_or_null("Terrain/Terrain3D")
	var data: Object = terrain.get("data") if terrain != null else null
	holder.add_child(_rim(noise, data, mat))
	_trees(holder, noise, data)
	return holder


## Odległość od grywalnego kwadratu [m]; 0 wewnątrz.
static func outside(x: float, z: float) -> float:
	return Vector2(maxf(absf(x) - MAP_HALF, 0.0), maxf(absf(z) - MAP_HALF, 0.0)).length()


## Wysokość wzgórz: przy granicy tuż pod równiną, dalej do ok. 40 m; zewnętrzny brzeg schodzi pod ziemię.
static func height(noise: FastNoiseLite, x: float, z: float) -> float:
	var d := outside(x, z)
	var rise := smoothstep(12.0, 190.0, d)
	var edge := 1.0 - smoothstep(OUTER - 170.0, OUTER - 105.0, d)
	return -0.4 + rise * edge * (17.0 + 27.0 * noise.get_noise_2d(x, z) + 7.0 * noise.get_noise_2d(x * 3.1, z * 3.1))


## Grunt za mapą: przy samej granicy wysokość krawędzi terenu, po RIM_WIDTH metrach już wzgórza.
static func ground(noise: FastNoiseLite, data: Object, x: float, z: float) -> float:
	var w := smoothstep(0.0, RIM_WIDTH, outside(x, z))
	var far := height(noise, x, z)
	if w >= 1.0 or data == null:
		return far
	var edge := float(data.call("get_height", Vector3(clampf(x, -99.9, 99.9), 0.0, clampf(z, -99.9, 99.9))))
	if is_nan(edge):
		edge = 0.0
	return lerpf(edge, far, w) + noise.get_noise_2d(x * 9.0, z * 9.0) * 3.0 * w * (1.0 - w)


static func _ground_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = load(GROUND_ALBEDO)
	mat.vertex_color_use_as_albedo = true
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	mat.uv1_scale = Vector3.ONE * 0.11
	mat.roughness = 1.0
	mat.metallic_specular = 0.15
	return mat


## Pas łączący krawędź terenu ze wzgórzami na całym obwodzie: teren przy granicy bywa niżej (wąwóz do -7,7 m)
## albo wyżej niż wzgórza, a bez tego pasa widać pod nimi pustkę.
static func _rim(noise: FastNoiseLite, data: Object, mat: Material) -> MeshInstance3D:
	const ROWS := 6
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var lo := -OUTER + floorf((OUTER - MAP_HALF) / STEP) * STEP - 3.0  # 3 m zakładki pod wzgórza
	var hi := -OUTER + ceilf((OUTER + MAP_HALF) / STEP) * STEP + STEP + 3.0
	var inner := [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]
	var outer := [Vector2(lo, lo), Vector2(hi, lo), Vector2(hi, hi), Vector2(lo, hi)]
	var n := int(MAP_HALF * 2.0)
	var points := PackedVector3Array()
	for side in 4:
		for i in n:
			var t := float(i) / float(n)
			var a := (inner[side] as Vector2).lerp(inner[(side + 1) % 4], t) * MAP_HALF
			var b := (outer[side] as Vector2).lerp(outer[(side + 1) % 4], t)
			for r in ROWS + 1:
				var p := a.lerp(b, float(r) / float(ROWS))
				var y := ground(noise, data, p.x, p.y)
				if r == 0:
					p *= 0.998  # lekki zakład pod teren
					if data != null:
						var edge := float(data.call("get_height", Vector3(p.x, 0.0, p.y)))
						y = (0.0 if is_nan(edge) else edge) - 0.15
				elif r == ROWS:
					y -= 0.5  # i pod wzgórza
				points.append(Vector3(p.x, y, p.y))
	var total := n * 4
	for i in total:
		var j := (i + 1) % total
		for r in ROWS:
			var q := [points[i * (ROWS + 1) + r], points[j * (ROWS + 1) + r], points[i * (ROWS + 1) + r + 1], points[j * (ROWS + 1) + r + 1]]
			for k: int in [0, 2, 1, 1, 2, 3]:
				var tone := 0.5 + 0.22 * noise.get_noise_2d((q[k] as Vector3).x * 2.3 + 900.0, (q[k] as Vector3).z * 2.3)
				st.set_color(Color(tone, tone * 1.02, tone * 0.92))
				st.set_smooth_group(0)
				st.add_vertex(q[k])
	st.index()
	st.generate_normals()
	st.set_material(mat)
	var mi := MeshInstance3D.new()
	mi.name = "Krawedz"
	mi.mesh = st.commit()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	return mi


static func _hills(noise: FastNoiseLite, mat: Material) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := int(ceil(OUTER * 2.0 / STEP))
	for j in n:
		for i in n:
			var x := -OUTER + i * STEP
			var z := -OUTER + j * STEP
			# Przy samej mapie zamiast wzgórz jest pas _rim; komórki stykające się z mapą są zbędne.
			if minf(minf(outside(x, z), outside(x + STEP, z)), minf(outside(x, z + STEP), outside(x + STEP, z + STEP))) < 0.5:
				continue
			for q: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]:
				var px := x + q.x * STEP
				var pz := z + q.y * STEP
				var e := 6.0
				st.set_normal(Vector3(height(noise, px - e, pz) - height(noise, px + e, pz), 2.0 * e,
						height(noise, px, pz - e) - height(noise, px, pz + e)).normalized())
				var tone := 0.5 + 0.22 * noise.get_noise_2d(px * 2.3 + 900.0, pz * 2.3)
				st.set_color(Color(tone, tone * 1.02, tone * 0.92))
				st.add_vertex(Vector3(px, height(noise, px, pz), pz))
	st.index()
	st.set_material(mat)
	var mi := MeshInstance3D.new()
	mi.name = "Wzgorza"
	mi.mesh = st.commit()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	return mi


static func _trees(holder: Node3D, noise: FastNoiseLite, data: Object) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var belt := Node3D.new()
	belt.name = "Pas"
	holder.add_child(belt)
	var cells: Dictionary = {}  # [gatunek, Vector2i] -> Array[Transform3D]
	var spacing := 7.5
	var n := int(300.0 * 2.0 / spacing)
	for j in n:
		for i in n:
			var x := -300.0 + (i + rng.randf_range(0.05, 0.95)) * spacing
			var z := -300.0 + (j + rng.randf_range(0.05, 0.95)) * spacing
			var pick := rng.randf()
			var kind: StringName = KINDS[rng.randi() % KINDS.size()]
			var sc := rng.randf_range(0.9, 1.5)
			var yaw := rng.randf() * TAU
			var d := outside(x, z)
			if d < 4.0:
				continue
			# Lasy z polanami; daleko rzadziej, bo korony i tak się zlewają.
			var wood := noise.get_noise_2d(x * 1.7 - 400.0, z * 1.7 + 250.0)
			if pick > clampf(0.55 + wood * 1.6, 0.05, 0.92) * lerpf(1.0, 0.6, clampf(d / 200.0, 0.0, 1.0)):
				continue
			var xf := Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(sc, sc * rng.randf_range(0.95, 1.2), sc)),
					Vector3(x, ground(noise, data, x, z) - 0.2, z))
			if d < NODE_BELT:
				var mi := MeshInstance3D.new()
				mi.mesh = load(VegLod.model_path(kind))
				mi.transform = xf
				mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
				belt.add_child(mi)
			else:
				var key := [kind, Vector2i((Vector2(x, z) / 120.0).floor())]
				if not cells.has(key):
					cells[key] = []
				(cells[key] as Array).append(xf)
	var materials: Dictionary = {}
	for key: Array in cells:
		var kind: StringName = key[0]
		var mesh := VegLod.far_mesh(kind)
		if not materials.has(kind):
			var mat := (mesh.surface_get_material(0) as ShaderMaterial).duplicate() as ShaderMaterial
			mat.set_shader_parameter("far_begin", 0.0)  # nie ma tu bliższych poziomów
			materials[kind] = mat
		var center := Vector3.ZERO
		for xf: Transform3D in cells[key]:
			center += xf.origin / float((cells[key] as Array).size())
		var cell := VegLod._cell(holder, "Daleko_%s_%d_%d" % [kind, (key[1] as Vector2i).x, (key[1] as Vector2i).y], mesh, cells[key], center)
		cell.material_override = materials[kind]
		cell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
