extends Window
class_name OSimAppearancePanel

## Background / Floor / Lighting / Rendering controls for the viewport.
##
## A floating window rather than another dock: the shell is already three panes
## wide (outliner | viewport | coordinates + inspector) and appearance is
## something you set occasionally, not something you watch.
##
## Every control writes a field on OSimViewSettings and calls apply(). Nothing
## here touches the Environment, the lights or the floor -- that is the whole
## point of the presentation seam, and it is what lets the headless suite assert
## appearance without ever opening this window.

## Emitted when the user picks a named preset, so the app can persist the choice.
signal preset_selected(preset_name: String)

## Overridable categories, in the order the toolbar shows them. Forces are
## absent by design -- see OpenSimScene.apply_category_appearance.
const CATEGORY_ORDER := [
	OpenSimScene.CATEGORY_BODIES, OpenSimScene.CATEGORY_JOINTS,
	OpenSimScene.CATEGORY_MARKERS, OpenSimScene.CATEGORY_MUSCLES,
	OpenSimScene.CATEGORY_FRAMES, OpenSimScene.CATEGORY_PATH_POINTS,
	OpenSimScene.CATEGORY_WRAP, OpenSimScene.CATEGORY_CONTACTS,
	OpenSimScene.CATEGORY_MASS_CENTERS,
]

var _presentation: OSimScenePresentation
var _preset_picker: OptionButton
var _category_picker: OptionButton
## Controls that mirror settings fields; rebuilt into on a preset change.
var _refreshers: Array[Callable] = []
var _applying := false


func setup(presentation: OSimScenePresentation) -> void:
	_presentation = presentation
	_build()
	refresh()


func _settings() -> OSimViewSettings:
	return _presentation.settings


func _build() -> void:
	title = "Appearance"
	size = Vector2i(360, 620)
	unresizable = false
	close_requested.connect(hide)

	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)

	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 6)
	scroll.add_child(column)

	_build_presets(column)
	_build_categories(column)
	_build_background(column)
	_build_floor(column)
	_build_lighting(column)
	_build_rendering(column)


func _build_presets(parent: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Preset"
	label.custom_minimum_size.x = 110
	row.add_child(label)

	_preset_picker = OptionButton.new()
	_preset_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for preset_name in OSimViewPresets.NAMES:
		_preset_picker.add_item(preset_name)
	_preset_picker.item_selected.connect(func(index: int):
		if _applying:
			return
		var chosen: String = OSimViewPresets.NAMES[index]
		_presentation.settings = OSimViewPresets.make(chosen)
		_presentation.apply()
		refresh()
		preset_selected.emit(chosen))
	row.add_child(_preset_picker)
	parent.add_child(row)


## Colour / opacity / size for one display category at a time. A picker rather
## than a section per category: there are ten of them, and a user is tuning one.
##
## The scene owns the actual materials (OpenSimScene.apply_category_appearance);
## these controls only write OSimViewSettings.category_appearance, so the whole
## feature is assertable without opening this window.
func _build_categories(parent: VBoxContainer) -> void:
	_section(parent, "Categories")

	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Category"
	label.custom_minimum_size.x = 110
	row.add_child(label)
	_category_picker = OptionButton.new()
	_category_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for category in CATEGORY_ORDER:
		_category_picker.add_item(category)
	_category_picker.item_selected.connect(func(_index: int): refresh())
	row.add_child(_category_picker)
	parent.add_child(row)

	_color_row(parent, "Colour",
		func(): return _category_field("color", _category_base_color()),
		func(c): _set_category_field("color", c))
	_slider_row(parent, "Opacity", 0.05, 1.0, 0.05,
		func(): return _category_field("opacity", 1.0),
		func(v): _set_category_field("opacity", v))
	_slider_row(parent, "Size", 0.25, 4.0, 0.05,
		func(): return _category_field("size", 1.0),
		func(v): _set_category_field("size", v))

	var reset := Button.new()
	reset.text = "Reset this category"
	reset.tooltip_text = "Drop every override, returning the category to its built-in look"
	reset.pressed.connect(func():
		_settings().category_appearance.erase(_selected_category())
		_presentation.apply()
		refresh())
	parent.add_child(reset)

	var note := Label.new()
	note.text = ("Size applies to marker-like categories only. Forces share one\n"
		+ "MultiMesh coloured by magnitude, so they take no override.")
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.modulate = Color(1, 1, 1, 0.55)
	parent.add_child(note)


func _selected_category() -> String:
	if _category_picker == null or _category_picker.selected < 0:
		return CATEGORY_ORDER[0]
	return CATEGORY_ORDER[_category_picker.selected]


func _category_field(key: String, fallback):
	return _settings().category_override(_selected_category()).get(key, fallback)


## What the category currently looks like with no override, so the picker opens
## on the real colour rather than a stand-in.
func _category_base_color() -> Color:
	if _presentation.scene == null:
		return Color.WHITE
	return _presentation.scene.get_category_base_color(_selected_category())


func _set_category_field(key: String, value) -> void:
	_settings().set_category_override(_selected_category(), key, value)


func _build_background(parent: VBoxContainer) -> void:
	_section(parent, "Background")
	_enum_row(parent, "Mode", ["Solid", "Gradient"],
		func(): return int(_settings().background_mode),
		func(v): _settings().background_mode = v)
	_color_row(parent, "Solid colour",
		func(): return _settings().background_color,
		func(c): _settings().background_color = c)
	_color_row(parent, "Gradient top",
		func(): return _settings().background_top,
		func(c): _settings().background_top = c)
	_color_row(parent, "Gradient bottom",
		func(): return _settings().background_bottom,
		func(c): _settings().background_bottom = c)


func _build_floor(parent: VBoxContainer) -> void:
	_section(parent, "Floor")
	_check_row(parent, "Visible",
		func(): return _settings().floor_visible,
		func(v): _settings().floor_visible = v)
	_enum_row(parent, "Style", ["Grid", "Checker", "Solid"],
		func(): return int(_settings().floor_style),
		func(v): _settings().floor_style = v)
	_enum_row(parent, "Placement", ["Under model", "Ground (y=0)", "Manual"],
		func(): return int(_settings().floor_placement),
		func(v): _settings().floor_placement = v)
	_slider_row(parent, "Manual height", -2.0, 2.0, 0.01,
		func(): return _settings().floor_height,
		func(v): _settings().floor_height = v)
	_color_row(parent, "Colour",
		func(): return _settings().floor_color,
		func(c): _settings().floor_color = c)
	_color_row(parent, "Line colour",
		func(): return _settings().floor_line_color,
		func(c): _settings().floor_line_color = c)
	_slider_row(parent, "Cell size (m)", 0.02, 1.0, 0.01,
		func(): return _settings().floor_cell,
		func(v): _settings().floor_cell = v)
	_slider_row(parent, "Major every", 2.0, 20.0, 1.0,
		func(): return _settings().floor_major_every,
		func(v): _settings().floor_major_every = v)
	_slider_row(parent, "Fade start (m)", 0.0, 20.0, 0.1,
		func(): return _settings().floor_fade_start,
		func(v): _settings().floor_fade_start = v)
	_slider_row(parent, "Fade end (m)", 1.0, 60.0, 0.5,
		func(): return _settings().floor_fade_end,
		func(v): _settings().floor_fade_end = v)


func _build_lighting(parent: VBoxContainer) -> void:
	_section(parent, "Lighting")
	_slider_row(parent, "Key", 0.0, 4.0, 0.05,
		func(): return _settings().key_energy,
		func(v): _settings().key_energy = v)
	_slider_row(parent, "Fill", 0.0, 2.0, 0.05,
		func(): return _settings().fill_energy,
		func(v): _settings().fill_energy = v)
	_slider_row(parent, "Rim", 0.0, 2.0, 0.05,
		func(): return _settings().rim_energy,
		func(v): _settings().rim_energy = v)
	_slider_row(parent, "Key pitch", -89.0, 0.0, 1.0,
		func(): return _settings().key_angle.x,
		func(v): _settings().key_angle.x = v)
	_slider_row(parent, "Key yaw", -180.0, 180.0, 1.0,
		func(): return _settings().key_angle.y,
		func(v): _settings().key_angle.y = v)
	_color_row(parent, "Ambient",
		func(): return _settings().ambient_color,
		func(c): _settings().ambient_color = c)
	_slider_row(parent, "Ambient energy", 0.0, 2.0, 0.05,
		func(): return _settings().ambient_energy,
		func(v): _settings().ambient_energy = v)
	_check_row(parent, "Shadows",
		func(): return _settings().shadows_enabled,
		func(v): _settings().shadows_enabled = v)


func _build_rendering(parent: VBoxContainer) -> void:
	_section(parent, "Rendering")
	_check_row(parent, "Ambient occlusion",
		func(): return _settings().ssao_enabled,
		func(v): _settings().ssao_enabled = v)
	_check_row(parent, "Glow",
		func(): return _settings().glow_enabled,
		func(v): _settings().glow_enabled = v)
	_enum_row(parent, "Tonemap", ["Linear", "Reinhard", "Filmic", "ACES"],
		func(): return _settings().tonemap,
		func(v): _settings().tonemap = v)

	var note := Label.new()
	note.text = ("Ambient occlusion is approximated differently by the web\n"
		+ "renderer. Check these against a web export.")
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.modulate = Color(1, 1, 1, 0.55)
	parent.add_child(note)


# -- Row builders --------------------------------------------------------------
#
# Each takes a getter and a setter so the control and the settings field stay in
# one place, and refresh() can push values back without duplicating the mapping.

func _section(parent: VBoxContainer, text: String) -> void:
	parent.add_child(HSeparator.new())
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 15)
	parent.add_child(label)


func _row(parent: VBoxContainer, text: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = text
	label.custom_minimum_size.x = 110
	row.add_child(label)
	parent.add_child(row)
	return row


func _color_row(parent: VBoxContainer, text: String, getter: Callable,
		setter: Callable) -> void:
	var picker := ColorPickerButton.new()
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.custom_minimum_size.y = 24
	picker.edit_alpha = false
	picker.color_changed.connect(func(color: Color):
		if _applying:
			return
		setter.call(color)
		_presentation.apply())
	_row(parent, text).add_child(picker)
	_refreshers.append(func(): picker.color = getter.call())


func _slider_row(parent: VBoxContainer, text: String, low: float, high: float,
		step: float, getter: Callable, setter: Callable) -> void:
	var row := _row(parent, text)
	var slider := HSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.step = step
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var readout := Label.new()
	readout.custom_minimum_size.x = 46
	readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	slider.value_changed.connect(func(value: float):
		readout.text = "%.2f" % value
		if _applying:
			return
		setter.call(value)
		_presentation.apply())
	row.add_child(slider)
	row.add_child(readout)
	_refreshers.append(func():
		slider.value = getter.call()
		readout.text = "%.2f" % slider.value)


func _check_row(parent: VBoxContainer, text: String, getter: Callable,
		setter: Callable) -> void:
	var box := CheckBox.new()
	box.toggled.connect(func(pressed: bool):
		if _applying:
			return
		setter.call(pressed)
		_presentation.apply())
	_row(parent, text).add_child(box)
	_refreshers.append(func(): box.button_pressed = getter.call())


func _enum_row(parent: VBoxContainer, text: String, options: Array,
		getter: Callable, setter: Callable) -> void:
	var picker := OptionButton.new()
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for option in options:
		picker.add_item(str(option))
	picker.item_selected.connect(func(index: int):
		if _applying:
			return
		setter.call(index)
		_presentation.apply())
	_row(parent, text).add_child(picker)
	_refreshers.append(func(): picker.selected = int(getter.call()))


## Push the current settings back into every control. Guarded so the resulting
## signal storm does not write the values straight back out again.
func refresh() -> void:
	_applying = true
	for refresher in _refreshers:
		refresher.call()
	_applying = false


## Reflect a preset chosen elsewhere (restored from config, say) in the picker.
func select_preset(preset_name: String) -> void:
	var index := OSimViewPresets.NAMES.find(preset_name)
	if index >= 0 and _preset_picker != null:
		_applying = true
		_preset_picker.selected = index
		_applying = false
