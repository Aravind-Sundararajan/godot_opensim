extends Object
class_name StlParse

const debug: bool = false

# Create mesh from STL path
static func load_stl(stl_path: String) -> Mesh:
	var file = FileAccess.open(stl_path, FileAccess.READ)
	if file == null:
		return null
	
	# Check if it's binary or ASCII
	var header = file.get_buffer(5)
	file.seek(0)
	
	# ASCII files start with "solid"
	if header.get_string_from_ascii() == "solid":
		return _parse_ascii_stl(file.get_as_text())
	else:
		return _parse_binary_stl(file)

# Create mesh from STL buffer
static func load_stl_from_buffer(stl_data: PackedByteArray) -> Mesh:
	# Check if it's binary or ASCII
	if stl_data.slice(0, 5).get_string_from_ascii() == "solid":
		return _parse_ascii_stl(stl_data.get_string_from_utf8())
	else:
		return _parse_binary_stl_buffer(stl_data)

# Internal functions

# Parse ASCII STL file
static func _parse_ascii_stl(data: String) -> Mesh:
	var mesh: ArrayMesh = ArrayMesh.new()
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	
	var lines = data.split("\n", false)
	var i = 0
	var normal = Vector3.ZERO
	
	while i < lines.size():
		var line = lines[i].strip_edges()
		var parts = line.split(" ", false)
		
		if parts.size() > 0:
			match parts[0]:
				"facet":
					if parts.size() >= 5 and parts[1] == "normal":
						normal = Vector3(
							float(parts[2]),
							float(parts[3]),
							float(parts[4])
						)
				"vertex":
					if parts.size() >= 4:
						var vertex = Vector3(
							float(parts[1]),
							float(parts[2]),
							float(parts[3])
						)
						vertices.append(vertex)
						normals.append(normal)
		i += 1
	
	if vertices.size() > 0:
		var st = SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		
		for j in range(0, vertices.size(), 3):
			if j + 2 < vertices.size():
				# Second and third corners swapped: STL lists a facet's vertices
				# counter-clockwise seen from outside, the opposite of what Godot
				# treats as front-facing. Left in file order the mesh is inside-out
				# and CULL_BACK draws its far interior wall instead of the near
				# surface, which reads as the mesh being see-through.
				st.set_normal(normals[j])
				st.add_vertex(vertices[j])

				st.set_normal(normals[j+2])
				st.add_vertex(vertices[j+2])

				st.set_normal(normals[j+1])
				st.add_vertex(vertices[j+1])
		
		mesh = st.commit(mesh)
	
	return mesh

# Parse binary STL file
static func _parse_binary_stl(file: FileAccess) -> Mesh:
	var mesh: ArrayMesh = ArrayMesh.new()
	
	var file_len := file.get_length()
	if file_len < 84:
		return mesh

	# Skip the 80-byte header
	file.seek(80)
	
	# Read number of triangles (4-byte unsigned int), clamped to actual file bytes
	var max_triangles := int((file_len - 84) / 50)
	var triangle_count := mini(file.get_32(), max_triangles)
	if debug:
		prints("Triangle count:", triangle_count)
	
	if triangle_count == 0:
		return mesh
	
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	
	# Each triangle is 50 bytes:
	# - Normal: 3 floats (12 bytes)
	# - Vertices: 3 vertices of 3 floats each (36 bytes)
	# - Attribute byte count: 2 bytes (usually unused)
	for _i in range(triangle_count):
		# Read normal vector (3 floats)
		var normal = Vector3(
			file.get_float(),
			file.get_float(),
			file.get_float()
		)
		
		# Read vertices (3 vertices, each with 3 floats)
		for _j in range(3):
			var vertex = Vector3(
				file.get_float(),
				file.get_float(),
				file.get_float()
			)
			vertices.append(vertex)
			normals.append(normal)
		
		# Skip the attribute byte count (2 bytes)
		file.seek(file.get_position() + 2)
	
	if vertices.size() > 0:
		var st = SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		
		# Emitted per triangle with the last two corners swapped -- see the ASCII
		# path above for why STL's winding has to be reversed for Godot.
		for i in range(0, vertices.size(), 3):
			if i + 2 < vertices.size():
				for k in [i, i + 2, i + 1]:
					st.set_normal(normals[k])
					st.add_vertex(vertices[k])
		
		mesh = st.commit(mesh)
	
	return mesh

# Parse binary STL data from buffer
static func _parse_binary_stl_buffer(data: PackedByteArray) -> Mesh:
	var mesh: ArrayMesh = ArrayMesh.new()
	
	if data.size() < 84:
		return mesh

	# Create a custom byte reader for the buffer
	var offset = 80  # Skip the 80-byte header
	
	# Read number of triangles (4-byte unsigned int), clamped to actual buffer bytes
	var raw_count := (
		data[offset] | 
		(data[offset + 1] << 8) | 
		(data[offset + 2] << 16) | 
		(data[offset + 3] << 24)
	)
	var triangle_count := mini(raw_count, int((data.size() - 84) / 50))
	offset += 4
	
	if debug:
		prints("Triangle count:", triangle_count)
	
	if triangle_count == 0:
		return mesh
	
	var vertices: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	
	# Each triangle is 50 bytes:
	# - Normal: 3 floats (12 bytes)
	# - Vertices: 3 vertices of 3 floats each (36 bytes)
	# - Attribute byte count: 2 bytes (usually unused)
	for _i in range(triangle_count):
		# Check if we have enough data
		if offset + 50 > data.size():
			break
			
		# Read normal vector (3 floats)
		var normal = Vector3(
			_bytes_to_float(data, offset),
			_bytes_to_float(data, offset + 4),
			_bytes_to_float(data, offset + 8)
		)
		offset += 12
		
		# Read vertices (3 vertices, each with 3 floats)
		for _j in range(3):
			var vertex = Vector3(
				_bytes_to_float(data, offset),
				_bytes_to_float(data, offset + 4),
				_bytes_to_float(data, offset + 8)
			)
			offset += 12
			vertices.append(vertex)
			normals.append(normal)
		
		# Skip the attribute byte count (2 bytes)
		offset += 2
	
	if vertices.size() > 0:
		var st = SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		
		# Emitted per triangle with the last two corners swapped -- see the ASCII
		# path above for why STL's winding has to be reversed for Godot.
		for i in range(0, vertices.size(), 3):
			if i + 2 < vertices.size():
				for k in [i, i + 2, i + 1]:
					st.set_normal(normals[k])
					st.add_vertex(vertices[k])
		
		mesh = st.commit(mesh)
	
	return mesh

# Utility function to convert 4 bytes to float (IEEE 754)
static func _bytes_to_float(data: PackedByteArray, offset: int) -> float:
	var bytes = PackedByteArray([
		data[offset],
		data[offset + 1],
		data[offset + 2],
		data[offset + 3]
	])
	var float_array = bytes.decode_float32(0)
	return float_array[0] 
