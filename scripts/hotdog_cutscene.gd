extends Node3D

## Кат-сцена: мультяшная сосиска подбегает и проскальзывает в булочку,
## затем камера переходит на вид сверху и хот-дог поливают майонезом.
## Вся геометрия строится в коде, внешних ассетов нет.
## В игровом режиме сначала сосиской управляет игрок (вид от 3-го лица),
## а кат-сцена запускается, когда он подбегает к булочке.

signal finished

## Включает управление сосиской до кат-сцены
@export var playable := false

## Цветовое оформление сцены.
@export_enum("Тёплый пикник", "Яркий мультфильм", "Пастельная кухня") var visual_style := 1

# Тайминги фаз, секунды
const RUN_END := 2.6
const SLIDE_START := 3.19
const SLIDE_END := 4.22
const BUN_CONTACT := SLIDE_START + 0.04
const TOP_CUT := 4.6
const BOTTLE_IN_END := 5.3
const POUR_END := 8.4
const BOTTLE_OUT_END := 9.0
const HAPPY_END := 9.8
const FADE_START := 10.2
const END_TIME := 12.5

const RUN_FROM_X := -7.0
const SLIDE_FROM_X := -2.4
const STAND_Y := RaceRunner.STAND_Y
const LIE_POS := Vector3(0.0, 0.46, 0.0)
const SAUSAGE_RADIUS := 0.22
const SAUSAGE_LENGTH := 1.8
const BUN_LENGTH := 1.55
const BUN_HALF_OFFSET := 0.25
const SLIDE_ENTRY_X := (SAUSAGE_LENGTH + BUN_LENGTH) * 0.5 + 0.04
const SLIDE_ENTRY_SPEED := 1.15
const STEP_RATE := 16.0

# Соус лежит вдоль сосиски, глаза на +X остаются открытыми.
const MAYO_X_FROM := -0.675
const MAYO_X_TO := 0.14
const MAYO_ROWS := 72
const MAYO_COLUMNS := 22
const NOZZLE_HEIGHT := 0.73
const MAYO_FALL_TIME := 0.26
const MAYO_STREAM_DRIFT := 0.09
const MAYO_BOTTLE_TILT := Vector3(-0.48, 0.0, 0.53)

const BLINKS := [1.2, 4.15, 6.3, 9.3, 9.75]
# Празднование после соло-финиша: сосиска ёрзает в булочке, камера облетает её
const ENCORE_ORBIT_SPEED := 0.22
const ENCORE_ORBIT_RADIUS := 4.3
const ENCORE_LOOK := Vector3(-0.05, 0.45, 0.0)

# Игровой режим
# Возрождение там, где упал: на последней опоре, чуть отступив от края
const RESPAWN_BACKOFF := 1.0
const CAMERA_DISTANCE := 7.0
const MOUSE_SENSITIVITY := 0.004
const START_COUNT := 3

# Кооп
const NET_SEND_INTERVAL := 0.05
const SPAWN_SPREAD := 1.2
const SHOULDER_STATE_TIMEOUT_MS := 300

# Звуки: имя файла в assets/audio/sfx → громкость, дБ
const SFX := {
	"step": -14.0, "jump": -8.0, "land": -9.0, "bonk": -4.0, "fall": -8.0, "pop": -8.0,
	"mayo": -13.0, "giggle": -6.0, "fanfare": -6.0, "whistle": -8.0, "click": -10.0,
	"countdown": -8.0,
	"blast_cartoon": -7.0, "blast_medium": -5.0, "blast_realistic": -4.0,
	"bun_cartoon": -9.0, "bun_medium": -8.0, "bun_realistic": -7.0,
}
const BLAST_SOUNDS := ["blast_cartoon", "blast_medium", "blast_realistic"]
const BLAST_VOICE := preload("res://assets/audio/sfx/voice_blast.wav")
const BLAST_YELP := preload("res://assets/audio/sfx/voice_startled.wav")
const BLAST_VOICE_VOLUME := [-16.0, -12.0, -8.0]
const BUN_SOUNDS := ["bun_cartoon", "bun_medium", "bun_realistic"]
# Глубже этой высоты сосиска точно летит в пропасть — свистим
const FALL_WHISTLE_Y := -2.0

const OUTLINE := preload("res://scripts/toon_outline.tres")
const SAUSAGE_COLOR := Color(0.86, 0.34, 0.22)
const BUN_COLOR := Color(0.94, 0.68, 0.36)
const MAYO_COATING := preload("res://scripts/mayo_coating.gdshader")
const MAYO_STREAM := preload("res://scripts/mayo_stream.gdshader")
const MAYO_STREAM_COLOR := Color(0.91, 0.93, 0.96, 0.48)

const GROUND_SHADER := """
shader_type spatial;
render_mode specular_disabled;

uniform vec3 color_a : source_color = vec3(0.76, 0.25, 0.20);
uniform vec3 color_b : source_color = vec3(1.0, 0.91, 0.78);
uniform float cell = 0.6;
uniform float fade_from = 12.0;
uniform float fade_to = 40.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv = (world_pos.xz + world_pos.y) / cell;
	vec2 stripe = smoothstep(vec2(-0.014), vec2(0.014), cos(uv * 3.14159));
	vec3 col = mix(color_b, color_a, (stripe.x + stripe.y) * 0.5);
	vec2 stitch = smoothstep(vec2(0.92), vec2(0.99), cos((uv + 0.14) * 6.28318));
	col = mix(col, color_b, 0.36 * max(stitch.x, stitch.y));
	// Вдали клетка сливается в средний цвет, чтобы не было муара
	float fade = smoothstep(fade_from, fade_to, length(VERTEX));
	ALBEDO = mix(col, (color_a + color_b) * 0.5, fade);
	ROUGHNESS = 0.9;
}
"""

var _t := 0.0
var _done := false

var _camera: Camera3D
var _sausage: Node3D
var _sausage_skin: StandardMaterial3D
var _sausage_limbs: StandardMaterial3D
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
var _bun_halves: Array[Node3D] = []
var _bottle: Node3D
var _stream: MeshInstance3D
var _stream_chunk: MeshInstance3D
var _stream_drop: MeshInstance3D
var _ui: GameInterface
var _last_fps := -1

var _playing := false
var _play_time := 0.0
var _countdown_left := 0.0
var _heading := 0.0
var _land_squash := 0.0
var _safe_spots: Array[Vector3] = []
var _safe_timer := 0.0
var _body: RaceRunner
var _balloons: Array[MeshInstance3D] = []
var _track: RaceTrack
var _bots: Array[RaceBot] = []
var _online_bots: Dictionary[int, RaceBot] = {}
var _bot_sample_times: Dictionary[int, int] = {}
var _racers: Array[RaceRunner] = []
var _solo_fry: FryMatch
var _solo_hands: HandsRound
var _hand_attacks: Array[HandAttack] = []
var _fall_attacks: Dictionary[int, HandAttack] = {}
var _hands_wave := -1
var _hands_result_host := -1
var _hands_slam_played := false
var _own_hand_attack: HandAttack
var _spectator_id := 0
var _fry_marker: Node3D
var _fry_shell_meshes: Array[MeshInstance3D] = []
var _fry_seen_round := 0
var _fry_blast_center := Vector3.INF
var _fry_blast_motion: Tween
var _fry_warning_second := 0
var _fry_result_delay := -1.0
var _fry_protected_id := 0
var _shoulder_checks := RaceShoulderChecks.new()
var _shove_pose_left := 0.0
var _shove_direction := Vector3.ZERO
var _shoulder_cooldown_left := 0.0
var _shoulder_requests: Dictionary[int, float] = {}
const FRY_REWIND_MS := 300
const FRY_SHOVE_HEIGHT := 2.0

var _fry_history: Dictionary[int, FryPassHistory] = {}
var _fry_input_id := 0
var _fry_buffer_until := 0
var _fry_pending_until := 0
var _predicted_fry_windup := false
var _last_fry_sample_msec := 0
var _run_phase := 0.0
var _cam_yaw := 0.0
var _cam_pitch := 0.35
# Откуда начинается заход к торцу булочки и как сосиска в этот момент повёрнута
var _slide_from := Vector3(SLIDE_FROM_X, 0.0, 0.0)
var _q_approach: Quaternion
# Кат-сцена начата из игры: камера плавно перетекает из вида от 3-го лица
var _seamless := false
var _encore := false
var _encore_t := 0.0
var _encore_from_pos := Vector3.ZERO
var _cam_from_pos := Vector3.ZERO
var _cam_from_look := Vector3.ZERO

var _in_menu := false
## Игрок в комнате: просто бегает по площадке, пока хост (или сам игрок в соло) не выберет режим
var _room := false
## peer_id → сосиска другого игрока
var _puppets := {}
var _remote_shoulder_racers: Dictionary[int, RaceShoulderChecks.Racer] = {}
var _net_timer := 0.0
var _claimed := false

var _sfx := {}
var _falling := false

var _q_run: Quaternion
var _q_lie: Quaternion
var _last_step_sign := 1.0
var _mayo_coating: MeshInstance3D
var _mayo_coating_mat: ShaderMaterial
var _mayo_chunk_mesh: SphereMesh
var _mayo_chunk_mat: StandardMaterial3D
var _mayo_chunks: Array[MeshInstance3D] = []
var _puff_mesh: SphereMesh
var _puff_mat: StandardMaterial3D
var _shadow_mesh: CylinderMesh
var _shadow_mat: StandardMaterial3D
var _sausage_shadow: MeshInstance3D

enum SoloStart { MENU, ROOM, RACE, FRY, HANDS }

## Переживает перезагрузку сцены: соло после неё сразу попадает в комнату или в новый забег, минуя меню
static var _solo_start := SoloStart.MENU
static var _solo_mode := GameMode.Kind.RACE


func _ready() -> void:
	_ui = GameInterface.new()
	add_child(_ui)
	_ui.solo_requested.connect(_menu_solo)
	_ui.host_requested.connect(_menu_host)
	_ui.join_requested.connect(_menu_join)
	_ui.resume_requested.connect(_resume)
	_ui.restart_requested.connect(_restart)
	_ui.leave_requested.connect(_leave)
	_ui.room_requested.connect(_return_to_room)
	_ui.match_requested.connect(_start_mode)
	_ui.setup_changed.connect(_configure_match)
	_ui.readiness_requested.connect(func(): Net.set_ready(not Net.ready_ids.has(Net.local_id)))
	Net.lobby_changed.connect(_refresh_setup)
	Net.race_started.connect(_on_race_started)
	Net.race_ended.connect(_on_race_ended)
	Net.player_state.connect(_on_player_state)
	Net.player_left.connect(_on_player_left)
	Net.shoulder_windup.connect(_show_shoulder_windup)
	Net.shoulder_hit.connect(_on_online_shoulder_hit)
	Net.fry_pass_resolved.connect(_resolve_local_fry_attempt)
	Net.winner_decided.connect(_on_winner_decided)
	Net.disconnected.connect(_on_net_disconnected)
	_shoulder_checks.windup.connect(_on_shoulder_windup)
	_shoulder_checks.hit.connect(_on_shoulder_hit)
	if playable and not Net.active:
		_add_sfx("click")
		_in_menu = true
		var start := _solo_start
		_solo_start = SoloStart.MENU
		if start in [SoloStart.RACE, SoloStart.FRY, SoloStart.HANDS]:
			_enter_play(start == SoloStart.FRY, start == SoloStart.HANDS)
			return
		_ui.menu.show()
		# Сюда же возвращаемся из кооп-комнаты: показываем, почему, например потерю соединения
		_ui.set_menu_busy(false, Net.error)
		Net.error = ""
		if start == SoloStart.ROOM:
			_open_modes()
		return

	_build_world()
	if playable:
		# После кат-сцены продолжаем играть в той же комнате.
		_start_play()
	else:
		_update(0.0)


func _build_world() -> void:
	# Бег: лицом на 3/4 к камере, с наклоном вперёд
	_q_run = Quaternion(Vector3.BACK, -0.12) * Quaternion(Vector3.UP, deg_to_rad(50.0))
	# Лёжа: ось сосиски вдоль +X, лицо смотрит вверх
	_q_lie = Basis(Vector3(0, 0, 1), Vector3(1, 0, 0), Vector3(0, 1, 0)).get_rotation_quaternion()
	_q_approach = _q_run

	_mayo_chunk_mesh = _sphere(1.0, 5, 3)
	_mayo_chunk_mat = _toon(Color("c3bcb0"), false)
	_puff_mesh = _sphere(0.1)
	_puff_mat = _toon(Color(0.95, 0.93, 0.9), false)

	_build_environment()
	_build_table()
	_build_bun()
	_build_sausage()
	_fry_shell_meshes = SausagePuppet.fry_shell_meshes(_sausage, _sausage_skin, _sausage_limbs)
	_build_mayo_coating()
	_build_bottle()
	for sfx_name: String in SFX:
		if not _sfx.has(sfx_name):
			_add_sfx(sfx_name)


func _process(delta: float) -> void:
	var fps := Engine.get_frames_per_second()
	if fps != _last_fps:
		_last_fps = fps
		_ui.fps.text = "FPS: %d" % fps
	if _done:
		return
	if _playing or _in_menu:
		return
	if _encore:
		_update_encore(delta)
		return
	_play_cues(_t, _t + delta)
	_t += delta
	if playable and not Net.active and _t >= FADE_START:
		_start_encore()
		return
	_update(_t)
	if _t >= END_TIME:
		_finish()


func _physics_process(delta: float) -> void:
	# Соло на паузе замирает целиком, в кооп мир идёт дальше, а сосиска стоит
	if _playing and not _done and not (_ui.paused and not Net.active):
		_update_play(delta)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and _playing and not _ui.paused:
		_pause()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.is_pressed() and not event.is_echo() \
			and (event as InputEventKey).keycode == KEY_F11:
		var fullscreen := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if fullscreen else DisplayServer.WINDOW_MODE_FULLSCREEN)
		return
	if _ui.modes_open() and event.is_action_pressed("ui_cancel"):
		if not Net.active:
			_ui.close_pause()
		get_viewport().set_input_as_handled()
		return
	if _playing:
		_play_input(event)


func _finish() -> void:
	if _done:
		return
	_done = true
	finished.emit()
	# Запущена отдельно — проигрываем по кругу, в кооп возвращаемся в комнату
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


# --- Игровой режим ---

## В кооп комната и режим определяются текущим состоянием сервера.
func _start_play(solo_fry := false, solo_hands := false) -> void:
	_room = Net.active and not Net.race_running
	var layout_seed := randi()
	if Net.active:
		layout_seed = Net.race_seed
		_play_time = Net.race_elapsed()
	if solo_fry:
		_solo_fry = FryMatch.new()
	if solo_hands:
		_solo_hands = HandsRound.new()
	_body = RaceRunner.new()
	_build_track(layout_seed, _play_time)
	_playing = true
	_setup_input()
	_racers.append(_body)
	add_child(_body)
	if not Net.active:
		for slot in GameSettings.bot_count:
			var bot := _spawn_bot(GameSettings.bot_difficulty, slot)
			if solo_fry:
				bot.set_fry_spawn(_fry_spawn(slot + 1, GameSettings.bot_count + 1))
			elif solo_hands:
				bot.teleport(HandsRound.spawn(slot + 1, GameSettings.bot_count + 1))
	else:
		_spawn_online_bots()
	if solo_fry or solo_hands:
		var ids: Array[int] = []
		for racer in _racers:
			ids.append(racer.get_instance_id())
		if solo_fry:
			_solo_fry.start(ids, _play_time)
		else:
			_solo_hands.start(ids)
	_body.teleport(_spawn_spot())
	_heading = _spawn_heading()
	_cam_yaw = _heading + PI
	_ui.show_race(not _room and not _is_fry_mode() and not _is_hands_mode(), not _bots.is_empty() and not solo_fry and not solo_hands, _is_fry_mode())
	if not _is_fry_mode() and (Net.race_running or not _bots.is_empty()):
		_ui.show_shoulder_hint()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_animate_bun(0.0)
	_animate_mayo(0.0)
	if _room:
		_set_fade(0.0)
		_ui.show_room()
		_open_modes()
	elif Net.active:
		_update_play(0.0)
	else:
		_countdown_left = float(START_COUNT)
		_track.set_physics_process(false)
		_set_fade(0.0)
		_animate_player(0.0, true)
		if not solo_fry and not solo_hands:
			_update_solo(0.0)
		_ui.show_countdown(START_COUNT)
		_play_sfx("countdown")
	_follow_camera(0.0, true)


func _spawn_bot(difficulty: RaceBot.Difficulty, slot: int) -> RaceBot:
	_body.collision_layer = 0
	var bot := RaceBot.new()
	bot.configure(_track, difficulty, slot)
	bot.shadow = _shadow(bot, Vector3.UP * 0.02, Vector3(0.27, 1.0, 0.27))
	add_child(bot)
	_bots.append(bot)
	_racers.append(bot)
	return bot


func _spawn_online_bots() -> void:
	if not Net.is_host() or not Net.race_running or Net.is_hands_match():
		return
	for slot in int(Net.setup.botCount):
		var id := -1 - slot
		var bot := _spawn_bot(int(Net.setup.difficulty) as RaceBot.Difficulty, slot)
		_online_bots[id] = bot
		if Net.is_fry_match():
			bot.allow_airborne_shoves = true
			bot.set_fry_spawn(_fry_spawn(Net.participants.find(id), Net.participants.size()))


func _clear_online_racers() -> void:
	for bot: RaceBot in _online_bots.values():
		_bots.erase(bot)
		_racers.erase(bot)
		bot.queue_free()
	_online_bots.clear()
	_bot_sample_times.clear()
	for puppet: SausagePuppet in _puppets.values():
		puppet.queue_free()
	_puppets.clear()


func _update_online_bots(delta: float) -> void:
	if _online_bots.is_empty():
		return
	var fry := Net.is_fry_match()
	var holder := _arena_racer(Net.fry.holder) if fry else null
	var target := _nearest_fry_rival(Net.fry, holder) if holder is RaceBot else null
	for id: int in _online_bots:
		var bot: RaceBot = _online_bots[id]
		if fry:
			if not Net.fry.alive.has(id):
				continue
			bot.advance_fry(delta, holder, target)
		else:
			bot.advance(delta, _racers, true)
			if bot.reached_finish() and not _claimed:
				_claimed = true
				Net.claim_finish(id)
		if fry and bot != holder:
			bot.wants_shoulder_check(delta, 0, true)
			continue
		var rival_id := 0
		var nearest := RaceShoulderChecks.REACH * RaceShoulderChecks.REACH
		for rival: int in Net.participants:
			if rival == id or (fry and (not Net.fry.alive.has(rival) or rival == _fry_blocked_target(id))):
				continue
			var racer := _arena_racer(rival)
			if not is_instance_valid(racer):
				continue
			var offset := racer.global_position - bot.global_position
			var distance := Vector2(offset.x, offset.z).length_squared()
			if distance <= nearest and absf(offset.y) <= (FRY_SHOVE_HEIGHT if fry else RaceShoulderChecks.MAX_HEIGHT_DIFFERENCE):
				nearest = distance
				rival_id = rival
		if bot.wants_shoulder_check(delta, rival_id, fry) and _net_timer <= delta:
			Net.bot_shove(id)


func _setup_input() -> void:
	var bindings := {
		"move_forward": [KEY_W, KEY_UP],
		"move_back": [KEY_S, KEY_DOWN],
		"move_left": [KEY_A, KEY_LEFT],
		"move_right": [KEY_D, KEY_RIGHT],
		"jump": [KEY_SPACE],
		"shoulder_check": [KEY_E],
	}
	for action: String in bindings:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		for key: Key in bindings[action]:
			var event := InputEventKey.new()
			event.physical_keycode = key
			InputMap.action_add_event(action, event)


func _play_input(event: InputEvent) -> void:
	if _fry_finished() or _hands_result_host >= 0:
		return
	if event.is_action_pressed("ui_cancel"):
		if _ui.paused:
			_resume()
		else:
			_pause()
		get_viewport().set_input_as_handled()
		return
	if _ui.paused:
		return
	if event.is_action_pressed("ui_left"):
		_cycle_spectator(-1)
	elif event.is_action_pressed("ui_right"):
		_cycle_spectator(1)
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var motion := event as InputEventMouseMotion
		_cam_yaw -= motion.screen_relative.x * MOUSE_SENSITIVITY
		_cam_pitch = clampf(_cam_pitch + motion.screen_relative.y * MOUSE_SENSITIVITY, -0.1, 1.1)
	elif event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _update_play(delta: float) -> void:
	if _room:
		return
	if _countdown_left > 0.0:
		_update_countdown(delta)
		return
	if _is_fry_mode():
		if _solo_fry != null:
			_solo_fry.advance(_play_time)
		_update_fry(delta)
		var match_state := Net.fry if Net.active else _solo_fry
		if match_state.round_number == 0 or match_state.finished():
			return
		var watching := not match_state.alive.has(_local_shoulder_id())
		if match_state.break_until > 0.0:
			_play_time += delta
			_shoulder_cooldown_left = maxf(0.0, _shoulder_cooldown_left - delta)
			if _solo_fry != null:
				_shoulder_checks.advance(delta, {}, _track)
			if _fry_blast_center.is_finite():
				_ui.hide_spectator()
				_follow_camera(delta, false, _fry_blast_center - Vector3.UP)
			elif watching:
				_update_spectator_camera(delta, match_state.alive)
			return
		if watching:
			_play_time += delta
			if _solo_fry != null:
				_update_fry_bots(delta)
				_update_shoulder_checks(delta, false)
			if Net.active:
				_update_online_bots(delta)
				_update_net(delta, false)
			_update_spectator_camera(delta, match_state.alive, match_state.holder)
			return
	var hands := _is_hands_mode()
	if hands and not _update_hands(delta):
		_play_time += delta
		if _hands_result_host < 0 and _solo_hands != null:
			_update_shoulder_checks(delta, false)
		return
	_play_time += delta
	_shove_pose_left = maxf(0.0, _shove_pose_left - delta)
	_shoulder_cooldown_left = maxf(0.0, _shoulder_cooldown_left - delta)
	var was_on_floor := _body.is_on_floor()

	# Движение относительно камеры; в кооп-паузе сосиска просто стоит
	var controls := not _ui.paused
	var input := Input.get_vector("move_left", "move_right", "move_forward", "move_back") if controls else Vector2.ZERO
	var wish := Basis(Vector3.UP, _cam_yaw) * Vector3(input.x, 0.0, input.y)
	var speed := RaceRunner.RUN_SPEED
	if _is_fry_mode():
		var match_state := Net.fry if Net.active else _solo_fry
		speed = FryMatch.run_speed(match_state.holder == _local_shoulder_id())
	_body.step(delta, wish * speed, controls and Input.is_action_just_pressed("jump"), _track)
	if _body.jumped:
		_play_sfx("jump", 0.08)
	if _body.bumped:
		_play_sfx("bonk", 0.05)

	var on_floor := _body.is_on_floor()
	if on_floor and not was_on_floor:
		_land_squash = 1.0
		# Сход с края на ступеньку ниже — не приземление, шлёпаем только после полёта
		if _body.fall_speed > 4.0:
			_track.footfall(_body.global_position, _heading, 0.0, true)
			_play_sfx("land", 0.1)
	_land_squash = move_toward(_land_squash, 0.0, delta * 6.0)

	if not hands:
		_remember_safe_spot(delta)
	if not _falling and _body.global_position.y < FALL_WHISTLE_Y:
		_falling = true
		_play_sfx("fall", 0.05)
	if _solo_fry != null:
		_check_fry_fall(_local_shoulder_id(), _body.global_position)
	elif not hands and not Net.is_fry_match() and _body.global_position.y < RaceTrack.FALL_Y:
		_respawn()

	_animate_player(delta, on_floor, was_on_floor)
	_follow_camera(delta)
	if _ui.fade.visible:
		_set_fade(1.0 - smoothstep(0.0, 0.5, _play_time))
	var shoulder_pressed := controls and Input.is_action_just_pressed("shoulder_check") and _shoulder_cooldown_left <= 0.0
	if hands:
		if Net.active:
			if shoulder_pressed or was_on_floor != on_floor:
				_net_timer = 0.0
			_update_net(delta)
		_update_shoulder_checks(delta, shoulder_pressed)
		return
	_ui.timer.text = _format_time(_play_time)
	if Net.active:
		if Net.race_running and (was_on_floor != on_floor or (shoulder_pressed and not Net.is_fry_match())):
			_net_timer = 0.0
		_update_online_bots(delta)
		_update_net(delta)
		if Net.mode == GameMode.Kind.RACE and _body.reached_finish() and Net.race_running and not _claimed:
			# Сервер объявляет финиш всем игрокам
			_claimed = true
			Net.claim_finish()
		if _playing and Net.race_running and (not Net.is_fry_match() or Net.fry.alive.has(_local_shoulder_id())):
			_update_shoulder_checks(delta, shoulder_pressed)
	elif _solo_fry != null:
		_update_fry_bots(delta)
		_update_shoulder_checks(delta, shoulder_pressed)
	elif not _room:
		_update_solo(delta)
		if _playing and not _bots.is_empty():
			_update_shoulder_checks(delta, shoulder_pressed)


func _update_countdown(delta: float) -> void:
	_body.step(delta, Vector3.ZERO, false, _track)
	_animate_player(delta, _body.is_on_floor())
	_follow_camera(delta)

	var previous := ceili(_countdown_left)
	_countdown_left = maxf(_countdown_left - delta, 0.0)
	var nearest_second := roundf(_countdown_left)
	if is_equal_approx(_countdown_left, nearest_second):
		_countdown_left = nearest_second
	var count := ceili(_countdown_left)
	if count != previous:
		_ui.show_countdown(count)
		_play_sfx("countdown" if count > 0 else "whistle")
		if count == 0:
			_track.set_physics_process(true)


func _update_solo(delta: float) -> void:
	if _bots.is_empty():
		if _body.reached_finish():
			_start_cutscene()
		return
	var player_progress := _track.progress_at(_body.global_position)
	var place := 1
	var winner: RaceBot
	for bot in _bots:
		if delta > 0.0:
			bot.advance(delta, _racers, _shoulder_checks.can_try(bot.get_instance_id()))
		if _track.progress_at(bot.global_position) > player_progress:
			place += 1
		if bot.reached_finish() and (winner == null or bot.global_position.length_squared() < winner.global_position.length_squared()):
			winner = bot
	_ui.set_place(place, _bots.size() + 1)
	if _body.reached_finish():
		_start_cutscene("", _play_time, Vector3.INF, true)
	elif winner != null:
		_sausage_skin.albedo_color = winner.racer_color
		_sausage_limbs.albedo_color = winner.racer_color.darkened(0.15)
		_start_cutscene(winner.racer_name, _play_time, winner.global_position)
		if _cam_from_pos.distance_squared_to(_slide_from) > 100.0:
			_cam_from_pos = _slide_from + Vector3(-3.5, 2.1, 4.2)


func _animate_player(delta: float, on_floor: bool, can_step := false) -> void:
	var flat_velocity := _body.horizontal_velocity
	if flat_velocity.length() > 0.1:
		_heading = lerp_angle(_heading, atan2(flat_velocity.x, flat_velocity.z), 1.0 - exp(-12.0 * delta))
	var pace := _body.pace
	var amount := minf(pace, 1.0) if on_floor and not _body.slipping else 0.0
	var previous_step := floori(_run_phase / PI)
	_run_phase += delta * STEP_RATE * minf(pace, 1.3)

	var stride := floori(_run_phase / PI)
	if can_step and on_floor and pace > 0.15 and stride != previous_step:
		_track.footfall(_body.global_position, _heading, -1.0 if stride % 2 == 0 else 1.0, false)

	var bob := absf(sin(_run_phase)) * 0.16 * amount
	_sausage.position = _body.global_position + Vector3.UP * (STAND_Y + bob)
	_sausage.quaternion = _run_rotation(_heading, minf(pace, 1.0))
	if on_floor and _body.slipping:
		_sausage.quaternion = _run_rotation(_heading, -1.6)
		_set_squash(0.92)
		_legs[0].rotation.x = -0.25
		_legs[1].rotation.x = 0.4
		for arm in _arms:
			arm.rotation.x = -1.1
	elif on_floor:
		# В движении пружинит от шагов, на месте — «дышит», после приземления сплющивается
		_set_squash(1.0 + 0.06 * cos(_run_phase * 2.0) * amount
			+ 0.02 * sin(_play_time * 3.0) * (1.0 - amount) - 0.2 * _land_squash)
		_swing_limbs(_run_phase, amount)
	else:
		# В полёте вытягивается по скорости и раскидывает руки
		_set_squash(1.0 + clampf(_body.velocity.y * 0.02, -0.12, 0.15))
		_legs[0].rotation.x = 0.4
		_legs[1].rotation.x = -0.4
		for arm in _arms:
			arm.rotation.x = -2.2
	SausagePuppet.animate_shove(_sausage, _arms, _shove_direction, _shove_pose_left)

	_animate_sausage_shadow(0.0, _body.ground_below())
	_animate_face(0.0)
	if fmod(_play_time, 3.7) > 3.57:
		for eye in _eyes:
			eye.scale = Vector3(1.0, 0.12, 1.0)


func _remember_safe_spot(delta: float) -> void:
	# Не возрождаемся на скользком полу или на движущихся лаймах.
	var floor_hit := _body.get_last_slide_collision()
	if not _body.is_on_floor() or _body.slipping or floor_hit == null or floor_hit.get_collider() is AnimatableBody3D:
		return
	_safe_timer -= delta
	if _safe_timer > 0.0:
		return
	_safe_timer = 0.05
	var pos := _body.global_position
	# slipping считается по позиции до шага, поэтому кадр въезда на масло проверяем отдельно
	if _track.oil_drift_at(pos) != Vector3.ZERO:
		return
	if not _safe_spots.is_empty() and _safe_spots.back().distance_to(pos) < 0.05:
		return
	_safe_spots.append(pos)
	if _safe_spots.size() > 40:
		_safe_spots.pop_front()


func _respawn() -> void:
	# Последняя опора — у самого края, поэтому отступаем по своим следам назад
	var spot := _track.spawn_point
	if not _safe_spots.is_empty():
		var edge: Vector3 = _safe_spots.back()
		spot = edge
		for i in range(_safe_spots.size() - 1, -1, -1):
			var candidate: Vector3 = _safe_spots[i]
			spot = candidate
			if Vector2(candidate.x - edge.x, candidate.z - edge.z).length() >= RESPAWN_BACKOFF:
				break
	_shove_pose_left = 0.0
	_teleport(spot)
	_net_timer = 0.0
	_falling = false
	_play_sfx("pop", 0.1)
	for leg in _legs:
		_spawn_puff(leg)


func _teleport(spot: Vector3) -> void:
	_body.teleport(spot)
	_animate_player(0.0, true)
	_follow_camera(0.0, true)


func _fry_spawn(slot: int, total: int) -> Vector3:
	var angle := TAU * slot / total
	return _track.spawn_point + Vector3(cos(angle), 0.0, sin(angle)) * RaceTrack.FRY_SPAWN_RADIUS


func _spawn_heading() -> float:
	if _is_fry_mode() or _is_hands_mode():
		var inward := _track.spawn_point - _spawn_spot()
		if not inward.is_zero_approx():
			return atan2(inward.x, inward.z)
	return _track.spawn_heading


func _spawn_spot() -> Vector3:
	if _is_hands_mode():
		if not Net.active:
			return HandsRound.spawn(0, _bots.size() + 1)
		var ids: Array = Net.hands.participants
		var slot := ids.find(Net.local_id)
		return HandsRound.CENTER if slot < 0 else HandsRound.spawn(slot, ids.size())
	if _solo_fry != null:
		return _fry_spawn(0, _bots.size() + 1)
	if not Net.active:
		return _track.spawn_point
	if Net.is_fry_match():
		var slot := Net.participants.find(Net.local_id)
		return _track.spawn_point if slot < 0 else _fry_spawn(slot, Net.participants.size())
	# Раскидываем игроков поперёк старта, чтобы не стояли друг в друге
	var slot := Net.local_id % 7 - 3
	return _track.spawn_point + Vector3(0.0, 0.0, slot * SPAWN_SPREAD)


func _format_time(seconds: float) -> String:
	return "%d:%04.1f" % [int(seconds) / 60, fmod(seconds, 60.0)]


func _follow_camera(delta: float, snap := false, focus := Vector3.INF) -> void:
	# Цель — ноги без покачивания от шагов, иначе камера трясётся при беге
	var feet := _body.global_position if _playing else Vector3(_sausage.position.x, 0.0, _sausage.position.z)
	var target := (feet if focus == Vector3.INF else focus) + Vector3.UP

	var offset := Basis(Vector3.UP, _cam_yaw) * Basis(Vector3.RIGHT, -_cam_pitch) * Vector3(0.0, 0.0, CAMERA_DISTANCE)
	var desired := target + offset
	desired.y = maxf(desired.y, target.y - 0.7)
	var pos := desired if snap else _camera.global_position.lerp(desired, 1.0 - exp(-10.0 * delta))
	_camera.look_at_from_position(pos, target, Vector3.UP)


## Победитель заходит к торцу булочки с точки, в которой он финишировал.
func _start_cutscene(winner_nick := "", time := -1.0, winner_feet := Vector3.INF, player_won := false) -> void:
	_playing = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	for puppet: SausagePuppet in _puppets.values():
		puppet.queue_free()
	_puppets.clear()
	for bot in _bots:
		bot.queue_free()
	_bots.clear()
	_racers.clear()
	_reset_shoulder_checks()
	if time < 0.0:
		time = _play_time
	_ui.show_finish(winner_nick, _format_time(time), player_won, "Сейчас вернёмся в комнату %s" % Net.code if Net.active else "")
	var feet := _body.global_position if winner_feet == Vector3.INF else winner_feet
	_slide_from = feet
	var to_bun := LIE_POS - _slide_from
	_q_approach = _run_rotation(atan2(to_bun.x, to_bun.z), 0.0)
	_seamless = true
	_cam_from_pos = _camera.global_position
	_cam_from_look = _slide_from + Vector3.UP
	_t = RUN_END


## Соло-финиш не уходит в затемнение: сосиска празднует в булочке,
## пока игрок не выберет «Ещё раз» или «В меню».
func _start_encore() -> void:
	_encore = true
	_encore_t = 0.0
	_encore_from_pos = _camera.global_position
	_set_fade(0.0)
	_ui.show_result_actions()
	_play_sfx("fanfare")
	finished.emit()


func _update_encore(delta: float) -> void:
	_encore_t += delta
	var e := _encore_t
	var joy := _joy(0.0)
	var shimmy := pow(0.5 + 0.5 * sin(e * 2.5), 3.0) * joy
	var roll := sin(e * 9.0) * (0.16 + 0.16 * shimmy) * joy
	var yaw := sin(e * 6.3) * 0.05 * joy
	_sausage.position = LIE_POS + Vector3(sin(e * 7.0) * 0.12 * shimmy, 0.0, sin(roll) * 0.06)
	_sausage.quaternion = Quaternion(Vector3.UP, yaw) * Quaternion(Vector3.RIGHT, roll) * _q_lie
	_sausage.scale = Vector3(1.0 + 0.05 * shimmy, 1.0 - 0.08 * shimmy, 1.0 + 0.04 * shimmy)
	_pose_bun(0.04 * shimmy, 0.1 * shimmy)
	_animate_face(HAPPY_END + e)

	# Из вида сверху камера уходит в медленный облёт; точка взгляда ниже булочки,
	# чтобы сосиска была в верхней половине кадра, а карточка с кнопками — в нижней
	var angle := e * ENCORE_ORBIT_SPEED
	var orbit := LIE_POS + Vector3(sin(angle) * ENCORE_ORBIT_RADIUS, 2.4, cos(angle) * ENCORE_ORBIT_RADIUS)
	var k := smoothstep(0.0, 1.6, e)
	var look := ENCORE_LOOK.lerp(LIE_POS + Vector3.DOWN * 0.9, k)
	_camera.look_at_from_position(_encore_from_pos.lerp(orbit, k), look, Vector3.UP)
	_ui.result.modulate.a = smoothstep(0.2, 0.7, e)


# --- Толчок руками ---

func _update_shoulder_checks(delta: float, shoulder_pressed: bool) -> void:
	var racers: Dictionary[int, RaceShoulderChecks.Racer] = {}
	var local_id := _local_shoulder_id()
	for racer in _racers:
		if racer.can_shoulder_check():
			var motion := racer.horizontal_velocity
			var racer_id := local_id if racer == _body else racer.get_instance_id()
			var heading := _heading if racer == _body else atan2(motion.x, motion.z)
			racers[racer_id] = RaceShoulderChecks.Racer.new(racer.global_position, heading)
	var now := Time.get_ticks_msec()
	for peer_id in _remote_shoulder_racers:
		var remote := _remote_shoulder_racers[peer_id]
		if now - remote.sampled_msec <= SHOULDER_STATE_TIMEOUT_MS:
			racers[peer_id] = remote
	if _is_fry_mode():
		var match_state := Net.fry if Net.active else _solo_fry
		for peer_id in racers.keys():
			if not match_state.alive.has(peer_id):
				racers.erase(peer_id)
	elif _is_hands_mode():
		var alive: Array = Net.hands.alive if Net.active else _solo_hands.state.alive
		for peer_id in racers.keys():
			if not alive.has(peer_id):
				racers.erase(peer_id)
	if Net.is_fry_match():
		_update_online_fry_input(shoulder_pressed)
		return
	if Net.active:
		if shoulder_pressed:
			Net.request_shoulder_check()
	else:
		_shoulder_checks.advance(delta, racers, _track)
		if shoulder_pressed:
			_queue_shoulder_request(local_id)
		for peer_id in _shoulder_requests.keys():
			if _shoulder_requests[peer_id] < _play_time or _shoulder_checks.try_start(peer_id, racers, _fry_blocked_target(peer_id)):
				_shoulder_requests.erase(peer_id)
		for bot in _bots:
			var bot_id := bot.get_instance_id()
			if _solo_fry != null and bot_id != _solo_fry.holder:
				bot.wants_shoulder_check(delta, 0, true)
				continue
			var excluded := _fry_blocked_target(bot_id)
			if bot.wants_shoulder_check(delta, _shoulder_checks.nearest_target(bot_id, racers, excluded), _solo_fry != null):
				_shoulder_checks.try_start(bot_id, racers, excluded)
	_ui.set_shoulder_ready(_shoulder_cooldown_left <= 0.0
		and _shoulder_checks.nearest_target(local_id, racers, _fry_blocked_target(local_id)) != 0)


func _local_shoulder_id() -> int:
	return Net.local_id if Net.active else _body.get_instance_id()


func _reset_shoulder_checks() -> void:
	_shove_pose_left = 0.0
	if _sausage != null:
		SausagePuppet.animate_shove(_sausage, _arms, Vector3.ZERO, 0.0)
	_shoulder_cooldown_left = 0.0
	_remote_shoulder_racers.clear()
	_shoulder_requests.clear()
	_fry_history.clear()
	_fry_buffer_until = 0
	_fry_pending_until = 0
	_predicted_fry_windup = false
	_last_fry_sample_msec = 0
	_shoulder_checks.reset()
	_ui.clear_shoulder_hint()


func _queue_shoulder_request(peer_id: int) -> void:
	if _playing:
		_shoulder_requests[peer_id] = _play_time + RaceShoulderChecks.INPUT_BUFFER


func _local_net_state() -> Array:
	_last_fry_sample_msec = maxi(Net.host_msec(), _last_fry_sample_msec + 1)
	return [_body.global_position, _heading, _body.pace, _body.is_on_floor(),
		Net.race_running and _body.can_shoulder_check(), Net.race_seed, _last_fry_sample_msec]


func _record_fry_sample(peer_id: int, state: Array) -> bool:
	var sample := FryPassHistory.Sample.new(state)
	if absi(Net.host_msec() - sample.msec) > FRY_REWIND_MS:
		return false
	if not _fry_history.has(peer_id):
		_fry_history[peer_id] = FryPassHistory.new()
	return _fry_history[peer_id].add(sample)


func _update_online_fry_input(pressed: bool) -> void:
	var local_id := _local_shoulder_id()
	var now := Time.get_ticks_msec()
	var can_press := Net.fry.alive.has(local_id) and _body.can_shoulder_check() \
		and _shoulder_cooldown_left <= 0.0 and now >= _fry_pending_until
	var closest := RaceShoulderChecks.REACH * RaceShoulderChecks.REACH
	var selected := 0
	var view_msec := 0
	var locked_in_reach := 0
	var direction := Vector3(sin(_heading), 0.0, cos(_heading))
	if can_press:
		var attacker := RaceShoulderChecks.Racer.new(_body.global_position, _heading)
		var excluded := _fry_blocked_target(local_id)
		for id: int in _fry_history:
			var puppet := _puppets.get(id) as SausagePuppet
			if not Net.fry.alive.has(id) or (puppet == null and not _online_bots.has(id)):
				continue
			var viewed_at := roundi(puppet.displayed_msec) if puppet != null else _bot_sample_times.get(id, 0) as int
			var target := _fry_history[id].at(viewed_at)
			if target == null or not target.eligible or Net.host_msec() - viewed_at > FRY_REWIND_MS \
					or not RaceShoulderChecks.in_reach(attacker, target, RaceShoulderChecks.REACH, FRY_SHOVE_HEIGHT):
				continue
			if id == excluded:
				locked_in_reach = id
				continue
			var distance := Vector2(target.feet.x - attacker.feet.x, target.feet.z - attacker.feet.z).length_squared()
			if distance <= closest:
				closest = distance
				selected = id
				view_msec = viewed_at
				direction = RaceShoulderChecks.aim_at(attacker, target)
	_ui.set_shoulder_ready(selected != 0)
	if pressed and can_press and _fry_buffer_until == 0:
		_fry_input_id += 1
		Net.trace_pass(local_id, _fry_input_id, "input")
		_fry_buffer_until = now + roundi(RaceShoulderChecks.INPUT_BUFFER * 1000)
		_predicted_fry_windup = true
		_shove_direction = direction
		_shove_pose_left = RaceShoulderChecks.WINDUP_TIME + RaceShoulderChecks.FOLLOW_THROUGH_TIME
	if _fry_buffer_until != 0 and (selected != 0 or locked_in_reach != 0 or now >= _fry_buffer_until):
		_fry_buffer_until = 0
		_fry_pending_until = now + 1200
		_shove_direction = direction
		Net.request_fry_pass(_fry_input_id, selected if selected != 0 else locked_in_reach, view_msec, _local_net_state())


func _resolve_local_fry_attempt(attempt_id: int, result: String) -> void:
	if attempt_id != _fry_input_id:
		return
	_fry_pending_until = 0
	_predicted_fry_windup = false
	if result.begins_with("reject"):
		_shove_pose_left = minf(_shove_pose_left, RaceShoulderChecks.FOLLOW_THROUGH_TIME)


func _on_shoulder_windup(attacker_id: int, target_id: int, direction: Vector3) -> void:
	_show_shoulder_windup(attacker_id, target_id, direction)


func _show_shoulder_windup(attacker_id: int, target_id: int, direction: Vector3) -> void:
	if not _playing:
		return
	var local_id := _local_shoulder_id()
	if target_id == local_id:
		_ui.show_shoulder_warning(_body.allow_airborne_shoves)
	if attacker_id == local_id:
		_shove_direction = direction
		if not _predicted_fry_windup:
			_shove_pose_left = RaceShoulderChecks.WINDUP_TIME + RaceShoulderChecks.FOLLOW_THROUGH_TIME
		_predicted_fry_windup = false
		_shoulder_cooldown_left = RaceShoulderChecks.COOLDOWN
	elif _online_bots.has(attacker_id):
		_online_bots[attacker_id].show_shoulder_windup(direction)
	elif Net.active:
		var puppet := _puppets.get(attacker_id) as SausagePuppet
		if puppet != null:
			puppet.show_shoulder_windup(direction)
	else:
		var bot := instance_from_id(attacker_id) as RaceBot
		if bot != null:
			bot.show_shoulder_windup(direction)


func _on_shoulder_hit(attacker_id: int, target_id: int, impulse: Vector3) -> void:
	_apply_shoulder_hit(attacker_id, target_id, impulse)
	if _solo_fry != null:
		_solo_fry.pass_to(attacker_id, target_id, _play_time)


func _on_online_shoulder_hit(attacker_id: int, target_id: int, direction: Vector3, position: Vector3) -> void:
	if _playing and not Net.is_fry_match() and not Net.is_hands_match():
		var side := _track.side_at(position)
		if direction.dot(side) < -0.1:
			side = -side
		direction = (side + direction * 0.14).normalized()
	_apply_shoulder_hit(attacker_id, target_id, direction * RaceShoulderChecks.SIDE_IMPULSE
		+ Vector3.UP * RaceShoulderChecks.LIFT_IMPULSE)


func _apply_shoulder_hit(attacker_id: int, target_id: int, impulse: Vector3) -> void:
	if not _playing:
		return
	var local_id := _local_shoulder_id()
	if attacker_id == local_id:
		_play_sfx("bonk", 0.05)
	if target_id == local_id:
		_body.receive_shoulder_hit(impulse)
	elif _online_bots.has(target_id):
		_online_bots[target_id].receive_shoulder_hit(impulse)
	elif not Net.active:
		var bot := instance_from_id(target_id) as RaceBot
		if bot != null:
			bot.receive_shoulder_hit(impulse)


func _is_fry_mode() -> bool:
	return _solo_fry != null or Net.is_fry_match()


func _fry_finished() -> bool:
	return _solo_fry.finished() if _solo_fry != null else Net.fry_finished()


func _fry_blocked_target(attacker_id: int) -> int:
	if not _is_fry_mode():
		return 0
	var match_state := Net.fry if Net.active else _solo_fry
	return match_state.blocked_target(attacker_id, Net.race_elapsed() if Net.active else _play_time)


func _arena_racer(id: int) -> Node3D:
	if id == _local_shoulder_id():
		return _body
	if Net.active:
		return _online_bots.get(id) if _online_bots.has(id) else _puppets.get(id) as SausagePuppet
	return instance_from_id(id) as RaceRunner


func _arena_name(id: int) -> String:
	if Net.active:
		return Net.nick_of(id)
	if id == _body.get_instance_id():
		return "Ты"
	var bot := instance_from_id(id) as RaceBot
	return bot.racer_name


func _spectator_targets(alive: Array) -> Array[int]:
	var targets: Array[int] = []
	for id: int in alive:
		var racer := _arena_racer(id)
		if is_instance_valid(racer) and racer.visible:
			targets.append(id)
	return targets


func _cycle_spectator(direction: int) -> void:
	var alive: Array
	if _is_fry_mode():
		var match_state := Net.fry if Net.active else _solo_fry
		if match_state.round_number == 0:
			return
		alive = match_state.alive
	elif _is_hands_mode():
		var state := Net.hands if Net.active else _solo_hands.state
		alive = state.alive
	else:
		return
	if alive.has(_local_shoulder_id()):
		return
	get_viewport().set_input_as_handled()
	var targets := _spectator_targets(alive)
	if targets.size() > 1:
		var current := maxi(0, targets.find(_spectator_id))
		_spectator_id = targets[posmod(current + direction, targets.size())]


func _update_spectator_camera(delta: float, alive: Array, preferred_id := 0, fallback := Vector3.INF) -> void:
	var targets := _spectator_targets(alive)
	if targets.is_empty():
		_spectator_id = 0
		_ui.show_spectator("", false)
		if fallback.is_finite():
			_follow_camera(delta, false, fallback)
		return

	if not targets.has(_spectator_id):
		_spectator_id = preferred_id if targets.has(preferred_id) else targets[0]
	var target := _arena_racer(_spectator_id)
	_follow_camera(delta, false, target.global_position)
	_ui.show_spectator(_arena_name(_spectator_id), targets.size() > 1)


func _nearest_fry_rival(match_state: FryMatch, holder: Node3D) -> Node3D:
	var nearest := INF
	var target: Node3D
	var excluded := _fry_blocked_target(match_state.holder)
	for id in match_state.alive:
		if id == match_state.holder or id == excluded:
			continue
		var rival := _arena_racer(id)
		if not is_instance_valid(rival) or rival.global_position.y < -0.5:
			continue
		var distance := holder.global_position.distance_squared_to(rival.global_position)
		if distance < nearest:
			target = rival
			nearest = distance
	return target


func _update_fry_bots(delta: float) -> void:
	var holder := _arena_racer(_solo_fry.holder)
	var target := _nearest_fry_rival(_solo_fry, holder) if holder is RaceBot else null
	for bot in _bots:
		if _solo_fry.alive.has(bot.get_instance_id()):
			bot.advance_fry(delta, holder, target)
			_check_fry_fall(bot.get_instance_id(), bot.global_position)
			if holder != null and not _solo_fry.alive.has(holder.get_instance_id()):
				break


func _check_fry_fall(id: int, feet: Vector3) -> void:
	if feet.y >= FryMatch.FALL_OUT_Y:
		return
	_solo_fry.eliminate_fall(id, _play_time)


func _set_fry_protected(id: int, protected: bool) -> void:
	if id == 0:
		return
	if id == _local_shoulder_id():
		if _fry_shell_meshes[0].material_overlay != (SausagePuppet.FRY_SHELL if protected else null):
			SausagePuppet.apply_fry_shell(_fry_shell_meshes, protected)
	else:
		var racer := _arena_racer(id)
		if racer is SausagePuppet or racer is RaceBot:
			racer.set_fry_protected(protected)


func _reset_fry_view() -> void:
	if _fry_result_delay >= 0.0:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_fry_result_delay = -1.0
	_fry_warning_second = 0
	_fry_seen_round = 0
	_fry_blast_center = Vector3.INF
	_fry_protected_id = 0
	_set_fry_protected(_local_shoulder_id(), false)
	_sausage.show()
	_ui.show_fry_countdown(0)
	for puppet: SausagePuppet in _puppets.values():
		puppet.set_fry_protected(false)
		puppet.hide()


func _update_fry(delta: float) -> void:
	var match_state := Net.fry if Net.active else _solo_fry
	if match_state.round_number == 0:
		return
	if _fry_seen_round != match_state.round_number:
		_fry_blast_center = Vector3.INF
		if _fry_seen_round > 0 and match_state.last_eliminated != 0:
			var eliminated := _arena_racer(match_state.last_eliminated)
			if is_instance_valid(eliminated):
				_fry_blast_center = eliminated.global_position + Vector3.UP * 2.95
				_fry_explode(_fry_blast_center)
			_shoulder_requests.clear()
			_fry_buffer_until = 0
			_predicted_fry_windup = false
		_fry_seen_round = match_state.round_number

	var local_id := _local_shoulder_id()
	var playing := match_state.alive.has(local_id)
	_sausage.visible = playing
	if not playing:
		_sausage_shadow.hide()
		_ui.clear_shoulder_hint()
	for bot in _bots:
		if not Net.active:
			bot.visible = match_state.alive.has(bot.get_instance_id())
	for id: int in _online_bots:
		_online_bots[id].visible = match_state.alive.has(id)
	for id: int in _puppets:
		if not match_state.alive.has(id):
			(_puppets[id] as SausagePuppet).hide()

	var now := Net.race_elapsed() if Net.active else _play_time
	var blocked_id := match_state.blocked_target(match_state.holder, now)
	if _fry_protected_id != blocked_id:
		_set_fry_protected(_fry_protected_id, false)
		_fry_protected_id = blocked_id
	_set_fry_protected(blocked_id, true)

	if match_state.break_until > 0.0:
		_fry_marker.hide()
		_fry_warning_second = 0
		_ui.show_fry_countdown(0)
		_ui.clear_shoulder_hint()
		var next := "Следующий раунд" if match_state.alive.size() > 1 else "Итоги матча"
		_ui.show_fry_round("Бум!", next, false)
		_update_fry_roster(match_state, playing)
		return

	if match_state.finished():
		_ui.hide_spectator()
		_fry_marker.hide()
		_ui.show_fry_countdown(0)
		if _fry_result_delay < 0.0:
			_fry_result_delay = 0.0 if match_state.last_eliminated != 0 else 0.95
		elif _fry_result_delay > 0.0:
			_fry_result_delay = maxf(0.0, _fry_result_delay - delta)
		else:
			_ui.set_arena_restart_available(not Net.active)
			return
		if _fry_result_delay == 0.0:
			var title := "Матч окончен"
			if not match_state.alive.is_empty():
				var winner := match_state.alive[0]
				title = "Ты победил!" if winner == local_id else "Победитель — %s" % _arena_name(winner)
			var message := "Последний на арене" if not match_state.alive.is_empty() else "На арене никого не осталось"
			_ui.show_arena_result(title, message, not Net.active or Net.is_host())
			_ui.set_arena_restart_available(not Net.active)
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		return

	var carrying := match_state.holder == local_id
	var holder := "Бомба у игрока %s" % _arena_name(match_state.holder)
	if carrying:
		holder = "Бомба у тебя! Подойди к сопернику и нажми E"
		if Net.is_fry_match():
			holder = "Бомба у тебя! E рядом с соперником, даже в прыжке"
		if blocked_id != 0:
			holder = "Возврат игроку %s через %.1f с" % [_arena_name(blocked_id), match_state.return_unlock_at - now]
	var seconds := ceili(maxf(0.0, match_state.deadline - now))
	var warning := seconds if seconds <= 3 else 0
	if warning != _fry_warning_second:
		_fry_warning_second = warning
		if warning > 0:
			_play_sfx("countdown")
	_ui.show_fry_countdown(warning)
	_ui.show_fry_round("Раунд %d  ·  %02d с" % [match_state.round_number, seconds], holder, carrying)
	_update_fry_roster(match_state, playing)
	var carrier := _arena_racer(match_state.holder)
	_fry_marker.visible = is_instance_valid(carrier)
	if _fry_marker.visible:
		_fry_marker.global_position = carrier.global_position + Vector3.UP * (2.95 + sin(_play_time * 5.0) * 0.10)
		_fry_marker.rotation.y = _play_time * 2.4
		var pulse := 1.0 + 0.12 * sin(now * 22.0) if warning > 0 else 1.0
		_fry_marker.scale = Vector3.ONE * pulse


func _update_fry_roster(match_state: FryMatch, playing: bool) -> void:
	var survivors := PackedStringArray()
	var bots_alive := 0
	for id in match_state.alive:
		if (Net.active and id < 0) or (not Net.active and id != _local_shoulder_id()):
			bots_alive += 1
		else:
			survivors.append(_arena_name(id))
	if bots_alive > 0:
		survivors.append("Ботов: %d" % bots_alive)
	var footer := "Ты наблюдаешь" if not playing else "Падение за край — выбывание"
	if Net.active and not Net.latency_label().is_empty():
		footer += "\n" + Net.latency_label()
	_ui.set_room("В игре · %d" % match_state.alive.size(), "\n".join(survivors), footer)


func _fry_explode(center: Vector3) -> void:
	var level := GameSettings.violence
	var cartoon := level == GameSettings.Violence.CARTOON
	var realistic := level == GameSettings.Violence.REALISTIC
	_play_sfx(BLAST_SOUNDS[level])
	var blast := Node3D.new()
	blast.name = "BombBlast"
	_track.add_child(blast)
	blast.global_position = center
	var voice := AudioStreamPlayer3D.new()
	voice.name = "BlastVoice"
	voice.stream = BLAST_YELP if cartoon else BLAST_VOICE
	voice.volume_db = BLAST_VOICE_VOLUME[level]
	voice.unit_size = 9.0
	voice.position.y = -1.65
	blast.add_child(voice)
	voice.play()
	var motion := blast.create_tween().set_parallel().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	_fry_blast_motion = motion
	var puffs := _sphere(1.0, 16, 8)
	var flash := _mesh(blast, puffs, _flat(Color("#fff5b3") if not realistic else Color("#ffdfb5")))
	flash.scale = Vector3.ONE * 0.30
	var flash_rise := 0.045 if realistic else 0.10
	motion.tween_property(flash, "scale", Vector3.ONE * (2.1 if realistic else 1.55), flash_rise) \
			.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	motion.tween_property(flash, "scale", Vector3.ZERO, 0.10).set_delay(flash_rise)

	if not realistic:
		var ring := TorusMesh.new()
		ring.inner_radius = 0.86
		ring.outer_radius = 1.0
		ring.rings = 32
		ring.ring_segments = 8
		var pulse := _mesh(blast, ring, _flat(Color("#fff39c") if cartoon else Color("#ffcd54")))
		pulse.scale = Vector3(0.55, 0.8, 0.55)
		var pulse_scale := Vector3(3.2, 0.4, 3.2) if cartoon else Vector3(4.3, 0.02, 4.3)
		motion.tween_property(pulse, "scale", pulse_scale, 0.33).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		motion.tween_property(pulse, "scale", Vector3.ZERO, 0.12).set_delay(0.33)

	var smoke := _toon(Color("#ffe2a1") if cartoon else Color("#f47730"), false)
	var smoke_color := Color("#fbe4d8") if cartoon else Color("#514659")
	if realistic:
		smoke_color = Color("#332e2d")
	motion.tween_property(smoke, "albedo_color", smoke_color, 0.28 if realistic else 0.35).set_delay(0.12)
	var puff_count := 12 if realistic else 8
	var spread_time := 1.07 if realistic else 0.71
	for index in puff_count:
		var angle := TAU * index / puff_count
		var direction := Vector3(cos(angle), randf_range(-0.28, 0.75), sin(angle))
		var puff := _mesh(blast, puffs, smoke, direction * 0.35)
		puff.scale = Vector3.ONE * 0.12
		var destination := direction * (1.65 if realistic else 1.3) + Vector3.UP * (1.5 if realistic else 0.55)
		motion.tween_property(puff, "position", destination, spread_time).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		motion.tween_property(puff, "scale", Vector3.ONE * randf_range(0.52, 0.84), 0.24).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		motion.tween_property(puff, "scale", Vector3.ZERO, 0.34).set_delay(spread_time - 0.34)

	var spark := _sphere(1.0, 6, 3)
	var gold := _flat(Color("#ffdf73"))
	var accent := _flat(Color("#96d9db") if cartoon else Color("#ff8738"))
	for index in 16:
		var angle := TAU * index / 16.0
		var direction := Vector3(cos(angle), randf_range(-0.35, 0.85), sin(angle)).normalized()
		var fragment := _mesh(blast, spark, gold if index % 3 == 0 else accent, direction * 0.65)
		fragment.quaternion = Quaternion(Vector3.UP, direction)
		fragment.scale = Vector3(0.16, 0.18, 0.12) if cartoon else Vector3(0.10, randf_range(0.26, 0.53), 0.10)
		if cartoon:
			motion.tween_property(fragment, "rotation", fragment.rotation + Vector3(3.0, 4.0, 5.0), 0.52)
		motion.tween_property(fragment, "position", direction * randf_range(2.5, 4.4), 0.52).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		motion.tween_property(fragment, "scale", Vector3.ZERO, 0.29).set_delay(0.22)
	if realistic:
		var blood := _toon(Color("#8e1425"), false)
		blood.roughness = 0.24
		var drops := _sphere(0.09, 8, 4)
		for index in 24:
			var angle := TAU * index / 24.0
			var speed := randf_range(3.1, 8.0)
			var velocity := Vector3(cos(angle) * speed, randf_range(-0.7, 4.0), sin(angle) * speed)
			var start := Vector3.DOWN * 1.65
			var drop := _mesh(blast, drops, blood, start)
			drop.scale = Vector3(0.60, randf_range(1.3, 2.1), 0.60)
			var duration := randf_range(0.48, 0.68)
			motion.tween_method(func(time: float) -> void:
				var tangent := velocity - Vector3.UP * (13.0 * time)
				drop.position = start + velocity * time - Vector3.UP * (6.5 * time * time)
				drop.quaternion = Quaternion(Vector3.UP, tangent.normalized()),
				0.0, duration, duration)
			motion.tween_property(drop, "scale", Vector3.ZERO, 0.20).set_delay(duration - 0.20)
	motion.chain().tween_callback(blast.queue_free)


# --- Кооп ---

func _is_hands_mode() -> bool:
	return _solo_hands != null or Net.is_hands_match()


func _update_hands(delta: float) -> bool:
	var now := Net.host_msec() if Net.active else roundi(_play_time * 1000.0)
	var state := Net.hands if Net.active else _solo_hands.state
	if _solo_hands != null and not state.has("winner"):
		var wave: Dictionary = state.get("wave", {})
		for bot in _bots:
			if state.alive.has(bot.get_instance_id()):
				bot.advance_hands(delta, now, wave)
		var positions: Dictionary[int, Vector3] = {}
		for racer in _racers:
			positions[racer.get_instance_id()] = racer.global_position
		_solo_hands.advance(now, positions)
	var alive: Array = state.alive
	var local_id := _local_shoulder_id()
	var playing := alive.has(local_id)
	for bot in _bots:
		bot.visible = alive.has(bot.get_instance_id())
	_sausage.visible = playing
	if not playing:
		_sausage_shadow.hide()
		_ui.clear_shoulder_hint()
	for id: int in _puppets:
		if not alive.has(id):
			(_puppets[id] as SausagePuppet).hide()

	if state.has("winner"):
		var host := not Net.active or Net.is_host()
		if _hands_result_host != int(host):
			var winner := int(state.winner)
			var title := "Ничья"
			var message := "На арене никого не осталось"
			if winner != 0:
				title = "Ты победил!" if winner == local_id else "%s побеждает!" % _arena_name(winner)
				message = "Последний на арене"
			_ui.show_arena_result(title, message, host)
			_ui.set_arena_restart_available(not Net.active)
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			_hands_result_host = int(host)
		_show_hand_wave(now, {})
		_show_hand_falls(now, [])
		return false

	var wave: Dictionary = state.get("wave", {})
	var capture_focus := _show_hand_wave(now, wave)
	_show_hand_falls(now, state.get("falls", []))
	if not playing:
		if is_instance_valid(_own_hand_attack) and _own_hand_attack.capture_focus.is_finite():
			var target := _own_hand_attack.capture_focus + Vector3.UP * 0.9
			var view := _own_hand_attack.global_basis * Vector3(-5.2, 2.0, 4.0)
			var eye := target + view
			if _own_hand_attack.over_edge:
				eye.y = maxf(eye.y, 1.6)
			else:
				eye = _camera.global_position.lerp(eye, 1.0 - exp(-9.0 * delta))
			_camera.look_at_from_position(eye, target, Vector3.UP)
			_ui.hide_spectator()
		else:
			_update_spectator_camera(delta, alive, 0, capture_focus)
	var instruction := "Ты наблюдаешь"
	if playing:
		instruction = "WASD — бег · Мышь — камера" if wave.is_empty() else "Уворачивайся и держись подальше от края"
	_ui.show_hands_status(int(state.round), alive.size(), instruction, not playing)
	return playing


func _show_hand_wave(now: int, wave: Dictionary) -> Vector3:
	var stamp := int(wave.get("warnAt", -1))
	if _hands_wave != stamp:
		for attack in _hand_attacks:
			attack.hide()
			attack.queue_free()
		_hand_attacks.clear()
		_hands_wave = stamp
		_hands_slam_played = false
		_own_hand_attack = null
		if not wave.is_empty():
			for grab: Dictionary in wave.grabs:
				var angle := 0.68 if _hand_attacks.size() % 2 == 0 else -0.68
				var attack := HandAttack.new(grab.radius, angle)
				_track.add_child(attack)
				attack.global_position = Vector3(grab.x, 0.0, grab.z)
				_hand_attacks.append(attack)
			if not wave.resolved and now < int(wave.grabAt):
				_play_sfx("countdown", 0.05)
	var own_focus := Vector3.INF
	var nearby_focus := Vector3.INF
	var local_id := _local_shoulder_id()
	for index in _hand_attacks.size():
		var grab: Dictionary = wave.grabs[index]
		var attack := _hand_attacks[index]
		if wave.resolved and grab.has("caught"):
			var caught_id := int(grab.caught.id)
			_capture_racer(attack, caught_id)
			attack.animate(now, stamp, int(wave.grabAt), grab, true)
			if caught_id == local_id:
				_own_hand_attack = attack
				own_focus = attack.capture_focus
			elif attack.capture_focus.is_finite() and _camera.global_position.distance_squared_to(attack.capture_focus) \
					< _camera.global_position.distance_squared_to(nearby_focus):
				nearby_focus = attack.capture_focus
		else:
			attack.animate(now, stamp, int(wave.grabAt), grab, wave.resolved)
	var elapsed := now - int(wave.get("grabAt", now))
	var since_slam := elapsed - HandAttack.SLAM_MS
	var shake := clampf(1.0 - since_slam / 290.0, 0.0, 1.0) if since_slam >= 0 else 0.0
	_camera.h_offset = 0.16 * shake * sin(since_slam * 0.098)
	_camera.v_offset = 0.24 * shake * cos(since_slam * 0.075)
	if not wave.is_empty() and not _hands_slam_played and since_slam >= 0:
		_hands_slam_played = true
		if since_slam < 290:
			_play_sfx("land", 0.08)
	return own_focus if own_focus.is_finite() else nearby_focus


func _show_hand_falls(now: int, falls: Array) -> void:
	var active_ids: Array[int] = []
	for event: Dictionary in falls:
		var at := int(event.at)
		if now >= at + HandsRound.CHOP_MS:
			continue
		var id := int(event.caught.id)
		active_ids.append(id)
		if not _fall_attacks.has(id):
			var feet: Array = event.caught.feet
			# Bring the character back inside the rim so everyone can see the cuts.
			var limit := HandsRound.HALF_SIZE - 2.0
			var local_x := float(feet[0]) - HandsRound.CENTER.x
			var spot := Vector3(clampf(local_x, -limit, limit), 0.0, clampf(feet[2], -limit, limit))
			var attack := HandAttack.new(1.0, atan2(local_x, float(feet[2])))
			attack.over_edge = true
			_track.add_child(attack)
			attack.global_position = HandsRound.CENTER + spot
			_fall_attacks[id] = attack
			_capture_racer(attack, id)
		var attack := _fall_attacks[id]
		attack.animate(now, at - HandsRound.WARNING_MS, at, event, true)
		if id == _local_shoulder_id():
			_own_hand_attack = attack
	for id: int in _fall_attacks.keys():
		if not active_ids.has(id):
			_fall_attacks[id].hide()
			_fall_attacks[id].queue_free()
			_fall_attacks.erase(id)


func _capture_racer(attack: HandAttack, id: int) -> void:
	if attack.has_capture():
		return
	if id == _local_shoulder_id():
		attack.capture(_sausage)
		return
	var racer := _arena_racer(id)
	if racer is RaceBot or racer is SausagePuppet:
		attack.capture(racer.character_model())
	elif Net.active:
		# An observer can receive the elimination before the first movement packet.
		var color: Color = RaceBot.COLORS[-id - 1] if id < 0 else SausagePuppet.SAUSAGE_COLOR
		var puppet := SausagePuppet.new("", color)
		attack.add_child(puppet)
		attack.capture(puppet.character_model())
		puppet.free()


func _update_net(delta: float, send_local := true) -> void:
	_net_timer -= delta
	if _net_timer > 0.0:
		return
	_net_timer = NET_SEND_INTERVAL
	if send_local:
		Net.send_state(_local_net_state())
	if not _online_bots.is_empty():
		Net.send_bots(_online_bots, Net.host_msec())


func _on_race_started() -> void:
	if not _playing:
		return
	_room = false
	_ui.close_pause()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_clear_online_racers()
	_claimed = false
	_play_time = Net.race_elapsed()
	_build_track(Net.race_seed, _play_time)
	_spawn_online_bots()
	_safe_spots.clear()
	_safe_timer = 0.0
	_net_timer = 0.0
	_reset_shoulder_checks()
	_reset_fry_view()
	_ui.hide_arena_result()
	_ui.show_race(Net.mode == GameMode.Kind.RACE, false, Net.is_fry_match())
	if Net.mode == GameMode.Kind.RACE or Net.is_hands_match():
		_ui.show_shoulder_hint()
	_heading = _spawn_heading()
	_cam_yaw = _heading + PI
	_teleport(_spawn_spot())
	_play_sfx("whistle")


func _on_race_ended() -> void:
	if not _playing:
		return
	_room = true
	_clear_online_racers()
	_claimed = false
	_build_track(Net.race_seed, _play_time)
	_safe_spots.clear()
	_safe_timer = 0.0
	_net_timer = 0.0
	_reset_shoulder_checks()
	_reset_fry_view()
	_ui.hide_arena_result()
	_ui.show_room()
	_open_modes()
	_cam_yaw = _track.spawn_heading + PI
	_heading = _track.spawn_heading
	_teleport(_spawn_spot())
	_play_sfx("pop")


func _on_player_state(peer_id: int, state: Array) -> void:
	if not _playing or _room or Net.fry_finished():
		return
	if Net.is_hands_match() and not Net.hands.alive.has(peer_id):
		return
	if Net.is_fry_match():
		if not Net.fry.alive.has(peer_id) or not _record_fry_sample(peer_id, state):
			return
	if _online_bots.has(peer_id):
		_bot_sample_times[peer_id] = int(state[6])
		return
	if not _puppets.has(peer_id):
		var color: Color = RaceBot.COLORS[-peer_id - 1] if peer_id < 0 else SausagePuppet.SAUSAGE_COLOR
		var puppet := SausagePuppet.new(Net.nick_of(peer_id), color)
		puppet.footfall.connect(_on_remote_footfall)
		add_child(puppet)
		_puppets[peer_id] = puppet
	var puppet: SausagePuppet = _puppets[peer_id]
	puppet.apply_state(state)
	puppet.show()
	if not Net.race_running or (not Net.is_hands_match() and not Net.nicks.has(peer_id)):
		return
	if state.size() >= 6 and state[5] == Net.race_seed and state[4] == true \
			and state[0] is Vector3 and state[0].is_finite() and state[1] is float and is_finite(state[1]):
		_remote_shoulder_racers[peer_id] = RaceShoulderChecks.Racer.new(state[0], state[1])
	else:
		_remote_shoulder_racers.erase(peer_id)


func _on_remote_footfall(feet: Vector3, heading: float, side: float, landing: bool) -> void:
	if _playing:
		_track.footfall(feet, heading, side, landing)


func _on_player_left(peer_id: int) -> void:
	_shoulder_requests.erase(peer_id)
	_remote_shoulder_racers.erase(peer_id)
	_fry_history.erase(peer_id)
	if _puppets.has(peer_id):
		(_puppets[peer_id] as SausagePuppet).queue_free()
		_puppets.erase(peer_id)


func _on_winner_decided(peer_id: int, nick: String, time: float) -> void:
	if not _playing:
		return
	var feet := Vector3.INF
	var racer := _arena_racer(peer_id)
	if racer != null:
		feet = racer.global_position
	if peer_id < 0:
		var color: Color = RaceBot.COLORS[-peer_id - 1]
		_sausage_skin.albedo_color = color
		_sausage_limbs.albedo_color = color.darkened(0.15)
	_start_cutscene(nick, time, feet, peer_id == Net.local_id)


func _on_net_disconnected() -> void:
	_reset_shoulder_checks()
	# При потере соединения возвращаемся в меню
	if not _in_menu:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		get_tree().reload_current_scene.call_deferred()


# --- Пауза, перезапуск и выход ---

func _pause() -> void:
	if not _playing or _room or _fry_finished() or _hands_result_host >= 0:
		return
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if not Net.active:
		_track.set_physics_process(false)
		if _fry_blast_motion != null and _fry_blast_motion.is_valid():
			_fry_blast_motion.pause()
	var restart_text := "Начать заново"
	var room_text := "Настройки матча"
	var note := ""
	if Net.active:
		note = "Комната %s" % Net.code
		restart_text = ""
		room_text = "Вернуть всех в комнату" if Net.is_host() else ""
	_ui.open_pause(restart_text, note, room_text)


func _open_modes() -> void:
	if _room:
		_track.set_physics_process(false)
	_refresh_setup()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_ui.open_modes()


func _refresh_setup() -> void:
	if not Net.active:
		_ui.set_match_setup(_solo_mode, GameSettings.bot_count, GameSettings.bot_difficulty,
			false, true, "", "", 0, 1, false, "")
		return
	if Net.race_running:
		return
	var lines := PackedStringArray()
	for id: int in Net.nicks:
		var name := Net.nick_of(id)
		if id == Net.local_id:
			name += " (ты)"
		if id == Net.leader_id:
			name += " · ведущий"
		lines.append("%s  %s" % ["✓" if Net.ready_ids.has(id) else "○", name])
	_ui.set_match_setup(Net.setup.mode, Net.setup.botCount, Net.setup.difficulty,
		true, Net.is_host(), Net.code, "\n".join(lines), Net.ready_ids.size(), Net.nicks.size(),
		Net.ready_ids.has(Net.local_id), Net.lobby_notice)


func _configure_match(mode: GameMode.Kind, count: int, difficulty: RaceBot.Difficulty) -> void:
	_play_sfx("click")
	if Net.active:
		Net.configure_match(mode, count, difficulty)
	else:
		_solo_mode = mode
		GameSettings.set_solo_bots(count, difficulty)
		_refresh_setup()


func _start_mode() -> void:
	_play_sfx("click")
	if Net.active:
		Net.start_match()
		return
	match _solo_mode:
		GameMode.Kind.RACE:
			_solo_start = SoloStart.RACE
		GameMode.Kind.HOT_POTATO:
			_solo_start = SoloStart.FRY
		GameMode.Kind.GIANT_HANDS:
			_solo_start = SoloStart.HANDS
	get_tree().reload_current_scene.call_deferred()


func _return_to_room() -> void:
	_play_sfx("click")
	if Net.active:
		if (Net.fry_finished() or _hands_result_host >= 0) and not Net.is_host():
			_leave()
			return
		Net.end_race()
		return
	_solo_start = SoloStart.ROOM
	get_tree().reload_current_scene.call_deferred()


func _resume() -> void:
	if not _ui.paused:
		return
	_ui.close_pause()
	if not Net.active and _countdown_left <= 0.0:
		_track.set_physics_process(true)
		if _fry_blast_motion != null and _fry_blast_motion.is_valid():
			_fry_blast_motion.play()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _restart() -> void:
	if _room:
		_open_modes()
		return
	_play_sfx("click")
	if Net.active:
		Net.end_race()
		return
	if _solo_hands != null:
		_solo_start = SoloStart.HANDS
	else:
		_solo_start = SoloStart.FRY if _solo_fry != null else SoloStart.RACE
	get_tree().reload_current_scene.call_deferred()


func _leave() -> void:
	_play_sfx("click")
	if _in_menu and not Net.active:
		_ui.close_pause()
		return
	Net.leave()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	get_tree().reload_current_scene.call_deferred()


func _menu_nick() -> String:
	var nick := _ui.nickname.text.strip_edges()
	if nick.is_empty():
		_ui.set_menu_busy(false, "Введи ник")
		_ui.nickname.grab_focus()
	else:
		GameSettings.save_nickname(nick)
	return nick


func _menu_solo() -> void:
	_play_sfx("click")
	_open_modes()


func _menu_host() -> void:
	_play_sfx("click")
	var nick := _menu_nick()
	if nick.is_empty():
		return
	_ui.set_menu_busy(true, "Создаём комнату…")
	if await Net.host_async(nick):
		_enter_play()
	else:
		_ui.set_menu_busy(false, Net.error)


func _menu_join() -> void:
	_play_sfx("click")
	var nick := _menu_nick()
	if nick.is_empty():
		return
	var code := _ui.room_code.text.strip_edges()
	if code.length() != Net.CODE_LENGTH:
		_ui.set_menu_busy(false, "Код комнаты содержит %d символа" % Net.CODE_LENGTH)
		_ui.room_code.grab_focus()
		return
	_ui.set_menu_busy(true, "Подключаемся…")
	if await Net.join_async(nick, code):
		_enter_play()
	else:
		_ui.set_menu_busy(false, Net.error)


func _enter_play(solo_fry := false, solo_hands := false) -> void:
	_ui.set_menu_busy(true, "Загружаем комнату…" if Net.active and not Net.race_running else "Загружаем трассу…")
	# Даём меню отобразить статус до подготовки 3D-сцены.
	await get_tree().process_frame
	await get_tree().process_frame
	_build_world()
	_in_menu = false
	_start_play(solo_fry, solo_hands)


# --- Звуки ---

func _add_sfx(sfx_name: String) -> void:
	var player := AudioStreamPlayer.new()
	player.stream = load("res://assets/audio/sfx/%s.wav" % sfx_name)
	player.volume_db = SFX[sfx_name]
	player.max_polyphony = 4
	add_child(player)
	_sfx[sfx_name] = player


func _play_sfx(sfx_name: String, pitch_spread := 0.0) -> void:
	var player: AudioStreamPlayer = _sfx[sfx_name]
	player.pitch_scale = 1.0 + randf_range(-pitch_spread, pitch_spread)
	player.play()


## Звуки кат-сцены привязаны к её таймингам: играют, когда время перешло отметку
func _play_cues(from: float, to: float) -> void:
	if from < BUN_CONTACT and BUN_CONTACT <= to:
		_bun_contact()
	var cues := {
		BOTTLE_IN_END: "mayo",
		BOTTLE_IN_END + 0.4: "giggle",
		FADE_START + 0.5: "fanfare",
	}
	for time: float in cues:
		if from < time and time <= to:
			_play_sfx(cues[time])


func _bun_contact() -> void:
	var level := GameSettings.violence
	_play_sfx(BUN_SOUNDS[level])
	if level == GameSettings.Violence.MEDIUM:
		return
	var cartoon := level == GameSettings.Violence.CARTOON
	var crumbs := CPUParticles3D.new()
	crumbs.one_shot = true
	crumbs.emitting = false
	crumbs.amount = 8 if cartoon else 20
	crumbs.lifetime = 0.48
	crumbs.explosiveness = 1.0
	crumbs.direction = Vector3(signf(_slide_entry().x) * 0.7, 0.7, 0.0)
	crumbs.spread = 65.0
	crumbs.initial_velocity_min = 0.8
	crumbs.initial_velocity_max = 2.2 if cartoon else 3.0
	crumbs.gravity = Vector3.DOWN * 9.0
	crumbs.scale_amount_min = 0.55
	crumbs.scale_amount_max = 1.4
	var fade := Curve.new()
	fade.add_point(Vector2(0.0, 1.0))
	fade.add_point(Vector2(0.5, 1.0))
	fade.add_point(Vector2(1.0, 0.0))
	crumbs.scale_amount_curve = fade
	crumbs.mesh = _sphere(0.045 if cartoon else 0.028, 5, 3)
	crumbs.material_override = _toon(Color("#ffda8b"), false)
	crumbs.position = Vector3(signf(_slide_entry().x) * BUN_LENGTH * 0.5, 0.39, 0.0)
	add_child(crumbs)
	crumbs.finished.connect(crumbs.queue_free)
	crumbs.emitting = true


# --- Анимация ---

func _animate_sausage(t: float) -> void:
	if t < RUN_END:
		var phase := t * STEP_RATE
		var x := lerpf(RUN_FROM_X, SLIDE_FROM_X, t / RUN_END)
		_sausage.position = Vector3(x, STAND_Y + absf(sin(phase)) * 0.16, 0.0)
		_sausage.quaternion = _q_run
		_set_squash(1.0 + 0.06 * cos(phase * 2.0))
		_swing_limbs(phase, 1.0)
	elif t < SLIDE_START:
		var s := inverse_lerp(RUN_END, SLIDE_START, t)
		var k := smoothstep(0.0, 1.0, s)
		var entry := _slide_entry()
		# Касательная в конце захода совпадает с начальной скоростью скольжения.
		var lead := SLIDE_ENTRY_SPEED * (SLIDE_START - RUN_END) * s * s * (1.0 - s)
		_sausage.position = (_slide_from + Vector3.UP * STAND_Y).lerp(entry, k)
		_sausage.position.x += signf(entry.x) * lead
		_sausage.quaternion = _q_approach.slerp(_q_lie, k)
		_set_squash(1.0 - 0.12 * k)
		var tuck := lerpf(1.0, 0.35, k)
		for limb in _limbs:
			limb.scale = Vector3.ONE * tuck
		for leg in _legs:
			leg.rotation.x = -0.8 * k
		for arm in _arms:
			arm.rotation.x = -1.9 * k
	elif t < SLIDE_END:
		var s := inverse_lerp(SLIDE_START, SLIDE_END, t)
		var entry := _slide_entry()
		var direction := signf(entry.x)
		var tangent := SLIDE_ENTRY_SPEED * (SLIDE_END - SLIDE_START) / absf(entry.x)
		var glide := smoothstep(0.0, 1.0, s) + tangent * s * (1.0 - s) * (1.0 - s)
		var rise := smoothstep(0.0, 0.7, s)
		var bend := sin(PI * s) ** 2.0
		var twist := direction * 0.2 * bend
		var height := lerpf(entry.y, LIE_POS.y, rise)
		var stretch := lerpf(0.88, 1.0, smoothstep(0.0, 1.0, s)) + 0.13 * bend
		match GameSettings.violence:
			GameSettings.Violence.CARTOON:
				var spring := sin(TAU * s) * bend
				height += 0.35 * bend
				twist += direction * 0.48 * spring
				stretch += 0.38 * spring
			GameSettings.Violence.REALISTIC:
				var hit := smoothstep(0.0, 0.20, s) * (1.0 - smoothstep(0.24, 0.66, s))
				glide += 3.3 * s * s * (1.0 - s) ** 2.0
				height -= 0.11 * hit
				twist = direction * -0.22 * hit
				stretch -= 0.24 * hit
		_sausage.position = Vector3(entry.x * (1.0 - glide),
			height, twist * 0.13)
		var tilt := -direction * 0.1 * bend
		_sausage.quaternion = Quaternion(Vector3.BACK, tilt) * Quaternion(Vector3.RIGHT, twist) * _q_lie
		_set_squash(stretch)
		var tuck := 0.35 * (1.0 - smoothstep(0.0, 0.46, s))
		for limb in _limbs:
			limb.visible = tuck > 0.01
			limb.scale = Vector3.ONE * maxf(tuck, 0.01)
	else:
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
		_sausage.scale = Vector3(1.0 + h, 1.0 - h * 0.5, 1.0 + h)
		for limb in _limbs:
			limb.visible = false


func _swing_limbs(phase: float, amount: float) -> void:
	var swing := sin(phase) * 0.9 * amount
	_legs[0].rotation.x = swing
	_legs[1].rotation.x = -swing
	_arms[0].rotation.x = -swing
	_arms[1].rotation.x = swing
	# Шаг приходится на смену знака синуса — в этот момент нога касается земли
	var step_sign := signf(sin(phase))
	if step_sign != 0.0 and step_sign != _last_step_sign:
		_last_step_sign = step_sign
		if amount > 0.4:
			_spawn_puff(_legs[0] if step_sign > 0.0 else _legs[1])
			_play_sfx("step", 0.15)


func _run_rotation(heading: float, lean: float) -> Quaternion:
	return Quaternion(Vector3.UP, heading) * Quaternion(Vector3.RIGHT, 0.15 * lean)


func _slide_entry() -> Vector3:
	var side := -1.0 if _slide_from.x <= 0.0 else 1.0
	return Vector3(side * SLIDE_ENTRY_X, 0.31, 0.0)


func _animate_sausage_shadow(t: float, ground_y := 0.0) -> void:
	_sausage_shadow.visible = t < SLIDE_END and not is_nan(ground_y)
	if not _sausage_shadow.visible:
		return
	# Пятно тянется вдоль проекции сосиски и сжимается с высотой
	var axis := _sausage.global_basis.y.normalized()
	var lowest := _sausage.position.y - ground_y - absf(axis.y) * SAUSAGE_LENGTH * 0.5
	var fade := clampf(1.0 - lowest / 3.0, 0.4, 1.0)
	_sausage_shadow.position = Vector3(_sausage.position.x, ground_y + 0.02, _sausage.position.z)
	_sausage_shadow.scale = Vector3(
		(0.3 + absf(axis.x) * SAUSAGE_LENGTH * 0.5) * fade,
		1.0,
		(0.3 + absf(axis.z) * SAUSAGE_LENGTH * 0.5) * fade)


func _joy(t: float) -> float:
	if _encore:
		return smoothstep(0.0, 0.6, _encore_t)
	return smoothstep(BOTTLE_IN_END - 0.2, BOTTLE_IN_END + 0.3, t) * (1.0 - smoothstep(POUR_END + 0.6, HAPPY_END + 0.3, t))


func _set_squash(stretch: float) -> void:
	var side := 1.0 / sqrt(stretch)
	_sausage.scale = Vector3(side, stretch, side)


func _animate_bun(t: float) -> void:
	var s := clampf(inverse_lerp(SLIDE_START, SLIDE_END, t), 0.0, 1.0)
	var open := smoothstep(0.02, 0.46, s) * (1.0 - smoothstep(0.58, 1.0, s))
	match GameSettings.violence:
		GameSettings.Violence.CARTOON:
			_pose_bun(0.17 * open, 0.62 * open * sin(TAU * 1.5 * s))
		GameSettings.Violence.MEDIUM:
			_pose_bun(0.11 * open, 0.0)
		GameSettings.Violence.REALISTIC:
			var hit := smoothstep(0.0, 0.20, s) * (1.0 - smoothstep(0.24, 0.66, s))
			var shudder := sin(s * 42.0) * open * exp(-3.0 * s)
			_pose_bun(0.08 * open + 0.06 * hit, 0.74 * hit + 0.38 * shudder)


func _pose_bun(spread: float, wobble: float) -> void:
	_bun.scale = Vector3(1.0 + 0.24 * wobble, 1.0 - 0.25 * wobble, 1.0 + 0.12 * wobble)
	for i in _bun_halves.size():
		var side := float(i * 2 - 1)
		_bun_halves[i].position.z = side * (BUN_HALF_OFFSET + spread)
		_bun_halves[i].rotation.x = side * (spread - 0.22 * wobble)


func _animate_mayo(t: float) -> void:
	_bottle.visible = t >= TOP_CUT and t < BOTTLE_OUT_END
	_stream.hide()
	_stream_chunk.hide()
	_stream_drop.hide()
	if t < BOTTLE_IN_END:
		if _mayo_coating.visible:
			_pour_to(0.0)
		if t < TOP_CUT:
			return

	var nozzle_y := LIE_POS.y + SAUSAGE_RADIUS + NOZZLE_HEIGHT
	var p := smoothstep(BOTTLE_IN_END, POUR_END - 0.22, t)
	var hit := _sausage.to_global(_coating_point(p, 0.0))
	var nozzle := Vector3(hit.x - MAYO_STREAM_DRIFT, nozzle_y, hit.z)

	if t < BOTTLE_IN_END:
		var k := smoothstep(TOP_CUT, BOTTLE_IN_END, t)
		_bottle.position = (nozzle + Vector3(-1.6, 1.8, -0.6)).lerp(nozzle, k)
		_bottle.rotation = Vector3(-0.12, 0.0, 0.1).lerp(MAYO_BOTTLE_TILT, k)
	elif t < POUR_END:
		var elapsed := t - BOTTLE_IN_END
		var taper := smoothstep(0.0, 0.32, elapsed) * (1.0 - smoothstep(POUR_END - 0.48, POUR_END, t))
		var thickness := lerpf(0.28, 1.0, taper)
		var fall := minf(elapsed / MAYO_FALL_TIME, 1.0)
		var drop := fall * fall
		_bottle.position = nozzle
		_bottle.rotation = MAYO_BOTTLE_TILT
		_stream.visible = drop > 0.001
		var length := (nozzle.y - hit.y) * drop
		_stream.position = nozzle + Vector3.DOWN * length * 0.5
		_stream.scale = Vector3(thickness, maxf(length, 0.001), thickness)
		var stream_mat := _stream.material_override as ShaderMaterial
		stream_mat.set_shader_parameter("drift", MAYO_STREAM_DRIFT * drop / thickness)

		var flow := elapsed * 1.7
		var chunk_fall := fmod(flow, 1.0) * 2.4
		var chunk_depth := chunk_fall * chunk_fall
		if drop > chunk_depth and thickness > 0.55:
			_stream_chunk.show()
			_stream_chunk.position = _mayo_fall_point(nozzle, nozzle.lerp(hit, drop), chunk_depth / drop)
			_stream_chunk.rotation = Vector3(flow * 3.0, flow * 4.0, 0.4)
	else:
		var k := smoothstep(POUR_END, BOTTLE_OUT_END, t)
		_bottle.position = nozzle.lerp(nozzle + Vector3(1.8, 1.8, -0.6), k)
		_bottle.rotation = MAYO_BOTTLE_TILT.lerp(Vector3(-0.12, 0.0, 0.1), k)

		var tail := (t - POUR_END) / MAYO_FALL_TIME
		if tail < 1.0:
			_stream_drop.show()
			_stream_drop.position = _mayo_fall_point(nozzle, hit, tail * tail)
			_stream_drop.scale = Vector3(0.009, 0.012 + 0.014 * tail, 0.009)

	if t >= BOTTLE_IN_END:
		# Слой появляется после того, как соус успел долететь и растечься.
		var spread := smoothstep(BOTTLE_IN_END + MAYO_FALL_TIME, POUR_END + 0.28, t)
		_pour_to(1.06 * spread)


func _mayo_fall_point(nozzle: Vector3, hit: Vector3, depth: float) -> Vector3:
	var point := nozzle.lerp(hit, depth)
	# Совпадает с изгибом струи в mayo_stream.gdshader.
	point.x = lerpf(nozzle.x, hit.x, depth * (1.7 - 0.7 * depth))
	return point


# Поперечник слоя огибает сосиску, плавно истончаясь к краям.
func _coating_point(p: float, across: float) -> Vector3:
	var phase := p * TAU
	var center := 0.24 * sin(phase * 1.25 - 0.6) + 0.08 * sin(phase * 2.1)
	var taper := smoothstep(0.0, 0.19, p) * (1.0 - smoothstep(0.78, 1.0, p))
	var width := (0.32 + 0.56 * taper) * (1.0 + 0.18 * sin(phase * 2.3))
	var angle := center + across * width
	var dome := maxf(1.0 - across * across, 0.0)
	var swell := 0.027 + 0.008 * sin(phase * 2.7 + across * 3.0)
	var radius := SAUSAGE_RADIUS + 0.002 + swell * dome * taper
	return Vector3(sin(angle) * radius, lerpf(MAYO_X_FROM, MAYO_X_TO, p), cos(angle) * radius)


func _build_mayo_coating() -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for row in range(MAYO_ROWS + 1):
		var p := float(row) / MAYO_ROWS
		for column in range(MAYO_COLUMNS + 1):
			var u := float(column) / MAYO_COLUMNS
			surface.set_uv(Vector2(p, u))
			surface.add_vertex(_coating_point(p, u * 2.0 - 1.0))

	var stride := MAYO_COLUMNS + 1
	for row in MAYO_ROWS:
		for column in MAYO_COLUMNS:
			var near := row * stride + column
			var far := near + stride
			for index in [near, far, near + 1, near + 1, far, far + 1]:
				surface.add_index(index)
	surface.generate_normals()
	_mayo_coating_mat = ShaderMaterial.new()
	_mayo_coating_mat.shader = MAYO_COATING
	_mayo_coating = _mesh(_sausage, surface.commit(), _mayo_coating_mat)
	_mayo_coating.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mayo_coating.hide()

	var rng := RandomNumberGenerator.new()
	rng.seed = 731
	for p: float in [0.18, 0.27, 0.41, 0.53, 0.57, 0.74, 0.82]:
		var point := _coating_point(p, rng.randf_range(-0.52, 0.52))
		var radial := Vector3(point.x, 0.0, point.z).normalized()
		var chunk := _mesh(_sausage, _mayo_chunk_mesh, _mayo_chunk_mat, point - radial * 0.009)
		chunk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		chunk.rotation = Vector3(0.2, rng.randf_range(0.0, TAU), 0.35)
		chunk.scale = Vector3(0.016, 0.02, 0.007) * rng.randf_range(0.72, 1.12)
		chunk.hide()
		_mayo_chunks.append(chunk)


func _pour_to(p: float) -> void:
	_mayo_coating_mat.set_shader_parameter("progress", p)
	_mayo_coating.visible = p > 0.0
	var x := lerpf(MAYO_X_FROM, MAYO_X_TO, p)
	for chunk in _mayo_chunks:
		chunk.visible = chunk.position.y < x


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
	# Пыль отлетает назад, против направления бега
	var back := -_sausage.global_basis.z
	back.y = 0.0
	tween.parallel().tween_property(puff, "position", pos + back.normalized() * 0.35 + Vector3.UP * 0.15, 0.55)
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

	# Перед заездом появляется ухмылка, под струёй она переходит в смех.
	var smirk := 0.55 * smoothstep(RUN_END + 0.2, SLIDE_START, t)
	smirk *= 1.0 - smoothstep(BOTTLE_IN_END, BOTTLE_IN_END + 0.4, t)
	var expression := maxf(joy, smirk)
	_mouth.visible = expression < 0.3
	_mouth.scale = Vector3(1.3, 0.9, 0.5) * maxf(1.0 - expression / 0.3, 0.01)
	var grin := clampf((expression - 0.3) / 0.7, 0.0, 1.0)
	_grin.visible = grin > 0.0
	_grin.scale = Vector3(1.0, maxf(grin * (1.0 - 0.3 * joy * (1.0 - laugh)), 0.01), 1.0)


func _animate_camera(t: float) -> void:
	var pos: Vector3
	var look: Vector3
	if t < TOP_CUT:
		# Вид сбоку: камера едет за сосиской и плавно перекадрируется на булочку
		var run_x := lerpf(RUN_FROM_X, SLIDE_FROM_X, minf(t / RUN_END, 1.0))
		var entry_side := signf(_slide_entry().x)
		var frame_x := lerpf(run_x, 0.6 * entry_side, smoothstep(RUN_END - 1.2, SLIDE_START, t))
		var push := smoothstep(RUN_END - 0.7, SLIDE_END, t)
		pos = Vector3(frame_x + 0.55 * entry_side * push, 1.7 + 0.35 * push, 6.2 - 2.45 * push)
		look = Vector3(frame_x * (1.0 - 0.64 * push) + 0.4 * (1.0 - push), 0.9 - 0.38 * push, 0.0)
		if _seamless:
			# Из вида от 3-го лица камера перетекает в боковой план с той же стороны стола,
			# чтобы сохранить ракурс захода в булочку
			if _cam_from_pos.z < 0.0:
				pos.z = -pos.z
			var k := smoothstep(RUN_END, SLIDE_START + 0.28, t)
			pos = _cam_from_pos.lerp(pos, k)
			look = _cam_from_look.lerp(look, k)
	else:
		# Вид сверху с лёгким наездом
		var k := smoothstep(TOP_CUT, FADE_START, t)
		pos = Vector3(-0.05, 3.0 - 0.4 * k, 0.85 - 0.1 * k)
		look = Vector3(-0.05, 0.45, 0.0)
	_camera.look_at_from_position(pos, look, Vector3.UP)


func _animate_overlay(t: float) -> void:
	var alpha := 1.0 - smoothstep(0.0, 0.5, t)
	alpha = maxf(alpha, smoothstep(FADE_START, FADE_START + 0.7, t))
	_set_fade(alpha)
	_ui.result.modulate.a = smoothstep(FADE_START + 0.5, FADE_START + 1.0, t)


func _set_fade(alpha: float) -> void:
	_ui.fade.visible = alpha > 0.0
	_ui.fade.color.a = alpha


# --- Построение сцены ---

func _build_environment() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.32, 0.56, 0.78)
	sky_mat.sky_horizon_color = Color(0.96, 0.82, 0.69)
	sky_mat.ground_horizon_color = Color(0.96, 0.82, 0.69)
	sky_mat.ground_bottom_color = Color(0.48, 0.37, 0.32)
	if visual_style == 1:
		sky_mat.sky_top_color = Color("428ee3")
		sky_mat.sky_horizon_color = Color("b5e8f6")
		sky_mat.ground_horizon_color = Color("b5e8f6")
		sky_mat.ground_bottom_color = Color("a9d9eb")
	elif visual_style == 2:
		sky_mat.sky_top_color = Color("a4c5cc")
		sky_mat.sky_horizon_color = Color("f4e6df")
		sky_mat.ground_horizon_color = Color("f4e6df")
		sky_mat.ground_bottom_color = Color("afa49e")
	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.8
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	# Дальние части трассы растворяются в небе, сохраняя видимость ближайших препятствий.
	env.fog_enabled = true
	env.fog_light_color = Color("b8e5f3")
	env.fog_light_energy = 1.0
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_depth_begin = 32.0
	env.fog_depth_end = 135.0
	env.fog_depth_curve = 1.4
	env.fog_sky_affect = 0.14

	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55.0, -35.0, 0.0)
	sun.light_color = Color(1.0, 0.91, 0.78)
	if visual_style == 1:
		sun.light_color = Color("fff3d8")
	elif visual_style == 2:
		sun.light_color = Color("fff3ee")
	sun.light_energy = 1.2
	# Настоящие тени в Mobile рябят на скатерти, вместо них мультяшные пятна
	sun.shadow_enabled = false
	add_child(sun)

	_camera = Camera3D.new()
	_camera.fov = 45.0
	add_child(_camera)
	_camera.current = true


func _build_clouds() -> void:
	var cloud_mesh := SphereMesh.new()
	cloud_mesh.radius = 1.0
	cloud_mesh.height = 2.0
	cloud_mesh.radial_segments = 12
	cloud_mesh.rings = 6
	var groups: Dictionary[Vector2i, Array] = {}
	var random := RandomNumberGenerator.new()
	random.seed = 3842
	for cluster in 36:
		var side := -1.0 if cluster % 2 == 0 else 1.0
		var center := Vector3(random.randf_range(-260.0, 45.0), random.randf_range(-22.0, -9.0), side * random.randf_range(24.0, 82.0))
		var cell := Vector2i(floori(center.x / 64.0), int(side))
		if not groups.has(cell):
			groups[cell] = []
		for puff in 5:
			var offset := Vector3(random.randf_range(-6.0, 6.0), random.randf_range(-1.2, 1.2), random.randf_range(-3.0, 3.0))
			var radius := random.randf_range(2.8, 5.8)
			var size := Vector3(radius * 1.5, radius * 0.64, radius)
			groups[cell].append(Transform3D(Basis.from_scale(size), center + offset))
	var cloud_mat := StandardMaterial3D.new()
	cloud_mat.albedo_color = Color("eefaff")
	cloud_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# Отдельные группы позволяют движку отбросить облака вне поля зрения камеры.
	for transforms: Array in groups.values():
		var clouds := MultiMesh.new()
		clouds.transform_format = MultiMesh.TRANSFORM_3D
		clouds.mesh = cloud_mesh
		clouds.instance_count = transforms.size()
		for i in transforms.size():
			clouds.set_instance_transform(i, transforms[i])
		var cloud_node := MultiMeshInstance3D.new()
		cloud_node.multimesh = clouds
		cloud_node.material_override = cloud_mat
		cloud_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(cloud_node)

	# Shared striped balloon envelope, narrowed at the mouth.
	var balloon := SurfaceTool.new()
	balloon.begin(Mesh.PRIMITIVE_TRIANGLES)
	var profile := [Vector2(0.46, -2.7), Vector2(0.92, -2.0), Vector2(1.9, -0.65), Vector2(2.25, 0.55), Vector2(2.04, 1.6), Vector2(1.32, 2.4), Vector2(0.0, 2.72)]
	for panel in 16:
		var angle := TAU * panel / 16.0
		var next := TAU * (panel + 1) / 16.0
		for j in profile.size() - 1:
			var lo: Vector2 = profile[j]
			var hi: Vector2 = profile[j + 1]
			for corner in [Vector2(angle, 0), Vector2(next, 0), Vector2(next, 1), Vector2(angle, 0), Vector2(next, 1), Vector2(angle, 1)]:
				var ring := lo.lerp(hi, corner.y)
				balloon.set_uv(Vector2(float(panel % 2), 0.0))
				balloon.add_vertex(Vector3(cos(corner.x) * ring.x, ring.y, sin(corner.x) * ring.x))
	balloon.generate_normals()
	var envelope := balloon.commit()
	var basket := BoxMesh.new()
	basket.size = Vector3(0.91, 0.63, 0.91)
	var wicker := _toon(Color("bb8050"), false)
	var cord := CylinderMesh.new()
	cord.top_radius = 0.037
	cord.bottom_radius = 0.037
	cord.height = 0.9
	cord.radial_segments = 6
	cord.rings = 0
	for i in 8:
		var pigment: Color = [Color("ed675c"), Color("42afb1"), Color("e9ac46")][i % 3]
		var striped := ShaderMaterial.new()
		striped.shader = preload("res://scripts/balloon_stripes.gdshader")
		striped.set_shader_parameter("paint", pigment)
		var balloon_node := _mesh(self, envelope, striped, _balloon_position(i))
		_balloons.append(balloon_node)
		_mesh(balloon_node, basket, wicker, Vector3.DOWN * 3.72)
		for x in [-0.31, 0.31]:
			for z in [-0.31, 0.31]:
				_mesh(balloon_node, cord, wicker, Vector3(x, -3.05, z))


func _balloon_position(index: int) -> Vector3:
	var side := -1.0 if index % 2 == 0 else 1.0
	return Vector3(-240 + index * 39, -4.5 + (index % 3) * 2.4, side * (29 + index % 3 * 9))


func _build_table() -> void:
	var shader := Shader.new()
	shader.code = GROUND_SHADER
	var cloth_mat := ShaderMaterial.new()
	cloth_mat.shader = shader
	if visual_style == 1:
		cloth_mat.set_shader_parameter("color_a", Color("e13e35"))
		cloth_mat.set_shader_parameter("color_b", Color("fff7d6"))
	elif visual_style == 2:
		cloth_mat.set_shader_parameter("color_a", Color("dba8a0"))
		cloth_mat.set_shader_parameter("color_b", Color("fff1e5"))
	# Стол со скатертью: финиш трассы, верх на y = 0
	var table := StaticBody3D.new()
	table.set_meta(&"step_surface", FootstepEffects.Surface.CLOTH)
	table.position = Vector3(0.0, -0.5, 0.0)
	add_child(table)
	var table_size := Vector3(-RaceTrack.TABLE_EDGE * 2.0, 1.0, -RaceTrack.TABLE_EDGE * 2.0)
	var table_shape := BoxShape3D.new()
	table_shape.size = table_size
	var table_collider := CollisionShape3D.new()
	table_collider.shape = table_shape
	table.add_child(table_collider)
	var table_mesh := BoxMesh.new()
	table_mesh.size = table_size
	_mesh(table, table_mesh, cloth_mat)

	# Мягкие облака под трассой: группы инстансов без коллизий и теней.
	_build_clouds()

	var plate := CylinderMesh.new()
	plate.top_radius = 1.4
	plate.bottom_radius = 1.25
	plate.height = 0.06
	plate.rings = 0
	var plate_node := _mesh(self, plate, _toon(Color(0.98, 0.98, 1.0)), Vector3(0.0, 0.03, 0.0))
	plate_node.scale = Vector3(1.0, 1.0, 0.6)

	var rim := TorusMesh.new()
	rim.inner_radius = 1.24
	rim.outer_radius = 1.28
	rim.rings = 64
	rim.ring_segments = 8
	_mesh(plate_node, rim, _toon(Color("4caaa8"), false), Vector3.UP * 0.03)

	_shadow_mesh = CylinderMesh.new()
	_shadow_mesh.top_radius = 1.0
	_shadow_mesh.bottom_radius = 1.0
	_shadow_mesh.height = 0.002
	_shadow_mesh.radial_segments = 48
	_shadow_mesh.rings = 0
	_shadow_mat = StandardMaterial3D.new()
	_shadow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_shadow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_shadow_mat.albedo_color = Color(0.2, 0.02, 0.02, 0.6)
	# Тень под тарелкой и под булочкой на тарелке
	_shadow(self, Vector3(0.1, 0.01, 0.06), Vector3(1.45, 1.0, 0.87))
	_shadow(self, Vector3(0.08, 0.062, 0.05), Vector3(0.98, 1.0, 0.5))
	_sausage_shadow = _shadow(self, Vector3.ZERO, Vector3.ONE)


func _build_track(layout_seed: int, elapsed: float) -> void:
	_camera.h_offset = 0.0
	_camera.v_offset = 0.0
	_spectator_id = 0
	_ui.hide_spectator()
	_hand_attacks.clear()
	_fall_attacks.clear()
	_own_hand_attack = null
	_hands_wave = -1
	if _hands_result_host >= 0:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_hands_result_host = -1
	if is_instance_valid(_track):
		remove_child(_track)
		_track.queue_free()
	var layout := RaceTrack.Layout.ROOM if _room else RaceTrack.Layout.RACE
	if _is_fry_mode():
		layout = RaceTrack.Layout.FRY_ARENA
	elif _is_hands_mode():
		layout = RaceTrack.Layout.HANDS_ARENA
	_body.allow_airborne_shoves = Net.is_fry_match()
	_track = RaceTrack.new(layout_seed, elapsed, layout)
	add_child(_track)
	_fry_marker = null
	if _is_fry_mode():
		_build_fry_marker()
	for i in _balloons.size():
		var balloon := _balloons[i]
		balloon.position = _balloon_position(i)
		var side := signf(balloon.position.z)
		# Оставляем место для широкой стартовой площадки, купола и запаса по краям.
		while _track.distance_to_route(balloon.global_position) < 13.0:
			balloon.position.z += side * 6.0


func _build_fry_marker() -> void:
	_fry_marker = Node3D.new()
	_fry_marker.name = "BombMarker"
	_track.add_child(_fry_marker)
	_fry_marker.hide()
	var bomb := _mesh(_fry_marker, _sphere(0.54), _toon(Color("#22233e")))
	bomb.scale = Vector3(1.0, 0.93, 1.0)
	var collar := CylinderMesh.new()
	collar.top_radius = 0.20
	collar.bottom_radius = 0.23
	collar.height = 0.24
	_mesh(_fry_marker, collar, _toon(Color("#596181")), Vector3(0.0, 0.49, 0.0))

	var fuse := PackedVector3Array([
		Vector3(0.0, 0.58, 0.0), Vector3(0.02, 0.75, 0.0),
		Vector3(0.14, 0.87, 0.0), Vector3(0.32, 0.88, 0.0),
		Vector3(0.45, 0.80, 0.0),
	])
	var rope := _toon(Color("#ecb873"))
	for index in fuse.size() - 1:
		var from := fuse[index]
		var to := fuse[index + 1]
		var segment := CapsuleMesh.new()
		segment.radius = 0.056
		segment.height = from.distance_to(to) + 2.0 * segment.radius
		segment.radial_segments = 10
		segment.rings = 3
		var part := _mesh(_fry_marker, segment, rope, (from + to) * 0.5)
		part.quaternion = Quaternion(Vector3.UP, (to - from).normalized())

	var flare := _mesh(_fry_marker, _sphere(0.15, 8, 4), _flat(Color("#ff8432")), fuse[-1])
	flare.scale = Vector3(1.55, 0.72, 0.72)
	flare.rotation.z = 0.55
	_mesh(_fry_marker, _sphere(0.087, 10, 6), _flat(Color("#fff297")), fuse[-1])
	var label := Label3D.new()
	label.text = "БОМБА"
	label.position.y = 1.15
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.modulate = Color("#ffe09b")
	label.pixel_size = 0.007
	_fry_marker.add_child(label)


func _build_bun() -> void:
	_bun = Node3D.new()
	_bun.position = Vector3(0.0, 0.04, 0.0)
	add_child(_bun)
	var mat := _toon(BUN_COLOR)

	# Капсулы повёрнуты вдоль X: локальная X капсулы смотрит вверх
	var half := CapsuleMesh.new()
	half.radius = 0.26
	half.height = BUN_LENGTH
	half.radial_segments = 40
	half.rings = 10
	var sesame_mesh := _sphere(1.0, 10, 5)
	var sesame_mat := _toon(Color("ffeac0"), false)
	var rng := RandomNumberGenerator.new()
	rng.seed = 397
	for side in [-1.0, 1.0]:
		var pivot := Node3D.new()
		pivot.position = Vector3(0.0, 0.3, BUN_HALF_OFFSET * side)
		_bun.add_child(pivot)
		_bun_halves.append(pivot)
		_mesh(pivot, half, mat).rotation.z = PI * 0.5

		var sesame := MultiMesh.new()
		sesame.transform_format = MultiMesh.TRANSFORM_3D
		sesame.mesh = sesame_mesh
		sesame.instance_count = 12
		for i in sesame.instance_count:
			var x := -0.56 + i * 0.101 + rng.randf_range(-0.024, 0.024)
			var angle := rng.randf_range(-0.8, 0.8)
			var pos := Vector3(x, 0.258 * cos(angle), 0.258 * sin(angle))
			var rotation := Basis.from_euler(Vector3(angle, rng.randf_range(-0.9, 0.9), 0.0))
			var size := Basis.from_scale(Vector3(0.041, 0.012, 0.019))
			sesame.set_instance_transform(i, Transform3D(rotation * size, pos))
		var seeds := MultiMeshInstance3D.new()
		seeds.multimesh = sesame
		seeds.material_override = sesame_mat
		pivot.add_child(seeds)

	var bottom := CapsuleMesh.new()
	bottom.radius = 0.3
	bottom.height = BUN_LENGTH
	bottom.radial_segments = 40
	bottom.rings = 10
	var bottom_node := _mesh(_bun, bottom, mat, Vector3(0.0, 0.15, 0.0))
	bottom_node.rotation.z = PI * 0.5
	bottom_node.scale = Vector3(0.5, 1.0, 1.4)


func _build_sausage() -> void:
	_sausage = Node3D.new()
	add_child(_sausage)

	var body := CapsuleMesh.new()
	body.radius = SAUSAGE_RADIUS
	body.height = SAUSAGE_LENGTH
	body.radial_segments = 48
	body.rings = 12
	_sausage_skin = _toon(SAUSAGE_COLOR)
	_mesh(_sausage, body, _sausage_skin)
	SausagePuppet.add_grill_marks(_sausage)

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

	_sausage_limbs = _toon(SAUSAGE_COLOR.darkened(0.15))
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
		_sausage.add_child(leg)
		_mesh(leg, leg_mesh, _sausage_limbs, Vector3(0.0, -0.18, 0.0))
		var shoe := _mesh(leg, shoe_mesh, glove_mat, Vector3(0.0, -0.38, 0.04))
		shoe.scale = Vector3(1.0, 0.6, 1.5)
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
		_sausage.add_child(arm)
		_mesh(arm, arm_mesh, _sausage_limbs, Vector3(0.0, -0.15, 0.0))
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
	nozzle.radial_segments = 24
	nozzle.rings = 0
	_mesh(_bottle, nozzle, red, Vector3(0.0, 0.08, 0.0))

	var cap := CylinderMesh.new()
	cap.top_radius = 0.13
	cap.bottom_radius = 0.13
	cap.height = 0.12
	cap.radial_segments = 32
	cap.rings = 0
	_mesh(_bottle, cap, red, Vector3(0.0, 0.22, 0.0))

	var body := CylinderMesh.new()
	body.top_radius = 0.2
	body.bottom_radius = 0.2
	body.height = 0.75
	body.radial_segments = 48
	body.rings = 0
	var bottle_body := _mesh(_bottle, body, _toon(Color(0.98, 0.96, 0.88)), Vector3(0.0, 0.655, 0.0))

	var band := CylinderMesh.new()
	band.top_radius = 0.205
	band.bottom_radius = 0.205
	band.height = 0.2
	band.radial_segments = body.radial_segments
	band.rings = 0
	_mesh(bottle_body, band, _toon(Color(0.98, 0.78, 0.2), false), Vector3(0.0, -0.05, 0.0))

	var stream := CylinderMesh.new()
	stream.top_radius = 0.014
	stream.bottom_radius = 0.007
	stream.height = 1.0
	stream.radial_segments = 12
	stream.rings = 10
	var stream_mat := ShaderMaterial.new()
	stream_mat.shader = MAYO_STREAM
	stream_mat.set_shader_parameter("sauce_color", MAYO_STREAM_COLOR)
	_stream = _mesh(self, stream, stream_mat)
	_stream.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_stream.hide()

	var drop_mat := _toon(MAYO_STREAM_COLOR, false)
	drop_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	drop_mat.roughness = 0.19
	_stream_drop = _mesh(self, _sphere(1.0, 12, 8), drop_mat)
	_stream_drop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_stream_drop.hide()

	_stream_chunk = _mesh(self, _mayo_chunk_mesh, _mayo_chunk_mat)
	_stream_chunk.scale = Vector3(0.006, 0.011, 0.006)
	_stream_chunk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_stream_chunk.hide()
	# Бутылка висит у самой камеры, её размытая тень только шумит на скатерти
	for part in _bottle.find_children("*", "MeshInstance3D", true, false):
		(part as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


# --- Хелперы ---

func _toon(color: Color, outline := true) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
	mat.specular_mode = BaseMaterial3D.SPECULAR_TOON
	mat.roughness = 0.55
	if outline:
		mat.next_pass = OUTLINE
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


func _sphere(radius: float, radial_segments := 24, rings := 12) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = radial_segments
	mesh.rings = rings
	return mesh


func _mesh(parent: Node3D, mesh: Mesh, mat: Material, pos := Vector3.ZERO) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = mat
	node.position = pos
	parent.add_child(node)
	return node
