class_name EnemyLocomotion
extends LocomotionState

## Lokomocja przeciwnika z limitem prędkości biegu i chodu wg klasy (data/ai_enemies.json -> appearances.
## <strój>.speed_mult, mnożnik biegu gracza W). Uników nie ogranicza. Gracz i kontroler bez zmian.

## Najwyższa prędkość pozioma [m/s] przy speed_scale = 1 (spowolnienia skalują ją dalej).
var max_speed: float = INF
## Chwilowe ograniczenie [m/s] ustawiane przez mózg co klatkę (kroki bojowe, wycofanie); INF = brak.
var move_cap: float = INF


func step(delta: float, move_input: Vector2, on_floor: bool, vertical_velocity: float, charging_heavy: bool) -> Vector3:
	var v := super.step(delta, move_input, on_floor, vertical_velocity, charging_heavy)
	var cap := minf(max_speed, move_cap)
	if is_evading() or cap == INF:
		return v
	_horiz_vel = _horiz_vel.limit_length(cap * maxf(speed_scale, 0.0))
	return _horiz_vel
