extends RefCounted
## Scena i próbkowanie przejść: co klatkę położenie obu dłoni i czubka broni w układzie postaci.
## Używa go test_action_transitions.gd (i skrypt zrzutów). Nie jest zestawem testów.

const WEAPONS: Array[StringName] = [&"dagger", &"sword_1h", &"sword_2h", &"axe", &"crossbow"]

var tree: SceneTree
var root: Node3D
var p: PlayerController
var pin: AiCombatInput
var wc: MeleeWeaponController
var attacker: Node3D
var samples: Array[Dictionary] = []


func build(p_tree: SceneTree) -> void:
	tree = p_tree
	tree.root.size = Vector2i(1280, 720)
	Engine.max_fps = 60
	HitStop.reset()
	HitStop.enabled = false
	root = Node3D.new()
	tree.root.add_child(root)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200.0, 1.0, 200.0)
	col.shape = box
	col.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(col)
	root.add_child(floor_body)
	p = (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	root.add_child(p)
	pin = AiCombatInput.new()
	p.combat_input = pin
	p.set_process_unhandled_input(false)
	p.god_mode = true
	attacker = Node3D.new()
	root.add_child(attacker)
	await tree.process_frame
	wc = p.weapon_controller as MeleeWeaponController
	p.global_position = Vector3(0.0, 0.05, 0.0)
	await wait(10)


func free_scene() -> void:
	Engine.max_fps = 0
	root.queue_free()
	await tree.process_frame


func wait(n: int) -> void:
	for _i in n:
		await tree.physics_frame
		pin.begin_frame()


## Świeża postać z bronią w postawie spoczynkowej.
func ready_weapon(weapon: StringName) -> void:
	pin.release_all()
	p.revive()
	p.global_position = Vector3(0.0, 0.05, 0.0)
	wc.guard_broken_t = 0.0
	wc.guard_exhausted_lock = false
	wc.exhausted_guard_t = 0.0
	wc.equip_weapon(weapon)
	wc.bolt_loaded = true
	await wait(48)


func input(kind: String, action: StringName) -> void:
	match kind:
		"press": pin.press(action)
		"release": pin.release(action)
		"tap": pin.tap(action)


func hit(heavy: bool) -> void:
	attacker.global_position = p.global_position - p.global_basis.z * 2.0
	p.take_hit(10.0, 9, heavy, p.global_basis.z, attacker, false)


var _last_physics: int = 0


func sample() -> Dictionary:
	var a := p.body_animator
	var inv := p.global_transform.affine_inverse()
	var tip := Vector3.INF
	if is_instance_valid(wc._right_weapon_node) and wc._right_weapon_node.visible:
		var t := wc._right_weapon_node.find_child("BladeTip", true, false) as Node3D
		tip = inv * (t.global_position if t != null else wc._right_weapon_node.global_position)
	var out := {
		"r": inv * a.right_hand_socket.global_position,
		"l": inv * a.left_hand_socket.global_position,
		"tip": tip,
		"clip": a.get_current_clip(),
		"window": wc.hitbox_active,
		"swing": wc.is_swinging(),
		# Przy obciążonej maszynie klatka potrafi objąć kilka kroków fizyki — liczy się upływ czasu gry.
		"dt": maxf(tree.root.get_process_delta_time(), float(Engine.get_physics_frames() - _last_physics) / 60.0),
		"block": wc.block_pose.blend if wc.block_pose != null else 0.0,
		"x": [wc.block_pose.blend if wc.block_pose != null else 0.0, a.overlay.influence if a.overlay != null else 0.0],
	}
	_last_physics = Engine.get_physics_frames()
	return out


## Nagrywa n klatek; events = {nr_klatki: Callable}. Zdarzenie działa przed klatką o tym numerze.
func record(n: int, events: Dictionary = {}) -> Array[Dictionary]:
	samples = []
	await tree.process_frame
	samples.append(sample())
	for i in n:
		await tree.physics_frame
		pin.begin_frame()
		if events.has(i):
			(events[i] as Callable).call()
		await tree.process_frame
		samples.append(sample())
	return samples


## Krok w klatce przeliczony na 1/60 s (odporność na wahania czasu klatki).
static func step(a: Dictionary, b: Dictionary, key: String) -> float:
	var u: Vector3 = a[key]
	var v: Vector3 = b[key]
	if not u.is_finite() or not v.is_finite():
		return 0.0
	return u.distance_to(v) * (1.0 / 60.0) / maxf(float(b["dt"]), 1.0 / 60.0)


## Największy krok dłoni (poza oknami trafień) — „skok” pozy.
static func max_hand_step(s: Array[Dictionary]) -> float:
	var best := 0.0
	for i in range(1, s.size()):
		if s[i]["window"] or s[i - 1]["window"]:
			continue
		best = maxf(best, maxf(step(s[i - 1], s[i], "r"), step(s[i - 1], s[i], "l")))
	return best


static func max_tip_step(s: Array[Dictionary]) -> float:
	var best := 0.0
	for i in range(1, s.size()):
		if s[i]["window"] or s[i - 1]["window"]:
			continue
		best = maxf(best, step(s[i - 1], s[i], "tip"))
	return best


## Lista przejść dla broni: nazwa → [przygotowanie (Callable lub null), liczba klatek, zdarzenia].
func scenarios(weapon: StringName) -> Dictionary:
	var press := func(a: StringName) -> Callable: return func() -> void: input("press", a)
	var release := func(a: StringName) -> Callable: return func() -> void: input("release", a)
	var tap := func(a: StringName) -> Callable: return func() -> void: input("tap", a)
	var heavy_on: Callable = press.call(&"attack_heavy")
	var heavy_off: Callable = release.call(&"attack_heavy")
	var block_on: Callable = press.call(&"blok")
	var block_off: Callable = release.call(&"blok")
	var light: Callable = tap.call(&"attack_light")
	var dodge: Callable = tap.call(&"dodge")
	var jump: Callable = tap.call(&"jump")
	var run := func() -> void: pin.move = Vector2(0.0, -1.0)
	var stop := func() -> void: pin.move = Vector2.ZERO
	var switch_to := func(w: StringName) -> Callable: return func() -> void: wc.equip_weapon(w, true)
	var light_hit := func() -> void: hit(false)
	var heavy_hit := func() -> void: hit(true)
	var perfect := func() -> void:
		if wc.block_pose != null:
			wc.block_pose.react(&"perfect_block")
	var die := func() -> void:
		p.god_mode = false
		p.current_hp = 1.0
		hit(true)
		p.god_mode = true
	var other: StringName = &"sword_1h" if weapon != &"sword_1h" else &"axe"
	var out := {
		"idle>walk>idle": [null, 70, {2: run, 35: stop}],
		"idle>jump>land>idle": [null, 90, {2: jump}],
		"idle>dodge>idle": [null, 60, {2: dodge}],
		"idle>weapon_switch": [null, 60, {2: switch_to.call(other)}],
		"idle>hit": [null, 40, {2: light_hit}],
		"idle>death": [null, 40, {2: die}],
	}
	if weapon == &"crossbow":
		out.merge({
			"idle>aim>idle": [null, 70, {2: heavy_on, 35: heavy_off}],
			"aim>shoot>reload>idle": [null, 260, {2: heavy_on, 20: light, 30: heavy_off}],
			"reload>weapon_switch(melee)": [null, 100, {2: light, 40: switch_to.call(&"sword_2h")}],
			"reload>dodge": [null, 80, {2: light, 40: dodge}],
			"melee_block>crossbow": [func() -> void:
				wc.equip_weapon(&"sword_1h")
				await wait(40)
				input("press", &"blok")
				await wait(20), 60, {2: switch_to.call(&"crossbow")}],
		})
		return out
	out.merge({
		"idle>light": [null, 70, {2: light}],
		"run>light": [null, 70, {2: run, 25: light, 55: stop}],
		"light>light(combo)": [null, 130, {2: light, 14: light, 30: light, 46: light}],
		"light>heavy_charge": [null, 110, {2: light, 22: heavy_on, 75: heavy_off}],
		"idle>charge>heavy>idle": [null, 130, {2: heavy_on, 45: heavy_off}],
		"heavy>light": [null, 150, {2: heavy_on, 45: heavy_off, 75: light}],
		"idle>block>idle": [null, 60, {2: block_on, 35: block_off}],
		"walk>block": [null, 60, {2: run, 15: block_on, 45: stop}],
		"block>light": [null, 80, {2: block_on, 22: light}],
		"block>heavy": [null, 110, {2: block_on, 22: heavy_off, 23: block_off, 24: heavy_on, 70: heavy_off}],
		"light>block": [null, 80, {2: light, 8: block_on, 60: block_off}],
		"block>perfect>block": [null, 60, {2: block_on, 22: perfect}],
		"block>absorb>perfect": [null, 60, {2: block_on, 22: light_hit, 26: perfect}],
		"block>guard_break>idle": [null, 110, {2: block_on, 22: heavy_hit, 30: block_off}],
		"block>guard_break>block": [null, 140, {2: block_on, 22: heavy_hit}],
		"block>exhausted>idle": [func() -> void: p.stamina.current = 9.0, 100, {2: block_on, 30: light_hit, 60: block_off}],
		"block>dodge": [null, 70, {2: block_on, 22: dodge}],
		"block>dodge>block": [null, 70, {2: block_on, 22: dodge, 24: block_on}],
		"block>jump": [null, 80, {2: block_on, 22: jump}],
		"light>dodge": [null, 70, {2: light, 12: dodge}],
		"dodge>light": [null, 80, {2: dodge, 18: light}],
		"dodge>block": [null, 70, {2: dodge, 16: block_on}],
		"jump>light": [null, 90, {2: jump, 10: light}],
		"block>weapon_switch": [null, 70, {2: block_on, 22: switch_to.call(other), 30: block_off}],
		"light>weapon_switch": [null, 70, {2: light, 10: switch_to.call(other)}],
		"weapon_switch>light": [null, 90, {2: switch_to.call(other), 6: light}],
		"hit>block": [null, 60, {2: light_hit, 6: block_on}],
		"hit>light": [null, 70, {2: light_hit, 6: light}],
		"light>death": [null, 50, {2: light, 10: die}],
		"block>death": [null, 50, {2: block_on, 20: die}],
	})
	return out


func run_scenario(weapon: StringName, name: String) -> Array[Dictionary]:
	await ready_weapon(weapon)
	var sc: Array = scenarios(weapon)[name]
	if sc[0] != null:
		await (sc[0] as Callable).call()
	return await record(int(sc[1]), sc[2])


## Izolowane skoki pozy (teleport): krok dłoni > min_step i > ratio × oba sąsiednie kroki, poza oknami trafień.
static func spikes(s: Array[Dictionary], min_step: float = 0.12, ratio: float = 2.5) -> Array[String]:
	var out: Array[String] = []
	for key in ["r", "l"]:
		for i in range(2, s.size() - 1):
			if s[i]["window"] or s[i - 1]["window"]:
				continue
			var here := step(s[i - 1], s[i], key)
			if here > min_step and here > ratio * maxf(step(s[i - 2], s[i - 1], key), step(s[i], s[i + 1], key)):
				out.append("%s klatka %d: %.3f m" % [key, i, here])
	return out
