extends GutTest

## Menu pauzy: ESC, jedno menu, okna mają pierwszeństwo, pauza zatrzymuje AI, fizykę i animacje, po wznowieniu
## wejście, czas i tryby węzłów wracają, a blok i atak działają.

const Gfx := preload("res://scripts/settings/graphics_settings.gd")
const GameClock := preload("res://scripts/settings/game_clock.gd")
const PATH := "user://test_menu_grafiki.cfg"
const ARENA := "res://scenes/world/pentagram_arena.tscn"


class Ticker extends Node3D:
	var physics := 0
	var frames := 0
	func _process(_d: float) -> void:
		frames += 1
	func _physics_process(_d: float) -> void:
		physics += 1


var _settings: Node = null


func before_each() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))
	_settings = Gfx.new()
	_settings.save_path = PATH
	tree.root.add_child(_settings)


func after_each() -> void:
	_settings.menu.close()
	tree.paused = false
	Engine.time_scale = 1.0
	_settings.restore_defaults()
	_settings.free()
	CombatInput.ui_block_count = 0
	for a: StringName in [&"attack_light", &"blok"]:
		Input.action_release(a)


func _frames(n: int) -> void:
	for i in n:
		await tree.physics_frame
		await tree.process_frame


func _esc() -> void:
	for pressed: bool in [true, false]:
		var e := InputEventKey.new()
		e.keycode = KEY_ESCAPE
		e.physical_keycode = KEY_ESCAPE
		e.pressed = pressed
		Input.parse_input_event(e)
		Input.flush_buffered_events()


func _key(code: Key) -> void:
	for pressed: bool in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = pressed
		Input.parse_input_event(e)
		Input.flush_buffered_events()


func test_esc_opens_and_closes_one_menu() -> void:
	var menu: CanvasLayer = _settings.menu
	assert_false(menu.is_open())
	assert_eq(tree.root.find_children("*", "CanvasLayer", true, false).filter(
			func(n: Node) -> bool: return n.get_script() == menu.get_script()).size(), 1, "autoload nie dokłada drugiego menu")
	_esc()
	assert_true(menu.is_open(), "ESC otwiera")
	assert_true(tree.paused, "gra stoi")
	assert_eq(menu.resume_button, tree.root.gui_get_focus_owner(), "zaznaczone Wznów")
	menu.open()
	assert_eq(CombatInput.ui_block_count, 1, "drugie otwarcie nic nie dokłada")
	assert_eq(tree.root.find_children("*", "CanvasLayer", true, false).filter(
			func(n: Node) -> bool: return n.get_script() == menu.get_script()).size(), 1, "jedna instancja")
	_esc()
	assert_false(menu.is_open(), "ESC zamyka")
	assert_false(tree.paused)
	await _frames(4)
	assert_eq(CombatInput.ui_block_count, 0, "blokada zdjęta")


func test_second_settings_node_adds_no_menu() -> void:
	var second := Gfx.new()
	second.save_path = PATH
	tree.root.add_child(second)
	assert_true(second.menu == null, "drugi węzeł ustawień bez menu")
	assert_eq(tree.get_nodes_in_group(&"pause_menu").size(), 1, "jedno menu w drzewie")
	_esc()
	assert_true(_settings.menu.is_open())
	_esc()
	assert_false(_settings.menu.is_open())
	second.free()


func test_screens_keyboard_and_quit_confirm() -> void:
	var menu: CanvasLayer = _settings.menu
	var quits := [0]
	menu.quit_action = func() -> void: quits[0] += 1
	_esc()
	await _frames(3)  # układ kontenerów musi się policzyć, zanim strzałki znajdą sąsiada
	_key(KEY_DOWN)
	assert_eq(tree.root.gui_get_focus_owner(), menu.settings_button, "strzałka w dół")
	_key(KEY_ENTER)
	assert_true(menu.settings_box.visible, "Enter otwiera ustawienia")
	await _frames(3)
	assert_eq(tree.root.gui_get_focus_owner(), menu.rows["profil"])
	_key(KEY_LEFT)
	assert_eq(_settings.values["profil"], "srednie", "lewo: poprzedni profil")
	_key(KEY_RIGHT)
	_key(KEY_RIGHT)
	assert_eq(_settings.values["profil"], "ultra")
	for row: String in menu.rows:
		var before: Variant = _settings.values[row]
		menu.step(1, row)
		assert_ne(_settings.values[row], before, "wiersz %s coś zmienia" % row)
	assert_eq(_settings.values["profil"], "wlasne")
	menu.defaults_button.pressed.emit()
	assert_eq(_settings.values["profil"], "wysokie", "przywróć domyślne")
	_esc()
	assert_true(menu.is_open() and menu.main_box.visible, "ESC z ustawień wraca do menu")
	menu.quit_button.pressed.emit()
	assert_true(menu.confirm_box.visible, "pytanie przed wyjściem")
	assert_eq(tree.root.gui_get_focus_owner(), menu.confirm_no, "domyślnie Nie")
	_esc()
	assert_true(menu.main_box.visible)
	assert_eq(quits[0], 0)
	menu.quit_button.pressed.emit()
	menu.confirm_yes.pressed.emit()
	assert_eq(quits[0], 1, "Tak kończy grę")


func test_pause_stops_physics_animation_status_and_restores_modes() -> void:
	var menu: CanvasLayer = _settings.menu
	var stage := Node3D.new()
	tree.root.add_child(stage)
	var ticker := Ticker.new()
	stage.add_child(ticker)
	var body := RigidBody3D.new()
	stage.add_child(body)
	var target := Ticker.new()
	stage.add_child(target)
	var status := StatusEffectSystem.new()
	stage.add_child(status)
	var feedback := CombatFeedback.new()
	stage.add_child(feedback)
	var sound := AudioStreamPlayer.new()
	sound.stream = AudioStreamGenerator.new()
	feedback.add_child(sound)
	sound.play()
	var anim := AnimationPlayer.new()
	stage.add_child(anim)
	var lib := AnimationLibrary.new()
	var clip := Animation.new()
	clip.length = 10.0
	lib.add_animation(&"a", clip)
	anim.add_animation_library(&"", lib)
	anim.play(&"a")
	status.apply_freeze(target, 0.5)
	await _frames(3)
	menu.open()
	var at := [ticker.physics, ticker.frames, body.global_position.y, anim.current_animation_position, GameClock.msec()]
	var frozen := target.process_mode
	for i in 60:
		await tree.physics_frame
	await tree.create_timer(0.3, true, false, true).timeout
	assert_eq([ticker.physics, ticker.frames, body.global_position.y, anim.current_animation_position, GameClock.msec()], at, "wszystko stoi")
	assert_eq(target.process_mode, frozen, "zamrożenie nie upływa w pauzie")
	assert_false(status.can_process(), "statusy stoją")
	assert_false(feedback.can_process(), "efekty walki stoją")
	assert_true(sound.stream_paused, "dźwięk wstrzymany")
	assert_eq(Engine.time_scale, 0.0, "czas shaderów stoi")
	menu.close()
	assert_eq(Engine.time_scale, 1.0)
	assert_eq(status.process_mode, Node.PROCESS_MODE_ALWAYS, "tryb przywrócony")
	assert_eq(feedback.process_mode, Node.PROCESS_MODE_ALWAYS)
	assert_false(sound.stream_paused, "dźwięk gra dalej")
	await _frames(60)
	assert_gt(ticker.physics, at[0], "fizyka rusza")
	assert_lt(body.global_position.y, at[2], "ciało spada")
	assert_eq(target.process_mode, Node.PROCESS_MODE_INHERIT, "zamrożenie dokończone po wznowieniu")
	stage.queue_free()
	await tree.process_frame


func test_hitstop_does_not_leak() -> void:
	HitStop.enabled = true
	HitStop.request(0.1)
	_settings.menu.open()
	_settings.menu.close()
	assert_eq(Engine.time_scale, 1.0, "po pauzie w trakcie hit-stopu czas normalny")
	assert_false(HitStop.active)
	HitStop.enabled = false


func test_character_window_takes_esc_first() -> void:
	var menu: CanvasLayer = _settings.menu
	var window := CharacterWindow.new()
	tree.root.add_child(window)
	window.set_open(true)
	_esc()
	assert_false(window.visible, "okno zamknięte")
	assert_false(menu.is_open(), "to samo wciśnięcie nie otwiera menu")
	_esc()
	assert_true(menu.is_open(), "następne otwiera")
	menu.close()
	window.free()
	var map := WorldMapOverlay.new()
	tree.root.add_child(map)
	map.set_open(true)
	_esc()
	assert_false(map.visible, "ESC zamyka mapę")
	assert_false(menu.is_open())
	map.free()


func test_dialogue_keeps_esc() -> void:
	var box: CanvasLayer = load("res://scripts/ui/dialogue_box.gd").new()
	tree.root.add_child(box)
	box.capturing = true
	var skipped := [0]
	box.skip_requested.connect(func() -> void: skipped[0] += 1)
	_esc()
	assert_eq(skipped[0], 1, "rozmowa dostaje ESC")
	assert_false(_settings.menu.is_open())
	box.free()


func test_arena_pause_and_resume_attack_and_block() -> void:
	var arena := (load(ARENA) as PackedScene).instantiate()
	tree.root.add_child(arena)
	await _frames(20)
	var player: PlayerController = null
	for n: Node in arena.find_children("*", "CharacterBody3D", true, false):
		if n is PlayerController and (n as PlayerController).team_group == &"player":
			player = n
	assert_true(player != null, "gracz w arenie")
	player.god_mode = true
	var menu: CanvasLayer = _settings.menu
	_esc()
	assert_true(menu.is_open(), "ESC działa w arenie")
	var positions: Array = tree.get_nodes_in_group(&"enemies").map(func(n: Node) -> Vector3: return (n as Node3D).global_position)
	Input.action_press(&"attack_light")
	await _frames(20)
	assert_eq(tree.get_nodes_in_group(&"enemies").map(func(n: Node) -> Vector3: return (n as Node3D).global_position), positions, "AI stoi")
	assert_false(player.weapon_controller.is_busy_attacking(), "klik w menu nie atakuje")
	menu.close()
	await _frames(5)
	assert_true(CombatInput.is_ui_blocked(), "trzymany przycisk: wejście dalej zablokowane")
	assert_false(player.combat_input.is_pressed(&"attack_light"))
	Input.action_release(&"attack_light")
	await _frames(5)
	assert_false(CombatInput.is_ui_blocked(), "po puszczeniu gracz sterowalny")
	Input.action_press(&"blok")
	await _frames(20)
	assert_true(player.weapon_controller.is_blocking(), "blok działa po wznowieniu")
	Input.action_release(&"blok")
	await _frames(30)
	var stamina_before: float = player.stamina.current
	Input.action_press(&"attack_light")
	await _frames(3)
	Input.action_release(&"attack_light")
	await _frames(20)
	assert_lt(player.stamina.current, stamina_before, "atak po wznowieniu zużywa kondycję")
	arena.queue_free()
	await tree.process_frame
