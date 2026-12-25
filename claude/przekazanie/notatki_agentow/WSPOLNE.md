# Wspólne zasady (24.12) — obowiązują każdego agenta
Projekt: /home/bartevsz/echoes-of-astoria (Godot 4.8, brak gita). S=/tmp/claude-1000/-home-bartevsz-echoes-of-astoria/b0166c66-c83b-46f9-90b3-bf1843d34197/scratchpad
Uwagi użytkownika z numerami: `claude/uwagi-2026-12-23.md`. Czytaj też właściwe pliki claude/*.md (enemies.md, hud.md, kierunek-artystyczny-postaci.md).
- Edytuj TYLKO pliki swojej roli (tabela niżej). Potrzebujesz zmiany w cudzym pliku: napisz do jego właściciela przez SendMessage, jeśli znasz jego id, albo podaj w raporcie dokładny fragment. Pliki wspólne (JSON, character_animator.gd, monsters.json) zmieniaj małymi podmianami tekstu w swojej sekcji, po ponownym odczycie; nigdy nie zapisuj całego pliku ze starej kopii.
- `project.godot`, `PROJECT_STATUS.md`, `claude/*.md`, `tests/run_tests.gd`, `scenes/world/world_map.tscn` zmienia tylko koordynator.
- Oryginałów użytkownika nie zapisuj: ~/*.blend, ~/lawka.glb, Untitled.glb, assets/concepts/*, System-walki.xlsx. `data/world/user_sculpt.lock` zostaje. Terenu nie zmieniaj. Nie uruchamiaj build_start_region.gd ani build_world_village_forest.gd.
- Nie kończ procesów, których nie uruchomiono w twojej roli. Zamiast usuwać, przenieś do /home/bartevsz/echoes-archiwum-2026-12-24/ (utwórz). Przed zmianą cudzego lub większego pliku zostaw tam kopię.
- Konflikt projektowy albo własna liczba balansu: `TODO(blocker: Bn)` z puli swojej roli i wpis w raporcie. Bez cichego rozstrzygania sprzeczności, bez atrap i niedokończonych funkcji.
- Tekstury od nowa, normal mapy, gładkie cieniowanie, „realizm w low poly”. Żadnych symboli religijnych. Dźwięki tylko z nagrań już obecnych w projekcie.
- Komentarze i teksty po polsku; liczby w kodzie z kropką, w dokumentach z przecinkiem; o osobach neutralnie. Bez danych użytkownika w zapytaniach do sieci. Niczego nie publikuj.
- Wygląd oceniaj na renderach z gry: z kamery gracza (oczy 1,56 m, FOV 78, oświetlenie world_map), a postać gracza w TPP w oknie postaci. Obejrzyj klatki animacji po kolei (arkusz z kilku faz), nie tylko jedną. Popraw, co źle wygląda, zanim zgłosisz koniec.
## Testy i obciążenie (8 agentów naraz, 12 wątków, ok. 14 GB RAM)
- Najwyżej JEDEN proces Godota lub Blendera naraz na agenta (testy w częściach: 2), `nice -n 15` i `timeout`. Okno tylko na krótkie zrzuty. `HOME=$S/godot_home` dla każdego Godota.
- `$S/czesc.sh <n części> <nazwa testu bez .gd>`; `$S/compile_all.gd` sprawdza kompilację; po nowym class_name lub assecie `godot --headless --path . --import`. `$S/kadry.gd`, `$S/sheet.py` pomagają w renderach. Pracuj w `$S/<rola>/`.
- Napisz testy swoich zmian i uruchom wszystkie zestawy, których dotyczą. Testu nie osłabiaj, żeby przeszedł; jeśli wymaganie się zmieniło, popraw oczekiwanie i opisz to. Pełny zestaw uruchamia koordynator.
- W character_animator.gd biblioteka klipów jest wspólna: `_set_loop()`, klipy budować w `_prebuild_layered_clips()`, bez add_animation/loop_mode w trakcie gry.
## Właściciele plików i pule blockerów
| Rola | Pliki | Blockery |
|---|---|---|
| zamek | scenes/world/fort_castle.tscn, scripts/world/castle_*.gd, scripts/tools/build_castle_scene.gd, data/world/fort_castle_*, tests/*castle* | B250–B251 |
| waz | scripts/ai/monster_wezoludz.gd, assets/models/monsters/wezoludz*, assets/blender/generate_wezoludz.py, sekcja "wezoludz" w data/monsters.json, tests/test_monster_wezoludz.gd | B252–B253 |
| topielec | scripts/ai/arena_monster.gd, monster_*.gd (bez węża), reszta data/monsters.json, scripts/ui/enemy_bars.gd, shader kręgu, generate_monsters.py | B254–B255 |
| zwierzeta | scripts/wildlife/* (bez fish_*), data/wildlife*.json, data/world/world_map_wildlife.json, assets/models/wildlife (bez fish), assets/blender/wildlife* i generate_wildlife.py | B256–B257 |
| (użytkownik) | adrenalina | B258 |
| walka | scripts/combat/{melee_weapon_controller,parry_system,perk_combat,combat_tuning,combat_feedback}.gd, scripts/player/{player_controller,locomotion_state,stamina_system,combat_input}.gd, data/{combat_feel,weapons,perks,abilities}.json, scripts/ui/basic_hud.gd | B260–B263 |
| ai | scripts/ai/enemy_*.gd, ai_*.gd, data/ai_enemies.json | B264–B265 |
| unik | klipy uniku: część uniku w character_animator.gd, assets/blender/behaviour_clips.json i klipy Dodge_*, scripts/player/{head_bob,fpp_camera}.gd | B266–B267 |
| chwyt | postawy TPP i jeden sztylet: weapon_grip_modifier.gd, viewmodel.gd, block_pose_modifier.gd, attack_body_modifier.gd, upper_body_overlay_modifier.gd, transition_smoother.gd, player_body_view.gd, character_window.gd, player_portrait.gd, data/attack_body.json, reszta character_animator.gd i data/anim_map.json, modele broni | B268–B269 |
## Raport końcowy (krótko)
Zmienione pliki; co działa i czym to sprawdzono (wyniki testów, ścieżki arkuszy); co nie działa; blockery z liczbami; dokładne zmiany dla koordynatora.
## Druga tura (24.12, wieczór): najwyżej 4 agentów naraz
- Poprzedni agenci stanęli na limicie w połowie pracy; ich pliki są w projekcie, ich katalogi w $S/<rola>/. Nie zaczynaj od zera: sprawdź, co już działa, i dokończ. Id ze starych zleceń są nieaktualne; do innych ról pisz przez raport.
- Perfect block wrócił (W3a w uwagach): MeleeWeaponController.is_perfect_block_moment(), wynik &"perfect_block". Nie usuwać. Kontra nie wraca.
- Pliki .blend nigdy w katalogu projektu (zatrzymują import), ścieżki bezwzględne w $S/<rola>/.
- Zapisuj skrypty tylko w stanie, który się kompiluje; użytkownik może w każdej chwili uruchomić grę. Długie zestawy dziel na części równoległe (2).
- Odpowiadaj oszczędnie: nie wczytuj wielkich plików w całości, arkusze zdjęć łącz, raport do 30 linii.
