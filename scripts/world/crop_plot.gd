@tool
class_name CropPlot
extends Node3D

## Jedna działka: same rośliny (kępy) wyrastające wprost z terenu — ziemię maluje mapa kontrolna Terrain3D, nie ma
## żadnej siatki pola. Kępy są rysowane jako MultiMesh budowany przy wejściu do drzewa (w edytorze i w grze); w .tscn
## zapisane są tylko pozycje i skale, więc scena zostaje mała i bufor MultiMesh nie ginie przy zapisie bez okna.

const WHEAT_NEAR_M: float = 55.0
const FAR_M: float = 260.0

## Żyto ma siatkę pszenicy i własny materiał. TODO(blocker: B130): na mapie nie ma jeszcze działek żyta — do wskazania.
@export_enum("wheat", "sprouts", "corn", "rye") var kind: String = "wheat"
## Podstawy kęp w układzie węzła (leżą na terenie).
@export var plants: PackedVector3Array = PackedVector3Array()
## Skala każdej kępy (rzadsze i niższe ku brzegom pola).
@export var scales: PackedFloat32Array = PackedFloat32Array()

static var _meshes: Dictionary = {}


func _ready() -> void:
	rebuild()


func rebuild() -> void:
	for c in get_children(true):
		if c.has_meta("crop_layer"):
			remove_child(c)
			c.free()
	if plants.is_empty() or scales.size() != plants.size():
		return
	match kind:
		"wheat", "rye":
			_layer("Zboze", mesh_for(kind), 0.0, WHEAT_NEAR_M)
			_layer("ZbozeDal", mesh_for(kind + "_far"), WHEAT_NEAR_M, FAR_M)
		"sprouts":
			_layer("Kielki", mesh_for("sprouts"), 0.0, 110.0)
		"corn":
			_layer("Lodygi", mesh_for("corn"), 0.0, 170.0)


func _layer(layer_name: String, mesh: Mesh, begin: float, end: float) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = plants.size()
	for i in range(plants.size()):
		var yaw := fposmod(plants[i].x * 12.9898 + plants[i].z * 78.233, TAU)
		mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * scales[i]), plants[i]))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = layer_name
	mmi.multimesh = mm
	mmi.set_meta("crop_layer", true)
	mmi.visibility_range_begin = begin
	mmi.visibility_range_end = end
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi, false, Node.INTERNAL_MODE_BACK)  # bez owner: nie zapisuje się w scenie


## Siatka jednej kępy; podstawy źdźbeł leżą na y = 0 (lekko w ziemi).
static func mesh_for(id: String) -> ArrayMesh:
	if _meshes.has(id):
		return _meshes[id]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(id)
	match id:
		"wheat", "rye":
			_wheat(st, rng, 18, 0.015)
		"wheat_far", "rye_far":
			_wheat(st, rng, 7, 0.045)
		"sprouts":
			_sprouts(st, rng)
		"corn":
			_corn(st, rng)
	var mesh := st.commit()
	mesh.surface_set_material(0, load(material_path(id)) as ShaderMaterial)
	_meshes[id] = mesh
	return mesh


## Materiał (parametry światła i wiatru) siatki o danym id: materials/vegetation/<roślina>.tres.
static func material_path(id: String) -> String:
	return "res://materials/vegetation/%s.tres" % id.trim_suffix("_far")


static func _quad(st: SurfaceTool, pts: Array, cols: Array, normal: Vector3 = Vector3.UP) -> void:
	for k: int in [0, 1, 2, 0, 2, 3]:
		st.set_color(cols[k])
		st.set_normal(normal)
		st.add_vertex(pts[k])


static func _wheat(st: SurfaceTool, rng: RandomNumberGenerator, count: int, width: float) -> void:
	for i in range(count):
		var at := Vector2.from_angle(rng.randf() * TAU) * sqrt(rng.randf()) * 0.2
		var base := Vector3(at.x, -0.02, at.y)
		var tip := base + Vector3(at.x * 0.5 + rng.randf_range(-0.09, 0.09), rng.randf_range(0.72, 0.95), at.y * 0.5 + rng.randf_range(-0.09, 0.09))
		var yaw := rng.randf() * PI
		var side := Vector3(cos(yaw), 0.0, sin(yaw))
		var v := rng.randf_range(0.8, 1.15)
		var col_b := Color(0.09 * v, 0.09 * v, 0.022 * v)
		var col_t := Color(0.34 * v, 0.235 * v, 0.062 * v)
		var head := Color(0.46 * v, 0.33 * v, 0.095 * v)
		var d := side * width * 0.5
		_quad(st, [base - d, base + d, tip + d * 0.5, tip - d * 0.5], [col_b, col_b, col_t, col_t])
		var up := (tip - base).normalized()
		var mid := tip + up * 0.075
		var w := side * (width * 0.5 + 0.016)
		_quad(st, [tip, mid + w, tip + up * 0.18, mid - w], [col_t, head, head, head])


static func _leaf(st: SurfaceTool, base: Vector3, dir: Vector3, length: float, width: float, c0: Color, c1: Color) -> void:
	var side := dir.cross(Vector3.UP).normalized() * width
	var mid := base + dir * length * 0.55
	_quad(st, [base, mid + side, base + dir * length + Vector3(0, -length * 0.12, 0), mid - side], [c0, c1, c1, c1])


static func _sprouts(st: SurfaceTool, rng: RandomNumberGenerator) -> void:
	var base := Vector3(0.0, -0.01, 0.0)
	for k in range(6):
		var a := float(k) * TAU / 6.0 + rng.randf_range(-0.3, 0.3)
		var v := rng.randf_range(0.85, 1.15)
		_leaf(st, base, Vector3(cos(a), rng.randf_range(0.7, 1.5), sin(a)).normalized(), rng.randf_range(0.18, 0.32), 0.04,
				Color(0.11 * v, 0.24 * v, 0.04 * v), Color(0.30 * v, 0.55 * v, 0.11 * v))


## Sucha łodyga (ściernisko po kukurydzy) ze zwisającymi liśćmi.
static func _corn(st: SurfaceTool, rng: RandomNumberGenerator) -> void:
	var base := Vector3(0.0, -0.02, 0.0)
	var tip := base + Vector3(rng.randf_range(-0.07, 0.07), 0.85, rng.randf_range(-0.07, 0.07))
	var c0 := Color(0.10, 0.08, 0.03)
	var c1 := Color(0.30, 0.23, 0.09)
	for axis: Vector3 in [Vector3(0.026, 0, 0), Vector3(0, 0, 0.026)]:
		_quad(st, [base - axis, base + axis, tip + axis * 0.5, tip - axis * 0.5], [c0, c0, c1, c1])
	for k in range(5):
		var a := rng.randf() * TAU
		_leaf(st, base.lerp(tip, 0.22 + 0.17 * float(k)), Vector3(cos(a), rng.randf_range(0.2, 0.9), sin(a)).normalized(),
				rng.randf_range(0.28, 0.46), 0.055, c0, c1)
