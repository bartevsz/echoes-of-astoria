class_name RangedWeapon
extends RefCounted

## Wspólne narzędzia broni dystansowej (kusza, B20 zamknięte 22.12) dla gracza i przeciwników AI:
## - wpis animacji awaryjnej, gdyby w data/anim_map.json zabrakło weapons.crossbow (wpis istnieje od 22.12),
## - model awaryjny z prostych brył, gdyby zabrakło assets/models/crossbow.glb (model istnieje od 22.12),
## - rozrzut strzału, siatka bełtu dla pocisków (BoltProjectiles) i syntetyczne dźwięki kuszy.
## Konwencja modelu (jak pozostałe bronie, układ glTF): (0,0,0) = GripRight, łoże wzdłuż +Y (przód = łuczysko),
## rowek na bełt w stronę -Z, łuczysko wzdłuż X. Węzły: GripRight, GripLeft, BoltNock, Muzzle, ButtPlate,
## Bolt (siatka bełtu), StringDrawn i StringRest (cięciwa naciągnięta / zwolniona).

const MODEL_PATH := "res://assets/models/crossbow.glb"
const SAMPLE_RATE: int = 22050

## Wpis anim_map.json używany do czasu klipów kuszy (agent animacji). Puste nazwy klipów = brak klipu.
const FALLBACK_ANIM_ENTRY := {
	"model": "res://assets/models/crossbow.glb",
	"dual_wield": false,
	"two_handed": true,
	"grips": ["GripRight", "GripLeft"],
	"ranged": true,
	"idle_clip": "TwoHand_Idle",
	"aim_clip": "",
	"fire_clip": "",
	"reload_clip": "",
	"tpp_idle_clip": "TwoHand_Idle_TPP",
	"tpp_aim_clip": "",
}

static var _sounds: Dictionary = {}
static var _placeholder_bolt_mesh: Mesh = null


## Wpis animacji broni z anim_map.json albo wpis zastępczy (kusza przed dostarczeniem klipów).
static func anim_entry(anim_map: Dictionary, weapon_id: StringName) -> Dictionary:
	var weapons: Dictionary = anim_map.get("weapons", {})
	if weapons.has(String(weapon_id)):
		return weapons[String(weapon_id)]
	return FALLBACK_ANIM_ENTRY


## Losowe odchylenie kierunku w stożku o połowie kąta spread_deg (równomiernie po kole).
static func apply_spread(dir: Vector3, spread_deg: float, rng: RandomNumberGenerator) -> Vector3:
	var d := dir.normalized() if dir.length_squared() > 1e-8 else Vector3.FORWARD
	if spread_deg <= 0.0:
		return d
	var side := d.cross(Vector3.UP)
	if side.length_squared() < 1e-6:
		side = d.cross(Vector3.RIGHT)
	side = side.normalized()
	var up := side.cross(d).normalized()
	var ang := deg_to_rad(spread_deg) * sqrt(rng.randf())
	var phi := rng.randf() * TAU
	return (d * cos(ang) + (side * cos(phi) + up * sin(phi)) * sin(ang)).normalized()


## Wektor od origin, w którego stronę trzeba wystrzelić z prędkością speed, żeby tor z opadem gravity
## przeszedł przez punkt target (płaski tor, 3 iteracje czasu lotu).
static func ballistic_offset(origin: Vector3, target: Vector3, speed: float, gravity: float) -> Vector3:
	var aim := target
	for _i in 3:
		var t := origin.distance_to(aim) / maxf(speed, 1.0)
		aim = target + Vector3.UP * (0.5 * gravity * t * t)
	return aim - origin


# --- model zastępczy ---------------------------------------------------------------------------

## Kusza z prostych brył (gdy brak crossbow.glb) z tymi samymi nazwami węzłów co model docelowy.
static func build_placeholder_model() -> Node3D:
	var root := Node3D.new()
	root.name = "CrossbowPlaceholder"
	var wood := _mat(Color(0.2, 0.13, 0.08), 0.0, 0.8)
	var steel := _mat(Color(0.3, 0.31, 0.33), 0.85, 0.45)
	var cord := _mat(Color(0.1, 0.085, 0.07), 0.0, 0.9)
	_box(root, "Tiller", Vector3(0.045, 0.78, 0.055), Vector3(0.0, 0.085, 0.0), wood)
	_box(root, "Prod", Vector3(0.68, 0.032, 0.022), Vector3(0.0, 0.43, -0.012), steel)
	_box(root, "Trigger", Vector3(0.012, 0.11, 0.02), Vector3(0.0, -0.02, 0.05), steel)
	var tip_l := Vector3(-0.34, 0.43, -0.012)
	var tip_r := Vector3(0.34, 0.43, -0.012)
	var nut := Vector3(0.0, 0.05, -0.035)
	_lines(root, "StringDrawn", [tip_l, nut, nut, tip_r], cord)
	_lines(root, "StringRest", [tip_l, tip_r], cord)
	var bolt := MeshInstance3D.new()
	bolt.name = "Bolt"
	bolt.mesh = placeholder_bolt_mesh()
	bolt.position = Vector3(0.0, 0.05 + 0.18, -0.035)
	root.add_child(bolt)
	_marker(root, "GripRight", Vector3.ZERO)
	_marker(root, "GripLeft", Vector3(0.0, 0.22, 0.03))
	_marker(root, "BoltNock", nut)
	_marker(root, "Muzzle", Vector3(0.0, 0.45, -0.035))
	_marker(root, "ButtPlate", Vector3(0.0, -0.305, 0.0))
	return root


## Bełt zastępczy: drzewce wzdłuż +Y (grot w +Y), środek w (0,0,0), długość 0,36 m.
static func placeholder_bolt_mesh() -> Mesh:
	if _placeholder_bolt_mesh == null:
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.004
		cyl.bottom_radius = 0.006
		cyl.height = 0.36
		cyl.radial_segments = 6
		cyl.rings = 1
		cyl.material = _mat(Color(0.32, 0.24, 0.15), 0.0, 0.75)
		_placeholder_bolt_mesh = cyl
	return _placeholder_bolt_mesh


static func _mat(color: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.metallic = metallic
	m.roughness = roughness
	return m


static func _box(parent: Node3D, node_name: String, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = mat
	mi.mesh = bm
	mi.position = pos
	parent.add_child(mi)
	return mi


static func _lines(parent: Node3D, node_name: String, points: Array[Vector3], mat: Material) -> MeshInstance3D:
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES, mat)
	for p in points:
		im.surface_add_vertex(p)
	im.surface_end()
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = im
	parent.add_child(mi)
	return mi


static func _marker(parent: Node3D, node_name: String, pos: Vector3) -> void:
	var m := Marker3D.new()
	m.name = node_name
	m.position = pos
	parent.add_child(m)


# --- siatka bełtu dla pocisków -------------------------------------------------------------------

## Siatka bełtu z modelu kuszy (węzeł Bolt) ustawiona tak, że grot wskazuje -Z, a środek leży w (0,0,0).
## Zwraca {"mesh", "xform" (dla MeshInstance3D pocisku), "half_length"}. Bez modelu: bełt zastępczy.
static func bolt_visual_from_model(model: Node3D) -> Dictionary:
	var mesh: Mesh = null
	var rel := Transform3D.IDENTITY
	var fwd := Vector3.UP
	if model != null:
		var bolt := model.find_child("Bolt", true, false)
		var mi := bolt as MeshInstance3D
		if mi == null and bolt != null:
			mi = _first_mesh(bolt)
		if mi != null and mi.mesh != null:
			mesh = mi.mesh
			rel = _relative_transform(mi, model)
			var nock := model.find_child("BoltNock", true, false) as Node3D
			var muzzle := model.find_child("Muzzle", true, false) as Node3D
			if nock != null and muzzle != null:
				var d := _relative_transform(muzzle, model).origin - _relative_transform(nock, model).origin
				if d.length_squared() > 1e-6:
					fwd = d.normalized()
	if mesh == null:
		mesh = placeholder_bolt_mesh()
		rel = Transform3D.IDENTITY
		fwd = Vector3.UP
	var aabb := mesh.get_aabb()
	var lo := INF
	var hi := -INF
	var center := Vector3.ZERO
	for i in 8:
		var c := rel * aabb.get_endpoint(i)
		center += c
		var proj := c.dot(fwd)
		lo = minf(lo, proj)
		hi = maxf(hi, proj)
	center /= 8.0
	var to_proj := Basis(Vector3.UP, PI) if fwd.dot(Vector3.FORWARD) < -0.9999 else Basis(Quaternion(fwd, Vector3.FORWARD))
	var xform := Transform3D(to_proj, -(to_proj * center)) * rel
	return {"mesh": mesh, "xform": xform, "half_length": maxf((hi - lo) * 0.5, 0.05)}


static func _first_mesh(n: Node) -> MeshInstance3D:
	for c in n.get_children():
		if c is MeshInstance3D and (c as MeshInstance3D).mesh != null:
			return c as MeshInstance3D
		var deeper := _first_mesh(c)
		if deeper != null:
			return deeper
	return null


## Transformacja węzła w układzie przodka (bez drzewa sceny, po samych transform).
static func _relative_transform(node: Node3D, ancestor: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != ancestor:
		if n is Node3D:
			t = (n as Node3D).transform * t
		n = n.get_parent()
	return t


# --- dźwięki (syntetyczne placeholdery, jak WorldSFX) --------------------------------------------

## Naciąganie z nagrań CC0 (assets/audio/LICENCJE.md): zatrzask cięciwy w 1,307 s, bełt w rowku w 1,868 s, czyli w chwilach
## reload_events z data/anim_map.json przy reload_sec 2,2. Synteza (ton 68–110 Hz drgający 9 razy na sekundę) brzmiała jak żaba.
const RELOAD_SOUND := "res://assets/audio/crossbow/crossbow_reload.wav"


## Dźwięk kuszy: &"shot", &"reload", &"impact" (świat), &"impact_body" (postać).
static func sound(kind: StringName) -> AudioStreamWAV:
	if _sounds.is_empty():
		_sounds[&"shot"] = _to_wav(_synth_shot())
		_sounds[&"reload"] = load(RELOAD_SOUND) as AudioStreamWAV
		_sounds[&"impact"] = _to_wav(_synth_impact(false))
		_sounds[&"impact_body"] = _to_wav(_synth_impact(true))
	return _sounds.get(kind) as AudioStreamWAV


static func _to_wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for i in samples.size():
		bytes.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	wav.data = bytes
	return wav


## Zwolnienie cięciwy: trzask spustu, głuche uderzenie łoża i drgająca cięciwa.
static func _synth_shot() -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7311
	var n := int(0.34 * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var phase := 0.0
	var lp := 0.0
	for i in n:
		var t := float(i) / SAMPLE_RATE
		lp += (rng.randf_range(-1.0, 1.0) - lp) * 0.35
		var click := lp * exp(-t * 700.0)
		var thump := sin(TAU * 82.0 * t) * exp(-t * 24.0)
		phase += TAU * (116.0 + 38.0 * exp(-t * 16.0)) / SAMPLE_RATE
		var twang := (sin(phase) + 0.42 * sin(2.0 * phase) + 0.18 * sin(3.0 * phase)) * exp(-t * 8.5) * 0.5
		var knock := sin(TAU * 430.0 * t) * exp(-t * 55.0) * 0.3
		out[i] = tanh((0.9 * click + 0.75 * thump + twang + knock) * 1.3) * 0.85
	return out


## Wbicie bełtu: w świat (drewno, ziemia, kamień) albo stłumione w postać.
static func _synth_impact(body: bool) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7333 if body else 7349
	var n := int(0.22 * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	var k := 0.18 if body else 0.45
	var f := 72.0 if body else 125.0
	var decay := 38.0 if body else 60.0
	for i in n:
		var t := float(i) / SAMPLE_RATE
		lp += (rng.randf_range(-1.0, 1.0) - lp) * k
		var s := lp * exp(-t * decay) * 0.9 + sin(TAU * f * t) * exp(-t * 30.0) * 0.7
		if not body:
			s += sin(TAU * 1650.0 * t) * exp(-t * 180.0) * 0.25
		out[i] = tanh(s * 1.2) * 0.8
	return out
