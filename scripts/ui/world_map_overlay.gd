class_name WorldMapOverlay
extends CanvasLayer

## Mapa świata w grze (akcja „mapa”, klawisz M): karta wyspy assets/maps/terra_incognita_map.jpg
## bez zmian w pliku, a na niej ikony 48 nowych lokacji z kodami (M-xx, Z-xx, J-xx) i znacznik gracza.
## Miasto i miasteczko mają tę samą ikonę (miasteczko mniejszą). Istniejących nazw nie rysujemy — są na karcie.
## Etykiety kodów są rozmieszczane tak, by nie nachodziły na siebie ani na ikony.

const MAP_PATH := "res://assets/maps/terra_incognita_map.jpg"
const LOCATIONS_PATH := "res://data/terrain/locations.json"
const META_PATH := "res://data/terrain/terra_incognita_meta.json"
const ICONS := {
	"town": "res://assets/maps/icons/icon_town.png",
	"castle": "res://assets/maps/icons/icon_castle.png",
	"cave": "res://assets/maps/icons/icon_cave.png",
}
## Szerokość ikony [px karty 1309 × 736] wg rozmiaru lokacji.
const ICON_SIZE := {"city": 20.0, "town": 13.0, "castle": 16.0, "cave": 11.0}
const LABEL_FONT_SIZE: int = 10

@export var player_path: NodePath = NodePath("../Player")
## Tryb wycinka (start_region.tscn): meta wycinka (map_region_px = fragment karty wyspy) i teren z danymi
## (pozycje lokacji z węzłów sceny). Puste = cała wyspa.
@export var region_meta_path: String = ""
@export var region_terrain_path: NodePath = NodePath("../Terrain")

var map_size_px: Vector2 = Vector2(1309.0, 736.0)
var world_size: Vector2 = Vector2(2048.0, 1151.5)
var root_control: Control = null
var map_rect: TextureRect = null
## Warstwa w układzie pikseli karty (skalowana do ekranu).
var map_layer: Control = null
var icons: Array[TextureRect] = []
var labels: Array[Label] = []
var player_marker: Polygon2D = null

var _player: Node3D = null
var _region_rect: Rect2 = Rect2()
var _prev_mouse_mode: Input.MouseMode = Input.MOUSE_MODE_VISIBLE


func _ready() -> void:
	layer = 20
	_read_sizes()
	_build_ui()
	_build_locations()
	visible = false
	_player = get_node_or_null(player_path) as Node3D


func _unhandled_input(event: InputEvent) -> void:
	if InputMap.has_action("mapa") and event.is_action_pressed("mapa"):
		toggle()
		get_viewport().set_input_as_handled()


func toggle() -> void:
	set_open(not visible)


func set_open(open: bool) -> void:
	if open == visible:
		return
	visible = open
	if open:
		_prev_mouse_mode = Input.mouse_mode
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		_update_layout()
		_update_player_marker()
	else:
		Input.mouse_mode = _prev_mouse_mode


func icon_count() -> int:
	return icons.size()


## Przelicza pozycję świata (x, z) na piksel karty wyspy.
func world_to_map_px(wx: float, wz: float) -> Vector2:
	return Vector2((wx / world_size.x + 0.5) * map_size_px.x, (wz / world_size.y + 0.5) * map_size_px.y)


func _process(_delta: float) -> void:
	if visible:
		_update_layout()
		_update_player_marker()


func _read_sizes() -> void:
	var meta: Variant = JSON.parse_string(FileAccess.get_file_as_string(META_PATH if region_meta_path.is_empty() else region_meta_path))
	if meta is Dictionary:
		world_size = Vector2(float(meta.get("world_size_x", world_size.x)), float(meta.get("world_size_z", world_size.y)))
		if not region_meta_path.is_empty():
			var r: Array = (meta.get("slice", {}) as Dictionary).get("map_region_px", [0.0, 0.0, 1309.0, 736.0])
			_region_rect = Rect2(float(r[0]), float(r[1]), float(r[2]), float(r[3]))


func _build_ui() -> void:
	root_control = Control.new()
	root_control.name = "Root"
	root_control.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_control.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(root_control)
	var bg := ColorRect.new()
	bg.color = Color(0.0, 0.0, 0.0, 0.75)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_control.add_child(bg)
	map_rect = TextureRect.new()
	map_rect.name = "Map"
	map_rect.texture = load(MAP_PATH) as Texture2D
	if not region_meta_path.is_empty() and map_rect.texture != null:
		var atlas := AtlasTexture.new()
		atlas.atlas = map_rect.texture
		atlas.region = _region_rect
		map_rect.texture = atlas
	map_rect.stretch_mode = TextureRect.STRETCH_SCALE
	map_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	root_control.add_child(map_rect)
	if map_rect.texture != null:
		map_size_px = map_rect.texture.get_size()
	map_layer = Control.new()
	map_layer.name = "Locations"
	map_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	map_layer.size = map_size_px
	root_control.add_child(map_layer)
	player_marker = Polygon2D.new()
	player_marker.name = "Player"
	player_marker.polygon = PackedVector2Array([Vector2(0, -9), Vector2(6, 6), Vector2(0, 3), Vector2(-6, 6)])
	player_marker.color = Color(0.85, 0.1, 0.1)
	map_layer.add_child(player_marker)
	var hint := Label.new()
	hint.text = "M — zamknij mapę"
	hint.position = Vector2(16, 12)
	root_control.add_child(hint)


func _build_locations() -> void:
	var loc_list: Array = []
	var region_data: TerrainData = null
	if not region_meta_path.is_empty():
		var rt := get_node_or_null(region_terrain_path) as TerraIncognitaTerrain
		region_data = rt.data if rt != null else null
		if region_data == null:
			region_data = TerrainData.new()
			region_data.load_from_disk(region_meta_path)
		loc_list = region_data.locations
	else:
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(LOCATIONS_PATH))
		if not (parsed is Dictionary):
			return
		loc_list = parsed.get("locations", [])
	var occupied: Array[Rect2] = []
	var entries: Array = []
	for loc: Dictionary in loc_list:
		var arr: Array = loc.get("px", [0, 0])
		var p := Vector2(float(arr[0]), float(arr[1]))
		if region_data != null:
			var wp := region_data.location_world_position(loc)
			p = world_to_map_px(wp.x, wp.z)
		var sz: float = ICON_SIZE.get(String(loc.get("size", "town")), 12.0)
		var tex := load(ICONS.get(String(loc.get("type", "town")), ICONS["town"])) as Texture2D
		var aspect := tex.get_size().y / tex.get_size().x if tex != null else 1.0
		var isz := Vector2(sz, sz * aspect)
		var icon := TextureRect.new()
		icon.name = String(loc.get("code", ""))
		icon.texture = tex
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.size = isz
		icon.position = p - isz * 0.5
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.set_meta("code", icon.name)
		map_layer.add_child(icon)
		icons.append(icon)
		occupied.append(Rect2(icon.position, isz))
		entries.append([icon.name, p, isz])
	# Etykiety: pierwsza wolna z kilku pozycji wokół ikony (prawo, lewo, góra, dół, skosy).
	var font := ThemeDB.fallback_font
	for e: Array in entries:
		var code: String = e[0]
		var p: Vector2 = e[1]
		var isz: Vector2 = e[2]
		var tsize := font.get_string_size(code, HORIZONTAL_ALIGNMENT_LEFT, -1, LABEL_FONT_SIZE) + Vector2(2, 0)
		var cands := [
			p + Vector2(isz.x * 0.5 + 1.0, -tsize.y * 0.5),
			p + Vector2(-isz.x * 0.5 - 1.0 - tsize.x, -tsize.y * 0.5),
			p + Vector2(-tsize.x * 0.5, -isz.y * 0.5 - tsize.y),
			p + Vector2(-tsize.x * 0.5, isz.y * 0.5),
			p + Vector2(isz.x * 0.5, -isz.y * 0.5 - tsize.y),
			p + Vector2(isz.x * 0.5, isz.y * 0.5),
			p + Vector2(-isz.x * 0.5 - tsize.x, -isz.y * 0.5 - tsize.y),
			p + Vector2(-isz.x * 0.5 - tsize.x, isz.y * 0.5),
		]
		var chosen: Vector2 = cands[0]
		for c: Vector2 in cands:
			var r := Rect2(c, tsize)
			var free := true
			for o: Rect2 in occupied:
				if o.intersects(r):
					free = false
					break
			if free:
				chosen = c
				break
		occupied.append(Rect2(chosen, tsize))
		var label := Label.new()
		label.text = code
		label.position = chosen
		label.add_theme_font_size_override("font_size", LABEL_FONT_SIZE)
		label.add_theme_color_override("font_color", Color(0.12, 0.08, 0.05))
		label.add_theme_color_override("font_outline_color", Color(0.96, 0.92, 0.82))
		label.add_theme_constant_override("outline_size", 3)
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		map_layer.add_child(label)
		labels.append(label)


## Dopasowanie karty do ekranu z zachowaniem proporcji; warstwa lokacji skaluje się razem z nią.
func _update_layout() -> void:
	var vp := root_control.get_viewport_rect().size
	if vp.x <= 0.0 or vp.y <= 0.0:
		return
	var s := minf((vp.x - 40.0) / map_size_px.x, (vp.y - 40.0) / map_size_px.y)
	var draw_size := map_size_px * s
	var origin := (vp - draw_size) * 0.5
	map_rect.position = origin
	map_rect.size = draw_size
	map_layer.position = origin
	map_layer.scale = Vector2(s, s)


func _update_player_marker() -> void:
	if _player == null or not is_instance_valid(_player):
		_player = get_node_or_null(player_path) as Node3D
	if _player == null:
		player_marker.visible = false
		return
	player_marker.visible = true
	var gp := _player.global_position
	player_marker.position = world_to_map_px(gp.x, gp.z)
	# Kierunek patrzenia: -Z bazy gracza w płaszczyźnie mapy.
	var fwd := -_player.global_transform.basis.z
	player_marker.rotation = atan2(fwd.x, -fwd.z)
