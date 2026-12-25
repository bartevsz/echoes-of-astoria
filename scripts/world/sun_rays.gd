class_name SunRays
extends Node3D

## Promienie słońca na world_map (scenes/world/sun_rays.tscn, dokładane w grze przez WorldMapWorld):
## 1) smugi w przestrzeni ekranu (shaders/sun_rays.gdshader), włączone tylko gdy kamera patrzy w stronę słońca,
## 2) lokalne FogVolume (las, wnętrze klasztoru), w których mgła objętościowa rysuje cienie słońca jako snopy,
## 3) snopy z zachodnich okien nawy (shaders/window_shaft.gdshader) — szyby nie przepuszczają prawdziwego światła.
## TODO(blocker: B131): prawdziwe snopy w klasztorze wymagają otworów okiennych w modelu.
## Kierunek i wysokość bierze z węzła słońca: nisko = mocniej i cieplej, wysoko = subtelnie.

@export var enabled: bool = true:
	set(value):
		enabled = value
		_apply_enabled()
@export var sun_path: NodePath = NodePath("../Sun")
@export var monastery_path: NodePath = NodePath("../KlasztorAlaSol")

@export_group("Smugi ekranowe", "screen_")
@export var screen_enabled: bool = true
@export_range(0.0, 2.0, 0.01) var screen_strength: float = 0.34
@export_range(0.0, 1.0, 0.01) var screen_length: float = 0.85
@export_range(0.8, 1.0, 0.001) var screen_decay: float = 0.955
@export_range(0.05, 2.0, 0.01) var screen_sun_radius: float = 0.42
@export_range(8, 64) var screen_samples: int = 32
@export_range(0.0, 1.0, 0.01) var screen_sky_amount: float = 0.25
@export_range(0.0, 1.0, 0.01) var screen_near_amount: float = 0.2
@export_range(5.0, 200.0, 1.0) var screen_far_distance: float = 60.0

@export_group("Wysokość słońca", "elevation_")
@export_range(0.0, 45.0, 0.5) var elevation_low_deg: float = 8.0
@export_range(10.0, 90.0, 0.5) var elevation_high_deg: float = 50.0
@export_range(0.0, 3.0, 0.05) var elevation_low_factor: float = 1.45
@export_range(0.0, 3.0, 0.05) var elevation_high_factor: float = 0.55
@export var elevation_low_color: Color = Color(1.0, 0.66, 0.36)
@export var elevation_high_color: Color = Color(1.0, 0.88, 0.68)

@export_group("Mgła w lesie", "forest_")
@export_range(0.0, 0.1, 0.001) var forest_density: float = 0.016
@export var forest_center: Vector3 = Vector3(41.0, 5.0, 55.0)
@export var forest_size: Vector3 = Vector3(96.0, 12.0, 80.0)
@export var forest_albedo: Color = Color(0.86, 0.82, 0.72)

@export_group("Mgła w klasztorze", "monastery_")
@export_range(0.0, 0.2, 0.001) var monastery_density: float = 0.005
## Środek i rozmiar w układzie węzła klasztoru (nawa pod dachem, okna od strony -X).
@export var monastery_center: Vector3 = Vector3(0.0, 3.0, 0.0)
@export var monastery_size: Vector3 = Vector3(25.0, 6.0, 13.0)
@export var monastery_albedo: Color = Color(0.85, 0.8, 0.7)

@export_group("Snopy z okien", "window_")
@export_range(0.0, 1.0, 0.005) var window_strength: float = 0.15
@export_range(1.0, 30.0, 0.5) var window_max_length: float = 16.0
## Okna w ścianie zachodniej (układ klasztoru, normalna -X): x = środek y, y = środek z, z = pół szerokości, w = pół wysokości.
@export var window_openings: Array[Vector4] = [
	Vector4(8.6, 0.0, 1.25, 1.25),
	Vector4(5.04, -3.2, 0.42, 0.36), Vector4(5.04, 3.2, 0.42, 0.36),
	Vector4(2.6, -3.2, 0.45, 0.95), Vector4(2.6, 3.2, 0.45, 0.95),
]
@export var window_wall_x: float = -11.8

const SHAFT_SHADER_PATH := "res://shaders/window_shaft.gdshader"
const SHAFT_SEGMENTS: int = 20
const SHADER_PATH := "res://shaders/sun_rays.gdshader"
## Poniżej tego cosinusa kąta kamera-słońce smugi są wyłączone (zerowy koszt).
const FACING_MIN: float = 0.15
const FACING_FULL: float = 0.6

var sun: DirectionalLight3D = null
var overlay: MeshInstance3D = null
var material: ShaderMaterial = null
var forest_fog: FogVolume = null
var monastery_fog: FogVolume = null
var shafts: MeshInstance3D = null
var _shaft_material: ShaderMaterial = null
var _shaft_sun: Vector3 = Vector3.ZERO


func _ready() -> void:
	sun = get_node_or_null(sun_path) as DirectionalLight3D
	material = ShaderMaterial.new()
	material.shader = load(SHADER_PATH) as Shader
	material.render_priority = 127
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	quad.material = material
	overlay = MeshInstance3D.new()
	overlay.name = "Smugi"
	overlay.mesh = quad
	overlay.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	overlay.extra_cull_margin = 16384.0
	overlay.visible = false
	add_child(overlay)
	forest_fog = _fog("MglaLas", forest_size, forest_density, forest_albedo)
	forest_fog.global_position = forest_center
	var monastery := get_node_or_null(monastery_path) as Node3D
	if monastery != null:
		monastery_fog = _fog("MglaKlasztor", monastery_size, monastery_density, monastery_albedo)
		monastery_fog.global_transform = monastery.global_transform.translated_local(monastery_center)
		_shaft_material = ShaderMaterial.new()
		_shaft_material.shader = load(SHAFT_SHADER_PATH) as Shader
		shafts = MeshInstance3D.new()
		shafts.name = "SnopyOkien"
		shafts.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		shafts.visibility_range_end = 70.0
		add_child(shafts)
		shafts.global_transform = monastery.global_transform
	_apply_enabled()
	update_shafts()
	update_rays(get_viewport().get_camera_3d())


func _fog(fog_name: String, size: Vector3, density: float, albedo: Color) -> FogVolume:
	var mat := FogMaterial.new()
	mat.density = density
	mat.albedo = albedo
	mat.edge_fade = 0.35
	var volume := FogVolume.new()
	volume.name = fog_name
	volume.shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
	volume.size = size
	volume.material = mat
	add_child(volume)
	return volume


func _apply_enabled() -> void:
	for n: Node3D in [forest_fog, monastery_fog]:
		if n != null:
			n.visible = enabled
	if overlay != null and not enabled:
		overlay.visible = false
	if shafts != null:
		shafts.visible = enabled


## Snopy przebudowywane tylko, gdy słońce się przesunie.
func update_shafts() -> void:
	if shafts == null or sun == null:
		return
	var to_sun := sun.global_transform.basis.z.normalized()
	var elevation := rad_to_deg(asin(clampf(to_sun.y, -1.0, 1.0)))
	# Słońce w układzie klasztoru; snopy tylko, gdy świeci w ścianę zachodnią.
	var local := (shafts.global_transform.basis.orthonormalized().inverse() * to_sun).normalized()
	var through := smoothstep(0.1, 0.5, -local.x) if sun.visible else 0.0
	var t := smoothstep(elevation_low_deg, elevation_high_deg, elevation)
	_shaft_material.set_shader_parameter("strength", window_strength * through * elevation_factor(elevation))
	_shaft_material.set_shader_parameter("shaft_color", elevation_low_color.lerp(elevation_high_color, t))
	if local.distance_to(_shaft_sun) < 0.005:
		return
	_shaft_sun = local
	shafts.mesh = build_shafts(-local) if through > 0.0 else null


## Graniastosłupy od okien wzdłuż `ray` (układ klasztoru) do posadzki (y = 0) albo window_max_length.
func build_shafts(ray: Vector3) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for w: Vector4 in window_openings:
		for i in SHAFT_SEGMENTS:
			var corners: Array = []
			for k: int in [i, i + 1]:
				var a := TAU * float(k) / float(SHAFT_SEGMENTS)
				var start := Vector3(window_wall_x, w.x + sin(a) * w.w, w.y + cos(a) * w.z)
				var length := window_max_length
				if ray.y < -0.01:
					length = minf(length, start.y / -ray.y)
				# Normalna boku: prostopadła do osi snopa, gładka (miękkie brzegi).
				var normal := Vector3(0.0, sin(a) / w.w, cos(a) / w.z).normalized()
				normal = (normal - ray * normal.dot(ray)).normalized()
				corners.append([start, start + ray * length, normal])
			for v: Array in [[0, 0], [1, 0], [1, 1], [0, 0], [1, 1], [0, 1]]:
				st.set_normal(corners[v[0]][2])
				st.set_uv(Vector2(0.0, float(v[1])))
				st.add_vertex(corners[v[0]][v[1]])
	var mesh := st.commit()
	mesh.surface_set_material(0, _shaft_material)
	return mesh


func _process(_delta: float) -> void:
	update_shafts()
	update_rays(get_viewport().get_camera_3d())


## Mnożnik siły od wysokości słońca w stopniach (pod horyzontem smugi gasną).
func elevation_factor(elevation_deg: float) -> float:
	var t := smoothstep(elevation_low_deg, elevation_high_deg, elevation_deg)
	return lerpf(elevation_low_factor, elevation_high_factor, t) * smoothstep(-2.0, 3.0, elevation_deg)


## Siła smug dla kierunku patrzenia kamery i kierunku do słońca (oba jednostkowe).
func ray_strength(forward: Vector3, to_sun: Vector3) -> float:
	var facing := smoothstep(FACING_MIN, FACING_FULL, forward.dot(to_sun))
	return screen_strength * facing * elevation_factor(rad_to_deg(asin(clampf(to_sun.y, -1.0, 1.0))))


func update_rays(camera: Camera3D) -> void:
	if overlay == null:
		return
	if not enabled or not screen_enabled or sun == null or camera == null or not sun.visible:
		overlay.visible = false
		return
	var to_sun := sun.global_transform.basis.z.normalized()
	var strength := ray_strength(-camera.global_transform.basis.z.normalized(), to_sun) * clampf(sun.light_energy, 0.0, 1.5)
	overlay.visible = strength > 0.001
	if not overlay.visible:
		return
	var screen := camera.get_viewport().get_visible_rect().size
	var uv := camera.unproject_position(camera.global_position + to_sun * 1000.0) / screen
	var t := smoothstep(elevation_low_deg, elevation_high_deg, rad_to_deg(asin(clampf(to_sun.y, -1.0, 1.0))))
	material.set_shader_parameter("sun_uv", uv)
	material.set_shader_parameter("strength", strength)
	material.set_shader_parameter("ray_color", elevation_low_color.lerp(elevation_high_color, t))
	material.set_shader_parameter("ray_length", screen_length)
	material.set_shader_parameter("decay", screen_decay)
	material.set_shader_parameter("sun_radius", screen_sun_radius)
	material.set_shader_parameter("samples", screen_samples)
	material.set_shader_parameter("sky_amount", screen_sky_amount)
	material.set_shader_parameter("near_amount", screen_near_amount)
	material.set_shader_parameter("far_distance", screen_far_distance)
