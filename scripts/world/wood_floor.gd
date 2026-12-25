extends Node3D

## Drewniana nawierzchnia (np. mostek): kroki w obrysie `zone` (układ rodzica) brzmią jak po deskach.

@export var zone: AABB


func _enter_tree() -> void:
	WorldSFX.add_wood_zone(self)


func _exit_tree() -> void:
	WorldSFX.remove_wood_zone(self)


func covers(world_pos: Vector3) -> bool:
	return zone.has_point(global_transform.affine_inverse() * world_pos)
