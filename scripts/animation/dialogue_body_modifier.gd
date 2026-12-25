class_name DialogueBodyModifier
extends SkeletonModifier3D

## Ręce (IK dwóch kości), palce, tułów i głowa podczas rozmowy — nakładane na spokojny klip postawy, więc nogi
## i stopy zostają nietknięte. Pozy w układzie modelu (x na zewnątrz danej strony, y w górę, z w przód).
## Ręce, tułów i głowa dochodzą do celu dwustopniowo: ruch zaczyna się i kończy łagodnie, bez szarpnięcia.

const SIDES := ["Left", "Right"]
const FINGERS := ["Index", "Middle", "Ring", "Little"]
const JOINTS := ["Proximal", "Intermediate", "Distal"]
const THUMB := ["ThumbMetacarpal", "ThumbProximal", "ThumbDistal"]
const CURL_DEG := [52.0, 64.0, 42.0]
const TOGETHER_DEG := [4.0, 1.0, -2.5, -6.0]
## Od nadgarstka do opuszki wskazującego wzdłuż dłoni i w stronę jej wnętrza [m].
const TIP_REACH := Vector2(0.165, 0.030)
## Tempo każdego z dwóch stopni wygładzania [1/s] (ręce i tułów; obrót do rozmówcy; drobne ruchy głowy).
const FOLLOW: float = 7.0
const LOOK_FOLLOW: float = 8.0
const HEAD_FOLLOW: float = 13.0

## Cel: {"L": {...}, "R": {...}, "lean": Vector3 (skłon, skręt, przechył) [st.], "shrug": float}.
var target: Dictionary = {}
## Punkt, na który patrzy głowa (świat); INF = prosto.
var look_at_point := Vector3.INF
## Dodatkowe odchylenie głowy [st.]: skłon (+ w dół), skręt, przechył.
var head_offset := Vector3.ZERO
## Przygarbienie siatki [m] (kości są proste — barki i tułów przesunięte tylko w siatce).
var hunch: float = 0.0
var breath_scale: float = 1.0
## Starcze przygarbienie [st.]: wysunięta głowa i barki w przód.
var stoop: float = 0.0
## Gdzie po modyfikacji są oczy tej postaci (świat). Kości czytane poza modyfikatorem nie mają skłonu ani garbu.
var eyes_at := Vector3.INF

var _state: Dictionary = {}
var _mid: Dictionary = {}  # pierwszy stopień: idzie za celem, a _state za nim
var _look_mid := Vector2.ZERO
var _head_mid := Vector3.ZERO
var _look := Vector2.ZERO
var _head := Vector3.ZERO
var _time: float = 0.0
var _snap: bool = false
var _bones: Dictionary = {}
var _rest: Dictionary = {}


func setup(skeleton: Skeleton3D) -> void:
	_bones.clear()
	_rest.clear()
	var names: Array = ["Hips", "Spine", "Chest", "UpperChest", "Neck", "Head"]
	for side: String in SIDES:
		for part: String in ["Shoulder", "UpperArm", "LowerArm", "Hand"]:
			names.append(side + part)
		for f: String in FINGERS:
			for j: String in JOINTS:
				names.append(side + f + j)
		for t: String in THUMB:
			names.append(side + t)
	for n: String in names:
		var i := skeleton.find_bone(n)
		if i >= 0:
			_bones[n] = i
			_rest[n] = skeleton.get_bone_global_rest(i)


func bone(n: String) -> int:
	return _bones.get(n, -1)


## Ustawia stan od razu na cel (bez dochodzenia) — do rzutów w testach i renderach.
func snap() -> void:
	_state = {}
	_snap = true


func _process_modification_with_delta(delta: float) -> void:
	var sk := get_skeleton()
	if sk == null or target.is_empty() or _bones.is_empty():
		return
	_time += delta
	var k := 1.0 - exp(-delta * FOLLOW)
	if _state.is_empty():
		_state = target.duplicate(true)
		_mid = target.duplicate(true)
	else:
		_approach(_mid, target, k)
		_approach(_state, _mid, k)
	var lean: Vector3 = _state["lean"]
	var breath := sin(_time * 1.55) * 0.7 * breath_scale
	_turn(sk, "Spine", _angles(Vector3(lean.x * 0.55, lean.y * 0.4, lean.z * 0.5)))
	_turn(sk, "Chest", _angles(Vector3(lean.x * 0.45 - breath, lean.y * 0.6, lean.z * 0.5)))
	_head_look(sk, delta)
	for s in 2:
		_arm(sk, s, _state["L" if s == 0 else "R"], float(_state.get("shrug", 0.0)) + breath * 0.25)
	var head := bone("Head")
	if head >= 0:
		var pose := sk.get_bone_global_pose(head)
		var turned := pose.basis.orthonormalized() * (_rest["Head"] as Transform3D).basis.orthonormalized().inverse()
		eyes_at = sk.global_transform * (pose.origin + turned * Vector3(0.0, 0.10, 0.09))


static func _approach(state: Dictionary, goal: Dictionary, k: float) -> void:
	for key: String in goal:
		var g: Variant = goal[key]
		if g is Dictionary:
			_approach(state[key], g, k)
		elif g is Vector3:
			state[key] = (state[key] as Vector3).lerp(g, k)
		else:
			state[key] = lerpf(float(state[key]), float(g), k)


static func _angles(deg: Vector3) -> Quaternion:
	return Quaternion.from_euler(Vector3(deg_to_rad(deg.x), deg_to_rad(deg.y), deg_to_rad(deg.z)))


## Obrót kości o `q` w układzie szkieletu (wokół jej początku).
func _turn(sk: Skeleton3D, n: String, q: Quaternion) -> void:
	var i := bone(n)
	if i < 0:
		return
	var parent := sk.get_bone_parent(i)
	var pq := Quaternion.IDENTITY if parent < 0 else sk.get_bone_global_pose(parent).basis.get_rotation_quaternion()
	sk.set_bone_pose_rotation(i, pq.inverse() * q * pq * sk.get_bone_pose_rotation(i))


func _set_global(sk: Skeleton3D, i: int, q: Quaternion) -> void:
	var parent := sk.get_bone_parent(i)
	var pq := Quaternion.IDENTITY if parent < 0 else sk.get_bone_global_pose(parent).basis.get_rotation_quaternion()
	sk.set_bone_pose_rotation(i, (pq.inverse() * q).normalized())


static func _frame(along: Vector3, side: Vector3) -> Basis:
	var x := along.normalized()
	var z := side - x * side.dot(x)
	if z.length_squared() < 0.0001:
		z = x.cross(Vector3.UP)
		if z.length_squared() < 0.0001:
			z = x.cross(Vector3.FORWARD)
	z = z.normalized()
	return Basis(x, z.cross(x), z)


## Obrót, który z układu (rest_along, rest_side) robi (along, side).
static func _delta(rest_along: Vector3, rest_side: Vector3, along: Vector3, side: Vector3) -> Quaternion:
	return (_frame(along, side) * _frame(rest_along, rest_side).inverse()).get_rotation_quaternion()


func _arm(sk: Skeleton3D, s: int, pose: Dictionary, shrug: float, correction := Vector3.ZERO) -> void:
	var side: String = SIDES[s]
	var upper := bone(side + "UpperArm")
	var lower := bone(side + "LowerArm")
	var hand := bone(side + "Hand")
	if upper < 0 or lower < 0 or hand < 0:
		return
	var mirror := 1.0 if s == 0 else -1.0
	var m := Vector3(mirror, 1.0, 1.0)
	if bone(side + "Shoulder") >= 0 and correction == Vector3.ZERO:
		var round_q := Quaternion(Vector3.UP, deg_to_rad(-stoop * 0.55 * mirror))
		_turn(sk, side + "Shoulder", round_q * Quaternion(Vector3(0.0, 0.0, 1.0), deg_to_rad(shrug * mirror * 2.0)))
	# Cel w układzie klatki piersiowej (idzie za oddechem i skłonem).
	var chest := bone("UpperChest") if bone("UpperChest") >= 0 else bone("Chest")
	var carry := sk.get_bone_global_pose(chest) * (_rest["UpperChest" if _bones.has("UpperChest") else "Chest"] as Transform3D).affine_inverse()
	var p: Vector3 = (pose["p"] as Vector3) * m
	p.z += hunch * clampf((p.y - 1.12) / 0.42, 0.0, 1.0)
	var follow := clampf((p.y - 0.95) / 0.25, 0.0, 1.0)
	var goal := p.lerp(carry * p, follow)
	var fingers: Vector3 = ((pose["dir"] as Vector3) * m).normalized()
	var palm: Vector3 = ((pose["palm"] as Vector3) * m).normalized()
	# "face": p to miejsce opuszki na twarzy (układ głowy w spoczynku) — dłoń dochodzi tam razem z głową.
	var face := float(pose["face"])
	if face > 0.001 and bone("Head") >= 0:
		var head_carry := sk.get_bone_global_pose(bone("Head")) * (_rest["Head"] as Transform3D).affine_inverse()
		var tip := head_carry * ((pose["p"] as Vector3) * m + Vector3(0.0, 0.0, hunch))
		fingers = (head_carry.basis * fingers).normalized()
		palm = (head_carry.basis * palm).normalized()
		goal = goal.lerp(tip - fingers * TIP_REACH.x - palm * TIP_REACH.y, face) + correction
	var rest_upper: Transform3D = _rest[side + "UpperArm"]
	var rest_lower: Transform3D = _rest[side + "LowerArm"]
	var rest_hand: Transform3D = _rest[side + "Hand"]
	var l1 := rest_upper.origin.distance_to(rest_lower.origin)
	var l2 := rest_lower.origin.distance_to(rest_hand.origin)
	var root := sk.get_bone_global_pose(upper).origin
	var to := goal - root
	var dist := clampf(to.length(), absf(l1 - l2) + 0.02, (l1 + l2) * 0.995)
	var dir := to.normalized()
	var pole: Vector3 = (pose["pole"] as Vector3) * m
	var bend := pole - dir * pole.dot(dir)
	bend = bend.normalized() if bend.length_squared() > 0.0001 else Vector3(0.0, 0.0, -1.0)
	var cos_a := clampf((l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist), -1.0, 1.0)
	var elbow := root + dir * (l1 * cos_a) + bend * (l1 * sqrt(maxf(0.0, 1.0 - cos_a * cos_a)))
	var wrist := root + dir * dist
	# W pozie spoczynkowej ręce leżą wzdłuż x (dłonie w dół), łokieć zgina się ku tyłowi.
	var rest_along := Vector3(mirror, 0.0, 0.0)
	var back := Vector3(0.0, 0.0, -1.0)
	# "straight": nadgarstek prosty — palce w przedłużeniu przedramienia.
	fingers = fingers.slerp((wrist - elbow).normalized(), float(pose["straight"]))
	_set_global(sk, upper, _delta(rest_along, back, elbow - root, bend) * rest_upper.basis.get_rotation_quaternion())
	# Przedramię skręca się w połowie drogi do dłoni, żeby nadgarstek nie był ukręcony.
	var fore := (wrist - elbow).normalized()
	var by_elbow := _delta(rest_along, back, fore, bend)
	var by_palm := _delta(rest_along, Vector3.DOWN, fore, palm)
	_set_global(sk, lower, by_elbow.slerp(by_palm, 0.6) * rest_lower.basis.get_rotation_quaternion())
	_set_global(sk, hand, _delta(rest_along, Vector3.DOWN, fingers, palm) * rest_hand.basis.get_rotation_quaternion())
	_fingers(sk, side, mirror, float(pose["curl"]), float(pose["index"]), float(pose["thumb"]))
	# Drugi przebieg: opuszka wskazującego (po zgięciu) ma trafić w punkt na twarzy.
	var last := bone(side + "IndexDistal")
	if face > 0.001 and correction == Vector3.ZERO and last >= 0:
		var distal := sk.get_bone_global_pose(last)
		var reached := distal.origin + distal.basis.y.normalized() * 0.022
		var at := sk.get_bone_global_pose(bone("Head")) * (_rest["Head"] as Transform3D).affine_inverse() \
				* ((pose["p"] as Vector3) * m + Vector3(0.0, 0.0, hunch))
		_arm(sk, s, pose, shrug, (at - reached) * face)


## Zgięcie palców: `curl` wszystkie, `index` osobno wskazujący (-1 = jak reszta).
func _fingers(sk: Skeleton3D, side: String, mirror: float, curl: float, index: float, lift: float) -> void:
	for f in FINGERS.size():
		var c := curl * (0.92 + 0.05 * f) if f > 0 or index < 0.0 else index
		for j in JOINTS.size():
			var n := side + String(FINGERS[f]) + String(JOINTS[j])
			_bend(sk, n, Vector3(0.0, 0.0, -mirror), float(CURL_DEG[j]) * c)
			if j == 0 and bone(n) >= 0:
				# Lekkie zsunięcie palców (bez rozcapierzenia).
				var gq := (_rest[n] as Transform3D).basis.get_rotation_quaternion()
				var together := Quaternion(Vector3.UP, deg_to_rad(float(TOGETHER_DEG[f]) * mirror))
				var parent_rest := gq * sk.get_bone_rest(bone(n)).basis.get_rotation_quaternion().inverse()
				sk.set_bone_pose_rotation(bone(n), parent_rest.inverse() * together * parent_rest * sk.get_bone_pose_rotation(bone(n)))
	# Kciuk w pozie spoczynkowej schodzi pod dłoń; `lift` unosi go ku płaszczyźnie dłoni (płaska dłoń na piersi).
	var base := side + String(THUMB[0])
	for j in THUMB.size():
		_bend(sk, side + String(THUMB[j]), Vector3(0.0, mirror, 0.0), 24.0 + 6.0 * curl + maxf(curl - 1.0, 0.0) * 60.0 if j == 0 else 22.0 * curl)
	var i := bone(base)
	if i >= 0:
		var rest_q := (_rest[base] as Transform3D).basis.get_rotation_quaternion()
		var local := sk.get_bone_pose_rotation(i)
		var parent_rest := rest_q * sk.get_bone_rest(i).basis.get_rotation_quaternion().inverse()
		sk.set_bone_pose_rotation(i, parent_rest.inverse() * Quaternion(Vector3.RIGHT, deg_to_rad(-lift)) * parent_rest * local)


## Obrót członu względem pozy spoczynkowej wokół osi z układu modelu.
func _bend(sk: Skeleton3D, n: String, axis: Vector3, deg: float) -> void:
	var i := bone(n)
	if i < 0:
		return
	var global_rest: Transform3D = _rest[n]
	var gq := global_rest.basis.get_rotation_quaternion()
	var local := sk.get_bone_rest(i).basis.get_rotation_quaternion()
	sk.set_bone_pose_rotation(i, local * (gq.inverse() * Quaternion(axis.normalized(), deg_to_rad(deg)) * gq))


## Kierunek głowy na cel: wygładzane kąty względem przodu postaci, rozłożone na szyję i głowę.
func _head_look(sk: Skeleton3D, delta: float) -> void:
	var head := bone("Head")
	var neck := bone("Neck")
	if head < 0:
		return
	var want := Vector2.ZERO
	if look_at_point.is_finite():
		var at := sk.global_transform.affine_inverse() * look_at_point
		var eyes := sk.get_bone_global_pose(head).origin + Vector3(0.0, 0.13, 0.09)
		var d := at - eyes
		if d.length_squared() > 0.01:
			# W górę głowa idzie tylko trochę (resztę robią oczy), żeby nie zadzierać brody do kogoś stojącego wyżej.
			want.x = clampf(rad_to_deg(atan2(-d.y, Vector2(d.x, d.z).length())), -7.0, 26.0)
			want.y = clampf(rad_to_deg(atan2(d.x, d.z)), -48.0, 48.0)
	var look_k := 1.0 if _snap else 1.0 - exp(-delta * LOOK_FOLLOW)
	var head_k := 1.0 if _snap else 1.0 - exp(-delta * HEAD_FOLLOW)
	_look_mid = _look_mid.lerp(want, look_k)
	_look = _look.lerp(_look_mid, look_k)
	_head_mid = _head_mid.lerp(head_offset, head_k)
	_head = _head.lerp(_head_mid, head_k)
	_snap = false
	var rest_q := (_rest["Head"] as Transform3D).basis.get_rotation_quaternion()
	var goal := _angles(Vector3(_look.x + _head.x, _look.y + _head.y, _head.z))
	var now := sk.get_bone_global_pose(head).basis.get_rotation_quaternion() * rest_q.inverse()
	var turn := now.slerp(goal, 0.82) * now.inverse()
	if neck >= 0:
		_turn(sk, "Neck", Quaternion.IDENTITY.slerp(turn, 0.4))
		# Wysunięta głowa: szyja w przód, a kierunek patrzenia głowy bez zmian.
		_turn(sk, "Neck", _angles(Vector3(stoop, 0.0, 0.0)))
	_set_global(sk, head, now.slerp(goal, 0.82) * rest_q)
