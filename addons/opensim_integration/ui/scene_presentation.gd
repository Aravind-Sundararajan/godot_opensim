extends Node3D
class_name OSimScenePresentation

## Owns everything about how the viewport looks: the Environment, the light rig
## and the ground plane. Takes an OSimViewSettings and applies it in one call.
##
## The nodes are built in code rather than authored in the scene so there is
## exactly one place that knows the rig's shape. A widget that wants a warmer
## key light edits settings.key_energy and calls apply() -- it never reaches in
## and grabs $KeyLight.

const FLOOR_SHADER := preload(
	"res://addons/opensim_integration/shaders/floor.gdshader")

var settings := OSimViewSettings.new()

## The model scene, when one is wired up. Per-category colour/opacity/size lives
## on the same settings resource as the Environment and floor, so apply() has to
## reach the scene's materials too -- otherwise a panel change would light half
## the viewport and leave the model alone.
var scene: OpenSimScene = null

var _environment: Environment
var _key_light: DirectionalLight3D
var _fill_light: DirectionalLight3D
var _rim_light: DirectionalLight3D
var _floor: MeshInstance3D
var _floor_material: ShaderMaterial

## Bottom of the loaded model, for FloorPlacement.AUTO. Kept separately from the
## settings because it is derived from the scene, not chosen by the user.
var _content_floor := 0.0
var _has_content := false


func _ready() -> void:
	_build_rig()
	apply()


func _build_rig() -> void:
	var world_environment := WorldEnvironment.new()
	world_environment.name = "WorldEnvironment"
	_environment = Environment.new()
	world_environment.environment = _environment
	add_child(world_environment)

	_key_light = _make_light("KeyLight")
	_fill_light = _make_light("FillLight")
	_rim_light = _make_light("RimLight")

	_floor_material = ShaderMaterial.new()
	_floor_material.shader = FLOOR_SHADER

	var plane := PlaneMesh.new()
	plane.size = Vector2(settings.floor_size, settings.floor_size)
	_floor = MeshInstance3D.new()
	_floor.name = "Floor"
	_floor.mesh = plane
	_floor.material_override = _floor_material
	# The floor is a backdrop: it must never block a click meant for a body, and
	# casting its own shadow would just darken itself.
	_floor.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_floor)


func _make_light(light_name: String) -> DirectionalLight3D:
	var light := DirectionalLight3D.new()
	light.name = light_name
	add_child(light)
	return light


## Report the loaded model's extent so FloorPlacement.AUTO can sit the floor
## under it. Called after the scene is rebuilt; harmless to call repeatedly.
func set_content_bounds(bounds: AABB) -> void:
	if bounds.size == Vector3.ZERO:
		return
	_content_floor = bounds.position.y
	_has_content = true
	_apply_floor()


func apply() -> void:
	_apply_background()
	_apply_lights()
	_apply_floor()
	_apply_rendering()
	if scene != null:
		scene.apply_category_appearance(settings)


func _apply_background() -> void:
	if _environment == null:
		return
	if settings.background_mode == OSimViewSettings.BackgroundMode.GRADIENT:
		# Godot has no built-in vertical-gradient background, so the sky does the
		# work: a gradient sky shader would be another asset, but the built-in
		# ProceduralSkyMaterial already interpolates horizon->zenith, which is
		# exactly the two-stop gradient we want.
		var sky_material := ProceduralSkyMaterial.new()
		sky_material.sky_top_color = settings.background_top
		sky_material.sky_horizon_color = settings.background_bottom
		sky_material.ground_bottom_color = settings.background_bottom
		sky_material.ground_horizon_color = settings.background_bottom
		# No sun disc: this is a backdrop, not an outdoor scene.
		sky_material.sun_angle_max = 0.0
		sky_material.energy_multiplier = 1.0
		var sky := Sky.new()
		sky.sky_material = sky_material
		_environment.sky = sky
		_environment.background_mode = Environment.BG_SKY
	else:
		_environment.background_mode = Environment.BG_COLOR
		_environment.background_color = settings.background_color

	_environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_environment.ambient_light_color = settings.ambient_color
	_environment.ambient_light_energy = settings.ambient_energy


func _apply_lights() -> void:
	_orient(_key_light, settings.key_angle)
	_key_light.light_energy = settings.key_energy
	# Shadows on the key only. Three shadow-casting lights would triple the cost
	# for a soft-shadow look nobody asked for, and on the web build that matters.
	_key_light.shadow_enabled = settings.shadows_enabled

	_orient(_fill_light, settings.fill_angle)
	_fill_light.light_energy = settings.fill_energy
	_fill_light.shadow_enabled = false

	_orient(_rim_light, settings.rim_angle)
	_rim_light.light_energy = settings.rim_energy
	_rim_light.shadow_enabled = false


func _orient(light: DirectionalLight3D, angle: Vector2) -> void:
	if light == null:
		return
	light.rotation_degrees = Vector3(angle.x, angle.y, 0.0)


func _apply_floor() -> void:
	if _floor == null:
		return
	_floor.visible = settings.floor_visible

	var plane := _floor.mesh as PlaneMesh
	if plane != null:
		plane.size = Vector2(settings.floor_size, settings.floor_size)

	var height := settings.floor_height
	match settings.floor_placement:
		OSimViewSettings.FloorPlacement.AUTO:
			height = _content_floor if _has_content else 0.0
		OSimViewSettings.FloorPlacement.GROUND:
			height = 0.0
	_floor.position = Vector3(0.0, height, 0.0)

	_floor_material.set_shader_parameter("base_color", settings.floor_color)
	_floor_material.set_shader_parameter("line_color", settings.floor_line_color)
	_floor_material.set_shader_parameter("fade_color", _fade_target())
	_floor_material.set_shader_parameter("cell", settings.floor_cell)
	_floor_material.set_shader_parameter("major_every", settings.floor_major_every)
	_floor_material.set_shader_parameter("fade_start", settings.floor_fade_start)
	_floor_material.set_shader_parameter("fade_end", settings.floor_fade_end)
	_floor_material.set_shader_parameter("style", int(settings.floor_style))


## The floor dissolves into whatever the background actually is, so the quad's
## edge stays invisible when either is recoloured.
func _fade_target() -> Color:
	if settings.background_mode == OSimViewSettings.BackgroundMode.GRADIENT:
		return settings.background_bottom
	return settings.background_color


func _apply_rendering() -> void:
	if _environment == null:
		return
	_environment.ssao_enabled = settings.ssao_enabled
	_environment.glow_enabled = settings.glow_enabled
	_environment.tonemap_mode = settings.tonemap as Environment.ToneMapper


# -- Accessors, for tests and the appearance panel -----------------------------

func get_environment() -> Environment:
	return _environment


func get_key_light() -> DirectionalLight3D:
	return _key_light


func get_floor() -> MeshInstance3D:
	return _floor
