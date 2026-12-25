extends GutTest

## Model gracza (assets/models/player/player.glb): zgodność szkieletu, budżety trójkątów, materiały z bibliotek
## z niepłaskimi normalnymi, bez bieli i plastiku, gładkie cieniowanie, a NPC nadal mają własny wygląd.

const MODEL := "res://assets/models/player/player.glb"
const RIG := "res://assets/models/character_rig_clips.glb"


func _meshes(root: Node) -> Array[Node]:
	return root.find_children("*", "MeshInstance3D", true, false)


func _skeleton(root: Node) -> Skeleton3D:
	return root.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D


func _tris(mesh: Mesh) -> int:
	var total := 0
	for s in mesh.get_surface_count():
		total += (mesh.surface_get_arrays(s)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	return total


func _slots() -> Dictionary:
	var out := {}
	var root: Node = (load(MODEL) as PackedScene).instantiate()
	for n in _meshes(root):
		var mesh := (n as MeshInstance3D).mesh
		for s in mesh.get_surface_count():
			out[mesh.surface_get_material(s).resource_name] = true
	root.free()
	return out


## Średnie odchylenie mapy normalnych od płaskiej (0..1 na kanał R i G).
func _normal_strength(tex: Texture2D) -> float:
	var img := Image.load_from_file(ProjectSettings.globalize_path(tex.resource_path))
	img.resize(256, 256, Image.INTERPOLATE_NEAREST)
	var total := 0.0
	for y in 256:
		for x in 256:
			var c := img.get_pixel(x, y)
			total += absf(c.r - 0.5) + absf(c.g - 0.5)
	return total / (256.0 * 256.0)


func test_skeleton_matches_rig() -> void:
	var a: Node = (load(RIG) as PackedScene).instantiate()
	var b: Node = (load(MODEL) as PackedScene).instantiate()
	var sa := _skeleton(a)
	var sb := _skeleton(b)
	assert_eq(sb.get_bone_count(), sa.get_bone_count())
	for i in sb.get_bone_count():
		var j := sa.find_bone(sb.get_bone_name(i))
		assert_gt(j, -1, "kość " + sb.get_bone_name(i))
		if j >= 0:
			assert_lt(sa.get_bone_global_rest(j).origin.distance_to(sb.get_bone_global_rest(i).origin), 0.002, sb.get_bone_name(i))
	a.free()
	b.free()


func test_triangle_budgets_smooth_normals_and_tangents() -> void:
	var root: Node = (load(MODEL) as PackedScene).instantiate()
	var total := 0
	var found := {}
	for n in _meshes(root):
		var mesh := (n as MeshInstance3D).mesh
		found[String(n.name)] = _tris(mesh)
		total += _tris(mesh)
		var smooth := 0
		var faces := 0
		for s in mesh.get_surface_count():
			var a := mesh.surface_get_arrays(s)
			assert_not_null(a[Mesh.ARRAY_TANGENT], "styczne")
			var normals: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
			var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
			for t in range(0, idx.size(), 3):
				faces += 1
				if not normals[idx[t]].is_equal_approx(normals[idx[t + 1]]) or not normals[idx[t]].is_equal_approx(normals[idx[t + 2]]):
					smooth += 1
		assert_gt(float(smooth) / faces, 0.9, "%s: gładkie cieniowanie" % n.name)
	assert_true(found.has("Arms") and found.has("Body") and found.has("Head"), "siatki Arms, Body i Head")
	assert_gt(int(found.get("Arms", 0)), 6000, "ręce FPP z detalem")
	assert_lt(int(found.get("Arms", 0)), 9001, "ręce FPP: budżet")
	assert_lt(total, 18001, "cała postać bez broni")
	root.free()


## LOD-y (import: meshes/generate_lods) dla ciała widzianego w TPP i po śmierci.
func test_body_has_lods() -> void:
	var cfg := ConfigFile.new()
	assert_eq(cfg.load(MODEL + ".import"), OK)
	assert_true(bool(cfg.get_value("params", "meshes/generate_lods", false)), "import generuje LOD-y")
	var root: Node = (load(MODEL) as PackedScene).instantiate()
	for n in _meshes(root):
		var mesh := (n as MeshInstance3D).mesh as ArrayMesh
		var im := ImporterMesh.new()
		for s in mesh.get_surface_count():
			im.add_surface(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(s))
		im.generate_lods(60.0, 25.0, [])
		var lods := 0
		for s in im.get_surface_count():
			lods += im.get_surface_lod_count(s)
		assert_gt(lods, 0, "%s: da się uprościć" % n.name)
	root.free()


func test_materials_come_from_libraries_without_plastic() -> void:
	for slot: String in _slots():
		var src := PlayerAppearance.library_material(slot)
		assert_not_null(src, "materiał z biblioteki: " + slot)
		if src == null:
			continue
		var img := Image.load_from_file(ProjectSettings.globalize_path(src.albedo_texture.resource_path))
		img.resize(32, 32, Image.INTERPOLATE_BILINEAR)
		var mean := Color(0, 0, 0)
		for y in 32:
			for x in 32:
				mean += img.get_pixel(x, y) / 1024.0
		assert_lt(mean.v, 0.66, slot + " nie prawie biały")
		assert_lt(mean.s, 0.72, slot + " nienasycony")
	var root: Node = (load(MODEL) as PackedScene).instantiate()
	for n in _meshes(root):
		var mesh := (n as MeshInstance3D).mesh
		for s in mesh.get_surface_count():
			var colours: PackedColorArray = mesh.surface_get_arrays(s)[Mesh.ARRAY_COLOR]
			assert_gt(colours.size(), 0, "kolory wierzchołków")
	root.free()


## Każdy materiał gracza i biblioteki zbroi ma mapę normalnych z widocznym reliefem.
func test_every_material_has_non_flat_normal() -> void:
	var names: Array = _slots().keys()
	for n in ArmorMaterials.LIBRARY:
		if not names.has(n):
			names.append(n)
	for slot: String in names:
		var src := PlayerAppearance.library_material(slot)
		assert_true(src != null and src.normal_enabled and src.normal_texture != null, slot + " normal")
		if src != null and src.normal_texture != null:
			assert_gt(_normal_strength(src.normal_texture), 0.03, slot + " normal niepłaska")


## Rzeźba wypalona na UV2: dla każdej siatki mapa normalnych z okluzją i mapa malowania.
func test_sculpt_bakes_exist_and_are_not_flat() -> void:
	for part: String in ["arms", "body", "head"]:
		var sculpt := load(PlayerAppearance.BAKE_PATH % [part, "sculpt"]) as Texture2D
		var paint := load(PlayerAppearance.BAKE_PATH % [part, "paint"]) as Texture2D
		assert_not_null(sculpt, part + " sculpt")
		assert_not_null(paint, part + " paint")
		if sculpt != null:
			assert_gt(_normal_strength(sculpt), 0.02, part + " rzeźba niepłaska")
	var root: Node = (load(MODEL) as PackedScene).instantiate()
	for n in _meshes(root):
		var mesh := (n as MeshInstance3D).mesh
		for s in mesh.get_surface_count():
			assert_not_null(mesh.surface_get_arrays(s)[Mesh.ARRAY_TEX_UV2], "%s UV2" % n.name)
	root.free()


func test_player_wears_model_and_npcs_keep_their_look() -> void:
	var stage := (load("res://scenes/test_stage_1a.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(stage)
	await tree.physics_frame
	var player := stage.get_node("Player") as PlayerController
	var sk := player.body_animator.skeleton
	assert_null(sk.get_node_or_null("Mannequin"), "bez manekina")
	assert_not_null(sk.get_node_or_null("PlayerArms"), "ręce gracza")
	assert_not_null(sk.get_node_or_null("PlayerBody"), "ciało gracza")
	assert_true(preload("res://scripts/combat/viewmodel.gd").is_protected(player.body_animator.rig_instance), "z_clip_scale")
	var npc: Node = (load(RIG) as PackedScene).instantiate()
	var body := NpcAppearance.dress(npc, String(NpcAppearance.ids()[0]), 0)
	assert_not_null(body, "NPC ma własny strój")
	assert_eq(npc.find_children("Player*", "MeshInstance3D", true, false).size(), 0, "NPC nie wygląda jak gracz")
	npc.free()
	stage.queue_free()
	await tree.process_frame
