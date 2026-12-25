class_name TelegraphAudio
extends Node

## Dźwięki zapowiedzi ataków (telegraf) jednego przeciwnika. Dane: data/telegraph_audio.json.
## Ciężki atak (D1): ostrzegawczy okrzyk (heavy_warning) rusza od razu na początku ładowania, przygotowania
## albo zamachu, a nie przy uderzeniu; krótkie zamachy wrogów wydłuża MeleeWeaponController (enemy_warning).
## Świst ostrza (sam dźwięk ciosu) rusza o lead_sec przed otwarciem okna trafienia, liczonym z data/anim_map.json
## i z rzeczywistego tempa klipu (speed_scale animatora). Ścieżek do klipów nie dodaje (biblioteka jest wspólna): czyta pozycję
## klipu co klatkę fizyki. Węzeł jest ostatnim dzieckiem przeciwnika, więc liczy po kontrolerze broni.
## Ostrzeżenie bliżej niż lead_sec.heavy przed trafieniem trafia do `shortfalls`.

const DATA_PATH := "res://data/telegraph_audio.json"
const SOUND_DIR := "res://assets/audio/telegraph/"
const BUS := &"Telegraf"
const RECENT_SEC: float = 1.0

static var _cfg: Dictionary = {}
static var _streams: Dictionary = {}
## Ostatnie zapowiedzi wszystkich przeciwników: {frame, id, loud, pos, key} — grupa i wskaźnik kierunku.
static var recent: Array[Dictionary] = []
## Zamachy krótsze niż margines: "bron/rodzaj" -> najmniejszy zmierzony zapas [s].
static var shortfalls: Dictionary = {}

var cue_count: int = 0
## Ostatnia zapowiedź: {key, frame, lead, loud, kind, weapon, parts}.
var last_cue: Dictionary = {}

var _e: EnemyCombatant = null
var _cue: AudioStreamPlayer3D
var _voice: AudioStreamPlayer3D
var _loop: AudioStreamPlayer3D
var _alarm: AudioStreamPlayer3D
var _steps: AudioStreamPlayer3D
var _clip: String = ""
var _pos: float = 0.0
## Trwa ładowanie albo przygotowanie, z którego wyjdzie cios.
var _charging: bool = false
## Ostrzeżenie o bieżącym ciężkim ataku już zabrzmiało.
var _warned: bool = false
var _cued: bool = false
## Zapowiedź czeka na okno trafienia (przerwanie ataku = cisza).
var _pending: bool = false
var _was_loaded: bool = true
var _aim_cued: bool = false
var _step_i: int = -1
var _step_t: float = 0.0
var _step_history: Array[int] = []


static func config() -> Dictionary:
	if _cfg.is_empty():
		var f := FileAccess.open(DATA_PATH, FileAccess.READ)
		if f != null:
			_cfg = JSON.parse_string(f.get_as_text()) as Dictionary
	return _cfg


## Magistrale z default_bus_layout.tres; gdyby układu nie wczytano, tworzy je w locie.
static func ensure_buses() -> void:
	var bc: Dictionary = config().get("bus", {})
	for bus: StringName in [&"Muzyka", &"Otoczenie", BUS]:
		if AudioServer.get_bus_index(bus) >= 0:
			continue
		AudioServer.add_bus()
		var i := AudioServer.bus_count - 1
		AudioServer.set_bus_name(i, bus)
		AudioServer.set_bus_send(i, &"Master")
	for bus: StringName in [&"Muzyka", &"Otoczenie"]:
		var i := AudioServer.get_bus_index(bus)
		if AudioServer.get_bus_effect_count(i) == 0:
			var c := AudioEffectCompressor.new()
			c.threshold = float(bc.get("duck_threshold_db", -30.0))
			c.ratio = float(bc.get("duck_ratio", 3.0))
			c.attack_us = float(bc.get("duck_attack_us", 2000.0))
			c.release_ms = float(bc.get("duck_release_ms", 250.0))
			c.sidechain = BUS
			AudioServer.add_bus_effect(i, c)


## Losowy wariant z rozrzutem wysokości (AudioStreamRandomizer); pętle jako zwykły strumień.
static func stream(key: String) -> AudioStream:
	if _streams.has(key):
		return _streams[key]
	var files: Array = (config().get("sounds", {}) as Dictionary).get(key, [])
	var out: AudioStream = null
	if key.ends_with("_loop"):
		var wav := load(SOUND_DIR + String(files[0]) + ".wav") as AudioStreamWAV
		if wav != null:
			wav = wav.duplicate() as AudioStreamWAV
			wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
			wav.loop_end = int(wav.get_length() * wav.mix_rate)
		out = wav
	elif not files.is_empty():
		var r := AudioStreamRandomizer.new()
		r.random_pitch = 1.0 + float(config().get("pitch_jitter", 0.05))
		for n: String in files:
			r.add_stream(-1, load(SOUND_DIR + n + ".wav") as AudioStream)
		out = r
	_streams[key] = out
	return out


static func make_player(node_name: String, bus: StringName = BUS) -> AudioStreamPlayer3D:
	var pc: Dictionary = config().get("player", {})
	var p := AudioStreamPlayer3D.new()
	p.name = node_name
	p.bus = bus
	p.unit_size = float(pc.get("unit_size", 6.0))
	p.max_distance = float(pc.get("max_distance", 40.0))
	p.max_db = float(pc.get("max_db", 3.0))
	p.position = Vector3(0.0, 1.5, 0.0)
	return p


static func class_of(weapon: StringName) -> String:
	var w: Dictionary = EnemyCombatant.config().get("weapons", {})
	return String((w.get(String(weapon), {}) as Dictionary).get("appearance", "bandit"))


static func class_cfg(weapon: StringName) -> Dictionary:
	return (config().get("classes", {}) as Dictionary).get(class_of(weapon), {})


static func lead_sec(heavy: bool) -> float:
	return float((config().get("lead_sec", {}) as Dictionary).get("heavy" if heavy else "light", 0.25))


## Grupa: pierwsza zapowiedź w oknie gra głośno, kolejne od innych przeciwników są ściszone. Zwraca głośność [dB].
static func register(id: int, pos: Vector3, key: String, frame: int, always_loud: bool = false) -> float:
	var window := int(round(float(config().get("group_window_sec", 0.15)) * Engine.physics_ticks_per_second))
	var keep := int(RECENT_SEC * Engine.physics_ticks_per_second)
	recent = recent.filter(func(r: Dictionary) -> bool: return frame - int(r["frame"]) <= keep and int(r["frame"]) <= frame)
	var loud := true
	for r in recent:
		if not always_loud and bool(r["loud"]) and int(r["id"]) != id and frame - int(r["frame"]) <= window:
			loud = false
			break
	recent.append({"frame": frame, "id": id, "loud": loud, "pos": pos, "key": key})
	return 0.0 if loud else float(config().get("group_duck_db", -12.0))


func _ready() -> void:
	_e = get_parent() as EnemyCombatant
	ensure_buses()
	_cue = make_player("TelegrafCue")
	_voice = make_player("TelegrafGlos")
	_loop = make_player("TelegrafPetla")
	_alarm = make_player("TelegrafAlarm")
	_steps = make_player("TelegrafKroki")
	_steps.position = Vector3(0.0, 0.12, 0.0)
	for p: AudioStreamPlayer3D in [_cue, _voice, _loop, _alarm, _steps]:
		_e.add_child.call_deferred(p)


func reset() -> void:
	silence()
	_clip = ""
	_charging = false
	_warned = false
	_cued = false
	_was_loaded = true
	_aim_cued = false
	_step_i = -1


func silence() -> void:
	_pending = false
	for p: AudioStreamPlayer3D in [_cue, _voice, _loop, _alarm, _steps]:
		if p != null:
			p.stop()


func is_sounding() -> bool:
	return _cue.playing or _voice.playing or _loop.playing or _alarm.playing


## Krótki okrzyk przy wejściu w ostrzeżenie (nagranie CC0).
func warn() -> void:
	_play(_voice, "shout", float((config().get("voice_volume_db", {}) as Dictionary).get("shout", 2.0)),
		float(class_cfg(_e.weapon_id).get("pitch", 1.0)))


func _play(p: AudioStreamPlayer3D, key: String, db: float, pitch: float) -> void:
	if p == null or not p.is_inside_tree():
		return
	p.stream = stream(key)
	p.volume_db = db
	p.pitch_scale = pitch
	p.play()


func _physics_process(delta: float) -> void:
	if _e == null or _cue == null or not _cue.is_inside_tree():
		return
	var wc := _e.weapon_controller as MeleeWeaponController
	if wc == null or _e.body_animator == null:
		return
	if _e.is_dead or _e.is_out_of_action():
		if _pending or is_sounding():
			silence()
		_charging = false
		_clip = ""
		_step_i = -1
		return
	_tick_steps(delta)
	if wc.is_ranged_equipped():
		_tick_crossbow(wc)
	else:
		if _loop.playing:
			_loop.stop()  # naciąganie przerwane zmianą broni
		_tick_melee(delta, wc)


## Sekundy od początku klipu do otwarcia pierwszego okna (bez rozrzutu tempa); -1 = klip bez okna.
func _window_time(clip: String, speed: float, skip: float, windup_sec: float) -> float:
	var anim := _e.body_animator.anim_player.get_animation(clip) if _e.body_animator.has_clip(clip) else null
	var w := _e.body_animator.get_hit_windows(clip)
	if anim == null or w.is_empty():
		return -1.0
	var plan := _e.body_animator.plan_attack_timing(clip, speed, skip * anim.length, windup_sec)
	if not plan.is_empty():
		return (float(plan["a"]) - float(plan["start"])) / float(plan["s1"]) + (float(plan["w"]) - float(plan["a"])) / float(plan["s2"])
	return maxf(float((w[0] as Array)[0]) - skip, 0.0) * anim.length / maxf(speed, 0.05)


func _tick_melee(delta: float, wc: MeleeWeaponController) -> void:
	var w := wc.equipped_weapon_id
	if wc.is_charging_heavy():
		_begin_windup()
		# AI puszcza cios po _heavy_hold; krócej niż minimum ładowania = cios anulowany, bez zapowiedzi.
		var hold := _e._heavy_hold
		if not _warned and hold > 0.0 and wc._charge_elapsed + hold >= MeleeWeaponController.MIN_HEAVY_CHARGE_SEC:
			var wmap: Dictionary = _e.body_animator.anim_map.get("weapons", {})
			var release := String((wmap.get(String(w), {}) as Dictionary).get("heavy_release_clip", ""))
			var tth := _window_time(release, CombatTuning.weapon("tempo", w, "heavy_speed", 1.0),
				CombatTuning.weapon("tempo", w, "heavy_skip", 0.0), CombatTuning.weapon("tempo", w, "heavy_windup_sec", 0.0))
			_warn_heavy(w, release, hold + tth if tth >= 0.0 else -1.0)
		return
	# Przygotowanie ataku specjalnego (power_windup) i szarża należą do zamachu: ostrzeżenie już na ich początku.
	if _e.brain == EnemyCombatant.Brain.CHASE and _e.tactic in [EnemyCombatant.Tactic.WINDUP_SPECIAL,
			EnemyCombatant.Tactic.WINDUP_CHARGE, EnemyCombatant.Tactic.CHARGE_RUN]:
		_begin_windup()
		if not _warned:
			_warn_heavy(w, "", -1.0)
		return
	var from_windup := _charging
	_charging = false
	var ap := _e.body_animator.anim_player
	var clip := _e.body_animator.get_current_clip()
	var windows: Array = _e.body_animator.get_hit_windows(clip) if wc.is_swinging() and not clip.is_empty() else []
	if windows.is_empty():
		# Atak przerwany przed oknem trafienia (ładowanie, szarża albo zamach): cisza.
		if _pending:
			silence()
		_warned = false
		_clip = ""
		return
	var pos := ap.current_animation_position
	if clip != _clip or pos < _pos - 0.001:
		if not from_windup:
			_warned = false
			_pending = false
		_cued = false
		_clip = clip
	_pos = pos
	var rem := _e.body_animator.time_to_window(clip, pos)
	if rem <= 0.0:
		_pending = false
		return
	var heavy := wc.is_current_swing_heavy() or (w == WeaponDatabase.DAGGER and clip.contains("Flurry"))
	if heavy and not _warned:
		_warn_heavy(w, clip, rem)
	var swing_lead := float((config().get("lead_sec", {}) as Dictionary).get("swing_heavy" if heavy else "light", 0.25))
	if not _cued and rem <= swing_lead + delta * 0.5:
		_swish(w, heavy, clip, rem, _e.body_animator.get_strike_speed())


func _begin_windup() -> void:
	if not _charging:
		_charging = true
		_warned = false
		_cued = false
		_pending = false
		_clip = ""


## Ostrzeżenie przed ciężkim atakiem: ten sam rodzaj okrzyku u wszystkich (wysokość wg klasy), nigdy nie
## ściszany przez grupę i na własnym odtwarzaczu, żeby świst ani inny głos go nie uciął.
func _warn_heavy(weapon: StringName, clip: String, lead: float) -> void:
	_warned = true
	_pending = true
	if lead >= 0.0 and lead < lead_sec(true):
		var k := "%s/heavy (%s)" % [weapon, clip]
		shortfalls[k] = minf(float(shortfalls.get(k, INF)), lead)
	var key := String(config().get("heavy_warning", "warn_heavy"))
	register(_e.attacker_id, _e.global_position, key, Engine.get_physics_frames(), true)
	_play(_alarm, key, float(config().get("heavy_warning_db", 4.0)), float(class_cfg(weapon).get("pitch", 1.0)))
	cue_count += 1
	last_cue = {"key": key, "voice": "", "frame": Engine.get_physics_frames(), "lead": lead,
		"loud": true, "kind": "heavy", "weapon": weapon, "clip": clip}


## Świst ostrza przy samym ciosie. Przy lekkim ciosie to jedyna zapowiedź (liczona w cue_count).
func _swish(weapon: StringName, heavy: bool, clip: String, lead: float, speed: float) -> void:
	_cued = true
	_pending = true
	var cc := class_cfg(weapon)
	var kind := "heavy" if heavy else "light"
	var key := String((config().get("weapon_swish", {}) as Dictionary).get(String(weapon), cc.get(kind, "swish_mid")))
	var db := float(cc.get("volume_db", 0.0))
	var duck := register(_e.attacker_id, _e.global_position, key, Engine.get_physics_frames())
	# Świst dopasowany do tempa klipu: szybszy klip = wyższy, krótszy świst.
	var pitch := float(cc.get("pitch", 1.0)) * clampf(speed / float(config().get("ref_anim_speed", 1.3)), 0.85, 1.2)
	_play(_cue, key, db + duck, pitch)
	if heavy:
		return
	var voice := String(cc.get("thrust_voice", "")) if clip.contains("Thrust") else ""
	if not voice.is_empty():
		var vdb := float((config().get("voice_volume_db", {}) as Dictionary).get(voice, 0.0))
		_play(_voice, voice, vdb + duck, float(cc.get("pitch", 1.0)))
	cue_count += 1
	last_cue = {"key": key, "voice": voice, "frame": Engine.get_physics_frames(), "lead": lead,
		"loud": duck == 0.0, "kind": kind, "weapon": weapon, "clip": clip}


func _tick_crossbow(wc: MeleeWeaponController) -> void:
	var c: Dictionary = config().get("crossbow", {})
	if wc.reloading:
		var ratio := wc.get_reload_ratio()
		var db: Array = c.get("draw_db", [-18.0, -6.0])
		var pitch: Array = c.get("draw_pitch", [0.8, 1.45])
		if not _loop.playing:
			_play(_loop, "draw_loop", float(db[0]), float(pitch[0]))
		_loop.volume_db = lerpf(float(db[0]), float(db[1]), ratio)
		_loop.pitch_scale = lerpf(float(pitch[0]), float(pitch[1]), ratio)
	elif _loop.playing:
		_loop.stop()
	if wc.bolt_loaded and not _was_loaded:
		_play(_cue, "click", float(c.get("click_db", 0.0)), 1.0)
	_was_loaded = wc.bolt_loaded
	# Krótkie napięcie łoża tuż przed strzałem (AI celuje _aim_needed sekund).
	var left := _e._aim_needed - _e._aim_time
	if _e._aim_time <= 0.0:
		_aim_cued = false
	elif not _aim_cued and left <= float(config().get("aim_lead_sec", 0.25)):
		_aim_cued = true
		var duck := register(_e.attacker_id, _e.global_position, "aim", Engine.get_physics_frames())
		_play(_voice, "click", float(c.get("aim_db", -6.0)) + duck, float(c.get("aim_pitch", 1.5)))
		cue_count += 1
		last_cue = {"key": "aim", "voice": "", "frame": Engine.get_physics_frames(), "lead": left,
			"loud": duck == 0.0, "kind": "aim", "weapon": wc.equipped_weapon_id, "clip": ""}


## Kroki wg klasy (ten sam zestaw, inna głośność i wysokość) i przyspieszające kroki przed szarżą.
func _tick_steps(delta: float) -> void:
	var step: Dictionary = class_cfg(_e.weapon_id).get("step", {})
	var npc := _e._npc_step_player_3d
	if npc != null:
		npc.set_meta(&"step_profile", step)
	if _e.tactic != EnemyCombatant.Tactic.WINDUP_CHARGE or _e.brain != EnemyCombatant.Brain.CHASE:
		_step_i = -1
		return
	var gaps: Array = config().get("charge_step_intervals_sec", [])
	if _step_i < 0:
		_step_i = 0
		_step_t = 0.0
	_step_t -= delta
	if _step_t <= 0.0 and _step_i <= gaps.size():
		_steps.set_meta(&"step_profile", step)
		WorldSFX.play_3d_footstep(_steps, _e.global_position, &"run", _step_history)
		_steps.volume_db += 6.0
		_step_t = float(gaps[_step_i]) if _step_i < gaps.size() else 0.0
		_step_i += 1
