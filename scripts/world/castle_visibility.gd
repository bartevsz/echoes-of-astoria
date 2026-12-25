class_name CastleVisibility
extends Node

## Widoczność i światła zamku w grze (węzeł dokłada FortCastle przy starcie, nie jest zapisany w scenie).
## - Wyposażenie i wykończenie pokoju znika, gdy kamera jest na innym piętrze albo daleko (reguła `room_visible`).
## - Świeci najwyżej MAX_LIGHTS najbliższych świateł i każde z nich rzuca cień. Światło bez cienia prześwieca przez
##   mury (pomarańczowe krawędzie na wieżach bramy i blankach), więc światła poza limitem gasną zamiast tracić cień.
## Wszystko liczone w układzie zamku, więc scena może stać w dowolnym miejscu i pod dowolnym kątem.
## Mgłą i ciemnością lochu, dziurą w terenie i okluderami na world_map zajmuje się castle_grounds.gd.

const PLAN := "res://data/world/castle_plan.json"
const TICK_SEC: float = 0.15
const MAX_LIGHTS: int = 12
var max_lights: int = MAX_LIGHTS
const LIGHT_FADE_SEC: float = 0.5
const LIGHT_RANGE_M: float = 30.0
## Zapas zasięgu: gaszeniem steruje ten węzeł, wbudowane zanikanie tylko domyka skraj. Cień sięga dalej niż światło.
const FADE_BEGIN_M: float = 28.0
const FADE_LENGTH_M: float = 6.0
const FADE_SHADOW_M: float = 40.0
## Pokój na piętrze kamery widać przez drzwi i okna z daleka. Piętro wyżej albo niżej tylko z pokoju, z którym łączą
## je schody albo galeria (`stack_of`), i z klatki schodowej; przez pełny strop nic nie widać.
const SAME_LEVEL_M: float = 26.0
const NEXT_LEVEL_M: float = 7.0
const NEXT_LEVEL_GAP_M: float = 4.6
## Pokoje bez ścian albo dachu: rekwizyty mają tam własne zasięgi, światła liczą się jak na dworze.
const OPEN_ROOMS := ["dziedziniec", "ogrod", "zaulek", "kuznia", "stajnia", "taras_kaplicy", "taras_ganku", "taras_bramy", "wieza_NW_szczyt"]
const STACKS := {"wielka_sala": "sala", "galeria": "sala", "skarbiec": "aneks", "relikwiarz": "aneks", "tajne_studium": "aneks",
	"komnata_pana": "pan", "ukryta_komnata": "pan"}
## Podział mapy cieni świateł punktowych przy zamku: 64 równe miejsca. Przy domyślnym (8 dużych, reszta małe) bliskie
## światła wypierały się nawzajem z dużych miejsc i cienie nieruchomego wnętrza rysowały się od nowa w każdej klatce.
## To ustawienie całego widoku, więc działa tylko przy zamku; dalej wraca poprzednie, żeby cienie wsi i klasztoru
## zostały takie same. Odległość liczona od bryły zamku, z histerezą.
const ATLAS_SPLIT: int = Viewport.SHADOW_ATLAS_QUADRANT_SUBDIV_16
const ATLAS_ENTER_M: float = 20.0
const ATLAS_LEAVE_M: float = 32.0
const TELEPORT_M: float = 6.0
const DOOR_TOUCH_M: float = 0.8
const DOOR_NEAR_M: float = 8.0

var castle: Node3D = null
var rooms: Dictionary = {}                # id -> {box: AABB, open: bool, nodes: Array[Node3D], shown: bool}
var lights: Array[Dictionary] = []        # node, room, base, level, on
var focus: Vector3 = Vector3.INF          # położenie kamery w układzie zamku
var doors: Array[Dictionary] = []         # door, at (układ zamku), rooms: Array[String]

var bounds: AABB = AABB()                 # wszystkie pokoje razem
var _timer: float = 0.0
var _atlas_view: Viewport = null          # widok z podziałem zamkowym
var _atlas_before: Array[int] = []


func setup(root: Node3D) -> void:
	castle = root
	rooms = read_rooms()
	for id: String in rooms:
		bounds = rooms[id]["box"] if bounds.size == Vector3.ZERO else bounds.merge(rooms[id]["box"])
	for holder_name: String in ["Wyposazenie", "Wykonczenie", "Cienie"]:
		var holder := castle.get_node_or_null(holder_name)
		if holder == null:
			continue
		for n: Node in holder.get_children():
			if rooms.has(String(n.name)):
				(rooms[String(n.name)]["nodes"] as Array).append(n)
	for n: Node in castle.find_children("*", "OmniLight3D", true, false):
		var l := n as OmniLight3D
		var flicker := l as FlickerLight
		var base := flicker.base_energy if flicker != null else l.light_energy
		lights.append({"node": l, "room": _room_of(l), "base": base, "level": 1.0, "on": true, "d": 0.0})
	_read_doors()


## Drzwi i pokoje, które łączą. Skrzydło znika razem z nimi: ze szczytu donżonu nie ma po co rysować drzwi piwnic.
func _read_doors() -> void:
	doors.clear()
	var holder := castle.get_node_or_null("Przejscia") as CastleDoors
	if holder == null:
		return
	for id: String in holder.doors:
		var d := holder.doors[id] as CastleDoor
		var at := holder.transform * d.middle
		var touching: Array[String] = []
		for room: String in rooms:
			if (rooms[room]["box"] as AABB).grow(DOOR_TOUCH_M).has_point(at + Vector3.UP):
				touching.append(room)
		doors.append({"door": d, "at": at, "rooms": touching})


func door_visible(row: Dictionary, eye: Vector3) -> bool:
	var touching: Array = row["rooms"]
	if touching.is_empty() or eye.distance_to(row["at"]) < DOOR_NEAR_M:
		return true
	return touching.any(func(id: String) -> bool: return rooms[id]["shown"])


static func read_rooms() -> Dictionary:
	var out := {}
	var plan := JSON.parse_string(FileAccess.get_file_as_string(PLAN)) as Dictionary
	for r: Dictionary in plan["pokoje"]:
		var id := String(r["id"])
		var h := float(r["wysokosc"])
		var rect := footprint(r)
		var open: bool = id in OPEN_ROOMS or h <= 0.0
		# Klatka schodowa ma w planie tylko parter, a jej biegi łączą wszystkie piętra domu.
		var y0 := -4.0 if id == "klatka" else float(r["z"])
		var y1 := 15.5 if id == "klatka" else float(r["z"]) + maxf(h, 2.5)
		out[id] = {"box": AABB(Vector3(rect.position.x, y0, rect.position.y), Vector3(rect.size.x, y1 - y0, rect.size.y)), "open": open, "nodes": [], "shown": true}
	return out


## Prostokąt pokoju w osiach X i Z zamku.
static func footprint(r: Dictionary) -> Rect2:
	var pts: PackedVector2Array = []
	if r.has("prostokat"):
		var b: Array = r["prostokat"]
		pts = [Vector2(b[0], -float(b[1])), Vector2(b[2], -float(b[3]))]
	elif r.has("pas"):
		for p: Array in r["pas"]:
			pts.append(Vector2(p[0], -float(p[1])))
			pts.append(Vector2(p[0], -float(p[1]) - float(r["glebokosc"])))
	else:
		var c: Array = r["srodek"] if r.has("srodek") else r["oktagon"]
		var a := float(r["apotema"])
		pts = [Vector2(float(c[0]) - a, -float(c[1]) - a), Vector2(float(c[0]) + a, -float(c[1]) + a)]
	var out := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		out = out.expand(p)
	return out


## Pokój, do którego należy punkt (układ zamku): najmniejsza odległość od bryły pokoju, przy remisie mniejszy pokój.
static func room_at(all: Dictionary, p: Vector3) -> String:
	var best := ""
	var best_score := INF
	for id: String in all:
		var box: AABB = all[id]["box"]
		var score := p.distance_to(p.clamp(box.position, box.end)) + box.get_volume() * 0.00001
		if score < best_score:
			best_score = score
			best = id
	return best


func _room_of(l: Node3D) -> String:
	var n: Node = l
	while n != null and n != castle:
		if rooms.has(String(n.name)):
			return String(n.name)
		n = n.get_parent()
	return room_at(rooms, castle.global_transform.affine_inverse() * l.global_position)


## Pion, do którego należy pokój: wieża, donżon, przybudówka, sala z galerią albo komnata pana z tajnymi schodami.
static func stack_of(id: String) -> String:
	if STACKS.has(id):
		return STACKS[id]
	if id.begins_with("wieza_"):
		return id.substr(0, 8)
	return "donzon" if id.begins_with("donzon_") else id


## Pokój pod dachem, w którym jest punkt, albo "" (dziedziniec, mury, tarasy).
func inside_room(eye: Vector3) -> String:
	var best := ""
	for id: String in rooms:
		if not rooms[id]["open"] and (rooms[id]["box"] as AABB).grow(0.7).has_point(eye):
			if best == "" or (rooms[id]["box"] as AABB).get_volume() < (rooms[best]["box"] as AABB).get_volume():
				best = id
	return best


func room_visible(id: String, eye: Vector3, here: String = "?") -> bool:
	var row: Dictionary = rooms[id]
	if row["open"]:
		return true
	var box: AABB = row["box"]
	var near := eye.clamp(box.position, box.end)
	var side := Vector2(near.x - eye.x, near.z - eye.z).length()
	var gap := absf(near.y - eye.y)
	if gap < 0.6:
		return side < SAME_LEVEL_M
	if gap > NEXT_LEVEL_GAP_M or side > NEXT_LEVEL_M:
		return false
	if here == "?":
		here = inside_room(eye)
	return here == "klatka" or (here != "" and stack_of(here) == stack_of(id))


func _process(delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null or castle == null:
		return
	_timer -= delta
	if _timer <= 0.0:
		_timer = TICK_SEC
		var eye := castle.global_transform.affine_inverse() * cam.global_position
		var jump := not focus.is_finite() or eye.distance_to(focus) > TELEPORT_M
		update(eye)
		_split_atlas(eye)
		if jump:
			apply_lights(INF)
	apply_lights(delta)


## Wybiera widoczne pokoje i światła dla kamery w punkcie `eye` (układ zamku).
func update(eye: Vector3) -> void:
	focus = eye
	var here := inside_room(eye)
	for id: String in rooms:
		var row: Dictionary = rooms[id]
		var shown := room_visible(id, eye, here)
		if shown == row["shown"]:
			continue
		row["shown"] = shown
		for n: Node3D in row["nodes"]:
			n.visible = shown
	for row in doors:
		var seen := door_visible(row, eye)
		for leaf: Dictionary in (row["door"] as CastleDoor).leaves:
			# Widoczność samego ciała należy do drzwi (płyta w fundamencie), więc tu chowają się jego dzieci.
			for n: Node in (leaf["body"] as Node3D).get_children():
				if n is Node3D and not n is CollisionShape3D:
					(n as Node3D).visible = seen
	var order: Array[Dictionary] = []
	var to_local := castle.global_transform.affine_inverse()
	for row in lights:
		var at := to_local * (row["node"] as Node3D).global_position
		var d := at.distance_to(eye)
		# Inne piętro liczy się jak dalsze: tam światło zasłania strop.
		row["d"] = d + maxf(0.0, absf(at.y - eye.y) - 2.5) * 1.5
		row["on"] = false
		if d < LIGHT_RANGE_M and rooms[row["room"]]["shown"]:
			order.append(row)
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["d"] < b["d"])
	for i in mini(max_lights, order.size()):
		order[i]["on"] = true


func apply_lights(delta: float) -> void:
	for row in lights:
		var goal := 1.0 if row["on"] else 0.0
		var l := row["node"] as OmniLight3D
		if row["level"] == goal and l.visible == row["on"]:
			continue
		if row["on"] and not l.visible:
			tune(l)
			l.visible = true
		row["level"] = move_toward(row["level"], goal, delta / LIGHT_FADE_SEC)
		var e: float = row["base"] * row["level"]
		if l is FlickerLight:
			(l as FlickerLight).base_energy = e
		else:
			l.light_energy = e
		if row["level"] <= 0.0 and not row["on"]:
			l.visible = false


## Na world_map LightingRig.tune_lights nadaje wszystkim światłom zasięgi latarni wiejskich; zamek ma własne.
static func tune(l: OmniLight3D) -> void:
	l.shadow_enabled = true
	l.distance_fade_enabled = true
	l.distance_fade_begin = FADE_BEGIN_M
	l.distance_fade_length = FADE_LENGTH_M
	l.distance_fade_shadow = FADE_SHADOW_M


func retune() -> void:
	for row in lights:
		tune(row["node"] as OmniLight3D)


func _split_atlas(eye: Vector3) -> void:
	var away := eye.distance_to(eye.clamp(bounds.position, bounds.end))
	if _atlas_view == null and away < ATLAS_ENTER_M:
		_atlas_view = get_viewport()
		_atlas_before.clear()
		for k in 4:
			_atlas_before.append(_atlas_view.get_positional_shadow_atlas_quadrant_subdiv(k))
			_atlas_view.set_positional_shadow_atlas_quadrant_subdiv(k, ATLAS_SPLIT as Viewport.PositionalShadowAtlasQuadrantSubdiv)
	elif _atlas_view != null and away > ATLAS_LEAVE_M:
		_restore_atlas()


func _restore_atlas() -> void:
	if is_instance_valid(_atlas_view):
		for k in 4:
			_atlas_view.set_positional_shadow_atlas_quadrant_subdiv(k, _atlas_before[k] as Viewport.PositionalShadowAtlasQuadrantSubdiv)
	_atlas_view = null


func _exit_tree() -> void:
	_restore_atlas()
