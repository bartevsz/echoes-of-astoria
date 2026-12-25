@tool
class_name FortCastle
extends Node3D

## Korzeń sceny scenes/world/fort_castle.tscn (zamek do zwiedzania, budowany przez scripts/tools/build_castle_scene.gd).
## Scena nie ma własnego słońca, środowiska, gruntu ani gracza i działa w dowolnym miejscu oraz pod dowolnym kątem
## (obrót tylko wokół pionu); do oglądania osobno służy scenes/tools/castle_preview.tscn.
## Po wczytaniu, także w edytorze: materiały zamku na modelach, dwustronne zderzenia, zasięgi widoczności rekwizytów.
## Tych ustawień nie da się zapisać na węzłach wewnątrz instancji GLB, dlatego skrypt nakłada je za każdym razem.
## W grze dodatkowo: powtarzalne sprzęty jako MultiMesh, scalone siatki cieni
## (CastleShadows) i CastleVisibility (pokoje według piętra, światła).

const SMALL_PROP_VISIBLE_M: float = 18.0
const PROP_VISIBLE_M: float = 30.0
const BIG_PROP_VISIBLE_M: float = 60.0      # meble w wielkiej sali i sprzęty dziedzińca widać z daleka
const PROP_MARGIN_M: float = 5.0
const SMALL_PROP_SIZE_M: float = 0.55
const BIG_PROP_SIZE_M: float = 1.8
const FLAT_PROP_M: float = 0.16
const WATER_SHADER := "res://shaders/castle_water.gdshader"
## Od tylu takich samych siatek w jednym pokoju pod dachem powstaje MultiMesh.
const BATCH_MIN: int = 3

var missing_materials: Dictionary = {}
var visibility: CastleVisibility = null
var batched: int = 0


func _ready() -> void:
	prepare()
	if Engine.is_editor_hint():
		return
	_pour_water()
	CastleShadows.build(self)
	_batch_props()
	visibility = CastleVisibility.new()
	visibility.name = "Widocznosc"
	add_child(visibility)
	visibility.setup(self)
	# LightingRig świata działa w jego _ready, czyli po tym; zasięgi zamku wracają na koniec klatki.
	visibility.retune.call_deferred()


## Woda dostaje własny shader tylko w grze; w edytorze zostaje materiał z materials/castle.
func _pour_water() -> void:
	var holder := get_node_or_null("Strefy")
	if holder == null:
		return
	var water: ShaderMaterial = null
	for n: Node in holder.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			var mat := mi.get_active_material(i)
			if mat == null or mat.resource_name != "M_Castle_Water":
				continue
			if water == null:
				water = ShaderMaterial.new()
				water.shader = load(WATER_SHADER)
				water.set_shader_parameter("normal_map", (mat as BaseMaterial3D).normal_texture)
			mi.set_surface_override_material(i, water)


func prepare() -> void:
	missing_materials.clear()
	for part: String in ["Strefy", "Wykonczenie", "Wyposazenie"]:
		var holder := get_node_or_null(part)
		if holder != null:
			CastleMaterials.apply_to(holder, missing_materials)
	for n: Node in find_children("*", "CollisionShape3D", true, false):
		var mesh_shape := (n as CollisionShape3D).shape as ConcavePolygonShape3D
		if mesh_shape != null:
			mesh_shape.backface_collision = true
	_set_prop_ranges()


func _set_prop_ranges() -> void:
	var holder := get_node_or_null("Wyposazenie")
	if holder == null:
		return
	for n: Node in holder.find_children("*", "GeometryInstance3D", true, false):
		set_range(n as GeometryInstance3D)


## Zasięg i cień według rozmiaru. Drobiazgi nie rzucają cienia, a wyposażenie nie wchodzi do SDFGI (siatka świateł
## pośrednich ma komórki 0,4 m, więc krzesła i świece dawałyby w niej tylko koszt).
static func set_range(g: GeometryInstance3D) -> void:
	var s := g.get_aabb().size
	var size := maxf(s.x, maxf(s.y, s.z))
	g.visibility_range_end = BIG_PROP_VISIBLE_M if size >= BIG_PROP_SIZE_M else (PROP_VISIBLE_M if size >= SMALL_PROP_SIZE_M else SMALL_PROP_VISIBLE_M)
	g.visibility_range_end_margin = PROP_MARGIN_M
	g.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	# Płaskie na ścianie albo na podłodze (arras, chorągiew, tarcze, dywan) nie ma czego zacienić.
	if size < SMALL_PROP_SIZE_M or minf(s.x, minf(s.y, s.z)) < FLAT_PROP_M:
		g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## Te same siatki w pokoju -> jeden MultiMesh na pokój (zderzenia i światła rekwizytów zostają na swoich węzłach).
## W scenie i w edytorze rekwizyty są osobnymi węzłami, więc można je dalej przesuwać ręcznie.
func _batch_props() -> void:
	batched = 0
	var holder := get_node_or_null("Wyposazenie")
	if holder == null:
		return
	var painted := {}
	for room: Node in holder.get_children():
		if String(room.name) in CastleVisibility.OPEN_ROOMS:
			continue
		var groups := {}
		for n: Node in room.find_children("*", "MeshInstance3D", true, false):
			var mi := n as MeshInstance3D
			if mi.mesh != null and mi.get_child_count() == 0:
				if not groups.has(mi.mesh):
					groups[mi.mesh] = []
				(groups[mi.mesh] as Array).append(mi)
		for mesh: Mesh in groups:
			var list: Array = groups[mesh]
			if list.size() < BATCH_MIN:
				continue
			if not painted.has(mesh):
				painted[mesh] = _painted(list[0])
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = painted[mesh]
			mm.instance_count = list.size()
			var out := MultiMeshInstance3D.new()
			out.name = "Zestaw_%d" % batched
			var back := (room as Node3D).global_transform.affine_inverse()
			for i in list.size():
				mm.set_instance_transform(i, back * (list[i] as MeshInstance3D).global_transform)
			out.multimesh = mm
			var like := list[0] as MeshInstance3D
			out.visibility_range_end = like.visibility_range_end
			out.visibility_range_end_margin = like.visibility_range_end_margin
			out.gi_mode = like.gi_mode
			out.cast_shadow = like.cast_shadow
			room.add_child(out)
			batched += list.size()
			for mi: MeshInstance3D in list:
				mi.free()


## MultiMesh nie ma podmian materiałów na powierzchnie, więc siatka dostaje je w kopii.
static func _painted(mi: MeshInstance3D) -> Mesh:
	var m := mi.mesh.duplicate() as Mesh
	for i in m.get_surface_count():
		var o := mi.get_surface_override_material(i)
		if o != null:
			m.surface_set_material(i, o)
	return m
