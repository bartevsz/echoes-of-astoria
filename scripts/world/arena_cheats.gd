class_name ArenaCheats
extends RefCounted

## Dzialania „kodow” areny treningowej na graczu: wylacznie prawdziwe API progresji (CharacterProgression)
## i gracza (PlayerController), zadnych podmienionych liczb. Zwracaja true, gdy cos sie zmienilo.
## Przeliczenie HP / kondycji robi PlayerController._apply_progression (sygnal CharacterProgression.changed).


static func attribute_order() -> Array[StringName]:
	return CharacterProgression.ALL_ATTRIBUTES


## Dodaje `amount` punktow do atrybutu: przyznaje punkty nauki i wydaje je przez allocate_attribute (limit 70).
static func add_attribute(player: PlayerController, attr: StringName, amount: int) -> bool:
	var prog := player.progression
	if prog == null or amount <= 0 or not prog.has_attribute(attr):
		return false
	var room := CharacterProgression.ability_max() - prog.get_attribute(attr)
	var n := mini(amount, room)
	if n <= 0:
		return false
	var before_pool := prog.unspent_points
	prog.unspent_points += n
	if not prog.allocate_attribute(attr, n):
		prog.unspent_points = before_pool
		return false
	return true


static func add_learning_points(player: PlayerController, amount: int) -> bool:
	if amount <= 0:
		return false
	player.progression.unspent_points += amount
	player.progression.changed.emit()
	return true


static func add_perk_points(player: PlayerController, amount: int) -> bool:
	if amount <= 0:
		return false
	player.progression.perk_points += amount
	player.progression.changed.emit()
	return true


## Awans o `levels` poziomow (przez CharacterProgression.level_up: punkty nauki i perkow jak za zwykly awans).
static func level_up(player: PlayerController, levels: int) -> bool:
	var prog := player.progression
	var n := mini(levels, CharacterProgression.max_character_level() - prog.level)
	if n <= 0:
		return false
	return prog.level_up(n)


## Postac od nowa: poziom 1, atrybuty startowe, brak punktow i perkow.
static func reset_character(player: PlayerController) -> bool:
	player.progression.reset()
	player.current_hp = player.max_hp
	player.hp_changed.emit(player.current_hp, player.max_hp)
	player.stamina.reset()
	return true


static func heal_full(player: PlayerController) -> bool:
	if player.is_dead:
		player.revive()
	player.current_hp = player.max_hp
	player.stamina.reset()
	player.hp_changed.emit(player.current_hp, player.max_hp)
	player.stamina_changed.emit(player.stamina.current, player.stamina.max_stamina)
	return true


static func toggle_god_mode(player: PlayerController) -> bool:
	player.god_mode = not player.god_mode
	return true
