extends Control
class_name OSimCoordinatePanel

## One slider per model coordinate.
##
## Mirrors coordinate_slider_panel.py in osim_render. The panel never touches the
## scene: it writes coordinate values into ModelManager, which emits
## `coordinate_changed`, and OpenSimScene refreshes itself from that. Playback and
## IK write back into the sliders through `pose_changed`.
##
## Rotational coordinates are shown in degrees (OpenSim stores radians) and
## translational ones in metres, using Coordinate::getMotionType() to tell them
## apart. The lock checkbox pins a coordinate so solvers and playback leave it
## alone.

const LABEL_WIDTH := 150
const VALUE_WIDTH := 70
const LOCK_WIDTH := 24
const MOTION_TYPE_ROTATIONAL := 1

var _rows: Dictionary = {}
## Guards the slider -> model -> signal -> slider feedback loop.
var _suppress_slider_signal: bool = false

var _list: VBoxContainer
var _empty_label: Label


func _ready() -> void:
	_build_chrome()

	EventBus.model_loaded.connect(_on_model_loaded)
	EventBus.model_unloaded.connect(_on_model_unloaded)
	EventBus.pose_changed.connect(_on_pose_changed)

	if ModelManager.has_model():
		rebuild()


func _build_chrome() -> void:
	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	var header := HBoxContainer.new()
	root.add_child(header)

	var title := Label.new()
	title.text = "Coordinates"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)

	var reset := Button.new()
	reset.text = "Reset"
	reset.tooltip_text = "Return every coordinate to its default value"
	reset.pressed.connect(reset_all)
	header.add_child(reset)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)

	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_list)

	_empty_label = Label.new()
	_empty_label.text = "No model loaded."
	_list.add_child(_empty_label)


func _on_model_loaded(_info: Dictionary) -> void:
	rebuild()


func _on_model_unloaded() -> void:
	_clear_rows()
	_empty_label.visible = true


## Rebuild one row per coordinate from the current model.
func rebuild() -> void:
	_clear_rows()

	if not ModelManager.has_model():
		_empty_label.visible = true
		return
	_empty_label.visible = false

	for coord_name in ModelManager.get_coordinate_names():
		var info := ModelManager.get_coordinate_info(coord_name)
		if info.is_empty():
			continue
		_rows[coord_name] = _add_row(coord_name, info)


func _clear_rows() -> void:
	for row in _rows.values():
		(row["container"] as Node).queue_free()
	_rows.clear()


func _add_row(coord_name: String, info: Dictionary) -> Dictionary:
	var row := HBoxContainer.new()
	_list.add_child(row)

	var rotational: bool = ModelManager.get_coordinate_motion_type(coord_name) == MOTION_TYPE_ROTATIONAL

	var name_label := Label.new()
	name_label.text = coord_name
	name_label.custom_minimum_size.x = LABEL_WIDTH
	name_label.tooltip_text = "%s (%s)" % [coord_name, "degrees" if rotational else "metres"]
	name_label.clip_text = true
	row.add_child(name_label)

	var slider := HSlider.new()
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.min_value = _to_display(info["min"], rotational)
	slider.max_value = _to_display(info["max"], rotational)
	# OpenSim ranges are continuous; 1000 steps is smooth without being jittery.
	slider.step = maxf((slider.max_value - slider.min_value) / 1000.0, 0.0001)
	slider.value = _to_display(info["value"], rotational)
	row.add_child(slider)

	var value_label := Label.new()
	value_label.custom_minimum_size.x = VALUE_WIDTH
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(value_label)

	var lock := CheckBox.new()
	lock.custom_minimum_size.x = LOCK_WIDTH
	lock.tooltip_text = "Lock this coordinate (solvers and playback will not move it)"
	lock.button_pressed = info.get("locked", false)
	row.add_child(lock)

	var entry := {
		"container": row,
		"slider": slider,
		"value_label": value_label,
		"lock": lock,
		"rotational": rotational,
	}

	slider.editable = not lock.button_pressed
	_set_value_text(entry, slider.value)

	slider.value_changed.connect(_on_slider_changed.bind(coord_name))
	lock.toggled.connect(_on_lock_toggled.bind(coord_name))

	return entry


## Radians are the OpenSim storage unit; degrees are friendlier in a slider.
func _to_display(value: float, rotational: bool) -> float:
	return rad_to_deg(value) if rotational else value


func _to_model(value: float, rotational: bool) -> float:
	return deg_to_rad(value) if rotational else value


func _set_value_text(entry: Dictionary, display_value: float) -> void:
	var suffix: String = "°" if entry["rotational"] else " m"
	(entry["value_label"] as Label).text = "%.2f%s" % [display_value, suffix]


func _on_lock_toggled(pressed: bool, coord_name: String) -> void:
	ModelManager.set_coordinate_locked(coord_name, pressed)
	var entry: Dictionary = _rows.get(coord_name, {})
	if not entry.is_empty():
		(entry["slider"] as HSlider).editable = not pressed


func _on_slider_changed(value: float, coord_name: String) -> void:
	if _suppress_slider_signal:
		return
	var entry: Dictionary = _rows.get(coord_name, {})
	if entry.is_empty():
		return
	_set_value_text(entry, value)
	# Emits coordinate_changed; OpenSimScene picks it up and refreshes.
	ModelManager.set_coordinate_value(coord_name, _to_model(value, entry["rotational"]))


## Sync sliders to the model without re-driving it -- used after playback frames
## and IK solves.
func sync_from_model() -> void:
	if not ModelManager.has_model():
		return
	_suppress_slider_signal = true
	for coord_name in _rows:
		var entry: Dictionary = _rows[coord_name]
		var display := _to_display(
			ModelManager.get_coordinate_value(coord_name), entry["rotational"])
		(entry["slider"] as HSlider).value = display
		_set_value_text(entry, display)
	_suppress_slider_signal = false


func _on_pose_changed(_values: Dictionary, _marker_error: float) -> void:
	sync_from_model()


func reset_all() -> void:
	if not ModelManager.has_model():
		return
	var defaults := {}
	for coord_name in ModelManager.get_coordinate_names():
		var info := ModelManager.get_coordinate_info(coord_name)
		if not info.is_empty():
			defaults[coord_name] = info["default"]
	ModelManager.apply_coordinates(defaults)
	sync_from_model()
	EventBus.pose_changed.emit(defaults, 0.0)
