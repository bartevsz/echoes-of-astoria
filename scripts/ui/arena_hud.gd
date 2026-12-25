class_name ArenaHud
extends CanvasLayer

## Maly odczyt areny treningowej: stan postaci (poziom, punkty, atrybuty, HP, kondycja, nieśmiertelność), ustawienia
## przywolywanych wrogow oraz podpowiedz o patrzonym przycisku. Tylko wyswietla tekst z TrainingArena.

var status_label: Label = null
var prompt_label: Label = null
var toast_label: Label = null
var _toast_t: float = 0.0


func _init() -> void:
	layer = 6
	name = "ArenaHud"
	status_label = _make_label(Vector2(16.0, 120.0), 15, Color(0.85, 0.9, 1.0), false)
	prompt_label = _make_label(Vector2(0.0, 0.0), 20, Color(1.0, 0.95, 0.6), true)
	toast_label = _make_label(Vector2(0.0, 0.0), 22, Color(0.6, 1.0, 0.8), true)
	status_label.visible = false
	prompt_label.visible = false
	toast_label.visible = false


func _make_label(pos: Vector2, size: int, col: Color, centered: bool) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	l.add_theme_constant_override("outline_size", 5)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if centered:
		l.set_anchors_preset(Control.PRESET_CENTER_TOP)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.grow_horizontal = Control.GROW_DIRECTION_BOTH
	else:
		l.position = pos
	add_child(l)
	return l


func _ready() -> void:
	# Nad paskami życia i kondycji HUD gracza (dół, środek).
	prompt_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	prompt_label.custom_minimum_size = Vector2(600.0, 0.0)
	prompt_label.offset_left = -300.0
	prompt_label.offset_right = 300.0
	prompt_label.offset_top = -224.0
	prompt_label.offset_bottom = -196.0
	toast_label.position = Vector2(-300.0, 100.0)
	toast_label.custom_minimum_size = Vector2(600.0, 0.0)


func set_status(text: String, shown: bool) -> void:
	status_label.text = text
	status_label.visible = shown


func set_prompt(text: String) -> void:
	prompt_label.text = text
	prompt_label.visible = not text.is_empty()


func toast(text: String, seconds: float = 2.2) -> void:
	toast_label.text = text
	toast_label.visible = true
	_toast_t = seconds


func _process(delta: float) -> void:
	if _toast_t > 0.0:
		_toast_t -= delta
		if _toast_t <= 0.0:
			toast_label.visible = false
