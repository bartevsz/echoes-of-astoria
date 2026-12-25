extends RefCounted

## Woda widziana oczami ryb: siatka co `cell` metrów z lustrem (z siatek Woda_* węzła Rivers) i dnem (z prawdziwych
## wysokości terenu). Wszystko mierzone przy wczytaniu, więc zmiana rzek lub rzeźby nie wymaga zmian w kodzie.
## Główny wątek zbiera dane (`gather`), ciężką część (`compute`) wolno liczyć w wątku roboczym: nie dotyka węzłów.
## Używane przez preload (bez class_name). Nic tu nie zmienia terenu ani wody.

const DRY: float = -1000.0

var cell: float = 0.25
var origin := Vector2.ZERO
var w: int = 0
var h: int = 0
## Lustro wody [m] (DRY poza wodą), dno [m], odległość od brzegu lub kamienia [m] (0 = nie dla ryb).
var surf := PackedFloat32Array()
var bed := PackedFloat32Array()
var room := PackedFloat32Array()
## Prąd [m/s] i spadek lustra na siatce co `FLOW_CELL` metrów.
const FLOW_CELL: float = 1.0
var flow := PackedVector2Array()
var slope := PackedFloat32Array()
var fw: int = 0
var fh: int = 0

var ready: bool = false
var gather_usec: int = 0
var compute_usec: int = 0

var _verts := PackedVector3Array()
var _idx := PackedInt32Array()
var _spacing: float = 0.78125
var _lat_x0: int = 0
var _lat_z0: int = 0
var _lat_w: int = 0
var _lat := PackedFloat32Array()
var _stones: Array[PackedVector2Array] = []
var _stone_y: PackedVector2Array = PackedVector2Array()
var _paths: Array[PackedVector2Array] = []
var _path_reach := PackedFloat32Array()
var _wet_min: float = 0.1
var _flow_cfg: Dictionary = {}


## water_meshes: siatki lustra; stones: siatki brył w wodzie; height_fn(x, z) -> wysokość gruntu [m];
## spacing: rozstaw wierzchołków terenu [m]; paths: osie rzek od źródła do ujścia, reach: zasięg osi [m].
func gather(water_meshes: Array[MeshInstance3D], stones: Array[MeshInstance3D], height_fn: Callable, spacing: float,
		paths: Array[PackedVector2Array], reach: PackedFloat32Array, cfg: Dictionary) -> bool:
	var t0 := Time.get_ticks_usec()
	cell = float(cfg.get("cell_m", 0.25))
	_wet_min = float(cfg.get("wet_min_m", 0.1))
	_flow_cfg = cfg.get("current", {})
	_spacing = spacing
	_paths = paths
	_path_reach = reach
	for mi: MeshInstance3D in water_meshes:
		if mi.mesh == null:
			continue
		var xf := mi.global_transform
		for s: int in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(s)
			var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var base := _verts.size()
			_verts.append_array(xf * v)
			if arrays[Mesh.ARRAY_INDEX] != null:
				for i: int in (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array):
					_idx.append(base + i)
			else:
				for i: int in v.size():
					_idx.append(base + i)
	if _idx.is_empty():
		return false
	var lo := _verts[0]
	var hi := _verts[0]
	for v: Vector3 in _verts:
		lo = lo.min(v)
		hi = hi.max(v)
	origin = Vector2(floorf(lo.x) - 1.0, floorf(lo.z) - 1.0)
	w = ceili((hi.x + 1.0 - origin.x) / cell) + 1
	h = ceili((hi.z + 1.0 - origin.y) / cell) + 1
	# Wysokości terenu tylko w węzłach siatki terenu pod wodą (resztę pomija test NAN).
	_lat_x0 = floori(lo.x / spacing) - 1
	_lat_z0 = floori(lo.z / spacing) - 1
	_lat_w = ceili(hi.x / spacing) + 2 - _lat_x0
	var lat_h := ceili(hi.z / spacing) + 2 - _lat_z0
	_lat.resize(_lat_w * lat_h)
	_lat.fill(NAN)
	for v: Vector3 in _verts:
		var i0 := floori(v.x / spacing) - _lat_x0
		var j0 := floori(v.z / spacing) - _lat_z0
		for j: int in range(j0, j0 + 2):
			for i: int in range(i0, i0 + 2):
				var k := j * _lat_w + i
				if is_nan(_lat[k]):
					var g := float(height_fn.call((_lat_x0 + i) * spacing, (_lat_z0 + j) * spacing))
					_lat[k] = 1000.0 if is_nan(g) else g
	_gather_stones(stones, lo, hi)
	gather_usec = Time.get_ticks_usec() - t0
	return true


## Obrys bryły z góry (otoczka wypukła) i jej zakres wysokości.
func _gather_stones(stones: Array[MeshInstance3D], lo: Vector3, hi: Vector3) -> void:
	var cache: Dictionary = {}
	for mi: MeshInstance3D in stones:
		if mi.mesh == null:
			continue
		var box := mi.global_transform * mi.mesh.get_aabb()
		if box.end.x < lo.x or box.position.x > hi.x or box.end.z < lo.z or box.position.z > hi.z \
				or box.end.y < lo.y - 3.0 or box.position.y > hi.y:
			continue
		if not cache.has(mi.mesh):
			var all := PackedVector3Array()
			for s: int in mi.mesh.get_surface_count():
				all.append_array(mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX])
			cache[mi.mesh] = all
		var pts := PackedVector2Array()
		for v: Vector3 in mi.global_transform * (cache[mi.mesh] as PackedVector3Array):
			pts.append(Vector2(v.x, v.z))
		_stones.append(Geometry2D.convex_hull(pts))
		_stone_y.append(Vector2(box.position.y, box.end.y))


func compute() -> void:
	var t0 := Time.get_ticks_usec()
	surf.resize(w * h)
	surf.fill(DRY)
	bed.resize(w * h)
	bed.fill(1000.0)
	room.resize(w * h)
	room.fill(0.0)
	_raster_surface()
	for k: int in surf.size():
		if surf[k] > DRY and surf[k] - bed[k] >= _wet_min:
			room[k] = 100.0
	_block_stones()
	_distance_field()
	_compute_flow()
	_verts = PackedVector3Array()
	_idx = PackedInt32Array()
	_lat = PackedFloat32Array()
	compute_usec = Time.get_ticks_usec() - t0
	ready = true


func _raster_surface() -> void:
	for t: int in range(0, _idx.size(), 3):
		var a := _verts[_idx[t]]
		var b := _verts[_idx[t + 1]]
		var c := _verts[_idx[t + 2]]
		var den := (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
		if absf(den) < 1e-9:
			continue
		var i0 := ceili((minf(a.x, minf(b.x, c.x)) - origin.x) / cell - 0.001)
		var i1 := floori((maxf(a.x, maxf(b.x, c.x)) - origin.x) / cell + 0.001)
		var j0 := ceili((minf(a.z, minf(b.z, c.z)) - origin.y) / cell - 0.001)
		var j1 := floori((maxf(a.z, maxf(b.z, c.z)) - origin.y) / cell + 0.001)
		for j: int in range(j0, j1 + 1):
			var z := origin.y + j * cell
			for i: int in range(i0, i1 + 1):
				var x := origin.x + i * cell
				var u := ((b.z - c.z) * (x - c.x) + (c.x - b.x) * (z - c.z)) / den
				var v := ((c.z - a.z) * (x - c.x) + (a.x - c.x) * (z - c.z)) / den
				if u < -0.001 or v < -0.001 or u + v > 1.001:
					continue
				var y := u * a.y + v * b.y + (1.0 - u - v) * c.y
				var k := j * w + i
				if surf[k] == DRY:
					surf[k] = y
					bed[k] = _ground(x, z)
				else:
					surf[k] = minf(surf[k], y)  # styk dwóch rzek: liczy się niższe lustro


## Dno z ostrożnością: wyższy z dwóch możliwych podziałów oczka terenu na trójkąty.
func _ground(x: float, z: float) -> float:
	var fx := x / _spacing
	var fz := z / _spacing
	var i := floori(fx)
	var j := floori(fz)
	var u := fx - i
	var v := fz - j
	var k := (j - _lat_z0) * _lat_w + i - _lat_x0
	if k < 0 or k + _lat_w + 1 >= _lat.size():
		return 1000.0
	var a := _lat[k]
	var b := _lat[k + 1]
	var c := _lat[k + _lat_w]
	var d := _lat[k + _lat_w + 1]
	if is_nan(a) or is_nan(b) or is_nan(c) or is_nan(d):
		return 1000.0
	var g1 := (a + (b - a) * u + (d - b) * v) if u > v else (a + (d - c) * u + (c - a) * v)
	var g2 := (a + (b - a) * u + (c - a) * v) if u + v < 1.0 else (d + (c - d) * (1.0 - u) + (b - d) * (1.0 - v))
	return maxf(g1, g2)


func _block_stones() -> void:
	for s: int in _stones.size():
		var hull := _stones[s]
		if hull.size() < 3:
			continue
		var lo := hull[0]
		var hi := hull[0]
		for p: Vector2 in hull:
			lo = lo.min(p)
			hi = hi.max(p)
		var i0 := maxi(floori((lo.x - origin.x) / cell), 0)
		var i1 := mini(ceili((hi.x - origin.x) / cell), w - 1)
		var j0 := maxi(floori((lo.y - origin.y) / cell), 0)
		var j1 := mini(ceili((hi.y - origin.y) / cell), h - 1)
		for j: int in range(j0, j1 + 1):
			for i: int in range(i0, i1 + 1):
				var k := j * w + i
				if room[k] <= 0.0 or _stone_y[s].x > surf[k] or _stone_y[s].y < bed[k]:
					continue
				if Geometry2D.is_point_in_polygon(origin + Vector2(i, j) * cell, hull):
					room[k] = 0.0


## Odległość do najbliższego suchego lub zajętego punktu (dwa przebiegi, metryka 1 / 1,414).
func _distance_field() -> void:
	var d1 := cell
	var d2 := cell * 1.41421
	for j: int in range(1, h - 1):
		for i: int in range(1, w - 1):
			var k := j * w + i
			if room[k] > 0.0:
				room[k] = minf(room[k], minf(minf(room[k - 1], room[k - w]) + d1, minf(room[k - w - 1], room[k - w + 1]) + d2))
	for j: int in range(h - 2, 0, -1):
		for i: int in range(w - 2, 0, -1):
			var k := j * w + i
			if room[k] > 0.0:
				room[k] = minf(room[k], minf(minf(room[k + 1], room[k + w]) + d1, minf(room[k + w + 1], room[k + w - 1]) + d2))


## Kierunek prądu: wzdłuż osi rzeki, a tam, gdzie osi brak, w dół spadku lustra. Szybkość ze wzoru Manninga.
func _compute_flow() -> void:
	var n_man := float(_flow_cfg.get("manning_n", 0.06))
	var v_min := float(_flow_cfg.get("min_ms", 0.03))
	var v_max := float(_flow_cfg.get("max_ms", 0.55))
	fw = ceili(w * cell / FLOW_CELL) + 1
	fh = ceili(h * cell / FLOW_CELL) + 1
	flow.resize(fw * fh)
	slope.resize(fw * fh)
	for j: int in fh:
		for i: int in fw:
			var p := origin + Vector2(i, j) * FLOW_CELL
			var k := index(p.x, p.y)
			if k < 0 or surf[k] == DRY:
				continue
			var dir := Vector2.ZERO
			var best := INF
			for r: int in _paths.size():
				var pts := _paths[r]
				for q: int in pts.size() - 1:
					if absf(pts[q].x - p.x) > 12.0 or absf(pts[q].y - p.y) > 12.0:
						continue
					var d := p.distance_to(Geometry2D.get_closest_point_to_segment(p, pts[q], pts[q + 1]))
					if d < best and d < _path_reach[r]:
						best = d
						dir = (pts[q + 1] - pts[q]).normalized()
			var g := _surface_gradient(p)
			if dir == Vector2.ZERO:
				dir = -g.normalized() if g.length() > 0.002 else Vector2.ZERO
			# Mały spadek liczony wzdłuż osi, bo w poprzek lustro ma kilkumilimetrowe nierówności.
			var s := maxf(-g.dot(dir), 0.0)
			slope[j * fw + i] = g.length()
			var depth := clampf(surf[k] - bed[k], 0.05, 1.5)
			var shape := clampf(1.2 / maxf(room[k] * 0.5, 1.2), 0.0, 1.0)  # szeroko = wolno
			flow[j * fw + i] = dir * clampf(sqrt(s) * pow(depth, 0.667) / n_man * shape, v_min, v_max)


func _surface_gradient(p: Vector2) -> Vector2:
	const R := 3.0
	var g := Vector2.ZERO
	var x0 := surface_at(p.x - R, p.y)
	var x1 := surface_at(p.x + R, p.y)
	var z0 := surface_at(p.x, p.y - R)
	var z1 := surface_at(p.x, p.y + R)
	var c := surface_at(p.x, p.y)
	if x0 > DRY and x1 > DRY:
		g.x = (x1 - x0) / (2.0 * R)
	elif x0 > DRY:
		g.x = (c - x0) / R
	elif x1 > DRY:
		g.x = (x1 - c) / R
	if z0 > DRY and z1 > DRY:
		g.y = (z1 - z0) / (2.0 * R)
	elif z0 > DRY:
		g.y = (c - z0) / R
	elif z1 > DRY:
		g.y = (z1 - c) / R
	return g


# --- odczyt (szybkie, wołane co krok ryby) --------------------------------------------------------------------

## Numer najbliższego punktu siatki albo -1 poza nią.
func index(x: float, z: float) -> int:
	var i := int((x - origin.x) / cell + 0.5)
	var j := int((z - origin.y) / cell + 0.5)
	if i < 1 or j < 1 or i >= w - 1 or j >= h - 1:
		return -1
	return j * w + i


func surface_at(x: float, z: float) -> float:
	var k := index(x, z)
	return surf[k] if k >= 0 else DRY


func depth_at(x: float, z: float) -> float:
	var k := index(x, z)
	return surf[k] - bed[k] if k >= 0 and surf[k] > DRY else 0.0


func room_at(x: float, z: float) -> float:
	var k := index(x, z)
	return room[k] if k >= 0 else 0.0


## Dno z interpolacją; sensowne tylko w wodzie (room > 0).
func bed_at(x: float, z: float) -> float:
	var fx := (x - origin.x) / cell
	var fz := (z - origin.y) / cell
	var i := int(fx)
	var j := int(fz)
	if i < 0 or j < 0 or i >= w - 1 or j >= h - 1:
		return 1000.0
	var u := fx - i
	var v := fz - j
	var k := j * w + i
	return (bed[k] * (1.0 - u) + bed[k + 1] * u) * (1.0 - v) + (bed[k + w] * (1.0 - u) + bed[k + w + 1] * u) * v


## Dno (x) i lustro (y) w jednym odczycie, dla punktu w wodzie.
func column(x: float, z: float) -> Vector2:
	var fx := (x - origin.x) / cell
	var fz := (z - origin.y) / cell
	var i := int(fx)
	var j := int(fz)
	if i < 0 or j < 0 or i >= w - 1 or j >= h - 1:
		return Vector2(1000.0, DRY)
	var u := fx - i
	var v := fz - j
	var k := j * w + i
	return Vector2((bed[k] * (1.0 - u) + bed[k + 1] * u) * (1.0 - v) + (bed[k + w] * (1.0 - u) + bed[k + w + 1] * u) * v,
			surf[k if u + v < 1.0 else k + w + 1])


## Czy ryba potrzebująca głębokości `depth` i odstępu `clear` od brzegu zmieści się w punkcie.
func fits(x: float, z: float, depth: float, clear: float) -> bool:
	var i := int((x - origin.x) / cell + 0.5)
	var j := int((z - origin.y) / cell + 0.5)
	if i < 1 or j < 1 or i >= w - 1 or j >= h - 1:
		return false
	var k := j * w + i
	return room[k] >= clear and surf[k] - bed[k] >= depth


func flow_at(x: float, z: float) -> Vector2:
	var i := int((x - origin.x) / FLOW_CELL + 0.5)
	var j := int((z - origin.y) / FLOW_CELL + 0.5)
	if i < 0 or j < 0 or i >= fw or j >= fh:
		return Vector2.ZERO
	return flow[j * fw + i]


func slope_at(x: float, z: float) -> float:
	var i := int((x - origin.x) / FLOW_CELL + 0.5)
	var j := int((z - origin.y) / FLOW_CELL + 0.5)
	return slope[j * fw + i] if i >= 0 and j >= 0 and i < fw and j < fh else 0.0
