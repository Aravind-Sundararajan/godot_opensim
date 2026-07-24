extends RefCounted
class_name OSimMassCenterVisualizer

## Create/update pair for body centres of mass.
##
## Mirrors osim_render's Body Mass Centers category: one small gold sphere at
## each body's COM. Positions come from ModelManager.compute_mass_centers(),
## which composes Body::getMassCenter() (a body-frame offset) with the body's
## ground transform -- the sphere tracks the COM, not the body origin.

const COM_RADIUS := 0.005
const COM_COLOR := Color(1.0, 0.843, 0.0)


func create(body_names: PackedStringArray, container: Node3D) -> Dictionary:
	var nodes := {}

	var material := StandardMaterial3D.new()
	material.albedo_color = COM_COLOR
	material.metallic = 0.0
	material.roughness = 0.5

	var sphere := SphereMesh.new()
	sphere.radius = COM_RADIUS
	sphere.height = COM_RADIUS * 2.0

	for body_name in body_names:
		var com := MeshInstance3D.new()
		com.name = body_name
		com.mesh = sphere
		com.material_override = material
		container.add_child(com)

		nodes[body_name] = com

	return nodes


## `positions` is {body_name: Vector3} in world space.
func update(nodes: Dictionary, positions: Dictionary) -> void:
	for body_name in nodes:
		var pos = positions.get(body_name)
		if pos != null:
			(nodes[body_name] as Node3D).position = pos
