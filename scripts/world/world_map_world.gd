class_name WorldMapWorld
extends Node3D

## Scena świata scenes/world/world_map.tscn: teren 200 x 200 m wyrzeźbiony w Blenderze (world.blend), rzeki, las, pola,
## skały i klasztor Ala Sol. Źródłem prawdy jest scena i dane Terrain3D (data/terrain/world); skrypt nie jest @tool.
## Uruchomieniowo: gracz na punkcie PlayerSpawn (na gruncie) i kamera gracza dla LOD/kolizji Terrain3D.
## Przeciwnicy: EnemyDirector z markerami węzła Wrogowie (EnemySpawns), bez odradzania.
## Zwierzęta: WorldMapWildlife ze stanowisk data/world/world_map_wildlife.json.

@export var spawn_path: NodePath = NodePath("PlayerSpawn")
@export var player_far_clip: float = 1200.0

var player: PlayerController = null
var terrain3d: Node3D = null
var enemies: EnemyDirector = null
var wildlife: WorldMapWildlife = null
var sun_rays: Node3D = null
## Zamek (węzeł Zamek, scenes/world/castle_grounds.tscn); null, gdy sceny jeszcze go nie ma.
var castle: CastleGrounds = null

## Ile gracz może być pod gruntem, zanim wróci na ostatnie pewne miejsce [m]; co ile zapamiętywać to miejsce [s].
const FALL_DEPTH_M: float = 2.5
const SAFE_EVERY_SEC: float = 0.5
var _safe_spot: Vector3 = Vector3.INF
var _safe_timer: float = 0.0

const SUN_RAYS_SCENE := "res://scenes/world/sun_rays.tscn"
const LightingRig := preload("res://scripts/world/lighting_rig.gd")
const LodPolicy := preload("res://scripts/world/lod_policy.gd")
const Surroundings := preload("res://scripts/world/world_surroundings.gd")
const PerfPrewarm := preload("res://scripts/world/perf_prewarm.gd")


func _ready() -> void:
	player = get_node_or_null("Player") as PlayerController
	terrain3d = get_node_or_null("Terrain/Terrain3D") as Node3D
	castle = CastleGrounds.find(self)
	if castle != null:
		castle.install(self)  # przed okolicą i LOD roślin: drzewa z terenu zamku nie trafiają do ich siatek
	if terrain3d != null:
		terrain3d.set("collision_mode", 3)  # FULL_GAME: kolizja całego terenu od startu (mapa 200 m)
	LightingRig.apply_world(self)
	Surroundings.build(self)  # przed LOD: najbliższy pas drzew dostaje te same trzy poziomy
	LodPolicy.apply(self)
	StrawCoat.apply(self)  # słoma na stogach (shaders/straw_*), bez zapisu do world_map.tscn
	StepRamps.build(self)  # niewidoczne rampy przy progach klasztoru
	place_player_at_spawn()
	if player != null and player.fpp_camera != null and player.fpp_camera.camera != null:
		player.fpp_camera.camera.far = player_far_clip
		if terrain3d != null:
			terrain3d.call("set_camera", player.fpp_camera.camera)
	_setup_enemies()
	_setup_wildlife()
	PerfPrewarm.creatures(self, enemies, wildlife)
	# Promienie słońca (strojenie w scenes/world/sun_rays.tscn); dokładane w grze, bez zapisu do world_map.tscn.
	sun_rays = (load(SUN_RAYS_SCENE) as PackedScene).instantiate() as Node3D
	add_child(sun_rays)
	# Snopy od pochodni, latarni i okien (data/world/light_shafts.json); po zamku i wsi, bo zbiera ich światła.
	var light_shafts := LightShafts.new()
	light_shafts.name = "LightShafts"
	add_child(light_shafts)
	light_shafts.build.call_deferred(self, castle.castle() if castle != null else null)


func _setup_enemies() -> void:
	var spawns := get_node_or_null("Wrogowie") as EnemySpawns
	if spawns == null or player == null or terrain3d == null:
		return
	enemies = EnemyDirector.new()
	enemies.name = "EnemyDirector"
	add_child(enemies)
	enemies.respawn_player = place_player_at_spawn
	if player.fpp_camera != null:
		enemies.tracked_camera = player.fpp_camera.camera
	enemies.build(terrain3d, player)
	if castle != null:
		# Teren kończy się na murach; posadzki zamku mają własną, gotową siatkę nawigacji.
		enemies.nav.height_fn = castle.nav_height
		if castle.castle() != null:
			enemies.nav.exclude_nodes.append(castle.castle())
	enemies.load_layout(spawns, EnemySpawns.world_settings())
	PerfPrewarm.world_enemies(enemies)
	# Pierwszy wypiek nawigacji (ok. 50 ms w wątku głównym) w klatce wczytania, nie po rozpoczęciu gry.
	_first_nav_bake.call_deferred()
	if castle != null:
		castle.start_garrison()


func _setup_wildlife() -> void:
	if player == null or terrain3d == null or get_node_or_null("Rivers") == null:
		return
	wildlife = WorldMapWildlife.new()
	wildlife.name = "Wildlife"
	wildlife.show_stats = false
	add_child(wildlife)
	if enemies != null:
		wildlife.nav = enemies.nav  # wspólna siatka nawigacji wokół gracza
	wildlife.build_world(self, player)
	if castle != null:
		castle.guard_wildlife(wildlife)
	if player.fpp_camera != null:
		wildlife.tracked_camera = player.fpp_camera.camera
	var hud := get_node_or_null("BasicHUD")
	if hud != null and hud.has_method("bind_hunting"):
		hud.call("bind_hunting", wildlife)


## Zabezpieczenie: kto mimo ścian granicznych znajdzie się pod terenem, wraca tam, gdzie ostatnio pewnie stał.
## W obrysie zamku teren się nie liczy (loch i cysterna są pod ziemią): liczy się dopiero wypadnięcie pod fundamenty.
func _physics_process(delta: float) -> void:
	if player == null or terrain3d == null:
		return
	var p := player.global_position
	if maxf(absf(p.x), absf(p.z)) > 150.0:
		return  # wnętrze jaskini leży daleko za mapą i ma własną podłogę
	if _is_lost(p):
		player.velocity = Vector3.ZERO
		if _safe_spot.is_finite():
			player.global_position = _safe_spot + Vector3(0.0, 0.3, 0.0)
		else:
			place_player_at_spawn()
		return
	_safe_timer -= delta
	if _safe_timer <= 0.0 and player.is_on_floor() and maxf(absf(p.x), absf(p.z)) < 97.0:
		_safe_timer = SAFE_EVERY_SEC
		_safe_spot = p


func _is_lost(p: Vector3) -> bool:
	if castle != null:
		if castle.holds(p):
			return false
		if castle.fell_below(p):
			return true
	var ground := float((terrain3d.get("data") as Object).call("get_height", p))
	return p.y < (-8.0 if is_nan(ground) else ground) - FALL_DEPTH_M


func _first_nav_bake() -> void:
	if enemies != null and is_inside_tree():
		enemies.nav.update_center(player.global_position)


func spawn_position() -> Vector3:
	var m := get_node_or_null(spawn_path) as Node3D
	return m.global_position if m != null else Vector3.ZERO


func place_player_at_spawn() -> void:
	if player == null:
		return
	var p := spawn_position()
	var gy := p.y
	if terrain3d != null:
		var h: float = float((terrain3d.get("data") as Object).call("get_height", p))
		if not is_nan(h):
			gy = h
	player.global_position = Vector3(p.x, gy + 1.0, p.z)
