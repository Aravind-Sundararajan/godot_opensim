extends Object
## Gets a result file OFF the target it was computed on, byte for byte.
##
## Deliberately NOT registered with `class_name`: a global class only resolves
## once the editor has rescanned and written it into
## `.godot/global_script_class_cache.cfg`, so a fresh checkout running the test
## scenes headless hits "Identifier not declared" -- which headless Godot
## answers by HANGING rather than exiting. Callers `preload()` this script
## instead, which resolves at parse time with no cache involved.
##
## The sweep already reports scalar agreement (max_abs_error, rms), and for a
## pass/fail table that is enough. It is not enough for a figure: an overlay
## plot of native and web traces, with a residual panel underneath, needs the
## actual columns from BOTH targets, and on web those live in IDBFS behind the
## Emscripten FS where no shell can reach them.
##
## Deliberately NOT the whole output set. Shipping every diffable file back out
## through JS is megabytes of base64 for files nobody plots; the caller names
## the handful of traces a figure actually needs. Everything else keeps going
## through the in-process comparison, which stays the right tool for a table.
##
## Both targets are handled so the two sides of a comparison arrive in the same
## shape:
##   native -> copied to user://traces/<label>
##   web    -> POSTed to the serving origin at /__trace?name=<label>, and also
##             published to window.__osim_traces as a fallback for a run served
##             by something that does not accept the POST.
##
## Nothing here is on a measured path: publishing happens after run() has been
## timed, so the transfer cost never lands in a reported number.

const TRACE_DIR := "user://traces"

## Base64 characters per POST. A trace is a few hundred KB, which would go in
## one request, but the payload has to be embedded in the JS source string
## handed to eval() -- so it is chunked to keep any single eval small. The
## server appends chunks in order.
const CHUNK := 262144


## Copies/uploads `abs_path` under the name `label`. `label` is a flat name, not
## a path, so a harvest directory from either target is a directory of files
## rather than a tree that has to be reassembled.
##
## Returns false if the source could not be read. A failed transfer on web is
## NOT a failure of the run and is reported as a warning only: the numbers were
## already computed and published by then.
static func publish(label: String, abs_path: String) -> bool:
	var f := FileAccess.open(abs_path, FileAccess.READ)
	if f == null:
		push_warning("[trace] cannot read %s" % abs_path)
		return false
	var bytes := f.get_buffer(f.get_length())
	f.close()
	if bytes.is_empty():
		push_warning("[trace] empty file %s" % abs_path)
		return false

	return publish_bytes(label, bytes)


## Same route, for text produced in memory rather than read off disk -- the run
## report itself, most importantly.
##
## Without this, a web result is only reachable through `window.__osim_*`, which
## means a human with devtools open: a browser tab that must stay in the
## FOREGROUND for the whole sweep, because a hidden tab has its
## requestAnimationFrame throttled to a stop and Godot's main loop with it. With
## it, the run can be driven by a headless browser and read off disk, and a
## partial report written after every entry doubles as the progress signal.
static func publish_text(label: String, text: String) -> bool:
	return publish_bytes(label, text.to_utf8_buffer())


## The transfer itself, for callers that already hold the bytes.
static func publish_bytes(label: String, bytes: PackedByteArray) -> bool:
	if bytes.is_empty():
		return false
	if OS.has_feature("web"):
		_publish_web(label, bytes)
	else:
		_publish_native(label, bytes)
	return true


## Captures what the app is currently showing and sends it out as a PNG.
##
## For the figure that has to prove this runs in a BROWSER, a screenshot taken
## by the app itself beats one taken of the browser window: the resolution is
## whatever the canvas actually is rather than whatever the capture tool
## offered, the image contains no desktop around it, and it can be regenerated
## by re-running the export instead of by a person with a screenshot key.
##
## Call it a few frames after whatever should be visible has been loaded --
## a capture taken during the same frame as a model load gets the frame before
## it appeared.
static func capture_viewport(label: String, viewport: Viewport) -> bool:
	if viewport == null:
		return false
	var tex := viewport.get_texture()
	if tex == null:
		return false
	var image := tex.get_image()
	if image == null:
		return false
	return publish_bytes(label, image.save_png_to_buffer())


static func _publish_native(label: String, bytes: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(TRACE_DIR)
	var out := FileAccess.open(TRACE_DIR.path_join(label), FileAccess.WRITE)
	if out == null:
		push_warning("[trace] cannot write %s" % TRACE_DIR.path_join(label))
		return
	out.store_buffer(bytes)
	out.close()
	print("[trace] %s (%d bytes)" % [label, bytes.size()])


static func _publish_web(label: String, bytes: PackedByteArray) -> void:
	var b64 := Marshalls.raw_to_base64(bytes)
	var name_json := JSON.stringify(label)

	# window.__osim_traces first, so the data exists in the page even if no
	# server is listening. Assembled by concatenation for the same reason the
	# POST is chunked.
	JavaScriptBridge.eval(
		"window.__osim_traces = window.__osim_traces || {}; window.__osim_traces[%s] = '';"
		% name_json, true)

	var sent := 0
	var index := 0
	while sent < b64.length():
		var piece := b64.substr(sent, CHUNK)
		sent += piece.length()
		# `append` tells the sink whether this chunk opens the file or extends
		# it, so a re-run overwrites rather than doubling the previous content.
		var js := """
		(function() {
			var name = %s, chunk = '%s', append = %s;
			window.__osim_traces[name] += chunk;
			try {
				fetch('/__trace?name=' + encodeURIComponent(name) + '&append=' + append, {
					method: 'POST',
					headers: {'Content-Type': 'text/plain'},
					body: chunk,
				}).catch(function() {});
			} catch (e) {}
		})();
		""" % [name_json, piece, "1" if index > 0 else "0"]
		JavaScriptBridge.eval(js, true)
		index += 1

	JavaScriptBridge.eval(
		"window.__osim_traces_done = (window.__osim_traces_done || []); window.__osim_traces_done.push(%s);"
		% name_json, true)
