# Twarze, usta i gesty w rozmowie: wpięcie i API

## Wpięcie (jedna linia w scripts/quests/syn_garbatej.gd, na końcu _ready())
    add_child(DialogueDirector.new(self, "syn_garbatej", "Cialo"))
DialogueDirector (scripts/animation/dialogue_director.gd) słucha istniejących sygnałów zadania: conversation_started,
dialogue_line_started, dialogue_text_rushed, conversation_ended. Korzysta z quest.actors, quest.ekbert, quest.marker().
Sprawdzone w świecie bez edycji plików zadania (dodany z zewnątrz): obie rozmowy, PPM zamyka usta, po rozmowie nic nie zostaje.
Linii `npc.play_loop(...)` w _on_line nie trzeba usuwać: wykonawca sam wraca do klipu podstawowego.
Opcjonalnie w start_conversation: DialoguePerformer.prewarm(actors[id], String(id)) — setup to ok. 0,8 s na postać
za pierwszym razem (dwie postacie przy ściemnieniu ok. 1,5 s).

## DialoguePerformer (jedna instancja na postać; dodać do drzewa przed setup)
- setup(postać, rozmówca, "garbata"|"aleksandr"|"ekbert", {"points": {"forest": V3, "field": V3}, "face": id, "seed": int})
- say(tekst_strony, znaki_na_s, wpis), listen(wpis_listener), finish_line(), end()
- entry_of("syn_garbatej", rozmowa, nr_wpisu) (nr jak runner.entry_of), entry_index(dialogs[rozmowa], tekst)

## Dane
data/dialogue/performance_syn_garbatej.json (mina i gesty do każdej kwestii), dialogue_gestures.json (ręce, gesty,
postawy), faces.json (usta, zęby, powieki). Nowy mieszkaniec: wpis w faces.json i characters w dialogue_gestures.json.
