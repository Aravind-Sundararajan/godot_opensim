extends RefCounted
class_name OSimJointVisualizer

## Create/update pair for joint centres.
##
## Laid out flat with world transforms, exactly like bodies. Parenting joint
## markers to their body would be cheaper, but a joint's child frame in OpenSim 4
## is usually a PhysicalOffsetFrame whose name does not match any body, so there
## is no reliable frame->body mapping to hang them from. Driving them from the
## same transform dictionary is uniform and always correct.

const MARKER_RADIUS := 0.012


## One sphere per joint under `container`. Returns {joint_name: MeshInstance3D}.
func create(model: GodotOpenSimModel, container: Node3D) -> Dictionary:
	var nodes := {}
	var joint_set := model.getJointSet()

	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.95, 0.35, 0.35)
	material.metallic = 0.1
	material.roughness = 0.5

	var sphere := SphereMesh.new()
	sphere.radius = MARKER_RADIUS
	sphere.height = MARKER_RADIUS * 2.0

	for i in range(joint_set.getSize()):
		var joint := joint_set.get_by_index(i)
		if joint == null:
			continue

		var marker := MeshInstance3D.new()
		marker.name = joint.getName()
		marker.mesh = sphere
		marker.material_override = material
		container.add_child(marker)

		nodes[joint.getName()] = marker

	return nodes


## `transforms` is {joint_name: Transform3D} in ground coordinates.
func update(nodes: Dictionary, transforms: Dictionary) -> void:
	for joint_name in nodes:
		var xf = transforms.get(joint_name)
		if xf != null:
			(nodes[joint_name] as Node3D).transform = xf
