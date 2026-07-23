@tool
extends EditorPlugin

var dock
var opensim_handler

func _enter_tree():
	# Initialization of the plugin
	dock = preload("res://addons/opensim_integration/ui/opensim_dock.tscn").instantiate()
	opensim_handler = preload("res://addons/opensim_integration/scripts/opensim_handler.gd").new()
	
	# Add the dock to the editor
	add_control_to_dock(EditorPlugin.DOCK_SLOT_RIGHT_UL, dock)
	
	# Connect the dock to the handler
	dock.setup(opensim_handler)

func _exit_tree():
	# Clean-up of the plugin
	# Remove the dock
	remove_control_from_docks(dock)
	
	# Free the dock and handler
	if dock:
		dock.queue_free()
	
	if opensim_handler:
		opensim_handler.queue_free()

func _has_main_screen():
	return false
	
func _get_plugin_name():
	return "OpenSim" 