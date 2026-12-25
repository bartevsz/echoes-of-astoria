class_name BoltProjectiles
extends Node3D

## Bełty kuszy dla gracza i przeciwników AI (jeden węzeł na scenę, grupa bolt_projectiles).
## - lot z grawitacją liczony w _physics_process (bez RigidBody), bełty z puli węzłów;
## - kolizja promieniem od poprzedniej do nowej pozycji, więc szybki bełt nie przelatuje przez cel;
## - trafienie postaci idzie przez strzelca (MeleeWeaponController.apply_projectile_hit): ten sam
##   kontrakt take_hit, combo i mnożnik obrażeń co broń biała; gdy strzelca już nie ma, obrażenia z chwili strzału;
## - postać w nietykalności uniku przepuszcza bełt; trafienie świata wbija bełt na STUCK_LIFETIME_SEC.
## Maska promienia: bełt gracza trafia świat (1) i przeciwników AI (3); bełt przeciwnika tylko warstwę 1
## (świat i gracz), więc przelatuje przez sojuszników, tak jak ich linia wzroku.

## Uderzenie bełtu (świat albo postać) — m.in. hałas płoszący zwierzęta (WildlifeDirector).
signal impact(position: Vector3, on_character: bool)

const GROUP := &"bolt_projectiles"
const MAX_FLIGHT_SEC: float = 3.0
const STUCK_LIFETIME_SEC: float = 10.0
const MAX_STUCK: int = 48
const SOUND_PLAYERS: int = 8
## Głośność [dB], unit_size [m] i zasięg [m] dźwięków kuszy (placeholdery).
const SOUND_CFG := {
	&"shot": [-4.0, 8.0, 70.0],
	&"reload": [-12.0, 3.0, 25.0],
	&"impact": [-8.0, 4.0, 40.0],
	&"impact_body": [-6.0, 4.0, 35.0],
}


class Bolt extends RefCounted:
	var node: Node3D = null
	var pos: Vector3 = Vector3.ZERO
	var vel: Vector3 = Vector3.ZERO
	var age: float = 0.0
	var gravity: float = 3.5
	var mask: int = 1
	var exclude: Array[RID] = []
	var shooter: WeakRef = null
	var hostile_group: StringName = &"enemies"
	var attacker_id: int = 1
	var damage: float = 0.0


var flying: Array[Bolt] = []
var stuck: Array[Node3D] = []
var fired_count: int = 0
var character_hits: int = 0
var world_hits: int = 0
var passed_through: int = 0
var expired_count: int = 0
var last_hit_target: Node = null
var last_hit_damage: float = 0.0
var last_stuck_position: Vector3 = Vector3.INF

var _stuck_age: Array[float] = []
var _pool: Array[Node3D] = []
var _visual: Dictionary = {}
var _audio: Array[AudioStreamPlayer3D] = []
var _audio_idx: int = 0
## Następny dźwięk strzału to bełt przeciwnika: trzask cięciwy na magistrali telegrafu.
var _enemy_shot: bool = false


## Wspólny węzeł bełtów sceny: istniejący z grupy albo nowy pod sceną główną (w testach pod areną).
static func get_or_create(context: Node) -> BoltProjectiles:
	if context == null or not context.is_inside_tree():
		return null
	var tree := context.get_tree()
	for n in tree.get_nodes_in_group(GROUP):
		if n is BoltProjectiles and not n.is_queued_for_deletion():
			return n as BoltProjectiles
	var host: Node = tree.current_scene
	if host == null or not host.is_ancestor_of(context):
		host = context
		while host.get_parent() != null and host.get_parent() != tree.root:
			host = host.get_parent()
	var sys := BoltProjectiles.new()
	sys.name = "BoltProjectiles"
	host.add_child(sys)
	return sys


func _init() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	top_level = true
	global_transform = Transform3D.IDENTITY


## Wystrzeliwuje bełt. shooter: MeleeWeaponController strzelca; body: jego PlayerController;
## damage: obrażenia z chwili strzału (zapas, gdy strzelec zniknie); weapon_model: model kuszy (siatka bełtu).
func spawn_bolt(origin: Vector3, velocity: Vector3, shooter: Node, body: PlayerController, mask: int,
		gravity: float, damage: float, weapon_model: Node3D = null) -> Bolt:
	if _visual.is_empty():
		_visual = RangedWeapon.bolt_visual_from_model(weapon_model)
	var b := Bolt.new()
	b.pos = origin
	b.vel = velocity
	b.gravity = gravity
	b.mask = mask
	b.damage = damage
	b.shooter = weakref(shooter) if shooter != null else null
	if body != null:
		b.exclude.append(body.get_rid())
		b.hostile_group = body.hostile_group
		b.attacker_id = body.attacker_id
	b.node = _take_node()
	_place(b.node, b.pos, b.vel)
	flying.append(b)
	fired_count += 1
	_enemy_shot = b.hostile_group == &"player"
	_set_whoosh(b.node, _enemy_shot)
	return b


func play_sound_at(kind: StringName, pos: Vector3) -> void:
	var stream := RangedWeapon.sound(kind)
	if stream == null or not is_inside_tree():
		return
	if _audio.size() < SOUND_PLAYERS:
		var p := AudioStreamPlayer3D.new()
		p.name = "BoltSfx%d" % _audio.size()
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		add_child(p)
		_audio.append(p)
	var player := _audio[_audio_idx % _audio.size()]
	_audio_idx += 1
	var cfg: Array = SOUND_CFG.get(kind, [-8.0, 4.0, 40.0])
	player.bus = &"Master"
	if kind == &"shot" and _enemy_shot:
		_enemy_shot = false
		TelegraphAudio.ensure_buses()
		player.bus = TelegraphAudio.BUS
	player.stream = stream
	player.volume_db = float(cfg[0])
	player.unit_size = float(cfg[1])
	player.max_distance = float(cfg[2])
	player.global_position = pos
	player.play()


## Świst lecącego bełtu przeciwnika: źródło przy bełcie (Doppler, głośniej z bliska).
func _set_whoosh(node: Node3D, on: bool) -> void:
	if node == null or not is_instance_valid(node):
		return
	var p := node.get_node_or_null("Whoosh") as AudioStreamPlayer3D
	if not on:
		if p != null:
			p.stop()
		return
	if p == null:
		var c: Dictionary = TelegraphAudio.config().get("crossbow", {})
		TelegraphAudio.ensure_buses()
		p = TelegraphAudio.make_player("Whoosh")
		p.position = Vector3.ZERO
		p.volume_db = float(c.get("whoosh_db", 2.0))
		p.unit_size = float(c.get("whoosh_unit_size", 3.0))
		p.max_distance = float(c.get("whoosh_max_distance", 45.0))
		p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_PHYSICS_STEP
		p.stream = TelegraphAudio.stream("whoosh_loop")
		node.add_child(p)
	p.play()


func get_half_length() -> float:
	return float(_visual.get("half_length", 0.18))


func _physics_process(delta: float) -> void:
	if not flying.is_empty():
		_step_flying(delta)
	if not stuck.is_empty():
		_age_stuck(delta)


func _step_flying(delta: float) -> void:
	var space := get_world_3d().direct_space_state
	var i := 0
	while i < flying.size():
		var b := flying[i]
		b.age += delta
		var new_vel := b.vel + Vector3.DOWN * b.gravity * delta
		var new_pos := b.pos + (b.vel + new_vel) * 0.5 * delta
		var q := PhysicsRayQueryParameters3D.create(b.pos, new_pos, b.mask, b.exclude)
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			if _resolve_impact(b, hit):
				_set_whoosh(b.node, false)
				flying.remove_at(i)
				continue
			# Bełt przeleciał przez postać w nietykalności: leci dalej od miejsca trafienia.
			new_pos = hit.get("position", new_pos) as Vector3
		b.pos = new_pos
		b.vel = new_vel
		if b.age > MAX_FLIGHT_SEC:
			_set_whoosh(b.node, false)
			flying.remove_at(i)
			_recycle(b.node)
			expired_count += 1
			continue
		_place(b.node, b.pos, b.vel)
		i += 1


## true = bełt skończył lot (trafienie postaci albo wbicie w świat); false = leci dalej.
func _resolve_impact(b: Bolt, hit: Dictionary) -> bool:
	var col: Object = hit.get("collider")
	var pos: Vector3 = hit.get("position", b.pos)
	var dir := b.vel.normalized()
	if col is Node3D and (col as Node).has_method("take_hit"):
		var target := col as Node3D
		# Przelot przez martwe ciała (np. manekin) oraz postacie niebędące celem wrogim (sojusznicy) — nie wbijaj bełtu w powietrze.
		if bool(col.get("is_dead")) or not target.is_in_group(b.hostile_group):
			if target is CollisionObject3D:
				b.exclude.append((target as CollisionObject3D).get_rid())
			return false
		if target.has_method("is_invulnerable") and bool(target.call("is_invulnerable")):
			b.exclude.append((target as CollisionObject3D).get_rid())
			passed_through += 1
			return false
		var dealt := 0.0
		var shooter: Object = b.shooter.get_ref() if b.shooter != null else null
		if shooter != null and shooter.has_method("apply_projectile_hit"):
			dealt = float(shooter.call("apply_projectile_hit", target, dir, pos, b.damage))
		else:
			dealt = b.damage
			if target is PlayerController:
				(target as PlayerController).take_hit(b.damage, b.attacker_id, false, dir, null, false)
			else:
				target.call("take_hit", b.damage, b.attacker_id, false, dir)
		character_hits += 1
		last_hit_target = target
		last_hit_damage = dealt
		play_sound_at(&"impact_body", pos)
		impact.emit(pos, true)
		# Ciało z attach_projectile (dzikie zwierzę): bełt zostaje wbity w trafione miejsce.
		if target.has_method("attach_projectile"):
			_place(b.node, pos - dir * (get_half_length() - 0.1), dir)
			if bool(target.call("attach_projectile", b.node, pos)):
				stuck.append(b.node)
				_stuck_age.append(0.0)
				return true
		_recycle(b.node)
		return true
	world_hits += 1
	play_sound_at(&"impact", pos)
	impact.emit(pos, false)
	_stick(b.node, pos, dir)
	return true


func _stick(node: Node3D, pos: Vector3, dir: Vector3) -> void:
	# Grot wchodzi ok. 4 cm w powierzchnię.
	_place(node, pos - dir * (get_half_length() - 0.04), dir)
	stuck.append(node)
	_stuck_age.append(0.0)
	last_stuck_position = pos
	if stuck.size() > MAX_STUCK:
		_recycle(stuck.pop_front())
		_stuck_age.pop_front()


func _age_stuck(delta: float) -> void:
	var i := 0
	while i < stuck.size():
		_stuck_age[i] += delta
		if _stuck_age[i] > STUCK_LIFETIME_SEC:
			_recycle(stuck[i])
			stuck.remove_at(i)
			_stuck_age.remove_at(i)
			continue
		i += 1


func _take_node() -> Node3D:
	var n: Node3D = _pool.pop_back() if not _pool.is_empty() else null
	if n == null:
		n = Node3D.new()
		n.name = "Bolt"
		var mi := MeshInstance3D.new()
		mi.name = "Mesh"
		mi.mesh = _visual.get("mesh") as Mesh
		mi.transform = _visual.get("xform", Transform3D.IDENTITY) as Transform3D
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		n.add_child(mi)
		add_child(n)
	n.visible = true
	return n


func _recycle(node: Node3D) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node.get_parent() != self:
		node.reparent(self, false)  # bełt wbity w zwierzę wraca do puli
	node.visible = false
	if not _pool.has(node):
		_pool.append(node)


## Zwalnia bełty wbite w ciało target (ciało znika albo wraca do puli reżysera).
func release_attached_to(target: Node) -> void:
	var i := stuck.size() - 1
	while i >= 0:
		var n := stuck[i]
		if not is_instance_valid(n):
			stuck.remove_at(i)
			_stuck_age.remove_at(i)
		elif target.is_ancestor_of(n):
			_recycle(n)
			stuck.remove_at(i)
			_stuck_age.remove_at(i)
		i -= 1


func _place(node: Node3D, pos: Vector3, vel: Vector3) -> void:
	var d := vel.normalized() if vel.length_squared() > 1e-8 else Vector3.FORWARD
	var up := Vector3.FORWARD if absf(d.y) > 0.98 else Vector3.UP
	node.transform = Transform3D(Basis.looking_at(d, up), pos)
