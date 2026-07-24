extends Tree
## Category -> item tree over the loaded model (bodies, joints, markers,
## muscles, coordinates). Selecting an item broadcasts
## EventBus.selection_changed; selections made elsewhere (viewport picking)
## are reflected back into the tree without re-emitting.

## Guards the select -> signal -> select feedback loop.
var _suppress_selection := false
## kind -> {item_name: TreeItem}
var _items: Dictionary = {}


func _ready() -> void:
	hide_root = true
	item_selected.connect(_on_item_selected)
	EventBus.model_loaded.connect(_on_model_loaded)
	EventBus.model_unloaded.connect(clear)
	EventBus.selection_changed.connect(_on_external_selection)
	if ModelManager.has_model():
		rebuild()


func _on_model_loaded(_info: Dictionary) -> void:
	rebuild()


func rebuild() -> void:
	clear()
	_items.clear()

	# Drag-rig markers are solver internals, not model content.
	var markers := PackedStringArray()
	for marker_name in ModelManager.get_marker_names():
		if not marker_name.begins_with("__drag_"):
			markers.append(marker_name)

	var root := create_item()
	_add_category("Bodies", "body", ModelManager.get_body_names(), root)
	_add_category("Joints", "joint", ModelManager.get_joint_names(), root)
	_add_category("Markers", "marker", markers, root)
	_add_category("Muscles", "muscle", ModelManager.get_muscle_names(), root)
	_add_category("Coordinates", "coordinate", ModelManager.get_coordinate_names(), root)


func _add_category(title: String, kind: String, names: PackedStringArray, root: TreeItem) -> void:
	var category := create_item(root)
	category.set_text(0, "%s (%d)" % [title, names.size()])
	category.set_selectable(0, false)
	category.collapsed = names.is_empty()

	_items[kind] = {}
	for item_name in names:
		var item := create_item(category)
		item.set_text(0, item_name)
		item.set_metadata(0, {"kind": kind, "name": item_name})
		_items[kind][item_name] = item


func _on_item_selected() -> void:
	if _suppress_selection:
		return
	var meta = get_selected().get_metadata(0)
	if meta is Dictionary:
		EventBus.selection_changed.emit(meta["kind"], meta["name"])


func _on_external_selection(kind: String, item_name: String) -> void:
	# An empty selection is a deselect -- clear the tree's highlighted row.
	if kind.is_empty():
		if get_selected() != null:
			_suppress_selection = true
			deselect_all()
			_suppress_selection = false
		return
	var item: TreeItem = _items.get(kind, {}).get(item_name)
	if item == null or item == get_selected():
		return
	_suppress_selection = true
	item.get_parent().collapsed = false
	item.select(0)
	scroll_to_item(item)
	_suppress_selection = false
