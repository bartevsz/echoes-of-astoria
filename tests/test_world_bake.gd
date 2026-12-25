extends GutTest

## Pieczenie lokacji w edytorze (WorldBake → LokacjeZapisane) i ponowne użycie w grze (WorldDressing).
## Testy wywołują tę samą funkcję co przycisk „Generuj lokacje” z flagą force_editor, bez zapisu plików .res.


func _make_root() -> Node3D:
	var root := Node3D.new()
	root.name = "TestWorld"
	var bake := WorldBake.new()
	bake.name = "WorldBake"
	root.add_child(bake)
	var container := Node3D.new()
	container.name = "LokacjeZapisane"
	root.add_child(container)
	tree.root.add_child(root)
	return root


func _add_terrain(root: Node3D) -> TerraIncognitaTerrain:
	var terrain := TerraIncognitaTerrain.new()
	terrain.name = "Terrain"
	terrain.set("mesh_step", 8)
	terrain.spawn_caves = false
	root.add_child(terrain)
	return terrain


func _count_nodes(node: Node) -> int:
	var n := 1
	for c: Node in node.get_children():
		n += _count_nodes(c)
	return n


## Węzły bez właściciela (poza wnętrzem instancji, którego scena nie zapisuje).
func _unowned(node: Node, root: Node, out: Array) -> void:
	for c: Node in node.get_children():
		if c.owner != root:
			out.append(c.get_path())
		if c.scene_file_path.is_empty():
			_unowned(c, root, out)


func _prop_shapes(marker: Node) -> int:
	var n := 0
	var body := marker.get_node_or_null("Body")
	if body == null:
		return 0
	for c: Node in body.get_children():
		if String(c.name).begins_with("PROP_"):
			n += 1
	return n


func _lights(marker: Node) -> int:
	var n := 0
	for c: Node in marker.get_children():
		if String(c.name).begins_with("Light_"):
			n += 1
	return n


func test_button_function_is_noop_outside_editor() -> void:
	var root := _make_root()
	var bake := root.get_node("WorldBake") as WorldBake
	assert_eq(bake.generate_locations(false, root, false), 0, "bez edytora i bez force nic się nie generuje")
	assert_eq(root.get_node("LokacjeZapisane").get_child_count(), 0, "kontener pusty")
	assert_eq(bake.clear_locations(false), 0, "czyszczenie poza edytorem też nic nie robi")
	root.queue_free()


func test_bake_owner_rebake_and_clear() -> void:
	var root := _make_root()
	var bake := root.get_node("WorldBake") as WorldBake
	var container := root.get_node("LokacjeZapisane") as Node3D
	var n := bake.generate_locations(true, root, false)
	assert_eq(n, 48, "48 lokacji w kontenerze")
	var missing: Array = []
	_unowned(container, root, missing)
	assert_eq(missing.size(), 0, "każdy węzeł ma owner (brak: %s)" % str(missing.slice(0, 3)))
	assert_eq(container.owner, root, "kontener należy do sceny")
	var total := _count_nodes(container)
	assert_gt(float(total), 500.0, "lokacje mają zawartość (Body, siatki, światła, etykiety)")
	# Zamek Z-01 jako instancja: korzeń z właścicielem, wnętrze instancji nie jest przypisywane.
	var castle := container.get_node("Z-01/Castle") as Node3D
	assert_eq(castle.owner, root, "Castle jest instancją z właścicielem")
	assert_false(castle.scene_file_path.is_empty(), "Castle to instancja sceny (zapis jako instancja)")
	for c: Node in castle.get_children():
		assert_ne(c.owner, root, "wnętrze instancji nie jest zapisywane")
		break
	# Pochodnie to instancje glb: tylko korzeń TorchMesh/LanternMesh.
	var found_torch := false
	for c: Node in container.get_node("M-01").get_children():
		if String(c.name).begins_with("Light_"):
			var mesh := c.get_child(0)
			assert_false(mesh.scene_file_path.is_empty(), "mesh światła to instancja")
			found_torch = true
			break
	assert_true(found_torch, "M-01 ma światło")
	# Ponowne pieczenie: bez duplikatów.
	var n2 := bake.generate_locations(true, root, false)
	assert_eq(n2, 48, "re-bake: 48 lokacji")
	assert_eq(_count_nodes(container), total, "re-bake: ta sama liczba węzłów (bez duplikatów)")
	assert_eq(container.get_child_count(), 48, "re-bake: dzieci kontenera")
	# Czyszczenie.
	assert_eq(bake.clear_locations(true), 48, "wyczysc_lokacje usuwa lokacje")
	assert_eq(container.get_child_count(), 0, "kontener pusty po czyszczeniu")
	root.queue_free()


func test_runtime_reuses_baked_container() -> void:
	var root := _make_root()
	var bake := root.get_node("WorldBake") as WorldBake
	bake.generate_locations(true, root, false)
	var container := root.get_node("LokacjeZapisane") as Node3D
	var before := container.get_child_count()
	var terrain := _add_terrain(root)
	await tree.physics_frame
	var d := terrain.dressing
	assert_not_null(d, "WorldDressing działa")
	assert_true(d.used_baked_locations, "użyto zapisanych lokacji")
	assert_true(d.locations_root == container, "locations_root = LokacjeZapisane")
	assert_null(d.get_node_or_null("Locations"), "bez generowania własnego korzenia Locations")
	assert_eq(container.get_child_count(), before, "nic nie przebudowano ani nie zduplikowano")
	assert_eq(d.location_markers().size(), 48, "48 znaczników lokacji")
	assert_eq(get_tree_group_count(), 48, "grupa location: 48")
	assert_gt(float(d.light_count), 30.0, "światła zarejestrowane (light_count)")
	assert_eq(d._flicker_lights.size(), d.light_count, "każde światło migocze (lokacje + przydrożne)")
	# Zamek Z-01: 5 świateł (4 z modelu + dziedziniec), kształty PROP_, brak duplikatów znaczników.
	var z01 := container.get_node("Z-01") as Node3D
	var castle := z01.get_node_or_null("Castle") as Node3D
	assert_not_null(castle, "Z-01 ma Castle")
	assert_eq(_lights(z01), 5, "Z-01 ma 5 świateł")
	assert_gt(float(_prop_shapes(z01)), 3.0, "Z-01 ma kształty PROP_")
	var dup := 0
	for c: Node in castle.find_children("*", "Node3D", true, false):
		if String(c.name).begins_with("LIGHT_") or String(c.name).begins_with("PROP_"):
			dup += 1
	assert_eq(dup, 0, "znaczniki LIGHT_/PROP_ z glb usunięte z instancji")
	assert_null(container.get_node("Z-02").get_node_or_null("Castle"), "Z-02 bez zamku użytkownika")
	# Materiały PBR zamku nałożone w czasie działania.
	var overridden := 0
	for mi: Node in castle.find_children("*", "MeshInstance3D", true, false):
		if (mi as MeshInstance3D).get_surface_override_material(0) != null:
			overridden += 1
	assert_gt(float(overridden), 0.0, "materiały PBR zamku nałożone")
	# Ręczna zmiana pozycji w edytorze trafia do gry: markery są czytane z węzłów.
	z01.position += Vector3(5.0, 0.0, 0.0)
	var marker_pos: Vector3 = (d.location_markers().filter(func(n): return n.name == "Z-01")[0] as Node3D).position
	assert_almost_eq(marker_pos.x, z01.position.x, 0.001, "pozycja z węzła")
	root.queue_free()


func get_tree_group_count() -> int:
	return tree.get_nodes_in_group("location").size()


func test_baked_and_generated_locations_match() -> void:
	var root := _make_root()
	(root.get_node("WorldBake") as WorldBake).generate_locations(true, root, false)
	var terrain := _add_terrain(root)
	await tree.physics_frame
	var baked_lights: int = terrain.dressing.light_count
	var baked_smoke: int = terrain.dressing.chimney_smoke_count
	root.queue_free()
	await tree.physics_frame
	var root2 := _make_root()
	var terrain2 := _add_terrain(root2)
	await tree.physics_frame
	assert_eq(baked_lights, terrain2.dressing.light_count, "light_count zapisane = generowane")
	assert_eq(baked_smoke, terrain2.dressing.chimney_smoke_count, "liczba dymów zapisane = generowane")
	root2.queue_free()


func test_unbaked_path_unchanged() -> void:
	# Pusty kontener (lub jego brak) = dotychczasowe generowanie w czasie działania.
	var root := _make_root()
	var terrain := _add_terrain(root)
	await tree.physics_frame
	var d := terrain.dressing
	assert_false(d.used_baked_locations, "pusty kontener: generowanie w grze")
	assert_not_null(d.get_node_or_null("Locations"), "własny korzeń Locations")
	assert_true(d.locations_root == d.get_node("Locations"), "locations_root = Locations")
	assert_eq(d.location_markers().size(), 48, "48 znaczników")
	assert_eq(root.get_node("LokacjeZapisane").get_child_count(), 0, "kontener nietknięty")
	assert_eq(_lights(d.locations_root.get_node("Z-01")), 5, "Z-01: 5 świateł")
	assert_gt(float(_prop_shapes(d.locations_root.get_node("Z-01"))), 3.0, "Z-01: kształty PROP_")
	assert_eq(d._flicker_lights.size(), d.light_count, "migotanie zarejestrowane")
	root.queue_free()
	await tree.physics_frame
	# Brak kontenera w ogóle (np. testy samego terenu).
	var terrain2 := TerraIncognitaTerrain.new()
	terrain2.set("mesh_step", 8)
	terrain2.spawn_caves = false
	tree.root.add_child(terrain2)
	await tree.physics_frame
	assert_false(terrain2.dressing.used_baked_locations, "bez kontenera: generowanie w grze")
	assert_eq(terrain2.dressing.location_markers().size(), 48, "48 znaczników bez kontenera")
	terrain2.queue_free()


func test_committed_scene_has_tool_node_and_baked_container() -> void:
	var packed := load("res://scenes/world/start_region.tscn") as PackedScene
	assert_not_null(packed, "scena świata wczytana")
	var world := packed.instantiate()
	assert_not_null(world.get_node_or_null("WorldBake"), "węzeł narzędzia WorldBake")
	var container := world.get_node_or_null("LokacjeZapisane")
	assert_not_null(container, "kontener LokacjeZapisane")
	if container != null:
		assert_eq(container.get_child_count(), 16, "zapisane 16 lokacji wycinka")
		assert_not_null(container.get_node_or_null("J-17/Code"), "zapisana jaskinia J-17")
	world.free()
