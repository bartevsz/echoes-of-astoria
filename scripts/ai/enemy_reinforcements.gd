class_name EnemyReinforcements
extends RefCounted

## Nowe patrole z rezerwy strefy (claude/enemies.md §3): po czasie na trasie grupy Patrol pojawia się kolejny
## patrol o składzie z jej markerów, czasem silniejszy (wyższy poziom). Rekordy i grupy dopisywane są na końcu
## list reżysera; śmierć gracza usuwa je i odnawia rezerwę. Liczby: data/world/enemy_spawns.json -> reinforcements.
## Czas liczy się tylko, gdy gracz żyje i wrogowie są włączeni (tick z EnemyDirector).

var director: EnemyDirector = null
var zones: Array[Dictionary] = []
var arrivals: int = 0
var _cfg: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var _base_records: int = 0
var _base_groups: int = 0


func setup(owner_director: EnemyDirector, settings: Dictionary, spawns: EnemySpawns, seed_value: int) -> void:
	director = owner_director
	_cfg = settings
	_rng.seed = seed_value
	_base_records = director.records.size()
	_base_groups = director.groups.size()
	zones.clear()
	for z: Dictionary in _cfg.get("zones", []):
		var wanted := String(z.get("group", ""))
		for g in spawns.groups():
			if String(g.name) != wanted:
				continue
			var route: Array[Vector3] = []
			for p in g.patrol_nodes():
				route.append(EnemyGroup.scene_transform(p).origin)
			var members: Array[Dictionary] = []
			for m in g.markers():
				if m.monster_kind() == &"":  # rezerwa to tylko ludzie (potwory nie dostają posiłków)
					members.append({"weapon": m.resolved_weapon(), "level": m.level})
			var gi := -1
			for i in director.groups.size():
				if director.groups[i]["name"] == wanted:
					gi = i
			if route.size() >= 2 and not members.is_empty() and gi >= 0:
				zones.append({"group": wanted, "route": route, "members": members, "packs": [gi],
					"reserve": int(z.get("reserve", 0)), "left": int(z.get("reserve", 0)), "timer": _range("first_sec", 240.0, 360.0)})


func _range(key: String, lo: float, hi: float) -> float:
	var r: Array = _cfg.get(key, [lo, hi])
	return _rng.randf_range(float(r[0]), float(r[1]))


## Czy punkt leży poza strefami, w których patrole się nie pojawiają (klasztor, wieś, start).
func allowed(p: Vector3) -> bool:
	for k: Dictionary in _cfg.get("keep_out", []):
		if Vector2(p.x, p.z).distance_to(Vector2(float(k["x"]), float(k["z"]))) < float(k["r"]):
			return false
	return true


func _pack_alive(pack: int) -> bool:
	for rec in director.records:
		if int(rec["pack"]) != pack or rec["state"] == &"dead" or rec["state"] == &"invalid":
			continue
		var node: Node3D = rec["node"]
		if node == null or not bool(node.get("is_dead")):
			return true
	return false


func live_patrols(zone: Dictionary) -> int:
	var n := 0
	for pack: int in zone["packs"]:
		if _pack_alive(pack):
			n += 1
	return n


func tick(delta: float) -> void:
	for zone in zones:
		if int(zone["left"]) <= 0:
			continue
		zone["timer"] = float(zone["timer"]) - delta
		if float(zone["timer"]) > 0.0 or live_patrols(zone) >= int(_cfg.get("max_live_patrols", 2)):
			continue
		if _arrive(zone):
			zone["left"] = int(zone["left"]) - 1
			zone["timer"] = _range("interval_sec", 300.0, 480.0)


## Patrol wchodzi w punkcie trasy najdalszym od gracza; za blisko gracza = czeka na lepszą chwilę.
func _arrive(zone: Dictionary) -> bool:
	var ppos := director.player.global_position
	var entry := Vector3.ZERO
	var best := float(_cfg.get("min_player_dist", 45.0))
	var route: Array[Vector3] = []
	for p: Vector3 in zone["route"]:
		if not allowed(p):
			continue
		route.append(p)
		var d := Vector2(p.x - ppos.x, p.z - ppos.z).length()
		if d >= best:
			best = d
			entry = p
	if entry == Vector3.ZERO or route.size() < 2:
		return false
	arrivals += 1
	var pack := director.groups.size()
	director.groups.append({"name": "REZERWA_%s_%d" % [zone["group"], arrivals], "template": "Patrol",
		"triggered": false, "wave": 1, "return_radius": director.return_radius()})
	(zone["packs"] as Array).append(pack)
	var members: Array = zone["members"]
	var size_range: Array = _cfg.get("size", [2, 3])
	var size := _rng.randi_range(int(size_range[0]), int(size_range[1]))
	var bonus := 0
	if _rng.randf() < float(_cfg.get("stronger_chance", 0.35)):
		var b: Array = _cfg.get("level_bonus", [1, 2])
		bonus = _rng.randi_range(int(b[0]), int(b[1]))
	var first := route.find(entry)
	for i in size:
		var m: Dictionary = members[i % members.size()]
		var ang := TAU * float(i) / float(size)
		var off := Vector3(cos(ang), 0.0, sin(ang)) * 1.6
		var patrol := PackedVector3Array()
		for k in route.size():
			var q := route[(first + 1 + k) % route.size()] + off
			patrol.append(Vector3(q.x, float(director.height_fn.call(q.x, q.z)), q.z))
		var pos := entry + off
		pos.y = float(director.height_fn.call(pos.x, pos.z))
		var rec_name := "ENEMY_Rezerwa_%d_%d" % [arrivals, i + 1]
		director.records.append({
			"name": rec_name, "pos": pos, "yaw": 0.0, "weapon": m["weapon"],
			"level": mini(int(m["level"]) + bonus, int(_cfg.get("max_level", 10))),
			"seed": rec_name.hash(), "pack": pack, "template": "Patrol", "wave": 1, "trigger": false,
			"sleeps": false, "patrol": patrol, "hp": -1.0, "state": &"dormant", "respawn_at": 0.0, "node": null,
		})
	return true


## Po śmierci gracza (rekordy już zwolnione): bez patroli z rezerwy, rezerwa od nowa.
func reset() -> void:
	director.records.resize(_base_records)
	director.groups.resize(_base_groups)
	arrivals = 0
	for zone in zones:
		zone["left"] = zone["reserve"]
		zone["timer"] = _range("first_sec", 240.0, 360.0)
		zone["packs"] = [(zone["packs"] as Array)[0]]
