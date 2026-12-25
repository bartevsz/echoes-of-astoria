extends ProgressBar

## Pasek „kuty i zużyty”: żelazna rama z nitami, przygaszone wypełnienie, rysy, przedziałki i ślad świeżej straty.
## Zwykły ProgressBar (value / max_value), cały wygląd rysowany w _draw(); wartości niczego nie liczą.

## Liczba równych segmentów (przedziałek jest o jedną mniej).
var segments: int = 10
var fill_color: Color = Color(0.5, 0.09, 0.07)
## Poniżej tego ułamka pasek żarzy się ostrzegawczo (0 = nigdy).
var warn_ratio: float = 0.25
var rivets: bool = true

var _ghost: float = 1.0
var _ghost_wait: float = 0.0
var _last_ratio: float = 1.0
var _pulse: float = 0.0


func _init() -> void:
	show_percentage = false
	step = 0.1
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_stylebox_override("background", StyleBoxEmpty.new())
	add_theme_stylebox_override("fill", StyleBoxEmpty.new())
	value_changed.connect(func(_v: float) -> void: queue_redraw())
	changed.connect(queue_redraw)


func ratio_now() -> float:
	return clampf((value - min_value) / maxf(max_value - min_value, 0.001), 0.0, 1.0)


## Ułamki szerokości, w których stoją przedziałki.
func tick_fractions() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for i in range(1, maxi(segments, 1)):
		out.append(float(i) / float(segments))
	return out


func _process(delta: float) -> void:
	var r := ratio_now()
	var redraw := false
	if r < _last_ratio - 0.0001:
		_ghost_wait = 0.35
	_last_ratio = r
	if _ghost > r:
		_ghost_wait -= delta
		if _ghost_wait <= 0.0:
			_ghost = maxf(r, _ghost - delta * 0.6)
		redraw = true
	elif _ghost < r:
		_ghost = r
		redraw = true
	if warn_ratio > 0.0 and r <= warn_ratio:
		_pulse += delta * 5.0
		redraw = true
	if redraw:
		queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := size.y
	if w < 8.0 or h < 4.0:
		return
	var r := ratio_now()
	# Rama: czarna obwódka, żelazo, jasna krawędź od góry.
	draw_rect(Rect2(-3.0, -3.0, w + 6.0, h + 6.0), Color(0.03, 0.025, 0.02, 0.9))
	draw_rect(Rect2(-2.0, -2.0, w + 4.0, h + 4.0), Color(0.24, 0.21, 0.18))
	draw_line(Vector2(-2.0, -1.5), Vector2(w + 2.0, -1.5), Color(0.46, 0.41, 0.33, 0.8), 1.0)
	draw_line(Vector2(-2.0, h + 1.5), Vector2(w + 2.0, h + 1.5), Color(0.08, 0.06, 0.05), 1.0)
	draw_rect(Rect2(0.0, 0.0, w, h), Color(0.085, 0.065, 0.055, 0.94))
	if _ghost > r:
		draw_rect(Rect2(w * r, 0.0, w * (_ghost - r), h), Color(0.72, 0.6, 0.42, 0.5))
	var col := fill_color
	if warn_ratio > 0.0 and r <= warn_ratio:
		col = col.lerp(Color(0.95, 0.38, 0.1), 0.25 + 0.25 * sin(_pulse))
	var fw := w * r
	if fw > 0.0:
		draw_rect(Rect2(0.0, 0.0, fw, h), col.darkened(0.22))
		draw_rect(Rect2(0.0, h * 0.1, fw, h * 0.5), col)
		draw_rect(Rect2(0.0, h * 0.14, fw, maxf(1.0, h * 0.14)), col.lightened(0.18))
		draw_line(Vector2(fw, 0.0), Vector2(fw, h), col.lightened(0.35), 1.0)
	# Zużycie: stałe (z ziarna) plamy i rysy.
	var rng := RandomNumberGenerator.new()
	rng.seed = 4177 + segments
	for i in int(w / 9.0):
		var p := Vector2(rng.randf() * w, rng.randf() * h)
		draw_rect(Rect2(p, Vector2(rng.randf_range(1.0, 3.5), 1.0)), Color(0.0, 0.0, 0.0, rng.randf_range(0.12, 0.38)))
	for i in int(w / 90.0):
		var a := Vector2(rng.randf() * (w - 14.0), rng.randf() * h * 0.5)
		draw_line(a, a + Vector2(rng.randf_range(5.0, 12.0), rng.randf_range(1.0, h * 0.45)), Color(0.9, 0.82, 0.68, 0.13), 1.0)
	# Przedziałki; ćwiartki wyraźniejsze i wystające poza ramę.
	for f in tick_fractions():
		var x := roundf(w * f)
		var quarter := absf(f * 4.0 - roundf(f * 4.0)) < 0.001 or absf(f - warn_ratio) < 0.001
		var over := 2.0 if quarter else 0.0
		draw_line(Vector2(x, -over), Vector2(x, h + over), Color(0.02, 0.015, 0.01, 0.95), 2.0 if quarter else 1.0)
		draw_line(Vector2(x + 1.5, 0.0), Vector2(x + 1.5, h), Color(0.75, 0.66, 0.5, 0.22), 1.0)
	if rivets:
		for x: float in [-6.0, w + 6.0]:
			var c := Vector2(x, h * 0.5)
			draw_circle(c, h * 0.34 + 1.5, Color(0.03, 0.025, 0.02, 0.9))
			draw_circle(c, h * 0.34, Color(0.27, 0.23, 0.19))
			draw_circle(c - Vector2(1.0, 1.0), h * 0.12, Color(0.56, 0.49, 0.38))
