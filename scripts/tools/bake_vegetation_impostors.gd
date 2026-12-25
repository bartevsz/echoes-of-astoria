extends SceneTree

## Wypala atlasy impostorów drzew i krzewów z assets/models/vegetation/*.res (rasteryzacja na CPU, bez GPU):
## KIND=conifer godot --headless --path . -s res://scripts/tools/bake_vegetation_impostors.gd (bez KIND: wszystkie).
## Albedo (sRGB, alfa = pokrycie) i normalne w układzie obiektu; kolumny = azymut, wiersze = elewacja
## (scripts/world/veg_lod.gd, shaders/veg_impostor.gdshader). Po wypaleniu: godot --headless --import.

const VegLod := preload("res://scripts/world/veg_lod.gd")
const SUPER: int = 2


func _initialize() -> void:
	var only := OS.get_environment("KIND")
	for kind: StringName in VegLod.SPECIES:
		if only.is_empty() or String(kind) == only:
			_bake(kind)
	quit(0)


func _bake(kind: StringName) -> void:
	var mesh := load(VegLod.model_path(kind)) as Mesh
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colours := PackedColorArray()
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		verts.append_array(arrays[Mesh.ARRAY_VERTEX])
		normals.append_array(arrays[Mesh.ARRAY_NORMAL])
		colours.append_array(VegLod.surface_colours(mesh, s))
	var index := PackedInt32Array(range(verts.size()))
	var cell: int = VegLod.SPECIES[kind]["cell"]
	var b := VegLod.bounds(mesh)
	var center: Vector3 = b[0]
	var radius: float = b[1]
	var rows := VegLod.ELEVATIONS_DEG.size()
	var albedo := Image.create(cell * VegLod.AZIMUTHS, cell * rows, false, Image.FORMAT_RGBA8)
	var normal := Image.create(cell * VegLod.AZIMUTHS, cell * rows, false, Image.FORMAT_RGB8)
	var size := cell * SUPER
	for row in rows:
		for col in VegLod.AZIMUTHS:
			var el := deg_to_rad(VegLod.ELEVATIONS_DEG[row])
			var az := TAU * float(col) / float(VegLod.AZIMUTHS)
			var dir := Vector3(sin(az) * cos(el), sin(el), cos(az) * cos(el))
			var right := Vector3.UP.cross(dir).normalized()
			var up := dir.cross(right)
			var depth := PackedFloat32Array()
			depth.resize(size * size)
			depth.fill(-INF)
			var hit_colour: Array[Color] = []
			hit_colour.resize(size * size)
			var hit_normal := PackedVector3Array()
			hit_normal.resize(size * size)
			for t in range(0, index.size(), 3):
				var p: Array[Vector3] = []
				for k in 3:
					var v := verts[index[t + k]] - center
					p.append(Vector3((v.dot(right) / radius * 0.5 + 0.5) * size, (0.5 - v.dot(up) / radius * 0.5) * size, v.dot(dir)))
				var den := (p[1].y - p[2].y) * (p[0].x - p[2].x) + (p[2].x - p[1].x) * (p[0].y - p[2].y)
				if absf(den) < 1e-6:
					continue
				for y in range(maxi(0, int(minf(p[0].y, minf(p[1].y, p[2].y)))), mini(size, int(maxf(p[0].y, maxf(p[1].y, p[2].y))) + 1)):
					for x in range(maxi(0, int(minf(p[0].x, minf(p[1].x, p[2].x)))), mini(size, int(maxf(p[0].x, maxf(p[1].x, p[2].x))) + 1)):
						var l0 := ((p[1].y - p[2].y) * (x + 0.5 - p[2].x) + (p[2].x - p[1].x) * (y + 0.5 - p[2].y)) / den
						var l1 := ((p[2].y - p[0].y) * (x + 0.5 - p[2].x) + (p[0].x - p[2].x) * (y + 0.5 - p[2].y)) / den
						var l2 := 1.0 - l0 - l1
						if l0 < 0.0 or l1 < 0.0 or l2 < 0.0:
							continue
						var z := l0 * p[0].z + l1 * p[1].z + l2 * p[2].z
						var at := y * size + x
						if z <= depth[at]:
							continue
						depth[at] = z
						var i0 := index[t]
						var i1 := index[t + 1]
						var i2 := index[t + 2]
						hit_colour[at] = colours[i0] * l0 + colours[i1] * l1 + colours[i2] * l2
						var n := (normals[i0] * l0 + normals[i1] * l1 + normals[i2] * l2).normalized()
						# Materiał jest dwustronny: normalna odwrócona od patrzącego jest odbijana jak w silniku.
						hit_normal[at] = n
			var sum_all := Color(0, 0, 0)
			var sum_n := Vector3.ZERO
			var hits := 0
			for at in size * size:
				if depth[at] > -INF:
					sum_all += hit_colour[at]
					sum_n += hit_normal[at]
					hits += 1
			# Tło w kolorze średnim (bez ciemnych obwódek przy mipmapach).
			var mean := sum_all / float(maxi(hits, 1))
			var mean_n := sum_n.normalized()
			for y in cell:
				for x in cell:
					var c := Color(0, 0, 0)
					var n := Vector3.ZERO
					var covered := 0
					for sy in SUPER:
						for sx in SUPER:
							var at := (y * SUPER + sy) * size + x * SUPER + sx
							if depth[at] > -INF:
								c += hit_colour[at]
								n += hit_normal[at]
								covered += 1
					var out_c := c / float(covered) if covered > 0 else mean
					var out_n := n.normalized() if covered > 0 else mean_n
					var srgb := out_c.linear_to_srgb()
					srgb.a = float(covered) / float(SUPER * SUPER)
					albedo.set_pixel(col * cell + x, row * cell + y, srgb)
					normal.set_pixel(col * cell + x, row * cell + y, Color(out_n.x * 0.5 + 0.5, out_n.y * 0.5 + 0.5, out_n.z * 0.5 + 0.5))
	albedo.save_png(VegLod.albedo_path(kind))
	normal.save_png(VegLod.normal_path(kind))
	print(kind, " impostor: ", albedo.get_size())
