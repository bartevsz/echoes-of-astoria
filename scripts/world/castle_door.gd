@tool
class_name CastleDoor
extends Node3D

## Jedno przejście zamku (drzwi, krata, brona, tajna ściana albo regał), budowane przez CastleDoors z danych
## data/world/castle_build.json. Skrzydła to AnimatableBody3D ze zderzeniem. Ruch jest wygładzony i zatrzymuje się,
## gdy skrzydło miałoby dotknąć postaci, więc nikogo nie przygniata ani nie wypycha przez ścianę.
## Kierunki: `os` (d) to oś przejścia, u = d obrócone o +90° (zawias → koniec lewego skrzydła).

signal toggled(open: bool)

const SWING_SEC: float = 0.9
const HEAVY_SEC: float = 1.7            # brama dziedzińca
const GRIND_SEC: float = 2.8            # tajna ściana
const SHELF_SEC: float = 2.2
const PORTCULLIS_SEC: float = 3.2
const PORTCULLIS_LIFT: float = 3.6
const ANGLE_FREE: float = 100.0         # skrzydło w cienkiej ścianie albo w kracie
const ANGLE_WALL: float = 88.0          # skrzydło w grubym murze: dalej wchodziłoby w ościeże
const MIN_ANGLE: float = 70.0
const BLOCKED_REVERSE_SEC: float = 1.2  # tyle czeka na zejście z drogi, potem się cofa (przy zamykaniu)
const LEAF_TOUCH: float = 0.03
const BODY_MASK: int = 1 | 4            # świat z graczem, postacie AI

var id: String = ""
var kind: String = ""
var secret: bool = false
var width: float = 1.0
var height: float = 2.0
## Środek dołu otworu i oś przejścia (Godot).
var middle: Vector3 = Vector3.ZERO
var axis: Vector3 = Vector3.RIGHT
var half_depth: float = 0.4
## 0 = zamknięte, 1 = otwarte; `side` = strona, w którą odchyla się skrzydło (+1: w stronę +axis).
var progress: float = 0.0
var want_open: bool = false
var side: int = 1
## Wymuszona strona otwierania (0 = od gracza).
var fixed_side: int = 0
## Przesunięcia regału: najpierw w pokój, potem w bok (Godot, metry).
var shelf_pull: Vector3 = Vector3.ZERO
var shelf_slide: Vector3 = Vector3.ZERO
var leaves: Array[Dictionary] = []      # body, shape, rest: Transform3D, sign: +1 lewe / -1 prawe, center: Vector3 (lokalnie)
var angles: Dictionary = {}             # strona -> kąt wolny od przeszkód
var _blocked: float = 0.0


func _ready() -> void:
	set_physics_process(false)


func is_open() -> bool:
	return progress >= 1.0


func is_closed() -> bool:
	return progress <= 0.0


func add_leaf(body: AnimatableBody3D, shape: CollisionShape3D, sgn: int) -> void:
	add_child(body)
	leaves.append({"body": body, "shape": shape, "rest": body.transform, "sign": sgn})


## Czas pełnego ruchu.
func duration() -> float:
	match kind:
		"brona":
			return PORTCULLIS_SEC
		"sciana":
			return GRIND_SEC
		"regal":
			return SHELF_SEC
		"dwuskrzydlowe":
			return HEAVY_SEC
	return SWING_SEC


## Przełącza przejście; `user_at` = położenie gracza (skrzydła odchylają się od niego).
func toggle(user_at: Vector3) -> void:
	set_open(not want_open, user_at)


func set_open(open: bool, user_at: Vector3 = Vector3.INF) -> void:
	if open and is_closed() and _swings():
		side = _pick_side(user_at)
	want_open = open
	_blocked = 0.0
	set_physics_process(true)
	toggled.emit(open)


## Ustawia stan natychmiast (start sceny, testy).
func snap_open(open: bool, to_side: int = 1) -> void:
	if _swings():
		side = fixed_side if fixed_side != 0 else to_side
	want_open = open
	progress = 1.0 if open else 0.0
	_apply(progress)
	set_physics_process(false)


func _swings() -> bool:
	return kind in ["drzwi", "okucie", "krata", "dwuskrzydlowe"]


func _pick_side(user_at: Vector3) -> int:
	if fixed_side != 0:
		return fixed_side
	var away := 1
	if user_at.is_finite() and (user_at - global_transform * middle).dot(global_basis * axis) > 0.0:
		away = -1
	# Gdy z tej strony stoi mebel albo ściana, a z drugiej jest miejsce, otwiera się w drugą.
	if free_angle(away) < MIN_ANGLE and free_angle(-away) > free_angle(away) + 15.0:
		return -away
	return away


func max_angle() -> float:
	return ANGLE_FREE if half_depth < 0.15 else ANGLE_WALL


## Największy kąt [°], o jaki skrzydła mogą się odchylić na stronę `to_side`, zanim wejdą w stały element.
func free_angle(to_side: int) -> float:
	if angles.has(to_side):
		return angles[to_side]
	var best := max_angle()
	if is_inside_tree():
		var space := get_world_3d().direct_space_state
		var own: Array[RID] = []
		for l in leaves:
			own.append((l["body"] as AnimatableBody3D).get_rid())
		for l in leaves:
			var box := (l["shape"] as CollisionShape3D).shape as BoxShape3D
			# Sprawdzana jest część skrzydła wystająca poza mur, bez dołu i góry (progi, dywany, nadproża).
			var from := half_depth + 0.12
			var reach := box.size.x - 0.03
			if reach - from < 0.05:
				continue
			# Tylko do wysokości, od której zaczyna się łuk (jak rise_of w generate_castle.py).
			var top := height - width * (0.62 if width >= 1.4 else 0.24) - 0.1
			var probe := BoxShape3D.new()
			probe.size = Vector3(reach - from, top - 0.2, 0.05)
			var q := PhysicsShapeQueryParameters3D.new()
			q.shape = probe
			q.collision_mask = 1
			q.exclude = own
			var a := 30.0
			while a <= best:
				var xf := _swing_xf(l, a, to_side)
				var off := Vector3(float(l["sign"]) * (from + reach) * 0.5, top * 0.5 + 0.1, 0.0)
				q.transform = global_transform * xf * Transform3D(Basis.IDENTITY, off)
				if _hits_static(space.intersect_shape(q, 16)):
					best = maxf(20.0, a - 6.0)
					break
				a += 4.0
	angles[to_side] = best
	return best


func _hits_static(hits: Array[Dictionary]) -> bool:
	for h in hits:
		if not h["collider"] is CharacterBody3D:
			return true
	return false


func _swing_xf(leaf: Dictionary, deg: float, to_side: int) -> Transform3D:
	# Lewe skrzydło obrócone o +kąt idzie na stronę -axis, prawe odwrotnie.
	var rest: Transform3D = leaf["rest"]
	return Transform3D(rest.basis * Basis(Vector3.UP, deg_to_rad(deg) * -float(to_side) * float(leaf["sign"])), rest.origin)


func pose(leaf: Dictionary, p: float) -> Transform3D:
	var rest: Transform3D = leaf["rest"]
	var e := p * p * (3.0 - 2.0 * p)
	match kind:
		"brona":
			return rest.translated(Vector3(0.0, PORTCULLIS_LIFT * e, 0.0))
		"sciana":
			return rest.translated(Vector3(0.0, -(height + 0.03) * e, 0.0))
		"regal":
			var a := smoothstep(0.0, 0.3, p)
			var b := smoothstep(0.3, 1.0, p)
			return rest.translated(shelf_pull * a + shelf_slide * b)
	return _swing_xf(leaf, free_angle(side) * e, side)


func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	var target := 1.0 if want_open else 0.0
	if progress == target:
		set_physics_process(false)
		return
	var next := move_toward(progress, target, delta / duration())
	if _touches_body(next):
		_blocked += delta
		# Zamykane drzwi wracają, brona i otwierane skrzydła czekają nad postacią albo przed nią.
		if _blocked > BLOCKED_REVERSE_SEC and not want_open and kind != "brona":
			want_open = true
			_blocked = 0.0
			toggled.emit(true)
		return
	_blocked = 0.0
	progress = next
	_apply(progress)


func _apply(p: float) -> void:
	for l in leaves:
		var body := l["body"] as AnimatableBody3D
		body.transform = pose(l, p)
		if kind == "sciana":
			# Płyta schowana w fundamencie nie może wystawać ze stropu niższego przejścia.
			body.visible = p < 1.0
			(l["shape"] as CollisionShape3D).disabled = p >= 1.0


## Czy w położeniu `p` skrzydło dotknie postaci.
func _touches_body(p: float) -> bool:
	if not is_inside_tree():
		return false
	var vertical := kind in ["brona", "sciana"]
	if vertical and p > progress:
		return false                        # brona w górę i płyta w dół zawsze odsuwają się od postaci
	var space := get_world_3d().direct_space_state
	for l in leaves:
		var cs := l["shape"] as CollisionShape3D
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = cs.shape
		if vertical:
			# Tylko postać stojąca w świetle przejścia; kto opiera się o lico, nie przeszkadza.
			var slim := BoxShape3D.new()
			slim.size = (cs.shape as BoxShape3D).size - Vector3(0.06, 0.0, 0.06)
			q.shape = slim
		else:
			q.margin = LEAF_TOUCH
		q.collision_mask = BODY_MASK
		q.exclude = [(l["body"] as AnimatableBody3D).get_rid()]
		q.transform = global_transform * pose(l, p) * cs.transform
		if kind == "brona":
			q.transform.origin.y -= 0.08
		var now := global_transform * (l["body"] as AnimatableBody3D).transform * cs.transform
		for h in space.intersect_shape(q, 24):
			var who := h["collider"] as CharacterBody3D
			if who == null:
				continue
			# Kto już dotyka skrzydła, nie blokuje ruchu, który się od niego oddala.
			var at := who.global_position + Vector3(0.0, 0.9, 0.0)
			if _gap(cs, q.transform, at) < _gap(cs, now, at) - 0.0005 or vertical:
				return true
	return false


static func _gap(cs: CollisionShape3D, xf: Transform3D, at: Vector3) -> float:
	var half := (cs.shape as BoxShape3D).size * 0.5
	var p := xf.affine_inverse() * at
	return p.distance_to(p.clamp(-half, half))


## Najbliższy punktowi `eye` punkt skrzydeł (świat).
func nearest_point(eye: Vector3) -> Vector3:
	var best := Vector3.INF
	for l in leaves:
		var cs := l["shape"] as CollisionShape3D
		var xf := global_transform * (l["body"] as AnimatableBody3D).transform * cs.transform
		var half := (cs.shape as BoxShape3D).size * 0.5
		var p := xf * (xf.affine_inverse() * eye).clamp(-half, half)
		if p.distance_squared_to(eye) < best.distance_squared_to(eye):
			best = p
	return best


func body_rids() -> Array[RID]:
	var out: Array[RID] = []
	for l in leaves:
		out.append((l["body"] as AnimatableBody3D).get_rid())
	return out


func prompt() -> String:
	if secret:
		return "F - zamknij przejście" if want_open else "F - zbadaj"
	if kind == "brona":
		return "F - opuść bronę" if want_open else "F - podnieś bronę"
	if kind == "krata":
		return "F - zamknij kratę" if want_open else "F - otwórz kratę"
	return "F - zamknij" if want_open else "F - otwórz"
