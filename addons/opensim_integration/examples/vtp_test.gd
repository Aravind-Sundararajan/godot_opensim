extends Node

# Simple test script to verify VTP file loading

func _ready():
	print("VTP Loading Test")
	print("================")
	
	# Test VTP loading directly
	test_vtp_loading()

func test_vtp_loading():
	print("\nTesting VTP file loading...")
	
	# Test with a specific VTP file (you'll need to provide a valid path)
	var vtp_file_path = "F:/dev/Godot/osim_ext/godot_opensim/addons/opensim_integration/models/Arm26/Geometry/ground_spine.vtp"
	
	if not FileAccess.file_exists(vtp_file_path):
		print("VTP file not found: ", vtp_file_path)
		print("Please update the vtp_file_path variable with a valid path.")
		return
	
	print("Testing VTP file: ", vtp_file_path)
	
	# Method 1: Test VtpParse directly
	print("\nMethod 1: Direct VtpParse test")
	var mesh = VtpParse.load_vtp(vtp_file_path)
	if mesh:
		print("✓ VtpParse loaded mesh successfully")
		print("  Surface count: ", mesh.get_surface_count())
		if mesh.get_surface_count() > 0:
			var surface_array = mesh.surface_get_arrays(0)
			if surface_array[Mesh.ARRAY_VERTEX]:
				var vertices = surface_array[Mesh.ARRAY_VERTEX] as PackedVector3Array
				print("  Vertex count: ", vertices.size())
			else:
				print("  No vertices found in surface")
	else:
		print("✗ VtpParse failed to load mesh")
	
	# Method 2: Test MeshLoader
	print("\nMethod 2: MeshLoader test")
	var mesh_loader = MeshLoader.new()
	var mesh2 = mesh_loader.load(vtp_file_path)
	if mesh2:
		print("✓ MeshLoader loaded mesh successfully")
		print("  Surface count: ", mesh2.get_surface_count())
		if mesh2.get_surface_count() > 0:
			var surface_array = mesh2.surface_get_arrays(0)
			if surface_array[Mesh.ARRAY_VERTEX]:
				var vertices = surface_array[Mesh.ARRAY_VERTEX] as PackedVector3Array
				print("  Vertex count: ", vertices.size())
			else:
				print("  No vertices found in surface")
	else:
		print("✗ MeshLoader failed to load mesh")
	
	# Method 3: Test OpenSimGeometryLoader
	print("\nMethod 3: OpenSimGeometryLoader test")
	var geometry_loader = OpenSimGeometryLoader.new()
	var mesh_instance = geometry_loader.load(vtp_file_path)
	if mesh_instance:
		print("✓ OpenSimGeometryLoader loaded mesh instance successfully")
		if mesh_instance.mesh:
			print("  Surface count: ", mesh_instance.mesh.get_surface_count())
			if mesh_instance.mesh.get_surface_count() > 0:
				var surface_array = mesh_instance.mesh.surface_get_arrays(0)
				if surface_array[Mesh.ARRAY_VERTEX]:
					var vertices = surface_array[Mesh.ARRAY_VERTEX] as PackedVector3Array
					print("  Vertex count: ", vertices.size())
				else:
					print("  No vertices found in surface")
		else:
			print("  MeshInstance has no mesh")
	else:
		print("✗ OpenSimGeometryLoader failed to load mesh instance")
	
	print("\nVTP loading test complete!")

func test_with_opensim_model():
	"""Test loading VTP files through the OpenSim model"""
	print("\nTesting VTP loading through OpenSim model...")
	
	# Load a model (you'll need to provide a valid path)
	var model_path = "F:/dev/Godot/osim_ext/godot_opensim/addons/opensim_integration/models/Arm26/arm26.osim"
	var geometry_path = "F:/dev/Godot/osim_ext/godot_opensim/addons/opensim_integration/models/Arm26/Geometry"
	
	if not FileAccess.file_exists(model_path):
		print("Model file not found: ", model_path)
		return
	
	# Try to load the model
	var opensim_model = GodotOpenSimModel.create_from_osim_file(model_path)
	
	if not opensim_model:
		print("Failed to load OpenSim model")
		return
	
	print("Model loaded successfully!")
	
	# Create geometry inspector
	var geometry_inspector = GeometryInspector.new()
	
	# Get all mesh files with full paths
	var all_full_paths = geometry_inspector.get_all_mesh_files_with_paths(opensim_model, geometry_path)
	print("Found ", all_full_paths.size(), " mesh files:")
	
	for i in range(min(3, all_full_paths.size())):  # Test first 3 files
		var mesh_file = all_full_paths[i]
		print("\nTesting mesh file [", i, "]: ", mesh_file)
		
		if FileAccess.file_exists(mesh_file):
			var mesh_loader = MeshLoader.new()
			var mesh = mesh_loader.load(mesh_file)
			if mesh:
				print("  ✓ Loaded successfully")
				print("    Surface count: ", mesh.get_surface_count())
			else:
				print("  ✗ Failed to load")
		else:
			print("  ✗ File does not exist") 