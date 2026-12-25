class_name WorldNormals
extends RefCounted

## Mapy normalne i szorstkości dla materiałów świata, które miały tylko płaski kolor (rekwizyty farmy, detale
## klasztoru, jaskinie, roślinność, pentagram). Klasa materiału wynika z nazwy; tekstury z
## assets/textures/world_detail/ (assets/blender/detail_textures.py), triplanar w układzie obiektu (bez UV).
## Kolor materiału się nie zmienia. Używane przez assets/import/world_normals_post_import.gd.

const DIR := "res://assets/textures/world_detail/"
const TEX_ROUGH_MEAN := 0.8
const MOIST_ROUGHNESS := 0.84

# klasa: kafel [m], siła normalnej, szorstkość docelowa (średnia), połysk (specular)
const CLASSES := {
	"wood": [0.9, 0.9, 0.72, 0.45], "bark": [0.8, 1.2, 0.80, 0.35], "metal": [0.6, 0.6, 0.45, 0.5],
	"stone": [1.4, 1.0, 0.70, 0.45], "straw": [0.7, 0.9, 0.85, 0.3], "cloth": [0.5, 0.7, 0.86, 0.25],
	"plaster": [1.2, 0.8, 0.78, 0.4],
}

# fragment nazwy -> klasa; kolejność ma znaczenie (pierwsze trafienie)
const RULES := [
	["bark", "bark"], ["fallen_log", "bark"], ["twigs", "bark"],
	["iron", "metal"], ["steel", "metal"], ["bronze", "metal"], ["gold", "metal"], ["mail", "metal"],
	["straw", "straw"], ["thatch", "straw"], ["reed", "straw"], ["cattail", "straw"],
	["cloth", "cloth"], ["banner", "cloth"], ["sail", "cloth"], ["crow", "cloth"], ["bust_red", "cloth"],
	["wood", "wood"], ["timber", "wood"], ["oak", "wood"], ["charred", "wood"],
	["plaster", "plaster"], ["wax", "plaster"], ["bone", "plaster"], ["flesh", "plaster"], ["btn", "plaster"],
	["conifer", "bark"], ["deciduous", "bark"], ["autumn", "bark"], ["bush", "bark"],
]


static func class_of(mat_name: String) -> String:
	var n := mat_name.to_lower()
	for r: Array in RULES:
		if String(r[0]) in n:
			return r[1]
	return "stone"


## Materiały świecące i niecieniowane nie dostają map (nie widać na nich rzeźby).
static func needs_normal(m: Material) -> bool:
	if not m is BaseMaterial3D:
		return false
	var b := m as BaseMaterial3D
	if b.emission_enabled or b.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
		return false
	return not (b.normal_enabled and b.normal_texture != null)


static func dress(m: Material, mat_name: String = "") -> bool:
	if not needs_normal(m):
		return false
	var b := m as BaseMaterial3D
	var cls := class_of(mat_name if not mat_name.is_empty() else b.resource_name)
	var c: Array = CLASSES[cls]
	b.normal_enabled = true
	b.normal_texture = load(DIR + cls + "_normal.png")
	b.normal_scale = c[1]
	if b.roughness_texture == null:
		b.roughness_texture = load(DIR + cls + "_rough.png")
		b.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
		b.roughness = minf(float(c[2]) / TEX_ROUGH_MEAN, 1.0)
	b.metallic_specular = c[3]
	# triplanar obejmuje też albedo, więc tylko gdy materiał nie ma własnych tekstur na UV
	if b.albedo_texture == null:
		b.uv1_triplanar = true
		b.uv1_world_triplanar = false
		b.uv1_triplanar_sharpness = 4.0
		b.uv1_scale = Vector3.ONE / float(c[0])
	return true


## Delikatne zawilgocenie materiału, który ma już własne tekstury: trochę niższa szorstkość i wyraźniejsze refleksy,
## kolor bez zmian. Materiały biblioteczne (materials/) mają wilgoć wypaloną w teksturach i nie są ruszane.
static func moisten(m: Material) -> bool:
	if not m is BaseMaterial3D or m.resource_path.begins_with("res://materials/") or m.has_meta(&"moistened"):
		return false
	var b := m as BaseMaterial3D
	if b.emission_enabled or b.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED or b.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		return false
	var cls := class_of(b.resource_name)
	if cls == "cloth" or cls == "straw":
		return false
	if b.roughness_texture != null:
		b.roughness = b.roughness * MOIST_ROUGHNESS
	else:
		b.roughness = maxf(b.roughness * MOIST_ROUGHNESS, minf(b.roughness, 0.45))
	b.metallic_specular = float(CLASSES[cls][3])
	b.set_meta(&"moistened", true)
	return true


const WET_PROP := "res://shaders/wet_prop.gdshader"


## Rekwizyt spod gołego nieba o płaskim kolorze: ShaderMaterial z wilgocią zależną od kierunku (kolor bez zmian).
## null, gdy materiał się nie nadaje (świeci, ma teksturę, jest przezroczysty albo pochodzi z materials/).
static func wet_prop(m: Material) -> ShaderMaterial:
	if not m is StandardMaterial3D or m.resource_path.begins_with("res://materials/"):
		return null
	var b := m as StandardMaterial3D
	if b.emission_enabled or b.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED or b.albedo_texture != null \
			or b.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		return null
	var cls := class_of(b.resource_name)
	var c: Array = CLASSES[cls]
	var s := ShaderMaterial.new()
	s.resource_name = b.resource_name
	s.shader = load(WET_PROP)
	s.set_shader_parameter("albedo_color", b.albedo_color)
	s.set_shader_parameter("use_vertex_color", b.vertex_color_use_as_albedo)
	s.set_shader_parameter("metallic_value", b.metallic)
	s.set_shader_parameter("roughness_value", minf(float(c[2]) / TEX_ROUGH_MEAN, 1.0))
	s.set_shader_parameter("specular_value", float(c[3]))
	s.set_shader_parameter("normal_tex", load(DIR + cls + "_normal.png"))
	s.set_shader_parameter("rough_tex", load(DIR + cls + "_rough.png"))
	s.set_shader_parameter("tile_m", float(c[0]))
	s.set_shader_parameter("normal_scale", float(c[1]))
	# suche tkaniny i słoma chłoną wodę zamiast lśnić
	s.set_shader_parameter("rain_wet", 0.3 if cls == "cloth" or cls == "straw" else 0.7)
	return s


static func dress_tree(root: Node, outdoor: bool = false) -> int:
	var count := 0
	if root is MeshInstance3D and (root as MeshInstance3D).mesh != null:
		var mesh := (root as MeshInstance3D).mesh
		for i in mesh.get_surface_count():
			var m := mesh.surface_get_material(i)
			var wet := wet_prop(m) if outdoor else null
			if wet != null:
				mesh.surface_set_material(i, wet)
				count += 1
			elif dress(m):
				m.set_meta(&"moistened", true)
				count += 1
			elif moisten(m):
				count += 1
	for child in root.get_children():
		count += dress_tree(child, outdoor)
	return count
