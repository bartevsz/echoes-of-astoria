class_name EnemyDirector
extends Node3D

## Reżyser przeciwników AI na całej mapie:
## - rozmieszcza stada (2–6) w losowych miejscach lądu: z odstępami, poza wodą, stromiznami,
##   osadami i okolicą startu gracza (plan_spawns);
## - aktywuje przeciwników w promieniu wokół gracza z puli gotowych instancji i chowa dalekich,
##   więc „cała mapa” kosztuje tylko tyle, ilu wrogów jest blisko (max_active);
## - sprawdza przy aktywacji grunt promieniem i kolizje kapsułą (nie w geometrii, nie pod terenem);
## - wypieka nawigację wokół gracza (EnemyNavBaker), rozpycha sąsiadów i ustawia LOD animacji;
## - presja: gdy w pościgu jest mniej niż pressure_min_engaged, najbliżsi aktywni ruszają na gracza;
## - polegli wracają po respawn_sec (z dala od gracza), gracz po śmierci odradza się na starcie.
## 22.12 (system zachowań): wezwania sojuszników po wykryciu (alert_allies), śmierć sojusznika budzi
## wściekłość lub strach u bliskich (on_ally_died), powitania stojących obok siebie (find_idle_ally),
## limit jednoczesnych natarć na cel (request_attack_slot: pozostali krążą), usypianie spokojnych
## (warta, patrol, powrót) z dala od gracza w postawie spoczynkowej.
## 23.12: świat z markerami (world_map, load_layout): rekordy z węzła Wrogowie (EnemySpawns) zamiast
## plan_spawns, szablony grup (EnemyGroup), bez odradzania, HP zachowane po oddaleniu, komplet wraca
## po śmierci gracza.

signal player_respawned()

const SCENE_PATH := "res://scenes/enemies/enemy_combatant.tscn"
const WEAPONS: Array[StringName] = [WeaponDatabase.DAGGER, WeaponDatabase.SWORD_1H, WeaponDatabase.SWORD_2H, WeaponDatabase.AXE, WeaponDatabase.CROSSBOW]
const PLAYER_RESPAWN_SEC: float = 3.5
const PREWARM: int = 16

@export var enemies_enabled: bool = true
@export var plan_seed: int = 20261222

var player: PlayerController = null
var terrain: TerraIncognitaTerrain = null
## Teren świata bez TerraIncognitaTerrain (world_map): sam węzeł Terrain3D.
var terrain3d_node: Node3D = null
## false = pokonani wracają dopiero po śmierci gracza (świat z markerami).
var respawn_enabled: bool = true
## Stan grup z markerów: {"name", "template", "triggered", "wave", "return_radius"}.
var groups: Array[Dictionary] = []
var _layout_mode: bool = false
## Nowe patrole z rezerwy stref (świat z markerami).
var reinforcements: EnemyReinforcements = null
## Potwory z markerów (ghul, topielec); ludzie są w `active`.
var monsters: Array[ArenaMonster] = []
## true = drugi reżyser (wnętrze jaskini) przejął scenę: grupy schowane z zachowanym HP, czas rezerwy stoi.
var suspended: bool = false
## false = reżyser dodatkowy (wnętrze): nie odradza gracza i nie pokazuje napisów; po śmierci tylko reset grup.
var manages_player: bool = true
## true = wnętrze z sufitem: grunt szukany promieniem od markera, nie z 30 m nad terenem.
var indoor: bool = false
## Czas ostatniego rozpoczętego ataku potwora w stadzie (pack -> _clock): ataki nie ruszają naraz.
var _pack_strike: Dictionary = {}
var _return_radius: float = INF
var tracked_camera: Camera3D = null
## Odrodzenie gracza (np. TerraIncognitaWorld.place_player_at_spawn).
var respawn_player: Callable = Callable()
## Wysokość gruntu (x, z) -> y; domyślnie Terrain3D / TerrainData.
var height_fn: Callable = Callable()

var records: Array[Dictionary] = []
var active: Array[EnemyCombatant] = []
var pool: Array[EnemyCombatant] = []
var nav: EnemyNavBaker = null
var kills: int = 0
var spawned_total: int = 0
var rejected_spawns: int = 0

var _cfg: Dictionary = {}
var _packed: PackedScene = null
var _clock: float = 0.0
## Zegar ostatniego ciosu człowieka w gracza (strike_lull).
var _last_strike: float = 0.0
var _tick: float = 0.0
var _sep_tick: float = 0.0
var _pressure_tick: float = 0.0
var _player_dead_time: float = -1.0
var _ui: CanvasLayer = null
var _stats_label: Label = null
var _death_label: Label = null


func _ready() -> void:
	_cfg = EnemyCombatant.config().get("director", {})
	_packed = load(SCENE_PATH) as PackedScene
	nav = EnemyNavBaker.new()
	nav.name = "EnemyNav"
	add_child(nav)
	_build_ui()


func cfg(key: String, fallback: float) -> float:
	return float(_cfg.get(key, fallback))


## Buduje plan rozmieszczenia na terenie świata i podpina gracza.
## terrain_node: TerraIncognitaTerrain (losowy plan stad) albo węzeł Terrain3D (rekordy dodaje load_layout).
func build(terrain_node: Node, player_node: PlayerController) -> void:
	terrain = terrain_node as TerraIncognitaTerrain
	if terrain == null and terrain_node != null and terrain_node.get_class() == "Terrain3D":
		terrain3d_node = terrain_node as Node3D
	player = player_node
	if not height_fn.is_valid():
		height_fn = ground_height
	nav.height_fn = height_fn
	nav.obstacle_root = get_parent()
	if terrain != null and terrain.body != null:
		nav.exclude_nodes.append(terrain.body)
	if player != null and not player.died.is_connected(_on_player_died):
		player.died.connect(_on_player_died)
	if terrain != null and terrain.data != null:
		var avoid: Array[Vector3] = []
		for loc in terrain.data.locations:
			avoid.append(terrain.data.location_world_position(loc))
		for poi in terrain.data.poi_list:
			avoid.append(terrain.data.poi_world_position(poi))
		avoid.append_array(terrain.data.extra_avoid)
		var safe: Array[Vector3] = []
		if player != null:
			safe.append(player.global_position)
		records = plan_spawns(terrain.data, avoid, safe, plan_seed)


## Rozmieszczenie z markerów świata (EnemySpawns) i ustawienia data/world/enemy_spawns.json.
## Wywoływać po build() i po dodaniu świata do drzewa.
func load_layout(spawns: EnemySpawns, settings: Dictionary) -> void:
	_layout_mode = true
	respawn_enabled = false
	_cfg = (EnemyCombatant.config().get("director", {}) as Dictionary).duplicate()
	_cfg.merge(settings.get("director", {}), true)
	_return_radius = float(settings.get("return_radius", 55.0))
	var nc: Dictionary = settings.get("navigation", {})
	nav.half_extent = float(nc.get("half_extent", EnemyNavBaker.HALF_EXTENT))
	nav.deep_water_y = float(nc.get("deep_water_y", EnemyNavBaker.DEEP_WATER_Y))
	if nav.half_extent != EnemyNavBaker.HALF_EXTENT:
		nav.fixed_center = Vector3.ZERO
		nav.rebake_distance = INF
	var spread := float(settings.get("patrol_spread", 2.5))
	records.clear()
	groups.clear()
	for g in spawns.groups():
		var gi := groups.size()
		var members := g.markers()
		var route: Array[Vector3] = []
		for p in g.patrol_nodes():
			route.append(EnemyGroup.scene_transform(p).origin)
		var center := Vector3.ZERO
		for m in members:
			center += EnemyGroup.scene_transform(m).origin / float(members.size())
		var area := g.trigger()
		var cave: bool = g.template == "Jaskinia" and area != null
		var group := {"name": String(g.name), "template": g.template, "triggered": false, "wave": 1,
			"return_radius": g.trigger_radius() if cave else _return_radius,
			"hold_radius": g.trigger_radius() if cave else 0.0,
			"center": EnemyGroup.scene_transform(area).origin if cave else center}
		groups.append(group)
		if area != null and player != null:
			area.collision_layer = 0
			area.collision_mask = player.collision_layer
			area.body_entered.connect(_on_group_trigger.bind(gi))
		var sentry := true
		for m in members:
			var xf := EnemyGroup.scene_transform(m)
			var template := g.template if m.template == "grupa" else m.template
			# Każdy idzie trasą grupy z własnym przesunięciem (tym z markerów), żeby nie wchodzić na siebie.
			var offset := (xf.origin - center).limit_length(spread)
			var patrol := PackedVector3Array()
			if template == "Patrol":
				for p in route:
					var q := p + offset
					patrol.append(Vector3(q.x, float(height_fn.call(q.x, q.z)), q.z))
			records.append({
				"name": String(m.name),
				"pos": xf.origin,
				"yaw": xf.basis.get_euler().y,
				"weapon": m.resolved_weapon(),
				"monster": m.monster_kind(),
				"level": m.level,
				"seed": String(m.name).hash(),
				"pack": gi,
				"template": template,
				"wave": m.wave,
				"trigger": template in EnemyGroup.TRIGGER_TEMPLATES and area != null,
				"sleeps": template == "Oboz" and not sentry,
				"patrol": patrol,
				"hp": -1.0,
				"state": &"dormant",
				"respawn_at": 0.0,
				"node": null,
			})
			sentry = false
	reinforcements = EnemyReinforcements.new()
	reinforcements.setup(self, settings.get("reinforcements", {}), spawns, plan_seed)


func return_radius() -> float:
	return _return_radius


## Pozostali aktywni, żywi członkowie stada (ten sam rekordowy numer `pack`), ludzie i potwory.
func pack_mates(e: Node3D) -> Array[Node3D]:
	var out: Array[Node3D] = []
	var own := int(e.get("spawn_record"))
	if own < 0 or own >= records.size():
		return out
	var pack := int(records[own]["pack"])
	var all: Array = []
	all.append_array(active)
	all.append_array(monsters)
	for o: Node3D in all:
		var r := int(o.get("spawn_record"))
		if o != e and not bool(o.get("is_dead")) and r >= 0 and r < records.size() and int(records[r]["pack"]) == pack:
			out.append(o)
	return out


## Potwory zajmujące miejsce w natarciu (w trakcie ataku; żer się nie liczy).
func _attacking_monsters(except: ArenaMonster = null) -> int:
	var n := 0
	for m in monsters:
		if m != except and not m.is_dead and m.state == ArenaMonster.State.ATTACK and m.attack_key != &"feed":
			n += 1
	return n


## Czy potwór może teraz nacierać: wspólny z ludźmi limit tactics.max_attackers i odstęp między
## atakami w stadzie (monsters.json -> world.attack_stagger_sec).
func monster_may_attack(m: ArenaMonster) -> bool:
	if m.state == ArenaMonster.State.ATTACK:
		return true
	var holders := _attacking_monsters(m)
	for e in active:
		if not e.is_dead and e.holds_attack_slot():
			holders += 1
	if holders >= int(EnemyCombatant.bcfg("tactics").get("max_attackers", 2)):
		return false
	var pack := int(records[m.spawn_record]["pack"])
	return _clock - float(_pack_strike.get(pack, -INF)) >= MonsterPost.cfg_f("attack_stagger_sec", 0.8)


func note_monster_attack(m: ArenaMonster) -> void:
	if m.spawn_record >= 0 and m.spawn_record < records.size():
		_pack_strike[int(records[m.spawn_record]["pack"])] = _clock


## Stan grup po nazwach markerów (wnętrze zwalniane po wyjściu: bez tego pokonani by się odrodzili).
func layout_state() -> Dictionary:
	var out := {}
	for rec in records:
		var node: Node3D = rec["node"]
		var dead: bool = rec["state"] == &"dead" or (node != null and bool(node.get("is_dead")))
		out[String(rec["name"])] = {"dead": dead, "hp": float(node.get("current_hp")) if node != null else float(rec.get("hp", -1.0))}
	return out


func apply_layout_state(state: Dictionary) -> void:
	for rec in records:
		var saved: Dictionary = state.get(String(rec["name"]), {})
		if saved.is_empty():
			continue
		rec["hp"] = float(saved.get("hp", -1.0))
		if saved.get("dead", false):
			rec["state"] = &"dead"
			rec["respawn_at"] = INF


func set_suspended(on: bool) -> void:
	suspended = on
	if on:
		for e in active.duplicate():
			_drop_record(e)
		for m in monsters.duplicate():
			_drop_monster(m)


## Chowa przeciwnika; rekord wraca do oczekujących (poległy zostaje poległym).
func _drop_record(e: EnemyCombatant) -> void:
	var rec: Dictionary = records[e.spawn_record] if e.spawn_record >= 0 and e.spawn_record < records.size() else {}
	var dead: bool = e.is_dead
	_release(e)
	if not rec.is_empty():
		rec["state"] = &"dead" if dead and not respawn_enabled else &"dormant"


func _drop_monster(m: ArenaMonster) -> void:
	var dead := m.is_dead
	var rec := records[m.spawn_record]
	_release_monster(m)
	rec["state"] = &"dead" if dead else &"dormant"


## Trup znika (zjedzony albo po czasie): rekord nie może trzymać zwolnionego węzła; stan „dead” zostaje.
func forget_monster(m: ArenaMonster) -> void:
	monsters.erase(m)
	if m.spawn_record >= 0 and m.spawn_record < records.size() and records[m.spawn_record]["node"] == m:
		records[m.spawn_record]["node"] = null
		records[m.spawn_record]["hp"] = m.current_hp


func _release_monster(m: ArenaMonster) -> void:
	monsters.erase(m)
	if not is_instance_valid(m):
		return
	var rec := records[m.spawn_record]
	if rec["node"] == m:
		rec["node"] = null
		rec["hp"] = m.current_hp
	m.set_physics_process(false)
	m.remove_from_group(&"enemies")
	remove_child(m)
	m.queue_free()


## Potwór z rekordu: HP z drabinki poziomów x mnożnik gatunku (jak ludzie), posterunek i czujność.
func _spawn_monster(idx: int, pos: Vector3) -> ArenaMonster:
	var rec: Dictionary = records[idx]
	var kind: StringName = rec["monster"]
	var m := ArenaMonster.spawn(self, kind, pos, rec["yaw"], int(rec["level"]), rec["seed"])
	if m == null:
		return null
	var info := tier_for_level(int(rec["level"]))
	if not info.is_empty():
		m.max_hp = roundf(float(info["hp"]) * float(ArenaMonster.kind_config(kind).get("hp_mult", 1.0)))
		m.current_hp = m.max_hp
		m._poise = m.max_hp * ArenaMonster.common("poise_pct", 0.14)
	if float(rec.get("hp", -1.0)) >= 0.0:
		m.current_hp = minf(float(rec["hp"]), m.max_hp)
	m.spawn_record = idx
	m.director = self
	var group: Dictionary = groups[int(rec["pack"])] if int(rec["pack"]) < groups.size() else {}
	var hold := float(group.get("hold_radius", 0.0))
	var center: Vector3 = group.get("center", pos)
	if hold <= 0.0:
		hold = MonsterPost.territory(kind)
		center = pos
	m.post = MonsterPost.new()
	m.post.setup(pos, rec["yaw"], center, hold, rec.get("patrol", PackedVector3Array()))
	m.alertness = MonsterAwareness.new()
	m.alertness.enabled = bool((EnemyCombatant.config().get("awareness", {}) as Dictionary).get("enabled", true))
	m.died.connect(_on_monster_died)
	m.set_friendly(bool(ArenaMonster.kind_config(kind).get("friendly", false)))
	monsters.append(m)
	spawned_total += 1
	rec["state"] = &"active"
	rec["node"] = m
	return m


func _on_monster_died(m: ArenaMonster) -> void:
	kills += 1
	if m.spawn_record >= 0 and m.spawn_record < records.size():
		var rec := records[m.spawn_record]
		rec["state"] = &"dead"
		rec["respawn_at"] = INF


func _on_group_trigger(body: Node3D, group_index: int) -> void:
	if body == player and not player.is_dead and group_index < groups.size():
		groups[group_index]["triggered"] = true


## Czy rekord może się teraz pojawić (wyzwalacz grupy, numer fali).
func _record_unlocked(rec: Dictionary) -> bool:
	if not rec.get("trigger", false):
		return true
	var group := groups[int(rec["pack"])]
	return group["triggered"] and (rec["template"] != "Fala" or int(rec["wave"]) <= int(group["wave"]))


## Następna fala rusza, gdy wszyscy z bieżącej (i wcześniejszych) polegli.
func _advance_waves() -> void:
	for gi in groups.size():
		var group := groups[gi]
		if not group["triggered"]:
			continue
		var pending := false
		var later := false
		for rec in records:
			if int(rec["pack"]) != gi or rec.get("template", "") != "Fala":
				continue
			var node: Node3D = rec["node"]
			var dead: bool = rec["state"] == &"dead" or rec["state"] == &"invalid" or (node != null and bool(node.get("is_dead")))
			if int(rec["wave"]) > int(group["wave"]):
				later = true
			elif not dead:
				pending = true
		if later and not pending:
			group["wave"] = int(group["wave"]) + 1


## Gracz daleko od posterunku: ścigający i szukający wracają (HP bez zmian).
func _leash_groups() -> void:
	var ppos := player.global_position
	for e in active:
		if e.is_dead or e.spawn_record < 0 or e.spawn_record >= records.size():
			continue
		if _leashed(e, records[e.spawn_record], ppos):
			e.return_to_post()
	for m in monsters:
		if m.is_dead or m.post == null or m.state == ArenaMonster.State.IDLE:
			continue
		if _leashed(m, records[m.spawn_record], ppos):
			m.post.return_home(m)


## Gracz za daleko od posterunku albo (Jaskinia) przeciwnik poza promieniem wyzwalacza.
func _leashed(e: Node3D, rec: Dictionary, ppos: Vector3) -> bool:
	var group := groups[int(rec["pack"])]
	if _flat_dist(rec["pos"], ppos) > float(group["return_radius"]):
		return true
	var hold := float(group.get("hold_radius", 0.0))
	return hold > 0.0 and _flat_dist(e.global_position, group["center"]) > hold + 0.5


## Śmierć gracza na świecie z markerami: komplet wraca na posterunki z pełnym HP, wyzwalacze od nowa.
func reset_layout() -> void:
	for e in active.duplicate():
		_release(e)
	for m in monsters.duplicate():
		_release_monster(m)
	_pack_strike.clear()
	for rec in records:
		rec["state"] = &"dormant"
		rec["hp"] = -1.0
		rec["node"] = null
	for group in groups:
		group["triggered"] = false
		group["wave"] = 1
	if reinforcements != null:
		reinforcements.reset()


## Plan stad na całej mapie (czysta logika na TerrainData, testowalna bez sceny).
func plan_spawns(data: TerrainData, avoid: Array[Vector3], safe: Array[Vector3], seed_value: int) -> Array[Dictionary]:
	if _cfg.is_empty():
		_cfg = EnemyCombatant.config().get("director", {})
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var total := int(cfg("total", 420))
	var pack_range: Array = _cfg.get("pack_size", [2, 6])
	var pack_spacing := cfg("pack_spacing", 40.0)
	var member_spacing := cfg("member_spacing", 3.5)
	var clear_r := cfg("settlement_clear_radius", 30.0)
	var safe_r := cfg("safe_spawn_radius", 60.0)
	var out: Array[Dictionary] = []
	var levels: Array = EnemyCombatant.config().get("levels", [5, 10])
	var centers: Array[Vector2] = []
	var tries := 0
	while out.size() < total and tries < total * 60:
		tries += 1
		var w := data.px_to_world(Vector2(rng.randf_range(4.0, data.width - 5.0), rng.randf_range(4.0, data.depth - 5.0)))
		if not spot_ok(data, w):
			continue
		if _near_any(w, centers, pack_spacing) or _near_any3(w, avoid, clear_r) or _near_any3(w, safe, safe_r):
			continue
		centers.append(w)
		var members := rng.randi_range(int(pack_range[0]), int(pack_range[1]))
		var placed: Array[Vector2] = []
		var attempts := 0
		while placed.size() < members and attempts < members * 12 and out.size() < total:
			attempts += 1
			var ang := rng.randf() * TAU
			var rad := 0.0 if placed.is_empty() else rng.randf_range(member_spacing, member_spacing * 2.2)
			var m := w + Vector2(cos(ang), sin(ang)) * rad
			if not spot_ok(data, m) or _near_any(m, placed, member_spacing):
				continue
			if _near_any3(m, avoid, clear_r) or _near_any3(m, safe, safe_r):
				continue
			placed.append(m)
			out.append({
				"pos": Vector3(m.x, data.height_at_world(m.x, m.y), m.y),
				"yaw": rng.randf() * TAU,
				"weapon": WEAPONS[rng.randi_range(0, WEAPONS.size() - 1)],
				"level": rng.randi_range(int(levels[0]), int(levels[1])),
				"seed": rng.randi(),
				"pack": centers.size() - 1,
				"state": &"dormant",
				"respawn_at": 0.0,
				"node": null,
			})
	return out


# --- HP wg poziomu (data/ai_enemies.json -> tiers, TODO(blocker: B38)) ---------------------------

static func tiers_config() -> Dictionary:
	return EnemyCombatant.config().get("tiers", {})


## Wiersz drabinki HP dla poziomu przeciwnika: {"hp": float, "level": int}; brak wiersza = {} (HP z tabeli poziomów).
static func tier_for_level(level: int) -> Dictionary:
	for row in tiers_config().get("list", []):
		if int(row.get("level", -1)) == level:
			return row
	return {}


## Ląd nad wodą i bez stromizny (różnica wysokości w promieniu 1,5 m).
func spot_ok(data: TerrainData, w: Vector2) -> bool:
	var h := data.height_at_world(w.x, w.y)
	if h < data.sea_level + 0.6 or h < 0.6:
		return false
	var step := cfg("max_slope_step", 1.1)
	for off: Vector2 in [Vector2(1.5, 0.0), Vector2(-1.5, 0.0), Vector2(0.0, 1.5), Vector2(0.0, -1.5)]:
		if absf(data.height_at_world(w.x + off.x, w.y + off.y) - h) > step:
			return false
	return true


static func _near_any(p: Vector2, pts: Array[Vector2], r: float) -> bool:
	for q in pts:
		if p.distance_squared_to(q) < r * r:
			return true
	return false


static func _near_any3(p: Vector2, pts: Array[Vector3], r: float) -> bool:
	for q in pts:
		if p.distance_squared_to(Vector2(q.x, q.z)) < r * r:
			return true
	return false


func ground_height(x: float, z: float) -> float:
	if terrain3d_node != null:
		var h3 := float((terrain3d_node.get("data") as Object).call("get_height", Vector3(x, 0.0, z)))
		return 0.0 if is_nan(h3) else h3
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


# --- pętla ------------------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_clock += delta
	if player == null or not is_instance_valid(player):
		return
	_handle_player_death()
	_sep_tick -= delta
	if _sep_tick <= 0.0:
		_sep_tick = 0.1
		_update_separation()
	_tick -= delta
	if _tick <= 0.0:
		_tick = 0.25
		_manage_population()
		_update_lod()
		if nav != null and enemies_enabled:
			nav.update_center(player.global_position)
		for e in active:
			e.nav_map = nav.map_rid() if nav != null and nav.bake_count > 0 else RID()
	_pressure_tick -= delta
	if _pressure_tick <= 0.0:
		_pressure_tick = cfg("pressure_interval", 8.0)
		_apply_pressure()
	_update_ui()


func _manage_population() -> void:
	var ppos := player.global_position
	var act_r := cfg("activate_radius", 110.0)
	var despawn_r := cfg("despawn_radius", 150.0)
	# Sprzątanie: ciała po corpse_sec, dalecy bez pościgu wracają do puli.
	for i in range(active.size() - 1, -1, -1):
		var e := active[i]
		var rec: Dictionary = records[e.spawn_record] if e.spawn_record >= 0 and e.spawn_record < records.size() else {}
		if e.is_dead:
			if e.corpse_time >= EnemyCombatant.cfg_f("corpse_sec", 8.0):
				_release(e)
				if not rec.is_empty():
					rec["state"] = &"dead"
					rec["respawn_at"] = _clock + cfg("respawn_sec", 75.0) if respawn_enabled else INF
			continue
		if not enemies_enabled or suspended or (e.brain != EnemyCombatant.Brain.CHASE and _flat_dist(e.global_position, ppos) > despawn_r):
			_release(e)
			if not rec.is_empty():
				rec["state"] = &"dormant"
	for i in range(monsters.size() - 1, -1, -1):
		if not is_instance_valid(monsters[i]) or monsters[i].is_queued_for_deletion():
			monsters.remove_at(i)  # trup znika sam (ArenaMonster.consume); rekord jest już „dead”
			continue
		var m := monsters[i]
		if not m.is_dead and (not enemies_enabled or suspended or (m.state == ArenaMonster.State.IDLE and _flat_dist(m.global_position, ppos) > despawn_r)):
			_drop_monster(m)
	if not enemies_enabled or suspended:
		return
	if _layout_mode:
		_leash_groups()
		_advance_waves()
		if reinforcements != null and not player.is_dead:
			reinforcements.tick(0.25)
	# Aktywacja w promieniu gracza (limit na tick, żeby nie było przycięć).
	var budget := int(cfg("spawns_per_tick", 2))
	var max_active := int(cfg("max_active", 64))
	for idx in records.size():
		if budget <= 0 or active.size() + monsters.size() >= max_active:
			break
		var rec: Dictionary = records[idx]
		if rec["state"] == &"dead":
			if _clock >= float(rec["respawn_at"]) and _flat_dist(rec["pos"], ppos) > 60.0:
				rec["state"] = &"dormant"
			continue
		if rec["state"] != &"dormant":
			continue
		if _flat_dist(rec["pos"], ppos) > act_r or (_layout_mode and not _record_unlocked(rec)):
			continue
		budget -= 1
		if spawn_record(idx) == null and not _layout_mode:  # marker chwilowo zajęty: ponów w następnym takcie
			rec["state"] = &"invalid"
			rejected_spawns += 1


## Aktywuje rekord: grunt z promienia w dół (musi trafić teren), kapsuła nie może nachodzić na geometrię.
## Potwory zwraca jako null (stoją w `monsters`, rekord ma je w "node").
func spawn_record(idx: int) -> EnemyCombatant:
	var rec: Dictionary = records[idx]
	var base: Vector3 = rec["pos"]
	for off: Vector3 in [Vector3.ZERO, Vector3(2.0, 0.0, 0.0), Vector3(-2.0, 0.0, 0.0), Vector3(0.0, 0.0, 2.0), Vector3(0.0, 0.0, -2.0)]:
		var p := base + off
		var ground := find_spawn_ground(p)
		if is_nan(ground):
			continue
		var pos := Vector3(p.x, ground + 0.05, p.z)
		if StringName(rec.get("monster", &"")) != &"":
			_spawn_monster(idx, pos)
			return null
		var info := tier_for_level(int(rec["level"]))
		var e := spawn_at(pos, rec["yaw"], rec["weapon"], int(rec["level"]), rec["seed"], float(info.get("hp", 0.0)))
		e.spawn_record = idx
		rec["state"] = &"active"
		rec["node"] = e
		if _layout_mode:
			_apply_record(e, rec)
		# Wrogowie z rozmieszczenia najpierw obserwują i ostrzegają (§10); spawn_at (areny) atakuje od razu.
		e.alertness.enabled = bool((EnemyCombatant.config().get("awareness", {}) as Dictionary).get("enabled", true))
		return e
	return null


## Stan z markera: posterunek albo trasa, sen w obozie, HP sprzed oddalenia gracza.
func _apply_record(e: EnemyCombatant, rec: Dictionary) -> void:
	var patrol: PackedVector3Array = rec["patrol"]
	e.patrol_points = patrol.duplicate()
	e.patrol_index = 0
	e.phase = &""
	e.brain = EnemyCombatant.Brain.IDLE if patrol.is_empty() else EnemyCombatant.Brain.PATROL
	if not patrol.is_empty():
		e.phase = &"pause"
	if rec["sleeps"]:
		e.fall_asleep()
	if float(rec["hp"]) >= 0.0:
		e.current_hp = minf(float(rec["hp"]), e.max_hp)
		e.hp_changed.emit(e.current_hp, e.max_hp)


## Wysokość gruntu do postawienia przeciwnika albo NAN. Promień w dół musi trafić grunt na wysokości
## terenu (±0,6 m, normalna w górę) — dach, skała czy mur są wyżej, więc odpadają (nie w geometrii).
## Kapsuła postaci nie może nachodzić na nic poza tym gruntem.
func find_spawn_ground(p: Vector3) -> float:
	var expected := p.y if indoor or not height_fn.is_valid() else float(height_fn.call(p.x, p.z))
	if not is_inside_tree():
		return expected
	var space := get_world_3d().direct_space_state
	var from := Vector3(p.x, expected + (1.5 if indoor else 30.0), p.z)
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, Vector3(p.x, expected - 30.0, p.z), 1))
	var ground := expected
	var ground_rid := RID()
	if not hit.is_empty():
		var hy := (hit["position"] as Vector3).y
		if absf(hy - expected) > 0.6 or (hit["normal"] as Vector3).y < 0.6:
			return NAN
		ground = hy
		ground_rid = hit["rid"]
	var shape := CapsuleShape3D.new()
	shape.radius = 0.42
	shape.height = 1.7
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.collision_mask = 1 | 4
	q.transform = Transform3D(Basis.IDENTITY, Vector3(p.x, ground + 1.0, p.z))
	if ground_rid.is_valid():
		q.exclude = [ground_rid]
	for r in space.intersect_shape(q, 8):
		if not _is_terrain_collider(r.get("collider")):
			return NAN
	return ground


func _is_terrain_collider(c: Variant) -> bool:
	if c == null:
		return false
	if terrain != null and (c == terrain.terrain3d or c == terrain.body):
		return true
	return c is Object and (c as Object).get_class() == "Terrain3D"


## Ustawia gotowego przeciwnika (z puli albo nowego) — także do testów i scen walki.
func spawn_at(pos: Vector3, yaw: float, weapon: StringName, level: int = 1, seed_value: int = 1, hp_override: float = 0.0) -> EnemyCombatant:
	var e := _take_pooled(weapon)
	if e.get_parent() == null:
		add_child(e)
	e.director = self
	e.reset_for_spawn(pos, yaw, weapon, level, seed_value, hp_override)
	e.nav_map = nav.map_rid() if nav != null and nav.bake_count > 0 else RID()
	e.set_physics_process(true)
	e.visible = true
	if not e.has_meta(&"director_died_hook"):
		e.set_meta(&"director_died_hook", true)
		e.died.connect(_on_enemy_died.bind(e))
	active.append(e)
	spawned_total += 1
	return e


## Instancja z puli, najlepiej z tą samą bronią (zmiana broni kosztuje kilka ms), albo nowa.
func _take_pooled(weapon: StringName) -> EnemyCombatant:
	for i in range(pool.size() - 1, -1, -1):
		if pool[i].weapon_id == weapon:
			var found: EnemyCombatant = pool[i]
			pool.remove_at(i)
			return found
	if pool.is_empty():
		return _packed.instantiate() as EnemyCombatant
	return pool.pop_back()


## Tworzy instancje do puli przy wczytaniu świata (jedna na broń z listy), żeby rozstawianie w grze nie przycinało.
func prewarm_pool(weapons: Array[StringName]) -> void:
	for weapon in weapons:
		var e := _packed.instantiate() as EnemyCombatant
		add_child(e)
		var wc := e.weapon_controller as MeleeWeaponController
		if wc != null and wc.equipped_weapon_id != weapon:
			wc.equip_weapon(weapon)
		remove_child(e)
		pool.append(e)


## Instancje w puli są poza drzewem, więc trzeba je zwolnić ręcznie.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for e in pool:
			if is_instance_valid(e) and e.get_parent() == null:
				e.free()


func _release(e: EnemyCombatant) -> void:
	active.erase(e)
	if e.spawn_record >= 0 and e.spawn_record < records.size():
		var rec := records[e.spawn_record]
		rec["node"] = null
		if _layout_mode:
			rec["hp"] = e.current_hp
	e.spawn_record = -1
	e.ai.release_all()
	if e.get_parent() == self:
		remove_child(e)
	pool.append(e)


func _on_enemy_died(dead: EnemyCombatant = null) -> void:
	kills += 1
	if dead == null:
		return
	var r := float(EnemyCombatant.bcfg("condition").get("rage_radius", 22.0))
	for e in active:
		if e != dead and not e.is_dead and _flat_dist(e.global_position, dead.global_position) <= r:
			e.set_physics_process(true)
			e.on_ally_died(dead)


## Wezwanie: aktywni sojusznicy w promieniu (spokojni, podejrzliwi) ruszają sprawdzić miejsce. Zwraca liczbę.
func alert_allies(caller: EnemyCombatant, pos: Vector3, radius: float) -> int:
	var n := 0
	for e in active:
		if e == caller or e.is_dead or e.brain == EnemyCombatant.Brain.CHASE:
			continue
		if _flat_dist(e.global_position, caller.global_position) > radius:
			continue
		e.set_physics_process(true)
		e.on_ally_call(pos, caller)
		n += 1
	return n


## Sojusznik stojący w pobliżu na warcie (do powitania), najbliższy; null = brak.
func find_idle_ally(e: EnemyCombatant, radius: float) -> EnemyCombatant:
	var best: EnemyCombatant = null
	var bd := radius
	for o in active:
		if o == e or o.is_dead or o.brain != EnemyCombatant.Brain.IDLE or o.dozing:
			continue
		var d := _flat_dist(o.global_position, e.global_position)
		if d < bd and d > 1.2:
			bd = d
			best = o
	return best


## Żeton natarcia: na jednego gracza naraz nacierają co najwyżej behaviour.tactics.max_attackers,
## pozostali krążą i wyczekują (współpraca stada zamiast tłoczenia się).
func request_attack_slot(e: EnemyCombatant) -> bool:
	if e.holds_attack_slot():
		return true
	var limit := int(EnemyCombatant.bcfg("tactics").get("max_attackers", 2))
	var holders := 0
	for o in active:
		if o != e and not o.is_dead and o.holds_attack_slot():
			holders += 1
	return holders + _attacking_monsters() < limit


## Ostatni cios kogokolwiek w gracza; cisza dłuższa niż behaviour.withdraw.max_lull_sec skraca krążenie grupy.
func note_strike() -> void:
	_last_strike = _clock


func strike_lull() -> float:
	return _clock - _last_strike


## Czy przy punkcie stoi inny żywy przeciwnik (wycofujący się nie wchodzi w sojuszników).
func ally_near(e: EnemyCombatant, pos: Vector3, radius: float) -> bool:
	for o in active:
		if o != e and not o.is_dead and _flat_dist(o.global_position, pos) < radius:
			return true
	return false


## Flankowanie: strona krążenia przeciwna do większości sąsiadów krążących wokół tego samego celu
## (+1 / −1; 0 = brak sąsiadów, decyzja lokalna). Rozkłada grupę wokół gracza zamiast jednej kolumny.
func circle_side_hint(e: EnemyCombatant) -> float:
	if e.target == null or not is_instance_valid(e.target):
		return 0.0
	var pivot := e.target.global_position
	var rel := Vector2(e.global_position.x - pivot.x, e.global_position.z - pivot.z)
	var balance := 0.0
	var n := 0
	for o in active:
		if o == e or o.is_dead or o.target != e.target or o.brain != EnemyCombatant.Brain.CHASE:
			continue
		if _flat_dist(o.global_position, e.global_position) > 14.0:
			continue
		var orel := Vector2(o.global_position.x - pivot.x, o.global_position.z - pivot.z)
		# Znak kąta od naszego położenia do sąsiada wokół celu (sąsiad po lewej / po prawej na okręgu).
		balance += signf(rel.cross(orel))
		n += 1
	if n == 0 or absf(balance) < 0.5:
		return 0.0
	# Tangens ruchu przy stronie +1 obraca położenie przeciwnika przeciwnie do ruchu wskazówek (płaszczyzna XZ):
	# sąsiedzi „przed nami” w tym obrocie (cross > 0) → krążymy w drugą stronę, żeby rozejść się wokół gracza.
	return -signf(balance)


func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## Prosta separacja: sąsiedzi bliżej niż 1,4 m odpychają się (bez współpracy taktycznej).
func _update_separation() -> void:
	var n := active.size()
	for e in active:
		e.separation = Vector3.ZERO
	for i in n:
		var a := active[i]
		if a.is_dead:
			continue
		for j in range(i + 1, n):
			var b := active[j]
			if b.is_dead:
				continue
			var d := a.global_position - b.global_position
			d.y = 0.0
			var l := d.length()
			if l < 1.4 and l > 0.001:
				var push := d / l * (1.4 - l) / 1.4 * 0.9
				a.separation += push
				b.separation -= push


## LOD: animacja rzadziej z dala od kamery; stojący daleko poza zasięgiem wykrycia nie liczą mózgu ani fizyki.
func _update_lod() -> void:
	var cam_pos := tracked_camera.global_position if tracked_camera != null and tracked_camera.is_inside_tree() else player.global_position
	var full := cfg("anim_full_distance", 30.0)
	var mid := cfg("anim_mid_distance", 70.0)
	var sleep_r := EnemyCombatant.cfg_f("detect_radius", 38.0) + 15.0
	for e in active:
		var d := e.global_position.distance_to(cam_pos)
		if e.body_animator != null:
			e.body_animator.set_update_rate(0.0 if d < full else (20.0 if d < mid else 8.0))
		var asleep := e.can_sleep() and not e.is_dead and _flat_dist(e.global_position, player.global_position) > sleep_r and e.is_on_floor()
		if asleep and e.is_physics_processing():
			e.enter_dormant()
		e.set_physics_process(not asleep)


## Presja: zawsze kilku przeciwników w natarciu.
func _apply_pressure() -> void:
	if not enemies_enabled or player.is_dead:
		return
	var engaged := 0
	for e in active:
		if e.is_engaged():
			engaged += 1
	var need := int(cfg("pressure_min_engaged", 6)) - engaged
	if need <= 0:
		return
	var radius := cfg("pressure_radius", 130.0)
	var idle: Array[EnemyCombatant] = []
	for e in active:
		if not e.is_dead and e.is_calm() and _flat_dist(e.global_position, player.global_position) < radius:
			idle.append(e)
	var ppos := player.global_position
	idle.sort_custom(func(a: EnemyCombatant, b: EnemyCombatant) -> bool: return a.global_position.distance_squared_to(ppos) < b.global_position.distance_squared_to(ppos))
	for i in mini(need, idle.size()):
		idle[i].set_physics_process(true)
		idle[i].alert_to(ppos)


func engaged_count() -> int:
	var n := 0
	for e in active:
		if e.is_engaged():
			n += 1
	return n


# --- gracz: śmierć, odrodzenie, przełączniki ------------------------------------------------------

func _on_player_died() -> void:
	HitStop.reset()
	_player_dead_time = 0.0


func _handle_player_death() -> void:
	if _player_dead_time < 0.0:
		return
	_player_dead_time += get_physics_process_delta_time()
	if _player_dead_time >= PLAYER_RESPAWN_SEC:
		_player_dead_time = -1.0
		if not manages_player:
			reset_layout()
			return
		player.revive()
		if _layout_mode:
			reset_layout()
		if respawn_player.is_valid():
			respawn_player.call()
		player.grant_brief_invulnerability(2.0)
		player_respawned.emit()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("wrogowie_przelacz"):
		set_enemies_enabled(not enemies_enabled)
	elif event.is_action_pressed("niesmiertelnosc") and player != null:
		player.god_mode = not player.god_mode


func set_enemies_enabled(on: bool) -> void:
	enemies_enabled = on
	if not on:
		for e in active.duplicate():
			_drop_record(e)
		for m in monsters.duplicate():
			_drop_monster(m)


func _build_ui() -> void:
	_ui = CanvasLayer.new()
	_ui.layer = 6
	add_child(_ui)
	_stats_label = Label.new()
	_stats_label.anchor_left = 1.0
	_stats_label.anchor_right = 1.0
	_stats_label.offset_left = -460.0
	_stats_label.offset_right = -16.0
	# Pod polem akcji HUD (prawy górny róg, claude/hud.md).
	_stats_label.offset_top = 170.0
	_stats_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_stats_label.add_theme_font_size_override("font_size", 11)
	_stats_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	_stats_label.add_theme_constant_override("outline_size", 4)
	_ui.add_child(_stats_label)
	_death_label = Label.new()
	_death_label.set_anchors_preset(Control.PRESET_CENTER)
	_death_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_death_label.add_theme_font_size_override("font_size", 34)
	_death_label.add_theme_color_override("font_color", Color(0.85, 0.18, 0.15))
	_death_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	_death_label.add_theme_constant_override("outline_size", 6)
	_death_label.visible = false
	_ui.add_child(_death_label)


func _update_ui() -> void:
	if _stats_label == null:
		return
	_ui.visible = manages_player
	_stats_label.text = "Przeciwnicy: aktywni %d/%d · w pościgu %d · pokonani %d · na mapie %d\nF7 wrogowie: %s · F9 nieśmiertelność: %s" % [
		active.size() + monsters.size(), int(cfg("max_active", 64)), engaged_count(), kills, records.size(),
		"wł." if enemies_enabled else "wył.", "wł." if player != null and player.god_mode else "wył.",
	]
	_death_label.visible = _player_dead_time >= 0.0
	if _death_label.visible:
		_death_label.text = "Poległeś — powrót za %d s" % int(ceil(PLAYER_RESPAWN_SEC - _player_dead_time))
