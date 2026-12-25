class_name FPPCamera
extends Node3D

## Kamera pierwszoosobowa FPP z kolizją ze ścianami, rozglądaniem myszą i bujaniem głowy (Z2.2).
## Wejście wyłącznie przez nazwy akcji InputMap (toggle_cursor) oraz zdarzenia ruchu myszy.

signal look_sway(relative_motion: Vector2)
signal footstep_bob(foot_side: int)

const MIN_PITCH_RAD: float = deg_to_rad(-82.0)
const MAX_PITCH_RAD: float = deg_to_rad(82.0)
const MOUSE_SENSITIVITY: float = 0.0024
const WALL_PROBE_RADIUS: float = 0.18
const WALL_SAFE_MARGIN: float = 0.06

@export var default_local_offset: Vector3 = Vector3(0.0, 0.0, -0.14)
@export var capture_mouse_on_ready: bool = true
## Przy patrzeniu w dół obiektyw wysuwa się w górę i do przodu (w osiach gracza), żeby nie wchodził w szyję i klatkę.
## Wartość × sin(kąt w dół). TODO(blocker: B16): do strojenia.
@export var look_down_lens_shift: Vector3 = Vector3(0.0, 0.16, -0.26)
## Bujanie głowy przy chodzie, biegu i sprincie (HeadBob). Można wyłączyć (choroba lokomocyjna).
@export var head_bob_enabled: bool = true
## TODO(blocker: B16): mnożnik amplitudy bujania, do strojenia w Inspektorze.
@export_range(0.0, 2.0, 0.05) var head_bob_intensity: float = 1.0

var camera: Camera3D = null
var pitch: float = 0.0
var last_wall_pushback: float = 0.0
var head_bob: HeadBob = HeadBob.new()
## Ostatnie przesunięcie bujania w przestrzeni gracza (bez pochylenia kamery).
var head_bob_offset: Vector3 = Vector3.ZERO

## Uskok (G4): kamera bierze część ruchu głowy z klipu, więc czuć ugięcie, odbicie, lądowanie i lekki przechył w bok.
## Wartości są małe i tłumione (choroba lokomocyjna), a ustawienia bujania głowy (head_bob_enabled, head_bob_intensity)
## działają też tutaj. TODO(blocker: B267): udziały i limity do strojenia w Inspektorze.
@export var evade_follow_enabled: bool = true
## Ułamek ruchu głowy w pionie i w poziomie przenoszony na kamerę. W poziomie prawie cały: inaczej ręce z bronią
## odjeżdżają od obiektywu albo w niego wchodzą (biodra i tułów wyprzedzają kapsułę).
@export_range(0.0, 1.0, 0.05) var evade_follow_vertical: float = 0.7
@export_range(0.0, 1.0, 0.05) var evade_follow_horizontal: float = 0.9
## Ułamek pochylenia i przechyłu głowy przenoszony na kamerę.
@export_range(0.0, 1.0, 0.05) var evade_follow_rotation: float = 0.35
## Limity kamery: w dół, w górę, w poziomie [m] i kąt [rad].
@export var evade_max_dip: float = 0.12
@export var evade_max_lift: float = 0.03
@export var evade_max_shift: float = 0.24
@export var evade_max_angle: float = deg_to_rad(2.2)
## Szybkość tłumienia [1/s].
@export var evade_follow_blend_speed: float = 22.0

## Przesunięcie i obrót kamery z uniku (w osiach gracza), wygładzone.
var evade_offset: Vector3 = Vector3.ZERO
var evade_rotation: Vector3 = Vector3.ZERO
var _evade_active: bool = false
var _evade_ref_pos: Vector3 = Vector3.ZERO
var _evade_ref_angles: Vector2 = Vector2.ZERO

var _probe_shape: SphereShape3D = null

## Zoom celowania bronią dystansową (kusza): FOV bazowy z kamery, waga 0..1 z MeleeWeaponController.
var base_fov: float = 78.0
var aim_zoom_weight: float = 0.0

## Hak 22.12 (system zachowań): stan postaci widoczny w kamerze FPP — ciężki oddech przy niskiej staminie
## i szarpnięcie po potężnym ciosie. Obrót dodawany do obrotu kamery (pochylenie, przechył), wygasa sprężyście.
## TODO(blocker: B33): progi i amplitudy (ułamki stopnia, łagodne dla błędnika).
const FATIGUE_SWAY_START: float = 0.3
const FATIGUE_SWAY_PITCH_RAD: float = 0.0085
const FATIGUE_SWAY_ROLL_RAD: float = 0.004
const FATIGUE_BREATH_HZ: float = 0.55
const HIT_KICK_PITCH_RAD: float = 0.045
const HIT_KICK_ROLL_RAD: float = 0.025
var condition_rotation: Vector3 = Vector3.ZERO
var _fatigue_weight: float = 0.0
var _breath_phase: float = 0.0
var _kick: Vector3 = Vector3.ZERO
var _kick_vel: Vector3 = Vector3.ZERO
var _kick_side: float = 1.0
## 24.12: FOV punch (sprężyna, stopnie) i subtelny wstrząs ekranu po trafieniu (bez wibracji pada).
var fov_punch_deg: float = 0.0
var _fov_punch_vel: float = 0.0
var _shake_t: float = 0.0
var _shake_amp: float = 0.0
var _shake_rng := RandomNumberGenerator.new()


func _ready() -> void:
	_shake_rng.seed = 24122026
	_probe_shape = SphereShape3D.new()
	_probe_shape.radius = WALL_PROBE_RADIUS

	camera = get_node_or_null("Camera3D") as Camera3D
	if camera == null:
		camera = Camera3D.new()
		camera.name = "Camera3D"
		camera.near = 0.04
		camera.far = 200.0
		camera.fov = 78.0
		add_child(camera)
	camera.position = default_local_offset
	base_fov = camera.fov

	if capture_mouse_on_ready and DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func handle_look_input(event: InputEvent, yaw_target: Node3D) -> void:
	if Input.is_action_just_pressed("toggle_cursor"):
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		else:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		return

	if event is InputEventMouseMotion:
		if DisplayServer.get_name() != "headless" and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			return
		var motion := event as InputEventMouseMotion
		apply_look_delta(motion.relative, yaw_target)


func apply_look_delta(relative_pixels: Vector2, yaw_target: Node3D) -> void:
	# Przy zoomie celowania czułość maleje razem z kątem widzenia (ten sam ruch myszy = ten sam ruch obrazu).
	var sens := MOUSE_SENSITIVITY
	if camera != null and base_fov > 1.0:
		sens *= camera.fov / base_fov
	if yaw_target != null:
		yaw_target.rotate_y(-relative_pixels.x * sens)
	pitch = clampf(pitch - relative_pixels.y * sens, MIN_PITCH_RAD, MAX_PITCH_RAD)
	rotation.x = pitch
	look_sway.emit(relative_pixels)


## Reakcja kamery na lądowanie po skoku / zeskoku.
func on_fall_landed(fall_height: float) -> void:
	if head_bob_enabled:
		head_bob.intensity = head_bob_intensity
		head_bob.trigger_landing_dip(fall_height)


## Aktualizuje bujanie głowy. Wywoływane przez gracza co klatkę fizyki, przed update_wall_collision.
## Zoom celowania: FOV od bazowego do aim_fov wg wagi 0..1 (waga 0 = bez zoomu). Bujanie głowy słabnie do 30%.
func set_aim_zoom(weight: float, aim_fov: float) -> void:
	aim_zoom_weight = clampf(weight, 0.0, 1.0)
	if camera != null:
		camera.fov = lerpf(base_fov, aim_fov, aim_zoom_weight) if aim_zoom_weight > 0.0 else base_fov


func update_head_bob(delta: float, horizontal_speed: float, on_floor: bool, state_name: StringName) -> Vector3:
	head_bob.intensity = (head_bob_intensity if head_bob_enabled else 0.0) * (1.0 - 0.7 * aim_zoom_weight)
	head_bob_offset = head_bob.update(delta, horizontal_speed, on_floor, state_name)
	if camera != null:
		camera.rotation.z = (head_bob.roll_angle if head_bob_enabled else 0.0) 
	if head_bob.just_stepped:
		footstep_bob.emit(head_bob.last_step_foot)
	return head_bob_offset


## Kamera w uskoku. head_pose: poza kości głowy w przestrzeni gracza. Poza z pierwszej klatki uskoku (garda) jest
## odniesieniem; kolejny uskok z rzędu go nie zmienia. Poza uskokiem kamera płynnie wraca do zera.
func update_evade_follow(delta: float, evading: bool, head_pose: Transform3D) -> void:
	var strength := clampf(head_bob_intensity, 0.0, 1.0) if evade_follow_enabled and head_bob_enabled else 0.0
	evading = evading and strength > 0.0
	# Pochylenie (przód/tył) i przechył (bok) z osi głowy „w górę”, rzutowanej na płaszczyzny gracza.
	var up := head_pose.basis.y.normalized()
	var angles := Vector2(atan2(up.z, up.y), atan2(-up.x, up.y))
	if evading and not _evade_active:
		_evade_ref_pos = head_pose.origin
		_evade_ref_angles = angles
	_evade_active = evading
	var want_offset := Vector3.ZERO
	var want_rot := Vector3.ZERO
	if evading:
		var moved := head_pose.origin - _evade_ref_pos
		var flat := (Vector2(moved.x, moved.z) * evade_follow_horizontal).limit_length(evade_max_shift)
		want_offset = Vector3(flat.x, clampf(moved.y * evade_follow_vertical, -evade_max_dip, evade_max_lift), flat.y) * strength
		var turned := Vector2(wrapf(angles.x - _evade_ref_angles.x, -PI, PI), wrapf(angles.y - _evade_ref_angles.y, -PI, PI))
		turned = (turned * evade_follow_rotation).limit_length(evade_max_angle) * strength
		want_rot = Vector3(turned.x, 0.0, turned.y)
	var k := 1.0 - exp(-evade_follow_blend_speed * delta)
	var k_flat := 1.0 - exp(-2.5 * evade_follow_blend_speed * delta)  # w poziomie szybciej, razem z rękami
	evade_offset = Vector3(lerpf(evade_offset.x, want_offset.x, k_flat), lerpf(evade_offset.y, want_offset.y, k),
		lerpf(evade_offset.z, want_offset.z, k_flat))
	evade_rotation = evade_rotation.lerp(want_rot, k)
	if not evading and evade_offset.length_squared() < 1e-8 and evade_rotation.length_squared() < 1e-8:
		evade_offset = Vector3.ZERO
		evade_rotation = Vector3.ZERO
	if camera != null:
		var bob_roll := head_bob.roll_angle if head_bob_enabled else 0.0
		camera.rotation = Vector3(evade_rotation.x + condition_rotation.x, 0.0, bob_roll + evade_rotation.z + condition_rotation.z)


## Ciężki oddech (stamina_ratio poniżej FATIGUE_SWAY_START) i wygaszanie szarpnięcia po ciosie.
func update_condition(delta: float, stamina_ratio: float) -> void:
	var want := clampf((FATIGUE_SWAY_START - stamina_ratio) / FATIGUE_SWAY_START, 0.0, 1.0)
	_fatigue_weight = lerpf(_fatigue_weight, want, 1.0 - exp(-2.0 * delta))
	_breath_phase = fmod(_breath_phase + delta * TAU * FATIGUE_BREATH_HZ * (1.0 + 0.6 * _fatigue_weight), TAU)
	# Sprężyna tłumiona: szybkie szarpnięcie i powrót bez przeskoku.
	_kick_vel += (-_kick * 90.0 - _kick_vel * 14.0) * delta
	_kick += _kick_vel * delta
	var breath := Vector3(sin(_breath_phase) * FATIGUE_SWAY_PITCH_RAD, 0.0, sin(_breath_phase * 0.5) * FATIGUE_SWAY_ROLL_RAD) * _fatigue_weight
	var shake := Vector3.ZERO
	if _shake_t > 0.0:
		_shake_t = maxf(0.0, _shake_t - delta)
		var k := _shake_t / maxf(CombatTuning.value("camera", "shake_sec", 0.14), 0.01)
		shake = Vector3(_shake_rng.randf_range(-1.0, 1.0), 0.0, _shake_rng.randf_range(-1.0, 1.0)) * _shake_amp * k
	condition_rotation = breath + _kick + shake
	# FOV punch: sprężyna tłumiona wokół zera; poza celowaniem kamera dostaje base_fov + punch.
	_fov_punch_vel += (-fov_punch_deg * 160.0 - _fov_punch_vel * 16.0) * delta
	fov_punch_deg += _fov_punch_vel * delta
	if camera != null and aim_zoom_weight <= 0.0:
		if absf(fov_punch_deg) > 0.002 or absf(_fov_punch_vel) > 0.01:
			camera.fov = base_fov + fov_punch_deg
		elif not is_equal_approx(camera.fov, base_fov):
			camera.fov = base_fov
			fov_punch_deg = 0.0
			_fov_punch_vel = 0.0


## Szarpnięcie kamery po potężnym ciosie (strength 0..1): w górę i na przemian w bok.
func add_hit_kick(strength: float) -> void:
	_kick_side = -_kick_side
	_kick_vel += Vector3(HIT_KICK_PITCH_RAD * 14.0, 0.0, HIT_KICK_ROLL_RAD * 14.0 * _kick_side) * clampf(strength, 0.0, 1.0)


## Uderzenie w kamerę (24.12): kick, FOV punch i wstrząs ekranu proporcjonalne do siły trafienia (0..1,5).
## Lekkie trafienia dostają ułamek (camera.fov_light_scale), ciężkie i krytyczne pełną siłę.
func add_impact(strength: float, heavy: bool, weapon_kick: float = 1.0, weapon_fov: float = 1.0) -> void:
	var st := clampf(strength, 0.0, 1.5)
	var fov_scale := 1.0 if heavy else CombatTuning.value("camera", "fov_light_scale", 0.3)
	add_hit_kick(st * weapon_kick)
	_fov_punch_vel += CombatTuning.value("camera", "fov_punch_deg", 2.6) * 16.0 * st * fov_scale * weapon_fov
	_shake_amp = maxf(_shake_amp * 0.5, CombatTuning.value("camera", "shake_amp", 0.012) * st * (1.0 if heavy else 0.5))
	_shake_t = CombatTuning.value("camera", "shake_sec", 0.14)


## Przesunięcie obiektywu przy patrzeniu w dół (osie gracza), z bieżącego pochylenia węzła.
func get_look_down_shift_local() -> Vector3:
	return look_down_lens_shift * sin(maxf(0.0, -rotation.x))


## Docelowa pozycja obiektywu w świecie: stałe przesunięcie plus bujanie głowy.
## Bujanie liczone jest w osiach rodzica (gracz, tylko obrót w poziomie), więc przy patrzeniu
## w górę lub w dół kamera dalej opada pionowo, a nie do przodu.
func get_desired_lens_world() -> Vector3:
	var base_world := to_global(default_local_offset)
	var extra := head_bob_offset + evade_offset + get_look_down_shift_local()
	if extra == Vector3.ZERO:
		return base_world
	var parent_3d := get_parent_node_3d()
	var bob_basis := parent_3d.global_basis if parent_3d != null else Basis.IDENTITY
	return base_world + bob_basis * extra


## Zapobiega przenikaniu kamery FPP przez ściany i niskie przeszkody (Z2.2).
## Bada odcinek od bezpiecznego środka kapsuły postaci do docelowej pozycji obiektywu
## (z bujaniem głowy, więc bujanie też nie wchodzi w ścianę).
func update_wall_collision(anchor_world: Vector3, exclude_rids: Array[RID] = []) -> Vector3:
	if camera == null or not is_inside_tree():
		return global_position
	var world_3d := get_world_3d()
	if world_3d == null:
		return camera.global_position
	var space := world_3d.direct_space_state
	if space == null:
		return camera.global_position

	var desired_world := get_desired_lens_world()
	# Kotwica przesuwa się razem z obiektywem przy patrzeniu w dół, więc promień kolizji ma ten sam kierunek.
	var parent_for_shift := get_parent_node_3d()
	var shift_basis := parent_for_shift.global_basis if parent_for_shift != null else Basis.IDENTITY
	anchor_world += shift_basis * get_look_down_shift_local()
	var delta_vec := desired_world - anchor_world
	var dist := delta_vec.length()
	last_wall_pushback = 0.0
	if dist < 0.001:
		camera.global_position = desired_world
		return camera.global_position

	# 1) Raycast od osi kapsuły do obiektywu + margines promienia.
	var dir := delta_vec / dist
	var ray_end := desired_world + dir * WALL_PROBE_RADIUS
	var ray_q := PhysicsRayQueryParameters3D.create(anchor_world, ray_end)
	ray_q.exclude = exclude_rids
	ray_q.collide_with_areas = false
	var hit := space.intersect_ray(ray_q)
	if not hit.is_empty():
		var hit_pos: Vector3 = hit["position"]
		var safe_dist := maxf(0.0, (hit_pos - anchor_world).length() - (WALL_PROBE_RADIUS + WALL_SAFE_MARGIN))
		var clamped_world := anchor_world + dir * minf(dist, safe_dist)
		last_wall_pushback = desired_world.distance_to(clamped_world)
		camera.global_position = clamped_world
		return camera.global_position

	# 2) Cast sferyczny (chroni przy ukośnym podejściu pod ścianę).
	var shape_q := PhysicsShapeQueryParameters3D.new()
	shape_q.shape = _probe_shape
	shape_q.transform = Transform3D(Basis.IDENTITY, anchor_world)
	shape_q.motion = delta_vec
	shape_q.exclude = exclude_rids
	shape_q.collide_with_areas = false
	var cast_fractions := space.cast_motion(shape_q)
	if cast_fractions.size() >= 1 and cast_fractions[0] < 1.0:
		var safe_frac := maxf(0.0, cast_fractions[0] - (WALL_SAFE_MARGIN / maxf(dist, 0.01)))
		var safe_world := anchor_world + delta_vec * safe_frac
		last_wall_pushback = desired_world.distance_to(safe_world)
		camera.global_position = safe_world
		return camera.global_position

	camera.global_position = desired_world
	return camera.global_position
