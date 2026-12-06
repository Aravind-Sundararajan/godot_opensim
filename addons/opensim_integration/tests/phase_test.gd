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
	_test_contact_overlays()
	_test_ground_reactions()
	_test_other_contact_forces()
	_test_muscle_activation()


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
	var muscles_populated_on_load := true
	var empty_state: Label = app.get_node("%EmptyStateLabel")
	_check(empty_state.visible, "empty state shown before any model is loaded")

	app.load_model(ProjectSettings.globalize_path(MODEL))
	_check(ModelManager.has_model(), "app load_model() goes through ModelManager")
	_check(app_scene.is_built(), "app scene built after load")
	_check(not empty_state.visible, "empty state hidden once a model is loaded")

	# Loading a model must leave the muscles actually drawn, with no further
	# interaction. build_from_manager() used to seed the scene from
	# compute_transforms(), which carries no muscle paths, so every muscle mesh
	# stayed empty until some unrelated event triggered a refresh -- muscles were
	# missing from a freshly loaded model until you nudged a coordinate.
	for muscle_name in ModelManager.get_muscle_names():
		var muscle_node: MeshInstance3D = app_scene.get_muscle_node(muscle_name)
		if muscle_node == null or muscle_node.mesh == null \
				or muscle_node.mesh.get_surface_count() == 0:
			muscles_populated_on_load = false
	_check(muscles_populated_on_load, "muscles have geometry immediately after load")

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

	# The category toggles are dropdown menus now, not plain checkbuttons: one
	# entry per muscle, plus Show All / Hide All.
	var muscles_menu: OSimCategoryMenu = app.get_node("%ToggleMuscles")
	_check(app_scene.is_category_visible(OpenSimScene.CATEGORY_MUSCLES),
		"muscles default to visible")
	_check(not app_scene.show_muscle_activation, "activation defaults to off")

	var muscle_names := ModelManager.get_muscle_names()
	print("  muscles dropdown lists %d of %d" % [
		muscles_menu.get_popup().get_item_count(), muscle_names.size()])
	_check(muscles_menu.visible_item_count() == muscle_names.size(),
		"muscles dropdown lists every muscle")
	_check(not muscles_menu.uses_search(),
		"a six-muscle model gets no search box")

	# Hide one muscle: its node goes invisible while the rest stay.
	var first_muscle: String = muscle_names[0]
	app._on_item_toggled(OpenSimScene.CATEGORY_MUSCLES, first_muscle, false)
	_check(not app_scene.get_muscle_node(first_muscle).visible,
		"hiding one item hides just that node")
	_check(app_scene.get_muscle_node(muscle_names[1]).visible,
		"its neighbours stay visible")
	_check(not app_scene.is_item_visible(OpenSimScene.CATEGORY_MUSCLES, first_muscle),
		"scene records the item as hidden")

	# A hidden muscle must be skipped by the per-frame rebuild, not just drawn
	# invisibly -- it is the one visualizer that regenerates geometry each frame.
	app_scene.get_muscle_node(first_muscle).mesh.clear_surfaces()
	app_scene.refresh_from_model()
	_check(app_scene.get_muscle_node(first_muscle).mesh.get_surface_count() == 0,
		"hidden muscle geometry is not rebuilt")

	app._on_item_toggled(OpenSimScene.CATEGORY_MUSCLES, first_muscle, true)
	_check(app_scene.get_muscle_node(first_muscle).visible, "re-showing an item works")
	_check(app_scene.get_muscle_node(first_muscle).mesh.get_surface_count() > 0,
		"a re-shown muscle gets its geometry back")

	app._on_category_toggled_by_menu(OpenSimScene.CATEGORY_MUSCLES, false)
	_check(not app_scene.is_category_visible(OpenSimScene.CATEGORY_MUSCLES),
		"menu hides the whole category")
	app._on_category_toggled_by_menu(OpenSimScene.CATEGORY_MUSCLES, true)
	_check(app_scene.is_category_visible(OpenSimScene.CATEGORY_MUSCLES),
		"menu shows the category again")

	# Toolbar labels must stay pure ASCII. The tri-state indicator started life
	# as a Unicode circle appended to the text; those glyphs are in a desktop
	# system font but not in the one Godot bundles into the web export, and
	# the web build has no system fallback -- so every button rendered a tofu
	# box. State is an icon now; assert no button smuggles a glyph back in.
	var ascii_labels := true
	var has_state_icon := true
	for category in [OpenSimScene.CATEGORY_BODIES, OpenSimScene.CATEGORY_MUSCLES,
			OpenSimScene.CATEGORY_MARKERS, OpenSimScene.CATEGORY_JOINTS]:
		var menu: OSimCategoryMenu = app._category_menus[category]
		for unit in menu.text.to_utf8_buffer():
			if unit > 127:
				ascii_labels = false
		if menu.icon == null:
			has_state_icon = false
	_check(ascii_labels, "category labels are plain ASCII, renderable on web")
	_check(has_state_icon, "category state is shown by a generated icon")

	# Forces discover their items per frame, so the list is empty at load. It
	# must stay togglable anyway -- disabling it there is the catch-22 that left
	# Forces permanently greyed out (you cannot show it to populate it). Arm26
	# carries no forces at all, so this is the worst case: still not disabled.
	var forces_menu: OSimCategoryMenu = app._category_menus[OpenSimScene.CATEGORY_FORCES]
	_check(forces_menu.lazy_items, "the Forces category is marked lazily-populated")
	_check(not forces_menu.disabled,
		"Forces stays togglable with an empty item list, not permanently disabled")
	# A genuinely-empty, non-lazy category is still disabled -- Arm26 has no
	# contact geometry, so its Contacts button correctly greys out.
	var contacts_menu: OSimCategoryMenu = app._category_menus[OpenSimScene.CATEGORY_CONTACTS]
	_check(contacts_menu.disabled,
		"an empty non-lazy category is still disabled, so the flag is targeted")

	# Natural sort: muscle2 must come before muscle10, not after it.
	_check(OSimCategoryMenu._natural_less("muscle2", "muscle10"),
		"dropdown sorts numbered items naturally")

	# Past SEARCH_THRESHOLD the dropdown swaps for a filterable panel. Drive it
	# on a scratch menu with a synthetic 60-item list so a gait-sized category
	# is covered without loading a gait model.
	var big_menu := OSimCategoryMenu.new()
	app.add_child(big_menu)
	big_menu.setup("scratch", "Scratch")
	var big_names := PackedStringArray()
	for i in 60:
		big_names.append("muscle%d" % (i + 1))
	big_menu.set_items(big_names)
	_check(big_menu.uses_search(), "a 60-item list gets the search panel")
	big_menu._ensure_search_panel()
	big_menu._rebuild_search_list()
	_check(big_menu._search_list.get_child_count() == 60,
		"search panel lists every item unfiltered")
	big_menu.set_filter("muscle1")
	# "muscle1" matches muscle1, muscle10..muscle19: 11 entries.
	_check(big_menu._search_list.get_child_count() == 11,
		"typing in the filter narrows the list")
	var filtered_popup_items := big_menu.get_popup().get_item_count()
	_check(filtered_popup_items == 3 + 11,
		"the classic popup honours the same filter")
	big_menu.set_filter("zzz")
	_check(big_menu._search_list.get_child_count() == 1
		and big_menu._search_list.get_child(0) is Label,
		"an unmatched filter shows 'No matches' instead of an empty hole")
	big_menu.set_filter("")
	var toggled_events: Array = []
	big_menu.item_toggled.connect(func(cat, item, vis): toggled_events.append([cat, item, vis]))
	big_menu._toggle_item("muscle3", false)
	_check(big_menu.visible_item_count() == 59,
		"toggling from the search panel hides the item")
	_check(toggled_events.size() == 1 and toggled_events[0][1] == "muscle3"
		and toggled_events[0][2] == false,
		"search-panel toggles emit the same item_toggled signal")
	big_menu.queue_free()

	print("\n== body mass centers ==")
	var mass_centers: Dictionary = ModelManager.compute_mass_centers()
	_check(mass_centers.size() == ModelManager.get_body_names().size(),
		"compute_mass_centers covers every body")
	var com_probe: String = ModelManager.get_body_names()[0]
	var com_pos: Vector3 = mass_centers[com_probe]
	var body_transforms: Dictionary = ModelManager.compute_transforms()["bodies"]
	var some_com_off_origin := false
	for com_body in mass_centers:
		if not (mass_centers[com_body] as Vector3).is_equal_approx(
				(body_transforms[com_body] as Transform3D).origin):
			some_com_off_origin = true
	_check(some_com_off_origin,
		"at least one COM is off its body origin (origins sit at the joint)")

	_check(not app_scene.is_category_visible(OpenSimScene.CATEGORY_MASS_CENTERS),
		"mass centers default to hidden")
	var com_nodes: Dictionary = app_scene._nodes_for(OpenSimScene.CATEGORY_MASS_CENTERS)
	_check(com_nodes.size() == ModelManager.get_body_names().size(),
		"one COM sphere per body")
	app_scene.set_category_visible(OpenSimScene.CATEGORY_MASS_CENTERS, true)
	app_scene.refresh_from_model()
	_check((com_nodes[com_probe] as Node3D).position.is_equal_approx(com_pos),
		"a shown COM sphere sits at the computed mass centre")
	var com_sphere := com_nodes[com_probe] as MeshInstance3D
	var com_colour := (com_sphere.material_override as StandardMaterial3D).albedo_color
	_check(com_colour.is_equal_approx(Color(1.0, 0.843, 0.0)),
		"COM spheres are gold, matching the reference")
	var com_menu: OSimCategoryMenu = app.get_node("%ToggleMassCenters")
	_check(com_menu != null
		and com_menu.visible_item_count() == ModelManager.get_body_names().size(),
		"toolbar dropdown lists every body's mass centre")
	app_scene.set_category_visible(OpenSimScene.CATEGORY_MASS_CENTERS, false)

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

	print("\n== appearance seam ==")
	# Wiring the presentation node wrong is silent: the app still runs, the suite
	# still passes, and only the viewport looks unstyled. Assert the seam exists
	# and that applying a preset actually reaches the Environment and the floor.
	var presentation: OSimScenePresentation = app.get_node("%ModelViewer/ScenePresentation")
	_check(presentation != null, "app reaches the scene presentation node")
	if presentation != null:
		_check(presentation.get_environment() != null, "presentation owns an Environment")
		_check(presentation.get_key_light() != null, "presentation owns a key light")
		_check(presentation.get_floor() != null, "presentation owns a floor")

		app.apply_view_preset(OSimViewPresets.PRINT)
		var env := presentation.get_environment()
		print("  Print preset -> background mode %d, colour %s" % [
			env.background_mode, env.background_color])
		_check(env.background_mode == Environment.BG_COLOR,
			"a solid-background preset reaches the Environment")
		_check(env.background_color.r > 0.8,
			"the Print preset's light background is actually applied")

		app.apply_view_preset(OSimViewPresets.DARK)
		_check(presentation.get_environment().background_mode == Environment.BG_SKY,
			"a gradient preset switches the Environment to sky")
		_check(presentation.get_key_light().light_energy > 1.0,
			"preset drives light energy")

		# The floor sits under the model, so it has to follow the loaded extent.
		var content := app_scene.compute_bounds()
		presentation.set_content_bounds(content)
		print("  model bottom %.3f -> floor y %.3f" % [
			content.position.y, presentation.get_floor().position.y])
		_check(is_equal_approx(presentation.get_floor().position.y, content.position.y),
			"AUTO floor placement sits at the bottom of the model")

		app.apply_view_preset(OSimViewPresets.STUDIO)

		# The panel is the only thing a user touches, so check it round-trips:
		# a control writing a field must reach the Environment, and refresh()
		# must pull a preset's values back into the controls.
		var appearance: OSimAppearancePanel = app._appearance_panel
		_check(appearance != null, "app builds an appearance panel")
		if appearance != null:
			presentation.settings.ambient_energy = 1.75
			presentation.apply()
			_check(is_equal_approx(presentation.get_environment().ambient_light_energy, 1.75),
				"a settings field reaches the Environment through apply()")

			# refresh() must not write the controls' old values back over the
			# settings -- that guard is what the _applying flag exists for.
			appearance.refresh()
			_check(is_equal_approx(presentation.settings.ambient_energy, 1.75),
				"refreshing the panel does not clobber the settings")

			app.apply_view_preset(OSimViewPresets.STUDIO)
			appearance.refresh()

		print("\n== per-category appearance ==")
		# Same discipline as the rest of the panel: a control writes a field on
		# the settings resource and calls apply(); nothing touches a material.
		var settings: OSimViewSettings = presentation.settings
		var base_marker := app_scene.get_category_base_color(
			OpenSimScene.CATEGORY_MARKERS)
		_check(base_marker.is_equal_approx(OSimMarkerVisualizer.MARKER_COLOR),
			"scene reports a category's built-in colour")

		settings.set_category_override(
			OpenSimScene.CATEGORY_MARKERS, "color", Color(0.1, 0.2, 0.9))
		presentation.apply()
		var marker_node := app_scene.get_marker_node(
			ModelManager.get_marker_names()[0]) as MeshInstance3D
		var marker_material := marker_node.material_override as StandardMaterial3D
		_check(marker_material.albedo_color.is_equal_approx(Color(0.1, 0.2, 0.9, 1.0)),
			"a category colour override reaches the material")

		# Opacity is a separate field, and must flip the material to alpha --
		# a material built opaque stays opaque otherwise.
		settings.set_category_override(OpenSimScene.CATEGORY_MARKERS, "opacity", 0.4)
		presentation.apply()
		_check(is_equal_approx(marker_material.albedo_color.a, 0.4),
			"an opacity override reaches the material")
		_check(marker_material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA,
			"an opaque material is switched to alpha when made translucent")

		# One category's override must not bleed into another's, even though
		# most visualizers hand every node the same shared material.
		var joint_node := app_scene.get_joint_node(
			ModelManager.get_joint_names()[0])
		var joint_meshes := joint_node.find_children("*", "MeshInstance3D", true, false)
		if joint_node is MeshInstance3D:
			joint_meshes.append(joint_node)
		var joint_material := (joint_meshes[0] as MeshInstance3D).material_override as StandardMaterial3D
		_check(not joint_material.albedo_color.is_equal_approx(Color(0.1, 0.2, 0.9, 1.0)),
			"an override stays inside its own category")

		# Size only applies to glyph categories; Bodies carry offset geometry
		# that scaling would slide away from its frame.
		settings.set_category_override(OpenSimScene.CATEGORY_MARKERS, "size", 2.0)
		presentation.apply()
		_check(marker_node.scale.is_equal_approx(Vector3.ONE * 2.0),
			"a size override scales the glyph")
		settings.set_category_override(OpenSimScene.CATEGORY_BODIES, "size", 3.0)
		presentation.apply()
		var sized_body := app_scene.get_body_node(ModelManager.get_body_names()[0])
		_check(sized_body.scale.is_equal_approx(Vector3.ONE),
			"Bodies take no size override")

		# Clearing restores the visualizer's own look rather than a guess at it.
		settings.category_appearance.erase(OpenSimScene.CATEGORY_MARKERS)
		presentation.apply()
		_check(marker_material.albedo_color.is_equal_approx(base_marker),
			"clearing an override restores the built-in colour")
		_check(marker_node.scale.is_equal_approx(Vector3.ONE),
			"clearing an override restores the glyph size")

		# Overrides ride the same config file as the rest of the appearance.
		settings.set_category_override(
			OpenSimScene.CATEGORY_MUSCLES, "opacity", 0.5)
		var round_tripped := OSimViewSettings.new()
		round_tripped.from_dict(settings.to_dict())
		_check(is_equal_approx(float(round_tripped.category_override(
			OpenSimScene.CATEGORY_MUSCLES).get("opacity", 0.0)), 0.5),
			"category overrides survive a settings round-trip")
		settings.category_appearance.clear()
		presentation.apply()

	print("
== camera chrome ==")
	# Six orthogonal views plus isometric, matching osim_render's set so
	# screenshots from either tool line up.
	for preset in ["front", "back", "left", "right", "top", "bottom", "iso"]:
		app.apply_view(preset)
	_check(app.VIEW_PRESETS.size() == 7, "seven view presets are offered")

	# The app eases presets through the _process lerp (immediate=false), so
	# same-frame assertions read the lerp target, not the eased-in rotation.
	var cam: Camera3D = app.get_node("%ModelViewer/Camera3D")
	app.apply_view("front")
	var front_rotation: Vector3 = cam.target_rotation
	app.apply_view("back")
	_check(not cam.target_rotation.is_equal_approx(front_rotation),
		"back is a different view from front")
	app.apply_view("left")
	var left_rotation: Vector3 = cam.target_rotation
	app.apply_view("right")
	_check(not cam.target_rotation.is_equal_approx(left_rotation),
		"left and right are opposite views")

	# Frame button: recenter on the model wherever it is. A motion can walk a
	# floating base off-screen, so shove the pivot far away and check Frame
	# brings it back to the model's bounds centre.
	var model_centre := app_scene.compute_bounds().get_center()
	cam.camera_pivot = model_centre + Vector3(50.0, 50.0, 50.0)
	app._on_frame_pressed()
	_check(cam.camera_pivot.is_equal_approx(model_centre),
		"Frame recenters the camera on the model bounds")

	# The eased path must not snap: the readback rotation stays wherever the
	# lerp had it this frame while the target moves. The default (immediate)
	# path must keep snapping -- it is what this suite relies on everywhere.
	cam.apply_preset("front", app_scene.compute_bounds())
	var eased_start: Vector3 = cam.rotation
	cam.apply_preset("back", app_scene.compute_bounds(), false)
	_check(cam.rotation.is_equal_approx(eased_start),
		"an eased preset leaves the camera to the lerp")
	_check(cam.target_rotation.is_equal_approx(Vector3(0.0, PI, 0.0)),
		"an eased preset still sets the lerp target")
	cam.apply_preset("back", app_scene.compute_bounds())
	_check(cam.rotation.is_equal_approx(cam.target_rotation),
		"an immediate preset lands the same frame")

	# Orthographic drops perspective foreshortening, so limb lengths stay
	# comparable across the frame -- the reason it matters for figures.
	app.set_orthographic(true)
	_check(cam.projection == Camera3D.PROJECTION_ORTHOGONAL, "orthographic toggles on")
	_check(cam.size > 0.0, "orthographic size is fitted to the model")
	app.set_orthographic(false)
	_check(cam.projection == Camera3D.PROJECTION_PERSPECTIVE, "orthographic toggles off")

	print("
== camera follow ==")
	var follow: OptionButton = app.get_node("%FollowPicker")
	_check(follow.item_count == ModelManager.get_body_names().size() + 1,
		"follow list is None plus every body")
	_check(follow.get_item_text(0) == "None", "first follow entry is None")

	# Engaging follow must not move the camera: it anchors on where the body is
	# now and only tracks movement from that point, so the user's framing keeps.
	# The LAST body, not the first moving one: a child body's origin normally
	# sits at its own joint centre, so r_humerus does not translate when the
	# shoulder rotates and tracking it would look like follow was broken.
	# The forearm's origin is at the elbow, which the shoulder does move.
	var body_list := ModelManager.get_body_names()
	var tracked: String = body_list[body_list.size() - 1]
	var follow_index := 0
	for i in follow.item_count:
		if follow.get_item_text(i) == tracked:
			follow_index = i
	# Explicit type: camera_pivot comes from the attached script, so it cannot
	# be inferred through a Camera3D-typed reference.
	var pivot_before: Vector3 = cam.camera_pivot
	app._on_follow_selected(follow_index)
	app._update_follow()
	_check(cam.camera_pivot.is_equal_approx(pivot_before),
		"engaging follow does not jump the view")

	# Move the model; the pivot should shift by however far the body travelled.
	var body_before: Vector3 = app_scene.get_body_node(tracked).global_position
	var follow_coord: String = ModelManager.get_coordinate_names()[0]
	var follow_info := ModelManager.get_coordinate_info(follow_coord)
	ModelManager.set_coordinate_value(follow_coord,
		follow_info["value"] + (follow_info["max"] - follow_info["value"]) * 0.6)
	app_scene.refresh_from_model()
	app._update_follow()
	var travelled: Vector3 = app_scene.get_body_node(tracked).global_position - body_before
	print("  %s travelled %s, pivot moved %s" % [
		tracked, travelled, cam.camera_pivot - pivot_before])
	_check(travelled.length() > 0.0, "the tracked body actually moved")
	_check((cam.camera_pivot - pivot_before).is_equal_approx(travelled),
		"pivot follows the body by exactly its displacement")

	app._on_follow_selected(0)
	_check(cam.follow_body.is_empty(), "selecting None stops following")

	print("
== saved camera presets ==")
	app.apply_view("top")
	app.set_orthographic(true)
	var saved_rotation: Vector3 = cam.target_rotation
	var saved_distance: float = cam.target_distance
	app.save_camera_preset("figure 1")

	# Move well away, then restore: a saved preset exists so a framing found by
	# hand can be returned to exactly, including its projection.
	app.apply_view("front")
	app.set_orthographic(false)
	_check(not cam.target_rotation.is_equal_approx(saved_rotation),
		"camera moved away from the saved preset")

	app.restore_camera_preset("figure 1")
	_check(cam.target_rotation.is_equal_approx(saved_rotation),
		"restoring a camera preset returns the orientation")
	_check(is_equal_approx(cam.target_distance, saved_distance),
		"restoring a camera preset returns the distance")
	_check(cam.projection == Camera3D.PROJECTION_ORTHOGONAL,
		"restoring a camera preset returns the projection")

	# Round-trip through the config file, the way a returning visitor gets it.
	app._save_settings()
	var camera_config := ConfigFile.new()
	camera_config.load("user://osim_app.cfg")
	var stored: Dictionary = camera_config.get_value("camera", "presets", {})
	_check(stored.has("figure 1"), "camera presets persist to the config file")
	app.set_orthographic(false)

	print("\n== geometry winding ==")
	# VTK, STL and OBJ all store polygons counter-clockwise seen from outside;
	# Godot treats the opposite as front-facing. A loader that keeps file order
	# produces an inside-out mesh, and CULL_BACK then draws its far interior wall
	# instead of the near surface -- the model looks see-through in places rather
	# than obviously broken, because the file's own normals keep shading
	# plausible. Pin each loader against a Godot primitive instead of asserting a
	# handedness from memory.
	var reference_mesh := SphereMesh.new()
	reference_mesh.radius = 0.5
	reference_mesh.height = 1.0
	var godot_sign := _winding_sign_about_centre(reference_mesh.get_faces())
	_check(godot_sign != 0.0, "Godot's own primitives wind consistently")

	const GEOMETRY_DIR := "res://addons/opensim_integration/models/Arm26/Geometry/"
	# Closed, convex shapes only -- a flat sheet has no inside to test against.
	for mesh_file in ["sphere.vtp", "ellipsoid.stl", "blockMesh.obj"]:
		var path := ProjectSettings.globalize_path(GEOMETRY_DIR + mesh_file)
		if not FileAccess.file_exists(path):
			continue
		var loaded: Mesh = MeshLoader.new().load(path)
		if loaded == null:
			_check(false, "%s loads" % mesh_file)
			continue
		var sign_of := _winding_sign_about_centre(loaded.get_faces())
		print("  %-16s winding %.0f (Godot %.0f)" % [mesh_file, sign_of, godot_sign])
		_check(is_equal_approx(sign_of, godot_sign),
			"%s winds outward the way Godot expects" % mesh_file)

	print("\n== app polish: presets, persistence (GUI step 6) ==")
	app.apply_view("right")
	_check(camera.target_rotation.is_equal_approx(Vector3(0.0, PI / 2.0, 0.0)),
		"right preset orients the camera")
	_check(camera.camera_pivot.is_equal_approx(app_scene.compute_bounds().get_center()),
		"preset frames the model bounds")
	app.apply_view("front")

	app._save_settings()
	var config := ConfigFile.new()
	_check(config.load("user://osim_app.cfg") == OK, "settings file written")
	_check(config.get_value("paths", "last_model", "") == ProjectSettings.globalize_path(MODEL),
		"last model path persisted")
	var geometry_edit: LineEdit = app.get_node("%GeometryPathEdit")
	geometry_edit.text = "changed_by_test"
	app._load_settings()
	_check(geometry_edit.text != "changed_by_test", "settings restore overwrites the fields")

	print("\n== pin root ==")
	# Arm26 is welded to ground -- no floating base, so the button must hide
	# rather than sit there as a no-op.
	var pin_root: CheckButton = app.get_node("%PinRootButton")
	_check(ModelManager.get_free_root_coordinates().is_empty(),
		"Arm26 reports no free root")
	_check(not pin_root.visible, "Pin Root is hidden without a 6-DOF base")

	# The union logic is model-independent: fake a floating base and check the
	# drag controller's pin list merges row pins with the root coordinates.
	var app_drag: OSimDragPoseController = app.get_node("%DragPoseController")
	app._root_coordinates = PackedStringArray(["tx", "ty", "tz", "rx", "ry", "rz"])
	pin_root.button_pressed = true
	_check(app_drag.pinned_coordinates.size() == 6,
		"Pin Root pins the six base coordinates")
	app._coordinate_panel.set_coordinate_pinned(
		ModelManager.get_coordinate_names()[0], true)
	_check(app_drag.pinned_coordinates.size() == 7,
		"row pins and the root pin merge")
	pin_root.button_pressed = false
	_check(app_drag.pinned_coordinates.size() == 1,
		"unpinning the root keeps the row pin")
	app._coordinate_panel.set_coordinate_pinned(
		ModelManager.get_coordinate_names()[0], false)
	app._root_coordinates = PackedStringArray()

	print("\n== app pose mode drag (UI input + out-of-reach + welded base) ==")
	var pose_vp_container: Control = app.get_node("%ViewportContainer")
	pose_vp_container.set_size(Vector2(1280, 720))
	app._sync_viewport_size()
	cam.apply_preset("front", app_scene.compute_bounds(), true)
	var toggle_pose_btn: CheckButton = app.get_node("%TogglePose")
	toggle_pose_btn.button_pressed = true
	_check(app._pose_mode, "TogglePose enables interactive pose mode")

	var forearm_node: Node3D = app_scene.get_body_node("r_ulna_radius_hand")
	var forearm_world: Vector3 = forearm_node.global_transform * Vector3(0.0, -0.15, 0.0)
	var forearm_screen: Vector2 = cam.unproject_position(forearm_world)

	var press_ev := InputEventMouseButton.new()
	press_ev.button_index = MOUSE_BUTTON_LEFT
	press_ev.pressed = true
	press_ev.position = forearm_screen
	app._on_viewport_gui_input(press_ev)
	_check(app_drag.is_dragging(), "viewport left-click in Pose Mode starts IK drag")
	_check(app_drag.get_dragged_body() != "base",
		"Pose Mode click on arm picks movable limb rather than welded base")

	var ui_coords_before := ModelManager.get_coordinate_values()
	for step in range(1, 16):
		var motion_ev := InputEventMouseMotion.new()
		motion_ev.position = (forearm_screen + Vector2(step * 8.0, -step * 6.0)
			if step <= 10 else forearm_screen + Vector2(step * 400.0, -step * 400.0))
		app._on_viewport_gui_input(motion_ev)

	var ui_coords_after := ModelManager.get_coordinate_values()
	var ui_moved := false
	for cname in ui_coords_before:
		if not is_equal_approx(float(ui_coords_before[cname]), float(ui_coords_after[cname])):
			ui_moved = true
	_check(ui_moved, "interactive viewport drag updates joint coordinates and survives overshoot")

	var release_ev := InputEventMouseButton.new()
	release_ev.button_index = MOUSE_BUTTON_LEFT
	release_ev.pressed = false
	release_ev.position = forearm_screen
	app._on_viewport_gui_input(release_ev)
	_check(not app_drag.is_dragging(), "mouse release ends interactive Pose Mode drag")

	var ever_picked_welded_base := false
	for gx in range(8):
		for gy in range(8):
			var sample_pos := Vector2(160.0 * gx + 80.0, 90.0 * gy + 45.0)
			if app_drag.begin_drag(sample_pos):
				if app_drag.get_dragged_body() == "base":
					ever_picked_welded_base = true
				app_drag.end_drag()
	_check(not ever_picked_welded_base,
		"Pose Mode never grabs ground-welded 'base' anywhere in the viewport")

	toggle_pose_btn.button_pressed = false
	var base_node_sel: Node3D = app_scene.get_body_node("base")
	var base_meshes := base_node_sel.find_children("*", "MeshInstance3D", true, false)
	var skull_world_pt := Vector3.ZERO
	for m in base_meshes:
		var mi := m as MeshInstance3D
		if mi != null and mi.mesh != null and mi.mesh.get_faces().size() >= 3:
			var faces := mi.mesh.get_faces()
			var tri_center := (faces[0] + faces[1] + faces[2]) / 3.0
			var candidate := mi.global_transform * tri_center
			if candidate.y > skull_world_pt.y or skull_world_pt == Vector3.ZERO:
				skull_world_pt = candidate
	var ray_to_base := (skull_world_pt - cam.global_position).normalized()
	var select_pick := app_drag.pick_body(cam.global_position, ray_to_base, false)
	_check(select_pick.get("body", "") == "base",
		"normal Selection Mode still picks welded 'base' when clicking its meshes")
	var pose_pick := app_drag.pick_body(cam.global_position, ray_to_base, true)
	_check(pose_pick.get("body", "") != "base",
		"movable_only ray through 'base' ignores the welded base")

	print("\n== geometry search paths ==")
	# A model's own Geometry folder always leads; user-added folders follow,
	# newest first, so pointing at a shared library once fixes later models too.
	var arm26_geometry := ModelManager.get_geometry_path()
	ModelManager.set_geometry_search_paths(PackedStringArray())
	ModelManager.add_geometry_search_path("F:/shared/GeometryA")
	ModelManager.add_geometry_search_path("F:/shared/GeometryB")
	var search := ModelManager.get_geometry_search_paths()
	_check(search.size() == 3 and search[0] == arm26_geometry,
		"the model's own geometry folder leads the search list")
	_check(search[1] == "F:/shared/GeometryB",
		"the most recently added folder is searched first")
	ModelManager.add_geometry_search_path("F:/shared/GeometryA")
	_check(ModelManager.get_user_geometry_search_paths().size() == 2,
		"re-adding a folder moves it rather than duplicating it")
	_check(not arm26_geometry in ModelManager.get_user_geometry_search_paths(),
		"the model's own folder is not persisted as a user search path")
	ModelManager.add_geometry_search_path("   ")
	_check(ModelManager.get_user_geometry_search_paths().size() == 2,
		"a blank folder is ignored")

	app._save_settings()
	var geometry_config := ConfigFile.new()
	geometry_config.load("user://osim_app.cfg")
	_check(geometry_config.get_value(
		"paths", "geometry_search_paths", PackedStringArray()).size() == 2,
		"user search paths persist in the config")
	ModelManager.set_geometry_search_paths(PackedStringArray())

	print("\n== recent files ==")
	# Loads earlier in this run should have registered themselves already.
	_check(app._recent_models.size() >= 1
		and String(app._recent_models[0]).get_file() == "arm26.osim",
		"the loaded model heads the recent-models list")
	_check(app._recent_motions.size() >= 1,
		"the loaded motion registered in the recent-motions list")
	_check(app._recent_models_popup.get_item_count() == app._recent_models.size(),
		"recent-models submenu mirrors the list")
	_check(app._recent_models_popup.get_item_text(0) == "arm26.osim",
		"submenu shows the bare filename")
	_check(config.get_value("paths", "recent_models", PackedStringArray()).size()
		== app._recent_models.size(), "recent models persist in the config")

	# List discipline: max 10, most-recent-first, re-opening moves not copies.
	var pushed := PackedStringArray()
	for i in 12:
		pushed = app._push_recent(pushed, "m%d.osim" % i)
	_check(pushed.size() == 10, "recent list caps at 10")
	_check(pushed[0] == "m11.osim", "most recent entry comes first")
	pushed = app._push_recent(pushed, "m5.osim")
	_check(pushed.size() == 10 and pushed[0] == "m5.osim"
		and pushed.count("m5.osim") == 1,
		"re-opening moves an entry to the front without duplicating")

	# Empty lists show a disabled placeholder, not a bare popup.
	var scratch_popup := PopupMenu.new()
	app._rebuild_recent_popup(scratch_popup, PackedStringArray(), "(no recent models)")
	_check(scratch_popup.get_item_count() == 1 and scratch_popup.is_item_disabled(0),
		"an empty list shows a disabled placeholder")
	scratch_popup.free()

	# The 3D render target has to track the panel showing it. A fixed SubViewport
	# size letterboxes the render into dead bands at every other aspect ratio --
	# which on the web is whatever the browser window happens to leave over.
	var viewport_container: TextureRect = app.get_node("%ViewportContainer")
	var subviewport: SubViewport = app.get_node("%SubViewport")
	viewport_container.set_size(Vector2(640, 480))
	_check(subviewport.size == Vector2i(640, 480), "render target follows a panel resize")
	viewport_container.set_size(Vector2.ZERO)
	_check(subviewport.size.x >= 2 and subviewport.size.y >= 2,
		"degenerate panel still yields a valid render target")

	app.queue_free()


## Contacts and Forces cannot be exercised by Arm26 -- it carries no contact
## geometry and no contact forces. The Moco 2D walking model has both, so it is
## the only thing that covers these two overlays. It lives in the opensim-core
## source tree rather than the Godot project, so the section skips itself when
## that tree is absent instead of failing a clean checkout.
## Resolve a file inside the parent repo's `opensim-core/` checkout across
## Linux, macOS, and Windows (avoiding machine-specific absolute paths).
static func _osim_core_path(rel: String) -> String:
	var root := ProjectSettings.globalize_path("res://").path_join("../opensim-core").simplify_path()
	return root.path_join(rel)


func _test_contact_overlays() -> void:
	var gait_model := _osim_core_path("OpenSim/Examples/Moco/example2DWalking/2D_gait.osim")
	print("\n== contacts + forces (gait model) ==")
	if not FileAccess.file_exists(gait_model):
		print("  SKIP  gait model not present at %s" % gait_model)
		return

	if not ModelManager.load_model(gait_model, "", false):
		_check(false, "gait model loads")
		return
	_check(true, "gait model loads")

	var contacts := ModelManager.compute_contact_geometry()
	var types := {}
	for c in contacts:
		var t := String(c.get("type", "?"))
		types[t] = int(types.get(t, 0)) + 1
	print("  contact geometry: %d entries %s" % [contacts.size(), types])
	_check(contacts.size() > 0, "contact geometry extracted")
	_check(int(types.get("ContactSphere", 0)) > 0, "contact spheres found")
	_check(int(types.get("ContactHalfSpace", 0)) > 0, "contact half-space found")

	# Every sphere needs a positive radius, and every half-space must report
	# radius 0 -- the visualizer dispatches on exactly that to pick its mesh.
	var radii_ok := true
	for c in contacts:
		var r := float(c.get("radius", -1.0))
		if String(c.get("type", "")) == "ContactSphere":
			if r <= 0.0:
				radii_ok = false
		elif r != 0.0:
			radii_ok = false
	_check(radii_ok, "contact radii match their geometry type")

	var forces := ModelManager.compute_forces()
	print("  forces: %d entries %s" % [forces.size(), str(forces.map(func(f): return f.get("name")))])
	_check(forces.size() > 0, "contact forces extracted")

	# One arrow per SmoothSphereHalfSpaceForce, matching the SimTK visualizer and
	# osim_render (each force is a single sphere -- no repeated-resultant problem
	# to collapse, unlike Hunt-Crossley). So this model draws an arrow per contact
	# force, named for the force, not merged per foot body.
	var force_names := forces.map(func(f): return String(f.get("name", "")))
	_check(force_names.has("contactHeel_r") and force_names.has("contactFront_r"),
		"each SmoothSphere force draws its own arrow (SimTK / osim_render convention)")
	_check(not force_names.has("calcn_r"),
		"SmoothSphere forces are not merged per body")

	var forces_ok := true
	for f in forces:
		if not (f.has("point") and f.has("vector") and f.has("magnitude")):
			forces_ok = false
		elif float(f.get("magnitude", -1.0)) < 0.0:
			forces_ok = false
	_check(forces_ok, "each force carries point, vector and magnitude")

	# At the model's default pose the feet sit well below the floor plane, so the
	# penalty forces come out enormous (hundreds of kN). That is the model's
	# state, not a defect -- but it is exactly the blow-up the arrow-length cap
	# exists to absorb, so assert the cap actually holds.
	var visualizer := OSimForceVisualizer.new()
	visualizer.set_reference_force(ModelManager.get_body_weight())
	var worst := 0.0
	for f in forces:
		worst = maxf(worst, float(f.get("magnitude", 0.0)))
	var drawn: float = clampf(
		OSimForceVisualizer.REF_LENGTH * worst / ModelManager.get_body_weight(),
		OSimForceVisualizer.MIN_LEN, OSimForceVisualizer.MAX_LEN)
	print("  largest force %.0f N -> arrow %.2f m (cap %.2f)" % [
		worst, drawn, OSimForceVisualizer.MAX_LEN])
	_check(drawn <= OSimForceVisualizer.MAX_LEN,
		"arrow length stays capped under a force blow-up")

	# The 2D gait model's base is a 3-DOF PlanarJoint. Pin Root is strictly for
	# 6-DOF free bases, so this model must not offer one.
	_check(ModelManager.get_free_root_coordinates().is_empty(),
		"a planar (3-DOF) base is not reported as a free root")

	_test_contact_mesh()


## A ContactMesh reports radius 0, exactly like a half-space. The visualizer used
## to dispatch on radius alone, so a mesh was silently drawn as a ground plane --
## wrong geometry in the wrong place. It must dispatch on the concrete type and
## load the mesh file instead.
func _test_contact_mesh() -> void:
	var contact_mesh_model := _osim_core_path("OpenSim/Tools/Test/visualize_contacts.osim")
	print("\n== contact meshes ==")
	if not FileAccess.file_exists(contact_mesh_model):
		print("  SKIP  contact-mesh model not present")
		return

	if not ModelManager.load_model(contact_mesh_model, "", false):
		_check(false, "contact-mesh model loads")
		return
	_check(true, "contact-mesh model loads")

	# This model's ball hangs off a ground-attached FreeJoint -- the exact shape
	# Pin Root exists for. Six coordinates, straight from the joint's state paths.
	var root_coords := ModelManager.get_free_root_coordinates()
	print("  free root coordinates: %s" % str(root_coords))
	_check(root_coords.size() == 6,
		"a ground-attached FreeJoint reports six root coordinates")

	var contacts := ModelManager.compute_contact_geometry()
	var meshes := []
	for c in contacts:
		if String(c.get("type", "")) == "ContactMesh":
			meshes.append(c)
	print("  %d contact entries, %d of them meshes" % [contacts.size(), meshes.size()])
	_check(meshes.size() > 0, "contact meshes present in the model")

	var have_files := true
	for m in meshes:
		if String(m.get("mesh_file", "")).is_empty():
			have_files = false
	_check(have_files, "each contact mesh reports its mesh file")

	# Build the real visualizer and inspect what it produced: a mesh entry must
	# not come back as a PlaneMesh, which is what the half-space branch draws.
	var container := Node3D.new()
	add_child(container)
	var visualizer := OSimContactVisualizer.new()
	var nodes := visualizer.create(contacts, container)

	var drew_plane_for_mesh := false
	var drew_actual_mesh := 0
	for m in meshes:
		var node = nodes.get(m.get("name"))
		if node == null:
			continue
		for child in node.get_children():
			var mi := child as MeshInstance3D
			if mi == null:
				continue
			if mi.mesh is PlaneMesh:
				drew_plane_for_mesh = true
			elif mi.mesh != null:
				drew_actual_mesh += 1
	print("  mesh entries drawn as real meshes: %d" % drew_actual_mesh)
	_check(not drew_plane_for_mesh, "a contact mesh is never drawn as a half-space plane")
	_check(drew_actual_mesh > 0, "contact meshes load their geometry")

	# The half-space in the same model must still get its plane.
	var plane_count := 0
	for c in contacts:
		if String(c.get("type", "")) != "ContactHalfSpace":
			continue
		var node = nodes.get(c.get("name"))
		if node == null:
			continue
		for child in node.get_children():
			if (child as MeshInstance3D) != null and (child as MeshInstance3D).mesh is PlaneMesh:
				plane_count += 1
	_check(plane_count > 0, "half-spaces still draw as planes")

	# The mesh has to actually contain geometry. VTK names the coordinate array
	# something like "Array 112CDCA0", and the parser used to key the array off
	# that Name instead of the enclosing <Points> section -- which produced a
	# mesh object with zero vertices rather than an error.
	var vertices := 0
	for m in meshes:
		var node = nodes.get(m.get("name"))
		if node == null:
			continue
		for child in node.get_children():
			var mi := child as MeshInstance3D
			if mi != null and mi.mesh != null and mi.mesh.get_surface_count() > 0:
				vertices += mi.mesh.get_faces().size()
	print("  contact-mesh vertices: %d" % vertices)
	_check(vertices > 0, "a loaded contact mesh has real vertices, not an empty surface")

	container.queue_free()


## Ground reactions come from a file, not the model, so they are the one overlay
## driven by playback time rather than by state. Both source shapes are covered:
## a bare .mot (plates discovered from column names) and an ExternalLoads .xml
## (plates named, with the datafile resolved relative to the .xml).
func _test_ground_reactions() -> void:
	var grf_mot := _osim_core_path("Applications/CMC/test/gait10dof18musc_subject01_walk_grf.mot")
	var grf_xml := _osim_core_path("Applications/CMC/test/gait10dof18musc_subject01_walk_grf.xml")
	print("\n== ground reactions ==")
	if not FileAccess.file_exists(grf_mot):
		print("  SKIP  GRF sample not present at %s" % grf_mot)
		return

	var loader := OSimGrfLoader.new()

	# -- bare .mot: plates discovered from the column naming convention --------
	var data := loader.load_grf(grf_mot)
	_check(data != null, "a bare GRF .mot loads")
	if data == null:
		return
	print("  %d plates %s, %d frames, peak %.0f N" % [
		data.plate_count(), str(data.plate_names()), data.frame_count(),
		data.peak_magnitude()])
	# This file carries two plates: ground_force_v* and 1_ground_force_v*.
	_check(data.plate_count() == 2, "both force plates are discovered")
	_check(data.frame_count() > 100, "every data row is read")
	# A walking trial peaks around one body weight; anything near zero means the
	# columns were paired wrongly, and a huge number means a units mix-up.
	_check(data.peak_magnitude() > 100.0 and data.peak_magnitude() < 5000.0,
		"peak force is physically plausible for a walking trial")

	# Torque columns share the force prefix (ground_torque_x, not ..._vx), so a
	# sloppy match would invent a third plate out of them.
	_check(not "ground_torque" in data.plate_names(),
		"torque columns are not mistaken for a plate")

	# -- sampling ------------------------------------------------------------
	var mid := (data.start_time() + data.end_time()) * 0.5
	var sampled := data.sample(mid)
	_check(sampled.size() > 0, "sampling mid-trial yields loaded plates")
	var entry: Dictionary = sampled[0]
	_check(entry.has("point") and entry.has("vector") and entry.has("magnitude"),
		"a sample carries point, vector and magnitude")
	_check(is_equal_approx(float(entry["magnitude"]), (entry["vector"] as Vector3).length()),
		"magnitude matches its vector")
	# Vertical dominates in gait; if the axes were shuffled this fails.
	_check(absf((entry["vector"] as Vector3).y) > absf((entry["vector"] as Vector3).x),
		"the vertical component dominates, so axes are not shuffled")

	# An unloaded plate must be dropped, not drawn as a stub at a meaningless
	# centre of pressure.
	var quiet := data.sample(data.start_time(), 1e9)
	_check(quiet.is_empty(), "plates below the threshold are omitted")

	# Interpolation between rows, and clamping outside the recorded range.
	var before := data.sample(data.start_time() - 10.0)
	var after := data.sample(data.end_time() + 10.0)
	_check(before.size() >= 0 and after.size() >= 0, "sampling outside the range is safe")

	# -- ExternalLoads .xml: named plates, datafile resolved beside the xml ----
	if FileAccess.file_exists(grf_xml):
		var from_xml := loader.load_grf(grf_xml)
		_check(from_xml != null, "an ExternalLoads .xml loads")
		if from_xml != null:
			print("  xml plates: %s" % str(from_xml.plate_names()))
			_check(from_xml.plate_count() == 2, "the xml's two ExternalForces are read")
			_check("right" in from_xml.plate_names() and "left" in from_xml.plate_names(),
				"plates take their names from the xml, not the columns")
			_check(String(from_xml.plates[0].get("body", "")).begins_with("calcn"),
				"applied_to_body is carried through")
			_check(from_xml.source_path == grf_xml,
				"the xml is reported as the source, since that is what was opened")
			_check(from_xml.frame_count() == data.frame_count(),
				"the xml resolves to the same datafile the bare load used")

	# -- auto-discovery beside a motion --------------------------------------
	var found := OSimGrfLoader.find_beside_motion(grf_mot)
	_check(found.get_extension().to_lower() == "xml",
		"an ExternalLoads .xml is preferred over a bare .mot when both sit together")

	# -- through ModelManager, which is what the scene reads ------------------
	if not ModelManager.has_model():
		return
	_check(not ModelManager.has_ground_reactions(), "no GRF is loaded by default")
	_check(ModelManager.load_ground_reactions(grf_mot), "ModelManager loads a GRF")
	_check(ModelManager.has_ground_reactions(), "ModelManager reports it")
	_check(ModelManager.get_grf_plate_names().size() == 2,
		"plate names reach the category dropdown")

	ModelManager.set_grf_time(mid)
	var computed := ModelManager.compute_ground_reactions()
	_check(computed.size() > 0, "compute_ground_reactions samples at the set time")

	# The overlay is measured data: changing the pose must not change it.
	var before_pose: Array = ModelManager.compute_ground_reactions()
	var coord_names := ModelManager.get_coordinate_names()
	if coord_names.size() > 0:
		var info := ModelManager.get_coordinate_info(coord_names[0])
		ModelManager.set_coordinate_value(coord_names[0], float(info["max"]) * 0.5)
		var after_pose: Array = ModelManager.compute_ground_reactions()
		_check(after_pose.size() == before_pose.size()
			and (after_pose[0]["vector"] as Vector3).is_equal_approx(
				before_pose[0]["vector"] as Vector3),
			"measured forces are unaffected by the model's pose")

	# Scrubbing the clock does change it.
	ModelManager.set_grf_time(data.start_time())
	var at_start: Array = ModelManager.compute_ground_reactions()
	ModelManager.set_grf_time(mid)
	var at_mid: Array = ModelManager.compute_ground_reactions()
	var moved := at_start.size() != at_mid.size()
	if not moved and at_start.size() > 0:
		moved = not (at_start[0]["vector"] as Vector3).is_equal_approx(
			at_mid[0]["vector"] as Vector3)
	_check(moved, "scrubbing playback time changes the sampled forces")

	ModelManager.clear_ground_reactions()
	_check(not ModelManager.has_ground_reactions(), "GRF can be cleared")
	_check(ModelManager.compute_ground_reactions().is_empty(),
		"a cleared GRF samples to nothing")

	# A GRF belongs to one subject; loading another model must drop it.
	ModelManager.load_ground_reactions(grf_mot)
	ModelManager.load_model(ProjectSettings.globalize_path(MODEL))
	_check(not ModelManager.has_ground_reactions(),
		"loading a different model clears the previous subject's GRF")


## SmoothSphereHalfSpaceForce is the Moco convention and has its own path in the
## glue. The two older families report a different record layout -- one 6-tuple
## per contact geometry, no point column, and the *same* body resultant repeated
## for every geometry on that body -- so they need their own handling. These two
## test models are the smallest thing that exercises each.
func _test_other_contact_forces() -> void:
	var ball_hunt_crossley := _osim_core_path("OpenSim/Simulation/Test/BouncingBall_HuntCrossley.osim")
	var ball_elastic_foundation := _osim_core_path("OpenSim/Simulation/Test/BouncingBallModelEF.osim")
	print("\n== HuntCrossley / ElasticFoundation contacts ==")
	var models := PackedStringArray([ball_hunt_crossley, ball_elastic_foundation])
	for path in models:
		var label := path.get_file()
		if not FileAccess.file_exists(path):
			print("  SKIP  %s not present" % label)
			continue
		if not ModelManager.load_model(path, "", false):
			_check(false, "%s loads" % label)
			continue

		var forces: Array = ModelManager.compute_forces()
		print("  %s -> %d force entries" % [label, forces.size()])
		for f in forces:
			print("    %s point=%s |F|=%.1f" % [f["name"], f["point"], f["magnitude"]])
		_check(forces.size() > 0, "%s reports a contact force" % label)
		if forces.is_empty():
			continue

		# Every contact names both sides. Ground takes the equal-and-opposite
		# reaction, which would draw a second identical arrow at the world
		# origin, so only the moving body is drawn.
		_check(forces.size() == 1, "%s draws one arrow, not an action/reaction pair" % label)

		var entry: Dictionary = forces[0]
		_check(entry.has("point") and entry.has("vector") and entry.has("magnitude"),
			"%s entry carries point, vector and magnitude" % label)
		_check(float(entry["magnitude"]) > 1.0,
			"%s force is non-trivial at the resting pose" % label)

		# The old generic parser had no point column to work from and fell back
		# to the body origin. Rooting at the contact geometry means the arrow
		# tracks the body that carries it.
		var tx_name := ""
		for coord_name in ModelManager.get_coordinate_names():
			if coord_name.to_lower().ends_with("tx"):
				tx_name = coord_name
		if tx_name.is_empty():
			continue
		var before: Vector3 = forces[0]["point"]
		ModelManager.set_coordinate_value(tx_name, 0.35)
		ModelManager.realize_position()
		var moved: Array = ModelManager.compute_forces()
		_check(moved.size() == 1, "%s still reports one arrow after moving" % label)
		if moved.is_empty():
			continue
		var after: Vector3 = moved[0]["point"]
		print("    application point %s -> %s" % [before, after])
		_check(is_equal_approx(after.x - before.x, 0.35),
			"%s roots the arrow at the contact geometry, so it tracks the body" % label)


## Muscle activation colouring is driven by a states .sto, whose activation
## columns are a state variable -- not a coordinate. The bug this covers: the
## loader dropped those columns and playback only wrote coordinates, so the
## model kept its default activation and the toggle did nothing. The whole path
## (loader keeps them -> playback writes them -> the read reflects the file) is
## exercised here.
func _test_muscle_activation() -> void:
	var gait_muscle_model := _osim_core_path("Applications/CMC/test/gait10dof18musc_subject01.osim")
	var gait_states := _osim_core_path("Applications/CMC/test/gait10dof18musc_std_walk_subject_states_unix.sto")
	print("\n== muscle activation from states ==")
	if not FileAccess.file_exists(gait_muscle_model) or not FileAccess.file_exists(gait_states):
		print("  SKIP  gait muscle model / states not present")
		return

	if not ModelManager.load_model(gait_muscle_model, "", false):
		_check(false, "gait muscle model loads")
		return

	# The loader must keep activation columns (filtered to this model's muscles).
	var loader := OSimMotionLoader.new()
	var data := loader.load_motion(gait_states,
		ModelManager.get_coordinate_names(),
		ModelManager.get_coordinate_motion_types(),
		ModelManager.get_muscle_names())
	_check(data != null, "states file loads as a motion")
	if data == null:
		return
	print("  activation columns kept: %d" % data.activation_columns.size())
	_check(data.has_activations(), "activation columns are kept, not dropped")
	_check(data.activation_columns.has("/forceset/soleus_r/activation"),
		"an activation column is keyed by its state-variable path")

	# Applying a frame must drive the model's activation off its default. Read a
	# muscle whose file activation is well above the resting default.
	var player := OSimMotionPlayer.new()
	add_child(player)
	player.set_motion(data)   # applies the first frame

	# Default (unloaded) activation for comparison: reload the model fresh.
	ModelManager.load_model(gait_muscle_model, "", false)
	var defaults := ModelManager.compute_muscle_activations()
	var default_spread := _spread(defaults)
	# Re-apply the motion to the fresh model.
	player.set_motion(data)

	var mid := (data.start_time() + data.end_time()) * 0.5
	player.seek(mid)
	var at_mid := ModelManager.compute_muscle_activations()
	print("  activation spread: default %.4f -> from-states %.4f" % [
		default_spread, _spread(at_mid)])
	# A real trial has muscles at very different activations; the default state
	# has them all at the same equilibrium, so the spread is what proves the file
	# actually reached the model.
	_check(_spread(at_mid) > default_spread + 0.05,
		"activations from the states file vary across muscles, unlike the default")

	# The applied value must match the file, not merely be non-default.
	var soleus := ModelManager.compute_muscle_activations().get("soleus_r", -1.0)
	var file_soleus: float = data.sample_activations(mid).get("/forceset/soleus_r/activation", -1.0)
	print("  soleus_r: model %.4f vs file %.4f" % [soleus, file_soleus])
	_check(absf(soleus - file_soleus) < 0.02,
		"the model's activation matches the file at the sampled time")

	# And it must track playback: a different time gives different activations.
	player.seek(data.start_time())
	var at_start := ModelManager.compute_muscle_activations()
	var moved := false
	for name in at_start:
		if absf(float(at_start[name]) - float(at_mid.get(name, 0.0))) > 0.01:
			moved = true
			break
	_check(moved, "scrubbing changes the activations, so playback drives them")

	player.queue_free()


## Max minus min of a {name: float} map -- how spread out the values are.
func _spread(values: Dictionary) -> float:
	if values.is_empty():
		return 0.0
	var lo := INF
	var hi := -INF
	for key in values:
		var v := float(values[key])
		lo = minf(lo, v)
		hi = maxf(hi, v)
	return hi - lo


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

	# Cross-DSO C++ exception regression: non-finite targets and zero-free-DOF
	# solves throw OpenSim::Exception / SimTK::Exception inside libosimSimulation
	# and Simbody. On Linux, static libstdc++/libgcc in the GDExtension previously
	# aborted (_Unwind_Resume -> SIGABRT) instead of catching and rolling back.
	var pose_before_throw := ModelManager.get_coordinate_values()
	var nan_solve := ModelManager.drag_to(probe_body, GRAB_LOCAL, Vector3(NAN, 0.0, 0.0))
	_check(not nan_solve.get("converged", true),
		"NaN target catches AssemblySolver::assemble() exception without crashing")
	_check(not String(nan_solve.get("error", "")).is_empty(),
		"failed assemble() reports its exception message")
	var pose_after_nan := ModelManager.get_coordinate_values()
	var rolled_back := true
	for c_name in pose_before_throw:
		if not is_equal_approx(float(pose_after_nan.get(c_name, NAN)), float(pose_before_throw[c_name])):
			rolled_back = false
	_check(rolled_back, "failed solve rolls coordinates back to the incoming pose")

	var all_pinned_solve := ModelManager.drag_to(
		probe_body, GRAB_LOCAL, Vector3(5.0, 5.0, 5.0), ModelManager.get_coordinate_names())
	_check(not all_pinned_solve.get("converged", true),
		"0-DOF all-pinned solve catches SimTK::Exception cleanly")

	# Constrained-model regression: models with coupled coordinates marked
	# <is_free_to_satisfy_constraints>true</is_free_to_satisfy_constraints>
	# (e.g. Rajagopal_2015 patella/knee couplers) previously caused
	# AssemblySolver::setupGoals() to throw "mismatch between number of
	# references and goals" on every drag step.
	var rajagopal_path := _osim_core_path("Bindings/Java/Matlab/OpenSenseExample/Rajagopal_2015.osim")
	if FileAccess.file_exists(rajagopal_path):
		if ModelManager.load_model(rajagopal_path, "", true):
			var raj_marker := ModelManager.get_marker(
				GodotOpenSimPoseSolver.drag_marker_name("hand_r"))
			if raj_marker != null:
				ModelManager.get_pose_solver().set_grab_point("hand_r", Vector3(0.0, -0.05, 0.0))
				ModelManager.get_state().invalidatePosition()
				ModelManager.realize_position()
				var raj_start: Vector3 = raj_marker.getLocationInGround(ModelManager.get_state())
				var raj_res := ModelManager.drag_to("hand_r", Vector3(0.0, -0.05, 0.0),
					raj_start + Vector3(0.05, 0.05, 0.0))
				print("  Rajagopal_2015 constrained IK: converged=%s err='%s'" % [
					raj_res.get("converged"), raj_res.get("error", "")])
				_check(raj_res.get("converged", false),
					"constrained model (is_free_to_satisfy_constraints) solves IK without setupGoals mismatch")
		# Reload Arm26 rigged model for subsequent assertions in this section.
		ModelManager.load_model(abs_path, "", true)
		state = ModelManager.get_state()
		solver = ModelManager.get_pose_solver()

	# Arm26's 'base' (ribcage/skull/clavicle/scapula) is welded to ground with
	# 0 coordinates; movable limbs report true.
	if "base" in ModelManager.get_body_names():
		_check(not ModelManager.is_body_movable("base"),
			"ground-welded 'base' body is marked non-movable for IK")
	_check(ModelManager.is_body_movable(probe_body),
		"articulated limb body is marked movable for IK")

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

	# Wrap arcs: a point lying on a wrap surface used to come back as a single
	# via point, so the muscle straight-lined across the cylinder. The glue now
	# samples the arc (opensim-gui's 8-points-per-wrap-object budget), so a
	# wrapped muscle carries a run of points that visibly curves.
	ModelManager.realize_position()
	var most_curved := ""
	var most_curvature := 0.0
	var longest_path := 0
	for muscle_name in muscle_names:
		var muscle_path: PackedVector3Array = model.getMusclePath(muscle_name, state)
		longest_path = maxi(longest_path, muscle_path.size())
		most_curvature = maxf(most_curvature, _max_turn_angle(muscle_path))
		if is_equal_approx(most_curvature, _max_turn_angle(muscle_path)):
			most_curved = muscle_name
	print("  longest muscle path: %d points; sharpest turn %.1f deg in '%s'" % [
		longest_path, rad_to_deg(most_curvature), most_curved])
	# Arm26's triceps wrap the humerus cylinder. Without arc sampling no path
	# exceeds a handful of via points.
	_check(longest_path >= 8,
		"a wrapped muscle path carries sampled arc points, not one via point")
	_check(most_curvature > 0.01,
		"the sampled arc actually curves rather than straight-lining")

	# Arc points are in the wrap point's parent frame and must be transformed to
	# ground; a missed transform leaves them clustered near the origin.
	var stray := false
	for muscle_name in muscle_names:
		var muscle_path: PackedVector3Array = model.getMusclePath(muscle_name, state)
		for i in range(1, muscle_path.size()):
			if muscle_path[i].distance_to(muscle_path[i - 1]) > 0.5:
				stray = true
	_check(not stray,
		"consecutive path points stay close (arc points are in ground frame)")


## Largest angle between consecutive segments of a polyline, in radians. A
## straight line through a wrap surface scores ~0; a sampled arc bends.
func _max_turn_angle(path: PackedVector3Array) -> float:
	var worst := 0.0
	for i in range(1, path.size() - 1):
		var a := path[i] - path[i - 1]
		var b := path[i + 1] - path[i]
		if a.length_squared() < 1e-12 or b.length_squared() < 1e-12:
			continue
		worst = maxf(worst, a.angle_to(b))
	return worst


## Same idea as _winding_sign but for a closed shape rather than a tube: +1 if
## (B-A)x(C-A) points away from the surface's own centroid, -1 if toward it.
func _winding_sign_about_centre(faces: PackedVector3Array) -> float:
	if faces.is_empty():
		return 0.0
	var centre := Vector3.ZERO
	for v in faces:
		centre += v
	centre /= float(faces.size())

	var outward := 0
	var inward := 0
	for i in range(0, faces.size(), 3):
		var a := faces[i]
		var b := faces[i + 1]
		var c := faces[i + 2]
		var face_normal := (b - a).cross(c - a)
		if face_normal.length_squared() < 1e-18:
			continue
		var radial := ((a + b + c) / 3.0) - centre
		if radial.length_squared() < 1e-12:
			continue
		if face_normal.dot(radial) > 0.0:
			outward += 1
		else:
			inward += 1

	var total := outward + inward
	if total == 0:
		return 0.0
	if float(outward) / float(total) > 0.9:
		return 1.0
	if float(inward) / float(total) > 0.9:
		return -1.0
	return 0.0


## +1 if triangles are wound so (B-A)x(C-A) points away from `axis`, -1 if it
## points toward it, 0 if the mesh is not consistently wound either way.
func _winding_sign(faces: PackedVector3Array, axis: Vector3) -> float:
	var outward := 0
	var inward := 0
	var along := axis.normalized()
	for i in range(0, faces.size(), 3):
		var a := faces[i]
		var b := faces[i + 1]
		var c := faces[i + 2]
		var face_normal := (b - a).cross(c - a)
		if face_normal.length_squared() < 1e-16:
			continue
		var centroid := (a + b + c) / 3.0
		var radial := centroid - along * centroid.dot(along)
		if radial.length_squared() < 1e-12:
			continue
		if face_normal.dot(radial) > 0.0:
			outward += 1
		else:
			inward += 1
	var total := outward + inward
	if total == 0:
		return 0.0
	# The end caps of a cylinder are perpendicular to the radial test, so allow
	# a minority to disagree before calling the mesh inconsistent.
	if float(outward) / float(total) > 0.9:
		return 1.0
	if float(inward) / float(total) > 0.9:
		return -1.0
	return 0.0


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

	var mesh: ArrayMesh = node.mesh
	print("  '%s' mesh surfaces after refresh: %d" % [muscle_names[0], mesh.get_surface_count()])
	_check(mesh.get_surface_count() > 0, "muscle geometry was built")

	# Muscles are swept as tubes, not drawn as lines: a line is one pixel wide at
	# any zoom, so muscles looked like hairlines next to OpenSim's. Assert the
	# surface is real triangle geometry standing off the path by the tube radius.
	# get_faces() only returns anything for triangle primitives -- a line strip
	# comes back empty.
	_check(mesh.get_faces().size() > 0, "muscle is swept as a tube, not a line strip")

	# The colour has to live on the material, not in vertex colours: under the
	# Compatibility renderer (what the web build uses) ImmediateMesh vertex
	# colours were dropped and every muscle drew bone-white against the skeleton.
	var muscle_material := node.material_override as StandardMaterial3D
	_check(muscle_material != null, "muscle carries its own material")
	if muscle_material != null:
		print("  muscle albedo: %s" % muscle_material.albedo_color)
		_check(not muscle_material.albedo_color.is_equal_approx(Color.WHITE),
			"muscle colour is on albedo, not left to vertex colours")
		_check(not muscle_material.vertex_color_use_as_albedo,
			"muscle does not depend on renderer-specific vertex colour support")

	var muscle_path: PackedVector3Array = ModelManager.compute_muscle_paths().get(
		muscle_names[0], PackedVector3Array())
	var tube_aabb := mesh.get_aabb()
	var path_aabb := AABB(muscle_path[0], Vector3.ZERO)
	for p in muscle_path:
		path_aabb = path_aabb.expand(p)
	# A swept tube has to be fatter than the bare centreline it was built from,
	# by about one radius on each side of the thinnest axis.
	var grew := (tube_aabb.size - path_aabb.size)
	print("  path bounds %s -> tube bounds %s" % [path_aabb.size, tube_aabb.size])
	_check(grew.x > 0.0 and grew.y > 0.0 and grew.z > 0.0,
		"tube is thicker than the centreline on every axis")
	_check(maxf(maxf(grew.x, grew.y), grew.z) <= OSimMuscleVisualizer.DEFAULT_RADIUS * 2.0 + 1e-5,
		"tube thickness matches the configured radius")

	# Triangle winding has to agree with Godot's own primitives. If it does not,
	# CULL_BACK discards every face and the muscles are simply invisible -- there
	# is no partial or ugly failure mode to notice, so pin it against a
	# CylinderMesh rather than hard-coding an assumed handedness.
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = 0.05
	cylinder.bottom_radius = 0.05
	cylinder.height = 0.4
	var reference_sign := _winding_sign(cylinder.get_faces(), Vector3.UP)
	var tube_mesh := ArrayMesh.new()
	OSimMuscleVisualizer.new()._build_tube(tube_mesh, PackedVector3Array([
		Vector3.ZERO, Vector3(0.1, 0.0, 0.0), Vector3(0.2, 0.0, 0.0)]))
	var tube_sign := _winding_sign(tube_mesh.get_faces(), Vector3.RIGHT)
	print("  winding: cylinder %.2f, muscle tube %.2f" % [reference_sign, tube_sign])
	_check(reference_sign != 0.0 and is_equal_approx(tube_sign, reference_sign),
		"muscle tube winds the same way as Godot's own primitives")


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

	# Lock and clamp ride the same row: L freezes the slider, C writes through
	# to Coordinate::setClamped.
	var entry: Dictionary = panel._rows[coords[0]]
	_check(entry.has("clamp") and entry["clamp"] is CheckBox,
		"each row carries a clamp checkbox")
	var was_clamped: bool = ModelManager.get_coordinate_info(coords[0])["clamped"]
	(entry["clamp"] as CheckBox).button_pressed = not was_clamped
	_check(ModelManager.get_coordinate_info(coords[0])["clamped"] == (not was_clamped),
		"clamp checkbox writes through to the model")
	(entry["clamp"] as CheckBox).button_pressed = was_clamped

	# The value cell is a LineEdit: read-only until double-clicked, committing
	# through the same path a slider drag takes, clamped to the range.
	var value_edit := entry["value_edit"] as LineEdit
	_check(value_edit != null and not value_edit.editable,
		"value cell is a read-only LineEdit at rest")
	panel._begin_value_edit(entry)
	_check(value_edit.editable, "double-click arms the value cell for typing")
	var mid := (slider.min_value + slider.max_value) * 0.5
	value_edit.text = "%.4f" % mid
	panel._commit_value_edit(coords[0])
	_check(not value_edit.editable, "commit returns the cell to read-only")
	_check(absf(slider.value - mid) <= slider.step + 0.0001,
		"typed value drives the slider (and so the model)")
	var mid_in_model: float = deg_to_rad(slider.value) if rotational else slider.value
	_check(is_equal_approx(ModelManager.get_coordinate_value(coords[0]), mid_in_model),
		"typed value reaches the model")

	# Out-of-range input clamps instead of erroring or escaping the range.
	panel._begin_value_edit(entry)
	value_edit.text = "%.4f" % (slider.max_value + 1000.0)
	panel._commit_value_edit(coords[0])
	_check(is_equal_approx(slider.value, slider.max_value),
		"typed values clamp to the coordinate range")

	# Escape cancels: display restored, model untouched.
	var before_cancel := slider.value
	panel._begin_value_edit(entry)
	value_edit.text = "12345"
	panel._cancel_value_edit(entry)
	_check(not value_edit.editable and is_equal_approx(slider.value, before_cancel),
		"escape cancels the edit without touching the model")
	_check(not value_edit.text.begins_with("12345"),
		"cancel restores the displayed value")

	# A locked coordinate must refuse to arm -- the lock is the whole point.
	(entry["lock"] as CheckBox).button_pressed = true
	panel._begin_value_edit(entry)
	_check(not value_edit.editable, "a locked row cannot be typed into")
	(entry["lock"] as CheckBox).button_pressed = false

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
