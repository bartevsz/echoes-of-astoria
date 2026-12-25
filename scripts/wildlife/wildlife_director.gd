class_name WildlifeDirector
extends Node3D

## Reżyser dzikich zwierząt na całej wyspie (wzorowany na EnemyDirector):
## - plan rozmieszczenia wg biomów i preferencji gatunków z data/wildlife.json (biomes, biome_weights,
##   min/max_height, max_slope, pack_size, spawn_weight): wilki w watahach w lesie, jelenie w stadach na
##   skrajach lasu i łąkach, kozy na skałach i stokach, niedźwiedź i ryś samotnie; z dala od wody,
##   osad, POI i startu gracza (plan_spawns — czysta logika na TerrainData, testowalna bez sceny);
## - mapa biomów: gęstość prawdziwych drzew WorldDressing (las, skraj lasu) + mapa kontrolna Terrain3D
##   (trawa, skała); bez drzew — tekstury lasu z mapy kontrolnej;
## - pula instancji na gatunek, aktywacja najbliższych w activate_radius (limit max_active i budżet na
##   takt), zwolnienie poza despawn_radius, odradzanie po respawn_sec z dala od gracza, sprzątanie ciał
##   (corpse_sec, po oskórowaniu harvested_corpse_sec);
## - sąsiedzi zwierząt z siatki przestrzennej co neighbor_interval, rozpychanie, uśpienie dalekich,
##   LOD animacji, wspólna siatka nawigacji z przeciwnikami AI (EnemyNavBaker);
## - hałas: bełty (BoltProjectiles.impact), strzały i ciosy gracza płoszą zwierzęta w promieniu;
## - łowy: klawisz F (akcja interact) oskórowuje martwe zwierzę przed graczem, licznik trofeów i
##   podpowiedź dla HUD (sygnały). Podnoszenie broni ze stojaka ma pierwszeństwo.
## Wartości liczbowe: data/wildlife.json, TODO(blocker: B26).

signal trophy_collected(species_id: StringName, loot_name: String, species_count: int, total: int)
signal harvest_prompt_changed(text: String)
signal animal_killed(species_id: StringName, by_player: bool)

const ROCK_TEX := [2, 5, 6, 11, 12]
const GRASS_TEX := [0, 4, 9]
const FOREST_TEX := [1, 9]
const CONTROL_PATH := "res://data/terrain/terra_incognita_control.r32"
## Splatmapa (kanał G = las) — ta sama, z której WorldDressing sadzi kępy drzew.
const SPLAT_PATH := "res://data/terrain/terra_incognita_splat.png"
## Komórka jest lasem, gdy średni kanał G splatmapy przekracza ten próg (WorldDressing: drzewa od ok. 0,38–0,72).
const FOREST_SPLAT_MIN: float = 0.45
const ROCK_SLOPE_DEG: float = 30.0

@export var wildlife_enabled: bool = true
@export var plan_seed: int = 20261223
@export var show_stats: bool = true

var player: PlayerController = null
var terrain: TerraIncognitaTerrain = null
var tracked_camera: Camera3D = null
## Wysokość gruntu (x, z) -> y; domyślnie Terrain3D (data.get_height), potem TerrainData.
var height_fn: Callable = Callable()
## Zakazane miejsca dla mapy bez TerraIncognitaTerrain (WildlifeActor.blocked_fn); ustawiane przez WorldMapWildlife.
var blocked_fn: Callable = Callable()
## Siatka nawigacji (wspólna z EnemyDirector, gdy jest); null = ruch wprost.
var nav: EnemyNavBaker = null

var records: Array[Dictionary] = []
var active: Array[WildlifeActor] = []
var pools: Dictionary = {}  # StringName -> Array[WildlifeActor]
var trophies: Dictionary = {}  # StringName -> int
var trophy_log: Array[Dictionary] = []
var spawned_total: int = 0
## Nowe instancje (bez ponownego użycia z puli).
var created_total: int = 0
var rejected_spawns: int = 0
var kills_by_player: int = 0
var kills_by_predators: int = 0
var harvested_total: int = 0
var noise_events: Array[Dictionary] = []
var harvest_target: WildlifeActor = null
var harvest_prompt: String = ""

var _cfg: Dictionary = {}
var _clock: float = 0.0
var _tick: float = 0.0
var _neighbor_tick: float = 0.0
var _sep_tick: float = 0.0
var _prompt_tick: float = 0.0
var _bolts: Node = null
var _ui: CanvasLayer = null
var _stats_label: Label = null
# Mapa biomów: komórki biome_cell m z liczbą drzew; mapa kontrolna Terrain3D (ID tekstury bazowej).
var _tree_cells: PackedInt32Array = PackedInt32Array()
var _forest_cells: PackedFloat32Array = PackedFloat32Array()
var _cells_w: int = 0
var _cells_d: int = 0
var _cell: float = 16.0
var _has_trees: bool = false
var _ctrl: PackedByteArray = PackedByteArray()
var _ctrl_w: int = 0
var _ctrl_d: int = 0
var _data: TerrainData = null


func _notification(what: int) -> void:
	# Zwierzęta w puli są poza drzewem sceny — zwalniamy je razem z reżyserem.
	if what == NOTIFICATION_PREDELETE:
		for k in pools:
			for a: Variant in pools[k]:
				if is_instance_valid(a) and (a as Node).get_parent() == null:
					(a as Node).free()
		pools.clear()


func _ready() -> void:
	_cfg = WildlifeActor.director_cfg()
	if show_stats:
		_build_ui()


func cfg(key: String, fallback: float) -> float:
	if _cfg.is_empty():
		_cfg = WildlifeActor.director_cfg()
	return float(_cfg.get(key, fallback))


func noise_cfg(key: String, fallback: float) -> float:
	if _cfg.is_empty():
		_cfg = WildlifeActor.director_cfg()
	return float((_cfg.get("noise", {}) as Dictionary).get(key, fallback))


## Plan na terenie świata, gracz, hałas walki i klawisz F.
func build(terrain_node: TerraIncognitaTerrain, player_node: PlayerController) -> void:
	terrain = terrain_node
	player = player_node
	if not height_fn.is_valid():
		height_fn = ground_height
	if player != null:
		if not player.interact_requested.is_connected(_on_interact):
			player.interact_requested.connect(_on_interact)
		if not player.damage_taken.is_connected(_on_player_damaged):
			player.damage_taken.connect(_on_player_damaged)
		var wc := player.weapon_controller as MeleeWeaponController
		if wc != null:
			if not wc.projectile_fired.is_connected(_on_player_shot):
				wc.projectile_fired.connect(_on_player_shot)
			if not wc.weapon_hit_landed.is_connected(_on_player_weapon_hit):
				wc.weapon_hit_landed.connect(_on_player_weapon_hit)
	if terrain != null and terrain.data != null:
		var trees := PackedVector3Array()
		if terrain.dressing != null:
			trees = terrain.dressing.tree_positions()
		build_biome_map(terrain.data, trees)
		var avoid := settlement_points(terrain.data)
		var safe: Array[Vector3] = []
		if player != null:
			safe.append(player.global_position)
		records = plan_spawns(terrain.data, avoid, safe, plan_seed)


## Osady (lokacje) i POI — miejsca, przy których zwierzęta się nie pojawiają.
static func settlement_points(data: TerrainData) -> Array[Vector3]:
	var avoid: Array[Vector3] = []
	for loc in data.locations:
		avoid.append(data.location_world_position(loc))
	avoid.append_array(data.extra_avoid)
	return avoid


static func poi_points(data: TerrainData) -> Array[Vector3]:
	var out: Array[Vector3] = []
	for poi in data.poi_list:
		out.append(data.poi_world_position(poi))
	return out


func ground_height(x: float, z: float) -> float:
	if terrain != null:
		var t3d := terrain.terrain3d
		if t3d != null:
			var d: Object = t3d.get("data")
			if d != null:
				var h: float = d.call("get_height", Vector3(x, 0.0, z))
				if not is_nan(h):
					return h
		return terrain.get_height_at(x, z)
	return 0.0


# --- mapa biomów --------------------------------------------------------------------------------------

## Komórki lasu: kanał G splatmapy (mapa lasów, z której WorldDressing sadzi drzewa) oraz liczba
## prawdziwych drzew w komórce (las = co najmniej forest_min_trees, także górskie kępy iglaste).
## Pozycje drzew z MultiMesh są dostępne tylko z prawdziwym rendererem (w trybie headless same zera).
func build_biome_map(data: TerrainData, trees: PackedVector3Array) -> void:
	_data = data
	_cell = cfg("biome_cell", 16.0)
	_cells_w = int(ceil(data.world_size_x / _cell)) + 1
	_cells_d = int(ceil(data.world_size_z / _cell)) + 1
	_tree_cells = PackedInt32Array()
	_tree_cells.resize(_cells_w * _cells_d)
	_has_trees = false
	for t in trees:
		if t == Vector3.ZERO:
			continue
		var ci := _cell_index(t.x, t.z)
		if ci >= 0:
			_tree_cells[ci] += 1
			_has_trees = true
	_forest_cells = PackedFloat32Array()
	_forest_cells.resize(_cells_w * _cells_d)
	var splat := _load_splat(String(data.meta.get("splatmap", SPLAT_PATH)))
	if splat != null:
		var o := _cell * 0.3
		for cz in _cells_d:
			for cx in _cells_w:
				var x := -data.world_size_x * 0.5 + (cx + 0.5) * _cell
				var z := -data.world_size_z * 0.5 + (cz + 0.5) * _cell
				var g := 0.0
				for off: Vector2 in [Vector2.ZERO, Vector2(o, o), Vector2(-o, o), Vector2(o, -o), Vector2(-o, -o)]:
					g += _image_at(splat, data, x + off.x, z + off.y).g
				_forest_cells[cz * _cells_w + cx] = g / 5.0
	_ctrl = FileAccess.get_file_as_bytes(String(data.meta.get("controlmap", CONTROL_PATH)))
	_ctrl_w = data.width
	_ctrl_d = data.depth
	if _ctrl.size() != _ctrl_w * _ctrl_d * 4:
		_ctrl = PackedByteArray()


func _cell_index(x: float, z: float) -> int:
	if _data == null:
		return -1
	var cx := int(floor((x + _data.world_size_x * 0.5) / _cell))
	var cz := int(floor((z + _data.world_size_z * 0.5) / _cell))
	if cx < 0 or cz < 0 or cx >= _cells_w or cz >= _cells_d:
		return -1
	return cz * _cells_w + cx


static func _load_splat(splat_path: String = SPLAT_PATH) -> Image:
	var img: Image = null
	if ResourceLoader.exists(splat_path):
		var tex := load(splat_path) as Texture2D
		if tex != null:
			img = tex.get_image()
	if img == null:
		# Renderer testowy (headless) nie oddaje obrazu tekstury — plik źródłowy projektu.
		img = Image.load_from_file(ProjectSettings.globalize_path(splat_path))
	if img != null and img.is_compressed():
		img.decompress()
	return img


static func _image_at(img: Image, data: TerrainData, x: float, z: float) -> Color:
	var u := clampf(x / data.world_size_x + 0.5, 0.0, 1.0)
	var v := clampf(z / data.world_size_z + 0.5, 0.0, 1.0)
	return img.get_pixel(int(u * float(img.get_width() - 1)), int(v * float(img.get_height() - 1)))


func forest_density_at(x: float, z: float) -> float:
	var ci := _cell_index(x, z)
	return _forest_cells[ci] if ci >= 0 and ci < _forest_cells.size() else 0.0


func is_forest_cell(x: float, z: float) -> bool:
	if forest_density_at(x, z) >= FOREST_SPLAT_MIN:
		return true
	if _has_trees and trees_at(x, z) >= int(cfg("forest_min_trees", 3)):
		return true
	return _forest_cells.is_empty() and not _has_trees and FOREST_TEX.has(texture_at(x, z))


func trees_at(x: float, z: float) -> int:
	var ci := _cell_index(x, z)
	return _tree_cells[ci] if ci >= 0 and ci < _tree_cells.size() else 0


## ID tekstury bazowej Terrain3D pod punktem (format bitowy jak w WorldSFX.detect_surface_static); -1 = brak.
func texture_at(x: float, z: float) -> int:
	if _ctrl.is_empty() or _data == null:
		return -1
	var p := _data.world_to_px(x, z)
	var ix := clampi(int(round(p.x)), 0, _ctrl_w - 1)
	var iz := clampi(int(round(p.y)), 0, _ctrl_d - 1)
	return (int(_ctrl[(iz * _ctrl_w + ix) * 4 + 3]) >> 3) & 0x1F


func slope_deg(data: TerrainData, x: float, z: float) -> float:
	var e := 2.0
	var dx := data.height_at_world(x + e, z) - data.height_at_world(x - e, z)
	var dz := data.height_at_world(x, z + e) - data.height_at_world(x, z - e)
	return rad_to_deg(atan(Vector2(dx, dz).length() / (2.0 * e)))


## Biom: forest (gęsty las), forest_edge (łąka przy lesie), grass (łąki, ścieżki, mech), rock (skały,
## stoki ponad 30°), none (piasek, otoczaki, torf, bruk — bez zwierząt).
func biome_at(data: TerrainData, x: float, z: float) -> StringName:
	var tex := texture_at(x, z)
	var forest := is_forest_cell(x, z)
	if tex in ROCK_TEX or slope_deg(data, x, z) > ROCK_SLOPE_DEG:
		return &"rock" if not forest else &"forest"
	if forest:
		return &"forest"
	if tex in GRASS_TEX or tex == 1 or tex < 0:
		if _near_forest(x, z):
			return &"forest_edge"
		return &"grass"
	return &"none"


func _near_forest(x: float, z: float) -> bool:
	for dz in [-1, 0, 1]:
		for dx in [-1, 0, 1]:
			if dx == 0 and dz == 0:
				continue
			if is_forest_cell(x + dx * _cell, z + dz * _cell):
				return true
	return false


# --- plan rozmieszczenia ------------------------------------------------------------------------------

## Plan stad/watah/samotników na całej mapie wg biomów i preferencji gatunków.
## avoid: osady (settlement_clear_radius), safe: start gracza (safe_spawn_radius); POI z danych terenu.
func plan_spawns(data: TerrainData, avoid: Array[Vector3], safe: Array[Vector3], seed_value: int) -> Array[Dictionary]:
	if _data != data or _ctrl.is_empty():
		if _tree_cells.is_empty() or _data != data:
			build_biome_map(data, PackedVector3Array())
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var total := int(cfg("total", 190))
	var pack_spacing := cfg("pack_spacing", 34.0)
	var member_spacing := cfg("member_spacing", 3.2)
	var clear_r := cfg("settlement_clear_radius", 35.0)
	var poi_r := cfg("poi_clear_radius", 22.0)
	var safe_r := cfg("safe_spawn_radius", 45.0)
	var pois := poi_points(data)
	var species := WildlifeActor.species_dict()
	var weight_sum := 0.0
	for k in species:
		weight_sum += float((species[k] as Dictionary).get("spawn_weight", 1.0))
	# Kolejność: najpierw rzadkie gatunki (niedźwiedź, ryś), żeby dostały swoje miejsca.
	var order: Array = species.keys()
	order.sort_custom(func(a: Variant, b: Variant) -> bool:
		return float((species[a] as Dictionary).get("spawn_weight", 1.0)) < float((species[b] as Dictionary).get("spawn_weight", 1.0)))
	var out: Array[Dictionary] = []
	var centers: Array[Vector2] = []  # środki stad wszystkich gatunków
	var pack_no := 0
	for sp_key: Variant in order:
		var sp: Dictionary = species[sp_key]
		var sp_id := StringName(String(sp_key))
		var want := int(round(total * float(sp.get("spawn_weight", 1.0)) / maxf(weight_sum, 1.0)))
		var placed_n := 0
		var pr: Array = sp.get("pack_size", [1, 1])
		var tries := 0
		var own_centers: Array[Vector2] = []  # ten sam gatunek: pełny odstęp, inne gatunki mogą być bliżej
		while placed_n < want and tries < want * 400:
			tries += 1
			var w := data.px_to_world(Vector2(rng.randf_range(4.0, data.width - 5.0), rng.randf_range(4.0, data.depth - 5.0)))
			var score := habitat_score(data, sp, w.x, w.y)
			if score <= 0.0 or rng.randf() > score:
				continue
			if EnemyDirector._near_any(w, own_centers, pack_spacing) or EnemyDirector._near_any(w, centers, pack_spacing * 0.45):
				continue
			if EnemyDirector._near_any3(w, avoid, clear_r):
				continue
			if EnemyDirector._near_any3(w, pois, poi_r) or EnemyDirector._near_any3(w, safe, safe_r):
				continue
			var members := mini(rng.randi_range(int(pr[0]), int(pr[1])), want - placed_n)
			var spots: Array[Vector2] = []
			var attempts := 0
			while spots.size() < members and attempts < members * 16:
				attempts += 1
				var ang := rng.randf() * TAU
				var rad := 0.0 if spots.is_empty() else rng.randf_range(member_spacing, member_spacing * 2.4)
				var m := w + Vector2(cos(ang), sin(ang)) * rad
				if habitat_score(data, sp, m.x, m.y) <= 0.0 or EnemyDirector._near_any(m, spots, member_spacing):
					continue
				if EnemyDirector._near_any3(m, avoid, clear_r) or EnemyDirector._near_any3(m, safe, safe_r) or EnemyDirector._near_any3(m, pois, poi_r):
					continue
				spots.append(m)
			if spots.is_empty():
				continue
			centers.append(w)
			own_centers.append(w)
			var yaw := rng.randf() * TAU
			for m in spots:
				out.append({
					"species": sp_id,
					"pos": Vector3(m.x, data.height_at_world(m.x, m.y), m.y),
					"yaw": yaw + rng.randf_range(-0.8, 0.8),
					"seed": rng.randi(),
					"pack": pack_no,
					"biome": biome_at(data, m.x, m.y),
					"state": &"dormant",
					"respawn_at": 0.0,
					"node": null,
				})
				placed_n += 1
			pack_no += 1
	return out


## Przydatność miejsca dla gatunku 0..1 (waga biomu; 0 = nie nadaje się).
func habitat_score(data: TerrainData, sp: Dictionary, x: float, z: float) -> float:
	if not spot_ok(data, sp, x, z):
		return 0.0
	var biome := biome_at(data, x, z)
	var weights: Dictionary = sp.get("biome_weights", {}) as Dictionary
	if weights.has(String(biome)):
		return float(weights[String(biome)])
	var list: Array = sp.get("biomes", [])
	return 1.0 if list.has(String(biome)) else 0.0


## Ląd w przedziale wysokości gatunku, z dala od wody, niezbyt stromo (różnica wysokości w promieniu 1,5 m).
func spot_ok(data: TerrainData, sp: Dictionary, x: float, z: float) -> bool:
	var h := data.height_at_world(x, z)
	if h < float(sp.get("min_height", 1.0)) or h > float(sp.get("max_height", 140.0)):
		return false
	if h < WildlifeActor.WATER_GROUND_Y + 0.5:
		return false
	var wr := cfg("water_clear_radius", 6.0)
	for off: Vector2 in [Vector2(wr, 0.0), Vector2(-wr, 0.0), Vector2(0.0, wr), Vector2(0.0, -wr)]:
		if data.height_at_world(x + off.x, z + off.y) < WildlifeActor.WATER_GROUND_Y + 0.2:
			return false
	var max_step := tan(deg_to_rad(float(sp.get("max_slope", 35.0)) * 0.85)) * 1.5
	for off: Vector2 in [Vector2(1.5, 0.0), Vector2(-1.5, 0.0), Vector2(0.0, 1.5), Vector2(0.0, -1.5)]:
		if absf(data.height_at_world(x + off.x, z + off.y) - h) > max_step:
			return false
	return true


func species_counts() -> Dictionary:
	var out := {}
	for r in records:
		out[r["species"]] = int(out.get(r["species"], 0)) + 1
	return out


# --- pętla --------------------------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_clock += delta
	if player == null or not is_instance_valid(player):
		return
	_prune_invalid()
	_sep_tick -= delta
	if _sep_tick <= 0.0:
		_sep_tick = 0.1
		_update_separation()
	_neighbor_tick -= delta
	if _neighbor_tick <= 0.0:
		_neighbor_tick = cfg("neighbor_interval", 0.5)
		update_neighbors()
	_tick -= delta
	if _tick <= 0.0:
		_tick = 0.25
		_connect_bolts()
		_manage_population()
		_update_lod()
		if nav != null and wildlife_enabled and not active.is_empty():
			nav.update_center(player.global_position)
		var rid := nav.map_rid() if nav != null and nav.bake_count > 0 else RID()
		for a in active:
			a.nav_map = rid
		_prune_noise()
	_prompt_tick -= delta
	if _prompt_tick <= 0.0:
		_prompt_tick = 0.1
		_update_harvest_prompt()
	_update_ui()


## Zwierzę usunięte z zewnątrz (queue_free) znika z listy aktywnych i z list sąsiadów.
func _prune_invalid() -> void:
	for i in range(active.size() - 1, -1, -1):
		var a := active[i]
		if not is_instance_valid(a) or a.is_queued_for_deletion() or not a.is_inside_tree():
			active.remove_at(i)
			for o in active:
				if is_instance_valid(o):
					for j in range(o.nearby_actors.size() - 1, -1, -1):
						if not is_instance_valid(o.nearby_actors[j]) or o.nearby_actors[j] == a:
							o.nearby_actors.remove_at(j)
					if not is_instance_valid(o.target_node) or o.target_node == a:
						o.target_node = null
			if a == harvest_target or not is_instance_valid(harvest_target):
				harvest_target = null


func _manage_population() -> void:
	var ppos := player.global_position
	var act_r := cfg("activate_radius", 105.0)
	var despawn_r := cfg("despawn_radius", 145.0)
	for i in range(active.size() - 1, -1, -1):
		var a := active[i]
		var rec: Dictionary = records[a.spawn_record] if a.spawn_record >= 0 and a.spawn_record < records.size() else {}
		if a.is_dead:
			var limit := cfg("harvested_corpse_sec", 10.0) if a.is_harvested else cfg("corpse_sec", 60.0)
			var t := a.harvested_time if a.is_harvested else a.corpse_time
			if t >= limit or _flat_dist(a.global_position, ppos) > despawn_r:
				_release(a)
				if not rec.is_empty():
					rec["state"] = &"dead"
					rec["respawn_at"] = _clock + cfg("respawn_sec", 120.0)
			continue
		var d := _flat_dist(a.global_position, ppos)
		if not wildlife_enabled or (d > despawn_r and (not a.is_engaged() or d > despawn_r * 1.3)):
			if not rec.is_empty():
				# Zwierzę zostaje tam, dokąd doszło (ucieczka, wędrówka).
				rec["pos"] = a.global_position
			_release(a)
			if not rec.is_empty():
				rec["state"] = &"dormant"
	if not wildlife_enabled:
		return
	var budget := int(cfg("spawns_per_tick", 2))
	var max_active := int(cfg("max_active", 28))
	if active.size() >= max_active:
		return
	var candidates: Array[int] = []
	var respawn_min := cfg("respawn_min_distance", 80.0)
	for idx in records.size():
		var rec: Dictionary = records[idx]
		if rec["state"] == &"dead":
			if _clock >= float(rec["respawn_at"]) and _flat_dist(rec["pos"], ppos) > respawn_min:
				rec["state"] = &"dormant"
			continue
		if rec["state"] == &"dormant" and _flat_dist(rec["pos"], ppos) <= act_r:
			candidates.append(idx)
	candidates.sort_custom(func(a: int, b: int) -> bool:
		return _flat_dist(records[a]["pos"], ppos) < _flat_dist(records[b]["pos"], ppos))
	for idx in candidates:
		if budget <= 0 or active.size() >= max_active:
			break
		budget -= 1
		if spawn_record(idx) == null:
			records[idx]["state"] = &"invalid"
			rejected_spawns += 1


## Aktywuje rekord na gruncie (promień w dół musi trafić teren, ciało nie może nachodzić na geometrię).
func spawn_record(idx: int) -> WildlifeActor:
	var rec: Dictionary = records[idx]
	var base: Vector3 = rec["pos"]
	var sp := WildlifeActor.species_config(rec["species"])
	var r := float((sp.get("body", {}) as Dictionary).get("length", 1.2)) * 0.5
	for off: Vector3 in [Vector3.ZERO, Vector3(2.5, 0.0, 0.0), Vector3(-2.5, 0.0, 0.0), Vector3(0.0, 0.0, 2.5), Vector3(0.0, 0.0, -2.5)]:
		var p := base + off
		var ground := find_spawn_ground(p, r)
		if is_nan(ground):
			continue
		var a := spawn_at(rec["species"], Vector3(p.x, ground + 0.05, p.z), float(rec["yaw"]), int(rec["seed"]), int(rec["pack"]))
		a.spawn_record = idx
		rec["state"] = &"active"
		rec["node"] = a
		return a
	return null


## Wysokość gruntu albo NAN: promień w dół musi trafić grunt przy wysokości terenu (±0,6 m, normalna
## w górę — nie dach ani skała), a sfera ciała zwierzęcia nie może nachodzić na nic poza gruntem.
func find_spawn_ground(p: Vector3, body_r: float) -> float:
	var expected := float(height_fn.call(p.x, p.z)) if height_fn.is_valid() else p.y
	if not is_inside_tree():
		return expected
	var space := get_world_3d().direct_space_state
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(p.x, expected + 30.0, p.z), Vector3(p.x, expected - 30.0, p.z), 1))
	var ground := expected
	var ground_rid := RID()
	if not hit.is_empty():
		var hy := (hit["position"] as Vector3).y
		if absf(hy - expected) > 0.6 or (hit["normal"] as Vector3).y < 0.6:
			return NAN
		ground = hy
		ground_rid = hit["rid"]
	var shape := SphereShape3D.new()
	shape.radius = clampf(body_r, 0.3, 1.0)
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.collision_mask = 1 | 4
	q.transform = Transform3D(Basis.IDENTITY, Vector3(p.x, ground + shape.radius + 0.25, p.z))
	if ground_rid.is_valid():
		q.exclude = [ground_rid]
	for res in space.intersect_shape(q, 8):
		if not _is_terrain_collider(res.get("collider")):
			return NAN
	return ground


func _is_terrain_collider(c: Variant) -> bool:
	if c == null:
		return false
	if terrain != null and (c == terrain.terrain3d or c == terrain.body):
		return true
	return c is Object and (c as Object).get_class() == "Terrain3D"


## Ustawia zwierzę (z puli gatunku albo nowe) — także do testów.
func spawn_at(sp_id: StringName, pos: Vector3, yaw: float, seed_value: int = 1, pack: int = -1) -> WildlifeActor:
	var pool: Array = pools.get(sp_id, [])
	var a: WildlifeActor = pool.pop_back() if not pool.is_empty() else null
	if a == null:
		a = WildlifeActor.new()
		a.name = "%s_%d" % [String(sp_id), a.enemy_id]
		a.species_id = sp_id
		created_total += 1
	if a.get_parent() == null:
		add_child(a)
	a.director = self
	a.player_ref = player
	a.ground_height_fn = height_fn if terrain != null or blocked_fn.is_valid() else Callable()
	a.blocked_fn = blocked_fn
	a.pack_id = pack
	a.reset_for_spawn(pos, yaw, seed_value)
	a.nav_map = nav.map_rid() if nav != null and nav.bake_count > 0 else RID()
	a.set_physics_process(true)
	a.visible = true
	if not a.died.is_connected(_on_animal_died):
		a.died.connect(_on_animal_died)
	active.append(a)
	spawned_total += 1
	return a


func _release(a: WildlifeActor) -> void:
	active.erase(a)
	_forget(a)
	if a.spawn_record >= 0 and a.spawn_record < records.size():
		records[a.spawn_record]["node"] = null
	a.spawn_record = -1
	a.release_stuck_projectiles()
	a.nearby_actors.clear()
	a.target_node = null
	a.feast_target = null
	if harvest_target == a:
		harvest_target = null
	if a.get_parent() == self:
		remove_child(a)
	var pool: Array = pools.get(a.species_id, [])
	pool.append(a)
	pools[a.species_id] = pool


## Usuwa odwołania do zwalnianego zwierzęcia (poza drzewem nie ma pozycji w świecie).
func _forget(a: WildlifeActor) -> void:
	for o in active:
		o.nearby_actors.erase(a)
		if o.target_node == a:
			o.target_node = null
		if o.feast_target == a:
			o.feast_target = null


func pool_size() -> int:
	var n := 0
	for k in pools:
		n += (pools[k] as Array).size()
	return n


func _on_animal_died(sp_id: StringName, a: WildlifeActor) -> void:
	if a.killed_by_player:
		kills_by_player += 1
	else:
		kills_by_predators += 1
	animal_killed.emit(sp_id, a.killed_by_player)


## Sąsiedzi z siatki przestrzennej (komórka = neighbor_radius): 3 × 3 komórki zamiast wszystkich par.
func update_neighbors() -> void:
	var r := cfg("neighbor_radius", 36.0)
	var grid := {}
	for a in active:
		var key := Vector2i(int(floor(a.global_position.x / r)), int(floor(a.global_position.z / r)))
		if not grid.has(key):
			grid[key] = []
		(grid[key] as Array).append(a)
	var r2 := r * r
	for a in active:
		a.nearby_actors.clear()
		var c := Vector2i(int(floor(a.global_position.x / r)), int(floor(a.global_position.z / r)))
		for dz in [-1, 0, 1]:
			for dx in [-1, 0, 1]:
				var cell: Array = grid.get(c + Vector2i(dx, dz), [])
				for o: WildlifeActor in cell:
					if o != a and a.global_position.distance_squared_to(o.global_position) <= r2:
						a.nearby_actors.append(o)


## Rozpychanie żywych sąsiadów (bliżej niż suma promieni tułowia).
func _update_separation() -> void:
	for a in active:
		a.separation = Vector3.ZERO
	for a in active:
		if a.is_dead:
			continue
		for o in a.nearby_actors:
			if o.is_dead or o.get_instance_id() < a.get_instance_id():
				continue
			var d := a.global_position - o.global_position
			d.y = 0.0
			var min_d := (a.body_length + o.body_length) * 0.4
			var l := d.length()
			if l < min_d and l > 0.001:
				var push := d / l * (min_d - l) / min_d * 0.8
				a.separation += push
				o.separation -= push


## LOD: animacja rzadziej z dala od kamery; spokojne zwierzęta daleko od gracza nie liczą fizyki.
func _update_lod() -> void:
	var cam_pos := tracked_camera.global_position if tracked_camera != null and tracked_camera.is_inside_tree() else player.global_position
	var full := cfg("anim_full_distance", 35.0)
	var mid := cfg("anim_mid_distance", 70.0)
	var sleep_r := cfg("sleep_radius", 80.0)
	for a in active:
		var d := a.global_position.distance_to(cam_pos)
		a.set_anim_update_rate(0.0 if d < full else (20.0 if d < mid else 8.0))
		# Ciała zostają aktywne (liczą czas do sprzątnięcia), śpią tylko spokojne żywe zwierzęta.
		var asleep := not a.is_dead and a.is_peaceful() and a.body_speed() < 0.05 and _flat_dist(a.global_position, player.global_position) > sleep_r and a.is_on_floor()
		a.set_physics_process(not asleep)


func set_wildlife_enabled(on: bool) -> void:
	wildlife_enabled = on
	if not on:
		for a in active.duplicate():
			var rec: Dictionary = records[a.spawn_record] if a.spawn_record >= 0 and a.spawn_record < records.size() else {}
			_release(a)
			if not rec.is_empty():
				rec["state"] = &"dormant"


func count_in_state(s: int) -> int:
	var n := 0
	for a in active:
		if int(a.state) == s:
			n += 1
	return n


func hunting_count() -> int:
	var n := 0
	for a in active:
		if not a.is_dead and (a.state == WildlifeActor.State.CHASE or a.state == WildlifeActor.State.ATTACK) and a.chase_kind == WildlifeActor.ChaseKind.PREY:
			n += 1
	return n


# --- hałas ---------------------------------------------------------------------------------------------

## Zdarzenie hałasu (bełt, cios, strzał) w promieniu radius [m] — płoszy i alarmuje zwierzęta.
func report_noise(pos: Vector3, radius: float) -> void:
	noise_events.append({"pos": pos, "radius": radius, "t": _clock})
	if noise_events.size() > 32:
		noise_events.pop_front()


## Najbliższy słyszalny hałas (z ostatnich memory_sec) albo INF.
func noise_near(pos: Vector3, hearing: float) -> Vector3:
	var mem := noise_cfg("memory_sec", 1.2)
	var best := Vector3.INF
	var best_d := INF
	for e in noise_events:
		if _clock - float(e["t"]) > mem:
			continue
		var d := _flat_dist(pos, e["pos"])
		if d <= float(e["radius"]) * hearing and d < best_d:
			best_d = d
			best = e["pos"]
	return best


func _prune_noise() -> void:
	var mem := noise_cfg("memory_sec", 1.2)
	while not noise_events.is_empty() and _clock - float(noise_events[0]["t"]) > mem:
		noise_events.pop_front()


func _connect_bolts() -> void:
	if _bolts != null and is_instance_valid(_bolts):
		return
	_bolts = null
	if not is_inside_tree():
		return
	for n in get_tree().get_nodes_in_group(BoltProjectiles.GROUP):
		if n is BoltProjectiles and not n.is_queued_for_deletion():
			_bolts = n
			if not (n as BoltProjectiles).impact.is_connected(_on_bolt_impact):
				(n as BoltProjectiles).impact.connect(_on_bolt_impact)
			return


func _on_bolt_impact(pos: Vector3, _on_character: bool) -> void:
	report_noise(pos, noise_cfg("bolt_impact", 18.0))


func _on_player_shot(origin: Vector3, _dir: Vector3) -> void:
	report_noise(origin, noise_cfg("shot", 30.0))


func _on_player_weapon_hit(_damage: float, _heavy: bool) -> void:
	if player != null:
		report_noise(player.global_position, noise_cfg("weapon_hit", 24.0))


func _on_player_damaged(_amount: float) -> void:
	if player != null:
		report_noise(player.global_position, noise_cfg("weapon_hit", 24.0))


# --- łowy: oskórowanie klawiszem F i trofea -------------------------------------------------------------

## Martwe, nieoskórowane zwierzę przed graczem: w promieniu harvest_radius (+ pół długości ciała),
## najpierw to, na które patrzy kamera (stożek harvest_cone_deg), a gdy żadne — najbliższe.
func find_harvest_target() -> WildlifeActor:
	if player == null or not is_instance_valid(player) or player.is_dead:
		return null
	var eye := player.global_position + Vector3(0.0, 1.48, 0.0)
	var forward := -player.global_basis.z
	if player.fpp_camera != null and player.fpp_camera.camera != null and player.fpp_camera.camera.is_inside_tree():
		eye = player.fpp_camera.camera.global_position
		forward = -player.fpp_camera.camera.global_basis.z
	var radius := cfg("harvest_radius", 2.6)
	var cone := cos(deg_to_rad(cfg("harvest_cone_deg", 55.0)))
	var best: WildlifeActor = null
	var best_dot := cone
	var nearest: WildlifeActor = null
	var nearest_d := radius * 0.6
	for a in active:
		if not a.can_be_harvested() or not a.is_inside_tree():
			continue
		var c := a.get_hit_center()
		var d := _flat_dist(c, player.global_position)
		if d > radius + a.body_length * 0.5:
			continue
		if d < nearest_d:
			nearest_d = d
			nearest = a
		var to := c - eye
		if to.length_squared() < 0.0001:
			continue
		var dot := forward.dot(to.normalized())
		if dot > best_dot:
			best_dot = dot
			best = a
	return best if best != null else nearest


func _weapon_pickup_in_range() -> bool:
	var wc := player.weapon_controller as MeleeWeaponController if player != null else null
	return wc != null and wc.find_pickup_target() != null


func _on_interact() -> void:
	if player == null or player.is_dead or _weapon_pickup_in_range():
		return  # F podnosi broń ze stojaka (MeleeWeaponController) — pierwszeństwo
	var a := find_harvest_target()
	if a != null:
		harvest(a)


## Oskórowanie: trofeum do dziennika łowów (licznik na gatunek) i sygnał dla HUD.
func harvest(a: WildlifeActor) -> Dictionary:
	var res := a.harvest()
	if bool(res.get("ok", false)):
		var sp := a.species_id
		trophies[sp] = int(trophies.get(sp, 0)) + 1
		harvested_total += 1
		trophy_log.append({"species": sp, "name": a.species_name_pl, "loot": a.loot_name, "time": _clock})
		trophy_collected.emit(sp, a.loot_name, int(trophies[sp]), harvested_total)
		_prompt_tick = 0.0
	return res


func trophy_total() -> int:
	return harvested_total


func _update_harvest_prompt() -> void:
	var t: WildlifeActor = null
	if not _weapon_pickup_in_range():
		t = find_harvest_target()
	harvest_target = t
	var text := ("F — oskóruj: %s" % t.species_name_pl) if t != null else ""
	if text != harvest_prompt:
		harvest_prompt = text
		harvest_prompt_changed.emit(text)


# --- interfejs (statystyki) -----------------------------------------------------------------------------

func _build_ui() -> void:
	_ui = CanvasLayer.new()
	_ui.layer = 6
	add_child(_ui)
	_stats_label = Label.new()
	_stats_label.anchor_left = 1.0
	_stats_label.anchor_right = 1.0
	_stats_label.offset_left = -520.0
	_stats_label.offset_right = -16.0
	_stats_label.offset_top = 176.0
	_stats_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_stats_label.add_theme_font_size_override("font_size", 11)
	_stats_label.add_theme_color_override("font_color", Color(0.82, 0.9, 0.74))
	_stats_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	_stats_label.add_theme_constant_override("outline_size", 4)
	_ui.add_child(_stats_label)


func _update_ui() -> void:
	if _stats_label == null:
		return
	_stats_label.text = "Zwierzęta: aktywne %d/%d · polują %d · uciekają %d\nupolowane %d · trofea %d · na mapie %d" % [
		active.size(), int(cfg("max_active", 28)), hunting_count(), count_in_state(WildlifeActor.State.FLEE),
		kills_by_player, harvested_total, records.size(),
	]


static func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
