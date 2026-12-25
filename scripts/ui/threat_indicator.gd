class_name ThreatIndicator
extends Control

## Opcjonalny wskaźnik kierunku zapowiedzi ataku dla osób słabiej słyszących (domyślnie wyłączony:
## data/telegraph_audio.json -> indicator_enabled albo ustawienie projektu game/accessibility/threat_indicator).
## Łuk na okręgu wokół środka ekranu po stronie, z której słychać zapowiedź; cięższa = grubszy.

const SETTING := "game/accessibility/threat_indicator"
const SHOW_SEC: float = 0.6
const RADIUS: float = 120.0
const ARC_HALF: float = 0.3
const COLOR := Color(1.0, 0.72, 0.25, 0.85)

var enabled: bool = false
## Kąty łuków narysowanych w ostatniej klatce (0 = przed graczem, dodatni w prawo) — także dla testów.
var angles: Array[float] = []

var _marks: Array[Dictionary] = []


func _ready() -> void:
	name = "ThreatIndicator"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	enabled = bool(ProjectSettings.get_setting(SETTING, TelegraphAudio.config().get("indicator_enabled", false)))


## Kąt źródła względem kierunku patrzenia kamery (w płaszczyźnie poziomej).
static func relative_angle(camera: Transform3D, source: Vector3) -> float:
	var local := camera.affine_inverse() * source
	return atan2(local.x, -local.z)


func _process(_delta: float) -> void:
	_marks.clear()
	angles.clear()
	var cam := get_viewport().get_camera_3d() if enabled else null
	if cam != null:
		var frame := Engine.get_physics_frames()
		var keep := int(SHOW_SEC * Engine.physics_ticks_per_second)
		for r in TelegraphAudio.recent:
			if frame - int(r["frame"]) <= keep:
				var a := relative_angle(cam.global_transform, r["pos"])
				angles.append(a)
				_marks.append({"angle": a, "loud": r["loud"]})
	queue_redraw()


func _draw() -> void:
	for m in _marks:
		var a := float(m["angle"]) - PI * 0.5
		draw_arc(size * 0.5, RADIUS, a - ARC_HALF, a + ARC_HALF, 16, COLOR, 9.0 if bool(m["loud"]) else 4.0, true)
