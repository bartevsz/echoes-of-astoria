class_name MonsterWezoludz
extends ArenaMonster

## Wężolud: człowiek od pasa w górę, niżej 2,9 m ogona pełznącego po ziemi. Model i klipy szkieletowe:
## assets/models/monsters/wezoludz.glb z assets/blender/generate_wezoludz.py (dane: data/monsters.json -> wezoludz,
## TODO(blocker: B252)).
##
## Animacja: AnimationPlayer prowadzony ręcznie z _animate() (stały krok fizyki, płynne przejścia między klipami),
## a na wynik klipu nakładane są kolejno: skręt bioder w stronę ruchu, ogon ciągnięty po śladzie z wysokością z gruntu
## i odsuwany od ścian, spojrzenie na gracza, zwężenie i pochylenie w ciasnym przejściu, wstrząs po trafieniu.
## Fala pełzania w klipach walk/run/back stoi względem ziemi przy prędkości z `clips`, więc tempo klipu = prędkość ruchu.
##
## Walka: krąży wokół gracza w odstępie, doskakuje do ciosu i odpełza (po chybieniu zawsze, po trafieniu zwykle):
##  - claws  „Szpony”: dwa ukośne cięcia, prawą i lewą ręką;
##  - bite   „Rzut z ukąszeniem”: ciało składa się w S i całe rzuca w przód; kierunek zamyka się przed skokiem;
##  - sweep  „Bicie ogonem”: obrót o 360°; trafia prawdziwy ogon, można go przeskoczyć albo wyjść poza zasięg.

const TAIL_COUNT := 14
const TAIL_PREFIX := "Tail"
## Ogon ciągnięty po śladzie zaczyna się za drugim członem (wcześniej prowadzą biodra).
const DRAG_FROM := 2
const LAST_LEN := 0.136
## TODO(blocker: B253): ogon modelu ma ok. 1,9 m (kształt użytkownika), więc na czas bicia ciało dosuwa się do ofiary;
## odległość i prędkość doskoku są własne.
const SWEEP_CLOSE := 1.2
const SWEEP_STEP_FROM := 0.6
const SWEEP_STEP_SPEED := 3.2
const SIDE_REACH := 1.3
## Klipy broni (assets/blender/wezoludz_walka.py) i podwójny miecz (wezoludz_bron.py).
const CLIPS_FILE := "res://data/wezoludz_walka.json"
const SWORD := "res://assets/models/monsters/wezoludz_miecz.glb"
## Środek miecza względem nadgarstka prawej ręki w spoczynku [m] (oś chwytu dłoni i HOLD_R z wezoludz_walka.py).
const SWORD_AT := Vector3(-0.035, -0.225, 0.09)
## Miecz niesiony na plecach: środek broni i kierunek przedniego ostrza w przestrzeni modelu w spoczynku.
const BACK_AT := Vector3(0.0, 1.45, 0.33)
const BACK_AXIS := Vector3(0.55, 0.835, 0.0)
## Klipy, w których lewa dłoń chwyta rękojeść: nazwa -> [od, do] w sekundach klipu.
const TWO_HANDS := {&"miecz_ciezki": [0.3, 2.2], &"miecz_kombo": [0.3, 2.7]}
const BLADE_ATTACKS: Array[StringName] = [&"miecz_lekki", &"miecz_ciezki", &"miecz_kombo"]
const HISS := "res://assets/audio/telegraph/voice/hiss_1.wav"
const SFX := {
	&"claw": "res://assets/audio/telegraph/swish_mid.wav",
	&"tail": "res://assets/audio/telegraph/swish_heavy.wav",
	&"scrape": "res://assets/audio/telegraph/leather_scrape.wav",
}

## Chłodna poświata na krawędziach sylwetki: czarna skóra zostaje czytelna w lochu. Liczby: kind_cfg.rim, eye_glow.
const RIM_CODE := """shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, shadows_disabled;
uniform vec3 tint : source_color = vec3(0.42, 0.52, 0.66);
uniform float strength = 0.25;
void fragment() {
	ALBEDO = tint * strength * pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.5);
}
"""

## Materiały z poświatą wspólne dla wszystkich wężoludzi: materiał z GLB -> kopia.
static var _skins: Dictionary = {}

## Największy kąt do gracza, przy którym wolno zacząć atak.
const START_ANGLE := deg_to_rad(37.0)
## Gracz dalej niż tyle od przodu ciała w trakcie ataku: cios i tak by nie sięgnął, więc atak się urywa i potwór
## się obraca, zamiast dograć klip w pustkę plecami do gracza. TODO(blocker: B253): liczba własna.
const ABORT_ANGLE := deg_to_rad(65.0)
## Talia i tułów wyprzedzają obrót ciała w stronę gracza: od LEAD_DEAD, najwyżej o LEAD_MAX.
const LEAD_DEAD := 0.15
const LEAD_MAX := 0.9

enum Mode { APPROACH, CIRCLE, COMMIT, WITHDRAW }

var mode: Mode = Mode.APPROACH
## Czy trzyma podwójny miecz (set_armed); bez broni walczy szponami.
var armed: bool = false
## Uzbrojony: miecz w dłoni (alarm, walka) albo na plecach (spokój).
var drawn: bool = false
## Wybrany atak, do którego właśnie podpełza.
var commit_key: StringName = &""
var anim: AnimationPlayer = null
## Klip, który teraz gra (cel ostatniego przejścia).
var clip: StringName = &""
## Liczniki taktyki (diagnostyka, testy).
var misses: int = 0
var retreats: int = 0
var aborted: int = 0

var _mode_t: float = 0.0
var _circle_side: float = 1.0
var _crowd_t: float = 0.0
var _strikes_done: int = 0
var _landed: bool = false
var _lunge_dir: Vector3 = Vector3.ZERO
var _lunge_speed: float = 0.0
var _swept: bool = false
var _shot_t: float = 0.0
var _still_t: float = 0.0
var _last_yaw: float = 0.0
var _turn_rate: float = 0.0
var _path: PackedVector3Array = PackedVector3Array()
var _path_i: int = 0
var _path_t: float = 0.0

static var _libraries: Dictionary = {}

var _sword: Node3D = null
var _sword_hand: BoneAttachment3D = null
var _sword_back: BoneAttachment3D = null
var _in_hand: Transform3D
var _on_back: Transform3D
var _armed_checked: bool = false
var _body: MeshInstance3D = null
var _left_grip: float = 0.0
var _idx: Dictionary = {}
var _tail: PackedInt32Array = PackedInt32Array()
var _len: PackedFloat32Array = PackedFloat32Array()
var _marker_local: Dictionary = {}
var _hip: float = 0.0
var _lead: float = 0.0
## Ślad ogona w świecie (głowy członów DRAG_FROM..koniec) i jego udział w pozie (0: sam klip).
var _trail: PackedVector3Array = PackedVector3Array()
var _drag_w: float = 0.0
var _dodge_side: float = 1.0
var _ground: PackedFloat32Array = PackedFloat32Array()
var _ground_ready: bool = false
## Gracz daleko: tańsze śledzenie gruntu i ścian.
var _far: bool = false
var _tick_i: int = 0
var _joints: PackedVector3Array = PackedVector3Array()
var _look_yaw: float = 0.0
var _look_pitch: float = 0.0
var _duck: float = 0.0
var _duck_goal: float = 0.0
var _squeeze: float = 0.0
var _squeeze_goal: float = 0.0
## Wolne miejsce po lewej (x) i prawej (y) stronie, do SIDE_REACH m; za plecami jest podłoga.
var _room: Vector2 = Vector2(SIDE_REACH, SIDE_REACH)
var _floor_behind: bool = true
var _narrow: float = 0.0
var _jolt: Vector3 = Vector3.ZERO
var _jolt_vel: Vector3 = Vector3.ZERO
var _ray := PhysicsRayQueryParameters3D.new()
var _sfx: AudioStreamPlayer3D = null
var _scrape_t: float = 0.0


# --- budowa -----------------------------------------------------------------------------------------

func _build_part_nodes(model: Node3D) -> void:
	var found := model.find_children("*", "Skeleton3D", true, false)
	var players := model.find_children("*", "AnimationPlayer", true, false)
	if found.is_empty() or players.is_empty():
		push_error("MonsterWezoludz: model bez szkieletu albo klipów")
		return
	skeleton = found[0] as Skeleton3D
	anim = players[0] as AnimationPlayer
	anim.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	anim.playback_default_blend_time = 0.2
	for i in skeleton.get_bone_count():
		_idx[StringName(skeleton.get_bone_name(i))] = i
	_tail.clear()
	for i in TAIL_COUNT:
		_tail.append(_idx[StringName("%s%02d" % [TAIL_PREFIX, i + 1])])
	_len.resize(TAIL_COUNT)
	for i in TAIL_COUNT:
		_len[i] = skeleton.get_bone_rest(_tail[i + 1]).origin.length() if i + 1 < TAIL_COUNT else LAST_LEN
	_add_clips()
	_add_sword(model)
	_light_skin(model)
	_ground.resize(TAIL_COUNT + 1)
	_joints.resize(TAIL_COUNT + 1)
	for n in model.find_children("Marker_*", "Node3D", true, false):
		var attach := n.get_parent() as BoneAttachment3D
		if attach == null:
			continue
		markers[StringName(n.name)] = n
		_marker_local[StringName(n.name)] = [skeleton.find_bone(attach.bone_name), (n as Node3D).transform]


## Do kopii biblioteki klipów modelu dokłada klipy z CLIPS_FILE (klip o tej samej nazwie, np. sweep, zastępuje).
## Kopia jest jedna dla wszystkich wężoludów.
func _add_clips() -> void:
	var source := anim.get_animation_library(&"")
	if not _libraries.has(source):
		var lib := source.duplicate() as AnimationLibrary
		var sample := source.get_animation(&"idle")
		var prefix := String(sample.track_get_path(0)).get_slice(":", 0)
		var data := JSON.parse_string(FileAccess.get_file_as_string(CLIPS_FILE)) as Dictionary
		var fps := float(data["fps"])
		for key: String in data["clips"]:
			var c := data["clips"][key] as Dictionary
			var a := Animation.new()
			a.length = float(c["length"])
			a.loop_mode = Animation.LOOP_LINEAR if bool(c["loop"]) else Animation.LOOP_NONE
			for bone: String in c["rot"]:
				var t := a.add_track(Animation.TYPE_ROTATION_3D)
				a.track_set_path(t, NodePath(prefix + ":" + bone))
				var rows := c["rot"][bone] as Array
				for i in rows.size():
					a.rotation_track_insert_key(t, i / fps, Quaternion(rows[i][0], rows[i][1], rows[i][2], rows[i][3]).normalized())
			for bone: String in c["pos"]:
				var t := a.add_track(Animation.TYPE_POSITION_3D)
				a.track_set_path(t, NodePath(prefix + ":" + bone))
				var rows := c["pos"][bone] as Array
				for i in rows.size():
					a.position_track_insert_key(t, i / fps, Vector3(rows[i][0], rows[i][1], rows[i][2]))
			if lib.has_animation(key):
				lib.remove_animation(key)
			lib.add_animation(key, a)
		_libraries[source] = lib
	anim.remove_animation_library(&"")
	anim.add_animation_library(&"", _libraries[source])


func _add_sword(model: Node3D) -> void:
	for n in model.find_children("*", "MeshInstance3D", true, false):
		if (n as MeshInstance3D).find_blend_shape_by_name(&"chwyt_R") >= 0:
			_body = n as MeshInstance3D
	var hand: int = _idx[&"HandR"]
	var torso: int = _idx[&"Torso"]
	_sword_hand = _attach("Miecz", "HandR")
	_sword_back = _attach("MieczPlecy", "Torso")
	var rest := skeleton.get_bone_global_rest(hand)
	_in_hand = rest.affine_inverse() * Transform3D(Basis.IDENTITY, rest.origin + SWORD_AT)
	var z := -BACK_AXIS.normalized()
	var x := Vector3.BACK  # płaz klingi przylega do pleców
	_on_back = skeleton.get_bone_global_rest(torso).affine_inverse() * Transform3D(Basis(x, z.cross(x), z), BACK_AT)
	_sword = (load(SWORD) as PackedScene).instantiate() as Node3D
	_sword.name = "Klinga"
	_sword_hand.add_child(_sword)
	set_armed(bool(kind_cfg.get("armed", false)))


func _attach(node_name: String, bone: String) -> BoneAttachment3D:
	var out := BoneAttachment3D.new()
	out.name = node_name
	skeleton.add_child(out)
	out.bone_name = bone
	return out


func set_armed(on: bool) -> void:
	armed = on
	_left_grip = 0.0
	if _sword != null:
		_sword.visible = on
	_set_grip(&"chwyt_L", 0.0)
	_set_drawn(on and not _calm())


func _calm() -> bool:
	return state == State.IDLE and (alertness == null or not alertness.is_watching())


## Przełożenie miecza między plecami a dłonią; TODO(blocker: B252): klipy dobycia i schowania to etap 2.
func _set_drawn(on: bool) -> void:
	drawn = on
	if _sword == null:
		return
	var holder := _sword_hand if on else _sword_back
	if _sword.get_parent() != holder:
		_sword.reparent(holder, false)
	_sword.transform = _in_hand if on else _on_back
	_set_grip(&"chwyt_R", 1.0 if on else 0.0)
	if anim != null and clip != &"":
		var current := clip
		clip = &""
		_play(current, 0.15)


## Załoga zamku: miecz dostają tylko strażnicy wymienieni w data/monsters.json -> wezoludz.armed_spawns.
func _check_garrison_arms() -> void:
	if _armed_checked or director == null or spawn_record < 0 or spawn_record >= director.records.size():
		return
	_armed_checked = true
	if String(director.records[spawn_record]["name"]) in (kind_cfg.get("armed_spawns", []) as Array):
		set_armed(true)


func _set_grip(shape: StringName, value: float) -> void:
	if _body == null:
		return
	var i := _body.find_blend_shape_by_name(shape)
	if i >= 0:
		_body.set_blend_shape_value(i, value)


## Nazwa klipu w bibliotece: uzbrojony bierze wersję „miecz_”, jeśli jest (spoczynek w zwoju zastępuje postawa).
func _clip_name(anim_name: StringName) -> StringName:
	if not drawn:
		return anim_name
	if anim_name == &"coil":
		return &"miecz_idle"
	var with_sword := StringName("miecz_" + String(anim_name))
	return with_sword if anim.has_animation(with_sword) else anim_name


func _light_skin(model: Node3D) -> void:
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		for s in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(s) as BaseMaterial3D
			if src == null:
				continue
			if not _skins.has(src):
				var skin := src.duplicate() as BaseMaterial3D
				if src.emission_enabled:  # oczy
					skin.emission_energy_multiplier = float(kind_cfg.get("eye_glow", 3.0))
				else:
					var rim := ShaderMaterial.new()
					rim.shader = Shader.new()
					rim.shader.code = RIM_CODE
					rim.set_shader_parameter("strength", float(kind_cfg.get("rim", 0.25)))
					skin.next_pass = rim
				_skins[src] = skin
			mi.set_surface_override_material(s, _skins[src])


func _uses_leg_ik() -> bool:
	return false


func _sync_skeleton() -> void:
	pass  # kości prowadzi AnimationPlayer i warstwy z _animate()


## Położenie znacznika z bieżącej pozy kości (węzły BoneAttachment3D odświeżają się dopiero przy rysowaniu).
func marker_position(marker: StringName, fallback: Vector3) -> Vector3:
	var entry: Array = _marker_local.get(marker, [])
	if entry.is_empty() or skeleton == null:
		return fallback
	return skeleton.global_transform * (skeleton.get_bone_global_pose(entry[0]) * (entry[1] as Transform3D)).origin


func _on_reset() -> void:
	mode = Mode.APPROACH
	commit_key = &""
	clip = &""
	misses = 0
	retreats = 0
	aborted = 0
	_lead = 0.0
	_mode_t = 0.0
	_circle_side = 1.0 if _rng.randf() < 0.5 else -1.0
	_crowd_t = 0.0
	_shot_t = 0.0
	_still_t = 0.0
	_last_yaw = rotation.y
	_turn_rate = 0.0
	_path.clear()
	_hip = 0.0
	_drag_w = 0.0
	_trail.clear()
	_ground_ready = false
	_look_yaw = 0.0
	_look_pitch = 0.0
	_duck = 0.0
	_duck_goal = 0.0
	_squeeze = 0.0
	_squeeze_goal = 0.0
	_room = Vector2(SIDE_REACH, SIDE_REACH)
	_floor_behind = true
	_narrow = 0.0
	_jolt = Vector3.ZERO
	_jolt_vel = Vector3.ZERO
	if anim != null:
		anim.stop()
		_play(&"idle", 0.0)
		anim.seek(_rng.randf() * 3.0, true)
		_animate(0.0)


# --- dane -------------------------------------------------------------------------------------------

func _tactic(key: String, fallback: float) -> float:
	return float((kind_cfg.get("tactics", {}) as Dictionary).get(key, fallback))


## Prędkość ruchu, przy której fala klipu stoi względem ziemi.
func clip_speed(anim_name: StringName) -> float:
	return float((kind_cfg.get("clips", {}) as Dictionary).get(String(anim_name), 1.0))


## Chwile uderzeń ataku od jego startu (czas klipu podzielony przez tempo ataku).
func hit_times(key: StringName) -> Array[float]:
	var c := attack_cfg(key)
	var out: Array[float] = []
	for t: float in c.get("hit_times", []):
		out.append(t / maxf(float(c.get("speed", 1.0)), 0.1))
	return out


func attack_length(key: StringName) -> float:
	return float(attack_cfg(key).get("clip_sec", 2.5)) / maxf(float(attack_cfg(key).get("speed", 1.0)), 0.1)


func _time_to_hit(key: StringName) -> float:
	var t := hit_times(key)
	return t[0] if not t.is_empty() else -1.0


## Syk ostrzegawczy (MonsterTelegraph) brzmi od pierwszej klatki zamachu, a nie tuż przed ciosem (uwaga D1).
func cue_lead_sec(time_to_hit: float) -> float:
	return time_to_hit


## Ciężkie ciało na ogonie: odrzut po ciosie gracza słabszy niż u lżejszych potworów (tactics.knockback_mult).
## TODO(blocker: B253): liczba własna.
func take_hit(damage: float, from_attacker_id: int, is_heavy: bool, direction: Vector3, attacker: Node = null, melee: bool = true) -> Dictionary:
	var res := super.take_hit(damage, from_attacker_id, is_heavy, direction, attacker, melee)
	_knock_vel *= _tactic("knockback_mult", 0.3)
	return res


func knockback(origin: Vector3, strength: float, trigger_reaction: bool = true) -> void:
	super.knockback(origin, strength * _tactic("knockback_mult", 0.3), trigger_reaction)


func _preferred_distance() -> float:
	return _tactic("ring", 3.8)


# --- taktyka: krążenie, doskok, cios, odwrót --------------------------------------------------------

func _tick_chase(delta: float) -> void:
	if target == null:
		state = State.IDLE
		return
	var dist := flat_dist_to_target()
	var dir := flat_dir_to_target()
	_mode_t += delta
	if mode == Mode.WITHDRAW:
		_tick_retreat(dist, dir, delta)
		return
	if post != null and post.hold_back(self, delta):
		commit_key = &""
		mode = Mode.CIRCLE
		_mode_t = 0.0
		return
	match mode:
		Mode.COMMIT:
			_tick_commit(dist, dir, delta)
		Mode.CIRCLE:
			_tick_circle(dist, dir, delta)
		_:
			_turn_to(dir, delta, _tactic("turn_rate", 4.2))
			if dist <= _preferred_distance() + 0.9 and has_line_of_sight(target):
				_enter(Mode.CIRCLE)
				return
			if not armed and _may_attack() and dist <= float(attack_cfg(&"bite").get("range_max", 5.0)) and cooldown_ready(&"bite") and _rng.randf() < 0.6 * delta * 4.0 and _clear_to_target():
				start_attack(&"bite")
				return
			_steer_to(target.global_position, float(kind_cfg.get("run_speed", 4.4)))


func _enter(next: Mode) -> void:
	mode = next
	_mode_t = 0.0
	_crowd_t = 0.0
	if next == Mode.CIRCLE:
		_strafe_t = _rng.randf_range(_tactic("circle_min", 0.9), _tactic("circle_max", 2.2))


func _may_attack() -> bool:
	return autonomous and _attack_gap <= 0.0


## Krąży bokiem w odstępie `ring`, twarzą do gracza; po czasie albo gdy gracz podejdzie, wybiera cios.
func _tick_circle(dist: float, dir: Vector3, delta: float) -> void:
	_turn_to(dir, delta, _tactic("turn_rate", 4.2))
	var ring := _preferred_distance()
	if dist > ring + 2.2 or (_mode_t > 0.5 and not has_line_of_sight(target)):
		_enter(Mode.APPROACH)
		return
	_strafe_t -= delta
	if _may_attack() and (_strafe_t <= 0.0 or dist < _tactic("react_distance", 2.3)):
		var key := _choose_attack(dist)
		if key != &"":
			commit_key = key
			_enter(Mode.COMMIT)
			_tick_commit(dist, dir, delta)
			return
	if _strafe_t <= 0.0:
		_strafe_t = _rng.randf_range(_tactic("circle_min", 0.9), _tactic("circle_max", 2.2))
		if _rng.randf() < 0.35:
			_circle_side = -_circle_side
	# krążenie w lewo lub prawo tylko tam, gdzie jest miejsce; w korytarzu kołysze się w przód i w tył na środku
	var free := _room.x if _circle_side > 0.0 else _room.y
	var other := _room.y if _circle_side > 0.0 else _room.x
	if free < 0.95 and other > free + 0.2:
		_circle_side = -_circle_side
		free = other
	var radial := clampf(dist - ring, -0.9, 0.9)
	if free < 0.95:
		var sway := radial + 0.45 * sin(_clock * 2.4)
		if absf(sway) > 0.25:
			set_walk(_centered(dir * signf(sway)), _tactic("circle_speed", 2.1) * minf(absf(sway), 1.0) * 0.7)
		return
	if radial < 0.0 and not _floor_behind:
		radial = 0.0
	# dodatni obrót prowadzi w lewo od kierunku do gracza
	set_walk(dir.rotated(Vector3.UP, _circle_side * PI * 0.5) + dir * radial, _tactic("circle_speed", 2.1))


## Kierunek ruchu odsunięty od bliższej ściany: w wąskim przejściu wężolud pełznie środkiem.
func _centered(dir: Vector3) -> Vector3:
	var off := clampf(_room.y - _room.x, -0.8, 0.8)
	if minf(_room.x, _room.y) > 1.0 or absf(off) < 0.06:
		return dir
	return dir + global_basis.x * off


## Doskok do zasięgu wybranego ciosu.
func _tick_commit(dist: float, dir: Vector3, delta: float) -> void:
	_turn_to(dir, delta, _tactic("turn_rate", 4.2) * 1.3)
	var c := attack_cfg(commit_key)
	if c.is_empty() or _mode_t > _tactic("commit_max", 2.4):
		_enter(Mode.CIRCLE)
		return
	if dist <= float(c.get("start_range", 2.2)) and _facing(dir):
		var key := commit_key
		commit_key = &""
		_enter(Mode.CIRCLE)
		start_attack(key)
		return
	_steer_to(target.global_position, float(kind_cfg.get("run_speed", 4.4)))


## Odwrót twarzą do gracza; przyparty przez goniącego gracza odpowiada ogonem.
func _tick_retreat(dist: float, dir: Vector3, delta: float) -> void:
	_turn_to(dir, delta, _tactic("turn_rate", 4.2))
	_crowd_t = _crowd_t + delta if dist < _tactic("crowd_distance", 2.2) else 0.0
	if _crowd_t > _tactic("crowd_sec", 0.7) and _may_attack() and _slot_free() and cooldown_ready(&"sweep") and _room_for_sweep() and _facing(dir):
		_enter(Mode.CIRCLE)
		start_attack(&"sweep")
		return
	_blocked_t = _blocked_t + delta if velocity.length() < 0.4 else 0.0
	if dist >= _tactic("withdraw_distance", 4.6) or _mode_t > _tactic("withdraw_sec", 1.8) or _blocked_t > 0.4 or not _floor_behind:
		_blocked_t = 0.0
		_circle_side = -_circle_side
		_enter(Mode.CIRCLE)
		return
	if absf(_to_target_angle()) > PI / 3.0:
		return  # najpierw się obraca: nie odpełza tyłem do gracza
	set_walk(_centered(-dir), _tactic("withdraw_speed", 2.8))


func _slot_free() -> bool:
	return director == null or spawn_record < 0 or director.monster_may_attack(self)


func _choose_attack(dist: float) -> StringName:
	var pool: Array[StringName] = []
	var keys: Array[StringName] = BLADE_ATTACKS.duplicate() if armed else ([&"claws", &"bite"] as Array[StringName])
	keys.append(&"sweep")
	for key: StringName in keys:
		var c := attack_cfg(key)
		if not cooldown_ready(key) or dist < float(c.get("range_min", 0.0)) or dist > float(c.get("range_max", 5.0)):
			continue
		if key == &"sweep" and not _room_for_sweep():
			continue
		if key == &"bite" and not _clear_to_target():
			continue
		for _i in int(c.get("weight", 1)):
			pool.append(key)
	return pool[_rng.randi_range(0, pool.size() - 1)] if not pool.is_empty() else &""


## Ogon nie bije przez mury: w promieniu zamachu musi być wolne miejsce (najwyżej jeden kierunek zasłonięty).
func _room_for_sweep() -> bool:
	var need := float(attack_cfg(&"sweep").get("clearance", 2.2))
	var blocked := 0
	for i in 8:
		var a := TAU * i / 8.0
		var from := global_position + Vector3(0.0, 0.45, 0.0)
		if not _cast(from, from + Vector3(sin(a), 0.0, cos(a)) * need).is_empty():
			blocked += 1
	return blocked <= 1


func _clear_to_target() -> bool:
	var from := global_position + Vector3(0.0, 0.6, 0.0)
	return target != null and _cast(from, target.global_position + Vector3(0.0, 0.6, 0.0)).is_empty()


func _cast(from: Vector3, to: Vector3) -> Dictionary:
	if not is_inside_tree():
		return {}
	_ray.from = from
	_ray.to = to
	_ray.collision_mask = 1
	if target != null and is_instance_valid(target):
		_ray.exclude = [get_rid(), target.get_rid()]
	return get_world_3d().direct_space_state.intersect_ray(_ray)


## Obrót z ograniczoną prędkością kątową: ciężkie ciało nie pstryka w miejscu.
func _turn_to(dir: Vector3, delta: float, rate: float) -> void:
	if dir.length_squared() < 0.0001:
		return
	var diff := angle_difference(rotation.y, atan2(-dir.x, -dir.z))
	if absf(diff) > PI * 0.5:
		rate *= 1.6  # gracz za plecami: żwawszy obrót, ale nadal bez pstryknięcia
	rotation.y += clampf(diff * minf(1.0, 9.0 * delta), -rate * delta, rate * delta)


## Droga do punktu: wprost, gdy nic nie zasłania, inaczej ścieżką z nawigacji reżysera.
func _steer_to(goal: Vector3, speed: float) -> void:
	var dir := goal - global_position
	dir.y = 0.0
	dir = dir.normalized()
	var delta := get_physics_process_delta_time()
	_path_t -= delta
	if director != null and director.nav != null and director.nav.bake_count > 0:
		if _path_t <= 0.0:
			_path_t = 0.35 + float(attacker_id % 8) * 0.02
			var from := global_position + Vector3(0.0, 0.5, 0.0)
			var straight := _cast(from, goal + Vector3(0.0, 0.5, 0.0)).is_empty()
			_path = PackedVector3Array() if straight else NavigationServer3D.map_get_path(director.nav.map_rid(), global_position, goal, true)
			_path_i = 0
		while _path_i < _path.size():
			var step := _path[_path_i] - global_position
			step.y = 0.0
			if step.length() > 0.6:
				dir = step.normalized()
				break
			_path_i += 1
	if _unstick_t > 0.0:
		dir = dir.rotated(Vector3.UP, _unstick_side * 1.2)
	set_walk(_centered(dir), speed)


# --- ataki ------------------------------------------------------------------------------------------

## Czy przód ciała jest na tyle przy kierunku `dir`, żeby zacząć cios.
func _facing(dir: Vector3) -> bool:
	return (-global_basis.z).dot(dir) >= cos(START_ANGLE)


## Bokiem ani tyłem atak nie rusza: najpierw obrót (taktyka obraca się do gracza co klatkę).
func start_attack(key: StringName) -> bool:
	if target != null and is_instance_valid(target) and not target.is_dead and not _facing(flat_dir_to_target()):
		return false
	return super.start_attack(key)


## Obrót w czasie ataku: stała prędkość bez wygładzania, więc za krążącym graczem nie zostaje w tyle.
func _track(delta: float, rate: float) -> void:
	var dir := flat_dir_to_target()
	var diff := angle_difference(rotation.y, atan2(-dir.x, -dir.z))
	rotation.y += clampf(diff, -rate * delta, rate * delta)

func _begin_attack(key: StringName) -> void:
	if armed and not drawn:
		_set_drawn(true)
	_strikes_done = 0
	_landed = false
	_swept = false
	_lunge_speed = 0.0
	mode = Mode.CIRCLE
	commit_key = &""
	_play(key, 0.18, float(attack_cfg(key).get("speed", 1.0)))
	set_telegraph(true, Color(1.0, 0.42, 0.12))


func _tick_attack(delta: float) -> void:
	if absf(_to_target_angle()) > ABORT_ANGLE:
		_abort_attack()
		return
	match attack_key:
		&"claws", &"miecz_lekki", &"miecz_ciezki", &"miecz_kombo":
			_tick_cuts(attack_key, delta)
		&"bite":
			_tick_bite(delta)
		&"sweep":
			_tick_sweep(delta)
		_:
			end_attack(0.0)
			return
	if attack_key != &"" and attack_t >= attack_length(attack_key):
		_finish_attack()


## Kąt w poziomie od przodu ciała do gracza (dodatni w lewo); 0 bez celu albo gdy gracz stoi w osi potwora.
func _to_target_angle() -> float:
	if target == null or not is_instance_valid(target) or target.is_dead or flat_dist_to_target() < 0.3:
		return 0.0
	var dir := flat_dir_to_target()
	return angle_difference(rotation.y, atan2(-dir.x, -dir.z))


## Gracz uciekł za bok albo plecy: koniec ciosu, dalej obrót (klip ruchu sam się wmiesza).
func _abort_attack() -> void:
	aborted += 1
	_scripted_motion = false
	set_telegraph(false)
	var c := attack_cfg(attack_key)
	var hit := _landed
	if not hit:
		misses += 1
	end_attack(float(c.get("cooldown", 4.0)))
	if state == State.CHASE:
		if hit:
			_enter(Mode.CIRCLE)
		else:
			retreats += 1
			_enter(Mode.WITHDRAW)


func _finish_attack() -> void:
	var c := attack_cfg(attack_key)
	var hit := _landed
	if not hit:
		misses += 1
	end_attack(float(c.get("cooldown", 4.0)))
	if state == State.CHASE and (not hit or _rng.randf() < _tactic("withdraw_after_hit", 0.7)):
		retreats += 1
		_enter(Mode.WITHDRAW)


func _strike(key: StringName, heavy: bool) -> void:
	var c := attack_cfg(key)
	var res := hit_player_cone(damage_value(float(c.get("damage_pct", 0.03))), float(c.get("reach", 2.2)), float(c.get("arc_cos", 0.4)), key, heavy)
	_note_hit(res, c)


func _note_hit(res: Dictionary, c: Dictionary) -> void:
	if res.is_empty() or StringName(res.get("reaction", &"avoided")) == &"avoided":
		return
	_landed = true
	var push := float(c.get("knockback", 0.0))
	if push > 0.0 and float(res.get("dealt", 0.0)) > 0.0 and StringName(res.get("reaction", &"")) != &"blocked":
		target.knockback(global_position, push, false)


## Cięcia (szpony i klingi): celuje, przed chwilą ciosu zamyka kierunek, robi krok i bije z `hit_times`.
func _tick_cuts(key: StringName, delta: float) -> void:
	var c := attack_cfg(key)
	var hits := hit_times(key)
	var dir := flat_dir_to_target()
	var next := hits[_strikes_done] if _strikes_done < hits.size() else INF
	var to_hit := next - attack_t
	var aim := float(c.get("aim_turn_rate", 3.2))
	var locked := to_hit <= float(c.get("lock_sec", 0.2))
	var rate := _tactic("turn_rate", 4.2) if next == INF else aim  # po ostatnim cięciu od razu wraca przodem
	_track(delta, float(c.get("strike_turn_rate", 0.0)) if locked else rate)
	if _strikes_done == 0 and to_hit > 0.2:
		if flat_dist_to_target() > float(c.get("stop", 1.75)) + 0.2:
			set_walk(dir, 0.7)
	elif next < INF:
		attack_phase = &"strike"
		# krok ciałem w uderzenie
		if to_hit < 0.16 and flat_dist_to_target() > float(c.get("stop", 1.75)):
			set_walk(-global_basis.z, float(c.get("lunge_speed", 4.5)))
	if attack_t >= next:
		if _strikes_done == 0:
			set_telegraph(false)
		_strikes_done += 1
		_sound(&"claw", -2.0, 0.85)
		# ostatnie cięcie szponami łamie zwykłą gardę; ciosy miecza da się zablokować (data: attacks.*.heavy)
		_strike(key, bool(c.get("heavy", key == &"claws" and _strikes_done == hits.size())))
		if _strikes_done >= hits.size():
			attack_phase = &"recover"


func _tick_bite(delta: float) -> void:
	var c := attack_cfg(&"bite")
	var hit: float = hit_times(&"bite")[0]
	var leap := float(c.get("leap_sec", 0.18))
	var to_hit := hit - attack_t
	if to_hit > leap + float(c.get("lock_sec", 0.14)):
		_track(delta, float(c.get("aim_turn_rate", 3.2)))
		return
	if to_hit > leap:
		return  # kierunek zamknięty: tu odskok w bok ucieka przed ukąszeniem
	if to_hit > 0.0:
		if attack_phase == &"windup":
			attack_phase = &"strike"
			set_telegraph(false)
			_lunge_dir = -global_basis.z
			_lunge_speed = clampf(flat_dist_to_target() - float(c.get("stop", 2.15)), 0.0, float(c.get("leap", 2.4))) / leap
			_scripted_motion = true
			_sound(&"tail", -4.0, 1.35)
		velocity.x = _lunge_dir.x * _lunge_speed
		velocity.z = _lunge_dir.z * _lunge_speed
		return
	if attack_phase == &"strike":
		attack_phase = &"recover"
		_scripted_motion = false
		velocity.x *= 0.15
		velocity.z *= 0.15
		_strike(&"bite", true)
	elif attack_phase == &"recover":
		_track(delta, _tactic("turn_rate", 4.2))


func _tick_sweep(delta: float) -> void:
	var c := attack_cfg(&"sweep")
	var window: Array = c.get("window", [1.1, 1.65])
	var speed := maxf(float(c.get("speed", 1.0)), 0.1)
	var t := attack_t * speed
	_sweep_step(t, window)
	# w zamachu nadąża za graczem, w domknięciu kierunek stoi, po ciosie od razu wraca przodem
	var hit: float = float(c.get("hit_times", [1.27])[0])
	if _swept or t > hit + 0.1:
		_track(delta, _tactic("turn_rate", 4.2))
	elif t < hit - float(c.get("lock_sec", 0.15)):
		_track(delta, float(c.get("aim_turn_rate", 4.2)))
	if t < float(window[0]):
		return
	if t <= float(window[1]):
		if attack_phase == &"windup":
			attack_phase = &"strike"
			set_telegraph(false)
			_sound(&"tail", 2.0, 0.8)
		if not _swept and _tail_touches_player(float(c.get("touch", 0.5)), float(c.get("jump_clear", 0.45))):
			_swept = true
			var to := target.global_position - global_position
			to.y = 0.0
			_note_hit(deal_damage_to_player(damage_value(float(c.get("damage_pct", 0.05))), &"sweep", true, true, to), c)
	elif attack_phase == &"strike":
		attack_phase = &"recover"


## Doskok biodrami w zamachu i na początku obrotu: ogon sięga celu, a odskok gracza nadal ucieka (skończona prędkość).
func _sweep_step(t: float, window: Array) -> void:
	var stepping := t >= SWEEP_STEP_FROM and t <= lerpf(float(window[0]), float(window[1]), 0.5) \
			and target != null and flat_dist_to_target() > SWEEP_CLOSE
	if stepping:
		var v := flat_dir_to_target() * minf(SWEEP_STEP_SPEED, (flat_dist_to_target() - SWEEP_CLOSE) * 8.0)
		velocity.x = v.x
		velocity.z = v.z
	elif _scripted_motion:
		velocity.x = 0.0
		velocity.z = 0.0
	_scripted_motion = stepping


## Czy bijący ogon (człony od czwartego) dotyka gracza; gracz w skoku ponad ogonem jest bezpieczny.
func _tail_touches_player(radius: float, jump_clear: float) -> bool:
	if target == null or target.is_dead:
		return false
	var p := target.global_position
	var flat := Vector2(p.x, p.z)
	for i in range(3, TAIL_COUNT):
		var a := _joints[i]
		var b := _joints[i + 1]
		var near := Geometry2D.get_closest_point_to_segment(flat, Vector2(a.x, a.z), Vector2(b.x, b.z))
		if near.distance_to(flat) <= radius and p.y < maxf(a.y, b.y) + jump_clear and p.y > minf(a.y, b.y) - 1.9:
			return true
	return false


func _interrupt_attack() -> void:
	_scripted_motion = false
	_shot_t = 0.0


func _can_be_staggered() -> bool:
	return not (attack_key in [&"bite", &"sweep"] and attack_phase == &"strike")


func begin_stagger(sec: float) -> void:
	super.begin_stagger(sec)
	if is_dead or sec <= 0.05:
		return
	commit_key = &""
	_enter(Mode.WITHDRAW)  # po dojściu do siebie najpierw łapie dystans
	var long := sec > float(kind_cfg.get("long_stagger_sec", 0.9))
	var anim_name := &"stagger" if long else &"hit_heavy"
	_play_shot(anim_name, 0.06, clampf(_clip_length(anim_name) / (sec + 0.15), 0.6, 1.6))


func _on_damaged(_dealt: float, is_heavy: bool) -> void:
	var local := global_basis.inverse() * _last_hit_dir
	_jolt_vel += Vector3(local.z, 0.0, -local.x) * (7.0 if is_heavy else 4.0)
	if not is_heavy and state != State.ATTACK and state != State.STAGGER:
		_play_shot(&"hit_light", 0.05, 1.0)


func _on_death() -> void:
	set_telegraph(false)
	if _sfx != null:
		_sfx.stop()


## Ragdoll z własną tabelą kości (wezoludz.ragdoll nadpisuje wspólne liczby).
func _start_ragdoll() -> void:
	var cfg: Dictionary = (config().get("ragdoll", {}) as Dictionary).duplicate()
	cfg.merge(kind_cfg.get("ragdoll", {}), true)
	if not bool(cfg.get("enabled", true)) or skeleton == null:
		_play(&"death", 0.12)
		return
	if ragdoll == null:
		ragdoll = MonsterRagdoll.new(skeleton, cfg)
	var dir := _last_hit_dir
	if dir == Vector3.ZERO:
		dir = Vector3(global_basis.z.x, 0.0, global_basis.z.z).normalized()
	ragdoll.start(dir, _last_hit_heavy)


# --- animacja ---------------------------------------------------------------------------------------

func _clip_length(anim_name: StringName) -> float:
	return anim.get_animation(_clip_name(anim_name)).length if anim != null and anim.has_animation(_clip_name(anim_name)) else 1.0


func _play(anim_name: StringName, blend: float, speed: float = 1.0) -> void:
	if anim == null:
		return
	var real := _clip_name(anim_name)
	var restart := not anim.get_animation(real).loop_mode == Animation.LOOP_LINEAR
	if clip != anim_name or restart:
		if restart and clip == anim_name:
			anim.stop(true)
		anim.play(real, blend)
		clip = anim_name
	anim.speed_scale = speed


## Klip jednorazowy (trafienie, zachwianie): przez swój czas ma pierwszeństwo przed ruchem.
func _play_shot(anim_name: StringName, blend: float, speed: float) -> void:
	_play(anim_name, blend, speed)
	_shot_t = _clip_length(anim_name) / maxf(speed, 0.05) - 0.12


func _animate(delta: float) -> void:
	if visual == null or anim == null or skeleton == null:
		return
	_tick_i += 1
	_check_garrison_arms()
	if armed and not is_dead and drawn == _calm():
		_set_drawn(not drawn)
	_far = target != null and is_instance_valid(target) and global_position.distance_squared_to(target.global_position) > 400.0
	_shot_t = maxf(0.0, _shot_t - delta)
	if delta > 0.0:
		_turn_rate = lerpf(_turn_rate, angle_difference(_last_yaw, rotation.y) / delta, 1.0 - exp(-12.0 * delta))
		_last_yaw = rotation.y
	if not is_dead and state != State.ATTACK and _shot_t <= 0.0:
		_play_locomotion(delta)
	anim.advance(delta)
	if drawn:
		var span: Array = TWO_HANDS.get(clip, [])
		var at := anim.current_animation_position if not span.is_empty() and anim.is_playing() else -1.0
		var want := 1.0 if not span.is_empty() and at >= span[0] and at <= span[1] else 0.0
		_left_grip = move_toward(_left_grip, want, 6.0 * delta)
		_set_grip(&"chwyt_L", _left_grip)
	if is_dead:
		_solve_tail(delta, 0.0)
		return
	_sense_passage()
	_layer_body(delta)
	_solve_tail(delta, 0.0 if clip == &"sweep" or clip == &"coil" else 1.0)
	_tick_scrape(delta)


## Klip ruchu i jego tempo z rzeczywistej prędkości ciała (fala nie ślizga się po ziemi).
func _play_locomotion(delta: float) -> void:
	var v := Vector3(velocity.x, 0.0, velocity.z)
	var speed := v.length()
	var ahead := v.dot(-global_basis.z)
	var watching := alertness != null and alertness.is_watching()
	_still_t = _still_t + delta if speed < 0.12 and absf(_turn_rate) < 0.25 else 0.0
	if speed > 0.22:
		if ahead < -0.35 * speed:
			_play(&"back", 0.25, clampf(speed / clip_speed(&"back"), 0.4, 2.0))
		elif speed < _tactic("run_from", 2.7) or (clip == &"walk" and speed < _tactic("run_from", 2.7) + 0.3):
			_play(&"walk", 0.6 if clip == &"coil" else 0.28, clampf(speed / clip_speed(&"walk"), 0.3, 2.0))
		else:
			_play(&"run", 0.22, clampf(speed / clip_speed(&"run"), 0.45, 1.6))
	elif watching and alertness.state == EnemyAwareness.State.WARNING:
		_play(&"alert", 0.45)
	elif absf(_turn_rate) > 0.7:
		_play(&"turn_l" if _turn_rate > 0.0 else &"turn_r", 0.3, clampf(absf(_turn_rate) / 2.0, 0.5, 1.8))
	elif post != null and state == State.IDLE and not watching and not post.returning and (_still_t > 2.5 or clip == &"coil"):
		_play(&"coil", 1.1)
	else:
		_play(&"idle", 0.45 if clip != &"coil" else 0.8)


## Obrót kości o `turn` w osiach postaci, wokół jej własnego stawu (dzieci idą za nią).
func _turn_bone(bone: StringName, turn: Basis) -> void:
	var i: int = _idx[bone]
	var parent := skeleton.get_bone_global_pose(skeleton.get_bone_parent(i)).basis.orthonormalized()
	var local := Basis(skeleton.get_bone_pose_rotation(i))
	skeleton.set_bone_pose_rotation(i, (parent.inverse() * turn * parent * local).get_rotation_quaternion())


func _sense_passage() -> void:
	if _tick_i % 6 != attacker_id % 6 or not is_inside_tree():
		return
	var feet := global_position
	var ahead := Vector3(velocity.x, 0.0, velocity.z)
	ahead = ahead.normalized() * minf(ahead.length() * 0.25, 0.9) if ahead.length() > 0.2 else Vector3.ZERO
	var ceiling := INF
	for at: Vector3 in [feet, feet + ahead]:
		var hit := _cast(at + Vector3.UP * 0.9, at + Vector3.UP * 2.7)
		if not hit.is_empty():
			ceiling = minf(ceiling, (hit["position"] as Vector3).y - feet.y)
	_duck_goal = clampf((2.42 - ceiling) / 0.45, 0.0, 1.0)
	var right := global_basis.x
	var room := Vector2(SIDE_REACH, SIDE_REACH)
	for at: Vector3 in [feet, feet + ahead]:
		var chest := at + Vector3.UP * 1.35
		for side in 2:
			var way := right * (-1.0 if side == 0 else 1.0)
			var hit := _cast(chest, chest + way * SIDE_REACH)
			if not hit.is_empty():
				room[side] = minf(room[side], chest.distance_to(hit["position"] as Vector3))
			elif at == feet and not _has_floor(feet + way * 1.0):
				room[side] = minf(room[side], 0.9)
	_room = room
	_floor_behind = _has_floor(feet + global_basis.z * 1.1)
	_squeeze_goal = clampf((0.75 - minf(room.x, room.y)) / 0.25, 0.0, 1.0)


func _has_floor(at: Vector3) -> bool:
	return not _cast(at + Vector3.UP * 0.6, at + Vector3.DOWN * 1.2).is_empty()


func _layer_body(delta: float) -> void:
	var soft := 1.0 - exp(-7.0 * delta)
	_duck = lerpf(_duck, _duck_goal, soft)
	_squeeze = lerpf(_squeeze, _squeeze_goal if state != State.ATTACK else 0.0, soft)
	# biodra w stronę ruchu, tułów zostaje twarzą do celu
	var v := global_basis.inverse() * Vector3(velocity.x, 0.0, velocity.z)
	var want := 0.0
	if v.length() > 0.3 and v.z < 0.35 * v.length() and state != State.ATTACK:
		want = clampf(atan2(-v.x, -v.z) * 0.62, -0.9, 0.9)
	_hip = lerpf(_hip, want, 1.0 - exp(-6.0 * delta))
	if absf(_hip) > 0.001:
		var p := _idx[&"Pelvis"] as int
		skeleton.set_bone_pose_rotation(p, (Basis(Vector3.UP, _hip) * Basis(skeleton.get_bone_pose_rotation(p))).get_rotation_quaternion())
		_turn_bone(&"Waist", Basis(Vector3.UP, -_hip * 0.5))
		_turn_bone(&"Torso", Basis(Vector3.UP, -_hip * 0.5))
	if _duck > 0.01:
		_turn_bone(&"Waist", Basis(Vector3.RIGHT, -0.52 * _duck))
		_turn_bone(&"Torso", Basis(Vector3.RIGHT, -0.30 * _duck))
		_turn_bone(&"Neck", Basis(Vector3.RIGHT, 0.28 * _duck))
		_turn_bone(&"Head", Basis(Vector3.RIGHT, 0.45 * _duck))
	if _squeeze > 0.01:
		_turn_bone(&"Waist", Basis(Vector3.UP, 0.25 * _squeeze))
		_turn_bone(&"Torso", Basis(Vector3.UP, 0.50 * _squeeze))
		_turn_bone(&"Head", Basis(Vector3.UP, -0.70 * _squeeze))
	# wstrząs po trafieniu: tłumiona sprężyna
	if delta > 0.0:
		_jolt_vel += (-_jolt * 170.0 - _jolt_vel * 17.0) * delta
		_jolt += _jolt_vel * delta
	if _jolt.length() > 0.002:
		_turn_bone(&"Torso", Basis.from_euler(_jolt * 0.6))
		_turn_bone(&"Head", Basis.from_euler(_jolt * 0.9))
	_layer_lead(delta)
	_layer_look(delta)


## Górna połowa ciała obraca się ku graczowi przed ogonem i biodrami, także gdy ciało jeszcze dokręca.
func _layer_lead(delta: float) -> void:
	var a := _to_target_angle() if state in [State.CHASE, State.ATTACK] else 0.0
	var want := signf(a) * clampf(absf(a) - LEAD_DEAD, 0.0, LEAD_MAX)
	_lead = lerpf(_lead, want, 1.0 - exp(-14.0 * delta))
	if absf(_lead) > 0.003:
		_turn_bone(&"Waist", Basis(Vector3.UP, _lead * 0.45))
		_turn_bone(&"Torso", Basis(Vector3.UP, _lead * 0.55))


## Głowa i szyja pilnują gracza. W pościgu i ataku poprawka skrętu liczy się od tego, gdzie głowę zostawił
## klip i warstwy ciała, więc twarz patrzy na gracza przy każdym ruchu; pochylenie w uderzeniu prowadzi klip.
func _layer_look(delta: float) -> void:
	var yaw := 0.0
	var pitch := 0.0
	var fighting := state in [State.CHASE, State.ATTACK]
	var eager := fighting or (alertness != null and alertness.is_watching())
	if eager and target != null and is_instance_valid(target):
		var head := global_position + Vector3(0.0, 2.0 - 0.3 * _duck, 0.0)
		var to := global_basis.inverse() * (target.global_position + Vector3(0.0, 1.5, 0.0) - head)
		var weight := 1.0
		if state == State.ATTACK:
			weight = 0.6 if attack_phase == &"windup" else 0.0
		if fighting:
			var face := global_basis.inverse() * _bone_forward(&"Head")
			yaw = clampf(angle_difference(atan2(-face.x, -face.z), atan2(-to.x, -to.z)), -1.4, 1.4)
		else:
			yaw = clampf(atan2(-to.x, -to.z), -0.95, 0.95) if to.z < 0.6 else 0.0
		pitch = clampf(atan2(to.y, Vector2(to.x, to.z).length()), -0.6, 0.35) * weight
	_look_yaw = lerpf(_look_yaw, yaw, 1.0 - exp(-(20.0 if fighting else 8.0) * delta))
	_look_pitch = lerpf(_look_pitch, pitch, 1.0 - exp(-8.0 * delta))
	if absf(_look_yaw) + absf(_look_pitch) > 0.003:
		var share := Vector2(0.4, 0.6) if fighting else Vector2(0.35, 0.6)
		_turn_bone(&"Neck", Basis(Vector3.UP, _look_yaw * share.x) * Basis(Vector3.RIGHT, _look_pitch * 0.35))
		_turn_bone(&"Head", Basis(Vector3.UP, _look_yaw * share.y) * Basis(Vector3.RIGHT, _look_pitch * 0.6))


## Przód kości w świecie (w spoczynku zgodny z -Z węzła).
func _bone_forward(bone: StringName) -> Vector3:
	var i: int = _idx[bone]
	var rest := skeleton.get_bone_global_rest(i).basis.orthonormalized()
	var at_rest := skeleton.global_basis.inverse() * (-global_basis.z)
	return skeleton.global_basis * (skeleton.get_bone_global_pose(i).basis.orthonormalized() * (rest.inverse() * at_rest))


# --- ogon -------------------------------------------------------------------------------------------

static func _heading(angle: float) -> Vector3:
	return Vector3(sin(angle), 0.0, cos(angle))


## Składa ogon: kierunki z klipu na krzywej ciągniętego śladu, wysokości z klipu nad prawdziwym gruntem.
## `drag`: docelowy udział śladu (zwinięcie i bicie ogonem prowadzi sam klip).
func _solve_tail(delta: float, drag: float) -> void:
	var to_world := skeleton.global_transform
	var body_yaw := atan2(to_world.basis.z.x, to_world.basis.z.z)
	var turn := Basis(Vector3.UP, body_yaw)
	var pelvis := skeleton.get_bone_global_pose(_idx[&"Pelvis"])
	# kierunki, wzniosy i wysokości z klipu (układ postaci)
	var bases: Array[Basis] = []
	var psi := PackedFloat32Array()
	var elev := PackedFloat32Array()
	var height := PackedFloat32Array()
	psi.resize(TAIL_COUNT)
	elev.resize(TAIL_COUNT)
	height.resize(TAIL_COUNT + 1)
	var g := pelvis
	var at := pelvis.origin
	height[0] = at.y
	var last := _hip
	for i in TAIL_COUNT:
		g = g * Transform3D(Basis(skeleton.get_bone_pose_rotation(_tail[i])), skeleton.get_bone_rest(_tail[i]).origin)
		var b := g.basis.orthonormalized()
		bases.append(b)
		var d := b.y
		last = last + angle_difference(last, atan2(d.x, d.z)) if Vector2(d.x, d.z).length() > 0.08 else last
		psi[i] = last
		elev[i] = asin(clampf(d.y, -1.0, 1.0))
		at += d * _len[i]
		height[i + 1] = at.y
	# w ciasnym przejściu fala jest węższa
	_narrow = lerpf(_narrow, clampf((2.4 - _room.x - _room.y) / 0.8, 0.0, 1.0), 1.0 - exp(-4.0 * delta))
	if _narrow > 0.01 and drag > 0.0:
		for i in range(1, TAIL_COUNT):
			psi[i] = lerpf(psi[i], _hip, 0.5 * _narrow)
	_drag_w = move_toward(_drag_w, drag, delta / (0.35 if drag < _drag_w else 0.5))
	var rel := _drag_trail(delta, to_world * pelvis.origin, body_yaw + _hip)
	# członami od bioder: kierunek, grunt pod końcem członu, wznios
	var p := to_world * pelvis.origin
	var floor_y := global_position.y
	_joints[0] = p
	var parent := turn * pelvis.basis.orthonormalized()
	var dodge := 0.0
	for i in TAIL_COUNT:
		var way := body_yaw + psi[i] + rel[i] * _drag_w + dodge
		if i >= 1 and not is_dead and not (_far and _narrow < 0.05):
			var turned := _way_round(p, way, _len[i] * cos(elev[i]), i)
			dodge = (dodge + turned) * 0.75
			way += turned
		var flat := p + _heading(way) * _len[i] * cos(elev[i])
		var ground := _ground_at(i + 1, flat, floor_y, delta)
		var rise := clampf((ground + height[i + 1] - p.y) / _len[i], -0.985, 0.985)
		if rise < -0.5:  # krótki człon stromo w dół może wejść w krawędź stopnia: zostaje na stopniu, spada dopiero za nim
			var mid := p + (_heading(way) * _len[i] * sqrt(1.0 - rise * rise) + Vector3.UP * _len[i] * rise) * 0.5
			var edge := _cast(mid + Vector3.UP * 0.4, mid)
			if not edge.is_empty():
				rise = clampf(rise + 2.0 * ((edge["position"] as Vector3).y - mid.y) / _len[i], -0.985, 0.985)
		var e := asin(rise)
		var axis := Vector3(cos(way), 0.0, -sin(way))
		var world := Basis(axis, elev[i] - e) * Basis(Vector3.UP, angle_difference(body_yaw + _clip_heading(bases[i], psi[i]), way)) * (turn * bases[i])
		skeleton.set_bone_pose_rotation(_tail[i], (parent.inverse() * world).get_rotation_quaternion())
		parent = world
		p += _heading(way) * _len[i] * cos(e) + Vector3.UP * _len[i] * rise
		_joints[i + 1] = p
	_ground_ready = true


## Kierunek członu z klipu (układ postaci); człon prawie pionowy bierze `fallback`.
static func _clip_heading(b: Basis, fallback: float) -> float:
	return atan2(b.y.x, b.y.z) if Vector2(b.y.x, b.y.z).length() > 0.08 else fallback


## Najmniejszy skręt, przy którym człon od `from` w kierunku `way` nie wchodzi w ścianę (0: droga wolna).
func _way_round(from: Vector3, way: float, length: float, i: int) -> float:
	if not _wall_ahead(from, way, length, i):
		return 0.0
	for step: float in [0.25, 0.5, 0.75, 1.0, 1.3]:
		for sg: float in [_dodge_side, -_dodge_side]:
			if not _wall_ahead(from, way + sg * step, length, i):
				_dodge_side = sg
				return sg * step
	return 0.0


func _wall_ahead(from: Vector3, way: float, length: float, i: int) -> bool:
	var up := Vector3(0.0, 0.16, 0.0)
	var hit := _cast(from + up, from + up + _heading(way) * (length + lerpf(0.17, 0.03, i / float(TAIL_COUNT))))
	return not hit.is_empty() and absf((hit["normal"] as Vector3).y) < 0.5


## Ślad: każdy człon ciągnięty za poprzednim, ze zgięciem ograniczonym jak kręgosłup, odsuwany od ścian.
## Zwraca odchylenie kierunku każdego członu od osi bioder.
func _drag_trail(delta: float, hips: Vector3, back_yaw: float) -> PackedFloat32Array:
	var rel := PackedFloat32Array()
	rel.resize(TAIL_COUNT)
	var start := hips + _heading(back_yaw) * 0.215
	var count := TAIL_COUNT - DRAG_FROM + 1
	if _trail.size() != count or _drag_w <= 0.001 or _trail[0].distance_to(start) > 2.0:
		_trail.resize(count)
		_trail[0] = start
		for k in range(1, count):
			_trail[k] = _trail[k - 1] + _heading(back_yaw) * _len[DRAG_FROM + k - 1] * 0.95
		return rel
	var v := Vector3(velocity.x, 0.0, velocity.z)
	var pushing := clampf(v.dot(_heading(back_yaw)) / 1.5, 0.0, 1.0)  # cofa się: ogon prostuje się i idzie przodem
	var stiff := (0.35 + 5.0 * pushing) * delta
	_trail[0] = start
	var prev := back_yaw
	var sum := 0.0
	for k in range(1, count):
		var from := _trail[k - 1]
		var length := _len[DRAG_FROM + k - 1] * 0.95
		var to := _trail[k] - from
		to.y = 0.0
		var bend := angle_difference(prev, atan2(to.x, to.z)) if to.length_squared() > 0.0001 else 0.0
		bend -= bend * minf(stiff, 1.0)
		var limit := 0.42 if k < 4 else 0.52
		bend = clampf(bend, -limit, limit)
		bend += _way_round(from, prev + bend, length, DRAG_FROM + k - 1)
		var next := from + _heading(prev + bend) * length
		if (k + _tick_i) % 2 == 0:
			next = _off_walls(from, next, k)
			var moved := next - from
			bend = clampf(angle_difference(prev, atan2(moved.x, moved.z)), -limit * 1.4, limit * 1.4)
			next = from + _heading(prev + bend) * length
		next.y = _joints[mini(DRAG_FROM + k, TAIL_COUNT)].y
		_trail[k] = next
		prev += bend
		sum += bend
		rel[DRAG_FROM + k - 1] = sum
	return rel


## Odsunięcie członu od ściany: na wprost i na boki (szerokość fali z promieniem ciała).
func _off_walls(from: Vector3, to: Vector3, k: int) -> Vector3:
	var up := Vector3(0.0, 0.14, 0.0)
	var a := Vector3(from.x, maxf(from.y, to.y), from.z) + up
	var b := Vector3(to.x, a.y - up.y, to.z) + up
	var margin := lerpf(0.24, 0.30, clampf(k / 6.0, 0.0, 1.0)) if k < 9 else 0.22
	var hit := _cast(a, b + (b - a).normalized() * 0.1)
	if not hit.is_empty() and absf((hit["normal"] as Vector3).y) < 0.5:
		var n := hit["normal"] as Vector3
		n.y = 0.0
		to += n.normalized() * (margin + 0.1)
		return to
	var side := (b - a).cross(Vector3.UP).normalized()
	for sg: float in [-1.0, 1.0]:
		hit = _cast(b, b + side * sg * margin)
		if not hit.is_empty() and absf((hit["normal"] as Vector3).y) < 0.5:
			var gap := b.distance_to(hit["position"] as Vector3)
			to -= side * sg * (margin - gap) * 0.7
	return to


## Wysokość gruntu pod końcem członu. Zmienia się z ograniczoną prędkością (stopień nie szarpie, a na zboczu człon
## nadąża za gruntem). Z daleka promień co drugą klatkę; bez trafienia (krawędź przepaści) wysokość poprzedniego członu.
func _ground_at(i: int, at: Vector3, body_y: float, delta: float) -> float:
	if not _ground_ready:
		_ground[i] = body_y
	if not is_inside_tree() or (_ground_ready and _far and (i + _tick_i) % 2 == 1):
		return _ground[i]
	var from := _ground[i - 1] if i > 1 else body_y
	var hit := _cast(Vector3(at.x, from + 0.7, at.z), Vector3(at.x, from - 1.1, at.z))
	var y := from
	if not hit.is_empty() and (hit["normal"] as Vector3).y > 0.4:
		y = (hit["position"] as Vector3).y
	if not _ground_ready or delta <= 0.0:
		_ground[i] = y
	else:
		_ground[i] = move_toward(_ground[i], y, (2.0 + 1.3 * Vector2(velocity.x, velocity.z).length()) * delta * (2.0 if _far else 1.0))
	return _ground[i]


## Końce członów ogona w świecie (testy, diagnostyka).
func tail_points() -> PackedVector3Array:
	return _joints.duplicate()


# --- dźwięk -----------------------------------------------------------------------------------------

func _sound(key: StringName, volume_db: float, pitch: float) -> void:
	if not is_inside_tree():
		return
	if _sfx == null:
		_sfx = AudioStreamPlayer3D.new()
		_sfx.name = "WezoludzSFX"
		_sfx.max_distance = 30.0
		_sfx.unit_size = 4.0
		_sfx.position = Vector3(0.0, 0.6, 0.0)
		add_child(_sfx)
	_sfx.stream = load(SFX[key]) as AudioStream
	_sfx.volume_db = volume_db
	_sfx.pitch_scale = pitch * _rng.randf_range(0.94, 1.06)
	_sfx.play()


## Szelest łusek o ziemię w rytmie fali (nagranie z projektu), cichszy przy wolnym ruchu.
func _tick_scrape(delta: float) -> void:
	var speed := Vector2(velocity.x, velocity.z).length()
	if speed < 0.4 or state == State.ATTACK:
		return
	_scrape_t -= delta * speed
	if _scrape_t <= 0.0:
		_scrape_t = 0.85
		_sound(&"scrape", lerpf(-22.0, -12.0, clampf(speed / 4.4, 0.0, 1.0)), 0.55)


## Syk zapowiedzi i ostrzeżenia (MonsterAwareness.growl): nagranie oddechu z projektu z odciętymi niskimi tonami.
static func hiss() -> AudioStreamWAV:
	return load(HISS) as AudioStreamWAV
