@tool
extends EditorScenePostImport

## Mostek użytkownika (assets/models/landmarks/bridge.glb): drewno po każdym imporcie, bez zmiany pliku glb.
## "Torus" to łukowy pomost: siatka dostaje UV wzdłuż łuku (deski w poprzek przejścia). "Cube" to cztery słupy.
## Kształt zostaje ten sam, a kolizja powstaje wcześniej z oryginalnej siatki.

const DECK := "res://materials/landmarks/M_Bridge_Wood_Deck.tres"
const POST := "res://materials/landmarks/M_Bridge_Wood_Post.tres"
const FLOOR := "res://scripts/world/wood_floor.gd"
const STEP := 0.25


func _post_import(scene: Node) -> Object:
	for mi: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		if String(mi.name).begins_with("Cube"):
			mi.mesh = _posts(mi.mesh)
		else:
			mi.mesh = _deck(mi.mesh)
			var box := mi.mesh.get_aabb()
			box.size.y += 1.2
			var floor_zone := Node3D.new()
			floor_zone.name = "DrewnianaNawierzchnia"
			floor_zone.set_script(load(FLOOR))
			floor_zone.set("zone", box)
			mi.add_child(floor_zone)
			floor_zone.owner = scene
	return scene


## Wysokość wierzchu pomostu nad linią (x = 0.1, z); NAN poza siatką.
func _top_at(verts: PackedVector3Array, idx: PackedInt32Array, z: float) -> float:
	var best := NAN
	for i in range(0, idx.size(), 3):
		var a := verts[idx[i]]
		var b := verts[idx[i + 1]]
		var c := verts[idx[i + 2]]
		if (c - a).cross(b - a).normalized().y < 0.6:
			continue
		var p = Geometry3D.ray_intersects_triangle(Vector3(0.1, 50.0, z), Vector3.DOWN, a, b, c)
		if p != null and (is_nan(best) or p.y > best):
			best = p.y
	return best


func _deck(mesh: Mesh) -> ArrayMesh:
	var arr := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	# profil łuku: wysokość i długość łuku w funkcji z
	var box := mesh.get_aabb()
	var zs := PackedFloat32Array()
	var ys := PackedFloat32Array()
	var z := box.position.z
	while z <= box.end.z + STEP:
		var y := _top_at(verts, idx, z)
		if not is_nan(y):
			zs.append(z)
			ys.append(y)
		z += STEP
	var ss := PackedFloat32Array([0.0])
	for i in range(1, zs.size()):
		ss.append(ss[i - 1] + Vector2(zs[i] - zs[i - 1], ys[i] - ys[i - 1]).length())
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(0, idx.size(), 3):
		var face := (verts[idx[i + 2]] - verts[idx[i]]).cross(verts[idx[i + 1]] - verts[idx[i]]).normalized()
		var kind := 0.0 if face.y > 0.6 else (0.5 if face.y < -0.5 else 1.0)
		var end_face := kind == 1.0 and absf(face.z) > absf(face.x)
		for k in 3:
			var p := verts[idx[i + k]]
			var j := 0
			while j < zs.size() - 2 and zs[j + 1] < p.z:
				j += 1
			var t := (p.z - zs[j]) / (zs[j + 1] - zs[j])
			var s := lerpf(ss[j], ss[j + 1], t)
			var depth := maxf(lerpf(ys[j], ys[j + 1], t) - p.y, 0.0)
			var uv := Vector2(s, p.x)
			if end_face:
				uv = Vector2(p.x, depth)
			elif kind == 1.0:
				uv = Vector2(s, depth)
			st.set_color(Color(kind, 0.0, 0.0))
			st.set_uv(uv)
			st.set_normal(normals[idx[i + k]])
			st.add_vertex(p)
	st.generate_tangents()
	st.index()
	st.set_material(load(DECK))
	return st.commit()


func _posts(mesh: Mesh) -> ArrayMesh:
	var arr := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	# oś każdego z czterech słupów: środek pudełka jego wierzchołków
	var boxes := {}
	for p in verts:
		var key := Vector2i(int(p.x > 0.0), int(p.z > 0.0))
		boxes[key] = (boxes[key] as AABB).expand(p) if boxes.has(key) else AABB(p, Vector3.ZERO)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(0, idx.size(), 3):
		var face := (verts[idx[i + 2]] - verts[idx[i]]).cross(verts[idx[i + 1]] - verts[idx[i]]).normalized()
		var cap := 1.0 if absf(face.y) > 0.75 else 0.0
		for k in 3:
			var p := verts[idx[i + k]]
			var axis := (boxes[Vector2i(int(p.x > 0.0), int(p.z > 0.0))] as AABB).get_center()
			st.set_color(Color(cap, 0.0, 0.0))
			st.set_uv(Vector2(p.x, p.y))
			st.set_uv2(Vector2(p.x - axis.x, p.z - axis.z))
			st.set_normal(normals[idx[i + k]])
			st.add_vertex(p)
	st.generate_tangents()
	st.index()
	st.set_material(load(POST))
	return st.commit()
