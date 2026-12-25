class_name WorldMapData
extends RefCounted

## Dane świata „world.blend”: mapa wysokości z Blendera (assets/blender/export_world_heightmap.py), maski stref
## (assets/blender/build_world_masks.py), rzeki, wynikowe wysokości po wyrzeźbieniu koryt i wyrównaniu pod klasztor
## oraz mapa kontrolna tekstur Terrain3D. Czysta logika bez węzłów (testowalna). Układ: siatka 256 x 256, krok 0,78125 m,
## piksel (i, j) = Godot (x, z) = (-100 + i * krok, -100 + j * krok). Blender (x, y, z) -> Godot (x, z, -y).
## Re-import po zmianie rzeźby: zob. nagłówek assets/blender/export_world_heightmap.py.

const DIR := "res://data/world"
const TERRAIN_DIR := "res://data/terrain/world"
const N: int = 256
const STEP: float = 0.78125
const ORIGIN: float = -100.0
const HALF: float = 100.0

# Tekstury Terrain3D (te same co w StartRegionCrop.TEXTURE_IDS).
const TEX_GRASS := 0
const TEX_FOREST := 1
const TEX_CLIFF := 2
const TEX_DIRT := 4
const TEX_CRAG := 6
const TEX_PEBBLES := 7
const TEX_PEAT := 8          # ciemna zaorana ziemia na polach
const TEX_MOSS := 9
const TEX_COBBLE := 10

## Wymiary platformy pod klasztorem w układzie lokalnym modelu glb (x, z) [m]: kościół, wieża, płyta wejściowa,
## krużganek ze studnią (assets/blender/build_monastery_small.py).
const MON_LOCAL_X := Vector2(-14.5, 13.0)
const MON_LOCAL_Z := Vector2(-15.0, 14.5)
## Wykop pod kryptę (lokalnie x, z = -y Blendera): komora oraz pas zejścia. Wymiary jak w skrypcie modelu.
const CRYPT_X := Vector2(-11.0, -6.9)
const CRYPT_Z := Vector2(0.66, 4.9)
const CRYPT_FLOOR_Y: float = -2.9
const CRYPT_RAMP_X := Vector2(-8.5, -7.1)
const CRYPT_RAMP_Z := Vector2(-4.4, 0.66)    # góra zejścia .. dół
## Trójkąt terenu sięga do 1,1 m od punktu (krok 0,78 m po przekątnej); o tyle poszerzany jest wykop.
const CRYPT_CLEAR_M: float = 1.15
const MON_BLEND_M: float = 7.0
## Obrys platformy musi mieścić się w |x|, |z| <= tej wartości (granica świata 100 m, blend 7 m kończy się tuż przy niej).
const MON_EDGE_LIMIT_M: float = 97.0
const MONASTERY_ROAD: int = 4               # indeks drogi w FarmLayout.ROADS
const ROAD_MAX_GRADE: float = 0.4
const ROAD_FLAT_M: float = 1.7
const ROAD_BLEND_M: float = 2.5
const RIVER_DEPTH_M: float = 1.2
const RIVER_BANK_M: float = 4.0
const WATER_DEPTH_M: float = 0.55
## Zbiorniki na rzekach: jezioro przy ujściu rzeki głównej i oczka źródlane na początkach obu rzek.
## `bank` = szerokość łagodnego brzegu, `depth` = głębokość pod lustrem, `wob` = faza nieregularnej linii brzegu.
const LAKE := {"id": "jezioro", "river": 0, "center": Vector2(-31.0, 78.0), "rx": 14.0, "rz": 15.0, "depth": 1.6, "bank": 8.0, "wob": 0.7}
const SPRING_RADIUS_M: Array[float] = [3.4, 3.8]
## Potok w dolinie, którą użytkownik zostawił między pasmami (od źródła pod mostem do dawnego źródła rzeki głównej).
const STREAM_PTS: Array = [Vector2(31, -84), Vector2(29, -79), Vector2(26, -75), Vector2(24, -70), Vector2(21, -66), Vector2(19, -61),
		Vector2(16, -55), Vector2(13, -48), Vector2(11, -42), Vector2(9, -37), Vector2(8, -32), Vector2(6, -27), Vector2(3, -22),
		Vector2(0, -17), Vector2(-1, -13), Vector2(-3, -9)]
const STREAM_LEVEL_TOP: float = -2.2      # lustro u źródła
const STREAM_LEVEL_END: float = -2.9      # lustro przy dawnym źródle rzeki głównej
const LAKE_LEVEL: float = -3.295          # lustro jeziora, pod które wyrzeźbiona jest misa w terenie
const STREAM_FILL_M: float = 14.0         # w tym pasie dno doliny poniżej „lustro - 1 m” jest podsypane (bez głębi-pułapki)
## Most nad doliną: koniec zachodni (grzbiet północnego pasma) i wschodni (platforma klasztoru); wysokości pomostu.
const BRIDGE_W := Vector3(-3.0, 10.2, -82.0)
const BRIDGE_E := Vector3(48.5, 10.62, -77.5)
const TRAIL_JSON := DIR + "/trail.json"
const HEIGHT_SNAPSHOT := DIR + "/user_sculpt_height.r32"   # rzeźba użytkownika przed lokalnymi zmianami
const EDIT_MASK := DIR + "/local_edit_mask.r8"             # komórki zmienione celowo (1)
const WETNESS_LEVEL_Y: float = -2.2
const BLEND_SHARPNESS: float = 0.35

var raw_height: PackedFloat32Array = PackedFloat32Array()
var height: PackedFloat32Array = PackedFloat32Array()
var masks: Dictionary = {}          # "forest", "fields", "rocks", "monastery", "river" -> PackedByteArray (0/1)
var rivers: Array = []              # [{id, width_m, points: PackedVector2Array (x, z), bed: PackedFloat32Array}]
var monastery: Dictionary = {}      # {position: Vector3, yaw: float, floor_y: float, center: Vector2}
var bodies: Array = []             # [{id, river, center, rx, rz, depth, bank, wob, level}] jezioro i źródła
var stream_count: int = 0          # tyle pierwszych punktów rzeki głównej to potok w dolinie
static var terrain_dir: String = TERRAIN_DIR  # skąd czytać wyrzeźbiony teren (narzędzia podmieniają na kopię)
var farm: FarmLayout = null              # działki, drogi i place gospodarstwa
var river_dist: PackedFloat32Array = PackedFloat32Array()  # odległość od osi najbliższej rzeki [m] (INF poza zasięgiem)


static func grid_to_world(i: int, j: int) -> Vector2:
	return Vector2(ORIGIN + float(i) * STEP, ORIGIN + float(j) * STEP)


static func world_to_grid(x: float, z: float) -> Vector2:
	return Vector2((x - ORIGIN) / STEP, (z - ORIGIN) / STEP)


static func sample(arr: PackedFloat32Array, x: float, z: float) -> float:
	var g := world_to_grid(x, z)
	var fx := clampf(g.x, 0.0, float(N) - 1.001)
	var fz := clampf(g.y, 0.0, float(N) - 1.001)
	var i := int(fx)
	var j := int(fz)
	var u := fx - float(i)
	var v := fz - float(j)
	return lerpf(lerpf(arr[j * N + i], arr[j * N + i + 1], u), lerpf(arr[(j + 1) * N + i], arr[(j + 1) * N + i + 1], u), v)


static func mask_at(m: PackedByteArray, x: float, z: float) -> bool:
	var g := world_to_grid(x, z)
	var i := roundi(g.x)
	var j := roundi(g.y)
	if i < 0 or j < 0 or i >= N or j >= N:
		return false
	return m[j * N + i] != 0


static func load_raw_heights(dir: String = DIR) -> PackedFloat32Array:
	var b := FileAccess.get_file_as_bytes(dir + "/world_height.r32")
	if b.size() != N * N * 4:
		push_error("WorldMapData: brak/zły rozmiar %s/world_height.r32" % dir)
		return PackedFloat32Array()
	return b.to_float32_array()


static func load_mask(name: String, dir: String = DIR) -> PackedByteArray:
	var img := Image.load_from_file(ProjectSettings.globalize_path("%s/zone_%s.png" % [dir, name]))
	var out := PackedByteArray()
	out.resize(N * N)
	if img == null or img.get_width() != N or img.get_height() != N:
		push_error("WorldMapData: brak maski zone_%s.png" % name)
		return out
	for j in range(N):
		for i in range(N):
			out[j * N + i] = 1 if img.get_pixel(i, j).r > 0.5 else 0
	return out


## Wczytuje wszystko i liczy wysokości wynikowe (rzeki, klasztor). Zwraca false przy braku danych.
func load_all(dir: String = DIR) -> bool:
	raw_height = load_raw_heights(dir)
	if raw_height.is_empty():
		return false
	for k: String in ["forest", "fields", "rocks", "monastery", "river"]:
		masks[k] = load_mask(k, dir)
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(dir + "/rivers.json"))
	if not (doc is Dictionary):
		push_error("WorldMapData: brak rivers.json")
		return false
	rivers.clear()
	for r: Dictionary in (doc as Dictionary)["rivers"]:
		var pts := PackedVector2Array()
		for p: Array in r["points"]:
			pts.append(Vector2(float(p[0]), float(p[1])))
		rivers.append({"id": String(r["id"]), "width_m": float(r["width_m"]), "points": pts, "bed": PackedFloat32Array()})
	var zm: Variant = JSON.parse_string(FileAccess.get_file_as_string(dir + "/zones_meta.json"))
	if not (zm is Dictionary):
		return false
	_plan_water_bodies()
	_plan_monastery((zm as Dictionary)["monastery"] as Dictionary)
	farm = FarmLayout.new()
	farm.setup(self)
	compute_height()
	if FileAccess.file_exists(SCULPT_LOCK):
		var sculpt := terrain_heights(terrain_dir)  # Terrain3D jest źródłem prawdy; obliczone wysokości tylko do planu
		if sculpt.size() == N * N:
			height = sculpt
	return true


## Wysokości siatki N x N wprost z plików regionów Terrain3D (256 px, ten sam krok co siatka świata).
static func terrain_heights(dir: String) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(N * N)
	var regions := {}
	for j in range(N):
		for i in range(N):
			var g := Vector2i(i - 128, j - 128)  # indeks wierzchołka w świecie (x / STEP)
			var loc := Vector2i(floori(g.x / 256.0), floori(g.y / 256.0))
			if not regions.has(loc):
				var f := "%s/terrain3d%s%s.res" % [dir, _region_part(loc.x), _region_part(loc.y)]
				var res: Resource = ResourceLoader.load(f, "", ResourceLoader.CACHE_MODE_IGNORE)
				if res == null:
					push_error("WorldMapData: brak regionu %s" % f)
					return PackedFloat32Array()
				regions[loc] = res.get("height_map")
			var p := g - loc * 256
			out[j * N + i] = (regions[loc] as Image).get_pixel(p.x, p.y).r
	return out


static func _region_part(v: int) -> String:
	return ("-%02d" % -v) if v < 0 else ("_%02d" % v)


# --- rzeki i klasztor ------------------------------------------------------------------------------

## Rzeka główna kończy się w środku jeziora (dalsze punkty pociągnięcia odpadają); źródła to oczka na początkach.
func _plan_water_bodies() -> void:
	bodies.clear()
	var main_pts: PackedVector2Array = rivers[0]["points"]
	var cut := PackedVector2Array()
	for p in main_pts:
		cut.append(p)
		if p.y >= (LAKE["center"] as Vector2).y:
			break
	rivers[0]["points"] = cut
	var stream := PackedVector2Array()
	for i in range(STREAM_PTS.size()):
		var a: Vector2 = STREAM_PTS[i]
		var b: Vector2 = STREAM_PTS[i + 1] if i + 1 < STREAM_PTS.size() else cut[0]
		var steps := maxi(1, int(ceil(a.distance_to(b) / 1.8)))
		for k in range(steps):
			stream.append(a.lerp(b, float(k) / float(steps)))
	stream_count = stream.size()
	stream.append_array(cut)
	rivers[0]["points"] = stream
	bodies.append(LAKE.duplicate())
	for ri in range(rivers.size()):
		var pts: PackedVector2Array = rivers[ri]["points"]
		var dir := (pts[3] - pts[0]).normalized()
		var r: float = SPRING_RADIUS_M[ri % SPRING_RADIUS_M.size()]
		bodies.append({"id": "zrodlo_%d" % (ri + 1), "river": ri, "center": pts[0] - dir * 1.2, "rx": r, "rz": r, "depth": 0.9,
				"bank": 3.5, "wob": 2.3 + float(ri)})


## Przybliżona odległość od linii brzegu zbiornika [m]: ujemna w wodzie. Brzeg to elipsa z nieregularnym obrysem.
static func body_distance(b: Dictionary, p: Vector2) -> float:
	var q := p - (b["center"] as Vector2)
	var e := Vector2(q.x / float(b["rx"]), q.y / float(b["rz"]))
	var a := atan2(e.y, e.x)
	var w := 1.0 + 0.13 * sin(3.0 * a + float(b["wob"])) + 0.07 * sin(5.0 * a + float(b["wob"]) * 3.0)
	return (e.length() - w) * minf(float(b["rx"]), float(b["rz"]))


## Misy zbiorników (profil U jak rzeka), niski wał tam, gdzie teren opadałby poniżej lustra, i wpis do river_dist,
## żeby brzegi dostały te same przejścia tekstur, a las, skały i uprawy omijały wodę.
func _carve_bodies() -> void:
	for b: Dictionary in bodies:
		var ri: int = b["river"]
		var pts: PackedVector2Array = rivers[ri]["points"]
		var k := 0
		if String(b["id"]) == "jezioro":
			while k < pts.size() - 1 and body_distance(b, pts[k]) > 0.0:
				k += 1
		var level := water_level(ri, k)
		b["level"] = level
		var hw := float(rivers[ri]["width_m"]) * 0.5
		var inner := minf(float(b["rx"]), float(b["rz"])) * 0.6
		var bank := float(b["bank"])
		for j in range(N):
			for i in range(N):
				var idx := j * N + i
				var p := grid_to_world(i, j)
				var sd := body_distance(b, p)
				if sd > maxf(bank, 6.0):
					continue
				var in_channel := polyline_distance(pts, p) < hw + 1.5
				if sd < 0.0:
					height[idx] = minf(height[idx], level - 0.12 - float(b["depth"]) * smoothstep(0.0, inner, -sd))
				else:
					height[idx] = minf(height[idx], lerpf(level - 0.12, maxf(raw_height[idx], level + 0.35), smoothstep(0.0, bank, sd)))
					if not in_channel and sd > 0.4 and sd < 3.0 and height[idx] < level + 0.25:
						height[idx] = level + 0.25
				river_dist[idx] = minf(river_dist[idx], maxf(sd + hw, 0.0))


static func polyline_distance(pts: PackedVector2Array, p: Vector2) -> float:
	var best := INF
	for k in range(pts.size() - 1):
		best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, pts[k], pts[k + 1])))
	return best

func _smoothed_ground(pts: PackedVector2Array, half_window: int) -> PackedFloat32Array:
	var g := PackedFloat32Array()
	for p in pts:
		g.append(sample(raw_height, p.x, p.y))
	var out := PackedFloat32Array()
	out.resize(g.size())
	for k in range(g.size()):
		var s := 0.0
		var c := 0
		for d in range(-half_window, half_window + 1):
			var kk := k + d
			if kk >= 0 and kk < g.size():
				s += g[kk]
				c += 1
		out[k] = s / float(c)
	return out


## Dno rzeki: wygładzony teren minus głębokość, wymuszony monotoniczny spadek ku ujściu (woda płynie w dół).
func _compute_beds() -> void:
	for idx in range(rivers.size()):
		var r: Dictionary = rivers[idx]
		var pts: PackedVector2Array = r["points"]
		var g := _smoothed_ground(pts, 5)
		var bed := PackedFloat32Array()
		bed.resize(pts.size())
		var cur := INF
		for k in range(pts.size()):
			cur = minf(cur - 0.004, g[k] - RIVER_DEPTH_M) if k > 0 else g[k] - RIVER_DEPTH_M
			bed[k] = cur
		r["bed"] = bed
	_stream_profile()
	# dopływ (każda rzeka poza pierwszą) kończy się nad dnem rzeki głównej
	for idx in range(1, rivers.size()):
		var t: Dictionary = rivers[idx]
		var main_r: Dictionary = rivers[0]
		var tp: PackedVector2Array = t["points"]
		var end_p := tp[tp.size() - 1]
		var best := INF
		var kb := 0
		for k in range(main_r["points"].size()):
			var d := end_p.distance_to((main_r["points"] as PackedVector2Array)[k])
			if d < best:
				best = d
				kb = k
		var e := (main_r["bed"] as PackedFloat32Array)[kb] + 0.05
		var tb: PackedFloat32Array = t["bed"]
		var n := tb.size()
		for k in range(n):
			tb[k] = maxf(minf(tb[k], e + float(n - 1 - k) * 0.12), e + float(n - 1 - k) * 0.004)
		t["bed"] = tb


## Spadek rzeki głównej po dodaniu potoku: źródło w dolinie, dalej monotonicznie do poziomu jeziora. Koryto poniżej
## dawnego źródła nie może leżeć wyżej niż wylot potoku, więc jest tam miejscowo pogłębione.
func _stream_profile() -> void:
	var pts: PackedVector2Array = rivers[0]["points"]
	var bed: PackedFloat32Array = rivers[0]["bed"]
	var along := PackedFloat32Array([0.0])
	for k in range(1, pts.size()):
		along.append(along[k - 1] + pts[k].distance_to(pts[k - 1]))
	var entry := stream_count
	while entry < pts.size() - 1 and body_distance(LAKE, pts[entry]) > 0.0:
		entry += 1
	var at_join := along[stream_count]
	for k in range(pts.size()):
		var lvl: float
		if k < stream_count:
			lvl = lerpf(STREAM_LEVEL_TOP, STREAM_LEVEL_END, along[k] / at_join)
		else:
			var t := clampf((along[k] - at_join) / (along[entry] - at_join), 0.0, 1.0)
			lvl = lerpf(STREAM_LEVEL_END, LAKE_LEVEL, t) - 0.001 * float(maxi(k - entry, 0) + 1)
		bed[k] = lvl - WATER_DEPTH_M
	rivers[0]["bed"] = bed


func _plan_monastery(zm: Dictionary) -> void:
	var c := Vector2(float((zm["center"] as Array)[0]), float((zm["center"] as Array)[1]))
	var ad := Vector2(float((zm["axis_dir"] as Array)[0]), float((zm["axis_dir"] as Array)[1])).normalized()
	# Obrót: cztery kierunki (oś hali wzdłuż osi elipsy lub prostopadle, wejście ku środkowi lub od niego); wybierany jest
	# ten, który wymaga najmniejszego przesunięcia, żeby cały obrys platformy (hala + schody + krużganek) zmieścił się w mapie.
	var best_yaw := 0.0
	var best_cost := INF
	var best_c := c
	var base := atan2(-ad.y, ad.x)
	for k in range(4):
		var yaw := base + float(k) * PI * 0.5
		var cc := c
		for _it in range(8):
			var shift := Vector2.ZERO
			var cs := cos(yaw)
			var sn := sin(yaw)
			for lx: float in [MON_LOCAL_X.x, MON_LOCAL_X.y]:
				for lz: float in [MON_LOCAL_Z.x, MON_LOCAL_Z.y]:
					var w := cc + Vector2(lx * cs + lz * sn, -lx * sn + lz * cs)
					for ax in range(2):
						if w[ax] > MON_EDGE_LIMIT_M:
							shift[ax] = minf(shift[ax], MON_EDGE_LIMIT_M - w[ax])
						elif w[ax] < -MON_EDGE_LIMIT_M:
							shift[ax] = maxf(shift[ax], -MON_EDGE_LIMIT_M - w[ax])
			if shift == Vector2.ZERO:
				break
			cc += shift
		var ent := Vector2(-sin(yaw), -cos(yaw))
		var cost := cc.distance_to(c) + (14.0 if ent.dot((-cc).normalized()) < 0.0 else 0.0)
		if cost < best_cost:
			best_cost = cost
			best_yaw = yaw
			best_c = cc
	c = best_c
	var sum := 0.0
	var cnt := 0
	for j in range(N):
		for i in range(N):
			var w := grid_to_world(i, j)
			var l := mon_local(w, c, best_yaw)
			if absf(l.x) <= 12.0 and absf(l.y) <= 7.0:
				sum += raw_height[j * N + i]
				cnt += 1
	var floor_y := snappedf(sum / float(maxi(cnt, 1)), 0.01)
	monastery = {"center": c, "yaw": best_yaw, "floor_y": floor_y, "position": Vector3(c.x, floor_y, c.y)}


## Świat (x, z) -> lokalne (x, z) modelu klasztoru (marker w `c`, obrót Y o `yaw`).
static func mon_local(w: Vector2, c: Vector2, yaw: float) -> Vector2:
	var d := w - c
	var cs := cos(yaw)
	var sn := sin(yaw)
	return Vector2(d.x * cs - d.y * sn, d.x * sn + d.y * cs)


## Odległość (w metrach) punktu lokalnego od prostokąta platformy; 0 wewnątrz.
static func platform_distance(l: Vector2) -> float:
	var dx := maxf(maxf(MON_LOCAL_X.x - l.x, l.x - MON_LOCAL_X.y), 0.0)
	var dz := maxf(maxf(MON_LOCAL_Z.x - l.y, l.y - MON_LOCAL_Z.y), 0.0)
	return Vector2(dx, dz).length()


func compute_height() -> void:
	height = raw_height.duplicate()
	_compute_beds()
	river_dist = PackedFloat32Array()
	river_dist.resize(N * N)
	river_dist.fill(INF)
	var bed_at := PackedFloat32Array()
	bed_at.resize(N * N)
	var rw := PackedFloat32Array()
	rw.resize(N * N)
	for r: Dictionary in rivers:
		var pts: PackedVector2Array = r["points"]
		var bed: PackedFloat32Array = r["bed"]
		var hw := float(r["width_m"]) * 0.5
		var reach := hw + RIVER_BANK_M + 2.0
		var rc := int(ceil(reach / STEP))
		for k in range(pts.size()):
			var g := world_to_grid(pts[k].x, pts[k].y)
			for dj in range(-rc, rc + 1):
				for di in range(-rc, rc + 1):
					var i := int(round(g.x)) + di
					var j := int(round(g.y)) + dj
					if i < 0 or j < 0 or i >= N or j >= N:
						continue
					var d := grid_to_world(i, j).distance_to(pts[k])
					if d < river_dist[j * N + i]:
						river_dist[j * N + i] = d
						bed_at[j * N + i] = bed[k]
						rw[j * N + i] = hw
	for idx in range(N * N):
		var d := river_dist[idx]
		if d == INF:
			continue
		var hw := rw[idx]
		var ground := raw_height[idx]
		var level := bed_at[idx]
		# gładki przekrój w kształcie U: płaskie dno przechodzi łagodnie w brzeg, bez progów
		var t := smoothstep(0.0, 1.0, (d - hw * 0.3) / (hw * 0.7 + RIVER_BANK_M))
		height[idx] = minf(ground, lerpf(level, ground, t))
	_carve_bodies()
	# równe place pod wiatrak, zagrodę i cmentarz (wysokość = surowy teren w środku placu)
	for pad: Dictionary in FarmLayout.PADS:
		var pc: Vector2 = pad["pos"]
		var pr := float(pad["radius"])
		var level_y := sample(raw_height, pc.x, pc.y)
		for j in range(N):
			for i in range(N):
				var dd := grid_to_world(i, j).distance_to(pc) - pr
				if dd < FarmLayout.PAD_BLEND_M:
					height[j * N + i] = lerpf(height[j * N + i], level_y, 1.0 - smoothstep(0.0, FarmLayout.PAD_BLEND_M, maxf(dd, 0.0)))
	# platforma pod klasztorem
	var c: Vector2 = monastery["center"]
	var yaw: float = monastery["yaw"]
	var ty: float = float(monastery["floor_y"]) - 0.03
	for j in range(N):
		for i in range(N):
			var l := mon_local(grid_to_world(i, j), c, yaw)
			var d := platform_distance(l)
			if d >= MON_BLEND_M:
				continue
			var w := 1.0 - smoothstep(0.0, MON_BLEND_M, d)
			height[j * N + i] = lerpf(height[j * N + i], ty, w)
			var pit := crypt_pit_depth(l)
			if pit < 0.0:
				height[j * N + i] = minf(height[j * N + i], float(monastery["floor_y"]) + pit)
	_grade_road(MONASTERY_ROAD)


## Niwelacja drogi pod górę klasztoru: profil o nachyleniu najwyżej ROAD_MAX_GRADE, półki 1,7 m z łagodnym przejściem.
## Platforma klasztoru zostaje bez zmian.
func _grade_road(road_idx: int) -> void:
	var pts: PackedVector2Array = farm.roads[road_idx]
	var c: Vector2 = monastery["center"]
	var yaw: float = monastery["yaw"]
	var prof := PackedFloat32Array()
	for p in pts:
		prof.append(sample(height, p.x, p.y))
	for _it in range(3):
		for k in range(pts.size() - 2, -1, -1):
			var d := ROAD_MAX_GRADE * pts[k].distance_to(pts[k + 1])
			prof[k] = clampf(prof[k], prof[k + 1] - d, prof[k + 1] + d)
		for k in range(1, pts.size()):
			var d2 := ROAD_MAX_GRADE * pts[k].distance_to(pts[k - 1])
			prof[k] = clampf(prof[k], prof[k - 1] - d2, prof[k - 1] + d2)
	var best := {}  # indeks komórki -> [odległość, wysokość]
	var reach := ROAD_FLAT_M + ROAD_BLEND_M
	var rc := int(ceil(reach / STEP))
	for k in range(pts.size() - 1):
		var g := world_to_grid(pts[k].x, pts[k].y)
		for dj in range(-rc - 2, rc + 3):
			for di in range(-rc - 2, rc + 3):
				var i := roundi(g.x) + di
				var j := roundi(g.y) + dj
				if i < 0 or j < 0 or i >= N or j >= N:
					continue
				var w := grid_to_world(i, j)
				var ab := pts[k + 1] - pts[k]
				var t := clampf((w - pts[k]).dot(ab) / maxf(ab.length_squared(), 1e-6), 0.0, 1.0)
				var dist := w.distance_to(pts[k] + ab * t)
				var idx := j * N + i
				if dist < reach and (not best.has(idx) or dist < float(best[idx][0])):
					best[idx] = [dist, lerpf(prof[k], prof[k + 1], t)]
	for idx: int in best:
		@warning_ignore("integer_division")
		if platform_distance(mon_local(grid_to_world(idx % N, idx / N), c, yaw)) <= 0.0:
			continue
		var wgt := 1.0 - smoothstep(ROAD_FLAT_M, reach, float(best[idx][0]))
		height[idx] = lerpf(height[idx], float(best[idx][1]), wgt)


## Wymagane obniżenie terenu (względem posadzki, ujemne) w punkcie lokalnym, żeby nie przebijał krypty ani zejścia;
## 0 poza wykopem. Przy zejściu teren idzie pod rampą, więc nie tworzy progu.
static func crypt_pit_depth(l: Vector2) -> float:
	var dx := maxf(maxf(CRYPT_X.x - l.x, l.x - CRYPT_X.y), 0.0)
	var dz := maxf(maxf(CRYPT_Z.x - l.y, l.y - CRYPT_Z.y), 0.0)
	if Vector2(dx, dz).length() <= CRYPT_CLEAR_M:
		return CRYPT_FLOOR_Y - 0.7
	if l.x < CRYPT_RAMP_X.x - CRYPT_CLEAR_M or l.x > CRYPT_RAMP_X.y + CRYPT_CLEAR_M \
			or l.y < CRYPT_RAMP_Z.x - CRYPT_CLEAR_M or l.y > CRYPT_RAMP_Z.y + CRYPT_CLEAR_M:
		return 0.0
	# najniższy punkt rampy w zasięgu trójkąta: o CRYPT_CLEAR_M w stronę dołu (+z)
	var z := clampf(l.y + CRYPT_CLEAR_M, CRYPT_RAMP_Z.x, CRYPT_RAMP_Z.y)
	var t := (CRYPT_RAMP_Z.y - z) / (CRYPT_RAMP_Z.y - CRYPT_RAMP_Z.x)
	return lerpf(CRYPT_FLOOR_Y, 0.0, t) - 0.2


## Odległość w rzucie od osi mostu.
func bridge_distance(p: Vector2) -> float:
	return p.distance_to(Geometry2D.get_closest_point_to_segment(p, Vector2(BRIDGE_W.x, BRIDGE_W.z), Vector2(BRIDGE_E.x, BRIDGE_E.z)))


## Poziom wody danej rzeki w punkcie osi k.
func water_level(river_idx: int, k: int) -> float:
	return (rivers[river_idx]["bed"] as PackedFloat32Array)[k] + WATER_DEPTH_M


func height_at(x: float, z: float) -> float:
	return sample(height, x, z)


func slope_deg(x: float, z: float) -> float:
	var e := 1.0
	var gx := (height_at(x + e, z) - height_at(x - e, z)) / (2.0 * e)
	var gz := (height_at(x, z + e) - height_at(x, z - e)) / (2.0 * e)
	return rad_to_deg(atan(sqrt(gx * gx + gz * gz)))


## Odległość [m] od najbliższej osi rzeki (INF poza zasięgiem siatki rzecznej).
func river_distance_at(x: float, z: float) -> float:
	var g := world_to_grid(x, z)
	var i := clampi(roundi(g.x), 0, N - 1)
	var j := clampi(roundi(g.y), 0, N - 1)
	return river_dist[j * N + i]


## Odległość od osi dowolnej rzeki liczona wprost po łamanych (dokładna, wolniejsza).
func river_distance_exact(x: float, z: float) -> float:
	var best := INF
	var p := Vector2(x, z)
	for r: Dictionary in rivers:
		var pts: PackedVector2Array = r["points"]
		for k in range(pts.size() - 1):
			var cp := Geometry2D.get_closest_point_to_segment(p, pts[k], pts[k + 1])
			best = minf(best, p.distance_to(cp))
	for b: Dictionary in bodies:
		best = minf(best, maxf(body_distance(b, p) + float(rivers[int(b["river"])]["width_m"]) * 0.5, 0.0))
	return best


# --- mapa kontrolna tekstur ------------------------------------------------------------------------

static func _blur(a: PackedFloat32Array, r: int) -> PackedFloat32Array:
	var tmp := PackedFloat32Array()
	tmp.resize(N * N)
	var out := PackedFloat32Array()
	out.resize(N * N)
	for j in range(N):
		for i in range(N):
			var s := 0.0
			var c := 0
			for d in range(-r, r + 1):
				var ii := i + d
				if ii >= 0 and ii < N:
					s += a[j * N + ii]
					c += 1
			tmp[j * N + i] = s / float(c)
	for j in range(N):
		for i in range(N):
			var s2 := 0.0
			var c2 := 0
			for d in range(-r, r + 1):
				var jj := j + d
				if jj >= 0 and jj < N:
					s2 += tmp[jj * N + i]
					c2 += 1
			out[j * N + i] = s2 / float(c2)
	return out


static func _mask_f(m: PackedByteArray) -> PackedFloat32Array:
	var f := PackedFloat32Array()
	f.resize(N * N)
	for i in range(N * N):
		f[i] = float(m[i])
	return f


## Mapa kontrolna (uint32 jako bajty FORMAT_RF): trawa domyślnie, skała na stromiznach i w strefie czerwonej,
## ziemia/rola na polach, ściółka w lesie, otoczaki w korytach, bruk pod klasztorem.
func build_control_bytes() -> PackedByteArray:
	# pola: waga ziemi z maski użytkownika (FarmLayout.soil_weight) oraz drogi / ścieżki
	var soil_f := PackedFloat32Array()
	soil_f.resize(N * N)
	var path_f := PackedFloat32Array()
	path_f.resize(N * N)
	for j in range(N):
		for i in range(N):
			var wp := grid_to_world(i, j)
			soil_f[j * N + i] = farm.soil_weight(wp)
			path_f[j * N + i] = farm.path_weight(wp)
	var w_forest := _blur(_mask_f(masks["forest"]), 2)
	var w_rock := _blur(_mask_f(masks["rocks"]), 2)
	var plat_f := PackedFloat32Array()
	plat_f.resize(N * N)
	var slope_f := PackedFloat32Array()
	slope_f.resize(N * N)
	var c: Vector2 = monastery["center"]
	var yaw: float = monastery["yaw"]
	for j in range(N):
		for i in range(N):
			var idx := j * N + i
			var w := grid_to_world(i, j)
			var rd := river_dist[idx]
			var pd := platform_distance(mon_local(w, c, yaw))
			plat_f[idx] = 1.0 if pd <= 1.0 else (0.45 if pd <= 4.0 else 0.0)
			# bez płyt skalnych na skarpach koryt
			slope_f[idx] = smoothstep(26.0, 40.0, slope_deg(w.x, w.y)) * (smoothstep(5.0, 8.0, rd) if rd != INF else 1.0)
	var w_plat := _blur(plat_f, 1)
	var out := PackedByteArray()
	out.resize(N * N * 4)
	for idx in range(N * N):
		var cand: Array = [
			[0.30, TEX_GRASS],
			[w_forest[idx] * 1.6, TEX_FOREST],
			[w_rock[idx] * 1.9, TEX_CRAG],
			[slope_f[idx] * 2.2, TEX_CLIFF],
			[w_plat[idx] * 3.2, TEX_COBBLE],
		]
		cand.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
		var first: Array = cand[0]
		var second: Array = cand[1]
		var blend := 0
		var over: int = int(second[1])
		if float(second[0]) > 0.02:
			blend = clampi(int(round(255.0 * float(second[0]) / (float(first[0]) + float(second[0])))), 0, 255)
		else:
			over = int(first[1])
		var base_tex: int = int(first[1])
		# na trawie i ściółce: ziemia domieszana dokładnie wg wagi (nie przez próg „dwóch najsilniejszych”)
		if base_tex == TEX_GRASS or base_tex == TEX_FOREST:
			var soil := soil_f[idx]
			var path := path_f[idx]
			var w_dirt := maxf(soil, path)
			if w_dirt > 0.02:
				over = TEX_PEAT if soil >= path else TEX_DIRT
				blend = clampi(int(round(255.0 * w_dirt)), 0, 255)
		# brzeg rzeki: otoczaki w korycie -> mokra ziemia -> trawa, granice poszarpane maskami użytkownika
		if river_dist[idx] != INF:
			@warning_ignore("integer_division")
			var wp := grid_to_world(idx % N, idx / N)
			var hw := _river_half_width_at(wp)
			var jd := river_dist[idx] + (farm.blend_mask(wp * 1.7) - 0.5) * 1.8 + (farm.soil_mask(wp * 2.3) - 0.5) * 0.8
			var pebbles := 1.0 - smoothstep(hw * 0.4, hw + 1.6, jd)
			var mud := 1.0 - smoothstep(hw + 0.4, hw + 5.0, jd)
			if pebbles > 0.02:
				base_tex = TEX_PEAT
				over = TEX_PEBBLES
				blend = int(round(255.0 * pebbles))
			elif mud > 0.02:
				if base_tex != TEX_FOREST:
					base_tex = TEX_GRASS
				over = TEX_PEAT
				blend = int(round(255.0 * mud))
		out.encode_u32(idx * 4, (base_tex << 27) | (over << 22) | (blend << 14))
	return out


func _river_half_width_at(w: Vector2) -> float:
	var best := INF
	var hw := 2.5
	for r: Dictionary in rivers:
		var pts: PackedVector2Array = r["points"]
		for k in range(0, pts.size(), 2):
			var d := w.distance_to(pts[k])
			if d < best:
				best = d
				hw = float(r["width_m"]) * 0.5
	return hw


# --- Terrain3D ---------------------------------------------------------------------------------------

func height_image() -> Image:
	return Image.create_from_data(N, N, false, Image.FORMAT_RF, height.to_byte_array())


func control_image() -> Image:
	return Image.create_from_data(N, N, false, Image.FORMAT_RF, build_control_bytes())


## Konfiguruje węzeł Terrain3D (tekstury i materiał jak StartRegionCrop) dla siatki świata.
static func configure_terrain3d(t3d: Node3D) -> void:
	StartRegionCrop.configure_terrain3d(t3d, DIR)
	t3d.set("data_directory", TERRAIN_DIR)
	# płaski grunt tej mapy leży na y≈0: „mokry brzeg” tylko w korytach, nie na drogach i polach
	(t3d.get("material") as Object).call("set_shader_param", "wetness_water_level", WETNESS_LEVEL_Y)
	(t3d.get("material") as Object).call("set_shader_param", "blend_sharpness", BLEND_SHARPNESS)  # miękkie przejścia ziemia-trawa


## Od chwili rzeźbienia terenu w Godocie (23.12) Terrain3D jest jedynym źródłem wysokości: ponowny import z Blendera
## albo z masek skasowałby pracę użytkownika. Dopóki istnieje ten plik, obie funkcje importu nic nie zapisują.
const SCULPT_LOCK := DIR + "/user_sculpt.lock"


static func user_sculpt_locked() -> bool:
	if FileAccess.file_exists(SCULPT_LOCK):
		push_warning("WorldMapData: teren wyrzeźbiony w Godocie (%s) — import wysokości i tekstur zablokowany" % SCULPT_LOCK)
		return true
	return false


## Importuje TYLKO wysokości (mapa kontrolna i kolory zostają) i zapisuje regiony na dysk.
func import_heights_only(t3d: Node3D) -> void:
	if user_sculpt_locked():
		return
	var tdata: Object = t3d.get("data")
	tdata.call("import_images", [height_image(), null, null], Vector3(ORIGIN, 0.0, ORIGIN), 0.0, 1.0)
	tdata.call("save_directory", TERRAIN_DIR)


## Importuje wysokości, mapę kontrolną i pusty kolor (pierwsze zbudowanie albo „odmaluj z masek”).
func import_all(t3d: Node3D) -> void:
	if user_sculpt_locked():
		return
	var tdata: Object = t3d.get("data")
	tdata.call("import_images", [height_image(), control_image(), null], Vector3(ORIGIN, 0.0, ORIGIN), 0.0, 1.0)
	tdata.call("save_directory", TERRAIN_DIR)
