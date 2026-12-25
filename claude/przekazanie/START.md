# Przekazanie prac: 25.12.2026, ok. 14:20

Dla Claude na innym urządzeniu: przeczytaj ten plik, potem `pamiec/MEMORY.md` z plikami obok (stałe zasady użytkownika) i pierwszy wpis dziennika w `PROJECT_STATUS.md`. Rozmowa z użytkownikiem jest po polsku, krótko i prosto.

## Stan
Gałąź `robocze` importuje się bez błędów. Testy tuż przed zapisem: quest_syn_garbatej 14/14, monster_wezoludz 16/16, performance_budget 8/8, dialogue_camera 1/1, dialogue_performer 6/6, world_wildlife 3/3, village_npcs 1/1. Pełnego przebiegu nie było. Znane błędy: world_map 16/21, monastery_npcs 3/4, weapon_grip 2/3.
Gałąź `gra` ma wersję z ok. 13:36, bez zmian opisanych niżej.

## Prace przerwane, w kolejności
1. **Głowa wężoludzia:** użytkownik wybiera miks, `obrazy/wezoludz_miks_glow.jpg`. W grze jest „nowa twarz, jego kaptur”. Gotowe modele: `zrodla/wezoludz_miks/m35|m50|m65/wezoludz.glb`; wybrany skopiować na `assets/models/monsters/wezoludz.glb`, zaimportować, test monster_wezoludz i render (tekstury w projekcie są z wersji w grze, sprawdzić zgodność). W Blenderze: zmienna `WEZ_MIX` (0,35/0,50/0,65), źródło `zrodla/snake_dlonie.blend`. Potem walka bronią, etap 1: `claude/wezoludz-walka-bronia.md`.
2. **Rozmowy:** mimika i gesty (`DialogueDirector`) oraz czcionka w `assets/fonts/` są w plikach, testy przechodzą. Brakuje filmu z rozmowy, oceny wyglądu i sprawdzenia, czy przygotowanie twarzy (ok. 0,8 s) nie zacina gry.
3. **Promienie światła:** próbka gotowa, `obrazy/promienie_bez_i_z.jpg`, czeka na ocenę użytkownika. Uwaga koordynatora: smugi z okien w wielkiej sali trochę za jasne i mgliste; stożek pod latarnią w wiosce ma widoczny brzeg. Koszt w ms niepotwierdzony raportem. Etap 2 w `notatki_agentow/promienie_stan.md` (B281). Brak testu.
4. **Futro wilka:** `obrazy/futro_wilka.jpg`. Zostało: koszt w ms, film, test, potem włosy postaci.
5. **NPC:** Torsten, Haldor, Knut zatwierdzeni razem z herbami. Hyn, Vít, Alstr zbudowani (`obrazy/npc_hyn_vit_alstr.jpg`), czekają na ocenę; ujęcie tyłu nie wyszło (kamera w ścianie), u Víta naszywka nachodzi na herb. Zostało 11 postaci: `claude/npc-imiona-i-herb.md`. Nikt z nowych nie stoi na mapie.

## Pytania do użytkownika
- (rozstrzygnięte 26.12) Głowa wężoludzia: użytkownik wybrał miks 50.
- Czy promienie są dobre, czy słabsze?
- Podobno naszyjnik Garbatej ma drewniany krzyżyk (raport agenta, niesprawdzone): usunąć?
- Kto mieszka w zamku: wężoludzie czy rycerze? Które barwy do kogo (B280)? Drugi Radek (B278)?
- Osiem drzew nad leśną ścieżką za zamkiem: przesunąć?
- Przerwa w łańcuchu adrenaliny: 2,5 czy 4 s?
- Dalszy ciąg zadania Garbatej: B273, B274.

## Czego nie ma w repozytorium
- Oryginały użytkownika `~/*.blend`, `~/*.glb` (poza kopią `snake_dlonie.blend`) i archiwa `~/echoes-archiwum-*` zostały na komputerze stacjonarnym.
- Ścieżki `/tmp/claude-1000/.../scratchpad` i `$S` w notatkach dotyczą tamtego komputera; potrzebne skrypty są w `narzedzia/`.
- Agenci z tamtej sesji nie są dostępni; trzeba uruchomić nowych z notatek.

## Praca na dwóch komputerach
Na koniec pracy na laptopie: commit i push. Na stacjonarnym przed pracą: `git pull`. Mapy i terenu nie zmieniać na obu naraz.
