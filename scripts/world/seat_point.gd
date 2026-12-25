class_name SeatPoint
extends RefCounted

## Punkty siedzące SEAT_* (empties z modelu klasztoru: ala_sol_monastery.glb) i pomocnicze zapytania.
## Znacznik leży na powierzchni siedziska (0,45 m nad posadzką), jego przód (-Z) patrzy w stronę ołtarza,
## oś X biegnie wzdłuż ławy. Siedzenia można też dodać ręcznie: Node3D w grupie `seat_points`.

const PREFIX := "SEAT_"
const GROUP := &"seat_points"
## Meta na siedzisku zajętym przez mieszkańca (MonasteryResidents): gracz tam nie usiądzie.
const OCCUPIED_META := &"occupied"
const SEAT_HEIGHT_M: float = 0.45
## Wysokość oczu siedzącego nad posadzką [m].
const EYE_HEIGHT_M: float = 1.15
## Zasięg siadania w poziomie [m] i największa różnica wysokości posadzki [m].
const REACH_M: float = 1.5
const MAX_HEIGHT_DIFF_M: float = 0.5
## Siedzisko musi być z grubsza przed kamerą (cos kąta; ok. 56 stopni).
const MIN_LOOK_DOT: float = 0.55
## Trafienie promienia w tej odległości od siedziska to sama ława (np. oparcie), nie przeszkoda [m].
const OWN_PEW_RADIUS_M: float = 0.55
const STAND_PROBE_STEP_M: float = 0.3
const STAND_PROBE_MAX_M: float = 8.0


## Wszystkie punkty siedzące w drzewie: grupa `seat_points` oraz SEAT_* pod węzłami grupy `klasztor`.
static func collect(tree: SceneTree) -> Array[Node3D]:
	var out: Array[Node3D] = []
	if tree == null:
		return out
	for n: Node in tree.get_nodes_in_group(GROUP):
		if n is Node3D:
			out.append(n as Node3D)
	for root: Node in tree.get_nodes_in_group("klasztor"):
		for n: Node in root.find_children(PREFIX + "*", "Node3D", true, false):
			if not out.has(n):
				out.append(n as Node3D)
	return out


## Pozycja posadzki pod siedziskiem (w świecie).
static func floor_position(seat: Node3D) -> Vector3:
	return seat.global_position - Vector3(0.0, SEAT_HEIGHT_M, 0.0)


## Kierunek patrzenia siedzącego (poziomy, jednostkowy): przód węzła (-Z).
static func facing(seat: Node3D) -> Vector3:
	var f := -seat.global_basis.z
	f.y = 0.0
	return f.normalized() if f.length_squared() > 1e-6 else Vector3.FORWARD


## Czy z oka widać siedzisko (nie ma po drodze muru ani innej bryły).
static func is_visible_from(seat: Node3D, eye: Vector3, space: PhysicsDirectSpaceState3D, exclude: Array[RID]) -> bool:
	var target := seat.global_position + Vector3(0.0, 0.1, 0.0)
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, target, 1, exclude))
	return hit.is_empty() or (hit["position"] as Vector3).distance_to(target) <= OWN_PEW_RADIUS_M


## Najlepsze miejsce w zasięgu: blisko, na podobnej wysokości, przed kamerą (i widoczne, gdy podano `space`);
## z premią za to, na które patrzy kamera.
static func find_best(seats: Array[Node3D], feet: Vector3, eye: Vector3, forward: Vector3, taken: Node3D = null,
		space: PhysicsDirectSpaceState3D = null, exclude: Array[RID] = []) -> Node3D:
	var best: Node3D = null
	var best_score := INF
	for s: Node3D in seats:
		if s == taken or not is_instance_valid(s) or not s.is_inside_tree() or s.has_meta(OCCUPIED_META):
			continue
		var fp := floor_position(s)
		if absf(fp.y - feet.y) > MAX_HEIGHT_DIFF_M:
			continue
		var flat := Vector3(fp.x - feet.x, 0.0, fp.z - feet.z)
		var d := flat.length()
		if d > REACH_M:
			continue
		var look := forward.dot((s.global_position - eye).normalized())
		if look < MIN_LOOK_DOT:
			continue
		var score := d - 0.8 * look
		if score < best_score and (space == null or is_visible_from(s, eye, space, exclude)):
			best_score = score
			best = s
	return best


## Miejsce do wstania: najbliższy wolny punkt wzdłuż ławy (±X siedziska), gdzie mieści się kapsuła gracza.
## Zwraca Vector3.INF, gdy nie ma wolnego miejsca.
static func find_stand_spot(seat: Node3D, space: PhysicsDirectSpaceState3D, exclude: Array[RID]) -> Vector3:
	var base := floor_position(seat)
	var axis := seat.global_basis.x
	axis.y = 0.0
	axis = axis.normalized() if axis.length_squared() > 1e-6 else Vector3.RIGHT
	var cap := CapsuleShape3D.new()
	cap.radius = 0.34
	cap.height = 1.7
	var d := STAND_PROBE_STEP_M * 2.0
	while d <= STAND_PROBE_MAX_M:
		for sgn: float in [1.0, -1.0]:
			var p := base + axis * sgn * d
			var q := PhysicsShapeQueryParameters3D.new()
			q.shape = cap
			q.transform = Transform3D(Basis.IDENTITY, p + Vector3(0.0, 0.86 + 0.05, 0.0))
			q.exclude = exclude
			q.collision_mask = 1
			if not space.intersect_shape(q, 1).is_empty():
				continue
			var down := PhysicsRayQueryParameters3D.create(p + Vector3(0.0, 0.6, 0.0), p + Vector3(0.0, -0.5, 0.0), 1, exclude)
			var hit := space.intersect_ray(down)
			if hit.is_empty():
				continue
			return Vector3(p.x, (hit["position"] as Vector3).y + 0.02, p.z)
		d += STAND_PROBE_STEP_M
	return Vector3.INF
