@tool
extends Control

# UI elements
var opensim_handler
var model_list: ItemList
var path_edit: LineEdit
var browse_button: Button
var load_button: Button
var simulation_button: Button
var export_button: Button
var status_label: Label
var settings_button: Button

func _ready():
	# Initialize UI elements
	model_list = $VBoxContainer/ModelList
	path_edit = $VBoxContainer/PathContainer/PathEdit
	browse_button = $VBoxContainer/PathContainer/BrowseButton
	load_button = $VBoxContainer/ButtonContainer/LoadButton
	simulation_button = $VBoxContainer/ButtonContainer/SimulationButton
	export_button = $VBoxContainer/ButtonContainer/ExportButton
	status_label = $VBoxContainer/StatusLabel
	settings_button = $VBoxContainer/SettingsButton
	
	# Connect signals
	browse_button.pressed.connect(_on_browse_button_pressed)
	load_button.pressed.connect(_on_load_button_pressed)
	export_button.pressed.connect(_on_export_button_pressed)
	settings_button.pressed.connect(_on_settings_button_pressed)
	model_list.item_selected.connect(_on_model_selected)

	# The old Run Simulation button was a stub that waited on a timer and
	# returned an empty dictionary. Hidden rather than left looking functional;
	# forward dynamics is not implemented.
	simulation_button.visible = false

	export_button.disabled = true

func setup(handler):
	opensim_handler = handler

	# Connect to handler signals
	opensim_handler.model_loaded.connect(_on_model_loaded)
	opensim_handler.model_info_ready.connect(_on_model_info_ready)
	opensim_handler.error_occurred.connect(_on_error_occurred)

	# Initialize model list with recent models
	_update_model_list()

func _update_model_list():
	model_list.clear()
	for model_path in opensim_handler.recent_models:
		var model_name = model_path.get_file().get_basename()
		model_list.add_item(model_name, null, true)
		model_list.set_item_metadata(model_list.get_item_count() - 1, model_path)

func _on_browse_button_pressed():
	var file_dialog = FileDialog.new()
	file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	file_dialog.filters = ["*.osim ; OpenSim Models"]
	
	add_child(file_dialog)
	file_dialog.popup_centered(Vector2(800, 600))
	
	file_dialog.file_selected.connect(func(path):
		path_edit.text = path
		file_dialog.queue_free()
	)

func _on_load_button_pressed():
	var path = path_edit.text.strip_edges()
	if path.is_empty():
		_on_error_occurred("Please specify a model path")
		return
	
	status_label.text = "Loading model..."
	var success = opensim_handler.load_model(path)
	if not success:
		status_label.text = "Failed to load model"

func _on_model_loaded(model_name):
	status_label.text = "Model loaded: " + model_name
	export_button.disabled = false
	_update_model_list()

func _on_model_info_ready(info: Dictionary):
	# Report what OpenSim actually parsed, so a model that loads but is empty is
	# visibly different from one that loaded properly.
	status_label.text = "%s -- %d bodies, %d coords, %d muscles, %d markers" % [
		info.get("name", "?"), info.get("bodies", 0),
		info.get("coordinates", 0), info.get("muscles", 0), info.get("markers", 0)]

func _on_model_selected(index):
	var model_path = model_list.get_item_metadata(index)
	path_edit.text = model_path

func _on_export_button_pressed():
	var file_dialog = FileDialog.new()
	file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	file_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	file_dialog.filters = ["*.json ; JSON Files"]
	
	add_child(file_dialog)
	file_dialog.popup_centered(Vector2(800, 600))
	
	file_dialog.file_selected.connect(func(path):
		status_label.text = "Exporting model..."
		var success = opensim_handler.export_model_to_godot(path)
		if success:
			status_label.text = "Model exported to: " + path
		file_dialog.queue_free()
	)

func _on_settings_button_pressed():
	var dialog = AcceptDialog.new()
	dialog.title = "OpenSim Settings"
	
	var vbox = VBoxContainer.new()
	dialog.add_child(vbox)
	
	var executable_label = Label.new()
	executable_label.text = "OpenSim Executable Path:"
	vbox.add_child(executable_label)
	
	var executable_container = HBoxContainer.new()
	vbox.add_child(executable_container)
	
	var executable_edit = LineEdit.new()
	executable_edit.text = opensim_handler.executable_path
	executable_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	executable_container.add_child(executable_edit)
	
	var executable_browse = Button.new()
	executable_browse.text = "Browse"
	executable_container.add_child(executable_browse)
	
	var models_label = Label.new()
	models_label.text = "Models Directory:"
	vbox.add_child(models_label)
	
	var models_container = HBoxContainer.new()
	vbox.add_child(models_container)
	
	var models_edit = LineEdit.new()
	models_edit.text = opensim_handler.models_path
	models_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	models_container.add_child(models_edit)
	
	var models_browse = Button.new()
	models_browse.text = "Browse"
	models_container.add_child(models_browse)
	
	# Add geometry folder setting
	var geometry_label = Label.new()
	geometry_label.text = "Geometry Directory (for mesh files):"
	vbox.add_child(geometry_label)
	
	var geometry_container = HBoxContainer.new()
	vbox.add_child(geometry_container)
	
	var geometry_edit = LineEdit.new()
	geometry_edit.text = opensim_handler.geometry_path
	geometry_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	geometry_container.add_child(geometry_edit)
	
	var geometry_browse = Button.new()
	geometry_browse.text = "Browse"
	geometry_container.add_child(geometry_browse)
	
	executable_browse.pressed.connect(func():
		var file_dialog = FileDialog.new()
		file_dialog.access = FileDialog.ACCESS_FILESYSTEM
		file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		
		add_child(file_dialog)
		file_dialog.popup_centered(Vector2(800, 600))
		
		file_dialog.file_selected.connect(func(path):
			executable_edit.text = path
			file_dialog.queue_free()
		)
	)
	
	models_browse.pressed.connect(func():
		var file_dialog = FileDialog.new()
		file_dialog.access = FileDialog.ACCESS_FILESYSTEM
		file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
		
		add_child(file_dialog)
		file_dialog.popup_centered(Vector2(800, 600))
		
		file_dialog.dir_selected.connect(func(path):
			models_edit.text = path
			file_dialog.queue_free()
		)
	)
	
	geometry_browse.pressed.connect(func():
		var file_dialog = FileDialog.new()
		file_dialog.access = FileDialog.ACCESS_FILESYSTEM
		file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
		
		add_child(file_dialog)
		file_dialog.popup_centered(Vector2(800, 600))
		
		file_dialog.dir_selected.connect(func(path):
			geometry_edit.text = path
			file_dialog.queue_free()
		)
	)
	
	dialog.confirmed.connect(func():
		opensim_handler.executable_path = executable_edit.text
		opensim_handler.models_path = models_edit.text
		opensim_handler.set_geometry_folder(geometry_edit.text)
		opensim_handler.save_settings()
	)
	
	add_child(dialog)
	dialog.popup_centered(Vector2(500, 250))

func _on_error_occurred(message):
	status_label.text = "Error: " + message 
