extends RefCounted

## Wolna lewa ręka w FPP przy broni jednoręcznej (25.12). Klipy trzymały ją nieruchomo przed obiektywem
## (sama pięść przy krawędzi ekranu), więc układ liczony jest tutaj, w przestrzeni kamery: bark pod obiektywem,
## łokieć poniżej dłoni, przedramię wchodzące od dołu, palce luźne. Dłoń ma sprężynę (lekkie opóźnienie),
## oddech, ruch z krokiem, przeciwwagę do prawej ręki i zwłokę przy obrocie. Przy mieczu bez zajęcia jest
## schowana pod ekranem. Ta klasa miesza ją też z pozą bloku (`full_pose`): działa po wygładzaniu, więc
## wejście i wyjście z bloku zaczyna się dokładnie od tego, co widać.

const Block := preload("res://scripts/combat/block_pose_modifier.gd")
const WEAPONS: Array[String] = ["sword_1h", "dagger"]
## Położenia nadgarstka w układzie kamery przy FOV 78° i 16:9 (+x prawo, +y góra, −z przód) oraz kierunki
## palców i wnętrza dłoni.
const GUARD: Dictionary = {
	"dagger": {"pos": Vector3(-0.25, -0.215, -0.43), "fingers": Vector3(0.42, 0.50, -0.76), "palm": Vector3(0.80, -0.55, 0.08)},
	"sword_1h": {"pos": Vector3(-0.34, -0.66, -0.22), "fingers": Vector3(0.20, 0.25, -0.95), "palm": Vector3(0.95, -0.25, 0.10)},
}
## Zamach i ładowanie: dłoń cofa się ku piersi (sztylet) albo wychodzi od dołu jako przeciwwaga (miecz).
const SWING: Dictionary = {
	"dagger": {"pos": Vector3(-0.27, -0.235, -0.37), "fingers": Vector3(0.50, 0.62, -0.60), "palm": Vector3(0.62, -0.45, -0.64)},
	"sword_1h": {"pos": Vector3(-0.33, -0.27, -0.42), "fingers": Vector3(0.35, 0.55, -0.76), "palm": Vector3(0.80, -0.50, -0.33)},
}
const POLE := Vector3(-0.75, -1.0, 0.25)
const SPRING: float = 13.0
const MAX_SPEED: float = 1.8
## Zgięcia palców [°] od wskazującego do małego: dłoń półotwarta, rozluźniona.
const CURLS: Array = [[18.0, 26.0, 18.0], [26.0, 34.0, 22.0], [34.0, 42.0, 26.0], [40.0, 48.0, 30.0]]

var _pos: Vector3 = Vector3.ZERO
var _vel: Vector3 = Vector3.ZERO
var _rot: Quaternion = Quaternion.IDENTITY
var _ready: bool = false
var _k: float = 1.0
var _right_rest: Vector3 = Vector3.INF
var _yaw: float = 0.0
var _lag: float = 0.0
var _step: float = 0.0
var _move: float = 0.0
var _time: float = 0.0
var _bones: Array[int] = []
var _block: float = 0.0  # udział pozy bloku


func reset() -> void:
	_ready = false
	_block = 0.0
	_right_rest = Vector3.INF


func update(skel: Skeleton3D, player: PlayerController, animator: CharacterAnimator, weapon: String, dt: float) -> void:
	var cam := player.fpp_camera.camera
	if _bones.is_empty():
		var root := skel.find_bone("LeftShoulder")
		for i in skel.get_bone_count():
			var p := i
			while p >= 0 and p != root:
				p = skel.get_bone_parent(p)
			if p == root:
				_bones.append(i)
	var frame := cam.global_transform.orthonormalized()
	var to_frame := frame.affine_inverse() * skel.global_transform
	var block: Block = skel.get_node_or_null("BlockPose") as Block
	var blocked := block != null and block.active and block.weapon_id == StringName(weapon)
	# W górę razem z pozą bloku; w dół nie szybciej niż w 0,14 s (cios z bloku gasi ją w jednej klatce).
	var want_block := block.blend if blocked else 0.0
	_block = want_block if want_block >= _block else move_toward(_block, want_block, dt / 0.14)

	_time = fmod(_time + dt, 1000.0)
	var speed := Vector2(player.velocity.x, player.velocity.z).length() if player.is_on_floor() else 0.0
	_move = move_toward(_move, speed, dt * 14.0)
	_step = fmod(_step + dt * _move * 2.1, TAU * 2.0)
	var yaw := frame.basis.get_euler().y
	var rate := wrapf(yaw - _yaw, -PI, PI) / dt if dt > 0.0 and _ready else 0.0
	_yaw = yaw
	_lag = lerpf(_lag, clampf(rate * 0.018, -0.06, 0.06), minf(1.0, dt * 8.0))

	# Tylko ciosy i ładowanie: skok i inne klipy z tym samym priorytetem nie wyciągają dłoni.
	var clip := animator.get_current_clip()
	var attacking := animator.current_priority == CharacterAnimator.P_ATTACK and animator.is_playing_action_clip() \
			and (clip.contains("_Light_") or clip.contains("_Heavy_"))
	var pose: Dictionary = (SWING if attacking else GUARD)[weapon]
	var target: Vector3 = pose["pos"]
	var y_axis: Vector3 = (pose["fingers"] as Vector3).normalized()
	var z_axis: Vector3 = pose["palm"]
	z_axis = (z_axis - y_axis * z_axis.dot(y_axis)).normalized()
	var turn := Basis(y_axis.cross(z_axis), y_axis, z_axis).get_rotation_quaternion()

	# Ruchy wtórne: oddech, krok, bieg (dłoń niżej, pracuje w przód i w tył), skok, trafienie, obrót.
	var run := smoothstep(2.6, 4.6, _move)
	var walk := smoothstep(0.2, 2.0, _move)
	target += Vector3(0.0, sin(_time * 1.9) * 0.006, sin(_time * 0.95) * 0.004)
	target += Vector3(sin(_step) * 0.014, -absf(cos(_step)) * 0.016, 0.0) * walk
	target += Vector3(0.0, -0.045 + sin(_step) * 0.02, 0.02 + sin(_step) * 0.075) * run
	if not player.is_on_floor():
		target.y += clampf(-player.velocity.y * 0.014, -0.05, 0.06)
	if animator.current_priority == CharacterAnimator.P_HIT and animator.is_playing_action_clip():
		target += Vector3(-0.02, 0.03, 0.07)
	target.x += _lag
	var right := to_frame * skel.get_bone_global_pose(skel.find_bone("RightHand")).origin
	if not _right_rest.is_finite():
		_right_rest = right
	elif not attacking and _block <= 0.0:
		_right_rest = _right_rest.lerp(right, minf(1.0, dt * 3.0))
	if attacking:
		var off := right - _right_rest
		target += Vector3(clampf(-off.x * 0.22, -0.05, 0.07), clampf(-off.y * 0.18, -0.05, 0.05),
				clampf(-off.z * 0.35, -0.06, 0.08))
		turn = Quaternion(Vector3.UP, clampf(off.x * 0.8, -0.35, 0.35)) * turn

	if not _ready:
		_pos = target
		_rot = turn
		_vel = Vector3.ZERO
		_ready = true
	else:
		var left := minf(dt, 0.1)
		while left > 0.0:
			var h := minf(left, 1.0 / 120.0)
			_vel += ((target - _pos) * SPRING * SPRING - _vel * 2.0 * SPRING) * h
			_vel = _vel.limit_length(MAX_SPEED)
			_pos += _vel * h
			left -= h
		_rot = _rot.slerp(turn, 1.0 - exp(-dt * 11.0))


	# Unik (własne klipy), powalenie, śmierć i siedzenie: ręka wraca do klipu.
	var own := 0.0 if player.is_dead or player.is_seated() or player.locomotion.is_evading() \
			or animator.current_priority >= CharacterAnimator.P_KNOCKDOWN else 1.0
	_k = move_toward(_k, own, dt / 0.14)

	var before: Array[Transform3D] = []
	for i in _bones:
		before.append(skel.get_bone_pose(i))
	_solve(skel, cam, player, frame, _pos, _rot)
	var w := smoothstep(0.0, 1.0, _k)
	for k in _bones.size():
		var x := before[k].interpolate_with(skel.get_bone_pose(_bones[k]), w)
		if _block > 0.0 and block != null and block.full_pose.has(_bones[k]):
			x = x.interpolate_with(block.full_pose[_bones[k]], _block)
		skel.set_bone_pose(_bones[k], x)


## Skala położeń jak w pozie bloku (FOV bazowy, proporcje okna).
static func _scale_xy(cam: Camera3D, player: PlayerController) -> Vector2:
	var k := tan(deg_to_rad(player.fpp_camera.base_fov) * 0.5) / tan(deg_to_rad(Block.REF_FOV_DEG) * 0.5)
	var view := cam.get_viewport().get_visible_rect().size
	var aspect := view.x / maxf(view.y, 1.0)
	return Vector2(clampf(k * minf(1.0, aspect / Block.REF_ASPECT), 0.6, 1.2), clampf(k, 0.7, 1.2))


static func _unscaled(cam: Camera3D, player: PlayerController, at: Vector3) -> Vector3:
	var s := _scale_xy(cam, player)
	return Vector3(at.x / s.x, at.y / s.y, at.z)


func _solve(skel: Skeleton3D, cam: Camera3D, player: PlayerController, frame: Transform3D, pos: Vector3,
		rot: Quaternion) -> void:
	var s := _scale_xy(cam, player)
	var shoulder := Block.FPP_SHOULDER_L
	var hand := Transform3D(frame.basis * Basis(rot), frame * Vector3(pos.x * s.x, pos.y * s.y, pos.z))
	Block.solve_arm(skel, "Left", frame * Vector3(shoulder.x * s.x, shoulder.y * s.y, shoulder.z), hand,
			frame.basis * POLE)
	for f in Block.FINGER_CHAINS.size():
		for seg in 3:
			_bend(skel, "Left" + Block.FINGER_CHAINS[f] + ["Proximal", "Intermediate", "Distal"][seg], float(CURLS[f][seg]))
	_bend(skel, "LeftThumbMetacarpal", 10.0)
	_bend(skel, "LeftThumbProximal", 18.0)
	_bend(skel, "LeftThumbDistal", 14.0)


static func _bend(skel: Skeleton3D, bone: String, deg: float) -> void:
	var i := skel.find_bone(bone)
	if i >= 0:
		skel.set_bone_pose_rotation(i, skel.get_bone_rest(i).basis.get_rotation_quaternion() * Quaternion(Vector3.RIGHT, deg_to_rad(deg)))
