extends Control

## Mikstura lecząca w prawym dolnym rogu (G7): kuta tarcza, flakon i klawisz. Gotowa: pełny kolor; działa albo trwa
## odstęp: szara, z ciemnym wycinkiem malejącym zgodnie z ruchem zegara i złotym łukiem postępu; brak mikstur: szara.
## Rysunek wektorowy (skaluje się z rozdzielczością), stan tylko czytany z PlayerController.

const Style := preload("res://scripts/ui/hud_style.gd")

enum State { READY, BUSY, EMPTY }

const ICON := 64.0
const MARGIN := Vector2(20.0, 18.0)
const ACTION := &"mikstura"
const FLASH_SEC := 0.5

var player: PlayerController = null
var state: State = State.READY
var progress: float = 1.0
var flash_t: float = 0.0
var key_label: Label = null


func _init() -> void:
	name = "PotionIcon"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	offset_left = -ICON - MARGIN.x
	offset_top = -ICON - MARGIN.y
	offset_right = -MARGIN.x
	offset_bottom = -MARGIN.y
	key_label = Label.new()
	key_label.name = "KeyLabel"
	Style.style_label(key_label, 14, Style.BONE, 3)
	key_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	key_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	key_label.position = Vector2(-7.0, ICON - 17.0)
	key_label.size = Vector2(22.0, 20.0)
	add_child(key_label)


func _ready() -> void:
	key_label.text = action_key_text(ACTION)


## Nazwa klawisza akcji wg układu klawiatury gracza; pusty tekst, gdy akcja nie ma klawisza.
static func action_key_text(action: StringName) -> String:
	if InputMap.has_action(action):
		for ev in InputMap.action_get_events(action):
			if ev is InputEventKey:
				var code := (ev as InputEventKey).keycode
				if code == KEY_NONE:
					code = (ev as InputEventKey).physical_keycode
				return OS.get_keycode_string(code)
	return ""


func _process(delta: float) -> void:
	if player == null or not is_instance_valid(player):
		return
	var ratio := snappedf(player.potion_ready_ratio(), 0.005)
	var next := State.READY if ratio >= 1.0 else State.BUSY
	if not player.has_potion():
		next = State.EMPTY
	if next == State.READY and state != State.READY:
		flash_t = FLASH_SEC
	if next != state or ratio != progress or flash_t > 0.0:
		state = next
		progress = ratio
		flash_t = maxf(0.0, flash_t - delta)
		key_label.modulate.a = 1.0 if state == State.READY else 0.55
		queue_redraw()


## Barwa w stanie zajętym: szarość o tej samej jasności, lekko przyciemniona.
func _tint(c: Color) -> Color:
	if state == State.READY:
		return c
	var g := c.get_luminance() * 0.72
	return Color(g, g * 0.98, g * 0.94, c.a)


func _draw() -> void:
	var c := Vector2(ICON, ICON) * 0.5
	var r := ICON * 0.5 - 3.0
	# Tarcza: czarna obwódka, żelazny pierścień z nitami, ciemne wnętrze.
	draw_circle(c, r + 3.0, Color(0.03, 0.025, 0.02, 0.9), true, -1.0, true)
	draw_circle(c, r + 1.6, Color(0.24, 0.21, 0.18), true, -1.0, true)
	draw_arc(c, r + 0.8, PI * 1.08, PI * 1.92, 32, Color(0.5, 0.45, 0.36, 0.85), 1.2, true)
	draw_circle(c, r - 3.4, Color(0.085, 0.065, 0.055, 0.96), true, -1.0, true)
	for i in 4:
		var n := c + Vector2.from_angle(PI * 0.25 + PI * 0.5 * i) * (r - 0.9)
		draw_circle(n, 1.9, Color(0.1, 0.08, 0.07), true, -1.0, true)
		draw_circle(n - Vector2(0.4, 0.4), 1.1, Color(0.56, 0.49, 0.38), true, -1.0, true)
	_draw_flask(c)
	if state == State.BUSY:
		var left := minf(1.0 - progress, 0.99)  # pełne koło domknęłoby wielokąt w jednym punkcie
		var pie := PackedVector2Array([c])
		var steps := maxi(3, int(48.0 * left))
		for i in steps + 1:
			pie.append(c + Vector2.from_angle(-PI * 0.5 + TAU * lerpf(1.0 - left, 1.0, float(i) / steps)) * (r - 3.4))
		if left > 0.01:
			draw_colored_polygon(pie, Color(0.02, 0.015, 0.01, 0.55))
		if progress > 0.01:
			draw_arc(c, r - 1.4, -PI * 0.5, -PI * 0.5 + TAU * progress, 48, Style.GOLD, 2.6, true)
	elif flash_t > 0.0:
		var k := flash_t / FLASH_SEC
		draw_arc(c, r - 1.4, 0.0, TAU, 48, Color(Style.GOLD, k), 3.0, true)
	# Klawisz w lewym dolnym rogu tarczy.
	if not key_label.text.is_empty():
		var box := Rect2(key_label.position, key_label.size)
		draw_rect(box.grow(1.0), Color(0.03, 0.025, 0.02, 0.95))
		draw_rect(box, Color(0.24, 0.21, 0.18))
		draw_rect(box.grow(-1.5), Color(0.12, 0.1, 0.085))


## Pękaty flakon z korkiem, sznurkiem i czerwonym płynem.
func _draw_flask(c: Vector2) -> void:
	var body := c + Vector2(0.0, 6.0)
	var br := 13.5
	var glass := _tint(Color(0.35, 0.37, 0.33))
	var liquid := _tint(Color(0.6, 0.07, 0.055))
	var neck := Rect2(c.x - 4.2, c.y - 15.5, 8.4, 11.0)
	draw_circle(body, br + 1.4, Color(0.02, 0.015, 0.01), true, -1.0, true)
	draw_rect(neck.grow(1.4), Color(0.02, 0.015, 0.01))
	draw_rect(neck, glass.darkened(0.35))
	draw_circle(body, br, glass.darkened(0.3), true, -1.0, true)
	# Płyn: dolna część koła do linii tafli, jaśniejszy od strony światła.
	var pts := PackedVector2Array()
	var cols := PackedColorArray()
	var level := asin(clampf(3.5 / (br - 1.6), 0.0, 1.0))
	for i in 25:
		var a := lerpf(-level, PI + level, float(i) / 24.0)
		var p := Vector2.from_angle(a) * (br - 1.6)
		pts.append(body + p)
		cols.append(liquid.lightened(0.22) if p.x < -4.0 and p.y < 5.0 else liquid.darkened(clampf((p.y + p.x) / 34.0, 0.0, 0.5)))
	draw_polygon(pts, cols)
	var surf := (br - 1.6) * cos(level)
	draw_line(body + Vector2(-surf, -3.5), body + Vector2(surf, -3.5), liquid.lightened(0.38), 1.4, true)
	# Kołnierz, sznurek, korek.
	draw_rect(Rect2(neck.position + Vector2(-1.6, 6.8), Vector2(neck.size.x + 3.2, 2.6)), _tint(Color(0.55, 0.43, 0.24)))
	draw_rect(Rect2(neck.position + Vector2(-1.4, -0.4), Vector2(neck.size.x + 2.8, 2.6)), glass.lightened(0.15))
	draw_rect(Rect2(neck.position + Vector2(0.7, -5.0), Vector2(neck.size.x - 1.4, 5.0)), _tint(Color(0.42, 0.29, 0.17)))
	draw_line(neck.position + Vector2(1.2, -4.4), neck.position + Vector2(neck.size.x - 1.2, -4.4), _tint(Color(0.62, 0.46, 0.29)), 1.0)
	# Odblaski szkła.
	draw_arc(body, br - 3.2, PI * 0.93, PI * 1.32, 12, _tint(Color(0.95, 0.88, 0.8, 0.6)), 1.8, true)
	draw_circle(body + Vector2(5.5, 6.0), 1.3, _tint(Color(1.0, 0.75, 0.65, 0.35)), true, -1.0, true)
