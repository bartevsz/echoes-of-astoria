extends RefCounted

## Zegar gry w milisekundach, który stoi w pauzie (menu ESC). Dla odliczań liczonych z zegara systemowego
## (mikstura, okna perków, combo na HUD): bez tego upływałyby przy zatrzymanej grze.
## Użycie: const GameClock := preload("res://scripts/settings/game_clock.gd")

static var _paused_total: int = 0
static var _since: int = -1


static func msec() -> int:
	return (_since if _since >= 0 else Time.get_ticks_msec()) - _paused_total


static func pause() -> void:
	if _since < 0:
		_since = Time.get_ticks_msec()


static func resume() -> void:
	if _since >= 0:
		_paused_total += Time.get_ticks_msec() - _since
		_since = -1
