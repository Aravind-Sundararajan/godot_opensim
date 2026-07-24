extends RefCounted
class_name OSimMuscleVisualizer

## Create/update pair for muscle paths.
##
## Unlike bodies and markers, a muscle path is *geometry* that changes shape every
## frame, not a transform -- so this rebuilds each polyline per update. That makes
## it the expensive visualizer (it is the hot spot in osim_render too), which is
## why OpenSimScene skips it entirely when the Muscles category is hidden.
##
## Paths come from Model.getMusclePath(name, state) as world-space points, so the
## mesh is built in global coordinates and the node itself stays at identity.
##
## Muscles are swept as tubes, not drawn as line strips. OpenSim itself draws
## them as `DecorativeLine(...).setLineThickness(4)` -- a *screen-space* 4-pixel
## line that stays 4 px at any zoom. We cannot copy that directly: WebGL clamps
## GPU line width to 1 px, so a line strip renders as a hairline and there is no
## portable way to widen it. Sweeping a world-space tube is what osim_render does
## (vtkTubeFilter) and it looks better anyway -- it takes lighting, so a muscle
## reads as a round cord with depth rather than a flat stroke.
##
## Not implemented: sampling the arc across a wrap surface. Points lying on a wrap
## object come back as single via points, where opensim-gui samples several points
## along the arc. Straight segments between via points are a good approximation
## until a muscle wraps sharply.

## Anatomical colour when activation colouring is OFF -- a plain muscle red.
const COLOR_RESTING := Color(0.55, 0.13, 0.16)

## When activation colouring is ON, muscles are tinted by a turbo ramp, the
## convention OpenSim users expect: cool (blue) for a slack muscle, warm
## (yellow) for a fully activated one. Activation in [0, 1] is remapped into the
## blue->cyan->green->yellow span of turbo (its top end runs on to dark red,
## which reads as "unlit" rather than "active", so it is left off).
const TURBO_LOW := 0.10
const TURBO_HIGH := 0.72

## Tube cross-section, in metres. osim_render defaults vtkTubeFilter to 0.005,
## but a world-space 0.005 reads noticeably thinner than OpenSim's constant 4-px
## line does at the zoom this app opens at, so muscles looked wiry. 0.008 (16 mm
## across) matches how OpenSim reads and is a fair size for these arm muscles;
## past about 0.012 neighbouring muscles merge into a slab and hide the bone.
##
## Absolute rather than a fraction of model size, so a muscle keeps the same
## real thickness across models. 8 sides matches osim_render's tessellation --
## plenty of roundness at this scale, and it keeps the per-frame rebuild cheap.
const DEFAULT_RADIUS := 0.008
const SIDES := 8

## Overridable per instance, the way osim_render takes tube_radius as an argument.
var radius := DEFAULT_RADIUS

## Deliberately NOT scaled to hold a minimum pixel width the way OpenSim's
## constant 4-px DecorativeLine does. Sizing the sweep from camera distance makes
## the geometry depend on camera state, but tubes are only rebuilt when the pose
## or model changes -- not when the camera moves -- so they would be built once
## against whatever the camera happened to be at load time and then never
## corrected. At the default framing 0.008 already comes out around 7 px, so the
## floor bought nothing and cost correctness.

## One MeshInstance3D per muscle under `container`. Geometry is filled in by
## update(); at create time the meshes are empty.
##
## Each muscle gets its own material and its activation colour is written to
## albedo_color, rather than sharing one material and tinting per vertex. Vertex
## colours would work, but they force a colour attribute onto every vertex of a
## mesh that is rebuilt each frame purely to carry one value per muscle.
func create(muscle_names: PackedStringArray, container: Node3D) -> Dictionary:
	var nodes := {}

	for muscle_name in muscle_names:
		var instance := MeshInstance3D.new()
		instance.name = muscle_name
		# ArrayMesh rather than ImmediateMesh: a tube is submitted as one indexed
		# surface, which is far cheaper than ImmediateMesh's per-vertex calls
		# (SIDES*6 of them per segment, every frame) and shares each ring's
		# vertices between the two triangles that use them.
		instance.mesh = ArrayMesh.new()
		instance.material_override = _make_material()
		container.add_child(instance)
		nodes[muscle_name] = instance

	return nodes


func _make_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = COLOR_RESTING
	# Lit, unlike the flat overlay visualizers: shading across the sweep is what
	# makes the tube look round rather than like a thick flat ribbon.
	material.roughness = 0.75
	material.metallic = 0.0
	return material


## Rebuild every muscle polyline. `paths` is {muscle_name: PackedVector3Array} in
## world space; `activations` is {muscle_name: float} in [0, 1] and may be empty.
func update(nodes: Dictionary, paths: Dictionary, activations: Dictionary = {}) -> void:
	for muscle_name in nodes:
		var instance: MeshInstance3D = nodes[muscle_name]
		# Hidden muscles are skipped outright. Every other visualizer only
		# assigns a transform, so updating a hidden one is free -- a muscle is
		# swept geometry rebuilt from scratch each frame, and on an 80-muscle
		# gait model paying for invisible ones is the difference that shows up.
		if not instance.visible:
			continue

		var mesh: ArrayMesh = instance.mesh
		mesh.clear_surfaces()

		var points: PackedVector3Array = paths.get(muscle_name, PackedVector3Array())
		if points.size() < 2:
			continue

		# `activations` is populated only when the Activation toggle is on (the
		# scene skips the Dynamics realize otherwise). No entry -> colouring is
		# off -> plain anatomical red. An entry -> tint by the turbo ramp.
		var material := instance.material_override as StandardMaterial3D
		if material != null:
			if activations.has(muscle_name):
				var activation: float = clampf(float(activations[muscle_name]), 0.0, 1.0)
				material.albedo_color = _turbo(lerpf(TURBO_LOW, TURBO_HIGH, activation))
			else:
				material.albedo_color = COLOR_RESTING

		_build_tube(mesh, _drop_repeats(points))


## The Google "turbo" colormap, via its standard degree-5 polynomial fit (Anton
## Mikhailov). `t` in [0, 1] -> blue -> cyan -> green -> yellow -> red. Compact
## and allocation-free, so it is fine to call once per muscle per frame.
static func _turbo(t: float) -> Color:
	t = clampf(t, 0.0, 1.0)
	var t2 := t * t
	var t3 := t2 * t
	var t4 := t3 * t
	var t5 := t4 * t
	var r := 0.13572138 + 4.61539260 * t - 42.66032258 * t2 \
		+ 132.13108234 * t3 - 152.94239396 * t4 + 59.28637943 * t5
	var g := 0.09140261 + 2.19418839 * t + 4.84296658 * t2 \
		- 14.18503333 * t3 + 4.27729857 * t4 + 2.82956604 * t5
	var b := 0.10667330 + 12.64194608 * t - 60.58204836 * t2 \
		+ 110.36276771 * t3 - 89.90310912 * t4 + 27.34824973 * t5
	return Color(clampf(r, 0.0, 1.0), clampf(g, 0.0, 1.0), clampf(b, 0.0, 1.0))


## Sweep a tube of `tube_radius` along the polyline into one indexed surface.
func _build_tube(mesh: ArrayMesh, points: PackedVector3Array,
		tube_radius: float = -1.0) -> void:
	if tube_radius < 0.0:
		tube_radius = radius
	var count := points.size()
	if count < 2:
		return

	# Tangent at each point. Interior points use the chord across both
	# neighbours so the tube turns smoothly through a via point instead of
	# kinking to the next segment's direction.
	var tangents: Array[Vector3] = []
	for i in count:
		var t: Vector3
		if i == 0:
			t = points[1] - points[0]
		elif i == count - 1:
			t = points[i] - points[i - 1]
		else:
			t = points[i + 1] - points[i - 1]
		tangents.append(t.normalized())

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	vertices.resize(count * SIDES)
	normals.resize(count * SIDES)

	# Rotation-minimising frame: carry one reference normal along the path,
	# re-orthogonalising it at each point. Choosing a fresh perpendicular per
	# point instead would let the ring spin between segments and the tube would
	# visibly twist.
	var normal := _perpendicular(tangents[0])
	for i in count:
		normal = normal - tangents[i] * normal.dot(tangents[i])
		if normal.length_squared() < 1e-12:
			normal = _perpendicular(tangents[i])
		normal = normal.normalized()
		var binormal := tangents[i].cross(normal).normalized()

		for s in SIDES:
			var a := TAU * float(s) / float(SIDES)
			var radial := normal * cos(a) + binormal * sin(a)
			var v := i * SIDES + s
			# The radial offset doubles as the vertex normal, so the eight-sided
			# ring still shades as a smooth cylinder.
			vertices[v] = points[i] + radial * tube_radius
			normals[v] = radial

	var indices := PackedInt32Array()
	indices.resize((count - 1) * SIDES * 6)
	var w := 0
	for i in range(count - 1):
		for s in SIDES:
			var n := (s + 1) % SIDES
			var a0 := i * SIDES + s
			var b0 := (i + 1) * SIDES + s
			var a1 := i * SIDES + n
			var b1 := (i + 1) * SIDES + n
			# Winding matches Godot's own primitives, where (B-A)x(C-A) points
			# *inward* on an outward-facing surface. Getting this backwards does
			# not look wrong -- CULL_BACK makes the whole tube invisible.
			indices[w] = a0
			indices[w + 1] = b0
			indices[w + 2] = a1
			indices[w + 3] = a1
			indices[w + 4] = b0
			indices[w + 5] = b1
			w += 6

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)


## Drop points coincident with their predecessor. A zero-length segment has no
## tangent, and normalising it would push a NaN frame through the whole sweep.
func _drop_repeats(points: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	for p in points:
		if out.is_empty() or out[out.size() - 1].distance_squared_to(p) > 1e-12:
			out.append(p)
	return out


## Any unit vector perpendicular to `v`, picking the world axis `v` leans on
## least so the cross product stays well conditioned.
func _perpendicular(v: Vector3) -> Vector3:
	var axis := Vector3.UP
	if absf(v.dot(Vector3.UP)) > 0.9:
		axis = Vector3.RIGHT
	return v.cross(axis).normalized()
