class_name EnemyPoise
extends RefCounted

## Równowaga przeciwnika (22.12, system zachowań): każdy cios dokłada „impet” (lekki, ciężki, bełt, sparowany
## cios; od tyłu mocniej, zmęczony słabiej trzyma równowagę). Impet wygasa po chwili bez ciosów. Wybór reakcji:
## poniżej progu zachwiania — lekkie trafienie (kierunkowe), potem zachwianie albo cofnięcie o krok,
## przyklęknięcie, a od progu powalenia — powalenie (na plecy / twarz) albo odrzut do tyłu.
## Sekcja behaviour.poise w data/ai_enemies.json — TODO(blocker: B33). Czysta logika, testowalna bez sceny.

var value: float = 0.0
var _since_hit: float = 999.0


func reset() -> void:
	value = 0.0
	_since_hit = 999.0


func update(delta: float, cfg: Dictionary) -> void:
	_since_hit += delta
	if _since_hit >= float(cfg.get("regen_delay_sec", 1.1)):
		value = maxf(0.0, value - float(cfg.get("regen_per_sec", 30.0)) * delta)


## Kierunek ciosu względem postaci: &"front", &"back", &"left", &"right" (cios nadchodzący z tej strony).
## hit_dir_world: kierunek ruchu ostrza / pocisku (od atakującego do celu), forward_world: przód postaci.
static func hit_side(hit_dir_world: Vector3, forward_world: Vector3) -> StringName:
	var d := Vector3(hit_dir_world.x, 0.0, hit_dir_world.z)
	var f := Vector3(forward_world.x, 0.0, forward_world.z)
	if d.length_squared() < 0.0001 or f.length_squared() < 0.0001:
		return &"front"
	d = d.normalized()
	f = f.normalized()
	# Źródło ciosu leży po stronie -d.
	var src := -d
	var fwd_dot := src.dot(f)
	var right := f.cross(Vector3.UP)
	var side_dot := src.dot(right)
	if fwd_dot >= 0.5:
		return &"front"
	if fwd_dot <= -0.5:
		return &"back"
	return &"right" if side_dot > 0.0 else &"left"


## Dokłada impet i zwraca klucz reakcji (klucze behaviour_clips) — po dużej reakcji impet wraca do zera.
## kind: &"light", &"heavy", &"bolt". fatigued: zmęczony łatwiej traci równowagę.
func add_hit(kind: StringName, side: StringName, fatigued: bool, cfg: Dictionary, roll: float, weight: float = 1.0) -> StringName:
	var amount := float(cfg.get(String(kind), cfg.get("light", 24.0))) * maxf(weight, 0.1)
	if side == &"back":
		amount *= float(cfg.get("from_behind_mult", 1.4))
	if fatigued:
		amount *= float(cfg.get("fatigue_mult", 1.25))
	value += amount
	_since_hit = 0.0
	var heavy := kind == &"heavy"
	if value >= float(cfg.get("knockdown", 100.0)):
		value = 0.0
		if side == &"back":
			return &"knockdown_front"
		if heavy and roll < float(cfg.get("knockback_chance", 0.45)):
			return &"knockback"
		return &"knockdown_back"
	if value >= float(cfg.get("kneel", 70.0)):
		value *= 0.8
		return &"kneel_hit"
	if value >= float(cfg.get("stagger", 40.0)):
		value *= 0.7
		if heavy and side == &"front" and roll < float(cfg.get("pushback_chance", 0.5)):
			return &"pushback"
		return &"stagger"
	if heavy:
		return &"hit_heavy"
	match side:
		&"left":
			return &"hit_light_left"
		&"right":
			return &"hit_light_right"
		&"back":
			return &"hit_back"
	return &"hit_light"
