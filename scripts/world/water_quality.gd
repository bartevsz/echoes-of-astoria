extends RefCounted
## Podmiana shadera wody mapy w pamięci: z odbiciami z ekranu albo lekki, bez odczytu ekranu.
## Zasobów na dysku nie zapisuje. Parametry materiału (ssr_steps itd.) zostają przy podmianie.

const MATERIAL_PATH := "res://data/world/world_map_water.tres"
const SHADER_SSR: Shader = preload("res://shaders/world_map_water.gdshader")
const SHADER_BASIC: Shader = preload("res://shaders/world_map_water_basic.gdshader")

## Trzyma materiał w pamięci, żeby podmiana nie przepadła przy zmianie sceny.
static var _material: ShaderMaterial


## ssr_steps > 0: woda z odbiciami; 0: lekka. Zwraca materiał wody.
static func apply(ssr_steps: int) -> ShaderMaterial:
	if _material == null:
		_material = load(MATERIAL_PATH) as ShaderMaterial
	var wanted := SHADER_SSR if ssr_steps > 0 else SHADER_BASIC
	if _material.shader != wanted:
		_material.shader = wanted
	return _material
