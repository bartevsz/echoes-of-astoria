class_name ArenaMonster
extends CharacterBody3D

## Bazowy potwor areny treningowej (ghul, topielec): wlasny CharacterBody3D z modelem z jednej siatki na szkielecie
## (assets/models/monsters/*.glb, kosci w stawach; generator assets/blender/generate_monsters.py) animowanym
## proceduralnie w _animate(): obroty liczone sa na wezlach posrednich (`parts`) i przepisywane na kosci. Nogi prowadzi
## monster_gait.gd (stopa podporowa stoi na gruncie, IK; poza skokiem, zanurzeniem i smiercia), czuwanie monster_idle.gd,
## spokojne zajecia na posterunku monster_calm.gd; plachty przepaski ustepuja przed udami. Kontrakt walki jak u zwierzat
## i wrogow: grupa "enemies" (cel broni gracza), take_hit(damage, attacker_id, is_heavy, direction[, attacker, melee]),
## enemy_level / current_hp / max_hp / is_dead (PerkCombat.target_level, kill_xp, on_target_killed),
## obrazenia gracza przez PlayerController.take_hit (blok, i-frames, redukcje Budowy i perki dzialaja jak u wrogow AI).
## Brak pola species_id: XP idzie krzywa poziomu wroga (CharacterProgression.kill_xp).
## Konkretne ataki: monster_ghul.gd, monster_topielec.gd. Dane: data/monsters.json (TODO(blocker: B42)).
## TODO(blocker: B53): sylwetki z konceptow sa zgarbione i dlugorekie — pysk i szpony wystaja ok. 0,5-0,6 m przed
## srodek (kapsula: promien 0,42 / 0,55), a ghul ma 1,39 m przy kapsule 1,55 m. Kapsuly i zasiegi z data/monsters.json
## zostaly bez zmian; czy dopasowac je do nowych modeli — decyzja projektowa.

signal died(monster: ArenaMonster)
signal attack_started(key: StringName)
signal attack_landed(key: StringName, damage: float)
## Początek zamachu (dźwięk zapowiedzi): klucz ataku z data/monsters.json i czas do uderzenia w sekundach.
signal attack_telegraph(kind: StringName, time_to_hit: float)

enum State { IDLE, CHASE, ATTACK, STAGGER, DEAD }

const DATA_PATH := "res://data/monsters.json"
const HIT_FLASH_SHADER_PATH := "res://shaders/hit_flash.gdshader"
const HIT_FLASH_DURATION: float = 0.14
const MonsterRagdoll := preload("res://scripts/ai/monster_ragdoll.gd")
const MonsterGait := preload("res://scripts/ai/monster_gait.gd")
const MonsterIdle := preload("res://scripts/ai/monster_idle.gd")
const MonsterCalm := preload("res://scripts/ai/monster_calm.gd")
const GroundMark := preload("res://scripts/ai/monster_ground_mark.gd")
## Kolory zawiesiny znaczników na ziemi.
const MARK_WATER := Color(0.42, 0.4, 0.28)
const MARK_DUST := Color(0.5, 0.36, 0.26)
const GROUP_CORPSE := &"feedable_corpse"
const GROUP_MONSTERS := &"arena_monsters"
const PART_NAMES: Array[StringName] = [
	&"Pelvis", &"Torso", &"Head", &"Jaw", &"ArmL", &"ForeL", &"ArmR", &"ForeR",
	&"LegL", &"ShinL", &"LegR", &"ShinR", &"FootL", &"FootR", &"ClothF", &"ClothB",
]
## Wezly ruchu wtornego: ich obrot wynika z ud, podudzi i gruntu, nie z pozy.
const SECONDARY_PARTS: Array[StringName] = [&"FootL", &"FootR", &"ClothF", &"ClothB"]

static var _cfg: Dictionary = {}
static var _next_id: int = 5000

var kind: StringName = &""
var kind_cfg: Dictionary = {}
var enemy_level: int = 1
var max_hp: float = 1.0
var current_hp: float = 1.0
var is_dead: bool = false
var attacker_id: int = 5000
var state: State = State.IDLE
var target: PlayerController = null
var hits_taken: int = 0
var corpse_time: float = 0.0
## Mnoznik predkosci z efektow statusu (jak u gracza i zwierzat).
var status_speed_scale: float = 1.0
## Aktywny atak: klucz, czas od startu i faza (ustawiane przez podklasy).
var attack_key: StringName = &""
var attack_t: float = 0.0
var attack_phase: StringName = &""
## Licznik trafien gracza wedlug ataku (diagnostyka, testy).
var attacks_landed: Dictionary = {}
var attacks_started: Dictionary = {}
var last_damage_dealt: float = 0.0
var damage_taken_mult: float = 1.0
## false: potwor sam nie wybiera atakow (testy i debug); start_attack() nadal dziala.
var autonomous: bool = true
## Mieszkaniec, nie przeciwnik (data/monsters.json -> friendly): nie wypatruje gracza i nie jest celem broni.
var friendly: bool = false
## Tylko potwory z markerów świata (EnemyDirector): posterunek, czujność i reżyser. Na arenach null.
var post: MonsterPost = null
var alertness: MonsterAwareness = null
var director: EnemyDirector = null
var spawn_record: int = -1

var visual: Node3D = null
## Wezly posrednie o nazwach kosci (hierarchia i polozenia jak w szkielecie) — na nich liczona jest animacja.
var parts: Dictionary = {}
var skeleton: Skeleton3D = null
var _bone_of: Dictionary = {}
## Puste wezly modelu (Marker_*): usta, oczy, szpony.
var markers: Dictionary = {}
var _foot_rest_y: float = 0.0
var _rest_rot: Dictionary = {}
var _cur_pose: Dictionary = {}
var _body_cur: Vector3 = Vector3.ZERO  # y (przesuniecie), x (pochylenie), z (przechyl)
var _flash_meshes: Array[MeshInstance3D] = []
var _flash_mat: ShaderMaterial = null
var _flash_time: float = 0.0
var _telegraph_light: OmniLight3D = null
var _telegraph_goal: float = 0.0
var _marks: Array[Node3D] = []

var _rng := RandomNumberGenerator.new()
var _clock: float = 0.0
var _gait: float = 0.0
var _desired_vel: Vector3 = Vector3.ZERO
var _scripted_motion: bool = false
## Krok z IK (null: sylwetka bez pary nóg), czuwanie i spokojne zajęcia na posterunku.
var gait: MonsterGait = null
var idle: MonsterIdle = MonsterIdle.new()
var calm: MonsterCalm = MonsterCalm.new()
## Wycofanie po ataku: pozostały czas odchodzenia i czekania w odstępie [s] (dane: withdraw gatunku).
var _withdraw_t: float = 0.0
var _hold_t_away: float = 0.0
var _blocked_t: float = 0.0
var withdrawals: int = 0
var _shift_cur: Vector3 = Vector3.ZERO
var _look: Vector2 = Vector2.ZERO
var _knock_vel: Vector3 = Vector3.ZERO
## Odrzut dołożony do velocity w poprzedniej klatce i prędkość po ruchu (żeby go zdjąć, a nie sumować).
var _knock_applied: Vector3 = Vector3.ZERO
var _slid_vel: Vector3 = Vector3.ZERO
var _cd: Dictionary = {}
var _attack_gap: float = 0.0
var _poise: float = 0.0
var _poise_delay: float = 0.0
var _flinch_t: float = 0.0
var _stagger_t: float = 0.0
var _last_hit_dir: Vector3 = Vector3.ZERO
var _fall_sign: float = 1.0
## Ragdoll po śmierci (budowany przy pierwszej śmierci); null albo nieaktywny = poza proceduralna.
var ragdoll: MonsterRagdoll = null
var _last_hit_heavy: bool = false
var _death_t: float = 0.0
var _stuck_t: float = 0.0
var _unstick_t: float = 0.0
var _unstick_side: float = 1.0
var _strafe_side: float = 1.0
var _strafe_t: float = 0.0
var _built: bool = false
var _find_t: float = 0.0


# --- przygotowanie przy wczytaniu świata ----------------------------------------------------------------

## Skrypty i modele trzymane w pamięci po prewarm().
static var _warm: Dictionary = {}


## Praca pierwszego pojawienia się potwora (wczytanie skryptu i modelu z teksturami, jedna instancja, siatki
## i materiały znaczników oraz plwociny) wykonana raz przy wczytaniu świata. Nie dodaje nic do drzewa.
## Wywołuje scripts/world/perf_prewarm.gd. Zwraca liczbę przygotowanych gatunków (0 przy kolejnym wywołaniu).
static func prewarm() -> int:
	var count := 0
	for k in kinds():
		if _warm.has(k):
			continue
		var kc := kind_config(k)
		var script := load(String(kc["script"])) as GDScript
		var packed := load(String(kc.get("model", ""))) as PackedScene
		if script == null or packed == null:
			continue
		var m := script.new() as ArenaMonster
		m.kind = k
		m._ensure_built()
		m.free()
		_warm[k] = [script, packed]
		count += 1
	# Znaczniki na ziemi: promienie, style i kolory jak w monster_ghul.gd i monster_topielec.gd.
	var atk_ghul: Dictionary = kind_config(&"ghul").get("attacks", {})
	var atk_drowner: Dictionary = kind_config(&"topielec").get("attacks", {})
	var r_ghul := float((atk_ghul.get("pounce", {}) as Dictionary).get("land_radius", 1.9))
	var r_burst := float((atk_drowner.get("submerge", {}) as Dictionary).get("burst_radius", 2.3))
	for r: float in [r_ghul, 1.4, r_burst]:
		_mark_mesh(r)
	_mark_material(MARK_DUST, GroundMark.STYLE_DUST)
	_mark_material(MARK_WATER, GroundMark.STYLE_WATER)
	GroundMark.prewarm(GroundMark.STYLE_DUST, r_ghul)
	GroundMark.prewarm(GroundMark.STYLE_WATER, 1.4)
	GroundMark.prewarm(GroundMark.STYLE_WATER, r_burst)
	MonsterCalm.Fx.prewarm()
	MonsterProjectile._spit_mesh()
	return count


# --- dane -------------------------------------------------------------------------------------------

static func config() -> Dictionary:
	if _cfg.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
		if parsed is Dictionary:
			_cfg = parsed
		else:
			push_error("ArenaMonster: nie mozna wczytac %s" % DATA_PATH)
	return _cfg


static func kinds() -> Array[StringName]:
	var out: Array[StringName] = []
	for k in config().keys():
		if (config()[k] is Dictionary) and (config()[k] as Dictionary).has("script"):
			out.append(StringName(k))
	return out


static func kind_config(k: StringName) -> Dictionary:
	return config().get(String(k), {}) as Dictionary


static func common(key: String, fallback: float) -> float:
	return float((config().get("common", {}) as Dictionary).get(key, fallback))


## HP potwora: tabela przeciwnika (poziomy 1-30, HpScaling) x mnoznik gatunku.
static func hp_for_level(k: StringName, level: int) -> float:
	return roundf(HpScaling.enemy_max_hp(level) * float(kind_config(k).get("hp_mult", 1.0)))


## Tworzy potwora danego gatunku (skrypt z data/monsters.json), dodaje do `parent` i ustawia go na polu walki.
static func spawn(parent: Node, k: StringName, pos: Vector3, yaw: float, level: int, seed_value: int = 1) -> ArenaMonster:
	var kc := kind_config(k)
	if kc.is_empty():
		push_error("ArenaMonster: nieznany gatunek %s" % String(k))
		return null
	var m := (load(String(kc["script"])) as GDScript).new() as ArenaMonster
	m.kind = k
	m.name = "%s_%d" % [String(k).capitalize(), _next_id + 1]
	parent.add_child(m)
	m.reset_for_spawn(pos, yaw, level, seed_value)
	return m


func _init() -> void:
	_next_id += 1
	attacker_id = _next_id


func _ready() -> void:
	_ensure_built()
	add_child(MonsterTelegraph.new())


func _ensure_built() -> void:
	if _built or kind == &"":
		return
	_built = true
	kind_cfg = kind_config(kind)
	collision_layer = 4
	collision_mask = 1 | 4
	floor_max_angle = deg_to_rad(float(kind_cfg.get("max_slope_deg", 45.0)))
	var shape := CapsuleShape3D.new()
	shape.radius = float(kind_cfg.get("capsule_radius", 0.45))
	shape.height = float(kind_cfg.get("capsule_height", 1.7))
	var cs := CollisionShape3D.new()
	cs.name = "CollisionShape3D"
	cs.shape = shape
	cs.position = Vector3(0.0, shape.height * 0.5, 0.0)
	add_child(cs)
	visual = Node3D.new()
	visual.name = "Visual"
	add_child(visual)
	var packed := load(String(kind_cfg.get("model", ""))) as PackedScene
	if packed != null:
		var model := packed.instantiate() as Node3D
		model.name = "Model"
		var sc := float(kind_cfg.get("model_scale", 1.0))
		model.scale = Vector3.ONE * sc
		visual.add_child(model)
		_build_part_nodes(model)
		_attach_hit_flash(model)
		_foot_rest_y = _lowest_foot_y()
		if _uses_leg_ik():
			gait = MonsterGait.new(self, kind_cfg.get("gait", {}))
	else:
		push_error("ArenaMonster: brak modelu %s" % String(kind_cfg.get("model", "")))
	_telegraph_light = OmniLight3D.new()
	_telegraph_light.name = "TelegraphLight"
	_telegraph_light.position = Vector3(0.0, float(kind_cfg.get("hit_center_y", 1.0)), 0.0)
	_telegraph_light.omni_range = 5.0
	_telegraph_light.light_energy = 0.0
	_telegraph_light.shadow_enabled = false
	add_child(_telegraph_light)


## Wezly posrednie dla kosci: te same nazwy, rodzice i polozenia (kosci nie maja obrotu spoczynkowego).
## Puste markery (usta, oczy, szpony) przechodza z kosci na te wezly, zeby ich pozycja byla aktualna od razu.
func _build_part_nodes(model: Node3D) -> void:
	var found := model.find_children("*", "Skeleton3D", true, false)
	if found.is_empty():
		push_error("ArenaMonster: model %s bez szkieletu" % String(kind_cfg.get("model", "")))
		return
	skeleton = found[0] as Skeleton3D
	var proxy_root := Node3D.new()
	proxy_root.name = "Bones"
	proxy_root.transform = skeleton.transform
	skeleton.get_parent().add_child(proxy_root)
	var nodes: Array[Node3D] = []
	for i in skeleton.get_bone_count():
		var node := Node3D.new()
		node.name = skeleton.get_bone_name(i)
		node.transform = skeleton.get_bone_rest(i)
		var up := skeleton.get_bone_parent(i)
		(proxy_root if up < 0 else nodes[up]).add_child(node)
		nodes.append(node)
		var pn := StringName(skeleton.get_bone_name(i))
		if pn in PART_NAMES:
			parts[pn] = node
			_bone_of[pn] = i
			_rest_rot[pn] = node.rotation
			_cur_pose[pn] = Vector3.ZERO
	for n in model.find_children("Marker_*", "Node3D", true, false):
		var marker := n as Node3D
		var attach := marker.get_parent() as BoneAttachment3D
		var local := marker.transform
		var bone := -1
		if attach != null:
			bone = skeleton.find_bone(attach.bone_name)
		elif marker is BoneAttachment3D:
			bone = skeleton.find_bone((marker as BoneAttachment3D).bone_name)
		if bone < 0:
			push_error("ArenaMonster: marker %s bez kosci" % marker.name)
			continue
		var empty := Node3D.new()
		empty.name = marker.name
		empty.transform = local
		nodes[bone].add_child(empty)
		markers[StringName(marker.name)] = empty


func _sync_skeleton() -> void:
	if skeleton == null:
		return
	for pn in _bone_of:
		skeleton.set_bone_pose_rotation(_bone_of[pn], (parts[pn] as Node3D).quaternion)


func _attach_hit_flash(root_node: Node) -> void:
	if ResourceLoader.exists(HIT_FLASH_SHADER_PATH):
		_flash_mat = ShaderMaterial.new()
		_flash_mat.shader = load(HIT_FLASH_SHADER_PATH) as Shader
	if _flash_mat == null:
		return
	for n in root_node.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		mi.material_overlay = _flash_mat
		mi.set_instance_shader_parameter("flash_amount", 0.0)
		_flash_meshes.append(mi)


func _set_flash(amount: float) -> void:
	for mi in _flash_meshes:
		if is_instance_valid(mi):
			mi.set_instance_shader_parameter("flash_amount", amount)


func _tick_flash(delta: float) -> void:
	if _flash_time > 0.0:
		_flash_time -= delta
		_set_flash(clampf(_flash_time / HIT_FLASH_DURATION, 0.0, 1.0))


## Przygotowanie (tez ponowne): pozycja, poziom, pelne HP i czysty stan.
func reset_for_spawn(pos: Vector3, yaw: float, level: int, seed_value: int = 1) -> void:
	_ensure_built()
	enemy_level = clampi(level, HpScaling.ENEMY_MIN_LEVEL, HpScaling.ENEMY_MAX_LEVEL)
	max_hp = hp_for_level(kind, enemy_level)
	current_hp = max_hp
	_rng.seed = seed_value + attacker_id
	is_dead = false
	state = State.IDLE
	attack_key = &""
	attack_t = 0.0
	attack_phase = &""
	post = null
	alertness = null
	attacks_landed.clear()
	attacks_started.clear()
	hits_taken = 0
	corpse_time = 0.0
	_death_t = 0.0
	_cd.clear()
	_attack_gap = 0.0
	_poise = max_hp * common("poise_pct", 0.14)
	_poise_delay = 0.0
	_flinch_t = 0.0
	_stagger_t = 0.0
	_knock_vel = Vector3.ZERO
	_knock_applied = Vector3.ZERO
	_desired_vel = Vector3.ZERO
	_scripted_motion = false
	damage_taken_mult = 1.0
	status_speed_scale = 1.0
	target = null
	friendly = false
	global_position = pos
	rotation = Vector3(0.0, yaw, 0.0)
	velocity = Vector3.ZERO
	collision_layer = 4
	collision_mask = 1 | 4
	if not is_in_group(&"enemies"):
		add_to_group(&"enemies")
	if not is_in_group(GROUP_MONSTERS):
		add_to_group(GROUP_MONSTERS)
	if is_in_group(GROUP_CORPSE):
		remove_from_group(GROUP_CORPSE)
	if has_meta(&"being_eaten"):
		remove_meta(&"being_eaten")
	if ragdoll != null:
		ragdoll.reset()
	_last_hit_heavy = false
	_last_hit_dir = Vector3.ZERO
	for p in _cur_pose.keys():
		_cur_pose[p] = Vector3.ZERO
	_body_cur = Vector3.ZERO
	_shift_cur = Vector3.ZERO
	_look = Vector2.ZERO
	_withdraw_t = 0.0
	_hold_t_away = 0.0
	_blocked_t = 0.0
	withdrawals = 0
	if gait != null:
		gait.reset()
	idle.setup(kind, seed_value + attacker_id)
	calm.setup(kind_cfg.get("calm", {}), seed_value + attacker_id)
	for p in parts.keys():
		(parts[p] as Node3D).rotation = _rest_rot[p]
	_sync_skeleton()
	if visual != null:
		visual.position = Vector3.ZERO
		visual.rotation = Vector3.ZERO
		visual.visible = true
	_clear_marks()
	_telegraph_goal = 0.0
	_set_flash(0.0)
	_on_reset()
	set_physics_process(true)


## Ustawia reżyser świata; spawn() w arenie zostawia potwora wrogim.
func set_friendly(on: bool) -> void:
	friendly = on
	if on:
		remove_from_group(&"enemies")
	elif not is_dead:
		add_to_group(&"enemies")


# --- kontrakt walki -------------------------------------------------------------------------------

func get_hit_center() -> Vector3:
	return global_position + Vector3(0.0, float(kind_cfg.get("hit_center_y", 1.0)), 0.0)


## Najnizsza kostka (FootL/FootR) w ukladzie potwora bez przesuniecia `visual` (z jego pochyleniem).
func _lowest_foot_y() -> float:
	var out := INF
	for pn in [&"FootL", &"FootR"]:
		var foot := parts.get(pn) as Node3D
		if foot != null:
			# zlozenie transformacji lokalnych az do `visual` (dziala takze przed wejsciem do drzewa)
			var xf := foot.transform
			var up := foot.get_parent() as Node3D
			while up != null and up != visual:
				xf = up.transform * xf
				up = up.get_parent() as Node3D
			out = minf(out, (visual.transform.basis * xf.origin).y)
	return 0.0 if out == INF else out


func marker_position(marker: StringName, fallback: Vector3) -> Vector3:
	var n := markers.get(marker) as Node3D
	return n.global_position if n != null else fallback


func get_eye_position() -> Vector3:
	return global_position + Vector3(0.0, float(kind_cfg.get("capsule_height", 1.6)) * 0.9, 0.0)


func is_debuffed() -> bool:
	return false


func frighten(_source: Node, _duration: float) -> bool:
	return false  # potwory sa nieustraszone


func take_hit(damage: float, _from_attacker_id: int, is_heavy: bool, direction: Vector3, attacker: Node = null, _melee: bool = true) -> Dictionary:
	if is_dead:
		return {"dealt": 0.0, "reaction": &"dead", "enemy_id": attacker_id, "remaining_hp": 0.0}
	if friendly or not _is_vulnerable():
		return {"dealt": 0.0, "reaction": &"avoided", "enemy_id": attacker_id, "remaining_hp": current_hp}
	var dealt := maxf(damage, 0.0) * damage_taken_mult
	current_hp = maxf(0.0, current_hp - dealt)
	hits_taken += 1
	_flash_time = HIT_FLASH_DURATION
	_set_flash(1.0)
	var flat := Vector3(direction.x, 0.0, direction.z)
	_last_hit_dir = flat.normalized() if flat.length_squared() > 0.0001 else Vector3.ZERO
	_last_hit_heavy = is_heavy
	if current_hp <= 0.0:
		_die()
		return {"dealt": dealt, "reaction": &"dead", "enemy_id": attacker_id, "remaining_hp": 0.0}
	if attacker is PlayerController and target == null:
		target = attacker as PlayerController
	if state == State.IDLE:
		state = State.CHASE
	calm.interrupt()
	if alertness != null:
		alertness.on_damaged(self)
	_on_damaged(dealt, is_heavy)
	_poise -= dealt * (1.5 if is_heavy else 1.0)
	_poise_delay = common("poise_regen_delay", 1.6)
	var stagger := (is_heavy and bool(common("heavy_stagger", 1.0))) or _poise <= 0.0
	if _poise <= 0.0:
		_poise = max_hp * common("poise_pct", 0.14)
	var reaction := &"flinch"
	if stagger and _can_be_staggered():
		begin_stagger(common("stagger_sec", 0.7))
		reaction = &"stagger"
	else:
		_flinch_t = common("flinch_sec", 0.22)
	if _last_hit_dir != Vector3.ZERO and _can_be_staggered():
		_knock_vel += _last_hit_dir * common("knockback_heavy" if is_heavy else "knockback_light", 1.6)
	return {"dealt": dealt, "reaction": reaction, "enemy_id": attacker_id, "remaining_hp": current_hp}


func knockback(origin: Vector3, strength: float, _trigger_reaction: bool = true) -> void:
	if is_dead or friendly or not _can_be_staggered():
		return
	var dir := global_position - origin
	dir.y = 0.0
	if dir.length_squared() < 0.0001:
		dir = global_transform.basis.z
	_knock_vel += dir.normalized() * strength * 0.5


## Doświadczenie za śmierć przyznaje wywołujący (StatusEffectSystem, PerkCombat.explode), jak u ludzi i zwierząt.
func apply_status_damage(amount: float, _kind: StringName, _source: Node) -> void:
	if is_dead or friendly or amount <= 0.0 or not _is_vulnerable():
		return
	current_hp = maxf(0.0, current_hp - amount)
	if current_hp <= 0.0:
		_die()


func begin_stagger(sec: float) -> void:
	if is_dead:
		return
	_interrupt_attack()
	attack_key = &""
	attack_phase = &""
	state = State.STAGGER
	_stagger_t = sec
	_scripted_motion = false
	_telegraph_goal = 0.0
	_clear_marks()


func _die() -> void:
	if is_dead:
		return
	_interrupt_attack()
	calm.stop()
	is_dead = true
	state = State.DEAD
	attack_key = &""
	attack_phase = &""
	_scripted_motion = false
	_telegraph_goal = 0.0
	_clear_marks()
	if is_in_group(&"enemies"):
		remove_from_group(&"enemies")
	add_to_group(GROUP_CORPSE)
	collision_layer = 0
	collision_mask = 1
	velocity = Vector3.ZERO
	_death_t = 0.0
	corpse_time = 0.0
	if alertness != null:
		alertness.on_damaged(self)
	var fwd := -global_transform.basis.z
	_fall_sign = 1.0 if (_last_hit_dir == Vector3.ZERO or fwd.dot(_last_hit_dir) < 0.0) else -1.0
	if visual != null:
		visual.visible = true
	_on_death()
	_start_ragdoll()
	died.emit(self)


## Ciało jako ragdoll pchnięty w kierunku ciosu (bez kierunku: w tył od patrzenia). Bez ragdolla (wyłączony w
## danych, brak szkieletu) zostaje dotychczasowa poza śmierci.
func _start_ragdoll() -> void:
	var cfg: Dictionary = config().get("ragdoll", {})
	if not bool(cfg.get("enabled", true)) or skeleton == null:
		return
	if ragdoll == null:
		ragdoll = MonsterRagdoll.new(skeleton, cfg)
	var dir := _last_hit_dir
	if dir == Vector3.ZERO:
		dir = Vector3(global_basis.z.x, 0.0, global_basis.z.z).normalized()
	_sync_skeleton()
	ragdoll.start(dir, _last_hit_heavy)


func is_ragdolling() -> bool:
	return ragdoll != null and ragdoll.simulating


## Trup leży w pozie z fizyki (w trakcie symulacji albo po spoczynku).
func _has_ragdoll_pose() -> bool:
	return ragdoll != null and (ragdoll.simulating or ragdoll.frozen)


## Po spoczynku węzeł przechodzi pod ciało: ghul żeruje tam, gdzie trup naprawdę leży.
func _move_to_corpse(pelvis: Vector3) -> void:
	var q := PhysicsRayQueryParameters3D.create(pelvis + Vector3.UP * 0.6, pelvis + Vector3.DOWN * 3.0, 1)
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	global_position = Vector3(pelvis.x, global_position.y if hit.is_empty() else (hit["position"] as Vector3).y, pelvis.z)
	velocity = Vector3.ZERO


## Zjedzony / usuniety trup (ghul zerujacy, czyszczenie areny).
func consume() -> void:
	if is_in_group(GROUP_CORPSE):
		remove_from_group(GROUP_CORPSE)
	# Od razu z listy reżysera: zwolniony węzeł zostawał w niej do następnego przeglądu (0,25 s) i liczenie
	# atakujących sięgało po zwolniony obiekt.
	if director != null and is_instance_valid(director):
		director.forget_monster(self)
	set_physics_process(false)
	queue_free()


func hp_ratio() -> float:
	return current_hp / maxf(max_hp, 0.001)


## Widoczność jak u przeciwników: promień od oczu do tułowia gracza po warstwie świata.
func has_line_of_sight(p: Node3D) -> bool:
	if not is_inside_tree():
		return false
	var q := PhysicsRayQueryParameters3D.create(get_eye_position(), p.global_position + Vector3(0.0, 1.4, 0.0), 1, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return hit.is_empty() or hit.get("collider") == p


# --- haki podklas ---------------------------------------------------------------------------------

func _on_reset() -> void:
	pass


func _on_death() -> void:
	pass


func _on_damaged(_dealt: float, _is_heavy: bool) -> void:
	pass


func _is_vulnerable() -> bool:
	return true


## Nieświadomy gracza (PerkCombat.is_unaware: cios sztyletem z zaskoczenia): posterunek, zajęcie, powrót.
func is_calm() -> bool:
	return not is_dead and state == State.IDLE and (alertness == null or not alertness.is_watching())


## Potwór niewidoczny dla gracza (pod ziemią, w zanurzeniu): paski i oznaczenia HUD gasną do wynurzenia.
func is_concealed() -> bool:
	return false


## Czy nogi prowadzi MonsterGait (stopy na gruncie). Sylwetki bez pary nóg i własny krok gatunku: false.
func _uses_leg_ik() -> bool:
	return MonsterGait.supports(self)


## Ręce i dodatki po ustawieniu nóg (węzły `parts` mają już położenia tej klatki).
func _after_legs(delta: float) -> void:
	idle.after_legs(self)
	calm.after_legs(self, delta)


func _can_be_staggered() -> bool:
	return true


func _choose_attack(_dist: float) -> StringName:
	return &""


func _begin_attack(_key: StringName) -> void:
	pass


## Podklasa prowadzi atak; po zakonczeniu wola end_attack().
func _tick_attack(_delta: float) -> void:
	end_attack(0.0)


func _interrupt_attack() -> void:
	pass


## Pozy ataku: {nazwa_czesci: Vector3 (obrot w radianach, dodawany do pozy spoczynkowej), &"body": Vector3(y, pitch, roll)}.
func _attack_pose() -> Dictionary:
	return {}


func _preferred_distance() -> float:
	return 1.6


func _chase_speed(_dist: float) -> float:
	return float(kind_cfg.get("run_speed", 4.0))


# --- ataki: wspolne ---------------------------------------------------------------------------------

func cooldown_ready(key: StringName) -> bool:
	return float(_cd.get(key, 0.0)) <= 0.0


func set_cooldown(key: StringName, sec: float) -> void:
	_cd[key] = sec


func attack_cfg(key: StringName) -> Dictionary:
	return ((kind_cfg.get("attacks", {}) as Dictionary).get(String(key), {})) as Dictionary


func damage_value(pct: float) -> float:
	return HpScaling.hero_max_hp(enemy_level) * pct


## Rozpoczyna atak (takze wywolywany z testow). Zwraca false, gdy potwor martwy lub w trakcie innej akcji.
func start_attack(key: StringName) -> bool:
	if is_dead or state == State.ATTACK or state == State.STAGGER:
		return false
	if target == null or not is_instance_valid(target) or target.is_dead:
		target = _find_player()
	state = State.ATTACK
	attack_key = key
	attack_t = 0.0
	attack_phase = &"windup"
	attacks_started[key] = int(attacks_started.get(key, 0)) + 1
	if director != null:
		director.note_monster_attack(self)
	_scripted_motion = false
	_begin_attack(key)
	attack_started.emit(key)
	# Atak mógł skończyć się już w _begin_attack (żer bez trupa).
	if attack_key == key:
		var tth := _time_to_hit(key)
		if tth >= 0.0:
			attack_telegraph.emit(key, tth)
	return true


## Czas od startu ataku do uderzenia; < 0: atak bez zapowiedzi na starcie (żer; zasadzka zapowiada się
## dopiero przed wynurzeniem). Nadpisywane przez gatunki.
func _time_to_hit(_key: StringName) -> float:
	return -1.0


func end_attack(cooldown_sec: float) -> void:
	var ended := attack_key
	if attack_key != &"":
		set_cooldown(attack_key, cooldown_sec)
	attack_key = &""
	attack_phase = &""
	attack_t = 0.0
	_scripted_motion = false
	_telegraph_goal = 0.0
	_attack_gap = common("global_attack_gap", 0.7)
	if state == State.ATTACK:
		state = State.CHASE if (target != null and not is_dead) else State.IDLE
		if state == State.CHASE and ended != &"":
			begin_withdraw(ended)


func withdraw_cfg(key: String, fallback: float) -> float:
	return float((kind_cfg.get("withdraw", {}) as Dictionary).get(key, fallback))


## Po ataku z bliska potwór odchodzi poza zasięg broni gracza, twarzą do niego, a potem wraca (TODO(blocker: B254)).
func begin_withdraw(after: StringName) -> void:
	var cfg: Dictionary = kind_cfg.get("withdraw", {})
	if cfg.is_empty() or not String(after) in (cfg.get("after", []) as Array):
		return
	if flat_dist_to_target() >= withdraw_cfg("distance", 4.2):
		return
	_withdraw_t = withdraw_cfg("max_sec", 1.8)
	_hold_t_away = _rng.randf_range(withdraw_cfg("hold_min", 0.5), withdraw_cfg("hold_max", 1.3))
	_blocked_t = 0.0
	withdrawals += 1


func is_withdrawing() -> bool:
	return _withdraw_t > 0.0


## true = w tej klatce potwór odchodzi albo czeka w odstępie. Czas jest ograniczony, więc nie ucieka bez końca.
func _tick_withdraw(dist: float, dir: Vector3, delta: float) -> bool:
	if _withdraw_t > 0.0:
		_withdraw_t -= delta
		_blocked_t = _blocked_t + delta if velocity.length() < 0.4 else 0.0
		if dist >= withdraw_cfg("distance", 4.2) or _blocked_t > 0.45:
			_withdraw_t = 0.0
		else:
			# w stadzie cofa się skośnie, żeby nie wracać jedną kupą z tej samej strony
			var away := -dir + (post.spread_dir(self) if post != null else Vector3.ZERO) * 0.8
			set_walk(away.normalized(), withdraw_cfg("speed", 2.0))
			return true
	if _hold_t_away > 0.0:
		_hold_t_away -= delta
		if dist < withdraw_cfg("react_distance", 2.4):
			_hold_t_away = 0.0  # gracz sam podszedł: koniec czekania
			return false
		_circle(dir, delta)
		return true
	return false


## Krążenie wokół gracza w miejscu, twarzą do niego.
func _circle(dir: Vector3, delta: float) -> void:
	var apart := post.spread_dir(self) if post != null else Vector3.ZERO
	if apart != Vector3.ZERO:
		set_walk(apart, float(kind_cfg.get("walk_speed", 2.0)) * 0.9)
		return
	_strafe_t -= delta
	if _strafe_t <= 0.0:
		_strafe_t = _rng.randf_range(0.8, 1.8)
		_strafe_side = 1.0 if _rng.randf() < 0.5 else -1.0
	set_walk(dir.rotated(Vector3.UP, _strafe_side * PI * 0.5), float(kind_cfg.get("walk_speed", 2.0)) * 0.55)


## Odległość, do której potwór podchodzi: gdy atak z bliska się odnawia, trzyma się poza zasięgiem broni gracza.
func engage_distance() -> float:
	var near := StringName(String((kind_cfg.get("withdraw", {}) as Dictionary).get("close_attack", "")))
	if near != &"" and float(_cd.get(near, 0.0)) > withdraw_cfg("return_lead", 0.8):
		return maxf(_preferred_distance(), withdraw_cfg("distance", 4.2))
	return _preferred_distance()


func set_telegraph(on: bool, color: Color = Color(1.0, 0.25, 0.1)) -> void:
	_telegraph_goal = 1.6 if on else 0.0
	if _telegraph_light != null:
		_telegraph_light.light_color = color


## Trafienie gracza stozkiem przed potworem (jak cios wrecz). Zwraca slownik z PlayerController.take_hit albo {}.
func hit_player_cone(dmg: float, reach: float, arc_cos: float, key: StringName, heavy: bool = false, melee: bool = true) -> Dictionary:
	if target == null or not is_instance_valid(target) or target.is_dead:
		return {}
	var to := target.global_position - global_position
	var dy := absf(to.y)
	to.y = 0.0
	var d := to.length()
	if d > reach + 0.35 or dy > 2.2:
		return {}
	if d > 0.05 and (-global_transform.basis.z).dot(to / d) < arc_cos:
		return {}
	return deal_damage_to_player(dmg, key, heavy, melee, to)


## Zadaje obrazenia graczowi przez wspolny kontrakt take_hit (blok, i-frames, redukcje); `melee`: cios wrecz.
func deal_damage_to_player(dmg: float, key: StringName, heavy: bool, melee: bool, dir: Vector3) -> Dictionary:
	if target == null or not is_instance_valid(target) or target.is_dead:
		return {}
	var res := target.take_hit(dmg, attacker_id, heavy, dir, self, melee)
	var dealt := float(res.get("dealt", 0.0))
	if dealt > 0.0:
		last_damage_dealt = dealt
		attacks_landed[key] = int(attacks_landed.get(key, 0)) + 1
		attack_landed.emit(key, dealt)
	return res


func flat_dir_to_target() -> Vector3:
	if target == null:
		return -global_transform.basis.z
	var d := target.global_position - global_position
	d.y = 0.0
	return d.normalized() if d.length_squared() > 0.0001 else -global_transform.basis.z


func flat_dist_to_target() -> float:
	if target == null:
		return INF
	var d := target.global_position - global_position
	d.y = 0.0
	return d.length()


func face_dir(dir: Vector3, delta: float, rate: float = -1.0) -> void:
	if dir.length_squared() < 0.0001:
		return
	var want := atan2(-dir.x, -dir.z)
	var r := rate if rate > 0.0 else common("turn_rate", 7.0)
	rotation.y = lerp_angle(rotation.y, want, clampf(1.0 - exp(-r * delta), 0.0, 1.0))


## Spokojny obrót (czuwanie, obserwacja, powrót): prędkość kątowa ograniczona, więc stopy nadążają z krokami.
func turn_calm(dir: Vector3, delta: float) -> void:
	if dir.length_squared() < 0.0001:
		return
	var diff := angle_difference(rotation.y, atan2(-dir.x, -dir.z))
	var most := float(kind_cfg.get("calm_turn_rate", 2.4)) * delta
	rotation.y += clampf(diff * clampf(5.0 * delta, 0.0, 1.0), -most, most)


func set_walk(dir: Vector3, speed: float) -> void:
	_desired_vel = Vector3(dir.x, 0.0, dir.z).normalized() * speed * status_speed_scale if dir.length_squared() > 0.0001 else Vector3.ZERO


# --- petla ------------------------------------------------------------------------------------------

func _find_player() -> PlayerController:
	for n in get_tree().get_nodes_in_group(&"player"):
		if n is PlayerController and not (n as PlayerController).is_dead:
			return n as PlayerController
	return null


func _physics_process(delta: float) -> void:
	_clock += delta
	if is_dead:
		_tick_flash(delta)  # inaczej trup po smiertelnym ciosie zostaje czerwony
		_tick_dead(delta)
		if not _has_ragdoll_pose():
			_animate(delta)
		return
	for k in _cd.keys():
		_cd[k] = maxf(0.0, float(_cd[k]) - delta)
	_attack_gap = maxf(0.0, _attack_gap - delta)
	if _poise_delay > 0.0:
		_poise_delay -= delta
	elif _poise < max_hp * common("poise_pct", 0.14):
		_poise = minf(max_hp * common("poise_pct", 0.14), _poise + max_hp * 0.05 * delta)
	_flinch_t = maxf(0.0, _flinch_t - delta)
	_tick_flash(delta)
	if _telegraph_light != null:
		_telegraph_light.light_energy = lerpf(_telegraph_light.light_energy, _telegraph_goal, clampf(delta * 12.0, 0.0, 1.0))
	if target == null or not is_instance_valid(target) or target.is_dead:
		_find_t -= delta
		if _find_t <= 0.0:
			_find_t = 0.25
			target = _find_player()
		else:
			target = null
		if target == null and state != State.IDLE and state != State.STAGGER and state != State.ATTACK:
			state = State.IDLE
	_desired_vel = Vector3.ZERO
	if state != State.IDLE:
		calm.interrupt()
	if post != null and post.tick(self, delta):
		_move(delta)
		post.clamp_to_territory(self)
		_animate(delta)
		return
	match state:
		State.IDLE:
			_tick_idle(delta)
		State.CHASE:
			_tick_chase(delta)
		State.ATTACK:
			attack_t += delta
			_tick_attack(delta)
		State.STAGGER:
			_stagger_t -= delta
			if _stagger_t <= 0.0:
				state = State.CHASE if target != null else State.IDLE
	_move(delta)
	if post != null:
		post.clamp_to_territory(self)
	_animate(delta)


func _tick_idle(_delta: float) -> void:
	if post == null and target != null and flat_dist_to_target() <= common("detect_radius", 70.0):
		state = State.CHASE


func _tick_chase(delta: float) -> void:
	if target == null:
		state = State.IDLE
		return
	var dist := flat_dist_to_target()
	var dir := flat_dir_to_target()
	face_dir(dir, delta)
	if calm.holds():
		return  # prostuje się z przysiadu albo znad wody
	if _tick_withdraw(dist, dir, delta):
		return
	if post != null and post.hold_back(self, delta):
		return
	if autonomous and _attack_gap <= 0.0:
		var key := _choose_attack(dist)
		if key != &"" and start_attack(key):
			return
	var want := engage_distance()
	if dist > want:
		var spd := _chase_speed(dist)
		var steer := dir
		if _unstick_t > 0.0:
			steer = dir.rotated(Vector3.UP, _unstick_side * 1.2)
		set_walk(steer, spd)
	elif dist < want - 0.5:
		set_walk(-dir, float(kind_cfg.get("walk_speed", 2.0)) * 0.6)
	else:
		_circle(dir, delta)


func _move(delta: float) -> void:
	var g := common("gravity", 14.5)
	# Odrzut to chwilowy dodatek do ruchu: zdjęty przed nowym sterowaniem, droga = v0² / (2 · knockback_decel).
	# Gdy ktoś w międzyczasie nadpisał prędkość (atak, reset), nie ma czego zdejmować.
	if _knock_applied != Vector3.ZERO and velocity.x == _slid_vel.x and velocity.z == _slid_vel.z:
		velocity -= _knock_applied
	_knock_applied = Vector3.ZERO
	if not is_on_floor():
		velocity.y -= g * delta
	else:
		velocity.y = maxf(velocity.y, -0.5)
	if not _scripted_motion:
		var accel := common("accel", 22.0)
		var want := _desired_vel
		# separacja od innych potworow
		for n in get_tree().get_nodes_in_group(GROUP_MONSTERS):
			if n == self or not (n is ArenaMonster) or (n as ArenaMonster).is_dead:
				continue
			var off := global_position - (n as Node3D).global_position
			off.y = 0.0
			var r := common("separation_radius", 1.3)
			if off.length() < r and off.length() > 0.001:
				want += off.normalized() * (r - off.length()) * 3.0
		var hv := Vector3(velocity.x, 0.0, velocity.z)
		# rozruch i hamowanie krokiem gatunku; po ciosie i odrzucie wspólne tarcie
		if state != State.STAGGER and _flinch_t <= 0.0 and _knock_vel == Vector3.ZERO and hv.length() <= float(kind_cfg.get("run_speed", 4.0)) * 1.1:
			accel = float(kind_cfg.get("accel", accel))
		hv = hv.move_toward(want, accel * delta)
		velocity.x = hv.x
		velocity.z = hv.z
	# Prędkość w środku kroku hamowania: droga zgodna z v0² / (2a) przy każdym kroku fizyki.
	var decel := common("knockback_decel", 14.0)
	var knock := _knock_vel.limit_length(maxf(_knock_vel.length() - decel * delta * 0.5, 0.0))
	velocity.x += knock.x
	velocity.z += knock.z
	_knock_vel = _knock_vel.move_toward(Vector3.ZERO, decel * delta)
	var before := global_position
	move_and_slide()
	if knock != Vector3.ZERO:
		if is_on_wall():
			knock = knock.slide(get_wall_normal())
			_knock_vel = _knock_vel.slide(get_wall_normal())
		_knock_applied = Vector3(knock.x, 0.0, knock.z)
	if not _scripted_motion:
		velocity.x = clampf(velocity.x, -12.0, 12.0)
		velocity.z = clampf(velocity.z, -12.0, 12.0)
	_slid_vel = velocity
	# zablokowany w drodze do gracza: obejscie bokiem
	if state == State.CHASE and _desired_vel.length() > 0.5:
		var moved := Vector2(global_position.x - before.x, global_position.z - before.z).length() / maxf(delta, 0.0001)
		if moved < _desired_vel.length() * 0.25:
			_stuck_t += delta
			if _stuck_t > 0.5:
				_stuck_t = 0.0
				_unstick_t = 0.8
				_unstick_side = 1.0 if _rng.randf() < 0.5 else -1.0
		else:
			_stuck_t = 0.0
	_unstick_t = maxf(0.0, _unstick_t - delta)


func _tick_dead(delta: float) -> void:
	_death_t += delta
	if ragdoll != null and ragdoll.tick(delta):
		ragdoll.freeze(_move_to_corpse)
	# Kapsuła martwego porusza się tylko bez ragdolla (ciało fizyczne prowadzą kości).
	if not _has_ragdoll_pose():
		if not is_on_floor():
			velocity.y -= common("gravity", 14.5) * delta
		velocity.x = move_toward(velocity.x, 0.0, 8.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, 8.0 * delta)
		move_and_slide()
	if has_meta(&"being_eaten"):
		corpse_time = 0.0
		return
	corpse_time += delta
	if corpse_time >= common("corpse_sec", 45.0):
		consume()


# --- znaczniki na podlodze (telegrafy) ---------------------------------------------------------------

## Siatki i materiały znaczników wspólne (klucz: promień / kolor), bez nowych zasobów przy każdym ataku.
static var _mark_meshes: Dictionary = {}
static var _mark_materials: Dictionary = {}


## Pudło rzutujące znacznik na teren: wysokość mieści zbocze pod całym kręgiem.
static func _mark_mesh(radius: float) -> BoxMesh:
	var key := snappedf(radius, 0.01)
	var box: BoxMesh = _mark_meshes.get(key)
	if box == null:
		box = BoxMesh.new()
		box.size = Vector3(radius * 2.0, maxf(1.6, radius * 1.5), radius * 2.0)
		_mark_meshes[key] = box
	return box


static func _mark_material(color: Color, style: StringName = GroundMark.STYLE_DUST) -> ShaderMaterial:
	var key := "%s %s" % [style, color.to_html()]
	var mat: ShaderMaterial = _mark_materials.get(key)
	if mat == null:
		mat = GroundMark.material_for(style, color)
		_mark_materials[key] = mat
	return mat


## Animowany znacznik na ziemi (zapowiedź lądowania albo wynurzenia): `style` "water" (wir mętnej wody) albo "dust"
## (pył i cień), `color` lekko barwi zawiesinę, `grow_sec`: przez tyle rośnie do pełnego promienia (czas do uderzenia).
## Czasem życia zarządza podklasa (free_mark) lub _clear_marks(); znacznik gaśnie płynnie.
func make_ground_mark(world_pos: Vector3, radius: float, color: Color, style: StringName = GroundMark.STYLE_DUST, grow_sec: float = 0.8) -> MeshInstance3D:
	var mark := GroundMark.new()
	mark.mesh = _mark_mesh(radius)
	mark.material_override = _mark_material(color, style)
	var host: Node = get_parent() if get_parent() != null else self
	host.add_child(mark)
	mark.setup(world_pos, radius, style, grow_sec)
	_marks.append(mark)
	return mark


func free_mark(mi: Node3D) -> void:
	_marks.erase(mi)
	_close_mark(mi)


func _close_mark(mi: Node3D) -> void:
	if not is_instance_valid(mi):
		return
	if mi is GroundMark and mi.is_inside_tree() and is_inside_tree():
		(mi as GroundMark).close()
	else:
		mi.queue_free()


func _clear_marks() -> void:
	for m in _marks:
		_close_mark(m)
	_marks.clear()


func _exit_tree() -> void:
	for m in _marks:
		if is_instance_valid(m):
			m.queue_free()
	_marks.clear()


# --- animacja proceduralna ----------------------------------------------------------------------------

func _animate(delta: float) -> void:
	if visual == null:
		return
	var rate := clampf(1.0 - exp(-16.0 * delta), 0.0, 1.0)
	var speed := Vector2(velocity.x, velocity.z).length()
	var run_ref := maxf(float(kind_cfg.get("run_speed", 4.0)), 0.1)
	var w := clampf(speed / run_ref, 0.0, 1.0)
	if gait != null:
		_gait = gait.phase * TAU
	else:
		_gait += delta * (3.0 + speed * _gait_rate())
	var quiet := state == State.IDLE and not is_dead and _flinch_t <= 0.0 and (alertness == null or not alertness.is_watching())
	idle.tick(delta, quiet and speed < 0.1 and not calm.is_busy())
	calm.advance(delta)
	var breath := sin(_clock * 2.1)
	var tgt: Dictionary = {}
	var body := Vector3.ZERO
	if is_dead:
		tgt = _dead_pose()
		var k := clampf(_death_t / 0.8, 0.0, 1.0)
		k = 1.0 - pow(1.0 - k, 3.0)
		body = Vector3(_corpse_lift() * k, 1.5 * k * _fall_sign, 0.0)
		for p in PART_NAMES:
			if not tgt.has(p):
				tgt[p] = Vector3.ZERO
		# wiotkie konczyny po upadku
		var sag := k
		tgt[&"ArmL"] = Vector3(0.3 * sag, 0.0, -0.35 * sag)
		tgt[&"ArmR"] = Vector3(0.2 * sag, 0.0, 0.35 * sag)
		tgt[&"LegL"] = Vector3(0.2 * sag, 0.0, -0.15 * sag)
		tgt[&"LegR"] = Vector3(-0.1 * sag, 0.0, 0.18 * sag)
		tgt[&"Head"] = Vector3((0.5 if _fall_sign > 0.0 else 0.35) * sag, 0.0, 0.3 * sag)
		tgt[&"Jaw"] = Vector3(-0.4 * sag, 0.0, 0.0)
		if _fall_sign < 0.0:  # twarza w dol: rece wzdluz ciala, zeby nie wchodzily w podloge
			for side in ["L", "R"]:
				tgt[StringName("Arm" + side)] = Vector3(-0.55 * sag, 0.0, (-0.45 if side == "L" else 0.45) * sag)
				tgt[StringName("Fore" + side)] = Vector3(-0.6 * sag, 0.0, 0.0)
		rate = clampf(1.0 - exp(-10.0 * delta), 0.0, 1.0)
	else:
		tgt = _locomotion_pose(w, breath)
		_add_pose(tgt, idle.pose(clampf(1.0 - w * 3.0, 0.0, 1.0)))
		if calm.w > 0.0:
			tgt = _mix_pose(tgt, calm.pose(), calm.eased())
		body = tgt.get(&"body", Vector3.ZERO)
		if _flinch_t > 0.0:
			tgt[&"Torso"] = Vector3(0.35, 0.0, 0.0)
			tgt[&"Head"] = Vector3(0.4, 0.0, 0.0)
			tgt[&"ArmL"] = Vector3(-0.5, 0.0, -0.2)
			tgt[&"ArmR"] = Vector3(-0.5, 0.0, 0.2)
		if state == State.STAGGER:
			tgt[&"Torso"] = Vector3(0.5, 0.0, 0.0)
			tgt[&"Head"] = Vector3(0.6, 0.0, 0.0)
			tgt[&"ArmL"] = Vector3(0.4, 0.0, -0.5)
			tgt[&"ArmR"] = Vector3(0.4, 0.0, 0.5)
			tgt[&"Jaw"] = Vector3(-0.5, 0.0, 0.0)
			tgt[&"LegL"] = Vector3(0.25, 0.0, 0.0)
			tgt[&"ShinL"] = Vector3(-0.4, 0.0, 0.0)
			body = Vector3(-0.08, 0.2, 0.0)
		elif alertness != null and alertness.state == EnemyAwareness.State.WARNING:
			# Ostrzeżenie: wyprostowany, łapy przed sobą z ugiętymi łokciami i szponami w przód, rozwarta paszcza.
			# Bez rozkładania rąk w bok (przy kącie bliskim 70° model wyglądał jak w pozie T).
			tgt[&"Torso"] = Vector3(0.22, sin(_clock * 2.6) * 0.07, 0.0)
			tgt[&"Head"] = Vector3(0.1, 0.0, sin(_clock * 9.0) * 0.12)
			tgt[&"Jaw"] = Vector3(-0.9, 0.0, 0.0)
			tgt[&"ArmL"] = Vector3(0.3 + breath * 0.06, 0.0, -0.45)
			tgt[&"ArmR"] = Vector3(0.3 - breath * 0.06, 0.0, 0.45)
			tgt[&"ForeL"] = Vector3(0.6, 0.0, 0.0)
			tgt[&"ForeR"] = Vector3(0.6, 0.0, 0.0)
		elif state == State.ATTACK:
			var ap := _attack_pose()
			for k in ap.keys():
				if k == &"body":
					body = ap[k]
				else:
					tgt[k] = ap[k]
			for k in [&"Pelvis", &"shift", &"stepL", &"stepR"]:
				if not ap.has(k):
					tgt.erase(k)
		_add_look(tgt, delta)
	for pn in parts.keys():
		if pn in SECONDARY_PARTS:
			continue
		var node := parts[pn] as Node3D
		var goal: Vector3 = tgt.get(pn, Vector3.ZERO)
		if pn == &"Jaw":
			goal.x *= _jaw_scale()  # paszcza jest otwarta juz w pozie spoczynkowej modelu
		var cur: Vector3 = _cur_pose[pn]
		cur = cur.lerp(goal, rate)
		_cur_pose[pn] = cur
		node.rotation = (_rest_rot[pn] as Vector3) + cur
	_body_cur = _body_cur.lerp(body, rate)
	visual.rotation.x = _body_cur.y
	visual.rotation.z = _body_cur.z
	_shift_cur = _shift_cur.lerp(tgt.get(&"shift", Vector3.ZERO), rate)
	if gait != null and not is_dead and is_inside_tree():
		_animate_legs(delta, tgt)
	else:
		_animate_secondary()
		visual.position = Vector3(_shift_cur.x, _body_cur.x + _shift_cur.y, _shift_cur.z)
		if not is_dead and _feet_planted():
			visual.position.y = _foot_rest_y - _lowest_foot_y() + _shift_cur.y
	if not is_dead:
		_after_legs(delta)
	_sync_skeleton()


## Nogi z pozy wyznaczają miejsce stóp i obniżenie ciała; stopy stawia na gruncie MonsterGait.
func _animate_legs(delta: float, tgt: Dictionary) -> void:
	var offsets: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
	var drop := INF
	for i in 2:
		var leg := gait.legs[i]
		var bent := leg.thigh.basis * (leg.thigh_v + leg.shin.basis * leg.shin_v) - leg.thigh_v - leg.shin_v
		offsets[i] = Vector3(bent.x, 0.0, bent.z) + (tgt.get(StringName("step" + leg.side), Vector3.ZERO) as Vector3)
		drop = minf(drop, bent.y)
	drop = clampf(drop, -0.03, 0.7) - _shift_cur.y - (_body_cur.x if _feet_planted() else 0.0)
	gait.toe_out = 0.32 * calm.eased() if calm.current == &"squat" else 0.0
	gait.update(delta, _feet_planted(), drop, offsets, state == State.ATTACK or state == State.STAGGER or _flinch_t > 0.0)
	visual.position = Vector3(_shift_cur.x, 0.0, _shift_cur.z)
	var y := _body_cur.x
	if gait.weight > 0.0:
		var pelvis := (parts[&"Pelvis"] as Node3D).global_transform
		var hips: Array[Vector3] = []
		for leg in gait.legs:
			var hip := pelvis * leg.hip_local
			hips.append(Vector3(hip.x, hip.y - global_position.y, hip.z))
		y = lerpf(y, gait.solve_height(delta, drop, hips), gait.weight)
	visual.position.y = y
	_animate_secondary()
	gait.apply_legs()
	_animate_cloth()


static func _add_pose(into: Dictionary, extra: Dictionary) -> void:
	for k in extra:
		into[k] = (into.get(k, Vector3.ZERO) as Vector3) + (extra[k] as Vector3)


static func _mix_pose(a: Dictionary, b: Dictionary, k: float) -> Dictionary:
	var out := a.duplicate()
	for key in b:
		out[key] = (a.get(key, Vector3.ZERO) as Vector3).lerp(b[key], k)
	for key in a:
		if not b.has(key):
			out[key] = (a[key] as Vector3) * (1.0 - k)
	return out


## Głowa i tułów wyprzedzają ciało: potwór patrzy na gracza, którego śledzi.
func _add_look(tgt: Dictionary, delta: float) -> void:
	var want := Vector2.ZERO
	var tracking := state == State.CHASE or (alertness != null and alertness.is_watching())
	if tracking and target != null and is_instance_valid(target) and is_inside_tree():
		var local := to_local(target.global_position + Vector3(0.0, 1.5, 0.0)) - Vector3(0.0, float(kind_cfg.get("hit_center_y", 1.0)) * 1.35, 0.0)
		if local.z < 0.6:
			want = Vector2(clampf(atan2(-local.x, -local.z), -1.0, 1.0), clampf(atan2(local.y, Vector2(local.x, local.z).length()), -0.4, 0.4))
	_look = _look.lerp(want, clampf(delta * 7.0, 0.0, 1.0))
	if _look.length_squared() < 0.0001:
		return
	tgt[&"Head"] = (tgt.get(&"Head", Vector3.ZERO) as Vector3) + Vector3(_look.y * 0.6, _look.x * 0.6, 0.0)
	tgt[&"Torso"] = (tgt.get(&"Torso", Vector3.ZERO) as Vector3) + Vector3(0.0, _look.x * 0.28, 0.0)


## Stopy z pozy (plasko do ziemi) i plachty przepaski (odchylane przez uda).
func _animate_secondary() -> void:
	var follow := 0.0 if is_dead else _foot_follow()
	for side in ["L", "R"]:
		var leg: Vector3 = _cur_pose.get(StringName("Leg" + side), Vector3.ZERO)
		var shin: Vector3 = _cur_pose.get(StringName("Shin" + side), Vector3.ZERO)
		var fn := StringName("Foot" + side)
		var foot := parts.get(fn) as Node3D
		if foot != null:
			var r := Vector3(-(leg.x + shin.x + _body_cur.y), 0.0, -(leg.z + _body_cur.z)) * follow
			_cur_pose[fn] = r
			foot.rotation = (_rest_rot[fn] as Vector3) + r
	if gait == null or is_dead:
		_animate_cloth()


func _animate_cloth() -> void:
	var front := 0.0
	var back := 0.0
	for i in 2:
		var pitch: float
		if gait != null and not is_dead:
			pitch = gait.legs[i].thigh_pitch
		else:
			pitch = (_cur_pose.get(&"LegL" if i == 0 else &"LegR", Vector3.ZERO) as Vector3).x
		front = maxf(front, pitch)
		back = minf(back, pitch)
	for pn in [&"ClothF", &"ClothB"]:
		var cloth := parts.get(pn) as Node3D
		if cloth != null:
			var sway := sin(_clock * 1.7 + (0.0 if pn == &"ClothF" else 2.0)) * 0.03
			var r := Vector3((front if pn == &"ClothF" else back) * 0.85 + sway, 0.0, 0.0)
			if pn == &"ClothF":
				r.x = _cloth_above_ground(cloth, r.x)
			_cur_pose[pn] = r
			cloth.rotation = (_rest_rot[pn] as Vector3) + r


## Głęboki przykuc (żer): przednia płachta przepaski odchyla się tak, żeby jej koniec nie wchodził w ziemię.
## Tylnej nie ruszamy: odchylona poziomo wyglądała jak ogon, a w ziemi jej nie widać.
func _cloth_above_ground(cloth: Node3D, angle: float) -> float:
	var length := float((kind_cfg.get("gait", {}) as Dictionary).get("cloth_len", 0.0))
	var h := cloth.global_position.y - global_position.y - 0.02
	if gait == null or is_dead or not _feet_planted() or h >= length:
		return angle
	return maxf(angle, acos(clampf(h / length, 0.0, 1.0)))


## Poza chodu / bezczynnosci (nadpisywana przez gatunki): {czesc: obrot, &"body": Vector3(y, pitch, roll)}.
## Z nogami prowadzonymi przez MonsterGait `_gait` to faza kroku: 0 = lewa stopa staje, PI = prawa; pozy nóg pomija się.
func _locomotion_pose(w: float, breath: float) -> Dictionary:
	var sw := sin(_gait) * 0.75 * w
	var sw2 := sin(_gait + PI) * 0.75 * w
	var out := {
		&"ArmL": Vector3(sw2 * 0.55 + breath * 0.02, 0.0, 0.0),
		&"ArmR": Vector3(sw * 0.55 - breath * 0.02, 0.0, 0.0),
		&"Torso": Vector3(breath * 0.025, sin(_gait) * 0.08 * w, 0.0),
		&"Head": Vector3(-breath * 0.02, -sin(_gait) * 0.05 * w, 0.0),
		&"body": Vector3.ZERO,
	}
	if gait == null:
		out[&"LegL"] = Vector3(sw, 0.0, 0.0)
		out[&"LegR"] = Vector3(sw2, 0.0, 0.0)
		out[&"ShinL"] = Vector3(-maxf(0.0, sin(_gait + 0.9)) * 0.9 * w, 0.0, 0.0)
		out[&"ShinR"] = Vector3(-maxf(0.0, sin(_gait + PI + 0.9)) * 0.9 * w, 0.0, 0.0)
	return out


func _gait_rate() -> float:
	return 1.15


func _jaw_scale() -> float:
	return 0.5


## Czy stopy trzymaja sie podloza (false: skok, zanurzenie — wtedy wysokosc ciala bierze sie z pozy).
func _feet_planted() -> bool:
	return true


## 1.0: stopa zostaje rownolegle do ziemi; mniej: opada razem z noga (w locie).
func _foot_follow() -> float:
	return 1.0


## Uniesienie przewroconego ciala, zeby trup lezal na podlodze, a nie w niej.
func _corpse_lift() -> float:
	return 0.25 if _fall_sign > 0.0 else 0.45


func _dead_pose() -> Dictionary:
	return {}


## HUD (claude/hud.md): pasek życia nad głową w trakcie walki.
func is_in_combat() -> bool:
	return not is_dead and state != State.IDLE and state != State.DEAD
