class_name ArenaCarcass
extends Node3D

## Padlina rzucana na arene przyciskiem „Padlina dla ghula”: cel dla ataku Zer (grupa feedable_corpse).
## Znika po zjedzeniu (consume) albo po ttl sekundach.

var ttl: float = 150.0


func _ready() -> void:
	add_to_group(ArenaMonster.GROUP_CORPSE)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.35, 0.12, 0.1)
	mat.roughness = 0.7
	var bone := StandardMaterial3D.new()
	bone.albedo_color = Color(0.75, 0.72, 0.6)
	bone.roughness = 0.5
	var body := MeshInstance3D.new()
	var sph := SphereMesh.new()
	sph.radius = 0.5
	sph.height = 1.0
	sph.radial_segments = 12
	sph.rings = 6
	body.mesh = sph
	body.scale = Vector3(1.5, 0.45, 0.8)
	body.position = Vector3(0.0, 0.22, 0.0)
	body.material_override = mat
	add_child(body)
	for i in 4:
		var rib := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.025
		cyl.bottom_radius = 0.03
		cyl.height = 0.7
		rib.mesh = cyl
		rib.material_override = bone
		rib.rotation = Vector3(0.0, 0.0, PI * 0.5)
		rib.position = Vector3(-0.3 + 0.2 * i, 0.5, 0.0)
		rib.rotation.x = 0.6
		add_child(rib)


func _process(delta: float) -> void:
	ttl -= delta
	if ttl <= 0.0 and not has_meta(&"being_eaten"):
		consume()


func consume() -> void:
	if is_in_group(ArenaMonster.GROUP_CORPSE):
		remove_from_group(ArenaMonster.GROUP_CORPSE)
	queue_free()
