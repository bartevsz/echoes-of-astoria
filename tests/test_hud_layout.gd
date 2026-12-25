extends GutTest

## HUD wg claude/hud.md: układ (paski dół-środek, poziom góra-środek), napisy trafień bez nachodzenia, kolory
## krytyka i żywiołów, słabszy cios, wygaszanie combo (czas i zmiana wroga), plama przy obrażeniach, pole akcji,
## pasek życia wroga w walce, ikona mikstury (G7) i znaczniki uników (W1).

const BasicHud := preload("res://scripts/ui/basic_hud.gd")
const HitPopups := preload("res://scripts/ui/hit_popups.gd")
const DamageOverlay := preload("res://scripts/ui/damage_overlay.gd")
const Style := preload("res://scripts/ui/hud_style.gd")


func _stage() -> Dictionary:
	var stage := (load("res://scenes/test_stage_1a.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(stage)
	await _frames(3)
	var player := stage.get_node("Player") as PlayerController
	return {
		"root": stage, "player": player,
		"wc": player.get_node("MeleeWeaponController") as MeleeWeaponController,
		"hud": stage.get_node("BasicHUD") as BasicHUD,
		"dummy": stage.get_node("MannequinHeavy") as EnemyMannequin,
	}


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame
		await tree.process_frame


func _cleanup(a: Dictionary) -> void:
	Engine.time_scale = 1.0
	(a["root"] as Node).queue_free()
	await tree.process_frame


func test_bars_bottom_centre_with_ticks_and_level_top_centre() -> void:
	var a := await _stage()
	var hud := a["hud"] as BasicHUD
	var view := hud.root_control.size
	var hp := hud.hp_bar.get_global_rect()
	var st := hud.stamina_bar.get_global_rect()
	assert_almost_eq(hp.get_center().x, view.x * 0.5, 2.0, "HP na środku")
	assert_almost_eq(st.get_center().x, view.x * 0.5, 2.0, "stamina na środku")
	assert_gt(hp.position.y, view.y * 0.8, "HP na dole")
	assert_gt(st.position.y, hp.end.y, "stamina pod HP, bez nachodzenia")
	assert_le(st.end.y, view.y, "stamina w ekranie")
	assert_true(hud.stamina_bar.is_visible_in_tree(), "stamina zawsze widoczna")
	assert_eq((hud.hp_bar.call("tick_fractions") as PackedFloat32Array).size(), 9, "przedziałki HP")
	assert_eq((hud.stamina_bar.call("tick_fractions") as PackedFloat32Array).size(), 9, "przedziałki staminy")
	var lvl := hud.level_label.get_global_rect()
	assert_almost_eq(lvl.get_center().x, view.x * 0.5, 2.0, "poziom na środku")
	assert_lt(lvl.end.y, view.y * 0.15, "poziom u góry")
	assert_gt(hud.feed.get_global_rect().position.x, view.x * 0.6, "pole akcji po prawej")
	assert_lt(hud.feed.get_global_rect().position.y, view.y * 0.1, "pole akcji u góry")
	await _cleanup(a)


func test_number_slots_do_not_overlap_and_stay_in_safe_area() -> void:
	var a := await _stage()
	var hud := a["hud"] as BasicHUD
	var wc := a["wc"] as MeleeWeaponController
	for i in 8:
		wc.hit_info.emit({"damage": 40.0 + i, "crit": i % 3 == 0})
	var safe := hud.popups.safe_rect()
	assert_eq(hud.popups.entries.size(), 8, "8 napisów")
	for step in 4:
		for i in hud.popups.entries.size():
			var r := hud.popups.rect_of(hud.popups.entries[i])
			assert_true(safe.grow(1.0).encloses(r), "w bezpiecznym obszarze: %s" % r)
			assert_false(r.intersects(hud.popups.reserved[0]), "nie zasłania celownika")
			for j in range(i + 1, hud.popups.entries.size()):
				assert_false(r.intersects(hud.popups.rect_of(hud.popups.entries[j])), "napisy %d i %d (krok %d)" % [i, j, step])
		var y_before := (hud.popups.entries[0]["center"] as Vector2).y
		hud.popups.advance(0.25)
		assert_lt((hud.popups.entries[0]["center"] as Vector2).y, y_before, "płynie w górę")
	var label := hud.popups.entries[0]["label"] as Label
	assert_lt(label.scale.x, 0.95, "maleje")
	assert_lt(label.modulate.a, 1.0, "zanika")
	hud.popups.advance(1.0)
	assert_eq(hud.popups.entries.size(), 0, "znikają")
	# Punkt za kamerą i poza ekranem: celownik / bezpieczny obszar.
	assert_true(safe.grow(1.0).has_point(hud.popups.anchor_for(Vector3(500.0, 0.0, -500.0))), "punkt trzymany w obszarze")
	await _cleanup(a)


func test_crit_ice_fire_and_weak_hit_colours() -> void:
	var a := await _stage()
	var hud := a["hud"] as BasicHUD
	var wc := a["wc"] as MeleeWeaponController
	var dummy := a["dummy"] as Node3D
	wc.hit_info.emit({"damage": 87.0, "crit": true})
	var e: Dictionary = hud.popups.entries[-1]
	assert_eq(e["color"], Style.CRIT, "krytyk czerwony")
	assert_true(String(e["text"]).contains("Critical hit!") and String(e["text"]).contains("87"), "krytyk słownie z liczbą")
	wc.hit_info.emit({"damage": 12.4, "weak": true})
	e = hud.popups.entries[-1]
	assert_eq(e["text"], "12.4", "słabszy cios pokazuje dokładną liczbę")
	assert_eq(e["color"], Style.WEAK, "szary")
	assert_lt(float((e["label"] as Label).get_theme_font_size("font_size")), float(HitPopups.SIZE_NORMAL), "mniejszy")
	wc.elemental_damage.emit(dummy, &"ice", 0.0)
	e = hud.popups.entries[-1]
	assert_eq(e["color"], Style.ICE, "lód niebieski")
	assert_eq(e["text"], "Mróz!")
	wc.elemental_damage.emit(dummy, &"fire", 6.0)
	e = hud.popups.entries[-1]
	assert_eq(e["color"], Style.FIRE, "ogień pomarańczowy")
	assert_eq(e["text"], "6")
	assert_gt(Style.ICE.b, Style.ICE.r, "lód to niebieski")
	assert_gt(Style.FIRE.r, Style.FIRE.b, "ogień to pomarańczowy")
	await _cleanup(a)


func test_status_effects_and_real_hit_reach_hud() -> void:
	var a := await _stage()
	var player := a["player"] as PlayerController
	var wc := a["wc"] as MeleeWeaponController
	var hud := a["hud"] as BasicHUD
	var dummy := a["dummy"] as EnemyMannequin
	var infos: Array[Dictionary] = []
	wc.hit_info.connect(func(i: Dictionary) -> void: infos.append(i))
	var elems: Array = []
	wc.elemental_damage.connect(func(_t: Node, k: StringName, v: float) -> void: elems.append([k, v]))
	var sys := StatusEffectSystem.get_or_create(player)
	sys.apply_dot(dummy, StatusEffectSystem.KIND_FIRE, 10.0, 1.0, player)
	await _frames(45)
	assert_true(elems.size() >= 2 and elems[0] == [&"fire", 0.0], "nałożenie ognia: %s" % str(elems))
	assert_gt(float(elems[-1][1]), 0.0, "tyknięcie z liczbą obrażeń")
	sys.clear(dummy)
	player.global_position = Vector3(2.5, 0.05, 1.45)
	player.rotation = Vector3.ZERO
	dummy.global_position = Vector3(2.5, 0.05, 0.0)
	await tree.physics_frame
	wc.try_start_light_attack()
	for _i in 75:
		await tree.physics_frame
		if not infos.is_empty():
			break
	assert_eq(infos.size(), 1, "jedno trafienie = jeden hit_info")
	if not infos.is_empty():
		assert_eq(int(infos[0]["combo"]), 1, "combo z walki")
		assert_almost_eq(float(infos[0]["damage"]), wc.last_delivered_damage, 0.001, "faktyczne obrażenia")
		assert_false(bool(infos[0]["weak"]))
		assert_true(hud.popups.entries.any(func(e: Dictionary) -> bool: return e["text"] == HitPopups.format_damage(float(infos[0]["damage"]))), "liczba na ekranie")
		assert_true(hud.enemy_bars.is_bar_shown(dummy) or hud.enemy_bars.bar_for(dummy) != null, "pasek nad trafionym")
	await _cleanup(a)


func test_combo_resets_after_timeout_and_on_other_enemy() -> void:
	var a := await _stage()
	var wc := a["wc"] as MeleeWeaponController
	var hud := a["hud"] as BasicHUD
	var timeout := CombatTuning.value("hud", "combo_timeout_sec", 0.0)
	assert_almost_eq(timeout, 3.0, 0.001, "czas z data/combat_feel.json")
	wc.combo_tracker.register_hit(1)
	wc.combo_tracker.register_hit(1)
	await tree.process_frame
	assert_eq(hud.combo_value_label.text, "2")
	assert_false(wc.combo_tracker.tick(timeout - 0.1, timeout), "przed czasem trwa")
	wc.combo_tracker.register_hit(1)
	assert_almost_eq(wc.combo_tracker.idle_sec, 0.0, 1e-6, "trafienie zeruje licznik czasu")
	wc.combo_tracker.register_hit(2)
	await tree.process_frame
	assert_eq(hud.combo_value_label.text, "1", "inny wróg: od 1")
	wc.combo_tracker.register_hit(2)
	wc.combo_tracker.idle_sec = timeout - 0.05
	await _frames(8)
	assert_eq(wc.combo_tracker.count, 0, "po 3 s bez trafienia combo wyzerowane")
	assert_false(hud.combo_container.visible, "licznik znika")
	assert_eq(wc.combo_tracker.register_hit(2), 1, "ten sam wróg po czasie: od 1")
	await _cleanup(a)


func test_overlay_opacity_scales_with_damage_over_max_hp() -> void:
	var a := await _stage()
	var player := a["player"] as PlayerController
	var hud := a["hud"] as BasicHUD
	var o := hud.damage_overlay
	assert_false(o.visible, "bez obrażeń brak plamy")
	player.hp_changed.emit(150.0, 150.0)
	player.damage_taken.emit(6.0)
	var weak := o.modulate.a
	assert_gt(weak, 0.0, "słaby cios widać")
	player.damage_taken.emit(30.0)
	var mid := o.modulate.a
	assert_gt(mid, weak, "mocniejszy = mniej przezroczysty")
	player.damage_taken.emit(120.0)
	assert_almost_eq(o.modulate.a, DamageOverlay.MAX_ALPHA, 0.001, "najmocniejszy = maksimum")
	player.damage_taken.emit(6.0)
	assert_almost_eq(o.modulate.a, DamageOverlay.MAX_ALPHA, 0.001, "słabszy nie obniża")
	o.advance(5.0)
	assert_false(o.visible, "zanika")
	assert_almost_eq(DamageOverlay.alpha_for(15.0, 150.0), DamageOverlay.alpha_for(30.0, 300.0), 1e-5, "względem maks. HP")
	var img := DamageOverlay.noise_texture().get_image()
	assert_eq(img.get_format(), Image.FORMAT_L8, "szum w odcieniach szarości")
	await _cleanup(a)


func test_action_feed_order_newest_on_top() -> void:
	var a := await _stage()
	var wc := a["wc"] as MeleeWeaponController
	var hud := a["hud"] as BasicHUD
	wc.weapon_charge_changed.emit(true, 1.0)
	wc.weapon_charge_changed.emit(false, 1.0)
	wc.block_resolved.emit(&"block", null, 9.0)
	assert_eq(hud.feed.texts(), ["BLOK  -9 stamina", "Ciężki atak", "Cios naładowany"] as Array[String], "najnowszy u góry")
	wc.block_resolved.emit(&"guard_break", null, 22.0)
	wc.guard_exhausted.emit()
	assert_eq(hud.feed.texts()[0], "GARDA OPADŁA")
	assert_eq(hud.feed.texts()[1], "GARDA ZŁAMANA")
	assert_le(float(hud.feed.entries.size()), 6.0, "limit wpisów")
	for _i in 20:
		hud.feed.advance(0.05)
	var top := hud.feed.entries[0]["label"] as Label
	var second := hud.feed.entries[1]["label"] as Label
	assert_lt(top.position.y, second.position.y, "ściana rośnie w dół")
	hud.feed.advance(10.0)
	assert_eq(hud.feed.entries.size(), 0, "wpisy zanikają")
	await _cleanup(a)


func test_enemy_bar_appears_in_combat_and_hides_after() -> void:
	var root := Node3D.new()
	tree.root.add_child(root)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.position = Vector3(0.0, 1.6, 0.0)
	cam.make_current()
	var hud := (load("res://scenes/ui/basic_hud.tscn") as PackedScene).instantiate() as BasicHUD
	root.add_child(hud)
	var m := ArenaMonster.spawn(root, &"ghul", Vector3(0.0, 0.0, -6.0), 0.0, 1, 1)
	m.autonomous = false
	m.set_physics_process(false)
	await _frames(3)
	var bars := hud.enemy_bars
	assert_false(bars.is_bar_shown(m), "spokojny potwór bez paska")
	m.state = ArenaMonster.State.CHASE
	for _i in 10:
		bars.advance(0.05)
	assert_true(bars.is_bar_shown(m), "w walce pasek widoczny")
	var bar := bars.bar_for(m)
	assert_almost_eq(bar.max_value, m.max_hp, 0.01)
	assert_lt(bar.position.y, cam.unproject_position(m.global_position + Vector3(0.0, 1.0, 0.0)).y, "nad głową")
	m.state = ArenaMonster.State.IDLE
	for _i in 30:
		bars.advance(0.05)
	assert_false(bars.is_bar_shown(m), "po walce znika")
	# Za daleko: brak paska.
	m.state = ArenaMonster.State.CHASE
	var far := Node3D.new()
	root.add_child(far)
	far.position = Vector3(0.0, 0.0, 80.0)
	bars.player = far
	for _i in 10:
		bars.advance(0.05)
	assert_false(bars.is_bar_shown(m), "ograniczenie odległości")
	bars.player = null
	root.queue_free()
	await tree.process_frame


# --- mikstura (G7) i znaczniki uników (W1) -----------------------------------------------------------------

func test_potion_icon_corner_key_and_states() -> void:
	var a := await _stage()
	var hud := a["hud"] as BasicHUD
	var p := a["player"] as PlayerController
	var icon := hud.potion_icon
	var view := hud.root_control.size
	var r := icon.get_global_rect()
	assert_gt(r.position.x, view.x * 0.85, "prawy dolny róg")
	assert_gt(r.position.y, view.y * 0.8, "prawy dolny róg")
	assert_true(Rect2(Vector2.ZERO, view).encloses(r), "cała ikona na ekranie")
	assert_eq(icon.key_label.text, "E", "klawisz mikstury")
	assert_eq(icon.state, icon.State.READY, "gotowa")
	assert_eq(icon._tint(Color(0.6, 0.07, 0.05)), Color(0.6, 0.07, 0.05), "gotowa: pełny kolor")
	p.current_hp = p.max_hp * 0.2
	p.set_physics_process(false)  # czas leczenia liczy test
	assert_gt(p.drink_potion(), 0.0, "wypita")
	await tree.process_frame
	await tree.process_frame
	assert_eq(icon.state, icon.State.BUSY, "po wypiciu zajęta")
	assert_lt(icon._tint(Color(0.6, 0.07, 0.05)).s, 0.1, "zajęta: szara")
	assert_lt(icon.progress, 0.05, "postęp od zera")
	var dur := CombatTuning.value("potion", "heal_duration_sec", 4.0)
	for _i in 10:
		p._tick_potion(dur * 0.05)
	p._potion_cooldown_until_msec = 0
	await tree.process_frame
	await tree.process_frame
	assert_almost_eq(icon.progress, 0.5, 0.02, "połowa działania = połowa wycinka")
	p._tick_potion(dur)
	await tree.process_frame
	await tree.process_frame
	assert_eq(icon.state, icon.State.READY, "po działaniu znów gotowa")
	assert_almost_eq(p.potion_ready_ratio(), 1.0, 1e-6)
	await _cleanup(a)


func test_potion_and_pips_do_not_overlap_other_elements() -> void:
	for res: Vector2i in [Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(1280, 720)]:
		var vp := SubViewport.new()
		vp.size = res
		# Tak samo jak okno gry: canvas_items + expand z bazą projektu.
		var base := Vector2(float(ProjectSettings.get_setting("display/window/size/viewport_width")), float(ProjectSettings.get_setting("display/window/size/viewport_height")))
		var k := minf(res.x / base.x, res.y / base.y)
		vp.size_2d_override = Vector2i((Vector2(res) / k).round())
		vp.size_2d_override_stretch = true
		tree.root.add_child(vp)
		var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
		var hud := BasicHUD.new()
		vp.add_child(player)
		vp.add_child(hud)
		hud.bind_player(player)
		await _frames(2)
		var potion := hud.potion_icon.get_global_rect().grow(4.0)
		var pips := hud.dodge_pips.get_global_rect()
		assert_gt(pips.size.x, 10.0, "znaczniki uników narysowane")
		assert_true(Rect2(Vector2.ZERO, hud.root_control.size).encloses(potion), "%s: ikona w ekranie" % res)
		for other: Control in [hud.hp_bar, hud.stamina_bar, hud.block_label, hud.charge_container, hud.ranged_container, hud.feed, hud.hunt_prompt_label, hud.level_label]:
			assert_false(potion.intersects(other.get_global_rect()), "%s: mikstura nie zasłania %s" % [res, other.name])
			assert_false(pips.intersects(other.get_global_rect()), "%s: uniki nie zasłaniają %s" % [res, other.name])
		assert_false(potion.intersects(pips), "%s: mikstura i uniki osobno" % res)
		vp.queue_free()
		await tree.process_frame


func test_dodge_pips_follow_charges() -> void:
	var a := await _stage()
	var hud := a["hud"] as BasicHUD
	var p := a["player"] as PlayerController
	await _frames(1)
	var pips := hud.dodge_pips
	assert_eq(pips.charges, LocomotionState.max_dodge_charges(), "komplet uników")
	p.locomotion.try_trigger_evade(Vector2.UP, p.stamina)
	await _frames(2)
	assert_eq(pips.charges, LocomotionState.max_dodge_charges() - 1, "zużyty unik gaśnie")
	p.dodge_denied.emit()
	assert_gt(pips.deny_t, 0.0, "odmowa miga")
	await _cleanup(a)


func test_backstab_popup_words() -> void:
	var pop := HitPopups.new()
	pop.size = Vector2(1152, 648)
	tree.root.add_child(pop)
	pop.show_hit({"damage": 230.0, "backstab": &"unaware"})
	pop.show_hit({"damage": 138.0, "backstab": &"behind"})
	assert_eq(pop.entries[0]["text"], "Z zaskoczenia!\n230")
	assert_eq(pop.entries[1]["text"], "W plecy!\n138")
	assert_eq(pop.entries[0]["color"], Style.GOLD)
	pop.queue_free()
