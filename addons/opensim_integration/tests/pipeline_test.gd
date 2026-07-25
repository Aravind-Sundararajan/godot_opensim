extends Node

## Drives OpenSim's own tools through GodotOpenSimTools, as a real chained
## pipeline rather than isolated calls:
##
##   IK  : arm26_elbow_flex.trc  -> arm26_InverseKinematics.mot
##   ID  : that .mot             -> arm26_InverseDynamics.sto
##
## ID consumes what IK produced, so a pass means the whole chain ran, not just
## two tools in sequence. Setups are the canonical ones installed with
## OpenSim 4.6, unmodified.
##
## Desktop: godot --headless --path godot_opensim res://addons/opensim_integration/tests/pipeline_test.tscn
## Web:     point run/main_scene here, export, read window.__osim_pipeline.

const DIR := "res://addons/opensim_integration/models/Arm26/Pipeline"

const IK_SETUP := "arm26_Setup_InverseKinematics.xml"
const IK_OUTPUT := "arm26_InverseKinematics.mot"
const ID_SETUP := "arm26_Setup_InverseDynamics.xml"
## The ID setup declares results_directory=FilteredResults, so its output lands
## there rather than beside the setup file.
const ID_OUTPUT := "FilteredResults/arm26_InverseDynamics.sto"

## Inputs only. The .mot ID needs is produced by the IK stage, deliberately, so
## the chain is actually exercised.
const STAGED_FILES: Array[String] = [
	"arm26.osim",
	"arm26_elbow_flex.trc",
	"arm26_Setup_InverseKinematics.xml",
	"arm26_Setup_InverseDynamics.xml",
]


func _ready() -> void:
	var lines: Array[String] = []
	var work_dir := _prepare_work_dir()
	if work_dir.is_empty():
		_finish(["could not stage the working directory"], false)
		return

	lines.append("work dir: %s" % work_dir)

	var stages: Array[Dictionary] = [
		{"label": "IK", "setup": IK_SETUP, "output": IK_OUTPUT},
		{"label": "ID", "setup": ID_SETUP, "output": ID_OUTPUT},
	]

	var failures := 0
	for stage: Dictionary in stages:
		var setup: String = stage["setup"]
		var ident: Dictionary = GodotOpenSimTools.identify_tool(
			work_dir.path_join(setup))
		var run: Dictionary = GodotOpenSimTools.run_tool(work_dir, setup)

		var produced := work_dir.path_join(stage["output"])
		var exists := FileAccess.file_exists(produced)
		var size := 0
		if exists:
			var f := FileAccess.open(produced, FileAccess.READ)
			if f != null:
				size = f.get_length()
				f.close()

		var ok: bool = bool(run["ok"]) and exists and size > 0
		if not ok:
			failures += 1

		lines.append("%s [%s] ran=%s %.1f ms output=%s (%d bytes) %s" % [
			stage["label"], ident.get("tool_type", "?"), run["ran"],
			run["elapsed_ms"], stage["output"], size,
			"OK" if ok else ("FAIL " + str(run["error"]).split("\n")[0]),
		])

	lines.append("--- %d/%d stages failed ---" % [failures, stages.size()])
	for l in lines:
		print(l)
	_finish(lines, failures == 0)


## Desktop runs in place. On web the inputs must be copied out of the pack:
## OpenSim opens paths through the Emscripten FS and cannot read res:// pack
## contents, and the tools also need somewhere writable for their outputs.
func _prepare_work_dir() -> String:
	if not OS.has_feature("web"):
		return ProjectSettings.globalize_path(DIR)

	var staged := "user://pipeline"
	DirAccess.make_dir_recursive_absolute(staged)
	for name: String in STAGED_FILES:
		var bytes := FileAccess.get_file_as_bytes(DIR.path_join(name))
		if bytes.is_empty():
			push_error("could not read %s out of the pack" % name)
			return ""
		var f := FileAccess.open(staged.path_join(name), FileAccess.WRITE)
		if f == null:
			push_error("could not stage %s" % name)
			return ""
		f.store_buffer(bytes)
		f.close()
	return ProjectSettings.globalize_path(staged)


func _finish(lines: Array, ok: bool) -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__osim_pipeline = %s; document.title = %s;" % [
			JSON.stringify("\n".join(lines)),
			JSON.stringify("PIPELINE: " + ("OK" if ok else "FAIL")),
		], true)
		return
	get_tree().quit(0 if ok else 1)
