extends Node

## Forward-dynamics validation on a FIXED integrator step, so desktop and web are
## actually comparable.
##
## Why this scene exists. With adaptive stepping the two targets choose different
## step sequences and emit rows at different instants -- Arm26 Forward wrote 291
## rows on web against 290 native. That leaves no valid instrument:
##   * comparing by row index is off by one. Measured: dropping ONE frame from a
##     trajectory and comparing it against itself positionally gives 0.0877 on
##     r_elbow_flex/speed, with zero real difference.
##   * comparing by interpolated time has a floor. Measured: halving the sample
##     density of a trajectory and comparing it against itself with time
##     alignment gives 0.00275 on the same column, again with zero real
##     difference -- and the web-vs-native figure being chased was 4.97e-4,
##     i.e. BELOW the floor.
##
## Pinning min == max integrator step removes the cause instead of trying to
## correct for it: both targets take the same steps, land on the same instants,
## and compare positionally with no interpolation. It also sharpens the question,
## because with the step sequence held fixed the two runs perform the same
## operations in the same order -- so a disagreement is arithmetic, not a
## different path through the error controller.
##
## What this does NOT establish: that the tools agree in their SHIPPED adaptive
## configuration. A fixed-step run is a different numerical solution. This tests
## the solver's arithmetic; the adaptive question is separate and open.
##
## Desktop: godot --headless --path godot_opensim res://addons/opensim_integration/tests/fixed_step_validation.tscn
##   -> writes user://fixed_step_native.json, and the produced files ARE the
##      baseline the web run compares against (stage them with stage_baseline.py).
## Web: point run/main_scene here, export, read window.__osim_fixed_step.

const TraceExport := preload("res://addons/opensim_integration/core/trace_export.gd")

const ROOT := "res://addons/opensim_integration/models/Benchmark"
const BASELINE_DIR := "Baseline_fixed"

## The step, in seconds. 1 ms is fine for Arm26's 1 s trial and Gait2354's ~1.3 s
## one: small enough that a fixed-step run is still a sane solution, large enough
## that the run does not take all day. It must be IDENTICAL on both targets --
## that is the entire point -- so it is a constant here rather than a parameter.
const FIXED_STEP := 0.001

## Only the integrating tools. Scale/IK/ID do not integrate, already land on a
## grid fixed by their input, and already compare cleanly.
const RUNS: Array[Dictionary] = [
	{"model": "Arm26", "tool": "ForwardTool",
		"work_dir": "Arm26/OutputReference/ForwardDynamics",
		"setup": "arm26_Setup_Forward.xml"},
	{"model": "Arm26", "tool": "CMCTool",
		"work_dir": "Arm26/OutputReference/ComputedMuscleControl",
		"setup": "arm26_Setup_ComputedMuscleControl.xml"},
]

const TOLERANCE := 1e-6


func _ready() -> void:
	var work_root := _stage()
	if work_root.is_empty():
		_finish({"ok": false, "error": "could not stage the corpus", "runs": []})
		return

	var rows: Array = []
	var all_ok := true

	for entry: Dictionary in RUNS:
		var work_dir := work_root.path_join(entry["work_dir"])
		var before := _list(work_dir)

		var r: Dictionary = GodotOpenSimTools.run_tool(
			work_dir, entry["setup"], "", FIXED_STEP)
		var produced := _new_or_changed(work_dir, before)

		print("%-8s %-12s %9.1f ms  pinned=%s  %d file(s)  %s" % [
			entry["model"], entry["tool"], r["elapsed_ms"], r["step_pinned"],
			produced.size(),
			"OK" if bool(r["ok"]) else "FAIL " + str(r["error"]).split("\n")[0]])

		# A request that silently did nothing must not read as a pass: without the
		# pin the outputs are not positionally comparable and the whole comparison
		# is meaningless.
		if not bool(r["step_pinned"]):
			all_ok = false
			print("      step was NOT pinned -- results are not comparable")

		var diffs: Array = []
		for item: Dictionary in produced:
			var rel: String = item["path"]
			if rel.ends_with(".osim"):
				continue
			var baseline := work_root.path_join(BASELINE_DIR) \
				.path_join(entry["work_dir"]).path_join(rel)
			if not FileAccess.file_exists(baseline):
				continue

			var mine := work_dir.path_join(rel)
			# POSITIONAL, deliberately. With both targets on the same fixed step
			# the grids coincide, so no interpolation is needed and none is wanted
			# -- interpolating would reintroduce the very floor this scene exists
			# to get below. The aligned figure is kept only as a cross-check.
			var pos: Dictionary = GodotOpenSimTools.compare_storage(mine, baseline)
			var ali: Dictionary = GodotOpenSimTools.compare_storage_aligned(mine, baseline)

			var abs_err := float(pos["max_abs_error"])
			var matched: bool = bool(pos["ok"]) and abs_err >= 0.0 \
				and abs_err < TOLERANCE and int(pos["rows"]) > 0
			if not matched:
				all_ok = false

			print("      %-48s rows=%s positional=%s aligned=%s worst=%s  %s" % [
				rel, pos["rows"], pos["max_abs_error"], ali["max_abs_error"],
				pos["worst_column"], "MATCH" if matched else "MISMATCH"])

			diffs.append({
				"path": rel, "match": matched, "rows": pos["rows"],
				"columns": pos["columns"],
				"max_abs_error": pos["max_abs_error"],
				"aligned_abs_error": ali["max_abs_error"],
				"worst_column": pos["worst_column"],
				"error": str(pos["error"]).split("\n")[0],
			})

		rows.append({
			"model": entry["model"], "tool": entry["tool"],
			# Recorded so the baseline for this run can be staged by script.
			# `produced` paths are relative to the work dir, and without it the
			# staging step cannot tell where to put them -- which is how
			# Baseline_fixed came to be a hand-made directory that vanished the
			# first time the corpus was restaged.
			"work_dir": entry["work_dir"],
			"elapsed_ms": r["elapsed_ms"], "ran": r["ran"],
			"step_pinned": r["step_pinned"],
			"error": str(r["error"]).split("\n")[0],
			"produced": produced, "diffs": diffs,
		})

	var compared := 0
	var agreed := 0
	for row: Dictionary in rows:
		for d: Dictionary in row["diffs"]:
			compared += 1
			if bool(d["match"]):
				agreed += 1

	if compared == 0:
		print("--- no baselines: run this natively first, then stage Baseline_fixed ---")
	else:
		print("--- fixed step %s s: %d/%d matched within %s ---" % [
			FIXED_STEP, agreed, compared, TOLERANCE])

	_finish({
		"ok": all_ok and (compared == 0 or agreed == compared),
		"target": "web" if OS.has_feature("web") else "native",
		"fixed_step": FIXED_STEP,
		"compared": compared, "agreed": agreed,
		"work_root": work_root,
		"runs": rows,
	})


func _stage() -> String:
	var staged := "user://fixed_step_corpus"
	_rm_rf(staged)
	DirAccess.make_dir_recursive_absolute(staged)
	if _copy_tree(ROOT, staged) <= 0:
		push_error("nothing staged from %s" % ROOT)
		return ""
	return ProjectSettings.globalize_path(staged)


func _copy_tree(src: String, dst: String) -> int:
	var dir := DirAccess.open(src)
	if dir == null:
		return -1
	var n := 0
	for name in dir.get_files():
		var clean := name.trim_suffix(".remap")
		var bytes := FileAccess.get_file_as_bytes(src.path_join(clean))
		if bytes.is_empty():
			continue
		var f := FileAccess.open(dst.path_join(clean), FileAccess.WRITE)
		if f == null:
			return -1
		f.store_buffer(bytes)
		f.close()
		n += 1
	for sub in dir.get_directories():
		var d := dst.path_join(sub)
		DirAccess.make_dir_recursive_absolute(d)
		var k := _copy_tree(src.path_join(sub), d)
		if k < 0:
			return -1
		n += k
	return n


func _rm_rf(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for name in dir.get_files():
		dir.remove(name)
	for sub in dir.get_directories():
		_rm_rf(path.path_join(sub))
	DirAccess.remove_absolute(path)


func _list(dir_path: String, prefix := "") -> Dictionary:
	var out: Dictionary = {}
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	for name in dir.get_files():
		var f := FileAccess.open(dir_path.path_join(name), FileAccess.READ)
		out[prefix + name] = f.get_length() if f != null else 0
		if f != null:
			f.close()
	for sub in dir.get_directories():
		out.merge(_list(dir_path.path_join(sub), prefix + sub + "/"))
	return out


func _new_or_changed(dir_path: String, before: Dictionary) -> Array:
	var after := _list(dir_path)
	var produced: Array = []
	for path: String in after:
		if not (path.ends_with(".sto") or path.ends_with(".mot")):
			continue
		if not before.has(path) or before[path] != after[path]:
			produced.append({"path": path, "bytes": after[path]})
	produced.sort_custom(func(a, b): return a["path"] < b["path"])
	return produced


func _finish(report: Dictionary) -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__osim_fixed_step = %s; document.title = %s;" % [
			JSON.stringify(JSON.stringify(report)),
			JSON.stringify("fixed step: %s/%s" % [
				report.get("agreed", 0), report.get("compared", 0)]),
		], true)
		# On disk as well, via the trace sink. The bit-exact ForwardTool row is
		# the anchor of the whole "the arithmetic is exact" claim, and a claim
		# whose evidence only ever existed in a devtools console is one nobody
		# can regenerate. See trace_export.gd for why the window global is not
		# enough on its own.
		TraceExport.publish_text("fixed_step_web.json", JSON.stringify(report, " "))
		return
	var f := FileAccess.open("user://fixed_step_native.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(report, " "))
		f.close()
		print("wrote ", ProjectSettings.globalize_path("user://fixed_step_native.json"))
	get_tree().quit(0 if report.get("ok", false) else 1)
