class_name MonsterTelegraph
extends Node

## Zapowiedź ataku potwora dźwiękiem: warkot (ghul), bulgot (topielec) albo syk (wężolud) na magistrali „Telegraf”.
## Rusza od razu na początku zamachu (sygnał ArenaMonster.attack_telegraph), więc wyprzedza uderzenie o cały zamach
## (co najmniej data/telegraph_audio.json → lead_sec.heavy, uwaga D1). Gatunek z metodą cue_lead_sec(time_to_hit)
## może to wyprzedzenie zmienić. Przerwany atak albo śmierć = cisza. Grupa: jak u ludzi, głośny jest pierwszy.

var cue_count: int = 0

var _m: ArenaMonster = null
var _player: AudioStreamPlayer3D = null
var _key: StringName = &""
var _wait: float = 0.0
var _until_hit: float = 0.0


func _ready() -> void:
	name = "MonsterTelegraph"
	_m = get_parent() as ArenaMonster
	set_physics_process(false)
	if _m != null:
		_m.attack_telegraph.connect(_on_telegraph)


func _on_telegraph(key: StringName, time_to_hit: float) -> void:
	_key = key
	_until_hit = time_to_hit
	var lead := time_to_hit
	if _m.has_method(&"cue_lead_sec"):
		lead = float(_m.call(&"cue_lead_sec", time_to_hit))
	_wait = maxf(time_to_hit - lead, 0.0)
	set_physics_process(true)


func is_playing() -> bool:
	return _player != null and _player.playing


func _physics_process(delta: float) -> void:
	if _m.is_dead or _m.attack_key != _key:
		# Po uderzeniu dźwięk wybrzmiewa sam; przerwany wcześniej milknie od razu.
		if _until_hit > 0.0 and _player != null:
			_player.stop()
		set_physics_process(false)
		return
	_until_hit -= delta
	if _wait >= 0.0:
		_wait -= delta
		if _wait < 0.0:
			_cue()
	elif _until_hit <= 0.0:
		set_physics_process(false)


func _cue() -> void:
	if _player == null:
		TelegraphAudio.ensure_buses()
		_player = TelegraphAudio.make_player("TelegrafPotwora")
		_m.add_child(_player)
	cue_count += 1
	_player.stream = MonsterAwareness.growl(_m.kind)
	_player.volume_db = TelegraphAudio.register(_m.attacker_id, _m.global_position, "monster", Engine.get_physics_frames())
	_player.pitch_scale = randf_range(1.1, 1.25)  # krótszy i wyższy niż warkot ostrzeżenia
	_player.play()
