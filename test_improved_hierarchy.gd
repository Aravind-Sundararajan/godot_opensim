extends Node3D

# Test script to verify improved hierarchy building with joint frames

func _ready():
	print("Testing improved hierarchy building...")
	test_model_hierarchy()

func test_model_hierarchy():
	# Load a model
	var model_path = "F:/dev/Godot/osim_ext/models/arm26.osim"
	# Note: No longer need to specify geometry_path - it will be auto-detected!
	
	if not FileAccess.file_exists(model_path):
		print("Model file not found: ", model_path)
		return
	
	# Create OpenSim model
	var opensim_model = GodotOpenSimModel.new()
	if not opensim_model.load_from_file(model_path):
		print("Failed to load model from: ", model_path)
		return
	
	print("Model loaded successfully: ", opensim_model.getName())
	
	# Create model builder
	var model_builder = OpenSimModelBuilder.new()
	
	# Build the hierarchy - geometry path will be auto-detected
	var model_root = model_builder.build_model_hierarchy(opensim_model, "", model_path)
	
	if model_root:
		# Add to scene
		add_child(model_root)
		
		# Print hierarchy information
		print_hierarchy_info(model_root, 0)
		
		# Test joint frame access
		test_joint_frames(opensim_model)
		
		print("Hierarchy test completed successfully!")
	else:
		print("Failed to build model hierarchy")

func print_hierarchy_info(node: Node, depth: int):
	var indent = "  ".repeat(depth)
	var transform_info = ""
	
	if node is Node3D:
		var node3d = node as Node3D
		transform_info = " [pos: " + str(node3d.position) + ", rot: " + str(node3d.rotation_degrees) + "]"
	
	print(indent + node.name + transform_info)
	
	for child in node.get_children():
		print_hierarchy_info(child, depth + 1)

func test_joint_frames(opensim_model: GodotOpenSimModel):
	print("\nTesting joint frame access...")
	
	var state = opensim_model.initSystem()
	if not state:
		print("Failed to initialize system for joint frame test")
		return
	
	var joint_set = opensim_model.getJointSet()
	var num_joints = joint_set.getSize()
	
	print("Found ", num_joints, " joints:")
	
	for i in range(num_joints):
		var joint = joint_set.get_by_index(i)
		var joint_name = joint.getName()
		
		var parent_frame = joint.getParentFrame()
		var child_frame = joint.getChildFrame()
		
		if parent_frame and child_frame:
			var parent_name = parent_frame.getName()
			var child_name = child_frame.getName()
			
			var parent_transform = parent_frame.getTransformInGround(state)
			var child_transform = child_frame.getTransformInGround(state)
			
			print("  Joint '", joint_name, "':")
			print("    Parent: '", parent_name, "' at ", parent_transform.origin)
			print("    Child: '", child_name, "' at ", child_transform.origin)
		else:
			print("  Joint '", joint_name, "': Failed to get frames") 