extends RefCounted
class_name MeshLoader
## Loads and resolves OpenSim geometry files (.vtp / .stl / .obj) into Godot meshes.
##
## Dispatches by extension to VtpParse / StlParse / ObjParse. Results are cached
## globally by path across all visualizers: OpenSim models routinely attach the
## same mesh to multiple bodies or contact geometries, and VTP parsing is heavy.

const BUNDLED_GEOMETRY_RES := "res://addons/opensim_integration/models/Arm26/Geometry"

signal mesh_loaded(mesh_data)
signal mesh_error(error_message)

## Shared path -> Mesh cache across body and contact visualizers.
static var _shared_cache: Dictionary = {}

var debug_mode := false


static func clear_cache() -> void:
	_shared_cache.clear()


static func load_cached(file_path: String) -> Mesh:
	return MeshLoader.new().load(file_path)


## Resolve an OpenSim mesh filename against `geometry_path`, `model_dir`, user
## search paths, and bundled geometry, checking both relative subpaths and
## flattened basenames.
static func resolve_mesh_path(
		mesh_file: String,
		geometry_path: String = "",
		extra_search_paths: PackedStringArray = PackedStringArray(),
		model_dir: String = "") -> String:
	if mesh_file.is_empty():
		return ""
	if FileAccess.file_exists(mesh_file):
		return mesh_file

	var roots := PackedStringArray()
	for candidate_root in [geometry_path, model_dir]:
		if not candidate_root.is_empty() and not candidate_root in roots:
			roots.append(candidate_root)
	for extra in extra_search_paths:
		if not extra.is_empty() and not extra in roots:
			roots.append(extra)
	var bundled_global := ProjectSettings.globalize_path(BUNDLED_GEOMETRY_RES)
	for bundled in [bundled_global, BUNDLED_GEOMETRY_RES]:
		if not bundled.is_empty() and not bundled in roots:
			roots.append(bundled)

	var basename := mesh_file.get_file()
	for root in roots:
		var rel_candidate := root.path_join(mesh_file)
		if FileAccess.file_exists(rel_candidate):
			return rel_candidate
		var flat_candidate := root.path_join(basename)
		if FileAccess.file_exists(flat_candidate):
			return flat_candidate

	if FileAccess.file_exists(basename):
		return basename
	return ""


## Load `file_path` as a Mesh, or null if unreadable / unsupported.
func load(file_path: String) -> Mesh:
	if _shared_cache.has(file_path):
		return _shared_cache[file_path]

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

	_shared_cache[file_path] = mesh
	mesh_loaded.emit(mesh)
	return mesh
