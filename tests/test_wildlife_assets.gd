extends GutTest

## Modele i animacje zwierząt leśnych (assets/models/wildlife/*.glb, generator assets/blender/generate_wildlife.py).
## Dla każdego gatunku: plik się ładuje, ma Skeleton3D i AnimationPlayer ze wszystkimi wymaganymi klipami,
## pętle są zapętlone, model patrzy w -Z ze stopami na y≈0, wymiary pasują do gatunku, klipy nie mają
## root motion, Death i Rest kończą się nad gruntem (skinning liczony ręcznie, LBS), a data/wildlife_anim.json
## zgadza się z klipami w pliku.

const ANIM_JSON := "res://data/wildlife_anim.json"
const SPECIES := ["black_wolf", "deer", "lynx", "bear", "goat"]
const REQUIRED := ["Idle", "Alert", "Walk", "Run", "Graze", "Lie_Down", "Rest", "Stand_Up", "Attack", "Hit", "Death"]
const LOOPS := ["Idle", "Alert", "Walk", "Run", "Graze", "Rest"]
const MARKERS := ["Head", "Mouth", "Chest", "Withers", "TailBase", "AttackPoint"]
## Wysokość w kłębie [m] i długość ciała bez ogona [m] (od nosa do nasady ogona), tolerancja względna.
const DIMS := {
	"black_wolf": {"withers": 0.80, "length": 1.30},
	"deer": {"withers": 1.25, "length": 1.95},
	"lynx": {"withers": 0.62, "length": 1.00},
	"bear": {"withers": 1.10, "length": 2.00},
	"goat": {"withers": 0.80, "length": 1.30},
}
const DIM_TOL := 0.12
## Dodatkowe klipy z polecenia użytkownika (Rear_Up/Roar, Snarl, Howl) i chody pośrednie.
const EXTRA := {"black_wolf": ["Trot", "Howl", "Snarl"], "bear": ["Rear_Up"], "lynx": ["Stalk"]}


func _json() -> Dictionary:
	var f := FileAccess.open(ANIM_JSON, FileAccess.READ)
	if f == null:
		return {}
	var d: Variant = JSON.parse_string(f.get_as_text())
	return d if d is Dictionary else {}


func _find_all(n: Node, cls: String, out: Array) -> void:
	if n.is_class(cls):
		out.append(n)
	for c in n.get_children():
		_find_all(c, cls, out)


func _load(sid: String) -> Dictionary:
	var path := "res://assets/models/wildlife/%s.glb" % sid
	var ps := load(path) as PackedScene
	if ps == null:
		return {}
	var inst := ps.instantiate() as Node3D
	tree.root.add_child(inst)
	var sk: Array = []
	_find_all(inst, "Skeleton3D", sk)
	var ap: Array = []
	_find_all(inst, "AnimationPlayer", ap)
	var mi: Array = []
	_find_all(inst, "MeshInstance3D", mi)
	return {"root": inst, "skel": sk[0] if sk.size() > 0 else null, "player": ap[0] if ap.size() > 0 else null, "meshes": mi}


func _free(m: Dictionary) -> void:
	if m.has("root") and is_instance_valid(m["root"]):
		(m["root"] as Node).queue_free()


## Ręczny skinning (LBS) wszystkich siatek w aktualnej pozie szkieletu; zwraca AABB w świecie.
func _skinned_bounds(m: Dictionary) -> AABB:
	var sk := m["skel"] as Skeleton3D
	var first := true
	var box := AABB()
	for mi_v in m["meshes"]:
		var mi := mi_v as MeshInstance3D
		var skin := mi.skin
		if skin == null or mi.mesh == null:
			continue
		var bind_xf: Array[Transform3D] = []
		for b in skin.get_bind_count():
			var bone := skin.get_bind_bone(b)
			if bone < 0:
				bone = sk.find_bone(skin.get_bind_name(b))
			bind_xf.append(sk.get_bone_global_pose(bone) * skin.get_bind_pose(b))
		var to_world := sk.global_transform
		for s in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var bones: PackedInt32Array = arr[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
			var k := bones.size() / maxi(verts.size(), 1)
			for i in verts.size():
				var p := Vector3.ZERO
				for j in k:
					var w := weights[i * k + j]
					if w > 0.0:
						p += (bind_xf[bones[i * k + j]] * verts[i]) * w
				p = to_world * p
				if first:
					box = AABB(p, Vector3.ZERO)
					first = false
				else:
					box = box.expand(p)
	return box


func _marker(m: Dictionary, marker_name: String) -> Node3D:
	return (m["root"] as Node).find_child(marker_name, true, false) as Node3D


func test_json_contract_present() -> void:
	var d := _json()
	assert_true(d.has("species"), "wildlife_anim.json ma sekcję species")
	assert_eq(int(d.get("fps", 0)), 30, "fps klipów = 30")
	for sid in SPECIES:
		assert_true((d.get("species", {}) as Dictionary).has(sid), "kontrakt animacji dla %s" % sid)


func test_models_load_with_skeleton_and_clips() -> void:
	for sid in SPECIES:
		var m := _load(sid)
		assert_false(m.is_empty(), "%s.glb się ładuje" % sid)
		if m.is_empty():
			continue
		assert_not_null(m["skel"], "%s: Skeleton3D" % sid)
		assert_not_null(m["player"], "%s: AnimationPlayer" % sid)
		var ap := m["player"] as AnimationPlayer
		var need: Array = REQUIRED.duplicate()
		need.append_array(EXTRA.get(sid, []))
		for c in need:
			assert_true(ap.has_animation(c), "%s: klip %s" % [sid, c])
		for c in LOOPS:
			if ap.has_animation(c):
				assert_eq(ap.get_animation(c).loop_mode, Animation.LOOP_LINEAR, "%s: %s zapętlony" % [sid, c])
		for c in ["Attack", "Hit", "Death", "Lie_Down", "Stand_Up"]:
			if ap.has_animation(c):
				assert_eq(ap.get_animation(c).loop_mode, Animation.LOOP_NONE, "%s: %s bez pętli" % [sid, c])
		var sk := m["skel"] as Skeleton3D
		for b in ["root", "pelvis", "spine_01", "spine_02", "spine_03", "chest", "neck_01", "neck_02", "head", "jaw", "ear_L", "ear_R", "tail_01"]:
			assert_ge(sk.find_bone(b), 0, "%s: kość %s" % [sid, b])
		var tris := 0
		for mi_v in m["meshes"]:
			var mesh := (mi_v as MeshInstance3D).mesh
			for s in mesh.get_surface_count():
				var idx: PackedInt32Array = mesh.surface_get_arrays(s)[Mesh.ARRAY_INDEX]
				tris += idx.size() / 3
			var mat := mesh.surface_get_material(0) as BaseMaterial3D
			assert_not_null(mat, "%s: materiał" % sid)
			if mat != null:
				assert_not_null(mat.albedo_texture, "%s: tekstura albedo" % sid)
				assert_true(mat.normal_enabled and mat.normal_texture != null, "%s: normal map" % sid)
				assert_not_null(mat.roughness_texture, "%s: tekstura roughness" % sid)
		assert_ge(tris, 6000, "%s: budżet trójkątów >= 6 tys. (%d)" % [sid, tris])
		assert_le(tris, 15500, "%s: budżet trójkątów <= 15 tys. (%d)" % [sid, tris])
		_free(m)
	await tree.process_frame


func test_orientation_ground_and_dimensions() -> void:
	for sid in SPECIES:
		var m := _load(sid)
		if m.is_empty():
			assert_true(false, "%s nie ładuje się" % sid)
			continue
		for nm in MARKERS:
			assert_not_null(_marker(m, nm), "%s: marker %s" % [sid, nm])
		var sk := m["skel"] as Skeleton3D
		sk.reset_bone_poses()
		var box := _skinned_bounds(m)
		assert_almost_eq(box.position.y, 0.0, 0.03, "%s: stopy na y≈0" % sid)
		var mouth := _marker(m, "Mouth")
		var tail := _marker(m, "TailBase")
		var withers := _marker(m, "Withers")
		if mouth == null or tail == null or withers == null:
			_free(m)
			continue
		assert_lt(mouth.global_position.z, 0.0, "%s: pysk z przodu (-Z)" % sid)
		assert_gt(tail.global_position.z, 0.0, "%s: ogon z tyłu (+Z)" % sid)
		assert_lt(absf(mouth.global_position.x), 0.01, "%s: symetria (pysk na osi)" % sid)
		var dims: Dictionary = DIMS[sid]
		var wh := withers.global_position.y
		assert_almost_eq(wh, float(dims["withers"]), float(dims["withers"]) * DIM_TOL, "%s: wysokość w kłębie %.2f m" % [sid, wh])
		var ln := tail.global_position.z - box.position.z
		assert_almost_eq(ln, float(dims["length"]), float(dims["length"]) * DIM_TOL, "%s: długość ciała %.2f m" % [sid, ln])
		_free(m)
	await tree.process_frame


func test_no_root_motion() -> void:
	for sid in SPECIES:
		var m := _load(sid)
		if m.is_empty():
			assert_true(false, "%s nie ładuje się" % sid)
			continue
		var ap := m["player"] as AnimationPlayer
		var checked := 0
		for an in ap.get_animation_list():
			var a := ap.get_animation(an)
			for t in a.get_track_count():
				if a.track_get_type(t) != Animation.TYPE_POSITION_3D or a.track_get_key_count(t) < 2:
					continue
				var path := String(a.track_get_path(t))
				var p0: Vector3 = a.track_get_key_value(t, 0)
				if path.ends_with(":root"):
					var drift := 0.0
					for k in a.track_get_key_count(t):
						drift = maxf(drift, ((a.track_get_key_value(t, k) as Vector3) - p0).length())
					assert_lt(drift, 0.001, "%s/%s: kość root nieruchoma" % [sid, an])
					checked += 1
				elif path.ends_with(":pelvis") and a.loop_mode == Animation.LOOP_LINEAR:
					# miednica buja się i opada, ale pętla nie przesuwa zwierzęcia po świecie
					var pl: Vector3 = a.track_get_key_value(t, a.track_get_key_count(t) - 1)
					assert_lt((pl - p0).length(), 0.02, "%s/%s: pętla miednicy domknięta" % [sid, an])
					var span := 0.0
					for k in a.track_get_key_count(t):
						span = maxf(span, absf((a.track_get_key_value(t, k) as Vector3).z - p0.z))
					assert_lt(span, 0.25, "%s/%s: chód w miejscu (wychylenie miednicy %.2f m)" % [sid, an, span])
					checked += 1
		assert_gt(checked, 0, "%s: sprawdzono ścieżki root/pelvis" % sid)
		_free(m)
	await tree.process_frame


func test_death_and_rest_end_above_ground() -> void:
	for sid in SPECIES:
		var m := _load(sid)
		if m.is_empty():
			assert_true(false, "%s nie ładuje się" % sid)
			continue
		var ap := m["player"] as AnimationPlayer
		for an in ["Death", "Rest", "Lie_Down", "Graze", "Attack"]:
			if not ap.has_animation(an):
				continue
			ap.play(an)
			var ln := ap.get_animation(an).length
			for t in [ln * 0.5, ln]:
				ap.seek(t, true)
				var box := _skinned_bounds(m)
				assert_ge(box.position.y, -0.05, "%s/%s t=%.2f: nic poniżej gruntu (min y %.3f)" % [sid, an, t, box.position.y])
				if an == "Death" and t == ln:
					assert_lt(box.position.y, 0.05, "%s: martwe zwierzę leży na ziemi" % sid)
					var top := box.end.y
					assert_lt(top, float(DIMS[sid]["withers"]) * 0.85, "%s: po Death ciało leży (wys. %.2f m)" % [sid, top])
		ap.stop()
		_free(m)
	await tree.process_frame


func test_json_matches_clips() -> void:
	var d := _json()
	var spc: Dictionary = d.get("species", {})
	for sid in SPECIES:
		if not spc.has(sid):
			assert_true(false, "brak %s w JSON" % sid)
			continue
		var e: Dictionary = spc[sid]
		assert_eq(e.get("model", ""), "res://assets/models/wildlife/%s.glb" % sid, "%s: ścieżka modelu" % sid)
		var m := _load(sid)
		if m.is_empty():
			assert_true(false, "%s nie ładuje się" % sid)
			continue
		var ap := m["player"] as AnimationPlayer
		var clips: Dictionary = e.get("clips", {})
		for c in REQUIRED:
			assert_true(clips.has(c), "%s: %s w JSON" % [sid, c])
		for c in clips:
			var info: Dictionary = clips[c]
			assert_true(ap.has_animation(c), "%s: klip %s z JSON istnieje w pliku" % [sid, c])
			if not ap.has_animation(c):
				continue
			var a := ap.get_animation(c)
			assert_almost_eq(a.length, float(info["length"]), 1.0 / 30.0 + 0.001, "%s/%s: długość" % [sid, c])
			assert_eq(bool(info["loop"]), a.loop_mode == Animation.LOOP_LINEAR, "%s/%s: pętla zgodna" % [sid, c])
		for c in ["Walk", "Run"]:
			assert_gt(float((clips[c] as Dictionary).get("ground_speed", 0.0)), 0.5, "%s/%s: ground_speed" % [sid, c])
		var at: Dictionary = clips["Attack"]
		var hit := float(at.get("hit_time", -1.0))
		assert_gt(hit, 0.0, "%s: hit_time ataku" % sid)
		assert_almost_eq(hit / float(at["length"]), 0.4, 0.08, "%s: kontakt ataku ~40%% klipu" % sid)
		var exp_len := 0.85 if sid == "bear" else 0.65
		assert_almost_eq(float(at["length"]), exp_len, 0.08, "%s: długość ataku" % sid)
		var hl := float((clips["Hit"] as Dictionary)["length"])
		assert_true(hl >= 0.3 and hl <= 0.451, "%s: Hit 0,3–0,45 s (%.2f)" % [sid, hl])
		var dl := float((clips["Death"] as Dictionary)["length"])
		assert_true(dl >= 1.2 and dl <= 1.801, "%s: Death 1,2–1,8 s (%.2f)" % [sid, dl])
		_free(m)
	await tree.process_frame


# --- 22.12: klipy pośrednie, przejściowe, reakcyjne i sytuacyjne (wl_anim2.py) ---------------------------

const NEW_COMMON := [
	"Sniff_Ground", "Sniff_Air", "Look_Around", "Listen", "Startle", "Notice", "Turn_L", "Turn_R",
	"Walk_Start", "Walk_Stop", "Run_Start", "Run_Stop", "Back_Off", "Leap", "Jump_Down", "Limp", "Walk_Tired",
	"Attack_Miss", "Attack_Recoil", "Hit_L", "Hit_R", "Hit_Back", "Hit_Heavy", "Stagger", "Knockback",
	"Knockdown", "Down", "Get_Up", "Stun", "Stun_Recover", "Yelp", "Stumble", "Idle_2", "Idle_Flick", "Pant",
	"Scratch", "Shake_Off", "Stretch", "Yawn", "Groom", "Doze", "Wake", "Cower", "Lick_Wound", "Stare",
	"Death_2", "Death_3",
]
const NEW_SPECIES := {
	"black_wolf": ["Track", "Pace_L", "Pace_R", "Sit_Down", "Sit", "Sit_Up", "Bite_Quick", "Growl", "Hackles", "Bite_Lunge", "Bite_Shake"],
	"lynx": ["Track", "Pace_L", "Pace_R", "Sit_Down", "Sit", "Sit_Up", "Bite_Quick", "Crouch", "Pounce", "Hiss", "Swipe_Quick"],
	"bear": ["Track", "Pace_L", "Pace_R", "Bluff_Stop", "Paw_Slam", "Roar", "Maul", "Bite_Quick", "Tree_Rub"],
	"deer": ["Stomp", "Horn_Threat", "Snort", "Hoof_Strike"],
	"goat": ["Stomp", "Horn_Threat", "Snort", "Headbutt_Charge"],
}
const NEW_LOOPS := ["Idle_2", "Pant", "Down", "Doze", "Stun", "Cower", "Stare", "Limp", "Walk_Tired", "Back_Off", "Turn_L", "Turn_R", "Sniff_Ground"]


## Każdy gatunek ma nowe klipy, a WildlifeActor zna nazwę każdego klipu z pliku (mapowanie logiczne).
func test_extended_clips_present_and_mapped() -> void:
	var spc: Dictionary = _json().get("species", {})
	for sid in SPECIES:
		var m := _load(sid)
		if m.is_empty():
			assert_true(false, "%s nie ładuje się" % sid)
			continue
		var ap := m["player"] as AnimationPlayer
		var need: Array = NEW_COMMON.duplicate()
		need.append_array(NEW_SPECIES.get(sid, []))
		for c in need:
			assert_true(ap.has_animation(c), "%s: klip %s" % [sid, c])
		for c in NEW_LOOPS:
			assert_true(bool(((spc[sid] as Dictionary)["clips"] as Dictionary).get(c, {}).get("loop", false)), "%s: %s zapętlony" % [sid, c])
		for an in ap.get_animation_list():
			if an == "RESET":
				continue
			assert_true(WildlifeActor.EXPECTED_CLIPS.has(StringName(an)), "%s: klip %s znany aktorowi" % [sid, an])
		_free(m)
	await tree.process_frame


## Pętle bez szwu: pierwsza i ostatnia klatka każdej ścieżki obrotu / pozycji są takie same.
func test_loops_seamless() -> void:
	var spc: Dictionary = _json().get("species", {})
	for sid in SPECIES:
		var m := _load(sid)
		if m.is_empty():
			assert_true(false, "%s nie ładuje się" % sid)
			continue
		var ap := m["player"] as AnimationPlayer
		var clips: Dictionary = (spc[sid] as Dictionary)["clips"]
		var checked := 0
		for c in clips:
			if not bool((clips[c] as Dictionary).get("loop", false)) or not ap.has_animation(c):
				continue
			var a := ap.get_animation(c)
			var worst := 0.0
			var worst_track := ""
			for t in a.get_track_count():
				var n := a.track_get_key_count(t)
				if n < 2:
					continue
				var err := 0.0
				if a.track_get_type(t) == Animation.TYPE_ROTATION_3D:
					var q0: Quaternion = a.track_get_key_value(t, 0)
					var q1: Quaternion = a.track_get_key_value(t, n - 1)
					err = q0.angle_to(q1)
				elif a.track_get_type(t) == Animation.TYPE_POSITION_3D:
					err = ((a.track_get_key_value(t, 0) as Vector3) - (a.track_get_key_value(t, n - 1) as Vector3)).length() * 10.0
				if err > worst:
					worst = err
					worst_track = String(a.track_get_path(t))
			assert_lt(worst, 0.035, "%s/%s: pętla bez szwu (%s: %.3f)" % [sid, c, worst_track, worst])
			checked += 1
		assert_gt(checked, 10, "%s: sprawdzono pętle (%d)" % [sid, checked])
		_free(m)
	await tree.process_frame


## Żaden klip nie wkłada ciała pod grunt (−5 cm) w połowie i na końcu; skoki i powalenia też.
func test_all_clips_above_ground() -> void:
	for sid in SPECIES:
		var m := _load(sid)
		if m.is_empty():
			assert_true(false, "%s nie ładuje się" % sid)
			continue
		var ap := m["player"] as AnimationPlayer
		var worst := INF
		var worst_at := ""
		for an in ap.get_animation_list():
			if an == "RESET":
				continue
			ap.play(an)
			var ln := ap.get_animation(an).length
			for f: float in [0.5, 1.0]:
				ap.seek(ln * f, true)
				var y := _skinned_bounds(m).position.y
				if y < worst:
					worst = y
					worst_at = "%s t=%.2f" % [an, ln * f]
		ap.stop()
		assert_ge(worst, -0.05, "%s: najniższy punkt %.3f m (%s)" % [sid, worst, worst_at])
		_free(m)
	await tree.process_frame


## Warianty śmierci kończą się leżeniem na ziemi i bezruchem (ostatnie 0,25 s bez zmian), na przeciwne boki.
func test_death_variants_end_still_lying() -> void:
	var spc: Dictionary = _json().get("species", {})
	for sid in SPECIES:
		var m := _load(sid)
		if m.is_empty():
			assert_true(false, "%s nie ładuje się" % sid)
			continue
		var ap := m["player"] as AnimationPlayer
		var clips: Dictionary = (spc[sid] as Dictionary)["clips"]
		var sides := {}
		for an in ["Death_2", "Death_3"]:
			var info: Dictionary = clips.get(an, {})
			assert_true(info.has("fall_side"), "%s/%s: fall_side w JSON" % [sid, an])
			sides[an] = float(info.get("fall_side", 0.0))
			var ev: Dictionary = info.get("events", {})
			for k in ["knees", "last_breath", "on_side", "still"]:
				assert_true(ev.has(k), "%s/%s: zdarzenie %s" % [sid, an, k])
			ap.play(an)
			var ln := ap.get_animation(an).length
			ap.seek(ln - 0.25, true)
			var b0 := _skinned_bounds(m)
			ap.seek(ln, true)
			var b1 := _skinned_bounds(m)
			assert_ge(b1.position.y, -0.05, "%s/%s: nad gruntem" % [sid, an])
			assert_lt(b1.position.y, 0.06, "%s/%s: leży na ziemi" % [sid, an])
			assert_lt(b1.end.y, float(DIMS[sid]["withers"]) * 0.85, "%s/%s: ciało leży (%.2f m)" % [sid, an, b1.end.y])
			var moved := (b1.position - b0.position).length() + (b1.end - b0.end).length()
			assert_lt(moved, 0.02, "%s/%s: bezruch na końcu (%.3f)" % [sid, an, moved])
			assert_gt(ln, float(clips["Death"]["length"]), "%s/%s: dłuższa sekwencja niż Death" % [sid, an])
		assert_lt(float(sides["Death_2"]) * float(sides["Death_3"]), 0.0, "%s: Death_2 i Death_3 na przeciwne boki" % sid)
		ap.stop()
		_free(m)
	await tree.process_frame


## Kontrakt JSON nowych klipów: foot_contacts {FL,FR,HL,HR} w sekundach w obrębie klipu dla chodów,
## zdarzenia i hit_times w obrębie długości, rosnąco; turn_rate obrotów, pace_angle krążenia.
func test_new_clip_contract_fields() -> void:
	var spc: Dictionary = _json().get("species", {})
	for sid in SPECIES:
		var clips: Dictionary = (spc.get(sid, {}) as Dictionary).get("clips", {})
		var gaits := 0
		for c in clips:
			var info: Dictionary = clips[c]
			var ln := float(info["length"])
			if info.has("ground_speed") and bool(info.get("loop", false)):
				var fc: Variant = info.get("foot_contacts")
				assert_true(fc is Dictionary, "%s/%s: foot_contacts słownik łap" % [sid, c])
				if fc is Dictionary:
					for leg in ["FL", "FR", "HL", "HR"]:
						var v := float((fc as Dictionary).get(leg, -1.0))
						assert_true(v >= 0.0 and v <= ln + 0.001, "%s/%s: kontakt %s w obrębie klipu (%.3f)" % [sid, c, leg, v])
				gaits += 1
			for k: String in (info.get("events", {}) as Dictionary):
				var t := float(info["events"][k])
				assert_true(t >= 0.0 and t <= ln + 0.001, "%s/%s: zdarzenie %s w obrębie klipu" % [sid, c, k])
			if info.has("hit_times"):
				var prev := 0.0
				for t: Variant in info["hit_times"]:
					assert_true(float(t) > prev and float(t) < ln, "%s/%s: hit_times rosnąco w klipie" % [sid, c])
					prev = float(t)
			if info.has("hit_time"):
				assert_true(float(info["hit_time"]) > 0.0 and float(info["hit_time"]) < ln, "%s/%s: hit_time w klipie" % [sid, c])
		for c in ["Turn_L", "Turn_R"]:
			assert_gt(float((clips.get(c, {}) as Dictionary).get("turn_rate", 0.0)), 0.5, "%s/%s: turn_rate" % [sid, c])
		if NEW_SPECIES.get(sid, []).has("Pace_L"):
			assert_gt(float((clips["Pace_L"] as Dictionary).get("pace_angle", 0.0)), 20.0, "%s: pace_angle" % sid)
		assert_ge(float(gaits), 5.0, "%s: chody z foot_contacts (%d)" % [sid, gaits])  # Walk, Run, Back_Off, Limp, Walk_Tired (+ Trot, Stalk, Track, Pace)
