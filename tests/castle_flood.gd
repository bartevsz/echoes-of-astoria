class_name CastleFlood
extends RefCounted

## Fizyczne „zalewanie” zamku kapsułą gracza: z punktu startu próbuje kroków po 0,25 m prawdziwym CharacterBody3D
## (promień 0,36, wysokość 1,76, spadki do 45°, move_and_slide jak w player_controller.gd), więc każdy zapisany punkt
## jest miejscem, w którym gracz naprawdę może stanąć. Zeskoki zapisuje osobno (droga w jedną stronę).
## Wszystkie punkty są w układzie węzła podanego w `setup` (zamek), więc zamek może być przesunięty i obrócony.
## Wołać w klatce fizyki (po `await tree.physics_frame`), inaczej move_and_slide liczy inny krok czasu.

const CELL: float = 0.25
const LEVEL: float = 0.5
const TICKS: int = 3                       # ruchy na jeden krok; 0,25 m w 3 klatkach = 5 m/s (bieg gracza 5,2)
const MAX_DROP: float = 60.0
const ONE_WAY: float = 0.3                 # większe obniżenie na jednym kroku to zeskok, a nie zejście (45° daje 0,25)
const DIRS: Array[Vector3] = [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)]

var body: CharacterBody3D = null
var capsule: CapsuleShape3D = null
## Komórka -> numer punktu; punkty, poprzednicy, rodzaj wejścia (true = zeskok).
var cells: Dictionary = {}
var points: PackedVector3Array = []
var parents: PackedInt32Array = []
var dropped: PackedByteArray = []
## Zeskoki: [skąd, dokąd, wysokość]; wypadnięcia poza świat: [skąd].
var drops: Array = []
var lost: Array[Vector3] = []
## Punkty odrzucone przez filtr obszaru (np. fosa): [skąd, dokąd].
var outside: Array = []
var moves: int = 0
## Układ, w którym liczone są punkty (globalne położenie zamku).
var frame: Transform3D = Transform3D.IDENTITY
var _dt: float = 1.0 / 60.0


func setup(parent: Node, mask: int = 1) -> void:
	body = CharacterBody3D.new()
	body.name = "KapsulaPomiarowa"
	body.collision_layer = 0
	body.collision_mask = mask
	capsule = CapsuleShape3D.new()
	capsule.radius = 0.36
	capsule.height = 1.76
	var cs := CollisionShape3D.new()
	cs.shape = capsule
	cs.position.y = 0.88
	body.add_child(cs)
	parent.add_child(body)
	frame = (parent as Node3D).global_transform if parent is Node3D else Transform3D.IDENTITY


func free_body() -> void:
	if body != null and is_instance_valid(body):
		body.free()
	body = null


static func key_of(p: Vector3) -> Vector3i:
	return Vector3i(roundi(p.x / CELL), roundi(p.y / LEVEL), roundi(p.z / CELL))


func has_cell(p: Vector3) -> bool:
	var k := key_of(p)
	return cells.has(k) or cells.has(k + Vector3i(0, 1, 0)) or cells.has(k - Vector3i(0, 1, 0))


## Opuszcza kapsułę na podłoże. Zwraca punkt spoczynku albo INF.
func drop_to_floor(from: Vector3, depth: float = MAX_DROP) -> Vector3:
	body.position = from
	var hit := body.move_and_collide(Vector3(0.0, -depth, 0.0))
	if hit == null:
		return Vector3.INF
	# Zsunięcie ze stromizny albo krawędzi, aż stanie na podłodze.
	body.velocity = Vector3.ZERO
	for i in 240:
		body.velocity.y = maxf(body.velocity.y - 14.5 * _dt, -20.0)
		body.move_and_slide()
		if body.is_on_floor():
			return body.position
	return body.position if body.get_slide_collision_count() > 0 else Vector3.INF


## Jeden krok gracza. Zwraca INF, gdy zablokowany.
func step(from: Vector3, dir: Vector3) -> Dictionary:
	moves += 1
	# Płaska, pusta podłoga: wystarczy próba ruchu tuż nad ziemią i opuszczenie (ten sam wynik, kilka razy szybciej).
	var over := from + Vector3(0.0, 0.03, 0.0)
	var lifted := frame * Transform3D(Basis.IDENTITY, over)
	var way := frame.basis * dir
	if not body.test_move(lifted, way * CELL):
		var down := KinematicCollision3D.new()
		if body.test_move(lifted.translated(way * CELL), Vector3(0.0, -0.05, 0.0), down) and down.get_normal().y > 0.995:
			return {"p": over + dir * CELL + down.get_travel(), "drop": 0.0}
	body.position = from
	var speed := CELL / (TICKS * _dt)
	var on_floor := true
	var y0 := from.y
	var gone := 0.0
	var fall := 0.0
	for i in TICKS * 3:                      # na schodach krok w poziomie jest krótszy, więc idzie aż do pełnej komórki
		fall = 0.0 if on_floor else fall - 14.5 * _dt
		body.velocity = way * minf(speed, (CELL - gone) / _dt) + Vector3(0.0, -0.1 + fall, 0.0)
		body.move_and_slide()
		on_floor = body.is_on_floor()
		var now := (body.position - from).dot(dir)
		if now >= CELL - 0.004 or now - gone < 0.004:
			break
		gone = now
	var p := body.position
	if on_floor:
		return {"p": p, "drop": maxf(0.0, y0 - p.y) if y0 - p.y > ONE_WAY else 0.0}
	var land := drop_to_floor(p)
	if not land.is_finite():
		return {"p": Vector3.INF, "drop": INF}
	return {"p": land, "drop": maxf(0.0, p.y - land.y)}


## Zalewanie od `start`; `allow(p) -> bool` ogranicza obszar, `stop(p) -> bool` kończy wcześniej (zwraca true).
func run(start: Vector3, allow: Callable = Callable(), stop: Callable = Callable(), limit: int = 400000) -> bool:
	_dt = body.get_physics_process_delta_time()
	var s := drop_to_floor(start)
	if not s.is_finite():
		return false
	return _spread([_add(s, -1, false)], allow, stop, limit)


## Dalszy ciąg zalewania po zmianie w świecie (np. otwarciu sekretów) od znanych punktów spełniających `near(p)`.
func resume(near: Callable, allow: Callable = Callable()) -> void:
	var from: PackedInt32Array = []
	for i in points.size():
		if near.call(points[i]):
			from.append(i)
	_spread(from, allow, Callable(), 400000)


func _spread(queue: PackedInt32Array, allow: Callable, stop: Callable, limit: int) -> bool:
	var head := 0
	while head < queue.size() and head < limit:
		var i := queue[head]
		head += 1
		var from := points[i]
		if stop.is_valid() and stop.call(from):
			return true
		for d in DIRS:
			if has_cell(from + d * CELL):
				continue
			var r := step(from, d)
			var p: Vector3 = r["p"]
			if not p.is_finite():
				lost.append(from + d * CELL)
				continue
			if cells.has(key_of(p)):
				continue
			var fell := float(r["drop"]) > ONE_WAY
			if allow.is_valid() and not allow.call(p):
				outside.append([from, p])
				continue
			if fell:
				drops.append([from, p, r["drop"]])
			queue.append(_add(p, i, fell))
	return false


func _add(p: Vector3, parent: int, fell: bool) -> int:
	cells[key_of(p)] = points.size()
	points.append(p)
	parents.append(parent)
	dropped.append(1 if fell else 0)
	return points.size() - 1


## Droga od startu do punktu (do opisu usterek).
func trail(i: int) -> PackedVector3Array:
	var out: PackedVector3Array = []
	while i >= 0:
		out.append(points[i])
		i = parents[i]
	out.reverse()
	return out


## Punkty osiągnięte bez żadnego zeskoku (z nich wraca się tą samą drogą).
func walked() -> Dictionary:
	var ok: PackedByteArray = []
	ok.resize(points.size())
	var out := {}
	for i in points.size():
		ok[i] = 1 if parents[i] < 0 or (dropped[i] == 0 and ok[parents[i]] == 1) else 0
		if ok[i] == 1:
			out[key_of(points[i])] = true
	return out


## Czy punkt (x, y planu, z) leży w pokoju z castle_plan.json.
static func in_room(room: Dictionary, p: Vector3) -> bool:
	if absf(p.y - float(room["z"])) > 0.4:
		return false
	return in_footprint(room, p)


static func in_footprint(room: Dictionary, p: Vector3) -> bool:
	var x := p.x
	var y := -p.z
	if room.has("prostokat"):
		var r: Array = room["prostokat"]
		return x >= r[0] and x <= r[2] and y >= r[1] and y <= r[3]
	if room.has("pas"):
		var a := Vector2(room["pas"][0][0], room["pas"][0][1])
		var b := Vector2(room["pas"][1][0], room["pas"][1][1])
		var u := (b - a).normalized()
		var q := Vector2(x, y) - a
		return q.dot(u) >= 0.0 and q.dot(u) <= a.distance_to(b) and q.dot(Vector2(-u.y, u.x)) >= 0.0 and q.dot(Vector2(-u.y, u.x)) <= float(room["glebokosc"])
	var c: Array = room["srodek"] if room.has("srodek") else room["oktagon"]
	var half := float(room["apotema"])
	var dx := absf(x - float(c[0]))
	var dy := absf(y - float(c[1]))
	return dx <= half and dy <= half and (dx + dy) / sqrt(2.0) <= half
