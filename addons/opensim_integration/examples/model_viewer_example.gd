extends Control

# References to UI elements
@onready var file_dialog = $FileDialog
@onready var load_button = $HBoxContainer/VBoxContainer/HBoxContainer/LoadButton
@onready var model_path_edit = $HBoxContainer/VBoxContainer/HBoxContainer/ModelPathEdit
@onready var geometry_path_edit = $HBoxContainer/VBoxContainer/HBoxContainer2/GeometryPathEdit
@onready var geometry_browse_button = $HBoxContainer/VBoxContainer/HBoxContainer2/GeometryBrowseButton
@onready var model_viewer = $HBoxContainer/VBoxContainer/ViewportContainer/SubViewport/ModelViewer
@onready var status_label = $HBoxContainer/VBoxContainer/StatusLabel
@onready var viewport_container = $HBoxContainer/VBoxContainer/ViewportContainer

# Reference to new C++ OpenSimWrapper
var opensim_model

# Reference to hierarchical model builder
var model_builder

# Reference to geometry inspector
var geometry_inspector

# Fallback reference to GDScript parser
var opensim_parser
var current_model_data: Dictionary = {}
var current_model_root: Node3D = null

func _ready():
	print("hello")
	# Connect signals
	load_button.pressed.connect(_on_load_button_pressed)
	file_dialog.file_selected.connect(_on_file_selected)
	geometry_browse_button.pressed.connect(_on_geometry_browse_pressed)
	
	# Initialize the hierarchical model builder
	model_builder = OpenSimModelBuilder.new()
	model_builder.model_built.connect(_on_model_built)
	model_builder.build_error.connect(_on_build_error)
	
	# Initialize the geometry inspector
	geometry_inspector = GeometryInspector.new()
	geometry_inspector.geometry_found.connect(_on_geometry_found)
	geometry_inspector.inspection_complete.connect(_on_inspection_complete)
	
	# Initialize the parser as fallback
	opensim_parser = load("res://addons/opensim_integration/scripts/opensim_parser.gd").new()
	
	# Connect parser signals
	opensim_parser.parsing_completed.connect(_on_parsing_completed)
	opensim_parser.parsing_error.connect(_on_parsing_error)
	
	# Enable drag and drop
	get_viewport().files_dropped.connect(_on_files_dropped)
	
	status_label.text = "Ready - Drag and drop a .osim file or click 'Load Model' | Geometry path auto-detected if empty | Controls: R=Reload, H=Hierarchy, I=Info, G=Geometry"

func _on_load_button_pressed():
	file_dialog.popup_centered(Vector2(800, 600))

func debug_print_joints():
	if opensim_model:
		var state = opensim_model.initSystem()
		var joints = opensim_model.getJointSet()
		var nj = joints.getSize()
		print("Number of joints: ", nj)
		for j in range(nj):
			print("  - ", joints.get_by_index(j).getName())

func _on_geometry_browse_pressed():
	var dir_dialog = FileDialog.new()
	dir_dialog.access = FileDialog.ACCESS_FILESYSTEM
	dir_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	dir_dialog.title = "Select Geometry Folder"
	
	add_child(dir_dialog)
	dir_dialog.popup_centered(Vector2(800, 600))
	
	dir_dialog.dir_selected.connect(func(path):
		geometry_path_edit.text = path
		dir_dialog.queue_free()
	)

func _on_file_selected(path):
	load_model(path)

func _on_files_dropped(files):
	if files.size() > 0:
		var file_path = files[0]
		if file_path.get_extension().to_lower() == "osim":
			load_model(file_path)
		else:
			status_label.text = "Error: Please drop a .osim file"

func load_model(path):
	model_path_edit.text = path
	status_label.text = "Loading model..."
	
	# Clear previous model
	if current_model_root:
		current_model_root.queue_free()
		current_model_root = null
	
	# Get the geometry path (can be empty for auto-detection)
	var geometry_folder = geometry_path_edit.text.strip_edges()
	
	# Try to load with C++ OpenSimModel first
	print("Loading model with C++ OpenSimModel...")
	opensim_model = GodotOpenSimModel.create_from_osim_file(path)
	
	if not opensim_model:
		print("Failed to load with C++ extension, using fallback parser")
		status_label.text = "Failed to load model with C++ extension, falling back to parser"
		_use_fallback_parser(path, geometry_folder)
		return
	
	print("Model loaded successfully with C++ extension")
	status_label.text = "Building model hierarchy..."
	
	# Build hierarchical model representation
	# If geometry_folder is empty, the builder will auto-detect the geometry path
	model_builder.build_model_hierarchy(opensim_model, geometry_folder, path)

func _use_fallback_parser(path, geometry_folder):
	print("Using fallback parser")
	if not geometry_folder.is_empty():
		opensim_parser.set_additional_geometry_path(geometry_folder)
	opensim_parser.parse_osim_file(path)

func _on_model_built(model_root: Node3D):
	print("Hierarchical model built successfully: " + model_root.name)
	status_label.text = "Model loaded: " + model_root.name
	
	# Store reference to model root
	current_model_root = model_root
	
	# Add the model to the viewport
	var viewport = model_viewer
	viewport.add_child(model_root)
	
	# Position camera to view the model
	_position_camera_for_model(model_root)
	
	# Print detailed hierarchy information
	print("Model hierarchy added to viewport with ", model_root.get_child_count(), " top-level components")
	_print_model_summary(model_root)
	
	# Debug: Print joint information
	debug_print_joints()

func _on_build_error(message: String):
	print("Model build error: " + message)
	status_label.text = "Build error: " + message

func _position_camera_for_model(model_root: Node3D):
	# Simple camera positioning - move back and up to view the model
	# In a full implementation, you would calculate the model bounds and position accordingly
	var viewport = model_viewer
	var camera = viewport.get_camera_3d()
	if not camera:
		# Create a camera if one doesn't exist
		camera = Camera3D.new()
		viewport.add_child(camera)
	
	# Position camera to view the model
	camera.position = Vector3(2, 2, 2)
	camera.look_at(Vector3.ZERO, Vector3.UP)
	print("Camera positioned to view model at: ", camera.position)

func _on_parsing_completed(model_data):
	current_model_data = model_data
	status_label.text = "Model loaded: " + model_data.name
	
	# Note: This is the fallback parser - the hierarchical builder is preferred
	print("Loaded model using fallback parser: ", model_data.name)
	print("Bodies: ", model_data.bones.size())
	print("Joints: ", model_data.joints.size())
	print("Muscles: ", model_data.muscles.size())
	
	# For the fallback parser, we could create a simple visualization
	# but the hierarchical builder provides much better results

func _on_parsing_error(message):
	status_label.text = "Error: " + message
	print("Parser error: ", message)

func _print_model_summary(model_root: Node3D):
	"""Print a summary of the loaded model hierarchy"""
	print("\nModel Summary:")
	print("=============")
	print("Model name: ", model_root.name)
	
	# Count different types of components
	var body_count = 0
	var joint_count = 0
	var muscle_count = 0
	var geometry_count = 0
	
	_count_components(model_root, body_count, joint_count, muscle_count, geometry_count)
	
	print("Bodies: ", body_count)
	print("Joints: ", joint_count)
	print("Muscles: ", muscle_count)
	print("Geometry instances: ", geometry_count)
	print()

func _count_components(node: Node3D, body_count: int, joint_count: int, muscle_count: int, geometry_count: int):
	"""Recursively count different types of components"""
	# Check node type based on name and class
	if node.name == "Joints":
		joint_count += node.get_child_count()
	elif node.name == "Muscles":
		muscle_count += node.get_child_count()
	elif node.name == "Geometry":
		geometry_count += node.get_child_count()
	elif node.get_class() == "Node3D" and node.get_parent() and node.get_parent().name != "Joints" and node.get_parent().name != "Muscles":
		# This is likely a body node
		if node.name != "Geometry":
			body_count += 1
	
	# Recursively count children
	for child in node.get_children():
		if child is Node3D:
			_count_components(child, body_count, joint_count, muscle_count, geometry_count)

func _input(event):
	"""Handle keyboard input for model interaction"""
	if event is InputEventKey and event.pressed:
		match event.keycode:
			KEY_R:
				# Reload the current model
				if model_path_edit.text != "":
					print("Reloading model...")
					load_model(model_path_edit.text)
			
			KEY_H:
				# Print hierarchy information
				if current_model_root:
					print("\nModel Hierarchy:")
					print("================")
					_print_hierarchy(current_model_root, 0)
				else:
					print("No model loaded")
			
			KEY_I:
				# Print detailed model information
				if opensim_model:
					_print_detailed_model_info()
				else:
					print("No OpenSim model loaded")
			
			KEY_G:
				# Print geometry information
				if opensim_model:
					_print_geometry_info()
				else:
					print("No OpenSim model loaded")

func _print_hierarchy(node: Node3D, depth: int):
	"""Print the model hierarchy for debugging"""
	var indent = "  ".repeat(depth)
	print(indent, "- ", node.name, " (", node.get_class(), ")")
	
	# Print transform info for bodies
	if depth <= 2:  # Only for top-level nodes
		print(indent, "  Position: ", node.position)
		print(indent, "  Children: ", node.get_child_count())
	
	# Print children (limit depth to avoid too much output)
	if depth < 3:
		for child in node.get_children():
			if child is Node3D:
				_print_hierarchy(child, depth + 1)

func _print_detailed_model_info():
	"""Print detailed information about the OpenSim model"""
	print("\nDetailed Model Information:")
	print("==========================")
	print("Model name: ", opensim_model.getName())
	
	# Print body information
	var body_set = opensim_model.getBodySet()
	var num_bodies = body_set.getSize()
	print("\nBodies (", num_bodies, "):")
	for i in range(num_bodies):
		var body = body_set.get_by_index(i)
		print("  - ", body.getName())
	
	# Print joint information
	var joint_set = opensim_model.getJointSet()
	var num_joints = joint_set.getSize()
	print("\nJoints (", num_joints, "):")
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
	print("\nCoordinates (", num_coords, "):")
	for i in range(num_coords):
		var coord = coord_set.get_by_index(i)
		print("  - ", coord.getName())

func _print_geometry_info():
	"""Print detailed geometry information using the GeometryInspector"""
	print("\nInspecting model geometry...")
	geometry_inspector.print_geometry_report(opensim_model)

func _on_geometry_found(body_name: String, geometry_index: int, mesh_file: String):
	"""Called when geometry is found during inspection"""
	print("Found geometry: ", body_name, "[", geometry_index, "] -> ", mesh_file)

func _on_inspection_complete(total_bodies: int, total_geometry: int):
	"""Called when geometry inspection is complete"""
	print("Geometry inspection complete: ", total_bodies, " bodies, ", total_geometry, " geometry items")
