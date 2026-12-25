@tool
class_name EnemyGroup
extends Node3D

## Grupa przeciwników (węzeł LOK_<Nazwa>): dzieci to markery EnemyMarker, opcjonalnie punkty trasy
## Marker3D PATROL_<n> i wyzwalacz Area3D (Obóz, Jaskinia, Fala) z kulą CollisionShape3D.
## Szablony:
## - Patrol: idzie po punktach PATROL_n;
## - Oboz: pojawia się, gdy gracz wejdzie w wyzwalacz; poza wartownikiem (pierwszy marker) śpi;
## - Straz: stoi na posterunku;
## - Jaskinia: pojawia się po wejściu w wyzwalacz i nie wychodzi poza jego promień (ludzie i potwory);
## - Samotnik: jeden przeciwnik czekający w miejscu;
## - Fala: po wejściu w wyzwalacz fale wg EnemyMarker.wave (następna po pokonaniu poprzedniej); tylko areny.

const TRIGGER_TEMPLATES: Array[String] = ["Oboz", "Jaskinia", "Fala"]
const PATROL_PREFIX := "PATROL_"

@export_enum("Patrol", "Oboz", "Straz", "Jaskinia", "Samotnik", "Fala") var template: String = "Straz"
## Poziom grupy; członkowie mają poziom grupy ±1, w paśmie lokacji.
@export_range(5, 10) var level: int = 5
@export_range(5, 10) var level_min: int = 5
@export_range(5, 10) var level_max: int = 6


func markers() -> Array[EnemyMarker]:
	var out: Array[EnemyMarker] = []
	for c in get_children():
		if c is EnemyMarker:
			out.append(c)
	return out


## Punkty trasy w kolejności numerów PATROL_n.
func patrol_nodes() -> Array[Marker3D]:
	var out: Array[Marker3D] = []
	for c in get_children():
		if c is Marker3D and String(c.name).begins_with(PATROL_PREFIX):
			out.append(c)
	out.sort_custom(func(a: Marker3D, b: Marker3D) -> bool: return String(a.name).trim_prefix(PATROL_PREFIX).to_int() < String(b.name).trim_prefix(PATROL_PREFIX).to_int())
	return out


func trigger() -> Area3D:
	for c in get_children():
		if c is Area3D:
			return c
	return null


func trigger_radius() -> float:
	var area := trigger()
	if area == null:
		return 0.0
	for c in area.get_children():
		if c is CollisionShape3D and (c as CollisionShape3D).shape is SphereShape3D:
			return ((c as CollisionShape3D).shape as SphereShape3D).radius
	return 0.0


## Transformacja względem korzenia sceny (działa także dla sceny poza drzewem).
static func scene_transform(n: Node3D) -> Transform3D:
	var xf := n.transform
	var p := n.get_parent()
	while p is Node3D:
		xf = (p as Node3D).transform * xf
		p = p.get_parent()
	return xf
