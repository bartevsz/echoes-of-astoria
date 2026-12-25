extends Node3D

## Śmigła wiatraka: powolny obrót wokół własnej osi Z (tylko w grze).

@export var degrees_per_second: float = 14.0


func _process(delta: float) -> void:
	rotate_object_local(Vector3.BACK, deg_to_rad(degrees_per_second) * delta)
