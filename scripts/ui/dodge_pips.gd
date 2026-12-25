extends Control

## Znaczniki uników obok paska staminy (W1): pełny romb = dostępny unik, wypełniający się = odpoczynek.
## Przy komplecie przygaszone, żeby nie odciągały wzroku; próba uniku bez ładunku miga na czerwono. Tylko odczyt.

const Style := preload("res://scripts/ui/hud_style.gd")

const RADIUS := 7.0
const STEP := 18.0
const HEIGHT := 15.0
const DENY_SEC := 0.45
const FULL := Color(0.62, 0.7, 0.36)

var player: PlayerController = null
var charges: int = 0
var max_charges: int = 0
var recharge: float = 1.0
var deny_t: float = 0.0


func _init() -> void:
	name = "DodgePips"
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func deny() -> void:
	deny_t = DENY_SEC


func _process(delta: float) -> void:
	if player == null or not is_instance_valid(player):
		return
	var loco := player.locomotion
	var now := [loco.dodge_charges, LocomotionState.max_dodge_charges(), snappedf(loco.dodge_recharge_ratio(), 0.02)]
	var was_denied := deny_t > 0.0
	deny_t = maxf(0.0, deny_t - delta)
	modulate.a = move_toward(modulate.a, 0.5 if now[0] >= now[1] else 1.0, delta * 2.5)
	if now != [charges, max_charges, recharge] or was_denied:
		charges = now[0]
		max_charges = now[1]
		recharge = now[2]
		size = Vector2(RADIUS * 2.0 + STEP * (max_charges - 1), HEIGHT)
		queue_redraw()


func _draw() -> void:
	for i in max_charges:
		var c := Vector2(RADIUS + STEP * i, HEIGHT * 0.5)
		var rim := Color(0.46, 0.41, 0.33).lerp(Style.DANGER, deny_t / DENY_SEC)
		draw_colored_polygon(_diamond(c, RADIUS + 2.0), Color(0.03, 0.025, 0.02, 0.9))
		draw_colored_polygon(_diamond(c, RADIUS), rim)
		draw_colored_polygon(_diamond(c, RADIUS - 1.6), Color(0.085, 0.065, 0.055))
		var fill := 1.0 if i < charges else (recharge if i == charges else 0.0)
		if fill > 0.03:
			draw_colored_polygon(_filled_part(c, RADIUS - 1.6, fill), FULL if fill >= 1.0 else FULL.darkened(0.4))


static func _diamond(c: Vector2, r: float) -> PackedVector2Array:
	return PackedVector2Array([c + Vector2(0.0, -r), c + Vector2(r, 0.0), c + Vector2(0.0, r), c + Vector2(-r, 0.0)])


## Dolna część rombu do wysokości `fill` (0..1).
static func _filled_part(c: Vector2, r: float, fill: float) -> PackedVector2Array:
	if fill >= 1.0:
		return _diamond(c, r)
	var y := r - 2.0 * r * fill  # względem środka, w dół dodatnie
	var half := r - absf(y)
	var pts := PackedVector2Array([c + Vector2(0.0, r), c + Vector2(-minf(r, half) if y > 0.0 else -r, maxf(y, 0.0))])
	if y < 0.0:
		pts.append(c + Vector2(-half, y))
		pts.append(c + Vector2(half, y))
		pts.append(c + Vector2(r, 0.0))
	else:
		pts.append(c + Vector2(half, y))
	return pts
