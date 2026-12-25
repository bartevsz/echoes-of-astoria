class_name CombatInput
extends RefCounted

## Źródło wejścia postaci dla PlayerController i MeleeWeaponController.
## Gracz czyta InputMap (ta klasa), przeciwnik AI wciska „wirtualne przyciski” (AiCombatInput),
## dzięki czemu obaj używają dokładnie tego samego kodu ruchu, uników i walki.


## Licznik otwartych okien UI, które przejmują wejście gracza (okno postaci, handel, dialog).
## Gdy > 0, gracz nie porusza się ani nie walczy; AiCombatInput nadpisuje metody i go nie widzi.
static var ui_block_count: int = 0


static func push_ui_block() -> void:
	ui_block_count += 1


static func pop_ui_block() -> void:
	ui_block_count = maxi(0, ui_block_count - 1)


static func is_ui_blocked() -> bool:
	return ui_block_count > 0


## Wektor ruchu jak Input.get_vector: x = prawo, y = tył (przód = -1).
func get_move_vector() -> Vector2:
	if ui_block_count > 0:
		return Vector2.ZERO
	return Input.get_vector("move_left", "move_right", "move_forward", "move_backward")


func is_pressed(action: StringName) -> bool:
	if ui_block_count > 0:
		return false
	return InputMap.has_action(action) and Input.is_action_pressed(action)


func just_pressed(action: StringName) -> bool:
	if ui_block_count > 0:
		return false
	return InputMap.has_action(action) and Input.is_action_just_pressed(action)
