extends Node
class_name OSimMotionPlayer

## Drives an OpenSimScene from an OSimMotionData.
##
## Mirrors AnimationRenderer in osim_render, with Godot's frame loop replacing
## the 60 Hz QTimer: playback speed scales how fast time advances, not how often
## we update. Each tick samples the motion, pushes the coordinates into the model
## in one bulk write, realizes once, and applies the resulting transforms.
##
## The scene is updated through apply_frame() directly rather than through
## EventBus, keeping the hot path off the signal bus -- the same split osim_render
## makes between UI sync and rendering.

signal motion_loaded(info: Dictionary)
signal playback_finished()

@export var loop: bool = true
@export var playback_speed: float = 1.0
@export var autoplay: bool = false

## Assign in the editor, or call set_scene() at runtime.
@export var scene_path: NodePath

var _scene: OpenSimScene = null
var _motion: OSimMotionData = null
var _time: float = 0.0
var _playing: bool = false


func _ready() -> void:
	set_process(true)
	if not scene_path.is_empty():
		_scene = get_node_or_null(scene_path) as OpenSimScene


func set_scene(scene: OpenSimScene) -> void:
	_scene = scene


func get_motion() -> OSimMotionData:
	return _motion


func is_playing() -> bool:
	return _playing


func get_time() -> float:
	return _time


func get_duration() -> float:
	return _motion.duration() if _motion != null else 0.0


## Load a .mot/.sto file against the currently loaded model. Returns true on
## success. Columns naming coordinates the model does not have are dropped.
func load_motion(path: String) -> bool:
	if not ModelManager.has_model():
		push_error("[MotionPlayer] load a model before loading a motion")
		return false

	var loader := OSimMotionLoader.new()
	var data := loader.load_motion(
		path,
		ModelManager.get_coordinate_names(),
		ModelManager.get_coordinate_motion_types(),
		ModelManager.get_muscle_names())
	if data == null:
		return false

	set_motion(data)
	return true


## Drop the loaded motion and stop playback. The model keeps its current pose --
## unloading a motion should not move the skeleton, only stop driving it.
func clear_motion() -> void:
	_playing = false
	_motion = null
	_time = 0.0
	EventBus.playback_state_changed.emit(false)


func set_motion(data: OSimMotionData) -> void:
	_motion = data
	_time = data.start_time()
	_playing = false

	var info := {
		"path": data.source_path,
		"frames": data.frame_count(),
		"duration": data.duration(),
		"start_time": data.start_time(),
		"end_time": data.end_time(),
		"coordinates": data.coordinate_names().size(),
		"converted_from_degrees": data.converted_columns.size(),
	}
	motion_loaded.emit(info)
	EventBus.motion_loaded.emit(info)

	apply_time(_time)
	if autoplay:
		play()


func play() -> void:
	if _motion == null:
		return
	_playing = true
	EventBus.playback_state_changed.emit(true)


func pause() -> void:
	_playing = false
	EventBus.playback_state_changed.emit(false)


func stop() -> void:
	_playing = false
	seek(_motion.start_time() if _motion != null else 0.0)
	EventBus.playback_state_changed.emit(false)


func seek(t: float) -> void:
	if _motion == null:
		return
	_time = clampf(t, _motion.start_time(), _motion.end_time())
	apply_time(_time)


## Seek by frame index rather than time.
func seek_frame(index: int) -> void:
	if _motion == null or _motion.frame_count() == 0:
		return
	var clamped := clampi(index, 0, _motion.frame_count() - 1)
	_time = _motion.times[clamped]
	ModelManager.set_grf_time(_time)
	_apply_values(_motion.frame_at(clamped), _motion.activations_at(clamped))
	_emit_time()


func _process(delta: float) -> void:
	if not _playing or _motion == null:
		return

	_time += delta * playback_speed

	if _time > _motion.end_time():
		if loop:
			# Wrap rather than reset, so speed > 1 does not drift.
			var span := _motion.duration()
			_time = _motion.start_time() if span <= 0.0 else _motion.start_time() + fmod(_time - _motion.start_time(), span)
		else:
			_time = _motion.end_time()
			_playing = false
			EventBus.playback_state_changed.emit(false)
			playback_finished.emit()

	apply_time(_time)


## Sample the motion at `t` and push it all the way through to the scene.
func apply_time(t: float) -> void:
	if _motion == null:
		return
	# Before _apply_values, not after: that is what refreshes the scene, and the
	# ground-reaction overlay is sampled at this clock. Waiting for the
	# playback_time_changed listener to carry it would draw the arrows one frame
	# behind the pose.
	ModelManager.set_grf_time(t)
	_apply_values(_motion.sample(t), _motion.sample_activations(t))
	_emit_time()


func _apply_values(values: Dictionary, activations: Dictionary = {}) -> void:
	if not ModelManager.has_model():
		return
	# One bulk write + a single realizePosition, then one data pull.
	if not values.is_empty():
		ModelManager.apply_coordinates(values)
	# States files also carry muscle activations; write them so the activation
	# colouring reflects the file rather than the model's default equilibrium.
	# Setting the state variables invalidates Dynamics, which the muscle-colour
	# read (compute_muscle_activations) re-realizes.
	if not activations.is_empty():
		ModelManager.apply_muscle_activations(activations)
	if _scene != null and _scene.is_built():
		_scene.refresh_from_model()


func _emit_time() -> void:
	EventBus.playback_time_changed.emit(_time, current_frame_index())


func current_frame_index() -> int:
	if _motion == null or _motion.frame_count() == 0:
		return 0
	var n := _motion.frame_count()
	for i in range(n):
		if _motion.times[i] >= _time:
			return i
	return n - 1
