class_name SausagePuppet
extends Node3D

## Сосиска соперника с именем над головой.
## Положение приходит по сети ~20 раз в секунду, между пакетами сглаживаем.

signal footfall(feet_position: Vector3, heading: float, side: float, landing: bool)

const STAND_Y := 1.17
const SAUSAGE_RADIUS := 0.22
const SAUSAGE_LENGTH := 1.8
const STEP_RATE := 16.0
const OUTLINE := preload("res://scripts/toon_outline.tres")
const FRY_SHELL := preload("res://scripts/fry_shell.tres")
const SAUSAGE_COLOR := Color(0.86, 0.34, 0.22)

## Точка под ногами по последнему пакету
var feet := Vector3.ZERO
var displayed_msec := 0.0

var _sample_msec := 0
var _heading := 0.0
var _pace := 0.0
var _on_floor := true
var _phase := 0.0
var _contact_pending := false
var _landing_pending := false
var _has_state := false
var _shove_pose_left := 0.0
var _shove_direction := Vector3.ZERO

var _model: Node3D
var _face: Array[Node3D] = []
var _legs: Array[Node3D] = []
var _arms: Array[Node3D] = []
var _label: Label3D
var _skin: StandardMaterial3D
var _limbs: StandardMaterial3D
var _fry_shell_meshes: Array[MeshInstance3D] = []
var _fry_protected := false


func _init(nick: String, color := SAUSAGE_COLOR) -> void:
	_build(color)
	_label.text = nick


func set_nick(nick: String) -> void:
	_label.text = nick


func character_model() -> Node3D:
	return _model


func set_fry_protected(protected: bool) -> void:
	if _fry_protected == protected:
		return
	_fry_protected = protected
	apply_fry_shell(_fry_shell_meshes, protected)


static func fry_shell_meshes(model: Node3D, skin: Material, limbs: Material) -> Array[MeshInstance3D]:
	var meshes: Array[MeshInstance3D] = []
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if mesh.material_override == skin or mesh.material_override == limbs:
			meshes.append(mesh)
	return meshes


static func apply_fry_shell(meshes: Array[MeshInstance3D], protected: bool) -> void:
	for mesh in meshes:
		mesh.material_overlay = FRY_SHELL if protected else null


## Прячет обычные глаза и рот и отдаёт модель, чтобы нарисовать на ней другое лицо
func clear_face() -> Node3D:
	for node in _face:
		node.hide()
	return _model


func show_shoulder_windup(direction: Vector3) -> void:
	_shove_direction = direction
	_shove_pose_left = RaceShoulderChecks.WINDUP_TIME + RaceShoulderChecks.FOLLOW_THROUGH_TIME


static func animate_shove(model: Node3D, arms: Array[Node3D], direction: Vector3, time_left: float) -> void:
	var follow_through := RaceShoulderChecks.FOLLOW_THROUGH_TIME
	var elapsed := RaceShoulderChecks.WINDUP_TIME + follow_through - time_left
	var weight := minf(smoothstep(0.0, 0.08, elapsed), smoothstep(0.0, 0.12, time_left))
	var thrust := smoothstep(0.07, follow_through, time_left) * (1.0 - smoothstep(follow_through, follow_through + 0.08, time_left))
	if weight > 0.0:
		var heading := atan2(direction.x, direction.z)
		var lean := lerpf(-0.12, 0.32, thrust)
		var pose := Quaternion(Vector3.UP, heading) * Quaternion(Vector3.RIGHT, lean)
		model.quaternion = model.quaternion.slerp(pose, weight)
		model.position += direction * (0.28 * thrust * weight)
	for index in arms.size():
		var arm := arms[index]
		var side := -1.0 if index == 0 else 1.0
		arm.rotation.x = lerpf(arm.rotation.x, lerpf(0.62, -1.72, thrust), weight)
		arm.rotation.z = side * lerpf(0.5, 0.12, weight * thrust)
		arm.scale.y = 1.0 + 0.35 * weight * thrust


## state: [позиция ног, курс, темп бега, на земле]
func apply_state(state: Array) -> void:
	if state.size() < 4:
		return
	_landing_pending = _landing_pending or (_has_state and not _on_floor and state[3] and feet.distance_squared_to(state[0]) < 4.0)
	feet = state[0]
	_heading = state[1]
	_pace = state[2]
	_on_floor = state[3]
	_sample_msec = state[6] if state.size() >= 7 else 0
	if not _has_state:
		_has_state = true
		position = feet
		displayed_msec = _sample_msec
	visible = true


func _process(delta: float) -> void:
	if not _has_state:
		visible = false
		return
	var k := 1.0 - exp(-15.0 * delta)
	# Возрождение — прыжок через полкарты, его не сглаживаем
	if position.distance_to(feet) > 4.0:
		position = feet
		displayed_msec = _sample_msec
	else:
		position = position.lerp(feet, k)
		displayed_msec = lerpf(displayed_msec, _sample_msec, k)
	var amount := minf(_pace, 1.0) if _on_floor else 0.0
	var previous_step := floori(_phase / PI)
	_phase += delta * STEP_RATE * minf(_pace, 1.3)

	if _on_floor and _pace > 0.15 and previous_step != floori(_phase / PI):
		_contact_pending = true

	_model.position = Vector3.UP * (STAND_Y + absf(sin(_phase)) * 0.16 * amount)
	var target := Quaternion(Vector3.UP, _heading) * Quaternion(Vector3.RIGHT, 0.15 * minf(_pace, 1.0))
	_shove_pose_left = maxf(0.0, _shove_pose_left - delta)
	_label.modulate = Color("#ffd584") if _shove_pose_left > RaceShoulderChecks.FOLLOW_THROUGH_TIME else Color.WHITE
	_model.quaternion = _model.quaternion.slerp(target, k)
	if _on_floor:
		var swing := sin(_phase) * 0.9 * amount
		_legs[0].rotation.x = swing
		_legs[1].rotation.x = -swing
		_arms[0].rotation.x = -swing
		_arms[1].rotation.x = swing
	else:
		_legs[0].rotation.x = 0.4
		_legs[1].rotation.x = -0.4
		for arm in _arms:
			arm.rotation.x = -2.2
	animate_shove(_model, _arms, _shove_direction, _shove_pose_left)


func _physics_process(_delta: float) -> void:
	if _on_floor and (_contact_pending or _landing_pending):
		var side := 0.0 if _landing_pending else (-1.0 if floori(_phase / PI) % 2 == 0 else 1.0)
		footfall.emit(global_position, _heading, side, _landing_pending)
	_contact_pending = false
	_landing_pending = false


static func add_grill_marks(model: Node3D) -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for mark in 3:
		for step in 14:
			for corner: Vector2 in [Vector2(0, -1), Vector2(1, -1), Vector2(1, 1), Vector2(0, -1), Vector2(1, 1), Vector2(0, 1)]:
				var t := (step + corner.x) / 14.0
				var angle := lerpf(-1.05, 1.05, t) + 0.11 * sin(mark * 2.4)
				var width := 0.028 * sin(PI * t)
				var y := 0.33 - 0.24 * mark + 0.12 * t + corner.y * width
				var radial := Vector3(sin(angle), 0.0, -cos(angle))
				surface.set_normal(radial)
				surface.add_vertex(radial * (SAUSAGE_RADIUS + 0.003) + Vector3.UP * y)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("b44e35")
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 0.94
	var markings := MeshInstance3D.new()
	markings.mesh = surface.commit()
	markings.material_override = mat
	model.add_child(markings)


func _build(color: Color) -> void:
	_model = Node3D.new()
	add_child(_model)

	var body := CapsuleMesh.new()
	body.radius = SAUSAGE_RADIUS
	body.height = SAUSAGE_LENGTH
	body.radial_segments = 24
	body.rings = 8
	_skin = _toon(color)
	_mesh(_model, body, _skin)
	add_grill_marks(_model)

	var white := _toon(Color.WHITE, false)
	var black := _toon(Color(0.05, 0.03, 0.03), false)
	var eye_mesh := _sphere(0.095)
	var pupil_mesh := _sphere(0.05)
	for side in [-1.0, 1.0]:
		var eye := _mesh(_model, eye_mesh, white, Vector3(0.09 * side, 0.55, 0.17))
		_mesh(eye, pupil_mesh, black, Vector3(0.0, 0.0, 0.065))
		_face.append(eye)
	var mouth := _mesh(_model, _sphere(0.055), _toon(Color(0.35, 0.05, 0.08), false), Vector3(0.0, 0.33, 0.21))
	mouth.scale = Vector3(1.3, 0.9, 0.5)
	_face.append(mouth)

	_limbs = _toon(color.darkened(0.15))
	var glove_mat := _toon(Color.WHITE)
	var leg_mesh := CapsuleMesh.new()
	leg_mesh.radius = 0.04
	leg_mesh.height = 0.4
	leg_mesh.radial_segments = 16
	leg_mesh.rings = 4
	var shoe_mesh := _sphere(0.07)
	for side in [-1.0, 1.0]:
		var leg := Node3D.new()
		leg.position = Vector3(0.09 * side, -0.75, 0.0)
		_model.add_child(leg)
		_mesh(leg, leg_mesh, _limbs, Vector3(0.0, -0.18, 0.0))
		_mesh(leg, shoe_mesh, glove_mat, Vector3(0.0, -0.38, 0.04)).scale = Vector3(1.0, 0.6, 1.5)
		_legs.append(leg)

	var arm_mesh := CapsuleMesh.new()
	arm_mesh.radius = 0.035
	arm_mesh.height = 0.35
	arm_mesh.radial_segments = 16
	arm_mesh.rings = 4
	var hand_mesh := _sphere(0.06)
	for side in [-1.0, 1.0]:
		var arm := Node3D.new()
		arm.position = Vector3(0.21 * side, -0.05, 0.0)
		arm.rotation.z = 0.5 * side
		_model.add_child(arm)
		_mesh(arm, arm_mesh, _limbs, Vector3(0.0, -0.15, 0.0))
		_mesh(arm, hand_mesh, glove_mat, Vector3(0.0, -0.33, 0.0))
		_arms.append(arm)

	_fry_shell_meshes = fry_shell_meshes(_model, _skin, _limbs)

	_label = Label3D.new()
	_label.position.y = STAND_Y + SAUSAGE_LENGTH * 0.5 + 0.45
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.fixed_size = true
	_label.pixel_size = 0.0012
	_label.font_size = 28
	_label.outline_size = 8
	_label.outline_modulate = Color(0.2, 0.05, 0.03)
	add_child(_label)


func _toon(color: Color, outline := true) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
	mat.specular_mode = BaseMaterial3D.SPECULAR_TOON
	mat.roughness = 0.55
	if outline:
		mat.next_pass = OUTLINE
	return mat


func _sphere(radius: float) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 16
	mesh.rings = 8
	return mesh


func _mesh(parent: Node3D, mesh: Mesh, mat: Material, pos := Vector3.ZERO) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = mat
	node.position = pos
	parent.add_child(node)
	return node
