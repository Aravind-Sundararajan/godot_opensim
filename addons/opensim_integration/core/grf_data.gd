extends Resource
class_name OSimGrfData

## Ground reaction forces sampled from an external file.
##
## One entry per force plate. Stored column-wise for the same reasons
## OSimMotionData is: compact, cheap to interpolate, serialises cleanly.
##
## Values are in ground coordinates and OpenSim native units (newtons, metres).
## The C++ glue converts SimTK vectors to Godot ones component-for-component
## with no axis remap, so a vector read straight out of the text file is already
## in the same frame as everything the scene draws.

@export var source_path: String = ""
@export var times: PackedFloat64Array = PackedFloat64Array()

## One dictionary per plate:
##   name    String  -- "right"/"left" from an ExternalLoads file, else derived
##   body    String  -- applied_to_body when known, else ""
##   force   PackedVector3Array  -- newtons, one per entry in `times`
##   point   PackedVector3Array  -- centre of pressure, metres
@export var plates: Array = []


func frame_count() -> int:
	return times.size()


func plate_count() -> int:
	return plates.size()


func plate_names() -> PackedStringArray:
	var out := PackedStringArray()
	for plate in plates:
		out.append(String(plate.get("name", "")))
	return out


func start_time() -> float:
	return times[0] if times.size() > 0 else 0.0


func end_time() -> float:
	return times[times.size() - 1] if times.size() > 0 else 0.0


## Forces at absolute time `t`, in the shape OSimForceVisualizer.update() wants:
##   [{name, point: Vector3, vector: Vector3, magnitude: float}, ...]
##
## Plates below `threshold` newtons are omitted rather than drawn as stubs -- a
## foot in swing carries no load, and its centre of pressure is meaningless
## while unloaded, so a zero-length arrow there would sit at a garbage position.
func sample(t: float, threshold: float = 1.0) -> Array:
	var out := []
	var n := times.size()
	if n == 0:
		return out

	var lo := 0
	var hi := 0
	var alpha := 0.0
	if n > 1 and t > times[0]:
		if t >= times[n - 1]:
			lo = n - 1
			hi = n - 1
		else:
			hi = _upper_bound(t)
			lo = hi - 1
			var span := times[hi] - times[lo]
			alpha = 0.0 if span <= 0.0 else (t - times[lo]) / span

	for plate in plates:
		var force: PackedVector3Array = plate["force"]
		var point: PackedVector3Array = plate["point"]
		if lo >= force.size() or hi >= force.size():
			continue
		var vector := force[lo].lerp(force[hi], alpha)
		var magnitude := vector.length()
		if magnitude < threshold:
			continue
		out.append({
			"name": plate.get("name", ""),
			"point": point[lo].lerp(point[hi], alpha),
			"vector": vector,
			"magnitude": magnitude,
		})
	return out


## Largest force magnitude across every plate and frame, for diagnostics and for
## sanity-checking a file before it is drawn.
func peak_magnitude() -> float:
	var peak := 0.0
	for plate in plates:
		for vector in (plate["force"] as PackedVector3Array):
			peak = maxf(peak, vector.length())
	return peak


## Index of the first sample with time strictly greater than `t`.
func _upper_bound(t: float) -> int:
	var lo := 0
	var hi := times.size() - 1
	while lo < hi:
		var mid := (lo + hi) / 2
		if times[mid] <= t:
			lo = mid + 1
		else:
			hi = mid
	return lo
