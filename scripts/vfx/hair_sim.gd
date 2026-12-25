class_name HairSim
extends Node

## Ruch włosów postaci: z bliska siatka z wagami bujania (HairMesh, wygląd jak dziś) i sprężyna zaczepiona
## w głowie, z daleka dzisiejsza siatka i nic do liczenia. Kolizje liczy shader (i constrain()).
## Modele nie mają kości włosów, więc SpringBoneSimulator3D nie ma czego napędzać.
## Wpięcie: HairSim.attach(body, id) po ubraniu postaci. Bez alokacji w _process.

const STIFFNESS := 9.0
const DAMPING := 0.28
const STEP := 1.0 / 90.0
const TELEPORT_M := 0.8
const HEAD_BONE := "Head" ## nazwy po retargecie na profil humanoida
const CHEST_BONE := "Chest"
## Zasięg ograniczenia: włos w tej odległości od głowy/tułowia nie może się do nich zbliżyć bardziej niż w spoczynku.
const KEEP_RADIUS := 0.6

var sway := Vector3.ZERO ## przesunięcie końców włosów w świecie (m)
var sway_vel := Vector3.ZERO
var max_sway := 0.05
var near := false
var dead := false

var _body: MeshInstance3D = null
var _skeleton: Skeleton3D = null
var _plain: Mesh = null
var _hairy: ArrayMesh = null
var _head := -1
var _chest := -1
var _near_m := 25.0
var _prev_pos := Vector3.ZERO
var _prev_vel := Vector3.ZERO
var _has_prev := false
var _still := 0.0


## Dokłada symulację włosów do ubranego stroju; null, gdy jakość = off, edytor albo postać bez włosów w danych.
static func attach(body: MeshInstance3D, id: String) -> HairSim:
	if Engine.is_editor_hint() or body == null or FurCoat.quality() == "off":
		return null
	var cfg: Dictionary = FurCoat.data().get("hair", {})
	var names: Array = (cfg.get("villagers", {}) as Dictionary).get(id, [])
	var skeleton := body.get_parent() as Skeleton3D
	if names.is_empty() or skeleton == null:
		return null
	var tones: Array[Color] = []
	for tone_name: String in names:
		tones.append(Color(String((cfg.get("palette", {}) as Dictionary).get(tone_name, "#000000"))))
	var folk := NpcAppearance.is_folk(id)
	var layer := NpcAppearance.folk_layer_of("M_EnemyCloth") if folk else NpcAppearance.layer_of("M_EnemyCloth")
	var hairy := HairMesh.with_sway(body.mesh as ArrayMesh, body.skin, tones, layer)
	if hairy == null:
		return null
	var sim := HairSim.new()
	sim.name = "HairSim"
	sim._body = body
	sim._skeleton = skeleton
	sim._plain = body.mesh
	sim._hairy = hairy
	sim._head = skeleton.find_bone(HEAD_BONE)
	sim._chest = skeleton.find_bone(CHEST_BONE)
	sim._near_m = float(cfg.get("near_m", 25.0))
	sim.max_sway = float(cfg.get("max_sway_m", 0.05))
	body.add_child(sim)
	sim.set_near(true)
	return sim


## Ta sama reguła co keep_out() w hair_sway.gdshaderinc: włos nie zbliża się do osi głowy/tułowia bardziej
## niż w spoczynku (w granicach promienia).
static func constrain(rest: Vector3, moved: Vector3, a: Vector3, b: Vector3, radius: float) -> Vector3:
	var ab := b - a
	var len2 := maxf(ab.length_squared(), 0.000001)
	var c0 := a + ab * clampf((rest - a).dot(ab) / len2, 0.0, 1.0)
	var c1 := a + ab * clampf((moved - a).dot(ab) / len2, 0.0, 1.0)
	var limit := minf(rest.distance_to(c0), radius)
	var d := moved.distance_to(c1)
	if d < limit and d > 0.00001:
		return c1 + (moved - c1) * (limit / d)
	return moved


## Przełącza siatkę tylko wtedy, gdy ciało nosi jedną z naszych (głowa rozmowy podmienia ją na własną).
func set_near(value: bool) -> void:
	near = value
	if _body.mesh == _plain or _body.mesh == _hairy:
		var want: Mesh = _hairy if value else _plain
		if _body.mesh != want:
			_body.mesh = want
	if not value:
		_has_prev = false


func _process(delta: float) -> void:
	if _body == null or delta <= 0.0 or not _body.is_visible_in_tree():
		_has_prev = false
		return
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		var d2 := cam.global_position.distance_squared_to(_body.global_position)
		var limit := _near_m + (1.0 if near else -1.0)
		set_near(d2 < limit * limit)
	if not near or _head < 0:
		return
	var head_pose := _skeleton.get_bone_global_pose(_head).origin
	simulate(_skeleton.global_transform * head_pose, delta)
	var into_mesh := _body.global_transform.basis.orthonormalized().transposed()
	_body.set_instance_shader_parameter(&"hair_sway", into_mesh * sway)
	var centre := head_pose + Vector3(0.0, 0.09, 0.0)
	_body.set_instance_shader_parameter(&"hair_head", Vector4(centre.x, centre.y, centre.z, KEEP_RADIUS))
	if _chest >= 0:
		var chest := _skeleton.get_bone_global_pose(_chest).origin
		_body.set_instance_shader_parameter(&"hair_torso", Vector4(chest.x, chest.y, chest.z, KEEP_RADIUS))
		_body.set_instance_shader_parameter(&"hair_neck", head_pose)


## Krok sprężyny dla punktu zaczepienia w świecie; wydzielony dla testów.
func simulate(anchor: Vector3, delta: float) -> void:
	delta = minf(delta, 0.1)
	if not _has_prev or anchor.distance_squared_to(_prev_pos) > TELEPORT_M * TELEPORT_M:
		_has_prev = true
		_prev_pos = anchor
		_prev_vel = Vector3.ZERO
		sway = Vector3.ZERO
		sway_vel = Vector3.ZERO
		return
	var vel := (anchor - _prev_pos) / delta
	var dv := (vel - _prev_vel).limit_length(2.0)
	_prev_pos = anchor
	_prev_vel = vel
	_still = _still + delta if dead else 0.0
	if _still > 2.5:
		sway = Vector3.ZERO
		sway_vel = Vector3.ZERO
		return
	sway_vel -= dv * 0.35
	var target := (-vel * 0.015).limit_length(max_sway)
	var damping := 1.0 if dead else DAMPING
	var left := delta
	while left > 0.0001:
		var h := minf(left, STEP)
		left -= h
		sway_vel += ((target - sway) * STIFFNESS * STIFFNESS - sway_vel * 2.0 * damping * STIFFNESS) * h
		sway += sway_vel * h
	if sway.length_squared() > max_sway * max_sway:
		sway = sway.limit_length(max_sway)
		sway_vel *= 0.5
