extends Control

## Pole akcji w prawym górnym rogu (claude/hud.md, sekcja 4): mniejsza czcionka, nowe wpisy wpadają od góry
## i spychają starsze w dół, starsze zanikają.

const Style := preload("res://scripts/ui/hud_style.gd")

const WIDTH := 300.0
const LINE_H := 19.0
const MAX_ENTRIES := 6
const LIFE_SEC := 3.2
const FADE_SEC := 0.8
const FONT_SIZE := 15
## Pod paskiem adrenaliny (W7).
const TOP := 40.0

## Od najnowszego (góra) do najstarszego: {label: Label, text: String, color: Color, age: float}
var entries: Array[Dictionary] = []


func _init() -> void:
	name = "ActionFeed"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_TOP_RIGHT)
	offset_left = -WIDTH - 18.0
	offset_right = -18.0
	offset_top = TOP
	offset_bottom = TOP + LINE_H * MAX_ENTRIES


func push(text: String, color: Color = Style.MUTED) -> void:
	var l := Label.new()
	Style.style_label(l, FONT_SIZE, color, 4)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	l.text = text
	l.size = Vector2(WIDTH, LINE_H)
	l.position = Vector2(0.0, -LINE_H)
	l.modulate.a = 0.0
	add_child(l)
	entries.push_front({"label": l, "text": text, "color": color, "age": 0.0})
	while entries.size() > MAX_ENTRIES:
		(entries.pop_back()["label"] as Label).queue_free()


func texts() -> Array[String]:
	var out: Array[String] = []
	for e in entries:
		out.append(String(e["text"]))
	return out


func advance(delta: float) -> void:
	for i in range(entries.size() - 1, -1, -1):
		var e := entries[i]
		e["age"] = float(e["age"]) + delta
		var l := e["label"] as Label
		if float(e["age"]) >= LIFE_SEC:
			l.queue_free()
			entries.remove_at(i)
			continue
		l.position.y = lerpf(l.position.y, i * LINE_H, 1.0 - exp(-14.0 * delta))
		var appear := clampf(float(e["age"]) / 0.12, 0.0, 1.0)
		var leave := clampf((LIFE_SEC - float(e["age"])) / FADE_SEC, 0.0, 1.0)
		l.modulate.a = appear * leave * (1.0 - 0.11 * i)


func _process(delta: float) -> void:
	advance(delta)
