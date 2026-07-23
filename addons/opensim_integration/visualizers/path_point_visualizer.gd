extends RefCounted
class_name OSimPathPointVisualizer

## Create/update pair for muscle-tendon path points: the discrete nodes along
## each muscle path (fixed via points and computed wrap points), drawn as small
## beads on the muscle line.
##
## Consumes the SAME world-space path data as the muscle line visualizer
## (Model.getMusclePath), so when both categories are on the path is computed
## once and both read it -- no extra OpenSim cost for the points.
##
## The point count per muscle changes every frame as the muscle wraps, so each
## muscle gets a MultiMesh (one instanced sphere per point, variable count)
## rather than a fixed pool of nodes that would need churning.
##
## Not distinguished: via points vs wrap points. getMusclePath returns them
## interleaved without type, so they render uniformly. Splitting them would need
## the PathPointSet / wrap-point APIs.

const POINT_RADIUS := 0.006
## Amber, to read as distinct nodes against the red muscle line.
const POINT_COLOR := Color(1.0, 0.85, 0.2)

var _sphere: SphereMesh
var _material: StandardMaterial3D


func _init() -> void:
	_sphere = SphereMesh.new()
	_sphere.radius = POINT_RADIUS
	_sphere.height = POINT_RADIUS * 2.0
	_sphere.radial_segments = 8
	_sphere.rings = 4

	_material = StandardMaterial3D.new()
	_material.albedo_color = POINT_COLOR
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED


## One MultiMeshInstance3D per muscle under `container`. Instances (the points)
## are filled in by update(); at create time each MultiMesh is empty.
func create(muscle_names: PackedStringArray, container: Node3D) -> Dictionary:
	var nodes := {}

	for muscle_name in muscle_names:
		var mmi := MultiMeshInstance3D.new()
		mmi.name = muscle_name
		mmi.material_override = _material

		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _sphere
		mm.instance_count = 0
		mmi.multimesh = mm

		container.add_child(mmi)
		nodes[muscle_name] = mmi

	return nodes


## Place one bead at each path point. `paths` is {muscle_name: PackedVector3Array}
## in world space -- the same dictionary the muscle line visualizer consumes.
func update(nodes: Dictionary, paths: Dictionary) -> void:
	for muscle_name in nodes:
		var mmi: MultiMeshInstance3D = nodes[muscle_name]
		var mm: MultiMesh = mmi.multimesh
		var points: PackedVector3Array = paths.get(muscle_name, PackedVector3Array())

		# Resizing a MultiMesh reallocates and clears its instance buffer, so
		# only touch instance_count when it actually changed; always rewrite the
		# transforms (the points move every frame).
		if mm.instance_count != points.size():
			mm.instance_count = points.size()
		for i in range(points.size()):
			mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, points[i]))
