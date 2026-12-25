extends GutTest

## Widok drzew perków (PerkTreeView): komplet węzłów z data/perks.json, układ i ikony, stany
## zablokowany/dostępny/wykupiony, zakup przez CharacterProgression, przełączanie, zamykanie,
## skalowanie i brak pracy po ukryciu.

var _view: PerkTreeView = null
var _prog: CharacterProgression = null


func before_each() -> void:
	_prog = CharacterProgression.new()
	_view = PerkTreeView.new()
	tree.root.add_child(_view)
	_view.setup(&"wiara", _prog)
	await tree.process_frame
	await tree.process_frame


func after_each() -> void:
	_view.queue_free()
	await tree.process_frame


func _key(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = true
	_view._input(ev)


func test_kazdy_perk_ma_dokladnie_jeden_wezel_z_ikona() -> void:
	var seen: Dictionary = {}
	for ab: StringName in PerkTreeView.ORDER:
		_view.setup(ab, _prog)
		var layout: Dictionary = PerkTreeView.layout()["trees"][String(ab)]
		var here := _view.node_ids()
		assert_eq((layout["nodes"] as Dictionary).size(), here.size(), "układ %s bez nadmiarowych węzłów" % ab)
		for pid: StringName in here:
			assert_false(seen.has(pid), "powtórzony węzeł %s" % pid)
			seen[pid] = true
			assert_eq(CharacterProgression.perk_info(pid)["ability"], ab, "perk w drzewie swojej zdolności")
			assert_true((layout["bolts"] as Dictionary).has(String(pid)), "błyskawica do %s" % pid)
			assert_true(ResourceLoader.exists("res://assets/ui/perks/%s.svg" % pid), "ikona %s" % pid)
	for pid: StringName in CharacterProgression.all_perk_ids():
		assert_true(seen.has(pid), "brak węzła %s" % pid)
	assert_eq(seen.size(), CharacterProgression.all_perk_ids().size(), "liczba węzłów = liczba perków")


func test_wezly_nie_nachodza_na_siebie_i_mieszcza_sie_na_ekranie() -> void:
	for ab: StringName in PerkTreeView.ORDER:
		_view.setup(ab, _prog)
		var ids := _view.node_ids()
		for i in ids.size():
			var a := _view.node_button(ids[i])
			assert_true(Rect2(Vector2.ZERO, PerkTreeView.DESIGN).encloses(Rect2(a.position, a.size)), "%s na ekranie" % ids[i])
			for j in range(i + 1, ids.size()):
				var b := _view.node_button(ids[j])
				assert_true(a.position.distance_to(b.position) >= a.size.x, "%s nie nachodzi na %s" % [ids[i], ids[j]])


func test_stany_blokady_i_zakup() -> void:
	assert_eq(_view.state_of(&"wiara_b1"), 0, "bez punktów perków zablokowany")
	assert_false(_view.buy(&"wiara_b1"))
	assert_true(String(_view.tip_data(&"wiara_b1")["status"]).contains("brak punktów"), "powód: punkty")
	_prog.level_up(3)
	await tree.process_frame
	assert_eq(_view.state_of(&"wiara_b1"), 1, "po awansie dostępny (Wiara 10)")
	assert_eq(_view.state_of(&"wiara_b2"), 0, "Wychłodzenie wymaga poziomu 30")
	assert_true(String(_view.tip_data(&"wiara_b2")["status"]).contains("Wiara 30"), "powód: poziom zdolności")
	var points := _prog.perk_points
	(_view.node_button(&"wiara_b1") as Button).pressed.emit()
	assert_true(_prog.is_perk_unlocked(&"wiara_b1"), "kliknięcie wykupuje")
	assert_eq(_prog.perk_points, points - CharacterProgression.perk_cost(), "koszt pobrany")
	assert_eq(_view.state_of(&"wiara_b1"), 2, "wykupiony")
	assert_false(_view.buy(&"wiara_b1"), "nie można wykupić drugi raz")
	_prog.level_up(10)
	_prog.allocate_attribute(&"wiara", 50)
	assert_eq(_view.state_of(&"wiara_b3"), 0, "brak poprzedniego perka")
	assert_true(String(_view.tip_data(&"wiara_b3")["status"]).contains("Wychłodzenie"), "powód: poprzedni perk")


func test_przelaczanie_i_zamykanie() -> void:
	var changes: Array = []
	var closes: Array = []
	_view.ability_changed.connect(func(a: StringName) -> void: changes.append(a))
	_view.closed.connect(func() -> void: closes.append(true))
	_key(KEY_E)
	assert_eq(_view.ability, &"aparycja", "E: następne (zawijanie)")
	_key(KEY_Q)
	assert_eq(_view.ability, &"wiara", "Q: poprzednie")
	_key(KEY_LEFT)
	assert_eq(_view.ability, &"koncentracja", "strzałka w lewo")
	_key(KEY_RIGHT)
	assert_eq(_view.ability, &"wiara", "strzałka w prawo")
	assert_eq(changes.size(), 4, "sygnał ability_changed")
	_key(KEY_ESCAPE)
	assert_eq(closes.size(), 1, "Esc zamyka")
	_view._back.pressed.emit()
	assert_eq(closes.size(), 2, "przycisk zamyka")


func test_fokus_klawiatury() -> void:
	await tree.process_frame
	var first := tree.root.gui_get_focus_owner()
	assert_true(first is Button and _view.is_ancestor_of(first), "fokus na węźle po otwarciu")
	_view.node_button(&"wiara_a1").grab_focus()
	_key(KEY_W)
	assert_eq(tree.root.gui_get_focus_owner(), _view.node_button(&"wiara_a2"), "W: węzeł wyżej")


func test_skalowanie_i_bezczynnosc_po_ukryciu() -> void:
	for res: Vector2 in [Vector2(1152, 648), Vector2(2560, 1440), Vector2(1600, 1200)]:
		_view.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
		_view.size = res
		await tree.process_frame
		var stage: Control = _view._stage
		var used := Rect2(stage.position, PerkTreeView.DESIGN * stage.scale)
		assert_true(Rect2(Vector2.ZERO, res).grow(1.0).encloses(used), "całość widoczna przy %s" % res)
		assert_true(is_equal_approx(used.size.x, res.x) or is_equal_approx(used.size.y, res.y), "wypełnia ekran przy %s" % res)
		assert_true(_view._background.size.is_equal_approx(res), "tło na cały widok przy %s" % res)
	assert_true(_view.is_processing())
	_view.visible = false
	assert_false(_view.is_processing(), "ukryty widok nie przetwarza klatek")
	assert_false(_view.is_processing_input(), "ani wejścia")
	_view.visible = true
	assert_true(_view.is_processing())


func _mouse(at: Vector2, pressed: Variant) -> void:
	var ev: InputEventMouse = InputEventMouseMotion.new()
	if pressed != null:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = pressed
		ev = click
	ev.position = at
	ev.global_position = at
	tree.root.push_input(ev, true)


func test_mysz_pokazuje_dymek_i_wykupuje() -> void:
	_prog.level_up(2)
	await tree.process_frame
	var node := _view.node_button(&"wiara_c1")
	var at := node.get_global_transform() * (node.size * 0.5)
	_mouse(at, null)
	await tree.process_frame
	assert_true(_view._tip.visible, "najechanie pokazuje dymek")
	assert_eq((_view._tip_labels["name"] as Label).text, "Żar")
	_mouse(at, true)
	_mouse(at, false)
	await tree.process_frame
	assert_true(_prog.is_perk_unlocked(&"wiara_c1"), "kliknięcie myszą wykupuje")


func test_setup_przed_dodaniem_i_ukrycie_warstwy() -> void:
	var layer := CanvasLayer.new()
	var view := PerkTreeView.new()
	view.setup(&"budowa", _prog)
	layer.visible = false
	layer.add_child(view)
	tree.root.add_child(layer)
	await tree.process_frame
	assert_eq(view.node_ids().size(), 14, "budowa: 14 węzłów")
	assert_false(view.is_processing(), "w ukrytej warstwie nie pracuje")
	_prog.level_up(1)
	layer.visible = true
	await tree.process_frame
	await tree.process_frame
	assert_true(view.is_processing(), "po pokazaniu warstwy pracuje")
	assert_eq(view._subtitle.text, "Poziom zdolności 10    Punkty perków: 1", "nagłówek odświeżony po pokazaniu")
	layer.visible = false
	assert_false(view.is_processing())
	layer.queue_free()
