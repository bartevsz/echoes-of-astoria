extends RefCounted

## Oświetlenie scen świata ustawiane w grze (bez zapisu do world_map.tscn): słońce i kaskady cieni, automatyczna
## ekspozycja, sondy odbić w klasztorze, mgła nad jeziorem i w dolinach, zasięg świateł. Środowisko (tonemap, GI,
## mgła, LUT) jest w data/world/world_map_environment.tres. Używane przez preload (bez class_name).
## TODO(blocker: B180): słońce, sondy i mgła nad wodą są nakładane dopiero w grze, więc widok edytora world_map.tscn
## ich nie pokazuje; docelowo zapisać je w scenie, gdy będzie można ją edytować.

const CAMERA_ATTRIBUTES := "res://data/world/world_map_camera_attributes.tres"
const RIVERS_PATH := "res://data/world/rivers.json"

const SUN_ENERGY: float = 1.35
const SUN_COLOR := Color(0.95, 0.93, 0.9)
const SUN_SHADOW_MAX: float = 170.0
const FILL_ENERGY: float = 0.14
## Nawa klasztoru w układzie węzła KlasztorAlaSol (jak scenes/world/sun_rays.tscn).
const NAVE_CENTER := Vector3(0.0, 3.4, 0.0)
const NAVE_SIZE := Vector3(26.0, 8.0, 14.0)
## Mgiełka nad wodą: co który punkt rzeki i jaki rozmiar.
const WATER_FOG_STEP: int = 9
const WATER_FOG_SIZE := Vector3(22.0, 5.0, 22.0)
const WATER_FOG_DENSITY: float = 0.011
## Małe światła (latarnie, okna, świece) gasną z dystansem; cienie rzucają tylko blisko.
const LIGHT_FADE_BEGIN: float = 70.0
const LIGHT_FADE_LENGTH: float = 20.0
const LIGHT_SHADOW_DISTANCE: float = 30.0


static func apply_world(world: Node3D) -> void:
	var env_node := world.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if env_node != null:
		env_node.camera_attributes = load(CAMERA_ATTRIBUTES) as CameraAttributes
	var sun := world.get_node_or_null("Sun") as DirectionalLight3D
	if sun != null:
		apply_sun(sun)
	var fill := world.get_node_or_null("SkyBounceFill") as DirectionalLight3D
	if fill != null:
		fill.light_energy = FILL_ENERGY
	var monastery := world.get_node_or_null("KlasztorAlaSol") as Node3D
	if monastery != null:
		var nave := add_probe(world, "SondaNawa", monastery.global_transform.translated_local(NAVE_CENTER), NAVE_SIZE)
		nave.interior = false
		nave.max_distance = 60.0
	add_water_fog(world)
	tune_lights(world)


## Arena-pentagram: sondy odbić w hubie i salach (mokre kamienie, metal), cienie tylko tam, gdzie coś wnoszą
## (co drugie palenisko huba, centralne światło każdej sali) i gasną z dystansem.
static func apply_arena(arena: Node3D) -> void:
	var holder := arena.get_node_or_null("Geometria") as Node3D
	if holder == null:
		return
	var hub_size := PentagramLayout.hub_circumradius() * 2.0
	add_probe(arena, "SondaHub", Transform3D(Basis.IDENTITY, Vector3(0.0, 3.5, 0.0)), Vector3(hub_size, 9.0, hub_size))
	for i in PentagramLayout.ROOM_NODE_NAMES.size():
		var tip := PentagramLayout.tip(i)
		var size := PentagramLayout.ROOM_RADIUS[i] * 2.0
		add_probe(arena, "Sonda_" + PentagramLayout.ROOM_NODE_NAMES[i], Transform3D(Basis.IDENTITY, Vector3(tip.x, 3.5, tip.y)), Vector3(size, 9.0, size))
	for n: Node in holder.find_children("Swiatlo*", "OmniLight3D", true, false):
		var light := n as OmniLight3D
		var parent_name := String(light.get_parent().name)
		var casts := (parent_name.begins_with("Palenisko_") and parent_name.ends_with("_a")) or light.name == &"Swiatlo_centralne"
		light.shadow_enabled = casts
		light.shadow_blur = 1.5
		light.distance_fade_enabled = casts
		light.distance_fade_begin = 90.0
		light.distance_fade_length = 20.0
		light.distance_fade_shadow = LIGHT_SHADOW_DISTANCE


static func apply_sun(sun: DirectionalLight3D) -> void:
	sun.light_energy = SUN_ENERGY
	sun.light_color = SUN_COLOR
	sun.light_angular_distance = 1.0
	sun.shadow_enabled = true
	sun.shadow_bias = 0.03
	sun.shadow_normal_bias = 1.4
	sun.shadow_opacity = 0.9
	sun.shadow_blur = 1.6
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_split_1 = 0.07
	sun.directional_shadow_split_2 = 0.18
	sun.directional_shadow_split_3 = 0.45
	sun.directional_shadow_blend_splits = true
	sun.directional_shadow_fade_start = 0.85
	sun.directional_shadow_max_distance = SUN_SHADOW_MAX


static func add_probe(parent: Node3D, probe_name: String, xf: Transform3D, size: Vector3) -> ReflectionProbe:
	var probe := ReflectionProbe.new()
	probe.name = probe_name
	probe.size = size
	probe.box_projection = true
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	probe.enable_shadows = false
	parent.add_child(probe)
	probe.global_transform = xf.orthonormalized()
	return probe


static func add_water_fog(world: Node3D) -> void:
	var rivers := JSON.parse_string(FileAccess.get_file_as_string(RIVERS_PATH)) as Dictionary
	var t3d := world.get_node_or_null("Terrain/Terrain3D")
	if rivers == null or t3d == null:
		return
	var mat := FogMaterial.new()
	mat.density = WATER_FOG_DENSITY
	mat.albedo = Color(0.7, 0.77, 0.86)
	mat.height_falloff = 0.35
	mat.edge_fade = 0.6
	var index := 0
	for river: Dictionary in rivers.get("rivers", []):
		var points: Array = river.get("points", [])
		# Ostatni punkt to ujście (jezioro) — zawsze dostaje mgłę.
		var picks: Array = range(4, points.size() - 1, WATER_FOG_STEP)
		picks.append(points.size() - 1)
		for i: int in picks:
			var x := float(points[i][0])
			var z := float(points[i][1])
			var h := float((t3d.get("data") as Object).call("get_height", Vector3(x, 0.0, z)))
			if is_nan(h):
				continue
			var volume := FogVolume.new()
			volume.name = "MglaWoda_%d" % index
			volume.shape = RenderingServer.FOG_VOLUME_SHAPE_ELLIPSOID
			volume.size = WATER_FOG_SIZE
			volume.material = mat
			world.add_child(volume)
			volume.global_position = Vector3(x, h + 1.0, z)
			index += 1


static func tune_lights(root: Node) -> void:
	for n: Node in root.find_children("*", "OmniLight3D", true, false):
		var light := n as OmniLight3D
		light.distance_fade_enabled = true
		light.distance_fade_begin = LIGHT_FADE_BEGIN
		light.distance_fade_length = LIGHT_FADE_LENGTH
		light.distance_fade_shadow = LIGHT_SHADOW_DISTANCE
