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

func _ready() -> void:
	var report: Dictionary = GodotOpenSimOptimizerProbe.run_diagnostics()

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
