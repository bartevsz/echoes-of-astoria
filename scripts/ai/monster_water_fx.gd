extends Node3D

## Woda przy potworze: poziom tafli z siatek węzła Rivers (Woda_*), kręgi na wodzie i rozbryzg przy kroku, uderzeniu
## dłonią i nurkowaniu. Jeden węzeł na potwora, tworzony dopiero w wodzie. Używane przez preload (monster_calm.gd).

const RIPPLE_SHADER := preload("res://shaders/monster_ripple.gdshader")
const Mark := preload("res://scripts/ai/monster_ground_mark.gd")
const CELL: float = 0.78125
const RIPPLES: int = 10
const SPLASHES: int = 3

static var _level: Dictionary = {}
static var _level_of: int = 0
static var _ripple_mesh: QuadMesh = null
static var _drop_mesh: SphereMesh = null
static var _mist_mesh: QuadMesh = null
static var _drop_process: ParticleProcessMaterial = null
static var _mist_process: ParticleProcessMaterial = null

var ripples_made: int = 0
var splashes_made: int = 0
var _pool: Array[MeshInstance3D] = []
var _life: Array[float] = []
var _span: Array[float] = []
var _next: int = 0
var _drops: Array[GPUParticles3D] = []
var _mist: Array[GPUParticles3D] = []
var _next_splash: int = 0


## Wczytuje poziom tafli świata z węzłem `Rivers` (raz na świat). false = świat bez wody.
static func load_level(world: Node) -> bool:
	var rivers := world.get_node_or_null("Rivers") if world != null else null
	if rivers == null:
		return false
	if _level_of == rivers.get_instance_id():
		return not _level.is_empty()
	_level_of = rivers.get_instance_id()
	_level.clear()
	for mi: MeshInstance3D in rivers.find_children("Woda_*", "MeshInstance3D", false, false):
		if mi.mesh == null:
			continue
		for v: Vector3 in (mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
			var w := mi.global_transform * v
			_level[Vector2i(roundi(w.x / CELL), roundi(w.z / CELL))] = w.y
	return not _level.is_empty()


## Wysokość tafli w (x, z); -INF poza wodą.
static func level_at(x: float, z: float) -> float:
	return float(_level.get(Vector2i(roundi(x / CELL), roundi(z / CELL)), -INF))


static func prewarm() -> void:
	if _ripple_mesh != null:
		return
	_ripple_mesh = QuadMesh.new()
	_ripple_mesh.size = Vector2(2.0, 2.0)
	_ripple_mesh.orientation = PlaneMesh.FACE_Y
	var rm := ShaderMaterial.new()
	rm.shader = RIPPLE_SHADER
	rm.render_priority = 2
	_ripple_mesh.material = rm
	_drop_mesh = SphereMesh.new()
	_drop_mesh.radius = 0.022
	_drop_mesh.height = 0.06
	_drop_mesh.radial_segments = 6
	_drop_mesh.rings = 3
	var dm := StandardMaterial3D.new()
	dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dm.albedo_color = Color(0.38, 0.43, 0.42, 0.75)
	dm.roughness = 0.1
	dm.render_priority = 3
	_drop_mesh.material = dm
	_mist_mesh = QuadMesh.new()
	_mist_mesh.size = Vector2(0.5, 0.5)
	var mm := StandardMaterial3D.new()
	mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mm.vertex_color_use_as_albedo = true
	mm.albedo_color = Color(0.3, 0.34, 0.34, 0.2)
	mm.albedo_texture = Mark.soft_dot()
	mm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mm.roughness = 1.0
	mm.render_priority = 3
	_mist_mesh.material = mm
	_drop_process = ParticleProcessMaterial.new()
	_drop_process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	_drop_process.emission_ring_axis = Vector3.UP
	_drop_process.emission_ring_height = 0.02
	_drop_process.emission_ring_inner_radius = 0.04
	_drop_process.emission_ring_radius = 0.18
	_drop_process.direction = Vector3.UP
	_drop_process.spread = 38.0
	_drop_process.initial_velocity_min = 1.0
	_drop_process.initial_velocity_max = 4.2
	_drop_process.gravity = Vector3(0.0, -9.8, 0.0)
	_drop_process.scale_min = 0.4
	_drop_process.scale_max = 1.3
	_drop_process.particle_flag_align_y = true
	_mist_process = ParticleProcessMaterial.new()
	_mist_process.direction = Vector3.UP
	_mist_process.spread = 50.0
	_mist_process.initial_velocity_min = 0.4
	_mist_process.initial_velocity_max = 1.4
	_mist_process.gravity = Vector3(0.0, -2.6, 0.0)
	_mist_process.scale_curve = Mark._curve([Vector2(0.0, 0.35), Vector2(1.0, 1.4)])
	_mist_process.alpha_curve = Mark._curve([Vector2(0.0, 0.9), Vector2(1.0, 0.0)])


func _ready() -> void:
	top_level = true
	global_transform = Transform3D.IDENTITY
	prewarm()
	for i in RIPPLES:
		var mi := MeshInstance3D.new()
		mi.mesh = _ripple_mesh
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		add_child(mi)
		_pool.append(mi)
		_life.append(1.0)
		_span.append(1.0)
	for i in SPLASHES:
		_drops.append(_emitter(_drop_mesh, _drop_process, 40, 0.85))
		_mist.append(_emitter(_mist_mesh, _mist_process, 7, 0.6))


func _emitter(mesh: Mesh, process: ParticleProcessMaterial, amount: int, life: float) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = life
	p.one_shot = true
	p.explosiveness = 0.92
	p.emitting = false
	p.process_material = process
	p.draw_pass_1 = mesh
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-1.5, -0.5, -1.5), Vector3(3.0, 3.0, 3.0))
	add_child(p)
	return p


## Krąg o promieniu końcowym `radius` [m] w punkcie tafli.
func ripple(at: Vector3, radius: float, strength: float = 0.8) -> void:
	var mi := _pool[_next]
	mi.global_position = at + Vector3(0.0, 0.012 + 0.0015 * _next, 0.0)
	mi.scale = Vector3(radius, 1.0, radius)
	mi.set_instance_shader_parameter("strength", clampf(strength, 0.0, 1.0))
	mi.set_instance_shader_parameter("seed", float(ripples_made % 17))
	mi.set_instance_shader_parameter("life", 0.0)
	mi.visible = true
	_life[_next] = 0.0
	_span[_next] = 0.9 + radius * 0.55
	_next = (_next + 1) % RIPPLES
	ripples_made += 1


func splash(at: Vector3, power: float) -> void:
	var d := _drops[_next_splash]
	d.global_position = at
	d.amount_ratio = clampf(power, 0.25, 1.0)
	d.speed_scale = 1.0
	d.restart()
	var m := _mist[_next_splash]
	m.global_position = at
	m.amount_ratio = clampf(power, 0.3, 1.0)
	m.restart()
	_next_splash = (_next_splash + 1) % SPLASHES
	splashes_made += 1


func _process(delta: float) -> void:
	for i in RIPPLES:
		if _life[i] >= 1.0:
			continue
		_life[i] = minf(1.0, _life[i] + delta / _span[i])
		_pool[i].set_instance_shader_parameter("life", _life[i])
		_pool[i].visible = _life[i] < 1.0
