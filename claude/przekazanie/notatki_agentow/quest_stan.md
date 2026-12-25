# Quest: stan (agent „zadanie”)
Plan: data/quests/syn_garbatej.json, scripts/quests/{quest_log,dialogue_runner,syn_garbatej,quest_wolves}.gd,
scripts/ui/{dialogue_box,quest_tracker}.gd, scripts/world/dialogue_camera.gd, scena, testy, rendery w $S/zadanie/.
Blokery: B273 kwestie wężoludzia, B274 brak tekstu po odkryciu ciała/powrotu do Garbatej, B275 ogłoszenie/plotka,
B276 brak nagrania jedzenia mięsa, B277 moje promienie/liczby.
- [ ] kod  - [ ] testy  - [ ] rendery
2026-12-25 decyzje autora (koordynator): ciało = Janson; bez wężoludzia/siekiery; bez narracji, wymuszonego obchodzenia
i auto-dobycia sztyletu; koniec na znalezieniu ciała (w toku). Kod już przerobiony. Teraz: testy i rendery.
Koordynator 2/3: rozmówcy = istniejące węzły NPC_Jagna_Studnia / NPC_Jarek_Podworze; NameTag; „F - Rozmawiaj”; NpcActor.begin_talk/end_talk.
Testy quest 9/9 i dialogue_camera 1/1 przed NameTag. Teraz: testy, rendery, koszt klatki, raport.
05:40: (a) ciało przenieść za chatę na północ (pomiar: zadanie/miejsce.gd MODE=szukaj, test niewidoczności z farm, stanowiska
wilków), (b) wzór kadru ~/echoes-archiwum-2026-12-25/dialog/referencja_kadru.png: LPM dalej / PPM dokończ, tekst 45 zn/s,
bez instrukcji, pływające okno 85% pola 5:3, proza 3 linie, kadr 0,618/0,382, mid-shot; NameTag gotowy.
2026-12-25 po restarcie: ciało (-97.4; 7.5) yaw 90, 4 płoty plecione w Oslona (scale y 1.35), okno/kadr wg wzoru, LPM/PPM,
testy OK, rendery w zadanie/r2, r1800, rozm.png, cialo.png, porownanie_wzor.png. DialoguePerformer NIEwpięty. Oddane raportem.
2026-12-25 poprawki kadru (kąt twarzy, postronni, czcionka, pasek, smuga): testy OK, porownanie_trzy.png. Oddane.
