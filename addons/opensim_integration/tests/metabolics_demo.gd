extends Node

## The pipeline's last stage: metabolic cost, joint reaction loads and muscle
## forces, from OpenSim's own AnalyzeTool.
##
## This is the output that makes the whole thing worth doing. Kinematics from IK
## are interesting; metabolic cost is what a study actually reports. OpenSim
## ships subject01_metabolics.osim with an Umberger2010MuscleMetabolicsProbe
## already attached and ships the CMC states that drive it, but ships no Analyze
## setup that reads the two together -- so metabolics_Setup_Analyze.xml is
## AUTHORED HERE. Everything numeric still comes from OpenSim's own probe and
## analysis code.
##
## Desktop: godot --headless --path godot_opensim res://addons/opensim_integration/tests/metabolics_demo.tscn
## Web:     point run/main_scene here, export, read window.__osim_metabolics.
##
## The model is Millard2012EquilibriumMuscle throughout, which matters: the
## Thelen2003Muscle fibre-equilibrium solve is what NaN'd in the browser, and
## this model is not exposed to it. The setup also turns equilibrium solving off
## outright, because the states file already carries activation and fiber_length.

const TraceExport := preload("res://addons/opensim_integration/core/trace_export.gd")

const MODEL_DIR := "res://addons/opensim_integration/models/Metabolics"
const SETUP := "metabolics_Setup_Analyze.xml"
const RESULTS := "ResultsMetabolics"

## Written by the three analyses in the setup. Named individually rather than
## discovered, because the point of this scene is to assert that each of the
## three actually produced its output -- a discovery-based check would pass if
## MuscleAnalysis wrote 20 files and ProbeReporter wrote none.
const EXPECT_PROBES := RESULTS + "/subject01_metabolics_MetabolicsReporter_probes.sto"
const EXPECT_REACTIONS := RESULTS + "/subject01_metabolics_JointReaction_ReactionLoads.sto"
const EXPECT_FIBER := RESULTS + "/subject01_metabolics_MuscleAnalysis_FiberLength.sto"

## Everything AnalyzeTool needs as a loose file. On web the pack is invisible to
## OpenSim's C++ reader, so these are copied out to user:// first.
const STAGED_FILES: Array[String] = [
	"metabolics_Setup_Analyze.xml",
	"subject01_metabolics.osim",
	"subject01_walk_grf.xml",
	"subject01_walk_grf.mot",
	"walk_subject_states.sto",
]


func _ready() -> void:
	var work_dir := _prepare_work_dir()
	if work_dir.is_empty():
		_finish({"ok": false, "error": "could not stage the working directory"})
		return

	print("work dir: ", work_dir)
	DirAccess.make_dir_recursive_absolute(work_dir.path_join(RESULTS))

	var result: Dictionary = GodotOpenSimTools.run_tool(work_dir, SETUP)

	print("=== AnalyzeTool: ProbeReporter + JointReaction + MuscleAnalysis ===")
	print("  tool:       ", result["tool_type"], "  name: ", result["name"])
	print("  ran:        ", result["ran"])
	print("  elapsed:    %.1f ms" % float(result["elapsed_ms"]))
	if not str(result["error"]).is_empty():
		print("  error:      ", str(result["error"]).split("\n")[0])

	# Metabolic power is the headline number, so read it back rather than just
	# asserting a file appeared. A probe that is present but disabled writes a
	# well-formed file full of zeros, and that should not read as success.
	var metabolics := _summarise_total(work_dir.path_join(EXPECT_PROBES), "metabolics_TOTAL")

	var report := {
		"ran": result["ran"],
		"elapsed_ms": result["elapsed_ms"],
		"error": str(result["error"]).split("\n")[0],
		"probes": FileAccess.file_exists(work_dir.path_join(EXPECT_PROBES)),
		"reactions": FileAccess.file_exists(work_dir.path_join(EXPECT_REACTIONS)),
		"fiber_lengths": FileAccess.file_exists(work_dir.path_join(EXPECT_FIBER)),
		"metabolics": metabolics,
	}

	print("  probes .sto:     ", report["probes"])
	print("  reactions .sto:  ", report["reactions"])
	print("  fiber len .sto:  ", report["fiber_lengths"])
	print("=== total metabolic rate (Umberger2010) ===")
	if bool(metabolics["ok"]):
		print("  rows: %d   min %.1f W   mean %.1f W   max %.1f W" % [
			metabolics["rows"], metabolics["min"], metabolics["mean"], metabolics["max"]])
	else:
		print("  unreadable: ", metabolics["error"])

	# Ship the probe trace itself, not only its min/mean/max. The scalars are
	# what the text quotes; the figure has to overlay the two targets' curves,
	# and on web this file is inside IDBFS with no path reachable from outside.
	# After the report is assembled, so a transfer failure cannot cost the run.
	report["traces"] = []
	if report["probes"] and TraceExport.publish(
			"metabolics_probes.sto", work_dir.path_join(EXPECT_PROBES)):
		report["traces"] = ["metabolics_probes.sto"]

	var ok: bool = bool(result["ran"]) and report["probes"] and report["reactions"] \
		and report["fiber_lengths"] and bool(metabolics["ok"]) \
		and float(metabolics["mean"]) > 0.0
	report["ok"] = ok
	print("  VERDICT: ", "OK" if ok else "FAILED")
	_finish(report)


## Desktop runs in place. Web copies the inputs out of the pack into user://,
## because OpenSim opens paths through the Emscripten FS and cannot see res://
## pack contents.
func _prepare_work_dir() -> String:
	if not OS.has_feature("web"):
		return ProjectSettings.globalize_path(MODEL_DIR)

	var staged := "user://metabolics"
	DirAccess.make_dir_recursive_absolute(staged)
	for name in STAGED_FILES:
		var bytes := FileAccess.get_file_as_bytes(MODEL_DIR.path_join(name))
		if bytes.is_empty():
			push_error("could not read %s out of the pack" % name)
			return ""
		var out := FileAccess.open(staged.path_join(name), FileAccess.WRITE)
		if out == null:
			push_error("could not write %s to user://" % name)
			return ""
		out.store_buffer(bytes)
		out.close()

	return ProjectSettings.globalize_path(staged)


## min/mean/max of one named column of an OpenSim .sto. Parsed here rather than
## through Storage because this is a report about the result, not a comparison
## between two of them -- compare_storage covers that case.
func _summarise_total(path: String, column: String) -> Dictionary:
	var out := {"ok": false, "error": "", "rows": 0,
		"min": 0.0, "max": 0.0, "mean": 0.0}

	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		out["error"] = "not readable: " + path
		return out

	var lines := text.split("\n")
	var header := -1
	for i in lines.size():
		if lines[i].strip_edges() == "endheader":
			header = i + 1
			break
	if header < 0 or header >= lines.size():
		out["error"] = "no endheader"
		return out

	var labels := lines[header].split("\t")
	var col := -1
	for i in labels.size():
		if labels[i].strip_edges() == column:
			col = i
			break
	if col < 0:
		out["error"] = "column not found: " + column
		return out

	var lo := INF
	var hi := -INF
	var sum := 0.0
	var n := 0
	for i in range(header + 1, lines.size()):
		var parts := lines[i].strip_edges().split("\t")
		if parts.size() <= col:
			continue
		var v := float(parts[col])
		lo = minf(lo, v)
		hi = maxf(hi, v)
		sum += v
		n += 1

	if n == 0:
		out["error"] = "no data rows"
		return out

	out["ok"] = true
	out["rows"] = n
	out["min"] = lo
	out["max"] = hi
	out["mean"] = sum / n
	return out


func _finish(report: Dictionary) -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__osim_metabolics = %s; document.title = %s;" % [
			JSON.stringify(JSON.stringify(report)),
			JSON.stringify("metabolics: " + ("OK" if report.get("ok", false) else "FAILED")),
		], true)
		# See the note in trace_export.gd: the window global needs a foreground
		# tab and a human; this copy lands on disk and can be read by a script.
		TraceExport.publish_text("metabolics_web.json", JSON.stringify(report, " "))
		return

	var f := FileAccess.open("user://metabolics_demo.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(report, " "))
		f.close()
	get_tree().quit(0 if report.get("ok", false) else 1)
