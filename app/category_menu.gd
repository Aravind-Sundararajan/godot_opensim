extends MenuButton
class_name OSimCategoryMenu

## A toolbar button for one display category, with a dropdown listing every
## element in it. Replaces the flat all-or-nothing CheckButton.
##
## The anatomy is deliberately the same as osim_render's: Show All / Hide All /
## separator / a search box once the list gets long / one checkable entry per
## item, naturally sorted. That app is the reference users are coming from, and
## its dropdowns are visibility-only -- no colours or sizes hide in here.

signal category_toggled(category: String, visible: bool)
signal item_toggled(category: String, item: String, visible: bool)

## Above this many items the popup grows a filter box. Below it, a search field
## is just noise -- Arm26's six muscles never need one, a gait model's eighty do.
const SEARCH_THRESHOLD := 50

const ID_SHOW_ALL := 0
const ID_HIDE_ALL := 1
## Item ids start here so they never collide with the two commands above.
const ID_ITEM_BASE := 10

var category := ""

## Forces discover their items only after the category has been shown and a
## frame computed (the item list is the per-frame force records, not something
## known at build). For such a category an empty list must NOT disable the
## button -- otherwise it can never be turned on to populate itself, which is the
## catch-22 that left Forces permanently greyed out. The dropdown refreshes its
## items when it opens (see the app wiring its about_to_popup).
var lazy_items := false

var _items: PackedStringArray = PackedStringArray()
var _hidden: Dictionary = {}
var _category_visible := true
var _filter := ""
var _base_text := ""

## Long lists get a PopupPanel with a filter box instead of the bare PopupMenu.
## A PopupMenu cannot host a LineEdit, so past SEARCH_THRESHOLD the button swaps
## the whole dropdown for its own panel (built lazily in _ensure_search_panel).
var _search_panel: PopupPanel
var _search_edit: LineEdit
var _search_list: VBoxContainer


func setup(category_name: String, label: String) -> void:
	category = category_name
	_base_text = label
	text = label
	toggle_mode = false
	get_popup().id_pressed.connect(_on_id_pressed)
	_rebuild_popup()
	_update_label()


func set_items(names: PackedStringArray) -> void:
	var sorted := Array(names)
	sorted.sort_custom(_natural_less)
	_items = PackedStringArray(sorted)
	_rebuild_popup()
	_update_label()


## "muscle2" before "muscle10". A plain string sort puts 10 first, which reads as
## broken the moment a model numbers anything past nine.
static func _natural_less(a: String, b: String) -> bool:
	var ai := 0
	var bi := 0
	while ai < a.length() and bi < b.length():
		var ac := a[ai]
		var bc := b[bi]
		if ac.is_valid_int() and bc.is_valid_int():
			var a_start := ai
			var b_start := bi
			while ai < a.length() and a[ai].is_valid_int():
				ai += 1
			while bi < b.length() and b[bi].is_valid_int():
				bi += 1
			var a_num := int(a.substr(a_start, ai - a_start))
			var b_num := int(b.substr(b_start, bi - b_start))
			if a_num != b_num:
				return a_num < b_num
		else:
			if ac.to_lower() != bc.to_lower():
				return ac.to_lower() < bc.to_lower()
			ai += 1
			bi += 1
	return a.length() < b.length()


func _rebuild_popup() -> void:
	var popup := get_popup()
	popup.clear()

	if _items.is_empty():
		# A lazily-populated category stays clickable so it can be toggled on;
		# a genuinely empty one (a model with no muscles, say) is disabled to
		# show there is nothing to see.
		popup.add_item("Toggle on to populate" if lazy_items else "No items")
		popup.set_item_disabled(popup.get_item_count() - 1, true)
		disabled = not lazy_items
		return
	disabled = false

	popup.add_item("Show All", ID_SHOW_ALL)
	popup.add_item("Hide All", ID_HIDE_ALL)
	popup.add_separator()

	for i in _items.size():
		var item := _items[i]
		if not _filter.is_empty() and not _filter.to_lower() in item.to_lower():
			continue
		popup.add_check_item(item, ID_ITEM_BASE + i)
		popup.set_item_checked(popup.get_item_count() - 1, not _hidden.has(item))


func _on_id_pressed(id: int) -> void:
	if id == ID_SHOW_ALL or id == ID_HIDE_ALL:
		_set_all(id == ID_SHOW_ALL)
		return

	var index := id - ID_ITEM_BASE
	if index < 0 or index >= _items.size():
		return
	_toggle_item(_items[index], _hidden.has(_items[index]))


func _set_all(visible_: bool) -> void:
	for item in _items:
		_set_hidden(item, not visible_)
		item_toggled.emit(category, item, visible_)
	if visible_ and not _category_visible:
		_set_category(true)
	_rebuild_popup()
	_update_label()


func _toggle_item(name: String, now_visible: bool) -> void:
	_set_hidden(name, not now_visible)
	# Turning an item back on with the whole category hidden should show it,
	# otherwise the click looks like it did nothing.
	if now_visible and not _category_visible:
		_set_category(true)
	item_toggled.emit(category, name, now_visible)
	_rebuild_popup()
	_update_label()


func _set_hidden(item: String, hidden: bool) -> void:
	if hidden:
		_hidden[item] = true
	else:
		_hidden.erase(item)


func _set_category(visible_: bool) -> void:
	_category_visible = visible_
	category_toggled.emit(category, visible_)
	_update_label()


## Clicking the state icon toggles the whole category; clicking anywhere else
## opens the list. The icon is the visible target for it -- the earlier version
## reserved a strip on the right for this, but MenuButton draws no dropdown
## arrow, so that hit region was invisible and undiscoverable.
func _gui_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton) or not event.pressed:
		return
	if event.button_index != MOUSE_BUTTON_LEFT:
		return
	if event.position.x > float(ICON_SIZE) + 10.0:
		# Past the threshold the bare PopupMenu is the wrong tool -- swallow the
		# click that would open it and show the filterable panel instead.
		if uses_search():
			accept_event()
			_open_search_panel()
		return
	accept_event()
	_set_category(not _category_visible)


func set_category_visible(visible_: bool) -> void:
	_category_visible = visible_
	_update_label()


## Tri-state feedback, drawn as an icon rather than written into the label.
##
## This used to append a Unicode circle (U+25CF / U+25CB / U+25D0) to the text.
## Those glyphs exist in a desktop system font but not in the font Godot bundles
## into the web export, and the web build has no system fallback to reach for --
## so every toolbar button showed a tofu box. Generating the pixels ourselves is
## the only version that is guaranteed to look the same on every target.
func _update_label() -> void:
	var shown := _items.size() - _hidden.size()
	if not _category_visible or shown == 0:
		icon = _state_icon(State.OFF)
	elif _hidden.is_empty():
		icon = _state_icon(State.ON)
	else:
		icon = _state_icon(State.PARTIAL)


enum State { OFF, PARTIAL, ON }

const ICON_SIZE := 14
const ICON_ON := Color(0.45, 0.82, 0.42)
const ICON_OFF := Color(0.58, 0.60, 0.65)

## Shared across every category button -- three little textures total.
static var _icon_cache: Dictionary = {}


static func _state_icon(state: int) -> Texture2D:
	if _icon_cache.has(state):
		return _icon_cache[state]

	var image := Image.create(ICON_SIZE, ICON_SIZE, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))

	var centre := Vector2(ICON_SIZE - 1, ICON_SIZE - 1) * 0.5
	var outer := ICON_SIZE * 0.40
	var tint := ICON_OFF if state == State.OFF else ICON_ON

	for y in ICON_SIZE:
		for x in ICON_SIZE:
			var distance := Vector2(x, y).distance_to(centre)
			# Soft one-pixel falloff, so the circle does not look stair-stepped
			# at this size.
			var ring := clampf(1.0 - absf(distance - outer + 0.5) / 1.2, 0.0, 1.0)
			var fill := clampf(outer - 0.8 - distance, 0.0, 1.0)
			var alpha := ring
			match state:
				State.ON:
					alpha = maxf(ring, fill)
				State.PARTIAL:
					# Ring plus a small centre dot: reads as "some of these".
					alpha = maxf(ring, clampf(outer * 0.45 - distance, 0.0, 1.0))
			if alpha > 0.0:
				image.set_pixel(x, y, Color(tint, alpha))

	var texture := ImageTexture.create_from_image(image)
	_icon_cache[state] = texture
	return texture


func set_filter(filter: String) -> void:
	_filter = filter
	_rebuild_popup()
	if _search_list != null:
		_rebuild_search_list()


func uses_search() -> bool:
	return _items.size() > SEARCH_THRESHOLD


## -- Search panel (long lists only) --------------------------------------

func _open_search_panel() -> void:
	_ensure_search_panel()
	_search_edit.text = _filter
	_rebuild_search_list()
	var below := get_screen_position() + Vector2(0.0, size.y)
	_search_panel.popup(Rect2i(Vector2i(below), Vector2i(0, 0)))
	_search_edit.grab_focus()
	_search_edit.select_all()


func _ensure_search_panel() -> void:
	if _search_panel != null:
		return

	_search_panel = PopupPanel.new()
	add_child(_search_panel)

	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(240, 0)
	_search_panel.add_child(box)

	_search_edit = LineEdit.new()
	_search_edit.placeholder_text = "Filter..."
	_search_edit.clear_button_enabled = true
	_search_edit.text_changed.connect(set_filter)
	box.add_child(_search_edit)

	var commands := HBoxContainer.new()
	box.add_child(commands)
	var show_all := Button.new()
	show_all.text = "Show All"
	show_all.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	show_all.pressed.connect(func():
		_set_all(true)
		_rebuild_search_list())
	commands.add_child(show_all)
	var hide_all := Button.new()
	hide_all.text = "Hide All"
	hide_all.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hide_all.pressed.connect(func():
		_set_all(false)
		_rebuild_search_list())
	commands.add_child(hide_all)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(0, 320)
	box.add_child(scroll)

	_search_list = VBoxContainer.new()
	_search_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_search_list)


## One CheckBox per item passing the filter. Rebuilt wholesale on every filter
## keystroke -- even a gait model's ~80 muscles rebuild in well under a frame.
func _rebuild_search_list() -> void:
	# remove_child before queue_free so the list's child count is correct the
	# same frame -- filtering rebuilds this on every keystroke.
	for child in _search_list.get_children():
		_search_list.remove_child(child)
		child.queue_free()
	for item in _items:
		if not _filter.is_empty() and not _filter.to_lower() in item.to_lower():
			continue
		var check := CheckBox.new()
		check.text = item
		check.button_pressed = not _hidden.has(item)
		check.toggled.connect(func(pressed: bool):
			_toggle_item(item, pressed))
		_search_list.add_child(check)
	if _search_list.get_child_count() == 0:
		var empty := Label.new()
		empty.text = "No matches"
		_search_list.add_child(empty)


func visible_item_count() -> int:
	return _items.size() - _hidden.size()
