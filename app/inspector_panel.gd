extends VBoxContainer
## Details for the currently selected item, driven entirely by
## EventBus.selection_changed. Reads through ModelManager; the optional scene
## reference is only used for display extras (geometry counts, whether
## activation colouring is on).

var _kind := ""
var _item := ""
var _scene: OpenSimScene = null

var _content: Label


func _ready() -> void:
	var title := Label.new()
	title.text = "Inspector"
	add_child(title)

	_content = Label.new()
	_content.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_content.text = "Nothing selected."
	add_child(_content)

	EventBus.selection_changed.connect(_on_selection_changed)
	EventBus.model_unloaded.connect(_clear)
	EventBus.model_loaded.connect(func(_info): _clear())
	# World-space readouts go stale whenever the pose does.
	EventBus.coordinate_changed.connect(func(_n, _v): _refresh())
	EventBus.pose_changed.connect(func(_v, _e): _refresh())
	EventBus.playback_time_changed.connect(func(_t, _f): _refresh())


func set_scene(scene: OpenSimScene) -> void:
	_scene = scene


func _clear() -> void:
	_kind = ""
	_item = ""
	_content.text = "Nothing selected."


func _on_selection_changed(kind: String, item_name: String) -> void:
	_kind = kind
	_item = item_name
	if item_name.is_empty():
		_clear()
		return
	_refresh()


func _refresh() -> void:
	if _kind.is_empty() or not ModelManager.has_model():
		return
	match _kind:
		"body":
			_content.text = _body_text()
		"joint":
			_content.text = _joint_text()
		"marker":
			_content.text = _marker_text()
		"muscle":
			_content.text = _muscle_text()
		"coordinate":
			_content.text = _coordinate_text()


func _body_text() -> String:
	var transform: Transform3D = ModelManager.compute_body_transforms().get(_item, Transform3D())
	var geometry := 0
	if _scene != null:
		var node := _scene.get_body_node(_item)
		if node != null:
			geometry = node.find_children("*", "MeshInstance3D", true, false).size()
	return "Body: %s\n%s\nGeometry meshes: %d" % [_item, _fmt_transform(transform), geometry]


func _joint_text() -> String:
	var transform: Transform3D = ModelManager.compute_transforms().get("joints", {}).get(
		_item, Transform3D())
	return "Joint: %s\n%s" % [_item, _fmt_transform(transform)]


func _marker_text() -> String:
	var marker: GodotOpenSimMarker = ModelManager.get_marker(_item)
	if marker == null:
		return "Marker: %s\n(unavailable)" % _item
	var parent_name := "?"
	var parent := marker.getParentFrame()
	if parent != null:
		parent_name = parent.getName()
	return "Marker: %s\nParent frame: %s\nLocal: %s\nWorld: %s" % [
		_item, parent_name,
		_fmt_vec(marker.get_location()),
		_fmt_vec(marker.getLocationInGround(ModelManager.get_state()))]


func _muscle_text() -> String:
	var path: PackedVector3Array = ModelManager.compute_muscle_paths().get(
		_item, PackedVector3Array())
	var length := 0.0
	for i in range(1, path.size()):
		length += path[i - 1].distance_to(path[i])

	var activation := "off (enable the Activation toggle)"
	if _scene != null and _scene.show_muscle_activation:
		activation = "%.3f" % ModelManager.compute_muscle_activations().get(_item, 0.0)

	return "Muscle: %s\nPath points: %d\nPath length: %.3f m\nActivation: %s" % [
		_item, path.size(), length, activation]


func _coordinate_text() -> String:
	var info := ModelManager.get_coordinate_info(_item)
	if info.is_empty():
		return "Coordinate: %s\n(unavailable)" % _item
	var rotational: bool = ModelManager.get_coordinate_motion_type(_item) == 1
	var unit := "rad" if rotational else "m"
	return "Coordinate: %s\nType: %s\nValue: %.4f %s\nRange: [%.4f, %.4f]\nLocked: %s" % [
		_item,
		"rotational" if rotational else "translational",
		info["value"], unit, info["min"], info["max"],
		"yes" if info.get("locked", false) else "no"]


func _fmt_vec(v: Vector3) -> String:
	return "(%.3f, %.3f, %.3f)" % [v.x, v.y, v.z]


func _fmt_transform(t: Transform3D) -> String:
	var euler := t.basis.get_euler()
	return "Position: %s\nRotation: (%.1f, %.1f, %.1f) deg" % [
		_fmt_vec(t.origin),
		rad_to_deg(euler.x), rad_to_deg(euler.y), rad_to_deg(euler.z)]
