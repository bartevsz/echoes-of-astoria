class_name TppArmSolver
extends RefCounted

## Ręce postaci oglądanej z zewnątrz (przeciwnik, okno postaci): anatomiczny układ barku, łokcia i nadgarstka
## dla zadanego chwytu broni (G1, 24.12). Wcześniej chwyt dobierany pod widok z oczu przesuwał bark nawet o 40 cm
## i ramię wchodziło w tułów. Tutaj:
## - bark zostaje przy klatce (obojczyk obraca się najwyżej o SHOULDER_MAX_M),
## - brak zasięgu nadrabia skręt i pochylenie tułowia, a dopiero resztę przesunięcie broni w stronę postaci,
## - łokieć wybierany tak, żeby ramię i przedramię omijały tułów (obrys z siatki stroju), a nadgarstek był prosty,
## - kości ręki dostają skręt zgodny z osią łokcia (bez „skręconego cukierka” na barku).
## Widok z oczu gracza tego nie używa.

const SHOULDER_MAX_M: float = 0.045
const REACH: float = 0.975
const YAW_MAX_DEG: float = 40.0
const YAW_FOLLOW: float = 0.7  # część kąta do środka obu dłoni, o którą tułów idzie za chwytem
const PITCH_MAX_DEG: float = 20.0
const WEAPON_SHIFT_MAX_M: float = 0.22
const MARGIN_M: float = 0.008
const WRIST_FREE_DEG: float = 48.0
const SWIVEL_RATE_DEG: float = 540.0  # na sekundę
const LEAN_RATE_DEG: float = 200.0  # na sekundę: tułów i przesunięcie broni nie przeskakują między klatkami
const SHIFT_RATE_M: float = 1.2
const UPPER_R: float = 0.050
const FORE_R: float = 0.042
const HAND_R: float = 0.036
const TORSO: Array[String] = ["Hips", "Spine", "Chest", "UpperChest"]
const Y0: float = 0.72
const DY: float = 0.03
const ROWS: int = 30  # do 1,62 m: także szyja i broda
const BINS: int = 24

static var _profiles: Dictionary = {}  # klucz siatek -> PackedFloat32Array(ROWS * BINS)

var skel: Skeleton3D = null
var swivel: Dictionary = {}
var weapon_shift: Vector3 = Vector3.ZERO  # ostatnie przesunięcie broni
var _yaw: float = 0.0
var _pitch: float = 0.0
var _profile: PackedFloat32Array = PackedFloat32Array()
var _bones: Dictionary = {}
var _torso_inv: Array[Transform3D] = []
var _torso_rest: Array[Vector3] = []
var _hinge: Dictionary = {}  # strona -> [oś łokcia w kości ramienia, w kości przedramienia]
var _anchor: Dictionary = {}
var _len: Dictionary = {}


func setup(p_skel: Skeleton3D) -> void:
	skel = p_skel
	for n in TORSO:
		_torso_rest.append(skel.get_bone_global_rest(b(n)).origin)
	for side: String in ["Right", "Left"]:
		var up := skel.get_bone_global_rest(b(side + "UpperArm"))
		var low := skel.get_bone_global_rest(b(side + "LowerArm"))
		var hand := skel.get_bone_global_rest(b(side + "Hand"))
		var n := (low.origin - up.origin).normalized().cross(Vector3.BACK).normalized()
		_hinge[side] = [(up.basis.inverse() * n).normalized(), (low.basis.inverse() * n).normalized()]
		_anchor[side] = skel.get_bone_global_rest(b("UpperChest")).affine_inverse() * up.origin
		_len[side] = Vector2(up.origin.distance_to(low.origin), low.origin.distance_to(hand.origin))


func b(n: String) -> int:
	if not _bones.has(n):
		_bones[n] = skel.find_bone(n)
	return _bones[n]


# --- obrys tułowia ------------------------------------------------------------------------------------

## Promień stroju wokół kręgosłupa w pozie spoczynkowej (wysokość × kąt), raz na siatkę.
func refresh_profile() -> void:
	var key := ""
	var meshes: Array[MeshInstance3D] = []
	for n in skel.get_children():
		var mi := n as MeshInstance3D
		if mi != null and mi.mesh != null and mi.skin != null:
			meshes.append(mi)
			key += str(mi.mesh.get_instance_id()) + "/"
	if not _profiles.has(key):
		_profiles[key] = _build_profile(meshes)
	_profile = _profiles[key]


func _build_profile(meshes: Array[MeshInstance3D]) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(ROWS * BINS)
	for mi in meshes:
		# Rola wiązania: 0 = pomijane (łydki), 1 = tułów, uda, szyja i głowa, 2 = ręka.
		var role := PackedInt32Array()
		for i in mi.skin.get_bind_count():
			var bone := String(mi.skin.get_bind_name(i))
			if bone.is_empty() and mi.skin.get_bind_bone(i) >= 0:
				bone = skel.get_bone_name(mi.skin.get_bind_bone(i))
			var r := 0
			if bone in TORSO or bone in ["Neck", "Head"] or bone.ends_with("UpperLeg"):
				r = 1
			elif bone.contains("Arm") or bone.contains("Hand") or bone.ends_with("Shoulder"):
				r = 2
			role.append(r)
		for s in mi.mesh.get_surface_count():
			var a := mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var bones: PackedInt32Array = a[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = a[Mesh.ARRAY_WEIGHTS]
			@warning_ignore("integer_division")
			var per := bones.size() / maxi(verts.size(), 1)
			for i in verts.size():
				var v := verts[i]
				var row := int((v.y - Y0) / DY)
				if row < 0 or row >= ROWS:
					continue
				var torso := 0.0
				var arm := 0.0
				for k in per:
					var w := weights[i * per + k]
					match role[bones[i * per + k]]:
						1: torso += w
						2: arm += w
				if torso < 0.6 or arm > 0.12:
					continue
				var c := _axis_z(v.y)
				var r := Vector2(v.x, v.z - c)
				var bin := posmod(int(roundf(r.angle() / TAU * BINS)), BINS)
				out[row * BINS + bin] = maxf(out[row * BINS + bin], r.length())
	# Dziury (kąt bez wierzchołków) z sąsiadów.
	for row in ROWS:
		for bin in BINS:
			if out[row * BINS + bin] <= 0.0:
				var best := 0.0
				for d in [1, 2]:
					best = maxf(best, minf(out[row * BINS + posmod(bin - d, BINS)], out[row * BINS + posmod(bin + d, BINS)]))
				out[row * BINS + bin] = best
	return out


## Oś tułowia w spoczynku lekko za kośćmi w pasie.
func _axis_z(y: float) -> float:
	return lerpf(-0.03, -0.02, clampf((y - 0.9) / 0.5, 0.0, 1.0)) + 0.03 * clampf((y - 1.42) / 0.1, 0.0, 1.0)


func begin_frame() -> void:
	_torso_inv.clear()
	for n in TORSO:
		_torso_inv.append(skel.get_bone_global_pose(b(n)).affine_inverse())


## [głębokość kuli o promieniu r pod powierzchnią stroju (ujemna = odstęp), kierunek wyjścia w przestrzeni szkieletu].
func depth(p: Vector3, r: float) -> float:
	var q := _to_rest(p)
	var row := (q.y - Y0) / DY - 0.5
	if row < -1.0 or row > ROWS - 0.5:
		return -1.0
	var d := Vector2(q.x, q.z - _axis_z(q.y))
	var a := fposmod(d.angle() / TAU * BINS, BINS)
	var i0 := int(a) % BINS
	var i1 := (i0 + 1) % BINS
	var row0 := clampi(int(row), 0, ROWS - 1) * BINS
	var row1 := clampi(int(row) + 1, 0, ROWS - 1) * BINS
	var f := a - floorf(a)
	var v := clampf(row - floorf(row), 0.0, 1.0)
	var edge := lerpf(lerpf(_profile[row0 + i0], _profile[row0 + i1], f), lerpf(_profile[row1 + i0], _profile[row1 + i1], f), v)
	return edge + r - d.length()


func _to_rest(p: Vector3) -> Vector3:
	var k := 0
	var q := Vector3.ZERO
	for i in range(3, -1, -1):
		q = _torso_inv[i] * p
		k = i
		if q.y >= 0.0:
			break
	return q + _torso_rest[k]


## Kierunek od osi tułowia na zewnątrz (poziomo względem klatki).
func outward(p: Vector3) -> Vector3:
	var chest := skel.get_bone_global_pose(b("Chest"))
	var q := chest.affine_inverse() * p
	var d := Vector3(q.x, 0.0, q.z + 0.02)
	return (chest.basis * (d.normalized() if d.length() > 0.01 else Vector3.BACK)).normalized()


# --- zasięg: tułów, potem broń ------------------------------------------------------------------------

func anchor(side: String) -> Vector3:
	return skel.get_bone_global_pose(b("UpperChest")) * (_anchor[side] as Vector3)


func arm_length(side: String) -> float:
	var l: Vector2 = _len[side]
	return l.x + l.y


## Skręt i pochylenie tułowia w stronę dłoni poza zasięgiem. targets: strona -> położenie nadgarstka.
func lean_to(targets: Dictionary, dt: float, at_once: bool) -> void:
	var yaw := 0.0
	var pitch := 0.0
	var spine := skel.get_bone_global_pose(b("Spine"))
	var origin := spine.origin
	var side_axis := (spine.basis * Vector3.RIGHT).normalized()
	if targets.size() > 1:  # oburącz: klatka obraca się za dłońmi, żeby ramię nie szło przez pierś
		var mid := Vector3.ZERO
		for side: String in targets:
			mid += ((targets[side] as Vector3) - origin) / targets.size()
		yaw = clampf(atan2(mid.x, maxf(mid.z, 0.2)) * YAW_FOLLOW, -deg_to_rad(YAW_MAX_DEG), deg_to_rad(YAW_MAX_DEG))
	for it in 3:
		for side: String in targets:
			var turn := Basis(Vector3.UP, yaw) * Basis(side_axis, pitch)
			var a := origin + turn * (anchor(side) - origin)
			var to := (targets[side] as Vector3) - a
			var need := to.length() - arm_length(side) * 0.93
			if need <= 0.0:
				continue
			var dir := to.normalized()
			var gy := Vector3.UP.cross(a - origin).dot(dir)
			var gp := side_axis.cross(a - origin).dot(dir)
			var g := gy * gy + gp * gp + 0.02
			yaw += need * gy / g
			pitch += need * gp / g
		yaw = clampf(yaw, -deg_to_rad(YAW_MAX_DEG), deg_to_rad(YAW_MAX_DEG))
		pitch = clampf(pitch, -deg_to_rad(4.0), deg_to_rad(PITCH_MAX_DEG))
	if not at_once:
		yaw = move_toward(_yaw, yaw, deg_to_rad(LEAN_RATE_DEG) * dt)
		pitch = move_toward(_pitch, pitch, deg_to_rad(LEAN_RATE_DEG) * dt)
	_yaw = yaw
	_pitch = pitch
	if absf(yaw) < 0.002 and absf(pitch) < 0.002:
		return
	var neck := b("Neck")
	var neck_basis := skel.get_bone_global_pose(neck).basis
	var last := Basis.IDENTITY
	for part: Array in [["Spine", 0.45], ["Chest", 1.0]]:
		var i := b(part[0])
		var t := skel.get_bone_global_pose(i)
		var full := Basis(Vector3.UP, yaw * float(part[1])) * Basis(side_axis, pitch * float(part[1]))
		t.basis = full * last.inverse() * t.basis
		skel.set_bone_global_pose(i, t)
		last = full
	var n := skel.get_bone_global_pose(neck)
	n.basis = neck_basis
	skel.set_bone_global_pose(neck, n)
	begin_frame()


## Bark dosięga w stronę celu (obojczyk), najwyżej SHOULDER_MAX_M.
func shoulder_at(side: String, target: Vector3) -> Vector3:
	var a := anchor(side)
	var to := target - a
	var need := to.length() - arm_length(side) * 0.93
	var give := clampf(need, 0.0, SHOULDER_MAX_M)
	# Ręka uniesiona wysoko: bark idzie w górę razem z nią.
	var up := clampf((target.y - a.y) / 0.35, 0.0, 1.0) * 0.02
	return a + (to.normalized() * give + Vector3.UP * up).limit_length(SHOULDER_MAX_M)


## O ile przesunąć broń, żeby obie dłonie sięgały i nie leżały w stroju. targets: strona -> Transform3D dłoni.
func weapon_offset(targets: Dictionary, dt: float, at_once: bool) -> Vector3:
	var want := weapon_step(targets, 4)
	weapon_shift = want if at_once else weapon_shift.move_toward(want, SHIFT_RATE_M * dt)
	weapon_shift += reach_fix(targets, weapon_shift)
	return weapon_shift


## Przesunięcie, po którym żaden chwyt nie zostaje poza zasięgiem ręki (puściłaby rękojeść).
func reach_fix(targets: Dictionary, shift: Vector3 = Vector3.ZERO) -> Vector3:
	var fix := Vector3.ZERO
	for it in 2:
		for side: String in targets:
			var p := (targets[side] as Transform3D).origin + shift + fix
			var a := shoulder_at(side, p)
			var over := (p - a).length() - arm_length(side) * 0.99
			if over > 0.0:
				fix -= (p - a).normalized() * over
	return fix


func weapon_step(targets: Dictionary, iterations: int) -> Vector3:
	var off := Vector3.ZERO
	for it in iterations:
		var step := Vector3.ZERO
		for side: String in targets:
			var h: Transform3D = targets[side]
			h.origin += off
			var p := h.origin
			var d := maxf(depth(p + h.basis * Vector3(0.0, 0.06, 0.012), HAND_R), depth(p, FORE_R)) + MARGIN_M
			if d > 0.0:
				step += outward(p) * d
			else:
				step += _arm_push(side, h)
			var a := shoulder_at(side, p)
			var over := (p - a).length() - arm_length(side) * REACH
			if over > 0.0:
				step -= (p - a).normalized() * over
		off = (off + step * 0.9).limit_length(WEAPON_SHIFT_MAX_M)
		if step.length() < 0.003:
			break
	return off


## Ręka przechodząca przez tułów mimo najlepszego ustawienia łokcia: o ile odsunąć dłoń.
func _arm_push(side: String, hand: Transform3D) -> Vector3:
	var a := shoulder_at(side, hand.origin)
	var best := INF
	var push := Vector3.ZERO
	for deg in [-30.0, 5.0, 40.0, 75.0]:
		var e := elbow(a, hand.origin, side, deg_to_rad(deg))
		var worst := 0.0
		var here := Vector3.ZERO
		# [punkt, promień, dźwignia: dłoń musi przejść dalej niż punkt bliżej barku]
		for k: Array in [[a.lerp(e, 0.65), UPPER_R, 2.6], [a.lerp(e, 0.95), UPPER_R, 1.9], [e.lerp(hand.origin, 0.45), FORE_R, 1.4]]:
			var d := depth(k[0], k[1]) + MARGIN_M
			if d > worst:
				worst = d
				here = outward(k[0]) * d * float(k[2])
		if worst < best:
			best = worst
			push = here
		if best <= 0.0:
			break
	return push


# --- ręka ---------------------------------------------------------------------------------------------

func elbow(a: Vector3, wrist: Vector3, side: String, angle: float) -> Vector3:
	var l: Vector2 = _len[side]
	var to := wrist - a
	var d := clampf(to.length(), absf(l.x - l.y) + 0.05, (l.x + l.y) * 0.9985)
	var n := to.normalized()
	var x := (l.x * l.x - l.y * l.y + d * d) / (2.0 * d)
	var h := sqrt(maxf(l.x * l.x - x * x, 0.0))
	var s := -1.0 if side == "Right" else 1.0
	# Naturalny łokieć: w dół, trochę na zewnątrz i do tyłu.
	var pole := skel.get_bone_global_pose(b("UpperChest")).basis * Vector3(0.45 * s, -1.0, -0.35)
	pole = (pole - n * pole.dot(n)).normalized()
	return a + n * x + pole.rotated(n, angle * -s) * h


## Skręt dłoni względem przedramienia od uścisku „jak do podania ręki” [rad], + = supinacja.
func forearm_twist(side: String, a: Vector3, e: Vector3, hand: Transform3D) -> float:
	var axis := (hand.origin - e).normalized()
	var n := (e - a).cross(hand.origin - e)
	if n.length() < 1e-5:
		return 0.0
	var i := b(side + "LowerArm")
	var low := _frame((_hinge[side] as Array)[1], n.normalized(), axis)
	var x0 := low * skel.get_bone_rest(b(side + "Hand")).basis.x
	var x1 := hand.basis.x
	x0 -= axis * x0.dot(axis)
	x1 -= axis * x1.dot(axis)
	if i < 0 or x0.length() < 0.05 or x1.length() < 0.05:
		return 0.0
	var phi := x0.normalized().signed_angle_to(x1.normalized(), axis) * (1.0 if side == "Right" else -1.0)
	return wrapf(phi - PI * 0.5, -PI, PI)


func cost(side: String, a: Vector3, hand: Transform3D, angle: float) -> float:
	var w := hand.origin
	var e := elbow(a, w, side, angle)
	var bend := (w - e).angle_to(hand.basis.y)
	var c := pow(bend / deg_to_rad(38.0), 2.0) + pow(maxf(0.0, bend - deg_to_rad(52.0)) / deg_to_rad(10.0), 2.0)
	c += pow(maxf(0.0, absf(forearm_twist(side, a, e, hand)) - deg_to_rad(80.0)) / deg_to_rad(25.0), 2.0)
	c += pow(angle / deg_to_rad(65.0), 2.0) * 0.6
	c += pow(maxf(0.0, e.y - a.y + 0.03) / 0.07, 2.0)
	# Łokieć nie wchodzi w poprzek klatki.
	var s := -1.0 if side == "Right" else 1.0
	c += pow(maxf(0.0, -(e.x - a.x) * s - 0.03) / 0.06, 2.0)
	for k: Array in [[a.lerp(e, 0.6), UPPER_R], [a.lerp(e, 0.95), UPPER_R], [e.lerp(w, 0.4), FORE_R], [e.lerp(w, 0.75), FORE_R]]:
		c += pow(maxf(0.0, depth(k[0], k[1]) + MARGIN_M) / 0.012, 2.0)
	return c


## Najniższy koszt z kilku ustawień łokcia (dobór chwytu drugiej dłoni).
func quick_cost(side: String, hand: Transform3D) -> float:
	var a := shoulder_at(side, hand.origin)
	var now := float(swivel.get(side, 0.0))
	return minf(cost(side, a, hand, now), minf(cost(side, a, hand, now + 0.5), cost(side, a, hand, now - 0.5)))


## Obrót dłoni potrzebny, żeby nadgarstek zgiął się najwyżej o WRIST_FREE_DEG.
func wrist_fix(side: String, hand: Transform3D) -> Quaternion:
	var a := shoulder_at(side, hand.origin)
	var e := elbow(a, hand.origin, side, float(swivel.get(side, 0.0)))
	var fore := (hand.origin - e).normalized()
	var y := hand.basis.y.normalized()
	var over := fore.angle_to(y) - deg_to_rad(WRIST_FREE_DEG)
	if over <= 0.0:
		return Quaternion.IDENTITY
	var axis := y.cross(fore)
	return Quaternion(axis.normalized(), over) if axis.length() > 1e-4 else Quaternion.IDENTITY


## Wolna dłoń (bez broni) wysunięta ze stroju i w zasięgu ręki.
func free_hand(side: String, hand: Transform3D) -> Transform3D:
	hand.origin += weapon_step({side: hand}, 3)
	return hand


## Układa rękę: bark, łokieć, przedramię i dłoń w układzie `hand` (przestrzeń szkieletu).
func place(side: String, hand: Transform3D, dt: float, at_once: bool) -> void:
	var a := shoulder_at(side, hand.origin)
	var best := 0.0
	var best_c := INF
	var now := float(swivel.get(side, 0.0))
	for k in range(-6, 8):
		var ang := deg_to_rad(15.0 * k)
		var c := cost(side, a, hand, ang) + (0.0 if at_once else pow((ang - now) / deg_to_rad(120.0), 2.0))
		if c < best_c:
			best_c = c
			best = ang
	for step in [6.0, 2.5]:
		for dir in [-1.0, 1.0]:
			var ang: float = best + deg_to_rad(step) * dir
			var c := cost(side, a, hand, ang) + (0.0 if at_once else pow((ang - now) / deg_to_rad(120.0), 2.0))
			if c < best_c:
				best_c = c
				best = ang
	if not at_once:
		best = now + clampf(best - now, -deg_to_rad(SWIVEL_RATE_DEG) * dt, deg_to_rad(SWIVEL_RATE_DEG) * dt)
	swivel[side] = best
	_apply(side, a, elbow(a, hand.origin, side, best), hand)


func _apply(side: String, a: Vector3, e: Vector3, hand: Transform3D) -> void:
	var sh := b(side + "Shoulder")
	var chest := skel.get_bone_global_pose(b("UpperChest"))
	var clav := chest * skel.get_bone_global_rest(b("UpperChest")).affine_inverse() * skel.get_bone_global_rest(sh)
	var from := clav * skel.get_bone_rest(b(side + "UpperArm")).origin - clav.origin
	var to := a - clav.origin
	clav.basis = Basis(Quaternion(from.normalized(), to.normalized())) * clav.basis
	clav.origin += to - to.normalized() * from.length()
	skel.set_bone_global_pose(sh, clav)
	var n := (e - a).cross(hand.origin - e)
	if n.length() < 1e-5:
		n = skel.get_bone_global_pose(b(side + "UpperArm")).basis * ((_hinge[side] as Array)[0] as Vector3)
	n = n.normalized()
	var up := skel.get_bone_global_pose(b(side + "UpperArm"))
	up.basis = _frame((_hinge[side] as Array)[0], n, (e - up.origin).normalized())
	skel.set_bone_global_pose(b(side + "UpperArm"), up)
	var low := skel.get_bone_global_pose(b(side + "LowerArm"))
	var axis := (hand.origin - low.origin).normalized()
	low.basis = _frame((_hinge[side] as Array)[1], n, axis)
	# Pół skrętu dłoni bierze przedramię.
	var x0 := low.basis * skel.get_bone_rest(b(side + "Hand")).basis.x
	var x1 := hand.basis.x
	x0 -= axis * x0.dot(axis)
	x1 -= axis * x1.dot(axis)
	if x0.length() > 0.1 and x1.length() > 0.1:
		var s := 1.0 if side == "Right" else -1.0
		# Skręt liczony od neutralnego (90°), żeby nie przeskakiwał o pełny obrót.
		var phi := wrapf(x0.normalized().signed_angle_to(x1.normalized(), axis) * s - PI * 0.5, -PI, PI) + PI * 0.5
		low.basis = Basis(axis, phi * s * 0.6) * low.basis
	skel.set_bone_global_pose(b(side + "LowerArm"), low)
	var h := skel.get_bone_global_pose(b(side + "Hand"))
	h.basis = hand.basis
	# Kość dłoni nie leży dokładnie na osi przedramienia: kilka milimetrów różnicy domykane, żeby chwyt był na rękojeści.
	if h.origin.distance_to(hand.origin) < 0.015:
		h.origin = hand.origin
	skel.set_bone_global_pose(b(side + "Hand"), h)


## Obrót, w którym oś Y kości idzie wzdłuż `y`, a jej oś zgięcia `hinge_local` leży na `n`.
static func _frame(hinge_local: Vector3, n: Vector3, y: Vector3) -> Basis:
	var local_y := Vector3.UP
	var lz := (hinge_local - local_y * hinge_local.dot(local_y)).normalized()
	var wz := (n - y * n.dot(y)).normalized()
	var from := Basis(local_y.cross(lz), local_y, lz)
	var to := Basis(y.cross(wz), y, wz)
	return to * from.transposed()
