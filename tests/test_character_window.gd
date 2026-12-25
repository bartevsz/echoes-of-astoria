extends GutTest

## Okno postaci: karta dla każdej z 7 zdolności, portret 3D z głową i bronią gracza, brak renderowania po
## zamknięciu, instancja portretu budowana raz, drzewo perków po wybraniu karty, blokada wejścia i kursor.


func _stage() -> Dictionary:
	var stage := (load("res://scenes/test_stage_1a.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(stage)
	await _frames(3)
	var player := stage.get_node("Player") as PlayerController
	var hud := stage.get_node("BasicHUD") as BasicHUD
	return {"root": stage, "player": player, "hud": hud, "win": hud.character_window}


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame
		await tree.process_frame


func _cleanup(a: Dictionary) -> void:
	(a["win"] as CharacterWindow).set_open(false)
	(a["root"] as Node).queue_free()
	await tree.process_frame
	assert_false(CombatInput.is_ui_blocked(), "po sprzątaniu wejście wolne")


func test_every_ability_has_card_with_icon_and_buttons() -> void:
	var a := await _stage()
	var win := a["win"] as CharacterWindow
	var p := a["player"] as PlayerController
	assert_eq(win.ability_rows.size(), CharacterProgression.ALL_ATTRIBUTES.size(), "7 kart")
	win.set_open(true)
	assert_true(CombatInput.is_ui_blocked(), "okno blokuje wejście")
	for ab: StringName in CharacterProgression.ALL_ATTRIBUTES:
		var row: Dictionary = win.ability_rows[ab]
		var card := row["card"] as CharacterWindow.AbilityCard
		assert_not_null(card.icon, "ikona %s" % ab)
		assert_eq(card.clickable, CharacterWindow.PERK_ABILITIES.has(ab), "klikalne tylko karty z perkami: %s" % ab)
		assert_eq((row["name"] as Label).text, CharacterProgression.ability_name(ab))
		assert_eq((row["value"] as Label).text, "10 / 70")
		assert_false((row["effect"] as Label).text.is_empty(), "efekt %s" % ab)
		assert_almost_eq((row["bar"] as ProgressBar).value, 10.0, 0.01)
	p.progression.level_up(1)
	(win.ability_rows[&"atletyka"]["plus5"] as Button).pressed.emit()
	assert_eq((win.ability_rows[&"atletyka"]["value"] as Label).text, "15 / 70")
	assert_almost_eq((win.ability_rows[&"atletyka"]["bar"] as ProgressBar).value, 15.0, 0.01)
	assert_true((win.ability_rows[&"atletyka"]["plus"] as Button).disabled, "bez punktów nieaktywny")
	assert_almost_eq(win.hp_bar.value, p.current_hp, 0.01, "pasek zdrowia")
	p.hp_changed.emit(50.0, p.max_hp)
	assert_true(win.hp_label.text.begins_with("Zdrowie 50 / "), win.hp_label.text)
	await _cleanup(a)


func test_portrait_has_head_and_weapon_and_stops_rendering() -> void:
	var a := await _stage()
	var win := a["win"] as CharacterWindow
	var p := a["player"] as PlayerController
	var wc := p.weapon_controller as MeleeWeaponController
	var portrait := win.portrait
	assert_null(portrait.viewport, "scena portretu powstaje dopiero przy otwarciu")
	wc.equip_weapon(&"axe")
	win.set_open(true)
	await _frames(2)
	assert_true(portrait.is_rendering(), "otwarte okno: viewport renderuje")
	assert_true(portrait.viewport.own_world_3d, "własny świat 3D")
	var body := portrait.animator
	assert_not_null(body.skeleton.get_node_or_null("PlayerHead"), "siatka głowy modelu gracza")
	assert_null(body.skeleton.get_node_or_null("HeadHider"), "głowa nie jest ukrywana")
	assert_eq(portrait.weapon_id, &"axe", "aktualnie założona broń")
	assert_eq(portrait.weapon_nodes().size(), 1)
	assert_true((portrait.weapon_nodes()[0].get_parent() as Node) == body.get_right_hand_socket(), "broń w prawej dłoni")
	for n in body.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh != null and mi.get_active_material(0) is ShaderMaterial:
			assert_almost_eq(float((mi.get_active_material(0) as ShaderMaterial).get_shader_parameter("z_scale")), 1.0, 1e-4, "zwykła głębia: %s" % mi.name)
	# Materiały w grze bez zmian.
	var game_head := p.body_animator.skeleton.get_node("PlayerHead") as MeshInstance3D
	assert_lt(float((game_head.get_active_material(0) as ShaderMaterial).get_shader_parameter("z_scale")), 0.5, "FPP nietknięte")

	var yaw := portrait.turntable.rotation.y
	var drag := InputEventMouseButton.new()
	drag.button_index = MOUSE_BUTTON_LEFT
	drag.pressed = true
	portrait._gui_input(drag)
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(50.0, 0.0)
	portrait._gui_input(motion)
	assert_gt(absf(portrait.turntable.rotation.y - yaw), 0.3, "przeciąganie obraca")
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	var dist := portrait.distance
	portrait._gui_input(wheel)
	assert_lt(portrait.distance, dist, "kółko przybliża")

	var viewport := portrait.viewport
	win.set_open(false)
	assert_false(portrait.is_rendering(), "po zamknięciu UPDATE_DISABLED")
	assert_eq(viewport.render_target_update_mode, SubViewport.UPDATE_DISABLED)
	assert_eq(portrait.animator.process_mode, Node.PROCESS_MODE_DISABLED, "bez animowania")

	wc.equip_weapon(&"dagger")
	win.set_open(true)
	await _frames(1)
	assert_true(portrait.viewport == viewport and portrait.animator == body, "instancja budowana raz")
	assert_eq(portrait.weapon_nodes().size(), 1, "jeden sztylet (W4)")
	await _cleanup(a)


func _key(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.physical_keycode = code
	ev.keycode = code
	ev.pressed = true
	Input.parse_input_event(ev)
	await _frames(2)
	var up := ev.duplicate() as InputEventKey
	up.pressed = false
	Input.parse_input_event(up)
	await _frames(1)


func _click_card(win: CharacterWindow, ab: StringName) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	(win.ability_rows[ab]["card"] as CharacterWindow.AbilityCard)._gui_input(click)


func test_each_perk_card_opens_its_tree_buys_perk_and_returns() -> void:
	var a := await _stage()
	var win := a["win"] as CharacterWindow
	var p := a["player"] as PlayerController
	var prog := p.progression
	prog.level_up(12)
	win.set_open(true)
	assert_false(win.open_perks(&"sila"), "Siła nie ma drzewa")
	_click_card(win, &"sila")
	assert_false(win.is_perk_tree_open(), "karta główna nie otwiera drzewa")
	for ab: StringName in CharacterWindow.PERK_ABILITIES:
		assert_true(win.spend_on_ability(ab, 15), "punkty w %s" % ab)
		_click_card(win, ab)
		await _frames(1)
		assert_true(win.is_perk_tree_open(), "drzewo %s" % ab)
		assert_eq(win.perk_view.ability, ab)
		assert_false(win.portrait.is_rendering(), "pod drzewem portret nie renderuje")
		var bought := &""
		for pid: StringName in win.perk_view.node_ids():
			if prog.can_unlock_perk(pid):
				bought = pid
				break
		assert_ne(bought, &"", "jest perk do kupienia: %s" % ab)
		var points := prog.perk_points
		win.perk_view.node_button(bought).pressed.emit()
		assert_true(prog.is_perk_unlocked(bought), "kupiony %s" % bought)
		assert_eq(prog.perk_points, points - CharacterProgression.perk_cost())
		win.perk_view.closed.emit()
		assert_false(win.is_perk_tree_open(), "powrót z drzewa")
		assert_true(win.portrait.is_rendering(), "portret wraca")
		assert_true(win.points_label.text.ends_with("Punkty perków: %d" % prog.perk_points), win.points_label.text)
		assert_eq((win.ability_rows[ab]["value"] as Label).text, "25 / 70")
	await _cleanup(a)


func test_escape_closes_tree_first_then_window() -> void:
	var a := await _stage()
	var win := a["win"] as CharacterWindow
	win.set_open(true)
	win.open_perks(&"aparycja")
	await _frames(1)
	await _key(KEY_ESCAPE)
	assert_false(win.is_perk_tree_open(), "pierwszy Esc zamyka drzewo")
	assert_true(win.is_open(), "okno zostaje")
	assert_true(CombatInput.is_ui_blocked(), "wejście gracza nadal zablokowane")
	await _key(KEY_ESCAPE)
	assert_false(win.is_open(), "drugi Esc zamyka okno")
	assert_false(CombatInput.is_ui_blocked())
	win.set_open(true)
	win.open_perks(&"budowa")
	win.set_open(false)
	assert_false(win.is_perk_tree_open(), "zamknięcie okna chowa drzewo")
	assert_false(win.portrait.is_rendering())
	assert_false(CombatInput.is_ui_blocked())
	await _cleanup(a)
