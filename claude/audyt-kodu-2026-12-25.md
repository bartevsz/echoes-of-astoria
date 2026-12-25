# Audyt kodu scripts/ (25.12) - tylko odczyt, nic nie uruchamiano

Animacje i melee_weapon_controller: numery linii z poprawionej kopii (scratchpad/animacje). monster_wezoludz.gd był w trakcie edycji - numery linii z chwili audytu.

## [CRITICAL]

### [CRITICAL] Zwolniony trup potwora w rec["node"] wywraca layout_state() i wyjście z jaskini
- **Lokalizacja:** `scripts/ai/enemy_director.gd` 248 (`layout_state`), 370 (`_advance_waves`); przyczyna w `arena_monster.gd` 608 (`consume`); wywołanie `world/cave_gate.gd` 181 (`leave`)
- **Problem:** `consume()` usuwa potwora z `director.monsters` i robi `queue_free()`, ale nie czyści `records[spawn_record]["node"]`. Potem `var node: Node3D = rec["node"]` przypisuje zwolnioną instancję do typowanej zmiennej (błąd wykonania "Trying to assign invalid previously freed instance"). Stan wejścia: w cave_ghuls (6 ghuli) zabić ghula, odczekać `corpse_sec` 45 s (albo dać go zjeść innemu), wyjść klawiszem F. `leave()` przerywa się przed `_close()`; ściemnienie i teleport - skutek niepotwierdzony uruchomieniem. `_advance_waves` ten sam wzorzec dla potworów w szablonie "Fala". Test `test_world_fort_cave.gd` wychodzi bez zjedzonych trupów.
- **Poprawka:** w `consume()` / nowej metodzie reżysera wyzerować `rec["node"]`; w obu miejscach czytać jako `Variant` i sprawdzać `is_instance_valid`.

### [CRITICAL] Podwójne PD za potwora zabitego ogniem, lodem, krwawieniem lub wybuchem
- **Lokalizacja:** `scripts/ai/arena_monster.gd` 528 (`apply_status_damage`) razem z `combat/status_effects.gd` 213 (`_deal`) i `combat/perk_combat.gd` 230 (`explode`)
- **Problem:** `ArenaMonster.apply_status_damage` sam woła `PerkCombat.on_target_killed`, a wywołujący po powrocie woła go drugi raz. `on_target_killed` (298) nie ma strażnika. Stan: perk żywiołu, potwór ginie od tyknięcia DoT. Wrogowie ludzcy i zwierzęta nie są dotknięci.
- **Poprawka:** usunąć wywołanie z `arena_monster.gd` (inne ścieżki już je mają).

### [CRITICAL] find_bone() bez sprawdzenia < 0 (niepotwierdzone - brak modelu bez tych kości)
- **Lokalizacja:** `animation/character_animator.gd` 680 (`_tick_evade_lift`, co klatkę); `animation/evade_clips.gd` 102/106/151; `ai/enemy_footwork.gd` 163, 203-205; `animation/fpp_free_hand.gd` 53, 100; `animation/tpp_arm_solver.gd` 49-63; `ai/monster_wezoludz.gd` 141 (indeks -1 trafia potem do `get_bone_global_pose` w `marker_position`, 174)
- **Problem:** przy szkielecie bez tej kości (podmiana modelu/retarget) błąd indeksu co klatkę. Na obecnych rigach nie ma wejścia, które to wywoła.
- **Poprawka:** `if i < 0: return/continue`, a dla wężoluda nie dodawać markera z bone < 0 (jak `arena_monster.gd`).

### [CRITICAL] Indeks [0] wyniku find_children bez kontroli (niepotwierdzone - zależy od assetu)
- **Lokalizacja:** `world/npc_actor.gd` 66; `world/village_npcs.gd` 40 + `setup` (load modelu bez sprawdzenia null)
- **Problem:** model bez AnimationPlayer lub brak pliku = crash przy stawianiu mieszkańców.
- **Poprawka:** sprawdzić `is_empty()` / `null`, `push_error` i pominąć postać.

## [PERF]

### [PERF] WeaponGrip: iteracyjny solver chwytu co klatkę dla każdej uzbrojonej postaci
- **Lokalizacja:** `animation/weapon_grip_modifier.gd` 891 (`_place_hand`), 929-942, 984 (`_swing_second`)
- **Problem:** na klatkę i postać: do 2 iteracji x 6 parametrów x 2 kierunki (ok. 24 wywołań `_cost`) na każdą dłoń, a przy chwycie oburącz z `left_swing_deg` dodatkowo 17 x 7 = 119 wywołań. Nie widać wyłączenia przy dalekim LOD ani uśpieniu (`set_update_rate` dotyczy tylko AnimationPlayer). Czy silnik wywołuje modyfikator co klatkę przy 8 Hz animacji - niepotwierdzone (zmierzyć).
- **Poprawka:** przy dalekim LOD `active = false` lub liczyć co N klatek i używać `_state`; `_swing_second` tylko przy zmianie pozy broni.

### [PERF] _finger_cache per postać zamiast static
- **Lokalizacja:** `animation/weapon_grip_modifier.gd` 67, 460, 630 (`_close_hand`)
- **Problem:** `_fist_fingers` + iteracyjny `_fist_thumb` liczone osobno dla każdego NPC i każdego nowego klucza (pochylenie zaokrąglane do 2 stopni), w trakcie walki - przycięcia rosnące z liczbą NPC.
- **Poprawka:** `static var` z kluczem rozszerzonym o model broni, rig i third_person (jak `_radii`).

### [PERF] Potwory bez LOD i z alokacjami co klatkę fizyki
- **Lokalizacja:** `ai/arena_monster.gd` 1017 (`_move`: `get_nodes_in_group` co klatkę, O(n^2)), `_animate` (nowe słowniki póz co klatkę), `ai/monster_gait.gd` 167 (promienie pod stopy); `ai/enemy_director.gd` 879 (`_update_lod` obejmuje tylko ludzi)
- **Problem:** każdy aktywny potwór (aktywacja 110 m, zwolnienie 150 m; w zamku 7 wężoludzi w danych, na mapie 8) liczy pełny AI, ruch i nogi niezależnie od odległości. Wężolud ma tylko własny `_far` (>20 m od celu).
- **Poprawka:** uśpienie daleko jak u ludzi; separacja w reżyserze co 0,1 s; reużywać słowniki pozy.

### [PERF] find_bone i sklejanie nazw kości co klatkę
- **Lokalizacja:** `combat/block_pose_modifier.gd` 230 (`_process_modification`: UpperChest, LeftHand, 15+ kości palców), 339 (`solve_arm`), 400 (`_pose_fingers`, ok. 36 wyszukiwań); `animation/fpp_free_hand.gd` 62, 100, 173 (ok. 25 na klatkę, gracz); `animation/character_animator.gd` 671, 680
- **Problem:** co klatkę, dla gracza i dla każdej postaci z aktywną gardą.
- **Poprawka:** cache indeksów przy zmianie szkieletu (wzór: `crossbow_fpp_modifier._bone`).

### [PERF] TransitionSmoother czyta wszystkie kości z palcami co aktualizację
- **Lokalizacja:** `animation/transition_smoother.gd` 162-231
- **Problem:** ~wszystkie kości (z palcami) x każda bliska postać na klatkę, także gdy nie trwa przejście (`_prev[i] = q`). Daleki LOD jest pomijany.
- **Poprawka:** trzymać listę `_body` do zapisu; palce tylko, gdy potrzebne.

### [PERF] Alokacje w WildlifeFeet
- **Lokalizacja:** `wildlife/wildlife_feet.gd` 146 (`h`), 213 (`poses` + 4 tablice)
- **Problem:** ok. 6 tablic na zwierzę na aktualizację animacji (do 28 zwierząt, bliskie co klatkę).
- **Poprawka:** pola klasy reużywane między klatkami.

### [PERF] Kusznik: _apply_aim_pose i _emit_ranged_state co klatkę fizyki
- **Lokalizacja:** `combat/melee_weapon_controller.gd` `_apply_aim_pose` (ok. 1403), `_emit_ranged_state` (ok. 1595)
- **Problem:** na kusznika na klatkę: do 5 `has_clip`, kilka konwersji String i nowa tablica stanu.
- **Poprawka:** cache nazw klipów przy wyposażeniu broni; porównywać pola zamiast tablicy.

## [ARCH]

### [ARCH] Dostęp do prywatnych pól i metod obcych klas
- **Lokalizacja:** `ai/enemy_awareness.gd` 82-297 (kilkanaście: `_find_player`, `_set_brain`, `_wake_up`, `_since_seen`, `_spotted_once`, `_style_idle`); `animation/crossbow_fpp_modifier.gd` 75 (`get("_right_weapon_node")`); `ai/enemy_combatant.gd` 584, 959 (`wc._fire_recover`); `audio/telegraph_audio.gd` 232 (`_charge_elapsed`); `ai/enemy_director.gd` 315 (`m._poise`); `ai/monster_gait.gd` 399 (`_cur_pose`); `ai/monster_calm.gd` 268 (`o.calm._spot`); `ai/monster_post.gd` 79; `world/cave_gate.gd` 171 i `castle_grounds.gd` (`director._ui`); `world/pentagram_room.gd` 192 i `training_arena.gd` 717 (`director._release`)
- **Poprawka:** publiczne, typowane metody i właściwości.

### [ARCH] weapon_controller typu Node + .call("...")
- **Lokalizacja:** `player/player_controller.gd` 71, 142-576; `ui/basic_hud.gd` 547-550; `animation/crossbow_fpp_modifier.gd` 58-148
- **Poprawka:** typ `MeleeWeaponController` i bezpośrednie wywołania (literówka wyjdzie przy parsowaniu).

### [ARCH] Ręczne zbieranie czasu w _process dla modyfikatorów szkieletu
- **Lokalizacja:** `combat/block_pose_modifier.gd` 134/230, `animation/transition_smoother.gd` 141/162, `animation/crossbow_fpp_modifier.gd` 57/103
- **Problem:** waga liczona w innym kroku niż poza; przy `influence` < 1 i ręcznym przestawianiu węzłów ryzyko rozjazdu.
- **Poprawka:** `_process_modification_with_delta`.

### [ARCH] Zduplikowane IK
- **Lokalizacja:** `combat/block_pose_modifier.gd` 339-399 (`solve_arm`, `_aim_bone`) obok `animation/skeleton_ik_util.gd`; `ai/enemy_footwork.gd` 202; `animation/tpp_arm_solver.gd`; `ai/monster_gait.gd`
- **Poprawka:** wspólne funkcje w `SkeletonIKUtil`.

### [ARCH] Magiczne maski i warstwy kolizji
- **Lokalizacja:** `1`, `4`, `1 | 4` w `ai/enemy_combatant.gd`, `arena_monster.gd`, `enemy_director.gd`, `monster_*.gd`, `wildlife/wildlife_actor.gd`, `wildlife_director.gd`, `combat/melee_weapon_controller.gd`, `player/player_controller.gd` (get_aim_point), `world/castle_door*.gd`, `seat_point.gd`; `player/fpp_camera.gd` 283-300 nie ustawia maski wcale (kamera zderza się ze wszystkimi warstwami, poza exclude)
- **Poprawka:** jedna klasa `PhysicsLayers` ze stałymi WORLD/ENEMY/INTERACT.

### [ARCH] Migotanie świateł skopiowane w kilku miejscach
- **Lokalizacja:** `world/flicker_light.gd`, `island_landmarks.gd` 60, `terra_incognita_terrain.gd` 222, `world_dressing.gd` 120 (tu jako jedyna kopia bez `is_instance_valid`)
- **Poprawka:** jeden komponent; przy okazji odcięcie po odległości.

## Zakres
Czytane fragmentami (gorące ścieżki): ai, combat, animation, wildlife, player, część world i ui. Tylko grepem: tools/, dev/, większość world/ (generatory), ui (character_window, perk_tree_view, world_map_overlay), audio. Pominięte: quests/ (w edycji), shaders/.
