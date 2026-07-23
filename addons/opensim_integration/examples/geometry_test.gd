extends Node

# Simple test script to demonstrate geometry iteration
# Run this script to see how to iterate through bodies and get mesh files

func _ready():
	print("Geometry Test Script")
	print("===================")
	
	# Example of how to use the geometry iteration functionality
	test_geometry_iteration()

func test_geometry_iteration():
	print("\nTesting geometry iteration...")
	
	# Load a model (you'll need to provide a valid path)
	var model_path = "path/to/your/model.osim"  # Replace with actual path
	var geometry_path = "path/to/geometry/folder"  # Replace with actual geometry path
	
	# Try to load the model
	var opensim_model = GodotOpenSimModel.create_from_osim_file(model_path)
	
	if not opensim_model:
		print("Failed to load model. Please update the model_path variable.")
		print("Example usage without loading:")
		print_example_usage()
		return
	
	print("Model loaded successfully!")
	
	# Create geometry inspector
	var geometry_inspector = GeometryInspector.new()
	
	# Method 1: Get all mesh files (relative paths)
	print("\nMethod 1: Get all mesh files (relative paths)")
	var all_mesh_files = geometry_inspector.get_all_mesh_files(opensim_model)
	print("Found ", all_mesh_files.size(), " unique mesh files:")
	for mesh_file in all_mesh_files:
		print("  - ", mesh_file)
	
	# Method 1b: Get all mesh files with full paths
	print("\nMethod 1b: Get all mesh files (full paths)")
	var all_full_paths = geometry_inspector.get_all_mesh_files_with_paths(opensim_model, geometry_path)
	print("Found ", all_full_paths.size(), " unique mesh files with full paths:")
	for mesh_file in all_full_paths:
		print("  - ", mesh_file)
	
	# Method 2: Detailed inspection
	print("\nMethod 2: Detailed inspection")
	var geometry_info = geometry_inspector.inspect_model_geometry(opensim_model)
	
	# Method 3: Print full report
	print("\nMethod 3: Full report")
	geometry_inspector.print_geometry_report(opensim_model)
	
	# Method 4: Manual iteration with path concatenation
	print("\nMethod 4: Manual iteration with path concatenation")
	manual_geometry_iteration_with_paths(opensim_model, geometry_path)

func manual_geometry_iteration(opensim_model: GodotOpenSimModel):
	"""
	This function demonstrates exactly what you asked for:
	Iterate over the bodySet to get the attached_geometry of the model,
	iterate over each one and getMeshFile
	"""
	print("Manual iteration through bodySet:")
	
	# Get the body set
	var body_set = opensim_model.getBodySet()
	var num_bodies = body_set.getSize()
	
	print("Number of bodies: ", num_bodies)
	
	# Iterate through each body
	for i in range(num_bodies):
		var body = body_set.get_by_index(i)
		var body_name = body.getName()
		
		print("\nBody [", i, "]: ", body_name)
		
		# Get attached geometry count for this body
		var geometry_count = body.getAttachedGeometryCount()
		print("  Attached geometry count: ", geometry_count)
		
		# Iterate through each attached geometry
		for j in range(geometry_count):
			var geometry = body.getAttachedGeometry(j)
			if geometry:
				# Get the mesh file for this geometry
				var mesh_file = geometry.getMeshFile()
				
				if not mesh_file.is_empty():
					print("    Geometry [", j, "] mesh file: ", mesh_file)
				else:
					print("    Geometry [", j, "] has no mesh file")
			else:
				print("    Geometry [", j, "] failed to retrieve")

func manual_geometry_iteration_with_paths(opensim_model: GodotOpenSimModel, geometry_path: String):
	"""
	This function demonstrates exactly what you asked for with path concatenation:
	Iterate over the bodySet to get the attached_geometry of the model,
	iterate over each one and getMeshFile, then concatenate with geometry_path
	"""
	print("Manual iteration through bodySet with path concatenation:")
	print("Geometry path: ", geometry_path)
	
	# Get the body set
	var body_set = opensim_model.getBodySet()
	var num_bodies = body_set.getSize()
	
	print("Number of bodies: ", num_bodies)
	
	# Iterate through each body
	for i in range(num_bodies):
		var body = body_set.get_by_index(i)
		var body_name = body.getName()
		
		print("\nBody [", i, "]: ", body_name)
		
		# Get attached geometry count for this body
		var geometry_count = body.getAttachedGeometryCount()
		print("  Attached geometry count: ", geometry_count)
		
		# Iterate through each attached geometry
		for j in range(geometry_count):
			var geometry = body.getAttachedGeometry(j)
			if geometry:
				# Get the mesh file for this geometry
				var mesh_file = geometry.getMeshFile()
				
				if not mesh_file.is_empty():
					# Concatenate geometry path with mesh file
					var full_mesh_path = geometry_path.path_join(mesh_file)
					
					print("    Geometry [", j, "]:")
					print("      Relative path: ", mesh_file)
					print("      Full path: ", full_mesh_path)
					print("      File exists: ", FileAccess.file_exists(full_mesh_path))
				else:
					print("    Geometry [", j, "] has no mesh file")
			else:
				print("    Geometry [", j, "] failed to retrieve")

func print_example_usage():
	"""Print example code for reference"""
	print("\nExample code for iterating through bodySet and getting mesh files:")
	print("================================================================")
	
	var example_code = """
# Load OpenSim model
var opensim_model = GodotOpenSimModel.create_from_osim_file("path/to/model.osim")
var geometry_path = "path/to/geometry/folder"

# Get the body set
var body_set = opensim_model.getBodySet()
var num_bodies = body_set.getSize()

# Iterate through each body
for i in range(num_bodies):
    var body = body_set.get_by_index(i)
    var body_name = body.getName()
    
    # Get attached geometry count for this body
    var geometry_count = body.getAttachedGeometryCount()
    
    # Iterate through each attached geometry
    for j in range(geometry_count):
        var geometry = body.getAttachedGeometry(j)
        if geometry:
            # Get the mesh file for this geometry
            var mesh_file = geometry.getMeshFile()
            
            if not mesh_file.is_empty():
                # Concatenate geometry path with mesh file
                var full_mesh_path = geometry_path.path_join(mesh_file)
                
                print("Body: ", body_name, " Geometry[", j, "]:")
                print("  Relative: ", mesh_file)
                print("  Full path: ", full_mesh_path)
                print("  Exists: ", FileAccess.file_exists(full_mesh_path))
"""
	
	print(example_code) 