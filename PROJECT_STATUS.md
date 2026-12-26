# Echoes of Astoria — stan projektu

> **Stan na:** 2026-12-25, po 13:20. Najnowszy stan opisuje pierwszy wpis dziennika zmian (sekcja 12); starsze sekcje mogą być nieaktualne w tematach, które ten wpis wymienia.
> **Silnik:** Godot 4.8 (Forward+, Vulkan), fizyka Jolt, GDScript, dodatek Terrain3D 1.1.0
> **Scena główna:** `res://scenes/world/world_map.tscn` (wg `project.godot`)
> **Testy:** pełny przebieg 25.12 ok. 1:30: 662/683 (96 zestawów); po nim poprawiono 3 zestawy (8 testów mierzyło za wcześnie lub po nazwie), zostaje 13 znanych błędów. Pełnego przebiegu po zmianach nie powtórzono.
>
> Dokument opisuje to, co faktycznie jest w plikach projektu i co zostało sprawdzone: kod, dane, sceny, testy, raporty agentów i rendery kontrolne. Polecenia, które nie mają pokrycia w kodzie, są oznaczone jako niezrealizowane. Repozytorium git istnieje od 25.12.2026, więc historia zmian w sekcji 12 pochodzi z raportów i dat plików.

## Spis treści

1. [Podsumowanie](#1-podsumowanie)
2. [Wykonane prace](#2-wykonane-prace)
3. [Wprowadzone ulepszenia i poprawki](#3-wprowadzone-ulepszenia-i-poprawki)
4. [Systemy i mechaniki](#4-systemy-i-mechaniki)
5. [Praca agentów AI](#5-praca-agentów-ai)
6. [Testy](#6-testy)
7. [Problemy i błędy](#7-problemy-i-błędy)
8. [Prace w toku](#8-prace-w-toku)
9. [Plany na przyszłość](#9-plany-na-przyszłość)
10. [Blokery i placeholdery](#10-blokery-i-placeholdery)
11. [Mapa projektu](#11-mapa-projektu)
12. [Dziennik zmian](#12-dziennik-zmian)

## Jak czytać i aktualizować ten dokument

| Znacznik | Znaczenie |
|---|---|
| ✅ | Ukończone i sprawdzone testem automatycznym |
| ☑️ | Ukończone, sprawdzone ręcznie albo na renderze (bez testu automatycznego) |
| 🟡 | Częściowo ukończone |
| 🔄 | W toku |
| ⬜ | Niezrealizowane |
| ⛔ | Zablokowane: brak decyzji lub danych (numer blokera `Bn` w sekcji 10) |

Po każdym etapie prac:

- [ ] Uruchom testy (sekcja 6.1) i wpisz wynik w nagłówku oraz w sekcji 6.2.
- [ ] Przenieś pozycje między statusami w sekcjach 2, 8 i 9. Nie oznaczaj ✅ bez testu ani ☑️ bez sprawdzenia; w kolumnie „Weryfikacja” wpisz, czym sprawdzono.
- [ ] Zaktualizuj tabelę blokerów (sekcja 10). Nowy bloker dostaje kolejny wolny numer (ostatni zajęty: B34; B26 i B27 przydzielone agentom zwierząt, B28 agentowi jaskini, B32–B34 agentom animacji).
- [ ] Zmiany w `project.godot` dopisz w sekcji 4.14.
- [ ] Dopisz wpis na górze dziennika zmian (sekcja 12): data, co, kto (agent), jak sprawdzono.

---

## 1. Podsumowanie

Co działa po uruchomieniu gry (scena główna):

- **Gracz w widoku FPP:** od 23.12 nowa postać wojownika (`player.glb`, wcześniej manekin UAL 1) z ukrytą głową chodzi, biega (sprint usunięty 22.12, ruszanie i hamowanie płynne), skacze, robi uniki (Alt) i przewroty (2× Alt). Stamina 200. Kamera podąża za unikiem i przewrotem, buja się w rytm kroków i nie wchodzi w ciało.
- **Walka bronią białą:** sztylety w obu dłoniach, miecz 1H, miecz 2H i topór, wybierane klawiszami 1–4. Lekki atak LPM ma 5 losowych wariantów na broń. Ciężki atak PPM wymaga ładowania i ma warianty. Sztylet ma serię 4 pchnięć, a parry działa oknem czasowym, bez klawisza. Do tego hitstop, czerwony błysk i dźwięki trafień.
- **Kusza (22.12):** broń dystansowa gracza i przeciwników pod klawiszem 5. LPM strzela, PPM trzymany celuje (zoom do FOV 50°, mniejszy rozrzut, wolniejszy ruch), R albo automat przeładowuje (2,2 s). Bełty lecą z opadem, wbijają się w świat, trafiają przez wspólny kontrakt `take_hit` i nie da się ich sparować. Model PBR `crossbow.glb` i klipy FPP/TPP. Statystyki to placeholdery (B25).
- **Świat:**
  - wyspa Terra Incognita 2048 × 1151,5 m na Terrain3D, z 48 lokacjami z kodami i mapą pod klawiszem M;
  - zabudowa zastępcza, budowle modułowe ze światłami, rekwizyty, roślinność przyziemna i obiekty krajobrazu z pocztówek;
  - woda, niebo z chmurami i gwiazdami, wilgoć terenu sterowana maską.
- **Życie świata:** 116 mieszkańców w 19 osadach, dźwięki kroków zależne od podłoża i świst broni.
- **Przeciwnicy AI „Rush” (nowe; wartości B19 i B21 zatwierdzone 22.12):** 420 przeciwników rozmieszczonych na całej mapie, do 64 aktywnych naraz. Używają tych samych komponentów co gracz: ruchu, animatora, broni, obrażeń i śmierci. Losują jedną z 5 broni, w tym kuszę. Mają te same lekkie i ciężkie ciosy, uniki i przewroty co gracz, z tą samą staminą 200 i kosztami (22.12). Przełącznik F7, nieśmiertelność F8.
- **Zwierzęta (22.12):** czarny wilk, jeleń, ryś, niedźwiedź, koza — 190 zwierząt na mapie, AI gatunkowe, polowanie bronią białą i kuszą, oskórowanie F i trofea (sekcja 2.14). Modele 13–15 tys. trójkątów z teksturami 2048² i klipami (m.in. kłus i wycie wilka, skradanie rysia, stawanie na tylnych łapach z rykiem niedźwiedzia) dostarczone 22.12 ok. 18:10.
- **Jaskinia J-17 (22.12):** wejście z terenu przez dziury w Terrain3D, tunel ok. 31 m, komora główna ok. 23 × 21 m z oczkiem wody i ogniskiem, korytarz, legowisko; kolizje, 14 świateł, nawigacja AI, kroki na kamieniu (sekcja 2.7).
- **Sceny pomocnicze:**
  - `scenes/test_stage_1a.tscn`: arena z manekinami i stojakami broni;
  - `scenes/world/npc_stress_test.tscn`: test obciążenia tłumem NPC.

| Element | Stan plików |
|---|---|
| Skrypty GDScript (`scripts/`) | 39 plików, ok. 13,3 tys. wierszy (22.12, 16:30) |
| Sceny (`scenes/`) | 9 |
| Testy | 33 zestawy, 204 testy (22.12, 20:10) |
| Modele `.glb` | 5 broni (z kuszą), 18 rekwizytów, 13 budowli, 5 obiektów krajobrazu, rig postaci, 3 manekiny wrogów, skały Terrain3D |
| Tekstury terenu | 18 zestawów PBR w `assets/textures/terrain_v2/`, 13 warstw Terrain3D w użyciu |
| Lokacje | 48 (M-01–M-12, Z-01–Z-06, J-01–J-30) |
| Akcje InputMap | 25 |

---

## 2. Wykonane prace

### 2.1 Fundament (faza 0)

| ID | Funkcja | Status | Gdzie | Weryfikacja |
|---|---|---|---|---|
| Z0.1 | Projekt Godot 4.8, Vulkan Forward+, katalogi `scenes/ scripts/ data/ tests/ assets/` | ✅ | `project.godot` | test_phase0_foundation |
| Z0.1 | Eksport Linux | 🟡 | `export_presets.cfg` (preset „Linux”, filtr wyklucza paczki źródłowe) | eksportu nie uruchamiano w tej sesji |
| Z0.2 | InputMap: logika odwołuje się tylko do nazw akcji | ✅ | `project.godot`, `scripts/player/combat_input.gd` | test_phase0_foundation |
| Z0.2 | Klawisz zmiany broni `zmiana_broni` | ⛔ B14 | akcja istnieje bez klawisza; zastępczo działają 1–5 | — |
| Z0.3 | Testy headless jednym poleceniem, z kodem wyjścia | ✅ | `tests/run_tests.gd`, `tests/gut_test.gd` (własny runner w konwencji GUT) | 116/116 |

### 2.2 Dane i formuły walki (faza 1)

| ID | Funkcja | Status | Gdzie | Weryfikacja |
|---|---|---|---|---|
| Z1.1 | DMGₙ = A × B + Cₙ; B = 1 + (3·STR + 2·U) / 384; Cₙ = K × (n − 1), K = S / √AS (23.12: √AS na krótko porzucony i przywrócony) | ✅ | `scripts/combat/combat_formulas.gd` | test_combat_formulas |
| Z1.2 | DamageCache: przeliczenie tylko przy zmianie broni lub progresji | ✅ | `combat_formulas.gd`, `melee_weapon_controller.gd` | test_combat_formulas |
| Z1.3 | Combo n: reset przy innym celu; chybiony timing daje 0,5 bazy (B13); seria sztyletu dodaje +1 na cios | ✅ | `ComboTracker` w `combat_formulas.gd` | test_combat_formulas |
| Z1.4 | 4 bronie jako dane, U 0–100 osobno dla 1H i 2H | ✅ | `data/weapons.json`, `weapon_database.gd` | test_combat_formulas |
| Z1.5 | Tabela HP z `skala-hp.csv` (bohater 1–60, wróg 1–30) | ✅ | `data/hp_table.json`, `hp_scaling.gd`, `hp_table_generator.gd` | test_combat_formulas |
| Z1.6 | Aktualizacja System-walki.xlsx do wersji √AS | ⬜ | arkusza nie ma w repozytorium (usunięty razem ze starą wersją 21.12); jest CSV porównawczy `data/symulacje_porownanie.csv` | — |
| Z1.7 | Progresja: zastąpiona 22.12 przez Zdolności.md (7 zdolności 10–70, poziomy 1–50, 5 pkt nauki za awans, bez kreacji) — sekcja 2.15 | ✅ | `character_progression.gd`, `data/abilities.json` | test_combat_formulas, test_progression_perks; O19 rozstrzygnięte nazwami zdolności |

### 2.3 Gracz, ruch i kamera (faza 2)

| ID | Funkcja | Status | Gdzie | Weryfikacja |
|---|---|---|---|---|
| Z2.1 | Stany idle, walk, run, jump, fall (sprint usunięty 22.12); płynne przyspieszanie i hamowanie; ruch względem kamery | ✅ | `player_controller.gd`, `locomotion_state.gd` | test_phase2_locomotion_stamina |
| Z2.2 | Kamera FPP z kolizją ze ścianami | ✅ | `fpp_camera.gd` | test_phase2_locomotion_stamina |
| Z2.3 | Unik i przewrót z nietykalnością (unik: 1/3 czasu, przewrót: 0 — wartości tymczasowe, O18); wyciąganie i chowanie broni | ✅ | `locomotion_state.gd`, `data/anim_map.json` (`evade_iframes`) | test_phase2_locomotion_stamina |
| Z2.4 | Obrażenia od upadku (próg 2 m) | ⬜ | istnieje tylko sygnał `fall_landed(height)` (kamera, dźwięk lądowania) | — (faza 4) |
| Z2.5 | Stamina 200, +25/s po 2 s bez akcji (3,5 s po wyzerowaniu), koszty B13 obniżone 22.12 | ✅ | `stamina_system.gd` | test_phase2_locomotion_stamina, test_stamina_regen_after_depletion |
| — | Head bob: rytm kroków, przechył, ugięcie przy lądowaniu | ✅ | `head_bob.gd`, `fpp_camera.gd` | test_head_bob (8) |
| — | Głowa i szyja ukryte w FPP (O15) | ✅ | `head_hider_modifier.gd` | test_fpp_head_hidden |
| — | Kamera podąża za głową w uniku; w przewrocie pełny obrót 360°, ciało ukryte na czas obrotu | ✅ | `fpp_camera.gd` (`update_evade_follow`), `player_controller.gd` | test_camera_evade_follow (4) |
| — | Patrzenie w dół bez wchodzenia kamery w ciało (przesunięcie obiektywu) | ✅ | `fpp_camera.gd` (`look_down_lens_shift`) | test_head_bob, render |
| — | Podnoszenie broni ze stojaka klawiszem F | ✅ | `melee_weapon_controller.gd` (`find_pickup_target`) | test_weapon_pickup |
| — | Wybór broni klawiszami 1–5 (5 = kusza, 22.12) | ✅ | `player_controller.gd`, `melee_weapon_controller.gd` | test_weapon_slot_keys (1–4), test_crossbow (5) |

### 2.4 Walka wręcz (faza 3)

| ID | Funkcja | Status | Gdzie | Weryfikacja |
|---|---|---|---|---|
| Z3.2 | Hitboxy aktywne tylko w oknach animacji (`hit_windows`) plus stożek zasięgu 2,35 m | ✅ | `melee_weapon_controller.gd`, `character_animator.gd` | test_phase3_melee_parry_mannequins |
| Z3.3 | Parry: okno 150–250 ms bez klawisza; nagroda: krytyk ×2, hitstop 0,08 s, nietykalność 0,35 s, odrzut (B12) | ✅ | `parry_system.gd` | test na klatkach fizyki |
| Z3.4 | Manekiny: lekki (odlot, trafia innych), średni (ślizg), ciężki (stagger) | ✅ | `enemy_mannequin.gd`, `data/enemies.json` | test_phase3_melee_parry_mannequins |
| Z3.5 | Hitstop 45/60 ms (czas spowolniony do 0,08, koniec liczony zegarem rzeczywistym), czerwony błysk w miejscu trafienia (złoty przy parry; to także propozycja Z3.6 z podziału prac), syntetyczne dźwięki trafień | ✅ | `combat_feedback.gd`, `shaders/hit_flash.gdshader` | test_phase3_*, test_feedback_audio_cleanup |
| Z5.4 | HUD: HP, stamina, combo, pasek ładowania (zrobione w fazie 3; w nazwach testów `z3_6`) | ✅ | `basic_hud.gd` | test_phase3_hud |
| — | Ciężki atak: ładowanie min. 0,45 s ze zwrotem staminy, automatyczny cios przy 0 staminy; topór od góry; pchnięcia mieczy; seria 4 ciosów sztyletem | ✅ | `melee_weapon_controller.gd` | test_phase3_melee_parry_mannequins |

### 2.5 Animacje

| Funkcja | Status | Gdzie | Weryfikacja |
|---|---|---|---|
| Rig manekina UAL 1 retargetowany na SkeletonProfileHumanoid; klipy z generatora Blendera i pakietu standardowego | ✅ | `assets/models/character_rig_clips.glb`, `assets/blender/generate_stage1a_assets.py`, `assets/retarget/quaternius_ual1_bone_map.tres` | test_player_character |
| Lekkie ataki: 5 wariantów na broń (sztylet: 3 dla prawej i 2 dla lewej ręki), losowane bez powtórzenia 2 ostatnich, rozrzut tempa ±5%, przejście 0,1 s | ✅ | `data/anim_map.json` (`attack_variants`), `character_animator.gd` | test_combat_clip_directions |
| Ciężkie ataki z wariantami (np. „uderzenie z innego kąta”): miecz 1H 4, miecz 2H 4, topór 4, sztylet 3 | ✅ | `anim_map.json` (`hit_windows`) | test_combat_clip_directions |
| Warstwa tułowia: nogi z klipu ruchu, tułów i ręce z postawy broni | ✅ | `character_animator.gd` (`get_upper_body_layered_clip`) | test_combat_clip_directions |
| Postawy FPP broni, poprawione chwyty, topór ostrzem do przodu, sztylety dźgają | ✅ / ☑️ | `anim_map.json` (`hand_mount_offset`, `forward_blade_axis`) | test_phase2 (chwyty), rendery |
| Uniki w 4 kierunkach, `Roll_FPP`, wyciąganie i chowanie broni, kontra parry, trafienie, `Death01` | ✅ | `anim_map.json` (`locomotion_clips`) | test_player_character |
| Tryb TPP dla przeciwników: głowa widoczna, postawa `tpp_idle_clip`, reakcje, LOD animacji | ✅ | `character_animator.gd` (`third_person`, `play_reaction`, `set_update_rate`), `anim_map.json` (`tpp_idle_clip`, `reactions` dla każdej broni) | test_enemy_ai, test_tpp_enemy_clips (3) |
| Klipy kuszy: postawa, celowanie, strzał, przeładowanie (FPP i TPP), 4 reakcje, 3 śmierci (15 klipów; rig ma 137 animacji) | 🟡 | `anim_map.json` (`weapons.crossbow`, `reload_events`), `character_rig_clips.glb` | test_crossbow; FPP sprawdzone przez agenta animacji; w TPP dłoń przy przeładowaniu sięga 15 cm za krótko — poprawka w toku |

### 2.6 Bronie i modele postaci

| Funkcja | Status | Gdzie | Weryfikacja |
|---|---|---|---|
| 4 modele broni z teksturami PBR „prawdziwa stal”: ciemna stal, stal ostrza, patynowany brąz, skóra, ciemne drewno; punkty `GripRight`/`GripLeft`, `BladeBase`/`BladeTip` | ✅ | `assets/models/{dagger,sword_1h,sword_2h,axe}.glb`, `assets/blender/generate_weapons_v2.py` | test_phase2 (chwyty, ostrze topora), rendery |
| Gładkie cieniowanie broni: progi 61°/30°, ważone normalne, tangensy | ☑️ | `generate_weapons_v2.py` | render |
| Postać gracza: manekin UAL 1 (tekstury kolczugi i szytej skóry) | ⬜ zastąpione 23.12 | `character_rig_clips.glb` | test_player_character |
| Nowa postać gracza (23.12): bezimienny, zmęczony wojną wojownik w przeszywanicy, kolczudze i skórze, z rękawicami, karwaszami i asymetrycznym lewym naramiennikiem; jednolita bryła (voxel remesh, decymacja, wypalone normalne, AO i malowanie), ten sam szkielet 53 kości, LOD; ręce FPP 8 748, ciało 6 084, głowa 3 000 trójkątów; podmiana siatek tylko na rigu gracza (`PlayerAppearance`), NPC i `character_rig_clips.glb` bez zmian; GPU do ok. +0,2 ms (B160) | ✅ | `assets/models/player/player.glb`, `assets/blender/generate_player.py`, `human_base.py`, `scripts/player/player_appearance.gd`, `materials/player/`, `assets/textures/player/`, `character_animator.gd`, `shaders/fpp_viewmodel_body.gdshader` | test_player_model 7/7; twarz z bliska gładka, fasety na palcach i głowie, rękawice ciemne |
| Biblioteka zbroi (23.12): 7 proceduralnych materiałów (kute żelazo, czerniona stal, zużyta płyta, kolczuga, zaśniedziały brąz, mosiądz, stare złoto) | ✅ | `materials/armor/` (README), `data/materials/armor_palette.json`, `scripts/world/armor_materials.gd`, `assets/textures/armor/` | test_armor_library 2/2 |
| Zamiana postaci na „low poly girl” | ⬜ wycofana | na prośbę użytkownika wrócił manekin; kopie w `assets/` usunięte, pliki paczki nadal leżą w katalogu głównym | test_feedback_audio_cleanup (usunięte pliki) |
| Kusza: model PBR (1470 trójkątów, 7 materiałów z istniejących tekstur broni), węzły GripRight/GripLeft/BoltNock/Muzzle/ButtPlate/Bolt/StringDrawn/StringRest, osobne Nut i TriggerLever | ✅ / ☑️ | `assets/models/crossbow.glb`, `assets/blender/generate_crossbow.py` | test_crossbow, 23 sprawdzenia agenta, rendery |
| Kusza: mechanika (strzał, celowanie, przeładowanie, bełty z opadem, wbijanie w świat, unik przepuszcza bełt) | ✅ | `ranged_weapon.gd`, `bolt_projectiles.gd`, `melee_weapon_controller.gd` | test_crossbow (7), test_combat_bugfixes, próba w świecie |
| Łuk | ⬜ | poza decyzją B20 (wybrano kuszę) | — |

### 2.7 Świat: teren, lokacje, mapa

| Funkcja | Status | Gdzie | Weryfikacja |
|---|---|---|---|
| Teren z karty wyspy: heightmapa, splat, maska wody, metadane (2048 × 1151,5 m) | ✅ | `assets/blender/terrain_from_map.py` → `data/terrain/` | test_terrain (6) |
| Terrain3D: 13 warstw tekstur, mapa kontrolna `.r32`, mapa kolorów `.rgba8`, kolizja FULL_GAME, instancer skał | ✅ | `scripts/world/terra_incognita_terrain.gd`, `assets/blender/terrain3d_control_pass.py` | test_environment_textures, test_terrain |
| Zapasowa siatka ArrayMesh z kolizją HeightMapShape3D, gdy nie ma Terrain3D | ✅ | `terra_incognita_terrain.gd` | test_terrain |
| 48 lokacji z kodami: na lądzie, z odstępami, z wyrzeźbionymi placami; nazwy POI z karty bez zmian identyfikatorów | ✅ | `data/terrain/locations.json`, `poi.json`, `assets/blender/terrain_locations_pass.py` | test_world_locations (7) |
| Mapa świata pod M: karta wyspy, 48 ikon (miasto, zamek, jaskinia), znacznik gracza, etykiety, które się nie nakładają | ✅ | `scripts/ui/world_map_overlay.gd`, `assets/maps/` | test_world_locations |
| Rzeki do przejścia w bród (dno −0,66 m) i łagodne brzegi | ☑️ | `terrain_from_map.py` | pomiar mapy wysokości, render |
| Woda: płaszczyzna na Y = 0 z shaderem wody | ✅ | `materials/water.tres` | test_shaders_materials |

### 2.8 Zabudowa, rekwizyty, roślinność, krajobraz

| Funkcja | Status | Gdzie | Weryfikacja |
|---|---|---|---|
| WorldDressing: lasy i krzaki (MultiMesh w kawałkach 256 m), głazy RockA/B/C przez instancer, zabudowa lokacji (placeholdery B17), etykiety kodów | ✅ | `world_dressing.gd` | test_world_locations, test_feedback_audio_cleanup (CULL_BACK), rendery |
| Zamek użytkownika w Z-01 (23.12): model użytkownika (`Untitled.glb` → `source/castle_user_source.glb`) dopracowany skryptem; mury i donżon bez zmiany kształtu (materiały, wygładzenie, odwrócona posadzka poprawiona, kolizja z siatki); nowe: 57 blanków, brama z łukiem, broną i wrotami, korona donżonu z wieżyczką, 33 okna i strzelnice, drzwi, chorągwie, fundament; schody i galeria odbudowane po tym samym torze (32°, barierki, słupy pod deskami, połączenie z murem zachodnim); 18 tys. trójkątów; brama zwrócona ku najbliższemu miastu przy równym terenie. Z-02…Z-06 zostają przy B17 (decyzja użytkownika) | ✅ | `assets/blender/refine_user_castle.py`, `assets/models/structures/castle_user.glb`, `world_dressing.gd` (`_place_user_castle`) | test_user_castle (29), kapsuła gracza wchodzi po schodach |
| Nawmesh wrogów czyta kolizję siatkową (ConcavePolygonShape3D) | ✅ | `enemy_nav_baker.gd` | test_enemy_ai (475) |
| StructurePlacer: 13 budowli modułowych, wejścia do podziemi, pochodnie i lampiony | ✅ | `structure_placer.gd`, `data/terrain/structures.json`, `assets/models/structures/` | test_structures |
| PropDecorator: 18 rekwizytów PBR w MultiMesh (256 m): uziemione, poza wodą, z odstępami i z dala od startu; `regenerate` i `set_density` | ✅ | `prop_decorator.gd`, `prop_scatter_planner.gd`, `data/terrain/props_catalog.json` | test_prop_decorator (4) |
| GroundFoliage: trawa, paprocie i trzciny w MultiMesh (128 m) z zanikaniem; wiatr | ✅ | `ground_foliage.gd`, `shaders/foliage_wind.gdshader` | test_terrain_beautification |
| IslandLandmarks: kamienny most, wieża strażnicza na wybrzeżu, krąg monolitów, zapomniana kapliczka, łódź wiosłowa (5 modeli PBR) oraz wodospady (shader); inspiracja: pocztówki Isle of Eldon | ✅ | `island_landmarks.gd`, `assets/models/landmarks/`, `shaders/waterfall.gdshader` | test_terrain_beautification |
| Klasztor Ala Sol (23.12): model użytkownika z detalami (przypory, okna, portal, wieża, krużganek, wnętrze, popiersie paladyna); ławy użytkownika (4,5 m) zastąpione 510 ławami w skali człowieka (siedzisko 0,45 m) w 51 rzędach z nawą środkową 4,4 m; 1530 miejsc do siedzenia (F siada/wstaje, kamera 1,15 m, blokada ruchu i ataku); stoi w `start_region.tscn` jako `KlasztorAlaSol`, teren wyrównany, 19 świateł | ✅ | `assets/blender/refine_monastery.py`, `ala_sol_monastery.glb`, `paladin_bust.glb`, `scripts/world/seat_point.gd`, `seat_sitter.gd` | test_monastery_assets (56), test_start_region (1767); klip siedzenia w FPP niesprawdzony w oknie |

### 2.9 Wygląd: światło, niebo, woda, wilgoć

| Funkcja | Status | Gdzie | Weryfikacja |
|---|---|---|---|
| Środowisko świata: tonemap ACES, SSAO, SSIL, SDFGI, glow, mgła i mgła wolumetryczna | ✅ | `environment/world_environment.tres` | test_shaders_materials |
| Niebo: własny shader z chmurami i gwiazdami, wspólne dla świata i areny, do podmiany na panoramę | ✅ | `shaders/sky_world.gdshader`, `environment/sky_world.tres` | test_shaders_materials |
| Miękkie światło: słońce o tarczy 5,5° i rozmyciu cienia 3,5, wypełnienie od nieba (`SkyBounceFill`: energia 0,28, bez cieni), miękkie cienie (jakość 4/3), roughness limiter i TAA | ☑️ | `terra_incognita.tscn`, `project.godot` | rendery |
| Woda: przezroczyste płycizny (0,42), zanik głębi 4 m | ✅ | `shaders/water.gdshader` | test_shaders_materials |
| Wilgoć tylko z maski (czarny = mokro, biały = sucho) i z gradientu brzegu; alfa mapy kolorów ignorowana; bez kałuż na roślinności | ✅ / ☑️ | `shaders/terrain_wet.gdshader`, `shaders/wetness.gdshaderinc`, `assets/textures/wetness_mask.png` | test_shaders_materials (maska i override), rendery |
| Dno rzeki: muł i kamienie z maski wykonanej z obrazu użytkownika, AO na obrzeżach plam | ✅ / ☑️ | `assets/blender/riverbed_mask.py`, `assets/textures/riverbed_mask.png` (źródło: `assets/textures/source/riverbed_stones_mask.png`) | test_shaders_materials, render |
| Matowe tekstury terenu i jaśniejsze albedo brzegu wpisane do generatora | ☑️ | `assets/blender/terrain_v2_textures.py` (`ROUGH_RANGES`, `lift_albedo`) | porównanie 18 par z plikami (±1 jednostka), rendery |
| Gamma albedo terenu 0,78 (rozjaśnia ciemne tekstury) | ⛔ B23 | uniform `terrain_albedo_gamma` w `terrain_wet.gdshader` | pomiar jasności renderu |

### 2.10 Dźwięk

| Funkcja | Status | Gdzie | Weryfikacja |
|---|---|---|---|
| Kroki zależne od podłoża (trawa, ziemia, kamień, mokre), po 6 wariantów, bez powtórzenia 2 ostatnich, przyciszone | ✅ | `scripts/audio/world_sfx.gd` | test_footstep_audio (4) |
| Kroki NPC w 3D z wygaszaniem z odległością | ✅ | `world_sfx.gd`, `npc_actor.gd` | test_footstep_audio |
| Lądowanie, świst broni (szybki, średni, ciężki), dźwięki trafień i parry | ✅ | `world_sfx.gd`, `combat_feedback.gd` | test_feedback_audio_cleanup |
| Kroki przeciwników AI w 3D (te same co NPC) | 🟡 | `player_controller.gd` (`use_spatial_npc_footsteps`), `enemy_combatant.gd` | kod istnieje (autor niepotwierdzony); brak testu i odsłuchu |
| Kusza: strzał, przeładowanie, wbicie i trafienie (3D) | 🟡 | `ranged_weapon.gd` (`sound`), `bolt_projectiles.gd` | wywołania w kodzie; bez testu i odsłuchu |
| Muzyka, ambient, okrzyki przeciwników | ⬜ | — | — |

Wszystkie dźwięki są syntetyzowane w kodzie jako placeholdery, bez plików audio.

### 2.11 NPC

| Funkcja | Status | Gdzie | Weryfikacja |
|---|---|---|---|
| NpcActor: 9 zachowań (chodzenie, rozmowa, siedzenie, praca, taniec, pochodnia, sparing, czar, kucanie), centralny tick, losowe tempo i faza | ✅ | `scripts/world/npc_actor.gd` | test_npc_stress |
| Test obciążenia: stopniowe dodawanie i odejmowanie NPC, auto-ramp, zapis CSV, HUD | ✅ | `npc_stress_test.gd`, `scenes/world/npc_stress_test.tscn` | test_npc_stress (3), pomiar (sekcja 6.4) |
| Mieszkańcy osad: 10, 6 albo 4 na miasto, miasteczko albo wioskę (B18); place i studnie; stopy na gruncie; wygaszanie poza 140 m | ✅ | `village_npcs.gd` | test_village_npcs, render stóp |
| Harmonogramy dnia, reakcje na gracza, dialogi | ⬜ | — | — |

### 2.12 Przeciwnicy AI „Rush” (nowe, 22.12)

| Funkcja | Status | Gdzie | Weryfikacja |
|---|---|---|---|
| Wspólne komponenty z graczem: PlayerController, CharacterAnimator, MeleeWeaponController; wejście przez wirtualne przyciski | ✅ | `scripts/ai/enemy_combatant.gd`, `scripts/ai/ai_combat_input.gd`, `scenes/enemies/enemy_combatant.tscn` | test_enemy_ai |
| Wspólny kontrakt trafienia `take_hit` (parry, i-frames, odrzut, reakcja, śmierć) w obie strony | ✅ | `player_controller.gd`, `melee_weapon_controller.gd` | test_enemy_ai |
| Wykrycie (38 m z linią wzroku, słuch 10 m), pościg do 90 m, po utracie kontaktu ostatnia znana pozycja | ✅ | `enemy_combatant.gd` | test_enemy_ai |
| Atak w zasięgu broni (lekki, ciężki z ładowaniem, seria sztyletu) przez okna animacji; prawdziwe obrażenia | ✅ | `enemy_combatant.gd` | test_enemy_ai; w świecie 50 trafień gracza w 44 s |
| Nawigacja: siatka wypiekana w tle wokół gracza, obchodzenie przeszkód | ✅ | `scripts/ai/enemy_nav_baker.gd` | test_enemy_ai (ścieżka wokół muru) |
| Rozmieszczenie na całej mapie: stada 2–6, odstępy, poza wodą, stromizną, osadami i startem | ✅ | `scripts/ai/enemy_director.gd` (`plan_spawns`) | test_enemy_ai (plan na prawdziwym terenie) |
| Aktywacja wokół gracza, pula, limit 64, sprawdzenie gruntu i kolizji przy pojawieniu | ✅ | `enemy_director.gd` | test_enemy_ai; w świecie 0 odrzuconych |
| Presja (min. 6 w natarciu), odradzanie poległych, śmierć i odrodzenie gracza, F7, F8, linia stanu w HUD | ✅ / ☑️ | `enemy_director.gd` | próba w świecie |
| Wydajność: LOD animacji, uśpienie dalekich, pula, budżet pojawień | ☑️ | `enemy_director.gd`, `character_animator.gd` | próba w świecie, zgrubnie (sekcja 6.4) |
| Klipy TPP (postawy, reakcje, śmierć) | ✅ | `anim_map.json` | test_tpp_enemy_clips (3) |
| 5 broni losowanych po równo (sztylety, miecz 1H, miecz 2H, topór, kusza) | ✅ | `enemy_director.gd` | test_enemy_ai (każda ≥ 12%) |
| Uniki i przewroty jak u gracza (te same akcje `dodge`, 2× `dodge`, ta sama stamina): unik w bok/tył na zamach gracza (także w trakcie własnego ciosu), przewrót w bok, gdy gracz celuje z kuszy, przewrót w tył przy niskim HP, przewrót do przodu na 4,5–8 m zamiast sprintu; zawsze z zapasem staminy | ✅ | `enemy_combatant.gd` (`_tick_evasion`), `data/ai_enemies.json` (sekcja `evasion`, B19) | test_enemy_ai (4 nowe testy); pojedynek 20 s: 3–5 uników na 10–15 zamachów, stamina AI nie spada poniżej 71/200 |
| Klipy TPP strzału i przeładowania kuszy u przeciwnika; progi cięciwy i bełtu z `reload_events` | ✅ | `melee_weapon_controller.gd` (`_ranged_clip`, `_reload_event`) | test_crossbow |
| Uniki bez przewrotu (23.12, decyzja użytkownika): Alt = unik, drugi Alt po 50% poprzedniego = kolejny unik; i-frames 1/3; prędkość wygasa z klipem (bez poślizgu); AI robi pojedyncze uniki w przód/tył/bok | ✅ | `locomotion_state.gd`, `player_controller.gd`, `enemy_combatant.gd`, `ai_enemies.json` | test_combat_feel (84) |
| Stamina 100 + 5 za poziom (gracz i wrogowie); hit-stop `Engine.time_scale` 0,05 przez 60/100 ms (B38); maks. 12 wrogów, poziomy 5–10, HP 300–9600 (B38); XP ok. 12 zabójstw na poziom | ✅ | `stamina_system.gd`, `scripts/combat/hit_stop.gd`, `data/combat_feel.json`, `ai_enemies.json`, `abilities.json` | test_combat_feel |
| Barwa wrogów (23.12): ciemna czerwień z czarnymi stawami zamiast żółto-fioletowego manekina NPC; materiały wspólne dla wrogów, NPC nietknięci | ⬜ zastąpione 23.12 strojami (wiersz niżej) | `enemy_combatant.gd` (`_apply_enemy_tint`), `data/ai_enemies.json` (`tint`) | test_enemy_ragdoll |
| Wrogowie bandyta, łotr i zbir wg konceptu użytkownika (23.12): trzy stroje skinowane na tym samym szkielecie (bandyta: kapelusz, chusta, płaszcz; łotr: kaptur, maska, ciemne paski; zbir: łysy, futro, ćwieki), skóra z biblioteki skór, ok. 9,5k / 10,9k / 8,3k trójkątów, gładkie cieniowanie; wygląd wg broni w `ai_enemies.json`, czerwona barwa usunięta; bandyta przełącza kuszę i miecz 1H (miecz do 5 m, kusza od 9 m, min. 3 s na tryb, zmiana po 4 bełtach); 12 wrogów: 16,8 → 17,2 ms na klatkę (B100–B102, B46) | ✅ | `assets/blender/generate_enemy_archetypes.py`, `assets/models/enemies/{bandit,rogue,thug}.glb`, `scripts/ai/enemy_appearance.gd`, `enemy_combatant.gd`, `data/ai_enemies.json` | test_enemy_archetypes (481); test_tpp_enemy_clips 2 błędy (chwyt topora, broń w ziemi przy śmierci; prawdopodobnie zmiany przejść 11:32, przekazane agentowi przejść) |
| Wrogowie na mapie świata, etap 1 (23.12): 38 znaczników `ENEMY_<Klasa>_<nr>` w 15 grupach `LOK_*` pod węzłem `Wrogowie` w `world_map.tscn` (edytowalne w edytorze, przyciski `export_json` i `snap_to_ground`); szablony Patrol, Obóz, Straż, Samotnik (Jaskinia i Fala gotowe, nieużyte); straże przy bramie klasztoru i na obu końcach mostu; poziomy wg stref 5–10; najbliższy znacznik 40 m od startu; prędkości: łotr 5,2, bandyta 4,16, zbir 3,12 m/s (także w arenach); bez odradzania na mapie, reset po śmierci gracza, grupa daleko od gracza wraca na posterunek z obecnym HP; EnemyDirector obsługuje zwykły Terrain3D, nawigacja wypiekana dla całej mapy ok. 0,8 s; mediana klatki prawie bez zmian, p95 +1,4–5,5 ms (B140–B142); eksport: `godot --headless --path . -s res://scripts/tools/export_enemy_markers.gd` | ✅ | `scripts/world/enemy_marker.gd`, `enemy_group.gd`, `enemy_spawns.gd`, `scripts/ai/enemy_locomotion.gd`, `enemy_director.gd`, `enemy_combatant.gd`, `enemy_nav_baker.gd`, `scripts/world/world_map_world.gd`, `data/world/enemy_spawns.json`, `enemy_markers.json` | test_world_enemies (992), test_world_map (1282), test_enemy_ai (475), test_enemy_behaviour (569; 1 test niestabilny), test_crossbow 7/8 (błąd trzymania dystansu kusznika, niezależny od zmian) |
| Zdobienie wrogów (23.12, atlasy skór oraz twarzy i tkanin użytkownika): malowane twarze z kafli 01–03 (blizny, zarost, brwi; łotr przyciemniony), biblioteka tkanin (7 materiałów: płaszcz wełniany, ciemny kaptur, pikowana tkanina, len tuniki, owijki, łachmany), ćwieki, szwy, sprzączki, nity, postrzępione brzegi (alpha scissor), błoto na butach; 4 warianty na archetyp rozdawane po kolei; strój scalany w czasie gry w jedną powierzchnię z tablicą tekstur (1 wywołanie rysowania na ciało, ok. 1370 → 1105 wywołań przy 12 wrogach); trójkąty: bandyta 10,3–11,3 tys., łotr 8,9–10,1 tys., zbir 8,7–9,0 tys. (B103, B104) ; skóra ciała (szyja, dłonie, ręce, uszy, czaszka) z własnej warstwy w tonie malowanej twarzy, płynne przejście twarz–szyja; automatyczne LOD scalonej siatki (np. bandyta 10 017 → 202 trójkąty) | ✅ | `assets/textures/fabric/`, `materials/fabric/`, `materials/characters/M_EnemyOutfit.tres`, `shaders/enemy_outfit.gdshader`, `data/materials/enemy_layers.json`, `scripts/ai/enemy_appearance.gd`, `assets/models/enemies/*.glb` | test_enemy_archetypes 14/14 (w tym brak jasnej skóry i brakujących warstw), test_tpp_enemy_clips 4/4 (wcześniejsze 2 błędy zniknęły), test_enemy_behaviour 23–24/24 (1 niestabilny) |
| Śmierć jako ragdoll (23.12): 12 kości fizycznych (kapsuły, stawy stożkowe) budowane przy pierwszej śmierci, pchnięcie w kierunku ciosu (mocniejsze po ciężkim), warstwa 9 „ragdoll” koliduje tylko ze światem; klip śmierci tylko awaryjnie; powrót z puli wyłącza ragdoll | ✅ | `character_animator.gd` (`start_ragdoll`, `stop_ragdoll`), `enemy_combatant.gd` (`_die`), `ai_enemies.json` (`behaviour.death`) | test_enemy_ragdoll (biodra opadają na podłogę w kierunku ciosu, stawy trzymają kończyny); wygląd w oknie niesprawdzony |
| Klipy śmierci jako powalenie (23.12): 45% powaleń gra upadek z klipów śmierci (Hum_Death_Stagger_Fall_01/02), jeśli końcowa poza pasuje do wstawania | ✅ | `character_animator.gd` (`pick_collapse_clip`), `ai_enemies.json` (`poise.collapse_clip_chance`) | test_enemy_ragdoll |
| Strzelcy z kuszą: celowanie z wyprzedzeniem i poprawką na opad, strzał przez sojuszników, strzał do 30 m, w czasie przeładowania marsz do 16 m, cofanie się poniżej 7 m | ✅ / ☑️ | `enemy_combatant.gd` (`_chase_ranged`, `get_aim_point`), `data/ai_enemies.json` (sekcja `ranged`, B25) | test_crossbow; w świecie strzelec trzyma 15,3–16,1 m, 9 z 10 bełtów trafiło stojącego gracza |
| Arena treningowa (23.12): portal w legowisku jaskini J-17 (F) do zamkniętej sali 32 × 41 m poza wycinkiem i portal powrotny; 35 guzików (atrybuty +1/+10, punkty nauki/perków, poziom, reset, leczenie, nieśmiertelność, przywołanie wroga wybranego typu i poziomu 1–30, padlina, czyszczenie); HUD areny | ✅ | `scripts/world/training_arena.gd` (węzeł `TrainingArena` w `start_region.tscn`), `arena_cheats.gd`, `scripts/ui/arena_hud.gd`, `shaders/arena_portal.gdshader` | test_training_arena (289); wygląd niesprawdzony w oknie |
| Potwory ghul i topielec (23.12, oryginalne, folklor słowiański): ghul — szał pazurów, skok z kręgiem lądowania, żer na trupie (leczenie); topielec — pluwka spowalniająca, chwyt z przeciąganiem, zanurzenie i atak spod ziemi; HP i obrażenia z tabel poziomów (B42); tylko w arenie | ✅ | `scripts/ai/arena_monster.gd`, `monster_ghul.gd`, `monster_topielec.gd`, `monster_projectile.gd`, `assets/blender/generate_monsters.py`, `assets/models/monsters/*.glb`, `data/monsters.json` | test_training_arena |
| Ghul i topielec przemodelowane wg konceptów użytkownika (23.12, `assets/concepts/`): low-poly z gładkim cieniowaniem, ok. 9,8k / 10k trójkątów, świecące oczy, kolce, płetwy, sieć; naprawione: żywe potwory wcześniej w ogóle nie były animowane (`_animate()` tylko dla trupów), czerwony błysk trafienia nie gasł na trupie, błędy w `pentagram_room.gd` po zniknięciu trupa (B53) | ✅ | `assets/blender/generate_monsters.py`, `assets/models/monsters/*.glb`, `scripts/ai/arena_monster.gd`, `monster_ghul.gd`, `monster_topielec.gd` | test_monster_models (454), test_training_arena (289), test_pentagram_arena (724) |
| Ghul i topielec przeprojektowane (23.12, kierunek artystyczny `claude/kierunek-artystyczny-postaci.md`): jedna ciągła skinowana bryła (kolce, pazury, palce, wargi, pąkle i nasady płetw wtopione voxel remesh), głębsze oczodoły, zapadnięte policzki, żebra i grzebień kostny ghula, umiarkowanie wzdęty brzuch, wodorosty, sieć i podarte płetwy topielca; tekstury proceduralne od nowa (albedo i normalna 2048, szorstkość 1024, AO w kolorach wierzchołków), bez pikseli konceptów; animacja proceduralna przez węzły pośrednie kopiowane na kości; ghul 17 134, topielec 18 516 trójkątów, LOD z importu (B53, B170) | ✅ | `assets/blender/generate_monsters.py`, `monster_textures.py`, `assets/models/monsters/`, `scripts/ai/arena_monster.gd` | test_monster_models 10/10, test_training_arena 7/7, test_pentagram_arena 8/8; skóra z bliska ziarnista i równomiernie cętkowana, oczy topielca okrągłe, włosy i sieć płaskie z bliska, wagi automatyczne |
| Gładkie cieniowanie low poly (23.12, reguła w `claude/dokument-projektowy.md`): audyt wszystkich glb; pliki gładkie/mieszane/płaskie 25/19/46 → 79/9/3 (płaskie: tylko `Unarmed*.glb` i `test_cube.glb`, nieużywane); pomocnik `assets/blender/smooth_shading.py` (smooth, faza na narożnikach ≥ 65°, weighted normals); bronie bez zmian (ostre krawędzie ostrzy celowo); oryginały użytkownika nietknięte | ✅ | `assets/blender/smooth_shading.py`, `generate_world_props.py`, `generate_island_structures.py`, `generate_postcard_landmarks.py`, `generate_dark_fantasy_models_pbr.py`, `generate_monsters.py`, `refine_user_castle.py` | test_smooth_shading; uwaga: uruchomienie całego `generate_dark_fantasy_models_pbr.py` nadpisałoby bronie v2 starymi wersjami |
| Biblioteka materiałów budynków z arkusza użytkownika (23.12): 15 kafli + 2 dodatki (drzwi w całości, szyba), tekstury 1024² powtarzalne (albedo, normal, roughness), warianty zużyte (mech, sadza, wilgoć; `shaders/building_wear.gdshader`) i triplanarne, paleta w JSON, pomocnik `BuildingMaterials.apply_to()`; detal źródłowy ok. 100–170 px na kafel, więc z bliska miękkie (B90, B91) | ✅ | `assets/textures/buildings/build_material_library.py`, `materials/buildings/`, `data/materials/building_palette.json`, `scripts/world/building_materials.gd`, `scenes/dev/material_library_preview.tscn` | test_building_materials (469) |
| Biblioteka skór z atlasu użytkownika (23.12): 9 materiałów `M_Leather_{Worn,Studded,Patched,DarkOiled,Suede,Quilted,Cracked,Woven,Scarred}`, shader postaci `leather_character.gdshader`; `LeatherMaterials.apply_to` i tabela `OUTFITS` nieużywane i nieaktualne (czytają część ciała z UV.x, a jest w UV2.x): do usunięcia lub poprawy | ✅ | `materials/leather/`, `scripts/world/leather_materials.gd`, `shaders/leather_character.gdshader` | test_leather_materials (330) |
| Udawany ray tracing w roślinności (23.12): okluzja u podstawy kęp, samocieniowanie wzdłuż promienia słońca (luki z `pola_maska_mieszania.png`), prześwit pod światło, odbite światło od gleby i nieba, połysk źdźbeł, przyciemnienie przy ziemi; pszenica, żyto, kiełki i kukurydza na `world_map`, trawa w `world.tscn`; koszt GPU do +0,06 ms; parametry w materiałach (B130) | ✅ | `shaders/vegetation_lighting.gdshaderinc`, `vegetation_light.gdshaderinc`, `crop_foliage.gdshader`, `foliage_wind.gdshader`, `materials/vegetation/*.tres`, `scripts/world/crop_plot.gd`, `ground_foliage.gd` | test_vegetation_lighting (254), test_world_map (1282); `world_map` nie ma trawy 3D, krzewy i trzciny bez zmian |
| Promienie słońca na `world_map` (23.12): hybryda — pełnoekranowe smugi radialne do słońca z bufora głębi (wyłączane, gdy kamera odwrócona od słońca), lokalna mgła wolumetryczna w lesie i bardzo słaba w nawie, udawane smugi z zachodnich okien klasztoru (okna nieprzezroczyste, B131); siła i barwa zależne od wysokości węzła `Sun`; dodawane w czasie gry (niewidoczne w podglądzie edytora); `volumetric_fog_anisotropy` 0,45 → 0,6; koszt GPU do +0,19 ms | ✅ | `scripts/world/sun_rays.gd`, `scenes/world/sun_rays.tscn` (strojenie w inspektorze), `shaders/sun_rays.gdshader`, `window_shaft.gdshader`, `world_map_world.gd`, `data/world/world_map_environment.tres` | test_sun_rays (6/6); test_world_map 20/21 w jednym przebiegu: przejście spawn → most → drzwi niestabilne (prawdopodobnie wrogowie na drodze, niepotwierdzone) |
| Światło, atmosfera i LOD (23.12, „realizm w low poly”): tonemapper AgX i własny chłodny LUT (pochodnie ciepłe), auto-ekspozycja w wąskim zakresie, przyciemnione niebo, nowe SSAO/SSIL/SDFGI, mgła wysokościowa i nad rzekami i jeziorem; słońce 1,35, chłodniejsze, cienie do 170 m, `light_angular_distance` 5,5 → 1,0 (miękkie cienie były dużą częścią kosztu GPU); sonda odbić w nawie; arena: AgX, LUT, SSIL, mgła, 6 sond; LOD: płoty 60 m, mury 80 m, drobne rekwizyty 55–60 m, krzewy 75 m (punkty orientacyjne i drzewa nigdy nie znikają); NPC dalej niż 40 m odświeżane 10 Hz; GPU na zewnątrz ok. 9–13 → 4,5–6,5 ms, arena 2,5 → 3,5–3,9 ms (B180, B181) | ✅ | `scripts/world/lighting_rig.gd`, `lod_policy.gd`, `data/world/grade_lut.png`, `world_map_camera_attributes.tres`, `world_map_environment.tres`, `pentagram_environment.tres`, `environment/world_environment.tres`, `npc_actor.gd` (`tick_lod`) | test_lighting_realism 6/6, test_world_map 21/21, test_sun_rays, test_pentagram_arena, test_start_region |
| Popiersie paladyna wg konceptu użytkownika (23.12): generator z tabliczką „ALA SOLUS”, 13 608 trójkątów, na ołtarzu z kolizją | ✅ | `assets/blender/generate_paladin_bust.py` | test_monastery_assets (391) |
| Sprzątanie po Terra Incognita (23.12): do archiwum `~/echoes-archiwum-2026-12-23/` trafiły `terra_incognita.tscn`, `wolrd.tscn`, `scenes/world/baked/`, dodatek `zylann.hterrain`, skrypty `island_landmarks.gd`, `ground_foliage.gd`, `prop_decorator.gd`, `prop_scatter_planner.gd`, `structure_placer.gd`, `data/terrain/structures.json` i 2 testy; `start_region` nadal korzysta z `terra_incognita_*.gd` i danych; dźwięk kroków czyta mapę tekstur bieżącej sceny; `run_tests.gd` sprząta po zestawach (koniec przecieku wildlife/world_bake); testy przepięte na `start_region` | ✅ | `scripts/audio/world_sfx.gd`, `scripts/tools/scene_parts.gd`, `tests/run_tests.gd` | pełny zestaw 331/342: 2 stare w test_behaviour_clips, 1 flaky ragdoll, 8 w test_world_map (agent od mapy w toku, rzeźba użytkownika) |
| Mapa świata po rzeźbie użytkownika (23.12): rzeźba z Godota jest źródłem prawdy (`data/world/user_sculpt.lock` blokuje import z Blendera i przemalowanie; zmiany lokalne w ok. 7% komórek, poza nimi zgodność do 1 cm); strumień w dolinie użytkownika od źródełka pod mostem do rzeki i jeziora ok. 30 m; kamienny most ok. 52 m, 6 łuków; górska ścieżka przesiana maską chmur od startu przez most do bramy; klasztor ok. 22 × 11 m wnętrza, ściany 7 m, wieża ok. 22 m, szczelny; krypta z rampą; ławki 9 rzędów, 18 ławek, 54 miejsca, 0,99 m między rzędami; popiersie na ołtarzu; pola z obiema maskami; gospodarstwo, wiatrak, cmentarz; materiały z biblioteki przez remap importu | ✅ | `scripts/tools/apply_mountain_edits.gd`, `data/world/user_sculpt_height.r32`, `scenes/world/world_map.tscn`, `assets/blender/refine_monastery.py`, `generate_farm_props.py` | test_world_map (1282), test_monastery_assets (370), test_start_region (289); niedoskonałości: można wejść na ramiona popiersia, tekstura klifów miejscami blada i błyszcząca, głazy ciemne, starsza roślinność fasetowana |
| Arena-pentagram (23.12, nowa scena główna): gwiazda o promieniu 66 m, 5 dróg 6 m ze ścianami 8 m, pusty hub-pięciokąt na questy (cokoły i znaczniki `QUEST_*`, panel cheatów), 5 sal na wierzchołkach: Ostrzy (miecz 1H, sztylet), Ciężkiej Broni (topór, miecz 2H), Strzelnica (kusznicy), Leże Ghula, Topielisko (płytka woda); w każdej sali panel poziomu 1–30, odnowienie, auto-respawn po 20 s; aktywacja przy 48 m; geometria zapisana w scenie, przycisk `generuj_geometrie` (z `potwierdzam_nadpisanie`) odbudowuje tylko węzeł Geometria | ✅ | `scenes/world/pentagram_arena.tscn`, `scenes/world/pentagram/`, `scripts/world/pentagram_*.gd`, `flicker_light.gd`, `scripts/tools/build_pentagram_arena.gd` | test_pentagram_arena (724); FPS przy ok. 111 światłach niezmierzone; topielec nie reaguje na wodę (woda tylko wizualna) |
| Mapa świata z `~/world.blend` (23.12): teren 200 × 200 m 1:1 (Blender x,y,z → Godot x,z,−y), strefy przeniesione ze screenshota użytkownika (dopasowana kamera, rms ok. 1,5 px) do masek `data/world/zone_*.png`: rzeki wcięte 1,2 m, płyną na południe, z wodą `water.tres`; las 389 drzew i 557 elementów podszytu; pola 682 rzędy upraw; skały (czerwone) 48 głazów; klasztor na wyrównanej platformie; granica ±101,5 m; ponowny import wysokości przyciskiem `reimport_heights` bez kasowania ręcznych węzłów (`Rekwizyty`) | ✅ | `scenes/world/world_map.tscn`, `data/terrain/world/`, `data/world/`, `assets/blender/export_world_heightmap.py`, `build_world_masks.py`, `scripts/world/world_map_*.gd`, `scripts/tools/build_world_map.gd` | test_world_map (1651); wrogowie od etapu 1 (wiersz w 2.12); brak zwierząt i NPC na tej mapie |
| Klasztor pomniejszony (23.12, decyzja użytkownika): `refine_monastery.py` z `SXY` 0,22 i `SZ` 1,0; kompleks 129,2 × 99 m → 34,1 × 42,5 m; ławki 510 → 30, miejsca 1530 → 90, nawa 2,0 m; ławki, drzwi i popiersie w skali człowieka (B52) | ✅ | `assets/blender/refine_monastery.py`, `assets/models/structures/ala_sol_monastery.glb` | test_monastery_assets (56), test_start_region (327) |
| Dopracowanie walki (23.12, styl szybki i agresywny): okna trafienia i powrót po zamachu skrócone o ok. 50–75% (np. miecz 1H: okno 333 → 200 ms, przerwa w combo 0,91 → 0,30 s), bufor wejścia 0,18 s, dodge-cancel, lunge; blok pod Shiftem (łuk 160°, obrażenia ×0,2, stamina −9/−22, guard break) i parry wciśnięciem Shifta do 0,25 s przed ciosem (do 0,15 s idealne: kontra, slow-mo); hit-stop zależny od wagi broni; dźwięki stab/slash/chop/crit/block/parry, iskry i krew wzdłuż ciosu, FOV punch, wstrząs; AI: taktyki GUARD, BACKOFF, BAIT, flankowanie, pamięć antypowtórzeniowa, kara za chybienie, reaktywny blok, telegraf ciężkiego ciosu, żetony ataku (maks. 2 naraz); HUD bloku (B45, B46) | ✅ | `data/combat_feel.json`, `scripts/combat/combat_tuning.gd`, `scripts/ai/ai_tactic_memory.gd`, `melee_weapon_controller.gd`, `parry_system.gd`, `hit_stop.gd`, `combat_feedback.gd`, `enemy_combatant.gd`, `fpp_camera.gd` i inne | test_combat_dynamics (199); odczucie, wygląd bloku, dźwięk i cząsteczki niesprawdzone w grze |
| Poza bloku FPP wg szkicu użytkownika i płynne przejścia (23.12): proceduralne IK obu rąk po animacji (miecze: ostrze prawie poziomo, rękojeść w prawym dolnym rogu, lewa dłoń otwarta; topór: trzonek poziomo, obie dłonie; sztylet: przedramię uniesione, lewy sztylet schowany na czas bloku — B110; kusza bez bloku), reakcje na trafienie, parry, idealne parry, guard break, wyczerpanie; wrogowie używają tych samych póz; blok zużywa 10 staminy/s i wstrzymuje regenerację (też u wrogów), przy 0 osłona opada na 0,6 s, ponowne uniesienie od 15; AI opuszcza osłonę poniżej 18; HUD pokazuje zużycie; wygładzanie przejść między wszystkimi akcjami i broniami (czasy w `combat_feel.json` → `transitions`, sztylet najszybszy, topór i miecz 2H najwolniejsze); trafienia, ogłuszenia, przewrócenia i śmierć celowo bez wygładzania; zmiana broni z ruchem ręki tylko z inicjatywy gracza | ✅ | `scripts/combat/block_pose_modifier.gd`, `scripts/animation/transition_smoother.gd`, `melee_weapon_controller.gd`, `character_animator.gd`, `player_controller.gd`, `stamina_system.gd`, `basic_hud.gd`, `data/combat_feel.json` | test_fpp_block_pose 7/7, test_action_transitions 9/9, test_combat_dynamics 28/28, test_tpp_enemy_clips 4/4 (516), test_enemy_behaviour 24/24; test_crossbow 8/8 (po poprawce testu), test_behaviour_clips 5/7 (stare) |
| Kusza FPP (23.12, zgłoszenie użytkownika z nagrania): przyczyny — klip `Crossbow_Aim` trzymał kuszę poziomo 3 cm pod okiem, rękojeść w płaszczyźnie kamery, kolba za nią (linia bełtu nie trafiała w celownik); dłonie i kolba za obiektywem w klipach celowania, strzału i przeładowania (ciemna bryła na cały ekran); broń ze zwykłą głębią (przenikanie przez świat); grawitacja ok. 40 cm pod celownikiem na 30 m. Poprawki: kusza ustawiana względem kamery (biodro, celowanie, przeładowanie) z IK obu rąk i odrzutem; broń i ręce gracza z `z_clip_scale` (także bronie białe; nogi i wrogowie bez zmian); kompensacja opadania bełtu tylko dla gracza; celowanie: grot 4,6 px od środka przy 1152 × 648 | ✅ | `scripts/animation/crossbow_fpp_modifier.gd`, `scripts/combat/viewmodel.gd`, `shaders/fpp_viewmodel_body.gdshader`, `ranged_weapon.gd`, `data/weapons.json` (`crossbow.fpp`), haki w `melee_weapon_controller.gd` | test_crossbow_fpp 4/4; test_crossbow 8/8 (poprawiony pomocnik testu: wróg stał w graczu; test trzymania dystansu kusznika wyłącza przełączanie broni, bo z 4 m bandyta dobywa miecza — B102); bez kosztu klatki; uwagi: lewa dłoń przy celowaniu masywna, iskry ciosu rysują się za bronią (B150) |

### 2.14 Zwierzęta (22.12)

| Funkcja | Status | Gdzie | Weryfikacja |
|---|---|---|---|
| WildlifeActor: spokój (wędrówka, żerowanie, odpoczynek), czujność, ucieczka stadem, pościg, atak, śmierć; zmysły wzroku, słuchu i hałasów; omijanie wody i stromizn | ✅ | `scripts/wildlife/wildlife_actor.gd` | test_wildlife (22) |
| Gatunki: jeleń i koza uciekają stadem; wilk atakuje do 16 m, alarmuje watahę, poluje na roślinożerców; ryś z zasadzki, zauważony ucieka; niedźwiedź ostrzega, szarżuje, przegania inne zwierzęta | ✅ | `wildlife_actor.gd`, `data/wildlife.json` (B26) | test_wildlife |
| Reżyser: 190 zwierząt wg biomów (jelenie 65, kozy 49, wilki 42, rysie 19, niedźwiedzie 15), pula, maks. 28 aktywnych, ciała 60 s, odradzanie 120 s | ✅ | `scripts/wildlife/wildlife_director.gd` | test_wildlife; próba w świecie |
| Polowanie: broń biała w oknie animacji, bełt wbija się w ciało, parry i i-frames przeciw atakom zwierząt, oskórowanie F, trofea w HUD | ✅ | `wildlife_director.gd`, haki w `bolt_projectiles.gd`, `melee_weapon_controller.gd`, `basic_hud.gd`, `terra_incognita_world.gd` | test_wildlife; w świecie jeleń ustrzelony z kuszy, trofeum „Poroże jelenia” |
| Modele 5 gatunków (13 092–15 100 trójkątów, tekstury 2048²), szkielet czworonoga, klipy: Idle, Alert, Walk, Run, Graze, Lie_Down, Rest, Stand_Up, Attack, Hit, Death, Eat; wilk: Trot, Howl, Snarl; ryś: Stalk; niedźwiedź: Rear_Up (z rykiem) | ✅ / ☑️ | `assets/blender/generate_wildlife.py` (+ `assets/blender/wildlife/*.py`), `assets/models/wildlife/*.glb`, `data/wildlife_anim.json` | test_wildlife_assets (6), test_real_models_present_with_contract_clips; ostatnich poprawek wyglądu nikt nie obejrzał na obrazie (narzędzie odczytu obrazów nie działało) |
| Dobór klipu chodu: Trot wilka powyżej 1,15 × prędkości stępa klipu, Stalk rysia przy skradaniu; `foot_contacts` jako słownik łap w sekundach (poprawka błędu „Invalid cast … to 'Array'” z edytora) | ✅ | `wildlife_actor.gd` (`walk_clip_for`, `_foot_contact_phases`) | test_wildlife (2 nowe testy) |

### 2.15 Zdolności i perki (22.12, Zdolności.md i Perki.md)

Decyzje użytkownika 22.12: nowy system zamiast Z1.7, ale start od 10; perki kosztują punkty nauki; doświadczenie za pokonanych przeciwników i zwierzęta; brakujące systemy (tarcza, handel, perswazja, towarzysze, oswajanie) do zbudowania przez osobnych agentów.

| Funkcja | Status | Gdzie | Weryfikacja |
|---|---|---|---|
| Poziomy 1–50, doświadczenie za zabójstwa (przeciwnik: 30 + 20 za każdy poziom powyżej 1; zwierzęta wg gatunku: jeleń i koza 15, wilk 30, ryś 35, niedźwiedź 80), 5 pkt nauki za awans (245 do poziomu 50); krzywa 100 × L^1,6 | ✅ / placeholder B35 | `character_progression.gd`, `data/abilities.json` (`xp`) | test_progression_perks |
| 7 zdolności od 10 do 70: Sprawność (U do wzoru obrażeń, 1–70 → 0–100, jedno U dla 1H i 2H), Siła (STR we wzorze; próg ciężkiej broni), Atletyka (+0,25% ruchu, +1% dystansu uniku, −0,05% czasu regeneracji kondycji na poziom), Aparycja (1% cen), Budowa (0,7% redukcji obrażeń), Koncentracja (+0,7% krytyka), Wiara (0,7% ochrony przed magią) | ✅ | `character_progression.gd`, `player_controller.gd` (`_apply_progression`), `locomotion_state.gd` (`speed_scale`, `evade_scale`), `stamina_system.gd` (`set_modifiers`) | test_progression_perks, test_combat_formulas |
| 34 perki w 4 drzewach (Aparycja 7, Budowa, Koncentracja i Wiara po 9), gałęzie A/B/C niezależne, kolejne perki wymagają poprzednich i poziomu zdolności; „do X%” zastępuje, „o dodatkowe” sumuje; koszt 1 pkt nauki | ✅ / koszt B35 | `data/perks.json`, `character_progression.gd` | test_progression_perks |
| Działające w walce: Hartowanie (A1–A3, Niezłomność poniżej 25% HP do końca walki), Wytrzymałość (+15% kondycji, +20% regeneracji, −25% ogłuszeń i powaleń), Trafienia krytyczne (+50%, +25%, Egzekutor), Precyzja (3 × +5%), Taktyka (od tyłu +10%, po nieudanym ataku wroga +15%, osłabiony cel +15%), Lód (DOT 10%/s, spowolnienie 15%, zamrożenie 2 s), Ogień (DOT 10%/20%/s, eksplozja 50% bazy), Dominacja (zastraszenie grupy) | ✅ | `scripts/combat/perk_combat.gd`, `scripts/combat/status_effects.gd`, hak w `melee_weapon_controller.gd` (`_deliver_hit`) | test_progression_perks |
| Perki zależne od systemów, których jeszcze nie ma: Perswazja (szansa 15/30/50%), Towarzysze (+20%/+30%), oswajanie Wiary A (poziomy 1–5/10/20), Blokowanie Budowy B (tarcza) — wartości liczone, systemy do zbudowania (sekcja 8) | ☑️ | `character_progression.gd` (`persuasion_chance`, `companion_damage_bonus`, `tame_level_range`, `perk_stat`) | test_progression_perks (wartości) |
| Okno postaci pod C: poziom, pasek XP, punkty nauki, zdolności z „+” i „+5” oraz opisem działania, 4 zakładki drzew perków z wymaganiami i powodem blokady; zwalnia kursor i blokuje wejście gracza (AI bez zmian), gra nie jest pauzowana | ✅ | `scripts/ui/character_window.gd`, `combat_input.gd` (`push_ui_block`) | test_progression_perks |
| HUD: poziom i cienki pasek XP pod kondycją, komunikat awansu, „Krytyczne!”, „Za mało Siły na tę broń” | ✅ | `basic_hud.gd` | test_progression_perks |
| Efekty statusu: DOT nie kumuluje się (nowe trafienie odświeża czas, zostaje wyższe DPS), tyknięcia co 0,5 s przez `apply_status_damage` (bez odrzutu), spowolnienie przez `status_speed_scale`, zamrożenie wyłącza przetwarzanie celu na 2 s; płomienie, szron i skorupa lodu (bez ekranu pomijane) | ✅ | `status_effects.gd` | test_progression_perks |

### 2.13 Narzędzia i generatory (Blender/Python)

| Skrypt | Wynik |
|---|---|
| `terrain_from_map.py` | heightmapa, splat i maska wody z karty wyspy |
| `terrain_locations_pass.py` | 48 lokacji, wyrzeźbione place, ikony legendy |
| `terrain3d_control_pass.py` | mapa kontrolna i mapa kolorów Terrain3D |
| `terrain_v2_textures.py` | 18 zestawów PBR terenu (`ROUGH_RANGES`, `lift_albedo`; katalog wyjściowy przez `TERRAIN_V2_OUT`) |
| `generate_terrain_layers.py`, `generate_ultra_pbr_textures.py`, `generate_dark_fantasy_models_pbr.py` | tekstury i modele PBR, w tym tekstury postaci |
| `generate_stage1a_assets.py` | rig, klipy ruchu i walki, okna trafień |
| `generate_weapons_v2.py` | 4 modele broni z teksturami |
| `generate_world_props.py`, `generate_island_structures.py`, `generate_postcard_landmarks.py` | rekwizyty, budowle, obiekty krajobrazu |
| `wetness_mask.py`, `riverbed_mask.py` | maska wilgoci 2048² i bezszwowa maska dna rzeki |

---

## 3. Wprowadzone ulepszenia i poprawki

### 3.1 Poprawki błędów

| Problem | Przyczyna | Rozwiązanie | Weryfikacja |
|---|---|---|---|
| Stamina nie regenerowała się po spadku do 0 | ładowanie ciężkiego ataku nie zamykało się w StaminaSystem | `commit_heavy_charge` przy automatycznym ciosie | test regresji |
| Widać głowę postaci w FPP | — | HeadHiderModifier ukrywa szyję i głowę | test_fpp_head_hidden |
| Topór uderzał trzonkiem | odwrócona oś ostrza | `forward_blade_axis = -Z`, ostrze do przodu | test_phase2 |
| Broni nie dało się podnieść klawiszem akcji | brak wyboru celu | stożek 35° i zasięg 2,2 m, najbliższy stojak | test_weapon_pickup |
| Kamera w ciele przy przewrocie i patrzeniu w dół | kamera nie podążała za głową | podążanie za głową, przesunięcie obiektywu, ukrycie ciała na czas obrotu | test_camera_evade_follow |
| Edytor: „Cannot infer the type of sc” (`world_dressing.gd`) | typ wnioskowany z tablicy | jawny typ `float` | edytor |
| Edytor: „Cannot call method 'set' on a null value” | materiał i zasoby Terrain3D są puste przed wejściem do drzewa | tworzenie ich w kodzie | edytor, testy |
| Błąd parsowania `test_stage_1a.tscn` | `ext_resource` za `sub_resource` | poprawiona kolejność | testy |
| Stopy NPC w gruncie | siatka Terrain3D różni się od danych do 0,26 m, do tego zbocza | próbkowanie wysokości Terrain3D pod obiema stopami + 2 cm | render, test_village_npcs |
| Lustrzany bruk w miastach | alfa mapy kolorów Terrain3D liczona jako wilgoć (`1 − 2a`) | override shadera ignoruje alfę | render |
| Okrągłe kałuże-soczewki na torfie | plamy w kanale szorstkości tekstury | wygładzony kanał, spłaszczone normalne, gradient brzegu | rendery |
| Szklista kałuża i plastikowe patyki w lesie | za mocna maska wilgoci na roślinności | brak kałuż na roślinności, łagodniejsze progi | render |
| „Papierowe” bryły zabudowy | CULL_DISABLED, odwrócona kolejność wierzchołków, kolory sRGB czytane jako liniowe | CULL_BACK, poprawiony `_tri`, `vertex_color_is_srgb` | test_feedback_audio_cleanup, rendery |
| Za ciemny teren i brzegi | albedo średnio ok. 0,12 sRGB, podwójne przyciemnianie mokrości | jaśniejsze albedo brzegu, `WETNESS_RGB_DARKEN = 0.08`, gamma 0,78 | pomiar jasności |
| Za mocne wywijanie bronią, ręce obok rękojeści | postawy i chwyty FPP | poprawione postawy, chwyty i warianty ataków | rendery każdego ataku |
| Sztylety nie dźgały | klipy cięcia zamiast pchnięcia | nowe klipy pchnięć | test_combat_clip_directions |
| Mokra trawa na całej mapie | wilgoć wpisana w teksturę | cofnięte; wilgoć tylko z maski | test_shaders_materials |
| Przeciwnicy AI stawali 0,7 m od gracza (twarz w kamerze) | brak minimalnego dystansu | cofanie się poniżej 1,05 m (B19) | próba w świecie: ≥ 1,1 m |
| Strzelcy z kuszą podchodzili w czasie przeładowania na 1,8 m, a po pierwszej poprawce stali biernie na granicy 30 m | marsz do gracza w czasie przeładowania | `prefer_range` 16 m, `keep_distance` 7 m (B25) | test_crossbow (keeps_distance), próba w świecie: 15,3–16,1 m |
| Ping-pong parry, kusza uzbrajająca parry, ciosy przez mury, unik nie przerywał zamachu, skok nadpisywał ładowanie, śmierć nie czyściła zoomu i combo, bełt wbijał się w powietrze za martwym manekinem (22.12 ok. 15:05, autor niepotwierdzony) | — | poprawki w `melee_weapon_controller.gd`, `bolt_projectiles.gd`, `player_controller.gd` | test_combat_bugfixes (6) |

### 3.2 Optymalizacje

- **Roślinność i rekwizyty w kawałkach:** MultiMesh z `visibility_range`. Lasy, krzaki i rekwizyty w kawałkach 256 m, roślinność przyziemna w kawałkach 128 m.
- **Teren:** Terrain3D z LOD clipmapy wokół kamery.
- **NPC:**
  - centralny tick zamiast `_process` w każdym aktorze;
  - ręczne zapętlanie klipów;
  - osady dalej niż 140 m od gracza są ukryte i nie animują się.
- **Przeciwnicy AI:**
  - aktywacja tylko w promieniu 110 m, pula instancji, budżet 2 pojawień na 0,25 s;
  - LOD animacji: pełne tempo do 30 m, 20 Hz do 70 m, 8 Hz dalej;
  - uśpienie stojących dalej niż 53 m;
  - linia wzroku sprawdzana co 0,2 s z rozłożeniem między przeciwników;
  - wypiek nawigacji w wątku tła;
  - trójkąty przeszkód liczone raz na CPU, bez odczytu siatek z GPU.
- **Pomiar FPS 23.12** (okno 1152 × 648, bez vsync, `start_region.tscn`, w tle 2 agenty AI na CPU):

  | Sytuacja | Średnio | 1% low |
  |---|---|---|
  | Eksploracja przy spawnie | 105–109 FPS | ok. 35 FPS |
  | 12 wrogów w walce wokół gracza | 33–34 FPS | ok. 8 FPS |
  | 6 ragdolli i 6 żywych wrogów | 65–91 FPS | 15–21 FPS |

  - Liczba draw calli w walce się nie zmienia, więc koszt walki to CPU na wroga (AI, animacja, ruch), ok. 1,7 ms na postać.
  - Ragdolle są tańsze niż żywi wrogowie.
- **Walka:** DamageCache przelicza obrażenia tylko przy zmianie broni lub progresji.
- **Jakość obrazu bez kosztu shaderów materiałów:** roughness limiter i TAA ograniczają migotanie odblasków.

---

## 4. Systemy i mechaniki

### 4.1 Scena główna i przepływ startu

`scenes/world/terra_incognita.tscn` zawiera węzły: `Sun`, `SkyBounceFill`, `Terrain`, `PropDecorator`, `GroundFoliage`, `IslandLandmarks`, `Player`, `BasicHUD` i `WorldMapOverlay`. Skrypt `terra_incognita_world.gd` przy starcie kolejno:

1. ładuje środowisko świata;
2. stawia gracza na punkcie startowym (POI ze `spawn_poi_id`);
3. tworzy mieszkańców osad (`VillageNpcs`);
4. tworzy reżysera przeciwników (`EnemyDirector`);
5. ustawia kamerę dla LOD Terrain3D, mieszkańców i przeciwników.

### 4.2 Sterowanie

| Akcja | Klawisz | Uwagi |
|---|---|---|
| `move_forward` / `move_backward` / `move_left` / `move_right` | W / S / A / D | ruch względem kamery |
| rozglądanie | mysz | `toggle_cursor` (Tab) zwalnia kursor |
| `jump` | Spacja | działa także przy 0 staminy |
| `dodge` | Alt | 2× Alt = przewrót |
| `attack_light` / `attack_heavy` | LPM / PPM | PPM trzymany = ładowanie; sztylet: seria; kusza: LPM strzał, PPM trzymany celowanie |
| `parry` | brak klawisza (B12) | okno czasowe przed trafieniem |
| `bron_1`–`bron_5` | 1–5 | sztylety, miecz 1H, miecz 2H, topór, kusza |
| `przeladuj` | R | przeładowanie kuszy; pusta kusza przeładowuje się też od LPM i automatycznie |
| `zmiana_broni` | brak (B14) | — |
| `interact` | F | podnoszenie broni ze stojaka, oskórowanie martwego zwierzęcia |
| `mapa` | M | mapa wyspy |
| `postac` | C | okno postaci: zdolności, perki, punkty nauki (Esc też zamyka) |
| `wrogowie_przelacz` | F7 | przeciwnicy AI włącz/wyłącz |
| `niesmiertelnosc` | F9 (od 23.12; F8 zatrzymuje grę w edytorze) | HP nie spada (tryb testowy) |
| `npc_dodaj` / `npc_usun` / `npc_auto` | = albo + (numeryczna) / − / P | tylko scena testu NPC |

### 4.3 Wspólny system postaci (gracz i przeciwnik AI)

- **Wejście:** `CombatInput` (`scripts/player/combat_input.gd`) czyta InputMap. `AiCombatInput` (`scripts/ai/ai_combat_input.gd`) to te same metody z wirtualnymi przyciskami. PlayerController i MeleeWeaponController nie wiedzą, kto steruje.
- **PlayerController** (`player_controller.gd`):
  - drużyna `team_group` i cele broni `hostile_group` (gracz: `player` → `enemies`; AI: `enemies` → `player`);
  - `outgoing_damage_scale`, `take_hit(...)`, `knockback(...)`, `revive()`, sygnał `died`, `god_mode`, `use_world_sfx`.
- **MeleeWeaponController:**
  - cel to żywa postać z grupy `hostile_group`, która ma `take_hit`;
  - manekiny dostają wywołanie z 4 argumentami, postacie z 6 (z atakującym i `can_parry`);
  - gałąź dystansowa (kusza): `fire_ranged`, `start_reload`, `apply_projectile_hit` — bełt liczy obrażenia tym samym combo, DamageCache i mnożnikiem co cios.
- **Warstwy kolizji:**
  - 1 `swiat_i_gracz`: świat, gracz, manekiny;
  - 3 `postacie_ai`: przeciwnicy AI;
  - maska gracza: warstwy 1 i 3; maska hitboxów broni: warstwy 1 i 3;
  - linia wzroku AI sprawdza tylko warstwę 1, więc inni przeciwnicy nie zasłaniają.

### 4.4 Ruch, stamina, uniki

| Parametr | Wartość |
|---|---|
| Chód / bieg | 3,2 / 5,2 m/s (sprint usunięty 22.12) |
| Przyspieszanie / hamowanie | 30 / 38 m/s², w powietrzu 9 m/s² (0 → 5,2 m/s w 11 klatkach) |
| Skok | 5,6 m/s, grawitacja 14,5 m/s² |
| Unik | 8,5 m/s, 0,40 s |
| Przewrót | 9,4 m/s, 0,66 s, okno 2× Alt 0,45 s |
| Ładowanie ciężkiego ciosu | prędkość ×0,72 |
| Stamina | 200 (gracz i przeciwnicy AI), +25/s po 2 s (po wyzerowaniu po 3,5 s) |
| Koszty (B13, obniżone 22.12 decyzją użytkownika) | unik 6, przewrót 10 (unik + 4), skok 6, lekki cios 7, ładowanie ciężkiego 14/s; dawniej: 10, 16, 6, 12, 25/s i sprint 11/s |

### 4.5 Kamera FPP

- **Obiektyw:** FOV 78°, near 0,04 m, pochylenie ±82°, czułość myszy 0,0024.
- **Kolizja:** sonda o promieniu 0,18 m z marginesem 0,06 m.
- **Head bob:** faza wg przebytej drogi, amplituda rośnie z prędkością, ugięcie przy lądowaniu (B16).
- **Unik i przewrót:**
  - w uniku kamera podąża za głową (obrót 0,85, wygładzanie 14);
  - w przewrocie pełny obrót wg postępu 0,12–0,8, a ciało jest wtedy ukryte.
- **Patrzenie w dół:** obiektyw przesuwa się o (0; 0,12; −0,18) × sin(kąt w dół) (B16). Kotwica kolizji przesuwa się razem z nim.

### 4.6 Animacje

`CharacterAnimator` (`scripts/animation/character_animator.gd`) czyta kontrakt `data/anim_map.json`:

- `rig_scene` i `bones`;
- `hand_mount_rotation_deg` i `hand_mount_offset`;
- `locomotion_clips`;
- `weapons.<id>`: `model`, `dual_wield`, `two_handed`, `grips`, `idle_clip`, `light_clips`, `heavy_charge_clip`, `heavy_release_clip`; topór dodatkowo `forward_blade_axis`; opcjonalnie `tpp_idle_clip`;
- `attack_variants`, `attack_variant_history` (2), `attack_speed_jitter` (0,05), `attack_blend_time` (0,1 s) i `hit_windows`;
- opcjonalnie `reactions` (`hit_light`, `hit_heavy`, `death`). Tej sekcji jeszcze nie ma w pliku; animator używa wtedy `Hit_Chest`, `Hit_Head` i `Death01`.

Animator:

- wysyła sygnały `hit_window_changed` i `action_clip_finished`;
- buduje klipy warstwowe „<ruch>+<postawa>”;
- ma tryb `third_person` i LOD `set_update_rate(hz)`.

### 4.7 Walka: obrażenia, combo, parry, HP

| Broń | AS | A₀ domyślne (zakres) | Lekki cios gracza (STR 10, U 0) | Lekki cios przeciwnika AI (×0,09) |
|---|---|---|---|---|
| Sztylet (×2) | 2,0 | 85,5 (36–135) | ok. 92 | ok. 8 |
| Miecz 1H | 1,1 | 124,5 (100–149) | ok. 134 | ok. 12 |
| Miecz 2H | 0,9 | 150 (150–199, B10) | ok. 162 | ok. 15 |
| Topór | 0,85 | 213,5 (164–263) | ok. 230 | ok. 21 |
| Kusza (bełt, B25) | 0,4 | 200 (160–240) | ok. 216 | ok. 19 |

- **Wzór:** przy STR 10 i U 0 mnożnik B = 1,078. Ciężki cios mnoży A·B przez 1,5. Premia combo Cₙ = S(n − 1).
- **HP z tabeli:**
  - bohater: poziom 1 = 150, poziom 60 ≈ 5457;
  - wróg: poziom 1 = 150, 2 = 241, 3 = 386, 5 = 782, 10 = 2143;
  - przeciwnicy AI losują poziom 1–3.
- **Parry:** okno 150–250 ms od własnej akcji do trafienia wroga. Ten sam mechanizm mają przeciwnicy AI (B24, zatwierdzone 22.12). Bełtu nie da się sparować; unik z nietykalnością przepuszcza bełt.

### 4.8 Wrogowie

- **Manekiny** (`EnemyMannequin`) służą do testów areny `test_stage_1a`: kategorie wagi i telegrafowany cios do ćwiczenia parry.
- **Przeciwnik AI** (`EnemyCombatant`, dziedziczy po PlayerController):
  - stany mózgu: IDLE, CHASE, SEARCH, DEAD;
  - zasięgi ciosu: sztylet 1,5 m, miecz 1H 1,9 m, miecz 2H 2,2 m, topór 2,1 m;
  - ciężki cios w 25% ataków, przerwa między atakami 0,15–0,8 s;
  - bez sprintu (22.12): dystans skracają biegiem i przewrotem do przodu; cofanie się poniżej 1,05 m;
  - uniki i przewroty (sekcja `evasion`): unik na zamach gracza 35% (ciężki 55%), czas reakcji 0,06–0,18 s, przerwa 1,2–2,4 s, zapas staminy 7;
  - ogłuszenie po trafieniu 0,35 s (lekkie) i 0,7 s (ciężkie);
  - podskok i obejście bokiem, gdy utknie;
  - ciało znika po 8 s.
- **Reżyser** (`EnemyDirector`):
  - 420 rekordów w stadach co najmniej 40 m od siebie, członkowie stada co najmniej 3,5 m od siebie;
  - poza wodą i stromizną, co najmniej 30 m od osad i 60 m od startu;
  - aktywacja do 110 m, zwolnienie do puli powyżej 150 m (gdy nie ściga), limit 64 aktywnych;
  - przy pojawieniu promień do gruntu (±0,6 m od terenu) i test kapsuły na kolizje;
  - poległy wraca po 75 s, gdy gracz jest dalej niż 60 m;
  - presja co 8 s: jeśli w natarciu jest mniej niż 6, ruszają najbliżsi w promieniu 130 m;
  - śmierć gracza: po 3,5 s odrodzenie na starcie z 2 s nietykalności.
- **Nawigacja** (`EnemyNavBaker`):
  - obszar 180 × 180 m wokół gracza, ponowny wypiek po 40 m ruchu;
  - teren z siatki co 2 m, bez głębokiej wody (poniżej −0,9 m);
  - 642 statyczne kształty kolizji świata;
  - komórka 0,25 m, promień agenta 0,5 m.
- **Strzelcy z kuszą** (sekcja `ranged`, B25): strzał do 30 m, celowanie 0,35–0,7 s, strzał przy zwróceniu ≥ 0,95, rozrzut 0,8° + 0,05°/m, wyprzedzenie 50% ruchu gracza, przeładowanie ×1,25 (2,75 s), marsz do 16 m, cofanie poniżej 7 m.
- Wszystkie wartości są w `data/ai_enemies.json` (B19 i B21 zatwierdzone bez zmian 22.12).

### 4.9 Teren i świat

Dane świata powstają w Blenderze (sekcja 2.13) i trafiają do `data/terrain/`. `TerrainData` wczytuje wysokości, POI i lokacje bez sceny. `TerraIncognitaTerrain` buduje:

- Terrain3D, z ręcznie tworzonymi materiałem i zasobami (null przed wejściem do drzewa);
- override shadera `terrain_wet.gdshader`;
- wodę `materials/water.tres`;
- znaczniki POI;
- `WorldDressing`.

Lokacje mają place o promieniach zgodnych z `PAD_RADIUS_M` z generatora.

### 4.10 Wygląd: parametry wilgoci i dna rzeki

| Parametr | Wartość (B22) |
|---|---|
| Maska | 2 próbki w świecie: 90 m i obrócona 37 m; `wetness_amount` 0,55, próg 0,6, kontrast 1,3 |
| Kałuże | tylko przy wet > 0,7, poza roślinnością; szorstkość ≥ 0,45, specular ≤ 0,5 |
| Roślinność (warstwy 0 trawa, 1 las, 9 mech; maska 515) | przyciemnienie ≤ 0,08, szorstkość najwyżej −0,2, min. 0,55 |
| Sucho | szorstkość ≥ 0,85 |
| Brzeg | pełna wilgoć na linii wody, smoothstep do 2,25 m (±0,75 m z maski) |
| Dno rzeki | kafel 25 m i 34 m, przejście 0,6 m, AO 0,35, kamienie z warstwy 7 (otoczaki) |
| Gamma albedo | 0,78 (B23) |

### 4.11 Dźwięk

`WorldSFX` syntetyzuje próbki raz i trzyma je w pamięci statycznej. Rodzaj podłoża odczytuje z mapy kontrolnej Terrain3D. Gracz słyszy dźwięki w 2D, NPC brzmią w 3D z wygaszaniem. `CombatFeedback` dodaje warstwowe dźwięki trafień i parry. Przeciwnicy AI nie tworzą WorldSFX; ich kroki grają w 3D przez statyczne funkcje WorldSFX (`use_spatial_npc_footsteps`). Kusza ma syntetyczne dźwięki 3D strzału, przeładowania, wbicia i trafienia (`RangedWeapon.sound`).

### 4.12 NPC

- `NpcActor` ma 9 zachowań z wagami, przyklejanie do gruntu (`ground_height`, `snap_to_ground`) i omijany środek (`avoid_center_radius`, np. studnia).
- Scena testu obciążenia przyjmuje parametr `--npc-ramp=` z linii poleceń i zapisuje pomiary do `user://npc_benchmark_*.csv`.
- `VillageNpcs`:
  - promień placu 11, 8 albo 7 m (miasto, miasteczko, wioska), studnia 1,8 m;
  - wysokość stóp z próbek ±0,22 m.

### 4.13 HUD i mapa

Od 23.12 HUD wg `claude/hud.md`: kute paski HP i kondycji na dole na środku z przedziałkami, poziom i XP na górze, liczby obrażeń, combo „xN” (zeruje się po 3 s bez trafienia albo przy innym wrogu, `combat_feel.json` → `hud.combo_timeout_sec`), „Critical hit!”, lód/ogień, słabe trafienia szarą cyfrą, czerwony szum przy obrażeniach, pole akcji w prawym górnym rogu, paski HP wrogów w walce (do 28 m, chowane za ścianami). Nowe sygnały `MeleeWeaponController.hit_info` i `elemental_damage`. Pliki: `scripts/ui/hud_style.gd`, `forged_bar.gd`, `hit_popups.gd`, `action_feed.gd`, `damage_overlay.gd`, `enemy_bars.gd`, `shaders/damage_overlay.gdshader`; test_hud_layout 8/8. Cząsteczki ognia, lodu i eksplozji rysowały się jako kwadraty ok. 1 m (brak `billboard_keep_scale`): poprawione przez koordynatora na miękkie punkty, bez sprawdzenia w oknie. B190: przeciwnicy AI zachowują stare zasady combo.

- `BasicHUD` odbiera sygnały gracza i kontrolera broni (m.in. `hp_changed`, `stamina_changed`, `weapon_charge_changed`) i pokazuje HP, staminę, combo i ładowanie. Z kuszą: celownik (kropka i 4 kreski, zwężają się przy celowaniu) i stan „Kusza: gotowa / przeładowanie N% / pusta” z paskiem (sygnał `ranged_state_changed`).
- Reżyser przeciwników ma własną linię stanu w prawym górnym rogu: aktywni, w pościgu, pokonani, na mapie, F7 i F8. Ma też komunikat „Poległeś — powrót za N s”.
- `WorldMapOverlay` pokazuje kartę wyspy z ikonami i znacznikiem gracza oraz zwalnia kursor na czas mapy.
- Od 22.12 HUD pokazuje też poziom i pasek doświadczenia, komunikaty awansu, nowego perka i blokady broni oraz „Krytyczne!” przy krytyku. Tworzy okno postaci (`CharacterWindow`, klawisz C), które zwalnia kursor i przez `CombatInput.push_ui_block()` zatrzymuje ruch, walkę i obrót kamery gracza.

### 4.14 Zmiany w `project.godot`

- 25.12 (koordynator): akcja `parry` usunięta (nie miała klawisza; kontra zniesiona decyzją użytkownika 24.12), `test_phase0_foundation` 3/3.
- 23.12 (koordynator): nowa akcja `mikstura` = E (mikstura lecząca, nieskończona, 40% maks. HP rozłożone na 4 s, następna dopiero po zakończeniu leczenia; `combat_feel.json` → `potion`, B200; test_potion 4/4).
- 23.12 ok. 17:00 (koordynator, na prośbę agenta światła): `rendering/lights_and_shadows/directional_shadow/soft_shadow_filter_quality` 4 → 3 i `positional_shadow/soft_shadow_filter_quality` 3 → 2 (oszczędność 0,1–0,8 ms). Kopia: `~/echoes-archiwum-2026-12-23/project_przed_cieniami_1700.godot`.
- `run/main_scene` = `scenes/world/world_map.tscn` (od 23.12, mapa świata z `world.blend`; wcześniej `pentagram_arena.tscn`, `start_region.tscn`, porzucony, i `terra_incognita.tscn`); funkcje 4.8, Forward Plus.
- **Akcje wejścia:**
  - ruch, `jump`, `interact`, `toggle_cursor`, `attack_light`, `attack_heavy`, `dodge` (`parry` usunięte 25.12);
  - `bron_1`–`bron_4`, `npc_dodaj`, `npc_usun`, `npc_auto`, `zmiana_broni`, `mapa`;
  - `wrogowie_przelacz` (F7) i `niesmiertelnosc` (F9 od 23.12, wcześniej F8), dodane 22.12;
  - `bron_5` (5) i `przeladuj` (R), dodane 22.12 (kusza);
  - `sprint` (Shift) **usunięty** 22.12 (decyzja użytkownika);
  - `postac` (C, `physical_keycode` 67) **dodany** 22.12 (okno postaci); InputMap ma 25 akcji.
- `[layer_names]`: `3d_physics/layer_1="swiat_i_gracz"`, `3d_physics/layer_3="postacie_ai"` (22.12), `3d_physics/layer_9="ragdoll"` (23.12).
- `[editor_plugins]`: `zylann.hterrain` wyłączony, ponownie włączony i ostatecznie usunięty 23.12 (dodatek w archiwum, HTerrain usunięty z `world.tscn`) (decyzja użytkownika: scena `wolrd.tscn` przywrócona pod nazwą `scenes/world/world.tscn` razem z `scenes/world/baked/`, dodatkiem i skryptami `ground_foliage.gd`, `island_landmarks.gd`, `prop_decorator.gd`, `prop_scatter_planner.gd`, `structure_placer.gd`, `data/terrain/structures.json`).
- Akcja `blok` = Shift (23.12), wstawiona po `parry`; akcja `parry` nie ma klawisza (parowanie to wciśnięcie bloku w oknie ciosu).
- `[physics]`: silnik Jolt Physics.
- `[rendering]`:
  - d3d12 na Windows, multi-bounce occlusion;
  - screen-space roughness limiter (0,6 / 0,35), TAA;
  - miękkie cienie (jakość 4 kierunkowe, 3 punktowe).
- `[editor_plugins]`: Terrain3D.
- Poza plikiem projektu, w `scenes/player/player.tscn` gracz dostał `collision_mask = 5`, żeby zderzał się z przeciwnikami AI.

---

## 5. Praca agentów AI

### 5.1 Agenci tej sesji (Claude Code)

Zasady pracy:

- naraz pracują najwyżej 3 agenci;
- każdy plik ma jednego właściciela;
- `project.godot` i haki integracyjne zmienia tylko koordynator;
- agenci nie zmieniają `claude/*.md` bez zgody użytkownika;
- wartości do potwierdzenia oznaczają `TODO(blocker: Bn)`.

| Agent | Zakres | Rezultaty | Status |
|---|---|---|---|
| Koordynator (główna sesja) | rozdział zadań, scalanie, `project.godot`, testy | podążanie kamery za unikiem i przewrotem, patrzenie w dół, klawisze 1–4, poprawki błędów edytora, test obciążenia NPC, mieszkańcy osad i stopy na gruncie, uporządkowanie Terrain3D, przeciwnicy AI (sekcja 2.12), kusza (mechanika, strzelcy AI, HUD), ten dokument | aktywny |
| Agent modeli broni | modele i tekstury broni | 4 bronie `.glb` z teksturami PBR „prawdziwa stal”; 22.12 kusza `crossbow.glb` (przerwana limitem API w nocy, dokończona po wznowieniu) | zakończony (22.12) |
| Agent terenu i świata | teren, lokacje, Terrain3D, mapa, zabudowa | 21–22.12: 48 lokacji (z koordynatorem), teren na Terrain3D z 13 warstwami, 18 zestawów tekstur terrain_v2 (generowane z szumu; plansza od użytkownika tylko jako inspiracja kolorystyki), mapa M, łagodne brzegi, rzeki do brodzenia. 22.12: poprawka kolejności wierzchołków i kolorów sRGB w zabudowie, jaśniejsze albedo brzegu, `ROUGH_RANGES` w generatorze, usunięty nieużywany `M_rock23_black_tp.tres` | zakończony (22.12) |
| Agent animacji | klipy, postawy FPP, chwyty, warianty | postawy i chwyty FPP, 5 lekkich wariantów na broń i warianty ciężkich (szum, inna perspektywa, inny kąt), warstwa tułowia, pchnięcia sztyletów, `Roll_FPP`; klipy TPP przeciwników (postawy, reakcje, śmierci), 15 klipów kuszy; rig `character_rig_clips.glb` ma 137 animacji | 🔄 przerwany limitem API ok. 02:20, wznowiony 16:50: kusza na prawdziwym modelu, sięganie w TPP |
| Agent modeli i animacji zwierząt | `assets/models/wildlife/`, `generate_wildlife.py`, `data/wildlife_anim.json` | 5 modeli `.glb` wg zdjęć referencyjnych użytkownika (ryś, niedźwiedź, czarne wilki), 2048², klipy z kontraktu i dodatkowe, test_wildlife_assets (6) | zakończony (22.12) |
| Agent AI zwierząt i polowania | `scripts/wildlife/`, `data/wildlife.json`, haki w świecie, broni i HUD | WildlifeActor, WildlifeDirector, 190 zwierząt, polowanie i trofea, 22 testy | zakończony (22.12) |
| Agent jaskini J-17 | `generate_cave_j17.py`, `assets/models/caves/`, `cave_j17.gd`, haki w `terra_incognita_terrain.gd` | jaskinia z tunelem, komorą, korytarzem i legowiskiem, 5 testów, zrzuty | zakończony (22.12) |
| Agent shaderów i wyglądu | `shaders/`, `materials/`, `environment/` | shader wody, hit flash, środowiska świata i areny, niebo z chmurami i gwiazdami, gładkie cieniowanie broni, miękkie światło, maska wilgoci, override terenu, gradient brzegu, dno rzeki, matowanie tekstur, poprawki lasu | zakończony (22.12) |

### 5.2 Agenci zdefiniowani w `.agents/agents/`

Te definicje założył użytkownik poza tą sesją:

| Definicja | Zakres wg opisu | Ślady w projekcie |
|---|---|---|
| `world-generator.md` (21.12) | świat, biomy, lochy, architektura, oświetlenie | zabudowa, budowle i światła (sekcja 2.8) |
| `weapon-modeler.md` (21.12) | broń biała i dystansowa, PBR | broń biała tak, **dystansowej brak** |
| `ragdoll-specialist.md` (21.12) | ragdolle, PhysicalBone3D, upuszczanie broni | **brak implementacji** (B15; brak `scripts/physics/`) |
| `attack-animator.md` (21.12) | animacje ataków FPP/TPP, hitstop, flinch kamery | hitstop tak; flinch kamery brak |
| `environment-texturer.md` (22.12) | tekstury PBR i teksturowanie całego terenu | tekstury terenu i zabudowy |
| `prop-decorator.md` (22.12) | modele i rozmieszczenie rekwizytów | 18 rekwizytów, PropDecorator (sekcja 2.8) |

- **Autorstwo niepotwierdzone:** w tym samym czasie co agenci sesji (21–22.12) ktoś dodał rekwizyty, roślinność, obiekty krajobrazu, budowle ze światłami, WorldSFX, zmiany w CombatFeedback oraz sprzątanie (CULL_BACK, czerwony błysk, usunięcie low poly girl i starych tekstur Terrain3D). Autorstwa nie da się potwierdzić, bo projekt nie ma historii git.
- **Antigravity IDE (`agy`):** 22.12 ok. 02:10–02:20 w systemie działał agent Antigravity z dostępem do katalogu projektu; uruchamiał testy, a w tym czasie zmieniały się `world_dressing.gd`, `ground_foliage.gd`, `prop_decorator.gd`, `foliage_wind.gdshader`, `water.tres`, `world_environment.tres` i `test_terrain_beautification.gd`. Prawdopodobnie część zmian „autor niepotwierdzony” pochodzi od niego; bez git nie da się tego potwierdzić.
- **Nieaktualne definicje:** `attack-animator.md` i `ragdoll-specialist.md` odwołują się do klas ze starej wersji (`PlayerWeaponController`, `FPPBodyAnimator`, `EnemyBase`, kości `DEF-*`). Obecne odpowiedniki to `MeleeWeaponController`, `CharacterAnimator`, `EnemyMannequin`/`EnemyCombatant` i kości profilu humanoidalnego.

---

## 6. Testy

### 6.1 Jak uruchomić

```bash
godot --headless --path . -s res://tests/run_tests.gd
```

W środowisku bez zapisu do katalogu domowego (np. w sandboksie agenta) dodaj na początku `HOME=<zapisywalny katalog>`.

Po dodaniu nowego `class_name` najpierw uruchom `godot --headless --path . --import`. Runner szuka plików `tests/test_*.gd`, uruchamia każdą metodę `test_*`, wypisuje `ok` albo `FAIL` i kończy się kodem 1, gdy coś zawiedzie. Test bez asercji liczy się jako błąd.

### 6.2 Ostatni przebieg

- **2026-12-22, ok. 20:10 (zdolności i perki; agenci animacji w trakcie edycji):** 172/204 w 33 zestawach.
  - 4 błędy moje: gracz dostaje teraz o 7% mniej obrażeń (Budowa 10), a U ze Sprawności 10 wynosi 13 zamiast 0. Poprawione: `test_combat_bugfixes`, `test_crossbow`, `test_phase3_melee_parry_mannequins`. Po poprawce przechodzą osobno, razem z test_combat_formulas i test_progression_perks (24/24).
  - 23 błędy w zwierzętach i scenie świata: `wildlife_actor.gd` wywołuje funkcje, których agent zwierząt jeszcze nie dopisał (`_tick_leap`, `_tick_circle` itd.), więc skrypt się nie kompiluje.
  - 5 błędów w test_enemy_behaviour: nowy zestaw agenta zachowań, praca w toku.

- **2026-12-22, ok. 18:40 (z modelami zwierząt):** 157/158 OK w 31 zestawach; błąd `test_lynx_ambushes_unaware_player_and_flees_when_watched` (test oczekiwał klipu Walk przy skradaniu, AI używa teraz Stalk) poprawiony w teście, po poprawce ten test i 2 nowe testy zwierząt przechodzą.
- **2026-12-22, ok. 17:40 (po usunięciu sprintu, staminie 200, unikach AI):** 148/150 OK. Błędy: `test_cave_j17` (szerokość komory 26,4 m > 26 m, agent jaskini w toku — jego późniejszy pełny przebieg 150/151) i `test_wildlife::test_real_models_present_with_contract_clips` (brak modeli zwierząt).
- **2026-12-22, ok. 16:30 (kusza, poprawki walki; przed zwierzętami):** 116/116 OK w 28 zestawach, kod wyjścia 0. Agent modelu kuszy po dodaniu `crossbow.glb`: 116/116 OK.
- Import: 1 błąd skryptu z wtyczki Terrain3D (`double_slider.gd:25`), kod zewnętrzny.
- **Log:**
  - 3× błąd Terrain3D „Cannot find clipmap target or active camera” (headless, bez kamery);
  - przy wyjściu błędy o wyciekach RID (ciała, obszary i kształty Jolt, tekstury) i stronach alokatora.

### 6.3 Zestawy testów

| Zestaw | Testy | Co sprawdza |
|---|---|---|
| test_phase0_foundation | 2 | katalogi, scena główna, akcje InputMap |
| test_combat_formulas | 8 | klasy S1–S5, wzory i punkty z kalkulatora oraz symulacji, cache, combo, bronie, HP, progresja (Z1.1–Z1.5; od 22.12 zasady Zdolności.md) |
| test_progression_perks | 24 | poziomy i XP, 245 pkt do poziomu 50, zdolności 10–70 i ich działanie, kolejność i koszt perków, add/set, krytyki, Taktyka, Niezłomność, redukcja obrażeń, kondycja, ruch i unik, blokada broni Siłą, DOT, spowolnienie, zamrożenie, eksplozja, zastraszenie, XP za zabójstwa, okno postaci, HUD, blokada wejścia |
| test_phase2_locomotion_stamina | 5 | chwyty broni i ostrze topora, liczniki staminy 3 s / 5 s, i-frames, stany ruchu, kolizja kamery |
| test_stamina_regen_after_depletion | 1 | regeneracja po wyczerpaniu przez ładowanie ciosu |
| test_head_bob | 8 | bujanie głowy i kamera FPP |
| test_camera_evade_follow | 4 | kamera w uniku i przewrocie, pełny obrót bez odkręcania |
| test_fpp_head_hidden | 1 | głowa ukryta w FPP |
| test_player_character | 2 | manekin z klipami walki, montaż broni po retargecie |
| test_combat_clip_directions | 8 | kierunki ciosów, postawy, warstwa tułowia, warianty |
| test_phase3_melee_parry_mannequins | 4 | okno parry na klatkach fizyki, hitboxy tylko w oknach animacji, ładowanie, 3 reakcje wagi i bierność w locie, modele wrogów |
| test_phase3_hud | 4 | HUD: HP, stamina, combo, ładowanie (Z5.4; w nazwach testów `z3_6`) |
| test_weapon_pickup | 1 | podnoszenie broni klawiszem F |
| test_weapon_slot_keys | 2 | klawisze 1–4 |
| test_crossbow | 7 | dane i klawisz 5, bełt gracza trafia i automatyczne przeładowanie, przeładowanie blokuje strzał i unik je restartuje, zoom i wolniejszy ruch, strzelec AI przez sojuszników, dystans strzelców, wbicie w mur i przelot w uniku |
| test_combat_bugfixes | 6 | kontra po parry, kusza bez parry wręcz, mur blokuje ciosy, unik przerywa zamach, reset po śmierci, bełt za martwym manekinem |
| test_tpp_enemy_clips | 3 | postawa TPP z bronią przed sobą bez przenikania, kontrakt reakcji i garda, śmierć kończy się leżeniem nad gruntem |
| test_feedback_audio_cleanup | 4 | CULL_BACK i kolory zabudowy, czerwony błysk i hitstop, WorldSFX, usunięte pliki |
| test_footstep_audio | 4 | warianty kroków, brak powtórzeń, głośności, kroki NPC w 3D |
| test_shaders_materials | 7 | woda, hit flash, środowiska, niebo, maska wilgoci i override, maska dna |
| test_environment_textures | 3 | tekstury PBR, 13 warstw, materiały zabudowy |
| test_terrain | 6 | dane terenu, morze i góry, POI, kolizja i woda, gracz na gruncie, teren zapasowy |
| test_world_locations | 7 | 48 kodów z typami, ląd, odstępy, płaskie miasta i wyniesione zamki, place, 48 ikon mapy, start świata bez błędów |
| test_structures | 2 | wilgoć mapy kolorów i woda, pochodnie i lampiony |
| test_prop_decorator | 4 | 18 modeli, pokrycie wyspy, uziemienie i odstępy, seed i zagęszczenie |
| test_terrain_beautification | 1 | roślinność przyziemna i obiekty z pocztówek w świecie |
| test_npc_stress | 3 | liczba NPC w górę i w dół, różne zachowania, ramp z pomiarami |
| test_village_npcs | 1 | mieszkańcy w każdej osadzie, na gruncie, wygaszani z odległością |
| test_enemy_ai | 8 | wspólne komponenty, pościg, cios trafia gracza, broń gracza zabija, ostatnia znana pozycja, nawigacja wokół muru, plan na całej mapie, limit i pula |

### 6.4 Weryfikacja wizualna i pomiary

Rendery kontrolne powstały w katalogu tymczasowym sesji i nie są częścią repozytorium.

| Co | Wynik | Uwagi |
|---|---|---|
| Tłum NPC, vsync wyłączony | 25 NPC: 316 FPS; 100: 148 FPS; 400: 101 FPS; 800: 50 FPS (klatka 19,9 ms, tick NPC 2,0 ms) | ograniczeniem jest animacja szkieletów w silniku, nie skrypt |
| Świat z mieszkańcami | ok. 125 FPS, 116 NPC w 19 osadach | — |
| Świat po override shadera terenu | 76–114 FPS | wg agenta shaderów kosztu override'u nie widać |
| Przeciwnicy AI w świecie, 44 s, gracz w miejscu z F8 | 13–16 aktywnych, 6–7 w natarciu, dobiegają po ok. 12–14 s, 50–56 trafień gracza; 75–166 FPS, wypiek nawigacji 0,5–1,3 s w tle, 0 odrzuconych pojawień | pomiar zgrubny, inni agenci renderowali w tym czasie na tym samym GPU |
| Kusza w świecie, 46 s, gracz w miejscu z F8 (22.12, 16:50) | 13 aktywnych, 6 w natarciu, 1 strzelec w natarciu: pierwszy strzał z 29,9 m, potem marsz i trzymanie 15,3–16,1 m; 10 strzałów, 9 trafień; śr. 117 FPS, min 87 | w tle pracowali agenci (Blender) |
| Rendery agentów | las i bruk przed/po, brzeg, dno rzeki, zabudowa M-03 i M-09, ataki każdej broni | ocena wizualna |

### 6.5 Czego testy nie sprawdzają

- wyglądu: oświetlenia, kolorów, póz z zewnątrz (tylko rendery i ocena użytkownika);
- dźwięku w trybie headless (testy liczą wywołania, nie odsłuch);
- eksportu Linux (Z6.3) i pełnego przebiegu wycinka (Z6.1);
- wydajności w długiej sesji i z setkami przeciwników naraz;
- czystego logu (Z6.2), bo w logu są błędy Terrain3D i ostrzeżenia o wyciekach.

---

## 7. Problemy i błędy

| # | Problem | Wpływ | Gdzie | Propozycja |
|---|---|---|---|---|
| P1 | ~~Brak broni dystansowej (B20)~~ — rozwiązane 22.12: kusza | — | `ranged_weapon.gd`, `bolt_projectiles.gd` | — |
| P2 | Przeciwnicy używali postaw FPP — częściowo rozwiązane: postawy TPP, reakcje i śmierci (test_tpp_enemy_clips); ataki nadal z klipów FPP | ataki z zewnątrz mogą wyglądać nienaturalnie | `anim_map.json` | zrzuty z zewnątrz |
| P3 | ~~Automatyczne parry przeciwników (B24)~~ — zamknięte 22.12: zostaje (decyzja użytkownika) | — | `parry_system.gd` | — |
| P4 | Błędy i ostrzeżenia w logu testów | Z6.2 wymaga czystego logu | Terrain3D bez kamery, wycieki przy wyjściu | ustawić kamerę Terrain3D w testach i zwalniać zasoby |
| P5 | Jelec miecza 1H wygląda na wygięty | wygląd broni | `sword_1h.glb` | poprawa modelu |
| P6 | Tempo ataku miecza 2H nie zostało sprawdzone z nowymi klipami (0,58 s) | możliwy rozjazd tempa z AS 0,9 | `data/weapons.json` | test w grze, decyzja |
| P7 | Jasne, okrągłe plamki na gruncie leśnym (widoczne na renderze porównawczym lasu) | wygląd ściółki | źródło nieustalone (tekstura albo rekwizyty) | sprawdzić warstwę lasu (nr 1) i rekwizyty |
| P8 | Wysokość siatki Terrain3D różni się od danych do 0,26 m | obiekty stawiane z danych mogą wisieć albo tonąć | `terrain_data.gd` | wysokość z Terrain3D (`data.get_height`), tak jak dla NPC i przeciwników |
| P9 | Brak repozytorium git | brak historii i autorstwa zmian, trudny powrót do poprzedniego stanu | katalog projektu | `git init` i commit stanu (decyzja użytkownika) |
| P10 | Pliki źródłowe paczek w katalogu głównym (low_poly_girl, Unarmed, RPG-Character, Unity/, Unreal Engine/, Godot/, PDF, importery) | bałagan, dłuższy import; eksport je pomija | katalog główny | przenieść do katalogu źródeł albo usunąć (decyzja użytkownika) |
| P11 | `vendor/terrain3d_demo` w projekcie | dłuższy import, sceny demonstracyjne | `vendor/` | usunąć po potwierdzeniu, że nic z niego nie korzysta |
| P12 | Nieużywany shader `water_surface.gdshader` | martwy plik | `shaders/` | usunąć |
| P13 | Dokumenty `claude/*.md` i definicje agentów są nieaktualne | mylące nazwy plików i klas (np. `player_weapon_controller.gd`, `enemy_base.gd`) | `claude/`, `.agents/agents/` | aktualizacja po zgodzie użytkownika |
| P14 | Zabudowa, drzewa i zamki są proceduralnymi placeholderami (B17) | wygląd świata | `world_dressing.gd` | docelowe modele |
| P15 | Nawigacja tylko 180 × 180 m wokół gracza | dalsi przeciwnicy biegną wprost | `enemy_nav_baker.gd` | wystarcza dla walki; ewentualnie kafle nawigacji |
| P16 | Upadek nie zadaje obrażeń (Z2.4) | brak kary za skok z wysokości | `player_controller.gd` | faza 4 |
| P17 | Przeciwnicy nie mają okrzyków ani świstu broni w 3D (kroki 3D są, bez testu), nie robią uników, nie zmieniają broni, po śmierci znikają po 8 s bez ragdolla (B15) | uboższa walka | `enemy_combatant.gd` | zgodnie z „prostym Rush”; dźwięk 3D i ragdoll później |
| P18 | Gracz po trafieniu traci tylko HP i jest odpychany; brak flincha kamery i animacji śmierci | słabsza informacja o trafieniu | `player_controller.gd`, `fpp_camera.gd` | flinch kamery, winieta obrażeń |
| P19 | Agent shaderów w raportach oznaczał swoje wartości jako „B2”, a B2 to zamknięty wzór obrażeń | kolizja numeracji | raporty | wartości shaderów są w tym dokumencie pod B22 i B23 |
| P20 | Bełty są nieskończone (brak amunicji i podnoszenia bełtów) | uproszczenie | `bolt_projectiles.gd` | decyzja przy ekwipunku (B25) |
| P21 | Łuczysko kuszy jest statyczne; zmienia się tylko cięciwa | drobny szczegół wyglądu | `crossbow.glb` | animacja ramion (opcjonalnie) |
| P22 | Dwa narzędzia AI (Claude Code i Antigravity) pracowały na tym samym katalogu bez git | ryzyko nadpisania cudzych zmian | katalog projektu | jedno narzędzie naraz albo git (P9) |

---

## 8. Prace w toku

- **Wrogowie na mapie, krok 1 (zatwierdzony 23.12, czeka na koniec agenta od wrogów):** markery w edytorze (`ENEMY_<Klasa>_<nr>` w węzłach `LOK_*`, eksport do JSON dla testów); W = 5,2 m/s (łotr 1,0 × W, bandyta 0,8 × W, zbir 0,6 × W); bez odradzania na mapie świata (areny wyjątkiem); po śmierci gracza reset wrogów; oddalona grupa wraca na posterunek z zachowanym HP; straż przy bramie klasztoru i na obu końcach mostu; bez jaskiń na `world_map` na razie; pasma poziomów: start 5–6, pola i zagroda 6–7, las i jezioro 7–8, góry i most 8–9, straż klasztoru 9–10; perki wrogów w kroku 2. Dokument projektowy zaktualizowany (sprint i przewrót usunięte, Shift = blok i parry). `world.tscn` bez HTerrain, dodatek zylann i `wolrd.tscn` w archiwum.

- **NPC według konceptu twarzy (oczekuje, 23.12):** `assets/concepts/npc_twarze.png`, 9 twarzy (siwy weteran w zbroi, jednooki w berecie, zakapturzony młodzik, łysy osiłek, stara zakapturzona kobieta, chłop w czapce, siwy w kapturze kolczym, blady zakapturzony, młody z irokezem i kolczykiem). Decyzja użytkownika: NPC zrobi agent od wrogów, jeśli dobrze wyjdzie mu modelowanie bandyty, łotra i zbira.

**Przeciwnicy AI „Rush”** (koordynator):

- [x] Wspólne wejście, wspólny kontrakt trafienia, przeciwnik na komponentach gracza
- [x] Wykrycie, pościg, ostatnia znana pozycja, atak przez okna animacji
- [x] Reżyser: plan na całej mapie, aktywacja, pula, presja, odradzanie
- [x] Nawigacja wokół gracza, LOD animacji i uśpienie
- [x] Testy (8) i próba w świecie, minimalny dystans 1,05 m
- [ ] Podpiąć klipy TPP od agenta animacji i sprawdzić wygląd z zewnątrz (zrzuty)
- [ ] Pomiar wydajności bez innych agentów w tle: 64 aktywnych, 20+ w natarciu
- [x] Decyzje użytkownika 22.12: B19 i B21 bez zmian, parry AI zostaje (B24), broń dystansowa: kusza (B20)

**Kusza** (koordynator, agent modeli broni, agent animacji):

- [x] Mechanika gracza: strzał, celowanie, przeładowanie, bełty, HUD, klawisze 5 i R
- [x] Strzelcy AI: celowanie, strzał przez sojuszników, trzymanie dystansu
- [x] Testy (7) i próba w świecie
- [x] Model `crossbow.glb` z renderami
- [x] Klipy FPP/TPP i wpis `weapons.crossbow` w `anim_map.json`
- [ ] Sprawdzenie klipów na prawdziwym modelu, sięganie dłoni w TPP (agent animacji, w toku)
- [ ] Wartości z System-walki.xlsx (B25, B3)

**Zwierzęta** (2 agenci, od 22.12 16:35):

- [x] Modele, tekstury, szkielety i klipy 5 gatunków (agent modeli, 22.12 ok. 18:10)
- [x] Dokończenie WildlifeActor, reżyser i rozmieszczenie wg biomów
- [x] Polowanie: trafienia bronią białą i kuszą, oskórowanie F, trofea, HUD
- [x] Testy (22) i próba w świecie z sylwetką zastępczą
- [x] Test z prawdziwymi modelami (agent modeli: pełny zestaw 157/157)
- [ ] Zrzuty zwierząt w świecie z ekranem i porównanie z referencjami (wstrzymane: użytkownik korzysta z komputera; skrypt gotowy)

**Sprint, stamina, uniki AI** (koordynator, 22.12):

- [x] Sprint usunięty (kod, InputMap, anim_map, dźwięki, head bob, testy); płynne przyspieszanie
- [x] Stamina 200, niższe koszty, szybsza regeneracja; HUD pokazuje 200
- [x] Przeciwnicy: uniki i przewroty, ta sama stamina; testy i pojedynek
- [ ] Pomiar FPS z ekranem przy walce 8 na 1 (headless 124–145 FPS; pierwszy pomiar z ekranem 1–20 FPS przy dużym obciążeniu maszyny innymi procesami — niewiarygodny, do powtórzenia)

**Jaskinia J-17** (agent jaskini): gotowa, test_cave_j17 5/5; blokery B28.

**Rozbudowa animacji i zachowań (3 agenci, od 22.12 ok. 19:00, polecenie użytkownika):**

- [ ] Klipy humanoidów wg kontraktu (patrol, percepcja, postawy, prowokacje, ataki specjalne, reakcje i powalenia, idle, otoczenie, sekwencje śmierci, emocje) — agent klipów humanoidów, `generate_stage1a_assets.py`, sekcje `behaviour_clips` / `behaviour_meta` w `anim_map.json`
- [ ] Zachowania i przejścia humanoidów (patrol → zauważenie → śledztwo → wykrycie, taktyka walki, równowaga i powalenia, emocje i kondycja, rozglądanie się głową, priorytety i łańcuchy przejść) — agent zachowań, `scripts/ai/**`, `character_animator.gd`
- [ ] Klipy i zachowania 5 gatunków zwierząt (tropienie, krążenie, skok rysia, blef niedźwiedzia, powalenia, idle, sekwencje śmierci, strach i zmęczenie) — agent zwierząt
- [ ] Integracja, pełny zestaw testów, pomiar wydajności (koordynator)

**Zdolności i perki** (koordynator, 22.12 wieczorem, Zdolności.md i Perki.md):

- [x] Dane: `data/abilities.json`, `data/perks.json`; progresja, XP, punkty nauki, perki (sekcja 2.15)
- [x] Efekty w walce: krytyki, Taktyka, Hartowanie i Niezłomność, Wytrzymałość, żywioły, zastraszenie; efekty statusu
- [x] Okno postaci (C), HUD, blokada wejścia; testy (test_progression_perks, 24)
- [ ] Haki u agentów: `frighten()` u przeciwników AI i zwierząt, `apply_status_damage()` i `status_speed_scale` u zwierząt, poziomy zwierząt do oswajania, `get_cc_duration_scale()` przy ogłuszeniu gracza (kontrakty wysłane agentom zachowań i zwierząt)
- [ ] Faza 2, po zakończeniu agentów animacji — osobni agenci: tarcza i blokowanie (Budowa B, B29); prosty handel z cenami Aparycji i perswazja w rozmowach z NPC (Aparycja A); towarzysze z premią za płeć przeciwną (Aparycja B) i oswajanie zwierząt (Wiara A); źródła obrażeń magicznych dla ochrony Wiary

**Klipy TPP dla przeciwników** (agent animacji):

- [x] `tpp_idle_clip` dla każdej broni (test_tpp_enemy_clips)
- [x] sekcja `reactions` w każdej broni (test_tpp_enemy_clips)
- [ ] sprawdzenie ataków z zewnątrz bez psucia widoku FPP
- [ ] raport agenta (przerwany limitem; prośba o raport wysłana)

**Do zatwierdzenia przez użytkownika:**

- [ ] wartości wilgoci i szorstkości (B22)
- [ ] jasność brzegu i gamma 0,78 (B23)

---

## 9. Plany na przyszłość

### 9.1 Pozostałe zadania etapu 1 (wg `claude/podzial-agentow.md`, fazy 4–6)

- [ ] Z2.4 Obrażenia od upadku (próg 2 m), wspólne dla gracza i odrzuconych wrogów
- [ ] Z4.1 Jeden system odrzutu z kolizją ze światem (broad-phase)
- [ ] Z4.2 Strefy przy lokacjach (ognisko, przepaść, kolce); odrzut 2–4 m na otwartym polu
- [ ] Z4.3 Wróg w locie jako obiekt pasywny (B6): manekiny już są bierne w locie (test), brakuje tego dla przeciwników AI
- [ ] Z4.4 Prosta AI wroga z telegrafem. Rush już jest, telegrafu ciosu nie ma
- [ ] Z4.5 Arena fal z 7 wrogami (reżyser może dostarczyć fale)
- [ ] Z4.6 (propozycja) Ragdoll śmierci wroga (B15)
- [ ] Z5.1 Blockout klasztoru-twierdzy (Ala Sol)
- [ ] Z5.2 System dialogów (Ekbert, rycerz Frantisek, kowal Banek, brat Iosef)
- [ ] Z5.3 Popiersie „Ala Solus”
- [ ] Z5.5 Start w klasztorze i reset sceny po śmierci
- [ ] Z5.6 Teksty z plików lore (B8)
- [ ] Z5.7 (propozycja) Styl low poly klasztoru: materiały, światło i mgła
- [ ] Z6.1 Pełny przebieg wycinka
- [ ] Z6.2 Czysty log
- [ ] Z6.3 Eksport Linux
- [ ] Z6.4 Raport końcowy
- [ ] Z1.6 System-walki.xlsx: arkusza nie ma w repozytorium; potrzebna decyzja, czy go odtworzyć

### 9.2 Decyzje do podjęcia przez użytkownika

- [x] Broń dystansowa: kusza (B20, 22.12)
- [x] Parry dla przeciwników AI: zostaje (B24, 22.12)
- [ ] Amunicja bełtów i umiejętność U kusz (B25)
- [ ] Docelowy nastrój: słonecznie (referencje ze Skyrima), ponuro (pocztówki) czy przełączana pora dnia i pogoda
- [ ] Winieta i filmowa krzywa tonalna
- [ ] Asset nieba od użytkownika (gotowe miejsce: `environment/sky_world.tres` → PanoramaSkyMaterial)
- [ ] Zgoda na aktualizację `claude/*.md` i definicji agentów (P13)
- [ ] Porządki: pliki źródłowe w katalogu głównym, `vendor/terrain3d_demo`, git (P9–P11)
- [ ] Otwarte punkty z dokumentu projektowego: O17 (klawisz zmiany broni, B14), O18 (czasy nietykalności); O19 (nazwy 7 cech) rozstrzygnięte 22.12 przez Zdolności.md
- [x] Progresja: Zdolności.md zastępuje Z1.7, start od 10; perki za punkty nauki; XP za przeciwników i zwierzęta; brakujące systemy do zbudowania (22.12)
- [ ] Wartości zdolności i perków bez liczb w dokumentach (B35)
- [ ] Wartości placeholderów: B13, B16, B18, B22, B23, B25, B26 (B19 i B21 zatwierdzone 22.12)

### 9.3 Propozycje usprawnień

- [ ] Flinch kamery i winieta przy otrzymaniu ciosu, animacja śmierci gracza
- [ ] Dźwięki 3D przeciwników (świst, okrzyki; kroki 3D już są)
- [ ] Telegraf ciosu przeciwnika (Z4.4) jako podpowiedź do parry
- [ ] Harmonogramy dnia NPC i reakcje na gracza
- [ ] Docelowe modele zamiast placeholderów B17, poprawka jelca miecza 1H
- [ ] Wysokość z Terrain3D wszędzie tam, gdzie dziś używane są dane terenu (P8)

---

## 10. Blokery i placeholdery

Bloker B1–B14 pochodzą z dokumentu projektowego (sekcja 8), B15–B27 dodano w trakcie prac. Wartości tymczasowe są oznaczone w kodzie jako `TODO(blocker: Bn)`.

| ID | Temat | Status | Gdzie w kodzie |
|---|---|---|---|
| B1 | Język skryptów | zamknięte: GDScript | — |
| B2 | Wzór obrażeń z √AS | zamknięte 21.12 (K = S / √AS); 23.12 na krótko porzucony i przywrócony | `combat_formulas.gd` |
| B3 | Źródło A, S, AS i klas S1–S5 | otwarte: z System-walki.xlsx, brakujące jako placeholder | `data/weapons.json` |
| B4 | Strefy dystansu | zamknięte: usunięte | — |
| B5 | Cięcie i pchnięcie jednym przyciskiem | zamknięte 21.12 | — |
| B6 | Wróg w locie | otwarte; domyślnie pasywny | `enemy_mannequin.gd` |
| B7 | Próg upadku | zamknięte: 2 m | `player_controller.gd` (stała, bez obrażeń) |
| B8 | Teksty dialogów i lore | otwarte: pliki do dostarczenia | — |
| B9 | Skala ciężkiego ataku | zamknięte: 1,5 × A × B, Cₙ bez mnożnika | `combat_formulas.gd` |
| B10 | A₀ miecza 2H | 150, edytowalne | `weapon_database.gd`, `data/weapons.json` |
| B11 | Alt + A, potem Alt + D | zamknięte: dwa uniki | `locomotion_state.gd` |
| B12 | Klawisz parry i nagroda za parry | zamknięte: bez klawisza; nagroda jako placeholder | `parry_system.gd` |
| B13 | Koszty staminy, mnożnik chybionego timingu 0,5 | 22.12 użytkownik: maks. 200, niższe koszty, regeneracja dostosowana; nowe wartości (unik 6, przewrót 10, lekki 7, ładowanie 14/s, +25/s po 2 / 3,5 s) do potwierdzenia | `stamina_system.gd`, `combat_formulas.gd` |
| B14 | Klawisz zmiany broni | otwarte (O17) | `player_controller.gd`, `project.godot` |
| B15 | Ragdoll czy animacja śmierci | otwarte; domyślnie animacja `Death01` | `enemy_mannequin.gd` |
| B16 | Wartości head bob i kamery | placeholdery do strojenia | `head_bob.gd`, `fpp_camera.gd` |
| B17 | Modele zastępcze (drzewa, krzaki, domy, zamki Z-02…Z-06; Z-01 ma od 23.12 model użytkownika) | placeholdery | `world_dressing.gd` |
| B18 | Mieszkańcy na osadę (10 / 6 / 4) | do ustalenia | `village_npcs.gd` |
| B19 | Przeciwnicy AI: liczby, promienie, nawigacja, minimalny dystans | zatwierdzone bez zmian 22.12 | `data/ai_enemies.json`, `enemy_nav_baker.gd`, `enemy_combatant.gd` |
| B20 | Broń dystansowa | zamknięte 22.12: kusza dla gracza i przeciwników | `ranged_weapon.gd`, `bolt_projectiles.gd`, `data/weapons.json` |
| B21 | Obrażenia AI ×0,09, ogłuszenie 0,35/0,7 s, odepchnięcie 2,6/4,6 m/s | zatwierdzone bez zmian 22.12 | `data/ai_enemies.json`, `player_controller.gd` |
| B22 | Zakresy szorstkości terenu i wartości shadera wilgoci | do potwierdzenia w grze | `terrain_v2_textures.py`, `terrain_wet.gdshader`, `wetness.gdshaderinc` |
| B23 | Jasność: `SHORE_ALBEDO_GAIN`, `WETNESS_RGB_DARKEN = 0.08`, `terrain_albedo_gamma = 0.78` | do potwierdzenia | `terrain_v2_textures.py`, `terrain3d_control_pass.py`, `terrain_wet.gdshader` |
| B24 | Przeciwnicy AI używają automatycznego parry gracza | zamknięte 22.12: zostaje | `parry_system.gd` |
| B25 | Kusza: A₀ 200, AS 0,4, przeładowanie 2,2 s, bełt 62 m/s i opad 3,5 m/s², rozrzut 1,6°/0,2°, FOV 50°, brak umiejętności U kategorii 2H, brak parry bełtu, nieskończone bełty; strzelcy AI (sekcja `ranged`); wymiary mechanizmu modelu | placeholdery | `data/weapons.json`, `data/ai_enemies.json`, `generate_crossbow.py` |
| B26 | Zwierzęta: HP, obrażenia, promienie, liczebności | przydzielony agentowi AI zwierząt | `data/wildlife.json` |
| B27 | Modele i animacje zwierząt | przydzielony agentowi modeli zwierząt | `generate_wildlife.py` |
| B29 | Tarcza: w grze nie ma tarczy ani broni z tarczą (polecenie wymienia „unoszenie tarczy”; perki Budowy B) | decyzja 22.12: zbudować (agent po zakończeniu agentów animacji) | — |
| B30 | Smok / ogromne istoty: w grze ich nie ma (polecenie podaje smoka jako przykład) | do decyzji użytkownika | — |
| B31 | Brak systemów otoczenia: otwierane drzwi i skrzynie, obiekty niszczalne, wspinaczka gracza (klipy przygotowane, haki tylko tam, gdzie system istnieje) | do decyzji użytkownika | — |
| B32 | Klipy humanoidów: wartości czasów i przemieszczeń | przydzielony agentowi klipów humanoidów | `generate_stage1a_assets.py`, `anim_map.json` |
| B33 | Zachowania humanoidów: progi, szanse, obrażenia nowych ataków | przydzielony agentowi zachowań | `data/ai_enemies.json` (`behaviour`) |
| B34 | Zachowania i klipy zwierząt: progi i obrażenia nowych ataków | przydzielony agentowi zwierząt | `data/wildlife.json`, `data/wildlife_anim.json` |
| B36 | Miejsce klasztoru Ala Sol | decyzja 23.12: najbliżej punktu startu (`przystan_rzeczna`); wstawienie po gotowym modelu | `data/terrain/poi.json`, `world_dressing.gd` |
| B40 | Klasztor Ala Sol stoi 190 m od startu zamiast „najbliżej”: w promieniu 60–150 m każdy obrys 129 × 99 m wchodzi w rzekę albo w lokację/POI | otwarte: do decyzji użytkownika (przesunąć ręcznie w edytorze, zmniejszyć obrys albo zalać część) | `scenes/world/start_region.tscn` (`KlasztorAlaSol`), `start_region_crop.gd` |
| B41 | Arena: poziom wroga tylko 1–30, bo `hp_table.json` ma 30 poziomów przeciwnika, a bohater sięga 50 | otwarte: rozszerzyć tabelę HP? | `scripts/world/training_arena.gd`, `data/hp_table.json` |
| B45 | Szybsze tempo podnosi DPS o ok. 40–50% względem tabeli AS w `weapons.json` | otwarte: przeliczyć tabelę DPS czy zostawić? | `data/combat_feel.json`, `data/weapons.json` |
| B46 | Wszystkie liczby w `combat_feel.json` (blok, stamina, okna AI, siła uderzenia, FOV, slow-mo) to wartości startowe | otwarte: strojenie przez użytkownika po graniu | `data/combat_feel.json` |
| B52 | Klasztor po pomniejszeniu w planie jest wysoki i wąski (portal 2,6 × 13,5 m, ściany 15,6 m, kalenica ok. 31 m) | otwarte: zostawić gotycki wygląd czy obniżyć `SZ` do ok. 0,6 (wymaga przeróbki pionowych stałych w skrypcie)? | `assets/blender/refine_monastery.py` |
| B53 | Nowe sylwetki potworów wystają ok. 0,5–0,6 m przed kapsułę kolizji (promień 0,42 / 0,55 m), ghul jest niższy niż kapsuła (1,39 m przy 1,55 m) | otwarte: dopasować kapsuły i zasięgi ataku w `monsters.json`? | `scripts/ai/arena_monster.gd`, `data/monsters.json` |
| B90 | Kafle 11 (drzwi) i 15 (okno) z arkusza to pojedyncze obiekty, nie wzór powtarzalny: `M_Door_Oak` to same deski i okucia, całe drzwi w `M_Door_Oak_Panel`; szyba `M_Window_Glass` narysowana skryptem w kolorach kafla | otwarte: akceptacja | `materials/buildings/` |
| B91 | Nazwy slotów w modelach (`M_HalfTimber`, `M_Wall_PlasterStone`) różnią się od nazw biblioteki; mapuje je `apply_to` | otwarte: ujednolicić nazwy w generatorach? | `scripts/world/building_materials.gd` |
| B100 | Bronie w dłoniach wrogów to dotychczasowe modele, nie zakrzywione sztylety i wyszczerbiony krótki miecz z konceptu | otwarte: dorobić bronie z konceptu? | `assets/models/weapons/` |
| B101 | Zbir wygląda na większego, ale kapsuła i HP bez zmian | otwarte: powiększyć kapsułę/HP? | `data/ai_enemies.json` |
| B102 | Bandyta przełącza broń, więc sala Ostrzy i Strzelnica nie są już jednorodne (bandyta z mieczem strzela z kuszy od 9 m, kusznik dobywa miecza do 5 m) | otwarte: akceptacja | `data/ai_enemies.json`, `scripts/world/pentagram_*.gd` |
| B130 | Na mapie nie ma pól żyta; dodano typ uprawy `rye` (geometria pszenicy, własny materiał) | otwarte: które pola mają być żytem? | `scripts/world/crop_plot.gd`, `materials/vegetation/rye.tres` |
| B110 | Sztylet jest dwuręczny, a szkic bloku mieczem chciał otwartej lewej dłoni | rozwiązane 23.12: szkic użytkownika „BLOK SZTYLETY” — oba sztylety skrzyżowane w X (`assets/concepts/animacja_blok_sztylety_szkic.png`) | `scripts/combat/block_pose_modifier.gd` |
| B150 | Pozy kuszy FPP (biodro, celowanie, przeładowanie), odrzut i rozciągnięcie barku ustalone przez agenta | otwarte: do zatwierdzenia po graniu | `data/weapons.json` (`crossbow.fpp`) |
| B103 | Kafle 01 i 02 atlasu malują maskę na dolnej części twarzy, więc bandyta i łotr są zawsze zamaskowani | otwarte: akceptacja | `data/materials/enemy_layers.json` |
| B104 | Tors zbira to teraz pikowana kamizelka z tkaniny (wg atlasu), skóra z ćwiekami tylko na uprzęży; wcześniej brygantyna = Studded | otwarte: akceptacja | `scripts/ai/enemy_appearance.gd` |
| B131 | Prawdziwe smugi słońca w klasztorze wymagają otworów okiennych w modelu; do tego czasu są udawane | otwarte | `assets/models/structures/ala_sol_monastery.glb`, `scripts/world/sun_rays.gd` |
| B160 | Ukrywanie głowy gracza działa też w widoku śmierci, więc po śmierci postać nie ma głowy | rozwiązane 23.12: cień rzuca kopia siatek na osobnym szkielecie, po śmierci kamera odsuwa się i widać całą postać; bez oceny wzrokowej cienia | `scripts/player/player_body_view.gd`, `character_animator.gd` |
| B170 | Topielec: koncept chudy i morsko-zielony, a zlecenie przeprojektowania opisywało wzdętego, blado-niebieskoszarego; kompromis: umiarkowanie wzdęty brzuch, bledsza skóra | zdecydowane 23.12: chudy i zielony, jak na koncepcie. W realizacji | `assets/blender/generate_monsters.py` |
| B180 | Ustawienia słońca, sonda odbić, mgła nad rzekami i zasięgi LOD działają tylko w czasie gry; podgląd `world_map.tscn` w edytorze ich nie pokazuje | otwarte: bez wpływu na grę, użytkownik nie ma zdania | `scripts/world/lighting_rig.gd`, `lod_policy.gd` |
| B190 | Combo przeciwników AI nadal zeruje się tylko przy zmianie celu (decyzja o 3 s dotyczyła gracza) | otwarte | `scripts/ai/enemy_combatant.gd` |
| B181 | Krzewy (75 m) i płoty (60 m) mogą widocznie zanikać oglądane ze zboczy | krzewy zdecydowane 23.12: tekstura 2D najdalej, uproszczony model pośrodku (w realizacji); płoty otwarte | `scripts/world/lod_policy.gd` |
| B140 | Mapa świata: aktywacja 75 m, despawn 95 m (areny 110/150), grupa rezygnuje przy 55 m od posterunku, „presja” wyłączona, wyzwalacz obozu 36–40 m (obozy mogą pojawiać się na oczach) | „presja” na mapie zostaje wyłączona (decyzja 23.12); pozostałe wartości startowe do zatwierdzenia | `data/world/enemy_spawns.json`, `world_map.tscn` |
| B141 | Straż na wschodnim końcu mostu i przy bramie klasztoru stoją ok. 5 m od siebie, więc 5 wrogów poz. 8–10 walczy jako jedna grupa; enemies.pdf przewiduje straż 4–7, a posterunki mają 2–3 | zdecydowane 23.12: wrogowie z dala od klasztoru, opuszczony fort (bandyci, niedźwiedzie), topielce przy wodzie, ghule w jaskiniach, potwory w grupach. Wdrożone; liczebność i poziomy: B211 | `data/world/places_layout.json`, `world_map.tscn` (`LOK_Fort`, `LOK_Jezioro`, `LOK_Staw`, `LOK_Ghule_Wylot`), `cave_gate.gd` |
| B142 | Wolniejsze klasy zmieniają walkę także w arenach (szarża zbira dłuższa, bandyta wolniej się wycofuje) | rozwiązane 23.12: zaakceptowane także na arenach | `data/ai_enemies.json` (`speed_mult`) |
| B200 | Mikstura: 40% maks. HP rozłożone w czasie, na razie bez limitu (decyzja 23.12). Czas 4 s ustalił koordynator | otwarte: tylko czas leczenia | `data/combat_feel.json` → `potion` |
| B201 | Zlecenie z 23.12 (stany wroga, HUD) różni się od dokumentów, które samo wskazuje jako źródło prawdy: strefy 3 m i 3–5 m, T = 2 s (dokument: 5 m, 5–12 m, 10 s); napis parry przy celowniku (dokument: pole akcji); wróg w ataku nie wraca do IDLE (dokument: oddalona grupa wraca na posterunek) | rozwiązane 23.12: zostaje według dokumentów | `claude/enemies.md`, `claude/hud.md` |
| B211 | Fort, jezioro, staw i jaskinia: liczebność grup (7, 3, 2, 3 + 6 w jaskini) i poziomy to wartości startowe; jest jedna jaskinia | otwarte | `data/world/places_layout.json`, `cave_ghuls.tscn` |
| B42 | Liczby potworów ghul i topielec (mnożniki HP 0,85 / 1,4, procenty obrażeń, czasy, zasięgi) ustalone przez agenta | otwarte: do zatwierdzenia | `data/monsters.json` |
| B39 | Perk Budowa D4 „Niezłomny umysł” wymagał Budowy 80 przy limicie 70 | rozwiązane 23.12: próg 70 | `data/perks.json` |
| B35 | Zdolności i perki — liczby, których nie ma w Zdolności.md i Perki.md: koszt perka 1 pkt; krzywa XP 100 × L^1,6 i XP za zabójstwa; mnożnik krytyka ×1,5; limity redukcji obrażeń 80% i rabatu 70%; stożek „od tyłu” (iloczyn < −0,5); okno „po nieudanym ataku” 2 s; koniec walki po 8 s (Niezłomność); eksplozja 3,5 m; zastraszenie: promień 25 m, ucieczka 8 s, ponowny rzut po 30 s; „silniejsi” = boss, niedźwiedź albo poziom ≥ gracz + 5; próg Siły ciężkiej broni 10 (nic nie blokuje); interpretacja: Zamrożenie i Pożoga losują przy każdym trafieniu, niezależnie od Mrozu/Żaru; ochrona Wiary działa na ogień i lód, choć źródeł magii jeszcze nie ma | placeholdery | `data/abilities.json` (`placeholders`, `xp`, `heavy_weapon_strength`), `data/perks.json` (`cost_points`), `perk_combat.gd` |
| B28 | Jaskinia J-17: kroki nad stropem brzmią jak kamień; haki świata podpięte w czasie gry zamiast w `terra_incognita_world.gd`; przesunięcie TerrainData/Terrain3D w osi Z do 2,4 m; `get_height` bez NaN w dziurach; nawigacja pomija kształty trójkątowe (skały); jasność wnętrza (otoczenie 0,45, ekspozycja 1,5), energie świateł, zasięg 120 m | do decyzji | `scripts/world/cave_j17.gd`, `world_sfx.gd`, `enemy_nav_baker.gd` |

---

## 11. Mapa projektu

| Ścieżka | Zawartość |
|---|---|
| `scenes/` | `world/terra_incognita.tscn` (główna), `world/npc_stress_test.tscn`, `test_stage_1a.tscn`, `player/`, `enemies/`, `ui/` |
| `scripts/player/` | PlayerController, CombatInput, LocomotionState, StaminaSystem, FPPCamera, HeadBob |
| `scripts/combat/` | MeleeWeaponController, CombatFormulas, ParrySystem, WeaponDatabase, HpScaling, CharacterProgression, CombatFeedback, RangedWeapon, BoltProjectiles |
| `scripts/wildlife/` | WildlifeActor (w toku), WildlifeDirector (w toku) |
| `scripts/animation/` | CharacterAnimator, HeadHiderModifier |
| `scripts/ai/` | EnemyCombatant, AiCombatInput, EnemyDirector, EnemyNavBaker |
| `scripts/enemies/` | EnemyMannequin (manekiny testowe) |
| `scripts/world/` | teren, dane terenu, zabudowa, budowle, rekwizyty, roślinność, obiekty krajobrazu, NPC |
| `scripts/ui/`, `scripts/audio/` | HUD, mapa świata, WorldSFX |
| `data/` | `weapons.json`, `hp_table.json`, `enemies.json`, `ai_enemies.json`, `wildlife.json`, `anim_map.json`, `skala-hp.csv`, `symulacje_porownanie.csv`, `terrain/` |
| `shaders/`, `materials/`, `environment/` | woda, niebo, wilgoć terenu, wiatr roślinności, wodospady, hit flash; środowiska świata i areny |
| `assets/models/` | bronie, rig postaci, manekiny, `props/`, `structures/`, `landmarks/` |
| `assets/textures/` | `terrain_v2/`, maski wilgoci i dna, `source/` (obrazy od użytkownika), tekstury PBR zabudowy |
| `assets/terrain3d/` | skały, kryształy i tunel z dema Terrain3D, materiały |
| `assets/blender/` | generatory danych i assetów (sekcja 2.13) |
| `addons/terrain_3d/` | Terrain3D 1.1.0 (kod zewnętrzny, bez edycji) |
| `vendor/terrain3d_demo/` | demo Terrain3D z przepisanymi ścieżkami |
| `tests/` | runner i 28 zestawów testów (22.12, przed zwierzętami) |
| `claude/` | dokument projektowy i podział agentów (stan z 21.12) |
| `.agents/agents/` | definicje agentów użytkownika |

---

## 12. Dziennik zmian

Najnowsze wpisy na górze. Przy każdym wpisie: data, co, kto i jak sprawdzono.

### 2026-12-26 — wężoludzie jako lud Astorii, stogi

- ✅ **Wężoludzie nie są przeciwnikami** (decyzja użytkownika 26.12): siedmioro w podziemiach zamku stoi spokojnie, nie atakuje i nie jest celem broni (`data/monsters.json` → `friendly`). Walka i miecz zostają w arenie. TODO(blocker: B282): czy bronią się, gdy gracz zaatakuje; imiona i rozmowy. Testy: test_monster_wezoludz 20/20, test_castle_world 8/8, test_world_enemies 10/10, test_performance_budget 8/8.
- ✅ **Miecz wężoludzia, etap 1**: cios lekki, ciężki, kombinacja; troje z załogi nosi go na plecach. Liczby: B252. Dobycie i schowanie miecza: etap 2.
- ✅ **18 nowych mieszkańców na mapie** (węzeł `NowiMieszkancy` w `world_map.tscn`): przed zamkiem, przy chacie drwala, na polach, w klasztorze. Jeszcze bez rozmów. test_folk_residents 1/1, test_world_enemies 10/10, test_quest_syn_garbatej 14/14, test_performance_budget 8/8; test_world_map 16/21 i test_monastery_npcs 3/4 jak przed zmianą.
- ✅ **Twarze Astrid, Bieli i Sigrid**: krągły owal, łagodne brwi, jaśniejszy wyraz (życzenie użytkownika). test_npc_folk 4/4. 🟡 Ciemny brzeg pod brodą.
- 🔄 **Włosy postaci techniką futra** (prototyp Astrid odesłany do poprawy, nie w grze) i razem z nimi dyskretny ruch włosów, spódnic oraz ubranego tułowia przy biegu, skoku i gwałtownym zwrocie, tłumiony przez strój.
- ✅ **Słoma na stogach** w technice futra wilka (`straw_coat.gd`), +0,3–0,4 ms przy pięciu stogach. test_fur_hair 14/14, test_shaders_materials 7/7.

### 2026-12-25, dzień — zadanie „Zaginiony syn Garbatej”, audyt, porządki

- 🔄 **Zapis przed przejściem na laptop (ok. 14:20):** prace przerwane i ich stan w `claude/przekazanie/START.md`.
- ✅ **Zadanie na mapie:** węzeł `SynGarbatej` (`scenes/world/quests/syn_garbatej.tscn`) bezpośrednio pod korzeniem `world_map.tscn`. Rozmowy z Garbatą i Aleksandrem, podpisy nad głowami, trzy wilki, szczątki Jansona za chatą drwala, niewidoczne z pól. Zadanie kończy się na znalezieniu ciała (dalszy ciąg: B273, B274), postęp żyje tylko w bieżącej sesji. `test_quest_syn_garbatej` 14/14, `test_dialogue_camera` 1/1.
- 🔄 **Kadr rozmów:** twarz Garbatej zasłania kaptur, za Ekbertem stoi postać w kadrze, tekst mniejszy i grubszy niż we wzorze; w poprawce.
- ✅ **Głowa wężoluda: miks 50** (decyzja użytkownika 26.12) w grze, kaptur użytkownika, chwyt dłoni jako kształt docelowy; test_monster_wezoludz 19/19. 🔄 Miecz, cios lekki, ciężki i kombinacja gotowe roboczo, wyłączone (`armed: false`), liczby: B252.
- ✅ **Wężolud atakuje przodem do gracza.** Prawdziwa przyczyna (25.12): `RezyserZamku` dziedziczył obrót zamku (110 st.), a potwory liczą kąt w świecie; teraz `top_level = true`. Dodatkowo atak się urywa, gdy gracz wyjdzie ponad 65 st. od przodu. Testy: test_monster_wezoludz 18/18. Tempo obrotu w ataku: B252. 🔄 Nowa twarz zostaje, kaptur wraca z modelu użytkownika; potem animacje walki bronią (`claude/wezoludz-walka-bronia.md`).
- ✅ **Pipeline animacji** po wytycznych użytkownika: `skeleton_ik_util.gd`, kolejność modyfikatorów w `CharacterAnimator.order_modifiers()`. Zostaje znane przekroczenie w `test_weapon_grip` (2/3).
- ✅ **Audyt** (`claude/audyt-kodu-2026-12-25.md`): naprawione podwójne doświadczenie za potwora zabitego efektem i potwory wracające po zabiciu; reszta listy czeka. HUD nie sypie już błędami po usunięciu gracza. Ostrzeżenia GDScript usunięte z 34 skryptów.
- ✅ **Oczy Ekberta** jak u NPC. 🔄 Herby Ala Solus (wersja 2), pierwsi trzej nowi NPC, mimika i gesty, futro wilka: w toku, bez oceny użytkownika.
- ✅ **GitHub:** prywatne repozytorium, gałęzie `robocze` i `gra` (eksport Windows, 1920x1080); instrukcja w `claude/github.md`. Eksport uruchomiony na Linuksie bez błędów, `.exe` na Windowsie niesprawdzony.
- **Testy po wstawieniu zadania:** world_wildlife 3/3, woodcutter_hut 7/7, world_locations 7/7, world_enemies 10/10, performance_budget 8/8, world_map 16/21 (znane skutki ręcznej rzeźby i układu sceny). Pełnego przebiegu nie powtórzono.
- **Blokery do decyzji:** B273–B280.

### 2026-12-25 — zamek, chata, wężolud, walka, zwierzęta

- ☑️ **Zamek** na `world_map` (węzeł `Zamek`), przejście kapsułą start → dziedziniec → loch → donżon i z powrotem, 888 tys. trójkątów. `test_castle_world` 8/8, `test_castle_scene` 10/10. Klatka 1080p przy działającej grze w tle: sala 10,0 ms, loch 16,5 ms, dziedziniec 9,7 ms. 🟡 Zamek stoi na ścieżce `do_lasu` i leśnych odcinkach (decyzja użytkownika).
- ✅ **Chata drwala**: węzeł `ChataDrwala` w (-94,5; 22), na zachód od pól (miejsce wskazane przez użytkownika). Schody z zabiegami, poddasze, dach bez płaskiego spodu, zwietrzałe bale. `test_woodcutter_hut` 7/7. 🟡 Dół schodów ciemny.
- ✅ **Wężolud** z nowego `snake.blend` z dorobionymi dłońmi, czarna łuska, zbroja według obrazka użytkownika: sztywny kirys z wężami, kołnierz, karwasze, pasy. Testy 14/14, 10/10, 7/7, 5/5. 🟡 Po śmierci (ragdoll) ręce wchodzą w tułów do 22 cm.
- ✅ **Adrenalina** (W7): pasek w prawym górnym rogu, liczby w `data/combat_feel.json` → `adrenaline`. `test_adrenaline` 10/10. W symulacji pełna w 8/32 walk z grupami, wyczerpanie w 3/32. TODO(blocker: B272).
- ✅ **Ścieżka leśna** omija zamek (`paths.json`, `paths_mesh.res`, `castle_grounds.json`), teren bez zmian; zdublowany `Terrain3D2` usunięty. `test_castle_world` 8/8. 🟡 Osiem koron drzew nad ścieżką, strzępienie na skale za przedmurzem.
- 🔄 **Promienie światła, etap 1** (`light_shafts.gd`, `light_shafts.json`, test_light_shafts 8/8): pochodnie, okna wielkiej sali, latarnie; koszt do 0,66 ms w sali. Okna osłabione o 1/3 (decyzja użytkownika 26.12); etap 2: B281.
- ✅ **Menu ESC i ustawienia grafiki** (`graphics_settings.gd`, `pause_menu.gd`, `game_clock.gd`, `data/graphics_profiles.json`): pauza, pięć profili, ustawienia ręczne, zapis. Autoload `UstawieniaGry` w `project.godot`. Szczegóły: `claude/menu-i-grafika.md`.
- ✅ **Woda mapy z odbiciami ekranowymi** (SSR tylko w shaderze wody).
- test_castle_world 8/8 trwa do ok. 4 min na połowę przy obciążonym komputerze: limit 170 s z `czesc.sh` jest dla niego za krótki.
- 🔄 **18 nowych postaci „folk”** (rycerze, dwór, drwale, rolnicy, klasztor; po 2 warianty): modele, twarze, dłonie i stroje w ruchu gotowe, test_npc_folk 4/4. Zgoda użytkownika na ustawienie na mapie; miejsca w `data/npc_folk_placement.json` sprawdzane na kopii mapy. Dialogów nie mają. Przeciwnicy ludzcy (bandit, rogue, thug) mają jeszcze stary kciuk i przesuniętą dłoń.
- ✅ **Futro wilków** (`fur_coat.gd`, `fur_mesh.gd`, `data/fur_hair.json`; test_fur_hair 13/13): 3 wilki z bliska +0,53 ms, z daleka wyłączone, budowane przy wczytaniu świata. Zostaje: niedźwiedź i ryś.
- ✅ **Ruch włosów** (`hair_sim.gd`, `hair_sway.gdshaderinc`): Jagna, Jarek, Zygfryd; ok. +0,1 ms przy 6 postaciach, powyżej 25 m wyłączony. Poprawione dłonie Jagny i Zygfryda (kciuk, przesunięcie przy garbieniu).
- ✅ **Rozmowa Garbatej**: usta, mruganie, miny; płynne ręce (wygładzanie dwustopniowe), błąd materiału w `_prewarm_faces` usunięty; testy 14/14, 1/1, 6/6.
- ✅ **Blok**: samo trzymanie nic nie kosztuje; stamina schodzi za zablokowany cios (9 / 22), PERFECT BLOCK kosztuje tyle samo i nie łamie gardy; u gracza działa od wciśnięcia Shift (0,33–0,40 s zależnie od broni), u AI dopiero po uniesieniu broni (0,15 s). Kontra usunięta, akcja `parry` usunięta z `project.godot`.
- ✅ **Dźwięk ostrzegawczy** 0,65–0,8 s przed ciężkim ciosem (`test_telegraph_audio` 12/12), nieodsłuchany. Uniki: 2 ładunki, 0,50 s. Sztylet: jeden, 3 staminy za lekki cios, premia z zaskoczenia. Mikstura w HUD.
- ✅ **Lewa ręka w FPP** (`fpp_free_hand.gd`), ręce poza tułowiem w TPP. 🟡 Śmierć w trakcie ciosu sztyletem: skok dłoni ok. 13 cm; `test_weapon_grip` 2/3 (B269).
- ✅ **Zwierzęta i topielec**: zachowania A1–A12 z `claude/uwagi-2026-12-23.md`. ⛔ Brak nagrania wycia wilka (B257).
- ✅ **Niewidoczne rampy** w klasztorze (`data/world/step_ramps.json`), kolizja mostku `landmarks/bridge.glb` i rampa na jego zachodnim końcu. Mostek jest drewniany (`assets/import/bridge_wood_post_import.gd`, `shaders/wood_bridge_*.gdshader`), kroki na nim brzmią jak drewno (dźwięk syntetyczny, nieodsłuchany).
- **Znane błędy testów (13):** `test_world_map` 6, `test_world_village_paths` 2, `test_fish_textures` 2 (wstrzymane), `test_monastery_npcs` 1, `test_tpp_arms` 1, `test_weapon_grip` 1.
- **Blokery do decyzji:** B252–B254, B256–B258, B260–B272 (liczby i propozycje agentów, TODO w kodzie i danych).

### 2026-12-23
- Blok sztyletami wg szkicu użytkownika (oba skrzyżowane w X; test_fpp_block_pose 8/8, B110 rozwiązany). HUD wg `claude/hud.md` (test_hud_layout 8/8, B190). Światło i LOD (B180, B181); `project.godot`: jakość miękkich cieni 4 → 3 i 3 → 2.
- Przeprojektowanie potworów (17–18,5 tys. trójkątów, tekstury od nowa, jedna bryła; B170). Usunięte: kula światła i dzwonienie idealnego parry, połysk ze światłem i świst zapowiedzi ciężkiego ciosu wrogów (decyzje użytkownika; test_combat_dynamics 28/28, test_enemy_behaviour 24/24). Kierunek artystyczny postaci: `claude/kierunek-artystyczny-postaci.md`; budżety ×1,5, realizm w low poly, tekstury rysowane od nowa.
- Kusza FPP: celowanie zbiega się z celownikiem, broń nie wypełnia ekranu i nie przenika przez świat (test_crossbow_fpp 4/4, B150).
- Poza bloku FPP wg szkicu, zużycie staminy przy bloku, płynne przejścia między akcjami; regresja test_tpp_enemy_clips naprawiona (516/0). Zdobienie wrogów twarzami i tkaninami z atlasu (poprawka skóry szyi w toku). B103, B104, B110.
- Promienie słońca na `world_map` (+0,19 ms, B131). Komputer użytkownika wyłączył się ok. 11:57; agenci bloku/przejść, tekstur wrogów i kuszy wznowieni.
- Wrogowie na mapie świata, etap 1: 38 znaczników w 15 grupach, bez odradzania (test_world_enemies 992/0). Udawany ray tracing w zbożu i trawie (254/0, B130). Blokery B140–B142.
- Wrogowie bandyta/łotr/zbir ze skórą z biblioteki, przełączanie broni bandyty (test_enemy_archetypes 481/0), biblioteka skór (330/0), popiersie „ALA SOLUS” (391/0). Regresja test_tpp_enemy_clips (2) przekazana agentowi przejść. Blokery B100–B102.
- Perki według „Perki (2).md” i „Zdolności (2).md”: 43 perki; 1 punkt perka za awans, osobno od 5 punktów nauki; nowe: Budowa B4 Deflektor (flaga, czeka na tarczę B29), gałąź D (odporność: −15% czasu, −25% skuteczności, 15%/30% szansy na uniknięcie — u gracza działa na odrzut, bo nie ma jeszcze ogłuszeń i spowolnień), Koncentracja A (premia krytyczna 25% → „do 50%”), D1 Zdolna ręka (przeładowanie kuszy w ruchu i uniku), E krwawienie (5/15/20%, 1/2/3% maks. HP/s przez 30 s), Wiara A 1–5 / 5–10 / 10–20. test_progression_perks: 269 asercji, 3 błędy w kondycji i XP należą do agenta kombatu (w toku).
- Agent kombatu (w toku): unik/przewrót prawie w miejscu, i-frames 1/3 i 1/2, kondycja 100 + 5 za poziom, hit-stop, progi HP przeciwników 150 → ~20 tys. i XP.
- Zamek użytkownika w Z-01 (test_user_castle 29/29; test_environment_textures sprawdza teraz zastępnik w Z-02). Nowy materiał PBR `cobblestone`. `PerkCombat.target_level`: zwierzęta liczą się do „silniejszych” wg `creature_level`. Zasady skryptów `@tool` dopisane jako §14 w `claude/podzial-agentow.md`.
- Agent zwierząt zakończony (47/47 w jego zestawach). Agenci klipów i zachowań postaci przerwani limitem użycia, praca nieprzejrzana. Uruchomieni: agent klasztoru Ala Sol z popiersiem paladyna (plik użytkownika `~/klasztor-ala-sol.blend` tylko do odczytu, B36 = miejsce w świecie) oraz agent zapisu lokacji w edytorze.

### 2026-12-22

- **Zdolności i perki (koordynator, ok. 19:30–20:15, polecenie „Implementacja” z Zdolności.md i Perki.md):**
  - nowe pliki: `data/abilities.json`, `data/perks.json`, `scripts/combat/perk_combat.gd`, `scripts/combat/status_effects.gd`, `scripts/ui/character_window.gd`, `tests/test_progression_perks.gd`;
  - `character_progression.gd` przepisany: Z1.7 zastąpione, kreacji postaci nie ma;
  - haki w kodzie gracza i broni:
    - `player_controller.gd`: progresja, redukcja obrażeń, `apply_status_damage`, `status_speed_scale`, `get_cc_duration_scale`;
    - `melee_weapon_controller.gd`: krytyki, efekty, XP i blokada broni Siłą;
    - `locomotion_state.gd`, `stamina_system.gd`, `combat_input.gd` (blokada wejścia przez UI);
  - `basic_hud.gd`: poziom, XP, komunikaty, okno postaci;
  - `tests/run_tests.gd`: przed każdym testem krytyki wyłączone (`PerkCombat.force_rolls`), stałe ziarno, zdjęta blokada UI;
  - `project.godot`: nowa akcja `postac` (C);
  - poprawione testy: test_combat_formulas (zasady Zdolności.md), test_combat_bugfixes, test_crossbow, test_phase3_melee_parry_mannequins (redukcja Budowy, U = 13);
  - weryfikacja: test_progression_perks 24/24 (235 asercji); pełny przebieg w sekcji 6.2;
  - kontrakty haków (`frighten`, `apply_status_damage`, `status_speed_scale`, poziomy zwierząt, `get_cc_duration_scale`) wysłane agentom zachowań i zwierząt.

- **Sprint, stamina, uniki AI (koordynator, ok. 17:00–18:00, polecenie użytkownika):**
  - sprint usunięty: `locomotion_state.gd` (bez stanu SPRINT, płynne przyspieszanie), `player_controller.gd`, `stamina_system.gd`, `world_sfx.gd`, `head_bob.gd`, `character_animator.gd`, `anim_map.json`, `ai_enemies.json`; w `project.godot` usunięta akcja `sprint`;
  - stamina 200, koszty: unik 6, przewrót 10, lekki 7, ładowanie 14/s; regeneracja 25/s po 2 s (3,5 s po wyzerowaniu);
  - przeciwnicy: uniki i przewroty (`_tick_evasion`), także obronny unik w trakcie własnego ciosu (jak u gracza); reakcja na sam zamach, nie na ładowanie; trafienie anuluje zaplanowany unik;
  - kusza przeciwnika: klipy TPP strzału i przeładowania, progi z `reload_events`;
  - weryfikacja: zaktualizowane testy ruchu, staminy, HUD, dźwięku kroków, head bob; nowe testy w test_enemy_ai (4), test_crossbow (1), test_phase0_foundation (1); pełny zestaw 148/150; próba w świecie headless: 124–145 FPS w walce 8 na 1, liczba węzłów stała.
- **Jaskinia J-17 (agent jaskini):** zob. sekcje 1 i 8; zmiana w `terra_incognita_terrain.gd`; test_cave_j17 5/5; FPS z ekranem: wnętrze 100–130, koszt jaskini w granicach szumu.
- **AI zwierząt (agent AI zwierząt):** sekcja 2.14; test_wildlife 21/22 (brak modeli).
- **Modele zwierząt (agent modeli, ok. 18:10):** 5 `.glb`, `wildlife_anim.json`, test_wildlife_assets; koordynator: poprawka `foot_contacts` (błąd z edytora), klipy Trot i Stalk w AI.

- **Zwierzęta (od 16:35):** start 2 agentów: modele i animacje 5 gatunków oraz AI, rozmieszczenie i polowanie. Kontynuują `wildlife_actor.gd` i `wildlife.json`, zaczęte ok. 16:27 przez nieznanego autora.
- **Kusza (koordynator, agent modeli broni, agent animacji):**
  - decyzje użytkownika: B19 i B21 bez zmian, B20 kusza, B24 parry AI zostaje;
  - mechanika (klawisz 5, LPM, PPM, R), bełty, HUD, strzelcy AI (do 30 m, trzymanie 16 m, cofanie poniżej 7 m), `bron_5` i `przeladuj` w `project.godot`;
  - model `crossbow.glb` (agent modeli broni), 15 klipów kuszy (agent animacji);
  - noc: obaj agenci przerwani limitem API ok. 02:20, wznowieni po 16:30;
  - weryfikacja: test_crossbow (7), pełny zestaw 116/116, próba w świecie.
- **Poprawki walki (ok. 15:05, autor niepotwierdzony):** 6 błędów, test_combat_bugfixes.
- **Antigravity (ok. 02:10–02:20):** równoległe zmiany roślinności, wody i środowiska (sekcja 5.2).
- **Przeciwnicy AI „Rush” (koordynator):**
  - wspólne wejście i kontrakt trafienia gracza z przeciwnikami;
  - EnemyCombatant, reżyser, nawigacja, F7 i F8, minimalny dystans;
  - weryfikacja: 8 testów i próba w świecie.
- **Ten dokument** (`PROJECT_STATUS.md`).
- **Agent terenu:** naprawione „papierowe” bryły (kolejność wierzchołków, sRGB), jaśniejsze albedo brzegu, `ROUGH_RANGES` w generatorze. Weryfikacja: rendery, porównanie plików.
- **Agent shaderów:**
  - maska wilgoci i override shadera terenu, gradient brzegu, dno rzeki z obrazu użytkownika, matowy bruk, poprawki lasu;
  - wcześniej: niebo z chmurami i gwiazdami, miękkie światło, gładkie cieniowanie broni, woda, hit flash;
  - weryfikacja: testy i rendery.
- **Równolegle, autor niepotwierdzony:**
  - rekwizyty, roślinność, obiekty krajobrazu, budowle ze światłami;
  - WorldSFX, hitstop 45–60 ms i czerwony błysk;
  - sprzątanie plików low poly girl i starych tekstur;
  - weryfikacja: testy.
- **Koordynator:**
  - mieszkańcy osad, stopy na gruncie, test obciążenia NPC;
  - kamera w uniku i przewrocie, patrzenie w dół;
  - klawisze 1–4, posortowane assety Terrain3D;
  - poprawki błędów edytora.
- **Agent animacji:** 5 wariantów lekkich ataków na broń, warianty ciężkich, warstwa tułowia, poprawione chwyty i postawy, pchnięcia sztyletów, topór ostrzem do przodu.

### 2026-12-21

- **Odrzucenie starej wersji projektu i czysty start** (decyzja użytkownika). Dokumenty zapisano w `claude/`.
- **Odbudowa faz 0–3:** fundament, formuły walki, gracz, ruch i stamina, kamera FPP, walka wręcz, parry, manekiny, HUD, scena `test_stage_1a`.
- **Poprawki:**
  - head bob;
  - podnoszenie broni klawiszem F;
  - ukrycie głowy w FPP;
  - regeneracja staminy po 0;
  - topór uderza ostrzem.
- **Nowe modele broni** z teksturami „prawdziwa stal” (agent modeli broni).
- **Postać:** próba zamiany na low poly girl i powrót do manekina UAL 1.
- **Świat:** teren Terra Incognita z karty wyspy, 48 lokacji z kodami, mapa pod klawiszem M (agent terenu i koordynator).

### Aktualizacja 23.12 — redesign ludzi (glina) i shader
- 21 wariantów (wrogowie ~14,8k, NPC ~13,5k tris) przebudowane jako bryły z jednego kawałka (pipeline clay.py): nogi rozdzielone, regiony tekstur poprawione, fazowane płyty zbroi, szew skóry naprawiony, siedzący NPC na ławkach. Nowe testy: test_character_clay, test_character_normals. Zrzuty: ~/echoes-archiwum-2026-12-23/postacie_po_redesignie_zrzuty/. B105 otwarty.
- Shader: skały wymienione (B132 rozwiązany), klify ciemniejsze, tekstury budynków narysowane od nowa + normal mapy, shader wet_prop, ławki użytkownika ×18 (B133 otwarty: odstęp rzędów 0,77 m).
- Znany błąd: test_smooth_shading — ala_sol_monastery.glb 0,16 > 0,15 (przekazane QA).
- (Nieaktualne, wzór cofnięty wieczorem 23.12, patrz niżej.) Wzór obrażeń: Cₙ = S × (n − 1), bez √AS (decyzja użytkownika). `combat_formulas.gd` nie ma już parametru szybkości broni w obrażeniach. CSV porównawczy nowy/stary: `data/symulacje_porownanie.csv`. Testy: test_combat_formulas 9/9, test_potion 4/4, test_hud_layout 8/8, test_phase3_hud 4/4, test_phase3_melee_parry_mannequins 4/4. Kopie: `~/echoes-archiwum-2026-12-23/wzor_bez_as/`.
- B160 wdrożone (`player_body_view.gd`; test_fpp_head_hidden 1/1, test_player_model 7/7, test_fpp_block_pose 8/8, test_combat_dynamics 28/28). `structure_placer.gd` (martwy kod starej wyspy, nie kompilował się) przeniesiony do `~/echoes-archiwum-2026-12-23/martwy_kod/`. Agenci zatrzymani limitem użycia o ok. 17:07, wznowienie po 19:30.
- B141 wdrożone: opuszczony fort (7 ludzi), ruina z 2 niedźwiedziami, topielce przy jeziorze (3) i stawie (2), 3 ghule przed jaskinią i 6 w środku (wejście F, osobne wnętrze); 44 znaczniki, klasztor bez wrogów w promieniu 38 m. Testy: test_world_fort_cave, test_world_village_paths 6/6, test_world_wildlife 3/3, test_world_enemies 10/10.
- Przycięcia: przyczyną była wspólna biblioteka klipów animacji, unieważniana w trakcie gry (`loop_mode`, zmiana trybu odświeżania, klipy łączone budowane w locie). Po poprawce w `character_animator.gd` ten sam bieg testowy (headless, 32 s): klatki >25 ms 253 → 28, p99 183 → 20 ms. Drzewa: ok. 0,3–1,7 ms z ok. 10 ms klatki w 1080p.
- `build_world_village_forest.gd` nie zapisuje mapy, gdy skrypt sceny się nie kompiluje (zapis zgubiłby skrypt).
- 18:10: ruszyło 6 agentów: drzewa perków, okno postaci, dźwięki zapowiedzi, chwyty broni, LOD drzew i krzewów, potwory.
- Zygfryd: broda przebijała kolczy czepiec na policzkach (powłoka brody „od ucha do ucha” odstawała dalej niż czepiec). `beard(spread=54)` w `generate_npc_villagers.py`, model wygenerowany ponownie; kopia w `~/echoes-archiwum-2026-12-23/przed_broda/`.
- Drzewa perków (`PerkTreeView`): 4 wektorowe ekrany wg obrazów użytkownika, 43 ikony, zakup przez `CharacterProgression`; test_perk_tree_view 8/8, test_progression_perks 25/25. Podłączenie do okna postaci robi agent okna. Pad niesprawdzony na sprzęcie.
- Teren za klasztorem (zgłoszenie użytkownika): cmentarzyk i ogród mnichów, punkt widokowy, drzewa i krzewy na stokach, głazy, plamy trawy (Decal) — `places_layout.json` (`OgrodKlasztorny`, `decals`), `forest_layout.json`. Za granicą mapy zalesione wzgórza `scripts/world/world_surroundings.gd` (tylko widok, dokładane w grze, bez kolizji i bez zmiany terenu); koszt GPU w granicach szumu pomiaru. Testy: test_world_map 21/21, test_world_village_paths 6/6, test_world_wildlife 3/3, test_world_fort_cave 4/4.
- Naprawiony błąd z B141: ruina posterunku stała na szlaku i blokowała drogę do mostu i klasztoru.
- `generate_forest` zachowuje `Las/Zagajniki`; po nim trzeba uruchomić `build_world_village_forest.gd`. Progi gęstości lasu w test_world_map obniżone (250 → 180 drzew), bo polany i fort przerzedziły las.
- Okno postaci (C) wg wzoru użytkownika: postać gracza w 3D, 7 kart, drzewa perków z kart; test_character_window 4/4, test_progression_perks 25/25, test_hud_layout 8/8. Niesprawdzone w `world_map.tscn` i na padzie.
- W toku: chwyty broni, potem dłuższe i cięższe ataki (uwaga użytkownika, B46); dźwięki zapowiedzi; LOD; potwory.
- LOD roślinności (B181 krzewy, drzewa): `scripts/world/veg_lod.gd` nakładany w grze; pełny model do 45 m (krzewy 35 m), uproszczona siatka, impostor 2D od 100 m (krzewy 90 m); drzewa nie znikają. Po zmianie modelu rośliny: `bake_vegetation_impostors.gd`, potem `--import`. Odległości: B240. Rozgrzewka stworzeń przy wczytaniu (`perf_prewarm.gd`), ok. 83 MB RAM więcej; pierwsze pojawienie potwora 19–35 → poniżej 1 ms. test_performance_budget 8/8, test_lighting_realism 6/6, test_wildlife 36/36.
- Pustelnia mnichów (23.12): 4 chaty, krzyż, ule, grządki, 3 mieszkańców na łące pod mostem (`Miejsca/Pustelnia`); modele `assets/models/monks` z `assets/blender/generate_hermitage.py`.
- Podejście pod most: kamienne schody z poręczą (`Miejsca/PodejscieDoMostu`) zamiast pasa ściółki; oś w `data/world/monastery_stairs.json` (po rzeźbieniu w tym miejscu policzyć od nowa), `trail.json` prowadzi po schodach.
- Granica mapy: ściany 0,9 m do środka, pas `Okolica/Krawedz` łączy teren z okolicą, gracz pod terenem wraca na ostatnie pewne miejsce. Dół do -7,7 m przy północnej krawędzi (x 34-52, z od -100 do -90) pochodzi z rzeźby użytkownika; wysokości bez zmian, zasypany skałami (`Miejsca/Zrodlo`).
- project.godot: dodany wpis `[game] accessibility/threat_indicator=false`.
- Topielec po B170: 19826 trójkątów; ostrzeżenie potworów bez pozy T.
- Testy 23.12 wieczór: test_world_hermitage 4/4, test_monster_telegraph 2/2, test_world_map 21/21, test_world_village_paths 6/6, test_world_fort_cave 4/4, test_monastery_npcs 4/4, test_enemy_awareness 18/18, test_monster_models 10/10, test_performance_budget 8/8, test_hud_layout 8/8, test_world_enemies 10/10. Pełny zestaw jeszcze nie był uruchomiony.
- Chwyt broni: `WeaponGripModifier` + `data/anim_map.json` → `grips`; stały kąt dłoni na rękojeści (zmierzone 0 st. zmiany w 49 stanach, było do 280 st.). `tests/test_weapon_grip.gd` 0/2: zgięcie nadgarstka p95 powyżej 65 st., najwięcej druga dłoń na toporze (cios lekki do ok. 103 st., blok ok. 91 st.). TODO(blocker: B162).
- Kamera FPP przy patrzeniu w dół: `look_down_lens_shift` (0; 0,16; -0,26), wcześniej (0; 0,12; -0,18); kołnierz kolczugi nie zasłania już widoku w bloku.
- `PlayerBodyView`: głowa gracza widoczna w cieniu; po śmierci prosta kamera zza postaci (do potwierdzenia przez użytkownika).
- Praca całego ciała w ciosach gracza i ludzkich wrogów: `scripts/animation/attack_body_modifier.gd`, `data/attack_body.json`; dłuższe zamachy w `combat_feel.json` → `tempo`. Czas do trafienia lekkim: sztylet 0,08 → 0,21 s, miecz 1H 0,17 → 0,25 s, miecz 2H 0,18 → 0,28 s, topór 0,30 s bez zmian. Skutek uboczny dla serii lekkich (z danych): DPS sztyletu −45%, miecza 1H −22%, miecza 2H −25%; TODO(blocker: B46), decyzja użytkownika. test_attack_body 5/5, test_combat_dynamics 28/28 (budżety czasu zmienione pod nowe wymaganie), test_enemy_ai 12/12, test_enemy_behaviour 24/24. Nie przechodzą: test_action_transitions 7/9, test_behaviour_clips 6/7, test_tpp_enemy_clips 2/4, test_weapon_grip 0/2 (chwyt drugiej dłoni, B162).
- Wzór obrażeń (decyzja użytkownika, 23.12 wieczór): wraca K = S / √AS, Cₙ = K × (n − 1). `combat_formulas.gd`, `melee_weapon_controller.gd`, CSV i dokumenty przywrócone; test_combat_formulas 9/9, test_phase3_melee_parry_mannequins 4/4. Kopia wersji bez √AS: `~/echoes-archiwum-2026-12-23/wzor_przed_powrotem_do_as/`.
- Naciąganie kuszy: synteza (ton 68–110 Hz drgający 9 razy na sekundę) brzmiała jak żaba. Zastąpiona nagraniami CC0: `assets/audio/crossbow/crossbow_reload.wav` (zatrzask w chwili `string_drawn`), pętla i klik wrogów w `assets/audio/telegraph/`; źródła w `assets/audio/LICENCJE.md`. test_crossbow 8/8, test_telegraph_audio 10/10. Brzmienie do oceny przez człowieka.
- Płoty wokół pól: `Gospodarstwo/PlotyPol`, 334 odcinki wokół 26 pól i ich części, wejście w każdym (obóz bandytów na polu 16 ma dwa szersze). Dane `data/world/field_fences.json`, narzędzie `scripts/tools/build_field_fences.gd` (dopisuje tylko własny węzeł, 10 odcinków w Zagrodzie osadziło na gruncie). Słupki `farm/fence.glb` mają teraz 0,65 m w ziemi, więc osadzone są też płoty postawione wcześniej. test_field_fences 3/3, test_world_enemies 10/10, test_world_village_paths 6/6, test_performance_budget 8/8, test_world_hermitage 4/4.
- **Scena jest ustawiana ręcznie przez użytkownika (od 23.12, 19:00).** `data/world/user_scene.lock` blokuje `build_world_village_forest.gd` na `world_map.tscn`; dopisywać wolno tylko własne węzły. Kopia sceny i terenu użytkownika z 19:36: `~/echoes-archiwum-2026-12-23/przed_plotami/`.
- Skutki ręcznych zmian sceny i terenu, do decyzji użytkownika: zejście do krypty zasypane (dół miał 3,6 m, ma ok. 1,2 m), model klasztoru obniżony o 11,6 cm (zakonnicy nad posadzką), pług `plough_10` 1,9 m nad ziemią, `fence_25`, `fence_26` i `fence_31` pod mapą. Stąd test_world_map 15/21 i test_monastery_npcs 3/4.
- W toku: chwyt broni u bandytów (B162), ragdoll potworów; oba oceniane z kamery gracza.
