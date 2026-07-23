extends RefCounted
class_name OSimMotionLoader

## Reads OpenSim .mot / .sto storage files into an OSimMotionData.
##
## Format: a free-form header terminated by `endheader`, then a tab/space
## separated column-label line, then numeric rows. Header carries key=value
## pairs; the one that matters is `inDegrees`.
##
## UNIT HANDLING. When `inDegrees=yes`, OpenSim writes *rotational* coordinates in
## degrees and leaves translational ones in metres. Which is which comes from
## Coordinate::getMotionType(); pass `motion_types` (see
## ModelManager.get_coordinate_motion_types()) to use it.
##
## If `motion_types` is omitted the loader falls back to OpenSim's naming
## convention -- names ending _tx/_ty/_tz or containing "translation" are treated
## as translational. That fallback is right for the standard models but is a
## convention, not a guarantee, so prefer passing real motion types.
## `converted_columns` records what was actually converted either way.

const TRANSLATION_SUFFIXES := ["_tx", "_ty", "_tz"]
## Mirrors OpenSim Coordinate::MotionType.
const MOTION_TYPE_TRANSLATIONAL := 2


## Load `path` into an OSimMotionData. Returns null and pushes an error on
## failure. If `known_coordinates` is non-empty, columns naming a coordinate the
## model does not have are dropped. `motion_types` maps coordinate name ->
## Coordinate::MotionType and drives degree conversion when present.
func load_motion(path: String, known_coordinates: PackedStringArray = PackedStringArray(),
		motion_types: Dictionary = {}) -> OSimMotionData:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("[MotionLoader] cannot open %s (%s)" % [path, error_string(FileAccess.get_open_error())])
		return null

	var text := file.get_as_text()
	file.close()

	var lines := text.split("\n", false)
	if lines.is_empty():
		push_error("[MotionLoader] %s is empty" % path)
		return null

	var header := _parse_header(lines)
	var body_start: int = header["body_start"]
	if body_start >= lines.size():
		push_error("[MotionLoader] %s has no data after the header" % path)
		return null

	var labels := _split_row(lines[body_start])
	if labels.is_empty():
		push_error("[MotionLoader] %s has no column labels" % path)
		return null

	var time_index := _find_time_column(labels)
	if time_index < 0:
		push_error("[MotionLoader] %s has no 'time' column" % path)
		return null

	# Map each data column to a coordinate name, dropping the ones we cannot use.
	var known := {}
	for coord_name in known_coordinates:
		known[coord_name] = true

	var column_targets := {}  # column index -> coordinate name
	for i in range(labels.size()):
		if i == time_index:
			continue
		var coord_name := _extract_coordinate_name(labels[i])
		if coord_name.is_empty():
			continue
		if not known.is_empty() and not known.has(coord_name):
			continue
		column_targets[i] = coord_name

	if column_targets.is_empty():
		push_error("[MotionLoader] %s has no columns matching the loaded model" % path)
		return null

	# Read rows.
	#
	# Accumulate into plain Arrays, not PackedFloat64Arrays. Packed arrays are
	# value types in GDScript, so `raw[i].append(...)` would append to a throwaway
	# copy and silently leave every column empty. Arrays are reference types, so
	# indexing through the Dictionary mutates the real thing; they are converted
	# to packed form once at the end.
	var times := PackedFloat64Array()
	var raw: Dictionary = {}
	for i in column_targets:
		raw[i] = []

	var expected := labels.size()
	for line_index in range(body_start + 1, lines.size()):
		var row := _split_row(lines[line_index])
		if row.size() < expected:
			continue  # trailing blank/short line
		times.append(row[time_index].to_float())
		for i in column_targets:
			(raw[i] as Array).append(row[i].to_float())

	if times.is_empty():
		push_error("[MotionLoader] %s contained no parsable data rows" % path)
		return null

	if not _is_non_decreasing(times):
		push_warning("[MotionLoader] %s has non-monotonic time values; interpolation may be wrong" % path)

	# Apply unit conversion.
	var in_degrees: bool = header["in_degrees"]
	var data := OSimMotionData.new()
	data.source_path = path
	data.times = times

	for i in column_targets:
		var coord_name: String = column_targets[i]
		var values := PackedFloat64Array(raw[i] as Array)
		if in_degrees and not _is_translational(coord_name, motion_types):
			for k in range(values.size()):
				values[k] = deg_to_rad(values[k])
			data.converted_columns.append(coord_name)
		data.columns[coord_name] = values

	return data


func _parse_header(lines: PackedStringArray) -> Dictionary:
	var in_degrees := false
	var body_start := 0

	for i in range(lines.size()):
		var line := lines[i].strip_edges()
		if line.to_lower() == "endheader":
			body_start = i + 1
			break
		var eq := line.find("=")
		if eq > 0:
			var key := line.substr(0, eq).strip_edges().to_lower()
			var value := line.substr(eq + 1).strip_edges().to_lower()
			if key == "indegrees":
				in_degrees = (value == "yes" or value == "true")

	return {"in_degrees": in_degrees, "body_start": body_start}


func _split_row(line: String) -> PackedStringArray:
	var out := PackedStringArray()
	for token in line.strip_edges().split(" ", false):
		for piece in token.split("\t", false):
			var trimmed := piece.strip_edges()
			if not trimmed.is_empty():
				out.append(trimmed)
	return out


func _find_time_column(labels: PackedStringArray) -> int:
	for i in range(labels.size()):
		if labels[i].to_lower() == "time":
			return i
	return -1


## Moco writes full component paths like `/jointset/hip_r/hip_flexion_r/value`.
## Take the coordinate segment from those, keep plain names as-is, and drop
## anything that is not a coordinate value (speeds, accelerations, forces).
func _extract_coordinate_name(label: String) -> String:
	if not label.contains("/"):
		return label

	var parts := label.split("/", false)
	if parts.is_empty():
		return ""

	var last := parts[parts.size() - 1]
	if last == "value":
		return parts[parts.size() - 2] if parts.size() >= 2 else ""
	# /speed, /accel, force columns, activations: not pose data.
	return ""


func _is_translational(coord_name: String, motion_types: Dictionary) -> bool:
	# Authoritative answer when the model told us.
	if motion_types.has(coord_name):
		return int(motion_types[coord_name]) == MOTION_TYPE_TRANSLATIONAL

	# Fallback: OpenSim naming convention.
	var lower := coord_name.to_lower()
	if lower.contains("translation"):
		return true
	for suffix in TRANSLATION_SUFFIXES:
		if lower.ends_with(suffix):
			return true
	return false


func _is_non_decreasing(values: PackedFloat64Array) -> bool:
	for i in range(1, values.size()):
		if values[i] < values[i - 1]:
			return false
	return true
