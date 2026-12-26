extends Node3D

## Kamera rozmowy (dwie osoby) po jednej stronie osi (reguła 180°). Kompozycja w polu 5:3 na środku ekranu:
## twarz mówiącego na linii złotego podziału, po stronie przeciwnej do tej, w którą patrzy; oczy na 0,382
## wysokości obrazu nad oknem dialogu (liczone z rzutowania). Podstawowy plan od pasa w górę; znad ramienia na
## otwarcie; zbliżenie tylko, gdy plan jest zasłonięty. Test zasłonięcia: kolizje świata, grunt, inne postacie
## (nie mogą też wchodzić w połowie w kadr). Głębia ostrości śledzi oczy mówiącego. Ma własne CameraAttributes
## (kopia atrybutów świata), więc świat i kamera gracza zostają nietknięte.
## Parametry: data/quests/*.json → camera (TODO(blocker: B277)).

## Plan od pasa w górę i zbliżenie zapasowe. Kąt = odchylenie kamery od osi twarzy mówiącego, zawsze po
## stronie osi rozmowy (twarz w trzech czwartych: oboje oczu i usta); kolejność = preferencja (kaptur lubi
## mniejszy kąt), odległość od oczu mówiącego.
const Gfx := preload("res://scripts/settings/graphics_settings.gd")
const ANGLES := [24.0, 21.0, 28.0, 32.0, 35.0]
const MID := [1.6, 1.75, 1.5, 1.95]
const CLOSE := [1.25, 1.1]
## Zakres kąta twarzy, poza którym ujęcie (także znad ramienia) odpada.
const FACE_MIN: float = 20.0
const FACE_MAX: float = 35.0
## Postacie dalej niż tyle od kamery są na tyle małe i rozmyte, że mogą zostać w tle.
const CROWD_RANGE: float = 60.0
## Znad ramienia: [za słuchaczem, w bok, w górę] od oczu słuchacza.
const OTS := [[0.6, 0.85, 0.08], [0.7, 1.0, 0.1], [0.5, 0.75, 0.1], [0.9, 1.15, 0.14]]
const FIELD_ASPECT: float = 5.0 / 3.0
const GOLDEN: float = 0.618
## Ramię słuchacza zajmuje najwyżej tyle szerokości pola 5:3.
const SHOULDER_MAX: float = 0.22
const WORLD_MASK: int = 1
## Warstwa renderowania rozmówców: doświetlenie twarzy trafia tylko w nich (bez plam na świecie).
const FILL_LAYER: int = 1 << 19

var camera: Camera3D = null
var cfg: Dictionary = {}
## Callable() -> Vector3: oczy osoby (id -> Callable).
var eyes: Dictionary = {}
## Callable() -> Vector3: poziomy kierunek twarzy osoby (id -> Callable).
var faces: Dictionary = {}
## Uczestnicy rozmowy (id -> węzeł): słuchacz znika z planu, żeby nie zostawała z niego ucięta dłoń.
var actors: Dictionary = {}
## Callable(x, z) -> float: wysokość gruntu.
var ground: Callable = Callable()
## Węzły (stopy), które mogą zasłonić kadr, i RID-y pomijane w promieniach.
var blockers: Array[Node3D] = []
var exclude: Array[RID] = []

## Strona osi liczona dla pierwszego uczestnika `_first` jako mówcy.
var side: float = 1.0
var _first: StringName = &""
## Górna krawędź okna dialogu (część wysokości ekranu).
var window_top: float = 0.72
var shot_kind: StringName = &""
var shot_clear: bool = false
## Po cięciu kadr jeszcze chwilę dociąga oczy (poza postaci ustala się po zmianie klipu).
var _settle: float = 0.0
var speaker: StringName = &""
var listener: StringName = &""

var _attr: CameraAttributesPractical = null
var _previous: Camera3D = null
var _focus_from: Vector3 = Vector3.ZERO
var _focus_t: float = 1.0
var _focus_point: Vector3 = Vector3.ZERO
var _quality_set: bool = false
var _fill: OmniLight3D = null
var _lit: Array[VisualInstance3D] = []
## Ukryte na czas rozmowy postacie postronne i (do następnego cięcia) słuchacz: siatka -> jej warstwy.
var _crowd: Dictionary = {}
var _crowd_nodes: Array[Node3D] = []
var _listener_meshes: Dictionary = {}
## Numer wybranego kandydata (0 = pierwszy; wyższy = zapasowy).
var shot_index: int = 0


func _init() -> void:
	name = "DialogueCamera"
	camera = Camera3D.new()
	camera.name = "Kamera"
	camera.near = 0.08
	camera.far = 1200.0
	add_child(camera)
	_fill = OmniLight3D.new()
	_fill.name = "Doswietlenie"
	_fill.light_color = Color(1.0, 0.91, 0.82)
	_fill.light_specular = 0.1
	_fill.light_volumetric_fog_energy = 0.0
	_fill.omni_range = 2.4
	_fill.omni_attenuation = 1.0
	_fill.shadow_enabled = false
	_fill.light_cull_mask = FILL_LAYER
	_fill.visible = false
	add_child(_fill)
	process_priority = 20  # po animacji postaci


## Atrybuty świata (ekspozycja) + DOF; oryginału nie zmienia.
func begin(world_attributes: CameraAttributes, a: StringName, b: StringName, landmark: Vector3 = Vector3.INF) -> void:
	_previous = get_viewport().get_camera_3d()
	_attr = world_attributes.duplicate() as CameraAttributesPractical if world_attributes is CameraAttributesPractical else CameraAttributesPractical.new()
	_attr.dof_blur_far_enabled = true
	_attr.dof_blur_amount = float(cfg.get("blur_amount", 0.08))
	_attr.dof_blur_far_transition = float(cfg.get("far_transition", 1.6))
	_attr.dof_blur_near_transition = float(cfg.get("near_transition", 0.55))
	camera.attributes = _attr
	_set_quality(true)
	_first = a
	side = float(evaluate(eyes[a].call(), eyes[b].call(), landmark)["side"])
	_fill.light_energy = float(cfg.get("fill_energy", 0.6))
	speaker = &""
	shot_kind = &""
	camera.make_current()


func end() -> void:
	if camera.current and _previous != null and is_instance_valid(_previous):
		_previous.make_current()
	camera.attributes = null
	_attr = null
	_fill.visible = false
	_show(_listener_meshes)
	_show(_crowd)
	_crowd_nodes.clear()
	for mesh in _lit:
		if is_instance_valid(mesh):
			mesh.layers &= ~FILL_LAYER
	_lit.clear()
	speaker = &""
	_set_quality(false)


func is_active() -> bool:
	return _attr != null


func focus_distance() -> float:
	return (_focus_point - camera.global_position).dot(-camera.global_basis.z)


func focus_progress() -> float:
	return _focus_t


func _set_quality(high: bool) -> void:
	if high == _quality_set:
		return
	_quality_set = high
	var base := "rendering/camera/depth_of_field/depth_of_field_"
	var profile: Dictionary = Gfx.dof_quality()
	var shape: int = RenderingServer.DOF_BOKEH_CIRCLE if high else int(profile["ksztalt"])
	var quality: int = RenderingServer.DOF_BLUR_QUALITY_HIGH if high else int(profile["jakosc"])
	var jitter := true if high else bool(ProjectSettings.get_setting_with_override(base + "use_jitter"))
	RenderingServer.camera_attributes_set_dof_blur_bokeh_shape(shape)
	RenderingServer.camera_attributes_set_dof_blur_quality(quality, jitter)


## Kadr dla nowego mówcy. opening = otwarcie rozmowy (spróbuj znad ramienia).
func frame(who: StringName, other: StringName, opening: bool) -> void:
	var previous_focus := _focus_point
	var changed := who != speaker
	var first := speaker == &""
	speaker = who
	listener = other
	var s: Vector3 = eyes[who].call()
	var l: Vector3 = eyes[other].call()
	_show(_listener_meshes)
	var shot := choose(s, l, side_for(who), opening, faces[who].call())
	shot_kind = shot["kind"]
	shot_clear = shot["clear"]
	shot_index = int(shot["index"])
	camera.fov = float(shot["fov"])
	camera.global_transform = Transform3D(shot["basis"], shot["pos"])
	_settle = 0.35
	if changed:
		_focus_from = s if first else previous_focus
		_focus_t = 1.0 if first else 0.0
	_apply_focus(s)
	_place_fill(s)
	if shot_kind != &"ots" and actors.has(other):
		_hide(actors[other], _listener_meshes)
	_sweep()


## Siatki postaci znikają razem z cieniem (warstwy, nie visible — tym zarządzają rezydenci).
func _hide(node: Node3D, store: Dictionary) -> void:
	for n: Node in node.find_children("*", "VisualInstance3D", true, false):
		var mesh := n as VisualInstance3D
		if mesh.layers != 0:
			store[mesh] = mesh.layers
			mesh.layers = 0


func _show(store: Dictionary) -> void:
	for mesh: Variant in store:
		if is_instance_valid(mesh):
			(mesh as VisualInstance3D).layers = store[mesh]
	store.clear()


## Ostateczność: kto mimo doboru ujęcia wchodzi w kadr (także przechodząc w trakcie), znika do końca rozmowy.
func _sweep() -> void:
	var shot := {"pos": camera.global_position, "basis": camera.global_basis, "fov": camera.fov}
	for other in blockers:
		if is_instance_valid(other) and other.is_visible_in_tree() and not _crowd_nodes.has(other) and in_view(shot, other):
			_crowd_nodes.append(other)
			_hide(other, _crowd)


## Czy choć kawałek postaci (z zapasem na ruch i gesty) trafia w cały obraz.
func in_view(shot: Dictionary, other: Node3D) -> bool:
	var feet := other.global_position
	if feet.distance_to(shot["pos"]) > CROWD_RANGE:
		return false
	var right: Vector3 = (shot["basis"] as Basis).x
	var aspect := _aspect()
	for height: float in [0.05, 0.5, 1.0, 1.4, 1.9]:
		for lateral: float in [-0.7, -0.35, 0.0, 0.35, 0.7]:
			var q := project(shot, feet + Vector3.UP * height + right * lateral, aspect)
			if q.z > 0.05 and q.x > -0.05 and q.x < 1.05 and q.y > -0.1 and q.y < 1.1:
				return true
	return false


## Postacie biorące udział w rozmowie (tylko ich siatki łapią doświetlenie).
func light_characters(characters: Array) -> void:
	for node: Node3D in characters:
		for n: Node in node.find_children("*", "MeshInstance3D", true, false):
			var mesh := n as VisualInstance3D
			if mesh.layers & FILL_LAYER == 0:
				mesh.layers |= FILL_LAYER
				_lit.append(mesh)


## Miękkie światło od strony obiektywu, trochę z góry — tyle, żeby oczy były czytelne pod słońce.
func _place_fill(eye: Vector3) -> void:
	var to_cam := (camera.global_position - eye).normalized()
	_fill.global_position = eye + to_cam * 0.75 + Vector3.UP * 0.18
	_fill.visible = true


## {"pos", "basis", "fov", "kind", "index", "clear", "intrusions"} po stronie `on_side`. face = kierunek twarzy
## mówiącego (poziomy).
func choose(s: Vector3, l: Vector3, on_side: float, opening: bool, face: Vector3) -> Dictionary:
	if opening:
		for i in OTS.size():
			var shot := candidate(s, l, on_side, &"ots", i, face)
			var angle := face_angle(shot["pos"], s, face)
			if angle >= FACE_MIN and angle <= FACE_MAX and is_clear(shot["pos"], s, l) and shoulder(shot, l) <= SHOULDER_MAX and intrusions(shot, s) == 0:
				shot["clear"] = true
				return shot
	var best := {}
	var fewest := 1000
	for kind: StringName in [&"mid", &"close"]:
		for i in (MID.size() if kind == &"mid" else CLOSE.size()) * ANGLES.size():
			var shot := candidate(s, l, on_side, kind, i, face)
			if not is_clear(shot["pos"], s, l):
				continue
			# Obcy w połowie kadru liczy się mocniej niż widoczny w całości obok mówiącego.
			var n := intrusions(shot, s) * 10 + bystanders(shot, s)
			if n < fewest:
				fewest = n
				best = shot
				best["clear"] = true
				best["intrusions"] = floori(n * 0.1)
			if n == 0:
				return best
		if not best.is_empty():
			return best
	return candidate(s, l, on_side, &"mid", 0, face)


## Poziomy kąt (°) między kierunkiem twarzy a kierunkiem do kamery.
func face_angle(pos: Vector3, s: Vector3, face: Vector3) -> float:
	return rad_to_deg(absf(Vector2(face.x, face.z).angle_to(Vector2(pos.x - s.x, pos.z - s.z))))


func candidate(s: Vector3, l: Vector3, on_side: float, kind: StringName, index: int, face: Vector3) -> Dictionary:
	var axis := Vector3(s.x - l.x, 0.0, s.z - l.z).normalized()
	var normal := axis.cross(Vector3.UP) * on_side
	var pos: Vector3
	var fov: float
	if kind == &"ots":
		var c: Array = OTS[index]
		pos = l - axis * float(c[0]) + normal * float(c[1]) + Vector3.UP * float(c[2])
		fov = float(cfg.get("ots_fov", 36.0))
	else:
		var distances: Array = MID if kind == &"mid" else CLOSE
		var a := deg_to_rad(float(ANGLES[index % ANGLES.size()]))
		var turned := face.rotated(Vector3.UP, a)
		if turned.dot(normal) < face.rotated(Vector3.UP, -a).dot(normal):
			turned = face.rotated(Vector3.UP, -a)
		pos = s + turned * float(distances[floori(float(index) / ANGLES.size())])
		fov = float(cfg.get("mid_fov" if kind == &"mid" else "cu_fov", 34.0))
	return {"pos": pos, "basis": compose(pos, s, l, fov), "fov": fov, "kind": kind, "index": index, "clear": false, "intrusions": 0}


func _aspect() -> float:
	var size := get_viewport().get_visible_rect().size
	return size.x / maxf(size.y, 1.0)


## Miejsce twarzy w polu 5:3: (u, v) w częściach szerokości pola i wysokości ekranu.
func face_target(pos: Vector3, s: Vector3, l: Vector3) -> Vector2:
	var right := (s - pos).cross(Vector3.UP)
	var faces_left := (l - s).dot(right) < 0.0
	return Vector2(GOLDEN if faces_left else 1.0 - GOLDEN, (1.0 - GOLDEN) * window_top)


## Orientacja bez przechyłu, przy której oczy `s` rzutują się w face_target (dokładnie, bez iteracji).
func compose(pos: Vector3, s: Vector3, l: Vector3, fov: float) -> Basis:
	var t := tan(deg_to_rad(fov * 0.5))
	var target := face_target(pos, s, l)
	var field := minf(_aspect(), FIELD_ASPECT)
	var ray := Vector3((target.x - 0.5) * 2.0 * field * t, (0.5 - target.y) * 2.0 * t, -1.0).normalized()
	var to := (s - pos).normalized()
	var reach := Vector2(ray.y, ray.z).length()
	var pitch := asin(clampf(to.y / reach, -1.0, 1.0)) - atan2(ray.y, -ray.z)
	var tilted := Basis(Vector3.RIGHT, pitch) * ray
	var yaw := atan2(to.x, to.z) - atan2(tilted.x, tilted.z)
	return Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)


## Punkt świata w kadrze kandydata: x w polu o proporcji `field` (0..1), y od góry (0..1), z = głębia.
func project(shot: Dictionary, p: Vector3, field: float) -> Vector3:
	var local: Vector3 = (shot["basis"] as Basis).transposed() * (p - (shot["pos"] as Vector3))
	var depth := -local.z
	var t := tan(deg_to_rad(float(shot["fov"]) * 0.5)) * maxf(depth, 0.05)
	return Vector3(local.x / t / (2.0 * field) + 0.5, 0.5 - local.y / t * 0.5, depth)


## Jak głęboko ramię słuchacza wchodzi w pole 5:3 od swojej krawędzi.
func shoulder(shot: Dictionary, l: Vector3) -> float:
	var field := minf(_aspect(), FIELD_ASPECT)
	var right: Vector3 = (shot["basis"] as Basis).x
	var lo := 10.0
	var hi := -10.0
	var centre := 0.0
	for offset: Vector3 in [Vector3.ZERO, right * 0.22 + Vector3.DOWN * 0.27, -right * 0.22 + Vector3.DOWN * 0.27]:
		var q := project(shot, l + offset, field)
		lo = minf(lo, q.x)
		hi = maxf(hi, q.x)
		centre += q.x / 3.0
	return hi if centre < 0.5 else 1.0 - lo


## Liczba innych postaci, które weszłyby w kadr w połowie albo przed mówiącym.
func intrusions(shot: Dictionary, s: Vector3) -> int:
	var aspect := _aspect()
	var speaker_depth := project(shot, s, aspect).z
	var right: Vector3 = (shot["basis"] as Basis).x
	var count := 0
	for other in blockers:
		if not is_instance_valid(other) or not other.is_visible_in_tree() or _crowd_nodes.has(other):
			continue
		var inside := 0
		var near := false
		var total := 0
		for height: float in [0.9, 1.3, 1.65]:
			for lateral: float in [-0.3, 0.3]:
				var q := project(shot, other.global_position + Vector3.UP * height + right * lateral, aspect)
				if q.z <= 0.1 or q.z > speaker_depth + 2.0:
					continue
				total += 1
				if q.x > 0.0 and q.x < 1.0 and q.y > 0.0 and q.y < window_top:
					inside += 1
					near = near or q.z < speaker_depth - 0.3
		if inside > 0 and (inside < total or near):
			count += 1
	return count


## Inne postacie widoczne w całości w pobliżu mówiącego (dozwolone, ale gorsze).
func bystanders(shot: Dictionary, s: Vector3) -> int:
	var count := 0
	for other in blockers:
		if not is_instance_valid(other) or not other.is_visible_in_tree() or _crowd_nodes.has(other):
			continue
		var q := project(shot, other.global_position + Vector3.UP * 1.5, _aspect())
		if q.z > 0.1 and q.x > 0.0 and q.x < 1.0 and q.y > 0.0 and q.y < window_top and other.global_position.distance_to(s) < 5.0:
			count += 1
	return count


## Ocena ustawienia pary i lepsza strona osi. landmark (np. studnia) ma być widoczny za pierwszym rozmówcą.
func evaluate(pa: Vector3, pb: Vector3, landmark: Vector3) -> Dictionary:
	var best := {"side": 1.0, "score": -INF}
	for s: float in [1.0, -1.0]:
		var score := 0.0
		# Ta sama półpłaszczyzna to dla drugiego mówcy przeciwny znak (oś odwrócona).
		for pair: Array in [[pa, pb, s], [pb, pa, -s]]:
			var toward: Vector3 = (pair[1] as Vector3) - (pair[0] as Vector3)
			var shot := choose(pair[0], pair[1], pair[2], false, Vector3(toward.x, 0.0, toward.z).normalized())
			if shot["clear"]:
				score += 100.0 - float(shot["intrusions"]) * 40.0 - float(shot["index"]) - float(bystanders(shot, pair[0])) * 25.0
				if shot["kind"] == &"close":
					score -= 50.0
			if pair[0] == pa and landmark.is_finite():
				var q := project(shot, landmark, _aspect())
				var face := project(shot, pair[0], _aspect())
				if q.x > 0.05 and q.x < 0.95 and q.y > 0.0 and q.y < window_top and q.z > face.z and absf(q.x - face.x) > 0.12:
					score += 150.0 if q.x < face.x else 100.0  # jak na wzorze: studnia po lewej
		if score > float(best["score"]):
			best = {"side": s, "score": score}
	return best


## Widać oczy i brodę mówiącego, obiektyw nie tkwi w ścianie ani pod ziemią, nikt nie stoi na linii.
func is_clear(pos: Vector3, s: Vector3, l: Vector3) -> bool:
	if ground.is_valid() and pos.y < float(ground.call(pos.x, pos.z)) + 0.25:
		return false
	var space := get_world_3d().direct_space_state
	for target: Vector3 in [s, s - Vector3.UP * 0.2]:
		var q := PhysicsRayQueryParameters3D.create(pos, target, WORLD_MASK, exclude)
		q.hit_from_inside = true
		if not space.intersect_ray(q).is_empty():
			return false
	var ball := SphereShape3D.new()
	ball.radius = 0.14
	var sq := PhysicsShapeQueryParameters3D.new()
	sq.shape = ball
	sq.transform = Transform3D(Basis.IDENTITY, pos)
	sq.collision_mask = WORLD_MASK
	sq.exclude = exclude
	if not space.intersect_shape(sq, 1).is_empty():
		return false
	# Głowa słuchacza nie może przykryć twarzy mówiącego.
	if Geometry3D.get_closest_point_to_segment(l, pos, s).distance_to(l) < 0.2:
		return false
	for other in blockers:
		if not is_instance_valid(other) or not other.is_visible_in_tree() or _crowd_nodes.has(other):
			continue
		var feet := other.global_position
		var pts := Geometry3D.get_closest_points_between_segments(pos, s, feet, feet + Vector3.UP * 1.75)
		if pts[0].distance_to(pts[1]) < 0.34:
			return false
	return true


## Znak strony dla danego mówcy (normalna osi odwraca się razem z kierunkiem rozmowy).
func side_for(who: StringName) -> float:
	return side if who == _first else -side


func _apply_focus(eye: Vector3) -> void:
	var k := smoothstep(0.0, 1.0, _focus_t)
	_focus_point = _focus_from.lerp(eye, k)
	var d := maxf(focus_distance(), 0.3)
	_attr.dof_blur_far_distance = d + float(cfg.get("far_margin", 0.42))
	var near := d - float(cfg.get("near_margin", 0.32))
	_attr.dof_blur_near_enabled = near > 0.15
	_attr.dof_blur_near_distance = maxf(near, 0.15)


func _process(delta: float) -> void:
	if _attr == null or speaker == &"":
		return
	_focus_t = minf(1.0, _focus_t + delta / maxf(float(cfg.get("refocus_sec", 0.4)), 0.01))
	var eye: Vector3 = eyes[speaker].call()
	if _settle > 0.0:
		_settle -= delta
		camera.global_basis = compose(camera.global_position, eye, eyes[listener].call(), camera.fov)
	_apply_focus(eye)
	_place_fill(eye)
	_sweep()
