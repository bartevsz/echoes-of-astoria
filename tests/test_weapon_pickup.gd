extends GutTest

## Podnoszenie broni akcją `interact` (F) ze stojaków w test_stage_1a.tscn.
## Regresja: wcześniej brany był pierwszy stojak w zasięgu wg kolejności w scenie,
## więc przy stojakach co 1,5 m gracz dostawał broń z sąsiedniego stojaka.

const STANDS := {
	"WeaponStandDagger": &"dagger",
	"WeaponStandSword1H": &"sword_1h",
	"WeaponStandSword2H": &"sword_2h",
	"WeaponStandAxe": &"axe",
}


func _press_interact() -> void:
	Input.action_press("interact")
	await tree.physics_frame
	await tree.physics_frame
	Input.action_release("interact")
	await tree.physics_frame


func test_interact_picks_up_weapon_in_front_of_player() -> void:
	var stage := (load("res://scenes/test_stage_1a.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(stage)
	await tree.physics_frame
	await tree.physics_frame
	var player := stage.get_node("Player") as PlayerController
	var wc := player.weapon_controller as MeleeWeaponController
	assert_not_null(wc, "kontroler broni obecny")
	if wc != null:
		for stand_name: String in STANDS:
			var stand := stage.get_node(stand_name) as Node3D
			# Gracz 1,2 m przed stojakiem (od strony -X), twarzą do niego.
			player.global_position = Vector3(stand.global_position.x - 1.2, 0.05, stand.global_position.z)
			player.rotation = Vector3(0.0, -PI * 0.5, 0.0)
			await tree.physics_frame
			await _press_interact()
			assert_eq(wc.equipped_weapon_id, STANDS[stand_name], "F przy %s podnosi właściwą broń" % stand_name)

		# Bez patrzenia na żaden stojak (odwrócony plecami) bierze najbliższy.
		var axe := stage.get_node("WeaponStandAxe") as Node3D
		wc.equip_weapon(&"dagger")
		player.global_position = Vector3(axe.global_position.x - 1.0, 0.05, axe.global_position.z - 0.3)
		player.rotation = Vector3(0.0, PI * 0.5, 0.0)
		await tree.physics_frame
		await _press_interact()
		assert_eq(wc.equipped_weapon_id, &"axe", "bez patrzenia: najbliższy stojak")

		# Poza zasięgiem nic się nie zmienia.
		player.global_position = Vector3(0.0, 0.05, 4.0)
		await tree.physics_frame
		await _press_interact()
		assert_eq(wc.equipped_weapon_id, &"axe", "poza zasięgiem broń bez zmian")

	stage.queue_free()
	await tree.process_frame
