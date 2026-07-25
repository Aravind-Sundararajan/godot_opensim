extends Node

## Minimal reproduction for the browser NaN.
##
## StaticOptimization dies inside Thelen2003Muscle::computeInitialFiberEquilibrium()
## for BIClong on web but not desktop. This drives that call directly, one muscle
## at a time, and prints every input feeding it -- so the FIRST quantity that
## differs between desktop and web identifies the layer at fault, instead of
## debugging through a whole analysis pipeline.
##
## Both targets are now OpenSim 4.6 + Simbody 3.9.0, so any difference here is
## the WebAssembly build, with nothing else left to blame.
##
## Desktop: godot --headless --path godot_opensim res://addons/opensim_integration/tests/muscle_probe.tscn
## Web:     point run/main_scene here, export, read window.__osim_muscle.

const MODEL := "res://addons/opensim_integration/models/Arm26/SOValidation/arm26.osim"
const MOTION := "res://addons/opensim_integration/models/Arm26/SOValidation/arm26_InverseKinematics.mot"

## Printed with enough digits to expose a low-order-bit divergence, which is
## what a libm difference would look like.
const DIGITS := 17


## Desktop reads files in place. On web they must be copied out of the pack
## first: OpenSim opens paths through the Emscripten FS and cannot see res://
## pack contents.
func _staged(res_path: String) -> String:
	if not OS.has_feature("web"):
		return ProjectSettings.globalize_path(res_path)

	var dir := "user://muscle_probe"
	DirAccess.make_dir_recursive_absolute(dir)
	var dst := dir.path_join(res_path.get_file())
	var bytes := FileAccess.get_file_as_bytes(res_path)
	if bytes.is_empty():
		push_error("could not read %s out of the pack" % res_path)
		return ""
	var f := FileAccess.open(dst, FileAccess.WRITE)
	if f == null:
		push_error("could not stage %s to user://" % res_path)
		return ""
	f.store_buffer(bytes)
	f.close()
	return ProjectSettings.globalize_path(dst)


func _model_path() -> String:
	return _staged(MODEL)


## Compact fixed-width rendering so two builds' rows line up when diffed.
func _fmt(values) -> String:
	var parts: Array[String] = []
	for v in values:
		parts.append(String.num(v, DIGITS))
	return "[" + ", ".join(parts) + "]"


func _ready() -> void:
	var lines: Array[String] = []

	var versions: Dictionary = GodotOpenSimOptimizerProbe.get_version_info()
	lines.append("opensim=%s simbody=%s cpp=%s" % [
		versions["opensim"], versions["simbody"],
		versions.get("cpp_standard", "?")])
	# NOTE: no SIMD in this build. See the SConstruct web branch for why.

	# Layer 1: scalar libm. Thelen's curves are exp()/pow(), so a divergence
	# here would explain everything above it.
	var math: Dictionary = GodotOpenSimOptimizerProbe.probe_math()
	lines.append("--- math ---")
	for k in math:
		lines.append("%s = %s" % [k, String.num(math[k], DIGITS)])

	# Layer 2: the muscle model itself.
	var path := _model_path()
	var report: Dictionary = GodotOpenSimOptimizerProbe.probe_muscles(path)
	lines.append("--- muscles (ok=%s err=%s) ---" % [report["ok"], report["error"]])

	for entry in report.get("muscles", []):
		var m: Dictionary = entry
		lines.append("%s [%s] L=%s Lo=%s Lts=%s pen=%s" % [
			m["name"], m["type"],
			String.num(m["length"], DIGITS),
			String.num(m["optimal_fiber_length"], DIGITS),
			String.num(m["tendon_slack_length"], DIGITS),
			String.num(m["pennation_at_optimal"], DIGITS),
		])
		if m.has("fiber_length"):
			lines.append("    fib=%s ten=%s norm=%s" % [
				String.num(m["fiber_length"], DIGITS),
				String.num(m["tendon_length"], DIGITS),
				String.num(m["normalized_fiber_length"], DIGITS),
			])

	var equilibrated: bool = bool(report.get("equilibrated_all", false))
	lines.append("--- equilibrateMuscles: %s ---" % ("OK" if equilibrated else "FAILED"))
	if not equilibrated:
		lines.append(str(report.get("equilibrium_error", "")).replace("\n", " | "))

	# Layer 3: the coordinate storage + lowpass filter that StaticOptimization
	# runs before it ever touches a muscle.
	var mot := _staged(MOTION)
	var filt: Dictionary = GodotOpenSimOptimizerProbe.probe_coordinate_filter(mot, 6.0)
	lines.append("--- coordinate filter (ok=%s err=%s) ---" % [filt["ok"], filt["error"]])
	if bool(filt["ok"]):
		lines.append("rows=%s cols=%s raw_nonfinite=%s" % [
			filt["rows"], filt["columns"], filt["raw_has_nonfinite"]])
		lines.append("filtered_rows=%s filtered_nonfinite=%s" % [
			filt["filtered_rows"], filt["filtered_has_nonfinite"]])
		lines.append("raw_first      = %s" % _fmt(filt["first_row"]))
		lines.append("raw_last       = %s" % _fmt(filt["last_row"]))
		lines.append("filtered_first = %s" % _fmt(filt["filtered_first_row"]))
		lines.append("filtered_last  = %s" % _fmt(filt["filtered_last_row"]))

	# Layer 0: what the state vector actually holds after initSystem, and
	# whether a zeroed fiber_length is what kills the equilibrium solve. The
	# earlier sweeps set up the state favourably and so may have been a false
	# negative -- AnalyzeTool builds its state from a coordinates-only storage.
	# Types are spelled out deliberately: `:=` inference across an untyped loop
	# variable is a PARSE error, and headless Godot hangs silently on those
	# rather than reporting them.
	var overrides: Array[float] = [-1.0, 0.0]
	for override: float in overrides:
		var sv: Dictionary = GodotOpenSimOptimizerProbe.probe_state_variables(
			_model_path(), override)
		var tag: String = "default" if override < 0.0 else "fiber_length=0"
		lines.append("--- state (%s) stage=%s equilibrated=%s ---" % [
			tag, sv.get("stage_after_realize", "?"), sv.get("equilibrated", false)])
		if not bool(sv.get("equilibrated", false)):
			lines.append("    %s" % str(sv.get("equilibrium_error", "")).split("\n")[0])
		if override < 0.0:
			var nm = sv.get("names", [])
			var vl = sv.get("values", [])
			for i in range(nm.size()):
				lines.append("    %s = %s" % [nm[i], String.num(vl[i], DIGITS)])

	# Layer 3b: the degrees->radians conversion the sweeps bypassed.
	var conv: Dictionary = GodotOpenSimOptimizerProbe.probe_degree_conversion(
		_model_path(), mot)
	lines.append("--- degree conversion (ok=%s err=%s) ---" % [conv["ok"], conv["error"]])
	if bool(conv["ok"]):
		lines.append("labels=%s" % str(conv["labels"]))
		lines.append("in_degrees before=%s after=%s" % [
			conv["in_degrees_before"], conv["in_degrees_after"]])
		lines.append("row_before = %s" % _fmt(conv["row_before"]))
		lines.append("row_after  = %s" % _fmt(conv["row_after"]))

	# Layer 3c: the GCVSpline fit AnalyzeTool actually resamples through. This
	# is the first step in the chain that solves linear systems, i.e. the first
	# to reach the semilapack/BLIS stack the two builds do not share.
	var spl: Dictionary = GodotOpenSimOptimizerProbe.probe_spline(mot, 9)
	lines.append("--- GCVSpline (ok=%s err=%s nonfinite=%s) ---" % [
		spl["ok"], spl["error"], spl.get("has_nonfinite", false)])
	for entry in spl.get("samples", []):
		var r: Dictionary = entry
		lines.append("t=%8.4f v=%s d=%s" % [
			r["t"], _fmt(r["values"]), _fmt(r["derivs"])])

	# Layer 4: sweep the elbow across (and beyond) the range the filtered
	# coordinates reach, at a range of joint speeds. The first (angle, speed)
	# where desktop and web disagree is the bug.
	lines.append("--- elbow sweep x speed ---")
	var sweep_fails := 0
	var model_path := _model_path()

	# Angle sweep at rest, then the same angles at a range of joint speeds. The
	# speeds are deliberately large: differentiating padded, filtered data can
	# produce rates far outside anything the recorded motion contains.
	for speed in [0.0, 100.0, -100.0, 500.0, -500.0, 2000.0, -2000.0]:
		var sweep: Dictionary = GodotOpenSimOptimizerProbe.probe_equilibrium_sweep(
			model_path, "r_elbow_flex", -50.0, 140.0, 20, 0.05, speed)
		var fails := 0
		var first_fail := ""
		for entry in sweep.get("samples", []):
			var sm: Dictionary = entry
			if not bool(sm["equilibrated"]):
				fails += 1
				if first_fail.is_empty():
					first_fail = "%.1f deg: %s" % [
						sm["deg"], str(sm["error"]).split("\n")[0]]
		sweep_fails += fails
		lines.append("speed %+8.1f deg/s : %2d/%2d failed  %s" % [
			speed, fails, sweep.get("samples", []).size(), first_fail])

	var failures := 0 if equilibrated else 1
	if bool(filt.get("filtered_has_nonfinite", false)):
		failures += 1
	failures += sweep_fails

	for l in lines:
		print(l)

	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__osim_muscle = %s; document.title = %s;" % [
			JSON.stringify("\n".join(lines)),
			JSON.stringify("MUSCLE: %d fail" % failures),
		], true)
		return

	# Written to a file so the desktop run can be diffed against the web run.
	var f := FileAccess.open("user://muscle_probe_desktop.txt", FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(lines))
		f.close()
		print("wrote ", ProjectSettings.globalize_path("user://muscle_probe_desktop.txt"))

	get_tree().quit(0 if failures == 0 else 1)
