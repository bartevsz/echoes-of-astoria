extends RefCounted

## Wspólne węzły scen świata budowanych przez scripts/tools/build_*.gd: słońce, światło wypełniające,
## gracz i BasicHUD (te same wartości, co w zapisanych scenach world_map.tscn i start_region.tscn).


static func sun() -> DirectionalLight3D:
	var l := DirectionalLight3D.new()
	l.name = "Sun"
	l.transform = Transform3D(Vector3(0.848048, 0.0, -0.529919), Vector3(-0.303949, 0.819152, -0.48642),
		Vector3(0.434084, 0.573576, 0.69468), Vector3(0.0, 200.0, 0.0))
	l.light_color = Color(0.98, 0.91, 0.8)
	l.light_energy = 0.86
	l.light_volumetric_fog_energy = 1.45
	l.light_angular_distance = 5.5
	l.shadow_enabled = true
	l.shadow_bias = 0.04
	l.shadow_normal_bias = 1.8
	l.shadow_opacity = 0.76
	l.shadow_blur = 3.5
	l.directional_shadow_blend_splits = true
	l.directional_shadow_max_distance = 220.0
	return l


static func sky_bounce_fill() -> DirectionalLight3D:
	var l := DirectionalLight3D.new()
	l.name = "SkyBounceFill"
	l.transform = Transform3D(Vector3(-0.866025, 0.0, 0.5), Vector3(0.353553, 0.707107, 0.612372),
		Vector3(-0.353553, 0.707107, -0.612372), Vector3(0.0, 120.0, 0.0))
	l.light_color = Color(0.58, 0.7, 0.88)
	l.light_energy = 0.3
	return l


static func player() -> Node:
	return (load("res://scenes/player/player.tscn") as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)


static func hud() -> Node:
	return (load("res://scenes/ui/basic_hud.tscn") as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
