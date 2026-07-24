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
const CATEGORY_FRAMES := "Frames"
const CATEGORY_PATH_POINTS := "Path Pts"
const CATEGORY_CONTACTS := "Contacts"
const CATEGORY_FORCES := "Forces"
const CATEGORY_WRAP := "Wrap"
const CATEGORY_MASS_CENTERS := "Mass Ctrs"
const CATEGORY_GROUND_REACTIONS := "Ground Rxn"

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
var _frame_nodes: Dictionary = {}
var _path_point_nodes: Dictionary = {}
var _contact_nodes: Dictionary = {}
var _force_nodes: Dictionary = {}
var _wrap_nodes: Dictionary = {}
var _mass_center_nodes: Dictionary = {}
var _ground_reaction_nodes: Dictionary = {}

var _body_visualizer := OSimBodyVisualizer.new()
var _joint_visualizer := OSimJointVisualizer.new()
var _marker_visualizer := OSimMarkerVisualizer.new()
var _muscle_visualizer := OSimMuscleVisualizer.new()
var _frame_visualizer := OSimFrameVisualizer.new()
var _path_point_visualizer := OSimPathPointVisualizer.new()
var _contact_visualizer := OSimContactVisualizer.new()
var _force_visualizer := OSimForceVisualizer.new()
var _wrap_visualizer := OSimWrapVisualizer.new()
var _mass_center_visualizer := OSimMassCenterVisualizer.new()
## A second arrow visualizer: measured ground reactions, drawn amber so they are
## tellable apart from the green forces the model computes for itself.
var _ground_reaction_visualizer := OSimForceVisualizer.new()

const GROUND_REACTION_COLOR := Color(1.0, 0.62, 0.15)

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


func get_joint_node(joint_name: String) -> Node3D:
	return _joint_nodes.get(joint_name)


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
	_containers[CATEGORY_FRAMES] = _make_container(CATEGORY_FRAMES)
	_containers[CATEGORY_PATH_POINTS] = _make_container(CATEGORY_PATH_POINTS)
	_containers[CATEGORY_CONTACTS] = _make_container(CATEGORY_CONTACTS)
	_containers[CATEGORY_FORCES] = _make_container(CATEGORY_FORCES)
	_containers[CATEGORY_WRAP] = _make_container(CATEGORY_WRAP)
	_containers[CATEGORY_MASS_CENTERS] = _make_container(CATEGORY_MASS_CENTERS)
	_containers[CATEGORY_GROUND_REACTIONS] = _make_container(CATEGORY_GROUND_REACTIONS)

	_body_nodes = _body_visualizer.create(model, state, _containers[CATEGORY_BODIES], geometry_path)
	_joint_nodes = _joint_visualizer.create(model, _containers[CATEGORY_JOINTS])
	_marker_nodes = _marker_visualizer.create(
		ModelManager.get_marker_names(), _containers[CATEGORY_MARKERS])
	_muscle_nodes = _muscle_visualizer.create(
		ModelManager.get_muscle_names(), _containers[CATEGORY_MUSCLES])
	_frame_nodes = _frame_visualizer.create(
		ModelManager.get_frame_ids(), _containers[CATEGORY_FRAMES])
	_path_point_nodes = _path_point_visualizer.create(
		ModelManager.get_muscle_names(), _containers[CATEGORY_PATH_POINTS])

	# Contact geometry and wrap surfaces are a fixed set per model, so their
	# meshes are sized once here from the current data; forces vary per frame and
	# share one MultiMesh created empty.
	_contact_nodes = _contact_visualizer.create(
		ModelManager.compute_contact_geometry(), _containers[CATEGORY_CONTACTS])
	_force_nodes = _force_visualizer.create(null, _containers[CATEGORY_FORCES])
	# Scale force arrows by this model's body weight (see OSimForceVisualizer).
	_force_visualizer.set_reference_force(ModelManager.get_body_weight())
	_wrap_nodes = _wrap_visualizer.create(
		ModelManager.compute_wrap_objects(), _containers[CATEGORY_WRAP])
	_mass_center_nodes = _mass_center_visualizer.create(
		ModelManager.get_body_names(), _containers[CATEGORY_MASS_CENTERS])
	_ground_reaction_nodes = _ground_reaction_visualizer.create(
		null, _containers[CATEGORY_GROUND_REACTIONS])
	_ground_reaction_visualizer.set_color(GROUND_REACTION_COLOR)
	_ground_reaction_visualizer.set_reference_force(ModelManager.get_body_weight())

	# Inspection overlays; off until asked for, so a fresh model is not
	# cluttered. The toolbar toggles reflect these defaults.
	_containers[CATEGORY_FRAMES].visible = false
	_containers[CATEGORY_PATH_POINTS].visible = false
	_containers[CATEGORY_CONTACTS].visible = false
	_containers[CATEGORY_FORCES].visible = false
	_containers[CATEGORY_WRAP].visible = false
	_containers[CATEGORY_MASS_CENTERS].visible = false
	_containers[CATEGORY_GROUND_REACTIONS].visible = false

	_built = true
	scene_built.emit(_body_nodes.size())


## Build directly from the ModelManager autoload's current model.
func build_from_manager() -> void:
	if not ModelManager.has_model():
		push_error("[OpenSimScene] no model loaded")
		return
	build(ModelManager.get_model(), ModelManager.get_state(), ModelManager.get_geometry_path())
	# refresh_from_model(), not apply_frame(compute_transforms()): compute_transforms
	# carries bodies/joints/markers/frames but no muscle paths, so seeding the scene
	# with it left every muscle mesh empty until some later event happened to
	# trigger a real refresh. Muscles were simply missing from a freshly loaded
	# model unless you touched a coordinate first.
	refresh_from_model()


func clear() -> void:
	for container in _containers.values():
		if is_instance_valid(container):
			container.queue_free()
	_containers.clear()
	_body_nodes.clear()
	_joint_nodes.clear()
	_marker_nodes.clear()
	_muscle_nodes.clear()
	_frame_nodes.clear()
	_path_point_nodes.clear()
	_contact_nodes.clear()
	_force_nodes.clear()
	_wrap_nodes.clear()
	_mass_center_nodes.clear()
	_ground_reaction_nodes.clear()
	# The captured albedos belong to nodes that no longer exist.
	_base_albedo.clear()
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

	var frames_container: Node3D = _containers.get(CATEGORY_FRAMES)
	if frames_container != null and frames_container.visible:
		_frame_visualizer.update(_frame_nodes, frame.get("frames", {}))

	# Muscle paths are rebuilt geometry rather than transforms, so they are the
	# expensive category -- only touched when actually visible.
	var muscles_container: Node3D = _containers.get(CATEGORY_MUSCLES)
	if muscles_container != null and muscles_container.visible:
		_muscle_visualizer.update(
			_muscle_nodes, frame.get("muscles", {}), frame.get("muscle_activations", {}))

	# Path points read the same muscle-path data as the line above -- computed
	# once by refresh_from_model when either category is visible.
	var path_points_container: Node3D = _containers.get(CATEGORY_PATH_POINTS)
	if path_points_container != null and path_points_container.visible:
		_path_point_visualizer.update(_path_point_nodes, frame.get("muscles", {}))

	var contacts_container: Node3D = _containers.get(CATEGORY_CONTACTS)
	if contacts_container != null and contacts_container.visible:
		_contact_visualizer.update(_contact_nodes, frame.get("contacts", []))

	var forces_container: Node3D = _containers.get(CATEGORY_FORCES)
	if forces_container != null and forces_container.visible:
		_force_visualizer.update(_force_nodes, frame.get("forces", []))

	var wrap_container: Node3D = _containers.get(CATEGORY_WRAP)
	if wrap_container != null and wrap_container.visible:
		_wrap_visualizer.update(_wrap_nodes, frame.get("wrap", []))

	var mass_centers_container: Node3D = _containers.get(CATEGORY_MASS_CENTERS)
	if mass_centers_container != null and mass_centers_container.visible:
		_mass_center_visualizer.update(_mass_center_nodes, frame.get("mass_centers", {}))

	var grf_container: Node3D = _containers.get(CATEGORY_GROUND_REACTIONS)
	if grf_container != null and grf_container.visible:
		_ground_reaction_visualizer.update(
			_ground_reaction_nodes, frame.get("ground_reactions", []))


## Convenience: pull live data from ModelManager and apply it. Used by the slider
## panel and by playback on desktop. Muscle paths are only computed when the
## Muscles category is visible, since they are rebuilt geometry.
func refresh_from_model() -> void:
	if not _built or not ModelManager.has_model():
		return
	var frame := ModelManager.compute_transforms()
	# Muscle paths feed both the Muscles line and the Path Pts beads, so compute
	# them when either is visible. Activation colour is muscle-line only.
	if is_category_visible(CATEGORY_MUSCLES) or is_category_visible(CATEGORY_PATH_POINTS):
		frame["muscles"] = ModelManager.compute_muscle_paths()
		if is_category_visible(CATEGORY_MUSCLES) and show_muscle_activation:
			frame["muscle_activations"] = ModelManager.compute_muscle_activations()
	# Overlays backed by the render-data glue; each computed only when shown.
	if is_category_visible(CATEGORY_CONTACTS):
		frame["contacts"] = ModelManager.compute_contact_geometry()
	if is_category_visible(CATEGORY_WRAP):
		frame["wrap"] = ModelManager.compute_wrap_objects()
	if is_category_visible(CATEGORY_MASS_CENTERS):
		frame["mass_centers"] = ModelManager.compute_mass_centers()
	if is_category_visible(CATEGORY_GROUND_REACTIONS):
		# Measured data, not model-derived: it is sampled by playback time and
		# so is unaffected by the current pose. Hidden plates are filtered out
		# of the data, the same way Forces are -- one MultiMesh, no per-arrow
		# node to switch off.
		var reactions: Array = ModelManager.compute_ground_reactions()
		var shown := []
		for reaction in reactions:
			if is_item_visible(CATEGORY_GROUND_REACTIONS, String(reaction.get("name", ""))):
				shown.append(reaction)
		frame["ground_reactions"] = shown
	if is_category_visible(CATEGORY_FORCES):
		# Forces share one MultiMesh, so a hidden force has no node to switch
		# off -- it has to be dropped from the data instead. Record the names
		# seen first so the dropdown can list them.
		var forces: Array = ModelManager.compute_forces()
		_force_names = PackedStringArray()
		var shown := []
		for force in forces:
			var force_name := String(force.get("name", ""))
			_force_names.append(force_name)
			if is_item_visible(CATEGORY_FORCES, force_name):
				shown.append(force)
		frame["forces"] = shown
	apply_frame(frame)


func set_category_visible(category: String, visible_: bool) -> void:
	var container: Node3D = _containers.get(category)
	if container != null:
		container.visible = visible_


func is_category_visible(category: String) -> bool:
	var container: Node3D = _containers.get(category)
	return container != null and container.visible


# -- Per-item visibility -------------------------------------------------------
#
# Every visualizer except Forces hands back a {name: Node3D} map from create(),
# so hiding one element is just node.visible. Forces is the exception: all its
# arrows live in a single MultiMesh, so there is no node to toggle and hidden
# ones are filtered out of the data before the visualizer ever sees them.

## category -> {item_name: true} for items the user has hidden.
var _hidden_items: Dictionary = {}


func _nodes_for(category: String) -> Dictionary:
	match category:
		CATEGORY_BODIES: return _body_nodes
		CATEGORY_JOINTS: return _joint_nodes
		CATEGORY_MARKERS: return _marker_nodes
		CATEGORY_MUSCLES: return _muscle_nodes
		CATEGORY_FRAMES: return _frame_nodes
		CATEGORY_PATH_POINTS: return _path_point_nodes
		CATEGORY_CONTACTS: return _contact_nodes
		CATEGORY_WRAP: return _wrap_nodes
		CATEGORY_MASS_CENTERS: return _mass_center_nodes
	return {}


## Names of everything in a category, for building its dropdown. Forces are
## discovered per frame rather than at build time, so they are reported from the
## most recent frame's data.
func get_item_names(category: String) -> PackedStringArray:
	if category == CATEGORY_FORCES:
		return _force_names
	# Plates come from the loaded GRF file, not from scene nodes -- like Forces,
	# every arrow lives in one MultiMesh.
	if category == CATEGORY_GROUND_REACTIONS:
		return ModelManager.get_grf_plate_names()
	var names := PackedStringArray()
	for key in _nodes_for(category):
		names.append(String(key))
	return names


func set_item_visible(category: String, item: String, visible_: bool) -> void:
	var hidden: Dictionary = _hidden_items.get(category, {})
	if visible_:
		hidden.erase(item)
	else:
		hidden[item] = true
	_hidden_items[category] = hidden

	var node = _nodes_for(category).get(item)
	if node != null:
		(node as Node3D).visible = visible_


func is_item_visible(category: String, item: String) -> bool:
	return not _hidden_items.get(category, {}).has(item)


func set_all_items_visible(category: String, visible_: bool) -> void:
	for item in get_item_names(category):
		set_item_visible(category, item, visible_)


## Names seen in the last forces frame, so the dropdown has something to list.
var _force_names := PackedStringArray()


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


# -- Per-category appearance ---------------------------------------------------
#
# Colour, opacity and glyph size per display category, driven from
# OSimViewSettings the same way the Environment and floor are: the panel writes
# a field, this applies it, and no widget touches a material directly.
#
# Forces and Ground Reactions are deliberately absent. Every arrow lives in one
# MultiMesh whose colour already encodes what it is (green for model-computed,
# amber for measured), so a category-wide tint would fight the data it is
# drawing.

## Categories whose nodes are glyphs centred on their own origin, so scaling the
## node scales the marker in place. Bodies and Contacts carry offset geometry,
## where the same scale would slide meshes away from their frames.
const SIZEABLE_CATEGORIES := [
	CATEGORY_MARKERS, CATEGORY_JOINTS, CATEGORY_PATH_POINTS, CATEGORY_MASS_CENTERS]

## MeshInstance3D -> the albedo it was built with, captured before the first
## override so clearing one restores the visualizer's own look rather than a
## guess at it.
var _base_albedo: Dictionary = {}


## Push every category override from `settings` onto the scene. Safe to call
## repeatedly and safe to call with no overrides set -- categories without an
## entry are restored to the colours their visualizer chose.
func apply_category_appearance(settings: OSimViewSettings) -> void:
	if not _built or settings == null:
		return
	for category in _containers:
		if category == CATEGORY_FORCES or category == CATEGORY_GROUND_REACTIONS:
			continue
		var override: Dictionary = settings.category_override(category)
		for item_name in _nodes_for(category):
			var node: Node3D = _nodes_for(category)[item_name]
			if node == null:
				continue
			_apply_override_to_node(node, override)
			if category in SIZEABLE_CATEGORIES:
				var size_factor: float = float(override.get("size", 1.0))
				node.scale = Vector3.ONE * maxf(size_factor, 0.01)


## The colour a category's visualizer built its first node with, so a panel can
## show what is actually on screen instead of a placeholder when no override is
## set. Returns white for a category with no captured geometry yet.
func get_category_base_color(category: String) -> Color:
	for item_name in _nodes_for(category):
		var node: Node3D = _nodes_for(category)[item_name]
		if node == null:
			continue
		var meshes := node.find_children("*", "MeshInstance3D", true, false)
		if node is MeshInstance3D:
			meshes.append(node)
		for mesh in meshes:
			if _base_albedo.has(mesh):
				return _base_albedo[mesh]
			var material := (mesh as MeshInstance3D).material_override as StandardMaterial3D
			if material != null:
				return material.albedo_color
	return Color.WHITE


func _apply_override_to_node(node: Node3D, override: Dictionary) -> void:
	var meshes := node.find_children("*", "MeshInstance3D", true, false)
	if node is MeshInstance3D:
		meshes.append(node)
	for mesh in meshes:
		var instance := mesh as MeshInstance3D
		var material := instance.material_override as StandardMaterial3D
		if material == null:
			continue
		# Materials are shared across a category by most visualizers, so the
		# first override duplicates per instance -- otherwise restoring one
		# node's base colour would overwrite its neighbours'.
		if not _base_albedo.has(instance):
			_base_albedo[instance] = material.albedo_color
			material = material.duplicate() as StandardMaterial3D
			instance.material_override = material
		var base: Color = _base_albedo[instance]
		var colour: Color = override.get("color", Color(base.r, base.g, base.b))
		colour.a = float(override.get("opacity", base.a))
		material.albedo_color = colour
		# A material built opaque stays opaque until told otherwise, so an
		# opacity override has to switch the transparency mode on as well.
		if colour.a < 1.0:
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		elif base.a >= 1.0:
			material.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED


func _make_container(container_name: String) -> Node3D:
	var container := Node3D.new()
	container.name = container_name
	add_child(container)
	return container
