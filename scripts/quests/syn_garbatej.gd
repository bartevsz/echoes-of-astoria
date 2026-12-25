class_name QuestSynGarbatej
extends Node3D

## Zadanie „Zaginiony syn Garbatej” (scenes/world/quests/syn_garbatej.tscn, dziecko WorldMapWorld; wszystkie
## węzły na współrzędnych świata). Tekst i liczby: data/quests/syn_garbatej.json. Postęp to znaczniki w QuestLog,
## więc zadanie nie blokuje się przy dowolnej kolejności (bez Garbatej i Aleksandra). Stan żyje w sesji — gra
## nie ma zapisu.

signal conversation_started(id: StringName)
signal conversation_ended(id: StringName, skipped: bool)
## Miejsca dla mimiki i gestów rozmów: start kwestii (mówca, rozmowa, numer kwestii w danych, tekst na ekranie,
## znaki/s), cały tekst widoczny, dokończenie prawym przyciskiem, koniec rozmowy.
signal dialogue_line_started(who: StringName, conversation_id: StringName, entry: int, text: String, chars_per_sec: float)
signal dialogue_text_revealed()
signal dialogue_text_rushed()
signal dialogue_ended(conversation_id: StringName, skipped: bool)

const ID := &"syn_garbatej"
const DATA_PATH := "res://data/quests/syn_garbatej.json"
const DialogueBox := preload("res://scripts/ui/dialogue_box.gd")
const QuestTracker := preload("res://scripts/ui/quest_tracker.gd")
const DialogueCameraScript := preload("res://scripts/world/dialogue_camera.gd")
const QuestWolves := preload("res://scripts/quests/quest_wolves.gd")
const BODY_SHADER: Shader = preload("res://shaders/fpp_viewmodel_body.gdshader")
const CORPSE_MODEL := "res://assets/models/quests/szczatki_mysliwego.glb"
const INTERACT_DOT := 0.45
const WORLD_MASK: int = 1
## Zasięg próbek gruntu pod ciałem [m].
const CORPSE_REACH: float = 0.8
const REQUIRED_KEYS := ["title", "speakers", "dialogs", "partners", "objectives", "prompts", "radii", "camera"]

enum Phase { IDLE, TO_DARK, TALK, FROM_TALK, FROM_DARK }

var data: Dictionary = {}
var quests: QuestLog = QuestLog.new()
var runner: DialogueRunner = DialogueRunner.new()
var box: DialogueBox = null
var tracker: QuestTracker = null
var camera: DialogueCameraScript = null
var wolves: QuestWolves = null
var world: WorldMapWorld = null
var player: PlayerController = null
## Rozmówcy: istniejący mieszkańcy mapy (data → partners); brak węzła = brak rozmowy.
var actors: Dictionary = {}  # StringName -> MonasteryNpc
var phase: Phase = Phase.IDLE
var conversation: StringName = &""
var ekbert: CharacterAnimator = null
var prompt_target: StringName = &""

var _partner: StringName = &""
var _skipped: bool = false
var _fade: float = 0.0
var _god_before: bool = false
var _hidden: Array[Node] = []
var _partner_yaw: float = 0.0
var _partner_yaw_goal: float = 0.0
var _eye_bones: Dictionary = {}  # węzeł postaci -> [Skeleton3D, indeks kości Head]
var name_tags: Array[NameTag] = []
var _ui_blocked: bool = false
var _unblock_frames: int = 0


func _ready() -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	data = parsed if parsed is Dictionary else {}
	if not REQUIRED_KEYS.all(func(k: String) -> bool: return data.has(k)) or get_node_or_null("Cialo") == null or get_node_or_null("Wilki_stanowiska") == null:
		push_error("QuestSynGarbatej: niepełne dane %s albo scena zadania — zadanie wyłączone" % DATA_PATH)
		process_mode = Node.PROCESS_MODE_DISABLED
		return
	box = DialogueBox.new()
	add_child(box)
	box.advance_requested.connect(advance)
	box.skip_requested.connect(skip)
	tracker = QuestTracker.new()
	add_child(tracker)
	camera = DialogueCameraScript.new()
	camera.cfg = data["camera"]
	add_child(camera)
	runner.line_started.connect(_on_line)
	box.revealed.connect(dialogue_text_revealed.emit)
	box.rushed.connect(dialogue_text_rushed.emit)
	box.chars_per_sec = float((data["camera"] as Dictionary).get("text_cps", 45.0))
	runner.finished.connect(_on_dialogue_finished)
	quests.flag_set.connect(func(_q: StringName, _f: StringName) -> void: _refresh_goal())
	quests.quest_started.connect(func(_q: StringName) -> void: _refresh_goal())
	_build_props()
	add_child(DialogueDirector.new(self, "syn_garbatej", "Cialo"))  # twarze, usta i gesty w rozmowach


func radius(key: String) -> float:
	return float((data["radii"] as Dictionary)[key])


func marker(path: String) -> Node3D:
	return get_node_or_null(path) as Node3D


# --- budowa ---------------------------------------------------------------------------------------------------------

func _find_partners() -> void:
	var paths: Dictionary = data["partners"]
	for id: String in paths:
		var m := world.get_node_or_null(String(paths[id])) as NpcMarker
		var residents := m.get_parent() as MonasteryResidents if m != null else null
		var actor: MonasteryNpc = residents.actor_of(String(m.name)) if residents != null else null
		if actor == null:
			push_warning("QuestSynGarbatej: brak mieszkańca %s na mapie — bez tej rozmowy" % paths[id])
		else:
			actors[StringName(id)] = actor
			var tag := NameTag.new()
			add_child(tag)
			tag.follow(actor, String((data["speakers"] as Dictionary).get(id, id)))
			name_tags.append(tag)


## Siatki twarzy powstają raz (ok. 0,7 s na postać, potem z pamięci): przy wczytaniu świata, żeby rozmowa nie
## zacięła gry. Postać Ekberta do tego jest chwilowa.
func _prewarm_faces() -> void:
	for id: StringName in actors:
		DialoguePerformer.prewarm(actors[id], String(id))
	var hero := _make_ekbert()
	DialoguePerformer.prewarm(hero, "ekbert")
	_strip_materials(hero)
	hero.free()


## Kopie materiałów trzyma tylko siatka postaci. Przy zwalnianiu węzła silnik porzuca je wcześniej niż
## instancję w rendererze, stąd błędy "material is null" — dlatego najpierw zdejmujemy je z siatek.
static func _strip_materials(hero: Node3D) -> void:
	for n: Node in hero.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		for s in mi.get_surface_override_material_count():
			mi.set_surface_override_material(s, null)


## Ciało i plama są płaskie: leżą w płaszczyźnie gruntu (4 próbki wokół), obrót wokół Y z markera zostaje.
func _lay_on_ground(at: Node3D) -> void:
	var p := at.global_position
	var h := func(dx: float, dz: float) -> float: return world.enemies.ground_height(p.x + dx, p.z + dz)
	var west: float = h.call(-CORPSE_REACH, 0.0)
	var east: float = h.call(CORPSE_REACH, 0.0)
	var north: float = h.call(0.0, -CORPSE_REACH)
	var south: float = h.call(0.0, CORPSE_REACH)
	var normal := Vector3(west - east, 2.0 * CORPSE_REACH, north - south).normalized()
	at.global_basis = Basis(Quaternion(Vector3.UP, normal)) * at.global_basis
	at.global_position.y = (float(h.call(0.0, 0.0)) * 2.0 + (west + east + north + south) * 0.5) * 0.25


func _build_props() -> void:
	var cover := get_node_or_null("Oslona")
	if cover != null:
		BuildingMaterials.apply_to(cover)  # modele wioski mają tylko sloty M_*
	var at := marker("Cialo")
	if ResourceLoader.exists(CORPSE_MODEL):
		var corpse := (load(CORPSE_MODEL) as PackedScene).instantiate() as Node3D
		at.add_child(corpse)
		# Smuga skrócona tak, żeby nie wychodziła za niewidzialną ścianę świata (ciało bez zmian).
		var trail := corpse.find_child("Slady*", true, false) as Node3D
		if trail != null:
			var k := float(data.get("trail_scale", 1.0))
			trail.scale *= Vector3(k, 1.0, k)
	else:
		push_warning("QuestSynGarbatej: brak modelu %s" % CORPSE_MODEL)


func _bind_world() -> bool:
	world = get_parent() as WorldMapWorld
	if world == null or world.player == null or world.wildlife == null:
		return false
	player = world.player
	player.interact_requested.connect(interact)
	_find_partners()
	_prewarm_faces()
	_lay_on_ground(marker("Cialo"))
	wolves = QuestWolves.new()
	add_child(wolves)
	wolves.spawn_radius = radius("wolves_spawn")
	wolves.attack_radius = radius("wolves_attack")
	var spots: Array[Node3D] = []
	for n: Node in get_node("Wilki_stanowiska").get_children():
		spots.append(n as Node3D)
	wolves.setup(world.wildlife, player, spots, marker("Cialo").global_position)
	wolves.fight_started.connect(_on_fight_started)
	return true


# --- postęp ---------------------------------------------------------------------------------------------------------

func has_flag(flag: StringName) -> bool:
	return quests.has(ID, flag)


## Klucz bieżącego celu (data → objectives); "" = zadanie nierozpoczęte. Po znalezieniu ciała zadanie zostaje
## w toku (TODO(blocker: B273): dalszy ciąg).
func objective() -> String:
	if not quests.is_started(ID):
		return ""
	if has_flag(&"body"):
		return "w_toku"
	if has_flag(&"wolves_down"):
		return "cialo"
	if has_flag(&"body_seen") or has_flag(&"fight"):
		return "wilki"
	if has_flag(&"aleksandr"):
		return "chata"
	return "aleksandr"


func _refresh_goal() -> void:
	var key := objective()
	var goal := String((data["objectives"] as Dictionary).get(key, ""))
	if key == "wilki" and wolves != null:
		goal += " (%d/%d)" % [wolves.killed(), wolves.spots.size()]
	tracker.set_goal(String(data["title"]), goal)


func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## Tylko odnotowuje w dzienniku to, co gracz sam zobaczył i zrobił — bez tekstów i zdarzeń.
func _progress() -> void:
	if player.is_dead:
		return
	var corpse := marker("Cialo").global_position
	if not has_flag(&"body_seen") and not has_flag(&"body") and _flat(player.global_position, corpse) < radius("body_seen") and _sees(corpse + Vector3.UP * 0.5):
		quests.start(ID)
		quests.mark(ID, &"body_seen")
	if not has_flag(&"wolves_down") and has_flag(&"fight") and wolves.is_clear(radius("wolves_clear")):
		quests.mark(ID, &"wolves_down")
	if objective() == "wilki":
		_refresh_goal()


func _on_fight_started() -> void:
	quests.start(ID)
	quests.mark(ID, &"fight")


# --- interakcja -----------------------------------------------------------------------------------------------------

func _eye() -> Vector3:
	if player.fpp_camera != null and player.fpp_camera.camera != null:
		return player.fpp_camera.camera.global_position
	return player.global_position + Vector3(0.0, 1.56, 0.0)


func _look() -> Vector3:
	if player.fpp_camera != null and player.fpp_camera.camera != null:
		return -player.fpp_camera.camera.global_basis.z
	return -player.global_basis.z


func _sees(at: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(_eye(), at, WORLD_MASK, [player.get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return hit.is_empty() or (hit["position"] as Vector3).distance_to(at) < 0.35


## Cel klawisza F: &"garbata", &"aleksandr", &"body" albo "". Po znalezieniu ciała rozmowy nie mają tekstu
## (TODO(blocker: B274)).
func find_target() -> StringName:
	if player == null or player.is_dead or phase != Phase.IDLE or CombatInput.is_ui_blocked() or player.is_seated():
		return &""
	if world.wildlife.harvest_target != null:
		return &""
	var found: Array = []
	for id: StringName in [&"garbata", &"aleksandr"]:
		if actors.has(id) and not has_flag(id) and not has_flag(&"body"):
			found.append([id, (actors[id] as Node3D).global_position + Vector3.UP * 1.45, radius("talk")])
	if not has_flag(&"body") and wolves != null and wolves.is_clear(radius("wolves_clear")):
		found.append([&"body", marker("Cialo").global_position + Vector3.UP * 0.3, radius("body")])
	var eye := _eye()
	var look := _look()
	var best := &""
	var best_dot := INTERACT_DOT
	for c: Array in found:
		var at: Vector3 = c[1]
		if _flat(player.global_position, at) > float(c[2]) or absf(at.y - player.global_position.y - 0.8) > 1.6:
			continue
		var d := (at - eye).normalized().dot(look)
		if d > best_dot and _sees(at):
			best = c[0]
			best_dot = d
	return best


func interact() -> void:
	var target := find_target()
	if target == &"body":
		quests.start(ID)
		quests.mark(ID, &"body")
	elif target != &"":
		start_conversation(target)


# --- rozmowa --------------------------------------------------------------------------------------------------------

func is_talking() -> bool:
	return phase != Phase.IDLE


func start_conversation(id: StringName) -> bool:
	if phase != Phase.IDLE or player == null or player.is_dead or not actors.has(id):
		return false
	conversation = id
	_partner = id
	_skipped = false
	phase = Phase.TO_DARK
	_fade = 0.0
	CombatInput.push_ui_block()
	_ui_blocked = true
	box.capturing = true
	_god_before = player.god_mode
	_protect()
	tracker.set_prompt("")
	_stop_partner()
	_show_tags(false)
	return true


## Rozmówca staje w spokojnej postawie i obraca się do gracza; po rozmowie wraca do zajęcia.
func _stop_partner() -> void:
	var npc := actors[_partner] as MonasteryNpc
	_partner_yaw = npc.rotation.y
	_partner_yaw_goal = _yaw_to(npc, player.global_position)
	npc.begin_talk()


func _resume_partner() -> void:
	var npc := actors[_partner] as MonasteryNpc
	npc.rotation.y = _partner_yaw
	npc.end_talk()


static func _yaw_to(npc: Node3D, at: Vector3) -> float:
	var to := at - npc.global_position
	var parent := npc.get_parent() as Node3D
	return atan2(to.x, to.z) - (parent.global_rotation.y if parent != null else 0.0)


## Miejsce Ekberta przed rozmówcą: spośród wolnych (ściana, inne postacie) to, które daje najlepsze kadry
## (niezasłonięte, bez obcych w połowie kadru, z tłem rozmowy), możliwie od strony gracza.
func _stand_spot(npc: Node3D, others: Array[Node3D]) -> Vector3:
	var at := npc.global_position
	var away := player.global_position - at
	away.y = 0.0
	var dist := clampf(away.length(), 1.25, 1.8)
	away = away.normalized() if away.length() > 0.1 else npc.global_basis.z
	var eye_height := _eyes_of(npc, true).y - at.y
	var landmark := _landmark()
	var space := get_world_3d().direct_space_state
	var best := at + away * dist
	best.y = player.global_position.y
	var best_score := -INF
	for turn: float in [0.0, 25.0, -25.0, 50.0, -50.0, 80.0, -80.0, 110.0, -110.0, 140.0, -140.0]:
		var dir := away.rotated(Vector3.UP, deg_to_rad(turn))
		var pos := at + dir * dist
		var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP, pos + Vector3.UP, WORLD_MASK, [player.get_rid()])
		if not space.intersect_ray(q).is_empty() or not others.all(func(o: Node3D) -> bool: return _flat(o.global_position, pos) > 0.75):
			continue
		pos.y = world.enemies.ground_height(pos.x, pos.z)
		var mine := at + Vector3.UP * eye_height + dir * 0.09
		var score := float(camera.evaluate(mine, pos + Vector3.UP * 1.62, landmark)["score"]) - absf(turn) * 0.15
		if score > best_score:
			best_score = score
			best = pos
	return best


func _show_tags(on: bool) -> void:
	for tag in name_tags:
		tag.suppressed = not on


func advance() -> void:
	if phase == Phase.TALK:
		runner.advance()


func skip() -> void:
	if phase == Phase.TO_DARK or phase == Phase.TALK:
		_skipped = true
		if phase == Phase.TALK:
			runner.skip()


func _protect() -> void:
	player.god_mode = true
	player.grant_brief_invulnerability(1.0)


func _enter_scene() -> void:
	var interface: Array[Node] = [tracker, player.body_animator]
	for n: Node in world.find_children("*", "CanvasLayer", true, false):
		if not is_ancestor_of(n):
			# HUD, podpowiedzi i liczniki świata nie należą do kadru. Także dzieci: niektóre warstwy
			# (napisy wrogów) same przywracają sobie widoczność co klatkę.
			interface.append(n)
			interface.append_array(n.get_children().filter(func(c: Node) -> bool: return c is CanvasItem))
	for n in interface:
		if n != null and bool(n.get("visible")):
			n.set("visible", false)
			_hidden.append(n)
	var other := actors[_partner] as MonasteryNpc
	var others: Array[Node3D] = []
	for n: Node in world.find_children("*", "Node3D", true, false):
		if n is NpcActor and n != other and (n as Node3D).is_visible_in_tree():
			others.append(n as Node3D)
	var blockers: Array[Node3D] = others.duplicate()
	blockers.append_array(world.wildlife.active)  # zwierzęta, w tym wilki
	blockers.append_array(world.enemies.find_children("*", "CharacterBody3D", true, false))
	camera.blockers = blockers
	camera.exclude = [player.get_rid()]
	camera.ground = world.enemies.ground_height
	camera.window_top = box.top_fraction()
	ekbert = _make_ekbert()
	var pos := _stand_spot(other, others)
	ekbert.global_position = pos
	var away := pos - other.global_position
	ekbert.rotation.y = atan2(away.x, away.z)  # postać patrzy w −Z
	_partner_yaw_goal = _yaw_to(other, pos)
	other.rotation.y = _partner_yaw_goal
	camera.faces = {&"ekbert": _face_of.bind(ekbert, false), _partner: _face_of.bind(other, true)}
	camera.actors = {&"ekbert": ekbert, _partner: other}
	camera.eyes = {&"ekbert": _eyes_of.bind(ekbert, false), _partner: _eyes_of.bind(other, true)}
	var env := world.get_node_or_null("WorldEnvironment") as WorldEnvironment
	camera.begin(env.camera_attributes if env != null else null, _partner, &"ekbert", _landmark())
	camera.light_characters([other, ekbert])


func _make_ekbert() -> CharacterAnimator:
	var a := CharacterAnimator.new()
	a.name = "Ekbert"
	a.hide_head_before_camera = false
	add_child(a)
	var copies := {}
	for n: Node in a.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		# Materiały gracza mają ściśniętą głębię dla FPP; w ujęciu zwykła (inaczej ostrość byłaby fałszywa).
		for s in mi.mesh.get_surface_count():
			var src := mi.get_active_material(s) as ShaderMaterial
			if src == null or src.shader != BODY_SHADER:
				continue
			if not copies.has(src):
				var m := src.duplicate() as ShaderMaterial
				m.set_shader_parameter("z_scale", 1.0)
				copies[src] = m
			mi.set_surface_override_material(s, copies[src])
	a.anim_player.play(a.resolve_locomotion_clip("idle"))
	a.anim_player.advance(0.1)  # poza od pierwszej klatki (kadr liczony od oczu)
	return a


## Punkt tła rozmowy z danych (np. studnia za Garbatą); INF, gdy rozmówca go nie ma.
func _landmark() -> Vector3:
	var paths: Dictionary = data.get("landmarks", {})
	var mark := world.get_node_or_null(String(paths.get(String(_partner), "-"))) as Node3D
	return mark.global_position + Vector3.UP * 1.2 if mark != null else Vector3.INF


## Poziomy kierunek twarzy: przód postaci (klipy rozmowy trzymają głowę w osi ciała z dokładnością do ~2°).
func _face_of(node: Node3D, plus_z: bool) -> Vector3:
	var forward := node.global_basis.z if plus_z else -node.global_basis.z
	return Vector3(forward.x, 0.0, forward.z).normalized()


## Oczy w świecie z kości głowy (gdy jej brak: wysokość oczu nad stopami).
func _eyes_of(node: Node3D, plus_z: bool) -> Vector3:
	if node == null or not is_instance_valid(node):
		return Vector3.ZERO
	var forward := node.global_basis.z if plus_z else -node.global_basis.z
	if not _eye_bones.has(node):
		var skels := node.find_children("*", "Skeleton3D", true, false)
		var found := skels[0] as Skeleton3D if not skels.is_empty() else null
		_eye_bones[node] = [found, found.find_bone("Head") if found != null else -1]
	var skel := _eye_bones[node][0] as Skeleton3D
	var idx: int = _eye_bones[node][1]
	if skel != null and idx >= 0:
		var head := skel.global_transform * skel.get_bone_global_pose(idx)
		return head.origin + Vector3.UP * 0.07 + forward.normalized() * 0.09
	return node.global_position + Vector3.UP * 1.6


func _on_line(who: StringName, text: String, index: int) -> void:
	var other := &"ekbert" if who != &"ekbert" else _partner
	# Ten sam mówca na kolejnej stronie: kadr stoi (poza zejściem z ujęcia otwierającego).
	if who != camera.speaker or camera.shot_kind == &"ots":
		camera.frame(who, other, index == 0)
	box.show_line(String((data["speakers"] as Dictionary)[String(who)]), text)
	var shown := text.replace("[i]", "").replace("[/i]", "")
	dialogue_line_started.emit(who, conversation, runner.entry_of(index), shown, box.chars_per_sec)
	var npc := actors[_partner] as MonasteryNpc
	npc.play_loop("Idle_Talking" if who == _partner else "Idle")


func _on_dialogue_finished(skipped: bool) -> void:
	_skipped = _skipped or skipped
	phase = Phase.FROM_TALK
	box.hide_line()
	dialogue_ended.emit(conversation, _skipped)


func _start_dialogue() -> void:
	phase = Phase.TALK
	var entries: Array = (data["dialogs"] as Dictionary)[String(_partner)]
	runner.start(entries, box.fits)
	if _skipped:
		runner.skip()


func _leave_scene() -> void:
	camera.end()
	if ekbert != null:
		ekbert.queue_free()
		ekbert = null
	_resume_partner()
	for n in _hidden:
		if is_instance_valid(n):
			n.set("visible", true)
	_hidden.clear()


func _release_controls() -> void:
	player.god_mode = _god_before
	box.capturing = false
	if _ui_blocked:
		_ui_blocked = false
		CombatInput.pop_ui_block()


func _complete() -> void:
	quests.start(ID)
	quests.mark(ID, _partner)
	conversation_ended.emit(conversation, _skipped)


func _tick_conversation(delta: float) -> void:
	_protect()
	var step := delta / maxf(float((data["camera"] as Dictionary).get("fade_sec", 0.3)), 0.01)
	match phase:
		Phase.TO_DARK:
			_fade = minf(1.0, _fade + step)
			if _fade >= 1.0:
				_enter_scene()
				conversation_started.emit(conversation)
				_start_dialogue()
		Phase.TALK:
			_fade = maxf(0.0, _fade - step)
		Phase.FROM_TALK:
			_fade = minf(1.0, _fade + step)
			if _fade >= 1.0:
				_leave_scene()
				_unblock_frames = 2
				phase = Phase.FROM_DARK
		Phase.FROM_DARK:
			_fade = maxf(0.0, _fade - step)
			# Przycisk użyty w rozmowie musi być puszczony, zanim gracz odzyska sterowanie (bez przypadkowego ciosu).
			if Input.is_action_pressed("attack_light") or Input.is_action_pressed("attack_heavy") or Input.is_action_pressed("blok"):
				_unblock_frames = 2
			elif _unblock_frames > 0:
				_unblock_frames -= 1
			elif _fade <= 0.0:
				phase = Phase.IDLE
				_release_controls()
				_show_tags(true)
				_complete()
	box.fade.modulate.a = _fade


func _process(delta: float) -> void:
	if player == null:
		return
	if phase == Phase.TO_DARK:
		var npc := actors[_partner] as MonasteryNpc
		npc.rotation.y = lerp_angle(npc.rotation.y, _partner_yaw_goal, 1.0 - exp(-12.0 * delta))
	if phase != Phase.IDLE:
		_tick_conversation(delta)


func _physics_process(_delta: float) -> void:
	if player == null:
		if not _bind_world():
			return
	if not is_instance_valid(player):
		player = null
		return
	if phase != Phase.IDLE:
		return
	_progress()
	prompt_target = find_target()
	var key := "" if prompt_target == &"" else ("body" if prompt_target == &"body" else "talk")
	tracker.set_prompt("" if key.is_empty() else String((data["prompts"] as Dictionary)[key]))


func _exit_tree() -> void:
	# Scena usunięta w trakcie rozmowy nie może zostawić gracza zablokowanego.
	if phase != Phase.IDLE and is_instance_valid(player):
		if ekbert != null:
			_strip_materials(ekbert)  # zginie razem z zadaniem
			_leave_scene()  # HUD, ciało gracza, kamera i rozmówca jak przed rozmową
		elif actors.has(_partner) and is_instance_valid(actors[_partner]):
			_resume_partner()
		phase = Phase.IDLE
		_release_controls()
		_show_tags(true)
