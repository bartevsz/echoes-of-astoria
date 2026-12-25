extends CanvasLayer

## Okno rozmowy (pływający pas u dołu, stały rozmiar) i ciemne przejście kamery. Tekst pojawia się stopniowo;
## LPM — następna kwestia, PPM — od razu cała bieżąca, Esc — po cichu pomiń. Żadnych klawiszy ani instrukcji
## na ekranie. Gdy rozmowa trwa, wejście klawiatury i myszy zostaje tutaj.
## Układ względem ekranu: szerokość 85% pola 5:3, odstęp od dołu 5% wysokości, czcionka (zwykła grubość) jak na
## wzorze kadru. Wysokość paska wynika z liczby linii całej kwestii (1–3), więc nie skacze podczas pisania.

signal advance_requested()
signal skip_requested()
## Cały tekst jest już na ekranie (po czasie albo po PPM).
signal revealed()
## Gracz dokończył tekst prawym przyciskiem (zaraz potem revealed).
signal rushed()

const Style := preload("res://scripts/ui/hud_style.gd")
const DialogueFrame := preload("res://scripts/ui/dialogue_frame.gd")
const FIELD_ASPECT: float = 5.0 / 3.0
const WIDTH_PART: float = 0.85
const GAP_PART: float = 0.05
const FONT_PART: float = 0.0335
const NAME_PART: float = 0.036
const MAX_LINES: int = 3
const TEXT_COLOR := Color(0.93, 0.89, 0.76)
## Wcięcia tekstu jako części wysokości ekranu.
const PAD_SIDE: float = 0.045
const PAD_TOP: float = 0.018
const PAD_BOTTOM: float = 0.022

var chars_per_sec: float = 45.0
var fade: ColorRect = null
var panel: Control = null
var name_label: Label = null
var text_label: RichTextLabel = null
var capturing: bool = false

var _shown: float = 0.0
var _italic: Font = null
var _font_size: int = 23
var _lines: int = MAX_LINES
var _font: Font = null


func _init() -> void:
	name = "DialogueBox"
	layer = 12
	fade = ColorRect.new()
	fade.color = Color(0.0, 0.0, 0.0, 1.0)
	fade.modulate.a = 0.0
	fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(fade)

	panel = DialogueFrame.new()
	panel.name = "Panel"
	panel.visible = false
	add_child(panel)
	name_label = Label.new()
	name_label.name = "Imie"
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Noto Serif", "Liberation Serif", "DejaVu Serif", "serif"])
	font.font_weight = 400
	_font = font
	Style.style_label(name_label, 26, Style.GOLD, 3)
	name_label.add_theme_font_override("font", _font)
	panel.add_child(name_label)
	text_label = RichTextLabel.new()
	text_label.name = "Tekst"
	text_label.bbcode_enabled = true
	text_label.scroll_active = false
	text_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text_label.visible_characters_behavior = TextServer.VC_CHARS_AFTER_SHAPING
	text_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var italic := font.duplicate() as SystemFont
	italic.font_italic = true
	_italic = italic
	text_label.add_theme_font_override("normal_font", _font)
	text_label.add_theme_font_override("italics_font", italic)
	text_label.add_theme_color_override("default_color", TEXT_COLOR)
	text_label.add_theme_color_override("font_outline_color", Style.OUTLINE)
	text_label.add_theme_constant_override("outline_size", 3)
	panel.add_child(text_label)


func _ready() -> void:
	get_viewport().size_changed.connect(_on_resized)
	layout()


func _on_resized() -> void:
	layout()
	if panel.visible:
		_lines = mini(line_count(text_label.text), MAX_LINES)
		layout()


## Prostokąt okna w jednostkach płótna.
func layout() -> void:
	if not is_inside_tree():
		return
	var area := get_viewport().get_visible_rect().size
	var h := area.y
	_font_size = roundi(h * FONT_PART)
	var name_size := roundi(h * NAME_PART)
	name_label.add_theme_font_size_override("font_size", name_size)
	text_label.add_theme_font_size_override("normal_font_size", _font_size)
	text_label.add_theme_font_size_override("italics_font_size", _font_size)
	var name_h := _font.get_height(name_size)
	var text_h := _font.get_height(_font_size) * _lines + 6.0
	var width := minf(area.x, h * FIELD_ASPECT) * WIDTH_PART
	var height := h * (PAD_TOP + PAD_BOTTOM) + name_h + text_h
	panel.position = Vector2((area.x - width) * 0.5, h * (1.0 - GAP_PART) - height)
	panel.size = Vector2(width, height)
	name_label.position = Vector2(h * PAD_SIDE, h * PAD_TOP)
	text_label.position = Vector2(h * PAD_SIDE, h * PAD_TOP + name_h)
	text_label.size = Vector2(width - 2.0 * h * PAD_SIDE, text_h)
	panel.queue_redraw()


## Górna krawędź najwyższego (3 linie) paska jako część wysokości ekranu — kadr liczy się nad nią.
func top_fraction() -> float:
	var shown := _lines
	_lines = MAX_LINES
	layout()
	var top := panel.position.y / get_viewport().get_visible_rect().size.y
	_lines = shown
	layout()
	return top


## Czy tekst mieści się w oknie (≤ MAX_LINES linii).
func fits(text: String) -> bool:
	return line_count(text) <= MAX_LINES


## Liczba linii całej kwestii przy bieżącej szerokości paska.
func line_count(text: String) -> int:
	var plain := text.replace("[i]", "").replace("[/i]", "")
	var width := text_label.size.x - 12.0
	var tall := _font.get_multiline_string_size(plain, HORIZONTAL_ALIGNMENT_LEFT, width, _font_size).y
	return maxi(1, roundi(tall / _font.get_height(_font_size)))


func show_line(speaker: String, text: String) -> void:
	name_label.text = speaker
	text_label.text = text
	_shown = 0.0
	text_label.visible_characters = 0
	_lines = mini(line_count(text), MAX_LINES)
	layout()
	panel.visible = true


func hide_line() -> void:
	panel.visible = false


func is_revealing() -> bool:
	return text_label.visible_characters >= 0


func reveal_all() -> void:
	if not panel.visible or not is_revealing():
		return
	text_label.visible_characters = -1
	revealed.emit()


func _process(delta: float) -> void:
	if not panel.visible or not is_revealing():
		return
	_shown += delta * chars_per_sec
	if _shown >= float(text_label.get_total_character_count()):
		reveal_all()
	else:
		text_label.visible_characters = int(_shown)


func _input(event: InputEvent) -> void:
	if not capturing:
		return
	var key := event as InputEventKey
	var click := event as InputEventMouseButton
	if key != null and key.pressed and not key.echo:
		if key.keycode == KEY_ESCAPE or key.physical_keycode == KEY_ESCAPE:
			skip_requested.emit()
	elif click != null and click.pressed:
		if click.button_index == MOUSE_BUTTON_LEFT:
			advance_requested.emit()
		elif click.button_index == MOUSE_BUTTON_RIGHT:
			if panel.visible and is_revealing():
				rushed.emit()
				reveal_all()
	if key != null or click != null:
		get_viewport().set_input_as_handled()
