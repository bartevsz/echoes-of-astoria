extends GutTest

## Mikstura lecząca pod E (decyzje użytkownika 23.12): na razie nieskończona, leczy część maks. HP rozłożoną w czasie.

var _root: Node3D = null


func _player() -> PlayerController:
	_root = Node3D.new()
	tree.root.add_child(_root)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(20.0, 1.0, 20.0)
	col.shape = box
	col.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(col)
	_root.add_child(floor_body)
	var p := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	_root.add_child(p)
	p.combat_input = AiCombatInput.new()
	p.set_process_unhandled_input(false)
	p.global_position = Vector3(0.0, 0.05, 0.0)
	await tree.physics_frame
	p.set_physics_process(false)  # czas mikstury liczy test, krokami _tick_potion
	return p


func _cleanup() -> void:
	_root.queue_free()
	await tree.process_frame


func _run(p: PlayerController, sec: float) -> void:
	for _i in roundi(sec / 0.05):
		p._tick_potion(0.05)


func test_potion_key_is_e() -> void:
	assert_true(InputMap.has_action(&"mikstura"), "akcja mikstura w InputMap")
	assert_eq((InputMap.action_get_events(&"mikstura")[0] as InputEventKey).physical_keycode, KEY_E, "mikstura pod klawiszem E")


func test_potion_heals_over_time() -> void:
	var p := await _player()
	var log: Array = []
	p.potion_used.connect(func(h: float, r: int) -> void: log.append([h, r]))
	var amount := p.max_hp * CombatTuning.value("potion", "heal_fraction", 0.4)
	var dur := CombatTuning.value("potion", "heal_duration_sec", 4.0)
	var start := p.max_hp * 0.2
	p.current_hp = start
	assert_almost_eq(p.drink_potion(), amount, 0.01, "zapowiada całe leczenie")
	assert_almost_eq(p.current_hp, start, 0.01, "w chwili wypicia HP się nie zmienia")
	assert_eq(int(log[0][1]), -1, "nieskończone mikstury")
	_run(p, dur * 0.5)
	assert_almost_eq(p.current_hp, start + amount * 0.5, amount * 0.03, "po połowie czasu połowa leczenia")
	assert_eq(p.drink_potion(), 0.0, "druga mikstura nie nakłada się na działającą")
	_run(p, dur * 0.5 + 0.2)
	assert_almost_eq(p.current_hp, start + amount, 0.05, "po całym czasie pełne leczenie")
	_run(p, 1.0)
	assert_almost_eq(p.current_hp, start + amount, 0.05, "potem leczenie ustaje")
	await _cleanup()


func test_potion_ticks_in_physics_step() -> void:
	var p := await _player()
	p.current_hp = p.max_hp * 0.2
	p.drink_potion()
	p.set_physics_process(true)
	for _i in 10:
		await tree.physics_frame
	assert_gt(p.current_hp, p.max_hp * 0.2, "mikstura leczy w zwykłym kroku fizyki gracza")
	await _cleanup()


func test_potion_limits_death_and_refill() -> void:
	var p := await _player()
	assert_eq(p.drink_potion(), 0.0, "przy pełnym HP nic nie wypija")
	assert_false(p.is_healing())
	p.current_hp = p.max_hp * 0.9
	p.drink_potion()
	_run(p, 6.0)
	assert_almost_eq(p.current_hp, p.max_hp, 0.001, "nie przekracza maks. HP")
	for _i in 20:
		p._potion_cooldown_until_msec = 0
		p.current_hp = 1.0
		assert_gt(p.drink_potion(), 0.0, "mikstury się nie kończą")
		_run(p, 6.0)
	p._potion_cooldown_until_msec = 0
	p.current_hp = 1.0
	p.drink_potion()
	p.current_hp = 0.0
	p._die()
	assert_false(p.is_healing(), "śmierć przerywa leczenie")
	assert_eq(p.drink_potion(), 0.0, "martwy gracz nie pije")
	await _cleanup()
