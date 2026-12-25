class_name DialogueRunner
extends RefCounted

## Przebieg rozmowy: wypowiedzi płyną jako proza (wersy z danych sklejone), za długie dzielone na strony po
## pełnych zdaniach.

## index — numer strony w rozmowie; entry_of() daje numer kwestii w danych.
signal line_started(who: StringName, text: String, index: int)
signal finished(skipped: bool)

## Znaki, po których sklejany wers nie potrzebuje kropki.
const ENDINGS := ".!?…,;:-"

var pages: Array[Dictionary] = []
var index: int = -1


## fits: Callable(tekst) -> bool — czy strona mieści się w oknie (bez niej cała wypowiedź to jedna strona).
func start(entries: Array, fits: Callable = Callable()) -> void:
	pages.clear()
	for n in entries.size():
		var entry: Dictionary = entries[n]
		var page := ""
		for sentence in sentences(prose(entry.get("lines", []))):
			var joined := sentence if page.is_empty() else page + " " + sentence
			if not page.is_empty() and fits.is_valid() and not bool(fits.call(joined)):
				pages.append({"who": StringName(entry.get("who", "")), "text": page, "entry": n})
				page = sentence
			else:
				page = joined
		if not page.is_empty():
			pages.append({"who": StringName(entry.get("who", "")), "text": page, "entry": n})
	index = -1
	advance()


## Wersy w jeden tekst; wers bez znaku na końcu przed wersem od wielkiej litery dostaje kropkę.
static func prose(lines: Array) -> String:
	var out := ""
	for raw: Variant in lines:
		var line := String(raw).strip_edges()
		if line.is_empty():
			continue
		if not out.is_empty():
			var tail := out.trim_suffix("[/i]")
			var head := line.trim_prefix("[i]").left(1)
			if not ENDINGS.contains(tail.right(1)) and head == head.to_upper() and head != head.to_lower():
				out += "."
			out += " "
		out += line
	return out


## Podział po . ! ? … przed wielką literą.
static func sentences(text: String) -> PackedStringArray:
	var out := PackedStringArray()
	var from := 0
	for i in text.length() - 2:
		if ".!?…".contains(text[i]) and text[i + 1] == " ":
			var next := text[i + 2]
			if next == next.to_upper() and next != next.to_lower():
				out.append(text.substr(from, i + 1 - from))
				from = i + 2
	out.append(text.substr(from))
	return out


func entry_of(page: int) -> int:
	return int(pages[page]["entry"]) if page >= 0 and page < pages.size() else -1


func is_running() -> bool:
	return index >= 0 and index < pages.size()


func advance() -> void:
	index += 1
	if index < pages.size():
		line_started.emit(pages[index]["who"], pages[index]["text"], index)
	elif not pages.is_empty():
		pages.clear()
		finished.emit(false)


func skip() -> void:
	if is_running():
		pages.clear()
		finished.emit(true)
