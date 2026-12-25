class_name CastlePreview
extends Node3D

## Podgląd zamku bez world_map (scenes/tools/castle_preview.tscn): gracz na PlayerSpawn, powrót na ostatnie pewne
## miejsce przy wypadnięciu ze świata. Zamek jest tu instancją scenes/world/fort_castle.tscn.

const FALL_Y: float = -9.0
const SAFE_EVERY_SEC: float = 0.5
const CAMERA_FAR_M: float = 420.0

var player: PlayerController = null
var castle: FortCastle = null
var _safe_spot: Vector3 = Vector3.INF
var _safe_timer: float = 0.0


func _ready() -> void:
	castle = get_node_or_null("FortCastle") as FortCastle
	player = get_node_or_null("Player") as PlayerController
	place_player_at_spawn()
	if player != null and player.fpp_camera != null and player.fpp_camera.camera != null:
		player.fpp_camera.camera.far = CAMERA_FAR_M


func place_player_at_spawn() -> void:
	var spawn := get_node_or_null("PlayerSpawn") as Node3D
	if player == null or spawn == null:
		return
	player.global_position = spawn.global_position + Vector3(0.0, 0.1, 0.0)
	player.rotation.y = spawn.global_rotation.y
	player.velocity = Vector3.ZERO


func _physics_process(delta: float) -> void:
	if player == null:
		return
	var p := player.global_position
	if p.y < global_position.y + FALL_Y:
		player.velocity = Vector3.ZERO
		if _safe_spot.is_finite():
			player.global_position = _safe_spot + Vector3(0.0, 0.3, 0.0)
		else:
			place_player_at_spawn()
		return
	_safe_timer -= delta
	if _safe_timer <= 0.0 and player.is_on_floor():
		_safe_timer = SAFE_EVERY_SEC
		_safe_spot = p
