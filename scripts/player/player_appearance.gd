class_name PlayerAppearance
extends RefCounted

## Wygląd gracza: siatki z assets/models/player/player.glb (assets/blender/generate_player.py) na szkielecie
## riga z klipami (character_rig_clips.glb). Podmienia tylko siatkę manekina; szkielet, klipy, IK i gniazda
## broni zostają. Materiały z bibliotek (materials/armor, leather, player) trafiają do shadera ciała FPP
## (z_clip_scale, patrz scripts/combat/viewmodel.gd). NPC i przeciwnicy tego nie używają.

const MODEL_PATH := "res://assets/models/player/player.glb"
## viewmodel.gd nie ma class_name; ten sam shader i ta sama skala głębi co przy broni.
const VIEW_MODEL := preload("res://scripts/combat/viewmodel.gd")
const MATERIAL_DIRS := {
	"M_Metal_": "res://materials/armor/",
	"M_Leather_": "res://materials/leather/",
	"M_Player_": "res://materials/player/",
}
## Mnożnik szorstkości: natłuszczona skóra z bliska nie może wyglądać jak mokry plastik.
const ROUGHNESS_BOOST := {"M_Leather_DarkOiled": 1.45, "M_Leather_Worn": 1.15, "M_Leather_Scarred": 1.1}
const MESH_PREFIX := "Player"
## Mapy z wypieku rzeźby (UV2), po jednej parze na siatkę modelu (arms, body, head).
const FACE_PATH := "res://assets/textures/player/player_head_eyes.png"
const HEAD_AO_MIN := 0.75
const BAKE_PATH := "res://assets/textures/player/player_%s_%s.png"

static var _materials: Dictionary = {}


static func library_material(slot: String) -> StandardMaterial3D:
	for prefix: String in MATERIAL_DIRS:
		if slot.begins_with(prefix):
			var path: String = String(MATERIAL_DIRS[prefix]) + slot + ".tres"
			return load(path) as StandardMaterial3D if ResourceLoader.exists(path) else null
	return null


static func material(slot: String, part: String) -> ShaderMaterial:
	var key := part + "/" + slot
	if _materials.has(key):
		return _materials[key]
	var src := library_material(slot)
	if src == null:
		push_error("PlayerAppearance: brak materiału %s w bibliotekach" % slot)
		return null
	var m := ShaderMaterial.new()
	m.resource_name = slot
	m.shader = VIEW_MODEL.BODY_SHADER
	m.set_shader_parameter("albedo", src.albedo_color)
	m.set_shader_parameter("albedo_tex", src.albedo_texture)
	m.set_shader_parameter("normal_tex", src.normal_texture)
	m.set_shader_parameter("roughness", src.roughness * float(ROUGHNESS_BOOST.get(slot, 1.0)))
	m.set_shader_parameter("roughness_tex", src.roughness_texture)
	m.set_shader_parameter("metallic", src.metallic)
	m.set_shader_parameter("metallic_tex", src.metallic_texture)
	m.set_shader_parameter("specular", src.metallic_specular)
	m.set_shader_parameter("uv_scale", Vector2(src.uv1_scale.x, src.uv1_scale.y))
	m.set_shader_parameter("z_scale", VIEW_MODEL.Z_SCALE)
	m.set_shader_parameter("paint_tex", load(BAKE_PATH % [part, "paint"]))
	m.set_shader_parameter("sculpt_tex", load(BAKE_PATH % [part, "sculpt"]))
	m.set_shader_parameter("sculpt", 1.0)
	if part == "head":
		m.set_shader_parameter("face_tex", load(FACE_PATH))
		m.set_shader_parameter("ao_min", HEAD_AO_MIN)
		m.set_shader_parameter("under_lift", 0.8)
	_materials[key] = m
	return m


## Ubiera instancję riga: usuwa siatkę manekina i podpina siatki gracza. false = brak modelu (manekin zostaje).
static func dress(rig: Node) -> bool:
	var found := rig.find_children("*", "Skeleton3D", true, false)
	if found.is_empty() or not ResourceLoader.exists(MODEL_PATH):
		return false
	var skeleton := found[0] as Skeleton3D
	var source := (load(MODEL_PATH) as PackedScene).instantiate()
	var parts := source.find_children("*", "MeshInstance3D", true, false)
	if parts.is_empty():
		source.free()
		return false
	for n in skeleton.get_children():
		if n is MeshInstance3D:
			skeleton.remove_child(n)
			n.queue_free()
	for n: Node in parts:
		var part := n as MeshInstance3D
		var mi := MeshInstance3D.new()
		mi.name = MESH_PREFIX + String(part.name)
		mi.mesh = part.mesh
		mi.skin = part.skin
		for s in part.mesh.get_surface_count():
			mi.set_surface_override_material(s, material(part.mesh.surface_get_material(s).resource_name,
					String(part.name).to_lower()))
		skeleton.add_child(mi)
		mi.skeleton = NodePath("..")
	source.free()
	return true
