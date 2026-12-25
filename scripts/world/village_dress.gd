@tool
extends Node3D

## Węzły „Wioska” i „Miejsca” na world_map: podmienia sloty M_* modeli wioski na materiały biblioteki materials/buildings/
## (nadpisania powierzchni w instancjach glb nie zapisują się do sceny — nakładane przy każdym wczytaniu).


func _ready() -> void:
	BuildingMaterials.apply_to(self)
	var banner := load("res://assets/models/fort/torn_banner.tres") as Material
	var rock := load("res://assets/models/rocks/rock_material.tres") as Material
	for n: Node in find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(i)
			if src != null and src.resource_name == "M_Rock":
				mi.set_surface_override_material(i, rock)
			elif src != null and src.resource_name == "M_Wall_Brick" and _from_fort_post(mi):
				mi.set_surface_override_material(i, banner)  # strzęp chorągwi na słupie, nie cegła


func _from_fort_post(node: Node) -> bool:
	while node != null and node != self:
		if node.scene_file_path.ends_with("fort/post_ruin.glb"):
			return true
		node = node.get_parent()
	return false
