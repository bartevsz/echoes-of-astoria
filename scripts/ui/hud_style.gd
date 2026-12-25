extends RefCounted

## Wspólny wygląd HUD (ciemne średniowieczne fantasy, przygaszone barwy): czcionka szeryfowa, kolory, etykiety.

const BONE := Color(0.87, 0.83, 0.72)
const MUTED := Color(0.66, 0.63, 0.56)
const GOLD := Color(0.83, 0.68, 0.38)
const CRIT := Color(0.84, 0.13, 0.09)
const ICE := Color(0.42, 0.66, 0.93)
const FIRE := Color(0.93, 0.49, 0.12)
const BLEED := Color(0.62, 0.09, 0.12)
const WEAK := Color(0.56, 0.55, 0.52)
const BLOCK := Color(0.55, 0.68, 0.82)
const DANGER := Color(0.86, 0.3, 0.2)
const OUTLINE := Color(0.03, 0.02, 0.015, 0.92)
## Bezpieczny obszar napisów: margines od krawędzi (ułamek ekranu), hud.md sekcja 6 pkt 5.
const SAFE_MARGIN := 0.1

static var _font: Font = null


static func font() -> Font:
	if _font == null:
		var f := SystemFont.new()
		f.font_names = PackedStringArray(["EB Garamond", "Cormorant Garamond", "Linux Libertine O", "Libertinus Serif", "DejaVu Serif", "Liberation Serif", "Noto Serif", "serif"])
		f.font_weight = 600
		_font = f
	return _font


static func style_label(l: Label, size: int, color: Color, outline: int = 4) -> Label:
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font", font())
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", OUTLINE)
	l.add_theme_constant_override("outline_size", outline)
	return l
