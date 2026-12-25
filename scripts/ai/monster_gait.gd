extends RefCounted

## Krok potwora z nogami (ghul, topielec): stopa w podporze stoi w miejscu na gruncie, a nogi dosięgają jej
## dwukostnym IK; faza kroku rośnie z przebytą drogą, nie z czasem, więc stopy się nie ślizgają.
##  - ruch: podpór i przeniesienie według fazy (długość kroku, udział podporu i uniesienie: data/monsters.json -> gait);
##  - postój: stopa przestawia się osobnym krokiem, gdy ciało odeszło od niej albo się obróciło (start, zatrzymanie,
##    obrót w miejscu, wypad w pozie ataku);
##  - wysokość ciała wynika ze stóp i ich zasięgu, także na zboczu.
## Punkt podporu to przodostopie: pięta odrywa się wcześniej, przodostopie zostaje. Używane przez preload (ArenaMonster).

const RAY_UP: float = 1.0
const RAY_DOWN: float = 1.6
const TELEPORT_M: float = 1.5
## Najwyższy stopień pod stopą względem ciała; wyżej to przeszkoda, nie grunt.
const STEP_MAX: float = 0.55


class Leg:
	extends RefCounted
	var side: StringName
	var thigh: Node3D
	var shin: Node3D
	var foot: Node3D
	## Spoczynkowy punkt podporu (układ potwora, y = 0).
	var home: Vector3
	var thigh_v: Vector3
	var shin_v: Vector3
	var thigh_inv: Basis
	var shin_inv: Basis
	var pole: Vector3
	var down: bool = true
	var pos: Vector3 = Vector3.ZERO
	var normal: Vector3 = Vector3.UP
	var yaw: float = 0.0
	var from: Vector3 = Vector3.ZERO
	var from_yaw: float = 0.0
	var from_pitch: float = 0.0
	var to: Vector3 = Vector3.ZERO
	var t: float = 0.0
	var t0: float = 0.0
	var dur: float = 0.3
	## Uniesienie przodostopia i pochylenie stopy (dodatnie: pięta w górze).
	var lift: float = 0.0
	var pitch: float = 0.0
	var since_step: float = 0.0
	## Wynik IK w świecie: kolano, kostka; kąt uda w przód (płachty przepaski).
	var knee: Vector3 = Vector3.ZERO
	var ankle: Vector3 = Vector3.ZERO
	var thigh_pitch: float = 0.0
	var hip_local: Vector3


var m: ArenaMonster = null
var legs: Array[Leg] = []
var ankle_h: float = 0.14
var ball: float = 0.2
## Faza cyklu 0..1: 0 = lewa stopa staje na ziemi, 0,5 = prawa.
var phase: float = 0.0
var speed: float = 0.0
## 0 = chód, 1 = bieg.
var run: float = 0.0
var moving: bool = false
## Płynny udział ruchu w pozie (0 postój, 1 krok).
var blend: float = 0.0
## Kierunek ruchu względem ciała: przód (+1) / tył (−1) i bok (+1 w prawo).
var fwd: float = 1.0
var strafe: float = 0.0
## Przyspieszenie wzdłuż patrzenia (−1..1): pochylenie przy starcie i zatrzymaniu.
var lean: float = 0.0
## 0 = nogi z pozy (skok, zanurzenie), 1 = stopy na gruncie.
var weight: float = 0.0
var body_y: float = 0.0
var steps_taken: int = 0
## Stopy na zewnątrz [rad] (przysiad).
var toe_out: float = 0.0

var _cfg: Dictionary = {}
var _last_pos: Vector3 = Vector3.INF
var _last_vel: Vector3 = Vector3.ZERO
var _last_yaw: float = 0.0
var _yaw_rate: float = 0.0
var _height: float = 0.0


func _init(monster: ArenaMonster, cfg: Dictionary) -> void:
	m = monster
	_cfg = cfg
	ball = float(cfg.get("ball", 0.2))
	for side: String in ["L", "R"]:
		var leg := Leg.new()
		leg.side = StringName(side)
		leg.thigh = m.parts[StringName("Leg" + side)]
		leg.shin = m.parts[StringName("Shin" + side)]
		leg.foot = m.parts[StringName("Foot" + side)]
		leg.hip_local = leg.thigh.position
		leg.thigh_v = leg.shin.position
		leg.shin_v = leg.foot.position
		var hinge := leg.thigh_v.cross(leg.shin_v)
		leg.thigh_inv = _frame(leg.thigh_v, hinge).transposed()
		leg.shin_inv = _frame(leg.shin_v, hinge).transposed()
		var line := (leg.thigh_v + leg.shin_v).normalized()
		leg.pole = (leg.thigh_v - line * leg.thigh_v.dot(line)).normalized()
		var hip := leg.hip_local + (m.parts[&"Pelvis"] as Node3D).position
		var a := hip + leg.thigh_v + leg.shin_v
		ankle_h = a.y
		leg.home = Vector3(a.x, 0.0, a.z - ball)
		legs.append(leg)


func _f(key: String, fallback: float) -> float:
	return float(_cfg.get(key, fallback))


static func _frame(axis: Vector3, hinge: Vector3) -> Basis:
	var x := axis.normalized()
	var y := (hinge - x * hinge.dot(x)).normalized()
	return Basis(x, y, x.cross(y))


## Czy ten potwór ma komplet nóg (inne sylwetki prowadzą nogi same).
static func supports(monster: ArenaMonster) -> bool:
	for n: StringName in [&"Pelvis", &"LegL", &"ShinL", &"FootL", &"LegR", &"ShinR", &"FootR"]:
		if not monster.parts.has(n):
			return false
	return true


func reset() -> void:
	_last_pos = Vector3.INF
	_last_vel = Vector3.ZERO
	weight = 0.0
	blend = 0.0
	lean = 0.0
	moving = false
	phase = 0.0


## Długość pełnego cyklu (dwa kroki) dla prędkości [m].
func stride_for(v: float) -> float:
	var vw := _f("walk_ref", 1.5)
	var vr := _f("run_ref", 3.3)
	var sw := _f("stride_walk", 1.2)
	if v <= vw:
		return sw * lerpf(0.5, 1.0, v / vw)
	if v <= vr:
		return lerpf(sw, _f("stride_run", 2.0), (v - vw) / (vr - vw))
	return _f("stride_run", 2.0) * pow(v / vr, 0.6)


func duty() -> float:
	return lerpf(_f("duty_walk", 0.62), _f("duty_run", 0.4), run)


func _body() -> Transform3D:
	return Transform3D(Basis(Vector3.UP, m.global_rotation.y), m.global_position)


## Punkt gruntu pod (x, z): promień po świecie bez potwora i gracza; bez trafienia poziom ciała.
func ground(at: Vector3) -> Dictionary:
	var y := m.global_position.y
	var none := {"y": y, "n": Vector3.UP}
	if not m.is_inside_tree():
		return none
	var skip: Array[RID] = [m.get_rid()]
	if m.target != null and is_instance_valid(m.target):
		skip.append(m.target.get_rid())
	var q := PhysicsRayQueryParameters3D.create(Vector3(at.x, y + RAY_UP, at.z), Vector3(at.x, y - RAY_DOWN, at.z), 1, skip)
	var hit := m.get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return none
	var n: Vector3 = hit["normal"]
	var hy: float = (hit["position"] as Vector3).y
	if n.y < 0.5 or hy > y + STEP_MAX:
		return none
	return {"y": hy, "n": n}


func _put(leg: Leg, at: Vector3, yaw: float) -> void:
	var g := ground(at)
	leg.pos = Vector3(at.x, g["y"], at.z)
	leg.normal = g["n"]
	leg.yaw = yaw
	leg.down = true
	leg.lift = 0.0
	leg.pitch = 0.0
	leg.t = 0.0
	leg.since_step = 0.0


func _lift_off(leg: Leg, t0: float, dur: float) -> void:
	leg.down = false
	leg.from = leg.pos
	leg.from_yaw = leg.yaw
	leg.from_pitch = leg.pitch
	leg.to = leg.pos
	leg.t = 0.0
	leg.t0 = t0
	leg.dur = dur
	steps_taken += 1


## Przeniesienie stopy: `t` 0..1, cel (świat) aktualny w każdej klatce.
func _swing(leg: Leg, t: float, target: Vector3, yaw: float, height: float, toe: float) -> void:
	leg.t = t
	var g := ground(target)
	leg.to = Vector3(target.x, g["y"], target.z)
	leg.normal = leg.normal.lerp(g["n"], clampf(t, 0.0, 1.0)).normalized()
	var e := t * t * (3.0 - 2.0 * t)
	leg.pos = leg.from.lerp(leg.to, e)
	leg.yaw = lerp_angle(leg.from_yaw, yaw, e)
	leg.lift = height * sin(PI * pow(t, 0.8))
	# palce w dół po oderwaniu, potem w górę przed postawieniem pięty
	leg.pitch = lerpf(leg.from_pitch, -toe, smoothstep(0.1, 0.85, t))


func _land(leg: Leg) -> void:
	leg.down = true
	leg.lift = 0.0
	leg.since_step = 0.0
	if leg.t < 0.9:
		var g := ground(leg.pos)
		leg.pos.y = g["y"]
	else:
		leg.pos = leg.to
	leg.t = 0.0


## `planted`: stopy trzymają się gruntu; `drop` [m]: o ile poza obniża ciało; `offsets`: przesunięcia stóp z pozy
## (układ potwora) [L, R]; `quick`: krótkie kroki dostawcze (atak, cios).
func update(delta: float, planted: bool, drop: float, offsets: Array[Vector3], quick: bool) -> void:
	var body := _body()
	var yaw := m.global_rotation.y
	if _last_pos == Vector3.INF or _last_pos.distance_to(m.global_position) > TELEPORT_M:
		for leg in legs:
			_put(leg, body * leg.home, yaw)
		_last_yaw = yaw
		_last_vel = Vector3(m.velocity.x, 0.0, m.velocity.z)
		_height = -drop
		body_y = m.global_position.y - drop
		weight = 1.0 if planted else 0.0
	elif planted and weight <= 0.0:
		# lądowanie albo wynurzenie: stopy stają tam, gdzie są w pozie
		for leg in legs:
			_put(leg, leg.foot.global_transform.origin + body.basis * Vector3(0.0, 0.0, -ball), yaw)
		body_y = m.global_position.y - drop
	_last_pos = m.global_position
	weight = move_toward(weight, 1.0 if planted else 0.0, delta * 8.0)
	if delta > 0.0:
		_yaw_rate = lerpf(_yaw_rate, angle_difference(_last_yaw, yaw) / delta, clampf(delta * 10.0, 0.0, 1.0))
	_last_yaw = yaw
	var vel := Vector3(m.velocity.x, 0.0, m.velocity.z)
	speed = vel.length()
	var ahead := -body.basis.z
	if delta > 0.0:
		var acc := (vel - _last_vel).dot(ahead) / delta
		lean = lerpf(lean, clampf(acc / 8.0, -1.0, 1.0), clampf(delta * 9.0, 0.0, 1.0))
	_last_vel = vel
	if speed > 0.05:
		var k := clampf(delta * 8.0, 0.0, 1.0)
		fwd = lerpf(fwd, vel.dot(ahead) / speed, k)
		strafe = lerpf(strafe, vel.dot(body.basis.x) / speed, k)
	var vw := _f("walk_ref", 1.5)
	run = lerpf(run, smoothstep(0.0, 1.0, (speed - vw * 1.15) / maxf(_f("run_ref", 3.3) - vw * 1.15, 0.1)), clampf(delta * 7.0, 0.0, 1.0))
	var was := moving
	moving = planted and speed > (0.12 if was else 0.2)
	blend = move_toward(blend, clampf(speed / vw, 0.35, 1.0) if moving else 0.0, delta * 4.5)
	if not planted:
		return
	if moving:
		if not was:
			_start(vel, body)
		_walk(delta, vel, body, yaw)
	else:
		_stand(delta, body, yaw, offsets, quick)


## Pierwszy krok robi noga, która została z tyłu; noga będąca w powietrzu kończy swój krok.
func _start(vel: Vector3, body: Transform3D) -> void:
	var d := duty()
	for i in 2:
		if not legs[i].down:
			phase = fposmod(d + (1.0 - d) * legs[i].t - 0.5 * i, 1.0)
			legs[i].t0 = 0.0
			return
	var dir := vel.normalized()
	var behind := [(legs[0].pos - body.origin).dot(dir), (legs[1].pos - body.origin).dot(dir)]
	var first := 0 if behind[0] <= behind[1] else 1
	phase = fposmod(d - 0.5 * first, 1.0)


func _walk(delta: float, vel: Vector3, body: Transform3D, yaw: float) -> void:
	var stride := stride_for(speed)
	var d := duty()
	phase = fposmod(phase + speed * delta / stride, 1.0)
	var cycle := stride / speed
	var facing := maxf(fwd, 0.2)
	for i in 2:
		var leg := legs[i]
		var ph := fposmod(phase + 0.5 * i, 1.0)
		leg.since_step += delta
		if ph < d:
			if not leg.down:
				_land(leg)
				leg.pitch = -_f("toe_up", 0.2) * facing
			var settle := clampf(ph / 0.09, 0.0, 1.0)
			var heel := smoothstep(d * 0.5, d, ph) * lerpf(_f("heel_walk", 0.5), _f("heel_run", 0.8), run) * facing
			leg.pitch = heel if settle >= 1.0 else lerpf(-_f("toe_up", 0.2) * facing, 0.0, settle)
		else:
			var t := (ph - d) / (1.0 - d)
			if leg.down:
				_lift_off(leg, t, 0.3)
			var left := (1.0 - ph) * cycle
			var yaw_then := yaw + clampf(_yaw_rate * left, -0.6, 0.6)
			var spot := body.origin + vel * left + Basis(Vector3.UP, yaw_then) * leg.home + vel * (d * cycle * 0.5)
			_swing(leg, clampf((t - leg.t0) / maxf(1.0 - leg.t0, 0.05), 0.0, 1.0), spot, yaw_then,
					lerpf(_f("lift_walk", 0.1), _f("lift_run", 0.2), run), _f("toe_up", 0.2) * facing)


func _stand(delta: float, body: Transform3D, yaw: float, offsets: Array[Vector3], quick: bool) -> void:
	# przy obrocie w miejscu krótsze kroki, stawiane tam, gdzie ciało będzie zwrócone po postawieniu stopy
	var turning := clampf(absf(_yaw_rate) / 2.2, 0.0, 1.0)
	var step_sec := _f("step_quick", 0.17) if quick else lerpf(_f("step_calm", 0.42), _f("step_quick", 0.17) * 1.35, turning)
	var limit := 0.09 if quick else 0.13
	var worst := -1
	var worst_err := 1.0
	var in_air := 0
	for i in 2:
		var leg := legs[i]
		var ahead := clampf(_yaw_rate * (1.0 - leg.t) * step_sec * 1.4, -0.7, 0.7) if turning > 0.15 else 0.0
		var goal := body.origin + Basis(Vector3.UP, yaw + ahead) * (leg.home + offsets[i])
		var want_yaw := yaw + ahead + (toe_out if i == 0 else -toe_out)
		leg.since_step += delta
		if not leg.down:
			in_air += 1
			var t := leg.t + delta / minf(leg.dur, step_sec)
			_swing(leg, minf(t, 1.0), goal, want_yaw, _f("lift_walk", 0.1) * clampf(0.45 + leg.from.distance_to(goal), 0.45, 1.1), 0.06)
			if t >= 1.0:
				_land(leg)
				leg.pitch = 0.0
			continue
		leg.pitch = move_toward(leg.pitch, 0.0, delta * 3.0)
		var off := Vector2(goal.x - leg.pos.x, goal.z - leg.pos.z).length()
		var err := maxf(off / limit, absf(angle_difference(leg.yaw, want_yaw)) / 0.38)
		if off > 0.55:
			err += 2.0  # rozkrok nie do utrzymania: krok od razu, także razem z drugą nogą
		if err > worst_err and (in_air == 0 or off > 0.55):
			worst_err = err
			worst = i
	if worst >= 0 and (in_air == 0 or worst_err > 3.0):
		_lift_off(legs[worst], 0.0, step_sec)


## Wysokość ciała [m] względem węzła potwora: grunt pod stopami, obniżenie z pozy i zasięg nóg.
func solve_height(delta: float, drop: float, hips: Array[Vector3]) -> float:
	var lo := INF
	var mean := 0.0
	for leg in legs:
		var y := leg.pos.y if leg.down else lerpf(leg.from.y, leg.to.y, leg.t)
		lo = minf(lo, y)
		mean += y * 0.5
	var support := clampf(lerpf(mean, lo, 0.6), m.global_position.y - 0.6, m.global_position.y + 0.6)
	var want := support - drop
	body_y = lerpf(body_y, want, clampf(1.0 - exp(-13.0 * delta), 0.0, 1.0)) if delta > 0.0 else want
	body_y = clampf(body_y, want - 0.35, want + 0.35)
	var out := body_y
	for i in 2:
		var leg := legs[i]
		if not leg.down:
			continue
		var a := _ankle_goal(leg)
		var leg_reach := (leg.thigh_v.length() + leg.shin_v.length()) * 0.985
		var flat := Vector2(hips[i].x - a.x, hips[i].z - a.z).length()
		var top := a.y + sqrt(maxf(leg_reach * leg_reach - flat * flat, 0.04))
		# hips: biodra przy ciele na wysokości 0
		out = minf(out, top - hips[i].y)
	out = maxf(out, want - 0.4)
	_height = out - m.global_position.y
	return _height


func _foot_basis(leg: Leg) -> Basis:
	var tilt := Basis.IDENTITY
	var n := Vector3.UP.lerp(leg.normal, 0.85).normalized()
	if n.y < 0.9999:
		tilt = Basis(Quaternion(Vector3.UP, n))
	return tilt * Basis(Vector3.UP, leg.yaw) * Basis(Vector3.RIGHT, -leg.pitch)


func _ankle_goal(leg: Leg) -> Vector3:
	# pięta w dole przy uniesionych palcach i palce w dole przy uniesionej pięcie nie wchodzą w grunt
	var clear := maxf(-leg.pitch, 0.0) * (ball + 0.06) + maxf(leg.pitch, 0.0) * 0.045
	return leg.pos + Vector3.UP * (leg.lift + clear) + _foot_basis(leg) * Vector3(0.0, ankle_h, ball)


## Nogi do stóp na gruncie; `weight` < 1 miesza z nogami z pozy.
func apply_legs() -> void:
	if weight <= 0.0:
		for leg in legs:
			leg.thigh_pitch = (m._cur_pose.get(StringName("Leg" + leg.side), Vector3.ZERO) as Vector3).x
		return
	var pelvis := (m.parts[&"Pelvis"] as Node3D).global_transform
	var k := pelvis.basis.get_scale().x
	var up := pelvis.basis.orthonormalized()
	var vis := m.visual.global_basis.orthonormalized()
	for leg in legs:
		var hip := pelvis * leg.hip_local
		var goal := _ankle_goal(leg)
		var foot_b := _foot_basis(leg)
		if weight < 1.0:
			var fk := leg.foot.global_transform
			goal = fk.origin.lerp(goal, weight)
			foot_b = Basis(fk.basis.orthonormalized().get_rotation_quaternion().slerp(foot_b.get_rotation_quaternion(), weight))
		var dir := (vis * leg.pole + Basis(Vector3.UP, leg.yaw) * leg.pole).normalized()
		var sol := two_bone(hip, goal, leg.thigh_v.length() * k, leg.shin_v.length() * k, dir)
		var t := sol[0] - hip
		var s := sol[1] - sol[0]
		var hinge := t.cross(s)
		var thigh_b := _frame(t, hinge) * leg.thigh_inv
		var shin_b := _frame(s, hinge) * leg.shin_inv
		leg.thigh.basis = up.transposed() * thigh_b
		leg.shin.basis = thigh_b.transposed() * shin_b
		leg.foot.basis = shin_b.transposed() * foot_b
		leg.knee = sol[0]
		leg.ankle = sol[1]
		var tl := up.transposed() * t
		leg.thigh_pitch = angle_difference(atan2(-leg.thigh_v.z, -leg.thigh_v.y), atan2(-tl.z, maxf(-tl.y, 0.02)))


## [staw środkowy, koniec] łańcucha dwóch kości; `pole`: strona zgięcia.
static func two_bone(from: Vector3, goal: Vector3, l1: float, l2: float, pole: Vector3) -> Array[Vector3]:
	var d := goal - from
	var length := clampf(d.length(), absf(l1 - l2) + 0.03, (l1 + l2) * 0.997)
	var dir := d.normalized() if d.length_squared() > 1e-6 else Vector3.DOWN
	var x := (l1 * l1 - l2 * l2 + length * length) / (2.0 * length)
	var y := sqrt(maxf(l1 * l1 - x * x, 0.0))
	var side := pole - dir * pole.dot(dir)
	side = side.normalized() if side.length_squared() > 1e-6 else dir.cross(Vector3.RIGHT).normalized()
	return [from + dir * x + side * y, from + dir * length]


## Ręka do celu w świecie (szpony w `goal`), łokieć w stronę `pole`; `w` miesza z pozą.
func reach(side: String, goal: Vector3, pole: Vector3, w: float) -> void:
	var arm := m.parts.get(StringName("Arm" + side)) as Node3D
	var fore := m.parts.get(StringName("Fore" + side)) as Node3D
	var claw := m.markers.get(StringName("Marker_Claw_" + side)) as Node3D
	if arm == null or fore == null or claw == null or w <= 0.0:
		return
	var k := arm.global_basis.get_scale().x
	var v1 := fore.position
	var v2 := claw.position
	var from := arm.global_position
	var sol := two_bone(from, goal, v1.length() * k, v2.length() * k, pole)
	aim(arm, v1, sol[0] - from, w)
	aim(fore, v2, sol[1] - fore.global_position, w)


## Najkrótszy obrót kości tak, żeby `rest_dir` (jej oś w spoczynku) wskazywała `dir` w świecie.
func aim(bone: Node3D, rest_dir: Vector3, dir: Vector3, w: float) -> void:
	if dir.length_squared() < 1e-6:
		return
	var up := (bone.get_parent() as Node3D).global_basis.orthonormalized()
	var local := up.transposed() * dir.normalized()
	var q := Quaternion(rest_dir.normalized(), local)
	bone.quaternion = bone.quaternion.slerp(q, clampf(w, 0.0, 1.0))


func leg_of(side: String) -> Leg:
	return legs[0] if side == "L" else legs[1]


## Punkt podporu stopy z kości (diagnostyka, testy): przodostopie na podeszwie.
func contact_point(leg: Leg) -> Vector3:
	return leg.foot.global_transform * Vector3(0.0, -ankle_h, -ball)
