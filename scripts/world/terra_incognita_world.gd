class_name TerraIncognitaWorld
extends Node3D

## Scena świata „Terra Incognita”: teren z karty wyspy, niebo, mgła, słońce i gracz na punkcie startowym.

@export var spawn_poi_id: String = ""
@export var player_far_clip: float = 1800.0

var terrain: TerraIncognitaTerrain = null
var player: PlayerController = null
var environment_node: WorldEnvironment = null
var sun: DirectionalLight3D = null
var villagers: VillageNpcs = null
## Przeciwnicy AI (Rush) na całej mapie — wspólny system walki z graczem.
var enemies: EnemyDirector = null
## Dzikie zwierzęta (wilki, jelenie, rysie, niedźwiedzie, kozy) i łowy — wspólny system walki z graczem.
var wildlife: WildlifeDirector = null


func _ready() -> void:
	terrain = get_node_or_null("Terrain") as TerraIncognitaTerrain
	player = get_node_or_null("Player") as PlayerController
	sun = get_node_or_null("Sun") as DirectionalLight3D
	_setup_environment()
	if sun != null:
		sun.directional_shadow_max_distance = 260.0
	place_player_at_spawn()
	if terrain != null and terrain.data != null:
		villagers = VillageNpcs.new()
		villagers.name = "Villagers"
		add_child(villagers)
		villagers.build(terrain)
	if terrain != null and terrain.data != null and player != null:
		enemies = EnemyDirector.new()
		enemies.name = "Enemies"
		add_child(enemies)
		enemies.respawn_player = place_player_at_spawn
		enemies.build(terrain, player)
	if terrain != null and terrain.data != null and player != null:
		wildlife = WildlifeDirector.new()
		wildlife.name = "Wildlife"
		add_child(wildlife)
		if enemies != null:
			wildlife.height_fn = enemies.ground_height
			wildlife.nav = enemies.nav  # wspólna siatka nawigacji wokół gracza
		wildlife.build(terrain, player)
		var hud := get_node_or_null("BasicHUD")
		if hud != null and hud.has_method("bind_hunting"):
			hud.call("bind_hunting", wildlife)
	if player != null and player.fpp_camera != null and player.fpp_camera.camera != null:
		player.fpp_camera.camera.far = player_far_clip
		if terrain != null:
			terrain.set_terrain_camera(player.fpp_camera.camera)  # LOD i kolizja Terrain3D wokół gracza
		if villagers != null:
			villagers.tracked_camera = player.fpp_camera.camera
		if enemies != null:
			enemies.tracked_camera = player.fpp_camera.camera
		if wildlife != null:
			wildlife.tracked_camera = player.fpp_camera.camera


func place_player_at_spawn() -> void:
	if terrain == null or player == null or terrain.data == null:
		return
	var id := spawn_poi_id if not spawn_poi_id.is_empty() else terrain.data.spawn_poi_id
	var pos := terrain.get_poi_position(id)
	if pos == Vector3.ZERO:
		pos = Vector3(0.0, terrain.get_height_at(0.0, 0.0), 0.0)
	# Gracz pojawia się lekko ponad gruntem i zsuwa na kolizję (bezpieczne przy zmianie siatki).
	player.global_position = pos + Vector3(8.0, 1.2, 8.0)
	player.global_position.y = maxf(terrain.get_height_at(player.global_position.x, player.global_position.z), 0.5) + 1.2


func _setup_environment() -> void:
	environment_node = WorldEnvironment.new()
	environment_node.name = "WorldEnvironment"
	environment_node.environment = load("res://environment/world_environment.tres") as Environment
	add_child(environment_node)
