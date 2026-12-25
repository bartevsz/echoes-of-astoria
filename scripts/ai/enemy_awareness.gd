class_name EnemyAwareness
extends RefCounted

## Zachowanie przed walką (claude/enemies.md §10): IDLE → CZUJNOŚĆ (ALERT) → OSTRZEŻENIE (WARNING) → ATAK.
## - CZUJNOŚĆ: widzi gracza dalej niż warn_dist — stoi, obraca się za nim, nie atakuje;
## - OSTRZEŻENIE: gracz w strefie attack_dist..warn_dist — postawa bojowa, broń, okrzyk; po warn_sec atak;
##   wyjście ze strefy zeruje licznik, powrót jest zauważany od razu;
## - ATAK: gracz bliżej niż attack_dist, upłynął czas, obrażenia; dalej steruje mózg EnemyCombatant.
## Ostrzeżenie i atak obejmują całe stado (EnemyDirector.pack_mates).
## Włączane tylko dla wrogów z rekordów rozmieszczenia (EnemyDirector.spawn_record). Areny i sceny walki
## stawiają wrogów przez spawn_at, więc atakują od razu. Liczby: data/ai_enemies.json -> awareness.
## Gospodarz (e) to EnemyCombatant; potwory mają podklasę MonsterAwareness, która nadpisuje haki `_engaged` … `_log`.

enum State { IDLE, ALERT, WARNING, ATTACK }

const SAMPLE_RATE: int = 22050

static var _wavs: Dictionary = {}

var enabled: bool = false
var state: State = State.IDLE
## Czas gracza w strefie ostrzeżenia [s].
var band_time: float = 0.0
## Powód ostatniego wejścia w ATAK: close, timeout, damage, pack, external.
var attack_reason: StringName = &""
## Już raz ostrzegał: po powrocie gracza do strefy zauważa go od razu (bez czasu zauważania).
var warned: bool = false
var sees: bool = false
var in_band: bool = false
var _sense_t: float = 0.0
var _unseen: float = 0.0
var _audio: AudioStreamPlayer3D = null


static func cfg_f(key: String, fallback: float) -> float:
	return float((EnemyCombatant.config().get("awareness", {}) as Dictionary).get(key, fallback))


func reset() -> void:
	enabled = false
	state = State.IDLE
	band_time = 0.0
	attack_reason = &""
	warned = false
	sees = false
	in_band = false
	_sense_t = 0.0
	_unseen = 0.0


## Czujność albo ostrzeżenie: mózg nie rusza się z miejsca.
func is_watching() -> bool:
	return enabled and (state == State.ALERT or state == State.WARNING)


## Widziany gracz nie jest powodem do podchodzenia „sprawdzić” (INVESTIGATE).
func holds_ground(e: EnemyCombatant, p: PlayerController, d: float, in_fov: bool) -> bool:
	return enabled and state != State.ATTACK and in_fov and d <= EnemyCombatant.cfg_f("detect_radius", 38.0) and e.has_line_of_sight(p)


## Hak percepcji (EnemyCombatant._on_spotted). true = mózg ma zacząć walkę.
func on_spotted(e: Node3D, p: PlayerController) -> bool:
	if not enabled or state == State.ATTACK:
		return true
	_look(e, p)
	var d := e.global_position.distance_to(p.global_position)
	if sees and d < cfg_f("attack_dist", 5.0):
		_enter_attack(e, p, &"close")
		return true
	if state == State.IDLE:
		_enter_alert(e, p)
	if state == State.ALERT and sees and d <= cfg_f("warn_dist", 12.0):
		in_band = true
		_enter_warning(e, p, true)
	return false


## Obrażenia (także śmiertelne): atak całego stada.
func on_damaged(e: Node3D) -> void:
	if not enabled or state == State.ATTACK:
		return
	var p: PlayerController = e._find_player()
	if p != null and not p.is_dead:
		_enter_attack(e, p, &"damage")


## Krok maszyny stanów. true = w tej klatce wrogiem steruje czujność (mózg nic nie robi).
func tick(e: Node3D, delta: float) -> bool:
	if not enabled:
		return false
	var p: PlayerController = e._find_player()
	if _engaged(e) and state != State.ATTACK and p != null:
		_enter_attack(e, p, &"external")  # zastraszenie i inne drogi spoza percepcji
	if state == State.ATTACK:
		# Szukanie i sprawdzanie to nadal walka; powrót na posterunek ją kończy.
		if not _calm_again(e):
			return false
		state = State.IDLE
	if p == null or p.is_dead:
		if state != State.IDLE:
			_stand_down(e)
		return false
	if state == State.IDLE and (not warned or _returning(e)):
		return false
	var d: float = e.global_position.distance_to(p.global_position)
	_sense_t -= delta
	if _sense_t <= 0.0:
		_sense_t = EnemyCombatant.cfg_f("sense_interval", 0.2)
		_look(e, p)
	_unseen = 0.0 if sees else _unseen + delta
	var recent := _unseen <= cfg_f("sight_grace_sec", 0.6)
	var warn_d := cfg_f("warn_dist", 12.0)
	in_band = recent and d <= warn_d
	if state == State.IDLE:
		if not (sees and in_band):
			return false
		_enter_alert(e, p)
	if sees and d < cfg_f("attack_dist", 5.0):
		_attack(e, p, &"close")
		return true
	if state == State.ALERT:
		if in_band or _pack_in_band(e, p):
			_enter_warning(e, p, in_band)
		elif _unseen > cfg_f("forget_sec", 3.0):
			_stand_down(e)
			return false
	elif state == State.WARNING:
		if in_band or _pack_in_band(e, p):
			band_time += delta
			if band_time >= cfg_f("warn_sec", 10.0):
				_attack(e, p, &"timeout")
				return true
		else:
			band_time = 0.0
			state = State.ALERT
			_log(e, &"warning_end")
			_end_signal(e)
	_hold(e, p, delta)
	return true


func _look(e: Node3D, p: PlayerController) -> void:
	sees = e.global_position.distance_to(p.global_position) <= EnemyCombatant.cfg_f("detect_radius", 38.0) and e.has_line_of_sight(p)


func _mates(e: Node3D) -> Array[Node3D]:
	var none: Array[Node3D] = []
	return none if e.director == null else e.director.pack_mates(e)


func _pack_in_band(e: Node3D, p: PlayerController) -> bool:
	for m in _mates(e):
		var a: EnemyAwareness = m.alertness
		if a.is_watching() and a.in_band and m.global_position.distance_to(p.global_position) <= cfg_f("warn_dist", 12.0):
			return true
	return false


func _enter_alert(e: Node3D, p: PlayerController) -> void:
	state = State.ALERT
	band_time = 0.0
	_unseen = 0.0
	_on_alert(e, p)
	_log(e, &"alert")


## `caller` = sam widzi gracza w strefie (krzyczy i wciąga stado).
func _enter_warning(e: Node3D, p: PlayerController, caller: bool) -> void:
	state = State.WARNING
	band_time = 0.0
	warned = true
	_log(e, &"warning")
	_signal(e, caller)
	if not caller:
		return
	for m in _mates(e):
		var a: EnemyAwareness = m.alertness
		if not a.enabled or a.state == State.ATTACK or a.state == State.WARNING:
			continue
		m.set_physics_process(true)
		if a.state == State.IDLE:
			a._enter_alert(m, p)
		a._enter_warning(m, p, false)


func _enter_attack(e: Node3D, p: PlayerController, reason: StringName) -> void:
	if state == State.ATTACK:
		return
	state = State.ATTACK
	attack_reason = reason
	band_time = 0.0
	warned = true
	_log(e, StringName("attack_" + reason))
	for m in _mates(e):
		var a: EnemyAwareness = m.alertness
		if a.enabled and a.state != State.ATTACK:
			m.set_physics_process(true)
			a._attack(m, p, &"pack")


## Wejście w atak razem z wykryciem (gospodarz zaczyna walkę).
func _attack(e: Node3D, p: PlayerController, reason: StringName) -> void:
	_enter_attack(e, p, reason)
	if not _engaged(e):
		_engage(e, p)


## Gracz zniknął: powrót na posterunek albo trasę.
func _stand_down(e: Node3D) -> void:
	state = State.IDLE
	band_time = 0.0
	in_band = false
	_log(e, &"stand_down")
	_on_stand_down(e)


# --- haki gospodarza (EnemyCombatant; potwory: MonsterAwareness) ------------------------------------

func _engaged(e: Node3D) -> bool:
	return (e as EnemyCombatant).brain == EnemyCombatant.Brain.CHASE


## Po ataku gospodarz wrócił do spokoju (posterunek, trasa, powrót).
func _calm_again(e: Node3D) -> bool:
	var b := (e as EnemyCombatant).brain
	return b == EnemyCombatant.Brain.IDLE or b == EnemyCombatant.Brain.PATROL or b == EnemyCombatant.Brain.RETURN


func _returning(e: Node3D) -> bool:
	return (e as EnemyCombatant)._post_return


func _engage(e: Node3D, p: PlayerController) -> void:
	(e as EnemyCombatant)._on_spotted(p)


func _on_alert(host: Node3D, p: PlayerController) -> void:
	var e := host as EnemyCombatant
	e._wake_up()
	e._release_combat()
	e.ai.release_all()
	e.target = p
	e.last_known_pos = p.global_position
	e.phase = &""
	e._set_brain(EnemyCombatant.Brain.IDLE)


func _on_stand_down(host: Node3D) -> void:
	var e := host as EnemyCombatant
	e.target = null
	e.awareness = 0.0
	e._spotted_once = false
	if e.body_animator != null:
		e.body_animator.clear_chain()
		e.body_animator.clear_look_target()
	e._set_brain(EnemyCombatant.Brain.RETURN)
	e.phase = &""


## Stoi twarzą do gracza; w ostrzeżeniu w postawie bojowej.
func _hold(host: Node3D, p: PlayerController, delta: float) -> void:
	var e := host as EnemyCombatant
	e.ai.move = Vector2.ZERO
	e.ai.release(&"attack_heavy")
	e.ai.release(&"blok")
	if sees:
		e.last_known_pos = p.global_position
		e.stimulus_pos = p.global_position
		e._since_seen = 0.0
	e._face_point(e.last_known_pos, delta)
	e._look_at_point(e.last_known_pos + Vector3(0.0, 1.5, 0.0))
	if state == State.WARNING:
		e._style_idle = &"stance_aggressive"


func _end_signal(e: Node3D) -> void:
	var animator: CharacterAnimator = (e as EnemyCombatant).body_animator
	if animator != null:
		animator.clear_chain()


func _log(e: Node3D, key: StringName) -> void:
	(e as EnemyCombatant)._log(key)


# --- sygnał ostrzeżenia: broń, okrzyk, dźwięk -------------------------------------------------------

func _signal(host: Node3D, shout: bool) -> void:
	var e := host as EnemyCombatant
	if e.body_animator != null:
		var draw := &"draw" if e.body_animator.has_behaviour(&"draw", e.weapon_id) else &"combat_enter"
		var chain: Array = [{"key": String(draw), "priority": CharacterAnimator.P_TACTICAL, "weapon": e.weapon_id}]
		if shout:
			chain.append({"key": "taunt", "priority": CharacterAnimator.P_TACTICAL, "weapon": e.weapon_id})
		e.body_animator.play_chain(chain)
	if shout:
		e._log(&"warning_shout")
		if e.telegraph != null:
			e.telegraph.warn()
	_play(e, wav(&"draw"), 0.9 + 0.2 * float(posmod(e.attacker_id, 7)) / 6.0)


func _play(e: Node3D, stream: AudioStreamWAV, pitch: float) -> void:
	if not e.is_inside_tree():
		return
	if _audio == null or not is_instance_valid(_audio):
		_audio = AudioStreamPlayer3D.new()
		_audio.name = "WarningSFX"
		TelegraphAudio.ensure_buses()
		_audio.bus = TelegraphAudio.BUS
		_audio.max_distance = 45.0
		_audio.unit_size = 6.0
		_audio.position = Vector3(0.0, 1.6, 0.0)
		e.add_child(_audio)
	_audio.stream = stream
	_audio.pitch_scale = pitch
	_audio.play()


static func wav(kind: StringName) -> AudioStreamWAV:
	if _wavs.is_empty():
		_wavs[&"draw"] = CombatFeedback._make_wav(_synth_draw())
	return _wavs[kind]


static func _resonate(x: float, freq: float, r: float, prev: Vector2) -> float:
	return x * (1.0 - r) + 2.0 * r * cos(TAU * freq / SAMPLE_RATE) * prev.x - r * r * prev.y


## Dobycie broni: ziarnisty zgrzyt stali o okucie i krótkie brzęknięcie na końcu.
static func _synth_draw() -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 512
	var out := PackedFloat32Array()
	out.resize(int(SAMPLE_RATE * 0.5))
	var last := 0.0
	for i in out.size():
		var t := float(i) / SAMPLE_RATE
		var n := rng.randf_range(-1.0, 1.0)
		var scrape := (n - last) * 0.22 * (0.5 + 0.5 * signf(sin(TAU * 70.0 * t))) if t < 0.18 else 0.0
		last = n
		var ring := 0.0
		if t >= 0.18:
			var u := t - 0.18
			ring = (sin(TAU * 2100.0 * u) + 0.6 * sin(TAU * 3350.0 * u)) * exp(-u * 18.0) * 0.22
		out[i] = scrape + ring
	return out
