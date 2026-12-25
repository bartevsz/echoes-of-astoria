@tool
class_name EnemySpawns
extends Node3D

## Korzeń rozmieszczenia przeciwników (węzeł Wrogowie w world_map.tscn). Źródłem prawdy są markery w scenie;
## data/world/enemy_markers.json to ich eksport dla testów (przycisk export_json albo
## scripts/tools/export_enemy_markers.gd). Ustawienia reżysera dla świata: data/world/enemy_spawns.json.

const MARKERS_PATH := "res://data/world/enemy_markers.json"
const SETTINGS_PATH := "res://data/world/enemy_spawns.json"

## Plik eksportu; zamek ma własny węzeł Zaloga i własny plik, żeby nie nadpisać znaczników mapy.
@export_file("*.json") var markers_path: String = MARKERS_PATH
## Przycisk: zapisz markery do markers_path.
@export var export_json: bool = false:
	set(v):
		if v and Engine.is_editor_hint() and is_inside_tree():
			print("EnemySpawns: eksport %s -> %s" % [markers_path, error_string(save_json())])
## Przycisk: ustaw wysokość markerów i punktów patrolu na gruncie Terrain3D (bez zmiany x, z).
@export var snap_to_ground: bool = false:
	set(v):
		if v and Engine.is_editor_hint() and is_inside_tree():
			print("EnemySpawns: dosunięto do gruntu %d węzłów" % _snap())


static func world_settings() -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SETTINGS_PATH))
	return parsed if parsed is Dictionary else {}


func groups() -> Array[EnemyGroup]:
	var out: Array[EnemyGroup] = []
	for c in get_children():
		if c is EnemyGroup:
			out.append(c)
	return out


static func _v(p: Vector3) -> Array:
	return [snappedf(p.x, 0.001), snappedf(p.y, 0.001), snappedf(p.z, 0.001)]


## Zawartość markerów w postaci eksportowanej do JSON.
func to_data() -> Dictionary:
	var list: Array = []
	for g in groups():
		var patrol: Array = []
		for p in g.patrol_nodes():
			patrol.append(_v(EnemyGroup.scene_transform(p).origin))
		var members: Array = []
		for m in g.markers():
			var xf := EnemyGroup.scene_transform(m)
			members.append({
				"name": String(m.name), "class": m.enemy_class, "level": m.level, "weapon": String(m.resolved_weapon()),
				"template": g.template if m.template == "grupa" else m.template, "wave": m.wave,
				"pos": _v(xf.origin), "yaw": snappedf(xf.basis.get_euler().y, 0.001),
			})
		var entry := {"name": String(g.name), "template": g.template, "level": g.level, "band": [g.level_min, g.level_max], "patrol": patrol, "markers": members}
		if g.trigger() != null:
			entry["trigger"] = {"pos": _v(EnemyGroup.scene_transform(g.trigger()).origin), "radius": g.trigger_radius()}
		list.append(entry)
	return {"note": "Eksport węzła Wrogowie z scenes/world/world_map.tscn — nie edytować ręcznie.", "groups": list}


func save_json(path: String = markers_path) -> Error:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(to_data(), "  ", false) + "\n")
	f.close()
	return OK


func _snap() -> int:
	var root := get_parent()
	var t3d := root.get_node_or_null("Terrain/Terrain3D") if root != null else null
	if t3d == null:
		push_warning("EnemySpawns: brak Terrain/Terrain3D")
		return 0
	var data: Object = t3d.get("data")
	var n := 0
	for g in groups():
		var nodes: Array[Node3D] = []
		nodes.append_array(g.markers())
		nodes.append_array(g.patrol_nodes())
		for node in nodes:
			var p := node.global_position
			var h := float(data.call("get_height", p))
			if not is_nan(h):
				node.global_position = Vector3(p.x, h, p.z)
				n += 1
	return n
