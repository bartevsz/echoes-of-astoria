@tool
class_name PentagramRoom
extends Node3D

## Sala treningowa areny-pentagramu. Geometria, rekwizyty, swiatla i punkty `Punkty/Spawn_*` sa zapisanymi wezlami sceny
## (edytowalne w edytorze); skrypt dostarcza tylko logike gry: przywolywanie wrogow na punktach, poziom, odnawianie.
## - Wrogowie pojawiaja sie, gdy gracz zbliza sie na `activate_radius` m, i znikaja po oddaleniu na `deactivate_radius` m.
## - Zabity wrog wraca na swoj punkt po `respawn_sec` s (gdy `auto_respawn`), albo od razu przyciskiem „Odnow” (spawn_wave).
## - Typy wrogow: bron humanoida (sword_1h, dagger, axe, sword_2h, crossbow — EnemyCombatant z EnemyDirector.spawn_at)
##   albo potwor (ghul, topielec — ArenaMonster z data/monsters.json). Punkty dostaja typy po kolei (cyklicznie).
## TODO(blocker: B41): poziom wroga 1..30, bo tabela HP przeciwnikow (data/hp_table.json) ma 30 poziomow; bohater ma 50.

signal wave_spawned(count: int)

const LEVEL_MIN: int = 1
const LEVEL_MAX: int = 30
const MAX_ENEMIES: int = 12

@export var room_index: int = 0
@export var room_title: String = ""
@export var enemy_types: Array[StringName] = []
@export_range(1, 30) var enemy_level: int = 1
@export var auto_respawn: bool = true
@export var respawn_sec: float = 20.0
@export var activate_radius: float = 48.0
@export var deactivate_radius: float = 80.0
## Ile padlin (cel dla ghula) laduje na podlodze przy kazdej fali.
@export var carcasses_per_wave: int = 0

var arena: PentagramArena = null
var enemies: Array[Node] = []
var populated: bool = false
var wave_counter: int = 0

var _slot_nodes: Array[Node] = []
var _slot_gone: Array[float] = []
var _carcass_nodes: Array[Node] = []
var _seed: int = 0


func bind(a: PentagramArena) -> void:
	arena = a
	_seed = 100 + room_index * 100


func spawn_points() -> Array[Marker3D]:
	var out: Array[Marker3D] = []
	var holder := get_node_or_null("Punkty")
	if holder != null:
		for c in holder.get_children():
			if c is Marker3D:
				out.append(c)
	return out


func type_for_slot(slot: int) -> StringName:
	if enemy_types.is_empty():
		return &""
	return enemy_types[slot % enemy_types.size()]


static func is_monster_type(t: StringName) -> bool:
	return not ArenaMonster.kind_config(t).is_empty()


func set_level(lvl: int) -> void:
	enemy_level = clampi(lvl, LEVEL_MIN, LEVEL_MAX)


func alive_count() -> int:
	var n := 0
	for e in enemies:
		if _owned(e) and not bool(e.get("is_dead")) and (not (e is EnemyCombatant) or (arena != null and arena.director.active.has(e))):
			n += 1
	return n


func slot_count() -> int:
	return mini(spawn_points().size(), MAX_ENEMIES)


## Kasuje obecnych wrogow i przywoluje komplet na punktach. Zwraca liczbe przywolanych.
func spawn_wave() -> int:
	clear()
	if arena == null or arena.director == null:
		return 0
	var pts := spawn_points()
	var n := mini(pts.size(), MAX_ENEMIES)
	_slot_nodes.clear()
	_slot_gone.clear()
	for k in n:
		_slot_nodes.append(null)
		_slot_gone.append(0.0)
	var spawned := 0
	for k in n:
		var e := _spawn_slot(k, pts[k])
		_slot_nodes[k] = e
		if e != null:
			spawned += 1
	_drop_carcasses()
	populated = true
	wave_counter += 1
	wave_spawned.emit(spawned)
	return spawned


func _spawn_slot(slot: int, marker: Marker3D) -> Node:
	var t := type_for_slot(slot)
	if t == &"" or arena == null:
		return null
	var pos := marker.global_position
	var fwd := -marker.global_basis.z
	var yaw := atan2(-fwd.x, -fwd.z)
	_seed += 1
	var lvl := clampi(enemy_level, LEVEL_MIN, LEVEL_MAX)
	var e: Node = null
	if is_monster_type(t):
		e = ArenaMonster.spawn(arena.monster_parent(), t, pos, yaw, lvl, _seed)
	else:
		var h := arena.director.spawn_at(pos, yaw, t, lvl, _seed, 0.0)
		if h.is_in_group(ArenaMonster.GROUP_CORPSE):
			h.remove_from_group(ArenaMonster.GROUP_CORPSE)
		if not h.has_meta(&"arena_corpse_hook"):
			h.set_meta(&"arena_corpse_hook", true)
			h.died.connect(func() -> void:
				if is_instance_valid(h) and h.is_dead:
					h.add_to_group(ArenaMonster.GROUP_CORPSE))
		e = h
	if e != null:
		e.set_meta(&"pentagram_room", self)
		enemies.append(e)
	return e


## Czy wrog (po zwolnieniu przez rezysera mogl trafic do puli i do innej sali) nadal nalezy do tej sali.
func _owned(e: Variant) -> bool:
	# Variant: trup potwora zwolniony przez consume() (zjedzony albo po corpse_sec) zostaje na liscie jako freed.
	return is_instance_valid(e) and (e as Node).get_meta(&"pentagram_room", null) == self


func _drop_carcasses() -> void:
	for c in _carcass_nodes:
		if is_instance_valid(c):
			c.call("consume")
	_carcass_nodes.clear()
	if carcasses_per_wave <= 0 or arena == null:
		return
	for k in carcasses_per_wave:
		var c := drop_carcass(k)
		if c != null:
			_carcass_nodes.append(c)


## Rzuca padline (cel ataku zeru ghula) na srodek sali.
func drop_carcass(k: int = 0) -> Node3D:
	if arena == null:
		return null
	var c := ArenaCarcass.new()
	c.name = "Padlina"
	arena.add_child(c)
	var ang := float(k + wave_counter) * 2.1 + 0.7
	c.global_position = global_transform * Vector3(cos(ang) * 4.5, 0.0, sin(ang) * 4.5 - 1.5)
	return c


## Usuwa wszystkich wrogow tej sali (zywych i martwych) oraz padliny. Zwraca liczbe usunietych wrogow.
func clear() -> int:
	var n := 0
	for e in enemies:
		if not _owned(e):
			continue
		n += 1
		_release_enemy(e)
	enemies.clear()
	_slot_nodes.clear()
	_slot_gone.clear()
	for c in _carcass_nodes:
		if is_instance_valid(c):
			c.call("consume")
	_carcass_nodes.clear()
	populated = false
	return n


func _release_enemy(e: Node) -> void:
	e.remove_meta(&"pentagram_room")
	if e is ArenaMonster:
		(e as ArenaMonster).consume()
	elif e is EnemyCombatant and arena != null and arena.director != null and arena.director.active.has(e):
		if e.is_in_group(ArenaMonster.GROUP_CORPSE):
			e.remove_from_group(ArenaMonster.GROUP_CORPSE)
		arena.director._release(e)
	elif e is Node:
		(e as Node).queue_free()


## Wolane co klatke fizyki przez PentagramArena: aktywacja zalezna od odleglosci gracza i odnawianie poleglych.
func tick(delta: float, player_pos: Vector3) -> void:
	if arena == null or arena.director == null:
		return
	var d := Vector2(player_pos.x - global_position.x, player_pos.z - global_position.z).length()
	if not populated:
		if d <= activate_radius:
			spawn_wave()
		return
	if d >= deactivate_radius:
		clear()
		return
	if not auto_respawn:
		return
	var pts := spawn_points()
	for k in _slot_nodes.size():
		var e: Node = _slot_nodes[k] if is_instance_valid(_slot_nodes[k]) else null
		var gone := e == null or not _owned(e) or bool(e.get("is_dead")) or (e is EnemyCombatant and not arena.director.active.has(e))
		if not gone:
			_slot_gone[k] = 0.0
			continue
		_slot_gone[k] += delta
		if _slot_gone[k] >= respawn_sec and k < pts.size():
			if e != null and _owned(e):
				_release_enemy(e)
			enemies.erase(e)
			_slot_nodes[k] = _spawn_slot(k, pts[k])
			_slot_gone[k] = 0.0
