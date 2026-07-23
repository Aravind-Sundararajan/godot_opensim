extends Node3D

# Debug script to visualize body frame vs joint frame positions

func _ready():
	print("Debug: Body vs Joint Frame Positions")
	debug_frame_positions()

func debug_frame_positions():
	# Load a model
	var model_path = "F:/dev/Godot/osim_ext/models/arm26.osim"
	
	if not FileAccess.file_exists(model_path):
		print("Model file not found: ", model_path)
		return
	
	# Create OpenSim model
	var opensim_model = GodotOpenSimModel.new()
	if not opensim_model.load_from_file(model_path):
		print("Failed to load model from: ", model_path)
		return
	
	var state = opensim_model.initSystem()
	if not state:
		print("Failed to initialize system")
		return
	
	print("=== BODY FRAME POSITIONS ===")
	var body_set = opensim_model.getBodySet()
	var num_bodies = body_set.getSize()
	
	for i in range(num_bodies):
		var body = body_set.get_by_index(i)
		var body_name = body.getName()
		var body_frame = body as GodotOpenSimFrame
		
		if body_frame:
			var body_transform = body_frame.getTransformInGround(state)
			print("Body '", body_name, "' frame at: ", body_transform.origin)
			
			# Create visual marker for body frame
			var body_marker = create_marker(body_transform, Color.BLUE, "Body_" + body_name)
			add_child(body_marker)
		else:
			print("Body '", body_name, "' - no frame data")
	
	print("\n=== JOINT FRAME POSITIONS ===")
	var joint_set = opensim_model.getJointSet()
	var num_joints = joint_set.getSize()
	
	for i in range(num_joints):
		var joint = joint_set.get_by_index(i)
		var joint_name = joint.getName()
		
		var parent_frame = joint.getParentFrame()
		var child_frame = joint.getChildFrame()
		
		if parent_frame and child_frame:
			var parent_transform = parent_frame.getTransformInGround(state)
			var child_transform = child_frame.getTransformInGround(state)
			
			var parent_name = parent_frame.getName()
			var child_name = child_frame.getName()
			
			print("Joint '", joint_name, "':")
			print("  Parent frame '", parent_name, "' at: ", parent_transform.origin)
			print("  Child frame '", child_name, "' at: ", child_transform.origin)
			print("  Distance: ", parent_transform.origin.distance_to(child_transform.origin))
			
			# Create visual markers for joint frames
			var parent_marker = create_marker(parent_transform, Color.RED, "Joint_" + joint_name + "_parent")
			var child_marker = create_marker(child_transform, Color.GREEN, "Joint_" + joint_name + "_child")
			add_child(parent_marker)
			add_child(child_marker)
			
			# Create line between parent and child frames
			if parent_transform.origin.distance_to(child_transform.origin) > 0.001:
				var line = create_line(parent_transform.origin, child_transform.origin, Color.YELLOW)
				add_child(line)
		else:
			print("Joint '", joint_name, "' - missing frame data")
	
	print("\n=== BODY GEOMETRY INFO ===")
	for i in range(num_bodies):
		var body = body_set.get_by_index(i)
		var body_name = body.getName()
		var geometry_count = body.getAttachedGeometryCount()
		
		print("Body '", body_name, "' has ", geometry_count, " geometry items")
		
		for j in range(geometry_count):
			var geometry = body.getAttachedGeometry(j)
			if geometry:
				var mesh_file = geometry.getMeshFile()
				print("  Geometry [", j, "]: ", mesh_file)
				
				# Try to get geometry frame if available
				var geometry_frame = geometry.getFrame()
				if geometry_frame:
					var geom_transform = geometry_frame.getTransformInGround(state)
					print("    Geometry frame at: ", geom_transform.origin)
					
					# Create marker for geometry frame
					var geom_marker = create_marker(geom_transform, Color.MAGENTA, "Geom_" + body_name + "_" + str(j))
					add_child(geom_marker)
				else:
					print("    Geometry has no frame (positioned at body origin)")

func create_marker(transform: Transform3D, color: Color, name: String) -> Node3D:
	var marker = Node3D.new()
	marker.name = name
	marker.transform = transform
	
	var mesh_instance = MeshInstance3D.new()
	var sphere_mesh = SphereMesh.new()
	sphere_mesh.radius = 0.01
	mesh_instance.mesh = sphere_mesh
	
	var material = StandardMaterial3D.new()
	material.albedo_color = color
	material.flags_unshaded = true
	mesh_instance.material_override = material
	
	marker.add_child(mesh_instance)
	return marker

func create_line(from: Vector3, to: Vector3, color: Color) -> Node3D:
	var line_node = Node3D.new()
	line_node.name = "Line_" + str(from) + "_to_" + str(to)
	
	var mesh_instance = MeshInstance3D.new()
	var array_mesh = ArrayMesh.new()
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	
	var vertices = PackedVector3Array()
	vertices.push_back(from)
	vertices.push_back(to)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	
	array_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	mesh_instance.mesh = array_mesh
	
	var material = StandardMaterial3D.new()
	material.albedo_color = color
	material.flags_unshaded = true
	material.vertex_color_use_as_albedo = true
	mesh_instance.material_override = material
	
	line_node.add_child(mesh_instance)
	return line_node 