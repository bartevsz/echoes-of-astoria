class_name PlayerController
extends CharacterBody3D

## Kontroler gracza FPP łączący LocomotionState, StaminaSystem, FPPCamera i FPPBody (Z2.1, Z2.2, Z2.3, Z2.5).
## Całe wejście przez CombatInput: gracz czyta InputMap, przeciwnik AI (EnemyCombatant) wciska wirtualne przyciski,
## więc ruch, uniki, stamina, broń, obrażenia i śmierć są wspólne dla gracza i wrogów.

signal hp_changed(current: float, max_value: float)
signal stamina_changed(current: float, max_value: float)
signal stamina_insufficient(required: float, current: float)
## Próba uniku bez wolnego ładunku (W1): HUD podświetla znaczniki uników.
signal dodge_denied()
signal evade_state_changed(state_name: StringName, invulnerable: bool)
signal damage_taken(amount: float)
signal damage_avoided(amount: float, reason: StringName)
signal fall_landed(height: float)
signal interact_requested()
signal weapon_switch_requested()
## Bezpośredni wybór broni klawiszami 1–5 (slot 0..4: sztylet, miecz 1H, miecz 2H, topór, kusza).
signal weapon_slot_requested(slot: int)
## HP spadło do zera (gracz lub przeciwnik AI).
signal died()
## Mikstura lecząca (E): ile HP odda w czasie działania (0 = nic, np. pełne HP) i ile zostało (-1 = nieskończenie).
signal potion_used(healed: float, remaining: int)

const GameClock := preload("res://scripts/settings/game_clock.gd")
const WEAPON_SLOT_ACTIONS: Array[StringName] = [&"bron_1", &"bron_2", &"bron_3", &"bron_4", &"bron_5"]

const DEFAULT_GRAVITY: float = 14.5
const FALL_HEIGHT_THRESHOLD: float = 2.0
# TODO(blocker: B21): siła odepchnięcia po otrzymanym ciosie (m/s, wygasa w ok. 0,2–0,3 s).
const HIT_PUSH_LIGHT: float = 2.6
const HIT_PUSH_HEAVY: float = 4.6

@export var hero_level: int = 1
@export var attacker_id: int = 1
## Grupa własnej drużyny i grupa celów broni (gracz: player → enemies; przeciwnik AI: enemies → player).
@export var team_group: StringName = &"player"
@export var hostile_group: StringName = &"enemies"
## Mnożnik obrażeń zadawanych bronią (gracz 1.0; przeciwnik AI ma własny — TODO(blocker: B21)).
@export var outgoing_damage_scale: float = 1.0

## Źródło wejścia (gracz: InputMap; AI: AiCombatInput).
var combat_input: CombatInput = CombatInput.new()
var is_dead: bool = false
## Tryb testowy: obrażenia nie odejmują HP (reakcje i blok działają dalej).
var god_mode: bool = false
## Dźwięki kroków i świstu broni (WorldSFX); przeciwnicy AI używają kroków przestrzennych 3D.
var use_world_sfx: bool = true
## Przestrzenne kroki 3D zsynchronizowane z animacją nóg (używane przez przeciwników AI bez kamery FPP).
var use_spatial_npc_footsteps: bool = false
var spatial_footstep_count: int = 0
var last_spatial_footstep_surface: StringName = &""
var last_spatial_footstep_variant: int = -1

var locomotion: LocomotionState = LocomotionState.new()
const Adrenaline := preload("res://scripts/player/adrenaline.gd")

## Adrenalina (W7): tylko gracz; u przeciwników zostaje zerowa.
var adrenaline := Adrenaline.new()
var stamina: StaminaSystem = StaminaSystem.new()
var progression: CharacterProgression = CharacterProgression.new()
## Mnożnik ruchu z efektów statusu (spowolnienie lodem, zamrożenie) — ustawia StatusEffectSystem.
var status_speed_scale: float = 1.0

var max_hp: float = 150.0
var current_hp: float = 150.0
var brief_invulnerability_timer: float = 0.0

var fpp_camera: FPPCamera = null
var body_animator: CharacterAnimator = null
var weapon_controller: Node = null
var world_sfx: WorldSFX = null
## Siadanie na ławach (SeatPoint/SeatSitter); tylko gracz.
var seat_sitter: SeatSitter = null

var _was_on_floor: bool = true
var _peak_air_y: float = 0.0
var _last_reported_state: StringName = &"idle"
var _last_reported_invuln: bool = false
var _body_rest_pos: Vector3 = Vector3.ZERO
var _body_bob_follow: Vector3 = Vector3.ZERO
var _knockback_vel: Vector3 = Vector3.ZERO
## Bufor uniku (input.dodge_buffer_sec): Alt wciśnięty tuż przed końcem blokady ponownego uniku.
var _dodge_buffer_t: float = 0.0
## Wynik bloku ostatniego trafienia (&"", &"block", &"perfect_block", &"guard_break") i obrażenia po bloku — dla take_hit.
var last_block_result: StringName = &""
var last_taken_damage: float = 0.0
## Hak systemu zachowań AI (22.12): przemieszczenie kapsuły z klipu (root_travel: szarża, odepchnięcie,
## przeskok). Świat, m/s, dodawane do ruchu jak odrzut; kolizje przez move_and_slide. Gracz: zawsze zero.
var root_motion_velocity: Vector3 = Vector3.ZERO
var _npc_step_player_3d: AudioStreamPlayer3D = null
var _npc_step_recent: Dictionary = {}  # StringName -> Array[int]
var _npc_step_rng := RandomNumberGenerator.new()
var _npc_prev_anim_phase: float = -1.0
var _npc_prev_anim_name: String = ""


func _ready() -> void:
	add_to_group(team_group)
	max_hp = _compute_max_hp()
	current_hp = max_hp

	stamina.stamina_changed.connect(func(cur: float, mx: float) -> void: stamina_changed.emit(cur, mx))
	stamina.stamina_insufficient.connect(func(req: float, cur: float) -> void: stamina_insufficient.emit(req, cur))

	fpp_camera = get_node_or_null("FPPCamera") as FPPCamera
	body_animator = get_node_or_null("FPPBody") as CharacterAnimator
	weapon_controller = get_node_or_null("MeleeWeaponController")
	world_sfx = get_node_or_null("WorldSFX") as WorldSFX
	if world_sfx == null and use_world_sfx:
		world_sfx = WorldSFX.new()
		world_sfx.name = "WorldSFX"
		add_child(world_sfx)

	if team_group == &"player":
		seat_sitter = SeatSitter.new()
		seat_sitter.name = "SeatSitter"
		add_child(seat_sitter)

	if body_animator != null:
		_body_rest_pos = body_animator.position
	if fpp_camera != null:
		fall_landed.connect(fpp_camera.on_fall_landed)
		fpp_camera.footstep_bob.connect(func(_foot: int) -> void:
			if world_sfx != null:
				var gait := LocomotionState.state_to_name(locomotion.state)
				world_sfx.play_footstep_at(global_position, gait)
		)
		# Uskok: kroki przy odbiciu i lądowaniu (te same nagrania co w biegu), bez świstu.
		if body_animator != null:
			body_animator.evade_step.connect(func(_foot: int, _landing: bool) -> void:
				if world_sfx != null:
					world_sfx.play_footstep_at(global_position, &"run")
			)
	elif use_spatial_npc_footsteps:
		_npc_step_rng.seed = maxi(attacker_id, 1) * 4099
	fall_landed.connect(func(h: float) -> void:
		if world_sfx != null and h >= 0.35:
			world_sfx.play_landing(h)
	)
	if fpp_camera != null and weapon_controller != null and weapon_controller.has_method("add_look_sway"):
		fpp_camera.look_sway.connect(func(m: Vector2) -> void: weapon_controller.call("add_look_sway", m))

	# Hak 22.12 (Zdolności.md / Perki.md): progresja gracza steruje poziomem, HP i kondycją.
	if team_group == &"player" and progression != null:
		progression.changed.connect(_apply_progression)
		_apply_progression()

	hp_changed.emit(current_hp, max_hp)
	stamina_changed.emit(stamina.current, stamina.max_stamina)


## Poziom postaci → HP z tabeli bohatera (proporcja HP zachowana); Budowa C1/C2 i Atletyka → kondycja.
func _apply_progression() -> void:
	if progression == null:
		return
	var ratio := current_hp / maxf(max_hp, 0.001)
	hero_level = progression.level
	max_hp = _compute_max_hp()
	current_hp = clampf(ratio * max_hp, 0.0, max_hp) if not is_dead else current_hp
	stamina.set_modifiers(progression.max_stamina_scale(), progression.stamina_regen_rate_scale(), progression.stamina_regen_time_scale(), progression.level)
	if weapon_controller != null and weapon_controller.has_method("recalculate_damage_cache"):
		weapon_controller.call("recalculate_damage_cache")
	hp_changed.emit(current_hp, max_hp)


## Skuteczność ogłuszeń i powaleń na tej postaci (Budowa C3: −25%; przeciwnicy AI: 1.0).
func get_cc_duration_scale() -> float:
	return progression.cc_duration_scale() if team_group == &"player" and progression != null else 1.0


## Obrażenia efektu statusu (podpalenie, wychłodzenie, eksplozja): bez bloku, i-frames i reakcji na cios.
func apply_status_damage(amount: float, kind: StringName = &"fire", _source: Node = null) -> void:
	if is_dead or amount <= 0.0:
		return
	var dealt := amount
	if team_group == &"player" and progression != null:
		dealt *= progression.incoming_damage_scale(kind, PerkCombat.update_last_stand(self))
	if not god_mode:
		current_hp = maxf(0.0, current_hp - dealt)
	damage_taken.emit(dealt)
	hp_changed.emit(current_hp, max_hp)
	if current_hp <= 0.0:
		_die()


func _unhandled_input(event: InputEvent) -> void:
	if fpp_camera != null:
		if is_dead and event is InputEventMouseMotion:
			return
		# Otwarte okno UI (np. okno postaci) zabiera mysz — bez obrotu kamery gracza.
		if team_group == &"player" and CombatInput.is_ui_blocked():
			return
		fpp_camera.handle_look_input(event, self)


func _physics_process(delta: float) -> void:
	locomotion.tick_dodge_recharge(delta)
	if brief_invulnerability_timer > 0.0:
		brief_invulnerability_timer = maxf(0.0, brief_invulnerability_timer - delta)

	if is_dead:
		_physics_dead(delta)
		return
	_tick_potion(delta)

	var move_in := combat_input.get_move_vector()
	if is_seated():
		_physics_seated(delta, move_in)
		return
	var charging_heavy := _is_weapon_charging_heavy()

	# TODO(blocker: B14): klawisz zmiany broni jako placeholder `zmiana_broni` w InputMap (O17).
	if combat_input.just_pressed(&"interact"):
		interact_requested.emit()
	if combat_input.just_pressed(&"mikstura"):
		drink_potion()
	if combat_input.just_pressed(&"zmiana_broni"):
		weapon_switch_requested.emit()
	for slot in WEAPON_SLOT_ACTIONS.size():
		if combat_input.just_pressed(WEAPON_SLOT_ACTIONS[slot]):
			weapon_slot_requested.emit(slot)

	# Unik (Alt) — przerywa bieżący atak, blok, ładowanie lub przeładowanie. Wciśnięcie tuż przed końcem blokady
	# ponownego uniku czeka w buforze (24.12), żeby serie uników były płynne.
	if combat_input.just_pressed(&"dodge"):
		_dodge_buffer_t = CombatTuning.value("input", "dodge_buffer_sec", 0.18)
	if adrenaline.is_exhausted():
		_dodge_buffer_t = 0.0  # wyczerpanie: bez uników
	if _dodge_buffer_t > 0.0:
		_dodge_buffer_t -= delta
		var evade_kind := locomotion.try_trigger_evade(move_in, stamina)
		if evade_kind != &"" or not locomotion.is_evading():
			_dodge_buffer_t = 0.0
			if evade_kind == &"" and locomotion.dodge_charges <= 0:
				dodge_denied.emit()
		if evade_kind != &"" and weapon_controller != null:
			if weapon_controller.has_method("end_block"):
				weapon_controller.call("end_block")
			if weapon_controller.has_method("interrupt_attack"):
				weapon_controller.call("interrupt_attack")
		if evade_kind == &"dodge":
			if body_animator != null:
				body_animator.play_dodge(LocomotionState.evade_dir_to_name(locomotion.evade_dir), locomotion.evade_duration, move_in.x)

	# Skok (Spacja — działa także przy zerowej staminie, O14). Nie nadpisuje trwającego zamachu, ładowania ani przeładowania.
	var on_floor_now := is_on_floor()
	if combat_input.just_pressed(&"jump") and on_floor_now and not locomotion.is_evading():
		if stamina.consume_jump():
			velocity.y = LocomotionState.JUMP_VELOCITY
			locomotion.trigger_jump()
			on_floor_now = false
			if body_animator != null and not body_animator.is_playing_action_clip():
				body_animator.play_action_clip(body_animator.resolve_locomotion_clip("jump"), 1.0)

	# Prędkość pozioma względem osi gracza / kamery FPP (niezależna od stanu bojowego — Z2.1).
	# Hak 22.12: Atletyka (prędkość, dystans uniku) i efekty statusu (spowolnienie, zamrożenie).
	var prog_move := progression.move_speed_scale() if team_group == &"player" and progression != null else 1.0
	var prog_evade := progression.dodge_distance_scale() if team_group == &"player" and progression != null else 1.0
	var block_mult := 1.0
	if weapon_controller != null and weapon_controller.has_method("block_speed_mult"):
		block_mult = float(weapon_controller.call("block_speed_mult"))
	locomotion.speed_scale = prog_move * status_speed_scale * block_mult * adrenaline.move_mult()
	locomotion.evade_scale = prog_evade * status_speed_scale
	var local_vel := locomotion.step(delta, move_in, on_floor_now, velocity.y, charging_heavy)
	var world_horiz := (global_transform.basis * local_vel)
	# Odrzut po trafieniu dodaje się do ruchu i wygasa sprężyście.
	_knockback_vel = _knockback_vel.move_toward(Vector3.ZERO, 16.0 * delta)
	velocity.x = world_horiz.x + _knockback_vel.x + root_motion_velocity.x
	velocity.z = world_horiz.z + _knockback_vel.z + root_motion_velocity.z

	if not on_floor_now:
		velocity.y -= DEFAULT_GRAVITY * delta
		_peak_air_y = maxf(_peak_air_y, global_position.y)
	elif velocity.y < 0.0:
		velocity.y = -0.1

	move_and_slide()

	# Kontrakt fall_landed(height) dla Z2.4 (próg 2 m w fazie 4).
	var landed_now := is_on_floor()
	if not _was_on_floor and landed_now:
		var fall_h := maxf(0.0, _peak_air_y - global_position.y)
		if fall_h >= 0.05:
			fall_landed.emit(fall_h)
		_peak_air_y = global_position.y
	elif landed_now:
		_peak_air_y = global_position.y
	_was_on_floor = landed_now

	_tick_adrenaline(delta)
	stamina.update(delta)

	# Synchronizacja animacji ruchu i sygnału nietykalności.
	var state_name := LocomotionState.state_to_name(locomotion.state)
	var invuln_now := is_invulnerable()
	if state_name != _last_reported_state or invuln_now != _last_reported_invuln:
		_last_reported_state = state_name
		_last_reported_invuln = invuln_now
		evade_state_changed.emit(state_name, invuln_now)

	if body_animator != null and not locomotion.is_evading():
		body_animator.play_locomotion(state_name)

	if fpp_camera == null and use_spatial_npc_footsteps:
		_tick_spatial_npc_footsteps(landed_now, state_name)

	if fpp_camera != null:
		# Bujanie głowy z rzeczywistej prędkości po kolizjach (przy ścianie postać stoi, więc kamera się nie buja).
		var real_vel := get_real_velocity()
		var bob_off := fpp_camera.update_head_bob(delta, Vector2(real_vel.x, real_vel.z).length(), landed_now, state_name)
		# Hak 22.12: ciężki oddech przy niskiej staminie (lekkie kołysanie kamery i rąk).
		fpp_camera.update_condition(delta, stamina.current / maxf(stamina.max_stamina, 1.0))
		if body_animator != null:
			# Ramiona i broń podążają za bujaniem z naturalną bezwładnością (72% amplitudy, wygładzone sprężyście).
			_body_bob_follow = _body_bob_follow.lerp(bob_off * 0.72, 1.0 - exp(-14.0 * delta))
			body_animator.position = _body_rest_pos + _body_bob_follow
		var evade_view := locomotion.is_evading() or (body_animator != null and body_animator.is_evade_clip())
		fpp_camera.update_evade_follow(delta, evade_view, _head_pose_in_player_space())
		var safe_anchor := global_position + Vector3(0.0, 1.48, 0.0)
		if locomotion.is_evading():
			# W uniku kotwica opada razem z głową, żeby kolizja nie wypychała kamery do pozycji stojącej.
			safe_anchor.y += minf(0.0, fpp_camera.evade_offset.y)
		fpp_camera.update_wall_collision(safe_anchor, [get_rid()])


func _tick_adrenaline(delta: float) -> void:
	if team_group != &"player":
		return
	adrenaline.tick(delta, stamina.current)
	stamina.adrenaline_regen_scale = adrenaline.regen_scale()


## Celne trafienie własną bronią (woła MeleeWeaponController).
func note_hit_dealt(heavy: bool, blocked: bool) -> void:
	if team_group == &"player" and not is_dead:
		adrenaline.hit_dealt(heavy, blocked)


func is_seated() -> bool:
	return seat_sitter != null and seat_sitter.is_seated()


## Siedzenie: bez ruchu i ataków; interact, skok albo ruch wstają. Kamera dalej liczy bujanie i kolizję ze ścianą.
func _physics_seated(delta: float, move_in: Vector2) -> void:
	velocity = Vector3.ZERO
	_knockback_vel = Vector3.ZERO
	seat_sitter.tick_seated(move_in)
	_tick_adrenaline(delta)
	stamina.update(delta)
	if fpp_camera != null:
		var bob_off := fpp_camera.update_head_bob(delta, 0.0, true, &"idle")
		fpp_camera.update_condition(delta, stamina.current / maxf(stamina.max_stamina, 1.0))
		if body_animator != null:
			body_animator.position = _body_rest_pos + bob_off * 0.2
		fpp_camera.update_evade_follow(delta, false, Transform3D.IDENTITY)
		fpp_camera.update_wall_collision(global_position + Vector3(0.0, 1.05, 0.0), [get_rid()])


## Poza kości głowy (pozycja i obrót) w przestrzeni gracza; IDENTITY, gdy brak szkieletu.
func _head_pose_in_player_space() -> Transform3D:
	if body_animator == null or body_animator.skeleton == null:
		return Transform3D.IDENTITY
	var skel := body_animator.skeleton
	var bones: Dictionary = body_animator.anim_map.get("bones", {})
	var idx := skel.find_bone(String(bones.get("head", "Head")))
	if idx < 0:
		return Transform3D.IDENTITY
	var head_world := skel.global_transform * skel.get_bone_global_pose(idx)
	return global_transform.affine_inverse() * head_world


## Ładowanie ciężkiego ciosu, celowanie lub przeładowanie kuszy: wolniejszy ruch.
func _is_weapon_charging_heavy() -> bool:
	if weapon_controller != null and weapon_controller.has_method("slows_movement"):
		return bool(weapon_controller.call("slows_movement"))
	if weapon_controller != null and weapon_controller.has_method("is_charging_heavy"):
		return bool(weapon_controller.call("is_charging_heavy"))
	return false


func is_invulnerable() -> bool:
	return locomotion.is_invulnerable() or brief_invulnerability_timer > 0.0


func grant_brief_invulnerability(duration: float) -> void:
	brief_invulnerability_timer = maxf(brief_invulnerability_timer, duration)


## Odbiera cios albo pocisk wroga: i-frames uniku / nietykalność (Z2.3), potem uniesiony blok.
func receive_enemy_attack(damage: float, attacker: Node = null, is_heavy: bool = false) -> bool:
	last_block_result = &""
	last_taken_damage = 0.0
	if is_dead:
		return false
	if is_invulnerable():
		damage_avoided.emit(damage, &"iframes")
		PerkCombat.mark_failed_attack(attacker)
		PerkCombat.note_combat(self)
		return false

	var dealt := maxf(0.0, damage)
	# Blok (Shift, 24.12): obrażenia ×block.damage_mult za staminę; ciężki cios albo brak staminy łamie gardę.
	if weapon_controller != null and weapon_controller.has_method("try_block_incoming"):
		var br: Dictionary = weapon_controller.call("try_block_incoming", attacker, dealt, is_heavy)
		last_block_result = StringName(br.get("result", &""))
		dealt = float(br.get("damage", dealt))
		if last_block_result == &"none":
			last_block_result = &""
		elif last_block_result == &"perfect_block":
			damage_avoided.emit(damage, &"perfect_block")
			adrenaline.note_combat()
			PerkCombat.note_combat(self)
			return true
	# Hak 22.12: Budowa (0,7%/poziom, Hartowanie, Niezłomność) — obrażenia fizyczne otrzymywane przez gracza.
	if team_group == &"player" and progression != null:
		PerkCombat.note_combat(self)
		dealt *= progression.incoming_damage_scale(&"physical", PerkCombat.update_last_stand(self))
	if not god_mode:
		current_hp = maxf(0.0, current_hp - dealt)
	last_taken_damage = dealt
	if team_group == &"player" and damage > 0.0:
		if last_block_result == &"block":
			adrenaline.note_combat()
		else:
			adrenaline.hit_received()
	damage_taken.emit(dealt)
	hp_changed.emit(current_hp, max_hp)
	if current_hp <= 0.0:
		_die()
	return true


## Wspólny kontrakt trafienia bronią (ten sam co EnemyMannequin.take_hit) dla gracza i przeciwników AI:
## i-frames i blok → odjęcie HP → odrzut i reakcja na trafienie → śmierć przy 0 HP.
## _melee: false dla pocisku (bełt); gracz nie rozróżnia, przeciwnik AI dobiera po tym reakcję.
func take_hit(damage: float, _attacker_id: int, is_heavy: bool, direction: Vector3, attacker: Node = null, _melee: bool = true) -> Dictionary:
	if is_dead:
		return {"dealt": 0.0, "reaction": &"dead", "enemy_id": attacker_id}
	var landed := receive_enemy_attack(damage, attacker, is_heavy)
	if not landed:
		return {"dealt": 0.0, "reaction": &"avoided", "enemy_id": attacker_id, "remaining_hp": current_hp}
	var flat := Vector3(direction.x, 0.0, direction.z)
	# Budowa C3/D1–D4: odrzut gracza słabszy, a z szansą D3/D4 całkowicie uniknięty (gracz nie ma jeszcze ogłuszeń i spowolnień).
	var push_scale := 1.0
	if team_group == &"player" and progression != null:
		push_scale = 0.0 if PerkCombat.roll("debuff_avoid", progression.debuff_avoid_chance()) else get_cc_duration_scale() * progression.debuff_effect_scale()
	# Siła uderzenia broni atakującego (24.12): topór i miecz 2H odrzucają mocniej niż sztylet.
	push_scale *= attacker_impact(attacker, "knock")
	var blocked := last_block_result in [&"block", &"perfect_block"]
	var broken := last_block_result == &"guard_break"
	if blocked:
		push_scale *= 0.35
	elif broken:
		push_scale *= 1.0
		if flat.length_squared() > 0.0001:
			_knockback_vel += flat.normalized() * CombatTuning.value("block", "guard_break_knockback", 5.5)
	if flat.length_squared() > 0.0001:
		_knockback_vel += flat.normalized() * (HIT_PUSH_HEAVY if is_heavy else HIT_PUSH_LIGHT) * push_scale
	if not is_dead and not blocked:
		_on_hit_taken(damage, is_heavy or broken)
	var reaction: StringName = &"dead" if is_dead else (&"stagger" if is_heavy else &"flinch")
	if blocked:
		reaction = &"blocked"
	elif broken:
		reaction = &"guard_break"
	return {
		"dealt": last_taken_damage if (blocked or broken) else damage,
		"reaction": reaction,
		"enemy_id": attacker_id,
		"remaining_hp": current_hp,
	}


## Mnożnik z sekcji impact (weight, knock, kick, fov) broni, którą trzyma atakujący; 1.0 bez broni.
static func attacker_impact(attacker: Node, key: String) -> float:
	if attacker == null or not ("weapon_controller" in attacker):
		return 1.0
	var wc: Variant = attacker.get("weapon_controller")
	if wc == null or not ("equipped_weapon_id" in wc):
		return 1.0
	return CombatTuning.weapon("impact", StringName(wc.get("equipped_weapon_id")), key, 1.0)


## Impuls ruchu (krok w przód przy zamachu, odrzut) — dodawany do prędkości i wygasający jak odrzut.
func add_impulse(v: Vector3) -> void:
	_knockback_vel += Vector3(v.x, 0.0, v.z)


## Oczy postaci: kamera FPP gracza albo wysokość oczu (przeciwnik AI).
func get_eye_position() -> Vector3:
	if fpp_camera != null and fpp_camera.camera != null and fpp_camera.camera.is_inside_tree():
		return fpp_camera.camera.global_position
	return global_position + Vector3(0.0, 1.55, 0.0)


## Punkt celowania broni dystansowej: gracz celuje środkiem ekranu (promień z kamery FPP do pierwszej
## przeszkody lub postaci). Przeciwnik AI nadpisuje (cel z wyprzedzeniem i rozrzutem).
func get_aim_point(max_range: float) -> Vector3:
	var origin := get_eye_position()
	var forward := -global_transform.basis.z
	if fpp_camera != null and fpp_camera.camera != null and fpp_camera.camera.is_inside_tree():
		forward = -fpp_camera.camera.global_basis.z
	var to := origin + forward * max_range
	if not is_inside_tree():
		return to
	var q := PhysicsRayQueryParameters3D.create(origin, to, 1 | 4, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return (hit.get("position", to) as Vector3) if not hit.is_empty() else to


## Odrzut (np. kopnięcie). trigger_reaction = false pomija ponowne _on_hit_taken po take_hit.
func knockback(origin: Vector3, strength: float, trigger_reaction: bool = true) -> void:
	if is_dead:
		return
	var dir := global_position - origin
	dir.y = 0.0
	if dir.length_squared() < 0.0001:
		dir = global_transform.basis.z
	_knockback_vel += dir.normalized() * strength * 0.7
	if trigger_reaction:
		_on_hit_taken(0.0, true)


## Przywraca postać po śmierci (odrodzenie gracza lub ponowne użycie przeciwnika z puli).
func revive() -> void:
	is_dead = false
	max_hp = _compute_max_hp()
	current_hp = max_hp
	_knockback_vel = Vector3.ZERO
	velocity = Vector3.ZERO
	brief_invulnerability_timer = 0.0
	locomotion = LocomotionState.new()
	stamina.reset()
	adrenaline.reset()
	if weapon_controller != null:
		if weapon_controller.has_method("interrupt_attack"):
			weapon_controller.call("interrupt_attack")
		if "combo_tracker" in weapon_controller and weapon_controller.combo_tracker != null:
			weapon_controller.combo_tracker.reset()
		if "block_cooldown_t" in weapon_controller:
			weapon_controller.end_block()  # śmierć w trakcie bloku: garda opada, przerwa liczy się od nowa
			weapon_controller.block_cooldown_t = 0.0
		if weapon_controller.has_method("is_ranged_equipped") and bool(weapon_controller.call("is_ranged_equipped")):
			if weapon_controller.has_method("refill_ranged"):
				weapon_controller.call("refill_ranged")
	root_motion_velocity = Vector3.ZERO
	if body_animator != null:
		body_animator.cancel_action_clip(true)
		if body_animator.smoother != null:
			body_animator.smoother.reset()  # ożywienie to teleport, bez przejścia z pozy śmierci
		body_animator.visible = true
	hp_changed.emit(current_hp, max_hp)
	stamina_changed.emit(stamina.current, stamina.max_stamina)


## Maksymalne HP postaci (gracz: tabela bohatera; przeciwnik AI nadpisuje tabelą wroga).
func _compute_max_hp() -> float:
	return HpScaling.hero_max_hp(hero_level)


## Hak reakcji na trafienie (gracz FPP: brak klipu; przeciwnik AI: klip trafienia i ogłuszenie).
func _on_hit_taken(_damage: float, is_heavy: bool) -> void:
	# Hak 22.12: gracz FPP — szarpnięcie kamery po potężnym ciosie (bez zmiany sterowania).
	if is_heavy and fpp_camera != null:
		fpp_camera.add_hit_kick(1.0)


func _die() -> void:
	if is_dead:
		return
	is_dead = true
	adrenaline.reset()
	_potion_heal_left = 0.0
	if weapon_controller != null and weapon_controller.has_method("interrupt_attack"):
		weapon_controller.call("interrupt_attack")
	died.emit()


## Przestrzenne kroki 3D dla postaci NPC/AI (zsynchronizowane z fazą animacji stóp).
func _tick_spatial_npc_footsteps(on_floor: bool, state_name: StringName) -> void:
	if body_animator == null or body_animator.anim_player == null:
		_npc_prev_anim_phase = -1.0
		return
	var moving := on_floor and (state_name == &"walk" or state_name == &"run")
	var horiz_speed := Vector2(velocity.x, velocity.z).length()
	var ap := body_animator.anim_player
	if not moving or horiz_speed < 0.35 or not ap.is_playing() or ap.current_animation_length <= 0.05:
		_npc_prev_anim_phase = -1.0
		_npc_prev_anim_name = ""
		return
	var cur_name := String(ap.current_animation)
	var phase := clampf(ap.current_animation_position / ap.current_animation_length, 0.0, 1.0)
	if cur_name != _npc_prev_anim_name or _npc_prev_anim_phase < 0.0:
		_npc_prev_anim_name = cur_name
		_npc_prev_anim_phase = phase
		return
	var prev := _npc_prev_anim_phase
	_npc_prev_anim_phase = phase
	var crossed := false
	for mark: float in [0.22, 0.72]:
		if (prev < mark and phase >= mark) or (phase < prev and (prev < mark or phase >= mark)):
			crossed = true
			break
	if not crossed:
		return
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam != null and global_position.distance_squared_to(cam.global_position) > WorldSFX.NPC_MAX_DISTANCE * WorldSFX.NPC_MAX_DISTANCE:
		return
	if _npc_step_player_3d == null:
		_npc_step_player_3d = AudioStreamPlayer3D.new()
		_npc_step_player_3d.name = "NpcFootstepSFX"
		_npc_step_player_3d.position = Vector3(0.0, 0.12, 0.0)
		WorldSFX.configure_npc_player_3d(_npc_step_player_3d)
		add_child(_npc_step_player_3d)
	var surf := WorldSFX.detect_surface_static(global_position)
	if not _npc_step_recent.has(surf):
		var arr: Array[int] = []
		_npc_step_recent[surf] = arr
	var res := WorldSFX.play_3d_footstep(_npc_step_player_3d, global_position, state_name, _npc_step_recent[surf] as Array[int], _npc_step_rng)
	spatial_footstep_count += 1
	last_spatial_footstep_surface = res["surface"] as StringName
	last_spatial_footstep_variant = int(res["variant"])


## Martwa postać tylko opada na ziemię i wyhamowuje (bez wejścia i bez ataków).
func _physics_dead(delta: float) -> void:
	_knockback_vel = _knockback_vel.move_toward(Vector3.ZERO, 16.0 * delta)
	velocity.x = _knockback_vel.x
	velocity.z = _knockback_vel.z
	if not is_on_floor():
		velocity.y -= DEFAULT_GRAVITY * delta
	elif velocity.y < 0.0:
		velocity.y = -0.1
	move_and_slide()


# --- mikstura lecząca (E) ------------------------------------------------------------------------------------------

var _potion_cooldown_until_msec: int = 0
## HP, które działająca mikstura ma jeszcze oddać, i tempo leczenia [HP/s].
var _potion_heal_left: float = 0.0
var _potion_heal_total: float = 0.0
var _potion_heal_rate: float = 0.0
## Pozostałe mikstury; -1 = nieskończenie (prośba użytkownika 23.12: „na razie infinite”).
var potions_left: int = -1


static func _potions_infinite() -> bool:
	return bool(CombatTuning.section("potion").get("infinite", true))


## Wypicie mikstury: leczy część maks. HP stopniowo (wartości w `combat_feel.json` → `potion`). Następną można wypić,
## gdy poprzednia przestanie działać. Zwraca HP, które mikstura odda w całym czasie działania (0 = nie wypito).
func drink_potion() -> float:
	if is_dead or is_healing():
		return 0.0
	var now := GameClock.msec()
	if now < _potion_cooldown_until_msec:
		return 0.0
	if not _potions_infinite() and potions_left == 0:
		potion_used.emit(0.0, 0)
		return 0.0
	var remaining := -1 if _potions_infinite() else potions_left
	if current_hp >= max_hp:
		potion_used.emit(0.0, remaining)
		return 0.0
	_potion_cooldown_until_msec = now + int(CombatTuning.value("potion", "cooldown_sec", 1.0) * 1000.0)
	var amount := max_hp * CombatTuning.value("potion", "heal_fraction", 0.4)
	_potion_heal_left = amount
	_potion_heal_total = amount
	_potion_heal_rate = amount / maxf(CombatTuning.value("potion", "heal_duration_sec", 4.0), 0.05)
	if remaining > 0:
		potions_left -= 1
		remaining = potions_left
	potion_used.emit(amount, remaining)
	return amount


func is_healing() -> bool:
	return _potion_heal_left > 0.0


func has_potion() -> bool:
	return _potions_infinite() or potions_left != 0


## Postęp do następnej mikstury 0..1 (dla HUD): 1 = można pić, mniej = poprzednia działa albo trwa odstęp.
func potion_ready_ratio() -> float:
	var cooldown_ms := CombatTuning.value("potion", "cooldown_sec", 1.0) * 1000.0
	var ratio := 1.0
	if cooldown_ms > 0.0:
		ratio = clampf(1.0 - float(_potion_cooldown_until_msec - GameClock.msec()) / cooldown_ms, 0.0, 1.0)
	if is_healing():
		ratio = minf(ratio, 1.0 - _potion_heal_left / maxf(_potion_heal_total, 0.001))
	return ratio


func _tick_potion(delta: float) -> void:
	if _potion_heal_left <= 0.0:
		return
	var step := minf(_potion_heal_rate * delta, _potion_heal_left)
	_potion_heal_left -= step
	if current_hp < max_hp:
		current_hp = minf(max_hp, current_hp + step)
		hp_changed.emit(current_hp, max_hp)
