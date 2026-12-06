extends Control
## Application shell for the OpenSim viewer (docs/GUI_PLAN.md).
##
## Model state lives in the ModelManager autoload; rendering goes through
## OpenSimScene. This script only wires UI events to those two.

@onready var _open_button: Button = %OpenButton
@onready var _model_path_edit: LineEdit = %ModelPathEdit
@onready var _geometry_browse_button: Button = %GeometryBrowseButton
@onready var _geometry_path_edit: LineEdit = %GeometryPathEdit
@onready var _status_label: Label = %StatusLabel
@onready var _model_dialog: FileDialog = %ModelFileDialog
@onready var _geometry_dialog: FileDialog = %GeometryDirDialog
@onready var _scene: OpenSimScene = %OpenSimScene
@onready var _camera: Camera3D = get_node("%ModelViewer/Camera3D")
@onready var _toggle_activation: CheckButton = %ToggleActivation
@onready var _coordinate_panel: OSimCoordinatePanel = %CoordinatePanel
@onready var _player: OSimMotionPlayer = %MotionPlayer
@onready var _motion_dialog: FileDialog = %MotionFileDialog
@onready var _open_motion_button: Button = %OpenMotionButton
@onready var _open_grf_button: Button = %OpenGrfButton
@onready var _grf_dialog: FileDialog = %GrfFileDialog
@onready var _play_pause_button: Button = %PlayPauseButton
@onready var _stop_button: Button = %StopButton
@onready var _time_slider: HSlider = %TimeSlider
@onready var _speed_spinbox: SpinBox = %SpeedSpinBox
@onready var _loop_checkbox: CheckBox = %LoopCheckBox
@onready var _time_label: Label = %TimeLabel

@onready var _inspector: VBoxContainer = %Inspector
@onready var _drag_controller: OSimDragPoseController = %DragPoseController
@onready var _viewport_container: TextureRect = %ViewportContainer
@onready var _subviewport: SubViewport = %SubViewport
## Reached through %ModelViewer, not as %ScenePresentation: unique names only
## resolve within their own scene's ownership scope, and this node belongs to the
## instanced model_viewer.tscn rather than to the app scene. Same reason
## _camera is fetched as "%ModelViewer/Camera3D".
@onready var _presentation: OSimScenePresentation = get_node(
	"%ModelViewer/ScenePresentation")

## Guards the timeline -> seek -> playback_time_changed -> timeline loop,
## same pattern as the coordinate panel's _suppress_slider_signal.
var _suppress_timeline_signal := false

## MeshInstance3D -> original material_override, for selection highlighting.
var _highlight_restore: Dictionary = {}
var _highlight_material: StandardMaterial3D

@onready var _toggle_pose: CheckButton = %TogglePose
@onready var _reg_weight_slider: HSlider = %RegWeightSlider
@onready var _pin_root_button: CheckButton = %PinRootButton

## The floating base's coordinate names, cached per model. Empty when the model
## has no 6-DOF free base -- then Pin Root is hidden entirely.
var _root_coordinates := PackedStringArray()

var _pose_mode := false
## Live drag target indicator, tinted by IK marker error.
var _drag_sphere: MeshInstance3D
var _drag_sphere_material: StandardMaterial3D

const CONFIG_PATH := "user://osim_app.cfg"
## Six orthogonal views plus isometric, matching osim_render. Index is the
## popup id, so order here is the order in the View menu.
const VIEW_PRESETS := ["front", "back", "left", "right", "top", "bottom", "iso"]

## Numpad shortcuts, Blender/osim_render style: 1 front, 3 right, 7 top, each
## with Shift for the opposite side.
const VIEW_SHORTCUTS := {
	KEY_1: "front", KEY_3: "right", KEY_7: "top",
	KEY_KP_1: "front", KEY_KP_3: "right", KEY_KP_7: "top",
}
const VIEW_SHORTCUTS_SHIFTED := {
	KEY_1: "back", KEY_3: "left", KEY_7: "bottom",
	KEY_KP_1: "back", KEY_KP_3: "left", KEY_KP_7: "bottom",
}

## Which named appearance preset is selected. Individual tweaks are layered over
## it and stored separately (see _load_settings).
var _preset_name := OSimViewPresets.STUDIO
var _appearance_panel: OSimAppearancePanel
## category name -> its toolbar dropdown.
var _category_menus: Dictionary = {}
var _axis_gizmo: OSimAxisGizmo

## These sit above the view-preset ids, which are indices into VIEW_PRESETS.
const APPEARANCE_MENU_ID := 100
const ORTHOGRAPHIC_MENU_ID := 101
const SAVE_CAMERA_MENU_ID := 102
## Saved camera presets get ids from here up, so they never collide with the
## fixed commands above or with the view-preset indices below them.
const CAMERA_PRESET_ID_BASE := 200

## name -> {rotation, pivot, distance, orthographic}, persisted in the config.
var _camera_presets: Dictionary = {}
var _camera_name_dialog: AcceptDialog
var _camera_name_edit: LineEdit

## Toolbar iconography. White SVGs on a 24px grid, tinted by the theme (see
## osim_theme_builder.gd). Kept beside the text rather than replacing it: the
## labels are what make the bar readable to someone who has never used it, and
## a glyph for "Open GRF" is not self-evident to anyone.
##
## The category buttons are deliberately absent -- their icon slot carries the
## generated tri-state dot, which is their visibility affordance.
const ICONS := {
	"OpenButton": "open-model",
	"OpenMotionButton": "open-motion",
	"OpenGrfButton": "open-grf",
	"RecentMenu": "recent",
	"UnloadMenu": "eject",
	"GeometryBrowseButton": "geometry",
	"ViewMenu": "view",
	"FrameButton": "frame",
	"TogglePose": "pose",
	"PinRootButton": "pin",
	"PlayPauseButton": "play",
	"StopButton": "stop",
}
const ICON_DIR := "res://app/theme/icons/%s.svg"


func _apply_icons() -> void:
	for node_name in ICONS:
		var button := get_node_or_null("%" + node_name) as Button
		if button == null:
			continue
		button.icon = load(ICON_DIR % ICONS[node_name])
		button.expand_icon = false


## Default geometry bundled into the export, used on web where the user cannot
## browse to a Geometry folder on their own machine.
const BUNDLED_GEOMETRY := "res://addons/opensim_integration/models/Arm26/Geometry"

## A sample model bundled so a web visitor sees something immediately. It lives
## inside the export pack, which OpenSim's C++ reader cannot open, so it must be
## staged out to a loose user:// file before loading (see _stage_and_load_sample).
const BUNDLED_SAMPLE := "res://addons/opensim_integration/models/Arm26/arm26.osim"

const WebFileScript := preload(
	"res://addons/opensim_integration/core/web_file.gd")
## Browser upload helper, instantiated only on web (see _ready).
var _web_file: Node

const TraceExport := preload(
	"res://addons/opensim_integration/core/trace_export.gd")
## Frames to let pass before an automated screenshot. The sample model is
## staged and loaded during _ready, and the geometry it pulls in appears over
## the following frames -- capturing immediately gets the empty viewport that
## was on screen before any of it arrived.
const SHOT_DELAY_FRAMES := 240
## Frames to let the camera move settle after framing the model.
const SHOT_SETTLE_FRAMES := 120

@onready var _view_menu: MenuButton = %ViewMenu
@onready var _follow_picker: OptionButton = %FollowPicker
@onready var _recent_menu: MenuButton = %RecentMenu
@onready var _unload_menu: MenuButton = %UnloadMenu

## Ids for the Unload menu's three entries.
const UNLOAD_MODEL := 0
const UNLOAD_MOTION := 1
const UNLOAD_GRF := 2

## Most-recent-first, capped at MAX_RECENT, persisted in the config. Rebuilt
## into the Recent menu's two submenus whenever either list changes.
const MAX_RECENT := 10
var _recent_models := PackedStringArray()
var _recent_motions := PackedStringArray()
var _recent_models_popup: PopupMenu
var _recent_motions_popup: PopupMenu

## First entry in the Follow dropdown, matching osim_render's label.
const NO_FOLLOW := "None"
@onready var _empty_state: Label = %EmptyStateLabel
@onready var _splits: HSplitContainer = %Splits
@onready var _center_split: HSplitContainer = %CenterSplit
@onready var _right_split: VSplitContainer = %RightSplit


func _ready() -> void:
	var category_toggles := {
		%ToggleBodies: OpenSimScene.CATEGORY_BODIES,
		%ToggleJoints: OpenSimScene.CATEGORY_JOINTS,
		%ToggleMarkers: OpenSimScene.CATEGORY_MARKERS,
		%ToggleMuscles: OpenSimScene.CATEGORY_MUSCLES,
		%ToggleFrames: OpenSimScene.CATEGORY_FRAMES,
		%TogglePathPoints: OpenSimScene.CATEGORY_PATH_POINTS,
		%ToggleContacts: OpenSimScene.CATEGORY_CONTACTS,
		%ToggleForces: OpenSimScene.CATEGORY_FORCES,
		%ToggleWrap: OpenSimScene.CATEGORY_WRAP,
		%ToggleMassCenters: OpenSimScene.CATEGORY_MASS_CENTERS,
		%ToggleGroundReactions: OpenSimScene.CATEGORY_GROUND_REACTIONS,
	}
	for toggle in category_toggles:
		var menu := toggle as OSimCategoryMenu
		var cat: String = category_toggles[toggle]
		# Forces are discovered per frame, so their list is empty until the
		# category is shown -- which the empty-list disable used to make
		# impossible, leaving Forces permanently greyed out. Set before setup()
		# so its first _rebuild_popup keeps the button live.
		menu.lazy_items = cat == OpenSimScene.CATEGORY_FORCES
		menu.setup(cat, menu.text)
		menu.category_toggled.connect(_on_category_toggled_by_menu)
		menu.item_toggled.connect(_on_item_toggled)
		_category_menus[cat] = menu

	# Pull a fresh force list each time the Forces dropdown opens, so it lists
	# whatever forces are active right now rather than a build-time snapshot.
	var forces_menu: OSimCategoryMenu = _category_menus[OpenSimScene.CATEGORY_FORCES]
	forces_menu.get_popup().about_to_popup.connect(func():
		forces_menu.set_items(_scene.get_item_names(OpenSimScene.CATEGORY_FORCES)))

	_toggle_activation.toggled.connect(_on_activation_toggled)
	_model_dialog.file_selected.connect(load_model)
	_geometry_dialog.dir_selected.connect(_on_geometry_dir_selected)
	get_viewport().files_dropped.connect(_on_files_dropped)

	_player.set_scene(_scene)
	_motion_dialog.file_selected.connect(load_motion)
	_grf_dialog.file_selected.connect(load_grf)
	EventBus.grf_loaded.connect(_on_grf_loaded)

	var unload_popup := _unload_menu.get_popup()
	unload_popup.add_item("Unload Model", UNLOAD_MODEL)
	unload_popup.add_item("Unload Motion", UNLOAD_MOTION)
	unload_popup.add_item("Unload Ground Reactions", UNLOAD_GRF)
	unload_popup.id_pressed.connect(_on_unload_pressed)
	# Grey out entries for things that are not loaded, refreshed each time it opens.
	unload_popup.about_to_popup.connect(_refresh_unload_menu)

	# Follow has to read body positions after the motion player has posed the
	# model this frame, and the camera has to place itself after follow has moved
	# the pivot -- otherwise a loop wrap leaves the camera a frame behind the
	# skeleton and flashes. process_priority orders the three deterministically
	# (lower runs first) regardless of tree order.
	process_priority = 10       # follow, after the player's default 0
	_camera.process_priority = 20   # camera placement, after follow

	# On the web the sandbox FileDialog cannot reach the user's machine, so the
	# Open buttons pop a browser upload picker instead. Drag-and-drop still
	# works on both platforms (Godot stages the dropped file for us).
	if OS.has_feature("web"):
		_web_file = WebFileScript.new()
		add_child(_web_file)
		_open_button.pressed.connect(_on_web_open_model)
		_open_motion_button.pressed.connect(_on_web_open_motion)
		# A browser can pick a whole directory (webkitdirectory), so the
		# Geometry button stays -- it uploads a folder's meshes instead of
		# returning a path. Default to the bundled set for the sample model.
		if _geometry_path_edit.text.strip_edges().is_empty():
			_geometry_path_edit.text = BUNDLED_GEOMETRY
		_geometry_browse_button.text = "Set Geometry..."
		_geometry_browse_button.pressed.connect(_on_web_set_geometry)
		_open_grf_button.pressed.connect(_on_web_open_grf)
	else:
		_open_button.pressed.connect(_model_dialog.popup_centered.bind(Vector2i(800, 600)))
		_geometry_browse_button.pressed.connect(
			_geometry_dialog.popup_centered.bind(Vector2i(800, 600)))
		_open_motion_button.pressed.connect(
			_motion_dialog.popup_centered.bind(Vector2i(800, 600)))
		_open_grf_button.pressed.connect(
			_grf_dialog.popup_centered.bind(Vector2i(800, 600)))
	_play_pause_button.pressed.connect(_on_play_pause_pressed)
	_stop_button.pressed.connect(_player.stop)
	_time_slider.value_changed.connect(_on_timeline_changed)
	_speed_spinbox.value_changed.connect(_on_speed_changed)
	_loop_checkbox.toggled.connect(_on_loop_toggled)

	_presentation.scene = _scene
	_drag_controller.setup(_scene, _camera)
	_camera.drag_controller = _drag_controller
	_inspector.set_scene(_scene)
	_viewport_container.gui_input.connect(_on_viewport_gui_input)
	_viewport_container.resized.connect(_sync_viewport_size)
	_sync_viewport_size()
	_toggle_pose.toggled.connect(_on_pose_toggled)
	_reg_weight_slider.value_changed.connect(_on_reg_weight_changed)
	_coordinate_panel.pin_toggled.connect(_on_pin_toggled)
	_pin_root_button.toggled.connect(func(_pressed: bool): _update_pinned_coordinates())
	_follow_picker.item_selected.connect(_on_follow_selected)
	(%FrameButton as Button).pressed.connect(_on_frame_pressed)
	_rebuild_follow_picker()

	# Orientation readout in the viewport corner, like osim_render's. Parented
	# to the viewport container so it tracks the panel, and ignores the mouse so
	# it cannot swallow a click meant for the model underneath.
	_axis_gizmo = OSimAxisGizmo.new()
	_axis_gizmo.camera = _camera
	_axis_gizmo.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_axis_gizmo.size = Vector2(74, 74)
	_axis_gizmo.position = Vector2(-86, 12)
	_viewport_container.add_child(_axis_gizmo)

	_drag_sphere_material = StandardMaterial3D.new()
	_drag_sphere_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var sphere_mesh := SphereMesh.new()
	sphere_mesh.radius = 0.012
	sphere_mesh.height = 0.024
	sphere_mesh.material = _drag_sphere_material
	_drag_sphere = MeshInstance3D.new()
	_drag_sphere.mesh = sphere_mesh
	_drag_sphere.visible = false
	get_node("%ModelViewer").add_child(_drag_sphere)

	_highlight_material = StandardMaterial3D.new()
	_highlight_material.albedo_color = Color(1.0, 0.6, 0.15)
	_highlight_material.emission_enabled = true
	_highlight_material.emission = Color(0.9, 0.45, 0.1)
	_highlight_material.emission_energy_multiplier = 0.6

	EventBus.model_loaded.connect(_on_model_loaded)
	EventBus.model_load_failed.connect(_on_model_load_failed)
	EventBus.motion_loaded.connect(_on_motion_loaded)
	EventBus.playback_state_changed.connect(_on_playback_state_changed)
	EventBus.playback_time_changed.connect(_on_playback_time_changed)
	EventBus.selection_changed.connect(_on_selection_changed)
	EventBus.model_unloaded.connect(func(): _empty_state.visible = true)

	var view_popup := _view_menu.get_popup()
	for i in VIEW_PRESETS.size():
		view_popup.add_item(VIEW_PRESETS[i].capitalize(), i)
	view_popup.add_separator()
	view_popup.add_check_item("Orthographic", ORTHOGRAPHIC_MENU_ID)
	view_popup.add_separator()
	view_popup.add_item("Save Camera Preset...", SAVE_CAMERA_MENU_ID)
	view_popup.add_separator()
	view_popup.add_item("Appearance...", APPEARANCE_MENU_ID)

	_camera_name_edit = LineEdit.new()
	_camera_name_edit.placeholder_text = "Preset name"
	_camera_name_edit.custom_minimum_size.x = 220
	_camera_name_dialog = AcceptDialog.new()
	_camera_name_dialog.title = "Save Camera Preset"
	_camera_name_dialog.add_child(_camera_name_edit)
	_camera_name_dialog.confirmed.connect(_on_camera_preset_named)
	add_child(_camera_name_dialog)
	view_popup.id_pressed.connect(_on_view_preset)

	# Recent Models / Recent Motions submenus, osim_render style: max 10,
	# most-recent-first, a disabled placeholder when empty.
	var recent_popup := _recent_menu.get_popup()
	_recent_models_popup = PopupMenu.new()
	_recent_motions_popup = PopupMenu.new()
	recent_popup.add_submenu_node_item("Recent Models", _recent_models_popup)
	recent_popup.add_submenu_node_item("Recent Motions", _recent_motions_popup)
	_recent_models_popup.index_pressed.connect(
		func(index: int): load_model(_recent_models[index]))
	_recent_motions_popup.index_pressed.connect(
		func(index: int): load_motion(_recent_motions[index]))
	_rebuild_recent_menus()

	_appearance_panel = OSimAppearancePanel.new()
	_appearance_panel.hide()
	add_child(_appearance_panel)
	_appearance_panel.setup(_presentation)
	_appearance_panel.preset_selected.connect(_on_appearance_preset_selected)

	_apply_icons()

	_load_settings()
	# _load_settings may have restored a preset and per-field tweaks, so the
	# panel's controls have to be re-read from the settings it actually applied.
	_appearance_panel.select_preset(_preset_name)
	_appearance_panel.refresh()

	_status_label.text = "Open a .osim model to begin -- drag and drop works too. R reloads."
	if not _model_path_edit.text.is_empty():
		_status_label.text = "Press R to reload %s" % _model_path_edit.text.get_file()

	# On web, never greet a visitor with an empty viewport. A returning visitor
	# has a model path restored from the last session -- reload it, since the
	# file is still in the browser's persistent storage. Otherwise stage the
	# bundled sample. Either way the page opens with something on screen.
	if OS.has_feature("web"):
		var restored := _model_path_edit.text.strip_edges()
		if restored.is_empty() or not FileAccess.file_exists(restored):
			_stage_and_load_sample_web()
		else:
			load_model(restored)
		_maybe_capture_for_figure()


## Screenshot-on-load, for the paper's figure, and ONLY when the page was opened
## with `?shot=1`. Behind a flag rather than a build variant so the image is of
## the shipped app and not of something assembled to be photographed: a visitor
## without the parameter gets exactly the app they would have got anyway.
##
## The app captures itself instead of a tool capturing the browser window. The
## result is the canvas at its real pixel size, with no desktop around it, and
## it regenerates by re-running the export.
func _maybe_capture_for_figure() -> void:
	var search := ""
	var loc: JavaScriptObject = JavaScriptBridge.get_interface("location")
	if loc != null:
		search = str(loc.search)
	if not search.contains("shot"):
		return

	for _i in SHOT_DELAY_FRAMES:
		await get_tree().process_frame
	# Fit the model in frame first: the camera starts wherever the restored
	# session left it, and a figure of an off-screen model proves nothing.
	# The camera eases toward its target rather than snapping, so the capture
	# has to wait for the move to settle -- framing and shooting in the same
	# frame photographs the start of the move, not the end of it.
	_frame_camera()
	for _i in SHOT_SETTLE_FRAMES:
		await get_tree().process_frame

	if TraceExport.capture_viewport("fig2_screenshot.png", get_viewport()):
		JavaScriptBridge.eval("document.title = 'shot: captured';", true)


## Copy the bundled sample .osim out of the export pack into a loose user://
## file, then load it. OpenSim reads via C++ std::ifstream, which can open a
## real user:// (IDBFS/MEMFS) path but not a file inside Godot's .pck archive.
func _stage_and_load_sample_web() -> void:
	var src := FileAccess.open(BUNDLED_SAMPLE, FileAccess.READ)
	if src == null:
		push_warning("[web] sample model not bundled; skipping")
		return
	var bytes := src.get_buffer(src.get_length())
	src.close()

	DirAccess.make_dir_recursive_absolute("user://samples")
	var dst_path := "user://samples/arm26.osim"
	var dst := FileAccess.open(dst_path, FileAccess.WRITE)
	if dst == null:
		push_warning("[web] could not stage sample model")
		return
	dst.store_buffer(bytes)
	dst.close()

	load_model(dst_path)


## Keep the 3D render target at the same pixel size as the panel that shows it.
## The SubViewport carries a fixed size from the scene file, so any panel with a
## different aspect letterboxes the render into dead bands -- and on the web the
## panel is whatever the browser window happens to leave over.
func _sync_viewport_size() -> void:
	var panel := _viewport_container.size
	_subviewport.size = Vector2i(maxi(2, int(panel.x)), maxi(2, int(panel.y)))


## Follow has to run after whatever moved the model this frame -- playback,
## a coordinate slider or an IK drag -- so it rides _process rather than
## hooking each of those paths. It early-returns when nothing is tracked.
func _process(_delta: float) -> void:
	_update_follow()


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_R and not _model_path_edit.text.is_empty():
			load_model(_model_path_edit.text)
			return
		if event.keycode == KEY_ESCAPE:
			EventBus.selection_changed.emit("", "")
			return
		var table: Dictionary = (VIEW_SHORTCUTS_SHIFTED if event.shift_pressed
			else VIEW_SHORTCUTS)
		if table.has(event.keycode):
			apply_view(table[event.keycode])


## Load a model through ModelManager and rebuild the 3D scene from it.
## Web: pop the browser file picker, then load the uploaded .osim.
func _on_web_open_model() -> void:
	_status_label.text = "Choose a .osim file ..."
	_web_file.request_file(".osim", func(path: String):
		if path.is_empty():
			_status_label.text = "Open cancelled"
			return
		load_model(path))


## Web: pop the browser folder picker, stage the meshes, and reload the current
## model so they appear. A folder path cannot be read from a browser, so this
## uploads the folder's contents into user://geometry instead.
func _on_web_set_geometry() -> void:
	_status_label.text = "Choose a Geometry folder ..."
	_web_file.request_directory(func(dir: String):
		if dir.is_empty():
			_status_label.text = "No meshes found in that folder"
			return
		_geometry_path_edit.text = dir
		ModelManager.add_geometry_search_path(dir)
		if not _model_path_edit.text.is_empty():
			load_model(_model_path_edit.text)   # reload with the new geometry
		else:
			_status_label.text = "Geometry set -- open a model to see it")


## Web: pop the browser file picker, then load the uploaded motion.
func _on_web_open_motion() -> void:
	if not ModelManager.has_model():
		_status_label.text = "Load a model before loading a motion"
		return
	_status_label.text = "Choose a motion file ..."
	_web_file.request_file(".sto,.mot", func(path: String):
		if path.is_empty():
			_status_label.text = "Open cancelled"
			return
		load_motion(path))


func load_model(path: String) -> void:
	_model_path_edit.text = path
	_status_label.text = "Loading %s ..." % path.get_file()
	var ok := ModelManager.load_model(path, _geometry_path_edit.text.strip_edges(), true)
	if not ok:
		return  # model_load_failed has already updated the status bar
	_scene.build_from_manager()
	# A rebuild makes new nodes with the visualizers' own materials, so any
	# category overrides have to be laid back over them.
	_scene.apply_category_appearance(_presentation.settings)
	_populate_category_menus()
	_rebuild_follow_picker()
	_frame_camera()


## Left-click in the viewport selects (or, in pose mode, drags) the body under
## the cursor. Events arrive in TextureRect-local coordinates; rescale into
## SubViewport pixels the same way viewport_input_handler does.
func _on_viewport_gui_input(event: InputEvent) -> void:
	if not _scene.is_built():
		return
	if not (event is InputEventMouseButton or event is InputEventMouseMotion):
		return
	var viewport_pos: Vector2 = event.position * Vector2(_subviewport.size) / _viewport_container.size

	if _pose_mode:
		_handle_pose_input(event, viewport_pos)
		return

	if event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_LEFT:
		var hit := _drag_controller.pick_body(
			_camera.project_ray_origin(viewport_pos), _camera.project_ray_normal(viewport_pos))
		if not hit.is_empty():
			EventBus.selection_changed.emit("body", hit["body"])
		else:
			# Clicking empty space clears the selection.
			EventBus.selection_changed.emit("", "")


func _handle_pose_input(event: InputEvent, viewport_pos: Vector2) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			if _player.is_playing():
				_player.pause()
			if _drag_controller.begin_drag(viewport_pos):
				var body_name := _drag_controller.get_dragged_body()
				var grab_pt = _drag_controller.project_to_drag_plane(viewport_pos)
				if grab_pt != null:
					_drag_sphere.global_position = grab_pt as Vector3
				_drag_sphere.visible = true
				EventBus.selection_changed.emit("body", body_name)
				_status_label.text = "Dragging '%s'..." % body_name
			else:
				var any_hit := _drag_controller.pick_body(
					_camera.project_ray_origin(viewport_pos),
					_camera.project_ray_normal(viewport_pos),
					false)
				if not any_hit.is_empty() and not ModelManager.is_body_movable(String(any_hit["body"])):
					_status_label.text = "'%s' is welded to ground (0 DOFs) -- left-drag a movable limb segment" % any_hit["body"]
					push_warning("[Pose] '%s' is welded to ground (0 DOFs); drag a movable limb segment instead." % any_hit["body"])
			_viewport_container.accept_event()
		else:
			_drag_controller.end_drag()
			_drag_sphere.visible = false
			_viewport_container.accept_event()
	elif event is InputEventMouseMotion and _drag_controller.is_dragging():
		var result := _drag_controller.update_drag(viewport_pos)
		var target = _drag_controller.project_to_drag_plane(viewport_pos)
		if target != null:
			_drag_sphere.global_position = target as Vector3
		if not result.is_empty() and not result.get("converged", false):
			var err_msg := String(result.get("error", ""))
			if not err_msg.is_empty():
				_status_label.text = "IK solve failed: %s" % err_msg.get_slice("\n", 0)
				push_warning("[Pose] IK solve failed on '%s': %s" % [
					_drag_controller.get_dragged_body(), err_msg])
		# Green when the IK tracks the target, through red as the target
		# overshoots the reachable set (~5 cm error reads fully red).
		var marker_error: float = result.get("marker_error", 0.0)
		_drag_sphere_material.albedo_color = Color(0.15, 0.9, 0.2).lerp(
			Color(0.95, 0.15, 0.1), clampf(marker_error / 0.05, 0.0, 1.0))
		_viewport_container.accept_event()


func _on_pose_toggled(pressed: bool) -> void:
	_pose_mode = pressed
	_toggle_pose.text = "Pose: ON" if pressed else "Pose"
	if pressed:
		if _player.is_playing():
			_player.pause()
		_status_label.text = "Pose mode ON -- left-drag a movable limb segment in the viewport"
	else:
		_drag_controller.end_drag()
		_drag_sphere.visible = false
		_status_label.text = "Pose mode OFF"


func _on_pin_toggled(_coordinate_name: String, _pinned: bool) -> void:
	_update_pinned_coordinates()


## The drag controller's pin list is the union of per-row pins and, when Pin
## Root is on, the floating base's six coordinates.
func _update_pinned_coordinates() -> void:
	var pins := _coordinate_panel.get_pinned_coordinates()
	if _pin_root_button.button_pressed:
		for coord_name in _root_coordinates:
			if not coord_name in pins:
				pins.append(coord_name)
	_drag_controller.pinned_coordinates = pins


func _on_reg_weight_changed(value: float) -> void:
	if ModelManager.has_drag_rig():
		ModelManager.get_pose_solver().set_regularization_weight(value)


func _on_selection_changed(kind: String, item_name: String) -> void:
	_clear_highlight()
	var node: Node3D = null
	match kind:
		"body":
			node = _scene.get_body_node(item_name)
		"joint":
			node = _scene.get_joint_node(item_name)
		"marker":
			node = _scene.get_marker_node(item_name)
		"muscle":
			node = _scene.get_muscle_node(item_name)
	if node == null:
		return
	var meshes := node.find_children("*", "MeshInstance3D", true, false)
	if node is MeshInstance3D:
		meshes.append(node)
	for mesh in meshes:
		_highlight_restore[mesh] = mesh.material_override
		mesh.material_override = _highlight_material


func _clear_highlight() -> void:
	for mesh in _highlight_restore:
		if is_instance_valid(mesh):
			mesh.material_override = _highlight_restore[mesh]
	_highlight_restore.clear()


func _frame_camera() -> void:
	var bounds := _scene.compute_bounds()
	if bounds.size != Vector3.ZERO:
		_camera.frame_bounds(bounds)
		# The floor's AUTO placement sits it under the model, so it needs the
		# new extent whenever the scene is rebuilt.
		_presentation.set_content_bounds(bounds)


## Recenter and fit the camera to the model where it is now. The manual escape
## hatch for when a motion has walked the model off-screen -- frame_bounds reads
## the current body positions, so it finds the model wherever the pose left it.
func _on_frame_pressed() -> void:
	if not _scene.is_built():
		return
	_frame_camera()
	# If following, re-anchor so this framing sticks: frame_bounds moved the
	# pivot, and the next follow update would otherwise overwrite it. Re-arming
	# follow adopts the new pivot as its base.
	if not _camera.follow_body.is_empty():
		_camera.set_follow_body(_camera.follow_body, _body_position(_camera.follow_body))
	_status_label.text = "Framed model"


## Load a .mot/.sto motion for the currently loaded model.
func load_motion(path: String) -> void:
	if not ModelManager.has_model():
		_status_label.text = "Load a model before loading a motion"
		return
	if not _player.load_motion(path):
		_status_label.text = "Could not load motion: %s" % path.get_file()
		return
	# Ground reactions almost always ship next to the motion they belong to, so
	# look for them rather than making the user find the file twice. Silent when
	# there is nothing to find -- most motions have no GRF.
	if not ModelManager.has_ground_reactions():
		var beside := OSimGrfLoader.find_beside_motion(path)
		if not beside.is_empty():
			ModelManager.load_ground_reactions(beside)


## Load ground reactions and, on success, switch the overlay on -- a user who
## just opened a GRF file wants to see it, not to hunt for the toggle.
func load_grf(path: String) -> void:
	if not ModelManager.load_ground_reactions(path):
		_status_label.text = "Could not load GRF: %s" % path.get_file()
		return
	# Opening a GRF by hand is a request to see it. Auto-discovery on motion
	# open deliberately does not do this -- it should not switch on an overlay
	# nobody asked for.
	_scene.set_category_visible(OpenSimScene.CATEGORY_GROUND_REACTIONS, true)
	var menu: OSimCategoryMenu = _category_menus.get(
		OpenSimScene.CATEGORY_GROUND_REACTIONS)
	if menu != null:
		menu.set_category_visible(true)
	_scene.refresh_from_model()


## Every path that loads or clears a GRF comes through here, so the dropdown is
## filled in one place -- the auto-discovery on motion open does not go through
## load_grf(), and used to leave the toolbar button disabled with plates loaded.
## Enable only the entries that have something to unload.
func _refresh_unload_menu() -> void:
	var popup := _unload_menu.get_popup()
	popup.set_item_disabled(popup.get_item_index(UNLOAD_MODEL), not ModelManager.has_model())
	popup.set_item_disabled(popup.get_item_index(UNLOAD_MOTION), _player.get_motion() == null)
	popup.set_item_disabled(
		popup.get_item_index(UNLOAD_GRF), not ModelManager.has_ground_reactions())


func _on_unload_pressed(id: int) -> void:
	match id:
		UNLOAD_MODEL:
			unload_model()
		UNLOAD_MOTION:
			unload_motion()
		UNLOAD_GRF:
			ModelManager.clear_ground_reactions()
			_scene.refresh_from_model()
			_status_label.text = "Ground reactions unloaded"


## Tear down the current model: the scene, the loaded motion and GRF go with it,
## and every panel resets through the model_unloaded signal.
func unload_model() -> void:
	unload_motion()
	_scene.clear()
	ModelManager.unload_model()   # clears GRF and emits model_unloaded
	_model_path_edit.text = ""
	_rebuild_follow_picker()
	for category in _category_menus:
		(_category_menus[category] as OSimCategoryMenu).set_items(PackedStringArray())
	_empty_state.visible = true
	_status_label.text = "Model unloaded"


## Drop the motion but keep the model where it is. Resets the transport.
func unload_motion() -> void:
	_player.clear_motion()
	_suppress_timeline_signal = true
	_time_slider.value = _time_slider.min_value
	_suppress_timeline_signal = false
	_time_slider.editable = false
	_play_pause_button.disabled = true
	_stop_button.disabled = true
	_play_pause_button.text = "Play"
	_play_pause_button.icon = load(ICON_DIR % "play")
	_time_label.text = ""
	if ModelManager.has_model():
		_status_label.text = "Motion unloaded"


func _on_grf_loaded(info: Dictionary) -> void:
	var menu: OSimCategoryMenu = _category_menus.get(
		OpenSimScene.CATEGORY_GROUND_REACTIONS)
	if menu != null:
		menu.set_items(ModelManager.get_grf_plate_names())

	if info.is_empty():
		return
	var plates: PackedStringArray = info.get("plates", PackedStringArray())
	_status_label.text = "GRF: %s -- %d plates %s, %d frames, peak %.0f N" % [
		String(info.get("path", "")).get_file(), plates.size(), str(plates),
		int(info.get("frames", 0)), float(info.get("peak", 0.0))]


## Web: pop the browser file picker, then load the uploaded GRF. An
## ExternalLoads .xml is no use here -- it names a datafile that was never
## uploaded -- so the picker asks for the data file itself.
func _on_web_open_grf() -> void:
	if not ModelManager.has_model():
		_status_label.text = "Load a model before loading ground reactions"
		return
	_status_label.text = "Choose a GRF file ..."
	_web_file.request_file(".mot,.sto", func(path: String):
		if path.is_empty():
			_status_label.text = "Open cancelled"
			return
		load_grf(path))


func _on_motion_loaded(info: Dictionary) -> void:
	var motion_path := String(info.get("path", ""))
	if not motion_path.is_empty():
		_recent_motions = _push_recent(_recent_motions, motion_path)
		_rebuild_recent_menus()
		_save_settings()
	_suppress_timeline_signal = true
	_time_slider.min_value = info["start_time"]
	_time_slider.max_value = info["end_time"]
	_time_slider.value = info["start_time"]
	_suppress_timeline_signal = false
	_time_slider.editable = true
	_play_pause_button.disabled = false
	_stop_button.disabled = false
	_player.loop = _loop_checkbox.button_pressed
	_player.playback_speed = _speed_spinbox.value
	# A states file can put a floating-base model far from where it loaded, so
	# the load-time framing leaves it off-screen. Reframe on the motion's first
	# pose -- unless the camera is following a body, which already keeps it in
	# view and which the user has deliberately engaged.
	#
	# Deferred, not immediate: set_motion emits motion_loaded BEFORE it applies
	# the first frame, so framing now would frame the old pose. The deferred
	# call runs after set_motion returns, once the model has moved.
	if _camera.follow_body.is_empty():
		_frame_camera.call_deferred()
	_status_label.text = "Motion: %s -- %d frames, %.2f s" % [
		String(info.get("path", "")).get_file(), info.get("frames", 0), info.get("duration", 0.0)]


func _on_play_pause_pressed() -> void:
	if _player.is_playing():
		_player.pause()
	else:
		_player.play()


func _on_playback_state_changed(playing: bool) -> void:
	_play_pause_button.text = "Pause" if playing else "Play"
	_play_pause_button.icon = load(ICON_DIR % ("pause" if playing else "play"))


func _on_timeline_changed(value: float) -> void:
	if _suppress_timeline_signal:
		return
	_player.seek(value)


func _on_playback_time_changed(time: float, frame_index: int) -> void:
	_suppress_timeline_signal = true
	_time_slider.value = time
	_suppress_timeline_signal = false
	_time_label.text = "t=%.2fs  frame %d" % [time, frame_index]
	# Playback writes coordinates directly into the model; mirror them into the
	# sliders here (UI sync belongs on the bus, not in the per-frame path).
	_coordinate_panel.sync_from_model()


func _on_speed_changed(value: float) -> void:
	_player.playback_speed = value


func _on_loop_toggled(pressed: bool) -> void:
	_player.loop = pressed


func _on_category_toggled(pressed: bool, category: String) -> void:
	_scene.set_category_visible(category, pressed)
	# Hidden categories skip their per-frame updates, so a re-shown one can be
	# stale (muscles especially -- their geometry is only rebuilt when visible).
	if pressed:
		_scene.refresh_from_model()


func _on_category_toggled_by_menu(category: String, visible_: bool) -> void:
	_on_category_toggled(visible_, category)


## One element within a category was toggled. Re-show the category first if it
## was off, otherwise ticking an item appears to do nothing.
func _on_item_toggled(category: String, item: String, visible_: bool) -> void:
	_scene.set_item_visible(category, item, visible_)
	if visible_ and not _scene.is_category_visible(category):
		_scene.set_category_visible(category, true)
	_scene.refresh_from_model()


## Fill every dropdown with the newly loaded model's elements.
func _populate_category_menus() -> void:
	for category in _category_menus:
		var menu: OSimCategoryMenu = _category_menus[category]
		menu.set_items(_scene.get_item_names(category))
		menu.set_category_visible(_scene.is_category_visible(category))


func _on_activation_toggled(pressed: bool) -> void:
	_scene.show_muscle_activation = pressed
	_scene.refresh_from_model()


## Browsing to a Geometry folder both sets the field and remembers it as a
## search path, so the next model that names a mesh this folder happens to have
## finds it without being pointed at it again.
func _on_geometry_dir_selected(dir: String) -> void:
	_geometry_path_edit.text = dir
	ModelManager.add_geometry_search_path(dir)
	_save_settings()
	if not _model_path_edit.text.is_empty():
		load_model(_model_path_edit.text)   # rebuild so the new meshes appear


func _on_files_dropped(files: PackedStringArray) -> void:
	for file in files:
		if file.get_extension().to_lower() == "osim":
			load_model(file)
			return
	_status_label.text = "Only .osim files can be dropped here"


func _on_view_preset(id: int) -> void:
	if id == APPEARANCE_MENU_ID:
		_appearance_panel.popup_centered(Vector2i(380, 640))
		return
	if id == ORTHOGRAPHIC_MENU_ID:
		set_orthographic(_camera.projection != Camera3D.PROJECTION_ORTHOGONAL)
		return
	if id == SAVE_CAMERA_MENU_ID:
		_camera_name_edit.text = ""
		_camera_name_dialog.popup_centered(Vector2i(300, 110))
		_camera_name_edit.grab_focus()
		return
	if id >= CAMERA_PRESET_ID_BASE:
		restore_camera_preset(_camera_presets.keys()[id - CAMERA_PRESET_ID_BASE])
		return
	if _scene.is_built():
		_camera.apply_preset(VIEW_PRESETS[id], _scene.compute_bounds(), false)


## Orthographic removes perspective foreshortening, which is what you want for
## a figure where limb lengths have to be comparable across the frame.
func set_orthographic(enabled: bool) -> void:
	_camera.projection = (Camera3D.PROJECTION_ORTHOGONAL if enabled
		else Camera3D.PROJECTION_PERSPECTIVE)
	if enabled and _scene.is_built():
		# Ortho ignores fov and uses size instead, so refit or the model either
		# fills nothing or overflows the frame.
		var bounds := _scene.compute_bounds()
		if bounds.size != Vector3.ZERO:
			_camera.size = maxf(bounds.size.x, bounds.size.y) * 1.4
	var popup := _view_menu.get_popup()
	var index := popup.get_item_index(ORTHOGRAPHIC_MENU_ID)
	if index >= 0:
		popup.set_item_checked(index, enabled)


## Follow entries are the model's bodies, so the list is rebuilt per model.
## Selecting resets tracking to the body's current position, so engaging follow
## never jumps the view.
func _rebuild_follow_picker() -> void:
	_follow_picker.clear()
	_follow_picker.add_item(NO_FOLLOW)
	for body_name in ModelManager.get_body_names():
		_follow_picker.add_item(body_name)
	_follow_picker.selected = 0
	_camera.clear_follow()


func _on_follow_selected(index: int) -> void:
	if index <= 0:
		_camera.clear_follow()
		_status_label.text = "Camera follow off"
		return
	var body_name := _follow_picker.get_item_text(index)
	_camera.set_follow_body(body_name, _body_position(body_name))
	_status_label.text = "Camera following %s" % body_name


func _body_position(body_name: String) -> Vector3:
	var node := _scene.get_body_node(body_name)
	return Vector3.ZERO if node == null else node.global_position


## Called after every frame update so a tracked body keeps its framing.
func _update_follow() -> void:
	if _camera.follow_body.is_empty():
		return
	_camera.update_follow(_body_position(_camera.follow_body))


## Store where the camera is now under `preset_name`. Saved rather than derived
## so a framing found by hand -- the one that actually shows the thing you care
## about -- can be returned to exactly.
func save_camera_preset(preset_name: String) -> void:
	if preset_name.strip_edges().is_empty():
		return
	_camera_presets[preset_name] = {
		"rotation": _camera.target_rotation,
		"pivot": _camera.camera_pivot,
		"distance": _camera.target_distance,
		"orthographic": _camera.projection == Camera3D.PROJECTION_ORTHOGONAL,
	}
	_rebuild_camera_preset_menu()
	_save_settings()
	_status_label.text = "Saved camera preset '%s'" % preset_name


func restore_camera_preset(preset_name: String) -> void:
	var preset: Dictionary = _camera_presets.get(preset_name, {})
	if preset.is_empty():
		return
	_camera.target_rotation = preset["rotation"]
	_camera.rotation = preset["rotation"]
	_camera.camera_pivot = preset["pivot"]
	_camera.target_distance = preset["distance"]
	_camera.current_distance = preset["distance"]
	set_orthographic(bool(preset["orthographic"]))
	_status_label.text = "Camera preset '%s'" % preset_name


func _on_camera_preset_named() -> void:
	save_camera_preset(_camera_name_edit.text.strip_edges())


## Saved presets live at the bottom of the View menu, rebuilt whenever the set
## changes so the ids stay in step with the dictionary order.
func _rebuild_camera_preset_menu() -> void:
	var popup := _view_menu.get_popup()
	while popup.get_item_count() > 0 			and popup.get_item_id(popup.get_item_count() - 1) >= CAMERA_PRESET_ID_BASE:
		popup.remove_item(popup.get_item_count() - 1)
	var index := 0
	for preset_name in _camera_presets:
		popup.add_item("Camera: %s" % preset_name, CAMERA_PRESET_ID_BASE + index)
		index += 1


func apply_view(preset: String) -> void:
	if _scene.is_built():
		_camera.apply_preset(preset, _scene.compute_bounds(), false)


## The panel swapped the whole settings object; record which named look it is so
## _save_settings persists the choice rather than only the resulting fields.
func _on_appearance_preset_selected(preset_name: String) -> void:
	_preset_name = preset_name
	_frame_camera_bounds_to_floor()
	_save_settings()


## Front-insert `path`, deduplicating and trimming to MAX_RECENT.
static func _push_recent(list: PackedStringArray, path: String) -> PackedStringArray:
	var out := PackedStringArray()
	out.append(path)
	for existing in list:
		if existing != path and out.size() < MAX_RECENT:
			out.append(existing)
	return out


func _rebuild_recent_menus() -> void:
	_rebuild_recent_popup(_recent_models_popup, _recent_models, "(no recent models)")
	_rebuild_recent_popup(_recent_motions_popup, _recent_motions, "(no recent motions)")


func _rebuild_recent_popup(popup: PopupMenu, paths: PackedStringArray,
		empty_text: String) -> void:
	popup.clear()
	if paths.is_empty():
		popup.add_item(empty_text)
		popup.set_item_disabled(0, true)
		return
	for path in paths:
		# The filename is the readable part; the full path lives in the tooltip
		# so twin filenames from different folders stay distinguishable.
		popup.add_item(path.get_file())
		popup.set_item_tooltip(popup.get_item_count() - 1, path)


func _load_settings() -> void:
	var config := ConfigFile.new()
	if config.load(CONFIG_PATH) != OK:
		return
	_model_path_edit.text = config.get_value("paths", "last_model", "")
	_recent_models = config.get_value("paths", "recent_models", PackedStringArray())
	_recent_motions = config.get_value("paths", "recent_motions", PackedStringArray())
	_rebuild_recent_menus()
	ModelManager.set_geometry_search_paths(
		config.get_value("paths", "geometry_search_paths", PackedStringArray()))
	var geometry: String = config.get_value("paths", "last_geometry", "")
	# An empty restore on web would drop the bundled geometry default set above,
	# leaving the sample model as untextured placeholder boxes.
	if not (OS.has_feature("web") and geometry.strip_edges().is_empty()):
		_geometry_path_edit.text = geometry
	_splits.split_offset = config.get_value("layout", "outliner_split", _splits.split_offset)
	_center_split.split_offset = config.get_value(
		"layout", "right_dock_split", _center_split.split_offset)
	_right_split.split_offset = config.get_value(
		"layout", "inspector_split", _right_split.split_offset)
	# The browser owns the canvas size; pushing a persisted desktop window size
	# onto the web build fights the page layout.
	if not OS.has_feature("web"):
		var saved_size: Vector2i = config.get_value("layout", "window_size", get_window().size)
		var usable := DisplayServer.screen_get_usable_rect(get_window().current_screen)
		if usable.size.x > 0 and usable.size.y > 0:
			saved_size = Vector2i(mini(saved_size.x, usable.size.x), mini(saved_size.y, usable.size.y))
		get_window().size = saved_size

	# Appearance rides the same file, so a returning web visitor keeps their look.
	# Start from the named preset, then lay any individually-tweaked fields over
	# it -- that way a preset gaining a new field in a later build still picks up
	# the new default instead of being stuck with a stale saved value.
	_camera_presets = config.get_value("camera", "presets", {})
	_rebuild_camera_preset_menu()
	_preset_name = config.get_value("appearance", "preset", OSimViewPresets.STUDIO)
	var appearance := OSimViewPresets.make(_preset_name)
	appearance.from_dict(config.get_value("appearance", "settings", {}))
	_presentation.settings = appearance
	_presentation.apply()


func _save_settings() -> void:
	var config := ConfigFile.new()
	config.set_value("paths", "last_model", _model_path_edit.text)
	config.set_value("paths", "last_geometry", _geometry_path_edit.text)
	config.set_value("paths", "recent_models", _recent_models)
	config.set_value("paths", "recent_motions", _recent_motions)
	config.set_value("paths", "geometry_search_paths",
		ModelManager.get_user_geometry_search_paths())
	config.set_value("layout", "outliner_split", _splits.split_offset)
	config.set_value("layout", "right_dock_split", _center_split.split_offset)
	config.set_value("layout", "inspector_split", _right_split.split_offset)
	config.set_value("layout", "window_size", get_window().size)
	config.set_value("camera", "presets", _camera_presets)
	config.set_value("appearance", "preset", _preset_name)
	config.set_value("appearance", "settings", _presentation.settings.to_dict())
	config.save(CONFIG_PATH)


## Swap the whole look, discarding per-field tweaks. Kept here rather than in the
## panel so the setting and its persistence stay together.
func apply_view_preset(preset_name: String) -> void:
	_preset_name = preset_name
	_presentation.settings = OSimViewPresets.make(preset_name)
	_presentation.apply()
	_frame_camera_bounds_to_floor()
	_save_settings()


## A preset can change floor placement, so re-feed the current model extent.
func _frame_camera_bounds_to_floor() -> void:
	if _scene.is_built():
		var bounds := _scene.compute_bounds()
		if bounds.size != Vector3.ZERO:
			_presentation.set_content_bounds(bounds)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_save_settings()


func _on_model_loaded(info: Dictionary) -> void:
	var loaded_path := String(info.get("path", ""))
	if not loaded_path.is_empty():
		_recent_models = _push_recent(_recent_models, loaded_path)
		_rebuild_recent_menus()
	# Pin Root is only offered when this model actually has a floating base --
	# on a welded model the button would be a no-op pretending otherwise.
	_root_coordinates = ModelManager.get_free_root_coordinates()
	_pin_root_button.visible = not _root_coordinates.is_empty()
	_pin_root_button.button_pressed = false
	_update_pinned_coordinates()
	# Scene nodes were rebuilt; any highlighted meshes are gone.
	_highlight_restore.clear()
	# The pose solver is recreated on every load; re-apply the UI's weight.
	_on_reg_weight_changed(_reg_weight_slider.value)
	_empty_state.visible = false
	# A freshly loaded model starts with nothing selected. Without this the
	# outliner can carry a stale row across a reload, and on the web a stray
	# pointer event delivered to the canvas as the page takes focus lands as a
	# viewport pick -- so the first thing a visitor sees is one bone highlighted
	# orange for no reason they can explain.
	var outliner: Tree = get_node("%Outliner")
	if outliner != null:
		outliner.deselect_all()
	_save_settings()
	_status_label.text = "%s -- %d bodies, %d coordinates" % [
		info.get("name", "model"), info.get("num_bodies", 0), info.get("num_coordinates", 0)]


func _on_model_load_failed(_path: String, error: String) -> void:
	_status_label.text = "Load failed: %s" % error
