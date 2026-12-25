@tool
class_name NpcMarker
extends Node3D

## Stanowisko mieszkańca w scenie (dziecko węzła Mieszkancy): pozycja to stopy, oś +Z to przód postaci.
## Dzieci Marker3D (WP_*) to kolejne punkty spaceru. W edytorze pokazuje podgląd stroju (poza spoczynkowa,
## nie zapisuje się do sceny); w grze postać tworzy MonasteryResidents.

const RIG_PATH := "res://assets/models/character_rig_clips.glb"

## Klucz z data/npc_villagers.json (twarz z konceptu).
@export var villager: String = "":
	set(v):
		villager = v
		_refresh_preview()
@export var variant: int = 0:
	set(v):
		variant = v
		_refresh_preview()
@export var behavior: NpcActor.Behavior = NpcActor.Behavior.TALK
## Klipy w pętli (puste = domyślne klipy zachowania z NpcActor).
@export var clips: PackedStringArray = PackedStringArray()
## Nazwa siedziska SEAT_* (tylko siedzący): gracz nie może go wtedy zająć.
@export var seat: String = ""

var _preview: Node3D = null


func _ready() -> void:
	_refresh_preview()


func waypoints() -> Array[Node3D]:
	var out: Array[Node3D] = []
	for c in get_children():
		if c is Marker3D:
			out.append(c as Node3D)
	return out


func _refresh_preview() -> void:
	if not Engine.is_editor_hint() or not is_inside_tree() or villager.is_empty():
		return
	if _preview != null:
		_preview.queue_free()
	_preview = (load(RIG_PATH) as PackedScene).instantiate() as Node3D
	add_child(_preview, false, Node.INTERNAL_MODE_BACK)  # bez właściciela: nie trafia do world_map.tscn
	NpcAppearance.dress(_preview, villager, variant)
