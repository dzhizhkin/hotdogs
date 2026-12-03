class_name SausageCut
extends RefCounted

const CUT_HEIGHT := 0.30

# Keep whole surfaces intact where possible. Clip crossing triangles in the
# character's local space so the pieces meet at the exact blade height.
static func split(model: Node3D, parent: Node3D) -> Array[Node3D]:
	var pieces: Array[Node3D] = []
	for index in 3:
		var piece := Node3D.new()
		parent.add_child(piece)
		pieces.append(piece)
	for source: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		var node: Node3D = source
		var pose := Transform3D.IDENTITY
		while node != model and node.visible:
			pose = node.transform * pose
			node = node.get_parent_node_3d()
		if node != model or source.mesh == null:
			continue
		var bounds := pose * source.get_aabb()
		var low := _section(bounds.position.y)
		var high := _section(bounds.end.y)
		if low == high:
			var copy := MeshInstance3D.new()
			copy.mesh = source.mesh
			copy.material_override = source.material_override
			pieces[low].add_child(copy)
			copy.transform = pose
			continue
		for surface in source.mesh.get_surface_count():
			var builder := SurfaceTool.new()
			builder.append_from(source.mesh, surface, pose)
			builder.deindex()
			var arrays := builder.commit_to_arrays()
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
			for section in range(low, high + 1):
				var clipped := SurfaceTool.new()
				clipped.begin(Mesh.PRIMITIVE_TRIANGLES)
				var has_faces := false
				for start in range(0, vertices.size(), 3):
					var polygon: Array = []
					for i in range(start, start + 3):
						polygon.append([vertices[i], normals[i]])
					if section > 0:
						polygon = _clip(polygon, -CUT_HEIGHT if section == 1 else CUT_HEIGHT, 1)
					if section < 2:
						polygon = _clip(polygon, CUT_HEIGHT if section == 1 else -CUT_HEIGHT, -1)
					for i in range(1, polygon.size() - 1):
						has_faces = true
						for corner in [polygon[0], polygon[i], polygon[i + 1]]:
							clipped.set_normal(corner[1])
							clipped.add_vertex(corner[0])
				if has_faces:
					var mesh := MeshInstance3D.new()
					mesh.mesh = clipped.commit()
					mesh.material_override = source.get_active_material(surface)
					pieces[section].add_child(mesh)
	return pieces


static func _section(y: float) -> int:
	if y < -CUT_HEIGHT:
		return 0
	return 1 if y < CUT_HEIGHT else 2


static func _clip(poly: Array, height: float, sign_y: int) -> Array:
	var result := []
	if poly.is_empty():
		return result
	var previous: Array = poly.back()
	for current: Array in poly:
		var inside := (float(current[0].y) - height) * sign_y >= 0.0
		var was_inside := (float(previous[0].y) - height) * sign_y >= 0.0
		if inside != was_inside:
			var t := (height - float(previous[0].y)) / float(current[0].y - previous[0].y)
			result.append([previous[0].lerp(current[0], t), previous[1].lerp(current[1], t).normalized()])
		if inside:
			result.append(current)
		previous = current
	return result
