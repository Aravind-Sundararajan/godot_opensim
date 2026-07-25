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

## Fits every coordinate name in the bundled models, pin marker included
## ("* subtalar_angle_r" measures 114px); longer ones clip and keep the tooltip.
const LABEL_WIDTH := 120
const VALUE_WIDTH := 70
## Wide enough for a text-free checkbox (its style margins plus a 16px tick), so
## the boxes and their column headers line up exactly.
const LOCK_WIDTH := 28
## The slider is the column that absorbs the panel's spare width, so it is also
## the one that gets squeezed first -- and a slider a few pixels wide is a
## decoration, not a control. This floor is what stops that, and together with
## the other column widths it is what the panel reports as its minimum.
const SLIDER_MIN_WIDTH := 48
const MOTION_TYPE_ROTATIONAL := 1

## A pin was toggled via the row context menu. Pinned coordinates are meant to
## be held fixed by IK drag-to-pose (see OSimDragPoseController.pinned_coordinates).
signal pin_toggled(coordinate_name: String, pinned: bool)

var _rows: Dictionary = {}
## Guards the slider -> model -> signal -> slider feedback loop.
var _suppress_slider_signal: bool = false
## coordinate_name -> true for rows pinned via the context menu.
var _pinned: Dictionary = {}

var _root: VBoxContainer
var _list: VBoxContainer
var _scroll: ScrollContainer
var _empty_label: Label
var _column_header: HBoxContainer
## Wraps the column header so it can be inset by the scrollbar's width.
var _header_frame: MarginContainer
var _pin_menu: PopupMenu
var _pin_menu_coord: String = ""


func _ready() -> void:
	_build_chrome()

	EventBus.model_loaded.connect(_on_model_loaded)
	EventBus.model_unloaded.connect(_on_model_unloaded)
	EventBus.pose_changed.connect(_on_pose_changed)

	if ModelManager.has_model():
		rebuild()


func _build_chrome() -> void:
	_root = VBoxContainer.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	# An anchored child does not push its minimum size back onto its parent, so
	# without this nothing upstream ever hears how wide a row has to be.
	_root.minimum_size_changed.connect(update_minimum_size)
	add_child(_root)

	var header := HBoxContainer.new()
	_root.add_child(header)

	var title := Label.new()
	title.text = "Coordinates"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)

	var reset := Button.new()
	reset.text = "Reset"
	reset.tooltip_text = "Return every coordinate to its default value"
	reset.pressed.connect(reset_all)
	header.add_child(reset)

	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED

	# Sits outside the scroll area so the column names stay put while the list
	# scrolls. It only shows once there are rows to label.
	_column_header = _build_column_header()
	_header_frame = MarginContainer.new()
	_header_frame.visible = false
	_header_frame.add_child(_column_header)
	_root.add_child(_header_frame)
	_root.add_child(_scroll)

	_scroll.get_v_scroll_bar().visibility_changed.connect(_sync_header_inset)
	_sync_header_inset()

	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_list)

	_empty_label = Label.new()
	_empty_label.text = "No model loaded."
	_list.add_child(_empty_label)

	_pin_menu = PopupMenu.new()
	_pin_menu.add_check_item("Pin during drag-to-pose")
	_pin_menu.id_pressed.connect(_on_pin_menu_pressed)
	add_child(_pin_menu)


## What the dock has to give this panel for a row to fit: the columns, their
## separations and -- once the list is long enough to scroll -- the scrollbar.
##
## Without it the panel reported nothing, the right dock kept whatever width it
## had been given, and every row overflowed past it: the Reset button rendered
## as "Re" and the rightmost checkbox column fell off the window edge. A split
## container will not shrink a child below its minimum, so reporting one is what
## holds the dock open -- including for a returning visitor whose saved
## `right_dock_split` is narrower than this build needs.
func _get_minimum_size() -> Vector2:
	return Vector2.ZERO if _root == null else _root.get_combined_minimum_size()


## The scrollbar takes its width out of the rows inside the scroll area but not
## out of the header above it. Inset the header by the same amount so L and C
## stay over their checkboxes, and so the panel's minimum covers a full row plus
## the bar rather than a row alone.
func _sync_header_inset() -> void:
	var bar := _scroll.get_v_scroll_bar()
	_header_frame.add_theme_constant_override(
		"margin_right", int(bar.get_combined_minimum_size().x) if bar.visible else 0)


func _on_model_loaded(_info: Dictionary) -> void:
	rebuild()


func _on_model_unloaded() -> void:
	_clear_rows()
	_empty_label.visible = true
	_header_frame.visible = false


## Rebuild one row per coordinate from the current model.
func rebuild() -> void:
	_clear_rows()
	_pinned.clear()

	if not ModelManager.has_model():
		_empty_label.visible = true
		_header_frame.visible = false
		return
	_empty_label.visible = false
	_header_frame.visible = true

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
	name_label.tooltip_text = "%s (%s) -- right-click to pin" % [
		coord_name, "degrees" if rotational else "metres"]
	name_label.clip_text = true
	# Labels ignore the mouse by default; the pin menu needs the right-click.
	name_label.mouse_filter = Control.MOUSE_FILTER_STOP
	name_label.gui_input.connect(_on_row_gui_input.bind(coord_name))
	row.add_child(name_label)

	var slider := HSlider.new()
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.custom_minimum_size.x = SLIDER_MIN_WIDTH
	slider.min_value = _to_display(info["min"], rotational)
	slider.max_value = _to_display(info["max"], rotational)
	# OpenSim ranges are continuous; 1000 steps is smooth without being jittery.
	slider.step = maxf((slider.max_value - slider.min_value) / 1000.0, 0.0001)
	slider.value = _to_display(info["value"], rotational)
	row.add_child(slider)

	# Read-only until double-clicked, then a real text field: commit on Enter or
	# focus-out, cancel on Escape, clamp to the coordinate's range. Mirrors
	# osim_render's editable value cells.
	var value_edit := LineEdit.new()
	value_edit.custom_minimum_size.x = VALUE_WIDTH
	value_edit.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_edit.editable = false
	value_edit.flat = true
	value_edit.focus_mode = Control.FOCUS_CLICK
	value_edit.tooltip_text = "Double-click to type a value"
	row.add_child(value_edit)

	# The L and C meanings live in the column header, not on every row: a
	# one-letter label beside a checkbox is cramped at any density, and it made
	# each box a different width, since Godot only reserves the icon-to-text
	# separation for some of them.
	var lock := _make_column_box(
		"Lock this coordinate (solvers and playback will not move it)",
		info.get("locked", false))
	row.add_child(lock)

	var clamp_box := _make_column_box(
		"Clamp this coordinate to its range (bounds IK solutions)",
		info.get("clamped", false))
	row.add_child(clamp_box)

	var entry := {
		"container": row,
		"slider": slider,
		"value_edit": value_edit,
		"lock": lock,
		"clamp": clamp_box,
		"rotational": rotational,
		"name_label": name_label,
	}

	slider.editable = not lock.button_pressed
	_set_value_text(entry, slider.value)

	slider.value_changed.connect(_on_slider_changed.bind(coord_name))
	lock.toggled.connect(_on_lock_toggled.bind(coord_name))
	clamp_box.toggled.connect(_on_clamp_toggled.bind(coord_name))
	value_edit.gui_input.connect(_on_value_gui_input.bind(coord_name))
	value_edit.text_submitted.connect(
		func(_text: String): _commit_value_edit(coord_name))
	value_edit.focus_exited.connect(_commit_value_edit.bind(coord_name))

	return entry


## A bare checkbox sized to the L/C column. Text-free, so every row's boxes are
## the same width and line up under their header.
func _make_column_box(tooltip: String, pressed: bool) -> CheckBox:
	var box := CheckBox.new()
	box.custom_minimum_size.x = LOCK_WIDTH
	box.tooltip_text = tooltip
	box.button_pressed = pressed
	return box


## Header naming the two checkbox columns, aligned over them by mirroring the
## row layout: name, slider, value, then one label per column.
func _build_column_header() -> HBoxContainer:
	var header := HBoxContainer.new()

	var spacer := Control.new()
	spacer.custom_minimum_size.x = LABEL_WIDTH
	header.add_child(spacer)

	var stretch := Control.new()
	stretch.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stretch.custom_minimum_size.x = SLIDER_MIN_WIDTH
	header.add_child(stretch)

	var value_spacer := Control.new()
	value_spacer.custom_minimum_size.x = VALUE_WIDTH
	header.add_child(value_spacer)

	for column in [
		["L", "Lock: solvers and playback leave this coordinate alone"],
		["C", "Clamp: bound this coordinate to its range"],
	]:
		var label := Label.new()
		label.text = column[0]
		label.tooltip_text = column[1]
		label.custom_minimum_size.x = LOCK_WIDTH
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.mouse_filter = Control.MOUSE_FILTER_STOP
		header.add_child(label)

	return header


## Radians are the OpenSim storage unit; degrees are friendlier in a slider.
func _to_display(value: float, rotational: bool) -> float:
	return rad_to_deg(value) if rotational else value


func _to_model(value: float, rotational: bool) -> float:
	return deg_to_rad(value) if rotational else value


func _set_value_text(entry: Dictionary, display_value: float) -> void:
	var suffix: String = "°" if entry["rotational"] else " m"
	(entry["value_edit"] as LineEdit).text = "%.2f%s" % [display_value, suffix]


## Double-click arms the field for typing; every other event is the LineEdit's
## own business. Escape restores the display without touching the model.
func _on_value_gui_input(event: InputEvent, coord_name: String) -> void:
	var entry: Dictionary = _rows.get(coord_name, {})
	if entry.is_empty():
		return
	var edit := entry["value_edit"] as LineEdit
	if event is InputEventMouseButton and event.pressed and event.double_click \
			and event.button_index == MOUSE_BUTTON_LEFT:
		_begin_value_edit(entry)
	elif event is InputEventKey and event.pressed and edit.editable \
			and event.keycode == KEY_ESCAPE:
		edit.accept_event()
		_cancel_value_edit(entry)


func _begin_value_edit(entry: Dictionary) -> void:
	var slider := entry["slider"] as HSlider
	# A locked coordinate's slider is frozen; typing must not sneak past it.
	if not slider.editable:
		return
	var edit := entry["value_edit"] as LineEdit
	edit.editable = true
	# Show the bare number, not "12.00°" -- what is selected is what you retype.
	edit.text = "%.2f" % slider.value
	edit.select_all()
	edit.grab_focus()


func _commit_value_edit(coord_name: String) -> void:
	var entry: Dictionary = _rows.get(coord_name, {})
	if entry.is_empty():
		return
	var edit := entry["value_edit"] as LineEdit
	# Also the landing site for the focus_exited after a commit or cancel has
	# already put the field back to read-only -- nothing left to do then.
	if not edit.editable:
		return
	var slider := entry["slider"] as HSlider
	var value := clampf(edit.text.to_float(), slider.min_value, slider.max_value)
	edit.editable = false
	# Route through the slider so the model write follows the exact path a drag
	# takes. The unconditional refresh covers typed values that quantize to the
	# slider's current step and therefore emit no value_changed.
	slider.value = value
	_set_value_text(entry, slider.value)
	edit.release_focus()


func _cancel_value_edit(entry: Dictionary) -> void:
	var edit := entry["value_edit"] as LineEdit
	edit.editable = false
	_set_value_text(entry, (entry["slider"] as HSlider).value)
	edit.release_focus()


func _on_clamp_toggled(pressed: bool, coord_name: String) -> void:
	ModelManager.set_coordinate_clamped(coord_name, pressed)


func _on_row_gui_input(event: InputEvent, coord_name: String) -> void:
	if event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_RIGHT:
		_pin_menu_coord = coord_name
		_pin_menu.set_item_checked(0, _pinned.get(coord_name, false))
		_pin_menu.popup(Rect2i(Vector2i(get_screen_position() + get_local_mouse_position()), Vector2i.ZERO))


func _on_pin_menu_pressed(_id: int) -> void:
	set_coordinate_pinned(_pin_menu_coord, not _pinned.get(_pin_menu_coord, false))


func set_coordinate_pinned(coord_name: String, pinned: bool) -> void:
	if pinned:
		_pinned[coord_name] = true
	else:
		_pinned.erase(coord_name)
	var entry: Dictionary = _rows.get(coord_name, {})
	if not entry.is_empty():
		var label := entry["name_label"] as Label
		label.text = ("* " + coord_name) if pinned else coord_name
	pin_toggled.emit(coord_name, pinned)


func get_pinned_coordinates() -> PackedStringArray:
	var result := PackedStringArray()
	for coord_name in _pinned:
		result.append(coord_name)
	return result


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
