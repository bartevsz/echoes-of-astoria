extends Control

## Paski życia nad głowami przeciwników w walce (claude/hud.md, sekcja 1): EnemyCombatant, ArenaMonster,
## atakujące zwierzęta (metoda is_in_combat() celu) oraz cele świeżo trafione przez gracza. Znikają płynnie po
## walce; ograniczone odległością i zasłaniane przez świat (promień od kamery). Cel schowany pod ziemią albo wodą
## (is_concealed) nie zdradza się paskiem: gaśnie on razem z zanurzeniem i wraca po wynurzeniu.

const ForgedBar := preload("res://scripts/ui/forged_bar.gd")

const MAX_DISTANCE := 28.0
const HIT_LINGER_SEC := 4.0
const FADE_IN_SEC := 0.15
const FADE_OUT_SEC := 0.7
const CONCEAL_SEC := 0.35
const CHECK_SEC := 0.1
const BAR_SIZE := Vector2(86.0, 7.0)

## instance_id → {target: WeakRef, bar, alpha, wanted, linger, occluded}
var bars: Dictionary = {}
var player: Node3D = null
var _check_t: float = 0.0


func _init() -> void:
	name = "EnemyBars"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


## Gracz trafił cel: pasek widoczny przez chwilę także poza trybem walki celu.
func note_hit(target: Node) -> void:
	if target == null or not is_instance_valid(target) or not (target is Node3D) or not ("max_hp" in target):
		return
	_entry(target)["linger"] = HIT_LINGER_SEC


func bar_for(target: Node) -> ProgressBar:
	var e: Dictionary = bars.get(target.get_instance_id(), {})
	return e.get("bar") as ProgressBar


func is_bar_shown(target: Node) -> bool:
	var b := bar_for(target)
	return b != null and b.visible and b.modulate.a > 0.01


func _entry(target: Node) -> Dictionary:
	var id := target.get_instance_id()
	if not bars.has(id):
		var bar := ForgedBar.new()
		bar.segments = 4
		bar.rivets = false
		bar.warn_ratio = 0.0
		bar.size = BAR_SIZE
		bar.visible = false
		bar.modulate.a = 0.0
		add_child(bar)
		bars[id] = {"target": weakref(target), "bar": bar, "alpha": 0.0, "wanted": false, "linger": 0.0, "occluded": false}
	return bars[id]


static func head_position(n: Node3D) -> Vector3:
	var h := 2.0
	if "collider_height" in n:
		h = float(n.get("collider_height")) + 0.35
	elif "kind_cfg" in n:
		var cfg := n.get("kind_cfg") as Dictionary
		h = float(cfg.get("bar_height", float(cfg.get("capsule_height", 1.7)) + 0.3))
		var body := n.get("visual") as Node3D
		if body != null:
			h += clampf(body.position.y, -1.6, 0.3)  # pasek schodzi z ciałem (przysiad, zanurzenie)
	return n.global_position + Vector3(0.0, h, 0.0)


func advance(delta: float) -> void:
	if not is_inside_tree():
		return
	_check_t -= delta
	var check := _check_t <= 0.0
	if check:
		_check_t = CHECK_SEC
		for n in get_tree().get_nodes_in_group(&"enemies"):
			if n is Node3D and n.has_method("is_in_combat") and bool(n.call("is_in_combat")):
				_entry(n)
	var cam := get_viewport().get_camera_3d()
	for id: int in bars.keys():
		var e: Dictionary = bars[id]
		var bar := e["bar"] as ProgressBar
		var t: Node3D = (e["target"] as WeakRef).get_ref() as Node3D
		if t == null or not t.is_inside_tree():
			bar.queue_free()
			bars.erase(id)
			continue
		e["linger"] = maxf(0.0, float(e["linger"]) - delta)
		var alive := not ("is_dead" in t and bool(t.get("is_dead")))
		var fighting := float(e["linger"]) > 0.0 or (t.has_method("is_in_combat") and bool(t.call("is_in_combat")))
		var near := player == null or not is_instance_valid(player) or player.global_position.distance_to(t.global_position) <= MAX_DISTANCE
		var concealed := t.has_method("is_concealed") and bool(t.call("is_concealed"))
		e["wanted"] = alive and fighting and near and t.visible and not concealed
		if "max_hp" in t:
			bar.max_value = maxf(float(t.get("max_hp")), 0.001)
			bar.value = clampf(float(t.get("current_hp")), 0.0, bar.max_value)
		var on_screen := false
		if cam != null:
			var head := head_position(t)
			if not cam.is_position_behind(head):
				var p := cam.unproject_position(head)
				on_screen = Rect2(Vector2.ZERO, size).has_point(p)
				bar.position = p - Vector2(BAR_SIZE.x * 0.5, BAR_SIZE.y)
			if check and bool(e["wanted"]):
				e["occluded"] = _occluded(cam, t, head)
		var shown := bool(e["wanted"]) and not bool(e["occluded"])
		var alpha := move_toward(float(e["alpha"]), 1.0 if shown else 0.0, delta / (FADE_IN_SEC if shown else (CONCEAL_SEC if concealed else FADE_OUT_SEC)))
		e["alpha"] = alpha
		bar.modulate.a = alpha
		bar.visible = alpha > 0.0 and on_screen
		if alpha <= 0.0 and not bool(e["wanted"]):
			bar.queue_free()
			bars.erase(id)


func _occluded(cam: Camera3D, target: Node3D, head: Vector3) -> bool:
	var exclude: Array[RID] = []
	for n: Variant in [player, target]:
		if n is CollisionObject3D and is_instance_valid(n):
			exclude.append((n as CollisionObject3D).get_rid())
	var q := PhysicsRayQueryParameters3D.create(cam.global_position, head, 1, exclude)
	return not cam.get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func _process(delta: float) -> void:
	advance(delta)
