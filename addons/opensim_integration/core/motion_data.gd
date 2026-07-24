extends Resource
class_name OSimMotionData

## Sampled coordinate trajectories loaded from a .mot / .sto file.
##
## Stored column-wise rather than frame-wise: it is far more compact, keeps
## interpolation cheap, and serialises cleanly (the same shape a baked web
## export wants). All values are in OpenSim native units -- radians for
## rotational coordinates, metres for translational -- regardless of whether the
## source file was in degrees.

@export var source_path: String = ""
@export var times: PackedFloat64Array = PackedFloat64Array()
## coordinate_name -> PackedFloat64Array, one sample per entry in `times`.
@export var columns: Dictionary = {}
## Names of columns that were converted from degrees on load (diagnostics).
@export var converted_columns: PackedStringArray = PackedStringArray()

## Muscle activation trajectories from a states file, keyed by the muscle's
## activation *state-variable path* (e.g. "/forceset/soleus_r/activation") so
## they can be written straight back with Model.setStateVariableValue. Empty for
## a plain coordinate .mot -- activation is a state variable, not a coordinate,
## so only a states .sto carries it.
@export var activation_columns: Dictionary = {}


func frame_count() -> int:
	return times.size()


func coordinate_names() -> Array:
	return columns.keys()


func start_time() -> float:
	return times[0] if times.size() > 0 else 0.0


func end_time() -> float:
	return times[times.size() - 1] if times.size() > 0 else 0.0


func duration() -> float:
	return maxf(end_time() - start_time(), 0.0)


func has_activations() -> bool:
	return not activation_columns.is_empty()


## Coordinate values at frame `index`, as {coordinate_name: value}.
func frame_at(index: int) -> Dictionary:
	return _sample_columns(columns, index)


## Activation values at frame `index`, as {state_var_path: value}.
func activations_at(index: int) -> Dictionary:
	return _sample_columns(activation_columns, index)


func _sample_columns(source: Dictionary, index: int) -> Dictionary:
	var out := {}
	if index < 0 or index >= times.size():
		return out
	for key in source:
		out[key] = (source[key] as PackedFloat64Array)[index]
	return out


## Linearly interpolated coordinate values at absolute time `t`.
## Times outside the recorded range clamp to the first/last frame.
func sample(t: float) -> Dictionary:
	return _sample_interpolated(columns, t)


## Interpolated activation values at absolute time `t`, keyed by state-var path.
func sample_activations(t: float) -> Dictionary:
	return _sample_interpolated(activation_columns, t)


func _sample_interpolated(source: Dictionary, t: float) -> Dictionary:
	var n := times.size()
	if n == 0:
		return {}
	if n == 1 or t <= times[0]:
		return _sample_columns(source, 0)
	if t >= times[n - 1]:
		return _sample_columns(source, n - 1)

	var hi := _upper_bound(t)
	var lo := hi - 1
	var span := times[hi] - times[lo]
	var alpha := 0.0 if span <= 0.0 else (t - times[lo]) / span

	var out := {}
	for key in source:
		var col: PackedFloat64Array = source[key]
		out[key] = lerpf(col[lo], col[hi], alpha)
	return out


## Index of the first sample with time strictly greater than `t`. Assumes
## `times` is non-decreasing, which the loader enforces.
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
