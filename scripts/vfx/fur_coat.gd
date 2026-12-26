class_name FurCoat
extends Node3D

## Futro zwierzęcia: dwie dodatkowe siatki na tym samym szkielecie (powłoki i kosmyki), LOD z odległości
## i prosta sprężyna bezwładności sterująca parametrami instancji. Po śmierci ruch wygasa, futro zostaje.
## Ustawienia: data/fur_hair.json. Bez alokacji w _process.

const DATA_PATH := "res://data/fur_hair.json"
const SHELL_SHADER := "res://shaders/fur_shell.gdshader"
const FIN_SHADER := "res://shaders/fur_fin.gdshader"
const NOISE_PATH := "res://assets/textures/fur/fur_noise.png"
const TUFT_PATH := "res://assets/textures/fur/fur_tuft.png"
const STIFFNESS := 11.0 ## częstość własna włosa [rad/s]
const DAMPING := 0.32
const STEP := 1.0 / 90.0
const TELEPORT_M := 1.2
const MAX_SWAY := 0.75

enum Tier { OFF, FULL, HALF }

static var quality_override: String = ""
static var _data: Dictionary = {}
static var _materials: Dictionary = {}
## Wszystkie wywołania attach(), by zmiana jakości w trakcie gry przebudowała futro: [aktor, model, gatunek].
static var _attached: Array = []

var shell: MeshInstance3D = null
var fins: MeshInstance3D = null
var tier: int = -1
var sway: Vector3 = Vector3.ZERO ## ugięcie w świecie
var sway_vel: Vector3 = Vector3.ZERO
var omega: float = 0.0
var omega_vel: float = 0.0
var bristle: float = 0.0
var wet: float = 0.0
var settled: bool = false

var _actor: WildlifeActor = null
var _full_mat: ShaderMaterial = null
var _half_mat: ShaderMaterial = null
var _lod: Dictionary = {}
var _prev_pos: Vector3 = Vector3.ZERO
var _prev_vel: Vector3 = Vector3.ZERO
var _prev_yaw: float = 0.0
var _has_prev: bool = false
var _dead_time: float = 0.0
var _state := Vector4(0.0, 0.0, 1.0, 0.0)


static func data() -> Dictionary:
	if _data.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
		if parsed is Dictionary:
			_data = parsed
	return _data


static func quality() -> String:
	return quality_override if not quality_override.is_empty() else String(data().get("quality", "off"))


static func clear_caches() -> void:
	_data = {}
	_materials.clear()
	FurMesh.clear_cache()


## Dokłada futro do modelu zwierzęcia; null, gdy gatunek go nie ma albo jakość = off.
static func attach(actor: WildlifeActor, rig: Node3D, species: StringName) -> FurCoat:
	_attached.append([weakref(actor), weakref(rig), species])
	var parts := _prepare(rig, species)
	if parts.is_empty():
		return null
	var mi: MeshInstance3D = parts["source"]
	var built: Dictionary = parts["built"]
	var mats: Array = parts["materials"]
	var coat := FurCoat.new()
	coat.name = "FurCoat"
	coat._actor = actor
	coat._lod = data().get("lod", {})
	coat._full_mat = mats[0]
	coat._half_mat = mats[1]
	coat.shell = _instance(mi, built["shell"], "FurShells")
	var fin_mesh := built["fins"] as ArrayMesh
	if fin_mesh.get_surface_count() > 0:
		coat.fins = _instance(mi, fin_mesh, "FurFins")
		coat.fins.material_override = mats[2]
	actor.add_child(coat)
	coat.set_tier(Tier.OFF)
	return coat


## Po zmianie quality_override: zdejmuje futro i zakłada je w nowej jakości.
static func refresh_all() -> void:
	var list := _attached
	_attached = []
	for row: Array in list:
		var actor := (row[0] as WeakRef).get_ref() as WildlifeActor
		var rig := (row[1] as WeakRef).get_ref() as Node3D
		if actor == null or rig == null:
			continue
		var old := actor.fur
		if old != null and is_instance_valid(old):
			for mi in old.instances():
				if mi != null and is_instance_valid(mi):
					mi.get_parent().remove_child(mi)
					mi.queue_free()
			old.get_parent().remove_child(old)
			old.queue_free()
		actor.fur = attach(actor, rig, row[2])
	StrawCoat.refresh_all()  # stogi korzystają z tego samego przełącznika jakości


## Przy wczytaniu świata: buduje siatki i materiały gatunku (ok. 150 ms na wilka) i pokazuje je silnikowi
## na modelu rozgrzewkowym (PerfPrewarm), żeby pierwsze zwierzę w grze nie zacinało klatki.
static func prewarm(rig: Node3D, species: StringName) -> bool:
	var parts := _prepare(rig, species)
	if parts.is_empty():
		return false
	var mi: MeshInstance3D = parts["source"]
	var built: Dictionary = parts["built"]
	var mats: Array = parts["materials"]
	for k in 2:
		var shell_mi := _instance(mi, built["shell"], "FurPrewarmShells%d" % k)
		shell_mi.material_override = mats[k]
		shell_mi.visible = true
	var fin_mesh := built["fins"] as ArrayMesh
	if fin_mesh.get_surface_count() > 0:
		var fin_mi := _instance(mi, fin_mesh, "FurPrewarmFins")
		fin_mi.material_override = mats[2]
		fin_mi.visible = true
	return true


## Wspólna dla gatunku część: model źródłowy, siatki futra i materiały (z pamięci, gdy już są).
static func _prepare(rig: Node3D, species: StringName) -> Dictionary:
	var q := quality()
	var level: Dictionary = data().get("levels", {}).get(q, {})
	var profile: Dictionary = data().get("species", {}).get(String(species), {})
	if level.is_empty() or profile.is_empty():
		return {}
	var meshes := rig.find_children("*", "MeshInstance3D", true, false)
	if meshes.is_empty():
		return {}
	var mi := meshes[0] as MeshInstance3D
	var skeleton := mi.get_node_or_null(mi.skeleton) as Skeleton3D
	var built := FurMesh.build(mi, skeleton, profile)
	if built.is_empty():
		return {}
	var key := "%s|%s" % [species, q]
	if not _materials.has(key):
		var layers := int(level.get("layers", 8))
		var src := built["material"] as BaseMaterial3D
		var albedo: Texture2D = src.albedo_texture if src != null else null
		var normal: Texture2D = src.normal_texture if src != null else null
		@warning_ignore("integer_division")
		_materials[key] = [_shell_chain(layers, 1, profile, albedo, normal), _shell_chain(layers, 2, profile, albedo, normal),
				_fin_material(profile, albedo, normal)]
	return {"source": mi, "built": built, "materials": _materials[key]}


static func _instance(source: MeshInstance3D, mesh: ArrayMesh, node_name: String) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.skin = source.skin
	mi.transform = source.transform
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = source.mesh.get_aabb().grow(0.35)
	source.get_parent().add_child(mi)
	mi.skeleton = source.skeleton
	mi.visible = false
	return mi


## Łańcuch next_pass od warstwy zewnętrznej (rysowanej pierwszej, oszczędza fragmenty) do nasady.
static func _shell_chain(layers: int, step: int, profile: Dictionary, albedo: Texture2D, normal: Texture2D) -> ShaderMaterial:
	var shader := load(SHELL_SHADER) as Shader
	var head: ShaderMaterial = null
	var tail: ShaderMaterial = null
	var priority := 0
	var i := layers
	while i >= 1:
		if step == 1 or i % 2 == 0:
			var m := ShaderMaterial.new()
			m.shader = shader
			m.render_priority = priority
			_common_params(m, profile, albedo, normal)
			m.set_shader_parameter("noise_tex", load(NOISE_PATH))
			m.set_shader_parameter("layer", float(i) / float(layers))
			m.set_shader_parameter("odd_layer", 1.0 if i % 2 == 1 else 0.0)
			priority += 1
			if head == null:
				head = m
			else:
				tail.next_pass = m
			tail = m
		i -= 1
	return head


static func _fin_material(profile: Dictionary, albedo: Texture2D, normal: Texture2D) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(FIN_SHADER) as Shader
	_common_params(m, profile, albedo, normal)
	m.set_shader_parameter("tuft_tex", load(TUFT_PATH))
	return m


static func _common_params(m: ShaderMaterial, profile: Dictionary, albedo: Texture2D, normal: Texture2D) -> void:
	m.set_shader_parameter("albedo_tex", albedo)
	m.set_shader_parameter("normal_tex", normal)
	m.set_shader_parameter("tip_tint", float(profile.get("tip_tint", 1.25)))
	m.set_shader_parameter("root_tint", float(profile.get("root_tint", 0.7)))


func instances() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = [shell]
	if fins != null:
		out.append(fins)
	return out


## Szarpnięcie od ciosu lub trafienia (kierunek w świecie).
func impulse(world_dir: Vector3, strength: float = 1.0) -> void:
	if world_dir.length_squared() < 0.0001:
		return
	sway_vel -= world_dir.normalized() * 3.5 * strength
	settled = false


func set_tier(next: int) -> void:
	if next == tier:
		return
	tier = next
	if shell != null:
		shell.visible = tier != Tier.OFF
		shell.material_override = _half_mat if tier == Tier.HALF else _full_mat
	if fins != null:
		fins.visible = tier != Tier.OFF


func tier_for_distance(distance: float) -> int:
	if distance >= float(_lod.get("end_m", 25.0)):
		return Tier.OFF
	return Tier.FULL if distance < float(_lod.get("half_m", 9.5)) else Tier.HALF


func _process(delta: float) -> void:
	if _actor == null or shell == null or delta <= 0.0 or not _actor.is_visible_in_tree():
		_has_prev = false
		return
	var cam := get_viewport().get_camera_3d()
	var distance := cam.global_position.distance_to(_actor.global_position) if cam != null else 0.0
	set_tier(tier_for_distance(distance))
	if tier == Tier.OFF:
		_has_prev = false
		return
	simulate(delta)
	apply(distance)


## Krok fizyki włosa; wydzielony dla testów.
func simulate(delta: float) -> void:
	var dead := _actor.is_dead
	_dead_time = _dead_time + delta if dead else 0.0
	var pos := _actor.global_position
	var yaw := _actor.global_rotation.y
	delta = minf(delta, 0.1)
	if not _has_prev or pos.distance_squared_to(_prev_pos) > TELEPORT_M * TELEPORT_M:
		_has_prev = true
		_prev_pos = pos
		_prev_vel = Vector3.ZERO
		_prev_yaw = yaw
		sway = Vector3.ZERO
		sway_vel = Vector3.ZERO
		omega = 0.0
		omega_vel = 0.0
		return
	var vel := (pos - _prev_pos) / delta
	var dv := (vel - _prev_vel).limit_length(3.0)
	var dyaw := clampf(wrapf(yaw - _prev_yaw, -PI, PI), -0.6, 0.6)
	_prev_pos = pos
	_prev_vel = vel
	_prev_yaw = yaw
	settled = dead and _dead_time > 2.5
	if settled:
		sway = Vector3.ZERO
		sway_vel = Vector3.ZERO
		omega = 0.0
		omega_vel = 0.0
		return
	# bezwładność: zmiana prędkości i obrót zostawiają końce włosów w tyle
	sway_vel -= dv * 0.9
	omega -= dyaw * 0.8
	var target := (-vel * 0.07).limit_length(0.55)
	var damping := DAMPING if not dead else 1.0
	var left := delta
	while left > 0.0001:
		var h := minf(left, STEP)
		left -= h
		sway_vel += ((target - sway) * STIFFNESS * STIFFNESS - sway_vel * 2.0 * damping * STIFFNESS) * h
		sway += sway_vel * h
		omega_vel += (-omega * STIFFNESS * STIFFNESS - omega_vel * 2.0 * damping * STIFFNESS) * h
		omega += omega_vel * h
	if sway.length_squared() > MAX_SWAY * MAX_SWAY:
		sway = sway.limit_length(MAX_SWAY)
		sway_vel *= 0.5
	omega = clampf(omega, -0.8, 0.8)
	var angry := _actor.fur_aggression()
	bristle = move_toward(bristle, angry, delta * (3.0 if angry > bristle else 0.8))
	wet = maxf(_actor.fur_wetness(), wet - delta / 40.0)


## Nowe życie zwierzęcia z puli: sucha, spokojna sierść bez pędu.
func reset() -> void:
	sway = Vector3.ZERO
	sway_vel = Vector3.ZERO
	omega = 0.0
	omega_vel = 0.0
	bristle = 0.0
	wet = 0.0
	settled = false
	_dead_time = 0.0
	_has_prev = false


func apply(distance: float) -> void:
	var full_m := float(_lod.get("full_m", 8.0))
	var fade_m := float(_lod.get("fade_m", 21.0))
	var end_m := float(_lod.get("end_m", 25.0))
	var thin := 0.0
	if tier == Tier.FULL:
		thin = clampf((distance - full_m) / maxf(float(_lod.get("half_m", 9.5)) - full_m, 0.1), 0.0, 1.0)
	var scale_len := 1.0 - clampf((distance - fade_m) / maxf(end_m - fade_m, 0.1), 0.0, 1.0)
	_state = Vector4(bristle, wet, scale_len, thin)
	var into_mesh := shell.global_transform.basis.orthonormalized().transposed()
	var local_sway := into_mesh * sway
	var local_omega := into_mesh * Vector3(0.0, omega, 0.0)
	shell.set_instance_shader_parameter(&"fur_sway", local_sway)
	shell.set_instance_shader_parameter(&"fur_omega", local_omega)
	shell.set_instance_shader_parameter(&"fur_state", _state)
	if fins != null:
		fins.set_instance_shader_parameter(&"fur_sway", local_sway)
		fins.set_instance_shader_parameter(&"fur_omega", local_omega)
		fins.set_instance_shader_parameter(&"fur_state", _state)
