class_name RaceTrack
extends Node3D

## Трасса собирается по общему зерну генерации. У каждого участка свои координаты и направление.

enum Obstacle { STAIRS, STAGGERED, SPINNER, DISCS }
enum Layout { RACE, ROOM, FRY_ARENA, HANDS_ARENA }

class JumpRun:
	var edges := PackedVector2Array()
	var lane_scale := 1.0
	var lane_end: float

class Spinner:
	var arm: Node3D
	var phase: float
	var speed: float

	func angle_at(time: float) -> float:
		return phase + time * speed

class KetchupJet:
	var nozzle: Node3D
	var stream: Node3D
	var warning: StandardMaterial3D
	var phase: float

	func cycle_at(time: float) -> float:
		return fposmod(time + phase, JET_PERIOD)

	func height_at(cycle: float) -> float:
		var elapsed := cycle - JET_WARNING_TIME
		return JET_HEIGHT * smoothstep(0.0, 0.14, elapsed) * (1.0 - smoothstep(0.50, 0.78, elapsed))

class DiscCrossing:
	var takeoff_x: float
	var landing_x: float
	var bodies: Array[AnimatableBody3D] = []
	var centers: Array[Vector3] = []
	var phase: float
	var speed: float
	var amplitude: float

	func center_at(index: int, time: float) -> Vector3:
		var offset := sin(time * speed + phase + index * PI) * amplitude
		return centers[index] + Vector3(0.0, 0.0, offset)

class Leg:
	var frame := Node3D.new()
	var length: float
	var start_distance: float
	var top: float
	var oil_run := Vector2.ZERO
	var ketchup_jets: Array[KetchupJet] = []
	var jump_runs: Array[JumpRun] = []
	var crossings: Array[DiscCrossing] = []
	var checkpoints := PackedVector3Array()

const WIDTH := 8.0
const THICKNESS := 0.6
const FALL_Y := -8.0
const TABLE_EDGE := -8.0
const SPAWN_X := 4.0
const TURN_APPROACH := 5.1
# Хорда шириной с дорожку. На самом крутом повороте обе хорды ещё разделены дугой.
const JOIN_DISTANCE := WIDTH * 0.5
const TURN_RADIUS := sqrt(JOIN_DISTANCE ** 2 + (WIDTH * 0.5) ** 2)
const FRY_RADIUS := 13.5
const FRY_SPAWN_RADIUS := 10.0

# Вращающаяся палка на пицце
const PIZZA_RADIUS := 5.5
const SPINNER_LENGTH := 10.0
const SPINNER_RADIUS := 0.35
const SPINNER_HEIGHT := 0.6
const SPINNER_PUSH := 7.0

# Лаймы, которые ездят поперёк трассы
const DISC_RADIUS := 2.0

const OIL_RADII := Vector2(1.65, 1.83)
const JET_RADIUS := 1.5
const JET_PERIOD := 3.1
const JET_WARNING_TIME := 0.75
const JET_HEIGHT := 3.0
const JET_IDLE := Color("#a13b2c")
const JET_WARNING := Color("#ffcf43")
const JET_ACTIVE := Color("#ff5634")

const OUTLINE := preload("res://scripts/toon_outline.tres")

var layout_seed := 0
var layout: Layout
var spawn_point := Vector3.ZERO
var spawn_heading := PI * 0.5
var time := 0.0
var legs: Array[Leg] = []

var _spinners: Array[Spinner] = []
var _oil_spills: Array[MeshInstance3D] = []
var _jets: Array[KetchupJet] = []
var _rng := RandomNumberGenerator.new()
var _surface_types: Dictionary[Material, FootstepEffects.Surface] = {}
var _footsteps := FootstepEffects.new()
var _foot_ray := PhysicsRayQueryParameters3D.new()
var _edge_strips: Array[Transform3D] = []


func _init(seed_value: int, elapsed: float, track_layout := Layout.RACE) -> void:
	layout_seed = seed_value
	layout = track_layout
	time = elapsed
	_rng.seed = layout_seed
	match layout:
		Layout.ROOM:
			_build_room()
		Layout.FRY_ARENA:
			_build_fry_arena()
		Layout.HANDS_ARENA:
			_build_hands_arena()
		Layout.RACE:
			_build()
	_move_parts()


func _ready() -> void:
	add_child(_footsteps)
	var offset := Vector3.ZERO if layout in [Layout.FRY_ARENA, Layout.HANDS_ARENA] else Vector3.RIGHT * SPAWN_X
	spawn_point = legs[0].frame.to_global(offset)


func _physics_process(delta: float) -> void:
	time += delta
	_move_parts()


# Resolve the surface under the planted shoe, including thin oil overlays.
func footfall(feet: Vector3, heading: float, side: float, landing: bool) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera and camera.global_position.distance_squared_to(feet) > 32.0 * 32.0:
		return
	var facing := Basis(Vector3.UP, heading)
	var shoe := feet + facing.x * side * 0.11
	_foot_ray.from = shoe + Vector3.UP * 0.16
	_foot_ray.to = shoe - Vector3.UP * 0.25
	var hit := get_world_3d().direct_space_state.intersect_ray(_foot_ray)
	if hit.is_empty() or not hit.collider.has_meta(&"step_surface"):
		return
	var surface: FootstepEffects.Surface = hit.collider.get_meta(&"step_surface")
	if surface == FootstepEffects.Surface.WOOD and oil_drift_at(hit.position) != Vector3.ZERO:
		surface = FootstepEffects.Surface.OIL
	_footsteps.burst(surface, hit.position, facing.z, landing)


func progress_at(feet: Vector3) -> float:
	var leg := _nearest_leg(feet)
	var point := leg.frame.to_local(feet)
	return leg.start_distance + clampf(point.x, 0.0, _leg_limit(leg))


func side_at(feet: Vector3) -> Vector3:
	return _nearest_leg(feet).frame.global_basis.z


# Horizontal clearance from the complete route, including turn centers and endpoints.
func distance_to_route(point: Vector3) -> float:
	if layout == Layout.HANDS_ARENA:
		var offset := point - global_position
		return maxf(0.0, maxf(absf(offset.x), absf(offset.z)) - HandsRound.HALF_SIZE)
	if layout == Layout.FRY_ARENA:
		var offset := point - global_position
		return maxf(0.0, Vector2(offset.x, offset.z).length() - FRY_RADIUS)
	var leg := _nearest_leg(point)
	var local := leg.frame.to_local(point)
	return Vector2(local.x - clampf(local.x, 0.0, _leg_limit(leg)), local.z).length()


func _nearest_leg(feet: Vector3) -> Leg:
	var closest := legs[0]
	var nearest := INF
	for leg in legs:
		var point := leg.frame.to_local(feet)
		var along := clampf(point.x, 0.0, _leg_limit(leg))
		var distance := Vector2(point.x - along, point.z).length_squared()
		if distance < nearest:
			nearest = distance
			closest = leg
	return closest


func _leg_limit(leg: Leg) -> float:
	return leg.length - TABLE_EDGE if leg == legs.back() else leg.length


func near_spinner(feet: Vector3) -> bool:
	for spinner in _spinners:
		var offset := feet - spinner.arm.global_position
		if Vector2(offset.x, offset.z).length_squared() < (PIZZA_RADIUS + 1.0) ** 2:
			return true
	return false


## Толчок от вращающейся палки для бегуна в точке feet в мировых координатах.
func spinner_push(feet: Vector3, ahead := 0.0) -> Vector3:
	for spinner in _spinners:
		var rel := feet - spinner.arm.global_position + Vector3.UP * SPINNER_HEIGHT
		if absf(rel.x) > PIZZA_RADIUS or absf(rel.z) > PIZZA_RADIUS:
			continue
		if rel.y < -0.5 or rel.y > SPINNER_HEIGHT + SPINNER_RADIUS:
			continue
		var angle := spinner.angle_at(time + ahead) + spinner.arm.get_parent_node_3d().global_rotation.y
		var axis := Vector3(cos(angle), 0.0, -sin(angle))
		var flat := Vector3(rel.x, 0.0, rel.z)
		var along := flat.dot(axis)
		if absf(along) > SPINNER_LENGTH * 0.5:
			continue
		var side := flat - axis * along
		if side.length() > SPINNER_RADIUS + 0.35:
			continue
		# Скорость точки палки ω × r; толкает только та сторона, что едет на бегуна.
		var tangent := Vector3.UP.cross(axis * along) * spinner.speed
		if side.dot(tangent) < 0.0:
			continue
		var dir := tangent.normalized() if tangent.length() > 0.5 else side.normalized()
		return dir * (SPINNER_PUSH + tangent.length()) + Vector3.UP * 5.0
	return Vector3.ZERO


func oil_drift_at(feet: Vector3) -> Vector3:
	for puddle in _oil_spills:
		var frame := puddle.get_parent_node_3d()
		var offset := frame.to_local(feet) - puddle.position
		if absf(offset.y) <= 0.12 and (Vector2(offset.x, offset.z) / OIL_RADII).length_squared() < 1.0:
			return frame.global_basis.z * signf(puddle.position.z)
	return Vector3.ZERO


func ketchup_push(feet: Vector3) -> Vector3:
	for jet in _jets:
		var offset := feet - jet.nozzle.global_position
		if offset.y < -0.18 or Vector2(offset.x, offset.z).length_squared() > JET_RADIUS * JET_RADIUS:
			continue
		var height := jet.height_at(jet.cycle_at(time))
		if height > 0.28 and offset.y <= height:
			var radial := Vector3(offset.x, 0.0, offset.z)
			# Directly above the nozzle the jet lifts straight up.
			var lateral := radial / maxf(radial.length(), 0.3)
			return lateral * 8.0 + Vector3.UP * 8.4
	return Vector3.ZERO


func _move_parts() -> void:
	for spinner in _spinners:
		spinner.arm.rotation.y = spinner.angle_at(time)
	for jet in _jets:
		var cycle := jet.cycle_at(time)
		var height := jet.height_at(cycle)
		jet.stream.visible = height > 0.02
		jet.stream.scale.y = maxf(height, 0.02)
		if jet.stream.visible:
			jet.warning.albedo_color = JET_ACTIVE
		elif cycle < JET_WARNING_TIME:
			jet.warning.albedo_color = JET_IDLE.lerp(JET_WARNING, 0.55 + 0.45 * sin(cycle * TAU * 5.0))
		else:
			jet.warning.albedo_color = JET_IDLE
	for leg in legs:
		for crossing in leg.crossings:
			for index in crossing.bodies.size():
				crossing.bodies[index].position = crossing.center_at(index, time) - Vector3.UP * THICKNESS * 0.5


# --- Построение ---

func _build() -> void:
	var edge_material := _toon(Color("f7d797"), false)
	var wood := _ingredient(Color("e8b877"), Color("aa7248"), 0)
	var cheese := _ingredient(Color("ffc953"), Color("df8b2c"), 1)
	var bread := _ingredient(Color("edb273"), Color("af713f"), 2)
	var toast := _ingredient(Color("c78149"), Color("8e512f"), 2)
	var pizza := _toon(Color(0.96, 0.62, 0.26))
	var lime := _ingredient(Color("a6d95c"), Color("488936"), 3)
	_surface_types = {wood: FootstepEffects.Surface.WOOD, cheese: FootstepEffects.Surface.CHEESE,
		bread: FootstepEffects.Surface.BREAD, toast: FootstepEffects.Surface.TOAST,
		lime: FootstepEffects.Surface.LIME, pizza: FootstepEffects.Surface.PIZZA}

	var order: Array[Obstacle] = [
		Obstacle.STAIRS, Obstacle.STAGGERED, Obstacle.SPINNER, Obstacle.SPINNER, Obstacle.DISCS, Obstacle.DISCS,
	]
	order.append(Obstacle.STAIRS if _rng.randf() < 0.5 else Obstacle.STAGGERED)
	for i in range(order.size() - 1, 0, -1):
		var j := _rng.randi_range(0, i)
		var obstacle := order[i]
		order[i] = order[j]
		order[j] = obstacle

	var side := -1.0 if _rng.randf() < 0.5 else 1.0
	var angles := [0.0, side * _rng.randf_range(0.45, 0.72), -side * _rng.randf_range(0.45, 0.72), 0.0]
	var low := _rng.randf_range(2.5, 3.8)
	var high := _rng.randf_range(4.8, 6.3)
	var levels := [0.0, low, high, 0.0] if _rng.randf() < 0.5 else [0.0, high, low, 0.0]
	var short_leg := _rng.randi_range(0, angles.size() - 1)

	var junction := Vector3.ZERO
	var distance := 0.0
	var obstacle_index := 0
	for i in angles.size():
		var leg := Leg.new()
		leg.frame.position = junction
		leg.frame.rotation.y = angles[i]
		leg.start_distance = distance
		leg.top = levels[i]
		legs.append(leg)
		add_child(leg.frame)

		var x := 0.0
		if i == 0:
			x = _slab(leg, x, 12.0, 12.0, 0.0, wood)
			_build_start_line(leg.frame)
		else:
			# До первой ступеньки остаётся место, чтобы закончить поворот.
			var previous_top: float = levels[i - 1]
			x = _slab(leg, JOIN_DISTANCE, TURN_APPROACH - JOIN_DISTANCE, WIDTH, previous_top, wood)
			x = _build_level_steps(leg, x, previous_top, leg.top, cheese, bread)

		if i == 0 or i == 2:
			leg.checkpoints.append(Vector3(x + 1.2, leg.top, 0.0))
			x = _slab(leg, x, 4.8, WIDTH, leg.top, wood)
			x = _build_oil(leg, x, wood, side) if i == 0 else _build_ketchup_jets(leg, x, wood, side)

		for section in (1 if i == short_leg else 2):
			leg.checkpoints.append(Vector3(x + 1.2, leg.top, 0.0))
			x = _slab(leg, x, _rng.randf_range(4.7, 6.0), WIDTH, leg.top, wood)
			match order[obstacle_index]:
				Obstacle.STAIRS:
					x = _build_stairs(leg, x, cheese, bread)
				Obstacle.STAGGERED:
					x = _build_staggered(leg, x, toast, bread)
				Obstacle.SPINNER:
					x = _build_pizza(leg, x, pizza, bread)
				Obstacle.DISCS:
					x = _build_crossing(leg, x, lime)
			obstacle_index += 1

		leg.checkpoints.append(Vector3(x + 1.4, leg.top, 0.0))
		if i == angles.size() - 1:
			leg.length = _slab(leg, x, _rng.randf_range(8.0, 10.0), WIDTH, leg.top, bread)
			_build_finish_arch(leg, leg.length, bread)
		else:
			leg.length = _slab(leg, x, 5.2 - JOIN_DISTANCE, WIDTH, leg.top, wood) + JOIN_DISTANCE
			_build_turn(leg, angles[i + 1], bread)

		# Полосы всех неподвижных платформ участка рисуются одним вызовом.
		var edges := _create_batch(leg.frame, BoxMesh.new(), edge_material, _edge_strips.size())
		for index in _edge_strips.size():
			edges.set_instance_transform(index, _edge_strips[index])
		_edge_strips.clear()

		distance += leg.length
		junction += leg.frame.basis * Vector3(leg.length, 0.0, 0.0)

	# Последний участок ведёт прямо к столу с булочкой при любой форме трассы.
	position = Vector3(TABLE_EDGE, 0.0, 0.0) - junction


## Широкая площадка, примыкающая к столу с булочкой, и уступы, на которые можно запрыгнуть.
func _build_room() -> void:
	var edge_material := _toon(Color("f7d797"), false)
	var wood := _ingredient(Color("e8b877"), Color("aa7248"), 0)
	var cheese := _ingredient(Color("ffc953"), Color("df8b2c"), 1)
	var bread := _ingredient(Color("edb273"), Color("af713f"), 2)
	_surface_types = {wood: FootstepEffects.Surface.WOOD, cheese: FootstepEffects.Surface.CHEESE,
		bread: FootstepEffects.Surface.BREAD}

	var leg := Leg.new()
	legs.append(leg)
	add_child(leg.frame)
	var length := _slab(leg, 0.0, 16.0, 14.0, 0.0, wood)
	# Лесенка вдоль одного края и высокий блок у другого; низ уступов утоплен в пол
	for i in 3:
		var top := 0.55 * (i + 1)
		_slab(leg, 5.5 + i * 2.2, 2.2, 3.0, top, cheese if i % 2 == 0 else bread, -5.0, top + THICKNESS)
	_slab(leg, 9.0, 3.0, 3.0, 1.2, bread, 5.0, 1.2 + THICKNESS)
	leg.length = _slab(leg, length, 3.0, WIDTH, 0.0, bread)

	var edges := _create_batch(leg.frame, BoxMesh.new(), edge_material, _edge_strips.size())
	for index in _edge_strips.size():
		edges.set_instance_transform(index, _edge_strips[index])
	_edge_strips.clear()
	position = Vector3(TABLE_EDGE - leg.length, 0.0, 0.0)


func _build_hands_arena() -> void:
	position = HandsRound.CENTER
	var leg := Leg.new()
	legs.append(leg)
	add_child(leg.frame)
	var wood := _ingredient(Color("#dda264"), Color("#a86842"), 0)
	var brass := _toon(Color("#e8bb70"), false)
	var size := HandsRound.HALF_SIZE * 2.0
	var floor := StaticBody3D.new()
	floor.position.y = -0.52
	floor.set_meta(&"step_surface", FootstepEffects.Surface.WOOD)
	leg.frame.add_child(floor)
	_box(floor, Vector3(size, 1.04, size), wood)

	var inlay := BoxMesh.new()
	inlay.size = Vector3(size - 1.7, 0.012, 0.065)
	for index in 4:
		var side := Node3D.new()
		side.rotation.y = index * PI / 2.0
		leg.frame.add_child(side)
		_mesh(side, inlay, brass, Vector3(0.0, 0.013, HandsRound.HALF_SIZE - 0.85))


func _build_fry_arena() -> void:
	position.x = TABLE_EDGE - FRY_RADIUS - 6.0
	var leg := Leg.new()
	legs.append(leg)
	add_child(leg.frame)
	var crust := _ingredient(Color("#e5a151"), Color("#a55230"), 2)
	var cheese := _ingredient(Color("#ffc450"), Color("#bf5a2e"), 1)
	var toast := _ingredient(Color("#ce713c"), Color("#78352a"), 2)
	var pickle := _ingredient(Color("#8cad4f"), Color("#426b2f"), 0)
	_surface_types = {crust: FootstepEffects.Surface.BREAD, cheese: FootstepEffects.Surface.CHEESE,
		toast: FootstepEffects.Surface.TOAST, pickle: FootstepEffects.Surface.LIME}
	_disc(leg.frame, StaticBody3D.new(), Vector3.ZERO, FRY_RADIUS, crust)

	var stripe := _toon(Color("#ffe2ae"), false)
	for radius in [PIZZA_RADIUS + 0.15, FRY_RADIUS - 0.45]:
		var ring := TorusMesh.new()
		ring.inner_radius = radius - 0.09
		ring.outer_radius = radius + 0.09
		ring.rings = 96
		ring.ring_segments = 8
		_mesh(leg.frame, ring, stripe, Vector3.UP * 0.02).scale.y = 0.2

	for index in 4:
		var angle := PI / 4.0 + TAU * index / 4.0
		var height := 0.85 if index % 2 == 0 else 1.2
		var block := StaticBody3D.new()
		var material := cheese if index % 2 == 0 else toast
		block.set_meta(&"step_surface", _surface_types[material])
		block.position = Vector3(cos(angle) * 8.3, height * 0.5, sin(angle) * 8.3)
		block.rotation.y = -angle
		leg.frame.add_child(block)
		_box(block, Vector3(1.65, height, 3.0), material)

	for side in [-1.0, 1.0]:
		var center := Vector3(side * 6.8, 0.6, 0.0)
		_disc(leg.frame, StaticBody3D.new(), center, 2.0, toast)
		_disc(leg.frame, StaticBody3D.new(), center + Vector3(side * 0.45, 0.6, 0.0), 1.15, pickle)
		_add_oil_puddle(leg.frame, Vector3(side * 3.6, 0.025, side * 10.1))

	var spinner := Spinner.new()
	spinner.phase = _rng.randf_range(0.0, TAU)
	spinner.speed = 1.15
	spinner.arm = _build_spinner(leg.frame, Vector3.ZERO, _toon(Color("#c63c2b")))
	_spinners.append(spinner)
	_add_ketchup_jets(leg, [Vector3(-2.9, 0.0, 6.8), Vector3(2.9, 0.0, -6.8),
		Vector3(2.9, 0.0, 6.8), Vector3(-2.9, 0.0, -6.8)])


func _ingredient(base: Color, accent: Color, kind: int) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://scripts/picnic_surface.gdshader")
	mat.set_shader_parameter("base", base)
	mat.set_shader_parameter("accent", accent)
	mat.set_shader_parameter("ingredient", kind)
	mat.next_pass = OUTLINE
	return mat


func _build_start_line(parent: Node3D) -> void:
	var cream := _toon(Color("fff3cb"), false)
	var red := _toon(Color("cf483e"), false)
	var tiles := BoxMesh.new()
	tiles.size = Vector3(0.38, 0.014, 0.38)
	for color in 2:
		var positions := PackedVector3Array()
		for row in 2:
			for i in 30:
				if (row + i) % 2 == color:
					positions.append(Vector3(7.0 + row * 0.38, 0.009, (i - 14.5) * 0.38))
		_batch_mesh(parent, tiles, cream if color == 0 else red, positions)
	# Pennants hang between two striped paper straws outside the running lane.
	var pole := CylinderMesh.new()
	pole.top_radius = 0.075
	pole.bottom_radius = 0.075
	pole.height = 0.45
	pole.radial_segments = 12
	pole.rings = 0
	for color in 2:
		var sections := PackedVector3Array()
		for side in [-1, 1]:
			for i in 10:
				if i % 2 == color:
					sections.append(Vector3(7.2, 0.225 + 0.45 * i, 5.78 * side))
		_batch_mesh(parent, pole, cream if color == 0 else red, sections)
	var flags := SurfaceTool.new()
	flags.begin(Mesh.PRIMITIVE_TRIANGLES)
	var palette := [Color("ed5b50"), Color("ffd065"), Color("49aaad"), Color("fff0d3")]
	for i in 12:
		var z := -5.78 + i * 11.56 / 12.0
		var end := z + 11.56 / 12.0
		var a := Vector3(7.2, 3.68 + 0.78 * pow(z / 5.78, 2), z)
		var b := Vector3(7.2, 3.68 + 0.78 * pow(end / 5.78, 2), end)
		flags.set_color(Color("764d39").srgb_to_linear())
		for point in [a, b, a + Vector3.DOWN * 0.045, b, b + Vector3.DOWN * 0.045, a + Vector3.DOWN * 0.045]:
			flags.add_vertex(point)
		flags.set_color(palette[i % palette.size()].srgb_to_linear())
		for point in [a.lerp(b, 0.09), a.lerp(b, 0.91), a.lerp(b, 0.5) + Vector3(0.12, -0.66, 0.08)]:
			flags.add_vertex(point)
	flags.generate_normals()
	var fabric := StandardMaterial3D.new()
	fabric.vertex_color_use_as_albedo = true
	fabric.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mesh(parent, flags.commit(), fabric)


func _build_turn(leg: Leg, next_angle: float, mat: Material) -> void:
	var corner := Vector3(leg.length, leg.top, 0.0)
	var turn_angle := next_angle - leg.frame.rotation.y
	_round_platform(leg.frame, corner, TURN_RADIUS, turn_angle, mat, mat)

	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color("#a32c27")
	paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	paint.cull_mode = BaseMaterial3D.CULL_DISABLED
	var arrow := ImmediateMesh.new()
	arrow.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for point in [
		Vector3(-1.1, 0.0, -0.26), Vector3(0.32, 0.0, -0.26), Vector3(0.32, 0.0, 0.26),
		Vector3(-1.1, 0.0, -0.26), Vector3(0.32, 0.0, 0.26), Vector3(-1.1, 0.0, 0.26),
		Vector3(0.32, 0.0, -0.62), Vector3(1.35, 0.0, 0.0), Vector3(0.32, 0.0, 0.62),
	]:
		arrow.surface_add_vertex(point)
	arrow.surface_end()
	var marker := _mesh(leg.frame, arrow, paint, corner + Vector3.UP * 0.025)
	marker.rotation.y = turn_angle


func _build_stairs(leg: Leg, x: float, cheese: Material, bread: Material) -> float:
	var run := JumpRun.new()
	leg.jump_runs.append(run)
	var top := leg.top
	for i in _rng.randi_range(3, 4):
		run.edges.append(Vector2(x, top))
		top += _rng.randf_range(0.36, 0.58)
		x += _rng.randf_range(1.55, 1.85)
		leg.checkpoints.append(Vector3(x + 1.3, top, 0.0))
		x = _slab(leg, x, _rng.randf_range(4.6, 6.2), 6.5, top, cheese)
	run.edges.append(Vector2(x, top))
	x += _rng.randf_range(1.55, 1.85)
	leg.checkpoints.append(Vector3(x + 1.3, top, 0.0))
	x = _slab(leg, x, 4.5, WIDTH, top, bread)
	run.lane_end = x
	return _build_level_steps(leg, x, top, leg.top, cheese, bread)


func _build_level_steps(leg: Leg, x: float, from_top: float, to_top: float, cheese: Material, bread: Material) -> float:
	var rising := to_top > from_top
	var count := ceili(absf(to_top - from_top) / (1.05 if rising else 1.25))
	var top := from_top
	var run: JumpRun
	if rising:
		run = JumpRun.new()
		leg.jump_runs.append(run)
	for i in count:
		if rising:
			# Разрыв даёт время набрать высоту до вертикальной грани следующего блока.
			run.edges.append(Vector2(x, top))
			x += _rng.randf_range(1.1, 1.25)
		var next_top := lerpf(from_top, to_top, float(i + 1) / count)
		var depth := absf(next_top - top) + 0.35
		top = next_top
		var length := _rng.randf_range(3.25, 3.55) if rising else _rng.randf_range(2.4, 2.8)
		var mat := cheese if i % 2 == 0 else bread
		leg.checkpoints.append(Vector3(x + 1.1, top, 0.0))
		x = _slab(leg, x, length, WIDTH, top, mat, 0.0, maxf(THICKNESS, depth))
	if rising:
		run.lane_end = x
	return x


func _build_staggered(leg: Leg, x: float, toast: Material, bread: Material) -> float:
	var run := JumpRun.new()
	run.lane_scale = 0.25
	leg.jump_runs.append(run)
	var side := -1.0 if _rng.randf() < 0.5 else 1.0
	for i in _rng.randi_range(3, 4):
		run.edges.append(Vector2(x, leg.top))
		x += _rng.randf_range(1.6, 2.1)
		leg.checkpoints.append(Vector3(x + 1.3, leg.top, 0.0))
		var z := side * _rng.randf_range(1.0, 1.65)
		var mat := bread if i % 2 == 0 else toast
		x = _slab(leg, x, _rng.randf_range(4.8, 6.5), _rng.randf_range(5.1, 5.8), leg.top, mat, z)
		side = -side
	run.edges.append(Vector2(x, leg.top))
	x += _rng.randf_range(1.6, 2.1)
	run.lane_end = x + 1.5
	return x


func _build_pizza(leg: Leg, x: float, pizza: Material, bread: Material) -> float:
	var spinner := Spinner.new()
	var center := Vector3(x + JOIN_DISTANCE, leg.top, 0.0)
	spinner.phase = _rng.randf_range(0.0, TAU)
	spinner.speed = _rng.randf_range(1.1, 1.45) * (-1.0 if _rng.randf() < 0.5 else 1.0)
	_spinners.append(spinner)
	_round_platform(leg.frame, center, PIZZA_RADIUS, 0.0, pizza, bread)
	spinner.arm = _build_spinner(leg.frame, center, bread)
	_build_pepperoni(leg.frame, center)
	return center.x + JOIN_DISTANCE


func _build_crossing(leg: Leg, x: float, lime: Material) -> float:
	var crossing := DiscCrossing.new()
	crossing.takeoff_x = x - 0.65
	crossing.phase = _rng.randf_range(0.0, TAU)
	crossing.speed = _rng.randf_range(0.95, 1.15)
	crossing.amplitude = _rng.randf_range(1.7, 2.35)
	for i in 2:
		var center := Vector3(x + _rng.randf_range(0.45, 0.7) + DISC_RADIUS, leg.top, 0.0)
		var body := _disc(leg.frame, AnimatableBody3D.new(), center, DISC_RADIUS, lime) as AnimatableBody3D
		crossing.bodies.append(body)
		crossing.centers.append(center)
		x = center.x + DISC_RADIUS
	crossing.landing_x = x + _rng.randf_range(0.45, 0.65)
	leg.crossings.append(crossing)
	return crossing.landing_x


func _build_oil(leg: Leg, x: float, wood: Material, side: float) -> float:
	leg.oil_run = Vector2(x - 5.0, x + 10.0)
	for i in 2:
		_add_oil_puddle(leg.frame, Vector3(x + 2.5 + i * 4.7, leg.top + 0.025, side * 2.15))
		side = -side
	return _slab(leg, x, 10.0, WIDTH, leg.top, wood)


func _add_oil_puddle(parent: Node3D, center: Vector3) -> void:
	var oil := _toon(Color("#c8871d"), false)
	oil.roughness = 0.2
	var glint := _toon(Color("#ffe79c"), false)
	var surface := CylinderMesh.new()
	surface.top_radius = 1.0
	surface.bottom_radius = 1.0
	surface.height = 0.025
	surface.rings = 0
	var puddle := _mesh(parent, surface, oil, center)
	puddle.scale = Vector3(OIL_RADII.x, 1.0, OIL_RADII.y)
	_oil_spills.append(puddle)
	_mesh(puddle, surface, glint, Vector3(-0.3, 0.016, -0.32)).scale = Vector3(0.36, 0.25, 0.08)
	_mesh(puddle, surface, glint, Vector3(0.19, 0.016, -0.36)).scale = Vector3(0.09, 0.25, 0.05)


func _build_ketchup_jets(leg: Leg, x: float, wood: Material, side: float) -> float:
	_add_ketchup_jets(leg, [Vector3(x + 2.8, leg.top, side * 1.15),
		Vector3(x + 8.6, leg.top, -side * 1.15)])
	return _slab(leg, x, 11.5, WIDTH, leg.top, wood)


func _add_ketchup_jets(leg: Leg, positions: Array[Vector3]) -> void:
	var metal := _toon(Color("#695254"))
	var ketchup := _toon(Color("#df2923"))
	var cap := CylinderMesh.new()
	cap.top_radius = 0.4
	cap.bottom_radius = 0.56
	cap.height = 0.16
	cap.rings = 0
	var ring := TorusMesh.new()
	ring.inner_radius = JET_RADIUS - 0.09
	ring.outer_radius = JET_RADIUS
	ring.rings = 32
	ring.ring_segments = 12
	var column := CylinderMesh.new()
	column.top_radius = 0.62
	column.bottom_radius = 0.25
	column.height = 0.9
	column.rings = 0
	var drops := SphereMesh.new()
	drops.radius = 0.24
	drops.height = 0.48
	for i in positions.size():
		var jet := KetchupJet.new()
		jet.phase = i * JET_PERIOD / positions.size() + fposmod(float(layout_seed), JET_PERIOD)
		jet.nozzle = Node3D.new()
		jet.nozzle.position = positions[i]
		leg.frame.add_child(jet.nozzle)
		_mesh(jet.nozzle, cap, metal, Vector3.UP * 0.08)
		jet.warning = _toon(JET_IDLE, false)
		_mesh(jet.nozzle, ring, jet.warning, Vector3.UP * 0.024).scale.y = 0.25
		jet.stream = Node3D.new()
		jet.nozzle.add_child(jet.stream)
		_mesh(jet.stream, column, ketchup, Vector3.UP * 0.48)
		for drop in 6:
			var angle := drop * TAU / 6.0
			var radius := 0.62 + 0.38 * (drop % 2)
			var offset := Vector3(cos(angle) * radius, 0.91 - 0.14 * (drop % 2), sin(angle) * radius)
			_mesh(jet.stream, drops, ketchup, offset).scale.y = 0.4
		_jets.append(jet)
		leg.ketchup_jets.append(jet)


func _slab(leg: Leg, from_x: float, length: float, width: float, top: float, mat: Material, z := 0.0, thickness := THICKNESS) -> float:
	var body := StaticBody3D.new()
	body.set_meta(&"step_surface", _surface_types[mat])
	body.position = Vector3(from_x + length * 0.5, top - thickness * 0.5, z)
	leg.frame.add_child(body)
	var shape := BoxShape3D.new()
	shape.size = Vector3(length, thickness, width)
	_collider(body, shape)
	_mesh(body, _rounded_slab(length, thickness, width), mat)
	# Узкие полосы подчёркивают край платформы и помогают оценить прыжок.
	var trim := Basis.from_scale(Vector3(maxf(length - 0.65, 0.1), 0.035, 0.10))
	for side in [-1.0, 1.0]:
		var center := Vector3(body.position.x, top + 0.012, z + side * (width * 0.5 - 0.11))
		_edge_strips.append(Transform3D(trim, center))
	return from_x + length


# Восьмиугольный контур и скос сверху делают платформы похожими на игрушечные детали.
func _rounded_slab(length: float, height: float, width: float) -> ArrayMesh:
	var x := length * 0.5
	var z := width * 0.5
	var corner := minf(0.28, minf(x, z) * 0.2)
	var bevel := minf(0.14, height * 0.22)
	var ring := [
		Vector2(-x + corner, -z), Vector2(-x, -z + corner),
		Vector2(-x, z - corner), Vector2(-x + corner, z),
		Vector2(x - corner, z), Vector2(x, z - corner),
		Vector2(x, -z + corner), Vector2(x - corner, -z),
	]
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_smooth_group(-1)
	for i in ring.size():
		var a: Vector2 = ring[i]
		var b: Vector2 = ring[(i + 1) % ring.size()]
		var at := Vector3(a.x * (x - bevel) / x, height * 0.5, a.y * (z - bevel) / z)
		var bt := Vector3(b.x * (x - bevel) / x, height * 0.5, b.y * (z - bevel) / z)
		var am := Vector3(a.x, height * 0.5 - bevel, a.y)
		var bm := Vector3(b.x, height * 0.5 - bevel, b.y)
		var ab := Vector3(a.x, -height * 0.5, a.y)
		var bb := Vector3(b.x, -height * 0.5, b.y)
		for vertex in [Vector3(0.0, height * 0.5, 0.0), bt, at, at, bm, am, at, bt, bm, am, bb, ab, am, bm, bb, Vector3(0.0, -height * 0.5, 0.0), ab, bb]:
			surface.add_vertex(vertex)
	surface.generate_normals()
	return surface.commit()


# Две дуги и две прямые хорды образуют единый контур между торцами досок.
func _round_platform(parent: Node3D, center: Vector3, radius: float, exit_angle: float, top_mat: Material, crust_mat: Material) -> void:
	var half_cut := acos(JOIN_DISTANCE / radius)
	var rim := PackedVector3Array()
	for arc in [Vector2(-exit_angle + half_cut, PI - half_cut),
			Vector2(PI + half_cut, TAU - exit_angle - half_cut)]:
		var segments := ceili((arc.y - arc.x) / (TAU / 64.0))
		for i in range(segments + 1):
			var angle := lerpf(arc.x, arc.y, float(i) / segments)
			rim.append(Vector3(cos(angle), 0.0, sin(angle)) * radius)

	var body := StaticBody3D.new()
	body.set_meta(&"step_surface", _surface_types[top_mat])
	body.position = center
	parent.add_child(body)
	var bottom := Vector3.DOWN * THICKNESS

	var top := SurfaceTool.new()
	var crust := SurfaceTool.new()
	top.begin(Mesh.PRIMITIVE_TRIANGLES)
	crust.begin(Mesh.PRIMITIVE_TRIANGLES)
	crust.set_smooth_group(-1)
	for i in rim.size():
		var a := rim[i]
		var b := rim[(i + 1) % rim.size()]
		for vertex in [Vector3.ZERO, a, b]:
			top.set_normal(Vector3.UP)
			top.add_vertex(vertex)
		for vertex in [a, a + bottom, b, b, a + bottom, b + bottom, bottom, b + bottom, a + bottom]:
			crust.add_vertex(vertex)
	crust.generate_normals()
	top.set_material(top_mat)
	crust.set_material(crust_mat)
	var mesh := top.commit()
	crust.commit(mesh)
	_collider(body, mesh.create_trimesh_shape())
	_mesh(body, mesh, null)


func _disc(parent: Node3D, body: StaticBody3D, center: Vector3, radius: float, mat: Material) -> StaticBody3D:
	body.set_meta(&"step_surface", _surface_types[mat])
	body.position = center - Vector3.UP * THICKNESS * 0.5
	parent.add_child(body)
	var shape := CylinderShape3D.new()
	shape.radius = radius
	shape.height = THICKNESS
	_collider(body, shape)
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = THICKNESS
	mesh.rings = 0
	_mesh(body, mesh, mat)
	return body


func _build_spinner(parent: Node3D, center: Vector3, mat: Material) -> Node3D:
	# Ось в центре — твёрдая, сама палка только визуальная, толкает её spinner_push
	var hub := StaticBody3D.new()
	hub.position = center + Vector3.UP * 0.6
	parent.add_child(hub)
	var hub_shape := CylinderShape3D.new()
	hub_shape.radius = 0.6
	hub_shape.height = 1.2
	_collider(hub, hub_shape)
	var hub_mesh := CylinderMesh.new()
	hub_mesh.top_radius = 0.5
	hub_mesh.bottom_radius = 0.6
	hub_mesh.height = 1.2
	hub_mesh.radial_segments = 32
	hub_mesh.rings = 0
	_mesh(hub, hub_mesh, _toon(Color(0.88, 0.16, 0.14)))

	var arm := Node3D.new()
	arm.position = center + Vector3.UP * SPINNER_HEIGHT
	parent.add_child(arm)
	var stick := CapsuleMesh.new()
	stick.radius = SPINNER_RADIUS
	stick.height = SPINNER_LENGTH
	stick.radial_segments = 32
	stick.rings = 8
	_mesh(arm, stick, mat).rotation.z = PI * 0.5
	return arm


func _build_pepperoni(parent: Node3D, center: Vector3) -> void:
	var mat := _toon(Color(0.78, 0.18, 0.14), false)
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.45
	mesh.bottom_radius = 0.45
	mesh.height = 0.04
	mesh.radial_segments = 24
	mesh.rings = 0
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var positions := PackedVector3Array()
	for attempt in 128:
		var angle := rng.randf() * TAU
		var dist := sqrt(rng.randf()) * (PIZZA_RADIUS - 0.7)
		var offset := Vector3(cos(angle) * dist, 0.02, sin(angle) * dist)
		if absf(offset.x) + mesh.top_radius > JOIN_DISTANCE or dist < 0.6 + mesh.top_radius:
			continue
		var piece := center + offset
		var clear := true
		for other in positions:
			if piece.distance_squared_to(other) < (2.0 * mesh.top_radius) ** 2:
				clear = false
				break
		if clear:
			positions.append(piece)
			if positions.size() == 14:
				break
	_batch_mesh(parent, mesh, mat, positions)


func _build_finish_arch(leg: Leg, finish_x: float, mat: Material) -> void:
	for side in [-1.0, 1.0]:
		var pillar := StaticBody3D.new()
		pillar.position = Vector3(finish_x - 0.5, 2.0, (WIDTH * 0.5 + 0.4) * side)
		leg.frame.add_child(pillar)
		var shape := CylinderShape3D.new()
		shape.radius = 0.35
		shape.height = 4.0
		_collider(pillar, shape)
		var mesh := CapsuleMesh.new()
		mesh.radius = 0.35
		mesh.height = 4.4
		mesh.radial_segments = 32
		mesh.rings = 8
		_mesh(pillar, mesh, mat)

	# Клетчатый баннер «финиш»
	var white := _toon(Color(0.97, 0.95, 0.9), false)
	var red := _toon(Color(0.88, 0.16, 0.14), false)
	var cell := BoxMesh.new()
	var cells := 12
	var width := WIDTH + 0.8
	cell.size = Vector3(0.3, 0.35, width / cells)
	var white_cells := PackedVector3Array()
	var red_cells := PackedVector3Array()
	for row in 2:
		for i in cells:
			var pos := Vector3(finish_x - 0.5, 3.9 - row * 0.35, -width * 0.5 + (i + 0.5) * width / cells)
			if (i + row) % 2 == 0:
				white_cells.append(pos)
			else:
				red_cells.append(pos)
	_batch_mesh(leg.frame, cell, white, white_cells)
	_batch_mesh(leg.frame, cell, red, red_cells)


# --- Хелперы ---

func _box(body: StaticBody3D, size: Vector3, mat: Material) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	_collider(body, shape)
	var mesh := BoxMesh.new()
	mesh.size = size
	_mesh(body, mesh, mat)


func _collider(body: CollisionObject3D, shape: Shape3D) -> void:
	var node := CollisionShape3D.new()
	node.shape = shape
	body.add_child(node)


func _mesh(parent: Node3D, mesh: Mesh, mat: Material, pos := Vector3.ZERO) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = mat
	node.position = pos
	parent.add_child(node)
	return node


func _batch_mesh(parent: Node3D, mesh: Mesh, mat: Material, positions: PackedVector3Array) -> void:
	var batch := _create_batch(parent, mesh, mat, positions.size())
	for i in positions.size():
		batch.set_instance_transform(i, Transform3D(Basis.IDENTITY, positions[i]))


func _create_batch(parent: Node3D, mesh: Mesh, mat: Material, count: int) -> MultiMesh:
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.mesh = mesh
	batch.instance_count = count
	var node := MultiMeshInstance3D.new()
	node.multimesh = batch
	node.material_override = mat
	parent.add_child(node)
	return batch


func _toon(color: Color, outline := true) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
	mat.specular_mode = BaseMaterial3D.SPECULAR_TOON
	mat.roughness = 0.6
	if outline:
		mat.next_pass = OUTLINE
	return mat
