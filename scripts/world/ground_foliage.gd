class_name GroundFoliage
extends Node3D

## Gęsta, kołysząca się na wietrze 3D roślinność przyziemna i niska mgła na całej wyspie Terra Incognita:
## - gęste kępy soczystej trawy na łąkach, stokach i brzegach rzek,
## - łąkowe kwiaty polne (białe stokrotki, lawendowa koniczyna, złoty jaskier) na otwartych polanach,
## - górskie i wrzosowiskowe kępy złoto-rdzawych wrzosów oraz turzyc,
## - leśne paprocie w puszczach i na cienistych stokach,
## - wysokie trzciny wzdłuż brzegów rzek, jezior i mokradeł,
## - subtelne, sunące pasma niskiej mgły nad brzegami wód, bagnami i górskimi dolinami.
## Renderowana przez chunkowane MultiMeshInstance3D (128 m) z płynnym zanikaniem (visibility_range).

const SEED: int = 918273
const CHUNK_SIZE: float = 128.0
const SPLAT_PATH := "res://data/terrain/terra_incognita_splat.png"
const WATER_PATH := "res://data/terrain/terra_incognita_water.png"
const CONTROL_PATH := "res://data/terrain/terra_incognita_control.r32"
## Szablon z shaderem wiatru i parametrami światła w łanie (kolory ustawiane per roślina).
const GRASS_MATERIAL_PATH := "res://materials/vegetation/grass.tres"
const MIST_SHADER_PATH := "res://shaders/ground_mist.gdshader"

@export var terrain_path: NodePath = NodePath("../Terrain")
@export_range(0.0, 2.0, 0.1) var density: float = 1.0
@export var max_instances: int = 34000

var grass_count: int = 0
var wildflower_count: int = 0
var heather_count: int = 0
var fern_count: int = 0
var reed_count: int = 0
var mist_count: int = 0
var chunk_nodes: Array[MultiMeshInstance3D] = []
var built: bool = false

var _terrain: TerraIncognitaTerrain = null
var _splat: Image = null
var _water: Image = null
var _control_bytes: PackedByteArray = PackedByteArray()
var _pads: Array = []  # [Vector2 xz, float radius]


func _ready() -> void:
	_terrain = get_node_or_null(terrain_path) as TerraIncognitaTerrain
	if _terrain == null:
		return
	if _terrain.built:
		build()
	else:
		_terrain.terrain_built.connect(build, CONNECT_ONE_SHOT)


func total_count() -> int:
	return grass_count + wildflower_count + heather_count + fern_count + reed_count + mist_count


func build() -> int:
	if built:
		return total_count()
	if _terrain == null:
		_terrain = get_node_or_null(terrain_path) as TerraIncognitaTerrain
	if _terrain == null or _terrain.data == null or not _terrain.data.loaded or density <= 0.0:
		return 0

	_load_maps()
	_collect_clear_zones()

	var grass_mesh := _make_grass_tuft_mesh()
	var wildflower_mesh := _make_wildflower_tuft_mesh()
	var heather_mesh := _make_heather_tuft_mesh()
	var fern_mesh := _make_fern_mesh()
	var reed_mesh := _make_reed_clump_mesh()
	var mist_mesh := _make_ground_mist_mesh()

	var kinds: Array[String] = ["grass", "wildflower", "heather", "fern", "reed", "mist"]
	var buckets: Dictionary = {}  # Vector2i -> {kind: Array[Transform3D]}
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED

	var data := _terrain.data
	var half_x := data.world_size_x * 0.5
	var half_z := data.world_size_z * 0.5
	var step_m := clampf(7.2 / sqrt(maxf(density, 0.1)), 5.2, 20.0)

	var z := -half_z + 10.0
	while z < half_z - 10.0:
		var x := -half_x + 10.0
		while x < half_x - 10.0:
			if total_count() >= max_instances:
				break
			var wx := x + rng.randf_range(-step_m * 0.45, step_m * 0.45)
			var wz := z + rng.randf_range(-step_m * 0.45, step_m * 0.45)
			var h := data.height_at_world(wx, wz)
			if h < data.sea_level + 0.12 or h > 82.0:
				x += step_m
				continue
			if _in_clear_zone(wx, wz):
				x += step_m
				continue

			var slope := _slope_deg(data, wx, wz)
			if slope > 32.0:
				x += step_m
				continue

			# Unikaj brukowanych placów (ID 10) i błotnistych dróg (ID 4) z mapy kontrolnej Terrain3D.
			var base_tex_id := _control_base_id(data, wx, wz)
			if base_tex_id == 10 or base_tex_id == 4:
				x += step_m
				continue

			var w_near := _water_halo(data, wx, wz)
			var splat := _splat_at(data, wx, wz)

			var kind := ""
			var sc := 1.0
			var y_off := -0.04
			if w_near > 0.22 and h < data.sea_level + 3.2 and slope < 20.0:
				# Brzegi rzek, jezior i mokradeł: gęste trzciny + pasma niskiej mgły.
				if rng.randf() < 0.76:
					kind = "reed"
					sc = rng.randf_range(0.85, 1.55)
				else:
					kind = "grass"
					sc = rng.randf_range(0.95, 1.45)
				# Subtelne pasmo mgły unoszące się nad linią wody (jak na mokradłach i jeziorach).
				if mist_count < 650 and rng.randf() < 0.085:
					_append_bucket(buckets, kinds, half_x, half_z, "mist",
						Transform3D(Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(Vector3(rng.randf_range(1.0, 1.8), rng.randf_range(0.85, 1.35), rng.randf_range(1.0, 1.8))),
							Vector3(wx, h + rng.randf_range(0.45, 1.15), wz)))
					mist_count += 1
			elif h >= 36.0 and slope < 28.0:
				# Wyższe zbocza i górskie siodła: wrzosy, suche kępy turzycy i rzadkie pasma górskiej mgły.
				if rng.randf() < 0.42:
					kind = "heather"
					sc = rng.randf_range(0.80, 1.35)
				if mist_count < 780 and h >= 44.0 and rng.randf() < 0.022:
					_append_bucket(buckets, kinds, half_x, half_z, "mist",
						Transform3D(Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(Vector3(rng.randf_range(1.2, 2.1), rng.randf_range(0.9, 1.4), rng.randf_range(1.2, 2.1))),
							Vector3(wx, h + rng.randf_range(0.65, 1.50), wz)))
					mist_count += 1
			elif splat.g > 0.28 and rng.randf() < 0.68:
				# Mroczne puszcze i skraje lasów: bujne paprocie i cienista trawa.
				kind = "fern" if rng.randf() < 0.74 else "heather"
				sc = rng.randf_range(0.82, 1.42)
			elif splat.r > 0.30 and h > data.sea_level + 0.8 and h < 48.0:
				# Łąki i podejścia do osad: gęsta trawa przeplatana polnymi kwiatami i złotymi wrzosami.
				var r_meadow := rng.randf()
				if r_meadow < 0.44:
					kind = "grass"
					sc = rng.randf_range(0.85, 1.50)
				elif r_meadow < 0.68:
					kind = "wildflower"
					sc = rng.randf_range(0.85, 1.40)
				elif r_meadow < 0.78:
					kind = "heather"
					sc = rng.randf_range(0.75, 1.25)
			elif splat.b > 0.25 and slope < 24.0 and rng.randf() < 0.26:
				# Pomiędzy skałami i głazami: kępy wrzosu i traw wrastających w szczeliny.
				kind = "heather" if rng.randf() < 0.65 else "grass"
				sc = rng.randf_range(0.72, 1.18)

			if not kind.is_empty():
				var yaw := rng.randf() * TAU
				var xf := Transform3D(
					Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(sc, sc * rng.randf_range(0.88, 1.18), sc)),
					Vector3(wx, h + y_off, wz)
				)
				_append_bucket(buckets, kinds, half_x, half_z, kind, xf)
				match kind:
					"grass":
						grass_count += 1
					"wildflower":
						wildflower_count += 1
					"heather":
						heather_count += 1
					"fern":
						fern_count += 1
					"reed":
						reed_count += 1

			x += step_m
		if total_count() >= max_instances:
			break
		z += step_m

	var mesh_by_kind := {
		"grass": grass_mesh,
		"wildflower": wildflower_mesh,
		"heather": heather_mesh,
		"fern": fern_mesh,
		"reed": reed_mesh,
		"mist": mist_mesh,
	}
	var vis_by_kind := {
		"grass": 90.0,
		"wildflower": 82.0,
		"heather": 95.0,
		"fern": 100.0,
		"reed": 120.0,
		"mist": 260.0,
	}

	var keys := buckets.keys()
	keys.sort()
	for ck: Vector2i in keys:
		var d: Dictionary = buckets[ck]
		for kind: String in kinds:
			var xforms: Array = d[kind]
			if xforms.is_empty():
				continue
			# Losowa (stała) kolejność: niska jakość roślinności rysuje początek listy, więc przerzedza równo.
			var order := RandomNumberGenerator.new()
			order.seed = hash([ck, kind])
			for i in range(xforms.size() - 1, 0, -1):
				var j := order.randi_range(0, i)
				var swap: Variant = xforms[i]
				xforms[i] = xforms[j]
				xforms[j] = swap
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = mesh_by_kind[kind]
			mm.instance_count = xforms.size()
			for i in range(xforms.size()):
				mm.set_instance_transform(i, xforms[i])
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "Foliage_%s_%d_%d" % [kind, ck.x, ck.y]
			mmi.multimesh = mm
			mmi.visibility_range_end = float(vis_by_kind[kind])
			mmi.visibility_range_end_margin = 24.0 if kind == "mist" else 18.0
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mmi)
			chunk_nodes.append(mmi)

	built = true
	return total_count()


func _append_bucket(buckets: Dictionary, kinds: Array[String], half_x: float, half_z: float, kind: String, xf: Transform3D) -> void:
	var pos := xf.origin
	var ck := Vector2i(int(floor((pos.x + half_x) / CHUNK_SIZE)), int(floor((pos.z + half_z) / CHUNK_SIZE)))
	if not buckets.has(ck):
		var entry := {}
		for k: String in kinds:
			entry[k] = []
		buckets[ck] = entry
	(buckets[ck][kind] as Array).append(xf)


func _load_maps() -> void:
	var s_tex := load(SPLAT_PATH) as Texture2D
	if s_tex != null:
		_splat = s_tex.get_image()
		if _splat != null and _splat.is_compressed():
			_splat.decompress()
	var w_tex := load(WATER_PATH) as Texture2D
	if w_tex != null:
		_water = w_tex.get_image()
		if _water != null and _water.is_compressed():
			_water.decompress()
	_control_bytes = FileAccess.get_file_as_bytes(CONTROL_PATH)


func _collect_clear_zones() -> void:
	_pads.clear()
	for loc: Dictionary in _terrain.data.locations:
		var p := _terrain.data.location_world_position(loc)
		var ltype := String(loc.get("type", ""))
		var r := 22.0
		if ltype == "town":
			r = 34.0 if String(loc.get("size", "town")) == "city" else 24.0
		elif ltype == "castle":
			r = 26.0
		elif ltype == "cave":
			r = 10.0
		_pads.append([Vector2(p.x, p.z), r])


func _in_clear_zone(wx: float, wz: float) -> bool:
	var q := Vector2(wx, wz)
	for entry: Array in _pads:
		var c: Vector2 = entry[0]
		var r: float = entry[1]
		if q.distance_squared_to(c) < r * r:
			return true
	return false


func _splat_at(data: TerrainData, wx: float, wz: float) -> Color:
	if _splat == null:
		return Color(1, 0, 0, 0)
	var u := clampf(wx / data.world_size_x + 0.5, 0.0, 1.0)
	var v := clampf(wz / data.world_size_z + 0.5, 0.0, 1.0)
	return _splat.get_pixel(int(u * float(_splat.get_width() - 1)), int(v * float(_splat.get_height() - 1)))


func _water_halo(data: TerrainData, wx: float, wz: float) -> float:
	if _water == null:
		return 0.0
	var u := clampf(wx / data.world_size_x + 0.5, 0.0, 1.0)
	var v := clampf(wz / data.world_size_z + 0.5, 0.0, 1.0)
	var iw := _water.get_width() - 1
	var ih := _water.get_height() - 1
	var px := int(u * float(iw))
	var py := int(v * float(ih))
	var c := _water.get_pixel(px, py).r
	if c > 0.55:
		return 0.0  # sam środek rzeki — nie sadź trzcin pod wodą
	var halo := 0.0
	for off: Vector2i in [Vector2i(4, 0), Vector2i(-4, 0), Vector2i(0, 4), Vector2i(0, -4)]:
		halo = maxf(halo, _water.get_pixel(clampi(px + off.x, 0, iw), clampi(py + off.y, 0, ih)).r)
	return halo


func _control_base_id(data: TerrainData, wx: float, wz: float) -> int:
	if _control_bytes.size() != data.width * data.depth * 4:
		return 0
	var p := data.world_to_px(wx, wz)
	var ix := clampi(int(round(p.x)), 0, data.width - 1)
	var iz := clampi(int(round(p.y)), 0, data.depth - 1)
	var off := (iz * data.width + ix) * 4
	var b3 := int(_control_bytes[off + 3])
	return (b3 >> 3) & 0x1F


func _slope_deg(data: TerrainData, wx: float, wz: float) -> float:
	var e := 2.0
	var hl := data.height_at_world(wx - e, wz)
	var hr := data.height_at_world(wx + e, wz)
	var hu := data.height_at_world(wx, wz - e)
	var hd := data.height_at_world(wx, wz + e)
	var n := Vector3(hl - hr, 2.0 * e, hu - hd).normalized()
	return rad_to_deg(acos(clampf(n.y, -1.0, 1.0)))


func _make_wind_material(base_col: Color, tip_col: Color, wind_str: float, wet: float, vcol_mix: float = 0.0) -> Material:
	var template := load(GRASS_MATERIAL_PATH) as ShaderMaterial
	if template != null:
		var mat := template.duplicate() as ShaderMaterial
		mat.set_shader_parameter("base_color", base_col)
		mat.set_shader_parameter("tip_color", tip_col)
		mat.set_shader_parameter("wind_strength", wind_str)
		mat.set_shader_parameter("wetness", wet)
		mat.set_shader_parameter("vertex_color_mix", vcol_mix)
		return mat
	var fb := StandardMaterial3D.new()
	fb.albedo_color = tip_col
	fb.cull_mode = BaseMaterial3D.CULL_DISABLED
	return fb


func _add_blade(st: SurfaceTool, base_pos: Vector3, dir_xz: Vector2, width: float, height: float, lean: float, base_c: Color = Color.WHITE, tip_c: Color = Color.WHITE) -> void:
	var side := Vector3(-dir_xz.y, 0.0, dir_xz.x) * (width * 0.5)
	var fwd := Vector3(dir_xz.x, 0.0, dir_xz.y)
	var b0 := base_pos - side
	var b1 := base_pos + side
	var mid := base_pos + Vector3(0.0, height * 0.55, 0.0) + fwd * (lean * 0.4)
	var m0 := mid - side * 0.65
	var m1 := mid + side * 0.65
	var tip := base_pos + Vector3(0.0, height, 0.0) + fwd * lean
	var n := Vector3(0.0, 0.85, 0.15).normalized()
	var mid_c := base_c.lerp(tip_c, 0.6)

	st.set_normal(n)
	st.set_color(base_c)
	st.add_vertex(b0)
	st.set_color(base_c)
	st.add_vertex(b1)
	st.set_color(mid_c)
	st.add_vertex(m1)

	st.set_color(base_c)
	st.add_vertex(b0)
	st.set_color(mid_c)
	st.add_vertex(m1)
	st.set_color(mid_c)
	st.add_vertex(m0)

	st.set_color(mid_c)
	st.add_vertex(m0)
	st.set_color(mid_c)
	st.add_vertex(m1)
	st.set_color(tip_c)
	st.add_vertex(tip)


## Drobna trójwymiarowa główka kwiatu (skrzyżowane płatki na czubku łodygi).
func _add_blossom(st: SurfaceTool, top_pos: Vector3, radius: float, petal_col: Color) -> void:
	var center_col := petal_col.lightened(0.18)
	for k in range(2):
		var a := float(k) * (PI * 0.5) + 0.35
		var s := Vector3(cos(a), 0.0, sin(a)) * radius
		var t := Vector3(-sin(a), 0.0, cos(a)) * radius
		var p0 := top_pos - s - Vector3(0.0, radius * 0.25, 0.0)
		var p1 := top_pos + s - Vector3(0.0, radius * 0.25, 0.0)
		var p2 := top_pos + t + Vector3(0.0, radius * 0.55, 0.0)
		var p3 := top_pos - t + Vector3(0.0, radius * 0.55, 0.0)
		st.set_normal(Vector3.UP)
		st.set_color(petal_col)
		st.add_vertex(p0)
		st.set_color(petal_col)
		st.add_vertex(p1)
		st.set_color(center_col)
		st.add_vertex(p2)
		st.set_color(petal_col)
		st.add_vertex(p0)
		st.set_color(center_col)
		st.add_vertex(p2)
		st.set_color(center_col)
		st.add_vertex(p3)


func _make_grass_tuft_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4041
	for i in range(9):
		var ang := float(i) * (TAU / 9.0) + rng.randf_range(-0.28, 0.28)
		var r := rng.randf_range(0.04, 0.48)
		var pos := Vector3(cos(ang) * r, 0.0, sin(ang) * r)
		var d := Vector2(cos(ang), sin(ang))
		_add_blade(st, pos, d, rng.randf_range(0.10, 0.17), rng.randf_range(0.42, 0.78), rng.randf_range(0.14, 0.32))
	st.index()
	st.generate_normals()
	var mesh := st.commit()
	mesh.surface_set_material(0, _make_wind_material(Color(0.09, 0.14, 0.06), Color(0.25, 0.32, 0.12), 0.12, 0.45))
	return mesh


## Bogata kępa łąkowa z polnymi kwiatami (białe stokrotki, lawendowa koniczyna, złociste jaskry).
func _make_wildflower_tuft_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4812
	var g_base := Color(0.09, 0.14, 0.06)
	var g_tip := Color(0.24, 0.31, 0.12)
	var petals := [
		Color(0.84, 0.85, 0.82),  # biała stokrotka
		Color(0.72, 0.56, 0.74),  # lawendowa koniczyna
		Color(0.82, 0.68, 0.22),  # złoty jaskier
		Color(0.86, 0.84, 0.78),  # kremowy krwawnik
	]
	for i in range(7):
		var ang := float(i) * (TAU / 7.0) + rng.randf_range(-0.25, 0.25)
		var r := rng.randf_range(0.05, 0.46)
		var pos := Vector3(cos(ang) * r, 0.0, sin(ang) * r)
		var d := Vector2(cos(ang), sin(ang))
		_add_blade(st, pos, d, rng.randf_range(0.10, 0.15), rng.randf_range(0.36, 0.62), rng.randf_range(0.12, 0.26), g_base, g_tip)
	# 4 wyższe łodygi zakończone drobnymi kwiatami.
	for j in range(4):
		var ang := float(j) * (TAU / 4.0) + rng.randf_range(-0.4, 0.4)
		var r := rng.randf_range(0.08, 0.42)
		var pos := Vector3(cos(ang) * r, 0.0, sin(ang) * r)
		var d := Vector2(cos(ang), sin(ang))
		var h := rng.randf_range(0.55, 0.84)
		var lean := rng.randf_range(0.10, 0.22)
		_add_blade(st, pos, d, 0.055, h, lean, g_base, g_tip.lightened(0.08))
		var top := pos + Vector3(d.x * lean, h, d.y * lean)
		_add_blossom(st, top, rng.randf_range(0.07, 0.11), petals[j % petals.size()])
	st.index()
	st.generate_normals()
	var mesh := st.commit()
	mesh.surface_set_material(0, _make_wind_material(g_base, g_tip, 0.13, 0.35, 1.0))
	return mesh


## Kępy górskich i jesiennych wrzosów (złoto-rdzawe i przygaszone wrzosowe źdźbła).
func _make_heather_tuft_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4933
	for i in range(8):
		var ang := float(i) * (TAU / 8.0) + rng.randf_range(-0.25, 0.25)
		var r := rng.randf_range(0.04, 0.40)
		var pos := Vector3(cos(ang) * r, 0.0, sin(ang) * r)
		var d := Vector2(cos(ang), sin(ang))
		_add_blade(st, pos, d, rng.randf_range(0.12, 0.18), rng.randf_range(0.32, 0.56), rng.randf_range(0.18, 0.36))
	st.index()
	st.generate_normals()
	var mesh := st.commit()
	mesh.surface_set_material(0, _make_wind_material(Color(0.16, 0.12, 0.07), Color(0.46, 0.31, 0.15), 0.09, 0.38))
	return mesh


func _make_fern_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(7):
		var ang := float(i) * (TAU / 7.0)
		var d := Vector2(cos(ang), sin(ang))
		_add_blade(st, Vector3(0.0, 0.02, 0.0), d, 0.32, 0.56, 0.62)
	st.index()
	st.generate_normals()
	var mesh := st.commit()
	mesh.surface_set_material(0, _make_wind_material(Color(0.07, 0.12, 0.06), Color(0.18, 0.27, 0.11), 0.08, 0.62))
	return mesh


func _make_reed_clump_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5052
	for i in range(9):
		var ang := float(i) * (TAU / 9.0) + rng.randf_range(-0.2, 0.2)
		var r := rng.randf_range(0.04, 0.38)
		var pos := Vector3(cos(ang) * r, 0.0, sin(ang) * r)
		var d := Vector2(cos(ang), sin(ang))
		_add_blade(st, pos, d, 0.09, rng.randf_range(0.90, 1.48), rng.randf_range(0.16, 0.34))
	st.index()
	st.generate_normals()
	var mesh := st.commit()
	mesh.surface_set_material(0, _make_wind_material(Color(0.10, 0.13, 0.07), Color(0.32, 0.29, 0.15), 0.16, 0.72))
	return mesh


## Skrzyżowane, miękkie płachty niskiej mgły nad wodą i mokradłami (shaders/ground_mist.gdshader).
func _make_ground_mist_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var w := 11.0
	var h := 2.6
	for k in range(2):
		var a := float(k) * (PI * 0.5)
		var right := Vector3(cos(a), 0.0, sin(a)) * (w * 0.5)
		var n := Vector3(-sin(a), 0.2, cos(a)).normalized()
		var p0 := -right
		var p1 := right
		var p2 := right + Vector3(0.0, h, 0.0)
		var p3 := -right + Vector3(0.0, h, 0.0)
		st.set_normal(n)
		st.set_uv(Vector2(0.0, 1.0))
		st.add_vertex(p0)
		st.set_uv(Vector2(1.0, 1.0))
		st.add_vertex(p1)
		st.set_uv(Vector2(1.0, 0.0))
		st.add_vertex(p2)
		st.set_uv(Vector2(0.0, 1.0))
		st.add_vertex(p0)
		st.set_uv(Vector2(1.0, 0.0))
		st.add_vertex(p2)
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(p3)
	var mesh := st.commit()
	var sh := load(MIST_SHADER_PATH) as Shader
	if sh != null:
		var mat := ShaderMaterial.new()
		mat.shader = sh
		mat.set_shader_parameter("mist_color", Color(0.76, 0.81, 0.88))
		mat.set_shader_parameter("opacity", 0.21)
		mesh.surface_set_material(0, mat)
	return mesh
