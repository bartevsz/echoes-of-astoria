class_name StatusEffectSystem
extends Node

## Negatywne efekty na celach (przeciwnicy AI, zwierzęta) z perków Wiary (Perki.md, 22.12):
## - wychłodzenie (lód) i podpalenie (ogień): obrażenia w czasie, % bazowych obrażeń broni na sekundę;
##   nie kumulują się — kolejne trafienie odświeża czas i zostawia wyższe obrażenia na sekundę (zasada 5),
## - spowolnienie (Wychłodzenie, −15% na 5 s): cel z właściwością `status_speed_scale` zwalnia,
## - zamrożenie (2 s): cel przestaje się poruszać i animować (process_mode = DISABLED), zostaje kolizją;
##   bossowie i silniejsi przeciwnicy są odporni (sprawdza PerkCombat).
## Jeden węzeł na scenę (grupa GROUP), niezależny od celów — zamrożenie celu nie zatrzymuje odliczania.
## Obrażenia efektów: cel z metodą apply_status_damage(amount, kind, source) (PlayerController: bez bloku,
## bez i-frames i bez reakcji na cios), inaczej take_hit(amount, id, false, Vector3.ZERO).

signal status_applied(target: Node, kind: StringName)
signal status_damage_dealt(target: Node, kind: StringName, amount: float)

const GROUP := &"status_effect_system"
const TICK_SEC := 0.5
const KIND_FIRE := &"fire"
const KIND_ICE := &"ice"
const KIND_BLEED := &"bleed"
const KIND_SLOW := &"slow"
const KIND_FREEZE := &"freeze"

## instance_id → {target, source, fire, ice, slow, freeze, visuals}
var _entries: Dictionary = {}


static func get_or_create(context: Node) -> StatusEffectSystem:
	if context == null or not context.is_inside_tree():
		return null
	var tree := context.get_tree()
	for n in tree.get_nodes_in_group(GROUP):
		if n is StatusEffectSystem and not n.is_queued_for_deletion():
			return n as StatusEffectSystem
	var sys := StatusEffectSystem.new()
	sys.name = "StatusEffectSystem"
	var parent: Node = tree.current_scene if tree.current_scene != null else tree.root
	parent.add_child(sys)
	return sys


static func find(context: Node) -> StatusEffectSystem:
	if context == null or not context.is_inside_tree():
		return null
	for n in context.get_tree().get_nodes_in_group(GROUP):
		if n is StatusEffectSystem and not n.is_queued_for_deletion():
			return n as StatusEffectSystem
	return null


func _ready() -> void:
	add_to_group(GROUP)
	process_mode = Node.PROCESS_MODE_ALWAYS


static func _is_dead(n: Object) -> bool:
	return n != null and "is_dead" in n and bool(n.get("is_dead"))


func _entry(target: Node, source: Node) -> Dictionary:
	var id := target.get_instance_id()
	if not _entries.has(id):
		_entries[id] = {"target": weakref(target), "source": weakref(source) if source != null else null, "visuals": {}}
	var e: Dictionary = _entries[id]
	if source != null:
		e["source"] = weakref(source)
	return e


## Obrażenia w czasie (KIND_FIRE / KIND_ICE / KIND_BLEED): dps przez duration s. Odświeża czas, nie kumuluje się.
func apply_dot(target: Node, kind: StringName, dps: float, duration: float, source: Node = null) -> void:
	if target == null or not is_instance_valid(target) or _is_dead(target) or dps <= 0.0 or duration <= 0.0:
		return
	var e := _entry(target, source)
	var cur: Dictionary = e.get(kind, {})
	if cur.is_empty():
		_notify(source, target, kind, 0.0)
	e[kind] = {
		"dps": maxf(dps, float(cur.get("dps", 0.0))) if not cur.is_empty() else dps,
		"time_left": duration,
		"tick": float(cur.get("tick", 0.0)),
	}
	_show_visual(target, e, kind)
	status_applied.emit(target, kind)


func apply_slow(target: Node, amount: float, duration: float, source: Node = null) -> void:
	if target == null or not is_instance_valid(target) or _is_dead(target) or amount <= 0.0 or duration <= 0.0:
		return
	var e := _entry(target, source)
	var cur: Dictionary = e.get(KIND_SLOW, {})
	e[KIND_SLOW] = {"amount": maxf(amount, float(cur.get("amount", 0.0))), "time_left": duration}
	_update_speed(target, e)
	status_applied.emit(target, KIND_SLOW)


func apply_freeze(target: Node, duration: float, source: Node = null) -> void:
	if target == null or not is_instance_valid(target) or _is_dead(target) or duration <= 0.0:
		return
	var e := _entry(target, source)
	var cur: Dictionary = e.get(KIND_FREEZE, {})
	if cur.is_empty():
		_notify(source, target, KIND_FREEZE, 0.0)
		e[KIND_FREEZE] = {"time_left": duration, "prev_mode": target.process_mode}
		target.process_mode = Node.PROCESS_MODE_DISABLED
	else:
		cur["time_left"] = maxf(float(cur["time_left"]), duration)
	_update_speed(target, e)
	_show_visual(target, e, KIND_FREEZE)
	status_applied.emit(target, KIND_FREEZE)


func has_status(target: Node, kind: StringName) -> bool:
	if target == null:
		return false
	var e: Dictionary = _entries.get(target.get_instance_id(), {})
	return e.has(kind)


## Cel pod wpływem dowolnego negatywnego efektu (Koncentracja C3).
func has_any(target: Node) -> bool:
	if target == null:
		return false
	var e: Dictionary = _entries.get(target.get_instance_id(), {})
	for k: StringName in [KIND_FIRE, KIND_ICE, KIND_BLEED, KIND_SLOW, KIND_FREEZE]:
		if e.has(k):
			return true
	return false


func is_frozen(target: Node) -> bool:
	return has_status(target, KIND_FREEZE)


func active_count() -> int:
	return _entries.size()


func clear(target: Node) -> void:
	if target == null:
		return
	var id := target.get_instance_id()
	if not _entries.has(id):
		return
	_finish_entry(id, _entries[id])
	_entries.erase(id)


func _physics_process(delta: float) -> void:
	if _entries.is_empty():
		return
	var gone: Array[int] = []
	for id: int in _entries:
		var e: Dictionary = _entries[id]
		var t: Node = (e["target"] as WeakRef).get_ref()
		if t == null or not is_instance_valid(t) or not t.is_inside_tree() or _is_dead(t):
			gone.append(id)
			continue
		var src: Node = (e["source"] as WeakRef).get_ref() if e["source"] != null else null
		for kind: StringName in [KIND_FIRE, KIND_ICE, KIND_BLEED]:
			if not e.has(kind):
				continue
			var d: Dictionary = e[kind]
			var step := minf(delta, float(d["time_left"]))
			d["time_left"] = float(d["time_left"]) - delta
			d["tick"] = float(d["tick"]) + step
			if float(d["tick"]) >= TICK_SEC or float(d["time_left"]) <= 0.0:
				var amount := float(d["dps"]) * float(d["tick"])
				d["tick"] = 0.0
				_deal(t, amount, kind, src)
				if not is_instance_valid(t) or _is_dead(t):
					break
			if float(d["time_left"]) <= 0.0:
				e.erase(kind)
				_hide_visual(e, kind)
		if not is_instance_valid(t) or _is_dead(t):
			gone.append(id)
			continue
		if e.has(KIND_SLOW):
			e[KIND_SLOW]["time_left"] = float(e[KIND_SLOW]["time_left"]) - delta
			if float(e[KIND_SLOW]["time_left"]) <= 0.0:
				e.erase(KIND_SLOW)
				_update_speed(t, e)
		if e.has(KIND_FREEZE):
			e[KIND_FREEZE]["time_left"] = float(e[KIND_FREEZE]["time_left"]) - delta
			if float(e[KIND_FREEZE]["time_left"]) <= 0.0:
				_unfreeze(t, e)
		if not (e.has(KIND_FIRE) or e.has(KIND_ICE) or e.has(KIND_BLEED) or e.has(KIND_SLOW) or e.has(KIND_FREEZE)):
			gone.append(id)
	for id in gone:
		if _entries.has(id):
			_finish_entry(id, _entries[id])
			_entries.erase(id)


func _deal(target: Node, amount: float, kind: StringName, source: Node) -> void:
	if amount <= 0.0:
		return
	var was_alive := not _is_dead(target)
	var hp_before := float(target.get("current_hp")) if "current_hp" in target else -1.0
	if target.has_method("apply_status_damage"):
		target.call("apply_status_damage", amount, kind, source)
	elif target.has_method("take_hit"):
		var att_id := int(source.get("attacker_id")) if source != null and "attacker_id" in source else 1
		target.call("take_hit", amount, att_id, false, Vector3.ZERO)
	status_damage_dealt.emit(target, kind, amount)
	# HUD: tylko faktycznie zabrane HP (cel nietykalny nie pokazuje liczby).
	var lost := amount if hp_before < 0.0 or not is_instance_valid(target) else hp_before - float(target.get("current_hp"))
	if lost > 0.0:
		_notify(source, target, kind, lost)
	if was_alive and is_instance_valid(target) and _is_dead(target) and source is PlayerController:
		PerkCombat.on_target_killed(source as PlayerController, target)


## Przekazuje efekt do kontrolera broni sprawcy (sygnał elemental_damage dla HUD).
static func _notify(source: Node, target: Node, kind: StringName, amount: float) -> void:
	if source == null or not is_instance_valid(source) or not ("weapon_controller" in source):
		return
	var wc: Node = source.get("weapon_controller")
	if wc != null and is_instance_valid(wc) and wc.has_signal("elemental_damage"):
		wc.emit_signal("elemental_damage", target, kind, amount)


func _unfreeze(target: Node, e: Dictionary) -> void:
	var f: Dictionary = e.get(KIND_FREEZE, {})
	if f.is_empty():
		return
	target.process_mode = int(f.get("prev_mode", Node.PROCESS_MODE_INHERIT)) as Node.ProcessMode
	e.erase(KIND_FREEZE)
	_hide_visual(e, KIND_FREEZE)
	_update_speed(target, e)


func _finish_entry(_id: int, e: Dictionary) -> void:
	var t: Node = (e["target"] as WeakRef).get_ref()
	if t != null and is_instance_valid(t):
		if e.has(KIND_FREEZE):
			t.process_mode = int((e[KIND_FREEZE] as Dictionary).get("prev_mode", Node.PROCESS_MODE_INHERIT)) as Node.ProcessMode
		if "status_speed_scale" in t:
			t.set("status_speed_scale", 1.0)
	for k: StringName in (e["visuals"] as Dictionary).keys():
		_hide_visual(e, k)


func _update_speed(target: Node, e: Dictionary) -> void:
	if not ("status_speed_scale" in target):
		return
	var scale := 1.0
	if e.has(KIND_SLOW):
		scale *= 1.0 - clampf(float(e[KIND_SLOW]["amount"]), 0.0, 1.0)
	if e.has(KIND_FREEZE):
		scale = 0.0
	target.set("status_speed_scale", scale)


# --- wygląd: płomienie, szron, skorupa lodu ------------------------------------------------------

func _show_visual(target: Node, e: Dictionary, kind: StringName) -> void:
	if not (target is Node3D) or DisplayServer.get_name() == "headless":
		return
	var vis: Dictionary = e["visuals"]
	if vis.has(kind) and is_instance_valid(vis[kind]):
		return
	var node: Node3D = null
	match kind:
		KIND_FIRE:
			node = _make_particles(Color(1.0, 0.45, 0.08), Color(1.0, 0.85, 0.3), 26, 0.6, 1.6)
		KIND_ICE:
			node = _make_particles(Color(0.55, 0.8, 1.0), Color(0.9, 0.97, 1.0), 14, 1.1, 0.35)
		KIND_BLEED:
			node = _make_particles(Color(0.55, 0.02, 0.02), Color(0.3, 0.0, 0.0), 12, 0.9, -0.6)
		KIND_FREEZE:
			node = _make_ice_shell(target as Node3D)
	if node == null:
		return
	node.process_mode = Node.PROCESS_MODE_ALWAYS
	(target as Node3D).add_child(node)
	vis[kind] = node


func _hide_visual(e: Dictionary, kind: StringName) -> void:
	var vis: Dictionary = e["visuals"]
	if vis.has(kind):
		var n: Variant = vis[kind]
		if n != null and is_instance_valid(n):
			(n as Node).queue_free()
		vis.erase(kind)


## Zasoby efektów wspólne dla wszystkich celów (bez nowej tekstury i materiału przy każdym nałożeniu).
static var _ramps: Dictionary = {}
static var _soft_quad: QuadMesh = null
static var _ice_material: StandardMaterial3D = null


static func particle_ramp(c0: Color, c1: Color) -> Gradient:
	var key := [c0, c1]
	var grad: Gradient = _ramps.get(key)
	if grad == null:
		grad = Gradient.new()
		grad.set_color(0, c1)
		grad.set_color(1, Color(c0.r, c0.g, c0.b, 0.0))
		_ramps[key] = grad
	return grad


## Kwadrat z miękkim okrągłym punktem (wcześniej kwadraty 1 m zasłaniały cel).
static func soft_quad() -> QuadMesh:
	if _soft_quad != null:
		return _soft_quad
	var mesh := QuadMesh.new()
	mesh.size = Vector2(1.0, 1.0)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.billboard_keep_scale = true
	var soft := GradientTexture2D.new()
	soft.fill = GradientTexture2D.FILL_RADIAL
	soft.fill_from = Vector2(0.5, 0.5)
	soft.fill_to = Vector2(0.5, 0.0)
	var sg := Gradient.new()
	sg.set_color(0, Color(1, 1, 1, 1))
	sg.set_color(1, Color(1, 1, 1, 0))
	soft.gradient = sg
	mat.albedo_texture = soft
	mat.vertex_color_use_as_albedo = true
	mesh.material = mat
	_soft_quad = mesh
	return mesh


static func ice_material() -> StandardMaterial3D:
	if _ice_material != null:
		return _ice_material
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.72, 0.88, 1.0, 0.38)
	mat.roughness = 0.08
	mat.metallic_specular = 0.9
	mat.rim_enabled = true
	mat.rim = 0.6
	mat.emission_enabled = true
	mat.emission = Color(0.25, 0.45, 0.7)
	mat.emission_energy_multiplier = 0.35
	_ice_material = mat
	return mat


func _make_particles(c0: Color, c1: Color, amount: int, lifetime: float, rise: float) -> Node3D:
	var p := CPUParticles3D.new()
	p.name = "StatusParticles"
	p.amount = amount
	p.lifetime = lifetime
	p.position = Vector3(0.0, 0.9, 0.0)
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(0.28, 0.6, 0.28)
	p.direction = Vector3.UP
	p.spread = 25.0
	p.gravity = Vector3(0.0, rise, 0.0)
	p.initial_velocity_min = 0.2
	p.initial_velocity_max = 0.6
	p.scale_amount_min = 0.05
	p.scale_amount_max = 0.12
	p.color_ramp = particle_ramp(c0, c1)
	p.mesh = soft_quad()
	p.emitting = true
	return p


func _make_ice_shell(target: Node3D) -> Node3D:
	var h := 1.8
	var r := 0.45
	if "collider_height" in target:
		h = maxf(float(target.get("collider_height")) + 0.2, 0.6)
		r = maxf(float(target.get("collider_radius")) + 0.12, 0.3)
	var mi := MeshInstance3D.new()
	mi.name = "IceShell"
	var cap := CapsuleMesh.new()
	cap.radius = r
	cap.height = maxf(h, r * 2.0 + 0.01)
	mi.mesh = cap
	mi.position = Vector3(0.0, h * 0.5, 0.0)
	mi.material_override = ice_material()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi
