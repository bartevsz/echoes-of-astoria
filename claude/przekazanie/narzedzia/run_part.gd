extends SceneTree

## Runner testów headless (Z0.3 — konwencja GUT, obsługuje testy synchroniczne i asynchroniczne z fizyką).
## Uruchamianie: HOME=/tmp/godot_home godot --headless --path . -s res://tests/run_tests.gd

const TEST_DIR := "res://tests"


func _discover_suites() -> Array[String]:
	var files: Array[String] = []
	var dir := DirAccess.open(TEST_DIR)
	if dir == null:
		return files
	dir.list_dir_begin()
	var fname := dir.get_next()
	while not fname.is_empty():
		if not dir.current_is_dir() and fname.begins_with("test_") and fname.ends_with(".gd"):
			files.append(TEST_DIR + "/" + fname)
		fname = dir.get_next()
	dir.list_dir_end()
	files.sort()
	return files


func _initialize() -> void:
	var suites: Array[String] = [OS.get_environment("SUITE")]
	if suites.is_empty():
		printerr("FAIL: brak plików test_*.gd w ", TEST_DIR)
		quit(1)
		return

	await process_frame
	var part := OS.get_environment("PART").split("/")  # "i/n": co n-ty test od i
	var seen := -1
	var total := 0
	var failed := 0
	for path: String in suites:
		var script := load(path) as GDScript
		if script == null or not script.can_instantiate():
			printerr("FAIL: nie można wczytać ", path)
			failed += 1
			total += 1
			continue
		var suite: Object = script.new()
		if "tree" in suite:
			suite.set("tree", self)
		print("== ", path.get_file())
		var root_before := root.get_children()
		var methods := suite.get_method_list()
		for m in methods:
			var mname: String = m["name"]
			if not mname.begins_with("test_"):
				continue
			seen += 1
			if part.size() == 2 and seen % int(part[1]) != int(part[0]):
				continue
			if not OS.get_environment("ONLY").is_empty() and not mname.contains(OS.get_environment("ONLY")):
				continue
			total += 1
			var before: int = suite.failures.size()
			var asserts_before: int = int(suite.get("assertions_count")) if "assertions_count" in suite else -1
			# Losowe krytyki gracza (Koncentracja od 10 = 7%) wyłączone domyślnie, by stare testy dokładnych obrażeń
			# były deterministyczne; testy perków ustawiają PerkCombat.force_rolls same.
			PerkCombat.force_rolls = {"crit": false}
			PerkCombat.rng.seed = 22122026
			CombatInput.ui_block_count = 0
			# Hit-stop wyłączony i czas 1.0 przed każdym testem (testy liczą na dokładny czas fizyki).
			HitStop.reset()
			HitStop.enabled = false
			if suite.has_method("before_each"):
				await suite.call("before_each")
			await suite.call(mname)
			if suite.has_method("after_each"):
				await suite.call("after_each")
			if asserts_before >= 0 and int(suite.get("assertions_count")) == asserts_before and suite.failures.size() == before:
				suite.failures.append("test zakończył się bez wykonania żadnej asercji (możliwy błąd skryptu)")
			if suite.failures.size() > before:
				failed += 1
				print("  FAIL ", mname)
				for i in range(before, suite.failures.size()):
					print("       ", suite.failures[i])
			else:
				print("  ok   ", mname)
		# Sceny i węzły zostawione przez zestaw (np. współdzielony świat) nie przechodzą do następnego.
		Engine.time_scale = 1.0
		Engine.physics_ticks_per_second = 60
		var leftovers := root.get_children().filter(func(n: Node) -> bool: return not n in root_before)
		for n: Node in leftovers:
			n.queue_free()
		if not leftovers.is_empty():
			await process_frame
	print("\n%d/%d testów OK" % [total - failed, total])
	quit(1 if failed > 0 else 0)
