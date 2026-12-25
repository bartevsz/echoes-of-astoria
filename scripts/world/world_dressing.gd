@tool
class_name WorldDressing
extends Node3D

## Zabudowa i roślinność wyspy „Terra Incognita” budowana deterministycznie (stałe ziarno) z danych terenu:
## lasy (kępy z kanału G splatmapy + szum, z polanami), głazy (kanał B), krzaki i kamienie na trawie
## oraz zabudowa nowych lokacji (M-xx miasta/miasteczka, Z-xx zamki, J-xx jaskinie).
## Drzewa i krzaki to MultiMeshInstance3D dzielone na kawałki ~256 m z visibility_range.
## Głazy i kamienie: modele RockA/B/C z assets/terrain3d/models przez Terrain3DInstancer (gdy jest Terrain3D),
## w przeciwnym razie proceduralne bryły w MultiMesh.
## TODO(blocker: B17): drzewa, krzaki, domy, zamki (i zapasowe głazy) to proceduralne low-poly ZASTĘPNIKI
## — do podmiany na docelowe assety (brak modeli w projekcie).
## Skrypt jest @tool: lokacje można „upiec” w edytorze (bake_locations, przycisk w WorldBake) do węzła
## LokacjeZapisane w start_region.tscn; w grze skrypt ponownie używa tego kontenera (baked_container),
## a roślinność, skały i rekwizyty zawsze powstają w czasie działania.

const SEED: int = 482113
const CHUNK_SIZE: float = 256.0
const BEACH_MIN_H: float = 0.6
const TREE_MAX_SLOPE_DEG: float = 32.0
const ROCK_MAX_SLOPE_DEG: float = 48.0
const POI_CLEAR_RADIUS: float = 16.0
## Zasięg widoczności etykiet kodów lokacji [m] (z daleka lokacje widać na mapie — klawisz M).
const LABEL_RANGE: float = 70.0
## Promienie placów lokacji [m] — zgodne z PAD_RADIUS_M w assets/blender/terrain_locations_pass.py.
const PAD_RADIUS := {"city": 34.0, "town": 24.0, "castle": 26.0, "cave": 10.0}
const SPLAT_PATH := "res://data/terrain/terra_incognita_splat.png"
const WATER_PATH := "res://data/terrain/terra_incognita_water.png"
const CONTROL_PATH := "res://data/terrain/terra_incognita_control.r32"
const SMOKE_SHADER_PATH := "res://shaders/chimney_smoke.gdshader"
const ROCK_SCENES := [
	"res://assets/terrain3d/models/RockA.tscn",
	"res://assets/terrain3d/models/RockB.tscn",
	"res://assets/terrain3d/models/RockC.tscn",
]
const CRYSTAL_SCENE := "res://assets/terrain3d/models/CrystalC.tscn"
const TORCH_SCENE := "res://assets/models/structures/standing_torch.glb"
const LANTERN_SCENE := "res://assets/models/structures/village_lantern.glb"
const LIGHT_FADE_BEGIN_M: float = 85.0
const LIGHT_FADE_LENGTH_M: float = 30.0
## Jaskinie przy Kryształowych Grotach i Jaskini Kryształów — dostają kryształy przy wylocie.
const CRYSTAL_CAVES := ["J-04", "J-11"]
## Zamek użytkownika (22.12): tylko lokacja Z-01; pozostałe zamki zostają przy zastępnikach B17.
const USER_CASTLE_CODE := "Z-01"
const USER_CASTLE_SCENE := "res://assets/models/structures/castle_user.glb"
const USER_CASTLE_LIFT_M: float = 0.10
## Połowa wysokości modeli RockA/B/C (środek modelu w początku układu).
const ROCK_HALF_HEIGHT: Array[float] = [3.7, 5.4, 7.3]

## Zasięgi widoczności [m] wg rodzaju instancji.
const VIS_RANGE := {
	"conifer": 750.0,
	"snow_conifer": 780.0,
	"deciduous": 750.0,
	"autumn_tree": 750.0,
	"dead_tree": 620.0,
	"boulder": 520.0,
	"bush": 190.0,
	"fallen_log": 175.0,
	"stone": 150.0,
}

# Paleta dark fantasy (spójna z teksturami terrain_v2 i referencjami): ciemne zielenie,
# górskie ośnieżone sosny, jesienne rdzawo-złote kępy, chłodny kamień i kora ciemnego dębu.
const COL_TRUNK := Color(0.16, 0.13, 0.09)
const COL_CONIFER := Color(0.08, 0.15, 0.11)
const COL_CONIFER_2 := Color(0.11, 0.18, 0.13)
const COL_SNOW_PINE := Color(0.16, 0.24, 0.28)
const COL_SNOW_CAP := Color(0.64, 0.71, 0.78)
const COL_DECIDUOUS := Color(0.18, 0.24, 0.12)
const COL_DECIDUOUS_2 := Color(0.22, 0.27, 0.14)
const COL_AUTUMN_1 := Color(0.42, 0.22, 0.08)
const COL_AUTUMN_2 := Color(0.52, 0.31, 0.10)
const COL_AUTUMN_3 := Color(0.35, 0.16, 0.07)
const COL_BUSH := Color(0.15, 0.20, 0.10)
const COL_ROCK := Color(0.20, 0.21, 0.22)
const COL_ROCK_DARK := Color(0.13, 0.14, 0.16)
const COL_PLASTER := Color(0.32, 0.29, 0.24)
const COL_TIMBER := Color(0.20, 0.15, 0.10)
const COL_ROOF := Color(0.24, 0.19, 0.12)
const COL_ROOF_2 := Color(0.16, 0.17, 0.20)
const COL_CASTLE := Color(0.24, 0.25, 0.27)
const COL_CASTLE_ROOF := Color(0.14, 0.15, 0.17)
const COL_CAVE_MOUTH := Color(0.025, 0.025, 0.03)

var data: TerrainData = null
var terrain3d: Node3D = null
var locations_root: Node3D = null
var vegetation_root: Node3D = null
var light_count: int = 0
var roadside_lantern_count: int = 0
var chimney_smoke_count: int = 0
## Liczba instancji wg rodzaju (conifer, snow_conifer, deciduous, autumn_tree, dead_tree, bush, fallen_log, boulder, stone).
var instance_counts: Dictionary = {}
var built: bool = false
## Zapisany w scenie kontener lokacji (LokacjeZapisane); ustawiany przez TerraIncognitaTerrain przed build().
var baked_container: Node3D = null
## True, gdy build() użył zapisanych lokacji zamiast generować je w czasie działania.
var used_baked_locations: bool = false
## Tryb pieczenia w edytorze: jaskinie używają modeli skał jak w grze z Terrain3D (w edytorze nie ma Terrain3D).
var bake_mode: bool = false

var _splat: Image = null
var _water: Image = null
var _control_bytes: PackedByteArray = PackedByteArray()
var _smoke_mesh: ArrayMesh = null
var _pads: Array = []  # [Vector2 xz, float promień]
var _material: StandardMaterial3D = null
## Współdzielone materiały PBR architektury, dachów, pni i skał (triplanarne, bez nadmiarowych draw calli).
var pbr_materials: Dictionary = {}
var _meshes: Dictionary = {}
var _chunks: Dictionary = {}  # Vector2i -> {rodzaj: Array[Transform3D]}
var _rock_xforms: Array = [[], [], [], []]  # ID zasobu siatki Terrain3D -> Array[Transform3D]
var _torch_packed: PackedScene = null
var _lantern_packed: PackedScene = null
var _flicker_lights: Array[Dictionary] = []
var _flicker_clock: float = 0.0


func _process(delta: float) -> void:
	if _flicker_lights.is_empty():
		return
	_flicker_clock += delta
	for entry: Dictionary in _flicker_lights:
		var light := entry["light"] as OmniLight3D
		if not is_instance_valid(light):
			continue
		var base_e := float(entry["energy"])
		var amp := float(entry["flicker"])
		var ph := float(entry["phase"])
		var wave := sin(_flicker_clock * 7.2 + ph) * 0.6 + sin(_flicker_clock * 13.4 + ph * 1.6) * 0.4
		light.light_energy = maxf(0.4, base_e + wave * amp)


func build(terrain_data: TerrainData, terrain3d_node: Node3D = null) -> void:
	if built or terrain_data == null:
		return
	data = terrain_data
	terrain3d = terrain3d_node
	_setup_materials()
	_load_maps()
	_collect_pads()
	_build_meshes()
	vegetation_root = Node3D.new()
	vegetation_root.name = "Vegetation"
	add_child(vegetation_root)
	var reuse_baked := baked_container != null and baked_container.get_child_count() > 0
	if reuse_baked:
		# Lokacje zapisane w scenie (edytowalne ręcznie): bez ponownego generowania.
		locations_root = baked_container
	else:
		locations_root = Node3D.new()
		locations_root.name = "Locations"
		add_child(locations_root)
	_scatter_vegetation()
	_flush_chunks()
	_flush_rocks_to_instancer()
	if reuse_baked:
		_adopt_baked_locations()
	else:
		_build_locations()
	_place_roadside_lanterns()
	built = true


## Materiały współdzielone: wierzchołkowy (_material) i PBR architektury.
func _setup_materials() -> void:
	_material = StandardMaterial3D.new()
	_material.vertex_color_use_as_albedo = true
	# Stałe COL_* są w sRGB — bez tej flagi Godot traktuje kolory wierzchołków jako liniowe i bryły
	# wychodzą blade („papierowe”, np. jasnozielone krzaki i korony drzew).
	_material.vertex_color_is_srgb = true
	_material.roughness = 0.92
	_material.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
	_material.rim_enabled = true
	_material.rim = 0.20
	_material.rim_tint = 0.72
	_material.cull_mode = BaseMaterial3D.CULL_BACK
	_build_pbr_materials()


## Łączna liczba instancji roślinności i skał.
func total_instances() -> int:
	var total := 0
	for k: String in instance_counts:
		total += int(instance_counts[k])
	return total


## Pozycje wszystkich instancji drzew (iglaste, górskie ośnieżone, liściaste, jesienne, martwe) w świecie.
func tree_positions() -> PackedVector3Array:
	var out := PackedVector3Array()
	for node: Node in vegetation_root.get_children():
		var kind := String(node.get_meta("kind", ""))
		if kind != "conifer" and kind != "snow_conifer" and kind != "deciduous" and kind != "autumn_tree" and kind != "dead_tree":
			continue
		var mm := (node as MultiMeshInstance3D).multimesh
		for i in range(mm.instance_count):
			out.append(mm.get_instance_transform(i).origin)
	return out


func location_markers() -> Array[Node]:
	var out: Array[Node] = []
	for n: Node in locations_root.get_children():
		if n.is_in_group("location"):
			out.append(n)
	return out


# --- dane wejściowe -----------------------------------------------------------

func _load_image(path: String) -> Image:
	var tex := load(path) as Texture2D
	if tex == null:
		return null
	var img := tex.get_image()
	if img != null and img.is_compressed():
		img.decompress()
	return img


func _load_maps() -> void:
	_splat = _load_image(SPLAT_PATH)
	_water = _load_image(WATER_PATH)
	_control_bytes = FileAccess.get_file_as_bytes(CONTROL_PATH)


func _water_near(wx: float, wz: float, radius_m: float = 9.0) -> bool:
	if _water == null:
		return false
	if _is_water(wx, wz):
		return false
	for off: Vector2 in [
		Vector2(radius_m, 0.0),
		Vector2(-radius_m, 0.0),
		Vector2(0.0, radius_m),
		Vector2(0.0, -radius_m),
	]:
		if _is_water(wx + off.x, wz + off.y):
			return true
	return false


func _collect_pads() -> void:
	for loc: Dictionary in data.locations:
		var p := data.location_world_position(loc)
		var r: float = PAD_RADIUS.get(String(loc.get("size", "town")), 20.0)
		_pads.append([Vector2(p.x, p.z), r * 1.25])
	for poi: Dictionary in data.poi_list:
		var p := data.poi_world_position(poi)
		_pads.append([Vector2(p.x, p.z), POI_CLEAR_RADIUS])


func _image_at(img: Image, wx: float, wz: float) -> Color:
	var u := clampf(wx / data.world_size_x + 0.5, 0.0, 1.0)
	var v := clampf(wz / data.world_size_z + 0.5, 0.0, 1.0)
	return img.get_pixel(int(u * float(img.get_width() - 1)), int(v * float(img.get_height() - 1)))


func _splat_at(wx: float, wz: float) -> Color:
	if _splat == null:
		return Color(1, 0, 0, 0)
	return _image_at(_splat, wx, wz)


func _is_water(wx: float, wz: float) -> bool:
	if _water == null:
		return false
	return _image_at(_water, wx, wz).r > 0.3


func _slope_deg(wx: float, wz: float) -> float:
	var e := 2.0
	var dx := data.height_at_world(wx + e, wz) - data.height_at_world(wx - e, wz)
	var dz := data.height_at_world(wx, wz + e) - data.height_at_world(wx, wz - e)
	return rad_to_deg(atan(Vector2(dx, dz).length() / (2.0 * e)))


func _in_pad(wx: float, wz: float) -> bool:
	var q := Vector2(wx, wz)
	for pad: Array in _pads:
		var r: float = pad[1]
		if q.distance_squared_to(pad[0]) < r * r:
			return true
	return false


## Wspólne wykluczenia: woda, plaża poniżej ~0,6 m, strome zbocza, place lokacji i POI.
func _can_place(wx: float, wz: float, h: float, max_slope: float) -> bool:
	if h < BEACH_MIN_H or _is_water(wx, wz):
		return false
	if _slope_deg(wx, wz) > max_slope:
		return false
	return not _in_pad(wx, wz)


# --- roślinność i skały ------------------------------------------------------

func _noise(seed_offset: int, freq: float) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = SEED + seed_offset
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = freq
	n.fractal_octaves = 3
	return n


func _scatter_vegetation() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var n_forest := _noise(1, 1.0 / 140.0)
	var n_clear := _noise(2, 1.0 / 70.0)
	var n_patch := _noise(3, 1.0 / 45.0)
	var n_mix := _noise(4, 1.0 / 60.0)
	var half_x := data.world_size_x * 0.5
	var half_z := data.world_size_z * 0.5

	# Drzewa: kępy z kanału G + szum niskiej częstotliwości, polany z drugiego szumu.
	var step := 7.0
	var z := -half_z
	while z < half_z:
		var x := -half_x
		while x < half_x:
			var wx := x + rng.randf_range(-3.0, 3.0)
			var wz := z + rng.randf_range(-3.0, 3.0)
			var r_val := rng.randf()
			var r_kind := rng.randf()
			var r_sc := rng.randf()
			var r_yaw := rng.randf() * TAU
			x += step
			var h := data.height_at_world(wx, wz)
			if h < BEACH_MIN_H:
				continue
			var s := _splat_at(wx, wz)
			var f := s.g + n_forest.get_noise_2d(wx, wz) * 0.3
			var prob := smoothstep(0.38, 0.72, f)
			# Iglaste kępy i ośnieżone sosny na zboczach gór także poza kanałem lasu (w tym na skalistych graniach).
			if h > 22.0 and h < 95.0 and s.b < 0.85:
				prob = maxf(prob, smoothstep(0.10, 0.45, n_forest.get_noise_2d(wx * 1.7, wz * 1.7)) * 0.65)
			# Skraj lasu: pojedyncze drzewa przy granicy kępy.
			if prob <= 0.0 and f > 0.28 and s.r > 0.4:
				prob = 0.06
			if n_clear.get_noise_2d(wx, wz) < -0.42:
				prob *= 0.05  # polana
			var max_tree_slope := 38.0 if h >= 26.0 else TREE_MAX_SLOPE_DEG
			if r_val >= prob or not _can_place(wx, wz, h, max_tree_slope):
				continue
			var mix_v := n_mix.get_noise_2d(wx, wz)
			var near_water := _water_near(wx, wz, 14.0)
			var kind := "deciduous"
			if h >= 32.0 or (h >= 24.0 and r_kind < smoothstep(24.0, 32.0, h)):
				kind = "snow_conifer"
			elif near_water and h < 9.5 and r_kind < 0.28:
				kind = "dead_tree"
			elif r_kind < _conifer_share(wx, wz, h, n_mix):
				kind = "conifer"
			elif mix_v > 0.18 or (near_water and mix_v > -0.05):
				kind = "autumn_tree"
			else:
				kind = "deciduous"
			var sc := lerpf(0.82, 1.42, r_sc)
			_add_instance(kind, Vector3(wx, h - 0.3, wz), r_yaw, Vector3(sc, sc * lerpf(0.9, 1.16, r_kind), sc), 0.0)
			# Powalone omszałe pnie w głębi lasu i nad wodami (jak na mokradłach i w puszczy).
			if s.g > 0.38 and rng.randf() < 0.055 and _slope_deg(wx, wz) < 18.0:
				var lx := wx + cos(r_yaw + 1.2) * 3.1
				var lz := wz + sin(r_yaw + 1.2) * 3.1
				var lh := data.height_at_world(lx, lz)
				if _can_place(lx, lz, lh, 18.0):
					var lsc := rng.randf_range(0.75, 1.25)
					_add_instance("fallen_log", Vector3(lx, lh - 0.05, lz), rng.randf() * TAU, Vector3(lsc, lsc, lsc), rng.randf_range(-0.08, 0.08))
		z += step

	# Omszałe nadbrzeżne głazy i martwe drzewa wzdłuż rzek i jezior (klimat skalistych brzegów i mglistych mokradeł).
	z = -half_z + 12.0
	step = 11.0
	while z < half_z - 12.0:
		var x := -half_x + 12.0
		while x < half_x - 12.0:
			var wx := x + rng.randf_range(-4.0, 4.0)
			var wz := z + rng.randf_range(-4.0, 4.0)
			x += step
			if not _water_near(wx, wz, 13.5):
				continue
			var h := data.height_at_world(wx, wz)
			if h < 0.25 or h > 11.0 or not _can_place(wx, wz, h, 36.0):
				continue
			var rv := rng.randf()
			if rv < 0.24:
				var sc := rng.randf_range(0.9, 2.3)
				_add_instance("boulder", Vector3(wx, h - sc * 0.26, wz), rng.randf() * TAU, Vector3(sc, sc * rng.randf_range(0.55, 0.85), sc * rng.randf_range(0.85, 1.2)), rng.randf_range(-0.18, 0.18))
			elif rv < 0.34 and h < 8.5:
				var dsc := rng.randf_range(0.85, 1.25)
				_add_instance("dead_tree", Vector3(wx, h - 0.25, wz), rng.randf() * TAU, Vector3(dsc, dsc, dsc), rng.randf_range(-0.08, 0.08))
		z += step

	# Głazy: pola skalne (skupiska z szumu), piarg pod urwiskami, mniej na graniach.
	# Rozkład wielkości potęgowy: kilka dużych, wiele małych.
	var n_field := _noise(5, 1.0 / 90.0)
	z = -half_z
	step = 6.0
	while z < half_z:
		var x := -half_x
		while x < half_x:
			var wx := x + rng.randf_range(-2.8, 2.8)
			var wz := z + rng.randf_range(-2.8, 2.8)
			var r_val := rng.randf()
			var r_sc := rng.randf()
			var r_yaw := rng.randf() * TAU
			var r_tilt := rng.randf_range(-0.25, 0.25)
			var r_model := rng.randi_range(0, 2)
			x += step
			var s := _splat_at(wx, wz)
			if s.b < 0.15:
				continue
			var h := data.height_at_world(wx, wz)
			var slope := _slope_deg(wx, wz)
			# Pole skalne: wyraźne skupiska z szumu (poza nimi prawie nic).
			var field := smoothstep(0.15, 0.45, n_field.get_noise_2d(wx, wz))
			# Piarg: łagodniejszy grunt tuż pod stromym urwiskiem (kilka metrów wyżej w promieniu 8 m).
			var up_h := maxf(maxf(data.height_at_world(wx + 8.0, wz), data.height_at_world(wx - 8.0, wz)),
				maxf(data.height_at_world(wx, wz + 8.0), data.height_at_world(wx, wz - 8.0)))
			var scree := smoothstep(4.0, 10.0, up_h - h) * (1.0 - smoothstep(30.0, 42.0, slope))
			# Grań: punkt wyżej niż całe otoczenie — tam mało głazów.
			var ridge := 1.0 - smoothstep(-1.0, 2.0, up_h - h)
			var prob := (field * 0.22 + scree * 0.35) * smoothstep(0.15, 0.6, s.b) * (1.0 - ridge * 0.8)
			if r_val >= prob or not _can_place(wx, wz, h, ROCK_MAX_SLOPE_DEG):
				continue
			var size_t := pow(r_sc, 3.0)  # większość małych, nieliczne duże
			if terrain3d != null:
				# Modele RockA/B/C mają ~7–15 m — skala dobrana do docelowej wielkości głazu.
				var sc := lerpf(0.08, 0.95 if h > 40.0 else 0.55, size_t)
				_add_rock(r_model, Vector3(wx, h, wz), r_yaw, sc, r_tilt, 0.3)
			else:
				var sc := lerpf(0.6, 5.0 if h > 40.0 else 3.0, size_t)
				_add_instance("boulder", Vector3(wx, h - sc * 0.25, wz), r_yaw,
					Vector3(sc, sc * lerpf(0.55, 0.9, r_val), sc * lerpf(0.8, 1.2, r_sc)), r_tilt)
		z += step

	# Krzaki, przydrożne kamienie i omszałe głazy na otwartych łąkach i polach (z poszanowaniem PAD_RADIUS).
	z = -half_z
	step = 7.5
	while z < half_z:
		var x := -half_x
		while x < half_x:
			var wx := x + rng.randf_range(-3.4, 3.4)
			var wz := z + rng.randf_range(-3.4, 3.4)
			var r_val := rng.randf()
			var r_kind := rng.randf()
			var r_sc := rng.randf()
			var r_yaw := rng.randf() * TAU
			var r_model := rng.randi_range(0, 2)
			x += step
			var s := _splat_at(wx, wz)
			if s.r < 0.25 and s.a < 0.2:
				continue
			var h := data.height_at_world(wx, wz)
			var patch := n_patch.get_noise_2d(wx + 500.0, wz - 300.0)
			var edge := s.g > 0.12 and s.g < 0.55
			var p_bush := (0.36 if patch > 0.10 else 0.06) + (0.28 if edge else 0.0)
			var p_stone := (0.24 if patch < -0.22 else 0.05) + (0.10 if s.a > 0.2 else 0.0)
			var p_field_boulder := 0.045 if (patch < -0.35 and s.r > 0.4) else 0.0
			var p_total := p_bush + p_stone + p_field_boulder
			if r_val >= p_total or not _can_place(wx, wz, h, TREE_MAX_SLOPE_DEG):
				continue
			var pick := r_kind * p_total
			if pick < p_bush:
				var sc := lerpf(0.75, 1.65, r_sc)
				_add_instance("bush", Vector3(wx, h - 0.15, wz), r_yaw, Vector3(sc, sc * 0.82, sc), 0.0)
			elif pick < p_bush + p_stone:
				if terrain3d != null:
					_add_rock(3, Vector3(wx, h, wz), r_yaw, lerpf(0.08, 0.17, r_sc), 0.2, 0.3)
				else:
					var sc := lerpf(0.35, 0.85, r_sc)
					_add_instance("stone", Vector3(wx, h - sc * 0.2, wz), r_yaw, Vector3(sc, sc * 0.6, sc), 0.2)
			else:
				# Pojedyncze omszałe głazy polne przełamujące puste połacie łąk.
				if terrain3d != null:
					_add_rock(r_model, Vector3(wx, h, wz), r_yaw, lerpf(0.16, 0.34, r_sc), rng.randf_range(-0.18, 0.18), 0.35)
				else:
					var sc := lerpf(1.0, 2.2, r_sc)
					_add_instance("boulder", Vector3(wx, h - sc * 0.25, wz), r_yaw, Vector3(sc, sc * 0.65, sc), 0.15)
		z += step


## Udział iglastych: góry i wyżej — iglaste; niziny i środek — liściaste; południowy wschód — mieszane.
func _conifer_share(wx: float, wz: float, h: float, n_mix: FastNoiseLite) -> float:
	var share := smoothstep(20.0, 48.0, h)
	var u := wx / data.world_size_x + 0.5
	var v := wz / data.world_size_z + 0.5
	if u > 0.58 and v > 0.55:
		share = maxf(share, 0.45 + n_mix.get_noise_2d(wx, wz) * 0.35)
	return clampf(share, 0.0, 1.0)


func _add_instance(kind: String, pos: Vector3, yaw: float, scl: Vector3, tilt: float) -> void:
	var key := Vector2i(
		int(floor((pos.x + data.world_size_x * 0.5) / CHUNK_SIZE)),
		int(floor((pos.z + data.world_size_z * 0.5) / CHUNK_SIZE)))
	if not _chunks.has(key):
		_chunks[key] = {}
	var chunk: Dictionary = _chunks[key]
	if not chunk.has(kind):
		chunk[kind] = []
	var xf_basis := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, tilt) * Basis.from_scale(scl)
	(chunk[kind] as Array).append(Transform3D(xf_basis, pos))
	instance_counts[kind] = int(instance_counts.get(kind, 0)) + 1


## Głaz z modelu RockA/B/C (ID 0–2) lub mały kamień (ID 3 = RockB w małej skali), częściowo zagłębiony.
func _add_rock(mesh_id: int, ground: Vector3, yaw: float, sc: float, tilt: float, bury: float) -> void:
	var model := mesh_id if mesh_id < 3 else 1
	var half_h: float = ROCK_HALF_HEIGHT[model] * sc
	var xf_basis := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, tilt) * Basis.from_scale(Vector3(sc, sc * 0.8, sc))
	var pos := ground + Vector3(0.0, half_h * 0.8 * (1.0 - 2.0 * bury), 0.0)
	(_rock_xforms[mesh_id] as Array).append(Transform3D(xf_basis, pos))
	var kind := "stone" if mesh_id == 3 else "boulder"
	instance_counts[kind] = int(instance_counts.get(kind, 0)) + 1


func _flush_chunks() -> void:
	var keys := _chunks.keys()
	keys.sort()
	for key: Vector2i in keys:
		var chunk: Dictionary = _chunks[key]
		for kind: String in chunk:
			var xforms: Array = chunk[kind]
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = _meshes[kind]
			mm.instance_count = xforms.size()
			for i in range(xforms.size()):
				mm.set_instance_transform(i, xforms[i])
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "%s_%d_%d" % [kind, key.x, key.y]
			mmi.multimesh = mm
			mmi.set_meta("kind", kind)
			mmi.visibility_range_end = VIS_RANGE.get(kind, 400.0)
			mmi.visibility_range_end_margin = 30.0
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			if kind == "bush" or kind == "stone" or kind == "fallen_log":
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			vegetation_root.add_child(mmi)
	_chunks.clear()


## Głazy i kamienie trafiają do Terrain3DInstancer (zasoby siatek: RockA, RockB, RockC, mały RockB).
func _flush_rocks_to_instancer() -> void:
	if terrain3d == null:
		return
	var assets: Resource = terrain3d.get("assets")
	var instancer: Object = terrain3d.get("instancer")
	for id in range(4):
		var scene_path: String = ROCK_SCENES[id if id < 3 else 1]
		var ma: Resource = ClassDB.instantiate("Terrain3DMeshAsset")
		ma.set("name", "%s%s" % [scene_path.get_file().get_basename(), " (kamień)" if id == 3 else ""])
		ma.set("scene_file", load(scene_path))
		ma.set("lod0_range", VIS_RANGE["stone"] if id == 3 else VIS_RANGE["boulder"])
		ma.set("cast_shadows", 0 if id == 3 else 1)
		assets.call("set_mesh_asset", id, ma)
	for id in range(4):
		var xforms: Array[Transform3D] = []
		xforms.assign(_rock_xforms[id])
		if not xforms.is_empty():
			instancer.call("add_transforms", id, xforms, PackedColorArray(), true)


# --- materiały PBR i siatki zastępcze (TODO(blocker: B17)) --------------------

func _make_pbr_material(tex_name: String, uv_scale: float, tint: Color = Color.WHITE, normal_scale: float = 1.0, roughness_mul: float = 1.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	mat.uv1_scale = Vector3(uv_scale, uv_scale, uv_scale)
	mat.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
	mat.rim_enabled = true
	mat.rim = 0.20
	mat.rim_tint = 0.72
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	var base := "res://assets/textures/terrain_v2/" + tex_name
	var alb := load(base + "_alb_ht.png") as Texture2D
	var nrm := load(base + "_nrm_rgh.png") as Texture2D
	if alb != null:
		mat.albedo_texture = alb
	if nrm != null:
		mat.normal_enabled = true
		mat.normal_texture = nrm
		mat.normal_scale = normal_scale
		mat.roughness_texture = nrm
		mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_ALPHA
	mat.roughness = roughness_mul
	return mat


func _build_pbr_materials() -> void:
	pbr_materials = {
		"castle_stone": _make_pbr_material("castle_stone", 0.28, Color(0.76, 0.76, 0.78), 0.85, 0.90),
		"mossy_stone": _make_pbr_material("moss_lichen", 0.30, Color(0.70, 0.74, 0.68), 0.85, 0.92),
		"plaster_stone": _make_pbr_material("castle_stone", 0.34, Color(0.84, 0.78, 0.68), 0.60, 0.94),
		"hamlet_timber": _make_pbr_material("hamlet_timber", 0.32, Color(0.74, 0.68, 0.62), 0.82, 0.92),
		"dark_timber_beam": _make_pbr_material("hamlet_timber", 0.42, Color(0.46, 0.39, 0.32), 0.80, 0.90),
		"dark_thatch": _make_pbr_material("dark_thatch", 0.36, Color(0.76, 0.70, 0.60), 0.90, 0.96),
		"roof_slate": _make_pbr_material("roof_slate", 0.34, Color(0.72, 0.74, 0.78), 0.82, 0.86),
		"dark_oak_bark": _make_pbr_material("dark_oak_bark", 0.45, Color(0.72, 0.66, 0.60), 0.92, 0.94),
		"volcanic_obsidian": _make_pbr_material("volcanic_obsidian", 0.22, Color(0.68, 0.70, 0.74), 0.85, 0.66),
		"cobblestone": _make_pbr_material("cobblestone", 0.30, Color(0.80, 0.78, 0.74), 0.85, 0.94),
	}
	# Kute ciemne żelazo (brony zamkowe, iglice, okucia drzwi).
	var iron := _make_pbr_material("volcanic_obsidian", 0.48, Color(0.32, 0.34, 0.38), 0.55, 0.52)
	iron.metallic = 0.72
	pbr_materials["forged_iron"] = iron
	# Ciepłe, lekko świecące szyby okienne w tawernach, domach i donżonach (klimat pocztówek).
	var win := StandardMaterial3D.new()
	win.albedo_color = Color(0.58, 0.38, 0.16)
	win.roughness = 0.28
	win.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
	win.cull_mode = BaseMaterial3D.CULL_BACK
	win.emission_enabled = true
	win.emission = Color(1.0, 0.68, 0.28)
	win.emission_energy_multiplier = 1.85
	pbr_materials["warm_window"] = win


func _begin_mat(mat: Material) -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_material(mat)
	return st


func _build_meshes() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 7
	var bark_mat: Material = pbr_materials.get("dark_oak_bark", _material)
	var rock_mat: Material = pbr_materials.get("mossy_stone", pbr_materials.get("castle_stone", _material))
	var obs_mat: Material = pbr_materials.get("volcanic_obsidian", _material)

	# Drzewo iglaste (północny świerk / sosna): rozłożyste korzenie, zwężany pień z kory
	# i 5 falujących, lekko opadających pięter gałęzi (The Whispering Woods).
	var mesh_conifer := ArrayMesh.new()
	var st_trunk := _begin_mat(bark_mat)
	_frustum(st_trunk, Transform3D.IDENTITY, -0.25, 0.75, 0.56, 0.34, 10, Color.WHITE, false)
	_frustum(st_trunk, Transform3D.IDENTITY, 0.70, 4.2, 0.34, 0.16, 10, Color.WHITE, false)
	st_trunk.commit(mesh_conifer)
	var st := _begin()
	var conifer_tiers := [
		[1.55, 4.55, 2.85, 0.55, 0.0, COL_CONIFER.darkened(0.14)],
		[3.20, 6.25, 2.45, 0.46, 0.35, COL_CONIFER],
		[5.00, 7.95, 2.00, 0.38, 0.72, COL_CONIFER_2.darkened(0.06)],
		[6.85, 9.60, 1.48, 0.26, 1.10, COL_CONIFER_2],
		[8.55, 11.40, 0.95, 0.0, 1.45, COL_CONIFER_2.lightened(0.08)],
	]
	for t_arr: Array in conifer_tiers:
		_bough_tier(
			st,
			Transform3D(Basis(Vector3.UP, float(t_arr[4])), Vector3.ZERO),
			float(t_arr[0]),
			float(t_arr[1]),
			float(t_arr[2]),
			float(t_arr[3]),
			12,
			t_arr[5] as Color,
			rng
		)
	st.commit(mesh_conifer)
	_meshes["conifer"] = mesh_conifer

	# Drzewo liściaste (stary dąb / jesion): korzenie, skręcony pień z 3 konarami
	# i 6 warstwowych, płynnie cieniowanych kęp liści.
	var mesh_deciduous := ArrayMesh.new()
	st_trunk = _begin_mat(bark_mat)
	_frustum(st_trunk, Transform3D.IDENTITY, -0.25, 0.90, 0.68, 0.42, 10, Color.WHITE, false)
	_frustum(st_trunk, Transform3D.IDENTITY, 0.85, 3.85, 0.42, 0.26, 10, Color.WHITE, false)
	# 3 rozchodzące się konary wspierające koronę.
	var limbs := [
		[Vector3(0.0, 2.8, 0.0), Vector3(0.45, 0.4, 0.25), 2.3, 0.22, 0.11],
		[Vector3(0.0, 3.0, 0.0), Vector3(-0.35, 2.4, 0.38), 2.1, 0.20, 0.10],
		[Vector3(0.0, 3.1, 0.0), Vector3(0.28, 4.4, -0.42), 2.0, 0.19, 0.10],
	]
	for lb: Array in limbs:
		var lrot: Vector3 = lb[1]
		var lxf := Transform3D(Basis.from_euler(lrot), lb[0] as Vector3)
		_frustum(st_trunk, lxf, 0.0, float(lb[2]), float(lb[3]), float(lb[4]), 7, Color.WHITE, false)
	st_trunk.commit(mesh_deciduous)
	st = _begin()
	var canopy_lobes := [
		[Vector3(0.0, 5.5, 0.0), Vector3(1.05, 0.82, 1.05), 2.65, COL_DECIDUOUS],
		[Vector3(1.65, 5.1, 0.85), Vector3(1.0, 0.78, 0.95), 1.95, COL_DECIDUOUS_2],
		[Vector3(-1.55, 5.2, 0.75), Vector3(0.95, 0.80, 1.0), 1.85, COL_DECIDUOUS.darkened(0.08)],
		[Vector3(0.35, 5.0, -1.65), Vector3(1.0, 0.76, 0.95), 1.90, COL_DECIDUOUS.darkened(0.05)],
		[Vector3(0.75, 6.75, 0.35), Vector3(0.95, 0.78, 0.92), 1.65, COL_DECIDUOUS_2.lightened(0.06)],
		[Vector3(-0.85, 6.55, -0.55), Vector3(0.92, 0.76, 0.95), 1.55, COL_DECIDUOUS_2],
	]
	for cb: Array in canopy_lobes:
		var cxf := Transform3D(Basis.from_scale(cb[1] as Vector3), cb[0] as Vector3)
		_blob(st, cxf, float(cb[2]), 4, 8, cb[3] as Color, rng, 0.17)
	st.commit(mesh_deciduous)
	_meshes["deciduous"] = mesh_deciduous

	# Wielokępowy dziki krzew leśny (4 przenikające się miękkie kępy).
	st = _begin()
	_blob(st, Transform3D(Basis.from_scale(Vector3(1.05, 0.72, 1.0)), Vector3(0.0, 0.48, 0.0)), 0.95, 4, 8, COL_BUSH, rng, 0.20)
	_blob(st, Transform3D(Basis.from_scale(Vector3(0.95, 0.66, 0.92)), Vector3(0.62, 0.36, 0.32)), 0.68, 3, 7, COL_BUSH.lightened(0.07), rng, 0.22)
	_blob(st, Transform3D(Basis.from_scale(Vector3(0.92, 0.64, 0.98)), Vector3(-0.56, 0.34, 0.28)), 0.65, 3, 7, COL_BUSH.darkened(0.08), rng, 0.22)
	_blob(st, Transform3D(Basis.from_scale(Vector3(0.88, 0.74, 0.88)), Vector3(-0.08, 0.42, -0.54)), 0.62, 3, 7, COL_BUSH.darkened(0.04), rng, 0.20)
	_meshes["bush"] = st.commit()

	# Złożony głaz porośnięty mchem (główna bryła + boczny blok skalny).
	st = _begin_mat(rock_mat)
	_blob(st, Transform3D(Basis.from_scale(Vector3(1.08, 0.78, 0.96)), Vector3(0.0, 0.32, 0.0)), 0.98, 4, 8, Color.WHITE, rng, 0.24)
	_blob(st, Transform3D(Basis.from_scale(Vector3(0.75, 0.62, 0.82)), Vector3(0.64, 0.18, 0.28)), 0.62, 3, 7, Color.WHITE, rng, 0.22)
	_meshes["boulder"] = st.commit()

	st = _begin_mat(obs_mat)
	_blob(st, Transform3D(Basis.from_scale(Vector3(1.12, 0.65, 0.92)), Vector3(0.0, 0.20, 0.0)), 0.92, 3, 7, Color.WHITE, rng, 0.24)
	_blob(st, Transform3D(Basis.from_scale(Vector3(0.70, 0.55, 0.72)), Vector3(-0.48, 0.12, 0.24)), 0.52, 3, 6, Color.WHITE, rng, 0.22)
	_meshes["stone"] = st.commit()

	# Górska ośnieżona sosna (alpejskie granie): ciemny pień + 5 pięter igliwia przyprószonych śniegiem.
	var mesh_snow := ArrayMesh.new()
	st_trunk = _begin_mat(bark_mat)
	_frustum(st_trunk, Transform3D.IDENTITY, -0.25, 0.80, 0.54, 0.32, 10, Color.WHITE, false)
	_frustum(st_trunk, Transform3D.IDENTITY, 0.75, 4.4, 0.32, 0.15, 10, Color.WHITE, false)
	st_trunk.commit(mesh_snow)
	st = _begin()
	var snow_tiers := [
		[1.65, 4.65, 2.75, 0.52, 0.15, COL_SNOW_PINE.lerp(COL_SNOW_CAP, 0.42)],
		[3.30, 6.35, 2.38, 0.44, 0.52, COL_SNOW_PINE.lerp(COL_SNOW_CAP, 0.54)],
		[5.10, 8.05, 1.92, 0.36, 0.90, COL_SNOW_PINE.lerp(COL_SNOW_CAP, 0.65)],
		[6.95, 9.70, 1.42, 0.24, 1.28, COL_SNOW_PINE.lerp(COL_SNOW_CAP, 0.76)],
		[8.65, 11.55, 0.90, 0.0, 1.65, COL_SNOW_CAP],
	]
	for t_arr: Array in snow_tiers:
		_bough_tier(
			st,
			Transform3D(Basis(Vector3.UP, float(t_arr[4])), Vector3.ZERO),
			float(t_arr[0]),
			float(t_arr[1]),
			float(t_arr[2]),
			float(t_arr[3]),
			12,
			t_arr[5] as Color,
			rng
		)
	st.commit(mesh_snow)
	_meshes["snow_conifer"] = mesh_snow

	# Jesienne drzewo (rdzawo-złociste kępy nad jeziorami i na skrajach lasów).
	var mesh_autumn := ArrayMesh.new()
	st_trunk = _begin_mat(bark_mat)
	_frustum(st_trunk, Transform3D.IDENTITY, -0.25, 0.88, 0.64, 0.38, 10, Color.WHITE, false)
	_frustum(st_trunk, Transform3D.IDENTITY, 0.82, 3.80, 0.38, 0.24, 10, Color.WHITE, false)
	for lb: Array in limbs:
		var lrot: Vector3 = lb[1]
		var lxf := Transform3D(Basis.from_euler(lrot), lb[0] as Vector3)
		_frustum(st_trunk, lxf, 0.0, float(lb[2]), float(lb[3]), float(lb[4]), 7, Color.WHITE, false)
	st_trunk.commit(mesh_autumn)
	st = _begin()
	var autumn_lobes := [
		[Vector3(0.0, 5.5, 0.0), Vector3(1.02, 0.84, 1.02), 2.55, COL_AUTUMN_1],
		[Vector3(1.55, 5.0, 0.82), Vector3(0.98, 0.78, 0.94), 1.90, COL_AUTUMN_2],
		[Vector3(-1.48, 5.2, 0.70), Vector3(0.94, 0.80, 0.98), 1.82, COL_AUTUMN_3],
		[Vector3(0.30, 4.9, -1.55), Vector3(0.98, 0.75, 0.94), 1.85, COL_AUTUMN_1],
		[Vector3(0.70, 6.65, 0.30), Vector3(0.94, 0.78, 0.90), 1.62, COL_AUTUMN_2.lightened(0.08)],
		[Vector3(-0.80, 6.45, -0.50), Vector3(0.90, 0.76, 0.94), 1.50, COL_AUTUMN_2],
	]
	for ab: Array in autumn_lobes:
		var axf := Transform3D(Basis.from_scale(ab[1] as Vector3), ab[0] as Vector3)
		_blob(st, axf, float(ab[2]), 4, 8, ab[3] as Color, rng, 0.18)
	st.commit(mesh_autumn)
	_meshes["autumn_tree"] = mesh_autumn

	# Sękate, bezlistne martwe drzewo mokradłowe / nadbrzeżne (sylwetka nad mglistą wodą).
	var mesh_dead := ArrayMesh.new()
	st_trunk = _begin_mat(bark_mat)
	_frustum(st_trunk, Transform3D.IDENTITY, -0.25, 1.0, 0.62, 0.36, 9, Color.WHITE, false)
	_frustum(st_trunk, Transform3D(Basis(Vector3.FORWARD, 0.10), Vector3(0.0, 0.95, 0.0)), 0.0, 2.8, 0.36, 0.20, 8, Color.WHITE, false)
	var dead_branches := [
		[Vector3(-0.22, 3.2, 0.0), Vector3(0.55, 0.3, 0.42), 2.9, 0.18, 0.04],
		[Vector3(-0.24, 3.3, 0.0), Vector3(-0.48, 2.1, 0.50), 2.7, 0.17, 0.04],
		[Vector3(-0.20, 3.4, 0.0), Vector3(0.32, 4.0, -0.58), 2.5, 0.16, 0.03],
		[Vector3(-0.25, 2.5, 0.0), Vector3(-0.62, 5.2, -0.35), 2.2, 0.14, 0.03],
		[Vector3(-0.18, 3.6, 0.0), Vector3(0.18, 1.2, 0.15), 2.1, 0.12, 0.02],
	]
	for db: Array in dead_branches:
		var dxf := Transform3D(Basis.from_euler(db[1] as Vector3), db[0] as Vector3)
		_frustum(st_trunk, dxf, 0.0, float(db[2]), float(db[3]), float(db[4]), 6, Color.WHITE, false)
	st_trunk.commit(mesh_dead)
	_meshes["dead_tree"] = mesh_dead

	# Powalony, omszały pień leśny z ułamanym konarem.
	var mesh_log := ArrayMesh.new()
	st_trunk = _begin_mat(bark_mat)
	_frustum(st_trunk, Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(-1.9, 0.28, 0.0)), 0.0, 3.8, 0.34, 0.22, 9, Color.WHITE, true)
	_frustum(st_trunk, Transform3D(Basis.from_euler(Vector3(0.4, 0.2, 0.65)), Vector3(0.4, 0.30, 0.0)), 0.0, 1.15, 0.14, 0.06, 6, Color.WHITE, false)
	st_trunk.commit(mesh_log)
	st = _begin()
	_blob(st, Transform3D(Basis.from_scale(Vector3(1.4, 0.38, 0.62)), Vector3(-0.4, 0.48, 0.0)), 0.42, 3, 6, COL_BUSH.darkened(0.06), rng, 0.16)
	st.commit(mesh_log)
	_meshes["fallen_log"] = mesh_log


## Piętro gałęzi świerka/sosny z falującym, lekko opadającym brzegiem i gładkimi normalnymi.
func _bough_tier(
	st: SurfaceTool,
	xf: Transform3D,
	y0: float,
	y1: float,
	r0: float,
	r1: float,
	segs: int,
	col: Color,
	rng: RandomNumberGenerator
) -> void:
	var inside := xf * Vector3(0.0, (y0 + y1) * 0.5, 0.0)
	var bot_center := xf * Vector3(0.0, y0 + 0.18, 0.0)
	var mid_y := lerpf(y0, y1, 0.42)
	var mid_r := lerpf(r0, r1, 0.44)
	var ring_bot: Array[Vector3] = []
	var ring_mid: Array[Vector3] = []
	var ring_top: Array[Vector3] = []
	var n_bot: Array[Vector3] = []
	var n_mid: Array[Vector3] = []
	var n_top: Array[Vector3] = []
	var n_basis := xf.basis.inverse().transposed()
	for i in range(segs):
		var a := TAU * float(i) / float(segs)
		# Falowanie krawędzi gałęzi (co druga gałąź dłuższa i lekko opadająca ku ziemi).
		var scallop := 1.0 + (0.14 if i % 2 == 0 else -0.10) + rng.randf_range(-0.04, 0.04)
		var droop := (-0.22 if i % 2 == 0 else 0.08)
		var p_bot := xf * Vector3(cos(a) * r0 * scallop, y0 + droop, sin(a) * r0 * scallop)
		var p_mid := xf * Vector3(cos(a) * mid_r * (0.94 + 0.06 * scallop), mid_y, sin(a) * mid_r * (0.94 + 0.06 * scallop))
		var p_top := xf * Vector3(cos(a) * r1, y1, sin(a) * r1)
		ring_bot.append(p_bot)
		ring_mid.append(p_mid)
		ring_top.append(p_top)
		n_bot.append((n_basis * Vector3(cos(a) * 0.92, 0.38, sin(a) * 0.92)).normalized())
		n_mid.append((n_basis * Vector3(cos(a) * 0.85, 0.52, sin(a) * 0.85)).normalized())
		n_top.append((n_basis * Vector3(cos(a) * 0.45, 0.89, sin(a) * 0.45)).normalized())
	var col_low := col.darkened(0.18)
	var col_high := col.lightened(0.06)
	for i in range(segs):
		var i1 := (i + 1) % segs
		_tri_smooth(st, ring_bot[i], ring_bot[i1], ring_mid[i], n_bot[i], n_bot[i1], n_mid[i], col_low, inside)
		_tri_smooth(st, ring_bot[i1], ring_mid[i1], ring_mid[i], n_bot[i1], n_mid[i1], n_mid[i], col_low, inside)
		if r1 > 0.01:
			_tri_smooth(st, ring_mid[i], ring_mid[i1], ring_top[i], n_mid[i], n_mid[i1], n_top[i], col_high, inside)
			_tri_smooth(st, ring_mid[i1], ring_top[i1], ring_top[i], n_mid[i1], n_top[i1], n_top[i], col_high, inside)
		else:
			var tip_n := (n_basis * Vector3.UP).normalized()
			_tri_smooth(st, ring_mid[i], ring_mid[i1], ring_top[0], n_mid[i], n_mid[i1], tip_n, col_high, inside)
		# Zamknięty, zacieniony spód korony.
		_tri(st, ring_bot[i], ring_bot[i1], bot_center, col.darkened(0.32), xf * Vector3(0.0, y1 + 1.0, 0.0))


func _begin() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_material(_material)
	return st


## Trójkąt z płaską normalną skierowaną od punktu `inside`.
func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, col: Color, inside: Vector3) -> void:
	var n := (b - a).cross(c - a)
	if n.length_squared() < 1e-10:
		return
	n = n.normalized()
	# Godot: przód trójkąta = wierzchołki zgodnie z ruchem wskazówek zegara patrząc z zewnątrz.
	# Iloczyn (b - a) × (c - a) wskazuje stronę, z której kolejność jest przeciwna — więc gdy patrzy
	# na zewnątrz (od `inside`), zamieniamy b i c. Dzięki temu CULL_BACK nie wycina ścian zewnętrznych.
	var outward := n.dot((a + b + c) / 3.0 - inside) >= 0.0
	if outward:
		var tmp := b
		b = c
		c = tmp
	else:
		n = -n
	st.set_color(col)
	st.set_normal(n)
	st.add_vertex(a)
	st.set_normal(n)
	st.add_vertex(b)
	st.set_normal(n)
	st.add_vertex(c)


## Trójkąt z gładkimi normalnymi wierzchołków (smooth shading) i zwinięciem na zewnątrz od `inside`.
func _tri_smooth(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3, col: Color, inside: Vector3) -> void:
	var fn := (b - a).cross(c - a)
	if fn.length_squared() < 1e-10:
		return
	var outward := fn.dot((a + b + c) / 3.0 - inside) >= 0.0
	if outward:
		var tmp := b
		b = c
		c = tmp
		var tmp_n := nb
		nb = nc
		nc = tmp_n
	st.set_color(col)
	st.set_normal(na.normalized())
	st.add_vertex(a)
	st.set_normal(nb.normalized())
	st.add_vertex(b)
	st.set_normal(nc.normalized())
	st.add_vertex(c)


## Ścięty stożek (r1 = 0 daje stożek) wokół osi Y z gładkim cieniowaniem pobocznicy.
func _frustum(st: SurfaceTool, xf: Transform3D, y0: float, y1: float, r0: float, r1: float, segs: int, col: Color, bottom_cap: bool) -> void:
	var inside := xf * Vector3(0.0, (y0 + y1) * 0.5, 0.0)
	var top := xf * Vector3(0.0, y1, 0.0)
	var bot := xf * Vector3(0.0, y0, 0.0)
	var dy := maxf(y1 - y0, 0.001)
	var dr := r0 - r1
	var slope_len := sqrt(dy * dy + dr * dr)
	var ny := dr / slope_len
	var nr := dy / slope_len
	var n_basis := xf.basis.inverse().transposed()
	for i in range(segs):
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var p0 := xf * Vector3(cos(a0) * r0, y0, sin(a0) * r0)
		var p1 := xf * Vector3(cos(a1) * r0, y0, sin(a1) * r0)
		var q0 := xf * Vector3(cos(a0) * r1, y1, sin(a0) * r1)
		var q1 := xf * Vector3(cos(a1) * r1, y1, sin(a1) * r1)
		var n0 := (n_basis * Vector3(cos(a0) * nr, ny, sin(a0) * nr)).normalized()
		var n1 := (n_basis * Vector3(cos(a1) * nr, ny, sin(a1) * nr)).normalized()
		if r1 > 0.0:
			_tri_smooth(st, p0, p1, q0, n0, n1, n0, col, inside)
			_tri_smooth(st, p1, q1, q0, n1, n1, n0, col, inside)
			_tri(st, q0, q1, top, col.darkened(0.05), bot)
		else:
			var n_tip := (n0 + n1 + (n_basis * Vector3.UP).normalized() * 0.6).normalized()
			_tri_smooth(st, p0, p1, q0, n0, n1, n_tip, col, inside)
		if bottom_cap:
			_tri(st, p0, p1, bot, col.darkened(0.2), top)


## Nieregularna bryła (kula z deformacją i gładkimi normalnymi wierzchołków) — korony, krzaki, głazy.
func _blob(st: SurfaceTool, xf: Transform3D, radius: float, rings: int, segs: int, col: Color, rng: RandomNumberGenerator, jitter: float) -> void:
	var pts: Array = []
	var wpts: Array = []
	var nrms: Array = []
	for r in range(rings + 1):
		var row: Array = []
		var wrow: Array = []
		var nrow: Array = []
		var phi := PI * float(r) / float(rings)
		for s in range(segs):
			var th := TAU * float(s) / float(segs)
			var k := 1.0 + rng.randf_range(-jitter, jitter)
			if r == 0 or r == rings:
				k = 1.0
			var lp := Vector3(sin(phi) * cos(th), cos(phi), sin(phi) * sin(th)) * radius * k
			row.append(lp)
			wrow.append(xf * lp)
			nrow.append(Vector3.ZERO)
		pts.append(row)
		wpts.append(wrow)
		nrms.append(nrow)
	var center := xf * Vector3.ZERO
	# Akumuluj uśrednione normalne przyległych ścian dla każdego wierzchołka (smooth shading).
	for r in range(rings):
		for s in range(segs):
			var s1 := (s + 1) % segs
			var a: Vector3 = wpts[r][s]
			var b: Vector3 = wpts[r][s1]
			var c: Vector3 = wpts[r + 1][s]
			var d: Vector3 = wpts[r + 1][s1]
			var fn1 := (b - a).cross(c - a)
			if fn1.length_squared() > 1e-10:
				if fn1.dot((a + b + c) / 3.0 - center) < 0.0:
					fn1 = -fn1
				nrms[r][s] += fn1
				nrms[r][s1] += fn1
				nrms[r + 1][s] += fn1
			var fn2 := (d - b).cross(c - b)
			if fn2.length_squared() > 1e-10:
				if fn2.dot((b + d + c) / 3.0 - center) < 0.0:
					fn2 = -fn2
				nrms[r][s1] += fn2
				nrms[r + 1][s1] += fn2
				nrms[r + 1][s] += fn2
	for r in range(rings + 1):
		for s in range(segs):
			var nv: Vector3 = nrms[r][s]
			if nv.length_squared() < 1e-10:
				nv = (wpts[r][s] as Vector3) - center
			nrms[r][s] = nv.normalized()
	for r in range(rings):
		for s in range(segs):
			var s1 := (s + 1) % segs
			var a: Vector3 = wpts[r][s]
			var b: Vector3 = wpts[r][s1]
			var c: Vector3 = wpts[r + 1][s]
			var d: Vector3 = wpts[r + 1][s1]
			var na: Vector3 = nrms[r][s]
			var nb: Vector3 = nrms[r][s1]
			var nc: Vector3 = nrms[r + 1][s]
			var nd: Vector3 = nrms[r + 1][s1]
			var shade := col.darkened(0.12 * float(r) / float(rings))
			_tri_smooth(st, a, b, c, na, nb, nc, shade, center)
			_tri_smooth(st, b, d, c, nb, nd, nc, shade, center)


## Prostopadłościan o środku podstawy w początku układu `xf`.
func _box(st: SurfaceTool, xf: Transform3D, size: Vector3, col: Color) -> void:
	var hx := size.x * 0.5
	var hz := size.z * 0.5
	var c: Array = []
	for y: float in [0.0, size.y]:
		for p: Vector2 in [Vector2(-hx, -hz), Vector2(hx, -hz), Vector2(hx, hz), Vector2(-hx, hz)]:
			c.append(xf * Vector3(p.x, y, p.y))
	var inside := xf * Vector3(0.0, size.y * 0.5, 0.0)
	var faces := [[0, 1, 2, 3], [4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]]
	for f: Array in faces:
		_tri(st, c[f[0]], c[f[1]], c[f[2]], col, inside)
		_tri(st, c[f[0]], c[f[2]], c[f[3]], col, inside)


## Dach dwuspadowy (graniastosłup) nad prostokątem size.x × size.z, kalenica wzdłuż X.
func _gable(st: SurfaceTool, xf: Transform3D, size: Vector3, col: Color) -> void:
	var hx := size.x * 0.5 + 0.4
	var hz := size.z * 0.5 + 0.5
	var a := xf * Vector3(-hx, 0.0, -hz)
	var b := xf * Vector3(hx, 0.0, -hz)
	var c := xf * Vector3(hx, 0.0, hz)
	var d := xf * Vector3(-hx, 0.0, hz)
	var e := xf * Vector3(-hx, size.y, 0.0)
	var f := xf * Vector3(hx, size.y, 0.0)
	var inside := xf * Vector3(0.0, size.y * 0.3, 0.0)
	_tri(st, a, b, f, col, inside)
	_tri(st, a, f, e, col, inside)
	_tri(st, d, c, f, col.darkened(0.1), inside)
	_tri(st, d, f, e, col.darkened(0.1), inside)
	_tri(st, a, d, e, col.darkened(0.2), inside)
	_tri(st, b, c, f, col.darkened(0.2), inside)
	# Spód dachu (okap widoczny z dołu) — bryła zamknięta, więc CULL_BACK nie robi w niej dziur.
	_tri(st, a, c, b, col.darkened(0.35), inside)
	_tri(st, a, d, c, col.darkened(0.35), inside)


# --- lokacje -----------------------------------------------------------------

## Zwraca (lub tworzy) SurfaceTool przypisany do współdzielonego materiału PBR w ramach danej lokacji.
func _surf(buckets: Dictionary, key: String) -> SurfaceTool:
	if not buckets.has(key):
		var mat: Material = pbr_materials.get(key, _material)
		buckets[key] = _begin_mat(mat)
	return buckets[key] as SurfaceTool


func _commit_buckets(buckets: Dictionary) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	for key: String in buckets:
		(buckets[key] as SurfaceTool).commit(mesh)
	return mesh


func _build_locations() -> void:
	var idx := 0
	for loc: Dictionary in data.locations:
		idx += 1
		var rng := RandomNumberGenerator.new()
		rng.seed = SEED + idx * 7919
		var pos := data.location_world_position(loc)
		var code := String(loc.get("code", "loc"))
		var marker := Marker3D.new()
		marker.name = code
		marker.position = pos
		marker.set_meta("code", code)
		marker.set_meta("type", String(loc.get("type", "")))
		marker.set_meta("size", String(loc.get("size", "")))
		marker.add_to_group("location", true)
		locations_root.add_child(marker)
		var body := StaticBody3D.new()
		body.name = "Body"
		marker.add_child(body)
		var buckets: Dictionary = {}
		var label_h := 14.0
		match String(loc.get("type", "")):
			"town":
				var is_city := String(loc.get("size", "town")) == "city"
				_build_town(buckets, marker, body, pos, is_city, rng)
				_place_town_lights(marker, pos, is_city, rng)
			"castle":
				if code == USER_CASTLE_CODE and _place_user_castle(marker, body, pos):
					label_h = 28.0
				else:
					_build_castle(buckets, body, rng)
					_place_castle_lights(marker, pos)
					label_h = 26.0
			"cave":
				var fdeg := float(loc.get("facing_deg", 0.0))
				# J-17 ma grywalne wnętrze (CaveJ17) — zastępczy łuk skalny nie jest nawet pieczony.
				if not (bake_mode and code == "J-17"):
					_build_cave(buckets, marker, body, pos, fdeg, code in CRYSTAL_CAVES, rng)
				_place_cave_light(marker, pos, fdeg)
				label_h = 10.0
		var mi := MeshInstance3D.new()
		mi.name = "Placeholder_B17"  # TODO(blocker: B17): zastępnik do podmiany na docelowy asset
		mi.mesh = _commit_buckets(buckets)
		mi.visibility_range_end = 1400.0
		marker.add_child(mi)
		var label := Label3D.new()
		label.name = "Code"
		label.text = code
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.pixel_size = 0.03
		label.font_size = 48
		label.outline_size = 12
		label.position = Vector3(0.0, label_h, 0.0)
		label.visibility_range_end = LABEL_RANGE
		marker.add_child(label)


func _add_box_collision(body: StaticBody3D, xf: Transform3D, size: Vector3) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var col := CollisionShape3D.new()
	col.shape = shape
	col.transform = xf * Transform3D(Basis.IDENTITY, Vector3(0.0, size.y * 0.5, 0.0))
	body.add_child(col)


## Wysokość gruntu względem środka lokacji (siatka i kolizje są lokalne względem znacznika).
func _local_ground(center: Vector3, lx: float, lz: float) -> float:
	return data.height_at_world(center.x + lx, center.z + lz) - center.y


func _build_town(buckets: Dictionary, marker: Node3D, body: StaticBody3D, center: Vector3, is_city: bool, rng: RandomNumberGenerator) -> void:
	var count := rng.randi_range(12, 16) if is_city else rng.randi_range(6, 8)
	var square_r := 9.0 if is_city else 6.0
	var max_r: float = float(PAD_RADIUS["city"] if is_city else PAD_RADIUS["town"]) - 3.0
	var placed: Array = []  # [Vector2, promień]
	var base_angle := rng.randf() * TAU
	var golden := PI * (3.0 - sqrt(5.0))
	var smokes_here := 0
	var max_smokes := 3 if is_city else 2
	for i in range(count):
		for attempt in range(60):
			var w := rng.randf_range(5.0, 9.0) if is_city else rng.randf_range(4.5, 7.5)
			var d := rng.randf_range(4.0, 6.5)
			var ang := base_angle + float(i) * golden + rng.randf_range(-0.6, 0.6)
			var p := Vector2(cos(ang), sin(ang)) * rng.randf_range(square_r + 4.0, max_r)
			var rad := Vector2(w, d).length() * 0.5 + 1.2
			var ok := true
			for q: Array in placed:
				if p.distance_to(q[0]) < rad + float(q[1]):
					ok = false
					break
			if not ok:
				continue
			placed.append([p, rad])
			# Front domu zwrócony mniej więcej do placu, z odchyłką.
			var yaw := atan2(-p.x, -p.y) + rng.randf_range(-0.4, 0.4)
			var wall_h := rng.randf_range(3.2, 5.2) if is_city else rng.randf_range(3.0, 4.4)
			var gy := _local_ground(center, p.x, p.y) - 0.4
			var xf := Transform3D(Basis(Vector3.UP, yaw), Vector3(p.x, gy, p.y))
			var wall_key := "plaster_stone" if rng.randf() < 0.58 else "hamlet_timber"
			var roof_key := "dark_thatch" if rng.randf() < 0.55 else "roof_slate"
			var roof_h := rng.randf_range(2.0, 3.2)
			var chim_top := _build_house(buckets, xf, w, wall_h + 0.4, d, roof_h, wall_key, roof_key, is_city, rng)
			if smokes_here < max_smokes:
				_add_chimney_smoke(marker, chim_top)
				smokes_here += 1
			_add_box_collision(body, xf, Vector3(w, wall_h + 0.4, d))
			break
	# Zadaszona kamienna studnia z kołowrotem na środku placu.
	_build_village_well(buckets, Vector3(0.0, _local_ground(center, 0.0, 0.0) - 0.2, 0.0), is_city)


## Szczegółowy dom szachulcowy / tawerna dark-fantasy: kamienny cokół, belki muru pruskiego,
## drewniane drzwi z okuciami, ciepło świecące okna ze szprosami, komin i lukarna.
func _build_house(
	buckets: Dictionary,
	xf: Transform3D,
	w: float,
	h: float,
	d: float,
	roof_h: float,
	wall_key: String,
	roof_key: String,
	is_city: bool,
	rng: RandomNumberGenerator
) -> Vector3:
	var st_stone := _surf(buckets, "castle_stone")
	var st_wall := _surf(buckets, wall_key)
	var st_beam := _surf(buckets, "dark_timber_beam")
	var st_roof := _surf(buckets, roof_key)
	var st_win := _surf(buckets, "warm_window")
	var st_iron := _surf(buckets, "forged_iron")

	var plinth_h := 0.95
	# 1. Kamienny cokół fundamentowy (nieco szerszy niż wyższa kondygnacja).
	_box(st_stone, xf, Vector3(w + 0.22, plinth_h, d + 0.22), Color.WHITE)
	# 2. Zasadnicza bryła ścian.
	_box(st_wall, xf * Transform3D(Basis.IDENTITY, Vector3(0.0, plinth_h - 0.05, 0.0)), Vector3(w, h - plinth_h + 0.05, d), Color.WHITE)

	# 3. Belki szachulcowe (narożniki, oczep, pas międzykondygnacyjny i słupki pionowe).
	var hw := w * 0.5
	var hd := d * 0.5
	var post_t := 0.24
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			_box(st_beam, xf * Transform3D(Basis.IDENTITY, Vector3(sx * (hw - 0.04), plinth_h - 0.04, sz * (hd - 0.04))), Vector3(post_t, h - plinth_h + 0.10, post_t), Color.WHITE)
	# Poziome belki obwodowe (nad cokołem, w połowie ściany i pod okapem).
	for by: float in [plinth_h - 0.04, lerpf(plinth_h, h, 0.54), h - 0.16]:
		_box(st_beam, xf * Transform3D(Basis.IDENTITY, Vector3(0.0, by, hd - 0.02)), Vector3(w + 0.14, 0.20, 0.18), Color.WHITE)
		_box(st_beam, xf * Transform3D(Basis.IDENTITY, Vector3(0.0, by, -hd + 0.02)), Vector3(w + 0.14, 0.20, 0.18), Color.WHITE)
		_box(st_beam, xf * Transform3D(Basis.IDENTITY, Vector3(hw - 0.02, by, 0.0)), Vector3(0.18, 0.20, d + 0.14), Color.WHITE)
		_box(st_beam, xf * Transform3D(Basis.IDENTITY, Vector3(-hw + 0.02, by, 0.0)), Vector3(0.18, 0.20, d + 0.14), Color.WHITE)
	# Pośrednie słupki pionowe na długich ścianach.
	var bays := maxi(2, int(round(w / 2.2)))
	for bi in range(1, bays):
		var bx := lerpf(-hw + 0.2, hw - 0.2, float(bi) / float(bays))
		for sz: float in [-1.0, 1.0]:
			_box(st_beam, xf * Transform3D(Basis.IDENTITY, Vector3(bx, plinth_h, sz * (hd - 0.01))), Vector3(0.17, h - plinth_h, 0.16), Color.WHITE)

	# 4. Wejście od strony placu (+Z): kamienny próg, ościeżnica, skrzydło drzwi i okucia z żelaza.
	var door_w := 1.12
	var door_h := 2.05
	var door_y := 0.42
	_box(st_stone, xf * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, hd + 0.22)), Vector3(door_w + 0.45, 0.44, 0.55), Color.WHITE)
	_box(st_beam, xf * Transform3D(Basis.IDENTITY, Vector3(0.0, door_y, hd + 0.04)), Vector3(door_w + 0.28, door_h + 0.18, 0.22), Color.WHITE)
	_box(st_iron, xf * Transform3D(Basis.IDENTITY, Vector3(0.0, door_y + 0.55, hd + 0.16)), Vector3(door_w * 0.84, 0.10, 0.06), Color.WHITE)
	_box(st_iron, xf * Transform3D(Basis.IDENTITY, Vector3(0.0, door_y + 1.45, hd + 0.16)), Vector3(door_w * 0.84, 0.10, 0.06), Color.WHITE)

	# 5. Ciepło świecące okna ze szprosami (front, boki i piętro w wyższych budynkach).
	var win_y := 1.55
	if w >= 5.2:
		for sx: float in [-1.0, 1.0]:
			_add_framed_window(st_beam, st_win, xf * Transform3D(Basis.IDENTITY, Vector3(sx * (hw * 0.54), win_y, hd + 0.05)), 0.82, 0.96)
	else:
		_add_framed_window(st_beam, st_win, xf * Transform3D(Basis.IDENTITY, Vector3(hw * 0.48, win_y, hd + 0.05)), 0.78, 0.92)
	# Okna boczne (+X i -X).
	var side_r_xf := xf * Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(hw + 0.05, win_y, 0.0))
	var side_l_xf := xf * Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(-hw - 0.05, win_y, 0.0))
	_add_framed_window(st_beam, st_win, side_r_xf, 0.84, 0.95)
	_add_framed_window(st_beam, st_win, side_l_xf, 0.84, 0.95)
	# Górna kondygnacja okien w większych domach / tawernach.
	if h >= 4.4:
		var up_y := h - 1.25
		for sx: float in [-1.0, 1.0]:
			_add_framed_window(st_beam, st_win, xf * Transform3D(Basis.IDENTITY, Vector3(sx * (hw * 0.44), up_y, hd + 0.05)), 0.76, 0.86)

	# 6. Dwuspadowy dach z kalenicą, belką grzbietową i szczytowym krzyżulcem.
	var roof_xf := xf * Transform3D(Basis.IDENTITY, Vector3(0.0, h, 0.0))
	_gable(st_roof, roof_xf, Vector3(w, roof_h, d), Color.WHITE)
	_box(st_beam, roof_xf * Transform3D(Basis.IDENTITY, Vector3(0.0, roof_h - 0.10, 0.0)), Vector3(w + 0.96, 0.24, 0.24), Color.WHITE)
	# Słupki szczytowe w trójkątach szczytów.
	for sx: float in [-1.0, 1.0]:
		_box(st_beam, roof_xf * Transform3D(Basis.IDENTITY, Vector3(sx * (hw + 0.36), 0.0, 0.0)), Vector3(0.16, roof_h * 0.94, 0.20), Color.WHITE)
		_box(st_beam, roof_xf * Transform3D(Basis.IDENTITY, Vector3(sx * (hw + 0.36), roof_h * 0.42, 0.0)), Vector3(0.16, 0.18, d * 0.56), Color.WHITE)

	# 7. Kamienny komin wystający ponad połać dachu z czapą.
	var chim_x := hw * (0.48 if rng.randf() < 0.5 else -0.48)
	var chim_z := -hd * 0.32
	var chim_h := roof_h + 1.15
	_box(st_stone, roof_xf * Transform3D(Basis.IDENTITY, Vector3(chim_x, -0.3, chim_z)), Vector3(0.86, chim_h, 0.86), Color.WHITE)
	_box(st_stone, roof_xf * Transform3D(Basis.IDENTITY, Vector3(chim_x, chim_h - 0.32, chim_z)), Vector3(1.06, 0.22, 1.06), Color.WHITE)

	# 8. Lukarna dachowa w dużych budynkach / tawernach miejskich.
	if is_city and w >= 6.6:
		var dorm_xf := roof_xf * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.25, hd * 0.44))
		_box(st_wall, dorm_xf, Vector3(1.75, 1.35, 1.55), Color.WHITE)
		_gable(st_roof, dorm_xf * Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(0.0, 1.32, 0.0)), Vector3(1.45, 0.95, 1.65), Color.WHITE)
		_add_framed_window(st_beam, st_win, dorm_xf * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.25, 0.80)), 0.72, 0.80)
	return roof_xf * Vector3(chim_x, chim_h - 0.12, chim_z)


## Okno z ciemną drewnianą ramą, parapetem, krzyżem szprosów i ciepłą świecącą szybą (patrzy w +Z).
func _add_framed_window(st_beam: SurfaceTool, st_win: SurfaceTool, xf: Transform3D, w: float, h: float) -> void:
	_box(st_win, xf * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.0)), Vector3(w, h, 0.08), Color.WHITE)
	# Parapet i nadproże.
	_box(st_beam, xf * Transform3D(Basis.IDENTITY, Vector3(0.0, -0.10, 0.05)), Vector3(w + 0.26, 0.14, 0.22), Color.WHITE)
	_box(st_beam, xf * Transform3D(Basis.IDENTITY, Vector3(0.0, h - 0.02, 0.04)), Vector3(w + 0.22, 0.13, 0.18), Color.WHITE)
	# Słupki boczne i krzyż szprosów.
	_box(st_beam, xf * Transform3D(Basis.IDENTITY, Vector3(-w * 0.5 - 0.05, 0.0, 0.03)), Vector3(0.11, h, 0.15), Color.WHITE)
	_box(st_beam, xf * Transform3D(Basis.IDENTITY, Vector3(w * 0.5 + 0.05, 0.0, 0.03)), Vector3(0.11, h, 0.15), Color.WHITE)
	_box(st_beam, xf * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.05)), Vector3(0.07, h, 0.08), Color.WHITE)
	_box(st_beam, xf * Transform3D(Basis.IDENTITY, Vector3(0.0, h * 0.46, 0.05)), Vector3(w, 0.07, 0.08), Color.WHITE)


## Zadaszona studnia na placu wioski/miasta (kamienna cembrowina, słupy, kołowrót, daszek).
func _build_village_well(buckets: Dictionary, pos: Vector3, is_city: bool) -> void:
	var xf := Transform3D(Basis.IDENTITY, pos)
	var st_stone := _surf(buckets, "castle_stone")
	var st_beam := _surf(buckets, "dark_timber_beam")
	var st_roof := _surf(buckets, "roof_slate" if is_city else "dark_thatch")
	var st_iron := _surf(buckets, "forged_iron")
	# Cembrowina z szerokim gzymsem.
	_frustum(st_stone, xf, 0.0, 0.96, 1.18, 1.12, 12, Color.WHITE, false)
	_frustum(st_stone, xf, 0.92, 1.12, 1.28, 1.26, 12, Color.WHITE, true)
	# Dwa słupy podtrzymujące daszek + wałek kołowrotu.
	for sx: float in [-1.05, 1.05]:
		_box(st_beam, xf * Transform3D(Basis.IDENTITY, Vector3(sx, 0.90, 0.0)), Vector3(0.18, 1.75, 0.18), Color.WHITE)
	_frustum(st_beam, xf * Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(-0.98, 1.62, 0.0)), 0.0, 1.96, 0.12, 0.12, 8, Color.WHITE, false)
	_box(st_iron, xf * Transform3D(Basis.IDENTITY, Vector3(1.22, 1.56, 0.0)), Vector3(0.28, 0.08, 0.08), Color.WHITE)
	# Dwuspadowy daszek studni.
	_gable(st_roof, xf * Transform3D(Basis.IDENTITY, Vector3(0.0, 2.55, 0.0)), Vector3(2.15, 1.05, 1.75), Color.WHITE)


## Gotycki zamek dark-fantasy (Stagshead Keep / The Great Gatehouse / High Spires & Battlements):
## blankowane mury ze skarpami, dwuwieżowa brama z opuszczaną broną, baszty ze strzelistymi hełmami
## i wielopoziomowy donżon z narożnymi wieżyczkami (bartizan) oraz ciepłymi oknami.
func _build_castle(buckets: Dictionary, body: StaticBody3D, rng: RandomNumberGenerator) -> void:
	var half := 13.0
	var wall_h := 7.2
	var thick := 1.9
	var rot := Basis(Vector3.UP, rng.randf() * TAU)
	var g := -1.5  # fundamenty zagłębione w szczycie kopca
	var st_stone := _surf(buckets, "castle_stone")
	var st_roof := _surf(buckets, "roof_slate")
	var st_beam := _surf(buckets, "dark_timber_beam")
	var st_iron := _surf(buckets, "forged_iron")
	var st_win := _surf(buckets, "warm_window")

	# 1. Mury obronne z gzymsem, blankami (merlonami) i przyporami; na jednej stronie brama 4 m z domem bramnym.
	var gate_side := rng.randi_range(0, 3)
	for side in range(4):
		var side_basis := rot * Basis(Vector3.UP, float(side) * PI * 0.5)
		var off := side_basis * Vector3(0.0, 0.0, half)
		if side == gate_side:
			var seg := half - 2.0
			for sgn: float in [-1.0, 1.0]:
				var p := off + side_basis * Vector3(sgn * (2.0 + seg * 0.5), 0.0, 0.0)
				var xf := Transform3D(side_basis, Vector3(p.x, g, p.z))
				_build_curtain_wall(st_stone, xf, seg, wall_h - g, thick)
				_add_box_collision(body, xf, Vector3(seg, wall_h - g, thick))
			# Monumentalny Dom Bramny (The Great Gatehouse): bliźniacze baszty, most nad bramą i żelazna brona.
			var gate_xf := Transform3D(side_basis, Vector3(off.x, g, off.z))
			var bridge_y := 4.8 - g
			_box(st_stone, gate_xf * Transform3D(Basis.IDENTITY, Vector3(0.0, bridge_y, 0.0)), Vector3(4.6, (wall_h + 1.4) - 4.8, thick + 0.65), Color.WHITE)
			_add_merlon_row(st_stone, gate_xf * Transform3D(Basis.IDENTITY, Vector3(0.0, wall_h + 1.4 - g, thick * 0.5 + 0.22)), 4.4, 3)
			# Uniesiona żelazna brona (portcullis) w prześwicie bramy.
			for bx: float in [-1.4, -0.7, 0.0, 0.7, 1.4]:
				_box(st_iron, gate_xf * Transform3D(Basis.IDENTITY, Vector3(bx, bridge_y - 1.65, 0.15)), Vector3(0.11, 1.75, 0.11), Color.WHITE)
			for by: float in [bridge_y - 1.25, bridge_y - 0.55]:
				_box(st_iron, gate_xf * Transform3D(Basis.IDENTITY, Vector3(0.0, by, 0.15)), Vector3(3.6, 0.11, 0.12), Color.WHITE)
			# Bliźniacze wieże bramne po bokach przejazdu.
			for sgn: float in [-1.0, 1.0]:
				var gtxf := gate_xf * Transform3D(Basis.IDENTITY, Vector3(sgn * 3.05, 0.0, 0.75))
				var gth := wall_h + 3.2 - g
				_build_castle_tower(st_stone, st_roof, st_iron, st_win, gtxf, gth, 2.25, 3.6, side_basis)
		else:
			var xf := Transform3D(side_basis, Vector3(off.x, g, off.z))
			_build_curtain_wall(st_stone, xf, 2.0 * half, wall_h - g, thick)
			_add_box_collision(body, xf, Vector3(2.0 * half, wall_h - g, thick))

	# 2. Cztery okrągłe baszty narożne z machikułami, blankami, strzelistymi hełmami i iglicami.
	for k in range(4):
		var c := rot * Vector3((1.0 if k % 2 == 0 else -1.0) * half, 0.0, (1.0 if k < 2 else -1.0) * half)
		var txf := Transform3D(Basis.IDENTITY, Vector3(c.x, g, c.z))
		var th := wall_h + 4.2 - g
		_build_castle_tower(st_stone, st_roof, st_iron, st_win, txf, th, 2.85, 4.6, rot)
		var shape := CylinderShape3D.new()
		shape.radius = 2.85
		shape.height = th
		var col := CollisionShape3D.new()
		col.shape = shape
		col.position = Vector3(c.x, g + th * 0.5, c.z)
		body.add_child(col)

	# 3. Wielopoziomowy Donżon (Stagshead Keep): przypory, gotyckie okna, blanki, 4 wieżyczki narożne i iglica.
	var kp := rot * Vector3(rng.randf_range(-2.2, 2.2), 0.0, rng.randf_range(-2.2, 0.8))
	var kxf := Transform3D(rot, Vector3(kp.x, g, kp.z))
	var kw := 9.4
	var kh := 14.5 - g
	# Cokół i korpus donżonu.
	_box(st_stone, kxf, Vector3(kw + 1.0, 3.2, kw + 1.0), Color.WHITE)
	_box(st_stone, kxf, Vector3(kw, kh, kw), Color.WHITE)
	# Gzyms i blanki na koronie donżonu.
	_box(st_stone, kxf * Transform3D(Basis.IDENTITY, Vector3(0.0, kh - 0.55, 0.0)), Vector3(kw + 0.65, 0.65, kw + 0.65), Color.WHITE)
	for s_idx in range(4):
		var kb := kxf * Transform3D(Basis(Vector3.UP, float(s_idx) * PI * 0.5), Vector3.ZERO)
		_add_merlon_row(st_stone, kb * Transform3D(Basis.IDENTITY, Vector3(0.0, kh + 0.05, kw * 0.5 + 0.16)), kw - 1.2, 5)
		# Dwie pionowe przypory kamienne na każdej fasadzie.
		for sx: float in [-kw * 0.42, kw * 0.42]:
			_box(st_stone, kb * Transform3D(Basis.IDENTITY, Vector3(sx, 0.0, kw * 0.5 + 0.28)), Vector3(0.95, kh * 0.72, 0.65), Color.WHITE)
		# Dwa wysokie gotyckie okna ze złotą poświatą na wyższych piętrach.
		for sx: float in [-1.8, 1.8]:
			_add_framed_window(st_stone, st_win, kb * Transform3D(Basis.IDENTITY, Vector3(sx, kh - 5.2, kw * 0.5 + 0.04)), 0.78, 1.85)
	# Dębowy portal wejściowy do donżonu.
	_box(st_beam, kxf * Transform3D(Basis.IDENTITY, Vector3(0.0, 1.5, kw * 0.5 + 0.16)), Vector3(2.2, 3.2, 0.42), Color.WHITE)
	_box(st_iron, kxf * Transform3D(Basis.IDENTITY, Vector3(0.0, 2.3, kw * 0.5 + 0.38)), Vector3(1.85, 0.14, 0.08), Color.WHITE)
	_box(st_iron, kxf * Transform3D(Basis.IDENTITY, Vector3(0.0, 3.6, kw * 0.5 + 0.38)), Vector3(1.85, 0.14, 0.08), Color.WHITE)
	# 4 smukłe narożne wieżyczki (bartizany) z hełmami z łupka (High Spires & Battlements).
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var bxf := kxf * Transform3D(Basis.IDENTITY, Vector3(sx * (kw * 0.5 + 0.15), kh - 2.6, sz * (kw * 0.5 + 0.15)))
			_frustum(st_stone, bxf, 0.0, 3.8, 0.85, 1.08, 10, Color.WHITE, true)
			_frustum(st_roof, bxf, 3.75, 6.75, 1.24, 0.0, 10, Color.WHITE, true)
			_frustum(st_iron, bxf, 6.6, 7.6, 0.07, 0.02, 6, Color.WHITE, false)
	# Główny stromy dach donżonu z wysoką kutą iglicą.
	_frustum(st_roof, kxf * Transform3D(Basis(Vector3.UP, PI * 0.25), Vector3(0.0, kh, 0.0)), 0.0, 5.4, 7.2, 0.0, 4, Color.WHITE, true)
	_frustum(st_iron, kxf * Transform3D(Basis.IDENTITY, Vector3(0.0, kh + 5.2, 0.0)), 0.0, 1.9, 0.10, 0.02, 6, Color.WHITE, false)
	_add_box_collision(body, kxf, Vector3(kw, kh, kw))


## Odcinek muru kurtynowego zamku: cokół, korpus, gzyms, blanki (merlony) i przypory.
func _build_curtain_wall(st_stone: SurfaceTool, xf: Transform3D, length: float, height: float, thick: float) -> void:
	_box(st_stone, xf, Vector3(length, 2.2, thick + 0.45), Color.WHITE)
	_box(st_stone, xf, Vector3(length, height, thick), Color.WHITE)
	_box(st_stone, xf * Transform3D(Basis.IDENTITY, Vector3(0.0, height - 0.45, 0.0)), Vector3(length + 0.1, 0.48, thick + 0.38), Color.WHITE)
	var merlon_count := maxi(3, int(round(length / 2.2)))
	_add_merlon_row(st_stone, xf * Transform3D(Basis.IDENTITY, Vector3(0.0, height, thick * 0.5 + 0.02)), length - 0.8, merlon_count)
	var buttresses := maxi(1, int(floor(length / 7.5)))
	for bi in range(buttresses):
		var bx := lerpf(-length * 0.35, length * 0.35, float(bi) / maxf(float(buttresses - 1), 1.0)) if buttresses > 1 else 0.0
		_box(st_stone, xf * Transform3D(Basis.IDENTITY, Vector3(bx, 0.0, thick * 0.5 + 0.28)), Vector3(0.85, height * 0.72, 0.62), Color.WHITE)


func _add_merlon_row(st_stone: SurfaceTool, xf: Transform3D, span: float, count: int) -> void:
	if count <= 0:
		return
	for i in range(count):
		var t := 0.5 if count == 1 else float(i) / float(count - 1)
		var mx := lerpf(-span * 0.5, span * 0.5, t)
		_box(st_stone, xf * Transform3D(Basis.IDENTITY, Vector3(mx, 0.0, 0.0)), Vector3(0.95, 1.05, 0.55), Color.WHITE)


## Okrągła baszta zamkowa z cokołem, machikułami, wieńcem blanków, hełmem z łupka i iglicą.
func _build_castle_tower(
	st_stone: SurfaceTool,
	st_roof: SurfaceTool,
	st_iron: SurfaceTool,
	st_win: SurfaceTool,
	txf: Transform3D,
	height: float,
	radius: float,
	spire_h: float,
	orient: Basis
) -> void:
	# Rozszerzony cokół kamienny + gładki trzon 12-kątny.
	_frustum(st_stone, txf, 0.0, 2.8, radius * 1.15, radius, 12, Color.WHITE, false)
	_frustum(st_stone, txf, 2.75, height - 1.1, radius, radius * 0.94, 12, Color.WHITE, false)
	# Wykusze / machikuły pod galerią szczytową.
	_frustum(st_stone, txf, height - 1.15, height, radius * 0.94, radius * 1.14, 12, Color.WHITE, true)
	# Wieniec 8 kamiennych blanków (merlonów) wokół szczytu baszty.
	for mi in range(8):
		var ang := TAU * float(mi) / 8.0
		var mxf := txf * Transform3D(Basis(Vector3.UP, ang), Vector3(sin(ang) * radius * 1.02, height - 0.05, cos(ang) * radius * 1.02))
		_box(st_stone, mxf, Vector3(0.88, 1.02, 0.48), Color.WHITE)
	# Strzelisty dach z łupka i kuta iglica.
	_frustum(st_roof, txf, height + 0.15, height + 0.15 + spire_h, radius * 1.16, 0.0, 12, Color.WHITE, true)
	_frustum(st_iron, txf, height + spire_h, height + spire_h + 1.45, 0.08, 0.02, 6, Color.WHITE, false)
	# Świecące strzelnice na dwóch wysokościach baszty.
	for wi in range(2):
		var wang := float(wi) * PI + 0.4
		var wdir := orient * Vector3(sin(wang), 0.0, cos(wang))
		var wxf := Transform3D(Basis.looking_at(-wdir, Vector3.UP), txf.origin + wdir * (radius * 0.97) + Vector3(0.0, height - 3.6 - float(wi) * 2.2, 0.0))
		_box(st_win, wxf, Vector3(0.28, 1.10, 0.12), Color.WHITE)


## Wejście jaskini: łuk z głazów (RockA/B/C z kolizją, a bez nich — zastępcze bryły z obsydianu) z ciemnym wylotem
## zwróconym w kierunku facing_deg; przy jaskiniach kryształowych dodatkowo CrystalC.
func _build_cave(buckets: Dictionary, marker: Node3D, body: StaticBody3D, center: Vector3, facing_deg: float, crystals: bool, rng: RandomNumberGenerator) -> void:
	# facing_deg: kierunek wylotu w płaszczyźnie mapy (x, z) → świat (cos, sin).
	var a := deg_to_rad(facing_deg)
	var fwd := Vector3(cos(a), 0.0, sin(a))
	var right := Vector3(-fwd.z, 0.0, fwd.x)
	var rocks: Array = []  # [Vector3 środek, promień]
	# Filary po bokach wylotu (po dwa głazy w pionie) i nadproże — łuk skalny.
	for sgn: float in [-1.0, 1.0]:
		var side := right * (3.4 * sgn)
		rocks.append([side + Vector3(0.0, 1.4, 0.0), 2.0])
		rocks.append([side + Vector3(0.0, 3.8, 0.0) - fwd * 0.3, 1.6])
		rocks.append([right * (1.6 * sgn) + Vector3(0.0, 5.0, 0.0) - fwd * 0.2, 1.5])
	rocks.append([Vector3(0.0, 5.6, 0.0) - fwd * 0.4, 2.4])
	# Masyw za wejściem.
	for k in range(5):
		var ang := -0.9 + 1.8 * float(k) / 4.0
		var p := (-fwd * cos(ang) + right * sin(ang)) * rng.randf_range(4.5, 6.0)
		rocks.append([p + Vector3(0.0, rng.randf_range(1.5, 3.5), 0.0), rng.randf_range(2.2, 3.2)])
	var use_models := terrain3d != null or bake_mode
	var k_rock := 0
	for r: Array in rocks:
		var p: Vector3 = r[0]
		var rad: float = r[1]
		p.y += _local_ground(center, p.x, p.z)
		var yaw := rng.randf() * TAU
		var squash := rng.randf_range(0.75, 1.0)
		if use_models:
			# Model RockA/B/C ze sceny (z własną kolizją) przeskalowany do promienia głazu łuku.
			var model := k_rock % 3
			var inst := (load(ROCK_SCENES[model]) as PackedScene).instantiate() as Node3D
			var sc: float = rad / float(ROCK_HALF_HEIGHT[model]) * 1.1
			inst.transform = Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(sc, sc * squash, sc)), p)
			marker.add_child(inst)
		else:
			var xf_basis := Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(1.0, squash, 1.0))
			_blob(_surf(buckets, "volcanic_obsidian"), Transform3D(xf_basis, p), rad, 3, 6, Color.WHITE, rng, 0.22)
			var shape := SphereShape3D.new()
			shape.radius = rad * 0.85
			var col := CollisionShape3D.new()
			col.shape = shape
			col.position = p
			body.add_child(col)
		k_rock += 1
	# Ciemny wylot (wnęka) i ciężka dębowa rama portalowa (belki stemplowe + nadproże).
	var mouth_basis := Basis(right, Vector3.UP, fwd)
	var mouth_y := _local_ground(center, 0.0, 0.0) - 0.5
	var mouth_xf := Transform3D(mouth_basis, -fwd * 1.0 + Vector3(0.0, mouth_y, 0.0))
	_box(_surf(buckets, "flat"), mouth_xf, Vector3(4.6, 5.0, 1.6), COL_CAVE_MOUTH)
	var st_beam := _surf(buckets, "dark_timber_beam")
	var portal_xf := Transform3D(mouth_basis, fwd * 0.45 + Vector3(0.0, mouth_y, 0.0))
	_box(st_beam, portal_xf * Transform3D(Basis.IDENTITY, Vector3(-2.15, 0.0, 0.0)), Vector3(0.46, 4.65, 0.46), Color.WHITE)
	_box(st_beam, portal_xf * Transform3D(Basis.IDENTITY, Vector3(2.15, 0.0, 0.0)), Vector3(0.46, 4.65, 0.46), Color.WHITE)
	_box(st_beam, portal_xf * Transform3D(Basis.IDENTITY, Vector3(0.0, 4.45, 0.0)), Vector3(5.25, 0.52, 0.56), Color.WHITE)
	_box(st_beam, portal_xf * Transform3D(Basis(Vector3.FORWARD, 0.65), Vector3(-1.45, 3.65, 0.0)), Vector3(0.32, 1.25, 0.34), Color.WHITE)
	_box(st_beam, portal_xf * Transform3D(Basis(Vector3.FORWARD, -0.65), Vector3(1.45, 3.65, 0.0)), Vector3(0.32, 1.25, 0.34), Color.WHITE)
	if crystals:
		for k in range(3):
			var cp := fwd * rng.randf_range(2.5, 5.0) + right * rng.randf_range(-5.0, 5.0)
			cp.y = _local_ground(center, cp.x, cp.z)
			var crystal := (load(CRYSTAL_SCENE) as PackedScene).instantiate() as Node3D
			var sc := rng.randf_range(0.12, 0.22)
			crystal.transform = Transform3D(Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3.RIGHT, rng.randf_range(-0.3, 0.3)) * Basis.from_scale(Vector3.ONE * sc), cp + Vector3(0.0, 7.3 * sc * 0.6, 0.0))
			crystal.name = "Crystal%d" % k
			marker.add_child(crystal)


# --- proste źródła światła: pochodnie i lampiony w wioskach, zamkach i jaskiniach ---

func _spawn_light_node(marker: Node3D, center: Vector3, node_name: String, lx: float, lz: float, yaw: float, is_lantern: bool) -> void:
	var wy := data.height_at_world(center.x + lx, center.z + lz)
	if wy < data.sea_level:
		return
	var ly := wy - center.y - 0.12
	_spawn_light_at(marker, node_name, Vector3(lx, ly, lz), yaw, is_lantern)


## Pochodnia albo lampion w danym punkcie lokalnym znacznika (np. na dziedzińcu lub podeście zamku Z-01).
func _spawn_light_at(marker: Node3D, node_name: String, local_pos: Vector3, yaw: float, is_lantern: bool, bare: bool = false) -> void:
	var holder := Node3D.new()
	holder.name = "Light_" + node_name
	holder.position = local_pos
	holder.rotation.y = yaw
	holder.set_meta("lantern", is_lantern)

	if bare:
		pass  # samo światło (np. świece w nawie klasztoru — model stoi już w siatce budynku)
	elif is_lantern:
		if _lantern_packed == null and ResourceLoader.exists(LANTERN_SCENE):
			_lantern_packed = load(LANTERN_SCENE) as PackedScene
		if _lantern_packed != null:
			var mesh_inst := _lantern_packed.instantiate() as Node3D
			mesh_inst.name = "LanternMesh"
			holder.add_child(mesh_inst)
	else:
		if _torch_packed == null and ResourceLoader.exists(TORCH_SCENE):
			_torch_packed = load(TORCH_SCENE) as PackedScene
		if _torch_packed != null:
			var mesh_inst := _torch_packed.instantiate() as Node3D
			mesh_inst.name = "TorchMesh"
			holder.add_child(mesh_inst)

	var omni := OmniLight3D.new()
	omni.name = "Light"
	if bare:
		omni.position = Vector3.ZERO
		omni.light_color = Color(1.0, 0.74, 0.34)
		omni.light_energy = 2.9
		omni.omni_range = 17.0
	elif is_lantern:
		omni.position = Vector3(0.0, 2.35, -0.72)
		omni.light_color = Color(1.0, 0.74, 0.34)
		omni.light_energy = 2.9
		omni.omni_range = 17.0
	else:
		omni.position = Vector3(0.0, 2.65, 0.0)
		omni.light_color = Color(1.0, 0.56, 0.20)
		omni.light_energy = 3.4
		omni.omni_range = 18.5
	omni.omni_attenuation = 1.6
	omni.shadow_enabled = false
	omni.distance_fade_enabled = true
	omni.distance_fade_begin = LIGHT_FADE_BEGIN_M
	omni.distance_fade_length = LIGHT_FADE_LENGTH_M
	holder.add_child(omni)

	marker.add_child(holder)
	light_count += 1
	_flicker_lights.append({
		"light": omni,
		"energy": omni.light_energy,
		"flicker": 0.16 if is_lantern else 0.36,
		"phase": float(light_count) * 1.43,
	})


func _place_town_lights(marker: Node3D, center: Vector3, is_city: bool, rng: RandomNumberGenerator) -> void:
	# Lampiony wokół rynku (studni) i wzdłuż pierścienia zabudowy + proste pochodnie przy wjazdach.
	var lantern_count := 6 if is_city else 4
	var ring_r := 8.5 if is_city else 6.0
	var start_ang := rng.randf() * TAU
	for i in range(lantern_count):
		var ang := start_ang + float(i) * (TAU / float(lantern_count))
		var lx := cos(ang) * ring_r
		var lz := sin(ang) * ring_r
		_spawn_light_node(marker, center, "Lantern_%d" % i, lx, lz, atan2(-lx, -lz), true)

	var torch_count := 4 if is_city else 2
	var outer_r := 18.5 if is_city else 13.5
	for j in range(torch_count):
		var ang := start_ang + (float(j) + 0.5) * (TAU / float(torch_count))
		_spawn_light_node(marker, center, "Torch_%d" % j, cos(ang) * outer_r, sin(ang) * outer_r, 0.0, false)


func _place_castle_lights(marker: Node3D, center: Vector3) -> void:
	# Pochodnie i lampiony na dziedzińcu i w narożnikach zamku.
	for i in range(4):
		var ang := float(i) * (PI * 0.5) + PI * 0.25
		_spawn_light_node(marker, center, "CastleTorch_%d" % i, cos(ang) * 9.5, sin(ang) * 9.5, 0.0, false)
	_spawn_light_node(marker, center, "CastleLantern_0", 0.0, 6.5, 0.0, true)


func _place_cave_light(marker: Node3D, center: Vector3, facing_deg: float) -> void:
	var a := deg_to_rad(facing_deg)
	var fwd := Vector3(cos(a), 0.0, sin(a))
	var right := Vector3(-fwd.z, 0.0, fwd.x)
	var p := fwd * 3.8 + right * 2.8
	_spawn_light_node(marker, center, "CaveTorch_0", p.x, p.z, 0.0, false)


## Subtelna smuga dymu unosząca się z komina domu/tawerny (shaders/chimney_smoke.gdshader).
func _add_chimney_smoke(marker: Node3D, local_top: Vector3) -> void:
	if _smoke_mesh == null:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var w := 1.45
		var h := 6.5
		for k in range(2):
			var ang := float(k) * (PI * 0.5)
			var r := Vector3(cos(ang), 0.0, sin(ang)) * (w * 0.5)
			var n := Vector3(-sin(ang), 0.0, cos(ang))
			st.set_normal(n)
			st.set_uv(Vector2(0.0, 1.0))
			st.add_vertex(-r)
			st.set_uv(Vector2(1.0, 1.0))
			st.add_vertex(r)
			st.set_uv(Vector2(1.0, 0.0))
			st.add_vertex(r + Vector3(0.0, h, 0.0))
			st.set_uv(Vector2(0.0, 1.0))
			st.add_vertex(-r)
			st.set_uv(Vector2(1.0, 0.0))
			st.add_vertex(r + Vector3(0.0, h, 0.0))
			st.set_uv(Vector2(0.0, 0.0))
			st.add_vertex(-r + Vector3(0.0, h, 0.0))
		_smoke_mesh = st.commit()
		var sh := load(SMOKE_SHADER_PATH) as Shader
		if sh != null:
			var smat := ShaderMaterial.new()
			smat.shader = sh
			_smoke_mesh.surface_set_material(0, smat)
	var mi := MeshInstance3D.new()
	mi.name = "ChimneySmoke_%d" % chimney_smoke_count
	mi.mesh = _smoke_mesh
	mi.position = local_top
	mi.visibility_range_end = 220.0
	mi.visibility_range_end_margin = 25.0
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	marker.add_child(mi)
	chimney_smoke_count += 1


## Przydrożne drewniane latarnie wzdłuż głównych dróg łączących osady (klimat łąki i traktu).
func _place_roadside_lanterns() -> void:
	if _control_bytes.size() != data.width * data.depth * 4:
		return
	var road_root := Node3D.new()
	road_root.name = "RoadsideLanterns"
	add_child(road_root)
	var placed: Array[Vector2] = []
	var min_spacing_sq := 72.0 * 72.0
	var max_lanterns := 22
	var half_x := data.world_size_x * 0.46
	var half_z := data.world_size_z * 0.46
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 409
	var z := -half_z
	while z < half_z and placed.size() < max_lanterns:
		var x := -half_x
		while x < half_x and placed.size() < max_lanterns:
			var p := data.world_to_px(x, z)
			var ix := clampi(int(round(p.x)), 0, data.width - 1)
			var iz := clampi(int(round(p.y)), 0, data.depth - 1)
			var off := (iz * data.width + ix) * 4
			var tex_id := (int(_control_bytes[off + 3]) >> 3) & 0x1F
			if tex_id == 4:  # droga błotnista / trakt
				var side_ang := rng.randf() * TAU
				var lx := x + cos(side_ang) * 3.4
				var lz := z + sin(side_ang) * 3.4
				var h := data.height_at_world(lx, lz)
				if h > BEACH_MIN_H + 0.5 and h < 42.0 and _can_place(lx, lz, h, 22.0):
					var cand := Vector2(lx, lz)
					var far_enough := true
					for prev: Vector2 in placed:
						if cand.distance_squared_to(prev) < min_spacing_sq:
							far_enough = false
							break
					if far_enough:
						placed.append(cand)
						_spawn_light_node(road_root, Vector3.ZERO, "RoadLantern_%d" % placed.size(), lx, lz, side_ang + PI, true)
						roadside_lantern_count += 1
			x += 22.0
		z += 22.0


# --- pieczenie lokacji w edytorze i ponowne użycie w grze ----------------------------------------

## Buduje lokacje (bez roślinności) do kontenera `container` jako zwykłe węzły sceny: poprzednie dzieci
## kontenera są najpierw usuwane (brak duplikatów), a każdy nowy węzeł dostaje `owner = owner_root`
## (instancje glb/tscn — pochodnie, lampiony, skały, zamek Z-01 — tylko korzeń, żeby zapisały się jako instancje).
## Gdy `mesh_dir` niepuste, siatki i współdzielone materiały PBR są zapisywane jako zewnętrzne pliki .res
## (scena .tscn zostaje mała); puste = siatki zostają zasobami w pamięci (testy).
## Zwraca liczbę znaczników lokacji. Wywołanie tylko z WorldBake (edytor) lub z testów.
func bake_locations(terrain_data: TerrainData, container: Node3D, owner_root: Node, mesh_dir: String = "") -> int:
	if terrain_data == null or container == null or owner_root == null:
		return 0
	data = terrain_data
	terrain3d = null
	bake_mode = true
	light_count = 0
	chimney_smoke_count = 0
	_flicker_lights.clear()
	_smoke_mesh = null
	_torch_packed = null
	_lantern_packed = null
	_setup_materials()
	for child: Node in container.get_children():
		container.remove_child(child)
		child.free()
	locations_root = container
	var save_files := not mesh_dir.is_empty()
	if save_files:
		DirAccess.make_dir_recursive_absolute(mesh_dir)
		_save_shared_materials(mesh_dir)
	_build_locations()
	if save_files:
		_save_baked_meshes(container, mesh_dir)
	if container != owner_root and container.owner == null:
		container.owner = owner_root
	_set_owner_recursive(container, owner_root)
	bake_mode = false
	return container.get_child_count()


## Piecze znaczniki POI (Marker3D + etykieta) do kontenera; ta sama struktura co TerraIncognitaTerrain._spawn_poi_markers.
func bake_pois(terrain_data: TerrainData, container: Node3D, owner_root: Node) -> int:
	if terrain_data == null or container == null or owner_root == null:
		return 0
	for child: Node in container.get_children():
		container.remove_child(child)
		child.free()
	for poi: Dictionary in terrain_data.poi_list:
		var marker := Marker3D.new()
		marker.name = String(poi.get("id", "poi"))
		marker.position = terrain_data.poi_world_position(poi)
		marker.set_meta("poi_name", String(poi.get("name", "")))
		marker.set_meta("poi_type", String(poi.get("type", "")))
		marker.add_to_group("poi", true)
		var label := Label3D.new()
		label.name = "Label"
		label.text = String(poi.get("name", ""))
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.pixel_size = 0.03
		label.font_size = 48
		label.outline_size = 12
		label.position = Vector3(0.0, 14.0, 0.0)
		label.visibility_range_end = 70.0
		marker.add_child(label)
		container.add_child(marker)
	if container != owner_root and container.owner == null:
		container.owner = owner_root
	_set_owner_recursive(container, owner_root)
	return container.get_child_count()


func _set_owner_recursive(node: Node, owner_root: Node) -> void:
	for child: Node in node.get_children():
		child.owner = owner_root
		# Wnętrze instancji (glb/tscn) zostaje poza sceną — zapisuje się tylko jej korzeń.
		if child.scene_file_path.is_empty():
			_set_owner_recursive(child, owner_root)


func _save_resource_to(res: Resource, path: String) -> void:
	res.take_over_path(path)
	var err := ResourceSaver.save(res, path)
	if err != OK:
		push_error("WorldDressing: nie zapisano %s (kod %d)" % [path, err])


func _save_shared_materials(dir: String) -> void:
	for key: String in pbr_materials:
		var mat := pbr_materials[key] as Material
		mat.resource_name = key
		_save_resource_to(mat, "%s/mat_%s.res" % [dir, key])


func _save_baked_meshes(container: Node3D, dir: String) -> void:
	var smoke_saved := false
	for marker: Node in container.get_children():
		for child: Node in marker.get_children():
			var mi := child as MeshInstance3D
			if mi == null or mi.mesh == null:
				continue
			if child.name == "Placeholder_B17":
				if mi.mesh.get_surface_count() > 0:
					_save_resource_to(mi.mesh, "%s/loc_%s.res" % [dir, String(marker.name)])
			elif String(child.name).begins_with("ChimneySmoke_") and not smoke_saved:
				_save_resource_to(mi.mesh, "%s/smoke_chimney.res" % dir)
				smoke_saved = true


## Rejestruje w grze to, czego reszta świata oczekuje od lokacji, a co nie jest zapisane w scenie:
## grupa "location", migotanie świateł (_flicker_lights, light_count), liczniki dymu i przygotowanie zamku Z-01.
func _adopt_baked_locations() -> void:
	used_baked_locations = true
	for marker: Node in locations_root.get_children():
		if not (marker is Node3D):
			continue
		if not marker.is_in_group("location"):
			marker.add_to_group("location")
		for child: Node in marker.get_children():
			var nm := String(child.name)
			if nm.begins_with("Light_"):
				_register_baked_light(child)
			elif nm.begins_with("ChimneySmoke_"):
				chimney_smoke_count += 1
			elif nm == "Castle" and child is Node3D:
				_prepare_baked_castle(child as Node3D)


func _register_baked_light(holder: Node) -> void:
	var omni := holder.get_node_or_null("Light") as OmniLight3D
	if omni == null:
		return
	var is_lantern := bool(holder.get_meta("lantern", String(holder.name).contains("antern")))
	light_count += 1
	_flicker_lights.append({
		"light": omni,
		"energy": omni.light_energy,
		"flicker": 0.16 if is_lantern else 0.36,
		"phase": float(light_count) * 1.43,
	})


## Zamek Z-01 zapisany jako instancja glb: światła i kolizje PROP_ są już w scenie jako węzły lokacji,
## więc znaczniki LIGHT_/PROP_ z modelu usuwamy (bez duplikatów); materiały PBR i zasięg widoczności
## (nie zapisują się w instancji) nakładamy w czasie działania.
func _prepare_baked_castle(castle: Node3D) -> void:
	var stack: Array[Node] = [castle]
	var drop: Array[Node] = []
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			mi.visibility_range_end = 1400.0
			if mi.mesh != null:
				for i in range(mi.mesh.get_surface_count()):
					var m := mi.mesh.surface_get_material(i)
					if m != null and pbr_materials.has(m.resource_name):
						mi.set_surface_override_material(i, pbr_materials[m.resource_name])
		elif n != castle and n is Node3D and (String(n.name).begins_with("LIGHT_") or String(n.name).begins_with("PROP_")):
			drop.append(n)
	for n: Node in drop:
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.queue_free()


# --- klasztor Ala Sol (start_region.tscn) ----------------------------------------------------------

const MONASTERY_SCENE := "res://assets/models/structures/ala_sol_monastery.glb"
## Wysokość świec w nawie [m]: znaczniki LIGHT_lantern_nave_* leżą na posadzce pod świecznikami.
const MONASTERY_NAVE_LIGHT_Y: float = 1.7


## Wstawia klasztor jako zapisany, edytowalny węzeł: Marker3D `KlasztorAlaSol` (pozycja, obrót) z instancją glb,
## kolizjami PROP_* (wyłączone kształty) i prawdziwymi światłami z LIGHT_*. Zwraca marker albo null.
## `plan`: {"position": Vector3, "yaw": float}. Poprzedni węzeł o tej nazwie jest usuwany.
func bake_monastery(parent: Node3D, owner_root: Node, plan: Dictionary) -> Node3D:
	if not ResourceLoader.exists(MONASTERY_SCENE):
		return null
	var old := parent.get_node_or_null("KlasztorAlaSol")
	if old != null:
		parent.remove_child(old)
		old.free()
	light_count = 0
	var marker := Marker3D.new()
	marker.name = "KlasztorAlaSol"
	marker.position = plan["position"]
	marker.rotation.y = float(plan["yaw"])
	marker.set_meta("code", "KLASZTOR")
	marker.set_meta("type", "monastery")
	marker.add_to_group("klasztor", true)
	parent.add_child(marker)
	var body := StaticBody3D.new()
	body.name = "Body"
	marker.add_child(body)
	var inst := (load(MONASTERY_SCENE) as PackedScene).instantiate() as Node3D
	inst.name = "Monastery"
	marker.add_child(inst)
	var markers: Array[Node3D] = []
	for n: Node in inst.get_children():
		var nm := String(n.name)
		if n is Node3D and (nm.begins_with("LIGHT_") or nm.begins_with("PROP_")):
			markers.append(n as Node3D)
	for m3: Node3D in markers:
		var nm2 := String(m3.name)
		var xf := m3.transform
		if nm2.begins_with("LIGHT_"):
			var nave := nm2.contains("nave")
			var pos := xf.origin + (Vector3(0.0, MONASTERY_NAVE_LIGHT_Y, 0.0) if nave else Vector3.ZERO)
			_spawn_light_at(marker, nm2.trim_prefix("LIGHT_"), pos, 0.0, nm2.contains("lantern"), nave)
			if nm2.contains("crypt"):  # świece w krypcie: słabsze i bliskiego zasięgu (nie świecą przez posadzkę)
				var omni := marker.get_child(marker.get_child_count() - 1).get_node("Light") as OmniLight3D
				omni.light_energy = 1.6
				omni.omni_range = 5.0
			elif nm2.contains("altar"):  # miękkie ciepłe światło nad popiersiem, bez przepaleń
				var top := marker.get_child(marker.get_child_count() - 1).get_node("Light") as OmniLight3D
				top.light_energy = 0.9
				top.omni_range = 4.5
		else:
			var col := CollisionShape3D.new()
			col.name = nm2
			col.disabled = true  # tylko obrys (przeszkody rekwizytów); fizykę daje siatka modelu
			var sc := xf.basis.get_scale().abs()
			if nm2.begins_with("PROP_CYL"):
				var cyl := CylinderShape3D.new()
				cyl.radius = sc.x
				cyl.height = sc.y * 2.0
				col.shape = cyl
			else:
				var bx := BoxShape3D.new()
				bx.size = sc * 2.0
				col.shape = bx
			col.transform = Transform3D(xf.basis.orthonormalized(), xf.origin)
			body.add_child(col)
		inst.remove_child(m3)
		m3.free()
	marker.owner = owner_root
	_set_owner_recursive(marker, owner_root)
	return marker


# --- zamek użytkownika (Z-01) ---------------------------------------------------------------

## Wstawia model castle_user.glb (refine_user_castle.py): materiały PBR wg nazw, kolizja z modelu
## (sufiksy -col/-colonly), światła z węzłów LIGHT_*, przeszkody rekwizytów z PROP_* (wyłączone kształty,
## nie dają fizyki). Brama (MARK_gate) zwrócona do najbliższego miasta, przy równym terenie.
func _place_user_castle(marker: Node3D, body: StaticBody3D, center: Vector3) -> bool:
	if not ResourceLoader.exists(USER_CASTLE_SCENE):
		push_warning("WorldDressing: brak %s, Z-01 dostaje zastępnik" % USER_CASTLE_SCENE)
		return false
	var packed := load(USER_CASTLE_SCENE) as PackedScene
	if packed == null:
		return false
	var castle := packed.instantiate() as Node3D
	castle.name = "Castle"
	castle.position = Vector3(0.0, USER_CASTLE_LIFT_M, 0.0)
	var gate := castle.get_node_or_null("MARK_gate") as Node3D
	var gate_local := gate.position if gate != null else Vector3(20.0, 0.0, 0.0)
	castle.rotation.y = _castle_yaw(center, gate_local)
	marker.add_child(castle)
	var stack: Array[Node] = [castle]
	var markers: Array[Node3D] = []
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			mi.visibility_range_end = 1400.0
			if mi.mesh != null:
				for i in range(mi.mesh.get_surface_count()):
					var m := mi.mesh.surface_get_material(i)
					if m != null and pbr_materials.has(m.resource_name):
						mi.set_surface_override_material(i, pbr_materials[m.resource_name])
		elif n is Node3D and (String(n.name).begins_with("LIGHT_") or String(n.name).begins_with("PROP_")):
			markers.append(n as Node3D)
	var to_marker := castle.transform
	for m3: Node3D in markers:
		var nm := String(m3.name)
		var xf := to_marker * m3.transform
		if nm.begins_with("LIGHT_"):
			_spawn_light_at(marker, nm.trim_prefix("LIGHT_"), xf.origin - Vector3(0.0, 0.12, 0.0), castle.rotation.y, nm.contains("lantern"))
		elif nm.begins_with("PROP_"):
			var col := CollisionShape3D.new()
			col.name = nm
			col.disabled = true  # tylko obrys; fizykę daje siatka modelu
			var sc := xf.basis.get_scale().abs()
			if nm.begins_with("PROP_CYL"):
				var cyl := CylinderShape3D.new()
				cyl.radius = sc.x
				cyl.height = sc.y * 2.0
				col.shape = cyl
			else:
				var bx := BoxShape3D.new()
				bx.size = sc * 2.0
				col.shape = bx
			col.transform = Transform3D(xf.basis.orthonormalized(), xf.origin)
			body.add_child(col)
		m3.queue_free()
	return true


func _castle_yaw(center: Vector3, gate_local: Vector3) -> float:
	var town_dir := Vector2.ZERO
	var best := INF
	for loc: Dictionary in data.locations:
		if String(loc.get("type", "")) != "town":
			continue
		var p := data.location_world_position(loc)
		var d := Vector2(p.x - center.x, p.z - center.z)
		if d.length() < best:
			best = d.length()
			town_dir = d.normalized()
	var base := atan2(-gate_local.z, gate_local.x)
	var best_yaw := 0.0
	var best_score := INF
	for k in range(16):
		var yaw := TAU * float(k) / 16.0
		var dir := Vector2(cos(yaw - base), -sin(yaw - base))  # kierunek bramy w świecie
		var dev := 0.0
		for dist: float in [gate_local.length() + 3.0, gate_local.length() + 8.0]:
			dev = maxf(dev, absf(data.height_at_world(center.x + dir.x * dist, center.z + dir.y * dist) - center.y))
		var ang := absf(angle_difference(atan2(dir.y, dir.x), atan2(town_dir.y, town_dir.x))) if town_dir != Vector2.ZERO else 0.0
		var score := dev * 3.0 + rad_to_deg(ang) * 0.02
		if score < best_score:
			best_score = score
			best_yaw = yaw
	return best_yaw
