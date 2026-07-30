# Smoke test: does the GDExtension still load and answer?
#
# The library is built against godot-cpp 4.5 and declares compatibility_minimum
# 4.5. Godot promises GDExtension compatibility forward within 4.x, but that is a
# promise about the interface, not evidence about this binary -- and a load
# failure shows up as a class simply not existing rather than as an error anyone
# would notice from a passing scene.
#
# Run: godot --headless --path . --script abi_smoke.gd
extends SceneTree


func _initialize() -> void:
	var wanted := [
		"GodotOpenSimTools",
		"GodotOpenSimModel",
		"GodotOpenSimCoordinate",
		"GodotOpenSimPoseSolver",
		"GodotOpenSimAnalysisDriver",
		"GodotOpenSimOptimizerProbe",
		"GodotOpenSimRenderData",
	]
	var missing: Array[String] = []
	for name in wanted:
		if not ClassDB.class_exists(name):
			missing.append(name)

	print("ABI_ENGINE=", Engine.get_version_info().string)
	print("ABI_CLASSES_FOUND=", wanted.size() - missing.size(), "/", wanted.size())
	if not missing.is_empty():
		print("ABI_MISSING=", ", ".join(missing))
		print("ABI_RESULT=FAIL")
		quit(1)
		return

	# Class registration alone only proves the library loaded. Call into it so a
	# mismatched binding surfaces here rather than deep in a sweep.
	# NOT `:=` -- ClassDB.instantiate() returns Variant, and inferring from a
	# Variant is a parse error under this project's warnings-as-errors setting,
	# which aborts the script before a single line of it runs.
	var tools: Object = ClassDB.instantiate("GodotOpenSimTools")
	if tools == null:
		print("ABI_RESULT=FAIL instantiate returned null")
		quit(1)
		return
	print("ABI_INSTANTIATE=ok")

	var methods := ClassDB.class_get_method_list("GodotOpenSimTools", true)
	print("ABI_TOOLS_METHODS=", methods.size())
	print("ABI_RESULT=PASS")
	quit(0)
