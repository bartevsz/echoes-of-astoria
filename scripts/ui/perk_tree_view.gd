class_name PerkTreeView
extends Control

## Drzewo perków jednej zdolności jako rysunek wektorowy (skrzydła i dłonie, cewka, tors, twarz)
## z medalionami perków połączonymi błyskawicami. Układ: data/perk_tree_layout.json (wzorzec 2000×1125).
## Użycie: add_child(view); view.setup(&"wiara", player.progression); view.closed → ukryj widok.
## Zakup przez CharacterProgression.unlock_perk(). Ukryty widok nie wykonuje żadnej pracy.
## Sterowanie: Q/E, ←/→, LB/RB — zmiana drzewa; WSAD, ↑/↓, Tab, krzyżak/gałka — wybór węzła;
## Enter/spacja/A/klik — wykup; Esc/B/przycisk — powrót.

signal closed
signal ability_changed(ability: StringName)

const Ornament := preload("res://scripts/ui/ui_ornament.gd")
const Hud := preload("res://scripts/ui/hud_style.gd")
const GlowShader := preload("res://shaders/ui_glow_pulse.gdshader")
const LAYOUT_PATH := "res://data/perk_tree_layout.json"
const ICON_PATH := "res://assets/ui/perks/%s.svg"
const DESIGN := Vector2(2000, 1125)
const ORDER: Array[StringName] = [&"aparycja", &"budowa", &"koncentracja", &"wiara"]
const CONTOUR := Color(0.90, 0.72, 0.40)
const VEIN := Color(1.0, 0.85, 0.52)
const SPARK_COUNT := 34
## Projektowe ustawienie (bool) włączające domyślnie ograniczenie błysków.
const REDUCE_SETTING := "echoes/ui/ogranicz_blyski"

static var _layout_cache: Dictionary = {}
static var _reduce_override: int = -1

var progression: CharacterProgression = null
var ability: StringName = &"aparycja"

var _nodes: Dictionary = {}  # perk_id → PerkNode
var _stage: Control = null
var _background: Control = null
var _contour: Control = null
var _bolts: Control = null
var _node_layer: Control = null
var _spark_layer: Control = null
var _sparks: Array[Dictionary] = []
var _spark_anchors: PackedVector2Array = PackedVector2Array()
var _title: Label = null
var _subtitle: Label = null
var _back: Button = null
var _prev: Button = null
var _next: Button = null
var _flash_button: Button = null
var _tip: PanelContainer = null
var _tip_labels: Dictionary = {}
var _tip_id: StringName = &""
var _time: float = 0.0
var _quiet_focus: bool = false


class PerkNode extends Button:
	var perk_id: StringName = &""
	var radius: float = 54.0
	var state: int = 0
	var icon_tex: Texture2D = null
	var halo: Control = null

	func _init() -> void:
		flat = true
		focus_mode = Control.FOCUS_ALL
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		for s: String in ["normal", "hover", "pressed", "disabled", "focus", "hover_pressed"]:
			add_theme_stylebox_override(s, StyleBoxEmpty.new())
		mouse_entered.connect(queue_redraw)
		mouse_exited.connect(queue_redraw)
		focus_entered.connect(queue_redraw)
		focus_exited.connect(queue_redraw)

	func _has_point(point: Vector2) -> bool:
		return point.distance_to(size * 0.5) <= radius

	func _draw() -> void:
		var c := size * 0.5
		Ornament.draw_medallion(self, c, radius, icon_tex, state)
		if has_focus() or is_hovered():
			for i in 4:
				draw_arc(c, radius + 9.0, TAU * i / 4.0 + 0.25, TAU * (i + 1) / 4.0 - 0.25, 24, Ornament.GOLD_LIGHT, 3.0, true)


static func layout() -> Dictionary:
	if _layout_cache.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(LAYOUT_PATH))
		_layout_cache = parsed if parsed is Dictionary else {}
	return _layout_cache


static func reduce_flashing() -> bool:
	if _reduce_override >= 0:
		return _reduce_override == 1
	return bool(ProjectSettings.get_setting(REDUCE_SETTING, false))


static func set_reduce_flashing(on: bool) -> void:
	_reduce_override = 1 if on else 0


func _ready() -> void:
	_ensure_built()
	_fit()
	_on_visibility()


func setup(new_ability: StringName, new_progression: CharacterProgression) -> void:
	_ensure_built()
	if progression != null and progression != new_progression and progression.changed.is_connected(refresh):
		progression.changed.disconnect(refresh)
	progression = new_progression
	if progression != null and not progression.changed.is_connected(refresh):
		progression.changed.connect(refresh)
	_show_tree(new_ability if ORDER.has(new_ability) else ORDER[0])


## Odświeża stany węzłów, błyskawice i nagłówek na podstawie progresji.
func refresh() -> void:
	# ukryty widok nic nie przerysowuje; po pokazaniu odświeża się sam
	if _stage == null or (is_inside_tree() and not is_visible_in_tree()):
		return
	for pid: StringName in _nodes:
		var node: PerkNode = _nodes[pid]
		node.state = state_of(pid)
		node.halo.visible = node.state == Ornament.AVAILABLE
		node.queue_redraw()
	_bolts.queue_redraw()
	_title.text = CharacterProgression.ability_name(ability)
	if progression != null:
		_subtitle.text = "Poziom zdolności %d    Punkty perków: %d" % [progression.get_attribute(ability), progression.perk_points]
	else:
		_subtitle.text = ""
	if _tip.visible:
		_fill_tip(_tip_id)


## 0 = zablokowany, 1 = dostępny do wykupienia, 2 = wykupiony.
func state_of(perk_id: StringName) -> int:
	if progression == null:
		return Ornament.LOCKED
	if progression.is_perk_unlocked(perk_id):
		return Ornament.OWNED
	return Ornament.AVAILABLE if progression.can_unlock_perk(perk_id) else Ornament.LOCKED


func node_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for pid: StringName in _nodes:
		out.append(pid)
	return out


func node_button(perk_id: StringName) -> Button:
	return _nodes.get(perk_id) as Button


## Przełącza na sąsiednie drzewo (-1 / +1, z zawijaniem).
func step_tree(direction: int) -> void:
	_show_tree(ORDER[posmod(ORDER.find(ability) + direction, ORDER.size())])


## Treść dymka perka (nazwa, opis, wymaganie, koszt, status).
func tip_data(perk_id: StringName) -> Dictionary:
	var info := CharacterProgression.perk_info(perk_id)
	if info.is_empty():
		return {}
	var def: Dictionary = info["def"]
	var branch: Dictionary = CharacterProgression.perk_branches(info["ability"]).get(String(info["branch"]), {})
	var have := progression.get_attribute(info["ability"]) if progression != null else 0
	var points := progression.perk_points if progression != null else 0
	var status := "Wykupiony"
	var state := state_of(perk_id)
	if state == Ornament.AVAILABLE:
		status = "Kliknij lub zatwierdź, aby wykupić"
	elif state == Ornament.LOCKED:
		var reason := progression.perk_block_reason(perk_id) if progression != null else "brak danych postaci"
		status = "Zablokowany — " + reason
	return {
		"name": String(def.get("name", "")),
		"branch": String(branch.get("name", "")),
		"text": String(def.get("text", "")),
		"level": "Wymagany poziom: %s %d (masz %d)" % [CharacterProgression.ability_name(info["ability"]), int(def.get("level", 0)), have],
		"cost": "Koszt: %d pkt perka (masz %d)" % [CharacterProgression.perk_cost(), points],
		"status": status,
		"state": state,
	}


# --- budowa ---------------------------------------------------------------------------------------

func _ensure_built() -> void:
	if _stage != null:
		return
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	_background = _layer(self, _draw_background)
	_background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stage = Control.new()
	_stage.name = "Stage"
	_stage.size = DESIGN
	_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_stage)
	_contour = _layer(_stage, _draw_contour)
	var mat := ShaderMaterial.new()
	mat.shader = GlowShader
	_contour.material = mat
	_bolts = _layer(_stage, _draw_bolts)
	_bolts.material = Ornament.additive_material()
	_node_layer = _layer(_stage, Callable())
	_node_layer.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_spark_layer = _layer(_stage, _draw_sparks)
	_spark_layer.material = Ornament.additive_material()

	_title = Hud.style_label(Label.new(), 40, Hud.GOLD)
	_title.position = Vector2(84, 52)
	_stage.add_child(_title)
	_subtitle = Hud.style_label(Label.new(), 21, Hud.BONE)
	_subtitle.position = Vector2(86, 100)
	_stage.add_child(_subtitle)
	_back = _button("Powrót  (Esc)", Rect2(1716, 68, 210, 56))
	_back.pressed.connect(func() -> void: closed.emit())
	_prev = _button("‹", Rect2(72, 520, 64, 86))
	_prev.pressed.connect(step_tree.bind(-1))
	_next = _button("›", Rect2(1864, 520, 64, 86))
	_next.pressed.connect(step_tree.bind(1))
	_flash_button = _button("", Rect2(72, 1018, 230, 48))
	_flash_button.pressed.connect(_toggle_flashing)
	var hint := Hud.style_label(Label.new(), 22, Hud.MUTED)
	hint.text = "Q / E  ← →  drzewo\nWSAD / Tab  węzeł    Enter  wykup"
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hint.position = Vector2(1526, 1000)
	hint.size = Vector2(400, 66)
	_stage.add_child(hint)
	_build_tip()
	_apply_flashing()
	visibility_changed.connect(_on_visibility)


func _layer(parent: Control, painter: Callable) -> Control:
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.size = DESIGN
	if painter.is_valid():
		c.draw.connect(painter.bind(c))
	parent.add_child(c)
	return c


func _button(text: String, rect: Rect2) -> Button:
	var b := Button.new()
	b.text = text
	b.position = rect.position
	b.size = rect.size
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", Hud.font())
	b.add_theme_font_size_override("font_size", 56 if text.length() == 1 else 24)
	b.add_theme_color_override("font_color", Hud.GOLD)
	b.add_theme_color_override("font_hover_color", Ornament.GOLD_LIGHT)
	var normal := _box(Color(Ornament.BG_PANEL, 0.85), Color(Ornament.FRAME, 0.55))
	var hover := _box(Ornament.BG_PANEL, Hud.GOLD)
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	_stage.add_child(b)
	return b


static func _box(bg: Color, border: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(4)
	return sb


func _build_tip() -> void:
	_tip = PanelContainer.new()
	_tip.name = "Tip"
	var sb := _box(Color(0.075, 0.087, 0.110, 0.97), Hud.GOLD)
	sb.set_content_margin_all(18)
	_tip.add_theme_stylebox_override("panel", sb)
	_tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 6)
	_tip.add_child(box)
	for spec: Array in [["name", 34, Hud.GOLD], ["branch", 22, Hud.MUTED], ["text", 25, Hud.BONE],
			["level", 23, Hud.MUTED], ["cost", 23, Hud.MUTED], ["status", 24, Hud.BONE]]:
		var l := Hud.style_label(Label.new(), spec[1], spec[2])
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size = Vector2(480, 0)
		box.add_child(l)
		_tip_labels[spec[0]] = l
	_tip.visible = false
	_stage.add_child(_tip)


func _show_tree(new_ability: StringName) -> void:
	var changed := new_ability != ability
	var focus_owner := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	var had_focus := focus_owner is PerkNode
	ability = new_ability
	_hide_tip()
	for pid: StringName in _nodes:
		var old: PerkNode = _nodes[pid]
		_node_layer.remove_child(old)
		old.queue_free()
	_nodes.clear()
	var tree := _tree()
	var radius := float(tree.get("radius", 54))
	var places: Dictionary = tree.get("nodes", {})
	var branches := CharacterProgression.perk_branches(ability)
	var keys := branches.keys()
	keys.sort()
	for key: Variant in keys:
		for def: Dictionary in (branches[key] as Dictionary).get("perks", []):
			var pid := StringName(String(def.get("id", "")))
			if not places.has(String(pid)):
				push_error("Brak węzła w układzie drzewa: %s" % pid)
				continue
			_add_node(pid, _vec(places[String(pid)]), radius)
	_spark_anchors = PackedVector2Array()
	for path: Array in (tree.get("bolts", {}) as Dictionary).values():
		for p: Array in path:
			_spark_anchors.append(_vec(p))
	_sparks.clear()
	for i in SPARK_COUNT:
		_sparks.append(_new_spark(randf()))
	_contour.queue_redraw()
	_spark_layer.queue_redraw()
	refresh()
	if had_focus or (is_inside_tree() and is_visible_in_tree()):
		_focus_default.call_deferred()
	if changed:
		ability_changed.emit(ability)


func _add_node(pid: StringName, at: Vector2, radius: float) -> void:
	var node := PerkNode.new()
	node.name = String(pid)
	node.perk_id = pid
	node.radius = radius
	node.size = Vector2(radius, radius) * 2.0
	node.position = at - node.size * 0.5
	var path := ICON_PATH % pid
	if ResourceLoader.exists(path):
		node.icon_tex = load(path)
	var halo := Control.new()
	halo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	halo.material = Ornament.additive_material()
	halo.size = node.size
	halo.draw.connect(func() -> void: Ornament.draw_halo(halo, halo.size * 0.5, radius, 1.0))
	node.halo = halo
	node.add_child(halo)
	node.pressed.connect(buy.bind(pid))
	node.mouse_entered.connect(_show_tip.bind(pid))
	node.mouse_exited.connect(_hide_tip)
	node.focus_entered.connect(_on_node_focus.bind(pid))
	node.focus_exited.connect(_hide_tip)
	_node_layer.add_child(node)
	_nodes[pid] = node


## Wykupuje perk przez CharacterProgression; false, gdy zablokowany.
func buy(perk_id: StringName) -> bool:
	if progression == null:
		return false
	return progression.unlock_perk(perk_id)


func _tree() -> Dictionary:
	return (layout().get("trees", {}) as Dictionary).get(String(ability), {})


static func _vec(a: Array) -> Vector2:
	return Vector2(float(a[0]), float(a[1]))


# --- rysowanie ------------------------------------------------------------------------------------

func _draw_background(c: Control) -> void:
	Ornament.draw_background(c, c.size)
	var px := _stage.scale.x if _stage != null else 1.0
	Ornament.draw_frame(c, Rect2(Vector2.ZERO, c.size).grow_individual(-38.0 * px, -35.0 * px, -38.0 * px, -35.0 * px), px)


## Gładka krzywa (Catmull-Rom) przez punkty jednego odcinka konturu.
static func _smooth(raw: Array) -> PackedVector2Array:
	var p := _points(raw)
	var n := p.size()
	if n < 2:
		return p
	var out := PackedVector2Array()
	for i in n - 1:
		var p0 := p[maxi(i - 1, 0)]
		var p3 := p[mini(i + 2, n - 1)]
		var steps := clampi(int(p[i].distance_to(p[i + 1]) / 9.0), 1, 16)
		for s in steps:
			out.append(p[i].cubic_interpolate(p[i + 1], p0, p3, float(s) / steps))
	out.append(p[n - 1])
	return out


func _draw_contour(c: Control) -> void:
	var tree := _tree()
	for s: Dictionary in tree.get("strokes", []):
		var w := float(s["w"])
		var taper := float(s["taper"])
		for seg: Array in s["seg"]:
			var line := _smooth(seg)
			Ornament.draw_glow_line(c, line, w, CONTOUR, 1.0, taper, Ornament.GLOW, 4.2, 0.18)
			# zaokrąglone końce, żeby narożniki łączonych odcinków nie miały szczerb
			c.draw_circle(line[0], w * 0.5, CONTOUR, true, -1.0, true)
			if taper >= 1.0:
				c.draw_circle(line[line.size() - 1], w * 0.5, CONTOUR, true, -1.0, true)
	for a: Dictionary in tree.get("arcs", []):
		var from := deg_to_rad(float(a["from"]))
		var to := deg_to_rad(float(a["to"]))
		var center := _vec(a["c"])
		var r := float(a["r"])
		var w := float(a["w"])
		if float(a["taper"]) >= 1.0:
			Ornament.draw_glow_line(c, _arc(center, r, from, to), w, CONTOUR)
		else:
			# dwie połówki od góry, każda zwęża się ku przerwie na dole
			var mid := (from + to) * 0.5
			Ornament.draw_glow_line(c, _arc(center, r, mid, from), w, Ornament.GOLD_LIGHT, 1.2, float(a["taper"]))
			Ornament.draw_glow_line(c, _arc(center, r, mid, to), w, Ornament.GOLD_LIGHT, 1.2, float(a["taper"]))
	var n := 0
	for v: Dictionary in tree.get("veins", []):
		n += 1
		Ornament.draw_lightning(c, _points(v["pts"]), 1.0, 0.85, 100 + n, true, float(v["w"]), VEIN, 0.55)
	for k: Dictionary in tree.get("cracks", []):
		n += 1
		var line := Ornament.jagged(_points(k["pts"]), 300 + n, 4.0, 16.0)
		Ornament.draw_glow_line(c, line, float(k["w"]) * 0.75, Color(VEIN, 0.9), 0.7, 0.15)
	if tree.has("orb"):
		var orb: Array = tree["orb"]
		var at := Vector2(orb[0], orb[1])
		Ornament.draw_halo(c, at, float(orb[2]), 1.6)
		Ornament.draw_radial(c, at, float(orb[2]), Color(Ornament.GLOW, 0.28))


static func _arc(center: Vector2, r: float, from: float, to: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in 65:
		out.append(center + Vector2.from_angle(lerpf(from, to, i / 64.0)) * r)
	return out


static func _points(raw: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for a: Array in raw:
		out.append(_vec(a))
	return out


func _draw_bolts(c: Control) -> void:
	var bolts: Dictionary = _tree().get("bolts", {})
	var widths: Dictionary = _tree().get("bolt_width", {})
	var n := 0
	for key: String in bolts:
		n += 1
		var state := state_of(StringName(key))
		var intensity := 1.0 if state == Ornament.OWNED else (0.5 if state == Ornament.AVAILABLE else 0.16)
		Ornament.draw_lightning(c, _points(bolts[key]), 1.0, intensity, n * 17, true, float(widths.get(key, 8.0)))


func _new_spark(age: float) -> Dictionary:
	var base := Vector2(1000, 562)
	if not _spark_anchors.is_empty():
		base = _spark_anchors[randi() % _spark_anchors.size()]
	return {
		"pos": base + Vector2(randf_range(-70, 70), randf_range(-60, 60)),
		"vel": Vector2(randf_range(-12, 12), randf_range(-34, -8)),
		"age": age, "life": randf_range(1.6, 3.6), "size": randf_range(2.0, 4.0),
	}


func _draw_sparks(c: Control) -> void:
	for s: Dictionary in _sparks:
		var t: float = s["age"]
		var alpha := sin(clampf(t, 0.0, 1.0) * PI)
		var p: Vector2 = s["pos"]
		var dir: Vector2 = (s["vel"] as Vector2).normalized()
		c.draw_line(p, p - dir * float(s["size"]) * 3.0, Color(1.0, 0.68, 0.22, alpha * 0.85), float(s["size"]), true)


func _process(delta: float) -> void:
	_time += delta
	var calm := reduce_flashing()
	var pulse := 0.6 if calm else 0.55 + 0.35 * sin(_time * 2.6)
	for pid: StringName in _nodes:
		var node: PerkNode = _nodes[pid]
		if node.halo.visible:
			node.halo.modulate.a = pulse
	for i in _sparks.size():
		var s: Dictionary = _sparks[i]
		s["age"] = float(s["age"]) + delta / float(s["life"])
		s["pos"] = (s["pos"] as Vector2) + (s["vel"] as Vector2) * delta
		if float(s["age"]) >= 1.0:
			_sparks[i] = _new_spark(0.0)
	_spark_layer.queue_redraw()
	if _tip.visible:
		_place_tip()


# --- układ, dymek, wejście ------------------------------------------------------------------------

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_fit()


func _fit() -> void:
	if _stage == null or size.x <= 0.0 or size.y <= 0.0:
		return
	var s := minf(size.x / DESIGN.x, size.y / DESIGN.y)
	_stage.scale = Vector2(s, s)
	_stage.position = (size - DESIGN * s) * 0.5
	_background.queue_redraw()


func _on_visibility() -> void:
	var on := is_visible_in_tree()
	set_process(on)
	set_process_input(on)
	if on and _stage != null:
		refresh()
		_focus_default.call_deferred()


func _focus_default() -> void:
	if not is_inside_tree() or not is_visible_in_tree() or _nodes.is_empty():
		return
	var pick: PerkNode = null
	for pid: StringName in _nodes:
		var node: PerkNode = _nodes[pid]
		if pick == null or (node.state == Ornament.AVAILABLE and pick.state != Ornament.AVAILABLE):
			pick = node
	_quiet_focus = true
	pick.grab_focus()
	_quiet_focus = false


func _on_node_focus(pid: StringName) -> void:
	if not _quiet_focus:
		_show_tip(pid)


func _show_tip(pid: StringName) -> void:
	_tip_id = pid
	_fill_tip(pid)
	_tip.visible = true
	_place_tip()


func _hide_tip() -> void:
	if _tip != null:
		_tip.visible = false


func _fill_tip(pid: StringName) -> void:
	var data := tip_data(pid)
	if data.is_empty():
		_hide_tip()
		return
	for key: String in _tip_labels:
		(_tip_labels[key] as Label).text = String(data[key])
	var colors: Array = [Hud.DANGER, Hud.GOLD, Color(0.62, 0.84, 0.52)]
	(_tip_labels["status"] as Label).add_theme_color_override("font_color", colors[int(data["state"])])


func _place_tip() -> void:
	var node := _nodes.get(_tip_id) as PerkNode
	if node == null:
		return
	_tip.reset_size()
	var c := node.position + node.size * 0.5
	var x := c.x + node.radius + 24.0
	if x + _tip.size.x > DESIGN.x - 60.0:
		x = c.x - node.radius - 24.0 - _tip.size.x
	var y := clampf(c.y - _tip.size.y * 0.5, 40.0, maxf(40.0, DESIGN.y - 40.0 - _tip.size.y))
	_tip.position = Vector2(x, y)


func _toggle_flashing() -> void:
	set_reduce_flashing(not reduce_flashing())
	_apply_flashing()


func _apply_flashing() -> void:
	var calm := reduce_flashing()
	_flash_button.text = "Błyski: ograniczone" if calm else "Błyski: pełne"
	(_contour.material as ShaderMaterial).set_shader_parameter("strength", 0.0 if calm else 1.0)


## Przenosi fokus na najbliższy węzeł w kierunku `dir`.
func move_focus(dir: Vector2) -> void:
	var current := get_viewport().gui_get_focus_owner() as PerkNode
	if current == null or not _nodes.has(current.perk_id):
		_focus_default()
		return
	var from := current.position + current.size * 0.5
	var best: PerkNode = null
	var best_score := INF
	for pid: StringName in _nodes:
		var node: PerkNode = _nodes[pid]
		var d := node.position + node.size * 0.5 - from
		if node == current or d.normalized().dot(dir) < 0.35:
			continue
		var score := d.length() * (2.0 - d.normalized().dot(dir))
		if score < best_score:
			best_score = score
			best = node
	if best != null:
		best.grab_focus()


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	var handled := true
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed:
			return
		var code := key.physical_keycode if key.physical_keycode != 0 else key.keycode
		match code:
			KEY_ESCAPE:
				if not key.echo:
					closed.emit()
			KEY_Q, KEY_LEFT:
				if not key.echo:
					step_tree(-1)
			KEY_E, KEY_RIGHT:
				if not key.echo:
					step_tree(1)
			KEY_W, KEY_UP:
				move_focus(Vector2.UP)
			KEY_S, KEY_DOWN:
				move_focus(Vector2.DOWN)
			KEY_A:
				move_focus(Vector2.LEFT)
			KEY_D:
				move_focus(Vector2.RIGHT)
			_:
				handled = false
	elif event is InputEventJoypadButton:
		var button := event as InputEventJoypadButton
		if not button.pressed:
			return
		match button.button_index:
			JOY_BUTTON_B:
				closed.emit()
			JOY_BUTTON_LEFT_SHOULDER:
				step_tree(-1)
			JOY_BUTTON_RIGHT_SHOULDER:
				step_tree(1)
			JOY_BUTTON_A:
				var node := get_viewport().gui_get_focus_owner() as PerkNode
				if node != null:
					_show_tip(node.perk_id)
					buy(node.perk_id)
			JOY_BUTTON_DPAD_UP:
				move_focus(Vector2.UP)
			JOY_BUTTON_DPAD_DOWN:
				move_focus(Vector2.DOWN)
			JOY_BUTTON_DPAD_LEFT:
				move_focus(Vector2.LEFT)
			JOY_BUTTON_DPAD_RIGHT:
				move_focus(Vector2.RIGHT)
			_:
				handled = false
	elif event is InputEventJoypadMotion:
		handled = false
		for pair: Array in [["ui_left", Vector2.LEFT], ["ui_right", Vector2.RIGHT], ["ui_up", Vector2.UP], ["ui_down", Vector2.DOWN]]:
			if event.is_action_pressed(pair[0]):
				move_focus(pair[1])
				handled = true
	elif event.is_action_pressed("ui_cancel"):
		closed.emit()
	else:
		handled = false
	if handled and is_inside_tree():
		get_viewport().set_input_as_handled()
