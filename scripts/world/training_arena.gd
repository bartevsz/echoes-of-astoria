@tool
class_name TrainingArena
extends Node3D

## Arena treningowa: osobna, zamknieta sala daleko poza wycinkiem swiata (w tej samej scenie) z portalem w jaskini J-17.
## - Portal w jaskini (budowany w czasie gry pod CaveJ17) i portal powrotny w arenie: interakcja klawiszem „interact” (F).
## - Przyciski „kodow” to fizyczne guziki na trzech tablicach (Atrybuty, Postac, Wrogowie) z napisami 3D; patrzysz
##   i naciskasz F. Dzialaja przez prawdziwe API: ArenaCheats -> CharacterProgression / PlayerController.
## - Przywolywanie wrogow: poziom 1..30 (zakres tabeli HP przeciwnikow) i typ (bron humanoida albo potwor), w „dole” areny.
## - Wezel jest zapisany w start_region.tscn; zawartosc sali powstaje ze skryptu (kontener „Wygenerowane”). W edytorze:
##   przycisk `buduj_arene` buduje podglad z ustawionym owner (reguly §14); w grze zawartosc jest budowana zawsze od nowa.
## TODO(blocker: B41): poziom wroga 1..30, bo tabela HP przeciwnikow (data/hp_table.json) ma 30 poziomow; bohater ma 50.

signal entered_arena()
signal left_arena()
signal enemy_spawned(enemy: Node)

const GEN_NAME := "Wygenerowane"
const LAYER_INTERACT: int = 1 << 7
const HALF_X: float = 16.0
const Z_MIN: float = -24.0
const Z_MAX: float = 17.0
const CEIL_Y: float = 8.0
const PIT_CENTER := Vector3(0.0, 0.0, -11.0)
const PIT_RADIUS: float = 9.0
const ENTRY_LOCAL := Vector3(0.0, 0.1, 12.0)
const RETURN_PORTAL_LOCAL := Vector3(0.0, 0.0, 15.6)
const BOARD_Z: float = 4.0
const MAX_ENEMIES: int = 14
const ENEMY_LEVEL_MIN: int = 1
const ENEMY_LEVEL_MAX: int = 30
const ARENA_RADIUS_CHECK: float = 60.0

const HUMANOID_TYPES: Array[StringName] = [
	WeaponDatabase.AXE, WeaponDatabase.SWORD_1H, WeaponDatabase.SWORD_2H, WeaponDatabase.DAGGER, WeaponDatabase.CROSSBOW,
]
const TYPE_NAMES := {
	&"axe": "Humanoid: topor", &"sword_1h": "Humanoid: miecz 1H", &"sword_2h": "Humanoid: miecz 2H",
	&"dagger": "Humanoid: sztylet", &"crossbow": "Humanoid: kusza", &"ghul": "Potwor: Ghul", &"topielec": "Potwor: Topielec",
	&"wezoludz": "Potwor: Wezolud",
}

## Przycisk w buduje „Wygenerowane”: pozycja portalu w jaskini J-17 (uklad lokalny jaskini).
@export var cave_portal_local: Vector3 = Vector3(-33.0, -7.0, 29.0)
@export var cave_portal_yaw_deg: float = 0.0
@export var interact_range: float = 3.6
@export var buduj_arene: bool = false:
	set(value):
		if value and Engine.is_editor_hint() and is_inside_tree():
			_editor_build.call_deferred()

var player: PlayerController = null
var director: EnemyDirector = null
var cave: CaveJ17 = null
var in_arena: bool = false
var enemy_level: int = 1
var type_index: int = 0
var god_label_text: String = ""
var last_message: String = ""
var arena_enemies: Array[Node] = []
var hud: ArenaHud = null
var cave_portal: Node3D = null
var return_portal: Node3D = null
var buttons: Array[Node3D] = []
var board_labels: Array[Dictionary] = []

var _gen: Node3D = null
var _cave_portal_exit: Vector3 = Vector3.ZERO
var _cave_portal_exit_yaw: float = 0.0
var _saved_pos: Vector3 = Vector3.ZERO
var _saved_yaw: float = 0.0
var _saved_env: Environment = null
var _saved_env_valid: bool = false
var _hidden_lights: Array[Light3D] = []
var _arena_env: Environment = null
var _spawn_counter: int = 0
var _label_t: float = 0.0
var _use_cd: float = 0.0
var _looked: Node3D = null
var _mats: Dictionary = {}
var _bound: bool = false


# --- cykl zycia ---------------------------------------------------------------------------------------

func _ready() -> void:
	if Engine.is_editor_hint():
		return
	build_arena(false)
	_late_setup.call_deferred()


func _editor_build() -> void:
	var root := get_tree().edited_scene_root if get_tree() != null else null
	build_arena(true)
	print("TrainingArena: zbudowano podglad areny (%s) — zapisz scene (Ctrl+S), aby zachowac wezly" % ("owner ustawiony" if root != null else "bez owner"))
	buduj_arene = false


func _late_setup() -> void:
	if not _bound:
		_auto_bind()


## Podpina gracza, reżysera wrogow i jaskinie ze swiata (rodzic: scena swiata). Mozna tez wolac bind() z kodu (testy).
func _auto_bind() -> void:
	var world := get_parent()
	var p: PlayerController = null
	var d: EnemyDirector = null
	var c: CaveJ17 = null
	if world != null:
		p = world.get("player") as PlayerController if "player" in world else null
		d = world.get("enemies") as EnemyDirector if "enemies" in world else null
		var t: Variant = world.get("terrain") if "terrain" in world else null
		if t != null and "cave_j17" in t:
			c = t.get("cave_j17") as CaveJ17
	if p == null:
		p = get_tree().get_first_node_in_group(&"player") as PlayerController
	bind(p, d, c)


func bind(p: PlayerController, d: EnemyDirector, c: CaveJ17) -> void:
	_bound = true
	player = p
	director = d
	cave = c
	if player != null and not player.interact_requested.is_connected(_on_interact):
		player.interact_requested.connect(_on_interact)
	if player != null and not player.died.is_connected(_on_player_died):
		player.died.connect(_on_player_died)
	if hud == null:
		hud = ArenaHud.new()
		add_child(hud)
	if cave != null and cave.built:
		_build_cave_portal()


func _exit_tree() -> void:
	if in_arena:
		_restore_world_state()


# --- budowa sali ----------------------------------------------------------------------------------------

func _clear_generated() -> void:
	var old := get_node_or_null(GEN_NAME)
	if old != null:
		remove_child(old)
		old.queue_free()
	buttons.clear()
	board_labels.clear()
	return_portal = null


func build_arena(own_nodes: bool) -> void:
	_clear_generated()
	_gen = Node3D.new()
	_gen.name = GEN_NAME
	add_child(_gen)
	_build_shell()
	_build_pit()
	_build_lights()
	_build_pillars()
	return_portal = _build_portal(_gen, "PortalPowrotny", RETURN_PORTAL_LOCAL, PI, &"portal_exit", "Powrot do jaskini J-17", false)
	_build_boards()
	if own_nodes and get_tree() != null and get_tree().edited_scene_root != null:
		_own_recursive(_gen, get_tree().edited_scene_root)


func _own_recursive(n: Node, root: Node) -> void:
	n.owner = root
	for c in n.get_children():
		_own_recursive(c, root)


func _stone(kind: String, tint: Color = Color.WHITE, scale_uv: float = 0.35) -> StandardMaterial3D:
	var key := "%s_%s_%s" % [kind, tint.to_html(), scale_uv]
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	var base := "res://assets/textures/%s" % kind
	var alb := load(base + "_albedo.png") as Texture2D
	if alb != null:
		m.albedo_texture = alb
	m.albedo_color = tint
	var nrm := load(base + "_normal.png") as Texture2D
	if nrm != null:
		m.normal_enabled = true
		m.normal_texture = nrm
	var rough := load(base + "_roughness.png") as Texture2D
	if rough != null:
		m.roughness_texture = rough
	var ao := load(base + "_ao.png") as Texture2D
	if ao != null:
		m.ao_enabled = true
		m.ao_texture = ao
	m.uv1_triplanar = true
	m.uv1_scale = Vector3.ONE * scale_uv
	_mats[key] = m
	return m


func _glow_mat(col: Color, energy: float = 2.0) -> StandardMaterial3D:
	var key := "glow_%s_%s" % [col.to_html(), energy]
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = energy
	m.roughness = 0.4
	_mats[key] = m
	return m


func _box(parent: Node3D, node_name: String, size: Vector3, pos: Vector3, mat: Material, collide: bool = true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	if collide:
		var body := StaticBody3D.new()
		body.name = "Body"
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = size
		cs.shape = bs
		body.add_child(cs)
		mi.add_child(body)
	return mi


func _build_shell() -> void:
	var wall := _stone("castle_wall_stone", Color(0.8, 0.82, 0.95))
	var floor_m := _stone("cobblestone_floor", Color(0.75, 0.78, 0.9), 0.3)
	var cx := 0.0
	var cz := (Z_MIN + Z_MAX) * 0.5
	var lx := HALF_X * 2.0
	var lz := Z_MAX - Z_MIN
	_box(_gen, "Podloga", Vector3(lx + 2.0, 0.5, lz + 2.0), Vector3(cx, -0.25, cz), floor_m)
	_box(_gen, "Sufit", Vector3(lx + 2.0, 0.5, lz + 2.0), Vector3(cx, CEIL_Y + 0.25, cz), wall)
	_box(_gen, "SciankaPolnoc", Vector3(lx + 2.0, CEIL_Y + 1.0, 1.0), Vector3(cx, CEIL_Y * 0.5, Z_MIN - 0.5), wall)
	_box(_gen, "SciankaPoludnie", Vector3(lx + 2.0, CEIL_Y + 1.0, 1.0), Vector3(cx, CEIL_Y * 0.5, Z_MAX + 0.5), wall)
	_box(_gen, "SciankaZachod", Vector3(1.0, CEIL_Y + 1.0, lz), Vector3(-HALF_X - 0.5, CEIL_Y * 0.5, cz), wall)
	_box(_gen, "SciankaWschod", Vector3(1.0, CEIL_Y + 1.0, lz), Vector3(HALF_X + 0.5, CEIL_Y * 0.5, cz), wall)


func _build_pit() -> void:
	# „dol” walki: ciemniejszy krag w plaskiej posadzce, obrzeze z runicznego, swiecacego pierscienia
	var disc := MeshInstance3D.new()
	disc.name = "KragWalki"
	var cyl := CylinderMesh.new()
	cyl.top_radius = PIT_RADIUS
	cyl.bottom_radius = PIT_RADIUS
	cyl.height = 0.02
	cyl.radial_segments = 48
	cyl.rings = 1
	disc.mesh = cyl
	disc.material_override = _stone("cobblestone_floor", Color(0.38, 0.4, 0.5), 0.45)
	disc.position = PIT_CENTER + Vector3(0.0, 0.011, 0.0)
	_gen.add_child(disc)
	var ring := MeshInstance3D.new()
	ring.name = "PierscienRun"
	var tor := TorusMesh.new()
	tor.inner_radius = PIT_RADIUS - 0.18
	tor.outer_radius = PIT_RADIUS + 0.06
	tor.rings = 48
	tor.ring_segments = 6
	ring.mesh = tor
	ring.scale = Vector3(1.0, 0.12, 1.0)
	ring.material_override = _glow_mat(Color(0.5, 0.35, 1.0), 2.6)
	ring.position = PIT_CENTER + Vector3(0.0, 0.02, 0.0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_gen.add_child(ring)
	var inner := MeshInstance3D.new()
	inner.name = "PierscienWewnetrzny"
	var tor2 := TorusMesh.new()
	tor2.inner_radius = 3.4
	tor2.outer_radius = 3.55
	tor2.rings = 40
	tor2.ring_segments = 6
	inner.mesh = tor2
	inner.scale = Vector3(1.0, 0.1, 1.0)
	inner.material_override = _glow_mat(Color(0.3, 0.8, 1.0), 2.0)
	inner.position = PIT_CENTER + Vector3(0.0, 0.02, 0.0)
	inner.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_gen.add_child(inner)


func _build_lights() -> void:
	var spots := [
		Vector3(-11.0, 6.4, 8.0), Vector3(11.0, 6.4, 8.0), Vector3(0.0, 6.6, 2.0),
		Vector3(-11.0, 6.4, -9.0), Vector3(11.0, 6.4, -9.0), Vector3(0.0, 6.8, -11.0),
		Vector3(0.0, 6.4, -21.0), Vector3(0.0, 6.0, 14.0),
	]
	for i in spots.size():
		var l := OmniLight3D.new()
		l.name = "Swiatlo_%d" % i
		l.position = spots[i]
		l.omni_range = 26.0
		l.omni_attenuation = 1.1
		l.light_energy = 2.3
		l.light_color = Color(0.72, 0.7, 1.0) if i % 2 == 0 else Color(0.62, 0.85, 1.0)
		l.shadow_enabled = i in [2, 5]
		_gen.add_child(l)


func _build_pillars() -> void:
	var stone := _stone("castle_wall_stone", Color(0.85, 0.85, 1.0), 0.5)
	for side in [-1.0, 1.0]:
		for z in [10.0, -2.0, -14.0]:
			var pos := Vector3(side * (HALF_X - 1.2), CEIL_Y * 0.5, z)
			var mi := MeshInstance3D.new()
			mi.name = "Filar_%d_%d" % [int(side), int(z)]
			var c := CylinderMesh.new()
			c.top_radius = 0.65
			c.bottom_radius = 0.75
			c.height = CEIL_Y
			c.radial_segments = 12
			mi.mesh = c
			mi.material_override = stone
			mi.position = pos
			_gen.add_child(mi)
			var body := StaticBody3D.new()
			var cs := CollisionShape3D.new()
			var shape := CylinderShape3D.new()
			shape.radius = 0.7
			shape.height = CEIL_Y
			cs.shape = shape
			body.add_child(cs)
			mi.add_child(body)
			var crystal := MeshInstance3D.new()
			var pm := PrismMesh.new()
			pm.size = Vector3(0.4, 1.1, 0.4)
			crystal.mesh = pm
			crystal.material_override = _glow_mat(Color(0.45, 0.4, 1.0), 3.0)
			crystal.position = Vector3(-side * 0.85, -CEIL_Y * 0.5 + 1.8, 0.0)
			crystal.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.add_child(crystal)


# --- portale ----------------------------------------------------------------------------------------------

## Portal: dwa slupy, nadproze, pierscien i wirujaca tafla; tafla ma ciało na warstwie interakcji (F).
func _build_portal(parent: Node, node_name: String, local_pos: Vector3, yaw: float, action: StringName, label_text: String, interior_layer: bool) -> Node3D:
	var root := Node3D.new()
	root.name = node_name
	root.position = local_pos
	root.rotation.y = yaw
	parent.add_child(root)
	var layer := CaveJ17.INTERIOR_LAYER if interior_layer else 1
	var stone := _stone("castle_wall_stone", Color(0.7, 0.72, 0.9), 0.6)
	for sx in [-1.35, 1.35]:
		var pil := _box(root, "Slup%s" % ("P" if sx > 0 else "L"), Vector3(0.5, 3.6, 0.6), Vector3(sx, 1.8, 0.0), stone, false)
		pil.layers = layer
	var lin := _box(root, "Nadproze", Vector3(3.2, 0.5, 0.7), Vector3(0.0, 3.75, 0.0), stone, false)
	lin.layers = layer
	var swirl := MeshInstance3D.new()
	swirl.name = "Tafla"
	var quad := QuadMesh.new()
	quad.size = Vector2(2.2, 3.5)
	swirl.mesh = quad
	var sm := ShaderMaterial.new()
	sm.shader = load("res://shaders/arena_portal.gdshader") as Shader
	swirl.material_override = sm
	swirl.position = Vector3(0.0, 1.75, 0.0)
	swirl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	swirl.layers = layer
	root.add_child(swirl)
	var ring := MeshInstance3D.new()
	ring.name = "Obrecz"
	var tor := TorusMesh.new()
	tor.inner_radius = 1.2
	tor.outer_radius = 1.32
	tor.rings = 32
	tor.ring_segments = 6
	ring.mesh = tor
	ring.rotation.x = PI * 0.5
	ring.scale = Vector3(0.95, 1.0, 1.55)
	ring.position = Vector3(0.0, 1.75, 0.0)
	ring.material_override = _glow_mat(Color(0.5, 0.45, 1.0), 2.4)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.layers = layer
	root.add_child(ring)
	var l := OmniLight3D.new()
	l.name = "SwiatloPortalu"
	l.position = Vector3(0.0, 1.8, 0.8)
	l.light_color = Color(0.55, 0.5, 1.0)
	l.light_energy = 2.4
	l.omni_range = 9.0
	l.shadow_enabled = false
	root.add_child(l)
	var lab := Label3D.new()
	lab.name = "Napis"
	lab.text = "%s\n[F]" % label_text
	lab.font_size = 56
	lab.pixel_size = 0.0045
	lab.outline_size = 12
	lab.modulate = Color(0.85, 0.9, 1.0)
	lab.position = Vector3(0.0, 4.35, 0.0)
	lab.double_sided = true
	lab.layers = layer
	root.add_child(lab)
	var body := StaticBody3D.new()
	body.name = "Interakcja"
	body.collision_layer = LAYER_INTERACT
	body.collision_mask = 0
	body.set_meta(&"arena_action", action)
	body.set_meta(&"arena_arg", 0)
	body.set_meta(&"arena_label", label_text)
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(2.4, 3.5, 0.9)
	cs.shape = bs
	cs.position = Vector3(0.0, 1.75, 0.0)
	body.add_child(cs)
	root.add_child(body)
	return root


## Portal wejsciowy w jaskini J-17 (w czasie gry, pod wezlem jaskini, w komorze legowiska).
func _build_cave_portal() -> void:
	if cave == null or not cave.built or (cave_portal != null and is_instance_valid(cave_portal)):
		return
	cave_portal = _build_portal(cave, "PortalArenaTreningowej", cave_portal_local, deg_to_rad(cave_portal_yaw_deg), &"portal_enter", "Arena treningowa", true)
	var fwd := cave.global_transform.basis * (Basis(Vector3.UP, deg_to_rad(cave_portal_yaw_deg)) * Vector3(0.0, 0.0, 1.0))
	_cave_portal_exit = cave_portal.global_position + fwd.normalized() * 2.3 + Vector3(0.0, 0.1, 0.0)
	_cave_portal_exit_yaw = atan2(-fwd.x, -fwd.z)


# --- tablice z przyciskami ---------------------------------------------------------------------------------

func _label3d(parent: Node3D, text: String, pos: Vector3, size_px: int, col: Color, left: bool = false) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font_size = size_px
	l.pixel_size = 0.0034
	l.outline_size = 10
	l.modulate = col
	l.position = pos
	if left:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	parent.add_child(l)
	return l


func _make_board(node_name: String, title: String, x: float, height_rows: int) -> Node3D:
	var board := Node3D.new()
	board.name = node_name
	board.position = Vector3(x, 0.0, BOARD_Z)
	_gen.add_child(board)
	var h := 0.55 + 0.32 * float(height_rows) + 0.2
	var plate := _box(board, "Plyta", Vector3(4.6, h, 0.3), Vector3(0.0, 0.25 + h * 0.5, 0.0), _stone("castle_wall_stone", Color(0.55, 0.58, 0.75), 0.5))
	var foot := _box(board, "Cokol", Vector3(4.9, 0.25, 0.7), Vector3(0.0, 0.125, 0.15), _stone("castle_wall_stone", Color(0.7, 0.72, 0.9), 0.5))
	_label3d(board, title, Vector3(0.0, 0.25 + h - 0.3, 0.17), 72, Color(0.7, 0.8, 1.0))
	var strip := _box(board, "Listwa", Vector3(4.2, 0.03, 0.02), Vector3(0.0, 0.25 + h - 0.55, 0.16), _glow_mat(Color(0.4, 0.5, 1.0), 2.0), false)
	plate.layers = 1
	foot.layers = 1
	strip.layers = 1
	return board


func _row_y(board_h_rows: int, row: int) -> float:
	var h := 0.55 + 0.32 * float(board_h_rows) + 0.2
	return 0.25 + h - 0.85 - 0.32 * float(row)


func _add_button(board: Node3D, text: String, pos: Vector3, action: StringName, arg: Variant, label_for_prompt: String, width: float = 0.62) -> Node3D:
	var body := StaticBody3D.new()
	body.name = "Przycisk_%s_%d" % [String(action), buttons.size()]
	body.collision_layer = LAYER_INTERACT
	body.collision_mask = 0
	body.position = pos
	body.set_meta(&"arena_action", action)
	body.set_meta(&"arena_arg", arg if arg != null else 0)
	body.set_meta(&"arena_label", label_for_prompt)
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(width, 0.27, 0.3)
	cs.shape = bs
	body.add_child(cs)
	var mi := MeshInstance3D.new()
	mi.name = "Bryla"
	var bm := BoxMesh.new()
	bm.size = Vector3(width, 0.25, 0.14)
	mi.mesh = bm
	mi.material_override = _glow_mat(Color(0.25, 0.4, 0.95), 1.1)
	body.add_child(mi)
	var lab := _label3d(body, text, Vector3(0.0, 0.0, 0.085), 40, Color(1, 1, 1))
	lab.name = "Napis"
	lab.outline_size = 8
	board.add_child(body)
	buttons.append(body)
	return body


func _add_row_label(board: Node3D, pos: Vector3, getter: Callable) -> void:
	var l := _label3d(board, "", pos, 40, Color(0.85, 0.92, 1.0))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	l.name = "Wiersz_%d" % board_labels.size()
	board_labels.append({"label": l, "getter": getter})


func _build_boards() -> void:
	# --- Atrybuty: 7 wierszy, +1 i +10 ---
	var attrs := ArenaCheats.attribute_order()
	var a := _make_board("TablicaAtrybuty", "ATRYBUTY", -9.0, attrs.size())
	for i in attrs.size():
		var attr: StringName = attrs[i]
		var y := _row_y(attrs.size(), i)
		_add_row_label(a, Vector3(-2.15, y, 0.17), func() -> String: return "%s: %d" % [CharacterProgression.ability_name(attr), player.progression.get_attribute(attr)] if player != null else "")
		_add_button(a, "+1", Vector3(0.95, y, 0.2), &"attr", [attr, 1], "%s +1" % CharacterProgression.ability_name(attr))
		_add_button(a, "+10", Vector3(1.75, y, 0.2), &"attr", [attr, 10], "%s +10" % CharacterProgression.ability_name(attr))
	# --- Postac ---
	var b := _make_board("TablicaPostac", "POSTAC", 0.0, 7)
	_add_row_label(b, Vector3(-2.15, _row_y(7, 0), 0.17), func() -> String: return "Punkty nauki: %d" % player.progression.unspent_points if player != null else "")
	_add_button(b, "+5", Vector3(0.95, _row_y(7, 0), 0.2), &"learn", 5, "Punkty nauki +5")
	_add_button(b, "+25", Vector3(1.75, _row_y(7, 0), 0.2), &"learn", 25, "Punkty nauki +25")
	_add_row_label(b, Vector3(-2.15, _row_y(7, 1), 0.17), func() -> String: return "Punkty perkow: %d" % player.progression.perk_points if player != null else "")
	_add_button(b, "+1", Vector3(0.95, _row_y(7, 1), 0.2), &"perk", 1, "Punkty perkow +1")
	_add_button(b, "+5", Vector3(1.75, _row_y(7, 1), 0.2), &"perk", 5, "Punkty perkow +5")
	_add_row_label(b, Vector3(-2.15, _row_y(7, 2), 0.17), func() -> String: return "Poziom: %d" % player.progression.level if player != null else "")
	_add_button(b, "+1", Vector3(0.15, _row_y(7, 2), 0.2), &"level", 1, "Poziom +1", 0.55)
	_add_button(b, "+5", Vector3(0.8, _row_y(7, 2), 0.2), &"level", 5, "Poziom +5", 0.55)
	_add_button(b, "+10", Vector3(1.45, _row_y(7, 2), 0.2), &"level", 10, "Poziom +10", 0.55)
	_add_button(b, "+25", Vector3(2.1, _row_y(7, 2), 0.2), &"level", 25, "Poziom +25", 0.55)
	_add_row_label(b, Vector3(-2.15, _row_y(7, 3), 0.17), func() -> String: return "Reset postaci (poz. 1)")
	_add_button(b, "RESET", Vector3(1.55, _row_y(7, 3), 0.2), &"reset", null, "Reset postaci", 1.4)
	_add_row_label(b, Vector3(-2.15, _row_y(7, 4), 0.17), func() -> String: return "Pelne HP i kondycja")
	_add_button(b, "LECZ", Vector3(1.55, _row_y(7, 4), 0.2), &"heal", null, "Pelne HP i kondycja", 1.4)
	_add_row_label(b, Vector3(-2.15, _row_y(7, 5), 0.17), func() -> String: return "Niesmiertelnosc: %s" % ("TAK" if player != null and player.god_mode else "NIE"))
	_add_button(b, "PRZELACZ", Vector3(1.55, _row_y(7, 5), 0.2), &"god", null, "Niesmiertelnosc (przelacz)", 1.4)
	_add_row_label(b, Vector3(-2.15, _row_y(7, 6), 0.17), func() -> String: return "HP %d/%d" % [int(player.current_hp), int(player.max_hp)] if player != null else "")
	# --- Wrogowie ---
	var c := _make_board("TablicaWrogowie", "WROGOWIE", 9.0, 5)
	_add_row_label(c, Vector3(-2.15, _row_y(5, 0), 0.17), func() -> String: return "Poziom wroga: %d" % enemy_level)
	_add_button(c, "-5", Vector3(0.35, _row_y(5, 0), 0.2), &"elevel", -5, "Poziom wroga -5", 0.5)
	_add_button(c, "-1", Vector3(0.95, _row_y(5, 0), 0.2), &"elevel", -1, "Poziom wroga -1", 0.5)
	_add_button(c, "+1", Vector3(1.55, _row_y(5, 0), 0.2), &"elevel", 1, "Poziom wroga +1", 0.5)
	_add_button(c, "+5", Vector3(2.15, _row_y(5, 0), 0.2), &"elevel", 5, "Poziom wroga +5", 0.5)
	_add_row_label(c, Vector3(-2.15, _row_y(5, 1), 0.17), func() -> String: return type_display_name())
	_add_button(c, "<", Vector3(1.75, _row_y(5, 1), 0.2), &"etype", -1, "Poprzedni typ wroga", 0.55)
	_add_button(c, ">", Vector3(2.35, _row_y(5, 1), 0.2), &"etype", 1, "Nastepny typ wroga", 0.55)
	_add_row_label(c, Vector3(-2.15, _row_y(5, 2), 0.17), func() -> String: return "Przywolaj w dole areny")
	_add_button(c, "x1", Vector3(1.75, _row_y(5, 2), 0.2), &"spawn", 1, "Przywolaj 1 wroga", 0.55)
	_add_button(c, "x3", Vector3(2.35, _row_y(5, 2), 0.2), &"spawn", 3, "Przywolaj 3 wrogow", 0.55)
	_add_row_label(c, Vector3(-2.15, _row_y(5, 3), 0.17), func() -> String: return "Padlina (dla ghula)")
	_add_button(c, "RZUC", Vector3(2.05, _row_y(5, 3), 0.2), &"carcass", null, "Rzuc padline dla ghula", 1.1)
	_add_row_label(c, Vector3(-2.15, _row_y(5, 4), 0.17), func() -> String: return "Wrogowie: %d zywych" % alive_count())
	_add_button(c, "USUN", Vector3(2.05, _row_y(5, 4), 0.2), &"clear", null, "Usun wszystkich wrogow", 1.1)


# --- typy i poziom wrogow ----------------------------------------------------------------------------------

func enemy_types() -> Array[StringName]:
	var out: Array[StringName] = []
	out.append_array(HUMANOID_TYPES)
	out.append_array(ArenaMonster.kinds())
	return out


func current_type() -> StringName:
	var t := enemy_types()
	return t[clampi(type_index, 0, t.size() - 1)]


func type_display_name() -> String:
	return String(TYPE_NAMES.get(current_type(), String(current_type())))


func alive_count() -> int:
	var n := 0
	for e in arena_enemies:
		if is_instance_valid(e) and not bool(e.get("is_dead")):
			n += 1
	return n


# --- akcje przyciskow -----------------------------------------------------------------------------------------

## Wykonuje akcje przycisku (ta sama sciezka co naciśniecie F). Zwraca true, gdy cos sie zmienilo.
func press(action: StringName, arg: Variant = null) -> bool:
	if player == null:
		return false
	var ok := false
	var msg := ""
	match action:
		&"attr":
			var attr: StringName = (arg as Array)[0]
			var n: int = (arg as Array)[1]
			ok = ArenaCheats.add_attribute(player, attr, n)
			msg = "%s +%d (teraz %d)" % [CharacterProgression.ability_name(attr), n, player.progression.get_attribute(attr)] if ok else "%s: limit %d" % [CharacterProgression.ability_name(attr), CharacterProgression.ability_max()]
		&"learn":
			ok = ArenaCheats.add_learning_points(player, int(arg))
			msg = "Punkty nauki: %d" % player.progression.unspent_points
		&"perk":
			ok = ArenaCheats.add_perk_points(player, int(arg))
			msg = "Punkty perkow: %d" % player.progression.perk_points
		&"level":
			ok = ArenaCheats.level_up(player, int(arg))
			msg = "Poziom %d" % player.progression.level if ok else "Maksymalny poziom (%d)" % CharacterProgression.max_character_level()
		&"reset":
			ok = ArenaCheats.reset_character(player)
			msg = "Postac zresetowana do poziomu 1"
		&"heal":
			ok = ArenaCheats.heal_full(player)
			msg = "HP i kondycja pelne"
		&"god":
			ok = ArenaCheats.toggle_god_mode(player)
			msg = "Niesmiertelnosc: %s" % ("wlaczona" if player.god_mode else "wylaczona")
		&"elevel":
			var nl := clampi(enemy_level + int(arg), ENEMY_LEVEL_MIN, ENEMY_LEVEL_MAX)
			ok = nl != enemy_level
			enemy_level = nl
			msg = "Poziom wroga: %d" % enemy_level
		&"etype":
			var types := enemy_types()
			type_index = posmod(type_index + int(arg), types.size())
			ok = true
			msg = "Typ: %s" % type_display_name()
		&"spawn":
			var spawned := 0
			for _i in int(arg):
				if spawn_enemy(current_type(), enemy_level) != null:
					spawned += 1
			ok = spawned > 0
			msg = "Przywolano: %d x %s (poz. %d)" % [spawned, type_display_name(), enemy_level] if ok else "Limit wrogow (%d)" % MAX_ENEMIES
		&"carcass":
			ok = drop_carcass() != null
			msg = "Padlina na arenie"
		&"clear":
			var removed := clear_enemies()
			ok = true
			msg = "Usunieto wrogow: %d" % removed
		&"portal_enter":
			ok = enter_arena()
			msg = "Arena treningowa"
		&"portal_exit":
			ok = exit_arena()
			msg = "Jaskinia J-17"
	last_message = msg
	if hud != null and not msg.is_empty():
		hud.toast(msg)
	_label_t = 0.0
	return ok


func arena_to_global(local: Vector3) -> Vector3:
	return global_transform * local


func pit_spawn_position(index: int) -> Vector3:
	var ang := float(index) * 2.399963 + 0.4  # kat zloty: rozrzut po obwodzie
	var r := 4.2 + float(index % 3) * 1.1
	return arena_to_global(PIT_CENTER + Vector3(cos(ang) * r, 0.06, sin(ang) * r))


## Przywoluje wroga na polu walki. type: broń humanoida (axe, sword_1h, ...) albo potwor (ghul, topielec).
func spawn_enemy(type: StringName, level: int) -> Node:
	if alive_count() >= MAX_ENEMIES or get_parent() == null:
		return null
	var lvl := clampi(level, ENEMY_LEVEL_MIN, ENEMY_LEVEL_MAX)
	var pos := pit_spawn_position(_spawn_counter)
	var to_center := arena_to_global(PIT_CENTER) - pos
	var yaw := atan2(-to_center.x, -to_center.z)
	_spawn_counter += 1
	var e: Node = null
	if ArenaMonster.kind_config(type).is_empty():
		if director == null:
			return null
		var h := director.spawn_at(pos, yaw, type, lvl, 1000 + _spawn_counter, 0.0)
		if h.is_in_group(ArenaMonster.GROUP_CORPSE):
			h.remove_from_group(ArenaMonster.GROUP_CORPSE)
		if not h.has_meta(&"arena_corpse_hook"):
			h.set_meta(&"arena_corpse_hook", true)
			h.died.connect(func() -> void:
				if is_instance_valid(h) and h.is_dead:
					h.add_to_group(ArenaMonster.GROUP_CORPSE))
		e = h
	else:
		e = ArenaMonster.spawn(get_parent(), type, pos, yaw, lvl, 1000 + _spawn_counter)
	if e != null:
		arena_enemies.append(e)
		enemy_spawned.emit(e)
	return e


func drop_carcass() -> Node3D:
	var c := ArenaCarcass.new()
	c.name = "Padlina"
	var parent: Node = get_parent() if get_parent() != null else self
	parent.add_child(c)
	var ang := float(_spawn_counter) * 1.7 + 0.9
	c.global_position = arena_to_global(PIT_CENTER + Vector3(cos(ang) * 2.0, 0.0, sin(ang) * 2.0))
	_spawn_counter += 1
	arena_enemies.append(c)
	return c


## Usuwa wszystkich wrogow areny (zywych i martwych) oraz padline. Zwraca liczbe usunietych wrogow.
func clear_enemies() -> int:
	var n := 0
	for e in arena_enemies:
		if not is_instance_valid(e):
			continue
		n += 1
		if e is ArenaMonster or e is ArenaCarcass:
			e.call("consume")
		elif director != null and e is EnemyCombatant and director.active.has(e):
			if e.is_in_group(ArenaMonster.GROUP_CORPSE):
				e.remove_from_group(ArenaMonster.GROUP_CORPSE)
			director._release(e)
		elif e is Node:
			(e as Node).queue_free()
	arena_enemies.clear()
	for m in get_tree().get_nodes_in_group(ArenaMonster.GROUP_MONSTERS):
		if m is ArenaMonster and m.global_position.distance_to(global_position) < ARENA_RADIUS_CHECK:
			(m as ArenaMonster).consume()
	return n


# --- teleportacja --------------------------------------------------------------------------------------------

func _teleport(pos: Vector3, yaw: float) -> void:
	if player == null:
		return
	player.global_position = pos
	player.velocity = Vector3.ZERO
	player.rotation.y = yaw
	if player.fpp_camera != null:
		player.fpp_camera.pitch = 0.0
		player.fpp_camera.rotation.x = 0.0


func _player_camera() -> Camera3D:
	if player != null and player.fpp_camera != null and player.fpp_camera.camera != null and player.fpp_camera.camera.is_inside_tree():
		return player.fpp_camera.camera
	return null


func _get_arena_env() -> Environment:
	if _arena_env != null:
		return _arena_env
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.02, 0.02, 0.05)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.58, 0.8)
	e.ambient_light_energy = 0.9
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.tonemap_exposure = 1.05
	e.glow_enabled = true
	e.glow_intensity = 0.5
	e.glow_bloom = 0.04
	e.fog_enabled = false
	e.ssao_enabled = true
	e.ssao_intensity = 1.2
	_arena_env = e
	return e


func _restore_world_state() -> void:
	var cam := _player_camera()
	if cam != null and _saved_env_valid:
		cam.environment = _saved_env
	_saved_env_valid = false
	_saved_env = null
	for l in _hidden_lights:
		if is_instance_valid(l):
			l.visible = true
	_hidden_lights.clear()


## Wejscie do areny (z portalu w jaskini): swiat jest wylaczany z oswietlenia, kamera dostaje wlasne Environment.
func enter_arena() -> bool:
	if player == null or player.is_dead or _use_cd > 0.0:
		return false
	if not in_arena:
		_saved_pos = player.global_position
		_saved_yaw = player.rotation.y
		var cam := _player_camera()
		if cam != null:
			_saved_env = cam.environment
			_saved_env_valid = true
			cam.environment = _get_arena_env()
		var root := get_parent()
		if root != null:
			for n in root.get_children():
				if n is DirectionalLight3D and (n as DirectionalLight3D).visible:
					(n as DirectionalLight3D).visible = false
					_hidden_lights.append(n as DirectionalLight3D)
		in_arena = true
	_use_cd = 0.8
	_teleport(arena_to_global(ENTRY_LOCAL), 0.0)
	if hud != null:
		hud.set_status("", true)
	entered_arena.emit()
	return true


## Powrot do jaskini (portal powrotny): wrogowie areny znikaja, swiat odzyskuje oswietlenie i Environment.
func exit_arena() -> bool:
	if player == null or _use_cd > 0.0:
		return false
	clear_enemies()
	_restore_world_state()
	in_arena = false
	_use_cd = 0.8
	if cave_portal != null and is_instance_valid(cave_portal):
		_teleport(_cave_portal_exit, _cave_portal_exit_yaw)
	else:
		_teleport(_saved_pos, _saved_yaw)
	if hud != null:
		hud.set_status("", false)
	left_arena.emit()
	return true


func _on_player_died() -> void:
	# po smierci reżyser wrogow odradza gracza na punkcie startowym swiata — areny nie dotyczy
	pass


# --- interakcja ----------------------------------------------------------------------------------------------

func _look_ray() -> Array:
	var origin := Vector3.ZERO
	var dir := Vector3.FORWARD
	var cam := _player_camera()
	if cam != null:
		origin = cam.global_position
		dir = -cam.global_basis.z
	elif player != null:
		origin = player.global_position + Vector3(0.0, 1.5, 0.0)
		dir = -player.global_basis.z
	return [origin, dir]


## Przycisk lub portal, na ktory patrzy promien (origin, dir), w zasiegu interact_range; null, gdy nic.
func pick_interactable(origin: Vector3, dir: Vector3) -> Node3D:
	if not is_inside_tree():
		return null
	var q := PhysicsRayQueryParameters3D.create(origin, origin + dir.normalized() * interact_range, LAYER_INTERACT)
	q.collide_with_areas = false
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return null
	var c := hit.get("collider") as Node3D
	return c if c != null and c.has_meta(&"arena_action") else null


func _on_interact() -> void:
	if player == null or player.is_dead:
		return
	var r := _look_ray()
	var body := pick_interactable(r[0], r[1])
	if body != null:
		press(StringName(body.get_meta(&"arena_action")), body.get_meta(&"arena_arg", 0))


func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint() or player == null:
		return
	_use_cd = maxf(0.0, _use_cd - delta)
	if in_arena and player.global_position.distance_to(global_position) > ARENA_RADIUS_CHECK + 80.0:
		# gracz odrodzony przez swiat poza arena: sprzatanie stanu areny
		clear_enemies()
		_restore_world_state()
		in_arena = false
		if hud != null:
			hud.set_status("", false)
		left_arena.emit()
	var near_cave := cave_portal != null and is_instance_valid(cave_portal) and player.global_position.distance_to(cave_portal.global_position) < 12.0
	if in_arena or near_cave:
		var r := _look_ray()
		var body := pick_interactable(r[0], r[1])
		if body != _looked:
			_set_highlight(_looked, false)
			_looked = body
			_set_highlight(_looked, true)
		if hud != null:
			hud.set_prompt("F - %s" % String(_looked.get_meta(&"arena_label", "")) if _looked != null else "")
	elif _looked != null:
		_set_highlight(_looked, false)
		_looked = null
		if hud != null:
			hud.set_prompt("")
	if in_arena:
		_label_t -= delta
		if _label_t <= 0.0:
			_label_t = 0.2
			_refresh_texts()


func _set_highlight(body: Node3D, on: bool) -> void:
	if body == null or not is_instance_valid(body):
		return
	var mi := body.get_node_or_null("Bryla") as MeshInstance3D
	if mi != null:
		mi.material_override = _glow_mat(Color(1.0, 0.85, 0.3), 2.6) if on else _glow_mat(Color(0.25, 0.4, 0.95), 1.1)


func _refresh_texts() -> void:
	for e in board_labels:
		var l := e["label"] as Label3D
		if is_instance_valid(l):
			l.text = String((e["getter"] as Callable).call())
	if hud == null or player == null:
		return
	var p := player.progression
	var attrs := PackedStringArray()
	for a in ArenaCheats.attribute_order():
		attrs.append("%s %d" % [CharacterProgression.ability_name(a), p.get_attribute(a)])
	hud.set_status("ARENA TRENINGOWA\nPoziom %d   XP %d/%d   Punkty nauki %d   Perki %d\nHP %d/%d   Kondycja %d/%d%s\n%s\nWrog: poz. %d, %s   zywych: %d" % [
		p.level, int(p.xp), int(p.xp_to_next()), p.unspent_points, p.perk_points,
		int(player.current_hp), int(player.max_hp), int(player.stamina.current), int(player.stamina.max_stamina),
		"   [NIESMIERTELNY]" if player.god_mode else "", "  ".join(attrs), enemy_level, type_display_name(), alive_count()], true)
