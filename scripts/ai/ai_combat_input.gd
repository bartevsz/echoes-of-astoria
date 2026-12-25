class_name AiCombatInput
extends CombatInput

## Wirtualne przyciski przeciwnika AI. Mózg AI ustawia je na początku klatki fizyki,
## a PlayerController i MeleeWeaponController czytają je tak samo jak klawiaturę gracza.

var move: Vector2 = Vector2.ZERO
var _held: Dictionary = {}
var _just: Dictionary = {}


## Czyści „wciśnięcia w tej klatce” (wołane przez mózg AI przed decyzją).
func begin_frame() -> void:
	_just.clear()


func press(action: StringName) -> void:
	if not _held.has(action):
		_just[action] = true
	_held[action] = true


## Pojedyncze naciśnięcie (bez trzymania), np. lekki atak.
func tap(action: StringName) -> void:
	_just[action] = true
	_held.erase(action)


func release(action: StringName) -> void:
	_held.erase(action)


func release_all() -> void:
	_held.clear()
	_just.clear()
	move = Vector2.ZERO


func get_move_vector() -> Vector2:
	return move.limit_length(1.0)


func is_pressed(action: StringName) -> bool:
	return _held.has(action)


func just_pressed(action: StringName) -> bool:
	return _just.has(action)
