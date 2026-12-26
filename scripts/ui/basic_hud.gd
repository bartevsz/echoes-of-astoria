class_name BasicHUD
extends CanvasLayer

## HUD gracza (Z3.6, Z5.4; układ i zachowanie: claude/hud.md):
## - dół, środek: pasek HP i pod nim pasek staminy (zawsze widoczne, z przedziałkami), liczby z hp_changed
##   i stamina_changed; góra, środek: poziom bohatera i pasek doświadczenia,
## - przy celowniku / miejscu trafienia: liczby obrażeń, „Critical hit!”, lód i ogień (sygnały hit_info
##   i elemental_damage kontrolera broni) oraz combo „x<n>” z ComboTracker,
## - czerwona plama/szum przy obrażeniach (damage_taken), pole akcji w prawym górnym rogu,
##   paski życia nad przeciwnikami w walce,
## - obok paska staminy znaczniki uników (W1), w prawym dolnym rogu mikstura z klawiszem (G7).
## HUD wyłącznie odbiera sygnały i dane — nie liczy obrażeń, combo, staminy ani HP i nie reaguje na wejście.

const GameClock := preload("res://scripts/settings/game_clock.gd")
const Style := preload("res://scripts/ui/hud_style.gd")
const ForgedBar := preload("res://scripts/ui/forged_bar.gd")
const HitPopups := preload("res://scripts/ui/hit_popups.gd")
const AdrenalineMeter := preload("res://scripts/ui/adrenaline_meter.gd")
const ActionFeed := preload("res://scripts/ui/action_feed.gd")
const DamageOverlay := preload("res://scripts/ui/damage_overlay.gd")
const EnemyBars := preload("res://scripts/ui/enemy_bars.gd")
const DodgePips := preload("res://scripts/ui/dodge_pips.gd")
const PotionIcon := preload("res://scripts/ui/potion_icon.gd")

const BAR_WIDTH := 420.0

@export var player_path: NodePath = NodePath("../Player")

var root_control: Control = null

var hp_bar: ProgressBar = null
var hp_value_label: Label = null

var stamina_bar: ProgressBar = null
## Blok (24.12): trwający blok („BLOK -10/s”) nad paskami; wyniki bloku trafiają do pola akcji.
var block_label: Label = null
var _block_active: bool = false

var popups: HitPopups = null
var adrenaline_meter: Control
var _exhausted: bool = false
var feed: ActionFeed = null
var damage_overlay: DamageOverlay = null
var enemy_bars: EnemyBars = null
var dodge_pips: DodgePips = null
var potion_icon: PotionIcon = null
var _max_hp: float = 1.0
var _last_no_stamina_msec: int = -100000
var _was_charge_full: bool = false
var _ranged_prev: Array = []
var stamina_value_label: Label = null

var combo_container: Control = null
var combo_value_label: Label = null

var charge_container: Control = null
var charge_bar: ProgressBar = null

var crosshair: Control = null
var ranged_container: Control = null
var ranged_label: Label = null
var reload_bar: ProgressBar = null
var _crosshair_ticks: Array[ColorRect] = []

## Łowy (WildlifeDirector): podpowiedź „F — oskóruj”, komunikat o trofeum i licznik trofeów.
var hunt_prompt_label: Label = null
var hunt_toast_label: Label = null
var trophy_label: Label = null
var trophies_shown: Dictionary = {}
var _toast_time: float = 0.0
var _bound_hunting: Node = null

var _bound_player: Node = null
var _bound_weapon_controller: Node = null

## Zdolności i perki (22.12): poziom, pasek doświadczenia, komunikaty awansu i krytyków, okno postaci (C).
var level_label: Label = null
var xp_bar: ProgressBar = null
var character_window: CharacterWindow = null
var _bound_progression: CharacterProgression = null
var _combo_tracker: CombatFormulas.ComboTracker = null
var _last_displayed_combo: int = -1


func _ready() -> void:
	set_process_input(false)
	set_process_unhandled_input(false)
	set_process_unhandled_key_input(false)
	set_process_shortcut_input(false)

	_build_ui_if_needed()
	_initialize_defaults_from_spec_data()

	var target_player := get_node_or_null(player_path)
	if target_player == null and is_inside_tree():
		var players := get_tree().get_nodes_in_group("player")
		if not players.is_empty():
			target_player = players[0]
	if target_player != null:
		bind_player(target_player)


func _process(delta: float) -> void:
	refresh_exhaustion()
	sync_combo_from_tracker()
	_fade_combo()
	if _toast_time > 0.0 and hunt_toast_label != null:
		_toast_time = maxf(0.0, _toast_time - delta)
		hunt_toast_label.modulate.a = clampf(_toast_time / 0.6, 0.0, 1.0)
		hunt_toast_label.visible = _toast_time > 0.0


## Licznik combo blednie, gdy zbliża się czas wygaśnięcia (tylko odczyt ComboTracker).
func _fade_combo() -> void:
	if combo_container == null or _combo_tracker == null or not combo_container.visible:
		return
	var timeout := CombatTuning.value("hud", "combo_timeout_sec", 3.0)
	var left := 1.0 - clampf(_combo_tracker.idle_sec / maxf(timeout, 0.1), 0.0, 1.0)
	combo_container.modulate.a = lerpf(0.3, 1.0, clampf(left * 2.0, 0.0, 1.0))


## Stałe miejsca, których napisy trafień nie zasłaniają: celownik i licznik combo.
func _update_reserved() -> void:
	var c := root_control.size * 0.5
	popups.reserved = [Rect2(c - Vector2(14.0, 14.0), Vector2(28.0, 28.0))]
	if combo_container != null and combo_container.visible:
		popups.reserved.append(Rect2(c + Vector2(30.0, 18.0), Vector2(70.0, 38.0)))


func _build_ui_if_needed() -> void:
	if root_control != null:
		return

	root_control = Control.new()
	root_control.name = "HUDRoot"
	root_control.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root_control)

	var theme := Theme.new()
	theme.default_font = Style.font()
	root_control.theme = theme

	# 0. Plama krwi / szum — pod wszystkimi napisami i paskami.
	damage_overlay = DamageOverlay.new()
	root_control.add_child(damage_overlay)
	root_control.add_child(ThreatIndicator.new())  # domyślnie wyłączony (game/accessibility/threat_indicator)
	enemy_bars = EnemyBars.new()
	root_control.add_child(enemy_bars)

	# 1–2. Życie i kondycja: dół, środek, jeden pod drugim.
	var resources := Control.new()
	resources.name = "ResourcesBox"
	resources.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	resources.offset_left = -BAR_WIDTH * 0.5
	resources.offset_right = BAR_WIDTH * 0.5
	resources.offset_top = -62.0
	resources.offset_bottom = -16.0
	resources.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_control.add_child(resources)

	hp_bar = _make_bar("HPBar", resources, 0.0, 22.0, Color(0.5, 0.085, 0.065))
	stamina_bar = _make_bar("StaminaBar", resources, 30.0, 15.0, Color(0.36, 0.42, 0.17))
	hp_value_label = _make_bar_value("HPValueLabel", hp_bar, 15)
	stamina_value_label = _make_bar_value("StaminaValueLabel", stamina_bar, 12)

	dodge_pips = DodgePips.new()
	dodge_pips.position = Vector2(BAR_WIDTH + 18.0, 30.0)
	resources.add_child(dodge_pips)
	potion_icon = PotionIcon.new()
	root_control.add_child(potion_icon)

	block_label = _make_hunt_label("BlockLabel", 14, Style.BLOCK)
	_place_bottom(block_label, 210.0, -88.0, -70.0)

	# 2b. Poziom bohatera: góra, środek; pod nim cienki pasek doświadczenia.
	var level_box := VBoxContainer.new()
	level_box.name = "LevelBox"
	level_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	level_box.offset_left = -90.0
	level_box.offset_right = 90.0
	level_box.offset_top = 10.0
	level_box.offset_bottom = 50.0
	level_box.add_theme_constant_override("separation", 1)
	level_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_control.add_child(level_box)
	level_label = Label.new()
	level_label.name = "LevelLabel"
	level_label.text = "Poz. 1"
	level_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	Style.style_label(level_label, 21, Style.GOLD, 5)
	level_box.add_child(level_label)
	xp_bar = ForgedBar.new()
	xp_bar.name = "XPBar"
	xp_bar.set("segments", 1)
	xp_bar.set("rivets", false)
	xp_bar.set("warn_ratio", 0.0)
	xp_bar.set("fill_color", Color(0.55, 0.43, 0.2))
	xp_bar.custom_minimum_size = Vector2(150.0, 4.0)
	xp_bar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	level_box.add_child(xp_bar)

	# 3. Combo „x<n>” tuż przy celowniku (ukryte, gdy n = 0).
	var combo_hbox := HBoxContainer.new()
	combo_hbox.name = "ComboContainer"
	combo_hbox.set_anchors_preset(Control.PRESET_CENTER)
	combo_hbox.offset_left = 34.0
	combo_hbox.offset_top = 20.0
	combo_hbox.offset_right = 100.0
	combo_hbox.offset_bottom = 54.0
	combo_hbox.add_theme_constant_override("separation", 0)
	combo_hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	combo_hbox.visible = false
	root_control.add_child(combo_hbox)
	combo_container = combo_hbox

	var combo_title := Label.new()
	combo_title.text = "x"
	Style.style_label(combo_title, 20, Style.GOLD, 5)
	combo_title.size_flags_vertical = Control.SIZE_SHRINK_END
	combo_hbox.add_child(combo_title)

	combo_value_label = Label.new()
	combo_value_label.name = "ComboValueLabel"
	combo_value_label.text = "0"
	Style.style_label(combo_value_label, 27, Style.GOLD, 5)
	combo_hbox.add_child(combo_value_label)

	# 4. Pasek ładowania ciężkiego ataku (nad paskami — widoczny tylko podczas ładowania, zakres 0..1).
	var charge_vbox := VBoxContainer.new()
	charge_vbox.name = "ChargeContainer"
	charge_vbox.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	charge_vbox.offset_left = -110.0
	charge_vbox.offset_top = -124.0
	charge_vbox.offset_right = 110.0
	charge_vbox.offset_bottom = -92.0
	charge_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	charge_vbox.visible = false
	root_control.add_child(charge_vbox)
	charge_container = charge_vbox

	var charge_title := Label.new()
	charge_title.text = "Ładowanie ciosu"
	charge_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	Style.style_label(charge_title, 13, Style.MUTED)
	charge_vbox.add_child(charge_title)

	charge_bar = ForgedBar.new()
	charge_bar.name = "ChargeBar"
	charge_bar.set("segments", 2)
	charge_bar.set("rivets", false)
	charge_bar.set("warn_ratio", 0.0)
	charge_bar.set("fill_color", Color(0.62, 0.45, 0.17))
	charge_bar.min_value = 0.0
	charge_bar.max_value = 1.0
	charge_bar.step = 0.001
	charge_bar.value = 0.0
	charge_bar.custom_minimum_size = Vector2(220.0, 9.0)
	charge_vbox.add_child(charge_bar)

	# 5. Celownik i stan kuszy (tylko z bronią dystansową): kropka i 4 kreski, które zbliżają się przy celowaniu.
	crosshair = Control.new()
	crosshair.name = "Crosshair"
	crosshair.set_anchors_preset(Control.PRESET_CENTER)
	crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	crosshair.visible = false
	root_control.add_child(crosshair)
	var dot := ColorRect.new()
	dot.color = Color(0.95, 0.92, 0.85, 0.9)
	dot.size = Vector2(2.0, 2.0)
	dot.position = Vector2(-1.0, -1.0)
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	crosshair.add_child(dot)
	for _i in 4:
		var tick := ColorRect.new()
		tick.color = Color(0.95, 0.92, 0.85, 0.75)
		tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
		crosshair.add_child(tick)
		_crosshair_ticks.append(tick)
	_layout_crosshair(9.0)

	var ranged_vbox := VBoxContainer.new()
	ranged_vbox.name = "RangedContainer"
	ranged_vbox.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	ranged_vbox.offset_left = -130.0
	ranged_vbox.offset_top = -160.0
	ranged_vbox.offset_right = 130.0
	ranged_vbox.offset_bottom = -126.0
	ranged_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ranged_vbox.visible = false
	root_control.add_child(ranged_vbox)
	ranged_container = ranged_vbox
	ranged_label = Label.new()
	ranged_label.name = "RangedLabel"
	ranged_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ranged_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ranged_vbox.add_child(ranged_label)
	reload_bar = ProgressBar.new()
	reload_bar.name = "ReloadBar"
	reload_bar.min_value = 0.0
	reload_bar.max_value = 1.0
	reload_bar.step = 0.001
	reload_bar.show_percentage = false
	reload_bar.custom_minimum_size = Vector2(260.0, 10.0)
	reload_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ranged_vbox.add_child(reload_bar)

	# 6. Łowy: podpowiedź oskórowania (nad celownikiem kuszy), komunikat o trofeum i licznik trofeów.
	hunt_prompt_label = _make_hunt_label("HuntPrompt", 20, Color(0.96, 0.9, 0.72))
	hunt_prompt_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	hunt_prompt_label.offset_left = -260.0
	hunt_prompt_label.offset_right = 260.0
	hunt_prompt_label.offset_top = -192.0
	hunt_prompt_label.offset_bottom = -164.0
	hunt_toast_label = _make_hunt_label("HuntToast", 22, Color(0.86, 0.95, 0.7))
	hunt_toast_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	hunt_toast_label.offset_left = -320.0
	hunt_toast_label.offset_right = 320.0
	hunt_toast_label.offset_top = 150.0
	hunt_toast_label.offset_bottom = 184.0
	trophy_label = _make_hunt_label("TrophyLabel", 15, Color(0.88, 0.84, 0.72))
	trophy_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	trophy_label.position = Vector2(20.0, 16.0)
	trophy_label.size = Vector2(420.0, 24.0)

	# 7. Napisy trafień i pole akcji — na wierzchu.
	popups = HitPopups.new()
	popups.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_control.add_child(popups)
	feed = ActionFeed.new()
	root_control.add_child(feed)
	adrenaline_meter = AdrenalineMeter.new()
	root_control.add_child(adrenaline_meter)


func _make_bar(node_name: String, parent: Control, top: float, height: float, color: Color) -> ProgressBar:
	var bar := ForgedBar.new()
	bar.name = node_name
	bar.fill_color = color
	bar.min_value = 0.0
	bar.position = Vector2(0.0, top)
	bar.custom_minimum_size = Vector2(BAR_WIDTH, height)
	bar.size = Vector2(BAR_WIDTH, height)
	parent.add_child(bar)
	return bar


func _make_bar_value(node_name: String, bar: ProgressBar, font_size: int) -> Label:
	var l := Label.new()
	l.name = node_name
	Style.style_label(l, font_size, Style.BONE, 4)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.set_anchors_preset(Control.PRESET_FULL_RECT)
	l.offset_top = -4.0
	l.offset_bottom = 4.0
	bar.add_child(l)
	return l


func _place_bottom(c: Control, half_width: float, top: float, bottom: float) -> void:
	c.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	c.offset_left = -half_width
	c.offset_right = half_width
	c.offset_top = top
	c.offset_bottom = bottom


func _make_hunt_label(node_name: String, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.name = node_name
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	Style.style_label(l, font_size, color, 5)
	l.visible = false
	root_control.add_child(l)
	return l


## Kreski celownika w odległości gap [px] od środka (góra, dół, lewo, prawo).
func _layout_crosshair(gap: float) -> void:
	if _crosshair_ticks.size() < 4:
		return
	var rects := [
		Rect2(-1.0, -gap - 6.0, 2.0, 6.0),
		Rect2(-1.0, gap, 2.0, 6.0),
		Rect2(-gap - 6.0, -1.0, 6.0, 2.0),
		Rect2(gap, -1.0, 6.0, 2.0),
	]
	for i in 4:
		_crosshair_ticks[i].position = (rects[i] as Rect2).position
		_crosshair_ticks[i].size = (rects[i] as Rect2).size


func _initialize_defaults_from_spec_data() -> void:
	var base_max_hp := HpScaling.hero_max_hp(HpScaling.HERO_MIN_LEVEL)
	_on_hp_changed(base_max_hp, base_max_hp)
	_on_stamina_changed(StaminaSystem.MAX_STAMINA, StaminaSystem.MAX_STAMINA)
	_apply_combo_count(0)
	_on_weapon_charge_changed(false, 0.0)


func bind_player(player: Node) -> void:
	_build_ui_if_needed()
	_bound_player = player
	if _bound_player == null:
		return
	enemy_bars.player = _bound_player as Node3D
	dodge_pips.player = _bound_player as PlayerController
	adrenaline_meter.player = _bound_player as PlayerController
	potion_icon.player = _bound_player as PlayerController
	_connect_once(_bound_player, &"dodge_denied", dodge_pips.deny)
	_connect_once(_bound_player, &"damage_taken", _on_damage_taken)
	_connect_once(_bound_player, &"damage_avoided", _on_damage_avoided)
	_connect_once(_bound_player, &"stamina_insufficient", _on_stamina_insufficient)
	_connect_once(_bound_player, &"potion_used", _on_potion_used)

	var level_val := int(_bound_player.get("hero_level")) if "hero_level" in _bound_player else HpScaling.HERO_MIN_LEVEL
	var table_max_hp := HpScaling.hero_max_hp(level_val)
	var cur_hp := float(_bound_player.get("current_hp")) if "current_hp" in _bound_player else table_max_hp
	_on_hp_changed(cur_hp, table_max_hp)

	if "stamina" in _bound_player and _bound_player.stamina != null:
		_on_stamina_changed(_bound_player.stamina.current, _bound_player.stamina.max_stamina)

	if _bound_player.has_signal("hp_changed"):
		var hp_cb := Callable(self, "_on_hp_changed")
		if not _bound_player.is_connected("hp_changed", hp_cb):
			_bound_player.connect("hp_changed", hp_cb)

	if _bound_player.has_signal("stamina_changed"):
		var stam_cb := Callable(self, "_on_stamina_changed")
		if not _bound_player.is_connected("stamina_changed", stam_cb):
			_bound_player.connect("stamina_changed", stam_cb)

	var wc := _bound_player.get_node_or_null("MeleeWeaponController")
	if wc != null:
		bind_weapon_controller(wc)

	if "progression" in _bound_player and _bound_player.get("progression") is CharacterProgression:
		bind_progression(_bound_player.get("progression") as CharacterProgression)


## Poziom, XP, awans i okno postaci (klawisz C) dla progresji gracza.
func bind_progression(prog: CharacterProgression) -> void:
	_build_ui_if_needed()
	if prog == null:
		return
	if _bound_progression != prog:
		_bound_progression = prog
		prog.xp_changed.connect(_on_xp_changed)
		prog.leveled_up.connect(_on_leveled_up)
		prog.perk_unlocked.connect(_on_perk_unlocked)
	_on_xp_changed(prog.xp, prog.xp_to_next())
	if character_window == null:
		character_window = CharacterWindow.new()
		character_window.name = "CharacterWindow"
		character_window.progression = prog
		add_child(character_window)
	character_window.player = _bound_player
	character_window.bind_progression(prog)


func _on_xp_changed(current: float, to_next: float) -> void:
	if xp_bar == null or _bound_progression == null:
		return
	level_label.text = "Poz. %d" % _bound_progression.level
	if _bound_progression.is_max_level():
		xp_bar.max_value = 1.0
		xp_bar.value = 1.0
	else:
		xp_bar.max_value = maxf(1.0, to_next)
		xp_bar.value = clampf(current, 0.0, xp_bar.max_value)


func _on_leveled_up(new_level: int, points_gained: int) -> void:
	show_toast("Awans na poziom %d! +%d punktów nauki, +%d punkt perka (C — okno postaci)" % [new_level, points_gained, CharacterProgression.perk_points_per_level()], Color(0.95, 0.84, 0.5), 4.0)
	if _bound_progression != null:
		_on_xp_changed(_bound_progression.xp, _bound_progression.xp_to_next())


func _on_perk_unlocked(perk_id: StringName) -> void:
	var info := CharacterProgression.perk_info(perk_id)
	if not info.is_empty():
		show_toast("Nowy perk: %s" % String((info["def"] as Dictionary).get("name", "")), Color(0.75, 0.9, 0.6), 2.5)


func _on_weapon_locked(_weapon_id: StringName, strength_required: int) -> void:
	show_toast("Za mało Siły na tę broń (wymagane %d)" % strength_required, Color(0.95, 0.55, 0.45), 2.5)


## Komunikat na środku u góry ekranu (łowy, awans, blokada broni).
func show_toast(text: String, color: Color, seconds: float) -> void:
	if hunt_toast_label == null:
		return
	hunt_toast_label.text = text
	hunt_toast_label.add_theme_color_override("font_color", color)
	hunt_toast_label.visible = true
	hunt_toast_label.modulate.a = 1.0
	_toast_time = seconds


func bind_weapon_controller(wc: Node) -> void:
	_bound_weapon_controller = wc
	if _bound_weapon_controller == null:
		return
	_connect_once(wc, &"hit_info", _on_hit_info)
	_connect_once(wc, &"elemental_damage", _on_elemental_damage)

	if "combo_tracker" in _bound_weapon_controller:
		_combo_tracker = _bound_weapon_controller.get("combo_tracker") as CombatFormulas.ComboTracker
		sync_combo_from_tracker()

	if _bound_weapon_controller.has_signal("weapon_charge_changed"):
		var charge_cb := Callable(self, "_on_weapon_charge_changed")
		if not _bound_weapon_controller.is_connected("weapon_charge_changed", charge_cb):
			_bound_weapon_controller.connect("weapon_charge_changed", charge_cb)

	if _bound_weapon_controller.has_signal("weapon_hit_landed"):
		var hit_cb := Callable(self, "_on_weapon_hit_landed")
		if not _bound_weapon_controller.is_connected("weapon_hit_landed", hit_cb):
			_bound_weapon_controller.connect("weapon_hit_landed", hit_cb)

	if _bound_weapon_controller.has_signal("block_changed"):
		var blk_cb := Callable(self, "_on_block_changed")
		if not _bound_weapon_controller.is_connected("block_changed", blk_cb):
			_bound_weapon_controller.connect("block_changed", blk_cb)
	if _bound_weapon_controller.has_signal("guard_exhausted"):
		var exh_cb := Callable(self, "_on_guard_exhausted")
		if not _bound_weapon_controller.is_connected("guard_exhausted", exh_cb):
			_bound_weapon_controller.connect("guard_exhausted", exh_cb)
	if _bound_weapon_controller.has_signal("block_resolved"):
		var res_cb := Callable(self, "_on_block_resolved")
		if not _bound_weapon_controller.is_connected("block_resolved", res_cb):
			_bound_weapon_controller.connect("block_resolved", res_cb)

	if _bound_weapon_controller.has_signal("weapon_locked"):
		var lock_cb := Callable(self, "_on_weapon_locked")
		if not _bound_weapon_controller.is_connected("weapon_locked", lock_cb):
			_bound_weapon_controller.connect("weapon_locked", lock_cb)

	if _bound_weapon_controller.has_signal("ranged_state_changed"):
		var ranged_cb := Callable(self, "_on_ranged_state_changed")
		if not _bound_weapon_controller.is_connected("ranged_state_changed", ranged_cb):
			_bound_weapon_controller.connect("ranged_state_changed", ranged_cb)
		if _bound_weapon_controller.has_method("is_ranged_equipped"):
			_on_ranged_state_changed(
				bool(_bound_weapon_controller.call("is_ranged_equipped")),
				bool(_bound_weapon_controller.get("bolt_loaded")),
				bool(_bound_weapon_controller.get("reloading")),
				float(_bound_weapon_controller.call("get_reload_ratio")),
				bool(_bound_weapon_controller.get("aiming")))


func sync_combo_from_tracker() -> void:
	if _combo_tracker == null:
		return
	var current_n := _combo_tracker.count
	if current_n != _last_displayed_combo:
		_apply_combo_count(current_n)


func _connect_once(source: Object, signal_name: StringName, handler: Callable) -> void:
	if source.has_signal(signal_name) and not source.is_connected(signal_name, handler):
		source.connect(signal_name, handler)


func _on_hit_info(info: Dictionary) -> void:
	sync_combo_from_tracker()
	_update_reserved()
	popups.show_hit(info)
	enemy_bars.note_hit(info.get("target", null) as Node)


func _on_elemental_damage(target: Node, kind: StringName, amount: float) -> void:
	var pos: Variant = null
	if target is Node3D and is_instance_valid(target) and target.is_inside_tree():
		pos = target.call("get_hit_center") if target.has_method("get_hit_center") else (target as Node3D).global_position + Vector3(0.0, 1.2, 0.0)
	_update_reserved()
	popups.show_elemental(kind, amount, pos)
	enemy_bars.note_hit(target)


func _on_damage_taken(amount: float) -> void:
	damage_overlay.hit(amount, _max_hp)


func _on_damage_avoided(_amount: float, reason: StringName) -> void:
	if reason == &"iframes":
		feed.push("Unik", Style.MUTED)


func _on_potion_used(healed: float, remaining: int) -> void:
	if healed > 0.0:
		feed.push("Mikstura  +%d HP" % int(round(healed)), Style.GOLD)
	elif remaining == 0:
		feed.push("Brak mikstur", Style.DANGER)
	else:
		feed.push("Mikstura: pełne zdrowie", Style.MUTED)


func _on_stamina_insufficient(_required: float, _current: float) -> void:
	var now := GameClock.msec()
	if now - _last_no_stamina_msec >= 1200:
		_last_no_stamina_msec = now
		feed.push("Brak kondycji", Style.DANGER)


func _on_hp_changed(current: float, max_value: float) -> void:
	_max_hp = maxf(max_value, 1.0)
	if hp_bar == null or hp_value_label == null:
		return
	hp_bar.max_value = maxf(max_value, 1.0)
	hp_bar.value = clampf(current, 0.0, hp_bar.max_value)
	hp_value_label.text = "%d / %d" % [int(round(hp_bar.value)), int(round(hp_bar.max_value))]


func _on_stamina_changed(current: float, max_value: float) -> void:
	if stamina_bar == null or stamina_value_label == null:
		return
	stamina_bar.max_value = maxf(max_value, 1.0)
	stamina_bar.value = clampf(current, 0.0, stamina_bar.max_value)
	_refresh_stamina_text()


func _refresh_stamina_text() -> void:
	stamina_value_label.text = "WYCZERPANIE" if _exhausted else "%d / %d" % [int(round(stamina_bar.value)), int(round(stamina_bar.max_value))]


## Wyczerpanie (W7): przygaszony pasek staminy i napis na nim; bez błysków i dźwięku.
func refresh_exhaustion() -> void:
	# Rzutowanie zwolnionego gracza (zmiana sceny) dawało błąd w każdej klatce: najpierw ważność.
	var p: PlayerController = _bound_player as PlayerController if is_instance_valid(_bound_player) else null
	var on := p != null and p.adrenaline.is_exhausted()
	if on == _exhausted or stamina_bar == null:
		return
	_exhausted = on
	stamina_bar.self_modulate = Color(0.4, 0.4, 0.4, 1.0) if on else Color.WHITE
	_refresh_stamina_text()


func _on_guard_exhausted() -> void:
	feed.push("GARDA OPADŁA", Style.FIRE)


func _on_block_changed(active: bool) -> void:
	_block_active = active
	_refresh_block_label()


func _refresh_block_label() -> void:
	if block_label == null:
		return
	block_label.text = "BLOK"
	block_label.visible = _block_active
	# Ubywająca stamina w bloku: pasek w chłodnym odcieniu.
	if stamina_bar != null:
		stamina_bar.modulate = Color(0.62, 0.82, 1.0, 1.0) if _block_active else Color.WHITE


## Wynik pochłoniętego ciosu: koszt staminy bloku albo pęknięcie gardy.
func _on_block_resolved(kind: StringName, _attacker: Node, stamina_cost: float) -> void:
	match kind:
		&"block":
			feed.push("BLOK  -%d stamina" % int(round(stamina_cost)), Style.BLOCK)
		&"perfect_block":
			feed.push("PERFECT BLOK  -%d stamina" % int(round(stamina_cost)), Style.BLOCK)
		&"guard_break":
			feed.push("GARDA ZŁAMANA", Style.DANGER)


func _on_weapon_hit_landed(_damage: float, _is_heavy: bool) -> void:
	sync_combo_from_tracker()


func _apply_combo_count(n: int) -> void:
	_last_displayed_combo = n
	if combo_container == null or combo_value_label == null:
		return
	if n <= 0:
		combo_container.visible = false
		combo_value_label.text = "0"
	else:
		combo_value_label.text = str(n)
		combo_container.visible = true
		combo_container.modulate.a = 1.0


func _on_weapon_charge_changed(active: bool, ratio: float) -> void:
	if charge_container == null or charge_bar == null:
		return
	charge_bar.value = clampf(ratio, 0.0, 1.0)
	charge_container.visible = active
	var full := active and ratio >= 1.0
	if full and not _was_charge_full:
		feed.push("Cios naładowany", Style.GOLD)
	elif not active and ratio >= 1.0:
		feed.push("Ciężki atak", Style.BONE)
	_was_charge_full = full


## Celownik i stan kuszy (sygnał ranged_state_changed z MeleeWeaponController).
func _on_ranged_state_changed(equipped: bool, loaded: bool, reloading: bool, reload_ratio: float, aiming: bool) -> void:
	if crosshair == null or ranged_container == null:
		return
	crosshair.visible = equipped
	ranged_container.visible = equipped
	if not equipped:
		_ranged_prev = []
		return
	# Pole akcji: tylko zmiany stanu kuszy.
	if not _ranged_prev.is_empty():
		if reloading and not bool(_ranged_prev[1]):
			feed.push("Kusza: przeładowanie", Style.MUTED)
		elif loaded and not bool(_ranged_prev[0]):
			feed.push("Kusza: gotowa", Style.BONE)
		elif not loaded and bool(_ranged_prev[0]):
			feed.push("Kusza: strzał", Style.MUTED)
	_ranged_prev = [loaded, reloading]
	_layout_crosshair(4.0 if aiming else 9.0)
	if loaded:
		ranged_label.text = "Kusza: gotowa" + (" · celowanie" if aiming else "")
		reload_bar.value = 1.0
	elif reloading:
		ranged_label.text = "Kusza: przeładowanie %d%%" % int(round(reload_ratio * 100.0))
		reload_bar.value = reload_ratio
	else:
		ranged_label.text = "Kusza: pusta — R albo LPM przeładowuje"
		reload_bar.value = 0.0


## Łowy: sygnały WildlifeDirector (harvest_prompt_changed, trophy_collected).
func bind_hunting(director: Node) -> void:
	_build_ui_if_needed()
	_bound_hunting = director
	if director == null:
		return
	if director.has_signal("harvest_prompt_changed"):
		var cb := Callable(self, "_on_harvest_prompt_changed")
		if not director.is_connected("harvest_prompt_changed", cb):
			director.connect("harvest_prompt_changed", cb)
	if director.has_signal("trophy_collected"):
		var tcb := Callable(self, "_on_trophy_collected")
		if not director.is_connected("trophy_collected", tcb):
			director.connect("trophy_collected", tcb)


func _on_harvest_prompt_changed(text: String) -> void:
	if hunt_prompt_label == null:
		return
	hunt_prompt_label.text = text
	hunt_prompt_label.visible = not text.is_empty()


func _on_trophy_collected(species_id: StringName, loot_name: String, species_count: int, total: int) -> void:
	trophies_shown[species_id] = species_count
	show_toast("Zdobyto trofeum: %s (×%d)" % [loot_name, species_count], Color(0.86, 0.95, 0.7), 3.0)
	if trophy_label != null:
		trophy_label.text = "Trofea łowieckie: %d" % total
		trophy_label.visible = total > 0
