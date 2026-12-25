class_name DialogueVisemes
extends RefCounted

## Ruch ust z polskiego tekstu (bez nagrań): litery i dwuznaki → wizemy, łączone w sylaby. Czas ust idzie za
## pojawianiem się tekstu (znaki na sekundę), ale sylab jest najwyżej ok. 5-6 na sekundę: w każdym kroku
## gra sylaba spod aktualnie odsłanianego miejsca. Interpunkcja domyka usta.

const REST := &""
const VOWELS := {"a": &"A", "ą": &"A", "e": &"E", "ę": &"E", "i": &"E", "y": &"E", "o": &"O", "ó": &"O", "u": &"O"}
const CONSONANTS := {"m": &"MBP", "b": &"MBP", "p": &"MBP", "f": &"FV", "w": &"FV", "ł": &"O",
	"s": &"SZ", "z": &"SZ", "c": &"SZ", "t": &"SZ", "d": &"SZ", "n": &"SZ", "ń": &"SZ", "ś": &"SZ", "ź": &"SZ",
	"ć": &"SZ", "ż": &"SZ", "l": &"E", "r": &"E", "k": &"E", "g": &"E", "h": &"E", "j": &"E", "v": &"FV", "x": &"SZ",
	"q": &"E"}
## Dwuznaki i trójznak — jedna głoska.
const CLUSTERS := {"dzi": &"SZ", "dź": &"SZ", "dż": &"SZ", "dz": &"SZ", "sz": &"SZ", "cz": &"SZ", "rz": &"SZ", "ch": &"E"}
const SHORT_PAUSE := ",;:-–"
const LONG_PAUSE := ".!?…"
const STEP: float = 0.175  # jedna sylaba [s] (ok. 5,7 na sekundę)


static func plain(text: String) -> String:
	return text.replace("[i]", "").replace("[/i]", "")


## Głoski: [{"v": wizem, "vowel": bool, "at": pozycja w tekście, "len": liczba liter}], pauzy z "pause" [s].
static func phonemes(text: String) -> Array[Dictionary]:
	var t := plain(text).to_lower()
	var out: Array[Dictionary] = []
	var i := 0
	while i < t.length():
		var found := false
		for n: int in [3, 2]:
			var part := t.substr(i, n)
			if part.length() == n and CLUSTERS.has(part):
				# "rz" w "marznąć" i podobne zostają przybliżone — dla ust różnica jest niewidoczna.
				var used := 2 if part == "dzi" else n
				out.append({"v": CLUSTERS[part], "vowel": false, "at": i, "len": used})
				i += used
				found = true
				break
		if found:
			continue
		var c := t[i]
		if VOWELS.has(c):
			# "i" zmiękczające przed samogłoską nie jest sylabą.
			var soft := c == "i" and i > 0 and i + 1 < t.length() and CONSONANTS.has(t[i - 1]) and VOWELS.has(t[i + 1])
			if not soft:
				out.append({"v": VOWELS[c], "vowel": true, "at": i, "len": 1})
		elif CONSONANTS.has(c):
			out.append({"v": CONSONANTS[c], "vowel": false, "at": i, "len": 1})
		elif SHORT_PAUSE.contains(c) and (c != "-" or (i > 0 and t[i - 1] == " ")):
			out.append({"v": REST, "vowel": false, "at": i, "len": 1, "pause": 0.20})
		elif LONG_PAUSE.contains(c):
			out.append({"v": REST, "vowel": false, "at": i, "len": 1, "pause": 0.34})
		i += 1
	return out


## Sylaby: spółgłoski nagłosu + samogłoska; [{"at", "onset": wizem, "v": wizem, "pause"}].
static func syllables(text: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var onset := REST
	var from := -1
	for p in phonemes(text):
		if p.has("pause"):
			if not out.is_empty():
				out[-1]["pause"] = maxf(float(out[-1].get("pause", 0.0)), float(p["pause"]))
			onset = REST
			from = -1
		elif bool(p["vowel"]):
			out.append({"at": int(p["at"]) if from < 0 else from, "onset": onset, "v": p["v"]})
			onset = REST
			from = -1
		else:
			if from < 0:
				from = int(p["at"])
			# Wargowe widać najbardziej, więc wygrywają w zbitce.
			if onset != &"MBP" and (onset != &"FV" or p["v"] == &"MBP"):
				onset = p["v"]
	return out


## Plan ust: [{"t", "v", "w"}] — od chwili t usta dążą do wizemu v z siłą w; ostatni wpis zamyka usta.
static func timeline(text: String, cps: float) -> Array[Dictionary]:
	var all := syllables(text)
	var out: Array[Dictionary] = []
	if all.is_empty():
		return out
	var speed := maxf(cps, 1.0)
	var length := plain(text).length()
	var total := maxf(float(length) / speed, minf(all.size() * STEP, 1.1))
	var rate := float(length) / total
	var t := 0.0
	var next := 0
	while next < all.size() and t < total - 0.05:
		# Sylaba spod aktualnie odsłanianego miejsca (pominięte przy szybkim tekście).
		var at := t * rate
		var pick := next
		var pause := 0.0
		while pick + 1 < all.size() and int(all[pick + 1]["at"]) <= int(at):
			pause = maxf(pause, float(all[pick].get("pause", 0.0)))
			pick += 1
		var s: Dictionary = all[pick]
		var strength := 1.0 if (pick % 3 == 0) else (0.72 if pick % 3 == 1 else 0.86)
		if pause > 0.0:
			out.append({"t": t, "v": REST, "w": 0.0})
			t += minf(pause, 0.18)
		if s["onset"] != REST:
			out.append({"t": t, "v": s["onset"], "w": 1.0 if s["onset"] == &"MBP" else 0.8})
			t += STEP * 0.36
			out.append({"t": t, "v": s["v"], "w": strength})
			t += STEP * 0.64
		else:
			out.append({"t": t, "v": s["v"], "w": strength})
			t += STEP
		if s.has("pause") and pick + 1 < all.size():
			out.append({"t": t, "v": REST, "w": 0.0})
			t += minf(float(s["pause"]), 0.22)
		next = pick + 1
	out.append({"t": t, "v": REST, "w": 0.0})
	return out


static func duration(line: Array[Dictionary]) -> float:
	return 0.0 if line.is_empty() else float(line[-1]["t"])
