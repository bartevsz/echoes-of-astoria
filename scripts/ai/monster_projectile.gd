class_name MonsterProjectile
extends Node3D

## Pocisk potwora (plwocina topielca): lot z lekka grawitacja, kolizja promieniem ze swiatem (warstwa 1) i sprawdzenie
## odleglosci od gracza. Trafienie idzie przez ArenaMonster.deal_damage_to_player (PlayerController.take_hit;
## i-frames uniku przepuszczaja pocisk) i naklada spowolnienie przez StatusEffectSystem.apply_slow.

const MAX_LIFE: float = 4.0

var velocity: Vector3 = Vector3.ZERO
var gravity: float = 4.0
var damage: float = 1.0
var hit_radius: float = 0.55
var slow_amount: float = 0.4
var slow_sec: float = 3.5
var key: StringName = &"spit"
var shooter_ref: WeakRef = null
var hit_target: bool = false
var finished: bool = false
var _age: float = 0.0
static var _mesh: SphereMesh = null


## Siatka i materiał plwociny wspólne dla wszystkich pocisków.
static func _spit_mesh() -> SphereMesh:
	if _mesh != null:
		return _mesh
	var sph := SphereMesh.new()
	sph.radius = 0.2
	sph.height = 0.4
	sph.radial_segments = 12
	sph.rings = 6
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.22, 0.3, 0.14)
	mat.roughness = 0.3
	mat.emission_enabled = true
	mat.emission = Color(0.3, 0.8, 0.45)
	mat.emission_energy_multiplier = 1.2
	sph.material = mat
	_mesh = sph
	return sph


static func launch(shooter: ArenaMonster, from: Vector3, vel: Vector3, cfg: Dictionary, dmg: float) -> MonsterProjectile:
	var p := MonsterProjectile.new()
	p.name = "MonsterSpit"
	p.velocity = vel
	p.gravity = float(cfg.get("gravity", 4.0))
	p.damage = dmg
	p.hit_radius = float(cfg.get("hit_radius", 0.55))
	p.slow_amount = float(cfg.get("slow_amount", 0.4))
	p.slow_sec = float(cfg.get("slow_sec", 3.5))
	p.shooter_ref = weakref(shooter)
	var mi := MeshInstance3D.new()
	mi.mesh = _spit_mesh()
	p.add_child(mi)
	var host: Node = shooter.get_parent() if shooter.get_parent() != null else shooter
	host.add_child(p)
	p.global_position = from
	return p


func _physics_process(delta: float) -> void:
	if finished:
		return
	_age += delta
	var old := global_position
	velocity.y -= gravity * delta
	var nxt := old + velocity * delta
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(old, nxt, 1)
	var hit := space.intersect_ray(q)
	var shooter := shooter_ref.get_ref() as ArenaMonster if shooter_ref != null else null
	var player: PlayerController = shooter.target if shooter != null else null
	if player != null and is_instance_valid(player) and not player.is_dead:
		var center := player.global_position + Vector3(0.0, 1.0, 0.0)
		var seg := nxt - old
		var t := clampf((center - old).dot(seg) / maxf(seg.length_squared(), 0.0001), 0.0, 1.0)
		var closest := old + seg * t
		var world_t := 2.0
		if not hit.is_empty():
			world_t = (hit["position"] as Vector3).distance_to(old) / maxf(seg.length(), 0.0001)
		if closest.distance_to(center) <= hit_radius + 0.35 and t <= world_t:
			_hit_player(shooter, player)
			return
	if not hit.is_empty() or _age >= MAX_LIFE:
		_finish()
		return
	global_position = nxt


func _hit_player(shooter: ArenaMonster, player: PlayerController) -> void:
	hit_target = true
	var dir := velocity.normalized()
	var res := shooter.deal_damage_to_player(damage, key, false, false, dir)
	if float(res.get("dealt", 0.0)) > 0.0:
		var sys := StatusEffectSystem.get_or_create(player)
		if sys != null:
			sys.apply_slow(player, slow_amount, slow_sec, shooter)
	_finish()


func _finish() -> void:
	finished = true
	queue_free()
