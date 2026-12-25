# Ryby w rzekach world_map: wspólna umowa dla trzech agentów

Zlecenie użytkownika z 23.12: dodać rybki do wody i je zanimować. Osobni agenci: model, tekstura, animacja.

## Gatunki

| id | Nazwa | Długość | Sylwetka | Barwy | Zachowanie |
|---|---|---|---|---|---|
| pstrag | Pstrąg potokowy | 0,28 m | wrzecionowata, mocny trzon ogona | oliwkowy grzbiet, żółty bok, czerwone i czarne kropki z jasną obwódką | pojedynczo i po 2-4, stoi pod prąd, zrywy |
| lipien | Lipień | 0,32 m | smukła, wysoka płetwa grzbietowa | stalowoszary, fioletowy połysk, pręgi na płetwie | małe grupy przy dnie |
| strzebla | Strzebla potokowa | 0,08 m | drobna, walcowata | brązowozielony grzbiet, ciemny pas na boku, jasny brzuch | ławice 12-30 na płyciźnie |

## Model

- `assets/models/wildlife/fish/<id>.glb`, generator `assets/blender/generate_fish.py`. Jedna siatka, jeden slot materiału `M_Fish_<id>`.
- Godot: nos w stronę -Z (Blender +Y), grzbiet +Y (Blender +Z), początek w środku ciężkości. Długość jak w tabeli.
- Budżet: pstrag i lipien do 700 trójkątów, strzebla do 160; do każdego `<id>_lod1.glb` (do 120 / 40).
- UV: rzut z boku na całą rybę z płetwami, wspólny dla obu boków. U = 0 na nosie, U = 1 na końcu płetwy ogonowej, liniowo po długości. V = 0,5 na linii środka ciała, 1 UV w pionie = 0,5 długości ryby (w obrazie: grzbiet u góry). Oczy, wieczka skrzelowe i płetwy są w tym samym rzucie.
- Kolor wierzchołka: R = okluzja, G = 1 na błonach płetw (0 na ciele), B = odległość od nosa 0..1.

## Tekstura

- `assets/textures/wildlife/fish/<id>_{albedo,normal,roughness}.png`, 1024 x 512 (strzebla 512 x 256), generator `build_fish_textures.py` w tym samym katalogu; `materials/wildlife/M_Fish_<id>.tres` jako StandardMaterial3D do podglądu.
- Rysowane od zera. Alfa w albedo: 1 na ciele, 0,55-0,85 na błonach płetw, z promieniami.

## Animacja i życie

- `shaders/fish_swim.gdshader` (fala wzdłuż ciała według B, ogon najmocniej, płetwy piersiowe, przechył w zakręcie; parametry w INSTANCE_CUSTOM), `scripts/wildlife/fish_school.gd` (ławice jako MultiMesh, prąd rzeki, omijanie brzegu i dna, płoszenie przez gracza i przeciwników, wyskok pstrąga po owada z kręgami na wodzie), `data/fish.json`.
- Woda: `data/world/rivers.json`, węzły `Rivers/Woda_river_1`, `Woda_river_2`. Ryba nigdy nie wychodzi z wody, brzuch co najmniej 3 cm nad dnem, grzbiet 4 cm pod lustrem (poza wyskokiem). Gdzie jest za płytko, ryb nie ma.
- Koszt: do 250 ryb na mapie, do 0,3 ms CPU na klatkę, brak węzła na rybę; poza 45 m znikają.

Węzeł do world_map.tscn dodaje koordynator, bo tę scenę użytkownik edytuje ręcznie.
