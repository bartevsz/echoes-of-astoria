class_name EnemyPersonality
extends RefCounted

## Charakter i stan emocjonalny przeciwnika (22.12, system zachowań). Cechy losowane raz na pojawienie się
## (z ziarna rekordu, więc ten sam przeciwnik ma ten sam charakter): agresja, odwaga, arogancja, nerwowość,
## cierpliwość. Stan bieżący z kondycji i zdarzeń: zmęczenie (stamina, z histerezą), ból (HP), strach
## (niskie HP, polegli sojusznicy przy małej odwadze), wściekłość (śmierć sojusznika przy dużej odwadze).
## Nastrój (mood) wybiera pętle postawy, chodu i zachowania taktyczne. Sekcje behaviour.personality
## i behaviour.condition w data/ai_enemies.json — TODO(blocker: B33).

var aggression: float = 0.6
var courage: float = 0.6
var arrogance: float = 0.3
var nervousness: float = 0.3
var patience: float = 0.5

var fatigued: bool = false
var in_pain: bool = false
var fear_time: float = 0.0
var rage_time: float = 0.0
var allies_lost: int = 0
## Ile razy strach wziął się z niskiego HP (limit condition.low_hp_fear_max: bez ucieczki bez końca).
var low_hp_fears: int = 0
## Przewaga poziomu nad celem (enemy_level - hero_level), ustawiana przez mózg.
var level_edge: int = 0


func roll(rng: RandomNumberGenerator, cfg: Dictionary) -> void:
	aggression = _range(rng, cfg.get("aggression", [0.2, 1.0]))
	courage = _range(rng, cfg.get("courage", [0.15, 1.0]))
	arrogance = _range(rng, cfg.get("arrogance", [0.0, 1.0]))
	nervousness = _range(rng, cfg.get("nervousness", [0.0, 1.0]))
	patience = _range(rng, cfg.get("patience", [0.1, 1.0]))
	fatigued = false
	in_pain = false
	fear_time = 0.0
	rage_time = 0.0
	allies_lost = 0
	low_hp_fears = 0
	level_edge = 0


static func _range(rng: RandomNumberGenerator, r: Variant) -> float:
	if r is Array and (r as Array).size() >= 2:
		return rng.randf_range(float(r[0]), float(r[1]))
	return float(r)


## Kondycja z bieżącej staminy i HP (ułamki 0..1).
func update(delta: float, stamina_ratio: float, hp_ratio: float, cfg: Dictionary) -> void:
	if fatigued and stamina_ratio >= float(cfg.get("fatigue_off", 0.45)):
		fatigued = false
	elif not fatigued and stamina_ratio <= float(cfg.get("fatigue_on", 0.25)):
		fatigued = true
	in_pain = hp_ratio <= float(cfg.get("pain_hp", 0.45))
	fear_time = maxf(0.0, fear_time - delta)
	rage_time = maxf(0.0, rage_time - delta)


## Niskie HP: strach tym łatwiej, im mniejsza odwaga (próg fear_hp × (1,5 − odwaga)).
func check_low_hp_fear(hp_ratio: float, cfg: Dictionary, rng: RandomNumberGenerator) -> bool:
	if fear_time > 0.0 or rage_time > 0.0 or low_hp_fears >= int(cfg.get("low_hp_fear_max", 1)):
		return false
	if hp_ratio <= float(cfg.get("fear_hp", 0.25)) * (1.5 - courage):
		var fs: Array = cfg.get("fear_sec", [6.0, 12.0])
		fear_time = rng.randf_range(float(fs[0]), float(fs[1]))
		low_hp_fears += 1
		return true
	return false


## Sojusznik zginął w pobliżu: odważny wpada we wściekłość, tchórzliwy (lub po kilku stratach) w strach.
## Zwraca &"rage", &"fear" albo &"".
func on_ally_died(cfg: Dictionary, rng: RandomNumberGenerator) -> StringName:
	allies_lost += 1
	if courage >= 0.45 and rng.randf() < 0.5 + courage * 0.5:
		var rs: Array = cfg.get("rage_sec", [8.0, 14.0])
		rage_time = rng.randf_range(float(rs[0]), float(rs[1]))
		fear_time = 0.0
		return &"rage"
	if allies_lost >= int(cfg.get("fear_allies_dead", 2)) or courage < 0.3:
		var fs: Array = cfg.get("fear_sec", [6.0, 12.0])
		fear_time = rng.randf_range(float(fs[0]), float(fs[1]))
		return &"fear"
	return &""


func is_afraid() -> bool:
	return fear_time > 0.0


func is_enraged() -> bool:
	return rage_time > 0.0


## Arogancja z charakteru i przewagi poziomu (arrogance_level_step za każdy poziom).
func effective_arrogance(cfg: Dictionary) -> float:
	return clampf(arrogance + float(level_edge) * float(cfg.get("arrogance_level_step", 0.25)), 0.0, 1.0)


## Nastrój do wyboru pętli i gestów: &"fear", &"rage", &"tired", &"pain", &"arrogant", &"confident", &"calm".
func mood(cfg: Dictionary) -> StringName:
	if is_afraid():
		return &"fear"
	if is_enraged():
		return &"rage"
	if fatigued:
		return &"tired"
	if in_pain:
		return &"pain"
	var arr := effective_arrogance(cfg)
	if arr >= 0.7:
		return &"arrogant"
	if arr >= 0.45 or courage >= 0.8:
		return &"confident"
	return &"calm"
