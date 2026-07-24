extends RefCounted
class_name OSimGrfLoader

## Reads ground reaction forces into an OSimGrfData.
##
## Two entry points, matching what a user actually has on disk:
##
##   * an **ExternalLoads `.xml`** -- the authoritative description. It names the
##     data file and, per plate, the column prefixes for force and point plus the
##     body the load is applied to. Prefer this: it is the only source that knows
##     a plate is "right" rather than "plate 1".
##   * a bare **`.mot` / `.sto`** -- no metadata, so the plates are discovered
##     from the column names using OpenSim's own convention (see _discover_plates).
##
## Both end up as the same OSimGrfData, so nothing downstream cares which was
## used. Forces are left in ground coordinates and newtons.

## Column suffixes, in Godot/OpenSim axis order.
const AXES := ["x", "y", "z"]


## Load `path`, dispatching on its extension. Returns null on failure.
func load_grf(path: String) -> OSimGrfData:
	if not FileAccess.file_exists(path):
		push_error("[GrfLoader] file not found: %s" % path)
		return null
	if path.get_extension().to_lower() == "xml":
		return load_external_loads(path)
	return load_storage(path)


## Parse a bare storage file, discovering plates from the column labels.
func load_storage(path: String, plate_specs: Array = []) -> OSimGrfData:
	var storage := OSimStorageFile.load_file(path)
	if storage == null:
		return null

	var specs := plate_specs if not plate_specs.is_empty() else _discover_plates(storage)
	if specs.is_empty():
		push_error("[GrfLoader] %s has no recognisable force/point column pairs" % path)
		return null

	var data := OSimGrfData.new()
	data.source_path = path
	data.times = storage.times

	for spec in specs:
		var plate := _build_plate(storage, spec)
		if not plate.is_empty():
			data.plates.append(plate)

	if data.plates.is_empty():
		push_error("[GrfLoader] %s named plates but none had complete columns" % path)
		return null
	return data


## Parse an ExternalLoads .xml: pull each ExternalForce's identifiers and the
## datafile it points at, then read that file with those identifiers.
func load_external_loads(xml_path: String) -> OSimGrfData:
	var parser := XMLParser.new()
	if parser.open(xml_path) != OK:
		push_error("[GrfLoader] cannot open %s" % xml_path)
		return null

	var specs := []
	var datafile := ""
	var current := {}
	var element := ""

	while parser.read() == OK:
		match parser.get_node_type():
			XMLParser.NODE_ELEMENT:
				element = parser.get_node_name()
				if element == "ExternalForce":
					current = {"name": "", "force_id": "", "point_id": "", "body": ""}
					for i in range(parser.get_attribute_count()):
						if parser.get_attribute_name(i) == "name":
							current["name"] = parser.get_attribute_value(i)
			XMLParser.NODE_TEXT:
				var text := parser.get_node_data().strip_edges()
				if text.is_empty():
					continue
				match element:
					"datafile":
						datafile = text
					"force_identifier":
						if not current.is_empty():
							current["force_id"] = text
					"point_identifier":
						if not current.is_empty():
							current["point_id"] = text
					"applied_to_body":
						if not current.is_empty():
							current["body"] = text
			XMLParser.NODE_ELEMENT_END:
				if parser.get_node_name() == "ExternalForce" and not current.is_empty():
					specs.append(current)
					current = {}
				element = ""

	if datafile.is_empty():
		push_error("[GrfLoader] %s names no <datafile>" % xml_path)
		return null

	# The datafile path is relative to the .xml that names it.
	var resolved := datafile
	if not FileAccess.file_exists(resolved):
		resolved = xml_path.get_base_dir().path_join(datafile.get_file())
	if not FileAccess.file_exists(resolved):
		push_error("[GrfLoader] %s points at a datafile that is missing: %s" % [
			xml_path, datafile])
		return null

	var usable := []
	for spec in specs:
		if not String(spec["force_id"]).is_empty() and not String(spec["point_id"]).is_empty():
			usable.append(spec)
	if usable.is_empty():
		push_error("[GrfLoader] %s declares no usable ExternalForce entries" % xml_path)
		return null

	var data := load_storage(resolved, usable)
	if data != null:
		# Report the .xml as the source: it is what the user opened, and what
		# they would have to re-open to get the same result.
		data.source_path = xml_path
	return data


## Find force/point column pairs by OpenSim's naming convention.
##
## A plate writes `<id>x`, `<id>y`, `<id>z` for the force and the matching
## `<point-id>x/y/z` for the centre of pressure, where the force identifier ends
## in "v" and the point identifier is the same string with a "p" instead --
## `ground_force_vx` pairs with `ground_force_px`. Extra plates are prefixed
## (`1_ground_force_vx`), which falls out of this for free.
func _discover_plates(storage: OSimStorageFile) -> Array:
	var specs := []
	for label in storage.labels:
		if not label.ends_with("x"):
			continue
		var force_id := label.substr(0, label.length() - 1)
		if not force_id.ends_with("v"):
			continue
		var point_id := force_id.substr(0, force_id.length() - 1) + "p"
		if not _has_triple(storage, force_id) or not _has_triple(storage, point_id):
			continue
		specs.append({
			"name": _plate_name(force_id, specs.size()),
			"force_id": force_id,
			"point_id": point_id,
			"body": "",
		})
	return specs


## "ground_force_v" -> "ground_force"; a bare "v" falls back to a plate number
## so two unnamed plates never collide in the dropdown.
func _plate_name(force_id: String, index: int) -> String:
	var trimmed := force_id.trim_suffix("v").trim_suffix("_")
	return trimmed if not trimmed.is_empty() else "plate %d" % (index + 1)


func _has_triple(storage: OSimStorageFile, identifier: String) -> bool:
	for axis in AXES:
		if not storage.has_column(identifier + axis):
			return false
	return true


## Assemble one plate's force and point columns into Vector3 arrays.
func _build_plate(storage: OSimStorageFile, spec: Dictionary) -> Dictionary:
	var force_id := String(spec["force_id"])
	var point_id := String(spec["point_id"])
	if not _has_triple(storage, force_id) or not _has_triple(storage, point_id):
		push_warning("[GrfLoader] plate '%s' is missing columns; skipped" % spec.get("name", "?"))
		return {}

	var fx := storage.column(force_id + "x")
	var fy := storage.column(force_id + "y")
	var fz := storage.column(force_id + "z")
	var px := storage.column(point_id + "x")
	var py := storage.column(point_id + "y")
	var pz := storage.column(point_id + "z")

	var rows: int = storage.row_count()
	var force := PackedVector3Array()
	var point := PackedVector3Array()
	force.resize(rows)
	point.resize(rows)
	for i in rows:
		force[i] = Vector3(fx[i], fy[i], fz[i])
		point[i] = Vector3(px[i], py[i], pz[i])

	return {
		"name": spec.get("name", ""),
		"body": spec.get("body", ""),
		"force": force,
		"point": point,
	}


## Look beside a motion file for its ground reactions, the way osim_render does:
## anything with "grf" in the name, preferring an ExternalLoads .xml because it
## carries the plate metadata a bare .mot cannot. Returns "" if nothing matches.
static func find_beside_motion(motion_path: String) -> String:
	var dir_path := motion_path.get_base_dir()
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return ""

	var best_xml := ""
	var best_data := ""
	for file_name in dir.get_files():
		var lower := file_name.to_lower()
		if not lower.contains("grf"):
			continue
		match lower.get_extension():
			"xml":
				if best_xml.is_empty():
					best_xml = dir_path.path_join(file_name)
			"mot", "sto":
				if best_data.is_empty():
					best_data = dir_path.path_join(file_name)
	return best_xml if not best_xml.is_empty() else best_data
