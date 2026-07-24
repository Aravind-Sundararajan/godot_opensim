extends RefCounted
class_name OSimForceVisualizer

## Draws forces as arrows rooted at their application point, pointing along the
## force and scaled by magnitude -- the same convention osim_render uses for
## ground reactions and contact forces.
##
## Data comes from ModelManager.compute_forces() -> Array of
##   { name, point:Vector3, vector:Vector3, magnitude:float } in ground.
##
## The number of active forces varies every frame (contacts make and break), so
## all arrows share one MultiMesh whose instance count is resized as needed --
## no per-arrow node churn.

## Arrow length is proportional to force measured in body weights: a force of
## one body weight draws at REF_LENGTH, two at 2*REF_LENGTH, and so on. Scaling
## by body weight (not a fixed newtons factor) keeps the mapping meaningful
## across models and unit systems -- gait ground reactions are ~1-2 body
## weights, so they land in a readable range automatically. The cap is a soft
## safety against numerical blow-ups; realistic forces never reach it.
const REF_LENGTH := 0.25
const MIN_LEN := 0.02
const MAX_LEN := 2.0

const COLOR := Color(0.1, 0.85, 0.3)   # green, GRF convention
const SHAFT_RADIUS := 0.006
const HEAD_RADIUS := 0.018
const HEAD_FRACTION := 0.3             # head as a fraction of unit arrow length

## Reference force (N) that maps to REF_LENGTH -- the model's body weight, set
## at build. Falls back to ~1 human body weight until then.
var _reference_force := 800.0

var _arrow_mesh: ArrayMesh
var _material: StandardMaterial3D


## Set the force that draws at REF_LENGTH (the model's body weight). Ignored if
## non-positive so the fallback stays sane for massless/unrealized models.
func set_reference_force(newtons: float) -> void:
	if newtons > 1.0:
		_reference_force = newtons


## Recolour this visualizer's arrows. Ground reactions are drawn by a second
## instance of this class, and measured data wants to be tellable apart from
## forces the model computed for itself.
func set_color(color: Color) -> void:
	_material.albedo_color = color


func _init() -> void:
	_arrow_mesh = _build_arrow()
	_material = StandardMaterial3D.new()
	_material.albedo_color = COLOR
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED


## One MultiMeshInstance3D holding all arrows. `_unused` keeps the create()
## signature uniform with the other visualizers.
func create(_unused, container: Node3D) -> Dictionary:
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Forces"
	mmi.material_override = _material

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _arrow_mesh
	mm.instance_count = 0
	mmi.multimesh = mm

	container.add_child(mmi)
	return {"_arrows": mmi}


func update(nodes: Dictionary, forces: Array) -> void:
	var mmi = nodes.get("_arrows")
	if mmi == null:
		return
	var mm: MultiMesh = mmi.multimesh

	if mm.instance_count != forces.size():
		mm.instance_count = forces.size()
	for i in range(forces.size()):
		var f: Dictionary = forces[i]
		var mag := float(f.get("magnitude", 0.0))
		var length: float = clampf(REF_LENGTH * mag / _reference_force, MIN_LEN, MAX_LEN)
		mm.set_instance_transform(i, _arrow_transform(f["point"], f["vector"], length))


## Place a unit (+Y, length 1) arrow at `point`, pointed along `direction`, and
## stretched to `length` along its own axis (constant thickness).
func _arrow_transform(point: Vector3, direction: Vector3, length: float) -> Transform3D:
	var dir := (direction as Vector3).normalized()
	var rot := Basis()
	var angle := Vector3.UP.angle_to(dir)
	if angle > 1e-5:
		var axis := Vector3.UP.cross(dir)
		if axis.length() < 1e-6:
			axis = Vector3.RIGHT
		rot = Basis(axis.normalized(), angle)
	var scale := Basis.from_scale(Vector3(1.0, length, 1.0))
	return Transform3D(rot * scale, point)


## A unit arrow (shaft + cone head) pointing +Y, total length 1.
func _build_arrow() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var shaft_len := 1.0 - HEAD_FRACTION
	var shaft := CylinderMesh.new()
	shaft.top_radius = SHAFT_RADIUS
	shaft.bottom_radius = SHAFT_RADIUS
	shaft.height = shaft_len
	st.append_from(shaft, 0, Transform3D(Basis(), Vector3(0, shaft_len * 0.5, 0)))

	var head := CylinderMesh.new()
	head.top_radius = 0.0
	head.bottom_radius = HEAD_RADIUS
	head.height = HEAD_FRACTION
	st.append_from(head, 0, Transform3D(Basis(), Vector3(0, shaft_len + HEAD_FRACTION * 0.5, 0)))

	return st.commit()
