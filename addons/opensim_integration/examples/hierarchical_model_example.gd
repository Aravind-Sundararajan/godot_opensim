extends Node3D

# Example script demonstrating hierarchical OpenSim model building
# This shows how to load an OpenSim model and create a proper 3D hierarchy in Godot

# OpenSim model and builder
var opensim_model: GodotOpenSimModel
var model_builder: OpenSimModelBuilder
var current_model_root: Node3D

# Example paths (update these for your setup)
var example_model_path = "res://models/example_model.osim"
var example_geometry_path = "res://models/Geometry"

func _ready():
	print("Hierarchical OpenSim Model Example")
	print("==================================")
	
	# Initialize the model builder
	model_builder = OpenSimModelBuilder.new()
	model_builder.model_built.connect(_on_model_built)
	model_builder.build_error.connect(_on_build_error)
	
	# Load and build the model
	load_example_model()

func load_example_model():
	print("Loading OpenSim model...")
	
	# Check if example model exists
	if not FileAccess.file_exists(example_model_path):
		print("Example model not found at: ", example_model_path)
		print("Please update the example_model_path variable to point to your .osim file")
		return
	
	# Load the OpenSim model using the C++ wrapper
	opensim_model = GodotOpenSimModel.create_from_osim_file(example_model_path)
	
	if not opensim_model:
		print("Failed to load OpenSim model from: ", example_model_path)
		return
	
	print("Model loaded successfully: ", opensim_model.getName())
	
	# Build the hierarchical representation
	print("Building hierarchical model representation...")
	model_builder.build_model_hierarchy(opensim_model, example_geometry_path)

func _on_model_built(model_root: Node3D):
	print("Model hierarchy built successfully!")
	print("Model name: ", model_root.name)
	print("Top-level components: ", model_root.get_child_count())
	
	# Store reference and add to scene
	current_model_root = model_root
	add_child(model_root)
	
	# Print hierarchy information
	print_model_hierarchy(model_root, 0)
	
	# Position camera to view the model
	setup_camera()

func _on_build_error(message: String):
	print("Error building model hierarchy: ", message)

func print_model_hierarchy(node: Node3D, depth: int):
	"""Print the model hierarchy for debugging"""
	var indent = "  ".repeat(depth)
	print(indent, "- ", node.name, " (", node.get_class(), ")")
	
	# Print transform info for bodies
	if "Body" in node.name or depth == 1:
		print(indent, "  Position: ", node.position)
		print(indent, "  Rotation: ", node.rotation_degrees)
	
	# Print children
	for child in node.get_children():
		if child is Node3D:
			print_model_hierarchy(child, depth + 1)

func setup_camera():
	"""Setup camera to view the model"""
	# Create a camera if one doesn't exist
	var camera = get_viewport().get_camera_3d()
	if not camera:
		camera = Camera3D.new()
		add_child(camera)
	
	# Position camera to view the model
	camera.position = Vector3(2, 1, 2)
	camera.look_at(Vector3.ZERO, Vector3.UP)
	
	print("Camera positioned to view the model")

func _input(event):
	"""Handle input for model interaction"""
	if event is InputEventKey and event.pressed:
		match event.keycode:
			KEY_R:
				# Reload the model
				if current_model_root:
					current_model_root.queue_free()
					current_model_root = null
				load_example_model()
			
			KEY_H:
				# Print hierarchy again
				if current_model_root:
					print("\nModel Hierarchy:")
					print_model_hierarchy(current_model_root, 0)
			
			KEY_I:
				# Print model info
				if opensim_model:
					print_model_info()

func print_model_info():
	"""Print detailed model information"""
	if not opensim_model:
		print("No model loaded")
		return
	
	print("\nOpenSim Model Information:")
	print("=========================")
	print("Name: ", opensim_model.getName())
	
	# Print body information
	var body_set = opensim_model.getBodySet()
	var num_bodies = body_set.getSize()
	print("Bodies (", num_bodies, "):")
	for i in range(num_bodies):
		var body = body_set.get_by_index(i)
		print("  - ", body.getName())
	
	# Print joint information
	var joint_set = opensim_model.getJointSet()
	var num_joints = joint_set.getSize()
	print("Joints (", num_joints, "):")
	for i in range(num_joints):
		var joint = joint_set.get_by_index(i)
		var parent_frame = joint.getParentFrame()
		var child_frame = joint.getChildFrame()
		var parent_name = parent_frame.getName() if parent_frame else "unknown"
		var child_name = child_frame.getName() if child_frame else "unknown"
		print("  - ", joint.getName(), ": ", parent_name, " -> ", child_name)
	
	# Print coordinate information
	var coord_set = opensim_model.getCoordinateSet()
	var num_coords = coord_set.getSize()
	print("Coordinates (", num_coords, "):")
	for i in range(num_coords):
		var coord = coord_set.get_by_index(i)
		print("  - ", coord.getName())

# Example usage instructions
func _get_usage_instructions() -> String:
	return """
Hierarchical OpenSim Model Example Usage:
=========================================

1. Update the example_model_path variable to point to your .osim file
2. Update the example_geometry_path variable to point to your geometry folder
3. Run the scene to load and visualize the model

Controls:
- R: Reload the model
- H: Print model hierarchy to console
- I: Print detailed model information

The model will be built with:
- Bodies positioned according to their frame transforms
- Geometry meshes as children of their associated bodies
- Joint hierarchy reflecting the kinematic structure
- Materials colored consistently based on body names

If geometry files (VTP/STL/OBJ) are found, they will be loaded.
Otherwise, placeholder geometry will be created.
""" 