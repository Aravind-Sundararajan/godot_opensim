extends RefCounted
class_name OSimBodyVisualizer

## Create/update pair for body geometry.
##
## Bodies are laid out FLAT -- every body node is a direct child of the Bodies
## container and carries its world (ground) transform. This matches how
## osim_render drives VTK actors: OpenSim's forward kinematics already gives us
## each body's pose in ground, so re-deriving a parent/child hierarchy only adds
## a chance to get it wrong. It also means a frame update is one assignment per
## body, and a baked frame is just {body_name: Transform3D}.
##
## Geometry meshes are children of the body node, positioned once relative to
## the body frame, so they follow for free.

const PLACEHOLDER_SIZE := Vector3(0.02, 0.02, 0.02)
const BUNDLED_GEOMETRY_RES := "res://addons/opensim_integration/models/Arm26/Geometry"

var _mesh_cache: Dictionary = {}


## Build one Node3D per body under `container`. Returns {body_name: Node3D}.
func create(model: GodotOpenSimModel, state: GodotSimTKState, container: Node3D,
		geometry_path: String) -> Dictionary:
	var nodes := {}
	var body_set := model.getBodySet()

	for i in range(body_set.getSize()):
		var body := body_set.get_by_index(i)
		if body == null:
			continue

		var body_name := body.getName()
		var body_node := Node3D.new()
		body_node.name = body_name
		container.add_child(body_node)

		var geometry_root := Node3D.new()
		geometry_root.name = "Geometry"
		body_node.add_child(geometry_root)

		_attach_geometry(body, state, geometry_root, geometry_path)

		nodes[body_name] = body_node

	return nodes


## Per-frame update. `transforms` is {body_name: Transform3D} in ground coords --
## from live FK, a baked resource, or a server. The visualizer neither knows nor
## cares which.
func update(nodes: Dictionary, transforms: Dictionary) -> void:
	for body_name in nodes:
		var xf = transforms.get(body_name)
		if xf != null:
			(nodes[body_name] as Node3D).transform = xf


func _attach_geometry(body: GodotOpenSimBody, state: GodotSimTKState,
		geometry_root: Node3D, geometry_path: String) -> void:
	var count := body.getAttachedGeometryCount()
	if count == 0:
		return

	var body_inverse := body.getTransformInGround(state).affine_inverse()

	for i in range(count):
		var geometry := body.getAttachedGeometry(i)
		if geometry == null:
			continue

		var mesh_file := geometry.getMeshFile()
		if mesh_file.is_empty():
			continue

		var resolved := _resolve_mesh_path(mesh_file, geometry_path)
		var instance_name := "%s_geom_%d" % [body.getName(), i]

		var mesh_instance: MeshInstance3D
		if resolved.is_empty():
			mesh_instance = _make_placeholder(instance_name)
		else:
			mesh_instance = _load_mesh(resolved, instance_name)
			if mesh_instance == null:
				mesh_instance = _make_placeholder(instance_name)

		# Position the mesh relative to the body frame, so it rides along when
		# the body node's world transform is updated.
		var geometry_frame := geometry.getFrame()
		if geometry_frame != null:
			mesh_instance.transform = body_inverse * geometry_frame.getTransformInGround(state)
		else:
			mesh_instance.transform = Transform3D.IDENTITY

		geometry_root.add_child(mesh_instance)


func _load_mesh(path: String, instance_name: String) -> MeshInstance3D:
	var mesh: Mesh = _mesh_cache.get(path)
	if mesh == null:
		var loader := MeshLoader.new()
		mesh = loader.load(path)
		if mesh == null:
			return null
		_mesh_cache[path] = mesh

	var instance := MeshInstance3D.new()
	instance.name = instance_name
	instance.mesh = mesh

	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.85, 0.82, 0.78)
	material.metallic = 0.05
	material.roughness = 0.75
	instance.material_override = material
	return instance


func _make_placeholder(instance_name: String) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.name = instance_name + "_placeholder"
	var box := BoxMesh.new()
	box.size = PLACEHOLDER_SIZE
	instance.mesh = box

	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.8, 0.4, 0.4, 0.8)
	instance.material_override = material
	return instance


## Try the model's own geometry folder first, then any user-added search paths
## in order (ModelManager.get_geometry_search_paths), so a shared Geometry
## library can stand in for meshes a model names but does not ship.
func _resolve_mesh_path(mesh_file: String, geometry_path: String) -> String:
	if FileAccess.file_exists(mesh_file):
		return mesh_file

	var roots := PackedStringArray()
	if not geometry_path.is_empty():
		roots.append(geometry_path)
	for extra in ModelManager.get_geometry_search_paths():
		if not extra in roots:
			roots.append(extra)
	var bundled_dir := ProjectSettings.globalize_path(BUNDLED_GEOMETRY_RES)
	if not bundled_dir.is_empty() and not bundled_dir in roots:
		roots.append(bundled_dir)

	var candidates: Array[String] = []
	for root in roots:
		candidates.append(root.path_join(mesh_file))
		candidates.append(root.path_join(mesh_file.get_file()))
	candidates.append(mesh_file.get_file())

	for path in candidates:
		if FileAccess.file_exists(path):
			return path
	return ""
