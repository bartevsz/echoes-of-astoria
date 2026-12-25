class_name EnemyMannequin
extends CharacterBody3D

## Manekin testowy wroga z trzema kategoriami wagi (dokument-projektowy.md sekcja 3.7, Z3.4):
## - light (lekki): daleki odrzut (placeholder), może trafić innych wrogów; w locie pasywny (B6),
## - medium (średni): ślizga się po podłożu,
## - heavy (ciężki i boss): stagger i otwarcie na cios (brak odrzutu pozycyjnego).

signal hit_received(damage: float, attacker_id: int, is_heavy: bool, reaction: StringName)
signal staggered_opened(duration: float)
signal collateral_hit_triggered(other_enemy_id: int)
signal died(enemy_id: int)

const ENEMIES_DATA_PATH := "res://data/enemies.json"
const GRAVITY: float = 14.5

# TODO(blocker: B6): wróg w locie domyślnie jest pasywnym obiektem fizycznym i nie zadaje obrażeń.
const AIRBORNE_ENEMY_IS_PASSIVE: bool = true

# TODO(blocker: B15): śmierć wroga — domyślnie animacja Death01 (ragdoll odłożony do fazy 4).
const USE_DEATH_ANIMATION: bool = true

static var _next_auto_id: int = 100
static var _enemies_db: Dictionary = {}

@export var enemy_id: int = 0
@export_enum("light", "medium", "heavy") var weight_category: String = "medium"
@export var enemy_level: int = 0

var max_hp: float = 150.0
var current_hp: float = 150.0
var is_dead: bool = false

var last_reaction: StringName = &"none"
var last_damage_taken: float = 0.0
var is_airborne_knockback: bool = false
var is_stagger_open: bool = false
var stagger_timer: float = 0.0
var collateral_hits_dealt: int = 0
var ragdoll_entered: bool = false

# Prosty telegrafowany cios do testowania obrony (blok, unik) w scenie i testach fizyki.
var telegraph_active: bool = false
var telegraph_time_to_impact: float = 0.0
var telegraph_damage: float = 25.0
var telegraph_target: Node = null

const HIT_FLASH_SHADER_PATH := "res://shaders/hit_flash.gdshader"
const HIT_FLASH_DURATION: float = 0.11

var _cat_cfg: Dictionary = {}
var _anim_player: AnimationPlayer = null
var _already_collided_ids: Dictionary = {}
var _flash_meshes: Array[MeshInstance3D] = []
var _hit_flash_timer: float = 0.0
static var _shared_hit_flash_mat: ShaderMaterial = null


static func _ensure_db_loaded() -> void:
	if not _enemies_db.is_empty():
		return
	var text := FileAccess.get_file_as_string(ENEMIES_DATA_PATH)
	if not text.is_empty():
		var parsed: Variant = JSON.parse_string(text)
		if parsed is Dictionary:
			_enemies_db = parsed


func _ready() -> void:
	add_to_group("enemies")
	if enemy_id <= 0:
		_next_auto_id += 1
		enemy_id = _next_auto_id

	_ensure_db_loaded()
	var cats: Dictionary = _enemies_db.get("categories", {})
	_cat_cfg = cats.get(weight_category, cats.get("medium", {}))

	if enemy_level <= 0:
		enemy_level = int(_cat_cfg.get("default_level", 1))
	max_hp = HpScaling.enemy_max_hp(enemy_level)
	current_hp = max_hp

	_setup_visual_model()


func _setup_visual_model() -> void:
	if get_node_or_null("VisualModel") != null:
		return
	var model_path := String(_cat_cfg.get("model", "res://assets/models/AnimationLibrary_Godot_Standard.glb"))
	if not ResourceLoader.exists(model_path):
		model_path = "res://assets/models/AnimationLibrary_Godot_Standard.glb"
	if not ResourceLoader.exists(model_path):
		return
	var packed := load(model_path) as PackedScene
	if packed == null:
		return
	var visual := packed.instantiate() as Node3D
	visual.name = "VisualModel"
	visual.rotation.y = PI
	if weight_category == "light":
		visual.scale = Vector3(0.92, 0.92, 0.92)
	elif weight_category == "heavy":
		visual.scale = Vector3(1.16, 1.16, 1.16)
	add_child(visual)

	_anim_player = visual.find_child("AnimationPlayer", true, false) as AnimationPlayer
	_play_clip_if_exists("Idle")
	var skeletons := visual.find_children("*", "Skeleton3D", true, false)
	var kind := StringName(_cat_cfg.get("appearance", ""))
	if kind != &"" and not skeletons.is_empty():
		var look := EnemyAppearance.new()
		look.attach(skeletons[0] as Skeleton3D)
		look.apply_archetype(kind)
	_attach_hit_flash_overlay(visual)


func _attach_hit_flash_overlay(root_node: Node) -> void:
	_flash_meshes.clear()
	if _shared_hit_flash_mat == null and ResourceLoader.exists(HIT_FLASH_SHADER_PATH):
		var sh := load(HIT_FLASH_SHADER_PATH) as Shader
		if sh != null:
			_shared_hit_flash_mat = ShaderMaterial.new()
			_shared_hit_flash_mat.shader = sh
	if _shared_hit_flash_mat == null:
		return
	_collect_and_overlay_meshes(root_node)


func _collect_and_overlay_meshes(node: Node) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		mi.material_overlay = _shared_hit_flash_mat
		mi.set_instance_shader_parameter("flash_amount", 0.0)
		_flash_meshes.append(mi)
	for child: Node in node.get_children():
		_collect_and_overlay_meshes(child)


func _trigger_hit_flash() -> void:
	_hit_flash_timer = HIT_FLASH_DURATION
	for mi: MeshInstance3D in _flash_meshes:
		if is_instance_valid(mi):
			mi.set_instance_shader_parameter("flash_amount", 1.0)


func _play_clip_if_exists(clip_name: String) -> void:
	if _anim_player == null:
		return
	if _anim_player.has_animation(clip_name):
		_anim_player.play(clip_name, 0.08)
	elif _anim_player.has_animation(clip_name + "_Loop"):
		_anim_player.play(clip_name + "_Loop", 0.08)


func _physics_process(delta: float) -> void:
	if _hit_flash_timer > 0.0:
		_hit_flash_timer = maxf(0.0, _hit_flash_timer - delta)
		var amt := _hit_flash_timer / HIT_FLASH_DURATION
		for mi: MeshInstance3D in _flash_meshes:
			if is_instance_valid(mi):
				mi.set_instance_shader_parameter("flash_amount", amt)

	if stagger_timer > 0.0:
		stagger_timer = maxf(0.0, stagger_timer - delta)
		if stagger_timer <= 0.0:
			is_stagger_open = false

	# Telegrafowany cios manekina (przerywany gdy manekin zginie, ma stagger lub leci pasywnie w powietrzu — B6).
	if telegraph_active:
		if is_dead or is_stagger_open or not can_deal_attack_damage():
			telegraph_active = false
		else:
			telegraph_time_to_impact -= delta
			if telegraph_time_to_impact <= 0.0:
				telegraph_active = false
				if is_instance_valid(telegraph_target) and telegraph_target.has_method("receive_enemy_attack"):
					telegraph_target.call("receive_enemy_attack", telegraph_damage, self)

	var on_floor_now := is_on_floor()
	if not on_floor_now:
		velocity.y -= GRAVITY * delta
	else:
		if is_airborne_knockback and velocity.y <= 0.0:
			is_airborne_knockback = false
			_already_collided_ids.clear()
		var friction := float(_cat_cfg.get("slide_friction", 12.0))
		var horiz := Vector2(velocity.x, velocity.z)
		horiz = horiz.move_toward(Vector2.ZERO, friction * delta)
		velocity.x = horiz.x
		velocity.z = horiz.y
		if velocity.y < 0.0:
			velocity.y = -0.1

	move_and_slide()

	# Lekki wróg podczas odrzutu może trafić innych wrogów (sekcja 3.7, Z3.4).
	if weight_category == "light" and Vector2(velocity.x, velocity.z).length() > 1.5:
		_check_light_collateral_collisions()


func _check_light_collateral_collisions() -> void:
	var radius := float(_cat_cfg.get("collateral_radius", 0.95))
	if radius <= 0.0 or not is_inside_tree():
		return
	var col_dmg := float(_cat_cfg.get("collateral_damage", 25.0))
	for node in get_tree().get_nodes_in_group("enemies"):
		if node == self or not (node is EnemyMannequin):
			continue
		var other := node as EnemyMannequin
		if other.is_dead or _already_collided_ids.has(other.enemy_id):
			continue
		if global_position.distance_to(other.global_position) <= radius:
			_already_collided_ids[other.enemy_id] = true
			collateral_hits_dealt += 1
			var push_dir := (other.global_position - global_position).normalized()
			if push_dir.length_squared() < 0.01:
				push_dir = Vector3.FORWARD
			other.take_hit(col_dmg, enemy_id, false, push_dir)
			collateral_hit_triggered.emit(other.enemy_id)


## B6: wróg w locie jest pasywnym obiektem fizycznym i nie może zadawać obrażeń.
func can_deal_attack_damage() -> bool:
	if is_dead:
		return false
	if AIRBORNE_ENEMY_IS_PASSIVE and is_airborne_knockback:
		return false
	return true


## Kontrakt Walka -> Wrogowie: take_hit(damage, attacker_id, is_heavy, kierunek).
func take_hit(damage: float, _attacker_id: int, is_heavy: bool, direction: Vector3) -> Dictionary:
	if is_dead:
		return {"dealt": 0.0, "reaction": &"dead", "enemy_id": enemy_id}

	var dealt := maxf(0.0, damage)
	last_damage_taken = dealt
	current_hp = maxf(0.0, current_hp - dealt)
	_trigger_hit_flash()

	var flat_dir := Vector3(direction.x, 0.0, direction.z)
	if flat_dir.length_squared() < 0.001:
		flat_dir = -global_transform.basis.z
	flat_dir = flat_dir.normalized()

	var hit_scale := 1.35 if is_heavy else 1.0
	match weight_category:
		"light":
			var spd := float(_cat_cfg.get("knockback_speed", 7.8)) * hit_scale
			var up := float(_cat_cfg.get("knockback_upward", 3.4))
			velocity.x = flat_dir.x * spd
			velocity.z = flat_dir.z * spd
			velocity.y = up
			is_airborne_knockback = true
			_already_collided_ids.clear()
			last_reaction = &"knockback_far"
		"medium":
			var slide_spd := float(_cat_cfg.get("knockback_speed", 5.2)) * hit_scale
			velocity.x = flat_dir.x * slide_spd
			velocity.z = flat_dir.z * slide_spd
			last_reaction = &"slide"
		"heavy":
			velocity.x = 0.0
			velocity.z = 0.0
			is_stagger_open = true
			stagger_timer = float(_cat_cfg.get("stagger_duration", 1.40)) * hit_scale
			last_reaction = &"stagger_open"
			staggered_opened.emit(stagger_timer)

	if current_hp <= 0.0:
		is_dead = true
		telegraph_active = false
		if USE_DEATH_ANIMATION:
			_play_clip_if_exists("Death01")
		died.emit(enemy_id)
	else:
		_play_clip_if_exists("Hit_Chest")

	hit_received.emit(dealt, _attacker_id, is_heavy, last_reaction)
	return {
		"dealt": dealt,
		"reaction": last_reaction,
		"enemy_id": enemy_id,
		"remaining_hp": current_hp,
	}


## Kontrakt placeholderu odrzutu: knockback(origin, strength).
func knockback(origin: Vector3, strength: float) -> void:
	if is_dead:
		return
	var dir := global_position - origin
	dir.y = 0.0
	if dir.length_squared() < 0.001:
		dir = Vector3.BACK
	dir = dir.normalized()

	match weight_category:
		"light":
			velocity.x = dir.x * strength
			velocity.z = dir.z * strength
			velocity.y = 3.0
			is_airborne_knockback = true
			_already_collided_ids.clear()
			last_reaction = &"knockback_far"
		"medium":
			velocity.x = dir.x * (strength * 0.7)
			velocity.z = dir.z * (strength * 0.7)
			last_reaction = &"slide"
		"heavy":
			is_stagger_open = true
			stagger_timer = maxf(stagger_timer, 1.6)
			last_reaction = &"stagger_open"
			staggered_opened.emit(stagger_timer)


## Kontrakt Fizyka -> Wrogowie: enter_ragdoll(impulse) (placeholder pod fazę 4 — B15).
func enter_ragdoll(_impulse: Vector3) -> void:
	# TODO(blocker: B15): ragdoll odłożony do fazy 4 — domyślnie używana jest animacja Death01.
	ragdoll_entered = true


## Uruchamia telegrafowany atak manekina (trafienie nastąpi po windup_sec sekundach fizyki).
func start_telegraphed_attack(target: Node, windup_sec: float = 0.60, damage: float = 25.0) -> bool:
	if not can_deal_attack_damage():
		return false
	telegraph_target = target
	telegraph_time_to_impact = maxf(windup_sec, 0.01)
	telegraph_damage = damage
	telegraph_active = true
	_play_clip_if_exists("Sword_Attack")
	return true
