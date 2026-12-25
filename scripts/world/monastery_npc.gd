class_name MonasteryNpc
extends NpcActor

## NpcActor na stałym stanowisku: jedno zachowanie (z markera) zamiast losowania, spacer po zadanych punktach.

const PAUSE_S := Vector2(2.0, 6.0)
const WALK_CLIP := "Walk_Formal"
const WALK_SPEED_MPS: float = 1.0

var fixed_behavior: Behavior = Behavior.TALK
var clip_pool: Array = []
## Punkty spaceru w układzie rodzica.
var path: Array[Vector3] = []

var _next: int = 0
var _pause: float = 0.0


func _pick_behavior() -> void:
	behavior = fixed_behavior
	_time_left = INF
	match behavior:
		Behavior.WANDER:
			_move_clip = WALK_CLIP
			_speed = WALK_SPEED_MPS * rng.randf_range(0.9, 1.05)
			_target = path[0] if not path.is_empty() else position
			_play(_move_clip, true)
		Behavior.SIT:
			_sit_phase = 0
			_play("Sitting_Enter", false)
		_:
			_loop_pool = clip_pool if not clip_pool.is_empty() else LOOP_CLIPS[behavior]
			_play(_loop_pool[rng.randi() % _loop_pool.size()], true)


func tick(delta: float, listener_pos: Vector3 = Vector3.INF) -> void:
	if behavior == Behavior.WANDER and _pause > 0.0:
		_pause -= delta
		if _pause <= 0.0:
			_play(_move_clip, false)
		elif not anim.is_playing():
			_play("Idle", false)
		return
	super.tick(delta, listener_pos)


func _resume_move_clip() -> String:
	return "Idle" if _pause > 0.0 else _move_clip


## NpcActor woła to po dojściu do celu: następny punkt i chwila postoju.
func _new_target() -> void:
	if path.is_empty():
		_target = position
		return
	_next = (_next + 1) % path.size()
	_target = path[_next]
	_pause = rng.randf_range(PAUSE_S.x, PAUSE_S.y)
	_play("Idle", false)
