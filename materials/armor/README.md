# Biblioteka metali i zbroi (proceduralna)

Generator: `assets/textures/armor/build_armor_library.py` (potem `godot --headless --path . --import`).
Tekstury 1024 px, bezszwowe: `assets/textures/armor/metal_<nazwa>_{albedo,normal,roughness,metallic}.png`.
Spis i skala kafli: `data/materials/armor_palette.json`. API: `ArmorMaterials` (`scripts/world/armor_materials.gd`).

| Materiał | Zastosowanie | Kafel [m] |
|---|---|---|
| M_Metal_WroughtIron | okucia, ćwieki, sprzączki, kute płytki | 0,30 |
| M_Metal_BlackenedSteel | ciemne płyty, hełmy, karwasze | 0,35 |
| M_Metal_WornPlate | naramienniki i płyty rycerza (rdza w zagłębieniach) | 0,45 |
| M_Metal_Chainmail | kolczuga, czepce kolcze (rzędy kółek poziomo wzdłuż U) | 0,16 |
| M_Metal_TarnishedBronze | zaśniedziały brąz | 0,30 |
| M_Metal_Brass | stary mosiądz, sprzączki | 0,25 |
| M_Metal_AgedGold | oszczędne, matowe złocenia rycerza | 0,20 |

Zasady:
- UV w metrach (1 UV = 1 m), `uv1_scale` materiału robi resztę. V czyta się w dół (w kolczudze V = „w dół” po ubraniu).
- Kolor wierzchołków (liniowy, tak jak importuje go glTF; `vertex_color_is_srgb = false`) mnoży albedo: jaśniej na krawędziach płyt, ciemniej pod pasami i w zakładkach.
  Siatka bez kolorów wierzchołków wygląda normalnie.
- Rzemienie i pasy: `materials/leather/M_Leather_DarkOiled.tres`.
- Do tablic tekstur (jak `enemy_outfit`): czytać PNG po `texture_prefix` z JSON; `metallic` jest osobną mapą.
