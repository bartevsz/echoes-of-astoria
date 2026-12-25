extends RefCounted

## Wspólne ozdoby interfejsu (drzewa perków i okno postaci): tło z okręgami, ramka z wciętymi
## rogami, świecące linie, błyskawice, medaliony. Użycie bez class_name:
##   const Ornament := preload("res://scripts/ui/ui_ornament.gd")
## Metody statyczne rysują na podanym CanvasItem, więc wołaj je z jego _draw().
## Parametr `px` = liczba pikseli ekranu na jednostkę wzorca 2000×1125 (skala grubości kresek).
## Poświaty wyglądają najlepiej na osobnym CanvasItem z materiałem additive_material().

const BG := Color(0.066, 0.080, 0.100)
const BG_PANEL := Color(0.120, 0.140, 0.170)
const GUIDE := Color(0.60, 0.60, 0.58, 0.16)
const FRAME := Color(0.60, 0.52, 0.35, 0.55)
const GOLD := Color(0.83, 0.68, 0.38)
const GOLD_LIGHT := Color(1.0, 0.88, 0.57)
const GLOW := Color(0.93, 0.58, 0.16)

## Stany medalionu.
const LOCKED := 0
const AVAILABLE := 1
const OWNED := 2


static func additive_material() -> CanvasItemMaterial:
	var m := CanvasItemMaterial.new()
	m.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	return m


# --- tło i ramka ---------------------------------------------------------------------------------

## Granatowe tło z okręgami, przekątnymi i kółkami węzłowymi wokół środka obszaru `size`.
static func draw_background(ci: CanvasItem, size: Vector2) -> void:
	ci.draw_rect(Rect2(Vector2.ZERO, size), BG)
	var px := minf(size.x / 2000.0, size.y / 1125.0)
	var c := size * 0.5
	# Delikatne rozjaśnienie środka.
	_radial(ci, c, 620.0 * px, Color(0.30, 0.36, 0.45, 0.10))
	var w := maxf(1.0, 2.0 * px)
	for r: float in [132.0, 158.0, 270.0, 392.0, 420.0, 602.0, 790.0]:
		ci.draw_arc(c, r * px, 0.0, TAU, 160, GUIDE, w, true)
	var far := size.length()
	for i in 8:
		var d := Vector2.from_angle(TAU * i / 8.0)
		ci.draw_line(c + d * 132.0 * px, c + d * far, GUIDE, w, true)
	# Łagodne łuki zbiegające się przy poziomej osi.
	for sx: float in [-1.0, 1.0]:
		for sy: float in [-1.0, 1.0]:
			var p := PackedVector2Array()
			for i in 17:
				var t := i / 16.0
				var x := lerpf(795.0, 690.0, t * t)
				var y := lerpf(0.0, 150.0, t)
				p.append(c + Vector2(x * sx, y * sy) * px)
			ci.draw_polyline(p, GUIDE, w, true)
	for n: Vector2 in [Vector2(0, -250), Vector2(0, 248), Vector2(-250, 6), Vector2(250, 6)]:
		ci.draw_circle(c + n * px, 22.0 * px, BG)
		ci.draw_arc(c + n * px, 22.0 * px, 0.0, TAU, 48, GUIDE, w, true)
	for n: Vector2 in [Vector2(436, -414), Vector2(-437, 414)]:
		ci.draw_circle(c + n * px, 17.0 * px, BG)
		ci.draw_arc(c + n * px, 17.0 * px, 0.0, TAU, 48, GUIDE, w, true)


static func _notched(r: Rect2, n: float) -> Array[PackedVector2Array]:
	# Cztery ćwierćokręgi wklęsłe w rogach (lewy górny, prawy górny, prawy dolny, lewy dolny).
	var out: Array[PackedVector2Array] = []
	var corners := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
	var starts := [PI * 0.5, PI, PI * 1.5, TAU]
	for k in 4:
		var a := PackedVector2Array()
		for i in 13:
			a.append((corners[k] as Vector2) + Vector2.from_angle(float(starts[k]) - PI * 0.5 * i / 12.0) * n)
		out.append(a)
	return out


## Podwójna ramka z wciętymi rogami. `fade_middle` wygasza środek górnej i dolnej krawędzi.
static func draw_frame(ci: CanvasItem, rect: Rect2, px: float = 1.0, color: Color = FRAME, fade_middle: bool = true) -> void:
	var w := maxf(1.0, 2.2 * px)
	for k in 2:
		var inset := 12.0 * px * k
		var r := rect.grow(-inset)
		var n := (30.0 - 6.0 * k) * px
		var col := Color(color, color.a * (1.0 if k == 0 else 0.7))
		var c := _notched(r, n)
		for arc in c:
			ci.draw_polyline(arc, col, w, true)
		# boki
		ci.draw_line(c[0][0], c[3][c[3].size() - 1], col, w, true)
		ci.draw_line(c[1][c[1].size() - 1], c[2][0], col, w, true)
		# góra i dół
		for e: Array in [[c[0][c[0].size() - 1], c[1][0]], [c[3][0], c[2][c[2].size() - 1]]]:
			var a: Vector2 = e[0]
			var b: Vector2 = e[1]
			if not fade_middle:
				ci.draw_line(a, b, col, w, true)
				continue
			var clear := Color(col, 0.0)
			ci.draw_polyline_colors(PackedVector2Array([a, a.lerp(b, 0.2), a.lerp(b, 0.34)]), PackedColorArray([col, col, clear]), w, true)
			ci.draw_polyline_colors(PackedVector2Array([b, b.lerp(a, 0.2), b.lerp(a, 0.34)]), PackedColorArray([col, col, clear]), w, true)


# --- świecące linie ------------------------------------------------------------------------------

## Linia z miękką poświatą. `width` = szerokość rdzenia w pikselach; `glow` = siła poświaty (0..1);
## `taper` = zwężenie na końcu (1.0 = pełna szerokość na końcu, 0.0 = ostrze).
static func draw_glow_line(ci: CanvasItem, points: PackedVector2Array, width: float, color: Color = GOLD_LIGHT,
		glow: float = 1.0, taper: float = 1.0, glow_color: Color = GLOW, spread: float = 4.2, heat: float = 0.3) -> void:
	var src := PackedVector2Array()
	for p in points:
		if src.is_empty() or src[src.size() - 1].distance_squared_to(p) > 0.04:
			src.append(p)
	var n := src.size()
	if n < 2:
		return
	var lengths := PackedFloat32Array([0.0])
	for i in range(1, n):
		lengths.append(lengths[i - 1] + src[i].distance_to(src[i - 1]))
	var total := maxf(lengths[n - 1], 0.001)
	const ROWS := 7
	var verts := PackedVector2Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	for i in n:
		var d0 := (src[i] - src[i - 1]).normalized() if i > 0 else (src[1] - src[0]).normalized()
		var d1 := (src[i + 1] - src[i]).normalized() if i < n - 1 else d0
		var n0 := d0.orthogonal()
		var m := n0 + d1.orthogonal()
		m = m.normalized() if m.length_squared() > 0.0001 else n0
		var miter := 1.0 / maxf(m.dot(n0), 0.6)
		var k := lerpf(1.0, taper, lengths[i] / total)
		var half := width * 0.5 * k
		var far := half * spread + 1.0
		var offs := [-far, -(half * 2.0 + 0.8), -(half + 0.7), 0.0, half + 0.7, half * 2.0 + 0.8, far]
		var cs := [Color(glow_color, 0.0), Color(glow_color, 0.20 * glow), Color(color, color.a * 0.92), Color(color.lerp(Color.WHITE, heat), color.a),
				Color(color, color.a * 0.92), Color(glow_color, 0.20 * glow), Color(glow_color, 0.0)]
		for r in ROWS:
			verts.append(src[i] + m * (float(offs[r]) * miter))
			cols.append(cs[r])
	for i in n - 1:
		for r in ROWS - 1:
			var a := i * ROWS + r
			idx.append_array(PackedInt32Array([a, a + ROWS, a + 1, a + 1, a + ROWS, a + ROWS + 1]))
	RenderingServer.canvas_item_add_triangle_array(ci.get_canvas_item(), idx, verts, cols)


## Poszarpana wersja łamanej (deterministyczna dla danego ziarna). `amp` = wychylenie, `step` = długość odcinka.
static func jagged(points: PackedVector2Array, seed_value: int, amp: float, step: float) -> PackedVector2Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var out := PackedVector2Array()
	if points.is_empty():
		return out
	out.append(points[0])
	for i in range(1, points.size()):
		var a := points[i - 1]
		var b := points[i]
		var parts := maxi(1, int(a.distance_to(b) / maxf(step, 1.0)))
		var nrm := (b - a).normalized().orthogonal()
		for j in range(1, parts):
			var t := (j + rng.randf_range(-0.25, 0.25)) / parts
			out.append(a.lerp(b, t) + nrm * rng.randf_range(-amp, amp))
		out.append(b)
	return out


## Błyskawica wzdłuż łamanej: poszarpany rdzeń i cienkie odgałęzienia. `intensity` 0..1.
static func draw_lightning(ci: CanvasItem, points: PackedVector2Array, px: float = 1.0, intensity: float = 1.0,
		seed_value: int = 1, branches: bool = true, width: float = 6.0,
		color: Color = GOLD_LIGHT, end_taper: float = 0.9) -> void:
	var main := jagged(points, seed_value, 7.0 * px, 28.0 * px)
	var col := Color(color, lerpf(0.25, 1.0, intensity))
	draw_glow_line(ci, main, width * px * lerpf(0.6, 1.0, intensity), col, intensity, end_taper)
	if not branches:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value * 7919 + 13
	var i := 2
	var side := 1.0
	while i < main.size() - 1:
		var dir := (main[i + 1] - main[i - 1]).normalized().rotated(side * rng.randf_range(0.5, 1.25))
		var a := main[i]
		var tip := a + dir * rng.randf_range(28.0, 85.0) * px
		var br := jagged(PackedVector2Array([a, a.lerp(tip, 0.55) + dir.orthogonal() * rng.randf_range(-12.0, 12.0) * px, tip]),
				rng.randi(), 5.0 * px, 13.0 * px)
		draw_glow_line(ci, br, 2.4 * px * lerpf(0.6, 1.0, intensity), Color(col, col.a * 0.85), intensity * 0.6, 0.1)
		side = -side
		i += rng.randi_range(2, 4)


# --- medaliony -----------------------------------------------------------------------------------

static func _radial(ci: CanvasItem, c: Vector2, radius: float, color: Color, inner: float = 0.0) -> void:
	_ring(ci, c, inner, inner + 0.01, radius, color)


## Pierścień z miękkimi brzegami: przezroczysty w r0, pełny w r1, przezroczysty w r2.
static func _ring(ci: CanvasItem, c: Vector2, r0: float, r1: float, r2: float, color: Color) -> void:
	const N := 48
	var verts := PackedVector2Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	var clear := Color(color, 0.0)
	for i in N:
		var d := Vector2.from_angle(TAU * i / N)
		verts.append_array(PackedVector2Array([c + d * r0, c + d * r1, c + d * r2]))
		cols.append_array(PackedColorArray([clear if r0 > 0.0 else color, color, clear]))
	for i in N:
		var a := i * 3
		var b := ((i + 1) % N) * 3
		for r in 2:
			idx.append_array(PackedInt32Array([a + r, b + r, a + r + 1, a + r + 1, b + r, b + r + 1]))
	RenderingServer.canvas_item_add_triangle_array(ci.get_canvas_item(), idx, verts, cols)


## Miękka poświata koła: pełna w środku, zanika do promienia radius.
static func draw_radial(ci: CanvasItem, c: Vector2, radius: float, color: Color) -> void:
	_radial(ci, c, radius, color)


## Miękka aureola wokół okręgu o promieniu `radius`.
static func draw_halo(ci: CanvasItem, c: Vector2, radius: float, strength: float = 1.0, color: Color = GLOW) -> void:
	_ring(ci, c, radius * 0.82, radius, radius * 1.55, Color(color, 0.30 * strength))


## Okrągły medalion: ciemne wnętrze, złota obręcz, ikona (tekstura) w środku. `state`: LOCKED/AVAILABLE/OWNED.
static func draw_medallion(ci: CanvasItem, c: Vector2, radius: float, icon: Texture2D, state: int = OWNED) -> void:
	var rim := GOLD.lerp(GOLD_LIGHT, 0.3)
	var tint := Color.WHITE
	if state == LOCKED:
		rim = Color(0.38, 0.34, 0.26)
		tint = Color(0.45, 0.43, 0.40)
	elif state == AVAILABLE:
		rim = GOLD.darkened(0.14)
		tint = Color(0.72, 0.69, 0.62)
	if state == OWNED:
		draw_halo(ci, c, radius, 1.0)
	ci.draw_circle(c, radius, Color(0.085, 0.092, 0.105), true, -1.0, true)
	_radial(ci, c, radius * 0.95, Color(GLOW, 0.16 if state == OWNED else 0.03))
	ci.draw_arc(c, radius - radius * 0.035, 0.0, TAU, 96, rim, maxf(1.0, radius * 0.085), true)
	ci.draw_arc(c, radius * 0.86, 0.0, TAU, 96, Color(rim, 0.22), maxf(1.0, radius * 0.02), true)
	if state == OWNED:
		ci.draw_arc(c, radius - radius * 0.05, 0.0, TAU, 96, Color(GOLD_LIGHT, 0.75), maxf(1.0, radius * 0.03), true)
	if icon != null:
		var s := radius * 1.36
		ci.draw_texture_rect(icon, Rect2(c - Vector2(s, s) * 0.5, Vector2(s, s)), false, tint)
