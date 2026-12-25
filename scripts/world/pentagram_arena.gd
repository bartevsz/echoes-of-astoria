@tool
class_name PentagramArena
extends Node3D

## Arena-pentagram: 5 sal treningowych w wierzcholkach gwiazdy, 5 drog-cieciw i pusty hub na zlecenia w srodku.
## Cala geometria (drogi, hub, sciany, sale, rekwizyty, swiatla, tablice z przyciskami, punkty wrogow) to ZAPISANE wezly
## w scenie pod wezlem `Geometria` — edytowalne w edytorze. Skrypt dodaje tylko logike gry:
## gracz (spawn w hubie), rezyser wrogow bez losowych spawnow (rezyser dziala tylko na zadanie sal), przyciski „kodow”
## na tablicach (ArenaCheats -> CharacterProgression / PlayerController) i funkcje wrogow dla sal (PentagramRoom).
## Edytor (reguly §14): przycisk `generuj_geometrie` + zaznaczenie `potwierdzam_nadpisanie` czyscza `Geometria` i buduja ja od nowa
## z ustawionym `owner` (Twoje reczne zmiany w `Geometria` zostana nadpisane — wlasne dodatki trzymaj w wezle `Dodatki`).

signal message(text: String)

const LAYER_INTERACT: int = 1 << 7
const GEN_NAME := "Geometria"
const NO_GROUND: float = -50.0
const ENEMY_LEVEL_MIN: int = 1
const ENEMY_LEVEL_MAX: int = 30

@export var generuj_geometrie: bool = false:
	set(value):
		if value and Engine.is_editor_hint() and is_inside_tree():
			_editor_generate.call_deferred()
## Zabezpieczenie: bez zaznaczenia przycisk nic nie robi (nadpisalby Twoje zmiany w `Geometria`).
@export var potwierdzam_nadpisanie: bool = false
@export var interact_range: float = 3.6

var player: PlayerController = null
var director: EnemyDirector = null
var hud: ArenaHud = null
var rooms: Array[PentagramRoom] = []
var last_message: String = ""
var spawn_marker: Marker3D = null

var _monsters: Node3D = null
var _row_labels: Array[Label3D] = []
var _buttons: Array[StaticBody3D] = []
var _looked: StaticBody3D = null
var _label_t: float = 0.0
var _mats: Dictionary = {}
var _ready_done: bool = false
const LightingRig := preload("res://scripts/world/lighting_rig.gd")


# --- cykl zycia -----------------------------------------------------------------------------------------

func _ready() -> void:
	if Engine.is_editor_hint():
		return
	setup()
	LightingRig.apply_arena(self)
	preload("res://scripts/world/perf_prewarm.gd").outfits()


## Podpina gracza, rezysera i sale (wolane z _ready; testy moga wolac recznie po zmianie wezlow).
func setup() -> void:
	if _ready_done:
		return
	_ready_done = true
	player = get_node_or_null("Player") as PlayerController
	director = get_node_or_null("Enemies") as EnemyDirector
	_monsters = get_node_or_null("Monsters") as Node3D
	spawn_marker = get_node_or_null(GEN_NAME + "/Hub/PlayerSpawn") as Marker3D
	rooms.clear()
	_row_labels.clear()
	_buttons.clear()
	var geo := get_node_or_null(GEN_NAME)
	if geo != null:
		_collect(geo)
	for r in rooms:
		r.bind(self)
	hud = ArenaHud.new()
	add_child(hud)
	if director != null:
		director.height_fn = ground_height
		director.respawn_player = place_player_at_spawn
		director.build(null, player)
	if player != null:
		place_player_at_spawn()
		if not player.interact_requested.is_connected(_on_interact):
			player.interact_requested.connect(_on_interact)
		if director != null and player.fpp_camera != null and player.fpp_camera.camera != null:
			director.tracked_camera = player.fpp_camera.camera


func _collect(n: Node) -> void:
	if n is PentagramRoom:
		rooms.append(n)
	elif n is Label3D and n.has_meta(&"row"):
		_row_labels.append(n)
	elif n is StaticBody3D and n.has_meta(&"arena_action"):
		_buttons.append(n)
	for c in n.get_children():
		_collect(c)


func monster_parent() -> Node3D:
	return _monsters if _monsters != null else self


func place_player_at_spawn() -> void:
	if player == null:
		return
	var pos := Vector3(0.0, 0.1, 0.0)
	var yaw := 0.0
	if spawn_marker != null:
		pos = spawn_marker.global_position + Vector3(0.0, 0.1, 0.0)
		yaw = spawn_marker.global_rotation.y
	player.global_position = pos
	player.velocity = Vector3.ZERO
	player.rotation.y = yaw
	if player.fpp_camera != null:
		player.fpp_camera.pitch = 0.0
		player.fpp_camera.rotation.x = 0.0


## Wysokosc podlogi pod (x, z) dla nawigacji i rezysera (promien w dol; poza obszarem chodzonym NO_GROUND).
func ground_height(x: float, z: float) -> float:
	if not is_inside_tree():
		return 0.0
	var q := PhysicsRayQueryParameters3D.create(Vector3(x, 0.6, z), Vector3(x, -3.0, z), 1)
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return NO_GROUND
	return (hit["position"] as Vector3).y


func room_by_name(node_name: String) -> PentagramRoom:
	for r in rooms:
		if r.name == node_name:
			return r
	return null


## Sala, w ktorej stoi gracz (albo null w hubie / na drodze).
func current_room() -> PentagramRoom:
	if player == null:
		return null
	var i := PentagramLayout.room_at(Vector2(player.global_position.x, player.global_position.z))
	if i < 0:
		return null
	for r in rooms:
		if r.room_index == i:
			return r
	return null


func alive_total() -> int:
	var n := 0
	for r in rooms:
		n += r.alive_count()
	return n


# --- edytor: generowanie geometrii ----------------------------------------------------------------------

func _editor_generate() -> void:
	generuj_geometrie = false
	if not potwierdzam_nadpisanie:
		push_warning("PentagramArena: zaznacz „Potwierdzam nadpisanie”, aby wygenerowac geometrie od nowa (nadpisze wezel Geometria).")
		return
	var root := get_tree().edited_scene_root if get_tree() != null else null
	var stats := generate_geometry(root if root != null else self)
	potwierdzam_nadpisanie = false
	print("PentagramArena: wygenerowano geometrie %s — zapisz scene (Ctrl+S)" % str(stats))


## Czysci `Geometria` i buduje ja od nowa; kazdy wezel dostaje `owner_root` jako owner (widoczne w drzewie sceny).
func generate_geometry(owner_root: Node) -> Dictionary:
	var old := get_node_or_null(GEN_NAME)
	if old != null:
		remove_child(old)
		old.free()
	var geo := Node3D.new()
	geo.name = GEN_NAME
	add_child(geo)
	move_child(geo, 0)
	geo.owner = owner_root
	var builder := PentagramBuilder.new()
	return builder.build(geo, owner_root)


# --- przyciski i tablice ----------------------------------------------------------------------------------

func _glow_mat(col: Color, energy: float) -> StandardMaterial3D:
	var key := "%s_%s" % [col.to_html(), energy]
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = energy
	m.roughness = 0.4
	_mats[key] = m
	return m


func _player_camera() -> Camera3D:
	if player != null and player.fpp_camera != null and player.fpp_camera.camera != null and player.fpp_camera.camera.is_inside_tree():
		return player.fpp_camera.camera
	return null


func _look_ray() -> Array:
	var origin := Vector3.ZERO
	var dir := Vector3.FORWARD
	var cam := _player_camera()
	if cam != null:
		origin = cam.global_position
		dir = -cam.global_basis.z
	elif player != null:
		origin = player.global_position + Vector3(0.0, 1.5, 0.0)
		dir = -player.global_basis.z
	return [origin, dir]


## Przycisk, na ktory patrzy promien (origin, dir), w zasiegu interact_range; null, gdy nic.
func pick_interactable(origin: Vector3, dir: Vector3) -> StaticBody3D:
	if not is_inside_tree():
		return null
	var q := PhysicsRayQueryParameters3D.create(origin, origin + dir.normalized() * interact_range, LAYER_INTERACT)
	q.collide_with_areas = false
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return null
	var c := hit.get("collider") as StaticBody3D
	return c if c != null and c.has_meta(&"arena_action") else null


func buttons() -> Array[StaticBody3D]:
	return _buttons


func find_button(action: StringName, arg: Variant, room_name: String = "") -> StaticBody3D:
	for b in _buttons:
		if StringName(b.get_meta(&"arena_action")) == action and str(b.get_meta(&"arena_arg", 0)) == str(arg if arg != null else 0) \
				and String(b.get_meta(&"arena_room", "")) == room_name:
			return b
	return null


func _on_interact() -> void:
	if player == null or player.is_dead:
		return
	var r := _look_ray()
	var body := pick_interactable(r[0], r[1])
	if body != null:
		press_button(body)


func press_button(body: StaticBody3D) -> bool:
	return press(StringName(body.get_meta(&"arena_action")), body.get_meta(&"arena_arg", 0), String(body.get_meta(&"arena_room", "")))


## Wykonuje akcje przycisku (ta sama sciezka co F). Zwraca true, gdy cos sie zmienilo.
func press(action: StringName, arg: Variant = null, room_name: String = "") -> bool:
	if player == null:
		return false
	var ok := false
	var msg := ""
	var room := room_by_name(room_name) if not room_name.is_empty() else null
	match action:
		&"attr":
			var attr: StringName = (arg as Array)[0]
			var n: int = (arg as Array)[1]
			ok = ArenaCheats.add_attribute(player, attr, n)
			msg = "%s +%d (teraz %d)" % [CharacterProgression.ability_name(attr), n, player.progression.get_attribute(attr)] if ok else "%s: limit %d" % [CharacterProgression.ability_name(attr), CharacterProgression.ability_max()]
		&"learn":
			ok = ArenaCheats.add_learning_points(player, int(arg))
			msg = "Punkty nauki: %d" % player.progression.unspent_points
		&"perk":
			ok = ArenaCheats.add_perk_points(player, int(arg))
			msg = "Punkty perkow: %d" % player.progression.perk_points
		&"level":
			ok = ArenaCheats.level_up(player, int(arg))
			msg = "Poziom %d" % player.progression.level if ok else "Maksymalny poziom (%d)" % CharacterProgression.max_character_level()
		&"reset":
			ok = ArenaCheats.reset_character(player)
			msg = "Postac zresetowana do poziomu 1"
		&"heal":
			ok = ArenaCheats.heal_full(player)
			msg = "HP i kondycja pelne"
		&"god":
			ok = ArenaCheats.toggle_god_mode(player)
			msg = "Niesmiertelnosc: %s" % ("wlaczona" if player.god_mode else "wylaczona")
		&"room_level":
			if room != null:
				var nl := clampi(room.enemy_level + int(arg), ENEMY_LEVEL_MIN, ENEMY_LEVEL_MAX)
				ok = nl != room.enemy_level
				room.set_level(nl)
				if ok and room.populated:
					room.spawn_wave()
				msg = "%s: poziom wrogow %d" % [room.room_title, room.enemy_level]
		&"room_respawn":
			if room != null:
				ok = room.spawn_wave() > 0
				msg = "%s: wrogowie odnowieni (poz. %d)" % [room.room_title, room.enemy_level]
		&"room_auto":
			if room != null:
				room.auto_respawn = not room.auto_respawn
				ok = true
				msg = "%s: auto-odnawianie %s" % [room.room_title, "wlaczone" if room.auto_respawn else "wylaczone"]
		&"room_clear":
			if room != null:
				var removed := room.clear()
				# po reczym usunieciu sala nie wraca sama, dopoki gracz nie odejdzie i nie wroci
				room.populated = true
				ok = true
				msg = "%s: usunieto wrogow: %d" % [room.room_title, removed]
		&"room_carcass":
			if room != null:
				ok = room.drop_carcass() != null
				msg = "Padlina w sali: %s" % room.room_title
		&"all_level":
			var changed := false
			for r in rooms:
				var nl := clampi(r.enemy_level + int(arg), ENEMY_LEVEL_MIN, ENEMY_LEVEL_MAX)
				if nl != r.enemy_level:
					changed = true
					r.set_level(nl)
					if r.populated:
						r.spawn_wave()
			ok = changed
			msg = "Poziom wrogow we wszystkich salach: %d" % (rooms[0].enemy_level if not rooms.is_empty() else 0)
		&"all_respawn":
			for r in rooms:
				if r.populated:
					r.spawn_wave()
			ok = true
			msg = "Odnowiono wrogow w aktywnych salach"
		&"all_clear":
			var total := 0
			for r in rooms:
				total += r.clear()
				r.populated = true
			ok = true
			msg = "Usunieto wrogow: %d" % total
	last_message = msg
	message.emit(msg)
	if hud != null and not msg.is_empty():
		hud.toast(msg)
	_label_t = 0.0
	return ok


# --- petla ------------------------------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint() or player == null or not _ready_done:
		return
	var ppos := player.global_position
	for r in rooms:
		r.tick(delta, ppos)
	var r2 := _look_ray()
	var body := pick_interactable(r2[0], r2[1])
	if body != _looked:
		_set_highlight(_looked, false)
		_looked = body
		_set_highlight(_looked, true)
	if hud != null:
		hud.set_prompt("F - %s" % String(_looked.get_meta(&"arena_label", "")) if _looked != null else "")
	_label_t -= delta
	if _label_t <= 0.0:
		_label_t = 0.2
		_refresh_texts()


func _set_highlight(body: StaticBody3D, on: bool) -> void:
	if body == null or not is_instance_valid(body):
		return
	var mi := body.get_node_or_null("Bryla") as MeshInstance3D
	if mi != null:
		mi.material_override = _glow_mat(Color(1.0, 0.85, 0.3), 2.6) if on else _glow_mat(Color(0.25, 0.4, 0.95), 1.1)


func row_text(key: String, room_name: String) -> String:
	if player == null:
		return ""
	var room := room_by_name(room_name) if not room_name.is_empty() else null
	if key.begins_with("attr:"):
		var attr := StringName(key.substr(5))
		return "%s: %d" % [CharacterProgression.ability_name(attr), player.progression.get_attribute(attr)]
	match key:
		"learn":
			return "Punkty nauki: %d" % player.progression.unspent_points
		"perk":
			return "Punkty perkow: %d" % player.progression.perk_points
		"level":
			return "Poziom: %d" % player.progression.level
		"god":
			return "Niesmiertelnosc: %s" % ("TAK" if player.god_mode else "NIE")
		"hp":
			return "HP %d/%d" % [int(player.current_hp), int(player.max_hp)]
		"all_level":
			return "Poziom wrogow (wszystkie sale): %d" % (rooms[0].enemy_level if not rooms.is_empty() else 0)
		"all_alive":
			return "Wrogowie: %d zywych" % alive_total()
		"room_level":
			return "Poziom wrogow: %d" % room.enemy_level if room != null else ""
		"room_alive":
			return "Zywych: %d / %d" % [room.alive_count(), room.slot_count()] if room != null else ""
		"room_auto":
			return "Auto-odnawianie (%d s): %s" % [int(room.respawn_sec), "TAK" if room.auto_respawn else "NIE"] if room != null else ""
	return ""


func _refresh_texts() -> void:
	for l in _row_labels:
		if not is_instance_valid(l):
			continue
		var t := row_text(String(l.get_meta(&"row")), String(l.get_meta(&"arena_room", "")))
		if not t.is_empty():
			l.text = t
	if hud == null or player == null:
		return
	var p := player.progression
	var cr := current_room()
	var where := cr.room_title if cr != null else ("Hub (zlecenia)" if PentagramLayout.in_hub(Vector2(player.global_position.x, player.global_position.z)) else "Droga")
	var attrs := PackedStringArray()
	for a in ArenaCheats.attribute_order():
		attrs.append("%s %d" % [CharacterProgression.ability_name(a), p.get_attribute(a)])
	var line_room := ""
	if cr != null:
		line_room = "\nSala: poz. wrogow %d, zywych %d / %d" % [cr.enemy_level, cr.alive_count(), cr.slot_count()]
	hud.set_status("ARENA PENTAGRAM: %s\nPoziom %d   XP %d/%d   Punkty nauki %d   Perki %d\nHP %d/%d   Kondycja %d/%d%s\n%s%s" % [
		where, p.level, int(p.xp), int(p.xp_to_next()), p.unspent_points, p.perk_points,
		int(player.current_hp), int(player.max_hp), int(player.stamina.current), int(player.stamina.max_stamina),
		"   [NIESMIERTELNY]" if player.god_mode else "", "  ".join(attrs), line_room], true)
