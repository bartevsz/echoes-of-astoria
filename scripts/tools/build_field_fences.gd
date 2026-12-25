extends SceneTree

## Dopisuje do world_map.tscn płoty wokół pól: węzeł Gospodarstwo/PlotyPol z danych data/world/field_fences.json.
## Reszty sceny nie rusza (użytkownik ustawia obiekty ręcznie w edytorze), więc można je uruchomić na scenie po ręcznych
## zmianach. Końce każdego odcinka stoją na bieżącej wysokości Terrain3D, zagłębione o SINK_M; słupki modelu sięgają
## 0,65 m w ziemię. Uruchomienie zastępuje tylko własny węzeł, a w Zagrodzie osadza na gruncie płoty zakopane przez
## późniejszą zmianę terenu.
## godot --headless --path . -s res://scripts/tools/build_field_fences.gd [-- <plik docelowy .tscn>]

const SCENE := "res://scenes/world/world_map.tscn"
const DATA := "res://data/world/field_fences.json"
const FENCE := "res://assets/models/farm/fence.glb"
const PARENT := "Gospodarstwo"
const GROUP := "PlotyPol"
const YARD := "Gospodarstwo/Budynki/Zagroda"
const SINK_M: float = 0.1
const MODEL_LENGTH_M: float = 2.0
const POST_M: float = 0.95            # słupek od środka odcinka
const POST_MIN_SINK_M: float = 0.04
const RESEAT_ABOVE_M: float = 0.15

var _h: Object = null


func _initialize() -> void:
	var probe := (load(SCENE) as PackedScene).instantiate() as Node3D
	root.add_child(probe)
	for i in 3:
		await physics_frame
	_h = probe.get_node("Terrain/Terrain3D").get("data")
	var scene := (ResourceLoader.load(SCENE, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_MAIN) as Node3D
	var data := JSON.parse_string(FileAccess.get_file_as_string(DATA)) as Dictionary
	var parent := scene.get_node(PARENT) as Node3D
	var old := parent.get_node_or_null(GROUP)
	if old != null:
		parent.remove_child(old)
		old.free()
	var group := _add(parent, Node3D.new(), scene, GROUP)
	var model := load(FENCE) as PackedScene
	var count := 0
	for field: Dictionary in data["fields"]:
		var base := "Pole_%02d_%s" % [int(field["plot"]), field["kind"]]
		var name := base
		var n := 2
		while group.has_node(name):
			name = "%s_%d" % [base, n]
			n += 1
		var holder := _add(group, Node3D.new(), scene, name)
		for s: Array in field["segments"]:
			var fence := _add(holder, model.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE), scene, "plot_%d" % holder.get_child_count())
			fence.transform = _seat(Vector2(s[0], s[1]), Vector2(s[2], s[3]))
			count += 1
	var reseated := _reseat(scene)
	var packed := PackedScene.new()
	var err := packed.pack(scene)
	var args := OS.get_cmdline_user_args()
	var target: String = args[0] if not args.is_empty() else SCENE
	if err == OK:
		err = ResourceSaver.save(packed, target)
	print("płoty pól: %d odcinków, %d pól; osadzone w Zagrodzie: %d; zapis %s: %s" % [count, group.get_child_count(), reseated, target, error_string(err)])
	scene.free()
	probe.free()
	quit(0 if err == OK else 1)


func _add(parent: Node, node: Node, owner_root: Node, node_name: String) -> Node3D:
	node.name = node_name
	parent.add_child(node)
	node.owner = owner_root
	return node as Node3D


func _ground(p: Vector2) -> Vector3:
	return Vector3(p.x, float(_h.call("get_height", Vector3(p.x, 0.0, p.y))), p.y)


## Odcinek od a do b: oś X wzdłuż zbocza, długość dopasowana, słupki na końcach zagłębione.
func _seat(a: Vector2, b: Vector2) -> Transform3D:
	var pa := _ground(a)
	var pb := _ground(b)
	var x := (pb - pa).normalized()
	var z := x.cross(Vector3.UP).normalized()
	var basis := Basis(x * (pa.distance_to(pb) / MODEL_LENGTH_M), z.cross(x).normalized(), z)
	var seat := Transform3D(basis, (pa + pb) * 0.5 - Vector3(0.0, SINK_M, 0.0))
	# Uskok przy samym końcu: cały odcinek niżej, żeby podstawa żadnego słupka nie wystawała nad ziemię.
	var above := 0.0
	for side: float in [-POST_M, POST_M]:
		var foot := seat * Vector3(side, 0.0, 0.0)
		above = maxf(above, foot.y + POST_MIN_SINK_M - _ground(Vector2(foot.x, foot.z)).y)
	seat.origin.y -= above
	return seat


func _reseat(scene: Node3D) -> int:
	var yard := scene.get_node(YARD) as Node3D
	var frame := Transform3D.IDENTITY
	var up: Node = yard
	while up is Node3D:
		frame = (up as Node3D).transform * frame
		up = up.get_parent()
	var count := 0
	for child: Node in yard.get_children():
		if child.scene_file_path != FENCE:
			continue
		var t := frame * (child as Node3D).transform
		var a := t * Vector3(-MODEL_LENGTH_M * 0.5, 0.0, 0.0)
		var b := t * Vector3(MODEL_LENGTH_M * 0.5, 0.0, 0.0)
		var off := maxf(absf(a.y - _ground(Vector2(a.x, a.z)).y), absf(b.y - _ground(Vector2(b.x, b.z)).y))
		if off <= RESEAT_ABOVE_M:
			continue
		(child as Node3D).transform = frame.affine_inverse() * _seat(Vector2(a.x, a.z), Vector2(b.x, b.z))
		count += 1
	return count
