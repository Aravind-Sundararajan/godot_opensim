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

var _items: PackedStringArray = PackedStringArray()
var _hidden: Dictionary = {}
var _category_visible := true
var _filter := ""
var _base_text := ""


func setup(category_name: String, label: String) -> void:
	category = category_name
	_base_text = label
	text = label
	toggle_mode = false
	# Clicking the button body toggles the whole category; the arrow opens the
	# list. Godot has no split-button, so the popup is opened manually from the
	# arrow region only (see _gui_input).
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
		popup.add_item("No items")
		popup.set_item_disabled(popup.get_item_count() - 1, true)
		disabled = true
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
		var visible_ := id == ID_SHOW_ALL
		for item in _items:
			_set_hidden(item, not visible_)
			item_toggled.emit(category, item, visible_)
		if visible_ and not _category_visible:
			_set_category(true)
		_rebuild_popup()
		_update_label()
		return

	var index := id - ID_ITEM_BASE
	if index < 0 or index >= _items.size():
		return
	var name := _items[index]
	var now_visible := _hidden.has(name)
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


## Clicking the label toggles the whole category: all on -> all off, otherwise
## turn everything on. The arrow still opens the list.
func _gui_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton) or not event.pressed:
		return
	if event.button_index != MOUSE_BUTTON_LEFT:
		return
	# Right-hand strip is the dropdown arrow; leave it to MenuButton.
	if event.position.x > size.x - 22.0:
		return
	accept_event()
	_set_category(not _category_visible)


func set_category_visible(visible_: bool) -> void:
	_category_visible = visible_
	_update_label()


## Tri-state feedback in the label: a category that is on but partly filtered
## reads differently from one that is fully on or fully off.
func _update_label() -> void:
	var shown := _items.size() - _hidden.size()
	if not _category_visible or shown == 0:
		text = "%s  ○" % _base_text
	elif _hidden.is_empty():
		text = "%s  ●" % _base_text
	else:
		text = "%s  ◐" % _base_text


func set_filter(filter: String) -> void:
	_filter = filter
	_rebuild_popup()


func uses_search() -> bool:
	return _items.size() > SEARCH_THRESHOLD


func visible_item_count() -> int:
	return _items.size() - _hidden.size()
