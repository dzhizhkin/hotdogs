extends Node3D

## Кат-сцена: мультяшная сосиска подбегает и запрыгивает в булочку,
## затем камера переходит на вид сверху и хот-дог поливают майонезом.
## Вся геометрия строится в коде, внешних ассетов нет.

signal finished

# Тайминги фаз, секунды
const RUN_END := 2.6
const CROUCH_END := 2.9
const JUMP_END := 3.6
const TOP_CUT := 4.6
const BOTTLE_IN_END := 5.3
const POUR_END := 8.4
const BOTTLE_OUT_END := 9.0
const HAPPY_END := 9.8
const FADE_START := 10.2
const END_TIME := 12.5

const RUN_FROM_X := -7.0
const JUMP_FROM_X := -2.4
const JUMP_HEIGHT := 1.6
const STAND_Y := 1.17
const LIE_POS := Vector3(0.0, 0.46, 0.0)
const SAUSAGE_RADIUS := 0.22
const SAUSAGE_LENGTH := 1.8
const BUN_LENGTH := 1.55
const STEP_RATE := 16.0

# Зигзаг майонеза вдоль сосиски (глаза на +X не заливаем)
const MAYO_X_FROM := -0.66
const MAYO_X_TO := 0.1
const MAYO_WAVES := 4.5
const MAYO_AMPLITUDE := 0.17
const MAYO_STEP := 0.022
const NOZZLE_HEIGHT := 1.1

const BLINKS := [1.2, 4.15, 6.3, 9.3, 9.75]

const OUTLINE_COLOR := Color(0.16, 0.07, 0.05)
const SAUSAGE_COLOR := Color(0.86, 0.34, 0.22)
const BUN_COLOR := Color(0.94, 0.68, 0.36)
const MAYO_COLOR := Color(1.0, 0.98, 0.93)

const GROUND_SHADER := """
shader_type spatial;
render_mode specular_disabled;

uniform vec3 color_a : source_color = vec3(0.85, 0.2, 0.18);
uniform vec3 color_b : source_color = vec3(0.97, 0.94, 0.88);
uniform float cell = 0.6;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 c = floor(world_pos.xz / cell);
	vec3 col = mix(color_a, color_b, mod(c.x + c.y, 2.0));
	// Вдали клетка сливается в средний цвет, чтобы не было муара
	float fade = smoothstep(12.0, 40.0, length(VERTEX));
	ALBEDO = mix(col, (color_a + color_b) * 0.5, fade);
	ROUGHNESS = 0.9;
}
"""

var _t := 0.0
var _done := false

var _camera: Camera3D
var _sausage: Node3D
var _eyes: Array[Node3D] = []
var _pupils: Array[MeshInstance3D] = []
var _legs: Array[Node3D] = []
var _arms: Array[Node3D] = []
var _limbs: Array[Node3D] = []
var _mouth: MeshInstance3D
var _bliss: Node3D
var _happy_eyes: Node3D
var _grin: Node3D
var _bun: Node3D
var _bottle: Node3D
var _bottle_body: MeshInstance3D
var _stream: MeshInstance3D
var _fade: ColorRect
var _title: Label

var _q_run: Quaternion
var _q_lie: Quaternion
var _last_step_sign := 1.0
var _pour_p := 0.0
var _last_blob := Vector3.INF

var _mayo_mat: StandardMaterial3D
var _blob_mesh: SphereMesh
var _puff_mesh: SphereMesh
var _puff_mat: StandardMaterial3D
var _shadow_mesh: CylinderMesh
var _shadow_mat: StandardMaterial3D
var _sausage_shadow: MeshInstance3D


func _ready() -> void:
	# Бег: лицом на 3/4 к камере, с наклоном вперёд
	_q_run = Quaternion(Vector3.BACK, -0.12) * Quaternion(Vector3.UP, deg_to_rad(50.0))
	# Лёжа: ось сосиски вдоль +X, лицо смотрит вверх
	_q_lie = Basis(Vector3(0, 0, 1), Vector3(1, 0, 0), Vector3(0, 1, 0)).get_rotation_quaternion()

	_mayo_mat = _toon(MAYO_COLOR, false)
	_mayo_mat.roughness = 0.2
	_blob_mesh = SphereMesh.new()
	_blob_mesh.radius = 0.055
	_blob_mesh.height = 0.11
	_puff_mesh = SphereMesh.new()
	_puff_mesh.radius = 0.1
	_puff_mesh.height = 0.2
	_puff_mat = _toon(Color(0.95, 0.93, 0.9), false)

	_build_environment()
	_build_table()
	_build_bun()
	_build_sausage()
	_build_bottle()
	_build_overlay()
	_update(0.0)


func _process(delta: float) -> void:
	if _done:
		return
	_t += delta
	_update(_t)
	if _t >= END_TIME:
		_finish()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_accept") or event.is_action_pressed("ui_cancel"):
		_finish()


func _finish() -> void:
	if _done:
		return
	_done = true
	finished.emit()
	# Запущена отдельно — проигрываем по кругу
	if get_tree().current_scene == self:
		get_tree().reload_current_scene.call_deferred()


func _update(t: float) -> void:
	_animate_sausage(t)
	_animate_sausage_shadow(t)
	_animate_bun(t)
	_animate_mayo(t)
	_animate_face(t)
	_animate_camera(t)
	_animate_overlay(t)


# --- Анимация ---

func _animate_sausage(t: float) -> void:
	if t < RUN_END:
		var phase := t * STEP_RATE
		var x := lerpf(RUN_FROM_X, JUMP_FROM_X, t / RUN_END)
		_sausage.position = Vector3(x, STAND_Y + absf(sin(phase)) * 0.16, 0.0)
		_sausage.quaternion = _q_run
		_set_squash(1.0 + 0.06 * cos(phase * 2.0))
		var swing := sin(phase) * 0.9
		_legs[0].rotation.x = swing
		_legs[1].rotation.x = -swing
		_arms[0].rotation.x = -swing
		_arms[1].rotation.x = swing
		# Шаг приходится на смену знака синуса — в этот момент нога касается земли
		var step_sign := signf(sin(phase))
		if step_sign != 0.0 and step_sign != _last_step_sign:
			_last_step_sign = step_sign
			_spawn_puff(_legs[0] if step_sign > 0.0 else _legs[1])
	elif t < CROUCH_END:
		var k := smoothstep(RUN_END, CROUCH_END, t)
		_sausage.position = Vector3(JUMP_FROM_X + 0.15 * k, STAND_Y - 0.3 * k, 0.0)
		_sausage.quaternion = _q_run
		_set_squash(1.0 - 0.25 * k)
		for leg in _legs:
			leg.rotation.x = 0.0
		for arm in _arms:
			arm.rotation.x = 1.0 * k
	elif t < JUMP_END:
		var s := (t - CROUCH_END) / (JUMP_END - CROUCH_END)
		var from := Vector3(JUMP_FROM_X + 0.15, STAND_Y - 0.3, 0.0)
		_sausage.position = from.lerp(LIE_POS, s) + Vector3.UP * 4.0 * JUMP_HEIGHT * s * (1.0 - s)
		_sausage.quaternion = _q_run.slerp(_q_lie, smoothstep(0.1, 0.85, s))
		_set_squash(lerpf(0.75, 1.0, minf(s * 6.0, 1.0)) + 0.25 * sin(PI * s))
		var tuck := 1.0 - smoothstep(0.3, 0.85, s)
		for limb in _limbs:
			limb.visible = tuck > 0.01
			limb.scale = Vector3.ONE * maxf(tuck, 0.01)
		for arm in _arms:
			arm.rotation.x = lerpf(1.0, -2.5, smoothstep(0.0, 0.3, s))
	else:
		var w := _landing_wobble(t)
		var h := 0.0
		if t > BOTTLE_OUT_END and t < HAPPY_END:
			var u := (t - BOTTLE_OUT_END) / (HAPPY_END - BOTTLE_OUT_END)
			h = sin(u * PI * 4.0) * 0.07 * (1.0 - u)
		# Щекотно: перекатывается с боку на бок и подрагивает от смеха
		var joy := _joy(t)
		var roll := (sin(t * 9.0) * 0.2 + sin(t * 23.0) * 0.05) * joy
		var yaw := sin(t * 6.3) * 0.07 * joy
		_sausage.position = LIE_POS + Vector3.UP * absf(sin(t * 22.0)) * 0.025 * joy
		_sausage.quaternion = Quaternion(Vector3.UP, yaw) * Quaternion(Vector3.RIGHT, roll) * _q_lie
		# Локальная Z лежащей сосиски смотрит вверх — по ней и сплющиваем
		_sausage.scale = Vector3(1.0 + w * 0.4 + h, 1.0 + w * 0.2 - h * 0.5, 1.0 - w + h)
		for limb in _limbs:
			limb.visible = false


func _animate_sausage_shadow(t: float) -> void:
	_sausage_shadow.visible = t < JUMP_END
	if not _sausage_shadow.visible:
		return
	# Пятно тянется вдоль проекции сосиски и сжимается с высотой
	var axis := _sausage.global_basis.y.normalized()
	var lowest := _sausage.position.y - absf(axis.y) * SAUSAGE_LENGTH * 0.5
	var fade := clampf(1.0 - lowest / 3.0, 0.4, 1.0)
	_sausage_shadow.position = Vector3(_sausage.position.x, 0.02, _sausage.position.z)
	_sausage_shadow.scale = Vector3(
		(0.3 + absf(axis.x) * SAUSAGE_LENGTH * 0.5) * fade,
		1.0,
		(0.3 + absf(axis.z) * SAUSAGE_LENGTH * 0.5) * fade)


func _joy(t: float) -> float:
	return smoothstep(BOTTLE_IN_END - 0.2, BOTTLE_IN_END + 0.3, t) * (1.0 - smoothstep(POUR_END + 0.6, HAPPY_END + 0.3, t))


func _set_squash(stretch: float) -> void:
	var side := 1.0 / sqrt(stretch)
	_sausage.scale = Vector3(side, stretch, side)


func _landing_wobble(t: float) -> float:
	if t < JUMP_END:
		return 0.0
	var tau := t - JUMP_END
	return 0.35 * exp(-5.0 * tau) * cos(18.0 * tau)


func _animate_bun(t: float) -> void:
	var w := _landing_wobble(t)
	_bun.scale = Vector3(1.0 + 0.08 * w, 1.0 - 0.25 * w, 1.0 + 0.12 * w)


func _animate_mayo(t: float) -> void:
	_bottle.visible = t >= TOP_CUT
	_stream.visible = false
	if t < TOP_CUT:
		return

	var nozzle_y := LIE_POS.y + SAUSAGE_RADIUS + NOZZLE_HEIGHT
	var start := _surface_point(0.0)
	start.y = nozzle_y
	var tilt := Vector3(-0.6, 0.0, 0.0)

	if t < BOTTLE_IN_END:
		var k := smoothstep(TOP_CUT, BOTTLE_IN_END, t)
		_bottle.position = (start + Vector3(-1.6, 1.8, -0.6)).lerp(start, k)
		_bottle_body.scale = Vector3.ONE
	elif t < POUR_END:
		var p := (t - BOTTLE_IN_END) / (POUR_END - BOTTLE_IN_END)
		_pour_to(p)
		var hit := _sausage.to_global(_lie_local(_surface_point(p)))
		var nozzle := Vector3(hit.x, nozzle_y, hit.z)
		_bottle.position = nozzle
		tilt.z = sin(t * 6.0) * 0.08
		var squeeze := 0.9 + 0.03 * sin(t * 9.0)
		_bottle_body.scale = Vector3(squeeze, 1.0, squeeze)
		_stream.visible = true
		_stream.position = (nozzle + hit) * 0.5
		var thick := 1.0 + 0.15 * sin(t * 31.0)
		_stream.scale = Vector3(thick, nozzle.y - hit.y, thick)
	else:
		_pour_to(1.0)
		var end := _surface_point(1.0)
		end.y = nozzle_y
		var k := smoothstep(POUR_END, BOTTLE_OUT_END, t)
		_bottle.position = end.lerp(end + Vector3(1.8, 1.8, -0.6), k * k)
		_bottle_body.scale = Vector3.ONE
	_bottle.rotation = tilt


func _surface_point(p: float) -> Vector3:
	var x := lerpf(MAYO_X_FROM, MAYO_X_TO, p)
	var z := sin(p * TAU * MAYO_WAVES) * MAYO_AMPLITUDE
	var y := LIE_POS.y + sqrt(maxf(SAUSAGE_RADIUS * SAUSAGE_RADIUS - z * z, 0.0))
	return Vector3(x, y, z)


# Точка на неподвижно лежащей сосиске → её локальные координаты,
# чтобы майонез держался на поверхности, пока она ёрзает
func _lie_local(point: Vector3) -> Vector3:
	return _q_lie.inverse() * (point - LIE_POS)


func _pour_to(p: float) -> void:
	while _pour_p < p:
		_pour_p = minf(_pour_p + 0.0015, p)
		var point := _surface_point(_pour_p)
		if point.distance_to(_last_blob) >= MAYO_STEP:
			_last_blob = point
			_spawn_blob(point)


func _spawn_blob(point: Vector3) -> void:
	var blob := MeshInstance3D.new()
	blob.mesh = _blob_mesh
	blob.material_override = _mayo_mat
	_sausage.add_child(blob)
	blob.position = _lie_local(point)
	blob.scale = Vector3.ONE * 0.01
	# Локальная Z сосиски — вертикаль, капля приплюснута по ней
	var size := randf_range(0.9, 1.15)
	var tween := blob.create_tween()
	tween.tween_property(blob, "scale", Vector3(size, size, size * 0.6), 0.14) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _spawn_puff(leg: Node3D) -> void:
	var puff := MeshInstance3D.new()
	puff.mesh = _puff_mesh
	puff.material_override = _puff_mat
	add_child(puff)
	var pos := leg.to_global(Vector3(0.0, -0.38, 0.0))
	pos.y = 0.06
	puff.position = pos
	puff.scale = Vector3.ONE * 0.3
	var tween := puff.create_tween()
	tween.tween_property(puff, "scale", Vector3.ONE * 1.5, 0.3).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(puff, "position", pos + Vector3(-0.35, 0.15, 0.0), 0.55)
	tween.tween_property(puff, "scale", Vector3.ONE * 0.01, 0.25)
	tween.tween_callback(puff.queue_free)


func _animate_face(t: float) -> void:
	var closed := false
	for b: float in BLINKS:
		if t >= b and t < b + 0.13:
			closed = true
	# От удовольствия глаза закрываются и превращаются в дуги ^ ^
	var joy := _joy(t)
	var laugh := absf(sin(t * 22.0))
	for eye in _eyes:
		eye.visible = joy < 0.5
		eye.scale = Vector3(1.0, 0.12 if closed else maxf(1.0 - 2.0 * joy, 0.05), 1.0)
	_happy_eyes.visible = joy >= 0.5
	_bliss.visible = joy > 0.0

	# Куда смотрят зрачки: на булочку, потом в камеру, потом на бутылку
	var target := _camera.global_position
	if t < RUN_END + 0.3:
		target = Vector3(0.0, 0.5, 0.0)
	elif t >= TOP_CUT and t < BOTTLE_OUT_END:
		target = _bottle.global_position
	var to_local := _sausage.global_basis.inverse()
	for i in _eyes.size():
		var dir := (to_local * (target - _eyes[i].global_position)).normalized()
		dir.z = maxf(dir.z, 0.0) + 0.9
		_pupils[i].position = dir.normalized() * 0.065

	# Круглый рот сменяется широкой улыбкой, которая подрагивает от смеха
	_mouth.visible = joy < 0.3
	_mouth.scale = Vector3(1.3, 0.9, 0.5) * maxf(1.0 - joy / 0.3, 0.01)
	var grin := clampf((joy - 0.3) / 0.7, 0.0, 1.0)
	_grin.visible = grin > 0.0
	_grin.scale = Vector3(1.0, maxf(grin * (0.7 + 0.3 * laugh), 0.01), 1.0)


func _animate_camera(t: float) -> void:
	var pos: Vector3
	var look: Vector3
	if t < TOP_CUT:
		# Вид сбоку: камера едет за сосиской и плавно перекадрируется на булочку
		var run_x := lerpf(RUN_FROM_X, JUMP_FROM_X, minf(t / RUN_END, 1.0))
		var frame_x := lerpf(run_x, -0.9, smoothstep(RUN_END - 1.2, JUMP_END, t))
		var push := smoothstep(JUMP_END, TOP_CUT, t)
		pos = Vector3(frame_x + 0.2 * push, 1.7 - 0.2 * push, 6.2 - 1.2 * push)
		look = Vector3(frame_x + 0.4 + 0.3 * push, 0.9 - 0.2 * push, 0.0)
	else:
		# Вид сверху с лёгким наездом
		var k := smoothstep(TOP_CUT, FADE_START, t)
		pos = Vector3(-0.05, 3.0 - 0.4 * k, 0.85 - 0.1 * k)
		look = Vector3(-0.05, 0.45, 0.0)
	if t >= JUMP_END and t < TOP_CUT:
		var shake := 0.1 * exp(-9.0 * (t - JUMP_END))
		pos += Vector3(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0), 0.0) * shake
	_camera.look_at_from_position(pos, look, Vector3.UP)


func _animate_overlay(t: float) -> void:
	var alpha := 1.0 - smoothstep(0.0, 0.5, t)
	alpha = maxf(alpha, smoothstep(FADE_START, FADE_START + 0.7, t))
	_fade.color.a = alpha
	_title.modulate.a = smoothstep(FADE_START + 0.5, FADE_START + 1.0, t)


# --- Построение сцены ---

func _build_environment() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.36, 0.6, 0.92)
	sky_mat.sky_horizon_color = Color(0.86, 0.9, 0.95)
	sky_mat.ground_horizon_color = Color(0.86, 0.9, 0.95)
	sky_mat.ground_bottom_color = Color(0.5, 0.45, 0.4)
	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.8
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC

	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55.0, -35.0, 0.0)
	sun.light_color = Color(1.0, 0.95, 0.85)
	sun.light_energy = 1.2
	# Настоящие тени в Mobile рябят на скатерти, вместо них мультяшные пятна
	sun.shadow_enabled = false
	add_child(sun)

	_camera = Camera3D.new()
	_camera.fov = 45.0
	add_child(_camera)
	_camera.current = true


func _build_table() -> void:
	var shader := Shader.new()
	shader.code = GROUND_SHADER
	var cloth_mat := ShaderMaterial.new()
	cloth_mat.shader = shader
	var cloth := PlaneMesh.new()
	cloth.size = Vector2(200.0, 200.0)
	_mesh(self, cloth, cloth_mat)

	var plate := CylinderMesh.new()
	plate.top_radius = 1.4
	plate.bottom_radius = 1.25
	plate.height = 0.06
	var plate_node := _mesh(self, plate, _toon(Color(0.98, 0.98, 1.0)), Vector3(0.0, 0.03, 0.0))
	plate_node.scale = Vector3(1.0, 1.0, 0.6)

	_shadow_mesh = CylinderMesh.new()
	_shadow_mesh.top_radius = 1.0
	_shadow_mesh.bottom_radius = 1.0
	_shadow_mesh.height = 0.002
	_shadow_mat = StandardMaterial3D.new()
	_shadow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_shadow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_shadow_mat.albedo_color = Color(0.2, 0.02, 0.02, 0.6)
	# Тень под тарелкой и под булочкой на тарелке
	_shadow(self, Vector3(0.1, 0.01, 0.06), Vector3(1.45, 1.0, 0.87))
	_shadow(self, Vector3(0.08, 0.062, 0.05), Vector3(0.98, 1.0, 0.5))
	_sausage_shadow = _shadow(self, Vector3.ZERO, Vector3.ONE)


func _build_bun() -> void:
	_bun = Node3D.new()
	_bun.position = Vector3(0.0, 0.04, 0.0)
	add_child(_bun)
	var mat := _toon(BUN_COLOR)

	# Капсулы повёрнуты вдоль X: локальная X капсулы смотрит вверх
	var half := CapsuleMesh.new()
	half.radius = 0.26
	half.height = BUN_LENGTH
	for side in [-1.0, 1.0]:
		var node := _mesh(_bun, half, mat, Vector3(0.0, 0.3, 0.25 * side))
		node.rotation.z = PI * 0.5

	var bottom := CapsuleMesh.new()
	bottom.radius = 0.3
	bottom.height = BUN_LENGTH
	var bottom_node := _mesh(_bun, bottom, mat, Vector3(0.0, 0.15, 0.0))
	bottom_node.rotation.z = PI * 0.5
	bottom_node.scale = Vector3(0.5, 1.0, 1.4)


func _build_sausage() -> void:
	_sausage = Node3D.new()
	add_child(_sausage)

	var body := CapsuleMesh.new()
	body.radius = SAUSAGE_RADIUS
	body.height = SAUSAGE_LENGTH
	_mesh(_sausage, body, _toon(SAUSAGE_COLOR))

	var white := _toon(Color.WHITE, false)
	var black := _toon(Color(0.05, 0.03, 0.03), false)

	var eye_mesh := _sphere(0.095)
	var pupil_mesh := _sphere(0.05)
	var glint_mesh := _sphere(0.018)
	for side in [-1.0, 1.0]:
		var eye := Node3D.new()
		eye.position = Vector3(0.09 * side, 0.55, 0.17)
		_sausage.add_child(eye)
		_mesh(eye, eye_mesh, white)
		var pupil := _mesh(eye, pupil_mesh, black)
		_mesh(pupil, glint_mesh, white, Vector3(0.015, 0.02, 0.035))
		_eyes.append(eye)
		_pupils.append(pupil)

	var mouth_mat := _toon(Color(0.35, 0.05, 0.08), false)
	_mouth = _mesh(_sausage, _sphere(0.055), mouth_mat, Vector3(0.0, 0.33, 0.21))

	# Блаженное лицо на время полива: глаза-дуги ^ ^, румянец и широкая улыбка
	_bliss = Node3D.new()
	_sausage.add_child(_bliss)
	var blush_mat := _toon(Color(1.0, 0.5, 0.55), false)
	var blush_mesh := _sphere(0.05)
	for side in [-1.0, 1.0]:
		var blush := _mesh(_bliss, blush_mesh, blush_mat, Vector3(0.155 * side, 0.43, 0.15))
		blush.scale = Vector3(1.0, 0.6, 0.4)

	_happy_eyes = Node3D.new()
	_sausage.add_child(_happy_eyes)
	var line_mat := _toon(Color(0.12, 0.04, 0.03), false)
	for side in [-1.0, 1.0]:
		var arc := PackedVector2Array()
		for i in 9:
			var a := PI * i / 8.0
			arc.append(Vector2(0.09 * side + 0.065 * cos(a), 0.52 + 0.05 * sin(a)))
		_face_tube(_happy_eyes, arc, 0.016, line_mat)

	# Улыбка в форме «D»: прямой верх, круглый низ; масштабом по Y открывается от смеха
	_grin = Node3D.new()
	_grin.position = Vector3(0.0, 0.37, 0.0)
	_sausage.add_child(_grin)
	_mesh(_grin, _face_half_disc(0.115, 0.1, 0.01), _flat(Color(0.35, 0.05, 0.08)))
	var teeth := PackedVector2Array([Vector2(-0.085, -0.013), Vector2(0.085, -0.013)])
	_mesh(_grin, _face_ribbon(teeth, 0.024, 0.016), _flat(Color.WHITE))
	var tongue := _mesh(_grin, _sphere(0.05), _flat(Color(1.0, 0.42, 0.48)), _face_point(Vector2(0.0, -0.072), 0.0))
	tongue.scale = Vector3(1.0, 0.5, 0.3)

	var limb_mat := _toon(SAUSAGE_COLOR.darkened(0.15))
	var glove_mat := _toon(Color.WHITE)

	var leg_mesh := CapsuleMesh.new()
	leg_mesh.radius = 0.04
	leg_mesh.height = 0.4
	var shoe_mesh := _sphere(0.07)
	for side in [-1.0, 1.0]:
		var leg := Node3D.new()
		leg.position = Vector3(0.09 * side, -0.75, 0.0)
		_sausage.add_child(leg)
		_mesh(leg, leg_mesh, limb_mat, Vector3(0.0, -0.18, 0.0))
		var shoe := _mesh(leg, shoe_mesh, glove_mat, Vector3(0.0, -0.38, 0.04))
		shoe.scale = Vector3(1.0, 0.6, 1.5)
		_legs.append(leg)

	var arm_mesh := CapsuleMesh.new()
	arm_mesh.radius = 0.035
	arm_mesh.height = 0.35
	var hand_mesh := _sphere(0.06)
	for side in [-1.0, 1.0]:
		var arm := Node3D.new()
		arm.position = Vector3(0.21 * side, -0.05, 0.0)
		arm.rotation.z = 0.5 * side
		_sausage.add_child(arm)
		_mesh(arm, arm_mesh, limb_mat, Vector3(0.0, -0.15, 0.0))
		_mesh(arm, hand_mesh, glove_mat, Vector3(0.0, -0.33, 0.0))
		_arms.append(arm)

	_limbs.append_array(_legs)
	_limbs.append_array(_arms)


func _build_bottle() -> void:
	# Начало координат бутылки — кончик носика
	_bottle = Node3D.new()
	_bottle.visible = false
	add_child(_bottle)
	var red := _toon(Color(0.88, 0.16, 0.14))

	var nozzle := CylinderMesh.new()
	nozzle.top_radius = 0.055
	nozzle.bottom_radius = 0.012
	nozzle.height = 0.16
	_mesh(_bottle, nozzle, red, Vector3(0.0, 0.08, 0.0))

	var cap := CylinderMesh.new()
	cap.top_radius = 0.13
	cap.bottom_radius = 0.13
	cap.height = 0.12
	_mesh(_bottle, cap, red, Vector3(0.0, 0.22, 0.0))

	var body := CylinderMesh.new()
	body.top_radius = 0.2
	body.bottom_radius = 0.2
	body.height = 0.75
	_bottle_body = _mesh(_bottle, body, _toon(Color(0.98, 0.96, 0.88)), Vector3(0.0, 0.655, 0.0))

	var band := CylinderMesh.new()
	band.top_radius = 0.205
	band.bottom_radius = 0.205
	band.height = 0.2
	_mesh(_bottle_body, band, _toon(Color(0.98, 0.78, 0.2), false), Vector3(0.0, -0.05, 0.0))

	var stream := CylinderMesh.new()
	stream.top_radius = 0.024
	stream.bottom_radius = 0.024
	stream.height = 1.0
	_stream = _mesh(self, stream, _mayo_mat)
	_stream.visible = false
	_stream.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Бутылка висит у самой камеры, её размытая тень только шумит на скатерти
	for part in _bottle.find_children("*", "MeshInstance3D", true, false):
		(part as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _build_overlay() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)

	_fade = ColorRect.new()
	_fade.color = Color.BLACK
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(_fade)

	_title = Label.new()
	_title.text = "Хот-дог готов!"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title.set_anchors_preset(Control.PRESET_FULL_RECT)
	_title.add_theme_font_size_override("font_size", 72)
	_title.add_theme_color_override("font_color", Color(1.0, 0.85, 0.45))
	_title.modulate.a = 0.0
	layer.add_child(_title)

	var hint := Label.new()
	hint.text = "Enter — пропустить"
	hint.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	hint.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	hint.grow_vertical = Control.GROW_DIRECTION_BEGIN
	hint.position -= Vector2(16.0, 12.0)
	hint.modulate.a = 0.6
	layer.add_child(hint)


# --- Хелперы ---

func _toon(color: Color, outline := true) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
	mat.specular_mode = BaseMaterial3D.SPECULAR_TOON
	mat.roughness = 0.55
	if outline:
		var line := StandardMaterial3D.new()
		line.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		line.albedo_color = OUTLINE_COLOR
		line.cull_mode = BaseMaterial3D.CULL_FRONT
		line.grow = true
		line.grow_amount = 0.018
		mat.next_pass = line
	return mat


func _shadow(parent: Node3D, pos: Vector3, size: Vector3) -> MeshInstance3D:
	var node := _mesh(parent, _shadow_mesh, _shadow_mat, pos)
	node.scale = size
	return node


func _flat(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat


# Точка лица (x поперёк, y вдоль сосиски), прижатая к её цилиндрической поверхности
func _face_point(p: Vector2, lift: float) -> Vector3:
	return Vector3(p.x, p.y, sqrt(maxf(SAUSAGE_RADIUS * SAUSAGE_RADIUS - p.x * p.x, 0.0)) + lift)


# Лента заданной ширины вдоль ломаной, лежащая на поверхности сосиски
func _face_ribbon(points: PackedVector2Array, width: float, lift: float) -> ArrayMesh:
	# Дробим на короткие отрезки, иначе плоские куски проваливаются под изогнутую кожу
	var dense := PackedVector2Array()
	for i in points.size() - 1:
		var steps := maxi(ceili(points[i].distance_to(points[i + 1]) / 0.008), 1)
		for s in steps:
			dense.append(points[i].lerp(points[i + 1], float(s) / steps))
	dense.append(points[points.size() - 1])

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.BACK)
	for i in dense.size() - 1:
		var a := dense[i]
		var b := dense[i + 1]
		var n := (b - a).normalized().orthogonal() * width * 0.5
		var quad: Array[Vector3] = [
			_face_point(a + n, lift), _face_point(a - n, lift),
			_face_point(b + n, lift), _face_point(b - n, lift),
		]
		# Обе стороны треугольников, чтобы ничего не отсекалось
		for idx in [0, 1, 2, 2, 1, 3, 0, 2, 1, 2, 3, 1]:
			st.add_vertex(quad[idx])
	return st.commit()


# Плавная линия из перекрывающихся капсул, лежащих на поверхности сосиски
func _face_tube(parent: Node3D, points: PackedVector2Array, radius: float, mat: Material) -> void:
	for i in points.size() - 1:
		var a := _face_point(points[i], 0.0)
		var b := _face_point(points[i + 1], 0.0)
		var capsule := CapsuleMesh.new()
		capsule.radius = radius
		capsule.height = a.distance_to(b) + radius * 2.0
		capsule.radial_segments = 12
		capsule.rings = 2
		var node := _mesh(parent, capsule, mat, (a + b) * 0.5)
		var y := (b - a).normalized()
		var z := Vector3(node.position.x, 0.0, node.position.z).normalized()
		var x := y.cross(z).normalized()
		node.basis = Basis(x, y, x.cross(y))


# Полуэллипс с прямым верхним краем на y = 0
func _face_half_disc(rx: float, ry: float, lift: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.BACK)
	var center := _face_point(Vector2.ZERO, lift)
	var steps := 20
	for i in steps:
		var a0 := PI * i / steps
		var a1 := PI * (i + 1) / steps
		st.add_vertex(center)
		st.add_vertex(_face_point(Vector2(rx * cos(a0), -ry * sin(a0)), lift))
		st.add_vertex(_face_point(Vector2(rx * cos(a1), -ry * sin(a1)), lift))
	return st.commit()


func _sphere(radius: float) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	return mesh


func _mesh(parent: Node3D, mesh: Mesh, mat: Material, pos := Vector3.ZERO) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = mat
	node.position = pos
	parent.add_child(node)
	return node
