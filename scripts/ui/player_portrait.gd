extends Control

## Postać gracza w oknie postaci: osobny SubViewport z własnym światem 3D, ten sam model co w grze
## (CharacterAnimator + PlayerAppearance, z widoczną głową), aktualnie założona broń, spokojna postawa na cokole.
## Przeciąganie lewym przyciskiem obraca postać, kółko przybliża. Instancja powstaje raz, przy pierwszym otwarciu;
## po zamknięciu okna viewport nie renderuje, a postać nie jest animowana.

const BODY_SHADER: Shader = preload("res://shaders/fpp_viewmodel_body.gdshader")

const YAW_START := 0.35
const DISTANCE_MIN := 3.2
const DISTANCE_MAX := 5.1
const DISTANCE_START := 4.8
const CAMERA_FOV := 30.0
## Klip spokojnej postawy: nogi i biodra stąd, tułów i ręce z postawy broni.
const LEGS_CLIP := "Idle_Loop"
const POSE_LIBRARY := &"portrait"

var viewport: SubViewport = null
var camera: Camera3D = null
var turntable: Node3D = null
var animator: CharacterAnimator = null
var weapon_id: StringName = &""
var active: bool = false
var distance: float = DISTANCE_START

var _image: TextureRect = null
var _weapons: Array[Node3D] = []
## Własny odtwarzacz z własną biblioteką: klipy wspólne dla postaci zostają nietknięte.
var _pose_player: AnimationPlayer = null
var _dragging: bool = false


func _init() -> void:
	name = "PlayerPortrait"
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	mouse_default_cursor_shape = Control.CURSOR_DRAG
	tooltip_text = "Przeciągnij, aby obrócić · kółko: przybliżenie"


## Otwiera podgląd (buduje scenę za pierwszym razem) z bronią z kontrolera gracza.
func open(player: Node) -> void:
	_build()
	active = true
	animator.process_mode = Node.PROCESS_MODE_INHERIT
	var id: StringName = &""
	if player != null and is_instance_valid(player) and "weapon_controller" in player and player.get("weapon_controller") != null:
		id = player.get("weapon_controller").get("equipped_weapon_id")
	set_weapon(id)
	_resize_viewport()
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	set_process(true)


func close() -> void:
	active = false
	_dragging = false
	set_process(false)
	if viewport == null:
		return
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	animator.process_mode = Node.PROCESS_MODE_DISABLED


func is_rendering() -> bool:
	return viewport != null and viewport.render_target_update_mode != SubViewport.UPDATE_DISABLED


func rotate_by(radians: float) -> void:
	if turntable != null:
		turntable.rotation.y = wrapf(turntable.rotation.y + radians, -PI, PI)


func zoom_by(step: float) -> void:
	distance = clampf(distance + step, DISTANCE_MIN, DISTANCE_MAX)
	_place_camera()


## Model broni w dłoni (jeden; do testów).
func weapon_nodes() -> Array[Node3D]:
	return _weapons


func set_weapon(id: StringName) -> void:
	if animator == null or animator.anim_player == null:
		return
	if id != weapon_id or _weapons.is_empty():
		weapon_id = id
		for w in _weapons:
			if is_instance_valid(w):
				w.get_parent().remove_child(w)
				w.queue_free()
		_weapons.clear()
		var cfg := _weapon_cfg(id)
		var path := String(cfg.get("model", ""))
		var packed: PackedScene = load(path) as PackedScene if not path.is_empty() and ResourceLoader.exists(path) else null
		if packed != null:
			_attach(packed, animator.get_right_hand_socket(), true)
		elif id == &"crossbow":
			_attach(null, animator.get_right_hand_socket(), true)
	_play_idle()


func _weapon_cfg(id: StringName) -> Dictionary:
	if id == &"":
		return {}
	if WeaponDatabase.is_ranged(id):
		return RangedWeapon.anim_entry(animator.anim_map, id)
	return (animator.anim_map.get("weapons", {}) as Dictionary).get(String(id), {})


## Spokojna postawa: nogi z klipu bezczynności, ręce i tułów z postawy broni (tpp_idle_clip, inaczej idle_clip).
func _play_idle() -> void:
	var cfg := _weapon_cfg(weapon_id)
	var upper := String(cfg.get("tpp_idle_clip", ""))
	if not animator.has_clip(upper):
		upper = String(cfg.get("idle_clip", ""))
	var legs := LEGS_CLIP if animator.has_clip(LEGS_CLIP) else animator.resolve_locomotion_clip("idle")
	if not animator.has_clip(legs):
		legs = upper
	if not animator.has_clip(legs):
		return
	var lib := _pose_player.get_animation_library(POSE_LIBRARY)
	var key := StringName("%s_%s" % [legs, upper])
	if not lib.has_animation(key):
		lib.add_animation(key, _merged_pose(legs, upper))
	_pose_player.play("%s/%s" % [POSE_LIBRARY, key])


## Kopia klipu nóg z torami górnej części ciała z postawy broni (pierwsza klatka tej postawy + oddech z nóg).
func _merged_pose(legs: String, upper: String) -> Animation:
	var out := animator.anim_player.get_animation(legs).duplicate(true) as Animation
	out.loop_mode = Animation.LOOP_LINEAR
	if not animator.has_clip(upper) or upper == legs:
		return out
	var src := animator.anim_player.get_animation(upper)
	for t in src.get_track_count():
		var path := src.track_get_path(t)
		if path.get_subname_count() == 0:
			continue
		var bone := String(path.get_subname(0))
		if animator.is_lower_body_bone(bone) or bone == "Hips" or bone == "Root":
			continue
		var old := out.find_track(path, src.track_get_type(t))
		if old >= 0:
			out.remove_track(old)
		src.copy_track(t, out)
	return out


func _attach(packed: PackedScene, socket: Node3D, right: bool) -> void:
	if socket == null:
		return
	var holder := Node3D.new()
	holder.name = "PortraitWeapon" + ("R" if right else "L")
	holder.basis = animator.get_hand_mount_basis(right)
	holder.position = animator.get_hand_mount_offset(right)
	socket.add_child(holder)
	var model := packed.instantiate() as Node3D if packed != null else RangedWeapon.build_placeholder_model()
	holder.add_child(model)
	var grip := model.find_child("GripRight", true, false) as Node3D
	if grip != null:
		model.position = -grip.position
	_weapons.append(holder)


func _build() -> void:
	if viewport != null:
		return
	viewport = SubViewport.new()
	viewport.name = "PortraitViewport"
	viewport.own_world_3d = true
	viewport.transparent_bg = true
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	viewport.size = Vector2i(320, 430)
	add_child(viewport)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.0, 0.0, 0.0, 0.0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.45, 0.48, 0.58)
	env.ambient_light_energy = 0.7
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	viewport.add_child(world_env)

	# Światło kluczowe (miękkie, ciepłe), dopełniające (chłodne) i dwie złote kontry zza pleców.
	_light(Vector3(-32.0, 145.0, 0.0), Color(1.0, 0.93, 0.83), 1.5, true)
	_light(Vector3(-10.0, -130.0, 0.0), Color(0.62, 0.7, 0.9), 0.55, false)
	_light(Vector3(-20.0, 35.0, 0.0), Color(1.0, 0.76, 0.35), 1.9, false)
	_light(Vector3(-15.0, -45.0, 0.0), Color(1.0, 0.7, 0.3), 1.1, false)

	camera = Camera3D.new()
	camera.fov = CAMERA_FOV
	camera.near = 0.1
	viewport.add_child(camera)
	_place_camera()
	camera.current = true

	turntable = Node3D.new()
	turntable.name = "Turntable"
	turntable.rotation.y = YAW_START
	viewport.add_child(turntable)
	_build_pedestal()

	animator = CharacterAnimator.new()
	animator.name = "PortraitBody"
	animator.hide_head_before_camera = false  # pełna postać z głową
	turntable.add_child(animator)
	_full_depth_materials()
	animator.anim_player.stop()
	_pose_player = AnimationPlayer.new()
	_pose_player.name = "PortraitPose"
	_pose_player.add_animation_library(POSE_LIBRARY, AnimationLibrary.new())
	animator.anim_player.get_parent().add_child(_pose_player)
	_pose_player.root_node = animator.anim_player.root_node

	_image = TextureRect.new()
	_image.texture = viewport.get_texture()
	_image.set_anchors_preset(Control.PRESET_FULL_RECT)
	_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_image)


## Materiały gracza mają ściśniętą głębię dla widoku FPP; w podglądzie kopie ze zwykłą głębią.
func _full_depth_materials() -> void:
	var copies := {}
	for n in animator.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var src := mi.get_active_material(s) as ShaderMaterial
			if src == null or src.shader != BODY_SHADER:
				continue
			if not copies.has(src):
				var m := src.duplicate() as ShaderMaterial
				m.set_shader_parameter("z_scale", 1.0)
				copies[src] = m
			mi.set_surface_override_material(s, copies[src])


func _light(degrees: Vector3, color: Color, energy: float, shadows: bool) -> void:
	var l := DirectionalLight3D.new()
	l.rotation_degrees = degrees
	l.light_color = color
	l.light_energy = energy
	l.shadow_enabled = shadows
	l.shadow_blur = 2.0
	l.directional_shadow_max_distance = 8.0
	viewport.add_child(l)


## Cokół: niski ośmiokątny kamień ze złotą obręczą.
func _build_pedestal() -> void:
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.045, 0.055, 0.075)
	stone.roughness = 0.85
	var gold := StandardMaterial3D.new()
	gold.albedo_color = Color(0.72, 0.56, 0.26)
	gold.metallic = 0.8
	gold.roughness = 0.35
	gold.emission_enabled = true
	gold.emission = Color(0.35, 0.24, 0.07)
	for part: Array in [[0.52, 0.56, 0.1, -0.05, stone], [0.53, 0.53, 0.012, -0.004, gold], [0.5, 0.5, 0.016, 0.0, stone], [0.62, 0.66, 0.06, -0.13, stone]]:
		var mesh := CylinderMesh.new()
		mesh.top_radius = part[0]
		mesh.bottom_radius = part[1]
		mesh.height = part[2]
		mesh.radial_segments = 8
		mesh.material = part[4]
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.position.y = float(part[3]) - 0.009
		turntable.add_child(mi)


func _place_camera() -> void:
	if camera == null:
		return
	# Postać patrzy w -Z, więc kamera stoi po tej stronie.
	var t := inverse_lerp(DISTANCE_MIN, DISTANCE_MAX, distance)
	var target := Vector3(0.0, lerpf(1.1, 0.9, t), 0.0)
	camera.position = target + Vector3(0.0, 0.22, -distance)
	camera.basis = Basis.looking_at(target - camera.position, Vector3.UP)


## Rozdzielczość viewportu wg rozmiaru na ekranie (skala okna i rozciągania), żeby postać była ostra.
func _resize_viewport() -> void:
	if viewport == null or not is_inside_tree():
		return
	var screen_scale := (get_viewport().get_screen_transform() * get_global_transform_with_canvas()).get_scale()
	var px := Vector2i((size * screen_scale).round()).clamp(Vector2i(64, 64), Vector2i(2048, 2048))
	if viewport.size != px:
		viewport.size = px


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and active:
		_resize_viewport()


func _process(_delta: float) -> void:
	_resize_viewport()
	if _pose_player != null and not _pose_player.is_playing():
		_play_idle()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging = mb.pressed
			accept_event()
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_by(-0.2)
			accept_event()
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_by(0.2)
			accept_event()
	elif event is InputEventMouseMotion and _dragging:
		rotate_by((event as InputEventMouseMotion).relative.x * 0.012)
		accept_event()
