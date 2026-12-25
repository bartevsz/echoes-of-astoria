extends RefCounted

## Zabezpieczenie broni i rąk gracza w FPP przed przenikaniem przez geometrię świata (23.12):
## materiały ze ściśniętą głębią (Godot: z_clip_scale). Obraz na ekranie, światło i cienie bez zmian,
## zmienia się tylko test głębi: broń i ręce są zawsze przed ścianą, wozem i mostem, a między sobą
## zachowują kolejność (ta sama skala). Tylko gracz FPP, przeciwnicy bez zmian.
## Uwaga: efekty świata w kontakcie z ostrzem (iskry, smugi) są rysowane za bronią.

const Z_SCALE: float = 0.1
const BODY_SHADER: Shader = preload("res://shaders/fpp_viewmodel_body.gdshader")

static var _weapon_cache: Dictionary = {}  # materiał źródłowy -> kopia z z_clip_scale
static var _body_cache: Dictionary = {}


static func _meshes(root: Node) -> Array[Node]:
	var out := root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		out.append(root)
	return out


static func apply_to_weapon(model: Node) -> void:
	for n in _meshes(model):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var src := mi.get_active_material(s) as BaseMaterial3D
			if src == null or src.use_z_clip_scale:
				continue
			if not _weapon_cache.has(src):
				var m := src.duplicate() as BaseMaterial3D
				m.use_z_clip_scale = true
				m.z_clip_scale = Z_SCALE
				_weapon_cache[src] = m
			mi.set_surface_override_material(s, _weapon_cache[src])


## Widok śmierci (kamera poza ciałem): broń wraca do zwykłej głębi, po ożywieniu znów jest ściśnięta.
static func set_weapons_clipped(on: bool) -> void:
	for m: BaseMaterial3D in _weapon_cache.values():
		m.use_z_clip_scale = on


static func apply_to_body(rig: Node) -> void:
	for n in _meshes(rig):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var src := mi.get_active_material(s) as BaseMaterial3D
			if src == null:
				continue
			if not _body_cache.has(src):
				var m := ShaderMaterial.new()
				m.shader = BODY_SHADER
				m.set_shader_parameter("albedo", src.albedo_color)
				m.set_shader_parameter("roughness", src.roughness)
				m.set_shader_parameter("metallic", src.metallic)
				m.set_shader_parameter("specular", src.metallic_specular)
				m.set_shader_parameter("z_scale", Z_SCALE)
				_body_cache[src] = m
			mi.set_surface_override_material(s, _body_cache[src])


## Czy każda widoczna powierzchnia pod root ma włączone zabezpieczenie (testy).
static func is_protected(root: Node) -> bool:
	var count := 0
	for n in _meshes(root):
		var mi := n as MeshInstance3D
		if mi.mesh == null or mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
			continue
		for s in mi.mesh.get_surface_count():
			var m := mi.get_active_material(s)
			if m is BaseMaterial3D and (m as BaseMaterial3D).use_z_clip_scale and (m as BaseMaterial3D).z_clip_scale < 1.0:
				count += 1
			elif m is ShaderMaterial and (m as ShaderMaterial).shader == BODY_SHADER:
				count += 1
			else:
				return false
	return count > 0
