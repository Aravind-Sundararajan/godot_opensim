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
		motion_types: Dictionary = {},
		known_muscles: PackedStringArray = PackedStringArray()) -> OSimMotionData:
	# The file layout -- header, labels, rows -- is parsed by OSimStorageFile,
	# which ground reactions read too. Everything below is about interpreting
	# the labels as coordinates, which is the part that differs.
	var storage := OSimStorageFile.load_file(path)
	if storage == null:
		return null

	# Map each data column to a coordinate name, dropping the ones we cannot use.
	var known := {}
	for coord_name in known_coordinates:
		known[coord_name] = true

	var column_targets := {}  # column label -> coordinate name
	for label in storage.labels:
		if label.to_lower() == "time":
			continue
		var coord_name := _extract_coordinate_name(label)
		if coord_name.is_empty():
			continue
		if not known.is_empty() and not known.has(coord_name):
			continue
		column_targets[label] = coord_name

	if column_targets.is_empty():
		push_error("[MotionLoader] %s has no columns matching the loaded model" % path)
		return null

	if not storage.times_are_non_decreasing():
		push_warning("[MotionLoader] %s has non-monotonic time values; interpolation may be wrong" % path)

	# Apply unit conversion.
	var data := OSimMotionData.new()
	data.source_path = path
	data.times = storage.times

	for label in column_targets:
		var coord_name: String = column_targets[label]
		var values := storage.column(label)
		if storage.in_degrees and not _is_translational(coord_name, motion_types):
			for k in range(values.size()):
				values[k] = deg_to_rad(values[k])
			data.converted_columns.append(coord_name)
		data.columns[coord_name] = values

	# A states .sto also carries muscle activation columns, keyed here by their
	# state-variable path so playback can write them straight back with
	# setStateVariableValue. Kept only for muscles the model actually has, so an
	# unrecognised path never reaches the state setter each frame.
	var muscles := {}
	for muscle_name in known_muscles:
		muscles[muscle_name] = true
	for label in storage.labels:
		var muscle_name := _extract_activation_muscle(label)
		if muscle_name.is_empty():
			continue
		if not muscles.is_empty() and not muscles.has(muscle_name):
			continue
		data.activation_columns[label] = storage.column(label)

	return data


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


## The muscle name from an activation column, or "" if the label is not one.
## "/forceset/soleus_r/activation" -> "soleus_r"; a bare "soleus_r.activation"
## (older files) -> "soleus_r". Anything else -> "".
func _extract_activation_muscle(label: String) -> String:
	if label.ends_with("/activation"):
		var parts := label.split("/", false)
		return parts[parts.size() - 2] if parts.size() >= 2 else ""
	if label.ends_with(".activation"):
		return label.substr(0, label.length() - ".activation".length())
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


