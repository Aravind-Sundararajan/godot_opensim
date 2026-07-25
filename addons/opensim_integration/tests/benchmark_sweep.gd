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
		# Some canonical setups omit model_file because they are GUI-only; stock
		# OpenSim CLIs fail on them too. Running one crashes the process rather
		# than throwing cleanly, so they are skipped by the manifest.
		var skip: String = entry.get("skip", "")
		if not skip.is_empty():
			skipped += 1
			print("%-18s %-22s  SKIP  %s" % [entry["model"], entry["tool"], skip])
			runs.append({
				"model": entry["model"], "tool": entry["tool"],
				"setup": entry["setup"], "skipped": skip,
			})
			continue

		var work_dir := work_root.path_join(entry["work_dir"])
		var before := _list_files(work_dir)

		# model_file is empty for almost everything -- only the OpenSense tools
		# need it, since their setups omit the model by design.
		var result: Dictionary = GodotOpenSimTools.run_tool(
			work_dir, entry["setup"], entry.get("model_file", ""))
		var produced := _new_or_changed(work_dir, before)

		var ok: bool = bool(result["ok"]) and not produced.is_empty()
		if not ok:
			failures += 1

		var row := {
			"model": entry["model"],
			"tool": entry["tool"],
			"setup": entry["setup"],
			"work_dir": entry["work_dir"],
			"ran": result["ran"],
			"elapsed_ms": result["elapsed_ms"],
			"error": str(result["error"]).split("\n")[0],
			"produced": produced,
		}
		runs.append(row)

		print("%-18s %-22s %8.1f ms  %2d file(s)  %s" % [
			entry["model"], entry["tool"], result["elapsed_ms"],
			produced.size(), "OK" if ok else ("FAIL " + row["error"]),
		])

		# Flush after every run. A tool that fails hard can take the whole
		# process down with it -- OpenSim does not always throw where it could
		# -- and losing the entire sweep to the last entry is not acceptable.
		# (On web that same crash kills the tab, which is a real argument for
		# driving analyses incrementally rather than through blocking run().)
		_write_partial(runs, work_root)

	print("--- %d failed, %d skipped, %d ran of %d ---" % [
		failures, skipped, manifest.size() - skipped, manifest.size()])
	_finish({
		"target": "web" if OS.has_feature("web") else "native",
		"work_root": work_root,
		"failures": failures,
		"skipped": skipped,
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
func _prepare_corpus(manifest: Array) -> String:
	var staged := "user://benchmark_corpus"
	var dirs: Dictionary = {}
	for entry: Dictionary in manifest:
		dirs[entry["work_dir"]] = true

	for work_dir: String in dirs:
		var src := ROOT.path_join(work_dir)
		var dst := staged.path_join(work_dir)
		DirAccess.make_dir_recursive_absolute(dst)
		var listing := DirAccess.get_files_at(src)
		if listing.is_empty():
			push_error("no files staged for %s" % work_dir)
			return ""
		for name: String in listing:
			# Godot appends .remap to imported resources in an export; the
			# actual bytes are still reachable through the original path.
			var clean := name.trim_suffix(".remap")
			var bytes := FileAccess.get_file_as_bytes(src.path_join(clean))
			if bytes.is_empty():
				continue
			var f := FileAccess.open(dst.path_join(clean), FileAccess.WRITE)
			if f == null:
				push_error("could not write %s" % clean)
				return ""
			f.store_buffer(bytes)
			f.close()

	return ProjectSettings.globalize_path(staged)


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


## Incremental snapshot, overwritten each run. Desktop only -- on web the
## JavaScriptBridge handoff happens once at the end, and a crash there takes
## the page with it regardless.
func _write_partial(runs: Array, work_root: String) -> void:
	if OS.has_feature("web"):
		return
	var f := FileAccess.open("user://benchmark_native.json", FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({
		"target": "native",
		"work_root": work_root,
		"complete": false,
		"runs": runs,
	}, " "))
	f.close()


func _finish(report: Dictionary) -> void:
	var json := JSON.stringify(report, " ")
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__osim_sweep = %s;" % JSON.stringify(json), true)
		return

	var out_path := "user://benchmark_native.json"
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	if f != null:
		f.store_string(json)
		f.close()
		print("wrote ", ProjectSettings.globalize_path(out_path))
	get_tree().quit(0 if int(report.get("failures", 1)) == 0 else 1)
