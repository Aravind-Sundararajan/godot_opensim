extends Node
class_name OSimDragPoseController

## Mouse-driven inverse kinematics posing.
##
## Ported from osim_render/api/posing/pose_controller.py. The interaction is:
## pick a body under the cursor, remember where on that body was grabbed, build a
## plane through that point facing the camera, and on every mouse move project
## the cursor onto that plane and ask the IK solver to put the grab point there.
##
## Requires the model to have been loaded with_drag_rig -- the solver pulls on
## hidden per-body markers that must exist before initSystem().
##
## Picking tests individual bone meshes in mesh-local space (cached TriangleMesh
## BVH raycast with per-mesh local AABB fallback) rather than a single merged
## world AABB per body, so multi-bone segments (e.g. Arm26's ribcage + skull +
## scapula `base`) do not cast a giant bounding box over adjacent limbs. During
## `begin_drag()`, bodies welded to Ground with 0 DOFs are also skipped so
## clicking near a welded shoulder/thorax grabs the movable limb underneath.

signal drag_started(body_name: String)
signal drag_updated(body_name: String, marker_error: float)
signal drag_ended(body_name: String)

## Coordinates held fixed during a drag. Pin the root/base so dragging a hand
## articulates the chain instead of sliding the whole model.
@export var pinned_coordinates: PackedStringArray = PackedStringArray()

var _scene: OpenSimScene = null
var _camera: Camera3D = null

var _dragging: bool = false
var _body_name: String = ""
var _grab_local: Vector3 = Vector3.ZERO
## Plane through the grab point, facing the camera.
var _plane: Plane = Plane()
## mesh instance id -> TriangleMesh BVH cache for exact ray picking.
var _triangle_meshes: Dictionary = {}


func _ready() -> void:
	EventBus.model_unloaded.connect(func(): _triangle_meshes.clear())


func setup(scene: OpenSimScene, camera: Camera3D) -> void:
	_scene = scene
	_camera = camera
	_triangle_meshes.clear()


func is_dragging() -> bool:
	return _dragging


func get_dragged_body() -> String:
	return _body_name


## Begin a drag from a screen position. Returns true if a body was picked.
func begin_drag(screen_position: Vector2) -> bool:
	if _scene == null or _camera == null or not ModelManager.has_drag_rig():
		return false

	var origin := _camera.project_ray_origin(screen_position)
	var direction := _camera.project_ray_normal(screen_position)

	var hit := pick_body(origin, direction, true)
	if hit.is_empty():
		return false

	_body_name = hit["body"]
	var hit_world: Vector3 = hit["position"]

	# Express the grab point in the body's own frame, so it stays put on the
	# segment as the model articulates.
	var body_node: Node3D = _scene.get_body_node(_body_name)
	_grab_local = body_node.global_transform.affine_inverse() * hit_world

	# Drag in the plane facing the camera through the grab point: that keeps the
	# cursor and the grab point in correspondence regardless of view angle.
	_plane = Plane(-_camera.global_transform.basis.z.normalized(), hit_world)

	_dragging = true
	EventBus.pose_drag_started.emit(_body_name)
	drag_started.emit(_body_name)
	return true


## Continue a drag. Returns the solver result, or an empty dictionary if not
## currently dragging.
func update_drag(screen_position: Vector2) -> Dictionary:
	if not _dragging:
		return {}

	# Untyped: intersects_ray() returns null when the ray is parallel.
	var target = project_to_drag_plane(screen_position)
	if target == null:
		return {}

	var result := ModelManager.drag_to(
		_body_name, _grab_local, target as Vector3, pinned_coordinates)
	if result.get("converged", false):
		if _scene != null:
			_scene.refresh_from_model()
		drag_updated.emit(_body_name, result.get("marker_error", 0.0))
	return result


func end_drag() -> void:
	if not _dragging:
		return
	_dragging = false
	EventBus.pose_drag_ended.emit(_body_name)
	drag_ended.emit(_body_name)
	_body_name = ""


## Cursor position projected onto the active drag plane. Returns null when the
## ray is parallel to the plane.
func project_to_drag_plane(screen_position: Vector2):
	if _camera == null:
		return null
	var origin := _camera.project_ray_origin(screen_position)
	var direction := _camera.project_ray_normal(screen_position)
	return _plane.intersects_ray(origin, direction)


## Nearest body whose mesh geometry the ray intersects.
## When `movable_only` is true, bodies welded to Ground (0 DOFs) are ignored.
## Returns {} or {"body": String, "position": Vector3, "distance": float}.
func pick_body(ray_origin: Vector3, ray_direction: Vector3, movable_only: bool = false) -> Dictionary:
	if _scene == null or ray_direction.length_squared() < 1e-12:
		return {}

	var dir := ray_direction.normalized()
	var best_tri := {}
	var best_tri_distance := INF
	var best_aabb := {}
	var best_aabb_distance := INF

	for body_name in ModelManager.get_body_names():
		if movable_only and not ModelManager.is_body_movable(body_name):
			continue
		var node: Node3D = _scene.get_body_node(body_name)
		if node == null or not node.is_visible_in_tree():
			continue

		for child in node.find_children("*", "MeshInstance3D", true, false):
			var mesh_instance := child as MeshInstance3D
			if mesh_instance == null or mesh_instance.mesh == null or not mesh_instance.is_visible_in_tree():
				continue

			var local_aabb := mesh_instance.mesh.get_aabb()
			if local_aabb.size == Vector3.ZERO:
				continue

			var to_local := mesh_instance.global_transform.affine_inverse()
			var local_origin := to_local * ray_origin
			var local_dir_unnorm := to_local.basis * dir
			if local_dir_unnorm.length_squared() < 1e-12:
				continue
			var local_dir := local_dir_unnorm.normalized()

			var starts_inside := local_aabb.has_point(local_origin)
			var aabb_hit = local_aabb.intersects_ray(local_origin, local_dir)
			if not starts_inside and aabb_hit == null:
				continue

			var tri_mesh := _get_triangle_mesh(mesh_instance.mesh)
			if tri_mesh != null:
				var tri_hit := tri_mesh.intersect_ray(local_origin, local_dir)
				if not tri_hit.is_empty():
					var world_pos: Vector3 = mesh_instance.global_transform * (tri_hit["position"] as Vector3)
					var tri_dist := ray_origin.distance_to(world_pos)
					if tri_dist < best_tri_distance:
						best_tri_distance = tri_dist
						best_tri = {"body": body_name, "position": world_pos, "distance": tri_dist}
					continue

			if aabb_hit != null:
				var world_aabb_pos: Vector3 = mesh_instance.global_transform * (aabb_hit as Vector3)
				var aabb_dist := ray_origin.distance_to(world_aabb_pos)
				if aabb_dist < best_aabb_distance:
					best_aabb_distance = aabb_dist
					best_aabb = {"body": body_name, "position": world_aabb_pos, "distance": aabb_dist}

	if not best_tri.is_empty():
		return best_tri
	return best_aabb


func _get_triangle_mesh(mesh: Mesh) -> TriangleMesh:
	var id := mesh.get_instance_id()
	if _triangle_meshes.has(id):
		return _triangle_meshes[id]
	var tri := mesh.generate_triangle_mesh() if mesh.get_faces().size() > 0 else null
	_triangle_meshes[id] = tri
	return tri


## Merged world-space bounds of a body's mesh geometry.
func _world_bounds(node: Node3D) -> AABB:
	var bounds := AABB()
	var first := true
	for child in node.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := child as MeshInstance3D
		if mesh_instance.mesh == null:
			continue
		var world_aabb := mesh_instance.global_transform * mesh_instance.mesh.get_aabb()
		if first:
			bounds = world_aabb
			first = false
		else:
			bounds = bounds.merge(world_aabb)
	return bounds
