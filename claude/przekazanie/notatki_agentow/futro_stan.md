# Futro i włosy - stan
Etap 1 (wilk) zrobiony: shaders/fur_{common.gdshaderinc,shell,fin}, scripts/vfx/fur_{mesh,coat}.gd, assets/textures/fur/*, data/fur_hair.json,
hak w scripts/wildlife/wildlife_actor.gd (kopia: ~/echoes-archiwum-2026-12-25/futro/). Rendery: $S/futro/r0 (bez), r1 (z), run/ + wilk_bieg.mp4; skrypt $S/futro/wilk.gd.
Dalej: warkocze Garbatej -> włosy -> niedźwiedź/ryś, pomiary ms, tests/test_fur_hair.gd.
- Po uwagach koordynatora: krótka sierść na bokach, miękka krawędź, odblask pod światło; arkusz $S/futro/etap1b_probka.png (aktualny), skrypty perf.gd, wilk.gd MODE=lod.
- Zostało: pełny film (przerwany timeoutem na 87/120), pomiar ms po zmianach (GPU zajęte 25.12 14:00), testy wilka, potem włosy (kod jeszcze niezapisany; plików głów NPC nie ruszać bez uzgodnienia).
