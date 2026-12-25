extends GutTest

## Rozmowy na world_map: kadr (złoty podział w polu 5:3, niezasłonięty, jedna strona osi, ostrość na oczach),
## kąt twarzy 20–35°, cała głowa w kadrze, bez postaci postronnych; okno (rozmiar i odstęp w kilku
## rozdzielczościach, ≤3 linie, bez instrukcji), LPM/PPM, brak ciosu po rozmowie,
## po rozmowie atrybuty kamery świata bez zmian.

const SCENE := "res://scenes/world/world_map.tscn"
const PROPS := ["dof_blur_far_enabled", "dof_blur_near_enabled", "dof_blur_amount", "dof_blur_far_distance",
		"dof_blur_near_distance", "auto_exposure_enabled", "auto_exposure_scale", "exposure_multiplier"]
const SIZES := [Vector2i(1152, 648), Vector2i(2560, 1440), Vector2i(1800, 1080), Vector2i(1920, 1080)]


func _frames(n: int) -> void:
	for i in n:
		await tree.physics_frame
		await tree.process_frame


func _mouse(button: MouseButton, pressed: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = pressed
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func _key(code: Key) -> void:
	for pressed: bool in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = pressed
		Input.parse_input_event(e)
		Input.flush_buffered_events()


## Okno: 85% pola 5:3, 5% od dołu, czcionka zwykła 3,35% wysokości, najwyżej 3 linie, żadnych instrukcji.
func _check_window(quest: QuestSynGarbatej, label: String) -> void:
	var box := quest.box
	var area := box.panel.get_viewport_rect().size
	var rect := box.panel.get_global_rect()
	var field := minf(area.x, area.y * 5.0 / 3.0)
	assert_almost_eq(rect.size.x / field, 0.85, 0.005, label + ": szerokość")
	assert_almost_eq((area.y - rect.end.y) / area.y, 0.05, 0.003, label + ": odstęp od dołu")
	assert_almost_eq(rect.get_center().x, area.x * 0.5, 1.0, label + ": wyśrodkowane")
	assert_almost_eq(box.text_label.get_theme_font_size("normal_font_size") / area.y, 0.0335, 0.002, label + ": czcionka")
	assert_eq(box.text_label.get_theme_font("normal_font").resource_path, "res://assets/fonts/NotoSerif-Regular.ttf", label + ": czcionka z projektu, zwykła")
	assert_eq(box.text_label.get_theme_font("italics_font").resource_path, "res://assets/fonts/NotoSerif-Italic.ttf", label + ": kursywa z projektu")
	assert_eq(box.name_label.get_theme_font("font").resource_path, "res://assets/fonts/NotoSerif-Regular.ttf", label + ": imię tą samą")
	assert_true(box.text_label.get_theme_font("normal_font").has_char("ą".unicode_at(0)), label + ": polskie znaki")
	# Pasek bez pustej dolnej części: pod tekstem zostaje mniej niż pół linii i margines.
	var spare := rect.end.y - box.text_label.get_global_rect().position.y - box.text_label.get_content_height()
	assert_lt(spare / area.y, 0.045, label + ": pasek dopasowany do liczby linii")
	assert_le(box.text_label.get_line_count(), 3, label + ": najwyżej 3 linie")
	assert_le(box.text_label.get_content_height(), box.text_label.size.y, label + ": tekst w oknie")
	var texts := box.find_children("*", "Label", true, false).map(func(n: Node) -> String: return (n as Label).text)
	texts.append(box.text_label.get_parsed_text())
	assert_eq(texts.size(), 2, label + ": tylko imię i tekst")
	for t: String in texts:
		for hint: String in ["F —", "F -", "Esc", "dalej", "pomiń"]:
			assert_false(t.contains(hint), label + ": bez instrukcji: " + t)


func _check_shot(quest: QuestSynGarbatej, label: String) -> void:
	var cam := quest.camera
	var s: Vector3 = cam.eyes[cam.speaker].call()
	var l: Vector3 = cam.eyes[cam.listener].call()
	assert_true(cam.shot_clear, label + ": znaleziono niezasłonięty kadr")
	assert_true(cam.is_clear(cam.camera.global_position, s, l), label + ": nadal niezasłonięty")
	var size := cam.camera.get_viewport().get_visible_rect().size
	var px := cam.camera.unproject_position(s)
	var field := minf(size.x, size.y * 5.0 / 3.0)
	var u := (px.x - (size.x - field) * 0.5) / field
	var v := px.y / size.y
	var other_x := cam.camera.unproject_position(l).x
	# Twarz na linii po stronie przeciwnej do słuchacza, w którego mówiący patrzy.
	var right := (s - cam.camera.global_position).cross(Vector3.UP)
	var faces_left := (l - s).dot(right) < 0.0
	assert_almost_eq(u, 0.618 if faces_left else 0.382, 0.03, label + ": złoty podział poziomo (%.3f, słuchacz %.0f)" % [u, other_x])
	assert_almost_eq(v, 0.382 * quest.box.top_fraction(), 0.03, label + ": oczy na 0,382 nad oknem (%.3f)" % v)
	var depth := (s - cam.camera.global_position).dot(-cam.camera.global_basis.z)
	assert_almost_eq(cam.focus_distance(), depth, 0.03, label + ": ostrość na oczach")
	var a := cam.camera.attributes as CameraAttributesPractical
	assert_true(a.dof_blur_far_enabled and a.dof_blur_far_distance >= depth + 0.3, label + ": uszy ostre")
	assert_le(a.dof_blur_near_distance, depth - 0.25, label + ": nos ostry")


## Kąt twarzy, cała głowa nad paskiem i nikt poza rozmówcami w obrazie.
func _check_people(quest: QuestSynGarbatej, world: WorldMapWorld, label: String) -> void:
	var cam := quest.camera
	var lens := cam.camera
	var s: Vector3 = cam.eyes[cam.speaker].call()
	var face: Vector3 = cam.faces[cam.speaker].call()
	var angle := cam.face_angle(lens.global_position, s, face)
	assert_true(angle >= 19.5 and angle <= 35.5, label + ": kąt twarzy %.1f°" % angle)
	var speaker := cam.actors[cam.speaker] as Node3D
	var skel := speaker.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var head := (skel.global_transform * skel.get_bone_global_pose(skel.find_bone("Head"))).origin
	var size := lens.get_viewport().get_visible_rect().size
	var right := lens.global_basis.x
	for p: Vector3 in [s + Vector3.UP * 0.2, head - Vector3.UP * 0.03, s + right * 0.14, s - right * 0.14]:
		var px := lens.unproject_position(p)
		assert_true(px.x > 0.0 and px.x < size.x and px.y > 0.0 and px.y < size.y * quest.box.top_fraction(), label + ": głowa w kadrze %s" % px)
	var meshes := speaker.find_children("*", "MeshInstance3D", true, false)
	assert_true(meshes.any(func(m: Node) -> bool: return (m as MeshInstance3D).layers != 0), label + ": mówiący widoczny")
	var strangers: Array[String] = []
	for n: Node in world.find_children("*", "Skeleton3D", true, false):
		var other := n as Skeleton3D
		if speaker.is_ancestor_of(other) or world.player.is_ancestor_of(other) or not other.is_visible_in_tree():
			continue
		if cam.shot_kind == &"ots" and (cam.actors[cam.listener] as Node).is_ancestor_of(other):
			continue
		var drawn := other.find_children("*", "MeshInstance3D", true, false).any(func(m: Node) -> bool:
			return (m as MeshInstance3D).layers & lens.cull_mask != 0 and (m as MeshInstance3D).is_visible_in_tree())
		if not drawn or other.global_position.distance_to(lens.global_position) > 60.0:
			continue
		for i in other.get_bone_count():
			var at := (other.global_transform * other.get_bone_global_pose(i)).origin
			if lens.is_position_in_frustum(at):
				strangers.append(String(other.get_path()))
				break
	assert_eq(strangers.size(), 0, label + ": postronni w kadrze %s" % str(strangers))


## Kierunek głowy po gestach i spojrzeniu (modyfikator szkieletu widać tylko w chwili skeleton_updated).
var _head_dirs := {}


func _watch_head(node: Node3D, plus_z: bool) -> void:
	var skel := node.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var head := skel.find_bone("Head")
	skel.skeleton_updated.connect(func() -> void:
		var turn := (skel.get_bone_global_pose(head).basis * skel.get_bone_global_rest(head).basis.inverse()).orthonormalized()
		var frame := skel.global_transform.basis.orthonormalized()
		var forward: Vector3 = frame * turn * frame.inverse() * (node.global_basis.z if plus_z else -node.global_basis.z)
		_head_dirs[node] = Vector3(forward.x, 0.0, forward.z).normalized())


## Przez czas kwestii (tekst płynie, gesty): najmniejszy i największy kąt twarzy oraz czy głowa zostaje nad paskiem.
func _sample_head(quest: QuestSynGarbatej, label: String, frames: int) -> Vector2:
	var cam := quest.camera
	var speaker := cam.actors[cam.speaker] as Node3D
	var range_ := Vector2(1000.0, -1000.0)
	var size := cam.camera.get_viewport().get_visible_rect().size
	for i in frames:
		await _frames(1)
		if not _head_dirs.has(speaker):
			continue
		var s: Vector3 = cam.eyes[cam.speaker].call()
		var angle := cam.face_angle(cam.camera.global_position, s, _head_dirs[speaker])
		range_ = Vector2(minf(range_.x, angle), maxf(range_.y, angle))
		var px := cam.camera.unproject_position(s + Vector3.UP * 0.15)
		assert_true(px.x > 0.0 and px.x < size.x and px.y > 0.0 and px.y < size.y * quest.box.top_fraction(), label + ": głowa w kadrze w ruchu %s" % px)
	return range_


func test_shots_window_input_and_restore() -> void:
	tree.root.size = Vector2i(1920, 1080)
	var world := (load(SCENE) as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(world)
	await _frames(20)
	world.enemies.set_enemies_enabled(false)
	var quest := world.get_node("SynGarbatej") as QuestSynGarbatej  # kopia wstawiona na mapę
	assert_eq(world.find_children("*", "QuestSynGarbatej", true, false).size(), 1, "jedno zadanie na mapie")
	var env := world.get_node("WorldEnvironment") as WorldEnvironment
	var attrs := env.camera_attributes
	var before := PROPS.map(func(p: String) -> Variant: return attrs.get(p))
	var player_cam := world.player.fpp_camera.camera
	var cam := quest.camera

	for id: StringName in [&"garbata", &"aleksandr"]:
		tree.root.size = Vector2i(1920, 1080) if id == &"garbata" else Vector2i(1800, 1080)
		var npc := quest.actors[id] as Node3D
		var at := npc.global_position + npc.global_basis.z * 1.6
		world.player.global_position = Vector3(at.x, world.enemies.ground_height(at.x, at.z) + 0.05, at.z)
		await _frames(10)
		var layers := world.find_children("*", "CanvasLayer", true, false).filter(func(n: Node) -> bool:
			return (n as CanvasLayer).visible and not quest.is_ancestor_of(n))
		var hidden_before := _layers(world)
		quest.start_conversation(id)
		for i in 240:
			if quest.phase == QuestSynGarbatej.Phase.TALK:
				break
			await _frames(1)
		assert_eq(tree.root.get_camera_3d(), cam.camera, "kamera rozmowy")
		_head_dirs.clear()
		_watch_head(npc, true)
		_watch_head(quest.ekbert, false)
		var director := quest.get_node("DialogueDirector") as DialogueDirector
		assert_not_null(director.performer(id), "twarz i gesty rozmówcy")
		assert_not_null(director.performer(&"ekbert"), "twarz i gesty Ekberta")
		assert_ne(cam.camera.attributes, attrs, "własne atrybuty, nie świata")
		for n: Node in world.find_children("*", "CanvasLayer", true, false):
			if not quest.is_ancestor_of(n) and (n as CanvasLayer).visible:
				var drawn := n.get_children().filter(func(c: Node) -> bool: return c is CanvasItem and (c as CanvasItem).visible)
				assert_eq(drawn.size(), 0, "w rozmowie bez napisów świata: %s" % n.get_path())

		# Tekst płynie stopniowo; F, spacja i Enter nie przewijają; PPM dokańcza bez przejścia dalej.
		var first := quest.runner.index
		# Powolne pisanie na czas tego sprawdzenia (pierwsze kwestie są krótkie).
		quest.box.chars_per_sec = 2.0
		await _frames(3)
		assert_true(quest.box.is_revealing(), "tekst pojawia się stopniowo")
		for code: Key in [KEY_F, KEY_SPACE, KEY_ENTER]:
			_key(code)
		await _frames(2)
		assert_eq(quest.runner.index, first, "klawisze nie przewijają")
		assert_true(quest.box.is_revealing(), "klawisze nie dokańczają")
		_mouse(MOUSE_BUTTON_RIGHT, true)
		_mouse(MOUSE_BUTTON_RIGHT, false)
		await _frames(2)
		assert_false(quest.box.is_revealing(), "PPM: cała kwestia od razu")
		assert_eq(quest.runner.index, first, "PPM nie przechodzi dalej")
		quest.box.chars_per_sec = 45.0

		var page := 0
		var sides: Array[float] = []
		var last_speaker := &""
		while quest.phase == QuestSynGarbatej.Phase.TALK:
			var label := "%s strona %d (%s, %s)" % [id, page, cam.speaker, cam.shot_kind]
			if cam.speaker != last_speaker and last_speaker != &"":
				assert_lt(cam.focus_progress(), 0.6, label + ": przeostrzenie zaczyna się płynnie")
			last_speaker = cam.speaker
			await _frames(3)
			var window := quest.box.panel.get_global_rect()
			var moving: Vector2 = await _sample_head(quest, label, 150 if page > 0 else 27)
			print("    %s: kąt twarzy w ruchu %.1f–%.1f°" % [label, moving.x, moving.y])
			# W ruchu głowa nigdy nie odwraca się w profil (≤ 35°); gest może na chwilę zwrócić ją prawie na wprost.
			assert_true(moving.x >= 5.0 and moving.y <= 35.5, label + ": twarz w ruchu (%.1f–%.1f°)" % [moving.x, moving.y])
			quest.box.reveal_all()
			await _frames(2)
			_check_shot(quest, label)
			_check_window(quest, label)
			_check_people(quest, world, label)
			assert_eq(quest.box.panel.get_global_rect(), window, label + ": okno nie skacze w trakcie kwestii")
			assert_false((world.get_node("BasicHUD") as CanvasLayer).visible, label + ": HUD schowany")
			if page == 0:
				var base := tree.root.size
				for res: Vector2i in SIZES:
					tree.root.size = res
					await _frames(3)
					quest.box.reveal_all()
					_check_window(quest, "%s %s" % [label, res])
				tree.root.size = base
				await _frames(3)
			# Reguła osi: kamera zawsze po tej samej stronie odcinka Ekbert–rozmówca.
			var e: Vector3 = cam.eyes[&"ekbert"].call()
			var n: Vector3 = cam.eyes[id].call()
			var normal := Vector3(n.x - e.x, 0.0, n.z - e.z).cross(Vector3.UP)
			sides.append(signf((cam.camera.global_position - e).dot(normal)))
			# LPM: następna kwestia; ostatnie kliknięcie zostaje wciśnięte.
			_mouse(MOUSE_BUTTON_LEFT, true)
			await _frames(1)
			page += 1
			if quest.phase == QuestSynGarbatej.Phase.TALK:
				assert_eq(quest.runner.index, first + page, label + ": LPM przechodzi o jedną")
				_mouse(MOUSE_BUTTON_LEFT, false)
		assert_gt(page, 1, "rozmowa ma kilka stron")
		for v in sides:
			assert_eq(v, sides[0], "%s: kamera nie przeskakuje osi" % id)
		await _frames(90)
		assert_true(CombatInput.is_ui_blocked(), "trzymany LPM nie oddaje sterowania (bez ciosu)")
		_mouse(MOUSE_BUTTON_LEFT, false)
		for i in 240:
			if quest.phase == QuestSynGarbatej.Phase.IDLE:
				break
			await _frames(1)
		assert_false(CombatInput.is_ui_blocked(), "po puszczeniu sterowanie wraca")
		assert_false(Input.is_action_pressed("attack_light"), "bez wciśniętego ataku")
		assert_eq(tree.root.get_camera_3d(), player_cam, "wraca kamera gracza")
		_check_layers(world, hidden_before, "po rozmowie z " + id)
		for n: Node in layers:
			assert_true((n as CanvasLayer).visible, "napisy świata wracają: %s" % n.name)
		assert_eq(env.camera_attributes, attrs, "ten sam zasób atrybutów świata")
		assert_eq(PROPS.map(func(p: String) -> Variant: return attrs.get(p)), before, "atrybuty jak przed rozmową")
		assert_eq(player_cam.attributes, null, "kamera gracza bez własnych atrybutów")

	# Przerwanie w środku rozmowy (usunięcie sceny zadania) też przywraca ukryte postacie.
	tree.root.size = Vector2i(1920, 1080)
	var near := quest.actors[&"garbata"] as Node3D
	world.player.global_position = near.global_position + near.global_basis.z * 1.6
	await _frames(5)
	var shown := _layers(world)
	quest.start_conversation(&"garbata")
	for i in 240:
		if quest.phase == QuestSynGarbatej.Phase.TALK:
			break
		await _frames(1)
	await _frames(5)
	quest.free()
	await _frames(3)
	_check_layers(world, shown, "po przerwaniu")
	assert_eq(tree.root.get_camera_3d(), player_cam, "po przerwaniu kamera gracza")
	assert_false(CombatInput.is_ui_blocked(), "po przerwaniu sterowanie wolne")


## Siatki postaci na mapie i ich warstwy (rozmowa je chowa i musi oddać).
func _layers(world: WorldMapWorld) -> Dictionary:
	var out := {}
	for actor: Node in world.find_children("*", "Skeleton3D", true, false):
		for m: Node in actor.find_children("*", "MeshInstance3D", true, false):
			out[m] = (m as MeshInstance3D).layers
	return out


func _check_layers(world: WorldMapWorld, before: Dictionary, label: String) -> void:
	var now := _layers(world)
	var changed := before.keys().filter(func(m: Variant) -> bool: return is_instance_valid(m) and now.has(m) and now[m] != before[m])
	assert_eq(changed.size(), 0, label + ": warstwy postaci przywrócone %s" % str(changed.map(func(m: Node) -> String: return "%s %d->%d" % [m.get_path(), before[m], now[m]])))
