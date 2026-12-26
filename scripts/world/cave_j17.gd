class_name CaveJ17
extends Node3D

## Jaskinia J-17 („Przy Przystani Rzecznej”): grywalne wnętrze za wylotem lokacji J-17.
## Siatki i układ z generatora assets/blender/generate_cave_j17.py (cave_j17.glb + cave_j17_layout.json):
## skalny masyw z wylotem, tunel opadający ~7,9 m, komora główna z oczkiem wody, boczny korytarz
## i komora końcowa (legowisko). Wnętrze leży pod terenem; Terrain3D ma dziury tylko w wylocie
## (bit „hole” w mapie kontrolnej ustawiany przy budowie świata — patch_control_bytes()).
## Budowa: TerraIncognitaTerrain.build() po WorldDressing. Kolizja: trójkąty siatek (StaticBody3D, warstwa 1).
## Klimat: pochodnie, ognisko z cieniem, poświata kryształów, ReflectionProbe we wnętrzu, a kamera
## wewnątrz dostaje własne Environment (bez mgły wysokościowej i światła nieba) płynnie wg głębokości.

const Gfx := preload("res://scripts/settings/graphics_settings.gd")
const CODE := "J-17"
const GLB_PATH := "res://assets/models/caves/cave_j17.glb"
const LAYOUT_PATH := "res://assets/models/caves/cave_j17_layout.json"
const ROCK_SHADER_PATH := "res://assets/models/caves/cave_rock.gdshader"
const TEX_DIR := "res://assets/textures/terrain_v2/"
const CLIFF_ROCK := "res://assets/textures/terrain_cliff_rock"
const TORCH_SCENE := "res://assets/models/structures/standing_torch.glb"
const BRAZIER_SCENE := "res://assets/models/props/stone_brazier.glb"
const CHEST_SCENE := "res://assets/models/props/chest.glb"
const FIREWOOD_SCENE := "res://assets/models/props/firewood_pile.glb"
const CRYSTAL_SCENE := "res://assets/terrain3d/models/CrystalC.tscn"
const WATER_MATERIAL_PATH := "res://materials/water.tres"
## Warstwa renderu wnętrza (bit 11): światła kierunkowe świata (słońce, poblask nieba) jej nie oświetlają.
const INTERIOR_LAYER: int = 1 << 10
## Zasięg widoczności wnętrza / masywu [m] (od środka AABB siatki).
const INTERIOR_VIS_RANGE: float = 120.0
const EXTERIOR_VIS_RANGE: float = 1400.0
const DECOR_VIS_RANGE: float = 90.0
const LIGHT_FADE_BEGIN_M: float = 42.0
const LIGHT_FADE_LENGTH_M: float = 15.0
## Mapa kontrolna Terrain3D: bit dziury i ID tekstur (zgodnie z terrain3d_control_pass.py).
const HOLE_BIT: int = 1 << 2
const BASE_ID_SHIFT: int = 27
const STONE_TEX_ID: int = 2  # łupek klifowy → WorldSFX „stone”
const WET_TEX_ID: int = 7  # otoczaki rzeczne → WorldSFX „wet”
## Siatki z kolizją (trójkąty).
const COLLISION_MESHES := ["CaveInterior", "CaveMouth", "CaveExterior", "Stalagmites", "RubbleLarge", "CampfireStones"]
## Siatki wnętrza (warstwa INTERIOR_LAYER, krótszy zasięg widoczności).
const INTERIOR_MESHES := ["CaveInterior", "Stalactites", "Stalagmites", "RubbleSmall", "RubbleLarge", "LairNest", "LairBones", "CampfireStones", "CampfireLogs", "Embers"]

static var _layout_cache: Dictionary = {}

var layout: Dictionary = {}
var built: bool = false
var body: StaticBody3D = null
var model: Node3D = null
var pond: MeshInstance3D = null
var lights: Array[OmniLight3D] = []
var probes: Array[ReflectionProbe] = []
var crystal_count: int = 0
var collision_triangles: int = 0
var removed_dressing: int = 0
var cleared_instances: int = 0
var hooks_installed: bool = false
## Nawigacja wnętrza (NavigationRegion3D wypiekany w tle z kolizji jaskini) + łącznik z siatką AI na zewnątrz.
var nav_region: NavigationRegion3D = null
var nav_link: NavigationLink3D = null
var nav_ready: bool = false
## Czas budowy jaskini w build() [ms] (bez wypieku nawigacji w tle).
var build_ms: float = 0.0
## Bieżący udział „wnętrza” dla aktywnej kamery (0 = na zewnątrz, 1 = głęboko w jaskini).
var interior_factor_now: float = 0.0

var _terrain: TerraIncognitaTerrain = null
var _gx0: float = 0.0
var _gz0: float = 0.0
var _gstep: float = 1.0
var _gnx: int = 0
var _gnz: int = 0
var _floor: PackedFloat32Array = PackedFloat32Array()
var _ceil: PackedFloat32Array = PackedFloat32Array()
var _hole_set: Dictionary = {}
var _depth0: float = 1.0
var _depth1: float = 10.0
var _flicker: Array[Dictionary] = []
var _clock: float = 0.0
var _env: Environment = null
var _env_cam: Camera3D = null
var _env_prev: Environment = null
var _base_env: Environment = null
var _clear_frames: Array[int] = [1, 3, 20, 90]
var _frame: int = 0


# --- dane ------------------------------------------------------------------------------------------

static func load_layout() -> Dictionary:
	if not _layout_cache.is_empty():
		return _layout_cache
	var text := FileAccess.get_file_as_string(LAYOUT_PATH)
	if text.is_empty():
		push_error("CaveJ17: brak %s" % LAYOUT_PATH)
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		_layout_cache = parsed
	return _layout_cache


static func _v3(arr: Variant) -> Vector3:
	var a: Array = arr
	return Vector3(float(a[0]), float(a[1]), float(a[2]))


## Ustawia bit dziury (i kamienną teksturę) w wierzchołkach Terrain3D nad wylotem jaskini.
## Wywoływane przez TerraIncognitaTerrain przed importem mapy kontrolnej; zwraca zmienioną kopię.
static func patch_control_bytes(bytes: PackedByteArray, width: int) -> PackedByteArray:
	var lay := load_layout()
	if lay.is_empty():
		return bytes
	var out := bytes.duplicate()
	for px: Array in lay.get("hole_px", []):
		var off := (int(px[1]) * width + int(px[0])) * 4
		if off < 0 or off + 4 > out.size():
			continue
		var v := out.decode_u32(off)
		v = (v & ~(0x1F << BASE_ID_SHIFT)) | (STONE_TEX_ID << BASE_ID_SHIFT) | HOLE_BIT
		out.encode_u32(off, v)
	return out


## Podłoże kroków (WorldSFX czyta mapę kontrolną zarejestrowaną przez teren): pod jaskinią kamień, przy oczku wody mokro.
## TODO(blocker: B28): WorldSFX nie zna wysokości podłoża — nad stropem jaskini (łąka) też słychać kamień.
static func patch_world_sfx(slice: TerrainData = null) -> int:
	var lay := load_layout()
	var sfx: Dictionary = lay.get("sfx", {})
	if sfx.is_empty():
		return 0
	var b: PackedByteArray = WorldSFX._s_control_bytes
	if b.is_empty():
		return 0
	var n := 0
	# Indeksy w układzie siatki wyspy; wycinek ma własną, mniejszą mapę (przesunięcie okna).
	var shift := Vector2i.ZERO
	var src_w := 0
	if slice != null and slice.slice_active:
		shift = Vector2i(slice.slice_src_offset)
		src_w = int(slice.slice_src.get("resolution", [0, 0])[0])
	for key: String in ["stone", "wet"]:
		var tex_id := STONE_TEX_ID if key == "stone" else WET_TEX_ID
		for idx: Variant in sfx.get(key, []):
			var ii := int(idx)
			if src_w > 0:
				var lx := ii % src_w - shift.x
				@warning_ignore("integer_division")
				var lz := ii / src_w - shift.y
				if lx < 0 or lz < 0 or lx >= int(slice.width) or lz >= int(slice.depth):
					continue
				ii = lz * int(slice.width) + lx
			var off := ii * 4 + 3
			if off < b.size():
				b[off] = (b[off] & 0x07) | (tex_id << 3)
				n += 1
	WorldSFX._s_control_bytes = b
	return n


# --- budowa ----------------------------------------------------------------------------------------

func build(terrain: TerraIncognitaTerrain) -> bool:
	if built:
		return true
	var t0 := Time.get_ticks_usec()
	_terrain = terrain
	layout = load_layout()
	if layout.is_empty() or terrain == null or terrain.data == null:
		return false
	var bx := _v3(layout["basis_x"])
	var bz := _v3(layout["basis_z"])
	var lay_origin := _v3(layout["origin"])
	if terrain != null and terrain.data != null and terrain.data.slice_active:
		# Układ jaskini jest w świecie wyspy; wycinek ma własny początek układu.
		var sw := terrain.data.source_world_to_world(Vector2(lay_origin.x, lay_origin.z))
		lay_origin = Vector3(sw.x, lay_origin.y, sw.y)
	transform = Transform3D(Basis(bx, Vector3.UP, bz), lay_origin)
	var loc := terrain.data.find_location(CODE)
	if not loc.is_empty():
		var expected := terrain.data.location_world_position(loc)
		if expected.distance_to(global_position if is_inside_tree() else position) > 0.5:
			push_warning("CaveJ17: układ jaskini nie pasuje do pozycji %s (przegeneruj generate_cave_j17.py)" % CODE)
	_load_grid()
	_build_model()
	_build_pond()
	_build_props_and_lights()
	_build_crystals()
	_build_probes()
	_replace_location_dressing()
	_build_navigation()
	patch_world_sfx(terrain.data)
	built = true
	build_ms = float(Time.get_ticks_usec() - t0) / 1000.0
	call_deferred("_install_world_hooks")
	return true


func _load_grid() -> void:
	var g: Dictionary = layout.get("grid", {})
	_gx0 = float(g.get("x0", 0.0))
	_gz0 = float(g.get("z0", 0.0))
	_gstep = float(g.get("step", 1.0))
	_gnx = int(g.get("nx", 0))
	_gnz = int(g.get("nz", 0))
	_floor.resize(_gnx * _gnz)
	_ceil.resize(_gnx * _gnz)
	var fl: Array = g.get("floor", [])
	var ce: Array = g.get("ceil", [])
	for i in range(mini(fl.size(), _floor.size())):
		_floor[i] = NAN if fl[i] == null else float(fl[i])
		_ceil[i] = NAN if ce[i] == null else float(ce[i])
	for px: Array in layout.get("hole_px", []):
		_hole_set[Vector2i(int(px[0]), int(px[1]))] = true
	var depth: Array = layout.get("interior_depth", [1.0, 10.0])
	_depth0 = float(depth[0])
	_depth1 = float(depth[1])


func _rock_material(kind: String) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load(ROCK_SHADER_PATH) as Shader
	mat.set_shader_parameter("wall_albedo", load(CLIFF_ROCK + "_albedo.png"))
	mat.set_shader_parameter("wall_normal", load(CLIFF_ROCK + "_normal.png"))
	mat.set_shader_parameter("wall_roughness", load(CLIFF_ROCK + "_roughness.png"))
	mat.set_shader_parameter("wall_scale", 0.12)
	mat.set_shader_parameter("normal_strength", 1.3)
	mat.set_shader_parameter("wall2_albedo", load(TEX_DIR + "coastal_cliff_alb_ht.png"))
	mat.set_shader_parameter("wall2_normal", load(TEX_DIR + "coastal_cliff_nrm_rgh.png"))
	mat.set_shader_parameter("wall2_scale", 0.17)
	mat.set_shader_parameter("floor_albedo", load(TEX_DIR + "cliff_slate_alb_ht.png"))
	mat.set_shader_parameter("floor_normal", load(TEX_DIR + "cliff_slate_nrm_rgh.png"))
	mat.set_shader_parameter("floor_scale", 0.42)
	mat.set_shader_parameter("mud_albedo", load(TEX_DIR + "wetland_peat_alb_ht.png"))
	mat.set_shader_parameter("moss_albedo", load(TEX_DIR + "moss_lichen_alb_ht.png"))
	match kind:
		"massif":
			mat.set_shader_parameter("wall_tint", Color(0.80, 0.80, 0.80))
			mat.set_shader_parameter("floor_tint", Color(0.72, 0.72, 0.70))
			mat.set_shader_parameter("mud_amount", 0.0)
			mat.set_shader_parameter("wet_darken", 0.75)
			mat.set_shader_parameter("moss_amount", 1.15)
		"speleothem":
			mat.set_shader_parameter("use_vertex_color", 0.0)
			mat.set_shader_parameter("base_wetness", 0.75)
			mat.set_shader_parameter("wall_tint", Color(1.05, 1.0, 0.9))
			mat.set_shader_parameter("floor_tint", Color(1.0, 0.95, 0.86))
			mat.set_shader_parameter("wall_scale", 0.9)
			mat.set_shader_parameter("wall2_amount", 0.0)
			mat.set_shader_parameter("mud_amount", 0.0)
			mat.set_shader_parameter("wet_roughness", 0.08)
			mat.set_shader_parameter("ao_strength", 0.0)
		"rubble":
			mat.set_shader_parameter("use_vertex_color", 0.0)
			mat.set_shader_parameter("base_wetness", 0.35)
			mat.set_shader_parameter("wall_scale", 0.6)
			mat.set_shader_parameter("floor_scale", 0.6)
			mat.set_shader_parameter("ao_strength", 0.0)
			mat.set_shader_parameter("mud_amount", 0.3)
	return mat


func _simple_material(kind: String) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
	match kind:
		"twigs":
			mat.albedo_texture = load(TEX_DIR + "dark_oak_bark_alb_ht.png")
			mat.albedo_color = Color(0.42, 0.36, 0.30)
			mat.uv1_triplanar = true
			mat.uv1_world_triplanar = true
			mat.uv1_scale = Vector3.ONE * 1.6
			mat.roughness = 0.92
		"bone":
			mat.albedo_color = Color(0.66, 0.62, 0.53)
			mat.roughness = 0.62
		"charred":
			mat.albedo_color = Color(0.05, 0.045, 0.04)
			mat.roughness = 0.95
			mat.emission_enabled = true
			mat.emission = Color(0.9, 0.25, 0.05)
			mat.emission_energy_multiplier = 0.06
		"embers":
			mat.albedo_color = Color(0.1, 0.03, 0.01)
			mat.emission_enabled = true
			mat.emission = Color(1.0, 0.36, 0.08)
			mat.emission_energy_multiplier = 2.6
			mat.roughness = 1.0
	return mat


func _material_for(mesh_name: String) -> Material:
	match mesh_name:
		"CaveInterior", "CaveMouth":
			return _rock_material("rock")
		"CaveExterior":
			return _rock_material("massif")
		"Stalactites", "Stalagmites":
			return _rock_material("speleothem")
		"RubbleSmall", "RubbleLarge", "CampfireStones":
			return _rock_material("rubble")
		"LairNest":
			return _simple_material("twigs")
		"LairBones":
			return _simple_material("bone")
		"CampfireLogs":
			return _simple_material("charred")
		"Embers":
			return _simple_material("embers")
	return _rock_material("rock")


func _build_model() -> void:
	var packed := load(GLB_PATH) as PackedScene
	if packed == null:
		push_error("CaveJ17: brak %s" % GLB_PATH)
		return
	model = packed.instantiate() as Node3D
	model.name = "Model"
	add_child(model)
	body = StaticBody3D.new()
	body.name = "Collision"
	body.collision_layer = 1
	body.collision_mask = 0
	add_child(body)
	var mats: Dictionary = {}
	for mi: MeshInstance3D in _mesh_instances(model):
		var key := String(mi.name)
		var kind := key
		if not mats.has(kind):
			mats[kind] = _material_for(key)
		mi.material_override = mats[kind]
		var interior := key in INTERIOR_MESHES
		mi.layers = INTERIOR_LAYER if interior else 1
		mi.visibility_range_end = INTERIOR_VIS_RANGE if interior else EXTERIOR_VIS_RANGE
		mi.visibility_range_end_margin = 10.0
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if key in ["RubbleSmall", "LairNest", "LairBones", "CampfireLogs", "Embers"]:
			mi.visibility_range_end = DECOR_VIS_RANGE
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if key == "Embers" else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if key in COLLISION_MESHES and mi.mesh != null:
			var shape := mi.mesh.create_trimesh_shape()
			if shape != null:
				var cs := CollisionShape3D.new()
				cs.name = key
				cs.shape = shape
				cs.transform = model.transform * mi.transform
				body.add_child(cs)
				@warning_ignore("integer_division")
				collision_triangles += (shape as ConcavePolygonShape3D).get_faces().size() / 3


func _mesh_instances(root: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			out.append(n as MeshInstance3D)
		stack.append_array(n.get_children())
	return out


func _build_pond() -> void:
	var p: Dictionary = layout.get("pond", {})
	if p.is_empty():
		return
	var c: Array = p["center"]
	var r := float(p["radius"])
	var plane := PlaneMesh.new()
	plane.size = Vector2(r * 2.0 + 0.6, r * 2.0 + 0.6)
	plane.subdivide_width = 8
	plane.subdivide_depth = 8
	pond = MeshInstance3D.new()
	pond.name = "Pond"
	pond.mesh = plane
	pond.position = Vector3(float(c[0]), float(p["level"]), float(c[1]))
	pond.layers = INTERIOR_LAYER
	pond.visibility_range_end = DECOR_VIS_RANGE
	pond.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if ResourceLoader.exists(WATER_MATERIAL_PATH):
		var mat := (load(WATER_MATERIAL_PATH) as ShaderMaterial).duplicate() as ShaderMaterial
		mat.set_shader_parameter("shallow_color", Color(0.08, 0.19, 0.21, 0.6))
		mat.set_shader_parameter("deep_color", Color(0.01, 0.03, 0.05, 0.97))
		mat.set_shader_parameter("depth_fade_m", 1.2)
		mat.set_shader_parameter("wave_strength", 0.08)
		mat.set_shader_parameter("foam_strength", 0.0)
		mat.set_shader_parameter("roughness_value", 0.03)
		pond.material_override = mat
	add_child(pond)


func _place_scene(path: String, node_name: String, pos: Vector3, yaw: float, scl: float = 1.0, interior: bool = true) -> Node3D:
	if not ResourceLoader.exists(path):
		return null
	var inst := (load(path) as PackedScene).instantiate() as Node3D
	inst.name = node_name
	inst.transform = Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * scl), pos)
	add_child(inst)
	for mi: MeshInstance3D in _mesh_instances(inst):
		if interior:
			mi.layers = INTERIOR_LAYER
		mi.visibility_range_end = DECOR_VIS_RANGE
	return inst


func _add_light(kind: String, pos: Vector3, col: Color, energy: float, rng: float, shadow: bool, flicker: float) -> OmniLight3D:
	var omni := OmniLight3D.new()
	omni.name = "Light_%s_%d" % [kind, lights.size()]
	omni.position = pos
	omni.light_color = col
	omni.light_energy = energy
	omni.omni_range = rng
	omni.omni_attenuation = 1.35
	omni.shadow_enabled = shadow
	omni.shadow_bias = 0.06
	omni.light_volumetric_fog_energy = 0.6 if kind in ["campfire", "torch", "brazier"] else 0.25
	omni.distance_fade_enabled = true
	omni.distance_fade_begin = LIGHT_FADE_BEGIN_M
	omni.distance_fade_length = LIGHT_FADE_LENGTH_M
	omni.distance_fade_shadow = 30.0
	add_child(omni)
	lights.append(omni)
	if flicker > 0.0:
		_flicker.append({"light": omni, "energy": energy, "flicker": flicker, "phase": float(lights.size()) * 1.91})
	return omni


func _build_props_and_lights() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1717
	var k := 0
	for t: Array in layout.get("torches", []):
		_place_scene(TORCH_SCENE, "Torch_%d" % k, _v3(t), rng.randf() * TAU)
		k += 1
	if layout.has("brazier"):
		_place_scene(BRAZIER_SCENE, "Brazier", _v3(layout["brazier"]), 0.4)
	if layout.has("chest"):
		_place_scene(CHEST_SCENE, "LairChest", _v3(layout["chest"]), 2.2)
	if layout.has("campfire"):
		var cf := _v3(layout["campfire"])
		_place_scene(FIREWOOD_SCENE, "Firewood", cf + Vector3(1.9, 0.0, -0.9), 1.1, 0.8)
		_add_flames(cf)
	for l: Dictionary in layout.get("lights", []):
		var col: Array = l["color"]
		_add_light(String(l["kind"]), _v3(l["pos"]), Color(float(col[0]), float(col[1]), float(col[2])),
			float(l["energy"]), float(l["range"]), bool(l.get("shadow", false)), float(l.get("flicker", 0.0)))


## Płomienie ogniska: drobne cząstki addytywne (billboard), widoczne z bliska.
func _add_flames(base: Vector3) -> void:
	var parts := GPUParticles3D.new()
	parts.name = "CampfireFlames"
	parts.amount = 28
	parts.lifetime = 0.75
	parts.position = base + Vector3(0.0, 0.25, 0.0)
	parts.visibility_aabb = AABB(Vector3(-1.0, -0.5, -1.0), Vector3(2.0, 2.5, 2.0))
	parts.layers = INTERIOR_LAYER
	parts.visibility_range_end = DECOR_VIS_RANGE
	parts.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.28
	pm.direction = Vector3.UP
	pm.spread = 14.0
	pm.initial_velocity_min = 0.5
	pm.initial_velocity_max = 1.1
	pm.gravity = Vector3(0.0, 0.9, 0.0)
	pm.scale_min = 0.6
	pm.scale_max = 1.1
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.4))
	curve.add_point(Vector2(0.25, 1.0))
	curve.add_point(Vector2(1.0, 0.0))
	var ct := CurveTexture.new()
	ct.curve = curve
	pm.scale_curve = ct
	var grad := Gradient.new()
	grad.set_color(0, Color(1.0, 0.75, 0.3, 1.0))
	grad.set_color(1, Color(0.8, 0.12, 0.02, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = grad
	pm.color_ramp = gt
	parts.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(0.42, 0.55)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.vertex_color_use_as_albedo = true
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	var tex := GradientTexture2D.new()
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	var g2 := Gradient.new()
	g2.set_color(0, Color(1.6, 1.3, 1.0, 1.0))
	g2.set_color(1, Color(0.0, 0.0, 0.0, 0.0))
	tex.gradient = g2
	mat.albedo_texture = tex
	quad.material = mat
	parts.draw_pass_1 = quad
	add_child(parts)


func _build_crystals() -> void:
	if not ResourceLoader.exists(CRYSTAL_SCENE):
		return
	var packed := load(CRYSTAL_SCENE) as PackedScene
	for c: Dictionary in layout.get("crystals", []):
		for it: Array in c.get("items", []):
			var sc := float(it[3])
			var inst := packed.instantiate() as Node3D
			inst.name = "Crystal_%s_%d" % [String(c.get("tag", "")), crystal_count]
			var xf_basis := Basis(Vector3.UP, float(it[4])) * Basis(Vector3.RIGHT, float(it[5])) * Basis.from_scale(Vector3.ONE * sc)
			inst.transform = Transform3D(xf_basis, Vector3(float(it[0]), float(it[1]) + 7.3 * sc * 0.55, float(it[2])))
			add_child(inst)
			for mi: MeshInstance3D in _mesh_instances(inst):
				mi.layers = INTERIOR_LAYER
				mi.visibility_range_end = DECOR_VIS_RANGE
				mi.material_override = _crystal_material(mi)
			crystal_count += 1


var _crystal_mat: Material = null


## Kryształy jaskini: wspólny materiał CrystalC z łagodniejszą, chłodniejszą poświatą (kopia — oryginał bez zmian).
func _crystal_material(mi: MeshInstance3D) -> Material:
	if _crystal_mat != null:
		return _crystal_mat
	var src := mi.get_active_material(0)
	if src is StandardMaterial3D:
		var m := (src as StandardMaterial3D).duplicate() as StandardMaterial3D
		m.albedo_color = Color(0.45, 0.82, 0.95, 0.62)
		m.emission = Color(0.06, 0.38, 0.62)
		m.emission_energy_multiplier = 0.85
		_crystal_mat = m
	else:
		_crystal_mat = src
	return _crystal_mat


## Siatka nawigacji wnętrza (parametry agenta jak EnemyNavBaker) z trójkątów kolizji; wypiek asynchroniczny.
## Siatka przeciwników wokół gracza zbiera tylko proste kształty, więc wnętrze ma własny region,
## a NavigationLink3D łączy plac przed wylotem z dnem tunelu.
func _build_navigation() -> void:
	if body == null:
		return
	nav_region = NavigationRegion3D.new()
	nav_region.name = "CaveNavigation"
	add_child(nav_region)
	var src := NavigationMeshSourceGeometryData3D.new()
	for cs: Node in body.get_children():
		if cs is CollisionShape3D and (cs as CollisionShape3D).shape is ConcavePolygonShape3D:
			src.add_faces(((cs as CollisionShape3D).shape as ConcavePolygonShape3D).get_faces(), (cs as CollisionShape3D).transform)
	var nm := NavigationMesh.new()
	EnemyNavBaker._configure(nm)
	# Tylko wnętrze (bez wierzchu masywu i placu przed wylotem).
	nm.filter_baking_aabb = AABB(Vector3(-47.0, -12.0, 0.5), Vector3(61.0, 13.5, 62.0))
	NavigationServer3D.bake_from_source_geometry_data_async(nm, src, _on_nav_baked.bind(nm))
	nav_link = NavigationLink3D.new()
	nav_link.name = "CaveEntranceLink"
	nav_link.bidirectional = true
	var start := Vector3(0.0, 0.0, -3.5)
	var end := Vector3(-0.3, 0.0, 4.5)
	var t3d: Object = _terrain.terrain3d.get("data") if _terrain.terrain3d != null else null
	var ws := global_transform * start if is_inside_tree() else transform * start
	var gh: float = _terrain.get_height_at(ws.x, ws.z)
	if t3d != null:
		var h3: float = t3d.call("get_height", ws)
		if not is_nan(h3):
			gh = h3
	start.y = gh - (global_position.y if is_inside_tree() else position.y)
	var fl := _grid_value(_floor, end.x, end.z)
	end.y = fl if not is_nan(fl) else -1.0
	nav_link.start_position = start
	nav_link.end_position = end
	add_child(nav_link)


func _on_nav_baked(nm: NavigationMesh) -> void:
	call_deferred("_apply_nav", nm)


func _apply_nav(nm: NavigationMesh) -> void:
	if nav_region != null and is_instance_valid(nav_region):
		nav_region.navigation_mesh = nm
		nav_ready = nm.get_polygon_count() > 0


func _build_probes() -> void:
	for p: Dictionary in layout.get("probes", []):
		var probe := ReflectionProbe.new()
		probe.name = String(p["name"])
		probe.position = _v3(p["center"])
		probe.size = _v3(p["size"])
		probe.update_mode = ReflectionProbe.UPDATE_ONCE
		probe.interior = true
		probe.box_projection = true
		probe.enable_shadows = false
		probe.intensity = 0.7
		probe.max_distance = 45.0
		probe.ambient_mode = ReflectionProbe.AMBIENT_COLOR
		probe.ambient_color = Color(0.11, 0.105, 0.10)
		probe.ambient_color_energy = 0.5
		probe.blend_distance = 2.0
		add_child(probe)
		probes.append(probe)


## Stary zastępczy łuk J-17 z WorldDressing (głazy z kolizją za wylotem, czarna wnęka) zasłaniałby tunel:
## usuwamy głazy i chowamy zastępnik; zostają znacznik, etykieta kodu i pochodnia przy wejściu.
func _replace_location_dressing() -> void:
	var lroot := _terrain.get_locations_root()
	if lroot == null:
		return
	var marker := lroot.get_node_or_null(CODE)
	if marker == null:
		return
	for child: Node in marker.get_children():
		if child is Label3D or String(child.name).begins_with("Light_") or String(child.name) == "Body":
			continue
		if String(child.name).begins_with("Placeholder"):
			(child as Node3D).visible = false
			continue
		marker.remove_child(child)
		child.queue_free()
		removed_dressing += 1
	marker.set_meta("cave_interior", true)


# --- haki świata (po _ready sceny świata) ----------------------------------------------------------

func _install_world_hooks() -> void:
	if _terrain == null or not is_instance_valid(_terrain):
		return
	var root := _terrain.get_parent()
	if root == null:
		return
	# Słońce i poblask nieba nie oświetlają wnętrza (bez przecieków cieni na dużym dystansie).
	for n: Node in root.get_children():
		if n is DirectionalLight3D:
			(n as DirectionalLight3D).light_cull_mask &= ~INTERIOR_LAYER
	# Wysokość gruntu dla AI: w wylocie (dziury Terrain3D) — dno tunelu dla siatki nawigacji;
	# zwierzęta pod jaskinią dostają najniższe dno (zabezpieczenie „nie pod terenem” nie wypycha ich na łąkę).
	var enemies := root.get_node_or_null("Enemies")
	if enemies != null and "nav" in enemies and enemies.get("nav") != null:
		var nav: Object = enemies.get("nav")
		var orig_nav: Callable = nav.get("height_fn")
		if orig_nav.is_valid():
			nav.set("height_fn", func(x: float, z: float) -> float:
				var f := nav_floor_at(x, z)
				return f if not is_nan(f) else float(orig_nav.call(x, z)))
			nav.set("last_center", Vector3.INF)
	var wildlife := root.get_node_or_null("Wildlife")
	if wildlife != null and "height_fn" in wildlife:
		var orig_wl: Callable = wildlife.get("height_fn")
		if orig_wl.is_valid():
			var wrapped := func(x: float, z: float) -> float:
				var h := float(orig_wl.call(x, z))
				var f := ground_floor_at(x, z)
				return f if not is_nan(f) and f < h else h
			wildlife.set("height_fn", wrapped)
			var stack: Array[Node] = [wildlife]
			while not stack.is_empty():
				var n: Node = stack.pop_back()
				if n != wildlife and "ground_height_fn" in n and (n.get("ground_height_fn") as Callable).is_valid():
					n.set("ground_height_fn", wrapped)
				stack.append_array(n.get_children())
	hooks_installed = true


## Ukrywa (skala 0) instancje MultiMesh świata — trawę, drzewa, rekwizyty — które wypadają w masywie
## lub w wylocie (teren jest tam wycięty, a obiekty stały na dawnym gruncie).
func clear_surface_clutter() -> int:
	if _terrain == null:
		return 0
	var root := _terrain.get_parent() if _terrain.get_parent() != null else _terrain
	var aabb := _footprint_aabb()
	var n := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node == self:
			continue
		stack.append_array(node.get_children())
		if not (node is MultiMeshInstance3D):
			continue
		var mmi := node as MultiMeshInstance3D
		var mm := mmi.multimesh
		if mm == null or mm.instance_count == 0 or mm.transform_format != MultiMesh.TRANSFORM_3D:
			continue
		var gaabb := mmi.global_transform * mm.get_aabb()
		if not gaabb.intersects(aabb):
			continue
		var xf_g := mmi.global_transform
		for i in range(mm.instance_count):
			var xf := mm.get_instance_transform(i)
			if xf.basis.get_scale().length_squared() < 1e-8:
				continue
			var wp := xf_g * xf.origin
			if _clutter_blocked(wp):
				mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), xf.origin))
				n += 1
	cleared_instances += n
	return n


func _footprint_aabb() -> AABB:
	var a := AABB(global_transform * Vector3(-14.0, -12.0, -3.0), Vector3.ZERO)
	for c: Vector3 in [Vector3(14.0, 14.0, -3.0), Vector3(-14.0, 14.0, 22.0), Vector3(14.0, -12.0, 22.0)]:
		a = a.expand(global_transform * c)
	return a


## Czy obiekt na gruncie w wp koliduje z masywem/wylotem (sprawdzenie promieniem z góry w kolizji jaskini).
func _clutter_blocked(wp: Vector3) -> bool:
	var lp := to_local(wp)
	if lp.z < -2.5 or lp.z > 22.0 or absf(lp.x) > 14.0:
		return false
	var ground := _terrain.get_height_at(wp.x, wp.z)
	if absf(wp.y - ground) > 1.5:
		return false
	# Kolumna z dziurą Terrain3D albo pod masywem (strop jaskini / skała ponad pierwotnym gruntem).
	if _is_hole_near(wp.x, wp.z):
		return true
	if body == null or not body.is_inside_tree():
		return false
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(Vector3(wp.x, ground + 25.0, wp.z), Vector3(wp.x, ground - 0.2, wp.z), 1)
	q.hit_back_faces = false
	var hit := space.intersect_ray(q)
	return not hit.is_empty() and hit.get("collider") == body and float((hit["position"] as Vector3).y) > ground + 0.25


func _is_hole_near(wx: float, wz: float) -> bool:
	# Wierzchołki Terrain3D: jednakowy odstęp SX / (W - 1) w obu osiach, początek w (-SX/2, -SZ/2).
	var data := _terrain.data
	var fxz := data.world_to_source_px(wx, wz)  # siatka wyspy (dziura z cave_j17_layout.json)
	var fx := fxz.x
	var fz := fxz.y
	for dx in [0, 1]:
		for dz in [0, 1]:
			if _hole_set.has(Vector2i(int(floor(fx)) + dx, int(floor(fz)) + dz)):
				return true
	return false


# --- zapytania ------------------------------------------------------------------------------------

func local_point(key: String) -> Vector3:
	var pts: Dictionary = layout.get("points", {})
	return _v3(pts[key]) if pts.has(key) else Vector3.ZERO


func world_point(key: String) -> Vector3:
	return global_transform * local_point(key)


func _grid_value(arr: PackedFloat32Array, lx: float, lz: float) -> float:
	var fx := (lx - _gx0) / _gstep
	var fz := (lz - _gz0) / _gstep
	var i0 := int(floor(fx))
	var k0 := int(floor(fz))
	if i0 < 0 or k0 < 0 or i0 >= _gnx - 1 or k0 >= _gnz - 1:
		return NAN
	var tx := fx - float(i0)
	var tz := fz - float(k0)
	var v00 := arr[i0 * _gnz + k0]
	var v10 := arr[(i0 + 1) * _gnz + k0]
	var v01 := arr[i0 * _gnz + k0 + 1]
	var v11 := arr[(i0 + 1) * _gnz + k0 + 1]
	if is_nan(v00) or is_nan(v10) or is_nan(v01) or is_nan(v11):
		var best := NAN
		var best_d := 9.0
		for c: Array in [[v00, 0.0, 0.0], [v10, 1.0, 0.0], [v01, 0.0, 1.0], [v11, 1.0, 1.0]]:
			var d := Vector2(tx - float(c[1]), tz - float(c[2])).length_squared()
			if not is_nan(float(c[0])) and d < best_d and d <= 0.5:
				best = float(c[0])
				best_d = d
		return best
	return lerpf(lerpf(v00, v10, tx), lerpf(v01, v11, tx), tz)


## Dno jaskini (Y świata) w kolumnie (x, z) albo NAN poza wnętrzem.
func ground_floor_at(wx: float, wz: float) -> float:
	if not built:
		return NAN
	var lp := to_local(Vector3(wx, global_position.y, wz))
	var f := _grid_value(_floor, lp.x, lp.z)
	return NAN if is_nan(f) else f + global_position.y


## Wysokość dla siatki nawigacji: tylko w wylocie, gdzie teren Terrain3D jest wycięty (dno tunelu).
func nav_floor_at(wx: float, wz: float) -> float:
	if not built or not _is_hole_near(wx, wz):
		return NAN
	return ground_floor_at(wx, wz)


## Udział „wnętrza” w punkcie (0 = na zewnątrz/na masywie, 1 = głęboko w jaskini).
func interior_factor(world_pos: Vector3) -> float:
	if not built:
		return 0.0
	var lp := to_local(world_pos)
	var f := _grid_value(_floor, lp.x, lp.z)
	if is_nan(f):
		return 0.0
	var c := _grid_value(_ceil, lp.x, lp.z)
	if lp.y < f - 1.5 or (not is_nan(c) and lp.y > c + 0.6):
		return 0.0
	return smoothstep(_depth0, _depth1, lp.z)


# --- pętla: migotanie świateł, klimat wnętrza dla kamery -------------------------------------------

func _process(delta: float) -> void:
	if not built:
		return
	_frame += 1
	if not _clear_frames.is_empty() and _frame >= _clear_frames[0]:
		_clear_frames.pop_front()
		clear_surface_clutter()
	_clock += delta
	for e: Dictionary in _flicker:
		var l := e["light"] as OmniLight3D
		var ph := float(e["phase"])
		var wave := sin(_clock * 7.1 + ph) * 0.55 + sin(_clock * 12.9 + ph * 1.7) * 0.3 + sin(_clock * 23.0 + ph * 0.6) * 0.15
		l.light_energy = maxf(0.3, float(e["energy"]) + wave * float(e["flicker"]))
	_update_camera_environment()


func _update_camera_environment() -> void:
	var cam := get_viewport().get_camera_3d() if get_viewport() != null else null
	if cam != _env_cam and _env_cam != null and is_instance_valid(_env_cam) and _env_cam.environment == _env:
		_env_cam.environment = _env_prev
	if cam == null:
		_env_cam = null
		return
	var f := interior_factor(cam.global_position)
	interior_factor_now = f
	if f <= 0.001:
		if cam.environment == _env and _env != null:
			cam.environment = _env_prev
		_env_cam = cam
		return
	if _env == null:
		_base_env = get_world_3d().environment if get_world_3d() != null else null
		if _base_env == null:
			return
		_env = _base_env.duplicate() as Environment
		Gfx.adopt_environment(_env)
	if cam.environment != _env:
		_env_prev = cam.environment
		cam.environment = _env
	_env_cam = cam
	_blend_environment(f)


func _blend_environment(f: float) -> void:
	var b := _base_env
	var e := _env
	e.ambient_light_energy = lerpf(b.ambient_light_energy, 0.45, f)
	e.fog_density = lerpf(b.fog_density, 0.0, f)
	e.fog_height_density = lerpf(b.fog_height_density, 0.0, f)
	e.fog_sky_affect = lerpf(b.fog_sky_affect, 0.0, f)
	e.volumetric_fog_density = lerpf(b.volumetric_fog_density, 0.010, f)
	e.volumetric_fog_ambient_inject = lerpf(b.volumetric_fog_ambient_inject, 0.0, f)
	e.volumetric_fog_sky_affect = lerpf(b.volumetric_fog_sky_affect, 0.0, f)
	e.volumetric_fog_albedo = b.volumetric_fog_albedo.lerp(Color(0.62, 0.6, 0.56), f)
	e.sdfgi_energy = lerpf(b.sdfgi_energy, 0.3, f)
	e.ssao_intensity = lerpf(b.ssao_intensity, 0.9, f)
	e.tonemap_exposure = lerpf(b.tonemap_exposure, 1.5, f)
	e.adjustment_brightness = lerpf(b.adjustment_brightness, 1.08, f)
