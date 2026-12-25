class_name IslandLandmarks
extends Node3D

## Deterministyczne rozmieszczanie ręcznie zaprojektowanych, kultowych obiektów krajobrazu
## na wyspie Terra Incognita (kamienne mosty łukowe, nadmorskie wieże klifowe, kręgi monolitów,
## zapomniane kapliczki, drewniane łodzie rybackie oraz górskie wodospady).

signal landmarks_built(total_count: int)

const WATER_MASK_PATH := "res://data/terrain/terra_incognita_water.png"
const LAND_MASK_PATH := "res://data/terrain/terra_incognita_land.png"
const WATERFALL_SHADER_PATH := "res://shaders/waterfall.gdshader"

const MODEL_BRIDGE := "res://assets/models/landmarks/stone_bridge.glb"
const MODEL_WATCHTOWER := "res://assets/models/landmarks/coastal_watchtower.glb"
const MODEL_MONOLITH := "res://assets/models/landmarks/monolith_circle.glb"
const MODEL_SHRINE := "res://assets/models/landmarks/forgotten_shrine.glb"
const MODEL_BOAT := "res://assets/models/landmarks/wooden_rowboat.glb"

const LIGHT_FADE_BEGIN_M: float = 95.0
const LIGHT_FADE_LENGTH_M: float = 35.0
const SEED: int = 407719

@export var terrain_path: NodePath = NodePath("../Terrain")

var built: bool = false
var bridge_count: int = 0
var watchtower_count: int = 0
var monolith_count: int = 0
var shrine_count: int = 0
var boat_count: int = 0
var waterfall_count: int = 0
var placed_records: Array[Dictionary] = []

var _terrain: TerraIncognitaTerrain = null
var _water_img: Image = null
var _land_img: Image = null
var _scene_cache: Dictionary = {}
var _settlement_zones: Array = []  # Array[Dictionary{pos: Vector2, radius: float}]
var _occupied_points: Array[Vector2] = []
var _flicker_lights: Array[Dictionary] = []
var _flicker_clock: float = 0.0
var _waterfall_mat: ShaderMaterial = null


func total_landmarks() -> int:
	return bridge_count + watchtower_count + monolith_count + shrine_count + boat_count + waterfall_count


func _ready() -> void:
	_terrain = get_node_or_null(terrain_path) as TerraIncognitaTerrain
	if _terrain == null:
		return
	if _terrain.built:
		build()
	else:
		_terrain.terrain_built.connect(build, CONNECT_ONE_SHOT)


func _process(delta: float) -> void:
	if _flicker_lights.is_empty():
		return
	_flicker_clock += delta
	for entry: Dictionary in _flicker_lights:
		var light := entry["light"] as OmniLight3D
		if not is_instance_valid(light):
			continue
		var base_e := float(entry["energy"])
		var amp := float(entry["flicker"])
		var phase := float(entry["phase"])
		var wave := sin(_flicker_clock * 6.8 + phase) * 0.6 + sin(_flicker_clock * 12.9 + phase * 1.6) * 0.4
		light.light_energy = maxf(0.4, base_e + wave * amp)


func build() -> bool:
	if built:
		return true
	if _terrain == null:
		_terrain = get_node_or_null(terrain_path) as TerraIncognitaTerrain
	if _terrain == null:
		push_error("IslandLandmarks: brak węzła Terrain pod %s" % String(terrain_path))
		return false
	if not _terrain.built:
		_terrain.build()
	if _terrain.data == null or not _terrain.data.loaded:
		return false

	_water_img = _load_mask_image(WATER_MASK_PATH)
	_land_img = _load_mask_image(LAND_MASK_PATH)
	if _water_img == null or _land_img == null:
		push_error("IslandLandmarks: brak masek terenu (%s / %s)" % [WATER_MASK_PATH, LAND_MASK_PATH])
		return false

	_collect_settlement_zones()
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED

	_place_stone_bridges(4)
	_place_coastal_watchtowers(4)
	_place_monolith_circles(3, rng)
	_place_forgotten_shrines(4, rng)
	_place_wooden_rowboats(10, rng)
	_place_mountain_waterfalls(2)

	built = true
	landmarks_built.emit(total_landmarks())
	return true


# ---------------------------------------------------------------------------
# Maski i pomocnicze próbkowanie terenu
# ---------------------------------------------------------------------------
func _load_mask_image(path: String) -> Image:
	if ResourceLoader.exists(path):
		var tex := load(path) as Texture2D
		if tex != null:
			var img := tex.get_image()
			if img != null:
				return img
	var raw := Image.new()
	var err := raw.load(ProjectSettings.globalize_path(path))
	if err == OK:
		return raw
	return null


func _sample_mask(img: Image, wx: float, wz: float) -> float:
	if img == null or _terrain == null or _terrain.data == null:
		return 0.0
	var p := _terrain.data.world_to_px(wx, wz)
	var iw := img.get_width()
	var ih := img.get_height()
	var px := clampi(int(round(p.x * float(iw) / float(_terrain.data.width))), 0, iw - 1)
	var py := clampi(int(round(p.y * float(ih) / float(_terrain.data.depth))), 0, ih - 1)
	return img.get_pixel(px, py).r


func _water_at(wx: float, wz: float) -> float:
	return _sample_mask(_water_img, wx, wz)


func _land_at(wx: float, wz: float) -> float:
	return _sample_mask(_land_img, wx, wz)


func _normal_at(wx: float, wz: float, step: float = 3.0) -> Vector3:
	var h_l := _terrain.get_height_at(wx - step, wz)
	var h_r := _terrain.get_height_at(wx + step, wz)
	var h_d := _terrain.get_height_at(wx, wz - step)
	var h_u := _terrain.get_height_at(wx, wz + step)
	return Vector3(h_l - h_r, 2.0 * step, h_d - h_u).normalized()


func _collect_settlement_zones() -> void:
	_settlement_zones.clear()
	for poi: Dictionary in _terrain.data.poi_list:
		var ptype := String(poi.get("type", ""))
		if ptype == "region":
			continue
		var pos3 := _terrain.data.poi_world_position(poi)
		var rad := 48.0 if ptype in ["city", "castle", "fortress", "village"] else 30.0
		_settlement_zones.append({"pos": Vector2(pos3.x, pos3.z), "radius": rad})
	for loc: Dictionary in _terrain.data.locations:
		var pos3 := _terrain.data.location_world_position(loc)
		_settlement_zones.append({"pos": Vector2(pos3.x, pos3.z), "radius": 44.0})


func _is_near_settlement(xz: Vector2, extra_margin: float = 0.0) -> bool:
	for z: Dictionary in _settlement_zones:
		var p := z["pos"] as Vector2
		var r := float(z["radius"]) + extra_margin
		if xz.distance_squared_to(p) < r * r:
			return true
	return false


func _is_far_from_occupied(xz: Vector2, min_dist: float) -> bool:
	var md2 := min_dist * min_dist
	for p: Vector2 in _occupied_points:
		if xz.distance_squared_to(p) < md2:
			return false
	return true


func _is_far_from_list(xz: Vector2, pts: Array[Vector2], min_dist: float) -> bool:
	var md2 := min_dist * min_dist
	for p: Vector2 in pts:
		if xz.distance_squared_to(p) < md2:
			return false
	return true


func _load_packed(path: String) -> PackedScene:
	if _scene_cache.has(path):
		return _scene_cache[path] as PackedScene
	if not ResourceLoader.exists(path):
		push_warning("IslandLandmarks: brak zasobu %s" % path)
		return null
	var packed := load(path) as PackedScene
	_scene_cache[path] = packed
	return packed


func _apply_smooth_lighting(root: Node) -> void:
	if root == null:
		return
	if root is MeshInstance3D:
		var mi := root as MeshInstance3D
		if mi.mesh != null:
			for s_idx in range(mi.mesh.get_surface_count()):
				var smat := mi.mesh.surface_get_material(s_idx)
				if smat is StandardMaterial3D:
					var std := smat as StandardMaterial3D
					std.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
					std.rim_enabled = true
					std.rim = 0.18
					std.rim_tint = 0.68
					std.roughness = maxf(std.roughness, 0.45)
	for child: Node in root.get_children():
		_apply_smooth_lighting(child)


func _record(kind: String, pos: Vector3, extra: Dictionary = {}) -> void:
	var rec := {"kind": kind, "pos": pos}
	for k in extra.keys():
		rec[k] = extra[k]
	placed_records.append(rec)
	_occupied_points.append(Vector2(pos.x, pos.z))


# ---------------------------------------------------------------------------
# 1. Kamienne mosty łukowe nad głównymi rzekami (3-4 szt.)
# ---------------------------------------------------------------------------
func _bridge_deck_y(local_x: float) -> float:
	var ax := absf(local_x)
	if ax <= 9.0:
		return 0.25 + 1.40 * pow(cos((ax / 9.0) * (PI * 0.5)), 1.35)
	var t := minf((ax - 9.0) / 1.2, 1.0)
	return 0.25 - 0.35 * t


func _place_stone_bridges(target_count: int) -> void:
	var packed := _load_packed(MODEL_BRIDGE)
	if packed == null:
		return

	var group := Node3D.new()
	group.name = "StoneBridges"
	add_child(group)

	var d := _terrain.data
	var half_x := d.world_size_x * 0.46
	var half_z := d.world_size_z * 0.46
	var candidates: Array[Dictionary] = []

	var step := 6.0
	var wx := -half_x
	while wx <= half_x:
		var wz := -half_z
		while wz <= half_z:
			if _water_at(wx, wz) > 0.52 and _land_at(wx, wz) > 0.5:
				var best_ang := 0.0
				var best_score := -1.0
				var best_h_bank := 0.0

				for ai in range(8):
					var ang := float(ai) * (PI / 8.0)
					var dir := Vector2(cos(ang), sin(ang))
					var perp := Vector2(-dir.y, dir.x)

					# Wzdłuż rzeki (perp) musi być woda, żeby odróżnić rzekę od stawu/zatoczki
					var river_along := _water_at(wx + perp.x * 6.0, wz + perp.y * 6.0) + _water_at(wx - perp.x * 6.0, wz - perp.y * 6.0)
					if river_along < 0.65:
						continue

					# Suche brzegi po obu stronach mostu (dystans 8.5..9.5 m od środka)
					var p_pos := Vector2(wx, wz) + dir * 8.8
					var p_neg := Vector2(wx, wz) - dir * 8.8
					if _land_at(p_pos.x, p_pos.y) < 0.5 or _land_at(p_neg.x, p_neg.y) < 0.5:
						continue
					if _water_at(p_pos.x, p_pos.y) > 0.25 or _water_at(p_neg.x, p_neg.y) > 0.25:
						continue

					# Upewnij się, że 10.5 m dalej też jest suchy ląd (dobry najazd)
					var p_pos2 := Vector2(wx, wz) + dir * 10.8
					var p_neg2 := Vector2(wx, wz) - dir * 10.8
					if _water_at(p_pos2.x, p_pos2.y) > 0.25 or _water_at(p_neg2.x, p_neg2.y) > 0.25:
						continue

					var h_pos := _terrain.get_height_at(p_pos.x, p_pos.y)
					var h_neg := _terrain.get_height_at(p_neg.x, p_neg.y)
					if h_pos < -0.15 or h_neg < -0.15 or h_pos > 6.5 or h_neg > 6.5:
						continue
					var h_diff := absf(h_pos - h_neg)
					if h_diff > 2.4:
						continue

					# Sprawdź, czy środek to faktycznie koryto (woda na +-2.5 m)
					var mid_w := _water_at(wx + dir.x * 2.5, wz + dir.y * 2.5) + _water_at(wx - dir.x * 2.5, wz - dir.y * 2.5)
					if mid_w < 0.55:
						continue

					var score := river_along * 2.0 + mid_w * 1.5 - h_diff * 1.1 - absf((h_pos + h_neg) * 0.5 - 0.8) * 0.35
					if score > best_score:
						best_score = score
						best_ang = ang
						best_h_bank = minf(h_pos, h_neg)

				if best_score > 0.0:
					candidates.append({
						"pos": Vector2(wx, wz),
						"ang": best_ang,
						"h_bank": best_h_bank,
						"score": best_score,
					})
			wz += step
		wx += step

	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["score"]) > float(b["score"]))

	var chosen: Array[Vector2] = []
	for cand: Dictionary in candidates:
		if bridge_count >= target_count:
			break
		var xz := cand["pos"] as Vector2
		if not _is_far_from_list(xz, chosen, 95.0):
			continue
		chosen.append(xz)

		var ang := float(cand["ang"])
		var yaw := atan2(-sin(ang), cos(ang))
		var base_y := maxf(d.sea_level, float(cand["h_bank"]) - 0.12)

		var holder := Node3D.new()
		holder.name = "StoneBridge_%d" % bridge_count
		holder.position = Vector3(xz.x, base_y, xz.y)
		holder.rotation = Vector3(0.0, yaw, 0.0)

		var model := packed.instantiate() as Node3D
		_apply_smooth_lighting(model)
		model.name = "Model"
		holder.add_child(model)

		_attach_bridge_collision(holder)
		group.add_child(holder)

		bridge_count += 1
		_record("bridge", holder.position, {"yaw_deg": rad_to_deg(yaw)})


func _attach_bridge_collision(holder: Node3D) -> void:
	# Przechodnia kolizja pomostu (10 łagodnych ramp BoxShape3D) + dwie balustrady boczne.
	var body := StaticBody3D.new()
	body.name = "BridgeCollider"
	holder.add_child(body)

	var segs := 10
	var x_start := -10.0
	var x_end := 10.0
	var dx := (x_end - x_start) / float(segs)
	var deck_thick := 0.34

	for i in range(segs):
		var xa := x_start + dx * float(i)
		var xb := xa + dx
		var ya := _bridge_deck_y(xa)
		var yb := _bridge_deck_y(xb)
		var xm := (xa + xb) * 0.5
		var ym := (ya + yb) * 0.5
		var seg_len := sqrt(dx * dx + (yb - ya) * (yb - ya)) + 0.08
		var pitch := atan2(yb - ya, dx)

		var shape_node := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(seg_len, deck_thick, 3.75)
		shape_node.shape = box
		shape_node.position = Vector3(xm, ym - deck_thick * 0.5, 0.0)
		shape_node.rotation = Vector3(0.0, 0.0, pitch)
		body.add_child(shape_node)

	# Balustrady boczne (3 odcinki po każdej stronie)
	for side in [-1.0, 1.0]:
		for seg_pair in [[-9.2, -3.1], [-3.1, 3.1], [3.1, 9.2]]:
			var xa := float(seg_pair[0])
			var xb := float(seg_pair[1])
			var ya := _bridge_deck_y(xa) + 0.55
			var yb := _bridge_deck_y(xb) + 0.55
			var seg_len := sqrt((xb - xa) * (xb - xa) + (yb - ya) * (yb - ya))
			var pitch := atan2(yb - ya, xb - xa)
			var rail := CollisionShape3D.new()
			var rbox := BoxShape3D.new()
			rbox.size = Vector3(seg_len, 1.15, 0.44)
			rail.shape = rbox
			rail.position = Vector3((xa + xb) * 0.5, (ya + yb) * 0.5, side * 2.04)
			rail.rotation = Vector3(0.0, 0.0, pitch)
			body.add_child(rail)


# ---------------------------------------------------------------------------
# 2. Nadmorskie wieże klifowe (3-4 szt.) z ciepłym światłem na szczycie
# ---------------------------------------------------------------------------
func _place_coastal_watchtowers(target_count: int) -> void:
	var packed := _load_packed(MODEL_WATCHTOWER)
	if packed == null:
		return

	var group := Node3D.new()
	group.name = "CoastalWatchtowers"
	add_child(group)

	var d := _terrain.data
	var half_x := d.world_size_x * 0.48
	var half_z := d.world_size_z * 0.48
	var candidates: Array[Dictionary] = []

	var step := 14.0
	var wx := -half_x
	while wx <= half_x:
		var wz := -half_z
		while wz <= half_z:
			if _land_at(wx, wz) > 0.6 and _water_at(wx, wz) < 0.15:
				var h := _terrain.get_height_at(wx, wz)
				if h >= 10.0 and h <= 68.0:
					var n := _normal_at(wx, wz, 3.5)
					if n.y >= 0.78:
						var sea_dir := Vector2.ZERO
						var sea_hits := 0
						for ai in range(12):
							var a := float(ai) * (TAU / 12.0)
							var v := Vector2(cos(a), sin(a))
							var near_ocean := _land_at(wx + v.x * 26.0, wz + v.y * 26.0) < 0.25 or _land_at(wx + v.x * 42.0, wz + v.y * 42.0) < 0.20
							if near_ocean:
								sea_hits += 1
								sea_dir += v
						# Cypel nadmorski: ocean z min. 3 kierunków, ale nie wysepka bez dojścia
						if sea_hits >= 3 and sea_hits <= 9:
							var xz := Vector2(wx, wz)
							if not _is_near_settlement(xz, 8.0):
								var score := h * 0.9 + float(sea_hits) * 3.5 + n.y * 12.0
								candidates.append({
									"pos": xz,
									"h": h,
									"sea_dir": sea_dir.normalized(),
									"score": score,
								})
			wz += step
		wx += step

	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["score"]) > float(b["score"]))

	var chosen: Array[Vector2] = []
	for cand: Dictionary in candidates:
		if watchtower_count >= target_count:
			break
		var xz := cand["pos"] as Vector2
		if not _is_far_from_list(xz, chosen, 220.0):
			continue
		if not _is_far_from_occupied(xz, 60.0):
			continue
		chosen.append(xz)

		var min_h := _min_corner_height(xz, 3.0)
		var base_y := maxf(d.sea_level + 0.5, min_h - 0.35)
		# Skieruj drzwi wieży (+Z w modelu) w stronę lądu (-sea_dir)
		var land_dir := -(cand["sea_dir"] as Vector2)
		var yaw := atan2(land_dir.x, land_dir.y)

		var holder := Node3D.new()
		holder.name = "CoastalWatchtower_%d" % watchtower_count
		holder.position = Vector3(xz.x, base_y, xz.y)
		holder.rotation = Vector3(0.0, yaw, 0.0)

		var model := packed.instantiate() as Node3D
		_apply_smooth_lighting(model)
		model.name = "Model"
		holder.add_child(model)

		# Kolizja bryłowa wieży
		var body := StaticBody3D.new()
		body.name = "WatchtowerCollider"
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(5.4, 13.2, 5.4)
		col.shape = box
		col.position = Vector3(0.0, 6.4, 0.0)
		body.add_child(col)
		holder.add_child(body)

		# Ciepłe światło paleniska sygnałowego na szczycie
		_add_flicker_light(holder, Vector3(0.0, 13.6, 0.0), Color(1.0, 0.58, 0.18), 6.2, 30.0, 0.65)

		group.add_child(holder)
		watchtower_count += 1
		_record("watchtower", holder.position, {"yaw_deg": rad_to_deg(yaw)})


# ---------------------------------------------------------------------------
# 3. Kręgi monolitów na otwartych wzgórzach (3 szt.)
# ---------------------------------------------------------------------------
func _place_monolith_circles(target_count: int, rng: RandomNumberGenerator) -> void:
	var packed := _load_packed(MODEL_MONOLITH)
	if packed == null:
		return

	var group := Node3D.new()
	group.name = "MonolithCircles"
	add_child(group)

	var d := _terrain.data
	var half_x := d.world_size_x * 0.44
	var half_z := d.world_size_z * 0.44
	var candidates: Array[Dictionary] = []

	var step := 18.0
	var wx := -half_x
	while wx <= half_x:
		var wz := -half_z
		while wz <= half_z:
			var xz := Vector2(wx, wz)
			if _land_at(wx, wz) > 0.7 and _water_at(wx, wz) < 0.08:
				var h := _terrain.get_height_at(wx, wz)
				if h >= 10.0 and h <= 52.0:
					var n := _normal_at(wx, wz, 5.0)
					if n.y >= 0.90:
						# Sprawdź suchość i płaskość w promieniu kręgu (8.5 m)
						var ok := true
						var min_rh := h
						var max_rh := h
						for ai in range(8):
							var a := float(ai) * (TAU / 8.0)
							var rx := wx + cos(a) * 8.5
							var rz := wz + sin(a) * 8.5
							if _land_at(rx, rz) < 0.55 or _water_at(rx, rz) > 0.12:
								ok = false
								break
							var rh := _terrain.get_height_at(rx, rz)
							min_rh = minf(min_rh, rh)
							max_rh = maxf(max_rh, rh)
						if ok and (max_rh - min_rh) <= 2.8 and not _is_near_settlement(xz, 22.0):
							# Preferuj wyraźne wzgórza (wyższe niż otoczenie 28 m dalej)
							var ring_avg := 0.0
							for ai in range(4):
								var a := float(ai) * (PI * 0.5)
								ring_avg += _terrain.get_height_at(wx + cos(a) * 28.0, wz + sin(a) * 28.0)
							var prominence := h - ring_avg * 0.25
							var score := prominence * 1.6 + h * 0.35 + n.y * 10.0 - (max_rh - min_rh) * 2.0
							candidates.append({
								"pos": xz,
								"min_h": min_rh,
								"score": score,
							})
			wz += step
		wx += step

	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["score"]) > float(b["score"]))

	var chosen: Array[Vector2] = []
	for cand: Dictionary in candidates:
		if monolith_count >= target_count:
			break
		var xz := cand["pos"] as Vector2
		if not _is_far_from_list(xz, chosen, 230.0):
			continue
		if not _is_far_from_occupied(xz, 80.0):
			continue
		chosen.append(xz)

		var base_y := float(cand["min_h"]) + 0.15
		var yaw := rng.randf_range(0.0, TAU)

		var holder := Node3D.new()
		holder.name = "MonolithCircle_%d" % monolith_count
		holder.position = Vector3(xz.x, base_y, xz.y)
		holder.rotation = Vector3(0.0, yaw, 0.0)

		var model := packed.instantiate() as Node3D
		_apply_smooth_lighting(model)
		model.name = "Model"
		holder.add_child(model)

		# Kolizja: centralny kamień + 7 monolitów na promieniu 7.5 m (można wejść do środka)
		var body := StaticBody3D.new()
		body.name = "MonolithCollider"
		var center_col := CollisionShape3D.new()
		var center_cyl := CylinderShape3D.new()
		center_cyl.radius = 1.7
		center_cyl.height = 1.0
		center_col.shape = center_cyl
		center_col.position = Vector3(0.0, 0.4, 0.0)
		body.add_child(center_col)

		for mi in range(7):
			var mang := (TAU * float(mi)) / 7.0
			var mcol := CollisionShape3D.new()
			var mcyl := CylinderShape3D.new()
			mcyl.radius = 0.72
			mcyl.height = 4.6
			mcol.shape = mcyl
			mcol.position = Vector3(cos(mang) * 7.5, 2.2, -sin(mang) * 7.5)
			body.add_child(mcol)

		holder.add_child(body)
		group.add_child(holder)

		monolith_count += 1
		_record("monolith_circle", holder.position)


# ---------------------------------------------------------------------------
# 4. Zapomniane kapliczki na leśnych/górskich polanach (4 szt.)
# ---------------------------------------------------------------------------
func _place_forgotten_shrines(target_count: int, rng: RandomNumberGenerator) -> void:
	var packed := _load_packed(MODEL_SHRINE)
	if packed == null:
		return

	var group := Node3D.new()
	group.name = "ForgottenShrines"
	add_child(group)

	var d := _terrain.data
	var half_x := d.world_size_x * 0.44
	var half_z := d.world_size_z * 0.44
	var candidates: Array[Dictionary] = []

	var step := 18.0
	var wx := -half_x
	while wx <= half_x:
		var wz := -half_z
		while wz <= half_z:
			var xz := Vector2(wx, wz)
			if _land_at(wx, wz) > 0.65 and _water_at(wx, wz) < 0.08:
				var h := _terrain.get_height_at(wx, wz)
				if h >= 8.0 and h <= 65.0:
					var n := _normal_at(wx, wz, 3.5)
					if n.y >= 0.87 and not _is_near_settlement(xz, 15.0):
						var dry_ring := true
						for ai in range(6):
							var a := float(ai) * (TAU / 6.0)
							if _water_at(wx + cos(a) * 10.0, wz + sin(a) * 10.0) > 0.15 or _land_at(wx + cos(a) * 10.0, wz + sin(a) * 10.0) < 0.5:
								dry_ring = false
								break
						if dry_ring:
							# Preferuj ustronne polany śródgórskie i śródleśne (wys. 14-48 m)
							var h_pref := 1.0 - absf(h - 28.0) / 36.0
							var score := n.y * 12.0 + h_pref * 10.0
							candidates.append({"pos": xz, "score": score})
			wz += step
		wx += step

	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["score"]) > float(b["score"]))

	var chosen: Array[Vector2] = []
	for cand: Dictionary in candidates:
		if shrine_count >= target_count:
			break
		var xz := cand["pos"] as Vector2
		if not _is_far_from_list(xz, chosen, 190.0):
			continue
		if not _is_far_from_occupied(xz, 75.0):
			continue
		chosen.append(xz)

		var min_h := _min_corner_height(xz, 2.5)
		var base_y := maxf(d.sea_level + 0.3, min_h - 0.15)
		var yaw := rng.randf_range(0.0, TAU)

		var holder := Node3D.new()
		holder.name = "ForgottenShrine_%d" % shrine_count
		holder.position = Vector3(xz.x, base_y, xz.y)
		holder.rotation = Vector3(0.0, yaw, 0.0)

		var model := packed.instantiate() as Node3D
		_apply_smooth_lighting(model)
		model.name = "Model"
		holder.add_child(model)

		# Kolizja podstawy i ołtarza ze stelą
		var body := StaticBody3D.new()
		body.name = "ShrineCollider"
		var base_col := CollisionShape3D.new()
		var base_box := BoxShape3D.new()
		base_box.size = Vector3(4.8, 0.72, 4.8)
		base_col.shape = base_box
		base_col.position = Vector3(0.0, 0.36, 0.0)
		body.add_child(base_col)

		var stela_col := CollisionShape3D.new()
		var stela_box := BoxShape3D.new()
		stela_box.size = Vector3(3.4, 3.6, 1.9)
		stela_col.shape = stela_box
		stela_col.position = Vector3(0.0, 2.4, -0.85)
		body.add_child(stela_col)
		holder.add_child(body)

		# Delikatne ciepłe światło misy z żarem (misa w Blenderze y=+0.35 -> Godot z=-0.35)
		_add_flicker_light(holder, Vector3(0.0, 2.55, -0.35), Color(1.0, 0.50, 0.16), 2.8, 14.0, 0.30)

		group.add_child(holder)
		shrine_count += 1
		_record("forgotten_shrine", holder.position)


# ---------------------------------------------------------------------------
# 5. Drewniane łodzie rybackie (8-12 szt.) przy jeziorach i przystaniach
# ---------------------------------------------------------------------------
func _place_wooden_rowboats(target_count: int, rng: RandomNumberGenerator) -> void:
	var packed := _load_packed(MODEL_BOAT)
	if packed == null:
		return

	var group := Node3D.new()
	group.name = "WoodenRowboats"
	add_child(group)

	var d := _terrain.data
	var anchors: Array[Dictionary] = [
		{"poi": "jezioro_lazurowe", "quota": 2, "radius": 110.0},
		{"poi": "osada_rybacka", "quota": 2, "radius": 95.0},
		{"poi": "podziemne_jezioro_glebokie", "quota": 2, "radius": 100.0},
		{"poi": "przystan_rzeczna", "quota": 2, "radius": 85.0},
		{"poi": "rybacka_przystan", "quota": 1, "radius": 95.0},
		{"poi": "zloty_port", "quota": 1, "radius": 110.0},
	]

	var chosen: Array[Vector2] = []
	for anchor: Dictionary in anchors:
		if boat_count >= target_count:
			break
		var poi := d.find_poi(String(anchor["poi"]))
		if poi.is_empty():
			continue
		var p3 := d.poi_world_position(poi)
		var center := Vector2(p3.x, p3.z)
		var quota := int(anchor["quota"])
		var max_r := float(anchor["radius"])

		var local_found := 0
		var r := 12.0
		while r <= max_r and local_found < quota and boat_count < target_count:
			var n_ang := 24
			for ai in range(n_ang):
				if local_found >= quota or boat_count >= target_count:
					break
				var a := float(ai) * (TAU / float(n_ang)) + r * 0.03
				var xz := center + Vector2(cos(a), sin(a)) * r
				if not _is_far_from_list(xz, chosen, 14.0):
					continue
				if not _is_far_from_occupied(xz, 12.0):
					continue

				var shore_info := _check_boat_shore_spot(xz)
				if not bool(shore_info["ok"]):
					continue

				chosen.append(xz)
				_spawn_rowboat(group, packed, xz, shore_info, rng)
				local_found += 1
			r += 8.0

	# Jeśli zostało wolne miejsce (do min. 8-10 łodzi), doszukaj brzegów zatok/jezior
	if boat_count < target_count:
		var half_x := d.world_size_x * 0.45
		var half_z := d.world_size_z * 0.45
		var wx := -half_x
		while wx <= half_x and boat_count < target_count:
			var wz := -half_z
			while wz <= half_z and boat_count < target_count:
				var xz := Vector2(wx, wz)
				if _is_far_from_list(xz, chosen, 65.0) and _is_far_from_occupied(xz, 18.0):
					var shore_info := _check_boat_shore_spot(xz)
					if bool(shore_info["ok"]):
						chosen.append(xz)
						_spawn_rowboat(group, packed, xz, shore_info, rng)
				wz += 24.0
			wx += 24.0


func _check_boat_shore_spot(xz: Vector2) -> Dictionary:
	var h := _terrain.get_height_at(xz.x, xz.y)
	var is_water := _water_at(xz.x, xz.y) > 0.45 or _land_at(xz.x, xz.y) < 0.35
	var beached := (not is_water) and h >= 0.05 and h <= 0.55

	if not is_water and not beached:
		return {"ok": false}
	if is_water and (h > 0.25 or h < -3.8):
		return {"ok": false}

	# Musi być blisko granicy ląd/woda (w promieniu 7 m druga strona brzegu)
	var shore_vec := Vector2.ZERO
	var opposite_hits := 0
	for ai in range(8):
		var a := float(ai) * (TAU / 8.0)
		var v := Vector2(cos(a), sin(a))
		var sx := xz.x + v.x * 7.0
		var sz := xz.y + v.y * 7.0
		var s_water := _water_at(sx, sz) > 0.45 or _land_at(sx, sz) < 0.35
		var s_h := _terrain.get_height_at(sx, sz)
		if is_water and (not s_water) and s_h >= 0.20:
			opposite_hits += 1
			shore_vec += v
		elif beached and s_water:
			opposite_hits += 1
			shore_vec -= v

	if opposite_hits == 0:
		return {"ok": false}

	return {
		"ok": true,
		"beached": beached,
		"h": h,
		"shore_dir": shore_vec.normalized(),
	}


func _spawn_rowboat(parent: Node3D, packed: PackedScene, xz: Vector2, info: Dictionary, rng: RandomNumberGenerator) -> void:
	var beached := bool(info["beached"])
	var h := float(info["h"])
	var shore_dir := info["shore_dir"] as Vector2
	var sea_level := _terrain.data.sea_level

	var y := (maxf(sea_level + 0.05, h - 0.05)) if beached else (sea_level + 0.05)
	var base_yaw := atan2(shore_dir.x, shore_dir.y) + rng.randf_range(-0.45, 0.45)

	var holder := Node3D.new()
	holder.name = "WoodenRowboat_%d" % boat_count
	holder.position = Vector3(xz.x, y, xz.y)
	holder.rotation = Vector3(
		rng.randf_range(-0.04, 0.08) if beached else 0.0,
		base_yaw,
		rng.randf_range(-0.07, 0.07) if beached else 0.0
	)

	var model := packed.instantiate() as Node3D
	_apply_smooth_lighting(model)
	model.name = "Model"
	holder.add_child(model)

	var body := StaticBody3D.new()
	body.name = "RowboatCollider"
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.45, 0.72, 3.75)
	col.shape = box
	col.position = Vector3(0.0, 0.34, 0.0)
	body.add_child(col)
	holder.add_child(body)

	parent.add_child(holder)
	boat_count += 1
	_record("wooden_rowboat", holder.position, {"beached": beached})


# ---------------------------------------------------------------------------
# 6. Górskie wodospady (2 szt. na stromych zboczach gór NE i S)
# ---------------------------------------------------------------------------
func _get_waterfall_material() -> ShaderMaterial:
	if _waterfall_mat != null:
		return _waterfall_mat
	var mat := ShaderMaterial.new()
	if ResourceLoader.exists(WATERFALL_SHADER_PATH):
		mat.shader = load(WATERFALL_SHADER_PATH) as Shader
	_waterfall_mat = mat
	return mat


func _place_mountain_waterfalls(target_count: int) -> void:
	var group := Node3D.new()
	group.name = "MountainWaterfalls"
	add_child(group)

	var d := _terrain.data
	var half_x := d.world_size_x * 0.45
	var half_z := d.world_size_z * 0.45

	# Dwa sektory: góry NE oraz strome zbocza S
	var sectors: Array[Dictionary] = [
		{"name": "NE", "x_min": 140.0, "x_max": half_x, "z_min": -half_z, "z_max": -20.0},
		{"name": "S", "x_min": -360.0, "x_max": 480.0, "z_min": 70.0, "z_max": half_z},
	]

	for si in range(mini(target_count, sectors.size())):
		var sec: Dictionary = sectors[si]
		var best := _find_steep_cliff_in_sector(
			float(sec["x_min"]), float(sec["x_max"]),
			float(sec["z_min"]), float(sec["z_max"])
		)
		if best.is_empty():
			continue

		var top_xz := best["pos"] as Vector2
		var top_h := float(best["top_h"])
		var drop := float(best["drop"])
		var run_dist := float(best["run_dist"])
		var flow_dir := best["flow_dir"] as Vector2

		var wf := _create_waterfall_node(
			"Waterfall_%s" % String(sec["name"]),
			Vector3(top_xz.x, top_h, top_xz.y),
			flow_dir,
			9.5,
			drop + 3.5,
			run_dist
		)
		group.add_child(wf)
		waterfall_count += 1
		_record("waterfall", wf.position, {"sector": String(sec["name"]), "drop_m": drop})


func _find_steep_cliff_in_sector(x_min: float, x_max: float, z_min: float, z_max: float) -> Dictionary:
	var best: Dictionary = {}
	var best_score := -1.0
	var step := 14.0

	var wx := x_min
	while wx <= x_max:
		var wz := z_min
		while wz <= z_max:
			if _land_at(wx, wz) > 0.6:
				var h_top := _terrain.get_height_at(wx, wz)
				if h_top >= 26.0:
					var n := _normal_at(wx, wz, 4.0)
					var horiz := Vector2(n.x, n.z)
					if horiz.length() > 0.35:
						var flow_dir := horiz.normalized()
						var run_dist := 22.0
						var bot_xz := Vector2(wx, wz) + flow_dir * run_dist
						var h_bot := _terrain.get_height_at(bot_xz.x, bot_xz.y)
						var drop := h_top - h_bot
						if drop >= 14.0 and h_bot >= -2.0:
							var xz := Vector2(wx, wz)
							if _is_far_from_occupied(xz, 45.0):
								var score := drop * 1.8 + (1.0 - n.y) * 18.0 + minf(h_top, 80.0) * 0.25
								if score > best_score:
									best_score = score
									best = {
										"pos": xz,
										"top_h": h_top,
										"drop": drop,
										"run_dist": run_dist,
										"flow_dir": flow_dir,
									}
			wz += step
		wx += step
	return best


func _create_waterfall_node(
	node_name: String,
	top_pos: Vector3,
	flow_dir: Vector2,
	width_m: float,
	drop_m: float,
	run_dist: float
) -> Node3D:
	var holder := Node3D.new()
	holder.name = node_name
	holder.position = top_pos
	# Skieruj lokalną oś +Z w kierunku spływu flow_dir
	holder.rotation = Vector3(0.0, atan2(flow_dir.x, flow_dir.y), 0.0)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var cols := 8
	var rows := 14
	var half_w := width_m * 0.5
	var grid: Array = []

	for r in range(rows + 1):
		var v := float(r) / float(rows)
		# Krzywa paraboliczna kaskady odsunięta od zbocza, rozszerzająca się lekko ku dołowi
		var z_off := 0.8 + run_dist * (0.22 * v + 0.78 * pow(v, 0.85))
		var y_off := -drop_m * pow(v, 1.32)
		var row_w := half_w * (0.82 + 0.36 * v)
		var row_pts: Array[Vector3] = []
		for c in range(cols + 1):
			var u := float(c) / float(cols)
			var x_off := lerpf(-row_w, row_w, u)
			# Lekkie wybrzuszenie środka strugi do przodu
			var bulge := sin(u * PI) * (0.65 + 0.55 * v)
			row_pts.append(Vector3(x_off, y_off, z_off + bulge))
		grid.append(row_pts)

	for r in range(rows):
		var v0 := float(r) / float(rows)
		var v1 := float(r + 1) / float(rows)
		for c in range(cols):
			var u0 := float(c) / float(cols)
			var u1 := float(c + 1) / float(cols)
			var p00: Vector3 = grid[r][c]
			var p10: Vector3 = grid[r][c + 1]
			var p01: Vector3 = grid[r + 1][c]
			var p11: Vector3 = grid[r + 1][c + 1]

			st.set_uv(Vector2(u0, v0))
			st.add_vertex(p00)
			st.set_uv(Vector2(u1, v0))
			st.add_vertex(p10)
			st.set_uv(Vector2(u1, v1))
			st.add_vertex(p11)

			st.set_uv(Vector2(u0, v0))
			st.add_vertex(p00)
			st.set_uv(Vector2(u1, v1))
			st.add_vertex(p11)
			st.set_uv(Vector2(u0, v1))
			st.add_vertex(p01)

	st.index()
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.name = "CascadeMesh"
	mi.mesh = st.commit()
	mi.material_override = _get_waterfall_material()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(mi)

	return holder


# ---------------------------------------------------------------------------
# Wspólne helpery
# ---------------------------------------------------------------------------
func _min_corner_height(xz: Vector2, half_extent: float) -> float:
	var h := _terrain.get_height_at(xz.x, xz.y)
	for sx in [-half_extent, half_extent]:
		for sz in [-half_extent, half_extent]:
			h = minf(h, _terrain.get_height_at(xz.x + sx, xz.y + sz))
	return h


func _add_flicker_light(
	parent: Node3D,
	local_pos: Vector3,
	color: Color,
	energy: float,
	omni_range: float,
	flicker_amp: float
) -> void:
	var omni := OmniLight3D.new()
	omni.name = "LandmarkLight"
	omni.position = local_pos
	omni.light_color = color
	omni.light_energy = energy
	omni.omni_range = omni_range
	omni.omni_attenuation = 1.5
	omni.shadow_enabled = false
	omni.distance_fade_enabled = true
	omni.distance_fade_begin = LIGHT_FADE_BEGIN_M
	omni.distance_fade_length = LIGHT_FADE_LENGTH_M
	parent.add_child(omni)

	_flicker_lights.append({
		"light": omni,
		"energy": energy,
		"flicker": flicker_amp,
		"phase": float(_flicker_lights.size()) * 1.43,
	})
