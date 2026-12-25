extends CanvasLayer

## Mały cel zadania (lewy górny róg, pod licznikiem trofeów; prawy róg należy do adrenaliny, środek do poziomu),
## i podpowiedź klawisza u dołu. Bez błysków i dźwięków.

const Style := preload("res://scripts/ui/hud_style.gd")
var box: VBoxContainer = null
var title_label: Label = null
var goal_label: Label = null
var prompt_label: Label = null


func _init() -> void:
	name = "QuestTracker"
	layer = 7
	box = VBoxContainer.new()
	box.name = "Cel"
	box.position = Vector2(20.0, 46.0)
	box.size = Vector2(300.0, 0.0)
	box.add_theme_constant_override("separation", 0)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.visible = false
	add_child(box)
	title_label = Label.new()
	Style.style_label(title_label, 15, Style.GOLD, 4)
	box.add_child(title_label)
	goal_label = Label.new()
	Style.style_label(goal_label, 14, Style.BONE, 4)
	goal_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	goal_label.custom_minimum_size = Vector2(300.0, 0.0)
	box.add_child(goal_label)

	prompt_label = _bottom(20, Color(0.96, 0.9, 0.72), -192.0, -164.0, 260.0)


func _bottom(size: int, color: Color, top: float, bottom: float, half: float) -> Label:
	var l := Label.new()
	Style.style_label(l, size, color, 5)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	l.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	l.offset_left = -half
	l.offset_right = half
	l.offset_top = top
	l.offset_bottom = bottom
	l.visible = false
	add_child(l)
	return l


func set_goal(title: String, goal: String) -> void:
	title_label.text = title
	goal_label.text = goal
	box.visible = not goal.is_empty()


func set_prompt(text: String) -> void:
	prompt_label.text = text
	prompt_label.visible = not text.is_empty()
