extends Node3D
class_name OpenSimScene

## The visual representation of an OpenSim model.
##
## Mirrors SceneManager in osim_render (api/rendering/scene.py), with one
## deliberate difference: this node never reads the model during a frame update.
## It consumes a categorised transform dictionary
##
##     {"bodies": {name: Transform3D}, "joints": {name: Transform3D}}
##
## and nothing else. Live forward kinematics (desktop), a baked resource (web
## export) and a server stream are then interchangeable providers of the same
## data, and everything above this layer -- timeline, camera, UI -- is shared.
##
## Category containers double as visibility groups, replacing osim_render's
## VisualizationStateManager: hiding a container skips its updates entirely.

signal scene_built(body_count: int)
signal scene_cleared()

const CATEGORY_BODIES := "Bodies"
const CATEGORY_JOINTS := "Joints"
const CATEGORY_MARKERS := "Markers"
const CATEGORY_MUSCLES := "Muscles"

## When true, single-coordinate edits (sliders, scripts) refresh the scene
## automatically. Bulk paths -- motion playback, IK -- deliberately do not go
## through this; they call apply_frame() once per frame themselves.
@export var auto_refresh_on_coordinate_change: bool = true

## Colour muscles by activation. Off by default: activation is a state variable,
## so reading it forces a realize to Dynamics stage on every frame, where the
## rest of the scene only needs Position.
@export var show_muscle_activation: bool = false

var _containers: Dictionary = {}
var _body_nodes: Dictionary = {}
var _joint_nodes: Dictionary = {}
var _marker_nodes: Dictionary = {}
var _muscle_nodes: Dictionary = {}

var _body_visualizer := OSimBodyVisualizer.new()
var _joint_visualizer := OSimJointVisualizer.new()
var _marker_visualizer := OSimMarkerVisualizer.new()
var _muscle_visualizer := OSimMuscleVisualizer.new()

var _built: bool = false


func _ready() -> void:
	if auto_refresh_on_coordinate_change:
		EventBus.coordinate_changed.connect(_on_coordinate_changed)
		EventBus.pose_changed.connect(_on_pose_changed)


func _on_coordinate_changed(_coordinate_name: String, _value: float) -> void:
	refresh_from_model()


func _on_pose_changed(_values: Dictionary, _marker_error: float) -> void:
	refresh_from_model()


func is_built() -> bool:
	return _built


func get_body_node(body_name: String) -> Node3D:
	return _body_nodes.get(body_name)


func get_marker_node(marker_name: String) -> Node3D:
	return _marker_nodes.get(marker_name)


func get_muscle_node(muscle_name: String) -> MeshInstance3D:
	return _muscle_nodes.get(muscle_name)


## Build the scene from a loaded model. Safe to call repeatedly -- the previous
## scene is torn down first.
func build(model: GodotOpenSimModel, state: GodotSimTKState, geometry_path: String) -> void:
	clear()

	if model == null or state == null:
		push_error("[OpenSimScene] build() requires a model and a realized state")
		return

	_containers[CATEGORY_BODIES] = _make_container(CATEGORY_BODIES)
	_containers[CATEGORY_JOINTS] = _make_container(CATEGORY_JOINTS)
	_containers[CATEGORY_MARKERS] = _make_container(CATEGORY_MARKERS)
	_containers[CATEGORY_MUSCLES] = _make_container(CATEGORY_MUSCLES)

	_body_nodes = _body_visualizer.create(model, state, _containers[CATEGORY_BODIES], geometry_path)
	_joint_nodes = _joint_visualizer.create(model, _containers[CATEGORY_JOINTS])
	_marker_nodes = _marker_visualizer.create(
		ModelManager.get_marker_names(), _containers[CATEGORY_MARKERS])
	_muscle_nodes = _muscle_visualizer.create(
		ModelManager.get_muscle_names(), _containers[CATEGORY_MUSCLES])

	_built = true
	scene_built.emit(_body_nodes.size())


## Build directly from the ModelManager autoload's current model.
func build_from_manager() -> void:
	if not ModelManager.has_model():
		push_error("[OpenSimScene] no model loaded")
		return
	build(ModelManager.get_model(), ModelManager.get_state(), ModelManager.get_geometry_path())
	apply_frame(ModelManager.compute_transforms())


func clear() -> void:
	for container in _containers.values():
		if is_instance_valid(container):
			container.queue_free()
	_containers.clear()
	_body_nodes.clear()
	_joint_nodes.clear()
	_marker_nodes.clear()
	_muscle_nodes.clear()
	if _built:
		_built = false
		scene_cleared.emit()


## The single per-frame entry point. `frame` is the categorised transform
## dictionary described at the top of this file; missing categories are skipped.
func apply_frame(frame: Dictionary) -> void:
	if not _built:
		return

	var bodies_container: Node3D = _containers.get(CATEGORY_BODIES)
	if bodies_container != null and bodies_container.visible:
		_body_visualizer.update(_body_nodes, frame.get("bodies", {}))

	var joints_container: Node3D = _containers.get(CATEGORY_JOINTS)
	if joints_container != null and joints_container.visible:
		_joint_visualizer.update(_joint_nodes, frame.get("joints", {}))

	var markers_container: Node3D = _containers.get(CATEGORY_MARKERS)
	if markers_container != null and markers_container.visible:
		_marker_visualizer.update(_marker_nodes, frame.get("markers", {}))

	# Muscle paths are rebuilt geometry rather than transforms, so they are the
	# expensive category -- only touched when actually visible.
	var muscles_container: Node3D = _containers.get(CATEGORY_MUSCLES)
	if muscles_container != null and muscles_container.visible:
		_muscle_visualizer.update(
			_muscle_nodes, frame.get("muscles", {}), frame.get("muscle_activations", {}))


## Convenience: pull live data from ModelManager and apply it. Used by the slider
## panel and by playback on desktop. Muscle paths are only computed when the
## Muscles category is visible, since they are rebuilt geometry.
func refresh_from_model() -> void:
	if not _built or not ModelManager.has_model():
		return
	var frame := ModelManager.compute_transforms()
	if is_category_visible(CATEGORY_MUSCLES):
		frame["muscles"] = ModelManager.compute_muscle_paths()
		if show_muscle_activation:
			frame["muscle_activations"] = ModelManager.compute_muscle_activations()
	apply_frame(frame)


func set_category_visible(category: String, visible_: bool) -> void:
	var container: Node3D = _containers.get(category)
	if container != null:
		container.visible = visible_


func is_category_visible(category: String) -> bool:
	var container: Node3D = _containers.get(category)
	return container != null and container.visible


func get_categories() -> Array:
	return _containers.keys()


## Axis-aligned bounds of all body geometry, for framing a camera.
func compute_bounds() -> AABB:
	var bounds := AABB()
	var first := true
	for body_name in _body_nodes:
		var node: Node3D = _body_nodes[body_name]
		for child in node.find_children("*", "MeshInstance3D", true, false):
			var mesh_instance := child as MeshInstance3D
			if mesh_instance.mesh == null:
				continue
			var world_aabb := mesh_instance.global_transform * mesh_instance.mesh.get_aabb()
			if first:
				bounds = world_aabb
				first = false
			else:
				bounds = bounds.merge(world_aabb)
	return bounds


func _make_container(container_name: String) -> Node3D:
	var container := Node3D.new()
	container.name = container_name
	add_child(container)
	return container
