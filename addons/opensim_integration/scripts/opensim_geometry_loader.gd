extends RefCounted
class_name OpenSimGeometryLoader

# Class to load and attach geometry files to OpenSim body nodes
# Supports VTP (VTK PolyData), STL, and OBJ files

signal geometry_loaded(body_name, mesh_instance)
signal geometry_error(body_name, message)

# Simple load method for direct file loading
func load(file_path: String) -> MeshInstance3D:
	# Use the more robust MeshLoader implementation
	var mesh_loader = MeshLoader.new()
	var mesh = mesh_loader.load(file_path)
	
	if mesh:
		var mesh_instance = MeshInstance3D.new()
		mesh_instance.name = file_path.get_file().get_basename()
		mesh_instance.mesh = mesh
		
		# Apply default material
		var material = StandardMaterial3D.new()
		material.albedo_color = Color(0.7, 0.7, 0.9, 1.0)  # Light blue
		material.metallic = 0.1
		material.roughness = 0.7
		mesh_instance.material_override = material
		
		return mesh_instance
	
	return null

# Direct file loading without body context (legacy - now uses MeshLoader)
func _load_geometry_file_direct(file_path: String) -> Mesh:
	var mesh_loader = MeshLoader.new()
	return mesh_loader.load(file_path)

# Load and attach geometry for a body
func load_body_geometry(body: GodotOpenSimBody, body_node: Node3D, geometry_path: String) -> bool:
	var body_name = body.getName()
	print("Loading geometry for body: ", body_name)
	
	# Get attached geometry from the body
	# Note: This would require additional wrapper methods to access geometry
	# For now, we'll use a placeholder approach
	
	# Create geometry container
	var geometry_container = Node3D.new()
	geometry_container.name = "Geometry"
	body_node.add_child(geometry_container)
	
	# Try to find geometry files using common patterns
	var geometry_files = _find_geometry_files(body_name, geometry_path)
	
	if geometry_files.is_empty():
		print("  No geometry files found for body: ", body_name)
		_create_placeholder_geometry(body_name, geometry_container)
		return false
	
	var loaded_count = 0
	for file_path in geometry_files:
		if _load_geometry_file(file_path, geometry_container, body_name):
			loaded_count += 1
	
	if loaded_count == 0:
		print("  Failed to load any geometry files for body: ", body_name)
		_create_placeholder_geometry(body_name, geometry_container)
		return false
	
	print("  Successfully loaded ", loaded_count, " geometry files for body: ", body_name)
	return true

# Find geometry files for a body
func _find_geometry_files(body_name: String, geometry_path: String) -> Array:
	var files = []
	
	if geometry_path.is_empty():
		return files
	
	# Common geometry file patterns
	var extensions = ["vtp", "stl", "obj"]
	var name_patterns = [
		body_name,
		body_name.to_lower(),
		body_name.to_upper(),
		body_name.replace("_", ""),
		body_name.replace(" ", "_")
	]
	
	# Search for files
	for pattern in name_patterns:
		for ext in extensions:
			var file_path = geometry_path.path_join(pattern + "." + ext)
			if FileAccess.file_exists(file_path):
				files.append(file_path)
				print("  Found geometry file: ", file_path)
	
	return files

# Load a specific geometry file
func _load_geometry_file(file_path: String, parent_node: Node3D, body_name: String) -> bool:
	# Routed through MeshLoader like the rest of the addon. This used to call
	# private inline parsers here, whose STL and OBJ branches were "not fully
	# implemented" stubs that always failed.
	var mesh_loader = MeshLoader.new()
	var mesh: Mesh = mesh_loader.load(file_path)

	if not mesh:
		print("  Failed to load geometry file: ", file_path)
		return false
	
	# Create mesh instance
	var mesh_instance = MeshInstance3D.new()
	mesh_instance.name = file_path.get_file().get_basename()
	mesh_instance.mesh = mesh
	
	# Apply material
	var material = _create_body_material(body_name)
	mesh_instance.material_override = material
	
	# Add to parent
	parent_node.add_child(mesh_instance)
	
	emit_signal("geometry_loaded", body_name, mesh_instance)
	print("  Loaded geometry: ", file_path.get_file())
	return true

# Create material for a body
func _create_body_material(body_name: String) -> StandardMaterial3D:
	var material = StandardMaterial3D.new()
	
	# Color based on body name hash for consistency
	var hash = body_name.hash()
	var r = float((hash & 0xFF0000) >> 16) / 255.0
	var g = float((hash & 0x00FF00) >> 8) / 255.0
	var b = float(hash & 0x0000FF) / 255.0
	
	# Ensure colors are not too dark
	r = max(r, 0.3)
	g = max(g, 0.3)
	b = max(b, 0.3)
	
	material.albedo_color = Color(r, g, b, 1.0)
	material.metallic = 0.1
	material.roughness = 0.7
	
	return material

# Create placeholder geometry when no files are found
func _create_placeholder_geometry(body_name: String, parent_node: Node3D):
	var mesh_instance = MeshInstance3D.new()
	mesh_instance.name = "PlaceholderMesh"
	
	# Create a small box
	var box_mesh = BoxMesh.new()
	box_mesh.size = Vector3(0.05, 0.05, 0.05)
	mesh_instance.mesh = box_mesh
	
	# Apply material
	var material = _create_body_material(body_name)
	material.albedo_color = Color(0.5, 0.5, 0.5, 0.8)  # Gray for placeholder
	mesh_instance.material_override = material
	
	parent_node.add_child(mesh_instance)
	print("  Created placeholder geometry for: ", body_name) 
