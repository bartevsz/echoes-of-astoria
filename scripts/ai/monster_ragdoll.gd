extends RefCounted

## Ragdoll potwora: start przy śmierci (pchnięcie w kierunku ciosu), czekanie na spoczynek, przepisanie pozy
## ciał fizycznych do kości i wyłączenie symulacji (trup zostaje w tej pozie bez kosztu fizyki). Długości kości
## nie zmieniają się: do kości trafiają obroty, przesunięcie dostaje tylko miednica. Liczby: data/monsters.json ->
## ragdoll. Używane przez preload (ArenaMonster).

const RagdollBuilder := preload("res://scripts/animation/ragdoll_builder.gd")
const ROOT_BONE := "Pelvis"

var skeleton: Skeleton3D = null
var sim: PhysicalBoneSimulator3D = null
var simulating: bool = false
## Poza po spoczynku zapisana w kościach (do następnego reset()).
var frozen: bool = false
var time: float = 0.0
var _calm: float = 0.0
var _cfg: Dictionary = {}


func _init(skel: Skeleton3D, cfg: Dictionary) -> void:
	skeleton = skel
	_cfg = cfg


func _f(key: String, fallback: float) -> float:
	return float(_cfg.get(key, fallback))


func _build() -> void:
	var table: Array = []
	for row: Array in _cfg.get("bones", []):
		var def := row.duplicate()
		if def[1] is Array:
			def[1] = Vector3(def[1][0], def[1][1], def[1][2])
		table.append(def)
	sim = RagdollBuilder.build(skeleton, table, true, _f("friction", 1.0), _f("linear_damp", 0.4), _f("angular_damp", 3.0))


func bodies() -> Array[PhysicalBone3D]:
	var out: Array[PhysicalBone3D] = []
	if sim != null:
		for c in sim.get_children():
			if c is PhysicalBone3D:
				out.append(c)
	return out


## `dir`: poziomy kierunek ciosu (świat). Zwraca false, gdy nie ma czego symulować.
func start(dir: Vector3, heavy: bool) -> bool:
	if skeleton == null or not skeleton.is_inside_tree():
		return false
	if sim == null:
		_build()
	if sim.get_child_count() == 0:
		return false
	sim.active = true
	sim.physical_bones_start_simulation()
	var push := dir * _f("push_heavy" if heavy else "push_light", 3.6 if heavy else 1.8) + Vector3.UP * _f("lift", 0.4)
	var share: Dictionary = {}
	for row: Array in _cfg.get("bones", []):
		share[String(row[0])] = float(row[5])
	for b in bodies():
		b.apply_central_impulse(push * float(share.get(String(b.bone_name), 0.0)) * b.mass)
	simulating = true
	frozen = false
	time = 0.0
	_calm = 0.0
	return true


## Co klatkę fizyki. true = w tej klatce ciało się ułożyło (trzeba wywołać freeze()).
func tick(delta: float) -> bool:
	if not simulating:
		return false
	time += delta
	var calm := true
	for b in bodies():
		if b.linear_velocity.length() > _f("rest_linear", 0.12) or b.angular_velocity.length() > _f("rest_angular", 0.6):
			calm = false
			break
	_calm = _calm + delta if calm else 0.0
	return time >= _f("max_sec", 5.0) or (time >= _f("min_sec", 0.6) and _calm >= _f("rest_sec", 0.4))


## Globalne położenie kości z ciała fizycznego.
func bone_world(b: PhysicalBone3D) -> Transform3D:
	return b.global_transform * b.body_offset.affine_inverse()


## O ile trzeba unieść ciało, żeby żadna kość nie została pod podłożem (promień z góry, warstwa świata).
func _sunk_depth() -> float:
	var space := skeleton.get_world_3d().direct_space_state
	var lift := 0.0
	for b in bodies():
		var at := b.global_position
		var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.6, at + Vector3.DOWN * 0.1, 1)
		var hit := space.intersect_ray(q)
		if not hit.is_empty() and (hit["normal"] as Vector3).y > 0.5:
			lift = maxf(lift, (hit["position"] as Vector3).y + 0.02 - at.y)
	return lift


## Spoczynek: `move_owner` może przesunąć właściciela pod ciało (dostaje pozycję miednicy), potem poza trafia do
## kości względem nowego położenia szkieletu, więc nic nie przeskakuje.
func freeze(move_owner: Callable) -> void:
	if not simulating:
		return
	var lift := _sunk_depth()
	var targets: Dictionary = {}
	for b in bodies():
		var t := bone_world(b)
		t.origin.y += lift
		targets[skeleton.find_bone(String(b.bone_name))] = t
	sim.physical_bones_stop_simulation()
	sim.active = false
	simulating = false
	frozen = true
	var root_i := skeleton.find_bone(ROOT_BONE)
	if targets.has(root_i):
		move_owner.call((targets[root_i] as Transform3D).origin)
	var to_local := skeleton.global_transform.affine_inverse()
	var global: Array[Transform3D] = []
	global.resize(skeleton.get_bone_count())
	for i in skeleton.get_bone_count():  # rodzice mają mniejsze numery niż dzieci
		var up := skeleton.get_bone_parent(i)
		var parent := Transform3D.IDENTITY if up < 0 else global[up]
		if targets.has(i):
			var want: Transform3D = to_local * (targets[i] as Transform3D)
			var local := parent.affine_inverse() * want
			skeleton.set_bone_pose_rotation(i, local.basis.orthonormalized().get_rotation_quaternion())
			if i == root_i:
				skeleton.set_bone_pose_position(i, local.origin)
		global[i] = parent * skeleton.get_bone_pose(i)


## Powrót pod animację (ponowne użycie potwora).
func reset() -> void:
	if sim != null and simulating:
		sim.physical_bones_stop_simulation()
		sim.active = false
	simulating = false
	frozen = false
	time = 0.0
	skeleton.reset_bone_poses()
