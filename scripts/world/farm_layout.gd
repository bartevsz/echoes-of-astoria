class_name FarmLayout
extends RefCounted

## Plan gospodarstwa na brązowych strefach (koncept assets/concepts/pola_uprawne_concept.png): nieregularne działki
## (podział Woronoja), ścieżki między nimi, drogi, równe place pod budowle. Czysta logika (bez węzłów) — korzystają
## z niej WorldMapData (place i malowanie dróg), FarmGen (płoty, mury, rekwizyty, uprawy) i testy.

const SEED: int = 23122027
const SEED_SPACING_M: float = 17.0
const BORDER_OFFSET_M: float = 1.5      # płot / mur od osi ścieżki między działkami
const CROP_BORDER_M: float = 2.2        # uprawa od osi ścieżki
const ROAD_HALF_M: float = 1.3
const CROP_ROAD_M: float = 2.9
const PAD_BLEND_M: float = 4.0
## Maski użytkownika (biel = ziemia), kafelkowane w przestrzeni świata w różnych skalach (bez widocznego powtórzenia):
## plamy o twardym brzegu kształtują nieregularny obrys pól, miękkie chmury dają stopniowe przejście i kępy trawy.
const SOIL_MASK := "res://assets/textures/masks/pola_maska_gleba_trawa.png"
const BLEND_MASK := "res://assets/textures/masks/pola_maska_mieszania.png"
const SOIL_MASK_TILE_M: float = 29.0
const BLEND_MASK_TILE_M: float = 17.0
const EDGE_FALLOFF_M: float = 5.0        # tyle od brzegu strefy pola przechodzi w pełną ziemię
const CROP_SOIL_MIN: float = 0.6         # działka „w ziemi” (rekwizyty jej nie zajmują)
const PLANT_SOIL_MIN: float = 0.25       # poniżej tej wagi ziemi nic nie rośnie; wyżej gęstość rośnie z wagą
const KINDS := ["wheat", "ploughed", "sprouts", "wheat", "corn", "ploughed", "wheat", "sprouts"]

## Budowle (środek x, z oraz promień wyrównanego placu).
const WINDMILL := {"pos": Vector2(-28.0, 6.0), "radius": 4.5}
const FARM := {"pos": Vector2(-22.0, -62.0), "radius": 11.5}
const GRAVEYARD := {"pos": Vector2(-1.0, -49.0), "radius": 6.0}
const PADS: Array = [WINDMILL, FARM, GRAVEYARD]

const ROADS: Array = [
	[Vector2(-8, -30), Vector2(-18, -24), Vector2(-31, -20), Vector2(-44, -14), Vector2(-56, -9)],
	[Vector2(-31, -20), Vector2(-31, -10), Vector2(-27, -3), Vector2(-25, 3.5)],
	[Vector2(-18, -24), Vector2(-16, -36), Vector2(-19, -46), Vector2(-22, -53)],
	[Vector2(-8, -30), Vector2(-4, -36), Vector2(-1, -42.5)],
	[Vector2(-8, -30), Vector2(-4, -34), Vector2(0, -38), Vector2(4, -42), Vector2(8, -46), Vector2(12, -50), Vector2(16, -54), Vector2(19, -58), Vector2(23, -62),
			Vector2(25, -66), Vector2(25, -70), Vector2(25, -74), Vector2(28, -78), Vector2(32, -81), Vector2(36, -81), Vector2(40, -81), Vector2(44, -79), Vector2(46, -75), Vector2(50, -70)],
	[Vector2(-62, 8), Vector2(-74, 18), Vector2(-77, 34), Vector2(-72, 50), Vector2(-79, 66), Vector2(-71, 82), Vector2(-64, 95)],
]

var seeds: Array = []        # [{pos: Vector2, comp: int, kind: String, angle: float}]
var roads: Array = []        # [PackedVector2Array] wygładzone
var _data: WorldMapData = null
var _mask: Image = null
var _blend: Image = null
var _zone_dist: PackedFloat32Array = PackedFloat32Array()  # odległość od brzegu strefy pól [m], + w środku
var _road_box: Array[Rect2] = []


func setup(data: WorldMapData) -> void:
	_data = data
	_mask = Image.load_from_file(ProjectSettings.globalize_path(SOIL_MASK))
	_blend = Image.load_from_file(ProjectSettings.globalize_path(BLEND_MASK))
	_zone_dist = _signed_distance(data.masks["fields"])
	roads.clear()
	_road_box.clear()
	var all_roads: Array = ROADS.duplicate()
	var trail: Variant = JSON.parse_string(FileAccess.get_file_as_string(WorldMapData.TRAIL_JSON))
	if trail is Dictionary:  # droga do klasztoru to teraz górska dróżka przez most (do omijania i latarni)
		var pts_t: Array = []
		for key: String in ["zachod", "wschod"]:
			for q: Array in (trail as Dictionary)[key]:
				pts_t.append(Vector2(float(q[0]), float(q[1])))
		all_roads[WorldMapData.MONASTERY_ROAD] = pts_t
	for r: Array in all_roads:
		var pts := PackedVector2Array()
		for i in range(r.size() - 1):
			var p0: Vector2 = r[maxi(i - 1, 0)]
			var p1: Vector2 = r[i]
			var p2: Vector2 = r[i + 1]
			var p3: Vector2 = r[mini(i + 2, r.size() - 1)]
			for k in range(10):
				pts.append(p1.cubic_interpolate(p2, p0, p3, float(k) / 10.0))
		pts.append(r[r.size() - 1])
		roads.append(pts)
		var box := Rect2(pts[0], Vector2.ZERO)
		for p: Vector2 in pts:
			box = box.expand(p)
		_road_box.append(box.grow(10.0))
	seeds.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var comp := WorldMapGen._components(data.masks["fields"])
	var k := 0
	for c: int in comp["ids"]:
		var lo := Vector2(1e9, 1e9)
		var hi := -lo
		for idx in range(WorldMapData.N * WorldMapData.N):
			if (comp["labels"] as PackedInt32Array)[idx] == c:
				@warning_ignore("integer_division")
				var p := WorldMapData.grid_to_world(idx % WorldMapData.N, idx / WorldMapData.N)
				lo = lo.min(p)
				hi = hi.max(p)
		var base_angle := rng.randf_range(-0.3, 0.3)
		var z := lo.y + SEED_SPACING_M * 0.35
		var row := 0
		while z < hi.y:
			var x := lo.x + SEED_SPACING_M * (0.35 + 0.4 * float(row % 2))
			while x < hi.x:
				var p := Vector2(x, z) + Vector2(rng.randf_range(-3.5, 3.5), rng.randf_range(-3.5, 3.5))
				if _near_field(p, 4.0):
					seeds.append({"pos": p, "comp": c, "kind": KINDS[k % KINDS.size()],
							"angle": base_angle + (PI * 0.5 if rng.randf() < 0.4 else 0.0) + rng.randf_range(-0.15, 0.15)})
					k += 1
				x += SEED_SPACING_M
			z += SEED_SPACING_M * 0.9
			row += 1


func _near_field(p: Vector2, r: float) -> bool:
	var m: PackedByteArray = _data.masks["fields"]
	for o: Vector2 in [Vector2.ZERO, Vector2(r, 0), Vector2(-r, 0), Vector2(0, r), Vector2(0, -r)]:
		if WorldMapData.mask_at(m, p.x + o.x, p.y + o.y):
			return true
	return false


## Dwie najbliższe działki i odległość punktu od granicy między nimi: {a, b, border, third}.
func nearest(p: Vector2) -> Dictionary:
	var a := -1
	var b := -1
	var da := INF
	var db := INF
	var dc := INF
	for i in range(seeds.size()):
		var d := p.distance_squared_to(seeds[i]["pos"])
		if d < da:
			dc = db
			b = a
			db = da
			a = i
			da = d
		elif d < db:
			dc = db
			b = i
			db = d
		elif d < dc:
			dc = d
	var sep: float = (seeds[a]["pos"] as Vector2).distance_to(seeds[b]["pos"])
	return {"a": a, "b": b, "border": (db - da) / (2.0 * sep), "third": sqrt(dc) - sqrt(da)}


func road_distance(p: Vector2) -> float:
	var best := INF
	for r in range(roads.size()):
		if not _road_box[r].has_point(p):
			continue
		var pts: PackedVector2Array = roads[r]
		for k in range(pts.size() - 1):
			best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, pts[k], pts[k + 1])))
	return best


static func pad_distance(p: Vector2) -> float:
	var best := INF
	for pad: Dictionary in PADS:
		best = minf(best, p.distance_to(pad["pos"]) - float(pad["radius"]))
	return best


func raw_slope_deg(p: Vector2) -> float:
	var h := _data.raw_height
	var gx := (WorldMapData.sample(h, p.x + 1.0, p.y) - WorldMapData.sample(h, p.x - 1.0, p.y)) * 0.5
	var gz := (WorldMapData.sample(h, p.x, p.y + 1.0) - WorldMapData.sample(h, p.x, p.y - 1.0)) * 0.5
	return rad_to_deg(atan(sqrt(gx * gx + gz * gz)))


## Odległość do brzegu maski (dwuprzebiegowe przybliżenie 3-4), dodatnia w środku, ujemna na zewnątrz.
static func _signed_distance(m: PackedByteArray) -> PackedFloat32Array:
	var n := WorldMapData.N
	var out := PackedFloat32Array()
	out.resize(n * n)
	for inside: int in [1, 0]:
		var d := PackedFloat32Array()
		d.resize(n * n)
		for i in range(n * n):
			d[i] = 1e6 if m[i] == inside else 0.0
		for pass_i in range(2):
			var s := 1 if pass_i == 0 else -1
			for jj in range(n):
				var j := jj if s > 0 else n - 1 - jj
				for ii in range(n):
					var i := ii if s > 0 else n - 1 - ii
					var idx := j * n + i
					if d[idx] == 0.0:
						continue
					var best := d[idx]
					if i - s >= 0 and i - s < n:
						best = minf(best, d[idx - s] + 1.0)
					if j - s >= 0 and j - s < n:
						best = minf(best, d[idx - s * n] + 1.0)
						if i - 1 >= 0:
							best = minf(best, d[idx - s * n - 1] + 1.414)
						if i + 1 < n:
							best = minf(best, d[idx - s * n + 1] + 1.414)
					d[idx] = best
		for i in range(n * n):
			if m[i] == inside:
				out[i] = d[i] * WorldMapData.STEP * (1.0 if inside == 1 else -1.0)
	return out


func zone_distance(p: Vector2) -> float:
	return WorldMapData.sample(_zone_dist, p.x, p.y)


## Obrys: maska z plamami (0 = trawa, 1 = ziemia).
func soil_mask(p: Vector2) -> float:
	return _tiled(_mask, p / SOIL_MASK_TILE_M)


## Stopniowe mieszanie: miękkie chmury z rozciągniętym kontrastem (obrócone względem plam).
func blend_mask(p: Vector2) -> float:
	return smoothstep(0.25, 0.75, _tiled(_blend, p.rotated(0.65) / BLEND_MASK_TILE_M + Vector2(0.37, 0.71)))


## Dwuliniowa próbka obrazu z zawijaniem.
static func _tiled(img: Image, uv: Vector2) -> float:
	var w := img.get_width()
	var h := img.get_height()
	var fx := fposmod(uv.x, 1.0) * w
	var fy := fposmod(uv.y, 1.0) * h
	var x := int(fx) % w
	var y := int(fy) % h
	var u := fx - floorf(fx)
	var v := fy - floorf(fy)
	return lerpf(lerpf(img.get_pixel(x, y).r, img.get_pixel((x + 1) % w, y).r, u),
			lerpf(img.get_pixel(x, (y + 1) % h).r, img.get_pixel((x + 1) % w, (y + 1) % h).r, u), v)


## Gęstość upraw działki `idx` w punkcie (0..1): rzednie razem z ziemią wg maski oraz przy miedzy i drodze.
func crop_density(p: Vector2, idx: int) -> float:
	if seeds.is_empty() or not WorldMapData.mask_at(_data.masks["fields"], p.x, p.y):
		return 0.0
	var n := nearest(p)
	var rd := road_distance(p)
	if int(n["a"]) != idx or float(n["border"]) < CROP_BORDER_M - 0.4 or rd < CROP_ROAD_M - 0.4 or not in_farmland(p):
		return 0.0
	var soil := soil_weight(p)
	if soil < PLANT_SOIL_MIN:
		return 0.0
	return smoothstep(PLANT_SOIL_MIN, 0.95, soil) * lerpf(0.35, 1.0, smoothstep(CROP_BORDER_M - 0.4, CROP_BORDER_M + 0.8, float(n["border"])))


## Waga ziemi (0..1) na polach: ku brzegom strefy, miedzom, drogom i placom obrys rozpada się wzdłuż plam, a chmury
## stopniują mieszankę (w środku lekko, przy brzegu mocno — kępy trawy przez ziemię).
func soil_weight(p: Vector2) -> float:
	var dz := zone_distance(p)
	if dz < -2.0 or seeds.is_empty():
		return 0.0
	var f := smoothstep(-1.5, EDGE_FALLOFF_M, dz)
	f = minf(f, smoothstep(0.6, 2.8, float(nearest(p)["border"])))
	f = minf(f, smoothstep(ROAD_HALF_M, ROAD_HALF_M + 2.0, road_distance(p)))
	f = minf(f, smoothstep(0.0, 1.5, pad_distance(p)))
	if f <= 0.0:
		return 0.0
	var t := lerpf(1.15, -0.1, f)
	return smoothstep(t - 0.2, t + 0.2, soil_mask(p)) * (1.0 - (1.0 - blend_mask(p)) * lerpf(0.8, 0.22, f))


## Waga wydeptanej ziemi (drogi i ścieżki między działkami); brzegi poszarpane tą samą maską.
func path_weight(p: Vector2) -> float:
	var rd := road_distance(p)
	var m := soil_mask(p * 1.9)
	var w := 0.0
	if rd < ROAD_HALF_M + 1.5:
		w = 1.0 - smoothstep(-0.3, 0.7, rd - ROAD_HALF_M * (0.6 + 0.7 * m))
	if zone_distance(p) > 0.0 and not seeds.is_empty() and float(nearest(p)["border"]) < 1.2:
		w = maxf(w, 0.75 * m)
	return w


## Ogólne warunki na cokolwiek z gospodarstwa: w strefie pól, nie nad rzeką, nie na stromiźnie, nie na placu.
func in_farmland(p: Vector2) -> bool:
	return WorldMapData.mask_at(_data.masks["fields"], p.x, p.y) and pad_distance(p) > 0.8 \
			and absf(p.x) < 97.0 and absf(p.y) < 97.0 and raw_slope_deg(p) <= 13.0 and _data.river_distance_exact(p.x, p.y) > 4.2


## Indeks działki, której uprawa zajmuje punkt, albo -1.
func plot_at(p: Vector2) -> int:
	if seeds.is_empty() or not WorldMapData.mask_at(_data.masks["fields"], p.x, p.y):
		return -1
	var n := nearest(p)
	if float(n["border"]) < CROP_BORDER_M or road_distance(p) < CROP_ROAD_M or not in_farmland(p) \
			or soil_weight(p) < CROP_SOIL_MIN:
		return -1
	return n["a"]
