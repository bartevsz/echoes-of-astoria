class_name MonsterAwareness
extends EnemyAwareness

## Obserwacja, ostrzeżenie i atak potworów (ghul, topielec) z markerów świata: te same stany i liczby co u ludzi
## (claude/enemies.md §10), ale sygnał potwora (postawa uniesionych łap i warkot albo bulgot) zamiast dobycia broni.
## TODO(blocker: B221): §10 nie mówi, czy potwory też ostrzegają — do potwierdzenia przez użytkownika.

static var _growls: Dictionary = {}


func _engaged(e: Node3D) -> bool:
	var m := e as ArenaMonster
	return m.state == ArenaMonster.State.CHASE or m.state == ArenaMonster.State.ATTACK or m.state == ArenaMonster.State.STAGGER


func _calm_again(e: Node3D) -> bool:
	return (e as ArenaMonster).state == ArenaMonster.State.IDLE


func _returning(e: Node3D) -> bool:
	var m := e as ArenaMonster
	return m.post != null and m.post.returning


func _engage(e: Node3D, p: PlayerController) -> void:
	(e as ArenaMonster).post.engage(e as ArenaMonster, p)


func _on_alert(e: Node3D, p: PlayerController) -> void:
	var m := e as ArenaMonster
	m.target = p
	m.post.last_seen = p.global_position


func _on_stand_down(e: Node3D) -> void:
	(e as ArenaMonster).post.return_home(e as ArenaMonster)


func _hold(e: Node3D, p: PlayerController, delta: float) -> void:
	var m := e as ArenaMonster
	if sees:
		m.post.last_seen = p.global_position
	var to := m.post.last_seen - m.global_position
	to.y = 0.0
	m.turn_calm(to, delta)


func _end_signal(_e: Node3D) -> void:
	pass  # postawa ostrzegawcza wynika ze stanu (ArenaMonster._animate)


func _log(e: Node3D, key: StringName) -> void:
	var m := e as ArenaMonster
	m.post.log_counts[key] = int(m.post.log_counts.get(key, 0)) + 1


func _signal(e: Node3D, shout: bool) -> void:
	if not shout:
		return
	_log(e, &"warning_shout")
	var m := e as ArenaMonster
	_play(m, growl(m.kind), 0.9 + 0.2 * float(posmod(m.attacker_id, 7)) / 6.0)


## Warkot (ghul: wyższy, chrapliwy) albo bulgot (topielec: niski, rwany bąblami).
static func growl(kind: StringName) -> AudioStreamWAV:
	if kind == &"wezoludz":
		return MonsterWezoludz.hiss()  # nagranie, nie synteza
	if not _growls.has(kind):
		var wet := kind == &"topielec"
		var rng := RandomNumberGenerator.new()
		rng.seed = 77 if wet else 33
		var out := PackedFloat32Array()
		out.resize(int(SAMPLE_RATE * 0.9))
		var phase := 0.0
		var prev := Vector2.ZERO
		var peak := 0.001
		for i in out.size():
			var t := float(i) / SAMPLE_RATE
			phase = fposmod(phase + (55.0 if wet else 85.0) * (1.0 + rng.randf_range(-0.2, 0.2)) / SAMPLE_RATE, 1.0)
			var am := 0.5 + 0.5 * sin(TAU * (11.0 if wet else 27.0) * t + (3.0 * sin(TAU * 3.0 * t) if wet else 0.0))
			var src := (2.0 * phase - 1.0 + rng.randf_range(-0.6, 0.6)) * am
			var r := _resonate(src, (300.0 + 160.0 * am) if wet else 850.0, 0.97, prev)
			prev = Vector2(r, prev.x)
			out[i] = r * minf(t / 0.12, 1.0) * clampf((0.9 - t) / 0.3, 0.0, 1.0)
			peak = maxf(peak, absf(out[i]))
		for i in out.size():
			out[i] *= 0.75 / peak
		_growls[kind] = CombatFeedback._make_wav(out)
	return _growls[kind]
