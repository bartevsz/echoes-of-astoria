# Zadanie „Zaginiony syn Garbatej” — wspólny plan
Tekst autora (źródło prawdy, NIE poprawiać ani nie dopisywać kwestii): claude/zadanie-syn-garbatej.md. Reguły wspólne: ../WSPOLNE.md.
Zakaz zapisu: scenes/world/world_map.tscn, project.godot, PROJECT_STATUS.md, claude/*.md, originały użytkownika. Węzły na mapę dostarcza się jako osobną scenę scenes/world/quests/syn_garbatej.tscn; wstawi ją koordynator.
Pamięci jest mało: jeden proces Godota/Blendera naraz na agenta, start tylko gdy MemAvailable > 4,5 GB. Użytkownik może grać: nie zabijać cudzych procesów.
Braki tekstu lub sprzeczności: TODO(blocker: B273+), zgłosić, nie zmyślać.

## Miejsca
Studnia wioski (-34.5, -48). Chata: węzeł ChataDrwala (-94.5, 0.03, 22), obrót 113°, drzwi (+Z lokalne) na wschód; ciało i wilki ZA chatą, od lasu (zachód; uwaga: niewidzialna granica świata x≈-99, więc raczej północny lub południowy zachód/bok, sprawdzić miejsce). Poddasze: łóżko i skrzynia.

## Podział plików
- KOD (agent „zadanie”): scripts/quests/*, scripts/ui/dialogue_*.gd, scripts/ui/quest_*.gd, scripts/world/dialogue_camera.gd, data/quests/*, scenes/world/quests/*, tests/test_quest_*.gd, tests/test_dialogue*.gd.
- MODELE (agent „postacie”): assets/blender/generate_quest_*.py, assets/models/npc/garbata.glb, aleksandr.glb, assets/models/quests/*, assets/textures/quests/*, wpisy w data/npc_villagers.json.
Nazwy uzgodnione: villager "garbata", "aleksandr"; zwłoki assets/models/quests/szczatki_mysliwego.glb; siekiera assets/models/quests/siekiera_drwala.glb (jeśli w grze jest już pasujący topór, użyć go). Do czasu dostarczenia modeli KOD używa istniejących mieszkańców tylko w swoich testach.
