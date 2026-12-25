extends Node3D

## Ślepy test rozpoznawania zapowiedzi (scenes/tools/telegraf_test.tscn, F6). Czarny ekran, losowa zapowiedź
## z losowego kierunku; odpowiedź: kto (1–4), potem skąd (strzałki). Po TRIALS próbach wynik.

const TRIALS: int = 20
const DISTANCE: float = 5.0
const WHO := [["Zbir", &"axe"], ["Łotr", &"dagger"], ["Bandyta", &"sword_1h"], ["Kusznik", &"crossbow"]]
const WHERE := [["przód", Vector3(0, 0, -1), KEY_UP], ["prawo", Vector3(1, 0, 0), KEY_RIGHT],
	["tył", Vector3(0, 0, 1), KEY_DOWN], ["lewo", Vector3(-1, 0, 0), KEY_LEFT]]

var trial: int = 0
var score_who: int = 0
var score_where: int = 0
var who: int = 0
var where: int = 0
var answer_who: int = -1

var _label: Label
var _players: Array[AudioStreamPlayer3D] = []
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	TelegraphAudio.ensure_buses()
	var cam := Camera3D.new()
	add_child(cam)
	cam.make_current()
	var layer := CanvasLayer.new()
	add_child(layer)
	var black := ColorRect.new()
	black.color = Color.BLACK
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(black)
	_label = Label.new()
	_label.set_anchors_preset(Control.PRESET_FULL_RECT)
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	layer.add_child(_label)
	for i in 2:
		var p := TelegraphAudio.make_player("Probka%d" % i)
		add_child(p)
		_players.append(p)
	_next()


func _next() -> void:
	answer_who = -1
	if trial >= TRIALS:
		_label.text = "Koniec. Kto: %d/%d, skąd: %d/%d.\nEnter: jeszcze raz, Esc: wyjście." % [score_who, TRIALS, score_where, TRIALS]
		return
	trial += 1
	who = _rng.randi_range(0, WHO.size() - 1)
	where = _rng.randi_range(0, WHERE.size() - 1)
	_label.text = "Próba %d/%d\nKto? 1 Zbir, 2 Łotr, 3 Bandyta, 4 Kusznik\nSpacja: powtórz dźwięk" % [trial, TRIALS]
	play_current()


func play_current() -> void:
	var weapon: StringName = WHO[who][1]
	var pos: Vector3 = (WHERE[where][1] as Vector3) * DISTANCE
	var cc := TelegraphAudio.class_cfg(weapon)
	var keys: Array[String] = []
	if weapon == &"crossbow":
		keys.append("click")
	else:
		keys.append(String((TelegraphAudio.config().get("weapon_swish", {}) as Dictionary).get(String(weapon), cc.get("heavy", "swish_mid"))))
		var voice := String(cc.get("heavy_voice", ""))
		if voice.is_empty():
			voice = String(cc.get("thrust_voice", ""))
		if not voice.is_empty():
			keys.append(voice)
	for i in _players.size():
		_players[i].stop()
		if i >= keys.size():
			continue
		_players[i].position = pos
		_players[i].stream = TelegraphAudio.stream(keys[i])
		_players[i].pitch_scale = 1.5 if weapon == &"crossbow" else float(cc.get("pitch", 1.0))
		_players[i].volume_db = float(cc.get("volume_db", 0.0))
		_players[i].play()


## Odpowiedź klawiszem (publiczne dla testów).
func answer(key: Key) -> void:
	if trial >= TRIALS and answer_who == -1 and key == KEY_ENTER:
		trial = 0
		score_who = 0
		score_where = 0
		_next()
		return
	if key == KEY_SPACE:
		play_current()
		return
	if answer_who < 0:
		var n := int(key) - int(KEY_1)
		if n >= 0 and n < WHO.size() and not _label.text.begins_with("Koniec"):
			answer_who = n
			_label.text = "Próba %d/%d\nSkąd? strzałki: góra = przód, dół = tył" % [trial, TRIALS]
		return
	for i in WHERE.size():
		if key == WHERE[i][2]:
			score_who += 1 if answer_who == who else 0
			score_where += 1 if i == where else 0
			_next()
			return


func _unhandled_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	if k.keycode == KEY_ESCAPE:
		get_tree().quit()
		return
	answer(k.keycode)
