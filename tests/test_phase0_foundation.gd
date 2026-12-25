extends GutTest

## Testy Fazy 0 (Z0.1, Z0.2, Z0.3): struktura projektu, InputMap, scena główna.

const REQUIRED_ACTIONS := [
	"move_forward",
	"move_backward",
	"move_left",
	"move_right",
	"jump",
	"interact",
	"toggle_cursor",
	"attack_light",
	"attack_heavy",
	"dodge",
	"zmiana_broni",
]


func test_project_directories_and_main_scene() -> void:
	for dir_path in ["res://scenes", "res://scripts", "res://data", "res://tests", "res://assets"]:
		assert_true(DirAccess.dir_exists_absolute(dir_path), "brak katalogu %s" % dir_path)
	var main_scene := String(ProjectSettings.get_setting("application/run/main_scene", ""))
	assert_false(main_scene.is_empty(), "brak ustawionej sceny głównej")
	assert_true(ResourceLoader.exists(main_scene), "scena główna nie istnieje: %s" % main_scene)


func test_input_map_actions_configured() -> void:
	for act: String in REQUIRED_ACTIONS:
		assert_true(InputMap.has_action(act), "brak akcji InputMap: %s" % act)
	# B14: zmiana_broni to placeholder bez przypisanego klawisza.
	assert_eq(InputMap.action_get_events("zmiana_broni").size(), 0, "zmiana_broni placeholder bez klawisza (B14)")
	# Pozostałe akcje mają przypisane zdarzenia wejściowe.
	for bound_act in ["move_forward", "move_backward", "move_left", "move_right", "jump", "interact", "toggle_cursor", "attack_light", "attack_heavy", "dodge"]:
		assert_gt(float(InputMap.action_get_events(bound_act).size()), 0.0, "akcja %s ma przypisany przycisk" % bound_act)


func test_sprint_action_removed_22_12() -> void:
	# Decyzja użytkownika 22.12: sprint całkowicie usunięty z gry.
	assert_false(InputMap.has_action("sprint"), "brak akcji sprint w InputMap")
	assert_false(ProjectSettings.has_setting("input/sprint"), "brak akcji sprint w project.godot")
