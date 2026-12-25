class_name CastleShadows
extends RefCounted

## Siatki „tylko cień”: zamiast rysować do każdej mapy cienia każdą powierzchnię każdego mebla i muru, każda strefa,
## pokój i skrzydło drzwi rzuca cień jedną scaloną siatką z samych pozycji, uproszczoną przez CastleShadowProxy.
## W wielkiej sali cienie to było ok. 90% wywołań rysowania. Buduje FortCastle przy starcie gry, po nałożeniu
## materiałów; scena i edytor zostają bez zmian. Siatki pokoi trafiają do węzła Cienie/<pokój> i chowają się z pokojem.

## Oczko uproszczenia cienia (CastleShadowProxy): mury oszczędniej, żeby styki zostały szczelne.
const WALL_CELL_M: float = 0.03
const PROP_CELL_M: float = 0.05
const BIG_CELL_M: float = 0.1

static var _solid: StandardMaterial3D = null
static var _double: StandardMaterial3D = null


static func build(castle: Node3D) -> void:
	var holder := Node3D.new()
	holder.name = "Cienie"
	castle.add_child(holder)
	var zones := castle.get_node_or_null("Strefy")
	if zones != null:
		for zone: Node in zones.get_children():
			_replace([zone], holder, "Strefa_" + zone.name, WALL_CELL_M)
	var by_room := {}
	for part: String in ["Wyposazenie", "Wykonczenie"]:
		var group := castle.get_node_or_null(part)
		if group == null:
			continue
		for room: Node in group.get_children():
			if not by_room.has(room.name):
				by_room[room.name] = []
			(by_room[room.name] as Array).append(room)
	for room: StringName in by_room:
		_replace(by_room[room], holder, String(room))
	var doors := castle.get_node_or_null("Przejscia") as CastleDoors
	if doors != null:
		for id: String in doors.doors:
			for leaf: Dictionary in (doors.doors[id] as CastleDoor).leaves:
				_replace([leaf["body"]], leaf["body"], "Cien")
	CastleShadowProxy.clear()


## Scala rzucające cień siatki spod `sources` w jedną pod `parent` i wyłącza cień oryginałów.
static func _replace(sources: Array, parent: Node3D, node_name: String, cell: float = PROP_CELL_M) -> void:
	var tools: Array[SurfaceTool] = [null, null]        # zwykłe, dwustronne
	var back := parent.global_transform.affine_inverse()
	var used: Array[MeshInstance3D] = []
	for src: Node in sources:
		for n: Node in src.find_children("*", "MeshInstance3D", true, false):
			var mi := n as MeshInstance3D
			if mi.mesh == null or mi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_ON or not _plain(mi):
				continue
			var xf := back * mi.global_transform
			for s in mi.mesh.get_surface_count():
				var mat := mi.get_active_material(s) as BaseMaterial3D
				if mat != null and mat.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
					continue                                # szyby nie rzucają cienia
				var k := 1 if mat != null and mat.cull_mode == BaseMaterial3D.CULL_DISABLED else 0
				if tools[k] == null:
					tools[k] = SurfaceTool.new()
					tools[k].begin(Mesh.PRIMITIVE_TRIANGLES)
				# Większa bryła zniesie grubsze oczko: jej cień i tak czyta się z obrysu.
				var extent := mi.get_aabb().get_longest_axis_size()
				var own := cell if cell < PROP_CELL_M else clampf(extent * 0.05, PROP_CELL_M, BIG_CELL_M)
				for v in CastleShadowProxy.faces(mi.mesh, s, own):
					tools[k].add_vertex(xf * v)
			used.append(mi)
	var mesh := ArrayMesh.new()
	for k in 2:
		if tools[k] == null:
			continue
		tools[k].index()
		var full := tools[k].commit_to_arrays()
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = full[Mesh.ARRAY_VERTEX]
		arrays[Mesh.ARRAY_INDEX] = full[Mesh.ARRAY_INDEX]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, _material(k == 1))
	if mesh.get_surface_count() == 0:
		return
	for mi in used:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var out := MeshInstance3D.new()
	out.name = node_name
	out.mesh = mesh
	out.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	out.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	parent.add_child(out)


## Siatki z własnym shaderem (np. woda) i z wycinaną przezroczystością rzucają cień same.
static func _plain(mi: MeshInstance3D) -> bool:
	for s in mi.mesh.get_surface_count():
		var mat := mi.get_active_material(s)
		if mat is ShaderMaterial:
			return false
		var base := mat as BaseMaterial3D
		if base != null and base.transparency in [BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR, BaseMaterial3D.TRANSPARENCY_ALPHA_HASH, BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS]:
			return false
	return true


static func _material(double_sided: bool) -> StandardMaterial3D:
	if _solid == null:
		_solid = StandardMaterial3D.new()
		_double = StandardMaterial3D.new()
		_double.cull_mode = BaseMaterial3D.CULL_DISABLED
	return _double if double_sided else _solid
