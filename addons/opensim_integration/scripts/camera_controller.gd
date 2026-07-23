extends Camera3D

# Camera control parameters
@export var rotation_speed: float = 0.005
@export var zoom_speed: float = 0.1
@export var min_zoom: float = 0.5
@export var max_zoom: float = 10.0
@export var smoothness: float = 0.15  # Lower = smoother but slower, higher = faster but less smooth

# Camera state
var is_rotating: bool = false
var initial_rotation: Vector3
var initial_mouse_pos: Vector2
var current_distance: float
var target_position: Vector3 = Vector3.ZERO
var camera_pivot: Vector3 = Vector3.ZERO

# Lerp targets
var target_rotation: Vector3
var target_distance: float

func _ready():
	# Store initial position as our zoom reference
	current_distance = transform.origin.length()
	target_distance = current_distance
	target_rotation = rotation
	camera_pivot = Vector3.ZERO

func _process(delta):
	# Smoothly transition to target rotation
	rotation = rotation.lerp(target_rotation, smoothness)
	
	# Smoothly transition to target distance
	current_distance = lerp(current_distance, target_distance, smoothness)
	
	# Update position based on current distance
	var forward = -transform.basis.z.normalized()
	transform.origin = camera_pivot + forward * -current_distance

func _input(event):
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
		
		# Calculate target rotation - no need to duplicate Vector3
		target_rotation = Vector3(initial_rotation.x, initial_rotation.y, initial_rotation.z)
		target_rotation.y -= delta.x * rotation_speed
		target_rotation.x = clamp(initial_rotation.x - delta.y * rotation_speed, -PI/2, PI/2)
		
		get_viewport().set_input_as_handled()

func zoom_camera(zoom_amount):
	# Calculate new target distance, clamping between min and max zoom
	target_distance = clamp(target_distance + zoom_amount, min_zoom, max_zoom)
