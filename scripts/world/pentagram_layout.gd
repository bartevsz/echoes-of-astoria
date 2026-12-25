@tool
class_name PentagramLayout
extends RefCounted

## Czysta geometria areny-pentagramu (bez wezlow): 5 wierzcholkow gwiazdy = 5 sal treningowych, 5 drog-cieciw
## (wierzcholek i -> i+2), piecioboczny hub w miejscu przeciec drog. Uklad XZ (x, z), y = poziom podlogi.
## Skrypt jest jedynym zrodlem wymiarow dla generatora (PentagramBuilder), testow i logiki gry.

const TIP_RADIUS: float = 66.0
const ROAD_WIDTH: float = 6.0
const WALL_HEIGHT: float = 8.0
const WALL_THICK: float = 1.0
const FLOOR_THICK: float = 0.5
## Droga lezy 2 cm nizej niz sale i hub (brak z-fightingu, schodek niewyczuwalny).
const ROAD_DROP: float = 0.02

const ROOM_NAMES: Array[String] = ["Sala Ostrzy", "Sala Ciezkiej Broni", "Strzelnica", "Leze Ghula", "Topielisko"]
const ROOM_NODE_NAMES: Array[String] = ["Sala_Ostrzy", "Sala_Ciezkiej_Broni", "Strzelnica", "Leze_Ghula", "Topielisko"]
const ROOM_SIDES: Array[int] = [8, 10, 8, 8, 12]
const ROOM_RADIUS: Array[float] = [17.0, 19.0, 21.0, 18.0, 18.0]

static var _rings_cache: Dictionary = {}


static func tip_angle(i: int) -> float:
	return -PI * 0.5 + TAU * float(posmod(i, 5)) / 5.0


static func tip(i: int) -> Vector2:
	var a := tip_angle(i)
	return Vector2(cos(a), sin(a)) * TIP_RADIUS


static func tips() -> Array[Vector2]:
	var out: Array[Vector2] = []
	for i in 5:
		out.append(tip(i))
	return out


## Koniec cieciwy `i`: wierzcholek i -> wierzcholek i+2.
static func chord_end(i: int) -> Vector2:
	return tip(posmod(i + 2, 5))


static func chord_length() -> float:
	return tip(0).distance_to(tip(2))


## Piec wierzcholkow wewnetrznego piecioboku (przeciecia drog): V_i = cieciwa(i) x cieciwa(i+1).
static func inner_vertices() -> Array[Vector2]:
	var out: Array[Vector2] = []
	for i in 5:
		var a0 := tip(i)
		var a1 := chord_end(i)
		var b0 := tip(i + 1)
		var b1 := chord_end(i + 1)
		var r: Variant = Geometry2D.line_intersects_line(a0, a1 - a0, b0, b1 - b0)
		out.append(r as Vector2)
	return out


static func hub_circumradius() -> float:
	return TIP_RADIUS * cos(TAU / 5.0) / cos(PI / 5.0)


static func hub_apothem() -> float:
	return hub_circumradius() * cos(PI / 5.0)


## Wielokat huba (kolejnosc wierzcholkow wg kata).
static func hub_polygon() -> PackedVector2Array:
	var vs := inner_vertices()
	vs.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.angle() < b.angle())
	return PackedVector2Array(vs)


## Prostokat drogi (cieciwy) `i` o szerokosci ROAD_WIDTH.
static func road_quad(i: int) -> PackedVector2Array:
	var a := tip(i)
	var b := chord_end(i)
	var n := (b - a).normalized().orthogonal() * (ROAD_WIDTH * 0.5)
	return PackedVector2Array([a + n, b + n, b - n, a - n])


## Kierunek (kat obrotu wokol Y) ulozenia lokalnego ukladu sali: lokalne +Z wskazuje na hub, -Z w glab sali.
static func room_yaw(i: int) -> float:
	var a := tip_angle(i)
	return atan2(-cos(a), -sin(a))


static func room_transform(i: int) -> Transform3D:
	var t := tip(i)
	return Transform3D(Basis(Vector3.UP, room_yaw(i)), Vector3(t.x, 0.0, t.y))


## Wierzcholki sali `i` w ukladzie lokalnym (x, z): plaski bok zwrocony w strone huba (+Z).
static func room_local_polygon(i: int) -> PackedVector2Array:
	var n: int = ROOM_SIDES[i]
	var r: float = ROOM_RADIUS[i]
	var pts := PackedVector2Array()
	for k in n:
		var a := (float(k) + 0.5) * TAU / float(n)
		pts.append(Vector2(sin(a), cos(a)) * r)
	return pts


static func room_apothem(i: int) -> float:
	return ROOM_RADIUS[i] * cos(PI / float(ROOM_SIDES[i]))


static func local_to_world(i: int, local: Vector2) -> Vector2:
	var p := room_transform(i) * Vector3(local.x, 0.0, local.y)
	return Vector2(p.x, p.z)


static func room_polygon(i: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in room_local_polygon(i):
		out.append(local_to_world(i, p))
	return out


## Trasa od srodka huba do srodka sali `i`: przez wierzcholek huba (przeciecie drog) i cieciwe do wierzcholka.
## `side` 0/1 wybiera jedna z dwoch drog wchodzacych do sali.
static func route(i: int, side: int = 0) -> Array[Vector2]:
	var t := tip(i)
	var vs := inner_vertices()
	# wierzcholki huba lezace na dwoch drogach wchodzacych do sali i (cieciwy i oraz i+3)
	var on_road_a: Array[Vector2] = [vs[posmod(i, 5)], vs[posmod(i - 1, 5)]]
	var on_road_b: Array[Vector2] = [vs[posmod(i + 3, 5)], vs[posmod(i + 2, 5)]]
	var pick_a := on_road_a[0] if on_road_a[0].distance_to(t) < on_road_a[1].distance_to(t) else on_road_a[1]
	var pick_b := on_road_b[0] if on_road_b[0].distance_to(t) < on_road_b[1].distance_to(t) else on_road_b[1]
	var corner := pick_a if side == 0 else pick_b
	return [Vector2.ZERO, corner, t]


# --- teren chodzony: suma sal, drog i huba ----------------------------------------------------------------

static func _is_hole(poly: PackedVector2Array) -> bool:
	return Geometry2D.is_polygon_clockwise(poly)


## Obrys zewnetrzny i otwory (trojkaty-trapezy miedzy drogami) sumy wszystkich czesci. {"outer": PackedVector2Array, "holes": Array}
static func walkable_rings() -> Dictionary:
	if not _rings_cache.is_empty():
		return _rings_cache
	var parts: Array[PackedVector2Array] = []
	for i in 5:
		parts.append(room_polygon(i))
	parts.append(hub_polygon())
	for i in 5:
		parts.append(road_quad(i))
	var outers: Array[PackedVector2Array] = []
	var holes: Array[PackedVector2Array] = []
	for p in parts:
		var cur: PackedVector2Array = p
		if _is_hole(cur):
			cur.reverse()
		# istniejace otwory pomniejszamy o nowa czesc
		var new_holes: Array[PackedVector2Array] = []
		for h in holes:
			for piece in Geometry2D.clip_polygons(h, cur):
				if not _is_hole(piece):
					new_holes.append(piece)
		holes = new_holes
		var rest: Array[PackedVector2Array] = []
		for o in outers:
			var merged := Geometry2D.merge_polygons(cur, o)
			var o_list: Array[PackedVector2Array] = []
			var h_list: Array[PackedVector2Array] = []
			for m in merged:
				if _is_hole(m):
					h_list.append(m)
				else:
					o_list.append(m)
			if o_list.size() == 1:
				cur = o_list[0]
				holes.append_array(h_list)
			else:
				rest.append(o)
		rest.append(cur)
		outers = rest
	_rings_cache = {"outer": outers[0] if not outers.is_empty() else PackedVector2Array(), "holes": holes, "outer_count": outers.size()}
	return _rings_cache


static func is_walkable(p: Vector2, margin: float = 0.0) -> bool:
	var rings := walkable_rings()
	var outer: PackedVector2Array = rings["outer"]
	if not Geometry2D.is_point_in_polygon(p, outer):
		return false
	for h in rings["holes"]:
		if Geometry2D.is_point_in_polygon(p, h):
			return false
	if margin > 0.0 and distance_to_boundary(p) < margin:
		return false
	return true


static func distance_to_boundary(p: Vector2) -> float:
	var rings := walkable_rings()
	var best := INF
	var all: Array = [rings["outer"]]
	all.append_array(rings["holes"])
	for ring: PackedVector2Array in all:
		for k in ring.size():
			var a := ring[k]
			var b := ring[(k + 1) % ring.size()]
			best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b)))
	return best


## Indeks sali, w ktorej lezy punkt (wielokat sali), albo -1 (droga / hub).
static func room_at(p: Vector2) -> int:
	for i in 5:
		if Geometry2D.is_point_in_polygon(p, room_polygon(i)):
			return i
	return -1


static func in_hub(p: Vector2) -> bool:
	return Geometry2D.is_point_in_polygon(p, hub_polygon())


## Najblizsza sala (wg odleglosci do wierzcholka) — do motywow scian przy drogach.
static func nearest_room(p: Vector2) -> int:
	var best := 0
	var bd := INF
	for i in 5:
		var d := p.distance_to(tip(i))
		if d < bd:
			bd = d
			best = i
	return best


## Ramka otaczajaca obszar chodzony (x min, z min, szerokosc, wysokosc).
static func bounds() -> Rect2:
	var outer: PackedVector2Array = walkable_rings()["outer"]
	var r := Rect2(outer[0], Vector2.ZERO)
	for p in outer:
		r = r.expand(p)
	return r
