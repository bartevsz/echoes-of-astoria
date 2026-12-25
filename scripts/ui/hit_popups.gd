extends Control

## Napisy trafień przy celowniku / miejscu trafienia (claude/hud.md, sekcje 2 i 4): dokładna liczba obrażeń,
## „Critical hit!” na czerwono, cios w plecy na złoto, lód na niebiesko, ogień na pomarańczowo, słabszy cios mniejszy i szary.
## Każdy napis dostaje wolne miejsce, wszystkie płyną w górę z tą samą prędkością (więc się nie nachodzą),
## maleją i zanikają. Tylko pokazuje dane z sygnałów walki.

const Style := preload("res://scripts/ui/hud_style.gd")

const LIFE_SEC := 1.15
const DRIFT_PX := 44.0  # na sekundę
const SIZE_NORMAL := 26
const SIZE_HEAVY := 30
const SIZE_CRIT := 32
const SIZE_WEAK := 19
const SIZE_DOT := 21
## Przesunięcia od punktu trafienia, w kolejności sprawdzania (dalej: coraz szersze pierścienie).
const SLOTS: Array[Vector2] = [
	Vector2(48, -20), Vector2(-58, -26), Vector2(20, -68), Vector2(-44, -78),
	Vector2(104, -52), Vector2(-112, -14), Vector2(76, 34), Vector2(-80, 40),
]

## {label: Label, center: Vector2, size: Vector2, age: float, text: String, color: Color, kind: StringName}
var entries: Array[Dictionary] = []
## Miejsca zajęte na stałe (celownik, licznik combo) — ustawia HUD.
var reserved: Array[Rect2] = []


func _init() -> void:
	name = "HitPopups"
	mouse_filter = Control.MOUSE_FILTER_IGNORE


static func format_damage(amount: float) -> String:
	if absf(amount - roundf(amount)) < 0.05 or amount >= 100.0:
		return "%d" % int(roundf(amount))
	return "%.1f" % amount


## Trafienie bronią. info: patrz MeleeWeaponController.hit_info.
func show_hit(info: Dictionary) -> void:
	var damage := float(info.get("damage", 0.0))
	if damage <= 0.0:
		return
	var crit := bool(info.get("crit", false))
	var weak := bool(info.get("weak", false))
	var heavy := bool(info.get("heavy", false))
	var color := Style.BONE
	var font_size := SIZE_HEAVY if heavy else SIZE_NORMAL
	var text := format_damage(damage)
	var kind := &"hit"
	var backstab := StringName(info.get("backstab", &""))
	if not backstab.is_empty() and not weak:
		color = Style.GOLD
		font_size = SIZE_CRIT
		text = ("Z zaskoczenia!\n" if backstab == &"unaware" else "W plecy!\n") + text
		kind = &"backstab"
	if crit:
		color = Style.CRIT
		font_size = SIZE_CRIT
		text = "Critical hit!\n" + text
		kind = &"crit"
	elif weak:
		color = Style.WEAK
		font_size = SIZE_WEAK
		kind = &"weak"
	_spawn(text, color, font_size, anchor_for(info.get("position", null)), kind)


## Żywioły: amount > 0 to obrażenia, amount = 0 to nałożenie efektu (napis słowny, jak przy krytyku).
func show_elemental(element: StringName, amount: float, world_pos: Variant) -> void:
	var color := Style.FIRE
	var word := "Ogień!"
	match element:
		&"ice":
			color = Style.ICE
			word = "Mróz!"
		&"freeze":
			color = Style.ICE
			word = "Zamrożenie!"
		&"explosion":
			word = "Pożoga!"
		&"bleed":
			color = Style.BLEED
			word = "Krwawienie!"
		&"slow":
			return
	if amount <= 0.0:
		_spawn(word, color, SIZE_NORMAL, anchor_for(world_pos), element)
	elif element == &"explosion":
		_spawn("%s\n%s" % [word, format_damage(amount)], color, SIZE_CRIT, anchor_for(world_pos), element)
	else:
		_spawn(format_damage(amount), color, SIZE_DOT, anchor_for(world_pos), element)


## Punkt ekranu dla pozycji w świecie, w bezpiecznym obszarze; bez pozycji lub za kamerą: celownik.
func anchor_for(world_pos: Variant) -> Vector2:
	var center := size * 0.5
	if not (world_pos is Vector3) or not is_inside_tree():
		return center
	var cam := get_viewport().get_camera_3d()
	if cam == null or cam.is_position_behind(world_pos):
		return center
	var safe := safe_rect()
	return cam.unproject_position(world_pos).clamp(safe.position, safe.end)


func safe_rect() -> Rect2:
	return Rect2(size * Style.SAFE_MARGIN, size * (1.0 - 2.0 * Style.SAFE_MARGIN))


func rect_of(e: Dictionary) -> Rect2:
	var s: Vector2 = e["size"]
	return Rect2((e["center"] as Vector2) - s * 0.5, s)


func _spawn(text: String, color: Color, font_size: int, anchor: Vector2, kind: StringName) -> void:
	var l := Label.new()
	Style.style_label(l, font_size, color, 6)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_constant_override("line_spacing", -4)
	l.text = text
	add_child(l)
	var box := l.get_combined_minimum_size()
	l.size = box
	l.pivot_offset = box * 0.5
	var center := _free_spot(anchor, box)
	while center == Vector2.INF and not entries.is_empty():
		_remove(0)
		center = _free_spot(anchor, box)
	if center == Vector2.INF:
		center = anchor
	l.position = center - box * 0.5
	entries.append({"label": l, "center": center, "size": box, "age": 0.0, "text": text, "color": color, "kind": kind})


func _free_spot(anchor: Vector2, box: Vector2) -> Vector2:
	var safe := safe_rect()
	var lo := safe.position + box * 0.5 + Vector2(0.0, DRIFT_PX * LIFE_SEC)
	var hi := safe.end - box * 0.5
	var candidates: Array[Vector2] = []
	for s in SLOTS:
		candidates.append(s)
	for ring in range(1, 7):
		var radius := 90.0 + 36.0 * ring
		for i in 12:
			candidates.append(Vector2.from_angle(TAU * float(i) / 12.0 - PI * 0.5) * radius * Vector2(1.4, 1.0))
	for offset in candidates:
		var c := anchor + offset
		c = Vector2(clampf(c.x, lo.x, maxf(lo.x, hi.x)), clampf(c.y, lo.y, maxf(lo.y, hi.y)))
		var r := Rect2(c - box * 0.5, box).grow(2.0)
		var free := true
		for e in entries:
			if r.intersects(rect_of(e)):
				free = false
				break
		if free:
			# Napis płynie w górę, więc nie może też przeciąć stałych elementów po drodze.
			var path := Rect2(r.position - Vector2(0.0, DRIFT_PX * LIFE_SEC), r.size + Vector2(0.0, DRIFT_PX * LIFE_SEC))
			for res in reserved:
				if path.intersects(res):
					free = false
					break
		if free:
			return c
	return Vector2.INF


func advance(delta: float) -> void:
	var i := 0
	while i < entries.size():
		var e := entries[i]
		e["age"] = float(e["age"]) + delta
		var t := float(e["age"]) / LIFE_SEC
		if t >= 1.0:
			_remove(i)
			continue
		e["center"] = (e["center"] as Vector2) + Vector2(0.0, -DRIFT_PX * delta)
		var l := e["label"] as Label
		l.position = (e["center"] as Vector2) - (e["size"] as Vector2) * 0.5
		l.scale = Vector2.ONE * lerpf(1.0, 0.6, t * t)
		l.modulate.a = clampf((1.0 - t) / 0.45, 0.0, 1.0)
		i += 1


func _remove(index: int) -> void:
	(entries[index]["label"] as Label).queue_free()
	entries.remove_at(index)


func _process(delta: float) -> void:
	advance(delta)
