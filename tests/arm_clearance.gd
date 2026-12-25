extends RefCounted

## Pomiar odstępu rąk i broni od tułowia na prawdziwej siatce postaci (gracz albo przeciwnik) — narzędzie
## testów i arkuszy (G1: „ręce wchodzą w tułów”). Siatkę tułowia skinuje na CPU w bieżącej pozie szkieletu.
## Czy punkt jest w środku, rozstrzyga liczba nawinięć siatki w pozie spoczynkowej (sam zwrot normalnej
## najbliższego wierzchołka mylił się na podszewkach i paskach). Ramię, przedramię, dłoń i broń sprawdza jako kapsuły o promieniach zmierzonych z siatki rąk.
## Głębokość > 0 = powierzchnia kapsuły jest pod powierzchnią tułowia [m].

const ARM: Array[String] = ["Shoulder", "UpperArm", "LowerArm", "Hand", "Thumb", "Index", "Middle", "Ring", "Little"]
const LEG_LOW: Array[String] = ["LowerLeg", "Foot", "Toes"]
const REACH_M: float = 0.16  # dalsze wierzchołki nie decydują o styku

var skel: Skeleton3D = null
var animator: CharacterAnimator = null
var radii: Dictionary = {}  # kość -> promień kapsuły
var _binds: Array = []  # [kość, poza wiązania]
var _v: PackedVector3Array = PackedVector3Array()
var _n: PackedVector3Array = PackedVector3Array()
var _b: PackedInt32Array = PackedInt32Array()
var _w: PackedFloat32Array = PackedFloat32Array()
const CELL_M: float = 0.012
var _cols: Dictionary = {}  # kolumna (x, y) siatki -> [[z, zwrot], …] przecięcia z trójkątami tułowia
var _pv: PackedVector3Array = PackedVector3Array()
var _xf: Array[Transform3D] = []


func setup(anim: CharacterAnimator) -> void:
	animator = anim
	skel = anim.skeleton
	var dist: Dictionary = {}
	for node in skel.get_children():
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or mi.skin == null:
			continue
		var base := _binds.size()
		var names: Array[String] = []
		for i in mi.skin.get_bind_count():
			var bone := String(mi.skin.get_bind_name(i))
			var idx := skel.find_bone(bone) if not bone.is_empty() else mi.skin.get_bind_bone(i)
			names.append(skel.get_bone_name(idx) if idx >= 0 else "")
			_binds.append([maxi(idx, 0), mi.skin.get_bind_pose(i)])
		for s in mi.mesh.get_surface_count():
			var a := mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var normals: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
			var bones: PackedInt32Array = a[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = a[Mesh.ARRAY_WEIGHTS]
			var per := bones.size() / verts.size()
			var seen := {}
			var torso := PackedByteArray()
			torso.resize(verts.size())
			for i in verts.size():
				var arm_w := 0.0
				var skip := false
				var top := 0
				for k in per:
					if weights[i * per + k] > weights[i * per + top]:
						top = k
					var nm := names[bones[i * per + k]]
					if weights[i * per + k] > 0.02 and _has(nm, ARM):
						arm_w += weights[i * per + k]
				var main := names[bones[i * per + top]]
				if _has(main, ARM):
					for part in ["UpperArm", "LowerArm", "Hand"]:
						if main.ends_with(part):
							var p: Vector3 = (_binds[base + bones[i * per + top]][1] as Transform3D) * verts[i]
							var len := _bone_len(main)
							if p.y > len * 0.2 and p.y < len * 0.95:
								(dist.get_or_add(main, []) as Array).append(Vector2(p.x, p.z).length())
					skip = true
				if skip or arm_w > 0.1 or main.is_empty() or main in ["Head", "Neck", "Jaw"] or _has(main, LEG_LOW):
					continue
				torso[i] = 1
				var key := (verts[i] * 500.0).round()
				if seen.has(key):
					continue
				seen[key] = true
				_v.append(verts[i])
				_n.append(normals[i])
				var order: Array = range(per)
				order.sort_custom(func(x: int, y: int) -> bool: return weights[i * per + x] > weights[i * per + y])
				for k in 4:
					_b.append(base + bones[i * per + int(order[k])])
					_w.append(weights[i * per + int(order[k])])
			var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX] if a[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(verts.size()))
			for t in range(0, idx.size(), 3):
				if torso[idx[t]] + torso[idx[t + 1]] + torso[idx[t + 2]] >= 2:
					_add_triangle(verts[idx[t]], verts[idx[t + 1]], verts[idx[t + 2]])
	_keep_outer()
	for bone: String in dist:
		var list: Array = dist[bone]
		list.sort()
		radii[bone] = float(list[list.size() / 2])


func _add_triangle(a: Vector3, b: Vector3, c: Vector3) -> void:
	var area := (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
	if absf(area) < 1e-9:
		return
	for ix in range(ceili(minf(a.x, minf(b.x, c.x)) / CELL_M), floori(maxf(a.x, maxf(b.x, c.x)) / CELL_M) + 1):
		for iy in range(ceili(minf(a.y, minf(b.y, c.y)) / CELL_M), floori(maxf(a.y, maxf(b.y, c.y)) / CELL_M) + 1):
			var x := ix * CELL_M + 1e-5
			var y := iy * CELL_M + 1e-5
			var v := ((x - a.x) * (c.y - a.y) - (y - a.y) * (c.x - a.x)) / area
			var w := ((b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x)) / area
			if v < 0.0 or w < 0.0 or v + w > 1.0:
				continue
			(_cols.get_or_add(Vector2i(ix, iy), []) as Array).append(Vector2(a.z + (b.z - a.z) * v + (c.z - a.z) * w, signf(area)))


## Czy punkt pozy spoczynkowej leży wewnątrz tułowia (przecięcia przed i za punktem muszą się zgadzać:
## otwarte brzegi szat nie liczą się jako wnętrze).
func inside_rest(p: Vector3) -> bool:
	var front := 0.0
	var back := 0.0
	for hit: Vector2 in _cols.get(Vector2i(roundi(p.x / CELL_M), roundi(p.y / CELL_M)), []):
		if hit.x > p.z:
			front += hit.y
		else:
			back -= hit.y
	return absf(front) >= 1.0 and absf(back) >= 1.0 and signf(front) == signf(back)


## Zostają tylko wierzchołki powierzchni zewnętrznej: podszewka i warstwa pod pancerzem zaniżałyby głębokość.
func _keep_outer() -> void:
	var v := PackedVector3Array()
	var b := PackedInt32Array()
	var w := PackedFloat32Array()
	for i in _v.size():
		if inside_rest(_v[i] + _n[i].normalized() * 0.012) and inside_rest(_v[i] - _n[i].normalized() * 0.012):
			continue
		v.append(_v[i])
		b.append_array(_b.slice(i * 4, i * 4 + 4))
		w.append_array(_w.slice(i * 4, i * 4 + 4))
	_v = v
	_b = b
	_w = w


static func _has(name: String, parts: Array[String]) -> bool:
	for p in parts:
		if name.contains(p):
			return true
	return false


func _bone_len(name: String) -> float:
	if name.ends_with("Hand"):
		return 0.1
	var child := name.replace("UpperArm", "LowerArm") if name.ends_with("UpperArm") else name.replace("LowerArm", "Hand")
	return skel.get_bone_rest(skel.find_bone(child)).origin.length()


func vertex_count() -> int:
	return _v.size()


## Skinuje tułów w bieżącej pozie szkieletu (raz na klatkę).
func update() -> void:
	_xf.clear()
	for b: Array in _binds:
		_xf.append(skel.get_bone_global_pose(int(b[0])) * (b[1] as Transform3D))
	_pv.resize(_v.size())
	for i in _v.size():
		var p := Vector3.ZERO
		for k in 4:
			var w := _w[i * 4 + k]
			if w > 0.01:
				p += (_xf[_b[i * 4 + k]] * _v[i]) * w
		_pv[i] = p


## Odległość ze znakiem punktu (przestrzeń szkieletu) od powierzchni tułowia; ujemna = wewnątrz.
func signed_distance(p: Vector3) -> float:
	var best := REACH_M * REACH_M
	var at := -1
	for i in _pv.size():
		var d := p.distance_squared_to(_pv[i])
		if d < best:
			best = d
			at = i
	if at < 0:
		return REACH_M
	# Punkt przeniesiony do pozy spoczynkowej razem z najbliższym wierzchołkiem.
	var m := Transform3D(Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO), Vector3.ZERO)
	for k in 4:
		var w := _w[at * 4 + k]
		if w > 0.01:
			var t := _xf[_b[at * 4 + k]]
			m.basis.x += t.basis.x * w
			m.basis.y += t.basis.y * w
			m.basis.z += t.basis.z * w
	var rest := _v[at] + m.basis.inverse() * (p - _pv[at])
	return -sqrt(best) if inside_rest(rest) else sqrt(best)


func bone_at(name: String) -> Vector3:
	return skel.get_bone_global_pose(skel.find_bone(name)).origin


## Największe wejście w tułów [m] dla części ręki i broni: {upper_R, fore_R, hand_R, …, weapon}.
func measure(weapon_too: bool = true) -> Dictionary:
	update()
	var out: Dictionary = {}
	for side: String in ["Right", "Left"]:
		var s := side.left(1)
		var a := bone_at(side + "UpperArm")
		var b := bone_at(side + "LowerArm")
		var hand := skel.get_bone_global_pose(skel.find_bone(side + "Hand"))
		var c := hand.origin
		out["upper_" + s] = _depth([a.lerp(b, 0.55), a.lerp(b, 0.75), a.lerp(b, 0.95)], float(radii.get(side + "UpperArm", 0.045)))
		out["fore_" + s] = _depth([b.lerp(c, 0.2), b.lerp(c, 0.45), b.lerp(c, 0.7), b.lerp(c, 0.95)], float(radii.get(side + "LowerArm", 0.04)))
		out["hand_" + s] = _depth([hand * Vector3(0.0, 0.04, 0.005), hand * Vector3(0.0, 0.085, 0.015)], float(radii.get(side + "Hand", 0.03)))
	if weapon_too:
		var pts := weapon_points()
		if not pts.is_empty():
			out["weapon"] = _depth(pts, 0.006)
	return out


func _depth(points: Array, radius: float) -> float:
	var worst := -1.0
	for p: Vector3 in points:
		worst = maxf(worst, radius - signed_distance(p))
	return worst


## Punkty osi broni od głowicy do czubka (przestrzeń szkieletu), bez części trzymanej w dłoni.
func weapon_points() -> Array:
	var to := skel.global_transform.affine_inverse()
	for c in animator.get_right_hand_socket().get_children():
		var h := c as Node3D
		if h == null or not h.visible or h.get_child_count() == 0 or not String(h.name).contains("Weapon"):
			continue
		var model := h.get_child(0) as Node3D
		var lo := Vector3.INF
		var hi := -Vector3.INF
		for mi: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
			var x := model.global_transform.affine_inverse() * mi.global_transform
			for k in 8:
				var q := x * mi.get_aabb().get_endpoint(k)
				lo = lo.min(q)
				hi = hi.max(q)
		var out: Array = []
		for i in 13:
			var y := lerpf(lo.y, hi.y, i / 12.0)
			out.append(to * (model.global_transform * Vector3(0.0, y, 0.0)))
		return out
	return []


## Kąty [°] i przesunięcia [m]: nadgarstek (zgięcie całkowite), łokieć (0 = prosty), odsunięcie barku od
## miejsca spoczynkowego względem górnej klatki.
func joints(side: String) -> Dictionary:
	var hand := skel.get_bone_global_pose(skel.find_bone(side + "Hand"))
	var a := bone_at(side + "UpperArm")
	var b := bone_at(side + "LowerArm")
	var fore := (hand.origin - b).normalized()
	var chest := skel.find_bone("UpperChest")
	var rest := skel.get_bone_global_rest(chest).affine_inverse() * skel.get_bone_global_rest(skel.find_bone(side + "UpperArm")).origin
	var now := skel.get_bone_global_pose(chest).affine_inverse() * a
	return {
		"wrist": rad_to_deg(fore.angle_to(hand.basis.y.normalized())),
		"elbow": rad_to_deg((b - a).normalized().angle_to(fore)),
		"shoulder": now.distance_to(rest),
	}
