class_name TestSmoothShading
extends GutTest

## Regula stylu (claude/dokument-projektowy.md, "Styl i inspiracje"): low poly = malo trojkatow, ale gladkie
## cieniowanie. Dla kazdego glb z wlasnego generatora liczy udzial twardych krawedzi (rozdzielone normalne)
## wsrod krawedzi, na ktorych sciany faktycznie sie zalamuja. Importy zewnetrzne i pliki zrodlowe uzytkownika
## (Untitled.glb, structures/source/, Unarmed*.glb, AnimationLibrary, terrain3d) sa poza testem.

const DIRS := ["res://assets/models", "res://assets/models/monsters", "res://assets/models/props",
		"res://assets/models/structures", "res://assets/models/landmarks", "res://assets/models/farm",
		"res://assets/models/wildlife", "res://assets/models/caves", "res://assets/models/enemies"]
const SKIP := ["AnimationLibrary_Godot_Standard.glb"]
## Wszystkie zalamania (3..150 stopni).
const MAX_HARD := 0.15
## Lagodne zalamania (< 50 stopni) — one zawsze maja byc gladkie, takze w modelach z listy wyjatkow.
const MAX_GENTLE_HARD := 0.10
## Zamierzone ostre krawedzie: maksymalny udzial wsrod wszystkich zalaman.
const ALLOWED_HARD := {
	"dagger.glb": 0.55,  # ostrze, jelec
	"sword_1h.glb": 0.55,  # ostrze, jelec
	"sword_2h.glb": 0.40,  # ostrze
	"axe.glb": 0.40,  # ostrze topora, obuch
	"crossbow.glb": 0.55,  # okucia i kanciaste czesci loza
	"castle_user.glb": 0.80,  # narozniki murow, blanki, stopnie
	"paladin_bust.glb": 0.60,  # popiersie-zbroja: ranty plyt, okucia i nity (generate_paladin_bust.py)
}
## Wyjatki takze dla lagodnych zalaman: metalowe plyty ciete ostro od 30 stopni (generator broni).
const ALLOWED_GENTLE := {
	"crossbow.glb": 0.20,  # luczysko, blachy zamka, grot beltu
}
## Siatki bedace modelem uzytkownika wstawionym przez generator bez zmian geometrii i normalnych (jak pliki zrodlowe
## uzytkownika: poza testem). Reszta pliku podlega zwyklym progom.
## TODO(blocker: B230): lawka uzytkownika (assets/models/user/lawka.glb) ma twarde krawedzie (ok. 0,86); 18 kopii
## podnosi wynik klasztoru z 0,11 do 0,16. Do decyzji uzytkownika: zostawic fasetowana czy pozwolic generatorowi
## (build_monastery_small.py, load_user_pew) wygladzic kopie. Po wygladzeniu usunac ten wpis.
const USER_MESHES := {"ala_sol_monastery.glb": ["Pews"]}


func test_generated_models_are_smooth_shaded() -> void:
	var checked := 0
	for dir: String in DIRS:
		for file: String in DirAccess.get_files_at(dir):
			if not file.ends_with(".glb.import"):
				continue
			var glb := file.trim_suffix(".import")
			if glb in SKIP:
				continue
			var packed := load(dir.path_join(glb)) as PackedScene
			assert_not_null(packed, glb + " wczytany")
			if packed == null:
				continue
			var root := packed.instantiate()
			var stats := {"angled": 0, "hard": 0, "gentle": 0, "gentle_hard": 0}
			_scan(root, stats, USER_MESHES.get(glb, []))
			root.free()
			checked += 1
			var hard := float(stats.hard) / maxf(stats.angled, 1.0)
			var gentle := float(stats.gentle_hard) / maxf(stats.gentle, 1.0)
			var limit: float = ALLOWED_HARD.get(glb, MAX_HARD)
			assert_true(hard <= limit, "%s: twarde krawedzie %.2f (limit %.2f)" % [glb, hard, limit])
			var gentle_limit: float = ALLOWED_GENTLE.get(glb, MAX_GENTLE_HARD)
			assert_true(gentle <= gentle_limit, "%s: fasetki na lagodnych zalamaniach %.2f" % [glb, gentle])
	assert_true(checked >= 20, "przeskanowano modele (%d)" % checked)


func _scan(node: Node, stats: Dictionary, skip_meshes: Array) -> void:
	var mi := node as MeshInstance3D
	if mi != null and mi.mesh != null and not String(mi.name) in skip_meshes:
		_scan_mesh(mi.mesh, stats)
	for child in node.get_children():
		_scan(child, stats, skip_meshes)


func _scan_mesh(mesh: Mesh, stats: Dictionary) -> void:
	var ids := {}  # pozycja -> numer po spawaniu (przez wszystkie powierzchnie siatki)
	var edges := {}  # krawedz -> [normalna sciany, normalna wierzcholka A, B] x liczba scian
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		if normals.is_empty():
			continue
		var index := PackedInt32Array()
		if arrays[Mesh.ARRAY_INDEX] != null:
			index = arrays[Mesh.ARRAY_INDEX]
		if index.is_empty():
			index = PackedInt32Array(range(verts.size()))
		var welded := PackedInt32Array()
		welded.resize(verts.size())
		for i in verts.size():
			welded[i] = ids.get_or_add(Vector3i((verts[i] * 10000.0).round()), ids.size())
		for t in range(0, index.size(), 3):
			var face := (verts[index[t + 1]] - verts[index[t]]).cross(verts[index[t + 2]] - verts[index[t]])
			if face.length() < 1e-12:
				continue
			face = face.normalized()
			for k in 3:
				var a := index[t + k]
				var b := index[t + (k + 1) % 3]
				if welded[a] == welded[b]:
					continue
				if welded[a] > welded[b]:
					var tmp := a
					a = b
					b = tmp
				var key := Vector2i(welded[a], welded[b])
				if not edges.has(key):
					edges[key] = []
				edges[key].append([face, normals[a], normals[b]])
	for sides: Array in edges.values():
		if sides.size() != 2:
			continue
		var angle := rad_to_deg(acos(clampf((sides[0][0] as Vector3).dot(sides[1][0]), -1.0, 1.0)))
		if angle < 3.0 or angle > 150.0:
			continue
		var is_hard := int((sides[0][1] as Vector3).dot(sides[1][1]) < 0.996 or (sides[0][2] as Vector3).dot(sides[1][2]) < 0.996)
		stats.angled += 1
		stats.hard += is_hard
		if angle < 50.0:
			stats.gentle += 1
			stats.gentle_hard += is_hard
