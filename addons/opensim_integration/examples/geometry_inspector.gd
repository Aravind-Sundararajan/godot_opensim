extends RefCounted
class_name GeometryInspector

# Class to inspect and list all geometry attached to bodies in an OpenSim model
# Demonstrates how to iterate through bodySet and get mesh files

signal geometry_found(body_name, geometry_index, mesh_file)
signal inspection_complete(total_bodies, total_geometry)

# Inspect all geometry in the model
func inspect_model_geometry(opensim_model: GodotOpenSimModel) -> Dictionary:
	if not opensim_model:
		push_error("OpenSim model is null")
		return {}
	
	print("Inspecting geometry in OpenSim model...")
	
	var geometry_info = {
		"bodies": {},
		"total_bodies": 0,
		"total_geometry": 0,
		"mesh_files": []
	}
	
	# Get the body set
	var body_set = opensim_model.getBodySet()
	var num_bodies = body_set.getSize()
	geometry_info.total_bodies = num_bodies
	
	print("Found ", num_bodies, " bodies in the model")
	
	# Iterate through each body
	for i in range(num_bodies):
		var body = body_set.get_by_index(i)
		var body_name = body.getName()
		
		print("\nInspecting body: ", body_name)
		
		# Get attached geometry count for this body
		var geometry_count = body.getAttachedGeometryCount()
		print("  Attached geometry count: ", geometry_count)
		
		var body_geometry_info = {
			"name": body_name,
			"geometry_count": geometry_count,
			"geometry_items": []
		}
		
		# Iterate through each attached geometry
		for j in range(geometry_count):
			var geometry = body.getAttachedGeometry(j)
			if geometry:
				# Get the mesh file for this geometry
				var mesh_file = geometry.getMeshFile()
				
				var geometry_item = {
					"index": j,
					"mesh_file": mesh_file,
					"has_mesh_file": not mesh_file.is_empty()
				}
				
				body_geometry_info.geometry_items.append(geometry_item)
				geometry_info.total_geometry += 1
				
				if not mesh_file.is_empty():
					geometry_info.mesh_files.append(mesh_file)
					print("    Geometry [", j, "]: ", mesh_file)
					emit_signal("geometry_found", body_name, j, mesh_file)
				else:
					print("    Geometry [", j, "]: No mesh file specified")
			else:
				print("    Geometry [", j, "]: Failed to get geometry object")
		
		geometry_info.bodies[body_name] = body_geometry_info
	
	print("\nGeometry inspection complete:")
	print("  Total bodies: ", geometry_info.total_bodies)
	print("  Total geometry items: ", geometry_info.total_geometry)
	print("  Unique mesh files: ", geometry_info.mesh_files.size())
	
	emit_signal("inspection_complete", geometry_info.total_bodies, geometry_info.total_geometry)
	
	return geometry_info

# Get all unique mesh files from the model
func get_all_mesh_files(opensim_model: GodotOpenSimModel) -> Array:
	var mesh_files = []
	
	if not opensim_model:
		return mesh_files
	
	var body_set = opensim_model.getBodySet()
	var num_bodies = body_set.getSize()
	
	for i in range(num_bodies):
		var body = body_set.get_by_index(i)
		var geometry_count = body.getAttachedGeometryCount()
		
		for j in range(geometry_count):
			var geometry = body.getAttachedGeometry(j)
			if geometry:
				var mesh_file = geometry.getMeshFile()
				if not mesh_file.is_empty() and mesh_file not in mesh_files:
					mesh_files.append(mesh_file)
	
	return mesh_files

# Get all unique mesh files with full resolved paths
func get_all_mesh_files_with_paths(opensim_model: GodotOpenSimModel, geometry_path: String) -> Array:
	var mesh_files = []
	
	if not opensim_model:
		return mesh_files
	
	var body_set = opensim_model.getBodySet()
	var num_bodies = body_set.getSize()
	
	for i in range(num_bodies):
		var body = body_set.get_by_index(i)
		var geometry_count = body.getAttachedGeometryCount()
		
		for j in range(geometry_count):
			var geometry = body.getAttachedGeometry(j)
			if geometry:
				var mesh_file = geometry.getMeshFile()
				if not mesh_file.is_empty():
					var full_path = _resolve_mesh_file_path(mesh_file, geometry_path)
					if not full_path.is_empty() and full_path not in mesh_files:
						mesh_files.append(full_path)
	
	return mesh_files

# Helper function to resolve mesh file paths (same as in model builder)
func _resolve_mesh_file_path(mesh_file: String, geometry_path: String) -> String:
	var possible_paths = []
	
	# Try absolute path first (in case mesh_file is already absolute)
	if FileAccess.file_exists(mesh_file):
		return mesh_file
	
	# Primary method: concatenate geometry_path with mesh_file
	if not geometry_path.is_empty():
		# Direct concatenation with geometry path
		var full_path = geometry_path.path_join(mesh_file)
		possible_paths.append(full_path)
		
		# Try with just the filename (in case mesh_file has subdirectories)
		possible_paths.append(geometry_path.path_join(mesh_file.get_file()))
		
		# Try removing any leading path separators from mesh_file
		var clean_mesh_file = mesh_file.strip_edges().lstrip("/").lstrip("\\")
		if clean_mesh_file != mesh_file:
			possible_paths.append(geometry_path.path_join(clean_mesh_file))
	
	# Fallback: try relative to current directory
	possible_paths.append(mesh_file)
	possible_paths.append(mesh_file.get_file())
	
	# Test each possible path
	for path in possible_paths:
		if FileAccess.file_exists(path):
			return path
	
	# Return empty string if no valid path found
	return ""

# Get geometry info for a specific body
func get_body_geometry_info(opensim_model: GodotOpenSimModel, body_name: String) -> Dictionary:
	if not opensim_model:
		return {}
	
	var body_set = opensim_model.getBodySet()
	var num_bodies = body_set.getSize()
	
	# Find the body by name
	for i in range(num_bodies):
		var body = body_set.get_by_index(i)
		if body.getName() == body_name:
			var geometry_count = body.getAttachedGeometryCount()
			var geometry_info = {
				"body_name": body_name,
				"geometry_count": geometry_count,
				"mesh_files": []
			}
			
			for j in range(geometry_count):
				var geometry = body.getAttachedGeometry(j)
				if geometry:
					var mesh_file = geometry.getMeshFile()
					geometry_info.mesh_files.append(mesh_file)
			
			return geometry_info
	
	return {}

# Print detailed geometry report
func print_geometry_report(opensim_model: GodotOpenSimModel):
	print("OPENSIM MODEL GEOMETRY REPORT")
	
	var geometry_info = inspect_model_geometry(opensim_model)
	
	print("\nDETAILED BREAKDOWN:")
	
	for body_name in geometry_info.bodies.keys():
		var body_info = geometry_info.bodies[body_name]
		print("\nBody: ", body_name)
		print("  Geometry count: ", body_info.geometry_count)
		
		if body_info.geometry_count > 0:
			for item in body_info.geometry_items:
				if item.has_mesh_file:
					print("    [", item.index, "] ", item.mesh_file)
				else:
					print("    [", item.index, "] <no mesh file>")
		else:
			print("    <no attached geometry>")
	
	print("\nUNIQUE MESH FILES:")
	for mesh_file in geometry_info.mesh_files:
		print("  - ", mesh_file)
	
	print("\nSUMMARY:")
	print("Total bodies: ", geometry_info.total_bodies)
	print("Total geometry items: ", geometry_info.total_geometry)
