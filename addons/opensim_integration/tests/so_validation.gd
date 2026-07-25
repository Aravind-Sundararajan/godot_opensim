extends Node

## Runs OpenSim's OWN AnalyzeTool + StaticOptimization from an unmodified setup
## XML, then diffs the activations it produced against a baseline .sto.
## optimizer_probe.gd only exercises SimTK::Optimizer through a stand-in
## problem; this drives the real analysis code.
##
## Desktop: godot --headless --path godot_opensim res://addons/opensim_integration/tests/so_validation.tscn
## Web:     point run/main_scene here, export, read window.__osim_so.
##
## NOTE ON THE BASELINE. The Arm26 OutputReference/ .sto files ship with a
## Version="20302" (OpenSim 3.x-era) setup and do NOT reproduce under 4.6 --
## even the copies installed BY 4.6 disagree with what 4.6 itself computes, by
## 0.0600698 activation (row 49, BIClong). They are therefore not valid ground
## truth. The baseline used here is the .sto that THIS OpenSim produced
## natively, which is what makes the desktop-vs-web comparison a test of the
## WebAssembly port rather than a test of OpenSim version drift.
##
## NOTE ON THE MUSCLE MODEL. Arm26 is Thelen2003Muscle, whose fibre-length
## equilibrium solve is singular at short fibre lengths and is what NaNs in the
## browser. Converting to Millard2012EquilibriumMuscle or DeGrooteFregly2016
## (see the millard/degroote arms below) runs the stock setup unmodified on
## both targets, with identical results.

const MODEL_DIR := "res://addons/opensim_integration/models/Arm26/SOValidation"
const SETUP := "arm26_Setup_StaticOptimization.xml"
const PRODUCED := "PhysiologicalResults/arm26_StaticOptimization_activation.sto"
const BASELINE := "desktop_baseline_activation.sto"

## Same setup with solve_for_equilibrium_for_auxiliary_states=false. If this one
## completes on web while SETUP does not, the fault is in the
## equilibrium-from-storage path rather than in StaticOptimization itself.
const SETUP_NOEQUIL := "arm26_Setup_SO_noequil.xml"
## AnalyzeTool prefixes its output with its own `name` attribute, which is
## arm26_noequil in that setup -- not arm26.
const PRODUCED_NOEQUIL := "NoEquilResults/arm26_noequil_StaticOptimization_activation.sto"

## Same as SETUP, with equilibrium solving still ON, but against a rigid-tendon
## model so there is no fiber-length state to equilibrate. This is what
## OpenSim's own CustomStaticOptimization Matlab example does before running SO.
const SETUP_RIGID := "arm26_Setup_SO_rigid.xml"
const PRODUCED_RIGID := "RigidResults/arm26_rigid_StaticOptimization_activation.sto"
const RIGID_MODEL := "arm26_rigid.osim"

## OpenSim writes activations to 8 decimal places, so this is agreement to the
## precision the files actually carry.
const TOLERANCE := 1e-6

## Everything AnalyzeTool needs as a LOOSE file. On web the pack is invisible to
## OpenSim's C++ reader, so these are copied out to user:// first.
const STAGED_FILES: Array[String] = [
	"arm26.osim",
	"arm26_InverseKinematics.mot",
	"arm26_Setup_StaticOptimization.xml",
	"arm26_Setup_SO_noequil.xml",
	"arm26_Setup_SO_rigid.xml",
	"arm26_Setup_SO_millard.xml",
	"arm26_Setup_SO_degroote.xml",
	"desktop_baseline_activation.sto",
]


func _ready() -> void:
	var versions: Dictionary = GodotOpenSimOptimizerProbe.get_version_info()
	print("=== build identity ===")
	print("  OpenSim:  ", versions["opensim_with_date"])
	print("  Simbody:  ", versions["simbody"])
	print("  Compiler: ", versions["compiler"])

	var work_dir := _prepare_work_dir()
	if work_dir.is_empty():
		_report_failure("could not stage the working directory")
		return

	print("work dir: ", work_dir)

	# Does chdir actually take effect here? AnalyzeTool resolves every path
	# relative to the cwd, and OpenSim discards chDir's error code.
	var cd: Dictionary = GodotOpenSimOptimizerProbe.probe_chdir(work_dir)
	print("=== chdir ===")
	print("  before:  ", cd.get("before", ""))
	print("  after:   ", cd.get("after", ""))
	print("  changed: ", cd.get("changed", false), "  mkdir_ok: ", cd.get("mkdir_ok", false))

	# A/B: the shipped setup, then the same setup with equilibrium solving off.
	var report: Dictionary = GodotOpenSimOptimizerProbe.run_static_optimization(
		work_dir, SETUP, PRODUCED, work_dir.path_join(BASELINE))
	var noequil: Dictionary = GodotOpenSimOptimizerProbe.run_static_optimization(
		work_dir, SETUP_NOEQUIL, PRODUCED_NOEQUIL, work_dir.path_join(BASELINE))

	# Third arm: equilibrium solving still ON, but with a rigid tendon so there
	# is no fiber-length state to solve for.
	var rigid_gen: Dictionary = GodotOpenSimOptimizerProbe.write_rigid_tendon_model(
		work_dir.path_join("arm26.osim"), work_dir.path_join(RIGID_MODEL))
	var rigid: Dictionary = GodotOpenSimOptimizerProbe.run_static_optimization(
		work_dir, SETUP_RIGID, PRODUCED_RIGID, work_dir.path_join(BASELINE))

	var results_by_mode: Dictionary = {}

	print("=== A/B/C ===")
	print("  equil=true  compliant -> ran=", report["ran"],
		" err=", str(report["error"]).split("\n")[0])
	print("  equil=false compliant -> ran=", noequil["ran"],
		" max_abs_error=", noequil["max_abs_error"], " rows=", noequil["rows"])
	print("  equil=true  RIGID     -> gen_ok=", rigid_gen["ok"],
		" muscles=", rigid_gen["muscles_changed"],
		" ran=", rigid["ran"], " err=", str(rigid["error"]).split("\n")[0])
	print("  rigid max_abs_error=", rigid["max_abs_error"], " rows=", rigid["rows"])

	# Arm26 is all Thelen2003Muscle, whose fibre-length equilibrium is the
	# fragile part. Convert to the muscle models modern OpenSim actually
	# recommends and rerun the FAILING configuration unchanged.
	var modes: Array[String] = ["millard", "degroote"]
	for m: String in modes:
		var gen: Dictionary = GodotOpenSimOptimizerProbe.write_converted_model(
			work_dir.path_join("arm26.osim"),
			work_dir.path_join("arm26_%s.osim" % m), m)
		var run: Dictionary = GodotOpenSimOptimizerProbe.run_static_optimization(
			work_dir, "arm26_Setup_SO_%s.xml" % m,
			"%sResults/arm26_%s_StaticOptimization_activation.sto" % [m, m],
			work_dir.path_join(BASELINE))
		print("  equil=true  %-9s -> gen_ok=%s muscles=%s ran=%s err=%s" % [
			m, gen["ok"], gen["muscles_converted"], run["ran"],
			str(run["error"]).split("\n")[0]])
		print("      %s max_abs_error=%s rows=%s" % [
			m, run["max_abs_error"], run["rows"]])
		results_by_mode[m] = {
			"gen_ok": gen["ok"], "gen_error": gen["error"],
			"ran": run["ran"], "error": str(run["error"]).split("\n")[0],
			"max_abs_error": run["max_abs_error"], "rows": run["rows"],
		}

	print("=== real OpenSim StaticOptimization vs native baseline ===")
	print("  ran:           ", report["ran"])
	print("  error:         ", report["error"])
	print("  rows compared: ", report["rows"])
	print("  columns:       ", report["columns"])
	print("  max abs error: ", report["max_abs_error"])
	print("  worst column:  ", report["worst_column"])

	var max_err := float(report["max_abs_error"])
	var ok: bool = bool(report["ok"]) and max_err >= 0.0 \
		and max_err < TOLERANCE and int(report["rows"]) > 0

	print("  VERDICT: ", "MATCHES baseline" if ok else "DOES NOT MATCH")
	report["versions"] = versions
	report["chdir"] = cd
	report["noequil_ran"] = noequil["ran"]
	report["noequil_error"] = str(noequil["error"]).split("\n")[0]
	report["noequil_max_abs_error"] = noequil["max_abs_error"]
	report["rigid_ran"] = rigid["ran"]
	report["rigid_error"] = str(rigid["error"]).split("\n")[0]
	report["rigid_max_abs_error"] = rigid["max_abs_error"]
	report["by_mode"] = results_by_mode
	_finish(report, ok)


## Desktop runs in place. Web copies the inputs out of the pack into user://,
## because OpenSim opens paths through the Emscripten FS and cannot see
## res:// pack contents.
func _prepare_work_dir() -> String:
	if not OS.has_feature("web"):
		return ProjectSettings.globalize_path(MODEL_DIR)

	var staged := "user://so_validation"
	DirAccess.make_dir_recursive_absolute(staged)
	DirAccess.make_dir_recursive_absolute(staged.path_join("PhysiologicalResults"))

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


func _report_failure(message: String) -> void:
	push_error(message)
	_finish({"error": message, "ran": false, "rows": 0, "columns": 0,
		"max_abs_error": -1.0, "worst_column": ""}, false)


func _finish(report: Dictionary, ok: bool) -> void:
	if OS.has_feature("web"):
		var payload := {
			"ok": ok,
			"ran": report.get("ran", false),
			"error": report.get("error", ""),
			"rows": report.get("rows", 0),
			"columns": report.get("columns", 0),
			"max_abs_error": report.get("max_abs_error", -1.0),
			"worst_column": report.get("worst_column", ""),
			"versions": report.get("versions", {}),
			"chdir": report.get("chdir", {}),
			"noequil_ran": report.get("noequil_ran", false),
			"noequil_error": report.get("noequil_error", ""),
			"noequil_max_abs_error": report.get("noequil_max_abs_error", -1.0),
			"rigid_ran": report.get("rigid_ran", false),
			"rigid_error": report.get("rigid_error", ""),
			"rigid_max_abs_error": report.get("rigid_max_abs_error", -1.0),
			"by_mode": report.get("by_mode", {}),
		}
		JavaScriptBridge.eval("window.__osim_so = %s; document.title = %s;" % [
			JSON.stringify(JSON.stringify(payload)),
			JSON.stringify("SO: " + ("MATCH" if ok else "MISMATCH")),
		], true)
		return

	get_tree().quit(0 if ok else 1)
