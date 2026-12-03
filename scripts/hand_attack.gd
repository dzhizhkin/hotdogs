class_name HandAttack
extends Node3D

const SHADOW_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
uniform float growth;
uniform float opacity;

float finger(vec2 point, vec2 base, vec2 tip, float radius) {
	vec2 axis = tip - base;
	float along = clamp(dot(point - base, axis) / dot(axis, axis), 0.0, 1.0);
	float distance_to_finger = length(point - base - axis * along);
	return 1.0 - smoothstep(radius - 0.035, radius + 0.015, distance_to_finger);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float edge = 1.0 - smoothstep(growth - 0.07, growth, r);
	float rim = smoothstep(0.93, 0.95, r) * (1.0 - smoothstep(0.97, 0.99, r));
	vec2 hand = p / max(growth, 0.001);
	float palm = 1.0 - smoothstep(0.93, 1.04, length((hand + vec2(0.0, 0.12)) / vec2(0.47, 0.47)));
	float fingers = finger(hand, vec2(-0.35, -0.18), vec2(-0.62, 0.13), 0.13);
	fingers = max(fingers, finger(hand, vec2(-0.28, 0.17), vec2(-0.38, 0.62), 0.105));
	fingers = max(fingers, finger(hand, vec2(-0.05, 0.19), vec2(-0.10, 0.76), 0.11));
	fingers = max(fingers, finger(hand, vec2(0.16, 0.16), vec2(0.17, 0.71), 0.104));
	fingers = max(fingers, finger(hand, vec2(0.33, 0.10), vec2(0.42, 0.49), 0.09));
	ALBEDO = mix(vec3(0.13, 0.065, 0.09), vec3(0.63, 0.22, 0.09), rim);
	ALPHA = max(edge * (0.48 + 0.30 * max(palm, fingers)), rim * 0.85) * opacity;
}
"""

const CHOP_TIMES_MS := [1090, 1660]

var capture_focus := Vector3.INF
var victim_color := SausagePuppet.SAUSAGE_COLOR

var _shadow: MeshInstance3D
var _shadow_mat := ShaderMaterial.new()
var _hand := Node3D.new()
var _fingers: Array[Node3D] = []
var _tips: Array[Node3D] = []
var _thumb := Node3D.new()
var _chop := Node3D.new()
var _knife: Node3D
var _victim: Node3D
var _joined: Node3D
var _slices: Array[Node3D] = []
var _crumbs: Array[MeshInstance3D] = []
var _skin := _material(Color("#e5a17d"))
var _nails := _material(Color("#efb7a7"))
var _folds := _material(Color("#ca876b"))
var _trim := _material(Color("#e0b992"))
var _coat := _material(Color("#77374a"))


func _init(radius: float, angle: float) -> void:
	rotation.y = angle
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE * (radius * 2.03)
	var shader := Shader.new()
	shader.code = SHADOW_SHADER
	_shadow_mat.shader = shader
	_shadow = _mesh(self, plane, _shadow_mat, Vector3.UP * 0.042)
	_shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_hand)
	add_child(_chop)
	_build_hand()
	_hand.scale = Vector3.ONE * 0.72
	_hand.hide()


func _build_hand() -> void:
	var sections := [
		Vector4(-2.35, 0.56, 0.45, 0.72),
		Vector4(-1.65, 0.63, 0.47, 0.35),
		Vector4(-1.16, 0.96, 0.53, 0.20),
		Vector4(-0.65, 1.30, 0.54, 0.11),
		Vector4(-0.10, 1.45, 0.49, 0.04),
		Vector4(0.31, 1.41, 0.41, 0.01),
		Vector4(0.64, 1.18, 0.28, 0.0),
		Vector4(0.78, 0.62, 0.16, 0.0),
		Vector4(0.85, 0.06, 0.05, 0.0),
	]
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for row in sections.size() - 1:
		for side in 24:
			for corner: Vector2i in [Vector2i(0, 0), Vector2i(0, 1), Vector2i(1, 0),
					Vector2i(0, 1), Vector2i(1, 1), Vector2i(1, 0)]:
				var section: Vector4 = sections[row + corner.x]
				var angle := TAU * ((side + corner.y) % 24) / 24.0
				surface.add_vertex(Vector3(sin(angle) * section.y, section.w + cos(angle) * section.z, section.x))
	surface.generate_normals()
	_mesh(_hand, surface.commit(), _skin, Vector3.ZERO)

	var wrist := Vector3(0.0, 0.87, -2.49)
	var elbow := Vector3(0.0, 5.1, -4.9)
	_segment(_hand, wrist, elbow, 0.80, _coat)
	var cuff := CylinderMesh.new()
	cuff.top_radius = 0.86
	cuff.bottom_radius = 0.84
	cuff.height = 0.34
	cuff.radial_segments = 32
	var band := _mesh(_hand, cuff, _trim, wrist)
	band.quaternion = Quaternion(Vector3.UP, (elbow - wrist).normalized())
	var lengths := [1.03, 1.20, 1.13, 0.86]
	var widths := [0.305, 0.316, 0.29, 0.248]
	for index in 4:
		var finger := Node3D.new()
		_hand.add_child(finger)
		finger.position = Vector3((index - 1.5) * 0.70, 0.01, 0.49 - absf(index - 1.4) * 0.14)
		finger.rotation.y = (index - 1.4) * 0.12
		var length: float = lengths[index]
		var width: float = widths[index]
		_segment(finger, Vector3.ZERO, Vector3.BACK * length, width, _skin)
		var tip := Node3D.new()
		finger.add_child(tip)
		tip.position.z = length
		var tip_length := length * 0.52
		_segment(tip, Vector3.ZERO, Vector3.BACK * tip_length, width * 0.91, _skin)
		_oval(tip, Vector3(0.0, width * 0.81, tip_length * 0.88), Vector3(width * 0.66, 0.056, tip_length * 0.48), _nails)
		_oval(finger, Vector3(0.0, width * 0.97, length * 0.81), Vector3(width * 0.52, 0.020, 0.038), _folds)
		_fingers.append(finger)
		_tips.append(tip)

	_hand.add_child(_thumb)
	_thumb.position = Vector3(-1.13, -0.03, -0.65)
	var joint := Vector3(-0.51, -0.09, 0.69)
	var end := Vector3(-0.50, -0.31, 1.23)
	_segment(_thumb, Vector3.ZERO, joint, 0.43, _skin)
	_segment(_thumb, joint, end, 0.35, _skin)
	_oval(_thumb, end + Vector3(0.0, 0.31, -0.05), Vector3(0.22, 0.066, 0.23), _nails)


func animate(now: int, warn_at: int, grab_at: int, grab: Dictionary, resolved: bool) -> void:
	var elapsed := (now - grab_at) / 1000.0
	var warning := clampf(float(now - warn_at) / (grab_at - warn_at), 0.0, 1.0)
	var caught: Dictionary = grab.get("caught", {})
	_shadow.visible = elapsed < 0.25
	_shadow_mat.set_shader_parameter("growth", lerpf(0.27, 1.0, smoothstep(0.0, 0.78, warning)))
	_shadow_mat.set_shader_parameter("opacity", smoothstep(0.0, 0.12, warning) * (1.0 - smoothstep(0.0, 0.25, elapsed)))
	capture_focus = Vector3.INF
	if not resolved or caught.is_empty() or elapsed < 0.0 or elapsed >= HandsRound.CHOP_MS / 1000.0:
		_hand.hide()
		_chop.hide()
		return

	var coordinates: Array = caught.feet
	var feet := to_local(Vector3(coordinates[0], coordinates[1], coordinates[2]))
	var first := CHOP_TIMES_MS[0] / 1000.0
	var second := CHOP_TIMES_MS[1] / 1000.0
	var reach := smoothstep(0.06, 0.29, elapsed)
	var close := smoothstep(0.18, 0.38, elapsed)
	var lift := smoothstep(0.29, 0.72, elapsed)
	var release := smoothstep(second + 0.22, second + 0.51, elapsed)
	var retreat := smoothstep(second + 0.34, 2.52, elapsed)
	var center := feet + Vector3(0.16 * lift, 1.17 + 0.46 * lift, 0.32 * lift)
	_hand.visible = elapsed < 2.52
	_hand.position = center + Vector3(lerpf(-0.16, -1.01, lift), lerpf(3.0, 0.53, reach) + 3.7 * retreat,
		lerpf(-0.36, -0.94, lift) - 1.6 * retreat)
	_hand.rotation = Vector3(lerpf(-0.28, 0.14, reach) - 0.4 * retreat, 1.21 * lift, 0.18 * lift)
	for index in _fingers.size():
		_fingers[index].rotation.x = lerpf(-0.15, 0.92 - index * 0.047, close * (1.0 - release))
		_tips[index].rotation.x = lerpf(0.10, 0.96, close * (1.0 - release))
	_thumb.rotation.y = lerpf(-0.34, 0.78, close * (1.0 - release))
	_thumb.rotation.z = 0.47 * close * (1.0 - release)

	if _victim == null:
		_build_chop()
	_chop.show()
	var tilt := Quaternion(Vector3.RIGHT, PI * 0.5 * lift)
	_victim.quaternion = tilt
	_victim.position = center - tilt * Vector3.UP * SausagePuppet.STAND_Y
	_victim.visible = elapsed < first
	capture_focus = to_global(center - Vector3.UP * 0.72)

	var second_strike := elapsed > first + 0.24
	var impact := second if second_strike else first
	var cut_z := lerpf(0.30, -0.30, smoothstep(first + 0.15, second - 0.18, elapsed))
	var lower := smoothstep(impact - 0.18, impact, elapsed)
	var recoil := smoothstep(impact + 0.035, impact + 0.235, elapsed)
	var raised := 1.0 - lower + recoil
	var enter := smoothstep(0.56, 0.84, elapsed)
	var exit := smoothstep(second + 0.18, second + 0.55, elapsed)
	_knife.visible = elapsed >= 0.56 and elapsed < second + 0.55
	_knife.position = center + Vector3(2.15 + 2.3 * (1.0 - enter + exit),
		-0.26 + 2.25 * raised + 1.5 * exit, cut_z)
	_knife.rotation.z = -0.30 * raised

	_joined.position = center + Vector3.FORWARD * 0.30
	_joined.visible = elapsed >= first and elapsed < second
	for index in _slices.size():
		var piece := _slices[index]
		var freed_at := first if index == 2 else second
		piece.visible = elapsed >= freed_at
		var free_time := maxf(0.0, elapsed - freed_at)
		var spread := smoothstep(0.0, 0.43, free_time)
		var held := index == 0
		var drop := maxf(0.0, elapsed - second - 0.30) if held else maxf(0.0, free_time - 0.19)
		var slide := float(index - 1) * (0.60 + spread * 0.52)
		if held:
			slide = -0.60 - release * 0.34
		var drift_x := 0.54 * spread if index == 2 else -0.10 * spread
		piece.position = center + Vector3(drift_x,
			sin(spread * PI) * 0.22 - 3.6 * drop * drop, slide)
		piece.rotation.x = 0.43 * spread if not held else -0.18 * release

	var last_hit := second if elapsed >= second else first
	var spray := clampf((elapsed - last_hit) / 0.29, 0.0, 1.0)
	for index in _crumbs.size():
		var crumb := _crumbs[index]
		var angle := TAU * index / _crumbs.size()
		crumb.visible = spray > 0.0 and spray < 1.0
		crumb.position = center + Vector3(cos(angle) * spray * 0.76,
			sin(spray * PI) * (0.24 + 0.09 * (index % 3)), sin(angle) * spray * 0.67 + (0.30 if last_hit == first else -0.30))
		crumb.scale = Vector3.ONE * (1.0 - spray)


func _build_chop() -> void:
	_victim = Node3D.new()
	_chop.add_child(_victim)
	var puppet := SausagePuppet.new("", victim_color)
	_victim.add_child(puppet)
	puppet.apply_state([Vector3.ZERO, 0.0, 0.0, true])
	_knife = Node3D.new()
	_chop.add_child(_knife)
	_knife.scale = Vector3.ONE * 0.76
	# A cleaver silhouette with a brighter bevel and an exposed handle.
	var blade := CSGPolygon3D.new()
	blade.polygon = PackedVector2Array([Vector2(-3.87, 0.0), Vector2(0.26, 0.0),
		Vector2(0.47, 0.42), Vector2(0.29, 1.36), Vector2(-3.82, 1.77), Vector2(-4.04, 1.52)])
	blade.depth = 0.22
	blade.material = _material(Color("#c3d7e2"), 0.62)
	blade.position.z = 0.11
	_knife.add_child(blade)
	_box(_knife, Vector3(3.89, 0.12, 0.24), Vector3(-1.8, 0.10, 0.0), _material(Color("#e9f9ff"), 0.44))
	_segment(_knife, Vector3(0.35, 0.84, 0.0), Vector3(2.52, 0.84, 0.0), 0.28, _coat)
	for x in [0.70, 1.43, 2.14]:
		_oval(_knife, Vector3(x, 0.84, 0.25), Vector3(0.09, 0.09, 0.055), _trim)
	var sausage := _material(victim_color)
	var interior := _material(Color("#ffc58a"))
	_joined = _build_piece(1.2, true, false, sausage, interior)
	for index in 3:
		_slices.append(_build_piece(0.6, index == 0, index == 2, sausage, interior))
	for index in 9:
		_crumbs.append(_box(_chop, Vector3.ONE * (0.06 + 0.022 * (index % 3)), Vector3.ZERO, interior))


func _build_piece(length: float, rounded_back: bool, rounded_front: bool,
		sausage: Material, interior: Material) -> Node3D:
	var piece := Node3D.new()
	_chop.add_child(piece)
	var start := -length / 2.0 + (0.17 if rounded_back else 0.0)
	var end := length / 2.0 - (0.17 if rounded_front else 0.0)
	var body := CylinderMesh.new()
	body.top_radius = 0.22
	body.bottom_radius = 0.22
	body.height = end - start
	_mesh(piece, body, sausage, Vector3.BACK * ((start + end) / 2.0)).rotation.x = PI * 0.5
	var cut := CylinderMesh.new()
	cut.top_radius = 0.187
	cut.bottom_radius = 0.187
	cut.height = 0.021
	for side in [-1.0, 1.0]:
		var at := start if side < 0.0 else end
		var rounded := rounded_back if side < 0.0 else rounded_front
		if rounded:
			_oval(piece, Vector3.BACK * at, Vector3(0.22, 0.22, 0.17), sausage)
		else:
			_mesh(piece, cut, interior, Vector3.BACK * (at + side * 0.005)).rotation.x = PI * 0.5
	return piece


func _segment(parent: Node3D, from: Vector3, to: Vector3, radius: float, material: Material) -> void:
	var capsule := CapsuleMesh.new()
	capsule.radius = radius
	capsule.height = from.distance_to(to) + 2.0 * radius
	capsule.radial_segments = 28
	capsule.rings = 10
	_mesh(parent, capsule, material, (from + to) * 0.5).quaternion = Quaternion(Vector3.UP, (to - from).normalized())


func _oval(parent: Node3D, at: Vector3, radii: Vector3, material: Material) -> void:
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 2.0
	sphere.radial_segments = 24
	sphere.rings = 12
	_mesh(parent, sphere, material, at).scale = radii


func _box(parent: Node3D, size: Vector3, at: Vector3, material: Material) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = size
	return _mesh(parent, box, material, at)


func _mesh(parent: Node3D, mesh: Mesh, material: Material, at: Vector3) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = material
	instance.position = at
	parent.add_child(instance)
	return instance


func _material(color: Color, metallic := 0.0) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.56
	material.metallic = metallic
	return material
