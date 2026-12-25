class_name StartRegionWorld
extends TerraIncognitaWorld

## Scena świata scenes/world/start_region.tscn: wycinek 512 x 512 m wyspy wokół przystani rzecznej.
## Teren Terrain3D, woda, lokacje i POI są zapisane w scenie i edytowalne w edytorze (źródłem prawdy jest scena);
## roślinność i rekwizyty układa się ręcznie (instancer Terrain3D, folder Rekwizyty). Skrypt nie jest @tool.
## Cała logika uruchomieniowa (gracz, wioskowi NPC, wrogowie, zwierzęta, mapa, niebo) pochodzi z TerraIncognitaWorld,
## a dane terenu (TerraIncognitaTerrain w trybie sceny) są ograniczone do wycinka.

const REGION_META := "res://data/terrain/start_region/meta.json"
