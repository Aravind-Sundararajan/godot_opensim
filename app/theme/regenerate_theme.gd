extends Node

## Run this scene to rebuild res://app/theme/osim_theme.tres from
## osim_theme_builder.gd:
##
##   godot --headless --path godot_opensim res://app/theme/regenerate_theme.tscn
##
## The .tres is the shipped artifact -- project.godot loads it as the default
## theme -- so regenerate and commit it whenever the palette changes.


func _ready() -> void:
	var error := OSimThemeBuilder.write()
	print("[theme] wrote %s (%s)" % [
		OSimThemeBuilder.THEME_PATH, "ok" if error == OK else error_string(error)])
	get_tree().quit(0 if error == OK else 1)
