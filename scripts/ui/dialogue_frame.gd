extends Control

## Tło okna rozmowy rysowane w kodzie: granatowoczarna tafla, cienka brązowa ramka, w rogach i pośrodku górnej
## krawędzi drobny ornament z łuków i rombów. Bez świecenia i bez symboli.

const BACK := Color(0.035, 0.045, 0.07, 0.66)
const BRONZE := Color(0.52, 0.38, 0.2, 0.95)
const BRONZE_DIM := Color(0.52, 0.38, 0.2, 0.55)

## Skala ornamentu; 0 = z wysokości okna (pasek rozmowy). Wysokie panele (menu pauzy) ustawiają stałą.
var unit: float = 0.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var w := size.x
	var h := size.y
	var u := unit if unit > 0.0 else maxf(h / 150.0, 0.5)  # jednostka ornamentu
	draw_rect(Rect2(Vector2.ZERO, size), BACK)
	draw_rect(Rect2(Vector2.ZERO, size), BRONZE, false, 1.4 * u)
	draw_rect(Rect2(Vector2.ONE * 4.0 * u, size - Vector2.ONE * 8.0 * u), BRONZE_DIM, false, 0.8 * u)
	for corner: Array in [[Vector2(0, 0), Vector2(1, 1)], [Vector2(w, 0), Vector2(-1, 1)], [Vector2(0, h), Vector2(1, -1)], [Vector2(w, h), Vector2(-1, -1)]]:
		var at: Vector2 = corner[0]
		var d: Vector2 = corner[1]
		for curl: Array in [[Vector2(22, 9), Vector2(16, 16), Vector2(9, 22)], [Vector2(34, 7), Vector2(18, 10), Vector2(14, 14)], [Vector2(7, 34), Vector2(10, 18), Vector2(14, 14)]]:
			var p: Vector2 = at + (curl[0] as Vector2) * d * u
			var c: Vector2 = at + (curl[1] as Vector2) * d * u
			var q: Vector2 = at + (curl[2] as Vector2) * d * u
			var points := PackedVector2Array()
			for i in 9:
				var t := float(i) / 8.0
				points.append(p.lerp(c, t).lerp(c.lerp(q, t), t))
			draw_polyline(points, BRONZE, 1.2 * u, true)
		_diamond(at + Vector2(10.0, 10.0) * d * u, Vector2(3.2, 3.2) * u)
	var mid := Vector2(w * 0.5, 0.0)
	_diamond(mid + Vector2(0.0, 2.0 * u), Vector2(8.0, 5.0) * u)
	for s: float in [-1.0, 1.0]:
		draw_arc(mid + Vector2(s * 20.0 * u, -3.0 * u), 12.0 * u, PI * 0.2, PI * 0.8, 12, BRONZE, 1.2 * u, true)
		draw_line(mid + Vector2(s * 30.0 * u, 4.0 * u), mid + Vector2(s * 70.0 * u, 4.0 * u), BRONZE_DIM, 0.8 * u, true)
		_diamond(mid + Vector2(s * 34.0 * u, 2.0 * u), Vector2(2.6, 2.6) * u)


func _diamond(at: Vector2, half: Vector2) -> void:
	draw_colored_polygon(PackedVector2Array([at + Vector2(0, -half.y), at + Vector2(half.x, 0), at + Vector2(0, half.y), at + Vector2(-half.x, 0)]), BRONZE)
