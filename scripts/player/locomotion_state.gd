class_name LocomotionState
extends RefCounted

## Maszyna stanów ruchu gracza bez zależności od sceny (Z2.1, sekcje 2.1 i 2.2):
## - stany: IDLE, WALK, RUN, JUMP, FALL, DODGE (sprint usunięty 22.12 — decyzja użytkownika),
## - płynne przyspieszanie i hamowanie (GROUND_ACCEL / GROUND_DECEL, w powietrzu AIR_ACCEL), także po uniku,
## - unik kierunkowy Alt + W/S/A/D, sam Alt = do tyłu, i-frames przez pierwszą 1/3 animacji (O18),
## - Alt = unik; drugi Alt to kolejny unik (od lądowania poprzedniego, jeśli starcza ładunków i staminy),
##   przewrót usunięty 23.12 (decyzja użytkownika: „jest brzydki”),
##   i-frames: pierwsza 1/3 czasu uniku, profil prędkości: odbicie, lot, lądowanie wygaszone do zera,
## - 24.12 (W1): uniki mają ładunki (data/combat_feel.json → dodge, TODO(blocker: B261)): każdy wraca po
##   recharge_sec bez uniku, kolejny unik z rzędu kosztuje więcej staminy. Te same reguły dla gracza i AI,
## - podczas ładowania ciężkiego ataku prędkość 72% chodu (O14).

enum State {
	IDLE,
	WALK,
	RUN,
	JUMP,
	FALL,
	DODGE,
}

enum EvadeDir {
	NONE,
	FORWARD,
	BACKWARD,
	LEFT,
	RIGHT,
}

const WALK_SPEED: float = 3.2
const RUN_SPEED: float = 5.2
# Płynność ruchu (22.12): przyspieszenie, hamowanie i sterowność w powietrzu [m/s²].
const GROUND_ACCEL: float = 30.0
const GROUND_DECEL: float = 38.0
const AIR_ACCEL: float = 9.0
## Mnożnik hamowania przy odwróceniu kierunku ruchu na ziemi.
const REVERSE_BRAKE_MULT: float = 1.8
const JUMP_VELOCITY: float = 5.6
## Średnia prędkość uniku; razem z DODGE_DURATION daje dystans 3,4 m (bez zmian od 21.12).
const DODGE_SPEED: float = 6.8
# TODO(blocker: O14): czasy i prędkości domyślne do potwierdzenia (chód przy ładowaniu 72%).
# TODO(blocker: B266): 0,50 s zamiast 0,40 s, żeby stopy miały czas na odbicie i lądowanie (dane: dodge.duration_sec).
const DODGE_DURATION: float = 0.50
const HEAVY_CHARGE_SPEED_MULT: float = 0.72

# Decyzja użytkownika (O18): i-frames w pierwszej 1/3 klatek całej animacji uniku.
const DODGE_IFRAME_FRACTION: float = 1.0 / 3.0

var state: State = State.IDLE
var evade_dir: EvadeDir = EvadeDir.NONE
var evade_elapsed: float = 0.0
var evade_duration: float = 0.0
var dodge_executions: int = 0
## Dostępne uniki i czas [s] od ostatniego uniku (albo od powrotu poprzedniego ładunku).
var dodge_charges: int = max_dodge_charges()
var _recharge_elapsed: float = 0.0
## Prędkość pozioma (lokalna) w chwili odbicia.
var _evade_carry: Vector3 = Vector3.ZERO

## Aktualna (wygładzona) prędkość pozioma w przestrzeni lokalnej.
var _horiz_vel: Vector3 = Vector3.ZERO
## Mnożnik prędkości chodu i biegu (Atletyka gracza, spowolnienie i zamrożenie z efektów statusu).
var speed_scale: float = 1.0
## Mnożnik dystansu uniku (Atletyka: +1% za poziom; czas uniku i i-frames bez zmian).
var evade_scale: float = 1.0


static func state_to_name(s: State) -> StringName:
	match s:
		State.IDLE:
			return &"idle"
		State.WALK:
			return &"walk"
		State.RUN:
			return &"run"
		State.JUMP:
			return &"jump"
		State.FALL:
			return &"fall"
		State.DODGE:
			return &"dodge"
	return &"idle"


static func evade_dir_to_name(d: EvadeDir) -> StringName:
	match d:
		EvadeDir.FORWARD:
			return &"forward"
		EvadeDir.BACKWARD:
			return &"backward"
		EvadeDir.LEFT:
			return &"left"
		EvadeDir.RIGHT:
			return &"right"
	return &"backward"


static func evade_dir_to_local_vector(d: EvadeDir) -> Vector3:
	match d:
		EvadeDir.FORWARD:
			return Vector3(0.0, 0.0, -1.0)
		EvadeDir.BACKWARD:
			return Vector3(0.0, 0.0, 1.0)
		EvadeDir.LEFT:
			return Vector3(-1.0, 0.0, 0.0)
		EvadeDir.RIGHT:
			return Vector3(1.0, 0.0, 0.0)
	return Vector3(0.0, 0.0, 1.0)


## Wyznacza kierunek uniku z wektora ruchu 2D (x: lewo-/prawo+, y: przód-/tył+).
## Brak kierunku oznacza ruch do tyłu (sekcja 2.1 oraz O13 dla 2x Alt).
static func resolve_evade_dir(move_input: Vector2) -> EvadeDir:
	if move_input.length_squared() < 0.01:
		# TODO(blocker: O13): Alt bez kierunku daje unik do tyłu.
		return EvadeDir.BACKWARD
	if absf(move_input.y) >= absf(move_input.x):
		return EvadeDir.FORWARD if move_input.y < 0.0 else EvadeDir.BACKWARD
	return EvadeDir.LEFT if move_input.x < 0.0 else EvadeDir.RIGHT


func is_evading() -> bool:
	return state == State.DODGE


func get_evade_progress() -> float:
	if not is_evading() or evade_duration <= 0.0:
		return 0.0
	return clampf(evade_elapsed / evade_duration, 0.0, 1.0)


## 24.12 (szybka walka): po tym postępie uniku wolno go anulować ciosem albo blokiem (dodge → atak).
func can_cancel_evade() -> bool:
	return is_evading() and get_evade_progress() >= CombatTuning.value("input", "dodge_cancel_attack_progress", 0.5)


## Kończy unik od razu (anulowanie w atak / blok). Prędkość zostaje wygaszona jak po normalnym końcu uniku.
func cancel_evade() -> void:
	if not is_evading():
		return
	state = State.IDLE
	evade_dir = EvadeDir.NONE
	evade_elapsed = 0.0
	evade_duration = 0.0


## Sprawdza klatki nieśmiertelności (i-frames): pierwsza 1/3 uniku.
func is_invulnerable() -> bool:
	if state == State.DODGE:
		return get_evade_progress() < DODGE_IFRAME_FRACTION
	return false


static func max_dodge_charges() -> int:
	return maxi(1, int(CombatTuning.value("dodge", "charges", 2.0)))


static func dodge_recharge_sec() -> float:
	return maxf(0.05, CombatTuning.value("dodge", "recharge_sec", 2.5))


static func dodge_duration() -> float:
	return maxf(0.05, CombatTuning.value("dodge", "duration_sec", DODGE_DURATION))


## Jest ładunek, a poprzedni unik już ląduje (w locie nie ma się od czego odbić; TODO(blocker: B13)) (bez sprawdzania staminy: patrz dodge_cost).
func can_dodge() -> bool:
	return dodge_charges > 0 and not (state == State.DODGE and get_evade_progress() < evade_land_start())


## Koszt staminy następnego uniku: każdy zużyty ładunek podnosi go o cost_step kosztu podstawowego.
func dodge_cost() -> float:
	return StaminaSystem.COST_DODGE * (1.0 + CombatTuning.value("dodge", "cost_step", 0.5) * float(max_dodge_charges() - dodge_charges))


## Postęp powrotu najbliższego ładunku 0..1 (1 = komplet).
func dodge_recharge_ratio() -> float:
	if dodge_charges >= max_dodge_charges():
		return 1.0
	return clampf(_recharge_elapsed / dodge_recharge_sec(), 0.0, 1.0)


## Odpoczynek od uników (co klatkę fizyki, także gdy postać siedzi). W trakcie uniku czas nie płynie.
func tick_dodge_recharge(delta: float) -> void:
	if dodge_charges >= max_dodge_charges() or is_evading():
		return
	_recharge_elapsed += maxf(delta, 0.0)
	if _recharge_elapsed >= dodge_recharge_sec():
		_recharge_elapsed = 0.0
		dodge_charges += 1


## Obsługa naciśnięcia akcji `dodge` (Alt). Zwraca &"dodge" albo &"" (brak ładunku, brak staminy lub poprzedni
## unik za świeży).
func try_trigger_evade(move_input: Vector2, stamina: StaminaSystem) -> StringName:
	if not can_dodge():
		return &""
	var dir := resolve_evade_dir(move_input)
	if stamina != null and not stamina.try_consume(dodge_cost()):
		return &""
	state = State.DODGE
	evade_dir = dir
	evade_elapsed = 0.0
	evade_duration = dodge_duration()
	dodge_executions += 1
	dodge_charges -= 1
	_recharge_elapsed = 0.0
	_evade_carry = _horiz_vel
	return &"dodge"


## Granice faz uniku w przebiegu 0–1: koniec odbicia i początek lądowania (klipy Dodge_* są liczone pod ten profil,
## TODO(blocker: B266)).
static func evade_push_end() -> float:
	return clampf(CombatTuning.value("dodge", "push_end", 0.24), 0.01, 0.9)


static func evade_land_start() -> float:
	return clampf(CombatTuning.value("dodge", "land_start", 0.72), evade_push_end() + 0.01, 0.99)


## Prędkość uniku [m/s] wzdłuż kierunku w punkcie przebiegu u (0–1): odbicie (liniowo od zera), lot (stała),
## lądowanie (liniowo do zera, bez poślizgu). Dystans = DODGE_SPEED · DODGE_DURATION niezależnie od czasu i granic faz.
## Atletyka (evade_scale > 1) wydłuża tylko lot, żeby stopy na ziemi się nie ślizgały; spowolnienie skaluje całość.
func evade_speed_at(u: float) -> float:
	var push := evade_push_end()
	var land := evade_land_start()
	var flight := land - push
	var mean_speed := DODGE_SPEED * DODGE_DURATION / dodge_duration()
	var shape := 1.0
	if u < push:
		shape = u / push
	elif u > land:
		shape = maxf(0.0, (1.0 - u) / (1.0 - land))
	var v := mean_speed * shape / (0.5 + 0.5 * flight) * clampf(evade_scale, 0.0, 1.0)
	return v + mean_speed * maxf(evade_scale - 1.0, 0.0) * _flight_bump(u) / flight


## Wzgórek 6x(1−x) w fazie lotu (całka po locie = długość lotu), poza lotem zero.
static func _flight_bump(u: float) -> float:
	var push := evade_push_end()
	var x := (u - push) / (evade_land_start() - push)
	return 6.0 * x * (1.0 - x) if x > 0.0 and x < 1.0 else 0.0


## Prędkość sprzed uniku wygasa w odbiciu; jej udział wzdłuż kierunku odejmuje lot, więc dystans zostaje ten sam.
func _evade_velocity(u: float, dir: Vector3) -> Vector3:
	var push := evade_push_end()
	var v := dir * evade_speed_at(u)
	if u < push:
		return v + _evade_carry * (1.0 - u / push) * (1.0 - u / push)
	return v - dir * _evade_carry.dot(dir) * push / 3.0 * _flight_bump(u) / (evade_land_start() - push)


## Aktualizuje stan lokomocji w klatce fizyki i zwraca docelową prędkość poziomą w przestrzeni lokalnej gracza.
func step(
	delta: float,
	move_input: Vector2,
	on_floor: bool,
	vertical_velocity: float,
	charging_heavy: bool
) -> Vector3:
	if is_evading():
		var dt := maxf(delta, 0.0)
		evade_elapsed += dt
		var dir_vec := evade_dir_to_local_vector(evade_dir)
		if evade_elapsed >= evade_duration:
			evade_elapsed = 0.0
			evade_duration = 0.0
			state = State.IDLE
			# Profil prędkości kończy się na zerze: po uniku nie ma poślizgu (23.12).
			_horiz_vel = Vector3.ZERO
		else:
			var u_mid := clampf((evade_elapsed - dt * 0.5) / evade_duration, 0.0, 1.0)
			_horiz_vel = _evade_velocity(u_mid, dir_vec)
			return _horiz_vel

	if not on_floor:
		state = State.JUMP if vertical_velocity > 0.05 else State.FALL
	else:
		var mag := move_input.length()
		if mag < 0.05:
			state = State.IDLE
		elif charging_heavy or mag < 0.65:
			state = State.WALK
		else:
			state = State.RUN

	var target_speed := 0.0
	match state:
		State.IDLE:
			target_speed = 0.0
		State.WALK:
			target_speed = WALK_SPEED
		State.RUN, State.JUMP, State.FALL:
			target_speed = RUN_SPEED if move_input.length() >= 0.05 else 0.0

	if charging_heavy:
		target_speed *= HEAVY_CHARGE_SPEED_MULT
	target_speed *= maxf(speed_scale, 0.0)

	var clamped_in := move_input.limit_length(1.0)
	var target := Vector3(clamped_in.x, 0.0, clamped_in.y) * target_speed
	var rate := AIR_ACCEL
	if on_floor:
		rate = GROUND_ACCEL if target.length() >= _horiz_vel.length() else GROUND_DECEL
		# Zmiana kierunku w trakcie ciosu / biegu (24.12): przeciwny kierunek hamuje mocniej, więc „counter-strafe” jest ostry.
		if target.length_squared() > 0.01 and target.dot(_horiz_vel) < -0.5:
			rate = GROUND_DECEL * REVERSE_BRAKE_MULT
	_horiz_vel = _horiz_vel.move_toward(target, rate * maxf(delta, 0.0))
	return _horiz_vel


## Prędkość pozioma bez wygładzania (np. po teleportacji albo odrodzeniu).
func reset_velocity() -> void:
	_horiz_vel = Vector3.ZERO


func trigger_jump() -> void:
	if not is_evading():
		state = State.JUMP
