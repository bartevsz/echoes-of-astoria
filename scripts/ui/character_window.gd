class_name CharacterWindow
extends CanvasLayer

## Okno postaci (akcja „postac”, klawisz C) wg wzoru użytkownika: po lewej postać gracza w 3D z paskami zdrowia
## i doświadczenia, u góry poziom i wolne punkty, pośrodku trzy duże karty zdolności głównych (Sprawność, Siła,
## Atletyka), po prawej cztery karty zdolności z drzewami perków (Aparycja, Budowa, Koncentracja, Wiara).
## Klik w prawą kartę otwiera drzewo perków (PerkTreeView). Grafika rysowana wektorowo w kodzie.
## Otwarte okno zwalnia kursor i blokuje wejście gracza (CombatInput.push_ui_block); gra nie jest pauzowana.

const Ornament := preload("res://scripts/ui/ui_ornament.gd")
const Style := preload("res://scripts/ui/hud_style.gd")
const Portrait := preload("res://scripts/ui/player_portrait.gd")
const ICON_PATH := "res://assets/ui/character/%s.svg"

const ACCENT := Color(0.86, 0.74, 0.46)
const TEXT := Color(0.9, 0.88, 0.82)
const MUTED := Color(0.66, 0.64, 0.59)
const GOOD := Color(0.62, 0.84, 0.52)
const CARD_BG := Color(0.129, 0.149, 0.180, 0.97)
const CARD_EDGE := Color(0.56, 0.50, 0.37, 0.8)
const PERK_ABILITIES: Array[StringName] = [&"aparycja", &"budowa", &"koncentracja", &"wiara"]
const MAIN_ABILITIES: Array[StringName] = [&"sprawnosc", &"sila", &"atletyka"]

## Rozmiar płótna wzoru; całość skaluje się do ekranu z zachowaniem proporcji.
const DESIGN := Vector2(1344.0, 756.0)
## Jednostek płótna na jednostkę wzorca ozdób 2000×1125.
const PX := 1344.0 / 2000.0

@export var player_path: NodePath = NodePath("../Player")

var progression: CharacterProgression = null
## Gracz (zdrowie, broń w portrecie); HUD ustawia go wprost, inaczej szukany w grupie „player”.
var player: Node = null
var root_control: Control = null
var canvas: Control = null
var header_label: Label = null
var points_label: Label = null
var xp_bar: ProgressBar = null
var xp_label: Label = null
var hp_bar: ProgressBar = null
var hp_label: Label = null
var portrait: Portrait = null
## ability → {"card": Control, "name": Label, "value": Label, "effect": Label, "bar": ProgressBar, "plus": Button, "plus5": Button}
var ability_rows: Dictionary = {}
## Widok drzew perków (ukryty, dopóki gracz nie kliknie karty zdolności z perkami).
var perk_view: PerkTreeView = null

var _background: Control = null
var _fx: Control = null
var _prev_mouse_mode: Input.MouseMode = Input.MOUSE_MODE_VISIBLE
var _blocking: bool = false
var _time: float = 0.0


## Pasek z zaostrzonymi końcami (jak na wzorze).
class HexBar extends ProgressBar:
	var fill_color := Color(0.72, 0.56, 0.27)

	func _init() -> void:
		show_percentage = false
		step = 0.001
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_theme_stylebox_override("background", StyleBoxEmpty.new())
		add_theme_stylebox_override("fill", StyleBoxEmpty.new())
		value_changed.connect(func(_v: float) -> void: queue_redraw())
		changed.connect(queue_redraw)

	static func shape(r: Rect2) -> PackedVector2Array:
		var h := r.size.y * 0.5
		return PackedVector2Array([Vector2(r.position.x, r.position.y + h), Vector2(r.position.x + h, r.position.y),
			Vector2(r.end.x - h, r.position.y), Vector2(r.end.x, r.position.y + h), Vector2(r.end.x - h, r.end.y),
			Vector2(r.position.x + h, r.end.y)])

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		var edge := shape(r)
		draw_colored_polygon(edge, Color(0.075, 0.085, 0.105))
		var filled := clampf((value - min_value) / maxf(max_value - min_value, 0.001), 0.0, 1.0)
		if filled > 0.0:
			var w := maxf(size.x * filled, size.y)
			var fill := shape(Rect2(2.0, 2.0, w - 4.0, size.y - 4.0))
			draw_colored_polygon(fill, fill_color)
			draw_line(Vector2(size.y * 0.5, 3.0), Vector2(w - size.y * 0.5, 3.0), fill_color.lightened(0.35), 1.0)
		edge.append(edge[0])
		draw_polyline(edge, Color(0.56, 0.50, 0.37, 0.85), 1.2, true)


## Karta zdolności: panel z medalionem na lewej krawędzi; karty z perkami są klikalne.
class AbilityCard extends Control:
	signal chosen
	var panel := Rect2()
	var radius := 40.0
	var icon: Texture2D = null
	var clickable := false
	var hover := false

	func _ready() -> void:
		mouse_entered.connect(func() -> void:
			hover = true
			queue_redraw())
		mouse_exited.connect(func() -> void:
			hover = false
			queue_redraw())

	func medallion_center() -> Vector2:
		return Vector2(panel.position.x, size.y * 0.5)

	func _draw() -> void:
		var lit := clickable and hover
		var box := StyleBoxFlat.new()
		box.bg_color = CARD_BG.lightened(0.05) if lit else CARD_BG
		box.border_color = Ornament.GOLD if lit else CARD_EDGE
		box.set_border_width_all(1)
		box.set_corner_radius_all(5)
		box.shadow_color = Color(0.0, 0.0, 0.0, 0.35)
		box.shadow_size = 8
		draw_style_box(box, panel)
		draw_rect(panel.grow(-4.0), Color(CARD_EDGE, 0.16), false, 1.0)
		if clickable:
			var c := Vector2(panel.end.x - 14.0, panel.get_center().y)
			draw_polyline(PackedVector2Array([c + Vector2(-3, -7), c + Vector2(3, 0), c + Vector2(-3, 7)]),
				Ornament.GOLD_LIGHT if lit else Color(Ornament.GOLD, 0.75), 2.0, true)
		Ornament.draw_medallion(self, medallion_center(), radius, icon, Ornament.OWNED)

	func _gui_input(event: InputEvent) -> void:
		var mb := event as InputEventMouseButton
		if clickable and mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			accept_event()
			chosen.emit()


func _ready() -> void:
	layer = 21
	_build_ui()
	visible = false
	set_process(false)
	if progression == null:
		var p := _find_player()
		if p != null and "progression" in p:
			bind_progression(p.progression)


func _exit_tree() -> void:
	if _blocking:
		CombatInput.pop_ui_block()
		_blocking = false


func _find_player() -> Node:
	if player != null and is_instance_valid(player):
		return player
	var p := get_node_or_null(player_path)
	if p == null and is_inside_tree():
		p = get_tree().get_first_node_in_group("player")
	return p


func bind_progression(prog: CharacterProgression) -> void:
	if progression != null and progression != prog:
		if progression.changed.is_connected(refresh):
			progression.changed.disconnect(refresh)
		if progression.xp_changed.is_connected(_on_xp_changed):
			progression.xp_changed.disconnect(_on_xp_changed)
	progression = prog
	if progression != null:
		if not progression.changed.is_connected(refresh):
			progression.changed.connect(refresh)
		if not progression.xp_changed.is_connected(_on_xp_changed):
			progression.xp_changed.connect(_on_xp_changed)
	refresh()


func _on_xp_changed(_xp: float, _to_next: float) -> void:
	if visible:
		refresh()


func _on_hp_changed(current: float, max_value: float) -> void:
	if hp_bar == null:
		return
	hp_bar.max_value = maxf(max_value, 1.0)
	hp_bar.value = clampf(current, 0.0, hp_bar.max_value)
	hp_label.text = "Zdrowie %d / %d" % [int(round(current)), int(round(max_value))]


func _unhandled_input(event: InputEvent) -> void:
	if InputMap.has_action("postac") and event.is_action_pressed("postac"):
		toggle()
		get_viewport().set_input_as_handled()
	elif visible and event.is_action_pressed("ui_cancel"):
		if is_perk_tree_open():
			close_perks()
		else:
			set_open(false)
		get_viewport().set_input_as_handled()


func toggle() -> void:
	set_open(not visible)


func is_open() -> bool:
	return visible


func set_open(open: bool) -> void:
	if open == visible:
		return
	visible = open
	set_process(open)
	if open:
		_prev_mouse_mode = Input.mouse_mode
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		if not _blocking:
			CombatInput.push_ui_block()
			_blocking = true
		player = _find_player()
		if player != null and player.has_signal("hp_changed"):
			if not player.is_connected("hp_changed", _on_hp_changed):
				player.connect("hp_changed", _on_hp_changed)
			_on_hp_changed(float(player.get("current_hp")), float(player.get("max_hp")))
		_layout()
		refresh()
		portrait.open(player)
	else:
		close_perks()
		canvas.visible = true
		portrait.close()
		if _blocking:
			CombatInput.pop_ui_block()
			_blocking = false
		Input.mouse_mode = _prev_mouse_mode


## Rozdaje punkty nauki z poziomu okna (przycisk „+” / „+5”).
func spend_on_ability(ability: StringName, amount: int) -> bool:
	if progression == null:
		return false
	var room := CharacterProgression.ability_max() - progression.get_attribute(ability)
	var n := mini(mini(amount, progression.unspent_points), room)
	if n <= 0:
		return false
	return progression.allocate_attribute(ability, n)


func unlock_from_window(perk_id: StringName) -> bool:
	return progression != null and progression.unlock_perk(perk_id)


# --- drzewa perków ---

## Otwiera drzewo perków zdolności nad oknem (false: zdolność bez perków).
func open_perks(ability: StringName) -> bool:
	if progression == null or not PERK_ABILITIES.has(ability):
		return false
	perk_view.setup(ability, progression)
	perk_view.show()
	return true


func close_perks() -> void:
	if perk_view != null:
		perk_view.hide()


func is_perk_tree_open() -> bool:
	return perk_view != null and perk_view.visible


## Drzewo zasłania okno: portret wtedy nie renderuje; po powrocie odświeżone karty i punkty.
func _on_perk_view_visibility() -> void:
	canvas.visible = not perk_view.visible
	if perk_view.visible:
		portrait.close()
	elif visible:
		refresh()
		portrait.open(player)


# --- budowa interfejsu ---

func _build_ui() -> void:
	root_control = Control.new()
	root_control.name = "Root"
	root_control.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_control.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(root_control)

	_background = Control.new()
	_background.name = "Background"
	_background.set_anchors_preset(Control.PRESET_FULL_RECT)
	_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_background.draw.connect(func() -> void: Ornament.draw_background(_background, _background.size))
	root_control.add_child(_background)

	canvas = Control.new()
	canvas.name = "Canvas"
	canvas.size = DESIGN
	canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.draw.connect(_draw_canvas)
	root_control.add_child(canvas)
	root_control.resized.connect(_layout)

	# Drzewo perków leży nad oknem i samo obsługuje Esc (w _input), więc zamyka się przed oknem.
	perk_view = PerkTreeView.new()
	perk_view.name = "PerkTreeView"
	perk_view.visible = false
	add_child(perk_view)
	perk_view.closed.connect(perk_view.hide)
	perk_view.visibility_changed.connect(_on_perk_view_visibility)

	var title := _label("POSTAĆ", 24, ACCENT)
	_place(title, Rect2(472.0, 58.0, 400.0, 34.0))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	header_label = _label("Poziom 1", 19, ACCENT)
	_place(header_label, Rect2(75.0, 52.0, 150.0, 46.0))
	header_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	header_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	points_label = _label("Punkty nauki: 0", 14, MUTED)
	_place(points_label, Rect2(1081.0, 52.0, 188.0, 46.0))
	points_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	points_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	points_label.add_theme_constant_override("line_spacing", -2)

	portrait = Portrait.new()
	_place(portrait, Rect2(84.0, 185.0, 306.0, 421.0))

	hp_bar = _bar(Rect2(76.0, 635.0, 322.0, 20.0), Color(0.52, 0.11, 0.09))
	hp_bar.name = "HPBar"
	hp_label = _bar_text(hp_bar, "Zdrowie")
	xp_bar = _bar(Rect2(76.0, 664.0, 322.0, 20.0), Color(0.55, 0.42, 0.17))
	xp_bar.name = "XPBar"
	xp_label = _bar_text(xp_bar, "Doświadczenie")

	var big_y: Array[float] = [176.0, 359.0, 543.0]
	for i in MAIN_ABILITIES.size():
		_build_card(MAIN_ABILITIES[i], Rect2(520.0, big_y[i], 353.0, 139.0), 50.0, false)
	var small_y: Array[float] = [176.0, 309.5, 443.0, 576.5]
	for i in PERK_ABILITIES.size():
		_build_card(PERK_ABILITIES[i], Rect2(983.0, small_y[i], 290.0, 108.0), 39.0, true)

	var hint := _label("Aparycja, Budowa, Koncentracja i Wiara: kliknij kartę, aby otworzyć drzewo perków   ·   C / Esc — zamknij", 13, MUTED)
	_place(hint, Rect2(422.0, 698.0, 860.0, 22.0))
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	_fx = Control.new()
	_fx.name = "Lightning"
	_fx.size = DESIGN
	_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fx.material = Ornament.additive_material()
	_fx.draw.connect(_draw_lightning)
	canvas.add_child(_fx)
	_layout()


func _place(c: Control, r: Rect2) -> void:
	canvas.add_child(c)
	c.position = r.position
	c.size = r.size


func _bar(r: Rect2, color: Color) -> HexBar:
	var b := HexBar.new()
	b.fill_color = color
	_place(b, r)
	return b


func _bar_text(bar: Control, text: String) -> Label:
	var l := _label(text, 13, TEXT)
	l.set_anchors_preset(Control.PRESET_FULL_RECT)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	bar.add_child(l)
	return l


## Karta zdolności; `r` = panel w układzie płótna, medalion na jego lewej krawędzi.
func _build_card(ab: StringName, r: Rect2, radius: float, perks: bool) -> void:
	var card := AbilityCard.new()
	card.name = "Ability_%s" % ab
	var reach := radius + 2.0
	var height := maxf(r.size.y, radius * 2.0)
	_place(card, Rect2(r.position.x - reach, r.position.y - (height - r.size.y) * 0.5, r.size.x + reach, height))
	card.panel = Rect2(reach, (height - r.size.y) * 0.5, r.size.x, r.size.y)
	card.radius = radius
	var path := ICON_PATH % ab
	card.icon = load(path) as Texture2D if ResourceLoader.exists(path) else null
	card.clickable = perks
	if perks:
		card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		card.tooltip_text = "%s\nKliknij, aby otworzyć drzewo perków." % CharacterProgression.ability_description(ab)
		card.chosen.connect(open_perks.bind(ab))
	else:
		card.tooltip_text = CharacterProgression.ability_description(ab)

	var big := not perks
	var left := card.panel.position.x + radius + (12.0 if big else 8.0)
	var right := card.panel.end.x - (16.0 if big else 26.0)
	var top := card.panel.position.y + (11.0 if big else 6.0)
	var row_h := 30.0 if big else 26.0

	var plus5 := _button("+5", spend_on_ability.bind(ab, 5))
	card.add_child(plus5)
	plus5.position = Vector2(right - 32.0, top + 2.0)
	plus5.size = Vector2(32.0, row_h - 4.0)
	var plus := _button("+", spend_on_ability.bind(ab, 1))
	card.add_child(plus)
	plus.position = Vector2(right - 62.0, top + 2.0)
	plus.size = Vector2(26.0, row_h - 4.0)

	var value_l := _label("10 / 70", 17 if big else 14, ACCENT)
	card.add_child(value_l)
	value_l.position = Vector2(right - 126.0, top)
	value_l.size = Vector2(58.0, row_h)
	value_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

	var name_l := _label(CharacterProgression.ability_name(ab), 21 if big else 17, TEXT)
	card.add_child(name_l)
	name_l.position = Vector2(left, top)
	name_l.size = Vector2(right - 126.0 - left, row_h)
	name_l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

	var bar := HexBar.new()
	card.add_child(bar)
	var bar_h := 15.0 if big else 13.0
	bar.position = Vector2(left, card.panel.end.y - bar_h - (13.0 if big else 9.0))
	bar.size = Vector2(right - left, bar_h)

	var effect_l := _label("", 14 if big else 13, MUTED)
	effect_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	effect_l.add_theme_constant_override("line_spacing", -3)
	effect_l.clip_text = true
	card.add_child(effect_l)
	effect_l.position = Vector2(left, top + row_h + 2.0)
	effect_l.size = Vector2(right - left, bar.position.y - top - row_h - 4.0)
	effect_l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

	ability_rows[ab] = {"card": card, "name": name_l, "value": value_l, "effect": effect_l, "bar": bar, "plus": plus, "plus5": plus5}


func _button(text: String, pressed: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", Style.font())
	b.add_theme_font_size_override("font_size", 14)
	b.add_theme_color_override("font_color", Ornament.GOLD_LIGHT)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_disabled_color", Color(0.45, 0.43, 0.38))
	var states := {
		"normal": [Color(0.24, 0.19, 0.09), Ornament.GOLD],
		"hover": [Color(0.38, 0.29, 0.12), Ornament.GOLD_LIGHT],
		"pressed": [Color(0.16, 0.12, 0.06), Ornament.GOLD_LIGHT],
		"disabled": [Color(0.10, 0.11, 0.13), Color(0.3, 0.29, 0.25, 0.7)],
	}
	for state: String in states:
		var sb := StyleBoxFlat.new()
		sb.bg_color = states[state][0]
		sb.border_color = states[state][1]
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(3)
		b.add_theme_stylebox_override(state, sb)
	b.pressed.connect(pressed)
	return b


func _label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	Style.style_label(l, size, color, 3)
	return l


func _layout() -> void:
	if canvas == null or not root_control.is_inside_tree():
		return
	var view := root_control.size
	if view.x <= 0.0 or view.y <= 0.0:
		return
	var k := minf(view.x / DESIGN.x, view.y / DESIGN.y)
	canvas.scale = Vector2(k, k)
	canvas.position = ((view - DESIGN * k) * 0.5).round()
	_background.queue_redraw()


func _draw_canvas() -> void:
	# Rama okna i linia nagłówka z rombem.
	Ornament.draw_frame(canvas, Rect2(34.0, 22.0, 1276.0, 712.0), PX)
	for seg: Array in [[Vector2(85.0, 118.0), Vector2(648.0, 118.0)], [Vector2(696.0, 118.0), Vector2(1260.0, 118.0)],
			[Vector2(500.0, 126.0), Vector2(650.0, 126.0)], [Vector2(694.0, 126.0), Vector2(844.0, 126.0)]]:
		canvas.draw_line(seg[0], seg[1], CARD_EDGE, 1.2, true)
	canvas.draw_polyline(PackedVector2Array([Vector2(648, 118), Vector2(672, 139), Vector2(696, 118)]), Ornament.GOLD, 2.0, true)
	canvas.draw_polyline(PackedVector2Array([Vector2(672, 116), Vector2(678, 123), Vector2(672, 130), Vector2(666, 123), Vector2(672, 116)]), Ornament.GOLD, 1.4, true)
	# Pola: poziom i wolne punkty.
	for r: Rect2 in [Rect2(75.0, 52.0, 150.0, 46.0), Rect2(1081.0, 52.0, 188.0, 46.0)]:
		canvas.draw_rect(r, CARD_BG)
		canvas.draw_rect(r, CARD_EDGE, false, 1.2)
	# Rama postaci: panel, poświata i krąg geometryczny za postacią.
	var frame := Rect2(76.0, 177.0, 322.0, 438.0)
	canvas.draw_rect(frame.grow(-11.0), Color(0.11, 0.128, 0.156))
	var c := Vector2(237.0, 379.0)
	for i in 8:
		canvas.draw_circle(c, 150.0 - 16.0 * i, Color(0.45, 0.52, 0.66, 0.012), true, -1.0, true)
	var line := Color(0.62, 0.64, 0.68, 0.16)
	for radius: float in [44.0, 74.0, 106.0, 122.0]:
		canvas.draw_arc(c, radius, 0.0, TAU, 96, line, 1.0, true)
	for square: float in [0.0, PI * 0.25]:
		var pts := PackedVector2Array()
		for i in 5:
			pts.append(c + Vector2.from_angle(square + PI * 0.25 + TAU * i / 4.0) * 106.0)
		canvas.draw_polyline(pts, line, 1.0, true)
	for i in 8:
		var d := Vector2.from_angle(TAU * i / 8.0 - PI * 0.5)
		canvas.draw_line(c + d * 74.0, c + d * 140.0, line, 1.0, true)
		canvas.draw_arc(c + d * (122.0 if i % 2 == 0 else 106.0), 9.0 if i % 2 == 0 else 5.0, 0.0, TAU, 24, line, 1.0, true)
	Ornament.draw_frame(canvas, frame, PX, Color(Ornament.FRAME, 0.9), false)
	# Linia łącząca medaliony zdolności głównych.
	canvas.draw_line(Vector2(520.0, 246.0), Vector2(520.0, 612.0), Color(Ornament.GOLD, 0.45), 1.5, true)


func _draw_lightning() -> void:
	var paths: Array = [
		[[525, 106], [590, 122], [650, 117]], [[696, 119], [770, 127], [845, 106]],
		[[84, 270], [88, 214], [112, 186], [168, 178]], [[396, 490], [400, 560], [370, 606], [322, 614]],
		[[520, 296], [516, 336], [520, 379]], [[520, 479], [516, 520], [520, 564]],
		[[776, 690], [830, 684], [872, 662], [878, 640]],
		[[1180, 172], [1256, 171], [1277, 196], [1275, 268]], [[1170, 437], [1250, 439], [1277, 470]],
		[[1270, 596], [1276, 640], [1262, 682]],
	]
	for i in paths.size():
		var pts := PackedVector2Array()
		for p: Array in paths[i]:
			pts.append(Vector2(p[0], p[1]))
		Ornament.draw_lightning(_fx, pts, PX * 0.7, 0.75, 31 + i * 7, i != 4 and i != 5, 4.0)


## Błyskawice lekko pulsują.
func _process(delta: float) -> void:
	_time += delta
	if _fx != null:
		_fx.modulate.a = 0.82 + 0.18 * sin(_time * 2.3) * sin(_time * 3.7)


# --- odświeżanie ---

func refresh() -> void:
	if root_control == null or progression == null:
		return
	var p := progression
	header_label.text = "Poziom %d" % p.level
	if p.is_max_level():
		xp_label.text = "Doświadczenie: poziom maksymalny (%d)" % CharacterProgression.max_character_level()
		xp_bar.max_value = 1.0
		xp_bar.value = 1.0
	else:
		var need := p.xp_to_next()
		xp_label.text = "Doświadczenie %d / %d" % [int(p.xp), int(need)]
		xp_bar.max_value = maxf(1.0, need)
		xp_bar.value = p.xp
	points_label.text = "Punkty nauki: %d\nPunkty perków: %d" % [p.unspent_points, p.perk_points]
	points_label.add_theme_color_override("font_color", GOOD if p.unspent_points > 0 or p.perk_points > 0 else MUTED)
	var amax := CharacterProgression.ability_max()
	for ab: StringName in ability_rows:
		var row: Dictionary = ability_rows[ab]
		var val := p.get_attribute(ab)
		(row["value"] as Label).text = "%d / %d" % [val, amax]
		(row["effect"] as Label).text = ability_effect_text(ab)
		var bar := row["bar"] as ProgressBar
		bar.max_value = amax
		bar.value = val
		var can := p.unspent_points > 0 and val < amax
		(row["plus"] as Button).disabled = not can
		(row["plus5"] as Button).disabled = not can
	if is_perk_tree_open():
		perk_view.refresh()


## Opis bieżącego działania zdolności (liczby z data/abilities.json, przecinek dziesiętny jak w dokumentach).
func ability_effect_text(ab: StringName) -> String:
	if progression == null:
		return ""
	var p := progression
	match ab:
		&"sprawnosc":
			var u := p.get_weapon_skill()
			return "Biegłość w broni białej: U = %d / 100 (klasa S%d)" % [u, CombatFormulas.skill_class(u)]
		&"sila":
			return "Obrażenia fizyczne: STR %d · broń ciężka wymaga Siły %d" % [p.get_attribute(ab), _heavy_requirement()]
		&"atletyka":
			return "Ruch %s · dystans uniku %s · czas regeneracji kondycji %s" % [
				_pct(p.move_speed_scale() - 1.0, true), _pct(p.dodge_distance_scale() - 1.0, true), _pct(p.stamina_regen_time_scale() - 1.0, true)]
		&"aparycja":
			return "Ceny korzystniejsze o %s" % _pct(1.0 - p.price_multiplier(true), false)
		&"budowa":
			return "Redukcja otrzymywanych obrażeń %s" % _pct(p.damage_reduction_all(), false)
		&"koncentracja":
			return "Szansa na trafienie krytyczne %s · mnożnik krytyka ×%s" % [_pct(p.crit_chance(), false), _num(p.crit_multiplier())]
		&"wiara":
			return "Ochrona przed magią %s" % _pct(p.magic_protection(), false)
	return ""


func _heavy_requirement() -> int:
	var hw: Dictionary = CharacterProgression.abilities_config().get("heavy_weapon_strength", {})
	var best := 0
	for k: Variant in hw:
		if k is String and String(k).begins_with("_"):
			continue
		if hw[k] is float or hw[k] is int:
			best = maxi(best, int(hw[k]))
	return best


static func _num(v: float) -> String:
	var s := "%.2f" % v
	s = s.rstrip("0").rstrip(".")
	return s.replace(".", ",")


static func _pct(v: float, signed: bool) -> String:
	var s := _num(absf(v) * 100.0) + "%"
	if signed:
		if v > 0.00001:
			return "+" + s
		if v < -0.00001:
			return "−" + s
	return s
