class_name DialogueDirector
extends Node

## Podpina DialoguePerformer pod rozmowy zadania przez jego sygnały (conversation_started,
## dialogue_line_started, dialogue_text_rushed, conversation_ended). Zadanie dodaje go jedną linią:
## `add_child(DialogueDirector.new(self, "syn_garbatej", "Cialo"))`.

var quest: Node = null
var quest_id: String = ""
## Znacznik zadania, na który wskazują gesty "forest"/"field".
var point_marker: String = ""

var _cast: Dictionary = {}  # kto (StringName) -> DialoguePerformer


func _init(owner_quest: Node = null, id: String = "", marker_name: String = "") -> void:
	name = "DialogueDirector"
	quest = owner_quest
	quest_id = id
	point_marker = marker_name
	if quest == null:
		return
	quest.connect(&"conversation_started", _on_started)
	quest.connect(&"dialogue_line_started", _on_line)
	quest.connect(&"dialogue_text_rushed", _on_rushed)
	quest.connect(&"conversation_ended", _on_ended)


func performer(who: StringName) -> DialoguePerformer:
	return _cast.get(who)


func _on_started(id: StringName) -> void:
	_clear()
	var other := (quest.get(&"actors") as Dictionary).get(id) as Node3D
	var hero := quest.get(&"ekbert") as Node3D
	if other == null or hero == null:
		return
	var options := {}
	if not point_marker.is_empty() and quest.has_method(&"marker"):
		var mark := quest.call(&"marker", point_marker) as Node3D
		if mark != null:
			var at := mark.global_position + Vector3.UP * 1.2
			options["points"] = {"forest": at, "field": at}
	_add(id, other, hero, options)
	_add(&"ekbert", hero, other, {})


func _add(who: StringName, character: Node3D, partner: Node3D, options: Dictionary) -> void:
	var p := DialoguePerformer.new()
	add_child(p)
	p.setup(character, partner, String(who), options)
	_cast[who] = p


func _on_line(who: StringName, conversation: StringName, entry: int, text: String, chars_per_sec: float) -> void:
	var data := DialoguePerformer.entry_of(quest_id, String(conversation), entry)
	for id: StringName in _cast:
		if id == who:
			(_cast[id] as DialoguePerformer).say(text, chars_per_sec, data)
		else:
			(_cast[id] as DialoguePerformer).listen(data.get("listener", {}))


func _on_rushed() -> void:
	for p: DialoguePerformer in _cast.values():
		p.finish_line()


func _on_ended(_id: StringName, _skipped: bool) -> void:
	_clear()


func _clear() -> void:
	for p: DialoguePerformer in _cast.values():
		p.end()
		p.queue_free()
	_cast.clear()
