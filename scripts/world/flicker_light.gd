@tool
class_name FlickerLight
extends OmniLight3D

## Migoczace swiatlo pochodni / paleniska. Dziala tylko w grze (w edytorze swiatlo ma stala moc bazowa).
## `base_energy` i `flicker` mozna zmieniac w inspektorze; `phase` rozsynchronizowuje sasiednie swiatla.

@export var base_energy: float = 3.0
@export_range(0.0, 1.0) var flicker: float = 0.3
@export var speed: float = 7.0
@export var phase: float = 0.0

var _t: float = 0.0


func _ready() -> void:
	light_energy = base_energy
	set_process(not Engine.is_editor_hint())
	_t = phase


func _process(delta: float) -> void:
	_t += delta * speed
	var n := sin(_t) * 0.5 + sin(_t * 2.31 + phase * 1.7) * 0.3 + sin(_t * 5.17 + phase) * 0.2
	light_energy = base_energy * (1.0 + flicker * n * 0.6)
