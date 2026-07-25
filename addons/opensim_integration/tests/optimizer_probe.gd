extends Node

## Runs the SimTK::Optimizer probe and exits non-zero if StaticOptimization is
## not viable on this target, so it can gate CI or a build script.
##
## Desktop:  godot --headless --path godot_opensim res://addons/opensim_integration/tests/optimizer_probe.tscn
## Web:      point run/main_scene at this scene, export, and read
##           `window.__osim_probe` (release templates do not forward prints to
##           the JS console, so the result is published to the page instead).
##
## The verdict that matters is InteriorPoint's -- see the header comment on
## src/glue/godot_opensim_optimizer_probe.h for why.

const TraceExport := preload("res://addons/opensim_integration/core/trace_export.gd")


func _ready() -> void:
	var report: Dictionary = GodotOpenSimOptimizerProbe.run_diagnostics()

	# Build identity, recorded on whichever target this is running on. The
	# entire native-vs-browser comparison rests on the claim that the two
	# targets are the SAME OpenSim, so that claim needs evidence sitting beside
	# the numbers rather than a sentence asserting it.
	var version: Dictionary = GodotOpenSimOptimizerProbe.get_version_info()
	version["target"] = "web" if OS.has_feature("web") else "native"
	print("build: OpenSim %s / Simbody %s / %s / C++ %s" % [
		version.get("opensim", "?"), version.get("simbody", "?"),
		version.get("compiler", "?"), version.get("cpp_standard", "?")])
	_publish_version(version)

	print("")
	print("verdict: ", report["summary"])

	var results: Dictionary = report["results"]
	var lines: Array[String] = []
	for name in results:
		var entry: Dictionary = results[name]
		var line := ""
		if bool(entry["ran"]):
			line = "%s -> f=%s x=%s" % [name, entry["f"], entry["x"]]
		else:
			line = "%s -> unavailable: %s" % [name, entry["error"]]
		lines.append(line)
		print("  ", line)

	var viable: bool = bool(report["static_optimization_viable"])

	if OS.has_feature("web"):
		_publish_to_page(report, lines, viable)
		return

	get_tree().quit(0 if viable else 1)


## Out through the trace sink on web and to user:// on native, so the same
## filename means the same thing on both and the supplement's build table can be
## generated rather than transcribed.
func _publish_version(version: Dictionary) -> void:
	var name := "version_%s.json" % version["target"]
	var json := JSON.stringify(version, " ")
	if OS.has_feature("web"):
		TraceExport.publish_text(name, json)
		return
	var f := FileAccess.open("user://" + name, FileAccess.WRITE)
	if f != null:
		f.store_string(json)
		f.close()


## Release web templates swallow stdout, so hand the verdict to the page where
## it can be read back with a JS eval.
func _publish_to_page(report: Dictionary, lines: Array[String], viable: bool) -> void:
	var payload := {
		"viable": viable,
		"summary": report["summary"],
		"lines": lines,
	}
	var json := JSON.stringify(payload)
	# Assigning through a bridge eval keeps this to one round trip and avoids
	# needing a callback object to stay alive.
	JavaScriptBridge.eval("window.__osim_probe = %s; document.title = %s;" % [
		JSON.stringify(json),
		JSON.stringify("PROBE: " + ("VIABLE" if viable else "NOT VIABLE")),
	], true)
