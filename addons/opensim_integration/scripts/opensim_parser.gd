extends RefCounted

# Class to parse OpenSim model files (.osim) into a Godot-friendly format

# Signal when parsing is completed
signal parsing_completed(model)
signal parsing_error(message)

# Additional path for geometry files
var additional_geometry_path: String = ""

# Set an additional path to search for geometry files
func set_additional_geometry_path(path: String) -> void:
	additional_geometry_path = path
	print("Set additional geometry path: " + path)

# Parse an OpenSim file and return a dictionary with the model data
func parse_osim_file(file_path: String) -> Dictionary:
	var model_data = {}
	
	# Check if file exists
	if not FileAccess.file_exists(file_path):
		push_error("OpenSim file does not exist: " + file_path)
		emit_signal("parsing_error", "File does not exist: " + file_path)
		return {}
	
	# Load XML file
	var parser = XMLParser.new()
	var error = parser.open(file_path)
	
	if error != OK:
		push_error("Error opening OpenSim file: " + file_path)
		emit_signal("parsing_error", "Error opening file: " + file_path)
		return {}
	
	# Extract the directory path for resolving relative VTP paths
	var model_dir = file_path.get_base_dir()
	
	# Basic model info
	model_data["name"] = file_path.get_file().get_basename()
	model_data["path"] = file_path
	model_data["model_dir"] = model_dir
	model_data["bones"] = []
	model_data["joints"] = []
	model_data["muscles"] = []
	
	# Parse the XML file
	var current_element = ""
	var in_bodies_list = false
	var in_joints_list = false
	var in_muscles_list = false
	var in_attached_geometry = false
	var current_body = {}
	var current_joint = {}
	var current_muscle = {}
	var current_mesh_file = ""
	
	while parser.read() == OK:
		match parser.get_node_type():
			XMLParser.NODE_ELEMENT:
				current_element = parser.get_node_name()
				
				# Handle bodies (bones)
				if current_element == "BodySet":
					in_bodies_list = true
				elif in_bodies_list and current_element == "objects":
					# Inside the body objects
					pass
				elif in_bodies_list and current_element == "Body":
					# Start of a new body definition
					current_body = {
						"name": parser.get_named_attribute_value_safe("name"),
						"mass": 0.0,
						"inertia": Vector3.ZERO,
						"com": Vector3.ZERO,
						"start_position": Vector3.ZERO,
						"end_position": Vector3.ONE * 0.1,  # Default small distance
						"mesh_files": []  # Array to store VTP file paths
					}
				elif in_bodies_list and current_element == "mass" and not current_body.is_empty():
					# We'll read the mass in the text node
					pass
				elif in_bodies_list and current_element == "inertia" and not current_body.is_empty():
					# We'll handle inertia components
					pass
				elif in_bodies_list and current_element == "mass_center" and not current_body.is_empty():
					# We'll read the center of mass in the text node
					pass
				elif in_bodies_list and current_element == "attached_geometry" and not current_body.is_empty():
					# Start of attached geometry section
					in_attached_geometry = true
				elif in_bodies_list and in_attached_geometry and current_element == "Mesh" and not current_body.is_empty():
					# Found a mesh definition
					# We'll process its mesh_file in the text node
					pass
				elif in_bodies_list and in_attached_geometry and current_element == "mesh_file" and not current_body.is_empty():
					# We'll read the mesh file path in the text node
					pass
				
				# Handle joints
				elif current_element == "JointSet":
					in_joints_list = true
				elif in_joints_list and current_element == "objects":
					# Inside the joint objects
					pass
				elif in_joints_list and (
					current_element == "PinJoint" or 
					current_element == "BallJoint" or
					current_element == "WeldJoint" or
					current_element == "UniversalJoint" or
					current_element == "PlanarJoint"):
					# Start of a new joint definition
					current_joint = {
						"name": parser.get_named_attribute_value_safe("name"),
						"type": current_element,
						"parent_body": "",
						"child_body": "",
						"position": Vector3.ZERO,
						"radius": 0.05
					}
				elif in_joints_list and current_element == "parent_body" and not current_joint.is_empty():
					# We'll read the parent body in the text node
					pass
				elif in_joints_list and current_element == "child_body" and not current_joint.is_empty():
					# We'll read the child body in the text node
					pass
				elif in_joints_list and current_element == "location" and not current_joint.is_empty():
					# We'll read the location in the text node
					pass
				
				# Handle muscles
				elif current_element == "ForceSet":
					# This contains muscles
					pass
				elif current_element == "Thelen2003Muscle" or current_element == "Millard2012EquilibriumMuscle":
					in_muscles_list = true
					# Start of a new muscle definition
					current_muscle = {
						"name": parser.get_named_attribute_value_safe("name"),
						"type": current_element,
						"max_force": 0.0,
						"optimal_fiber_length": 0.0,
						"path_points": []
					}
				elif in_muscles_list and current_element == "max_isometric_force" and not current_muscle.is_empty():
					# We'll read the max force in the text node
					pass
				elif in_muscles_list and current_element == "optimal_fiber_length" and not current_muscle.is_empty():
					# We'll read the optimal fiber length in the text node
					pass
				elif in_muscles_list and current_element == "GeometryPath" and not current_muscle.is_empty():
					# Muscle path
					pass
				elif in_muscles_list and current_element == "PathPoint" and not current_muscle.is_empty():
					# Add a path point to the current muscle
					current_muscle["path_points"].append(Vector3.ZERO)  # Placeholder, will fill in from child nodes
					
			XMLParser.NODE_TEXT:
				var text = parser.get_node_data().strip_edges()
				
				# Process body properties
				if in_bodies_list and current_element == "mass" and not current_body.is_empty():
					current_body["mass"] = float(text)
				elif in_bodies_list and current_element == "mass_center" and not current_body.is_empty():
					current_body["com"] = _parse_vector3(text)
					# For visualization, we'll set the start and end positions based on the center of mass
					# In a real implementation, you would get this from the joint connections
					current_body["start_position"] = current_body["com"] - Vector3(0, 0.1, 0)
					current_body["end_position"] = current_body["com"] + Vector3(0, 0.1, 0)
				elif in_bodies_list and in_attached_geometry and current_element == "mesh_file" and not current_body.is_empty():
					# Store the mesh file path
					var mesh_path = text
					var resolved_path = ""
					
					# Debug logging for mesh path
					#print("Found mesh_file tag for body '" + current_body["name"] + "': '" + mesh_path + "'")
					
					# Skip if mesh_path is empty
					if mesh_path.strip_edges().is_empty():
						#print("Empty mesh path for body: " + current_body["name"] + " - skipping")
						continue
					
					# Try to resolve the mesh file path
					resolved_path = _resolve_mesh_path(mesh_path, model_dir)
					
					if not resolved_path.is_empty():
						# Store the resolved mesh path
						current_body["mesh_files"].append(resolved_path)
						#print("Successfully resolved mesh path for body ", current_body["name"], ": ", resolved_path)
					else:
						push_warning("Could not resolve mesh file path for body '" + current_body["name"] + "': '" + mesh_path + "'")
						#print("Tried to resolve from model directory: " + model_dir)
				
				# Process joint properties
				elif in_joints_list and current_element == "parent_body" and not current_joint.is_empty():
					current_joint["parent_body"] = text
				elif in_joints_list and current_element == "child_body" and not current_joint.is_empty():
					current_joint["child_body"] = text
				elif in_joints_list and current_element == "location" and not current_joint.is_empty():
					# Parse location as Vector3
					current_joint["position"] = _parse_vector3(text)
				
				# Process muscle properties
				elif in_muscles_list and current_element == "max_isometric_force" and not current_muscle.is_empty():
					current_muscle["max_force"] = float(text)
				elif in_muscles_list and current_element == "optimal_fiber_length" and not current_muscle.is_empty():
					current_muscle["optimal_fiber_length"] = float(text)
				elif in_muscles_list and current_element == "location" and not current_muscle.is_empty():
					# This is for a path point
					var point_pos = _parse_vector3(text)
					if not current_muscle["path_points"].is_empty():
						# Update the last path point
						current_muscle["path_points"][current_muscle["path_points"].size() - 1] = point_pos
				
			XMLParser.NODE_ELEMENT_END:
				var end_element = parser.get_node_name()
				
				# End of bodies section
				if end_element == "BodySet":
					in_bodies_list = false
				elif end_element == "Body" and in_bodies_list:
					model_data["bones"].append(current_body.duplicate())
					current_body.clear()
				elif end_element == "attached_geometry" and in_bodies_list:
					in_attached_geometry = false
				
				# End of joints section
				elif end_element == "JointSet":
					in_joints_list = false
				elif (end_element == "PinJoint" or 
					end_element == "BallJoint" or
					end_element == "WeldJoint" or
					end_element == "UniversalJoint" or
					end_element == "PlanarJoint") and in_joints_list:
					model_data["joints"].append(current_joint.duplicate())
					current_joint.clear()
				
				# End of muscles
				elif (end_element == "Thelen2003Muscle" or end_element == "Millard2012EquilibriumMuscle"):
					in_muscles_list = false
					model_data["muscles"].append(current_muscle.duplicate())
					current_muscle.clear()
	
	# Process joint connections to update bone positions
	_process_joint_connections(model_data)
	
	emit_signal("parsing_completed", model_data)
	return model_data

# Helper function to parse a Vector3 from a string like "0.0 0.0 0.0"
func _parse_vector3(text: String) -> Vector3:
	var components = text.split_floats(" ")
	if components.size() >= 3:
		return Vector3(components[0], components[1], components[2])
	return Vector3.ZERO

# Process joint connections to update bone positions
func _process_joint_connections(model_data: Dictionary):
	# This is a simplified version
	# In a real implementation, you would use the joint hierarchy to position the bones properly
	
	# Create a map of body names to their indices
	var body_map = {}
	for i in range(model_data["bones"].size()):
		body_map[model_data["bones"][i]["name"]] = i
	
	# Update bone positions based on joints
	for joint in model_data["joints"]:
		var parent_name = joint["parent_body"]
		var child_name = joint["child_body"]
		
		if body_map.has(parent_name) and body_map.has(child_name):
			var parent_idx = body_map[parent_name]
			var child_idx = body_map[child_name]
			
			# Use the joint position as the connection point
			var joint_pos = joint["position"]
			
			# Update bone ends/starts
			model_data["bones"][parent_idx]["end_position"] = joint_pos
			model_data["bones"][child_idx]["start_position"] = joint_pos

# Helper function to resolve mesh file paths
func _resolve_mesh_path(mesh_path: String, model_dir: String) -> String:
	#print("Resolving mesh path: '" + mesh_path + "' from model dir: '" + model_dir + "'")

	# Check if it's an absolute path
	if mesh_path.begins_with("/") or mesh_path.contains(":/"):
		#print("  Checking absolute path: " + mesh_path)
		# It's an absolute path, check if it exists
		if FileAccess.file_exists(mesh_path):
			#print("  Found file at absolute path")
			return mesh_path
	else:
		# It's a relative path, try multiple resolution strategies
		var possible_paths = []
		
		# 1. Try directly relative to the model file
		possible_paths.append(model_dir.path_join(mesh_path))
		
		# 2. Try in a "Geometry" folder in the same directory as the model
		possible_paths.append(model_dir.path_join("Geometry").path_join(mesh_path))
		
		# 3. Try the filename directly in a "Geometry" folder
		var file_name = mesh_path.get_file()
		possible_paths.append(model_dir.path_join("Geometry").path_join(file_name))
		
		# 4. Try with lowercase "geometry" folder
		possible_paths.append(model_dir.path_join("geometry").path_join(mesh_path))
		possible_paths.append(model_dir.path_join("geometry").path_join(file_name))
		
		# 5. Try in the user-specified additional geometry path if set
		if not additional_geometry_path.is_empty():
			possible_paths.append(additional_geometry_path.path_join(mesh_path))
			possible_paths.append(additional_geometry_path.path_join(file_name))
		
		# Check each possible path
		#print("  Checking possible paths:")
		for path in possible_paths:
			#print("  - " + path)
			if FileAccess.file_exists(path):
				#print("  Found file at: " + path)
				return path
				
		# Special case for common extensions if no extension was specified
		if not mesh_path.get_extension():
			print("  No extension in mesh_path, trying common extensions:")
			for ext in ["vtp", "stl", "obj"]:
				for base_path in possible_paths:
					var path_with_ext = base_path + "." + ext
					print("  - " + path_with_ext)
					if FileAccess.file_exists(path_with_ext):
						print("  Found file with extension: " + path_with_ext)
						return path_with_ext
	
	# If we get here, we couldn't resolve the path
	print("  Could not resolve mesh path: '" + mesh_path + "'")
	return ""
