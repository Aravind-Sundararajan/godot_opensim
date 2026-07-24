extends Camera3D

# Camera control parameters
@export var rotation_speed: float = 0.005
@export var zoom_speed: float = 0.1
@export var min_zoom: float = 0.5
@export var max_zoom: float = 10.0
@export var smoothness: float = 0.15  # Lower = smoother but slower, higher = faster but less smooth
## Pivot travel per pixel of middle-drag, as a fraction of camera distance.
const PAN_SPEED := 0.0016

# Camera state
var is_rotating: bool = false
var initial_rotation: Vector3
var initial_mouse_pos: Vector2
var current_distance: float
var target_position: Vector3 = Vector3.ZERO
var camera_pivot: Vector3 = Vector3.ZERO

# Middle-mouse pan: slide the pivot in the view plane instead of orbiting it.
var is_panning: bool = false
var _pan_start_pivot: Vector3
var _pan_start_follow_base: Vector3
var _pan_start_mouse: Vector2

# Lerp targets
var target_rotation: Vector3
var target_distance: float

# When set, camera input is suppressed while this controller drags the model --
# otherwise a pose drag would articulate the model and spin the camera at once.
var drag_controller: OSimDragPoseController = null

# -- Follow a body -------------------------------------------------------------
#
# Tracking is applied as an *offset* from where the body was when following was
# switched on, not by snapping the pivot onto the body. That way engaging follow
# never jumps the view, and orbiting/zooming while it is on still works normally
# -- the user's framing is preserved and the subject simply stops drifting out
# of frame during playback.

## Empty when not following anything.
var follow_body := ""
var _follow_origin := Vector3.ZERO
var _follow_engaged := false


## Start tracking `body_name`, anchored at its current world position. Pass an
## empty name to stop.
func set_follow_body(body_name: String, current_position: Vector3) -> void:
	follow_body = body_name
	_follow_engaged = not body_name.is_empty()
	_follow_origin = current_position
	_follow_base = camera_pivot


func clear_follow() -> void:
	set_follow_body("", Vector3.ZERO)


## Feed the tracked body's latest world position; the pivot shifts by however far
## it has moved since follow was engaged.
func update_follow(current_position: Vector3) -> void:
	if not _follow_engaged:
		return
	camera_pivot = _follow_base + (current_position - _follow_origin)


## Pivot at the moment following was engaged, so the offset is measured from a
## fixed reference rather than accumulating.
var _follow_base := Vector3.ZERO

func _ready():
	# Store initial position as our zoom reference
	current_distance = transform.origin.length()
	target_distance = current_distance
	target_rotation = rotation
	camera_pivot = Vector3.ZERO

func _process(delta):
	# Frame-rate independent smoothing factor (equivalent feel to the old
	# per-frame `smoothness` at 60 fps).
	var t = clampf(smoothness * delta * 60.0, 0.0, 1.0)

	# lerp_angle, NOT Vector3.lerp: `rotation` reads back normalized to
	# [-PI, PI] while target_rotation is unbounded, so a plain lerp takes the
	# long way around once a drag passes half a turn and the camera spins.
	rotation = Vector3(
		lerp_angle(rotation.x, target_rotation.x, t),
		lerp_angle(rotation.y, target_rotation.y, t),
		0.0)

	# Smoothly transition to target distance
	current_distance = lerp(current_distance, target_distance, t)
	
	# Update position based on current distance
	var forward = -transform.basis.z.normalized()
	transform.origin = camera_pivot + forward * -current_distance

func _input(event):
	if drag_controller != null and drag_controller.is_dragging():
		is_rotating = false
		return

	# Handle right-click rotation
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			if event.pressed:
				# Start rotation - store current state
				is_rotating = true
				initial_rotation = rotation
				initial_mouse_pos = event.position
				get_viewport().set_input_as_handled()
			else:
				# Stop rotation
				is_rotating = false
				get_viewport().set_input_as_handled()

		# Middle-click pans the pivot in the view plane.
		elif event.button_index == MOUSE_BUTTON_MIDDLE:
			if event.pressed:
				is_panning = true
				_pan_start_pivot = camera_pivot
				_pan_start_follow_base = _follow_base
				_pan_start_mouse = event.position
			else:
				is_panning = false
			get_viewport().set_input_as_handled()

		# Handle mouse wheel zoom
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP:
			# Zoom in
			zoom_camera(-zoom_speed)
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			# Zoom out
			zoom_camera(zoom_speed)
			get_viewport().set_input_as_handled()
	
	# Handle mouse motion while rotating
	elif event is InputEventMouseMotion and is_rotating:
		var delta = event.position - initial_mouse_pos

		# Keep yaw wrapped so the target never runs away from the normalized
		# readback, and stop pitch just short of the poles -- at exactly +/-90
		# the Euler decomposition flips and the view snaps around.
		target_rotation = Vector3(initial_rotation.x, initial_rotation.y, initial_rotation.z)
		target_rotation.y = wrapf(target_rotation.y - delta.x * rotation_speed, -PI, PI)
		target_rotation.x = clamp(
			initial_rotation.x - delta.y * rotation_speed, -PI / 2 + 0.01, PI / 2 - 0.01)

		get_viewport().set_input_as_handled()

	# Pan the pivot in the camera's own right/up plane. Scaled by distance so a
	# fixed cursor travel moves the same fraction of the frame at any zoom.
	elif event is InputEventMouseMotion and is_panning:
		var delta: Vector2 = event.position - _pan_start_mouse
		var scale := current_distance * PAN_SPEED
		var offset: Vector3 = (-transform.basis.x * delta.x + transform.basis.y * delta.y) * scale
		camera_pivot = _pan_start_pivot + offset
		# Carry the follow anchor with the pan, or the next follow update would
		# snap the pivot straight back to the tracked body.
		_follow_base = _pan_start_follow_base + offset
		get_viewport().set_input_as_handled()

func zoom_camera(zoom_amount):
	# Calculate new target distance, clamping between min and max zoom
	target_distance = clamp(target_distance + zoom_amount, min_zoom, max_zoom)

# Snap to a canonical view and frame the given bounds.
# Presets: "front" (+Z), "side" (+X), "top" (-Y down), "iso".
## The six orthogonal views plus an isometric, matching osim_render's set and
## its numpad shortcuts (1 / Shift+1 front-back, 3 / Shift+3 left-right,
## 7 / Shift+7 top-bottom) so screenshots from either tool line up.
## `immediate` snaps the transition so synchronous callers (the headless suite
## asserts on the same frame) see the final pose at once; the app passes false
## to ride the existing _process lerp for an eased transition.
func apply_preset(preset: String, bounds: AABB, immediate := true) -> void:
	var target := Vector3.ZERO
	match preset:
		"front":
			target = Vector3.ZERO
		"back":
			target = Vector3(0.0, PI, 0.0)
		"left":
			target = Vector3(0.0, -PI / 2.0, 0.0)
		"right", "side":
			target = Vector3(0.0, PI / 2.0, 0.0)
		"top":
			# Nudged off the pole: looking straight down makes the up vector
			# degenerate and the yaw undefined.
			target = Vector3(-PI / 2.0 + 0.001, 0.0, 0.0)
		"bottom":
			target = Vector3(PI / 2.0 - 0.001, 0.0, 0.0)
		"iso":
			target = Vector3(-PI / 6.0, PI / 4.0, 0.0)
		_:
			push_warning("[camera] unknown preset '%s'" % preset)
			return
	target_rotation = target
	frame_bounds(bounds)
	if immediate:
		# Snap the lerp so the preset lands this frame rather than eased.
		rotation = target
		current_distance = target_distance


# Frame the camera on an AABB: pivot at the centre, distance fitted to the
# extent. Zoom limits and wheel step rescale so zoom stays usable at any
# model size (biomech models range from ~0.5 m arms to full gait scenes).
func frame_bounds(bounds: AABB) -> void:
	camera_pivot = bounds.get_center()
	var radius = bounds.size.length() * 0.5
	if radius <= 0.0:
		radius = 1.0
	min_zoom = radius * 0.3
	max_zoom = radius * 8.0
	zoom_speed = radius * 0.2
	target_distance = clamp(radius * 2.2, min_zoom, max_zoom)
