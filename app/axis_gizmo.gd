extends Control
class_name OSimAxisGizmo

## Corner overlay showing which way X, Y and Z point for the current camera.
##
## Drawn in 2D from the camera's basis rather than rendered as a second 3D
## viewport: it costs one _draw() per frame instead of a whole extra render pass,
## which matters on the web build, and it can never be occluded by the model.

## World axes, in OpenSim's convention as Godot sees it after import.
const AXES: Array[Vector3] = [Vector3.RIGHT, Vector3.UP, Vector3.BACK]
const LABELS: Array[String] = ["X", "Y", "Z"]
const COLORS: Array[Color] = [
	Color(0.91, 0.35, 0.38),   # X
	Color(0.45, 0.82, 0.42),   # Y
	Color(0.36, 0.58, 0.94),   # Z
]

const TIP_RADIUS := 7.0
const LINE_WIDTH := 2.0

var camera: Camera3D

var _font: Font
var _font_size := 11


func _ready() -> void:
	# Passive: the gizmo is a readout, not a control, and must never eat a click
	# meant for the viewport underneath it.
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(74, 74)
	_font = ThemeDB.fallback_font


func _process(_delta: float) -> void:
	if camera != null:
		queue_redraw()


func _draw() -> void:
	if camera == null:
		return

	# Into camera space: the basis inverse turns a world direction into one
	# relative to where the camera is looking.
	var to_camera := camera.global_transform.basis.inverse()
	var centre := size * 0.5
	var radius: float = minf(size.x, size.y) * 0.5 - TIP_RADIUS - 2.0

	# Each axis contributes a positive and a negative end. Collect them all,
	# then draw back-to-front so the near ends sit on top.
	var ends: Array = []
	for i in AXES.size():
		var local: Vector3 = to_camera * AXES[i]
		# Godot cameras look down -Z, so a more negative z is further away.
		ends.append({
			"offset": Vector2(local.x, -local.y) * radius,
			"depth": local.z,
			"color": COLORS[i],
			"label": LABELS[i],
			"positive": true,
		})
		ends.append({
			"offset": Vector2(-local.x, local.y) * radius,
			"depth": -local.z,
			"color": COLORS[i],
			"label": "",
			"positive": false,
		})
	ends.sort_custom(func(a, b): return a["depth"] < b["depth"])

	for end in ends:
		var tip: Vector2 = centre + end["offset"]
		var color: Color = end["color"]
		if end["positive"]:
			draw_line(centre, tip, color, LINE_WIDTH, true)
			draw_circle(tip, TIP_RADIUS, color)
			var label: String = end["label"]
			var text_size := _font.get_string_size(
				label, HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size)
			draw_string(_font, tip + Vector2(-text_size.x * 0.5, text_size.y * 0.32),
				label, HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size, Color(0.06, 0.06, 0.08))
		else:
			# Negative ends are hollow, so the axis reads as a direction rather
			# than a bar with two identical heads.
			draw_circle(tip, TIP_RADIUS - 1.5, Color(color, 0.30))
			draw_arc(tip, TIP_RADIUS - 1.5, 0.0, TAU, 16, color, 1.0, true)
