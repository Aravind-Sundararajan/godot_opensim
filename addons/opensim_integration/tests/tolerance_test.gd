extends Node

## Does the web-vs-native disagreement come from SOLVER TOLERANCE?
##
## The evidence so far says the arithmetic is fine: with the integrator pinned to a
## fixed step, ForwardTool reproduces native bit-exactly (0.0 on every column of
## every file, 1001 rows). Disagreement shows up only in tools that run an
## iterative solver -- IK's assembly solve, CMC's per-step optimization -- and it
## lands on weakly-observable DOFs (lumbar_rotation, mtp_angle_r). The hypothesis
## is that those solvers stop at a tolerance, their objective is nearly flat along
## poorly-constrained directions, and two builds settle at different points inside
## the same tolerance ball.
##
## That is testable WITHOUT a browser, which is the point of this scene. Run the
## SAME IK problem natively at several accuracies and diff the results against each
## other. If tightening the tolerance moves the answer in the same DOFs, by the
## same order of magnitude as the web-vs-native gap, then the gap is tolerance
## slack rather than a port defect -- and if tightening does NOT move it, the
## hypothesis is wrong and something else is going on.
##
## The variant setups are GENERATED here by rewriting one number in the shipped
## XML, so the arms of the experiment cannot differ in any other way.
##
## Desktop: godot --headless --path godot_opensim res://addons/opensim_integration/tests/tolerance_test.tscn

const ROOT := "res://addons/opensim_integration/models/Benchmark"
const WORK := "Gait2354_Simbody"
## IK needs the scaled model, which ScaleTool writes -- so the chain has to run in
## order even for a single-tool experiment.
const SCALE_SETUP := "subject01_Setup_Scale.xml"
const IK_SETUP := "subject01_Setup_IK.xml"

## What subject01_Setup_IK.xml ships, and therefore the setting every web-vs-native
## number so far was measured at.
const SHIPPED_ACCURACY := 1e-5
## Spanning either side of the shipped value is enough to see a trend if there is
## one -- and to show whether the sequence is converging.
const ACCURACIES: Array[float] = [1e-3, 1e-5, 1e-7, 1e-9, 1e-11]

## Columns the web comparison flagged, so the trend can be read on the SAME
## quantity rather than on whatever happens to be worst in this run.
const WATCH := "lumbar_rotation"


func _ready() -> void:
	var work_root := _stage()
	if work_root.is_empty():
		_finish({"ok": false, "error": "staging failed"})
		return
	var work_dir := work_root.path_join(WORK)

	# ScaleTool first: IK's model_file is its output.
	var scale: Dictionary = GodotOpenSimTools.run_tool(work_dir, SCALE_SETUP)
	print("ScaleTool: ran=%s %.1f ms %s" % [
		scale["ran"], scale["elapsed_ms"], str(scale["error"]).split("\n")[0]])
	if not bool(scale["ok"]):
		_finish({"ok": false, "error": "ScaleTool failed: " + str(scale["error"])})
		return

	var template := FileAccess.get_file_as_string(work_dir.path_join(IK_SETUP))
	if template.is_empty():
		_finish({"ok": false, "error": "could not read " + IK_SETUP})
		return

	var produced: Array[String] = []
	var rows: Array = []

	print("=== IK at %d accuracies ===" % ACCURACIES.size())
	for acc: float in ACCURACIES:
		var tag := "acc_%s" % String.num_scientific(acc).replace("+", "").replace("-", "m").replace(".", "")
		var out_name := "ik_%s.mot" % tag
		var setup_name := "ik_%s.xml" % tag

		# One number changed, plus a distinct output name so the runs do not
		# overwrite each other.
		var body := _set_tag(template, "accuracy", String.num(acc, 14))
		body = _set_tag(body, "output_motion_file", out_name)
		var f := FileAccess.open(work_dir.path_join(setup_name), FileAccess.WRITE)
		if f == null:
			_finish({"ok": false, "error": "could not write " + setup_name})
			return
		f.store_string(body)
		f.close()

		var r: Dictionary = GodotOpenSimTools.run_tool(work_dir, setup_name)
		var wrote := FileAccess.file_exists(work_dir.path_join(out_name))
		print("  accuracy=%-10s %8.1f ms  wrote=%s  %s" % [
			acc, r["elapsed_ms"], wrote,
			"OK" if bool(r["ok"]) else "FAIL " + str(r["error"]).split("\n")[0]])
		if wrote:
			produced.append(out_name)
			rows.append({"accuracy": acc, "file": out_name,
				"elapsed_ms": r["elapsed_ms"]})

	if produced.size() < 2:
		_finish({"ok": false, "error": "need at least two successful runs"})
		return

	# Each tighter run against the SHIPPED tolerance, because that is the setting
	# the web comparison ran at -- so this is the number directly comparable to the
	# 0.111 deg web-vs-native gap. Selected by accuracy VALUE, not by
	# reconstructing the filename: the tag encoding is lossy and a near-miss
	# silently picks the loosest run as reference, which makes the whole table read
	# as "tolerance barely matters".
	var reference := ""
	for row: Dictionary in rows:
		if is_equal_approx(float(row["accuracy"]), SHIPPED_ACCURACY):
			reference = work_dir.path_join(row["file"])
			break
	if reference.is_empty():
		push_warning("shipped accuracy not among the runs; using the first")
		reference = work_dir.path_join(produced[0])

	print("=== how far does the answer move with tolerance? ===")
	print("    (reference = %s)" % reference.get_file())
	var pairs: Array = []
	for row: Dictionary in rows:
		var path := work_dir.path_join(row["file"])
		if path == reference:
			continue
		var d: Dictionary = GodotOpenSimTools.compare_storage_aligned(path, reference)
		print("  accuracy=%-10s max_abs=%-22s worst=%s" % [
			row["accuracy"], d["max_abs_error"], d["worst_column"]])
		pairs.append({
			"accuracy": row["accuracy"],
			"max_abs_error": d["max_abs_error"],
			"worst_column": d["worst_column"],
			"rows": d["rows"],
			"error": str(d["error"]).split("\n")[0],
		})

	# Consecutive pairs too: if the answer is converging, successive tightenings
	# should move it less and less. A flat sequence would mean the tolerance is not
	# what is limiting the result.
	print("=== consecutive tightenings ===")
	for i in range(rows.size() - 1):
		var a := work_dir.path_join(rows[i]["file"])
		var b := work_dir.path_join(rows[i + 1]["file"])
		var d: Dictionary = GodotOpenSimTools.compare_storage_aligned(a, b)
		print("  %-10s -> %-10s max_abs=%-22s worst=%s" % [
			rows[i]["accuracy"], rows[i + 1]["accuracy"],
			d["max_abs_error"], d["worst_column"]])

	print("=== interpretation ===")
	print("  The web-vs-native gap on this run was 0.111 deg (worst: %s)." % WATCH)
	print("  If the numbers above are that order, the gap is tolerance slack.")

	_finish({"ok": true, "reference": reference.get_file(),
		"runs": rows, "vs_reference": pairs})


func _set_tag(xml: String, tag: String, value: String) -> String:
	# Deliberately a literal element rewrite rather than an XML round-trip:
	# re-serialising through OpenSim would also rewrite formatting and defaults,
	# and then the arms would differ by more than the one number under test.
	var re := RegEx.create_from_string("<%s>[^<]*</%s>" % [tag, tag])
	var replaced := re.sub(xml, "<%s>%s</%s>" % [tag, value, tag], true)
	if replaced == xml:
		push_warning("tag not found, setup unchanged: " + tag)
	return replaced


func _stage() -> String:
	var staged := "user://tolerance_corpus"
	_rm_rf(staged)
	DirAccess.make_dir_recursive_absolute(staged)
	if _copy_tree(ROOT, staged) <= 0:
		push_error("nothing staged")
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


func _finish(report: Dictionary) -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__osim_tolerance = %s;" % JSON.stringify(
			JSON.stringify(report)), true)
		return
	var f := FileAccess.open("user://tolerance_test.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(report, " "))
		f.close()
	get_tree().quit(0 if report.get("ok", false) else 1)
