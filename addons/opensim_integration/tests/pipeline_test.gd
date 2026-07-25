extends Node

## Drives OpenSim's own tools through GodotOpenSimTools as real dependency
## chains, where each stage consumes what the previous one produced:
##
##   Arm26     IK -> ID
##   Gait2354  Scale -> IK -> ID
##
## The Gait2354 chain is the load-bearing one: Scale writes the subject model
## that IK then loads, IK writes the motion that ID then reads, and ID also
## pulls external ground-reaction loads. Nothing is hand-fed between stages, so
## a pass means the whole pipeline ran, not three tools that happened to work.
##
## Every setup is the canonical one installed with OpenSim 4.6, unmodified.
##
## Desktop: godot --headless --path godot_opensim res://addons/opensim_integration/tests/pipeline_test.tscn
## Web:     point run/main_scene here, export, read window.__osim_pipeline.

const ARM26_DIR := "res://addons/opensim_integration/models/Arm26/Pipeline"
const GAIT_DIR := "res://addons/opensim_integration/models/Gait2354/Pipeline"

## Inputs only -- intermediates are produced by the chain itself.
const ARM26_INPUTS: Array[String] = [
	"arm26.osim",
	"arm26_elbow_flex.trc",
	"arm26_Setup_InverseKinematics.xml",
	"arm26_Setup_InverseDynamics.xml",
]

const GAIT_INPUTS: Array[String] = [
	"gait2354_simbody.osim",
	"gait2354_Scale_MarkerSet.xml",
	"subject01_static.trc",
	"subject01_walk1.trc",
	"subject01_walk1_grf.mot",
	"subject01_walk1_grf.xml",
	"subject01_Setup_Scale.xml",
	"subject01_Setup_IK.xml",
	"subject01_Setup_InverseDynamics.xml",
]


func _ready() -> void:
	var lines: Array[String] = []
	var failures := 0

	failures += _run_chain(lines, "Arm26", ARM26_DIR, "arm26", ARM26_INPUTS, [
		{"label": "IK", "setup": "arm26_Setup_InverseKinematics.xml",
		 "output": "arm26_InverseKinematics.mot"},
		{"label": "ID", "setup": "arm26_Setup_InverseDynamics.xml",
		 "output": "FilteredResults/arm26_InverseDynamics.sto"},
	])

	failures += _run_chain(lines, "Gait2354", GAIT_DIR, "gait2354", GAIT_INPUTS, [
		# Scale writes the subject model the next two stages load.
		{"label": "Scale", "setup": "subject01_Setup_Scale.xml",
		 "output": "subject01_simbody.osim"},
		{"label": "IK", "setup": "subject01_Setup_IK.xml",
		 "output": "subject01_walk1_ik.mot"},
		{"label": "ID", "setup": "subject01_Setup_InverseDynamics.xml",
		 "output": "ResultsInverseDynamics/inverse_dynamics.sto"},
	])

	lines.append("=== %d stage(s) failed overall ===" % failures)
	for l in lines:
		print(l)
	_finish(lines, failures == 0)


## Returns the number of failed stages.
func _run_chain(lines: Array[String], title: String, res_dir: String,
		staged_name: String, inputs: Array[String],
		stages: Array) -> int:
	lines.append("--- %s ---" % title)

	var work_dir := _prepare_work_dir(res_dir, staged_name, inputs)
	if work_dir.is_empty():
		lines.append("  could not stage inputs")
		return stages.size()

	var failures := 0
	for stage: Dictionary in stages:
		var setup: String = stage["setup"]
		var ident: Dictionary = GodotOpenSimTools.identify_tool(
			work_dir.path_join(setup))
		var run: Dictionary = GodotOpenSimTools.run_tool(work_dir, setup)

		var produced := work_dir.path_join(stage["output"])
		var size := 0
		if FileAccess.file_exists(produced):
			var f := FileAccess.open(produced, FileAccess.READ)
			if f != null:
				size = f.get_length()
				f.close()

		var ok: bool = bool(run["ok"]) and size > 0
		if not ok:
			failures += 1

		lines.append("  %-5s [%-22s] ran=%-5s %8.1f ms  %-46s %8d B  %s" % [
			stage["label"], ident.get("tool_type", "?"), run["ran"],
			run["elapsed_ms"], stage["output"], size,
			"OK" if ok else ("FAIL " + str(run["error"]).split("\n")[0]),
		])

	return failures


## Desktop runs in place. On web the inputs must be copied out of the pack:
## OpenSim opens paths through the Emscripten FS and cannot read res:// pack
## contents, and the tools also need somewhere writable for their outputs.
func _prepare_work_dir(res_dir: String, staged_name: String,
		inputs: Array[String]) -> String:
	if not OS.has_feature("web"):
		return ProjectSettings.globalize_path(res_dir)

	var staged := "user://pipeline_%s" % staged_name
	DirAccess.make_dir_recursive_absolute(staged)
	for name: String in inputs:
		var bytes := FileAccess.get_file_as_bytes(res_dir.path_join(name))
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
