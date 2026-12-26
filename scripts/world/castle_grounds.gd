class_name CastleGrounds
extends Node3D

## Zamek na world_map (scenes/world/castle_grounds.tscn: instancja fort_castle.tscn, podejście, załoga, nawigacja).
## Węzeł stoi w układzie zamku: dziedziniec na y = 0, brama w stronę +X, most kończy się przy x = 49, z = 4,4.
## install() woła WorldMapWorld przed okolicą i LOD. Wszystko poniżej dzieje się tylko w grze i tylko w pamięci:
## - dziura w Terrain3D pod murami (bity mapy kontrolnej); pliki terenu nigdy nie są zapisywane, a przy wyjściu
##   ze sceny dziura jest cofana, bo zasób regionu może zostać w pamięci podręcznej;
## - drzewa, krzewy, kamienie, plamy i ścieżki ze sceny użytkownika wewnątrz murów i na podejściu znikają;
## - fartuch gruntu przy murze: daleko od kamery oczka terenu są większe, więc dziura wychodziłaby przed mur;
## - ścieżki dookoła zamku, punkty istniejących wrogów i zwierząt wypchnięte za mury;
## - pod ziemią kamera ma środowisko bez mgły wysokościowej (ta zaczyna się na -1 m i zalewa loch jasnym oparem).
## Skrypt nie jest @tool: w edytorze widać zamek, a teren i drzewa użytkownika bez żadnej zmiany.
## TODO(blocker: B270): miejsce zamku i mostek przez rzekę to propozycja (użytkownik nie wybrał jeszcze wariantu mapy).

const Gfx := preload("res://scripts/settings/graphics_settings.gd")
const PLAN := "res://data/world/castle_plan.json"
const PATHS := "res://data/world/castle_grounds.json"
const PATH_MATERIAL := "res://data/world/path_material.tres"
const SKIRT_ALBEDO := "res://assets/textures/terrain_v2/damp_meadow_grass_alb_ht.png"
const SETTINGS := "res://data/world/castle_enemy_spawns.json"

## Dziura zaczyna się 1,5 m za licem muru: oczko terenu znika całe, gdy choć jeden jego róg jest dziurą, więc brzeg
## wypada ok. 0,4 m w głębi muru (mur ma 2,6 m).
const HOLE_INSET_M: float = 1.5
const TREE_MARGIN_M: float = 2.4
const SMALL_MARGIN_M: float = 0.6
const PATH_MARGIN_M: float = 0.3
## Najgłębsze dno w zamku to cysterna (-4,6); niżej jest już tylko pustka pod murami (stopa -6).
const DEEPEST_FLOOR_M: float = -5.2
## Podziemia: od tej wysokości kamery (nad dziedzińcem) środowisko przechodzi w podziemne i od tej jest nim w pełni.
const UNDER_BEGIN_M: float = 0.7
const UNDER_FULL_M: float = -1.4
## Pod ziemią słońce rzuca cień tylko tak daleko: głębiej w lochu nie widać dalej, a cały las nie trafia do map cieni.
const UNDER_SUN_SHADOW_M: float = 30.0
## Od tej odległości od murów zamek rysuje jedna wspólna siatka (te same trójkąty, tylko widoczne z zewnątrz),
## a okluder, liczony na procesorze, przestaje być potrzebny.
const FAR_M: float = 30.0
const FAR_BACK_M: float = 5.0
const FAR_MESH := "res://data/world/fort_castle_far.res"
const SILHOUETTE := "res://shaders/castle_silhouette.gdshader"
## Skrzydła drzwi mają po jednej siatce cienia; dalej nie ma świateł zamku, więc i cieni drzwi nie widać.
const DOOR_SHADOW_M: float = 24.0
const RELOCATE_M: float = 6.0
## Wolne miejsce wokół przeniesionego punktu (kapsuła plus przesunięcie członka grupy).
const CLEAR_M: float = 2.2
const GATE_CLEAR_M: float = 24.0

var world: WorldMapWorld = null
var outline: PackedVector2Array = []        # lico muru w układzie świata (x, z)
var director: EnemyDirector = null
var hole_pixels: Array[Vector3] = []
var removed: Dictionary = {}                # rodzic -> ile węzłów użytkownika schowano w tej grze
var moved: Dictionary = {}                  # nazwa znacznika -> [skąd, dokąd]

var _local: PackedVector2Array = []         # to samo lico w układzie zamku (x, z)
var _zones: Array[PackedVector2Array] = []  # podejście bez roślin (układ zamku)
var _data: Object = null
var _env: Environment = null
var _env_base: Environment = null
var _camera: Camera3D = null
var _under: float = 0.0
var _sun: DirectionalLight3D = null
var _sun_shadow_m: float = 0.0              # > 0: słońce ma skrócony cień, tu poprzedni zasięg
var _tick: float = 0.0
var _far: Node3D = null
var _far_on: bool = false
var _covered: Array[Rect2] = []               # tu teren wychodził ponad posadzkę (układ zamku x, z)
var _shader_was: Shader = null


static func find(root: Node) -> CastleGrounds:
	for n in root.get_children():
		if n is CastleGrounds:
			return n
	return null


func castle() -> Node3D:
	return get_node_or_null("FortCastle") as Node3D


# --- obrys -------------------------------------------------------------------------------------------------------------
func _read_outline() -> void:
	_local.clear()
	outline.clear()
	var plan := JSON.parse_string(FileAccess.get_file_as_string(PLAN)) as Dictionary
	for p: Array in plan["obrys_muru"]:
		_local.append(Vector2(p[0], -float(p[1])))
	for p in _local:
		var w := global_transform * Vector3(p.x, 0.0, p.y)
		outline.append(Vector2(w.x, w.z))


static func signed_distance(poly: PackedVector2Array, p: Vector2) -> float:
	var best := INF
	for i in poly.size():
		best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, poly[i - 1], poly[i])))
	return -best if Geometry2D.is_point_in_polygon(p, poly) else best


## Odległość od lica muru w poziomie [m]; ujemna w środku.
func wall_distance(p: Vector3) -> float:
	return signed_distance(outline, Vector2(p.x, p.z))


func inside(p: Vector3, margin: float = 0.0) -> bool:
	return wall_distance(p) < margin


## Wysokość punktu nad dziedzińcem.
func level(p: Vector3) -> float:
	return p.y - global_position.y


## Czy punkt jest w bryle zamku, gdzie teren się nie liczy (loch, cysterna, tunele są legalnie pod ziemią).
func holds(p: Vector3) -> bool:
	return outline.size() > 0 and level(p) > DEEPEST_FLOOR_M and inside(p)


## Czy ktoś wypadł pod zamek.
func fell_below(p: Vector3) -> bool:
	return outline.size() > 0 and level(p) <= DEEPEST_FLOOR_M and inside(p)


# --- wstawienie --------------------------------------------------------------------------------------------------------
func install(w: WorldMapWorld) -> void:
	world = w
	add_to_group(Gfx.GROUP)
	_read_outline()
	_data = w.terrain3d.get("data") if w.terrain3d != null else null
	var spec := JSON.parse_string(FileAccess.get_file_as_string(PATHS)) as Dictionary
	_covered.clear()
	for r: Array in spec["teren_schowany"]["prostokaty"]:
		_covered.append(Rect2(r[0], r[1], r[2] - r[0], r[3] - r[1]))
	_zones.clear()
	for z: Array in spec["bez_roslin"]:
		var poly := PackedVector2Array()
		for p: Array in z:
			poly.append(Vector2(p[0], p[1]))
		_zones.append(poly)
	_clear_scene()
	if _data != null:
		_skirt()
		_make_paths(spec["sciezki"])
		_cut_hole()
		_hide_terrain_over_floors()
	_relocate_markers()
	_build_far()
	_refit_doors()


## Zamek budzi się przed wycięciem dziury, więc drzwi policzyły zakres otwarcia z terenem w przejściu (brama na
## dziedziniec stała ledwie uchylona i zamykała drogę). Po przebudowie zderzeń terenu liczą go od nowa.
func _refit_doors() -> void:
	for i in 2:
		await get_tree().physics_frame
	var doors := castle().get_node_or_null("Przejscia") as CastleDoors if castle() != null else null
	if doors == null:
		return
	for d: CastleDoor in doors.doors.values():
		d.angles.clear()
		if d.progress > 0.0:
			d.snap_open(d.want_open, d.side)


## Punkt na podejściu (most, schody, mostek przez rzekę).
func on_approach(p: Vector3, margin: float = 0.0) -> bool:
	var q := global_transform.affine_inverse() * p
	for z in _zones:
		if signed_distance(z, Vector2(q.x, q.z)) < margin:
			return true
	return false


func _clear_scene() -> void:
	removed.clear()
	for path: String in ["Las", "Skaly", "Rekwizyty", "Miejsca/Plamy", "Rivers"]:
		var holder := world.get_node_or_null(path)
		if holder != null:
			_clear(holder)
	var net := world.get_node_or_null("Sciezki/Siec") as MeshInstance3D
	if net != null and net.mesh != null:
		net.mesh = _cut_mesh(net.mesh, net.global_transform)


func _clear(holder: Node) -> void:
	for n: Node in holder.get_children():
		if n is Node3D and String(n.name).begins_with("Woda"):
			continue
		var group: bool = n.get_child_count() > 0 and n.scene_file_path.is_empty() and not n is VisualInstance3D
		if group:
			_clear(n)
			continue
		var node := n as Node3D
		if node == null:
			continue
		var p := node.global_position
		var tall := node is CollisionShape3D or String(node.name).begins_with("Drz")
		if inside(p, TREE_MARGIN_M if tall else SMALL_MARGIN_M) or on_approach(p, 2.3 if tall else 0.3):
			var key := String(holder.name)
			removed[key] = int(removed.get(key, 0)) + 1
			node.free()


## Ta sama siatka bez trójkątów wewnątrz murów i pod przedmurzem; zasób z pliku zostaje bez zmian.
func _cut_mesh(src: Mesh, xf: Transform3D) -> ArrayMesh:
	var out := ArrayMesh.new()
	for s in src.get_surface_count():
		var arrays := src.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var gone := PackedByteArray()
		gone.resize(verts.size())
		for i in verts.size():
			var p := xf * verts[i]
			gone[i] = 1 if inside(p, PATH_MARGIN_M) or on_approach(p) else 0
		var keep := PackedInt32Array()
		for i in range(0, idx.size(), 3):
			if gone[idx[i]] + gone[idx[i + 1]] + gone[idx[i + 2]] == 0:
				keep.append(idx[i])
				keep.append(idx[i + 1])
				keep.append(idx[i + 2])
		if keep.is_empty():
			continue
		arrays[Mesh.ARRAY_INDEX] = keep
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(out.get_surface_count() - 1, src.surface_get_material(s))
	return out


# --- teren -------------------------------------------------------------------------------------------------------------
func _terrain_height(x: float, z: float) -> float:
	var h := float(_data.call("get_height", Vector3(x, 0.0, z)))
	return 0.0 if is_nan(h) else h


func _bounds() -> Rect2:
	var r := Rect2(outline[0], Vector2.ZERO)
	for p in outline:
		r = r.expand(p)
	return r


func _cut_hole() -> void:
	var step := float(world.terrain3d.get("vertex_spacing"))
	var r := _bounds()
	hole_pixels.clear()
	for j in range(int(floor(r.position.y / step)), int(ceil(r.end.y / step)) + 1):
		for i in range(int(floor(r.position.x / step)), int(ceil(r.end.x / step)) + 1):
			var p := Vector3(i * step, 0.0, j * step)
			if signed_distance(outline, Vector2(p.x, p.z)) < -HOLE_INSET_M and not bool(_data.call("get_control_hole", p)):
				hole_pixels.append(p)
	_set_hole(true)
	_build_collision()


## Zderzenia terenu z dodatkową dziurą tam, gdzie grunt wystaje ponad posadzkę (stopa nie staje na niewidocznym
## garbie). Bity kontrolne wracają zaraz po przebudowie, więc rysowany teren obok zostaje bez zmian.
func _build_collision() -> void:
	var collision: Object = world.terrain3d.get("collision")
	if collision == null or not bool(collision.call("is_enabled")):
		return
	var step := float(world.terrain3d.get("vertex_spacing"))
	var extra: Array[Vector3] = []
	var regions := {}
	for r in _covered:
		var box := Rect2()
		for k in 4:
			var c := global_transform * Vector3(r.position.x + r.size.x * (k & 1), 0.0, r.position.y + r.size.y * (k >> 1))
			box = Rect2(c.x, c.z, 0.0, 0.0) if k == 0 else box.expand(Vector2(c.x, c.z))
		for j in range(int(floor(box.position.y / step)), int(ceil(box.end.y / step)) + 1):
			for i in range(int(floor(box.position.x / step)), int(ceil(box.end.x / step)) + 1):
				var p := Vector3(i * step, 0.0, j * step)
				var q := global_transform.affine_inverse() * p
				if not r.has_point(Vector2(q.x, q.z)) or bool(_data.call("get_control_hole", p)) \
						or _terrain_height(p.x, p.z) < global_position.y - 0.03:
					continue
				var loc: Vector2i = _data.call("get_region_location", p)
				if not regions.has(loc):
					regions[loc] = bool(_data.call("is_region_modified", loc))
				_data.call("set_control_hole", p, true)
				extra.append(p)
	collision.call("build")
	for p in extra:
		_data.call("set_control_hole", p, false)
	for loc: Vector2i in regions:
		_data.call("set_region_modified", loc, regions[loc])


## Rysowany teren w tych prostokątach znika powyżej posadzki (piksel po pikselu, więc na każdym poziomie szczegółów);
## widać wtedy posadzkę pod nim. Zmieniana jest tylko kopia shadera w pamięci, przy wyjściu wraca poprzedni.
func _hide_terrain_over_floors() -> void:
	var mat: Object = world.terrain3d.get("material")
	if mat == null or _covered.is_empty():
		return
	var base := mat.call("get_shader_override") as Shader
	var at := base.code.find("void fragment()") if base != null else -1
	if at < 0:
		push_warning("CastleGrounds: nieznany shader terenu, grunt może przebijać posadzkę w bramie")
		return
	var open := base.code.find("{", at) + 1
	var tests := PackedStringArray()
	for r in _covered:
		tests.append("(c.x > %.3f && c.x < %.3f && c.z > %.3f && c.z < %.3f)" % [r.position.x, r.end.x, r.position.y, r.end.y])
	var cut := "\n\t{\n\t\tvec3 c = (castle_inverse * vec4(v_vertex, 1.0)).xyz;\n\t\tif (c.y > -0.03 && c.y < 4.0 && (%s)) { discard; }\n\t}\n" % " || ".join(tests)
	var shader := Shader.new()
	shader.code = base.code.substr(0, at) + "uniform mat4 castle_inverse;\n\n" + base.code.substr(at, open - at) + cut + base.code.substr(open)
	_shader_was = base
	mat.call("set_shader_override", shader)
	mat.call("set_shader_param", &"castle_inverse", Projection(global_transform.affine_inverse()))


func _set_hole(on: bool) -> void:
	var regions := {}
	for p in hole_pixels:
		var loc: Vector2i = _data.call("get_region_location", p)
		if not regions.has(loc):
			regions[loc] = bool(_data.call("is_region_modified", loc))
		_data.call("set_control_hole", p, on)
	_data.call("update_maps", 1, true, false)  # TYPE_CONTROL
	for loc: Vector2i in regions:
		_data.call("set_region_modified", loc, regions[loc])  # to nie jest zmiana do zapisania


func _exit_tree() -> void:
	if world != null and is_instance_valid(world.terrain3d) and _data != null and is_instance_valid(_data) and not hole_pixels.is_empty():
		_set_hole(false)
		hole_pixels.clear()
	if _shader_was != null and world != null and is_instance_valid(world.terrain3d):
		(world.terrain3d.get("material") as Object).call("set_shader_override", _shader_was)
		_shader_was = null
	_release_camera()
	if world != null and is_instance_valid(world):
		_limit_sun(0.0)


## Pas gruntu tuż pod terenem, od środka muru do 6 m na zewnątrz.
func _skirt() -> void:
	const OFFSETS: Array[float] = [-1.6, 0.0, 1.5, 3.5, 6.0]
	const SINK: Array[float] = [0.02, 0.05, 0.08, 0.12, 0.5]
	var ring := PackedVector2Array()
	for i in outline.size():
		var a := outline[i - 1]
		var b := outline[i]
		var n := maxi(1, int(ceil(a.distance_to(b) / 1.5)))
		for k in n:
			ring.append(a.lerp(b, float(k) / float(n)))
	var sign_out := 1.0
	var probe := (ring[1] - ring[0]).normalized().orthogonal()
	if Geometry2D.is_point_in_polygon(ring[0].lerp(ring[1], 0.5) + probe * 0.3, outline):
		sign_out = -1.0
	var verts := PackedVector3Array()
	for i in ring.size():
		var out := (ring[(i + 1) % ring.size()] - ring[i - 1]).normalized().orthogonal() * sign_out
		for k in OFFSETS.size():
			var q := ring[i] + out * OFFSETS[k]
			var y := _terrain_height(q.x, q.y) - SINK[k]
			var local := global_transform.affine_inverse() * Vector3(q.x, global_position.y, q.y)
			for r in _covered:
				if r.grow(1.6).has_point(Vector2(local.x, local.z)):
					y = minf(y, global_position.y - 0.1)  # w bramie fartuch zostaje pod posadzką
			verts.append(Vector3(q.x, y, q.y))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cols := OFFSETS.size()
	for v in verts:
		st.set_smooth_group(0)
		st.set_color(Color(0.52, 0.53, 0.47))
		st.add_vertex(v)
	for i in ring.size():
		var j := (i + 1) % ring.size()
		for k in cols - 1:
			for v: int in [i * cols + k, j * cols + k, i * cols + k + 1, j * cols + k, j * cols + k + 1, i * cols + k + 1]:
				st.add_index(v)
	st.generate_normals()
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = load(SKIRT_ALBEDO)
	mat.vertex_color_use_as_albedo = true
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	mat.uv1_scale = Vector3.ONE * 0.11
	mat.roughness = 1.0
	mat.metallic_specular = 0.15
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_world_mesh("FartuchGruntu", st.commit(), mat)


func _world_mesh(node_name: String, mesh: Mesh, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mi.top_level = true
	add_child(mi)
	mi.global_transform = Transform3D.IDENTITY
	return mi


## Ścieżki dookoła murów: ten sam materiał i sposób kładzenia co sieć ścieżek mapy (build_world_village_forest.gd).
func _make_paths(list: Array) -> void:
	const ACROSS := 6
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for path: Dictionary in list:
		var curve := Curve2D.new()
		var raw: Array = path["punkty"]
		for i in raw.size():
			var p := Vector2(raw[i][0], raw[i][1])
			var before := Vector2(raw[maxi(i - 1, 0)][0], raw[maxi(i - 1, 0)][1])
			var after := Vector2(raw[mini(i + 1, raw.size() - 1)][0], raw[mini(i + 1, raw.size() - 1)][1])
			var t := (after - before) / 6.0
			curve.add_point(p, -t, t)
		var line := curve.tessellate_even_length(5, 0.5)
		var half := float(path["szer"]) * 0.5 + 0.4
		var base := verts.size()
		for i in line.size():
			var t := (line[mini(i + 1, line.size() - 1)] - line[maxi(i - 1, 0)]).normalized()
			var side := Vector2(-t.y, t.x)
			var fade := clampf(float(mini(i, line.size() - 1 - i)) / 3.0, 0.25, 1.0)
			for k in ACROSS + 1:
				var u := float(k) / float(ACROSS) * 2.0 - 1.0
				var q := line[i] + side * u * half
				verts.append(Vector3(q.x, _terrain_height(q.x, q.y) + 0.035, q.y))
				normals.append(Vector3(_terrain_height(q.x - 0.5, q.y) - _terrain_height(q.x + 0.5, q.y), 1.0,
						_terrain_height(q.x, q.y - 0.5) - _terrain_height(q.x, q.y + 0.5)).normalized())
				uvs.append(Vector2(u, float(i) * 0.5))
				colors.append(Color(0.0, 0.45, 0.0, fade))
		for i in line.size() - 1:
			for k in ACROSS:
				var a0 := base + i * (ACROSS + 1) + k
				var a1 := a0 + ACROSS + 1
				indices.append_array(PackedInt32Array([a0, a1, a0 + 1, a0 + 1, a1, a1 + 1]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var st := SurfaceTool.new()
	st.create_from_arrays(arrays)
	st.generate_tangents()
	_world_mesh("SciezkiZamku", st.commit(), load(PATH_MATERIAL))


# --- wrogowie i zwierzęta ze sceny -------------------------------------------------------------------------------------
## Najbliższe wolne miejsce za murem: na pierścieniu wokół zamku, z dala od bramy, na suchym i niezbyt stromym gruncie.
func outside_spot(p: Vector3) -> Vector3:
	var gate := global_transform * Vector3(46.0, 0.0, 4.4)
	var best := Vector3.INF
	var best_d := INF
	for i in outline.size():
		var a := outline[i - 1]
		var b := outline[i]
		var out := (b - a).normalized().orthogonal()
		if Geometry2D.is_point_in_polygon(a.lerp(b, 0.5) + out * 0.3, outline):
			out = -out
		for k in 3:
			var q := a.lerp(b, (float(k) + 0.5) / 3.0) + out * RELOCATE_M
			var at := Vector3(q.x, 0.0, q.y)
			if maxf(absf(q.x), absf(q.y)) > 93.0 or wall_distance(at) < RELOCATE_M - 2.0 or Vector2(at.x - gate.x, at.z - gate.z).length() < GATE_CLEAR_M:
				continue
			at.y = _terrain_height(at.x, at.z)
			var slope := maxf(absf(_terrain_height(at.x + 1.0, at.z) - at.y), absf(_terrain_height(at.x, at.z + 1.0) - at.y))
			if at.y < -0.6 or slope > 0.6 or _crowded(at):
				continue
			var d := Vector2(at.x - p.x, at.z - p.z).length()
			if d < best_d:
				best_d = d
				best = at
	return best


## Czy tuż obok stoi pień albo skała: przeciwnik nie zmieściłby się na wyznaczonym miejscu.
func _crowded(at: Vector3) -> bool:
	for path: String in ["Las/Pnie", "Skaly", "Rekwizyty"]:
		var holder := world.get_node_or_null(path)
		if holder == null:
			continue
		for n: Node in holder.find_children("*", "Node3D", true, false):
			var p := (n as Node3D).global_position
			if Vector2(p.x - at.x, p.z - at.z).length() < CLEAR_M:
				return true
	return false


## Znaczniki grup z mapy (Wrogowie), które wypadły w murach albo tuż przy bramie, stają w tej grze za murem.
## W scenie zostają tam, gdzie ustawiła je osoba edytująca mapę. TODO(blocker: B271): docelowe miejsca do ręcznego wyboru.
func _relocate_markers() -> void:
	moved.clear()
	var spawns := world.get_node_or_null("Wrogowie") as EnemySpawns
	if spawns == null or _data == null:
		return
	for g in spawns.groups():
		var nodes: Array[Node3D] = []
		nodes.append_array(g.markers())
		nodes.append_array(g.patrol_nodes())
		for n in nodes:
			var p := n.global_position
			if not inside(p, 2.5) and not on_approach(p, 6.0):
				continue
			var to := outside_spot(p)
			if to.is_finite():
				# Kilku z jednej grupy trafia w pobliże tego samego miejsca, więc każdy dostaje własne przesunięcie.
				var i := moved.size() % 5
				var side := Vector3(cos(i * 1.26), 0.0, sin(i * 1.26)) * (0.0 if n in g.patrol_nodes() else 1.6)
				var spot := to + side
				spot.y = _terrain_height(spot.x, spot.z)
				n.global_position = spot
				moved["%s/%s" % [g.name, n.name]] = [p, spot]


## Zwierzęta nie wchodzą do zamku, a stada z jego terenu pasą się za murem.
func guard_wildlife(wildlife: WorldMapWildlife) -> void:
	var before := wildlife.blocked_fn
	wildlife.blocked_fn = func(x: float, z: float) -> bool:
		var p := Vector3(x, 0.0, z)
		return bool(before.call(x, z)) or inside(p, 1.5) or on_approach(p, 1.0)
	var n := 0
	for rec: Dictionary in wildlife.records:
		var p: Vector3 = rec["pos"]
		if not inside(p, 3.0) and not on_approach(p, 3.0):
			continue
		var to := outside_spot(p)
		if to.is_finite():
			to += Vector3(cos(n * 2.4), 0.0, sin(n * 2.4)) * (1.2 + 0.5 * (n % 4))
			to.y = _terrain_height(to.x, to.z)
			rec["pos"] = to
			n += 1


# --- załoga ------------------------------------------------------------------------------------------------------------
## Osobny reżyser: posterunki mają własną wysokość (kilka pięter), więc grunt bierze się ze znacznika, nie z terenu.
func start_garrison() -> void:
	var spawns := get_node_or_null("Zaloga") as EnemySpawns
	if spawns == null or world.enemies == null or world.player == null or spawns.groups().is_empty():
		return
	director = EnemyDirector.new()
	director.name = "RezyserZamku"
	# Potwory obracają się przez rotation.y w kątach świata: rodzic nie może dziedziczyć obrotu zamku (110 st.),
	# inaczej stoją i biją bokiem albo plecami do gracza.
	director.top_level = true
	director.manages_player = false
	director.indoor = true
	director.height_fn = func(_x: float, _z: float) -> float: return global_position.y
	add_child(director)
	director.build(null, world.player)
	director.load_layout(spawns, JSON.parse_string(FileAccess.get_file_as_string(SETTINGS)) as Dictionary)
	# Jedna mapa nawigacji: teren wypieka reżyser świata, posadzki zamku są wypieczone wcześniej (NawigacjaZamku).
	# Dopiero po load_layout: ten ustawia obszar i próg głębokiej wody swojej siatki, a świat ma własne.
	director.nav.free()
	director.nav = world.enemies.nav
	_restore_floors(spawns)
	director.set_process_unhandled_input(false)  # klawisze kodów obsługuje reżyser świata
	director._ui.visible = false
	director.tracked_camera = world.enemies.tracked_camera


## load_layout kładzie punkty tras na height_fn (jeden poziom); tu wracają na piętra ze znaczników.
func _restore_floors(spawns: EnemySpawns) -> void:
	for gi in spawns.groups().size():
		var route := spawns.groups()[gi].patrol_nodes()
		for rec: Dictionary in director.records:
			if int(rec["pack"]) != gi:
				continue
			var patrol: PackedVector3Array = rec["patrol"]
			for i in patrol.size():
				patrol[i].y = EnemyGroup.scene_transform(route[i]).origin.y
			rec["patrol"] = patrol


func _sync_garrison() -> void:
	if director == null or world.enemies == null:
		return
	if director.enemies_enabled != world.enemies.enemies_enabled:
		director.set_enemies_enabled(world.enemies.enemies_enabled)
	if director.suspended != world.enemies.suspended:
		director.set_suspended(world.enemies.suspended)


## Wysokości dla siatki nawigacji świata: dziura to przepaść (komórki poniżej progu są pomijane), nie zero.
## get_height w Terrain3D 1.1.0 oddaje wysokość także w dziurze, więc dziurę trzeba sprawdzić osobno.
func nav_height(x: float, z: float) -> float:
	var p := Vector3(x, 0.0, z)
	var h := float(_data.call("get_height", p))
	if bool(_data.call("get_control_hole", p)):
		return -100.0
	return 0.0 if is_nan(h) else h  # poza terenem jak w EnemyDirector.ground_height


# --- kamera pod ziemią ------------------------------------------------------------------------------------------------
func _process(delta: float) -> void:
	if world == null:
		return
	_tick -= delta
	if _tick <= 0.0:
		_tick = 0.25
		_sync_garrison()
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var d := wall_distance(cam.global_position)
	if _far != null and _far_on != (d > (FAR_M - FAR_BACK_M if _far_on else FAR_M)):
		_set_far(not _far_on)
	var goal := 0.0
	if inside(cam.global_position, 0.5):
		goal = 1.0 - smoothstep(UNDER_FULL_M, UNDER_BEGIN_M, level(cam.global_position))
	_apply_under(cam, goal)
	_sun_for()


func underground() -> float:
	return _under


func _apply_under(cam: Camera3D, f: float) -> void:
	if f <= 0.001:
		_under = 0.0
		_release_camera()
		return
	if _env == null:
		var env_node := world.get_node_or_null("WorldEnvironment") as WorldEnvironment
		if env_node == null or env_node.environment == null:
			return
		_env_base = env_node.environment
		_env = _env_base.duplicate() as Environment
		Gfx.adopt_environment(_env)
	if _camera != cam:
		_release_camera()
		if cam.environment != null:
			return  # kamera ma własne środowisko (np. wnętrze jaskini)
		_camera = cam
		cam.environment = _env
	if is_equal_approx(_under, f):
		return
	_under = f
	_env.fog_height_density = lerpf(_env_base.fog_height_density, 0.0, minf(1.0, f * 1.6))
	_env.fog_density = lerpf(_env_base.fog_density, 0.0, f)
	_env.volumetric_fog_ambient_inject = lerpf(_env_base.volumetric_fog_ambient_inject, 0.0, f)
	_env.ambient_light_energy = lerpf(_env_base.ambient_light_energy, 0.25, f)
	_env.background_energy_multiplier = _env_base.background_energy_multiplier


## Zmiana profilu grafiki: oddaje słońce przed zmianą i liczy mieszanie od nowa po niej.
func graphics_release() -> void:
	_limit_sun(0.0)


func graphics_changed() -> void:
	_under = -1.0 if _under > 0.001 else _under


## Zasięg cienia słońca skrócony do `limit` metrów; 0 przywraca poprzedni.
func _limit_sun(limit: float) -> void:
	if _sun_shadow_m == 0.0:
		if limit <= 0.0:
			return
		_sun = world.get_node_or_null("Sun") as DirectionalLight3D
		if _sun == null:
			return
		_sun_shadow_m = _sun.directional_shadow_max_distance
	if is_instance_valid(_sun):
		_sun.directional_shadow_max_distance = minf(_sun_shadow_m, limit) if limit > 0.0 else _sun_shadow_m
	if limit <= 0.0:
		_sun_shadow_m = 0.0


## Pod ziemią słońca nie widać: krótki zasięg cienia zdejmuje z kaskad całą okolicę. Na dziedzińcu i w komnatach
## zasięg zostaje pełny: skrócenie do 100 m dawało tam o ok. 1,3 ms dłuższą klatkę.
func _sun_for() -> void:
	_limit_sun(UNDER_SUN_SHADOW_M if _under > 0.95 else 0.0)


func _release_camera() -> void:
	if _camera != null and is_instance_valid(_camera) and _camera.environment == _env:
		_camera.environment = null
	_camera = null


# --- rysowanie z daleka -----------------------------------------------------------------------------------------------
## Dalej niż FAR_M od murów cały FortCastle (strefy, wykończenie, wyposażenie, drzwi, światła, siatki cieni) jest
## ukryty, a widać jedną siatkę ZamekZDaleka: tylko trójkąty widoczne z zewnątrz (data/world/fort_castle_far.res,
## robi ją build_castle_grounds.gd) i jedną siatkę cienia. Zderzenia, drzwi i załoga działają bez zmian.
func _build_far() -> void:
	_far = Node3D.new()
	_far.name = "ZamekZDaleka"
	add_child(_far)
	var mesh := load(FAR_MESH) as ArrayMesh
	var body := MeshInstance3D.new()
	body.name = "Bryla"
	body.mesh = mesh
	for s in mesh.get_surface_count():
		body.set_surface_override_material(s, CastleMaterials.get_material(mesh.surface_get_name(s)))
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_far.add_child(body)
	var plain := _merged(mesh)
	_shadow_mesh(_far, plain, "Cien")
	var dark := MeshInstance3D.new()
	dark.name = "Sylwetka"
	dark.mesh = plain
	dark.material_override = _silhouette()
	dark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	dark.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_far.add_child(dark)
	_approach_shadow()
	for n: Node in get_node("FortCastle/Przejscia").find_children("Cien", "MeshInstance3D", true, false):
		(n as MeshInstance3D).visibility_range_end = DOOR_SHADOW_M
	_set_far(true)


## Wszystkie powierzchnie w jednej, same pozycje.
static func _merged(src: Mesh) -> ArrayMesh:
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	for s in src.get_surface_count():
		var arrays := src.surface_get_arrays(s)
		var base := verts.size()
		verts.append_array(arrays[Mesh.ARRAY_VERTEX])
		for i: int in arrays[Mesh.ARRAY_INDEX]:
			idx.append(base + i)
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = verts
	out[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
	return mesh


static func _shadow_mesh(parent: Node3D, mesh: Mesh, node_name: String) -> void:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	parent.add_child(mi)


## Schody, taras i mostek rzucają cień jedną siatką zamiast osobno każdym materiałem.
func _approach_shadow() -> void:
	var walls := get_node("Podejscie/Mury") as MeshInstance3D
	walls.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for n: Node in get_node("Podejscie").find_children("*", "GeometryInstance3D", true, false):
		(n as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_shadow_mesh(get_node("Podejscie") as Node3D, _merged(walls.mesh), "Cien")


## Pod słońce mgła świata rozjaśnia zamek do koloru nieba. Ta warstwa przyciemnia samą sylwetkę i tylko wtedy, gdy
## patrzy się w stronę słońca z daleka; mgła świata się nie zmienia.
func _silhouette() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load(SILHOUETTE)
	var sun := world.get_node_or_null("Sun") as DirectionalLight3D
	if sun != null:
		mat.set_shader_parameter("sun_dir", sun.global_basis.z)
	return mat


func _set_far(on: bool) -> void:
	_far_on = on
	_far.visible = on
	for n: Node in castle().get_children():
		if n is Node3D:
			(n as Node3D).visible = not on
	get_viewport().use_occlusion_culling = not on


func is_far() -> bool:
	return _far_on
