extends RefCounted
class_name OSimMarkerVisualizer

## Create/update pair for experimental markers.
##
## Markers derive from OpenSim::Point, so `getLocationInGround(state)` yields the
## world position in one call -- there is no parent-frame composition to do (the
## Python side in osim_render composes frame ∘ local offset because it predates
## having the Point accessor handy). Orientation is meaningless for a point, so
## the transforms carry an identity basis.

const MARKER_RADIUS := 0.008
const MARKER_COLOR := Color(0.25, 0.85, 0.35)

## Markers whose name matches this prefix are internal rig markers, not real
## experimental markers, and are hidden from the scene.
const DRAG_MARKER_PREFIX := "__drag_"


func create(marker_names: PackedStringArray, container: Node3D) -> Dictionary:
	var nodes := {}

	var material := StandardMaterial3D.new()
	material.albedo_color = MARKER_COLOR
	material.metallic = 0.0
	material.roughness = 0.6

	var sphere := SphereMesh.new()
	sphere.radius = MARKER_RADIUS
	sphere.height = MARKER_RADIUS * 2.0

	for marker_name in marker_names:
		if marker_name.begins_with(DRAG_MARKER_PREFIX):
			continue

		var marker := MeshInstance3D.new()
		marker.name = marker_name
		marker.mesh = sphere
		marker.material_override = material
		container.add_child(marker)

		nodes[marker_name] = marker

	return nodes


## `transforms` is {marker_name: Transform3D} with the position in the origin.
func update(nodes: Dictionary, transforms: Dictionary) -> void:
	for marker_name in nodes:
		var xf = transforms.get(marker_name)
		if xf != null:
			(nodes[marker_name] as Node3D).transform = xf
