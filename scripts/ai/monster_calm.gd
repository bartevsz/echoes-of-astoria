extends RefCounted

## Spokojne zajęcia topielca na posterunku (MonsterPost, dane: data/monsters.json -> <gatunek>.calm):
##  - squat   przykuc na pełnych stopach, przedramiona na kolanach, lekkie kołysanie i rozglądanie się;
##  - drink   przy brzegu: nabieranie wody dłonią albo chłeptanie na czworakach;
##  - splash  wejście do wody po pas: uderzanie w taflę, zagarnianie rękami, nurkowanie z głową.
## Wybór i czasy są losowe (własny generator potwora), a członkowie stada wybierają różne zajęcia i miejsca.
## Zauważenie gracza albo trafienie przerywa od razu: potwór prostuje się w interrupt_sec i dopiero rusza.
## Używane przez preload (ArenaMonster, MonsterPost). TODO(blocker: B254): czasy i wagi.

const Fx := preload("res://scripts/ai/monster_water_fx.gd")

enum Phase { NONE, GO, DO, RISE, BACK }

const KINDS: Array[StringName] = [&"squat", &"drink", &"splash"]

var current: StringName = &""
var phase: Phase = Phase.NONE
## Udział pozy zajęcia 0..1.
var w: float = 0.0
var variant: int = 0
var time_in: float = 0.0
## Liczniki zakończonych i przerwanych zajęć (diagnostyka, testy).
var started: Dictionary = {}
var interrupted: int = 0
var fx: Fx = null

var _cfg: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var _wait: float = 5.0
var _len: float = 8.0
var _spot: Vector3 = Vector3.ZERO
var _face: Vector3 = Vector3.FORWARD
var _stuck: float = 0.0
var _go_t: float = 0.0
var _rise_sec: float = 0.6
var _seed_t: float = 0.0
var _has_water: bool = false
var _world_checked: bool = false
var _spots: Dictionary = {}
var _hit_side: int = 0
var _beat: float = 0.0
var _beat_len: float = 1.0
var _mode: StringName = &"slap"
var _mode_t: float = 0.0
var _wake_t: float = 0.0
var _steps_seen: int = 0
var _was_wet: bool = false
var _dunked: bool = false


func setup(cfg: Dictionary, seed_value: int) -> void:
	_cfg = cfg
	_rng.seed = seed_value * 104729 + 7
	_wait = _pair("first_delay", 3.0, 10.0)
	_seed_t = _rng.randf() * 20.0
	stop()
	_world_checked = false
	_spots.clear()


func _pair(key: String, lo: float, hi: float) -> float:
	var v: Array = _cfg.get(key, [lo, hi])
	return _rng.randf_range(float(v[0]), float(v[1]))


func enabled() -> bool:
	return not _cfg.is_empty()


func is_busy() -> bool:
	return phase != Phase.NONE


## Potwór jeszcze się prostuje: nie rusza i nie atakuje.
func holds() -> bool:
	return w > 0.3


func stop() -> void:
	current = &""
	phase = Phase.NONE
	w = 0.0
	time_in = 0.0


## Zauważenie gracza, cios, powrót z walki: koniec zajęcia z szybkim wyprostowaniem.
func interrupt() -> void:
	if phase == Phase.NONE or (phase == Phase.RISE and _rise_sec <= _interrupt_sec()):
		return
	interrupted += 1
	_rise_sec = _interrupt_sec()
	phase = Phase.RISE


func _interrupt_sec() -> float:
	return float(_cfg.get("interrupt_sec", 0.35))


## Wymusza zajęcie (testy, podgląd). false = brak miejsca (woda za daleko albo jej nie ma).
func force(m: ArenaMonster, key: StringName, which: int = -1) -> bool:
	if not _pick_spot(m, key):
		return false
	_enter(m, key)
	if which >= 0:
		variant = which
	return true


func _enter(m: ArenaMonster, key: StringName) -> void:
	current = key
	phase = Phase.GO
	variant = _rng.randi() % 2
	time_in = 0.0
	_go_t = 0.0
	_stuck = 0.0
	_beat = 0.0
	_mode = &"slap"
	_mode_t = 0.0
	_len = _span(key)
	started[key] = int(started.get(key, 0)) + 1
	if m.post != null:
		m.post.log_counts[StringName("calm_" + key)] = int(m.post.log_counts.get(StringName("calm_" + key), 0)) + 1


func _span(key: StringName) -> float:
	var c: Dictionary = _cfg.get(String(key), {})
	var d: Array = c.get("duration", [7.0, 12.0])
	return _rng.randf_range(float(d[0]), float(d[1]))


# --- sterowanie (MonsterPost) -----------------------------------------------------------------------

## Klatka spokoju na posterunku. true = zajęcie prowadzi potwora (posterunek nie rusza nim sam).
func tick(m: ArenaMonster, delta: float) -> bool:
	if not enabled():
		return false
	match phase:
		Phase.NONE:
			_wait -= delta
			if _wait <= 0.0:
				_wait = _pair("every", 5.0, 14.0)
				_choose(m)
			return phase != Phase.NONE
		Phase.GO:
			if _travel(m, _spot, delta):
				phase = Phase.DO
				time_in = 0.0
			elif _stuck > 1.2 or _go_t > 16.0:
				_spots.erase(current)
				_rise_sec = 0.3
				phase = Phase.BACK
				_go_t = 0.0
		Phase.DO:
			time_in += delta
			m.turn_calm(_face, delta)
			if current == &"splash":
				_splash_turn(delta)
			if time_in >= _len:
				_rise_sec = float(_cfg.get("rise_sec", 0.8))
				phase = Phase.RISE
		Phase.RISE:
			if w <= 0.02:
				phase = Phase.BACK
				_go_t = 0.0
				_stuck = 0.0
		Phase.BACK:
			if _travel(m, m.post.home, delta) or _stuck > 1.5 or _go_t > 16.0:
				stop()
				_wait = _pair("every", 5.0, 14.0)
	return true


## Prosto do celu (wejście do wody nie leży na siatce nawigacji). true = na miejscu.
func _travel(m: ArenaMonster, goal: Vector3, delta: float) -> bool:
	_go_t += delta
	var to := goal - m.global_position
	to.y = 0.0
	if to.length() < 0.25:
		return true
	var dir := to.normalized()
	m.turn_calm(dir, delta)
	# najpierw obrót w miejscu, potem krok
	var facing := (-m.global_basis.z).dot(dir)
	var pace := clampf(inverse_lerp(0.2, 0.85, facing), 0.0, 1.0) * clampf(to.length() / 0.7, 0.4, 1.0)
	m.set_walk(dir, float(m.kind_cfg.get("walk_speed", 1.5)) * pace)
	var moved := Vector2(m.velocity.x, m.velocity.z).length()
	_stuck = _stuck + delta if facing > 0.85 and moved < 0.15 else 0.0
	return false


func _choose(m: ArenaMonster) -> void:
	var taken: Array[StringName] = []
	for o in _mates(m):
		if o.calm != null and o.calm.is_busy():
			taken.append(o.calm.current)
	var pool: Array[StringName] = []
	var weights: Array[float] = []
	var total := 0.0
	for key in KINDS:
		var c: Dictionary = _cfg.get(String(key), {})
		var weight := float(c.get("weight", 0.0))
		if weight <= 0.0 or key in taken or not _pick_spot(m, key):
			continue
		if key == current:
			weight *= 0.4
		pool.append(key)
		weights.append(weight)
		total += weight
	if pool.is_empty():
		return
	var roll := _rng.randf() * total
	for i in pool.size():
		roll -= weights[i]
		if roll <= 0.0 or i == pool.size() - 1:
			_pick_spot(m, pool[i])
			_enter(m, pool[i])
			return


func _mates(m: ArenaMonster) -> Array[ArenaMonster]:
	var out: Array[ArenaMonster] = []
	if m.director == null:
		return out
	for n in m.director.pack_mates(m):
		if n is ArenaMonster:
			out.append(n)
	return out


# --- miejsca ----------------------------------------------------------------------------------------

func _find_world(m: ArenaMonster) -> void:
	if _world_checked:
		return
	_world_checked = true
	_has_water = m.director != null and Fx.load_level(m.director.get_parent())


func _ground(m: ArenaMonster, x: float, z: float) -> float:
	return m.director.ground_height(x, z)


func depth(m: ArenaMonster, x: float, z: float) -> float:
	return maxf(Fx.level_at(x, z) - _ground(m, x, z), 0.0)


## Miejsce zajęcia; punkty brzegu i wody szukane raz na potwora, potem losowane z listy.
func _pick_spot(m: ArenaMonster, key: StringName) -> bool:
	_find_world(m)
	if key == &"squat" and (not _has_water or m.post == null):
		_spot = m.global_position
		_face = -m.global_basis.z
		return true
	if not _has_water or m.post == null:
		return false
	if not _spots.has(key):
		_spots[key] = _scan(m, key)
	var list: Array = _spots[key]
	if list.is_empty():
		return false
	var others := _mates(m)
	for _try in 10:
		var s: Array = list[_rng.randi() % list.size()]
		var at: Vector3 = s[0]
		var free := _clear(m, at)
		for o in others:
			if o.global_position.distance_to(at) < 2.2 or (o.calm != null and o.calm.is_busy() and o.calm._spot.distance_to(at) < 2.2):
				free = false
		if free:
			_spot = at
			_face = s[1]
			return true
	return false


## Miejsce i droga bez głazów i pni (kolizje świata powyżej kolan potwora).
func _clear(m: ArenaMonster, at: Vector3) -> bool:
	var space := m.get_world_3d().direct_space_state
	var ball := SphereShape3D.new()
	ball.radius = 0.6
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = ball
	q.collision_mask = 1
	q.transform.origin = at + Vector3(0.0, 1.05, 0.0)
	if not space.intersect_shape(q, 1).is_empty():
		return false
	var ray := PhysicsRayQueryParameters3D.create(m.global_position + Vector3(0.0, 0.7, 0.0), at + Vector3(0.0, 0.7, 0.0), 1, [m.get_rid()])
	return space.intersect_ray(ray).is_empty()


func _scan(m: ArenaMonster, key: StringName) -> Array:
	var out: Array = []
	var home := m.post.home
	var c: Dictionary = _cfg.get(String(key), {})
	var span: Array = c.get("depth", [0.75, 0.95])
	var hold := m.post.radius if m.post.radius > 0.0 else 10.0
	for ring in range(1, 13):
		for a in 24:
			var dir := Vector3(cos(TAU * a / 24.0), 0.0, sin(TAU * a / 24.0))
			var p := home + dir * (0.75 * ring)
			if Vector2(p.x - m.post.center.x, p.z - m.post.center.z).length() > hold - 0.6:
				continue
			var d := depth(m, p.x, p.z)
			if key == &"splash":
				if d < float(span[0]) or d > float(span[1]) or not _way_ok(m, home, p, float(span[1]) + 0.12):
					continue
				p.y = _ground(m, p.x, p.z)
				out.append([p, dir])
			elif key == &"squat":
				# suchy, w miarę płaski kawałek brzegu; twarzą mniej więcej do wody
				if d > 0.0 or Fx.level_at(p.x, p.z) > _ground(m, p.x, p.z) - 0.03 or ring > 9 or not _way_ok(m, home, p, 0.6):
					continue
				var slope := 0.0
				for q: Vector3 in [Vector3(0.6, 0, 0), Vector3(-0.6, 0, 0), Vector3(0, 0, 0.6), Vector3(0, 0, -0.6)]:
					slope = maxf(slope, absf(_ground(m, p.x + q.x, p.z + q.z) - _ground(m, p.x, p.z)))
				if slope < 0.2:
					p.y = _ground(m, p.x, p.z)
					out.append([p, -dir if depth(m, home.x, home.z) > 0.0 else Vector3(-sin(m.post.home_yaw), 0.0, -cos(m.post.home_yaw))])
			else:
				if d > 0.1 or not _way_ok(m, home, p, 0.5):
					continue
				var best := Vector3.ZERO
				var best_d := 0.06
				for b in 12:
					var look := Vector3(cos(TAU * b / 12.0), 0.0, sin(TAU * b / 12.0))
					var q := p + look * 0.95
					var dq := depth(m, q.x, q.z)
					if dq > best_d and dq < 0.75:
						best_d = dq
						best = look
				if best != Vector3.ZERO:
					p.y = _ground(m, p.x, p.z)
					out.append([p, best])
		if out.size() >= 14:
			break
	return out


## Prosta droga bez progów i bez głębszej wody niż `deepest`.
func _way_ok(m: ArenaMonster, from: Vector3, to: Vector3, deepest: float) -> bool:
	var n := maxi(1, int(from.distance_to(to) / 0.4))
	var last := _ground(m, from.x, from.z)
	for i in range(1, n + 1):
		var p := from.lerp(to, float(i) / n)
		var h := _ground(m, p.x, p.z)
		if absf(h - last) > 0.48 or maxf(Fx.level_at(p.x, p.z) - h, 0.0) > deepest:
			return false
		last = h
	return true


# --- poza -------------------------------------------------------------------------------------------

## Udział pozy; wołane w każdej klatce animacji.
func advance(delta: float) -> void:
	_seed_t += delta
	var goal := 1.0 if phase == Phase.DO else 0.0
	w = move_toward(w, goal, delta / (1.1 if goal > 0.5 else maxf(_rise_sec, 0.05)))


func eased() -> float:
	return smoothstep(0.0, 1.0, w)


## Poza zajęcia {część: obrót, &"shift", &"stepL"/&"stepR"}; mieszana z postojem wagą eased().
func pose() -> Dictionary:
	var t := _seed_t
	match current:
		&"squat":
			var look := sin(t * 0.55) * 0.6 + sin(t * 0.23 + 1.0) * 0.4
			look = signf(look) * smoothstep(0.12, 0.6, absf(look))
			var rock := sin(t * 1.25)
			return {
				&"shift": Vector3(0.018 * sin(t * 0.8), -0.58 + 0.012 * sin(t * 1.9), 0.2 + 0.022 * rock),
				&"Pelvis": Vector3(0.1, 0.0, 0.02 * sin(t * 0.8)),
				&"Torso": Vector3(-0.32 + 0.035 * rock + 0.02 * sin(t * 1.9), 0.12 * look, 0.0),
				&"Head": Vector3(0.22 + 0.05 * sin(t * 0.7), 0.55 * look, 0.07 * look),
				&"Jaw": Vector3(-0.12 * maxf(0.0, sin(t * 1.9)), 0.0, 0.0),
				&"stepL": Vector3(-0.03, 0.0, 0.0), &"stepR": Vector3(0.03, 0.0, 0.0),
			}
		&"drink":
			if variant == 0:
				var c := _scoop()
				var sip := c[1]
				return {
					&"shift": Vector3(-0.03, -0.4, 0.1), &"Pelvis": Vector3(-0.15, 0.0, 0.0),
					&"Torso": Vector3(-0.62 + 0.26 * sip, -0.16 * (1.0 - sip), 0.0),
					&"Head": Vector3(0.12 + 0.42 * sip, 0.0, 0.05 * sip),
					&"Jaw": Vector3(-0.55 * sip - 0.18 * sip * sin(t * 16.0), 0.0, 0.0),
					&"stepL": Vector3(0.0, 0.0, -0.12), &"stepR": Vector3(0.0, 0.0, 0.16),
				}
			var lap := sin(t * 11.0)
			var pause := smoothstep(0.75, 0.95, sin(t * 0.9))  # co jakiś czas podnosi łeb i nasłuchuje
			return {
				&"shift": Vector3(0.0, -0.42 + 0.05 * pause, 0.12), &"Pelvis": Vector3(-0.35, 0.0, 0.0),
				&"Torso": Vector3(-0.92 + 0.3 * pause, 0.0, 0.0),
				&"Head": Vector3(0.02 + 0.035 * lap * (1.0 - pause) + 0.5 * pause, 0.35 * pause * sin(t * 1.7), 0.0),
				&"Jaw": Vector3((-0.35 + 0.3 * lap) * (1.0 - pause), 0.0, 0.0),
				&"stepR": Vector3(0.0, 0.0, 0.14), &"stepL": Vector3(0.0, 0.0, 0.02),
			}
		&"splash":
			var k := _beat / maxf(_beat_len, 0.01)
			var side := -1.0 if _hit_side == 0 else 1.0
			if _mode == &"slap":
				var raise := smoothstep(0.0, 0.5, k) * (1.0 - smoothstep(0.55, 0.72, k))
				return {
					&"shift": Vector3(0.03 * side, -0.05 - 0.05 * smoothstep(0.55, 0.72, k), 0.0),
					&"Torso": Vector3(0.12 * raise - 0.2 * (1.0 - raise), 0.32 * side * raise - 0.12 * side * (1.0 - raise), -0.06 * side * raise),
					&"Head": Vector3(0.16 * raise, -0.18 * side, 0.0), &"Jaw": Vector3(-0.5 * raise, 0.0, 0.0),
				}
			if _mode == &"sweep":
				var s := sin(_mode_t * 2.4)
				return {
					&"shift": Vector3(0.05 * s, -0.08, 0.0), &"Pelvis": Vector3(0.0, 0.16 * s, 0.0),
					&"Torso": Vector3(-0.14, 0.5 * s, 0.05 * s), &"Head": Vector3(0.08, 0.12 * s, 0.1 * s),
					&"Jaw": Vector3(-0.2, 0.0, 0.0),
				}
			# nurkowanie z głową i otrząśnięcie
			var down := smoothstep(0.0, 0.22, k) * (1.0 - smoothstep(0.42, 0.58, k))
			var shake := sin(_beat * 23.0) * smoothstep(0.6, 0.68, k) * (1.0 - smoothstep(0.85, 1.0, k))
			return {
				&"shift": Vector3(0.0, -0.55 * down - 0.05, 0.05 * down), &"Torso": Vector3(-0.55 * down + 0.14 * absf(shake), 0.1 * shake, 0.0),
				&"Head": Vector3(-0.12 * down + 0.1, 0.42 * shake, 0.2 * shake), &"Jaw": Vector3(-0.5 * smoothstep(0.5, 0.62, k), 0.0, 0.0),
				&"ArmL": Vector3(0.35 * down, 0.0, -0.4), &"ArmR": Vector3(0.35 * down, 0.0, 0.4),
				&"ForeL": Vector3(0.35, 0.0, 0.0), &"ForeR": Vector3(0.35, 0.0, 0.0),
			}
	return {}


## Nabieranie wody: [wysunięcie dłoni do tafli, picie] w cyklu 2,8 s.
func _scoop() -> Array[float]:
	var u := fposmod(time_in, 2.8) / 2.8
	var out := smoothstep(0.0, 0.2, u) * (1.0 - smoothstep(0.36, 0.56, u))
	var sip := smoothstep(0.44, 0.58, u) * (1.0 - smoothstep(0.84, 1.0, u))
	return [out, sip]


func _splash_turn(delta: float) -> void:
	_mode_t -= delta
	if _mode_t <= 0.0:
		_mode_t = _rng.randf_range(2.6, 4.8)
		var modes: Array[StringName] = [&"slap", &"sweep", &"dunk", &"slap"]
		_mode = modes[_rng.randi() % modes.size()]
		_face = _face.rotated(Vector3.UP, _rng.randf_range(-1.1, 1.1))
		_beat = 0.0
		_beat_len = 1.7 if _mode == &"dunk" else 0.85
		_dunked = false
		if _mode == &"dunk":
			_mode_t = _beat_len


# --- ręce i woda (po ustawieniu nóg) ----------------------------------------------------------------

func after_legs(m: ArenaMonster, delta: float) -> void:
	_wade(m, delta)
	var e := eased()
	if e <= 0.0 or m.gait == null:
		return
	var body := Transform3D(Basis(Vector3.UP, m.global_rotation.y), m.global_position)
	match current:
		&"squat":
			for side: String in ["L", "R"]:
				_rest_on_knee(m, side, e, 0.35 if side == "L" else 0.18)
		&"drink":
			var level := Fx.level_at(_spot.x + _face.x * 0.95, _spot.z + _face.z * 0.95)
			if level == -INF:
				level = m.global_position.y
			if variant == 0:
				_rest_on_knee(m, "L", e, 0.2)
				var c := _scoop()
				var dip := body * Vector3(0.16, 0.0, -0.98)
				dip.y = level - 0.03
				var mouth := m.marker_position(&"Marker_Mouth", body * Vector3(0.0, 0.9, -0.5)) + body.basis * Vector3(0.0, -0.05, -0.03)
				var idle := body * Vector3(0.24, 0.3, -0.72)
				var goal := idle.lerp(dip, c[0]).lerp(mouth, c[1])
				m.gait.reach("R", goal, body.basis * Vector3(0.9, -0.5, 0.35), e)
				if c[0] > 0.96 and _hit_side == 0:
					_hit_side = 1
					_ripple(m, dip, level, 0.55, 0.7)
				elif c[0] < 0.2:
					if _hit_side == 1 and c[1] > 0.5:
						_ripple(m, dip, level, 0.3, 0.4)
						_hit_side = 0
			else:
				for side: String in ["L", "R"]:
					var sx := -0.3 if side == "L" else 0.3
					var at := body * Vector3(sx, 0.0, -0.62)
					at.y = float(m.gait.ground(at)["y"]) + 0.05
					m.gait.reach(side, at, body.basis * Vector3(sx * 3.0, 0.1, 0.5), e)
				_beat += delta
				if _beat > 0.57 and e > 0.9 and smoothstep(0.75, 0.95, sin(_seed_t * 0.9)) < 0.5:
					_beat = 0.0
					_ripple(m, m.marker_position(&"Marker_Mouth", m.global_position), level, 0.38, 0.55)
		&"splash":
			_splash_arms(m, body, delta, e)


## Przedramię oparte o kolano: łokieć tuż za kolanem, dłoń zwisa przed nim.
func _rest_on_knee(m: ArenaMonster, side: String, e: float, hang: float) -> void:
	var arm := m.parts[StringName("Arm" + side)] as Node3D
	var fore := m.parts[StringName("Fore" + side)] as Node3D
	var claw := m.markers.get(StringName("Marker_Claw_" + side)) as Node3D
	var fwd := -m.global_basis.z
	var inward := m.global_basis.x * (1.0 if side == "L" else -1.0)
	var knee: Vector3 = m.gait.leg_of(side).knee + Vector3.UP * 0.1
	m.gait.aim(arm, fore.position, knee - fwd * 0.06 - arm.global_position, e)
	var dir := (knee + fwd * 0.12 - fore.global_position).normalized().lerp(Vector3.DOWN, hang) + inward * (0.32 + 0.04 * sin(_seed_t * 1.1))
	m.gait.aim(fore, claw.position if claw != null else Vector3.DOWN, dir, e)


func _splash_arms(m: ArenaMonster, body: Transform3D, delta: float, e: float) -> void:
	var level := Fx.level_at(m.global_position.x, m.global_position.z)
	if level == -INF:
		return
	_beat += delta
	if _mode == &"slap":
		if _beat >= _beat_len:
			_beat = 0.0
			_beat_len = _rng.randf_range(0.7, 1.15)
			_hit_side = 1 - _hit_side
			_dunked = false
		var k := _beat / _beat_len
		var raise := smoothstep(0.0, 0.45, k)
		var fall := smoothstep(0.52, 0.68, k)
		for i in 2:
			var side := "L" if i == 0 else "R"
			var sx := -1.0 if i == 0 else 1.0
			var rest := body * Vector3(0.52 * sx, 0.0, -0.42)
			rest.y = level + 0.02 + 0.03 * sin(_seed_t * 2.0 + i)
			var goal := rest
			if i == _hit_side:
				var up := body * Vector3(0.55 * sx, 0.0, -0.35)
				up.y = level + 1.05
				var hit := body * Vector3(0.34 * sx, 0.0, -0.72)
				hit.y = level - 0.04
				goal = rest.lerp(up, raise).lerp(hit, fall)
				if fall >= 1.0 and not _dunked and e > 0.6:
					_dunked = true
					_ripple(m, hit, level, 1.5, 1.0)
					_node(m).splash(Vector3(hit.x, level, hit.z), 0.85)
			m.gait.reach(side, goal, body.basis * Vector3(sx, 0.25, 0.4), e)
	elif _mode == &"sweep":
		var s := sin(_mode_t * 2.4)
		for i in 2:
			var sx := -1.0 if i == 0 else 1.0
			var goal := body * (Basis(Vector3.UP, 0.75 * s) * Vector3(0.45 * sx, 0.0, -0.62))
			goal.y = level - 0.02 + 0.05 * absf(s)
			m.gait.reach("L" if i == 0 else "R", goal, body.basis * Vector3(sx, 0.3, 0.4), e)
			_wake_t -= delta
			if _wake_t <= 0.0 and e > 0.6:
				_wake_t = 0.34
				_ripple(m, goal, level, 0.7, 0.6)
	elif _beat > _beat_len * 0.2 and not _dunked and e > 0.6:
		_dunked = true
		_node(m).splash(Vector3(m.global_position.x, level, m.global_position.z) + body.basis * Vector3(0.0, 0.0, -0.4), 1.0)
		_ripple(m, m.global_position + body.basis * Vector3(0.0, 0.0, -0.3), level, 2.0, 1.0)


## Brodzenie: kręgi przy każdym kroku i fala wokół ciała w głębszej wodzie.
func _wade(m: ArenaMonster, delta: float) -> void:
	if m.director == null or m.gait == null or not enabled():
		return
	_find_world(m)
	if not _has_water:
		return
	var level := Fx.level_at(m.global_position.x, m.global_position.z)
	var deep := level - m.global_position.y if level > -INF else 0.0
	if deep <= 0.04 or m.is_concealed():
		_was_wet = false
		_steps_seen = m.gait.steps_taken
		return
	_was_wet = true
	if deep < 0.45:
		if m.gait.steps_taken != _steps_seen:
			_steps_seen = m.gait.steps_taken
			for leg in m.gait.legs:
				if not leg.down:
					_ripple(m, leg.pos, level, 0.55, 0.75)
					if m.gait.speed > 1.0:
						_node(m).splash(Vector3(leg.pos.x, level, leg.pos.z), 0.3)
		return
	_steps_seen = m.gait.steps_taken
	_wake_t -= delta * (1.0 + m.gait.speed)
	if _wake_t <= 0.0:
		_wake_t = 0.75
		_ripple(m, m.global_position, level, 1.1 + 0.4 * m.gait.speed, 0.6)


func _node(m: ArenaMonster) -> Fx:
	if fx == null or not is_instance_valid(fx):
		fx = Fx.new()
		fx.name = "WaterFx"
		m.add_child(fx)
	return fx


func _ripple(m: ArenaMonster, at: Vector3, level: float, radius: float, strength: float) -> void:
	_node(m).ripple(Vector3(at.x, level, at.z), radius, strength)
