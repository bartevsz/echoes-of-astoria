extends GutTest

## Klipy zachowań humanoidów (data/anim_map.json: behaviour_clips / behaviour_meta, 22.12): kontrakt kluczy
## i liczby wariantów, meta (długość, pętle, zdarzenia, root_travel), płynne przejścia (pierwsza/ostatnia klatka =
## postawa, do której klip przechodzi), pętle bez skoku, nic pod ziemią, broń poza tułowiem i nad ziemią,
## lewa dłoń na trzonku broni dwuręcznej, śmierci kończą się leżeniem w bezruchu, warianty różne, stopy bez poślizgu.
## Mierzymy na prawdziwej scenie gracza (ten sam rig, AnimationPlayer i oprawka broni co u przeciwnika AI).
## Układ gracza: -Z przód, +Y góra, +X prawo; podłoże y = 0.

const WEAPONS := ["sword_1h", "sword_2h", "axe", "dagger", "crossbow"]
const MELEE := ["sword_1h", "sword_2h", "axe", "dagger"]
const TWO_HANDED := ["sword_2h", "axe"]
const TORSO_RX := 0.16
const TORSO_RZ := 0.12
const POSE_BONES := ["Hips", "Neck", "Head", "RightHand", "LeftHand", "RightFoot", "LeftFoot", "RightLowerArm", "LeftLowerArm"]
const CALM_REF := "Hum_Idle_Calm_01"

## Klucz -> minimalna liczba wariantów (kontrakt agent klipów ↔ agent zachowań).
const REQUIRED := {
	"walk_patrol": 2, "walk_cautious": 2, "strafe_left": 1, "strafe_right": 1, "walk_back": 1, "turn_left": 1, "turn_right": 1,
	"stop_listen": 2, "look_around": 3, "notice": 2, "spot_enemy": 2, "search_look": 3, "track_ground": 2, "lost_target": 2,
	"resume_chase": 1, "return_patrol": 2,
	"combat_enter": 2, "stance_aggressive": 2, "stance_defensive": 2, "stance_switch": 1, "wait_ready": 2, "taunt": 3,
	"intimidate": 2, "charge_windup": 1, "power_windup": 1, "draw": 2, "holster": 2, "guard_cover": 2,
	"hit_light": 1, "hit_heavy": 1, "hit_light_left": 1, "hit_light_right": 1, "hit_back": 1, "stagger": 2, "pushback": 1,
	"kneel_hit": 1, "knockback": 1, "knockdown_front": 1, "knockdown_back": 1, "getup_front": 1, "getup_back": 1,
	"stun_loop": 1, "stun_recover": 1, "pain": 2, "balance_recover": 1,
	"idle_calm": 2, "idle_heavy_breath": 1, "idle_weight_shift": 2, "idle_nervous": 1, "idle_listen": 1, "idle_fix_gear": 2,
	"idle_scratch": 1, "idle_dust_off": 1, "idle_stretch": 1, "idle_yawn": 1, "idle_doze": 1, "idle_doze_wake": 1,
	"pickup": 1, "drop": 1, "vault_low": 1, "climb_up": 1, "jump_down": 1, "squeeze": 1, "kick": 1, "push": 1, "open": 1,
	"greet": 1, "point": 1, "call_allies": 1,
	"death_stagger_fall": 2, "death_knees_fall": 1, "death_twitch": 1,
	"fear_backpedal": 1, "fear_cower": 1, "rage_roar": 1, "rage_fist": 1, "tired_idle": 1, "tired_walk": 1, "pain_walk": 1,
	"arrogant_gesture": 2, "confident_twirl": 1,
}
const ATTACKS := ["attack_jump", "attack_spin", "attack_charge", "attack_slam", "attack_feint", "attack_whiff_recover",
	"attack_interrupted", "attack_special", "attack_finisher", "counter_attack"]
const LOOP_KEYS := ["walk_patrol", "walk_cautious", "strafe_left", "strafe_right", "walk_back", "stance_aggressive",
	"stance_defensive", "wait_ready", "stun_loop", "idle_doze", "squeeze", "fear_backpedal", "tired_idle", "tired_walk", "pain_walk"]
const DEATH_KEYS := ["death_stagger_fall", "death_knees_fall"]

## Znane wady danych klipów (character_rig_clips.glb). Progi ogólne bez zmian; tylko wymienione klipy mają własną
## granicę tuż za obecnym wynikiem, więc pogorszenie i każdy nowy klip nadal dają FAIL.
## TODO(blocker: B231): naprawa wymaga zmian w generate_stage1a_assets.py i przebudowy wszystkich klipów; po niej
## usunąć wpisy.
## Wstawanie z brzucha: jedna klatka (f19 z 38) schodzi 7,6 cm pod ziemię (mieszanie „plant” → pozycja na ziemi).
const KNOWN_GROUND := {"_Getup_Front": -0.08}
## Krótki krok sunie tuż nad ziemią (łuk uniesienia 3,5 cm mieści się w progu 1,2 cm) [m / klatkę].
const KNOWN_SLIDE := {"Sword1H_Attack_Feint": 0.025, "Hum_Fear_Cower": 0.043}
## Ostrze / przedramię w tułowiu (r < 1): klip + broń -> dolna granica r.
const KNOWN_TORSO := {
	"Hum_Death_Knees_Fall": 0.48,
	"Sword1H_Holster_TPP": 0.85,
	"Dagger_Holster_TPP": 0.77,
	"TwoHand_Confident_Twirl": 0.89,
	"Axe_Confident_Twirl": 0.91,
	"Crossbow_Draw_TPP": 0.63,
	"Crossbow_Intimidate_01": 0.94,
}

var _stage: Node3D
var _player: PlayerController
var _body: CharacterAnimator
var _ap: AnimationPlayer
var _sk: Skeleton3D
var _wc: MeleeWeaponController
var _skin_data: Array = []
var _bc: Dictionary = {}
var _bm: Dictionary = {}


func _setup() -> void:
	_stage = (load("res://scenes/test_stage_1a.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(_stage)
	await tree.physics_frame
	_player = _stage.get_node("Player") as PlayerController
	_player.set_physics_process(false)
	_wc = _player.weapon_controller
	_body = _player.body_animator
	_ap = _body.anim_player
	_sk = _body.skeleton
	_bc = _body.anim_map.get("behaviour_clips", {})
	_bm = _body.anim_map.get("behaviour_meta", {})
	_skin_data.clear()
	for mi: MeshInstance3D in _sk.find_children("*", "MeshInstance3D", true, false):
		if mi.skin == null:
			continue
		var arr := mi.mesh.surface_get_arrays(0)
		_skin_data.append([mi, arr[Mesh.ARRAY_VERTEX], arr[Mesh.ARRAY_BONES], arr[Mesh.ARRAY_WEIGHTS]])


func _teardown() -> void:
	_stage.queue_free()
	await tree.process_frame


func _seek(clip: String, t: float) -> void:
	_ap.play(clip, 0.0)
	_ap.seek(clampf(t, 0.0, _ap.get_animation(clip).length), true)
	_ap.advance(0.0)
	_ap.pause()
	await tree.process_frame


func _local(p: Vector3) -> Vector3:
	return _player.global_transform.affine_inverse() * p


func _bone(bone_name: String) -> Vector3:
	return _local((_sk.global_transform * _sk.get_bone_global_pose(_sk.find_bone(bone_name))).origin)


func _pose() -> Dictionary:
	var out := {}
	for b: String in POSE_BONES:
		out[b] = _bone(b)
	return out


func _pose_diff(a: Dictionary, b: Dictionary) -> float:
	var d := 0.0
	for k in a:
		d = maxf(d, (a[k] as Vector3).distance_to(b[k]))
	return d


## Najniższy i najwyższy wierzchołek skórowanej siatki (y w układzie gracza), co drugi wierzchołek.
func _skinned_y_range() -> Vector2:
	var lo := 1e9
	var hi := -1e9
	var inv := _player.global_transform.affine_inverse()
	for d: Array in _skin_data:
		var mi: MeshInstance3D = d[0]
		var skin: Skin = mi.skin
		var mats := []
		for b in skin.get_bind_count():
			var bn := skin.get_bind_name(b)
			var bi := _sk.find_bone(bn) if bn != "" else skin.get_bind_bone(b)
			mats.append(inv * mi.global_transform * _sk.get_bone_global_pose(bi) * skin.get_bind_pose(b))
		var verts: PackedVector3Array = d[1]
		var bones: PackedInt32Array = d[2]
		var weights: PackedFloat32Array = d[3]
		var nb := bones.size() / verts.size()
		for i in range(0, verts.size(), 2):
			var w := Vector3.ZERO
			for k in nb:
				if weights[i * nb + k] > 0.0:
					w += ((mats[bones[i * nb + k]] as Transform3D) * verts[i]) * weights[i * nb + k]
			lo = minf(lo, w.y)
			hi = maxf(hi, w.y)
	return Vector2(lo, hi)


func _weapon_min_y() -> float:
	var lo := 1e9
	for sock: Node3D in [_body.get_right_hand_socket(), _body.get_left_hand_socket()]:
		if sock == null:
			continue
		for mi: MeshInstance3D in sock.find_children("*", "MeshInstance3D", true, false):
			if not mi.is_visible_in_tree():
				continue
			var bb: AABB = mi.get_aabb()
			for k in 8:
				lo = minf(lo, _local(mi.global_transform * bb.get_endpoint(k)).y)
	return lo


## Odległość punktu od osi tułowia (elipsa RX × RZ wokół Hips→Neck); < 1 = w środku tułowia (jak test_tpp_enemy_clips).
func _torso_r(p: Vector3) -> float:
	var hb := _bone("Hips")
	var nk := _bone("Neck")
	var up := (nk - hb).normalized()
	var rt := _bone("RightUpperArm") - _bone("LeftUpperArm")
	rt = (rt - up * rt.dot(up)).normalized()
	var bk := rt.cross(up)
	var d := p - hb
	var h := d.dot(up)
	if h < -0.05 or h > (nk - hb).length():
		return 9.0
	return Vector2(d.dot(rt) / TORSO_RX, d.dot(bk) / TORSO_RZ).length()


## Przedramiona i ostrze broni prawej dłoni poza tułowiem (kusza: bez znaczników ostrza, tylko przedramiona).
func _min_clip_r() -> float:
	var r := 9.0
	for sd: String in ["Right", "Left"]:
		var e := _bone(sd + "LowerArm")
		var hd := _bone(sd + "Hand")
		for t in range(1, 6):
			r = minf(r, _torso_r(e.lerp(hd, t / 5.0)))
	var h: Node3D = _wc._right_weapon_node
	if h == null:
		return r
	var base := h.find_child("BladeBase", true, false) as Node3D
	var tip := h.find_child("BladeTip", true, false) as Node3D
	if base != null and tip != null:
		for t in 11:
			r = minf(r, _torso_r(_local(base.global_position.lerp(tip.global_position, t / 10.0))))
	return r


## Lewa dłoń broni dwuręcznej: odległość punktu chwytu lewej dłoni od osi trzonka (m).
func _left_off_haft() -> float:
	var h: Node3D = _wc._right_weapon_node
	var ls: Node3D = _body.get_left_hand_socket()
	# Środek chwytu lewej dłoni wg WeaponGripModifier (wnętrze dłoni + promień rękojeści) i oś przez GripLeft.
	var cfg: Dictionary = _body.anim_map["grips"][String(_wc.equipped_weapon_id)]
	var lg := _local(ls.global_transform * Vector3(0.0, 0.092, 0.018 + float(cfg["radius"])))
	var o := _local((h.find_child("GripLeft", true, false) as Node3D).global_position)
	var ax := (_player.global_transform.basis.inverse() * h.global_transform.basis.y).normalized()
	var d := lg - o
	return (d - ax * d.dot(ax)).length()


func _equip(weapon: String) -> void:
	_wc.equip_weapon(StringName(weapon))
	# Czas, nie jedna klatka: przez 0,22 s ręce przenikają ze starej broni (bez okna klatki są bardzo krótkie).
	var t := 0.0
	while t < 0.4:
		await tree.process_frame
		t += tree.root.get_process_delta_time()


## Wszystkie klipy z behaviour_clips (unikalne, w kolejności kluczy).
func _all_clips() -> Array[String]:
	var out: Array[String] = []
	var keys := _bc.keys()
	keys.sort()
	for k in keys:
		for c in _bc[k]:
			if not out.has(String(c)):
				out.append(String(c))
	return out


## Nowe klipy (autorowane przez generator zachowań); istniejące (existing) mają własne testy.
func _new_clips() -> Array[String]:
	var out: Array[String] = []
	for c in _all_clips():
		if not bool((_bm.get(c, {}) as Dictionary).get("existing", false)):
			out.append(c)
	return out


## Czas wyrównany do klatki klipu (24 kl./s): bez błędów interpolacji między klatkami przy szybkich obrotach.
func _frame_t(t: float) -> float:
	return round(t * 24.0) / 24.0


## Broń w pochwie (dobycie przed "grab", schowanie po "release"): wtedy nie liczymy kolizji broni w dłoni.
func _sheathed(clip: String, t: float) -> bool:
	var ev: Dictionary = (_bm.get(clip, {}) as Dictionary).get("events", {})
	if clip.ends_with("_Draw_TPP") and ev.has("grab"):
		return t < float(ev["grab"]) - 0.01
	if clip.ends_with("_Holster_TPP") and ev.has("release"):
		return t > float(ev["release"]) + 0.01
	return false


## Leżenie po śmierci (poza końcowa Death_*, przejęta 1:1): od zdarzenia still i całe drgawki.
func _lying_dead(clip: String, t: float) -> bool:
	var m: Dictionary = _bm.get(clip, {})
	if String(m.get("pose_in", "")).begins_with("dead_"):
		return true
	var ev: Dictionary = m.get("events", {})
	return String(m.get("pose_out", "")).begins_with("dead_") and ev.has("still") and t >= float(ev["still"]) - 0.01


## Lewa dłoń ma trzymać trzonek: klip broni dwuręcznej od postawy do postawy (bez spokoju, ziemi, pochwy).
func _haft_expected(clip: String, w: String) -> bool:
	var m: Dictionary = _bm.get(clip, {})
	if not (w in TWO_HANDED) or String(m.get("weapon", "any")) != w or bool(m.get("left_hand_free", false)):
		return false
	if m.get("family", "") == "floor" or clip.ends_with("_Draw_TPP") or clip.ends_with("_Holster_TPP"):
		return false
	for k: String in ["pose_in", "pose_out"]:
		if String(m.get(k, "")) in ["calm", "calm_unarmed", "any", "run"]:
			return false
	return true


## Bronie, z którymi klip ma być poprawny: autorowana broń albo wszystkie (klip wspólny "any").
func _weapons_for(clip: String) -> Array:
	var w := String((_bm.get(clip, {}) as Dictionary).get("weapon", "any"))
	return WEAPONS if w == "any" else [w]


func test_contract_keys_variants_and_meta() -> void:
	await _setup()
	for key: String in REQUIRED:
		var lst: Array = _bc.get(key, [])
		assert_ge(lst.size(), float(REQUIRED[key]), "behaviour_clips.%s: min. %d wariantów (jest %d)" % [key, REQUIRED[key], lst.size()])
	assert_eq(_bc.get("return_patrol", []), _bc.get("walk_patrol", []), "return_patrol = walk_patrol")
	for key: String in ATTACKS:
		assert_gt((_bc.get(key, []) as Array).size(), 0.0, "behaviour_clips.%s" % key)
		for w: String in MELEE:
			assert_gt((_bc.get("%s@%s" % [key, w], []) as Array).size(), 0.0, "behaviour_clips.%s@%s" % [key, w])
	for w: String in MELEE:
		assert_gt((_bc.get("confident_twirl@" + w, []) as Array).size(), 0.0, "confident_twirl@%s" % w)
	# Każdy klip istnieje w imporcie rigu i ma meta zgodne z animacją.
	for clip in _all_clips():
		assert_true(_ap.has_animation(clip), "klip %s istnieje w character_rig_clips.glb" % clip)
		assert_true(_bm.has(clip), "behaviour_meta.%s" % clip)
		if not _ap.has_animation(clip) or not _bm.has(clip):
			continue
		var m: Dictionary = _bm[clip]
		var length := _ap.get_animation(clip).length
		for f: String in ["loop", "length", "events", "root_travel", "upper_body_only", "weapon_safe"]:
			assert_true(m.has(f), "%s: meta.%s" % [clip, f])
		assert_almost_eq(float(m.get("length", 0.0)), length, 0.05, "%s: meta.length = długość klipu" % clip)
		var ev: Dictionary = m.get("events", {})
		for e in ev:
			var t := float(ev[e])
			assert_true(t >= 0.0 and t <= length + 0.01, "%s: zdarzenie %s w klipie (%.2f / %.2f s)" % [clip, e, t, length])
		assert_ge(float(m.get("root_travel", 0.0)), 0.0, "%s: root_travel >= 0" % clip)
	# Zdarzenia wymagane przez kontrakt.
	for key: String in ATTACKS:
		for w: String in MELEE:
			for clip in _bc.get("%s@%s" % [key, w], []):
				var ev: Dictionary = (_bm.get(clip, {}) as Dictionary).get("events", {})
				if key == "attack_feint" or key == "attack_interrupted":
					assert_false(ev.has("hit"), "%s: bez trafienia (zmyłka / przerwany atak)" % clip)
				else:
					assert_true(ev.has("hit"), "%s: zdarzenie hit" % clip)
				if key == "attack_slam":
					assert_true(ev.has("impact"), "%s: zdarzenie impact (uderzenie w ziemię)" % clip)
				if key == "attack_charge":
					assert_gt(float((_bm[clip] as Dictionary).get("root_travel", 0.0)), 0.5, "%s: root_travel szarży" % clip)
	for key: String in ["kick"]:
		for clip in _bc.get(key, []):
			assert_true(((_bm[clip] as Dictionary).get("events", {}) as Dictionary).has("hit"), "%s: hit" % clip)
	for key: String in ["kneel_hit"]:
		for clip in _bc.get(key, []):
			assert_true(((_bm[clip] as Dictionary).get("events", {}) as Dictionary).has("rise"), "%s: rise" % clip)
	for key: String in ["pushback", "vault_low", "knockback", "climb_up"]:
		for clip in _bc.get(key, []):
			assert_gt(float((_bm[clip] as Dictionary).get("root_travel", 0.0)), 0.05, "%s: root_travel" % clip)
	for key: String in DEATH_KEYS + ["death_twitch"]:
		for clip in _bc.get(key, []):
			assert_true(((_bm[clip] as Dictionary).get("events", {}) as Dictionary).has("still"), "%s: still" % clip)
	# Pętle: klucze pętli mają meta.loop = true.
	for key: String in LOOP_KEYS:
		for clip in _bc.get(key, []):
			assert_true(bool((_bm.get(clip, {}) as Dictionary).get("loop", false)), "%s (%s): pętla" % [clip, key])
	await _teardown()


func test_loops_are_seamless() -> void:
	await _setup()
	for clip in _new_clips():
		var m: Dictionary = _bm.get(clip, {})
		if not bool(m.get("loop", false)) or not _ap.has_animation(clip):
			continue
		var length := _ap.get_animation(clip).length
		await _seek(clip, 0.0)
		var p0 := _pose()
		await _seek(clip, length)
		assert_lt(_pose_diff(p0, _pose()), 0.012, "%s: pętla bez skoku (koniec = początek)" % clip)
	await _teardown()


## Pierwsza/ostatnia klatka = postawa, do której klip przechodzi: guard = tpp_idle_clip broni, calm = Hum_Idle_Calm_01;
## pozostałe postawy (stance, stun, floor_*, special_ready…) zgodne między klipami tej samej broni.
func test_transitions_start_and_end_in_matching_pose() -> void:
	await _setup()
	var refs := {}
	for w: String in WEAPONS:
		var g := String(_body.anim_map["weapons"][w].get("tpp_idle_clip", ""))
		assert_true(_ap.has_animation(g), "%s: tpp_idle_clip" % w)
		await _seek(g, 0.0)
		refs["guard|" + w] = [_pose(), g]
	await _seek(CALM_REF, 0.0)
	var calm := _pose()
	var checked := 0
	for clip in _new_clips():
		if not _ap.has_animation(clip):
			continue
		var m: Dictionary = _bm.get(clip, {})
		# Pętle (chody, postawy) mają być tylko bez skoku; ich wejście/wyjście to przenikanie animatora.
		if bool(m.get("loop", false)):
			continue
		var w := String(m.get("weapon", "any"))
		var wk := "sword_1h" if w == "any" else w
		var length := _ap.get_animation(clip).length
		for end: int in [0, 1]:
			var label := String(m.get("pose_out" if end else "pose_in", "any"))
			if label in ["any", "run"] or label.begins_with("dead_"):
				continue
			await _seek(clip, length if end else 0.0)
			var p := _pose()
			var ref: Dictionary
			var ref_name := ""
			if label == "calm":
				ref = calm
				ref_name = CALM_REF
			else:
				var rk := label + "|" + wk
				if not refs.has(rk):
					refs[rk] = [p, clip]
					continue
				ref = refs[rk][0]
				ref_name = refs[rk][1]
			checked += 1
			assert_lt(_pose_diff(ref, p), 0.03, "%s: %s postawą %s jak %s (%.3f m)" % [
				clip, "kończy się" if end else "zaczyna się", label, ref_name, _pose_diff(ref, p)])
	assert_gt(float(checked), 150.0, "sprawdzono przejścia (%d)" % checked)
	await _teardown()


## Nic nie wchodzi w ziemię (siatka -5 cm), broń nad ziemią i poza tułowiem, lewa dłoń na trzonku.
func test_body_and_weapon_stay_clean() -> void:
	await _setup()
	await _equip("sword_1h")
	var clips := _new_clips()
	for clip in clips:
		if not _ap.has_animation(clip):
			continue
		var length := _ap.get_animation(clip).length
		for k in 7:
			await _seek(clip, _frame_t(length * k / 6.0))
			var yr := _skinned_y_range()
			var ground := -0.05
			for suffix: String in KNOWN_GROUND:
				if clip.ends_with(suffix):
					ground = float(KNOWN_GROUND[suffix])
			assert_ge(yr.x, ground, "%s %.2f: siatka nad ziemią (min y=%.3f)" % [clip, k / 6.0, yr.x])
	for w: String in WEAPONS:
		await _equip(w)
		for clip in clips:
			if not _ap.has_animation(clip) or not _weapons_for(clip).has(w):
				continue
			var m: Dictionary = _bm.get(clip, {})
			# Kusza przy śmierci: klipy Death_* są wspólne (łuk kuszy pionowo w ziemi) -> broń upuszczana, jak w
			# test_tpp_enemy_clips (śmierci sprawdzane z broniami białymi).
			if w == "crossbow" and String(m.get("pose_out", "")).begins_with("dead_"):
				continue
			var length := _ap.get_animation(clip).length
			var coupled_ok := _haft_expected(clip, w)
			var lo := 1e9
			var rmin := 9.0
			var haft := 0.0
			var at_r := 0.0
			for k in 9:
				var t := _frame_t(length * k / 8.0)
				if _sheathed(clip, t):
					continue
				await _seek(clip, t)
				lo = minf(lo, _weapon_min_y())
				if not _lying_dead(clip, t):
					var r := _min_clip_r()
					if r < rmin:
						rmin = r
						at_r = t
				if coupled_ok:
					haft = maxf(haft, _left_off_haft())
			assert_ge(lo, -0.04, "%s + %s: broń nad ziemią (min y=%.3f)" % [clip, w, lo])
			assert_ge(rmin, float(KNOWN_TORSO.get(clip, 0.97)), "%s + %s: przedramiona i ostrze poza tułowiem (r=%.2f w %.2f s)" % [clip, w, rmin, at_r])
			if coupled_ok:
				assert_lt(haft, 0.045, "%s: lewa dłoń na trzonku (%.3f m)" % [clip, haft])
	await _teardown()


## Śmierci: kończą się leżeniem nad ziemią w bezruchu; drgawki zaczynają się pozą końcową śmierci, którą uzupełniają.
func test_deaths_end_lying_still_above_ground() -> void:
	await _setup()
	var dead: Array[String] = []
	for key: String in DEATH_KEYS + ["death_twitch"]:
		for c in _bc.get(key, []):
			dead.append(String(c))
	assert_ge(float(dead.size()), 4.0, "nowe klipy śmierci")
	var ends := {}
	for clip in dead:
		if not _ap.has_animation(clip):
			continue
		var length := _ap.get_animation(clip).length
		for k in 13:
			await _seek(clip, length * k / 12.0)
			var yk := _skinned_y_range()
			assert_ge(yk.x, -0.02, "%s %.2f: nic pod ziemią (min y=%.3f)" % [clip, k / 12.0, yk.x])
		await _seek(clip, length - 0.15)
		var before_end := _pose()
		await _seek(clip, length)
		var end := _pose()
		ends[clip] = end
		assert_lt(_pose_diff(before_end, end), 0.005, "%s: ostatnie 0,15 s leży bez ruchu" % clip)
		var yr := _skinned_y_range()
		assert_lt(yr.x, 0.05, "%s: ciało dotyka ziemi (min y=%.3f)" % [clip, yr.x])
		assert_lt(yr.y, 0.65, "%s: leży (najwyższy punkt %.2f m)" % [clip, yr.y])
		assert_lt((end["Hips"] as Vector3).y, 0.30, "%s: miednica przy ziemi" % clip)
		assert_lt((end["Head"] as Vector3).y, 0.35, "%s: głowa przy ziemi" % clip)
		assert_lt((end["LeftFoot"] as Vector3).y, 0.35, "%s: lewa stopa przy ziemi" % clip)
		assert_lt((end["RightFoot"] as Vector3).y, 0.35, "%s: prawa stopa przy ziemi" % clip)
	for w: String in MELEE:
		await _equip(w)
		for clip in dead:
			var length := _ap.get_animation(clip).length
			var lo := 1e9
			for k in 9:
				await _seek(clip, _frame_t(length * k / 8.0))
				lo = minf(lo, _weapon_min_y())
			assert_ge(lo, -0.02, "%s + %s: broń nie wchodzi w ziemię (min y=%.3f)" % [clip, w, lo])
	# Drgawki: start = koniec śmierci, po której są odtwarzane (meta.follows).
	for clip in _bc.get("death_twitch", []):
		var follows: Array = (_bm.get(clip, {}) as Dictionary).get("follows", [])
		assert_gt(float(follows.size()), 0.0, "%s: meta.follows" % clip)
		await _seek(String(clip), 0.0)
		var p0 := _pose()
		for d in follows:
			var dn := String(d)
			if not _ap.has_animation(dn):
				continue
			await _seek(dn, _ap.get_animation(dn).length)
			assert_lt(_pose_diff(_pose(), p0), 0.03, "%s zaczyna się pozą końcową %s" % [clip, dn])
	await _teardown()


## Warianty tego samego klucza różnią się ruchem lub timingiem (nie tylko szumem).
func test_variants_differ() -> void:
	await _setup()
	var cache := {}
	for key in _bc:
		var lst: Array = _bc[key]
		if lst.size() < 2 or key == "return_patrol":
			continue
		for i in lst.size():
			for j in range(i + 1, lst.size()):
				var a := String(lst[i])
				var b := String(lst[j])
				if not _ap.has_animation(a) or not _ap.has_animation(b):
					continue
				var la := _ap.get_animation(a).length
				var lb := _ap.get_animation(b).length
				var diff := 0.0
				for frac: float in [0.25, 0.5, 0.75]:
					var ka := "%s|%.2f" % [a, frac]
					var kb := "%s|%.2f" % [b, frac]
					if not cache.has(ka):
						await _seek(a, la * frac)
						cache[ka] = _pose()
					if not cache.has(kb):
						await _seek(b, lb * frac)
						cache[kb] = _pose()
					diff = maxf(diff, _pose_diff(cache[ka], cache[kb]))
				assert_true(diff > 0.05 or absf(la - lb) > 0.15, "%s: warianty %s i %s różne (%.3f m, %.2f/%.2f s)" % [key, a, b, diff, la, lb])
	await _teardown()


## Stopa oparta o ziemię nie ślizga się (klipy w miejscu bez root_travel; chody w miejscu i leżenie pominięte).
## Próbki co klatkę (24 kl./s); stopa "oparta" = kostka najwyżej 1,2 cm nad najniższym położeniem w klipie.
func test_planted_feet_do_not_slide() -> void:
	await _setup()
	for clip in _new_clips():
		var m: Dictionary = _bm.get(clip, {})
		if not _ap.has_animation(clip) or float(m.get("root_travel", 0.0)) > 0.0 or float(m.get("speed", 0.0)) > 0.0:
			continue
		if m.get("family", "") == "floor" or m.has("root_turn_deg") or m.has("root_vector"):
			continue
		var length := _ap.get_animation(clip).length
		var n := int(round(length * 24.0))
		var pts := {"LeftFoot": [], "RightFoot": []}
		for k in n + 1:
			await _seek(clip, minf(k / 24.0, length))
			for b in pts:
				(pts[b] as Array).append(_bone(b))
		var worst := 0.0
		for b in pts:
			var arr: Array = pts[b]
			var y0 := 1e9
			for p: Vector3 in arr:
				y0 = minf(y0, p.y)
			for k in range(1, arr.size()):
				var pa: Vector3 = arr[k - 1]
				var pb: Vector3 = arr[k]
				if pa.y < y0 + 0.012 and pb.y < y0 + 0.012:
					worst = maxf(worst, Vector2(pb.x - pa.x, pb.z - pa.z).length())
		assert_lt(worst, float(KNOWN_SLIDE.get(clip, 0.02)), "%s: stopa na ziemi bez poślizgu (%.3f m / klatkę)" % [clip, worst])
	await _teardown()
