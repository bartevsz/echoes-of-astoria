class_name MonsterGhul
extends ArenaMonster

## Ghul: zgarbiony padlinozerca z jaskin (slowianskie i wschodnie podania o upiorach cmentarnych).
## Trzy ataki z telegrafami:
##  - frenzy  „Szal pazurow”: zamach (czerwone oczy, cofniete ramiona), potem seria szybkich ciec na przemian lewa/prawa reka;
##  - pounce  „Skok na ofiare”: przyklek i rosnacy cien w klebach pylu w miejscu ladowania (zablokowany na starcie),
##            skok lukiem, obrazenia i odrzut graczowi, ktory zostanie w kregu;
##  - feed    „Zer”: ranny ghul (< trigger_hp) biegnie do najblizszego trupa (grupa feedable_corpse), zjada go przez
##            duration sekund leczac heal_pct maks. HP; w tym czasie przyjmuje wiecej obrazen, a mocne trafienie przerywa zer.

var _strikes_done: int = 0
var _land_pos: Vector3 = Vector3.ZERO
var _from_pos: Vector3 = Vector3.ZERO
var _mark: MeshInstance3D = null
var _flight_t: float = 0.0
var _flight_started: bool = false
var _landed: bool = false
var _corpse: Node3D = null
var _eat_t: float = 0.0
var _eat_damage: float = 0.0
var healed_total: float = 0.0


func _preferred_distance() -> float:
	return 1.9


func _chase_speed(dist: float) -> float:
	return float(kind_cfg.get("run_speed", 5.4)) if dist > 5.0 else float(kind_cfg.get("run_speed", 5.4)) * 0.7


func _is_player_close(r: float) -> bool:
	return target != null and flat_dist_to_target() < r


func nearest_corpse(radius: float) -> Node3D:
	var best: Node3D = null
	var best_d := radius
	for n in get_tree().get_nodes_in_group(GROUP_CORPSE):
		if n == self or not (n is Node3D) or not is_instance_valid(n) or n.is_queued_for_deletion():
			continue
		if (n as Node).has_meta(&"being_eaten"):
			continue
		var d := (n as Node3D).global_position.distance_to(global_position)
		if d < best_d:
			best_d = d
			best = n as Node3D
	return best


func _choose_attack(dist: float) -> StringName:
	var fc := attack_cfg(&"feed")
	if hp_ratio() < float(fc.get("trigger_hp", 0.7)) and cooldown_ready(&"feed") \
			and flat_dist_to_target() > float(fc.get("player_safe_distance", 3.5)) \
			and nearest_corpse(float(fc.get("corpse_radius", 22.0))) != null:
		return &"feed"
	var pc := attack_cfg(&"pounce")
	if cooldown_ready(&"pounce") and dist >= float(pc.get("range_min", 4.0)) and dist <= float(pc.get("range_max", 11.0)):
		return &"pounce"
	var fr := attack_cfg(&"frenzy")
	if cooldown_ready(&"frenzy") and dist <= float(fr.get("range_max", 2.6)):
		return &"frenzy"
	return &""


func _time_to_hit(key: StringName) -> float:
	var c := attack_cfg(key)
	match key:
		&"frenzy":
			return float(c.get("windup", 0.55))
		&"pounce":
			return float(c.get("windup", 0.8)) + float(c.get("flight", 0.5))
	return -1.0


func _begin_attack(key: StringName) -> void:
	match key:
		&"frenzy":
			_strikes_done = 0
			set_telegraph(true, Color(1.0, 0.2, 0.08))
		&"pounce":
			_flight_started = false
			_landed = false
			_flight_t = 0.0
			var tp := target.global_position if target != null else global_position - global_transform.basis.z * 6.0
			_land_pos = Vector3(tp.x, global_position.y, tp.z)
			_from_pos = global_position
			_mark = make_ground_mark(_land_pos, float(attack_cfg(&"pounce").get("land_radius", 1.9)), MARK_DUST, GroundMark.STYLE_DUST, _time_to_hit(&"pounce"))
			set_telegraph(true, Color(1.0, 0.45, 0.1))
		&"feed":
			_corpse = nearest_corpse(float(attack_cfg(&"feed").get("corpse_radius", 22.0)))
			_eat_t = 0.0
			_eat_damage = 0.0
			attack_phase = &"approach"
			if _corpse == null:
				end_attack(float(attack_cfg(&"feed").get("cooldown", 6.0)))


func _tick_attack(delta: float) -> void:
	match attack_key:
		&"frenzy":
			_tick_frenzy(delta)
		&"pounce":
			_tick_pounce(delta)
		&"feed":
			_tick_feed(delta)
		_:
			end_attack(0.0)


func _tick_frenzy(delta: float) -> void:
	var c := attack_cfg(&"frenzy")
	var n := int(c.get("strikes", 4))
	var wind := float(c.get("windup", 0.55))
	var every := float(c.get("strike_interval", 0.22))
	if attack_t < wind:
		face_dir(flat_dir_to_target(), delta, 12.0)
		return
	attack_phase = &"strike"
	set_telegraph(false)
	face_dir(flat_dir_to_target(), delta, 9.0)
	# lekkie podsuniecie sie do ofiary w trakcie serii
	if flat_dist_to_target() > 1.5:
		set_walk(flat_dir_to_target(), float(kind_cfg.get("walk_speed", 2.0)) * 1.2)
	if _strikes_done < n and attack_t >= wind + float(_strikes_done) * every:
		hit_player_cone(damage_value(float(c.get("damage_pct", 0.018))), float(c.get("reach", 2.4)), float(c.get("arc_cos", 0.35)), &"frenzy")
		_strikes_done += 1
	if _strikes_done >= n and attack_t >= wind + float(n) * every + float(c.get("recover", 0.7)):
		end_attack(float(c.get("cooldown", 3.2)))
	elif _strikes_done >= n:
		attack_phase = &"recover"


func _tick_pounce(delta: float) -> void:
	var c := attack_cfg(&"pounce")
	var wind := float(c.get("windup", 0.8))
	var flight := float(c.get("flight", 0.5))
	if not _flight_started:
		face_dir((_land_pos - global_position).normalized(), delta, 10.0)
		if attack_t >= wind:
			_flight_started = true
			attack_phase = &"flight"
			_scripted_motion = true
			_from_pos = global_position
			var flat := Vector3(_land_pos.x - global_position.x, 0.0, _land_pos.z - global_position.z)
			var g := common("gravity", 14.5)
			var dy := _land_pos.y - global_position.y
			velocity = Vector3(flat.x / flight, (dy + 0.5 * g * flight * flight) / flight, flat.z / flight)
			set_telegraph(false)
		return
	if not _landed:
		_flight_t += delta
		var flat_v := Vector3(velocity.x, 0.0, velocity.z)
		if flat_v.length_squared() > 0.01:
			face_dir(flat_v.normalized(), delta, 14.0)
		if _flight_t >= 0.15 and (is_on_floor() or _flight_t >= flight + 0.35):
			_landed = true
			_scripted_motion = false
			velocity = Vector3.ZERO
			attack_phase = &"recover"
			attack_t = 0.0
			_pounce_impact(c)
			if _mark != null:
				free_mark(_mark)
				_mark = null
		return
	if attack_t >= float(c.get("recover", 1.0)):
		end_attack(float(c.get("cooldown", 7.5)))


func _pounce_impact(c: Dictionary) -> void:
	if target == null or target.is_dead:
		return
	var to := target.global_position - global_position
	var dy := absf(to.y)
	to.y = 0.0
	if to.length() <= float(c.get("land_radius", 1.9)) and dy < 2.2:
		var res := deal_damage_to_player(damage_value(float(c.get("damage_pct", 0.06))), &"pounce", true, false, to)
		if float(res.get("dealt", 0.0)) > 0.0:
			target.knockback(global_position, float(c.get("knockback", 6.0)), false)


func _tick_feed(delta: float) -> void:
	var c := attack_cfg(&"feed")
	if _corpse == null or not is_instance_valid(_corpse) or _corpse.is_queued_for_deletion() or not _corpse.is_in_group(GROUP_CORPSE):
		_finish_feed(false)
		return
	var to := _corpse.global_position - global_position
	to.y = 0.0
	if attack_phase == &"approach":
		face_dir(to.normalized(), delta, 10.0)
		if to.length() > float(c.get("reach", 1.3)):
			set_walk(to.normalized(), float(kind_cfg.get("run_speed", 5.4)))
			if attack_t > 8.0:
				_finish_feed(false)
		else:
			attack_phase = &"eat"
			_eat_t = 0.0
			_corpse.set_meta(&"being_eaten", true)
			damage_taken_mult = 1.3
			set_telegraph(true, Color(0.9, 0.7, 0.2))
		return
	face_dir(to.normalized(), delta, 6.0)
	_eat_t += delta
	var dur := float(c.get("duration", 3.6))
	var heal := max_hp * float(c.get("heal_pct", 0.3)) / dur * delta
	var before := current_hp
	current_hp = minf(max_hp, current_hp + heal)
	healed_total += current_hp - before
	if _eat_t >= dur:
		_finish_feed(true)


func _finish_feed(completed: bool) -> void:
	damage_taken_mult = 1.0
	if _corpse != null and is_instance_valid(_corpse):
		if completed:
			if _corpse.has_method("consume"):
				_corpse.call("consume")
			else:
				if _corpse.is_in_group(GROUP_CORPSE):
					_corpse.remove_from_group(GROUP_CORPSE)
				if _corpse.has_meta(&"being_eaten"):
					_corpse.remove_meta(&"being_eaten")
				_corpse.visible = false
		elif _corpse.has_meta(&"being_eaten"):
			_corpse.remove_meta(&"being_eaten")
	_corpse = null
	if attack_key == &"feed":
		end_attack(float(attack_cfg(&"feed").get("cooldown", 6.0)))


func _on_damaged(dealt: float, _is_heavy: bool) -> void:
	if state == State.ATTACK and attack_key == &"feed" and attack_phase == &"eat":
		_eat_damage += dealt
		if _eat_damage >= max_hp * float(attack_cfg(&"feed").get("interrupt_damage_pct", 0.06)):
			_finish_feed(false)
			begin_stagger(common("stagger_sec", 0.7))


func _interrupt_attack() -> void:
	damage_taken_mult = 1.0
	if _corpse != null and is_instance_valid(_corpse) and _corpse.has_meta(&"being_eaten"):
		_corpse.remove_meta(&"being_eaten")
	_corpse = null
	if _mark != null:
		free_mark(_mark)
		_mark = null
	_scripted_motion = false


func _can_be_staggered() -> bool:
	return not (attack_key == &"pounce" and attack_phase == &"flight")


func _on_reset() -> void:
	healed_total = 0.0
	_corpse = null
	_mark = null


func _on_death() -> void:
	damage_taken_mult = 1.0


## Zgarbiony bieg padlinozercy: nisko, dlugie rece na zmiane siegaja przed siebie, glowa trzymana na ofierze.
## Nogi prowadzi MonsterGait (faza: 0 = lewa stopa staje).
func _locomotion_pose(w: float, breath: float) -> Dictionary:
	if gait == null:
		return super(w, breath)
	var out: Dictionary = {}
	var g := gait.blend
	var run := gait.run
	var f := gait.fwd
	var step := cos(_gait)
	var over := cos(_gait - 1.7)
	var lag := cos(_gait - 0.5)
	var dip := cos(2.0 * _gait - lerpf(0.5, 2.4, run))
	out[&"shift"] = Vector3(-0.045 * over * (1.0 - 0.6 * run), -0.02 - (0.022 + 0.03 * run) * dip - 0.05 * run, 0.0) * g
	out[&"Pelvis"] = Vector3(-0.08 * run, -(0.12 + 0.1 * run) * step * f, 0.05 * over) * g
	out[&"Torso"] = Vector3(-0.06 - 0.16 * run * maxf(f, 0.0) - 0.05 * dip * run - 0.12 * gait.lean, (0.18 + 0.12 * run) * lag * f, -0.06 * over) * g
	out[&"Head"] = Vector3(0.08 + 0.2 * run + 0.05 * dip * run, -0.12 * lag * f, 0.04 * over) * g
	out[&"Jaw"] = Vector3(-0.08 - 0.3 * run, 0.0, 0.0) * g
	var swing := lerpf(0.36, 0.72, run) * lag * f
	out[&"ArmL"] = Vector3(-swing + 0.12 + 0.3 * run, 0.0, -0.06 - 0.1 * run) * g
	out[&"ArmR"] = Vector3(swing + 0.12 + 0.3 * run, 0.0, 0.06 + 0.1 * run) * g
	out[&"ForeL"] = Vector3(0.12 + 0.35 * run + (0.2 + 0.25 * run) * maxf(0.0, cos(_gait - PI - 0.9)), 0.0, 0.0) * g
	out[&"ForeR"] = Vector3(0.12 + 0.35 * run + (0.2 + 0.25 * run) * maxf(0.0, cos(_gait - 0.9)), 0.0, 0.0) * g
	out[&"body"] = Vector3(0.0, -0.06 * run * maxf(f, 0.0), 0.05 * gait.strafe) * g
	return out


func _gait_rate() -> float:
	return 1.3


func _feet_planted() -> bool:
	return not (attack_key == &"pounce" and attack_phase == &"flight")


func _foot_follow() -> float:
	return 1.0 if _feet_planted() else 0.1


func _attack_pose() -> Dictionary:
	var t := attack_t
	match attack_key:
		&"frenzy":
			if attack_phase == &"windup":
				# zamach: tulow w gore, dlugie rece szeroko i w tyl, szpony rozstawione
				return {&"body": Vector3(0.0, 0.08, 0.0), &"Torso": Vector3(0.35, 0.0, 0.0), &"ArmL": Vector3(-0.7, 0.0, -1.1), &"ArmR": Vector3(-0.7, 0.0, 1.1),
					&"ForeL": Vector3(1.0, 0.0, 0.0), &"ForeR": Vector3(1.0, 0.0, 0.0), &"Head": Vector3(-0.25, 0.0, 0.0), &"Jaw": Vector3(-0.8, 0.0, 0.0),
					&"LegL": Vector3(0.3, 0.0, 0.0), &"ShinL": Vector3(-0.45, 0.0, 0.0)}
			var right := _strikes_done % 2 == 1
			var swing := {&"body": Vector3(0.0, -0.22, 0.0), &"Torso": Vector3(-0.2, 0.5 if right else -0.5, 0.0), &"Jaw": Vector3(-0.5, 0.0, 0.0)}
			swing[&"ArmR" if right else &"ArmL"] = Vector3(1.25, 0.0, -0.45 if right else 0.45)
			swing[&"ForeR" if right else &"ForeL"] = Vector3(0.25, 0.0, 0.0)
			swing[&"ArmL" if right else &"ArmR"] = Vector3(-0.7, 0.0, -0.4 if right else 0.4)
			swing[&"LegL" if right else &"LegR"] = Vector3(0.45, 0.0, 0.0)
			swing[&"ShinL" if right else &"ShinR"] = Vector3(-0.3, 0.0, 0.0)
			return swing
		&"pounce":
			if attack_phase == &"windup":
				var k := clampf(t / 0.5, 0.0, 1.0)
				return {&"body": Vector3(0.0, -0.05, 0.0), &"LegL": Vector3(0.75 * k, 0.0, 0.0), &"LegR": Vector3(0.75 * k, 0.0, 0.0),
					&"ShinL": Vector3(-1.2 * k, 0.0, 0.0), &"ShinR": Vector3(-1.2 * k, 0.0, 0.0), &"ArmL": Vector3(-1.15, 0.0, -0.6),
					&"ArmR": Vector3(-1.15, 0.0, 0.6), &"ForeL": Vector3(0.45, 0.0, 0.0), &"ForeR": Vector3(0.45, 0.0, 0.0),
					&"Torso": Vector3(-0.15, 0.0, 0.0), &"Head": Vector3(0.35, 0.0, 0.0), &"Jaw": Vector3(-0.7, 0.0, 0.0)}
			if attack_phase == &"flight":
				return {&"body": Vector3(0.0, -0.4, 0.0), &"ArmL": Vector3(1.7, 0.0, -0.3), &"ArmR": Vector3(1.7, 0.0, 0.3),
					&"ForeL": Vector3(0.4, 0.0, 0.0), &"ForeR": Vector3(0.4, 0.0, 0.0), &"LegL": Vector3(-0.6, 0.0, 0.0), &"LegR": Vector3(-0.35, 0.0, 0.0),
					&"ShinL": Vector3(-0.3, 0.0, 0.0), &"ShinR": Vector3(-0.7, 0.0, 0.0), &"Head": Vector3(0.45, 0.0, 0.0),
					&"Jaw": Vector3(-0.9, 0.0, 0.0), &"Torso": Vector3(-0.1, 0.0, 0.0)}
			return {&"body": Vector3(0.0, -0.1, 0.0), &"LegL": Vector3(0.8, 0.0, 0.0), &"LegR": Vector3(0.8, 0.0, 0.0),
				&"ShinL": Vector3(-1.3, 0.0, 0.0), &"ShinR": Vector3(-1.3, 0.0, 0.0), &"ArmL": Vector3(0.7, 0.0, -0.2), &"ArmR": Vector3(0.7, 0.0, 0.2),
				&"ForeL": Vector3(0.5, 0.0, 0.0), &"ForeR": Vector3(0.5, 0.0, 0.0)}
		&"feed":
			if attack_phase == &"eat":
				var chew := sin(_eat_t * 15.0)
				return {&"body": Vector3(0.0, -0.2, 0.0), &"LegL": Vector3(1.0, 0.0, 0.0), &"LegR": Vector3(1.0, 0.0, 0.0),
					&"ShinL": Vector3(-1.6, 0.0, 0.0), &"ShinR": Vector3(-1.6, 0.0, 0.0), &"Torso": Vector3(-0.3, 0.0, 0.0),
					&"Head": Vector3(-0.15 + chew * 0.1, 0.0, chew * 0.06), &"Jaw": Vector3(-0.1 + chew * 0.5, 0.0, 0.0),
					&"ArmL": Vector3(0.85 + chew * 0.08, 0.0, 0.05), &"ArmR": Vector3(0.85 - chew * 0.08, 0.0, -0.05),
					&"ForeL": Vector3(0.95, 0.0, 0.0), &"ForeR": Vector3(0.95, 0.0, 0.0)}
	return {}
