class_name VillageNpcs
extends Node3D

## Mieszkańcy osad: NPC (model grywalnej postaci, NpcActor) na placach miast i miasteczek M-xx
## oraz w istniejących wioskach z karty (POI typu village). Zachowania codzienne: spacer, rozmowa,
## siedzenie, praca, pochodnia, rzadko sparing — bez czarów i tańca (magia poza zakresem etapu 1).
## Tylko osady w zasięgu `active_distance` od gracza są widoczne i animowane (oszczędność CPU).

const MODEL_PATH := "res://assets/models/character_rig_clips.glb"
## Wagi jak NpcActor.Behavior: WANDER, TALK, SIT, WORK, DANCE, TORCH, SPAR, SPELL, CROUCH.
const VILLAGE_WEIGHTS: Array = [30, 26, 12, 20, 0, 6, 3, 0, 0]
## Promień placu, po którym chodzą NPC [m] — zgodny z placem w WorldDressing._build_town (9 / 6 m) + zapas.
const SQUARE_RADIUS := {"city": 11.0, "town": 8.0, "village": 7.0}
const WELL_RADIUS: float = 1.8
const FOOT_SPREAD: float = 0.22
const FOOT_SAMPLES: Array[Vector2] = [Vector2.ZERO, Vector2(FOOT_SPREAD, 0.0), Vector2(-FOOT_SPREAD, 0.0), Vector2(0.0, FOOT_SPREAD), Vector2(0.0, -FOOT_SPREAD)]
## Minimalny prześwit stóp nad siatką terenu [m] (LOD Terrain3D lekko faluje z odległością).
const FOOT_CLEARANCE: float = 0.02

## TODO(blocker: B18): liczba mieszkańców na osadę (do ustalenia z projektem świata).
@export var npc_per_city: int = 10
@export var npc_per_town: int = 6
@export var npc_per_village: int = 4
@export var active_distance: float = 140.0
@export var include_poi_villages: bool = true

var settlements: Array[Node3D] = []
var actors: Array[NpcActor] = []
var tracked_camera: Node3D = null

var _terrain: TerraIncognitaTerrain = null
var _model: PackedScene = null
var _active: Dictionary = {}  # Node3D -> bool


func build(terrain: TerraIncognitaTerrain) -> void:
	_terrain = terrain
	if terrain == null or terrain.data == null:
		return
	_model = load(MODEL_PATH) as PackedScene
	var seed_value := 1
	for loc: Dictionary in terrain.data.locations:
		if String(loc.get("type", "")) != "town":
			continue
		var size := String(loc.get("size", "town"))
		var count := npc_per_city if size == "city" else npc_per_town
		_add_settlement(String(loc.get("code", "M")), terrain.data.location_world_position(loc), size, count, seed_value)
		seed_value += 101
	if include_poi_villages:
		for poi: Dictionary in terrain.data.poi_list:
			if String(poi.get("type", "")) != "village":
				continue
			_add_settlement(String(poi.get("id", "wioska")), terrain.data.poi_world_position(poi), "village", npc_per_village, seed_value)
			seed_value += 101


func _add_settlement(id: String, center: Vector3, size: String, count: int, seed_value: int) -> void:
	var node := Node3D.new()
	node.name = "Osada_%s" % id.replace("-", "_")
	node.position = center
	node.set_meta("settlement_id", id)
	add_child(node)
	settlements.append(node)
	var radius: float = SQUARE_RADIUS.get(size, 7.0)
	for i in count:
		var a := NpcActor.new()
		a.name = "Npc%02d" % i
		a.behavior_weights = VILLAGE_WEIGHTS
		a.avoid_center_radius = WELL_RADIUS
		a.ground_height = _height_at
		a.footsteps_enabled = true
		node.add_child(a)
		a.setup(_model, seed_value + i * 31, radius)
		var ang := float(i) / float(maxi(count, 1)) * TAU + float(seed_value % 7)
		var r := lerpf(WELL_RADIUS + 0.5, radius, 0.35 + 0.6 * fmod(float(i) * 0.618, 1.0))
		a.position = Vector3(cos(ang) * r, 0.0, sin(ang) * r)
		a.snap_to_ground()
		actors.append(a)
	_set_active(node, false)


## Wysokość gruntu pod stopami: z siatki Terrain3D (to, co faktycznie widać), a na zboczu najwyższy z punktów
## pod obiema stopami (±FOOT_SPREAD), żeby żadna stopa nie wchodziła w podłoże.
func _height_at(x: float, z: float) -> float:
	if _terrain == null:
		return 0.0
	var best := -INF
	for off: Vector2 in FOOT_SAMPLES:
		best = maxf(best, _surface_height(x + off.x, z + off.y))
	return best + FOOT_CLEARANCE


func _surface_height(x: float, z: float) -> float:
	var t3d := _terrain.terrain3d
	if t3d != null:
		var d: Object = t3d.get("data")
		if d != null:
			var h: float = d.call("get_height", Vector3(x, 0.0, z))
			if not is_nan(h):
				return h
	return _terrain.get_height_at(x, z)


func _set_active(node: Node3D, on: bool) -> void:
	if bool(_active.get(node, not on)) == on:
		return
	_active[node] = on
	node.visible = on
	for c in node.get_children():
		var a := c as NpcActor
		if a != null and a.anim != null:
			a.anim.active = on


func is_settlement_active(node: Node3D) -> bool:
	return bool(_active.get(node, false))


func _process(delta: float) -> void:
	var cam := tracked_camera
	if cam == null:
		var vp_cam := get_viewport().get_camera_3d()
		cam = vp_cam
	var cam_pos := cam.global_position if cam != null else Vector3.INF
	for node in settlements:
		var on := cam != null and Vector2(node.global_position.x - cam_pos.x, node.global_position.z - cam_pos.z).length() < active_distance
		_set_active(node, on)
		if not on:
			continue
		for c in node.get_children():
			(c as NpcActor).tick(delta, cam_pos)
