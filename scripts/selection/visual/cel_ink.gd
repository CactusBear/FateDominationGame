extends RefCounted

# 只描真实相邻面的折棱，不描同一平面内的三角剖分对角线。
static func build(body_mesh: MeshInstance3D) -> Node3D:
	var result := Node3D.new()
	result.name = "InkCreases"
	var edges: Dictionary = {}
	for surface in body_mesh.mesh.get_surface_count():
		var arrays := body_mesh.mesh.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		if indices.is_empty():
			for index in vertices.size():
				indices.append(index)
		for triangle in range(0, indices.size(), 3):
			var points := [vertices[indices[triangle]], vertices[indices[triangle + 1]], vertices[indices[triangle + 2]]]
			var normal: Vector3 = (points[1] - points[0]).cross(points[2] - points[0]).normalized()
			for i in 3:
				var a: Vector3 = points[i]
				var b: Vector3 = points[(i + 1) % 3]
				var ka := _key(a)
				var kb := _key(b)
				var key := ka + "/" + kb if ka < kb else kb + "/" + ka
				if edges.has(key):
					if absf(normal.dot(edges[key].normal)) < 0.98:
						edges[key].crease = true
				else:
					edges[key] = {"a": a, "b": b, "normal": normal, "crease": false}
	var ink := StandardMaterial3D.new()
	ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink.albedo_color = Color(0.025, 0.02, 0.05)
	for edge in edges.values():
		if not edge.crease:
			continue
		var a: Vector3 = body_mesh.transform * edge.a
		var b: Vector3 = body_mesh.transform * edge.b
		var delta := b - a
		if delta.length() < 0.001:
			continue
		var stroke := MeshInstance3D.new()
		var mesh := CylinderMesh.new()
		mesh.top_radius = 0.014
		mesh.bottom_radius = 0.014
		mesh.height = delta.length()
		mesh.radial_segments = 6
		mesh.rings = 1
		stroke.mesh = mesh
		stroke.material_override = ink
		stroke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		result.add_child(stroke)
		stroke.position = (a + b) * 0.5
		stroke.quaternion = Quaternion(Vector3.UP, delta.normalized())
	return result

static func _key(point: Vector3) -> String:
	return "%d,%d,%d" % [roundi(point.x * 10000), roundi(point.y * 10000), roundi(point.z * 10000)]
