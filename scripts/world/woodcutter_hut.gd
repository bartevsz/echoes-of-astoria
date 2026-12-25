class_name WoodcutterHut
extends Node3D

## Chata drwala (scenes/world/woodcutter_hut.tscn, budowana przez scripts/tools/build_woodcutter_hut.gd z modeli
## assets/models/woodcutter_hut/). Scenę można postawić w dowolnym miejscu i obrocie; początek to grunt pośrodku domu,
## przód (drzwi) patrzy w +Z. Skrypt nakłada materiały, zawiesza drzwi (F), pali w palenisku
## i trzyma zwierzynę poza domem.

const DATA := "res://data/world/woodcutter_hut.json"
const DOOR_SCENE := "res://assets/models/woodcutter_hut/woodcutter_door.glb"
const FLAME_SHADER := "res://shaders/castle_flame.gdshader"
const DOOR_Z := 2.22                  # płaszczyzna skrzydła w otworze [m]
const USE_RANGE := 2.6
const LOG_ALBEDO := "res://assets/textures/woodcutter_hut/log_weathered_albedo.png"
const LOG_NORMAL := "res://assets/textures/woodcutter_hut/log_weathered_normal.png"
const VIEW_DOT := 0.55

var door: CastleDoor = null
var player: PlayerController = null
var _prompt: Label = null
var _data: Dictionary = {}
var _guarded: bool = false
var _wall_block: Dictionary = {}       # postać na schodach -> jej wcześniejsze floor_block_on_wall


func _ready() -> void:
	_data = JSON.parse_string(FileAccess.get_file_as_string(DATA))
	_clear_undergrowth()
	_materials()
	_build_door()
	_build_fire()
	_build_stair_zone()
	_build_prompt()


## Rośliny lasu, których korona sięga przez ściany albo dach (rosły tam, zanim stanął dom), znikają tylko w grze,
## zanim świat (rodzic, gotowy później) zbuduje z nich siatki roślin; razem z drzewem znika kolizja jego pnia.
## Pliku mapy nie rusza.
func _clear_undergrowth() -> void:
	var woods := get_parent().get_node_or_null("Las") if get_parent() != null else null
	if woods == null:
		return
	var gone: Array[Vector3] = []
	for n: Node in woods.find_children("*", "MeshInstance3D", true, false):
		var plant := n as MeshInstance3D
		if plant.mesh == null:
			continue
		var box := plant.transform * plant.get_aabb()
		var reach := maxf(box.size.x, box.size.z) * 0.45
		var at := transform.affine_inverse() * plant.position
		if absf(at.x) < float(_data["outer"][1][0]) + reach and absf(at.z) < float(_data["outer"][1][1]) + reach:
			gone.append(plant.position)
			plant.get_parent().remove_child(plant)
			plant.queue_free()
	var trunks := woods.get_node_or_null("Pnie")
	if trunks == null:
		return
	for n: Node in trunks.get_children():
		var trunk := n as CollisionShape3D
		for at in gone:
			if trunk != null and Vector2(trunk.position.x - at.x, trunk.position.z - at.z).length() < 0.2:
				trunks.remove_child(trunk)
				trunk.queue_free()
				break


func _materials() -> void:
	var model := get_node("Model")
	CastleMaterials.apply_to(model)
	BuildingMaterials.apply_to(model, true)
	for child in get_node("Wnetrze").get_children():
		CastleMaterials.apply_to(child)
	# Bale: własna, zwietrzała tekstura ze słojami wzdłuż bala; reszta dębu (deski w środku) bez zmian.
	var logs := StandardMaterial3D.new()
	logs.albedo_texture = load(LOG_ALBEDO)
	logs.normal_enabled = true
	logs.normal_texture = load(LOG_NORMAL)
	logs.roughness = 0.96
	logs.metallic_specular = 0.25
	_override(model.find_child("Sciany", true, false), "M_Castle_Oak", logs)
	# Latarnia przy drzwiach: jej własny cień rysował na ścianie ostre kliny.
	for n: Node in get_node("Wnetrze/Latarnia").find_children("*", "MeshInstance3D", true, false):
		(n as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## Powierzchnie o nazwie `slot` pod `root` dostają materiał `material`.
func _override(root: Node, slot: String, material: Material) -> void:
	var mi := root as MeshInstance3D
	if mi != null and mi.mesh != null:
		for i in mi.mesh.get_surface_count():
			var own := mi.mesh.surface_get_material(i)
			if own != null and own.resource_name == slot:
				mi.set_surface_override_material(i, material)
	for child in root.get_children():
		_override(child, slot, material)


func _build_door() -> void:
	var x0 := float(_data["door"][0])
	var x1 := float(_data["door"][1])
	var width := float(_data["door_leaf"][0])
	var height := float(_data["door_leaf"][1])
	var thresh := float(_data["threshold_z"])
	door = CastleDoor.new()
	door.name = "Drzwi"
	door.id = "chata_drwala"
	door.kind = "drzwi"
	door.width = width
	door.height = height
	door.middle = Vector3((x0 + x1) * 0.5, thresh, DOOR_Z)
	door.axis = Vector3(0.0, 0.0, 1.0)
	door.half_depth = 0.04
	door.fixed_side = -1              # do środka
	add_child(door)
	var body := AnimatableBody3D.new()
	body.name = "Skrzydlo"
	body.sync_to_physics = false
	body.position = Vector3(x0 + 0.008, thresh + 0.008, DOOR_Z)
	var mesh := (load(DOOR_SCENE) as PackedScene).instantiate()
	body.add_child(mesh)
	CastleMaterials.apply_to(mesh)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(width, height - 0.02, 0.07)
	shape.shape = box
	shape.position = Vector3(width * 0.5, height * 0.5, 0.0)
	body.add_child(shape)
	door.add_leaf(body, shape, 1)


func _build_fire() -> void:
	var h: Array = _data["hearth"]
	var x := (float(h[0][0]) + float(h[1][0])) * 0.5
	var z := -(float(h[0][1]) + 0.3)          # tuż za licem paleniska
	var y := float(_data["floor_z"]) + 0.12
	var mat := ShaderMaterial.new()
	mat.shader = load(FLAME_SHADER)
	mat.set_shader_parameter("energy", 2.4)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tongue(st, Vector3(0.0, 0.0, 0.0), 0.17, 0.50, 0.0)
	_tongue(st, Vector3(0.17, -0.02, 0.04), 0.12, 0.34, 0.31)
	_tongue(st, Vector3(-0.16, -0.02, -0.03), 0.13, 0.40, 0.63)
	st.set_material(mat)
	var flames := MeshInstance3D.new()
	flames.name = "Plomien"
	flames.mesh = st.commit()
	flames.position = Vector3(x, y, z)
	flames.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flames.visibility_range_end = 60.0
	add_child(flames)
	_light("OgienSwiatlo", Vector3(x, y + 0.45, z + 0.35), Color(1.0, 0.6, 0.28), 2.6, 7.0, true)
	# Chata nie ma okien: słabe światło pod poddaszem i nad schodami, lampka przy posłaniu, latarnia przy drzwiach.
	var loft := float(_data["stair"]["loft_z"])
	_light("WnetrzeSwiatlo", Vector3(0.0, 1.85, 0.6), Color(1.0, 0.74, 0.48), 0.6, 4.5, false)
	_light("SchodySwiatlo", Vector3(-1.7, 3.3, 0.5), Color(1.0, 0.74, 0.5), 0.95, 5.0, false)
	_light("ZakretSwiatlo", Vector3(-1.75, 2.6, -1.0), Color(1.0, 0.74, 0.5), 0.45, 3.0, false)
	_light("LampkaSwiatlo", Vector3(2.55, loft + 1.0, -0.35), Color(1.0, 0.72, 0.42), 1.0, 5.0, true)
	_light("LatarniaSwiatlo", Vector3(float(_data["door"][0]) - 0.42, 2.0, 2.75), Color(1.0, 0.78, 0.55), 0.55, 3.2, true)


func _light(node_name: String, at: Vector3, color: Color, energy: float, reach: float, flicker: bool) -> void:
	var light: OmniLight3D = FlickerLight.new() if flicker else OmniLight3D.new()
	light.name = node_name
	light.position = at
	light.light_color = color
	light.light_energy = energy
	light.omni_range = reach
	light.shadow_enabled = true
	light.distance_fade_enabled = true
	light.distance_fade_begin = 28.0
	light.distance_fade_length = 8.0
	light.distance_fade_shadow = 18.0
	if light is FlickerLight:
		(light as FlickerLight).base_energy = energy
		(light as FlickerLight).phase = at.x * 2.3
	add_child(light)


## Język ognia dla shaders/castle_flame.gdshader (jak w build_castle_scene.gd).
func _tongue(st: SurfaceTool, base: Vector3, r: float, h: float, phase: float) -> void:
	const ROWS := 4
	for k in ROWS:
		for c: Vector2i in [Vector2i(0, 0), Vector2i(1, 1), Vector2i(1, 0), Vector2i(0, 0), Vector2i(0, 1), Vector2i(1, 1)]:
			var v := float(k + c.y) / ROWS
			var side := (c.x - 0.5) * 2.0 * r
			st.set_color(Color(phase, 0.0, 0.0))
			st.set_uv(Vector2(c.x, v))
			st.set_uv2(Vector2(side, 0.0))
			st.set_normal(Vector3.UP)
			st.add_vertex(base + Vector3(side, v * h, side * 0.5))


## Na schodach postać dociśnięta do ścianki albo poręczy stawała w miejscu (floor_block_on_wall na pochylni
## z załamaniami). W obrębie schodów blokada jest wyłączona, po zejściu wraca poprzednie ustawienie.
func _build_stair_zone() -> void:
	var zone := Area3D.new()
	zone.name = "StrefaSchodow"
	zone.collision_layer = 0
	zone.collision_mask = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2.4, 3.6, 3.3)
	shape.shape = box
	shape.position = Vector3(-1.9, 1.8, -0.6)
	zone.add_child(shape)
	zone.body_entered.connect(_stair_entered)
	zone.body_exited.connect(_stair_exited)
	add_child(zone)


func _stair_entered(body: Node3D) -> void:
	var walker := body as CharacterBody3D
	if walker == null or _wall_block.has(walker):
		return
	_wall_block[walker] = walker.floor_block_on_wall
	walker.floor_block_on_wall = false


func _stair_exited(body: Node3D) -> void:
	var walker := body as CharacterBody3D
	if walker != null and _wall_block.has(walker):
		walker.floor_block_on_wall = _wall_block[walker]
		_wall_block.erase(walker)


## Czy punkt świata leży w obrysie domu powiększonym o `margin`.
func covers(x: float, z: float, margin: float = 0.0) -> bool:
	var local := global_transform.affine_inverse() * Vector3(x, global_position.y, z)
	var o: Array = _data["outer"]
	return absf(local.x) <= float(o[1][0]) + margin and absf(local.z) <= float(o[1][1]) + margin


func _guard_wildlife() -> void:
	var world := get_parent()
	while world != null and not world is WorldMapWorld:
		world = world.get_parent()
	if world == null or (world as WorldMapWorld).wildlife == null:
		return
	_guarded = true
	var wildlife := (world as WorldMapWorld).wildlife
	var before := wildlife.blocked_fn
	wildlife.blocked_fn = func(x: float, z: float) -> bool:
		return bool(before.call(x, z)) or covers(x, z, 1.2)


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


func _physics_process(_delta: float) -> void:
	if not _guarded:
		_guard_wildlife()
	if not is_instance_valid(player):
		player = null
		var p := get_tree().get_first_node_in_group("player") as PlayerController
		if p == null:
			return
		bind_player(p)
	_prompt.text = door.prompt() if can_use() else ""


func use() -> void:
	if can_use():
		door.toggle(player.global_position)


## Drzwi w zasięgu i w polu widzenia gracza, niezasłonięte ścianą.
func can_use() -> bool:
	if player == null or player.is_dead or door == null:
		return false
	var eye := player.global_position + Vector3(0.0, 1.56, 0.0)
	var look := -player.global_basis.z
	if player.fpp_camera != null and player.fpp_camera.camera != null:
		look = -player.fpp_camera.camera.global_basis.z
	var at := door.nearest_point(eye)
	var to := at - eye
	var d := to.length()
	if d > USE_RANGE:
		return false
	if d <= 0.35:
		return true
	if to.normalized().dot(look) < VIEW_DOT:
		return false
	var q := PhysicsRayQueryParameters3D.create(eye, at - to * (0.06 / d), 1)
	var skip := door.body_rids()
	skip.append(player.get_rid())
	q.exclude = skip
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()
