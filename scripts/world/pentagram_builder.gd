@tool
class_name PentagramBuilder
extends RefCounted

## Generator geometrii areny-pentagramu (wolany przez przycisk w PentagramArena albo narzedzie scripts/tools/build_pentagram_arena.gd).
## Buduje pod wezlem `Geometria`: Drogi, Hub, Sciany, Sale (PentagramRoom) i dekoracje — wszystko jako zwykle wezly
## z ustawionym `owner`, wiec po zapisie sceny kazdy element mozna przesuwac, usuwac i podmieniac w edytorze.
## Materialy PBR (tekstury terrain_v2) sa zapisywane jako pliki .tres w res://scenes/world/pentagram/materials/ i
## NIE sa nadpisywane przy ponownym generowaniu (Twoje zmiany materialow zostaja). Woda: istniejacy materials/water.tres.
## Rekwizyty to instancje istniejacych modeli (assets/models/props, structures), swiatla migocza (FlickerLight).

const OUT_DIR := "res://scenes/world/pentagram"
const MAT_DIR := OUT_DIR + "/materials"
const TEX := "res://assets/textures/terrain_v2/"
const PROPS := "res://assets/models/props/"
const STRUCT := "res://assets/models/structures/"
const LAYER_INTERACT: int = 1 << 7
const LIGHT_FADE_BEGIN: float = 85.0
const LIGHT_FADE_LEN: float = 30.0

const H := PentagramLayout.WALL_HEIGHT
const T := PentagramLayout.WALL_THICK

## Motywy sal: podloga, sciany, kolor poswiaty i swiatla, kolory wiru bramy.
const THEMES: Array[Dictionary] = [
	{"floor": "cobblestone", "floor_tint": Color(0.86, 0.68, 0.50), "wall": "castle_stone", "wall_tint": Color(0.80, 0.62, 0.48),
		"glow": Color(1.0, 0.62, 0.22), "light": Color(1.0, 0.66, 0.32), "pa": Color(1.0, 0.45, 0.10), "pb": Color(1.0, 0.92, 0.45)},
	{"floor": "volcanic_obsidian", "floor_tint": Color(0.88, 0.66, 0.62), "wall": "castle_stone", "wall_tint": Color(0.64, 0.40, 0.36),
		"glow": Color(1.0, 0.25, 0.12), "light": Color(1.0, 0.32, 0.16), "pa": Color(0.9, 0.08, 0.04), "pb": Color(1.0, 0.62, 0.20)},
	{"floor": "cliff_slate", "floor_tint": Color(0.80, 0.90, 1.0), "wall": "castle_stone", "wall_tint": Color(0.50, 0.58, 0.80),
		"glow": Color(0.35, 0.65, 1.0), "light": Color(0.70, 0.82, 1.0), "pa": Color(0.18, 0.40, 1.0), "pb": Color(0.70, 0.95, 1.0)},
	{"floor": "wetland_peat", "floor_tint": Color(0.60, 0.68, 0.48), "wall": "moss_lichen", "wall_tint": Color(0.50, 0.62, 0.45),
		"glow": Color(0.45, 1.0, 0.30), "light": Color(0.55, 1.0, 0.40), "pa": Color(0.15, 0.80, 0.15), "pb": Color(0.85, 1.0, 0.40)},
	{"floor": "river_pebbles", "floor_tint": Color(0.55, 0.74, 0.74), "wall": "moss_lichen", "wall_tint": Color(0.45, 0.64, 0.68),
		"glow": Color(0.20, 0.90, 0.95), "light": Color(0.40, 0.90, 1.0), "pa": Color(0.08, 0.65, 0.80), "pb": Color(0.60, 1.0, 0.90)},
]

var geo: Node3D = null
var owner_root: Node = null
var stats: Dictionary = {"walls": 0, "torches": 0, "lights": 0, "props": 0, "pillars": 0, "boards": 0, "buttons": 0}


# --- materialy ----------------------------------------------------------------------------------------------

static func _pbr(tex: String, uv: float, tint: Color, nscale: float = 0.85, rough: float = 0.9, metallic: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = tint
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3.ONE * uv
	m.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
	m.rim_enabled = true
	m.rim = 0.2
	m.rim_tint = 0.72
	var alb := load(TEX + tex + "_alb_ht.png") as Texture2D
	var nrm := load(TEX + tex + "_nrm_rgh.png") as Texture2D
	if alb != null:
		m.albedo_texture = alb
	if nrm != null:
		m.normal_enabled = true
		m.normal_texture = nrm
		m.normal_scale = nscale
		m.roughness_texture = nrm
		m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_ALPHA
	m.roughness = rough
	m.metallic = metallic
	return m


static func _glow(col: Color, energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = energy
	m.roughness = 0.4
	return m


static func _define(key: String) -> Material:
	if key.begins_with("r") and key.length() > 3 and key[1].is_valid_int() and key[2] == "_":
		var th: Dictionary = THEMES[int(key[1])]
		match key.substr(3):
			"floor":
				return _pbr(th["floor"], 0.26, th["floor_tint"], 0.9, 0.9)
			"wall":
				return _pbr(th["wall"], 0.28, th["wall_tint"], 0.85, 0.9)
			"glow":
				return _glow(th["glow"], 1.5)
			"portal":
				var sm := ShaderMaterial.new()
				sm.shader = load("res://shaders/arena_portal.gdshader") as Shader
				sm.set_shader_parameter("color_a", th["pa"])
				sm.set_shader_parameter("color_b", th["pb"])
				return sm
			"flame":
				return _glow(th["light"], 2.4)
	match key:
		"road":
			return _pbr("cobblestone", 0.30, Color(0.86, 0.83, 0.80), 0.9, 0.95)
		"hub":
			return _pbr("castle_stone", 0.20, Color(0.88, 0.88, 0.96), 0.7, 0.85)
		"hub_glow":
			return _glow(Color(0.55, 0.62, 1.0), 1.0)
		"hub_inlay":
			return _pbr("castle_stone", 0.30, Color(0.62, 0.68, 1.0), 0.8, 0.7)
		"wall":
			return _pbr("castle_stone", 0.28, Color(0.76, 0.77, 0.85), 0.85, 0.92)
		"plinth":
			return _pbr("volcanic_obsidian", 0.30, Color(0.46, 0.47, 0.52), 0.85, 0.7)
		"cornice":
			return _pbr("castle_stone", 0.30, Color(0.42, 0.43, 0.48), 0.85, 0.9)
		"pillar":
			return _pbr("castle_stone", 0.36, Color(0.92, 0.92, 1.0), 0.85, 0.9)
		"quest_plinth":
			return _pbr("castle_stone", 0.45, Color(1.0, 1.0, 1.1), 0.85, 0.85)
		"board":
			return _pbr("castle_stone", 0.5, Color(0.40, 0.42, 0.54), 0.85, 0.9)
		"wood":
			return _pbr("hamlet_timber", 0.32, Color(1.0, 0.85, 0.70), 0.82, 0.92)
		"iron":
			return _pbr("volcanic_obsidian", 0.48, Color(0.32, 0.34, 0.38), 0.55, 0.52, 0.72)
		"rock":
			return _pbr("cliff_slate", 0.30, Color(0.85, 0.88, 0.85), 0.9, 0.95)
		"ground":
			return _pbr("muddy_road_dirt", 0.10, Color(0.20, 0.22, 0.19), 0.7, 1.0)
		"bone":
			var b := StandardMaterial3D.new()
			b.albedo_color = Color(0.78, 0.74, 0.62)
			b.roughness = 0.55
			return b
		"flesh":
			var f := StandardMaterial3D.new()
			f.albedo_color = Color(0.35, 0.12, 0.10)
			f.roughness = 0.7
			return f
		"mist":
			var mm := ShaderMaterial.new()
			mm.shader = load("res://shaders/ground_mist.gdshader") as Shader
			mm.set_shader_parameter("mist_color", Color(0.62, 0.78, 0.74))
			mm.set_shader_parameter("opacity", 0.26)
			return mm
		"btn":
			return _glow(Color(0.25, 0.4, 0.95), 1.1)
		"board_glow":
			return _glow(Color(0.4, 0.5, 1.0), 1.2)
	push_error("PentagramBuilder: nieznany material %s" % key)
	return StandardMaterial3D.new()


## Material z pliku .tres (zapisywany przy pierwszym uzyciu; istniejacy plik jest zachowany wraz ze zmianami uzytkownika).
static func material(key: String) -> Material:
	var path := "%s/%s.tres" % [MAT_DIR, key]
	if ResourceLoader.exists(path):
		return load(path) as Material
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(MAT_DIR))
	var m := _define(key)
	var err := ResourceSaver.save(m, path)
	if err != OK:
		push_warning("PentagramBuilder: nie zapisano materialu %s (%d), uzywam kopii w pamieci" % [path, err])
		return m
	return load(path) as Material


# --- narzedzia wezlow ---------------------------------------------------------------------------------------

func _node(parent: Node, node_name: String, pos: Vector3 = Vector3.ZERO, yaw: float = 0.0) -> Node3D:
	var n := Node3D.new()
	n.name = node_name
	n.position = pos
	n.rotation.y = yaw
	parent.add_child(n)
	return n


func _mesh(parent: Node, node_name: String, mesh: Mesh, mat: Material, pos: Vector3 = Vector3.ZERO, yaw: float = 0.0, shadows: bool = true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation.y = yaw
	if not shadows:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


func _box_mesh(size: Vector3) -> BoxMesh:
	var bm := BoxMesh.new()
	bm.size = size
	return bm


## StaticBody3D z siatka i kolizja (jedno cialo = jedna czesc: latwo przesunac w edytorze).
func _body(parent: Node, node_name: String, mesh: Mesh, shape: Shape3D, mat: Material, pos: Vector3, yaw: float = 0.0, shadows: bool = true) -> StaticBody3D:
	var b := StaticBody3D.new()
	b.name = node_name
	b.position = pos
	b.rotation.y = yaw
	parent.add_child(b)
	if mesh != null:
		_mesh(b, "Mesh", mesh, mat, Vector3.ZERO, 0.0, shadows)
	if shape != null:
		var cs := CollisionShape3D.new()
		cs.name = "Kolizja"
		cs.shape = shape
		b.add_child(cs)
	return b


func _box_body(parent: Node, node_name: String, size: Vector3, mat: Material, pos: Vector3, yaw: float = 0.0, collide: bool = true) -> StaticBody3D:
	var bs: BoxShape3D = null
	if collide:
		bs = BoxShape3D.new()
		bs.size = size
	return _body(parent, node_name, _box_mesh(size), bs, mat, pos, yaw)


func _cyl_mesh(r_top: float, r_bot: float, height: float, segs: int) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = r_top
	c.bottom_radius = r_bot
	c.height = height
	c.radial_segments = segs
	c.rings = 1
	return c


func _light(parent: Node, node_name: String, pos: Vector3, col: Color, energy: float, rng: float, flicker: float = 0.0, fade: bool = true) -> OmniLight3D:
	var l: OmniLight3D
	if flicker > 0.0:
		var fl := FlickerLight.new()
		fl.base_energy = energy
		fl.flicker = flicker
		fl.phase = float(stats["lights"]) * 1.43
		l = fl
	else:
		l = OmniLight3D.new()
	l.name = node_name
	l.position = pos
	l.light_color = col
	l.light_energy = energy
	l.omni_range = rng
	l.omni_attenuation = 1.5
	l.shadow_enabled = false
	if fade:
		l.distance_fade_enabled = true
		l.distance_fade_begin = LIGHT_FADE_BEGIN
		l.distance_fade_length = LIGHT_FADE_LEN
	parent.add_child(l)
	stats["lights"] += 1
	return l


static func _aabb_of(n: Node, xf: Transform3D, acc: Array) -> void:
	var t := xf
	if n is Node3D:
		t = xf * (n as Node3D).transform
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		var a: AABB = t * (n as MeshInstance3D).mesh.get_aabb()
		acc[0] = a if acc[0] == null else (acc[0] as AABB).merge(a)
	for c in n.get_children():
		_aabb_of(c, t, acc)


## Rekwizyt: instancja modelu glb w wezle-uchwycie z prostopadloscienna kolizja (rozmiar z siatki).
func _prop(parent: Node, node_name: String, file: String, pos: Vector3, yaw: float = 0.0, scl: float = 1.0, collide: bool = true) -> Node3D:
	var packed := load(file) as PackedScene
	if packed == null:
		push_error("PentagramBuilder: brak modelu %s" % file)
		return null
	var holder := _node(parent, node_name, pos, yaw)
	var inst := packed.instantiate() as Node3D
	inst.name = file.get_file().get_basename()
	inst.scale = Vector3.ONE * scl
	holder.add_child(inst)
	if collide:
		var acc: Array = [null]
		_aabb_of(inst, Transform3D.IDENTITY, acc)
		var ab: AABB = acc[0] if acc[0] != null else AABB()
		if ab.size.y > 0.3 and ab.size.x > 0.1:
			var sb := StaticBody3D.new()
			sb.name = "Kolizja"
			holder.add_child(sb)
			var cs := CollisionShape3D.new()
			var bs := BoxShape3D.new()
			bs.size = ab.size
			cs.shape = bs
			cs.position = ab.get_center()
			sb.add_child(cs)
	stats["props"] += 1
	return holder


func _torch(parent: Node, node_name: String, pos: Vector3, yaw: float, col: Color, energy: float = 3.8, rng: float = 17.0) -> Node3D:
	var h := _prop(parent, node_name, STRUCT + "standing_torch.glb", pos + Vector3(0.0, 0.35, 0.0), yaw, 1.0, true)
	if h != null:
		_light(h, "Swiatlo", Vector3(0.0, 2.85, 0.0), col, energy, rng, 0.34)
		stats["torches"] += 1
	return h


func _lantern(parent: Node, node_name: String, pos: Vector3, yaw: float, col: Color, energy: float = 3.4, rng: float = 15.0) -> Node3D:
	var h := _prop(parent, node_name, STRUCT + "village_lantern.glb", pos + Vector3(0.0, 0.35, 0.0), yaw, 1.0, true)
	if h != null:
		_light(h, "Swiatlo", Vector3(0.0, 2.7, -0.7), col, energy, rng, 0.16)
	return h


func _brazier(parent: Node, node_name: String, pos: Vector3, col: Color, flame_mat: Material, energy: float = 3.2, rng: float = 16.0) -> Node3D:
	var h := _prop(parent, node_name, PROPS + "stone_brazier.glb", pos, 0.0, 1.0, true)
	if h != null:
		var cone := _cyl_mesh(0.0, 0.26, 0.55, 8)
		_mesh(h, "Plomien", cone, flame_mat, Vector3(0.0, 1.12, 0.0), 0.0, false)
		_light(h, "Swiatlo", Vector3(0.0, 1.6, 0.0), col, energy, rng, 0.38)
	return h


func _label(parent: Node, text: String, pos: Vector3, size_px: int, col: Color, node_name: String = "") -> Label3D:
	var l := Label3D.new()
	if not node_name.is_empty():
		l.name = node_name
	l.text = text
	l.font_size = size_px
	l.pixel_size = 0.0034
	l.outline_size = 10
	l.modulate = col
	l.position = pos
	parent.add_child(l)
	return l


func _own(n: Node) -> void:
	n.owner = owner_root
	if not n.scene_file_path.is_empty() and n != geo:
		return  # instancja modelu: jej dzieci naleza do zapisanej sceny glb
	for c in n.get_children():
		_own(c)


# --- punkt wejscia -------------------------------------------------------------------------------------------

func build(container: Node3D, owner_node: Node) -> Dictionary:
	geo = container
	owner_root = owner_node
	_build_ground()
	_build_roads()
	_build_hub()
	_build_rooms()
	_build_walls()
	for c in geo.get_children():
		_own(c)
	var count := 0
	var stack: Array[Node] = [geo]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		count += 1
		if n.scene_file_path.is_empty() or n == geo:
			stack.append_array(n.get_children())
	stats["nodes"] = count
	return stats


func _build_ground() -> void:
	var g := _node(geo, "Otoczenie")
	var plane := PlaneMesh.new()
	plane.size = Vector2(420.0, 420.0)
	_mesh(g, "Podloze_widoczne", plane, material("ground"), Vector3(0.0, -1.2, 0.0), 0.0, false)
	# siatka bezpieczenstwa: gdyby gracz jakims cudem wypadl, laduje tu zamiast spadac w nieskonczonosc
	var bs := BoxShape3D.new()
	bs.size = Vector3(420.0, 1.0, 420.0)
	_body(g, "Dno_bezpieczenstwa", null, bs, null, Vector3(0.0, -10.5, 0.0))


# --- drogi ------------------------------------------------------------------------------------------------------

func _build_roads() -> void:
	var roads := _node(geo, "Drogi")
	for i in 5:
		var a := PentagramLayout.tip(i)
		var b := PentagramLayout.chord_end(i)
		var mid := (a + b) * 0.5
		var d := (b - a).normalized()
		var yaw := atan2(-d.y, d.x)
		var size := Vector3(a.distance_to(b), PentagramLayout.FLOOR_THICK, PentagramLayout.ROAD_WIDTH)
		var nm := "Droga_%d_%s__%s" % [i, PentagramLayout.ROOM_NODE_NAMES[i], PentagramLayout.ROOM_NODE_NAMES[(i + 2) % 5]]
		_box_body(roads, nm, size, material("road"), Vector3(mid.x, -PentagramLayout.FLOOR_THICK * 0.5 - PentagramLayout.ROAD_DROP, mid.y), yaw)


# --- hub ---------------------------------------------------------------------------------------------------------

func _build_hub() -> void:
	var hub := _node(geo, "Hub")
	var rc := PentagramLayout.hub_circumradius()
	var cm := _cyl_mesh(rc, rc, PentagramLayout.FLOOR_THICK, 5)
	_body(hub, "Podloga_Hub", cm, cm.create_convex_shape(true, false), material("hub"), Vector3(0.0, -PentagramLayout.FLOOR_THICK * 0.5, 0.0))
	# listwy swiecace wzdluz bokow piecioboku (os drog) i gwiazda wpisana w posadzke
	var trims := _node(hub, "Listwy")
	var hp := PentagramLayout.hub_polygon()
	for k in hp.size():
		var a := hp[k]
		var b := hp[(k + 1) % hp.size()]
		var d := (b - a).normalized()
		_mesh(trims, "Listwa_%d" % k, _box_mesh(Vector3(a.distance_to(b), 0.012, 0.22)), material("hub_glow"),
			Vector3((a.x + b.x) * 0.5, 0.008, (a.y + b.y) * 0.5), atan2(-d.y, d.x), false)
	var star := _node(hub, "Gwiazda_w_posadzce")
	var sr := 15.5
	for k in 5:
		var a0 := PentagramLayout.tip_angle(k) + PI
		var a1 := PentagramLayout.tip_angle(k + 2) + PI
		var pa := Vector2(cos(a0), sin(a0)) * sr
		var pb := Vector2(cos(a1), sin(a1)) * sr
		var d := (pb - pa).normalized()
		_mesh(star, "Ramie_%d" % k, _box_mesh(Vector3(pa.distance_to(pb), 0.012, 0.2)), material("hub_glow"),
			Vector3((pa.x + pb.x) * 0.5, 0.01, (pa.y + pb.y) * 0.5), atan2(-d.y, d.x), false)
	_mesh(star, "Tarcza_srodek", _cyl_mesh(5.4, 5.4, 0.014, 48), material("hub_inlay"), Vector3(0.0, 0.009, 0.0), 0.0, false)
	var ring := TorusMesh.new()
	ring.inner_radius = 5.3
	ring.outer_radius = 5.5
	ring.rings = 48
	ring.ring_segments = 6
	var rn := _mesh(star, "Pierscien_srodek", ring, material("hub_glow"), Vector3(0.0, 0.012, 0.0), 0.0, false)
	rn.scale = Vector3(1.0, 0.06, 1.0)
	# punkt startu gracza
	var spawn := Marker3D.new()
	spawn.name = "PlayerSpawn"
	spawn.position = Vector3(0.0, 0.0, 0.0)
	hub.add_child(spawn)
	# strefa zlecen: puste cokoly i znaczniki QUEST_* (bez wrogow, bez NPC)
	var quest := _node(hub, "QUEST_Strefa")
	for k in 5:
		var a := PentagramLayout.tip_angle(k)
		var pos := Vector3(cos(a), 0.0, sin(a)) * 11.0
		var yaw := PentagramLayout.room_yaw(k)
		var pl := _node(quest, "QUEST_Cokol_%d" % (k + 1), pos, yaw)
		_box_body(pl, "Podstawa", Vector3(1.5, 0.9, 1.5), material("quest_plinth"), Vector3(0.0, 0.45, 0.0))
		_box_body(pl, "Blat", Vector3(1.8, 0.16, 1.8), material("plinth"), Vector3(0.0, 0.98, 0.0))
		var mk := Marker3D.new()
		mk.name = "QUEST_Znacznik_%d" % (k + 1)
		mk.position = Vector3(0.0, 1.06, 0.0)
		pl.add_child(mk)
	for k in 3:
		var a := PI * 0.5 + TAU * float(k) / 3.0
		var sp := Marker3D.new()
		sp.name = "QUEST_Miejsce_%d" % (k + 1)
		sp.position = Vector3(cos(a), 0.0, sin(a)) * 5.0
		quest.add_child(sp)
	# paleniska w poblizu wyjsc (naroza piecioboku) i pochodnie
	var fx := _node(hub, "Oswietlenie")
	# po dwa paleniska po bokach kazdego wyjscia (os narozy zostaje wolna)
	for k in 5:
		for sd in 2:
			var a := PentagramLayout.tip_angle(k) + PI + deg_to_rad(16.0) * (1.0 if sd == 0 else -1.0)
			var pos := Vector3(cos(a), 0.0, sin(a)) * 19.5
			_brazier(fx, "Palenisko_%d_%s" % [k + 1, "a" if sd == 0 else "b"], pos, Color(0.62, 0.72, 1.0), material("hub_glow"), 4.0, 18.0)
	_light(fx, "Swiatlo_centralne", Vector3(0.0, 7.0, 0.0), Color(0.75, 0.8, 1.0), 3.2, 40.0, 0.0, false)
	# ozdoby przy scianach: lawki i kamienie runiczne na dwoch bokach bez tablic
	var deco := _node(hub, "Dekoracje")
	for k in [2, 3]:
		var a := PentagramLayout.tip_angle(k)
		var yaw := PentagramLayout.room_yaw(k)
		var base := Vector3(cos(a), 0.0, sin(a)) * 22.2
		var side := Vector3(-sin(a), 0.0, cos(a))
		_prop(deco, "Lawka_%d" % k, PROPS + "stone_bench.glb", base, yaw)
		_prop(deco, "Kamien_runiczny_%d_a" % k, PROPS + "runestone.glb", base + side * 5.5, yaw)
		_prop(deco, "Kamien_runiczny_%d_b" % k, PROPS + "runestone.glb", base - side * 5.5, yaw)
	# tablice: Postac (przed graczem), Atrybuty, Wrogowie (wszystkie sale)
	var boards := _node(hub, "Tablice")
	_build_character_board(boards, 0)
	_build_attribute_board(boards, 1)
	_build_enemy_board(boards, 4)


func _board_on_hub_wall(parent: Node, k: int, node_name: String, title: String, rows: Array[Dictionary]) -> void:
	var a := PentagramLayout.tip_angle(k)
	var pos := Vector3(cos(a), 0.0, sin(a)) * 23.1
	_make_board(parent, node_name, title, rows, pos, PentagramLayout.room_yaw(k), "")


func _build_character_board(parent: Node, k: int) -> void:
	var rows: Array[Dictionary] = [
		{"key": "learn", "text": "Punkty nauki", "buttons": [_btn("+5", 0.95, 0.62, &"learn", 5, "Punkty nauki +5"), _btn("+25", 1.75, 0.62, &"learn", 25, "Punkty nauki +25")]},
		{"key": "perk", "text": "Punkty perkow", "buttons": [_btn("+1", 0.95, 0.62, &"perk", 1, "Punkty perkow +1"), _btn("+5", 1.75, 0.62, &"perk", 5, "Punkty perkow +5")]},
		{"key": "level", "text": "Poziom", "buttons": [_btn("+1", 0.15, 0.55, &"level", 1, "Poziom +1"), _btn("+5", 0.8, 0.55, &"level", 5, "Poziom +5"),
			_btn("+10", 1.45, 0.55, &"level", 10, "Poziom +10"), _btn("+25", 2.1, 0.55, &"level", 25, "Poziom +25")]},
		{"key": "", "text": "Reset postaci (poz. 1)", "buttons": [_btn("RESET", 1.55, 1.4, &"reset", null, "Reset postaci")]},
		{"key": "", "text": "Pelne HP i kondycja", "buttons": [_btn("LECZ", 1.55, 1.4, &"heal", null, "Pelne HP i kondycja")]},
		{"key": "god", "text": "Niesmiertelnosc", "buttons": [_btn("PRZELACZ", 1.55, 1.4, &"god", null, "Niesmiertelnosc (przelacz)")]},
		{"key": "hp", "text": "HP", "buttons": []},
	]
	_board_on_hub_wall(parent, k, "TablicaPostac", "POSTAC", rows)


func _build_attribute_board(parent: Node, k: int) -> void:
	var rows: Array[Dictionary] = []
	for attr in CharacterProgression.ALL_ATTRIBUTES:
		rows.append({"key": "attr:%s" % String(attr), "text": CharacterProgression.ability_name(attr), "buttons": [
			_btn("+1", 0.95, 0.62, &"attr", [attr, 1], "%s +1" % CharacterProgression.ability_name(attr)),
			_btn("+10", 1.75, 0.62, &"attr", [attr, 10], "%s +10" % CharacterProgression.ability_name(attr))]})
	_board_on_hub_wall(parent, k, "TablicaAtrybuty", "ATRYBUTY", rows)


func _build_enemy_board(parent: Node, k: int) -> void:
	var rows: Array[Dictionary] = [
		{"key": "all_level", "text": "Poziom wrogow (wszystkie sale)", "buttons": [_btn("-5", 0.35, 0.5, &"all_level", -5, "Poziom wrogow -5 (wszystkie sale)"), _btn("-1", 0.95, 0.5, &"all_level", -1, "Poziom wrogow -1 (wszystkie sale)"),
			_btn("+1", 1.55, 0.5, &"all_level", 1, "Poziom wrogow +1 (wszystkie sale)"), _btn("+5", 2.15, 0.5, &"all_level", 5, "Poziom wrogow +5 (wszystkie sale)")]},
		{"key": "", "text": "Odnow wrogow w salach", "buttons": [_btn("ODNOW", 2.05, 1.1, &"all_respawn", null, "Odnow wrogow we wszystkich salach")]},
		{"key": "all_alive", "text": "Wrogowie", "buttons": [_btn("USUN", 2.05, 1.1, &"all_clear", null, "Usun wszystkich wrogow")]},
	]
	_board_on_hub_wall(parent, k, "TablicaWrogowie", "WROGOWIE", rows)


# --- tablice z przyciskami (te same wymiary co w TrainingArena) -----------------------------------------------

func _btn(text: String, x: float, w: float, action: StringName, arg: Variant, prompt: String) -> Dictionary:
	return {"t": text, "x": x, "w": w, "action": action, "arg": arg, "prompt": prompt}


func _row_y(rows: int, row: int) -> float:
	var h := 0.55 + 0.32 * float(rows) + 0.2
	return 0.25 + h - 0.85 - 0.32 * float(row)


func _make_board(parent: Node, node_name: String, title: String, rows: Array[Dictionary], pos: Vector3, yaw: float, room_name: String) -> Node3D:
	var board := _node(parent, node_name, pos, yaw)
	var n := rows.size()
	var h := 0.55 + 0.32 * float(n) + 0.2
	_box_body(board, "Plyta", Vector3(4.6, h, 0.3), material("board"), Vector3(0.0, 0.25 + h * 0.5, 0.0))
	_box_body(board, "Cokol", Vector3(4.9, 0.25, 0.7), material("plinth"), Vector3(0.0, 0.125, 0.15))
	var tsize := 72 if title.length() <= 10 else (56 if title.length() <= 14 else 44)
	_label(board, title, Vector3(0.0, 0.25 + h - 0.3, 0.17), tsize, Color(0.7, 0.8, 1.0), "Tytul")
	_mesh(board, "Listwa", _box_mesh(Vector3(4.2, 0.03, 0.02)), material("board_glow"), Vector3(0.0, 0.25 + h - 0.55, 0.16), 0.0, false)
	for r in n:
		var row: Dictionary = rows[r]
		var y := _row_y(n, r)
		var lab := _label(board, String(row["text"]), Vector3(-2.15, y, 0.17), 40, Color(0.85, 0.92, 1.0), "Wiersz_%d" % r)
		lab.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		if not String(row["key"]).is_empty():
			lab.set_meta(&"row", StringName(row["key"]))
			if not room_name.is_empty():
				lab.set_meta(&"arena_room", room_name)
		for bd: Dictionary in row["buttons"]:
			_make_button(board, bd, Vector3(float(bd["x"]), y, 0.2), room_name)
	stats["boards"] += 1
	return board


func _make_button(board: Node, bd: Dictionary, pos: Vector3, room_name: String) -> void:
	var body := StaticBody3D.new()
	body.name = "Przycisk_%s_%s" % [String(bd["action"]), String(bd["t"]).replace("+", "p").replace("-", "m")]
	body.collision_layer = LAYER_INTERACT
	body.collision_mask = 0
	body.position = pos
	body.set_meta(&"arena_action", bd["action"])
	body.set_meta(&"arena_arg", bd["arg"] if bd["arg"] != null else 0)
	body.set_meta(&"arena_label", bd["prompt"])
	if not room_name.is_empty():
		body.set_meta(&"arena_room", room_name)
	board.add_child(body)
	var cs := CollisionShape3D.new()
	cs.name = "Kolizja"
	var bs := BoxShape3D.new()
	bs.size = Vector3(float(bd["w"]), 0.27, 0.3)
	cs.shape = bs
	body.add_child(cs)
	_mesh(body, "Bryla", _box_mesh(Vector3(float(bd["w"]), 0.25, 0.14)), material("btn"), Vector3.ZERO, 0.0, false)
	var lab := _label(body, String(bd["t"]), Vector3(0.0, 0.0, 0.085), 40, Color(1, 1, 1), "Napis")
	lab.outline_size = 8
	stats["buttons"] += 1


# --- sciany -------------------------------------------------------------------------------------------------------

static func _ring_area(ring: PackedVector2Array) -> float:
	var s := 0.0
	for k in ring.size():
		var a := ring[k]
		var b := ring[(k + 1) % ring.size()]
		s += a.x * b.y - b.x * a.y
	return s * 0.5


## Usuwa wierzcholki prawie wspolliniowe i zdublowane.
static func _simplify(ring: PackedVector2Array) -> PackedVector2Array:
	var pts: Array[Vector2] = []
	for p in ring:
		if pts.is_empty() or pts[pts.size() - 1].distance_to(p) > 0.05:
			pts.append(p)
	if pts.size() > 1 and pts[0].distance_to(pts[pts.size() - 1]) <= 0.05:
		pts.pop_back()
	var changed := true
	while changed and pts.size() > 3:
		changed = false
		for k in pts.size():
			var a := pts[(k + pts.size() - 1) % pts.size()]
			var b := pts[k]
			var c := pts[(k + 1) % pts.size()]
			var cr := (b - a).normalized().cross((c - b).normalized())
			if absf(cr) < 0.002:
				pts.remove_at(k)
				changed = true
				break
	return PackedVector2Array(pts)


func _build_walls() -> void:
	var walls := _node(geo, "Sciany")
	var pillars := _node(geo, "Filary")
	var torches := _node(geo, "Pochodnie_przy_scianach")
	var rings := PentagramLayout.walkable_rings()
	var all: Array[PackedVector2Array] = [rings["outer"]]
	for h in rings["holes"]:
		all.append(h)
	var wi := 0
	for ri in all.size():
		var ring := _simplify(all[ri])
		var is_outer := ri == 0
		var left_walkable := (_ring_area(ring) > 0.0) == is_outer
		var n := ring.size()
		for k in n:
			var a := ring[k]
			var b := ring[(k + 1) % n]
			var prev := ring[(k + n - 1) % n]
			var next := ring[(k + 2) % n]
			var d := (b - a).normalized()
			var left := Vector2(-d.y, d.x)
			var out := -left if left_walkable else left
			var len_ab := a.distance_to(b)
			var d_prev := (a - prev).normalized()
			var d_next := (next - b).normalized()
			var cross_a := d_prev.cross(d)
			var cross_b := d.cross(d_next)
			var convex_a := (cross_a > 0.0) == left_walkable
			var convex_b := (cross_b > 0.0) == left_walkable
			var ext_a := T if convex_a else 0.0
			var ext_b := T if convex_b else 0.0
			var length := len_ab + ext_a + ext_b
			var center := a + d * ((len_ab + ext_b - ext_a) * 0.5) + out * (T * 0.5)
			var yaw := atan2(-d.y, d.x)
			var s := 1.0 if (out - left).length() < 0.01 else -1.0  # znak osi lokalnej +Z wzgledem normalnej zewnetrznej
			var mid_world := (a + b) * 0.5
			var room := PentagramLayout.nearest_room(mid_world)
			var themed := mid_world.distance_to(PentagramLayout.tip(room)) < PentagramLayout.ROOM_RADIUS[room] + 1.5
			var wall_mat: Material = material("r%d_wall" % room) if themed else material("wall")
			var body := StaticBody3D.new()
			body.name = "Sciana_%03d" % wi
			body.position = Vector3(center.x, (H - 0.5) * 0.5, center.y)
			body.rotation.y = yaw
			walls.add_child(body)
			var bs := BoxShape3D.new()
			bs.size = Vector3(length, H + 0.5, T)
			var cs := CollisionShape3D.new()
			cs.name = "Kolizja"
			cs.shape = bs
			body.add_child(cs)
			_mesh(body, "Mur", _box_mesh(Vector3(length, H + 0.5, T)), wall_mat)
			var inward := -s  # kierunek lokalnego Z ku stronie chodzonej
			_mesh(body, "Cokol", _box_mesh(Vector3(length + 0.1, 0.8, T + 0.3)), material("plinth"), Vector3(0.0, -(H + 0.5) * 0.5 + 0.5 + 0.4, inward * 0.15))
			_mesh(body, "Gzyms", _box_mesh(Vector3(length + 0.2, 0.5, T + 0.5)), material("cornice"), Vector3(0.0, H * 0.5 + 0.3, inward * 0.25))
			stats["walls"] += 1
			wi += 1
			# pochodnie wzdluz dluzszych scian
			if len_ab >= 9.0:
				var cnt := maxi(1, int(len_ab / 17.0))
				for q in cnt:
					var f := (float(q) + 0.5) / float(cnt)
					var p := a + d * (len_ab * f) - out * 0.55
					var col: Color = THEMES[room]["light"] if themed else Color(1.0, 0.62, 0.28)
					_torch(torches, "Pochodnia_%03d" % int(stats["torches"]), Vector3(p.x, 0.0, p.y), atan2(-out.x, -out.y), col, 3.8, 17.0)
		# filary w wierzcholkach otworow (naroza wejsc do sal i wyjsc z huba)
		if not is_outer:
			for k in n:
				var v := ring[k]
				var room2 := PentagramLayout.nearest_room(v)
				var pb := _body(pillars, "Filar_%d_%d" % [ri, k], _cyl_mesh(0.72, 0.85, H + 0.8, 14), _cyl_shape(0.85, H + 0.8), material("pillar"), Vector3(v.x, (H + 0.8) * 0.5 - 0.4, v.y))
				_mesh(pb, "Pierscien", _cyl_mesh(0.9, 0.9, 0.16, 14), material("r%d_glow" % room2) if v.distance_to(PentagramLayout.tip(room2)) < 20.0 else material("hub_glow"), Vector3(0.0, 2.6 - (H + 0.8) * 0.5 + 0.4, 0.0), 0.0, false)
				stats["pillars"] += 1


func _cyl_shape(r: float, h: float) -> CylinderShape3D:
	var s := CylinderShape3D.new()
	s.radius = r
	s.height = h
	return s


# --- sale -----------------------------------------------------------------------------------------------------------

func _build_rooms() -> void:
	var rooms := _node(geo, "Sale")
	for i in 5:
		var room := PentagramRoom.new()
		room.name = PentagramLayout.ROOM_NODE_NAMES[i]
		var xf := PentagramLayout.room_transform(i)
		room.transform = xf
		room.room_index = i
		room.room_title = PentagramLayout.ROOM_NAMES[i]
		rooms.add_child(room)
		_room_common(room, i)
		match i:
			0:
				_room_blades(room)
			1:
				_room_heavy(room)
			2:
				_room_range(room)
			3:
				_room_ghoul(room)
			4:
				_room_drowner(room)


func _spawns(room: Node3D, pts: Array[Vector2]) -> void:
	var holder := _node(room, "Punkty")
	var k := 1
	for p in pts:
		var m := Marker3D.new()
		m.name = "Spawn_%d" % k
		m.position = Vector3(p.x, 0.05, p.y)
		m.rotation.y = PI  # patrzy ku wejsciu (lokalne +Z)
		holder.add_child(m)
		k += 1


func _room_common(room: PentagramRoom, i: int) -> void:
	var th: Dictionary = THEMES[i]
	var n: int = PentagramLayout.ROOM_SIDES[i]
	var r: float = PentagramLayout.ROOM_RADIUS[i]
	var a := PentagramLayout.room_apothem(i)
	var cm := _cyl_mesh(r, r, PentagramLayout.FLOOR_THICK, n)
	_body(room, "Podloga", cm, cm.create_convex_shape(true, false), material("r%d_floor" % i), Vector3(0.0, -PentagramLayout.FLOOR_THICK * 0.5, 0.0), PI / float(n))
	# krag walki z runicznym pierscieniem
	var inlay := _node(room, "Krag_walki")
	_mesh(inlay, "Tarcza", _cyl_mesh(8.0, 8.0, 0.014, 48), material("plinth"), Vector3(0.0, 0.009, -2.0), 0.0, false)
	var tor := TorusMesh.new()
	tor.inner_radius = 7.85
	tor.outer_radius = 8.05
	tor.rings = 48
	tor.ring_segments = 6
	var tn := _mesh(inlay, "Pierscien", tor, material("r%d_glow" % i), Vector3(0.0, 0.013, -2.0), 0.0, false)
	tn.scale = Vector3(1.0, 0.06, 1.0)
	# brama z wirem na scianie w glebi
	var gate := _node(room, "Brama", Vector3(0.0, 0.0, -(a - 0.35)))
	_box_body(gate, "SlupL", Vector3(0.7, 6.0, 0.6), material("pillar"), Vector3(-2.6, 3.0, 0.0))
	_box_body(gate, "SlupP", Vector3(0.7, 6.0, 0.6), material("pillar"), Vector3(2.6, 3.0, 0.0))
	_box_body(gate, "Nadproze", Vector3(5.9, 0.8, 0.7), material("pillar"), Vector3(0.0, 6.2, 0.0))
	var quad := QuadMesh.new()
	quad.size = Vector2(4.5, 5.6)
	_mesh(gate, "Wir", quad, material("r%d_portal" % i), Vector3(0.0, 3.0, 0.05), 0.0, false)
	_light(gate, "Swiatlo_bramy", Vector3(0.0, 3.0, 1.6), th["light"], 1.8, 12.0, 0.1)
	# swiatla sali: centralne + cztery paleniska
	var fx := _node(room, "Oswietlenie")
	_light(fx, "Swiatlo_centralne", Vector3(0.0, 5.5, -1.5), th["light"], 2.6, 28.0, 0.0, false)
	for k in 4:
		var ang := PI * 0.25 + float(k) * PI * 0.5
		var bp := Vector3(sin(ang), 0.0, cos(ang)) * (a * 0.72)
		_brazier(fx, "Palenisko_%d" % (k + 1), bp, th["light"], material("r%d_flame" % i), 4.4, 16.0)
	# tablica sterowania salą na lewej scianie (normalna najblizsza kierunkowi -X)
	var best_k := 0
	var best_d := INF
	for k in n:
		var ang := float(k) * TAU / float(n)
		var dd := absf(wrapf(ang - PI * 1.5, -PI, PI))
		if dd < best_d:
			best_d = dd
			best_k = k
	var ang_b := float(best_k) * TAU / float(n)
	var nrm := Vector3(sin(ang_b), 0.0, cos(ang_b))
	var rows: Array[Dictionary] = [
		{"key": "room_level", "text": "Poziom wrogow", "buttons": [_btn("-5", 0.35, 0.5, &"room_level", -5, "Poziom wrogow -5"), _btn("-1", 0.95, 0.5, &"room_level", -1, "Poziom wrogow -1"),
			_btn("+1", 1.55, 0.5, &"room_level", 1, "Poziom wrogow +1"), _btn("+5", 2.15, 0.5, &"room_level", 5, "Poziom wrogow +5")]},
		{"key": "room_alive", "text": "Zywych", "buttons": [_btn("ODNOW", 2.05, 1.1, &"room_respawn", null, "Odnow wrogow w tej sali")]},
		{"key": "room_auto", "text": "Auto-odnawianie", "buttons": [_btn("PRZELACZ", 1.95, 1.3, &"room_auto", null, "Auto-odnawianie (przelacz)")]},
		{"key": "", "text": "Usun wrogow z sali", "buttons": [_btn("USUN", 2.05, 1.1, &"room_clear", null, "Usun wrogow z tej sali")]},
		{"key": "", "text": "Pelne HP i kondycja", "buttons": [_btn("LECZ", 2.05, 1.1, &"heal", null, "Pelne HP i kondycja")]},
	]
	if i == 3:
		rows.append({"key": "", "text": "Padlina (dla ghula)", "buttons": [_btn("RZUC", 2.05, 1.1, &"room_carcass", null, "Rzuc padline dla ghula")]})
	_make_board(room, "Panel_sali", PentagramLayout.ROOM_NAMES[i].to_upper(), rows, nrm * (a - 0.3), ang_b + PI, String(room.name))


func _wall_z(room_i: int) -> float:
	return -(PentagramLayout.room_apothem(room_i) - 1.0)


func _pillar(parent: Node, node_name: String, pos: Vector2, r: float, h: float, mat: Material) -> StaticBody3D:
	return _body(parent, node_name, _cyl_mesh(r * 0.9, r, h, 12), _cyl_shape(r, h), mat, Vector3(pos.x, h * 0.5, pos.y))


func _room_blades(room: PentagramRoom) -> void:
	room.enemy_types = [&"sword_1h", &"dagger", &"sword_1h", &"dagger"]
	var props := _node(room, "Rekwizyty")
	var wz := _wall_z(0)
	for k in 3:
		_prop(props, "Stojak_na_bron_%d" % (k + 1), PROPS + "weapon_rack.glb", Vector3(-6.0 + 6.0 * float(k), 0.0, wz), 0.0)
	_prop(props, "Skrzynia_1", PROPS + "crate.glb", Vector3(10.5, 0.0, -11.0), 0.3)
	_prop(props, "Skrzynia_2", PROPS + "crate.glb", Vector3(11.5, 0.0, -10.0), -0.2)
	_prop(props, "Beczka_1", PROPS + "barrel.glb", Vector3(-10.5, 0.0, -11.0))
	_prop(props, "Beczka_2", PROPS + "barrel.glb", Vector3(-11.4, 0.0, -9.8))
	_prop(props, "Pien_do_rabania_1", PROPS + "chopping_block.glb", Vector3(11.0, 0.0, 2.0))
	_prop(props, "Pien_do_rabania_2", PROPS + "chopping_block.glb", Vector3(10.0, 0.0, 6.0))
	_spawns(room, [Vector2(-5.0, -6.0), Vector2(5.0, -6.0), Vector2(-8.0, -1.0), Vector2(8.0, -1.0)])


func _room_heavy(room: PentagramRoom) -> void:
	room.enemy_types = [&"axe", &"sword_2h", &"axe", &"sword_2h"]
	var props := _node(room, "Rekwizyty")
	var wz := _wall_z(1)
	_prop(props, "Stojak_na_bron_1", PROPS + "weapon_rack.glb", Vector3(-4.0, 0.0, wz), 0.0)
	_prop(props, "Stojak_na_bron_2", PROPS + "weapon_rack.glb", Vector3(4.0, 0.0, wz), 0.0)
	_prop(props, "Kowadlo_1", PROPS + "anvil_stump.glb", Vector3(-9.0, 0.0, -12.0), 0.4)
	_prop(props, "Kowadlo_2", PROPS + "anvil_stump.glb", Vector3(9.0, 0.0, -12.0), -0.4)
	_prop(props, "Pien_1", PROPS + "chopping_block.glb", Vector3(12.0, 0.0, -5.0))
	_prop(props, "Pien_2", PROPS + "chopping_block.glb", Vector3(13.0, 0.0, 2.0))
	_prop(props, "Pien_3", PROPS + "chopping_block.glb", Vector3(-12.5, 0.0, -9.0))
	var pm := material("pillar")
	var pp: Array[Vector2] = [Vector2(-11.0, -9.0), Vector2(11.0, -9.0), Vector2(-11.0, 4.0), Vector2(11.0, 4.0)]
	for k in 4:
		_pillar(props, "Filar_%d" % (k + 1), pp[k], 0.9, H, pm)
	_spawns(room, [Vector2(-5.0, -7.0), Vector2(5.0, -7.0), Vector2(-8.0, -2.0), Vector2(8.0, -2.0)])


func _room_range(room: PentagramRoom) -> void:
	room.enemy_types = [&"crossbow", &"crossbow", &"crossbow", &"crossbow"]
	var props := _node(room, "Oslony")
	var pm := material("pillar")
	var pts: Array[Vector2] = [Vector2(-9.0, -1.0), Vector2(9.0, -1.0), Vector2(-4.5, 5.0), Vector2(4.5, 5.0), Vector2(0.0, -4.5), Vector2(-13.0, -8.0), Vector2(13.0, -8.0)]
	for k in pts.size():
		_pillar(props, "Filar_oslonowy_%d" % (k + 1), pts[k], 0.85, 3.4, pm)
	var wm := material("wood")
	_box_body(props, "Barykada_1", Vector3(3.0, 1.2, 0.6), wm, Vector3(-3.4, 0.6, 2.0))
	_box_body(props, "Barykada_1b", Vector3(3.0, 1.2, 0.6), wm, Vector3(3.4, 0.6, 2.0))
	_box_body(props, "Barykada_2", Vector3(3.0, 1.2, 0.6), wm, Vector3(-7.0, 0.6, -6.0), 0.5)
	_box_body(props, "Barykada_3", Vector3(3.0, 1.2, 0.6), wm, Vector3(7.0, 0.6, -6.0), -0.5)
	_prop(props, "Skrzynia_1", PROPS + "crate.glb", Vector3(14.0, 0.0, -14.0), 0.2)
	_prop(props, "Skrzynia_2", PROPS + "crate.glb", Vector3(-14.0, 0.0, -14.0), -0.2)
	_prop(props, "Skrzynia_3", PROPS + "crate.glb", Vector3(14.9, 0.0, -13.2), 0.5)
	var fx := room.get_node("Oswietlenie")
	var col: Color = THEMES[2]["light"]
	for k in 4:
		var sx := -1.0 if k % 2 == 0 else 1.0
		var sz := -1.0 if k < 2 else 1.0
		_lantern(fx, "Latarnia_%d" % (k + 1), Vector3(sx * 16.5, 0.0, sz * 9.0), 0.0, col)
	_spawns(room, [Vector2(-9.0, -15.0), Vector2(-3.0, -15.0), Vector2(3.0, -15.0), Vector2(9.0, -15.0)])


func _room_ghoul(room: PentagramRoom) -> void:
	room.enemy_types = [&"ghul"]
	room.carcasses_per_wave = 2
	var props := _node(room, "Legowisko")
	var rock := material("rock")
	var bone := material("bone")
	var flesh := material("flesh")
	var rocks: Array[Vector3] = [Vector3(-9.0, -9.0, 1.5), Vector3(10.0, -8.0, 1.8), Vector3(-11.0, 5.0, 1.3), Vector3(11.0, 6.0, 1.6), Vector3(0.0, -14.5, 1.9)]
	for k in rocks.size():
		var rr := rocks[k]
		var cm := _cyl_mesh(rr.z * 0.55, rr.z, rr.z * 1.5, 6)
		_body(props, "Glaz_%d" % (k + 1), cm, cm.create_convex_shape(true, false), rock, Vector3(rr.x, rr.z * 0.75, rr.y), float(k) * 0.7)
	# kosci i padliny (wylacznie dekoracja; funkcjonalna padline rzuca sala przy fali)
	var spots: Array[Vector2] = [Vector2(-6.0, -12.0), Vector2(7.0, -11.5), Vector2(-3.0, 6.0), Vector2(9.0, 1.0), Vector2(-11.5, -3.0)]
	for k in spots.size():
		var holder := _node(props, "Kosci_%d" % (k + 1), Vector3(spots[k].x, 0.0, spots[k].y), float(k) * 1.3)
		for q in 4:
			var bm := _cyl_mesh(0.03, 0.04, 0.8, 6)
			var mi := _mesh(holder, "Kosc_%d" % q, bm, bone, Vector3(-0.4 + 0.27 * float(q), 0.06, 0.1 * float(q % 2)), 0.5 * float(q), false)
			mi.rotation.z = PI * 0.5
		var skull := SphereMesh.new()
		skull.radius = 0.14
		skull.height = 0.26
		_mesh(holder, "Czaszka", skull, bone, Vector3(0.55, 0.12, 0.0), 0.0, false)
	var carc: Array[Vector2] = [Vector2(-7.0, -2.0), Vector2(6.5, 4.0), Vector2(1.5, -9.0)]
	for k in carc.size():
		var holder := _node(props, "Padlina_dekor_%d" % (k + 1), Vector3(carc[k].x, 0.0, carc[k].y), float(k) * 2.0)
		var sph := SphereMesh.new()
		sph.radius = 0.5
		sph.height = 1.0
		sph.radial_segments = 12
		sph.rings = 6
		var body := _mesh(holder, "Cialo", sph, flesh, Vector3(0.0, 0.22, 0.0), 0.0, false)
		body.scale = Vector3(1.5, 0.45, 0.8)
		for q in 4:
			var rib := _mesh(holder, "Zebro_%d" % q, _cyl_mesh(0.025, 0.03, 0.7, 6), bone, Vector3(-0.3 + 0.2 * float(q), 0.5, 0.0), 0.0, false)
			rib.rotation = Vector3(0.6, 0.0, PI * 0.5)
	_mist(room, 3, [Vector3(-6.0, 0.0, -4.0), Vector3(6.0, 0.0, 2.0), Vector3(0.0, 0.0, -10.0)])
	_spawns(room, [Vector2(-5.0, -8.0), Vector2(5.0, -8.0), Vector2(0.0, -12.5)])


func _room_drowner(room: PentagramRoom) -> void:
	room.enemy_types = [&"topielec"]
	var props := _node(room, "Rekwizyty")
	# plytka woda: istniejacy materials/water.tres, film 16 cm nad podloga (bez kolizji)
	var wm := CylinderMesh.new()
	wm.top_radius = 13.0
	wm.bottom_radius = 13.0
	wm.height = 0.02
	wm.radial_segments = 48
	wm.rings = 1
	_mesh(room, "Woda_plytka", wm, load("res://materials/water.tres") as Material, Vector3(0.0, 0.16, -1.0), 0.0, false)
	# kamienny obrzeze tafli
	var rim := TorusMesh.new()
	rim.inner_radius = 12.9
	rim.outer_radius = 13.35
	rim.rings = 48
	rim.ring_segments = 8
	var rn := _mesh(room, "Obrzeze_wody", rim, material("rock"), Vector3(0.0, 0.05, -1.0), 0.0, false)
	rn.scale = Vector3(1.0, 0.5, 1.0)
	_prop(props, "Kociol", PROPS + "cauldron.glb", Vector3(-11.0, 0.0, 9.0), 0.6)
	_prop(props, "Amfora_1", PROPS + "amphora.glb", Vector3(11.0, 0.0, 10.0))
	_prop(props, "Amfora_2", PROPS + "amphora.glb", Vector3(12.0, 0.0, 9.0))
	_prop(props, "Wory_ziarna", PROPS + "grain_sacks.glb", Vector3(-12.0, 0.0, 6.5), 0.4)
	_prop(props, "Drogowskaz", PROPS + "signpost.glb", Vector3(12.5, 0.0, 6.0), -0.5)
	var fx := room.get_node("Oswietlenie")
	var col: Color = THEMES[4]["light"]
	for k in 4:
		var ang := PI * 0.25 + float(k) * PI * 0.5
		var lp := Vector3(sin(ang), 0.0, cos(ang)) * 14.4
		if lp.z > 9.0:
			lp.z = 9.0
		_lantern(fx, "Latarnia_%d" % (k + 1), lp, ang, col)
	_mist(room, 4, [Vector3(-5.0, 0.0, -3.0), Vector3(6.0, 0.0, -6.0), Vector3(0.0, 0.0, 3.0), Vector3(-2.0, 0.0, -10.0)])
	_spawns(room, [Vector2(0.0, -7.0), Vector2(-6.0, -1.0), Vector2(6.0, -1.0)])


func _mist(room: Node3D, _i: int, spots: Array[Vector3]) -> void:
	var holder := _node(room, "Mgla")
	var q := QuadMesh.new()
	q.size = Vector2(11.0, 2.6)
	var m := material("mist")
	for k in spots.size():
		for s in 2:
			_mesh(holder, "Plachta_%d_%d" % [k, s], q, m, spots[k] + Vector3(0.0, 1.3, 0.0), float(s) * PI * 0.5 + float(k) * 0.9, false)
