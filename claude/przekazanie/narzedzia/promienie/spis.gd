extends SceneTree
# Spis świateł i ich cieni w world_map (po wczytaniu całości).
func _initialize() -> void:
	var w := (load("res://scenes/world/world_map.tscn") as PackedScene).instantiate()
	root.add_child(w)
	for i in 40: await process_frame
	var groups := {}
	for l: Light3D in root.find_children("*", "Light3D", true, false):
		var p := String(w.get_path_to(l)).split("/")
		var key := "%s | %s | %s" % ["/".join(p.slice(0, mini(2, p.size() - 1))), String(l.name).rstrip("0123456789_"), l.get_class()]
		if not groups.has(key): groups[key] = []
		groups[key].append(l)
	var keys := groups.keys(); keys.sort()
	for k: String in keys:
		var a: Array = groups[k]
		var l: Light3D = a[0]
		var sh := a.filter(func(x: Light3D) -> bool: return x.shadow_enabled).size()
		var p := l.global_position
		print("%s | n=%d cien=%d | E %.2f R %.1f col %s vol %.2f vis=%s | np. %.1f %.1f %.1f %s" % [k, a.size(), sh, l.light_energy, (l as OmniLight3D).omni_range if l is OmniLight3D else 0.0, l.light_color.to_html(false), l.light_volumetric_fog_energy, l.is_visible_in_tree(), p.x, p.y, p.z, l.name])
	quit()
