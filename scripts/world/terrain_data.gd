@tool
class_name TerrainData
extends RefCounted

## Dane terenu wyspy „Terra Incognita” wczytywane z data/terrain/ (wygenerowane z karty wyspy przez
## assets/blender/terrain_from_map.py). Czysta logika bez sceny: wysokości, współrzędne mapy i punkty POI.

const META_PATH := "res://data/terrain/terra_incognita_meta.json"
const POI_PATH := "res://data/terrain/poi.json"
const LOCATIONS_PATH := "res://data/terrain/locations.json"

var loaded: bool = false
var width: int = 0
var depth: int = 0
var world_size_x: float = 0.0
var world_size_z: float = 0.0
var height_min: float = 0.0
var height_max: float = 0.0
var sea_level: float = 0.0
var map_size_px: Vector2 = Vector2(1309.0, 736.0)
var heights: PackedFloat32Array = PackedFloat32Array()
var poi_list: Array = []
## Nowe lokacje z kodami (M-xx miasta/miasteczka, Z-xx zamki, J-xx jaskinie), bez nazw.
var locations: Array = []
var spawn_poi_id: String = ""
var meta: Dictionary = {}


## Wycinek wyspy (scenes/world/start_region.tscn): dane przycięte do okna `slice_size_px` pikseli
## heightmapy wokół punktu startu; (0, 0) świata = piksel `slice_origin_px`, 1 piksel = `slice_step_m` m.
## Włączany przez meta z kluczem "slice" (data/terrain/start_region/meta.json).
var slice_active: bool = false
var slice_step_m: float = 1.0
var slice_origin_px: Vector2 = Vector2.ZERO
## Piksel źródłowej heightmapy wyspy odpowiadający pikselowi (0, 0) wycinka.
var slice_src_offset: Vector2 = Vector2.ZERO
var slice_src: Dictionary = {}
var meta_path: String = META_PATH
## Dodatkowe punkty, od których nie zaczyna się spawn wrogów/zwierząt (np. obrys klasztoru w wycinku).
var extra_avoid: Array[Vector3] = []


func load_from_disk(path: String = META_PATH) -> bool:
	meta_path = path
	var meta_text := FileAccess.get_file_as_string(path)
	if meta_text.is_empty():
		push_error("TerrainData: brak %s" % path)
		return false
	var parsed: Variant = JSON.parse_string(meta_text)
	if not (parsed is Dictionary):
		push_error("TerrainData: błędny JSON %s" % path)
		return false
	meta = parsed
	var res_arr: Array = meta.get("resolution", [0, 0])
	width = int(res_arr[0])
	depth = int(res_arr[1])
	world_size_x = float(meta.get("world_size_x", 0.0))
	world_size_z = float(meta.get("world_size_z", 0.0))
	height_min = float(meta.get("height_min_m", 0.0))
	height_max = float(meta.get("height_max_m", 0.0))
	sea_level = float(meta.get("sea_level_m", 0.0))

	var raw_path := String(meta.get("heightmap", ""))
	var f := FileAccess.open(raw_path, FileAccess.READ)
	if f == null:
		push_error("TerrainData: nie można otworzyć %s" % raw_path)
		return false
	var bytes := f.get_buffer(width * depth * 2)
	f.close()
	if bytes.size() != width * depth * 2:
		push_error("TerrainData: zły rozmiar heightmapy (%d B)" % bytes.size())
		return false
	heights.resize(width * depth)
	var span := height_max - height_min
	for i in range(width * depth):
		var v := int(bytes[i * 2]) | (int(bytes[i * 2 + 1]) << 8)
		heights[i] = height_min + (float(v) / 65535.0) * span

	var sl: Variant = meta.get("slice", null)
	if sl is Dictionary:
		slice_active = true
		slice_src = sl
		slice_step_m = float(sl.get("step_m", 2.0))
		slice_origin_px = Vector2(float(sl["origin_px"][0]), float(sl["origin_px"][1]))
		slice_src_offset = Vector2(float(sl["src_offset_px"][0]), float(sl["src_offset_px"][1]))
	var poi_text := FileAccess.get_file_as_string(String(meta.get("poi_path", POI_PATH)))
	if not poi_text.is_empty():
		var poi_parsed: Variant = JSON.parse_string(poi_text)
		if poi_parsed is Dictionary:
			poi_list = poi_parsed.get("poi", [])
			spawn_poi_id = String(poi_parsed.get("spawn_poi", ""))
			var msp: Array = poi_parsed.get("map_size_px", [1309, 736])
			map_size_px = Vector2(float(msp[0]), float(msp[1]))
	var loc_text := FileAccess.get_file_as_string(String(meta.get("locations_path", LOCATIONS_PATH)))
	if not loc_text.is_empty():
		var loc_parsed: Variant = JSON.parse_string(loc_text)
		if loc_parsed is Dictionary:
			locations = loc_parsed.get("locations", [])
	loaded = true
	return true


## Wysokość w pikselu heightmapy (z obcięciem do zakresu).
func height_px(x: int, z: int) -> float:
	return heights[clampi(z, 0, depth - 1) * width + clampi(x, 0, width - 1)]


## Wysokość z interpolacją dwuliniową dla współrzędnych ułamkowych w pikselach heightmapy.
func sample_px(fx: float, fz: float) -> float:
	var x0 := int(floor(fx))
	var z0 := int(floor(fz))
	var tx := fx - float(x0)
	var tz := fz - float(z0)
	var h00 := height_px(x0, z0)
	var h10 := height_px(x0 + 1, z0)
	var h01 := height_px(x0, z0 + 1)
	var h11 := height_px(x0 + 1, z0 + 1)
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)


func world_to_px(wx: float, wz: float) -> Vector2:
	if slice_active:
		return Vector2(wx, wz) / slice_step_m + slice_origin_px
	return Vector2(
		(wx / world_size_x + 0.5) * float(width - 1),
		(wz / world_size_z + 0.5) * float(depth - 1)
	)


func px_to_world(px: Vector2) -> Vector2:
	if slice_active:
		return (px - slice_origin_px) * slice_step_m
	return Vector2(
		(px.x / float(width - 1) - 0.5) * world_size_x,
		(px.y / float(depth - 1) - 0.5) * world_size_z
	)


## Przelicza piksel karty wyspy (1309 x 736) na współrzędne świata (x, z).
func map_px_to_world(map_px: Vector2) -> Vector2:
	if slice_active:
		return px_to_world(map_px_to_source_px(map_px) - slice_src_offset)
	return Vector2(
		(map_px.x / map_size_px.x - 0.5) * world_size_x,
		(map_px.y / map_size_px.y - 0.5) * world_size_z
	)


func height_at_world(wx: float, wz: float) -> float:
	var p := world_to_px(wx, wz)
	return sample_px(p.x, p.y)


func find_poi(id: String) -> Dictionary:
	for p in poi_list:
		if String(p.get("id", "")) == id:
			return p
	return {}


func poi_world_position(poi: Dictionary) -> Vector3:
	var arr: Array = poi.get("px", [0, 0])
	var xz := map_px_to_world(Vector2(float(arr[0]), float(arr[1])))
	return Vector3(xz.x, maxf(height_at_world(xz.x, xz.y), sea_level + 0.5), xz.y)


func find_location(code: String) -> Dictionary:
	for l in locations:
		if String(l.get("code", "")) == code:
			return l
	return {}


## Pozycja lokacji w świecie (na wyrzeźbionym gruncie).
func location_world_position(loc: Dictionary) -> Vector3:
	return poi_world_position(loc)


# --- wycinek wyspy: przeliczenia na układ źródłowy ---------------------------------------------

## Piksel karty wyspy (1309 x 736) -> piksel heightmapy wyspy (1024 x 575).
func map_px_to_source_px(map_px: Vector2) -> Vector2:
	var sw := float(slice_src.get("world_size_x", world_size_x))
	var sz := float(slice_src.get("world_size_z", world_size_z))
	var res: Array = slice_src.get("resolution", [width, depth])
	var msp: Array = slice_src.get("map_size_px", [map_size_px.x, map_size_px.y])
	var old := Vector2((map_px.x / float(msp[0]) - 0.5) * sw, (map_px.y / float(msp[1]) - 0.5) * sz)
	return Vector2((old.x / sw + 0.5) * float(int(res[0]) - 1), (old.y / sz + 0.5) * float(int(res[1]) - 1))


## Odwrotność: piksel heightmapy wyspy -> piksel karty wyspy.
func source_px_to_map_px(src_px: Vector2) -> Vector2:
	var res: Array = slice_src.get("resolution", [width, depth])
	var msp: Array = slice_src.get("map_size_px", [map_size_px.x, map_size_px.y])
	return Vector2(src_px.x / float(int(res[0]) - 1) * float(msp[0]), src_px.y / float(int(res[1]) - 1) * float(msp[1]))


## Świat wycinka (x, z) -> piksel heightmapy wyspy (do map źródłowych: kontrolna, dziura jaskini).
func world_to_source_px(wx: float, wz: float) -> Vector2:
	if slice_active:
		return world_to_px(wx, wz) + slice_src_offset
	var sp := world_size_x / float(width - 1)
	return Vector2((wx + world_size_x * 0.5) / sp, (wz + world_size_z * 0.5) / sp)


## Świat wycinka -> świat wyspy (te same punkty terenu, np. do porównania wysokości ze starym terenem).
func world_to_source_world(wx: float, wz: float) -> Vector2:
	var res: Array = slice_src.get("resolution", [width, depth])
	var sw := float(slice_src.get("world_size_x", world_size_x))
	var sz := float(slice_src.get("world_size_z", world_size_z))
	var sp := world_to_px(wx, wz) + slice_src_offset
	return Vector2((sp.x / float(int(res[0]) - 1) - 0.5) * sw, (sp.y / float(int(res[1]) - 1) - 0.5) * sz)


## Ustawia pozycję świata lokacji (kod M-/Z-/J-) albo POI (id) tak, by poz. odczytywana z danych = węzeł sceny.
## Zapisuje przeliczony "px" (karta wyspy). Zwraca false, gdy nie ma takiego wpisu.
func set_entry_world(id: String, wxz: Vector2) -> bool:
	var entry := find_location(id)
	if entry.is_empty():
		entry = find_poi(id)
	if entry.is_empty():
		return false
	var mp: Vector2
	if slice_active:
		mp = source_px_to_map_px(world_to_px(wxz.x, wxz.y) + slice_src_offset)
	else:
		mp = Vector2((wxz.x / world_size_x + 0.5) * map_size_px.x, (wxz.y / world_size_z + 0.5) * map_size_px.y)
	entry["px"] = [mp.x, mp.y]
	return true


## Wersja statyczna-bezpieczna dla narzędzia przycinania (przed włączeniem wycinka): piksel heightmapy -> piksel karty.
func source_px_to_map_px_static(src_px: Vector2) -> Vector2:
	return Vector2(src_px.x / float(width - 1) * map_size_px.x, src_px.y / float(depth - 1) * map_size_px.y)


## Świat wyspy (x, z) -> świat wycinka.
func source_world_to_world(src_world: Vector2) -> Vector2:
	var res: Array = slice_src.get("resolution", [width, depth])
	var sw := float(slice_src.get("world_size_x", world_size_x))
	var sz := float(slice_src.get("world_size_z", world_size_z))
	var sp := Vector2((src_world.x / sw + 0.5) * float(int(res[0]) - 1), (src_world.y / sz + 0.5) * float(int(res[1]) - 1))
	return px_to_world(sp - slice_src_offset)
