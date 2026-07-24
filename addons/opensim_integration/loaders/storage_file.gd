extends RefCounted
class_name OSimStorageFile

## A parsed OpenSim storage file (.mot / .sto), as columns.
##
## Format: a free-form header terminated by `endheader`, then a tab/space
## separated column-label line, then numeric rows. Header carries key=value
## pairs; the one that matters is `inDegrees`.
##
## This is deliberately dumb -- it knows the file layout and nothing about what
## the columns mean. Coordinate trajectories (OSimMotionLoader) and ground
## reactions (OSimGrfLoader) both read the same format and differ only in how
## they interpret the labels, so the parsing lives here once.

var source_path := ""
var in_degrees := false
## Column labels in file order, including the time column.
var labels := PackedStringArray()
## label -> PackedFloat64Array, one entry per row. Excludes the time column.
var columns: Dictionary = {}
var times := PackedFloat64Array()


## Parse `path`. Returns null and pushes an error if the file cannot be read or
## carries no usable rows.
static func load_file(path: String) -> OSimStorageFile:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("[Storage] cannot open %s (%s)" % [
			path, error_string(FileAccess.get_open_error())])
		return null
	var text := file.get_as_text()
	file.close()

	var lines := text.split("\n", false)
	if lines.is_empty():
		push_error("[Storage] %s is empty" % path)
		return null

	var storage := OSimStorageFile.new()
	storage.source_path = path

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
				storage.in_degrees = (value == "yes" or value == "true")

	if body_start >= lines.size():
		push_error("[Storage] %s has no data after the header" % path)
		return null

	storage.labels = split_row(lines[body_start])
	if storage.labels.is_empty():
		push_error("[Storage] %s has no column labels" % path)
		return null

	var time_index := -1
	for i in range(storage.labels.size()):
		if storage.labels[i].to_lower() == "time":
			time_index = i
			break
	if time_index < 0:
		push_error("[Storage] %s has no 'time' column" % path)
		return null

	# Accumulate into plain Arrays, not PackedFloat64Arrays. Packed arrays are
	# value types in GDScript, so appending through a Dictionary lookup would
	# append to a throwaway copy and silently leave every column empty.
	var raw: Dictionary = {}
	for i in range(storage.labels.size()):
		if i != time_index:
			raw[i] = []

	var expected := storage.labels.size()
	for line_index in range(body_start + 1, lines.size()):
		var row := split_row(lines[line_index])
		if row.size() < expected:
			continue  # trailing blank/short line
		storage.times.append(row[time_index].to_float())
		for i in raw:
			(raw[i] as Array).append(row[i].to_float())

	if storage.times.is_empty():
		push_error("[Storage] %s contained no parsable data rows" % path)
		return null

	for i in raw:
		storage.columns[storage.labels[i]] = PackedFloat64Array(raw[i] as Array)

	return storage


## Tab- or space-separated fields, blanks dropped.
static func split_row(line: String) -> PackedStringArray:
	var out := PackedStringArray()
	for token in line.strip_edges().split(" ", false):
		for piece in token.split("\t", false):
			var trimmed := piece.strip_edges()
			if not trimmed.is_empty():
				out.append(trimmed)
	return out


func has_column(label: String) -> bool:
	return columns.has(label)


func column(label: String) -> PackedFloat64Array:
	return columns.get(label, PackedFloat64Array())


func row_count() -> int:
	return times.size()


func times_are_non_decreasing() -> bool:
	for i in range(1, times.size()):
		if times[i] < times[i - 1]:
			return false
	return true
