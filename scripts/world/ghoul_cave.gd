class_name GhoulCave
extends CaveJ17

## Wnętrze jaskini ghuli jako osobna scena (claude/enemies.md §6, wariant B): siatki, światła i klimat jaskini J-17,
## bez terenu i bez wylotu na świat. Wylot zamyka ściana z poświatą dnia, przy której się wychodzi.


func _ready() -> void:
	if not built:
		build_interior()


func build_interior() -> bool:
	layout = load_layout()
	if layout.is_empty():
		return false
	_load_grid()
	_build_model()
	_build_pond()
	_build_props_and_lights()
	_build_crystals()
	_build_probes()
	_close_mouth()
	_clear_frames.clear()  # nie ma tu roślin świata do usuwania
	built = true
	return true


func _close_mouth() -> void:
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(14.0, 10.0, 0.6)
	cs.shape = box
	cs.position = Vector3(0.0, 2.0, -0.6)
	body.add_child(cs)
	var glow := MeshInstance3D.new()
	glow.name = "SwiatloDnia"
	var quad := QuadMesh.new()
	quad.size = Vector2(14.0, 10.0)
	glow.mesh = quad
	glow.position = Vector3(0.0, 2.0, -0.25)
	glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.62, 0.68, 0.74)
	glow.material_override = mat
	add_child(glow)
	_add_light("day", Vector3(0.0, 2.0, 1.2), Color(0.72, 0.82, 1.0), 2.2, 11.0, false, 0.0)


## Kamera gracza wraca do środowiska świata, zanim wnętrze zostanie zwolnione.
func release_camera() -> void:
	set_process(false)
	if _env_cam != null and is_instance_valid(_env_cam) and _env != null and _env_cam.environment == _env:
		_env_cam.environment = _env_prev
	_env_cam = null
