extends MeshInstance3D

## Zapowiedź na ziemi: wir mętnej wody (topielec) albo pył i cień (ghul). Rośnie przez `grow_sec`, pojawia się
## i znika płynnie, z cząstkami: bąble i krople albo kłęby pyłu. Obraz: shaders/monster_ground_mark.gdshader.
## Siatki i materiały wspólne (ArenaMonster._mark_mesh, _mark_material). Używane przez preload (ArenaMonster).

const SHADER := preload("res://shaders/monster_ground_mark.gdshader")
const FADE_IN: float = 0.22
const FADE_OUT: float = 0.4
const STYLE_WATER := &"water"
const STYLE_DUST := &"dust"

static var _noise: ImageTexture = null
static var _shared: Dictionary = {}

var radius: float = 1.0
var style: StringName = STYLE_DUST
var grow_sec: float = 1.0
var age: float = 0.0
var progress: float = 0.0
var fade: float = 0.0
var closing: bool = false
var particles: GPUParticles3D = null


## Szum kafelkowany do warstw wiru (jeden dla wszystkich znaczników).
static func noise() -> ImageTexture:
	if _noise == null:
		var fn := FastNoiseLite.new()
		fn.seed = 24
		fn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		fn.frequency = 0.022
		fn.fractal_octaves = 4
		_noise = ImageTexture.create_from_image(fn.get_seamless_image(256, 256, false, false, 0.2))
	return _noise


## Materiał stylu; `tint` barwi zawiesinę (przygaszony, więc jaskrawy kolor nie świeci na ziemi).
static func material_for(style_name: StringName, tint: Color) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mat.render_priority = 1
	mat.set_shader_parameter("noise_tex", noise())
	var grey := tint.get_luminance()
	var soft := Color(grey, grey, grey).lerp(tint, 0.45)
	if style_name == STYLE_WATER:
		mat.set_shader_parameter("wet", 1.0)
		mat.set_shader_parameter("silt_color", Color(0.17, 0.15, 0.1).lerp(soft * 0.35, 0.3))
	else:
		mat.set_shader_parameter("wet", 0.0)
		mat.set_shader_parameter("spin", 0.45)
		mat.set_shader_parameter("deep_color", Color(0.025, 0.02, 0.016))
		mat.set_shader_parameter("silt_color", Color(0.2, 0.165, 0.12).lerp(soft * 0.35, 0.3))
		mat.set_shader_parameter("foam_color", Color(0.4, 0.35, 0.28))
	return mat


func setup(at: Vector3, r: float, style_name: StringName, grow: float) -> void:
	radius = r
	style = style_name
	grow_sec = maxf(grow, 0.01)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	global_position = at
	set_instance_shader_parameter("mark_radius", radius)
	set_instance_shader_parameter("half_height", mesh.get_aabb().size.y * 0.5 if mesh != null else 0.8)
	_push()
	particles = GPUParticles3D.new()
	particles.name = "Particles"
	particles.amount = 34 if style == STYLE_WATER else 24
	particles.lifetime = 0.7 if style == STYLE_WATER else 1.1
	particles.randomness = 0.6
	particles.process_material = _particle_process(style, radius)
	particles.draw_pass_1 = _particle_mesh(style)
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.visibility_aabb = AABB(Vector3(-radius, -0.5, -radius) * 1.3, Vector3(radius * 2.0, 2.5, radius * 2.0) * 1.3)
	add_child(particles)


## Zanikanie i zwolnienie; po wywołaniu znacznik nie należy już do potwora.
func close() -> void:
	closing = true
	if particles != null:
		particles.emitting = false


func _process(delta: float) -> void:
	age += delta
	progress = clampf(age / grow_sec, 0.0, 1.0)
	fade = move_toward(fade, 0.0 if closing else 1.0, delta / (FADE_OUT if closing else FADE_IN))
	_push()
	if closing and fade <= 0.0:
		queue_free()


func _push() -> void:
	set_instance_shader_parameter("age", age)
	set_instance_shader_parameter("progress", progress)
	set_instance_shader_parameter("fade", smoothstep(0.0, 1.0, fade))


static func _curve(points: Array) -> CurveTexture:
	var c := Curve.new()
	for p: Vector2 in points:
		c.add_point(p)
	var t := CurveTexture.new()
	t.curve = c
	return t


## Bąble pękające na powierzchni wiru i drobne krople albo kłęby pyłu pełznące na zewnątrz.
static func _particle_process(style_name: StringName, r: float) -> ParticleProcessMaterial:
	var key := "%s %.2f" % [style_name, r]
	if _shared.has(key):
		return _shared[key]
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	pm.emission_ring_axis = Vector3.UP
	pm.emission_ring_height = 0.12
	pm.emission_ring_inner_radius = 0.0 if style_name == STYLE_WATER else r * 0.45
	pm.emission_ring_radius = r * 0.85
	pm.direction = Vector3.UP
	if style_name == STYLE_WATER:
		pm.spread = 25.0
		pm.initial_velocity_min = 0.1
		pm.initial_velocity_max = 1.5
		pm.gravity = Vector3(0.0, -4.5, 0.0)
		pm.scale_min = 0.35
		pm.scale_max = 1.0
		pm.scale_curve = _curve([Vector2(0.0, 0.1), Vector2(0.6, 1.0), Vector2(0.9, 1.15), Vector2(1.0, 0.0)])
	else:
		pm.spread = 80.0
		pm.initial_velocity_min = 0.2
		pm.initial_velocity_max = 0.7
		pm.radial_accel_min = 0.2
		pm.radial_accel_max = 0.8
		pm.gravity = Vector3(0.0, 0.05, 0.0)
		pm.damping_min = 0.4
		pm.damping_max = 0.9
		pm.angle_min = -180.0
		pm.angle_max = 180.0
		pm.scale_min = 0.5
		pm.scale_max = 1.2
		pm.scale_curve = _curve([Vector2(0.0, 0.35), Vector2(1.0, 1.3)])
		pm.alpha_curve = _curve([Vector2(0.0, 0.0), Vector2(0.25, 1.0), Vector2(1.0, 0.0)])
	_shared[key] = pm
	return pm


static func _particle_mesh(style_name: StringName) -> Mesh:
	if _shared.has(style_name):
		return _shared[style_name]
	var out: PrimitiveMesh = null
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	if style_name == STYLE_WATER:
		var ball := SphereMesh.new()
		ball.radius = 0.06
		ball.height = 0.1
		ball.radial_segments = 10
		ball.rings = 5
		mat.albedo_color = Color(0.3, 0.3, 0.23, 0.8)
		mat.roughness = 0.12
		mat.rim_enabled = true
		mat.rim = 0.4
		out = ball
	else:
		var quad := QuadMesh.new()
		quad.size = Vector2(0.75, 0.75)
		mat.albedo_color = Color(0.27, 0.225, 0.17, 0.5)
		mat.albedo_texture = soft_dot()
		mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		mat.proximity_fade_enabled = true
		mat.proximity_fade_distance = 0.35
		mat.roughness = 1.0
		mat.metallic_specular = 0.0
		out = quad
	out.material = mat
	_shared[style_name] = out
	return out


## Miękka plamka (pył, mgiełka wodna).
static func soft_dot() -> GradientTexture2D:
	if _shared.has(&"dot"):
		return _shared[&"dot"]
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	g.colors = PackedColorArray([Color(1, 1, 1, 0.9), Color(1, 1, 1, 0.4), Color(1, 1, 1, 0.0)])
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	t.width = 64
	t.height = 64
	_shared[&"dot"] = t
	return t


## Zasoby wspólne przygotowane przy wczytaniu świata (ArenaMonster.prewarm).
static func prewarm(style_name: StringName, r: float) -> void:
	noise()
	_particle_process(style_name, r)
	_particle_mesh(style_name)
