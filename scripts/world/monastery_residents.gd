@tool
class_name MonasteryResidents
extends Node3D

## Mieszkańcy klasztoru Ala Sol (węzeł Mieszkancy w world_map.tscn). Źródłem prawdy są markery NpcMarker;
## w grze każdy dostaje MonasteryNpc (zachowania NpcActor). Jak w VillageNpcs: poza `active_distance`
## od kamery postać jest ukryta i nieanimowana. Postacie nie mają kolizji i nie należą do grup "player" /
## "enemies", więc nie blokują drogi i przeciwnicy ich nie widzą jako celu.
## TODO(blocker: B105): wrogie grupy strzegą bramy klasztoru i obu końców mostu tuż obok mieszkańców —
## fabularnie i w grze to sprzeczność; do decyzji: przenieść straże, zrobić z nich przyjazną straż klasztorną
## albo zostawić. Na razie mieszkańcy stoją co najmniej 15 m od markerów straży.

@export var active_distance: float = 140.0

var actors: Array[MonasteryNpc] = []
var tracked_camera: Node3D = null


func markers() -> Array[NpcMarker]:
	var out: Array[NpcMarker] = []
	for c in get_children():
		if c is NpcMarker:
			out.append(c as NpcMarker)
	return out


func _ready() -> void:
	if Engine.is_editor_hint():
		set_process(false)
		return
	var model := load(NpcMarker.RIG_PATH) as PackedScene
	var seed_value := 5
	for m in markers():
		actors.append(_spawn(m, model, seed_value))
		seed_value += 37
	_occupy_seats.call_deferred()


func _spawn(m: NpcMarker, model: PackedScene, seed_value: int) -> MonasteryNpc:
	var a := MonasteryNpc.new()
	a.name = "Actor_" + String(m.name)
	a.fixed_behavior = m.behavior
	a.clip_pool = Array(m.clips)
	a.position = to_local(m.global_position)
	for w in m.waypoints():
		a.path.append(to_local(w.global_position))
	var floor_y := m.global_position.y
	a.ground_height = func(_x: float, _z: float) -> float: return floor_y
	a.footsteps_enabled = true
	add_child(a)
	a.setup(model, seed_value, 1.0)
	NpcAppearance.dress(a.get_node("Rig"), m.villager, m.variant)
	var forward := global_basis.inverse() * m.global_basis.z
	a.rotation.y = atan2(forward.x, forward.z)
	return a


func actor_of(marker_name: String) -> MonasteryNpc:
	return get_node_or_null("Actor_" + marker_name) as MonasteryNpc


func _occupy_seats() -> void:
	var seats := SeatPoint.collect(get_tree())
	for m in markers():
		if m.seat.is_empty():
			continue
		for s in seats:
			if String(s.name) == m.seat:
				s.set_meta(SeatPoint.OCCUPIED_META, String(m.name))
				_sit_on(actor_of(String(m.name)), s)


## Siedzący biorą miejsce i kierunek z punktu siedzącego ławki (ławki mogą się zmienić; marker zostaje zapasem).
func _sit_on(a: MonasteryNpc, seat: Node3D) -> void:
	if a == null:
		return
	a.global_position = SeatPoint.floor_position(seat)
	var y := a.position.y
	a.ground_height = func(_x: float, _z: float) -> float: return y
	var forward := global_basis.inverse() * SeatPoint.facing(seat)
	a.rotation.y = atan2(forward.x, forward.z)


func _process(delta: float) -> void:
	var cam := tracked_camera if tracked_camera != null else get_viewport().get_camera_3d() as Node3D
	var cam_pos := cam.global_position if cam != null else Vector3.INF
	for a in actors:
		var on := cam != null and a.global_position.distance_to(cam_pos) < active_distance
		if a.visible != on:
			a.visible = on
			a.anim.active = on
		if on:
			a.tick_lod(delta, cam_pos)
