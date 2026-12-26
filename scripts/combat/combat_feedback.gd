class_name CombatFeedback
extends Node

## Feedback walki (Z3.5):
## - hitstop: delegowany do HitStop (23.12: Engine.time_scale ~0.05 przez 60–100 ms czasu rzeczywistego),
## - czerwony błysk 3D w miejscu trafienia (jasny przy bloku),
## - warstwowe, syntetyzowane dźwięki uderzeń i bloku (AudioStreamWAV, bez zewnętrznych plików).

signal hitstop_started(duration_sec: float)
signal hitstop_ended()
signal feedback_triggered(kind: StringName, world_pos: Vector3)

## Rodzaje dźwięku uderzenia wg klasy broni i siły (24.12): sztylet = dźgnięcie, miecze = cięcie, topór = rąbnięcie,
## krytyk i cios w plecy = uderzenie z dzwonieniem i głębokim podkładem. Pozostałe: blok, pęknięcie gardy.
const SFX_WEAPON_PITCH := {&"dagger": 1.12, &"sword_1h": 1.0, &"sword_2h": 0.86, &"axe": 0.9}

const DEFAULT_LIGHT_HITSTOP_SEC: float = 0.06
const DEFAULT_HEAVY_HITSTOP_SEC: float = 0.10
const SAMPLE_RATE: int = 22050

var hitstop_active: bool = false
var hitstop_count: int = 0
var last_hitstop_duration: float = 0.0

var vfx_spawn_count: int = 0
var last_vfx_position: Vector3 = Vector3.ZERO

var sfx_play_count: int = 0
var last_sfx_kind: StringName = &""
var particle_burst_count: int = 0
var last_spark_dir: Vector3 = Vector3.ZERO
var last_spark_metal: bool = false
var camera_impact_count: int = 0

var _audio_player: AudioStreamPlayer3D = null
static var _wav_cache: Dictionary = {}
## Siatki i materiały błysków i iskier wspólne dla wszystkich trafień: bez nowych zasobów (i ponownej kompilacji
## shadera po zwolnieniu ostatniego materiału) przy każdym ciosie.
static var _mesh_cache: Dictionary = {}
static var _mat_cache: Dictionary = {}


static func unshaded_material(color: Color) -> StandardMaterial3D:
	var mat: StandardMaterial3D = _mat_cache.get(color)
	if mat == null:
		mat = StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = color
		_mat_cache[color] = mat
	return mat


static func flash_mesh(radius: float) -> SphereMesh:
	var key := snappedf(radius, 0.001)
	var sphere: SphereMesh = _mesh_cache.get(key)
	if sphere == null:
		sphere = SphereMesh.new()
		sphere.radius = radius
		sphere.height = radius * 2.0
		_mesh_cache[key] = sphere
	return sphere


static func particle_mesh(size: Vector3, color: Color) -> BoxMesh:
	var key := [size, color]
	var mesh: BoxMesh = _mesh_cache.get(key)
	if mesh == null:
		mesh = BoxMesh.new()
		mesh.size = size
		mesh.material = unshaded_material(color)
		_mesh_cache[key] = mesh
	return mesh


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ensure_wavs_built()
	_audio_player = AudioStreamPlayer3D.new()
	_audio_player.name = "CombatImpactSFX"
	_audio_player.max_distance = 35.0
	add_child(_audio_player)


func _exit_tree() -> void:
	HitStop.reset()
	hitstop_active = false


static func _ensure_wavs_built() -> void:
	if not _wav_cache.is_empty():
		return
	_wav_cache[&"hit_light"] = _synth_impact(0.14, 155.0, 0.55, 0.35, 11)
	_wav_cache[&"hit_heavy"] = _synth_impact(0.22, 95.0, 0.72, 0.55, 29)
	_wav_cache[&"hit_stab"] = _synth_impact(0.10, 215.0, 0.45, 0.70, 41)
	_wav_cache[&"hit_slash_light"] = _synth_impact(0.17, 140.0, 0.80, 0.45, 43)
	_wav_cache[&"hit_slash_heavy"] = _synth_impact(0.26, 88.0, 0.70, 0.65, 47)
	_wav_cache[&"hit_chop_light"] = _synth_impact(0.20, 105.0, 0.50, 0.75, 53)
	_wav_cache[&"hit_chop_heavy"] = _synth_impact(0.32, 66.0, 0.55, 0.85, 59)
	_wav_cache[&"hit_crit"] = _mix_wavs(_synth_impact(0.34, 70.0, 0.60, 0.80, 61), _synth_ring(0.34, [1180.0, 1810.0, 2760.0], 9.0, 0.38))
	_wav_cache[&"block"] = _synth_block(0.24)
	_wav_cache[&"perfect_block"] = _wav_cache[&"block"]  # bez osobnego dźwięku i błysku (uwaga użytkownika)
	_wav_cache[&"guard_break"] = _synth_guard_break(0.46)


static func _make_wav(samples: PackedFloat32Array) -> AudioStreamWAV:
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


static func _synth_impact(dur: float, thump_hz: float, noise_mix: float, crunch_mix: float, seed_val: int) -> AudioStreamWAV:
	var count := int(dur * float(SAMPLE_RATE))
	var out := PackedFloat32Array()
	out.resize(count)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var lp := 0.0
	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var env_body := exp(-t * 24.0)
		var env_snap := exp(-t * 68.0)
		var freq := thump_hz * (0.55 + 0.45 * exp(-t * 30.0))
		var thump := sin(TAU * freq * t) * env_body
		var raw_n := rng.randf_range(-1.0, 1.0)
		lp = lerpf(lp, raw_n, 0.25)
		var snap := raw_n * env_snap * crunch_mix + lp * env_body * noise_mix
		out[i] = clampf((thump * 0.65 + snap * 0.55) * 0.85, -1.0, 1.0)
	return _make_wav(out)


static func _synth_ring(dur: float, partials: Array, decay: float, gain: float, click: bool = false) -> AudioStreamWAV:
	var count := int(dur * float(SAMPLE_RATE))
	var out := PackedFloat32Array()
	out.resize(count)
	var rng := RandomNumberGenerator.new()
	rng.seed = 91
	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var v := 0.0
		for k in partials.size():
			v += sin(TAU * float(partials[k]) * t) / float(k + 1) * exp(-t * decay * (1.0 + 0.35 * float(k)))
		if click:
			v += rng.randf_range(-1.0, 1.0) * exp(-t * 110.0) * 0.8
		out[i] = clampf(v * gain, -1.0, 1.0)
	return _make_wav(out)


## Miesza dwa dźwięki (suma ograniczona do ±1); dłuższy wyznacza długość.
static func _mix_wavs(a: AudioStreamWAV, b: AudioStreamWAV) -> AudioStreamWAV:
	var da := a.data
	var db := b.data
	@warning_ignore("integer_division")
	var n := maxi(da.size(), db.size()) / 2
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var va := 0.0
		var vb := 0.0
		if i * 2 + 1 < da.size():
			va = float(_s16(da, i)) / 32767.0
		if i * 2 + 1 < db.size():
			vb = float(_s16(db, i)) / 32767.0
		out[i] = clampf(va * 0.8 + vb * 0.7, -1.0, 1.0)
	return _make_wav(out)


static func _s16(d: PackedByteArray, i: int) -> int:
	var v := int(d[i * 2]) | (int(d[i * 2 + 1]) << 8)
	return v - 65536 if v >= 32768 else v


## Głuchy zgrzyt tarczy / broni przyjmującej cios: niski ton, krótkie dzwonienie, tłumiony stuk.
static func _synth_block(dur: float) -> AudioStreamWAV:
	var count := int(dur * float(SAMPLE_RATE))
	var out := PackedFloat32Array()
	out.resize(count)
	var rng := RandomNumberGenerator.new()
	rng.seed = 17
	var lp := 0.0
	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var ring := (sin(TAU * 610.0 * t) * 0.5 + sin(TAU * 1015.0 * t) * 0.3) * exp(-t * 24.0)
		var thud := sin(TAU * 118.0 * (0.7 + 0.3 * exp(-t * 28.0)) * t) * exp(-t * 32.0)
		lp = lerpf(lp, rng.randf_range(-1.0, 1.0), 0.35)
		out[i] = clampf((ring * 0.55 + thud * 0.75 + lp * exp(-t * 90.0) * 0.5) * 0.9, -1.0, 1.0)
	return _make_wav(out)


## Pęknięcie gardy: głośny, niski „trzask” z długim dzwonieniem i podkładem.
static func _synth_guard_break(dur: float) -> AudioStreamWAV:
	var count := int(dur * float(SAMPLE_RATE))
	var out := PackedFloat32Array()
	out.resize(count)
	var rng := RandomNumberGenerator.new()
	rng.seed = 23
	for i in range(count):
		var t := float(i) / float(SAMPLE_RATE)
		var ring := (sin(TAU * 480.0 * t) * 0.5 + sin(TAU * 830.0 * t) * 0.4 + sin(TAU * 1350.0 * t) * 0.3) * exp(-t * 9.0)
		var boom := sin(TAU * 62.0 * t) * exp(-t * 10.0)
		var crack := rng.randf_range(-1.0, 1.0) * exp(-t * 55.0)
		out[i] = clampf((ring * 0.6 + boom * 0.9 + crack * 0.7) * 0.85, -1.0, 1.0)
	return _make_wav(out)


## Rodzaj dźwięku trafienia wg klasy broni, siły i krytyka. kind: &"hit_light" / &"hit_heavy" z kontrolera broni.
static func sfx_kind_for(kind: StringName, weapon_id: StringName, heavy: bool, crit: bool) -> StringName:
	if kind != &"hit_light" and kind != &"hit_heavy":
		return kind
	if crit:
		return &"hit_crit"
	match weapon_id:
		&"dagger":
			return &"hit_stab"
		&"sword_1h", &"sword_2h":
			return &"hit_slash_heavy" if heavy else &"hit_slash_light"
		&"axe":
			return &"hit_chop_heavy" if heavy else &"hit_chop_light"
	return &"hit_heavy" if heavy else &"hit_light"


func _process(_delta: float) -> void:
	# Zatrzymanie prowadzi HitStop (timery czasu rzeczywistego); tu tylko zamykamy stan znacznika.
	if hitstop_active and not HitStop.active:
		hitstop_active = false
		hitstop_ended.emit()


func end_hitstop() -> void:
	HitStop.reset()
	if hitstop_active:
		hitstop_active = false
		hitstop_ended.emit()


func trigger_hitstop(duration_sec: float) -> void:
	if duration_sec <= 0.0:
		return
	last_hitstop_duration = duration_sec
	hitstop_count += 1
	hitstop_active = true
	HitStop.request(duration_sec)
	hitstop_started.emit(duration_sec)


func spawn_hit_vfx(world_pos: Vector3, is_heavy: bool = false, opts: Dictionary = {}) -> void:
	vfx_spawn_count += 1
	last_vfx_position = world_pos
	var kind: StringName = opts.get("kind", &"")
	var metal := kind in [&"block", &"perfect_block", &"guard_break"]
	var odir: Vector3 = opts.get("dir", Vector3.ZERO)
	last_spark_metal = metal
	last_spark_dir = odir.normalized() if odir.length_squared() > 0.0001 else Vector3.UP
	if not is_inside_tree() or get_tree().current_scene == null:
		return

	var crit := bool(opts.get("crit", false))
	var strength := float(opts.get("strength", 1.0 if is_heavy else 0.6))
	var flash := MeshInstance3D.new()
	var radius := 0.14 if is_heavy else 0.10
	if crit or kind == &"guard_break":
		radius *= 1.4
	flash.mesh = flash_mesh(radius)

	var color := Color(0.90, 0.14, 0.10, 1.0)
	if metal:
		color = Color(1.0, 0.95, 0.75, 1.0)
	elif crit:
		color = Color(1.0, 0.45, 0.10, 1.0)
	elif is_heavy:
		color = Color(0.95, 0.08, 0.05, 1.0)
	flash.material_override = unshaded_material(color)

	get_tree().current_scene.add_child(flash)
	flash.global_position = world_pos
	var timer := get_tree().create_timer(0.10 if not crit else 0.14, false, false, true)
	timer.timeout.connect(func() -> void:
		if is_instance_valid(flash):
			flash.queue_free()
	)
	_spawn_particles(world_pos, opts.get("dir", Vector3.ZERO), metal, strength, crit)


## Iskry (metal: blok) albo krople krwi (ciało) lecące wzdłuż kierunku ciosu; liczba i prędkość z siły trafienia.
func _spawn_particles(world_pos: Vector3, dir: Vector3, metal: bool, strength: float, crit: bool) -> void:
	particle_burst_count += 1
	last_spark_metal = metal
	var d := dir.normalized() if dir.length_squared() > 0.0001 else Vector3.UP
	last_spark_dir = d
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.emitting = false
	p.explosiveness = 1.0
	p.amount = clampi(int(round((10.0 + 14.0 * strength) * (1.5 if crit else 1.0))), 6, 48)
	p.lifetime = 0.35 if metal else 0.55
	p.direction = d
	p.spread = 24.0 if metal else 38.0
	p.initial_velocity_min = (3.0 if metal else 2.0) * (0.6 + 0.6 * strength)
	p.initial_velocity_max = (8.5 if metal else 5.5) * (0.6 + 0.6 * strength)
	p.gravity = Vector3(0.0, -9.0 if metal else -13.0, 0.0)
	p.particle_flag_align_y = true
	p.local_coords = false
	var color := Color(1.0, 0.82, 0.35) if metal else (Color(0.9, 0.35, 0.08) if crit else Color(0.55, 0.02, 0.02))
	p.mesh = particle_mesh(Vector3(0.018, 0.13, 0.018) if metal else Vector3(0.03, 0.05, 0.03), color)
	if not is_inside_tree() or get_tree().current_scene == null:
		p.queue_free()
		return
	get_tree().current_scene.add_child(p)
	p.global_position = world_pos
	p.emitting = true
	var t := get_tree().create_timer(p.lifetime + 0.4, false, false, true)
	t.timeout.connect(func() -> void:
		if is_instance_valid(p):
			p.queue_free()
	)


func play_placeholder_sfx(kind: StringName, world_pos: Vector3, pitch_mult: float = 1.0, volume_db: float = 0.0) -> void:
	sfx_play_count += 1
	last_sfx_kind = kind
	if _audio_player == null or not is_inside_tree():
		return
	_audio_player.global_position = world_pos
	var wav := _wav_cache.get(kind, _wav_cache.get(&"hit_light")) as AudioStreamWAV
	if wav == null:
		return
	_audio_player.stream = wav
	_audio_player.pitch_scale = randf_range(0.92, 1.08) * pitch_mult
	_audio_player.volume_db = volume_db
	if DisplayServer.get_name() != "headless":
		_audio_player.play()


func trigger_combat_feedback(kind: StringName, world_pos: Vector3, hitstop_sec: float, opts: Dictionary = {}) -> void:
	var weapon_id: StringName = opts.get("weapon_id", &"")
	var heavy := bool(opts.get("heavy", kind == &"hit_heavy"))
	# Cios w plecy (W6) brzmi i wygląda jak krytyk: ma być od razu czytelny.
	var crit := bool(opts.get("crit", false)) or bool(opts.get("backstab", false))
	var sfx_kind := sfx_kind_for(kind, weapon_id, heavy, crit)
	var strength := _strength_for(kind, heavy, crit) * PlayerController.attacker_impact(opts.get("attacker", null), "weight")
	trigger_hitstop(hitstop_sec)
	spawn_hit_vfx(world_pos, heavy, {"kind": kind, "crit": crit, "dir": opts.get("dir", Vector3.ZERO), "strength": strength})
	var pitch := float(SFX_WEAPON_PITCH.get(weapon_id, 1.0))
	play_placeholder_sfx(sfx_kind, world_pos, pitch, 2.0 if (crit or heavy or kind == &"guard_break") else 0.0)
	_camera_impact(kind, heavy, crit, strength, weapon_id)
	feedback_triggered.emit(kind, world_pos)


static func _strength_for(kind: StringName, heavy: bool, crit: bool) -> float:
	match kind:
		&"block":
			return 0.55
		&"perfect_block":
			return 0.8
		&"guard_break":
			return 1.2
	if crit:
		return 1.3
	return 1.0 if heavy else 0.55


## Kamera FPP: kick, FOV punch i wstrząs tylko dla ludzkiego gracza (jego trafienia i trafienia w niego).
func _camera_impact(kind: StringName, heavy: bool, crit: bool, strength: float, weapon_id: StringName) -> void:
	var host := get_parent() as PlayerController
	if host == null or host.fpp_camera == null or host.team_group != &"player":
		return
	camera_impact_count += 1
	var heavy_like := heavy or crit or kind == &"guard_break"
	host.fpp_camera.add_impact(strength, heavy_like, CombatTuning.weapon("impact", weapon_id, "kick", 0.6), CombatTuning.weapon("impact", weapon_id, "fov", 0.7))
