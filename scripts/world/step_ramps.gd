class_name StepRamps
extends RefCounted

## Niewidoczne rampy przy progach, na których kapsuła gracza (promień 0,36 m) staje: sama wchodzi tylko na ok. 10 cm.
## Dane: data/world/step_ramps.json — próg w układzie węzła `wezel`, więc rampa jedzie razem z budowlą.
## Sama kolizja, bez siatki: wygląd schodów i progów bez zmian. Schody zamku mają pochylnie w swoich zderzeniach.

const DATA_PATH := "res://data/world/step_ramps.json"
## Szczyt pochylni leży tuż przed krawędzią i odrobinę nad nią, inaczej kapsuła zahacza o kant progu i staje.
const CREST: float = 0.16
const LIP: float = 0.012
const DEPTH: float = 0.5      # o ile bryła schodzi pod niższą stronę (nierówny teren)


static func load_ramps() -> Array:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	return (d as Dictionary).get("rampy", []) if d is Dictionary else []


## Wierzchołki klina w układzie węzła: `edge` = środek krawędzi progu na górze, `up` = kierunek wchodzenia (poziomy).
static func wedge(r: Dictionary) -> PackedVector3Array:
	var e := Vector3(r["edge"][0], r["edge"][1], r["edge"][2])
	var up := Vector3(r["up"][0], 0.0, r["up"][1]).normalized()
	var side := Vector3(-up.z, 0.0, up.x) * float(r["width"]) * 0.5
	var foot := e - up * (float(r["run"]) + CREST) - Vector3.UP * float(r["height"])
	e += Vector3.UP * LIP
	var top := e + up * 0.12
	e -= up * CREST
	var low := Vector3(0.0, foot.y - DEPTH, 0.0)
	var out := PackedVector3Array()
	for s: Vector3 in [-side, side]:
		out.append(foot + s)
		out.append(e + s)
		out.append(top + s)
		out.append(Vector3(foot.x + s.x, low.y, foot.z + s.z))
		out.append(Vector3(top.x + s.x, low.y, top.z + s.z))
	return out


## Zwraca liczbę postawionych ramp. Węzły, których w scenie nie ma, są pomijane (zamek może zostać usunięty).
static func build(world: Node3D) -> int:
	var n := 0
	for r: Dictionary in load_ramps():
		var host := world.get_node_or_null(NodePath(String(r["wezel"]))) as Node3D
		if host == null:
			continue
		var body := StaticBody3D.new()
		body.name = "RampaProg_%s" % String(r["nazwa"])
		body.collision_layer = 1
		body.collision_mask = 0
		var cs := CollisionShape3D.new()
		var shape := ConvexPolygonShape3D.new()
		shape.points = wedge(r)
		cs.shape = shape
		body.add_child(cs)
		host.add_child(body)
		body.global_transform = host.global_transform.orthonormalized()  # wymiary w metrach także pod przeskalowanym węzłem
		n += 1
	return n
