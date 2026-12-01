class_name FootstepEffects
extends Node3D

enum Surface { WOOD, CHEESE, BREAD, TOAST, LIME, PIZZA, OIL, CLOTH }

# Mesh dimensions in metres, launch speed, lifetime and particles per step.
const STYLES := {
	Surface.WOOD: [Color("#c79058"), Vector3(0.032, 0.025, 0.085), 1.4, 0.28, 3],
	Surface.CHEESE: [Color("#ffbf37"), Vector3(0.077, 0.052, 0.062), 1.65, 0.36, 4],
	Surface.BREAD: [Color("#c38643"), Vector3(0.074, 0.065, 0.080), 2.4, 0.45, 6],
	Surface.TOAST: [Color("#b4703b"), Vector3(0.087, 0.051, 0.070), 2.45, 0.45, 6],
	Surface.LIME: [Color("#87d86c"), Vector3(0.085, 0.130, 0.085), 2.6, 0.45, 5],
	Surface.PIZZA: [Color("#f0a041"), Vector3(0.095, 0.039, 0.064), 1.8, 0.37, 5],
	Surface.OIL: [Color("#ffd25c"), Vector3(0.061, 0.076, 0.061), 1.65, 0.30, 4],
	Surface.CLOTH: [Color("#ffe3c4"), Vector3(0.032, 0.030, 0.032), 1.2, 0.26, 3],
}

var _meshes: Dictionary[Surface, Mesh] = {}
var _shrink := Curve.new()


func _ready() -> void:
	_shrink.add_point(Vector2(0.0, 0.75))
	_shrink.add_point(Vector2(0.16, 1.0))
	_shrink.add_point(Vector2(0.67, 0.88))
	_shrink.add_point(Vector2(1.0, 0.0))


func burst(surface: Surface, point: Vector3, forward: Vector3, landing: bool) -> void:
	var style: Array = STYLES[surface]
	if not _meshes.has(surface):
		var mesh: PrimitiveMesh
		if surface == Surface.LIME or surface == Surface.OIL:
			var drop := SphereMesh.new()
			var size: Vector3 = style[1]
			drop.radius = size.x * 0.5
			drop.height = size.y
			drop.radial_segments = 8
			drop.rings = 4
			mesh = drop
		else:
			var crumb := BoxMesh.new()
			crumb.size = style[1]
			mesh = crumb
		var mat := StandardMaterial3D.new()
		mat.albedo_color = style[0]
		mat.roughness = 0.16 if mesh is SphereMesh else 0.9
		mesh.material = mat
		_meshes[surface] = mesh
	var spray := CPUParticles3D.new()
	spray.emitting = false
	spray.one_shot = true
	spray.explosiveness = 1.0
	spray.amount = int(style[4]) * (2 if landing else 1)
	spray.lifetime = style[3]
	spray.mesh = _meshes[surface]
	spray.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	spray.local_coords = true
	spray.direction = Vector3.UP if landing else (Vector3.UP - forward * 0.55).normalized()
	spray.spread = 66.0 if landing else 54.0
	spray.gravity = Vector3.DOWN * 10.0
	spray.initial_velocity_min = float(style[2]) * 0.72
	spray.initial_velocity_max = float(style[2]) * (1.45 if landing else 1.2)
	spray.scale_amount_min = 0.9
	spray.scale_amount_max = 1.75
	spray.scale_amount_curve = _shrink
	spray.particle_flag_rotate_y = true
	spray.angle_max = 360.0
	spray.angular_velocity_min = -210.0
	spray.angular_velocity_max = 210.0
	add_child(spray)
	spray.global_position = point + Vector3.UP * 0.045
	spray.finished.connect(spray.queue_free)
	spray.emitting = true
