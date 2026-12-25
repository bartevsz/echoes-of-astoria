@tool
class_name CastleDoors
extends Node3D

## Zarządca przejść zamku: z data/world/castle_build.json i castle_doors.glb buduje wszystkie skrzydła (CastleDoor),
## dźwignię brony, wspólną podpowiedź i obsługę klawisza F. Skrzydła powstają przy wczytaniu sceny (także w edytorze,
## jako podgląd bez zapisu), więc po przebudowie modeli nie trzeba ich odświeżać w scenie.
## TODO(blocker: B250): w projekcie nie ma nagrań drzwi, łańcucha ani tarcia kamienia; przejścia są nieme.

const BUILD := "res://data/world/castle_build.json"
const LEAVES := "res://assets/models/castle/castle_doors.glb"
const SHELF := "res://assets/models/castle/props/bookshelf.glb"
const WARDROBE := "res://assets/models/castle/props/wardrobe.glb"

const USE_RANGE: float = 2.3
const SECRET_RANGE: float = 1.3
const VIEW_DOT: float = 0.72
const LEAF_VISIBLE_M: float = 60.0
## Kołowrót w izbie mechanizmu i dźwignia w przejeździe bramy (Godot).
const WINCH_AT := Vector3(31.6, 9.0, 4.4)
const LEVER_AT := Vector3(32.55, 1.25, 6.36)
const LEVER_RANGE: float = 2.5
## Przejścia otwierane zawsze w jedną stronę (względem osi `os`): brama na dziedziniec, bo w przejeździe zasłoniłaby
## wejścia do wartowni; krata bloku cel do izby strażników, bo w korytarzu zasłoniłaby celę 1; koszary na dziedziniec, bo w środku skrzydło odcięłoby drogę do prycz.
const FIXED_SIDE := {"brama_dziedziniec": -1, "loch_korytarz": -1, "koszary": -1}

## Wszystkie przejścia po id.
var doors: Dictionary = {}
## Skrzydła, których modelu jeszcze nie ma.
var missing: Array[String] = []
var player: PlayerController = null
var target: CastleDoor = null

var _prompt: Label = null
var _lever: Node3D = null


func _ready() -> void:
	build()
	if Engine.is_editor_hint():
		set_process(false)
		return
	_build_prompt()


## Godot = (x, z, -y) układu planu.
static func to_godot(p: Array) -> Vector3:
	return Vector3(float(p[0]), float(p[2]) if p.size() > 2 else 0.0, -float(p[1]))


func build() -> void:
	for c in get_children():
		c.free()
	doors.clear()
	missing.clear()
	_lever = null
	if not FileAccess.file_exists(BUILD):
		return
	var data := JSON.parse_string(FileAccess.get_file_as_string(BUILD)) as Dictionary
	var meshes := _leaf_meshes()
	for row: Dictionary in data.get("drzwi", []):
		_build_door(row, meshes)
	_build_lever()


static func _leaf_meshes() -> Dictionary:
	var out := {}
	if not ResourceLoader.exists(LEAVES):
		return out
	var src := (load(LEAVES) as PackedScene).instantiate()
	for n: Node in src.find_children("*", "MeshInstance3D", true, false):
		out[String(n.name)] = (n as MeshInstance3D).mesh
	src.free()
	return out


func _build_door(row: Dictionary, meshes: Dictionary) -> void:
	var door := CastleDoor.new()
	door.id = String(row["id"])
	door.name = "Przejscie_" + door.id.replace("-", "m")
	door.kind = String(row["rodzaj"])
	door.secret = bool(row["sekret"])
	door.width = float(row["szer"])
	door.height = float(row["wys"])
	door.middle = to_godot(row["srodek"])
	door.axis = to_godot([row["os"][0], row["os"][1], 0.0])
	door.half_depth = (float(row["a"]) + float(row["b"])) * 0.5
	if FIXED_SIDE.has(door.id):
		door.fixed_side = FIXED_SIDE[door.id]
	add_child(door)
	var yaw := deg_to_rad(float(row["yaw"]))
	for leaf: Dictionary in row["wezly"]:
		var leaf_name := String(leaf["nazwa"])
		var mesh := meshes.get(leaf_name) as Mesh
		if mesh == null:
			missing.append(leaf_name)
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		CastleMaterials.apply_to(mi)
		_place(door, leaf_name, Transform3D(Basis(Vector3.UP, yaw), to_godot(leaf["poz"])), mi, mesh.get_aabb(), -1 if leaf_name.ends_with("_P") else 1)
	if door.kind == "regal":
		_build_shelf(door, yaw)
	if door.leaves.is_empty():
		door.free()
		return
	doors[door.id] = door
	if door.secret:
		_build_hint(door)
	if door.kind == "brona" or door.id == "brama_dziedziniec":
		door.snap_open(true, door.fixed_side)


func _place(door: CastleDoor, leaf_name: String, xf: Transform3D, visual: Node3D, box: AABB, sgn: int) -> void:
	var body := AnimatableBody3D.new()
	body.name = leaf_name
	body.sync_to_physics = false
	body.transform = xf
	body.add_child(visual)
	for n: Node in visual.find_children("*", "GeometryInstance3D", true, false) + ([visual] if visual is GeometryInstance3D else []):
		(n as GeometryInstance3D).visibility_range_end = LEAF_VISIBLE_M
		(n as GeometryInstance3D).visibility_range_end_margin = 8.0
	var shape := BoxShape3D.new()
	# Okucia i klamki wystają poza deski; zderzenie ma grubość samego skrzydła.
	shape.size = Vector3(box.size.x, box.size.y, minf(box.size.z, 0.42 if door.kind in ["sciana", "regal"] else 0.10))
	var cs := CollisionShape3D.new()
	cs.name = "Ksztalt"
	cs.shape = shape
	cs.position = box.get_center()
	body.add_child(cs)
	door.add_leaf(body, cs, sgn)


## Regał albo szafa zasłaniająca przejście od strony pokoju: wysuwa się przed sąsiednie meble i odjeżdża w bok.
func _build_shelf(door: CastleDoor, _yaw: float) -> void:
	var wardrobe := door.id == "sekret_szafa"
	var path := WARDROBE if wardrobe else SHELF
	if not ResourceLoader.exists(path):
		missing.append(path)
		return
	var visual := (load(path) as PackedScene).instantiate() as Node3D
	for n: Node in visual.find_children("*", "StaticBody3D", true, false):
		n.free()
	CastleMaterials.apply_to(visual)
	var box := AABB()
	for n: Node in visual.find_children("*", "MeshInstance3D", true, false):
		var b := (n as MeshInstance3D).transform * (n as MeshInstance3D).mesh.get_aabb()
		box = b if box.size == Vector3.ZERO else box.merge(b)
	# Oba przejścia mają pokój po stronie +axis (wschód); przód mebla to +Z modelu.
	var room := door.axis
	var at := door.middle + room * (door.half_depth + box.size.z * 0.5 + 0.015)
	var along := Vector3.UP.cross(room)
	door.shelf_pull = room * (box.size.z + 0.04)
	door.shelf_slide = along * (box.size.x + 0.02) * (1.0 if wardrobe else -1.0)
	_place(door, "Mebel_" + door.id, Transform3D(Basis.looking_at(-room, Vector3.UP), at), visual, box, 1)


## Ślad zdradzający sekret: przy ścianie wytarty, lekko wystający kamień (naciska się go) i smuga pyłu na progu,
## przy regale rysy na podłodze wzdłuż drogi mebla. Bez ikon i świecenia.
func _build_hint(door: CastleDoor) -> void:
	var along := Vector3.UP.cross(door.axis)
	if door.kind == "sciana":
		var body := door.leaves[0]["body"] as AnimatableBody3D
		var half := ((door.leaves[0]["shape"] as CollisionShape3D).shape as BoxShape3D).size.z * 0.5
		for s: float in [-1.0, 1.0]:
			_box(body, Vector3(0.24, 0.15, 0.07), Vector3(door.width * 0.5 - 0.3, 1.22, s * (half + 0.012)), _worn_stone())
			var dust := _box(door, Vector3(0.0, 0.0, 0.0), door.middle + door.axis * s * (half + 0.16) + Vector3(0.0, 0.006, 0.0), _scuff_material())
			(dust.mesh as BoxMesh).size = _flat(along, door.width * 0.86, 0.17)
		return
	# Rysy od nóg mebla: krótkie, cienkie, przerywane i blade, wzdłuż drogi odjazdu.
	var from := (door.leaves[0]["rest"] as Transform3D).origin
	var way := door.shelf_slide.normalized()
	var spots := RandomNumberGenerator.new()
	spots.seed = hash(door.id)
	for k: float in [-0.14, -0.11, 0.10, 0.14]:
		var s := spots.randf_range(-0.55, -0.35) * door.shelf_slide.length()
		while s < door.shelf_slide.length() * 0.95:
			var long := spots.randf_range(0.10, 0.34)
			var at := from + door.shelf_pull + way * (s + long * 0.5) + door.axis * (k + spots.randf_range(-0.012, 0.012)) + Vector3(0.0, 0.004, 0.0)
			_box(door, _flat(way, long, spots.randf_range(0.004, 0.010)), at, _scuff_material(spots.randf_range(0.10, 0.26)))
			s += long + spots.randf_range(0.05, 0.40)


static func _flat(dir: Vector3, length: float, wide: float) -> Vector3:
	return Vector3(length if absf(dir.x) > 0.5 else wide, 0.004, length if absf(dir.z) > 0.5 else wide)


static func _box(parent: Node3D, size: Vector3, at: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = size
	mi.mesh = b
	mi.position = at
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 14.0
	parent.add_child(mi)
	return mi


## Kamień wygładzony dotykiem: jaśniejszy od muru i bez rysunku cegieł.
static func _worn_stone() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.50, 0.47, 0.42)
	m.roughness = 0.55
	return m


static func _scuff_material(alpha: float = 0.34) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.66, 0.60, 0.51, alpha)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.roughness = 1.0
	return m


func _build_lever() -> void:
	if not doors.has("brama_wjazd"):
		return
	_lever = Node3D.new()
	_lever.name = "DzwigniaBrony"
	_lever.position = LEVER_AT
	add_child(_lever)
	var iron := CastleMaterials.get_material("M_Castle_Iron")
	var plate := MeshInstance3D.new()
	var pb := BoxMesh.new()
	pb.size = Vector3(0.22, 0.5, 0.05)
	plate.mesh = pb
	plate.material_override = iron
	_lever.add_child(plate)
	var arm := Node3D.new()
	arm.name = "Ramie"
	arm.position = Vector3(0.0, 0.0, -0.03)
	_lever.add_child(arm)
	var rod := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.02
	cyl.bottom_radius = 0.028
	cyl.height = 0.42
	cyl.radial_segments = 8
	cyl.rings = 1
	rod.mesh = cyl
	rod.material_override = iron
	rod.position = Vector3(0.0, 0.18, -0.05)
	rod.rotation.x = -0.25
	arm.add_child(rod)
	var knob := MeshInstance3D.new()
	var sph := SphereMesh.new()
	sph.radius = 0.045
	sph.height = 0.09
	sph.radial_segments = 8
	sph.rings = 4
	knob.mesh = sph
	knob.material_override = CastleMaterials.get_material("M_Castle_Oak")
	knob.position = Vector3(0.0, 0.39, -0.10)
	arm.add_child(knob)


# --- podpowiedź i klawisz F --------------------------------------------------------------------------------------------
func _build_prompt() -> void:
	var layer := CanvasLayer.new()
	layer.name = "Podpowiedz"
	layer.layer = 8
	add_child(layer)
	_prompt = Label.new()
	_prompt.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_prompt.offset_left = -260.0
	_prompt.offset_right = 260.0
	_prompt.offset_top = -192.0
	_prompt.offset_bottom = -164.0
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.add_theme_font_size_override("font_size", 20)
	_prompt.add_theme_color_override("font_color", Color(0.96, 0.9, 0.72))
	_prompt.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_prompt.add_theme_constant_override("outline_size", 5)
	layer.add_child(_prompt)


func bind_player(p: PlayerController) -> void:
	player = p
	if not p.interact_requested.is_connected(use):
		p.interact_requested.connect(use)


func _process(_delta: float) -> void:
	if _lever != null:
		(_lever.get_node("Ramie") as Node3D).rotation.x = lerpf(0.55, -0.55, (doors["brama_wjazd"] as CastleDoor).progress)


func _physics_process(_delta: float) -> void:
	if Engine.is_editor_hint() or _prompt == null:
		return
	if not is_instance_valid(player):
		player = null
		_prompt.text = ""
		var p := get_tree().get_first_node_in_group("player") as PlayerController
		if p == null:
			return
		bind_player(p)
	target = find_target()
	_prompt.text = target.prompt() if target != null else ""
	_prompt.modulate.a = 0.62 if target != null and target.secret else 1.0


func use() -> void:
	target = find_target()
	if target != null:
		target.toggle(player.global_position)


## Najbliższe przejście w zasięgu i w polu widzenia gracza, niezasłonięte murem.
func find_target() -> CastleDoor:
	if player == null or player.is_dead:
		return null
	var eye := player.global_position + Vector3(0.0, 1.56, 0.0)
	var look := -player.global_basis.z
	if player.fpp_camera != null and player.fpp_camera.camera != null:
		look = -player.fpp_camera.camera.global_basis.z
	var best: CastleDoor = null
	var best_d := INF
	for id: String in doors:
		var door := doors[id] as CastleDoor
		if door.kind == "brona":
			continue
		var mid := global_transform * door.middle
		if mid.distance_squared_to(eye) > 25.0:
			continue
		# Punkt na skrzydle; przy schowanej płycie albo odsuniętym regale także sam otwór.
		var spots: Array[Vector3] = [door.nearest_point(eye)]
		if door.want_open:
			spots.append(Vector3(mid.x, clampf(eye.y, mid.y + 0.2, mid.y + door.height), mid.z))
		for at in spots:
			var d := _reach(eye, look, at, SECRET_RANGE if door.secret else USE_RANGE, door.body_rids())
			if d < best_d:
				best_d = d
				best = door
	if doors.has("brama_wjazd"):
		var gate := doors["brama_wjazd"] as CastleDoor
		for at: Vector3 in [WINCH_AT, LEVER_AT + Vector3(0.0, 0.0, -0.1)]:
			var d := _reach(eye, look, global_transform * at, LEVER_RANGE, gate.body_rids(), 0.9 if at == WINCH_AT else 0.06)
			if d < best_d:
				best_d = d
				best = gate
	return best


## Odległość do punktu albo INF, gdy jest za daleko, poza wzrokiem albo za ścianą. `slack`: tyle przed punktem może już
## być zderzenie samego urządzenia (kołowrót).
func _reach(eye: Vector3, look: Vector3, at: Vector3, limit: float, skip: Array[RID], slack: float = 0.06) -> float:
	var to := at - eye
	var d := to.length()
	if d > limit:
		return INF
	if d > maxf(0.35, slack):
		if to.normalized().dot(look) < VIEW_DOT:
			return INF
		var q := PhysicsRayQueryParameters3D.create(eye, at - to * (slack / d), 1)
		var out := skip.duplicate()
		out.append(player.get_rid())
		q.exclude = out
		if not get_world_3d().direct_space_state.intersect_ray(q).is_empty():
			return INF
	return d
