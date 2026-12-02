class_name MenuMayoShow
extends SubViewportContainer

## Заставка главного меню: сосиска стоит под струями майонеза.
## Капли живут в кольцевом пуле фиксированного размера и сами исчезают,
## поэтому лужа выглядит одинаково и через минуту, и через час.

const POOL := 640
const MAYO_COLOR := Color(1.0, 0.97, 0.88)
const GRAVITY := 9.8
const NOZZLE_Y := 6.0
const TOP_CENTER := SausagePuppet.STAND_Y + SausagePuppet.SAUSAGE_LENGTH * 0.5 - SausagePuppet.SAUSAGE_RADIUS
const BOTTOM_CENTER := SausagePuppet.STAND_Y - SausagePuppet.SAUSAGE_LENGTH * 0.5 + SausagePuppet.SAUSAGE_RADIUS
## Капля ползёт чуть над поверхностью сосиски
const DRIP_RADIUS := SausagePuppet.SAUSAGE_RADIUS + 0.03
## Отвесные струи на макушку: [смещение по X, по Z, размах качания, скорость качания]
const HEAD_STREAMS := [
	[-0.06, 0.02, 0.1, 0.9],
	[0.07, -0.04, 0.08, 1.3],
]
## Наклонные струи в бока: [сторона, скорость качания]
const SIDE_STREAMS := [
	[-1.0, 0.8],
	[1.0, 1.1],
]
const PUDDLE_RATE := 60.0
const SPLASH_RATE := 16.0
const DRIP_RATE := 16.0
const CAP_RATE := 12.0

enum Kind { NONE, PUDDLE, SPLASH, DRIP, CAP }

var _sausage: SausagePuppet
var _blobs: MultiMesh
var _streams: Array[MeshInstance3D] = []
var _grin: Node3D
var _time := 0.0
var _next := 0
var _spawn_debt := PackedFloat32Array()

var _kind := PackedInt32Array()
var _pos := PackedVector3Array()
var _vel := PackedVector3Array()
## У потёка: x, z — направление вокруг оси, y — пройденный путь.
## У капли шапки — точка на сосиске в её локальных координатах.
var _path := PackedVector3Array()
var _age := PackedFloat32Array()
var _life := PackedFloat32Array()
var _size := PackedFloat32Array()


func _ready() -> void:
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	viewport.msaa_3d = Viewport.MSAA_2X
	add_child(viewport)
	_build_scene(viewport)
	_kind.resize(POOL)
	_age.resize(POOL)
	_life.resize(POOL)
	_size.resize(POOL)
	_pos.resize(POOL)
	_vel.resize(POOL)
	_path.resize(POOL)
	# Канал 0 — общая лужа, у каждой струи по три своих: брызги, потёки, шапка
	_spawn_debt.resize(1 + (HEAD_STREAMS.size() + SIDE_STREAMS.size()) * 3)
	# Прокручиваем пару секунд, чтобы лужа была на месте с первого кадра
	for step in 150:
		_step(1.0 / 60.0)


func _process(delta: float) -> void:
	if is_visible_in_tree():
		_step(minf(delta, 0.05))


func _step(delta: float) -> void:
	_time += delta
	_sausage.scale = Vector3(1.0 - 0.015 * sin(_time * 5.0), 1.0 + 0.02 * sin(_time * 5.0), 1.0)
	_sausage.rotation.y = 0.35 * sin(_time * 0.6)
	_sausage.rotation.z = 0.05 * sin(_time * 2.2)
	# Хихикает: улыбка подрагивает
	_grin.scale.y = 0.85 + 0.15 * absf(sin(_time * 9.0))
	_animate_streams(delta)
	_spawn(0, PUDDLE_RATE, delta, func() -> void:
		var angle := randf() * TAU
		var dir := Vector3(cos(angle), 0.0, sin(angle))
		_add(Kind.PUDDLE, dir * sqrt(randf()) * 0.95, dir * randf_range(0.03, 0.15), randf_range(2.5, 4.0), randf_range(0.18, 0.34)))
	for index in POOL:
		if _kind[index] != Kind.NONE:
			_update_blob(index, delta)


func _animate_streams(delta: float) -> void:
	for index in HEAD_STREAMS.size():
		var stream: Array = HEAD_STREAMS[index]
		var x: float = stream[0] + stream[2] * sin(_time * stream[3] + index)
		var z: float = stream[1] + stream[2] * 0.5 * cos(_time * stream[3] * 0.7 + index)
		var local := _sausage.transform.affine_inverse() * Vector3(x, 0.0, z)
		var flat := Vector2(local.x, local.z).limit_length(SausagePuppet.SAUSAGE_RADIUS * 0.85)
		var hit := _sausage.transform * _top_point(flat)
		_place_stream(index, Vector3(hit.x, NOZZLE_Y, hit.z), hit)
		var channel := 1 + index * 3
		_splash(channel, hit, delta)
		for drip in _take(channel + 1, DRIP_RATE * 0.5, delta):
			# Обходим лицо спереди, чтобы капли не закрывали улыбку
			var angle := (1.0 if randf() < 0.5 else -1.0) * randf_range(1.1, PI)
			var start := asin(clampf(flat.length() / SausagePuppet.SAUSAGE_RADIUS, 0.0, 1.0)) * DRIP_RADIUS
			var blob := _add(Kind.DRIP, hit, Vector3.ZERO, 4.0, randf_range(0.06, 0.085))
			_path[blob] = Vector3(sin(angle), start, cos(angle))
		for cap in _take(channel + 2, CAP_RATE * 0.5, delta):
			var spot := (flat + Vector2(randf_range(-0.08, 0.08), randf_range(-0.08, 0.08))).limit_length(SausagePuppet.SAUSAGE_RADIUS * 0.9)
			var blob := _add(Kind.CAP, Vector3.ZERO, Vector3.ZERO, randf_range(0.9, 1.4), randf_range(0.07, 0.1))
			_path[blob] = _top_point(spot)

	for side_index in SIDE_STREAMS.size():
		var stream: Array = SIDE_STREAMS[side_index]
		var index := HEAD_STREAMS.size() + side_index
		var side: float = stream[0]
		var speed: float = stream[1]
		var angle := side * (1.25 + 0.2 * sin(_time * speed + index))
		var height := 1.3 + 0.25 * sin(_time * speed * 0.8 + index * 2.0)
		var dir := Vector3(sin(angle), 0.0, cos(angle))
		var hit := _sausage.transform * (dir * SausagePuppet.SAUSAGE_RADIUS + Vector3.UP * height)
		var nozzle := Vector3(side * 2.0 + 0.15 * sin(_time * speed * 0.6), 4.2, 1.0)
		_place_stream(index, nozzle, hit)
		var channel := 1 + index * 3
		_splash(channel, hit, delta)
		var quarter := DRIP_RADIUS * PI * 0.5
		for drip in _take(channel + 1, DRIP_RATE * 0.5, delta):
			var flow := dir.rotated(Vector3.UP, randf_range(-0.25, 0.25))
			var blob := _add(Kind.DRIP, hit, Vector3.ZERO, 4.0, randf_range(0.06, 0.085))
			_path[blob] = Vector3(flow.x, quarter + TOP_CENTER - height, flow.z)
		for cap in _take(channel + 2, CAP_RATE * 0.5, delta):
			var spot := dir.rotated(Vector3.UP, randf_range(-0.35, 0.35))
			var blob := _add(Kind.CAP, Vector3.ZERO, Vector3.ZERO, randf_range(0.9, 1.4), randf_range(0.06, 0.09))
			_path[blob] = spot * SausagePuppet.SAUSAGE_RADIUS + Vector3.UP * (height + randf_range(-0.08, 0.08))


## Точка на макушке сосиски над смещением flat от оси
func _top_point(flat: Vector2) -> Vector3:
	var y := TOP_CENTER + sqrt(maxf(SausagePuppet.SAUSAGE_RADIUS ** 2 - flat.length_squared(), 0.0))
	return Vector3(flat.x, y, flat.y)


## Струя — цилиндр от носика до точки удара, толщина подрагивает
func _place_stream(index: int, from: Vector3, to: Vector3) -> void:
	var thick := 1.0 + 0.18 * sin(_time * 29.0 + index * 2.0)
	var axis := from - to
	var y := axis.normalized()
	var x := y.cross(Vector3.BACK).normalized()
	_streams[index].transform = Transform3D(Basis(x * thick, y * axis.length(), x.cross(y) * thick), (from + to) * 0.5)


func _splash(channel: int, hit: Vector3, delta: float) -> void:
	for splash in _take(channel, SPLASH_RATE * 0.5, delta):
		var angle := randf() * TAU
		var out := Vector3(cos(angle), 0.0, sin(angle)) * randf_range(0.5, 1.4)
		_add(Kind.SPLASH, hit + Vector3.UP * 0.03, out + Vector3.UP * randf_range(0.8, 2.0), 1.2, randf_range(0.035, 0.06))


## Сколько частиц выпустить за кадр при заданной частоте, дробный остаток копится
func _take(channel: int, rate: float, delta: float) -> int:
	_spawn_debt[channel] += rate * delta
	var count := floori(_spawn_debt[channel])
	_spawn_debt[channel] -= count
	return count


func _spawn(channel: int, rate: float, delta: float, spawner: Callable) -> void:
	for blob in _take(channel, rate, delta):
		spawner.call()


func _add_every(kind: Kind, at: Vector3, spread: float, life: float) -> void:
	if randf() < 0.3:
		var offset := Vector3(randf_range(-spread, spread), 0.0, randf_range(-spread, spread))
		_add(kind, Vector3(at.x, 0.0, at.z) + offset, offset * 0.6, life, randf_range(0.12, 0.22))


## Самая старая капля в пуле уступает место новой
func _add(kind: Kind, pos: Vector3, vel: Vector3, life: float, size: float) -> int:
	var index := _next
	_next = (_next + 1) % POOL
	_kind[index] = kind
	_pos[index] = pos
	_vel[index] = vel
	_age[index] = 0.0
	_life[index] = life
	_size[index] = size
	return index


func _update_blob(index: int, delta: float) -> void:
	var age := _age[index] + delta
	_age[index] = age
	var life := _life[index]
	if age >= life:
		_kind[index] = Kind.NONE
		_blobs.set_instance_transform(index, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
		return
	var size := _size[index]
	var pos := _pos[index]
	var shape := Vector3.ONE
	match _kind[index]:
		Kind.PUDDLE:
			var vel := _vel[index] * exp(-1.5 * delta)
			_vel[index] = vel
			pos += vel * delta
			size *= smoothstep(0.0, 0.35, age) * (1.0 - smoothstep(life - 1.0, life, age))
			pos.y = -0.04 * smoothstep(life - 1.0, life, age)
			shape = Vector3(1.0, 0.32, 1.0)
		Kind.SPLASH:
			var vel := _vel[index] + Vector3.DOWN * GRAVITY * delta
			_vel[index] = vel
			pos += vel * delta
			if pos.y <= 0.0 and vel.y < 0.0:
				_add_every(Kind.PUDDLE, pos, 0.02, 1.6)
				_age[index] = life
			shape = Vector3(1.0, 1.0 + 0.04 * vel.length(), 1.0)
		Kind.DRIP:
			var path := _path[index]
			path.y += (0.12 + 0.5 * age) * delta
			_path[index] = path
			var local := _drip_point(Vector3(path.x, 0.0, path.z), path.y)
			if local == Vector3.INF:
				# Сорвалась с низа сосиски и падает в лужу
				_add(Kind.SPLASH, pos, Vector3(path.x, 0.0, path.z) * 0.3, 1.0, size)
				_age[index] = life
			else:
				pos = _sausage.transform * local
			size *= smoothstep(0.0, 0.2, age)
			shape = Vector3(1.0, 1.35, 1.0)
		Kind.CAP:
			pos = _sausage.transform * _path[index]
			size *= smoothstep(0.0, 0.15, age) * (1.0 - smoothstep(life - 0.4, life, age))
			shape = Vector3.ONE * 0.8
	_pos[index] = pos
	_blobs.set_instance_transform(index, Transform3D(Basis.from_scale(shape * maxf(size, 0.0001)), pos))


## Точка на поверхности сосиски через distance по дуге от макушки вниз.
## INF — капля прошла нижнее закругление и отрывается.
func _drip_point(dir: Vector3, distance: float) -> Vector3:
	var quarter := DRIP_RADIUS * PI * 0.5
	if distance < quarter:
		var angle := distance / DRIP_RADIUS
		return Vector3(0.0, TOP_CENTER, 0.0) + dir * sin(angle) * DRIP_RADIUS + Vector3.UP * cos(angle) * DRIP_RADIUS
	distance -= quarter
	var side := TOP_CENTER - BOTTOM_CENTER
	if distance < side:
		return dir * DRIP_RADIUS + Vector3.UP * (TOP_CENTER - distance)
	distance -= side
	var angle := PI * 0.5 + distance / DRIP_RADIUS
	if angle > 2.3:
		return Vector3.INF
	return Vector3(0.0, BOTTOM_CENTER, 0.0) + dir * sin(angle) * DRIP_RADIUS + Vector3.UP * cos(angle) * DRIP_RADIUS


func _build_scene(viewport: SubViewport) -> void:
	# Уютный кухонный угол: стены в плитке сзади и по бокам, свет — лампой над сосиской
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("3a1d14")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("ffd3a6")
	env.ambient_light_energy = 0.45
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	viewport.add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50.0, -30.0, 0.0)
	sun.light_color = Color(1.0, 0.9, 0.76)
	sun.light_energy = 0.55
	viewport.add_child(sun)

	var lamp := OmniLight3D.new()
	lamp.position = Vector3(0.3, 3.0, 1.6)
	lamp.light_color = Color("ffd59a")
	lamp.light_energy = 2.4
	lamp.omni_range = 6.5
	lamp.omni_attenuation = 1.4
	viewport.add_child(lamp)

	var camera := Camera3D.new()
	camera.fov = 40.0
	viewport.add_child(camera)
	camera.look_at_from_position(Vector3(0.0, 1.5, 3.6), Vector3(0.0, 1.0, 0.0))

	var checks := Image.create(2, 2, false, Image.FORMAT_RGB8)
	checks.fill(Color("fff2df"))
	checks.set_pixel(0, 0, Color("d4523d"))
	checks.set_pixel(1, 1, Color("d4523d"))
	var cloth := _surface(checks, Vector3(24.0, 24.0, 1.0))
	cloth.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	_plane(viewport, Vector2(10.0, 10.0), PlaneMesh.FACE_Y, Transform3D(Basis.IDENTITY, Vector3(0.0, -0.005, 0.0)), cloth)

	var tile := Image.create(32, 32, true, Image.FORMAT_RGB8)
	tile.fill(Color("f3dcbc"))
	tile.fill_rect(Rect2i(0, 0, 32, 2), Color("b98c69"))
	tile.fill_rect(Rect2i(0, 0, 2, 32), Color("b98c69"))
	tile.generate_mipmaps()
	var wall := _surface(tile, Vector3(20.0, 14.0, 1.0))
	_plane(viewport, Vector2(8.0, 5.6), PlaneMesh.FACE_Z, Transform3D(Basis.IDENTITY, Vector3(0.0, 2.8, -2.0)), wall)
	for side in [-1.0, 1.0]:
		var turn := Basis(Vector3.UP, -side * PI * 0.5)
		_plane(viewport, Vector2(8.0, 5.6), PlaneMesh.FACE_Z, Transform3D(turn, Vector3(side * 2.4, 2.8, 1.6)), wall)

	_sausage = SausagePuppet.new("")
	viewport.add_child(_sausage)
	_sausage.apply_state([Vector3.ZERO, 0.0, 0.0, true])
	_build_face(_sausage.clear_face())

	var mayo := StandardMaterial3D.new()
	mayo.albedo_color = MAYO_COLOR
	mayo.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
	mayo.specular_mode = BaseMaterial3D.SPECULAR_TOON
	mayo.roughness = 0.2

	var blob_mesh := SphereMesh.new()
	blob_mesh.radius = 1.0
	blob_mesh.height = 2.0
	blob_mesh.radial_segments = 12
	blob_mesh.rings = 6
	_blobs = MultiMesh.new()
	_blobs.transform_format = MultiMesh.TRANSFORM_3D
	_blobs.mesh = blob_mesh
	_blobs.instance_count = POOL
	_blobs.custom_aabb = AABB(Vector3(-4.0, -1.0, -4.0), Vector3(8.0, 8.0, 8.0))
	for index in POOL:
		_blobs.set_instance_transform(index, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
	var blobs := MultiMeshInstance3D.new()
	blobs.multimesh = _blobs
	blobs.material_override = mayo
	viewport.add_child(blobs)

	var stream_mesh := CylinderMesh.new()
	stream_mesh.top_radius = 0.035
	stream_mesh.bottom_radius = 0.045
	stream_mesh.height = 1.0
	stream_mesh.radial_segments = 12
	stream_mesh.rings = 1
	for stream in HEAD_STREAMS.size() + SIDE_STREAMS.size():
		var node := MeshInstance3D.new()
		node.mesh = stream_mesh
		node.material_override = mayo
		viewport.add_child(node)
		_streams.append(node)


func _surface(image: Image, uv_scale: Vector3) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = ImageTexture.create_from_image(image)
	mat.uv1_scale = uv_scale
	mat.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
	mat.roughness = 0.8
	return mat


func _plane(parent: Node, size: Vector2, facing: PlaneMesh.Orientation, at: Transform3D, mat: Material) -> void:
	var mesh := PlaneMesh.new()
	mesh.size = size
	mesh.orientation = facing
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = mat
	node.transform = at
	parent.add_child(node)


## Блаженное лицо: глаза-дуги ^ ^, румянец и широкая улыбка «D»
func _build_face(model: Node3D) -> void:
	var line_mat := _flat(Color(0.12, 0.04, 0.03))
	for side in [-1.0, 1.0]:
		var arc := PackedVector2Array()
		for i in 9:
			var a := PI * i / 8.0
			arc.append(Vector2(0.09 * side + 0.06 * cos(a), 0.52 + 0.045 * sin(a)))
		for i in arc.size() - 1:
			var a := _face_point(arc[i], 0.0)
			var b := _face_point(arc[i + 1], 0.0)
			var capsule := CapsuleMesh.new()
			capsule.radius = 0.016
			capsule.height = a.distance_to(b) + 0.032
			capsule.radial_segments = 8
			capsule.rings = 2
			var y := (b - a).normalized()
			var x := y.cross(Vector3(a.x, 0.0, a.z).normalized()).normalized()
			_face_mesh(model, capsule, line_mat, Transform3D(Basis(x, y, x.cross(y)), (a + b) * 0.5))
		var blush := SphereMesh.new()
		blush.radius = 0.05
		blush.height = 0.1
		_face_mesh(model, blush, _flat(Color(1.0, 0.55, 0.58)), Transform3D(Basis.from_scale(Vector3(1.0, 0.6, 0.4)), Vector3(0.155 * side, 0.43, 0.15)))

	_grin = Node3D.new()
	_grin.position.y = 0.37
	model.add_child(_grin)
	var mouth := SurfaceTool.new()
	mouth.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 20:
		var a0 := PI * i / 20.0
		var a1 := PI * (i + 1) / 20.0
		mouth.add_vertex(_face_point(Vector2.ZERO, 0.01))
		mouth.add_vertex(_face_point(Vector2(0.115 * cos(a0), -0.1 * sin(a0)), 0.01))
		mouth.add_vertex(_face_point(Vector2(0.115 * cos(a1), -0.1 * sin(a1)), 0.01))
	_face_mesh(_grin, mouth.commit(), _flat(Color(0.35, 0.05, 0.08)), Transform3D.IDENTITY)
	var teeth := BoxMesh.new()
	teeth.size = Vector3(0.17, 0.024, 0.01)
	_face_mesh(_grin, teeth, _flat(Color.WHITE), Transform3D(Basis.IDENTITY, _face_point(Vector2(0.0, -0.013), 0.012)))
	var tongue := SphereMesh.new()
	tongue.radius = 0.05
	tongue.height = 0.1
	_face_mesh(_grin, tongue, _flat(Color(1.0, 0.42, 0.48)), Transform3D(Basis.from_scale(Vector3(1.0, 0.5, 0.3)), _face_point(Vector2(0.0, -0.072), 0.0)))


## Точка лица (x поперёк, y вдоль сосиски), прижатая к её поверхности
func _face_point(p: Vector2, lift: float) -> Vector3:
	return Vector3(p.x, p.y, sqrt(maxf(SausagePuppet.SAUSAGE_RADIUS ** 2 - p.x * p.x, 0.0)) + lift)


func _face_mesh(parent: Node3D, mesh: Mesh, mat: Material, at: Transform3D) -> void:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = mat
	node.transform = at
	parent.add_child(node)


func _flat(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat
