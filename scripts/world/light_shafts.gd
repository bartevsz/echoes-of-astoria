class_name LightShafts
extends Node3D

## Snopy i stożki światła od pochodni, świec, latarni i okien (dokładane w grze przez WorldMapWorld, bez zapisu
## sceny). Rodzaje źródeł i ich strojenie: data/world/light_shafts.json. Rysuje je shaders/light_shaft.gdshader.
## Świeci najwyżej `limit` snopów wybieranych po odległości i widoczności, z płynnym przejściem.
## Słońce i okna klasztoru obsługuje SunRays; tu są źródła, których tam nie ma.
## TODO(blocker: B281): okna zamku nie przepuszczają słońca do wnętrza (słońce stoi niemal równolegle do ścian
## z oknami), więc snopy dzienne są udawane i przycina je tylko geometria przed nimi, nie cień.

const DATA := "res://data/world/light_shafts.json"
const SHADER := "res://shaders/light_shaft.gdshader"
const PLAN := "res://data/world/castle_plan.json"
const TICK_SEC: float = 0.2
## Ściana zamku: okno leży najdalej tyle za obrysem pokoju.
const WALL_M: float = 1.1

@export var enabled: bool = true:
	set(value):
		enabled = value
		for s in shafts:
			if not value:
				(s["mesh"] as MeshInstance3D).visible = false
				s["level"] = 0.0
			var light := s["light"] as OmniLight3D
			if light != null:
				light.light_volumetric_fog_energy = float(s["fog_on"] if value else s["fog_off"])

var config: Dictionary = {}
var shafts: Array[Dictionary] = []   # mesh, material, kind, light (może null), at, level, on, strength
var _noise: NoiseTexture3D = null
var _box: ArrayMesh = null
var _timer: float = 0.0


func _ready() -> void:
	config = read_config()
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.11
	noise.seed = 2026
	_noise = NoiseTexture3D.new()
	_noise.width = 32
	_noise.height = 32
	_noise.depth = 32
	_noise.seamless = true
	_noise.noise = noise
	_box = _unit_box()


static func read_config() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(DATA)) as Dictionary


## Rodzaj źródła dla ścieżki węzła światła; "" = bez snopa.
static func kind_of(path: String, cfg: Dictionary) -> String:
	for rule: Dictionary in cfg["zrodla"]:
		if path.matchn(String(rule["wzor"])):
			return String(rule["rodzaj"])
	return ""


## Zbiera światła pod `root` i okna zamku `castle` (może być null).
func build(root: Node, castle: Node3D) -> void:
	for n: Node in root.find_children("*", "OmniLight3D", true, false):
		var kind := kind_of(String(root.get_path_to(n)), config)
		if not kind.is_empty():
			_add_cone(n as OmniLight3D, kind)
	if castle != null:
		_add_windows(castle)


func _add_cone(light: OmniLight3D, kind: String) -> void:
	var k: Dictionary = config["rodzaje"][kind]
	var d: Array = k["kierunek"]
	var parent := light.get_parent() as Node3D
	var basis_of := parent.global_transform.basis.orthonormalized() if parent != null else Basis.IDENTITY
	var axis := (basis_of * Vector3(d[0], d[1], d[2])).normalized()
	var side := axis.cross(Vector3.FORWARD if absf(axis.z) < 0.9 else Vector3.RIGHT).normalized()
	var r1 := float(k["r1"])
	var length := float(k["dlugosc"])
	# Lokalne -Y sześcianu idzie wzdłuż osi snopa.
	var xf := Transform3D(Basis(side * r1, -axis * length, side.cross(-axis) * r1), light.global_position)
	var fog_before := light.light_volumetric_fog_energy
	light.light_volumetric_fog_energy = float(k.get("energia_mgly", fog_before))
	var start := float(k["r0"]) / r1
	_add(kind, k, xf, Vector2(start, start), false, Color(String(k["barwa"])), float(k["sila"]), light)
	shafts[-1]["fog_off"] = fog_before
	shafts[-1]["fog_on"] = light.light_volumetric_fog_energy


func _add_windows(castle: Node3D) -> void:
	var plan := JSON.parse_string(FileAccess.get_file_as_string(PLAN)) as Dictionary
	var k: Dictionary = config["rodzaje"]["okno_dzien"]
	var sun := get_node_or_null("../Sun") as DirectionalLight3D
	var to_sun := Vector3.UP
	if sun != null:
		to_sun = castle.global_transform.basis.orthonormalized().inverse() * sun.global_transform.basis.z.normalized()
	for w: Dictionary in plan["okna"]:
		# Okna wież są opisane kątem, nie punktem (etap 2).
		if not w.has("x"):
			continue
		var found := window_room(w, plan["pokoje"])
		if found.is_empty():
			continue
		# Układ zamku w Godot: plan (x, y, z) -> (x, z, -y).
		var n: Vector2 = found["inward"]
		var inward := Vector3(n.x, 0.0, -n.y)
		var at2: Vector2 = found["at"]
		var half := Vector2(float(w["szer"]) * 0.5, float(w["wys"]) * 0.5)
		var at := Vector3(at2.x, float(w["z"]) + half.y, -at2.y)
		var lit := maxf(0.0, to_sun.dot(-inward))
		var across := inward.cross(Vector3.UP)
		var ray := (inward + across * across.dot(-to_sun) * float(k["skos_slonca"]) + Vector3.DOWN * float(k["opad"])).normalized()
		# Snop nie dłuższy niż droga do podłogi.
		var length := minf(float(k["dlugosc"]), (at.y - float(found["floor"])) / maxf(-ray.y, 0.05) + half.y)
		var grow := float(k["rozszerzenie"])
		var local := Transform3D(Basis(across * half.x * grow, -ray * length, Vector3.UP * half.y * grow), at)
		var color := Color(String(k["barwa"])).lerp(Color(String(k["barwa_sloneczna"])), lit)
		var strength := float(k["sila"]) * (0.8 + 0.6 * lit)
		_add("okno_dzien", k, castle.global_transform * local, Vector2(1.0, 1.0) / grow, true, color, strength, null)


## Pokój, do którego okno wpuszcza światło: {at: punkt na licu od środka, inward: kierunek do wnętrza, floor}.
static func window_room(w: Dictionary, rooms: Array) -> Dictionary:
	var p := Vector2(float(w["x"]), float(w["y"]))
	for room: Dictionary in rooms:
		# Wieże (okrągłe) i cysterna (ośmiokąt) nie mają prostokąta: te okna dojdą w etapie 2.
		if not room.has("prostokat"):
			continue
		var r: Array = room["prostokat"]
		var z := float(w["z"])
		if z < float(room["z"]) or z >= float(room["z"]) + float(room["wysokosc"]):
			continue
		var at := Vector2(clampf(p.x, r[0], r[2]), clampf(p.y, r[1], r[3]))
		var gap := p.distance_to(at)
		var along_wall := is_equal_approx(at.x, p.x) or is_equal_approx(at.y, p.y)
		if gap > 0.05 and gap <= WALL_M and along_wall:
			return {"at": at, "inward": (at - p) / gap, "floor": float(room["z"]), "room": room["id"]}
	return {}


func _add(kind: String, k: Dictionary, xf: Transform3D, start: Vector2, rect: bool, color: Color, strength: float,
		light: OmniLight3D) -> void:
	var mat := ShaderMaterial.new()
	mat.shader = load(SHADER) as Shader
	mat.set_shader_parameter("dust_noise", _noise)
	mat.set_shader_parameter("shaft_color", color)
	mat.set_shader_parameter("half_start", start)
	mat.set_shader_parameter("rect", 1.0 if rect else 0.0)
	mat.set_shader_parameter("beams", float(k["pasma"]))
	mat.set_shader_parameter("beam_contrast", float(k["kontrast"]))
	mat.set_shader_parameter("strength", 0.0)
	mat.set_shader_parameter("fade_out", float(k.get("zanik_od", 0.35)))
	mat.set_shader_parameter("peak", float(k.get("szczyt", 0.2)))
	mat.set_shader_parameter("fade_in", float(k.get("wejscie", 0.16)))
	mat.set_shader_parameter("steps", int(k.get("kroki", 8)))
	var mesh := MeshInstance3D.new()
	mesh.name = "Snop_%s_%d" % [kind, shafts.size()]
	mesh.mesh = _box
	mesh.material_override = mat
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mesh.visible = false
	add_child(mesh)
	mesh.global_transform = xf
	var center := xf * Vector3(0.0, -0.5, 0.0)
	var radius := maxf(xf.basis.y.length() * 0.5, maxf(xf.basis.x.length(), xf.basis.z.length()))
	shafts.append({"mesh": mesh, "material": mat, "kind": kind, "light": light, "at": center, "radius": radius,
		"level": 0.0, "on": false, "strength": strength, "energy": 0.0})


static func _unit_box() -> ArrayMesh:
	var box := BoxMesh.new()
	box.size = Vector3(2.0, 1.0, 2.0)
	var arrays := box.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in verts.size():
		verts[i] += Vector3(0.0, -0.5, 0.0)
	arrays[Mesh.ARRAY_VERTEX] = verts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## Czy źródło w ogóle świeci (zamek gasi dalekie światła).
static func source_lit(s: Dictionary) -> bool:
	var light := s["light"] as OmniLight3D
	return light == null or (light.is_visible_in_tree() and light.light_energy > 0.02)


## Wybór `limit` najbliższych snopów widocznych z kamery.
func choose(eye: Vector3, forward: Vector3) -> void:
	var order: Array[Dictionary] = []
	for s in shafts:
		s["on"] = false
		var to: Vector3 = (s["at"] as Vector3) - eye
		var d := to.length()
		if d - float(s["radius"]) > float(config["zasieg_m"]) or not source_lit(s):
			continue
		# Za plecami i poza bryłą: nie ma czego rysować. Inne piętro liczy się jak dalsze.
		if to.dot(forward) < -float(s["radius"]):
			continue
		# Okna rysują się tylko z bliska i z tego samego piętra (dalej i tak zasłaniają je mury).
		if s["light"] == null and (absf(to.y) > 6.0 or Vector2(to.x, to.z).length() > float(config["zasieg_okien_m"])):
			continue
		s["d"] = d + absf(to.y) * 1.5
		order.append(s)
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["d"] < b["d"])
	# Okna mają osobny, mniejszy limit: zajmują dużo ekranu i to one kosztują najwięcej.
	var used := 0
	var windows := 0
	for s in order:
		if used >= int(config["limit"]):
			break
		if s["light"] == null and s["kind"] == "okno_dzien":
			if windows >= int(config["limit_okien"]):
				continue
			windows += 1
		s["on"] = true
		used += 1


func update(delta: float, camera: Camera3D) -> void:
	if camera == null or not enabled:
		return
	var eye := camera.global_position
	_timer -= delta
	if _timer <= 0.0:
		_timer = TICK_SEC
		choose(eye, -camera.global_transform.basis.z)
	var fade := delta / float(config["przejscie_s"])
	var reach := float(config["zasieg_m"])
	for s in shafts:
		var goal := 1.0 if s["on"] else 0.0
		var level := move_toward(float(s["level"]), goal, fade)
		s["level"] = level
		var mesh := s["mesh"] as MeshInstance3D
		mesh.visible = level > 0.001
		if not mesh.visible:
			continue
		# Drganie ognia: łagodna, mała część wahań światła.
		var flicker := 1.0
		var light := s["light"] as OmniLight3D
		if light != null and light.light_energy > 0.02:
			var mean := float(s["energy"])
			mean = light.light_energy if mean <= 0.0 else lerpf(mean, light.light_energy, minf(1.0, delta * 1.5))
			s["energy"] = mean
			flicker = 1.0 + 0.3 * clampf(light.light_energy / mean - 1.0, -0.3, 0.3)
		var far := 1.0 - smoothstep(reach * 0.6, reach, eye.distance_to(s["at"]))
		(s["material"] as ShaderMaterial).set_shader_parameter("strength", float(s["strength"]) * level * flicker * far)


func _process(delta: float) -> void:
	update(delta, get_viewport().get_camera_3d())
