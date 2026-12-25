extends SceneTree
func _initialize() -> void:
	for id in ["jagna","wojtek","jarek"]:
		var c := NpcAppearance.composed(id, 0)
		var m := c[0] as ArrayMesh
		var a := m.surface_get_arrays(0)
		var v: PackedVector3Array = a[0]; var col: PackedColorArray = a[Mesh.ARRAY_COLOR]; var u2: PackedVector2Array = a[Mesh.ARRAY_TEX_UV2]
		var h := {}
		for i in v.size():
			if v[i].y < 1.4: continue
			var k := "p%d l%d %s" % [int(u2[i].x*8.0), int(u2[i].y), col[i].to_html()]
			if not h.has(k): h[k] = [0, 9.0, -9.0]
			h[k][0] += 1; h[k][1] = minf(h[k][1], v[i].y); h[k][2] = maxf(h[k][2], v[i].y)
		var keys := h.keys(); keys.sort_custom(func(x,y): return h[x][0] > h[y][0])
		print(id, " ", v.size(), " kubelki ", h.size())
		for k in keys.slice(0, 22): print(k, " ", h[k])
	quit()
