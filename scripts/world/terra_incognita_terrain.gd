class_name TerraIncognitaTerrain
extends Node3D

## Teren wyspy „Terra Incognita” zbudowany z heightmapy i splatmapy wygenerowanych z karty wyspy.
## Domyślnie używa dodatku Terrain3D (addons/terrain_3d): heightmapa z data/terrain/*.r16, mapa kontrolna
## z terra_incognita_control.r32 (ID tekstur + mieszanie), kolizja Terrain3D i instancer dla skał.
## Bez Terrain3D (lub use_terrain3d = false) buduje zapasową siatkę ArrayMesh z kolizją HeightMapShape3D.
## Do tego płaszczyzna wody, znaczniki POI i zabudowa/roślinność (WorldDressing).

signal terrain_built()

const WATER_Y: float = 0.0
const DISTANCE_LABEL_RANGE: float = 70.0

@export_range(1, 16, 1) var mesh_step: int = 2
@export var build_collision: bool = true
@export var build_water: bool = true
@export var spawn_poi_markers: bool = true
@export var use_terrain3d: bool = true
@export var spawn_dressing: bool = true
## Gdy scena ma zapisany kontener LokacjeZapisane z dziećmi (przycisk w WorldBake), lokacje są brane z niego
## zamiast generowane w czasie działania. Fałsz = zawsze generuj w czasie działania.
@export var use_baked_locations: bool = true
## Tryb sceny (scenes/world/start_region.tscn): teren Terrain3D, woda, lokacje i POI są zapisane w scenie
## i edytowalne; nic nie jest generowane w czasie działania (bez WorldDressing). Dane (heightmapa, lokacje, POI)
## z `data_meta_path`; pozycje lokacji/POI są czytane z węzłów sceny.
@export var scene_mode: bool = false
@export var data_meta_path: String = "res://data/terrain/start_region/meta.json"
@export var scene_terrain3d_path: NodePath = NodePath("Terrain3D")
@export var scene_locations_path: NodePath = NodePath("../LokacjeZapisane")
@export var scene_poi_path: NodePath = NodePath("../PunktyZainteresowania")
## Klasztor Ala Sol (opcjonalny): jego obrys wyklucza spawn wrogów i zwierząt, światła migoczą.
@export var scene_monastery_path: NodePath = NodePath("../KlasztorAlaSol")
## Grywalne wnętrza jaskiń (na razie J-17, scripts/world/cave_j17.gd) — dziury w Terrain3D nad wylotem.
@export var spawn_caves: bool = true

const WATER_MATERIAL_PATH := "res://materials/water.tres"
const CONTROL_PATH := "res://data/terrain/terra_incognita_control.r32"
## Mapa kolorów (żleby, makro-wariacja) — RGBA8, alfa = szorstkość (0,5 = bez zmian).
const COLOR_PATH := "res://data/terrain/terra_incognita_color.rgba8"
## Tekstury Terrain3D (ID = indeks) — zgodne z assets/blender/terrain3d_control_pass.py.
const TEXTURE_IDS := [
	["wilgotna trawa łąkowa", "res://assets/textures/terrain_v2/damp_meadow_grass", 0.14],
	["ściółka iglasta", "res://assets/textures/terrain_v2/forest_needles", 0.14],
	["łupek klifowy", "res://assets/textures/terrain_v2/cliff_slate", 0.07],
	["mokry piasek", "res://assets/textures/terrain_v2/damp_shore_sand", 0.14],
	["błotnista ziemia i drogi", "res://assets/textures/terrain_v2/muddy_road_dirt", 0.13],
	["klif nadmorski", "res://assets/textures/terrain_v2/coastal_cliff", 0.08],
	["granit ze szronem", "res://assets/textures/terrain_v2/alpine_crag", 0.06],
	["otoczaki rzeczne", "res://assets/textures/terrain_v2/river_pebbles", 0.16],
	["mokry torf", "res://assets/textures/terrain_v2/wetland_peat", 0.12],
	["mech i porosty", "res://assets/textures/terrain_v2/moss_lichen", 0.12],
	["bruk twierdzy", "res://assets/textures/terrain_v2/cobblestone", 0.20],
	["obsydian wulkaniczny", "res://assets/textures/terrain_v2/volcanic_obsidian", 0.09],
	["kamień runiczny", "res://assets/textures/terrain_v2/barrow_runestone", 0.16],
]
## Tekstury terenu v2 (assets/textures/terrain_v2, generator assets/blender/terrain_v2_textures.py);
## wszystkie 13 warstw Terrain3D korzysta ze spójnej palety dark-fantasy.
const PROJECTED_TEXTURES := [2, 5, 6, 9, 11]

var data: TerrainData = null
var grid_w: int = 0
var grid_d: int = 0
var cell_x: float = 1.0
var cell_z: float = 1.0
var grid_heights: PackedFloat32Array = PackedFloat32Array()

var mesh_instance: MeshInstance3D = null
var body: StaticBody3D = null
var water_instance: MeshInstance3D = null
var poi_root: Node3D = null
## Węzeł Terrain3D (typ nieopisany statycznie, by skrypt działał także bez dodatku).
var terrain3d: Node3D = null
var dressing: WorldDressing = null
var cave_j17: CaveJ17 = null
var built: bool = false
## Korzeń znaczników lokacji w trybie sceny (zapisany kontener).
var scene_locations_root: Node3D = null
var _flicker: Array[Dictionary] = []
var _flicker_clock: float = 0.0


func _ready() -> void:
	build()


func _exit_tree() -> void:
	WorldSFX.clear_surface_map()


func build() -> bool:
	if built:
		return true
	if scene_mode:
		return _build_from_scene()
	data = TerrainData.new()
	if not data.load_from_disk():
		return false
	if use_terrain3d and ClassDB.class_exists("Terrain3D"):
		_build_terrain3d()
	else:
		_build_grid()
		_build_mesh()
		if build_collision:
			_build_collision()
	if build_water:
		_build_water()
	WorldSFX.use_surface_map(CONTROL_PATH, data.width, data.depth, data.world_size_x, data.world_size_z)
	if spawn_poi_markers:
		_spawn_poi_markers()
	if spawn_dressing:
		dressing = WorldDressing.new()
		dressing.name = "WorldDressing"
		if use_baked_locations:
			dressing.baked_container = _find_baked_container()
		add_child(dressing)
		dressing.build(data, terrain3d)
	if spawn_caves:
		cave_j17 = CaveJ17.new()
		cave_j17.name = "CaveJ17"
		add_child(cave_j17)
		cave_j17.build(self)
	built = true
	terrain_built.emit()
	return true


const BAKED_CONTAINER_NAME := "LokacjeZapisane"


## Kontener zapisanych lokacji — rodzeństwo terenu w scenie świata (start_region.tscn); null, gdy go nie ma.
func _find_baked_container() -> Node3D:
	var parent := get_parent()
	if parent == null:
		return null
	return parent.get_node_or_null(BAKED_CONTAINER_NAME) as Node3D


## Korzeń znaczników lokacji: zapisany kontener (tryb sceny) albo węzeł Locations z WorldDressing.
func get_locations_root() -> Node3D:
	if scene_locations_root != null:
		return scene_locations_root
	if dressing != null:
		return dressing.locations_root
	return null


## Tryb sceny: używa Terrain3D, wody, lokacji i POI zapisanych w scenie; czyta tylko dane i pozycje z węzłów.
func _build_from_scene() -> bool:
	data = TerrainData.new()
	if not data.load_from_disk(data_meta_path):
		return false
	terrain3d = get_node_or_null(scene_terrain3d_path) as Node3D
	poi_root = get_node_or_null(scene_poi_path) as Node3D
	scene_locations_root = get_node_or_null(scene_locations_path) as Node3D
	water_instance = get_node_or_null("Water") as MeshInstance3D
	# Pozycje z węzłów sceny (ręczne przesunięcie w edytorze = to, czego używa gra).
	for root_node: Node3D in [scene_locations_root, poi_root]:
		if root_node == null:
			continue
		for m: Node in root_node.get_children():
			if m is Node3D:
				data.set_entry_world(String(m.name), Vector2((m as Node3D).position.x, (m as Node3D).position.z))
	WorldSFX.use_surface_map(String(data.meta.get("controlmap", CONTROL_PATH)), data.width, data.depth, data.world_size_x, data.world_size_z)
	_setup_scene_monastery()
	_register_scene_lights()
	if spawn_caves:
		cave_j17 = CaveJ17.new()
		cave_j17.name = "CaveJ17"
		add_child(cave_j17)
		cave_j17.build(self)
	built = true
	terrain_built.emit()
	return true


## Klasztor: usuwa z instancji glb znaczniki LIGHT_/PROP_ (światła i kolizje są zapisanymi węzłami sceny)
## i dodaje punkty obrysu do wykluczenia spawnu (zgodnie z pozycją węzła, także po ręcznym przesunięciu).
func _setup_scene_monastery() -> void:
	var mon := get_node_or_null(scene_monastery_path) as Node3D
	if mon == null:
		return
	var inst := mon.get_node_or_null("Monastery")
	if inst != null:
		for n: Node in inst.get_children():
			var nm := String(n.name)
			if nm.begins_with("LIGHT_") or nm.begins_with("PROP_"):
				inst.remove_child(n)
				n.queue_free()
	var plan: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(data_meta_path.get_base_dir() + "/monastery.json")) if FileAccess.file_exists(data_meta_path.get_base_dir() + "/monastery.json") else {}
	var c: Array = plan.get("center_local", [-19.4, 3.5])
	var h: Array = plan.get("half_extents", [64.6, 49.5])
	var step := 28.0
	var nx := int(ceil(float(h[0]) * 2.0 / step))
	var nz := int(ceil(float(h[1]) * 2.0 / step))
	for i in range(nx + 1):
		for j in range(nz + 1):
			var lp := Vector3(float(c[0]) - float(h[0]) + float(h[0]) * 2.0 * float(i) / float(nx), 0.0, float(c[1]) - float(h[1]) + float(h[1]) * 2.0 * float(j) / float(nz))
			var wp := mon.transform * lp
			data.extra_avoid.append(Vector3(wp.x, 0.0, wp.z))


## Migotanie świateł zapisanych w scenie (lokacje i klasztor) — to robił WorldDressing w czasie działania.
func _register_scene_lights() -> void:
	var roots: Array[Node] = [scene_locations_root, get_node_or_null(scene_monastery_path)]
	var idx := 0
	for r: Node in roots:
		if r == null:
			continue
		for marker: Node in r.get_children():
			for holder: Node in marker.get_children():
				if not String(holder.name).begins_with("Light_"):
					continue
				var omni := holder.get_node_or_null("Light") as OmniLight3D
				if omni == null:
					continue
				idx += 1
				var lantern := bool(holder.get_meta("lantern", false))
				_flicker.append({"light": omni, "energy": omni.light_energy, "flicker": 0.16 if lantern else 0.36, "phase": float(idx) * 1.43})


func _process(delta: float) -> void:
	if _flicker.is_empty():
		return
	_flicker_clock += delta
	for e: Dictionary in _flicker:
		var l := e["light"] as OmniLight3D
		if not is_instance_valid(l):
			continue
		var ph := float(e["phase"])
		var wave := sin(_flicker_clock * 7.2 + ph) * 0.6 + sin(_flicker_clock * 13.4 + ph * 1.6) * 0.4
		l.light_energy = maxf(0.4, float(e["energy"]) + wave * float(e["flicker"]))


func get_height_at(wx: float, wz: float) -> float:
	if data == null:
		return 0.0
	return data.height_at_world(wx, wz)


func get_poi_position(id: String) -> Vector3:
	if data == null:
		return Vector3.ZERO
	var poi := data.find_poi(id)
	if poi.is_empty():
		return Vector3.ZERO
	return data.poi_world_position(poi)


## Kamera do aktualizacji LOD (clipmap) i kolizji Terrain3D — ustawiana przez scenę świata.
func set_terrain_camera(camera: Camera3D) -> void:
	if terrain3d != null and camera != null:
		terrain3d.call("set_camera", camera)


func _build_terrain3d() -> void:
	terrain3d = ClassDB.instantiate("Terrain3D") as Node3D
	terrain3d.name = "Terrain3D"
	terrain3d.set("free_editor_textures", false)
	terrain3d.set("region_size", 512)
	terrain3d.set("vertex_spacing", data.world_size_x / float(data.width - 1))
	terrain3d.set("collision_mode", 3 if build_collision else 0)  # FULL_GAME / DISABLED
	var mat: Resource = terrain3d.get("material")
	if mat == null:  # w grze Terrain3D nie tworzy materiału przed wejściem do drzewa
		mat = ClassDB.instantiate("Terrain3DMaterial")
		terrain3d.set("material", mat)
	mat.set("world_background", 0)  # NONE — poza wyspą nie ma terenu (morze)
	mat.set("auto_shader_enabled", false)
	mat.set("dual_scaling_enabled", true)
	mat.set("macro_variation_enabled", true)
	mat.set("projection_enabled", true)
	mat.call("set_shader_param", "dual_scale_texture", 5)
	mat.call("set_shader_param", "dual_scale_reduction", 0.25)
	mat.call("set_shader_param", "macro_variation1", Color(1.0, 0.96, 0.9))
	mat.call("set_shader_param", "macro_variation2", Color(0.86, 0.9, 0.84))
	mat.call("set_shader_param", "noise1_scale", 0.02)
	mat.call("set_shader_param", "noise2_scale", 0.05)
	# Wilgoć z maski + dno rzeki (shaders/terrain_wet.gdshader); ignoruje alfę mapy kolorów (lustro w miastach).
	mat.set("shader_override", load("res://shaders/terrain_wet.gdshader"))
	mat.set("shader_override_enabled", true)
	mat.call("set_shader_param", "wetness_mask", load("res://assets/textures/wetness_mask.png"))
	mat.call("set_shader_param", "riverbed_mask", load("res://assets/textures/riverbed_mask.png"))
	mat.call("set_shader_param", "wetness_water_level", WATER_Y)
	mat.call("set_shader_param", "blend_sharpness", 0.75)
	var mask := 0
	for id: int in PROJECTED_TEXTURES:
		mask |= 1 << id
	mat.call("set_shader_param", "_texture_vertical_projections", mask)
	var assets: Resource = terrain3d.get("assets")
	if assets == null:
		assets = ClassDB.instantiate("Terrain3DAssets")
		terrain3d.set("assets", assets)
	for i in range(TEXTURE_IDS.size()):
		var def: Array = TEXTURE_IDS[i]
		var ta: Resource = ClassDB.instantiate("Terrain3DTextureAsset")
		ta.set("name", def[0])
		ta.set("albedo_texture", load(String(def[1]) + "_alb_ht.png"))
		ta.set("normal_texture", load(String(def[1]) + "_nrm_rgh.png"))
		ta.set("uv_scale", float(def[2]))
		var is_masonry := i == 10 or i == 12
		ta.set("detiling_rotation", 0.12 if is_masonry else 0.25)
		ta.set("detiling_shift", 0.10 if is_masonry else 0.15)
		# Mniej blasku i miękkie światło: płytsze normalne trawy, ściółki, torfu i mchu.
		if String(def[0]) in ["wilgotna trawa łąkowa", "ściółka iglasta", "mokry torf", "mech i porosty"]:
			ta.set("normal_depth", 0.55)
		assets.call("set_texture_asset", i, ta)
	add_child(terrain3d)

	var height_img := Image.create_from_data(data.width, data.depth, false, Image.FORMAT_RF, data.heights.to_byte_array())
	var control_img: Image = null
	var ctrl_bytes := FileAccess.get_file_as_bytes(CONTROL_PATH)
	if ctrl_bytes.size() == data.width * data.depth * 4:
		if spawn_caves:
			ctrl_bytes = CaveJ17.patch_control_bytes(ctrl_bytes, data.width)  # dziury nad wylotem jaskini
		# Bity uint32 Terrain3D zapisane wprost — w FORMAT_RF są interpretowane jak as_float(uint).
		control_img = Image.create_from_data(data.width, data.depth, false, Image.FORMAT_RF, ctrl_bytes)
	else:
		push_warning("TerraIncognitaTerrain: brak %s — teren bez mapy kontrolnej" % CONTROL_PATH)
	var color_img: Image = null
	var color_bytes := FileAccess.get_file_as_bytes(COLOR_PATH)
	if color_bytes.size() == data.width * data.depth * 4:
		color_img = Image.create_from_data(data.width, data.depth, false, Image.FORMAT_RGBA8, color_bytes)
	var origin := Vector3(-data.world_size_x * 0.5, 0.0, -data.world_size_z * 0.5)
	terrain3d.get("data").call("import_images", [height_img, control_img, color_img], origin, 0.0, 1.0)
	# Pełna kolizja całej wyspy (FULL_GAME) — ustawiana po wejściu do drzewa i imporcie danych.
	var collision: Object = terrain3d.get("collision")
	if collision != null:
		collision.set("mode", 3 if build_collision else 0)
		if build_collision:
			collision.call("build")


func _build_grid() -> void:
	@warning_ignore("integer_division")
	grid_w = int((data.width - 1) / mesh_step) + 1
	@warning_ignore("integer_division")
	grid_d = int((data.depth - 1) / mesh_step) + 1
	cell_x = data.world_size_x / float(grid_w - 1)
	cell_z = data.world_size_z / float(grid_d - 1)
	grid_heights.resize(grid_w * grid_d)
	var sx := float(data.width - 1) / float(grid_w - 1)
	var sz := float(data.depth - 1) / float(grid_d - 1)
	for j in range(grid_d):
		for i in range(grid_w):
			grid_heights[j * grid_w + i] = data.sample_px(float(i) * sx, float(j) * sz)


func _grid_h(i: int, j: int) -> float:
	return grid_heights[clampi(j, 0, grid_d - 1) * grid_w + clampi(i, 0, grid_w - 1)]


func _build_mesh() -> void:
	var count := grid_w * grid_d
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	vertices.resize(count)
	normals.resize(count)
	uvs.resize(count)

	var half_x := data.world_size_x * 0.5
	var half_z := data.world_size_z * 0.5
	for j in range(grid_d):
		var fz := float(j) / float(grid_d - 1)
		for i in range(grid_w):
			var fx := float(i) / float(grid_w - 1)
			var idx := j * grid_w + i
			var h := grid_heights[idx]
			vertices[idx] = Vector3(fx * data.world_size_x - half_x, h, fz * data.world_size_z - half_z)
			var h_l := _grid_h(i - 1, j)
			var h_r := _grid_h(i + 1, j)
			var h_u := _grid_h(i, j - 1)
			var h_d := _grid_h(i, j + 1)
			normals[idx] = Vector3((h_l - h_r) * cell_z, 2.0 * cell_x * cell_z, (h_u - h_d) * cell_x).normalized()
			uvs[idx] = Vector2(fx, fz)

	var indices := PackedInt32Array()
	indices.resize((grid_w - 1) * (grid_d - 1) * 6)
	var k := 0
	for j in range(grid_d - 1):
		for i in range(grid_w - 1):
			var v00 := j * grid_w + i
			var v10 := v00 + 1
			var v01 := v00 + grid_w
			var v11 := v01 + 1
			indices[k] = v00
			indices[k + 1] = v10
			indices[k + 2] = v01
			indices[k + 3] = v10
			indices[k + 4] = v11
			indices[k + 5] = v01
			k += 6

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, _make_material())

	mesh_instance = MeshInstance3D.new()
	mesh_instance.name = "TerrainMesh"
	mesh_instance.mesh = mesh
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(mesh_instance)


func _make_material() -> Material:
	var shader := load("res://shaders/terrain_splat.gdshader") as Shader
	var splat := load("res://data/terrain/terra_incognita_splat.png") as Texture2D
	if shader == null or splat == null:
		var fallback := StandardMaterial3D.new()
		fallback.albedo_color = Color(0.25, 0.32, 0.16)
		return fallback
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("splat_map", splat)
	mat.set_shader_parameter("world_size", Vector2(data.world_size_x, data.world_size_z))
	var layers := {
		"grass": "terrain_grass",
		"forest": "terrain_forest_floor",
		"rock": "terrain_cliff_rock",
		"sand": "terrain_sand",
	}
	for key: String in layers:
		var base := "res://assets/textures/%s" % layers[key]
		var alb := load(base + "_albedo.png") as Texture2D
		var nrm := load(base + "_normal.png") as Texture2D
		if alb != null:
			mat.set_shader_parameter("%s_albedo" % key, alb)
		if nrm != null:
			mat.set_shader_parameter("%s_normal" % key, nrm)
	return mat


func _build_collision() -> void:
	body = StaticBody3D.new()
	body.name = "TerrainBody"
	var shape := HeightMapShape3D.new()
	shape.map_width = grid_w
	shape.map_depth = grid_d
	shape.map_data = grid_heights
	var col := CollisionShape3D.new()
	col.name = "TerrainCollision"
	col.shape = shape
	col.scale = Vector3(cell_x, 1.0, cell_z)
	body.add_child(col)
	add_child(body)


func _build_water() -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(data.world_size_x * 2.6, data.world_size_z * 2.6)
	plane.subdivide_width = 32
	plane.subdivide_depth = 32
	plane.material = _water_material()
	water_instance = MeshInstance3D.new()
	water_instance.name = "Water"
	water_instance.mesh = plane
	water_instance.position = Vector3(0.0, WATER_Y, 0.0)
	water_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(water_instance)


## Materiał wody: docelowy z materials/water.tres (wygląd wody należy do agenta shaderów),
## a bez niego — prosty zapasowy materiał przezroczysty.
func _water_material() -> Material:
	if ResourceLoader.exists(WATER_MATERIAL_PATH):
		return load(WATER_MATERIAL_PATH) as Material
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.08, 0.30, 0.34, 0.78)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.roughness = 0.06
	mat.metallic_specular = 0.6
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat


func _spawn_poi_markers() -> void:
	poi_root = Node3D.new()
	poi_root.name = "PointsOfInterest"
	add_child(poi_root)
	for poi: Dictionary in data.poi_list:
		var marker := Marker3D.new()
		marker.name = String(poi.get("id", "poi"))
		marker.position = data.poi_world_position(poi)
		marker.set_meta("poi_name", String(poi.get("name", "")))
		marker.set_meta("poi_type", String(poi.get("type", "")))
		marker.add_to_group("poi")
		var label := Label3D.new()
		label.text = String(poi.get("name", ""))
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.pixel_size = 0.03
		label.font_size = 48
		label.outline_size = 12
		label.position = Vector3(0.0, 14.0, 0.0)
		label.visibility_range_end = DISTANCE_LABEL_RANGE
		label.no_depth_test = false
		marker.add_child(label)
		poi_root.add_child(marker)
