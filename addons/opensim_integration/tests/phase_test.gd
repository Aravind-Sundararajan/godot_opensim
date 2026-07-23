extends Node3D

const MODEL := "res://addons/opensim_integration/models/Arm26/arm26.osim"
const MOTION := "res://addons/opensim_integration/models/Arm26/OutputReference/ComputedMuscleControl/Results/arm26_Kinematics_q.sto"

var _failures: Array[String] = []
# Must be a member: GDScript lambdas capture locals by value.
var _loaded_info: Dictionary = {}


## Minimum number of assertions a complete run performs. Guards against the
## suite reporting PASS when a compile error or early return silently skipped
## whole sections -- an empty failure list is not on its own evidence of success.
const EXPECTED_MIN_CHECKS := 100

var _checks_run: int = 0


func _ready() -> void:
	_run()

	if _checks_run < EXPECTED_MIN_CHECKS:
		_failures.append(
			"only %d assertions ran, expected at least %d -- a section was skipped (check stderr for compile errors)"
			% [_checks_run, EXPECTED_MIN_CHECKS])

	print("\n%d assertions run" % _checks_run)
	print("RESULT: ", "PASS" if _failures.is_empty() else "FAIL")
	for f in _failures:
		print("  - ", f)
	get_tree().quit(0 if _failures.is_empty() else 1)


func _check(condition: bool, label: String) -> void:
	_checks_run += 1
	print(("  OK   " if condition else "  FAIL ") + label)
	if not condition:
		_failures.append(label)


func _run() -> void:
	print("== autoloads ==")
	_check(ModelManager != null, "ModelManager autoload present")
	_check(EventBus != null, "EventBus autoload present")

	EventBus.model_loaded.connect(func(info): _loaded_info = info)

	print("\n== load ==")
	var abs_path := ProjectSettings.globalize_path(MODEL)
	var ok := ModelManager.load_model(abs_path)
	_check(ok, "load_model() succeeded")
	if not ok:
		return

	_check(ModelManager.has_model(), "has_model()")
	_check(not _loaded_info.is_empty(), "model_loaded signal fired")
	_check(_loaded_info.get("num_bodies", 0) > 0, "model_loaded payload populated")

	var bodies := ModelManager.get_body_names()
	var coords := ModelManager.get_coordinate_names()
	var joints := ModelManager.get_joint_names()
	print("  bodies=%d coords=%d joints=%d" % [bodies.size(), coords.size(), joints.size()])
	_check(bodies.size() > 0, "bodies cached")
	_check(coords.size() > 0, "coordinates cached")
	_check(joints.size() > 0, "joint frames cached")

	print("\n== transforms ==")
	var frame := ModelManager.compute_transforms()
	_check(frame.has("bodies") and frame.has("joints"), "compute_transforms() categorised")
	_check(frame["bodies"].size() == bodies.size(), "one transform per body")
	var probe_body: String = bodies[bodies.size() - 1]
	_check(frame["bodies"][probe_body] is Transform3D, "transform is Transform3D")

	print("\n== scene build ==")
	var scene := OpenSimScene.new()
	scene.name = "OpenSimScene"
	add_child(scene)
	scene.build_from_manager()
	_check(scene.is_built(), "scene built")
	_check(scene.get_body_node(probe_body) != null, "body node exists for '%s'" % probe_body)

	var mesh_count := scene.find_children("*", "MeshInstance3D", true, false).size()
	print("  mesh instances: ", mesh_count)
	_check(mesh_count > 0, "geometry loaded into scene")

	print("\n== FK drives the scene ==")
	# The load-bearing test: change a coordinate and confirm a body node moved.
	var probe_coord: String = coords[0]
	var info := ModelManager.get_coordinate_info(probe_coord)
	print("  coordinate '%s' value=%.4f range=[%.4f, %.4f]" % [
		probe_coord, info["value"], info["min"], info["max"]])

	var node := scene.get_body_node(probe_body)
	var before: Transform3D = node.transform

	var target: float = info["value"] + (info["max"] - info["value"]) * 0.5
	if is_equal_approx(target, info["value"]):
		target = info["min"] + (info["value"] - info["min"]) * 0.5
	ModelManager.set_coordinate_value(probe_coord, target)
	scene.refresh_from_model()

	var after: Transform3D = node.transform
	print("  before origin=", before.origin, "  after origin=", after.origin)
	_check(ModelManager.is_position_realized(), "position realized after setValue")
	_check(not before.is_equal_approx(after), "body node transform changed with coordinate")

	print("\n== visibility ==")
	scene.set_category_visible(OpenSimScene.CATEGORY_JOINTS, false)
	_check(not scene.is_category_visible(OpenSimScene.CATEGORY_JOINTS), "category toggles off")
	scene.set_category_visible(OpenSimScene.CATEGORY_JOINTS, true)

	print("\n== bounds ==")
	var bounds := scene.compute_bounds()
	print("  bounds size=", bounds.size)
	_check(bounds.size.length() > 0.0, "non-empty scene bounds")

	_test_markers(scene, coords)
	_test_new_bindings(coords)
	_test_drag_rig()
	_test_muscles(coords)
	_test_muscle_visualizer(scene)
	_test_coordinate_panel(coords)
	_test_motion(scene, probe_body)
	# These two reload the model, replacing ModelManager's current model and
	# invalidating everything above, so they run last.
	_test_drag_to_pose(probe_body)
	_test_app_shell()


func _test_app_shell() -> void:
	print("\n== app shell (GUI step 1) ==")

	var packed: PackedScene = load("res://app/osim_app.tscn")
	_check(packed != null, "app scene loads")
	if packed == null:
		return

	var app: Control = packed.instantiate()
	add_child(app)

	var app_scene: OpenSimScene = app.get_node("%OpenSimScene")
	_check(app_scene != null, "app contains an OpenSimScene node")
	var empty_state: Label = app.get_node("%EmptyStateLabel")
	_check(empty_state.visible, "empty state shown before any model is loaded")

	app.load_model(ProjectSettings.globalize_path(MODEL))
	_check(ModelManager.has_model(), "app load_model() goes through ModelManager")
	_check(app_scene.is_built(), "app scene built after load")
	_check(not empty_state.visible, "empty state hidden once a model is loaded")

	var status: Label = app.get_node("%StatusLabel")
	_check("arm26" in status.text, "status bar reports the loaded model")

	var camera: Camera3D = app.get_node("%ModelViewer/Camera3D")
	print("  camera pivot=%s target_distance=%.3f" % [
		camera.camera_pivot, camera.target_distance])
	_check(camera.camera_pivot != Vector3.ZERO, "camera framed on model bounds")

	app._on_files_dropped(PackedStringArray(["not_a_model.txt"]))
	_check("osim" in status.text, "non-.osim drop is rejected with a message")

	print("\n== app coordinate panel + toggles (GUI step 2) ==")
	var panel: OSimCoordinatePanel = app.get_node("%CoordinatePanel")
	_check(panel != null, "app contains a coordinate panel")
	_check(panel._rows.size() == ModelManager.get_coordinate_names().size(),
		"panel has one row per coordinate")

	var muscles_toggle: CheckButton = app.get_node("%ToggleMuscles")
	_check(muscles_toggle.button_pressed, "muscles default to visible")
	_check(not app_scene.show_muscle_activation, "activation defaults to off")

	muscles_toggle.button_pressed = false  # emits toggled
	_check(not app_scene.is_category_visible(OpenSimScene.CATEGORY_MUSCLES),
		"muscles toggle hides the category")
	muscles_toggle.button_pressed = true
	_check(app_scene.is_category_visible(OpenSimScene.CATEGORY_MUSCLES),
		"muscles toggle shows the category again")

	var activation_toggle: CheckButton = app.get_node("%ToggleActivation")
	activation_toggle.button_pressed = true
	_check(app_scene.show_muscle_activation, "activation toggle drives the scene flag")
	activation_toggle.button_pressed = false

	print("\n== app transport + timeline (GUI step 3) ==")
	var play_button: Button = app.get_node("%PlayPauseButton")
	var slider: HSlider = app.get_node("%TimeSlider")
	_check(play_button.disabled and not slider.editable,
		"transport disabled before a motion is loaded")

	app.load_motion(ProjectSettings.globalize_path(MOTION))
	var player: OSimMotionPlayer = app.get_node("%MotionPlayer")
	_check(player.get_motion() != null, "app loads a motion through the player")
	_check(not play_button.disabled and slider.editable,
		"transport enabled once a motion is loaded")
	_check(slider.max_value > slider.min_value, "timeline spans the motion range")

	# Scrubbing the timeline must move body nodes.
	var probe: String = ModelManager.get_body_names()[ModelManager.get_body_names().size() - 1]
	var body_node := app_scene.get_body_node(probe)
	var t_before: Transform3D = body_node.transform
	slider.value = slider.max_value  # emits value_changed -> seek
	_check(is_equal_approx(player.get_time(), slider.max_value), "scrub seeks the player")
	_check(not body_node.transform.is_equal_approx(t_before), "scrubbing moves body nodes")

	# The readback path must not fight the scrub: playback_time_changed writes the
	# slider back under suppression, and syncs the coordinate sliders.
	var coord0: String = ModelManager.get_coordinate_names()[0]
	var row_slider: HSlider = panel._rows[coord0]["slider"]
	var expected := ModelManager.get_coordinate_value(coord0)
	if panel._rows[coord0]["rotational"]:
		expected = rad_to_deg(expected)
	# Sliders quantize to their step (range/1000), so compare within one step.
	_check(absf(row_slider.value - expected) <= row_slider.step + 0.0001,
		"coordinate sliders track playback")

	play_button.pressed.emit()
	_check(player.is_playing(), "play button starts playback")
	_check(play_button.text == "Pause", "play button relabels while playing")
	player._process(0.05)
	_check(absf(slider.value - player.get_time()) < 0.001, "timeline follows playback")
	play_button.pressed.emit()
	_check(not player.is_playing(), "play button pauses on second press")

	print("\n== app selection: outliner, highlight, inspector (GUI step 4) ==")
	var outliner: Tree = app.get_node("%Outliner")
	var tree_root := outliner.get_root()
	_check(tree_root != null and tree_root.get_child_count() == 5,
		"outliner has five categories")
	var bodies_category := tree_root.get_first_child()
	_check(bodies_category.get_child_count() == ModelManager.get_body_names().size(),
		"outliner lists every body")

	var first_item := bodies_category.get_first_child()
	first_item.select(0)  # emits item_selected -> selection_changed
	var selected_name := first_item.get_text(0)
	var selected_node := app_scene.get_body_node(selected_name)
	var selected_meshes := selected_node.find_children("*", "MeshInstance3D", true, false)
	_check(not selected_meshes.is_empty()
		and selected_meshes[0].material_override == app._highlight_material,
		"tree selection highlights the body in 3D")

	var inspector_text: String = app.get_node("%Inspector")._content.text
	_check(selected_name in inspector_text, "inspector shows the selected body")

	# Viewport pick round-trip: a ray from in front of the model toward its
	# centre must hit a body, and selecting that body syncs the outliner.
	var centre := app_scene.compute_bounds().get_center()
	var picker: OSimDragPoseController = app.get_node("%DragPoseController")
	var hit := picker.pick_body(centre + Vector3(0, 0, 3), Vector3(0, 0, -1))
	_check(not hit.is_empty(), "viewport ray picks a body")
	if not hit.is_empty():
		EventBus.selection_changed.emit("body", hit["body"])
		var now_selected := outliner.get_selected()
		_check(now_selected != null and now_selected.get_text(0) == hit["body"],
			"viewport pick selects the body in the outliner")
		var hit_meshes := app_scene.get_body_node(hit["body"]).find_children(
			"*", "MeshInstance3D", true, false)
		_check(not hit_meshes.is_empty()
			and hit_meshes[0].material_override == app._highlight_material,
			"highlight follows the new selection")

	print("\n== app drag-to-pose (GUI step 5) ==")
	_check(ModelManager.has_drag_rig(), "app loads models with a drag rig")

	# Make the TextureRect -> SubViewport scaling 1:1 so synthetic event
	# positions map directly to viewport pixels (headless containers have no
	# layout pass, so size would otherwise be zero).
	var container: TextureRect = app.get_node("%ViewportContainer")
	container.size = Vector2(app.get_node("%SubViewport").size)

	var reg_slider: HSlider = app.get_node("%RegWeightSlider")
	reg_slider.value = 0.05
	_check(is_equal_approx(ModelManager.get_pose_solver().get_regularization_weight(), 0.05),
		"regularization slider drives the solver")
	reg_slider.value = 0.0

	var pose_toggle: CheckButton = app.get_node("%TogglePose")
	pose_toggle.button_pressed = true
	_check(app._pose_mode, "pose toggle enables pose mode")

	var screen := camera.unproject_position(app_scene.compute_bounds().get_center())
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = screen
	app._on_viewport_gui_input(press)
	_check(picker.is_dragging(), "pose-mode press starts a drag")
	_check(app._drag_sphere.visible, "drag target sphere appears")

	var cam_rmb := InputEventMouseButton.new()
	cam_rmb.button_index = MOUSE_BUTTON_RIGHT
	cam_rmb.pressed = true
	cam_rmb.position = screen
	camera._input(cam_rmb)
	_check(not camera.is_rotating, "camera ignores input while dragging")

	var before_drag := ModelManager.get_coordinate_values()
	var motion := InputEventMouseMotion.new()
	motion.position = screen + Vector2(40, 25)
	app._on_viewport_gui_input(motion)
	var after_drag := ModelManager.get_coordinate_values()
	var drag_moved := false
	for coord_name in after_drag:
		if not is_equal_approx(after_drag[coord_name], before_drag[coord_name]):
			drag_moved = true
	_check(drag_moved, "pose drag articulates coordinates via IK")

	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = motion.position
	app._on_viewport_gui_input(release)
	_check(not picker.is_dragging() and not app._drag_sphere.visible,
		"release ends the drag and hides the sphere")

	var pin_coord: String = ModelManager.get_coordinate_names()[0]
	panel.set_coordinate_pinned(pin_coord, true)
	_check(picker.pinned_coordinates.has(pin_coord),
		"pinned coordinate reaches the drag controller")
	panel.set_coordinate_pinned(pin_coord, false)
	_check(not picker.pinned_coordinates.has(pin_coord), "unpinning clears the pin")
	pose_toggle.button_pressed = false

	print("\n== obj parser: vertex-only faces ==")
	# OpenSim geometry OBJs often write faces as "f 1 2 3" (no /vt/vn); the
	# parser used to crash indexing the missing texture slot.
	var obj_no_uv := "v 0 0 0\nv 1 0 0\nv 0 1 0\nv 1 1 0\nf 1 2 3\nf 1 2 3 4\n"
	var parsed: Mesh = ObjParse.load_obj_from_buffer(obj_no_uv, {})
	_check(parsed != null and parsed.get_surface_count() > 0,
		"vertex-only .obj parses into a mesh")
	if parsed != null and parsed.get_surface_count() > 0:
		var arrays := parsed.surface_get_arrays(0)
		_check(arrays[Mesh.ARRAY_VERTEX].size() == 9,
			"tri + quad triangulate to 3 faces")
		var parsed_normals = arrays[Mesh.ARRAY_NORMAL]
		var normals_ok: bool = parsed_normals != null \
			and parsed_normals.size() == arrays[Mesh.ARRAY_VERTEX].size()
		if normals_ok:
			for n in parsed_normals:
				if n.length() < 0.9:
					normals_ok = false
		_check(normals_ok, "missing normals are generated for shading")

	print("\n== app polish: presets, persistence (GUI step 6) ==")
	app._on_view_preset(1)  # side
	_check(camera.rotation.is_equal_approx(Vector3(0.0, PI / 2.0, 0.0)),
		"side preset orients the camera")
	_check(camera.camera_pivot.is_equal_approx(app_scene.compute_bounds().get_center()),
		"preset frames the model bounds")
	app._on_view_preset(0)  # front

	app._save_settings()
	var config := ConfigFile.new()
	_check(config.load("user://osim_app.cfg") == OK, "settings file written")
	_check(config.get_value("paths", "last_model", "") == ProjectSettings.globalize_path(MODEL),
		"last model path persisted")
	var geometry_edit: LineEdit = app.get_node("%GeometryPathEdit")
	geometry_edit.text = "changed_by_test"
	app._load_settings()
	_check(geometry_edit.text != "changed_by_test", "settings restore overwrites the fields")

	app.queue_free()


func _test_drag_to_pose(probe_body: String) -> void:
	print("\n== drag-to-pose (phase 6) ==")

	var abs_path := ProjectSettings.globalize_path(MODEL)
	var ok := ModelManager.load_model(abs_path, "", true)
	_check(ok, "model reloads with drag rig")
	if not ok:
		return
	_check(ModelManager.has_drag_rig(), "pose solver available after rigged load")

	var rig_markers := 0
	for marker_name in ModelManager.get_marker_names():
		if marker_name.begins_with("__drag_"):
			rig_markers += 1
	print("  rig markers installed: %d (bodies: %d)" % [
		rig_markers, ModelManager.get_body_names().size()])
	_check(rig_markers == ModelManager.get_body_names().size(), "one rig marker per body")

	# IMPORTANT: do not grab the body ORIGIN. In OpenSim a child body's origin
	# normally sits at its joint centre, so rotating that joint moves the origin
	# not at all -- dragging it is degenerate and the solve looks broken. Real
	# use grabs wherever the user's ray hit the mesh; here we grab a point part
	# way down the forearm so both DOFs actually influence it.
	const GRAB_LOCAL := Vector3(0.0, -0.25, 0.0)

	var state := ModelManager.get_state()
	var solver := ModelManager.get_pose_solver()
	_check(solver.set_grab_point(probe_body, GRAB_LOCAL), "grab point set on rig marker")
	state.invalidatePosition()
	ModelManager.realize_position()

	var rig_marker := ModelManager.get_marker(GodotOpenSimPoseSolver.drag_marker_name(probe_body))
	_check(rig_marker != null, "rig marker retrievable")
	if rig_marker == null:
		return

	# Round-trip test. An arbitrary offset target is usually UNREACHABLE -- the
	# arm hangs extended, so pulling further down exceeds its length and the IK
	# correctly stops short, which is indistinguishable from a broken solve.
	# Instead: pose the model, record where the grab point lands, reset, and ask
	# the IK to find its way back. The target is then reachable by construction.
	var coord_names := ModelManager.get_coordinate_names()
	var pose := {coord_names[0]: 0.5, coord_names[1]: 0.5}
	ModelManager.apply_coordinates(pose)
	state.invalidatePosition()
	ModelManager.realize_position()
	var target: Vector3 = rig_marker.getLocationInGround(state)
	print("  reference pose %s puts the grab point at %s" % [str(pose), target])

	ModelManager.apply_coordinates({coord_names[0]: 0.0, coord_names[1]: 0.0})
	state.invalidatePosition()
	ModelManager.realize_position()
	var start_world: Vector3 = rig_marker.getLocationInGround(state)
	print("  reset to zero pose, grab point at %s" % start_world)

	var before_values := ModelManager.get_coordinate_values()
	var result := ModelManager.drag_to(probe_body, GRAB_LOCAL, target)

	print("  converged=%s marker_error=%.5f error='%s'" % [
		result.get("converged"), result.get("marker_error", -1.0), result.get("error", "")])
	_check(result.get("converged", false), "IK solve converged")
	if not result.get("converged", false):
		return

	# The solve must have actually moved the model.
	var after_values: Dictionary = result["coordinate_values"]
	var moved_coords: Array[String] = []
	for coord_name in after_values:
		if not is_equal_approx(after_values[coord_name], before_values.get(coord_name, 0.0)):
			moved_coords.append(coord_name)
	print("  coordinates changed by the solve: ", moved_coords)
	_check(moved_coords.size() > 0, "IK changed at least one coordinate")

	# The grab point must end up substantially closer to the target -- not merely
	# "not worse", which a degenerate solve would also satisfy.
	var end_world: Vector3 = rig_marker.getLocationInGround(state)
	var before_dist := start_world.distance_to(target)
	var after_dist := end_world.distance_to(target)
	print("  grab point now at %s" % end_world)
	print("  distance to target: %.5f -> %.5f (%.1f%% closer)" % [
		before_dist, after_dist, (1.0 - after_dist / before_dist) * 100.0])
	# The target is reachable by construction, so the IK should essentially land
	# on it rather than merely improve. The residual is the regularization
	# tug-of-war, quantified just below.
	_check(after_dist < 0.02, "IK reached the target (within 2cm)")
	_check(is_equal_approx(after_dist, result.get("marker_error", -1.0)),
		"reported marker_error matches the measured distance")

	# Show the tradeoff explicitly: the weak CoordinateReferences that stop IK
	# flailing unrelated joints also stop it landing exactly on the target.
	print("  regularization tradeoff (same reachable target):")
	for weight in [0.0, 0.01, 0.1]:
		ModelManager.apply_coordinates({coord_names[0]: 0.0, coord_names[1]: 0.0})
		state.invalidatePosition()
		ModelManager.realize_position()
		ModelManager.get_pose_solver().set_regularization_weight(weight)
		var r := ModelManager.drag_to(probe_body, GRAB_LOCAL, target)
		print("    weight=%-5s residual=%.5f m" % [weight, r.get("marker_error", -1.0)])
	ModelManager.get_pose_solver().set_regularization_weight(0.01)

	# Pinning a coordinate must hold it fixed through a solve.
	var pin: String = ModelManager.get_coordinate_names()[0]
	var pinned_before := ModelManager.get_coordinate_value(pin)
	var target2: Vector3 = end_world + Vector3(0.05, 0.05, 0.0)
	var pinned_result := ModelManager.drag_to(
		probe_body, GRAB_LOCAL, target2, PackedStringArray([pin]))
	var pinned_after := ModelManager.get_coordinate_value(pin)
	print("  pinned '%s': %.6f -> %.6f (converged=%s)" % [
		pin, pinned_before, pinned_after, pinned_result.get("converged")])
	_check(is_equal_approx(pinned_before, pinned_after), "pinned coordinate held fixed")

	# An unknown body must fail softly rather than crash.
	var bad := ModelManager.drag_to("no_such_body", Vector3.ZERO, Vector3.ZERO)
	_check(not bad.get("converged", true), "unknown body fails without converging")
	print("  unknown body error: '%s'" % bad.get("error", ""))

	_test_drag_controller(probe_body)
	_test_editor_dock()


func _test_editor_dock() -> void:
	print("\n== editor dock (rewired to native) ==")

	var handler = preload("res://addons/opensim_integration/scripts/opensim_handler.gd").new()
	var dock = preload("res://addons/opensim_integration/ui/opensim_dock.tscn").instantiate()
	add_child(dock)
	dock.setup(handler)
	_check(true, "dock instantiates and wires to the handler")

	# Loading must go through the native bindings and report what OpenSim parsed.
	var ok: bool = handler.load_model(ProjectSettings.globalize_path(MODEL))
	_check(ok, "dock handler loads a model natively")
	if not ok:
		dock.queue_free()
		return

	var info: Dictionary = handler.current_model
	print("  summary: %s" % str(info))
	_check(info.get("bodies", 0) > 0, "handler reports real body count")
	_check(info.get("muscles", 0) > 0, "handler reports real muscle count")
	_check(info.get("coordinates", 0) > 0, "handler reports real coordinate count")

	# The old handler ignored the file and always produced the same hardcoded
	# gait skeleton; Arm26 has 3 bodies, so a stale value would show up here.
	_check(info.get("bodies", 0) == ModelManager.get_body_names().size(),
		"handler body count matches the model, not a hardcoded skeleton")

	_check(handler.recent_models.size() > 0, "recent models recorded")

	# Export writes real JSON.
	var export_path := "user://dock_export_test.json"
	_check(handler.export_model_to_godot(export_path), "export writes JSON")
	var f := FileAccess.open(export_path, FileAccess.READ)
	if f != null:
		var parsed = JSON.parse_string(f.get_as_text())
		f.close()
		_check(parsed != null and parsed.has("bodies"), "exported JSON is valid and populated")
		DirAccess.remove_absolute(ProjectSettings.globalize_path(export_path))

	dock.queue_free()
	handler.free()


func _test_drag_controller(probe_body: String) -> void:
	print("\n== drag controller (picking + plane) ==")

	# Rebuild a scene against the rigged model so the controller has body nodes.
	var scene := OpenSimScene.new()
	scene.name = "DragScene"
	add_child(scene)
	scene.build_from_manager()

	# Aim at a specific body's geometry, NOT the whole-scene centroid: with
	# separated segments the overall centre often sits in empty space between
	# them, so a ray through it legitimately hits nothing.
	var probe_node: Node3D = scene.get_body_node(probe_body)
	_check(probe_node != null, "probe body node present in drag scene")
	if probe_node == null:
		return
	var probe_bounds := _node_world_bounds(probe_node)
	print("  '%s' bounds centre=%s size=%s" % [
		probe_body, probe_bounds.get_center(), probe_bounds.size])
	_check(probe_bounds.size.length() > 0.0, "probe body has geometry bounds")

	var aim := probe_bounds.get_center()
	var camera := Camera3D.new()
	add_child(camera)
	camera.global_position = aim + Vector3(0, 0, maxf(probe_bounds.size.length() * 3.0, 1.0))
	camera.look_at(aim, Vector3.UP)
	# Headless cameras need an explicit viewport size for ray projection.
	get_viewport().size = Vector2i(800, 600)

	var controller := OSimDragPoseController.new()
	add_child(controller)
	controller.setup(scene, camera)
	_check(not controller.is_dragging(), "controller starts idle")

	# Ray straight at that body's geometry must hit something.
	var hit := controller.pick_body(camera.global_position, (aim - camera.global_position).normalized())
	print("  ray at '%s' geometry hit: %s" % [probe_body, hit.get("body", "<none>")])
	_check(not hit.is_empty(), "ray through body geometry picks a body")

	# A ray pointing away must hit nothing.
	var miss := controller.pick_body(camera.global_position, camera.global_transform.basis.z.normalized())
	_check(miss.is_empty(), "ray pointing away picks nothing")

	# Full drag cycle through screen coordinates.
	var screen_centre := Vector2(400, 300)
	var started := controller.begin_drag(screen_centre)
	print("  begin_drag at screen centre: %s (body '%s')" % [started, controller.get_dragged_body()])
	_check(started, "begin_drag picks a body under the cursor")
	if not started:
		return
	_check(controller.is_dragging(), "controller reports dragging")

	# The plane projection must land on the drag plane, i.e. round-trip sanely.
	var projected = controller.project_to_drag_plane(screen_centre + Vector2(60, 40))
	_check(projected != null, "cursor projects onto the drag plane")

	var result := controller.update_drag(screen_centre + Vector2(60, 40))
	print("  update_drag converged=%s error=%.5f" % [
		result.get("converged"), result.get("marker_error", -1.0)])
	_check(result.get("converged", false), "drag update solves")

	controller.end_drag()
	_check(not controller.is_dragging(), "end_drag clears state")


## Merged world bounds of a node's mesh geometry (mirrors the controller's own).
func _node_world_bounds(node: Node3D) -> AABB:
	var bounds := AABB()
	var first := true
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


func _test_muscles(coords: PackedStringArray) -> void:
	print("\n== muscles ==")
	var model := ModelManager.get_model()
	var state := ModelManager.get_state()
	# Muscle path queries need the state realized to Position; earlier tests
	# left it invalidated.
	ModelManager.realize_position()

	var muscle_names: PackedStringArray = model.getMuscleNames()
	print("  muscles found: %d %s" % [muscle_names.size(), str(muscle_names)])
	_check(muscle_names.size() > 0, "getMuscleNames finds muscles in the ForceSet")
	if muscle_names.is_empty():
		return

	var probe: String = muscle_names[0]
	var path: PackedVector3Array = model.getMusclePath(probe, state)
	print("  '%s' path points: %d" % [probe, path.size()])
	if path.size() > 0:
		print("    origin=%s insertion=%s" % [path[0], path[path.size() - 1]])
	_check(path.size() >= 2, "muscle path has at least an origin and insertion")

	# Activation is a state variable, so Position is not enough -- the state has
	# to be realized to Dynamics or the query throws.
	model.realizeDynamics(state)
	var activation: float = model.getMuscleActivation(probe, state)
	print("  '%s' activation=%.4f (after realizeDynamics)" % [probe, activation])
	_check(activation > 0.0, "getMuscleActivation returns a non-zero activation")

	# An unknown muscle must fail softly, not crash.
	var missing: PackedVector3Array = model.getMusclePath("no_such_muscle", state)
	_check(missing.is_empty(), "unknown muscle returns an empty path")

	# Muscle paths must move with the model.
	var before := model.getMusclePath(probe, state)
	var info := ModelManager.get_coordinate_info(coords[0])
	ModelManager.set_coordinate_value(coords[0], info["max"] * 0.5)
	var after := model.getMusclePath(probe, state)

	var changed := false
	for i in range(mini(before.size(), after.size())):
		if not before[i].is_equal_approx(after[i]):
			changed = true
			break
	print("  path point[0]: %s -> %s" % [before[0], after[0]])
	_check(changed, "muscle path follows coordinate changes")


func _test_muscle_visualizer(scene: OpenSimScene) -> void:
	print("\n== muscle visualizer (phase 5) ==")
	var muscle_names := ModelManager.get_muscle_names()
	_check(muscle_names.size() > 0, "ModelManager caches muscle names")

	var node := scene.get_muscle_node(muscle_names[0])
	_check(node != null, "muscle node exists in scene")
	if node == null:
		return

	# Hidden by default? Muscles are visible but only updated when the category
	# is; make sure the category is on, then refresh.
	scene.set_category_visible(OpenSimScene.CATEGORY_MUSCLES, true)
	scene.show_muscle_activation = true
	scene.refresh_from_model()

	var mesh: ImmediateMesh = node.mesh
	print("  '%s' mesh surfaces after refresh: %d" % [muscle_names[0], mesh.get_surface_count()])
	_check(mesh.get_surface_count() > 0, "muscle polyline geometry was built")

	# Hiding the category must skip the rebuild entirely (the expensive path).
	scene.set_category_visible(OpenSimScene.CATEGORY_MUSCLES, false)
	var paths := ModelManager.compute_muscle_paths()
	_check(paths.size() == muscle_names.size(), "compute_muscle_paths covers every muscle")

	var activations := ModelManager.compute_muscle_activations()
	var total := 0.0
	for name in activations:
		total += activations[name]
	print("  summed activation across %d muscles: %.4f" % [activations.size(), total])
	_check(total > 0.0, "activations read back non-zero")

	scene.set_category_visible(OpenSimScene.CATEGORY_MUSCLES, true)


func _test_new_bindings(coords: PackedStringArray) -> void:
	print("\n== coordinate motion type / lock ==")
	var state := ModelManager.get_state()
	var probe: String = coords[0]

	var motion_type := ModelManager.get_coordinate_motion_type(probe)
	print("  '%s' motionType=%d (1=rotational, 2=translational)" % [probe, motion_type])
	_check(motion_type != ModelManager.MotionType.UNDEFINED, "getMotionType returns a real type")

	var types := ModelManager.get_coordinate_motion_types()
	_check(types.size() == coords.size(), "motion types for every coordinate")

	# setLocked / setClamped were previously unbound (only the Default variants).
	var coord := ModelManager.get_coordinate(probe)
	var was_locked: bool = coord.getLocked(state)
	ModelManager.set_coordinate_locked(probe, true)
	_check(coord.getLocked(state) == true, "setLocked(state, true) takes effect")
	ModelManager.set_coordinate_locked(probe, false)
	_check(coord.getLocked(state) == false, "setLocked(state, false) takes effect")
	ModelManager.set_coordinate_locked(probe, was_locked)

	var was_clamped: bool = coord.getClamped(state)
	ModelManager.set_coordinate_clamped(probe, not was_clamped)
	_check(coord.getClamped(state) == (not was_clamped), "setClamped(state, …) takes effect")
	ModelManager.set_coordinate_clamped(probe, was_clamped)


func _test_drag_rig() -> void:
	print("\n== drag rig prerequisites ==")
	# The rig must be installed BEFORE initSystem(), because adding markers
	# changes the multibody topology. So this builds a second, independent model
	# rather than reusing the one ModelManager already initialised.
	var model := GodotOpenSimModel.create_from_osim_file(
		ProjectSettings.globalize_path(MODEL))
	_check(model != null, "second model loaded for rig test")
	if model == null:
		return

	var body_set := model.getBodySet()
	var added := 0
	for i in range(body_set.getSize()):
		var body := body_set.get_by_index(i)
		var frame := body.asFrame()
		if frame == null:
			continue
		var marker := GodotOpenSimMarker.create_marker(
			"__drag_%s__" % body.getName(), frame, Vector3.ZERO)
		if marker != null:
			model.addMarker(marker)
			added += 1

	print("  drag markers added: %d of %d bodies" % [added, body_set.getSize()])
	_check(added == body_set.getSize(), "a drag marker was created per body")

	# Topology changed, so the system must be rebuilt.
	var state := model.initSystem()
	_check(state != null, "initSystem() succeeds after adding markers")
	if state == null:
		return

	var marker_set := model.getMarkerSet()
	print("  markers on model after rig install: ", marker_set.getSize())
	_check(marker_set.getSize() >= added, "rig markers present in the marker set")

	# A rig marker must report a position, and retarget when moved.
	var rig_marker := marker_set.get_by_name("__drag_%s__" % body_set.get_by_index(1).getName())
	_check(rig_marker != null, "rig marker retrievable by name")
	if rig_marker == null:
		return

	model.realizePosition(state)
	var origin_pos: Vector3 = rig_marker.getLocationInGround(state)

	rig_marker.set_location(Vector3(0.1, 0.0, 0.0))
	_check(rig_marker.get_location().is_equal_approx(Vector3(0.1, 0.0, 0.0)),
		"set_location writes the grab point property")

	# realizePosition() alone is a no-op when the state is already realized to
	# Position, so the cached world location would still be stale. The cache has
	# to be dropped first -- this is why GodotSimTKState.invalidatePosition()
	# exists.
	var stale_pos: Vector3 = rig_marker.getLocationInGround(state)
	model.realizePosition(state)
	state.invalidatePosition()
	model.realizePosition(state)
	var moved_pos: Vector3 = rig_marker.getLocationInGround(state)

	print("  grab point: %s -> (stale %s) -> %s" % [origin_pos, stale_pos, moved_pos])
	_check(not origin_pos.is_equal_approx(moved_pos),
		"set_location + invalidatePosition retargets the grab point")


func _test_markers(scene: OpenSimScene, coords: PackedStringArray) -> void:
	print("\n== markers ==")
	var marker_names := ModelManager.get_marker_names()
	print("  markers on model: ", marker_names.size())
	_check(marker_names.size() > 0, "markers cached from model")
	if marker_names.is_empty():
		return

	var probe: String = marker_names[0]
	var marker := ModelManager.get_marker(probe)
	_check(marker != null, "marker wrapper retrievable")

	# The binding that was previously missing entirely.
	var world_pos: Vector3 = marker.getLocationInGround(ModelManager.get_state())
	var local_pos: Vector3 = marker.get_location()
	print("  '%s' ground=%s local=%s" % [probe, world_pos, local_pos])
	_check(world_pos.length() > 0.0, "getLocationInGround returns a real position")

	var parent_frame := marker.getParentFrame()
	_check(parent_frame != null, "getParentFrame returns a frame wrapper")
	if parent_frame != null:
		print("  parent frame: ", parent_frame.getName())

	# set_location must round-trip.
	var original := local_pos
	marker.set_location(Vector3(0.111, 0.222, 0.333))
	var changed: Vector3 = marker.get_location()
	_check(changed.is_equal_approx(Vector3(0.111, 0.222, 0.333)), "set_location round-trips")
	marker.set_location(original)

	_check(scene.get_marker_node(probe) != null, "marker node exists in scene")

	# Markers must follow the model when a coordinate moves -- but only those
	# attached to a segment that actually moves. Arm26's markers include ones on
	# the fixed base, which correctly stay put, so assert that AT LEAST ONE
	# marker tracks rather than requiring it of an arbitrary one.
	var frame := ModelManager.compute_transforms()
	_check(frame.has("markers"), "compute_transforms includes markers")
	scene.apply_frame(frame)

	var before := {}
	for marker_name in marker_names:
		var node := scene.get_marker_node(marker_name)
		if node != null:
			before[marker_name] = node.transform.origin

	var info := ModelManager.get_coordinate_info(coords[0])
	ModelManager.set_coordinate_value(coords[0], info["min"])
	scene.refresh_from_model()

	var moved: Array[String] = []
	for marker_name in before:
		var node := scene.get_marker_node(marker_name)
		if not node.transform.origin.is_equal_approx(before[marker_name]):
			moved.append(marker_name)
			print("  '%s' moved %s -> %s" % [
				marker_name, before[marker_name], node.transform.origin])

	print("  markers tracking the model: %d of %d" % [moved.size(), before.size()])
	_check(moved.size() > 0, "at least one marker tracks coordinate changes")


func _test_coordinate_panel(coords: PackedStringArray) -> void:
	print("\n== coordinate panel (phase 3) ==")
	var panel := OSimCoordinatePanel.new()
	add_child(panel)

	var rows := panel.find_children("*", "HSlider", true, false)
	print("  sliders built: ", rows.size())
	_check(rows.size() == coords.size(), "one slider per coordinate")
	if rows.is_empty():
		return

	# Driving the slider must drive the model. Sliders show degrees for
	# rotational coordinates while the model stores radians, so compare in
	# model units.
	var slider := rows[0] as HSlider
	var rotational := ModelManager.get_coordinate_motion_type(coords[0]) == ModelManager.MotionType.ROTATIONAL
	var target: float = (slider.min_value + slider.max_value) * 0.5
	slider.value = target
	var expected: float = deg_to_rad(target) if rotational else target
	var model_value := ModelManager.get_coordinate_value(coords[0])
	print("  slider set to %.4f%s, model reads %.4f rad (expected %.4f)" % [
		target, "deg" if rotational else "", model_value, expected])
	_check(is_equal_approx(model_value, expected), "slider writes through to the model")

	# And a model-side change must sync back without re-driving the model.
	var min_in_model: float = deg_to_rad(slider.min_value) if rotational else slider.min_value
	ModelManager.apply_coordinates({coords[0]: min_in_model})
	panel.sync_from_model()
	_check(is_equal_approx(slider.value, slider.min_value), "sync_from_model updates slider")

	panel.queue_free()


func _test_motion(scene: OpenSimScene, probe_body: String) -> void:
	print("\n== motion playback (phase 4) ==")
	var mot_path := ProjectSettings.globalize_path(MOTION)
	if not FileAccess.file_exists(mot_path):
		_check(false, "motion file present at %s" % mot_path)
		return

	var loader := OSimMotionLoader.new()
	var data := loader.load_motion(mot_path, ModelManager.get_coordinate_names())
	_check(data != null, "motion loaded")
	if data == null:
		return

	print("  frames=%d duration=%.3fs columns=%s" % [
		data.frame_count(), data.duration(), str(data.coordinate_names())])
	print("  converted from degrees: ", data.converted_columns)
	_check(data.frame_count() > 0, "frames parsed")
	_check(data.coordinate_names().size() > 0, "columns matched to model coordinates")
	_check(data.converted_columns.size() > 0, "inDegrees=yes columns converted to radians")

	# Every column must be fully populated. Without this the packed-array
	# copy-on-index bug reads as a pass: counts look right, data is empty.
	var all_columns_full := true
	for coord_name in data.coordinate_names():
		var col: PackedFloat64Array = data.columns[coord_name]
		if col.size() != data.frame_count():
			all_columns_full = false
			print("    column '%s' has %d samples, expected %d" % [
				coord_name, col.size(), data.frame_count()])
	_check(all_columns_full, "every column has one sample per frame")
	if not all_columns_full:
		return

	# Degrees->radians must actually have shrunk the values.
	var first := data.frame_at(0)
	var raw_deg := 0.25601298  # r_elbow_flex, first row of the source file
	_check(first.has("r_elbow_flex"), "frame_at(0) returns coordinate values")
	if first.has("r_elbow_flex"):
		print("  r_elbow_flex frame0 = %.8f rad (source %.8f deg)" % [first["r_elbow_flex"], raw_deg])
		_check(is_equal_approx(first["r_elbow_flex"], deg_to_rad(raw_deg)), "degree conversion is correct")

	# Interpolation between samples.
	var t_mid := (data.times[0] + data.times[1]) * 0.5
	var mid := data.sample(t_mid)
	var a := data.frame_at(0)
	var b := data.frame_at(1)
	var expected: float = (a["r_elbow_flex"] + b["r_elbow_flex"]) * 0.5
	_check(is_equal_approx(mid["r_elbow_flex"], expected), "sample() interpolates between frames")

	# Out-of-range clamps.
	_check(not data.sample(-999.0).is_empty(), "sample() clamps below range")
	_check(not data.sample(999.0).is_empty(), "sample() clamps above range")

	print("\n== player drives the scene ==")
	var player := OSimMotionPlayer.new()
	add_child(player)
	player.set_scene(scene)
	player.set_motion(data)
	_check(player.get_duration() > 0.0, "player reports duration")

	var node := scene.get_body_node(probe_body)
	player.seek(data.start_time())
	var at_start: Transform3D = node.transform
	player.seek(data.end_time())
	var at_end: Transform3D = node.transform
	print("  start origin=", at_start.origin, "  end origin=", at_end.origin)
	_check(not at_start.is_equal_approx(at_end), "seeking moves the scene")

	# Playback advances time under _process.
	player.loop = false
	player.playback_speed = 1.0
	player.seek(data.start_time())
	player.play()
	_check(player.is_playing(), "play() sets playing")
	player._process(0.05)
	print("  after 0.05s tick, t=%.4f" % player.get_time())
	_check(player.get_time() > data.start_time(), "_process advances playback time")

	player.pause()
	_check(not player.is_playing(), "pause() stops playback")

	player.queue_free()
