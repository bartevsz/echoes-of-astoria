class_name DialoguePerformer
extends Node

## Postać w rozmowie: usta z tekstu, mruganie, miny, spojrzenie, oddech i gesty. Jedna instancja na postać.
##   setup(postać, rozmówca, charakter, opcje) — podmienia twarz na dialogową i przejmuje klip postawy,
##   say(tekst, znaki_na_s, wpis) — mówi kwestię (wpis: entry_of()), finish_line() — zamyka usta od razu,
##   listen(wpis) — słucha, end() — przywraca siatkę, materiały, klip i szkielet.
## charakter: klucz z data/dialogue/dialogue_gestures.json → characters ("garbata", "aleksandr", "ekbert").

const GESTURES_PATH := "res://data/dialogue/dialogue_gestures.json"
const FACES_PATH := "res://data/dialogue/faces.json"
const PERFORMANCE_PATH := "res://data/dialogue/performance_%s.json"
const NPC_LAYERS := "res://data/materials/npc_layers.json"
const PLAYER_SKIN := ["M_Player_Skin", "M_Player_Face", "M_Player_Head", "M_Skin_Player"]
const VISEMES: Array[StringName] = [&"A", &"E", &"O", &"MBP", &"FV", &"SZ"]
const MOODS: Array[StringName] = [&"sad", &"smile", &"brow_up", &"brow_down"]
const MOUTH_RATE: float = 19.0
const EYE_HEIGHT := Vector3(0.0, 0.13, 0.09)

static var _files: Dictionary = {}

var character: Node3D = null
var partner: Node3D = null
var skeleton: Skeleton3D = null
var body: DialogueBodyModifier = null
var speaking: bool = false

var _cfg: Dictionary = {}
var _library: Dictionary = {}
var _faces: Array[Dictionary] = []  # {"node", "mesh", "overrides", "face"}
var _anim: AnimationPlayer = null
var _anim_before: Dictionary = {}
var _poses_before: Array = []
var _points: Dictionary = {}
var _rng := RandomNumberGenerator.new()

var _time: float = 0.0  # czas wypowiedzi (gesty)
var _mouth_time: float = 0.0  # czas bieżącej strony (usta)
var _turn: int = 0  # skrót bieżącego wpisu i roli
var _line: Array[Dictionary] = []
var _cues: Array = []
var _face_goal: Dictionary = {}
var _weights: Dictionary = {}
var _gesture: Dictionary = {}
var _gesture_time: float = 0.0
var _rest_pose: Dictionary = {}
var _blink_in: float = 1.5
var _blink: float = -1.0
var _glance_in: float = 2.0
var _glance := Vector3.ZERO
var _glance_left: float = 0.0
var _nods: Array[float] = []
var _nod: float = -1.0


static func _json(path: String) -> Dictionary:
	if not _files.has(path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		_files[path] = parsed if parsed is Dictionary else {}
	return _files[path]


## Numer wypowiedzi w data/quests (dialogs[rozmowa]), do której należy strona `text` z DialogueRunner; -1 = brak.
static func entry_index(entries: Array, text: String) -> int:
	for i in entries.size():
		if DialogueRunner.prose((entries[i] as Dictionary).get("lines", [])).contains(text):
			return i
	return -1


## Wpis wykonania kwestii z data/dialogue/performance_<zadanie>.json.
static func entry_of(quest: String, conversation: String, index: int) -> Dictionary:
	var talk: Dictionary = _json(PERFORMANCE_PATH % quest).get(conversation, {})
	return talk.get(str(index), {})


## Buduje twarz dialogową zawczasu (np. przy ściemnieniu przed rozmową), żeby setup() był natychmiastowy.
static func prewarm(who: Node3D, kind: String, face: String = "") -> void:
	var p := DialoguePerformer.new()
	p.character = who
	p._dress_face(face if not face.is_empty() else p._default_face(kind))
	p._undress_face()
	p.character = null
	p.free()


func _default_face(kind: String) -> String:
	return String({"garbata": "jagna", "aleksandr": "jarek"}.get(kind, kind))


## options: {"face": id z faces.json, "points": {nazwa: Vector3 w świecie}, "seed": int}.
func setup(who: Node3D, other: Node3D, kind: String, options: Dictionary = {}) -> void:
	end()
	character = who
	partner = other
	_points = options.get("points", {})
	_library = _json(GESTURES_PATH)
	_cfg = (_library.get("characters", {}) as Dictionary).get(kind, {})
	if _cfg.is_empty():
		push_error("DialoguePerformer: nieznany charakter %s" % kind)
		return
	_rng.seed = int(options.get("seed", hash(kind)))
	var found := who.find_children("*", "Skeleton3D", true, false)
	if found.is_empty():
		push_error("DialoguePerformer: %s bez szkieletu" % who.name)
		return
	skeleton = found[0] as Skeleton3D
	_dress_face(String(options.get("face", _default_face(kind))))
	_take_animation()
	body = DialogueBodyModifier.new()
	body.name = "DialogueBody"
	skeleton.add_child(body)
	body.setup(skeleton)
	body.hunch = float(_cfg.get("hunch", 0.0))
	body.breath_scale = float(_cfg.get("breath", 1.0))
	body.stoop = float(_cfg.get("stoop", 0.0))
	_rest_pose = _cfg.get("rest", {})
	_blink_in = _rng.randf_range(0.6, 2.5)
	_time = 0.0
	listen({})
	_apply(0.0)


## Mówi kwestię: usta z tekstu w tempie odsłaniania, miny i gesty z wpisu.
func say(text: String, chars_per_sec: float = 45.0, entry: Dictionary = {}) -> void:
	_line = DialogueVisemes.timeline(text, chars_per_sec)
	speaking = not _line.is_empty()
	_mouth_time = 0.0
	_start(entry, true)


## Zamyka usta (płynnie) — np. po prawym przycisku myszy.
func finish_line() -> void:
	_line.clear()
	speaking = false


func listen(entry: Dictionary = {}) -> void:
	finish_line()
	_start(entry, false)


## Kolejna strona tej samej wypowiedzi (ten sam wpis i rola) nie zaczyna gestów od nowa.
func _start(entry: Dictionary, talking: bool) -> void:
	var turn := hash([talking, entry])
	if turn == _turn and not entry.is_empty():
		return
	_turn = turn
	_time = 0.0
	_nods.clear()
	_face_goal = entry.get("face", {})
	_cues = (entry.get("cues", []) as Array).duplicate()
	_gesture = {}


func end() -> void:
	if body != null and is_instance_valid(body):
		body.active = false
		if body.get_parent() != null:
			body.get_parent().remove_child(body)
		body.free()
	body = null
	_undress_face()
	# Klip przywracany tylko, gdy nikt po nas go nie zmienił (zadanie mogło już wznowić zajęcie postaci).
	if _anim != null and is_instance_valid(_anim) and not _anim_before.is_empty() and String(_anim.current_animation) == _base_clip():
		var clip := String(_anim_before["clip"])
		if clip.is_empty():
			_anim.stop()
		else:
			_anim.play(clip, 0.0, float(_anim_before["speed"]))
			_anim.seek(float(_anim_before["at"]), true)
			if not bool(_anim_before["playing"]):
				_anim.pause()
	_anim = null
	_anim_before = {}
	if skeleton != null and is_instance_valid(skeleton):
		for i in _poses_before.size():
			var t: Transform3D = _poses_before[i]
			skeleton.set_bone_pose(i, t)
	_poses_before.clear()
	skeleton = null
	character = null
	partner = null
	speaking = false
	_line.clear()
	_cues.clear()
	_weights.clear()
	_turn = 0


func _exit_tree() -> void:
	end()


# --- twarz ----------------------------------------------------------------------------------------------------------

func _dress_face(face_id: String) -> void:
	var spec: Dictionary = _json(FACES_PATH).get(face_id, {})
	var layers: Array = _json(NPC_LAYERS).get("layers", [])
	for n: Node in character.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		var mesh := mi.mesh as ArrayMesh
		if mesh == null or mi.skin == null:
			continue
		var head := _head_bind(mi.skin)
		if head < 0:
			continue
		# Skóra: w strojach mieszkańców warstwa M_Skin_/M_Face_ w UV2.y, u gracza materiał skóry.
		var slots: Array[String] = []
		for s in mesh.get_surface_count():
			var mat := mesh.surface_get_material(s)
			slots.append(mat.resource_name if mat != null else "")
		var is_skin := func(s: int, layer: Vector2) -> bool:
			if PLAYER_SKIN.has(slots[s]):
				return true
			if slots[s] != "M_NpcOutfit":
				return false
			var i := int(layer.y + 0.5)
			var label := String((layers[i] as Dictionary)["name"]) if i < layers.size() else ""
			return label.begins_with("M_Skin_") or label.begins_with("M_Face_")
		if not _has_face(mesh, slots, is_skin):
			continue
		var made := DialogueFaceRig.build(mesh, is_skin, spec, head, "%d/%s" % [mesh.get_instance_id(), face_id])
		if made == null:
			continue
		var overrides: Array = []
		for s in mesh.get_surface_count():
			overrides.append(mi.get_surface_override_material(s))
		_faces.append({"node": mi, "mesh": mesh, "overrides": overrides, "face": made})
		mi.mesh = made
		for s in overrides.size():
			mi.set_surface_override_material(s, overrides[s])


func _undress_face() -> void:
	for f: Dictionary in _faces:
		if not is_instance_valid(f["node"]):
			continue
		var mi := f["node"] as MeshInstance3D
		for s in mi.get_surface_override_material_count():
			mi.set_surface_override_material(s, null)
		mi.mesh = f["mesh"]
		var overrides: Array = f["overrides"]
		for s in overrides.size():
			mi.set_surface_override_material(s, overrides[s])
	_faces.clear()


static func _head_bind(skin: Skin) -> int:
	for i in skin.get_bind_count():
		if String(skin.get_bind_name(i)) in ["Head", "DEF-head"]:
			return i
	return -1


static func _has_face(mesh: ArrayMesh, slots: Array[String], is_skin: Callable) -> bool:
	for s in mesh.get_surface_count():
		if not PLAYER_SKIN.has(slots[s]) and slots[s] != "M_NpcOutfit":
			continue
		var a := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var uv2: PackedVector2Array = a[Mesh.ARRAY_TEX_UV2] if a[Mesh.ARRAY_TEX_UV2] != null else PackedVector2Array()
		for i in verts.size():
			var p := verts[i]
			if p.z > 0.05 and absf(p.x) < 0.02 and absf(p.y - DialogueFaceRig.MOUTH_Y) < 0.01 \
					and bool(is_skin.call(s, uv2[i] if not uv2.is_empty() else Vector2.ZERO)):
				return true
	return false


## Bieżąca waga miny (testy).
func weight(shape: StringName) -> float:
	return float(_weights.get(shape, 0.0))


func face_nodes() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for f: Dictionary in _faces:
		# Postać mogła już zniknąć (Ekbert po rozmowie).
		if is_instance_valid(f["node"]):
			out.append(f["node"])
	return out


# --- postawa --------------------------------------------------------------------------------------------------------

func _take_animation() -> void:
	var found := character.find_children("*", "AnimationPlayer", true, false)
	_anim = found[0] as AnimationPlayer if not found.is_empty() else null
	_poses_before.clear()
	for i in skeleton.get_bone_count():
		_poses_before.append(skeleton.get_bone_pose(i))
	if _anim == null:
		return
	var clip := String(_anim.current_animation)
	if clip.is_empty():
		clip = String(_anim.assigned_animation)
	_anim_before = {"clip": clip, "at": _anim.current_animation_position if _anim.is_playing() else 0.0,
			"speed": _anim.get_playing_speed() if _anim.is_playing() else 1.0, "playing": _anim.is_playing()}
	_play_base()


func _base_clip() -> String:
	var clip := String(_cfg.get("base", "Idle"))
	return clip if _anim.has_animation(clip) else "Idle"


func _play_base() -> void:
	_anim.play(_base_clip(), 0.35, 0.85)


func _pose_of(keys: Array, upto: int) -> Dictionary:
	var merged := _rest_pose.duplicate()
	for i in upto + 1:
		merged.merge(keys[i] as Dictionary, true)
	return merged


static func _vec(v: Variant) -> Vector3:
	var a := v as Array
	return Vector3(float(a[0]), float(a[1]), float(a[2]))


func _hand(name_: String) -> Dictionary:
	var h: Dictionary = (_library.get("hands", {}) as Dictionary).get(name_, {})
	return {"p": _vec(h["p"]), "dir": _vec(h["dir"]), "palm": _vec(h["palm"]), "pole": _vec(h["pole"]),
			# Wskazujący bez własnej wartości zgina się jak reszta. Liczba, nie znacznik -1: poza jest
			# interpolowana i przejście przez zero przerzucało palec (a z nim dłoń przy twarzy) w jednej klatce.
			"curl": float(h["curl"]), "index": _index_curl(h),
			"thumb": float(h.get("thumb", 16.0)), "face": float(h.get("face", 0.0)),
			"straight": float(h.get("straight", 0.0))}


static func _index_curl(h: Dictionary) -> float:
	var own := float(h.get("index", -1.0))
	return own if own >= 0.0 else float(h["curl"]) * 0.92


## Wskazanie: ramię i dłoń obrócone w stronę celu w świecie (tylko po stronie ręki i przed siebie).
func _aim(hand: Dictionary, mirror: float, point: String) -> void:
	if not _points.has(point):
		return
	var local := skeleton.global_transform.affine_inverse() * (_points[point] as Vector3)
	var shoulder := Vector3(0.18 * mirror, 1.44, 0.04)
	var d := local - shoulder
	var yaw := clampf(atan2(d.x, d.z) * mirror, deg_to_rad(-5.0), deg_to_rad(100.0))
	var flat := Vector3(sin(yaw), 0.0, cos(yaw))
	var p := Vector3(0.18, 1.44, 0.04) + flat * 0.47 + Vector3(0.0, -0.17, 0.0)
	hand["p"] = p
	hand["dir"] = (flat + Vector3(0.0, 0.05, 0.0)).normalized()


func _update_pose() -> void:
	while not _cues.is_empty() and _time >= float((_cues[0] as Array)[0]):
		var cue: Array = _cues.pop_front()
		_gesture = (_library.get("gestures", {}) as Dictionary).get(String(cue[1]), {})
		_gesture_time = float(cue[0])
		if _gesture.is_empty():
			push_warning("DialoguePerformer: brak gestu %s" % cue[1])
		for at: float in _gesture.get("nod", []):
			_nods.append(_gesture_time + at)
	var pose := _rest_pose
	var point := ""
	if not _gesture.is_empty():
		var keys: Array = _gesture["keys"]
		var local := _time - _gesture_time
		var last := 0
		for i in keys.size():
			if local >= float((keys[i] as Dictionary)["t"]):
				last = i
		if local <= float((keys[-1] as Dictionary)["t"]) + float(_gesture.get("hold", 1.0)):
			pose = _pose_of(keys, last)
			point = String(_gesture.get("point", ""))
	var right := _hand(String(pose["R"]))
	if not point.is_empty():
		_aim(right, -1.0, point)
	body.target = {"L": _hand(String(pose["L"])), "R": right, "lean": _vec(pose["lean"]),
			"shrug": float(pose.get("shrug", 0.0))}
	var head := _vec(pose.get("head", [0, 0, 0]))
	# Zerknięcia: na chwilę głowa i oczy w bok, potem wracają na rozmówcę.
	var away := local_look_away()
	# Głowa idzie tylko część drogi (resztę robią oczy), żeby twarz nie odwracała się od kadru trzy czwarte.
	head += _glance * Vector3(1.0, 0.6, 1.0) if _glance_left > 0.0 else Vector3.ZERO
	head.x += away * 6.0
	head.y += away * (-9.0)  # więcej skrętu plus głowa z gestu zwracały twarz prawie na wprost kamery
	if _nod >= 0.0:
		head.x += sin(clampf(_nod / 0.5, 0.0, 1.0) * PI) * 9.0
	if speaking:
		head.x += sin(_time * 6.1) * 1.1 + sin(_time * 2.3) * 0.8
		head.y += sin(_time * 1.7) * 1.6
	body.head_offset = head
	body.look_at_point = _partner_eyes()


## 1 — trwa odwrócenie wzroku z gestu (np. spojrzenie w ziemię przy przygnębieniu), 0 — nie.
func local_look_away() -> float:
	if _gesture.is_empty() or not _gesture.has("look_away"):
		return 0.0
	var local := _time - _gesture_time
	return 1.0 if local > 0.25 and local < 0.25 + float(_gesture["look_away"]) else 0.0


func _partner_eyes() -> Vector3:
	if partner == null or not is_instance_valid(partner):
		return Vector3.INF
	var found := partner.find_children("*", "Skeleton3D", true, false)
	if found.is_empty():
		return partner.global_position + Vector3.UP * 1.6
	var sk := found[0] as Skeleton3D
	var other := sk.get_node_or_null("DialogueBody") as DialogueBodyModifier
	if other != null and other.eyes_at.is_finite():
		return other.eyes_at
	var i := sk.find_bone("Head")
	if i < 0:
		return partner.global_position + Vector3.UP * 1.6
	return sk.global_transform * (sk.get_bone_global_pose(i).origin + EYE_HEIGHT)


# --- klatka ---------------------------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	advance(delta)


## Jedna klatka przedstawienia (testy i rendery wołają z krokiem stałym po set_process(false)).
func advance(delta: float) -> void:
	if body == null or character == null or not is_instance_valid(character):
		return
	_time += delta
	_mouth_time += delta
	# Ktoś z zewnątrz mógł przełączyć klip (np. "gadanie" w zadaniu): w rozmowie gra spokojna podstawa.
	if _anim != null and (not _anim.is_playing() or String(_anim.current_animation) != _base_clip()):
		_play_base()
	_blink_in -= delta
	if _blink_in <= 0.0 and _blink < 0.0:
		_blink = 0.0
		_blink_in = _rng.randf_range(2.0, 6.0)
	if _blink >= 0.0:
		_blink += delta
		if _blink > 0.19:
			_blink = -1.0
	_glance_in -= delta
	_glance_left -= delta
	if _glance_in <= 0.0:
		_glance_in = _rng.randf_range(2.2, 4.8)
		_glance_left = _rng.randf_range(0.35, 0.9)
		_glance = Vector3(_rng.randf_range(-2.0, 5.0), _rng.randf_range(-9.0, 9.0), 0.0)
	if not speaking:
		if _nods.is_empty() and _nod < 0.0 and _rng.randf() < delta * 0.16:
			_nod = 0.0
	if not _nods.is_empty() and _time >= _nods[0]:
		_nods.pop_front()
		_nod = 0.0
	if _nod >= 0.0:
		_nod += delta
		if _nod > 0.5:
			_nod = -1.0
	_update_pose()
	_apply(delta)


func _apply(delta: float) -> void:
	var viseme := DialogueVisemes.REST
	var strength := 0.0
	if speaking:
		for step in _line:
			if float(step["t"]) > _mouth_time:
				break
			viseme = step["v"]
			strength = float(step["w"])
		if _mouth_time >= DialogueVisemes.duration(_line):
			speaking = false
	var k := 1.0 - exp(-delta * MOUTH_RATE)
	for v in VISEMES:
		_weights[v] = lerpf(weight(v), strength if v == viseme else 0.0, k)
	var slow := 1.0 - exp(-delta * 5.0) if delta > 0.0 else 1.0
	for m in MOODS:
		var goal := float(_face_goal.get(String(m), 0.0))
		if m == &"brow_up" and _nod >= 0.0:
			goal = minf(1.0, goal + 0.3)
		_weights[m] = lerpf(weight(m), goal, slow)
	_weights[&"blink"] = 0.0 if _blink < 0.0 else clampf(sin(_blink / 0.19 * PI) * 1.35, 0.0, 1.0)
	var eyes := _glance.y / 9.0 if _glance_left > 0.0 else 0.0
	_weights[&"look_l"] = lerpf(weight(&"look_l"), maxf(eyes, 0.0), k)
	_weights[&"look_r"] = lerpf(weight(&"look_r"), maxf(-eyes, 0.0), k)
	for f: Dictionary in _faces:
		if not is_instance_valid(f["node"]):
			continue
		var mi := f["node"] as MeshInstance3D
		for i in DialogueFaceRig.SHAPES.size():
			mi.set_blend_shape_value(i, weight(DialogueFaceRig.SHAPES[i]))
