@tool
class_name StartRegionCrop
extends RefCounted

## Jednorazowe, powtarzalne narzędzie: wycina z wyspy „Terra Incognita” okno 256 x 256 pikseli (~512 m przy skali
## 2,00196 m/px) wokół punktu startu i zapisuje dane wycinka w data/terrain/start_region/:
## meta.json, poi.json, locations.json, height.r16, control.r32, color.rgba8, splat/water/land.png oraz
## regiony Terrain3D 1.1 (region_*.res). Układ świata wycinka: (0, 0) = piksel środkowy okna (blisko startu).
## Wywoływane z węzła StartRegionTool (przycisk w edytorze) albo z scripts/tools/build_start_region.gd (headless).
## Reguły §14 (claude/podzial-agentow.md): nic nie działa samo, tylko po przycisku; poprzednie pliki są nadpisywane.

const OUT_DIR := "res://data/terrain/start_region"
const SIZE_PX: int = 256
const REGION_SIZE: int = 128
const SOURCE_META := "res://data/terrain/terra_incognita_meta.json"
const SOURCE_CONTROL := "res://data/terrain/terra_incognita_control.r32"
const SOURCE_COLOR := "res://data/terrain/terra_incognita_color.rgba8"
## Margines od krawędzi okna [m] dla lokacji/POI wliczanych do wycinka (plac lokacji musi się zmieścić).
const EDGE_MARGIN_M: float = 6.0
const PAD_M := {"city": 34.0, "town": 24.0, "castle": 26.0, "cave": 10.0}

const TEXTURE_IDS := [
	["wilgotna trawa łąkowa", "res://assets/textures/terrain_v2/damp_meadow_grass", 0.14],
	["ściółka iglasta", "res://assets/textures/terrain_v2/forest_needles", 0.14],
	["łupek klifowy", "res://assets/textures/terrain_v2/cliff_slate", 0.07],
	["mokry piasek", "res://assets/textures/terrain_v2/damp_shore_sand", 0.14],
	["błotnista ziemia i drogi", "res://assets/textures/terrain_v2/muddy_road_dirt", 0.13],
	["klif nadmorski", "res://assets/textures/terrain_v2/coastal_cliff", 0.08],
	["granit ze szronem", "res://assets/textures/terrain_v2/alpine_crag", 0.06],
	["otoczaki rzeczne", "res://assets/textures/terrain_v2/river_pebbles", 0.16],
	["mokry torf", "res://assets/textures/terrain_v2/wetland_peat", 0.12],
	["mech i porosty", "res://assets/textures/terrain_v2/moss_lichen", 0.12],
	["bruk twierdzy", "res://assets/textures/terrain_v2/cobblestone", 0.20],
	["obsydian wulkaniczny", "res://assets/textures/terrain_v2/volcanic_obsidian", 0.09],
	["kamień runiczny", "res://assets/textures/terrain_v2/barrow_runestone", 0.16],
]
const PROJECTED_TEXTURES := [2, 5, 6, 9, 11]


## Przycina dane (bez Terrain3D). Zwraca słownik meta (zapisany też do meta.json) albo {} przy błędzie.
static func crop_data(out_dir: String = OUT_DIR) -> Dictionary:
	var src := TerrainData.new()
	if not src.load_from_disk():
		return {}
	DirAccess.make_dir_recursive_absolute(out_dir)
	var spawn := src.find_poi(src.spawn_poi_id)
	if spawn.is_empty():
		push_error("StartRegionCrop: brak POI startowego %s" % src.spawn_poi_id)
		return {}
	var sp3 := src.poi_world_position(spawn)
	var hp := src.world_to_px(sp3.x, sp3.z)
	var cx := int(round(hp.x))
	var cz := int(round(hp.y))
	@warning_ignore("integer_division")
	var half := SIZE_PX / 2
	var off := Vector2i(cx - half, cz - half)
	if off.x < 0 or off.y < 0 or off.x + SIZE_PX > src.width or off.y + SIZE_PX > src.depth:
		push_error("StartRegionCrop: okno poza heightmapą")
		return {}
	var step := src.world_size_x / float(src.width - 1)

	# Heightmapa r16 (surowe bajty, bez ponownego kwantowania).
	var src_meta: Dictionary = src.meta
	var raw := FileAccess.get_file_as_bytes(String(src_meta.get("heightmap", "")))
	var h_out := PackedByteArray()
	h_out.resize(SIZE_PX * SIZE_PX * 2)
	for z in range(SIZE_PX):
		var so := ((off.y + z) * src.width + off.x) * 2
		for i in range(SIZE_PX * 2):
			h_out[z * SIZE_PX * 2 + i] = raw[so + i]
	_write_bytes(out_dir + "/height.r16", h_out)

	# Mapa kontrolna Terrain3D (z dziurą nad wylotem J-17) i mapa kolorów.
	var ctrl := FileAccess.get_file_as_bytes(SOURCE_CONTROL)
	if ctrl.size() == src.width * src.depth * 4:
		ctrl = CaveJ17.patch_control_bytes(ctrl, src.width)
	_write_bytes(out_dir + "/control.r32", _crop_bytes(ctrl, src.width, off, 4))
	var col := FileAccess.get_file_as_bytes(SOURCE_COLOR)
	_write_bytes(out_dir + "/color.rgba8", _crop_bytes(col, src.width, off, 4))

	# Maski PNG (splat, woda, ląd) w tej samej siatce co heightmapa.
	for key: String in ["splat", "water", "land"]:
		var tex := load("res://data/terrain/terra_incognita_%s.png" % key) as Texture2D
		var img := tex.get_image()
		if img.is_compressed():
			img.decompress()
		img.get_region(Rect2i(off, Vector2i(SIZE_PX, SIZE_PX))).save_png(out_dir + "/%s.png" % key)

	var meta := {
		"source_map": src_meta.get("source_map", ""),
		"heightmap": out_dir + "/height.r16",
		"splatmap": out_dir + "/splat.png",
		"watermap": out_dir + "/water.png",
		"landmap": out_dir + "/land.png",
		"controlmap": out_dir + "/control.r32",
		"colormap": out_dir + "/color.rgba8",
		"poi_path": out_dir + "/poi.json",
		"locations_path": out_dir + "/locations.json",
		"resolution": [SIZE_PX, SIZE_PX],
		"world_size_x": float(SIZE_PX) * step,
		"world_size_z": float(SIZE_PX) * step,
		"height_min_m": src.height_min,
		"height_max_m": src.height_max,
		"sea_level_m": src.sea_level,
		"region_size": REGION_SIZE,
		"vertex_spacing": step,
		"slice": {
			"step_m": step,
			"origin_px": [half, half],
			"src_offset_px": [off.x, off.y],
			"world_size_x": src.world_size_x,
			"world_size_z": src.world_size_z,
			"resolution": [src.width, src.depth],
			"map_size_px": [src.map_size_px.x, src.map_size_px.y],
			"map_region_px": _map_region(src, off),
		},
	}
	_write_bytes(out_dir + "/meta.json", JSON.stringify(meta, "\t").to_utf8_buffer())

	# Filtrowane POI i lokacje (te same wpisy co w wyspie, tylko wewnątrz okna).
	var slice := TerrainData.new()
	if not slice.load_from_disk(out_dir + "/meta.json"):
		return {}
	var limit := float(SIZE_PX) * step * 0.5 - EDGE_MARGIN_M
	var poi_in: Array = []
	for p: Dictionary in src.poi_list:
		var w := _slice_world_of_entry(src, slice, p)
		if absf(w.x) <= limit and absf(w.y) <= limit:
			poi_in.append(p)
	var loc_in: Array = []
	for l: Dictionary in src.locations:
		var w2 := _slice_world_of_entry(src, slice, l)
		var pad: float = PAD_M.get(String(l.get("size", "town")), 20.0)
		var lim := float(SIZE_PX) * step * 0.5 - pad
		if absf(w2.x) <= lim and absf(w2.y) <= lim:
			loc_in.append(l)
	var poi_doc := {"map_size_px": [src.map_size_px.x, src.map_size_px.y], "spawn_poi": src.spawn_poi_id, "poi": poi_in}
	_write_bytes(out_dir + "/poi.json", JSON.stringify(poi_doc, "\t").to_utf8_buffer())
	var loc_text := FileAccess.get_file_as_string(TerrainData.LOCATIONS_PATH)
	var loc_doc: Dictionary = JSON.parse_string(loc_text) if not loc_text.is_empty() else {}
	loc_doc["locations"] = loc_in
	_write_bytes(out_dir + "/locations.json", JSON.stringify(loc_doc, "\t").to_utf8_buffer())
	return meta


static func _slice_world_of_entry(_src: TerrainData, slice: TerrainData, entry: Dictionary) -> Vector2:
	var arr: Array = entry.get("px", [0, 0])
	return slice.map_px_to_world(Vector2(float(arr[0]), float(arr[1])))


static func _map_region(src: TerrainData, off: Vector2i) -> Array:
	var a := src.source_px_to_map_px_static(Vector2(off))
	var b := src.source_px_to_map_px_static(Vector2(off + Vector2i(SIZE_PX, SIZE_PX)))
	return [a.x, a.y, b.x - a.x, b.y - a.y]


static func _crop_bytes(bytes: PackedByteArray, width: int, off: Vector2i, bpp: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(SIZE_PX * SIZE_PX * bpp)
	for z in range(SIZE_PX):
		var so := ((off.y + z) * width + off.x) * bpp
		for i in range(SIZE_PX * bpp):
			out[z * SIZE_PX * bpp + i] = bytes[so + i]
	return out


static func _write_bytes(path: String, bytes: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("StartRegionCrop: nie można zapisać %s" % path)
		return
	f.store_buffer(bytes)
	f.close()


# --- Terrain3D ------------------------------------------------------------------------------------

## Konfiguruje węzeł Terrain3D jak TerraIncognitaTerrain._build_terrain3d (te same tekstury i ustawienia materiału).
static func configure_terrain3d(t3d: Node3D, out_dir: String = OUT_DIR) -> void:
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(out_dir + "/meta.json"))
	t3d.set("free_editor_textures", false)
	t3d.set("region_size", REGION_SIZE)
	t3d.set("vertex_spacing", float(meta["vertex_spacing"]))
	t3d.set("data_directory", out_dir)
	t3d.set("collision_mode", 3)  # FULL_GAME (jak w starej scenie); rzeźbienie w edytorze nie wymaga kolizji
	var mat: Resource = t3d.get("material")
	if mat == null:
		mat = ClassDB.instantiate("Terrain3DMaterial")
		t3d.set("material", mat)
	mat.set("world_background", 0)
	mat.set("auto_shader_enabled", false)
	mat.set("dual_scaling_enabled", true)
	mat.set("macro_variation_enabled", true)
	mat.set("projection_enabled", true)
	mat.call("set_shader_param", "dual_scale_texture", 5)
	mat.call("set_shader_param", "dual_scale_reduction", 0.25)
	mat.call("set_shader_param", "macro_variation1", Color(1.0, 0.96, 0.9))
	mat.call("set_shader_param", "macro_variation2", Color(0.86, 0.9, 0.84))
	mat.call("set_shader_param", "noise1_scale", 0.02)
	mat.call("set_shader_param", "noise2_scale", 0.05)
	mat.set("shader_override", load("res://shaders/terrain_wet.gdshader"))
	mat.set("shader_override_enabled", true)
	mat.call("set_shader_param", "wetness_mask", load("res://assets/textures/wetness_mask.png"))
	mat.call("set_shader_param", "riverbed_mask", load("res://assets/textures/riverbed_mask.png"))
	mat.call("set_shader_param", "wetness_water_level", 0.0)
	mat.call("set_shader_param", "blend_sharpness", 0.75)
	var mask := 0
	for id: int in PROJECTED_TEXTURES:
		mask |= 1 << id
	mat.call("set_shader_param", "_texture_vertical_projections", mask)
	var assets: Resource = t3d.get("assets")
	if assets == null:
		assets = ClassDB.instantiate("Terrain3DAssets")
		t3d.set("assets", assets)
	for i in range(TEXTURE_IDS.size()):
		var def: Array = TEXTURE_IDS[i]
		var ta: Resource = ClassDB.instantiate("Terrain3DTextureAsset")
		ta.set("name", def[0])
		ta.set("albedo_texture", load(String(def[1]) + "_alb_ht.png"))
		ta.set("normal_texture", load(String(def[1]) + "_nrm_rgh.png"))
		ta.set("uv_scale", float(def[2]))
		var is_masonry := i == 10 or i == 12
		ta.set("detiling_rotation", 0.12 if is_masonry else 0.25)
		ta.set("detiling_shift", 0.10 if is_masonry else 0.15)
		if String(def[0]) in ["wilgotna trawa łąkowa", "ściółka iglasta", "mokry torf", "mech i porosty"]:
			ta.set("normal_depth", 0.55)
		assets.call("set_texture_asset", i, ta)


## Importuje przycięte mapy do Terrain3D (węzeł musi być w drzewie) i zapisuje regiony do `data_directory`.
## Nadpisuje wcześniejszą rzeźbę terenu w tym katalogu.
static func import_into_terrain3d(t3d: Node3D, out_dir: String = OUT_DIR) -> bool:
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(out_dir + "/meta.json"))
	var sd := TerrainData.new()
	if not sd.load_from_disk(out_dir + "/meta.json"):
		return false
	var n := SIZE_PX * SIZE_PX
	var height_img := Image.create_from_data(SIZE_PX, SIZE_PX, false, Image.FORMAT_RF, sd.heights.to_byte_array())
	var cb := FileAccess.get_file_as_bytes(out_dir + "/control.r32")
	var control_img: Image = null
	if cb.size() == n * 4:
		control_img = Image.create_from_data(SIZE_PX, SIZE_PX, false, Image.FORMAT_RF, cb)
	var colb := FileAccess.get_file_as_bytes(out_dir + "/color.rgba8")
	var color_img: Image = null
	if colb.size() == n * 4:
		color_img = Image.create_from_data(SIZE_PX, SIZE_PX, false, Image.FORMAT_RGBA8, colb)
	var step := float(meta["vertex_spacing"])
	@warning_ignore("integer_division")
	var half := float(SIZE_PX / 2) * step
	var tdata: Object = t3d.get("data")
	tdata.call("import_images", [height_img, control_img, color_img], Vector3(-half, 0.0, -half), 0.0, 1.0)
	tdata.call("save_directory", out_dir)
	return true


# --- klasztor Ala Sol: wybór miejsca, wyrównanie i malowanie terenu ----------------------------------

## Obrys klasztoru w lokalnych współrzędnych glb (Godot: x, z): środek i połowy boków (dane agenta klasztoru).
const MONASTERY_CENTER := Vector2(-19.4, 3.5)
const MONASTERY_HALF := Vector2(64.6, 49.5)
const MONASTERY_MIN_DIST_M: float = 60.0
const MONASTERY_MAX_DIST_M: float = 260.0
const MONASTERY_BLEND_M: float = 16.0
const MONASTERY_MIN_ABOVE_SEA_M: float = 0.9
const COBBLE_TEX_ID: int = 10
const ROAD_TEX_ID: int = 4


static var _why: Dictionary = {}


static func _mon_local(p: Vector2, pos: Vector2, yaw: float) -> Vector2:
	# Świat -> lokalne (x, z) glb: odwrotność obrotu o yaw wokół Y.
	var d := p - pos
	var c := cos(yaw)
	var s := sin(yaw)
	return Vector2(d.x * c - d.y * s, d.x * s + d.y * c)


## Wybiera miejsce (deterministycznie), wyrównuje wysokości i maluje bruk pod obrysem w danych wycinka
## (height.r16 i control.r32), zapisuje monastery.json. Wywoływać po crop_data(), przed importem do Terrain3D.
static func place_monastery(out_dir: String = OUT_DIR) -> Dictionary:
	var sd := TerrainData.new()
	if not sd.load_from_disk(out_dir + "/meta.json"):
		return {}
	var wimg := Image.load_from_file(ProjectSettings.globalize_path(out_dir + "/water.png"))
	if wimg != null and wimg.is_compressed():
		wimg.decompress()
	var spawn := sd.poi_world_position(sd.find_poi(sd.spawn_poi_id))
	var spawn_xz := Vector2(spawn.x, spawn.z)
	var avoid: Array = []  # [Vector2, promień]
	for l: Dictionary in sd.locations:
		var p := sd.location_world_position(l)
		avoid.append([Vector2(p.x, p.z), float(PAD_M.get(String(l.get("size", "town")), 20.0)) + 4.0])
	for poi: Dictionary in sd.poi_list:
		var p2 := sd.poi_world_position(poi)
		avoid.append([Vector2(p2.x, p2.z), 10.0])
	var limit := float(SIZE_PX) * sd.slice_step_m * 0.5 - 6.0
	var best_score := INF
	var best: Dictionary = {}
	var gx := -limit
	while gx <= limit:
		var gz := -limit
		while gz <= limit:
			gz += 8.0
			var pos := Vector2(gx, gz - 8.0)
			var dist := pos.distance_to(spawn_xz)
			if dist < MONASTERY_MIN_DIST_M or dist > MONASTERY_MAX_DIST_M:
				continue
			var to_spawn := spawn_xz - pos
			var yaw := atan2(-to_spawn.x, -to_spawn.y)  # wejście (lokalne −Z) w stronę startu
			var sc := _score_monastery(sd, wimg, pos, yaw, avoid, limit)
			if sc < INF:
				sc = minf(sc, 40.0) * 1.0 + dist * 0.25  # płasko, ale możliwie blisko startu
			if sc < best_score:
				best_score = sc
				best = {"pos": pos, "yaw": yaw}
		gx += 8.0
	if best.is_empty() or best_score == INF:
		push_error("StartRegionCrop: brak miejsca na klasztor (powody odrzuceń: %s)" % str(_why))
		return {}
	var pos_b: Vector2 = best["pos"]
	var yaw_b: float = best["yaw"]
	# Poziom posadzki: średnia wysokość pod obrysem.
	var sum := 0.0
	var cnt := 0
	for ix in range(SIZE_PX):
		for iz in range(SIZE_PX):
			var w := sd.px_to_world(Vector2(ix, iz))
			var l2 := _mon_local(w, pos_b, yaw_b) - MONASTERY_CENTER
			if absf(l2.x) <= MONASTERY_HALF.x and absf(l2.y) <= MONASTERY_HALF.y:
				sum += sd.height_px(ix, iz)
				cnt += 1
	var floor_y := snappedf(sum / float(maxi(cnt, 1)), 0.01)
	var terrain_y := floor_y - 0.03  # niemal równo z posadzką/aprons (bez krawędzi, po której nie wejdzie kapsuła)
	# Wyrównanie + blend (heightmapa r16) i bruk (mapa kontrolna).
	var span := sd.height_max - sd.height_min
	var h_bytes := FileAccess.get_file_as_bytes(out_dir + "/height.r16")
	var c_bytes := FileAccess.get_file_as_bytes(out_dir + "/control.r32")
	var changed := 0
	for ix in range(SIZE_PX):
		for iz in range(SIZE_PX):
			var w2 := sd.px_to_world(Vector2(ix, iz))
			var l3 := _mon_local(w2, pos_b, yaw_b) - MONASTERY_CENTER
			var dx := maxf(absf(l3.x) - (MONASTERY_HALF.x + 3.0), 0.0)
			var dz := maxf(absf(l3.y) - (MONASTERY_HALF.y + 3.0), 0.0)
			var d := Vector2(dx, dz).length()
			if d >= MONASTERY_BLEND_M:
				continue
			var wgt := 1.0 - smoothstep(0.0, MONASTERY_BLEND_M, d)
			var h := lerpf(sd.height_px(ix, iz), terrain_y, wgt)
			var v := clampi(int(round((h - sd.height_min) / span * 65535.0)), 0, 65535)
			var off := (iz * SIZE_PX + ix) * 2
			h_bytes[off] = v & 0xFF
			h_bytes[off + 1] = (v >> 8) & 0xFF
			if c_bytes.size() == SIZE_PX * SIZE_PX * 4 and wgt > 0.35:
				var co := (iz * SIZE_PX + ix) * 4
				var cv := c_bytes.decode_u32(co)
				var id := COBBLE_TEX_ID if d <= 0.0 else ROAD_TEX_ID
				cv = (cv & ~(0x1F << 27) & ~(0x1F << 22)) | (id << 27) | (id << 22)
				c_bytes.encode_u32(co, cv)
			changed += 1
	_write_bytes(out_dir + "/height.r16", h_bytes)
	_write_bytes(out_dir + "/control.r32", c_bytes)
	var plan := {
		"position": [pos_b.x, floor_y, pos_b.y],
		"yaw": yaw_b,
		"floor_y": floor_y,
		"center_local": [MONASTERY_CENTER.x, MONASTERY_CENTER.y],
		"half_extents": [MONASTERY_HALF.x, MONASTERY_HALF.y],
		"distance_to_spawn": pos_b.distance_to(spawn_xz),
		"vertices_changed": changed,
	}
	_write_bytes(out_dir + "/monastery.json", JSON.stringify(plan, "\t").to_utf8_buffer())
	return plan


## Koszt miejsca: INF, gdy obrys (z marginesem) wchodzi w wodę, poza okno lub w lokacje/POI; inaczej rozrzut wysokości.
static func _score_monastery(sd: TerrainData, wimg: Image, pos: Vector2, yaw: float, avoid: Array, limit: float) -> float:
	var lo := 1e9
	var hi := -1e9
	var mx := MONASTERY_HALF.x + 2.0
	var mz := MONASTERY_HALF.y + 2.0
	var c := cos(yaw)
	var s := sin(yaw)
	var nx := 14
	var nz := 11
	for i in range(nx):
		for j in range(nz):
			var l := MONASTERY_CENTER + Vector2(lerpf(-mx, mx, float(i) / float(nx - 1)), lerpf(-mz, mz, float(j) / float(nz - 1)))
			# lokalne -> świat (obrót o yaw wokół Y: x' = x cos + z sin, z' = -x sin + z cos)
			var w := pos + Vector2(l.x * c + l.y * s, -l.x * s + l.y * c)
			if absf(w.x) > limit or absf(w.y) > limit:
				_why["edge"] = int(_why.get("edge", 0)) + 1
				return INF
			var h := sd.height_at_world(w.x, w.y)
			if h < MONASTERY_MIN_ABOVE_SEA_M:
				_why["low"] = int(_why.get("low", 0)) + 1
				return INF
			if wimg != null:
				var px := sd.world_to_px(w.x, w.y)
				if wimg.get_pixel(clampi(int(px.x), 0, wimg.get_width() - 1), clampi(int(px.y), 0, wimg.get_height() - 1)).r > 0.3:
					_why["water"] = int(_why.get("water", 0)) + 1
					return INF
			lo = minf(lo, h)
			hi = maxf(hi, h)
	for a: Array in avoid:
		# Odległość środka lokacji/POI od prostokąta obrysu (z blendem terenu) musi przekraczać jej promień.
		var l2 := _mon_local(a[0] as Vector2, pos, yaw) - MONASTERY_CENTER
		var ex := maxf(absf(l2.x) - (MONASTERY_HALF.x + MONASTERY_BLEND_M * 0.5), 0.0)
		var ez := maxf(absf(l2.y) - (MONASTERY_HALF.y + MONASTERY_BLEND_M * 0.5), 0.0)
		if Vector2(ex, ez).length() < float(a[1]):
			_why["loc"] = int(_why.get("loc", 0)) + 1
			return INF
	return hi - lo
