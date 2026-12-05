class_name HandAttack
extends Node3D

const OUTLINE := preload("res://scripts/toon_outline.tres")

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

const SLAM_MS := 200
const CHOP_TIMES_MS := [1090, 1660]
const CUT_SOUNDS := [
	preload("res://assets/audio/sfx/cut_cartoon.wav"),
	preload("res://assets/audio/sfx/cut_medium.wav"),
	preload("res://assets/audio/sfx/cut_realistic.wav"),
]
const STARTLED_VOICE := preload("res://assets/audio/sfx/voice_startled.wav")
const CUT_VOICES := [
	preload("res://assets/audio/sfx/voice_cut_first.wav"),
	preload("res://assets/audio/sfx/voice_cut_second.wav"),
]
const CUT_VOICE_VOLUME := [-17.0, -13.0, -8.0]

var over_edge := false
var _voice: AudioStreamPlayer3D
var _cut_sound: AudioStreamPlayer3D
var _chops_played := 0
var _violence: GameSettings.Violence
var capture_focus := Vector3.INF
var _victim_yaw := 0.0

var _shadow: MeshInstance3D
var _shadow_mat := ShaderMaterial.new()
var _hand := Node3D.new()
var _fingers: Array[Node3D] = []
var _tips: Array[Node3D] = []
var _thumb := Node3D.new()
var _chop := Node3D.new()
var _knife: Node3D
var _victim: Node3D
var _caps: Array[MeshInstance3D] = []
var _slices: Array[Node3D] = []
var _cut_particles: Array[MeshInstance3D] = []
var _skin := _material(Color("#eeb08e"))
var _nails := _material(Color("#f5c5b1"))
var _folds := _material(Color("#d89579"))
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
	_skin.vertex_color_use_as_albedo = true
	_skin.next_pass = OUTLINE
	_coat.next_pass = OUTLINE
	_trim.next_pass = OUTLINE
	_skin_profile(_hand, sections)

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
	# Two piped edges and a brass snap on the tailored cuff.
	for side in [-1.0, 1.0]:
		var piping := TorusMesh.new()
		piping.inner_radius = 0.80
		piping.outer_radius = 0.90
		_mesh(band, piping, _coat, Vector3.UP * side * 0.15)
	_oval(band, Vector3(0.0, 0.0, 0.85), Vector3(0.12, 0.12, 0.045), _material(Color("#c68c48"), 0.48))
	var lengths := [1.03, 1.20, 1.10, 0.82]
	var widths := [0.31, 0.32, 0.30, 0.25]
	for index in 4:
		var finger := Node3D.new()
		_hand.add_child(finger)
		finger.position = Vector3((index - 1.5) * 0.70, 0.01, 0.49 - absf(index - 1.4) * 0.14)
		finger.rotation.y = (index - 1.4) * 0.12
		var length: float = lengths[index]
		var width: float = widths[index]
		_skin_profile(finger, [
			Vector4(-0.26, width * 0.60, width * 0.64, 0.02),
			Vector4(0.0, width * 1.18, width * 1.03, 0.02),
			Vector4(length * 0.36, width, width * 0.86, 0.0),
			Vector4(length * 0.77, width * 0.91, width * 0.82, -0.015),
			Vector4(length, width * 0.95, width * 0.86, 0.0),
			Vector4(length + 0.13, width * 0.69, width * 0.65, 0.0),
		])
		var tip := Node3D.new()
		finger.add_child(tip)
		tip.position.z = length
		var tip_length := length * 0.52
		_skin_profile(tip, [
			Vector4(-0.19, width * 0.34, width * 0.34, 0.0),
			Vector4(-0.09, width * 0.82, width * 0.76, 0.0),
			Vector4(0.03, width * 0.94, width * 0.85, 0.0),
			Vector4(tip_length * 0.66, width * 0.81, width * 0.72, -0.02),
			Vector4(tip_length, width * 0.75, width * 0.64, -0.04),
			Vector4(tip_length + 0.11, width * 0.55, width * 0.46, -0.04),
			Vector4(tip_length + 0.18, 0.012, 0.012, -0.04),
		])
		_oval(tip, Vector3(0.0, width * 0.60 - 0.02, tip_length * 0.82), Vector3(width * 0.55, 0.025, tip_length * 0.34), _nails)
		_oval(finger, Vector3(0.0, width * 0.79, length * 0.81), Vector3(width * 0.52, 0.020, 0.038), _folds)
		_fingers.append(finger)
		_tips.append(tip)

	_hand.add_child(_thumb)
	_thumb.position = Vector3(-1.13, -0.03, -0.65)
	_skin_profile(_thumb, [
		Vector4(-0.30, 0.26, 0.24, 0.06),
		Vector4(-0.04, 0.48, 0.41, 0.02),
		Vector4(0.28, 0.43, 0.38, -0.01),
		Vector4(0.62, 0.37, 0.34, -0.08),
		Vector4(0.81, 0.35, 0.33, -0.14),
		Vector4(1.06, 0.33, 0.30, -0.23),
		Vector4(1.25, 0.30, 0.25, -0.30),
		Vector4(1.39, 0.23, 0.18, -0.33),
		Vector4(1.49, 0.012, 0.012, -0.34),
	], [0.12, 0.0, -0.23, -0.46, -0.50, -0.51, -0.50, -0.49, -0.48])
	var nail := _oval(_thumb, Vector3(-0.50, 0.024, 1.16), Vector3(0.18, 0.025, 0.16), _nails)
	nail.rotation.x = 0.48


func _skin_profile(parent: Node3D, sections: Array, lateral: Array = []) -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for row in sections.size() - 1:
		for side in 24:
			for corner: Vector2i in [Vector2i(0, 0), Vector2i(0, 1), Vector2i(1, 0),
					Vector2i(0, 1), Vector2i(1, 1), Vector2i(1, 0)]:
				var ring := row + corner.x
				var section: Vector4 = sections[ring]
				var x := 0.0 if lateral.is_empty() else float(lateral[ring])
				var angle := TAU * ((side + corner.y) % 24) / 24.0
				surface.set_color(Color.WHITE.lerp(Color("#df9b8c"), 0.36 * (1.0 - cos(angle))))
				surface.add_vertex(Vector3(x + sin(angle) * section.y, section.w + cos(angle) * section.z, section.x))
	surface.index()
	surface.generate_normals()
	_mesh(parent, surface.commit(), _skin, Vector3.ZERO)


func animate(now: int, warn_at: int, grab_at: int, grab: Dictionary, resolved: bool) -> void:
	var elapsed := (now - grab_at) / 1000.0
	var warning := clampf(float(now - warn_at) / (grab_at - warn_at), 0.0, 1.0)
	var caught: Dictionary = grab.get("caught", {})
	_shadow.visible = not over_edge and elapsed < 0.25
	_shadow_mat.set_shader_parameter("growth", lerpf(0.27, 1.0, smoothstep(0.0, 0.78, warning)))
	_shadow_mat.set_shader_parameter("opacity", smoothstep(0.0, 0.12, warning) * (1.0 - smoothstep(0.0, 0.25, elapsed)))
	capture_focus = Vector3.INF
	if elapsed < -0.20 or elapsed >= HandsRound.CHOP_MS / 1000.0:
		_hand.hide()
		_chop.hide()
		return

	var feet := Vector3.ZERO
	if resolved and not caught.is_empty():
		var coords: Array = caught.feet
		feet = to_local(Vector3(coords[0], coords[1], coords[2]))
	var slam := SLAM_MS / 1000.0
	var descent := clampf((elapsed + 0.20) / (slam + 0.20), 0.0, 1.0)
	var approach := smoothstep(0.0, slam, elapsed)
	var ground := feet + Vector3.UP * 0.36 if over_edge else Vector3(feet.x * approach, 0.36, feet.z * approach)
	_hand.show()
	_hand.position = ground + Vector3.UP * 7.0 * (1.0 - descent * descent)
	_hand.rotation.x = -0.22 * (1.0 - descent)
	var miss := caught.is_empty() or not resolved
	var retreat := smoothstep(0.52, 1.06, elapsed) if miss else smoothstep(2.10, 2.55, elapsed)
	_hand.position += Vector3(0.0, 6.0, -2.0) * retreat
	_hand.visible = retreat < 1.0
	if miss or _victim == null:
		_chop.hide()
		return

	_chop.show()
	var close := smoothstep(slam + 0.05, 0.54, elapsed)
	var lift := smoothstep(0.54, 0.90, elapsed)
	var release := smoothstep(1.99, 2.13, elapsed)
	var pinch := close * (1.0 - release)
	_fingers[0].rotation = Vector3(0.70 * pinch, lerpf(-0.168, 0.68, pinch), 0.0)
	_tips[0].rotation.x = 0.75 * pinch
	for index in range(1, 4):
		_fingers[index].rotation.x = -0.30 * pinch
	var thumb_end := Vector3(-0.50, -0.31, 1.23)
	_thumb.quaternion = Quaternion.IDENTITY.slerp(
		Quaternion(thumb_end.normalized(), Vector3(-0.50, -0.9, 0.91).normalized()), pinch)
	var tip := _tips[0].to_global(Vector3.BACK * 1.03 * 0.52)
	var grip := _hand.to_local((tip + _thumb.to_global(thumb_end)) * 0.5)
	var center := feet + Vector3.UP * SausagePuppet.STAND_Y
	var swing := sin(lift * PI) * 0.16
	var tilt := Basis(Vector3.BACK, swing) * Basis(Vector3.UP, _victim_yaw)
	var neck := tilt * Vector3.UP * 0.68
	var held_center := center + Vector3(0.22 * lift, 1.20 * lift, 0.0)
	if over_edge:
		held_center = center.lerp(Vector3.UP * 3.35, lift)
	var holding := held_center + neck - _hand.basis * grip
	_hand.position = _hand.position.lerp(holding + Vector3(0.0, 6.0, -2.0) * retreat, close)
	_victim.position = held_center
	_victim.basis = tilt
	capture_focus = to_global(held_center - Vector3.UP * 0.65)

	var first := CHOP_TIMES_MS[0] / 1000.0
	var second := CHOP_TIMES_MS[1] / 1000.0
	while _chops_played < CHOP_TIMES_MS.size() and now - grab_at >= CHOP_TIMES_MS[_chops_played]:
		if now - grab_at < CHOP_TIMES_MS[_chops_played] + 180:
			_cut_sound.pitch_scale = 1.0 - 0.05 * _chops_played
			_cut_sound.play()
			if _violence != GameSettings.Violence.CARTOON:
				_voice.stream = CUT_VOICES[_chops_played]
				_voice.play()
			elif _chops_played == 0:
				_voice.play()
		_chops_played += 1
	var second_strike := elapsed > first + 0.25
	var impact := second if second_strike else first
	var cut_height := lerpf(-SausageCut.CUT_HEIGHT, SausageCut.CUT_HEIGHT,
			smoothstep(first + 0.17, second - 0.22, elapsed))
	var windup := 0.16
	var follow_through := 0.035
	var recoil := 0.0
	match _violence:
		GameSettings.Violence.CARTOON:
			windup = 0.22
			var spring := clampf((elapsed - impact) / 0.24, 0.0, 1.0)
			recoil = sin(TAU * spring) * (1.0 - spring) * 0.44
		GameSettings.Violence.REALISTIC:
			windup = 0.095
			follow_through = 0.008
	var thrust := smoothstep(impact - windup, impact + follow_through, elapsed) \
			- smoothstep(impact + 0.05, impact + 0.22, elapsed)
	var enter := smoothstep(0.60, 0.88, elapsed) - smoothstep(second + 0.20, second + 0.50, elapsed)
	_knife.visible = enter > 0.0
	_knife.rotation.x = PI * 0.5 + recoil
	_knife.position = held_center + Vector3(2.10 + 3.0 * (1.0 - enter), cut_height + recoil, 2.0 - 2.4 * thrust)
	for index in _slices.size():
		var freed_at: float = [first, second, 1.99][index]
		var t := maxf(0.0, elapsed - freed_at)
		var piece := _slices[index]
		var offset := Vector3((index - 1.0) * t * 0.70, -6.0 * t * t, t * 0.4)
		if t > 0.0:
			offset.y = maxf(offset.y, -held_center.y + 1.14 - index * 0.67)
		piece.position = tilt.inverse() * offset
		piece.rotation = Vector3(0.0, 0.0, minf(t, 0.5) * (index - 0.6))
		match _violence:
			GameSettings.Violence.CARTOON:
				var bounce := sin(PI * clampf(t / 0.38, 0.0, 1.0))
				piece.position += tilt.inverse() * Vector3.UP * (0.55 * bounce)
				piece.scale = Vector3(1.0 + 0.19 * bounce, 1.0 - 0.27 * bounce, 1.0 + 0.19 * bounce)
			GameSettings.Violence.REALISTIC:
				var kick := smoothstep(0.0, 0.22, t)
				piece.position += tilt.inverse() * Vector3(0.20, 0.0, -0.54) * kick
				piece.rotation.x = kick * 0.75
		if elapsed < freed_at:
			# Pivot around the pinch and settle briefly as the blade crosses.
			var struggle := pinch * smoothstep(0.0, 0.09, minf(absf(elapsed - first), absf(elapsed - second)))
			struggle *= smoothstep(0.0, 0.08, freed_at - elapsed)
			piece.rotation = Vector3(sin(elapsed * 23.0) * 0.38, sin(elapsed * 17.0) * 0.28,
					sin(elapsed * 30.0) * 0.52) * struggle
			var pivot := Vector3.UP * 0.68
			piece.position += pivot - piece.basis * pivot
	for index in _caps.size():
		_caps[index].visible = elapsed >= (first if index < 2 else second)

	var last_hit := second if elapsed >= second else first
	var seam := SausageCut.CUT_HEIGHT if last_hit == second else -SausageCut.CUT_HEIGHT
	_animate_cut_particles(held_center + tilt * Vector3.UP * seam, elapsed - last_hit)


func _animate_cut_particles(origin: Vector3, elapsed: float) -> void:
	var duration := 0.46 if _violence == GameSettings.Violence.REALISTIC else 0.29
	var progress := clampf(elapsed / duration, 0.0, 1.0)
	for index in _cut_particles.size():
		var particle := _cut_particles[index]
		particle.visible = elapsed >= 0.0 and progress < 1.0
		if not particle.visible:
			continue
		var angle := TAU * index / _cut_particles.size()
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var scale_down := 1.0 - smoothstep(0.45, 1.0, progress)
		match _violence:
			GameSettings.Violence.CARTOON:
				var spread := 1.0 - (1.0 - progress) ** 2.0
				particle.position = origin + direction * (0.30 + 0.90 * spread) + Vector3.UP * spread * 0.54
				particle.rotation = Vector3(angle, progress * 5.0, angle)
			GameSettings.Violence.MEDIUM:
				particle.position = origin + direction * progress * 0.76 \
						+ Vector3.UP * sin(PI * progress) * (0.24 + 0.09 * (index % 3))
			GameSettings.Violence.REALISTIC:
				var velocity := direction * (2.8 + 0.68 * (index % 5)) + Vector3.UP * (1.0 + 0.55 * (index % 4))
				particle.position = origin + velocity * elapsed - Vector3.UP * (5.8 * elapsed * elapsed)
				var axis := velocity - Vector3.UP * 11.6 * elapsed
				particle.quaternion = Quaternion(Vector3.UP, axis.normalized())
		particle.scale = Vector3.ONE * scale_down


func has_capture() -> bool:
	return _victim != null


func capture(model: Node3D) -> void:
	if _victim != null or model == null:
		return
	var facing := model.global_basis.z
	_victim_yaw = atan2(facing.x, facing.z) - global_rotation.y
	_victim = Node3D.new()
	_chop.add_child(_victim)
	_slices = SausageCut.split(model, _victim)
	_violence = GameSettings.violence
	_cut_sound = _spatial_sound(CUT_SOUNDS[_violence], -5.0)
	_voice = _spatial_sound(STARTLED_VOICE if _violence == GameSettings.Violence.CARTOON else CUT_VOICES[0],
			CUT_VOICE_VOLUME[_violence])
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
	var realistic := _violence == GameSettings.Violence.REALISTIC
	var interior := _material(Color("#9d2d32") if realistic else Color("#ffc58a"))
	var cap := CylinderMesh.new()
	cap.top_radius = SausagePuppet.SAUSAGE_RADIUS
	cap.bottom_radius = cap.top_radius
	cap.height = 0.003
	for seam in 2:
		var y := -SausageCut.CUT_HEIGHT if seam == 0 else SausageCut.CUT_HEIGHT
		for section in [seam, seam + 1]:
			_caps.append(_mesh(_slices[section], cap, interior, Vector3.UP * y))
	_build_cut_particles(interior)


func _build_cut_particles(interior: StandardMaterial3D) -> void:
	match _violence:
		GameSettings.Violence.CARTOON:
			var confetti := [_material(Color("#ffe36c")), _material(Color("#8acfd6")), _material(Color("#fff2cf"))]
			for index in 10:
				_cut_particles.append(_box(_chop, Vector3(0.14, 0.045, 0.075), Vector3.ZERO, confetti[index % 3]))
		GameSettings.Violence.MEDIUM:
			for index in 9:
				_cut_particles.append(_box(_chop, Vector3.ONE * (0.06 + 0.022 * (index % 3)), Vector3.ZERO, interior))
		GameSettings.Violence.REALISTIC:
			var blood := _material(Color("#a01324"))
			blood.roughness = 0.28
			var droplet := SphereMesh.new()
			droplet.radius = 0.035
			droplet.height = 0.17
			droplet.radial_segments = 8
			droplet.rings = 4
			for index in 21:
				_cut_particles.append(_mesh(_chop, droplet, blood if index % 3 else interior, Vector3.ZERO))


func _spatial_sound(stream: AudioStream, volume: float) -> AudioStreamPlayer3D:
	var sound := AudioStreamPlayer3D.new()
	sound.stream = stream
	sound.volume_db = volume
	sound.unit_size = 9.0
	_victim.add_child(sound)
	return sound


func _segment(parent: Node3D, from: Vector3, to: Vector3, radius: float, material: Material) -> void:
	var capsule := CapsuleMesh.new()
	capsule.radius = radius
	capsule.height = from.distance_to(to) + 2.0 * radius
	capsule.radial_segments = 28
	capsule.rings = 10
	_mesh(parent, capsule, material, (from + to) * 0.5).quaternion = Quaternion(Vector3.UP, (to - from).normalized())


func _oval(parent: Node3D, at: Vector3, radii: Vector3, material: Material) -> MeshInstance3D:
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 2.0
	sphere.radial_segments = 24
	sphere.rings = 12
	var oval := _mesh(parent, sphere, material, at)
	oval.scale = radii
	return oval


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
	material.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
	material.specular_mode = BaseMaterial3D.SPECULAR_TOON
	material.roughness = 0.56
	material.metallic = metallic
	return material
