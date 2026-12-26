extends CanvasLayer

## Menu pauzy (ESC): Wznów, Ustawienia, Wyjdź oraz ekran ustawień grafiki. Tworzy je węzeł ustawień
## (scripts/settings/graphics_settings.gd), więc jest jedno i działa w każdej scenie.
## Pauza: get_tree().paused, czas silnika 0 (stoją też shadery z TIME i cząsteczki), węzły z PROCESS_MODE_ALWAYS
## przestawiane na czas pauzy na PAUSABLE (statusy, efekty walki i ich dźwięki), zegar GameClock stoi.

const Frame := preload("res://scripts/ui/dialogue_frame.gd")
const Style := preload("res://scripts/ui/hud_style.gd")
const GameClock := preload("res://scripts/settings/game_clock.gd")
const DialogueBoxScript := preload("res://scripts/ui/dialogue_box.gd")
const FONT_PATH := "res://assets/fonts/NotoSerif-Regular.ttf"
const BRONZE := Color(0.52, 0.38, 0.2, 0.95)
const DIM := Color(0.0, 0.0, 0.0, 0.62)
const PANEL_W: float = 440.0
const GROUP := &"pause_menu"
## Akcje, które muszą być puszczone, zanim postać znów przyjmie wejście po zamknięciu menu.
const HELD_ACTIONS: Array[StringName] = [&"attack_light", &"attack_heavy", &"blok", &"jump", &"dodge", &"interact"]

var settings: Node = null
## Zamiast get_tree().quit() (testy).
var quit_action: Callable = Callable()

var root_control: Control = null
var main_box: VBoxContainer = null
var settings_box: VBoxContainer = null
var confirm_box: VBoxContainer = null
var resume_button: Button = null
var settings_button: Button = null
var quit_button: Button = null
var back_button: Button = null
var defaults_button: Button = null
var confirm_no: Button = null
var confirm_yes: Button = null
var rows: Dictionary = {}

var _open: bool = false
var _releasing: int = 0
var _prev_mouse: Input.MouseMode = Input.MOUSE_MODE_VISIBLE
var _prev_time_scale: float = 1.0
var _always: Array[Node] = []


## Wiersz ustawienia: nazwa z lewej, „‹ wartość ›” z prawej; strzałki lewo/prawo, Enter albo klik zmieniają.
class SettingRow extends Button:
	signal stepped(direction: int)
	var title: Label
	var value: Label

	func _init(text_left: String) -> void:
		custom_minimum_size = Vector2(0.0, 31.0)
		for i in 2:
			var label := Label.new()
			label.set_anchors_preset(Control.PRESET_FULL_RECT)
			label.offset_left = 14.0
			label.offset_right = -14.0
			label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			label.mouse_filter = Control.MOUSE_FILTER_IGNORE
			add_child(label)
			if i == 0:
				title = label
				title.text = text_left
			else:
				value = label
				value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT

	func show_value(text_right: String) -> void:
		value.text = "‹   %s   ›" % text_right

	func _gui_input(event: InputEvent) -> void:
		var click := event as InputEventMouseButton
		if event.is_action_pressed("ui_left", true):
			stepped.emit(-1)
		elif event.is_action_pressed("ui_right", true) or event.is_action_pressed("ui_accept"):
			stepped.emit(1)
		elif click != null and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
			# Lewy znak „‹” stoi przed wartością; klik po jego stronie cofa.
			var from := size.x - 14.0 - value.get_theme_font("font").get_string_size(value.text,
					HORIZONTAL_ALIGNMENT_LEFT, -1, value.get_theme_font_size("font_size")).x
			stepped.emit(-1 if click.position.x > from - 8.0 and click.position.x < from + 24.0 else 1)
		else:
			return
		grab_focus()
		accept_event()


func _ready() -> void:
	layer = 60
	add_to_group(GROUP)
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	root_control.visible = false
	set_physics_process(false)
	if settings != null:
		settings.changed.connect(refresh)


func _exit_tree() -> void:
	if _open:
		close()
	_end_release()


func is_open() -> bool:
	return _open


# --- otwieranie i zamykanie ---------------------------------------------------------------------------

func open() -> void:
	if _open:
		return
	_open = true
	_end_release()
	_prev_mouse = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	CombatInput.push_ui_block()
	HitStop.reset()
	_prev_time_scale = Engine.time_scale
	_always.clear()
	_collect_always(get_tree().root)
	get_tree().paused = true
	for n in _always:
		n.process_mode = Node.PROCESS_MODE_PAUSABLE
	Engine.time_scale = 0.0
	GameClock.pause()
	root_control.visible = true
	_show(main_box, resume_button)


func close() -> void:
	if not _open:
		return
	_open = false
	root_control.visible = false
	Engine.time_scale = _prev_time_scale
	get_tree().paused = false
	for n in _always:
		if is_instance_valid(n):
			n.process_mode = Node.PROCESS_MODE_ALWAYS
	_always.clear()
	GameClock.resume()
	Input.mouse_mode = _prev_mouse
	# Blokada wejścia trzyma jeszcze chwilę: klik „Wznów” ani trzymany przycisk nie może zaatakować.
	_releasing = 2
	set_physics_process(true)


func _collect_always(n: Node) -> void:
	for child: Node in n.get_children():
		if child == settings or child == self:
			continue
		if child.process_mode == Node.PROCESS_MODE_ALWAYS:
			_always.append(child)
		_collect_always(child)


func _physics_process(_delta: float) -> void:
	if _releasing <= 0:
		return
	for action in HELD_ACTIONS:
		if InputMap.has_action(action) and Input.is_action_pressed(action):
			_releasing = 2
			return
	_releasing -= 1
	if _releasing == 0:
		set_physics_process(false)
		CombatInput.pop_ui_block()


func _end_release() -> void:
	if _releasing > 0:
		_releasing = 0
		set_physics_process(false)
		CombatInput.pop_ui_block()


# --- ESC ------------------------------------------------------------------------------------------------

static func _is_back(event: InputEvent) -> bool:
	var key := event as InputEventKey
	if key != null:
		return key.pressed and not key.echo and (key.keycode == KEY_ESCAPE or key.physical_keycode == KEY_ESCAPE)
	var button := event as InputEventJoypadButton
	return button != null and button.pressed and button.button_index == JOY_BUTTON_START


## Otwarte menu bierze ESC jako pierwsze.
func _input(event: InputEvent) -> void:
	if not _open or not _is_back(event):
		return
	get_viewport().set_input_as_handled()
	if main_box.visible:
		close()
	elif settings_box.visible:
		_show(main_box, settings_button)
	else:
		_show(main_box, quit_button)


## Zamknięte menu dostaje ESC dopiero, gdy nikt inny go nie wziął; otwarte okna mają pierwszeństwo.
func _unhandled_input(event: InputEvent) -> void:
	if _open or not _is_back(event):
		return
	for n: Node in get_tree().root.find_children("*", "CanvasLayer", true, false):
		if n is CharacterWindow and (n as CharacterWindow).visible:
			return  # okno postaci i drzewo perków cofają się same
		if n is DialogueBoxScript and n.capturing:
			return  # rozmowa: ESC przewija
		if n is WorldMapOverlay and (n as WorldMapOverlay).visible:
			(n as WorldMapOverlay).set_open(false)
			get_viewport().set_input_as_handled()
			return
	open()
	get_viewport().set_input_as_handled()


# --- wygląd ---------------------------------------------------------------------------------------------

func _build() -> void:
	root_control = Control.new()
	root_control.name = "Menu"
	root_control.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_control.theme = _theme()
	add_child(root_control)
	var dim := ColorRect.new()
	dim.color = DIM
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_control.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_control.add_child(center)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	panel.custom_minimum_size = Vector2(PANEL_W, 0.0)
	center.add_child(panel)
	var frame := Frame.new()
	frame.unit = 1.3
	panel.add_child(frame)
	var margin := MarginContainer.new()
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 30)
	panel.add_child(margin)
	var stack := VBoxContainer.new()
	margin.add_child(stack)

	main_box = _screen(stack, "Pauza")
	resume_button = _button(main_box, "Wznów", close)
	settings_button = _button(main_box, "Ustawienia", func() -> void: _show(settings_box, rows["profil"]))
	quit_button = _button(main_box, "Wyjdź", func() -> void: _show(confirm_box, confirm_no))

	settings_box = _screen(stack, "Ustawienia grafiki")
	for spec: Array in [["profil", "Profil"], ["limit_fps", "Limit FPS"], ["vsync", "V-Sync"], ["skala", "Skala renderowania"],
			["tekstury", "Jakość tekstur"], ["cienie", "Jakość cieni"], ["efekty", "Jakość efektów"],
			["roslinnosc", "Jakość roślinności"], ["zasieg", "Zasięg rysowania"]]:
		var row := SettingRow.new(spec[1])
		row.stepped.connect(step.bind(String(spec[0])))
		settings_box.add_child(row)
		rows[spec[0]] = row
	defaults_button = _button(settings_box, "Przywróć domyślne", func() -> void:
		if settings != null:
			settings.restore_defaults())
	back_button = _button(settings_box, "Wstecz", func() -> void: _show(main_box, settings_button))

	confirm_box = _screen(stack, "Wyjść z gry?")
	var note := Label.new()
	note.text = "Postęp nie zostanie zapisany."
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.add_theme_color_override("font_color", Style.MUTED)
	confirm_box.add_child(note)
	confirm_no = _button(confirm_box, "Nie, zostaję", func() -> void: _show(main_box, quit_button))
	confirm_yes = _button(confirm_box, "Tak, wyjdź", _quit)


func _quit() -> void:
	if quit_action.is_valid():
		quit_action.call()
	else:
		get_tree().quit()


func _theme() -> Theme:
	var theme := Theme.new()
	theme.default_font = load(FONT_PATH) as Font
	theme.default_font_size = 17
	theme.set_color("font_color", "Label", Style.BONE)
	for state: String in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		theme.set_color(state, "Button", Style.BONE)
	theme.set_stylebox("normal", "Button", _box(Color(0.06, 0.065, 0.08, 0.85), Color(BRONZE, 0.4), 1))
	theme.set_stylebox("hover", "Button", _box(Color(0.06, 0.065, 0.08, 0.85), Color(BRONZE, 0.4), 1))
	theme.set_stylebox("pressed", "Button", _box(Color(0.16, 0.12, 0.07, 0.95), Style.GOLD, 2))
	# Zaznaczenie: matowe złoto, grubsza ramka i pasek z lewej, bez poświaty.
	var focus := _box(Color(0.3, 0.22, 0.1, 0.3), Style.GOLD, 1)
	focus.border_width_left = 5
	theme.set_stylebox("focus", "Button", focus)
	return theme


static func _box(back: Color, border: Color, width: int) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = back
	box.border_color = border
	box.set_border_width_all(width)
	box.set_content_margin_all(4.0)
	return box


func _screen(parent: Control, title: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 7)
	parent.add_child(box)
	var label := Label.new()
	label.text = title
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 26)
	label.add_theme_color_override("font_color", Style.GOLD)
	box.add_child(label)
	var line := ColorRect.new()
	line.color = Color(BRONZE, 0.55)
	line.custom_minimum_size = Vector2(0.0, 1.0)
	box.add_child(line)
	return box


func _button(parent: Control, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0.0, 34.0)
	button.pressed.connect(action)
	button.mouse_entered.connect(button.grab_focus)
	parent.add_child(button)
	return button


func _show(screen: VBoxContainer, focus: Control) -> void:
	for box: VBoxContainer in [main_box, settings_box, confirm_box]:
		box.visible = box == screen
	for row: SettingRow in rows.values():
		if not row.mouse_entered.is_connected(row.grab_focus):
			row.mouse_entered.connect(row.grab_focus)
	refresh()
	focus.grab_focus()


# --- ustawienia -----------------------------------------------------------------------------------------

func _options(key: String) -> Array:
	match key:
		"profil":
			return settings.data["profile"].map(func(p: Dictionary) -> String: return p["id"])
		"limit_fps":
			return settings.data["limity_fps"].map(func(f: float) -> int: return int(f))
		"vsync":
			return [false, true]
		"skala":
			return settings.data["skale"]
	return [0, 1, 2, 3, 4]


func step(direction: int, key: String) -> void:
	if settings == null:
		return
	var options := _options(key)
	var at := options.find(settings.values[key])
	if at < 0:  # „Własne”: strzałka w prawo zaczyna od pierwszego profilu, w lewo od ostatniego
		at = -1 if direction > 0 else options.size()
	var next: int = posmod(at + direction, options.size())
	if key == "profil":
		settings.set_profile(options[next])
	else:
		settings.set_value(key, options[next])


func refresh() -> void:
	if settings == null or rows.is_empty():
		return
	var v: Dictionary = settings.values
	var names: Array = settings.data["nazwy_poziomow"]
	(rows["profil"] as SettingRow).show_value(settings.profile_name())
	(rows["limit_fps"] as SettingRow).show_value("Bez limitu" if int(v["limit_fps"]) == 0 else str(v["limit_fps"]))
	(rows["vsync"] as SettingRow).show_value("Włączony" if v["vsync"] else "Wyłączony")
	(rows["skala"] as SettingRow).show_value("%d%%" % roundi(float(v["skala"]) * 100.0))
	for key: String in ["tekstury", "cienie", "efekty", "roslinnosc"]:
		(rows[key] as SettingRow).show_value(names[int(v[key])])
	(rows["zasieg"] as SettingRow).show_value(settings.data["nazwy_zasiegu"][int(v["zasieg"])])  # „zasięg” jest rodzaju męskiego
