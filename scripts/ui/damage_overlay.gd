extends ColorRect

## Czerwona plama / szum przy obrażeniach (claude/hud.md, sekcje 3 i 6 pkt 6): nieprzezroczystość rośnie
## z obrażeniem względem maksymalnego HP. Tekstura szumu generowana w kodzie (bez plików graficznych).

const SHADER := preload("res://shaders/damage_overlay.gdshader")
const NOISE_SIZE := 256

## Nieprzezroczystość najsłabszego i najmocniejszego ciosu; FULL_RATIO: ułamek maks. HP dający pełną siłę.
const MIN_ALPHA := 0.14
const MAX_ALPHA := 0.85
const FULL_RATIO := 0.3
const FADE_SEC := 1.4

var strength: float = 0.0
var _fade_rate: float = 0.0

static var _noise: ImageTexture = null


static func noise_texture() -> ImageTexture:
	if _noise == null:
		var n := FastNoiseLite.new()
		n.seed = 1913
		n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		n.frequency = 0.022
		n.fractal_octaves = 5
		n.fractal_gain = 0.62
		var img := n.get_seamless_image(NOISE_SIZE, NOISE_SIZE)
		img.convert(Image.FORMAT_L8)
		_noise = ImageTexture.create_from_image(img)
	return _noise


static func alpha_for(damage: float, max_hp: float) -> float:
	if damage <= 0.0 or max_hp <= 0.0:
		return 0.0
	return lerpf(MIN_ALPHA, MAX_ALPHA, clampf(damage / max_hp / FULL_RATIO, 0.0, 1.0))


func _init() -> void:
	name = "DamageOverlay"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mat.set_shader_parameter("noise_tex", noise_texture())
	material = mat
	modulate.a = 0.0
	visible = false


## Nowe obrażenia: silniejszy cios podnosi nieprzezroczystość, słabszy nie obniża trwającej.
func hit(damage: float, max_hp: float) -> void:
	var a := alpha_for(damage, max_hp)
	if a <= 0.0:
		return
	if a >= strength:
		strength = a
		_fade_rate = a / FADE_SEC
		(material as ShaderMaterial).set_shader_parameter("offset", Vector2(randf(), randf()))
	modulate.a = strength
	visible = true


func advance(delta: float) -> void:
	if strength <= 0.0:
		return
	strength = maxf(0.0, strength - _fade_rate * delta)
	modulate.a = strength
	visible = strength > 0.0


func _process(delta: float) -> void:
	advance(delta)
