class_name WildlifeActor
extends CharacterBody3D

## Dzikie zwierzę z gatunkową maszyną stanów AI, relacjami drapieżnik–ofiara i pełną integracją
## z systemem walki (take_hit z 4 argumentami jak manekiny; hitboxy broni białej i bełty kuszy
## trafiają kształty warstwy 4 — tułów, głowę i nogi czworonoga).
## - Percepcja: wzrok (pole widzenia gatunku + linia wzroku), słuch (hałas gracza zależny od chodu,
##   biegu i walki; zdarzenia hałasu z reżysera: uderzenia bełtów, ciosy), zapach drapieżników.
## - Roślinożercy (jeleń, koza): czujność (Alert), ucieczka całym stadem, odpoczynek Lie_Down → Rest → Stand_Up.
## - Czarny wilk: wataha, polowanie na roślinożerców, atak na gracza w zasięgu agresji, alarm watahy,
##   jedzenie przy upolowanej ofierze, odwrót przy niskim HP.
## - Ryś: skrada się i atakuje z zasadzki, gdy gracz na niego nie patrzy; zauważony z bliska ucieka.
## - Niedźwiedź: terytorium (przegania inne zwierzęta), ostrzeżenie przed szarżą, szarża na gracza, smycz terytorium.
## - Ruch po terenie: próbkowanie wysokości (bez głębokiej wody i zbyt stromych stoków), ścieżki
##   NavigationServer3D w pobliżu gracza (siatka EnemyNavBaker), obchodzenie przeszkód po zablokowaniu.
## - Animacje wg kontraktu data/wildlife_anim.json (length, loop, ground_speed, hit_time, foot_contacts);
##   bez pliku .glb — zastępcza sylwetka proceduralna (tylko zabezpieczenie).
## Wartości liczbowe gatunków: data/wildlife.json, TODO(blocker: B26).
## Warstwa animacji (22.12, TODO(blocker: B34) — wartości do strojenia w data/wildlife.json → animation):
## - klip bazowy stanu (pętla lub przejście sterowane czasem stanu) + klipy jednorazowe (one-shot) z priorytetami
##   kategorii (śmierć > powalenie > ogłuszenie > trafienie > atak > ucieczka > taktyka > ruch > odruchy),
##   łańcuchy klipów (np. Notice → Sniff_Air → Alert), czasy przenikania per para klipów, przerwanie i wznowienie
##   klipu bazowego po one-shocie, przejścia ruchu (Walk_Start/Run_Start, Walk_Stop/Run_Stop, obrót w miejscu),
##   przyspieszanie i hamowanie ciała zsynchronizowane z klipami;
## - reakcje: trafienia kierunkowe, równowaga (poise) → zachwianie / powalenie (Knockdown → Down → Get_Up),
##   ogłuszenie (Stun → Stun_Recover), odrzut, skowyt, potknięcie w biegu; śmierć w wariantach wg kierunku ciosu;
## - zachowania: nasłuchiwanie i badanie hałasu, tropienie zgubionego celu po śladzie, krążenie watahy wokół
##   gracza z rozłożonymi w czasie wypadami, przyczajenie i skok rysia, pozorowana szarża niedźwiedzia, obrona
##   osaczonych roślinożerców, skok przez niską przeszkodę, nastroje (strach, wściekłość, zmęczenie, ból),
##   niepowtarzalne odruchy w bezczynności (drapanie, otrzepywanie, ziewanie, drzemka, siad).

signal state_changed(new_state: int)
signal hit_received(damage: float, attacker_id: int, is_heavy: bool)
signal died(species_id: StringName, actor: WildlifeActor)
signal harvested(species_id: StringName, loot_name: String)
signal footstep_played(surface: StringName, variant: int)
signal attack_landed(target: Node3D, damage: float)

enum State { IDLE, WANDER, GRAZE, REST, ALERT, FLEE, CHASE, ATTACK, EAT, DEAD, INVESTIGATE, SEARCH, CIRCLE, NATURAL }
enum RestPhase { DOWN, LYING, UP }
enum ChaseKind { NONE, PLAYER, PREY, INTRUDER, DEFEND }
enum NatPhase { APPROACH, ALIGN, PLAY }

const DATA_PATH := "res://data/wildlife.json"
const ANIM_DATA_PATH := "res://data/wildlife_anim.json"
const HIT_FLASH_SHADER_PATH := "res://shaders/hit_flash.gdshader"
const HIT_FLASH_DURATION: float = 0.14
const GRAVITY: float = 14.5
const ANIM_BLEND: float = 0.22
## Grunt niższy niż ten poziom [m] to woda (lustro wody Y = 0, płycizny przy brzegu też omijamy).
const WATER_GROUND_Y: float = 0.35
const SENSE_INTERVAL: float = 0.2
const HAZARD_INTERVAL: float = 0.15
const EXPECTED_CLIPS: Array[StringName] = [
	&"Idle", &"Alert", &"Walk", &"Run", &"Graze", &"Lie_Down", &"Rest", &"Stand_Up",
	&"Attack", &"Hit", &"Death", &"Howl", &"Eat", &"Rear_Up", &"Roar", &"Snarl", &"Growl",
	&"Trot", &"Stalk",
	# 22.12: klipy pośrednie, przejściowe, reakcyjne i sytuacyjne (wl_anim2.py)
	&"Sniff_Ground", &"Sniff_Air", &"Look_Around", &"Listen", &"Startle", &"Notice", &"Turn_L", &"Turn_R",
	&"Walk_Start", &"Walk_Stop", &"Run_Start", &"Run_Stop", &"Back_Off", &"Leap", &"Jump_Down", &"Limp", &"Walk_Tired",
	&"Attack_Miss", &"Attack_Recoil", &"Hit_L", &"Hit_R", &"Hit_Back", &"Hit_Heavy", &"Stagger", &"Knockback",
	&"Knockdown", &"Down", &"Get_Up", &"Stun", &"Stun_Recover", &"Yelp", &"Stumble", &"Idle_2", &"Idle_Flick", &"Pant",
	&"Scratch", &"Shake_Off", &"Stretch", &"Yawn", &"Groom", &"Doze", &"Wake", &"Cower", &"Lick_Wound", &"Stare",
	&"Death_2", &"Death_3", &"Track", &"Pace_L", &"Pace_R", &"Sit_Down", &"Sit", &"Sit_Up", &"Bite_Quick",
	&"Hackles", &"Bite_Lunge", &"Bite_Shake", &"Crouch", &"Pounce", &"Hiss", &"Swipe_Quick", &"Bluff_Stop",
	&"Paw_Slam", &"Maul", &"Tree_Rub", &"Stomp", &"Horn_Threat", &"Snort", &"Hoof_Strike", &"Headbutt_Charge",
	# 24.12: zachowania naturalne (wl_anim3.py), każde z wejściem, pętlą i wyjściem
	&"Mark_In", &"Mark", &"Mark_Out", &"Squat_In", &"Squat", &"Squat_Out", &"Howl_Call_In", &"Howl_Call", &"Howl_Call_Out",
	&"Howl_Sit_In", &"Howl_Sit", &"Howl_Sit_Out", &"Groom_Sit_In", &"Groom_Sit", &"Groom_Sit_Out", &"Ear_Scratch_In",
	&"Ear_Scratch", &"Ear_Scratch_Out", &"Wash_In", &"Wash", &"Wash_Out", &"Sleep_In", &"Sleep", &"Sleep_Out",
	&"Stand_Two_In", &"Stand_Two", &"Stand_Two_Out", &"Tree_Scratch_In", &"Tree_Scratch", &"Tree_Scratch_Out",
	&"Track_In", &"Track_Out",
]
## Wyjścia z pozycji leżącej, siedzącej i z zachowań: ciało stoi, aż zwierzę wstanie.
const EXIT_CLIPS: Array[StringName] = [
	&"Stand_Up", &"Sit_Up", &"Mark_Out", &"Squat_Out", &"Howl_Call_Out", &"Howl_Sit_Out", &"Groom_Sit_Out", &"Ear_Scratch_Out",
	&"Wash_Out", &"Sleep_Out", &"Stand_Two_Out", &"Tree_Scratch_Out", &"Track_In", &"Track_Out",
]
## Klipy śmierci (warianty wg kierunku i siły ciosu; meta fall_side: +1 = pada na lewy bok, −1 = na prawy).
const DEATH_CLIPS: Array[StringName] = [&"Death", &"Death_2", &"Death_3"]
## Klipy bazowe z ruchem ciała (pętle chodu) — do przejść start/stop i synchronizacji tempa nóg.
const MOVING_CLIPS: Array[StringName] = [
	&"Walk", &"Trot", &"Run", &"Stalk", &"Track", &"Limp", &"Walk_Tired", &"Pace_L", &"Pace_R", &"Back_Off",
]
const WALK_FAMILY: Array[StringName] = [&"Walk", &"Trot", &"Limp", &"Walk_Tired"]
## One-shoty w ruchu (nie zatrzymują ciała mimo kategorii taktycznej).
const NO_HOLD_CLIPS: Array[StringName] = [&"Leap", &"Jump_Down"]
## Klipy zapętlone, gdy data/wildlife_anim.json nie mówi inaczej.
const LOOP_CLIPS: Array[StringName] = [
	&"Idle", &"Walk", &"Run", &"Graze", &"Rest", &"Eat", &"Idle_2", &"Pant", &"Down", &"Doze", &"Sit", &"Track",
	&"Pace_L", &"Pace_R", &"Back_Off", &"Limp", &"Walk_Tired", &"Stun", &"Cower", &"Stare", &"Crouch",
	&"Mark", &"Squat", &"Howl_Call", &"Howl_Sit", &"Groom_Sit", &"Ear_Scratch", &"Wash", &"Sleep", &"Stand_Two", &"Tree_Scratch",
]
## Domyślne długości klipów [s], gdy brak modelu lub danych animacji (logika czasu bez klipu).
const DEFAULT_CLIP_SEC := {
	&"Alert": 0.9, &"Lie_Down": 1.1, &"Stand_Up": 0.9, &"Attack": 0.7, &"Hit": 0.35, &"Death": 1.2, &"Howl": 2.4,
	&"Rear_Up": 1.6, &"Roar": 1.4, &"Snarl": 0.9, &"Growl": 0.9,
	&"Notice": 1.3, &"Startle": 0.8, &"Sniff_Air": 2.4, &"Listen": 2.6, &"Look_Around": 3.2, &"Sniff_Ground": 3.0,
	&"Knockdown": 1.0, &"Get_Up": 1.5, &"Stagger": 1.1, &"Stun_Recover": 1.1, &"Death_2": 3.4, &"Death_3": 3.0,
}

static var _cfg: Dictionary = {}
static var _anim_cfg: Dictionary = {}
static var _anim_cfg_checked_usec: int = -1
static var _next_id: int = 5000
static var _flash_mat: ShaderMaterial = null
static var _model_cache: Dictionary = {}  # String -> PackedScene (lub null gdy brak pliku)
static var _cat_cache: Dictionary = {}  # StringName -> StringName (kategoria klipu)
static var _blend_cache: Dictionary = {}  # "Z>Do" -> float
## Żeton ataku na cel (wataha atakuje po kolei): instance_id celu -> WildlifeActor trzymający żeton.
static var _attack_tokens: Dictionary = {}

var species_id: StringName = &"deer"
var species_name_pl: String = "Jeleń"
var role: StringName = &"herbivore"
var loot_name: String = "Poroże jelenia"
var model_path: String = ""

var enemy_id: int = 0
var attacker_id: int = 0
## Indeks rekordu rozmieszczenia w WildlifeDirector (-1 = poza reżyserem).
var spawn_record: int = -1
## Numer stada/watahy z planu (zwierzęta z tym samym numerem alarmują się nawzajem).
var pack_id: int = -1
var home_pos: Vector3 = Vector3.ZERO

var max_hp: float = 135.0
var current_hp: float = 135.0
var is_dead: bool = false
var is_harvested: bool = false
var corpse_time: float = 0.0
var harvested_time: float = 0.0
## Identyfikator ostatniego atakującego (gracz = PlayerController.attacker_id) — statystyka łowów.
var last_attacker_id: int = 0
var killed_by_player: bool = false

var walk_speed: float = 2.2
var run_speed: float = 6.5
var turn_speed: float = 6.5
var detect_radius: float = 24.0
var flee_radius: float = 15.0
var aggro_radius: float = 0.0
var attack_range: float = 1.8
var attack_damage: float = 15.0
var attack_cooldown: float = 1.3
var attack_heavy: bool = false
var fov_deg: float = 260.0
var hearing: float = 1.0
var flee_hp_ratio: float = 1.0
var chase_leash: float = 40.0
var eat_sec: float = 15.0
var herd_alert_radius: float = 24.0
var ambush_radius: float = 9.0
var intruder_radius: float = 9.0
var max_slope: float = 35.0
var min_height: float = 1.0
var collider_radius: float = 0.45
var collider_height: float = 1.1
## Wymiary stref trafień (tułów: pozioma kapsuła; głowa: sfera) w osiach zwierzęcia (przód = -Z).
var body_length: float = 1.2
var body_radius: float = 0.25
var body_center: Vector3 = Vector3(0.0, 0.7, 0.0)
var head_radius: float = 0.15
var head_center: Vector3 = Vector3(0.0, 0.8, -0.7)

var state: State = State.IDLE
var rest_phase: RestPhase = RestPhase.DOWN
var chase_kind: ChaseKind = ChaseKind.NONE
var target_node: Node3D = null
var threat_pos: Vector3 = Vector3.ZERO
var player_ref: Node3D = null
## Reżyser (zdarzenia hałasu, mapa nawigacji); bez reżysera zwierzę działa samodzielnie.
var director: Node = null
var nav_map: RID = RID()
var nearby_actors: Array[WildlifeActor] = []
var separation: Vector3 = Vector3.ZERO
var ground_height_fn: Callable = Callable()
## Mapy bez morza na Y = 0 (world_map): Callable(x, z) -> bool mówi, gdzie nie wolno wejść (woda, wioska, klasztor)
## i zastępuje próg WATER_GROUND_Y.
var blocked_fn: Callable = Callable()

var hits_taken: int = 0
var attacks_started: int = 0
var attacks_landed: int = 0
var kills: int = 0
var last_damage_taken: float = 0.0
var current_anim_logical: StringName = &"Idle"
var last_anim_played: String = ""
var uses_fallback_visual: bool = false
var footstep_count: int = 0
var flee_count: int = 0
## Ofiara, przy której drapieżnik je (EAT).
var feast_target: WildlifeActor = null

var _rng := RandomNumberGenerator.new()
var _shapes: Array[CollisionShape3D] = []
var _visual_root: Node3D = null
var _model_rig: Node3D = null
var _anim_player: AnimationPlayer = null
var _skeleton: Skeleton3D = null
var _clip_map: Dictionary = {}  # StringName (logiczna nazwa) -> String (rzeczywista nazwa klipu)
var _flash_meshes: Array[MeshInstance3D] = []
## Futro (powłoki i kosmyki); null gdy gatunek go nie ma albo jakość = off.
var fur: FurCoat = null
var _flash_time: float = 0.0
var _step_player_3d: AudioStreamPlayer3D = null
var _recent_steps: Dictionary = {}  # StringName -> Array[int]
var _step_accum: float = 0.0
var _prev_anim_phase: float = -1.0
var _anim_rate: float = 0.0
var _anim_accum: float = 0.0
var _stuck_projectiles: Array[Node3D] = []
var _bone_attach: Dictionary = {}  # int -> BoneAttachment3D

var _state_timer: float = 0.0
var _state_elapsed: float = 0.0
var _sense_timer: float = 0.0
var _flinch_timer: float = 0.0
var _provoked_timer: float = 0.0
var _attack_cd_timer: float = 0.0
var _attack_elapsed: float = 0.0
var _attack_duration: float = 0.7
var _attack_hit_time: float = 0.3
var _attack_hit_applied: bool = false
var _action_lock: float = 0.0
var _flee_delay: float = 0.0
var _alert_start_dist: float = 0.0
var _alert_lost: float = 0.0
var _hunger: float = 0.0
## Po porzuceniu pościgu (smycz) zwierzę przez chwilę nie wraca do ataku samą bliskością.
var _calm_timer: float = 0.0
var _howled: bool = false
var _chase_elapsed: float = 0.0
var _wander_goal: Vector3 = Vector3.ZERO
var _knockback_vel: Vector3 = Vector3.ZERO
var _desired_speed: float = 0.0
var _stuck_time: float = 0.0
var _unstick_time: float = 0.0
var _unstick_side: float = 1.0
var _hazard_timer: float = 0.0
var _hazard_dir: Vector3 = Vector3.ZERO
var _hazard_for: Vector3 = Vector3.ZERO
var _hazard_side: float = 1.0
var _path: PackedVector3Array = PackedVector3Array()
var _path_idx: int = 0
var _path_goal: Vector3 = Vector3.INF
var _repath: float = 0.0
var _death_anim_t: float = -1.0
var _configured: bool = false

# --- warstwa animacji (one-shoty, łańcuchy, przejścia) ---
var _base_clip: StringName = &"Idle"  # klip bazowy stanu
var _base_speed: float = 1.0
var _shown_base: StringName = &""  # klip bazowy, który faktycznie grał ostatnio (do przejść start/stop)
var _trans_prev_base: StringName = &""
var _shot_clip: StringName = &""  # aktywny one-shot
var _shot_prio: int = -1
var _shot_left: float = 0.0
var _shot_hold: bool = false  # one-shot w miejscu: ciało nie idzie naprzód
var _shot_queue: Array = []  # [[clip, czas klipu (s, -1 = długość), tempo, priorytet], ...]
var _last_played: StringName = &""
var _last_speed: float = 0.0
var _move_speed: float = 0.0  # prędkość ciała z przyspieszaniem i hamowaniem
var _accel: float = 9.0
var _decel: float = 12.0
## Ostatnie one-shoty (diagnostyka i testy).
var oneshot_log: Array[StringName] = []
var fidget_history: Array[StringName] = []
var last_reaction: StringName = &""
var death_clip: StringName = &"Death"
var _clock: float = 0.0
var _fidget_timer: float = 2.0
var _idle_alt: bool = false

# --- reakcje, nastroje ---
var poise: float = 60.0
var poise_max: float = 60.0
var _poise_regen: float = 20.0
var _poise_delay: float = 0.0
var _stagger_recent: float = 0.0
var fatigue: float = 0.0
var rage_timer: float = 0.0
var _last_hit_dir: Vector3 = Vector3.ZERO
var _last_hit_heavy: bool = false

# --- tropienie, badanie hałasu, krążenie ---
var _trail: PackedVector3Array = PackedVector3Array()
var _trail_t: PackedFloat32Array = PackedFloat32Array()
var _trail_rec: float = 0.0
var _last_seen_pos: Vector3 = Vector3.ZERO
var _last_seen_t: float = -100.0
var _search_phase: int = 0
var _search_idx: int = 0
var _trail_found: bool = false
var search_count: int = 0
var reacquire_count: int = 0
var _investigate_pos: Vector3 = Vector3.ZERO
var _inv_phase: int = 0
var investigate_count: int = 0
var _circle_t: float = 0.0
var _circle_dir: float = 1.0
var _circle_backoff: float = 0.0
var circle_count: int = 0
var _lunge_rolled: bool = false
var _flee_backoff: float = 0.0

# --- warianty ataku, skok rysia, blef niedźwiedzia, obrona roślinożerców, skok przez przeszkodę ---
var _attack_clip: StringName = &"Attack"
var _attack_mult: float = 1.0
var _attack_base_dmg: float = 0.0
var _attack_hits: Array[float] = []
var _attack_hit_idx: int = 0
var _attack_pre: float = 0.0
var _attack_pre_clip: StringName = &""
var _attack_special: StringName = &""
var _attack_is_heavy: bool = false
var _forced_attack: StringName = &""
var _pounce_vel: Vector3 = Vector3.ZERO
var _pounce_window: Vector2 = Vector2(-1.0, -1.0)
var last_attack_clip: StringName = &""
var last_attack_damage: float = 0.0
var attack_misses: int = 0
var attack_clip_log: Array[StringName] = []
var _bluff: bool = false
var _bluffs_done: int = 0
var _bluff_wait: float = 0.0
var bluff_count: int = 0
var _cornered_t: float = 0.0
var _defend_cd: float = 0.0
var defend_count: int = 0
var _alert_warned: bool = false
var _rest_sit: bool = false
var _rest_doze: bool = false
var _leap_t: float = -1.0
var _leap_dir: Vector3 = Vector3.ZERO
var _leap_air: bool = false
var leap_count: int = 0
var _was_on_floor: bool = true
var _lying_total: float = 0.0
var _doze_pending: bool = false
var _frighten_left: float = 0.0

# --- łapy na ziemi (24.12) ---
var feet: WildlifeFeet = null
var feet_enabled: bool = true
## Zapadanie się oskórowanego ciała [m] (odejmowane od wysokości modelu).
var corpse_sink: float = 0.0
var _yaw_vel: float = 0.0
var _stop_speed: float = 0.0

# --- zachowania naturalne (24.12, data/wildlife.json → natural) ---
## Callable(pos: Vector3, promień: float) -> Array[Dictionary {"pos", "radius", "body"}]: pnie w pobliżu (reżyser).
var site_fn: Callable = Callable()
var natural_id: StringName = &""
var natural_phase: NatPhase = NatPhase.APPROACH
var natural_site: Dictionary = {}
var natural_log: Array[StringName] = []
var _nat: Dictionary = {}
var _nat_steps: Array = []  # [[klip, sekundy, w ruchu], ...]
var _nat_i: int = 0
var _nat_t: float = 0.0
var _nat_len: float = 0.0
var _nat_timer: float = 4.0
var _nat_cd: Dictionary = {}  # id -> chwila _clock, od której wolno powtórzyć
var _nat_spot: Vector3 = Vector3.ZERO
var _nat_face: Vector3 = Vector3.FORWARD
var _nat_wave: float = 0.0
var natural_enabled: bool = true
var _yaw_last: float = 0.0
var _nat_joined: bool = false
var _howl_in: float = -1.0
var _habit: float = 0.0
var _exit_len: float = 0.0
var _trunk_body: PhysicsBody3D = null
var _trunk_free_t: float = 0.0
var _back_vel: Vector3 = Vector3.ZERO
var _back_t: float = 0.0
var _stream: CPUParticles3D = null
var _avoid_blocked: bool = false

# --- haki systemów postaci (perki, efekty statusu, oswajanie) ---
## Mnożnik prędkości ruchu z efektów statusu (StatusEffectSystem: Wychłodzenie 0,85 na 5 s).
var status_speed_scale: float = 1.0
## Poziom osobnika (zakres level z data/wildlife.json, losowany przy pojawieniu się) — dla oswajania (Wiara A).
var creature_level: int = 1


# --- dane gatunków i animacji ---------------------------------------------------------------------
func _natural_reset() -> void:
	natural_id = &""
	natural_phase = NatPhase.APPROACH
	natural_site = {}
	natural_log.clear()
	_nat = {}
	_nat_steps.clear()
	_nat_i = 0
	_nat_t = 0.0
	_nat_len = 0.0
	_nat_timer = _rng.randf_range(3.0, 6.0)
	_nat_cd.clear()
	_nat_spot = Vector3.ZERO
	_nat_face = Vector3.FORWARD
	_nat_wave = 0.0
	_nat_joined = false
	_howl_in = -1.0
	_habit = 0.0
	_exit_len = 0.0
	_trunk_body = null
	_trunk_free_t = 0.0
	_back_vel = Vector3.ZERO
	_back_t = 0.0
	if _stream != null and is_instance_valid(_stream):
		_stream.emitting = false

static func config() -> Dictionary:
	if _cfg.is_empty():
		var text := FileAccess.get_file_as_string(DATA_PATH)
		if not text.is_empty():
			var parsed: Variant = JSON.parse_string(text)
			if parsed is Dictionary:
				_cfg = parsed
	return _cfg


static func director_cfg() -> Dictionary:
	return config().get("director", {}) as Dictionary


static func species_dict() -> Dictionary:
	return config().get("species", {}) as Dictionary


static func species_config(sp_id: StringName) -> Dictionary:
	var all_sp := species_dict()
	var key := String(sp_id)
	if all_sp.has(key):
		return all_sp[key] as Dictionary
	return {}


static func all_species_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for k in species_dict().keys():
		out.append(StringName(k))
	return out


## data/wildlife_anim.json (agent modeli): czytany ponownie co 5 s, dopóki go nie ma.
static func anim_config() -> Dictionary:
	if _anim_cfg.is_empty():
		var now := Time.get_ticks_usec()
		if _anim_cfg_checked_usec < 0 or now - _anim_cfg_checked_usec > 5000000:
			_anim_cfg_checked_usec = now
			if FileAccess.file_exists(ANIM_DATA_PATH):
				var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(ANIM_DATA_PATH))
				if parsed is Dictionary:
					_anim_cfg = parsed
	return _anim_cfg


## Wpis klipu z data/wildlife_anim.json; obsługuje {"species": {id: {"clips": {...}}}} oraz {id: {...}}.
static func anim_meta(sp_id: StringName, clip: StringName) -> Dictionary:
	var root := anim_config()
	if root.is_empty():
		return {}
	var holder: Variant = root.get("species", root)
	if not (holder is Dictionary):
		return {}
	var sp: Variant = (holder as Dictionary).get(String(sp_id))
	if not (sp is Dictionary):
		return {}
	var clips: Variant = (sp as Dictionary).get("clips", sp)
	if clips is Dictionary:
		var c: Variant = (clips as Dictionary).get(String(clip))
		return c as Dictionary if c is Dictionary else {}
	if clips is Array:
		for e: Variant in clips:
			if e is Dictionary and String((e as Dictionary).get("name", "")) == String(clip):
				return e as Dictionary
	return {}


static func clear_caches() -> void:
	_cfg = {}
	_anim_cfg = {}
	_anim_cfg_checked_usec = -1
	_model_cache.clear()
	_cat_cache.clear()
	_blend_cache.clear()


## Reguły warstwy animacji z data/wildlife.json → animation (priorytety, kategorie, przenikania, łańcuchy).
static func anim_rules() -> Dictionary:
	return config().get("animation", {}) as Dictionary


## Kategoria klipu (death, knockdown, stun, hit, attack, flee, tactical, move, fidget) albo "" = klip bazowy.
## Wzorzec zakończony * pasuje do przedrostka (np. "Hit*").
static func clip_category(clip: StringName) -> StringName:
	if _cat_cache.has(clip):
		return _cat_cache[clip] as StringName
	var cats: Dictionary = anim_rules().get("categories", {}) as Dictionary
	var key := String(clip)
	var out: StringName = &""
	if cats.has(key):
		out = StringName(String(cats[key]))
	else:
		for k: Variant in cats:
			var ks := String(k)
			if ks.ends_with("*") and key.begins_with(ks.left(-1)):
				out = StringName(String(cats[k]))
				break
	_cat_cache[clip] = out
	return out


static func category_priority(cat: StringName) -> int:
	if cat == &"":
		return 0
	return int((anim_rules().get("priority", {}) as Dictionary).get(String(cat), 0))


static func clip_priority(clip: StringName) -> int:
	return category_priority(clip_category(clip))


## Czas przenikania klipów: para "Z>Do", potem "*>Do", "Z>*", w końcu blend_default.
static func blend_time(from: StringName, to: StringName) -> float:
	var key := String(from) + ">" + String(to)
	if _blend_cache.has(key):
		return float(_blend_cache[key])
	var rules := anim_rules()
	var tbl: Dictionary = rules.get("blend", {}) as Dictionary
	var v := float(rules.get("blend_default", ANIM_BLEND))
	for k: String in [key, "*>" + String(to), String(from) + ">*"]:
		if tbl.has(k):
			v = float(tbl[k])
			break
	_blend_cache[key] = v
	return v


## Łańcuch klipów z danych (np. "notice_far" → ["Notice", "Sniff_Air"]).
static func anim_chain(chain_name: String) -> Array[StringName]:
	var out: Array[StringName] = []
	for c: Variant in (anim_rules().get("chains", {}) as Dictionary).get(chain_name, []):
		out.append(StringName(String(c)))
	return out


# --- cykl życia -----------------------------------------------------------------------------------

func _init() -> void:
	_next_id += 1
	enemy_id = _next_id
	attacker_id = _next_id
	add_to_group(&"wildlife")
	add_to_group(&"enemies")
	collision_layer = 4
	collision_mask = 1 | 4


func _ready() -> void:
	if _step_player_3d == null:
		_step_player_3d = AudioStreamPlayer3D.new()
		_step_player_3d.name = "Footstep3D"
		_step_player_3d.position = Vector3(0.0, 0.15, 0.0)
		WorldSFX.configure_npc_player_3d(_step_player_3d)
		add_child(_step_player_3d)
	if not _configured:
		setup_species(species_id, enemy_id * 7919)
	set_process(true)


## Konfiguruje gatunek, strefy trafień, model .glb (lub zastępczy) i parametry z data/wildlife.json.
func setup_species(sp_id: StringName, seed_value: int = 1) -> void:
	species_id = sp_id
	_rng.seed = seed_value
	var sp := species_config(sp_id)
	if not sp.is_empty():
		species_name_pl = String(sp.get("name_pl", String(sp_id)))
		role = StringName(String(sp.get("role", "herbivore")))
		model_path = String(sp.get("model", ""))
		max_hp = float(sp.get("max_hp", 120.0))
		walk_speed = float(sp.get("walk_speed", 2.2))
		run_speed = float(sp.get("run_speed", 6.2))
		turn_speed = float(sp.get("turn_speed", 6.5))
		detect_radius = float(sp.get("detect_radius", 24.0))
		flee_radius = float(sp.get("flee_radius", 15.0))
		aggro_radius = float(sp.get("aggro_radius", 0.0))
		attack_range = float(sp.get("attack_range", 1.8))
		attack_damage = float(sp.get("attack_damage", 15.0))
		attack_cooldown = float(sp.get("attack_cooldown", 1.3))
		attack_heavy = bool(sp.get("attack_heavy", false))
		fov_deg = float(sp.get("fov_deg", 260.0))
		hearing = float(sp.get("hearing", 1.0))
		flee_hp_ratio = float(sp.get("flee_hp_ratio", 1.0))
		chase_leash = float(sp.get("chase_leash", 40.0))
		eat_sec = float(sp.get("eat_sec", 15.0))
		herd_alert_radius = float(sp.get("herd_alert_radius", 24.0))
		ambush_radius = float(sp.get("ambush_radius", 9.0))
		intruder_radius = float(sp.get("intruder_radius", 9.0))
		max_slope = float(sp.get("max_slope", 35.0))
		min_height = float(sp.get("min_height", 1.0))
		collider_radius = float(sp.get("collider_radius", 0.45))
		collider_height = float(sp.get("collider_height", 1.1))
		loot_name = String(sp.get("loot_name", "Trofeum"))
		var b: Dictionary = sp.get("body", {}) as Dictionary
		body_length = float(b.get("length", 1.2))
		body_radius = float(b.get("radius", 0.25))
		body_center = Vector3(0.0, float(b.get("center_y", 0.7)), float(b.get("center_z", 0.0)))
		head_radius = float(b.get("head_radius", 0.15))
		head_center = Vector3(0.0, float(b.get("head_y", 0.8)), float(b.get("head_z", -0.7)))
		poise_max = float(sp.get("poise", 60.0))
		_poise_regen = float(sp.get("poise_regen", 20.0))
		_accel = float(sp.get("accel", 9.0))
		_decel = float(sp.get("decel", 12.0))

	floor_max_angle = deg_to_rad(clampf(max_slope + 8.0, 30.0, 60.0))
	floor_snap_length = 0.6
	_ensure_visual()
	_fit_body_to_model()
	_ensure_collider()
	_configured = true
	reset_for_spawn(global_position, rotation.y, seed_value)


## Przygotowuje zwierzę (także przy ponownym użyciu z puli reżysera).
func reset_for_spawn(pos: Vector3, yaw: float, seed_value: int) -> void:
	if fur != null:
		fur.reset()
	_rng.seed = seed_value
	release_stuck_projectiles()
	global_position = pos
	home_pos = pos
	rotation = Vector3(0.0, yaw, 0.0)
	velocity = Vector3.ZERO
	_knockback_vel = Vector3.ZERO
	current_hp = max_hp
	is_dead = false
	is_harvested = false
	killed_by_player = false
	last_attacker_id = 0
	corpse_time = 0.0
	harvested_time = 0.0
	hits_taken = 0
	attacks_started = 0
	attacks_landed = 0
	kills = 0
	flee_count = 0
	last_damage_taken = 0.0
	target_node = null
	feast_target = null
	chase_kind = ChaseKind.NONE
	threat_pos = Vector3.ZERO
	separation = Vector3.ZERO
	nearby_actors.clear()
	_flinch_timer = 0.0
	_provoked_timer = 0.0
	_attack_cd_timer = 0.0
	_attack_elapsed = 0.0
	_attack_hit_applied = false
	_action_lock = 0.0
	_flee_delay = 0.0
	_stuck_time = 0.0
	_unstick_time = 0.0
	_hazard_timer = 0.0
	_path = PackedVector3Array()
	_path_goal = Vector3.INF
	_death_anim_t = -1.0
	corpse_sink = 0.0
	_yaw_vel = 0.0
	_yaw_last = rotation.y
	_stop_speed = 0.0
	_free_trunk()
	_natural_reset()
	if feet != null:
		feet.reset()
	_reset_anim_layer()
	status_speed_scale = 1.0
	_frighten_left = 0.0
	var lv: Array = species_config(species_id).get("level", [1, 1]) as Array
	creature_level = _rng.randi_range(int(lv[0]), int(lv[lv.size() - 1])) if not lv.is_empty() else 1
	_hunger = _rng.randf_range(_hunger_range().x, _hunger_range().y)
	_calm_timer = 0.0
	_howled = false
	_flash_time = 0.0
	_set_flash(0.0)
	_step_accum = 0.0
	_prev_anim_phase = -1.0
	_sense_timer = _rng.randf_range(0.05, SENSE_INTERVAL)
	if _visual_root != null:
		_visual_root.transform = Transform3D.IDENTITY
	for s in _shapes:
		s.disabled = false
	if not is_in_group(&"wildlife"):
		add_to_group(&"wildlife")
	if not is_in_group(&"enemies"):
		add_to_group(&"enemies")
	collision_layer = 4
	collision_mask = 1 | 4
	state = State.DEAD  # wymusza wejście w IDLE (sygnał i animacja)
	_enter_state(State.IDLE)


## Głodny drapieżnik od razu szuka ofiary (testy, zdarzenia świata).
func make_hungry() -> void:
	_hunger = 0.0


func is_hungry() -> bool:
	return _hunger <= 0.0


func _hunger_range() -> Vector2:
	var arr: Array = species_config(species_id).get("hunt_hunger_sec", [0.0, 0.0])
	if arr.size() < 2:
		return Vector2.ZERO
	return Vector2(float(arr[0]), float(arr[1]))


# --- strefy trafień i kolizja ---------------------------------------------------------------------

## Kształty kolizji czworonoga (wszystkie w ciele, warstwa 4):
## - Legs: pionowa kapsuła pod tułowiem (ruch move_and_slide, kontakt z gruntem),
## - Torso: pozioma kapsuła wzdłuż osi Z od piersi po zad (bełt w zad trafia),
## - Head: sfera głowy i szyi.
## Tułów wisi nad gruntem, więc na dozwolonych stokach nie zahacza o teren.
func _ensure_collider() -> void:
	for s in _shapes:
		if is_instance_valid(s):
			s.queue_free()
	_shapes.clear()
	var legs := CollisionShape3D.new()
	legs.name = "LegsCollider"
	var cap := CapsuleShape3D.new()
	cap.radius = maxf(collider_radius, 0.12)
	cap.height = maxf(collider_height, cap.radius * 2.0 + 0.05)
	legs.shape = cap
	legs.position = Vector3(0.0, cap.height * 0.5, body_center.z)
	add_child(legs)
	_shapes.append(legs)

	var torso := CollisionShape3D.new()
	torso.name = "TorsoCollider"
	var tcap := CapsuleShape3D.new()
	tcap.radius = maxf(body_radius, 0.1)
	tcap.height = maxf(body_length, tcap.radius * 2.0 + 0.05)
	torso.shape = tcap
	torso.rotation = Vector3(PI * 0.5, 0.0, 0.0)  # oś kapsuły wzdłuż Z (przód–tył)
	torso.position = body_center
	add_child(torso)
	_shapes.append(torso)

	var head := CollisionShape3D.new()
	head.name = "HeadCollider"
	var sph := SphereShape3D.new()
	sph.radius = maxf(head_radius, 0.08)
	head.shape = sph
	head.position = head_center
	add_child(head)
	_shapes.append(head)


## Strefy trafień dopasowane do prawdziwego modelu: głowa w znaczniku Head (lub Mouth), tułów od
## znacznika Chest do tyłu bryły modelu (bez ogona), wysokość tułowia wg Chest.
func _fit_body_to_model() -> void:
	if _model_rig == null or uses_fallback_visual:
		return
	var aabb := model_aabb()
	if aabb.size.length() < 0.05:
		return
	var head := _marker_pos(&"Head")
	if head == Vector3.INF:
		head = _marker_pos(&"Mouth")
	var chest := _marker_pos(&"Chest")
	if head != Vector3.INF:
		head_center = Vector3(0.0, head.y, head.z)
	if chest != Vector3.INF:
		# Zad: tył bryły minus ogon (ok. 12% długości modelu dla wilka i rysia, mniej dla pozostałych).
		var tail := 0.12 if species_id == &"black_wolf" or species_id == &"lynx" else 0.04
		var back := aabb.end.z - aabb.size.z * tail
		var front := chest.z - body_radius * 0.4
		if back > front + 0.2:
			body_length = back - front
			body_center = Vector3(0.0, chest.y, (front + back) * 0.5)


## Połączony AABB siatek modelu w osiach zwierzęcia (pozycja spoczynkowa).
func model_aabb() -> AABB:
	var root := _model_rig if _model_rig != null else _visual_root
	if root == null:
		return AABB()
	var out := AABB()
	var first := true
	var inv := global_transform.affine_inverse() if is_inside_tree() else Transform3D.IDENTITY
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		var xf := (inv * mi.global_transform) if is_inside_tree() else _local_xform(mi)
		var box := xf * mi.get_aabb()
		if first:
			out = box
			first = false
		else:
			out = out.merge(box)
	return out


func _local_xform(n: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = n
	while cur != null and cur != self:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf


## Pozycja znacznika modelu (węzeł lub kość o nazwie Head/Mouth/Chest) w osiach zwierzęcia; INF, gdy brak.
func _marker_pos(marker: StringName) -> Vector3:
	if _model_rig == null:
		return Vector3.INF
	var node := _model_rig.find_child(String(marker), true, false) as Node3D
	if node != null:
		return _local_xform(node).origin
	if _skeleton != null:
		var idx := _skeleton.find_bone(String(marker))
		if idx >= 0:
			return (_local_xform(_skeleton) * _skeleton.get_bone_global_rest(idx)).origin
	return Vector3.INF


func collision_shapes() -> Array[CollisionShape3D]:
	return _shapes


## Środek tułowia w świecie (efekty trafień, punkt celowania drapieżników).
func get_hit_center() -> Vector3:
	return global_transform * body_center


# --- model, animacje i błysk ---------------------------------------------------------------------

func _ensure_visual() -> void:
	if _visual_root != null:
		_visual_root.queue_free()
		_visual_root = null
	_model_rig = null
	_anim_player = null
	_skeleton = null
	_clip_map.clear()
	_flash_meshes.clear()
	_bone_attach.clear()
	uses_fallback_visual = false
	if fur != null:
		fur.queue_free()
		fur = null

	_visual_root = Node3D.new()
	_visual_root.name = "VisualRoot"
	add_child(_visual_root)

	var packed: PackedScene = _load_model_cached(model_path)
	if packed != null:
		var inst := packed.instantiate()
		if inst is Node3D:
			var rig := inst as Node3D
			rig.name = "ModelRig"
			_visual_root.add_child(rig)
			_model_rig = rig
			var skels := rig.find_children("*", "Skeleton3D", true, false)
			if not skels.is_empty():
				_skeleton = skels[0] as Skeleton3D
			_find_and_map_animations(rig)
			_setup_feet()
			_attach_hit_flash(rig)
			fur = FurCoat.attach(self, rig, species_id)
			if fur != null:
				_flash_meshes.append_array(fur.instances())
			return
		elif inst != null:
			inst.queue_free()

	# Zastępcza sylwetka proceduralna — wyłącznie zabezpieczenie na brak pliku .glb.
	uses_fallback_visual = true
	var fallback := _build_fallback_mesh()
	_visual_root.add_child(fallback)
	_attach_hit_flash(fallback)


static func _load_model_cached(path: String) -> PackedScene:
	if path.is_empty():
		return null
	if _model_cache.has(path) and _model_cache[path] != null:
		return _model_cache[path] as PackedScene
	var scene: PackedScene = null
	if ResourceLoader.exists(path):
		var res := load(path)
		if res is PackedScene:
			scene = res as PackedScene
	_model_cache[path] = scene
	return scene


func _build_fallback_mesh() -> Node3D:
	var holder := Node3D.new()
	holder.name = "FallbackRig"
	var mat := StandardMaterial3D.new()
	mat.roughness = 0.85
	match species_id:
		&"black_wolf":
			mat.albedo_color = Color(0.12, 0.12, 0.13)
		&"deer":
			mat.albedo_color = Color(0.46, 0.31, 0.19)
		&"lynx":
			mat.albedo_color = Color(0.56, 0.43, 0.29)
		&"bear":
			mat.albedo_color = Color(0.24, 0.16, 0.11)
		_:
			mat.albedo_color = Color(0.68, 0.65, 0.60)
	var sp: Dictionary = species_config(species_id).get("body", {}) as Dictionary
	var length := float(sp.get("length", body_length))
	var radius := float(sp.get("radius", body_radius))
	var cy := float(sp.get("center_y", body_center.y))
	var torso := MeshInstance3D.new()
	torso.name = "Torso"
	var cap := CapsuleMesh.new()
	cap.radius = radius
	cap.height = maxf(length, radius * 2.1)
	torso.mesh = cap
	torso.rotation.x = PI * 0.5
	torso.position = Vector3(0.0, cy, float(sp.get("center_z", 0.0)))
	torso.material_override = mat
	holder.add_child(torso)
	var head := MeshInstance3D.new()
	head.name = "Head"
	var sm := SphereMesh.new()
	sm.radius = float(sp.get("head_radius", head_radius))
	sm.height = sm.radius * 2.0
	head.mesh = sm
	head.position = Vector3(0.0, float(sp.get("head_y", head_center.y)), float(sp.get("head_z", head_center.z)))
	head.material_override = mat
	holder.add_child(head)
	# Szyja: walec od przodu tułowia do głowy.
	var neck_from := Vector3(0.0, cy + radius * 0.3, float(sp.get("center_z", 0.0)) - length * 0.42)
	var neck_to := head.position
	var neck := MeshInstance3D.new()
	neck.name = "Neck"
	var ncyl := CylinderMesh.new()
	ncyl.top_radius = sm.radius * 0.6
	ncyl.bottom_radius = radius * 0.6
	ncyl.height = maxf(neck_from.distance_to(neck_to), 0.05)
	neck.mesh = ncyl
	var axis := (neck_to - neck_from).normalized()
	var nb := Basis(Quaternion(Vector3.UP, axis)) if absf(axis.dot(Vector3.UP)) < 0.999 else Basis.IDENTITY
	neck.transform = Transform3D(nb, (neck_from + neck_to) * 0.5)
	neck.material_override = mat
	holder.add_child(neck)
	var leg_h := maxf(cy - radius * 0.5, 0.2)
	for i in 4:
		var leg := MeshInstance3D.new()
		leg.name = "Leg%d" % i
		var cyl := CylinderMesh.new()
		cyl.top_radius = radius * 0.28
		cyl.bottom_radius = radius * 0.2
		cyl.height = leg_h
		leg.mesh = cyl
		leg.position = Vector3((radius * 0.55) * (1.0 if i % 2 == 0 else -1.0), leg_h * 0.5, (length * 0.36) * (1.0 if i < 2 else -1.0))
		leg.material_override = mat
		holder.add_child(leg)
	return holder


func _find_and_map_animations(root_node: Node) -> void:
	var players := root_node.find_children("*", "AnimationPlayer", true, false)
	if players.is_empty():
		return
	_anim_player = players[0] as AnimationPlayer
	var raw_list: PackedStringArray = _anim_player.get_animation_list()
	for logical: StringName in EXPECTED_CLIPS:
		var resolved := _resolve_clip_name(String(logical), raw_list)
		if not resolved.is_empty():
			_clip_map[logical] = resolved
	# Zapętlenie wg data/wildlife_anim.json (loop), inaczej wg LOOP_CLIPS. Zasoby animacji są
	# współdzielone między instancjami tego samego modelu, więc ustawiamy je raz, tak samo dla wszystkich.
	for logical: StringName in _clip_map:
		var anim := _anim_player.get_animation(String(_clip_map[logical]))
		var loop := Animation.LOOP_LINEAR if _clip_loops(logical) else Animation.LOOP_NONE
		# Zapis tylko przy zmianie: każdy kasuje pamięć ścieżek wszystkich graczy tej biblioteki (przycięcie).
		if anim != null and anim.loop_mode != loop:
			anim.loop_mode = loop
	# Stale ręcznie (_process): przełączanie trybu w grze kasowało pamięć ścieżek i przycinało.
	_anim_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL


func _setup_feet() -> void:
	feet = null
	if _skeleton == null or _anim_player == null:
		return
	var meta: Dictionary = (anim_config().get("species", {}) as Dictionary).get(String(species_id), {})
	var f := WildlifeFeet.new()
	var w := _marker_pos(&"Withers")
	if f.setup(_skeleton, _visual_root, meta.get("feet", {}), w.y if w != Vector3.INF else 0.8, config().get("feet", {})):
		feet = f


static func _resolve_clip_name(logical: String, available: PackedStringArray) -> String:
	var target_lower := logical.to_lower()
	for c in available:
		if c == logical:
			return c
	for c in available:
		if c.to_lower() == target_lower:
			return c
	# Klip w bibliotece lub z prefiksem armatury („lib/Idle”, „Armature|Idle”).
	for c in available:
		var cl := c.to_lower()
		if cl.ends_with("/" + target_lower) or cl.ends_with("|" + target_lower) or cl.ends_with("_" + target_lower):
			return c
	return ""


func _clip_loops(logical: StringName) -> bool:
	var meta := anim_meta(species_id, logical)
	if meta.has("loop"):
		return bool(meta["loop"])
	return LOOP_CLIPS.has(logical)


func get_resolved_clips() -> Dictionary:
	return _clip_map.duplicate()


func has_animation_player() -> bool:
	return _anim_player != null and is_instance_valid(_anim_player)


func has_clip(logical: StringName) -> bool:
	return _clip_map.has(logical)


## Długość klipu [s]: z modelu, z data/wildlife_anim.json albo domyślna (logika bez modelu).
func clip_length(logical: StringName) -> float:
	if _anim_player != null and _clip_map.has(logical):
		var anim := _anim_player.get_animation(String(_clip_map[logical]))
		if anim != null:
			return anim.length
	var meta := anim_meta(species_id, logical)
	if meta.has("length"):
		return float(meta["length"])
	return float(DEFAULT_CLIP_SEC.get(logical, 1.0))


## Prędkość przy grunt w klipie (m/s) do dopasowania tempa nóg; 0 = brak danych.
func clip_ground_speed(logical: StringName) -> float:
	return float(anim_meta(species_id, logical).get("ground_speed", 0.0))


func _reset_anim_layer() -> void:
	_base_clip = &"Idle"
	_base_speed = 1.0
	_shown_base = &""
	_trans_prev_base = &""
	_shot_clip = &""
	_shot_prio = -1
	_shot_left = 0.0
	_shot_hold = false
	_shot_queue.clear()
	_last_played = &""
	_last_speed = 0.0
	_move_speed = 0.0
	oneshot_log.clear()
	fidget_history.clear()
	last_reaction = &""
	death_clip = &"Death"
	_fidget_timer = _rng.randf_range(0.8, 2.5)
	_idle_alt = false
	poise = poise_max
	_poise_delay = 0.0
	_stagger_recent = 0.0
	fatigue = 0.0
	rage_timer = 0.0
	_last_hit_dir = Vector3.ZERO
	_last_hit_heavy = false
	_trail = PackedVector3Array()
	_trail_t = PackedFloat32Array()
	_trail_rec = 0.0
	_last_seen_t = -100.0
	search_count = 0
	reacquire_count = 0
	investigate_count = 0
	circle_count = 0
	_circle_t = 0.0
	_circle_backoff = 0.0
	_circle_dir = 1.0 if _rng.randf() < 0.5 else -1.0
	_flee_backoff = 0.0
	_attack_pre = 0.0
	_forced_attack = &""
	_pounce_window = Vector2(-1.0, -1.0)
	last_attack_clip = &""
	last_attack_damage = 0.0
	attack_misses = 0
	attack_clip_log.clear()
	_bluff = false
	_bluffs_done = 0
	_bluff_wait = 0.0
	bluff_count = 0
	_cornered_t = 0.0
	_defend_cd = 0.0
	defend_count = 0
	_rest_sit = false
	_rest_doze = false
	_leap_t = -1.0
	leap_count = 0
	_was_on_floor = true


## Klip bazowy stanu (pętla albo przejście sterowane czasem stanu). Klip z kategorią z danych
## (trafienie, atak, taktyka, odruch…) idzie jako one-shot przez play_oneshot.
func _play_anim(logical: StringName, force_restart: bool = false, speed: float = 1.0) -> void:
	if clip_category(logical) != &"":
		play_oneshot(logical, -1.0, speed)
		return
	var changed := logical != _base_clip
	_base_clip = logical
	_base_speed = speed
	if _shot_clip != &"":
		# Zmiana zamiaru w trakcie przejścia ruchu (ruszanie → stop, hamowanie → znów bieg): przejście
		# ustępuje od razu nowemu (np. Run_Start → Run_Stop), bez dogrywania do końca.
		if not (changed and _shot_clip in [&"Walk_Start", &"Run_Start", &"Walk_Stop", &"Run_Stop"] and _shot_queue.is_empty()):
			return  # klip bazowy wróci po one-shocie (wznowienie)
		_shot_clip = &""
		_shot_prio = -1
		_shot_hold = false
		_trans_prev_base = &""
	if changed or force_restart or current_anim_logical != logical or _shown_base != logical:
		_show_base(force_restart)
	elif _anim_player != null:
		_anim_player.speed_scale = speed


## Pokazuje klip bazowy; przy zmianie z bezruchu w ruch (i odwrotnie) wstawia przejście Walk_Start /
## Run_Start / Walk_Stop / Run_Stop zależnie od rzeczywistej prędkości ciała.
func _show_base(force_restart: bool) -> void:
	var logical := _base_clip
	if not force_restart and _shown_base != logical and _shown_base != &"":
		var trans := _transition_clip(_shown_base, logical)
		if trans != &"":
			_trans_prev_base = _shown_base
			_shown_base = logical
			_start_shot(trans, -1.0, _transition_rate(trans), clip_priority(trans))
			return
	_shown_base = logical
	_raw_play(logical, _base_speed, force_restart)


func _transition_clip(from: StringName, to: StringName) -> StringName:
	var from_moving := MOVING_CLIPS.has(from)
	var to_moving := MOVING_CLIPS.has(to)
	var out: StringName = &""
	if to_moving and not from_moving and _last_speed < 0.5 and not is_dead:
		if to == &"Run":
			out = &"Run_Start"
		elif WALK_FAMILY.has(to):
			out = &"Walk_Start"
		elif to == &"Track" and from != &"Track_In":
			out = &"Track_In"
	elif from_moving and not to_moving:
		if from == &"Run" and _last_speed > run_speed * 0.5:
			out = &"Run_Stop"
		elif WALK_FAMILY.has(from) and _last_speed > 0.6:
			out = &"Walk_Stop"
		elif from == &"Track" and to != &"Track_Out":
			out = &"Track_Out"
	if out != &"" and not has_clip(out):
		return &""
	return out


## Tempo klipu ruszania: ostatni krok w tempie docelowego chodu (stopy bez poślizgu).
func _transition_rate(trans: StringName) -> float:
	if trans == &"Walk_Start":
		var gs := clip_ground_speed(&"Walk")
		var goal := walk_speed * _walk_mult() * (0.8 if species_id == &"lynx" else 1.0)
		return clampf(goal / gs, 0.7, 1.3) if gs > 0.1 else 1.0
	return 1.0


## Klip jednorazowy z priorytetem kategorii (albo podanym): przerywa one-shot o niższym/równym priorytecie,
## odrzucany, gdy gra ważniejszy. clip_sec = czas klipu do odegrania (−1 = cała długość; pętle, np. Down
## albo Stun, trzymane tyle sekund). Zwraca false, gdy klipu brak w modelu albo przegrał priorytetem.
func play_oneshot(clip: StringName, clip_sec: float = -1.0, speed: float = 1.0, prio: int = -1) -> bool:
	if _anim_player != null and not _clip_map.has(clip):
		return false
	var p := prio if prio >= 0 else clip_priority(clip)
	if _shot_clip != &"" and p < _shot_prio:
		return false
	_shot_queue.clear()
	_start_shot(clip, clip_sec, speed, p)
	return true


## Łańcuch one-shotów (np. Notice → Sniff_Air): elementy StringName albo [clip, czas_klipu, tempo].
## Brakujące w modelu klipy są pomijane. Cały łańcuch ma priorytet pierwszego klipu (lub podany).
func play_chain(items: Array, prio: int = -1) -> bool:
	var norm: Array = []
	for it: Variant in items:
		var e: Array = it as Array if it is Array else [it, -1.0, 1.0]
		var c := StringName(String(e[0]))
		if _anim_player == null or _clip_map.has(c):
			norm.append([c, float(e[1]) if e.size() > 1 else -1.0, float(e[2]) if e.size() > 2 else 1.0])
	if norm.is_empty():
		return false
	var first: Array = norm[0]
	var p := prio if prio >= 0 else clip_priority(first[0] as StringName)
	if not play_oneshot(first[0] as StringName, float(first[1]), float(first[2]), p):
		return false
	for i in range(1, norm.size()):
		var e: Array = norm[i]
		_shot_queue.append([e[0], e[1], e[2], p])
	return true


## Czas [s] łańcucha klipów (bez brakujących).
func chain_length(items: Array) -> float:
	var t := 0.0
	for it: Variant in items:
		var e: Array = it as Array if it is Array else [it, -1.0, 1.0]
		var c := StringName(String(e[0]))
		if _anim_player != null and not _clip_map.has(c):
			continue
		var sec := float(e[1]) if e.size() > 1 and float(e[1]) > 0.0 else clip_length(c)
		t += sec / maxf(float(e[2]) if e.size() > 2 else 1.0, 0.05)
	return t


func _start_shot(clip: StringName, clip_sec: float, speed: float, p: int) -> void:
	# Przerwane przejście start/stop: po nowym one-shocie przejście zostanie ocenione od nowa.
	if _shot_clip in [&"Walk_Start", &"Run_Start", &"Walk_Stop", &"Run_Stop"] and _trans_prev_base != &"":
		_shown_base = _trans_prev_base
		_trans_prev_base = &""
	_shot_clip = clip
	_shot_prio = p
	var spd := maxf(speed, 0.05)
	_shot_left = (clip_sec if clip_sec > 0.0 else clip_length(clip)) / spd
	if DEATH_CLIPS.has(clip):
		_shot_left = INF
	var cat := clip_category(clip)
	_shot_hold = ((cat == &"tactical" or cat == &"flee" or cat == &"fidget") and not NO_HOLD_CLIPS.has(clip)) or EXIT_CLIPS.has(clip)
	if clip == &"Walk_Stop" or clip == &"Run_Stop":
		_stop_speed = _move_speed
	oneshot_log.append(clip)
	if oneshot_log.size() > 48:
		oneshot_log.remove_at(0)
	_raw_play(clip, spd, true)


## Upływ czasu one-shotów (fizyka, także przy LOD animacji); koniec = następny w łańcuchu albo wznowienie bazy.
func _tick_anim_layer(delta: float) -> void:
	_clock += delta
	if _shot_clip == &"":
		return
	_shot_left -= delta
	if _shot_left <= 0.0:
		_end_shot()


func _end_shot() -> void:
	if not _shot_queue.is_empty():
		var e: Array = _shot_queue.pop_front()
		var c := e[0] as StringName
		_start_shot(c, float(e[1]), float(e[2]), maxi(int(e[3]), clip_priority(c)))
		return
	_shot_clip = &""
	_shot_prio = -1
	_shot_hold = false
	_trans_prev_base = &""
	if is_dead:
		return
	_show_base(false)


## Przerywa one-shot (i łańcuch) o priorytecie ≤ max_prio; klip bazowy wraca od razu.
func cancel_oneshot(max_prio: int) -> void:
	if _shot_clip == &"" or _shot_prio > max_prio:
		return
	_shot_queue.clear()
	_shot_left = 0.0
	_end_shot()


func is_oneshot_active() -> bool:
	return _shot_clip != &""


func active_oneshot() -> StringName:
	return _shot_clip


func base_clip() -> StringName:
	return _base_clip


func _raw_play(logical: StringName, speed: float, force_restart: bool) -> void:
	current_anim_logical = logical
	var clip: String = String(_clip_map.get(logical, ""))
	if clip.is_empty():
		# Brakujące klipy opcjonalne: Eat → Graze, Howl/Alert → Idle, Lie_Down/Stand_Up → Rest/Idle.
		var alt: Array[StringName] = []
		match logical:
			&"Eat":
				alt = [&"Graze", &"Idle"]
			&"Lie_Down":
				alt = [&"Rest", &"Idle"]
			&"Track":
				alt = [&"Walk", &"Idle"]
			&"Pace_L", &"Pace_R", &"Back_Off", &"Limp", &"Walk_Tired":
				alt = [&"Walk", &"Idle"]
			&"Sit", &"Doze":
				alt = [&"Rest", &"Idle"]
			_:
				alt = [&"Idle"]
		for a in alt:
			if _clip_map.has(a):
				clip = String(_clip_map[a])
				break
	last_anim_played = clip if not clip.is_empty() else String(logical)
	if _anim_player == null or clip.is_empty():
		_last_played = logical
		return
	_anim_player.speed_scale = speed
	if not force_restart and _anim_player.current_animation == clip and _anim_player.is_playing():
		_last_played = logical
		return
	# Zmiana chodu (stęp ↔ kłus ↔ bieg, krążenie): nowa pętla od tej samej fazy kroku, żeby nogi się nie krzyżowały.
	var phase := -1.0
	if not force_restart and MOVING_CLIPS.has(logical) and MOVING_CLIPS.has(_last_played) and _anim_player.current_animation_length > 0.05:
		phase = fposmod(_anim_player.current_animation_position / _anim_player.current_animation_length, 1.0)
	_anim_player.play(clip, blend_time(_last_played, logical))
	if force_restart:
		_anim_player.seek(0.0, true)
	elif phase >= 0.0:
		_anim_player.seek(phase * _anim_player.current_animation_length, false)
	_last_played = logical
	_prev_anim_phase = -1.0


## Klip chodu dla prędkości: Stalk przy skradaniu (ryś), Trot, gdy prędkość wyraźnie przekracza
## ground_speed stępa (wilk 2,6 m/s przy stępie 2,18 m/s), inaczej Walk. Brak klipu w modelu = Walk.
func walk_clip_for(speed: float, stalking: bool) -> StringName:
	if stalking and _clip_map.has(&"Stalk"):
		return &"Stalk"
	# Kondycja: ranne zwierzę kuleje, zmęczone idzie ciężkim krokiem (TODO(blocker: B34) progi z danych).
	if not stalking and is_limping() and _clip_map.has(&"Limp"):
		return &"Limp"
	if not stalking and fatigue > 0.6 and _clip_map.has(&"Walk_Tired"):
		return &"Walk_Tired"
	if not stalking and _clip_map.has(&"Trot"):
		var walk_gs := clip_ground_speed(&"Walk")
		if walk_gs > 0.01 and speed >= walk_gs * 1.15:
			return &"Trot"
	return &"Walk"


## Tempo nóg = prędkość / ground_speed klipu (bez ślizgania stóp).
func _sync_gait_speed(clip: StringName, speed: float) -> void:
	if _anim_player == null or current_anim_logical != clip:
		return  # gra one-shot (przejście, obrót, odruch) — własne tempo klipu
	var gs := clip_ground_speed(clip)
	if gs <= 0.01:
		gs = walk_speed if clip == &"Walk" else run_speed
	_anim_player.speed_scale = clampf(speed / gs, 0.35, 2.2) if speed > 0.05 else 0.6


## Ranne zwierzę (HP poniżej limp_hp_ratio) kuleje i zwalnia.
func is_limping() -> bool:
	return _hp_ratio() < float(species_config(species_id).get("limp_hp_ratio", 0.0))


## Mnożnik prędkości stępu wg kondycji (kulejące i zmęczone wolniej).
func _walk_mult() -> float:
	if is_limping():
		return 0.72
	if fatigue > 0.6:
		return 0.85
	return 1.0


## Nastroje i kondycja (testy, diagnostyka): strach, wściekłość, zmęczenie, ból, pewność siebie.
func mood() -> Dictionary:
	var fear := 0.0
	if state == State.FLEE:
		fear = 1.0
	elif state == State.ALERT and role == &"herbivore":
		fear = 0.5
	elif role != &"herbivore" and _hp_ratio() <= flee_hp_ratio:
		fear = 0.8
	var pack := 0
	for o in nearby_actors:
		if is_instance_valid(o) and o != self and not o.is_dead and o.species_id == species_id and o.is_engaged():
			pack += 1
	return {
		"fear": fear, "rage": rage_timer > 0.0, "fatigue": fatigue,
		"pain": clampf(1.0 - _hp_ratio(), 0.0, 1.0), "limping": is_limping(),
		"confidence": clampf(0.4 + 0.2 * float(pack) + 0.4 * _hp_ratio() - fear * 0.6, 0.0, 1.0),
	}


## LOD animacji: 0 = co klatkę, inaczej przesuwanie z częstotliwością hz (dalekie zwierzęta).
## Zjeżenie sierści (0..1) dla FurCoat: warczenie, pościg i atak drapieżnika.
func fur_aggression() -> float:
	if is_dead:
		return 0.0
	if active_oneshot() == &"Snarl" or state == State.ATTACK:
		return 1.0
	if role != &"herbivore" and (state == State.CHASE or state == State.CIRCLE):
		return 0.8
	return 0.0


## Mokra sierść dla FurCoat: brodzenie w wodzie.
func fur_wetness() -> float:
	return 1.0 if is_inside_tree() and global_position.y < WATER_GROUND_Y else 0.0


func set_anim_update_rate(hz: float) -> void:
	if is_equal_approx(hz, _anim_rate):
		return
	_anim_rate = hz


func _process(delta: float) -> void:
	if _anim_player == null:
		return
	_anim_accum += delta
	if _anim_rate <= 0.0 or _anim_accum >= 1.0 / _anim_rate:
		_anim_player.advance(_anim_accum)
		if feet != null:
			feet.update(self, _anim_accum, feet_enabled and _anim_rate <= 0.0)
		_anim_accum = 0.0


## Prędkość obrotu ciała [rad/s] (dodatnia = w lewo) i ruchu naprzód [m/s] — dla WildlifeFeet.
func yaw_velocity() -> float:
	return _yaw_vel


func body_speed() -> float:
	return _move_speed


func is_walking_clip() -> bool:
	return MOVING_CLIPS.has(current_anim_logical) and _move_speed > 0.2


func _attach_hit_flash(root_node: Node) -> void:
	if _flash_mat == null and ResourceLoader.exists(HIT_FLASH_SHADER_PATH):
		_flash_mat = ShaderMaterial.new()
		_flash_mat.shader = load(HIT_FLASH_SHADER_PATH) as Shader
	if _flash_mat == null:
		return
	var stack: Array[Node] = [root_node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			mi.material_overlay = _flash_mat
			mi.set_instance_shader_parameter("flash_amount", 0.0)
			_flash_meshes.append(mi)
		stack.append_array(n.get_children())


func _set_flash(amount: float) -> void:
	for mi in _flash_meshes:
		if is_instance_valid(mi):
			mi.set_instance_shader_parameter("flash_amount", amount)


# --- kontrakt walki i polowania ---------------------------------------------------------------------

## Trafienie (broń biała, bełt, inne zwierzę). Kontrakt 4-argumentowy jak manekiny;
## attacker (opcjonalny) podają zwierzęta, żeby ofiara wiedziała, przed kim uciekać.
func take_hit(damage: float, p_attacker_id: int, is_heavy: bool, direction: Vector3, attacker: Node = null) -> Dictionary:
	if is_dead:
		return {"damage": 0.0, "hp": 0.0, "is_dead": true, "species": String(species_id)}
	if fur != null:
		fur.impulse(direction)
	var dealt := maxf(damage, 0.0)
	current_hp = maxf(0.0, current_hp - dealt)
	hits_taken += 1
	last_damage_taken = dealt
	last_attacker_id = p_attacker_id
	_flash_time = HIT_FLASH_DURATION
	_set_flash(1.0)
	hit_received.emit(dealt, p_attacker_id, is_heavy)
	if director != null and director.has_method("report_noise"):
		director.call("report_noise", global_position, float((director_cfg().get("noise", {}) as Dictionary).get("animal_hit", 20.0)))

	var flat_dir := Vector3(direction.x, 0.0, direction.z)
	if flat_dir.length_squared() > 0.0001:
		flat_dir = flat_dir.normalized()
	var kb_scale := 0.3 if species_id == &"bear" else (1.0 if is_heavy else 0.6)
	_knockback_vel = flat_dir * (4.0 * kb_scale)
	_last_hit_dir = flat_dir
	_last_hit_heavy = is_heavy

	if current_hp <= 0.0:
		_die(p_attacker_id)
		return {"damage": dealt, "hp": 0.0, "is_dead": true, "species": String(species_id)}

	# Równowaga (poise): ciężkie ciosy łamią ją szybciej; regeneracja po chwili bez trafień.
	poise -= dealt * (1.6 if is_heavy else 1.0)
	_poise_delay = 1.2
	var resolved: Node3D = attacker as Node3D if attacker is Node3D else _resolve_attacker(p_attacker_id)
	# Niedźwiedź w trakcie własnego ciosu nie przerywa go lekkim trafieniem (masa, pancerz z futra i tłuszczu).
	if species_id == &"bear" and state == State.ATTACK and not is_heavy and poise > 0.0 and _attack_pre <= 0.0:
		last_reaction = &""
		_provoked_timer = 16.0
		return {"damage": dealt, "hp": current_hp, "is_dead": false, "species": String(species_id)}
	var reaction := _choose_reaction(dealt, is_heavy, flat_dir)
	if state == State.ATTACK:
		_cancel_attack_hits()  # cios przerwany trafieniem
	_leap_t = -1.0
	# Reakcja przed decyzją AI: ryk / ucieczka wejdą do kolejki po klipie trafienia. Gdy trwa ważniejsza
	# reakcja (zwierzę leży powalone, ogłuszone), lekki cios jej nie przerywa ani nie skraca.
	var played := play_chain(reaction["chain"] as Array, clip_priority(&"Hit") if String(reaction["cat"]) == "hit" else -1)
	_flinch_timer = float(reaction["incap"]) if played else maxf(_flinch_timer, float(reaction["incap"]))
	if not played:
		reaction["chain"] = [_shot_clip if _shot_clip != &"" else &"Hit"]
	var first: Variant = (reaction["chain"] as Array)[0]
	last_reaction = StringName(String((first as Array)[0])) if first is Array else StringName(String(first))
	_react_to_damage(resolved, flat_dir)
	return {"damage": dealt, "hp": current_hp, "is_dead": false, "species": String(species_id)}


## Dobór reakcji na trafienie: kierunek (lokalny wektor pchnięcia), siła, równowaga, stan i gatunek.
## Zwraca {"chain": [...], "incap": s (czas bez decyzji AI), "cat": kategoria}.
func _choose_reaction(dealt: float, is_heavy: bool, push: Vector3) -> Dictionary:
	var sp := species_config(species_id)
	var local := global_transform.basis.inverse() * push if push.length_squared() > 0.0001 else Vector3(0.0, 0.0, 1.0)
	var chain: Array = []
	var incap := 0.3
	var cat := "hit"
	if poise <= 0.0:
		poise = poise_max
		_stagger_recent = 2.5
		if is_heavy and has_clip(&"Knockdown") and has_clip(&"Get_Up"):
			var dr: Array = sp.get("down_sec", [1.0, 1.6])
			var down := _rng.randf_range(float(dr[0]), float(dr[1]))
			chain = [&"Knockdown", [&"Down", down, 1.0], &"Get_Up"]
			incap = clip_length(&"Knockdown") + down + clip_length(&"Get_Up") - 0.15
			_knockback_vel *= 1.3
			cat = "knockdown"
		else:
			chain = [&"Stagger"]
			incap = clip_length(&"Stagger") * 0.85
	elif is_heavy and _stagger_recent > 0.0 and has_clip(&"Stun"):
		var sr: Array = sp.get("stun_sec", [1.4, 2.0])
		var stun := _rng.randf_range(float(sr[0]), float(sr[1]))
		chain = [[&"Stun", stun, 1.0], &"Stun_Recover"]
		incap = stun + clip_length(&"Stun_Recover") - 0.1
		_stagger_recent = 0.0
		cat = "stun"
	elif is_heavy:
		var c: StringName = &"Knockback" if local.z > 0.5 and species_id != &"bear" and has_clip(&"Knockback") else &"Hit_Heavy"
		if not has_clip(c):
			c = &"Hit"
		chain = [c]
		incap = clampf(clip_length(c) * (0.6 if species_id == &"bear" else 0.8), 0.2, 0.9)
		_stagger_recent = 2.0
	else:
		var c: StringName = &"Hit"
		var running := (state == State.FLEE or state == State.CHASE) and _real_speed() > run_speed * 0.55
		if running and _rng.randf() < 0.5 and has_clip(&"Stumble"):
			c = &"Stumble"
		elif role != &"herbivore" and dealt >= max_hp * 0.12 and _rng.randf() < 0.5 and has_clip(&"Yelp"):
			c = &"Yelp"
		elif local.z < -0.5:
			c = &"Hit_Back"
		elif local.x > 0.45:
			c = &"Hit_L"  # cios z lewej pcha w prawo (+X)
		elif local.x < -0.45:
			c = &"Hit_R"
		if not has_clip(c):
			c = &"Hit"
		chain = [c]
		var hit_len := clip_length(c)
		incap = clampf(hit_len * (0.55 if species_id == &"bear" else 0.85), 0.12, 0.7)
	return {"chain": chain, "incap": incap, "cat": cat}


func _cancel_attack_hits() -> void:
	_attack_hit_applied = true
	_attack_hit_idx = _attack_hits.size()
	_attack_pre = 0.0
	_pounce_window = Vector2(-1.0, -1.0)


## Obrażenia od efektów statusu (podpalenie, wychłodzenie, wybuch ognia — StatusEffectSystem, co 0,5 s):
## spadek HP bez zachwiania i klipu trafienia; śmierć zwykłą ścieżką (_die → trofeum i łowy bez zmian).
## Zwierzę reaguje zachowaniem (ucieczka / gniew na źródło), nie animacją ciosu.
func apply_status_damage(amount: float, kind: StringName, source: Node) -> void:
	if is_dead or amount <= 0.0:
		return
	current_hp = maxf(0.0, current_hp - amount)
	last_damage_taken = amount
	var src_id := 0
	if source != null and is_instance_valid(source) and "attacker_id" in source:
		src_id = int(source.get("attacker_id"))
	if src_id != 0:
		last_attacker_id = src_id
	if current_hp <= 0.0:
		_last_hit_heavy = kind == &"fire"
		_die(last_attacker_id)
		return
	var src3 := source as Node3D if source is Node3D and is_instance_valid(source) else null
	if src3 != null and _flinch_timer <= 0.0 and not is_engaged() and state != State.ALERT:
		_react_to_damage(src3, (global_position - src3.global_position).normalized())


## Zastraszenie (perk Postrach / Samiec alfa): ucieczka od source przez duration s ze spłoszeniem
## (Startle / syk rysia), potem powrót do czujności. false = martwe albo już ucieka.
func frighten(source: Node, duration: float) -> bool:
	if is_dead or state == State.FLEE or duration <= 0.0:
		return false
	var src3 := source as Node3D if source is Node3D and is_instance_valid(source) else null
	var from := src3.global_position if src3 != null else global_position + global_transform.basis.z * 5.0
	_provoked_timer = 0.0
	_release_token()
	start_flee(from, src3, true, false)
	if state != State.FLEE:
		return false
	_frighten_left = duration
	_state_timer = maxf(_state_timer, duration)
	return true


func _react_to_damage(attacker: Node3D, hit_dir: Vector3) -> void:
	var from := attacker.global_position if attacker != null else (global_position - hit_dir * 8.0)
	if role == &"herbivore":
		start_flee(from, attacker, false)
		return
	# Drapieżnik / niedźwiedź: przy niskim HP albo pod ciosami dużo silniejszego zwierzęcia odwrót, inaczej kontratak.
	var stronger := attacker is WildlifeActor and (attacker as WildlifeActor).max_hp > max_hp * 1.5
	if _hp_ratio() <= flee_hp_ratio or stronger:
		start_flee(from, attacker, false)
		return
	var was_engaged := _provoked_timer > 0.0 and state == State.CHASE
	_provoked_timer = 16.0
	if attacker != null:
		_begin_chase(attacker, ChaseKind.PLAYER if not (attacker is WildlifeActor) else ChaseKind.INTRUDER)
		if species_id == &"black_wolf":
			_alert_packmates(attacker)
		elif species_id == &"bear" and not was_engaged:
			# Sprowokowany niedźwiedź staje i ryczy, zanim zaszarżuje (ostrzeżenie dla gracza).
			play_action([&"Rear_Up", &"Roar"], 1.8)
		# Wściekłość: ranny i sprowokowany niedźwiedź (lub wilk) ryczy i atakuje częściej, cięższymi ciosami.
		if rage_timer <= 0.0 and _hp_ratio() < 0.6 and role != &"herbivore" and species_id != &"lynx":
			rage_timer = 20.0
			if species_id == &"bear":
				play_action([&"Roar"], 1.4)
			else:
				play_action([&"Growl", &"Snarl"], 0.8)


func _hp_ratio() -> float:
	return current_hp / maxf(max_hp, 1.0)


func _resolve_attacker(p_attacker_id: int) -> Node3D:
	var p := _get_player()
	if p != null and not _is_node_dead(p):
		if "attacker_id" in p and int(p.get("attacker_id")) == p_attacker_id:
			return p
	for other in nearby_actors:
		if is_instance_valid(other) and not other.is_dead and other.attacker_id == p_attacker_id:
			return other
	return p


func _alert_packmates(threat: Node3D) -> void:
	# Wataha wyje przy alarmie (gdy model ma klip Howl) — alarmujący wilk wyje krótko w miejscu.
	if species_id == &"black_wolf" and threat is PlayerController and has_clip(&"Howl") and not _howled:
		_howled = true
		play_action([&"Howl"], 1.2)
	for other in nearby_actors:
		if other == self or not is_instance_valid(other) or other.is_dead:
			continue
		if other.species_id != species_id:
			continue
		if pack_id >= 0 and other.pack_id >= 0 and other.pack_id != pack_id and other.global_position.distance_to(global_position) > herd_alert_radius * 0.5:
			continue
		if other.global_position.distance_to(global_position) <= herd_alert_radius:
			other.alert_pack(threat)


## Alarm watahy: natychmiastowy pościg za wskazanym celem (gracz albo ofiara).
func alert_pack(threat: Node3D) -> void:
	if is_dead or threat == null or not is_instance_valid(threat) or threat == self:
		return
	if threat is WildlifeActor and (threat as WildlifeActor).role == &"herbivore":
		_hunger = 0.0
		if state != State.CHASE and state != State.ATTACK:
			_begin_chase(threat, ChaseKind.PREY)
		return
	_provoked_timer = maxf(_provoked_timer, 14.0)
	if state != State.ATTACK and state != State.CIRCLE and (target_node != threat or state != State.CHASE):
		_begin_chase(threat, ChaseKind.PLAYER)


## Alarm stada roślinożerców: ucieczka od tego samego zagrożenia (z krótkim opóźnieniem reakcji).
func herd_alarm(from_pos: Vector3, threat: Node3D) -> void:
	if is_dead or state == State.FLEE:
		return
	start_flee(from_pos, threat, true, false)
	_flee_delay = maxf(_flee_delay, _rng.randf_range(0.1, 0.45))


## Niedźwiedź (lub inny silniejszy) szarżuje na intruza: intruz ucieka.
func on_charged_by(aggressor: Node3D) -> void:
	if is_dead or aggressor == null:
		return
	start_flee(aggressor.global_position, aggressor, true)


func _die(p_attacker_id: int) -> void:
	if is_dead:
		return
	is_dead = true
	corpse_time = 0.0
	var p := _get_player()
	killed_by_player = p != null and "attacker_id" in p and int(p.get("attacker_id")) == p_attacker_id
	target_node = null
	feast_target = null
	velocity = Vector3.ZERO
	if is_in_group(&"enemies"):
		remove_from_group(&"enemies")
	# Gracz i broń przechodzą przez ciało; maska 1 trzyma je na ziemi. Oskórowanie: klawisz F (reżyser).
	collision_layer = 0
	collision_mask = 1
	_release_token()
	_enter_state(State.DEAD)
	died.emit(species_id, self)


## Wariant śmierci: ciężki cios / ogromne obrażenia = szybkie załamanie (Death); inaczej długa sekwencja
## (zachwianie, próba ustania, kolana, ostatni oddech, upadek na bok, wiotczenie, drgawki, bezruch) —
## na bok, w który pcha cios (meta fall_side: +1 pada na lewy bok −X, −1 na prawy +X).
func _choose_death() -> StringName:
	var overkill := last_damage_taken >= max_hp * 0.35 or _last_hit_heavy
	if overkill and _rng.randf() < 0.7:
		return &"Death"
	var local := global_transform.basis.inverse() * _last_hit_dir if _last_hit_dir.length_squared() > 0.0001 else Vector3.ZERO
	if absf(local.x) < 0.3 and _rng.randf() < 0.4:
		return &"Death"
	var want := -1.0 if local.x > 0.0 else 1.0
	if absf(local.x) < 0.3:
		want = 1.0 if _rng.randf() < 0.5 else -1.0
	var options: Array[StringName] = []
	for c: StringName in [&"Death_2", &"Death_3"]:
		if has_clip(c) and signf(float(anim_meta(species_id, c).get("fall_side", 1.0))) == want:
			options.append(c)
	if options.is_empty():
		return &"Death"
	return options[_rng.randi() % options.size()]


func is_death_clip(c: StringName) -> bool:
	return DEATH_CLIPS.has(c)


## Zbieranie trofeum / skóry po upolowaniu zwierzęcia (raz na zwierzę).
func harvest() -> Dictionary:
	if not is_dead:
		return {"species": String(species_id), "loot_name": "", "already_harvested": false, "ok": false}
	if is_harvested:
		return {"species": String(species_id), "loot_name": loot_name, "already_harvested": true, "ok": false}
	is_harvested = true
	harvested_time = 0.0
	harvested.emit(species_id, loot_name)
	return {"species": String(species_id), "loot_name": loot_name, "already_harvested": false, "ok": true}


func can_be_harvested() -> bool:
	return is_dead and not is_harvested


# --- bełty wbite w ciało (BoltProjectiles) ---------------------------------------------------------

## Przyczepia węzeł bełtu do najbliższej kości (porusza się z animacją) albo do ciała.
func attach_projectile(node: Node3D, hit_pos: Vector3) -> bool:
	if node == null or not is_inside_tree():
		return false
	var parent: Node3D = _visual_root if _visual_root != null else self
	if _skeleton != null and _skeleton.get_bone_count() > 0:
		var best := -1
		var best_d := INF
		for i in _skeleton.get_bone_count():
			var bp := (_skeleton.global_transform * _skeleton.get_bone_global_pose(i)).origin
			var d := bp.distance_squared_to(hit_pos)
			if d < best_d:
				best_d = d
				best = i
		if best >= 0:
			if not _bone_attach.has(best) or not is_instance_valid(_bone_attach[best]):
				var ba := BoneAttachment3D.new()
				ba.name = "Stuck_%s" % _skeleton.get_bone_name(best)
				ba.bone_idx = best
				_skeleton.add_child(ba)
				_bone_attach[best] = ba
			parent = _bone_attach[best] as Node3D
	node.reparent(parent, true)
	_stuck_projectiles.append(node)
	return true


## Oddaje wbite bełty do BoltProjectiles (ponowne użycie z puli, zniknięcie ciała).
func release_stuck_projectiles() -> void:
	if _stuck_projectiles.is_empty():
		return
	var sys: Node = null
	if is_inside_tree():
		for n in get_tree().get_nodes_in_group(&"bolt_projectiles"):
			if n.has_method("release_attached_to"):
				sys = n
				break
	if sys != null:
		sys.call("release_attached_to", self)
	else:
		for b in _stuck_projectiles:
			if is_instance_valid(b):
				b.visible = false
	_stuck_projectiles.clear()


func stuck_projectile_count() -> int:
	var n := 0
	for b in _stuck_projectiles:
		if is_instance_valid(b) and is_ancestor_of(b):
			n += 1
	return n


# --- główna pętla fizyki i maszyna stanów AI --------------------------------------------------------

func _physics_process(delta: float) -> void:
	if _flash_time > 0.0:
		_flash_time = maxf(0.0, _flash_time - delta)
		_set_flash(_flash_time / HIT_FLASH_DURATION)

	_tick_anim_layer(delta)
	if is_dead:
		corpse_time += delta
		if is_harvested:
			harvested_time += delta
		_tick_corpse(delta)
		return

	_tick_condition(delta)
	var yaw_d := wrapf(rotation.y - _yaw_last, -PI, PI) / maxf(delta, 0.001)
	_yaw_last = rotation.y
	_yaw_vel = lerpf(_yaw_vel, clampf(yaw_d, -8.0, 8.0), 1.0 - exp(-delta * 14.0))
	if _habit > 0.0:
		_habit -= delta
	if _trunk_free_t > 0.0:
		_trunk_free_t -= delta
		if _trunk_free_t <= 0.0:
			_free_trunk()
	if _attack_cd_timer > 0.0:
		_attack_cd_timer = maxf(0.0, _attack_cd_timer - delta)
	if _provoked_timer > 0.0:
		_provoked_timer = maxf(0.0, _provoked_timer - delta)
	if _repath > 0.0:
		_repath -= delta

	if _flinch_timer > 0.0:
		_flinch_timer = maxf(0.0, _flinch_timer - delta)
		_knockback_vel = _knockback_vel.move_toward(Vector3.ZERO, 12.0 * delta)
		_move_body(_knockback_vel, delta)
		if _flinch_timer <= 0.0:
			_resume_state_anim()
		return

	# Skok przez niską przeszkodę: lot wg zdarzeń klipu Leap (odbicie, lądowanie), bez decyzji AI.
	if _leap_t >= 0.0:
		_tick_leap(delta)
		return

	_sense_timer -= delta
	if _sense_timer <= 0.0:
		_sense_timer = SENSE_INTERVAL
		if _hunger > 0.0:
			_hunger = maxf(0.0, _hunger - SENSE_INTERVAL)
		if _calm_timer > 0.0:
			_calm_timer = maxf(0.0, _calm_timer - SENSE_INTERVAL)
		_sense_environment()

	# Akcja w miejscu (ryk niedźwiedzia, warczenie i wycie wilka): stoi zwrócony do celu, potem wraca do stanu.
	if _action_lock > 0.0:
		_action_lock = maxf(0.0, _action_lock - delta)
		if target_node != null and is_instance_valid(target_node):
			_turn_toward(target_node.global_position - global_position, delta)
		_locomote(Vector3.ZERO, 0.0, delta, &"walk")
		if _action_lock <= 0.0:
			_resume_state_anim()
		return

	_state_timer -= delta
	_state_elapsed += delta
	match state:
		State.IDLE:
			_tick_still(delta, true)
		State.WANDER:
			_tick_wander(delta)
		State.GRAZE:
			_tick_still(delta, true)
		State.REST:
			_tick_rest(delta)
		State.ALERT:
			_tick_alert(delta)
		State.FLEE:
			_tick_flee(delta)
		State.CHASE:
			_tick_chase(delta)
		State.ATTACK:
			_tick_attack(delta)
		State.EAT:
			_tick_eat(delta)
		State.INVESTIGATE:
			_tick_investigate(delta)
		State.SEARCH:
			_tick_search(delta)
		State.CIRCLE:
			_tick_circle(delta)
		State.NATURAL:
			_tick_natural(delta)
	_tick_fidget(delta)
	_tick_natural_timer(delta)
	_record_trail(delta)


## Kondycja co klatkę: zmęczenie od biegu, regeneracja równowagi, wygasanie wściekłości.
func _tick_condition(delta: float) -> void:
	_last_speed = _real_speed()
	var sp := species_config(species_id)
	if _last_speed > run_speed * 0.7:
		fatigue = minf(1.0, fatigue + delta / maxf(float(sp.get("fatigue_sec", 20.0)), 1.0))
	else:
		var rec := maxf(float(sp.get("recover_sec", 12.0)), 1.0) * (1.0 if _last_speed > 0.3 else 0.7)
		fatigue = maxf(0.0, fatigue - delta / rec)
	if _poise_delay > 0.0:
		_poise_delay -= delta
	elif poise < poise_max:
		poise = minf(poise_max, poise + _poise_regen * delta)
	if _stagger_recent > 0.0:
		_stagger_recent -= delta
	if rage_timer > 0.0:
		rage_timer = maxf(0.0, rage_timer - delta)
	if _defend_cd > 0.0:
		_defend_cd -= delta


func _enter_state(next_state: State) -> void:
	if state == next_state and next_state != State.ATTACK and next_state != State.REST:
		return
	var prev := state
	_exit_len = 0.0
	state = next_state
	_state_elapsed = 0.0
	_path = PackedVector3Array()
	if prev != State.CHASE and prev != State.ATTACK and prev != State.CIRCLE and next_state != State.CHASE and next_state != State.ATTACK and next_state != State.CIRCLE:
		chase_kind = ChaseKind.NONE
	if prev == State.ATTACK and next_state != State.ATTACK:
		_release_token()
	# Zdarzenia ważniejsze niż odruchy przerywają je od razu (wznowienie nastąpi w nowym stanie).
	match next_state:
		State.FLEE, State.CHASE, State.ATTACK, State.DEAD, State.SEARCH, State.CIRCLE:
			cancel_oneshot(category_priority(&"tactical"))
		State.ALERT, State.INVESTIGATE, State.REST:
			cancel_oneshot(category_priority(&"fidget"))
		_:
			pass
	# Przerwane zachowanie naturalne: wyjście (klip _Out, wstanie) zanim zwierzę ruszy.
	if prev == State.NATURAL and next_state != State.NATURAL:
		_natural_abort(next_state)
	match next_state:
		State.IDLE:
			_state_timer = _rng.randf_range(2.4, 5.5)
			_fidget_timer = minf(_fidget_timer, _rng.randf_range(0.8, 2.4))
			_play_anim(_idle_base())
			if species_id == &"black_wolf" and has_clip(&"Howl") and _rng.randf() < 0.15 and prev != State.DEAD:
				if play_oneshot(&"Howl"):
					_state_timer = maxf(_state_timer, clip_length(&"Howl"))
		State.WANDER:
			_state_timer = _rng.randf_range(5.0, 10.0)
			_wander_goal = _pick_wander_goal()
			_play_anim(walk_clip_for(walk_speed * _walk_mult(), false))
		State.GRAZE:
			_state_timer = _rng.randf_range(4.0, 9.0)
			_fidget_timer = _rng.randf_range(1.5, 3.5)
			_play_anim(&"Graze")
		State.REST:
			rest_phase = RestPhase.DOWN
			_rest_doze = false
			_rest_sit = (species_id == &"black_wolf" or species_id == &"lynx") and has_clip(&"Sit_Down") and has_clip(&"Sit") and _rng.randf() < 0.35
			var down_clip: StringName = &"Sit_Down" if _rest_sit else &"Lie_Down"
			_state_timer = clip_length(down_clip)
			_play_anim(down_clip, true)
		State.ALERT:
			_state_timer = _rng.randf_range(1.6, 3.0)
			_alert_lost = 0.0
			_alert_warned = false
			_alert_start_dist = _flat_dist(global_position, threat_pos)
			_play_anim(&"Alert")
			var ac := _alert_clip()
			var calm_before := prev == State.IDLE or prev == State.WANDER or prev == State.GRAZE or prev == State.INVESTIGATE or prev == State.REST
			if _bluff_wait > 0.0:
				pass  # po pozorowanej szarży łańcuch Bluff_Stop gra już z _do_bluff_stop
			elif ac != &"Alert":
				play_oneshot(ac)
			elif target_node == null:
				play_chain(anim_chain("noise"))  # hałas bez widocznego źródła: nasłuch, rozglądanie
			elif calm_before and _alert_start_dist > 9.0:
				# Łańcuch zauważenia: zamarcie z uniesioną łapą → węszenie w powietrzu → czujna postawa.
				var ch := anim_chain("notice_far")
				if _rng.randf() < 0.35 and ch.size() > 1:
					ch = ch.slice(0, 1)
				play_chain(ch)
			elif calm_before:
				play_chain(anim_chain("notice_near"))
			if is_oneshot_active():
				_state_timer = maxf(_state_timer, _shot_left + 0.8)
		State.FLEE:
			_state_timer = _rng.randf_range(5.0, 8.0)
			flee_count += 1
			_cornered_t = 0.0
			_play_anim(&"Run")
		State.CHASE:
			_state_timer = 14.0
			_chase_elapsed = 0.0
			_lunge_rolled = false
			_play_anim(&"Run")
		State.ATTACK:
			_begin_attack()
		State.EAT:
			_state_timer = maxf(eat_sec, 4.0)
			_play_anim(walk_clip_for(walk_speed, false))
		State.INVESTIGATE:
			_state_timer = 16.0
			_inv_phase = 0
			investigate_count += 1
			_play_anim(&"Alert" if has_clip(&"Alert") else &"Idle")
			play_chain([&"Listen"])
		State.SEARCH:
			_state_timer = float(species_config(species_id).get("search_sec", 18.0))
			_search_phase = 0
			_trail_found = false
			search_count += 1
			_play_anim(walk_clip_for(walk_speed * 1.25, false))
		State.CIRCLE:
			_circle_t = _rng.randf_range(1.3, 2.8)
			_circle_backoff = 0.7 if prev == State.ATTACK else 0.0
			circle_count += 1
			_play_anim(&"Back_Off" if _circle_backoff > 0.0 else (&"Pace_L" if _circle_dir > 0.0 else &"Pace_R"))
		State.DEAD:
			_death_anim_t = 0.0
			death_clip = _choose_death() if has_clip(&"Death_2") else &"Death"
			_shot_queue.clear()
			_shot_clip = &""
			if not play_oneshot(death_clip, -1.0, 1.0, category_priority(&"death")):
				_play_anim(&"Death", true)
	state_changed.emit(int(next_state))


## Klip bezczynności: ciężki oddech po wysiłku, inaczej naprzemiennie dwa warianty spokojnego stania.
func _idle_base() -> StringName:
	if fatigue > 0.45 and has_clip(&"Pant"):
		return &"Pant"
	if _idle_alt and has_clip(&"Idle_2"):
		return &"Idle_2"
	return &"Idle"


func _resume_state_anim() -> void:
	match state:
		State.IDLE:
			_play_anim(_idle_base())
		State.WANDER:
			_play_anim(walk_clip_for(walk_speed * _walk_mult(), false))
		State.GRAZE:
			_play_anim(&"Graze")
		State.REST:
			if rest_phase == RestPhase.LYING:
				_play_anim(&"Sit" if _rest_sit else (&"Doze" if _rest_doze else &"Rest"))
			else:
				_play_anim(&"Idle")
		State.ALERT, State.INVESTIGATE:
			_play_anim(&"Alert")
		State.FLEE, State.CHASE:
			_play_anim(&"Run")
		State.SEARCH:
			_play_anim(&"Track" if _search_phase >= 1 and has_clip(&"Track") else walk_clip_for(walk_speed * 1.25, false))
		State.CIRCLE:
			_play_anim(&"Pace_L" if _circle_dir > 0.0 else &"Pace_R")
		State.EAT:
			_play_anim(&"Eat")
		State.NATURAL:
			if natural_phase == NatPhase.PLAY and _nat_i < _nat_steps.size():
				_play_step()
		_:
			pass


## Klip czujności gatunku: niedźwiedź staje na tylnych łapach (Rear_Up) albo ryczy (Roar), wilk
## warczy (Snarl/Growl) na intruza; brak klipu = zwykły Alert.
func _alert_clip() -> StringName:
	if species_id == &"bear" and target_node != null and not (target_node is WildlifeActor and (target_node as WildlifeActor).role == &"herbivore"):
		for c: StringName in [&"Rear_Up", &"Roar"]:
			if has_clip(c):
				return c
	if species_id == &"black_wolf" and target_node is PlayerController:
		for c: StringName in [&"Snarl", &"Growl"]:
			if has_clip(c):
				return c
	return &"Alert"


## Klip-akcja w miejscu (max_sec), jeśli model go ma; zwraca false, gdy klipu brak (zachowanie pomijane).
func play_action(clips: Array[StringName], max_sec: float) -> bool:
	for c in clips:
		if has_clip(c):
			if _shot_clip != &"" and _shot_prio > clip_priority(c):
				# Trwa ważniejsza reakcja (trafienie): akcja w kolejce po niej.
				_shot_queue.append([c, minf(clip_length(c), max_sec), 1.0, clip_priority(c)])
			else:
				play_oneshot(c, minf(clip_length(c), max_sec))
			_action_lock = minf(clip_length(c), max_sec)
			return true
	return false


func is_in_action() -> bool:
	return _action_lock > 0.0


func _pick_peaceful_state() -> void:
	var roll := _rng.randf()
	if role == &"herbivore":
		if roll < 0.32:
			_enter_state(State.WANDER)
		elif roll < 0.74:
			_enter_state(State.GRAZE)
		elif roll < 0.86:
			_enter_state(State.REST)
		else:
			_enter_state(State.IDLE)
	elif species_id == &"bear":
		if roll < 0.35:
			_enter_state(State.GRAZE)  # żerowanie: korzenie, jagody
		elif roll < 0.65:
			_enter_state(State.WANDER)
		elif roll < 0.85:
			_enter_state(State.REST)
		else:
			_enter_state(State.IDLE)
	elif species_id == &"lynx":
		if roll < 0.35:
			_enter_state(State.WANDER)
		elif roll < 0.70:
			_enter_state(State.REST)
		elif roll < 0.82:
			_enter_state(State.GRAZE)  # węszenie
		else:
			_enter_state(State.IDLE)
	else:
		if roll < 0.48:
			_enter_state(State.WANDER)
		elif roll < 0.70:
			_enter_state(State.REST)
		elif roll < 0.80:
			_enter_state(State.GRAZE)  # węszenie przy ziemi
		else:
			_enter_state(State.IDLE)


func is_peaceful() -> bool:
	return state == State.IDLE or state == State.WANDER or state == State.GRAZE or state == State.REST or state == State.NATURAL


## Spokojne albo tylko zaciekawione (badanie hałasu) — percepcja może je przerwać.
func is_calm() -> bool:
	return is_peaceful() or state == State.INVESTIGATE


func is_engaged() -> bool:
	return state == State.CHASE or state == State.ATTACK or state == State.FLEE or state == State.SEARCH or state == State.CIRCLE


static func state_name(s: int) -> String:
	return ["idle", "wander", "graze", "rest", "alert", "flee", "chase", "attack", "eat", "dead", "investigate", "search", "circle", "natural"][clampi(s, 0, 13)]


# --- percepcja gatunkowa ----------------------------------------------------------------------------

func _sense_environment() -> void:
	var p := _get_player()
	var p_alive := p != null and not _is_node_dead(p)
	var p_dist := _flat_dist(global_position, p.global_position) if p_alive else INF
	if is_sleeping():
		if p_alive and p_dist <= _wake_distance(p):
			_begin_wake(p)
		return
	var p_aware := p_alive and _perceives_player(p, p_dist)
	if p_aware:
		_last_seen_pos = p.global_position
		_last_seen_t = _clock
	match role:
		&"herbivore":
			_sense_herbivore(p, p_alive, p_dist, p_aware)
		&"territorial":
			_sense_bear(p, p_alive, p_dist, p_aware)
		_:
			if species_id == &"lynx":
				_sense_lynx(p, p_alive, p_dist, p_aware)
			else:
				_sense_wolf(p, p_alive, p_dist, p_aware)


## Wzrok (pole widzenia + linia wzroku) albo słuch (hałas gracza: chód, bieg, walka).
func _perceives_player(p: Node3D, dist: float) -> bool:
	if dist <= 3.0:
		return true
	if dist <= player_noise_radius(p) * hearing:
		return true
	if dist > detect_radius:
		return false
	var to := p.global_position - global_position
	to.y = 0.0
	var fwd := -global_transform.basis.z
	fwd.y = 0.0
	if to.length_squared() > 0.0001 and fwd.length_squared() > 0.0001:
		if fwd.normalized().dot(to.normalized()) < cos(deg_to_rad(fov_deg * 0.5)):
			return false
	return _has_line_of_sight(p)


func _has_line_of_sight(p: Node3D) -> bool:
	if not is_inside_tree():
		return true
	var from := global_transform * head_center + Vector3(0.0, 0.1, 0.0)
	var to := p.global_position + Vector3(0.0, 1.2, 0.0)
	var ex: Array[RID] = [get_rid()]
	if p is CollisionObject3D:
		ex.append((p as CollisionObject3D).get_rid())
	var q := PhysicsRayQueryParameters3D.create(from, to, 1, ex)
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()


## Promień słyszalności gracza [m] wg chodu i walki (data/wildlife.json → director.noise).
static func player_noise_radius(p: Node) -> float:
	var n: Dictionary = director_cfg().get("noise", {}) as Dictionary
	if not (p is PlayerController):
		return float(n.get("walk", 9.0))
	var pc := p as PlayerController
	var r := float(n.get("idle", 2.5))
	# Stan ruchu po nazwie (bez zależności od wartości enuma) + prędkość pozioma jako zabezpieczenie.
	match LocomotionState.state_to_name(pc.locomotion.state):
		&"walk":
			r = float(n.get("walk", 9.0))
		&"run":
			r = float(n.get("run", 20.0))
		&"jump", &"fall":
			r = float(n.get("jump", 12.0))
		&"dodge":
			r = float(n.get("evade", 12.0))
		_:
			pass
	var spd := Vector2(pc.velocity.x, pc.velocity.z).length()
	if spd > 4.2:
		r = maxf(r, float(n.get("run", 20.0)))
	elif spd > 0.4:
		r = maxf(r, float(n.get("walk", 9.0)))
	var wc := pc.weapon_controller as MeleeWeaponController
	if wc != null and (wc.is_charging_heavy() or (wc.hitbox_active)):
		r = maxf(r, float(n.get("swing", 14.0)))
	return r


## Najbliższy słyszalny hałas z reżysera (bełty, ciosy); INF, gdy cisza.
func _heard_noise() -> Vector3:
	if director == null or not director.has_method("noise_near"):
		return Vector3.INF
	return director.call("noise_near", global_position, hearing) as Vector3


func _sense_herbivore(p: Node3D, _p_alive: bool, p_dist: float, p_aware: bool) -> void:
	# Najbliższe zagrożenie: gracz (gdy zauważony) albo drapieżnik / niedźwiedź (zapach i wzrok).
	var threat: Node3D = null
	var threat_d := INF
	if p_aware:
		threat = p
		threat_d = p_dist
	if state == State.ATTACK:
		return  # osaczony broni się — po ataku ucieknie sam
	var predator_r := maxf(flee_radius * 1.25, 12.0)
	for other in nearby_actors:
		if other == self or not is_instance_valid(other) or other.is_dead or other.role == &"herbivore":
			continue
		var d := _flat_dist(global_position, other.global_position)
		var hunting_me := other.target_node == self or (other.state == State.CHASE and other.chase_kind == ChaseKind.PREY and d < predator_r * 1.5)
		if (d <= predator_r or hunting_me) and d < threat_d:
			threat = other
			threat_d = d
	if state == State.FLEE:
		if threat != null and threat_d < maxf(flee_radius * 1.8, 20.0):
			target_node = threat
			threat_pos = threat.global_position
			_state_timer = maxf(_state_timer, 2.5)
		return
	if threat != null:
		var is_predator := threat is WildlifeActor
		if threat_d <= flee_radius or is_predator or _provoked_timer > 0.0:
			start_flee(threat.global_position, threat, true)
			return
		if threat_d <= detect_radius:
			if state == State.ALERT:
				# Gracz się zbliża albo stoi długo blisko — ucieczka.
				threat_pos = threat.global_position
				target_node = threat
				if threat_d < _alert_start_dist - 2.0 or (_state_elapsed > 2.2 and threat_d < detect_radius * 0.75):
					start_flee(threat_pos, threat, false)
				else:
					_alert_lost = 0.0
				return
			_begin_alert(threat)
			return
	var noise := _heard_noise()
	if noise != Vector3.INF:
		var nd := _flat_dist(global_position, noise)
		if nd <= flee_radius * 1.6:
			start_flee(noise, null, true)
		elif state != State.ALERT:
			threat_pos = noise
			target_node = null
			_enter_state(State.ALERT)


func _sense_wolf(p: Node3D, p_alive: bool, p_dist: float, p_aware: bool) -> void:
	if state == State.ATTACK or state == State.FLEE:
		return
	if state == State.SEARCH:
		if p_alive and p_aware and target_node == p:
			_reacquire(p)
		return
	if _hp_ratio() <= flee_hp_ratio and p_alive and p_dist < detect_radius:
		start_flee(p.global_position, p, false)
		return
	# Gracz w zasięgu agresji albo sprowokowana wataha.
	if p_alive and ((p_aware and p_dist <= aggro_radius and _calm_timer <= 0.0) or (_provoked_timer > 0.0 and p_dist <= detect_radius * 1.6)):
		if target_node != p or (state != State.CHASE and state != State.CIRCLE):
			_begin_chase(p, ChaseKind.PLAYER)
			_alert_packmates(p)
			# Warczenie z odsłoniętymi kłami przed atakiem (gdy gracz nie jest tuż obok).
			if not is_in_action() and p_dist > attack_range * 2.5:
				play_action([&"Snarl", &"Growl"], 0.9)
		return
	if state == State.CHASE and chase_kind == ChaseKind.PREY and target_node != null and is_instance_valid(target_node) and not _is_node_dead(target_node):
		return
	if state == State.EAT:
		return
	# Gracz daleko i nie podchodzi: po chwili czujności wataha wraca do swoich spraw (_habit).
	if p_aware and p_dist <= detect_radius and is_calm() and (_habit <= 0.0 or p_dist <= aggro_radius * 1.15):
		_begin_alert(p)
		return
	if _hunger <= 0.0:
		var prey := _find_nearest_prey(detect_radius)
		if prey != null:
			_begin_chase(prey, ChaseKind.PREY)
			_alert_packmates(prey)
			return
	_investigate_noise()


func _sense_lynx(p: Node3D, p_alive: bool, p_dist: float, p_aware: bool) -> void:
	if state == State.ATTACK:
		return
	if state == State.FLEE:
		return
	if state == State.SEARCH:
		if p_alive and p_aware and target_node == p:
			_reacquire(p)
		return
	var watched := p_alive and _player_looks_at_me(p, 0.82)
	if p_alive and _hp_ratio() <= flee_hp_ratio and p_dist < detect_radius:
		start_flee(p.global_position, p, false)
		return
	# Sprowokowany albo gracz tuż obok — atak.
	if p_alive and ((_provoked_timer > 0.0 and p_dist <= detect_radius * 1.4) or (p_dist <= aggro_radius and _calm_timer <= 0.0)):
		if target_node != p or (state != State.CHASE and state != State.CIRCLE):
			_begin_chase(p, ChaseKind.PLAYER)
		return
	if p_alive and p_aware and p_dist <= detect_radius:
		# Szarża z zasadzki już ruszyła — bez odwrotu.
		if state == State.CHASE and target_node == p and p_dist <= ambush_radius:
			return
		if watched:
			if p_dist <= flee_radius:
				start_flee(p.global_position, p, true)  # zauważony z bliska — ucieka
			elif state != State.ALERT:
				_begin_alert(p)  # zauważony z daleka — zamiera i obserwuje
			return
		if _calm_timer > 0.0:
			return
		# Zasadzka: skrada się do gracza, który na niego nie patrzy (szarża z ambush_radius).
		if target_node != p or (state != State.CHASE and state != State.CIRCLE):
			_begin_chase(p, ChaseKind.PLAYER)
		return
	if state == State.CHASE and target_node == p and p_alive and p_dist > detect_radius * 1.2 and _provoked_timer <= 0.0:
		target_node = null
		_enter_state(State.IDLE)
		return
	if state == State.EAT or (state == State.CHASE and chase_kind == ChaseKind.PREY):
		return
	if _hunger <= 0.0:
		var prey := _find_nearest_prey(detect_radius)
		if prey != null:
			_begin_chase(prey, ChaseKind.PREY)
			return
	_investigate_noise()


func _sense_bear(p: Node3D, p_alive: bool, p_dist: float, p_aware: bool) -> void:
	if state == State.ATTACK:
		return
	if state == State.FLEE:
		return
	if state == State.SEARCH:
		if p_alive and p_aware and target_node == p:
			_reacquire(p)
		return
	if p_alive and _hp_ratio() <= flee_hp_ratio and p_dist < detect_radius:
		start_flee(p.global_position, p, false)
		return
	if p_alive and _provoked_timer > 0.0 and p_dist <= detect_radius * 1.6:
		if target_node != p or (state != State.CHASE and state != State.CIRCLE):
			_begin_chase(p, ChaseKind.PLAYER)
		return
	if p_alive and p_aware and p_dist <= aggro_radius and _calm_timer <= 0.0:
		if state == State.CHASE and target_node == p:
			return
		if state == State.ALERT and target_node == p:
			# Ostrzeżenie trwa ok. 1,2 s; kto nie odszedł, dostaje szarżę — najpierw pozorowaną (blef:
			# hamowanie przed celem), po blefie i dalszym naruszaniu terytorium już prawdziwą.
			if _bluff_wait > 0.0:
				return
			if _state_elapsed >= 1.2:
				var bluffs := int(species_config(species_id).get("bluff_charges", 0))
				var bluff := _bluffs_done < bluffs and has_clip(&"Bluff_Stop") and p_dist > float(species_config(species_id).get("bluff_stop_dist", 4.0)) + 1.0
				_begin_chase(p, ChaseKind.PLAYER)
				_bluff = bluff
			return
		_begin_alert(p)
		return
	if state == State.ALERT and target_node == p and p_dist > aggro_radius * 1.4:
		target_node = null
		_enter_state(State.IDLE)
		return
	# Terytorium: przeganianie innych zwierząt.
	if state != State.CHASE and state != State.EAT:
		var intruder: WildlifeActor = null
		var best_d := intruder_radius
		for other in nearby_actors:
			if other == self or not is_instance_valid(other) or other.is_dead or other.species_id == &"bear":
				continue
			var d := _flat_dist(global_position, other.global_position)
			if d < best_d:
				best_d = d
				intruder = other
		if intruder != null:
			_begin_chase(intruder, ChaseKind.INTRUDER)
			intruder.on_charged_by(self)
			return
	_investigate_noise()


## Drapieżnik / niedźwiedź słyszy hałas bez widocznego źródła — idzie sprawdzić (INVESTIGATE).
func _investigate_noise() -> void:
	if not is_calm() or state == State.INVESTIGATE:
		return
	var noise := _heard_noise()
	if noise != Vector3.INF and _flat_dist(global_position, noise) > 3.0:
		_begin_investigate(noise)


func _player_looks_at_me(p: Node3D, min_dot: float) -> bool:
	var fwd := -p.global_transform.basis.z
	if p is PlayerController and (p as PlayerController).fpp_camera != null and (p as PlayerController).fpp_camera.camera != null:
		fwd = -(p as PlayerController).fpp_camera.camera.global_basis.z
	fwd.y = 0.0
	var to := global_position - p.global_position
	to.y = 0.0
	if to.length_squared() < 0.01 or fwd.length_squared() < 0.0001:
		return true
	return fwd.normalized().dot(to.normalized()) >= min_dot


func _find_nearest_prey(radius: float) -> WildlifeActor:
	var best: WildlifeActor = null
	var best_d := radius
	for other in nearby_actors:
		if other == self or not is_instance_valid(other) or other.is_dead or other.role != &"herbivore":
			continue
		var d := _flat_dist(global_position, other.global_position)
		if d < best_d:
			best_d = d
			best = other
	return best


func _begin_alert(threat: Node3D) -> void:
	target_node = threat
	threat_pos = threat.global_position
	if state != State.ALERT:
		var lying := state == State.REST and rest_phase == RestPhase.LYING
		_enter_state(State.ALERT)
		if lying:
			_wake_up()


func _begin_chase(target: Node3D, kind: ChaseKind) -> void:
	target_node = target
	threat_pos = target.global_position
	chase_kind = kind
	var lying := state == State.REST and rest_phase == RestPhase.LYING
	_enter_state(State.CHASE)
	if lying:
		_wake_up()
	chase_kind = kind
	_chase_elapsed = 0.0
	_bluff = false
	if not (target is WildlifeActor):
		_last_seen_t = _clock
		_last_seen_pos = target.global_position


## Ucieczka od punktu zagrożenia; alert_first = krótki klip Alert przed biegiem; stado ucieka razem.
func start_flee(from_pos: Vector3, threat: Node3D, alert_first: bool, raise_herd: bool = true) -> void:
	if is_dead:
		return
	threat_pos = from_pos
	target_node = threat
	if state == State.FLEE:
		_state_timer = maxf(_state_timer, 3.0)
		return
	var was_resting := state == State.REST and rest_phase == RestPhase.LYING
	_enter_state(State.FLEE)
	_flee_delay = _exit_len
	_frighten_left = 0.0
	_flee_backoff = 0.0
	if _exit_len > 0.0:
		pass
	elif was_resting:
		var up: StringName = &"Sit_Up" if _rest_sit else &"Stand_Up"
		_rest_sit = false
		_rest_doze = false
		_flee_delay = clip_length(up) / 2.2
		play_oneshot(up, -1.0, 2.2, category_priority(&"flee"))
	elif alert_first:
		# Spłoszenie: wzdrygnięcie (ryś syczy) i dopiero wtedy bieg.
		var sc: StringName = &"Hiss" if species_id == &"lynx" and has_clip(&"Hiss") else &"Startle"
		var spd := clampf(clip_length(sc) / 0.45, 1.0, 2.2)
		if play_oneshot(sc, -1.0, spd, category_priority(&"flee")):
			_flee_delay = clip_length(sc) / spd
		else:
			_flee_delay = 0.3
			play_oneshot(&"Alert", -1.0, 1.6, category_priority(&"flee"))
	elif role != &"herbivore" and _flat_dist(global_position, from_pos) < 6.0 and has_clip(&"Back_Off"):
		_flee_backoff = 0.6  # wycofanie przodem do zagrożenia, potem zwrot i bieg
	if raise_herd and role == &"herbivore":
		for other in nearby_actors:
			if other == self or not is_instance_valid(other) or other.is_dead or other.species_id != species_id:
				continue
			if _flat_dist(global_position, other.global_position) <= herd_alert_radius:
				other.herd_alarm(from_pos, threat)


## Przerwany odpoczynek: przebudzenie (z drzemki) i wstanie / podniesienie się z siadu, zanim ruszy.
func _wake_up() -> void:
	rest_phase = RestPhase.UP
	var ch: Array = []
	if _rest_doze and has_clip(&"Wake"):
		ch.append(&"Wake")
	ch.append([&"Sit_Up" if _rest_sit else &"Stand_Up", -1.0, 1.5])
	_rest_doze = false
	_doze_pending = false
	_rest_sit = false
	play_chain(ch, category_priority(&"flee"))


func _get_player() -> Node3D:
	if player_ref != null and is_instance_valid(player_ref):
		return player_ref
	if not is_inside_tree():
		return null
	for n in get_tree().get_nodes_in_group(&"player"):
		if n is Node3D:
			player_ref = n as Node3D
			return player_ref
	return null


static func _is_node_dead(n: Node) -> bool:
	if n == null or not is_instance_valid(n):
		return true
	if "is_dead" in n:
		return bool(n.get("is_dead"))
	return false


static func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


# --- wykonanie stanów -------------------------------------------------------------------------------

func _tick_still(delta: float, can_switch: bool) -> void:
	_locomote(Vector3.ZERO, 0.0, delta, &"walk")
	if can_switch and _state_timer <= 0.0 and not _shot_hold:
		_pick_peaceful_state()


## Odpoczynek: Lie_Down → Rest (czasem drzemka Doze i przebudzenie Wake) → Stand_Up; wilk i ryś czasem
## siadają (Sit_Down → Sit → Sit_Up).
func _tick_rest(delta: float) -> void:
	_locomote(Vector3.ZERO, 0.0, delta, &"walk")
	var wake_len := clip_length(&"Wake") if has_clip(&"Wake") else 0.0
	match rest_phase:
		RestPhase.DOWN:
			if _state_timer <= 0.0:
				rest_phase = RestPhase.LYING
				_state_timer = _rng.randf_range(5.0, 10.0) if _rest_sit else _rng.randf_range(8.0, 18.0)
				_lying_total = _state_timer
				_doze_pending = not _rest_sit and has_clip(&"Doze") and _rng.randf() < 0.55
				_play_anim(&"Sit" if _rest_sit else &"Rest")
		RestPhase.LYING:
			if _doze_pending and _state_timer < _lying_total - 3.0 and _state_timer > wake_len + 2.5:
				_doze_pending = false
				_rest_doze = true
				_play_anim(&"Doze")
			elif _rest_doze and _state_timer <= wake_len + 0.1:
				# Przebudzenie przed wstaniem (Wake kończy się pozą leżenia Rest).
				_rest_doze = false
				_play_anim(&"Rest")
				play_oneshot(&"Wake")
			if _state_timer <= 0.0 and not is_oneshot_active():
				rest_phase = RestPhase.UP
				var up: StringName = &"Sit_Up" if _rest_sit else &"Stand_Up"
				_state_timer = clip_length(up)
				_play_anim(up, true)
		RestPhase.UP:
			var up2: StringName = &"Sit_Up" if _rest_sit else &"Stand_Up"
			if current_anim_logical != up2 and not is_oneshot_active() and _base_clip != up2:
				_state_timer = clip_length(up2)
				_play_anim(up2, true)
			if _state_timer <= 0.0:
				_rest_sit = false
				_pick_peaceful_state()


func _tick_alert(delta: float) -> void:
	if target_node != null and is_instance_valid(target_node) and not _is_node_dead(target_node):
		threat_pos = target_node.global_position
	var to := threat_pos - global_position
	to.y = 0.0
	_turn_toward(to, delta)
	_locomote(Vector3.ZERO, 0.0, delta, &"walk")
	if _bluff_wait > 0.0:
		_bluff_wait = maxf(0.0, _bluff_wait - delta)
	# Roślinożerca ostrzega: tupnięcie, parsknięcie (jeleń), groźba rogami (koza) — zanim ucieknie.
	if role == &"herbivore" and target_node != null and not _alert_warned and _state_elapsed > 1.0 and not is_oneshot_active():
		_alert_warned = true
		if _rng.randf() < 0.6:
			var opts: Array[StringName] = []
			for c: StringName in [&"Stomp", &"Snort", &"Horn_Threat"]:
				if has_clip(c) and (c != &"Horn_Threat" or _flat_dist(global_position, threat_pos) < flee_radius * 1.3):
					opts.append(c)
			if not opts.is_empty() and play_oneshot(opts[_rng.randi() % opts.size()]):
				_state_timer = maxf(_state_timer, _shot_left + 0.6)
	if _state_timer <= 0.0 and not _shot_hold:
		if role != &"herbivore" and target_node != null:
			_habit = num_natural("habituation_sec", 20.0)
		target_node = null
		_pick_peaceful_state()


func _tick_wander(delta: float) -> void:
	var to_goal := _wander_goal - global_position
	to_goal.y = 0.0
	if to_goal.length() < 1.2 or _state_timer <= 0.0:
		_pick_peaceful_state()
		return
	var speed := walk_speed * (0.8 if species_id == &"lynx" else 1.0) * _walk_mult()
	# Patrol: przystanek z nasłuchiwaniem, rozglądaniem albo węszeniem (bez stałego rytmu).
	if not is_oneshot_active() and _state_elapsed > 1.5 and _rng.randf() < delta * 0.09:
		var opts: Array[StringName] = [&"Listen", &"Look_Around", &"Sniff_Air"]
		if role != &"herbivore":
			opts.append(&"Sniff_Ground")
		var pick := _pick_weighted({opts[0]: 1.0, opts[1]: 1.0, opts[2]: 1.0, opts[-1]: 1.0}, fidget_history)
		if pick != &"" and play_oneshot(pick, minf(clip_length(pick), 2.2)):
			_remember_fidget(pick)
	_locomote(to_goal.normalized(), speed, delta, &"crouch" if species_id == &"lynx" else &"walk")
	var clip := walk_clip_for(speed, false)
	if _base_clip != clip and MOVING_CLIPS.has(_base_clip):
		_play_anim(clip)
	_sync_gait_speed(clip, _real_speed())


func _tick_flee(delta: float) -> void:
	if target_node != null and is_instance_valid(target_node) and not _is_node_dead(target_node):
		threat_pos = target_node.global_position
	var away := global_position - threat_pos
	away.y = 0.0
	var dist := away.length()
	var safe_dist := maxf(flee_radius * 2.0, 26.0)
	if _flee_delay > 0.0:
		_flee_delay -= delta
		_turn_toward(away, delta * 0.6)
		_locomote(Vector3.ZERO, 0.0, delta, &"run")
		if _flee_delay <= 0.0:
			_play_anim(&"Run")
		return
	# Zastraszenie (perk Postrach): ucieczka na określony czas, potem powrót do czujności.
	if _frighten_left > 0.0:
		_frighten_left -= delta
		if _frighten_left <= 0.0:
			_calm_timer = maxf(_calm_timer, 3.0)
			var tp := threat_pos
			_enter_state(State.ALERT if role == &"herbivore" else State.IDLE)
			threat_pos = tp
			return
	# Drapieżnik w odwrocie: najpierw kilka kroków tyłem, przodem do zagrożenia (Back_Off), potem bieg.
	if _flee_backoff > 0.0:
		_flee_backoff -= delta
		_strafe(away.normalized() if dist > 0.05 else global_transform.basis.z, walk_speed * 0.8, -away, delta)
		if _flee_backoff <= 0.0:
			_play_anim(&"Run")
		return
	if dist >= safe_dist and _state_timer <= 0.0 and _frighten_left <= 0.0:
		target_node = null
		home_pos = global_position  # stado osiada w nowym miejscu, z dala od zagrożenia
		_enter_state(State.ALERT if role == &"herbivore" else State.IDLE)
		threat_pos = global_position - away
		return
	var dir := away.normalized() if dist > 0.05 else -global_transform.basis.z
	var goal := global_position + dir * 18.0
	dir = _steer_toward(goal, 18.0, false)
	# Roślinożerca męczy się w długiej ucieczce (drapieżnik w końcu dogania ofiarę).
	var tired := 1.0
	if role == &"herbivore":
		tired = lerpf(1.0, 0.74, clampf((_state_elapsed - 4.0) / 6.0, 0.0, 1.0))
	if _base_clip != &"Run" and not is_oneshot_active():
		_play_anim(&"Run")
	_locomote(dir, run_speed * tired, delta, &"run")
	_sync_gait_speed(&"Run", _real_speed())
	_check_cornered(dist, delta)


## Osaczony roślinożerca (brak drogi ucieczki, zagrożenie tuż obok): ostrzeżenie i atak, potem dalsza ucieczka.
func _check_cornered(dist: float, delta: float) -> void:
	if role != &"herbivore" or _defend_cd > 0.0 or target_node == null or not is_instance_valid(target_node) or _is_node_dead(target_node):
		_cornered_t = 0.0
		return
	var sp := species_config(species_id)
	var dmg := float(sp.get("cornered_damage", 0.0))
	if dmg <= 0.0 or dist > float(sp.get("cornered_dist", 4.0)):
		_cornered_t = maxf(0.0, _cornered_t - delta)
		return
	var blocked := _avoid_blocked or _unstick_time > 0.0 or (_state_elapsed > 1.2 and _real_speed() < run_speed * 0.3)
	_cornered_t = _cornered_t + delta if blocked else maxf(0.0, _cornered_t - delta * 0.5)
	if _cornered_t > 0.35:
		_cornered_t = 0.0
		defend_against(target_node)


## Obrona: roślinożerca odwraca się do zagrożenia, ostrzega (Stomp / Horn_Threat / Snort) i atakuje
## (kopnięcie, uderzenie poroża lub rogów); przestraszony i ranny tylko kuli się (Cower) i ucieka dalej.
func defend_against(threat: Node3D) -> bool:
	if is_dead or threat == null or not is_instance_valid(threat):
		return false
	_defend_cd = 5.0
	target_node = threat
	threat_pos = threat.global_position
	if _hp_ratio() < 0.35 and has_clip(&"Cower"):
		play_oneshot(&"Cower", 1.2)
		_flee_delay = 1.2
		return false
	defend_count += 1
	chase_kind = ChaseKind.DEFEND
	_enter_state(State.ATTACK)
	chase_kind = ChaseKind.DEFEND
	return true


func _tick_chase(delta: float) -> void:
	if target_node == null or not is_instance_valid(target_node) or _is_node_dead(target_node):
		var prey := target_node as WildlifeActor if target_node is WildlifeActor and is_instance_valid(target_node) else null
		target_node = null
		if prey != null and prey.is_dead and role != &"herbivore" and chase_kind == ChaseKind.PREY:
			_begin_feast(prey)
		else:
			_enter_state(State.IDLE)
		return
	_chase_elapsed += delta
	var tpos := target_node.global_position
	var dist := _flat_dist(global_position, tpos)
	# Smycz: wilk i ryś odpuszczają daleki cel bez prowokacji; niedźwiedź pilnuje terytorium.
	var leash := maxf(detect_radius * 1.75, 34.0) if chase_kind != ChaseKind.PREY else detect_radius * 1.9
	if (dist > leash and _provoked_timer <= 0.0) or (chase_kind != ChaseKind.PREY and _flat_dist(global_position, home_pos) > maxf(chase_leash, 20.0) * (2.0 if _provoked_timer > 0.0 else 1.0)):
		_give_up_chase()
		return
	if chase_kind == ChaseKind.INTRUDER and (dist > intruder_radius * 2.0 or _chase_elapsed > 7.0):
		_give_up_chase()
		return
	if chase_kind == ChaseKind.PREY and (_chase_elapsed > 25.0 or fatigue >= 1.0):
		_hunger = _rng.randf_range(10.0, 20.0)  # nieudane polowanie — odpoczynek
		_give_up_chase()
		return
	if _lost_target(dist):
		_begin_search()
		return
	var reach := attack_range + _target_radius(target_node)
	var can_hit := _attack_cd_timer <= 0.0 and attack_damage > 0.0
	# Niedźwiedź: pozorowana szarża — hamuje przed celem, uderza łapą o ziemię i prycha.
	if _bluff and dist <= float(species_config(species_id).get("bluff_stop_dist", 4.0)):
		_do_bluff_stop()
		return
	# Ryś: przyczajenie i skok z kilku metrów.
	if species_id == &"lynx" and can_hit and has_clip(&"Pounce") and dist >= 2.6 and dist <= float(species_config(species_id).get("pounce_range", 6.0)):
		_forced_attack = &"Pounce"
		_enter_state(State.ATTACK)
		return
	# Wilk: wypad z dystansu (Bite_Lunge), gdy nikt z watahy właśnie nie atakuje.
	if species_id == &"black_wolf" and can_hit and not _lunge_rolled and dist <= 4.2 and dist >= 2.2 and has_clip(&"Bite_Lunge") and _token_free(target_node):
		_lunge_rolled = true
		if _rng.randf() < 0.4:
			_forced_attack = &"Bite_Lunge"
			_take_token()
			_enter_state(State.ATTACK)
			return
	if dist <= reach and can_hit:
		if _uses_tokens() and not _token_free(target_node):
			_enter_state(State.CIRCLE)  # inny wilk atakuje — krążenie i czekanie na lukę
			return
		_turn_toward(tpos - global_position, delta * 2.0)
		_take_token()
		_enter_state(State.ATTACK)
		return
	if _uses_tokens() and dist <= float(species_config(species_id).get("circle_radius", 5.0)) + 1.0 and (_attack_cd_timer > 0.0 or not _token_free(target_node)):
		_enter_state(State.CIRCLE)
		return
	var speed := run_speed * (1.0 - 0.15 * fatigue) * (1.05 if rage_timer > 0.0 else 1.0)
	var gait := &"run"
	var clip := &"Run"
	# Ryś: skradanie (wolny, cichy chód), dopóki gracz go nie zauważy albo nie wejdzie w zasięg szarży.
	if species_id == &"lynx" and chase_kind == ChaseKind.PLAYER and _provoked_timer <= 0.0 and dist > ambush_radius and not _player_looks_at_me(target_node, 0.82):
		speed = walk_speed * 0.75
		gait = &"crouch"
		clip = walk_clip_for(speed, true)
	# Niedźwiedź po szarży na intruza i wilki z dala od ofiary zwalniają przy celu.
	if dist < reach * 1.2 and chase_kind != ChaseKind.PREY:
		speed = walk_speed
		clip = walk_clip_for(speed, false)
	if _base_clip != clip:
		_play_anim(clip)
	var dir := _steer_toward(tpos, dist, true)
	_locomote(dir, speed, delta, gait)
	_sync_gait_speed(clip, _real_speed())


## Cel zgubiony z oczu i uszu dłużej niż lost_sight_sec (tylko pościg za graczem drapieżnika).
func _lost_target(dist: float) -> bool:
	if chase_kind != ChaseKind.PLAYER or role == &"herbivore" or dist <= 6.0:
		return false
	var sp := species_config(species_id)
	if not sp.has("lost_sight_sec"):
		return false
	return _clock - _last_seen_t > float(sp["lost_sight_sec"])


func _give_up_chase() -> void:
	_release_token()
	target_node = null
	chase_kind = ChaseKind.NONE
	_provoked_timer = 0.0
	_calm_timer = 6.0
	_howled = false
	_bluff = false
	_bluffs_done = 0
	_enter_state(State.WANDER)
	_wander_goal = home_pos  # powrót na swoje terytorium


func _target_radius(n: Node3D) -> float:
	if n is WildlifeActor:
		var w := n as WildlifeActor
		return w.body_length * 0.45 + w.body_radius
	return 0.4


# --- żeton ataku watahy --------------------------------------------------------------------------------

func _uses_tokens() -> bool:
	return species_id == &"black_wolf" and chase_kind == ChaseKind.PLAYER


func _token_free(t: Node3D) -> bool:
	if t == null or not is_instance_valid(t):
		return true
	var key := t.get_instance_id()
	if not _attack_tokens.has(key):
		return true
	var h: Variant = _attack_tokens[key]
	if not is_instance_valid(h):
		_attack_tokens.erase(key)
		return true
	var w := h as WildlifeActor
	if w == self:
		return true
	return w.is_dead or w.state != State.ATTACK or w.target_node != t


func _take_token() -> void:
	if target_node != null and is_instance_valid(target_node) and _uses_tokens():
		_attack_tokens[target_node.get_instance_id()] = self


func _release_token() -> void:
	if target_node == null or not is_instance_valid(target_node):
		return
	var key := target_node.get_instance_id()
	if _attack_tokens.has(key) and is_instance_valid(_attack_tokens[key]) and _attack_tokens[key] == self:
		_attack_tokens.erase(key)


# --- atak: warianty, przyczajenie, skok, chybienie --------------------------------------------------------

## Wariant ataku z data/wildlife.json → attacks (waga, zasięg min–max, mnożnik obrażeń na trafienie,
## waga przy wściekłości); ostatni wariant ma mniejszą szansę (bez powtarzania tego samego ciosu).
func _choose_attack(dist: float) -> Dictionary:
	var list: Array = species_config(species_id).get("attacks", []) as Array
	if _forced_attack != &"":
		for e: Variant in list:
			if e is Dictionary and StringName(String((e as Dictionary).get("clip", ""))) == _forced_attack and has_clip(_forced_attack):
				return e as Dictionary
	var cands: Array[Dictionary] = []
	var weights: Array[float] = []
	var total := 0.0
	for e: Variant in list:
		if not (e is Dictionary):
			continue
		var d := e as Dictionary
		var c := StringName(String(d.get("clip", "Attack")))
		if not has_clip(c) or d.has("special"):
			continue
		if dist < float(d.get("min", 0.0)) - 0.2 or dist > float(d.get("max", 99.0)) + 0.3:
			continue
		var w := float(d.get("rage_weight", d.get("weight", 1.0))) if rage_timer > 0.0 else float(d.get("weight", 1.0))
		if c == last_attack_clip:
			w *= 0.45
		if w <= 0.0:
			continue
		cands.append(d)
		weights.append(w)
		total += w
	if cands.is_empty():
		return {"clip": "Attack", "damage": 1.0}
	var r := _rng.randf() * total
	for i in cands.size():
		r -= weights[i]
		if r <= 0.0:
			return cands[i]
	return cands[-1]


func _begin_attack() -> void:
	_attack_elapsed = 0.0
	_attack_hit_applied = false
	_attack_hit_idx = 0
	_pounce_vel = Vector3.ZERO
	_pounce_window = Vector2(-1.0, -1.0)
	var dist := attack_range
	if target_node != null and is_instance_valid(target_node):
		dist = _flat_dist(global_position, target_node.global_position)
	var v := _choose_attack(dist)
	_forced_attack = &""
	_attack_clip = StringName(String(v.get("clip", "Attack")))
	if not has_clip(_attack_clip) and _anim_player != null:
		_attack_clip = &"Attack"
	_attack_mult = float(v.get("damage", 1.0))
	_attack_special = StringName(String(v.get("special", "")))
	_attack_is_heavy = attack_heavy or bool(v.get("heavy", false))
	_attack_base_dmg = attack_damage if attack_damage > 0.0 else float(species_config(species_id).get("cornered_damage", 0.0))
	_attack_duration = maxf(clip_length(_attack_clip), 0.35)
	var meta := anim_meta(species_id, _attack_clip)
	_attack_hits.clear()
	for t: Variant in meta.get("hit_times", []):
		_attack_hits.append(clampf(float(t), 0.05, _attack_duration - 0.02))
	if _attack_hits.is_empty():
		_attack_hits.append(clampf(float(meta.get("hit_time", _attack_duration * 0.45)), 0.05, _attack_duration - 0.02))
	_attack_hit_time = _attack_hits[0]
	var ev: Dictionary = meta.get("events", {}) as Dictionary
	if (_attack_special == &"pounce" or _attack_clip == &"Bite_Lunge") and ev.has("takeoff") and ev.has("land"):
		_pounce_window = Vector2(float(ev["takeoff"]), float(ev["land"]))
	# Faza przygotowania: przyczajenie rysia, ostrzeżenie osaczonego roślinożercy.
	_attack_pre = 0.0
	_attack_pre_clip = &""
	if _attack_special == &"pounce" and has_clip(&"Crouch"):
		var cr: Array = species_config(species_id).get("crouch_sec", [0.6, 1.0])
		_attack_pre = _rng.randf_range(float(cr[0]), float(cr[1]))
		_attack_pre_clip = &"Crouch"
	elif chase_kind == ChaseKind.DEFEND:
		for c: StringName in ([&"Horn_Threat", &"Stomp"] if species_id == &"goat" else [&"Stomp", &"Snort"]):
			if has_clip(c):
				_attack_pre_clip = c
				_attack_pre = minf(clip_length(c), 1.1)
				break
	attacks_started += 1
	last_attack_clip = _attack_clip
	attack_clip_log.append(_attack_clip)
	if attack_clip_log.size() > 24:
		attack_clip_log.remove_at(0)
	var prio := category_priority(&"attack")
	if _attack_pre > 0.0:
		play_oneshot(_attack_pre_clip, _attack_pre, 1.0, prio)
	else:
		play_oneshot(_attack_clip, -1.0, 1.0, prio)


func _tick_attack(delta: float) -> void:
	var tgt_ok := target_node != null and is_instance_valid(target_node) and not _is_node_dead(target_node)
	var to_target := Vector3.ZERO
	if tgt_ok:
		to_target = target_node.global_position - global_position
		to_target.y = 0.0
	if _attack_pre > 0.0:
		_attack_pre -= delta
		if tgt_ok:
			_turn_toward(to_target, delta * 1.5)
		_locomote(Vector3.ZERO, 0.0, delta, &"walk")
		if _attack_pre <= 0.0:
			_attack_elapsed = 0.0
			play_oneshot(_attack_clip, -1.0, 1.0, category_priority(&"attack"))
		return
	_attack_elapsed += delta
	var in_flight := _pounce_window.x >= 0.0 and _attack_elapsed >= _pounce_window.x and _attack_elapsed <= _pounce_window.y
	if tgt_ok and not in_flight:
		_turn_toward(to_target, delta * 1.5)
	while _attack_hit_idx < _attack_hits.size() and _attack_elapsed >= _attack_hits[_attack_hit_idx]:
		_attack_hit_idx += 1
		var landed := false
		if tgt_ok:
			var reach := attack_range + _target_radius(target_node) + (0.9 if _attack_special == &"pounce" else 0.5)
			if to_target.length() <= reach and _attack_base_dmg > 0.0:
				_deliver_attack(target_node, to_target, _attack_base_dmg * _attack_mult)
				landed = true
		if not landed and _attack_hit_idx == 1:
			_attack_miss()
			break
	_attack_hit_applied = _attack_hit_idx >= _attack_hits.size()
	if in_flight:
		# Skok: kierunek i prędkość ustalone przy odbiciu (unik gracza działa — cel może zejść z linii).
		if _pounce_vel == Vector3.ZERO:
			var d := to_target.length() if tgt_ok else 2.0
			var dirv := to_target.normalized() if tgt_ok and d > 0.05 else -global_transform.basis.z
			var span := maxf(_pounce_window.y - _pounce_window.x, 0.1)
			_pounce_vel = dirv * clampf((d - attack_range * 0.5) / span, 2.0, 11.0) * status_speed_scale
		_move_speed = _pounce_vel.length()
		_move_body(_pounce_vel + separation, delta)
	elif tgt_ok and not _attack_hit_applied and species_id != &"bear" and _pounce_window.x < 0.0:
		# Wypad: drapieżnik doskakuje do celu do chwili ugryzienia (cel w ruchu nie ucieka spod zębów).
		if to_target.length() > attack_range * 0.6:
			_locomote(to_target.normalized(), run_speed * 0.75, delta, &"run")
		else:
			_locomote(Vector3.ZERO, 0.0, delta, &"walk")
	else:
		if _pounce_vel != Vector3.ZERO:
			_pounce_vel = _pounce_vel.move_toward(Vector3.ZERO, 14.0 * delta)
			_move_body(_pounce_vel, delta)
		else:
			_locomote(Vector3.ZERO, 0.0, delta, &"walk")
	if _attack_elapsed >= _attack_duration:
		_finish_attack()


## Chybienie: cel poza zasięgiem w chwili ciosu — klip Attack_Miss (wytracenie rozpędu, powrót do postawy).
func _attack_miss() -> void:
	attack_misses += 1
	_attack_hit_idx = _attack_hits.size()
	_attack_hit_applied = true
	if has_clip(&"Attack_Miss") and play_oneshot(&"Attack_Miss", -1.0, 1.0, category_priority(&"attack")):
		_attack_duration = _attack_elapsed + clip_length(&"Attack_Miss") * 0.85


func _finish_attack() -> void:
	_attack_cd_timer = attack_cooldown * _rng.randf_range(0.85, 1.2) * (0.75 if rage_timer > 0.0 else 1.0)
	_release_token()
	var alive := target_node != null and is_instance_valid(target_node) and not _is_node_dead(target_node)
	if chase_kind == ChaseKind.DEFEND or role == &"herbivore":
		_defend_cd = 5.0
		chase_kind = ChaseKind.NONE
		if alive:
			var t := target_node
			start_flee(t.global_position, t, false)
		else:
			target_node = null
			_enter_state(State.ALERT)
		return
	if alive:
		_enter_state(State.CIRCLE if _uses_tokens() else State.CHASE)
	elif target_node is WildlifeActor and is_instance_valid(target_node) and role != &"herbivore":
		var prey := target_node as WildlifeActor
		target_node = null
		_begin_feast(prey)
	else:
		target_node = null
		_enter_state(State.IDLE)


## Cios zwierzęcia: gracz przez PlayerController.take_hit (blok i nietykalność uniku działają jak
## przy ciosie przeciwnika AI); zwierzęta przez ten sam take_hit z odwołaniem do napastnika.
## Obrażenia wariantów = attack_damage × mnożnik wariantu (TODO(blocker: B34)).
func _deliver_attack(tgt: Node3D, to_target: Vector3, dmg: float = -1.0) -> void:
	if dmg < 0.0:
		dmg = attack_damage
	var hit_dir := to_target.normalized() if to_target.length() > 0.01 else -global_transform.basis.z
	var dealt := 0.0
	last_attack_damage = dmg
	if tgt is PlayerController:
		var res := (tgt as PlayerController).take_hit(dmg, attacker_id, _attack_is_heavy, hit_dir, self, true)
		dealt = float(res.get("dealt", 0.0))
		if dealt > 0.0:
			HitStop.on_hit(self, tgt, _attack_is_heavy, false)
	elif tgt is WildlifeActor:
		var prey := tgt as WildlifeActor
		var res := prey.take_hit(dmg, attacker_id, _attack_is_heavy, hit_dir, self)
		dealt = float(res.get("damage", 0.0))
		if prey.is_dead:
			kills += 1
	elif tgt.has_method("take_hit"):
		tgt.call("take_hit", dmg, attacker_id, _attack_is_heavy, hit_dir)
		dealt = dmg
	if dealt > 0.0:
		attacks_landed += 1
		attack_landed.emit(tgt, dealt)


# --- blef niedźwiedzia ------------------------------------------------------------------------------------

func _do_bluff_stop() -> void:
	_bluff = false
	_bluffs_done += 1
	bluff_count += 1
	var ch: Array = [&"Bluff_Stop"]
	ch.append(&"Paw_Slam" if _rng.randf() < 0.5 and has_clip(&"Paw_Slam") else &"Roar")
	_bluff_wait = chain_length(ch) + 1.2
	var t := target_node
	_enter_state(State.ALERT)
	target_node = t
	play_chain(ch)
	_state_timer = _bluff_wait + 2.5


# --- badanie hałasu -----------------------------------------------------------------------------------------

func _begin_investigate(pos: Vector3) -> void:
	if not is_calm() or state == State.INVESTIGATE:
		return
	_investigate_pos = pos
	threat_pos = pos
	target_node = null
	var lying := state == State.REST and rest_phase == RestPhase.LYING
	_enter_state(State.INVESTIGATE)
	if lying:
		_wake_up()


## Hałas bez widocznego źródła: nasłuch (Listen) → ostrożne podejście → węszenie i rozglądanie → powrót.
func _tick_investigate(delta: float) -> void:
	if _state_timer <= 0.0:
		_pick_peaceful_state()
		return
	var to := _investigate_pos - global_position
	to.y = 0.0
	match _inv_phase:
		0:
			_turn_toward(to, delta)
			_locomote(Vector3.ZERO, 0.0, delta, &"walk")
			if not is_oneshot_active():
				_inv_phase = 1
				_play_anim(walk_clip_for(walk_speed * 0.8, species_id == &"lynx"))
		1:
			if to.length() < 2.5 or _state_elapsed > 11.0:
				_inv_phase = 2
				_play_anim(&"Alert" if has_clip(&"Alert") else &"Idle")
				play_chain([&"Sniff_Ground" if role != &"herbivore" else &"Sniff_Air", &"Look_Around"])
				return
			var speed := walk_speed * 0.8 * _walk_mult()
			var clip := walk_clip_for(speed, species_id == &"lynx")
			if _base_clip != clip:
				_play_anim(clip)
			_locomote(_steer_toward(_investigate_pos, to.length(), false), speed, delta, &"crouch" if species_id == &"lynx" else &"walk")
			_sync_gait_speed(clip, _real_speed())
		_:
			_locomote(Vector3.ZERO, 0.0, delta, &"walk")
			if not is_oneshot_active():
				_pick_peaceful_state()


# --- tropienie zgubionego celu ---------------------------------------------------------------------------------

## Ślad zapachowy celu (pozycje co 0,4 s, póki ślad świeży — do lost_sight_sec + 8 s po utracie kontaktu).
func _record_trail(delta: float) -> void:
	if chase_kind != ChaseKind.PLAYER or target_node == null or not is_instance_valid(target_node):
		return
	if state != State.CHASE and state != State.SEARCH and state != State.CIRCLE and state != State.ATTACK:
		return
	_trail_rec -= delta
	if _trail_rec > 0.0:
		return
	_trail_rec = 0.4
	var fresh := float(species_config(species_id).get("lost_sight_sec", 2.5)) + 8.0
	if _clock - _last_seen_t > fresh:
		return
	var p := target_node.global_position
	if not _trail.is_empty() and _trail[_trail.size() - 1].distance_to(p) < 0.8:
		return
	_trail.append(p)
	_trail_t.append(_clock)
	if _trail.size() > 48:
		_trail.remove_at(0)
		_trail_t.remove_at(0)


func _begin_search() -> void:
	_release_token()
	_enter_state(State.SEARCH)


## Tropienie: bieg do miejsca, gdzie cel zniknął → węszenie przy ziemi → podjęcie śladu (Sniff_Air) → marsz
## po śladzie z nosem przy ziemi (Track) → koniec śladu: rozglądanie → powrót na teren (patrol).
func _tick_search(delta: float) -> void:
	if target_node == null or not is_instance_valid(target_node) or _is_node_dead(target_node) or _state_timer <= 0.0:
		_end_search()
		return
	if _shot_hold:
		_locomote(Vector3.ZERO, 0.0, delta, &"walk")
		return
	match _search_phase:
		0:
			var to := _last_seen_pos - global_position
			to.y = 0.0
			if to.length() < 1.6 or _state_elapsed > 8.0:
				_search_phase = 1
				_search_idx = 0
				while _search_idx < _trail_t.size() and _trail_t[_search_idx] < _last_seen_t - 0.5:
					_search_idx += 1
				play_chain([[&"Sniff_Ground", 1.6, 1.0]] if has_clip(&"Sniff_Ground") else anim_chain("lost"))
				_play_anim(&"Track" if has_clip(&"Track") else &"Walk")
				return
			var speed := walk_speed * 1.25
			var clip := walk_clip_for(speed, false)
			if _base_clip != clip:
				_play_anim(clip)
			_locomote(_steer_toward(_last_seen_pos, to.length(), false), speed, delta, &"walk")
			_sync_gait_speed(clip, _real_speed())
		1:
			if _search_idx >= _trail.size():
				_search_phase = 2
				_play_anim(&"Alert" if has_clip(&"Alert") else &"Idle")
				play_chain(anim_chain("trail_lost"))
				return
			var goal := _trail[_search_idx]
			var to2 := goal - global_position
			to2.y = 0.0
			if to2.length() < 1.4:
				_search_idx += 1
				if not _trail_found:
					_trail_found = true
					play_chain(anim_chain("trail_found"))  # trop podjęty: uniesiony nos, węszenie
				return
			var clip2: StringName = &"Track" if has_clip(&"Track") else walk_clip_for(walk_speed, false)
			if _base_clip != clip2:
				_play_anim(clip2)
			var spd := walk_speed * 1.1 * _walk_mult()
			var lead := _steer_toward(goal, to2.length(), false)
			if species_id == &"black_wolf" and to2.length() > 2.0:
				# Tropienie łukami: nos przy ziemi, co jakiś czas węszenie w powietrzu.
				lead = lead.rotated(Vector3.UP, sin(_clock * 1.7) * 0.6)
				if not is_oneshot_active() and _rng.randf() < delta * 0.12:
					play_oneshot(&"Sniff_Air", 1.6)
			_locomote(lead, spd, delta, &"walk")
			_sync_gait_speed(clip2, _real_speed())
		_:
			_locomote(Vector3.ZERO, 0.0, delta, &"walk")
			if not is_oneshot_active():
				_end_search()


func _end_search() -> void:
	var ch := anim_chain("search_end")
	_give_up_chase()
	play_chain(ch)


## Odnaleziony cel w trakcie tropienia: wznowienie pościgu z krótkim warknięciem / sykiem / rykiem.
func _reacquire(p: Node3D) -> void:
	reacquire_count += 1
	_begin_chase(p, ChaseKind.PLAYER)
	match species_id:
		&"black_wolf":
			play_action([&"Growl", &"Snarl"], 0.6)
			_alert_packmates(p)
		&"lynx":
			play_action([&"Hiss"], 0.5)
		&"bear":
			play_action([&"Roar"], 0.8)
		_:
			pass


# --- krążenie watahy ---------------------------------------------------------------------------------------------

## Wilk krąży wokół gracza w promieniu circle_radius (każdy w swoją stronę, przodem do celu), warczy,
## a do ataku rusza, gdy żeton watahy jest wolny i minął jego czas czekania — wypady po kolei, z różnych stron.
func _tick_circle(delta: float) -> void:
	if target_node == null or not is_instance_valid(target_node) or _is_node_dead(target_node):
		target_node = null
		_enter_state(State.IDLE)
		return
	var tpos := target_node.global_position
	var to := tpos - global_position
	to.y = 0.0
	var dist := to.length()
	var sp := species_config(species_id)
	var radius := float(sp.get("circle_radius", 5.0))
	if dist > radius + 7.0:
		_enter_state(State.CHASE)
		return
	if _lost_target(dist):
		_begin_search()
		return
	var n := to.normalized() if dist > 0.05 else -global_transform.basis.z
	if _circle_backoff > 0.0:
		_circle_backoff -= delta
		_strafe(-n, walk_speed * 0.7, n, delta)
		return
	_circle_t -= delta
	if _circle_t <= 0.0 and _attack_cd_timer <= 0.0 and _token_free(target_node):
		_circle_t = _rng.randf_range(1.2, 2.6)
		if dist >= 2.2 and dist <= 4.2 and has_clip(&"Bite_Lunge") and _rng.randf() < 0.5:
			_forced_attack = &"Bite_Lunge"
			_take_token()
			_enter_state(State.ATTACK)
		else:
			_enter_state(State.CHASE)
			_lunge_rolled = true
		return
	if not is_oneshot_active() and _rng.randf() < delta * 0.22:
		var c: StringName = &"Hackles" if circle_count % 3 == 1 and has_clip(&"Hackles") else &"Growl"
		play_oneshot(c, minf(clip_length(c), 1.3))
	if _unstick_time > 0.0 or _rng.randf() < delta * 0.08:
		_circle_dir = -_circle_dir
		_unstick_time = 0.0
	var tangent := n.cross(Vector3.UP) * -_circle_dir
	var move := (tangent + n * clampf((dist - radius) * 0.6, -0.8, 0.8)).normalized()
	var pace := deg_to_rad(float(anim_meta(species_id, &"Pace_L").get("pace_angle", 50.0)))
	_strafe(move, walk_speed * 0.9 * _walk_mult(), move.rotated(Vector3.UP, -_circle_dir * pace), delta)


## Ruch bokiem / tyłem z przodem zwróconym w face_dir (krążenie, wycofywanie): klip Pace_L / Pace_R / Back_Off
## wg lokalnego kierunku ruchu, tempo nóg wg ground_speed klipu.
func _strafe(move_dir: Vector3, speed: float, face_dir: Vector3, delta: float) -> void:
	var target := speed * status_speed_scale
	if _shot_hold:
		target = 0.0
	_turn_toward(face_dir, delta)
	var rate := _accel if target > _move_speed else _decel
	_move_speed = move_toward(_move_speed, target, rate * delta)
	_desired_speed = target
	var mv := Vector3(move_dir.x, 0.0, move_dir.z)
	mv = mv.normalized() if mv.length_squared() > 0.0001 else Vector3.ZERO
	var horiz := mv * _move_speed + separation * 1.5 + _knockback_vel
	_knockback_vel = _knockback_vel.move_toward(Vector3.ZERO, 12.0 * delta)
	_move_body(horiz, delta)
	_update_stuck(delta)
	_tick_footsteps(delta, &"walk")
	var local := global_transform.basis.inverse() * mv
	var c: StringName = &"Back_Off" if local.z > 0.55 else (&"Pace_L" if local.x < 0.0 else &"Pace_R")
	if not has_clip(c):
		c = &"Walk"
	if _base_clip != c:
		_play_anim(c)
	_sync_gait_speed(c, _real_speed())


# --- odruchy w bezczynności ---------------------------------------------------------------------------------------

## Co kilka sekund losowy odruch (ważony, bez powtórzenia dwóch ostatnich), zależny od gatunku, stanu i nastroju:
## drapanie, otrzepywanie, przeciąganie / ukłon zabawy, ziewanie, wylizywanie, nasłuch, rozglądanie, węszenie,
## ciężki oddech po wysiłku, wylizywanie rany; w bezczynności także zmiana wariantu stania (Idle ↔ Idle_2).
func _tick_fidget(delta: float) -> void:
	if is_oneshot_active() or _action_lock > 0.0:
		return
	if state != State.IDLE and state != State.GRAZE:
		return
	_fidget_timer -= delta
	if _fidget_timer > 0.0:
		return
	var r: Array = anim_rules().get("idle_fidget_sec", [3.5, 8.0]) as Array
	_fidget_timer = _rng.randf_range(float(r[0]), float(r[1]))
	if _real_speed() > 0.3:
		return
	if state == State.IDLE and _rng.randf() < 0.25 and has_clip(&"Idle_2") and fatigue <= 0.45:
		_idle_alt = not _idle_alt
		_play_anim(_idle_base())
		return
	var pick := _pick_weighted(_fidget_weights(), fidget_history)
	if pick != &"" and play_oneshot(pick):
		_remember_fidget(pick)
		if state == State.IDLE:
			_state_timer = maxf(_state_timer, _shot_left + 0.3)


func _fidget_weights() -> Dictionary:
	var w := {}
	var src: Dictionary = species_config(species_id).get("idle_fidgets", {}) as Dictionary
	for k: Variant in src:
		var c := StringName(String(k))
		if state == State.GRAZE and not (c in [&"Look_Around", &"Listen", &"Sniff_Air", &"Idle_Flick"]):
			continue
		w[c] = float(src[k])
	if state == State.IDLE:
		if fatigue > 0.4:
			w[&"Pant"] = 3.0
		if _hp_ratio() < 0.6 and has_clip(&"Lick_Wound"):
			w[&"Lick_Wound"] = 3.0
		if flee_count > 0 and role == &"herbivore":
			w[&"Look_Around"] = float(w.get(&"Look_Around", 1.0)) * 2.0
	return w


func _remember_fidget(c: StringName) -> void:
	fidget_history.append(c)
	if fidget_history.size() > 8:
		fidget_history.remove_at(0)


## Losowanie ważone z pominięciem dwóch ostatnich klipów historii (gdy zostaje coś innego).
func _pick_weighted(weights: Dictionary, history: Array[StringName]) -> StringName:
	var recent: Array[StringName] = []
	for i in range(maxi(0, history.size() - 2), history.size()):
		recent.append(history[i])
	for pass_i in 2:
		var total := 0.0
		var cands: Array[StringName] = []
		var ws: Array[float] = []
		for k: Variant in weights:
			var c := k as StringName
			var w := float(weights[k])
			if w <= 0.0 or not has_clip(c) or (pass_i == 0 and recent.has(c)):
				continue
			cands.append(c)
			ws.append(w)
			total += w
		if cands.is_empty():
			continue
		var r := _rng.randf() * total
		for i in cands.size():
			r -= ws[i]
			if r <= 0.0:
				return cands[i]
		return cands[-1]
	return &""


# --- skok przez niską przeszkodę ---------------------------------------------------------------------------------

## Zablokowany przodem przez niską przeszkodę (kłoda, murek, głaz do wysokości grzbietu) z wolnym miejscem
## lądowania za nią — skok klipem Leap zamiast obchodzenia.
func _try_leap() -> bool:
	if not has_clip(&"Leap") or not is_inside_tree() or not is_on_floor() or _leap_t >= 0.0:
		return false
	if not (state in [State.FLEE, State.CHASE, State.WANDER, State.SEARCH, State.INVESTIGATE]):
		return false
	var fwd := -global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		return false
	fwd = fwd.normalized()
	var space := get_world_3d().direct_space_state
	var ex: Array[RID] = [get_rid()]
	var base := global_position
	var front := body_length * 0.5 + 1.0
	var low := PhysicsRayQueryParameters3D.create(base + Vector3.UP * 0.3, base + Vector3.UP * 0.3 + fwd * front, 1, ex)
	if space.intersect_ray(low).is_empty():
		return false
	var top := collider_height + 0.3
	var high := PhysicsRayQueryParameters3D.create(base + Vector3.UP * top, base + Vector3.UP * top + fwd * (front + 0.8), 1, ex)
	if not space.intersect_ray(high).is_empty():
		return false
	var land := base + fwd * (front + 0.9)
	var down := PhysicsRayQueryParameters3D.create(land + Vector3.UP * top, land - Vector3.UP * 1.2, 1, ex)
	if space.intersect_ray(down).is_empty():
		return false
	_leap_t = 0.0
	_leap_dir = fwd
	_leap_air = false
	leap_count += 1
	play_oneshot(&"Leap", -1.0, 1.0, category_priority(&"tactical"))
	return true


func _tick_leap(delta: float) -> void:
	_leap_t += delta
	var ev: Dictionary = anim_meta(species_id, &"Leap").get("events", {}) as Dictionary
	var take := float(ev.get("takeoff", 0.32))
	var land := float(ev.get("land", 0.8))
	var length := clip_length(&"Leap")
	var hs := 0.8
	if _leap_t >= take and not _leap_air:
		_leap_air = true
		velocity.y = maxf(GRAVITY * (land - take) * 0.5, 4.4)
	if _leap_air:
		hs = (body_length * 0.5 + 1.9) / maxf(land - take, 0.3)
		velocity.y -= GRAVITY * delta
		if _leap_t > land + 0.05 and is_on_floor():
			hs = 1.0
	velocity.x = _leap_dir.x * hs * status_speed_scale
	velocity.z = _leap_dir.z * hs * status_speed_scale
	move_and_slide()
	_move_speed = hs
	if _leap_t >= length or (_leap_t > land + 0.3 and is_on_floor()):
		_leap_t = -1.0
		_stuck_time = 0.0
		_unstick_time = 0.0


func _begin_feast(prey: WildlifeActor) -> void:
	feast_target = prey
	target_node = null
	_hunger = _rng.randf_range(_hunger_range().x, _hunger_range().y) + eat_sec
	_enter_state(State.EAT)
	# Wataha schodzi się do ofiary.
	if species_id == &"black_wolf":
		for other in nearby_actors:
			if other != self and is_instance_valid(other) and not other.is_dead and other.species_id == species_id and other.pack_id == pack_id:
				if other.state == State.CHASE and other.chase_kind == ChaseKind.PREY:
					other.join_feast(prey)


func join_feast(prey: WildlifeActor) -> void:
	if is_dead or prey == null:
		return
	_begin_feast(prey)


func _tick_eat(delta: float) -> void:
	if feast_target == null or not is_instance_valid(feast_target) or not feast_target.is_dead or not feast_target.is_inside_tree():
		feast_target = null
		_enter_state(State.REST)
		return
	var to := feast_target.get_hit_center() - global_position
	to.y = 0.0
	var reach := feast_target.body_length * 0.5 + body_length * 0.35 + 0.3
	if to.length() > reach:
		var wc := walk_clip_for(walk_speed, false)
		if _base_clip != wc:
			_play_anim(wc)
		_locomote(to.normalized(), walk_speed, delta, &"walk")
		_sync_gait_speed(wc, _real_speed())
		_state_timer += delta  # czas jedzenia liczy się dopiero przy ofierze
		return
	_turn_toward(to, delta)
	if _base_clip != &"Eat":
		_play_anim(&"Eat")
	_locomote(Vector3.ZERO, 0.0, delta, &"walk")
	if _state_timer <= 0.0:
		feast_target = null
		_enter_state(State.REST)


func _tick_corpse(delta: float) -> void:
	_knockback_vel = _knockback_vel.move_toward(Vector3.ZERO, 10.0 * delta)
	_move_body(_knockback_vel, delta)
	# Zastępcza sylwetka bez klipu Death: przewrócenie na bok (obrót wokół środka tułowia, tułów na ziemi).
	if _death_anim_t >= 0.0 and _death_anim_t < 1.0 and not has_clip(&"Death") and _visual_root != null:
		_death_anim_t = minf(_death_anim_t + delta / 0.6, 1.0)
		var t := ease(_death_anim_t, 0.4)
		var rot := Basis(Vector3.BACK, deg_to_rad(84.0) * t)
		var pivot := body_center
		var drop := (body_center.y - body_radius) * t
		_visual_root.transform = Transform3D(rot, pivot - rot * pivot + Vector3(0.0, -drop, 0.0))
	# Oskórowane ciało zapada się w ziemię przed zniknięciem (reżyser zwalnia je po harvested_corpse_sec).
	if is_harvested and _visual_root != null:
		var sink_from := float(director_cfg().get("harvested_corpse_sec", 10.0)) - 2.0
		if harvested_time > sink_from:
			_visual_root.position.y -= delta * 0.35


# --- ruch, nawigacja, teren, obrót i kroki ------------------------------------------------------------

func _real_speed() -> float:
	var v := get_real_velocity()
	return Vector2(v.x, v.z).length()


## Kierunek do celu: ścieżka NavigationServer3D (siatka wokół gracza), gdy cel daleko lub coś blokuje.
func _steer_toward(goal: Vector3, dist: float, live: bool) -> Vector3:
	var dir := goal - global_position
	dir.y = 0.0
	dir = dir.normalized() if dir.length_squared() > 0.0001 else -global_transform.basis.z
	var direct_ok := live and dist < 4.0
	if not direct_ok and nav_map.is_valid() and NavigationServer3D.map_get_iteration_id(nav_map) > 0:
		if _repath <= 0.0 or _path.is_empty() or _path_goal.distance_to(goal) > 2.5:
			_path = NavigationServer3D.map_get_path(nav_map, global_position, goal, true)
			_path_idx = 0
			_path_goal = goal
			_repath = _rng.randf_range(0.5, 0.8)
		while _path_idx < _path.size():
			var w := _path[_path_idx] - global_position
			w.y = 0.0
			if w.length() > 1.0:
				dir = w.normalized()
				break
			_path_idx += 1
	return dir


## Ruch czworonoga: obraca się w stronę kierunku i idzie przodem (bez chodzenia bokiem), omija wodę
## i zbyt strome stoki, po zablokowaniu skręca w bok.
func _locomote(desired: Vector3, speed: float, delta: float, gait: StringName) -> void:
	var target := 0.0
	var align := 1.0
	_avoid_blocked = false
	var dir := Vector3(desired.x, 0.0, desired.z)
	if dir.length_squared() > 0.0001 and speed > 0.01:
		dir = _avoid_hazards(dir.normalized(), speed, delta)
		if dir == Vector3.ZERO:
			_avoid_blocked = true
		if _unstick_time > 0.0:
			dir = dir.rotated(Vector3.UP, _unstick_side * 1.15)
		if dir != Vector3.ZERO:
			_turn_toward(dir, delta)
			var fwd0 := -global_transform.basis.z
			fwd0.y = 0.0
			align = clampf(fwd0.normalized().dot(dir), 0.0, 1.0)
			target = speed * status_speed_scale
	# One-shot w miejscu (zauważenie, węszenie, ryk, wstawanie) zatrzymuje ciało; przyspieszanie i hamowanie
	# wg masy gatunku (accel / decel) — zgodne z klipami Walk_Start / Run_Start / Run_Stop.
	if _shot_hold:
		target = 0.0
	var rate := _accel if target > _move_speed else _decel
	# Ruszanie i stawanie z klipu: prędkość ciała narasta / gaśnie przez cały czas klipu (stopy nie jadą).
	if _shot_clip == &"Walk_Start" and target > _move_speed:
		rate = minf(rate, target / maxf(clip_length(&"Walk_Start") / _transition_rate(&"Walk_Start"), 0.1))
	elif _shot_clip == &"Walk_Stop" and target < _move_speed:
		rate = maxf(_stop_speed, 0.2) / maxf(clip_length(&"Walk_Stop"), 0.1)
	_move_speed = move_toward(_move_speed, target, rate * delta)
	if _avoid_blocked:
		_move_speed = 0.0  # przed wodą / urwiskiem bez wyjścia: stój, nie ślizgaj się dalej
	# Skręt hamuje od razu (nie wbiega bokiem w wodę ani stok, gdy omija przeszkodę).
	var turn_k := 0.2 + 0.8 * align
	_desired_speed = target * turn_k
	var fwd := -global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length_squared() > 0.0001 else Vector3.FORWARD
	var horiz := fwd * (_move_speed * turn_k)
	# Leżące i siedzące nie są rozpychane (nie suną po ziemi), stojące dopiero przy wyraźnym nacisku.
	var down := state == State.REST or (state == State.NATURAL and natural_posture() != &"stand")
	if not down and (_move_speed > 0.1 or separation.length_squared() > 0.04):
		horiz += separation * 1.5
	horiz += _knockback_vel
	_knockback_vel = _knockback_vel.move_toward(Vector3.ZERO, 12.0 * delta)
	_move_body(horiz, delta)
	_update_stuck(delta)
	_tick_footsteps(delta, gait)


func _move_body(horiz: Vector3, delta: float) -> void:
	velocity.x = horiz.x
	velocity.z = horiz.z
	if is_on_floor():
		velocity.y = -0.1
	else:
		velocity.y -= GRAVITY * delta
	move_and_slide()
	# Zeskok: zejście z krawędzi w ruchu (pod łapami ponad 0,9 m pustki) — klip Jump_Down.
	var on_floor := is_on_floor()
	if _was_on_floor and not on_floor and _leap_t < 0.0 and _last_speed > 1.5 and not is_dead and is_inside_tree() and has_clip(&"Jump_Down") and _shot_prio < category_priority(&"tactical"):
		var q := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * 0.2, global_position - Vector3.UP * 0.9, 1, [get_rid()])
		if get_world_3d().direct_space_state.intersect_ray(q).is_empty():
			play_oneshot(&"Jump_Down")
	_was_on_floor = on_floor
	# Zabezpieczenie: nigdy pod powierzchnią terenu (Terrain3D), np. po zmianie siatki kolizji.
	if ground_height_fn.is_valid():
		var gh := float(ground_height_fn.call(global_position.x, global_position.z))
		if not is_nan(gh) and global_position.y < gh - 0.05:
			global_position.y = gh
			velocity.y = 0.0


## Próbkuje grunt przed zwierzęciem; gdy tam woda albo stok ponad max_slope, wybiera najbliższy
## bezpieczny kierunek (w lewo/prawo coraz szerzej). Wynik buforowany co HAZARD_INTERVAL.
func _avoid_hazards(dir: Vector3, speed: float, delta: float) -> Vector3:
	if not ground_height_fn.is_valid():
		return dir
	_hazard_timer -= delta
	if _hazard_timer > 0.0 and _hazard_for.dot(dir) > 0.97 and _hazard_dir != Vector3.ZERO:
		return _hazard_dir
	_hazard_timer = HAZARD_INTERVAL
	_hazard_for = dir
	var probe := clampf(speed * 0.45, 1.4, 3.2)
	_hazard_dir = Vector3.ZERO
	if terrain_dir_ok(dir, probe):
		_hazard_side = 1.0 if _rng.randf() < 0.5 else -1.0  # nowa przeszkoda: losowa strona obejścia
		_hazard_dir = dir
		return dir
	for a: float in [0.55, -0.55, 1.1, -1.1, 1.7, -1.7, 2.4, -2.4, PI]:
		var d := dir.rotated(Vector3.UP, a * _hazard_side)
		if terrain_dir_ok(d, probe):
			_hazard_dir = d
			break
	return _hazard_dir


## Czy grunt w kierunku dir (na odcinku probe) jest dostępny: nad wodą i niezbyt stromy.
func terrain_dir_ok(dir: Vector3, probe: float) -> bool:
	if not ground_height_fn.is_valid():
		return true
	var p := global_position
	var h_prev := float(ground_height_fn.call(p.x, p.z))
	var in_water := h_prev < WATER_GROUND_Y if not blocked_fn.is_valid() else false
	# Zwierzę, które już stoi w zakazanym miejscu, musi móc z niego wyjść.
	var stuck_inside := blocked_fn.is_valid() and bool(blocked_fn.call(p.x, p.z))
	var max_step := tan(deg_to_rad(max_slope)) * probe * 0.5
	for k: float in [0.5, 1.0]:
		var q := p + dir * probe * k
		var h := float(ground_height_fn.call(q.x, q.z))
		if blocked_fn.is_valid():
			if not stuck_inside and bool(blocked_fn.call(q.x, q.z)):
				return false
		elif h < WATER_GROUND_Y and not (in_water and h >= h_prev - 0.02):
			return false
		if absf(h - h_prev) > max_step and not (in_water and h > h_prev):
			return false
		h_prev = h
	return true


## Zablokowany (pień, mur, inne zwierzę): na chwilę skręca w bok i liczy ścieżkę od nowa.
func _update_stuck(delta: float) -> void:
	if _unstick_time > 0.0:
		_unstick_time -= delta
	if _desired_speed > 0.8 and _real_speed() < _desired_speed * 0.3:
		_stuck_time += delta
		if _stuck_time > 0.6:
			_stuck_time = 0.0
			if _try_leap():
				return
			_unstick_time = 0.9
			_unstick_side = -1.0 if _rng.randf() < 0.5 else 1.0
			_repath = 0.0
	else:
		_stuck_time = maxf(0.0, _stuck_time - delta)


func _turn_toward(dir: Vector3, delta: float) -> void:
	if dir.length_squared() < 0.0001:
		return
	var yaw := atan2(-dir.x, -dir.z)
	var diff := wrapf(yaw - rotation.y, -PI, PI)
	var rate := turn_speed
	# W spokojnym marszu szeroki łuk (łapy nadążają); w walce i ucieczce zwrotność gatunku bez zmian.
	if _move_speed > 0.3 and (is_peaceful() or state == State.INVESTIGATE):
		rate = minf(turn_speed, lerpf(1.9, 3.4, clampf((_move_speed - walk_speed) / maxf(run_speed - walk_speed, 0.1), 0.0, 1.0)))
	# Obrót w miejscu: przy małej prędkości i dużym kącie klip Turn_L / Turn_R (przestępowanie łapami);
	# ciało obraca się wtedy w tempie klipu (turn_rate z data/wildlife_anim.json, przyspieszonym do 2,2×).
	if _shot_clip == &"Turn_L" or _shot_clip == &"Turn_R":
		var clip_rate := float(anim_meta(species_id, _shot_clip).get("turn_rate", 2.0))
		rate = minf(turn_speed, clip_rate * 2.2)
	elif _shot_clip == &"" and absf(diff) > deg_to_rad(float(anim_rules().get("turn_in_place_deg", 55.0))) and _last_speed < 0.6 and not is_dead and _leap_t < 0.0:
		var c: StringName = &"Turn_L" if diff > 0.0 else &"Turn_R"
		if has_clip(c):
			var tr2 := float(anim_meta(species_id, c).get("turn_rate", 2.0))
			rate = minf(turn_speed, tr2 * 2.2)
			var spd := clampf(rate / maxf(tr2, 0.1), 0.8, 2.2)
			play_oneshot(c, maxf(absf(diff) / rate, 0.3) * spd, spd)
	var step := rate * delta
	rotation.y += clampf(diff, -step, step)


## Cel wędrówki w promieniu terytorium (stado trzyma się swojego miejsca), na dostępnym gruncie.
func _pick_wander_goal() -> Vector3:
	var best := home_pos
	for _i in 6:
		var ang := _rng.randf() * TAU
		var dist := _rng.randf_range(5.0, 16.0)
		var g := home_pos + Vector3(cos(ang) * dist, 0.0, sin(ang) * dist)
		if not ground_height_fn.is_valid():
			return g
		if blocked_fn.is_valid():
			if not bool(blocked_fn.call(g.x, g.z)):
				return g
			continue
		var h := float(ground_height_fn.call(g.x, g.z))
		if h >= maxf(WATER_GROUND_Y + 0.4, min_height * 0.6):
			return g
	return best


## foot_contacts z data/wildlife_anim.json: słownik łap {"FL": s, "FR": s, "HL": s, "HR": s}
## (format generate_wildlife.py: czasy postawienia łap w sekundach) albo lista faz 0..1 / sekund (starszy format).
## Zwraca listę: fazy ≥ 0, czasy w sekundach jako wartości ujemne (przelicza je _tick_footsteps wg długości klipu).
static func _foot_contact_phases(raw: Variant) -> Array:
	var out: Array = []
	if raw is Dictionary:
		for k: Variant in raw:
			var v: Variant = (raw as Dictionary)[k]
			if v is float or v is int:
				out.append(-maxf(float(v), 0.0001))
	elif raw is Array:
		for v: Variant in raw:
			if v is float or v is int:
				out.append(float(v) if float(v) <= 1.0 else -float(v))
	out.sort()
	return out


## Kroki 3D: wg foot_contacts klipu (faza 0..1) albo wg przebytej drogi (zastępczo).
func _tick_footsteps(delta: float, gait: StringName) -> void:
	var spd := _real_speed()
	if spd < 0.4 or not is_on_floor():
		_prev_anim_phase = -1.0
		return
	var contacts := _foot_contact_phases(anim_meta(species_id, current_anim_logical).get("foot_contacts", []))
	if _anim_player != null and not contacts.is_empty() and _anim_player.is_playing() and _anim_player.current_animation_length > 0.05:
		var clip_len := _anim_player.current_animation_length
		var phase := fposmod(_anim_player.current_animation_position, clip_len) / clip_len
		var prev := _prev_anim_phase
		_prev_anim_phase = phase
		if prev < 0.0:
			return
		for c: Variant in contacts:
			var mark := float(c)
			if mark < 0.0:
				mark = fposmod((-mark) / clip_len, 1.0)  # sekundy (oznaczone ujemnie przez _foot_contact_phases)
			if (prev < mark and phase >= mark) or (phase < prev and (prev < mark or phase >= mark)):
				_try_play_footstep(gait)
				break
		return
	var stride := (1.45 if gait == &"run" else 1.0) * clampf(body_length, 0.6, 1.8)
	_step_accum += spd * delta
	if _step_accum >= stride:
		_step_accum = fmod(_step_accum, stride)
		_try_play_footstep(gait)


func _try_play_footstep(gait: StringName) -> void:
	if _step_player_3d == null or not is_inside_tree():
		return
	var cam := get_viewport().get_camera_3d()
	var listener: Node3D = cam if cam != null else _get_player()
	if listener == null or global_position.distance_to(listener.global_position) > WorldSFX.NPC_MAX_DISTANCE:
		return
	var surface := WorldSFX.detect_surface_static(global_position)
	if not _recent_steps.has(surface):
		var arr: Array[int] = []
		_recent_steps[surface] = arr
	var hist: Array[int] = _recent_steps[surface] as Array[int]
	var res := WorldSFX.play_3d_footstep(_step_player_3d, global_position, gait, hist, _rng)
	# Ciężki niedźwiedź niżej i głośniej, lekka koza i ryś wyżej i ciszej.
	match species_id:
		&"bear":
			_step_player_3d.pitch_scale *= 0.72
			_step_player_3d.volume_db += 3.0
		&"goat", &"lynx":
			_step_player_3d.pitch_scale *= 1.12
			_step_player_3d.volume_db -= 2.0
		_:
			pass
	footstep_count += 1
	footstep_played.emit(res["surface"] as StringName, int(res["variant"]))


## HUD (claude/hud.md): pasek życia tylko dla zwierzęcia, które atakuje gracza (ściga, okrąża, gryzie).
func is_in_combat() -> bool:
	return not is_dead and (state == State.CHASE or state == State.ATTACK or state == State.CIRCLE) \
		and target_node is PlayerController


# --- zachowania naturalne (data/wildlife.json → natural, TODO(blocker: B256)) ------------------------
# Kroki: [klip, sekundy, postawa w trakcie ("stand"/"sit"/"lie"), prędkość ruchu [m/s]].

static func natural_cfg() -> Dictionary:
	return config().get("natural", {}) as Dictionary


func num_natural(key: String, fallback: float) -> float:
	return float(natural_cfg().get(key, fallback))


static func natural_ids(sp: StringName) -> Array[StringName]:
	var out: Array[StringName] = []
	var all: Dictionary = natural_cfg().get("behaviours", {}) as Dictionary
	for k: String in all:
		if (all[k]["species"] as Array).has(String(sp)):
			out.append(StringName(k))
	return out


func natural_clip() -> StringName:
	return StringName(_nat_steps[_nat_i][0]) if natural_phase == NatPhase.PLAY and _nat_i < _nat_steps.size() else &""


func natural_posture() -> StringName:
	return StringName(_nat_steps[_nat_i][2]) if natural_phase == NatPhase.PLAY and _nat_i < _nat_steps.size() else &"stand"


func is_sleeping() -> bool:
	return state == State.NATURAL and natural_id == &"sleep" and natural_clip() in [&"Lie_Down", &"Sleep_In", &"Sleep"]


## Na ziemi: kolizja terenu powstaje tylko przy graczu, więc dalej liczy się wysokość terenu.
func _grounded() -> bool:
	if is_on_floor():
		return true
	return ground_height_fn.is_valid() and absf(global_position.y - float(ground_height_fn.call(global_position.x, global_position.z))) < 0.2


func _tick_natural_timer(delta: float) -> void:
	if not natural_enabled or director == null:
		return
	if _howl_in > 0.0:
		_howl_in -= delta
		if _howl_in <= 0.0 and (state == State.IDLE or state == State.WANDER or state == State.GRAZE):
			start_natural(&"howl", true)
		return
	if not (state == State.IDLE or state == State.WANDER or state == State.GRAZE) or is_oneshot_active() or not _grounded():
		return
	_nat_timer -= delta
	if _nat_timer > 0.0:
		return
	_nat_timer = 2.0
	var all: Dictionary = natural_cfg().get("behaviours", {}) as Dictionary
	var weights := {}
	for id: StringName in natural_ids(species_id):
		if _clock < float(_nat_cd.get(id, 0.0)):
			continue
		# Sąsiedzi nie robią tego samego naraz (wycie jest wyjątkiem: zbiera watahę).
		var taken := false
		for o in nearby_actors:
			if is_instance_valid(o) and o != self and o.species_id == species_id and o.state == State.NATURAL and o.natural_id == id:
				taken = true
		if not taken:
			weights[id] = float(all[String(id)]["weight"])
	# Dwa ostatnie zachowania odpadają, gdy zostaje coś innego.
	var fresh := weights.duplicate()
	for i in range(maxi(0, natural_log.size() - 2), natural_log.size()):
		if fresh.size() > 1:
			fresh.erase(natural_log[i])
	while not weights.is_empty():
		var pool: Dictionary = fresh if not fresh.is_empty() else weights
		var total := 0.0
		for k: StringName in pool:
			total += float(pool[k])
		var r := _rng.randf() * total
		var pick: StringName = pool.keys()[-1]
		for k: StringName in pool:
			r -= float(pool[k])
			if r <= 0.0:
				pick = k
				break
		if start_natural(pick):
			return
		weights.erase(pick)
		fresh.erase(pick)


## Rozpoczyna zachowanie (także testy i pokazy). False, gdy brak klipów albo potrzebnego pnia.
func start_natural(id: StringName, joined: bool = false) -> bool:
	if is_dead or not natural_ids(species_id).has(id):
		return false
	var d: Dictionary = (natural_cfg()["behaviours"] as Dictionary)[String(id)]
	var clip := String(d["clip"])
	var posture := String(d.get("posture", "stand"))
	if d.has("sit_clip") and _rng.randf() < 0.5:
		clip = String(d["sit_clip"])
		posture = "sit"
	if not has_clip(StringName(clip)):
		return false
	var site_kind := String(d.get("site", ""))
	if site_kind == "by_species":
		site_kind = "back" if species_id == &"lynx" else "side"
	var site := {}
	if site_kind != "":
		site = _find_site(site_kind)
		if site.is_empty():
			return false
	cancel_oneshot(category_priority(&"tactical"))
	_enter_state(State.NATURAL)
	natural_id = id
	_nat = d
	natural_site = site
	_nat_joined = joined
	natural_log.append(id)
	if natural_log.size() > 8:
		natural_log.remove_at(0)
	_nat_cd[id] = _clock + float(d.get("cooldown", 30.0))
	var loop: Array = d.get("loop", [3.0, 5.0])
	var sec := _rng.randf_range(float(loop[0]), float(loop[1]))
	var c := StringName(clip)
	_nat_steps = []
	var moving := float(d.get("speed", 0.0))
	if posture == "sit":
		_nat_steps.append([&"Sit_Down", clip_length(&"Sit_Down"), "sit", 0.0])
	elif posture == "lie":
		_nat_steps.append([&"Lie_Down", clip_length(&"Lie_Down"), "lie", 0.0])
	var in_c := StringName(clip + "_In")
	var out_c := StringName(clip + "_Out")
	if has_clip(in_c):
		_nat_steps.append([in_c, clip_length(in_c), posture, moving * 0.5])
	_nat_steps.append([c, sec, posture, moving])
	if has_clip(out_c):
		_nat_steps.append([out_c, clip_length(out_c), posture, 0.0])
	if posture == "sit":
		_nat_steps.append([&"Sit_Up", clip_length(&"Sit_Up"), "sit", 0.0])
	elif posture == "lie":
		_nat_steps.append([&"Stand_Up", clip_length(&"Stand_Up"), "lie", 0.0])
	_nat_i = 0
	_nat_t = 0.0
	natural_phase = NatPhase.APPROACH
	_nat_len = 14.0  # limit dojścia [s]
	if site.is_empty():
		natural_phase = NatPhase.ALIGN
		_nat_spot = global_position
		_nat_face = -global_transform.basis.z
		_nat_len = 3.0
		_play_anim(_idle_base())
	else:
		_play_anim(walk_clip_for(walk_speed, false))
	if id == &"howl" and not joined:
		var k := 0
		for o in nearby_actors:
			if is_instance_valid(o) and o != self and not o.is_dead and o.species_id == species_id and o.is_peaceful():
				k += 1
				o._howl_in = num_natural("howl_join_sec", 1.4) * k + _rng.randf_range(0.0, 0.6)
	return true


## Pień w pobliżu i miejsce, z którego zwierzę go użyje: "front" (drapanie), "back" (ryś tyłem), "side" (wilk bokiem).
func _find_site(kind: String) -> Dictionary:
	if not site_fn.is_valid():
		return {}
	var found: Array = site_fn.call(global_position, num_natural("site_radius", 14.0))
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return _flat_dist(global_position, a["pos"]) < _flat_dist(global_position, b["pos"]))
	var feet_meta: Dictionary = ((anim_config().get("species", {}) as Dictionary).get(String(species_id), {}) as Dictionary).get("feet", {})
	var hind_z := 0.5
	var hind_x := -1.0
	if feet_meta.has("HR"):
		hind_z = absf(float(feet_meta["HR"]["tip"][2]))
		hind_x = float(feet_meta["HR"]["tip"][0])
	for i in mini(found.size(), 5):
		var s: Dictionary = found[i]
		var c: Vector3 = s["pos"]
		var r: float = s["radius"]
		var n := global_position - c
		n.y = 0.0
		n = n.normalized() if n.length_squared() > 0.01 else Vector3.BACK
		var face := -n
		var spot := c + n * (r + float(anim_meta(species_id, &"Tree_Scratch").get("trunk_dist", 0.95)))
		var stage := spot + n * 0.7
		if kind == "back":
			face = n
			spot = c + n * (r + hind_z + 0.22)
			stage = spot + n * 0.8
		elif kind == "side":
			# Uniesiona tylna łapa (HR) po stronie pnia: przód styczny do pnia.
			face = n.cross(Vector3.UP) * (1.0 if hind_x > 0.0 else -1.0)
			spot = c + n * (r + 0.36) + face * hind_z
			stage = spot - face * 1.0 + n * 0.15
		if terrain_dir_ok_point(stage) and terrain_dir_ok_point(spot):
			var out := s.duplicate()
			out["kind"] = kind
			out["spot"] = spot
			out["face"] = face
			out["stage"] = stage
			return out
	return {}


func terrain_dir_ok_point(p: Vector3) -> bool:
	if blocked_fn.is_valid() and bool(blocked_fn.call(p.x, p.z)):
		return false
	if ground_height_fn.is_valid():
		return absf(float(ground_height_fn.call(p.x, p.z)) - global_position.y) < 2.5
	return true


func _tick_natural(delta: float) -> void:
	match natural_phase:
		NatPhase.APPROACH:
			_nat_len -= delta
			var to: Vector3 = natural_site["stage"] - global_position
			to.y = 0.0
			if _nat_len <= 0.0 or (_stuck_long() and to.length() > 1.0):
				_natural_end()
				return
			if to.length() < 0.4:
				natural_phase = NatPhase.ALIGN
				_nat_spot = natural_site["spot"]
				_nat_face = natural_site["face"]
				_nat_len = 5.0
				var body: Variant = natural_site.get("body")
				if body is PhysicsBody3D:
					_free_trunk()
					_trunk_body = body
					add_collision_exception_with(_trunk_body)
				_play_anim(_idle_base())
				return
			var sp := walk_speed * clampf(to.length(), 0.6, 1.0)
			_locomote(to.normalized(), sp, delta, &"walk")
			var clip := walk_clip_for(sp, false)
			if _base_clip != clip:
				_play_anim(clip)
			_sync_gait_speed(clip, _real_speed())
		NatPhase.ALIGN:
			_nat_len -= delta
			var to2 := _nat_spot - global_position
			to2.y = 0.0
			_move_speed = 0.0
			var diff := wrapf(atan2(-_nat_face.x, -_nat_face.z) - rotation.y, -PI, PI)
			if absf(diff) > deg_to_rad(6.0) and _nat_len > 0.0:
				_turn_toward(_nat_face, delta)
				_move_body(Vector3.ZERO, delta)
				return
			if to2.length() > 0.07 and _nat_len > 0.0:
				# Ostatnie kroki na miejsce: przodem albo tyłem, bez zmiany kierunku ciała.
				_move_body(to2.limit_length(minf(walk_speed, 0.8)), delta)
				var backwards := to2.dot(-global_transform.basis.z) < 0.0
				var step: StringName = &"Back_Off" if backwards and has_clip(&"Back_Off") else &"Walk"
				if _base_clip != step:
					_base_clip = step
					_shown_base = step
					if _shot_clip == &"":
						_raw_play(step, 1.0, false)
				_sync_gait_speed(step, maxf(_real_speed(), 0.4))
				return
			_move_body(Vector3.ZERO, delta)
			if _shot_clip != &"":
				return
			_base_clip = &"Idle"
			_shown_base = &"Idle"
			natural_phase = NatPhase.PLAY
			if natural_site.get("kind", "") == "front" and feet != null:
				feet.trunk = {"pos": natural_site["pos"], "radius": natural_site["radius"]}
			_play_step()
		NatPhase.PLAY:
			_nat_t += delta
			var st: Array = _nat_steps[_nat_i]
			var spd := float(st[3])
			if spd > 0.05:
				# Tropienie: łuki w lewo i w prawo, nos przy ziemi.
				_nat_wave += delta
				var dir := (-global_transform.basis.z).rotated(Vector3.UP, cos(_nat_wave * 1.4) * 0.7)
				if _flat_dist(global_position, home_pos) > 14.0:
					dir = home_pos - global_position
				_locomote(dir.normalized(), spd, delta, &"walk")
			else:
				_move_speed = 0.0
				_move_body(Vector3.ZERO, delta)
			_update_stream()
			if _nat_t >= _nat_len:
				_nat_i += 1
				if _nat_i >= _nat_steps.size():
					_natural_end()
				else:
					_play_step()


func _stuck_long() -> bool:
	return _avoid_blocked


func _play_step() -> void:
	var st: Array = _nat_steps[_nat_i]
	_nat_t = 0.0
	_nat_len = float(st[1])
	# One-shot z zapasem, żeby baza nie mignęła między krokami.
	play_oneshot(StringName(st[0]), _nat_len + 0.4, 1.0, category_priority(&"tactical"))


func _natural_end() -> void:
	natural_id = &""
	natural_phase = NatPhase.APPROACH
	_nat_steps.clear()
	_stop_stream()
	_trunk_free_t = 0.01 if _trunk_body != null else 0.0
	if feet != null:
		feet.trunk = {}
	var gap: Array = natural_cfg().get("gap_sec", [6.0, 14.0])
	_nat_timer = _rng.randf_range(float(gap[0]), float(gap[1]))
	cancel_oneshot(category_priority(&"tactical"))
	_enter_state(State.IDLE)


## Zagrożenie, obrażenia, polowanie: od razu przyspieszone wyjście z pozycji (klip _Out, potem wstanie).
func _natural_abort(next_state: State) -> void:
	var id := natural_id
	var steps := _nat_steps.duplicate()
	var i := _nat_i
	var playing := natural_phase == NatPhase.PLAY and i < steps.size()
	natural_id = &""
	natural_phase = NatPhase.APPROACH
	_nat_steps.clear()
	_stop_stream()
	if feet != null:
		feet.trunk = {}
	var gap: Array = natural_cfg().get("gap_sec", [6.0, 14.0])
	_nat_timer = _rng.randf_range(float(gap[0]), float(gap[1]))
	# Kolizja z pniem wraca dopiero, gdy zwierzę się od niego odsunie.
	_trunk_free_t = 1.5 if _trunk_body != null else 0.0
	if id == &"" or next_state == State.DEAD or not playing:
		return
	var clip := StringName(steps[i][0])
	var chain: Array = []
	var rate := num_natural("exit_rate", 1.8)
	var in_part := String(clip).ends_with("_In")
	var base := StringName(String(clip).trim_suffix("_In"))
	if has_clip(StringName(String(base) + "_Out")) and (in_part or has_clip(StringName(String(clip) + "_Out"))):
		chain.append([StringName(String(base) + "_Out"), -1.0, rate])
	elif String(clip).ends_with("_Out") and base != &"Stand_Up":
		chain.append([clip, -1.0, rate])
	match String(steps[i][2]):
		"sit":
			chain.append([&"Sit_Up", -1.0, rate])
		"lie":
			chain.append([&"Stand_Up", -1.0, rate])
	if chain.is_empty():
		cancel_oneshot(category_priority(&"tactical"))
		return
	var prio := category_priority(&"flee")
	_exit_len = chain_length(chain)
	_shot_clip = &"" if _shot_prio <= category_priority(&"tactical") else _shot_clip
	if not play_chain(chain, prio):
		for e: Array in chain:
			_shot_queue.append([e[0], e[1], e[2], prio])


func _free_trunk() -> void:
	if _trunk_body != null and is_instance_valid(_trunk_body):
		remove_collision_exception_with(_trunk_body)
	_trunk_body = null
	_trunk_free_t = 0.0


## Odległość, z której śpiące zwierzę się budzi: skradanie (wolny ruch) pozwala podejść bliżej, bieg budzi z daleka.
func _wake_distance(p: Node3D) -> float:
	var d: Dictionary = natural_cfg().get("wake_distance", {}) as Dictionary
	var speed := 0.0
	if p is CharacterBody3D:
		speed = Vector2((p as CharacterBody3D).velocity.x, (p as CharacterBody3D).velocity.z).length()
	if speed > float(d.get("run_speed", 4.2)):
		return float(d.get("run", 16.0))
	if speed <= float(d.get("sneak_speed", 2.0)):
		return float(d.get("sneak", 4.0))
	return float(d.get("walk", 9.0))


## Przebudzenie przez gracza: podniesienie głowy i wstanie, potem czujność.
func _begin_wake(p: Node3D) -> void:
	target_node = p
	threat_pos = p.global_position
	_enter_state(State.ALERT)
	if _exit_len > 0.0:
		_state_timer = _exit_len + 1.5


func _update_stream() -> void:
	var on := bool(_nat.get("stream", false)) and natural_clip() == StringName(String(_nat.get("clip", "")))
	if not on:
		_stop_stream()
		return
	if _stream == null or not is_instance_valid(_stream):
		_stream = CPUParticles3D.new()
		_stream.name = "Strumien"
		_stream.amount = 48
		_stream.lifetime = 0.45
		_stream.direction = Vector3(0.0, -0.3, 1.0)
		_stream.spread = 3.0
		_stream.initial_velocity_min = 0.9
		_stream.initial_velocity_max = 1.1
		_stream.gravity = Vector3(0.0, -9.8, 0.0)
		var drop := SphereMesh.new()
		drop.radius = 0.008
		drop.height = 0.022
		drop.radial_segments = 5
		drop.rings = 3
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.78, 0.74, 0.52, 0.8)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.roughness = 0.2
		drop.material = mat
		_stream.mesh = drop
		add_child(_stream)
	var m := _marker_pos(&"Withers")
	var w := m.y if m != Vector3.INF else 0.8
	var back := body_length * 0.22
	if species_id == &"black_wolf" and natural_id == &"mark":
		# W bok, ku pniu (strona uniesionej łapy).
		var side := 1.0 if (natural_site.get("pos", global_position) - global_position).dot(global_transform.basis.x) > 0.0 else -1.0
		_stream.position = Vector3(side * w * 0.14, w * 0.55, back * 0.6)
		_stream.direction = Vector3(side, 0.05, 0.2)
	elif natural_id == &"mark":
		_stream.position = Vector3(0.0, w * 0.62, back + w * 0.2)
		_stream.direction = Vector3(0.0, 0.1, 1.0)
	else:
		_stream.position = Vector3(0.0, w * 0.22, back)
		_stream.direction = Vector3(0.0, -1.0, 0.25)
	_stream.emitting = true


func _stop_stream() -> void:
	if _stream != null and is_instance_valid(_stream):
		_stream.emitting = false
