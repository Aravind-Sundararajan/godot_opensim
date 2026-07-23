extends RefCounted
class_name OSimWrapVisualizer

## Create/update pair for muscle wrapping surfaces (WrapCylinder / WrapSphere /
## WrapEllipsoid). The surface set is fixed for a model, so meshes are built
## once at create() sized from each wrap's dimensions; update() only rewrites
## the world transforms (the surfaces ride their parent bodies).
##
## Data comes from ModelManager.compute_wrap_objects() -> Array of
##   { name, type, transform:Transform3D, radius, length, dimensions }.
##
## Surfaces are drawn translucent so the muscle paths that wrap over them stay
## visible.

const COLOR := Color(0.45, 0.6, 0.95, 0.35)


## Returns {name: Node3D}. Each node is a container holding the sized mesh with
## its axis-correction baked in; the node itself takes the world transform.
func create(wrap_data: Array, container: Node3D) -> Dictionary:
	var nodes := {}
	for entry in wrap_data:
		var node := _make_surface(entry)
		if node == null:
			continue
		node.name = String(entry.get("name", "wrap"))
		container.add_child(node)
		nodes[entry["name"]] = node
	return nodes


func update(nodes: Dictionary, wrap_data: Array) -> void:
	for entry in wrap_data:
		var node = nodes.get(entry.get("name"))
		if node != null:
			(node as Node3D).transform = entry["transform"]


func _make_surface(entry: Dictionary) -> Node3D:
	var type := String(entry.get("type", ""))
	var root := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.material_override = _material()

	match type:
		"WrapCylinder":
			var cyl := CylinderMesh.new()
			var r := float(entry.get("radius", 0.02))
			cyl.top_radius = r
			cyl.bottom_radius = r
			cyl.height = float(entry.get("length", 0.1))
			mi.mesh = cyl
			# OpenSim's cylinder axis is the frame's Z; Godot's CylinderMesh runs
			# along Y. Rotate +Y -> +Z (about X by +90 deg).
			mi.transform = Transform3D(Basis(Vector3.RIGHT, PI / 2.0), Vector3.ZERO)
		"WrapSphere":
			var sph := SphereMesh.new()
			var rs := float(entry.get("radius", 0.02))
			sph.radius = rs
			sph.height = rs * 2.0
			mi.mesh = sph
		"WrapEllipsoid":
			var ell := SphereMesh.new()
			ell.radius = 1.0
			ell.height = 2.0
			mi.mesh = ell
			var dims: Vector3 = entry.get("dimensions", Vector3.ONE)
			mi.scale = dims   # unit sphere -> ellipsoid via per-axis radii
		_:
			return null

	root.add_child(mi)
	return root


func _material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = COLOR
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED   # see the far wall through it
	return mat
