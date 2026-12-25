extends RefCounted

## Zasięgi widoczności drobnicy na world_map, nakładane w grze (bez zapisu do world_map.tscn). Siatki poza zasięgiem
## zanikają płynnie i nie rzucają cieni. Punkty orientacyjne (klasztor, wiatrak, most, skały, urwiska, budynki,
## drzewa) nie są na liście i nie są nigdy chowane. Używane przez preload (bez class_name).
## Drzewa i krzewy nie zanikają: mają trzy poziomy szczegółów (veg_lod.gd, decyzja użytkownika).
## TODO(blocker: B181): płoty 60 m — ze zboczy widać dalej, więc mogą zanikać w oddali; do decyzji.

const VegLod := preload("res://scripts/world/veg_lod.gd")
const MARGIN: float = 10.0
## Ścieżka węzła (od korzenia świata) -> wzorzec nazwy dzieci -> koniec zasięgu [m].
const RULES: Array = [
	["Gospodarstwo/Ploty", "*", 60.0],
	["Gospodarstwo/PlotyPol", "*", 60.0],
	["Gospodarstwo/Mury", "*", 80.0],
	["Gospodarstwo/Budynki/Zagroda", "plot_*", 60.0],
	["Gospodarstwo/Budynki/Zagroda", "stog", 90.0],
	["Gospodarstwo/Budynki/Zagroda", "taczka", 55.0],
	["Gospodarstwo/Budynki/Cmentarz", "krata_*", 55.0],
	["Gospodarstwo/Budynki/Cmentarz", "nagrobek_*", 55.0],
	["Gospodarstwo/Sprzety", "cart_*", 60.0],
	["Gospodarstwo/Sprzety", "plough_*", 55.0],
	["Gospodarstwo/Sprzety", "wheelbarrow_*", 55.0],
	["Gospodarstwo/Sprzety", "haystack_*", 90.0],
	["Gospodarstwo/Sprzety", "sheaf_*", 55.0],
	["Gospodarstwo/Sprzety", "scarecrow_*", 80.0],
	["Las/Kloda", "*", 70.0],
	["Las/Kamienie", "*", 55.0],
	["Rivers", "Trzciny_*", 60.0],
]


static func apply(world: Node) -> int:
	var count := 0
	for rule: Array in RULES:
		var parent := world.get_node_or_null(String(rule[0]))
		if parent == null:
			continue
		for child: Node in parent.get_children():
			if String(child.name).match(String(rule[1])):
				count += set_range(child, float(rule[2]))
	VegLod.apply(world as Node3D)
	return count


static func set_range(node: Node, range_end: float) -> int:
	var list: Array[Node] = node.find_children("*", "GeometryInstance3D", true, false)
	if node is GeometryInstance3D:
		list.append(node)
	for n: Node in list:
		var g := n as GeometryInstance3D
		g.visibility_range_end = range_end
		g.visibility_range_end_margin = MARGIN
		g.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	return list.size()
