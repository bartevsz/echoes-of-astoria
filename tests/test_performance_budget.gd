extends GutTest

## Budżet wydajności sprawdzalny headless: wspólne zasoby efektów (bez nowych materiałów przy każdym trafieniu),
## stroje i pula przeciwników przygotowane przy wczytaniu, zasięgi widoczności, kompresja tekstur.
## Czasy klatek i GPU mierzy się w oknie (nie tutaj).

const SCENE := "res://scenes/world/world_map.tscn"
const LodPolicy := preload("res://scripts/world/lod_policy.gd")
const PerfPrewarm := preload("res://scripts/world/perf_prewarm.gd")
const VegLod := preload("res://scripts/world/veg_lod.gd")
## Tekstury 3D ładowane w grze, które muszą być skompresowane w VRAM (compress/mode=2).
const VRAM_DIRS := ["res://assets/models/monsters", "res://assets/models"]
const VRAM_PREFIXES := ["ghul_", "topielec_", "wezoludz_", "crossbow_weapon_"]


func _frames(n: int) -> void:
	for i in n:
		await tree.physics_frame


## Dwa trafienia tego samego rodzaju dają te same siatki i materiały.
func test_hit_effects_share_resources() -> void:
	var host := Node3D.new()
	tree.root.add_child(host)
	var previous := tree.current_scene
	tree.current_scene = host
	var feedback := CombatFeedback.new()
	host.add_child(feedback)
	var opts := {"dir": Vector3.FORWARD, "kind": &"hit_light"}
	feedback.spawn_hit_vfx(Vector3.ZERO, false, opts)
	feedback.spawn_hit_vfx(Vector3.ONE, false, opts)
	var flashes := host.get_children().filter(func(n: Node) -> bool: return n is MeshInstance3D)
	var bursts := host.get_children().filter(func(n: Node) -> bool: return n is CPUParticles3D)
	assert_eq(flashes.size(), 2, "dwa błyski")
	assert_eq(bursts.size(), 2, "dwa rozbłyski iskier")
	if flashes.size() == 2 and bursts.size() == 2:
		assert_true(flashes[0].mesh == flashes[1].mesh, "wspólna siatka błysku")
		assert_true(flashes[0].material_override == flashes[1].material_override, "wspólny materiał błysku")
		assert_true(bursts[0].mesh == bursts[1].mesh, "wspólna siatka iskier z materiałem")
	tree.current_scene = previous
	host.queue_free()
	await tree.process_frame


func test_status_and_monster_effects_share_resources() -> void:
	assert_true(StatusEffectSystem.soft_quad() == StatusEffectSystem.soft_quad(), "cząstki statusów: jedna siatka")
	assert_true(StatusEffectSystem.ice_material() == StatusEffectSystem.ice_material(), "lód: jeden materiał")
	var c0 := Color(1.0, 0.45, 0.08)
	var c1 := Color(1.0, 0.85, 0.3)
	assert_true(StatusEffectSystem.particle_ramp(c0, c1) == StatusEffectSystem.particle_ramp(c0, c1), "jeden gradient")
	assert_true(ArenaMonster._mark_mesh(1.4) == ArenaMonster._mark_mesh(1.4), "znaczniki: jedna siatka na promień")
	assert_true(ArenaMonster._mark_material(c0) == ArenaMonster._mark_material(c0), "znaczniki: jeden materiał na kolor")
	assert_true(MonsterProjectile._spit_mesh() == MonsterProjectile._spit_mesh(), "plwocina: jedna siatka")


## Po wczytaniu świata wszystkie stroje są sklejone, pula pełna, a rozstawianie nie tworzy nowych instancji.
func test_world_prewarms_outfits_and_enemy_pool() -> void:
	var world := (load(SCENE) as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(world)
	var d := world.enemies
	var variants := 0
	var all: Dictionary = EnemyAppearance.data().get("appearances", {})
	for kind: String in all:
		if all[kind] is Dictionary:
			variants += EnemyAppearance.variant_count(StringName(kind))
	assert_eq(PerfPrewarm.outfits(), variants, "wszystkie warianty strojów gotowe")
	assert_eq(d.pool.size(), d.records.size(), "jedna instancja w puli na rekord")
	var pooled: Array = d.pool.duplicate()
	world.player.god_mode = true
	await _frames(40)
	assert_gt(float(d.active.size()), 0.0, "przeciwnicy rozstawieni")
	for e: EnemyCombatant in d.active:
		assert_true(e in pooled, "instancja z puli: " + String(e.name))
	assert_true(d.nav.bake_count > 0 or d.nav.baking, "nawigacja wypiekana od wczytania")
	var left: Array = d.pool.duplicate()
	world.queue_free()
	await tree.process_frame
	await tree.process_frame
	var freed := true
	for e: Variant in left:
		freed = freed and not is_instance_valid(e)
	assert_true(freed, "instancje z puli zwolnione razem ze światem")


func test_world_small_props_have_visibility_ranges() -> void:
	var world := (load(SCENE) as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(world)
	await _frames(2)
	var checked := 0
	for rule: Array in LodPolicy.RULES:
		var parent := world.get_node_or_null(String(rule[0]))
		if parent == null:
			continue
		for child: Node in parent.get_children():
			if not String(child.name).match(String(rule[1])):
				continue
			for g: GeometryInstance3D in child.find_children("*", "GeometryInstance3D", true, false):
				checked += 1
				if g.visibility_range_end <= 0.0:
					assert_true(false, "brak zasięgu widoczności: " + String(g.get_path()))
	assert_gt(float(checked), 100.0, "sprawdzona drobnica")
	world.queue_free()
	await tree.process_frame


func test_game_textures_are_vram_compressed() -> void:
	var checked := 0
	for dir_path: String in VRAM_DIRS:
		for file in DirAccess.get_files_at(dir_path):
			if not file.ends_with(".png.import"):
				continue
			if not VRAM_PREFIXES.any(func(p: String) -> bool: return file.begins_with(p)):
				continue
			var cfg := ConfigFile.new()
			cfg.load(dir_path + "/" + file)
			checked += 1
			assert_eq(int(cfg.get_value("params", "compress/mode", -1)), 2, "VRAM: " + file)
			assert_true(bool(cfg.get_value("params", "mipmaps/generate", false)), "mipmapy: " + file)
	assert_gt(float(checked), 20.0, "sprawdzone tekstury")


## Drzewa i krzewy: każda roślina ma model (blisko) oraz po jednej instancji siatki środkowej i impostora.
func test_vegetation_has_three_levels() -> void:
	var world := (load(SCENE) as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(world)
	await _frames(2)
	var near_count := {}
	var wrong := 0
	for n: Node in world.find_children("*", "MeshInstance3D", true, false):
		var near := n as MeshInstance3D
		var kind := VegLod.kind_of(near.mesh)
		if kind == &"":
			continue
		near_count[kind] = int(near_count.get(kind, 0)) + 1
		var spec: Dictionary = VegLod.SPECIES[kind]
		if near.visibility_range_end != spec["near"] or near.visibility_range_begin != 0.0 \
				or near.visibility_range_fade_mode != GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF:
			wrong += 1
	assert_eq(wrong, 0, "rośliny bez zasięgu bliskiego poziomu")
	var mid_count := {}
	var far_count := {}
	for n: Node in world.get_node(VegLod.HOLDER).get_children():
		var mm := n as MultiMeshInstance3D
		var parts := String(mm.name).split("_")
		var kind := StringName("_".join(parts.slice(1, parts.size() - 2)))
		var into: Dictionary = mid_count if parts[0] == "Srodek" else far_count
		into[kind] = int(into.get(kind, 0)) + mm.multimesh.instance_count
		if parts[0] == "Daleko":
			assert_eq(mm.visibility_range_end, 0.0, "daleki poziom nie znika: " + String(mm.name))
			assert_eq(mm.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "bez cieni: " + String(mm.name))
	for kind: StringName in [&"conifer", &"deciduous", &"autumn_tree", &"dead_tree", &"bush"]:
		assert_gt(float(near_count.get(kind, 0)), 0.0, "rośliny na mapie: " + String(kind))
		assert_eq(mid_count.get(kind, 0), near_count.get(kind, 0), "siatka środkowa: " + String(kind))
		assert_eq(far_count.get(kind, 0), near_count.get(kind, 0), "impostor: " + String(kind))
	assert_true(world.get_node_or_null("Las/Pnie") != null, "kolizje pni zostają")
	world.queue_free()
	await tree.process_frame


func test_vegetation_lod_meshes_match_the_models() -> void:
	var tris := func(m: Mesh) -> int:
		var total := 0
		for surface in m.get_surface_count():
			var a := m.surface_get_arrays(surface)
			var index: Variant = a[Mesh.ARRAY_INDEX]
			total += (a[Mesh.ARRAY_VERTEX] if index == null or index.size() == 0 else index).size() / 3
		return total
	for kind: StringName in VegLod.SPECIES:
		var near := load(VegLod.model_path(kind)) as Mesh
		var mid := VegLod.mid_mesh(kind)
		assert_eq(mid.get_surface_count(), 1, "jedna powierzchnia: " + String(kind))
		assert_le(float(tris.call(mid)), float(tris.call(near)), "nie więcej trójkątów: " + String(kind))
		assert_eq(tris.call(VegLod.far_mesh(kind)), 2, "impostor to jeden kwadrat: " + String(kind))
		var a := near.get_aabb()
		var b := mid.get_aabb()
		for axis in 3:
			assert_almost_eq(b.size[axis], a.size[axis], a.size[axis] * 0.14, "obrys %s, oś %d" % [kind, axis])
		for path: String in [VegLod.albedo_path(kind), VegLod.normal_path(kind)]:
			var cfg := ConfigFile.new()
			cfg.load(path + ".import")
			assert_eq(int(cfg.get_value("params", "compress/mode", -1)), 2, "VRAM: " + path)
			assert_true(bool(cfg.get_value("params", "mipmaps/generate", false)), "mipmapy: " + path)


## Stworzenia świata są wczytane i trzymane, a tryb animacji zwierząt nie przełącza się w grze.
func test_creatures_are_prewarmed() -> void:
	var world := (load(SCENE) as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(world)
	await _frames(2)
	assert_gt(float(PerfPrewarm._models.size()), 3.0, "modele potworów i zwierząt trzymane w pamięci")
	var animal := world.wildlife.spawn_at(world.wildlife.records[0]["species"], world.wildlife.records[0]["pos"], 0.0)
	var player := animal._anim_player
	assert_not_null(player, "zwierzę ma animacje")
	if player != null:
		assert_eq(player.callback_mode_process, AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL, "ręcznie od początku")
		animal.set_anim_update_rate(8.0)
		animal.set_anim_update_rate(0.0)
		assert_eq(player.callback_mode_process, AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL, "bez przełączania")
		var at := player.current_animation_position
		await _frames(10)
		await tree.process_frame
		assert_true(player.current_animation_position != at, "animacja idzie co klatkę")
	world.queue_free()
	await tree.process_frame
