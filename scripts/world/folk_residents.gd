@tool
class_name FolkResidents
extends MonasteryResidents

## Nowi mieszkańcy z data/npc_villagers.json ("folk"), węzeł NowiMieszkancy: stanowiska NpcMarker jak u
## mieszkańców klasztoru plus podpis z imieniem nad głową. Bez „F - Rozmawiaj”: te postacie nie mają dialogów.
## Poza `active_distance` od kamery postać jest ukryta i nieanimowana (logika z MonasteryResidents).

var name_tags: Array[NameTag] = []


func _ready() -> void:
	super()
	if Engine.is_editor_hint():
		return
	for m in markers():
		var tag := NameTag.new()
		add_child(tag)
		tag.follow(actor_of(String(m.name)), String(NpcAppearance.config(m.villager).get("name", m.villager)))
		name_tags.append(tag)
