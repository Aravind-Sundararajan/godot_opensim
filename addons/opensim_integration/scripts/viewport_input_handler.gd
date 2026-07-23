extends TextureRect

# This script forwards input events from the TextureRect to the SubViewport
# This enables camera controls like rotation and zooming to work properly

@onready var viewport = $SubViewport

func _ready():
	# Make sure mouse filtering is set to pass through
	mouse_filter = Control.MOUSE_FILTER_PASS
	
	# Check if we're connected to a viewport
	if not has_node("SubViewport"):
		push_error("ViewportInputHandler: No SubViewport node found as child")

func _gui_input(event):
	# Skip if viewport is null
	if not viewport:
		return
		
	# Forward all input events to the viewport
	if event is InputEventMouse:
		# Adjust mouse position relative to the viewport
		var adjusted_event = event.duplicate()
		# Convert Vector2i to Vector2 to fix the type mismatch
		var viewport_size = Vector2(viewport.size.x, viewport.size.y)
		adjusted_event.position = event.position * viewport_size / size
		
		# For debugging mouse motion events
		#if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
			# Print debug info for right-click drag
			#print("Forwarding mouse motion during right-click: ", adjusted_event.position)
			
		# Forward the event to the viewport
		viewport.push_input(adjusted_event)
		
		# Capture right-click and wheel events so they don't propagate
		if event is InputEventMouseButton and (
			event.button_index == MOUSE_BUTTON_RIGHT or
			event.button_index == MOUSE_BUTTON_WHEEL_UP or
			event.button_index == MOUSE_BUTTON_WHEEL_DOWN
		):
			accept_event() # This is equivalent to get_viewport().set_input_as_handled()
	
	# Forward keyboard events
	elif event is InputEventKey:
		viewport.push_input(event) 
