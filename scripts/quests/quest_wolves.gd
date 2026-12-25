extends Node3D

## Trzy czarne wilki przy ciele. Zwierzęta są zwykłymi WildlifeActor z reżysera świata (łowy, percepcja,
## walka i śmierć jak u innych wilków). Dopóki nikt nie przeszkadza, jedzą: co klatkę (przed fizyką zwierząt)
## wstrzymywane są ich zmysły i decyzje, a gra klip „Eat”. Podejście albo trafienie oddaje je AI.
## Zabite nie wracają; po śmierci gracza żywe wracają do ciała.

signal fight_started()

const SPECIES := &"black_wolf"

var director: WildlifeDirector = null
var player: PlayerController = null
var spots: Array[Node3D] = []
var carcass: Vector3 = Vector3.ZERO
var spawn_radius: float = 100.0
var attack_radius: float = 6.0

var wolves: Array[WildlifeActor] = []  # indeks = stanowisko; null = brak w świecie
var dead: Array[bool] = []
var eating: bool = true
var _player_was_dead: bool = false
## Zabite przed bieżącym posiłkiem — kolejna śmierć wilka przerywa jedzenie.
var _killed_before: int = 0


func _init() -> void:
	name = "Wilki"
	process_physics_priority = -5


func setup(p_director: WildlifeDirector, p_player: PlayerController, markers: Array[Node3D], at: Vector3) -> void:
	director = p_director
	player = p_player
	spots = markers
	carcass = at
	wolves.resize(spots.size())
	dead.resize(spots.size())
	dead.fill(false)


func killed() -> int:
	return dead.count(true)


func alive_nodes() -> Array[WildlifeActor]:
	var out: Array[WildlifeActor] = []
	for i in wolves.size():
		if not dead[i] and _mine(wolves[i]):
			out.append(wolves[i])
	return out


## Droga do ciała wolna: wszystkie nie żyją albo (po walce) żywe uciekły daleko i nie atakują.
func is_clear(radius: float) -> bool:
	if killed() == spots.size():
		return true
	if eating:
		return false
	for w in alive_nodes():
		if Vector2(w.global_position.x - carcass.x, w.global_position.z - carcass.z).length() < radius:
			return false
	return true


func _mine(w: WildlifeActor) -> bool:
	return w != null and is_instance_valid(w) and w.spawn_record < 0 and director.active.has(w)


func _physics_process(_delta: float) -> void:
	if director == null or player == null or not is_instance_valid(player):
		return
	_spawn_missing()
	if player.is_dead:
		_player_was_dead = true
	elif _player_was_dead:
		_player_was_dead = false
		_back_to_carcass()
	if not eating:
		return
	var near := not player.is_dead and Vector2(player.global_position.x - carcass.x, player.global_position.z - carcass.z).length() < attack_radius
	for w in alive_nodes():
		if w.hits_taken > 0 or w.is_engaged():
			near = true
		elif not player.is_dead and w.global_position.distance_to(player.global_position) < attack_radius * 0.7:
			near = true
	if near or killed() > _killed_before:
		start_fight()
		return
	for w in alive_nodes():
		_hold(w)


func _spawn_missing() -> void:
	var far := Vector2(player.global_position.x - carcass.x, player.global_position.z - carcass.z).length() > spawn_radius
	for i in spots.size():
		if dead[i] or _mine(wolves[i]):
			continue
		if wolves[i] != null and is_instance_valid(wolves[i]) and wolves[i].died.is_connected(_on_died):
			wolves[i].died.disconnect(_on_died)
		wolves[i] = null
		if far:
			continue
		var p := spots[i].global_position
		if director.height_fn.is_valid():
			p.y = float(director.height_fn.call(p.x, p.z)) + 0.05
		var w := director.spawn_at(SPECIES, p, _yaw_to_carcass(p), 7100 + i * 13, -77)
		w.died.connect(_on_died)
		wolves[i] = w


func _yaw_to_carcass(p: Vector3) -> float:
	return atan2(p.x - carcass.x, p.z - carcass.z)


func _hold(w: WildlifeActor) -> void:
	w._sense_timer = 1.0
	w._action_lock = 1.0
	w.target_node = null
	if w._base_clip != &"Eat":
		w._play_anim(&"Eat")


## Wataha przerywa jedzenie i atakuje gracza.
func start_fight() -> void:
	if not eating:
		return
	eating = false
	for w in alive_nodes():
		w._action_lock = 0.0
		w._sense_timer = 0.0
		w._provoked_timer = 16.0
		if w.state != WildlifeActor.State.CHASE and w.state != WildlifeActor.State.ATTACK and not player.is_dead:
			w._begin_chase(player, WildlifeActor.ChaseKind.PLAYER)
	fight_started.emit()


func _back_to_carcass() -> void:
	eating = true
	_killed_before = killed()
	for i in spots.size():
		var w := wolves[i]
		if dead[i] or not _mine(w):
			continue
		var p := spots[i].global_position
		if director.height_fn.is_valid():
			p.y = float(director.height_fn.call(p.x, p.z)) + 0.05
		w.reset_for_spawn(p, _yaw_to_carcass(p), 7100 + i * 13)


func _on_died(_species: StringName, actor: WildlifeActor) -> void:
	var i := wolves.find(actor)
	if i >= 0:
		dead[i] = true
