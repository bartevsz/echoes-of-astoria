class_name TransitionSmoother
extends SkeletonModifier3D

## Uniwersalne płynne przejścia (inercjalizacja), po nakładce, pracy ciała i pozie bloku, przed kuszą FPP
## i chwytem broni (kolejność: CharacterAnimator.order_modifiers). Przy zmianie akcji zapamiętuje
## różnicę między pozą z poprzedniej klatki a nową pozą z animacji (i wcześniejszych modyfikatorów: nakładka,
## poza bloku) i wygasza ją krzywą. Czas klipu w AnimationPlayer się nie zmienia, więc okna trafień, parry,
## anulowania i bufor zostają bez zmian; broń i hitbox (BoneAttachment) idą za wygładzoną pozą.
## Nie zależy od liczby klipów — działa dla każdej pary stan → stan, także przerwane przejście zaczyna się
## od tego, co właśnie widać. Parametry: data/combat_feel.json, sekcja "transitions" (per broń).

## Wyłącznik do pomiarów „przed/po” (testy, zrzuty).
static var enabled: bool = true

const DEFAULTS: Dictionary = {"attack": 0.14, "chain": 0.12, "charge": 0.16, "recover": 0.18, "move": 0.14, "dodge": 0.09,
	"action": 0.14, "block_exit": 0.14, "react": 0.06, "switch": 0.30, "ease": 0.6, "block_in": 0.10, "block_out": 0.16}

var animator: Node = null
## Do testów i diagnostyki.
var request_count: int = 0
var last_kind: StringName = &""
var last_duration: float = 0.0

var _prev: Array[Quaternion] = []
var _offset: Array[Quaternion] = []
## Kości z wygładzanym położeniem: biodra (ciągłość postaci) i barki (poza bloku FPP je przysuwa).
var _moved: PackedInt32Array = PackedInt32Array()
## Kości, które wyznaczają czas przejścia: bez palców (zgięcie palca nie wydłuża ruchu całego ciała).
var _body: PackedInt32Array = PackedInt32Array()
const SMALL_PARTS: Array[String] = ["Thumb", "Index", "Middle", "Ring", "Little", "Toes", "Eye", "Jaw"]
## Kości dołka przy zmianie broni: lewe i prawe ramię, prawa dłoń (-1 = brak).
var _dip_arms: PackedInt32Array = PackedInt32Array()
var _dip_hand: int = -1
var _prev_pos: PackedVector3Array = PackedVector3Array()
var _offset_pos: PackedVector3Array = PackedVector3Array()
var _pending: float = 0.0
var _pending_ease: float = 0.6
var _pending_limit: float = -1.0
## Najszybszy średni obrót kości w przejściu [stopnie/s]; przy większej różnicy póz czas rośnie (do limitu okna).
const MAX_AVG_DEG_PER_SEC: float = 650.0
## Dodatkowe pochylenie dłoni z bronią w dołku zmiany broni [°].
const DIP_BLADE_DEG: float = 95.0
var _ease: float = 0.6
var _dur: float = 0.0
var _t: float = 0.0
var _has_prev: bool = false
## Klip, dla którego liczone jest przejście: inny bez nowego żądania (bezpośrednie sterowanie AnimationPlayerem,
## przewijanie) porzuca różnicę i dołek, żeby poza była dokładnie z klipu.
var _clip: String = ""
## Obniżenie rąk przy zmianie broni (0 = brak).
var _dip_dur: float = 0.0
var _dip_t: float = 0.0
var _dip_swap: Callable = Callable()


func _init() -> void:
	name = "TransitionSmoother"


static func cfg_value(weapon_id: StringName, key: String) -> float:
	return CombatTuning.weapon("transitions", weapon_id, key, float(DEFAULTS.get(key, 0.12)))


## Zacznij wygładzanie od pozy widocznej teraz. max_sec > 0 skraca czas (np. przed oknem trafienia).
func request(kind: StringName, weapon_id: StringName, max_sec: float = -1.0) -> void:
	if not enabled:
		return
	var sec := cfg_value(weapon_id, String(kind))
	if max_sec >= 0.0:
		sec = minf(sec, max_sec)
	request_count += 1
	last_kind = kind
	last_duration = sec
	_pending = maxf(sec, 0.001)
	_clip = ""  # nowe przejście: klip docelowy zapamięta najbliższa klatka
	_capture_clip.call_deferred()
	_pending_limit = max_sec
	_pending_ease = cfg_value(weapon_id, "ease")
	# Unik: duża droga rąk (lewa ze sztyletem ok. 60 cm) — zawsze miękki start, bez ostrego szarpnięcia.
	if kind == &"dodge":
		_pending_ease = maxf(_pending_ease, 0.85)


## Zmiana broni: ręce schodzą w dół, w najniższym punkcie on_swap() podmienia modele, potem wracają.
func dip(weapon_id: StringName, on_swap: Callable) -> void:
	finish_dip()
	_dip_dur = cfg_value(weapon_id, "switch")
	_dip_t = 0.0
	_dip_swap = on_swap
	_clip = ""
	_capture_clip.call_deferred()
	if not enabled or not _has_prev or _dip_dur <= 0.0:
		finish_dip()


## Natychmiast kończy zmianę broni (np. cios w trakcie): modele podmienione, ręce w pozie z animacji.
func finish_dip() -> void:
	_swap_now()
	_dip_dur = 0.0


func is_dipping() -> bool:
	return _dip_dur > 0.0


## Postęp zmiany broni 0..1 (0, gdy nie trwa).
func get_dip_progress() -> float:
	return clampf(_dip_t / _dip_dur, 0.0, 1.0) if _dip_dur > 0.0 else 0.0


## Teleport / ożywienie / ragdoll: zapomnij poprzednią pozę.
func reset() -> void:
	_has_prev = false
	_dur = 0.0
	_pending = 0.0
	finish_dip()


func is_blending() -> bool:
	return _dur > 0.0 or _pending > 0.0


func _current_clip() -> String:
	var ap: AnimationPlayer = animator.get("anim_player") if animator != null else null
	return String(ap.assigned_animation) if ap != null else ""


## Po zakończeniu bieżącej klatki logiki (żądający zdążył uruchomić swój klip). Nie może czekać na pierwszą
## modyfikację szkieletu: klip przewinięty wcześniej z zewnątrz zostałby uznany za docelowy.
func _capture_clip() -> void:
	_clip = _current_clip()


func _swap_now() -> void:
	if _dip_swap.is_valid():
		var swap := _dip_swap
		_dip_swap = Callable()
		swap.call()


func _process(delta: float) -> void:
	if _dur > 0.0:
		_t += delta
		if _t >= _dur:
			_dur = 0.0
	if _dip_dur > 0.0:
		_dip_t += delta
		if _dip_t >= _dip_dur * 0.5:
			_swap_now()
		if _dip_t >= _dip_dur:
			_dip_dur = 0.0


## Waga zapamiętanej różnicy 1 → 0. ease 0 = szybki start i miękki koniec (sztylet), 1 = miękko z obu stron (ciężkie).
func _weight() -> float:
	var u := clampf(_t / _dur, 0.0, 1.0)
	var snappy := 1.0 - (1.0 - u) * (1.0 - u)
	var heavy := u * u * (3.0 - 2.0 * u)
	return 1.0 - lerpf(snappy, heavy, _ease)


func _process_modification() -> void:
	var skel := get_skeleton()
	if skel == null:
		return
	if not enabled or (animator != null and animator.has_method("skips_smoothing") and bool(animator.call("skips_smoothing"))):
		reset()
		return
	var n := skel.get_bone_count()
	if _prev.size() != n:
		_prev.resize(n)
		_offset.resize(n)
		_moved = PackedInt32Array()
		for bone_name in ["Hips", "LeftShoulder", "RightShoulder"]:
			var idx := skel.find_bone(bone_name)
			if idx >= 0:
				_moved.append(idx)
		_body = PackedInt32Array()
		for i in n:
			var bone := skel.get_bone_name(i)
			if not SMALL_PARTS.any(func(part: String) -> bool: return bone.contains(part)):
				_body.append(i)
		_dip_arms = PackedInt32Array()
		for bone_name in ["LeftUpperArm", "RightUpperArm"]:
			if skel.find_bone(bone_name) >= 0:
				_dip_arms.append(skel.find_bone(bone_name))
		_dip_hand = skel.find_bone("RightHand")
		_prev_pos.resize(_moved.size())
		_offset_pos.resize(_moved.size())
		_has_prev = false

	if _pending > 0.0:
		if _has_prev:
			for i in n:
				var d := (_prev[i] * skel.get_bone_pose_rotation(i).inverse()).normalized()
				_offset[i] = -d if d.w < 0.0 else d
			for k in _moved.size():
				_offset_pos[k] = _prev_pos[k] - skel.get_bone_pose_position(_moved[k])
			_dur = _pending
			var widest := 0.0
			for i in _body:
				widest = maxf(widest, rad_to_deg(_offset[i].get_angle()))
			var need := widest / MAX_AVG_DEG_PER_SEC
			if _pending_limit >= 0.0:
				need = minf(need, _pending_limit)
			# Duża droga w czasie skróconym przez okno trafienia: równiejsze tempo zamiast skoku w pierwszej klatce.
			var tight := widest / MAX_AVG_DEG_PER_SEC > _dur
			_dur = maxf(_dur, need)
			_ease = maxf(_pending_ease, 0.6) if tight else _pending_ease
			_t = 0.0
		_pending = 0.0

	var clip := _current_clip()
	if _dur > 0.0 or _dip_dur > 0.0:
		if _clip.is_empty():
			_clip = clip
		elif clip != _clip:
			_dur = 0.0
			finish_dip()
	var w := _weight() if _dur > 0.0 else 0.0
	for i in n:
		var q := skel.get_bone_pose_rotation(i)
		if w > 0.0:
			q = Quaternion.IDENTITY.slerp(_offset[i], w) * q
			skel.set_bone_pose_rotation(i, q)
		_prev[i] = q
	for k in _moved.size():
		var p := skel.get_bone_pose_position(_moved[k])
		if w > 0.0:
			p += _offset_pos[k] * w
			skel.set_bone_pose_position(_moved[k], p)
		_prev_pos[k] = p
	_has_prev = true

	# Zmiana broni: łagodny dołek obu rąk (obrót ramion w dół wokół osi poprzecznej postaci).
	if _dip_dur > 0.0:
		var s := sin(PI * get_dip_progress())
		var angle := deg_to_rad(38.0) * s * s
		# W osiach szkieletu (przód +Z) dodatni obrót wokół +X opuszcza ręce.
		for i in _dip_arms:
			var g := skel.get_bone_global_pose(i)
			g.basis = Basis(Vector3.RIGHT, angle) * g.basis
			skel.set_bone_global_pose(i, g)
			_prev[i] = skel.get_bone_pose_rotation(i)
		# Ostrze pochyla się w przód razem z opadaniem, inaczej przy dłoni już pod ekranem sterczy samo w kadrze.
		var hand := _dip_hand
		if hand >= 0 and animator != null and not bool(animator.get("third_person")):
			var x := skel.get_bone_global_pose(hand)
			x.basis = Basis(Vector3.RIGHT, deg_to_rad(DIP_BLADE_DEG) * s * s) * x.basis
			skel.set_bone_global_pose(hand, x)
			_prev[hand] = skel.get_bone_pose_rotation(hand)
