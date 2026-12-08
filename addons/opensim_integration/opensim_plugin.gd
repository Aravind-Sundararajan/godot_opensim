@tool
extends EditorPlugin

const EVENT_BUS_AUTOLOAD := "EventBus"
const EVENT_BUS_PATH := "res://addons/opensim_integration/core/event_bus.gd"
const MODEL_MANAGER_AUTOLOAD := "ModelManager"
const MODEL_MANAGER_PATH := "res://addons/opensim_integration/core/model_manager.gd"

var dock
var opensim_handler


func _enable_plugin() -> void:
	_ensure_autoloads()


func _disable_plugin() -> void:
	if ProjectSettings.has_setting("autoload/" + MODEL_MANAGER_AUTOLOAD):
		remove_autoload_singleton(MODEL_MANAGER_AUTOLOAD)
	if ProjectSettings.has_setting("autoload/" + EVENT_BUS_AUTOLOAD):
		remove_autoload_singleton(EVENT_BUS_AUTOLOAD)


func _ensure_autoloads() -> void:
	if not ProjectSettings.has_setting("autoload/" + EVENT_BUS_AUTOLOAD):
		add_autoload_singleton(EVENT_BUS_AUTOLOAD, EVENT_BUS_PATH)
	if not ProjectSettings.has_setting("autoload/" + MODEL_MANAGER_AUTOLOAD):
		add_autoload_singleton(MODEL_MANAGER_AUTOLOAD, MODEL_MANAGER_PATH)


func _enter_tree() -> void:
	_ensure_autoloads()
	dock = preload("res://addons/opensim_integration/ui/opensim_dock.tscn").instantiate()
	opensim_handler = preload("res://addons/opensim_integration/scripts/opensim_handler.gd").new()
	add_control_to_dock(EditorPlugin.DOCK_SLOT_RIGHT_UL, dock)
	dock.setup(opensim_handler)


func _exit_tree() -> void:
	if dock:
		remove_control_from_docks(dock)
		dock.queue_free()
		dock = null
	if opensim_handler:
		opensim_handler.queue_free()
		opensim_handler = null


func _has_main_screen() -> bool:
	return false


func _get_plugin_name() -> String:
	return "OpenSim"
