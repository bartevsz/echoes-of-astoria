class_name MonsterPost
extends RefCounted

## Potwór z markera świata (EnemyDirector): posterunek albo trasa, percepcja z widocznością, obserwacja i
## ostrzeżenie (MonsterAwareness), powrót na posterunek z zachowaniem HP, trzymanie się terytorium
## (topielec przy wodzie, grupa Jaskinia w promieniu wyzwalacza) i walka w stadzie: ograniczona liczba
## naraz atakujących, pozostałe rozchodzą się wokół gracza. Areny nie mają posterunku (ArenaMonster.post = null).
## Liczby: data/monsters.json -> world (TODO(blocker: B222)).

var home: Vector3 = Vector3.ZERO
var home_yaw: float = 0.0
## Środek i promień, z których potwór nie wychodzi (0 = bez ograniczenia).
var center: Vector3 = Vector3.ZERO
var radius: float = 0.0
var patrol: PackedVector3Array = PackedVector3Array()
var patrol_index: int = 0
var returning: bool = false
var last_seen: Vector3 = Vector3.ZERO
## Liczniki zdarzeń (diagnostyka, testy), jak action_counts przeciwników.
var log_counts: Dictionary = {}
var _sense_t: float = 0.0
var _unseen: float = 0.0
var _return_t: float = 0.0
var _hits_at_return: int = 0
## Ścieżka na posterunek liczona co PATH_SEC, nie w każdej klatce (zapytanie nawigacji ok. 0,2 ms).
const PATH_SEC := 0.5
var _path: PackedVector3Array = PackedVector3Array()
var _path_i: int = 0
var _path_goal: Vector3 = Vector3.INF
var _path_t: float = 0.0
var path_queries: int = 0


static func cfg_f(key: String, fallback: float) -> float:
	return float((ArenaMonster.config().get("world", {}) as Dictionary).get(key, fallback))


## Promień terytorium gatunku (0 = bez ograniczenia).
static func territory(kind: StringName) -> float:
	return float(ArenaMonster.kind_config(kind).get("territory_radius", 0.0))


func setup(pos: Vector3, yaw: float, hold_center: Vector3, hold_radius: float, route: PackedVector3Array) -> void:
	home = pos
	home_yaw = yaw
	center = hold_center
	radius = hold_radius
	patrol = route.duplicate()
	last_seen = pos


func engage(m: ArenaMonster, p: PlayerController) -> void:
	returning = false
	_unseen = 0.0
	_path_t = 0.0  # po walce potwór jest gdzie indziej: stara ścieżka nieaktualna
	m.target = p
	last_seen = p.global_position
	if m.state == ArenaMonster.State.IDLE:
		m.state = ArenaMonster.State.CHASE


## Porzuca walkę i wraca na posterunek (reżyser: gracz daleko; czujność: gracz zniknął). HP bez zmian.
func return_home(m: ArenaMonster) -> void:
	if m.is_dead or returning:
		return
	if m.state == ArenaMonster.State.ATTACK or m.state == ArenaMonster.State.STAGGER:
		m.begin_stagger(0.0)
	m.state = ArenaMonster.State.IDLE
	m.calm.interrupt()
	m.alertness.state = EnemyAwareness.State.IDLE
	returning = true
	_path_t = 0.0
	_return_t = 0.0
	_hits_at_return = m.hits_taken


## true = w tej klatce steruje posterunek (spokój, obserwacja, powrót); false = walka z ArenaMonster.
func tick(m: ArenaMonster, delta: float) -> bool:
	var p: PlayerController = null if m.friendly else m._find_player()
	if not m.friendly and m.alertness.tick(m, delta):
		m.calm.interrupt()
		return true
	if m.state != ArenaMonster.State.IDLE:
		returning = false
		if p == null:
			return_home(m)
			return true
		_sense_t -= delta
		if _sense_t <= 0.0:
			_sense_t = 0.2
			var d := m.global_position.distance_to(p.global_position)
			_unseen = 0.0 if d <= cfg_f("smell_radius", 10.0) or m.has_line_of_sight(p) else _unseen + 0.2
			if _unseen > cfg_f("lost_sec", 8.0):
				return_home(m)
		return false
	_sense_t -= delta
	if p != null and _sense_t <= 0.0:
		_sense_t = 0.2
		_perceive(m, p)
		if m.state != ArenaMonster.State.IDLE:
			return false
	if m.alertness.is_watching():
		m.calm.interrupt()
		return true
	if not returning and patrol.is_empty() and (m.calm.is_busy() or _at_home(m)) and m.calm.tick(m, delta):
		return true
	if m.calm.holds():
		return true
	_walk(m, delta)
	return true


func _at_home(m: ArenaMonster) -> bool:
	return Vector2(home.x - m.global_position.x, home.z - m.global_position.z).length() < 1.3


func _perceive(m: ArenaMonster, p: PlayerController) -> void:
	var d := m.global_position.distance_to(p.global_position)
	if returning and m.hits_taken == _hits_at_return and d > cfg_f("smell_radius", 10.0):
		return
	if d <= EnemyCombatant.cfg_f("detect_radius", 38.0) and m.has_line_of_sight(p) and m.alertness.on_spotted(m, p):
		engage(m, p)


## Trasa patrolu albo posterunek; ścieżka z nawigacji reżysera, gdy jest.
func _walk(m: ArenaMonster, delta: float) -> void:
	var goal := home if patrol.is_empty() else patrol[patrol_index]
	var to := goal - m.global_position
	to.y = 0.0
	if to.length() < 1.2:
		returning = false
		if not patrol.is_empty():
			patrol_index = (patrol_index + 1) % patrol.size()
		else:
			m.turn_calm(Vector3(-sin(home_yaw), 0.0, -cos(home_yaw)), delta)
		return
	if returning:
		_return_t += delta
		# Utknął w drodze (bez nawigacji): po czasie przestaje być „w powrocie”, znów wypatruje.
		if _return_t > 20.0:
			returning = false
	var dir := to.normalized()
	if m.director != null and m.director.nav != null and m.director.nav.bake_count > 0:
		_path_t -= delta
		if _path_t <= 0.0 or not goal.is_equal_approx(_path_goal):
			# rozrzut po numerze, żeby stado nie pytało nawigacji w tej samej klatce
			_path_t = PATH_SEC + float(m.attacker_id % 8) * 0.03
			_path_goal = goal
			_path = NavigationServer3D.map_get_path(m.director.nav.map_rid(), m.global_position, goal, true)
			_path_i = 0
			path_queries += 1
		while _path_i < _path.size():
			var step := _path[_path_i] - m.global_position
			step.y = 0.0
			if step.length() > 0.6:
				dir = step.normalized()
				break
			_path_i += 1
	m.turn_calm(dir, delta)
	# przy ostrym skręcie najpierw obrót w miejscu, potem droga
	var facing := (-m.global_basis.z).dot(dir)
	m.set_walk(dir, float(m.kind_cfg.get("walk_speed", 1.5)) * clampf(inverse_lerp(-0.1, 0.7, facing), 0.0, 1.0))


## Pościg w stadzie: bez wolnego miejsca w natarciu potwór okrąża gracza w odstępie, rozchodząc się
## od towarzyszy. true = w tej klatce nie atakuje i nie podchodzi.
func hold_back(m: ArenaMonster, delta: float) -> bool:
	if m.director == null or m.target == null or m.director.monster_may_attack(m):
		return false
	var to := m.flat_dir_to_target()
	var dist := m.flat_dist_to_target()
	m.face_dir(to, delta)
	var ring := cfg_f("ring_radius", 4.0)
	var move := spread_dir(m)
	move += to * clampf(dist - ring, -1.0, 1.0)
	if move.length() > 0.15:
		m.set_walk(move.normalized(), float(m.kind_cfg.get("walk_speed", 1.5)))
	return true


## Kierunek po obwodzie wokół gracza, w stronę od towarzyszy ze stada (ZERO: nie ma od kogo się odsuwać).
## Używa go czekanie na swoją kolej oraz wycofanie i krążenie po ataku.
func spread_dir(m: ArenaMonster) -> Vector3:
	if m.director == null or m.target == null:
		return Vector3.ZERO
	var to := m.flat_dir_to_target()
	var side := 0.0
	var rel := Vector2(-to.x, -to.z)
	for o in m.director.pack_mates(m):
		var other := Vector2(o.global_position.x - m.target.global_position.x, o.global_position.z - m.target.global_position.z)
		if other.length() > 0.1 and rel.angle_to(other) != 0.0:
			# im bliższy kątowo towarzysz, tym mocniej odsuwamy się w przeciwną stronę
			side -= signf(rel.angle_to(other)) * maxf(0.0, 1.0 - absf(rel.angle_to(other)) / (PI * 0.75))
	if absf(side) <= 0.05:
		return Vector3.ZERO
	# obrót `rel` o +kąt (płaszczyzna XZ jak Vector2): styczna (-rel.y, rel.x)
	return Vector3(-rel.y, 0.0, rel.x).normalized() * signf(side)


## Po ruchu: nie dalej od środka terytorium niż promień (także skok i wynurzenie).
func clamp_to_territory(m: ArenaMonster) -> void:
	if radius <= 0.0:
		return
	var off := Vector2(m.global_position.x - center.x, m.global_position.z - center.z)
	if off.length() > radius:
		off = off.normalized() * radius
		m.global_position = Vector3(center.x + off.x, m.global_position.y, center.z + off.y)
