class_name SkeletonIKUtil
extends RefCounted

## Wspólne liczenie łańcucha dwóch kości (ramię, noga) dla modyfikatorów szkieletu.


## Obraca kość tak, żeby jej dziecko (child) leżało w stronę punktu at. Zerowa długość = bez zmian.
static func aim_bone(skel: Skeleton3D, bone: int, child: int, at: Vector3) -> void:
	var t := skel.get_bone_global_pose(bone)
	var from := (skel.get_bone_global_pose(child).origin - t.origin).normalized()
	var to := (at - t.origin).normalized()
	if from.length_squared() < 0.5 or to.length_squared() < 0.5:
		return
	t.basis = Basis(Quaternion(from, to)) * t.basis
	skel.set_bone_global_pose(bone, t)


## Staw środkowy łańcucha a → target (długości l1, l2) po stronie pole, obrócony o swivel_deg wokół linii.
## slack_min / slack_max: zapas od pełnego złożenia i pełnego wyprostu [m].
static func middle_joint(a: Vector3, target: Vector3, l1: float, l2: float, pole: Vector3, swivel_deg: float = 0.0,
		slack_min: float = 0.001, slack_max: float = 0.001) -> Vector3:
	var to := target - a
	var d := clampf(to.length(), absf(l1 - l2) + slack_min, l1 + l2 - slack_max)
	var n := to.normalized()
	var x := (l1 * l1 - l2 * l2 + d * d) / (2.0 * d)
	var h := sqrt(maxf(l1 * l1 - x * x, 0.0))
	var side := (pole - n * pole.dot(n)).normalized()
	if swivel_deg != 0.0 and n.length_squared() > 0.5:
		side = side.rotated(n, deg_to_rad(swivel_deg))
	return a + n * x + side * h


## Cały łańcuch: koniec (dłoń, stopa) dokładnie w układzie goal.
static func solve(skel: Skeleton3D, upper: int, lower: int, end: int, goal: Transform3D, pole: Vector3,
		slack_max: float = 0.001) -> void:
	var a := skel.get_bone_global_pose(upper).origin
	var b := skel.get_bone_global_pose(lower).origin
	var c := skel.get_bone_global_pose(end).origin
	aim_bone(skel, upper, lower, middle_joint(a, goal.origin, a.distance_to(b), b.distance_to(c), pole, 0.0, 0.001, slack_max))
	aim_bone(skel, lower, end, goal.origin)
	var e := skel.get_bone_global_pose(end)
	e.basis = goal.basis
	skel.set_bone_global_pose(end, e)
