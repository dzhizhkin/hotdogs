extends Node

## Кооп через Epic Online Services: вход без аккаунта Epic (Device ID),
## комната ищется по короткому коду, игровой трафик идёт P2P —
## EOS сам пробивает NAT, а если не вышло, пускает через свой relay.
## Хост — один из игроков, он же решает, кто добежал первым.
## Живёт автозагрузкой, чтобы соединение переживало перезапуск сцены после кат-сцены.

signal race_started
## Хост вернул всех из режима в комнату
signal race_ended
signal player_state(peer_id: int, state: Array)
signal player_left(peer_id: int)
signal shoulder_requested(peer_id: int)
signal shoulder_windup(attacker_id: int, target_id: int, direction: Vector3)
signal shoulder_hit(attacker_id: int, target_id: int, impulse: Vector3)
signal fry_pass_requested(peer_id: int, attempt_id: int, round_number: int, target_id: int, view_msec: int, state: Array)
signal fry_pass_resolved(attempt_id: int, result: String)
signal winner_decided(peer_id: int, nick: String, time: float)
signal disconnected

const SOCKET := "hotdogs"
const BUCKET_PREFIX := "hotdogs:course14:"
const CODE_CHARS := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
const CODE_LENGTH := 4
const MAX_PLAYERS := 8
const CONNECT_TIMEOUT_MS := 15000

var active := false
var code := ""
var nick := ""
## peer_id → ник
var nicks := {}
var race_running := false
var race_seed := 0
var mode := GameMode.Kind.RACE
var fry := FryMatch.new()
var error := ""

var _peer: EOSGMultiplayerPeer
var _lobby: HLobby
var _eos_ready := false
var _race_started_msec := 0
var _probe_msec := -1
var _clock_offset := 0
var _clock_initialized := false
var _round_trip := -1.0
var _jitter := 0.0
var _connection_route := ""
var _trace_net := "--trace-coop" in OS.get_cmdline_user_args()


func _ready() -> void:
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func is_host() -> bool:
	return active and multiplayer.is_server()


func host_async(p_nick: String) -> bool:
	if not await _setup_async(p_nick):
		return false
	var rng := RandomNumberGenerator.new()
	code = ""
	for i in CODE_LENGTH:
		code += CODE_CHARS[rng.randi_range(0, CODE_CHARS.length() - 1)]

	var opts := EOS.Lobby.CreateLobbyOptions.new()
	opts.bucket_id = BUCKET_PREFIX + code
	opts.max_lobby_members = MAX_PLAYERS
	opts.permission_level = EOS.Lobby.LobbyPermissionLevel.PublicAdvertised
	opts.presence_enabled = false
	_lobby = await HLobbies.create_lobby_async(opts)
	if _lobby == null:
		return _fail("Не удалось создать комнату")

	_peer = EOSGMultiplayerPeer.new()
	_peer.peer_connection_established.connect(_on_p2p_established)
	if _peer.create_server(SOCKET) != OK:
		return _fail("Не удалось запустить сервер")
	multiplayer.multiplayer_peer = _peer
	nicks = {1: nick}
	active = true
	return true


func join_async(p_nick: String, p_code: String) -> bool:
	if not await _setup_async(p_nick):
		return false
	code = p_code.strip_edges().to_upper()
	# В комнату не заходим: из лобби нужен только PUID хоста, дальше всё по P2P
	var lobbies = await HLobbies.search_by_bucket_id_async(BUCKET_PREFIX + code)
	if lobbies == null or lobbies.is_empty():
		return _fail("Комната %s не найдена" % code)
	var host_puid: String = (lobbies[0] as HLobby).owner_product_user_id

	_peer = EOSGMultiplayerPeer.new()
	_peer.peer_connection_established.connect(_on_p2p_established)
	if _peer.create_client(SOCKET, host_puid) != OK:
		return _fail("Не удалось подключиться")
	multiplayer.multiplayer_peer = _peer

	var result := [0]
	var on_ok := func() -> void: result[0] = 1
	var on_fail := func() -> void: result[0] = -1
	multiplayer.connected_to_server.connect(on_ok)
	multiplayer.connection_failed.connect(on_fail)
	var deadline := Time.get_ticks_msec() + CONNECT_TIMEOUT_MS
	while result[0] == 0 and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	multiplayer.connected_to_server.disconnect(on_ok)
	multiplayer.connection_failed.disconnect(on_fail)
	if result[0] != 1:
		_close()
		return _fail("Хост не отвечает")

	active = true
	_hello.rpc_id(1, nick)
	return true


## Пока режим не запущен, все в комнате; режим выбирает только хост.
func start_mode(p_mode: GameMode.Kind) -> void:
	if is_host() and not race_running and (p_mode != GameMode.Kind.HOT_POTATO or nicks.size() >= 2):
		_start_race.rpc(randi(), p_mode, host_msec())


## Хост начинает заезд заново в любой момент: новый сид отсекает финиш и толчки старого заезда.
func restart_race() -> void:
	if is_host() and (mode != GameMode.Kind.HOT_POTATO or nicks.size() >= 2):
		_start_race.rpc(randi(), mode, host_msec())


func end_race() -> void:
	if is_host() and race_running:
		_end_race.rpc()


## Выход из комнаты по желанию игрока. Если уходит хост, у остальных сработает server_disconnected.
func leave() -> void:
	if not active:
		return
	if _lobby != null:
		_lobby.destroy_async()
		_lobby = null
	_close()
	code = ""
	error = ""


func race_elapsed() -> float:
	return maxf(0.0, (host_msec() - _race_started_msec) / 1000.0) if race_running else 0.0


func host_msec() -> int:
	return Time.get_ticks_msec() + _clock_offset


func latency_label() -> String:
	if _round_trip < 0:
		return ""
	var label := "Пинг %d мс · разброс %d мс" % [roundi(_round_trip), roundi(_jitter)]
	return label if _connection_route.is_empty() else label + " · " + _connection_route


func _on_p2p_established(details: Dictionary) -> void:
	var route := ""
	match details.get("network_type"):
		EOS.P2P.NetworkType.DirectConnection:
			route = "напрямую"
		EOS.P2P.NetworkType.RelayedConnection:
			route = "через ретранслятор"
	if not multiplayer.is_server():
		_connection_route = route
	if _trace_net and not route.is_empty():
		print("coop EOS ", route)


func trace_pass(peer_id: int, attempt_id: int, stage: String) -> void:
	if _trace_net:
		print("coop fry t=%d peer=%d attempt=%d %s" % [host_msec(), peer_id, attempt_id, stage])


func is_fry_match() -> bool:
	return race_running and mode == GameMode.Kind.HOT_POTATO


func fry_finished() -> bool:
	return is_fry_match() and fry.finished()


func pass_fry(attacker_id: int, target_id: int) -> bool:
	if is_host() and is_fry_match() and fry.pass_to(attacker_id, target_id, race_elapsed()):
		_broadcast_fry()
		return true
	return false


func eliminate_fry_fall(id: int) -> void:
	if is_host() and is_fry_match() and fry.eliminate_fall(id, race_elapsed()):
		_broadcast_fry()


func _process(_delta: float) -> void:
	if active and not is_host() and Time.get_ticks_msec() - _probe_msec >= 1000:
		_probe_msec = Time.get_ticks_msec()
		_clock_probe.rpc_id(1, _probe_msec)
	if is_fry_match() and is_host() and fry.advance(race_elapsed()):
		_broadcast_fry()


@rpc("any_peer", "unreliable")
func _clock_probe(sent_msec: int) -> void:
	if is_host():
		_clock_reply.rpc_id(multiplayer.get_remote_sender_id(), sent_msec, host_msec())


@rpc("authority", "unreliable")
func _clock_reply(sent_msec: int, server_msec: int) -> void:
	if not active or sent_msec != _probe_msec:
		return
	var rtt := Time.get_ticks_msec() - sent_msec
	var offset := server_msec - sent_msec - rtt / 2.0
	if _round_trip < 0:
		_clock_offset = roundi(offset)
		_clock_initialized = true
		_round_trip = rtt
	else:
		_clock_offset = roundi(lerpf(_clock_offset, offset, 0.15))
		_jitter = lerpf(_jitter, absf(rtt - _round_trip), 0.2)
		_round_trip = lerpf(_round_trip, rtt, 0.2)
	if _trace_net:
		print("coop ", latency_label(), " · RTT sample ", rtt, " ms")


func request_fry_pass(attempt_id: int, target_id: int, view_msec: int, state: Array) -> void:
	trace_pass(multiplayer.get_unique_id(), attempt_id, "sent")
	if is_host():
		fry_pass_requested.emit(1, attempt_id, fry.round_number, target_id, view_msec, state)
	else:
		_request_fry_pass.rpc_id(1, attempt_id, fry.round_number, target_id, view_msec, state)


@rpc("any_peer", "reliable")
func _request_fry_pass(attempt_id: int, round_number: int, target_id: int, view_msec: int, state: Array) -> void:
	var peer_id := multiplayer.get_remote_sender_id()
	if is_host() and is_fry_match() and nicks.has(peer_id) and valid_fry_sample(state):
		fry_pass_requested.emit(peer_id, attempt_id, round_number, target_id, view_msec, state)


func resolve_fry_pass(peer_id: int, attempt_id: int, result: String) -> void:
	trace_pass(peer_id, attempt_id, result)
	if peer_id == 1:
		fry_pass_resolved.emit(attempt_id, result)
	else:
		_fry_pass_result.rpc_id(peer_id, race_seed, attempt_id, result)


@rpc("authority", "reliable")
func _fry_pass_result(seed_value: int, attempt_id: int, result: String) -> void:
	if is_fry_match() and race_seed == seed_value:
		trace_pass(multiplayer.get_unique_id(), attempt_id, "ack " + result)
		fry_pass_resolved.emit(attempt_id, result)


func valid_fry_sample(state: Array) -> bool:
	return state.size() == 7 and state[0] is Vector3 and state[0].is_finite() \
		and state[1] is float and is_finite(state[1]) and state[2] is float and is_finite(state[2]) \
		and state[3] is bool and state[4] is bool and state[5] == race_seed and state[6] is int


func _broadcast_fry(peer_id := 0) -> void:
	_fry_state.rpc_id(peer_id, race_seed, fry.round_number, fry.holder, fry.deadline, fry.alive, fry.last_eliminated,
		fry.return_target, fry.return_unlock_at)


@rpc("authority", "call_local", "reliable")
func _fry_state(seed_value: int, round_number: int, holder: int, deadline: float,
		alive: Array[int], last_eliminated: int, return_target: int, return_unlock_at: float) -> void:
	if is_fry_match() and race_seed == seed_value:
		fry.round_number = round_number
		fry.holder = holder
		fry.deadline = deadline
		fry.alive = alive.duplicate()
		fry.last_eliminated = last_eliminated
		fry.return_target = return_target
		fry.return_unlock_at = return_unlock_at


func send_state(state: Array) -> void:
	if active:
		_state.rpc(state)


func request_shoulder_check() -> void:
	if active and race_running and not is_host():
		_request_shoulder_check.rpc_id(1, race_seed)


func send_shoulder_windup(attacker_id: int, target_id: int, direction: Vector3) -> void:
	if is_host() and race_running:
		_shoulder_windup.rpc(race_seed, attacker_id, target_id, direction)


func send_shoulder_hit(attacker_id: int, target_id: int, impulse: Vector3) -> void:
	if is_host() and race_running:
		_shoulder_hit.rpc(race_seed, attacker_id, target_id, impulse)


func claim_finish(time: float) -> void:
	if not active:
		return
	if is_host():
		_claim_finish(race_seed, time)
	else:
		_claim_finish.rpc_id(1, race_seed, time)


func nick_of(peer_id: int) -> String:
	return nicks.get(peer_id, "Сосиска")


# --- Сеть ---

@rpc("any_peer", "reliable")
func _hello(p_nick: String) -> void:
	if not multiplayer.is_server():
		return
	nicks[multiplayer.get_remote_sender_id()] = p_nick.strip_edges().left(16)
	_sync.rpc(nicks, race_running, race_seed, mode, _race_started_msec, host_msec())
	if is_fry_match():
		_broadcast_fry(multiplayer.get_remote_sender_id())


@rpc("authority", "reliable")
func _sync(p_nicks: Dictionary, p_race_running: bool, p_race_seed: int, p_mode: GameMode.Kind,
		started_msec: int, server_msec: int) -> void:
	if not _clock_initialized:
		_clock_offset = server_msec - Time.get_ticks_msec()
		_clock_initialized = true
		_probe_msec = Time.get_ticks_msec()
		_clock_probe.rpc_id(1, _probe_msec)
	var joined_race := p_race_running and (not race_running or race_seed != p_race_seed)
	nicks = p_nicks
	race_running = p_race_running
	race_seed = p_race_seed
	mode = p_mode
	if joined_race:
		fry = FryMatch.new()
		_race_started_msec = started_msec
		race_started.emit()


@rpc("authority", "call_local", "reliable")
func _start_race(seed_value: int, p_mode: GameMode.Kind, started_msec: int) -> void:
	race_seed = seed_value
	mode = p_mode
	_race_started_msec = started_msec
	race_running = true
	fry = FryMatch.new()
	race_started.emit()
	if p_mode == GameMode.Kind.HOT_POTATO and is_host():
		fry.start(nicks.keys(), race_elapsed())
		_broadcast_fry()


@rpc("authority", "call_local", "reliable")
func _end_race() -> void:
	race_running = false
	fry = FryMatch.new()
	race_ended.emit()


@rpc("any_peer", "unreliable_ordered")
func _state(state: Array) -> void:
	player_state.emit(multiplayer.get_remote_sender_id(), state)


@rpc("any_peer", "reliable")
func _request_shoulder_check(seed_value: int) -> void:
	var peer_id := multiplayer.get_remote_sender_id()
	if is_host() and race_running and race_seed == seed_value and nicks.has(peer_id):
		shoulder_requested.emit(peer_id)


@rpc("authority", "call_local", "reliable")
func _shoulder_windup(seed_value: int, attacker_id: int, target_id: int, direction: Vector3) -> void:
	if race_running and race_seed == seed_value:
		shoulder_windup.emit(attacker_id, target_id, direction)


@rpc("authority", "call_local", "reliable")
func _shoulder_hit(seed_value: int, attacker_id: int, target_id: int, impulse: Vector3) -> void:
	if race_running and race_seed == seed_value:
		shoulder_hit.emit(attacker_id, target_id, impulse)


@rpc("any_peer", "reliable")
func _claim_finish(seed_value: int, time: float) -> void:
	if not multiplayer.is_server() or not race_running or mode != GameMode.Kind.RACE or seed_value != race_seed:
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0:
		sender = 1
	race_running = false
	_announce_winner.rpc(sender, nick_of(sender), time)


@rpc("authority", "call_local", "reliable")
func _announce_winner(peer_id: int, p_nick: String, time: float) -> void:
	race_running = false
	winner_decided.emit(peer_id, p_nick, time)


func _on_peer_disconnected(peer_id: int) -> void:
	nicks.erase(peer_id)
	player_left.emit(peer_id)
	if multiplayer.is_server():
		_sync.rpc(nicks, race_running, race_seed, mode, _race_started_msec, host_msec())
		if is_fry_match() and not fry_finished() and fry.alive.has(peer_id):
			fry.remove_player(peer_id, race_elapsed())
			_broadcast_fry()


func _on_server_disconnected() -> void:
	# Сами вышли через leave() — это не обрыв связи
	if not active:
		return
	_close()
	error = "Хост вышел из игры"
	disconnected.emit()


# --- EOS ---

func _setup_async(p_nick: String) -> bool:
	error = ""
	nick = p_nick.strip_edges().left(16)
	if _eos_ready:
		return true
	var env := _load_env()
	var creds := HCredentials.new()
	creds.product_name = "Hotdogs"
	creds.product_version = "1.0"
	creds.product_id = env.get("EOS_PRODUCT_ID", "")
	creds.sandbox_id = env.get("EOS_SANDBOX_ID", "")
	creds.deployment_id = env.get("EOS_DEPLOYMENT_ID", "")
	creds.client_id = env.get("EOS_CLIENT_ID", "")
	creds.client_secret = env.get("EOS_CLIENT_SECRET", "")
	creds.encryption_key = env.get("EOS_ENCRYPTION_KEY", "")
	if creds.client_id == "" or creds.client_secret == "":
		return _fail("В .env не заданы EOS_CLIENT_ID и EOS_CLIENT_SECRET")
	if not await HPlatform.setup_eos_async(creds):
		return _fail("Не удалось запустить EOS")
	if not await HAuth.login_anonymous_async(nick):
		return _fail("Не удалось войти в EOS")
	# Новый Device ID проходит через Connect.CreateUser, после которого EOSG не запоминает
	# локального пользователя для P2P (issue #92) — повторный вход это чинит
	if EOSGMultiplayerPeer.get_local_user_id() == "":
		if not await HAuth.login_game_services_async(HAuth._last_connect_login_opts):
			return _fail("Не удалось войти в EOS")
	_eos_ready = true
	return true


func _load_env() -> Dictionary:
	var env := {}
	var file := FileAccess.open("res://.env", FileAccess.READ)
	if file == null:
		return env
	while not file.eof_reached():
		var line := file.get_line().strip_edges()
		if line.begins_with("#"):
			continue
		var parts := line.split("=", false, 1)
		if parts.size() == 2:
			env[parts[0].strip_edges()] = parts[1].strip_edges().trim_prefix("\"").trim_suffix("\"")
	return env


func _fail(message: String) -> bool:
	error = message
	return false


func _close() -> void:
	_probe_msec = -1
	_clock_offset = 0
	_clock_initialized = false
	_round_trip = -1.0
	_jitter = 0.0
	_connection_route = ""
	active = false
	race_running = false
	race_seed = 0
	fry = FryMatch.new()
	nicks = {}
	multiplayer.multiplayer_peer = null
	if _peer != null:
		_peer.close()
	_peer = null
