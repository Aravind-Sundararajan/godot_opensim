extends RefCounted
class_name OpenSimModelBuilder

# Class to build a hierarchical Godot representation of an OpenSim model
# Uses the C++ OpenSim wrappers to get proper frame transforms and body hierarchy

signal model_built(root_node)
signal build_error(message)

# Geometry loader instance
var geometry_loader: OpenSimGeometryLoader

# Build a Godot scene tree from an OpenSim model
func build_model_hierarchy(opensim_model: GodotOpenSimModel, geometry_path: String = "", model_file_path: String = "") -> Node3D:
	if not opensim_model:
		push_error("OpenSim model is null")
		emit_signal("build_error", "OpenSim model is null")
		return null
	
	print("Building model hierarchy from OpenSim model...")
	
	# Auto-detect geometry path if not provided
	var resolved_geometry_path = _resolve_geometry_path(model_file_path, geometry_path)
	print("Using geometry path: ", resolved_geometry_path)
	
	# Initialize geometry loader
	if not geometry_loader:
		geometry_loader = OpenSimGeometryLoader.new()
	
	# Initialize the system to get proper state
	var state = opensim_model.initSystem()
	if not state:
		push_error("Failed to initialize OpenSim model system")
		emit_signal("build_error", "Failed to initialize model system")
		return null
	
	# Create root node for the model
	var model_root = Node3D.new()
	model_root.name = opensim_model.getName()
	
	# Build body hierarchy
	var body_nodes = _build_body_hierarchy(opensim_model, state, model_root, resolved_geometry_path)
	
	# Build joint visualizations
	_build_joint_visualizations(opensim_model, state, model_root, body_nodes)
	
	# Build muscle visualizations
	_build_muscle_visualizations(opensim_model, state, model_root, body_nodes)
	
	print("Model hierarchy built successfully with ", body_nodes.size(), " bodies")
	emit_signal("model_built", model_root)
	return model_root

# Build the body hierarchy with proper frame transforms
func _build_body_hierarchy(opensim_model: GodotOpenSimModel, state: GodotSimTKState, model_root: Node3D, geometry_path: String) -> Dictionary:
	var body_nodes = {}
	var body_set = opensim_model.getBodySet()
	var num_bodies = body_set.getSize()
	
	print("Building hierarchy for ", num_bodies, " bodies...")
	
	# Store ground transforms for later hierarchy building
	var ground_transforms = {}
	
	# First pass: create all body nodes and store their ground transforms
	for i in range(num_bodies):
		var body = body_set.get_by_index(i)
		var body_name = body.getName()
		
		# Create body node
		var body_node = Node3D.new()
		body_node.name = body_name
		
		# Get body frame transform in ground and store it
		# Body now has Frame methods directly available
		var transform_in_ground = body.getTransformInGround(state)
		ground_transforms[body_name] = transform_in_ground
		
		print("Body '", body_name, "' body frame at: ", transform_in_ground.origin)
		
		# Don't set transform yet - we'll do this after building hierarchy
		
		# Store body node
		body_nodes[body_name] = body_node
		
		# Load and attach geometry (this will position geometry relative to body frame)
		_attach_body_geometry(body, body_node, geometry_path, state)
		
		# Add a small debug marker to show body frame location
		_add_body_frame_marker(body_node, body_name)
	
	# Second pass: build hierarchy based on joint connections and set proper transforms
	_build_joint_hierarchy(opensim_model, body_nodes, model_root, ground_transforms, state)
	
	return body_nodes

# Build the joint-based hierarchy
func _build_joint_hierarchy(opensim_model: GodotOpenSimModel, body_nodes: Dictionary, model_root: Node3D, ground_transforms: Dictionary, state: GodotSimTKState):
	var joint_set = opensim_model.getJointSet()
	var num_joints = joint_set.getSize()
	var ground_children = []
	
	print("Processing ", num_joints, " joints for hierarchy...")
	
	# Build parent-child relationships
	for i in range(num_joints):
		var joint = joint_set.get_by_index(i)
		var joint_name = joint.getName()
		
		# Get parent and child bodies
		var parent_frame = joint.getParentFrame()
		var child_frame = joint.getChildFrame()
		
		if parent_frame and child_frame:
			var parent_name = parent_frame.getName()
			var child_name = child_frame.getName()
			
			print("Joint '", joint_name, "' connects '", parent_name, "' -> '", child_name, "'")
			
			# Check if parent is ground
			if parent_name == "ground" or parent_name == "Ground":
				# Child body should be attached to model root
				if body_nodes.has(child_name):
					ground_children.append(child_name)
			else:
				# Child body should be attached to parent body
				if body_nodes.has(parent_name) and body_nodes.has(child_name):
					var parent_node = body_nodes[parent_name]
					var child_node = body_nodes[child_name]
					
					# Remove child from its current parent (if any)
					if child_node.get_parent():
						child_node.get_parent().remove_child(child_node)
					
					# Add child to parent
					parent_node.add_child(child_node)
					print("  Attached '", child_name, "' as child of '", parent_name, "'")
	
	# Attach ground children to model root and set their transforms
	for child_name in ground_children:
		if body_nodes.has(child_name):
			var child_node = body_nodes[child_name]
			model_root.add_child(child_node)
			
			# Set transform for ground-attached bodies
			if ground_transforms.has(child_name):
				child_node.transform = ground_transforms[child_name]
				print("  Attached '", child_name, "' to model root with transform: ", ground_transforms[child_name].origin)
			else:
				print("  Attached '", child_name, "' to model root (no transform data)")
	
	# Attach any remaining unparented bodies to root
	for body_name in body_nodes.keys():
		var body_node = body_nodes[body_name]
		if not body_node.get_parent():
			model_root.add_child(body_node)
			
			# Set transform for orphaned bodies
			if ground_transforms.has(body_name):
				body_node.transform = ground_transforms[body_name]
				print("  Attached orphaned body '", body_name, "' to model root with transform: ", ground_transforms[body_name].origin)
			else:
				print("  Attached orphaned body '", body_name, "' to model root (no transform data)")
	
	# Now set relative transforms for child bodies
	_set_relative_transforms(opensim_model, body_nodes, ground_transforms, state)

# Set relative transforms for child bodies based on joint relationships
func _set_relative_transforms(opensim_model: GodotOpenSimModel, body_nodes: Dictionary, ground_transforms: Dictionary, state: GodotSimTKState):
	var joint_set = opensim_model.getJointSet()
	var num_joints = joint_set.getSize()
	
	print("Setting relative transforms for child bodies...")
	
	for i in range(num_joints):
		var joint = joint_set.get_by_index(i)
		var parent_frame = joint.getParentFrame()
		var child_frame = joint.getChildFrame()
		
		if parent_frame and child_frame:
			var parent_name = parent_frame.getName()
			var child_name = child_frame.getName()
			
			# Skip ground connections (already handled)
			if parent_name == "ground" or parent_name == "Ground":
				continue
			
			if body_nodes.has(parent_name) and body_nodes.has(child_name):
				var parent_node = body_nodes[parent_name]
				var child_node = body_nodes[child_name]
				
				# Only set transform if child is actually parented to this parent
				if child_node.get_parent() == parent_node:
					# Use the joint frames to get proper relative positioning
					var parent_frame_transform = parent_frame.getTransformInGround(state)
					var child_frame_transform = child_frame.getTransformInGround(state)
					
					# Get the parent body's ground transform
					if ground_transforms.has(parent_name):
						var parent_body_transform = ground_transforms[parent_name]
						
						# Calculate the transform from parent body to child body via the joint
						# This accounts for the joint frame offsets
						var parent_body_inverse = parent_body_transform.affine_inverse()
						var child_relative_transform = parent_body_inverse * child_frame_transform
						
						child_node.transform = child_relative_transform
						print("  Set relative transform for '", child_name, "' relative to '", parent_name, "': ", child_relative_transform.origin)
					else:
						print("  Warning: Missing parent transform data for '", parent_name, "'")

# Attach geometry meshes to a body node
func _attach_body_geometry(body: GodotOpenSimBody, body_node: Node3D, geometry_path: String, state: GodotSimTKState):
	var body_name = body.getName()
	print("Attaching geometry for body: ", body_name)
	
	# Create geometry container
	var geometry_container = Node3D.new()
	geometry_container.name = "Geometry"
	body_node.add_child(geometry_container)
	
	# Get attached geometry count for this body
	var geometry_count = body.getAttachedGeometryCount()
	print("  Found ", geometry_count, " attached geometry items")
	
	if geometry_count == 0:
		print("  No attached geometry for body: ", body_name)
		return
	
	# Iterate through each attached geometry
	for i in range(geometry_count):
		var geometry = body.getAttachedGeometry(i)
		if geometry:
			# Get the mesh file for this geometry
			var mesh_file = geometry.getMeshFile()
			
			if not mesh_file.is_empty():
				print("    Geometry [", i, "]: ", mesh_file)
				
				# Try to load the mesh file
				var full_mesh_path = _resolve_mesh_file_path(mesh_file, geometry_path)
				if not full_mesh_path.is_empty():
					var mesh_instance = _load_mesh_file(full_mesh_path, body_name + "_geom_" + str(i))
					if mesh_instance:
						# Position the geometry according to its frame within the body
						_position_geometry_in_body(geometry, mesh_instance, body, state)
						
						geometry_container.add_child(mesh_instance)
						print("      Loaded mesh: ", full_mesh_path)
					else:
						print("      Failed to load mesh: ", full_mesh_path)
						_create_placeholder_geometry(geometry_container, body_name + "_geom_" + str(i))
				else:
					print("      Mesh file not found: ", mesh_file)
					_create_placeholder_geometry(geometry_container, body_name + "_geom_" + str(i))
			else:
				print("    Geometry [", i, "]: No mesh file specified")
				_create_placeholder_geometry(geometry_container, body_name + "_geom_" + str(i))
		else:
			print("    Geometry [", i, "]: Failed to get geometry object")
	
	print("  Completed geometry attachment for body: ", body_name)

# Position geometry according to its frame within the body
func _position_geometry_in_body(geometry: GodotOpenSimGeometry, mesh_instance: MeshInstance3D, body: GodotOpenSimBody, state: GodotSimTKState):
	# Get the geometry's frame using the new getFrame() method
	var geometry_frame = geometry.getFrame()
	
	if geometry_frame:
		# Get transforms in ground coordinates
		var geometry_transform_ground = geometry_frame.getTransformInGround(state)
		var body_transform_ground = body.getTransformInGround(state)  # Use Frame method directly on body
		
		# Calculate geometry transform relative to body frame
		var body_inverse = body_transform_ground.affine_inverse()
		var geometry_relative_transform = body_inverse * geometry_transform_ground
		
		mesh_instance.transform = geometry_relative_transform
		print("      Positioned geometry relative to body frame: ", geometry_relative_transform.origin)
	else:
		# No geometry frame - position at body origin
		mesh_instance.transform = Transform3D.IDENTITY
		print("      Positioned geometry at body origin (no geometry frame)")
	
	# Apply any scale factors if available
	var scale_factors = Vector3(1, 1, 1)
	# Note: The geometry wrapper has scale_factors methods, but they take an index
	# For now, we'll use default scaling
	mesh_instance.scale = scale_factors

# Build joint visualizations
func _build_joint_visualizations(opensim_model: GodotOpenSimModel, state: GodotSimTKState, model_root: Node3D, body_nodes: Dictionary):
	var joint_set = opensim_model.getJointSet()
	var num_joints = joint_set.getSize()
	
	var joints_container = Node3D.new()
	joints_container.name = "Joints"
	model_root.add_child(joints_container)
	
	print("Creating visualizations for ", num_joints, " joints...")
	
	for i in range(num_joints):
		var joint = joint_set.get_by_index(i)
		var joint_name = joint.getName()
		
		# Create joint visualization
		var joint_node = Node3D.new()
		joint_node.name = joint_name
		
		# Get joint frame transform
		var parent_frame = joint.getParentFrame()
		if parent_frame:
			var joint_transform = parent_frame.getTransformInGround(state)
			joint_node.transform = joint_transform
		
		# Create visual representation of joint
		var joint_mesh = MeshInstance3D.new()
		joint_mesh.name = "JointMesh"
		var sphere_mesh = SphereMesh.new()
		sphere_mesh.radius = 0.02
		sphere_mesh.height = 0.04
		joint_mesh.mesh = sphere_mesh
		
		# Joint material
		var joint_material = StandardMaterial3D.new()
		joint_material.albedo_color = Color(1.0, 0.2, 0.2)  # Red for joints
		joint_mesh.material_override = joint_material
		
		joint_node.add_child(joint_mesh)
		joints_container.add_child(joint_node)
		
		print("  Created joint visualization: ", joint_name)

# Build muscle visualizations
func _build_muscle_visualizations(opensim_model: GodotOpenSimModel, state: GodotSimTKState, model_root: Node3D, body_nodes: Dictionary):
	var force_set = opensim_model.getForceSet()
	var num_forces = force_set.getSize()
	
	var muscles_container = Node3D.new()
	muscles_container.name = "Muscles"
	model_root.add_child(muscles_container)
	
	print("Processing ", num_forces, " forces (looking for muscles)...")
	
	# Note: In a full implementation, you would:
	# 1. Filter forces to find muscles
	# 2. Get muscle path points
	# 3. Create line/tube visualizations along muscle paths
	# 4. Color muscles based on activation/force
	
	# For now, just create a placeholder
	var placeholder = Node3D.new()
	placeholder.name = "MusclePathsPlaceholder"
	muscles_container.add_child(placeholder)
	
	print("  Muscle visualization placeholder created")

# Helper function to resolve mesh file paths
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
			print("      Resolved mesh path: ", path)
			return path
	
	# Debug: print all attempted paths
	print("      Failed to find mesh file. Attempted paths:")
	for path in possible_paths:
		print("        - ", path)
	
	return ""

# Auto-detect geometry path based on model file location
func _resolve_geometry_path(model_file_path: String, provided_geometry_path: String) -> String:
	# If a geometry path was explicitly provided, use it
	if not provided_geometry_path.is_empty():
		if DirAccess.dir_exists_absolute(provided_geometry_path):
			return provided_geometry_path
		else:
			print("Warning: Provided geometry path does not exist: ", provided_geometry_path)
	
	# Check if model file path was provided
	if model_file_path.is_empty():
		print("Warning: No model file path provided for auto-detection")
		return provided_geometry_path  # Return original path even if empty
	
	print("Model file path: ", model_file_path)
	
	# Get the directory containing the model file
	var model_dir = model_file_path.get_base_dir()
	if model_dir.is_empty():
		print("Warning: Could not determine model directory")
		return provided_geometry_path
	
	# Look for Geometry folder in the same directory as the model
	var possible_geometry_paths = [
		model_dir.path_join("Geometry"),
		model_dir.path_join("geometry"),
		model_dir.path_join("GEOMETRY")
	]
	
	for geometry_path in possible_geometry_paths:
		if DirAccess.dir_exists_absolute(geometry_path):
			print("Found geometry directory: ", geometry_path)
			return geometry_path
	
	print("No geometry directory found in model directory: ", model_dir)
	print("Searched for: ", possible_geometry_paths)
	
	# Return the provided path (even if empty) as fallback
	return provided_geometry_path

# Load a mesh file and create a MeshInstance3D
func _load_mesh_file(file_path: String, instance_name: String) -> MeshInstance3D:
	# Use the more robust MeshLoader implementation
	var mesh_loader = MeshLoader.new()
	var mesh = mesh_loader.load(file_path)
	
	if mesh:
		var mesh_instance = MeshInstance3D.new()
		mesh_instance.name = instance_name
		mesh_instance.mesh = mesh
		
		# Apply default material
		var material = StandardMaterial3D.new()
		material.albedo_color = Color(0.7, 0.7, 0.9, 1.0)  # Light blue
		material.metallic = 0.1
		material.roughness = 0.7
		mesh_instance.material_override = material
		
		return mesh_instance
	
	return null

# Create placeholder geometry when mesh loading fails
func _create_placeholder_geometry(parent: Node3D, instance_name: String):
	var mesh_instance = MeshInstance3D.new()
	mesh_instance.name = instance_name + "_placeholder"
	
	# Create a small box
	var box_mesh = BoxMesh.new()
	box_mesh.size = Vector3(0.02, 0.02, 0.02)
	mesh_instance.mesh = box_mesh
	
	# Apply material
	var material = StandardMaterial3D.new()
	material.albedo_color = Color(0.8, 0.4, 0.4, 0.8)  # Light red for placeholder
	mesh_instance.material_override = material
	
	parent.add_child(mesh_instance)

# Add a small debug marker to show body frame location
func _add_body_frame_marker(body_node: Node3D, body_name: String):
	var marker = MeshInstance3D.new()
	marker.name = "BodyFrameMarker"
	
	# Create a small cube to mark the body frame
	var cube_mesh = BoxMesh.new()
	cube_mesh.size = Vector3(0.005, 0.005, 0.005)
	marker.mesh = cube_mesh
	
	# Blue material for body frame markers
	var material = StandardMaterial3D.new()
	material.albedo_color = Color(0.2, 0.2, 1.0, 0.8)  # Blue, slightly transparent
	material.flags_transparent = true
	marker.material_override = material
	
	# Position at body frame origin (relative to body node)
	marker.transform = Transform3D.IDENTITY
	
	body_node.add_child(marker)

## Helper function to resolve geometry file paths (legacy)
#func _resolve_geometry_path(relative_path: String, model_dir: String, geometry_path: String) -> String:
	#var possible_paths = []
	#
	## Try relative to model
	#possible_paths.append(model_dir.path_join(relative_path))
	#
	## Try in geometry folder
	#if not geometry_path.is_empty():
		#possible_paths.append(geometry_path.path_join(relative_path))
		#possible_paths.append(geometry_path.path_join(relative_path.get_file()))
	#
	## Try in Geometry subfolder
	#possible_paths.append(model_dir.path_join("Geometry").path_join(relative_path))
	#possible_paths.append(model_dir.path_join("Geometry").path_join(relative_path.get_file()))
	#
	#for path in possible_paths:
		#if FileAccess.file_exists(path):
			#return path
	#
	#return "" 
