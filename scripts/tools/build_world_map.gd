extends SceneTree

## Headless: godot --headless --path . -s scripts/tools/build_world_map.gd
## Jednorazowe zbudowanie scenes/world/world_map.tscn + danych Terrain3D (data/terrain/world) z danych w data/world.
## REGUŁA §14: nie nadpisuje istniejącej sceny (ani danych terenu), chyba że ustawisz WORLD_MAP_FORCE=1 — po ręcznej
## pracy w edytorze użyj węzła WorldMapTool (przyciski), nie tego skryptu.

const SceneParts := preload("res://scripts/tools/scene_parts.gd")
const SCENE_PATH := "res://scenes/world/world_map.tscn"
const VEG_KINDS := ["conifer", "deciduous", "autumn_tree", "dead_tree", "bush", "fallen_log", "boulder", "stone"]


func _initialize() -> void:
	if ResourceLoader.exists(SCENE_PATH) and OS.get_environment("WORLD_MAP_FORCE") != "1":
		print("world_map.tscn już istnieje — nie nadpisuję (WORLD_MAP_FORCE=1 wymusza)")
		quit(2)
		return
	if WorldMapData.user_sculpt_locked():
		print("Teren wyrzeźbiony w Godocie — nie buduję od zera (data/world/user_sculpt.lock).")
		quit(2)
		return
	var data := WorldMapData.new()
	if not data.load_all():
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(WorldMapData.TERRAIN_DIR)

	var world := Node3D.new()
	world.name = "WorldMap"
	world.set_script(load("res://scripts/world/world_map_world.gd"))

	# niebo/światło (SceneParts), mgła osobno (data/world/world_map_environment.tres)
	var env := WorldEnvironment.new()
	env.name = "WorldEnvironment"
	env.environment = load("res://data/world/world_map_environment.tres") as Environment  # własna, z lżejszą mgłą
	world.add_child(env)
	for n: Node in [SceneParts.sun(), SceneParts.sky_bounce_fill(), SceneParts.player(), SceneParts.hud()]:
		world.add_child(n)

	var terrain := Node3D.new()
	terrain.name = "Terrain"
	world.add_child(terrain)
	var t3d := ClassDB.instantiate("Terrain3D") as Node3D
	t3d.name = "Terrain3D"
	WorldMapData.configure_terrain3d(t3d)
	t3d.set("collision_mode", 3)
	root.add_child(t3d)
	await process_frame
	data.import_all(t3d)
	print("regiony Terrain3D: ", (t3d.get("data") as Object).call("get_region_count"))
	_add_mesh_assets(t3d)
	var mat: Resource = t3d.get("material")
	var assets: Resource = t3d.get("assets")
	ResourceSaver.save(mat, WorldMapData.TERRAIN_DIR + "/terrain_material.tres")
	ResourceSaver.save(assets, WorldMapData.TERRAIN_DIR + "/terrain_assets.tres")
	mat.take_over_path(WorldMapData.TERRAIN_DIR + "/terrain_material.tres")
	assets.take_over_path(WorldMapData.TERRAIN_DIR + "/terrain_assets.tres")
	root.remove_child(t3d)
	terrain.add_child(t3d)

	for nm in ["Rivers", "Las", "Pola", "Skaly", "Gospodarstwo", "Rekwizyty"]:
		var c := Node3D.new()
		c.name = nm
		world.add_child(c)
	var spawn := Marker3D.new()
	spawn.name = "PlayerSpawn"
	var sp := WorldMapGen.find_spawn(data)
	spawn.position = sp
	spawn.set_meta("opis", "Punkt startu gracza (wybrany automatycznie: płasko, otwarty teren blisko środka mapy)")
	world.add_child(spawn)
	var tool := Node.new()
	tool.name = "WorldMapTool"
	tool.set_script(load("res://scripts/world/world_map_tool.gd"))
	world.add_child(tool)

	_own(world, world)
	# t3d musi być w drzewie, żeby generatory czytały wysokości z Terrain3D
	root.add_child(world)
	await process_frame
	await process_frame
	var t3d_in := world.get_node("Terrain/Terrain3D") as Node3D
	print("rzeki: ", WorldMapGen.generate_rivers(world, data))
	print("las: ", WorldMapGen.generate_forest(world, t3d_in, data))
	print("pola: ", FarmGen.generate_fields(world, t3d_in, data))
	print("gospodarstwo: ", FarmGen.generate_farm(world, t3d_in, data))
	print("skały: ", WorldMapGen.generate_rocks(world, t3d_in, data))
	print("klasztor: ", WorldMapGen.place_monastery(world, data) != null)
	WorldMapGen.build_boundary(world)
	print("spawn: ", sp, " klasztor: ", data.monastery)
	root.remove_child(world)
	var packed := PackedScene.new()
	print("pack ", packed.pack(world))
	print("save scene ", ResourceSaver.save(packed, SCENE_PATH))
	world.free()
	quit(0)


func _own(node: Node, owner_root: Node) -> void:
	for c: Node in node.get_children():
		c.owner = owner_root
		if c.scene_file_path.is_empty() and c.get_class() != "Terrain3D":
			_own(c, owner_root)


## Siatki roślinności i skały do ręcznego malowania instancerem Terrain3D (jak w start_region).
func _add_mesh_assets(t3d: Node3D) -> void:
	var assets: Resource = t3d.get("assets")
	var id := 0
	var list: Array = []
	for p: String in ["RockA", "RockB", "RockC"]:
		list.append([p, "res://assets/terrain3d/models/%s.tscn" % p, 520.0, 1])
	for kind: String in VEG_KINDS:
		list.append([kind, "res://scenes/world/vegetation/%s.tscn" % kind, 520.0 if not kind in ["bush", "stone", "fallen_log"] else 180.0, 0 if kind in ["bush", "stone", "fallen_log"] else 1])
	for e: Array in list:
		var ma: Resource = ClassDB.instantiate("Terrain3DMeshAsset")
		ma.set("name", String(e[0]))
		ma.set("scene_file", load(String(e[1])))
		ma.set("lod0_range", float(e[2]))
		ma.set("cast_shadows", int(e[3]))
		assets.call("set_mesh_asset", id, ma)
		id += 1
