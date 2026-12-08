extends Node
## Browser-native file upload for the web export.
##
## On the web, Godot's FileDialog with ACCESS_FILESYSTEM browses the Emscripten
## sandbox filesystem, not the user's real machine -- a browser will not hand a
## canvas app the real disk. The one file picker browsers DO allow is an
## <input type="file"> element, which this node drives via JavaScriptBridge.
##
## The chosen file's bytes are read in JS (FileReader -> data URL), passed back
## as base64, decoded, and written to `user://uploads/<name>`. That path lives
## in a real mount (IDBFS/MEMFS) that both Godot's FileAccess and OpenSim's C++
## reader can open. The caller gets the `user://` path via a one-shot callback.
##
## No-op / immediate failure off the web, so callers can wire it unconditionally.

const UPLOAD_DIR := "user://uploads"
const GEOMETRY_DIR := "user://geometry"
## Guard against single-file or folder uploads exhausting Wasm32's 2 GB linear
## memory during FileReader DataURL + base64 decode (~3-4x peak amplification).
const MAX_UPLOAD_BYTES := 200 * 1024 * 1024

var _callback_ref: JavaScriptObject      # kept alive; JS holds a ref to it
var _on_done: Callable
var _accept := ""

## Directory-upload state (request_directory): the meshes stream in one at a
## time from JS, so track progress and the destination across calls.
var _dir_callback_ref: JavaScriptObject
var _dir_on_done: Callable
var _dir_written := 0


func _ready() -> void:
	if OS.has_feature("web"):
		DirAccess.make_dir_recursive_absolute(UPLOAD_DIR)


## Pop the browser file picker. `accept` is an HTML accept string (".osim",
## ".sto,.mot"). `on_done` is called with the resulting `user://` path on
## success, or the empty string if the user cancelled or something failed.
func request_file(accept: String, on_done: Callable) -> void:
	if not OS.has_feature("web"):
		push_warning("[WebFile] request_file called off the web; ignoring")
		on_done.call("")
		return

	_on_done = on_done
	_accept = accept

	# One callback per request. Recreating it each time avoids a stale closure
	# capturing a previous _on_done.
	_callback_ref = JavaScriptBridge.create_callback(_on_bytes_from_js)
	var window := JavaScriptBridge.get_interface("window")
	window.godotOsimFileCb = _callback_ref

	# Build a fresh <input>, click it, and stream the picked file back as a
	# data URL. The element is discarded after change so repeated opens don't
	# accumulate nodes. Escape the accept string into the JS literal.
	var js := """
	(function() {
		var maxBytes = %d;
		var input = document.createElement('input');
		input.type = 'file';
		input.accept = %s;
		input.style.display = 'none';
		document.body.appendChild(input);
		function finish(data, name) {
			var cb = window.godotOsimFileCb;
			delete window.godotOsimFileCb;
			if (input.parentNode) { input.parentNode.removeChild(input); }
			if (cb) { cb(data, name); }
		}
		input.onchange = function(e) {
			var f = e.target.files[0];
			if (!f) { finish('', ''); return; }
			if (f.size > maxBytes) { finish('__ERR_TOO_LARGE__', f.name); return; }
			var r = new FileReader();
			r.onload = function() { finish(r.result, f.name); };
			r.onerror = function() { finish('', ''); };
			r.readAsDataURL(f);
		};
		input.oncancel = function() { finish('', ''); };
		input.click();
	})();
	""" % [MAX_UPLOAD_BYTES, JSON.stringify(_accept)]
	JavaScriptBridge.eval(js, true)


func _on_bytes_from_js(args: Array) -> void:
	var data_url := String(args[0])
	var filename := String(args[1])
	var done := _on_done
	_on_done = Callable()

	if data_url == "__ERR_TOO_LARGE__":
		push_warning("[WebFile] rejected %s (exceeds %d MB upload limit)" % [
			filename.get_file(), MAX_UPLOAD_BYTES / (1024 * 1024)])
		if done.is_valid():
			done.call("")
		return

	if data_url.is_empty() or filename.is_empty():
		if done.is_valid():
			done.call("")   # cancelled
		return

	# data URL is "data:<mime>;base64,<payload>"; keep only the payload.
	var comma := data_url.find(",")
	var b64 := data_url.substr(comma + 1) if comma != -1 else data_url
	var bytes := Marshalls.base64_to_raw(b64)
	if bytes.is_empty():
		push_error("[WebFile] decoded 0 bytes for %s" % filename)
		if done.is_valid():
			done.call("")
		return

	var path := "%s/%s" % [UPLOAD_DIR, filename.get_file()]
	var out := FileAccess.open(path, FileAccess.WRITE)
	if out == null:
		push_error("[WebFile] cannot write %s (%s)" % [path, error_string(FileAccess.get_open_error())])
		if done.is_valid():
			done.call("")
		return
	out.store_buffer(bytes)
	out.close()

	if done.is_valid():
		done.call(path)


## Pop the browser DIRECTORY picker (webkitdirectory) and stage every mesh in
## the chosen folder into `user://geometry`, flattened to basenames. `on_done`
## receives the `user://geometry` path once all files are written, or "" if the
## user cancelled or the folder had no meshes. This is the web stand-in for the
## desktop "pick a Geometry folder" dialog; browsers cannot expose a real folder
## path, but they will hand over a whole directory's file contents.
func request_directory(on_done: Callable) -> void:
	if not OS.has_feature("web"):
		on_done.call("")
		return

	_dir_on_done = on_done
	_dir_written = 0

	# Start from a clean geometry dir so a second pick does not mix folders.
	var dir := DirAccess.open("user://")
	if dir != null and dir.dir_exists("geometry"):
		_rmdir_recursive(GEOMETRY_DIR)
	DirAccess.make_dir_recursive_absolute(GEOMETRY_DIR)

	_dir_callback_ref = JavaScriptBridge.create_callback(_on_dir_file_from_js)
	var window := JavaScriptBridge.get_interface("window")
	window.godotOsimDirCb = _dir_callback_ref

	# webkitdirectory turns the file input into a folder picker. We stream each
	# mesh through the callback one at a time (index, total) rather than pack
	# hundreds of base64 blobs into a single return value. Only mesh extensions
	# are read; the rest of the folder (textures, scripts) is skipped.
	var js := """
	(function() {
		var maxBytes = %d;
		var usedBytes = 0;
		var input = document.createElement('input');
		input.type = 'file';
		input.webkitdirectory = true;
		input.multiple = true;
		input.style.display = 'none';
		document.body.appendChild(input);
		function cleanup() {
			delete window.godotOsimDirCb;
			if (input.parentNode) { input.parentNode.removeChild(input); }
		}
		input.onchange = function(e) {
			var files = Array.prototype.slice.call(e.target.files)
				.filter(function(f) { return /\\.(vtp|stl|obj|ply)$/i.test(f.name) && f.size <= maxBytes; });
			var total = files.length;
			if (total === 0) { var cb = window.godotOsimDirCb; cleanup(); if (cb) { cb('', '', 0, 0); } return; }
			var i = 0;
			function next() {
				if (i >= total) { cleanup(); return; }
				var f = files[i];
				if (usedBytes + f.size > maxBytes) {
					var cb = window.godotOsimDirCb;
					cleanup();
					if (cb) { cb('', '', total - 1, total); }
					return;
				}
				usedBytes += f.size;
				var r = new FileReader();
				r.onload = function() {
					var cb = window.godotOsimDirCb;
					if (i >= total - 1) { cleanup(); }
					if (cb) { cb(r.result, f.name, i, total); }
					i++;
					if (i < total) { next(); }
				};
				r.onerror = function() {
					var cb = window.godotOsimDirCb;
					if (i >= total - 1) { cleanup(); if (cb) { cb('', '', i, total); } }
					i++;
					if (i < total) { next(); }
				};
				r.readAsDataURL(f);
			}
			next();
		};
		input.oncancel = function() { var cb = window.godotOsimDirCb; cleanup(); if (cb) { cb('', '', 0, 0); } };
		input.click();
	})();
	""" % MAX_UPLOAD_BYTES
	JavaScriptBridge.eval(js, true)


func _on_dir_file_from_js(args: Array) -> void:
	var data_url := String(args[0])
	var filename := String(args[1])
	var index := int(args[2])
	var total := int(args[3])

	if total == 0:
		# Empty folder or cancelled.
		if _dir_on_done.is_valid():
			_dir_on_done.call("")
		return

	if not data_url.is_empty() and not filename.is_empty():
		var comma := data_url.find(",")
		var b64 := data_url.substr(comma + 1) if comma != -1 else data_url
		var bytes := Marshalls.base64_to_raw(b64)
		var path := "%s/%s" % [GEOMETRY_DIR, filename.get_file()]
		var out := FileAccess.open(path, FileAccess.WRITE)
		if out != null:
			out.store_buffer(bytes)
			out.close()
			_dir_written += 1

	# Last file -> hand back the staged directory.
	if index >= total - 1:
		var done := _dir_on_done
		_dir_on_done = Callable()
		if done.is_valid():
			done.call(GEOMETRY_DIR if _dir_written > 0 else "")


func _rmdir_recursive(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if not dir.current_is_dir():
			dir.remove(name)
		name = dir.get_next()
	dir.list_dir_end()
