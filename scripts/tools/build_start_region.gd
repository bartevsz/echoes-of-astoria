extends SceneTree

## Headless: godot --headless --path . -s scripts/tools/build_start_region.gd
## Jednorazowe, powtarzalne zbudowanie scenes/world/start_region.tscn: przycięcie danych wycinka (StartRegionCrop),
## regiony Terrain3D, zapisane materiały/zasoby Terrain3D (z gotowymi siatkami do malowania), woda, lokacje i POI
## (WorldBake), gracz/HUD/mapa. NADPISUJE scenę i dane wycinka — po ręcznej pracy w edytorze nie uruchamiać.

const SceneParts := preload("res://scripts/tools/scene_parts.gd")
const OUT := "res://data/terrain/start_region"
const SCENE_PATH := "res://scenes/world/start_region.tscn"
const BAKE_DIR := "res://scenes/world/baked_start_region"
const VEG_DIR := "res://scenes/world/vegetation"
const VEG_KINDS := ["conifer", "snow_conifer", "deciduous", "autumn_tree", "dead_tree", "bush", "fallen_log", "boulder", "stone"]
const VEG_VIS := {"conifer": 750.0, "snow_conifer": 780.0, "deciduous": 750.0, "autumn_tree": 750.0, "dead_tree": 620.0,
	"bush": 190.0, "fallen_log": 175.0, "boulder": 520.0, "stone": 150.0}


func _initialize() -> void:
	var meta := StartRegionCrop.crop_data(OUT)
	if meta.is_empty():
		quit(1)
		return
	var mon_plan := StartRegionCrop.place_monastery(OUT)
	if mon_plan.is_empty():
		quit(1)
		return
	print("klasztor: ", mon_plan)
	var veg_scenes := _build_vegetation_scenes()

	var world := Node3D.new()
	world.name = "StartRegion"
	world.set_script(load("res://scripts/world/start_region_world.gd"))
	world.add_child(SceneParts.sun())
	world.add_child(SceneParts.sky_bounce_fill())

	var terrain := Node3D.new()
	terrain.name = "Terrain"
	terrain.set_script(load("res://scripts/world/terra_incognita_terrain.gd"))
	terrain.set("scene_mode", true)
	terrain.set("data_meta_path", OUT + "/meta.json")
	world.add_child(terrain)

	var t3d := ClassDB.instantiate("Terrain3D") as Node3D
	t3d.name = "Terrain3D"
	StartRegionCrop.configure_terrain3d(t3d, OUT)
	root.add_child(t3d)  # import wymaga drzewa; sceny nie dodajemy do drzewa (żadne skrypty runtime się nie uruchamiają)
	await process_frame
	var ok := StartRegionCrop.import_into_terrain3d(t3d, OUT)
	print("terrain import: ", ok, " regions: ", t3d.get("data").call("get_region_count"))
	_add_mesh_assets(t3d, veg_scenes)
	var mat: Resource = t3d.get("material")
	var assets: Resource = t3d.get("assets")
	print("save material ", ResourceSaver.save(mat, OUT + "/terrain_material.tres"))
	print("save assets ", ResourceSaver.save(assets, OUT + "/terrain_assets.tres"))
	mat.take_over_path(OUT + "/terrain_material.tres")
	assets.take_over_path(OUT + "/terrain_assets.tres")
	root.remove_child(t3d)
	terrain.add_child(t3d)

	# Woda: morze i rzeki (dno poniżej poziomu 0 w heightmapie) — płaszczyzna zapisana w scenie.
	var plane := PlaneMesh.new()
	plane.size = Vector2(4096.0, 4096.0)
	plane.subdivide_width = 32
	plane.subdivide_depth = 32
	plane.material = load("res://materials/water.tres") as Material
	var water := MeshInstance3D.new()
	water.name = "Water"
	water.mesh = plane
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	terrain.add_child(water)

	var loc := Node3D.new()
	loc.name = "LokacjeZapisane"
	world.add_child(loc)
	var poi := Node3D.new()
	poi.name = "PunktyZainteresowania"
	world.add_child(poi)
	var props := Node3D.new()
	props.name = "Rekwizyty"
	world.add_child(props)
	var bake := Node3D.new()
	bake.name = "WorldBake"
	bake.set_script(load("res://scripts/world/world_bake.gd"))
	bake.set("kontener_path", NodePath("../LokacjeZapisane"))
	bake.set("poi_kontener_path", NodePath("../PunktyZainteresowania"))
	bake.set("meta_path", OUT + "/meta.json")
	bake.set("katalog_zasobow", BAKE_DIR)
	world.add_child(bake)
	var tool := Node.new()
	tool.name = "StartRegionTool"
	tool.set_script(load("res://scripts/world/start_region_tool.gd"))
	world.add_child(tool)

	world.add_child(SceneParts.player())
	world.add_child(SceneParts.hud())
	var overlay := (load("res://scenes/ui/world_map_overlay.tscn") as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
	overlay.set("region_meta_path", OUT + "/meta.json")
	overlay.set("region_terrain_path", NodePath("../Terrain"))
	world.add_child(overlay)
	var arena := Node3D.new()
	arena.name = "TrainingArena"
	arena.set_script(load("res://scripts/world/training_arena.gd"))
	arena.position = Vector3(2400.0, 300.0, 2400.0)
	world.add_child(arena)

	# Własność wszystkich węzłów (instancje: tylko korzeń) — zapis do .tscn.
	_own(world, world)
	var n_baked := (bake as Object).call("generate_locations", true, world, true) as int
	print("baked locations: ", n_baked, " poi: ", poi.get_child_count())

	var dressing := WorldDressing.new()
	var pp: Array = mon_plan["position"]
	var mon := dressing.bake_monastery(world, world, {"position": Vector3(pp[0], pp[1], pp[2]), "yaw": float(mon_plan["yaw"])})
	print("klasztor w scenie: ", mon != null, " świateł: ", dressing.light_count)
	dressing.free()

	var packed := PackedScene.new()
	print("pack ", packed.pack(world))
	print("save scene ", ResourceSaver.save(packed, SCENE_PATH))
	world.free()
	t3d = null
	quit(0)


func _own(node: Node, owner_root: Node) -> void:
	for c: Node in node.get_children():
		c.owner = owner_root
		if c.scene_file_path.is_empty() and c.get_class() != "Terrain3D":
			_own(c, owner_root)


## Siatki roślinności z WorldDressing (te same, które były w MultiMesh w czasie działania) jako sceny do instancera.
func _build_vegetation_scenes() -> Dictionary:
	DirAccess.make_dir_recursive_absolute(VEG_DIR)
	DirAccess.make_dir_recursive_absolute("res://assets/models/vegetation")
	var d := WorldDressing.new()
	d.call("_setup_materials")
	d.call("_build_meshes")
	var out := {}
	var meshes: Dictionary = d.get("_meshes")
	for kind: String in VEG_KINDS:
		var mesh := meshes[kind] as Mesh
		var mpath := "res://assets/models/vegetation/%s.res" % kind
		mesh.take_over_path(mpath)
		ResourceSaver.save(mesh, mpath)
		var mi := MeshInstance3D.new()
		mi.name = kind.capitalize().replace(" ", "")
		mi.mesh = mesh
		mi.owner = null
		var ps := PackedScene.new()
		ps.pack(mi)
		var spath := "%s/%s.tscn" % [VEG_DIR, kind]
		ResourceSaver.save(ps, spath)
		out[kind] = spath
		mi.free()
	d.free()
	return out


## Siatki do malowania w edytorze (instancer Terrain3D): skały RockA/B/C, roślinność WorldDressing, rekwizyty z data/terrain/props_catalog.json.
func _add_mesh_assets(t3d: Node3D, veg: Dictionary) -> void:
	var assets: Resource = t3d.get("assets")
	var id := 0
	var list: Array = []
	for p: String in ["RockA", "RockB", "RockC"]:
		list.append([p, "res://assets/terrain3d/models/%s.tscn" % p, 520.0, 1])
	for kind: String in VEG_KINDS:
		list.append([kind, veg[kind], float(VEG_VIS[kind]), 0 if kind in ["bush", "stone", "fallen_log"] else 1])
	var cat: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/terrain/props_catalog.json"))
	for pr: Dictionary in cat["props"]:
		list.append(["prop_" + String(pr["id"]), String(pr["scene"]), float(pr.get("vis_range", 170.0)), 1])
	for e: Array in list:
		var ma: Resource = ClassDB.instantiate("Terrain3DMeshAsset")
		ma.set("name", String(e[0]))
		ma.set("scene_file", load(String(e[1])))
		ma.set("lod0_range", float(e[2]))
		ma.set("cast_shadows", int(e[3]))
		assets.call("set_mesh_asset", id, ma)
		id += 1
