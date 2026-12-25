@tool
class_name EnemyMarker
extends Marker3D

## Marker pojedynczego przeciwnika na mapie (węzeł ENEMY_<Klasa>_<nr> pod LOK_<Nazwa> w węźle Wrogowie).
## Kierunek -Z markera = kierunek patrzenia na posterunku. Edytowany ręcznie przez użytkownika w edytorze;
## po zmianach: przycisk "export_json" na węźle Wrogowie (EnemySpawns).
## Podgląd w edytorze (kapsuła i podpis) to węzły wewnętrzne, nie są zapisywane w scenie.

## Klasa → [strój (data/ai_enemies.json -> appearances), broń domyślna, dozwolone bronie, kolor podglądu].
const CLASSES := {
	"Bandyta": ["bandit", "crossbow", ["crossbow", "sword_1h"], Color(0.95, 0.6, 0.15)],
	"Lotr": ["rogue", "dagger", ["dagger"], Color(0.6, 0.3, 0.9)],
	"Zbir": ["thug", "axe", ["axe", "sword_2h"], Color(0.85, 0.15, 0.12)],
	"Ghul": ["", "", [], Color(0.55, 0.65, 0.35)],
	"Topielec": ["", "", [], Color(0.2, 0.6, 0.7)],
	"Wezoludz": ["", "", [], Color(0.25, 0.7, 0.35)],
}
## Klasy-potwory → gatunek w data/monsters.json (ArenaMonster). Bez broni; pole weapon zostaje "auto".
const MONSTERS := {"Ghul": &"ghul", "Topielec": &"topielec", "Wezoludz": &"wezoludz"}
const PREVIEW := "PodgladEdytora"

@export_enum("Bandyta", "Lotr", "Zbir", "Ghul", "Topielec", "Wezoludz") var enemy_class: String = "Bandyta":
	set(v):
		enemy_class = v
		_refresh_preview()
@export_range(5, 10) var level: int = 5:
	set(v):
		level = v
		_refresh_preview()
## "auto" = broń domyślna klasy.
@export_enum("auto", "crossbow", "sword_1h", "dagger", "axe", "sword_2h") var weapon: String = "auto":
	set(v):
		weapon = v
		update_configuration_warnings()
## "grupa" = szablon węzła LOK_.
@export_enum("grupa", "Patrol", "Oboz", "Straz", "Jaskinia", "Samotnik", "Fala") var template: String = "grupa"
## Numer fali (tylko szablon Fala).
@export_range(1, 10) var wave: int = 1


func _ready() -> void:
	if Engine.is_editor_hint():
		_refresh_preview()


## Gatunek potwora albo &"" (człowiek).
func monster_kind() -> StringName:
	return MONSTERS.get(enemy_class, &"")


## Broń, z którą pojawia się przeciwnik (potwory: &""); broń spoza klasy (inny strój) zastępuje domyślna.
func resolved_weapon() -> StringName:
	var c: Array = CLASSES.get(enemy_class, CLASSES["Bandyta"])
	return StringName(weapon if weapon in (c[2] as Array) else String(c[1]))


func _get_configuration_warnings() -> PackedStringArray:
	var out := PackedStringArray()
	var c: Array = CLASSES.get(enemy_class, CLASSES["Bandyta"])
	if weapon != "auto" and not weapon in (c[2] as Array):
		out.append("Broń %s nie pasuje do klasy %s (dozwolone: %s)." % [weapon, enemy_class, ", ".join(PackedStringArray(c[2]))])
	return out


func _refresh_preview() -> void:
	if not Engine.is_editor_hint() or not is_inside_tree():
		return
	for n in get_children(true):
		if n.name.begins_with(PREVIEW):
			remove_child(n)
			n.queue_free()
	var color: Color = (CLASSES.get(enemy_class, CLASSES["Bandyta"]) as Array)[3]
	var body := MeshInstance3D.new()
	body.name = PREVIEW
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.42
	capsule.height = 1.75
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(color, 0.55)
	capsule.material = mat
	body.mesh = capsule
	body.position = Vector3(0.0, 0.875, 0.0)
	add_child(body, false, Node.INTERNAL_MODE_BACK)
	var label := Label3D.new()
	label.name = PREVIEW + "Opis"
	label.text = "%s %d" % [enemy_class, level]
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.pixel_size = 0.01
	label.modulate = color
	label.position = Vector3(0.0, 2.15, 0.0)
	add_child(label, false, Node.INTERNAL_MODE_BACK)
	update_configuration_warnings()
