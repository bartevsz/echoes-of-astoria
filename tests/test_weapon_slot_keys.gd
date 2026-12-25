extends GutTest

## Klawisze 1–4 wybierają broń bezpośrednio: 1 sztylety, 2 miecz 1H, 3 miecz 2H, 4 topór.

func test_slot_actions_bound_to_keys_1_to_4() -> void:
	var expected := [KEY_1, KEY_2, KEY_3, KEY_4]
	for i in 4:
		var action := StringName("bron_%d" % (i + 1))
		assert_true(InputMap.has_action(action), "akcja %s istnieje" % action)
		var found := false
		for ev in InputMap.action_get_events(action):
			if ev is InputEventKey and (ev as InputEventKey).physical_keycode == expected[i]:
				found = true
		assert_true(found, "%s pod klawiszem %d" % [action, i + 1])


func test_slot_selects_weapon() -> void:
	var scene: Node = load("res://scenes/test_stage_1a.tscn").instantiate()
	tree.root.add_child(scene)
	await tree.process_frame
	var wc: MeleeWeaponController = scene.find_children("*", "MeleeWeaponController", true, false)[0]
	var player: PlayerController = scene.find_children("*", "PlayerController", true, false)[0]
	var ids := [WeaponDatabase.DAGGER, WeaponDatabase.SWORD_1H, WeaponDatabase.SWORD_2H, WeaponDatabase.AXE]
	for slot in [3, 0, 2, 1]:
		player.weapon_slot_requested.emit(slot)
		assert_eq(wc.equipped_weapon_id, ids[slot], "slot %d -> %s" % [slot, ids[slot]])
	assert_false(wc.select_weapon_slot(1), "ta sama broń nie przeładowuje")
	assert_false(wc.select_weapon_slot(7), "slot spoza zakresu")
	scene.queue_free()
	await tree.process_frame
