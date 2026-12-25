# Podział pracy agentów dla Claude Code

Echoes of Astoria · etap 1 (pionowy wycinek) · stan na 21.12.2026

Status: propozycja do zatwierdzenia. Claude Code przeczytał oba dokumenty. Decyzja z 21.12: stary kod z kosza zostaje trwale usunięty, projekt zaczynamy od zera (sekcja 9, punkt 1).

Źródła: dokument projektowy (sekcje 1–9), zadania Etapu 1 (sekcje 11–12 tego dokumentu, Z0.1–Z6.4; plik zadań scalony 21.12), wyciąg z kodu i INSTRUKCJA (sygnały, kontroler broni, zasady wejścia).

## 1. Zasady podziału

1. Jeden agent, jeden obszar plików. Dwóch agentów nie edytuje tego samego pliku.
2. Agent startuje od zera. Dostaje swój kontrakt i swoje zadania, a nie całą historię projektu.
3. Logika bez sceny (RefCounted, czyste funkcje, np. LocomotionState i wzór obrażeń) jest testowana osobno. Sceny tylko łączą ją z grą.
4. Koordynator (główna sesja Claude Code) jako jedyny zmienia project.godot (InputMap, warstwy kolizji), zadania i dokumenty projektu. Scala pracę i uruchamia bramkę testów.
5. Agent nie zleca pracy innym agentom. Zlecenia idą przez koordynatora.
6. Wartości niezatwierdzone zostają placeholderami z komentarzem `TODO(blocker: Bn)`. Agent nie zgaduje.
7. Agenci nie zmieniają dokumentów projektu (claude/*.md) ani System-walki.xlsx bez zgody użytkownika.

## 2. Zespół

| Agent | Zadania | Własność (pliki) | Nie rusza |
| --- | --- | --- | --- |
| Koordynator (główna sesja) | Z0.1, Z0.2, Z6.4; scalanie | project.godot, zadania, dokumenty projektu | kodu funkcji poza scalaniem |
| Testy i jakość | Z0.3, Z6.1–Z6.3 | tests/e2e/, tests/gates/ | pisze kod gry; tylko odczyt scripts/ |
| Walka | Z1.1–Z1.5, Z1.7, Z3.2, Z3.3 | scripts/combat/, data/weapons.json, data/hp_table.json, player_weapon_controller.gd | animacji, modeli, System-walki.xlsx bez zgody |
| Ruch i kamera | Z2.1, Z2.2, Z2.5 | scripts/player/ (player_controller.gd, LocomotionState, stamina, kamera FPP), korzeń sceny gracza | broni, animacji |
| Animacje i broń w dłoni | Z2.3, okna trafień z Z3.2, O9, O15, O16 | scripts/animation/ (fpp_body_animator.gd, rig broni), scenes/player/fpp_body.tscn, data/anim_map.json | logiki obrażeń |
| Modele i assety | blockout (część Z5.1), punkty chwytu, modele broni i postaci, brakujące klipy w Blenderze, tekstury | assets/models/, assets/textures/, assets/blender/ | kodu gry |
| Ragdolle i fizyka | Z2.4, Z4.1–Z4.3, ragdoll (propozycja) | scripts/physics/, scenes/physics/ragdoll_component.tscn, kształty hitboxów i warstwy kolizji | AI wrogów (komponent dołącza Wrogowie) |
| Shadery i wygląd | efekty trafienia (część Z3.5), styl low poly (propozycja) | shaders/, materials/, environment/ | logiki |
| Wrogowie i AI | Z3.4, Z4.4, Z4.5 | scripts/enemies/ (enemy_base.gd), data/enemies.json, scenes/enemies/ | fizyki (używa komponentu ragdoll, nie edytuje go) |
| Świat, dialogi i HUD | Z5.1 (ustawienie sceny), Z5.2–Z5.6 | scripts/world/, scripts/ui/, data/dialogi/, data/lore/, world.tscn (scena główna) | modeli |

Kiedy hitbox jest aktywny, decyduje Walka, na podstawie okien z animacji. Kształty hitboxów i warstwy kolizji należą do Fizyki.

## 3. Pliki nowego projektu i ich właściciele

Stary kod nie jest punktem wyjścia. Agenci piszą od zera według dokumentu projektowego i zadań.

| Plik | Właściciel | Uwagi |
| --- | --- | --- |
| player_controller.gd | Ruch i kamera | Przełącznik kursora: Tab, tymczasowo (O7) |
| player_weapon_controller.gd | Walka | Wejście ataków i ładowania; wywołuje rig broni z Animacji |
| fpp_body_animator.gd i rig broni (HandRig) | Animacje i broń w dłoni | Topór bez pchnięcia (O1); seria czterech ciosów sztyletu w animacji (O2) |
| player_hud.gd | Świat, dialogi i HUD | Bez klawisza F1 w HUD (INSTRUKCJA, sekcja 1) |
| enemy_base.gd | Wrogowie i AI | Kategorie wagi (Z3.4) |
| LocomotionState (nowy) | Ruch i kamera | Czysty kod, testowany bez sceny |

## 4. Kontrakty do ustalenia przed startem

Nazwy są propozycją na podstawie INSTRUKCJI i zadań. Zatwierdza je koordynator przed uruchomieniem agentów.

| Kontrakt | Kierunek | Definiuje |
| --- | --- | --- |
| hp_changed, stamina_changed(current, max), stamina_insufficient, evade_state_changed | Ruch i Walka → HUD | Ruch (stamina, uniki), Walka (HP) |
| damage_taken, damage_avoided, weapon_charge_changed(active, ratio), weapon_hit_landed(damage, is_heavy), weapon_equipped | Walka → HUD | Walka |
| is_charging_heavy(), is_busy_attacking(), charge_ratio | rig broni → Ruch i kontroler broni (chód 72%, brak sprintu) | Walka (reguły ładowania), Animacje (rig) |
| add_look_sway(motion), pick_up(weapon) | Ruch → broń | Ruch |
| markery okien trafień (klip, początek i koniec w ułamkach cyklu 1/AS) | Animacje → Walka | Animacje |
| take_hit(damage, attacker_id, is_heavy, kierunek) | Walka → Wrogowie | Walka |
| knockback(origin, strength), enter_ragdoll(impulse) | Fizyka → Wrogowie | Fizyka |
| fall_landed(height) | Ruch → Fizyka (próg 2 m, B7) | Ruch |
| anim_map.json: nazwy klipów i kości | Modele → Animacje | Animacje |

## 5. Fazy i kto jest aktywny

Najwyżej trzech agentów naraz. Na start: Koordynator, Testy i jakość, Walka, Ruch i kamera. Pozostałych uruchamia się wraz z fazą. Fazy 4–6 są odłożone (sekcja 12): nie uruchamiamy ich przed zamknięciem faz 0–3.

| Faza | Agenci | Uwagi |
| --- | --- | --- |
| 0 | Koordynator (Z0.1, Z0.2), Testy (Z0.3) | Z0.2 czeka na klawisz zmiany broni (O17); placeholder dopuszczalny |
| Przed Fazą 2 | Modele (inwentarz .glb, punkty chwytu), Animacje (kości i klipy, O16) | Pakiety są w projekcie, decyzja o pakiecie bazowym w sekcji 10 |
| 1 | Walka (Z1.1–Z1.5, Z1.7), Testy (testy formuł z arkusza) | Z1.6 tylko po zgodzie użytkownika |
| 2 | Ruch i kamera (Z2.1, Z2.2, Z2.5), Animacje (Z2.3) | Ragdolle i fizyka (Z2.4) po interfejsie fall_landed z Ruchu |
| 3 | Walka (Z3.2, Z3.3), Animacje (okna trafień, topór, sztylet), Wrogowie (Z3.4), Shadery (część Z3.5) | Trzy agenty naraz |
| 4 (odłożona) | Ragdolle i fizyka (Z4.1–Z4.3), Wrogowie (Z4.4, Z4.5) | Ragdoll wymaga kości z pliku (O16) |
| 5 (odłożona) | Świat, dialogi i HUD (Z5.1–Z5.6), Modele (blockout, postacie NPC), Shadery (klasztor) | |
| 6 (odłożona) | Testy i jakość (Z6.1–Z6.3), Koordynator (Z6.4) | Bramka końcowa |

## 6. Bramka przed scaleniem

Każdy agent zgłasza: numery zrobionych zadań, zmienione pliki, wynik testów, listę `TODO(blocker: Bn)` i pytania do użytkownika.

Koordynator scala tylko wtedy, gdy:
- testy GUT przechodzą headless,
- poza InputMap nie ma zakodowanych klawiszy (Z0.2),
- w kodzie liczby mają kropkę, a w dokumentach przecinek,
- nowe wartości mają numer blokera albo są zatwierdzone,
- nie ma kodu z sekcji Poza zakresem (Łuk, magia, ekwipunek, zapis gry poza jednym punktem startu).

Kryteria zakończenia etapu 1 (z pliku zadań): działa wycinek z Z6.1, testy są zielone, a blokery B1–B8 są zamknięte albo oznaczone jako placeholdery w raporcie. Teraz domykamy fazy 0–3 (podstawy gameplayu). Fazy 4–6 czekają (sekcja 12).

## 7. Blender i GIMP

Agent Modeli pisze skrypty Blendera (bpy) i listy kroków dla GIMP. Potwierdzone 21.12 przez Claude Code: Blender jest w systemie (`/usr/bin/blender`), więc agent Modeli może eksportować .glb i tekstury sam. Są też GIMP i Godot.

Agent sprawdza wynik importem w Godot i testami.

## 8. Propozycje nowych zadań (do zatwierdzenia, nie dopisane)

- Z4.6 Ragdoll śmierci wroga. Wymaga decyzji B15: ragdoll czy animacja.
- Z3.6 Efekt trafienia (błysk, shader) jako rozszerzenie Z3.5.
- Z5.7 Styl low poly: materiały, światło i mgła klasztoru (inspiracje: Oblivion, Dark Messiah, Blade of Darkness).

## 9. Otwarte decyzje

1. Stary kod w koszu: decyzja z 21.12 brzmi trwale go usunąć i zacząć od zera. Przed opróżnieniem kosza potrzebne jest wyraźne potwierdzenie, bo to nieodwracalne.
2. Śmierć wroga: ragdoll czy animacja? (B15)
3. Czy dopisać propozycje z sekcji 8 do listy zadań Etapu 1 (sekcja 11)?
4. Klawisz zmiany broni (O17) nadal otwarty; blokuje Z0.2.

## 10. Animacje: pakiety (sprawdzone 21.12)

Źródło: raport Claude Code z 21.12. Pliki leżą w nowym, pustym projekcie (główny katalog), nie w kodzie. Liczby klipów i nazwy kości pochodzą z raportu.

| Pakiet | Klipy | Kości dłoni | Ma (walka i ruch) | Brakuje | Licencja |
| --- | --- | --- | --- | --- | --- |
| Quaternius, `AnimationLibrary_Godot_Standard.glb` | 46 | `DEF-hand.L`, `DEF-hand.R` | Sword_Attack, Sword_Idle, Roll, Sprint_Loop | uniki kierunkowe, pchnięcie, cios od góry, ciosy sztyletem, broń dwuręczna | CC0, także komercyjnie |
| explosive.ws, `Unarmed.glb` (wersja darmowa) | 64 | `B_L_Hand`, `B_R_Hand` | uniki w lewo, prawo i tył, przewroty w 4 kierunkach | unik do przodu, ataki bez broni, broń dwuręczna | do sprawdzenia; podobny pakiet w sklepie Godot to darmowa próbka |

Oba pakiety mają po 53 kości, ale inne nazwy, więc klipów nie można mieszać bez przemapowania (retargetingu).

Propozycja: Quaternius jako pakiet bazowy. Ma licencję CC0, szkielet obejmuje ciało i klipy z mieczem, a plik jest już w nowym projekcie. Uniki z explosive.ws można dodać później, po sprawdzeniu licencji i po teście jednego uniku przeniesionego na szkielet Quaternius w Blenderze. Topór, pchnięcie, broń dwuręczna i parry trzeba dorobić w Blenderze (O9). Ciosów sztyletem w UAL 1 nie ma.

Do sprawdzenia: Quaternius Universal Animation Library 2 (CC0, styczeń 2026). Według opisu ma ciosy bronią i combo z 3 i 4 uderzeń, co może pokryć sztylety i część cięć. Wersja standard to ok. 70% pakietu. Trzeba sprawdzić, czy jej szkielet zgadza się z UAL 1 i które klipy są w wersji standard.

Do zatwierdzenia: pakiet bazowy. O16 (kości i klipy) jest rozstrzygnięty dla obu pakietów z UAL 1; UAL 2 wymaga sprawdzenia.

## 11. Zadania Etapu 1: fazy 0–3

Zadania są w kolejności zależności. Nie zaczynaj fazy, dopóki nie są zamknięte blokery, których ta faza dotyczy (dokument projektowy, sekcja 8). Każde zadanie kończy się testem albo sceną do sprawdzenia. Gdy brakuje wartości lub decyzji, zostaw placeholder z komentarzem `TODO(blocker: Bn)` i wpisz go do raportu. Nie zgaduj.

### Faza 0: fundament

- **Z0.1** Utwórz projekt Godot 4 z rendererem Vulkan. Struktura: `scenes/`, `scripts/`, `data/`, `tests/`, `assets/`. Akceptacja: pusta scena uruchamia się na Linuksie, eksport Linux działa.
  - Stan 21.12: stary projekt jest w koszu i zostanie trwale usunięty (decyzja z 21.12, sekcja 9). Nowy projekt zaczynamy od zera. Eksport Linux i struktura katalogów do sprawdzenia.
- **Z0.2** Skonfiguruj InputMap pod klawiaturę (na razie): ruch, skok (Spacja), sprint (Shift), interakcja (F), przełącznik kursora (Tab, tymczasowo), atak lekki i ciężki, unik (Alt), parry bez klawisza (B12), zmiana broni (B14). Pad dodamy później. Akceptacja: logika odwołuje się tylko do nazw akcji, bez zakodowanych przycisków.
- **Z0.3** Dodaj framework testów (np. GUT) z uruchamianiem headless. Akceptacja: jedno polecenie uruchamia wszystkie testy i zwraca kod wyjścia.

### Faza 1: dane i formuły (bez sceny)

- **Z1.1** Moduł obrażeń: DMGₙ = A × B + Cₙ, gdzie B = 1 + (3·STR + 2·U) / 384, Cₙ = K × (n − 1), K = S / √AS (przywrócone 23.12). Akceptacja: testy dla kilku punktów z arkusza po aktualizacji (Z1.6).
- **Z1.2** Cache obrażeń: przelicza się tylko przy zmianie broni lub progresji. Przy zwykłym ciosie liczona jest tylko premia combo. Akceptacja: test sprawdza, że przeliczenie nie odbywa się przy zwykłym ciosie.
- **Z1.3** Licznik combo n: wraca do 1, gdy cios trafia innego wroga (inne ID_ENEMY) niż poprzedni. Chybiony timing daje słabszy cios, ale combo trwa. Każdy cios serii RMB sztyletu zwiększa n o jeden (O10). Akceptacja: testy sekwencji (ten sam wróg, inny wróg, chybienie).
- **Z1.4** Bronie jako dane: Sztylet, Miecz 1H, Miecz 2H, Topór. Umiejętność U (0–100) osobno dla 1H i 2H. Akceptacja: walidacja zakresu U; klasa S z U według tabeli z B3.
- **Z1.5** Skalowanie HP, tabela w `data/hp_table.json`:
  - bohater: HP(L) = 150 + 28,13 · ln(L!), L = 1–60;
  - przeciwnik: HP(L) = 150 + 131,94 · ln(L!), L = 1–30.

  Akceptacja: bohater na poziomie 60 daje ok. 5457 HP, przeciwnik na poziomie 30 ok. 10 000 HP (tolerancja wynika z zaokrąglenia współczynników).
- **Z1.6** Zaktualizuj System-walki.xlsx do wersji √AS i usuń strefy dystansu. Najpierw wygeneruj CSV z wynikami testów do porównania. Zmianę pliku wykonaj tylko po zgodzie użytkownika.
- **Z1.7** Progresja cech: 7 cech, start od 10, maksimum 100. 30 punktów przy kreacji, najwyżej +15 do jednej cechy. 10 punktów za poziom. Akceptacja: walidacja limitów, bez UI.

### Faza 2: gracz, ruch i kamera

- **Z2.1** Kontroler gracza ze stanami idle, walk, run, sprint, jump, fall. Ruch liczony względem kamery FPP, niezależny od stanu bojowego i uzbrojenia. Akceptacja: przejścia stanów sprawdzone w scenie testowej.
- **Z2.2** Kamera FPP z kolizją ze ścianami. Rozglądanie myszą teraz, padem w późniejszym kroku. FPP także dla walki wręcz (decyzja z 21.12, zamiast TPP z opisu z 01.12). Akceptacja: kamera nie przenika geometrii blockoutu, a dłonie-placeholdery są w kadrze.
- **Z2.3** Stany animacji: nietykalność podczas uniku i przewrotu (i-frames, czas do ustalenia, O18), wyciąganie i chowanie broni. Jeśli brak assetów, użyj placeholderów.
- **Z2.4** Obrażenia od upadku wspólne dla gracza i odrzuconych wrogów, próg 2 m (O6, B7). Akceptacja: test wartości obrażeń dla wysokości.
- **Z2.5** Stamina: start 100, regeneracja 10 na sekundę. Odliczanie 3 s bez akcji, a po spadku do zera 5 s. Ciosy, uniki, sprint i ładowanie ciężkiego ataku zaczynają odliczanie od nowa. Koszty wg B13. Akceptacja: test licznika 3 s i 5 s, w którym każda akcja resetuje odliczanie.

### Faza 3: walka wręcz

- **Z3.1** Usunięte 21.12: brak przełącznika stylu ataku (B5, O4).
- **Z3.2** Hitboxy aktywne tylko w oknach animacji. Trafienie zgłasza ID_ENEMY i zadaje obrażenia z cache plus premię combo (Z1.2, Z1.3).
- **Z3.3** Parry: okno 150–250 ms przed trafieniem wroga, bez osobnego przycisku.
  - Sukces: hitstop, obrażenia krytyczne, odrzut, krótka nietykalność.
  - Pudło: zwykłe obrażenia, bez dodatkowej kary.

  Akceptacja: test okna na klatkach fizyki.
- **Z3.4** Kategorie wagi wrogów:
  - lekki: daleki odrzut, może trafić innych;
  - średni: ślizga się;
  - ciężki i boss: stagger i otwarcie na cios.

  Akceptacja: trzy typy wrogów o różnej reakcji.
- **Z3.5** Hitstop i prosty feedback (VFX, dźwięk) jako placeholdery.

## 12. Odłożone: fazy 4–6 (wrogowie, pionowy wycinek Ala Sol)

Te fazy zostają w planie, ale nie są w bieżącym zakresie. Zaczynamy je dopiero po zamknięciu faz 0–3 i za zgodą użytkownika. Treść zadań bez zmian.

### Faza 4: odrzut i wrogowie

- **Z4.1** Jeden system odrzutu z warstwą kolizji ze światem. Kolizje przez broad-phase Godota, bez porównań każdego z każdym. Akceptacja: licznik sprawdzeń przy 7 wrogach nie rośnie kwadratowo.
- **Z4.2** Strefy przywiązane do lokacji jako znaczniki (ognisko, przepaść, kolce). Na otwartym polu odrzut 2–4 m. Akceptacja: odrzut zatrzymuje się w tym zakresie.
- **Z4.3** Wróg w locie jako obiekt pasywny (B6). Akceptacja: obiekt nie zadaje obrażeń.
- **Z4.4** Prosta AI wroga: podejście, atak, prosty telegraf. Zachowania per typ są do ustalenia, więc użyj placeholderów. Akceptacja: wrogowie walczą bez zawieszania.
- **Z4.5** Arena fal z 7 wrogami, zgodnie z symulacjami w arkuszu. Akceptacja: fala startuje i kończy się poprawnie.

### Faza 5: pionowy wycinek Ala Sol

- **Z5.1** Blockout klasztoru-twierdzy: dziedziniec, spalone spichlerze (placeholdery).
- **Z5.2** Minimalny system dialogów: linia z opcjami odpowiedzi, dane w CSV lub JSON. Akceptacja: scena z postaciami Ekbert, rycerz Frantisek, kowal Banek i brat Iosef (zaopatrzenie).
- **Z5.3** Interaktywny element: popiersie z napisem „Ala Solus” jako wskazówka. Głos zostaje na później.
- **Z5.4** Minimalny HUD: pasek HP i wskaźnik combo. Reszta czeka na ustalenie HUD.
- **Z5.5** Start gry w klasztorze, jeden punkt startu i reset sceny po śmierci. Pełny zapis poza zakresem.
- **Z5.6** Wczytaj teksty z plików lore (wg B8), bez ręcznego przepisywania.

### Faza 6: domknięcie

- **Z6.1** Pełny przebieg: start, dialog, walka z falą 7 wrogów z użyciem parry, koniec wycinka.
- **Z6.2** Wszystkie testy zielone. W logu konsoli podczas przebiegu nie ma błędów.
- **Z6.3** Eksport Linux uruchamia się z menu startowego do końca wycinka.
- **Z6.4** Raport: lista zrobionych zadań, placeholdery z komentarzami `TODO(blocker)`, otwarte blokery.

## 13. Następny krok

Najpierw trzy decyzje: usunięcie pliku zadań z projektu (jego treść jest w sekcjach 11–12), trwałe opróżnienie kosza ze starym kodem oraz pakiet bazowy animacji. Potem, po zatwierdzeniu, przygotuję definicje subagentów w `.claude/agents/`, po jednym pliku na agenta: nazwa, opis, dozwolone narzędzia, pliki właściciela, zadania i kontrakty. Testy i jakość dostaną uprawnienia do odczytu i uruchamiania testów, bez zapisu w scripts/. Do Claude Code nic nie zostanie wysłane, dopóki nie zatwierdzisz.

## 14. Skrypty `@tool` i generowanie węzłów w Godot 4 (zasady z 23.12)

1. **Widoczność w edytorze (`owner`):** każdy węzeł tworzony dynamicznie w trybie edytora (`@tool`), który ma być widoczny w drzewie sceny i zapisany w `.tscn`, musi mieć ustawione `owner` po `add_child()`:
   ```gdscript
   add_child(node)
   if Engine.is_editor_hint() and get_tree() and get_tree().edited_scene_root:
       node.owner = get_tree().edited_scene_root
   ```
2. **Bezpieczeństwo `@tool`:**
   - logika edytora zawsze w `if Engine.is_editor_hint():`;
   - żadnej ciężkiej logiki ani tworzenia/usuwania węzłów w `_process()` bez jawnego wyzwalacza (`@export` bool jako przycisk albo ręczne wywołanie);
   - przy generowaniu geometrii lub instancji najpierw sprawdź i wyczyść poprzednio wygenerowane węzły, żeby nie powstawały duplikaty przy przeładowaniu sceny.
3. **Zakaz destrukcyjnej edycji `.tscn`:** nie nadpisuj ręcznie istniejących węzłów w `.tscn` bez wyraźnego polecenia. Narzędzie do budowania poziomu to skrypt `@tool` z bezpiecznym przyciskiem `@export` do jednorazowego uruchomienia w edytorze.
