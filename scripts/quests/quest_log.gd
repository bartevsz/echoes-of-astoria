class_name QuestLog
extends RefCounted

## Stan zadań w sesji (gra nie ma zapisu): na zadanie flaga „rozpoczęte” i zbiór znaczników postępu.
## Cel wylicza właściciel zadania z flag, więc kolejność czynności gracza nie może zablokować stanu.

signal quest_started(quest_id: StringName)
signal flag_set(quest_id: StringName, flag: StringName)

var _started: Dictionary = {}  # StringName -> true
var _flags: Dictionary = {}  # StringName -> {flag: true}


func start(quest_id: StringName) -> bool:
	if _started.has(quest_id):
		return false
	_started[quest_id] = true
	quest_started.emit(quest_id)
	return true


func is_started(quest_id: StringName) -> bool:
	return _started.has(quest_id)


## Znacznik ustawia się także przed rozpoczęciem zadania (gracz może zacząć od końca).
func mark(quest_id: StringName, flag: StringName) -> bool:
	var flags: Dictionary = _flags.get_or_add(quest_id, {})
	if flags.has(flag):
		return false
	flags[flag] = true
	flag_set.emit(quest_id, flag)
	return true


func has(quest_id: StringName, flag: StringName) -> bool:
	return (_flags.get(quest_id, {}) as Dictionary).has(flag)
