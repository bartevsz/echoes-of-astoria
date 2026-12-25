class_name CastleShadowProxy
extends RefCounted

## Uproszczona geometria do cieni zamku: wierzchołki zlepione w siatce o oczku `cell`, a trójkąty, które przez to
## zanikły albo się powtarzają, odpadają. Cień świateł zamku (64 miejsca w mapie, rozmycie) ma z bliska 1-2 cm na
## piksel, więc ścięte krawędzie, nity i sęki i tak w nim giną. Widoczne siatki zostają bez zmian.

## [siatka, powierzchnia, oczko] -> PackedVector3Array (po trzy wierzchołki na trójkąt, układ siatki)
static var _cache: Dictionary = {}


static func clear() -> void:
	_cache.clear()


static func faces(mesh: Mesh, surface: int, cell: float) -> PackedVector3Array:
	var key := [mesh, surface, cell]
	if not _cache.has(key):
		var arrays := mesh.surface_get_arrays(surface)
		var index := PackedInt32Array()
		if arrays[Mesh.ARRAY_INDEX] != null:
			index = arrays[Mesh.ARRAY_INDEX]
		_cache[key] = cluster(arrays[Mesh.ARRAY_VERTEX], index, cell)
	return _cache[key]


static func cluster(verts: PackedVector3Array, index: PackedInt32Array, cell: float) -> PackedVector3Array:
	if index.is_empty():
		index = PackedInt32Array(range(verts.size()))
	var ids := {}
	var sums := PackedVector3Array()
	var counts := PackedInt32Array()
	var weld := PackedInt32Array()
	weld.resize(verts.size())
	for i in verts.size():
		var k := Vector3i((verts[i] / cell).round())
		var id: int = ids.get(k, -1)
		if id < 0:
			id = sums.size()
			ids[k] = id
			sums.append(Vector3.ZERO)
			counts.append(0)
		sums[id] += verts[i]
		counts[id] += 1
		weld[i] = id
	for i in sums.size():
		sums[i] /= float(counts[i])
	var seen := {}
	var out := PackedVector3Array()
	for t in range(0, index.size(), 3):
		var a := weld[index[t]]
		var b := weld[index[t + 1]]
		var c := weld[index[t + 2]]
		if a == b or b == c or a == c:
			continue
		# Ten sam trójkąt z tą samą stroną: obrót indeksów do najmniejszego na początku.
		var key := Vector3i(a, b, c)
		if b < a and b < c:
			key = Vector3i(b, c, a)
		elif c < a and c < b:
			key = Vector3i(c, a, b)
		if seen.has(key):
			continue
		seen[key] = true
		out.append(sums[a])
		out.append(sums[b])
		out.append(sums[c])
	return out
