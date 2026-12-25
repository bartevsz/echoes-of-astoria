class_name EnemyCombatant
extends PlayerController

## Przeciwnik AI „Rush”. To ten sam PlayerController co gracz (ruch, skok, unik, stamina wg poziomu, HP, śmierć),
## z tym samym CharacterAnimator (FPPBody w trybie third_person) i MeleeWeaponController (broń w dłoni,
## okna trafień z anim_map.json, DamageCache, combo, parry). Mózg AI tylko wciska wirtualne przyciski
## (AiCombatInput): wykrywa gracza, biegnie do niego najprostszą drogą (NavigationServer3D
## albo wprost), w zasięgu broni atakuje, po utracie kontaktu idzie do ostatniej znanej pozycji.
## Strzelec z kuszą (ta sama broń i ten sam MeleeWeaponController co gracz): w zasięgu strzału staje,
## celuje i strzela, a przeładowuje w marszu w stronę gracza.
## Uniki tym samym klawiszem co gracz (Alt): unik w bok lub w tył na zamach gracza w zasięgu, unik do przodu,
## by skrócić dystans, unik w tył przy niskim HP, unik w bok strzelca, w którego celuje gracz z kuszą.
## Zawsze z zapasem staminy na cios (sekcja evasion). Przewrotu nie ma (usunięty 23.12).
##
## 22.12 — system zachowań (sekcja behaviour w data/ai_enemies.json, TODO(blocker: B33)):
## - percepcja: pole widzenia, czas zauważenia rosnący z odległością, słuch zależny od hałasu gracza
##   (bieg, cios, unik), „obecność” z bliska; świadomość narasta i opada (awareness 0..1),
## - spokój: warta (IDLE, życie w bezczynności: warianty bez powtórek, drzemka, powitania sojuszników)
##   albo patrol po trasie wokół miejsca pojawienia się (postoje: nasłuch, rozglądanie),
## - podejrzenie (INVESTIGATE): zatrzymanie, zauważenie, obserwacja, ostrożne podejście, oględziny, powrót,
## - wykrycie: wzdrygnięcie i zwrot, wezwanie/wskazanie sojusznikom (EnemyDirector), wejście w postawę,
## - walka: ostrożne podejście, krążenie bokiem, wyczekiwanie, prowokacje (charakter), zmyłki, kombinacje,
##   atak z wyskoku (3–4 m), szarża (6–10 m), z obrotu na cel z boku/z tyłu, w ziemię, specjalny
##   (sygnalizowany, przerywalny do `commit`), kończący, odpowiedź po uniku i bloku (zwykły, widoczny zamach),
##   kopnięcie z bliska, limit jednoczesnych atakujących (reżyser), wycofanie przy zmęczeniu,
## - reakcje z równowagi (EnemyPoise): lekkie kierunkowe, zachwianie, cofnięcie, przyklęk, odrzut, powalenie
##   i wstawanie (chwila bezbronności), ból,
## - emocje i kondycja (EnemyPersonality): zmęczenie, ból, strach (cofanie, kulenie się, ucieczka),
##   wściekłość po śmierci sojusznika, arogancja i pewność siebie (od poziomu względem gracza),
## - otoczenie: przeskok i wspięcie na niską przeszkodę, zeskok, przeciskanie się,
## - śmierć wg kierunku i siły ciosu (CharacterAnimator.play_death), do całkowitego bezruchu.
## Nazwy klipów wyłącznie z anim_map.json (behaviour_clips); brak klipu = zachowanie bez specjalnej animacji.
##
## 24.12 — kara za cios i wycofanie (uwaga I1, sekcja behaviour.withdraw, TODO(blocker: B264)):
## - RECOVER: po serii wróg płaci odzyskiwaniem równowagi, najdłużej po chybieniu ciężką bronią. Nie rusza się,
##   nie blokuje, nie unika i nie atakuje, łatwiej go zachwiać;
## - WITHDRAW: potem schodzi z zasięgu broni gracza krokami twarzą do niego (EnemyFootwork), odskokiem albo krótkim
##   biegiem, gdy gracz naciera. Kierunek po wolnym gruncie (_free_ground), nie w ścianę, wodę, przepaść ani sojusznika;
## - pierścień (_ring) tuż poza zasięgiem: krążenie i powrót z innej strony;
## - ustępowanie ma zapas metrów (_ground): pusty zapas albo brak drogi = blok lub atak (_stand_ground). Zapas odnawia
##   własny atak, więc pościg nie może trwać bez końca.

signal brain_changed(state: int)
## Rozpoczęte zachowanie (klucz logiczny z kontraktu klipów; także gdy klipu brak) — diagnostyka i testy.
signal behaviour_started(key: StringName)

## Nowe stany dopisane na końcu (wartości IDLE..DEAD bez zmian).
enum Brain { IDLE, CHASE, SEARCH, DEAD, PATROL, INVESTIGATE, RETURN }
enum Tactic { SPOT, APPROACH, CAUTIOUS, CIRCLE, PRESS, WAIT, TAUNT, WINDUP_CHARGE, CHARGE_RUN, WINDUP_SPECIAL, RETREAT, FLEE, RECOVER, GUARD, BACKOFF, BAIT, WITHDRAW }

const DATA_PATH := "res://data/ai_enemies.json"
const HIT_FLASH_SHADER_PATH := "res://shaders/hit_flash.gdshader"
const HIT_FLASH_DURATION: float = 0.14
const EYE_HEIGHT: float = 1.6
# TODO(blocker: B19): najmniejszy dystans do gracza [m] (bliżej przeciwnik się cofa).
const MIN_STANDOFF: float = 1.05
const HISTORY_MAX: int = 64

const THREAT_WINDOW := 0.25
## Taktyki zapisywane w pamięci działań (pod nazwą małymi literami: press, circle, wait, taunt, guard, backoff, bait, retreat, withdraw).
const MEMORY_TACTICS: Array[int] = [Tactic.PRESS, Tactic.CIRCLE, Tactic.WAIT, Tactic.TAUNT, Tactic.GUARD, Tactic.BACKOFF, Tactic.BAIT, Tactic.RETREAT, Tactic.WITHDRAW]
static var _cfg: Dictionary = {}
static var _next_id: int = 1000
static var _flash_mat: ShaderMaterial = null

var ai: AiCombatInput = AiCombatInput.new()
var brain: Brain = Brain.IDLE
var tactic: Tactic = Tactic.APPROACH
var target: PlayerController = null
var last_known_pos: Vector3 = Vector3.ZERO
var enemy_level: int = 1
## HP z drabinki poziomów (data/ai_enemies.json -> tiers); 0 = HP z tabeli poziomu.
var hp_override: float = 0.0
var weapon_id: StringName = &""
## Strój wg broni (bandyta / łotr / zbir); NPC zostają manekinem.
var appearance: EnemyAppearance = EnemyAppearance.new()
## Indeks rekordu rozmieszczenia w EnemyDirector (-1 = poza reżyserem).
var spawn_record: int = -1
## Reżyser (stado, wezwania, limit atakujących); null w scenach testowych bez reżysera.
var director: EnemyDirector = null
## Mapa nawigacji (NavigationServer3D); pusta = ruch wprost do celu.
var nav_map: RID = RID()
## Rozpychanie od sąsiadów liczone przez EnemyDirector (świat, XZ).
var separation: Vector3 = Vector3.ZERO
var corpse_time: float = 0.0
var hits_taken: int = 0
var attacks_started: int = 0

## Charakter i stan emocjonalny, równowaga.
var personality: EnemyPersonality = EnemyPersonality.new()
var poise: EnemyPoise = EnemyPoise.new()
## Czujność i ostrzeżenie przed walką (claude/enemies.md §10).
var alertness: EnemyAwareness = EnemyAwareness.new()
## Dźwięki zapowiedzi ataków, okrzyk ostrzeżenia i profil kroków.
var telegraph: TelegraphAudio = null
## Świadomość obecności gracza (0..1; 1 = wykrycie) i ostatnie źródło bodźca.
var awareness: float = 0.0
var stimulus_pos: Vector3 = Vector3.ZERO
## Miejsce warty / środek patrolu i trasa patrolu (pusta = warta w miejscu).
var home_pos: Vector3 = Vector3.ZERO
var home_yaw: float = 0.0
var patrol_points: PackedVector3Array = PackedVector3Array()
var patrol_index: int = 0
## Podetap bieżącego stanu (np. &"walk", &"pause", &"notice", &"observe", &"approach", &"go", &"look").
var phase: StringName = &""
## Ostatnie zachowania (klucze), najnowsze na końcu.
var behaviour_history: Array[StringName] = []
## Liczniki akcji (klucz → ile razy), np. attack_jump, attack_feint, knockdown_back.
var action_counts: Dictionary = {}
var dozing: bool = false
var hyper_armor: bool = false
var last_reaction: StringName = &""
## Boss (odporny na zastraszenie; czyta go też PerkCombat.is_strong). Bossów jeszcze nie ma — TODO(blocker: B30).
var is_boss: bool = false

var _rng := RandomNumberGenerator.new()
## Powrót na posterunek po oddaleniu gracza (return_to_post): do końca drogi nie wypatruje go z daleka.
var _post_return: bool = false
var _post_return_hits: int = 0
var _since_seen: float = INF
var _sense_timer: float = 0.0
var _stun: float = 0.0
var _attack_cd: float = 0.0
var _heavy_hold: float = 0.0
var _search_wait: float = 0.0
var _path: PackedVector3Array = PackedVector3Array()
var _path_idx: int = 0
var _path_goal: Vector3 = Vector3.INF
var _repath: float = 0.0
var _stuck_time: float = 0.0
var _unstick_time: float = 0.0
var _unstick_side: float = 1.0
var _flash_meshes: Array[MeshInstance3D] = []
var _flash_time: float = 0.0
var _aim_time: float = 0.0
var _aim_needed: float = 0.5
var _shot_clear: bool = false
var _los_timer: float = 0.0
# Uniki (sekcja evasion w data/ai_enemies.json — TODO(blocker: B19)).
var evades_started: int = 0
var _evade_cd: float = 0.0
var _evade_react: float = -1.0
var _evade_plan_move: Vector2 = Vector2.ZERO
var _evade_hold_move: float = 0.0
var _threat_age: float = INF  # czas od początku bieżącego zamachu gracza (INF = brak zamachu / już oceniony)
var _player_was_attacking: bool = false

# --- stan systemu zachowań ---
var _phase_t: float = 0.0
var _phase_total: float = 0.0
var _tactic_t: float = 0.0
var _search_spots: Array[Vector3] = []
var _last_seen_vel: Vector3 = Vector3.ZERO
var _fidget_t: float = 0.0
var _last_fidget: StringName = &""
var _doze_t: float = 0.0
var _greet_cd: float = 0.0
var _greet_reply: float = -1.0
var _greet_partner: Node3D = null
var _turn_cd: float = 0.0
var _jump_cd: float = 0.0
var _charge_cd: float = 0.0
var _special_cd: float = 0.0
var _taunt_cd: float = 0.0
var _kick_cd: float = 0.0
var _cover_t: float = 0.0   # zasłanianie się (guard_cover): stoi, aż klip dojdzie do „recover”
var _cover_cd: float = 0.0
var _spot_gesture: StringName = &""  # wołanie / wskazanie po wykryciu, grane w biegu po łańcuchu
var _counter_window: float = 0.0
var _combo_left: int = 0
var _circle_side: float = 1.0
var _down_t: float = 0.0
var _down_key: StringName = &""
var _vulnerable_t: float = 0.0
var _last_hit_dir: Vector3 = Vector3.ZERO
var _last_hit_from: Vector3 = Vector3.INF
var _last_hit_bolt: bool = false
var _last_hit_heavy: bool = false
var _swing_key: StringName = &""
## Wynik bieżącego zamachu: &"" (chybienie, także unik celu), &"block", &"hit".
var _swing_outcome: StringName = &""
var _swing_clip: String = ""
var _leap_vel: Vector3 = Vector3.ZERO
var _leap_t: float = 0.0
var _dashing: bool = false
var _special_commit: bool = false
var _was_evading: bool = false
var _was_on_floor_ai: bool = true
var _squeeze: bool = false
var _stance: StringName = &""
var _style_idle: StringName = &""
var _style_walk: StringName = &""
var _style_run: StringName = &""
var _spotted_once: bool = false
var _alerted_by_ally: bool = false
## Źródło strachu z zastraszenia (PerkCombat.try_intimidate → frighten); null = cel walki.
var _fear_source: Node3D = null

## 24.12 (taktyka): pamięć działań (zakaz tej samej trójki dwa razy z rzędu), blok, zwodzenie, karanie chybień.
var memory: AiTacticMemory = AiTacticMemory.new()
var blocks_started: int = 0
var punishes_started: int = 0
var _press_t: float = 0.0
var _token_cd: float = 0.0
var _guard_t: float = 0.0
var _guard_cd: float = 0.0
var _bait_t: float = 0.0
var _bait_player_swung: bool = false
var _hits_at_watch: int = 0
var _last_attacker: Node = null
var telegraphs_started: int = 0

## Kara za cios i wycofanie (24.12, uwaga I1). withdrawing = false wyłącza wycofanie (testy pojedynczych zachowań).
var withdrawing: bool = true
var recoveries: int = 0
var withdrawals: int = 0
var last_recover_sec: float = 0.0
## Zapas ustępowania pola [m]; odnawia go własny atak.
var ground_left: float = 6.0
## &"step" (twarzą do gracza) albo &"run" (krótki bieg od gracza).
var withdraw_mode: StringName = &""
var _recover_t: float = 0.0
var _wd_t: float = 0.0
var _wd_run_t: float = 0.0
var _wd_pressed_t: float = 0.0
var _wd_dir: Vector3 = Vector3.ZERO
var _wd_pick_t: float = 0.0
var _wd_blocked_t: float = 0.0
var _wd_recent: float = 0.0
var _wd_after_hit: bool = false
## Trafienia pod rząd (przerwa krótsza niż streak_gap_sec): od streak_escape wyrywa się z serii gracza.
var _hit_streak: int = 0
var _since_hit: float = INF
var _stand_t: float = 0.0
var _since_strike: float = 0.0
var _flee_travel: float = 0.0

## Zmiana broni (bandyta: kusza ↔ miecz, sekcja weapon_switch). false wyłącza (testy pojedynczej broni).
var weapon_switching: bool = true
## &"" (brak), &"stow" (chowa starą), &"draw" (dobywa nową). W trakcie nie atakuje.
var switch_phase: StringName = &""
var weapon_switches: int = 0
var _switch_to: StringName = &""
var _switch_t: float = 0.0
var _mode_t: float = 0.0
var _mode_shots_base: int = 0
var _stowed_bolt_loaded: bool = true


static func config() -> Dictionary:
	if _cfg.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
		_cfg = parsed if parsed is Dictionary else {}
	return _cfg


static func cfg_f(key: String, fallback: float) -> float:
	return float(config().get(key, fallback))


## Podsekcja behaviour.<section> (pusta, gdy brak).
static func bcfg(section: String) -> Dictionary:
	return ((config().get("behaviour", {}) as Dictionary).get(section, {}) as Dictionary)


static func _bf(section: String, key: String, fallback: float) -> float:
	return float(bcfg(section).get(key, fallback))


func _br(section: String, key: String, lo: float, hi: float) -> float:
	var r: Variant = bcfg(section).get(key, [lo, hi])
	if r is Array and (r as Array).size() >= 2:
		return _rng.randf_range(float(r[0]), float(r[1]))
	return float(r)


## Zakres [lo, hi] z sekcji strojenia walki (data/combat_feel.json), losowany tym samym generatorem.
func _tr(section: String, key: String, lo: float, hi: float) -> float:
	var r: Variant = CombatTuning.section(section).get(key, [lo, hi])
	if r is Array and (r as Array).size() >= 2:
		return _rng.randf_range(float(r[0]), float(r[1]))
	return float(r)


## Koszt staminy akcji: suma stałych StaminaSystem z behaviour.costs[key] (bez nowych liczb).
static func action_cost(key: String) -> float:
	var names: Array = (bcfg("costs").get(key, ["COST_LIGHT_ATTACK"]) as Array)
	var table := {
		"COST_DODGE": StaminaSystem.COST_DODGE, "COST_CHARGE_ATTACK": StaminaSystem.COST_CHARGE_ATTACK,
		"COST_JUMP": StaminaSystem.COST_JUMP, "COST_LIGHT_ATTACK": StaminaSystem.COST_LIGHT_ATTACK,
		"COST_HEAVY_CHARGE_PER_SEC": StaminaSystem.COST_HEAVY_CHARGE_PER_SEC,
	}
	var total := 0.0
	for n in names:
		total += float(table.get(String(n), 0.0))
	return total


func _init() -> void:
	team_group = &"enemies"
	hostile_group = &"player"
	combat_input = ai
	use_world_sfx = false
	use_spatial_npc_footsteps = true
	_next_id += 1
	attacker_id = _next_id
	outgoing_damage_scale = cfg_f("damage_scale", 0.09)


func _ready() -> void:
	super._ready()
	_rng.seed = attacker_id * 7919
	_sense_timer = _rng.randf() * cfg_f("sense_interval", 0.2)
	_setup_appearance()
	_attach_hit_flash()
	if body_animator != null:
		body_animator.configure_behaviour(bcfg("animation"))
		EnemyFootwork.setup(body_animator, bcfg("footwork"))
		body_animator.behaviour_event.connect(_on_behaviour_event)
		body_animator.action_clip_finished.connect(_on_action_clip_finished)
		body_animator.behaviour_finished.connect(_on_behaviour_finished)
	telegraph = TelegraphAudio.new()
	telegraph.name = "Telegraf"
	add_child(telegraph)
	var wc := weapon_controller as MeleeWeaponController
	if wc != null:
		wc.hit_info.connect(_on_my_hit_landed)
		# Udany blok: chwila na zwykły, widoczny zamach w odpowiedzi (jak po uniku); bez automatycznych obrażeń.
		wc.block_resolved.connect(func(kind: StringName, _a: Node, _c: float) -> void:
			if kind in [&"block", &"perfect_block"]:
				_open_counter_window()
		)


func _compute_max_hp() -> float:
	return hp_override if hp_override > 0.0 else HpScaling.enemy_max_hp(enemy_level)


## Przygotowanie (także ponowne, z puli reżysera): pozycja, broń, poziom, pełne HP i czysty mózg.
func reset_for_spawn(pos: Vector3, yaw: float, weapon: StringName, level: int, seed_value: int, hp_override_value: float = 0.0) -> void:
	enemy_level = maxi(level, 1)
	hp_override = hp_override_value
	# 23.12: stamina przeciwnika wg poziomu jak u gracza (100 + 5 za poziom); revive() poniżej ją napełnia.
	stamina.set_modifiers(1.0, 1.0, 1.0, enemy_level)
	_rng.seed = seed_value
	if body_animator != null:
		body_animator.set_rng_seed(seed_value)
		body_animator.stop_ragdoll()
	global_position = pos
	rotation = Vector3(0.0, yaw, 0.0)
	revive()
	# revive() tworzy zwykłą lokomocję; przeciwnik dostaje ją z limitem prędkości klasy.
	locomotion = EnemyLocomotion.new()
	(locomotion as EnemyLocomotion).max_speed = max_run_speed(weapon)
	_post_return = false
	alertness.reset()
	if telegraph != null:
		telegraph.reset()
	if not is_in_group(team_group):
		add_to_group(team_group)
	collision_layer = 4
	collision_mask = 1 | 4
	ai.release_all()
	brain = Brain.IDLE
	target = null
	separation = Vector3.ZERO
	corpse_time = 0.0
	_since_seen = INF
	_stun = 0.0
	_attack_cd = _rng.randf_range(0.2, 0.6)
	_heavy_hold = 0.0
	_path = PackedVector3Array()
	_path_goal = Vector3.INF
	_stuck_time = 0.0
	_unstick_time = 0.0
	_aim_time = 0.0
	_aim_needed = _rng.randf_range(0.35, 0.7)
	_shot_clear = false
	_los_timer = 0.0
	_evade_cd = _rng.randf_range(0.5, 1.5)
	_evade_react = -1.0
	_evade_hold_move = 0.0
	_player_was_attacking = false
	_threat_age = INF
	locomotion.reset_velocity()
	weapon_id = weapon
	var wc := weapon_controller as MeleeWeaponController
	if wc != null:
		wc.combo_tracker.reset()
		wc.reload_time_scale = float((config().get("ranged", {}) as Dictionary).get("reload_scale", 1.25))
		if wc.equipped_weapon_id != weapon:
			wc.equip_weapon(weapon)
		else:
			wc.interrupt_attack()
		wc.refill_ranged()
	appearance.next_variant(weapon)
	switch_phase = &""
	weapon_switches = 0
	_mode_t = _switch_f("min_mode_sec", 3.0)  # pierwsza zmiana bez czekania
	_mode_shots_base = wc.shots_fired if wc != null else 0
	_stowed_bolt_loaded = true
	_reset_behaviour(pos, yaw)


## Najwyższa prędkość ruchu klasy [m/s]: mnożnik biegu gracza (W) z appearances.<strój>.speed_mult.
static func max_run_speed(weapon: StringName) -> float:
	var kind := EnemyAppearance.archetype_config(EnemyAppearance.archetype_for_weapon(weapon))
	return LocomotionState.RUN_SPEED * float(kind.get("speed_mult", 1.0))


## Czas biegu na ten sam dystans przy limicie klasy (szarża wolniejszych trwa dłużej).
func _run_time_scale() -> float:
	var l := locomotion as EnemyLocomotion
	return 1.0 if l == null else maxf(1.0, LocomotionState.RUN_SPEED / maxf(l.max_speed, 0.1))


## Gracz daleko od posterunku grupy (reżyser): porzuca pościg i wraca; HP bez zmian.
func return_to_post() -> void:
	if is_dead or brain == Brain.IDLE or brain == Brain.PATROL or brain == Brain.RETURN:
		return
	_release_combat()
	target = null
	awareness = 0.0
	_since_seen = INF
	_spotted_once = false
	_alerted_by_ally = false
	_post_return = true
	_post_return_hits = hits_taken
	_set_tactic(Tactic.APPROACH, 0.0)
	phase = &""
	_set_brain(Brain.RETURN)


## Drzemka od razu po pojawieniu się (obóz); budzi ją hałas, trafienie albo wezwanie sojusznika.
func fall_asleep() -> void:
	if is_dead or brain != Brain.IDLE:
		return
	dozing = true
	_doze_t = _br("idle", "doze_sec", 7.0, 16.0) * 4.0
	_act(&"idle_doze", CharacterAnimator.P_IDLE, _doze_t, {"loop": true})


## Czysty stan systemu zachowań: charakter z ziarna, trasa patrolu wokół miejsca pojawienia się.
func _reset_behaviour(pos: Vector3, yaw: float) -> void:
	personality.roll(_rng, bcfg("personality"))
	poise.reset()
	awareness = 0.0
	stimulus_pos = pos
	home_pos = pos
	home_yaw = yaw
	phase = &""
	_phase_t = 0.0
	_phase_total = 0.0
	tactic = Tactic.APPROACH
	_tactic_t = 0.0
	_search_spots.clear()
	behaviour_history.clear()
	action_counts.clear()
	dozing = false
	hyper_armor = false
	last_reaction = &""
	_fidget_t = _br("idle", "fidget_sec", 4.0, 9.0) * _rng.randf_range(0.3, 1.0)
	_last_fidget = &""
	_greet_cd = _br("idle", "greet_cooldown_sec", 25.0, 50.0) * _rng.randf_range(0.2, 0.6)
	_greet_reply = -1.0
	_greet_partner = null
	_turn_cd = 0.0
	_jump_cd = _br("tactics", "jump_cooldown_sec", 5.0, 9.0) * 0.4
	_charge_cd = _br("tactics", "charge_cooldown_sec", 7.0, 12.0) * 0.3
	_special_cd = _br("tactics", "special_cooldown_sec", 10.0, 18.0) * 0.5
	_taunt_cd = _br("tactics", "taunt_cooldown_sec", 7.0, 14.0) * 0.4
	_kick_cd = 0.0
	_counter_window = 0.0
	_combo_left = 0
	_circle_side = -1.0 if _rng.randf() < 0.5 else 1.0
	_down_t = 0.0
	_vulnerable_t = 0.0
	_cover_t = 0.0
	_cover_cd = 0.0
	memory.reset()
	_press_t = 0.0
	_token_cd = 0.0
	_guard_t = 0.0
	_guard_cd = 1.0
	_bait_t = 0.0
	_bait_player_swung = false
	_last_attacker = null
	blocks_started = 0
	punishes_started = 0
	telegraphs_started = 0
	_spot_gesture = &""
	recoveries = 0
	withdrawals = 0
	last_recover_sec = 0.0
	ground_left = _kind_f("ground", 6.0)
	withdraw_mode = &""
	_recover_t = 0.0
	_wd_recent = 0.0
	_wd_after_hit = false
	_hit_streak = 0
	_since_hit = INF
	_stand_t = 0.0
	_since_strike = 0.0
	_flee_travel = 0.0
	_last_hit_dir = Vector3.ZERO
	_last_hit_from = Vector3.INF
	_swing_key = &""
	_swing_outcome = &""
	_swing_clip = ""
	_leap_vel = Vector3.ZERO
	_leap_t = 0.0
	_special_commit = false
	_was_evading = false
	_was_on_floor_ai = true
	_squeeze = false
	_stance = &""
	_spotted_once = false
	_alerted_by_ally = false
	_fear_source = null
	is_boss = false  # pula reżysera: flaga ustawiana po spawn_at
	root_motion_velocity = Vector3.ZERO
	patrol_points = PackedVector3Array()
	patrol_index = 0
	if weapon_id != WeaponDatabase.CROSSBOW or _rng.randf() < 0.5:
		if _rng.randf() < _bf("patrol", "patrol_chance", 0.55):
			_build_patrol_route()
	if not patrol_points.is_empty():
		_set_brain(Brain.PATROL)
		phase = &"pause"
		_phase_t = _rng.randf_range(0.5, 2.0)


## Trasa patrolu: 3–5 punktów na pierścieniu wokół miejsca pojawienia się (kolejność po kącie, z rozrzutem).
func _build_patrol_route() -> void:
	var n := _rng.randi_range(int((bcfg("patrol").get("points", [3, 5]) as Array)[0]), int((bcfg("patrol").get("points", [3, 5]) as Array)[1]))
	var a0 := _rng.randf() * TAU
	for i in n:
		var ang := a0 + TAU * float(i) / float(n) + _rng.randf_range(-0.35, 0.35)
		var r := _br("patrol", "radius", 5.0, 13.0)
		var p := home_pos + Vector3(cos(ang) * r, 0.0, sin(ang) * r)
		if director != null and director.height_fn.is_valid():
			p.y = float(director.height_fn.call(p.x, p.z))
		patrol_points.append(p)
	patrol_index = 0


## Agresja efektywna 0..1: charakter (losowany) i poziom przeciwnika 5–10 (wyższy = śmielszy), wściekłość
## podnosi, strach obniża. Steruje przerwami między atakami, długością combo i wyborem natarcia.
func aggression_level() -> float:
	var lvl_k := clampf(float(enemy_level - 5) / 5.0, 0.0, 1.0)
	var a := personality.aggression * 0.65 + lvl_k * 0.35
	if personality.is_enraged():
		a += 0.25
	if personality.is_afraid():
		a -= 0.3
	return clampf(a, 0.05, 1.0)


## Zapis działania w pamięci taktycznej (dla działań nieprzechodzących przez memory.pick).
func _remember(key: StringName) -> void:
	memory.record(key)


# --- zmiana broni (bandyta) ------------------------------------------------------------------------

static func _switch_f(key: String, fallback: float) -> float:
	return float((config().get("weapon_switch", {}) as Dictionary).get(key, fallback))


## Para broni stroju ({"ranged", "melee"}), gdy obecna broń do niej należy; inaczej pusta.
func weapon_pair() -> Dictionary:
	var pair: Dictionary = EnemyAppearance.archetype_config(EnemyAppearance.archetype_for_weapon(weapon_id)).get("alternates", {})
	return pair if String(weapon_id) in pair.values() else {}


## Czy w tej klatce zacząć zmianę broni; zwraca broń docelową albo &"".
func _wanted_weapon(wc: MeleeWeaponController) -> StringName:
	var pair := weapon_pair()
	if pair.is_empty() or brain != Brain.CHASE or _mode_t < _switch_f("min_mode_sec", 3.0):
		return &""
	if target == null or not is_instance_valid(target) or target.is_dead or _since_seen >= 0.35:
		return &""
	if wc.is_swinging() or wc._fire_recover > 0.0 or locomotion.is_evading() or not is_on_floor():
		return &""
	if tactic in [Tactic.SPOT, Tactic.FLEE, Tactic.WINDUP_CHARGE, Tactic.CHARGE_RUN, Tactic.WINDUP_SPECIAL]:
		return &""
	if body_animator != null and body_animator.current_priority > CharacterAnimator.P_TACTICAL:
		return &""
	var dist := Vector2(target.global_position.x - global_position.x, target.global_position.z - global_position.z).length()
	var far := _switch_f("to_ranged_dist", 9.0)
	if _wd_recent > 0.0 and not wc.is_ranged_equipped():
		far = _switch_f("to_ranged_dist_withdraw", 6.5)  # po wycofaniu się poza zasięg sięga po kuszę wcześniej
	if wc.is_ranged_equipped():
		var spent := wc.shots_fired - _mode_shots_base >= int(_switch_f("bolts_before_melee", 4.0))
		var risky := not wc.bolt_loaded and dist < _switch_f("reload_risk_dist", 7.0)
		if dist < _switch_f("to_melee_dist", 5.0) or risky or (spent and dist < far):
			return StringName(pair["melee"])
	elif dist > far and has_line_of_sight(target):
		return StringName(pair["ranged"])
	return &""


## Zwraca true, gdy trwa zmiana broni (mózg nie atakuje ani nie unika).
func _tick_weapon_switch(delta: float, wc: MeleeWeaponController) -> bool:
	if wc == null:
		return false
	_mode_t += delta
	if switch_phase == &"":
		if not weapon_switching:
			return false
		var want := _wanted_weapon(wc)
		if want == &"":
			return false
		_begin_weapon_switch(wc, want)
	_switch_t -= delta
	ai.release(&"attack_heavy")
	ai.release(&"blok")
	# W trakcie zmiany: twarzą do celu; przed kuszą odchodzi do tyłu, przed mieczem rusza powoli naprzód.
	ai.move = Vector2.ZERO
	if target != null and is_instance_valid(target):
		var to := target.global_position - global_position
		to.y = 0.0
		var dist := to.length()
		if dist > 0.01:
			_turn_toward(to, delta)
			var dir := to / dist
			if WeaponDatabase.is_ranged(_switch_to):
				_move_facing(-dir, _kind_f("strafe_speed", 1.7))
			elif dist > 2.0:
				_set_move_speed(dir, _bf("tactics", "cautious_speed", 1.3))
	if _switch_t <= 0.0:
		if switch_phase == &"stow":
			_draw_switched_weapon(wc)
		else:
			_finish_weapon_switch()
	return true


func _begin_weapon_switch(wc: MeleeWeaponController, to_weapon: StringName) -> void:
	if wc.is_ranged_equipped():
		_stowed_bolt_loaded = wc.bolt_loaded
	wc.interrupt_attack()
	ai.release_all()
	_heavy_hold = 0.0
	_aim_time = 0.0
	_combo_left = 0
	_counter_window = 0.0
	hyper_armor = false
	if tactic != Tactic.APPROACH:
		_set_tactic(Tactic.APPROACH, 0.0)
	_switch_to = to_weapon
	switch_phase = &"stow"
	_switch_t = _switch_f("stow_sec", 0.45)
	_log(&"switch_to_ranged" if WeaponDatabase.is_ranged(to_weapon) else &"switch_to_melee")
	_play_switch_clip(&"holster", weapon_id, _switch_t)


## Broń w dłoni zmienia się zwykłą drogą (equip_weapon): obrażenia, klipy ataków, blok i postawa idą za nią.
func _draw_switched_weapon(wc: MeleeWeaponController) -> void:
	weapon_id = _switch_to
	wc.equip_weapon(_switch_to)
	wc.combo_tracker.reset()
	if wc.is_ranged_equipped():
		wc.set_bolt_state(_stowed_bolt_loaded)
	_mode_shots_base = wc.shots_fired
	_mode_t = 0.0
	switch_phase = &"draw"
	_switch_t = _switch_f("draw_sec", 0.45)
	_play_switch_clip(&"draw", weapon_id, _switch_t)


func _finish_weapon_switch() -> void:
	switch_phase = &""
	weapon_switches += 1
	_attack_cd = maxf(_attack_cd, 0.15)


## Trafienie przerywa zmianę: przed dobyciem zostaje stara broń (ponowna próba po abort_retry_sec),
## po dobyciu nowa jest już w ręku.
func _interrupt_weapon_switch() -> void:
	if switch_phase == &"draw":
		_finish_weapon_switch()
	elif switch_phase == &"stow":
		switch_phase = &""
		_mode_t = _switch_f("min_mode_sec", 3.0) - _switch_f("abort_retry_sec", 1.0)
		_log(&"switch_interrupted")


func _play_switch_clip(key: StringName, weapon: StringName, seconds: float) -> void:
	if body_animator == null:
		return
	var clip := body_animator.resolve_behaviour_clip(key, weapon)
	if not clip.is_empty():
		body_animator.play_timed_action_clip(clip, seconds, CharacterAnimator.P_TACTICAL)


func get_attack_range() -> float:
	var weapons: Dictionary = config().get("weapons", {})
	return float((weapons.get(String(weapon_id), {}) as Dictionary).get("range", 1.9))


func is_engaged() -> bool:
	return brain == Brain.CHASE and tactic != Tactic.FLEE


## Spokojny (warta, patrol, powrót): reżyser może go uśpić z dala od gracza i użyć do presji.
func is_calm() -> bool:
	return brain == Brain.IDLE or brain == Brain.PATROL or brain == Brain.RETURN


## Uśpienie LOD reżysera: warta i patrol; wracający najpierw dochodzi na miejsce (inaczej zastygłby w drodze).
func can_sleep() -> bool:
	return (brain == Brain.IDLE or brain == Brain.PATROL) and not alertness.is_watching()


## Trzyma „żeton” ataku (natarcie w zwarciu) — reżyser ogranicza ich liczbę na cel.
func holds_attack_slot() -> bool:
	if brain != Brain.CHASE:
		return false
	# Trwający zamach (także skok czy cios z obrotu zaczęty poza natarciem) też zajmuje miejsce.
	var wc := weapon_controller as MeleeWeaponController
	return tactic == Tactic.PRESS or tactic == Tactic.CHARGE_RUN or tactic == Tactic.WINDUP_SPECIAL or (wc != null and wc.is_swinging())


## Wejście w natarcie tylko z żetonem: bez wolnego żetonu wróg krąży (limit max_attackers jest twardy).
func _enter_press() -> void:
	if holds_attack_slot() or director == null or (_token_cd <= 0.0 and director.request_attack_slot(self)):
		_set_tactic(Tactic.PRESS, 0.0)
	else:
		_set_tactic(Tactic.CIRCLE, _circle_time())


## Podpowiedź reżysera (presja): idź tam, gdzie ostatnio był gracz.
func alert_to(pos: Vector3) -> void:
	if is_dead or brain == Brain.CHASE or alertness.is_watching():
		return
	last_known_pos = pos
	stimulus_pos = pos
	_wake_up()
	_begin_search(false)
	_search_wait = _rng.randf_range(2.0, 4.0)


## Wezwanie sojusznika (reżyser): podejrzenie z wysoką świadomością w stronę wzywającego lub celu.
func on_ally_call(pos: Vector3, caller: Node3D) -> void:
	if is_dead or brain == Brain.CHASE:
		return
	_wake_up()
	_alerted_by_ally = true
	awareness = maxf(awareness, _bf("spot", "ally_alert_awareness", 0.85))
	if caller != null and body_animator != null:
		body_animator.set_look_target(caller.global_position + Vector3(0.0, 1.5, 0.0), 1.0)
	_begin_investigate(pos, true)


## Sojusznik zginął w pobliżu: wściekłość albo strach (charakter), spokojni — alarm.
func on_ally_died(ally: Node3D) -> void:
	if is_dead or ally == self:
		return
	var res := personality.on_ally_died(bcfg("condition"), _rng)
	_wake_up()
	if res == &"rage":
		_log(&"rage_roar")
		if body_animator != null and not body_animator.is_playing_action_clip():
			body_animator.play_behaviour(&"rage_roar", CharacterAnimator.P_TACTICAL, weapon_id)
	elif res == &"fear":
		_log(&"fear_cower")
		if body_animator != null and not body_animator.is_playing_action_clip():
			body_animator.play_behaviour(&"fear_cower", CharacterAnimator.P_TACTICAL, weapon_id)
	if brain != Brain.CHASE and ally != null:
		awareness = maxf(awareness, 0.7)
		_begin_investigate(ally.global_position, true)


## Hak zdolności gracza (PerkCombat.try_intimidate, Aparycja C): przeciwnik ucieka od `source` przez
## `duration` s (taktyka FLEE: z bliska cofa się twarzą, dalej odwraca się i biegnie). false: martwy, boss
## albo już ucieka. Odporność silniejszych sprawdza PerkCombat.is_strong (TODO(blocker: B35)).
func frighten(source: Node, duration: float) -> bool:
	if is_dead or is_boss or duration <= 0.0:
		return false
	if brain == Brain.CHASE and tactic == Tactic.FLEE and personality.is_afraid():
		return false
	_wake_up()
	personality.fear_time = maxf(personality.fear_time, duration)
	personality.rage_time = 0.0
	_fear_source = source as Node3D
	if source is PlayerController and not (source as PlayerController).is_dead:
		target = source as PlayerController
		last_known_pos = target.global_position
		_since_seen = 0.0
		_spotted_once = true
		awareness = 1.0
	_release_combat()
	var wc := weapon_controller as MeleeWeaponController
	if wc != null and not wc.is_ranged_equipped():
		wc.interrupt_attack()
	_set_brain(Brain.CHASE)
	_set_tactic(Tactic.FLEE, duration)
	_log(&"frightened")
	if body_animator != null and body_animator.current_priority <= CharacterAnimator.P_ATTACK:
		body_animator.play_overlay(&"fear_cower", weapon_id)
	return true


## Stan osłabienia (dla PerkCombat.is_debuffed): strach, ogłuszenie, powalenie, chwiejne wstawanie, chybiony cios.
func is_debuffed() -> bool:
	return not is_dead and (personality.is_afraid() or _down_t > 0.0 or _stun > 0.0 or _vulnerable_t > 0.0)


## Uśpienie przez reżysera (daleko od gracza): postawa spoczynkowa zamiast zamrożonego kroku.
func enter_dormant() -> void:
	ai.release_all()
	root_motion_velocity = Vector3.ZERO
	locomotion.reset_velocity()
	velocity = Vector3.ZERO
	if body_animator != null:
		body_animator.cancel_action_clip()
		body_animator.stop_overlay(0.0)
		body_animator.set_locomotion_speed(0.0)
		body_animator.play_locomotion(&"idle")


func _physics_process(delta: float) -> void:
	ai.begin_frame()
	if _flash_time > 0.0:
		_flash_time = maxf(0.0, _flash_time - delta)
		_set_flash(_flash_time / HIT_FLASH_DURATION)
	if is_dead:
		corpse_time += delta
		root_motion_velocity = Vector3.ZERO
		super._physics_process(delta)
		return
	_style_idle = &""
	_style_walk = &""
	_style_run = &""
	if locomotion is EnemyLocomotion:
		(locomotion as EnemyLocomotion).move_cap = INF
	_think(delta)
	_apply_condition_styles()
	_update_root_motion(delta)
	if body_animator != null:
		body_animator.set_locomotion_style(_style_idle, _style_walk, _style_run, weapon_id)
		var rv := get_real_velocity()
		body_animator.set_locomotion_speed(Vector2(rv.x, rv.z).length())
	super._physics_process(delta)
	_after_move(delta)


# --- mózg -------------------------------------------------------------------------------------

func _think(delta: float) -> void:
	_since_seen += delta
	_repath -= delta
	var wc := weapon_controller as MeleeWeaponController
	var busy := wc != null and wc.is_busy_attacking()
	if not busy:
		_attack_cd -= delta
	_tick_timers(delta)
	personality.update(delta, stamina.current / maxf(stamina.max_stamina, 1.0), current_hp / maxf(max_hp, 1.0), bcfg("condition"))
	poise.update(delta, bcfg("poise"))

	if _tick_reaction(delta):
		return

	_sense_timer -= delta
	if _sense_timer <= 0.0:
		_sense_timer = cfg_f("sense_interval", 0.2)
		_sense()

	if alertness.tick(self, delta):
		return

	if _tick_recover(delta):
		return

	if _tick_weapon_switch(delta, wc):
		return

	if brain == Brain.CHASE and _tick_evasion(delta, wc, busy):
		return
	match brain:
		Brain.CHASE:
			_chase(delta, wc, busy)
		Brain.SEARCH:
			_search(delta)
		Brain.PATROL:
			_patrol(delta)
		Brain.INVESTIGATE:
			_investigate(delta)
		Brain.RETURN:
			_return_home(delta)
		_:
			_idle(delta)
	# Unik zaczęty w tej klatce: kierunek uniku ma pierwszeństwo przed sterowaniem stanu .
	if _evade_hold_move > 0.0:
		ai.move = _evade_plan_move

	if _heavy_hold > 0.0:
		_heavy_hold -= delta
		if _heavy_hold <= 0.0:
			ai.release(&"attack_heavy")


func _tick_timers(delta: float) -> void:
	_token_cd -= delta
	_guard_cd -= delta
	_turn_cd -= delta
	_jump_cd -= delta
	_charge_cd -= delta
	_special_cd -= delta
	_taunt_cd -= delta
	_kick_cd -= delta
	_cover_cd -= delta
	_greet_cd -= delta
	_counter_window = maxf(0.0, _counter_window - delta)
	_vulnerable_t = maxf(0.0, _vulnerable_t - delta)
	_stand_t = maxf(0.0, _stand_t - delta)
	_wd_recent = maxf(0.0, _wd_recent - delta)
	_since_strike += delta
	_since_hit += delta
	_tick_ground(delta)
	if _greet_reply >= 0.0:
		_greet_reply -= delta
		if _greet_reply < 0.0 and _greet_partner != null and is_instance_valid(_greet_partner) and is_calm():
			_face_point(_greet_partner.global_position, 1.0, false)
			_act(&"greet", CharacterAnimator.P_IDLE, 1.2)
			if body_animator != null:
				body_animator.set_look_target(_greet_partner.global_position + Vector3(0.0, 1.5, 0.0), 1.0)


func _find_player() -> PlayerController:
	if target != null and is_instance_valid(target):
		return target
	if not is_inside_tree():
		return null
	for n in get_tree().get_nodes_in_group(hostile_group):
		if n is PlayerController and n != self:
			return n as PlayerController
	return null


## Hałas gracza (mnożnik promienia słuchu): bieg, cios, unik, skok głośniej, bezruch cicho.
func _noise_level(p: PlayerController) -> float:
	var hn: Dictionary = bcfg("perception").get("hearing_noise", {})
	var lvl := 0.0
	match p.locomotion.state:
		LocomotionState.State.WALK:
			lvl = float(hn.get("walk", 0.6))
		LocomotionState.State.RUN:
			lvl = float(hn.get("run", 1.6))
		LocomotionState.State.JUMP, LocomotionState.State.FALL:
			lvl = float(hn.get("jump", 1.1))
		LocomotionState.State.DODGE:
			lvl = float(hn.get("evade", 1.2))
		_:
			lvl = float(hn.get("idle", 0.0))
	var pwc := p.weapon_controller as MeleeWeaponController
	if pwc != null and (pwc.is_swinging() or pwc.shots_fired > 0 and pwc._fire_recover > 0.0):
		lvl = maxf(lvl, float(hn.get("attack", 1.3)))
	return lvl


func _sense() -> void:
	var p := _find_player()
	if p == null or p.is_dead:
		if brain == Brain.CHASE:
			_lose_contact()
		target = null
		return
	if alertness.is_watching():
		return
	var d := global_position.distance_to(p.global_position)
	if brain == Brain.CHASE:
		var radius := cfg_f("leash_radius", 90.0)
		var seen := d <= cfg_f("hearing_radius", 10.0) or (d <= radius and has_line_of_sight(p))
		if seen:
			target = p
			last_known_pos = p.global_position
			_last_seen_vel = p.get_real_velocity()
			_since_seen = 0.0
			if personality.check_low_hp_fear(current_hp / maxf(max_hp, 1.0), bcfg("condition"), _rng):
				_set_tactic(Tactic.FLEE, personality.fear_time)
		elif _since_seen > cfg_f("lost_contact_sec", 0.6) and not (tactic == Tactic.FLEE and personality.is_afraid()):
			_lose_contact()  # uciekający w strachu nie zaczyna szukać (biegłby do gracza)
		return
	if _post_return:
		if brain == Brain.RETURN and hits_taken == _post_return_hits and d > cfg_f("hearing_radius", 10.0):
			return
		_post_return = false
	_perceive(p, d, cfg_f("sense_interval", 0.2))


## Percepcja w spokoju i podczas szukania: świadomość narasta od wzroku (pole widzenia, czas zależny od
## odległości), obecności z bliska (słuch/węch, przez przeszkody) i hałasu gracza; bez bodźca opada.
func _perceive(p: PlayerController, d: float, dt: float) -> void:
	var pc := bcfg("perception")
	var detect := cfg_f("detect_radius", 38.0)
	var hearing := cfg_f("hearing_radius", 10.0)
	var to_p := p.global_position - global_position
	to_p.y = 0.0
	var fwd := -global_transform.basis.z
	var in_fov := to_p.length() < 0.01 or fwd.dot(to_p.normalized()) >= cos(deg_to_rad(float(pc.get("fov_deg", 150.0)) * 0.5))
	var stim := 0.0
	if d <= detect and in_fov and has_line_of_sight(p):
		if d <= float(pc.get("instant_spot_radius", 5.0)):
			stim = 2.0
		else:
			var t_spot := lerpf(float(pc.get("spot_time_near", 0.15)), float(pc.get("spot_time_far", 1.25)), clampf(d / detect, 0.0, 1.0))
			stim += dt / maxf(t_spot, 0.05)
	if d <= hearing:
		stim += float(pc.get("presence_rate", 2.6)) * dt * (1.0 - 0.6 * d / hearing)
	var heard_r := hearing * _noise_level(p)
	if heard_r > 0.1 and d <= heard_r:
		stim += float(pc.get("hearing_rate", 1.4)) * dt * (1.0 - 0.5 * d / heard_r)
	if dozing:
		stim *= float(pc.get("doze_factor", 0.35))
	if brain == Brain.SEARCH or brain == Brain.INVESTIGATE:
		stim *= 1.5  # czujny: szuka celowo
	if stim > 0.0:
		awareness = minf(awareness + stim, 1.2)
		stimulus_pos = p.global_position
	else:
		awareness = maxf(0.0, awareness - float(pc.get("decay_per_sec", 0.22)) * dt)
	if awareness >= 1.0:
		_on_spotted(p)
	elif stim > 0.0 and dozing:
		_wake_up(true)
	elif awareness >= float(pc.get("suspicious", 0.28)) and is_calm() and not alertness.holds_ground(self, p, d, in_fov):
		_begin_investigate(stimulus_pos)
	elif brain == Brain.INVESTIGATE and stim > 0.0:
		# Kolejny bodziec w trakcie sprawdzania: cel oględzin przesuwa się za nim.
		stimulus_pos = p.global_position


func _lose_contact() -> void:
	_release_combat()
	_begin_search(true)
	var w: Array = config().get("search_wait_sec", [2.0, 4.0])
	_search_wait = _rng.randf_range(float(w[0]), float(w[1]))


func _release_combat() -> void:
	ai.release(&"attack_heavy")
	ai.release(&"blok")
	_heavy_hold = 0.0
	hyper_armor = false
	_special_commit = false
	if body_animator != null:
		body_animator.clear_chain()


## Widoczność: promień od oczu do głowy gracza po warstwie świata (1). Inni przeciwnicy (warstwa 3) nie zasłaniają.
func has_line_of_sight(p: Node3D) -> bool:
	if not is_inside_tree():
		return false
	var from := global_position + Vector3(0.0, EYE_HEIGHT, 0.0)
	var to := p.global_position + Vector3(0.0, 1.4, 0.0)
	var q := PhysicsRayQueryParameters3D.create(from, to, 1, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return hit.is_empty() or hit.get("collider") == p


## Wykrycie: wzdrygnięcie i zwrot (spot_enemy), wezwanie sojuszników, wejście w postawę (combat_enter).
## Z bliska albo po trafieniu bez łańcucha (natychmiastowa reakcja), po zgubieniu — „mam cię” (resume_chase).
func _on_spotted(p: PlayerController) -> void:
	if not alertness.on_spotted(self, p):
		return
	var was := brain
	target = p
	last_known_pos = p.global_position
	_last_seen_vel = p.get_real_velocity()
	_since_seen = 0.0
	awareness = 1.0
	_wake_up()
	_set_brain(Brain.CHASE)
	personality.level_edge = enemy_level - p.hero_level
	var d := global_position.distance_to(p.global_position)
	var sc := bcfg("spot")
	if was == Brain.SEARCH and _spotted_once:
		var dur := _act(&"resume_chase", CharacterAnimator.P_TACTICAL, 0.25)
		_set_tactic(Tactic.SPOT, minf(dur, 0.45))
		return
	_spotted_once = true
	if d < 3.5:
		_overlay_or_none(&"combat_enter")
		_set_tactic(Tactic.APPROACH, 0.0)
		return
	var chain: Array = []
	var total := _br("spot", "reaction_sec", 0.22, 0.4)
	_log(&"spot_enemy")
	chain.append({"key": "spot_enemy", "priority": CharacterAnimator.P_TACTICAL, "weapon": weapon_id})
	if director != null and d > 8.0 and _rng.randf() < float(sc.get("call_chance", 0.7)):
		if director.alert_allies(self, p.global_position, float(sc.get("call_radius", 30.0))) > 0:
			var k := &"point" if _rng.randf() < float(sc.get("point_chance", 0.4)) else &"call_allies"
			_log(k)
			# Gest tułowia (wołanie, wskazanie) w biegu po wykryciu; pełnego klipu — w miejscu, w łańcuchu.
			if body_animator != null and body_animator.has_overlay(k, weapon_id):
				_spot_gesture = k
			else:
				chain.append({"key": String(k), "priority": CharacterAnimator.P_TACTICAL, "weapon": weapon_id})
	if _rng.randf() < float(sc.get("combat_enter_chance", 0.75)):
		var k2 := &"draw" if _rng.randf() < float(sc.get("draw_chance", 0.25)) and body_animator != null and body_animator.has_behaviour(&"draw", weapon_id) else &"combat_enter"
		_log(k2)
		chain.append({"key": String(k2), "priority": CharacterAnimator.P_TACTICAL, "weapon": weapon_id})
	var played := body_animator.play_chain(chain) if body_animator != null else 0.0
	if played > 0.0:
		# Pierwsze ogniwo gra w miejscu; reszta łańcucha nakłada się na początek podejścia.
		total = maxf(total, minf(played, 0.9))
	_set_tactic(Tactic.SPOT, total)


# --- pomocnicze: zachowania, styl, patrzenie ---------------------------------------------------------

func _log(key: StringName) -> void:
	behaviour_history.append(key)
	if behaviour_history.size() > HISTORY_MAX:
		behaviour_history.remove_at(0)
	action_counts[key] = int(action_counts.get(key, 0)) + 1
	behaviour_started.emit(key)


## Zachowanie z klipem (gdy jest) — zwraca czas trwania klipu albo fallback_sec (logika działa bez klipu).
func _act(key: StringName, priority: int, fallback_sec: float, opts: Dictionary = {}) -> float:
	_log(key)
	var d := body_animator.play_behaviour(key, priority, weapon_id, opts) if body_animator != null else 0.0
	return d if d > 0.0 else fallback_sec


## Gest na tułowiu, gdy jest klip upper_body_only; inaczej nic (np. combat_enter z bliska w biegu).
func _overlay_or_none(key: StringName) -> float:
	_log(key)
	return body_animator.play_overlay(key, weapon_id) if body_animator != null else 0.0


func _set_tactic(t: Tactic, duration: float) -> void:
	if t != Tactic.PRESS:
		_press_t = 0.0
	if t != tactic and t in MEMORY_TACTICS:
		memory.record(StringName(String(Tactic.keys()[t]).to_lower()))
	tactic = t
	_tactic_t = duration


func _set_phase(ph: StringName, duration: float) -> void:
	phase = ph
	_phase_t = duration


func _wake_up(startled: bool = false) -> void:
	if not dozing:
		return
	dozing = false
	_doze_t = 0.0
	if body_animator != null:
		body_animator.cancel_action_clip()
	if startled:
		_act(&"idle_doze_wake", CharacterAnimator.P_TACTICAL, 0.7)


## Obrót w stronę punktu; w miejscu, przy dużym kącie, klip obrotu (turn_left / turn_right).
func _face_point(p: Vector3, delta: float, allow_turn_clip: bool = true) -> void:
	var dir := p - global_position
	dir.y = 0.0
	if dir.length_squared() < 0.0001:
		return
	if allow_turn_clip and _turn_cd <= 0.0 and body_animator != null and not body_animator.is_playing_action_clip():
		var yaw := atan2(-dir.x, -dir.z)
		var diff := wrapf(yaw - rotation.y, -PI, PI)
		if absf(diff) > deg_to_rad(_bf("patrol", "turn_in_place_deg", 55.0)) and Vector2(velocity.x, velocity.z).length() < 0.4:
			_turn_cd = 1.0
			_act(&"turn_left" if diff > 0.0 else &"turn_right", CharacterAnimator.P_TACTICAL, 0.0)
	_turn_toward(dir, delta)


func _look_at_point(p: Vector3, weight: float = 1.0) -> void:
	if body_animator != null:
		body_animator.set_look_target(p, weight)


func _target_head() -> Vector3:
	return target.global_position + Vector3(0.0, 1.55, 0.0) if target != null and is_instance_valid(target) else last_known_pos + Vector3(0.0, 1.5, 0.0)


## Styl pętli z kondycji (zmęczenie, ból, strach) — nadpisuje styl stanu tylko dla chodu/postoju.
func _apply_condition_styles(walking_hint: int = -1) -> void:
	var walking_slow := ai.move.length() > 0.05 and ai.move.length() < 0.65
	if walking_hint >= 0:
		walking_slow = walking_hint == 1
	if personality.fatigued:
		if _style_idle in [&"", &"idle_calm", &"stance_aggressive", &"stance_defensive", &"wait_ready"]:
			_style_idle = &"tired_idle" if brain == Brain.CHASE else &"idle_heavy_breath"
		if walking_slow and (_style_walk == &"" or _style_walk == &"walk_patrol" or _style_walk == &"walk_cautious"):
			_style_walk = &"tired_walk"
	elif personality.in_pain and walking_slow and (_style_walk == &"" or _style_walk == &"walk_patrol"):
		_style_walk = &"pain_walk"
	if _squeeze and walking_slow and brain != Brain.CHASE:
		_style_walk = &"squeeze"


## Kierunek w świecie i prędkość [m/s] → wektor ruchu w osiach postaci (chód < 2,08 m/s, dalej bieg).
## Z klipem stylu chodu prędkość dociągana do zakresu, w którym tempo klipu nadąża (stopy bez poślizgu).
func _set_move_speed(dir: Vector3, speed: float) -> void:
	if speed < LocomotionState.WALK_SPEED * 0.65:
		_apply_condition_styles(1)
	if body_animator != null and _style_walk != &"" and speed < LocomotionState.WALK_SPEED * 0.65:
		body_animator.set_locomotion_style(_style_idle, _style_walk, _style_run, weapon_id)
		var nominal := body_animator.get_gait_nominal_speed(&"walk")
		var lim: Array = bcfg("animation").get("gait_scale_limits", [0.55, 1.6])
		speed = clampf(speed, nominal * maxf(float(lim[0]), 0.8), nominal * minf(float(lim[1]), 1.3))
	var d := Vector3(dir.x, 0.0, dir.z)
	if d.length_squared() < 0.0001 or speed <= 0.01:
		ai.move = Vector2.ZERO
		return
	d = d.normalized()
	var mag := speed / LocomotionState.WALK_SPEED
	if mag >= 0.65:
		mag = clampf(speed / LocomotionState.RUN_SPEED, 0.65, 1.0)
	_set_move_world(d * mag)


# --- spokój: warta, patrol, podejrzenie, szukanie, powrót ------------------------------------------

func _idle(delta: float) -> void:
	ai.move = Vector2.ZERO
	_style_idle = &"idle_calm"
	var to_home := home_pos - global_position
	to_home.y = 0.0
	if to_home.length() > 1.5 and not dozing:
		# Zepchnięty z warty (odrzut, rozpychanie): wraca na miejsce.
		_set_brain(Brain.RETURN)
		return
	if not dozing and absf(wrapf(home_yaw - rotation.y, -PI, PI)) > 0.3 and _greet_partner == null:
		_face_point(global_position + Vector3(-sin(home_yaw), 0.0, -cos(home_yaw)), delta)
	if body_animator != null and _greet_partner == null:
		body_animator.clear_look_target()
	_tick_idle_life(delta, false)


## Życie w bezczynności: co kilka sekund wariant (ważony, bez powtórki poprzedniego, zależny od charakteru),
## w marszu tylko gesty na tułowiu; drzemka (budzi hałas), powitanie sojusznika w pobliżu.
func _tick_idle_life(delta: float, moving: bool) -> void:
	if dozing:
		_doze_t -= delta
		ai.move = Vector2.ZERO
		if _doze_t <= 0.0:
			_wake_up(false)
			_act(&"idle_stretch", CharacterAnimator.P_IDLE, 1.0)
		return
	_fidget_t -= delta
	if _fidget_t > 0.0 or (body_animator != null and body_animator.is_playing_action_clip()):
		return
	_fidget_t = _br("idle", "fidget_sec", 4.0, 9.0)
	var ic := bcfg("idle")
	if not moving and brain == Brain.IDLE and _greet_cd <= 0.0 and director != null and _rng.randf() < float(ic.get("greet_chance", 0.35)):
		var ally := director.find_idle_ally(self, float(ic.get("greet_radius", 6.0)))
		if ally != null:
			_greet_cd = _br("idle", "greet_cooldown_sec", 25.0, 50.0)
			_greet_partner = ally
			_face_point(ally.global_position, 1.0, false)
			_look_at_point(ally.global_position + Vector3(0.0, 1.5, 0.0))
			_act(&"greet", CharacterAnimator.P_IDLE, 1.2)
			ally.receive_greet(self)
			return
	_greet_partner = null
	if not moving and brain == Brain.IDLE and personality.nervousness < 0.6 and _rng.randf() < float(ic.get("doze_chance", 0.1)):
		dozing = true
		_doze_t = _br("idle", "doze_sec", 7.0, 16.0)
		_act(&"idle_doze", CharacterAnimator.P_IDLE, _doze_t, {"loop": true})
		return
	var key := pick_fidget()
	if moving:
		if _rng.randf() < float(ic.get("overlay_chance", 0.5)):
			_overlay_or_none(key)
		return
	_act(key, CharacterAnimator.P_IDLE, 0.0)


## Wariant bezczynności: losowanie ważone (wagi z behaviour.idle.weights, nerwowość i zmęczenie zmieniają
## wagi), nigdy ten sam dwa razy z rzędu.
func pick_fidget() -> StringName:
	var weights: Dictionary = (bcfg("idle").get("weights", {}) as Dictionary).duplicate()
	if weights.is_empty():
		weights = {"idle_weight_shift": 1.0}
	if weights.has("idle_nervous"):
		weights["idle_nervous"] = float(weights["idle_nervous"]) * (1.0 + 4.0 * personality.nervousness)
	if weights.has("idle_listen"):
		weights["idle_listen"] = float(weights["idle_listen"]) * (1.0 + 2.0 * personality.nervousness)
	if personality.fatigued:
		weights["idle_heavy_breath"] = 4.0
	var keys: Array = weights.keys()
	if keys.size() > 1:
		keys.erase(String(_last_fidget))
	var total := 0.0
	for k in keys:
		total += float(weights[k])
	var r := _rng.randf() * total
	var chosen: String = String(keys[0])
	for k in keys:
		r -= float(weights[k])
		if r <= 0.0:
			chosen = String(k)
			break
	_last_fidget = StringName(chosen)
	return _last_fidget


## Odpowiedź na powitanie sojusznika (po krótkiej chwili zwraca się do niego i odpowiada gestem).
func receive_greet(from: Node3D) -> void:
	if is_dead or not is_calm() or dozing:
		return
	_greet_partner = from
	_greet_cd = _br("idle", "greet_cooldown_sec", 25.0, 50.0)
	_greet_reply = _rng.randf_range(0.3, 0.7)


func _patrol(delta: float) -> void:
	if patrol_points.is_empty():
		_set_brain(Brain.IDLE)
		return
	_phase_t -= delta
	if body_animator != null:
		body_animator.clear_look_target()
	if phase == &"pause":
		ai.move = Vector2.ZERO
		_style_idle = &"idle_calm"
		_tick_idle_life(delta, false)
		if _phase_t <= 0.0:
			patrol_index = (patrol_index + 1) % patrol_points.size()
			_set_phase(&"walk", 60.0)
		return
	var goal := patrol_points[patrol_index]
	var to_goal := goal - global_position
	to_goal.y = 0.0
	if to_goal.length() < 0.9 or _phase_t <= 0.0:
		# Postój: nasłuch, rozglądanie albo zwykły postój z życiem w bezczynności.
		ai.move = Vector2.ZERO
		var pc := bcfg("patrol")
		var dur := _br("patrol", "pause_sec", 2.5, 6.0)
		var r := _rng.randf()
		if r < float(pc.get("listen_chance", 0.35)):
			dur = maxf(dur, _act(&"stop_listen", CharacterAnimator.P_IDLE, 1.6))
		elif r < float(pc.get("listen_chance", 0.35)) + float(pc.get("look_chance", 0.55)):
			dur = maxf(dur, _act(&"look_around", CharacterAnimator.P_IDLE, 2.0))
		_set_phase(&"pause", dur)
		return
	var dir := _steer_dir(goal, to_goal.length(), false)
	_face_point(global_position + dir, delta)
	_style_walk = &"walk_patrol"
	_set_move_speed(dir, _bf("patrol", "speed", 1.45))
	_update_stuck(delta, true)
	_tick_idle_life(delta, true)


## Podejrzany bodziec poniżej progu wykrycia: zatrzymanie, zauważenie, obserwacja, ostrożne podejście,
## oględziny i powrót. by_ally: wezwanie sojusznika (od razu podejście, bez zatrzymania).
func _begin_investigate(pos: Vector3, by_ally: bool = false) -> void:
	stimulus_pos = pos
	if brain == Brain.INVESTIGATE:
		return
	_set_brain(Brain.INVESTIGATE)
	_phase_total = 0.0
	if by_ally:
		_set_phase(&"approach", 30.0)
		return
	ai.move = Vector2.ZERO
	var dur := _act(&"notice", CharacterAnimator.P_TACTICAL, _br("investigate", "notice_sec", 0.45, 0.8))
	_set_phase(&"notice", maxf(dur, _br("investigate", "notice_sec", 0.45, 0.8)))


func _investigate(delta: float) -> void:
	_phase_t -= delta
	_phase_total += delta
	_look_at_point(stimulus_pos + Vector3(0.0, 1.3, 0.0))
	if _phase_total > _bf("investigate", "give_up_sec", 12.0):
		_give_up()
		return
	match phase:
		&"notice":
			ai.move = Vector2.ZERO
			_face_point(stimulus_pos, delta, false)
			if _phase_t <= 0.0:
				var dur := _act(&"stop_listen", CharacterAnimator.P_IDLE, _br("investigate", "observe_sec", 0.8, 1.6))
				_set_phase(&"observe", maxf(dur, _br("investigate", "observe_sec", 0.8, 1.6)))
		&"observe":
			ai.move = Vector2.ZERO
			_style_idle = &"idle_listen"
			_face_point(stimulus_pos, delta)
			if _phase_t <= 0.0:
				_set_phase(&"approach", 30.0)
		&"approach":
			var to := stimulus_pos - global_position
			to.y = 0.0
			if to.length() < 1.6 or _phase_t <= 0.0:
				ai.move = Vector2.ZERO
				var k := &"search_look" if _rng.randf() < 0.5 else &"look_around"
				var dur := _act(k, CharacterAnimator.P_IDLE, _br("investigate", "inspect_sec", 1.6, 2.8))
				_set_phase(&"inspect", maxf(dur, _br("investigate", "inspect_sec", 1.6, 2.8)))
				return
			var dir := _steer_dir(stimulus_pos, to.length(), false)
			_face_point(global_position + dir, delta, false)
			_style_walk = &"walk_cautious"
			_set_move_speed(dir, _bf("investigate", "speed", 1.2))
			_update_stuck(delta, true)
		_:
			ai.move = Vector2.ZERO
			_style_idle = &"idle_nervous" if personality.nervousness > 0.6 else &""
			if _phase_t <= 0.0:
				_give_up()


func _give_up() -> void:
	awareness = minf(awareness, 0.1)
	_alerted_by_ally = false
	if body_animator != null:
		body_animator.clear_look_target()
	_log(&"return_patrol")
	_set_brain(Brain.RETURN)
	phase = &""
	# Po walce: opuszczenie broni i rozluźnienie postawy (combat_exit) w miejscu, potem chód patrolowy.
	if _spotted_once and body_animator != null and body_animator.has_behaviour(&"combat_exit", weapon_id):
		var d := _act(&"combat_exit", CharacterAnimator.P_TACTICAL, 0.0)
		var rec := body_animator.get_behaviour_event_time(body_animator.get_current_clip(), "recover")
		_set_phase(&"exit", rec if rec > 0.0 else d)
	_spotted_once = false


## Szukanie po zgubieniu celu: dobieg do ostatniej znanej pozycji, oglądanie śladów, kilka miejsc wzdłuż
## tropu (kierunek ostatniego ruchu celu), frustracja i powrót na patrol / wartę.
func _begin_search(from_chase: bool) -> void:
	_set_brain(Brain.SEARCH)
	_set_phase(&"go", 40.0)
	_phase_total = 0.0
	_search_spots.clear()
	awareness = minf(awareness, 0.6)
	if from_chase and body_animator != null:
		body_animator.set_look_target(last_known_pos + Vector3(0.0, 1.4, 0.0), 0.7)


func _search(delta: float) -> void:
	_phase_t -= delta
	_phase_total += delta
	var sc := bcfg("search")
	match phase:
		&"go":
			var to_goal := last_known_pos - global_position
			to_goal.y = 0.0
			var dist := to_goal.length()
			if dist > 1.5 and _phase_t > 0.0:
				var dir := _steer_dir(last_known_pos, dist, false)
				_turn_toward(dir, delta)
				_set_move_world(dir)
				_update_stuck(delta, true)
				return
			ai.move = Vector2.ZERO
			_build_search_spots()
			if _rng.randf() < float(sc.get("track_chance", 0.6)):
				var dur := _act(&"track_ground", CharacterAnimator.P_TACTICAL, 1.6)
				_set_phase(&"track", dur)
			else:
				_set_phase(&"look", _act(&"search_look", CharacterAnimator.P_TACTICAL, _br("search", "look_sec", 1.4, 2.4)))
		&"track", &"look":
			ai.move = Vector2.ZERO
			if phase == &"look":
				rotation.y += sin(_phase_total * 2.3) * delta * 1.0  # rozgląda się
			if _phase_t <= 0.0:
				if _search_spots.is_empty() or _phase_total > float(sc.get("lost_after_sec", 14.0)):
					var dur := _act(&"lost_target", CharacterAnimator.P_TACTICAL, 1.4)
					_set_phase(&"lost", dur)
				else:
					_set_phase(&"walk", 12.0)
		&"walk":
			var spot: Vector3 = _search_spots[0]
			var to := spot - global_position
			to.y = 0.0
			if to.length() < 1.2 or _phase_t <= 0.0:
				_search_spots.remove_at(0)
				ai.move = Vector2.ZERO
				_set_phase(&"look", _act(&"search_look", CharacterAnimator.P_TACTICAL, _br("search", "look_sec", 1.4, 2.4)))
				return
			var dir := _steer_dir(spot, to.length(), false)
			_face_point(global_position + dir, delta, false)
			_look_at_point(spot + Vector3(0.0, 1.0, 0.0), 0.6)
			_style_walk = &"walk_cautious"
			_set_move_speed(dir, float(sc.get("speed", 1.6)))
			_update_stuck(delta, true)
		_:
			ai.move = Vector2.ZERO
			if _phase_t <= 0.0:
				_give_up()


func _build_search_spots() -> void:
	_search_spots.clear()
	var sc := bcfg("search")
	var n := _rng.randi_range(int((sc.get("spots", [2, 4]) as Array)[0]), int((sc.get("spots", [2, 4]) as Array)[1]))
	var trail := Vector3(_last_seen_vel.x, 0.0, _last_seen_vel.z)
	var ahead := trail.normalized() * float(sc.get("trail_ahead", 5.0)) if trail.length() > 0.5 else Vector3.ZERO
	for i in n:
		var ang := _rng.randf() * TAU
		var r := _rng.randf_range(2.0, float(sc.get("spot_radius", 6.5)))
		var p := last_known_pos + ahead * (1.0 if i == 0 else 0.5) + Vector3(cos(ang) * r, 0.0, sin(ang) * r)
		p.y = last_known_pos.y
		_search_spots.append(p)


## Powrót na wartę / patrol (chód patrolowy), potem dalszy patrol albo postój twarzą jak na początku.
func _return_home(delta: float) -> void:
	if phase == &"exit":
		_phase_t -= delta
		ai.move = Vector2.ZERO
		if _phase_t <= 0.0:
			phase = &""
		return
	var goal := home_pos
	if not patrol_points.is_empty():
		var best := INF
		for i in patrol_points.size():
			var dd := global_position.distance_squared_to(patrol_points[i])
			if dd < best:
				best = dd
				patrol_index = i
		goal = patrol_points[patrol_index]
	var to := goal - global_position
	to.y = 0.0
	if to.length() < 1.0:
		ai.move = Vector2.ZERO
		if patrol_points.is_empty():
			_set_brain(Brain.IDLE)
		else:
			_set_brain(Brain.PATROL)
			_set_phase(&"pause", _br("patrol", "pause_sec", 2.5, 6.0))
		return
	var dir := _steer_dir(goal, to.length(), false)
	_face_point(global_position + dir, delta)
	_style_walk = &"walk_patrol"
	if personality.is_afraid():
		_style_walk = &"walk_cautious"
	_set_move_speed(dir, _bf("patrol", "speed", 1.45))
	_update_stuck(delta, true)


# --- walka: taktyka ---------------------------------------------------------------------------------

func _chase(delta: float, wc: MeleeWeaponController, busy: bool) -> void:
	var live := target != null and is_instance_valid(target) and not target.is_dead and _since_seen < 0.35
	_look_at_point(_target_head(), 1.0 if live else 0.6)
	if tactic == Tactic.SPOT:
		_tactic_t -= delta
		ai.move = Vector2.ZERO
		_face_point(target.global_position if live else last_known_pos, delta, false)
		var close := live and global_position.distance_to(target.global_position) < 3.0
		var chain := body_animator != null and body_animator.is_chain_running()
		if close or (_tactic_t <= 0.0 and not chain) or _tactic_t < -2.5:
			if body_animator != null and body_animator.current_priority <= CharacterAnimator.P_TACTICAL:
				body_animator.cancel_action_clip()
			if _spot_gesture != &"" and body_animator != null:
				body_animator.play_overlay(_spot_gesture, weapon_id)
			_spot_gesture = &""
			_set_tactic(Tactic.APPROACH, 0.0)
		return
	var goal := target.global_position if live else last_known_pos
	var to_goal := goal - global_position
	to_goal.y = 0.0
	var dist := to_goal.length()
	# Strach (niskie HP, polegli sojusznicy, zastraszenie): cofanie się / ucieczka, także strzelców.
	if personality.is_afraid() and tactic != Tactic.FLEE:
		_set_tactic(Tactic.FLEE, personality.fear_time)
	if tactic == Tactic.FLEE:
		_tactic_t -= delta
		_tactic_flee(delta, to_goal, dist, live)
		return
	if wc != null and wc.is_ranged_equipped():
		_chase_ranged(delta, wc)
		return
	var reach := get_attack_range()
	var tc := bcfg("tactics")
	var to_dir := to_goal / maxf(dist, 0.001)
	_tactic_t -= delta
	_update_stance(dist)

	match tactic:
		Tactic.RECOVER:
			_after_recover(dist)
			return
		Tactic.WITHDRAW, Tactic.BACKOFF, Tactic.RETREAT:
			_tactic_withdraw(delta, to_goal, dist, live)
			return
		Tactic.TAUNT:
			ai.move = Vector2.ZERO
			_face_point(goal, delta, false)
			if _tactic_t <= 0.0 or (live and dist < threat_reach()):
				_set_tactic(Tactic.CIRCLE, _circle_time())
			return
		Tactic.WINDUP_CHARGE:
			ai.move = Vector2.ZERO
			_face_point(goal, delta, false)
			if _tactic_t <= 0.0:
				_set_tactic(Tactic.CHARGE_RUN, float(tc.get("charge_max_run_sec", 1.8)) * _run_time_scale())
			return
		Tactic.CHARGE_RUN:
			_turn_toward(to_goal, delta)
			_style_run = &""
			_set_move_world(to_dir)
			var travel := _behaviour_root_travel(&"attack_charge")
			if live and dist <= travel + reach * 0.5:
				_start_special_attack(wc, &"attack_charge")
				_set_tactic(Tactic.PRESS, 0.0)
			elif _tactic_t <= 0.0 or not live:
				_set_tactic(Tactic.APPROACH, 0.0)
			_update_stuck(delta, true)
			return
		Tactic.WINDUP_SPECIAL:
			ai.move = Vector2.ZERO
			_face_point(goal, delta, false)
			if _tactic_t <= 0.0:
				_start_special_attack(wc, &"attack_special")
				_set_tactic(Tactic.PRESS, 0.0)
			return
		Tactic.GUARD:
			_tactic_guard(delta, wc, to_goal, dist, reach, live)
			return
		Tactic.BAIT:
			_tactic_bait(delta, wc, to_goal, dist, reach, live)
			return
		Tactic.CIRCLE, Tactic.WAIT:
			if _tactic_circle(delta, wc, busy, to_goal, dist, reach, live):
				return
		Tactic.CAUTIOUS:
			var cdir := _steer_dir(goal, dist, live)
			_turn_toward(to_goal if dist < 5.0 else cdir, delta)
			_style_walk = &"walk_cautious"
			_set_move_speed(cdir, float(tc.get("cautious_speed", 1.3)))
			_update_stuck(delta, true)
			if not live or dist <= float((tc.get("circle_range", [2.9, 5.2]) as Array)[1]) or _tactic_t <= 0.0:
				_decide_engagement(dist, reach, live)
			return
		Tactic.APPROACH:
			if live and _wd_after_hit:
				_wd_after_hit = false
				if dist < threat_reach() and _hit_streak >= int(_wd("streak_escape", 2.0)) and _escape_streak():
					return
				if dist < threat_reach():
					if _rng.randf() < _kind_f("after_hit_chance", 0.7):
						_begin_withdraw()
						return
					if _rng.randf() < _kind_f("stand_guard_chance", 0.4) and wc != null and wc.can_block():
						_start_guard(_tr("block", "ai_block_hold_sec", 0.5, 1.2), true)
						return
			if live and _try_gap_attacks(wc, busy, dist, reach):
				return
			var cr: Array = tc.get("cautious_range", [5.0, 11.0])
			if live and dist <= float(cr[1]) and dist >= float(cr[0]) and _rng.randf() < float(tc.get("cautious_chance", 0.45)) * (1.0 - aggression_level() * 0.6) * delta * 3.0 \
					and has_line_of_sight(target):
				_set_tactic(Tactic.CAUTIOUS, 4.0)
				return
			# W trakcie własnego ciosu nie zapada decyzja o krążeniu czy odejściu (cofanie psułoby cios).
			if live and not busy and dist <= float((tc.get("circle_range", [2.9, 5.2]) as Array)[1]):
				_decide_engagement(dist, reach, live)
				if tactic != Tactic.APPROACH:
					return
	_press(delta, wc, busy, to_goal, dist, reach, live)


## Decyzja w średnim dystansie. Wagi wg charakteru i poziomu (aggression_level), pamięć działań zabrania
## tej samej trójki dwa razy z rzędu: natarcie (gdy jest żeton), krążenie, wyczekiwanie, prowokacja, blok,
## zwód (bait: stoi tuż poza zasięgiem i karze chybienie), odejście (backoff).
func _decide_engagement(dist: float, reach: float, live: bool) -> void:
	var tc := bcfg("tactics")
	if not live or not has_line_of_sight(target):
		# Cel tylko słychać (za murem, za rogiem): krążenie i wyczekiwanie nie mają sensu — obejście i natarcie.
		_enter_press()
		return
	if personality.fatigued and stamina.current < stamina.max_stamina * float(tc.get("retreat_stamina", 0.22)):
		_begin_withdraw(Tactic.RETREAT)
		return
	var wc := weapon_controller as MeleeWeaponController
	var slot := director == null or (_token_cd <= 0.0 and director.request_attack_slot(self))
	var aggr := aggression_level()
	var arr := personality.effective_arrogance(bcfg("condition"))
	var opts := {}
	if slot:
		opts[&"press"] = (0.35 + aggr * 0.9) * (3.0 if personality.is_enraged() else 1.0)
	var safe := dist >= threat_reach()  # w zasięgu gracza nie stoi się bezczynnie, nie krąży ani nie prowokuje
	if safe or _stand_t > 0.0:
		opts[&"circle"] = 0.55 * (1.15 - aggr) + 0.25
	if safe:
		opts[&"wait"] = float(tc.get("wait_chance", 0.3)) * (0.5 + personality.patience) * (1.1 - aggr)
	if _taunt_cd <= 0.0 and safe and dist > reach + 1.0:
		opts[&"taunt"] = float(tc.get("taunt_chance", 0.35)) * (0.5 + arr)
	if wc != null and wc.can_block() and _guard_cd <= 0.0 and stamina.current >= CombatTuning.value("block", "stamina_light", 9.0) * 2.0:
		opts[&"guard"] = float(tc.get("guard_chance", 0.35)) * (0.4 + personality.patience * 0.6) * (1.15 - aggr)
	if withdrawing and not safe and _stand_t <= 0.0:
		opts[&"backoff"] = float(tc.get("backoff_chance", 0.7)) * (1.2 - aggr) * (1.6 if personality.in_pain else 1.0)
	if dist >= reach + 0.8:
		opts[&"bait"] = float(tc.get("bait_chance", 0.25)) * (0.5 + personality.patience * 0.5 + arr * 0.5)
	var choice := memory.pick(opts, _rng, false)
	match choice:
		&"press":
			_set_tactic(Tactic.PRESS, 0.0)
		&"wait":
			_set_tactic(Tactic.WAIT, _br("tactics", "wait_sec", 0.6, 1.5))
		&"taunt":
			_start_taunt()
		&"guard":
			_start_guard(_tr("block", "ai_block_hold_sec", 0.5, 1.2), false)
		&"backoff":
			_begin_withdraw(Tactic.BACKOFF)
		&"bait":
			_bait_player_swung = false
			_set_tactic(Tactic.BAIT, _br("tactics", "bait_sec", 1.2, 2.4))
		_:
			# Krążenie; strona wg sąsiadów (flankowanie: przeciwnie do reszty grupy), czasem zmiana strony.
			var side := director.circle_side_hint(self) if director != null else 0.0
			if side != 0.0:
				_circle_side = side
			elif _rng.randf() < 0.4:
				_circle_side = -_circle_side
			_set_tactic(Tactic.CIRCLE, _circle_time())


## Blok przeciwnika: Shift (wirtualny) trzymany `hold` sekund, twarzą do celu. reactive = reakcja na zamach gracza.
func _start_guard(hold: float, reactive: bool) -> void:
	var wc := weapon_controller as MeleeWeaponController
	if wc == null or not wc.can_block():
		return
	_guard_cd = _tr("block", "ai_block_cooldown_sec", 2.0, 4.5)
	hold += wc.block_raise_sec()  # najpierw unosi broń, dopiero potem blok chroni
	_guard_t = hold
	blocks_started += 1
	_log(&"guard_block_reactive" if reactive else &"guard_block")
	_set_tactic(Tactic.GUARD, hold)
	ai.release(&"attack_heavy")
	ai.press(&"blok")


## Prowokacja wg charakteru: arogancki — lekceważący gest / prowokacja, pewny siebie — popis bronią,
## agresywny lub wściekły — ryk i zastraszanie.
func _start_taunt() -> void:
	_taunt_cd = _br("tactics", "taunt_cooldown_sec", 7.0, 14.0)
	var mood := personality.mood(bcfg("condition"))
	var key := &"taunt"
	match mood:
		&"arrogant":
			key = &"arrogant_gesture" if _rng.randf() < 0.5 else &"taunt"
		&"confident":
			key = &"confident_twirl" if _rng.randf() < 0.6 else &"taunt"
		&"rage":
			key = &"rage_fist" if _rng.randf() < 0.5 else &"intimidate"
		_:
			key = &"intimidate" if personality.aggression > 0.6 else &"taunt"
	ai.move = Vector2.ZERO
	_set_tactic(Tactic.TAUNT, _act(key, CharacterAnimator.P_TACTICAL, 1.3))


## Krążenie bokiem w średnim dystansie (twarzą do celu) lub wyczekiwanie w gotowości. Zwraca true,
## gdy w tej klatce sterowanie zostało ustalone.
func _tactic_circle(delta: float, wc: MeleeWeaponController, busy: bool, to_goal: Vector3, dist: float, reach: float, live: bool) -> bool:
	var tc := bcfg("tactics")
	var cr: Array = tc.get("circle_range", [2.9, 5.2])
	_turn_toward(to_goal, delta)
	if not live:
		_enter_press()
		return false
	var to_dir := to_goal / maxf(dist, 0.001)
	var ring := _ring()
	var threat := threat_reach()
	if tactic == Tactic.WAIT and dist >= ring.x - 0.2:
		_style_idle = &"wait_ready"
		ai.move = Vector2.ZERO
		if dist > float(cr[1]) + 0.5:
			_set_move_speed(to_dir, float(tc.get("cautious_speed", 1.3)))
			_style_walk = &"walk_cautious"
	else:
		var tangent := Vector3.UP.cross(to_dir) * _circle_side
		if dist < ring.x and _stand_t <= 0.0:
			# Gracz wchodzi w pierścień: krok na skos do tyłu, po wolnym gruncie.
			var back := _withdraw_dir((-to_dir + tangent * 0.7).normalized(), delta)
			_move_facing(back if back != Vector3.ZERO else tangent, _kind_f("step_speed", 2.6))
		elif dist > ring.y:
			_move_facing(to_dir + tangent * 0.6 + separation * 0.6, _kind_f("step_speed", 2.6))
		else:
			_move_facing(tangent + separation * 0.6, _kind_f("strafe_speed", 1.7))
		_update_stuck(delta, true)
		if _stuck_time > 0.3:
			_circle_side = -_circle_side
	# Gracz naciera na krążącego: prawdziwe wycofanie (z limitem), a nie dreptanie w zasięgu.
	_wd_pressed_t = _wd_pressed_t + delta if dist < threat else 0.0
	# Cel atakuje w zasięgu — unik obsługuje _tick_evasion; tu: okazja do odpowiedzi na jego chybienie.
	if _counter_window > 0.0 and dist <= ring.x + 0.4:
		_enter_press()
		return false
	if withdrawing and _wd_pressed_t > float(_wd("press_on_sec", 0.35)) and _stand_t <= 0.0:
		_begin_withdraw()
		return true
	# Cisza trwa za długo: ktoś z wolnym żetonem musi zaatakować (gracz ma na co reagować).
	if _lull() > float(_wd("max_lull_sec", 2.4)) and stamina.current >= wc.light_attack_cost() * 2.0 and _token_cd <= 0.0:
		_enter_press()
		if tactic == Tactic.PRESS:
			return false
	if _tactic_t <= 0.0:
		_decide_engagement(dist, reach, live)
		if tactic == Tactic.CIRCLE or tactic == Tactic.WAIT:
			return true
		return tactic != Tactic.PRESS
	if dist > reach + 0.5 and (director == null or director.request_attack_slot(self)) and _try_gap_attacks(wc, busy, dist, reach):
		return true
	if dist < reach * 0.9 and _attack_cd <= 0.0:
		# Cel sam wszedł w zasięg: natychmiastowe natarcie.
		_enter_press()
		return tactic != Tactic.PRESS
	return true


## Blok: tarcza/broń uniesiona (Shift), wolne krążenie twarzą do celu. Po bloku udanym — kontra (okno kontrataku).
func _tactic_guard(delta: float, wc: MeleeWeaponController, to_goal: Vector3, dist: float, _reach: float, live: bool) -> void:
	_guard_t -= delta
	_turn_toward(to_goal, delta)
	var to_dir := to_goal / maxf(dist, 0.001)
	var tangent := Vector3.UP.cross(to_dir) * _circle_side
	var radial := 0.0
	var edge := threat_reach() + 0.3
	if dist > edge + 0.8:
		radial = 0.7
	elif dist < edge and _stand_t <= 0.0:
		radial = -0.8
	_move_facing(tangent * 0.6 + to_dir * radial + separation * 0.5, _kind_f("strafe_speed", 1.7))
	_update_stuck(delta, true)
	ai.press(&"blok")
	var lost := wc == null or not wc.can_block()
	if _guard_t <= 0.0 or lost or not live:
		ai.release(&"blok")
		if (_counter_window > 0.0 and dist <= _ring().x + 0.4) or _stand_t > 0.0:
			_enter_press()
		elif withdrawing and dist < threat_reach():
			_begin_withdraw()
		else:
			_set_tactic(Tactic.CIRCLE, _circle_time())


## Zwód (bait): stoi tuż poza zasięgiem gracza i drobnymi krokami zachęca go do ciosu; gdy gracz chybi (zamach
## skończony, nie trafiło), natychmiast kontruje (okno kontrataku) — karanie chybienia.
func _tactic_bait(delta: float, _wc: MeleeWeaponController, to_goal: Vector3, dist: float, reach: float, live: bool) -> void:
	_turn_toward(to_goal, delta)
	var to_dir := to_goal / maxf(dist, 0.001)
	var want := maxf(reach + 1.0, threat_reach() + 0.35)
	var radial := clampf((dist - want) * 1.5, -1.0, 1.0)
	var tangent := Vector3.UP.cross(to_dir) * _circle_side * 0.45
	var step := to_dir * radial + tangent + separation * 0.5
	_move_facing(step, _kind_f("step_speed", 2.6) if radial < -0.4 else 1.4)
	_update_stuck(delta, true)
	var swinging := _target_attacking()
	if swinging and dist <= reach + 2.4:
		_bait_player_swung = true
	if _bait_player_swung and not swinging:
		_counter_window = maxf(_counter_window, _bf("tactics", "counter_window_sec", 0.7))
		punishes_started += 1
		_log(&"punish_whiff")
		_enter_press()
		return
	if _tactic_t <= 0.0 or not live:
		# Zwód bez chybienia gracza kończy się natarciem albo kręgiem (z pamięcią), nie zawsze tym samym.
		if live and _token_cd <= 0.0 and memory.pick({&"press": 0.5, &"circle": 0.5}, _rng, false) == &"press":
			_enter_press()
		else:
			_set_tactic(Tactic.CIRCLE, _circle_time())


## Ataki z dystansu w podejściu: z wyskoku (3–4 m) i szarża (6–10 m, przygotowanie + bieg + cios).
func _try_gap_attacks(wc: MeleeWeaponController, busy: bool, dist: float, reach: float) -> bool:
	if wc == null or busy or locomotion.is_evading() or not is_on_floor():
		return false
	var tc := bcfg("tactics")
	var to := target.global_position - global_position
	to.y = 0.0
	var facing := (-global_transform.basis.z).dot(to.normalized())
	if facing < 0.85:
		return false
	var jr: Array = tc.get("jump_range", [3.0, 4.2])
	if _jump_cd <= 0.0 and dist >= float(jr[0]) and dist <= float(jr[1]):
		_jump_cd = _br("tactics", "jump_cooldown_sec", 5.0, 9.0)
		if _rng.randf() < float(tc.get("jump_chance", 0.35)) * (0.6 + aggression_level() * 0.6) and stamina.current >= action_cost("attack_jump"):
			if _start_special_attack(wc, &"attack_jump"):
				var vy := float(tc.get("jump_up_velocity", 4.2))
				velocity.y = vy
				var air := 2.0 * vy / PlayerController.DEFAULT_GRAVITY
				_leap_vel = to.normalized() * clampf((dist - reach * 0.55) / maxf(air, 0.1), 1.5, 7.0)
				_leap_t = air + 0.1
				return true
	var chr: Array = tc.get("charge_range", [6.0, 10.0])
	if _charge_cd <= 0.0 and dist >= float(chr[0]) and dist <= float(chr[1]) and has_line_of_sight(target):
		_charge_cd = _br("tactics", "charge_cooldown_sec", 7.0, 12.0)
		if _rng.randf() < float(tc.get("charge_chance", 0.4)) * (0.5 + aggression_level() * 0.8) \
				and stamina.current >= action_cost("charge_windup") + action_cost("attack_charge") \
				and (director == null or director.request_attack_slot(self)):
			stamina.try_consume(action_cost("charge_windup"))
			ai.move = Vector2.ZERO
			_telegraph_heavy(1.2)
			var dur := _act(&"charge_windup", CharacterAnimator.P_TACTICAL, float(tc.get("charge_windup_sec", 0.5)))
			_set_tactic(Tactic.WINDUP_CHARGE, maxf(dur, float(tc.get("charge_windup_sec", 0.5))))
			return true
	return false


## Natarcie (dotychczasowy pościg do zasięgu broni) z wyborem ataku.
func _press(delta: float, wc: MeleeWeaponController, busy: bool, to_goal: Vector3, dist: float, reach: float, live: bool) -> void:
	var goal := global_position + to_goal
	var dir := _steer_dir(goal, dist, live)
	# Blisko celu patrzymy prosto na niego (cios ma trafić), dalej w kierunku biegu.
	_turn_toward(to_goal if dist < 5.0 else dir, delta)

	var want_move := dist > reach * 0.8
	# Minimalny dystans: przeciwnik nie wchodzi graczowi w twarz (kamera FPP), tylko cofa się do zasięgu ciosu.
	var too_close := live and dist < maxf(MIN_STANDOFF, reach * 0.55)
	if want_move:
		_set_move_world(dir)
	elif too_close:
		_set_move_world(-to_goal / maxf(dist, 0.001) * 0.7 + separation * 0.6)
	else:
		_set_move_world(separation * 0.6)
	_update_stuck(delta, want_move and not busy)
	if live and dist > reach + 0.5 and _try_gap_attacks(wc, busy, dist, reach):
		return

	if live and not busy and _combo_left <= 0 and dist < threat_reach() + 0.4 and withdrawing and _stand_t <= 0.0:
		# Nie ma czym albo kiedy uderzyć: schodzi z zasięgu gracza, zamiast w nim stać.
		var can_pay := wc != null and stamina.current >= wc.light_attack_cost()
		if not can_pay or _attack_cd > _wd("idle_gap_sec", 0.35):
			_begin_withdraw(Tactic.WITHDRAW if can_pay else Tactic.RETREAT)
			return
	if live and dist > reach * 1.6 and not busy and director != null and not director.request_attack_slot(self):
		# Inni już nacierają: krążenie w średnim dystansie zamiast tłoczenia się przy celu.
		_set_tactic(Tactic.CIRCLE, _circle_time())
		return
	# Żeton natarcia (24.12): atak z bliska też wymaga miejsca w limicie reżysera; trzymający rotuje po
	# press_max_sec (krócej przy większej agresji) i przez token_cooldown_sec nie bierze kolejnego.
	if live and director != null and not busy:
		if tactic == Tactic.PRESS:
			_press_t += delta
		if not holds_attack_slot():
			if _token_cd > 0.0 or not director.request_attack_slot(self):
				_set_tactic(Tactic.CIRCLE, _circle_time())
				return
			_set_tactic(Tactic.PRESS, 0.0)
		elif _press_t > float(bcfg("tactics").get("press_max_sec", 5.0)) * (1.3 - aggression_level() * 0.6) and _combo_left <= 0:
			_token_cd = _br("tactics", "token_cooldown_sec", 1.5, 3.0)
			_begin_withdraw()
			return
	# Cios zaczyna się w kroku, tuż przed zasięgiem: wróg nie wchodzi w broń gracza z opuszczoną własną.
	if live and dist <= reach + (_wd("step_in", 0.6) if withdrawing else 0.0) and wc != null:
		var fwd := -global_transform.basis.z
		var facing := fwd.dot(to_goal / maxf(dist, 0.001))
		_choose_attack(wc, busy, dist, reach, facing, too_close)
	elif live and dist <= float((bcfg("tactics").get("circle_range", [2.9, 5.2]) as Array)[1]) and not busy and _attack_cd > 0.4 and _combo_left <= 0:
		# Po serii: odejście na krąg, bez bezmyślnego naporu.
		if _rng.randf() < (1.0 - aggression_level()) * delta * 2.0:
			_set_tactic(Tactic.CIRCLE, _circle_time())


## Wybór ataku w zasięgu: kontra, kończący, z obrotu (cel z boku/za plecami), kopnięcie z bliska,
## w ziemię, specjalny (przygotowanie), zmyłka, a w pozostałych przypadkach dotychczasowy lekki/ciężki cios
## z kombinacją kolejnych ciosów.
func _choose_attack(wc: MeleeWeaponController, busy: bool, _dist: float, _reach: float, facing: float, too_close: bool) -> void:
	if busy or _attack_cd > 0.0 or locomotion.is_evading():
		return
	if body_animator != null and not body_animator.can_interrupt(CharacterAnimator.P_ATTACK):
		return
	var tc := bcfg("tactics")
	var side_cos := cos(deg_to_rad(float(tc.get("side_attack_deg", 65.0))))
	if facing < side_cos:
		if _rng.randf() < float(tc.get("spin_chance", 0.6)) and _start_special_attack(wc, &"attack_spin"):
			return
		return  # obraca się do celu (_turn_toward)
	if facing < 0.8:
		return
	if _counter_window > 0.0 and _rng.randf() < float(tc.get("counter_chance", 0.65)):
		_counter_window = 0.0
		if _start_special_attack(wc, &"counter_attack"):
			return
	var thp := target.current_hp / maxf(target.max_hp, 1.0)
	if thp <= float(tc.get("finisher_target_hp", 0.2)) and _rng.randf() < float(tc.get("finisher_chance", 0.7)):
		if _start_special_attack(wc, &"attack_finisher"):
			return
	if too_close and _kick_cd <= 0.0:
		_kick_cd = _br("tactics", "kick_cooldown_sec", 4.0, 8.0)
		if _rng.randf() < float(tc.get("kick_chance", 0.35)) and _start_special_attack(wc, &"kick"):
			return
	var r := _rng.randf()
	if r < float(tc.get("slam_chance", 0.12)) * (0.5 + aggression_level()):
		if _start_special_attack(wc, &"attack_slam"):
			return
	if _special_cd <= 0.0 and r > 1.0 - float(tc.get("special_chance", 0.1)) and stamina.current > stamina.max_stamina * 0.5:
		_special_cd = _br("tactics", "special_cooldown_sec", 10.0, 18.0)
		if _begin_special_windup():
			return
	var feint := float(tc.get("feint_chance", 0.12)) * (0.5 + personality.patience * 0.5 + personality.effective_arrogance(bcfg("condition")) * 0.5)
	if _combo_left <= 0 and _rng.randf() < feint and stamina.current >= action_cost("attack_feint") + wc.light_attack_cost():
		if body_animator != null and body_animator.has_behaviour(&"attack_feint", weapon_id):
			stamina.try_consume(action_cost("attack_feint"))
			var dur := _act(&"attack_feint", CharacterAnimator.P_ATTACK, 0.6)
			# Po zmyłce szybki prawdziwy cios (gracz zareagował na pozorny zamach).
			_attack_cd = dur * 0.85
			_combo_left = 1
			return
	_try_attack(wc, busy)


## Przygotowanie ataku specjalnego (sygnalizowane, przerywalne trafieniem do zdarzenia `commit`).
func _begin_special_windup() -> bool:
	var tc := bcfg("tactics")
	var wind := float(tc.get("special_windup_sec", 1.1))
	var cost := action_cost("power_windup_per_sec") * wind
	if stamina.current < cost + action_cost("attack_special"):
		return false
	if body_animator != null and not body_animator.has_behaviour(&"attack_special", weapon_id):
		return false
	stamina.try_consume(cost)
	ai.move = Vector2.ZERO
	_telegraph_heavy(1.3)
	var dur := _act(&"power_windup", CharacterAnimator.P_TACTICAL, wind)
	_set_tactic(Tactic.WINDUP_SPECIAL, maxf(dur, wind))
	return true


## Atak z klipu zachowania przez MeleeWeaponController (okna trafień z `hit`, obrażenia z DamageCache,
## stamina z behaviour.costs). Bez klipu — zwykły ciężki (albo lekki) cios.
func _start_special_attack(wc: MeleeWeaponController, key: StringName) -> bool:
	if wc == null:
		return false
	var clip := body_animator.resolve_behaviour_clip(key, weapon_id) if body_animator != null else ""
	var acfg: Dictionary = (bcfg("attacks").get(String(key), {}) as Dictionary)
	var heavy := bool(acfg.get("heavy", false))
	var cost := action_cost(String(key))
	if clip.is_empty():
		# Brak klipu: logika ataku działa z bazowym ciosem tej broni.
		if stamina.current < wc.light_attack_cost():
			return false
		var ok := wc.try_start_light_attack()
		if ok:
			_log(key)
			_begin_swing(&"light")
			_note_attack()
			_attack_cd = _rng.randf_range(0.3, 0.6)
		return ok
	if memory.would_repeat(key):
		return false  # ta sama trójka działań dwa razy z rzędu jest zabroniona
	if not wc.try_start_behaviour_attack(clip, heavy, cost, float(acfg.get("arc_dot", 0.45))):
		return false
	_remember(key)
	_log(key)  # po zapłaceniu staminy: historia zawiera tylko rozpoczęte ataki
	_note_attack()
	_begin_swing(key)
	_swing_clip = clip
	var cd: Array = config().get("attack_cooldown", [0.15, 0.8])
	_attack_cd = _rng.randf_range(float(cd[0]), float(cd[1])) * (float(bcfg("condition").get("rage_cooldown_mult", 0.55)) if personality.is_enraged() else 1.0)
	_special_commit = false
	hyper_armor = false
	return true


func _begin_swing(key: StringName) -> void:
	_swing_key = key
	_swing_outcome = &""
	_swing_clip = body_animator.get_current_clip() if body_animator != null else ""


func _behaviour_root_travel(key: StringName) -> float:
	if body_animator == null:
		return 2.0
	var pool := body_animator._behaviour_pool(key, weapon_id)
	if pool.is_empty():
		return 2.0
	return float(body_animator.get_behaviour_meta(pool[0]).get("root_travel", 2.0))


## Strach: z bliska krok tyłem twarzą do celu, dalej bieg (do flee_max_travel m), kulenie przy ścianie; daleko — porzucenie walki.
func _tactic_flee(delta: float, to_goal: Vector3, dist: float, live: bool) -> void:
	var cc := bcfg("condition")
	if _fear_source != null and is_instance_valid(_fear_source) and _fear_source != target:
		to_goal = _fear_source.global_position - global_position
		to_goal.y = 0.0
		dist = to_goal.length()
		live = true
	var away := -to_goal / maxf(dist, 0.001)
	_style_idle = &"idle_nervous"
	if _fear_source == null:
		_flee_travel += Vector2(velocity.x, velocity.z).length() * delta
	if dist > threat_reach() + 0.6:
		# Dalej od zagrożenia: odwrócenie się i ucieczka biegiem (z oglądaniem się przez ramię — głowa na cel).
		var dir := _steer_dir(global_position + away * 8.0, 8.0, false)
		_turn_toward(dir, delta)
		_set_move_world(dir)
		# Nerwowe oglądanie się przez ramię w biegu (gest tułowia; głowa i tak kieruje się na zagrożenie).
		if body_animator != null and not body_animator.is_overlay_active() \
				and _rng.randf() < float(cc.get("flee_look_back_per_sec", 0.35)) * delta:
			_overlay_or_none(&"fear_look")
	else:
		_turn_toward(to_goal, delta)
		_move_facing(away + separation * 0.5, _kind_f("step_speed", 2.6))
	_update_stuck(delta, dist > threat_reach() + 0.6)
	if _flee_travel > float(cc.get("flee_max_travel", 16.0)):
		# Koniec ucieczki po limicie drogi: staje do walki, zamiast biegać z graczem po mapie.
		personality.fear_time = 0.0
		_flee_travel = 0.0
		_stand_ground(&"flee_limit")
		return
	if _stuck_time > 0.5 and body_animator != null and not body_animator.is_playing_action_clip():
		_stuck_time = 0.0
		_act(&"fear_cower", CharacterAnimator.P_TACTICAL, 1.2)
	if not personality.is_afraid():
		_fear_source = null
		_set_tactic(Tactic.APPROACH, 0.0)
	elif (not live or dist > float(cc.get("flee_distance", 12.0))) and _fear_source == null:
		# Odbiegł dość daleko: strach mija (bez biegania po mapie), wraca do walki albo czasem rezygnuje.
		personality.fear_time = 0.0
		_flee_travel = 0.0
		if _rng.randf() < float(cc.get("disengage_chance", 0.2)):
			target = null
			_since_seen = INF
			_give_up()
		else:
			_set_tactic(Tactic.WAIT, 1.2)


## Postawa w walce: agresywna (wściekłość, agresja), obronna (niskie HP, cierpliwość) — zmiana z klipem.
func _update_stance(dist: float) -> void:
	var want := &"stance_defensive" if (current_hp < max_hp * _bf("tactics", "stance_switch_hp", 0.5) or personality.patience > 0.75) and not personality.is_enraged() else &"stance_aggressive"
	if personality.aggression < 0.45 and not personality.is_enraged() and want == &"stance_aggressive":
		want = &"stance_defensive"
	if _stance != want:
		if _stance != &"" and dist > 3.0 and ai.move.length() < 0.05 and body_animator != null and not body_animator.is_playing_action_clip():
			_act(&"stance_switch", CharacterAnimator.P_TACTICAL, 0.0)
		_stance = want
	if _style_idle == &"":
		_style_idle = _stance


## Strzelec z kuszą (ten sam Rush): biegnie do gracza najprostszą drogą; w zasięgu strzału z czystą linią
## staje, celuje (PPM) i strzela (LPM) z każdej odległości do shoot_range. Podczas przeładowania podchodzi
## marszem do prefer_range i tam trzyma pozycję; gdy gracz podejdzie bliżej niż keep_distance, cofa się tyłem
## twarzą do niego (sekcja ranged — TODO(blocker: B25)). Naładowany i z czystą linią strzela także z bliska.
func _chase_ranged(delta: float, wc: MeleeWeaponController) -> void:
	var r: Dictionary = config().get("ranged", {})
	var live := target != null and is_instance_valid(target) and not target.is_dead and _since_seen < 0.35
	var goal := target.global_position if live else last_known_pos
	var to_goal := goal - global_position
	to_goal.y = 0.0
	var dist := to_goal.length()
	_los_timer -= delta
	if _los_timer <= 0.0:
		_los_timer = cfg_f("sense_interval", 0.2)
		_shot_clear = live and has_line_of_sight(target)
	var ready_to_shoot := (live and _shot_clear and wc.bolt_loaded and not wc.reloading
		and dist <= float(r.get("shoot_range", 30.0)))
	var dir := _steer_dir(goal, dist, live)
	_turn_toward(to_goal if (ready_to_shoot or dist < 5.0) else dir, delta)

	if ready_to_shoot:
		_set_move_world(separation * 0.6)
		ai.press(&"attack_heavy")  # celowanie
		_aim_time += delta
		var facing := (-global_transform.basis.z).dot(to_goal / maxf(dist, 0.001))
		if _aim_time >= _aim_needed and facing >= float(r.get("fire_facing", 0.95)):
			ai.tap(&"attack_light")  # strzał
			_note_attack()
			_aim_time = 0.0
			var aim_range: Array = r.get("aim_sec", [0.35, 0.7])
			_aim_needed = _rng.randf_range(float(aim_range[0]), float(aim_range[1]))
		_update_stuck(delta, false)
		return

	_aim_time = 0.0
	ai.release(&"attack_heavy")
	# Z czystą linią w odległości preferowanej strzelec nie skraca dystansu (czeka na koniec przeładowania);
	# za blisko — cofa się. Bez kontaktu, bez linii albo dalej niż prefer_range — idzie do celu.
	var in_band := live and _shot_clear and dist <= float(r.get("prefer_range", 16.0))
	var too_close := live and (dist < MIN_STANDOFF or (in_band and dist < float(r.get("keep_distance", 7.0))))
	var want_move := not in_band and (not live or dist > 2.0)
	if too_close:
		var back := _withdraw_dir(-to_goal / maxf(dist, 0.001), delta)
		_move_facing(back + separation * 0.6, _kind_f("step_speed", 2.6))
	elif want_move:
		_set_move_world(dir)
	elif in_band and wc.reloading:
		# 22.12: przeładowanie w odległości preferowanej — powolny krok w bok po okręgu (zmiana pozycji),
		# twarzą do celu, bez skracania dystansu.
		var tangent := Vector3.UP.cross(to_goal / maxf(dist, 0.001)) * _circle_side
		_move_facing(tangent - to_goal / maxf(dist, 0.001) * 0.15 + separation * 0.6, 1.1)
		if _stuck_time > 0.3:
			_circle_side = -_circle_side
	else:
		_set_move_world(separation * 0.6)
	_update_stuck(delta, want_move and not too_close)


func get_eye_position() -> Vector3:
	return global_position + Vector3(0.0, EYE_HEIGHT, 0.0)


## Cel strzału: klatka piersiowa gracza z częściowym wyprzedzeniem ruchu, poprawką na opad bełtu
## i rozrzutem rosnącym z odległością (sekcja ranged w data/ai_enemies.json — TODO(blocker: B25)).
func get_aim_point(max_range: float) -> Vector3:
	var p := target if target != null and is_instance_valid(target) and not target.is_dead else null
	if p == null:
		return super.get_aim_point(max_range)
	var r: Dictionary = config().get("ranged", {})
	var origin := get_eye_position()
	var aim := p.global_position + Vector3(0.0, 1.25, 0.0)
	var dist := origin.distance_to(aim)
	var flight := dist / maxf(WeaponDatabase.get_param(weapon_id, "bolt_speed", 62.0), 1.0)
	var v := p.get_real_velocity()
	aim += Vector3(v.x, 0.0, v.z) * flight * float(r.get("lead_factor", 0.5))
	aim.y += 0.5 * WeaponDatabase.get_param(weapon_id, "bolt_gravity", 3.5) * flight * flight
	var spread := float(r.get("spread_deg", 0.8)) + float(r.get("spread_per_m", 0.05)) * dist
	var dir := RangedWeapon.apply_spread(aim - origin, spread, _rng)
	return origin + dir * dist


# --- uniki (ta sama akcja co gracz: dodge) -----------------------

## Zasłonięcie się przed ciosem / wycelowaną kuszą (guard_cover): bez tarczy to sam odruch, bez redukcji
## obrażeń (TODO(blocker: B29) — tarcza i blok). Stoi do „recover” klipu; trafienie przerywa (reakcja).
## Bez klipu nic nie robi (false).
func _start_cover() -> bool:
	if _cover_cd > 0.0 or hyper_armor or body_animator == null or not body_animator.has_behaviour(&"guard_cover", weapon_id):
		return false
	_cover_cd = _br("tactics", "cover_cooldown_sec", 3.0, 6.0)
	var d := _act(&"guard_cover", CharacterAnimator.P_EVADE, 0.0)
	if d <= 0.0:
		return false
	var rec := body_animator.get_behaviour_event_time(body_animator.get_current_clip(), "recover")
	_cover_t = rec if rec > 0.0 else d * 0.7
	ai.release_all()
	return true


## Zwraca true, gdy w tej klatce trwa manewr uniku (mózg nie steruje wtedy ruchem ani atakiem).
func _tick_evasion(delta: float, wc: MeleeWeaponController, busy: bool) -> bool:
	var ev: Dictionary = config().get("evasion", {})
	_evade_cd -= delta
	if locomotion.is_evading() or _evade_hold_move > 0.0:
		_evade_hold_move -= delta
		ai.move = _evade_plan_move
		return locomotion.is_evading() or _evade_hold_move > 0.0
	# Zaplanowany unik po czasie reakcji.
	if _evade_react >= 0.0:
		_evade_react -= delta
		if _evade_react < 0.0:
			_start_evade(_evade_plan_move)
			return true
		return false
	# Zamach gracza: śledzimy jego wiek, żeby reakcja była możliwa także wtedy,
	# gdy odstęp po poprzednim uniku skończy się w trakcie zamachu (do THREAT_WINDOW s od startu).
	var attacking := _target_attacking()
	if attacking and not _player_was_attacking:
		_threat_age = 0.0
		_hits_at_watch = hits_taken
	elif attacking:
		_threat_age += delta
	else:
		if _player_was_attacking and target != null and is_instance_valid(target) and not busy:
			# Karanie chybienia: zamach gracza skończył się, a nas nie trafił (uchylenie, blok, za daleko) — kontra.
			var dist_now := Vector2(target.global_position.x - global_position.x, target.global_position.z - global_position.z).length()
			if hits_taken == _hits_at_watch and dist_now <= get_attack_range() + 1.6 and _rng.randf() < 0.35 + aggression_level() * 0.5:
				_counter_window = maxf(_counter_window, _bf("tactics", "counter_window_sec", 0.7))
				punishes_started += 1
				_log(&"punish_whiff")
		_threat_age = INF
	_player_was_attacking = attacking
	# Wypuszczony cios zobowiązuje (kara za chybienie): unik może przerwać tylko ładowanie ciężkiego ataku.
	if wc != null and wc.is_swinging():
		return false
	if _evade_cd > 0.0 or target == null or not is_instance_valid(target) or target.is_dead:
		return false
	var to_p := target.global_position - global_position
	to_p.y = 0.0
	var dist := to_p.length()
	var reserve := float(ev.get("stamina_reserve", StaminaSystem.COST_LIGHT_ATTACK))
	var can_dodge := locomotion.can_dodge() and stamina.current >= locomotion.dodge_cost() + reserve
	var started_attack := _threat_age <= THREAT_WINDOW
	var player_reach := float(ev.get("threat_reach", 2.6))
	var react: Array = ev.get("reaction_sec", [0.06, 0.18])
	var twc := target.weapon_controller as MeleeWeaponController
	# 1. Zamach gracza w zasięgu → unik w bok albo w tył.
	if started_attack and dist <= player_reach and twc != null and not twc.is_ranged_equipped():
		var heavy := twc.is_current_swing_heavy()
		var chance := float(ev.get("heavy_dodge_chance" if heavy else "dodge_chance", 0.35))
		_threat_age = INF  # jeden rzut na zamach
		if _rng.randf() < chance and can_dodge:
			var side := -1.0 if _rng.randf() < 0.5 else 1.0
			var mv := Vector2(side, 0.0) if _rng.randf() < float(ev.get("side_vs_back", 0.7)) else Vector2(0.0, 1.0)
			_plan_evade(mv, _rng.randf_range(float(react[0]), float(react[1])))
		elif not busy and wc != null and wc.can_block() and _guard_cd <= 0.0 and not heavy \
				and _rng.randf() < float(bcfg("tactics").get("guard_react_chance", 0.4)) * (1.2 - aggression_level()) \
				and stamina.current >= CombatTuning.value("block", "stamina_light", 9.0) * 2.0:
			_start_guard(_tr("block", "ai_block_hold_sec", 0.5, 1.2), true)  # prawdziwy blok na zamach (nie na ciężki)
			return false
		elif not busy and not (tactic in [Tactic.WITHDRAW, Tactic.BACKOFF, Tactic.RETREAT]) and _rng.randf() < _bf("tactics", "cover_heavy_chance" if heavy else "cover_chance", 0.45) and _start_cover():
			return true  # bez uniku: odruchowe zasłonięcie się bronią / ramieniem (mózg w tej klatce nie steruje)
		return false
	if busy:
		return false
	# 2. Gracz celuje kuszą w strzelca/przeciwnika → unik w bok.
	if twc != null and twc.is_ranged_equipped() and twc.aiming and dist > 4.0 and dist < float(ev.get("aimed_dodge_range", 32.0)):
		var aim_dir := -target.global_transform.basis.z
		var facing := aim_dir.dot(-to_p / maxf(dist, 0.001))
		if facing > 0.985 and _rng.randf() < float(ev.get("aimed_dodge_chance", 0.35)) * delta * 4.0 \
				and can_dodge:
			_plan_evade(Vector2(-1.0 if _rng.randf() < 0.5 else 1.0, 0.0), _rng.randf_range(float(react[0]), float(react[1])))
			return false
		if facing > 0.985 and _rng.randf() < _bf("tactics", "cover_aimed_chance", 0.3) * delta and _start_cover():
			return true
	# 3. Niskie HP i gracz blisko → unik w tył.
	if current_hp < max_hp * float(ev.get("retreat_hp", 0.3)) and dist < 3.0 \
			and can_dodge and _rng.randf() < 0.5 * delta * 4.0:
		_plan_evade(Vector2(0.0, 1.0), 0.0)
		return false
	# 4. Skrócenie dystansu unikiem do przodu (zamiast sprintu), tylko broń biała, z twarzą do gracza.
	var gap: Array = ev.get("gap_dodge_range", [4.5, 8.0])
	if wc != null and not wc.is_ranged_equipped() and dist >= float(gap[0]) and dist <= float(gap[1]) \
			and _since_seen < 0.35 and (-global_transform.basis.z).dot(to_p / maxf(dist, 0.001)) > 0.9 \
			and can_dodge and locomotion.dodge_charges > 1 and stamina.current >= locomotion.dodge_cost() + reserve * 2.0 \
			and _rng.randf() < float(ev.get("gap_dodge_chance", 0.25)) * delta:
		_plan_evade(Vector2(0.0, -1.0), 0.0)
	return false


func _target_attacking() -> bool:
	if target == null or not is_instance_valid(target):
		return false
	var twc := target.weapon_controller as MeleeWeaponController
	# Sam zamach, nie ładowanie RMB: unik w chwili rozpoczęcia ładowania byłby zmarnowany (i-frames ~0,13 s).
	return twc != null and twc.is_swinging() and not twc.is_ranged_equipped()


func _plan_evade(move_local: Vector2, delay: float) -> void:
	_dashing = false
	_evade_plan_move = move_local
	if delay <= 0.0:
		_start_evade(move_local)
	else:
		_evade_react = delay


func _start_evade(move_local: Vector2) -> void:
	var ev: Dictionary = config().get("evasion", {})
	var cd: Array = ev.get("cooldown_sec", [1.2, 2.4])
	_evade_cd = _rng.randf_range(float(cd[0]), float(cd[1]))
	_evade_react = -1.0
	_heavy_hold = 0.0
	ai.release(&"attack_heavy")
	# Odskok albo unik w trakcie zejścia z zasięgu to jedno działanie („dash”), nie para „withdraw, evade”.
	if _dashing or tactic in [Tactic.WITHDRAW, Tactic.BACKOFF, Tactic.RETREAT]:
		_dashing = false
		if not memory.history.is_empty() and memory.history[-1] == &"withdraw":
			memory.history.remove_at(memory.history.size() - 1)
		_remember(&"dash")
	else:
		_remember(&"evade")
	ai.move = move_local
	ai.tap(&"dodge")
	_evade_hold_move = 0.08
	evades_started += 1


func _try_attack(wc: MeleeWeaponController, busy: bool) -> void:
	if busy or _attack_cd > 0.0 or locomotion.is_evading():
		return
	if stamina.current < wc.light_attack_cost():
		return
	var agg := aggression_level()
	var cd: Array = config().get("attack_cooldown", [0.15, 0.8])
	# Przerwa między atakami: agresywny (wysoki poziom 5–10, odważny charakter) atakuje gęściej.
	_attack_cd = _rng.randf_range(float(cd[0]), float(cd[1])) * lerpf(1.3, 0.55, agg)
	if personality.is_enraged():
		_attack_cd *= float(bcfg("condition").get("rage_cooldown_mult", 0.55))
	_note_attack()
	var heavy_p := cfg_f("heavy_chance", 0.25) + (float(bcfg("condition").get("rage_heavy_bonus", 0.2)) if personality.is_enraged() else 0.0)
	heavy_p *= lerpf(0.8, 1.25, agg)
	var kind := memory.pick({&"light": maxf(1.0 - heavy_p, 0.05), &"heavy": maxf(heavy_p, 0.05)}, _rng)
	var heavy := kind == &"heavy"
	if heavy and wc.equipped_weapon_id == WeaponDatabase.DAGGER:
		ai.tap(&"attack_heavy")  # seria 4 pchnięć sztyletem
		_telegraph_heavy(0.8)
	elif heavy:
		var hold: Array = config().get("heavy_hold_sec", [0.5, 0.9])
		ai.press(&"attack_heavy")
		_heavy_hold = maxf(_rng.randf_range(float(hold[0]), float(hold[1])) * lerpf(1.1, 0.8, agg),
			MeleeWeaponController.MIN_HEAVY_CHARGE_SEC + 0.05)
		_telegraph_heavy(1.0)
	else:
		ai.tap(&"attack_light")
	# Kombinacja: po lekkim ciosie kolejne szybko (liczba z agresji), śledzone przez koniec klipu ciosu.
	_begin_swing(&"heavy" if heavy else &"light")
	_swing_clip = ""
	if not heavy and _combo_left <= 0 and _rng.randf() < agg:
		var cmax := maxi(1, int(bcfg("tactics").get("combo_max", 3)) - 1 + (1 if agg > 0.75 else 0))
		_combo_left = _rng.randi_range(1, cmax)


# --- kara za cios i wycofanie (24.12, uwaga I1; liczby: behaviour.withdraw, TODO(blocker: B264)) ------------------

static func _wd(key: String, fallback: float) -> float:
	return float(bcfg("withdraw").get(key, fallback))


## Wartość klasy (rogue / bandit / thug) z behaviour.withdraw.kinds.
func _kind_f(key: String, fallback: float) -> float:
	var kinds: Dictionary = bcfg("withdraw").get("kinds", {})
	var kind: Dictionary = kinds.get(String(EnemyAppearance.archetype_for_weapon(weapon_id)), {})
	return float(kind.get(key, fallback))


func _kind_range(key: String, lo: float, hi: float) -> Vector2:
	var kinds: Dictionary = bcfg("withdraw").get("kinds", {})
	var r: Array = (kinds.get(String(EnemyAppearance.archetype_for_weapon(weapon_id)), {}) as Dictionary).get(key, [lo, hi])
	return Vector2(float(r[0]), float(r[1]))


## Zasięg broni gracza z zapasem na krok w zamachu [m]; przed kuszą odległość nie chroni, więc 0.
func threat_reach() -> float:
	if not withdrawing or target == null or not is_instance_valid(target):
		return 0.0
	var twc := target.weapon_controller as MeleeWeaponController
	if twc != null and twc.is_ranged_equipped():
		return 0.0
	return MeleeWeaponController.FORWARD_MELEE_REACH + _wd("reach_margin", 0.25)


## Pierścień wyczekiwania (od, do) [m] tuż poza zasięgiem gracza; przed kusznikiem dawny circle_range.
func _ring() -> Vector2:
	var threat := threat_reach()
	if threat <= 0.0:
		var cr: Array = bcfg("tactics").get("circle_range", [2.9, 5.2])
		return Vector2(float(cr[0]), float(cr[1]))
	var m := _kind_range("ring", 0.6, 1.7)
	return Vector2(threat + m.x, threat + m.y)


func _circle_time() -> float:
	var r := _kind_range("circle_sec", 1.0, 2.4)
	return _rng.randf_range(r.x, r.y) * lerpf(1.25, 0.8, aggression_level())


## Czas od ostatniego ciosu kogokolwiek w tego gracza (bez reżysera: własnego).
func _lull() -> float:
	return minf(_since_strike, director.strike_lull()) if director != null else _since_strike


func _note_attack() -> void:
	attacks_started += 1
	_since_strike = 0.0
	ground_left = _kind_f("ground", 6.0)
	if director != null:
		director.note_strike()


## Ustępowanie pola zużywa zapas; wraca po własnym ataku, a powoli także wtedy, gdy gracz nie naciska.
func _tick_ground(delta: float) -> void:
	if brain != Brain.CHASE or target == null or not is_instance_valid(target):
		return
	var away := global_position - target.global_position
	away.y = 0.0
	var dist := away.length()
	if tactic in [Tactic.WITHDRAW, Tactic.BACKOFF, Tactic.RETREAT, Tactic.CIRCLE, Tactic.GUARD, Tactic.BAIT]:
		var v := get_real_velocity()
		ground_left -= maxf(0.0, Vector3(v.x, 0.0, v.z).dot(away / maxf(dist, 0.001))) * delta
	if dist > _ring().y + 1.0:
		ground_left = minf(ground_left + _wd("ground_regen", 0.6) * delta, _kind_f("ground", 6.0))


## Czas odzyskiwania równowagi [s]: broń, ciężki cios i wynik (chybienie najdłużej, trafienie najkrócej).
static func recover_seconds(weapon: StringName, heavy: bool, outcome: StringName) -> float:
	var rc: Dictionary = bcfg("withdraw").get("recover", {})
	var base := float((rc.get("miss_sec", {}) as Dictionary).get(String(weapon), 0.65))
	if heavy:
		base *= float(rc.get("heavy_mult", 1.45))
	match outcome:
		&"hit":
			base *= float(rc.get("hit_mult", 0.3))
		&"block":
			base *= float(rc.get("block_mult", 0.6))
	return base


func _begin_recover(heavy: bool, outcome: StringName) -> void:
	last_recover_sec = recover_seconds(weapon_id, heavy, outcome)
	_recover_t = last_recover_sec
	_combo_left = 0
	recoveries += 1
	ai.release_all()
	_set_tactic(Tactic.RECOVER, _recover_t)
	_log(&"recover_miss" if outcome == &"" else StringName("recover_" + outcome))
	if outcome != &"":
		return
	_vulnerable_t = maxf(_vulnerable_t, _recover_t)
	_evade_react = -1.0
	# Przeciągnięcie za ciosem: końcówka klipu chybienia od okna trafienia, rozciągnięta na czas kary.
	if body_animator != null:
		var clip := body_animator.resolve_behaviour_clip(&"attack_whiff_recover", weapon_id)
		var hit := body_animator.get_behaviour_event_time(clip, "hit")
		if not clip.is_empty() and hit > 0.0:
			var length := body_animator.anim_player.get_animation(clip).length
			_log(&"attack_whiff_recover")
			body_animator.play_action_clip(clip, (length - hit) / _recover_t, false, CharacterAnimator.P_ATTACK, false, hit / length)


## Odzyskiwanie równowagi: bez ruchu, obrotu, bloku, uniku i ataku. Zwraca true, dopóki trwa.
func _tick_recover(delta: float) -> bool:
	if _recover_t <= 0.0:
		return false
	_recover_t -= delta
	ai.release_all()
	_evade_react = -1.0
	_threat_age = INF
	_player_was_attacking = _target_attacking()
	return _recover_t > 0.0


## Po karze: wściekły bywa, że naciera dalej; pozostali schodzą z zasięgu.
func _after_recover(dist: float) -> void:
	if personality.is_enraged() and _rng.randf() < _wd("rage_press_chance", 0.5):
		_enter_press()
	elif dist < _ring().x:
		_begin_withdraw()
	else:
		_set_tactic(Tactic.CIRCLE, _circle_time())


## Zejście z zasięgu broni gracza. kind: WITHDRAW (po ciosie, pod naporem), BACKOFF (z wyboru), RETREAT (brak sił).
func _begin_withdraw(kind: Tactic = Tactic.WITHDRAW) -> void:
	if threat_reach() <= 0.0:
		_set_tactic(Tactic.CIRCLE, _circle_time())
		return
	if ground_left < _wd("min_ground", 0.6):
		_stand_ground(&"ground_spent")
		return
	if _stand_t > 0.0:
		_set_tactic(Tactic.CIRCLE, _circle_time())
		return
	withdrawals += 1
	_log(&"withdraw")
	_set_tactic(kind, _br("tactics", "retreat_sec", 1.0, 2.2) if kind == Tactic.RETREAT else _wd("max_sec", 2.4))
	withdraw_mode = &"step"
	_wd_t = 0.0
	_wd_run_t = 0.0
	_wd_pressed_t = 0.0
	_wd_pick_t = 0.0
	_wd_blocked_t = 0.0
	_wd_dir = Vector3.ZERO
	# Strona powrotu: tam, gdzie mniej sojuszników, inaczej na zmianę, żeby następny cios przyszedł z innego kąta.
	var hint := director.circle_side_hint(self) if director != null else 0.0
	_circle_side = hint if hint != 0.0 else (-_circle_side if _rng.randf() < 0.6 else _circle_side)
	# Odskok (łotr często, bandyta czasem): zostaje siła na cios.
	if _evade_cd <= 0.0 and _rng.randf() < _kind_f("dash_chance", 0.0):
		_dash_away()


## Odskok od gracza zwykłym unikiem (ładunek i stamina jak zawsze): w tył, a gdy tam ciasno, w bok.
func _dash_away() -> bool:
	if not locomotion.can_dodge() or not is_on_floor() \
			or stamina.current < locomotion.dodge_cost() + float((config().get("evasion", {}) as Dictionary).get("stamina_reserve", 7.0)):
		return false
	var to := target.global_position - global_position
	to.y = 0.0
	to = to.normalized()
	var side := Vector3.UP.cross(to) * _circle_side
	var dir := -to if _free_ground(-to, 3.4) else (side if _free_ground(side, 3.4) else (-side if _free_ground(-side, 3.4) else Vector3.ZERO))
	if dir == Vector3.ZERO:
		return false
	var local := global_transform.basis.inverse() * dir
	if body_animator != null:
		body_animator.cancel_action_clip(true)
	_plan_evade(Vector2(local.x, local.z), 0.0)
	_dashing = true
	return true


## Seria trafień: zamiast stać do końca serii, odskakuje, a bez ładunku uniku zasłania się blokiem.
func _escape_streak() -> bool:
	if _rng.randf() >= _kind_f("streak_escape_chance", 0.7):
		return false
	if _dash_away():
		_log(&"escape_dash")
		withdrawals += 1
		_set_tactic(Tactic.WITHDRAW, _wd("max_sec", 2.4))
		withdraw_mode = &"step"
		_wd_t = 0.0
		_wd_run_t = 0.0
		_wd_pressed_t = 0.0
		_wd_blocked_t = 0.0
		return true
	var wc := weapon_controller as MeleeWeaponController
	if wc == null or not wc.can_block():
		return false
	_log(&"escape_guard")
	_start_guard(_tr("block", "ai_block_hold_sec", 0.5, 1.2), true)
	return true


## Wycofanie: kroki twarzą do gracza; gdy gracz naciera, krótki bieg (klasy z run) albo obrona. Kończy się na pierścieniu,
## po limicie czasu i drogi albo pod ścianą.
## Po zejściu z zasięgu: krążenie, wyczekiwanie albo zwód, wybierane z pamięcią działań. Stałe „odejście, krąg,
## natarcie” po każdym ciosie dawało przewidywalny ciąg zachowań.
func _follow_withdraw(dist: float) -> void:
	var opts := {&"circle": 0.55, &"wait": 0.25}
	if dist >= get_attack_range() + 0.8:
		opts[&"bait"] = 0.25
	match memory.pick(opts, _rng, false):
		&"wait":
			_set_tactic(Tactic.WAIT, _br("tactics", "wait_sec", 0.6, 1.5))
		&"bait":
			_bait_player_swung = false
			_set_tactic(Tactic.BAIT, _br("tactics", "bait_sec", 1.2, 2.4))
		_:
			_set_tactic(Tactic.CIRCLE, _circle_time())


func _tactic_withdraw(delta: float, to_goal: Vector3, dist: float, live: bool) -> void:
	if not live or threat_reach() <= 0.0:
		_set_tactic(Tactic.APPROACH, 0.0)
		return
	_wd_t += delta
	var resting := tactic == Tactic.RETREAT
	var ring := _ring()
	var goal := (ring.y if resting else ring.x) + 0.2
	var to_dir := to_goal / maxf(dist, 0.001)
	if dist >= goal:
		_wd_recent = _wd("ranged_after_sec", 1.5)
		withdraw_mode = &""
		if not resting or _tactic_t <= 0.0 or not personality.fatigued:
			_follow_withdraw(dist)
			return
		_turn_toward(to_goal, delta)
		_move_facing(Vector3.UP.cross(to_dir) * _circle_side + separation * 0.6, _kind_f("strafe_speed", 1.7))
		return
	# Gracz chybił tuż obok: widoczny cios w odpowiedzi zamiast dalszego odwrotu.
	if _counter_window > 0.0 and dist <= threat_reach() and withdraw_mode == &"step" and not resting:
		_enter_press()
		if tactic == Tactic.PRESS:
			return
	if ground_left <= 0.0 or (_wd_t > _wd("max_sec", 2.4) and dist < threat_reach()):
		_stand_ground(&"ground_spent")
		return
	var dir := _withdraw_dir(-to_dir, delta)
	var real := get_real_velocity()
	_wd_blocked_t = _wd_blocked_t + delta if dir == Vector3.ZERO or (_wd_t > 0.25 and Vector2(real.x, real.z).length() < 0.5) else 0.0
	if _wd_blocked_t > 0.2:
		_stand_ground(&"cornered")
		return
	# Gracz idzie za nim szybciej niż krok w tył: bieg od razu, zanim znowu będzie w zasięgu.
	var chasing := target.get_real_velocity().dot(-to_dir) > _kind_f("step_speed", 2.6) + 0.5 and dist < ring.x
	_wd_pressed_t = _wd_pressed_t + delta * (2.5 if chasing else 1.0) if dist < threat_reach() or chasing else 0.0
	if withdraw_mode == &"step" and _wd_pressed_t > _wd("press_on_sec", 0.35) + 0.15:
		if _kind_f("run_sec", 0.0) <= 0.0 or ground_left < _wd("run_min_ground", 2.0):
			_stand_ground(&"pressed")
			return
		withdraw_mode = &"run"
		_log(&"withdraw_run")
	if withdraw_mode == &"run":
		_wd_run_t += delta
		_turn_toward(dir, delta)
		_set_move_world(dir + separation * 0.5)
		if _wd_run_t > _kind_f("run_sec", 0.0):
			_stand_ground(&"pressed")
		return
	_turn_toward(to_goal, delta)
	_move_facing(dir + separation * 0.5, _kind_f("step_speed", 2.6))


## Koniec ustępowania (ściana, wyczerpany zapas, napór): przez chwilę nie cofa się, tylko atakuje albo blokuje.
func _stand_ground(reason: StringName) -> void:
	_stand_t = _br("withdraw", "stand_sec", 2.0, 3.2)
	withdraw_mode = &""
	_log(StringName("stand_" + reason))
	var wc := weapon_controller as MeleeWeaponController
	var guard := wc != null and wc.can_block() and stamina.current >= CombatTuning.value("block", "stamina_light", 9.0) * 2.0
	if guard and _rng.randf() < _kind_f("stand_guard_chance", 0.4):
		_start_guard(_tr("block", "ai_block_hold_sec", 0.5, 1.2), false)
		return
	_token_cd = 0.0
	_attack_cd = minf(_attack_cd, 0.1)
	if director == null or director.request_attack_slot(self):
		_set_tactic(Tactic.PRESS, 0.0)
	elif guard:
		_start_guard(_tr("block", "ai_block_hold_sec", 0.5, 1.2), false)
	else:
		_set_tactic(Tactic.CIRCLE, _circle_time())


## Najlepszy wolny kierunek blisko `away` (świat, XZ), odświeżany co pick_sec; ZERO = nie ma dokąd.
func _withdraw_dir(away: Vector3, delta: float) -> Vector3:
	_wd_pick_t -= delta
	if _wd_pick_t > 0.0 and _wd_dir != Vector3.ZERO and _wd_dir.dot(away) > 0.1:
		return _wd_dir
	_wd_pick_t = _wd("pick_sec", 0.2)
	var probe := _wd("run_probe", 3.0) if withdraw_mode == &"run" else _wd("step_probe", 1.6)
	var best := Vector3.ZERO
	var best_score := -INF
	# Schodzi na skos w stronę krążenia (diagonal_deg), żeby następny cios przyszedł z innej strony.
	var wanted := away.rotated(Vector3.UP, -deg_to_rad(_wd("diagonal_deg", 35.0)) * _circle_side)
	for deg: float in [0.0, 30.0, -30.0, 60.0, -60.0, 80.0, -80.0]:
		var d := away.rotated(Vector3.UP, deg_to_rad(deg))
		var score := d.dot(wanted)
		if _wd_dir != Vector3.ZERO:
			score += 0.35 * d.dot(_wd_dir)
		if director != null and director.ally_near(self, global_position + d * probe, 1.3):
			score -= 0.8
		if score > best_score and _free_ground(d, probe):
			best_score = score
			best = d
	_wd_dir = best
	return best


## Czy w kierunku `dir` da się zejść na `dist` m: bez ściany, bez krawędzi i wody (siatka nawigacji ich nie obejmuje).
func _free_ground(dir: Vector3, dist: float) -> bool:
	if not is_inside_tree():
		return true
	var space := get_world_3d().direct_space_state
	var ex: Array[RID] = [get_rid()]
	if target != null and is_instance_valid(target):
		ex.append(target.get_rid())
	var from := global_position + Vector3(0.0, 0.7, 0.0)
	var wall := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + dir * (dist + 0.4), 1, ex))
	if not wall.is_empty() and (wall["normal"] as Vector3).y < 0.6:
		return false
	var end := global_position + dir * dist
	var top := end + Vector3(0.0, 1.6, 0.0)
	var ground := space.intersect_ray(PhysicsRayQueryParameters3D.create(top, end - Vector3(0.0, _wd("max_drop", 1.1) + 0.2, 0.0), 1, ex))
	if ground.is_empty():
		return false
	if nav_map.is_valid() and NavigationServer3D.map_get_iteration_id(nav_map) > 0:
		var here := NavigationServer3D.map_get_closest_point(nav_map, global_position)
		if Vector2(here.x - global_position.x, here.z - global_position.z).length() < 0.8:
			var there := NavigationServer3D.map_get_closest_point(nav_map, ground["position"])
			if Vector2(there.x - end.x, there.z - end.z).length() > 0.45:
				return false
	return true


## Ruch twarzą do celu z dokładną prędkością [m/s] i klipem kroków dobranym do kierunku (stopy bez poślizgu).
func _move_facing(dir: Vector3, speed: float) -> void:
	var d := Vector3(dir.x, 0.0, dir.z)
	if d.length_squared() < 0.0025 or speed < 0.05:
		ai.move = Vector2.ZERO
		return
	_set_move_world(d.normalized())
	if locomotion is EnemyLocomotion:
		(locomotion as EnemyLocomotion).move_cap = speed
	var key := EnemyFootwork.key_for(ai.move)
	_style_walk = key
	_style_run = key


## Zapowiedź ciężkiego ataku: tylko licznik (zamach w animacji zostaje). Połysk i światło usunięte
## decyzją użytkownika 23.12; dźwięki zapowiedzi gra TelegraphAudio wg okna trafienia.
func _telegraph_heavy(_strength: float) -> void:
	telegraphs_started += 1


## Najprostsza droga: ścieżka z NavigationServer3D (gdy mapa jest gotowa), inaczej wprost do celu.
func _steer_dir(goal: Vector3, dist: float, live: bool) -> Vector3:
	var dir := goal - global_position
	dir.y = 0.0
	dir = dir.normalized() if dir.length_squared() > 0.0001 else -global_transform.basis.z
	var direct_ok := live and dist < 4.0
	if not direct_ok and nav_map.is_valid() and NavigationServer3D.map_get_iteration_id(nav_map) > 0:
		if _repath <= 0.0 or _path.is_empty() or _path_goal.distance_to(goal) > 2.0:
			_path = NavigationServer3D.map_get_path(nav_map, global_position, goal, true)
			_path_idx = 0
			_path_goal = goal
			_repath = _rng.randf_range(0.4, 0.7)
		# Cel poza wypieczonym obszarem (np. gracz daleko): ścieżka kończy się na krawędzi siatki — przy
		# jej końcu dalej wprost do celu, zamiast krążyć przy krawędzi.
		# Gdy sama postać też jest poza siatką (ścieżka zaczyna się daleko od niej), siatka nic nie daje — wprost.
		var goal_off := not _path.is_empty() and Vector2(_path[-1].x - goal.x, _path[-1].z - goal.z).length() > 2.0
		var start_off := not _path.is_empty() and Vector2(_path[0].x - global_position.x, _path[0].z - global_position.z).length() > 1.5
		var edge_end := goal_off and (start_off \
				or Vector2(_path[-1].x - global_position.x, _path[-1].z - global_position.z).length() < 3.0)
		while not edge_end and _path_idx < _path.size():
			var w := _path[_path_idx] - global_position
			w.y = 0.0
			if w.length() > 0.9:
				dir = w.normalized()
				break
			_path_idx += 1
	dir += separation
	if _unstick_time > 0.0:
		dir = dir.rotated(Vector3.UP, _unstick_side * 1.1)
	dir.y = 0.0
	return dir.normalized() if dir.length_squared() > 0.0001 else -global_transform.basis.z


## Zablokowany (ściana, inny przeciwnik): podskok tym samym skokiem co gracz i obejście bokiem.
func _update_stuck(delta: float, moving: bool) -> void:
	if _unstick_time > 0.0:
		_unstick_time -= delta
	var real := get_real_velocity()
	if moving and Vector2(real.x, real.z).length() < 0.6 and is_on_floor():
		_stuck_time += delta
		if _stuck_time > 0.35 and _stuck_time - delta <= 0.35 and _try_vault_or_climb():
			_stuck_time = 0.0
			return
		if _stuck_time > 0.7:
			_stuck_time = 0.0
			_unstick_time = 0.8
			_unstick_side = -1.0 if _rng.randf() < 0.5 else 1.0
			ai.tap(&"jump")
			_repath = 0.0
	else:
		_stuck_time = maxf(0.0, _stuck_time - delta)


## Niska przeszkoda przed postacią (kolano zablokowane, klatka wolna): przeskok (vault_low) albo wspięcie
## (climb_up) — podskok o wysokość przeszkody i ruch do przodu z klipem; wyższa — dotychczasowe obejście.
func _try_vault_or_climb() -> bool:
	if not is_inside_tree() or locomotion.is_evading():
		return false
	var env := bcfg("environment")
	var fwd := -global_transform.basis.z
	var dist := float(env.get("probe_dist", 0.75))
	var space := get_world_3d().direct_space_state
	var ex: Array[RID] = [get_rid()]
	if target != null and is_instance_valid(target):
		ex.append(target.get_rid())
	var knee := global_position + Vector3(0.0, float(env.get("knee_height", 0.35)), 0.0)
	var hk := space.intersect_ray(PhysicsRayQueryParameters3D.create(knee, knee + fwd * dist, 1, ex))
	if hk.is_empty():
		return false
	var chest := global_position + Vector3(0.0, float(env.get("chest_height", 1.45)), 0.0)
	if not space.intersect_ray(PhysicsRayQueryParameters3D.create(chest, chest + fwd * (dist + 0.3), 1, ex)).is_empty():
		return false
	var face := hk["position"] as Vector3
	var top_from := Vector3(face.x, global_position.y, face.z) + fwd * 0.12 + Vector3(0.0, float(env.get("climb_max", 1.4)) + 0.3, 0.0)
	var ht := space.intersect_ray(PhysicsRayQueryParameters3D.create(top_from, top_from + Vector3(0.0, -2.5, 0.0), 1, ex))
	if ht.is_empty():
		return false
	var h := (ht["position"] as Vector3).y - global_position.y
	if h < 0.2 or h > float(env.get("climb_max", 1.4)):
		return false
	var key := &"vault_low" if h <= float(env.get("vault_max", 0.95)) else &"climb_up"
	if not stamina.try_consume(action_cost(String(key))):
		return false
	velocity.y = sqrt(2.0 * PlayerController.DEFAULT_GRAVITY * (h + 0.3))
	_leap_vel = fwd * float(env.get("climb_forward_speed", 2.2))
	_leap_t = 2.0 * velocity.y / PlayerController.DEFAULT_GRAVITY
	_act(key, CharacterAnimator.P_EVADE, 0.0)
	return true


func _turn_toward(dir: Vector3, delta: float) -> void:
	if dir.length_squared() < 0.0001:
		return
	var yaw := atan2(-dir.x, -dir.z)
	var diff := wrapf(yaw - rotation.y, -PI, PI)
	var step := cfg_f("turn_speed", 7.5) * delta
	rotation.y += clampf(diff, -step, step)


## Kierunek w świecie → wektor ruchu w osiach postaci (jak Input.get_vector: y < 0 = przód).
func _set_move_world(dir: Vector3) -> void:
	var local := global_transform.basis.inverse() * Vector3(dir.x, 0.0, dir.z)
	ai.move = Vector2(local.x, local.z).limit_length(1.0)


func _set_brain(b: Brain) -> void:
	if brain == b:
		return
	brain = b
	brain_changed.emit(int(b))




# --- ruch z klipów, otoczenie, zdarzenia animacji -------------------------------------------------------

## Przemieszczenie kapsuły: root_travel bieżącego klipu (szarża, cofnięcie, przeskok) albo lot ataku z wyskoku.
## Nie wchodzi w cel (MIN_STANDOFF), kolizje przez move_and_slide.
func _update_root_motion(delta: float) -> void:
	var rm := Vector3.ZERO
	if body_animator != null:
		rm = global_transform.basis * body_animator.get_root_motion_local()
	if _leap_t > 0.0:
		_leap_t -= delta
		rm += _leap_vel
		if _leap_t <= 0.0 or (is_on_floor() and _leap_t < 0.4):
			_leap_t = 0.0
			_leap_vel = Vector3.ZERO
	if rm.length_squared() > 0.0001:
		ai.move = Vector2.ZERO
		if target != null and is_instance_valid(target):
			var to := target.global_position - global_position
			to.y = 0.0
			var fwd_part := rm.dot(to.normalized()) if to.length() > 0.01 else 0.0
			if to.length() < MIN_STANDOFF + 0.25 and fwd_part > 0.0:
				rm -= to.normalized() * fwd_part
	# Spowolnienie ze statusu (Wychłodzenie) działa też na ruch z klipu.
	root_motion_velocity = Vector3(rm.x, 0.0, rm.z) * status_speed_scale


## Po ruchu: koniec uniku (okazja do kontry), zeskok z krawędzi.
func _after_move(_delta: float) -> void:
	if _swing_key != &"" and _swing_clip.is_empty() and body_animator != null:
		var swc := weapon_controller as MeleeWeaponController
		if swc != null and swc.is_swinging():
			_swing_clip = body_animator.get_current_clip()
		elif swc != null and not swc.is_busy_attacking() and not ai.just_pressed(&"attack_light") and not ai.is_pressed(&"attack_heavy") and not ai.just_pressed(&"attack_heavy"):
			_swing_key = &""
	var evading := locomotion.is_evading()
	if _was_evading and not evading and target != null and is_instance_valid(target):
		var twc := target.weapon_controller as MeleeWeaponController
		if twc != null and (twc.is_swinging() or _player_was_attacking):
			_open_counter_window()
	_was_evading = evading
	var on_floor := is_on_floor()
	if _was_on_floor_ai and not on_floor and velocity.y <= 0.05 and _leap_t <= 0.0 and is_inside_tree():
		var env := bcfg("environment")
		var q := PhysicsRayQueryParameters3D.create(global_position + Vector3(0.0, 0.2, 0.0), global_position + Vector3(0.0, -3.5, 0.0), 1, [get_rid()])
		var hit := get_world_3d().direct_space_state.intersect_ray(q)
		var drop := 3.5 if hit.is_empty() else global_position.y - (hit["position"] as Vector3).y
		if drop >= float(env.get("jump_down_min", 1.1)) and body_animator != null:
			_act(&"jump_down", CharacterAnimator.P_EVADE, 0.0)
	_was_on_floor_ai = on_floor
	# Ruch nóg przy klipie w miejscu (idle/taktyka bez root_travel) ślizgałby stopy: klip ustępuje lokomocji.
	if body_animator != null and body_animator.is_playing_action_clip() and ai.move.length() > 0.05 \
			and body_animator.current_priority >= 0 and body_animator.current_priority <= CharacterAnimator.P_TACTICAL \
			and body_animator.get_root_motion_local() == Vector3.ZERO:
		body_animator.cancel_action_clip()


func _open_counter_window() -> void:
	_counter_window = _bf("tactics", "counter_window_sec", 0.7)
	_log(&"counter_ready")


## Trafienie z MeleeWeaponController.hit_info: tylko realne obrażenia. Cios unikniony go nie wysyła, więc zostaje chybieniem.
func _on_my_hit_landed(info: Dictionary) -> void:
	if info.get("kind", &"") != &"melee":
		return
	var victim := info.get("target") as PlayerController
	if victim != null and victim.last_block_result in [&"block", &"perfect_block"]:
		if _swing_outcome == &"":
			_swing_outcome = &"block"
		return
	_swing_outcome = &"hit"
	if _swing_key == &"kick" and target != null and is_instance_valid(target):
		target.knockback(global_position, PlayerController.HIT_PUSH_HEAVY, false)


func _on_behaviour_event(event_name: StringName, _clip: String) -> void:
	match event_name:
		&"commit":
			if _swing_key == &"attack_special":
				_special_commit = true
				hyper_armor = true
		&"impact":
			if _swing_key == &"attack_slam":
				_log(&"slam_impact")
		&"recover":
			hyper_armor = false


## Koniec klipu ataku: następny cios kombinacji albo kara za cios (odzyskiwanie równowagi), po niej wycofanie.
func _on_action_clip_finished(clip: String) -> void:
	if is_dead or _swing_key == &"" or clip != _swing_clip:
		return
	var key := _swing_key
	_swing_key = &""
	hyper_armor = false
	_special_commit = false
	if key == &"light" and _combo_left > 0 and _swing_outcome != &"":
		_combo_left -= 1
		_attack_cd = _br("tactics", "combo_gap_sec", 0.05, 0.18)
		return
	_begin_recover(key != &"light" and key != &"counter_attack" and key != &"kick", _swing_outcome)


func _on_behaviour_finished(key: StringName, _clip: String) -> void:
	if key == &"greet":
		_greet_partner = null


# --- reakcje i śmierć (wspólny kontrakt PlayerController.take_hit) -------------------------------

## Trafienie: zapamiętuje kierunek, źródło i rodzaj ciosu (bełt, sparowany) dla wyboru reakcji i śmierci.
func take_hit(damage: float, from_attacker_id: int, is_heavy: bool, direction: Vector3, attacker: Node = null, is_melee: bool = true) -> Dictionary:
	_last_hit_dir = direction
	_last_attacker = attacker
	_last_hit_heavy = is_heavy
	var awc: MeleeWeaponController = (attacker as PlayerController).weapon_controller as MeleeWeaponController if attacker is PlayerController else null
	_last_hit_bolt = not is_melee and (awc == null or awc.is_ranged_equipped())
	_last_hit_from = (attacker as Node3D).global_position if attacker is Node3D else Vector3.INF
	return super.take_hit(damage, from_attacker_id, is_heavy, direction, attacker, is_melee)


## Reakcja wg równowagi (EnemyPoise): kierunkowe lekkie trafienie, zachwianie, cofnięcie, przyklęk,
## powalenie / odrzut ze wstawaniem. Pancerz ataku specjalnego
## po `commit` (obrażenia tak, reakcja nie).
func _on_hit_taken(_damage: float, is_heavy: bool) -> void:
	hits_taken += 1
	alertness.on_damaged(self)
	_flash_time = HIT_FLASH_DURATION
	_set_flash(1.0)
	_wake_up()
	# Trafiony od razu wie, skąd przyszedł cios.
	var p := _find_player()
	if p != null and not p.is_dead:
		target = p
		last_known_pos = p.global_position
		_since_seen = 0.0
		awareness = 1.0
		if brain != Brain.CHASE:
			_spotted_once = true
			_set_brain(Brain.CHASE)
			_set_tactic(Tactic.APPROACH, 0.0)
	if hyper_armor:
		_log(&"hyper_armor")
		return
	var wc := weapon_controller as MeleeWeaponController
	_interrupt_weapon_switch()
	if wc != null:
		wc.interrupt_attack()
	ai.release_all()
	_heavy_hold = 0.0
	_evade_react = -1.0  # trafienie przerywa zaplanowany unik
	_cover_t = 0.0  # i zasłanianie się (reakcja na trafienie ma pierwszeństwo)
	_swing_key = &""
	_leap_t = 0.0
	_leap_vel = Vector3.ZERO
	_combo_left = 0
	_recover_t = 0.0
	_hit_streak = _hit_streak + 1 if _since_hit < _wd("streak_gap_sec", 1.2) else 1
	_since_hit = 0.0
	_wd_after_hit = true  # po reakcji schodzi z zasięgu (szansa wg klasy)
	if tactic in [Tactic.PRESS, Tactic.RECOVER, Tactic.WITHDRAW, Tactic.BACKOFF, Tactic.GUARD, Tactic.BAIT, Tactic.WAIT]:
		_set_tactic(Tactic.APPROACH, 0.0)
	if tactic == Tactic.WINDUP_SPECIAL or tactic == Tactic.WINDUP_CHARGE or tactic == Tactic.CHARGE_RUN:
		_log(&"windup_interrupted")
		_set_tactic(Tactic.APPROACH, 0.0)
	var stun: Dictionary = config().get("stun_sec", {})
	var base_stun := float(stun.get("heavy" if is_heavy else "light", 0.7 if is_heavy else 0.35))
	base_stun *= clampf(0.7 + 0.3 * _hit_weight(), 0.8, 1.4)  # cięższa broń = dłuższe ogłuszenie
	if _down_t > 0.0:
		return  # leży / ogłuszony: obrażenia bez nowej reakcji
	var pc := bcfg("poise")
	var side := EnemyPoise.hit_side(_last_hit_dir, -global_transform.basis.z)
	if _last_hit_from != Vector3.INF:
		side = EnemyPoise.hit_side(global_position - _last_hit_from, -global_transform.basis.z)
	var kind := &"bolt" if _last_hit_bolt else (&"heavy" if is_heavy else &"light")
	var key := poise.add_hit(kind, side, personality.fatigued or _vulnerable_t > 0.0, pc, _rng.randf(), _hit_weight())
	last_reaction = key
	_log(key)
	var dur := 0.0
	match key:
		&"knockdown_back", &"knockdown_front", &"knockback":
			if key == &"knockback" and _last_hit_from != Vector3.INF:
				knockback(_last_hit_from, float(pc.get("knockback_strength", 7.5)), false)
			var kd_opts := {"hold": true}
			# 23.12: część powaleń gra upadek z klipów śmierci (na kolana, zachwianie), z którego postać wstaje.
			if key != &"knockback" and body_animator != null and _rng.randf() < _bf("poise", "collapse_clip_chance", 0.45):
				var cc := body_animator.pick_collapse_clip(key, weapon_id)
				if not cc.is_empty():
					kd_opts["clip"] = cc
					_log(&"collapse")
			dur = body_animator.play_behaviour(key, CharacterAnimator.P_KNOCKDOWN, weapon_id, kd_opts) if body_animator != null else 0.0
			if dur <= 0.0 and key == &"knockback" and body_animator != null:
				# Brak klipu odrzutu: odrzut siłą zostaje, upadek na plecy zamiast niego.
				key = &"knockdown_back"
				dur = body_animator.play_behaviour(key, CharacterAnimator.P_KNOCKDOWN, weapon_id, {"hold": true})
			if dur <= 0.0 and body_animator != null:
				dur = body_animator.play_reaction(&"hit_heavy", weapon_id)
			_down_key = key
			_down_t = maxf(dur, 0.6) + _br("poise", "down_sec", 0.9, 1.5)
			return
		&"stagger", &"pushback", &"kneel_hit":
			dur = body_animator.play_behaviour(key, CharacterAnimator.P_HIT, weapon_id) if body_animator != null else 0.0
			if dur <= 0.0 and body_animator != null:
				dur = body_animator.play_reaction(&"hit_heavy", weapon_id)
			var rec := body_animator.get_behaviour_event_time(body_animator.get_current_clip(), "recover") if body_animator != null else -1.0
			_stun = maxf(base_stun, (rec if rec > 0.0 else dur * 0.8))
		_:
			var played := 0.0
			if key != &"hit_light" and key != &"hit_heavy" and body_animator != null:
				played = body_animator.play_behaviour(key, CharacterAnimator.P_HIT, weapon_id)
			if played <= 0.0 and body_animator != null:
				body_animator.play_reaction(&"hit_heavy" if is_heavy else &"hit_light", weapon_id)
			_stun = base_stun
	# Długa seria bez przerwy nie trzyma wroga w ogłuszeniu bez końca: krótsze ogłuszenie daje szansę się wyrwać.
	if _hit_streak > int(_wd("streak_escape", 2.0)) and key != &"kneel_hit":
		_stun = minf(_stun, _wd("streak_stun_sec", 0.3))
		return
	# Ból: chwytanie zranionego miejsca po trafieniu, gdy HP nisko.
	if personality.in_pain and _rng.randf() < _bf("stun", "pain_chance", 0.35) and body_animator != null:
		_log(&"pain")
		body_animator.append_chain({"key": "pain", "priority": CharacterAnimator.P_HIT, "weapon": weapon_id})
		_stun += 0.5
	# Utrata i odzyskanie równowagi po zachwianiu przy zmęczeniu.
	if key == &"stagger" and personality.fatigued and body_animator != null:
		body_animator.append_chain({"key": "balance_recover", "priority": CharacterAnimator.P_HIT, "weapon": weapon_id})


## Siła uderzenia: waga broni atakującego (sztylet < miecz 1H < miecz 2H < topór), krytyk ×1,25 (ciężki cios ma własny impet w poise);
## wyższy poziom przeciwnika (5–10) = większa odporność na zachwianie (do −35%).
func _hit_weight() -> float:
	var w := attacker_impact(_last_attacker, "weight")
	if _last_attacker != null and "weapon_controller" in _last_attacker:
		var awc: Variant = _last_attacker.get("weapon_controller")
		if awc != null and "last_hit_was_crit" in awc and bool(awc.get("last_hit_was_crit")):
			w *= 1.25
	var resist := 1.0 + clampf(float(enemy_level - 5) / 5.0, 0.0, 1.0) * 0.5
	return w / resist


## Zwraca true, gdy postać jest w reakcji (leży, ogłuszona, chwieje się) i mózg nie steruje.
func _tick_reaction(delta: float) -> bool:
	if _down_t > 0.0:
		_down_t -= delta
		ai.release_all()
		if _down_t <= 0.0:
			var gk := &"getup_front" if _down_key == &"knockdown_front" else &"getup_back"
			_log(gk)
			var d := body_animator.play_behaviour(gk, CharacterAnimator.P_KNOCKDOWN, weapon_id) if body_animator != null else 0.0
			if d <= 0.0 and body_animator != null:
				body_animator.cancel_action_clip(true)
			var rise := body_animator.get_behaviour_event_time(body_animator.get_current_clip(), "recover") if body_animator != null and d > 0.0 else -1.0
			_stun = rise if rise > 0.0 else maxf(d, 0.3)
			_vulnerable_t = _stun + _bf("poise", "getup_vulnerable_sec", 0.45)
			_down_key = &""
		return true
	if _stun > 0.0:
		_stun -= delta
		ai.release_all()
		return true
	if _cover_t > 0.0:
		_cover_t -= delta
		ai.release_all()
		return true
	if _vulnerable_t > 0.0:
		# Chwila po wstaniu: bez uników (bezbronny), ale może iść i atakować.
		_evade_cd = maxf(_evade_cd, _vulnerable_t)
	return false


## Powalony, ogłuszony albo w reakcji na trafienie (zapowiedź ataku milknie).
func is_out_of_action() -> bool:
	return _down_t > 0.0 or _stun > 0.0


func _die() -> void:
	super._die()
	if telegraph != null:
		telegraph.silence()
	alertness.on_damaged(self)
	_set_brain(Brain.DEAD)
	ai.release_all()
	root_motion_velocity = Vector3.ZERO
	_down_t = 0.0
	_recover_t = 0.0
	_cover_t = 0.0
	switch_phase = &""
	if is_in_group(team_group):
		remove_from_group(team_group)
	collision_layer = 0  # gracz i broń przechodzą przez ciało; maska 1 trzyma je na ziemi
	collision_mask = 1
	corpse_time = 0.0
	if body_animator != null:
		# Kierunek siły ciosu w osiach postaci (x prawo, y przód) i siła: wybór upadku.
		var push := _last_hit_dir
		if _last_hit_from != Vector3.INF:
			push = global_position - _last_hit_from
		var local := global_transform.basis.inverse() * Vector3(push.x, 0.0, push.z)
		_log(&"death")
		body_animator.clear_look_target()
		body_animator.stop_overlay(0.0)
		# 23.12: ciało jako ragdoll pchnięty w kierunku ciosu; klip śmierci tylko, gdy szkielet nie ma kości.
		var dc := bcfg("death")
		var heavy := _last_hit_heavy and not _last_hit_bolt
		var flat := Vector3(push.x, 0.0, push.z)
		var dir := flat.normalized() if flat.length_squared() > 0.0001 else global_transform.basis.z
		var strength := float(dc.get("ragdoll_impulse_heavy" if heavy else "ragdoll_impulse", 4.5 if heavy else 2.2))
		var impulse := dir * strength + Vector3.UP * float(dc.get("ragdoll_lift", 0.6))
		if not bool(dc.get("ragdoll", true)) or not body_animator.start_ragdoll(impulse):
			body_animator.play_death(Vector2(local.x, -local.z), heavy, weapon_id, _bf("death", "twitch_chance", 0.2))


## Strój przeciwnika pod wspólnym szkieletem; zmienia się razem z bronią (także przy odrodzeniu z puli).
func _setup_appearance() -> void:
	if body_animator == null or body_animator.skeleton == null:
		return
	appearance.attach(body_animator.skeleton)
	var wc := weapon_controller as MeleeWeaponController
	if wc != null:
		wc.weapon_equipped.connect(appearance.apply)
		appearance.apply(wc.equipped_weapon_id)


func _attach_hit_flash() -> void:
	if _flash_mat == null and ResourceLoader.exists(HIT_FLASH_SHADER_PATH):
		_flash_mat = ShaderMaterial.new()
		_flash_mat.shader = load(HIT_FLASH_SHADER_PATH) as Shader
	if _flash_mat == null or body_animator == null or body_animator.rig_instance == null:
		return
	var stack: Array[Node] = [body_animator.rig_instance]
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


## HUD (claude/hud.md): pasek życia nad głową, gdy przeciwnik ściga, walczy albo szuka gracza.
func is_in_combat() -> bool:
	return not is_dead and (brain == Brain.CHASE or brain == Brain.SEARCH)
