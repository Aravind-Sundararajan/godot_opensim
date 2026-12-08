extends Object
class_name VtpParse

const debug: bool = false  # Enable debugging temporarily

# Create mesh from VTP path
static func load_vtp(vtp_path: String) -> Mesh:
	var file = FileAccess.open(vtp_path, FileAccess.READ)
	if file == null:
		print("ERROR: Failed to open VTP file: ", vtp_path)
		print("Error code: ", FileAccess.get_open_error())
		return null
	
	var xml_content = file.get_as_text()
	file.close()
	
	return _parse_vtp(xml_content)

# Create mesh from VTP buffer
static func load_vtp_from_buffer(vtp_data: PackedByteArray) -> Mesh:
	var xml_content = vtp_data.get_string_from_utf8()
	return _parse_vtp(xml_content)

# Internal functions

# Parse VTP XML data
static func _parse_vtp(xml_content: String) -> Mesh:
	var mesh: ArrayMesh = ArrayMesh.new()
	
	if debug:
		print("VTP Content length: ", xml_content.length())
		print("First 100 chars: ", xml_content.substr(0, 100))
	
	var parser = XMLParser.new()
	var error = parser.open_buffer(xml_content.to_utf8_buffer())
	
	if error != OK:
		print("Failed to parse VTP XML. Error code: ", error)
		return mesh
	
	var points: PackedVector3Array = PackedVector3Array()
	var indices: PackedInt32Array = PackedInt32Array()
	var normals: PackedVector3Array = PackedVector3Array()
	
	var point_data = ""
	var connectivity_data = ""
	var offsets_data = ""
	var normal_data = ""
	
	var current_array_type = ""
	var in_points = false
	var in_polys = false
	var in_point_data = false
	
	# First pass: Parse the XML to find data sections
	while parser.read() == OK:
		var node_type = parser.get_node_type()
		
		# Element node
		if node_type == XMLParser.NODE_ELEMENT:
			var node_name = parser.get_node_name()
			
			if debug:
				print("Processing XML element: ", node_name)
			
			match node_name:
				"Points":
					in_points = true
					in_polys = false
					in_point_data = false
					if debug:
						print("Found Points section")
				"Polys":
					in_points = false
					in_polys = true
					in_point_data = false
					if debug:
						print("Found Polys section")
				"PointData":
					in_points = false
					in_polys = false
					in_point_data = true
					if debug:
						print("Found PointData section")
				"DataArray":
					var name_attr = ""
					var components = ""
					for i in range(parser.get_attribute_count()):
						var attr = parser.get_attribute_name(i)
						if attr == "Name":
							name_attr = parser.get_attribute_value(i)
							if debug:
								print("DataArray Name: ", name_attr)
						elif attr == "NumberOfComponents":
							components = parser.get_attribute_value(i)

					# Which array this is follows from the section it sits in,
					# not from its Name. VTK stamps the coordinate array with a
					# generated name ("Array 112CDCA0"); keying off that name
					# dropped the points entirely and produced an empty mesh.
					if in_points:
						current_array_type = "Points"
						if debug:
							print("Found point coordinates (name: %s)" % name_attr)
					elif in_polys:
						if name_attr == "connectivity":
							current_array_type = "connectivity"
							if debug:
								print("Found connectivity data")
						elif name_attr == "offsets":
							current_array_type = "offsets"
							if debug:
								print("Found offsets data")
					elif in_point_data and name_attr == "Normals":
						current_array_type = "Normals"
						if debug:
							print("Found normals data")
					elif components == "3":
						current_array_type = name_attr
		
		# Text node - collect data
		elif node_type == XMLParser.NODE_TEXT:
			var data = parser.get_node_data()
			match current_array_type:
				"Points":
					point_data += data
					if debug and point_data.length() < 100:
						print("Points data sample: ", point_data)
				"connectivity":
					connectivity_data += data
					if debug and connectivity_data.length() < 100:
						print("Connectivity data sample: ", connectivity_data)
				"offsets":
					offsets_data += data
					if debug and offsets_data.length() < 100:
						print("Offsets data sample: ", offsets_data)
				"Normals":
					normal_data += data
					if debug and normal_data.length() < 100:
						print("Normals data sample: ", normal_data)
		
		# End element
		elif node_type == XMLParser.NODE_ELEMENT_END:
			var node_name = parser.get_node_name()
			if node_name == "DataArray":
				current_array_type = ""
	
	# Check if we found any data
	if point_data.is_empty():
		print("ERROR: No point data found in VTP file")
		return mesh
		
	if connectivity_data.is_empty():
		print("ERROR: No connectivity data found in VTP file")
		return mesh
		
	if normal_data.is_empty():
		print("WARNING: No normal data found in VTP file - will generate normals")
		# Don't return here - we can generate normals later
				
	if offsets_data.is_empty():
		print("ERROR: No offsets data found in VTP file")
		return mesh
	
	# Parse the collected data
	# Points
	var point_values = split_floats(point_data, " ")
	if debug:
		print("Parsed ", point_values.size(), " point values")
	
	for i in range(0, point_values.size(), 3):
		if i + 2 < point_values.size():
			points.append(Vector3(
				point_values[i],
				point_values[i + 1],
				point_values[i + 2]
			))
	
	if debug:
		print("Created ", points.size(), " vertices")
	
	# Connectivity (indices)
	var connectivity_values = split_ints(connectivity_data, " ")
	if debug:
		print("Parsed ", connectivity_values.size(), " connectivity values")
	
	for value in connectivity_values:
		indices.append(value)
	
	# Offsets (determine polygon sizes)
	var offsets_values = split_ints(offsets_data, " ")
	if debug:
		print("Parsed ", offsets_values.size(), " offset values")
	
	# Normals (if available)
	var has_normals = normal_data.length() > 0
	if has_normals:
		var normal_values = split_floats(normal_data, " ")
		if debug:
			print("Parsed ", normal_values.size(), " normal values")
		
		for i in range(0, normal_values.size(), 3):
			if i + 2 < normal_values.size():
				normals.append(Vector3(
					normal_values[i],
					normal_values[i + 1],
					normal_values[i + 2]
				))
		
		if debug:
			print("Created ", normals.size(), " normals (inverted)")
	
	# Create the mesh
	if points.size() > 0 and offsets_values.size() > 0:
		var st = SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		
		var offset_start = 0
		var bad_index_count = 0
		
		# Process each polygon
		for i in range(offsets_values.size()):
			var offset_end = offsets_values[i]
			
			# Check for invalid offsets
			if offset_end <= offset_start:
				print("WARNING: Invalid offset value at index ", i, ": ", offset_end, " <= ", offset_start)
				offset_start = offset_end
				continue
				
			if offset_end > indices.size():
				print("WARNING: Offset value exceeds indices size: ", offset_end, " > ", indices.size())
				break
			
			var poly_size = offset_end - offset_start
			
			# Only handle triangles for now
			if poly_size == 3:
				var valid_triangle = true
				for j in range(offset_start, offset_end):
					var idx = indices[j]
					if idx < 0 or idx >= points.size():
						bad_index_count += 1
						valid_triangle = false
						break
				
				if valid_triangle:
					# Emitted back-to-front: VTK stores each polygon
					# counter-clockwise seen from outside, which is the opposite
					# of what Godot treats as front-facing. Kept in VTK order the
					# whole mesh is inside-out, and CULL_BACK then discards the
					# near wall and draws the far interior instead -- bones look
					# see-through rather than obviously wrong, because the
					# explicit VTP normals keep the shading plausible.
					for j in range(offset_end - 1, offset_start - 1, -1):
						var idx = indices[j]
						if has_normals and idx < normals.size():
							st.set_normal(normals[idx])
						st.add_vertex(points[idx])
			
			# Triangulate polygons with more than 3 vertices
			elif poly_size > 3:
				# Simple fan triangulation
				for j in range(1, poly_size - 1):
					var idx0 = indices[offset_start]
					# Fan corners swapped for the same reason as the triangle
					# case above: reverse VTK's winding into Godot's.
					var idx1 = indices[offset_start + j + 1]
					var idx2 = indices[offset_start + j]

					if idx0 < 0 or idx0 >= points.size() or idx1 < 0 or idx1 >= points.size() or idx2 < 0 or idx2 >= points.size():
						bad_index_count += 1
						continue

					if has_normals:
						if idx0 < normals.size():
							st.set_normal(normals[idx0])
						st.add_vertex(points[idx0])

						if idx1 < normals.size():
							st.set_normal(normals[idx1])
						st.add_vertex(points[idx1])

						if idx2 < normals.size():
							st.set_normal(normals[idx2])
						st.add_vertex(points[idx2])
					else:
						st.add_vertex(points[idx0])
						st.add_vertex(points[idx1])
						st.add_vertex(points[idx2])
			
			offset_start = offset_end
		
		if bad_index_count > 0:
			print("WARNING: ", bad_index_count, " bad indices encountered")
		
		# Check if we have any vertices to commit
		if points.size() > 0:
			if debug:
				print("Committing mesh with ", points.size(), " vertices")
			
			# Generate normals if we don't have them
			if not has_normals:
				if debug:
					print("Generating normals for mesh")
				st.generate_normals()
			
			mesh = st.commit(mesh)
		else:
			print("ERROR: No vertices to commit")
	else:
		print("ERROR: Not enough data to create mesh, points: ", points.size(), ", offsets: ", offsets_values.size())
	
	return mesh

# Helper extension methods
static func split_floats(text: String, _delimiter: String) -> PackedFloat32Array:
	var result = PackedFloat32Array()
	
	# Use regex to extract floating point numbers
	var regex = RegEx.new()
	# Match floating point numbers including scientific notation
	regex.compile("-?\\d+\\.?\\d*(?:[eE][-+]?\\d+)?")
	
	var matches = regex.search_all(text)
	for m in matches:
		var value_str = m.get_string()
		var value = value_str.to_float()
		if is_finite(value):
			result.append(value)
	
	if debug:
		print("Regex found ", matches.size(), " float values")
	
	return result

static func split_ints(text: String, _delimiter: String) -> PackedInt32Array:
	var result = PackedInt32Array()
	
	# Use regex to extract integers
	var regex = RegEx.new()
	regex.compile("-?\\d+")
	
	var matches = regex.search_all(text)
	for m in matches:
		var value_str = m.get_string()
		result.append(value_str.to_int())
	
	if debug:
		print("Regex found ", matches.size(), " integer values")
	
	return result

# Check if a number is finite (not NaN or infinity)
static func is_finite(value: float) -> bool:
	return !is_nan(value) && !is_inf(value)

# Check if a number is NaN
static func is_nan(value: float) -> bool:
	# NaN is the only value that doesn't equal itself
	return !(value == value)

# Check if a number is infinity
static func is_inf(value: float) -> bool:
	return value == INF || value == -INF 
