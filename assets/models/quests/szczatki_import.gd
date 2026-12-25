@tool
extends EditorScenePostImport

## Import szczatki_mysliwego.glb: glTF nie przenosi do Godota siły odbicia, a przy domyślnej (0.5) kałuża pod
## niskim kątem bieli się od nieba jak rtęć. Tu odbicie krwi na ziemi i wnętrzności jest przygaszone.

const SPECULAR := {"M_pool": 0.10, "M_trail": 0.06, "M_paw": 0.06, "M_viscera": 0.30, "M_flesh": 0.30}


func _post_import(scene: Node) -> Object:
	for n: Node in scene.find_children("*", "MeshInstance3D", true, false):
		var mesh := (n as MeshInstance3D).mesh
		for s in mesh.get_surface_count():
			var mat := mesh.surface_get_material(s) as BaseMaterial3D
			if mat != null and SPECULAR.has(mat.resource_name):
				mat.metallic_specular = SPECULAR[mat.resource_name]
	return scene
