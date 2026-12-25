class_name HitStop
extends RefCounted

## Hit-stop (23.12): na trafienie gracz<->przeciwnik czas gry zwalnia (Engine.time_scale ~0.05) na kilkadziesiąt ms
## CZASU RZECZYWISTEGO (SceneTreeTimer z ignore_time_scale), potem krótkie wygaszanie do 1.0.
## - kolejne trafienia przedłużają zatrzymanie (do max_sec od teraz), skala nigdy nie spada poniżej time_scale,
## - nie dotyczy ciosów zwierzę–zwierzę, przeciwnik–przeciwnik ani DOT (wywołanie tylko z _deliver_hit i ataku zwierzęcia),
## - reset() zawsze przywraca 1.0 (śmierć gracza, wyjście ze sceny, testy).
## Liczby: data/combat_feel.json (TODO(blocker: B38)).

const CONFIG_PATH := "res://data/combat_feel.json"

## W trybie headless (testy, serwer) wyłączone; testy hit-stopu włączają je jawnie.
static var enabled: bool = DisplayServer.get_name() != "headless"
static var active: bool = false
static var requests: int = 0
static var min_scale: float = 0.05
static var light_sec: float = 0.06
static var heavy_sec: float = 0.10
static var crit_sec: float = 0.10
static var max_sec: float = 0.14
static var ease_sec: float = 0.04
static var ease_steps: int = 4
static var incoming_scale: float = 1.0
## Mnożnik czasu zatrzymania wg broni (sztylet krótko, 2H i topór długo) — hitstop.weapon_scale.
static var weapon_scale: Dictionary = {}

static var _loaded: bool = false
static var _easing: bool = false
static var _end_usec: int = 0
static var _gen: int = 0


static func load_config(force: bool = false) -> void:
	if _loaded and not force:
		return
	_loaded = true
	var text := FileAccess.get_file_as_string(CONFIG_PATH)
	var parsed: Variant = JSON.parse_string(text) if not text.is_empty() else null
	if not (parsed is Dictionary):
		return
	var c: Dictionary = (parsed as Dictionary).get("hitstop", {})
	min_scale = clampf(float(c.get("time_scale", min_scale)), 0.01, 1.0)
	light_sec = float(c.get("light_sec", light_sec))
	heavy_sec = float(c.get("heavy_sec", heavy_sec))
	crit_sec = float(c.get("crit_sec", crit_sec))
	max_sec = float(c.get("max_sec", max_sec))
	ease_sec = float(c.get("ease_sec", ease_sec))
	ease_steps = maxi(int(c.get("ease_steps", ease_steps)), 1)
	incoming_scale = float(c.get("incoming_scale", incoming_scale))
	weapon_scale = c.get("weapon_scale", {}) as Dictionary


static func duration_for(heavy: bool, crit: bool, weapon_id: StringName = &"") -> float:
	load_config()
	var base := crit_sec if crit else (heavy_sec if heavy else light_sec)
	return base * float(weapon_scale.get(String(weapon_id), 1.0))


static func _is_human(n: Object) -> bool:
	return n is PlayerController and (n as PlayerController).team_group == &"player"


## Trafienie, które faktycznie weszło: liczy się tylko, gdy bierze w nim udział gracz (jako atakujący albo cel).
static func on_hit(attacker: Object, target: Object, heavy: bool, crit: bool) -> void:
	var by_player := _is_human(attacker)
	var on_player := _is_human(target)
	if not by_player and not on_player:
		return
	var wid: StringName = &""
	if attacker is PlayerController and (attacker as PlayerController).weapon_controller != null:
		wid = StringName((attacker as PlayerController).weapon_controller.get("equipped_weapon_id"))
	var d := duration_for(heavy, crit, wid)
	if on_player and not by_player:
		d *= incoming_scale
	request(d)


## Rozpoczyna albo przedłuża zatrzymanie o `duration_sec` czasu rzeczywistego.
static func request(duration_sec: float) -> void:
	if not enabled or duration_sec <= 0.0:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	load_config()
	requests += 1
	var now := Time.get_ticks_usec()
	var cap := now + int(round(max_sec * 1000000.0))
	_end_usec = mini(maxi(_end_usec if active and not _easing else 0, now + int(round(duration_sec * 1000000.0))), cap)
	active = true
	_easing = false
	_gen += 1
	Engine.time_scale = min_scale
	_arm(tree, _gen, float(_end_usec - now) / 1000000.0)


static func _arm(tree: SceneTree, gen: int, sec: float) -> void:
	var t := tree.create_timer(maxf(sec, 0.001), true, false, true)
	t.timeout.connect(_on_timer.bind(gen))


static func _on_timer(gen: int) -> void:
	if gen != _gen or not active:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		reset()
		return
	if not _easing:
		var left := float(_end_usec - Time.get_ticks_usec()) / 1000000.0
		if left > 0.001:
			_arm(tree, gen, left)
			return
		_easing = true
		_ease_i = 0
	_ease_i += 1
	if _ease_i >= ease_steps:
		reset()
		return
	var k := float(_ease_i) / float(ease_steps)
	Engine.time_scale = lerpf(min_scale, 1.0, k * k)
	_arm(tree, gen, ease_sec / float(ease_steps))


static var _ease_i: int = 0


## Natychmiast przywraca czas 1.0 i unieważnia zaplanowane timery.
static func reset() -> void:
	_gen += 1
	active = false
	_easing = false
	_end_usec = 0
	_ease_i = 0
	Engine.time_scale = 1.0
