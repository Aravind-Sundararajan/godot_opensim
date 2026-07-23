extends RefCounted
class_name OSimContactVisualizer

## Create/update pair for contact geometry (ContactSphere, ContactHalfSpace).
## Like wrap surfaces, the set is fixed per model, so meshes are built once at
## create() and update() only rewrites world transforms (contacts ride their
## parent bodies -- e.g. foot spheres).
##
## Data comes from ModelManager.compute_contact_geometry() -> Array of
##   { name, type, transform:Transform3D, radius }.
##
## Half-spaces (typically the floor) carry radius 0 and are drawn as a large
## translucent plane whose normal is the transform's local X axis, matching
## SimTK's half-space convention (the solid region is x < 0).

const SPHERE_COLOR := Color(0.95, 0.75, 0.2, 0.6)
const PLANE_COLOR := Color(0.6, 0.6, 0.65, 0.18)
const PLANE_SIZE := 2.0


func create(contact_data: Array, container: Node3D) -> Dictionary:
	var nodes := {}
	for entry in contact_data:
		var node := _make_contact(entry)
		if node == null:
			continue
		node.name = String(entry.get("name", "contact"))
		container.add_child(node)
		nodes[entry["name"]] = node
	return nodes


func update(nodes: Dictionary, contact_data: Array) -> void:
	for entry in contact_data:
		var node = nodes.get(entry.get("name"))
		if node != null:
			(node as Node3D).transform = entry["transform"]


func _make_contact(entry: Dictionary) -> Node3D:
	var root := Node3D.new()
	var mi := MeshInstance3D.new()

	# Dispatch on the concrete type, not on radius. A ContactMesh also reports
	# radius 0, so a radius test silently draws it as a ground plane.
	var type := String(entry.get("type", ""))
	var radius := float(entry.get("radius", 0.0))
	if type == "ContactSphere" or (type.is_empty() and radius > 0.0):
		var sph := SphereMesh.new()
		sph.radius = radius
		sph.height = radius * 2.0
		mi.mesh = sph
		mi.material_override = _material(SPHERE_COLOR)
	elif type == "ContactMesh":
		var mesh := _load_contact_mesh(String(entry.get("mesh_file", "")))
		if mesh == null:
			# Better to draw nothing than a plane that misrepresents the
			# geometry -- the caller still gets the entry in the outliner.
			push_warning("[contacts] could not load contact mesh '%s' for '%s'" % [
				entry.get("mesh_file", ""), entry.get("name", "?")])
			return null
		mi.mesh = mesh
		mi.material_override = _material(SPHERE_COLOR)
	else:
		# Half-space plane. Godot's PlaneMesh lies in XZ (normal +Y); rotate
		# +Y -> +X (about Z by -90 deg) so the normal matches the half-space.
		var plane := PlaneMesh.new()
		plane.size = Vector2(PLANE_SIZE, PLANE_SIZE)
		mi.mesh = plane
		mi.material_override = _material(PLANE_COLOR)
		mi.transform = Transform3D(Basis(Vector3.BACK, -PI / 2.0), Vector3.ZERO)

	root.add_child(mi)
	return root


## Resolve a ContactMesh's file the same way body geometry is resolved: the
## path as given, then relative to the model's Geometry folder. Reuses MeshLoader
## so .vtp/.stl/.obj all work and the mesh cache is shared.
func _load_contact_mesh(mesh_file: String) -> Mesh:
	if mesh_file.is_empty():
		return null

	var candidates: Array[String] = [mesh_file]
	var geometry_path := ModelManager.get_geometry_path()
	if not geometry_path.is_empty():
		candidates.append(geometry_path.path_join(mesh_file))
		candidates.append(geometry_path.path_join(mesh_file.get_file()))
	# OpenSim also resolves mesh files relative to the .osim itself, and contact
	# meshes in particular are often dropped next to the model rather than in a
	# Geometry/ folder.
	var model_dir := ModelManager.get_model_path().get_base_dir()
	if not model_dir.is_empty():
		candidates.append(model_dir.path_join(mesh_file))
		candidates.append(model_dir.path_join(mesh_file.get_file()))

	for path in candidates:
		if FileAccess.file_exists(path):
			return MeshLoader.new().load(path)
	return null


func _material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat
