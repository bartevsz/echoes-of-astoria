class_name PropScatterPlanner
extends RefCounted

## Czysty, deterministyczny planner kontekstowego rozmieszczania rekwizytów na całej wyspie
## Terra Incognita (2048 x 1151 m). Zero zależności od węzłów sceny — operuje na TerrainData,
## mapach splat/water oraz liście przeszkód budynkowych (OBB / okręgi) z WorldDressing.

const CATALOG_PATH := "res://data/terrain/props_catalog.json"
const SPLAT_PATH := "res://data/terrain/terra_incognita_splat.png"
const WATER_PATH := "res://data/terrain/terra_incognita_water.png"

const MIN_WATER_CLEARANCE_M: float = 0.45
const MAX_WATER_MASK: float = 0.35
const MIN_PROP_GAP_M: float = 0.45
const OBSTACLE_MARGIN_M: float = 0.06
const WALL_HUG_GAP_M: float = 0.05
const SPAWN_CLEAR_RADIUS_M: float = 6.0
const WELL_CLEAR_RADIUS_M: float = 5.0
const CAVE_MOUTH_CLEAR_RADIUS_M: float = 3.5
const MAX_TILT_DEG: float = 8.0
const HASH_CELL_SIZE: float = 4.0

const PAD_RADIUS := {"city": 34.0, "town": 24.0, "castle": 26.0, "cave": 10.0}

var scatter_seed: int = 73911
var density: float = 1.0
var max_instances: int = 2400

var catalog: Array[Dictionary] = []
var catalog_by_id: Dictionary = {}
var _zone_props: Dictionary = {}

var _splat: Image = null
var _water: Image = null
var _spatial_hash: Dictionary = {}  # Vector2i -> Array[Dictionary{pos: Vector2, r: float}]
var _obstacles: Array = []
var _placed: Array[Dictionary] = []
var _data: TerrainData = null


func load_catalog(path: String = CATALOG_PATH) -> bool:
	catalog.clear()
	catalog_by_id.clear()
	_zone_props.clear()
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		push_error("PropScatterPlanner: brak katalogu %s" % path)
		return false
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		push_error("PropScatterPlanner: błędny JSON %s" % path)
		return false
	var props_arr: Array = parsed.get("props", [])
	for item: Variant in props_arr:
		if not (item is Dictionary):
			continue
		var d := item as Dictionary
		var pid := String(d.get("id", ""))
		if pid.is_empty():
			continue
		catalog.append(d)
		catalog_by_id[pid] = d
		var zones: Array = d.get("zones", [])
		for z_var: Variant in zones:
			var zname := String(z_var)
			if not _zone_props.has(zname):
				_zone_props[zname] = []
			(_zone_props[zname] as Array).append(d)
	return not catalog.is_empty()


func plan(terrain_data: TerrainData, external_obstacles: Array = [], spawn_pos: Vector3 = Vector3.ZERO) -> Array[Dictionary]:
	_placed.clear()
	_spatial_hash.clear()
	_obstacles.clear()
	_data = terrain_data

	if _data == null or not _data.loaded:
		return _placed
	if density <= 0.0 or max_instances <= 0:
		return _placed
	if catalog.is_empty() and not load_catalog():
		return _placed

	_load_maps()
	_prepare_obstacles(external_obstacles, spawn_pos)

	var rng := RandomNumberGenerator.new()
	rng.seed = scatter_seed

	# 1. Osady (wioski i miasta) — winiety i obrzeża placów.
	_scatter_settlements(rng)
	# 2. Zamki — koksowniki, ławy kamienne, stojaki na broń, zapasy.
	_scatter_castles(rng)
	# 3. Jaskinie i ruiny — kamienie runiczne, amfory, koksowniki, skrzynie.
	_scatter_caves(rng)
	# 4. Sieć dróg między lokacjami oraz obrzeża POI.
	_scatter_roads_and_outskirts(rng)
	# 5. Cała pozostała wyspa (lasy, łąki, wybrzeża) — równomiernie po wszystkich 4 ćwiartkach.
	_scatter_island_wilds(rng)

	return _placed


# --- mapy i przeszkody -------------------------------------------------------

func _load_image(path: String) -> Image:
	var tex := load(path) as Texture2D
	if tex == null:
		return null
	var img := tex.get_image()
	if img != null and img.is_compressed():
		img.decompress()
	return img


func _load_maps() -> void:
	if _splat == null:
		_splat = _load_image(SPLAT_PATH)
	if _water == null:
		_water = _load_image(WATER_PATH)


func _prepare_obstacles(external_obstacles: Array, spawn_pos: Vector3) -> void:
	for obs: Variant in external_obstacles:
		if obs is Dictionary:
			_obstacles.append(obs)

	# Strefa spawnu gracza (promień 6 m).
	var sp := spawn_pos
	if sp == Vector3.ZERO and not _data.spawn_poi_id.is_empty():
		var poi := _data.find_poi(_data.spawn_poi_id)
		if not poi.is_empty():
			sp = _data.poi_world_position(poi) + Vector3(8.0, 0.0, 8.0)
	_obstacles.append({
		"type": "circle",
		"center": Vector2(sp.x, sp.z),
		"radius": SPAWN_CLEAR_RADIUS_M,
	})

	# Studnie na środku placów osad (promień 5 m) oraz wloty jaskiń (3.5 m).
	for loc: Dictionary in _data.locations:
		var p := _data.location_world_position(loc)
		var ltype := String(loc.get("type", ""))
		if ltype == "town":
			_obstacles.append({
				"type": "circle",
				"center": Vector2(p.x, p.z),
				"radius": WELL_CLEAR_RADIUS_M,
			})
		elif ltype == "cave":
			_obstacles.append({
				"type": "circle",
				"center": Vector2(p.x, p.z),
				"radius": CAVE_MOUTH_CLEAR_RADIUS_M,
			})


func _image_at(img: Image, wx: float, wz: float) -> Color:
	var u := clampf(wx / _data.world_size_x + 0.5, 0.0, 1.0)
	var v := clampf(wz / _data.world_size_z + 0.5, 0.0, 1.0)
	return img.get_pixel(int(u * float(img.get_width() - 1)), int(v * float(img.get_height() - 1)))


func _splat_at(wx: float, wz: float) -> Color:
	if _splat == null:
		return Color(1, 0, 0, 0)
	return _image_at(_splat, wx, wz)


func _water_at(wx: float, wz: float) -> float:
	if _water == null:
		return 0.0
	return _image_at(_water, wx, wz).r


func _terrain_normal(wx: float, wz: float) -> Vector3:
	var e := 1.5
	var hl := _data.height_at_world(wx - e, wz)
	var hr := _data.height_at_world(wx + e, wz)
	var hu := _data.height_at_world(wx, wz - e)
	var hd := _data.height_at_world(wx, wz + e)
	return Vector3(hl - hr, 2.0 * e, hu - hd).normalized()


func _slope_deg_from_normal(n: Vector3) -> float:
	return rad_to_deg(acos(clampf(n.y, -1.0, 1.0)))


# --- SpatialHash i walidacja kolizji -----------------------------------------

func _hash_key(x: float, z: float) -> Vector2i:
	return Vector2i(int(floor(x / HASH_CELL_SIZE)), int(floor(z / HASH_CELL_SIZE)))


func _collides_spatial(x: float, z: float, r: float) -> bool:
	var ck := _hash_key(x, z)
	var q := Vector2(x, z)
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var k := Vector2i(ck.x + dx, ck.y + dz)
			if not _spatial_hash.has(k):
				continue
			var bucket: Array = _spatial_hash[k]
			for entry: Dictionary in bucket:
				var min_d := r + float(entry["r"]) + MIN_PROP_GAP_M
				if q.distance_squared_to(entry["pos"] as Vector2) < min_d * min_d:
					return true
	return false


func _collides_obstacles(x: float, z: float, r: float) -> bool:
	var q := Vector2(x, z)
	var pad := r + OBSTACLE_MARGIN_M
	for obs: Dictionary in _obstacles:
		var otype := String(obs.get("type", "circle"))
		if otype == "obb":
			var c := obs["center"] as Vector2
			var he := obs["half_extents"] as Vector2
			var ax := obs["axis_x"] as Vector2
			var az := obs["axis_z"] as Vector2
			var rel := q - c
			var lx := absf(rel.dot(ax))
			var lz := absf(rel.dot(az))
			if lx < he.x + pad and lz < he.y + pad:
				return true
		else:
			var c := obs["center"] as Vector2
			var rad := float(obs.get("radius", 1.0)) + pad
			if q.distance_squared_to(c) < rad * rad:
				return true
	return false


func _try_place(prop_id: String, wx: float, wz: float, zone: String, rng: RandomNumberGenerator, custom_yaw: float = -1.0) -> bool:
	if _placed.size() >= max_instances:
		return false
	if not catalog_by_id.has(prop_id):
		return false
	var half_x := _data.world_size_x * 0.5 - 6.0
	var half_z := _data.world_size_z * 0.5 - 6.0
	if absf(wx) > half_x or absf(wz) > half_z:
		return false

	var prop: Dictionary = catalog_by_id[prop_id]
	var h := _data.height_at_world(wx, wz)
	if h < _data.sea_level + MIN_WATER_CLEARANCE_M:
		return false
	if _water_at(wx, wz) >= MAX_WATER_MASK:
		return false

	var normal := _terrain_normal(wx, wz)
	var slope := _slope_deg_from_normal(normal)
	if slope > float(prop.get("max_slope_deg", 18.0)):
		return false

	var sc := rng.randf_range(float(prop.get("scale_min", 0.92)), float(prop.get("scale_max", 1.12)))
	var eff_r := float(prop.get("radius", 0.5)) * maxf(sc, 1.0)

	if _collides_obstacles(wx, wz, eff_r):
		return false
	if _collides_spatial(wx, wz, eff_r):
		return false

	var yaw := custom_yaw if custom_yaw >= 0.0 else rng.randf() * TAU
	var basis := _aligned_basis(normal, yaw, sc)
	var sink := float(prop.get("sink_m", 0.03))
	var pos := Vector3(wx, h - sink, wz)

	var ck := _hash_key(wx, wz)
	if not _spatial_hash.has(ck):
		_spatial_hash[ck] = []
	(_spatial_hash[ck] as Array).append({"pos": Vector2(wx, wz), "r": eff_r})

	_placed.append({
		"id": prop_id,
		"scene": String(prop.get("scene", "")),
		"zone": zone,
		"transform": Transform3D(basis, pos),
		"position": pos,
		"radius": eff_r,
		"scale": sc,
		"vis_range": float(prop.get("vis_range", 180.0)),
	})
	return true


func _aligned_basis(normal: Vector3, yaw: float, sc: float) -> Basis:
	# Ograniczone dopasowanie do normalnej terenu (max MAX_TILT_DEG), żeby beczki/ławki nie przewracały się.
	var max_tilt := deg_to_rad(MAX_TILT_DEG)
	var angle := acos(clampf(normal.y, -1.0, 1.0))
	var tilt_basis := Basis.IDENTITY
	if angle > 0.002:
		var axis := Vector3.UP.cross(normal)
		if axis.length_squared() > 1e-6:
			tilt_basis = Basis(axis.normalized(), minf(angle, max_tilt))
	return tilt_basis * Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3.ONE * sc)


func _pick_weighted(zone: String, rng: RandomNumberGenerator) -> String:
	var list: Array = _zone_props.get(zone, [])
	if list.is_empty():
		return ""
	var total := 0.0
	for p: Dictionary in list:
		total += float(p.get("weight", 1.0))
	var pick := rng.randf() * total
	var acc := 0.0
	for p: Dictionary in list:
		acc += float(p.get("weight", 1.0))
		if pick <= acc:
			return String(p["id"])
	return String(list[list.size() - 1]["id"])


func _try_vignette(ids: Array, cx: float, cz: float, zone: String, rng: RandomNumberGenerator, spread: float = 1.75) -> int:
	if ids.is_empty() or _placed.size() >= max_instances:
		return 0
	var count := 0
	if _try_place(String(ids[0]), cx, cz, zone, rng):
		count += 1
	else:
		return 0
	var base_ang := rng.randf() * TAU
	for i in range(1, ids.size()):
		for _att in range(5):
			var ang := base_ang + float(i) * 2.1 + rng.randf_range(-0.6, 0.6)
			var dist := rng.randf_range(1.15, spread)
			if _try_place(String(ids[i]), cx + cos(ang) * dist, cz + sin(ang) * dist, zone, rng):
				count += 1
				break
	return count


func _scaled_count(base: float, rng: RandomNumberGenerator) -> int:
	var exact := base * density
	var whole := int(floor(exact))
	if rng.randf() < (exact - float(whole)):
		whole += 1
	return whole


## Przykleja linię rekwizytów wzdłuż wybranej ściany zewnętrznej budynku/muru (OBB),
## wyrównując ich rotację równolegle do ściany (frontem na zewnątrz).
func _try_wall_hug_vignette(obs: Dictionary, ids: Array, zone: String, rng: RandomNumberGenerator) -> int:
	if ids.is_empty() or _placed.size() >= max_instances:
		return 0
	var c := obs["center"] as Vector2
	var he := obs["half_extents"] as Vector2
	var ax := obs["axis_x"] as Vector2
	var az := obs["axis_z"] as Vector2

	# Wybierz jedną z 4 ścian zewnętrznych budynku/muru.
	var side := rng.randi_range(0, 3)
	var normal_2d: Vector2
	var tangent_2d: Vector2
	var half_out: float
	var half_along: float
	match side:
		0:
			normal_2d = ax
			tangent_2d = az
			half_out = he.x
			half_along = he.y
		1:
			normal_2d = -ax
			tangent_2d = -az
			half_out = he.x
			half_along = he.y
		2:
			normal_2d = az
			tangent_2d = -ax
			half_out = he.y
			half_along = he.x
		_:
			normal_2d = -az
			tangent_2d = ax
			half_out = he.y
			half_along = he.x

	var wall_yaw := atan2(normal_2d.x, normal_2d.y)
	var cursor := rng.randf_range(-maxf(0.0, half_along - 1.2), maxf(0.0, half_along - 1.2))
	var step_dir := -1.0 if cursor > 0.0 else 1.0
	var placed_here := 0

	for i in range(ids.size()):
		var pid := String(ids[i])
		if not catalog_by_id.has(pid):
			continue
		var prop: Dictionary = catalog_by_id[pid]
		var max_r := float(prop.get("radius", 0.5)) * maxf(float(prop.get("scale_max", 1.1)), 1.0)
		var out_dist := half_out + max_r + OBSTACLE_MARGIN_M + WALL_HUG_GAP_M + rng.randf_range(0.0, 0.14)
		var along := clampf(cursor, -(half_along - 0.35), half_along - 0.35)
		var pt := c + normal_2d * out_dist + tangent_2d * along

		# Płaskie/kierunkowe rekwizyty stoją równo przy ścianie; okrągłe (beczka/amfora) mają lekki obrót.
		var jitter := 0.08 if pid in ["wooden_bench", "stone_bench", "crate", "chest", "firewood_pile", "weapon_rack", "wooden_fence", "anvil_stump"] else 0.7
		var yaw := fposmod(wall_yaw + rng.randf_range(-jitter, jitter), TAU)
		if _try_place(pid, pt.x, pt.y, zone, rng, yaw):
			placed_here += 1
			cursor += step_dir * (max_r * 2.0 + MIN_PROP_GAP_M + rng.randf_range(0.10, 0.35))
		else:
			cursor += step_dir * (max_r + 0.65)
	return placed_here


# --- 1. Osady (wioski i miasta) ---------------------------------------------

func _scatter_settlements(rng: RandomNumberGenerator) -> void:
	var wall_vignettes := [
		["crate", "barrel", "grain_sacks"],
		["firewood_pile", "chopping_block"],
		["wooden_bench", "barrel"],
		["anvil_stump", "crate", "barrel"],
		["grain_sacks", "amphora", "barrel"],
		["crate", "chest"],
		["cauldron", "firewood_pile"],
		["wooden_fence", "barrel"],
	]
	var building_obbs: Array[Dictionary] = []
	for obs: Dictionary in _obstacles:
		if String(obs.get("type", "")) == "obb" and String(obs.get("loc_type", "")) == "town":
			building_obbs.append(obs)

	# Najpierw przyklej rekwizyty bezpośrednio wzdłuż ścian każdego domu w wioskach i miastach.
	for obs: Dictionary in building_obbs:
		var is_city := String(obs.get("loc_size", "town")) == "city"
		var zone := "city" if is_city else "village"
		var sides_to_dress := _scaled_count(1.6 if is_city else 1.25, rng)
		for _k in range(sides_to_dress):
			var chosen: Array = wall_vignettes[rng.randi_range(0, wall_vignettes.size() - 1)]
			for _att in range(4):
				if _try_wall_hug_vignette(obs, chosen, zone, rng) > 0:
					break

	# Dodatkowo pojedyncze akcenty na placu/obrzeżach (lub pełny fallback, gdy planner działa bez sceny).
	var has_obbs := not building_obbs.is_empty()
	for loc: Dictionary in _data.locations:
		if String(loc.get("type", "")) != "town":
			continue
		var is_city := String(loc.get("size", "town")) == "city"
		var zone := "city" if is_city else "village"
		var center := _data.location_world_position(loc)
		var pad_r: float = float(PAD_RADIUS.get(zone, 24.0))

		if not has_obbs:
			var vig_target := _scaled_count(6.0 if is_city else 3.5, rng)
			for _v in range(vig_target):
				var chosen: Array = wall_vignettes[rng.randi_range(0, wall_vignettes.size() - 1)]
				for _att in range(12):
					var ang := rng.randf() * TAU
					var dist := rng.randf_range(6.8, pad_r + 5.0)
					if _try_vignette(chosen, center.x + cos(ang) * dist, center.z + sin(ang) * dist, zone, rng, 1.9) > 0:
						break

		var singles := _scaled_count((2.0 if is_city else 1.2) if has_obbs else (10.0 if is_city else 6.0), rng)
		for _s in range(singles):
			var pid := _pick_weighted(zone, rng)
			for _att in range(10):
				var ang := rng.randf() * TAU
				var dist := rng.randf_range(6.2, pad_r + 6.0)
				var px := center.x + cos(ang) * dist
				var pz := center.z + sin(ang) * dist
				var yaw := -1.0
				if pid == "wooden_bench" or pid == "stone_bench" or pid == "wooden_fence":
					yaw = atan2(center.x - px, center.z - pz) + rng.randf_range(-0.3, 0.3)
				if _try_place(pid, px, pz, zone, rng, yaw):
					break


# --- 2. Zamki ---------------------------------------------------------------

func _scatter_castles(rng: RandomNumberGenerator) -> void:
	var castle_vignettes := [
		["stone_brazier", "weapon_rack"],
		["crate", "barrel", "chest"],
		["anvil_stump", "barrel"],
		["stone_bench", "stone_brazier"],
		["weapon_rack", "crate"],
	]
	var castle_obbs: Array[Dictionary] = []
	for obs: Dictionary in _obstacles:
		if String(obs.get("type", "")) == "obb" and String(obs.get("loc_type", "")) == "castle":
			castle_obbs.append(obs)

	# Przyklej zbrojeniowe i zamkowe rekwizyty prosto wzdłuż murów i ścian donżonu.
	for obs: Dictionary in castle_obbs:
		var sides_to_dress := _scaled_count(1.3, rng)
		for _k in range(sides_to_dress):
			var chosen: Array = castle_vignettes[rng.randi_range(0, castle_vignettes.size() - 1)]
			for _att in range(4):
				if _try_wall_hug_vignette(obs, chosen, "castle", rng) > 0:
					break

	var has_obbs := not castle_obbs.is_empty()
	for loc: Dictionary in _data.locations:
		if String(loc.get("type", "")) != "castle":
			continue
		var center := _data.location_world_position(loc)
		if not has_obbs:
			var vig_target := _scaled_count(4.0, rng)
			for _v in range(vig_target):
				var chosen: Array = castle_vignettes[rng.randi_range(0, castle_vignettes.size() - 1)]
				for _att in range(14):
					var ang := rng.randf() * TAU
					var dist := rng.randf_range(7.0, 32.0)
					if _try_vignette(chosen, center.x + cos(ang) * dist, center.z + sin(ang) * dist, "castle", rng, 2.0) > 0:
						break

		var singles := _scaled_count(1.5 if has_obbs else 8.0, rng)
		for _s in range(singles):
			var pid := _pick_weighted("castle", rng)
			for _att in range(10):
				var ang := rng.randf() * TAU
				var dist := rng.randf_range(6.5, 22.0)
				if _try_place(pid, center.x + cos(ang) * dist, center.z + sin(ang) * dist, "castle", rng):
					break


# --- 3. Jaskinie i ruiny ----------------------------------------------------

func _scatter_caves(rng: RandomNumberGenerator) -> void:
	var cave_vignettes := [
		["runestone", "amphora"],
		["stone_brazier", "chest"],
		["crate", "amphora"],
	]
	for loc: Dictionary in _data.locations:
		if String(loc.get("type", "")) != "cave":
			continue
		var center := _data.location_world_position(loc)
		var fdeg := float(loc.get("facing_deg", 0.0))
		var fwd := Vector2(cos(deg_to_rad(fdeg)), sin(deg_to_rad(fdeg)))
		var right := Vector2(-fwd.y, fwd.x)

		var vig_target := _scaled_count(2.5, rng)
		for _v in range(vig_target):
			var chosen: Array = cave_vignettes[rng.randi_range(0, cave_vignettes.size() - 1)]
			for _att in range(12):
				var p := Vector2(center.x, center.z) + fwd * rng.randf_range(5.0, 18.0) + right * rng.randf_range(-10.0, 10.0)
				if _try_vignette(chosen, p.x, p.y, "cave", rng, 1.8) > 0:
					break

		var singles := _scaled_count(4.5, rng)
		for _s in range(singles):
			var pid := _pick_weighted("cave", rng)
			for _att in range(10):
				var ang := rng.randf() * TAU
				var dist := rng.randf_range(5.5, 24.0)
				if _try_place(pid, center.x + cos(ang) * dist, center.z + sin(ang) * dist, "cave", rng):
					break


# --- 4. Sieć dróg i obrzeża lokacji / POI -----------------------------------

func _scatter_roads_and_outskirts(rng: RandomNumberGenerator) -> void:
	# Drogowskazy i rekwizyty przydrożne wzdłuż tras między sąsiednimi osadami/zamkami.
	var hubs: Array[Vector2] = []
	for loc: Dictionary in _data.locations:
		var ltype := String(loc.get("type", ""))
		if ltype == "town" or ltype == "castle":
			var p := _data.location_world_position(loc)
			hubs.append(Vector2(p.x, p.z))

	for i in range(hubs.size()):
		var a := hubs[i]
		# Połącz z najbliższym sąsiadem o większym indeksie (bez duplikacji krawędzi).
		var best_j := -1
		var best_d2 := 420.0 * 420.0
		for j in range(i + 1, hubs.size()):
			var d2 := a.distance_squared_to(hubs[j])
			if d2 < best_d2 and d2 > 60.0 * 60.0:
				best_d2 = d2
				best_j = j
		if best_j < 0:
			continue
		var b := hubs[best_j]
		var steps := _scaled_count(4.5, rng)
		for k in range(steps):
			var t := lerpf(0.15, 0.85, (float(k) + rng.randf_range(0.1, 0.9)) / maxf(float(steps), 1.0))
			var pt := a.lerp(b, t) + Vector2(rng.randf_range(-16.0, 16.0), rng.randf_range(-16.0, 16.0))
			var pid := "signpost" if (k == 0 and rng.randf() < 0.65) else _pick_weighted("road", rng)
			_try_place(pid, pt.x, pt.y, "road", rng)

	# Obrzeża punktów POI (drogowskazy, koła wozów, kamienie runiczne, stosy drewna).
	for poi: Dictionary in _data.poi_list:
		var p := _data.poi_world_position(poi)
		var n := _scaled_count(2.0, rng)
		for _k in range(n):
			var pid := _pick_weighted("road", rng)
			for _att in range(8):
				var ang := rng.randf() * TAU
				var dist := rng.randf_range(16.0, 48.0)
				if _try_place(pid, p.x + cos(ang) * dist, p.z + sin(ang) * dist, "road", rng):
					break


# --- 5. Cała pozostała wyspa (siatka sektorów po 4 ćwiartkach) --------------

func _scatter_island_wilds(rng: RandomNumberGenerator) -> void:
	var cols := 16
	var rows := 10
	var half_x := _data.world_size_x * 0.5
	var half_z := _data.world_size_z * 0.5
	var cell_w := _data.world_size_x / float(cols)
	var cell_h := _data.world_size_z / float(rows)

	var camp_vignettes := [
		["cauldron", "firewood_pile", "crate"],
		["cauldron", "firewood_pile", "barrel"],
		["chopping_block", "firewood_pile"],
		["runestone", "amphora"],
	]
	var coast_vignettes := [
		["barrel", "crate"],
		["chest", "barrel"],
		["amphora", "crate"],
	]

	for rz in range(rows):
		for cx in range(cols):
			if _placed.size() >= max_instances:
				return
			var x0 := -half_x + float(cx) * cell_w
			var z0 := -half_z + float(rz) * cell_h
			var attempts := _scaled_count(5.0, rng)
			var placed_in_sector := 0
			var sector_cap := maxi(1, int(ceil(4.5 * density)))
			for _a in range(attempts):
				if placed_in_sector >= sector_cap or _placed.size() >= max_instances:
					break
				var wx := x0 + rng.randf_range(6.0, cell_w - 6.0)
				var wz := z0 + rng.randf_range(6.0, cell_h - 6.0)
				var h := _data.height_at_world(wx, wz)
				if h < _data.sea_level + MIN_WATER_CLEARANCE_M or _water_at(wx, wz) >= MAX_WATER_MASK:
					continue
				var s := _splat_at(wx, wz)
				var zone := "meadow"
				if h < _data.sea_level + 3.4 or s.a > 0.35:
					zone = "coast"
				elif s.g > 0.35:
					zone = "forest"

				# Co któryś punkt w dziczy staje się małą winietą (dzikie obozowisko / wyrzucony ładunek).
				if zone == "coast" and rng.randf() < 0.35:
					var cv: Array = coast_vignettes[rng.randi_range(0, coast_vignettes.size() - 1)]
					placed_in_sector += _try_vignette(cv, wx, wz, "coast", rng, 1.8)
				elif (zone == "forest" or zone == "meadow") and rng.randf() < 0.28:
					var wv: Array = camp_vignettes[rng.randi_range(0, camp_vignettes.size() - 1)]
					placed_in_sector += _try_vignette(wv, wx, wz, zone, rng, 2.0)
				else:
					var pid := _pick_weighted(zone, rng)
					if _try_place(pid, wx, wz, zone, rng):
						placed_in_sector += 1
