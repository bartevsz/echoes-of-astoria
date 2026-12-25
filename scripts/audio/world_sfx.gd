class_name WorldSFX
extends Node

## Proceduralny system dźwięku kroków (wg podłoża Terrain3D), lądowania oraz świstu broni (AudioStreamWAV).
## - 6 naturalnych, miękkich i głębokich wariantów kroków na każde podłoże (trawa, ziemia, kamień, mokre),
## - losowy wybór wariantu bez szybkiego powtarzania ostatnich 2 kroków na danej nawierzchni,
## - wyraźnie przyciszone, subtelne poziomy głośności dopasowane do tła i efektów walki,
## - wspólna obsługa dla gracza (2D FPP) oraz NPC-ów (3D AudioStreamPlayer3D z tłumieniem odległości).

signal footstep_played(surface: StringName)
signal swing_played(weapon_id: StringName, is_heavy: bool)

const SAMPLE_RATE: int = 22050

## Liczba ostatnich wariantów wykluczonych przy kolejnym losowaniu (brak szybkich powtórzeń).
const NO_REPEAT_WINDOW: int = 2

## Subtelne, ciche poziomy głośności kroków (dB) — znacznie ciszej niż świst broni (-4 dB).
const PLAYER_CROUCH_VOLUME_DB: float = -25.0
const PLAYER_WALK_VOLUME_DB: float = -21.0
const PLAYER_RUN_VOLUME_DB: float = -18.5
const PLAYER_LAND_MIN_DB: float = -16.5
const PLAYER_LAND_MAX_DB: float = -9.5

## Przestrzenne kroki NPC-ów (3D): jeszcze delikatniejsze, wyciszone z odległością.
const NPC_CROUCH_VOLUME_DB: float = -27.0
const NPC_WALK_VOLUME_DB: float = -23.0
const NPC_RUN_VOLUME_DB: float = -19.5
const NPC_MAX_DISTANCE: float = 14.0
const NPC_UNIT_SIZE: float = 2.2
const NPC_MAX_DB: float = -17.0

const SWING_VOLUME_DB: float = -4.0

var footstep_count: int = 0
var last_footstep_surface: StringName = &""
var last_variant_index: int = -1
var last_volume_db: float = -80.0
var swing_count: int = 0
var last_swing_kind: StringName = &""

var _step_player: AudioStreamPlayer = null
var _swing_player: AudioStreamPlayer = null
var _rng := RandomNumberGenerator.new()
var _recent_variants: Dictionary = {}  # StringName -> Array[int]

static var _wavs: Dictionary = {}
static var _s_control_bytes: PackedByteArray = PackedByteArray()
static var _s_ctrl_w: int = 0
static var _s_ctrl_d: int = 0
static var _s_world_x: float = 2048.0
static var _s_world_z: float = 1151.5
static var _wood_zones: Array[Node3D] = []   # scripts/world/wood_floor.gd


static func add_wood_zone(zone: Node3D) -> void:
	_wood_zones.append(zone)


static func remove_wood_zone(zone: Node3D) -> void:
	_wood_zones.erase(zone)


func _ready() -> void:
	_rng.randomize()
	_ensure_wavs_built()

	_step_player = AudioStreamPlayer.new()
	_step_player.name = "FootstepSFX"
	_step_player.volume_db = PLAYER_WALK_VOLUME_DB
	add_child(_step_player)

	_swing_player = AudioStreamPlayer.new()
	_swing_player.name = "WeaponSwingSFX"
	_swing_player.volume_db = SWING_VOLUME_DB
	add_child(_swing_player)


static func _ensure_wavs_built() -> void:
	if not _wavs.is_empty():
		return
	# Po 6 odrębnych, miękkich i głębokich wariantów na każde podłoże — różne przetoczenie pięta->palce,
	# pasmo niskie, miękka faktura podłoża i inne ziarno szumu (brak monotonii i perkusyjnego kliku).
	_wavs[&"step_grass"] = [
		_synth_soft_footstep(0.19, 50.0, 0.052, 0.13, 0.58, 0.022, 0.036, 0.56, 101),
		_synth_soft_footstep(0.21, 46.0, 0.048, 0.11, 0.54, 0.025, 0.044, 0.62, 102),
		_synth_soft_footstep(0.18, 54.0, 0.058, 0.15, 0.62, 0.020, 0.032, 0.50, 103),
		_synth_soft_footstep(0.22, 44.0, 0.045, 0.12, 0.60, 0.026, 0.048, 0.58, 104),
		_synth_soft_footstep(0.17, 52.0, 0.055, 0.14, 0.52, 0.021, 0.035, 0.48, 105),
		_synth_soft_footstep(0.20, 48.0, 0.050, 0.16, 0.64, 0.024, 0.041, 0.60, 106),
	]
	_wavs[&"step_stone"] = [
		_synth_soft_footstep(0.16, 62.0, 0.105, 0.22, 0.48, 0.015, 0.030, 0.46, 201),
		_synth_soft_footstep(0.15, 58.0, 0.095, 0.20, 0.45, 0.016, 0.034, 0.50, 202),
		_synth_soft_footstep(0.17, 66.0, 0.112, 0.24, 0.50, 0.014, 0.028, 0.44, 203),
		_synth_soft_footstep(0.18, 55.0, 0.090, 0.19, 0.44, 0.018, 0.038, 0.52, 204),
		_synth_soft_footstep(0.15, 64.0, 0.108, 0.23, 0.47, 0.015, 0.031, 0.42, 205),
		_synth_soft_footstep(0.16, 60.0, 0.100, 0.21, 0.51, 0.017, 0.036, 0.48, 206),
	]
	_wavs[&"step_wet"] = [
		_synth_soft_footstep(0.22, 52.0, 0.090, 0.21, 0.68, 0.020, 0.038, 0.64, 301),
		_synth_soft_footstep(0.24, 48.0, 0.084, 0.19, 0.64, 0.023, 0.046, 0.68, 302),
		_synth_soft_footstep(0.21, 56.0, 0.096, 0.23, 0.72, 0.019, 0.034, 0.60, 303),
		_synth_soft_footstep(0.25, 45.0, 0.080, 0.18, 0.66, 0.024, 0.050, 0.70, 304),
		_synth_soft_footstep(0.20, 54.0, 0.092, 0.22, 0.62, 0.021, 0.036, 0.58, 305),
		_synth_soft_footstep(0.23, 50.0, 0.088, 0.24, 0.70, 0.022, 0.042, 0.66, 306),
	]
	_wavs[&"step_dirt"] = [
		_synth_soft_footstep(0.18, 54.0, 0.072, 0.16, 0.60, 0.018, 0.036, 0.56, 401),
		_synth_soft_footstep(0.20, 50.0, 0.066, 0.15, 0.56, 0.021, 0.042, 0.60, 402),
		_synth_soft_footstep(0.17, 58.0, 0.078, 0.18, 0.62, 0.017, 0.032, 0.52, 403),
		_synth_soft_footstep(0.21, 47.0, 0.064, 0.14, 0.58, 0.022, 0.046, 0.62, 404),
		_synth_soft_footstep(0.18, 56.0, 0.075, 0.17, 0.54, 0.019, 0.034, 0.50, 405),
		_synth_soft_footstep(0.19, 52.0, 0.070, 0.19, 0.64, 0.020, 0.040, 0.58, 406),
	]
	# Deski: krótsze, pełniejsze "stuknięcie" z wyższym dołem niż kamień.
	_wavs[&"step_wood"] = [
		_synth_soft_footstep(0.17, 112.0, 0.150, 0.17, 0.30, 0.009, 0.040, 0.58, 601),
		_synth_soft_footstep(0.18, 98.0, 0.138, 0.15, 0.28, 0.010, 0.046, 0.62, 602),
		_synth_soft_footstep(0.16, 124.0, 0.162, 0.19, 0.32, 0.008, 0.036, 0.54, 603),
		_synth_soft_footstep(0.19, 92.0, 0.132, 0.14, 0.34, 0.011, 0.050, 0.66, 604),
		_synth_soft_footstep(0.16, 118.0, 0.155, 0.18, 0.27, 0.009, 0.038, 0.52, 605),
		_synth_soft_footstep(0.18, 104.0, 0.145, 0.16, 0.31, 0.010, 0.043, 0.60, 606),
	]
	_wavs[&"land_thud"] = _synth_soft_footstep(0.26, 44.0, 0.045, 0.11, 0.74, 0.017, 0.034, 0.55, 505)
	_wavs[&"whoosh_fast"] = _synth_whoosh(0.15, 760.0, 280.0, 601)
	_wavs[&"whoosh_mid"] = _synth_whoosh(0.22, 520.0, 170.0, 602)
	_wavs[&"whoosh_heavy"] = _synth_whoosh(0.32, 340.0, 95.0, 603)


static func _to_wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for i in range(samples.size()):
		var v := clampi(int(round(samples[i] * 32767.0)), -32767, 32767)
		bytes[i * 2] = v & 0xFF
		bytes[i * 2 + 1] = (v >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	wav.data = bytes
	return wav


## Miękki, głęboki krok: łagodny atak (attack_s), 3-biegunowy filtr dolnoprzepustowy szumu
## + delikatne niskie przetoczenie pięta->palce zamiast ostrego bębna.
static func _synth_soft_footstep(
	dur: float,
	sub_hz: float,
	body_alpha: float,
	tex_alpha: float,
	scuff_gain: float,
	attack_s: float,
	toe_delay_s: float,
	toe_gain: float,
	seed_val: int
) -> AudioStreamWAV:
	var count := int(dur * float(SAMPLE_RATE))
	var out := PackedFloat32Array()
	out.resize(count)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var lp1 := 0.0
	var lp2 := 0.0
	var lp3 := 0.0
	var tx1 := 0.0
	var tx2 := 0.0
	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		# Miękka obwiednia pięty (łagodne narastanie, zero kliku)
		var atk := smoothstep(0.0, attack_s, t)
		var heel_env := atk * exp(-t * 16.5)
		# Delikatne przetoczenie palców po toe_delay_s
		var t_toe := maxf(0.0, t - toe_delay_s)
		var toe_env := smoothstep(0.0, 0.026, t_toe) * exp(-t_toe * 18.0) * toe_gain

		var raw := rng.randf_range(-1.0, 1.0)
		# 3-biegunowy filtr dolnoprzepustowy daje głębokie, ciepłe ciało kroku
		lp1 = lerpf(lp1, raw, body_alpha)
		lp2 = lerpf(lp2, lp1, body_alpha)
		lp3 = lerpf(lp3, lp2, body_alpha)

		# Miękka faktura podłoża (szelest trawy / chrzęst ziemi / stłumiony kamień)
		tx1 = lerpf(tx1, raw, tex_alpha)
		tx2 = lerpf(tx2, tx1, tex_alpha * 0.85)
		var grit := (tx1 - tx2) * scuff_gain

		# Bardzo łagodne, głębokie dociążenie podłoża (bez słyszalnego tonu bębna)
		var sub := sin(TAU * sub_hz * t) * atk * exp(-t * 24.0) * 0.16
		var mix := (lp3 * 3.1 + sub) * heel_env + (lp2 * 1.35 + grit * 2.0) * (heel_env * 0.52 + toe_env)
		out[i] = clampf(tanh(mix * 1.1) * 0.68, -1.0, 1.0)
	return _to_wav(out)


static func _synth_whoosh(dur: float, start_hz: float, end_hz: float, seed_val: int) -> AudioStreamWAV:
	var count := int(dur * float(SAMPLE_RATE))
	var out := PackedFloat32Array()
	out.resize(count)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var lp1 := 0.0
	var lp2 := 0.0
	for i in range(count):
		var u := float(i) / maxf(float(count - 1), 1.0)
		var env := sin(PI * u) * sin(PI * u)
		var hz := lerpf(start_hz, end_hz, u)
		var alpha := clampf(hz / (float(SAMPLE_RATE) * 0.18), 0.03, 0.65)
		var raw := rng.randf_range(-1.0, 1.0)
		lp1 = lerpf(lp1, raw, alpha)
		lp2 = lerpf(lp2, lp1, alpha)
		var band := lp1 - lp2 * 0.72
		out[i] = clampf(band * env * 2.1, -1.0, 1.0)
	return _to_wav(out)


## Mapa podłoża z pliku (wycinek start_region, wyspa w testach): kontrolna r32 + rozmiary. Ma pierwszeństwo przed
## Terrain3D sceny (jaskinia J-17 dopisuje w niej kamień i mokro pod ziemią).
static func use_surface_map(control_path: String, res_w: int, res_d: int, world_x: float, world_z: float) -> void:
	_s_ctrl_w = res_w
	_s_ctrl_d = res_d
	_s_world_x = world_x
	_s_world_z = world_z
	_s_control_bytes = FileAccess.get_file_as_bytes(control_path)


## Zwalnia mapę z pliku (teren, który ją zarejestrował, opuszcza drzewo).
static func clear_surface_map() -> void:
	_s_ctrl_w = 0
	_s_ctrl_d = 0
	_s_control_bytes = PackedByteArray()


## ID tekstury bazowej z Terrain3D bieżącej sceny (węzeł Terrain/Terrain3D, np. world_map); -1 = brak terenu.
static func _scene_texture_id(world_pos: Vector3) -> int:
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null or loop.current_scene == null:
		return -1
	var t3d := loop.current_scene.get_node_or_null("Terrain/Terrain3D")
	if t3d == null:
		return -1
	var data: Object = t3d.get("data")
	if data == null or is_nan(float(data.call("get_height", world_pos))):
		return -1
	return int(data.call("get_control_base_id", world_pos))


## Zwraca liczbę wariantów kroku dla danego podłoża.
static func get_variant_count(surface: StringName) -> int:
	_ensure_wavs_built()
	var key := StringName("step_" + String(surface))
	if not _wavs.has(key):
		return 0
	return (_wavs[key] as Array).size()


## Wyznacza kategorię podłoża pod pozycją w świecie na podstawie mapy kontrolnej Terrain3D (zarejestrowanej
## z pliku albo z terenu bieżącej sceny); bez żadnej mapy (np. areny z posadzką) = kamień.
static func detect_surface_static(world_pos: Vector3) -> StringName:
	for zone in _wood_zones:
		if zone.is_inside_tree() and zone.call(&"covers", world_pos):
			return &"wood"
	var tex_id := -1
	if _s_ctrl_w > 1 and _s_control_bytes.size() == _s_ctrl_w * _s_ctrl_d * 4:
		if world_pos.y <= 0.85:  # mapy z wyspy: tuż przy poziomie morza (y = 0) brodzi się w wodzie
			return &"wet"
		var u := clampf(world_pos.x / _s_world_x + 0.5, 0.0, 1.0)
		var v := clampf(world_pos.z / _s_world_z + 0.5, 0.0, 1.0)
		var ix := clampi(int(round(u * float(_s_ctrl_w - 1))), 0, _s_ctrl_w - 1)
		var iz := clampi(int(round(v * float(_s_ctrl_d - 1))), 0, _s_ctrl_d - 1)
		var off := (iz * _s_ctrl_w + ix) * 4
		tex_id = (int(_s_control_bytes[off + 3]) >> 3) & 0x1F
	else:
		tex_id = _scene_texture_id(world_pos)
		if tex_id < 0 and world_pos.y <= 0.85:
			return &"wet"
	match tex_id:
		0, 1:
			return &"grass"
		3, 4:
			return &"dirt"
		7, 8:
			return &"wet"
		_:
			return &"stone"


## Wyznacza kategorię podłoża pod pozycją gracza na podstawie mapy kontrolnej Terrain3D.
func detect_surface_at(world_pos: Vector3) -> StringName:
	return detect_surface_static(world_pos)


## Losuje wariant dźwięku kroku dla podłoża, omijając ostatnie NO_REPEAT_WINDOW zagranych indeksów.
static func pick_footstep_variant(
	surface: StringName,
	recent_history: Array[int],
	rng_override: RandomNumberGenerator = null
) -> Dictionary:
	_ensure_wavs_built()
	var key := StringName("step_" + String(surface))
	if not _wavs.has(key):
		key = &"step_stone"
	var variants: Array = _wavs[key]
	var total := variants.size()
	if total <= 0:
		return {"stream": null, "index": -1}

	var window := mini(NO_REPEAT_WINDOW, maxi(0, total - 1))
	var candidates: Array[int] = []
	for i in range(total):
		if not recent_history.has(i):
			candidates.append(i)
	if candidates.is_empty():
		for i in range(total):
			candidates.append(i)

	var pick_pos := rng_override.randi() % candidates.size() if rng_override != null else randi() % candidates.size()
	var chosen_idx := candidates[pick_pos]

	if window > 0:
		recent_history.append(chosen_idx)
		while recent_history.size() > window:
			recent_history.pop_front()

	return {"stream": variants[chosen_idx] as AudioStreamWAV, "index": chosen_idx}


func _recent_for(surface: StringName) -> Array[int]:
	if not _recent_variants.has(surface):
		var arr: Array[int] = []
		_recent_variants[surface] = arr
	return _recent_variants[surface] as Array[int]


func play_footstep_at(world_pos: Vector3, gait: StringName = &"walk") -> StringName:
	var surface := detect_surface_at(world_pos)
	last_footstep_surface = surface
	footstep_count += 1
	var effective_gait := gait if gait != &"" else &"walk"

	var picked := pick_footstep_variant(surface, _recent_for(surface), _rng)
	last_variant_index = int(picked["index"])

	var base_db := PLAYER_WALK_VOLUME_DB
	var pitch_mul := 0.96
	match effective_gait:
		&"crouch":
			base_db = PLAYER_CROUCH_VOLUME_DB
			pitch_mul = 0.90
		&"run":
			base_db = PLAYER_RUN_VOLUME_DB
			pitch_mul = 1.00
		_:
			base_db = PLAYER_WALK_VOLUME_DB
			pitch_mul = 0.96

	var vol_db := base_db + _rng.randf_range(-1.2, 1.0)
	last_volume_db = vol_db

	if _step_player != null and picked["stream"] != null:
		_step_player.stream = picked["stream"] as AudioStreamWAV
		_step_player.pitch_scale = _rng.randf_range(0.88, 1.03) * pitch_mul
		_step_player.volume_db = vol_db
		if DisplayServer.get_name() != "headless":
			_step_player.play()
	footstep_played.emit(surface)
	return surface


## Konfiguruje AudioStreamPlayer3D pod ciche, naturalne kroki przestrzenne NPC-a.
static func configure_npc_player_3d(player_3d: AudioStreamPlayer3D) -> void:
	if player_3d == null:
		return
	player_3d.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	player_3d.unit_size = NPC_UNIT_SIZE
	player_3d.max_distance = NPC_MAX_DISTANCE
	player_3d.max_db = NPC_MAX_DB
	player_3d.volume_db = NPC_WALK_VOLUME_DB


## Odtwarza przestrzenny krok 3D dla NPC-a (wspólna synteza, rozpoznanie podłoża i brak powtórzeń).
static func play_3d_footstep(
	player_3d: AudioStreamPlayer3D,
	world_pos: Vector3,
	gait: StringName = &"walk",
	recent_history: Array[int] = [],
	rng_override: RandomNumberGenerator = null
) -> Dictionary:
	var surface := detect_surface_static(world_pos)
	var picked := pick_footstep_variant(surface, recent_history, rng_override)

	var base_db := NPC_WALK_VOLUME_DB
	var pitch_mul := 0.96
	match gait:
		&"crouch":
			base_db = NPC_CROUCH_VOLUME_DB
			pitch_mul = 0.90
		&"run":
			base_db = NPC_RUN_VOLUME_DB
			pitch_mul = 1.01
		_:
			base_db = NPC_WALK_VOLUME_DB
			pitch_mul = 0.96

	var jitter_db := rng_override.randf_range(-1.4, 1.0) if rng_override != null else randf_range(-1.4, 1.0)
	var pitch_jit := rng_override.randf_range(0.88, 1.04) if rng_override != null else randf_range(0.88, 1.04)
	var vol_db := base_db + jitter_db

	# Profil klasy przeciwnika (telegraf): ta sama próbka, inna głośność i wysokość.
	if player_3d != null and player_3d.has_meta(&"step_profile"):
		var prof: Dictionary = player_3d.get_meta(&"step_profile")
		var offset := float(prof.get("volume_db", 0.0))
		vol_db += offset
		pitch_mul *= float(prof.get("pitch", 1.0))
		player_3d.max_db = NPC_MAX_DB + offset

	if player_3d != null and picked["stream"] != null:
		player_3d.stream = picked["stream"] as AudioStreamWAV
		player_3d.pitch_scale = pitch_jit * pitch_mul
		player_3d.volume_db = vol_db
		if DisplayServer.get_name() != "headless":
			player_3d.play()

	return {
		"surface": surface,
		"variant": int(picked["index"]),
		"volume_db": vol_db,
	}


func play_landing(fall_height: float) -> void:
	footstep_count += 1
	last_footstep_surface = &"land"
	var vol_db := clampf(PLAYER_LAND_MIN_DB + fall_height * 2.2, PLAYER_LAND_MIN_DB, PLAYER_LAND_MAX_DB)
	last_volume_db = vol_db
	if _step_player != null and _wavs.has(&"land_thud"):
		_step_player.stream = _wavs[&"land_thud"]
		_step_player.pitch_scale = clampf(0.94 - fall_height * 0.06, 0.68, 0.96)
		_step_player.volume_db = vol_db
		if DisplayServer.get_name() != "headless":
			_step_player.play()


func play_swing_whoosh(weapon_id: StringName, is_heavy: bool = false) -> void:
	var key := &"whoosh_mid"
	if is_heavy or weapon_id == WeaponDatabase.SWORD_2H or weapon_id == WeaponDatabase.AXE:
		key = &"whoosh_heavy"
	elif weapon_id == WeaponDatabase.DAGGER:
		key = &"whoosh_fast"
	last_swing_kind = key
	swing_count += 1
	if _swing_player != null and _wavs.has(key):
		_swing_player.stream = _wavs[key]
		_swing_player.pitch_scale = _rng.randf_range(0.90, 1.10) * (0.88 if is_heavy else 1.0)
		if DisplayServer.get_name() != "headless":
			_swing_player.play()
	swing_played.emit(weapon_id, is_heavy)
