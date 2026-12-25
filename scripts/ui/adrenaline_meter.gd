extends Control

## Pasek adrenaliny w prawym górnym rogu (W7). Przy zerze schowany; pełny zmienia podpis i obwódkę, bez migania.
## Tylko odczyt stanu gracza.

const Style := preload("res://scripts/ui/hud_style.gd")
const ForgedBar := preload("res://scripts/ui/forged_bar.gd")

const WIDTH := 400.0
const HEIGHT := 18.0
const BAR_W := 180.0
const BAR_H := 9.0
const TOP := 12.0
const RIGHT := 18.0
const FILL := Color(0.78, 0.36, 0.08)
const FILL_FULL := Color(0.98, 0.56, 0.1)

var player: PlayerController = null
var bar: ProgressBar
var label: Label
var frame: ReferenceRect
var _full := false


func _init() -> void:
	name = "AdrenalineMeter"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_TOP_RIGHT)
	offset_left = -WIDTH - RIGHT
	offset_right = -RIGHT
	offset_top = TOP
	offset_bottom = TOP + HEIGHT
	modulate.a = 0.0
	label = Label.new()
	Style.style_label(label, 11, Style.MUTED, 4)
	label.text = "ADRENALINA"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.position = Vector2.ZERO
	label.size = Vector2(WIDTH - BAR_W - 18.0, HEIGHT)
	add_child(label)
	bar = ForgedBar.new()
	bar.set("segments", 4)
	bar.set("rivets", false)
	bar.set("warn_ratio", 0.0)
	bar.set("fill_color", FILL)
	bar.max_value = 100.0
	bar.value = 0.0
	bar.position = Vector2(WIDTH - BAR_W - 3.0, (HEIGHT - BAR_H) * 0.5)
	bar.size = Vector2(BAR_W, BAR_H)
	add_child(bar)
	frame = ReferenceRect.new()
	frame.editor_only = false
	frame.border_color = Color(1.0, 0.74, 0.28)
	frame.border_width = 2.0
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.position = bar.position - Vector2(4.0, 4.0)
	frame.size = bar.size + Vector2(8.0, 8.0)
	frame.visible = false
	add_child(frame)


func _process(delta: float) -> void:
	if player == null or not is_instance_valid(player):
		return
	advance(delta)


func advance(delta: float) -> void:
	var a: RefCounted = player.adrenaline
	bar.max_value = a.maximum()
	bar.value = a.value
	modulate.a = move_toward(modulate.a, 1.0 if a.value > 0.0 else 0.0, delta * 3.0)
	if a.is_full() != _full:
		_full = a.is_full()
		frame.visible = _full
		bar.set("fill_color", FILL_FULL if _full else FILL)
		label.text = "PEŁNA ADRENALINA" if _full else "ADRENALINA"
		label.add_theme_color_override("font_color", Color(1.0, 0.74, 0.28) if _full else Style.MUTED)
		bar.queue_redraw()
