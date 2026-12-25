class_name MeleeWeaponController
extends Node3D

## Kontroler walki bronią białą w dłoni postaci (Z3.2, Z3.3, Z3.5, dokument-projektowy.md sekcje 3 i 4):
## - przypina model broni .glb do kości prawej dłoni (także sztylet: jeden, decyzja użytkownika 23.12),
## - aktywuje hitboxy wyłącznie w oknach animacji z data/anim_map.json (Z3.2),
## - używa DamageCache (Z1.2) i ComboTracker (Z1.3),
## - obsługuje minimalne ładowanie RMB 0.45 s ze zwrotem staminy (O3), automatyczny cios po spadku staminy do 0,
##   serię 4 ciosów RMB sztyletu (O2, O10), zamaszysty cios od góry topora (O1) i pchnięcie mieczy,
## - blok (Shift): uniesienie bez ochrony, garda, opuszczenie i przerwa (W2); moment wciśnięcia nie daje żadnej
##   premii ani kontry (parry usunięte 24.12 — W3, decyzja użytkownika),
## - seria trzyma się pierwszego celu, dopóki jest w zasięgu i łuku (W4), więc combo nie skacze między sąsiadami,
## - obsługuje broń dystansową (kusza, B20): LPM strzał, PPM celowanie, R / automatyczne przeładowanie,
##   bełty w BoltProjectiles; trafienie bełtem idzie przez ten sam take_hit, combo i mnożnik obrażeń.

signal weapon_equipped(weapon_id: StringName)
signal weapon_charge_changed(active: bool, ratio: float)
signal weapon_hit_landed(damage: float, is_heavy: bool)
## HUD (claude/hud.md): dane trafienia — {target: Node, position: Vector3, damage: float (faktycznie zadane), heavy, crit,
## weak (chybiony timing albo cios osłabiony blokiem/redukcją), combo: int, kind: &"melee"/&"bolt",
## backstab: &""/&"behind"/&"unaware"}.
signal hit_info(info: Dictionary)
## HUD: żywioły i krwawienie z perków. amount > 0: obrażenia; amount = 0: efekt właśnie nałożony.
## kind: &"ice", &"fire", &"bleed", &"freeze", &"slow", &"explosion".
@warning_ignore("unused_signal")  # emituje StatusEffectSystem
signal elemental_damage(target: Node, kind: StringName, amount: float)
## Stan broni dystansowej dla HUD (celownik, przeładowanie).
## Broń zablokowana przez zbyt niską Siłę (Zdolności.md; progi TODO(blocker: B35)).
signal weapon_locked(weapon_id: StringName, strength_required: int)
signal ranged_state_changed(equipped: bool, loaded: bool, reloading: bool, reload_ratio: float, aiming: bool)
signal projectile_fired(origin: Vector3, direction: Vector3)
## Blok (Shift): zmiana stanu i wynik pochłoniętego ciosu (kind: &"block", &"guard_break").
signal block_changed(active: bool)
signal block_resolved(kind: StringName, attacker: Node, stamina_cost: float)
## Stamina spadła do zera w trzymanym bloku: garda opada sama (to jeszcze nie jest złamanie).
signal guard_exhausted

const MIN_HEAVY_CHARGE_SEC: float = 0.45
const FULL_HEAVY_CHARGE_VISUAL_SEC: float = 0.90
const DEFAULT_HITBOX_RADIUS: float = 0.24
const FORWARD_MELEE_REACH: float = 2.35

@export var initial_weapon_id: StringName = WeaponDatabase.SWORD_2H

const PICKUP_RANGE: float = 2.2

var equipped_weapon_id: StringName = &""
var damage_cache: CombatFormulas.DamageCache = CombatFormulas.DamageCache.new()
var combo_tracker: CombatFormulas.ComboTracker = CombatFormulas.ComboTracker.new()

var hitbox_active: bool = false
var active_hit_window_index: int = -1
var look_sway_accumulator: Vector2 = Vector2.ZERO

var _player: PlayerController = null
var _animator: CharacterAnimator = null
var _feedback: CombatFeedback = null

var _right_weapon_node: Node3D = null
var _right_hitbox: Area3D = null

var _charging_heavy: bool = false
var _charge_elapsed: float = 0.0
var _swing_in_progress: bool = false
var _current_swing_is_heavy: bool = false
var _current_swing_timing_ok: bool = true
var _hit_records_in_window: Dictionary = {}
## Cel, któremu bieżące okno trafienia liczy combo (0 = jeszcze nikt).
var _window_target: int = 0
## 24.12 (szybka walka): bufor wejścia, okna anulowania, blok pod Shiftem.
## blocking: Shift trzyma gardę (także w trakcie uniesienia); chroni dopiero is_guard_up().
var blocking: bool = false
var _block_t: float = 0.0
var perfect_block_count: int = 0
## Czas [s] do ponownego uniesienia bloku (opuszczanie + przerwa).
var block_cooldown_t: float = 0.0
var _block_buffer_t: float = 0.0
var guard_broken_t: float = 0.0
var block_absorbed_count: int = 0
var guard_break_count: int = 0
## Stamina schodzi tylko za zablokowany cios (try_block_incoming). Po wyczerpaniu blok dopiero powyżej block.reraise_stamina,
## a przez block.exhausted_sec frontalny cios w opuszczoną gardę ją łamie. TODO(blocker: B46)
var guard_exhausted_lock: bool = false
var exhausted_guard_t: float = 0.0
var guard_exhausted_count: int = 0
## Poza bloku (IK rąk i broni), tworzona przy pierwszym bloku.
var block_pose: BlockPoseModifier = null
var buffered_action: StringName = &""
var _buffer_t: float = 0.0
var _swing_clip_name: String = ""
var _swing_cancel_frac: float = -1.0
var _swing_end_frac: float = -1.0
var early_finish_count: int = 0
var _block_latch: bool = false
var chain_cancel_count: int = 0
## Hak 22.12 (zachowania AI): próg cos kąta stożka trafień przed postacią (0,45 = dotychczasowy przód;
## -1 = dookoła, np. atak z obrotu i uderzenie w ziemię). Wraca do 0,45 po końcu zamachu.
var _swing_arc_dot: float = 0.45
var _weapon_cycle_order: Array[StringName] = [
	WeaponDatabase.DAGGER,
	WeaponDatabase.SWORD_1H,
	WeaponDatabase.SWORD_2H,
	WeaponDatabase.AXE,
	WeaponDatabase.CROSSBOW,
]

# --- broń dystansowa (kusza) — parametry w data/weapons.json, TODO(blocker: B25) ---
## Bełt założony (kusza zostaje naładowana także po zmianie broni).
var bolt_loaded: bool = true
var reloading: bool = false
var reload_elapsed: float = 0.0
var aiming: bool = false
## Płynne wejście w celowanie 0..1 (zoom kamery, rozrzut, postawa).
var aim_weight: float = 0.0
var shots_fired: int = 0
## Mnożnik czasu przeładowania (przeciwnik AI: ranged.reload_scale z data/ai_enemies.json).
var reload_time_scale: float = 1.0
## Hak 22.12 (perki): ostatnie trafienie — obrażenia po zdolnościach/perkach i czy było krytyczne.
var last_delivered_damage: float = 0.0
var last_hit_was_crit: bool = false
var last_backstab: StringName = &""
var _swing_hits_landed: int = 0
var _equipped_ranged: bool = false
var _fire_recover: float = 0.0
var _auto_reload_pending: bool = false
var _pose_clip: String = ""
var _ranged_rng := RandomNumberGenerator.new()
var _xbow_bolt: Node3D = null
var _xbow_string_drawn: Node3D = null
var _xbow_string_rest: Node3D = null
var _xbow_muzzle: Node3D = null
## 23.12: broń i ręce gracza nie przenikają świata (ViewModel), kusza ustawiana w układzie kamery.
const ViewModel := preload("res://scripts/combat/viewmodel.gd")
const CrossbowFpp := preload("res://scripts/animation/crossbow_fpp_modifier.gd")
var _xbow_fpp: CrossbowFpp = null
var _last_ranged_state: Array = []


func _ready() -> void:
	_player = get_parent() as PlayerController
	if _player != null:
		_animator = _player.get_node_or_null("FPPBody") as CharacterAnimator
		_feedback = _player.get_node_or_null("CombatFeedback") as CombatFeedback
		_player.weapon_switch_requested.connect(cycle_next_weapon)
		_player.weapon_slot_requested.connect(select_weapon_slot)
		_player.interact_requested.connect(_try_interact_pickup)

	if _animator != null:
		_animator.hit_window_changed.connect(_on_animator_hit_window_changed)
		_animator.action_clip_finished.connect(_on_animator_action_finished)

	_ranged_rng.seed = 104729 + (_player.attacker_id if _player != null else 0)
	if _is_fpp_view():
		ViewModel.apply_to_body(_animator.rig_instance)
	if not initial_weapon_id.is_empty() and WeaponDatabase.has_weapon(initial_weapon_id):
		equip_weapon(initial_weapon_id)


func _physics_process(delta: float) -> void:
	look_sway_accumulator = look_sway_accumulator.lerp(Vector2.ZERO, minf(1.0, delta * 12.0))

	guard_broken_t = maxf(0.0, guard_broken_t - delta)
	_tick_combo_timeout(delta)
	_tick_block_stamina(delta)
	_handle_combat_inputs(delta)
	_tick_swing_trim()

	# Odśwież stan okna trafienia bezpośrednio z animatora.
	if _animator != null:
		var w_idx := _animator.get_active_hit_window_index()
		if w_idx != active_hit_window_index:
			_set_hit_window_state(w_idx >= 0, w_idx)

	# Wykrywanie trafień działa WYŁĄCZNIE podczas aktywnego zamachu wewnątrz okna animacji (Z3.2).
	if hitbox_active and _swing_in_progress:
		_poll_active_hitboxes()


## Combo gracza wygasa po hud.combo_timeout_sec bez trafienia (hud.md, decyzja 23.12; drugi warunek — inny
## wróg — w ComboTracker). Zamach w locie nie traci combo przed trafieniem. TODO(blocker: B190) przeciwnicy AI
## zostają przy starej zasadzie (tylko zmiana celu): decyzja dotyczyła combo gracza.
func _tick_combo_timeout(delta: float) -> void:
	if _player == null or _player.team_group != &"player":
		return
	var timeout := CombatTuning.value("hud", "combo_timeout_sec", 3.0)
	if combo_tracker.tick(delta, timeout, _swing_in_progress):
		combo_tracker.reset()


func _emit_hit_info(target: Node3D, res: Dictionary, heavy: bool, combo: int, timing_ok: bool, kind: StringName, pos: Vector3) -> void:
	var outcome := StringName(res.get("reaction", &""))
	var dealt := float(res.get("dealt", res.get("damage", last_delivered_damage)))
	if outcome == &"avoided" or dealt <= 0.0:
		return
	if _player != null:
		_player.note_hit_dealt(heavy, outcome == &"blocked")
	hit_info.emit({
		"target": target, "position": pos, "damage": dealt, "heavy": heavy, "combo": combo, "kind": kind,
		"crit": last_hit_was_crit and PerkCombat.is_player(_player), "backstab": last_backstab,
		"weak": not timing_ok or outcome == &"blocked" or dealt < last_delivered_damage * 0.99,
	})


static func _hit_position(target: Node3D) -> Vector3:
	return target.call("get_hit_center") if target.has_method("get_hit_center") else target.global_position + Vector3(0.0, 1.2, 0.0)


func _handle_combat_inputs(delta: float) -> void:
	if equipped_weapon_id.is_empty() or _player == null:
		return
	if _player.is_seated():
		return  # siedzenie na ławie: bez ataków
	if _player.is_dead:
		end_block()
		return
	if _equipped_ranged:
		end_block()
		_handle_ranged_inputs(delta)
		return
	var inp := _player.combat_input
	_buffer_t = maxf(0.0, _buffer_t - delta)
	if _buffer_t <= 0.0:
		buffered_action = &""
	_block_buffer_t = maxf(0.0, _block_buffer_t - delta)
	if inp.just_pressed(&"blok"):
		_block_buffer_t = CombatTuning.value("input", "block_buffer_sec", 0.25)
	_buffer_presses(inp)

	if _player.locomotion.is_evading():
		# Unik anulowany w atak albo blok po połowie przebiegu (dodge-cancel), wcześniej bufor czeka.
		if _player.locomotion.can_cancel_evade() and (buffered_action != &"" or (inp.is_pressed(&"blok") and can_block())):
			_player.locomotion.cancel_evade()
			if _animator != null:
				_animator.cancel_action_clip()
			chain_cancel_count += 1
		else:
			if blocking:
				end_block()
			if _charging_heavy or _swing_in_progress or hitbox_active:
				interrupt_attack()
			return

	# Blok: trzymany Shift. Anuluje ładowanie i zamach, ale nie trwające okno trafienia. Wciśnięcie za wczesne
	# (przerwa po poprzednim bloku) czeka: trzymane bez ograniczeń, krótkie przez input.block_buffer_sec.
	if not inp.is_pressed(&"blok"):
		_block_latch = false
	var block_held := inp.is_pressed(&"blok") and not _block_latch
	if blocking:
		_block_t += delta
		if not can_block() or (not block_held and _min_block_done()):
			end_block()
	elif (block_held or _block_buffer_t > 0.0) and not hitbox_active and can_block():
		_begin_block()
	if blocking:
		if buffered_action == &"":
			return
		if not _min_block_done():
			_buffer_t = maxf(_buffer_t, delta * 2.0)  # cios czeka na koniec najkrótszego bloku
			return
		# Atak wychodzi z bloku od razu; blok wraca dopiero po ponownym wciśnięciu Shift (zatrzask).
		end_block()
		_block_latch = true

	if buffered_action != &"" and _can_act_now():
		_consume_buffer(inp)

	# Ciężki atak / seria RMB sztyletu (trzymanie: ładowanie, puszczenie: cios).
	if _charging_heavy:
		if inp.is_pressed(&"attack_heavy"):
			_tick_heavy_charge(delta)
		else:
			release_heavy_charge()


## Zapamiętuje wciśnięcia ataku w trakcie zamachu / uniku (bufor input.buffer_sec): kolejny cios, ciężki cios.
func _buffer_presses(inp: CombatInput) -> void:
	var window := CombatTuning.value("input", "buffer_sec", 0.18)
	if inp.just_pressed(&"attack_light"):
		buffer_action(&"light", window)
	elif inp.just_pressed(&"attack_heavy"):
		buffer_action(&"heavy", window)


func buffer_action(action: StringName, seconds: float) -> void:
	buffered_action = action
	_buffer_t = maxf(seconds, 0.0)


## Wolno zacząć nową akcję: brak zamachu, albo zamach po ostatnim oknie trafienia (okno anulowania).
func _can_act_now() -> bool:
	if _charging_heavy or _player == null or _player.locomotion.is_evading():
		return false
	return not _swing_in_progress or _in_cancel_window()


## Po ostatnim oknie trafienia ciosu można go anulować kolejnym ciosem, blokiem albo unikiem.
func _in_cancel_window() -> bool:
	if not _swing_in_progress or _animator == null or hitbox_active:
		return not _swing_in_progress
	if _swing_cancel_frac < 0.0 or _animator.get_current_clip() != _swing_clip_name:
		return false
	return _animator.get_current_clip_progress() >= _swing_cancel_frac


## Najwcześniejszy czas [s od startu ciosu], w którym działa anulowanie (do pomiarów i testów); -1 gdy brak okien.
func cancel_window_sec() -> float:
	if _animator == null or _swing_cancel_frac < 0.0 or _animator.anim_player == null:
		return -1.0
	var a := _animator.anim_player.get_animation(_swing_clip_name)
	if a == null:
		return -1.0
	return _animator.clip_time_to(_swing_clip_name, _swing_cancel_frac * a.length)


func _consume_buffer(inp: CombatInput) -> void:
	var act := buffered_action
	buffered_action = &""
	_buffer_t = 0.0
	match act:
		&"light":
			var chained := _swing_in_progress
			if try_start_light_attack() and chained:
				chain_cancel_count += 1
		&"heavy":
			if not inp.is_pressed(&"attack_heavy"):
				return
			var chained2 := _swing_in_progress
			if equipped_weapon_id == WeaponDatabase.DAGGER:
				if try_start_dagger_flurry() and chained2:
					chain_cancel_count += 1
			elif try_begin_heavy_charge() and chained2:
				chain_cancel_count += 1


## Przycina końcówkę ciosu (recover_keep po ostatnim oknie) — dalej steruje gracz, nie klip.
func _tick_swing_trim() -> void:
	if not _swing_in_progress or _charging_heavy or hitbox_active or _animator == null or _swing_end_frac < 0.0:
		return
	if _animator.get_current_clip() != _swing_clip_name:
		return
	if _animator.get_current_clip_progress() >= _swing_end_frac:
		early_finish_count += 1
		_animator.finish_action_early()


## Początek zamachu: ułamki klipu do anulowania i przycięcia z data/combat_feel.json (tempo).
func _register_swing_clip(heavy: bool) -> void:
	_swing_clip_name = ""
	_swing_cancel_frac = -1.0
	_swing_end_frac = -1.0
	if _animator == null:
		return
	var clip := _animator.get_current_clip()
	var close := _animator.last_window_close(clip)
	if close < 0.0:
		return
	_swing_clip_name = clip
	_swing_cancel_frac = close
	var keep := CombatTuning.weapon("tempo", equipped_weapon_id, "heavy_recover_keep" if heavy else "recover_keep", 0.4)
	_swing_end_frac = minf(close + (1.0 - close) * keep, 0.98)


## Krok w przód w zamachu (siła uderzenia, tempo): impuls wygasający jak odrzut, pomijany przy celu tuż przed postacią.
func _apply_lunge() -> void:
	if _player == null or not is_inside_tree():
		return
	var strength := CombatTuning.weapon("tempo", equipped_weapon_id, "lunge", 0.0)
	if strength <= 0.0:
		return
	var fwd := -_player.global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		return
	fwd = fwd.normalized()
	for n in get_tree().get_nodes_in_group(_player.hostile_group):
		if n == _player or not (n is Node3D) or bool(n.get("is_dead")):
			continue
		var to := (n as Node3D).global_position - _player.global_position
		to.y = 0.0
		if to.length() < 1.3 and fwd.dot(to.normalized()) > 0.3:
			return
	_player.add_impulse(fwd * strength)


# --- blok (Shift) -------------------------------------------------------------------------------

func is_blocking() -> bool:
	return blocking


## Blok już chroni (minął czas uniesienia broni).
func is_guard_up() -> bool:
	return blocking and _block_t >= block_raise_sec()


## Perfect block: krótka chwila od momentu, w którym blok zaczął chronić (block.perfect_window_sec). Bez kontry.
## U gracza okno otwiera się już z wciśnięciem Shift (block.player_perfect_from_press, uwaga użytkownika 25.12):
## cios, który trafia w trakcie unoszenia broni, też jest perfect block. Przeciwnik AI musi najpierw unieść broń.
func is_perfect_block_moment() -> bool:
	return blocking and (is_guard_up() or _perfect_from_press()) and _block_t <= block_raise_sec() + CombatTuning.value("block", "perfect_window_sec", 0.15)


func _perfect_from_press() -> bool:
	return _player != null and _player.team_group == &"player" and bool(CombatTuning.section("block").get("player_perfect_from_press", true))


## Czas uniesienia bloku bieżącą bronią [s] (data/combat_feel.json → block_raise, TODO(blocker: B262)).
func block_raise_sec() -> float:
	return CombatTuning.weapon("block_raise", equipped_weapon_id, "sec", 0.2)


func _min_block_done() -> bool:
	return _block_t >= block_raise_sec() + CombatTuning.value("block", "min_hold_sec", 0.25)


func can_block() -> bool:
	if not blocking and block_cooldown_t > 0.0:
		return false
	if _player == null or _equipped_ranged or equipped_weapon_id.is_empty() or guard_broken_t > 0.0:
		return false
	if _player.is_dead or _player.is_seated() or _player.locomotion.is_evading():
		return false
	# Ogłuszenie, powalenie, trafienie (klip od P_HIT) i śmierć mają pierwszeństwo przed gardą.
	if _is_reacting():
		return false
	if guard_exhausted_lock and _player.stamina.current <= CombatTuning.value("block", "reraise_stamina", 15.0):
		return false
	# Przeciwnik AI opuszcza gardę, gdy nie ma z czego jej trzymać.
	if _player.team_group != &"player" and _player.stamina.current < CombatTuning.value("block", "ai_drop_stamina", 18.0):
		return false
	return _player.stamina.current > 0.0


func _is_reacting() -> bool:
	return _animator != null and _animator.current_priority >= CharacterAnimator.P_HIT


## Samo trzymanie bloku nic nie kosztuje (decyzja użytkownika 25.12); regeneracja stoi do puszczenia (i dalej przez zwykłe opóźnienie).
func _tick_block_stamina(delta: float) -> void:
	if _player == null:
		return
	exhausted_guard_t = maxf(0.0, exhausted_guard_t - delta)
	block_cooldown_t = maxf(0.0, block_cooldown_t - delta)
	if guard_exhausted_lock and _player.stamina.current > CombatTuning.value("block", "reraise_stamina", 15.0):
		guard_exhausted_lock = false
	if not blocking:
		return
	if _is_reacting():
		end_block()
		_cancel_block_pose()
		return
	if _player.is_seated():
		end_block()
		return
	if _player.stamina.current <= 0.0001:
		_exhaust_guard()


func _exhaust_guard() -> void:
	guard_exhausted_lock = true
	exhausted_guard_t = CombatTuning.value("block", "exhausted_sec", 0.6)
	guard_exhausted_count += 1
	_block_latch = true
	end_block()
	if block_pose != null:
		block_pose.react(&"exhausted")
	guard_exhausted.emit()


func _ensure_block_pose() -> void:
	if block_pose != null or _animator == null or _animator.skeleton == null:
		return
	block_pose = BlockPoseModifier.new()
	block_pose.player = _player
	block_pose.weapon_controller = self
	# Po nakładce tułowia (guard_cover), żeby IK rąk liczyło się na gotowym tułowiu.
	_animator.skeleton.add_child(block_pose)
	_animator.order_modifiers()


## Cios albo zmiana broni przerywa pozę bloku i jej reakcje.
func _cancel_block_pose(immediate: bool = false) -> void:
	if block_pose != null:
		block_pose.cancel(immediate)


func _begin_block() -> void:
	if blocking:
		return
	_finish_weapon_switch()
	if _charging_heavy:
		_abort_heavy_charge_with_refund()
	if _swing_in_progress:
		interrupt_attack()
	if _animator != null:
		var had_action := _animator.is_playing_action_clip()
		_animator.cancel_action_clip()
		if had_action:
			_animator.settle_idle()
		_animator.start_block_pose(equipped_weapon_id)
		_ensure_block_pose()
	if block_pose != null:
		block_pose.set_blocking(true, equipped_weapon_id)
	blocking = true
	_block_t = 0.0
	_block_buffer_t = 0.0
	_player.stamina.regen_blocked = true
	block_changed.emit(true)


func end_block() -> void:
	if not blocking:
		return
	blocking = false
	block_cooldown_t = CombatTuning.value("block", "lower_sec", 0.2) + CombatTuning.value("block", "cooldown_sec", 0.5)
	if _animator != null:
		_animator.end_block_pose()
	if block_pose != null:
		block_pose.set_blocking(false)
	if _player != null:
		_player.stamina.regen_blocked = false
	block_changed.emit(false)


func _block_feedback(kind: StringName, attacker: Node, is_heavy: bool) -> void:
	var fb := _feedback_for(attacker)
	if fb == null or _player == null:
		return
	var fwd := -_player.global_transform.basis.z
	var pos := _player.global_position + Vector3(0.0, 1.3, 0.0) + fwd * 0.7
	var dir := fwd
	if attacker is Node3D:
		dir = ((_player.global_position - (attacker as Node3D).global_position) * Vector3(1.0, 0.0, 1.0)).normalized()
	fb.trigger_combat_feedback(kind, pos, 0.09 if kind == &"guard_break" else 0.05, {
		"weapon_id": equipped_weapon_id, "heavy": is_heavy, "dir": -dir, "attacker": attacker, "target": _player,
	})


## Czubek ostrza (świat) do połysku zapowiedzi ciężkiego ciosu; Vector3.INF, gdy broń nie ma modelu.
func get_weapon_tip() -> Vector3:
	if not is_instance_valid(_right_weapon_node):
		return Vector3.INF
	var tip := _right_weapon_node.find_child("BladeTip", true, false) as Node3D
	return tip.global_position if tip != null else _right_weapon_node.global_position


## Mnożnik prędkości ruchu w bloku (do PlayerController).
func block_speed_mult() -> float:
	return CombatTuning.value("block", "speed_mult", 0.55) if blocking else 1.0


## Nadchodzący cios wręcz / pocisk w stanie bloku (chroni uniesiona garda albo perfect block). Zwraca {"result": &"none"|&"block"|&"guard_break", "damage": float}.
## Blok: obrażenia ×block.damage_mult, koszt staminy wg ciosu. Guard break: ciężki cios (heavy_breaks_guard) albo brak
## staminy na pochłonięcie — blok pęka, pełne obrażenia, chwilowy zakaz bloku i odrzut. Tylko z przodu (arc_deg).
func try_block_incoming(attacker: Node, damage: float, is_heavy: bool) -> Dictionary:
	# Cios w gardę, która właśnie opadła z wyczerpania, też ją łamie.
	if _player == null or (not is_guard_up() and not is_perfect_block_moment() and exhausted_guard_t <= 0.0) or not _attacker_in_front(attacker):
		return {"result": &"none", "damage": damage}
	var cost := CombatTuning.value("block", "stamina_heavy" if is_heavy else "stamina_light", 10.0)
	if is_perfect_block_moment():
		perfect_block_count += 1
		cost = minf(cost, _player.stamina.current)  # odbicie kosztuje jak blok, ale brak staminy go nie łamie
		_player.stamina.drain(cost)
		if block_pose != null:
			block_pose.react(&"perfect_block")
		_block_feedback(&"perfect_block", attacker, is_heavy)
		block_resolved.emit(&"perfect_block", attacker, cost)
		return {"result": &"perfect_block", "damage": 0.0}
	var breaks := not is_guard_up() or (is_heavy and bool(CombatTuning.section("block").get("heavy_breaks_guard", true))) or _player.stamina.current < cost
	if breaks:
		_player.stamina.drain(_player.stamina.current)
		guard_broken_t = CombatTuning.value("block", "guard_break_sec", 0.8)
		guard_break_count += 1
		exhausted_guard_t = 0.0
		end_block()
		if block_pose != null:
			block_pose.react(&"guard_break")
		_block_feedback(&"guard_break", attacker, is_heavy)
		block_resolved.emit(&"guard_break", attacker, cost)
		return {"result": &"guard_break", "damage": damage}
	_player.stamina.drain(cost)
	block_absorbed_count += 1
	if block_pose != null:
		var w := 1.0
		var other := attacker.get("weapon_controller") as MeleeWeaponController if attacker != null else null
		if other != null:
			w = CombatTuning.weapon("impact", other.equipped_weapon_id, "weight", 1.0)
		block_pose.react(&"hit", clampf(w * (1.4 if is_heavy else 1.0), 0.5, 2.0))
	_block_feedback(&"block", attacker, is_heavy)
	block_resolved.emit(&"block", attacker, cost)
	return {"result": &"block", "damage": damage * CombatTuning.value("block", "damage_mult", 0.2)}


## Kontrakt Ruch -> broń: add_look_sway(motion).
func add_look_sway(motion: Vector2) -> void:
	look_sway_accumulator += motion * 0.001


## Kontrakt Ruch -> broń: pick_up(weapon).
func pick_up(weapon_id: StringName) -> bool:
	return equip_weapon(weapon_id, true)


func cycle_next_weapon() -> void:
	var idx := _weapon_cycle_order.find(equipped_weapon_id)
	var next_idx := (idx + 1) % _weapon_cycle_order.size()
	equip_weapon(_weapon_cycle_order[next_idx], true)


## Klawisze 1–5: wybór broni wg kolejności _weapon_cycle_order (5 = kusza). Ta sama broń = bez zmian.
func select_weapon_slot(slot: int) -> bool:
	if slot < 0 or slot >= _weapon_cycle_order.size():
		return false
	var weapon_id := _weapon_cycle_order[slot]
	if weapon_id == equipped_weapon_id:
		return false
	# Hak 22.12 (Zdolności.md): Siła warunkuje ciężkie uzbrojenie (progi: data/abilities.json, TODO(blocker: B35)).
	if PerkCombat.is_player(_player) and not _player.progression.can_use_weapon(weapon_id):
		weapon_locked.emit(weapon_id, CharacterProgression.strength_required(weapon_id))
		return false
	return equip_weapon(weapon_id, true)


func is_charging_heavy() -> bool:
	return _charging_heavy


## Trwa zamach (lekki albo wypuszczony ciężki), bez fazy ładowania RMB — moment, na który reaguje unik AI.
func is_swinging() -> bool:
	return _swing_in_progress


func is_current_swing_heavy() -> bool:
	return _swing_in_progress and _current_swing_is_heavy


func is_busy_attacking() -> bool:
	return _charging_heavy or _swing_in_progress or reloading or _fire_recover > 0.0


## Wolniejszy ruch: ładowanie ciężkiego ciosu, celowanie lub przeładowanie kuszy (×0,72, B25).
func slows_movement() -> bool:
	var reload_slow := reloading and not (_player != null and _player.team_group == &"player" and _player.progression != null and _player.progression.can_reload_while_moving())
	return _charging_heavy or (_equipped_ranged and (aiming or reload_slow))


func is_ranged_equipped() -> bool:
	return _equipped_ranged


func get_charge_ratio() -> float:
	if not _charging_heavy:
		return 0.0
	return clampf(_charge_elapsed / FULL_HEAVY_CHARGE_VISUAL_SEC, 0.0, 1.0)


## Przelicza DamageCache wyłącznie przy zmianie broni lub progresji (Z1.2).
func recalculate_damage_cache() -> void:
	if equipped_weapon_id.is_empty():
		return
	var a0 := WeaponDatabase.get_default_a0(equipped_weapon_id)
	var as_val := WeaponDatabase.get_attack_speed(equipped_weapon_id)
	var str_val := 10
	var u_1h := 0
	var u_2h := 0
	if _player != null and _player.progression != null:
		str_val = _player.progression.get_attribute(CharacterProgression.ATTR_STR)
		u_1h = _player.progression.get_weapon_skill(WeaponDatabase.CATEGORY_1H)
		u_2h = _player.progression.get_weapon_skill(WeaponDatabase.CATEGORY_2H)
	var u_val := WeaponDatabase.select_skill_for_weapon(equipped_weapon_id, u_1h, u_2h)
	damage_cache.recalculate(a0, str_val, u_val, as_val)


## Zakłada broń do kości dłoni animowanego modelu postaci (sekcje 4.2 i 4.3).
## animate = zmiana na życzenie gracza (dołek rąk, płynne przejście); wywołania programowe (start, respawn,
## testy, AI z własnym klipem dobycia) podmieniają broń od razu.
func equip_weapon(weapon_id: StringName, animate: bool = false) -> bool:
	if not WeaponDatabase.has_weapon(weapon_id):
		return false
	if _player != null and _player.is_dead:
		return false

	if _charging_heavy:
		_abort_heavy_charge_with_refund()
	_set_hit_window_state(false, -1)
	_swing_in_progress = false
	end_block()
	_cancel_block_pose(true)
	exhausted_guard_t = 0.0
	_reset_ranged_handling()
	if _animator != null and _animator.smoother != null:
		_animator.smoother.finish_dip()
	# Modele starej broni zostają w dłoni do połowy przejścia (logika zmienia broń od razu).
	var old_models: Array[Node3D] = []
	if is_instance_valid(_right_weapon_node):
		old_models.append(_right_weapon_node)
		_right_weapon_node.name = "Old" + String(_right_weapon_node.name)
		if is_instance_valid(_right_hitbox):
			_right_hitbox.monitoring = false
	_right_weapon_node = null
	_right_hitbox = null

	equipped_weapon_id = weapon_id
	_equipped_ranged = WeaponDatabase.is_ranged(weapon_id)
	recalculate_damage_cache()

	if _animator != null:
		var w_cfg := _anim_cfg()
		var model_path := String(w_cfg.get("model", ""))
		var idle_clip := String(w_cfg.get("idle_clip", "Sword_Idle"))
		# Postać oglądana z zewnątrz (przeciwnik AI) używa postawy TPP, jeśli agent animacji ją dostarczył.
		if _animator.third_person and _animator.has_clip(String(w_cfg.get("tpp_idle_clip", ""))):
			idle_clip = String(w_cfg.get("tpp_idle_clip"))
		_animator.set_weapon_idle_clip(idle_clip)
		_pose_clip = idle_clip

		if _equipped_ranged:
			_attach_ranged_model(model_path)
		elif not model_path.is_empty() and ResourceLoader.exists(model_path):
			var packed := load(model_path) as PackedScene
			if packed != null:
				var r_sock := _animator.get_right_hand_socket()
				if r_sock != null:
					_right_weapon_node = _attach_weapon_to_socket(packed, r_sock, "RightWeaponModel")
					_right_hitbox = _build_blade_hitbox(_right_weapon_node, "RightBladeHitbox")

		_animator.transition_weapon = weapon_id
		_animator.play_draw_weapon()
		if animate:
			_animator.smooth(&"switch", 0.2)
	_swap_weapon_models(weapon_id, old_models, animate)

	weapon_equipped.emit(weapon_id)
	_emit_ranged_state(true)
	return true


## Widoczna podmiana broni w najniższym punkcie dołka rąk; bez poprzedniej broni — od razu.
func _swap_weapon_models(weapon_id: StringName, old_models: Array[Node3D], animate: bool) -> void:
	var fresh := _right_weapon_node
	if is_instance_valid(fresh):
		fresh.visible = old_models.is_empty() or not animate
	var swap := func() -> void:
		for o in old_models:
			if is_instance_valid(o):
				o.queue_free()
		if is_instance_valid(fresh):
			fresh.visible = true
	# Przeciwnik (widok z zewnątrz) ma klip dobycia — bez dołka rąk, modele od razu.
	if not animate or old_models.is_empty() or _animator == null or _animator.smoother == null or _animator.third_person:
		swap.call()
	else:
		_animator.smoother.dip(weapon_id, swap)


## Cios w trakcie zmiany broni: nowa broń widoczna od razu.
func _finish_weapon_switch() -> void:
	if _animator != null and _animator.smoother != null:
		_animator.smoother.finish_dip()


func _attach_weapon_to_socket(packed: PackedScene, socket: Node3D, node_name: String) -> Node3D:
	var holder := Node3D.new()
	holder.name = node_name
	# Poprawka obrotu kości dłoni po retargetingu (data/anim_map.json, hand_mount_rotation_deg):
	# broń wraca do ustawienia, dla którego zrobiono punkty chwytu na szkielecie UAL 1.
	if _animator != null:
		holder.basis = _animator.get_hand_mount_basis(socket == _animator.get_right_hand_socket())
		holder.position = _animator.get_hand_mount_offset(socket == _animator.get_right_hand_socket())
	socket.add_child(holder)

	var model := packed.instantiate() as Node3D if packed != null else RangedWeapon.build_placeholder_model()
	holder.add_child(model)

	# Wyrównaj punkt chwytu GripRight do gniazda dłoni, aby rękojeść zostawała w dłoni przez cały ruch (sekcja 4.2).
	var grip_r := model.find_child("GripRight", true, false) as Node3D
	if grip_r != null:
		model.position = -grip_r.position
	if _is_fpp_view():
		ViewModel.apply_to_weapon(holder)
	return holder


## Gracz patrzący z pierwszej osoby (przeciwnik AI: postać oglądana z zewnątrz).
func _is_fpp_view() -> bool:
	return _animator != null and not _animator.third_person and _animator.rig_instance != null \
		and _player != null and _player.has_node("FPPCamera")


func _build_blade_hitbox(weapon_holder: Node3D, area_name: String) -> Area3D:
	var area := Area3D.new()
	area.name = area_name
	area.monitoring = false
	area.monitorable = false
	# Warstwa 1: świat, gracz i manekiny; warstwa 3: przeciwnicy AI (postacie_ai).
	area.collision_mask = 1 | 4
	weapon_holder.add_child(area)

	var blade_base := weapon_holder.find_child("BladeBase", true, false) as Node3D
	var blade_tip := weapon_holder.find_child("BladeTip", true, false) as Node3D
	var p_base := blade_base.position if blade_base != null else Vector3(0.0, 0.1, 0.0)
	var p_tip := blade_tip.position if blade_tip != null else Vector3(0.0, 0.8, 0.0)
	var length := maxf(p_base.distance_to(p_tip), 0.25)

	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = DEFAULT_HITBOX_RADIUS
	cap.height = length + DEFAULT_HITBOX_RADIUS * 2.0
	col.shape = cap
	col.position = (p_base + p_tip) * 0.5
	area.add_child(col)
	return area


## Koszt staminy lekkiego ciosu i serii RMB (sztylet) bieżącej broni: data/weapons.json, TODO(blocker: B263).
func light_attack_cost() -> float:
	return WeaponDatabase.get_param(equipped_weapon_id, "stamina_light", StaminaSystem.COST_LIGHT_ATTACK)


func series_attack_cost() -> float:
	return WeaponDatabase.get_param(equipped_weapon_id, "stamina_series", light_attack_cost())


## Rozpoczyna lekki atak (LMB).
func try_start_light_attack(timing_ok: bool = true) -> bool:
	if equipped_weapon_id.is_empty() or _equipped_ranged or (_swing_in_progress and not _in_cancel_window()) or _charging_heavy:
		return false
	if _player != null and (_player.is_dead or _player.locomotion.is_evading()):
		return false
	if _player != null and not _player.stamina.try_consume(light_attack_cost()):
		return false
	_begin_new_swing_state()

	_current_swing_is_heavy = false
	_current_swing_timing_ok = timing_ok
	_swing_in_progress = true
	_hit_records_in_window.clear()
	if _player != null and _player.world_sfx != null:
		_player.world_sfx.play_swing_whoosh(equipped_weapon_id, false)

	if _animator != null:
		var chosen_clip := _animator.pick_light_attack_clip(equipped_weapon_id)
		if chosen_clip.is_empty():
			chosen_clip = "Sword_Attack"
		var as_val := WeaponDatabase.get_attack_speed(equipped_weapon_id)
		var anim := _animator.anim_player.get_animation(chosen_clip) if _animator.has_clip(chosen_clip) else null
		var desired_dur := 1.0 / maxf(as_val, 0.2)
		var spd := (anim.length / desired_dur) if anim != null and desired_dur > 0.01 else 1.0
		var t_speed := CombatTuning.weapon("tempo", equipped_weapon_id, "speed", 1.0)
		var t_skip := CombatTuning.weapon("tempo", equipped_weapon_id, "skip", 0.0)
		var played_dur := _animator.play_action_clip(chosen_clip, maxf(spd, 0.6) * t_speed, false, CharacterAnimator.P_ATTACK, false, t_skip)
		if played_dur <= 0.0:
			_swing_in_progress = false
		else:
			_apply_attack_timing("windup_sec")
			_register_swing_clip(false)
			_apply_lunge()
	else:
		_swing_in_progress = false
	return true


## Wolne wejście w zamach, szybkie cięcie, wolniejszy wybieg (data/combat_feel.json, tempo).
func _apply_attack_timing(key: String, warned_sec: float = -1.0) -> void:
	var windup := CombatTuning.weapon("tempo", equipped_weapon_id, key, 0.0)
	if warned_sec >= 0.0:
		windup = _warned_windup(windup, warned_sec)
	_animator.set_attack_timing(windup, CombatTuning.weapon("tempo", equipped_weapon_id, "recover_speed", 1.0))


## D1: ciężki atak wroga nie trafia szybciej niż enemy_warning.heavy_windup_sec po ostrzeżeniu dźwiękowym.
## warned_sec = ile z tego czasu już minęło (ładowanie). Gracza nie dotyczy.
func _warned_windup(windup: float, warned_sec: float) -> float:
	if not _player is EnemyCombatant:
		return windup
	return maxf(windup, CombatTuning.value("enemy_warning", "heavy_windup_sec", 0.72) - warned_sec)


## Czyści stan poprzedniego zamachu przy anulowaniu go kolejnym ciosem (okno anulowania po oknie trafienia).
func _begin_new_swing_state() -> void:
	_finish_weapon_switch()
	_cancel_block_pose()
	if _swing_in_progress:
		_swing_in_progress = false
		_swing_arc_dot = 0.45
		_set_hit_window_state(false, -1)


## Seria czterech szybkich ciosów RMB sztyletu (O2, O10 — szybciej niż 2 zwykłe zamachy).
func try_start_dagger_flurry() -> bool:
	if equipped_weapon_id != WeaponDatabase.DAGGER or (_swing_in_progress and not _in_cancel_window()):
		return false
	if _player != null and (_player.is_dead or _player.locomotion.is_evading()):
		return false
	if _player != null and not _player.stamina.try_consume(series_attack_cost()):
		return false
	_begin_new_swing_state()

	_current_swing_is_heavy = false
	_current_swing_timing_ok = true
	_swing_in_progress = true
	_hit_records_in_window.clear()
	if _player != null and _player.world_sfx != null:
		_player.world_sfx.play_swing_whoosh(equipped_weapon_id, false)

	if _animator != null:
		# Klip Dagger_Heavy_Flurry4 ma długość ~0.79 s (< 1.0 s, czyli szybciej niż 2 zwykłe zamachy po 0.5 s).
		var fl_speed := CombatTuning.weapon("tempo", equipped_weapon_id, "heavy_speed", 1.0)
		var fl_skip := CombatTuning.weapon("tempo", equipped_weapon_id, "heavy_skip", 0.0)
		if _animator.play_action_clip("Dagger_Heavy_Flurry4", fl_speed, false, CharacterAnimator.P_ATTACK, false, fl_skip) <= 0.0:
			_swing_in_progress = false
		else:
			_apply_attack_timing("heavy_windup_sec", 0.0)
			_register_swing_clip(true)
			_apply_lunge()
	else:
		_swing_in_progress = false
	return true


## Rozpoczyna ładowanie ciężkiego ataku (RMB dla miecza 1H, miecza 2H i topora — sekcja 3.2).
func try_begin_heavy_charge() -> bool:
	if equipped_weapon_id.is_empty() or _equipped_ranged or equipped_weapon_id == WeaponDatabase.DAGGER:
		return false
	if (_swing_in_progress and not _in_cancel_window()) or _charging_heavy:
		return false
	if _player != null and (_player.is_dead or _player.locomotion.is_evading()):
		return false
	if _player != null and _player.adrenaline.is_exhausted():
		return false  # wyczerpanie: bez ciężkiego ciosu
	if _player != null and not _player.stamina.begin_heavy_charge():
		return false
	_begin_new_swing_state()

	_charging_heavy = true
	_charge_elapsed = 0.0
	if _animator != null:
		var weapons_map: Dictionary = _animator.anim_map.get("weapons", {})
		var w_cfg: Dictionary = weapons_map.get(String(equipped_weapon_id), {})
		var charge_clip := String(w_cfg.get("heavy_charge_clip", "Sword_Heavy_Charge"))
		_animator.play_action_clip(charge_clip, 1.0, true)
	weapon_charge_changed.emit(true, 0.0)
	return true


func _tick_heavy_charge(delta: float) -> void:
	if not _charging_heavy:
		return
	_charge_elapsed += maxf(delta, 0.0)
	var depleted := false
	if _player != null:
		depleted = _player.stamina.tick_heavy_charge(delta)
	weapon_charge_changed.emit(true, get_charge_ratio())
	# Wyczerpanie staminy w trakcie ładowania wykonuje ciężki atak automatycznie (sekcja 3.2).
	# Ładowanie trzeba zamknąć także w StaminaSystem, inaczej regeneracja staminy stoi na zawsze.
	if depleted:
		if _player != null:
			_player.stamina.commit_heavy_charge()
		_execute_charged_heavy_release()


## Puszczenie RMB: przed 0.45 s nic nie robi i zwraca staminę (O3); od 0.45 s wykonuje ciężki cios.
func release_heavy_charge() -> bool:
	if not _charging_heavy:
		return false
	if _charge_elapsed < MIN_HEAVY_CHARGE_SEC:
		_abort_heavy_charge_with_refund()
		return false
	if _player != null:
		_player.stamina.commit_heavy_charge()
	_execute_charged_heavy_release()
	return true


func _abort_heavy_charge_with_refund() -> void:
	_charging_heavy = false
	_charge_elapsed = 0.0
	if _player != null:
		_player.stamina.cancel_heavy_charge_with_refund()
	if _animator != null:
		_animator.cancel_action_clip()
	weapon_charge_changed.emit(false, 0.0)


func _execute_charged_heavy_release() -> void:
	var charged := _charge_elapsed
	_charging_heavy = false
	_charge_elapsed = 0.0
	weapon_charge_changed.emit(false, 1.0)

	_current_swing_is_heavy = true
	_current_swing_timing_ok = true
	_swing_in_progress = true
	_hit_records_in_window.clear()
	if _player != null and _player.world_sfx != null:
		_player.world_sfx.play_swing_whoosh(equipped_weapon_id, true)

	if _animator != null:
		var weapons_map: Dictionary = _animator.anim_map.get("weapons", {})
		var w_cfg: Dictionary = weapons_map.get(String(equipped_weapon_id), {})
		var release_clip := String(w_cfg.get("heavy_release_clip", "Sword_Heavy_Thrust"))
		var hv_speed := CombatTuning.weapon("tempo", equipped_weapon_id, "heavy_speed", 1.0)
		var hv_skip := CombatTuning.weapon("tempo", equipped_weapon_id, "heavy_skip", 0.0)
		if _animator.play_action_clip(release_clip, hv_speed, false, CharacterAnimator.P_ATTACK, false, hv_skip) <= 0.0:
			_swing_in_progress = false
		else:
			_apply_attack_timing("heavy_windup_sec", charged)
			_register_swing_clip(true)
			_apply_lunge()
	else:
		_swing_in_progress = false


func _on_animator_hit_window_changed(active: bool, window_index: int) -> void:
	_set_hit_window_state(active, window_index)


func _set_hit_window_state(active: bool, window_index: int) -> void:
	if active and window_index != active_hit_window_index:
		# Nowe pod-okno (np. kolejne uderzenie z 4 w Dagger_Heavy_Flurry4) pozwala trafić cel ponownie!
		_hit_records_in_window.clear()
		_window_target = 0
	hitbox_active = active
	active_hit_window_index = window_index if active else -1
	if is_instance_valid(_right_hitbox):
		_right_hitbox.monitoring = active


func _on_animator_action_finished(_clip_name: String) -> void:
	if not _charging_heavy:
		# Hak 22.12 (Koncentracja C2): zamach przeciwnika bez trafienia = nieudany atak (okno premii gracza).
		if _swing_in_progress and _swing_hits_landed == 0 and _player != null and not PerkCombat.is_player(_player):
			PerkCombat.mark_failed_attack(_player)
		_swing_hits_landed = 0
		_swing_in_progress = false
		_swing_arc_dot = 0.45
		_set_hit_window_state(false, -1)


## Hak 22.12 (zachowania AI): zamach dowolnym klipem ataku z behaviour_clips (z wyskoku, z obrotu, szarża,
## w ziemię, specjalny, kończący, kontra, kopnięcie). Te same zasady co lekki cios: stamina z tego samego
## StaminaSystem (koszt podaje wołający), okna trafień z animatora (zdarzenia `hit` z behaviour_meta),
## obrażenia z DamageCache (lekkie albo ciężkie). arc_dot: patrz _swing_arc_dot.
func try_start_behaviour_attack(clip: String, is_heavy: bool, stamina_cost: float, arc_dot: float = 0.45, speed: float = 1.0) -> bool:
	if equipped_weapon_id.is_empty() or _equipped_ranged or _swing_in_progress or _charging_heavy:
		return false
	if _player != null and (_player.is_dead or _player.locomotion.is_evading()):
		return false
	if _animator == null or not _animator.has_clip(clip) or not _animator.can_interrupt(CharacterAnimator.P_ATTACK):
		return false
	if _player != null and not _player.stamina.try_consume(stamina_cost):
		return false
	_finish_weapon_switch()
	_cancel_block_pose()
	_swing_clip_name = ""
	_swing_cancel_frac = -1.0
	_swing_end_frac = -1.0
	_current_swing_is_heavy = is_heavy
	_current_swing_timing_ok = true
	_swing_in_progress = true
	_swing_arc_dot = arc_dot
	_hit_records_in_window.clear()
	if _player != null and _player.world_sfx != null:
		_player.world_sfx.play_swing_whoosh(equipped_weapon_id, is_heavy)
	if _animator.play_action_clip(clip, speed) <= 0.0:
		_swing_in_progress = false
		_swing_arc_dot = 0.45
	else:
		# Krótkie klipy zachowań (kontra, kopnięcie, specjalny): zamach nie krótszy niż minimum.
		var windup := CombatTuning.weapon("tempo", equipped_weapon_id,
			"behaviour_heavy_windup_sec" if is_heavy else "behaviour_windup_sec", 0.0)
		_animator.set_attack_timing(_warned_windup(windup, 0.0) if is_heavy else windup)
	return _swing_in_progress


func _poll_active_hitboxes() -> void:
	if not hitbox_active:
		return
	var candidates: Array[Node3D] = []

	if is_instance_valid(_right_hitbox) and _right_hitbox.monitoring:
		for body in _right_hitbox.get_overlapping_bodies():
			if is_valid_target(body) and _has_clear_melee_line(body as Node3D):
				candidates.append(body as Node3D)

	# Uzupełniający stożek zasięgu ostrza przed postacią (aktywny WYŁĄCZNIE wewnątrz okna animacji — Z3.2).
	if _player != null and is_inside_tree():
		var origin := _player.global_position + Vector3(0.0, 1.1, 0.0)
		var forward := -_player.global_transform.basis.z.normalized()
		for node in get_tree().get_nodes_in_group(_player.hostile_group):
			if candidates.has(node) or not is_valid_target(node):
				continue
			var target := node as Node3D
			var to_target := (target.global_position + Vector3(0.0, 1.0, 0.0)) - origin
			var dist := to_target.length()
			if dist <= FORWARD_MELEE_REACH and dist > 0.01:
				if forward.dot(to_target / dist) >= _swing_arc_dot and _has_clear_melee_line(target):
					candidates.append(target)
	if candidates.is_empty():
		return

	if _window_target == 0:
		_window_target = _target_id(_pick_series_target(candidates))
	# Broń z jednym celem (sztylet) trafia tylko cel serii; szeroki zamach rani też sąsiadów, ale combo liczy cel serii.
	var single := bool(WeaponDatabase.get_def(equipped_weapon_id).get("single_target", false))
	for target: Node3D in candidates:
		var primary := _target_id(target) == _window_target
		if primary or not single:
			_apply_hit_to_enemy(target, primary)


## Cel serii (W4): dotychczasowy cel combo, dopóki jest w zasięgu i łuku input.sticky_arc_deg przed postacią;
## inaczej ten najbliżej środka widoku (przy podobnym kierunku bliższy).
func _pick_series_target(candidates: Array[Node3D]) -> Node3D:
	var best := candidates[0]
	if _player == null:
		return best
	var sticky := cos(deg_to_rad(CombatTuning.value("input", "sticky_arc_deg", 80.0) * 0.5))
	var fwd := -_player.global_transform.basis.z
	var best_score := -INF
	for c in candidates:
		var to := (c.global_position - _player.global_position) * Vector3(1.0, 0.0, 1.0)
		var dot := fwd.dot(to.normalized()) if to.length_squared() > 0.0001 else 1.0
		if combo_tracker.count > 0 and _target_id(c) == combo_tracker.last_target_id and dot >= sticky:
			return c
		var score := dot - 0.15 * to.length()
		if score > best_score:
			best_score = score
			best = c
	return best


## Sprawdza, czy cios bronią białą nie przenika przez litą przeszkodę (mur, ścianę domu, filar).
func _has_clear_melee_line(target: Node3D) -> bool:
	if _player == null or target == null or not is_inside_tree():
		return true
	var from := _player.global_position + Vector3(0.0, 1.15, 0.0)
	var to := target.global_position + Vector3(0.0, 1.15, 0.0)
	if from.distance_squared_to(to) < 0.01:
		return true
	var exclude: Array[RID] = [_player.get_rid()]
	if target is CollisionObject3D:
		exclude.append((target as CollisionObject3D).get_rid())
	var q := PhysicsRayQueryParameters3D.create(from, to, 1, exclude)
	q.collide_with_areas = false
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return hit.is_empty() or hit.get("collider") == target


## Cel broni: żywa postać z grupy wrogiej właścicielowi (gracz → enemies, przeciwnik AI → player)
## z kontraktem take_hit. Własne ciało i sojusznicy są pomijani.
func is_valid_target(node: Object) -> bool:
	if node == null or node == _player or not (node is Node3D) or not (node as Node).has_method("take_hit"):
		return false
	if _player != null and not (node as Node).is_in_group(_player.hostile_group):
		return false
	return not bool(node.get("is_dead"))


static func _target_id(target: Node) -> int:
	if "enemy_id" in target:
		return int(target.get("enemy_id"))
	if "attacker_id" in target:
		return int(target.get("attacker_id"))
	return int(target.get_instance_id() % 1000000)


func _deliver_hit(target: Node, dmg: float, is_heavy: bool, dir: Vector3, melee: bool = true) -> Dictionary:
	var result: Dictionary = {}
	var att_id := _player.attacker_id if _player != null else 1
	# Hak 22.12 (Zdolności.md / Perki.md): zdolności i perki gracza — krytyki, Taktyka, żywioły, XP.
	var player_perks := PerkCombat.is_player(_player)
	var was_alive := not PerkCombat.is_dead(target)
	last_backstab = &""
	if player_perks:
		var mod := PerkCombat.modify_outgoing(_player, target, dmg, equipped_weapon_id if melee else &"")
		dmg = float(mod["damage"])
		last_hit_was_crit = bool(mod["crit"])
		last_backstab = mod["backstab"]
	var strong := player_perks and (last_hit_was_crit or last_backstab == &"unaware")
	last_delivered_damage = dmg
	if target is PlayerController:
		var res := (target as PlayerController).take_hit(dmg, att_id, is_heavy, dir, _player, melee)
		result = res
		if float(res.get("dealt", 0.0)) > 0.0:
			_swing_hits_landed += 1
			HitStop.on_hit(_player, target, is_heavy, strong)
	else:
		var raw: Variant = target.call("take_hit", dmg, att_id, is_heavy, dir)
		if raw is Dictionary:
			result = raw
		_swing_hits_landed += 1
		HitStop.on_hit(_player, target, is_heavy, strong)
	if player_perks:
		PerkCombat.after_hit(_player, target, was_alive)
	return result


## primary: cel serii (liczy combo); pozostali trafieni tym samym zamachem dostają cios bez premii combo.
func _apply_hit_to_enemy(enemy: Node3D, primary: bool = true) -> void:
	if not hitbox_active or not is_valid_target(enemy):
		return
	var tid := _target_id(enemy)
	var record_key := "%d:%d" % [active_hit_window_index, tid]
	if _hit_records_in_window.has(record_key):
		return
	_hit_records_in_window[record_key] = true

	var n := combo_tracker.register_hit(tid, _current_swing_timing_ok) if primary else 1
	var dmg := damage_cache.hit_damage(n, _current_swing_is_heavy, _current_swing_timing_ok)
	if _player != null:
		dmg *= _player.outgoing_damage_scale
	var swing_dir := -_player.global_transform.basis.z if _player != null else Vector3.FORWARD

	var res := _deliver_hit(enemy, dmg, _current_swing_is_heavy, swing_dir)
	weapon_hit_landed.emit(last_delivered_damage, _current_swing_is_heavy)
	_emit_hit_info(enemy, res, _current_swing_is_heavy, n, _current_swing_timing_ok, &"melee", _hit_position(enemy))

	# Cios uchylony albo zablokowany: efekt pokazuje obrońca, nie zwykłe trafienie.
	var outcome := StringName(res.get("reaction", &""))
	var fb := _feedback_for(enemy)
	if fb != null and outcome != &"avoided" and outcome != &"blocked":
		# Środek trafionego ciała (zwierzęta: tułów czworonoga), inaczej wysokość piersi postaci.
		var hit_pos: Vector3 = enemy.call("get_hit_center") if enemy.has_method("get_hit_center") else enemy.global_position + Vector3(0.0, 1.2, 0.0)
		var kind := &"hit_heavy" if _current_swing_is_heavy else &"hit_light"
		var crit := last_hit_was_crit and PerkCombat.is_player(_player)
		# Hit-stop robi HitStop.on_hit w _deliver_hit (świadomy krytyka i ciężkiego ciosu) — tu tylko VFX/SFX/kamera.
		fb.trigger_combat_feedback(kind, hit_pos, 0.0, {
			"weapon_id": equipped_weapon_id, "heavy": _current_swing_is_heavy, "crit": crit, "backstab": not last_backstab.is_empty(),
			"dir": swing_dir, "attacker": _player, "target": enemy,
		})


## Węzeł feedbacku: własny (gracz) albo ofiary (przeciwnik AI nie ma własnego — efekty pokazuje trafiony gracz).
func _feedback_for(other: Node) -> CombatFeedback:
	if _feedback != null:
		return _feedback
	return other.get_node_or_null("CombatFeedback") as CombatFeedback if other != null else null


## Przerywa zamach i ładowanie (trafienie, ogłuszenie, unik, śmierć). Stamina ładowania wraca jak przy anulowaniu.
func interrupt_attack() -> void:
	if _charging_heavy:
		_abort_heavy_charge_with_refund()
	buffered_action = &""
	_buffer_t = 0.0
	_swing_clip_name = ""
	_swing_cancel_frac = -1.0
	_swing_end_frac = -1.0
	_swing_in_progress = false
	_swing_arc_dot = 0.45
	_set_hit_window_state(false, -1)
	if _equipped_ranged:
		cancel_reload()
		aiming = false
		aim_weight = 0.0
		if _player != null and _player.fpp_camera != null:
			_player.fpp_camera.set_aim_zoom(0.0, 0.0)
		_emit_ranged_state(true)


func _attacker_in_front(attacker: Node) -> bool:
	if _player == null or not (attacker is Node3D):
		return true
	var to := (attacker as Node3D).global_position - _player.global_position
	to.y = 0.0
	var fwd := -_player.global_transform.basis.z
	fwd.y = 0.0
	if to.length_squared() < 0.0001 or fwd.length_squared() < 0.0001:
		return true
	var half := deg_to_rad(CombatTuning.value("block", "arc_deg", 160.0) * 0.5)
	return fwd.normalized().dot(to.normalized()) >= cos(half)


func _try_interact_pickup() -> void:
	if _player == null or not is_inside_tree():
		return
	var stand := find_pickup_target()
	if stand != null:
		pick_up(StringName(String(stand.get_meta("weapon_id", ""))))


## Wybiera stojak z bronią do podniesienia: w zasięgu 2,2 m (w poziomie), najpierw ten,
## na który patrzy kamera (stożek ok. 35°), a gdy żaden, to najbliższy.
func find_pickup_target() -> Node3D:
	if _player == null or not is_inside_tree():
		return null
	var eye := _player.global_position + Vector3(0.0, 1.48, 0.0)
	var forward := -_player.global_basis.z
	if _player.fpp_camera != null and _player.fpp_camera.camera != null:
		var cam := _player.fpp_camera.camera
		eye = cam.global_position
		forward = -cam.global_basis.z
	var best_looked: Node3D = null
	var best_looked_dot := cos(deg_to_rad(35.0))
	var nearest: Node3D = null
	var nearest_dist := PICKUP_RANGE
	for node in get_tree().get_nodes_in_group("weapon_pickups"):
		if not node is Node3D:
			continue
		var stand := node as Node3D
		if not WeaponDatabase.has_weapon(StringName(String(stand.get_meta("weapon_id", "")))):
			continue
		var flat := stand.global_position - _player.global_position
		flat.y = 0.0
		var dist := flat.length()
		if dist > PICKUP_RANGE:
			continue
		if dist <= nearest_dist:
			nearest_dist = dist
			nearest = stand
		var target := stand.global_position + Vector3(0.0, 0.65, 0.0)  # model broni nad postumentem
		var dot := forward.dot((target - eye).normalized())
		if dot > best_looked_dot:
			best_looked_dot = dot
			best_looked = stand
	return best_looked if best_looked != null else nearest


# --- broń dystansowa (kusza) -----------------------------------------------------------------------

## Wpis animacji założonej broni (kusza: wpis zastępczy RangedWeapon, dopóki nie ma klipów kuszy).
func _anim_cfg() -> Dictionary:
	if _animator == null:
		return {}
	if _equipped_ranged:
		return RangedWeapon.anim_entry(_animator.anim_map, equipped_weapon_id)
	var weapons_map: Dictionary = _animator.anim_map.get("weapons", {})
	return weapons_map.get(String(equipped_weapon_id), {})


## Zmiana broni: przerwane przeładowanie i celowanie (bełt założony zostaje), kamera bez zoomu.
func _reset_ranged_handling() -> void:
	reloading = false
	reload_elapsed = 0.0
	aiming = false
	aim_weight = 0.0
	_fire_recover = 0.0
	_auto_reload_pending = false
	_xbow_bolt = null
	_xbow_string_drawn = null
	_xbow_string_rest = null
	_xbow_muzzle = null
	if _player != null and _player.fpp_camera != null:
		_player.fpp_camera.set_aim_zoom(0.0, 0.0)


## Model kuszy w prawej dłoni (crossbow.glb albo model zastępczy), bez hitboxu ostrza.
func _attach_ranged_model(model_path: String) -> void:
	var r_sock := _animator.get_right_hand_socket() if _animator != null else null
	if r_sock == null:
		return
	var packed: PackedScene = null
	if not model_path.is_empty() and ResourceLoader.exists(model_path):
		packed = load(model_path) as PackedScene
	_right_weapon_node = _attach_weapon_to_socket(packed, r_sock, "RightWeaponModel")
	_xbow_bolt = _right_weapon_node.find_child("Bolt", true, false) as Node3D
	_xbow_string_drawn = _right_weapon_node.find_child("StringDrawn", true, false) as Node3D
	_xbow_string_rest = _right_weapon_node.find_child("StringRest", true, false) as Node3D
	_xbow_muzzle = _right_weapon_node.find_child("Muzzle", true, false) as Node3D
	if _xbow_fpp == null and _is_fpp_view() and _animator.skeleton != null:
		_xbow_fpp = CrossbowFpp.new()
		_xbow_fpp.name = "CrossbowFpp"
		_xbow_fpp.player = _player
		_xbow_fpp.controller = self
		_xbow_fpp.animator = _animator
		_animator.skeleton.add_child(_xbow_fpp)
		_animator.order_modifiers()
	_update_crossbow_visuals()


func _handle_ranged_inputs(delta: float) -> void:
	var inp := _player.combat_input
	var evading := _player.locomotion.is_evading()
	if _fire_recover > 0.0:
		_fire_recover = maxf(0.0, _fire_recover - delta)
	# Koncentracja D1 (Zdolna ręka): przeładowanie trwa w ruchu, w uniku i przewrocie.
	var reload_free := _player.team_group == &"player" and _player.progression != null and _player.progression.can_reload_while_moving()
	if evading and reloading and not reload_free:
		cancel_reload()

	# Celowanie (PPM): zoom, mniejszy rozrzut i wolniejszy ruch; nie w uniku i nie przy przeładowaniu.
	aiming = inp.is_pressed(&"attack_heavy") and not evading and not reloading
	var aim_in := maxf(WeaponDatabase.get_param(equipped_weapon_id, "aim_in_sec", 0.18), 0.01)
	aim_weight = move_toward(aim_weight, 1.0 if aiming else 0.0, delta / aim_in)
	_apply_aim_pose()
	if _player.fpp_camera != null:
		_player.fpp_camera.set_aim_zoom(aim_weight, WeaponDatabase.get_param(equipped_weapon_id, "aim_fov", 50.0))

	if reloading:
		reload_elapsed += delta
		_update_crossbow_visuals()
		if reload_elapsed >= get_reload_duration():
			_finish_reload()

	if not evading:
		if inp.just_pressed(&"attack_light"):
			if bolt_loaded:
				fire_ranged()
			elif not reloading:
				start_reload()
		if inp.just_pressed(&"przeladuj") and not bolt_loaded and not reloading:
			start_reload()
		if _auto_reload_pending and not bolt_loaded and not reloading and _fire_recover <= 0.0:
			start_reload()
	_emit_ranged_state()


## Postawa: celowanie (aim_clip / tpp_aim_clip), gdy jest klip; inaczej postawa gotowości.
func _apply_aim_pose() -> void:
	if _animator == null:
		return
	var cfg := _anim_cfg()
	var tpp := _animator.third_person
	var idle := String(cfg.get("tpp_idle_clip" if tpp else "idle_clip", ""))
	if not _animator.has_clip(idle):
		idle = String(cfg.get("idle_clip", ""))
	var aim := String(cfg.get("tpp_aim_clip" if tpp else "aim_clip", ""))
	if not _animator.has_clip(aim):
		aim = String(cfg.get("aim_clip", ""))
	var want := aim if aim_weight >= 0.5 and _animator.has_clip(aim) else idle
	if want != _pose_clip and _animator.has_clip(want):
		_pose_clip = want
		_animator.set_weapon_idle_clip(want)


## Strzał: bełt z wylotu w punkt celowania postaci (gracz: środek ekranu; przeciwnik AI: cel z rozrzutem).
## Obrażenia liczy DamageCache w chwili trafienia (apply_projectile_hit).
func fire_ranged() -> bool:
	if not _equipped_ranged or not bolt_loaded or reloading or _fire_recover > 0.0 or _player == null:
		return false
	if _player.is_dead or _player.locomotion.is_evading() or not is_inside_tree():
		return false
	var cost := WeaponDatabase.get_param(equipped_weapon_id, "stamina_cost", 0.0)
	if cost > 0.0 and not _player.stamina.try_consume(cost):
		return false
	var sys := BoltProjectiles.get_or_create(self)
	if sys == null:
		return false
	var origin := get_muzzle_position()
	var aim_point := _player.get_aim_point(WeaponDatabase.get_param(equipped_weapon_id, "max_range", 140.0))
	var dir := aim_point - origin
	if dir.length_squared() < 0.0001:
		dir = -_player.global_transform.basis.z
	# Gracz: poprawka na opad, żeby bełt trafiał w punkt pod celownikiem (przeciwnik AI bez zmian).
	if _player.team_group == &"player":
		dir = RangedWeapon.ballistic_offset(origin, aim_point,
			WeaponDatabase.get_param(equipped_weapon_id, "bolt_speed", 62.0),
			WeaponDatabase.get_param(equipped_weapon_id, "bolt_gravity", 3.5))
	var spread := lerpf(WeaponDatabase.get_param(equipped_weapon_id, "hip_spread_deg", 1.6),
		WeaponDatabase.get_param(equipped_weapon_id, "aim_spread_deg", 0.2), aim_weight)
	dir = RangedWeapon.apply_spread(dir, spread, _ranged_rng)
	# Gracz trafia świat i przeciwników AI (warstwy 1 i 3); przeciwnik AI tylko warstwę 1 (świat i gracz),
	# więc strzela przez sojuszników — tak jak jego linia wzroku.
	var mask := (1 | 4) if _player.hostile_group == &"enemies" else 1
	var dmg := damage_cache.hit_damage(1, false, true) * _player.outgoing_damage_scale
	sys.spawn_bolt(origin, dir * WeaponDatabase.get_param(equipped_weapon_id, "bolt_speed", 62.0), self, _player,
		mask, WeaponDatabase.get_param(equipped_weapon_id, "bolt_gravity", 3.5), dmg, _right_weapon_node)
	bolt_loaded = false
	shots_fired += 1
	if _xbow_fpp != null:
		_xbow_fpp.kick()
	_fire_recover = WeaponDatabase.get_param(equipped_weapon_id, "fire_recover_sec", 0.35)
	_auto_reload_pending = bool(WeaponDatabase.get_def(equipped_weapon_id).get("auto_reload", true))
	_update_crossbow_visuals()
	sys.play_sound_at(&"shot", origin)
	var fire_clip := _ranged_clip("fire_clip")
	if _animator != null and _animator.has_clip(fire_clip):
		_animator.play_action_clip(fire_clip, 1.0)
	projectile_fired.emit(origin, dir)
	_emit_ranged_state(true)
	return true


## Wylot bełtu: znacznik Muzzle modelu; gdy wylot jest za przeszkodą (postać przy murze) albo brak modelu — oczy.
func get_muzzle_position() -> Vector3:
	if _player == null:
		return global_position
	var eye := _player.get_eye_position()
	if _xbow_muzzle == null or not is_instance_valid(_xbow_muzzle) or not _xbow_muzzle.is_inside_tree():
		return eye
	var m := _xbow_muzzle.global_position
	var q := PhysicsRayQueryParameters3D.create(eye, m, 1, [_player.get_rid()])
	if not get_world_3d().direct_space_state.intersect_ray(q).is_empty():
		return eye
	return m


func get_reload_duration() -> float:
	return WeaponDatabase.get_param(equipped_weapon_id, "reload_sec", 2.2) * maxf(reload_time_scale, 0.1)


func get_reload_ratio() -> float:
	if bolt_loaded:
		return 1.0
	if not reloading:
		return 0.0
	return clampf(reload_elapsed / maxf(get_reload_duration(), 0.01), 0.0, 1.0)


## Przeładowanie (LPM przy pustej kuszy, R albo automatycznie po strzale). Unik i trafienie je przerywają.
func start_reload() -> bool:
	if not _equipped_ranged or bolt_loaded or reloading or _player == null or _player.is_dead:
		return false
	reloading = true
	reload_elapsed = 0.0
	_auto_reload_pending = false
	aiming = false
	var clip := _ranged_clip("reload_clip")
	if _animator != null and _animator.has_clip(clip):
		_animator.play_timed_action_clip(clip, get_reload_duration())
	var sys := BoltProjectiles.get_or_create(self)
	if sys != null:
		sys.play_sound_at(&"reload", get_muzzle_position())
	_update_crossbow_visuals()
	_emit_ranged_state(true)
	return true


## Przerwane przeładowanie zaczyna się od nowa (automatycznie, gdy włączone auto_reload).
func cancel_reload() -> void:
	if not reloading:
		return
	reloading = false
	reload_elapsed = 0.0
	_auto_reload_pending = bool(WeaponDatabase.get_def(equipped_weapon_id).get("auto_reload", true)) if _equipped_ranged else false
	var clip := _ranged_clip("reload_clip")
	if _animator != null and not clip.is_empty() and _animator.get_current_clip() == clip:
		_animator.cancel_action_clip()
	_update_crossbow_visuals()
	_emit_ranged_state(true)


## Pełna kusza (przeciwnik wydany z puli reżysera).
## Stan cięciwy po ponownym wyjęciu kuszy (przeciwnik zmieniający broń: odłożona nienaładowana
## taka zostaje i przeładowuje się po wyjęciu).
func set_bolt_state(loaded: bool) -> void:
	if not _equipped_ranged:
		return
	bolt_loaded = loaded
	_auto_reload_pending = not loaded
	_update_crossbow_visuals()
	_emit_ranged_state(true)


func refill_ranged() -> void:
	reloading = false
	reload_elapsed = 0.0
	bolt_loaded = true
	aiming = false
	_auto_reload_pending = false
	_fire_recover = 0.0
	_update_crossbow_visuals()
	_emit_ranged_state(true)


func _finish_reload() -> void:
	reloading = false
	reload_elapsed = 0.0
	bolt_loaded = true
	_update_crossbow_visuals()
	_emit_ranged_state(true)


## Bełt widoczny po założeniu (85% przeładowania), cięciwa naciągnięta od 60%.
## Klip broni dystansowej: postać oglądana z zewnątrz (przeciwnik AI) bierze wariant tpp_<klucz>,
## jeśli jest w modelu; inaczej klip FPP (ten sam kontrakt co postawy w _apply_aim_pose).
func _ranged_clip(key: String) -> String:
	var cfg := _anim_cfg()
	var clip := String(cfg.get(key, ""))
	if _animator != null and _animator.third_person:
		var tpp := String(cfg.get("tpp_" + key, ""))
		if _animator.has_clip(tpp):
			return tpp
	return clip


## Ułamek przeładowania, w którym zachodzi zdarzenie z anim_map (weapons.<id>.reload_events), z wartością zapasową.
func _reload_event(event: String, fallback: float) -> float:
	var ev: Variant = _anim_cfg().get("reload_events", {})
	if ev is Dictionary and (ev as Dictionary).has(event):
		var v: Variant = (ev as Dictionary)[event]
		if v is Array and not (v as Array).is_empty():
			v = (v as Array)[0]
		return clampf(float(v), 0.0, 1.0)
	return fallback


func _update_crossbow_visuals() -> void:
	if not _equipped_ranged:
		return
	var dur := get_reload_duration()
	var spanned := bolt_loaded or (reloading and reload_elapsed >= dur * _reload_event("string_drawn", 0.6))
	if _xbow_bolt != null and is_instance_valid(_xbow_bolt):
		_xbow_bolt.visible = bolt_loaded or (reloading and reload_elapsed >= dur * _reload_event("bolt_loaded", 0.85))
	if _xbow_string_drawn != null and is_instance_valid(_xbow_string_drawn):
		_xbow_string_drawn.visible = spanned
	if _xbow_string_rest != null and is_instance_valid(_xbow_string_rest):
		_xbow_string_rest.visible = not spanned


func _emit_ranged_state(force: bool = false) -> void:
	var ratio := get_reload_ratio()
	var state := [_equipped_ranged, bolt_loaded, reloading, snappedf(ratio, 0.02), aiming]
	if not force and state == _last_ranged_state:
		return
	_last_ranged_state = state
	ranged_state_changed.emit(_equipped_ranged, bolt_loaded, reloading, ratio, aiming)


## Trafienie bełtem (wywołuje BoltProjectiles): ten sam take_hit, combo i mnożnik obrażeń co cios bronią białą.
## Postać w nietykalności uniku przepuszcza bełt.
## fallback_damage: obrażenia z chwili strzału, gdy strzelec zdążył zmienić broń.
func apply_projectile_hit(target: Node3D, dir: Vector3, hit_pos: Vector3, fallback_damage: float) -> float:
	if not is_valid_target(target):
		return 0.0
	var dmg := fallback_damage
	var tid := _target_id(target)
	var n := 0
	if _equipped_ranged:
		n = combo_tracker.register_hit(tid, true)
		dmg = damage_cache.hit_damage(n, false, true) * (_player.outgoing_damage_scale if _player != null else 1.0)
	var res := _deliver_hit(target, dmg, false, dir, false)
	weapon_hit_landed.emit(last_delivered_damage, false)
	_emit_hit_info(target, res, false, n, true, &"bolt", hit_pos)
	if _feedback != null:
		_feedback.trigger_combat_feedback(&"hit_light", hit_pos, 0.0)
	return dmg
