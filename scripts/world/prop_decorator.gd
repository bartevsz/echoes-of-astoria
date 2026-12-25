class_name PropDecorator
extends Node3D

## Węzeł renderujący kontekstowe rekwizyty 3D na całej wyspie Terra Incognita
## za pomocą chunkowanych MultiMeshInstance3D (~256 m z visibility_range_end).
## Wspiera deterministyczne ponowne generowanie (regenerate) oraz regulację zagęszczenia (set_density).

const CHUNK_SIZE: float = 256.0
const FADE_MARGIN_M: float = 25.0

@export var terrain_path: NodePath = NodePath("../Terrain")
@export var scatter_seed: int = 73911
@export_range(0.0, 2.5, 0.05) var density: float = 1.0
@export var max_instances: int = 3000

var planner: PropScatterPlanner = null
var placed_props: Array[Dictionary] = []
var instance_counts: Dictionary = {}
var zone_counts: Dictionary = {}
var total_count: int = 0
var chunk_nodes: Array[MultiMeshInstance3D] = []

var _terrain: TerraIncognitaTerrain = null
var _mesh_cache: Dictionary = {}  # prop_id -> Mesh
var _props_root: Node3D = null


func _ready() -> void:
	_terrain = get_node_or_null(terrain_path) as TerraIncognitaTerrain
	if _terrain == null:
		return
	if _terrain.built:
		build()
	else:
		_terrain.terrain_built.connect(build, CONNECT_ONE_SHOT)


func build() -> int:
	return _rebuild_internal()


## Czyści dotychczasowe MultiMeshInstance3D, ponownie uruchamia PropScatterPlanner
## i buduje nowe chunki. Gdy new_seed < 0, używa kolejnego deterministycznego seeda (scatter_seed + 1).
func regenerate(new_seed: int = -1, new_density: float = -1.0) -> int:
	if new_seed < 0:
		scatter_seed += 1
	else:
		scatter_seed = new_seed
	if new_density >= 0.0:
		density = clampf(new_density, 0.0, 2.5)
	return _rebuild_internal()


## Zmienia zagęszczenie i przebudowuje rozmieszczenie dla bieżącego seeda.
func set_density(new_density: float) -> int:
	density = clampf(new_density, 0.0, 2.5)
	return _rebuild_internal()


func clear_props() -> void:
	for node: MultiMeshInstance3D in chunk_nodes:
		if is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.queue_free()
	chunk_nodes.clear()
	placed_props.clear()
	instance_counts.clear()
	zone_counts.clear()
	total_count = 0


func _rebuild_internal() -> int:
	clear_props()
	if _terrain == null:
		_terrain = get_node_or_null(terrain_path) as TerraIncognitaTerrain
	if _terrain == null or _terrain.data == null or not _terrain.data.loaded:
		return 0

	if _props_root == null:
		_props_root = Node3D.new()
		_props_root.name = "PropChunks"
		add_child(_props_root)

	if planner == null:
		planner = PropScatterPlanner.new()
		planner.load_catalog()

	planner.scatter_seed = scatter_seed
	planner.density = density
	planner.max_instances = max_instances

	var obstacles := _collect_building_obstacles()
	var spawn_pos := _resolve_spawn_position()
	placed_props = planner.plan(_terrain.data, obstacles, spawn_pos)

	if placed_props.is_empty():
		return 0

	var half_x := _terrain.data.world_size_x * 0.5
	var half_z := _terrain.data.world_size_z * 0.5
	var buckets: Dictionary = {}  # Vector2i -> {prop_id: {xforms: Array[Transform3D], vis: float, scene: String}}

	for entry: Dictionary in placed_props:
		var pid := String(entry["id"])
		var zone := String(entry["zone"])
		var xf := entry["transform"] as Transform3D
		var pos := xf.origin
		var ck := Vector2i(
			int(floor((pos.x + half_x) / CHUNK_SIZE)),
			int(floor((pos.z + half_z) / CHUNK_SIZE))
		)
		if not buckets.has(ck):
			buckets[ck] = {}
		var chunk_dict: Dictionary = buckets[ck]
		if not chunk_dict.has(pid):
			chunk_dict[pid] = {
				"xforms": [],
				"vis": float(entry.get("vis_range", 180.0)),
				"scene": String(entry.get("scene", "")),
			}
		(chunk_dict[pid]["xforms"] as Array).append(xf)
		instance_counts[pid] = int(instance_counts.get(pid, 0)) + 1
		zone_counts[zone] = int(zone_counts.get(zone, 0)) + 1
		total_count += 1

	var keys := buckets.keys()
	keys.sort()
	for ck: Vector2i in keys:
		var chunk_dict: Dictionary = buckets[ck]
		for pid: String in chunk_dict:
			var info: Dictionary = chunk_dict[pid]
			var mesh := _get_prop_mesh(pid, String(info["scene"]))
			if mesh == null:
				continue
			var xforms: Array = info["xforms"]
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = mesh
			mm.instance_count = xforms.size()
			for i in range(xforms.size()):
				mm.set_instance_transform(i, xforms[i])
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "%s_%d_%d" % [pid, ck.x, ck.y]
			mmi.multimesh = mm
			mmi.set_meta("prop_id", pid)
			mmi.set_meta("chunk", ck)
			mmi.visibility_range_end = float(info["vis"])
			mmi.visibility_range_end_margin = FADE_MARGIN_M
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			_props_root.add_child(mmi)
			chunk_nodes.append(mmi)

	return total_count


func _get_prop_mesh(prop_id: String, scene_path: String) -> Mesh:
	if _mesh_cache.has(prop_id):
		return _mesh_cache[prop_id] as Mesh
	if scene_path.is_empty() or not ResourceLoader.exists(scene_path):
		return null
	var packed := load(scene_path) as PackedScene
	if packed == null:
		return null
	var inst := packed.instantiate()
	var found_mesh := _find_first_mesh(inst)
	inst.free()
	if found_mesh != null:
		for s_idx in range(found_mesh.get_surface_count()):
			var smat := found_mesh.surface_get_material(s_idx)
			if smat is StandardMaterial3D:
				var std := smat as StandardMaterial3D
				std.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
				std.rim_enabled = true
				std.rim = 0.22
				std.rim_tint = 0.72
				std.roughness = maxf(std.roughness, 0.48)
				if std.normal_enabled:
					std.normal_scale = minf(std.normal_scale, 0.75)
		_mesh_cache[prop_id] = found_mesh
	return found_mesh


func _find_first_mesh(node: Node) -> Mesh:
	if node is MeshInstance3D:
		var m := (node as MeshInstance3D).mesh
		if m != null:
			return m
	for child: Node in node.get_children():
		var m := _find_first_mesh(child)
		if m != null:
			return m
	return null


func _resolve_spawn_position() -> Vector3:
	if _terrain == null or _terrain.data == null:
		return Vector3.ZERO
	var id := _terrain.data.spawn_poi_id
	if not id.is_empty():
		var pos := _terrain.get_poi_position(id)
		if pos != Vector3.ZERO:
			return pos + Vector3(8.0, 0.0, 8.0)
	return Vector3(8.0, _terrain.get_height_at(8.0, 8.0), 8.0)


## Zbiera rzeczywiste obrysy kolizji budynków, murów, wież, donżonów i wejść jaskiń
## z WorldDressing.locations_root, dzięki czemu żaden rekwizyt nie wejdzie w architekturę.
func _collect_building_obstacles() -> Array:
	var out: Array = []
	if _terrain == null or _terrain.dressing == null or _terrain.dressing.locations_root == null:
		return out
	for marker: Node in _terrain.dressing.locations_root.get_children():
		if not (marker is Node3D):
			continue
		var m3 := marker as Node3D
		var body := m3.get_node_or_null("Body") as StaticBody3D
		if body != null:
			for child: Node in body.get_children():
				if not (child is CollisionShape3D):
					continue
				var col := child as CollisionShape3D
				if col.shape == null:
					continue
				var xf := m3.transform * body.transform * col.transform
				if col.shape is BoxShape3D:
					var box := col.shape as BoxShape3D
					var sx := xf.basis.x.length()
					var sz := xf.basis.z.length()
					var ax := Vector2(xf.basis.x.x, xf.basis.x.z)
					var az := Vector2(xf.basis.z.x, xf.basis.z.z)
					ax = ax.normalized() if ax.length_squared() > 1e-6 else Vector2(1.0, 0.0)
					az = az.normalized() if az.length_squared() > 1e-6 else Vector2(0.0, 1.0)
					out.append({
						"type": "obb",
						"center": Vector2(xf.origin.x, xf.origin.z),
						"half_extents": Vector2(box.size.x * 0.5 * sx, box.size.z * 0.5 * sz),
						"axis_x": ax,
						"axis_z": az,
						"loc_type": String(m3.get_meta("type", "")),
						"loc_size": String(m3.get_meta("size", "")),
					})
				elif col.shape is CylinderShape3D:
					var cyl := col.shape as CylinderShape3D
					out.append({
						"type": "circle",
						"center": Vector2(xf.origin.x, xf.origin.z),
						"radius": cyl.radius,
					})
				elif col.shape is SphereShape3D:
					var sph := col.shape as SphereShape3D
					out.append({
						"type": "circle",
						"center": Vector2(xf.origin.x, xf.origin.z),
						"radius": sph.radius,
					})
		# Unikaj także pochodni i lampionów postawionych w lokacjach.
		for child: Node in m3.get_children():
			if child is Node3D and child.name.begins_with("Light_"):
				var lp := m3.transform * (child as Node3D).position
				out.append({
					"type": "circle",
					"center": Vector2(lp.x, lp.z),
					"radius": 0.9,
				})
	return out
