extends SceneTree
## Jednorazowe LOKALNE zmiany na terenie wyrzeźbionym przez użytkownika: koryto potoku i pogłębienie rzeki poniżej,
## przyczółki mostu, górska dróżka (niwelacja i malowanie). Reszta wysokości zostaje co do bitu.
## Uruchomienie: godot --headless --path . -s scripts/tools/apply_mountain_edits.gd -- [katalog_terenu] [--force]
## Przed zmianą zapisuje migawkę rzeźby (data/world/user_sculpt_height.r32) i maskę zmienionych komórek.

const TRAIL_GRADE: float = 0.45
const TRAIL_FLAT_M: float = 1.5
const TRAIL_BLEND_M: float = 2.6


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var dir: String = args[0] if args.size() > 0 and not args[0].begins_with("--") else WorldMapData.TERRAIN_DIR
	if FileAccess.file_exists(WorldMapData.HEIGHT_SNAPSHOT) and not args.has("--force"):
		printerr("Zmiany już naniesione (jest %s). Bez --force nic nie robię." % WorldMapData.HEIGHT_SNAPSHOT)
		quit(1)
		return
	WorldMapData.terrain_dir = dir
	var data := WorldMapData.new()
	if not data.load_all():
		quit(1)
		return
	var n := WorldMapData.N
	var user := WorldMapData.terrain_heights(dir)
	var h := user.duplicate()
	_streams(data, h)
	var trail := _trail_points()
	_bridge_ends(data, h)
	_grade(data, h, trail)
	data.height = h

	var t3d := ClassDB.instantiate("Terrain3D") as Node3D
	t3d.set("vertex_spacing", WorldMapData.STEP)
	root.add_child(t3d)
	t3d.set("data_directory", dir)
	for i in 4:
		await process_frame
	var td: Object = t3d.get("data")
	var painted := data.build_control_bytes().to_int32_array()
	var mask := PackedByteArray()
	mask.resize(n * n)
	var heights_changed := 0
	var paint_changed := 0
	for j in range(n):
		for i in range(n):
			var idx := j * n + i
			var w := WorldMapData.grid_to_world(i, j)
			var pos := Vector3(w.x, 0.0, w.y)
			if absf(h[idx] - user[idx]) > 0.001:
				td.call("set_height", pos, h[idx])
				mask[idx] = 1
				heights_changed += 1
			var cur: int = int(td.call("get_control", pos)) & 0xFFFFFFFF
			var nw := _paint(data, painted[idx] & 0xFFFFFFFF, cur, w, idx, h[idx], user[idx], trail)
			if nw != cur:
				td.call("set_control", pos, nw)
				paint_changed += 1
	for region: Object in td.call("get_regions_active"):
		region.set("modified", true)
	td.call("save_directory", dir)
	var f := FileAccess.open(WorldMapData.HEIGHT_SNAPSHOT, FileAccess.WRITE)
	f.store_buffer(user.to_byte_array())
	f = FileAccess.open(WorldMapData.EDIT_MASK, FileAccess.WRITE)
	f.store_buffer(mask)
	print("zmienione wysokości: %d, tekstury: %d" % [heights_changed, paint_changed])
	quit()


func _trail_points() -> Array:
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(WorldMapData.TRAIL_JSON))
	var out: Array = []
	for key: String in ["zachod", "wschod"]:
		var pts := PackedVector2Array()
		for q: Array in doc[key]:
			pts.append(Vector2(float(q[0]), float(q[1])))
		out.append(pts)
	return out


## Koryto potoku i pogłębiony początek rzeki: tylko obniża (profil U), a w pasie potoku podsypuje dziury głębsze
## niż metr pod lustrem.
func _streams(data: WorldMapData, h: PackedFloat32Array) -> void:
	var n := WorldMapData.N
	var pts: PackedVector2Array = data.rivers[0]["points"]
	var hw := float(data.rivers[0]["width_m"]) * 0.5
	var spring: Dictionary = data.bodies[1]
	var last := data.stream_count
	while last < pts.size() - 1 and WorldMapData.body_distance(data.bodies[0], pts[last]) > 0.0:
		last += 1
	for j in range(n):
		for i in range(n):
			var idx := j * n + i
			var p := WorldMapData.grid_to_world(i, j)
			var best := INF
			var level := 0.0
			var in_stream := false
			for k in range(last):
				var ab := pts[k + 1] - pts[k]
				var t := clampf((p - pts[k]).dot(ab) / maxf(ab.length_squared(), 1e-6), 0.0, 1.0)
				var d := p.distance_to(pts[k] + ab * t)
				if d < best:
					best = d
					level = lerpf(data.water_level(0, k), data.water_level(0, k + 1), t)
					in_stream = k < data.stream_count
			var sd := WorldMapData.body_distance(spring, p)
			if sd < float(spring["bank"]):
				var sl := float(spring["level"])
				var bowl := sl - 0.12 - float(spring["depth"]) * smoothstep(0.0, 2.0, -sd) if sd < 0.0 else lerpf(sl - 0.12, maxf(h[idx], sl + 0.35), smoothstep(0.0, float(spring["bank"]), sd))
				h[idx] = minf(h[idx], bowl)
			# dopływ: ujściowy odcinek schodzi do obniżonej rzeki głównej
			var t_pts: PackedVector2Array = data.rivers[1]["points"]
			for k in range(t_pts.size() - 14, t_pts.size() - 1):
				var ab2 := t_pts[k + 1] - t_pts[k]
				var u := clampf((p - t_pts[k]).dot(ab2) / maxf(ab2.length_squared(), 1e-6), 0.0, 1.0)
				var d2 := p.distance_to(t_pts[k] + ab2 * u)
				if d2 < 5.0:
					var bed2 := lerpf(data.water_level(1, k), data.water_level(1, k + 1), u) - 0.75
					h[idx] = minf(h[idx], lerpf(bed2, maxf(h[idx], bed2), smoothstep(0.0, 1.0, (d2 - 0.6) / 4.0)))
			if best > maxf(WorldMapData.STREAM_FILL_M, hw + 6.0):
				continue
			var bed := level - 0.75
			var t2 := smoothstep(0.0, 1.0, (best - hw * 0.3) / (hw * 0.7 + 3.5))
			if best < hw + 6.0:
				h[idx] = minf(h[idx], lerpf(bed, maxf(h[idx], bed), t2))
			if in_stream and best < WorldMapData.STREAM_FILL_M and sd > 0.0 and h[idx] < level - 1.0:
				h[idx] = level - 1.0


## Przyczółki: płaskie dojścia na wysokości pomostu, a pod przęsłami przy końcach teren nie przebija pomostu.
func _bridge_ends(data: WorldMapData, h: PackedFloat32Array) -> void:
	var n := WorldMapData.N
	var a := Vector2(WorldMapData.BRIDGE_W.x, WorldMapData.BRIDGE_W.z)
	var b := Vector2(WorldMapData.BRIDGE_E.x, WorldMapData.BRIDGE_E.z)
	var c: Vector2 = data.monastery["center"]
	var yaw: float = data.monastery["yaw"]
	var dir := (b - a).normalized()
	var length := a.distance_to(b)
	for j in range(n):
		for i in range(n):
			var idx := j * n + i
			var p := WorldMapData.grid_to_world(i, j)
			if WorldMapData.platform_distance(WorldMapData.mon_local(p, c, yaw)) <= 0.0:
				continue
			var s := (p - a).dot(dir)
			var side := absf((p - a).dot(Vector2(-dir.y, dir.x)))
			var deck := lerpf(WorldMapData.BRIDGE_W.y, WorldMapData.BRIDGE_E.y, clampf(s / length, 0.0, 1.0))
			for end: Array in [[a, WorldMapData.BRIDGE_W.y, s < 0.8], [b, WorldMapData.BRIDGE_E.y, s > length - 0.8]]:
				var d := p.distance_to(end[0])
				if end[2] and d < 6.5:
					h[idx] = lerpf(h[idx], float(end[1]) - 0.04, 1.0 - smoothstep(2.6, 6.5, d))
			if s > 0.8 and s < length - 0.8 and side < 2.8 and h[idx] > deck - 0.45:
				h[idx] = deck - 0.45 if (s > 2.0 and s < length - 2.0) else deck - 0.08


## Niwelacja wzdłuż dróżki: nachylenie najwyżej TRAIL_GRADE, wąska półka, łagodne przejście; poza mostem i platformą.
func _grade(data: WorldMapData, h: PackedFloat32Array, trail: Array) -> void:
	var n := WorldMapData.N
	var pts: PackedVector2Array = trail[0]
	var prof := PackedFloat32Array()
	for p in pts:
		prof.append(WorldMapData.sample(h, p.x, p.y))
	var last := pts.size() - 1
	prof[last] = WorldMapData.BRIDGE_W.y - 0.04
	for it in range(20):
		for k in range(last - 1, -1, -1):
			var d := TRAIL_GRADE * pts[k].distance_to(pts[k + 1])
			prof[k] = clampf(prof[k], prof[k + 1] - d, prof[k + 1] + d)
		for k in range(1, last):
			var d2 := TRAIL_GRADE * pts[k].distance_to(pts[k - 1])
			prof[k] = clampf(prof[k], prof[k - 1] - d2, prof[k - 1] + d2)
	var reach := TRAIL_FLAT_M + TRAIL_BLEND_M
	var c: Vector2 = data.monastery["center"]
	var yaw: float = data.monastery["yaw"]
	for j in range(n):
		for i in range(n):
			var idx := j * n + i
			var p := WorldMapData.grid_to_world(i, j)
			if WorldMapData.platform_distance(WorldMapData.mon_local(p, c, yaw)) <= 0.0:
				continue
			var best := INF
			var y := 0.0
			for k in range(last):
				var ab := pts[k + 1] - pts[k]
				var t := clampf((p - pts[k]).dot(ab) / maxf(ab.length_squared(), 1e-6), 0.0, 1.0)
				var d := p.distance_to(pts[k] + ab * t)
				if d < best:
					best = d
					y = lerpf(prof[k], prof[k + 1], t)
			if best < reach:
				h[idx] = lerpf(h[idx], y, 1.0 - smoothstep(TRAIL_FLAT_M, reach, best))


func _make(cur: int, base: int, over: int, blend: int) -> int:
	return (cur & 0x3FFF) | (base << 27) | (over << 22) | (clampi(blend, 0, 255) << 14)


## Malowanie tylko lokalnie: brzegi potoku, dróżka (przesiana szumem), skała na stromiznach podniesionych gór,
## usunięcie starej drogi gruntowej.
func _paint(data: WorldMapData, gen: int, cur: int, w: Vector2, _idx: int, _y: float, user_y: float, trail: Array) -> int:
	var base := (cur >> 27) & 0x1F
	var over := (cur >> 22) & 0x1F
	var blend := (cur >> 14) & 0xFF
	var d_trail := INF
	for pts: PackedVector2Array in trail:
		d_trail = minf(d_trail, WorldMapData.polyline_distance(pts, w))
	if d_trail < 2.4:
		# przesiana dróżka: szum jednolity użytkownika wycina w żwirze i ziemi wyspy trawy i skały
		var fall := 1.0 - smoothstep(0.7, 2.4, d_trail)
		var sift := smoothstep(0.2, 0.5, data.farm.blend_mask(w * 3.1))
		var weight := fall * (0.4 + 0.6 * sift)  # oś zawsze czytelna, pełne kamienie tylko w plamach
		var tex := WorldMapData.TEX_PEBBLES if data.farm.soil_mask(w * 2.7) > 0.52 else WorldMapData.TEX_DIRT
		if weight > 0.06:
			var under := base if base != WorldMapData.TEX_COBBLE else WorldMapData.TEX_COBBLE
			if under == WorldMapData.TEX_DIRT or under == WorldMapData.TEX_PEBBLES:
				under = WorldMapData.TEX_GRASS
			return _make(cur, under, tex, int(round(255.0 * weight)))
	var pts0: PackedVector2Array = data.rivers[0]["points"]
	var d_stream := WorldMapData.polyline_distance(pts0.slice(0, data.stream_count + 8), w)
	var d_spring := WorldMapData.body_distance(data.bodies[1], w)
	if d_stream < 8.0 or d_spring < 5.0:
		var go := (gen >> 22) & 0x1F
		if (go == WorldMapData.TEX_PEBBLES or go == WorldMapData.TEX_PEAT) and ((gen >> 14) & 0xFF) > 12:
			return _make(cur, (gen >> 27) & 0x1F, go, (gen >> 14) & 0xFF)
	# stara droga do klasztoru przecinała dolinę: znika
	var old_road := PackedVector2Array(FarmLayout.ROADS[WorldMapData.MONASTERY_ROAD])
	if over == WorldMapData.TEX_DIRT and blend > 0 and WorldMapData.polyline_distance(old_road, w) < 3.5 and data.farm.road_distance(w) > 2.5:
		return _make(cur, base, over, 0)
	var computed_rise := user_y - WorldMapData.sample(data.raw_height, w.x, w.y)
	if computed_rise > 2.5:
		var slope := data.slope_deg(w.x, w.y)
		if slope > 27.0:
			return _make(cur, WorldMapData.TEX_GRASS, WorldMapData.TEX_CLIFF if data.farm.blend_mask(w * 1.3) > 0.35 else WorldMapData.TEX_CRAG,
					int(round(255.0 * smoothstep(27.0, 44.0, slope))))
	return cur
