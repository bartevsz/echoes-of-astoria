extends GutTest

## Meble i dekoracje zamku (generate_castle_props.py): wymiary, budżet trójkątów, kolizje, znaczniki ognia, sloty materiałów.

const DIR := "res://assets/models/castle/props/"
const MATERIAL_DIRS := ["res://materials/castle/", "res://materials/buildings/"]
const TOLERANCE := 0.10
const BUDGET := 1500
const BUDGET_BIG := 3500
const BIG := ["chandelier", "throne", "bed_canopy", "armor_stand"]

## nazwa: [szerokość, głębokość, wysokość w metrach, czy ma kolizję, liczba znaczników MARK_flame]
const PROPS := {
	"throne": [1.5, 1.1, 2.6, true, 0],
	"long_table": [4.0, 1.1, 0.85, true, 0],
	"high_chair": [0.6, 0.6, 1.25, false, 0],
	"chandelier": [2.2, 2.2, 1.8, false, 12],
	"candelabra": [0.6, 0.6, 1.7, false, 5],
	"fireplace_great": [3.4, 1.1, 3.6, true, 1],
	"tapestry_a": [2.0, 0.08, 3.0, false, 0],
	"tapestry_b": [2.0, 0.08, 3.0, false, 0],
	"tapestry_c": [2.0, 0.08, 3.0, false, 0],
	"banner_long": [1.0, 0.1, 4.0, false, 0],
	"carpet_runner": [2.0, 8.0, 0.02, false, 0],
	"rug": [2.6, 1.8, 0.02, false, 0],
	"bed_canopy": [2.0, 2.3, 2.5, true, 0],
	"wardrobe": [1.6, 0.65, 2.2, true, 0],
	"desk": [1.6, 0.8, 0.8, true, 1],
	"bookshelf": [1.6, 0.42, 2.4, true, 0],
	"bookshelf_low": [1.6, 0.42, 1.1, true, 0],
	"chest_iron": [1.1, 0.6, 0.65, true, 0],
	"treasure_open": [1.1, 0.75, 0.9, true, 0],
	"gold_pile": [1.4, 1.2, 0.35, false, 0],
	"bunk_bed": [2.1, 1.0, 1.9, true, 0],
	"washstand": [0.6, 0.45, 0.9, false, 0],
	"map_table": [2.0, 1.3, 0.9, true, 2],
	"armor_stand": [0.7, 0.6, 1.9, true, 0],
	"shield_wall": [0.8, 0.15, 0.9, false, 0],
	"kitchen_table": [2.2, 0.9, 0.9, true, 0],
	"kitchen_shelf": [1.6, 0.35, 1.2, false, 0],
	"hanging_pots": [1.6, 0.3, 0.8, false, 0],
	"cask_rack": [2.4, 1.0, 1.7, true, 0],
	"hams_herbs": [1.6, 0.3, 0.9, false, 0],
	"memorial_table": [2.0, 0.9, 1.1, true, 2],
	"stained_window": [1.2, 0.1, 3.0, false, 0],
	"bench_low": [0.6, 0.5, 0.45, true, 0],
	"wall_relief": [0.9, 0.12, 1.4, false, 0],
	"shackles": [0.5, 0.15, 1.2, false, 0],
	"skeleton_sitting": [0.8, 0.9, 0.9, false, 0],
	"hanging_cage": [0.9, 0.9, 2.2, false, 0],
	"cell_cot": [1.9, 0.75, 0.5, true, 0],
	"bucket": [0.35, 0.35, 0.35, false, 0],
	"warden_table": [1.4, 0.8, 0.85, true, 1],
	"stocks": [1.6, 0.4, 1.3, true, 0],
	"telescope": [0.9, 1.4, 1.8, true, 0],
	"armillary": [0.9, 0.9, 1.4, true, 0],
	"alchemy_table": [1.8, 0.8, 1.4, true, 1],
	"arrow_barrel": [0.5, 0.5, 1.0, true, 0],
	"ballista": [2.2, 2.6, 1.6, true, 0],
	"winch": [1.6, 0.9, 1.3, true, 0],
	"forge": [2.0, 1.4, 2.6, true, 1],
	"training_dummy": [0.9, 0.5, 1.9, true, 0],
	"archery_target": [1.2, 0.8, 1.6, true, 0],
	"banner_pole": [1.4, 0.3, 6.0, true, 0],
	"knight_statue": [1.1, 1.1, 3.2, true, 0],
	"stone_vase": [0.7, 0.7, 0.9, false, 0],
	"gargoyle": [0.6, 1.2, 0.7, false, 0],
	"wall_torch": [0.2, 0.35, 0.6, false, 1],
	"wall_sconce": [0.3, 0.25, 0.35, false, 2],
	"lantern_hanging": [0.35, 0.35, 0.7, false, 1],
	"candles_cluster": [0.35, 0.35, 0.25, false, 1],
}
## Początek układu na suficie: nic nie wystaje ponad hak.
const HANGING := ["chandelier", "hanging_cage", "hams_herbs", "lantern_hanging"]
## Początek układu na ścianie: tył w z = 0, reszta przed ścianą (+Z w Godot).
const WALL := [
	"tapestry_a", "tapestry_b", "tapestry_c", "banner_long", "shield_wall", "kitchen_shelf", "hanging_pots",
	"stained_window", "wall_relief", "shackles", "skeleton_sitting", "gargoyle", "wall_torch", "wall_sconce",
]

var _cache := {}


func _scene(pid: String) -> Node:
	var path := DIR + pid + ".glb"
	if not ResourceLoader.exists(path):
		return null
	if not _cache.has(pid):
		_cache[pid] = load(path)
	var packed := _cache[pid] as PackedScene
	return packed.instantiate() if packed != null else null


func _walk(node: Node, at: Transform3D, meshes: Array, shapes: Array, marks: Array) -> void:
	var here := at
	if node is Node3D:
		here = at * (node as Node3D).transform
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		meshes.append([(node as MeshInstance3D).mesh, here])
	if node is CollisionShape3D and (node as CollisionShape3D).shape != null:
		shapes.append([(node as CollisionShape3D).shape, here])
	if String(node.name).begins_with("MARK_flame"):
		marks.append(here.origin)
	for child: Node in node.get_children():
		_walk(child, here, meshes, shapes, marks)


func _read(pid: String) -> Dictionary:
	var inst := _scene(pid)
	if inst == null:
		return {}
	var meshes := []
	var shapes := []
	var marks := []
	_walk(inst, Transform3D.IDENTITY, meshes, shapes, marks)
	var box := AABB()
	var tris := 0
	var slots := {}
	for i in range(meshes.size()):
		var mesh := meshes[i][0] as Mesh
		var part: AABB = (meshes[i][1] as Transform3D) * mesh.get_aabb()
		box = part if i == 0 else box.merge(part)
		for s in range(mesh.get_surface_count()):
			var arrays := mesh.surface_get_arrays(s)
			var idx: Variant = arrays[Mesh.ARRAY_INDEX]
			var count := (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
			if idx != null and (idx as PackedInt32Array).size() > 0:
				count = (idx as PackedInt32Array).size()
			@warning_ignore("integer_division")
			tris += count / 3
			var mat := mesh.surface_get_material(s)
			slots[mat.resource_name if mat != null else ""] = true
	inst.free()
	return {"box": box, "tris": tris, "slots": slots, "shapes": shapes, "marks": marks, "meshes": meshes.size()}


func test_every_prop_loads_with_expected_size_and_budget() -> void:
	for pid: String in PROPS:
		var d := _read(pid)
		assert_false(d.is_empty(), "%s: model się ładuje" % pid)
		if d.is_empty():
			continue
		assert_gt(float(d["meshes"]), 0.0, "%s ma siatkę" % pid)
		var want: Array = PROPS[pid]
		var size: Vector3 = (d["box"] as AABB).size
		assert_almost_eq(size.x, float(want[0]), float(want[0]) * TOLERANCE + 0.001, "%s: szerokość" % pid)
		assert_almost_eq(size.z, float(want[1]), float(want[1]) * TOLERANCE + 0.001, "%s: głębokość" % pid)
		assert_almost_eq(size.y, float(want[2]), float(want[2]) * TOLERANCE + 0.001, "%s: wysokość" % pid)
		var limit := BUDGET_BIG if pid in BIG else BUDGET
		assert_le(float(d["tris"]), float(limit), "%s: %d trójkątów przy budżecie %d" % [pid, d["tris"], limit])


func test_origins_match_mounting() -> void:
	for pid: String in PROPS:
		var d := _read(pid)
		if d.is_empty():
			continue
		var box := d["box"] as AABB
		if pid in HANGING:
			assert_almost_eq(box.end.y, 0.0, 0.03, "%s: hak w Y = 0" % pid)
			assert_almost_eq(box.get_center().x, 0.0, 0.03, "%s: środek w X" % pid)
		elif pid in WALL:
			assert_almost_eq(box.position.z, 0.0, 0.02, "%s: tył na ścianie" % pid)
			assert_almost_eq(box.get_center().x, 0.0, 0.03, "%s: środek w X" % pid)
		else:
			assert_almost_eq(box.position.y, 0.0, 0.02, "%s: podstawa w Y = 0" % pid)
			assert_almost_eq(box.get_center().x, 0.0, 0.03, "%s: środek w X" % pid)
			assert_almost_eq(box.get_center().z, 0.0, 0.03, "%s: środek w Z" % pid)


func test_collision_only_where_listed_and_inside_the_model() -> void:
	for pid: String in PROPS:
		var d := _read(pid)
		if d.is_empty():
			continue
		var shapes: Array = d["shapes"]
		if not bool(PROPS[pid][3]):
			assert_eq(shapes.size(), 0, "%s nie ma kolizji" % pid)
			continue
		assert_gt(float(shapes.size()), 0.0, "%s ma kolizję" % pid)
		var limit := (d["box"] as AABB).grow(0.10)
		for entry: Array in shapes:
			var shape := entry[0] as Shape3D
			var box: AABB = (entry[1] as Transform3D) * shape.get_debug_mesh().get_aabb()
			assert_true(limit.encloses(box), "%s: bryła kolizji mieści się w modelu" % pid)


func test_flame_marks() -> void:
	for pid: String in PROPS:
		var d := _read(pid)
		if d.is_empty():
			continue
		var marks: Array = d["marks"]
		assert_eq(marks.size(), int(PROPS[pid][4]), "%s: liczba znaczników ognia" % pid)
		var limit := (d["box"] as AABB).grow(0.12)
		for p: Vector3 in marks:
			assert_true(limit.has_point(p), "%s: znacznik ognia przy modelu" % pid)


func test_material_slots_resolve_to_library() -> void:
	for pid: String in PROPS:
		var d := _read(pid)
		if d.is_empty():
			continue
		for slot: String in d["slots"]:
			var found := false
			for dir: String in MATERIAL_DIRS:
				if ResourceLoader.exists(dir + slot + ".tres"):
					found = load(dir + slot + ".tres") is Material
					break
			assert_true(found, "%s: slot %s ma materiał w bibliotece" % [pid, slot])


func test_folder_has_no_unlisted_props() -> void:
	for file: String in DirAccess.get_files_at(DIR):
		if file.ends_with(".glb"):
			assert_true(PROPS.has(file.get_basename()), "%s jest na liście rekwizytów" % file)
