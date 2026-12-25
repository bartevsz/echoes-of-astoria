class_name CombatFormulas
extends RefCounted

## Rdzeń formuł systemu walki (system-walki.md i dokument-projektowy.md, stan na 23.12.2026).
## Czysty kod bez zależności od sceny (Z1.1, Z1.2, Z1.3).
##
## Wzory:
##   A = A0 (bez skali U)
##   B = 1.0 + (3.0 * STR + 2.0 * U) / 384.0
##   K = S / sqrt(AS)   (S = klasa S1–S5, AS = szybkość broni; przywrócone decyzją z 23.12 wieczorem)
##   C_n = K * (n - 1)
##   DMG_light(n) = A * B + C_n
##   DMG_heavy(n) = 1.5 * (A * B) + C_n   (mnożnik 1.5 tylko na bazę A*B, bez C_n — O8/B9)

const HEAVY_BASE_MULT: float = 1.5
const B_DIVISOR: float = 384.0
# TODO(blocker: B13): mnożnik słabszego ciosu przy chybionym timingu (Z1.3) nie ma liczby w sekcji 7/8 — tymczasowo 0.5 bazy.
const MISSED_TIMING_BASE_MULT: float = 0.5
const DAGGER_RMB_FLURRY_HITS: int = 4


## Klasa władania bronią S1–S5 na podstawie punktów umiejętności U (0–100).
## U <= 25: S1 | U <= 50: S2 | U <= 75: S3 | U < 90: S4 | U <= 100: S5.
static func skill_class(u: int) -> int:
	var clamped := clampi(u, 0, 100)
	if clamped <= 25:
		return 1
	if clamped <= 50:
		return 2
	if clamped <= 75:
		return 3
	if clamped < 90:
		return 4
	return 5


## Mnożnik statystyk B = 1 + (3 * STR + 2 * U) / 384.
static func multiplier_b(str_stat: int, u: int) -> float:
	var clamped_u := clampi(u, 0, 100)
	return 1.0 + (3.0 * float(str_stat) + 2.0 * float(clamped_u)) / B_DIVISOR


## Bazowe obrażenie pojedynczego ciosu: A * B (gdzie A = A0).
static func base_damage(a0: float, str_stat: int, u: int) -> float:
	return a0 * multiplier_b(str_stat, u)


## Współczynnik przyrostu combo: K = S / sqrt(AS).
static func combo_k(u: int, attack_speed: float) -> float:
	if attack_speed <= 0.0:
		return 0.0
	return float(skill_class(u)) / sqrt(attack_speed)


## Premia combo dla n-tego ciosu (n >= 1): C_n = K * (n - 1).
static func combo_bonus(u: int, attack_speed: float, n: int) -> float:
	return combo_k(u, attack_speed) * float(maxi(n, 1) - 1)


## Obrażenia n-tego ciosu. Dla ciężkiego ataku mnożnik 1.5 dotyczy tylko (A * B).
## Przy chybionym timingu (timing_ok = false) cios jest słabszy, ale combo trwa (Z1.3).
static func hit_damage(
	a0: float,
	str_stat: int,
	u: int,
	attack_speed: float,
	n: int,
	is_heavy: bool = false,
	timing_ok: bool = true
) -> float:
	var base := base_damage(a0, str_stat, u)
	if not timing_ok:
		return base * MISSED_TIMING_BASE_MULT
	var scaled_base := base * HEAVY_BASE_MULT if is_heavy else base
	return scaled_base + combo_bonus(u, attack_speed, n)


## Suma obrażeń po N kolejnych ciosach (bez przerywania combo):
## sum_DMG = N * (A * B) + K * N * (N - 1) / 2.
static func sum_damage(a0: float, str_stat: int, u: int, attack_speed: float, hits: int) -> float:
	if hits <= 0:
		return 0.0
	var n_f := float(hits)
	var base := base_damage(a0, str_stat, u)
	var k := combo_k(u, attack_speed)
	return n_f * base + k * n_f * (n_f - 1.0) * 0.5


## Liczba ciosów do zabicia celu o podanym HP (wzór zamknięty z system-walki.md sekcja 2).
## Zwraca -1, gdy J = A * B <= 0 (broń nie zadaje obrażeń).
static func hits_to_kill(a0: float, str_stat: int, u: int, attack_speed: float, target_hp: float) -> int:
	if target_hp <= 0.0:
		return 0
	var base := base_damage(a0, str_stat, u)
	if base <= 0.0:
		return -1
	var k := combo_k(u, attack_speed)
	if k <= 0.0:
		return int(ceil(target_hp / base))
	var term := base - k * 0.5
	var disc := term * term + 2.0 * k * target_hp
	return int(ceil((-term + sqrt(disc)) / k))


## TTK [s] = (N_kill - 1) / AS (pierwszy cios w t = 0).
static func ttk(a0: float, str_stat: int, u: int, attack_speed: float, target_hp: float) -> float:
	if attack_speed <= 0.0:
		return 0.0
	var n_kill := hits_to_kill(a0, str_stat, u, attack_speed, target_hp)
	if n_kill <= 1:
		return 0.0
	return float(n_kill - 1) / attack_speed


## Średni DPS w oknie czasu window_sec (np. 10.0 s z system-walki.md sekcja 4).
static func window_dps(a0: float, str_stat: int, u: int, attack_speed: float, window_sec: float = 10.0) -> float:
	if attack_speed <= 0.0 or window_sec <= 0.0:
		return 0.0
	var hits_in_window := int(floor(window_sec * attack_speed)) + 1
	return sum_damage(a0, str_stat, u, attack_speed, hits_in_window) / window_sec


## Cache obrażeń (Z1.2): przelicza A * B i K tylko przy zmianie broni lub progresji.
## Zwykły cios liczy wyłącznie premię combo C_n.
class DamageCache extends RefCounted:
	var cached_base: float = 0.0
	var cached_k: float = 0.0
	var recalc_count: int = 0

	func recalculate(a0: float, str_stat: int, u: int, attack_speed: float) -> void:
		cached_base = CombatFormulas.base_damage(a0, str_stat, u)
		cached_k = CombatFormulas.combo_k(u, attack_speed)
		recalc_count += 1

	func hit_damage(n: int, is_heavy: bool = false, timing_ok: bool = true) -> float:
		if not timing_ok:
			return cached_base * CombatFormulas.MISSED_TIMING_BASE_MULT
		var base := cached_base * CombatFormulas.HEAVY_BASE_MULT if is_heavy else cached_base
		return base + cached_k * float(maxi(n, 1) - 1)


## Licznik combo n (Z1.3):
## - zmiana celu (inne target_id) resetuje n do 1,
## - chybiony timing nie resetuje combo (licznik nadal trwa dla tego samego celu),
## - seria RMB sztyletu (4 ciosy, O10) zwiększa n o 1 dla każdego trafienia serii.
class ComboTracker extends RefCounted:
	var last_target_id: int = -1
	var count: int = 0
	var last_timing_ok: bool = true
	## Czas [s] od ostatniego trafienia (wygaszanie combo: tick()).
	var idle_sec: float = 0.0

	func register_hit(target_id: int, timing_ok: bool = true) -> int:
		last_timing_ok = timing_ok
		idle_sec = 0.0
		if target_id == last_target_id:
			count += 1
		else:
			last_target_id = target_id
			count = 1
		return count

	func register_dagger_flurry(target_id: int, hits: int = CombatFormulas.DAGGER_RMB_FLURRY_HITS) -> Array[int]:
		var steps: Array[int] = []
		var total := maxi(hits, 0)
		for _i in range(total):
			steps.append(register_hit(target_id, true))
		return steps

	## Odlicza czas bez trafienia. true: minął timeout i combo należy wyzerować (hold wstrzymuje wygaśnięcie).
	func tick(delta: float, timeout: float, hold: bool = false) -> bool:
		if count <= 0:
			return false
		idle_sec += maxf(delta, 0.0)
		return timeout > 0.0 and idle_sec >= timeout and not hold

	func reset() -> void:
		idle_sec = 0.0
		last_target_id = -1
		count = 0
		last_timing_ok = true
