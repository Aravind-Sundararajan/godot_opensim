@tool
extends Node

## Editor-dock controller: settings persistence, recent models, and model
## inspection through the native OpenSim bindings.
##
## This replaces the original handler, which drove a hand-rolled GDScript model
## representation that ignored the file it was given and rendered a hardcoded
## skeleton. Loading here goes through GodotOpenSimModel, so what the dock reports
## is what OpenSim actually parsed.
##
## Runtime code should use the ModelManager autoload instead. This exists
## separately because the dock is an @tool script running in the editor, where
## autoloads are not reliably available.

signal model_loaded(model_name: String)
signal model_info_ready(info: Dictionary)
signal error_occurred(message: String)

const OPENSIM_EXECUTABLE_PATH_KEY = "opensim_integration/settings/executable_path"
const MODELS_PATH_KEY = "opensim_integration/settings/models_path"
const GEOMETRY_PATH_KEY = "opensim_integration/settings/geometry_path"
const RECENT_MODELS_KEY = "opensim_integration/settings/recent_models"
const MAX_RECENT_MODELS = 10

var executable_path: String = ""
var models_path: String = ""
var geometry_path: String = ""

var recent_models: Array = []
## Summary of the most recently loaded model (see _summarise).
var current_model: Dictionary = {}

var _model: GodotOpenSimModel = null
var _state: GodotSimTKState = null


func _init():
	_load_settings()


func _load_settings() -> void:
	if ProjectSettings.has_setting(OPENSIM_EXECUTABLE_PATH_KEY):
		executable_path = ProjectSettings.get_setting(OPENSIM_EXECUTABLE_PATH_KEY)
	if ProjectSettings.has_setting(MODELS_PATH_KEY):
		models_path = ProjectSettings.get_setting(MODELS_PATH_KEY)
	if ProjectSettings.has_setting(GEOMETRY_PATH_KEY):
		geometry_path = ProjectSettings.get_setting(GEOMETRY_PATH_KEY)
	if ProjectSettings.has_setting(RECENT_MODELS_KEY):
		recent_models = Array(ProjectSettings.get_setting(RECENT_MODELS_KEY))


func save_settings() -> void:
	ProjectSettings.set_setting(OPENSIM_EXECUTABLE_PATH_KEY, executable_path)
	ProjectSettings.set_setting(MODELS_PATH_KEY, models_path)
	ProjectSettings.set_setting(GEOMETRY_PATH_KEY, geometry_path)
	ProjectSettings.set_setting(RECENT_MODELS_KEY, recent_models)
	ProjectSettings.save()


func set_geometry_folder(path: String) -> void:
	geometry_path = path


## Load and inspect an .osim file. Returns true on success and emits
## `model_info_ready` with a summary of what OpenSim actually parsed.
func load_model(model_path: String, geometry_folder: String = "") -> bool:
	if model_path.strip_edges().is_empty():
		error_occurred.emit("No model path given")
		return false
	if not FileAccess.file_exists(model_path):
		error_occurred.emit("File not found: %s" % model_path)
		return false

	if not geometry_folder.is_empty():
		geometry_path = geometry_folder

	var model := GodotOpenSimModel.create_from_osim_file(model_path)
	if model == null:
		error_occurred.emit("OpenSim could not parse: %s" % model_path.get_file())
		return false

	var state := model.initSystem()
	if state == null:
		error_occurred.emit("initSystem() failed for %s" % model_path.get_file())
		return false

	_model = model
	_state = state
	current_model = _summarise(model_path)

	_remember(model_path)
	save_settings()

	model_loaded.emit(current_model["name"])
	model_info_ready.emit(current_model)
	return true


func get_model() -> GodotOpenSimModel:
	return _model


func has_model() -> bool:
	return _model != null


func _summarise(model_path: String) -> Dictionary:
	return {
		"name": _model.getName(),
		"path": model_path,
		"bodies": _model.getBodySet().getSize(),
		"joints": _model.getJointSet().getSize(),
		"coordinates": _model.getCoordinateSet().getSize(),
		"markers": _model.getMarkerSet().getSize(),
		"muscles": _model.getMuscleNames().size(),
		"forces": _model.getForceSet().getSize(),
	}


func _remember(model_path: String) -> void:
	recent_models.erase(model_path)
	recent_models.push_front(model_path)
	while recent_models.size() > MAX_RECENT_MODELS:
		recent_models.pop_back()


## Write the model summary to JSON.
func export_model_to_godot(export_path: String) -> bool:
	if current_model.is_empty():
		error_occurred.emit("Load a model before exporting")
		return false

	var file := FileAccess.open(export_path, FileAccess.WRITE)
	if file == null:
		error_occurred.emit("Cannot write to %s" % export_path)
		return false

	file.store_string(JSON.stringify(current_model, "\t"))
	file.close()
	return true
