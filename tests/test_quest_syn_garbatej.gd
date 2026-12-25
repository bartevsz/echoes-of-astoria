extends GutTest

## Zadanie „Zaginiony syn Garbatej” na world_map (scena zadania dodawana w kodzie): tekst dosłownie z dokumentu,
## pełny przebieg, pominięcia, śmierć gracza, brak blokady sterowania.

const SCENE := "res://scenes/world/world_map.tscn"
const QUEST := "res://scenes/world/quests/syn_garbatej.tscn"
const HUT := "res://scenes/world/woodcutter_hut.tscn"
const SOURCE := "res://claude/zadanie-syn-garbatej.md"

static var _world: WorldMapWorld = null
static var _placed := 0
static var _placed_transform := Transform3D.IDENTITY

var _quest: QuestSynGarbatej = null


func _frames(n: int) -> void:
	for i in n:
		await tree.physics_frame
		await tree.process_frame


func before_each() -> void:
	if _world == null or not is_instance_valid(_world):
		_world = (load(SCENE) as PackedScene).instantiate() as WorldMapWorld
		if _world.find_child("ChataDrwala*", true, false) == null:
			var h := (load(HUT) as PackedScene).instantiate() as Node3D
			h.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(113.0)), Vector3(-94.5, 0.03, 22.0))
			_world.add_child(h)
		# Zadanie z mapy zdejmujemy: każdy test zakłada własną, świeżą kopię (dwie naraz łapałyby ten sam klawisz).
		for q in _world.find_children("*", "QuestSynGarbatej", false, false):
			_placed += 1
			_placed_transform = (q as Node3D).transform if q is Node3D else Transform3D.IDENTITY
			q.free()
		tree.root.add_child(_world)
		await _frames(30)
		_world.enemies.set_enemies_enabled(false)
	_world.player.revive()
	_world.player.god_mode = false
	await _put(Vector3(-8.0, 0.0, -30.0), Vector3(-8.0, 1.5, -20.0))
	_quest = (load(QUEST) as PackedScene).instantiate() as QuestSynGarbatej
	_world.add_child(_quest)
	await _frames(5)


func after_each() -> void:
	if is_instance_valid(_quest):
		var wolves := _quest.wolves.alive_nodes() if _quest.wolves != null else []
		for w: WildlifeActor in wolves:
			_world.wildlife._release(w)
		_quest.free()
	await _frames(3)


func test_map_has_quest_once_at_origin() -> void:
	assert_eq(_placed, 1, "zadanie stoi na mapie dokładnie raz, wprost pod korzeniem")
	assert_true(_placed_transform.is_equal_approx(Transform3D.IDENTITY), "zadanie na mapie bez przesunięcia")


func _put(at: Vector3, look: Vector3) -> void:
	var pl := _world.player
	pl.velocity = Vector3.ZERO
	pl.global_position = Vector3(at.x, _world.enemies.ground_height(at.x, at.z) + 0.05, at.z)
	var d := look - (pl.global_position + Vector3(0.0, 1.56, 0.0))
	pl.rotation.y = atan2(-d.x, -d.z)
	await _frames(12)
	pl.fpp_camera.camera.look_at(look, Vector3.UP)


func _go_to_npc(id: StringName) -> void:
	var npc := _quest.actors[id] as Node3D
	var front := npc.global_basis.z
	await _put(npc.global_position + front * 1.6, npc.global_position + Vector3.UP * 1.45)


func _wait_phase(p: int) -> void:
	for i in 240:
		if _quest.phase == p:
			return
		await _frames(1)


## Przewija rozmowę do końca; zwraca teksty stron.
func _talk_through() -> Array[String]:
	var seen: Array[String] = []
	await _wait_phase(QuestSynGarbatej.Phase.TALK)
	while _quest.phase == QuestSynGarbatej.Phase.TALK:
		seen.append(_quest.box.text_label.text)
		_quest.advance()
		await _frames(1)
	await _wait_phase(QuestSynGarbatej.Phase.IDLE)
	return seen


## Rozmowa z danych jako jedna proza.
func _whole(id: StringName) -> String:
	var parts := PackedStringArray()
	for entry: Dictionary in (_quest.data["dialogs"] as Dictionary)[String(id)]:
		parts.append(DialogueRunner.prose(entry["lines"]))
	return " ".join(parts)


func _approach_body() -> void:
	var c := _quest.marker("Cialo").global_position
	await _put(c + Vector3(-0.6, 0.0, -4.2), c + Vector3.UP * 0.4)
	await _frames(20)


func _kill_wolves() -> void:
	for w: WildlifeActor in _quest.wolves.alive_nodes():
		w.take_hit(10000.0, _world.player.attacker_id, true, Vector3.FORWARD)
	await _frames(20)


func _examine_body() -> void:
	var c := _quest.marker("Cialo").global_position
	await _put(c + Vector3(0.0, 0.0, -1.5), c + Vector3.UP * 0.2)
	_world.wildlife.harvest_target = null
	_quest.interact()
	await _frames(3)


func _assert_free(label: String) -> void:
	assert_eq(CombatInput.ui_block_count, 0, label + ": sterowanie odblokowane")
	assert_false(_quest.box.capturing, label + ": napisy nie przechwytują wejścia")
	assert_false(_world.player.god_mode, label + ": nieśmiertelność jak przed rozmową")
	assert_eq(_world.player.get_viewport().get_camera_3d(), _world.player.fpp_camera.camera, label + ": kamera gracza")
	assert_true(_world.player.body_animator.visible, label + ": ciało gracza widoczne")
	assert_true((_world.get_node("BasicHUD") as CanvasLayer).visible, label + ": HUD widoczny")


func test_dialogue_is_verbatim() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(QuestSynGarbatej.DATA_PATH))
	var mine: Array[String] = []
	for id: String in ["garbata", "aleksandr"]:
		for entry: Dictionary in data["dialogs"][id]:
			var who := String(data["speakers"][entry["who"]])
			for i in (entry["lines"] as Array).size():
				var line := String(entry["lines"][i]).replace("[i]", "*").replace("[/i]", "*")
				mine.append(("%s: " % who if i == 0 else "") + line)
	var author: Array[String] = []
	var inside := false
	for raw: String in FileAccess.get_file_as_string(SOURCE).split("\n"):
		var line := raw.strip_edges()
		if line.begins_with("#"):
			inside = line == "#### Dialog" or line.begins_with("#### Aleksandr")
			continue
		if not inside or line.is_empty():
			continue
		line = line.trim_prefix("- ")
		for who: String in data["speakers"].values():
			if line.begins_with(who + ":"):
				line = who + ": " + line.substr(who.length() + 1).strip_edges()
		author.append(line)
	assert_eq(mine.size(), author.size(), "liczba wersów")
	for i in mini(mine.size(), author.size()):
		assert_eq(mine[i], author[i], "wers %d" % i)


func test_full_run() -> void:
	var pl := _world.player
	assert_eq(_quest.objective(), "", "przed rozmową nie ma celu")
	for copy: String in ["NPC_Jagna_1", "NPC_Jarek_1"]:
		var other := _world.find_child("Actor_" + copy, true, false)
		assert_false(_quest.actors.values().has(other), "kopia twarzy bez rozmowy")
	await _go_to_npc(&"garbata")
	assert_eq(_quest.find_target(), &"garbata", "F przy Garbatej")
	pl.interact_requested.emit()
	assert_eq(_quest.phase, QuestSynGarbatej.Phase.TO_DARK, "rozmowa rusza z klawisza interact")
	assert_eq(CombatInput.ui_block_count, 1, "sterowanie wstrzymane")
	var hp := pl.current_hp
	pl.receive_enemy_attack(40.0, null, true)
	pl.apply_status_damage(25.0)
	assert_almost_eq(pl.current_hp, hp, 0.001, "w rozmowie nic nie rani")
	var pages := await _talk_through()
	assert_eq(" ".join(pages), _whole(&"garbata"), "cała rozmowa z Garbatą, strony po kolei")
	_assert_free("po Garbatej")
	assert_eq(_quest.objective(), "aleksandr")
	assert_ne(_quest.find_target(), &"garbata", "rozmowa się nie powtarza")
	await _go_to_npc(&"aleksandr")
	assert_eq(_quest.find_target(), &"aleksandr", "F przy Aleksandrze")
	_quest.interact()
	pages = await _talk_through()
	assert_eq(" ".join(pages), _whole(&"aleksandr"), "cała rozmowa z Aleksandrem")
	assert_true(pages[1].contains("[i]Avalae![/i]"), "kursywa Avalae")
	assert_eq(_quest.objective(), "chata")
	_assert_free("po Aleksandrze")

	# Wilki jedzą przy ciele, dopóki gracz nie podejdzie.
	await _put(Vector3(-80.0, 0.0, 16.0), Vector3(-94.5, 1.5, 22.0))
	await _frames(90)
	var wolves := _quest.wolves.alive_nodes()
	assert_eq(wolves.size(), 3, "trzy wilki")
	assert_true(_quest.wolves.eating, "z dala nie przerywają jedzenia")
	for w: WildlifeActor in wolves:
		assert_eq(w.species_id, &"black_wolf")
		assert_eq(w._base_clip, &"Eat", "klip jedzenia")
		assert_false(w.is_engaged())
	var weapon := (pl.weapon_controller as MeleeWeaponController).equipped_weapon_id
	await _approach_body()
	assert_false(_quest.wolves.eating, "podejście przerywa jedzenie")
	assert_true(wolves.any(func(w: WildlifeActor) -> bool: return w.is_engaged()), "atakują")
	assert_eq((pl.weapon_controller as MeleeWeaponController).equipped_weapon_id, weapon, "broń zostaje w rękach gracza")
	assert_eq(_quest.objective(), "wilki")
	await _kill_wolves()
	assert_eq(_quest.wolves.killed(), 3)
	assert_eq(_quest.objective(), "cialo")
	await _examine_body()
	assert_eq(_quest.objective(), "w_toku", "zadanie zostaje w toku")
	assert_true(_quest.tracker.box.visible, "cel zadania na ekranie")
	await _go_to_npc(&"garbata")
	assert_eq(_quest.find_target(), &"", "powrót bez dopisanych kwestii")
	# Zabite nie wracają (także po odejściu i powrocie).
	await _put(Vector3(30.0, 0.0, -30.0), Vector3(30.0, 1.5, -20.0))
	await _frames(30)
	await _put(Vector3(-80.0, 0.0, 16.0), Vector3(-94.5, 1.5, 22.0))
	await _frames(30)
	assert_eq(_quest.wolves.alive_nodes().size(), 0, "wilki nie wracają")


func test_corpse_hidden_until_walking_around() -> void:
	var c := _quest.marker("Cialo").global_position + Vector3.UP * 0.35
	var space := _world.get_world_3d().direct_space_state
	await _frames(5)
	# Od strony wioski, pól i drzwi chata zasłania ciało.
	for p: Vector2 in [Vector2(-80.0, 16.0), Vector2(-82.0, 22.0), Vector2(-84.0, 14.0), Vector2(-89.0, 21.0), Vector2(-80.0, 30.0)]:
		var eye := Vector3(p.x, _world.enemies.ground_height(p.x, p.y) + 1.56, p.y)
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, c, 1, [_world.player.get_rid()]))
		assert_false(hit.is_empty(), "ciało zasłonięte z %s" % p)


func test_partners_are_existing_villagers() -> void:
	var garbata := _quest.actors[&"garbata"] as MonasteryNpc
	var jarek := _quest.actors[&"aleksandr"] as MonasteryNpc
	assert_eq(String(garbata.name), "Actor_NPC_Jagna_Studnia")
	assert_eq(String(jarek.name), "Actor_NPC_Jarek_Podworze")
	assert_eq(_quest.find_children("*", "Node3D", true, false).filter(func(n: Node) -> bool: return n is NpcActor).size(), 0,
			"zadanie nie tworzy nowych postaci")
	await _go_to_npc(&"aleksandr")
	var behavior := jarek.behavior
	var yaw := jarek.rotation.y
	_quest.interact()
	await _wait_phase(QuestSynGarbatej.Phase.TALK)
	var at := jarek.position
	await _frames(60)
	assert_lt(jarek.position.distance_to(at), 0.001, "rozmówca stoi")
	var to := _quest.ekbert.global_position - jarek.global_position
	assert_gt(jarek.global_basis.z.dot(to.normalized()), 0.95, "rozmówca patrzy na Ekberta")
	assert_eq(_quest.box.name_label.text, "Ekbert")
	_quest.advance()
	await _frames(2)
	assert_eq(_quest.box.name_label.text, "Aleksandr", "w rozmowie imię Aleksandr")
	_quest.skip()
	await _wait_phase(QuestSynGarbatej.Phase.IDLE)
	assert_eq(jarek.behavior, behavior, "wraca do swojego zajęcia")
	assert_almost_eq(jarek.rotation.y, yaw, 0.3, "i kierunku")
	await _frames(480)
	assert_gt(jarek.position.distance_to(at), 0.05, "znów chodzi")


func test_name_tags_and_prompt() -> void:
	assert_eq(_quest.name_tags.map(func(t: NameTag) -> String: return t.text), ["Garbata", "Aleksandr"], "imiona rozmówców")
	var tag := _quest.name_tags[0]
	var npc := _quest.actors[&"garbata"] as Node3D
	await _go_to_npc(&"garbata")
	await _frames(3)
	assert_true(tag.visible, "podpis z bliska")
	assert_almost_eq(tag.modulate.a, 1.0, 0.001)
	assert_true(tag.fixed_size and not tag.no_depth_test, "stały rozmiar, ściana zasłania")
	assert_gt(tag.global_position.y - npc.global_position.y, 1.85, "nad głową")
	assert_eq(_quest.tracker.prompt_label.text, "F - Rozmawiaj")
	assert_true(_quest.tracker.prompt_label.visible)
	assert_almost_eq(NameTag.alpha_at(9.0), 1.0, 0.001)
	assert_true(NameTag.alpha_at(11.0) > 0.0 and NameTag.alpha_at(11.0) < 1.0, "płynny zanik")
	assert_almost_eq(NameTag.alpha_at(12.5), 0.0, 0.001)
	await _put(npc.global_position + npc.global_basis.z * 16.0, npc.global_position + Vector3.UP * 1.5)
	assert_false(tag.visible, "poza zasięgiem")
	await _go_to_npc(&"garbata")
	var residents := npc.get_parent() as MonasteryResidents
	var active := residents.active_distance
	residents.active_distance = 0.1  # postać uśpiona
	await _frames(2)
	assert_false(tag.visible, "ukryta postać — bez podpisu")
	residents.active_distance = active
	await _frames(2)
	_quest.interact()
	await _wait_phase(QuestSynGarbatej.Phase.TALK)
	assert_false(_quest.name_tags.any(func(t: NameTag) -> bool: return t.visible), "w rozmowie bez podpisów")
	_quest.skip()
	await _wait_phase(QuestSynGarbatej.Phase.IDLE)
	await _go_to_npc(&"garbata")
	await _frames(3)
	assert_true(tag.visible, "podpis zostaje po rozmowie")
	assert_false(_quest.tracker.prompt_label.visible, "po rozmowie bez podpowiedzi")


func test_missing_partner_is_safe() -> void:
	_quest.actors.erase(&"garbata")
	assert_false(_quest.start_conversation(&"garbata"), "bez węzła nie ma rozmowy")
	_quest.interact()
	assert_eq(CombatInput.ui_block_count, 0)


## Gracz dochodzi do ciała prawdziwą kapsułą (między chatą a ścianą świata, x = -100), a wilki stoją po grywalnej
## stronie i poza bryłą chaty; ciało leży w płaszczyźnie gruntu.
func test_body_reachable_and_wolves_inside_world() -> void:
	var c := _quest.marker("Cialo")
	var hut: WoodcutterHut = null
	for n: Node in _world.get_children():
		if n is WoodcutterHut:
			hut = n as WoodcutterHut
	for n: Node in _quest.get_node("Wilki_stanowiska").get_children():
		var p := (n as Node3D).global_position
		assert_gt(p.x, -99.3, "%s przed ścianą świata" % n.name)
		assert_false(hut.covers(p.x, p.z, 0.45), "%s poza chatą" % n.name)
	for offset: Vector2 in [Vector2(-0.01, 0.0), Vector2(0.8, 0.0), Vector2(0.0, 0.8)]:
		var g := func(x: float, z: float) -> float: return _world.enemies.ground_height(x, z)
		var at := c.global_position + Vector3(offset.x, 0.0, offset.y)
		var on_plane := c.global_position.y - (c.global_basis.y.x * offset.x + c.global_basis.y.z * offset.y) / c.global_basis.y.y
		assert_almost_eq(on_plane, g.call(at.x, at.z), 0.12, "plama przy gruncie %s" % offset)
	await _approach_body()
	await _kill_wolves()
	# Od południa, od północy (przejściem między narożnikiem chaty a ścianą świata) i od zachodu.
	for from: Vector2 in [Vector2(-0.6, 4.0), Vector2(-0.95, -4.6), Vector2(-1.7, 0.3)]:
		await _put(c.global_position + Vector3(from.x, 0.0, from.y), c.global_position)
		var pl := _world.player
		var reached := false
		for i in 200:
			var to := c.global_position - pl.global_position
			to.y = 0.0
			pl.rotation.y = atan2(-to.x, -to.z)
			pl.fpp_camera.camera.look_at(c.global_position + Vector3.UP * 0.3, Vector3.UP)
			_world.wildlife.harvest_target = null
			if to.length() < 1.6 and _quest.find_target() == &"body":
				reached = true
				break
			Input.action_press("move_forward")
			await _frames(1)
		Input.action_release("move_forward")
		assert_true(reached, "dojście do ciała od %s (stoi w %s)" % [from, pl.global_position])
		assert_gt(pl.global_position.x, -100.0)


func test_skip_garbata_and_aleksandr() -> void:
	await _approach_body()
	assert_true(_quest.quests.is_started(QuestSynGarbatej.ID), "odkrycie ciała otwiera zadanie")
	await _kill_wolves()
	await _examine_body()
	assert_eq(_quest.objective(), "w_toku")
	_assert_free("bez rozmów")


func test_aleksandr_first_then_garbata() -> void:
	await _go_to_npc(&"aleksandr")
	_quest.interact()
	await _talk_through()
	assert_eq(_quest.objective(), "chata")
	await _go_to_npc(&"garbata")
	assert_eq(_quest.find_target(), &"garbata")
	_quest.interact()
	await _talk_through()
	assert_eq(_quest.objective(), "chata", "kolejność nie cofa celu")


func test_skip_key_and_removal_release_controls() -> void:
	await _go_to_npc(&"garbata")
	_quest.interact()
	await _wait_phase(QuestSynGarbatej.Phase.TALK)
	_quest.skip()
	await _wait_phase(QuestSynGarbatej.Phase.IDLE)
	_assert_free("po pominięciu")
	assert_true(_quest.has_flag(&"garbata"), "pominięta rozmowa też uruchamia zadanie")
	await _go_to_npc(&"aleksandr")
	_quest.interact()
	await _wait_phase(QuestSynGarbatej.Phase.TALK)
	_quest.free()
	await _frames(3)
	assert_eq(CombatInput.ui_block_count, 0, "usunięta scena nie zostawia blokady")
	assert_true((_world.get_node("BasicHUD") as CanvasLayer).visible, "HUD wraca")
	assert_true(_world.player.body_animator.visible, "ciało gracza wraca")
	assert_false(_world.player.god_mode)
	assert_eq(_world.player.get_viewport().get_camera_3d(), _world.player.fpp_camera.camera)


func test_player_death_keeps_quest() -> void:
	await _approach_body()
	assert_false(_quest.wolves.eating)
	_quest.wolves.alive_nodes()[0].take_hit(10000.0, _world.player.attacker_id, true, Vector3.FORWARD)
	await _frames(5)
	_world.player.apply_status_damage(100000.0)
	assert_true(_world.player.is_dead)
	_quest.interact()
	assert_eq(_quest.phase, QuestSynGarbatej.Phase.IDLE, "martwy nie rozmawia")
	await _frames(10)
	_world.player.revive()
	_world.player.global_position = Vector3(-8.0, 3.0, -30.0)
	await _frames(20)
	assert_eq(_quest.wolves.killed(), 1, "zabity zostaje zabity")
	assert_eq(_quest.wolves.alive_nodes().size(), 2)
	assert_true(_quest.wolves.eating, "żywe wróciły do ciała")
	await _approach_body()
	await _kill_wolves()
	await _examine_body()
	assert_eq(_quest.objective(), "w_toku")
	_assert_free("po śmierci")


## Ciało i wilki niewidoczne z farm: z każdej działki (i pasa 2 m wokół, z drogami między płotami) promienie
## do punktów ciała i wilków zatrzymuje chata, teren albo naturalna osłona ze sceny questa.
func test_body_hidden_from_farms() -> void:
	var space := _world.get_world_3d().direct_space_state
	var hut := _world.find_children("*", "WoodcutterHut", true, false)[0] as Node
	var cover := _quest.get_node("Oslona")
	var targets: Array[Vector3] = []
	var corpse := _quest.marker("Cialo")
	var box := AABB()
	var first := true
	for m: Node in corpse.find_children("*", "VisualInstance3D", true, false):
		var vi := m as VisualInstance3D
		if vi.get_aabb().size.y < 0.04:
			continue  # plamy i ślady leżą płasko w trawie; liczy się samo ciało
		var part := vi.global_transform * vi.get_aabb()
		box = part if first else box.merge(part)
		first = false
	assert_false(first, "model ciała wczytany")
	var mid := box.get_center()
	var top := minf(box.end.y, mid.y + 0.3)
	for p: Vector3 in [mid, Vector3(box.position.x, mid.y, mid.z), Vector3(box.end.x, mid.y, mid.z),
			Vector3(mid.x, mid.y, box.position.z), Vector3(mid.x, mid.y, box.end.z), Vector3(mid.x, top, mid.z)]:
		targets.append(Vector3(p.x, maxf(p.y, _world.enemies.ground_height(p.x, p.z) + 0.3), p.z))
	var wolf_targets: Array[Vector3] = []
	for s: Node3D in _quest.get_node("Wilki_stanowiska").get_children():
		var at := s.global_position
		wolf_targets.append(Vector3(at.x, _world.enemies.ground_height(at.x, at.z) + 0.9, at.z))
	var eyes := _farm_eyes(space)
	assert_gt(eyes.size(), 100, "punkty widzenia na działkach")
	var blockers: Array[Node] = [hut, cover]
	var body_seen := _count_seeing(space, eyes, targets, blockers)
	var wolves_seen := _count_seeing(space, eyes, wolf_targets, blockers)
	print("    farmy: punktów %d, widzi ciało %d, widzi wilka (0,9 m) %d" % [eyes.size(), body_seen, wolves_seen])
	assert_eq(body_seen, 0, "ciało niewidoczne z farm i wybiegów")
	# Wilki „w miarę możliwości”.
	assert_lt(float(wolves_seen), eyes.size() * 0.03, "wilki widać najwyżej z pojedynczych miejsc")


## Liczba punktów widzenia, z których widać którykolwiek cel (zasłaniają tylko chata, osłona i teren).
func _count_seeing(space: PhysicsDirectSpaceState3D, eyes: Array[Vector3], targets: Array[Vector3], blockers: Array[Node]) -> int:
	var count := 0
	for e in eyes:
		for t in targets:
			var skip: Array[RID] = [_world.player.get_rid()]
			var hidden := false
			for i in 12:
				var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(e, t, 1, skip))
				if hit.is_empty():
					break
				var n := hit["collider"] as Node
				if n != null and (n.get_class() == "Terrain3D" or blockers.any(func(b: Node) -> bool: return b.is_ancestor_of(n))):
					hidden = true
					break
				skip.append(hit["rid"])
			if not hidden:
				count += 1
				break
	return count


## Szczątki nie przecinają istniejących płotów i mieszczą się przed ścianą świata.
func test_body_clear_of_fences_and_wall() -> void:
	var corpse := _quest.marker("Cialo")
	var box := AABB()
	var first := true
	for m: Node in corpse.find_children("*", "VisualInstance3D", true, false):
		var vi := m as VisualInstance3D
		if vi.get_aabb().size.y < 0.04:
			continue
		var part := vi.global_transform * vi.get_aabb()
		box = part if first else box.merge(part)
		first = false
	assert_gt(box.position.x, -99.5, "ciało przed ścianą świata")
	var hit: Array[String] = []
	for field: Node in _world.get_node("Gospodarstwo/PlotyPol").get_children():
		for f: Node in field.get_children():
			for m: Node in f.find_children("*", "VisualInstance3D", true, false):
				var part := (m as VisualInstance3D).global_transform * (m as VisualInstance3D).get_aabb()
				if part.intersects(box.grow(0.1)):
					hit.append(String(f.get_path()))
	assert_eq(hit.size(), 0, "płot nie przechodzi przez ciało: %s" % str(hit))


## Oczy gracza (1,56 m) co 1,5 m: obszar gospodarstw (Pola/Dzialka_10..16 z drogami i płotami między nimi,
## z pasem 2 m) oraz ogrodzone pola przy chacie (Gospodarstwo/PlotyPol — wybiegi), tylko tam, gdzie da się stanąć.
func _farm_eyes(space: PhysicsDirectSpaceState3D) -> Array[Vector3]:
	var area := AABB()
	var first := true
	for plot: Node in _world.get_node("Pola").get_children():
		var number := String(plot.name).get_slice("_", 1).to_int()
		if not String(plot.name).begins_with("Dzialka_") or number < 10 or number > 16:
			continue
		for m: Node in plot.find_children("*", "VisualInstance3D", true, false):
			var part := (m as VisualInstance3D).global_transform * (m as VisualInstance3D).get_aabb()
			area = part if first else area.merge(part)
			first = false
	area = area.grow(2.0)
	var yards: Array[PackedVector2Array] = []
	for field: Node in _world.get_node("Gospodarstwo/PlotyPol").get_children():
		var posts := field.get_children()
		posts.sort_custom(func(a: Node, b: Node) -> bool: return String(a.name).get_slice("_", 1).to_int() < String(b.name).get_slice("_", 1).to_int())
		var outline := PackedVector2Array()
		for f: Node3D in posts:
			outline.append(Vector2(f.global_position.x, f.global_position.z))
		yards.append(outline)
	var out: Array[Vector3] = []
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.35
	capsule.height = 1.7
	var x := -99.0
	while x <= area.end.x:
		var z := 0.0
		while z <= area.end.z:
			var flat := Vector2(x, z)
			var farm := x >= area.position.x and z >= area.position.z
			if farm or yards.any(func(o: PackedVector2Array) -> bool: return Geometry2D.is_point_in_polygon(flat, o)):
				var p := Vector3(x, _world.enemies.ground_height(x, z), z)
				var q := PhysicsShapeQueryParameters3D.new()
				q.shape = capsule
				q.collision_mask = 1
				q.transform = Transform3D(Basis.IDENTITY, p + Vector3.UP * 1.15)
				q.exclude = [_world.player.get_rid()]
				if space.intersect_shape(q, 6).all(func(r: Dictionary) -> bool: return (r["collider"] as Object).get_class() == "Terrain3D"):
					out.append(p + Vector3.UP * 1.56)
			z += 1.5
		x += 1.5
	return out
