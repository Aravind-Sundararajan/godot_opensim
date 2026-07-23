extends RefCounted
class_name OSimFrameVisualizer

## Create/update pair for coordinate frames: joint parent/child frames and body
## origins. Each is drawn as a small RGB axis triad (X red, Y green, Z blue) at
## the frame's ground transform, plus a centre dot whose colour encodes the kind
## (parent / child / origin) so the three can be told apart at a glance.
##
## Like joints, these are pure transforms -- update() just writes them, no
## geometry rebuild -- so the category is cheap to keep visible.

const AXIS_LEN := 0.05
const AXIS_RADIUS := 0.0035
const DOT_RADIUS := 0.006

## Centre-dot colour per frame kind. The kind is the parenthesised suffix that
## ModelManager puts on each frame id ("<joint> (parent)" etc.).
const KIND_COLORS := {
	"parent": Color(1.0, 0.6, 0.1),   # orange
	"child": Color(0.2, 0.7, 1.0),    # cyan
	"origin": Color(0.9, 0.9, 0.9),   # white
}

const AXIS_X := Color(0.9, 0.2, 0.2)
const AXIS_Y := Color(0.2, 0.8, 0.2)
const AXIS_Z := Color(0.3, 0.4, 1.0)


## One axis triad per frame id under `container`. Returns {frame_id: Node3D}.
func create(frame_ids: PackedStringArray, container: Node3D) -> Dictionary:
	var nodes := {}
	for frame_id in frame_ids:
		var triad := _make_triad(frame_id)
		container.add_child(triad)
		nodes[frame_id] = triad
	return nodes


## `transforms` is {frame_id: Transform3D} in ground coordinates.
func update(nodes: Dictionary, transforms: Dictionary) -> void:
	for frame_id in nodes:
		var xf = transforms.get(frame_id)
		if xf != null:
			(nodes[frame_id] as Node3D).transform = xf


func _make_triad(frame_id: String) -> Node3D:
	var root := Node3D.new()
	root.name = frame_id

	_add_axis(root, Vector3.RIGHT, AXIS_X)
	_add_axis(root, Vector3.UP, AXIS_Y)
	_add_axis(root, Vector3.BACK, AXIS_Z)

	var dot := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = DOT_RADIUS
	sphere.height = DOT_RADIUS * 2.0
	dot.mesh = sphere
	dot.material_override = _unshaded(_kind_color(frame_id))
	root.add_child(dot)

	return root


## A thin cylinder from the origin out along `dir`, coloured `color`. The
## CylinderMesh runs along +Y by default, so it is rotated onto `dir` and
## shifted so one end sits at the origin.
func _add_axis(root: Node3D, dir: Vector3, color: Color) -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius = AXIS_RADIUS
	mesh.bottom_radius = AXIS_RADIUS
	mesh.height = AXIS_LEN

	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _unshaded(color)

	var t := Transform3D()
	var angle := Vector3.UP.angle_to(dir)
	if angle > 1e-5:
		var axis := Vector3.UP.cross(dir)
		if axis.length() < 1e-6:      # dir is -Y; any perpendicular axis works
			axis = Vector3.RIGHT
		t.basis = Basis(axis.normalized(), angle)
	t.origin = dir * (AXIS_LEN * 0.5)
	mi.transform = t

	root.add_child(mi)


func _kind_color(frame_id: String) -> Color:
	for kind in KIND_COLORS:
		if frame_id.ends_with("(%s)" % kind):
			return KIND_COLORS[kind]
	return Color.WHITE


func _unshaded(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return mat
