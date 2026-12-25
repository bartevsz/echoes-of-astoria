class_name AiTacticMemory
extends RefCounted

## Pamięć działań przeciwnika (24.12): wybór z wag z zakazem powtórzenia tej samej trójki działań
## dwa razy z rzędu oraz łagodną karą za powtarzanie ostatniego działania. Czysta logika, testowalna bez sceny.

const GRAM := 3
const MAX_HISTORY := 48

var history: Array[StringName] = []


func reset() -> void:
	history.clear()


func record(action: StringName) -> void:
	history.append(action)
	if history.size() > MAX_HISTORY:
		history.remove_at(0)


## Czy dodanie `action` zamknęłoby dwie identyczne trójki z rzędu (… a b c | a b c).
func would_repeat(action: StringName) -> bool:
	var n := history.size() + 1
	if n < GRAM * 2:
		return false
	var seq := history.duplicate()
	seq.append(action)
	for i in GRAM:
		if seq[n - 1 - i] != seq[n - 1 - i - GRAM]:
			return false
	return true


## Waga po karze za świeżość: to samo co ostatnio ×0,45, dwa razy w ostatnich trzech ×0,7.
func freshness(action: StringName) -> float:
	var w := 1.0
	if not history.is_empty() and history[history.size() - 1] == action:
		w *= 0.45
	var recent := 0
	for i in range(maxi(history.size() - 3, 0), history.size()):
		if history[i] == action:
			recent += 1
	if recent >= 2:
		w *= 0.7
	return w


## Losuje z wag {działanie: waga}. Zakazane powtórzenia trójki mają wagę 0; gdy zakazane są wszystkie, bierze
## najmniejszą szkodę (oryginalne wagi). Zapisuje wybór w historii (store = false: zapisze to wołający). Zwraca &"" przy braku opcji.
func pick(options: Dictionary, rng: RandomNumberGenerator, store: bool = true) -> StringName:
	var keys: Array = []
	var weights: Array[float] = []
	var total := 0.0
	for k in options.keys():
		var w := float(options[k])
		if w <= 0.0 or would_repeat(StringName(k)):
			continue
		w *= freshness(StringName(k))
		keys.append(k)
		weights.append(w)
		total += w
	if keys.is_empty():
		for k in options.keys():
			if float(options[k]) > 0.0 and not would_repeat(StringName(k)):
				keys.append(k)
				weights.append(float(options[k]))
				total += float(options[k])
	if keys.is_empty():
		return &""
	var r := rng.randf() * total
	var chosen: StringName = StringName(keys[keys.size() - 1])
	for i in keys.size():
		r -= weights[i]
		if r <= 0.0:
			chosen = StringName(keys[i])
			break
	if store:
		record(chosen)
	return chosen


## Statystyka powtórzeń ciągu działań: odsetek trójek identycznych z bezpośrednio poprzednią trójką (immediate)
## i odsetek trójek, które wystąpiły już wcześniej (repeat).
static func repeat_stats(seq: Array) -> Dictionary:
	var total := 0
	var immediate := 0
	var seen := {}
	var repeated := 0
	for i in range(0, seq.size() - GRAM + 1):
		var g := "|".join(seq.slice(i, i + GRAM))
		total += 1
		if seen.has(g):
			repeated += 1
		seen[g] = true
		if i + 2 * GRAM <= seq.size() and seq.slice(i, i + GRAM) == seq.slice(i + GRAM, i + 2 * GRAM):
			immediate += 1
	return {
		"trigrams": total,
		"immediate_rate": float(immediate) / maxf(float(total), 1.0),
		"repeat_rate": float(repeated) / maxf(float(total), 1.0),
	}
