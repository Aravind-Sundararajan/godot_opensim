extends Node

## Owns the one authoritative OpenSim model and its mutable SimTK state.
##
## Mirrors ModelManager in osim_render (api/managers/model_manager.py). The
## invariant carried over from there: there is exactly one Model and one State,
## shared by reference. Everything else reads transforms out of that state after
## realize_position().
##
## Native wrappers allocate a fresh RefCounted on every getBodySet()/get_by_name()
## call, so the sets and the individual Body/Coordinate wrappers are cached at
## load time and reused. Do not call the getters per frame.

var _model: GodotOpenSimModel = null
var _state: GodotSimTKState = null

var _model_path: String = ""
var _geometry_path: String = ""

## name -> GodotOpenSimBody / GodotOpenSimCoordinate, cached at load.
var _bodies: Dictionary = {}
var _coordinates: Dictionary = {}
## body_name -> bool (false when welded to Ground with 0 DOFs along its chain).
var _movable_bodies: Dictionary = {}
## joint_name -> GodotOpenSimFrame (the joint's child frame).
var _joint_frames: Dictionary = {}
## Coordinate frames to visualise: joint parent/child frames and body origins.
## frame_id -> component ref exposing getTransformInGround (Frame or Body).
var _frames: Dictionary = {}
var _frame_ids: PackedStringArray = PackedStringArray()
## marker_name -> GodotOpenSimMarker.
var _markers: Dictionary = {}
var _marker_names: PackedStringArray = PackedStringArray()
## Muscle names only -- muscles are queried through Model glue methods rather
## than per-object wrappers.
var _muscle_names: PackedStringArray = PackedStringArray()
## Present only when the model was loaded with_drag_rig.
var _pose_solver: GodotOpenSimPoseSolver = null
## Stable iteration order (set order, not hash order).
var _body_names: PackedStringArray = PackedStringArray()
var _coordinate_names: PackedStringArray = PackedStringArray()
var _joint_names: PackedStringArray = PackedStringArray()

## True once realize_position() has run for the current coordinate values.
var _position_realized: bool = false


func has_model() -> bool:
	return _model != null and _state != null


func get_model() -> GodotOpenSimModel:
	return _model


func get_state() -> GodotSimTKState:
	return _state


func get_model_path() -> String:
	return _model_path


func get_geometry_path() -> String:
	return _geometry_path


## Extra folders to look in when a mesh is not found next to the model, newest
## first. A model authored elsewhere often names meshes that live in a shared
## Geometry library; pointing at that library once should fix every model after
## it, which is why the list persists across loads rather than resetting.
var _geometry_search_paths := PackedStringArray()


## The resolved model geometry folder followed by every user-added search path.
func get_geometry_search_paths() -> PackedStringArray:
	var out := PackedStringArray()
	if not _geometry_path.is_empty():
		out.append(_geometry_path)
	for path in _geometry_search_paths:
		if not path in out:
			out.append(path)
	return out


## Put `path` at the front of the search list. Re-adding an existing path moves
## it rather than duplicating it.
func add_geometry_search_path(path: String) -> void:
	var trimmed := path.strip_edges()
	if trimmed.is_empty():
		return
	var out := PackedStringArray()
	out.append(trimmed)
	for existing in _geometry_search_paths:
		if existing != trimmed:
			out.append(existing)
	_geometry_search_paths = out


func set_geometry_search_paths(paths: PackedStringArray) -> void:
	_geometry_search_paths = paths


## Only the folders the user added, without the current model's own Geometry
## folder -- persisting the combined list would silently accumulate one entry
## per model ever opened.
func get_user_geometry_search_paths() -> PackedStringArray:
	return _geometry_search_paths


func get_body_names() -> PackedStringArray:
	return _body_names


## True when `body_name` has at least one coordinate between it and Ground.
## Bodies welded directly (or via a chain of 0-DOF WeldJoints) to Ground cannot
## move under IK, so drag-to-pose skips them instead of grabbing a fixed base.
func is_body_movable(body_name: String) -> bool:
	return _movable_bodies.get(body_name, true)


func get_coordinate_names() -> PackedStringArray:
	return _coordinate_names


func get_joint_names() -> PackedStringArray:
	return _joint_names


func get_marker_names() -> PackedStringArray:
	return _marker_names


func get_marker(marker_name: String) -> GodotOpenSimMarker:
	return _markers.get(marker_name, null)


## Load an .osim file and initialise its system. Returns true on success.
## `geometry_path` may be empty -- it is auto-detected next to the model.
##
## `with_drag_rig` adds a hidden marker per body so drag-to-pose can pull on
## them. It has to happen before initSystem() -- adding markers changes the
## multibody topology -- which is why it is a load option rather than something
## you can switch on later.
func load_model(osim_path: String, geometry_path: String = "", with_drag_rig: bool = false) -> bool:
	unload_model()

	if not FileAccess.file_exists(osim_path):
		_fail(osim_path, "File not found: %s" % osim_path)
		return false

	# OpenSim parses the file with its own C++ reader, which sees the real
	# (OS / Emscripten) filesystem, not Godot's res://-user:// VFS. globalize
	# converts a VFS path to the real path the reader can open; it is a no-op
	# on an already-absolute path, so the desktop native-dialog flow is
	# unchanged. On web this is what lets an uploaded user:// model load.
	var real_path := ProjectSettings.globalize_path(osim_path)
	var model := GodotOpenSimModel.create_from_osim_file(real_path)
	if model == null:
		_fail(osim_path, "OpenSim could not parse the model file")
		return false

	if with_drag_rig:
		var installed := GodotOpenSimPoseSolver.install_drag_rig(model)
		if installed == 0:
			push_warning("[ModelManager] drag rig requested but no markers were added")

	# initSystem() builds the multibody system and returns the working state.
	# Everything downstream depends on this exact state object.
	var state := model.initSystem()
	if state == null:
		_fail(osim_path, "initSystem() failed -- model loaded but system could not be built")
		return false

	_model = model
	_state = state
	_model_path = osim_path
	_geometry_path = _resolve_geometry_path(osim_path, geometry_path)

	_cache_bodies()
	_cache_coordinates()
	_cache_joint_frames()
	_cache_frames()
	_cache_markers()
	_muscle_names = _model.getMuscleNames()
	# Valid activation state-variable paths, for filtering what playback writes
	# back each frame. Standard OpenSim files key activation columns exactly
	# this way; anything that does not match is skipped rather than throwing in
	# the state setter every frame.
	_muscle_activation_paths.clear()
	for muscle_name in _muscle_names:
		_muscle_activation_paths["/forceset/%s/activation" % muscle_name] = true

	if with_drag_rig:
		_pose_solver = GodotOpenSimPoseSolver.new()
		_pose_solver.initialize(_model)

	# Realize once so transforms are readable immediately after load.
	realize_position()

	var info := {
		"path": osim_path,
		"name": _model.getName(),
		"geometry_path": _geometry_path,
		"num_bodies": _body_names.size(),
		"num_coordinates": _coordinate_names.size(),
	}
	EventBus.model_loaded.emit(info)
	return true


func unload_model() -> void:
	if _model == null:
		return
	_model = null
	_state = null
	_model_path = ""
	_geometry_path = ""
	# Ground reactions are measured for one subject; carrying them onto the next
	# model would draw another person's forces on this one's feet.
	if _grf_data != null:
		_grf_data = null
		EventBus.grf_loaded.emit({})
	_bodies.clear()
	_coordinates.clear()
	_movable_bodies.clear()
	_joint_frames.clear()
	_frames.clear()
	_frame_ids = PackedStringArray()
	_markers.clear()
	_body_names = PackedStringArray()
	_coordinate_names = PackedStringArray()
	_joint_names = PackedStringArray()
	_marker_names = PackedStringArray()
	_muscle_names = PackedStringArray()
	_muscle_activation_paths.clear()
	_pose_solver = null
	_position_realized = false
	EventBus.model_unloaded.emit()


func _fail(path: String, error: String) -> void:
	push_error("[ModelManager] %s" % error)
	EventBus.model_load_failed.emit(path, error)


func _cache_bodies() -> void:
	_bodies.clear()
	_body_names = PackedStringArray()
	var body_set := _model.getBodySet()
	for i in range(body_set.getSize()):
		var body := body_set.get_by_index(i)
		if body == null:
			continue
		var body_name := body.getName()
		_bodies[body_name] = body
		_body_names.append(body_name)


func _cache_coordinates() -> void:
	_coordinates.clear()
	_coordinate_names = PackedStringArray()
	var coord_set := _model.getCoordinateSet()
	for i in range(coord_set.getSize()):
		var coord := coord_set.get_by_index(i)
		if coord == null:
			continue
		var coord_name := coord.getName()
		_coordinates[coord_name] = coord
		_coordinate_names.append(coord_name)


func _cache_joint_frames() -> void:
	_joint_frames.clear()
	_joint_names = PackedStringArray()
	_movable_bodies.clear()
	var parent_links := {}
	var joint_set := _model.getJointSet()
	for i in range(joint_set.getSize()):
		var joint := joint_set.get_by_index(i)
		if joint == null:
			continue
		var child_frame := joint.getChildFrame()
		if child_frame == null:
			continue
		var joint_name := joint.getName()
		_joint_frames[joint_name] = child_frame
		_joint_names.append(joint_name)

		var child_base := child_frame.findBaseFrame()
		var parent_frame := joint.getParentFrame()
		var parent_base := parent_frame.findBaseFrame() if parent_frame != null else null
		if child_base != null and parent_base != null:
			parent_links[child_base.getName()] = {
				"parent": parent_base.getName(),
				"is_ground": parent_base.getConcreteClassName() == "Ground",
				"coords": joint.numCoordinates(),
			}

	for body_name in _body_names:
		var cur := String(body_name)
		var movable := true
		var visited := {}
		while parent_links.has(cur) and not visited.has(cur):
			visited[cur] = true
			var link: Dictionary = parent_links[cur]
			if int(link["coords"]) > 0:
				movable = true
				break
			if bool(link["is_ground"]):
				movable = false
				break
			cur = String(link["parent"])
		_movable_bodies[body_name] = movable


## Cache the frames drawn by the frame visualizer: each joint's parent and child
## PhysicalOffsetFrame, plus every body's own frame (its origin). Bodies and
## Frames both expose getTransformInGround, so they share one dict. The
## parenthesised suffix on each id is what the visualizer reads to colour the
## centre dot -- keep it in sync with OSimFrameVisualizer.KIND_COLORS.
##
## Requires _cache_bodies() to have populated _body_names first.
func _cache_frames() -> void:
	_frames.clear()
	_frame_ids = PackedStringArray()
	var joint_set := _model.getJointSet()
	for i in range(joint_set.getSize()):
		var joint := joint_set.get_by_index(i)
		if joint == null:
			continue
		var jname := joint.getName()
		var parent_frame := joint.getParentFrame()
		if parent_frame != null:
			var pid := "%s (parent)" % jname
			_frames[pid] = parent_frame
			_frame_ids.append(pid)
		var child_frame := joint.getChildFrame()
		if child_frame != null:
			var cid := "%s (child)" % jname
			_frames[cid] = child_frame
			_frame_ids.append(cid)
	for body_name in _body_names:
		var oid := "%s (origin)" % body_name
		_frames[oid] = _bodies[body_name]
		_frame_ids.append(oid)


func get_frame_ids() -> PackedStringArray:
	return _frame_ids


func _cache_markers() -> void:
	_markers.clear()
	_marker_names = PackedStringArray()
	var marker_set := _model.getMarkerSet()
	for i in range(marker_set.getSize()):
		var marker := marker_set.get_by_index(i)
		if marker == null:
			continue
		var marker_name := marker.getName()
		_markers[marker_name] = marker
		_marker_names.append(marker_name)


# --- coordinates -------------------------------------------------------------

func get_coordinate(coordinate_name: String) -> GodotOpenSimCoordinate:
	return _coordinates.get(coordinate_name, null)


## Snapshot of a coordinate for UI: value, range and flags. Range is reported by
## OpenSim in the coordinate's own units (radians for rotational DOFs).
func get_coordinate_info(coordinate_name: String) -> Dictionary:
	var coord: GodotOpenSimCoordinate = _coordinates.get(coordinate_name, null)
	if coord == null:
		return {}
	return {
		"name": coordinate_name,
		"value": coord.getValue(_state),
		"default": coord.getDefaultValue(),
		"min": coord.getRangeMin(),
		"max": coord.getRangeMax(),
		"locked": coord.getLocked(_state),
		"clamped": coord.getClamped(_state),
	}


## OpenSim Coordinate::MotionType. Values mirror the C++ enum.
enum MotionType { UNDEFINED = 0, ROTATIONAL = 1, TRANSLATIONAL = 2, COUPLED = 3 }


## Motion type of a coordinate, used to decide whether a .mot column written
## with inDegrees=yes needs converting to radians.
func get_coordinate_motion_type(coordinate_name: String) -> int:
	var coord: GodotOpenSimCoordinate = _coordinates.get(coordinate_name, null)
	if coord == null:
		return MotionType.UNDEFINED
	return coord.getMotionType()


## {coordinate_name: MotionType} for every coordinate on the model.
func get_coordinate_motion_types() -> Dictionary:
	var out := {}
	for coord_name in _coordinate_names:
		out[coord_name] = _coordinates[coord_name].getMotionType()
	return out


## Lock or unlock a coordinate in the current state. Locked coordinates are held
## fixed by the assembly/IK solvers and cannot be driven by setValue.
func set_coordinate_locked(coordinate_name: String, locked: bool) -> void:
	var coord: GodotOpenSimCoordinate = _coordinates.get(coordinate_name, null)
	if coord == null:
		return
	coord.setLocked(_state, locked)
	_position_realized = false


func set_coordinate_clamped(coordinate_name: String, clamped: bool) -> void:
	var coord: GodotOpenSimCoordinate = _coordinates.get(coordinate_name, null)
	if coord == null:
		return
	coord.setClamped(_state, clamped)


func get_coordinate_value(coordinate_name: String) -> float:
	var coord: GodotOpenSimCoordinate = _coordinates.get(coordinate_name, null)
	if coord == null:
		return 0.0
	return coord.getValue(_state)


func get_coordinate_values() -> Dictionary:
	var out := {}
	for coord_name in _coordinate_names:
		out[coord_name] = _coordinates[coord_name].getValue(_state)
	return out


## Set one coordinate. Leaves the state un-realized; call realize_position()
## (or pass realize = true) before reading any transform.
func set_coordinate_value(coordinate_name: String, value: float, realize: bool = true) -> void:
	var coord: GodotOpenSimCoordinate = _coordinates.get(coordinate_name, null)
	if coord == null:
		push_warning("[ModelManager] unknown coordinate '%s'" % coordinate_name)
		return
	coord.setValue(_state, value)
	_position_realized = false
	if realize:
		realize_position()
	EventBus.coordinate_changed.emit(coordinate_name, value)


## Apply many coordinates with a single realize -- the bulk path used by motion
## playback and IK. Unknown coordinate names are skipped silently: motion files
## routinely carry columns the model does not have.
func apply_coordinates(values: Dictionary, realize: bool = true) -> void:
	for coord_name in values:
		var coord: GodotOpenSimCoordinate = _coordinates.get(coord_name, null)
		if coord != null:
			coord.setValue(_state, float(values[coord_name]))
	_position_realized = false
	if realize:
		realize_position()


## Forward kinematics. Prerequisite for every transform read.
func realize_position() -> void:
	if _model == null or _state == null:
		return
	_model.realizePosition(_state)
	_position_realized = true


func is_position_realized() -> bool:
	return _position_realized


# --- transform provider ------------------------------------------------------

## Live-FK transform provider. Returns a categorised frame:
##   {"bodies": {name: Transform3D}, "joints": {name: Transform3D}}
##
## This dictionary is the seam of the whole architecture. OpenSimScene consumes
## only this shape, so baked playback (web) and a future server backend can
## substitute for native forward kinematics without touching the scene layer.
## It is also directly serialisable, which is what makes baking cheap.
func compute_transforms() -> Dictionary:
	if _model == null or _state == null:
		return {"bodies": {}, "joints": {}}
	if not _position_realized:
		realize_position()

	var bodies := {}
	for body_name in _body_names:
		bodies[body_name] = _bodies[body_name].getTransformInGround(_state)

	var joints := {}
	for joint_name in _joint_names:
		joints[joint_name] = _joint_frames[joint_name].getTransformInGround(_state)

	# Markers are points, not frames -- getLocationInGround gives the world
	# position directly, so no parent-frame composition is needed.
	var markers := {}
	for marker_name in _marker_names:
		markers[marker_name] = Transform3D(
			Basis.IDENTITY, _markers[marker_name].getLocationInGround(_state))

	# Coordinate frames (joint parent/child + body origins). Full transforms --
	# the orientation is the whole point, so the visualizer can draw axes.
	var frames := {}
	for frame_id in _frame_ids:
		frames[frame_id] = _frames[frame_id].getTransformInGround(_state)

	return {"bodies": bodies, "joints": joints, "markers": markers, "frames": frames}


## Coordinate names of the model's floating base: a 6-DOF FreeJoint whose
## parent frame resolves to Ground. Empty when the model has no such base
## (Arm26's shoulder is welded; the 2D gait model's planar base is 3-DOF).
## Pin Root pins these six so a drag articulates the skeleton instead of
## walking the whole model.
func get_free_root_coordinates() -> PackedStringArray:
	var out := PackedStringArray()
	if _model == null:
		return out
	var joint_set := _model.getJointSet()
	for i in range(joint_set.getSize()):
		var joint := joint_set.get_by_index(i)
		if joint == null or joint.getConcreteClassName() != "FreeJoint":
			continue
		var parent_frame := joint.getParentFrame()
		if parent_frame == null:
			continue
		var base_frame := parent_frame.findBaseFrame()
		if base_frame == null or base_frame.getConcreteClassName() != "Ground":
			continue
		# State variables are paths like "/jointset/free/coord/value"; the
		# coordinate name is the segment before the trailing "/value".
		for state_name in joint.getStateVariableNames():
			var path := String(state_name)
			if path.ends_with("/value"):
				var parts := path.split("/")
				out.append(parts[parts.size() - 2])
		return out
	return out


# -- Ground reactions ----------------------------------------------------------
#
# Externally measured GRF, read from a .mot/.sto or an ExternalLoads .xml. Unlike
# every other overlay this is *not* derived from the model -- it is recorded data
# that happens to be drawn in the same world -- so it survives a coordinate
# change and is sampled by playback time rather than by state.

var _grf_data: OSimGrfData = null
## Playback time the GRF overlay is sampled at, fed by the motion player.
var _grf_time := 0.0


func _ready() -> void:
	# The player owns the clock; this only listens, so nothing has to remember
	# to push the time in from the app layer.
	EventBus.playback_time_changed.connect(
		func(time: float, _frame: int): _grf_time = time)


## Load ground reactions from `path` (.mot/.sto, or an ExternalLoads .xml).
## Returns true on success and announces the result on the bus either way.
func load_ground_reactions(path: String) -> bool:
	var loader := OSimGrfLoader.new()
	var data := loader.load_grf(path)
	if data == null:
		EventBus.grf_loaded.emit({})
		return false
	_grf_data = data
	_grf_time = data.start_time()
	EventBus.grf_loaded.emit({
		"path": path,
		"plates": data.plate_names(),
		"frames": data.frame_count(),
		"peak": data.peak_magnitude(),
	})
	return true


func clear_ground_reactions() -> void:
	_grf_data = null
	EventBus.grf_loaded.emit({})


func has_ground_reactions() -> bool:
	return _grf_data != null


func get_ground_reactions() -> OSimGrfData:
	return _grf_data


func get_grf_plate_names() -> PackedStringArray:
	return PackedStringArray() if _grf_data == null else _grf_data.plate_names()


## Sample the loaded ground reactions at the current playback time, in the shape
## the force visualizer consumes. Empty when nothing is loaded.
func compute_ground_reactions() -> Array:
	if _grf_data == null:
		return []
	return _grf_data.sample(_grf_time)


## Scrub the GRF overlay directly. Playback drives this through the bus; this is
## for callers with their own clock (the suite, a baked export).
func set_grf_time(time: float) -> void:
	_grf_time = time


## World-space centre of mass per body, for the mass-centre visualizer.
## getMassCenter() is a body-frame offset, so it is composed with the body's
## ground transform -- a body's origin sits at its joint and is usually nowhere
## near its COM.
func compute_mass_centers() -> Dictionary:
	if _model == null or _state == null:
		return {}
	if not _position_realized:
		realize_position()
	var out := {}
	for body_name in _body_names:
		var body: GodotOpenSimBody = _bodies[body_name]
		var to_ground: Transform3D = body.getTransformInGround(_state)
		out[body_name] = to_ground * body.getMassCenter()
	return out


func get_muscle_names() -> PackedStringArray:
	return _muscle_names


func get_pose_solver() -> GodotOpenSimPoseSolver:
	return _pose_solver


func has_drag_rig() -> bool:
	return _pose_solver != null


## Solve for a pose putting `body_name`'s grab point at `target_world`, apply it,
## and announce it. Returns the solver result dictionary (see the C++ glue).
## `local_grab_point` is where on the body the user grabbed, in body coordinates.
func drag_to(body_name: String, local_grab_point: Vector3, target_world: Vector3,
		pinned: PackedStringArray = PackedStringArray()) -> Dictionary:
	if _pose_solver == null:
		return {"converged": false, "error": "model was not loaded with_drag_rig"}

	_pose_solver.set_grab_point(body_name, local_grab_point)
	# The grab point is a component property, so the cached world location is
	# stale until the position cache is dropped.
	_state.invalidatePosition()
	realize_position()

	var result := _pose_solver.solve(_state, body_name, target_world, pinned)
	if result.get("converged", false):
		_position_realized = true
		EventBus.pose_changed.emit(
			result.get("coordinate_values", {}), result.get("marker_error", 0.0))
	return result


## Muscle path polylines in world space: {muscle_name: PackedVector3Array}.
## Separate from compute_transforms() because paths are geometry rather than
## transforms, and rebuilding them every frame is comparatively expensive --
## callers skip this entirely when muscles are hidden.
func compute_muscle_paths() -> Dictionary:
	if _model == null or _state == null:
		return {}
	if not _position_realized:
		realize_position()
	var out := {}
	for muscle_name in _muscle_names:
		out[muscle_name] = _model.getMusclePath(muscle_name, _state)
	return out


## Valid muscle activation state-variable paths -> true, for filtering playback
## writes. Rebuilt per model in load_model.
var _muscle_activation_paths: Dictionary = {}


## Write activation values into the model state. `activations` maps a state
## variable path ("/forceset/<muscle>/activation") to a value in [0, 1], the
## shape OSimMotionData.sample_activations() returns. Paths the model does not
## have are skipped. Leaves Dynamics invalidated; the next realize picks it up.
func apply_muscle_activations(activations: Dictionary) -> void:
	if _model == null or _state == null:
		return
	for path in activations:
		if _muscle_activation_paths.has(path):
			_model.setStateVariableValue(_state, path, float(activations[path]))


func has_muscle_activation_data() -> bool:
	return not _muscle_activation_paths.is_empty()


## {muscle_name: activation}. Activation is a state variable, so this realizes to
## Dynamics -- more expensive than a position-only update.
func compute_muscle_activations() -> Dictionary:
	if _model == null or _state == null:
		return {}
	_model.realizeDynamics(_state)
	var out := {}
	for muscle_name in _muscle_names:
		out[muscle_name] = _model.getMuscleActivation(muscle_name, _state)
	return out


## Convenience for callers that only need body poses.
func compute_body_transforms() -> Dictionary:
	return compute_transforms().get("bodies", {})


## Model weight in newtons (total mass x g), used as the reference that scales
## force arrows -- gait ground reactions are ~1-2 of these. 0 if no model.
func get_body_weight() -> float:
	if _model == null or _state == null:
		return 0.0
	return _model.getTotalMass(_state) * 9.80665


## Render data for contact geometry, forces and wrap objects. Each delegates to
## the hand-written GodotOpenSimRenderData glue, which does the concrete-type
## downcasts (ContactSphere radius, WrapCylinder dimensions) and record-label
## parsing that the generated wrappers cannot express. All are on-demand: the
## scene only calls them when the matching overlay category is visible.
##
## Contact geometry and wrap objects: Array of
##   { name, type, transform:Transform3D, radius/length/dimensions }.
func compute_contact_geometry() -> Array:
	if _model == null or _state == null:
		return []
	if not _position_realized:
		realize_position()
	return GodotOpenSimRenderData.get_contact_geometry(_model, _state)


func compute_wrap_objects() -> Array:
	if _model == null or _state == null:
		return []
	if not _position_realized:
		realize_position()
	return GodotOpenSimRenderData.get_wrap_objects(_model, _state)


## Forces: Array of { name, point:Vector3, vector:Vector3, magnitude:float } in
## ground. Realizes to Dynamics internally, so this is a heavier query -- only
## called when the Forces category is visible.
func compute_forces() -> Array:
	if _model == null or _state == null:
		return []
	if not _position_realized:
		realize_position()
	return GodotOpenSimRenderData.get_forces(_model, _state)


# --- helpers -----------------------------------------------------------------

## Auto-detect a Geometry/ folder next to the model, matching the behaviour of
## the original opensim_model_builder.
func _resolve_geometry_path(model_file_path: String, provided: String) -> String:
	if not provided.is_empty() and DirAccess.dir_exists_absolute(provided):
		return provided

	var model_dir := model_file_path.get_base_dir()
	if model_dir.is_empty():
		return provided

	for candidate in ["Geometry", "geometry", "GEOMETRY"]:
		var path := model_dir.path_join(candidate)
		if DirAccess.dir_exists_absolute(path):
			return path

	return provided
