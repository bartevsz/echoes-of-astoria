extends RefCounted

## Praca wykonywana raz przy wczytaniu świata zamiast w trakcie gry: stroje przeciwników (sklejenie siatki i LOD to
## ok. 30 ms na wariant) i instancje w puli reżysera (ok. 10 ms na przeciwnika). Używane przez preload (bez class_name).


## Skleja wszystkie warianty strojów; wynik zostaje w EnemyAppearance. Zwraca ich liczbę.
static func outfits() -> int:
	var count := 0
	var all: Dictionary = EnemyAppearance.data().get("appearances", {})
	for kind: String in all:
		if not (all[kind] is Dictionary):
			continue
		for i in EnemyAppearance.variant_count(StringName(kind)):
			if not EnemyAppearance.composed(StringName(kind), i).is_empty():
				count += 1
	return count


## Świat z markerami: po jednej instancji w puli na każdy rekord rozmieszczenia (z jego bronią).
static func world_enemies(director: EnemyDirector) -> void:
	outfits()
	var weapons: Array[StringName] = []
	for rec: Dictionary in director.records:
		weapons.append(StringName(rec["weapon"]))
	# Pula oddaje od końca, a reżyser rozstawia rekordy od początku.
	weapons.reverse()
	director.prewarm_pool(weapons)


## Sceny modeli trzymane przez cały czas gry: bez odwołania zasoby potwora zwalniały się po ostatnim egzemplarzu
## i wczytywały ponownie w trakcie walki.
static var _models: Array[Resource] = []


## Potwory i zwierzęta ze świata: skrypt i model wczytane, po jednym egzemplarzu modelu zbudowanym i pokazanym
## silnikowi (potoki shaderów powstają przy wczytaniu, nie przy pierwszym pojawieniu się w grze).
static func creatures(world: Node3D, director: EnemyDirector, wildlife: WildlifeDirector) -> int:
	var paths: Array[String] = []
	ArenaMonster.prewarm()
	for kind in ArenaMonster.kinds():
		MonsterAwareness.growl(kind)  # synteza warkotu trwa kilkadziesiąt ms, więc nie w trakcie walki
	if director != null:
		for rec: Dictionary in director.records:
			var kind: StringName = rec.get("monster", &"")
			if kind == &"":
				continue
			var config := ArenaMonster.kind_config(kind)
			var script := load(String(config.get("script", ""))) as Script
			if script != null and not script in _models:
				_models.append(script)
			paths.append(String(config.get("model", "")))
	if wildlife != null:
		for rec: Dictionary in wildlife.records:
			var species := WildlifeActor.species_config(rec["species"])
			paths.append(String(species.get("model", "")))
	var fur_species: Dictionary = {}  # ścieżka modelu -> gatunek (futro budowane przy wczytaniu)
	if wildlife != null:
		for rec: Dictionary in wildlife.records:
			fur_species[String(WildlifeActor.species_config(rec["species"]).get("model", ""))] = rec["species"]
	var done: Array[String] = []
	for path: String in paths:
		if path in done or not ResourceLoader.exists(path):
			continue
		done.append(path)
		var scene := load(path) as PackedScene
		if not scene in _models:
			_models.append(scene)
		var model := scene.instantiate() as Node3D
		world.add_child(model)
		model.position = Vector3(0.0, -200.0, 0.0)
		if fur_species.has(path):
			FurCoat.prewarm(model, fur_species[path])
		model.queue_free()
	return done.size()
