class_name EnemyNavBaker
extends NavigationRegion3D

## Siatka nawigacji przeciwników AI wypiekana w tle wokół gracza (świat ma 2048 × 1151 m, więc bez
## jednej wielkiej siatki). Źródło: wysokości terenu z siatki co GRID_STEP m (bez głębokiej wody)
## + kolizje statyczne świata (domy, mury, skały). Nowy wypiek, gdy gracz odejdzie o REBAKE_DISTANCE m.
## Przeciwnicy pytają NavigationServer3D o najkrótszą ścieżkę; bez gotowej siatki biegną wprost.

signal baked(center: Vector3, bake_ms: float)

# TODO(blocker: B19): rozmiar obszaru nawigacji i próg ponownego wypieku.
const HALF_EXTENT: float = 90.0
const REBAKE_DISTANCE: float = 40.0
const GRID_STEP: float = 2.0
const DEEP_WATER_Y: float = -0.9

## Wysokość gruntu (x, z) -> y.
var height_fn: Callable = Callable()
## Rozmiar obszaru i próg ponownego wypieku; świat mniejszy niż obszar wypieka się raz wokół fixed_center.
var half_extent: float = HALF_EXTENT
var rebake_distance: float = REBAKE_DISTANCE
var fixed_center: Vector3 = Vector3.INF
## Komórki terenu w całości poniżej tej wysokości to głęboka woda.
var deep_water_y: float = DEEP_WATER_Y
## Korzeń świata, z którego zbieramy kolizje statyczne (bez ciał postaci i terenu).
var obstacle_root: Node = null
## Węzły pomijane przy zbieraniu przeszkód (np. ciało terenu z kolizją wysokości).
var exclude_nodes: Array[Node] = []

var baking: bool = false
var bake_count: int = 0
var last_center: Vector3 = Vector3.INF
var last_bake_ms: float = 0.0

var _obstacles: Array[Dictionary] = []
var _obstacles_collected: bool = false
var _bake_started_usec: int = 0
var _pending_center: Vector3 = Vector3.ZERO


func _init() -> void:
	var nm := NavigationMesh.new()
	_configure(nm)
	navigation_mesh = nm


static func _configure(nm: NavigationMesh) -> void:
	nm.cell_size = 0.25
	nm.cell_height = 0.25
	nm.agent_radius = 0.5
	nm.agent_height = 1.75
	nm.agent_max_climb = 0.5
	nm.agent_max_slope = 46.0
	nm.region_min_size = 4.0
	nm.edge_max_error = 1.6


func map_rid() -> RID:
	return get_world_3d().navigation_map if is_inside_tree() else RID()


func needs_bake(center: Vector3) -> bool:
	if baking:
		return false
	if last_center == Vector3.INF:
		return true
	return Vector2(center.x - last_center.x, center.z - last_center.z).length() > rebake_distance


func update_center(center: Vector3) -> void:
	if fixed_center != Vector3.INF:
		center = fixed_center
	if needs_bake(center):
		bake_around(center)


func bake_around(center: Vector3) -> void:
	if baking or not height_fn.is_valid():
		return
	if not _obstacles_collected:
		collect_obstacles()
	baking = true
	_pending_center = center
	_bake_started_usec = Time.get_ticks_usec()
	var src := NavigationMeshSourceGeometryData3D.new()
	src.add_faces(_terrain_faces(center), Transform3D.IDENTITY)
	for ob in _obstacles:
		var xf: Transform3D = ob["xform"]
		if Vector2(xf.origin.x - center.x, xf.origin.z - center.z).length() < half_extent + float(ob["radius"]):
			src.add_faces(ob["faces"] as PackedVector3Array, xf)
	var nm := NavigationMesh.new()
	_configure(nm)
	nm.filter_baking_aabb = AABB(Vector3(center.x - half_extent, -50.0, center.z - half_extent), Vector3(half_extent * 2.0, 400.0, half_extent * 2.0))
	NavigationServer3D.bake_from_source_geometry_data_async(nm, src, _on_baked.bind(nm))


func _on_baked(nm: NavigationMesh) -> void:
	# Callback może przyjść z wątku wypieku: podmiana siatki w głównym wątku.
	call_deferred("_apply_baked", nm)


func _apply_baked(nm: NavigationMesh) -> void:
	navigation_mesh = nm
	baking = false
	bake_count += 1
	last_center = _pending_center
	last_bake_ms = float(Time.get_ticks_usec() - _bake_started_usec) / 1000.0
	baked.emit(last_center, last_bake_ms)


## Trójkąty terenu wokół środka; komórki całe w głębokiej wodzie są pomijane (rzeki do brodzenia zostają).
func _terrain_faces(center: Vector3) -> PackedVector3Array:
	var n := int(ceil(half_extent * 2.0 / GRID_STEP)) + 1
	var x0 := snappedf(center.x - half_extent, GRID_STEP)
	var z0 := snappedf(center.z - half_extent, GRID_STEP)
	var hs := PackedFloat32Array()
	hs.resize(n * n)
	for j in n:
		for i in n:
			hs[j * n + i] = float(height_fn.call(x0 + i * GRID_STEP, z0 + j * GRID_STEP))
	var faces := PackedVector3Array()
	for j in n - 1:
		for i in n - 1:
			var h00 := hs[j * n + i]
			var h10 := hs[j * n + i + 1]
			var h01 := hs[(j + 1) * n + i]
			var h11 := hs[(j + 1) * n + i + 1]
			if maxf(maxf(h00, h10), maxf(h01, h11)) < deep_water_y:
				continue
			var x := x0 + i * GRID_STEP
			var z := z0 + j * GRID_STEP
			var p00 := Vector3(x, h00, z)
			var p10 := Vector3(x + GRID_STEP, h10, z)
			var p01 := Vector3(x, h01, z + GRID_STEP)
			var p11 := Vector3(x + GRID_STEP, h11, z + GRID_STEP)
			# Kolejność wierzchołków jak w Godot (normalna w górę).
			faces.append_array([p00, p10, p01, p10, p11, p01])
	return faces


## Zbiera kształty kolizji statycznych świata (raz; świat jest statyczny).
func collect_obstacles() -> void:
	_obstacles.clear()
	_obstacles_collected = true
	if obstacle_root == null:
		return
	var stack: Array[Node] = [obstacle_root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node in exclude_nodes or node is CharacterBody3D:
			continue
		if node is CollisionShape3D and node.get_parent() is StaticBody3D:
			var cs := node as CollisionShape3D
			if cs.shape != null and not cs.disabled and not (cs.shape is HeightMapShape3D) and not (cs.shape is WorldBoundaryShape3D):
				# Trójkąty kształtu liczone raz na CPU (bez odczytu siatek z GPU przy każdym wypieku).
				var faces := PackedVector3Array()
				var radius := 1.0
				if cs.shape is BoxShape3D:
					var size := (cs.shape as BoxShape3D).size
					faces = box_faces(size)
					radius = size.length() * 0.5
				elif cs.shape is ConcavePolygonShape3D:
					# Siatka modelu (np. zamek Z-01): trójkąty wprost z kształtu.
					faces = (cs.shape as ConcavePolygonShape3D).get_faces()
					var ab := AABB()
					for k in faces.size():
						ab = AABB(faces[k], Vector3.ZERO) if k == 0 else ab.expand(faces[k])
					radius = ab.size.length() * 0.5 + ab.get_center().length()
				else:
					var dm := cs.shape.get_debug_mesh()
					if dm != null:
						faces = dm.get_faces()
						radius = dm.get_aabb().size.length() * 0.5
				if not faces.is_empty():
					var xf := cs.global_transform
					var sc := xf.basis.get_scale().abs()
					_obstacles.append({"xform": xf, "faces": faces, "radius": radius * maxf(sc.x, maxf(sc.y, sc.z))})
		stack.append_array(node.get_children())


func obstacle_count() -> int:
	return _obstacles.size()


## 12 trójkątów prostopadłościanu o środku w (0, 0, 0).
static func box_faces(size: Vector3) -> PackedVector3Array:
	var h := size * 0.5
	var c: Array[Vector3] = []
	for i in 8:
		c.append(Vector3(h.x if i & 1 else -h.x, h.y if i & 2 else -h.y, h.z if i & 4 else -h.z))
	var quads := [[0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]]
	var out := PackedVector3Array()
	for q: Array in quads:
		out.append_array([c[q[0]], c[q[1]], c[q[2]], c[q[0]], c[q[2]], c[q[3]]])
	return out
