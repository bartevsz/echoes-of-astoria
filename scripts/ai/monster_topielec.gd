class_name MonsterTopielec
extends ArenaMonster

## Topielec: nasiakniety woda upior utopca (slowianskie podania o duszach topielcow ciagnacych ludzi pod wode).
## Trzy ataki z telegrafami:
##  - spit      „Plwocina z bloto-wody”: odchylona glowa i zielona poswiata, potem pocisk z grawitacja; trafienie
##              zadaje obrazenia i spowalnia gracza (StatusEffectSystem.apply_slow);
##  - grab      „Chwyt topielca”: wyciagniete rece, krotki wypad; trafiony gracz jest trzymany hold_sec sekund,
##              przeciagany do potwora, tracac HP co tick_sec i spowolniony; chwyt pekna po obrazeniach >= break_damage_pct
##              maks. HP potwora albo po jego ogluszeniu;
##  - submerge  „Zanurzenie i zasadzka”: topielec tonie w podlodze (nietykalny, poza grupa enemies), plynie pod ziemia
##              za plecy gracza, znaczy miejsce wynurzenia rosnacym wirem metnej wody przez telegraph sekund i wybucha spod ziemi
##              (obrazenia + odrzut w promieniu burst_radius); potem jest odsloniety (wieksze obrazenia) przez exposed sekund.

const SINK_DEPTH: float = 2.4

var _phase_t: float = 0.0
var _shot_fired: bool = false
var _grabbed: bool = false
var _hold_t: float = 0.0
var _tick_t: float = 0.0
var _drag_t: float = 0.0
var _grip_damage: float = 0.0
var _lunge_done: bool = false
var _amb_point: Vector3 = Vector3.ZERO
var _mark: MeshInstance3D = null
var _submerged: bool = false
var projectiles_fired: int = 0
var grabs_started: int = 0
var ambushes: int = 0


func _preferred_distance() -> float:
	return 2.1


func _chase_speed(dist: float) -> float:
	return float(kind_cfg.get("run_speed", 3.3)) if dist > 6.0 else float(kind_cfg.get("walk_speed", 1.5))


func _is_vulnerable() -> bool:
	return not _submerged


func _can_be_staggered() -> bool:
	return not _submerged and not (attack_key == &"submerge" and attack_phase in [&"dive", &"travel", &"telegraph", &"emerge"])


func _choose_attack(dist: float) -> StringName:
	var g := attack_cfg(&"grab")
	if cooldown_ready(&"grab") and dist <= float(g.get("range_max", 2.8)):
		return &"grab"
	var s := attack_cfg(&"spit")
	var u := attack_cfg(&"submerge")
	var can_spit := cooldown_ready(&"spit") and dist >= float(s.get("range_min", 5.0)) and dist <= float(s.get("range_max", 18.0))
	var can_dive := cooldown_ready(&"submerge") and dist >= float(u.get("range_min", 4.0)) and dist <= float(u.get("range_max", 16.0))
	if can_spit and can_dive:
		return &"spit" if _rng.randf() < 0.5 else &"submerge"
	if can_dive:
		return &"submerge"
	if can_spit:
		return &"spit"
	return &""


func _time_to_hit(key: StringName) -> float:
	var c := attack_cfg(key)
	match key:
		&"spit":
			# zamach i lot plwociny do miejsca, w którym gracz stoi teraz
			var dist := flat_dist_to_target() if target != null else 0.0
			return float(c.get("windup", 0.95)) + dist / maxf(float(c.get("speed", 15.0)), 0.1)
		&"grab":
			return float(c.get("windup", 0.7)) + 0.2  # 0.2 s doskoku
	return -1.0


func _begin_attack(key: StringName) -> void:
	_phase_t = 0.0
	match key:
		&"spit":
			_shot_fired = false
			set_telegraph(true, Color(0.3, 1.0, 0.5))
		&"grab":
			_grabbed = false
			_lunge_done = false
			_hold_t = 0.0
			_tick_t = 0.0
			_drag_t = 0.0
			_grip_damage = 0.0
			set_telegraph(true, Color(0.5, 0.9, 1.0))
		&"submerge":
			attack_phase = &"dive"
			ambushes += 1
			_submerged = true
			set_telegraph(false)
			_mark = make_ground_mark(global_position, 1.4, MARK_WATER, GroundMark.STYLE_WATER, float(attack_cfg(&"submerge").get("dive", 0.7)) * 0.6)


func _tick_attack(delta: float) -> void:
	match attack_key:
		&"spit":
			_tick_spit(delta)
		&"grab":
			_tick_grab(delta)
		&"submerge":
			_tick_submerge(delta)
		_:
			end_attack(0.0)


func _tick_spit(delta: float) -> void:
	var c := attack_cfg(&"spit")
	face_dir(flat_dir_to_target(), delta, 8.0)
	if not _shot_fired:
		if attack_t >= float(c.get("windup", 0.95)):
			_shot_fired = true
			attack_phase = &"recover"
			set_telegraph(false)
			_fire_spit(c)
			attack_t = 0.0
		return
	if attack_t >= float(c.get("recover", 0.7)):
		end_attack(float(c.get("cooldown", 4.5)))


## Punkt wylotu plwociny: paszcza modelu (Marker_Mouth), lekko przed zebami.
func _mouth_world() -> Vector3:
	return marker_position(&"Marker_Mouth", global_position + Vector3(0.0, 1.55, 0.0)) - global_transform.basis.z * 0.1


func _fire_spit(c: Dictionary) -> void:
	if target == null:
		return
	var from := _mouth_world()
	var aim := target.global_position + Vector3(0.0, 1.0, 0.0)
	var speed := float(c.get("speed", 15.0))
	var dist := from.distance_to(aim)
	var flight := dist / speed
	var vel := (aim - from) / maxf(flight, 0.05)
	vel.y += 0.5 * float(c.get("gravity", 4.0)) * flight
	MonsterProjectile.launch(self, from, vel, c, damage_value(float(c.get("damage_pct", 0.025))))
	projectiles_fired += 1


func _tick_grab(delta: float) -> void:
	var c := attack_cfg(&"grab")
	if not _grabbed:
		if attack_phase == &"windup":
			face_dir(flat_dir_to_target(), delta, 9.0)
			if attack_t >= float(c.get("windup", 0.7)):
				attack_phase = &"lunge"
				_phase_t = 0.0
				set_telegraph(false)
		elif attack_phase == &"lunge":
			_phase_t += delta
			_scripted_motion = true
			var d := -global_transform.basis.z
			velocity.x = d.x * float(c.get("lunge", 1.2)) / 0.2
			velocity.z = d.z * float(c.get("lunge", 1.2)) / 0.2
			if _phase_t >= 0.2 and not _lunge_done:
				_lunge_done = true
				_scripted_motion = false
				velocity.x = 0.0
				velocity.z = 0.0
				var res := hit_player_cone(damage_value(float(c.get("damage_pct", 0.012))), float(c.get("reach", 2.5)), float(c.get("arc_cos", 0.5)), &"grab", false, false)
				if float(res.get("dealt", 0.0)) > 0.0:
					_grabbed = true
					grabs_started += 1
					attack_phase = &"hold"
					_hold_t = 0.0
					_tick_t = 0.0
					_drag_t = 0.0
				else:
					attack_phase = &"recover"
					attack_t = 0.0
		elif attack_phase == &"recover":
			if attack_t >= float(c.get("recover", 1.0)):
				end_attack(float(c.get("cooldown", 8.0)))
		return
	# chwyt trwa
	if target == null or target.is_dead:
		_release_grab(c)
		return
	_hold_t += delta
	_tick_t += delta
	_drag_t += delta
	face_dir(flat_dir_to_target(), delta, 8.0)
	var sys := StatusEffectSystem.get_or_create(target)
	if sys != null:
		sys.apply_slow(target, float(c.get("slow_amount", 0.6)), 0.4, self)
	var to := target.global_position - global_position
	to.y = 0.0
	if _drag_t >= 0.15:
		_drag_t = 0.0
		if to.length() > float(c.get("stop_distance", 1.15)):
			var far := target.global_position + to.normalized() * 2.0  # origin za graczem: odrzut ciagnie ku potworowi
			target.knockback(far, float(c.get("drag_strength", 3.2)) * 0.35, false)
	if _tick_t >= float(c.get("tick_sec", 0.6)):
		_tick_t = 0.0
		deal_damage_to_player(damage_value(float(c.get("damage_pct", 0.012))), &"grab_tick", false, false, to)
	if _hold_t >= float(c.get("hold_sec", 3.2)) or _grip_damage >= max_hp * float(c.get("break_damage_pct", 0.08)):
		_release_grab(c)


func _release_grab(c: Dictionary) -> void:
	_grabbed = false
	attack_phase = &"recover"
	attack_t = 0.0
	if target != null and is_instance_valid(target):
		var sys := StatusEffectSystem.find(target)
		if sys != null:
			sys.apply_slow(target, float(c.get("slow_amount", 0.6)) * 0.5, 0.8, self)


func _tick_submerge(delta: float) -> void:
	var c := attack_cfg(&"submerge")
	_phase_t += delta
	match attack_phase:
		&"dive":
			if _phase_t >= float(c.get("dive", 0.7)):
				attack_phase = &"travel"
				_phase_t = 0.0
				visual.visible = false
				remove_from_group(&"enemies")
				collision_layer = 0
				_scripted_motion = true
				if _mark != null:
					free_mark(_mark)
					_mark = null
		&"travel":
			_amb_point = _ambush_point(c)
			var to := _amb_point - global_position
			to.y = 0.0
			var spd := float(c.get("travel_speed", 6.0))
			if to.length() > 0.35 and _phase_t < 4.0:
				var v := to.normalized() * spd
				velocity.x = v.x
				velocity.z = v.z
				face_dir(to.normalized(), delta, 10.0)
			else:
				velocity.x = 0.0
				velocity.z = 0.0
				attack_phase = &"telegraph"
				_phase_t = 0.0
				_mark = make_ground_mark(global_position, float(c.get("burst_radius", 2.3)), MARK_WATER, GroundMark.STYLE_WATER, float(c.get("telegraph", 1.0)))
				attack_telegraph.emit(&"submerge", float(c.get("telegraph", 1.0)))
		&"telegraph":
			velocity.x = 0.0
			velocity.z = 0.0
			if _phase_t >= float(c.get("telegraph", 1.0)):
				attack_phase = &"emerge"
				_phase_t = 0.0
				visual.visible = true
				_submerged = false
				add_to_group(&"enemies")
				collision_layer = 4
				_scripted_motion = false
				face_dir(flat_dir_to_target(), 1.0, 30.0)
				_burst(c)
				if _mark != null:
					free_mark(_mark)
					_mark = null
		&"emerge":
			if _phase_t >= 0.25:
				attack_phase = &"exposed"
				_phase_t = 0.0
				damage_taken_mult = float(c.get("exposed_damage_mult", 1.25))
		&"exposed":
			face_dir(flat_dir_to_target(), delta, 3.0)
			if _phase_t >= float(c.get("exposed", 1.4)):
				damage_taken_mult = 1.0
				end_attack(float(c.get("cooldown", 11.0)))


func _ambush_point(c: Dictionary) -> Vector3:
	if target == null:
		return global_position
	var back := target.global_transform.basis.z
	back.y = 0.0
	back = back.normalized() if back.length_squared() > 0.0001 else Vector3.BACK
	var p := target.global_position + back * float(c.get("behind_distance", 1.9))
	p.y = global_position.y
	return p


func _burst(c: Dictionary) -> void:
	if target == null or target.is_dead:
		return
	var to := target.global_position - global_position
	var dy := absf(to.y)
	to.y = 0.0
	if to.length() <= float(c.get("burst_radius", 2.3)) and dy < 2.2:
		var res := deal_damage_to_player(damage_value(float(c.get("damage_pct", 0.05))), &"submerge", true, false, to)
		if float(res.get("dealt", 0.0)) > 0.0:
			target.knockback(global_position, float(c.get("knockback", 7.0)), false)


func _on_damaged(dealt: float, _is_heavy: bool) -> void:
	if attack_key == &"grab" and _grabbed:
		_grip_damage += dealt


func _interrupt_attack() -> void:
	_grabbed = false
	damage_taken_mult = 1.0
	if _submerged:
		_submerged = false
		if visual != null:
			visual.visible = true
		if not is_in_group(&"enemies") and not is_dead:
			add_to_group(&"enemies")
		collision_layer = 4 if not is_dead else 0
	if _mark != null:
		free_mark(_mark)
		_mark = null
	_scripted_motion = false


func _on_reset() -> void:
	_submerged = false
	_grabbed = false
	_mark = null
	projectiles_fired = 0
	grabs_started = 0
	ambushes = 0


func _on_death() -> void:
	damage_taken_mult = 1.0


## Ciezki, rozkolysany chod utopca: cialo opada przy kazdym postawieniu stopy, miednica idzie za noga podporowa,
## tulow i glowa spozniaja sie, luzne rece wisza i dolatuja. Nogi prowadzi MonsterGait (faza: 0 = lewa stopa staje).
func _locomotion_pose(w: float, breath: float) -> Dictionary:
	var out: Dictionary = {}
	if gait == null:
		return super(w, breath)
	var g := gait.blend
	var run := gait.run
	var f := gait.fwd
	var step := cos(_gait)               # +1: lewa noga z przodu
	var over := cos(_gait - 1.9)         # +1: ciezar na lewej nodze
	var lag := cos(_gait - 0.75)
	var dip := cos(2.0 * _gait - lerpf(0.5, 2.4, run))
	var amp := lerpf(1.0, 1.35, run)
	out[&"shift"] = Vector3(-0.065 * over * (1.0 - 0.5 * run), -0.035 - 0.03 * dip * amp - 0.05 * run, 0.0) * g
	out[&"Pelvis"] = Vector3(0.0, -0.13 * step * f, 0.055 * over) * g
	out[&"Torso"] = Vector3(-0.05 - 0.2 * run * maxf(f, 0.0) - 0.035 * dip - 0.16 * gait.lean, 0.2 * lag * f, -0.1 * over) * g
	out[&"Head"] = Vector3(0.05 + 0.2 * run + 0.05 * cos(2.0 * _gait - 1.4), -0.08 * lag * f, 0.07 * cos(_gait - 2.6)) * g
	out[&"Jaw"] = Vector3(-0.12 - 0.3 * run, 0.0, 0.0) * g
	var swing := 0.34 * lag * f * amp
	out[&"ArmL"] = Vector3(-swing + 0.3 * run - 0.12 * gait.lean, 0.0, -0.08 - 0.06 * over) * g
	out[&"ArmR"] = Vector3(swing + 0.3 * run - 0.12 * gait.lean, 0.0, 0.08 - 0.06 * over) * g
	out[&"ForeL"] = Vector3(0.1 + 0.4 * run + 0.22 * maxf(0.0, cos(_gait - PI - 1.2)), 0.0, 0.0) * g
	out[&"ForeR"] = Vector3(0.1 + 0.4 * run + 0.22 * maxf(0.0, cos(_gait - 1.2)), 0.0, 0.0) * g
	out[&"body"] = Vector3(0.0, -0.05 * run * maxf(f, 0.0), 0.02 * over + 0.04 * gait.strafe) * g
	return out


func _feet_planted() -> bool:
	return not (attack_key == &"submerge" and attack_phase in [&"dive", &"travel", &"telegraph", &"emerge"])


## Od zanurzenia do wynurzenia gracz go nie widzi: paski HUD gasna.
func is_concealed() -> bool:
	return _submerged


func _attack_pose() -> Dictionary:
	match attack_key:
		&"spit":
			if attack_phase == &"windup":
				var k := clampf(attack_t / 0.9, 0.0, 1.0)
				return {&"body": Vector3(0.0, 0.12 * k, 0.0), &"Torso": Vector3(0.35 * k, 0.0, 0.0), &"Head": Vector3(0.45 * k, 0.0, 0.0),
					&"Jaw": Vector3(-0.2 - 0.2 * sin(attack_t * 20.0), 0.0, 0.0), &"ArmL": Vector3(-0.35, 0.0, -0.55), &"ArmR": Vector3(-0.35, 0.0, 0.55),
					&"LegL": Vector3(0.2 * k, 0.0, 0.0), &"ShinL": Vector3(-0.3 * k, 0.0, 0.0)}
			return {&"body": Vector3(0.0, -0.15, 0.0), &"Torso": Vector3(-0.3, 0.0, 0.0), &"Head": Vector3(0.1, 0.0, 0.0), &"Jaw": Vector3(-0.9, 0.0, 0.0),
				&"ArmL": Vector3(-0.4, 0.0, -0.35), &"ArmR": Vector3(-0.4, 0.0, 0.35), &"LegR": Vector3(0.35, 0.0, 0.0), &"ShinR": Vector3(-0.3, 0.0, 0.0)}
		&"grab":
			if attack_phase == &"windup":
				return {&"body": Vector3(0.0, 0.06, 0.0), &"ArmL": Vector3(0.9, 0.0, -0.8), &"ArmR": Vector3(0.9, 0.0, 0.8), &"ForeL": Vector3(0.5, 0.0, 0.0), &"ForeR": Vector3(0.5, 0.0, 0.0),
					&"Jaw": Vector3(-0.6, 0.0, 0.0), &"Torso": Vector3(0.15, 0.0, 0.0), &"LegL": Vector3(0.4, 0.0, 0.0), &"ShinL": Vector3(-0.7, 0.0, 0.0),
					&"LegR": Vector3(0.4, 0.0, 0.0), &"ShinR": Vector3(-0.7, 0.0, 0.0)}
			if attack_phase == &"lunge" or attack_phase == &"hold":
				return {&"body": Vector3(0.0, -0.15, 0.0), &"ArmL": Vector3(1.3, 0.0, 0.3), &"ArmR": Vector3(1.3, 0.0, -0.3),
					&"ForeL": Vector3(0.15, 0.0, 0.0), &"ForeR": Vector3(0.15, 0.0, 0.0), &"Torso": Vector3(-0.15, 0.0, 0.0), &"Head": Vector3(0.15, 0.0, 0.0),
					&"Jaw": Vector3(-0.7 + 0.15 * sin(attack_t * 10.0), 0.0, 0.0), &"LegL": Vector3(0.55, 0.0, 0.0), &"ShinL": Vector3(-0.4, 0.0, 0.0),
					&"LegR": Vector3(-0.35, 0.0, 0.0)}
			# po chwycie: ciezki, zgiety, rece opadaja — moment na cios gracza
			var sag := clampf(attack_t / 0.35, 0.0, 1.0)
			return {&"body": Vector3(-0.04 * sag, -0.06, 0.0), &"ArmL": Vector3(0.6 - 0.35 * sag, 0.0, -0.1), &"ArmR": Vector3(0.6 - 0.35 * sag, 0.0, 0.1),
				&"ForeL": Vector3(0.2, 0.0, 0.0), &"ForeR": Vector3(0.2, 0.0, 0.0), &"Torso": Vector3(-0.38 * sag + 0.05 * sin(attack_t * 5.0), 0.0, 0.0),
				&"Head": Vector3(-0.15 * sag, 0.0, 0.1 * sag), &"Jaw": Vector3(-0.5, 0.0, 0.0),
				&"LegL": Vector3(0.35, 0.0, 0.0), &"ShinL": Vector3(-0.55, 0.0, 0.0), &"LegR": Vector3(0.2, 0.0, 0.0), &"ShinR": Vector3(-0.5, 0.0, 0.0)}
		&"submerge":
			var sink := -SINK_DEPTH
			match attack_phase:
				&"dive":
					var k := clampf(_phase_t / float(attack_cfg(&"submerge").get("dive", 0.7)), 0.0, 1.0)
					return {&"body": Vector3(sink * k, 0.0, 0.0), &"ArmL": Vector3(1.0, 0.0, -0.4), &"ArmR": Vector3(1.0, 0.0, 0.4), &"Head": Vector3(-0.3, 0.0, 0.0)}
				&"travel", &"telegraph":
					return {&"body": Vector3(sink, 0.0, 0.0)}
				&"emerge":
					return {&"body": Vector3(0.0, 0.08, 0.0), &"ArmL": Vector3(1.9, 0.0, -0.7), &"ArmR": Vector3(1.9, 0.0, 0.7), &"ForeL": Vector3(0.5, 0.0, 0.0), &"ForeR": Vector3(0.5, 0.0, 0.0),
						&"Torso": Vector3(0.3, 0.0, 0.0), &"Head": Vector3(0.1, 0.0, 0.0), &"Jaw": Vector3(-0.9, 0.0, 0.0)}
				&"exposed":
					return {&"body": Vector3(0.0, -0.1, 0.0), &"Torso": Vector3(-0.2, 0.0, 0.0), &"Head": Vector3(0.5, 0.0, 0.0), &"ArmL": Vector3(0.2, 0.0, -0.3), &"ArmR": Vector3(0.2, 0.0, 0.3),
						&"LegL": Vector3(0.6, 0.0, 0.0), &"ShinL": Vector3(-1.0, 0.0, 0.0), &"LegR": Vector3(0.6, 0.0, 0.0), &"ShinR": Vector3(-1.0, 0.0, 0.0)}
	return {}
