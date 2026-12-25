extends GutTest

## Regresja: po wyczerpaniu staminy ładowaniem ciężkiego ataku (automatyczny cios, sekcja 3.2)
## stamina musi się regenerować po REGEN_DELAY_DEPLETED. Wcześniej StaminaSystem zostawał w stanie ładowania i regeneracja stała.


func test_stamina_regenerates_after_heavy_charge_depletes_it() -> void:
	var stage := (load("res://scenes/test_stage_1a.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(stage)
	await tree.physics_frame
	var player := stage.get_node("Player") as PlayerController
	var stam := player.stamina
	var wc := player.weapon_controller as MeleeWeaponController

	Input.action_press("attack_heavy")
	# 22.12: 200 staminy / koszt ładowania na sekundę + zapas 1 s.
	var hold_sec := StaminaSystem.MAX_STAMINA / StaminaSystem.COST_HEAVY_CHARGE_PER_SEC + 1.0
	for i in int(hold_sec * 60):
		await tree.physics_frame
	Input.action_release("attack_heavy")
	await tree.physics_frame

	assert_almost_eq(stam.current, 0.0, 1e-4, "ładowanie wyczerpało staminę")
	assert_false(wc.is_charging_heavy(), "cios wykonany automatycznie")
	assert_false(stam._charging_heavy, "StaminaSystem nie jest już w stanie ładowania")

	for i in int((StaminaSystem.REGEN_DELAY_DEPLETED + 1.5) * 60):
		await tree.physics_frame
	assert_gt(stam.current, 5.0, "po odliczaniu od wyczerpania stamina rośnie")

	stage.queue_free()
	await tree.process_frame
