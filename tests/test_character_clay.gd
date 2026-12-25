extends GutTest

## 23.12: bryły postaci z gliny. Nogi nie są posklejane (osobne wagi i geometria poniżej kroku), a warstwy
## materiałów nie mieszają się między częściami ciała.

const PART_LEG := 7
## Poniżej tej wysokości (krok) lewa i prawa noga nie mogą mieć nic wspólnego [m].
const CROTCH := 0.85


func _characters() -> Array:
	var out: Array = []
	for kind: StringName in [&"bandit", &"rogue", &"thug"]:
		for v in EnemyAppearance.variant_count(kind):
			out.append(["%s/%d" % [kind, v], EnemyAppearance.composed(kind, v), EnemyAppearance.LAYERS_PATH])
	for id: String in NpcAppearance.ids():
		for v in NpcAppearance.variant_count(id):
			out.append(["%s/%d" % [id, v], NpcAppearance.composed(id, v), NpcAppearance.LAYERS_PATH])
	return out


## Wagi nogi po stronie "Left" / "Right" w wierzchołku.
func _leg_weight(skin: Skin, bones: PackedInt32Array, weights: PackedFloat32Array, per: int, v: int, side: String) -> float:
	var total := 0.0
	for k in per:
		var bone := String(skin.get_bind_name(bones[v * per + k]))
		if bone.begins_with(side) and (bone.ends_with("Leg") or bone.ends_with("Foot") or bone.ends_with("Toes")):
			total += weights[v * per + k]
	return total


func test_legs_are_separate_and_not_cross_weighted() -> void:
	for c: Array in _characters():
		var mesh: ArrayMesh = c[1][0]
		var skin: Skin = c[1][1]
		var a := mesh.surface_get_arrays(0)
		var pos: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var uv2: PackedVector2Array = a[Mesh.ARRAY_TEX_UV2]
		var bones: PackedInt32Array = a[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = a[Mesh.ARRAY_WEIGHTS]
		var index: PackedInt32Array = a[Mesh.ARRAY_INDEX]
		var per := weights.size() / pos.size()
		var side := PackedInt32Array()
		side.resize(pos.size())
		var legs := 0
		var mixed := 0
		var crossed := 0
		for i in pos.size():
			# UV2.x = (część + 0,5) / 8
			if int(uv2[i].x * 8.0) != PART_LEG or pos[i].y > CROTCH:
				continue
			legs += 1
			var l := _leg_weight(skin, bones, weights, per, i, "Left")
			var r := _leg_weight(skin, bones, weights, per, i, "Right")
			side[i] = 1 if l > r else -1
			mixed += int(minf(l, r) > 0.01)
			crossed += int(pos[i].x * side[i] <= 0.0)
		assert_gt(legs, 300, "%s: nogi lepione osobno" % c[0])
		assert_eq(mixed, 0, "%s: wierzchołki nóg z wagami obu nóg" % c[0])
		assert_eq(crossed, 0, "%s: noga po złej stronie (brak szczeliny)" % c[0])
		var shared := 0
		for t in range(0, index.size(), 3):
			var s0 := side[index[t]]
			var s1 := side[index[t + 1]]
			var s2 := side[index[t + 2]]
			shared += int(mini(s0, mini(s1, s2)) < 0 and maxi(s0, maxi(s1, s2)) > 0)
		assert_eq(shared, 0, "%s: trójkąty łączące nogi" % c[0])


func test_layers_stay_in_their_regions() -> void:
	for c: Array in _characters():
		var layers: Array = (JSON.parse_string(FileAccess.get_file_as_string(c[2])) as Dictionary)["layers"]
		var mesh: ArrayMesh = c[1][0]
		var skin: Skin = c[1][1]
		var a := mesh.surface_get_arrays(0)
		var pos: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var uv2: PackedVector2Array = a[Mesh.ARRAY_TEX_UV2]
		var bones: PackedInt32Array = a[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = a[Mesh.ARRAY_WEIGHTS]
		var per := weights.size() / pos.size()
		var face_off_head := 0
		var skin_on_legs := 0
		for i in pos.size():
			var slot := String(layers[int(uv2[i].y + 0.5)]["name"])
			if slot.begins_with("M_Face"):
				var head := 0.0
				for k in per:
					if String(skin.get_bind_name(bones[i * per + k])) in ["Head", "Neck"]:
						head += weights[i * per + k]
				face_off_head += int(head < 0.5 or pos[i].y < 1.5)
			if int(uv2[i].x * 8.0) == PART_LEG:
				skin_on_legs += int(slot.begins_with("M_Face") or slot.begins_with("M_Skin"))
		assert_eq(face_off_head, 0, "%s: tekstura twarzy tylko na głowie" % c[0])
		assert_eq(skin_on_legs, 0, "%s: skóra/twarz na nogach" % c[0])
