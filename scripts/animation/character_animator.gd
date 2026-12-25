class_name CharacterAnimator
extends Node3D

## Obsługa animowanego modelu postaci UAL 1 + klipów z Blendera (Z2.3, Z3.2):
## - kości dłoni RightHand i LeftHand profilu humanoidalnego (BoneAttachment3D) dla broni w dłoni (sekcja 4.2),
## - markery okien trafień wczytywane z data/anim_map.json,
## - stany wyciągania i chowania broni oraz uników.
## 22.12 (system zachowań): centralna warstwa przejść —
## - priorytety klipów akcji (śmierć > powalenie > ogłuszenie > trafienie > atak > unik > taktyka > idle):
##   akcja dobrowolna nie przerywa reakcji, nic poza ożywieniem nie przerywa śmierci,
## - czasy przenikania zależne od pary klipów (sekcja behaviour.animation w data/ai_enemies.json),
## - łańcuchy klipów (np. zauważenie → zatrzymanie → obserwacja → postawa bojowa) z przerwaniem,
## - klipy z behaviour_clips / behaviour_meta (anim_map.json, agent klipów): warianty bez powtórek,
##   pętle stylu ruchu (patrol, ostrożny chód, krok w bok, zmęczenie), zdarzenia (hit, impact, commit…),
##   okna trafień z `hit`, przemieszczenie kapsuły z `root_travel`,
## - warstwa tułowia (UpperBodyOverlayModifier) na gesty w marszu i kierowanie głowy (HeadLookModifier),
## - tempo klipu chodu z rzeczywistej prędkości (bez ślizgania stóp).

signal hit_window_changed(active: bool, window_index: int)
signal action_clip_finished(clip_name: String)
## Zdarzenie z behaviour_meta.<klip>.events (hit, impact, commit, recover, release, rise, still, step_l/r…).
signal behaviour_event(event_name: StringName, clip_name: String)
## Klip zachowania doszedł do końca (także klip „hold”, który zostaje w ostatniej klatce).
signal behaviour_finished(key: StringName, clip_name: String)
## Uskok: stopa odbija się (landing = false) albo ląduje (true); foot: -1 lewa, 1 prawa.
signal evade_step(foot: int, landing: bool)

## Priorytety klipów akcji (wyższy przerywa niższy; od P_HIT w górę akcja dobrowolna nie przerywa).
const P_IDLE: int = 0
const P_TACTICAL: int = 1
const P_EVADE: int = 2
const P_ATTACK: int = 3
const P_HIT: int = 4
const P_STUN: int = 5
const P_KNOCKDOWN: int = 6
const P_DEATH: int = 7
const DEATH_MIX_SEC: float = 0.28

const ANIM_MAP_PATH := "res://data/anim_map.json"

# O15: głowa postaci ukryta przed kamerą FPP (decyzja użytkownika z 21.12).
@export var hide_head_before_camera: bool = true
## Postać oglądana z zewnątrz (przeciwnik AI): głowa widoczna, postawy broni TPP (tpp_idle_clip), klipy reakcji.
@export var third_person: bool = false

var anim_map: Dictionary = {}
var rig_instance: Node3D = null
var skeleton: Skeleton3D = null
var anim_player: AnimationPlayer = null
var right_hand_socket: BoneAttachment3D = null
var left_hand_socket: BoneAttachment3D = null

var _action_clip_active: bool = false
var _current_action_clip: String = ""
var _last_window_index: int = -1
## Generator losowy wariantów i rozrzutu (w testach: set_rng_seed).
var rng := RandomNumberGenerator.new()
var _last_variant: Dictionary = {}
var _pending_variant: String = ""

## Część zamachu (do okna trafienia) grana w wolnym tempie.
const WINDUP_SLOW_PART: float = 0.6
var _timing: Dictionary = {}

const LOWER_BODY_BONE_PARTS: Array[String] = ["UpperLeg", "LowerLeg", "Foot", "Toes"]

var _weapon_idle_clip: String = ""
var _manual_rate_hz: float = 0.0
var _manual_accum: float = 0.0
var _weapon_holstered: bool = false

## Ustawienia warstwy przejść (behaviour.animation z data/ai_enemies.json; gracz: puste = wartości domyślne).
var behaviour_cfg: Dictionary = {}
## Priorytet bieżącego klipu akcji (-1 = brak akcji, gra lokomocja).
var current_priority: int = -1
## Klucz logiczny bieżącego klipu zachowania (pusty dla zwykłych akcji).
var current_behaviour_key: StringName = &""
var overlay: UpperBodyOverlayModifier = null
var look: HeadLookModifier = null
## Płynne przejścia między akcjami (inercjalizacja) i broń, której parametry obowiązują.
var smoother: TransitionSmoother = null
var attack_body: AttackBodyModifier = null
var weapon_grip: WeaponGripModifier = null
var transition_weapon: StringName = &""
var overlay_key: StringName = &""
var _hold_at_end: bool = false
var _chain: Array[Dictionary] = []
var _chain_running: bool = false
var _chain_clip: String = ""
var _clip_to_key: Dictionary = {}
var _hit_window_cache: Dictionary = {}
var _hips_tracks: Dictionary = {}  # klip → [ścieżka obrotu bioder, ścieżka położenia]
var _death_dirs: Dictionary = {}
## Styl lokomocji: klucz zachowania dla idle / walk / run (pusty = klipy bazowe) i wybrany wariant.
var _loc_style: Dictionary = {}
var _loc_style_clip: Dictionary = {}
var _loc_weapon: StringName = &""
var _loc_speed: float = -1.0
var _event_clip: String = ""
var _event_prev: float = -1.0
var _overlay_len: float = 0.0
var _overlay_speed: float = 1.0
var _look_has_target: bool = false
var _look_weight_target: float = 0.0

## Style chodu, które łączą się z postawą broni (enemy_combatant.gd: _style_walk, _style_run).
const LAYERED_STYLES: Array[StringName] = [&"walk_patrol", &"walk_cautious", &"walk_back", &"strafe_left", &"strafe_right",
	&"tired_walk", &"pain_walk", &"fear_backpedal", &"squeeze"]
## Zachowania odtwarzane w pętli (postawy spoczynkowe i bojowe, drzemka, ogłuszenie).
const LOOPED_BEHAVIOURS: Array[StringName] = [&"idle_calm", &"idle_listen", &"idle_nervous", &"idle_heavy_breath", &"idle_doze",
	&"stance_aggressive", &"stance_defensive", &"wait_ready", &"tired_idle", &"stun_loop"]


func _ready() -> void:
	if third_person:
		hide_head_before_camera = false
	_load_anim_map()
	_setup_rig_and_sockets()


func _load_anim_map() -> void:
	var text := FileAccess.get_file_as_string(ANIM_MAP_PATH)
	if text.is_empty():
		push_error("CharacterAnimator: brak %s" % ANIM_MAP_PATH)
		return
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		anim_map = parsed


func _setup_rig_and_sockets() -> void:
	var rig_path := String(anim_map.get("rig_scene", "res://assets/models/character_rig_clips.glb"))
	if not ResourceLoader.exists(rig_path):
		rig_path = String(anim_map.get("base_package", "res://assets/models/AnimationLibrary_Godot_Standard.glb"))
	var packed := load(rig_path) as PackedScene
	if packed == null:
		push_error("CharacterAnimator: nie można załadować modelu %s" % rig_path)
		return

	rig_instance = packed.instantiate() as Node3D
	rig_instance.name = "CharacterRig"
	# Model w glTF patrzy w +Z; obracamy o 180 stopni wokół Y, by patrzył w -Z (przód kamery FPP).
	rig_instance.rotation.y = PI
	add_child(rig_instance)

	var skel_rel := String(anim_map.get("skeleton_path", "Rig/GeneralSkeleton"))
	skeleton = rig_instance.get_node_or_null(skel_rel) as Skeleton3D
	if skeleton == null:
		skeleton = _find_typed_child(rig_instance, "Skeleton3D") as Skeleton3D
	if not third_person:
		PlayerAppearance.dress(rig_instance)  # gracz: własny model zamiast siatki manekina

	var ap_rel := String(anim_map.get("animation_player_path", "AnimationPlayer"))
	anim_player = rig_instance.get_node_or_null(ap_rel) as AnimationPlayer
	if anim_player == null:
		anim_player = _find_typed_child(rig_instance, "AnimationPlayer") as AnimationPlayer

	if anim_player != null:
		_import_clips_from_scene(String(anim_map.get("clips_scene", "")))
		for path: String in anim_map.get("extra_clips_scenes", []):
			_import_clips_from_scene(path, true)
		anim_player.animation_finished.connect(_on_animation_finished)
		if third_person:
			anim_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		_prebuild_layered_clips()

	if skeleton != null:
		var bones: Dictionary = anim_map.get("bones", {})
		var r_bone := String(bones.get("hand_right", "RightHand"))
		var l_bone := String(bones.get("hand_left", "LeftHand"))

		right_hand_socket = BoneAttachment3D.new()
		right_hand_socket.name = "RightHandSocket"
		right_hand_socket.bone_name = r_bone
		skeleton.add_child(right_hand_socket)

		left_hand_socket = BoneAttachment3D.new()
		left_hand_socket.name = "LeftHandSocket"
		left_hand_socket.bone_name = l_bone
		skeleton.add_child(left_hand_socket)

		if hide_head_before_camera:
			# Ukrywamy szyję razem z głową (dziecko), bo kołnierz szyi wchodził pod obiektyw kamery FPP.
			var head_bone := String(anim_map.get("fpp_hide_bone", bones.get("head", "Head")))
			if skeleton.find_bone(head_bone) >= 0:
				var hider := HeadHiderModifier.new()
				hider.name = "HeadHider"
				hider.bone_name = StringName(head_bone)
				skeleton.add_child(hider)
		elif third_person:
			# Warstwa tułowia (gesty w marszu) i kierowanie głowy na cel — tylko widok z zewnątrz.
			overlay = UpperBodyOverlayModifier.new()
			overlay.name = "UpperBodyOverlay"
			overlay.influence = 0.0
			overlay.active = false
			skeleton.add_child(overlay)
			look = HeadLookModifier.new()
			look.name = "HeadLook"
			look.neck_bone = StringName(bones.get("neck", "Neck"))
			look.head_bone = StringName(bones.get("head", "Head"))
			look.influence = 0.0
			look.active = false
			skeleton.add_child(look)
		smoother = TransitionSmoother.new()
		smoother.animator = self
		skeleton.add_child(smoother)
		attack_body = AttackBodyModifier.new()  # całe ciało w atakach; przed chwytem broni
		attack_body.animator = self
		skeleton.add_child(attack_body)
		weapon_grip = WeaponGripModifier.new()  # dłonie na rękojeści; samo pilnuje, żeby działać ostatnie
		weapon_grip.animator = self
		skeleton.add_child(weapon_grip)
		order_modifiers()
		if hide_head_before_camera:
			var view := PlayerBodyView.new()  # głowa w cieniu i po śmierci
			view.name = "PlayerBodyView"
			view.animator = self
			add_child(view)
		_build_clip_key_index()


## Dokłada do AnimationPlayer modelu postaci klipy z innego pliku .glb (ruch i walka z pakietu).
## Oba pliki są retargetowane przy imporcie na SkeletonProfileHumanoid (assets/retarget/*_bone_map.tres),
## więc ścieżki animacji to %GeneralSkeleton:<kość profilu> i pasują do każdego z tych szkieletów.
## Ścieżki do kości, których model nie ma (np. Root), są pomijane. Klipy z pakietu mają pierwszeństwo.
## once: biblioteka klipów jest wspólna dla wszystkich postaci, więc dodatkowy plik podmienia klipy tylko raz.
func _import_clips_from_scene(clips_path: String, once: bool = false) -> void:
	if clips_path.is_empty() or clips_path == String(anim_map.get("rig_scene", "")):
		return
	if not ResourceLoader.exists(clips_path):
		push_error("CharacterAnimator: brak pliku klipów %s" % clips_path)
		return
	var clips_inst := (load(clips_path) as PackedScene).instantiate()
	var src := _find_typed_child(clips_inst, "AnimationPlayer") as AnimationPlayer
	if src == null:
		clips_inst.free()
		return
	var lib: AnimationLibrary = null
	if anim_player.has_animation_library(&""):
		lib = anim_player.get_animation_library(&"")
	else:
		lib = AnimationLibrary.new()
		anim_player.add_animation_library(&"", lib)
	var done := "klipy_" + clips_path.get_file().get_basename()
	if once and lib.has_meta(done):
		clips_inst.free()
		return
	lib.set_meta(done, true)
	for lib_name in src.get_animation_library_list():
		var src_lib := src.get_animation_library(lib_name)
		for clip_name in src_lib.get_animation_list():
			var anim := src_lib.get_animation(clip_name).duplicate(true) as Animation
			for t in range(anim.get_track_count() - 1, -1, -1):
				var tp := anim.track_get_path(t)
				if skeleton != null and tp.get_subname_count() > 0 and skeleton.find_bone(String(tp.get_subname(0))) < 0:
					anim.remove_track(t)
			if lib.has_animation(clip_name):
				lib.remove_animation(clip_name)
			lib.add_animation(clip_name, anim)
	clips_inst.free()


## Kolejność działania modyfikatorów (kolejność dzieci szkieletu). Kusza FPP jest po wygładzaniu, bo trzyma się
## kamery i sama liczy opuszczenie przy zmianie broni; chwyt zawsze ostatni.
const MODIFIER_ORDER: Array[String] = ["HeadHider", "UpperBodyOverlay", "HeadLook", "AttackBody", "BlockPose",
	"TransitionSmoother", "CrossbowFpp", "WeaponGrip"]


## Wołane po każdym dodaniu modyfikatora do szkieletu. Pozostałe dzieci zostają przed nimi.
func order_modifiers() -> void:
	var nodes: Array[Node] = []
	for n in MODIFIER_ORDER:
		var m := skeleton.get_node_or_null(n)
		if m != null:
			nodes.append(m)
	var from := skeleton.get_child_count() - nodes.size()
	for i in nodes.size():
		if skeleton.get_child(from + i) != nodes[i]:
			for m in nodes:
				skeleton.move_child(m, -1)
			return


## Stan broni dla modyfikatorów szkieletu (null: postać bez kontrolera broni, np. mieszkaniec).
func _combat() -> MeleeWeaponController:
	var p := get_parent() as PlayerController
	return p.weapon_controller as MeleeWeaponController if p != null else null


func is_blocking() -> bool:
	var c := _combat()
	return c != null and c.is_blocking()


## Udział pozy bloku 0..1.
func get_block_blend() -> float:
	var c := _combat()
	return c.block_pose.blend if c != null and c.block_pose != null and c.block_pose.active else 0.0


func is_reloading() -> bool:
	var c := _combat()
	return c != null and c.reloading


func _find_typed_child(root_node: Node, cls: String) -> Node:
	for child in root_node.get_children():
		if child.is_class(cls):
			return child
		var found := _find_typed_child(child, cls)
		if found != null:
			return found
	return null


func _process(delta: float) -> void:
	if ragdoll != null and ragdoll.active:
		return  # ciało pod fizyką: bez animacji, LOD i modyfikatorów
	_tick_attack_timing()
	# Postacie z zewnątrz: animację przesuwa ten skrypt, blisko co klatkę, daleko rzadziej (set_update_rate).
	if third_person and anim_player != null:
		_manual_accum += delta
		if _manual_rate_hz <= 0.0 or _manual_accum >= 1.0 / _manual_rate_hz:
			anim_player.advance(_manual_accum)
			_manual_accum = 0.0
	var w_idx := get_active_hit_window_index()
	if w_idx != _last_window_index:
		_last_window_index = w_idx
		hit_window_changed.emit(w_idx >= 0, w_idx)
	_tick_behaviour_events()
	_tick_evade()
	_tick_evade_lift(delta)
	_tick_overlay(delta)
	_tick_look(delta)


## Przejście od pozy widocznej teraz (data/combat_feel.json „transitions”); max_sec skraca je.
func smooth(kind: StringName, max_sec: float = -1.0) -> void:
	if smoother != null:
		smoother.request(kind, transition_weapon, max_sec)


## Ragdoll rządzi kośćmi, a daleki LOD (rzadkie klatki) nie potrzebuje przejść.
func skips_smoothing() -> bool:
	return _manual_rate_hz > 0.0 or is_ragdolling()


## Czas [s] od startu klipu do otwarcia pierwszego okna trafienia (-1 bez okien).
func _time_to_hit_window(clip: String, speed: float, start_frac: float) -> float:
	var w := get_hit_windows(clip)
	var anim := anim_player.get_animation(clip)
	if w.is_empty() or anim == null:
		return -1.0
	return maxf(0.0, float((w[0] as Array)[0]) - start_frac) * anim.length / maxf(speed, 0.05)


func has_clip(clip_name: String) -> bool:
	return anim_player != null and not clip_name.is_empty() and anim_player.has_animation(clip_name)


func resolve_locomotion_clip(key: String) -> String:
	var clips: Dictionary = anim_map.get("locomotion_clips", {})
	var primary := String(clips.get(key, ""))
	if has_clip(primary):
		return primary
	var fallback := String(clips.get(key + "_fallback", ""))
	if has_clip(fallback):
		return fallback
	var stripped := primary.replace("_Loop", "")
	if has_clip(stripped):
		return stripped
	return ""


func set_weapon_idle_clip(clip_name: String) -> void:
	_weapon_idle_clip = clip_name


func is_weapon_holstered() -> bool:
	return _weapon_holstered


func get_right_hand_socket() -> BoneAttachment3D:
	return right_hand_socket


func get_left_hand_socket() -> BoneAttachment3D:
	return left_hand_socket


## Obrót montażu broni w przestrzeni kości dłoni. Retargeting na profil humanoidalny zmienia obrót
## kości dłoni wokół jej osi (zmierzone 21.12: prawa +90°, lewa −90° wokół Y względem DEF-hand UAL 1).
func get_hand_mount_basis(right: bool) -> Basis:
	var cfg: Dictionary = anim_map.get("hand_mount_rotation_deg", {})
	var deg: Array = cfg.get("right" if right else "left", [0.0, 0.0, 0.0])
	if deg.size() != 3:
		return Basis.IDENTITY
	return Basis.from_euler(Vector3(deg_to_rad(float(deg[0])), deg_to_rad(float(deg[1])), deg_to_rad(float(deg[2]))))


## Przesunięcie oprawki broni w przestrzeni gniazda dłoni: środek zaciśniętej pięści zamiast nadgarstka.
func get_hand_mount_offset(right: bool) -> Vector3:
	var cfg: Dictionary = anim_map.get("hand_mount_offset", {})
	var v: Array = cfg.get("right" if right else "left", [0.0, 0.0, 0.0])
	if v.size() != 3:
		return Vector3.ZERO
	return Vector3(float(v[0]), float(v[1]), float(v[2]))


func play_locomotion(state_name: StringName) -> void:
	if anim_player == null:
		return
	# Po uskoku postać już idzie dalej: dostawienie nogi z klipu ustępuje krokowi.
	if state_name != &"idle" and is_evade_clip():
		cancel_action_clip()
	if _action_clip_active:
		return
	var target := ""
	var armed := not _weapon_holstered and has_clip(_weapon_idle_clip)
	var style_clip := String(_loc_style_clip.get(state_name, ""))
	if has_clip(style_clip):
		# Styl z systemu zachowań (patrol, ostrożny chód, krok w bok, zmęczenie, postawa bojowa…).
		target = style_clip
		var meta := get_behaviour_meta(style_clip)
		if armed and not bool(meta.get("weapon_safe", false)) and state_name != &"idle":
			target = get_upper_body_layered_clip(style_clip, _weapon_idle_clip)
	elif state_name == &"idle" and armed:
		target = _weapon_idle_clip
	else:
		target = resolve_locomotion_clip(String(state_name))
		# Z bronią w ręku nogi idą z klipu ruchu, a tułów, ręce i palce trzymają postawę z idle_clip broni.
		if armed and not target.is_empty():
			target = get_upper_body_layered_clip(target, _weapon_idle_clip)
	if target.is_empty():
		return
	if anim_player.current_animation != target or not anim_player.is_playing():
		var anim := anim_player.get_animation(target)
		if anim != null and (state_name in [&"idle", &"walk", &"run", &"fall"] or has_clip(style_clip)):
			_set_loop(anim, true)
		anim_player.speed_scale = 1.0
		var from := anim_player.current_animation
		smooth(&"move")
		var mix := _transition_blend(from, target, P_IDLE, 0.12)
		# Gracz: przejście robi w całości wygładzanie (bez nakładania dwóch przenikań).
		if smoother != null and TransitionSmoother.enabled and not skips_smoothing() and not third_person:
			mix = 0.0
		anim_player.play(target, mix)
		# Postawa z bronią: losowa faza oddechu, żeby dłonie nie ruszały się zawsze tak samo.
		if (target == _weapon_idle_clip or has_clip(style_clip)) and anim != null and anim.length > 0.1:
			anim_player.seek(rng.randf() * anim.length, false)
	_sync_gait_speed(state_name, style_clip)


## Tempo klipu chodu/biegu z prędkości postaci (bez ślizgania stóp). Gracz FPP nie podaje prędkości (-1).
func _sync_gait_speed(state_name: StringName, _style_clip: String) -> void:
	if _loc_speed < 0.0 or anim_player == null:
		return
	if state_name != &"walk" and state_name != &"run":
		anim_player.speed_scale = 1.0
		return
	var nominal := get_gait_nominal_speed(state_name)
	var lim: Array = behaviour_cfg.get("gait_scale_limits", [0.55, 1.6])
	anim_player.speed_scale = clampf(_loc_speed / maxf(nominal, 0.1), float(lim[0]), float(lim[1]))


## Styl lokomocji z systemu zachowań: klucze behaviour_clips dla idle / walk / run (pusty = klip bazowy).
## Wariant pętli losowany przy zmianie klucza (bez powtórki poprzedniego).
func set_locomotion_style(idle_key: StringName, walk_key: StringName, run_key: StringName = &"", weapon_id: StringName = &"") -> void:
	_loc_weapon = weapon_id
	for pair: Array in [[&"idle", idle_key], [&"walk", walk_key], [&"run", run_key]]:
		var state: StringName = pair[0]
		var key: StringName = pair[1]
		if _loc_style.get(state, &"") == key and (key == &"" or _loc_style_clip.has(state)):
			continue
		_loc_style[state] = key
		var clip := resolve_behaviour_clip(key, weapon_id) if key != &"" else ""
		if clip.is_empty():
			_loc_style_clip.erase(state)
		else:
			_loc_style_clip[state] = clip


## Prędkość, dla której klip chodu/biegu stylu ma stopy bez poślizgu [m/s]: behaviour_meta.<klip>.speed
## (agent klipów), inaczej behaviour.animation.gait_speed[klucz / stan].
func get_gait_nominal_speed(state_name: StringName) -> float:
	var speeds: Dictionary = behaviour_cfg.get("gait_speed", {})
	var fallback := float(speeds.get(String(state_name), 3.2 if state_name == &"walk" else 5.2))
	var style_clip := String(_loc_style_clip.get(state_name, ""))
	if not has_clip(style_clip):
		return fallback
	var meta := get_behaviour_meta(style_clip)
	if meta.has("speed") and float(meta["speed"]) > 0.05:
		return float(meta["speed"])
	return float(speeds.get(String(_loc_style.get(state_name, "")), fallback))


func get_locomotion_style(state: StringName) -> StringName:
	return _loc_style.get(state, &"")


## Rzeczywista prędkość pozioma postaci [m/s] do synchronizacji tempa chodu (AI co klatkę).
func set_locomotion_speed(speed: float) -> void:
	_loc_speed = speed


## Kości nóg (profil humanoidalny), które przy chodzeniu z bronią biorą pozę z klipu ruchu.
func is_lower_body_bone(bone: String) -> bool:
	for part in LOWER_BODY_BONE_PARTS:
		if bone.contains(part):
			return true
	return false


## Biblioteka klipów jest wspólna dla wszystkich postaci, a każda zmiana klipu (także zapis tej samej wartości)
## kasuje pamięć ścieżek każdej z nich (ok. 3 ms odbudowy na postać), dlatego tylko przy faktycznej zmianie.
static func _set_loop(anim: Animation, loop: bool) -> void:
	var mode := Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
	if anim.loop_mode != mode:
		anim.loop_mode = mode


## Wszystkie klipy warstwowe (nogi + postawa broni) budowane raz, przy pierwszej postaci, zamiast w trakcie gry.
func _prebuild_layered_clips() -> void:
	var lib := anim_player.get_animation_library(&"")
	if lib == null or lib.has_meta(&"layered_ready"):
		return
	lib.set_meta(&"layered_ready", true)
	EvadeClips.prebuild(self)
	var base: Array[String] = []
	for key: String in ["walk", "run", "jump", "fall", "land"]:
		var clip := resolve_locomotion_clip(key)
		if not clip.is_empty():
			base.append(clip)
			if key in ["walk", "run", "fall"]:
				_set_loop(anim_player.get_animation(clip), true)
	# Pętle ustawione z góry: późniejsza zmiana w walce odświeżałaby animacje wszystkich postaci naraz.
	var behaviours: Dictionary = anim_map.get("behaviour_clips", {})
	for key: String in behaviours:
		var style := key.get_slice("@", 0)
		for clip: Variant in behaviours[key]:
			if has_clip(String(clip)) and (StringName(style) in LOOPED_BEHAVIOURS or bool(get_behaviour_meta(String(clip)).get("loop", false))):
				_set_loop(anim_player.get_animation(String(clip)), true)
	var weapons: Dictionary = anim_map.get("weapons", {})
	for weapon_id: String in weapons:
		var cfg: Dictionary = weapons[weapon_id]
		for aim_key: String in ["aim_clip", "tpp_aim_clip"]:
			if has_clip(String(cfg.get(aim_key, ""))):
				_set_loop(anim_player.get_animation(String(cfg[aim_key])), true)
		for idle_key: String in ["idle_clip", "tpp_idle_clip"]:
			var idle := String(cfg.get(idle_key, ""))
			if not has_clip(idle):
				continue
			_set_loop(anim_player.get_animation(idle), true)
			var lowers := base.duplicate()
			if idle_key == "tpp_idle_clip":
				for style in LAYERED_STYLES:
					for clip in _behaviour_pool(style, StringName(weapon_id)):
						_set_loop(anim_player.get_animation(clip), true)
						if not bool(get_behaviour_meta(clip).get("weapon_safe", false)):
							lowers.append(clip)
			for lower: String in lowers:
				get_upper_body_layered_clip(lower, idle)


## Klip warstwowy: ścieżki nóg z lower_clip, a reszta szkieletu (biodra, tułów, ręce, palce) z upper_clip.
## Budowany raz i trzymany w bibliotece AnimationPlayer pod nazwą "<lower>+<upper>".
func get_upper_body_layered_clip(lower_clip: String, upper_clip: String) -> String:
	var layered := "%s+%s" % [lower_clip, upper_clip]
	if has_clip(layered):
		return layered
	var lower := anim_player.get_animation(lower_clip)
	var upper := anim_player.get_animation(upper_clip)
	if lower == null or upper == null:
		return lower_clip
	var out := lower.duplicate(true) as Animation
	for t in range(out.get_track_count() - 1, -1, -1):
		var tp := out.track_get_path(t)
		if tp.get_subname_count() > 0 and not is_lower_body_bone(String(tp.get_subname(0))):
			out.remove_track(t)
	for t in upper.get_track_count():
		var tp := upper.track_get_path(t)
		if tp.get_subname_count() == 0 or is_lower_body_bone(String(tp.get_subname(0))):
			continue
		var nt := out.add_track(upper.track_get_type(t))
		out.track_set_path(nt, tp)
		out.track_set_interpolation_type(nt, upper.track_get_interpolation_type(t))
		var keys := upper.track_get_key_count(t)
		for k in keys:
			var kt := upper.track_get_key_time(t, k)
			if kt > out.length + 0.0001:
				break
			out.track_insert_key(nt, kt, upper.track_get_key_value(t, k))
	var lib := anim_player.get_animation_library(&"")
	lib.add_animation(layered, out)
	return layered


func set_rng_seed(seed_value: int) -> void:
	rng.seed = seed_value
	_last_variant.clear()


func pick_attack_variant(base_clip: String, options: Array) -> String:
	var valid: Array[String] = []
	for o in options:
		if has_clip(String(o)):
			valid.append(String(o))
	if valid.is_empty():
		return base_clip
	# Bez powtórki żadnego z ostatnich N wariantów (attack_variant_history, przycinane do liczby wariantów - 1).
	var history: Array = _last_variant.get(base_clip, [])
	var keep := mini(int(anim_map.get("attack_variant_history", 1)), valid.size() - 1)
	var pool: Array[String] = []
	for v in valid:
		if not (v in history.slice(maxi(history.size() - keep, 0))):
			pool.append(v)
	if pool.is_empty():
		pool = valid
	var chosen := pool[rng.randi_range(0, pool.size() - 1)]
	history.append(chosen)
	_last_variant[base_clip] = history.slice(maxi(history.size() - 4, 0))
	return chosen


## Hak dla MeleeWeaponController: losowy klip lekkiego ataku broni (bez powtórek z ostatnich N).
## alt_index wybiera wpis z light_clips (gdy broń ma ich więcej niż jeden).
func pick_light_attack_clip(weapon_id: StringName, alt_index: int = 0) -> String:
	var w_cfg: Dictionary = (anim_map.get("weapons", {}) as Dictionary).get(String(weapon_id), {})
	var clips: Array = w_cfg.get("light_clips", [])
	if clips.is_empty():
		return ""
	var base := String(clips[alt_index % clips.size()])
	var variants: Dictionary = anim_map.get("attack_variants", {})
	_pending_variant = pick_attack_variant(base, variants[base]) if variants.has(base) else base
	return _pending_variant


## FPP: przy ugięciu biodra schodzą ok. 19 cm, a kamera tylko o część tego, więc dłonie z bronią znikały pod
## kadrem. Tyle tej różnicy oddaje model (w górę). TODO(blocker: B267): udział i limit do strojenia.
const FPP_EVADE_LIFT_SHARE: float = 0.7
const FPP_EVADE_LIFT_MAX: float = 0.12
var _evade_lift: float = 0.0
var _evade_hips_y: float = 0.0
var _rig_rest_y: float = NAN
## Noga odbicia ostatniego uskoku („L” / „R”) i czas klipu, do którego kroki już ogłoszono (evade_step).
var last_push_foot: String = "R"
var _evade_pos: float = -1.0


## Uskok (EvadeClips): duration = czas ruchu kapsuły, klip ma potem jeszcze krótkie dostawienie nogi.
## lateral = boczna składowa wejścia ruchu (skosy). Zwraca czas całego klipu (0 = reakcja nie pozwala).
func play_dodge(dir_name: StringName, duration: float, lateral: float = 0.0) -> float:
	var push := EvadeClips.push_foot(dir_name, lateral, _foot_height("LeftFoot"), _foot_height("RightFoot"), last_push_foot, is_evade_clip())
	var clip := EvadeClips.clip_name(dir_name, push)
	var layered := "%s+%s" % [clip, _weapon_idle_clip]
	if not _weapon_holstered and has_clip(layered):
		clip = layered
	var length := play_action_clip(clip, EvadeClips.MOVE_SEC / maxf(duration, 0.05), false, P_EVADE)
	if length > 0.0:
		last_push_foot = push
		_evade_pos = 0.0
	return length


## Trwa klip uskoku (razem z dostawieniem nogi po zakończeniu ruchu).
func is_evade_clip() -> bool:
	return _action_clip_active and current_priority == P_EVADE and _evade_pos >= 0.0 and _current_action_clip.begins_with("Dodge_")


func _foot_height(bone: String) -> float:
	var idx := skeleton.find_bone(bone) if skeleton != null else -1
	return skeleton.get_bone_global_pose(idx).origin.y if idx >= 0 else 0.0


func _tick_evade_lift(delta: float) -> void:
	if third_person or rig_instance == null or skeleton == null:
		return
	if is_nan(_rig_rest_y):
		_rig_rest_y = rig_instance.position.y
	var hips := skeleton.find_bone("Hips")
	var hips_y := skeleton.get_bone_pose_position(hips).y
	var want := 0.0
	if is_evade_clip():
		want = clampf((_evade_hips_y - hips_y) * FPP_EVADE_LIFT_SHARE, 0.0, FPP_EVADE_LIFT_MAX)
	else:
		_evade_hips_y = hips_y
	_evade_lift = move_toward(_evade_lift, want, 0.9 * delta)
	rig_instance.position.y = _rig_rest_y + _evade_lift


func _tick_evade() -> void:
	if _evade_pos < 0.0:
		return
	if not is_evade_clip():
		_evade_pos = -1.0
		return
	var pos := anim_player.current_animation_position
	var push := -1 if last_push_foot == "L" else 1
	if _evade_pos < EvadeClips.PUSH_SEC * 0.5 and pos >= EvadeClips.PUSH_SEC * 0.5:
		evade_step.emit(push, false)
	if _evade_pos < EvadeClips.LAND_SEC and pos >= EvadeClips.LAND_SEC:
		evade_step.emit(-push, true)
	_evade_pos = pos


func play_draw_weapon() -> float:
	_weapon_holstered = false
	# FPP: klip sięga za plecy poza kadr; zmianę broni pokazuje dołek rąk (TransitionSmoother.dip).
	if not third_person and smoother != null and TransitionSmoother.enabled:
		cancel_action_clip()
		return TransitionSmoother.cfg_value(transition_weapon, "switch")
	var clip := resolve_locomotion_clip("draw")
	return play_action_clip(clip, 1.0, false, P_TACTICAL)


func play_holster_weapon() -> float:
	_weapon_holstered = true
	var clip := resolve_locomotion_clip("holster")
	return play_action_clip(clip, 1.0, false, P_TACTICAL)


func play_timed_action_clip(clip_name: String, desired_duration: float, priority: int = P_ATTACK) -> float:
	if not has_clip(clip_name):
		return 0.0
	var anim := anim_player.get_animation(clip_name)
	var length := anim.length if anim != null else desired_duration
	var speed := (length / desired_duration) if desired_duration > 0.001 and length > 0.001 else 1.0
	return play_action_clip(clip_name, speed, false, priority)


## Czy klip o priorytecie `priority` może teraz wejść: reakcji (od P_HIT) nie przerywa nic niższego,
## śmierci nic poza ożywieniem (cancel_action_clip(true)).
func can_interrupt(priority: int) -> bool:
	if not _action_clip_active or current_priority < 0:
		return true
	if current_priority >= P_HIT:
		return priority >= current_priority
	return true


## keep_pose_at_end: po końcu klipu zostaje jego ostatnia poza (do następnego klipu). start_frac (0..1): ułamek klipu pomijany na starcie (24.12, szybka walka: wejście od razu w zamach).
func play_action_clip(clip_name: String, speed_scale: float = 1.0, keep_pose_at_end: bool = false, priority: int = P_ATTACK, loop: bool = false, start_frac: float = 0.0) -> float:
	if not has_clip(clip_name):
		return 0.0
	if not can_interrupt(priority):
		return 0.0
	var from_clip := anim_player.current_animation
	if not _chain_running:
		_chain.clear()
		_chain_clip = ""
	_hold_at_end = keep_pose_at_end
	_timing = {}
	current_behaviour_key = &""
	if priority >= P_EVADE:
		stop_overlay(0.12)
	# Skok i lądowanie z bronią: nogi z klipu, postawa broni bez zmian.
	if not _weapon_holstered and has_clip(_weapon_idle_clip):
		for key in ["jump", "fall", "land"]:
			if clip_name == resolve_locomotion_clip(key):
				clip_name = get_upper_body_layered_clip(clip_name, _weapon_idle_clip)
				break
	# Losowy wariant ataku (bez powtórek z ostatnich N) i lekki rozrzut tempa ciosu.
	var variants: Dictionary = anim_map.get("attack_variants", {})
	if clip_name == _pending_variant:
		_pending_variant = ""
	elif variants.has(clip_name):
		clip_name = pick_attack_variant(clip_name, variants[clip_name])
	if (anim_map.get("hit_windows", {}) as Dictionary).has(clip_name):
		var jit := float(anim_map.get("attack_speed_jitter", 0.0))
		speed_scale *= 1.0 + rng.randf_range(-jit, jit)
	var anim := anim_player.get_animation(clip_name)
	if anim != null:
		_set_loop(anim, loop)
	_action_clip_active = true
	_current_action_clip = clip_name
	current_priority = priority
	_last_window_index = -1
	_event_clip = clip_name
	_event_prev = -1.0
	anim_player.speed_scale = maxf(speed_scale, 0.05)
	# Płynne przejście między wariantami (każdy zaczyna i kończy się pozą gardy).
	var is_attack := (anim_map.get("hit_windows", {}) as Dictionary).has(clip_name)
	var blend := float(anim_map.get("attack_blend_time", 0.1)) if is_attack else 0.06
	if is_attack and CombatTuning.section("tempo").has("attack_blend_sec"):
		blend = float(CombatTuning.section("tempo")["attack_blend_sec"])
	var mix := _transition_blend(from_clip, clip_name, priority, blend)
	if smoother != null and priority >= P_HIT:
		# Trafienie, ogłuszenie, powalenie, śmierć: poza dokładnie z klipu (chwyt oburącz, broń przy ziemi),
		# tylko zwykłe przenikanie AnimationPlayera jak dotąd.
		smoother.reset()
		if priority >= P_DEATH:  # śmierć w środku ciosu: dłonie mają daleką drogę, przenikanie nie może być skokiem
			mix = maxf(mix, DEATH_MIX_SEC)
	elif smoother != null and TransitionSmoother.enabled and not skips_smoothing():
		var kind := &"action"
		if priority == P_EVADE:
			kind = &"dodge"
		elif is_attack:
			kind = &"chain" if has_clip(from_clip) and not get_hit_windows(from_clip).is_empty() else &"attack"
		elif clip_name.ends_with("_Charge"):
			kind = &"charge"
		# Przejście musi się skończyć przed oknem trafienia — broń i hitbox są wtedy dokładnie w klipie.
		var limit := _time_to_hit_window(clip_name, anim_player.speed_scale, start_frac)
		smooth(kind, limit * 0.9 if limit >= 0.0 else -1.0)
		# Gracz (bez tabeli przenikań) i ciosy: całe przejście robi wygładzanie, krótki crossfade by „strzelał”.
		if is_attack or not third_person:
			mix = 0.0  # ciosy: przejście robi wygładzanie (czas i krzywa per broń), nie sztywne 0,05 s
	anim_player.play(clip_name, mix)
	anim_player.advance(0.0)
	if start_frac > 0.0 and anim != null:
		anim_player.seek(clampf(start_frac, 0.0, 0.9) * anim.length, true)
	var length := anim.length if anim != null else 0.0
	return length / anim_player.speed_scale


## Tempo ciosu w trzech częściach (bez zmian w klipie): wolne wejście w zamach, szybkie cięcie, wolniejszy
## wybieg. windup_sec = czas od początku klipu do okna trafienia; 0.6 zamachu jest wolne, reszta w tempie
## cięcia. Krótszy zamach niż naturalny nie przyspiesza klipu. Zwraca nowy czas trwania (0 = bez zmian).
func set_attack_timing(windup_sec: float, recover_speed: float = 1.0) -> float:
	if not _action_clip_active or anim_player == null:
		return 0.0
	var clip := anim_player.current_animation
	var plan := plan_attack_timing(clip, anim_player.speed_scale, anim_player.current_animation_position, windup_sec, recover_speed)
	if plan.is_empty():
		return 0.0
	_timing = plan
	anim_player.speed_scale = float(plan["s1"])
	return (float(plan["a"]) - float(plan["start"])) / float(plan["s1"]) \
		+ (float(plan["b"]) - float(plan["a"])) / float(plan["s2"]) \
		+ (anim_player.current_animation_length - float(plan["b"])) / float(plan["s3"])


## Plan tempa (czasy w sekundach klipu): start, a = koniec wolnej części, w = okno, b = koniec cięcia.
func plan_attack_timing(clip: String, speed: float, start: float, windup_sec: float, recover_speed: float = 1.0) -> Dictionary:
	var w := get_hit_windows(clip)
	var anim := anim_player.get_animation(clip) if has_clip(clip) else null
	if anim == null or w.is_empty() or windup_sec <= 0.0:
		return {}
	var hit := float((w[0] as Array)[0]) * anim.length
	var s2 := maxf(speed, 0.05)
	var a := start + maxf(hit - start, 0.0) * WINDUP_SLOW_PART
	var slow_time := windup_sec - (hit - a) / s2
	var s1 := s2 if slow_time <= 0.0 else minf((a - start) / slow_time, s2)
	return {"clip": clip, "start": start, "a": a, "w": hit, "b": float((w[w.size() - 1] as Array)[1]) * anim.length,
		"s1": maxf(s1, 0.05), "s2": s2, "s3": maxf(s2 * recover_speed, 0.05)}


## Sekundy od pozycji pos (czas klipu) do otwarcia okna trafienia, z uwzględnieniem planu tempa.
func time_to_window(clip: String, pos: float) -> float:
	var w := get_hit_windows(clip)
	var anim := anim_player.get_animation(clip) if has_clip(clip) else null
	if anim == null or w.is_empty():
		return -1.0
	var hit := float((w[0] as Array)[0]) * anim.length
	if _timing.get("clip", "") == clip and pos < float(_timing["a"]):
		return (float(_timing["a"]) - pos) / float(_timing["s1"]) + (hit - float(_timing["a"])) / float(_timing["s2"])
	var speed := float(_timing["s2"]) if _timing.get("clip", "") == clip else anim_player.speed_scale
	return (hit - pos) / maxf(speed, 0.05)


## Czas [s] od startu klipu do pozycji pos (czas klipu) przy planie tempa; bez planu liczony od początku klipu.
func clip_time_to(clip: String, pos: float) -> float:
	if _timing.get("clip", "") != clip:
		return pos / maxf(anim_player.speed_scale, 0.05)
	var a := float(_timing["a"])
	var b := float(_timing["b"])
	return (minf(pos, a) - float(_timing["start"])) / float(_timing["s1"]) \
		+ maxf(minf(pos, b) - a, 0.0) / float(_timing["s2"]) + maxf(pos - b, 0.0) / float(_timing["s3"])


## Tempo klipu bez zwolnień (do doboru dźwięku).
func get_strike_speed() -> float:
	return float(_timing["s2"]) if _timing.get("clip", "") == anim_player.current_animation else anim_player.speed_scale


func _tick_attack_timing() -> void:
	if _timing.is_empty() or anim_player == null:
		return
	if not _action_clip_active or anim_player.current_animation != String(_timing["clip"]):
		_timing = {}
		return
	var pos := anim_player.current_animation_position
	anim_player.speed_scale = float(_timing["s1" if pos < float(_timing["a"]) else ("s2" if pos < float(_timing["b"]) else "s3")])


## Kończy klip akcji (lokomocja przejmie postać z przenikaniem). Bez force reakcja (od P_HIT) zostaje —
## np. przerwanie przeładowania nie zdejmuje powalenia. force = true: ożywienie, nowy start z puli.
func cancel_action_clip(force: bool = false) -> void:
	if not force and _action_clip_active and current_priority >= P_HIT:
		return
	if _action_clip_active:
		smooth(&"recover")
	_action_clip_active = false
	_current_action_clip = ""
	current_priority = -1
	current_behaviour_key = &""
	_hold_at_end = false
	_chain.clear()
	if force:
		stop_overlay(0.0)
		clear_look_target()
	if _last_window_index != -1:
		_last_window_index = -1
		hit_window_changed.emit(false, -1)


## Gracz: od razu postawa spoczynkowa po przerwaniu akcji (np. blok z uniku). Inaczej garda rusza jeszcze
## z pozy starego klipu, a zmiana klipu klatkę później daje szarpnięcie dłoni.
func settle_idle() -> void:
	if third_person or anim_player == null or smoother == null or _action_clip_active:
		return
	play_locomotion(&"idle")
	anim_player.advance(0.0)


## Okna trafień klipu (ułamki długości) z anim_map.hit_windows albo zdarzeń `hit` zachowań; [] gdy brak.
func get_hit_windows(clip: String) -> Array:
	var all: Dictionary = anim_map.get("hit_windows", {})
	if all.has(clip):
		return all[clip]
	return _behaviour_hit_windows(clip)


## Koniec ostatniego okna trafienia klipu (ułamek 0..1) albo -1, gdy klip nie ma okien.
func last_window_close(clip: String) -> float:
	var w := get_hit_windows(clip)
	if w.is_empty():
		return -1.0
	return float((w[w.size() - 1] as Array)[1])


## Kończy klip akcji tak, jakby doszedł do końca (przycięcie końcówki ciosu, anulowanie): sygnał action_clip_finished,
## dalsze zachowanie przejmuje lokomocja z przenikaniem. Nic nie robi, gdy akcja nie trwa.
func finish_action_early() -> void:
	if not _action_clip_active:
		return
	var finished := _current_action_clip
	var key := current_behaviour_key
	smooth(&"recover")
	_action_clip_active = false
	_current_action_clip = ""
	current_priority = -1
	current_behaviour_key = &""
	_hold_at_end = false
	if _last_window_index != -1:
		_last_window_index = -1
		hit_window_changed.emit(false, -1)
	action_clip_finished.emit(finished)
	if key != &"":
		behaviour_finished.emit(key, finished)


# --- poza bloku (24.12): tułów z klipu guard_cover trzymany w szczycie osłony, nogi z ruchu ---------------

var _block_pose_active: bool = false
var _block_hold_t: float = 0.0


func _ensure_overlay() -> bool:
	if overlay != null:
		return true
	if skeleton == null:
		return false
	overlay = UpperBodyOverlayModifier.new()
	overlay.name = "UpperBodyOverlay"
	overlay.influence = 0.0
	overlay.active = false
	skeleton.add_child(overlay)
	order_modifiers()
	return true


## Blok: tułów i ramiona w pozie osłony (zamrożona klatka `recover` klipu guard_cover danej broni).
## Działa w marszu (nakładka na lokomocję), także w FPP. Zwraca false, gdy brak klipu.
func start_block_pose(weapon_id: StringName = &"") -> bool:
	if anim_player == null or not _ensure_overlay():
		return false
	var pool := _behaviour_pool(&"guard_cover", weapon_id)
	if pool.is_empty():
		return false
	var anim := anim_player.get_animation(pool[0])
	if anim == null:
		return false
	var rec := get_behaviour_event_time(pool[0], "recover")
	_block_hold_t = rec if rec > 0.0 else anim.length * 0.6
	if overlay.anim != anim:
		overlay.set_overlay(anim)
	overlay.time = _block_hold_t
	overlay.active = true
	overlay_key = &"block"
	_block_pose_active = true
	return true


func end_block_pose() -> void:
	_block_pose_active = false


func is_block_pose() -> bool:
	return _block_pose_active


func is_playing_action_clip() -> bool:
	return _action_clip_active


func get_current_clip() -> String:
	if anim_player == null:
		return ""
	return anim_player.current_animation


func get_current_clip_progress() -> float:
	if anim_player == null or anim_player.current_animation.is_empty():
		return 0.0
	var length := anim_player.current_animation_length
	if length <= 0.0001:
		return 0.0
	return clampf(anim_player.current_animation_position / length, 0.0, 1.0)


## Zwraca indeks aktywnego okna trafienia (0..k-1) dla bieżącego klipu na podstawie data/anim_map.json,
## albo -1 poza oknami trafień (Z3.2).
func get_active_hit_window_index() -> int:
	if anim_player == null or not _action_clip_active:
		return -1
	var clip := anim_player.current_animation
	if clip.is_empty():
		return -1
	var windows_all: Dictionary = anim_map.get("hit_windows", {})
	var windows: Array = []
	if windows_all.has(clip):
		windows = windows_all[clip]
	else:
		windows = _behaviour_hit_windows(clip)
		if windows.is_empty():
			return -1
	var frac := get_current_clip_progress()
	for i in range(windows.size()):
		var pair: Array = windows[i]
		if pair.size() >= 2 and frac >= float(pair[0]) and frac <= float(pair[1]):
			return i
	return -1


func _on_animation_finished(anim_name: StringName) -> void:
	var finished := String(anim_name)
	if _action_clip_active and finished == _current_action_clip:
		# Klipy ładowania trzymają pozę końcową do czasu zwolnienia przez kontroler broni.
		if finished.ends_with("_Charge"):
			return
		var key := current_behaviour_key
		if _hold_at_end:
			# Powalenie, śmierć: poza z ostatniej klatki zostaje, aż system zachowań zagra kolejny klip.
			if _last_window_index != -1:
				_last_window_index = -1
				hit_window_changed.emit(false, -1)
			if key != &"":
				behaviour_finished.emit(key, finished)
			_advance_chain()
			return
		smooth(&"recover")
		_action_clip_active = false
		_current_action_clip = ""
		current_priority = -1
		current_behaviour_key = &""
		if _last_window_index != -1:
			_last_window_index = -1
			hit_window_changed.emit(false, -1)
		action_clip_finished.emit(finished)
		if key != &"":
			behaviour_finished.emit(key, finished)
		_advance_chain()


## LOD animacji: hz <= 0 = co klatkę (domyślnie), inaczej szkielet liczony hz razy na sekundę. Tylko third_person.
## Tryb AnimationPlayera jest stale ręczny: jego przełączanie kasuje pamięć ścieżek (ok. 3 ms odbudowy na postać).
func set_update_rate(hz: float) -> void:
	if anim_player == null or is_equal_approx(hz, _manual_rate_hz):
		return
	_manual_rate_hz = maxf(hz, 0.0)


## Klip reakcji: kind = hit_light, hit_heavy albo death. Losuje z anim_map.reactions[kind];
## bez tej sekcji używa hit_chest / hit_head / death z locomotion_clips. Zwraca czas trwania.
## Reakcja na trafienie albo śmierć. Najpierw weapons.<weapon_id>.reactions[kind] (postawa z daną bronią),
## potem globalne reactions, na końcu klipy Hit_Chest / Hit_Head / Death01.
func play_reaction(kind: StringName, weapon_id: StringName = &"") -> float:
	var pool: Array[String] = []
	var sources: Array[Dictionary] = []
	if weapon_id != &"":
		var w_cfg: Dictionary = (anim_map.get("weapons", {}) as Dictionary).get(String(weapon_id), {})
		sources.append(w_cfg.get("reactions", {}) as Dictionary)
	sources.append(anim_map.get("reactions", {}) as Dictionary)
	for reactions in sources:
		for c in reactions.get(String(kind), []):
			if has_clip(String(c)):
				pool.append(String(c))
		if not pool.is_empty():
			break
	if pool.is_empty():
		var key := "death" if kind == &"death" else ("hit_head" if kind == &"hit_heavy" else "hit_chest")
		var fallback := resolve_locomotion_clip(key)
		if fallback.is_empty() and key == "hit_head":
			fallback = resolve_locomotion_clip("hit_chest")
		if not fallback.is_empty():
			pool.append(fallback)
	if pool.is_empty():
		return 0.0
	var clip := pool[rng.randi_range(0, pool.size() - 1)]
	return play_action_clip(clip, 1.0, false, P_DEATH if kind == &"death" else P_HIT)


# --- system zachowań (22.12): klipy behaviour_clips / behaviour_meta, łańcuchy, warstwy -----------------

## Ustawienia warstwy przejść (behaviour.animation z data/ai_enemies.json): blend, gait_speed, root_dir, look…
func configure_behaviour(cfg: Dictionary) -> void:
	behaviour_cfg = cfg
	if look != null:
		var lk: Dictionary = cfg.get("look_at", {})
		look.max_yaw_deg = float(lk.get("max_yaw_deg", look.max_yaw_deg))
		look.max_pitch_deg = float(lk.get("max_pitch_deg", look.max_pitch_deg))
		look.neck_share = float(lk.get("neck_share", look.neck_share))


func _build_clip_key_index() -> void:
	_clip_to_key.clear()
	var bc: Dictionary = anim_map.get("behaviour_clips", {})
	for key: String in bc:
		var base := key.get_slice("@", 0)
		for c in bc[key]:
			_clip_to_key[String(c)] = base
	var loc: Dictionary = anim_map.get("locomotion_clips", {})
	for key: String in loc:
		_clip_to_key[String(loc[key])] = key.trim_suffix("_fallback")
	for kind: String in (anim_map.get("reactions", {}) as Dictionary):
		for c in anim_map["reactions"][kind]:
			_clip_to_key[String(c)] = kind
	for w: String in (anim_map.get("weapons", {}) as Dictionary):
		var wd: Dictionary = anim_map["weapons"][w]
		for kind: String in (wd.get("reactions", {}) as Dictionary):
			for c in wd["reactions"][kind]:
				_clip_to_key[String(c)] = kind
		for k2 in ["idle_clip", "tpp_idle_clip"]:
			if wd.has(k2):
				_clip_to_key[String(wd[k2])] = "weapon_idle"
	for clip: String in (anim_map.get("hit_windows", {}) as Dictionary):
		if not _clip_to_key.has(clip):
			_clip_to_key[clip] = "attack"


## Klucz logiczny klipu (warstwy „a+b” po klipie nóg).
func clip_key(clip: String) -> String:
	if clip.contains("+"):
		clip = clip.get_slice("+", 0)
	return String(_clip_to_key.get(clip, clip))


## Czas przenikania z klipu `from_clip` do `to_clip`: pairs["a>b"], pairs["*>b"], pairs["a>*"],
## by_priority[str(p)], inaczej `fallback` (wartości dotychczasowe: 0,06 akcje, 0,1 ataki, 0,12 ruch).
func _transition_blend(from_clip: String, to_clip: String, priority: int, fallback: float) -> float:
	var bl: Dictionary = behaviour_cfg.get("blend", {})
	if bl.is_empty() or from_clip.is_empty():
		return fallback
	var pairs: Dictionary = bl.get("pairs", {})
	var a := clip_key(from_clip)
	var b := clip_key(to_clip)
	var t := float(bl.get("default", fallback))
	var found := false
	for k in ["%s>%s" % [a, b], "*>%s" % b, "%s>*" % a]:
		if pairs.has(k):
			t = float(pairs[k])
			found = true
			break
	var byp: Dictionary = bl.get("by_priority", {})
	if not found and byp.has(str(priority)):
		t = float(byp[str(priority)])
	# Przerwany klip (np. wstawanie w połowie upadku): biodra daleko od pierwszej klatki nowego klipu —
	# krótkie przenikanie z par dałoby szarpnięcie, więc dłuższe.
	if anim_player.current_animation == from_clip and has_clip(to_clip):
		if not poses_compatible(from_clip, to_clip, anim_player.current_animation_position):
			t = maxf(t, float(bl.get("pose_mismatch", 0.35)))
	return t


func has_behaviour(key: StringName, weapon_id: StringName = &"") -> bool:
	return not _behaviour_pool(key, weapon_id).is_empty()


func _behaviour_pool(key: StringName, weapon_id: StringName) -> Array[String]:
	var bc: Dictionary = anim_map.get("behaviour_clips", {})
	var out: Array[String] = []
	var keys: Array[String] = []
	if weapon_id != &"":
		keys.append("%s@%s" % [key, weapon_id])
	keys.append(String(key))
	for k in keys:
		for c in bc.get(k, []):
			if has_clip(String(c)):
				out.append(String(c))
		if not out.is_empty():
			return out
	return out


## Klip dla klucza zachowania (klucz@broń ma pierwszeństwo), wariant bez powtórki poprzedniego; "" = brak.
func resolve_behaviour_clip(key: StringName, weapon_id: StringName = &"") -> String:
	var pool := _behaviour_pool(key, weapon_id)
	if pool.is_empty():
		return ""
	if pool.size() == 1:
		return pool[0]
	return pick_attack_variant("bk:" + String(key), pool)


func get_behaviour_meta(clip: String) -> Dictionary:
	if clip.contains("+"):
		clip = clip.get_slice("+", 0)
	return (anim_map.get("behaviour_meta", {}) as Dictionary).get(clip, {})


## Czas zdarzenia klipu [s od początku] albo -1.
func get_behaviour_event_time(clip: String, event_name: String) -> float:
	var ev: Dictionary = get_behaviour_meta(clip).get("events", {})
	return float(ev.get(event_name, -1.0))


## Klip zachowania jako akcja o priorytecie `priority`. opts: speed, hold (zostaje w ostatniej klatce),
## loop (wymuszenie pętli), duration (dopasowanie tempa do czasu). Zwraca czas trwania albo 0 (brak klipu,
## odmowa przez wyższy priorytet).
func play_behaviour(key: StringName, priority: int, weapon_id: StringName = &"", opts: Dictionary = {}) -> float:
	if anim_player == null:
		return 0.0
	if _action_clip_active and priority < current_priority:
		return 0.0
	var clip := String(opts.get("clip", ""))
	if clip.is_empty():
		clip = resolve_behaviour_clip(key, weapon_id)
	if clip.is_empty():
		return 0.0
	var meta := get_behaviour_meta(clip)
	var loop := bool(opts.get("loop", meta.get("loop", false)))
	var speed := float(opts.get("speed", 1.0))
	var anim := anim_player.get_animation(clip)
	if opts.has("duration") and anim != null and float(opts["duration"]) > 0.01:
		speed = anim.length / float(opts["duration"])
	var dur := play_action_clip(clip, speed, false, priority, loop)
	if dur <= 0.0:
		return 0.0
	current_behaviour_key = key
	_hold_at_end = bool(opts.get("hold", false))
	return dur


## Łańcuch klipów zachowań: [{key, priority, weapon, opts}, …]. Pierwszy gra od razu, kolejne po końcu
## poprzedniego. Każdy inny klip akcji (trafienie, unik, atak) przerywa łańcuch. Zwraca czas pierwszego.
func play_chain(entries: Array) -> float:
	_chain.clear()
	for e in entries:
		_chain.append(e as Dictionary)
	return _advance_chain(true)


func is_chain_running() -> bool:
	return not _chain.is_empty() or (_action_clip_active and not _chain_clip.is_empty() and _current_action_clip == _chain_clip)


## Dokłada ogniwo na koniec łańcucha (gra po bieżącym klipie akcji).
func append_chain(entry: Dictionary) -> void:
	_chain.append(entry)


func clear_chain() -> void:
	_chain.clear()
	_chain_clip = ""


func _advance_chain(first: bool = false) -> float:
	while not _chain.is_empty():
		var e: Dictionary = _chain.pop_front()
		_chain_running = true
		var d := play_behaviour(StringName(e.get("key", "")), int(e.get("priority", P_TACTICAL)), StringName(e.get("weapon", "")), e.get("opts", {}))
		_chain_running = false
		if d > 0.0:
			_chain_clip = _current_action_clip
			return d
		# Brak klipu dla ogniwa: łańcuch idzie dalej (logika zachowania działa bez specjalnego klipu).
	if not first:
		_chain_running = false
	return 0.0


## Przemieszczenie kapsuły z root_travel bieżącego klipu akcji [m/s, osie postaci: -Z przód]. Kierunek
## z behaviour.animation.root_dir[klucz] (1 = przód, -1 = tył, 0 = ruch robi kto inny, np. knockback()).
func get_root_motion_local() -> Vector3:
	if not _action_clip_active or anim_player == null:
		return Vector3.ZERO
	var clip := _current_action_clip
	var travel := float(get_behaviour_meta(clip).get("root_travel", 0.0))
	if travel <= 0.0:
		return Vector3.ZERO
	var dirs: Dictionary = behaviour_cfg.get("root_dir", {})
	var key := clip_key(clip)
	var dir := float(dirs.get(key, dirs.get(String(current_behaviour_key), 1.0)))
	if is_zero_approx(dir):
		return Vector3.ZERO
	var anim := anim_player.get_animation(clip)
	if anim == null or anim.length <= 0.01:
		return Vector3.ZERO
	# Ruch w części klipu między startem a `recover` (albo końcem): tam, gdzie stopy faktycznie niosą ciało.
	var end_t := get_behaviour_event_time(clip, "recover")
	if end_t <= 0.0:
		end_t = anim.length
	var pos := anim_player.current_animation_position
	if pos > end_t:
		return Vector3.ZERO
	var speed := travel / end_t * anim_player.speed_scale
	return Vector3(0.0, 0.0, -dir * speed)


func _behaviour_hit_windows(clip: String) -> Array:
	if _hit_window_cache.has(clip):
		return _hit_window_cache[clip]
	var out: Array = []
	var ev: Dictionary = get_behaviour_meta(clip).get("events", {})
	var anim := anim_player.get_animation(clip) if anim_player != null else null
	if anim != null and anim.length > 0.01:
		var w: Array = behaviour_cfg.get("hit_window_sec", [0.07, 0.09])
		var times: Array[float] = []
		for k: String in ev:
			if k.begins_with("hit"):
				times.append(float(ev[k]))
		times.sort()
		for t in times:
			out.append([clampf((t - float(w[0])) / anim.length, 0.0, 1.0), clampf((t + float(w[1])) / anim.length, 0.0, 1.0)])
	_hit_window_cache[clip] = out
	return out


func _tick_behaviour_events() -> void:
	if not _action_clip_active or anim_player == null or _event_clip != _current_action_clip:
		return
	var ev: Dictionary = get_behaviour_meta(_event_clip).get("events", {})
	if ev.is_empty():
		return
	var pos := anim_player.current_animation_position
	var prev := _event_prev
	_event_prev = pos
	if prev < 0.0:
		prev = -0.0001
	var wrapped := pos < prev
	var advance := false
	for k: String in ev:
		var t := float(ev[k])
		if (not wrapped and prev < t and pos >= t) or (wrapped and (t > prev or t <= pos)):
			behaviour_event.emit(StringName(k), _event_clip)
			# Łańcuch: kolejne ogniwo od „recover” (reszta klipu to dojście do spoczynku, które przejmuje
			# przenikanie do następnego klipu) — bez martwej chwili stania między ogniwami.
			if k == "recover" and not _chain.is_empty() and not _hold_at_end and _current_action_clip == _chain_clip:
				advance = true
	if advance:
		var key := current_behaviour_key
		var clip := _current_action_clip
		behaviour_finished.emit(key, clip)
		_advance_chain()


# --- warstwa tułowia (gesty w marszu) --------------------------------------------------------------

## Gest na tułowiu (klip upper_body_only z behaviour_meta) nałożony na bieżącą lokomocję. Zwraca czas.
func play_overlay(key: StringName, weapon_id: StringName = &"", speed: float = 1.0) -> float:
	if overlay == null or anim_player == null:
		return 0.0
	if _action_clip_active and current_priority >= P_EVADE:
		return 0.0
	var pool := _behaviour_pool(key, weapon_id)
	var usable: Array[String] = []
	for c in pool:
		if bool(get_behaviour_meta(c).get("upper_body_only", false)):
			usable.append(c)
	if usable.is_empty():
		return 0.0
	var clip := usable[0] if usable.size() == 1 else pick_attack_variant("ov:" + String(key), usable)
	var anim := anim_player.get_animation(clip)
	if anim == null or anim.length <= 0.05:
		return 0.0
	overlay.set_overlay(anim)
	overlay.active = true
	overlay_key = key
	_overlay_len = anim.length
	_overlay_speed = maxf(speed, 0.05)
	return _overlay_len / _overlay_speed


## Czy klucz ma klip gestu tułowia (upper_body_only) — wtedy gra w marszu jako nakładka.
func has_overlay(key: StringName, weapon_id: StringName = &"") -> bool:
	for c in _behaviour_pool(key, weapon_id):
		if bool(get_behaviour_meta(c).get("upper_body_only", false)):
			return true
	return false


func is_overlay_active() -> bool:
	return overlay != null and overlay.anim != null


## Wygaszenie gestu (fade s; 0 = od razu).
func stop_overlay(fade: float = 0.2) -> void:
	if overlay == null or overlay.anim == null or overlay_key == &"block":
		return
	if fade <= 0.0:
		overlay.clear_overlay()
		overlay_key = &""
		return
	# Skrócenie końca klipu tak, by wygaszenie trwało `fade`.
	_overlay_len = minf(_overlay_len, overlay.time + fade * _overlay_speed)


func _tick_overlay(delta: float) -> void:
	if overlay == null or overlay.anim == null:
		return
	if _block_pose_active or overlay_key == &"block":
		overlay.time = _block_hold_t
		overlay.influence = move_toward(overlay.influence, 1.0 if _block_pose_active else 0.0, delta / (0.11 if _block_pose_active else 0.16))
		if not _block_pose_active and overlay.influence <= 0.001:
			overlay.clear_overlay()
			overlay_key = &""
		return
	overlay.time += delta * _overlay_speed
	var fi := float(behaviour_cfg.get("overlay_fade_in", 0.2))
	var fo := float(behaviour_cfg.get("overlay_fade_out", 0.25))
	var t := overlay.time
	if t >= _overlay_len:
		overlay.clear_overlay()
		overlay_key = &""
		return
	var w := minf(1.0, minf(t / maxf(fi * _overlay_speed, 0.01), (_overlay_len - t) / maxf(fo * _overlay_speed, 0.01)))
	overlay.influence = clampf(w, 0.0, 1.0)


# --- kierowanie głowy -----------------------------------------------------------------------------

## Głowa i szyja kierują się na punkt w świecie (waga 0..1, wygładzana). owner: postać (kierunek ciała).
func set_look_target(world_pos: Vector3, weight: float = 1.0) -> void:
	if look == null:
		return
	look.target_world = world_pos
	_look_has_target = true
	_look_weight_target = clampf(weight, 0.0, 1.0)


func clear_look_target() -> void:
	_look_has_target = false
	_look_weight_target = 0.0


func get_look_weight() -> float:
	return look.influence if look != null else 0.0


func _tick_look(delta: float) -> void:
	if look == null:
		return
	var want := _look_weight_target if _look_has_target else 0.0
	# Reakcje od ogłuszenia w górę i śmierć: głowa idzie za klipem (bez sterowania).
	if _action_clip_active and current_priority >= P_STUN:
		want = 0.0
	var spd := float((behaviour_cfg.get("look_at", {}) as Dictionary).get("speed", 5.0))
	look.influence = move_toward(look.influence, want, spd * delta * 0.5)
	look.active = look.influence > 0.001
	if look.active:
		look.body_forward_world = -global_transform.basis.z


# --- śmierć wg kierunku i siły ciosu ------------------------------------------------------------------

## Kierunek upadku klipu (osie postaci: x prawo, y przód) z przesunięcia bioder między pierwszą a ostatnią
## klatką (szkielet w modelu patrzy w +Z, a model jest obrócony o 180°, więc przód postaci = +Z szkieletu).
func death_fall_direction(clip: String) -> Vector2:
	if _death_dirs.has(clip):
		return _death_dirs[clip]
	var out := Vector2.ZERO
	var anim := anim_player.get_animation(clip) if anim_player != null and has_clip(clip) else null
	var hips := String((anim_map.get("bones", {}) as Dictionary).get("hips", "Hips"))
	if anim != null:
		for t in anim.get_track_count():
			if anim.track_get_type(t) != Animation.TYPE_POSITION_3D:
				continue
			var tp := anim.track_get_path(t)
			if tp.get_subname_count() == 0 or String(tp.get_subname(0)) != hips:
				continue
			var a: Vector3 = anim.position_track_interpolate(t, 0.0)
			var b: Vector3 = anim.position_track_interpolate(t, anim.length)
			out = Vector2(-(b.x - a.x), b.z - a.z)
			break
	_death_dirs[clip] = out
	return out


## Śmierć: push_local = kierunek siły ciosu w osiach postaci (x prawo, y przód; cios od przodu pcha w tył,
## y < 0). heavy/force: mocny cios wybiera upadek zgodny z kierunkiem siły (Death_* i warianty broni),
## słaby — zachwianie albo upadek na kolana (death_stagger_fall / death_knees_fall). Klip zostaje w ostatniej
## klatce; opcjonalnie dochodzą drgawki (death_twitch), gdy poza końcowa pasuje do ich pierwszej klatki.
func play_death(push_local: Vector2, heavy: bool, weapon_id: StringName = &"", twitch_chance: float = 0.0) -> float:
	var dcfg: Dictionary = behaviour_cfg.get("death", {})
	var pool: Array[String] = []
	var sources: Array[Dictionary] = []
	if weapon_id != &"":
		sources.append(((anim_map.get("weapons", {}) as Dictionary).get(String(weapon_id), {}) as Dictionary).get("reactions", {}))
	sources.append(anim_map.get("reactions", {}) as Dictionary)
	for src in sources:
		for c in src.get("death", []):
			if has_clip(String(c)):
				pool.append(String(c))
		if not pool.is_empty():
			break
	var clip := ""
	var soft_chance := float(dcfg.get("soft_chance", 0.65))
	if not heavy and rng.randf() < soft_chance:
		var soft_keys: Array[StringName] = [&"death_stagger_fall", &"death_knees_fall"]
		var k := soft_keys[rng.randi_range(0, 1)]
		clip = resolve_behaviour_clip(k, weapon_id)
		if clip.is_empty():
			clip = resolve_behaviour_clip(soft_keys[1 - soft_keys.find(k)], weapon_id)
	if clip.is_empty() and not pool.is_empty():
		var want := push_local.normalized() if push_local.length_squared() > 0.0001 else Vector2(0.0, -1.0)
		var best := -INF
		for c in pool:
			var fd := death_fall_direction(c)
			var score := (fd.normalized().dot(want) if fd.length_squared() > 0.0001 else 0.0) + rng.randf() * float(dcfg.get("random", 0.35))
			if score > best:
				best = score
				clip = c
	if clip.is_empty():
		return play_reaction(&"death", weapon_id)
	var dur := play_behaviour(&"death", P_DEATH, weapon_id, {"clip": clip, "hold": true})
	if dur > 0.0 and twitch_chance > 0.0 and rng.randf() < twitch_chance:
		var tw := resolve_behaviour_clip(&"death_twitch", weapon_id)
		if not tw.is_empty() and poses_compatible(clip, tw):
			_chain = [{"key": "death_twitch", "priority": P_DEATH, "weapon": weapon_id, "opts": {"clip": tw, "hold": true}}]
	return dur


## Klip śmierci użyty jako powalenie/ogłuszenie (23.12): upadek zgodny z kierunkiem (knockdown_front = na
## twarz, knockdown_back = na plecy), którego końcowa poza pasuje do pierwszej klatki klipu wstawania — wtedy
## postać leży jak po śmierci, ale płynnie wstaje. "" = brak pasującego klipu (zostaje zwykłe powalenie).
func pick_collapse_clip(down_key: StringName, weapon_id: StringName = &"") -> String:
	var getup := resolve_behaviour_clip(&"getup_front" if down_key == &"knockdown_front" else &"getup_back", weapon_id)
	if getup.is_empty():
		return ""
	var want_forward := down_key == &"knockdown_front"
	var cands: Array[String] = []
	for key in [&"death_knees_fall", &"death_stagger_fall", &"death"]:
		for c in _behaviour_pool(key, weapon_id):
			if cands.has(c):
				continue
			var fd := death_fall_direction(c)
			if fd.length_squared() > 0.0001 and (fd.y > 0.0) != want_forward:
				continue
			if poses_compatible(c, getup, -1.0, 45.0, 0.35):
				cands.append(c)
	if cands.is_empty():
		return ""
	return cands[rng.randi_range(0, cands.size() - 1)]


# --- ragdoll (23.12) ----------------------------------------------------------------------------------

## Kości ragdolla: [kość, kość wyznaczająca długość, promień kapsuły, kąt wychylenia stawu °, skręt °].
const RAGDOLL_BONES: Array = [
	["Hips", "Spine", 0.13, 0.0, 0.0],
	["Spine", "Chest", 0.12, 25.0, 15.0],
	["Chest", "Neck", 0.14, 25.0, 15.0],
	["Head", "", 0.11, 40.0, 30.0],
	["LeftUpperArm", "LeftLowerArm", 0.055, 80.0, 30.0],
	["LeftLowerArm", "LeftHand", 0.045, 70.0, 20.0],
	["RightUpperArm", "RightLowerArm", 0.055, 80.0, 30.0],
	["RightLowerArm", "RightHand", 0.045, 70.0, 20.0],
	["LeftUpperLeg", "LeftLowerLeg", 0.075, 70.0, 20.0],
	["LeftLowerLeg", "LeftFoot", 0.06, 60.0, 10.0],
	["RightUpperLeg", "RightLowerLeg", 0.075, 70.0, 20.0],
	["RightLowerLeg", "RightFoot", 0.06, 60.0, 10.0],
]
const RagdollBuilder := preload("res://scripts/animation/ragdoll_builder.gd")
const RAGDOLL_LAYER: int = RagdollBuilder.LAYER  # warstwa 9 „ragdoll”: tylko świat (maska 1), bez gracza i broni
var ragdoll: PhysicalBoneSimulator3D = null


## Fizyczny szkielet z kapsuł na głównych kościach (stawy stożkowe). Budowany raz, przy pierwszej śmierci.
## Wspólny z potworami: scripts/animation/ragdoll_builder.gd.
func _build_ragdoll() -> PhysicalBoneSimulator3D:
	if skeleton == null:
		return null
	return RagdollBuilder.build(skeleton, RAGDOLL_BONES)


## Śmierć jako ragdoll: zatrzymuje animację i modyfikatory, startuje fizykę kości i pcha tułów w kierunku
## ciosu (impulse w świecie). Zwraca false, gdy szkielet nie ma kości ragdolla.
func start_ragdoll(impulse: Vector3) -> bool:
	if skeleton == null:
		return false
	if ragdoll == null:
		ragdoll = _build_ragdoll()
	if ragdoll == null or ragdoll.get_child_count() == 0:
		return false
	_chain.clear()
	if smoother != null:
		smoother.reset()
	if anim_player != null:
		anim_player.pause()
	if overlay != null:
		overlay.active = false
	if look != null:
		look.active = false
	if attack_body != null:
		attack_body.active = false
	if weapon_grip != null:
		weapon_grip.freeze_fingers()  # dłoń trupa dalej zaciśnięta, ale bez liczenia chwytu co klatkę
		weapon_grip.active = false
	skeleton.move_child(ragdoll, skeleton.get_child_count() - 1)
	ragdoll.active = true
	ragdoll.physical_bones_start_simulation()
	# Po aktualizacji szkieletu (gniazdo dłoni ma już pozę z fizyki), nie w _process.
	if not skeleton.skeleton_updated.is_connected(_settle_ragdoll_weapon):
		skeleton.skeleton_updated.connect(_settle_ragdoll_weapon)
	for pb in ragdoll.get_children():
		if not pb is PhysicalBone3D:
			continue
		var b := pb as PhysicalBone3D
		var w := 1.0 if b.bone_name in [&"Chest", &"Spine", &"Head"] else (0.6 if b.bone_name == &"Hips" else 0.25)
		b.apply_central_impulse(impulse * w * b.mass * 0.25)
	return true


## Koniec ragdolla (powrót z puli reżysera): kości wracają pod animację.
func stop_ragdoll() -> void:
	if ragdoll == null:
		return
	if skeleton.skeleton_updated.is_connected(_settle_ragdoll_weapon):
		skeleton.skeleton_updated.disconnect(_settle_ragdoll_weapon)
	_restore_ragdoll_weapon()
	ragdoll.physical_bones_stop_simulation()
	ragdoll.active = false
	if attack_body != null:
		attack_body.active = true
	if weapon_grip != null:
		weapon_grip.active = true
	if anim_player != null and not anim_player.is_playing():
		anim_player.play()


## Broń w dłoni trupa nie ma kolizji (ragdoll kończy się na przedramieniu), więc wchodziłaby w ziemię: chwyt
## zostaje nad gruntem, a ostrze jest odchylane wokół chwytu, aż cała broń leży na powierzchni. Tylko wygląd.
func _settle_ragdoll_weapon() -> void:
	if right_hand_socket == null or not right_hand_socket.is_inside_tree():
		return
	for child in right_hand_socket.get_children():
		var holder := child as Node3D
		if holder == null or not holder.visible:
			continue
		if not holder.has_meta(&"ragdoll_rest"):
			holder.set_meta(&"ragdoll_rest", holder.transform)
		holder.transform = holder.get_meta(&"ragdoll_rest")
		var at := holder.global_transform
		var query := PhysicsRayQueryParameters3D.create(at.origin + Vector3.UP, at.origin + Vector3.DOWN * 2.0, 1)
		var hit := holder.get_world_3d().direct_space_state.intersect_ray(query)
		if hit.is_empty():
			continue
		var ground: float = (hit["position"] as Vector3).y + 0.005
		var corners: Array[Vector3] = []
		for mesh: MeshInstance3D in holder.find_children("*", "MeshInstance3D", true, false):
			var box := mesh.get_aabb()
			for i in 8:
				corners.append(at.affine_inverse() * (mesh.global_transform * box.get_endpoint(i)))
		if corners.is_empty():
			continue
		at.origin.y = maxf(at.origin.y, ground + 0.02)
		# Kilka przebiegów: po obrocie najniższy może być inny narożnik (jelec, głowica).
		for pass_i in 4:
			var low := Vector3.ZERO
			var low_y := INF
			for c in corners:
				var r: Vector3 = at.basis * c
				if r.y < low_y:
					low_y = r.y
					low = r
			if at.origin.y + low_y >= ground - 0.002:
				break
			var axis := low.cross(Vector3.UP)
			var length := low.length()
			if axis.length() < 0.001 or length < 0.05:
				at.origin.y = ground - low_y
				break
			var turn := asin(clampf((ground - at.origin.y) / length, -1.0, 1.0)) - asin(clampf(low_y / length, -1.0, 1.0))
			at.basis = Basis(axis.normalized(), turn) * at.basis
		# Reszta po przebiegach (szeroki jelec): samo uniesienie.
		var deepest := INF
		for c in corners:
			deepest = minf(deepest, (at.basis * c).y)
		at.origin.y = maxf(at.origin.y, ground - deepest - 0.004)
		holder.global_transform = at


func _restore_ragdoll_weapon() -> void:
	if right_hand_socket == null:
		return
	for child in right_hand_socket.get_children():
		if child.has_meta(&"ragdoll_rest"):
			(child as Node3D).transform = child.get_meta(&"ragdoll_rest")
			child.remove_meta(&"ragdoll_rest")


func is_ragdolling() -> bool:
	return ragdoll != null and ragdoll.is_simulating_physics()


## Czy klatka `a` w chwili a_time (domyślnie ostatnia) jest bliska pierwszej klatce `b` (biodra: obrót
## < 30°, pozycja < 0,2 m) — wtedy przejście między nimi nie przekręci ani nie przesunie ciała.
func poses_compatible(a: String, b: String, a_time: float = -1.0, max_deg: float = 30.0, max_dist: float = 0.2) -> bool:
	var aa := anim_player.get_animation(a) if has_clip(a) else null
	if aa == null or not has_clip(b):
		return false
	var pa := _hips_pose(a, aa.length if a_time < 0.0 else a_time)
	var pb := _hips_pose(b, 0.0)
	if pa.is_empty() or pb.is_empty():
		return false
	return (pa[0] as Quaternion).angle_to(pb[0] as Quaternion) < deg_to_rad(max_deg) and (pa[1] as Vector3).distance_to(pb[1] as Vector3) < max_dist


## Obrót i położenie bioder klipu w chwili t ([] = brak klipu); indeksy ścieżek w pamięci podręcznej.
func _hips_pose(clip: String, t: float) -> Array:
	var an := anim_player.get_animation(clip) if has_clip(clip) else null
	if an == null:
		return []
	if not _hips_tracks.has(clip):
		var hips := String((anim_map.get("bones", {}) as Dictionary).get("hips", "Hips"))
		var rt := -1
		var pt := -1
		for i in an.get_track_count():
			var tp := an.track_get_path(i)
			if tp.get_subname_count() == 0 or String(tp.get_subname(0)) != hips:
				continue
			if an.track_get_type(i) == Animation.TYPE_ROTATION_3D:
				rt = i
			elif an.track_get_type(i) == Animation.TYPE_POSITION_3D:
				pt = i
		_hips_tracks[clip] = [rt, pt]
	var tracks: Array = _hips_tracks[clip]
	var q := an.rotation_track_interpolate(int(tracks[0]), t) if int(tracks[0]) >= 0 else Quaternion.IDENTITY
	var p := an.position_track_interpolate(int(tracks[1]), t) if int(tracks[1]) >= 0 else Vector3.ZERO
	return [q, p]
