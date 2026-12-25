extends RefCounted

## Adrenalina gracza (W7, 25.12): 0..100, rośnie za celne ciosy, spada po otrzymanym ciosie i po przerwie w walce.
## Premia: szybsza regeneracja staminy (+30% przy 100). Kara: pełna adrenalina i pusta stamina = wyczerpanie.
## Liczby w data/combat_feel.json, sekcja "adrenaline". Nie jest zapisywana.
## TODO(blocker: B272): przerwa kończąca serię (chain_pause_sec), chód w wyczerpaniu (exhaust_move_mult),
## próg "pustej" staminy (exhaust_stamina_at) — liczby do decyzji użytkownika.

var value: float = 0.0
var chain: int = 0
var chain_t: float = 0.0
var idle_t: float = 0.0
var exhaust_t: float = 0.0


static func cfg(key: String, fallback: float) -> float:
	return CombatTuning.value("adrenaline", key, fallback)


func maximum() -> float:
	return cfg("max", 100.0)


func is_full() -> bool:
	return value >= maximum() - 0.001


func is_exhausted() -> bool:
	return exhaust_t > 0.0


## Mnożnik tempa regeneracji staminy (mnoży się z modyfikatorami progresji, nie nadpisuje ich).
func regen_scale() -> float:
	return 1.0 + cfg("regen_bonus_full", 0.3) * clampf(value / maxf(maximum(), 1.0), 0.0, 1.0)


func move_mult() -> float:
	return cfg("exhaust_move_mult", 0.6) if is_exhausted() else 1.0


## Celny własny cios. Zablokowany przez przeciwnika nic nie daje, ale podtrzymuje walkę.
func hit_dealt(heavy: bool, blocked: bool = false) -> void:
	idle_t = 0.0
	if blocked:
		return
	var gain := cfg("gain_heavy", 20.0) if heavy else cfg("gain_light", 12.0)
	value = minf(maximum(), value + gain * pow(cfg("chain_decay", 0.85), float(chain)))
	chain += 1
	chain_t = 0.0


## Otrzymany cios, który przeszedł (także złamana garda).
func hit_received() -> void:
	idle_t = 0.0
	chain = 0
	value = maxf(0.0, value - cfg("loss_received", 25.0))


## Cios przyjęty na blok: bez straty, ale walka trwa.
func note_combat() -> void:
	idle_t = 0.0


func tick(delta: float, stamina_now: float) -> void:
	if delta <= 0.0:
		return
	exhaust_t = maxf(0.0, exhaust_t - delta)
	if chain > 0:
		chain_t += delta
		if chain_t > cfg("chain_pause_sec", 2.5):
			chain = 0
	var before := idle_t
	idle_t += delta
	var wait := cfg("decay_after_sec", 4.0)
	if idle_t > wait:
		value = maxf(0.0, value - cfg("decay_per_sec", 10.0) * (idle_t - maxf(before, wait)))
	if exhaust_t <= 0.0 and is_full() and stamina_now <= cfg("exhaust_stamina_at", 0.5):
		exhaust_t = cfg("exhaust_sec", 3.0)
		value = 0.0
		chain = 0


func reset() -> void:
	value = 0.0
	chain = 0
	chain_t = 0.0
	idle_t = 0.0
	exhaust_t = 0.0
