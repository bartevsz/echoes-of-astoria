class_name FarmGen
extends RefCounted

## Generatory pól i gospodarstwa (czyszczą tylko własne kontenery: „Pola” i „Gospodarstwo”). Plan: FarmLayout.

const DIR := "res://assets/models/farm/"
const ROW_SPACING_M: float = 1.5
const LAMP_SPACING_M: float = 17.0
const MAX_LAMPS: int = 14


## Wysokość terenu dokładnie jak w kolizji: dwuliniowo z węzłów siatki (get_height między węzłami na zboczu odbiega).
static func surface_y(t3d: Node3D, data: WorldMapData, x: float, z: float) -> float:
	var g := WorldMapData.world_to_grid(x, z)
	var i := floorf(g.x)
	var j := floorf(g.y)
	var h: Array[float] = []
	for o: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1), Vector2(1, 1)]:
		var w := Vector2(WorldMapData.ORIGIN, WorldMapData.ORIGIN) + (Vector2(i, j) + o) * WorldMapData.STEP
		h.append(WorldMapGen.ground(t3d, data, w.x, w.y))
	return lerpf(lerpf(h[0], h[1], g.x - i), lerpf(h[2], h[3], g.x - i), g.y - j)


## Uprawy (CropPlot) wprost na terenie; zaorane działki to sama ziemia z mapy kontrolnej. Zwraca liczbę kęp.
static func generate_fields(root: Node3D, t3d: Node3D, data: WorldMapData) -> int:
	var cont := WorldMapGen.container(root, "Pola")
	var farm := data.farm
	var total := 0
	# [rozstaw rzędów, rozstaw w rzędzie, rozrzut]
	var spacing := {"wheat": [0.55, 0.42, 0.13], "sprouts": [0.8, 0.34, 0.04], "corn": [0.9, 0.5, 0.09]}
	for idx in range(farm.seeds.size()):
		var s: Dictionary = farm.seeds[idx]
		if not spacing.has(s["kind"]):
			continue
		var sp: Array = spacing[s["kind"]]
		var center: Vector2 = s["pos"]
		var dir := Vector2.from_angle(s["angle"])
		var perp := Vector2(-dir.y, dir.x)
		var rng := RandomNumberGenerator.new()
		rng.seed = FarmLayout.SEED + 100 + idx
		var points := PackedVector3Array()
		var scales := PackedFloat32Array()
		var v := -18.0
		while v <= 18.0:
			var u := -18.0
			while u <= 18.0:
				var p := center + dir * (u + rng.randf_range(-1.0, 1.0) * float(sp[2])) + perp * (v + rng.randf_range(-1.0, 1.0) * float(sp[2]))
				u += float(sp[1])
				var density := farm.crop_density(p, idx)
				if density <= 0.0 or rng.randf() > density or data.slope_deg(p.x, p.y) > 17.0:  # nie na zboczach
					continue
				points.append(Vector3(p.x, surface_y(t3d, data, p.x, p.y), p.y))
				scales.append(lerpf(0.62, 1.0, density) * rng.randf_range(0.88, 1.12))
			v += float(sp[0])
		if points.size() < 6:
			continue
		var origin := Vector3.ZERO
		for q: Vector3 in points:
			origin += q
		origin /= float(points.size())
		for i in range(points.size()):
			points[i] -= origin
		var plot := CropPlot.new()
		plot.name = "Dzialka_%02d_%s" % [idx, s["kind"]]
		plot.kind = s["kind"]
		plot.plants = points
		plot.scales = scales
		plot.position = origin
		cont.add_child(plot)
		plot.owner = root
		total += points.size()
	return total


static func _put(parent: Node3D, root: Node3D, model: String, pos: Vector3, yaw: float, node_name: String,
		basis_override: Variant = null) -> Node3D:
	var n := (load(DIR + model + ".glb") as PackedScene).instantiate() as Node3D
	n.name = node_name
	n.transform = Transform3D(basis_override if basis_override != null else Basis(Vector3.UP, yaw), pos)
	parent.add_child(n)
	n.owner = root
	return n


static func _group(cont: Node3D, root: Node3D, group_name: String) -> Node3D:
	var g := Node3D.new()
	g.name = group_name
	cont.add_child(g)
	g.owner = root
	return g


static func _light(parent: Node3D, root: Node3D, pos: Vector3, energy: float, light_range: float) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.name = "Swiatlo"
	l.position = pos
	l.light_color = Color(1.0, 0.68, 0.32)
	l.light_energy = energy
	l.omni_range = light_range
	l.omni_attenuation = 1.3
	l.shadow_enabled = false
	l.distance_fade_enabled = true
	l.distance_fade_begin = 60.0
	l.distance_fade_length = 20.0
	parent.add_child(l)
	l.owner = root
	return l


## Segment płotu / muru o długości 2 m między punktami a i b, przylegający do terenu.
static func _segment(parent: Node3D, root: Node3D, t3d: Node3D, data: WorldMapData, model: String, a: Vector2, b: Vector2,
		node_name: String) -> void:
	if data.slope_deg((a.x + b.x) * 0.5, (a.y + b.y) * 0.5) > 20.0:
		return  # płot ani mur nie wspina się na grzbiety
	var pa := Vector3(a.x, WorldMapGen.ground(t3d, data, a.x, a.y), a.y)
	var pb := Vector3(b.x, WorldMapGen.ground(t3d, data, b.x, b.y), b.y)
	var x := (pb - pa).normalized()
	var z := x.cross(Vector3.UP).normalized()
	_put(parent, root, model, (pa + pb) * 0.5 - Vector3(0, 0.04, 0), 0.0, node_name, Basis(x, z.cross(x).normalized(), z))


static func _borders(cont: Node3D, root: Node3D, t3d: Node3D, data: WorldMapData, rng: RandomNumberGenerator) -> Array[Vector2]:
	var farm := data.farm
	var fences := _group(cont, root, "Ploty")
	var walls := _group(cont, root, "Mury")
	var used: Array[Vector2] = []
	for i in range(farm.seeds.size()):
		for j in range(i + 1, farm.seeds.size()):
			var si: Vector2 = farm.seeds[i]["pos"]
			var sj: Vector2 = farm.seeds[j]["pos"]
			if si.distance_to(sj) > 32.0 or farm.seeds[i]["comp"] != farm.seeds[j]["comp"]:
				continue
			var mid := (si + sj) * 0.5
			var nrm := (sj - si).normalized()
			var tng := Vector2(-nrm.y, nrm.x)
			for side: float in [-1.0, 1.0]:
				var roll := rng.randf()
				var kind := "fence" if roll < 0.6 else ("stone_wall" if roll < 0.9 else "")
				if kind.is_empty():
					continue
				var gap_at := rng.randi_range(0, 4)
				for k in range(-12, 13):
					var c := mid + tng * (float(k) * 2.0) + nrm * side * FarmLayout.BORDER_OFFSET_M
					var n := farm.nearest(c)
					var mine := i if side < 0.0 else j
					var other := j if side < 0.0 else i
					if n["a"] != mine or n["b"] != other or float(n["third"]) < 1.6 or posmod(k, 6) == gap_at:
						continue
					var e0 := c - tng
					var e1 := c + tng
					if not (farm.in_farmland(c) and farm.in_farmland(e0) and farm.in_farmland(e1)):
						continue
					if minf(farm.road_distance(c), minf(farm.road_distance(e0), farm.road_distance(e1))) < 2.4:
						continue
					_segment(walls if kind == "stone_wall" else fences, root, t3d, data, kind, e0, e1, "%s_%d" % [kind, used.size()])
					used.append(c)
	# płoty wzdłuż dróg biegnących przez pola (po obu stronach, z przerwami na wejścia)
	for r in range(farm.roads.size()):
		var pts: PackedVector2Array = farm.roads[r]
		var acc := 0.0
		var count := 0
		for p in range(pts.size() - 1):
			var seg := pts[p + 1] - pts[p]
			acc += seg.length()
			if acc < 2.05:
				continue
			acc = 0.0
			count += 1
			var t := seg.normalized()
			for side: float in [-1.0, 1.0]:
				var c := pts[p] + Vector2(-t.y, t.x) * side * 2.1
				if count % 5 == (2 if side < 0.0 else 4) or not farm.in_farmland(c - t) or not farm.in_farmland(c + t):
					continue
				if farm.road_distance(c) < 1.9 or float(farm.nearest(c)["border"]) < 3.4:
					continue
				var clear := true
				for u: Vector2 in used:
					if u.distance_to(c) < 1.9:
						clear = false
						break
				if clear:
					_segment(fences, root, t3d, data, "fence", c - t, c + t, "fence_droga_%d" % used.size())
					used.append(c)
	return used


## Wolne miejsce na rekwizyt w pobliżu punktu (poza uprawą, drogą, płotami, rzeką i innymi rekwizytami).
static func _free_spot(data: WorldMapData, anchor: Vector2, clearance: float, used: Array[Vector2]) -> Vector2:
	var farm := data.farm
	for i in range(400):
		var p := anchor + Vector2.from_angle(float(i) * 2.4) * (0.5 * sqrt(float(i)))
		if absf(p.x) > 95.0 or absf(p.y) > 95.0 or FarmLayout.pad_distance(p) < clearance or farm.road_distance(p) < 1.3 + clearance:
			continue
		if data.river_distance_exact(p.x, p.y) < 4.0 + clearance or farm.raw_slope_deg(p) > 12.0:
			continue
		if WorldMapData.mask_at(data.masks["forest"], p.x, p.y) or WorldMapData.mask_at(data.masks["rocks"], p.x, p.y):
			continue
		var ok := true
		for o: Vector2 in [Vector2.ZERO, Vector2(clearance, 0), Vector2(-clearance, 0), Vector2(0, clearance), Vector2(0, -clearance)]:
			if farm.plot_at(p + o) >= 0:
				ok = false
		for u: Vector2 in used:
			if u.distance_to(p) < clearance + 1.3:
				ok = false
				break
		if ok:
			used.append(p)
			return p
	push_warning("FarmGen: brak wolnego miejsca przy %s" % anchor)
	return Vector2.INF


static func _props(cont: Node3D, root: Node3D, t3d: Node3D, data: WorldMapData, rng: RandomNumberGenerator,
		used: Array[Vector2]) -> void:
	var farm := data.farm
	var g := _group(cont, root, "Sprzety")
	var y_at := func(p: Vector2) -> float: return WorldMapGen.ground(t3d, data, p.x, p.y)
	# [model, kotwica, odstęp]
	var list: Array = [
		["dead_tree_crows", Vector2(-20, -18), 1.2], ["dead_tree_crows", Vector2(-41, -24), 1.2],
		["dead_tree_bare", Vector2(-10, -44), 1.2], ["dead_tree_crows", Vector2(5, -46), 1.2],
		["dead_tree_bare", Vector2(-50, -6), 1.2], ["dead_tree_crows", Vector2(-68, 30), 1.2],
		["dead_tree_bare", Vector2(-84, 70), 1.2], ["dead_tree_bare", Vector2(-34, 12), 1.2],
		["cart", Vector2(-12, -20), 1.4], ["cart", Vector2(-70, 14), 1.4],
		["plough", Vector2(-24, -30), 1.2], ["plough", Vector2(-80, 44), 1.2],
		["wheelbarrow", Vector2(-35, -12), 0.9], ["wheelbarrow", Vector2(-14, -55), 0.9],
		["haystack", Vector2(-11, -17), 1.2], ["haystack", Vector2(-12.5, -14), 1.2], ["haystack", Vector2(-32, -48), 1.2],
		["haystack", Vector2(-22, 3), 1.2], ["haystack", Vector2(-58, -20), 1.2], ["haystack", Vector2(-66, 62), 1.2],
		["haystack", Vector2(-90, 30), 1.2],
		["sheaf", Vector2(-14, -23), 0.5], ["sheaf", Vector2(-15.5, -21), 0.5], ["sheaf", Vector2(-36, -23), 0.5],
		["sheaf", Vector2(-26, -12), 0.5], ["sheaf", Vector2(-46, -28), 0.5], ["sheaf", Vector2(-74, 58), 0.5],
		["sheaf", Vector2(-68, 74), 0.5], ["sheaf", Vector2(-82, 22), 0.5],
	]
	var n := 0
	for e: Array in list:
		var p := _free_spot(data, e[1], e[2], used)
		if p == Vector2.INF:
			continue
		_put(g, root, e[0], Vector3(p.x, y_at.call(p), p.y), rng.randf() * TAU, "%s_%d" % [e[0], n])
		n += 1
	# strachy na wróble: na środku zaoranych działek najbliżej kotwic
	var k := 0
	for anchor: Vector2 in [Vector2(-22, -28), Vector2(-75, 45)]:
		var best := Vector2.INF
		for i in range(farm.seeds.size()):
			var c: Vector2 = farm.seeds[i]["pos"]
			if farm.seeds[i]["kind"] in ["ploughed", "sprouts"] and farm.plot_at(c) == i and farm.plot_at(c + Vector2(1.5, 0)) == i and farm.plot_at(c - Vector2(1.5, 0)) == i and c.distance_to(anchor) < best.distance_to(anchor):
				best = c
		if best == Vector2.INF:
			best = _free_spot(data, anchor, 0.8, used)
		if best == Vector2.INF:
			continue
		var sc := _put(g, root, "scarecrow", Vector3(best.x, y_at.call(best), best.y), 1.35 + float(k), "scarecrow_%d" % k)
		var lamp := Node3D.new()
		lamp.name = "Latarenka_%d" % k
		lamp.transform = sc.transform
		g.add_child(lamp)
		lamp.owner = root
		_light(lamp, root, Vector3(0.86, 1.24, 0.14), 1.2, 5.0)
		used.append(best)
		k += 1
	# latarnie przy drogach
	var lamps := _group(cont, root, "Latarnie")
	var count := 0
	for r: int in [0, 2, 1, 3, 5, 4]:
		var pts: PackedVector2Array = farm.roads[r]
		var acc := LAMP_SPACING_M * 0.6
		var side := 1.0
		for i in range(pts.size() - 1):
			var seg := pts[i + 1] - pts[i]
			acc += seg.length()
			if acc < LAMP_SPACING_M or count >= MAX_LAMPS:
				continue
			var t := seg.normalized()
			var p := pts[i] + Vector2(-t.y, t.x) * side * 1.75
			var clear := data.slope_deg(p.x, p.y) < 22.0 and farm.road_distance(p) > 1.55 and FarmLayout.pad_distance(p) > 0.5 and data.river_distance_exact(p.x, p.y) > 4.0
			for u: Vector2 in used:
				if u.distance_to(p) < 1.2:
					clear = false
			if not clear:
				continue
			acc = 0.0
			side = -side
			used.append(p)
			# ramię latarni (+X modelu) skierowane nad drogę
			var to_road := (pts[i] - p).normalized()
			var post := _put(lamps, root, "lantern_post", Vector3(p.x, y_at.call(p), p.y), atan2(-to_road.y, to_road.x), "latarnia_%d" % count)
			var light := Node3D.new()
			light.name = "Blask_%d" % count
			light.transform = post.transform
			lamps.add_child(light)
			light.owner = root
			_light(light, root, Vector3(0.42, 1.86, 0.12), 1.7, 7.0)
			count += 1


static func _buildings(cont: Node3D, root: Node3D, t3d: Node3D, data: WorldMapData, rng: RandomNumberGenerator) -> void:
	var b := _group(cont, root, "Budynki")
	var base := func(pad: Dictionary) -> Vector3:
		var p: Vector2 = pad["pos"]
		return Vector3(p.x, WorldMapGen.ground(t3d, data, p.x, p.y), p.y)
	# wiatrak (przód na wschód, ku polom)
	var mill := _group(b, root, "Wiatrak")
	mill.position = base.call(FarmLayout.WINDMILL)
	mill.rotation.y = atan2(1.0, -0.45)
	_put(mill, root, "windmill", Vector3.ZERO, 0.0, "Wieza")
	var sails := Node3D.new()
	sails.name = "Smigla"
	sails.set_script(load("res://scripts/world/windmill_sails.gd"))
	sails.position = Vector3(0.0, 7.45, 2.95)
	mill.add_child(sails)
	sails.owner = root
	_put(sails, root, "windmill_sails", Vector3.ZERO, 0.0, "Model")
	# zagroda: chałupa frontem na południe, płot z bramą od drogi
	var home := _group(b, root, "Zagroda")
	home.position = base.call(FarmLayout.FARM)
	_put(home, root, "farmhouse", Vector3(0.0, 0.0, -2.0), 0.0, "Chalupa")
	for x: float in [-2.6, 2.6]:
		_light(home, root, Vector3(x, 1.9, 1.9), 1.3, 6.0).name = "Okno_%s" % ("L" if x < 0.0 else "P")
	var n := 0
	for i in range(8):  # boki 16 x 14 m
		var x := -7.0 + float(i) * 2.0
		_put(home, root, "fence", Vector3(x, -0.04, -7.0), 0.0, "plot_%d" % n)
		n += 1
		if absf(x) > 1.5:  # brama 4 m
			_put(home, root, "fence", Vector3(x, -0.04, 7.0), 0.0, "plot_%d" % n)
			n += 1
	for i in range(7):
		var z := -6.0 + float(i) * 2.0
		for x: float in [-8.0, 8.0]:
			_put(home, root, "fence", Vector3(x, -0.04, z), PI * 0.5, "plot_%d" % n)
			n += 1
	_put(home, root, "haystack", Vector3(5.6, 0.0, 3.6), 0.4, "stog")
	_put(home, root, "wheelbarrow", Vector3(-5.4, 0.0, 3.2), 2.4, "taczka")
	# cmentarzyk z kapliczką, wejście od południa
	var yard := _group(b, root, "Cmentarz")
	yard.position = base.call(FarmLayout.GRAVEYARD)
	n = 0
	for i in range(4):
		var u := -3.0 + float(i) * 2.0
		_put(yard, root, "iron_fence", Vector3(u, -0.03, -4.0), 0.0, "krata_%d" % n)
		_put(yard, root, "iron_fence", Vector3(-4.0, -0.03, u), PI * 0.5, "krata_%d" % (n + 1))
		_put(yard, root, "iron_fence", Vector3(4.0, -0.03, u), PI * 0.5, "krata_%d" % (n + 2))
		n += 3
	for x: float in [-3.0, 3.0]:  # brama 4 m
		_put(yard, root, "iron_fence", Vector3(x, -0.03, 4.0), 0.0, "krata_%d" % n)
		n += 1
	_put(yard, root, "shrine", Vector3(0.0, 0.0, -2.9), 0.0, "Kapliczka")
	_light(yard, root, Vector3(0.0, 1.1, -2.6), 0.9, 4.0)
	n = 0
	for x: float in [-2.6, -1.3, 1.3, 2.6]:
		for z: float in [-1.2, 0.9, 2.8]:
			if rng.randf() < 0.2:
				continue
			_put(yard, root, "headstone_%d" % rng.randi_range(0, 2), Vector3(x + rng.randf_range(-0.2, 0.2), -0.02, z + rng.randf_range(-0.2, 0.2)),
					rng.randf_range(-0.12, 0.12), "nagrobek_%d" % n)
			n += 1


## Płoty, mury, budowle i sprzęty. Zwraca liczbę postawionych modeli.
static func generate_farm(root: Node3D, t3d: Node3D, data: WorldMapData) -> int:
	var cont := WorldMapGen.container(root, "Gospodarstwo")
	var rng := RandomNumberGenerator.new()
	rng.seed = FarmLayout.SEED + 1
	var used := _borders(cont, root, t3d, data, rng)
	_buildings(cont, root, t3d, data, rng)
	_props(cont, root, t3d, data, rng, used)
	var n := 0
	for g in cont.get_children():
		n += g.get_child_count()
	return n
