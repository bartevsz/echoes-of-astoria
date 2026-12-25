class_name WildlifeFeet
extends RefCounted

## Łapy na ziemi (24.12, uwaga G3): po każdej klatce animacji pochyla model do stoku, a łapę w podporze trzyma
## w jednym punkcie świata aż do oderwania (IK dwukostne: ramię/udo i przedramię/podudzie). Gdy ciało odjedzie
## za daleko (obrót w miejscu, ruszanie, hamowanie), łapa robi krótki krok zamiast się ślizgać.
## Liczby: data/wildlife.json → feet (TODO(blocker: B256)).

const LEGS := {"FL": "leg_front_L", "FR": "leg_front_R", "HL": "leg_back_L", "HR": "leg_back_R"}
## Klipy bez trzymania łap: ciało leży, leci albo się przewraca.
const FREE_CLIPS: Array[StringName] = [
	&"Lie_Down", &"Rest", &"Stand_Up", &"Doze", &"Wake", &"Sleep_In", &"Sleep", &"Sleep_Out", &"Knockdown", &"Down",
	&"Get_Up", &"Leap", &"Pounce", &"Jump_Down", &"Death", &"Death_2", &"Death_3", &"Cower",
]
const AIR_CLIPS: Array[StringName] = [&"Leap", &"Pounce", &"Jump_Down"]
## Klipy z tułowiem w pionie: pochylenie do stoku tylko częściowe.
const UPRIGHT_CLIPS: Array[StringName] = [
	&"Stand_Two_In", &"Stand_Two", &"Stand_Two_Out", &"Tree_Scratch_In", &"Tree_Scratch", &"Tree_Scratch_Out", &"Rear_Up",
]


class Leg:
	var key: String
	var front: bool
	var up: int
	var lo: int
	var ft: int
	var toe: int
	var up_parent: int
	var toe_len: float
	var rest_tip: Vector3
	var locked: bool = false
	var lock_pos: Vector3
	var off: Vector3 = Vector3.ZERO  # przesunięcie pokazanej łapy względem klipu (świat, poziomo)
	var step_t: float = -1.0
	var step_from: Vector3
	var plant_t: float = 0.0
	var stance: float = 0.3  # średni czas podporu [s]
	var shown: Vector3  # pokazany czubek palców (świat)
	var height: float = 0.0  # wysokość czubka nad gruntem w klipie [m]


var legs: Array[Leg] = []
var withers: float = 0.8
## Pochylenie modelu do stoku [rad]: x = przód–tył, y = boki.
var tilt: Vector2 = Vector2.ZERO
var weight: float = 1.0
var drop: float = 0.0
var steps_made: int = 0
## Pień, o który opierają się przednie łapy: {"pos": Vector3, "radius": float} albo puste.
var trunk: Dictionary = {}

var _skel: Skeleton3D
var _root: Node3D
var _ground: Callable
var _y: float = 0.0
var _bend: float = 0.0
var _neck: int = -1
var _spine: int = -1
var _tail: int = -1
var _fresh: bool = true
var _last_pos: Vector3 = Vector3.INF
var _cfg: Dictionary = {}


func setup(skel: Skeleton3D, visual_root: Node3D, meta: Dictionary, p_withers: float, cfg: Dictionary) -> bool:
	_skel = skel
	_root = visual_root
	_cfg = cfg
	withers = p_withers
	legs.clear()
	for k: String in LEGS:
		var m: Dictionary = meta.get(k, {})
		var base: String = LEGS[k]
		var l := Leg.new()
		l.key = k
		l.front = k[0] == "F"
		l.up = skel.find_bone(base + "_upper")
		l.lo = skel.find_bone(base + "_lower")
		l.ft = skel.find_bone(base + "_foot")
		l.toe = skel.find_bone(base + "_toe")
		if m.is_empty() or l.up < 0 or l.lo < 0 or l.ft < 0 or l.toe < 0:
			legs.clear()
			return false
		l.up_parent = skel.get_bone_parent(l.up)
		l.toe_len = float(m["toe_len"])
		var t: Array = m["tip"]
		l.rest_tip = Vector3(float(t[0]), float(t[1]), float(t[2]))
		legs.append(l)
	_neck = skel.find_bone("neck_01")
	_spine = skel.find_bone("spine_02")
	_tail = skel.find_bone("tail_01")
	return true


func reset() -> void:
	_fresh = true
	drop = 0.0
	_bend = 0.0
	trunk = {}


func num(key: String, fallback: float) -> float:
	return float(_cfg.get(key, fallback))


## Wysokość gruntu pod punktem: teren, a na podłodze innej niż teren (most, skała, scena testowa) płaszczyzna podłogi.
func _height(a: WildlifeActor, on_terrain: bool, n: Vector3, x: float, z: float) -> float:
	if on_terrain:
		return float(_ground.call(x, z))
	var o := a.global_position
	return o.y - (n.x * (x - o.x) + n.z * (z - o.z)) / maxf(n.y, 0.4)


func update(a: WildlifeActor, delta: float, with_legs: bool) -> void:
	if legs.is_empty() or delta <= 0.0:
		return
	var pos := a.global_position
	if _last_pos == Vector3.INF or pos.distance_to(_last_pos) > 1.2 + 12.0 * delta:
		_fresh = true
	_last_pos = pos
	var clip := a.current_anim_logical
	_ground = a.ground_height_fn
	var on_terrain := _ground.is_valid() and absf(pos.y - float(_ground.call(pos.x, pos.z))) < 0.35
	var n := Vector3.UP
	if not on_terrain and a.is_on_floor():
		n = a.get_floor_normal()
	_apply_tilt(a, delta, clip, on_terrain, n)
	if not with_legs:
		for l in legs:
			l.locked = false
			l.off = Vector3.ZERO
			l.step_t = -1.0
		return
	_apply_bend(a, delta)
	var free := FREE_CLIPS.has(clip) or not (a.is_on_floor() or on_terrain)
	weight = 0.0 if free and _fresh else move_toward(weight, 0.0 if free else 1.0, delta * 7.0)
	_solve_legs(a, delta, on_terrain, n)
	_fresh = false


## Model pochylony do płaszczyzny czterech łap; środek modelu na tej płaszczyźnie (kapsuła ciała na stoku wisi).
func _apply_tilt(a: WildlifeActor, delta: float, clip: StringName, on_terrain: bool, n: Vector3) -> void:
	var b := a.global_transform.basis
	var o := a.global_position
	var h: Array[float] = []
	for l in legs:
		var w := o + b * Vector3(l.rest_tip.x, 0.0, l.rest_tip.z)
		h.append(_height(a, on_terrain, n, w.x, w.z))
	var zf := legs[0].rest_tip.z
	var zh := legs[2].rest_tip.z
	var sz := ((h[2] + h[3]) - (h[0] + h[1])) * 0.5 / maxf(zh - zf, 0.1)
	var sx := ((h[1] + h[3]) - (h[0] + h[2])) * 0.5 / maxf(legs[1].rest_tip.x - legs[0].rest_tip.x, 0.1)
	var goal := Vector2(-atan(sz), atan(sx))
	var lim := num("tilt_max_deg", 36.0)
	goal = goal.clamp(Vector2.ONE * -deg_to_rad(lim), Vector2.ONE * deg_to_rad(lim))
	# Leżące ciało przylega do stoku całkiem, stojące kompensuje przechył boczny nogami.
	goal.y *= 1.0 if FREE_CLIPS.has(clip) else num("roll_share", 0.55)
	goal *= num("upright_tilt", 0.35) if UPRIGHT_CLIPS.has(clip) else 1.0
	if AIR_CLIPS.has(clip):
		goal = Vector2.ZERO
	var mid := (h[0] + h[1] + h[2] + h[3]) * 0.25 - sz * (zf + zh) * 0.5
	var y_goal := clampf(mid - o.y, -0.35, 0.35) if a.is_on_floor() or on_terrain else 0.0
	if _fresh:
		tilt = goal
		_y = y_goal
	else:
		tilt = tilt.lerp(goal, 1.0 - exp(-delta * num("tilt_rate", 9.0)))
		_y = lerpf(_y, y_goal, 1.0 - exp(-delta * 14.0))
	_root.transform = Transform3D(Basis(Vector3.RIGHT, tilt.x) * Basis(Vector3.BACK, tilt.y),
			Vector3(0.0, _y - drop - a.corpse_sink, 0.0))


## Zgięcie szyi, grzbietu i ogona w skręcie (zwierzę patrzy tam, dokąd skręca).
func _apply_bend(a: WildlifeActor, delta: float) -> void:
	var goal := 0.0
	if a.is_walking_clip():
		goal = clampf(a.yaw_velocity() * num("bend_per_yaw", 0.16), -0.42, 0.42)
	_bend = lerpf(_bend, goal, 1.0 - exp(-delta * 6.0))
	if absf(_bend) < 0.008:
		return
	_turn_bone(_spine, _bend * 0.35)
	_turn_bone(_neck, _bend * 0.75)
	_turn_bone(_tail, _bend * 0.8)


func _turn_bone(bone: int, ang: float) -> void:
	if bone < 0:
		return
	var p := _skel.get_bone_parent(bone)
	var pq := _skel.get_bone_global_pose(p).basis.get_rotation_quaternion() if p >= 0 else Quaternion.IDENTITY
	var r := pq.inverse() * Quaternion(Vector3.UP, ang) * pq
	_skel.set_bone_pose_rotation(bone, (r * _skel.get_bone_pose_rotation(bone)).normalized())


func _solve_legs(a: WildlifeActor, delta: float, on_terrain: bool, n: Vector3) -> void:
	var s := _skel.global_transform
	var si := s.affine_inverse()
	var v := _root.global_transform
	var vi := v.affine_inverse()
	var up := v.basis.y.normalized()
	var clip := a.current_anim_logical
	var turning := clip == &"Turn_L" or clip == &"Turn_R"
	var moving := a.body_speed() > 0.25
	var om := 0.0 if turning else a.yaw_velocity()
	var lim := withers * (num("step_limit_moving", 0.24) if moving or turning else num("step_limit_still", 0.045))
	var on := num("contact_height", 0.012)
	var stepping := 0
	for l in legs:
		if l.step_t >= 0.0:
			stepping += 1
	var over_max := 0.0
	var poses: Array = []
	for l in legs:
		poses.append([_skel.get_bone_global_pose(l.up), _skel.get_bone_global_pose(l.lo), _skel.get_bone_global_pose(l.ft),
				_skel.get_bone_global_pose(l.toe), _skel.get_bone_global_pose(l.up_parent)])
	for i in legs.size():
		var l := legs[i]
		var pu: Transform3D = poses[i][0]
		var pl: Transform3D = poses[i][1]
		var pf: Transform3D = poses[i][2]
		var pt: Transform3D = poses[i][3]
		var tip := s * (pt * Vector3(0.0, l.toe_len, 0.0))
		l.height = (vi * tip).y - l.rest_tip.y
		# Cel klipu na prawdziwym gruncie: różnica między gruntem a płaszczyzną modelu, malejąca z uniesieniem łapy.
		var g := tip
		var gy := _height(a, on_terrain, n, tip.x, tip.z)
		var plane_y := tip.y - (l.height + l.rest_tip.y) * up.y
		g.y += (gy - plane_y) * clampf(1.0 - l.height / (0.6 * withers), 0.0, 1.0)
		if _fresh:
			l.locked = false
			l.off = Vector3.ZERO
			l.step_t = -1.0
		var lead := Vector3.ZERO
		if om != 0.0:
			var r := g - a.global_position
			lead = (Vector3(om * r.z, 0.0, -om * r.x) * l.stance * 0.5).limit_length(withers * 0.2)
		var planted := l.height < (on * 1.8 if l.locked else on)
		var shown := g
		if planted:
			if not l.locked:
				l.locked = true
				l.plant_t = 0.0
				l.step_t = -1.0
				l.lock_pos = g + l.off
			l.plant_t += delta
			var d := l.lock_pos - g
			d.y = 0.0
			if l.step_t < 0.0 and (d.length() > lim and stepping < (2 if moving else 1) and not _partner_steps(i) or d.length() > lim * 1.7 + 0.03):
				l.step_t = 0.0
				l.step_from = l.lock_pos
				stepping += 1
				steps_made += 1
			if l.step_t >= 0.0:
				l.step_t += delta / num("step_sec", 0.17)
				var goal := g + lead
				var e := smoothstep(0.0, 1.0, l.step_t)
				l.lock_pos = l.step_from.lerp(goal, e)
				shown = l.lock_pos
				shown.y = _height(a, on_terrain, n, shown.x, shown.z) + l.rest_tip.y \
						+ sin(PI * clampf(l.step_t, 0.0, 1.0)) * withers * minf(0.09, 0.02 + d.length() / withers * 0.4)
				if l.step_t >= 1.0:
					l.step_t = -1.0
			else:
				shown = l.lock_pos
				shown.y = _height(a, on_terrain, n, shown.x, shown.z) + l.rest_tip.y + maxf(l.height, 0.0)
			l.off = Vector3(shown.x - g.x, 0.0, shown.z - g.z)
		else:
			if l.locked:
				l.locked = false
				l.stance = lerpf(l.stance, clampf(l.plant_t, 0.08, 0.7), 0.5)
				l.step_t = -1.0
			l.off = l.off.lerp(lead, 1.0 - exp(-delta * num("swing_rate", 13.0)))
			shown = g + l.off
			shown.y += _height(a, on_terrain, n, shown.x, shown.z) - gy
		if l.front and not trunk.is_empty():
			shown = _on_trunk(shown)
		l.shown = tip.lerp(shown, weight)
		var ank := s * pf.origin + (l.shown - tip)
		over_max = maxf(over_max, _ik(l, pu, pl, pf, poses[i][4], si * ank, planted))
	var need := clampf(over_max * 1.25, 0.0, withers * num("drop_max", 0.10))
	drop = lerpf(drop, drop + need, 1.0 - exp(-delta * 16.0)) if need > 0.001 else move_toward(drop, 0.0, delta * 0.12)
	drop = clampf(drop, 0.0, withers * num("drop_max", 0.10))


## Druga łapa tej samej pary (przód / tył) właśnie robi krok.
func _partner_steps(i: int) -> bool:
	return legs[i ^ 1].step_t >= 0.0


## Przednia łapa na korze: nie wchodzi w pień i przylega do niego z bliska.
func _on_trunk(p: Vector3) -> Vector3:
	var c: Vector3 = trunk["pos"]
	var r: float = trunk["radius"]
	var d := Vector2(p.x - c.x, p.z - c.z)
	var dist := d.length()
	if dist < 0.01 or dist > r + 0.16:
		return p
	var k := 1.0 if dist < r else 1.0 - smoothstep(0.07, 0.16, dist - r)
	var q := d / dist * lerpf(dist, r, k)
	return Vector3(c.x + q.x, p.y, c.z + q.y)


## Dwukostne IK w układzie szkieletu; stopa i palce zachowują orientację z klipu. Zwraca brakujący zasięg [m].
func _ik(l: Leg, pu: Transform3D, pl: Transform3D, pf: Transform3D, pp: Transform3D, target: Vector3, planted: bool) -> float:
	var h := pu.origin
	var k := pl.origin
	var w := pf.origin
	if target.distance_squared_to(w) < 0.0000005:
		return 0.0
	var la := h.distance_to(k)
	var lb := k.distance_to(w)
	var to := target - h
	var dist := to.length()
	var reach := (la + lb) * 0.997
	var over := maxf(dist - reach, 0.0)
	dist = clampf(dist, absf(la - lb) + 0.004, reach)
	var e := to.normalized()
	var e0 := (w - h).normalized()
	var bend := (k - h) - e0 * (k - h).dot(e0)
	if bend.length_squared() < 0.000001:
		bend = Vector3(0.0, 0.0, 1.0 if l.front else -1.0)
	bend = Quaternion(e0, e) * bend.normalized() if e0.dot(e) > -0.99 else bend.normalized()
	bend = (bend - e * bend.dot(e)).normalized()
	var ca := clampf((la * la + dist * dist - lb * lb) / (2.0 * la * dist), -1.0, 1.0)
	var k2 := h + (e * ca + bend * sqrt(1.0 - ca * ca)) * la
	var w2 := h + e * dist
	var qu := (_arc(k - h, k2 - h) * pu.basis.get_rotation_quaternion()).normalized()
	var ql := (_arc(w - k, w2 - k2) * pl.basis.get_rotation_quaternion()).normalized()
	_skel.set_bone_pose_rotation(l.up, (pp.basis.get_rotation_quaternion().inverse() * qu).normalized())
	_skel.set_bone_pose_rotation(l.lo, (qu.inverse() * ql).normalized())
	_skel.set_bone_pose_rotation(l.ft, (ql.inverse() * pf.basis.get_rotation_quaternion()).normalized())
	return over if planted else 0.0


static func _arc(from: Vector3, to: Vector3) -> Quaternion:
	var a := from.normalized()
	var b := to.normalized()
	if a.dot(b) < -0.9999:
		return Quaternion(a.cross(Vector3.UP if absf(a.y) < 0.9 else Vector3.RIGHT).normalized(), PI)
	return Quaternion(a, b)
