extends RefCounted
class_name OSimMuscleVisualizer

## Create/update pair for muscle paths.
##
## Unlike bodies and markers, a muscle path is *geometry* that changes shape every
## frame, not a transform -- so this rebuilds each polyline per update. That makes
## it the expensive visualizer (it is the hot spot in osim_render too), which is
## why OpenSimScene skips it entirely when the Muscles category is hidden.
##
## Paths come from Model.getMusclePath(name, state) as world-space points, so the
## mesh is built in global coordinates and the node itself stays at identity.
##
## Not implemented: sampling the arc across a wrap surface. Points lying on a wrap
## object come back as single via points, where opensim-gui samples several points
## along the arc. Straight segments between via points are a good approximation
## until a muscle wraps sharply.

## Colour ramp from resting to fully activated.
const COLOR_RESTING := Color(0.55, 0.13, 0.16)
const COLOR_ACTIVE := Color(1.0, 0.24, 0.24)

## Rendered as line strips; Godot's line width is driver-dependent, so activation
## is shown through colour rather than thickness.
var _material: StandardMaterial3D


func _init() -> void:
	_material = StandardMaterial3D.new()
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.vertex_color_use_as_albedo = true


## One MeshInstance3D per muscle under `container`. Geometry is filled in by
## update(); at create time the meshes are empty.
func create(muscle_names: PackedStringArray, container: Node3D) -> Dictionary:
	var nodes := {}

	for muscle_name in muscle_names:
		var instance := MeshInstance3D.new()
		instance.name = muscle_name
		instance.mesh = ImmediateMesh.new()
		instance.material_override = _material
		container.add_child(instance)
		nodes[muscle_name] = instance

	return nodes


## Rebuild every muscle polyline. `paths` is {muscle_name: PackedVector3Array} in
## world space; `activations` is {muscle_name: float} in [0, 1] and may be empty.
func update(nodes: Dictionary, paths: Dictionary, activations: Dictionary = {}) -> void:
	for muscle_name in nodes:
		var instance: MeshInstance3D = nodes[muscle_name]
		var mesh: ImmediateMesh = instance.mesh
		mesh.clear_surfaces()

		var points: PackedVector3Array = paths.get(muscle_name, PackedVector3Array())
		if points.size() < 2:
			continue

		var activation: float = clampf(float(activations.get(muscle_name, 0.0)), 0.0, 1.0)
		var color := COLOR_RESTING.lerp(COLOR_ACTIVE, activation)

		mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		mesh.surface_set_color(color)
		for point in points:
			mesh.surface_add_vertex(point)
		mesh.surface_end()
