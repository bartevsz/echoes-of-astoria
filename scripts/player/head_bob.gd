class_name HeadBob
extends RefCounted

## Bujanie głowy (head bobbing) kamery FPP. Czysta logika bez sceny, testowana osobno.
## - faza postępuje wraz z przebytą drogą, więc rytm zgadza się z krokami przy każdej prędkości,
## - pionowo kamera tylko opada poniżej wysokości oczu (dwa opadnięcia na cykl, jedno na krok),
##   więc bujanie nie wypycha obiektywu w sufit,
## - na boki jedno wahnięcie na cykl (lewa i prawa noga) + subtelny przechył (roll) głowy w stronę kroku,
## - ugięcie kolan przy lądowaniu po skoku/zeskoku (trigger_landing_dip) wygaszane sprężyście,
## - amplituda rośnie z prędkością: chód < bieg,
## - brak bujania w powietrzu, podczas uniku (unik ma własną animację),
## - po zatrzymaniu kamera płynnie wraca do pozycji wyjściowej.

const ACTIVE_STATES: Array[StringName] = [&"walk", &"run"]

# TODO(blocker: B16): wartości bujania głowy nie są w dokumentach. Placeholdery do strojenia w Godocie.
const DEFAULT_VERTICAL_AMPLITUDE: float = 0.045  # m, przy prędkości referencyjnej
const DEFAULT_LATERAL_AMPLITUDE: float = 0.025  # m, przy prędkości referencyjnej
const DEFAULT_ROLL_AMPLITUDE: float = deg_to_rad(1.15)  # rad, delikatny przechył na krok
const DEFAULT_STRIDE_LENGTH: float = 2.4  # m drogi na pełny cykl (dwa kroki)
const DEFAULT_REFERENCE_SPEED: float = LocomotionState.RUN_SPEED
const DEFAULT_MAX_AMPLITUDE_SCALE: float = 1.4  # górny limit skali amplitudy
const DEFAULT_BLEND_RATE: float = 10.0  # 1/s, szybkość wejścia i wygaszania bujania
const MIN_SPEED: float = 0.1

const LANDING_DIP_IMPULSE_SCALE: float = 0.55
const LANDING_MAX_DIP: float = 0.12
const LANDING_SPRING_STIFFNESS: float = 95.0
const LANDING_SPRING_DAMPING: float = 19.5

var vertical_amplitude: float = DEFAULT_VERTICAL_AMPLITUDE
var lateral_amplitude: float = DEFAULT_LATERAL_AMPLITUDE
var roll_amplitude: float = DEFAULT_ROLL_AMPLITUDE
var stride_length: float = DEFAULT_STRIDE_LENGTH
var reference_speed: float = DEFAULT_REFERENCE_SPEED
var max_amplitude_scale: float = DEFAULT_MAX_AMPLITUDE_SCALE
var blend_rate: float = DEFAULT_BLEND_RATE
## Mnożnik intensywności (ustawienie dostępności: 0 wyłącza bujanie).
var intensity: float = 1.0

var phase: float = 0.0
var weight: float = 0.0
var offset: Vector3 = Vector3.ZERO
var roll_angle: float = 0.0

var just_stepped: bool = false
var last_step_foot: int = 0
var step_count: int = 0

var landing_dip_y: float = 0.0
var _landing_vel_y: float = 0.0


## Impuls ugięcia głowy przy lądowaniu z podanej wysokości [m] (tylko w dół, <= 0).
func trigger_landing_dip(fall_height: float) -> void:
	if fall_height <= 0.05 or intensity <= 0.0:
		return
	var clamped_h := clampf(fall_height, 0.05, 4.0)
	var impulse := sqrt(clamped_h) * LANDING_DIP_IMPULSE_SCALE * clampf(intensity, 0.0, 2.0)
	_landing_vel_y = minf(_landing_vel_y - impulse, -impulse)


## Aktualizuje bujanie i zwraca przesunięcie kamery w przestrzeni gracza (oś Y w górę, bez pochylenia kamery).
func update(delta: float, horizontal_speed: float, on_floor: bool, state_name: StringName) -> Vector3:
	var dt := maxf(delta, 0.0)
	just_stepped = false
	var active := on_floor and horizontal_speed > MIN_SPEED and ACTIVE_STATES.has(state_name) and intensity > 0.0

	var target_weight := 0.0
	if active:
		var prev_phase := phase
		var d_phase := TAU * horizontal_speed * dt / maxf(stride_length, 0.01)
		var unwrapped := prev_phase + d_phase
		# Wykrycie przejścia przez minimum kroku lewej nogi (PI/2) oraz prawej nogi (3*PI/2).
		var left_mark := PI * 0.5
		var right_mark := PI * 1.5
		if prev_phase < left_mark and unwrapped >= left_mark:
			just_stepped = true
			last_step_foot = -1
			step_count += 1
		elif prev_phase < right_mark and unwrapped >= right_mark:
			just_stepped = true
			last_step_foot = 1
			step_count += 1
		phase = fmod(unwrapped, TAU)
		target_weight = clampf(horizontal_speed / maxf(reference_speed, 0.01), 0.0, max_amplitude_scale)
	weight = lerpf(weight, target_weight, 1.0 - exp(-blend_rate * dt))
	if not active and weight < 0.0005:
		weight = 0.0

	# Sprężyna ugięcia po lądowaniu (krytycznie tłumiona, ograniczona wyłącznie w dół <= 0).
	if intensity <= 0.0:
		landing_dip_y = 0.0
		_landing_vel_y = 0.0
	elif absf(landing_dip_y) > 0.0001 or absf(_landing_vel_y) > 0.0001:
		var sub_dt := minf(dt, 0.025)
		var accel := -LANDING_SPRING_STIFFNESS * landing_dip_y - LANDING_SPRING_DAMPING * _landing_vel_y
		_landing_vel_y += accel * sub_dt
		landing_dip_y += _landing_vel_y * sub_dt
		landing_dip_y = clampf(landing_dip_y, -LANDING_MAX_DIP, 0.0)
		if landing_dip_y >= -0.0002 and _landing_vel_y >= 0.0:
			landing_dip_y = 0.0
			_landing_vel_y = 0.0

	var scale := weight * maxf(intensity, 0.0)
	roll_angle = -sin(phase) * roll_amplitude * scale
	offset = Vector3(
		sin(phase) * lateral_amplitude * scale,
		-0.5 * (1.0 - cos(2.0 * phase)) * vertical_amplitude * scale + landing_dip_y,
		0.0
	)
	return offset


func reset() -> void:
	phase = 0.0
	weight = 0.0
	offset = Vector3.ZERO
	roll_angle = 0.0
	just_stepped = false
	last_step_foot = 0
	step_count = 0
	landing_dip_y = 0.0
	_landing_vel_y = 0.0
