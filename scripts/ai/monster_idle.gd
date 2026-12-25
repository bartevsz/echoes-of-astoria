extends RefCounted

## Czuwanie potwora: oddech, przenoszenie ciężaru z nogi na nogę i losowe gesty gatunku, dodawane do pozy postoju.
## Każdy potwór ma własny generator i odstępy, więc stado nie rusza się równo. Używane przez preload (ArenaMonster).

const GESTURES := {
	&"topielec": [&"look", &"shake", &"scratch", &"retch", &"stretch"],
	&"ghul": [&"look", &"sniff_air", &"sniff_ground", &"scratch", &"shake"],
}
const LENGTH := {
	&"look": 4.6, &"shake": 1.5, &"scratch": 3.0, &"retch": 3.4, &"stretch": 3.6, &"sniff_air": 3.0, &"sniff_ground": 4.2,
}

var kind: StringName = &""
var gesture: StringName = &""
## Kolejne zagrane gesty (diagnostyka, testy).
var history: Array[StringName] = []
var _rng := RandomNumberGenerator.new()
var _t: float = 0.0
var _wait: float = 2.0
var _env: float = 0.0
var _clock: float = 0.0
var _rate: float = 1.0
var _side: float = 1.0
var _sway: float = 0.0
var _sway_goal: float = 0.0
var _sway_t: float = 0.0


func setup(kind_name: StringName, seed_value: int) -> void:
	kind = kind_name
	_rng.seed = seed_value * 7919 + 13
	_clock = _rng.randf() * 10.0
	_rate = _rng.randf_range(0.85, 1.15)
	_wait = _rng.randf_range(0.8, 3.5)
	gesture = &""
	_env = 0.0
	_sway = 0.0
	_sway_goal = 0.0
	_sway_t = 0.0
	history.clear()


## `quiet`: potwór stoi spokojnie (gesty dozwolone); poza spokojem trwający gest szybko zanika.
func tick(delta: float, quiet: bool) -> void:
	_clock += delta * _rate
	_sway_t -= delta
	if _sway_t <= 0.0:
		_sway_t = _rng.randf_range(2.2, 5.5)
		_sway_goal = _rng.randf_range(0.45, 1.0) * (-1.0 if _sway_goal > 0.0 else 1.0)
	_sway = lerpf(_sway, _sway_goal, clampf(delta * 1.6, 0.0, 1.0))
	if gesture == &"":
		if not quiet:
			_wait = maxf(_wait, 1.0)
			return
		_wait -= delta
		if _wait <= 0.0:
			_begin()
		return
	_t += delta
	var length := float(LENGTH.get(gesture, 3.0))
	var open := quiet and _t < length
	_env = move_toward(_env, 1.0 if open else 0.0, delta / (0.45 if quiet else 0.18))
	if not open and _env <= 0.0:
		gesture = &""
		_wait = _rng.randf_range(1.6, 5.0)


func _begin() -> void:
	var list: Array = GESTURES.get(kind, [])
	if list.is_empty():
		_wait = 5.0
		return
	var pick: StringName = list[_rng.randi() % list.size()]
	if not history.is_empty() and pick == history.back():
		pick = list[(list.find(pick) + 1) % list.size()]
	gesture = pick
	history.append(pick)
	_side = 1.0 if _rng.randf() < 0.5 else -1.0
	_t = 0.0


static func _add(out: Dictionary, part: StringName, v: Vector3) -> void:
	out[part] = (out.get(part, Vector3.ZERO) as Vector3) + v


## Dodatek do pozy postoju {część: obrót, &"shift": przesunięcie ciała}; `amount` maleje z ruchem.
func pose(amount: float) -> Dictionary:
	var out: Dictionary = {}
	if amount <= 0.01:
		return out
	var br := sin(_clock * 1.9)
	var br2 := sin(_clock * 1.9 - 0.6)
	var s := _sway
	_add(out, &"Torso", Vector3(br * 0.055, 0.06 * s, 0.075 * s))
	_add(out, &"Head", Vector3(-br2 * 0.05, 0.05 * sin(_clock * 0.43), -0.04 * s + 0.05 * sin(_clock * 0.61)))
	_add(out, &"Jaw", Vector3(-0.14 * maxf(0.0, br2), 0.0, 0.0))
	_add(out, &"ArmL", Vector3(br2 * 0.05 + 0.04 * sin(_clock * 0.7), 0.0, -0.05 - br * 0.035))
	_add(out, &"ArmR", Vector3(br2 * 0.05 - 0.04 * sin(_clock * 0.7), 0.0, 0.05 + br * 0.035))
	_add(out, &"ForeL", Vector3(0.06 + 0.05 * sin(_clock * 0.9), 0.0, 0.0))
	_add(out, &"ForeR", Vector3(0.06 + 0.05 * sin(_clock * 0.8 + 1.0), 0.0, 0.0))
	# ciężar na jednej nodze: miednica przesunięta i przechylona, tułów wraca do pionu
	_add(out, &"Pelvis", Vector3(0.0, -0.08 * s, -0.08 * s))
	out[&"shift"] = Vector3(0.085 * s, 0.006 * br - 0.015 * absf(s), 0.0)
	if gesture != &"" and _env > 0.0:
		_gesture(out, smoothstep(0.0, 1.0, _env))
	for k: StringName in out:
		out[k] = (out[k] as Vector3) * amount
	return out


func _gesture(out: Dictionary, e: float) -> void:
	var u := clampf(_t / float(LENGTH.get(gesture, 3.0)), 0.0, 1.0)
	match gesture:
		&"look":
			# spojrzenie w jedną stronę, zatrzymanie, w drugą; głowa wyprzedza tułów
			var y := _hold(u) * _side
			var lag := _hold(clampf(u - 0.05, 0.0, 1.0)) * _side
			_add(out, &"Head", Vector3(0.06, 0.62 * y, 0.08 * y) * e)
			_add(out, &"Torso", Vector3(0.0, 0.26 * lag, 0.0) * e)
			if kind == &"ghul":
				_add(out, &"Head", Vector3(0.0, 0.0, 0.16 * signf(sin(_t * 5.0)) * pow(absf(sin(_t * 5.0)), 8.0)) * e)
		&"shake":
			var k := sin(_t * 24.0) * sin(PI * u)
			_add(out, &"Head", Vector3(-0.15, 0.4 * k, 0.22 * sin(_t * 24.0 + 0.8) * sin(PI * u)) * e)
			_add(out, &"Torso", Vector3(-0.08, 0.1 * sin(_t * 24.0 - 0.7) * sin(PI * u), 0.0) * e)
			_add(out, &"ArmL", Vector3(0.0, 0.0, -0.12 - 0.06 * k) * e)
			_add(out, &"ArmR", Vector3(0.0, 0.0, 0.12 - 0.06 * k) * e)
			_add(out, &"Jaw", Vector3(-0.25, 0.0, 0.0) * e)
		&"scratch":
			var right := _side > 0.0
			var arm := &"ArmR" if right else &"ArmL"
			var fore := &"ForeR" if right else &"ForeL"
			var sg := 1.0 if right else -1.0
			var rub := sin(_t * 12.0) * smoothstep(0.15, 0.3, u) * (1.0 - smoothstep(0.75, 0.9, u))
			_add(out, arm, Vector3(0.4, 0.0, 0.1 * sg) * e)
			_add(out, fore, Vector3(0.9 + 0.1 * rub, 0.0, 0.0) * e)
			_add(out, &"Head", Vector3(-0.12, -0.28 * sg, 0.24 * sg) * e)
			_add(out, &"Torso", Vector3(-0.08, 0.14 * sg, 0.05 * sg) * e)
		&"retch":
			var heave := maxf(0.0, sin(u * TAU * 2.5)) * sin(PI * u)
			_add(out, &"Torso", Vector3(-0.32 - 0.24 * heave, 0.0, 0.0) * e)
			_add(out, &"Head", Vector3(-0.1 + 0.42 * heave, 0.0, 0.06 * _side) * e)
			_add(out, &"Jaw", Vector3(-0.35 - 0.7 * heave, 0.0, 0.0) * e)
			_add(out, &"ArmL", Vector3(0.38 + 0.12 * heave, 0.0, 0.05) * e)
			_add(out, &"ArmR", Vector3(0.38 + 0.12 * heave, 0.0, -0.05) * e)
			_add(out, &"ForeL", Vector3(0.35, 0.0, 0.0) * e)
			_add(out, &"ForeR", Vector3(0.35, 0.0, 0.0) * e)
			_add(out, &"shift", Vector3(0.0, -0.06 - 0.05 * heave, 0.04) * e)
		&"stretch":
			var k := sin(PI * u)
			_add(out, &"Torso", Vector3(0.24 * k, 0.08 * _side * sin(TAU * u), 0.0) * e)
			_add(out, &"Head", Vector3(0.22 * k, 0.0, 0.16 * _side * sin(TAU * u)) * e)
			_add(out, &"Jaw", Vector3(-0.6 * k, 0.0, 0.0) * e)
			_add(out, &"ArmL", Vector3(-0.45 * k, 0.0, -0.4 * k) * e)
			_add(out, &"ArmR", Vector3(-0.45 * k, 0.0, 0.4 * k) * e)
			_add(out, &"ForeL", Vector3(0.3 * k, 0.0, 0.0) * e)
			_add(out, &"ForeR", Vector3(0.3 * k, 0.0, 0.0) * e)
		&"sniff_air":
			var sniff := absf(sin(_t * 9.0)) * 0.05
			_add(out, &"Head", Vector3(0.34 + sniff, 0.35 * sin(TAU * u) * _side, 0.0) * e)
			_add(out, &"Torso", Vector3(0.18, 0.12 * sin(TAU * u) * _side, 0.0) * e)
			_add(out, &"Jaw", Vector3(0.12, 0.0, 0.0) * e)
			_add(out, &"shift", Vector3(0.0, 0.03, 0.0) * e)
		&"sniff_ground":
			var sweep := sin(TAU * u * 1.5) * _side
			_add(out, &"Torso", Vector3(-0.42, 0.24 * sweep, 0.0) * e)
			_add(out, &"Head", Vector3(-0.12 + 0.05 * absf(sin(_t * 9.0)), 0.3 * sweep, 0.0) * e)
			_add(out, &"ArmL", Vector3(0.62, 0.0, -0.12) * e)
			_add(out, &"ArmR", Vector3(0.62, 0.0, 0.12) * e)
			_add(out, &"ForeL", Vector3(0.3, 0.0, 0.0) * e)
			_add(out, &"ForeR", Vector3(0.3, 0.0, 0.0) * e)
			_add(out, &"shift", Vector3(0.0, -0.17, 0.05) * e)


## Dłoń w geście drapania sięga ciała (IK po ułożeniu tułowia): topielec żebra, ghul kark pod uchem.
func after_legs(m: ArenaMonster) -> void:
	if gesture != &"scratch" or _env <= 0.0 or m.gait == null:
		return
	var u := clampf(_t / float(LENGTH[&"scratch"]), 0.0, 1.0)
	var on := smoothstep(0.06, 0.26, u) * (1.0 - smoothstep(0.78, 0.96, u)) * _env
	var sg := 1.0 if _side > 0.0 else -1.0
	var rub := sin(_t * 12.0)
	var at: Vector3
	if kind == &"ghul":
		at = (m.parts[&"Head"] as Node3D).global_transform * Vector3(0.13 * sg, 0.05 + 0.03 * rub, -0.02)
	else:
		at = (m.parts[&"Torso"] as Node3D).global_transform * Vector3(-0.1 * sg, 0.2 + 0.05 * rub, -0.36)
	m.gait.reach("R" if sg > 0.0 else "L", at, m.global_basis * Vector3(sg, -0.35, 0.25), on)


## 0 → 1 (przytrzymanie) → −1 (przytrzymanie) → 0.
static func _hold(u: float) -> float:
	return smoothstep(0.02, 0.16, u) - 2.0 * smoothstep(0.44, 0.62, u) + smoothstep(0.86, 1.0, u)
