extends Node

## Runs every canonical Scale/IK/ID/Analyze setup shipped with OpenSim 4.6 and
## records what each produced, so the same sweep can be run natively and in the
## browser and the two compared.
##
## The run list is data (`Benchmark/manifest.json`, emitted by the staging
## script) rather than hand-maintained here.
##
## Outputs are DISCOVERED, not predicted: the setup XMLs are inconsistent about
## where they write (ScaleTool has two output_model_file elements and either may
## be "Unassigned"; Rajagopal's IK setups already embed their results_directory
## in output_motion_file). Listing the work dir before and after the run finds
## whatever was actually written, whatever the setup says.
##
## Desktop: godot --headless --path godot_opensim res://addons/opensim_integration/tests/benchmark_sweep.tscn
##   -> writes user://benchmark_native/<run>/... plus a JSON summary
## Web: point run/main_scene here, export with the WebBench preset, read
##   window.__osim_sweep.

const TraceExport := preload("res://addons/opensim_integration/core/trace_export.gd")

const ROOT := "res://addons/opensim_integration/models/Benchmark"
const MANIFEST := ROOT + "/manifest.json"

## Result files worth diffing. Everything else a tool drops (logs, .xml control
## dumps) is noise for a numerical comparison.
##
## .osim counts because some stages produce a MODEL rather than a trajectory --
## ScaleTool writes the scaled subject model, and IMUPlacer writes the
## calibrated one. Judging those by .sto output alone reports a successful run
## as a failure.
const DATA_SUFFIXES: Array[String] = [".sto", ".mot", ".osim"]

## Native baselines, mirroring each run's produced path:
##   Baseline/<work_dir>/<the path the run wrote>
## staged by `python scripts/stage_baseline.py` from a completed native sweep.
##
## This is what turns the sweep from "the browser ran the tool" into "the browser
## computed the same answer", which is the claim that actually matters. Keyed on
## the produced path rather than a manifest field, so coverage is simply whatever
## baselines exist -- add more files and more columns get validated, with no code
## change here.
##
## It lives INSIDE the corpus root so `_prepare_corpus` copies it to user://
## along with everything else. That is not incidental: on web `compare_storage`
## opens paths through the Emscripten FS, which cannot see the res:// pack, so the
## baseline has to be a real file next to the run.
const BASELINE_DIR := "Baseline"

## Agreement to the precision OpenSim's .sto files actually carry (8 decimals).
const TOLERANCE := 1e-6

## Traces to ship off the target as FILES, on top of the scalar diff.
##
## Keyed "<work_dir>/<produced path>" -> flat output name. The diff columns
## answer "do the two targets agree"; a figure has to SHOW it, which needs the
## columns themselves from both sides. Only the handful that get plotted are
## listed: every entry here is base64 through JavaScriptBridge on web, and the
## full produced set is tens of megabytes of files nobody draws.
##
## Both a joint ANGLE (IK) and a joint MOMENT (ID) are here on purpose. They
## fail differently -- IK is a per-frame assembly solve, ID a direct evaluation
## on a fixed grid -- so agreeing on one is not evidence about the other.
const TRACE_EXPORTS := {
	"Gait2354_Simbody/subject01_walk1_ik.mot": "gait2354_ik.mot",
	"Gait2354_Simbody/ResultsInverseDynamics/inverse_dynamics.sto": "gait2354_id.sto",
	"Arm26/OutputReference/ForwardDynamics/NonphysiologicalResults/arm26_states.sto": "arm26_forward_states.sto",
}

## Timing repeats. 5 is enough for a stable median without turning the sweep into
## an overnight job; set to 1 to restore single-shot behaviour.
const REPEATS := 5
## Runs slower than this are measured ONCE. Above a second or so the fixed
## overheads that make short runs noisy are already negligible, and repeating a
## 24 s CMC five times on web costs ten minutes to sharpen a number that was not
## blunt. This is why the corpus stays runnable in a browser tab at all.
const REPEAT_MS_CEILING := 1000.0


func _ready() -> void:
	var manifest: Array = _load_manifest()
	if manifest.is_empty():
		_finish({"error": "manifest missing or empty", "runs": []})
		return

	var work_root := _prepare_corpus(manifest)
	if work_root.is_empty():
		_finish({"error": "could not stage the corpus", "runs": []})
		return

	print("corpus: %s  (%d runs)" % [work_root, manifest.size()])

	var runs: Array = []
	var failures := 0
	var skipped := 0
	for entry: Dictionary in manifest:
		# Yield a frame between runs. Each run() is a blocking call, and on web
		# there is one thread, so a 47-entry sweep with no yields is one
		# uninterrupted multi-minute block: the browser marks the page
		# unresponsive and may kill the tab, taking every result with it. Nothing
		# can even read window.__osim_sweep while the loop holds the thread.
		# One frame between entries costs nothing measurable next to a 24 s CMC
		# and it is what makes the incremental publish observable rather than
		# theoretical. It does NOT make an individual run interruptible -- that
		# needs the stepped Analysis driver, which is a separate piece of work.
		await get_tree().process_frame
		# Some canonical setups omit model_file because they are GUI-only; stock
		# OpenSim CLIs fail on them too. Running one crashes the process rather
		# than throwing cleanly, so they are skipped by the manifest.
		var skip: String = entry.get("skip", "")
		if not skip.is_empty():
			skipped += 1
			print("%-18s %-22s  SKIP  %s" % [entry["model"], entry["tool"], skip])
			runs.append({
				"model": entry["model"], "tool": entry["tool"],
				# Carried through so downstream reporting can separate the setups
				# OpenSim ships from the ones we wrote, without inferring it from
				# the model name.
				"authored": bool(entry.get("authored", false)),
				"setup": entry["setup"], "skipped": skip,
			})
			continue

		var work_dir := work_root.path_join(entry["work_dir"])

		# Pre-flight the chained dependencies. `requires` lists inputs that an
		# EARLIER stage of this model is supposed to have written; the manifest
		# can only record that one is expected, not that it arrived. Rajagopal's
		# ScaleTool throws on its own shipped setup, so the IK stage after it
		# looks for a scaled model that was never produced -- and OpenSim answers
		# a missing model_file with SIGSEGV, not an exception, killing the sweep
		# where it stands. Checking first turns that into one clean skip.
		var missing := _missing_requirements(work_dir, entry.get("requires", []))
		if not missing.is_empty():
			var why := "upstream stage did not produce " + ", ".join(missing)
			skipped += 1
			print("%-18s %-22s  SKIP  %s" % [entry["model"], entry["tool"], why])
			runs.append({
				"model": entry["model"], "tool": entry["tool"],
				# Carried through so downstream reporting can separate the setups
				# OpenSim ships from the ones we wrote, without inferring it from
				# the model name.
				"authored": bool(entry.get("authored", false)),
				"setup": entry["setup"], "skipped": why,
			})
			_write_partial(runs, work_root)
			continue

		var before := _list_files(work_dir)

		# model_file is empty for almost everything -- only the OpenSense tools
		# need it, since their setups omit the model by design.
		var result: Dictionary = GodotOpenSimTools.run_tool(
			work_dir, entry["setup"], entry.get("model_file", ""))
		var produced := _new_or_changed(work_dir, before)

		# REPEAT for timing. A single measurement is not a measurement: the same
		# Arm26 IK entry came out at 17.5, 62.9 and 40.9 ms across runs of this
		# sweep, which was enough to make its web/native ratio read as 0.65x --
		# i.e. "the browser is faster", from noise alone. Any published ratio needs
		# a median over repeats.
		#
		# Repeats are timing-only: the first run above is the one whose OUTPUT is
		# validated, and re-running rewrites the same files with the same content,
		# so `produced` and the diffs are unaffected. Cheap runs get more repeats
		# than expensive ones, because a 24 s CMC is both the least noisy (fixed
		# overhead is a rounding error at that scale) and the least affordable.
		var samples: Array[float] = [float(result["elapsed_ms"])]
		if bool(result["ok"]) and REPEATS > 1:
			var budget: int = REPEATS if float(result["elapsed_ms"]) < REPEAT_MS_CEILING else 1
			for _i in range(budget - 1):
				await get_tree().process_frame
				var again: Dictionary = GodotOpenSimTools.run_tool(
					work_dir, entry["setup"], entry.get("model_file", ""))
				if bool(again["ok"]):
					samples.append(float(again["elapsed_ms"]))

		var ok: bool = bool(result["ok"]) and not produced.is_empty()
		if not ok:
			failures += 1

		# The validation column: diff whatever this run produced against the
		# native baseline, right here rather than by exporting files afterwards.
		# On web the outputs live in IDBFS with no path a shell can reach, so
		# doing the comparison in-process is both the simplest route and the only
		# one that does not involve shipping megabytes back out through JS.
		var diffs := _diff_against_baseline(work_root, entry["work_dir"], produced)

		# After the diff and after every timed run, so nothing here can land in
		# a published number.
		var traced := _export_traces(work_root, entry["work_dir"], produced)

		var row := {
			"model": entry["model"],
			"tool": entry["tool"],
			"setup": entry["setup"],
			"work_dir": entry["work_dir"],
			"ran": result["ran"],
			# elapsed_ms stays the FIRST run, so it keeps meaning what it always
			# meant and old reports stay comparable. median_ms is the one to quote.
			"elapsed_ms": result["elapsed_ms"],
			"median_ms": _median(samples),
			"min_ms": samples.min(),
			"max_ms": samples.max(),
			"samples": samples.size(),
			"error": str(result["error"]).split("\n")[0],
			"produced": produced,
			"diffs": diffs,
			# Names, not contents: the report stays small and readable, and the
			# figure script joins on these to find the pair of files to overlay.
			"traces": traced,
		}
		runs.append(row)

		for d: Dictionary in diffs:
			print("        vs baseline %-46s aligned_abs=%-14s (positional=%-14s rows=%s)  %s" % [
				d["path"], d["max_abs_error"], d["positional_abs_error"], d["rows"],
				"MATCH" if d["match"] else "MISMATCH " + str(d["error"])])

		print("%-18s %-22s %8.1f ms  (n=%d, %.1f-%.1f)  %2d file(s)  %s" % [
			entry["model"], entry["tool"], row["median_ms"],
			row["samples"], row["min_ms"], row["max_ms"],
			produced.size(), "OK" if ok else ("FAIL " + row["error"]),
		])

		# Flush after every run. A tool that fails hard can take the whole
		# process down with it -- OpenSim does not always throw where it could
		# -- and losing the entire sweep to the last entry is not acceptable.
		# (On web that same crash kills the tab, which is a real argument for
		# driving analyses incrementally rather than through blocking run().)
		_write_partial(runs, work_root)

	# Roll up the validation column. Reported separately from run failures: a
	# tool that runs and produces a WRONG answer is a different and worse result
	# than one that refuses to run, and collapsing the two would hide it.
	var compared := 0
	var agreed := 0
	var worst_err := 0.0
	var worst_where := ""
	for r: Dictionary in runs:
		for d: Dictionary in r.get("diffs", []):
			compared += 1
			if bool(d["match"]):
				agreed += 1
			# Only real errors, not the -1.0 "could not compare" sentinel, and
			# only from comparisons that actually ran -- otherwise the worst-case
			# report names whichever file failed to load.
			var e := float(d["max_abs_error"])
			if e > worst_err and str(d["error"]).is_empty():
				worst_err = e
				worst_where = "%s/%s %s" % [r["model"], r["tool"], d["path"]]

	print("--- %d failed, %d skipped, %d ran of %d ---" % [
		failures, skipped, manifest.size() - skipped, manifest.size()])
	if compared > 0:
		print("--- validation: %d/%d matched the native baseline within %s ---" % [
			agreed, compared, TOLERANCE])
		if agreed < compared and not worst_where.is_empty():
			print("    worst disagreement: %s  max_abs_error=%s" % [
				worst_where, worst_err])
	else:
		print("--- validation: no baselines found; run scripts/stage_baseline.py ---")

	_finish({
		"target": "web" if OS.has_feature("web") else "native",
		"work_root": work_root,
		"failures": failures,
		"skipped": skipped,
		"compared": compared,
		"agreed": agreed,
		"worst_abs_error": worst_err,
		"worst_where": worst_where,
		"runs": runs,
	})


func _load_manifest() -> Array:
	var text := FileAccess.get_file_as_string(MANIFEST)
	if text.is_empty():
		push_error("manifest not readable: %s" % MANIFEST)
		return []
	var parsed: Variant = JSON.parse_string(text)
	return parsed if parsed is Array else []


## Every run needs its inputs as loose files with their relative layout intact,
## because setups resolve model/marker/coordinate paths relative to their own
## directory. Copying into user:// also keeps the pristine res:// copy clean
## across repeated sweeps, and is mandatory on web where OpenSim cannot read
## inside the .pck at all.
##
## The staged tree is DELETED first. Leaving the previous sweep's outputs in
## place breaks the sweep two ways: a deterministic tool rewrites its output
## byte-for-byte, so `_new_or_changed` sees no size change and reports a
## successful run as a failure; and, worse, a stale output can satisfy a later
## stage's input, so IMU IK can "pass" reading a calibrated model that this
## sweep never produced. Starting empty makes the pipeline ordering something
## the sweep actually verifies rather than assumes.
##
## The WHOLE tree is copied, recursively -- not just the manifest's work_dirs.
## Staging per-work_dir and non-recursively drops any input that does not sit
## directly beside its setup, and the corpus is full of those: Leg6Dof9Musc's
## external loads reach UP to "..\leg69_stance_grf.mot" in the parent Stance
## directory, and its CMC model_file reaches DOWN into "RRA/". Both were silently
## absent, so RRA and CMC failed for want of a file the staging script had
## already placed correctly. The staging script narrows the corpus to exactly the
## files these setups reference, so copying all of it is both correct and cheap:
## there is nothing extra left to exclude.
func _prepare_corpus(_manifest: Array) -> String:
	var staged := "user://benchmark_corpus"
	_rm_rf(staged)
	DirAccess.make_dir_recursive_absolute(staged)

	var copied := _copy_tree(ROOT, staged)
	if copied <= 0:
		push_error("no files staged from %s" % ROOT)
		return ""
	print("staged %d file(s)" % copied)

	return ProjectSettings.globalize_path(staged)


## Text data files whose line endings are normalised on the way in. Binary
## geometry (.vtp, .stl) is copied byte for byte.
const TEXT_SUFFIXES: Array[String] = [".sto", ".mot", ".trc", ".xml", ".osim"]


## CRLF -> LF for text inputs.
##
## Not cosmetic. OpenSim reads an .sto's `DataType=` header TWICE with two
## different parsers, and only one of them trims:
##
##   createSTOFileAdapterForReading()  compares `value == "Quaternion"` raw
##   DelimFileAdapter::extendRead()    calls IO::TrimWhitespace() first
##
## Given a CRLF file, std::getline leaves a trailing \r, so the first parser
## fails to match, falls back to the `double` adapter, and the second parser --
## which does trim -- then throws
## `DataTypeMismatch: expected = double received = Quaternion`.
##
## It never shows up on desktop Windows because ifstream opens in TEXT mode
## there and translates CRLF to LF before getline ever sees it. Emscripten uses
## POSIX semantics and does not, so the \r survives and OpenSense dies on files
## that work natively. A Linux or macOS user reading the same CRLF file would
## hit it too; this is an upstream portability bug, not a wasm one.
##
## Normalising here rather than patching OpenSim is deliberate: the whole claim
## of this project is that the solver is OpenSim's own unmodified code, and a
## local fork of it -- however small -- would have to be disclosed everywhere
## that claim is made. Line endings are not data; every value in the file is
## unchanged.
## A SECOND normalisation of the same family applies to the XML setups:
## Windows path separators. OpenSim's own shipped example data contains
##
##     <datafile> ..\leg69_stance_grf.mot </datafile>
##
## and on POSIX a backslash is not a separator -- it is an ordinary character in
## the filename -- so the file is simply not found. Measured: Leg6Dof9Musc RRA
## and CMC died with `failed to open ..\leg69_stance_grf.mot`. Forward slashes
## work on both platforms, so rewriting them is safe in the direction we need.
## Backslash has no other meaning in XML (it is not an escape character there),
## and no OpenSim property uses one for anything but a path.
##
## Like the CRLF case, this would break a Linux or macOS user identically. It is
## OpenSim's data that is non-portable, not WebAssembly.
const PATH_SUFFIXES: Array[String] = [".xml", ".osim"]


func _normalise_text_input(name: String, bytes: PackedByteArray) -> PackedByteArray:
	var lower := name.to_lower()
	var is_text := false
	for suffix: String in TEXT_SUFFIXES:
		if lower.ends_with(suffix):
			is_text = true
	if not is_text:
		return bytes

	var wants_paths := false
	for suffix: String in PATH_SUFFIXES:
		if lower.ends_with(suffix):
			wants_paths = true

	var out := PackedByteArray()
	out.resize(bytes.size())
	var n := 0
	for i in bytes.size():
		var b := bytes[i]
		# Drop \r only where it precedes \n, so a lone \r inside a value -- if
		# one ever appears -- is left alone rather than silently deleted.
		if b == 13 and i + 1 < bytes.size() and bytes[i + 1] == 10:
			continue
		if wants_paths and b == 92:              # 92 == '\'
			b = 47                               # 47 == '/'
		out[n] = b
		n += 1
	out.resize(n)
	return out


## Recursive res:// -> user:// copy. Returns files written, or -1 on failure.
## Reads through FileAccess rather than DirAccess.copy() because on web the
## source lives inside the .pck, which OpenSim cannot see at all -- the bytes
## have to be pulled out and written as real files.
func _copy_tree(src: String, dst: String) -> int:
	var dir := DirAccess.open(src)
	if dir == null:
		push_error("cannot open %s" % src)
		return -1

	var count := 0
	for name in dir.get_files():
		# Godot appends .remap to imported resources in an export; the actual
		# bytes are still reachable through the original path.
		var clean := name.trim_suffix(".remap")
		var bytes := FileAccess.get_file_as_bytes(src.path_join(clean))
		if bytes.is_empty():
			continue
		bytes = _normalise_text_input(clean, bytes)
		var f := FileAccess.open(dst.path_join(clean), FileAccess.WRITE)
		if f == null:
			push_error("could not write %s" % dst.path_join(clean))
			return -1
		f.store_buffer(bytes)
		f.close()
		count += 1

	for sub in dir.get_directories():
		var sub_dst := dst.path_join(sub)
		DirAccess.make_dir_recursive_absolute(sub_dst)
		var n := _copy_tree(src.path_join(sub), sub_dst)
		if n < 0:
			return -1
		count += n

	return count


## Diffs each produced file against its native baseline, where one exists.
##
## Only files with a baseline are compared, so the absence of a baseline is
## silence rather than a failure -- that is what lets the baseline set be widened
## later without touching this scene. `.osim` outputs are skipped: Storage cannot
## open a model, and ScaleTool's headline output IS a model.
func _diff_against_baseline(work_root: String, work_dir: String,
		produced: Array) -> Array:
	var out: Array = []
	for item: Dictionary in produced:
		var rel: String = item["path"]
		if rel.ends_with(".osim"):
			continue

		var baseline := work_root.path_join(BASELINE_DIR).path_join(work_dir) \
			.path_join(rel)
		if not FileAccess.file_exists(baseline):
			continue

		var produced_path := work_root.path_join(work_dir).path_join(rel)

		# Time-aligned, label-matched comparison -- ALWAYS, not just for the
		# adaptive-step tools. Positional comparison happens to be right when both
		# files share a sample grid, and is silently wrong when they do not; there
		# is no reason to gamble on knowing which case a given tool is in. Where
		# the grids do match, aligning by time is a no-op and the two agree.
		var d: Dictionary = GodotOpenSimTools.compare_storage_aligned(
			produced_path, baseline)
		# Positional result kept alongside, because a large gap between the two IS
		# the diagnostic: it means the grids diverged, which is itself a finding
		# about the integrator rather than about the answer.
		var positional: Dictionary = GodotOpenSimTools.compare_storage(
			produced_path, baseline)

		var abs_err := float(d["max_abs_error"])
		# ok=false means unreadable or empty, which is a failure and not a
		# zero-error match -- guard on it before trusting abs_err.
		var matched: bool = bool(d["ok"]) and abs_err >= 0.0 \
			and abs_err < TOLERANCE and int(d["rows"]) > 0

		out.append({
			"path": rel,
			"match": matched,
			"rows": d["rows"],
			"columns": d["columns"],
			"max_abs_error": d["max_abs_error"],
			"max_rel_error": d["max_rel_error"],
			"worst_column": d["worst_column"],
			# RMS and its normalisation by the reference column's own range.
			# compare_storage_aligned has always computed these; the report just
			# never carried them, which left max_abs as the only statistic
			# available downstream. On an acceleration column that is close to
			# useless on its own -- a small phase shift produces an enormous
			# absolute difference -- so a normalised figure is what makes those
			# rows interpretable rather than merely alarming.
			"rms_error": d["rms_error"],
			"worst_rms_pct": d["worst_rms_pct"],
			"worst_rms_column": d["worst_rms_column"],
			"t_start": d["t_start"],
			"t_end": d["t_end"],
			"skipped_columns": d["skipped_columns"],
			"error": str(d["error"]).split("\n")[0],
			# Positional result for contrast; see the note above.
			"positional_abs_error": positional["max_abs_error"],
			"positional_rows": positional["rows"],
		})
	return out


## Ships the traces this run produced that TRACE_EXPORTS names, and returns the
## flat names that made it out.
##
## Silence for a run that produced nothing on the list is the normal case -- the
## list is three entries against a 47-entry sweep -- so a miss is not reported.
## A named trace that FAILS to transfer is reported by OsimTraceExport itself,
## because that one is a real loss.
func _export_traces(work_root: String, work_dir: String, produced: Array) -> Array:
	var out: Array = []
	for item: Dictionary in produced:
		var key: String = work_dir + "/" + str(item["path"])
		if not TRACE_EXPORTS.has(key):
			continue
		var label: String = TRACE_EXPORTS[key]
		var src := work_root.path_join(work_dir).path_join(str(item["path"]))
		if TraceExport.publish(label, src):
			out.append(label)
	return out


## Median of a sample list. Median rather than mean because the noise here is
## one-sided: a run can be delayed by scheduling or a cold cache, never sped up
## below its true cost, so outliers are always high and a mean would inherit them.
func _median(values: Array[float]) -> float:
	if values.is_empty():
		return 0.0
	var sorted := values.duplicate()
	sorted.sort()
	var n := sorted.size()
	if n % 2 == 1:
		return sorted[n / 2]
	return 0.5 * (sorted[n / 2 - 1] + sorted[n / 2])


## Which of `tokens` are not on disk relative to work_dir. Tokens come straight
## from the setup XML, so they may reach upward ("../Scale/subject_scaled.osim");
## path_join plus a FileAccess existence check handles that without needing to
## normalise, since the check is what matters and not the prettiness of the path.
func _missing_requirements(work_dir: String, tokens: Array) -> Array:
	var missing: Array = []
	for token: String in tokens:
		if not FileAccess.file_exists(work_dir.path_join(token)):
			missing.append(token)
	return missing


## Recursive delete. DirAccess only removes empty directories, so children have
## to go first. A missing path is success, not an error -- the first sweep on a
## clean profile has nothing to remove.
func _rm_rf(dir_path: String) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for name in dir.get_files():
		dir.remove(name)
	for sub in dir.get_directories():
		_rm_rf(dir_path.path_join(sub))
	DirAccess.remove_absolute(dir_path)


## Relative path -> size, recursively. Size is enough to spot a rewrite: these
## tools do not produce byte-identical files of differing content in practice.
func _list_files(dir_path: String, prefix := "") -> Dictionary:
	var out: Dictionary = {}
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	for name in dir.get_files():
		var full := dir_path.path_join(name)
		var f := FileAccess.open(full, FileAccess.READ)
		out[prefix + name] = f.get_length() if f != null else 0
		if f != null:
			f.close()
	for sub in dir.get_directories():
		out.merge(_list_files(dir_path.path_join(sub), prefix + sub + "/"))
	return out


func _new_or_changed(dir_path: String, before: Dictionary) -> Array:
	var after := _list_files(dir_path)
	var produced: Array = []
	for path: String in after:
		var is_data := false
		for suffix: String in DATA_SUFFIXES:
			if path.ends_with(suffix):
				is_data = true
		if not is_data:
			continue
		if not before.has(path) or before[path] != after[path]:
			produced.append({"path": path, "bytes": after[path]})
	produced.sort_custom(func(a, b): return a["path"] < b["path"])
	return produced


## Incremental snapshot after every run, on BOTH targets.
##
## Web needs this more than desktop, not less. A tool that dies hard takes the
## Wasm module with it, so a single handoff at the end loses the entire sweep --
## including the runs that already succeeded. But `window.__osim_sweep` lives in
## the PAGE, not in the module: publishing after each run means a later crash
## still leaves everything up to that point readable from JS. That is the
## difference between "CMC killed the tab, no data" and "CMC killed the tab at
## entry 24 of 30, here are 23 results and the exact setup that did it".
func _write_partial(runs: Array, work_root: String) -> void:
	var snapshot := {
		"target": "web" if OS.has_feature("web") else "native",
		"work_root": work_root,
		"complete": false,
		"runs": runs,
	}

	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__osim_sweep = %s;" % JSON.stringify(
			JSON.stringify(snapshot)), true)
		# Also out to disk through the trace sink. window.__osim_sweep alone
		# requires a human with devtools on a tab that stayed in the foreground
		# for the whole sweep -- a hidden tab freezes Godot's main loop. The
		# POSTed copy is what makes the run drivable headlessly, and rewriting
		# it after every entry makes it the progress signal too.
		TraceExport.publish_text("benchmark_web.partial.json",
			JSON.stringify(snapshot, " "))
		return

	var f := FileAccess.open("user://benchmark_native.json", FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(snapshot, " "))
	f.close()


func _finish(report: Dictionary) -> void:
	var json := JSON.stringify(report, " ")
	if OS.has_feature("web"):
		# document.title doubles as a completion flag: release web builds swallow
		# stdout, and a reader polling window.__osim_sweep alone cannot tell a
		# finished sweep from one still mid-run, since both look like a populated
		# object. The title changes exactly once, at the end.
		JavaScriptBridge.eval("window.__osim_sweep = %s; window.__osim_sweep_done = true; document.title = %s;" % [
			JSON.stringify(json),
			JSON.stringify("sweep: %d ran, %d failed" % [
				int(report.get("runs", []).size()) - int(report.get("skipped", 0)),
				int(report.get("failures", 0))]),
		], true)
		TraceExport.publish_text("benchmark_web.json", json)
		return

	var out_path := "user://benchmark_native.json"
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	if f != null:
		f.store_string(json)
		f.close()
		print("wrote ", ProjectSettings.globalize_path(out_path))
	get_tree().quit(0 if int(report.get("failures", 1)) == 0 else 1)
