extends RefCounted
class_name MeshLoader
## Loads OpenSim geometry files (.vtp / .stl / .obj) into Godot meshes.
##
## Dispatches by extension to VtpParse / StlParse / ObjParse. Results are cached
## per path: OpenSim models routinely attach the same mesh to several bodies, and
## the VTP parser is not cheap.

signal mesh_loaded(mesh_data)
signal mesh_error(error_message)

## file path -> Mesh. Shared per MeshLoader instance.
var mesh_cache = {}

var debug_mode = false


## Load `file_path` as a Mesh, or null if unreadable / unsupported.
func load(file_path: String) -> Mesh:
	if mesh_cache.has(file_path):
		return mesh_cache[file_path]

	if not FileAccess.file_exists(file_path):
		push_error("Mesh file does not exist: " + file_path)
		mesh_error.emit("File does not exist: " + file_path)
		return null

	if debug_mode:
		print("loading mesh: ", file_path)

	var mesh: Mesh = null
	match file_path.get_extension().to_lower():
		"vtp":
			mesh = VtpParse.load_vtp(file_path)
		"stl":
			mesh = StlParse.load_stl(file_path)
		"obj":
			mesh = ObjParse.load_obj(file_path)
		var unsupported:
			push_error("Unsupported mesh file format: " + unsupported)
			mesh_error.emit("Unsupported file format: " + unsupported)
			return null

	if mesh == null:
		mesh_error.emit("Failed to parse: " + file_path)
		return null

	mesh_cache[file_path] = mesh
	mesh_loaded.emit(mesh)
	return mesh
