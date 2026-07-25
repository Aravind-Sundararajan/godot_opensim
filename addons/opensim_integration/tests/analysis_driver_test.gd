extends Node

## Drives an OpenSim analysis ONE FRAME AT A TIME from the frame loop, instead of
## through a blocking run().
##
## This is the answer to the thing the web sweep demonstrates: an OpenSim tool
## called through run_tool() holds the single web thread for its whole duration
## (~36 s for Arm26 CMC, ~81 s for Gait2354 CMC), and while it does, the page is
## frozen -- unresponsive to input and unreadable even from JavaScript. There is
## no worker thread to move it to. Driving AnalysisSet::step() from _process()
## keeps the frame loop alive, so progress can be shown and the run cancelled.
##
## The check is not just "it ran": the stepped result is compared against the
## SAME analysis run to completion in one go, and the two must agree exactly.
## A per-frame driver that produced slightly different numbers would be worse
## than useless.
##
## Desktop: godot --headless --path godot_opensim res://addons/opensim_integration/tests/analysis_driver_test.tscn

const MODEL_DIR := "res://addons/opensim_integration/models/Metabolics"
const MODEL := "subject01_metabolics.osim"
const STATES := "walk_subject_states.sto"

## Frames per tick. Deliberately more than one: the useful question is not "can
## it do one frame" but "can a caller spend a measured budget per tick", which is
## what an app with a frame deadline actually needs.
const FRAMES_PER_TICK := 64

var _driver: GodotOpenSimAnalysisDriver
var _reference: GodotOpenSimAnalysisDriver
var _ticks := 0
var _worst_tick_ms := 0.0
var _total_ms := 0.0
var _frames := 0
var _running := false


func _ready() -> void:
	var dir := _prepare_work_dir()
	if dir.is_empty():
		_fail("could not stage the working directory")
		return

	_driver = GodotOpenSimAnalysisDriver.new()
	var opened: Dictionary = _driver.open(dir.path_join(MODEL), dir.path_join(STATES))
	print("=== open ===")
	print("  ok=%s frames=%s duration=%.2f s coordinates=%s muscles=%s" % [
		opened["ok"], opened["frames"], opened["duration_s"],
		opened["coordinates"], opened["muscles"]])
	if not bool(opened["ok"]):
		_fail("open failed: " + str(opened["error"]))
		return

	_frames = int(opened["frames"])

	for spec in [["MuscleAnalysis", "muscles"], ["ForceReporter", "forces"]]:
		var added: Dictionary = _driver.add_analysis(spec[0], spec[1])
		print("  add %-14s -> ok=%s %s" % [spec[0], added["ok"], added["error"]])
		if not bool(added["ok"]):
			_fail("add_analysis failed for " + spec[0])
			return

	# Guard the ordering rule the C++ documents: an analysis added after begin()
	# is never wired to the model, so it must be refused rather than silently
	# report nothing.
	var begun: Dictionary = _driver.begin()
	print("=== begin === ok=%s %s" % [begun["ok"], begun["error"]])
	if not bool(begun["ok"]):
		_fail("begin failed: " + str(begun["error"]))
		return
	var late: Dictionary = _driver.add_analysis("Kinematics", "too_late")
	print("  add after begin() correctly refused: ", not bool(late["ok"]),
		"  (", late["error"], ")")
	if bool(late["ok"]):
		_fail("add_analysis after begin() should have been refused")
		return

	_running = true
	print("=== stepping %d frames, %d per tick ===" % [_frames, FRAMES_PER_TICK])


func _process(_delta: float) -> void:
	if not _running:
		return

	var t0 := Time.get_ticks_usec()
	var s: Dictionary = _driver.step(FRAMES_PER_TICK)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	_ticks += 1
	_total_ms += ms
	_worst_tick_ms = maxf(_worst_tick_ms, ms)

	if not bool(s["ok"]):
		_fail("step failed: " + str(s["error"]))
		return

	if bool(s["done"]):
		_running = false
		_finish_run()


func _finish_run() -> void:
	var ended: Dictionary = _driver.end()
	print("=== end === ok=%s %s" % [ended["ok"], ended["error"]])
	print("  %d ticks, %d frames, %.1f ms total, worst tick %.1f ms" % [
		_ticks, _driver.get_frame() + 1, _total_ms, _worst_tick_ms])
	print("  final time %.3f s   done=%s" % [_driver.get_time(), _driver.is_done()])

	# Read a result straight out of memory -- no file was written.
	var labels: Dictionary = _driver.get_result_labels("muscles", "FiberLength")
	print("=== in-memory results ===")
	print("  FiberLength: rows=%s columns=%s" % [
		labels["rows"], PackedStringArray(labels["labels"]).size()])
	if not bool(labels["ok"]):
		_fail("get_result_labels failed: " + str(labels["error"]))
		return

	var names := PackedStringArray(labels["labels"])
	# Label 0 is "time", which Storage keeps separately from the data columns --
	# asking for it by name does not resolve to a data column. The first real
	# muscle is index 1.
	if names.size() < 2:
		_fail("no data columns beyond time")
		return
	var first := names[1]
	var col: Dictionary = _driver.get_result_column("muscles", "FiberLength", first)
	var vals := PackedFloat64Array(col["values"])
	print("  column '%s': %d samples, first=%.6f last=%.6f" % [
		first, vals.size(), vals[0] if vals.size() > 0 else NAN,
		vals[-1] if vals.size() > 0 else NAN])

	# The real test: run the SAME analysis all at once and require identical
	# numbers. Stepping must not change the result, only when it is computed.
	print("=== stepped vs single-shot (must be identical) ===")
	var dir := _prepare_work_dir()
	_reference = GodotOpenSimAnalysisDriver.new()
	var ref_open: Dictionary = _reference.open(dir.path_join(MODEL), dir.path_join(STATES))
	if not bool(ref_open["ok"]):
		_fail("reference open failed")
		return
	_reference.add_analysis("MuscleAnalysis", "muscles")
	_reference.begin()
	# One call, every remaining frame at once -- the blocking shape.
	_reference.step(_frames)
	_reference.end()

	var ref_col: Dictionary = _reference.get_result_column(
		"muscles", "FiberLength", first)
	var ref_vals := PackedFloat64Array(ref_col["values"])

	var ok := vals.size() == ref_vals.size() and vals.size() > 0
	var worst := 0.0
	if ok:
		for i in vals.size():
			worst = maxf(worst, absf(vals[i] - ref_vals[i]))
	print("  samples stepped=%d single-shot=%d  max_abs_diff=%s" % [
		vals.size(), ref_vals.size(), worst])

	var pass_all: bool = ok and worst == 0.0 and bool(ended["ok"])
	print("  VERDICT: ", "IDENTICAL" if pass_all else "DIVERGED")

	var payload := {
		"ok": pass_all, "ticks": _ticks, "frames": _frames,
		"worst_tick_ms": _worst_tick_ms, "total_ms": _total_ms,
		"ms_per_frame": _total_ms / maxf(1.0, float(_frames)),
		"frames_per_tick": FRAMES_PER_TICK,
		"samples": vals.size(), "max_abs_diff": worst,
	}

	# Release web builds swallow stdout, so publish to the page instead. This is
	# also the only way to observe that the frame loop stayed alive: if the page
	# can answer a JS eval mid-run, it was never blocked.
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__osim_driver = %s; document.title = %s;" % [
			JSON.stringify(JSON.stringify(payload)),
			JSON.stringify("driver: " + ("IDENTICAL" if pass_all else "DIVERGED")),
		], true)
		return

	var f := FileAccess.open("user://analysis_driver_test.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(payload, " "))
		f.close()
	get_tree().quit(0 if pass_all else 1)


## Desktop reads the model in place. Web must copy it out of the pack into
## user:// first: OpenSim opens paths through the Emscripten filesystem and
## cannot see res:// pack contents, so handing it a globalized res:// path fails
## with "Cannot open file".
func _prepare_work_dir() -> String:
	if not OS.has_feature("web"):
		return ProjectSettings.globalize_path(MODEL_DIR)

	var staged := "user://analysis_driver"
	DirAccess.make_dir_recursive_absolute(staged)
	for name in [MODEL, STATES]:
		var target := staged.path_join(name)
		# Both calls re-stage; skip the copy if it is already there, since the
		# reference run asks for the same directory a second time.
		if FileAccess.file_exists(target):
			continue
		var bytes := FileAccess.get_file_as_bytes(MODEL_DIR.path_join(name))
		if bytes.is_empty():
			push_error("could not read %s out of the pack" % name)
			return ""
		var out := FileAccess.open(target, FileAccess.WRITE)
		if out == null:
			push_error("could not write %s to user://" % name)
			return ""
		out.store_buffer(bytes)
		out.close()

	return ProjectSettings.globalize_path(staged)


func _fail(message: String) -> void:
	push_error(message)
	print("  FAILED: ", message)
	_running = false
	get_tree().quit(1)
