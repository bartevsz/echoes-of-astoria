class_name StaminaSystem
extends RefCounted

## Moduł staminy bez zależności od sceny (dokument-projektowy.md sekcja 1.3, Z2.5):
## - maksimum 100 na poziomie 1 postaci i +5 za każdy kolejny poziom (poziom 50 → 345; 23.12, decyzja użytkownika),
##   przemnożone przez modyfikatory progresji (Budowa +15%), regeneracja 25.0/s,
## - odliczanie przed regeneracją: 2.0 s bez akcji, a po spadku do zera 3.5 s,
## - każda akcja resetuje odliczanie,
## - bez sprintu (usunięty z gry 22.12 — decyzja użytkownika).
## Wartości 22.12 ustalone na prośbę użytkownika („200, niższe koszty, regeneracja bez nadmiernego ograniczania”);
## dokładne liczby do strojenia — TODO(blocker: B13).

signal stamina_changed(current: float, max_value: float)
signal stamina_insufficient(required: float, current: float)

# 23.12: baza 100 na poziomie 1 (wcześniej 200 stałe) + 5 za poziom.
# TODO(blocker: B13): koszty akcji i regeneracja były strojone pod 200 — do decyzji, czy skalować (na razie bez zmian).
const MAX_STAMINA: float = 100.0
const MAX_STAMINA_PER_LEVEL: float = 5.0
const REGEN_PER_SEC: float = 25.0
const REGEN_DELAY_NORMAL: float = 2.0
const REGEN_DELAY_DEPLETED: float = 3.5

# TODO(blocker: B13): koszty obniżone 22.12 na prośbę użytkownika (wcześniej: unik 10, cios 12, ładowanie 25/s).
const COST_DODGE: float = 6.0
# Koszt szarży (atak AI attack_charge); wcześniej liczony stałą COST_ROLL — przewrót usunięty 23.12, wartość bez zmian.
const COST_CHARGE_ATTACK: float = 10.0
const COST_JUMP: float = 6.0
const COST_LIGHT_ATTACK: float = 7.0
const COST_HEAVY_CHARGE_PER_SEC: float = 14.0

# TODO(blocker: O14): skok przy zerowej staminie działa.
const ALLOW_JUMP_AT_ZERO_STAMINA: bool = true

var max_stamina: float = MAX_STAMINA
## Trzymany blok wstrzymuje regenerację (ustawia MeleeWeaponController).
var regen_blocked: bool = false
## Maksimum bazowe dla poziomu postaci (bez mnożnika progresji).
var base_max: float = MAX_STAMINA
var max_scale: float = 1.0
## Mnożniki z progresji gracza (Budowa C1/C2, Atletyka): tempo regeneracji i czas odliczania.
var regen_rate_scale: float = 1.0
var regen_delay_scale: float = 1.0
## Premia z adrenaliny (W7), osobno od progresji, żeby nic nie liczyło się dwa razy.
var adrenaline_regen_scale: float = 1.0
var current: float = MAX_STAMINA
var regen_timer: float = 0.0
var was_depleted: bool = false

var _charging_heavy: bool = false
var _heavy_drained_amount: float = 0.0


## Bazowe maksimum staminy dla poziomu postaci (poziom 1 = 100, +5 za poziom).
static func base_max_for_level(level: int) -> float:
	return MAX_STAMINA + MAX_STAMINA_PER_LEVEL * float(maxi(level, 1) - 1)


## Modyfikatory z progresji (zdolności i perki). Zmiana maksimum zachowuje proporcję bieżącej kondycji.
## `level` > 0 ustawia bazę wg poziomu postaci (gracz: poziom bohatera, przeciwnik: enemy_level); 0 = bez zmiany bazy.
func set_modifiers(p_max_scale: float, rate_scale: float, delay_scale: float, level: int = 0) -> void:
	var ratio := current / maxf(max_stamina, 0.001)
	if level > 0:
		base_max = base_max_for_level(level)
	max_scale = p_max_scale
	max_stamina = base_max * maxf(p_max_scale, 0.1)
	current = clampf(ratio * max_stamina, 0.0, max_stamina)
	regen_rate_scale = rate_scale
	regen_delay_scale = delay_scale
	stamina_changed.emit(current, max_stamina)


func reset() -> void:
	regen_blocked = false
	current = max_stamina
	regen_timer = 0.0
	was_depleted = false
	adrenaline_regen_scale = 1.0
	_charging_heavy = false
	_heavy_drained_amount = 0.0
	stamina_changed.emit(current, max_stamina)


func _reset_regen_countdown() -> void:
	if current <= 0.0001:
		was_depleted = true
	regen_timer = (REGEN_DELAY_DEPLETED if was_depleted else REGEN_DELAY_NORMAL) * maxf(regen_delay_scale, 0.0)


## Powiadamia o wykonaniu akcji (resetuje odliczanie 3 s / 5 s nawet przy koszcie 0).
func notify_action() -> void:
	_reset_regen_countdown()


## Próbuje zużyć podaną ilość staminy dla jednorazowej akcji (cios, unik).
func try_consume(cost: float) -> bool:
	if cost <= 0.0:
		_reset_regen_countdown()
		return true
	if current < cost:
		stamina_insufficient.emit(cost, current)
		return false
	current = maxf(0.0, current - cost)
	if current <= 0.0001:
		current = 0.0
		was_depleted = true
	_reset_regen_countdown()
	stamina_changed.emit(current, max_stamina)
	return true


## Odbiera do `amount` staminy bez wymogu zapasu (blok pochłaniający cios). Zwraca realnie odebraną ilość;
## spadek do zera oznacza wyczerpanie (odliczanie regeneracji jak po akcji).
func drain(amount: float) -> float:
	var actual := minf(maxf(amount, 0.0), current)
	current -= actual
	if current <= 0.0001:
		current = 0.0
		was_depleted = true
	_reset_regen_countdown()
	stamina_changed.emit(current, max_stamina)
	return actual


## Skok zużywa COST_JUMP staminy, ale przy zerowej (lub zbyt niskiej) staminie nadal działa (O14).
func consume_jump() -> bool:
	if current >= COST_JUMP:
		return try_consume(COST_JUMP)
	if not ALLOW_JUMP_AT_ZERO_STAMINA:
		stamina_insufficient.emit(COST_JUMP, current)
		return false
	if current > 0.0:
		current = 0.0
		was_depleted = true
		stamina_changed.emit(current, max_stamina)
	_reset_regen_countdown()
	return true


## Rozpoczyna ładowanie ciężkiego ataku (RMB).
func begin_heavy_charge() -> bool:
	if current <= 0.0:
		stamina_insufficient.emit(1.0, current)
		return false
	_charging_heavy = true
	_heavy_drained_amount = 0.0
	_reset_regen_countdown()
	return true


## Odprowadza staminę podczas trzymania RMB (COST_HEAVY_CHARGE_PER_SEC).
## Zwraca true, jeśli stamina właśnie spadła do zera (automatyczne wykonanie ciosu — sekcja 3.2).
func tick_heavy_charge(delta: float) -> bool:
	if not _charging_heavy:
		return false
	var want := COST_HEAVY_CHARGE_PER_SEC * maxf(delta, 0.0)
	var actual := minf(current, want)
	current = maxf(0.0, current - actual)
	_heavy_drained_amount += actual
	var hit_zero := false
	if current <= 0.0001:
		current = 0.0
		was_depleted = true
		hit_zero = true
	_reset_regen_countdown()
	stamina_changed.emit(current, max_stamina)
	return hit_zero


## Zwraca zużytą staminę, gdy RMB puszczono przed 0.45 s (O3).
func cancel_heavy_charge_with_refund() -> float:
	var refunded := _heavy_drained_amount
	_charging_heavy = false
	_heavy_drained_amount = 0.0
	if refunded > 0.0:
		current = minf(max_stamina, current + refunded)
		if current > 0.0:
			was_depleted = false
		stamina_changed.emit(current, max_stamina)
	return refunded


func commit_heavy_charge() -> void:
	_charging_heavy = false
	_heavy_drained_amount = 0.0


## Aktualizacja odliczania i regeneracji staminy w klatce.
func update(delta: float) -> void:
	if delta <= 0.0 or _charging_heavy or regen_blocked:
		return
	var remaining := delta
	if regen_timer > 0.0:
		var wait_step := minf(regen_timer, remaining)
		regen_timer -= wait_step
		remaining -= wait_step
		if regen_timer > 0.0 or remaining <= 0.0:
			return
	if current < max_stamina and remaining > 0.0:
		was_depleted = false
		current = minf(max_stamina, current + REGEN_PER_SEC * maxf(regen_rate_scale, 0.0) * adrenaline_regen_scale * remaining)
		stamina_changed.emit(current, max_stamina)
