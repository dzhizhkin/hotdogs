extends Node

## Клиент коопа. Комнаты и правила матча работают на Cloudflare.
signal lobby_changed
signal race_started
signal race_ended
signal player_state(peer_id: int, state: Array)
signal player_left(peer_id: int)
signal shoulder_windup(attacker_id: int, target_id: int, direction: Vector3)
signal shoulder_hit(attacker_id: int, target_id: int, direction: Vector3, position: Vector3)
signal fry_pass_resolved(attempt_id: int, result: String)
signal winner_decided(peer_id: int, nick: String, time: float)
signal disconnected

const DEFAULT_URL := "https://hotdogs-race.hotdogs-coop-server.workers.dev"
const CODE_LENGTH := 4
const CONNECT_TIMEOUT_MS := 15000

var active := false
var code := ""
var local_id := 0
var leader_id := 0
var nicks := {}
var ready_ids: Array = []
var participants: Array = []
var setup := {}
var lobby_notice := ""
var race_running := false
var race_seed := 0
var mode := GameMode.Kind.RACE
var fry := FryMatch.new()
var hands: Dictionary = {}
var error := ""

var _peer: WebSocketPeer
var _race_started_msec := 0
var _probe_msec := -1
var _clock_offset := 0
var _round_trip := -1.0
var _jitter := 0.0
var _trace_net := "--trace-coop" in OS.get_cmdline_user_args()


func is_host() -> bool:
	return active and local_id == leader_id


func host_async(p_nick: String) -> bool:
	_close()
	var request := HTTPRequest.new()
	request.timeout = CONNECT_TIMEOUT_MS / 1000.0
	add_child(request)
	if request.request(_server_url() + "/rooms", [], HTTPClient.METHOD_POST) != OK:
		request.queue_free()
		error = "Не удалось связаться с сервером кооператива"
		return false
	var reply: Array = await request.request_completed
	request.queue_free()
	if reply[0] != HTTPRequest.RESULT_SUCCESS or reply[1] != 201:
		error = "Не удалось создать комнату"
		return false
	var response = JSON.parse_string(reply[3].get_string_from_utf8())
	if not response is Dictionary or not response.has("code") or not response.has("ticket"):
		error = "Сервер вернул неверный код комнаты"
		return false
	return await _connect_async(p_nick, str(response.code), str(response.ticket))


func join_async(p_nick: String, p_code: String) -> bool:
	_close()
	return await _connect_async(p_nick, p_code.strip_edges().to_upper())


func _server_url() -> String:
	var address := OS.get_environment("HOTDOGS_COOP_URL").strip_edges().trim_suffix("/")
	return DEFAULT_URL if address.is_empty() else address


func _connect_async(nick: String, room_code: String, ticket := "") -> bool:
	error = ""
	var address := _server_url()
	var ws_address := ("wss://" + address.trim_prefix("https://")) if address.begins_with("https://") \
		else ("ws://" + address.trim_prefix("http://"))
	var uri := "%s/rooms/%s/ws?name=%s" % [ws_address, room_code.uri_encode(), nick.strip_edges().uri_encode()]
	if not ticket.is_empty():
		uri += "&ticket=" + ticket.uri_encode()
	code = room_code
	_peer = WebSocketPeer.new()
	if _peer.connect_to_url(uri) == OK:
		var deadline := Time.get_ticks_msec() + CONNECT_TIMEOUT_MS
		while not active and error.is_empty() and Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
		if active:
			return true
	_close()
	if error.is_empty():
		error = "Сервер кооператива не отвечает"
	return false


func leave() -> void:
	_close()
	error = ""


func configure_match(p_mode: GameMode.Kind, count: int, difficulty: RaceBot.Difficulty) -> void:
	if is_host() and not race_running:
		_send({"t": "setup", "mode": p_mode, "botCount": count, "difficulty": difficulty})


func set_ready(ready: bool) -> void:
	_send({"t": "ready", "ready": ready, "revision": setup.revision})


func start_match() -> void:
	if is_host() and not race_running:
		_send({"t": "start", "revision": setup.revision})


func send_bots(bots: Dictionary, now: int) -> void:
	if _peer == null or _peer.get_current_outbound_buffered_amount() >= 4096:
		return
	var states := []
	for id: int in bots:
		if not is_fry_match() or fry.alive.has(id):
			var bot: RaceBot = bots[id]
			states.append([id, _encode_state(bot.network_state(race_seed, now))])
	if not states.is_empty():
		_send({"t": "bot_states", "states": states})


func bot_shove(id: int) -> void:
	_send({"t": "bot_shove", "seed": race_seed, "id": id})


func end_race() -> void:
	if is_host() and race_running:
		_send({"t": "end"})


func is_fry_match() -> bool:
	return race_running and mode == GameMode.Kind.HOT_POTATO


func is_hands_match() -> bool:
	return race_running and mode == GameMode.Kind.GIANT_HANDS


func fry_finished() -> bool:
	return is_fry_match() and fry.finished()


func race_elapsed() -> float:
	return maxf(0.0, (host_msec() - _race_started_msec) / 1000.0) if race_running else 0.0


func host_msec() -> int:
	return Time.get_ticks_msec() + _clock_offset


func latency_label() -> String:
	if _round_trip < 0:
		return ""
	return "Пинг %d мс · разброс %d мс" % [roundi(_round_trip), roundi(_jitter)]


func trace_pass(peer_id: int, attempt_id: int, stage: String) -> void:
	if _trace_net:
		print("coop fry t=%d peer=%d attempt=%d %s" % [host_msec(), peer_id, attempt_id, stage])


func request_fry_pass(attempt: int, target: int, view_msec: int, state: Array) -> void:
	_send({"t": "pass", "seed": race_seed, "round": fry.round_number, "attempt": attempt,
		"target": target, "view": view_msec, "state": _encode_state(state)})


func request_shoulder_check() -> void:
	_send({"t": "shove", "seed": race_seed})


func claim_finish(bot := 0) -> void:
	var message := {"t": "finish", "seed": race_seed}
	if bot < 0:
		message.bot = bot
	_send(message)


func send_state(state: Array) -> void:
	if _peer != null and _peer.get_current_outbound_buffered_amount() < 4096:
		_send({"t": "state", "state": _encode_state(state)})


func nick_of(peer_id: int) -> String:
	if peer_id < 0 and peer_id >= -RaceBot.NAMES.size():
		return RaceBot.NAMES[-peer_id - 1]
	return nicks.get(peer_id, "Сосиска")


func _process(_delta: float) -> void:
	if _peer == null:
		return
	_peer.poll()
	while _peer != null and _peer.get_available_packet_count() > 0:
		var message = JSON.parse_string(_peer.get_packet().get_string_from_utf8())
		if message is Dictionary:
			_receive(message)
	if _peer == null:
		return
	if _peer.get_ready_state() == WebSocketPeer.STATE_CLOSED:
		if active:
			_close()
			error = "Связь с сервером кооператива потеряна"
			disconnected.emit()
		elif error.is_empty():
			error = "Не удалось подключиться к серверу кооператива"
	elif active and Time.get_ticks_msec() - _probe_msec >= 1000:
		_probe_msec = Time.get_ticks_msec()
		_send({"t": "ping", "sent": _probe_msec})


func _receive(message: Dictionary) -> void:
	match message.get("t"):
		"welcome":
			if not message.has("setup"):
				error = "Сервер кооператива ещё не обновлён"
				return
			local_id = int(message.id)
			_clock_offset = int(message.now) - Time.get_ticks_msec()
			active = true
			_apply_match(message)
			_probe_msec = Time.get_ticks_msec()
			_send({"t": "ping", "sent": _probe_msec})
		"error":
			match message.error:
				"not_found":
					error = "Комната %s не найдена" % code
				"full":
					error = "Комната заполнена"
				"bad_name":
					error = "Введите имя игрока"
				_:
					error = "Сервер отклонил подключение"
		"players", "left":
			_apply_roster(message)
			if message.t == "left":
				player_left.emit(int(message.id))
			lobby_changed.emit()
		"start":
			_apply_match(message)
			race_started.emit()
		"end":
			_apply_roster(message)
			lobby_notice = "Ведущий отключился. Матч завершён." if message.get("reason") == "host_left" else ""
			race_running = false
			fry = FryMatch.new()
			hands = {}
			race_ended.emit()
		"winner":
			_apply_roster(message)
			race_running = false
			var winner := int(message.id)
			winner_decided.emit(winner, nick_of(winner) if winner < 0 else str(message.nick), float(message.time))
		"states":
			for entry: Array in message.states:
				var state: Array = entry[1]
				if int(state[5]) != race_seed:
					continue
				state[0] = _vector(state[0])
				state[5] = int(state[5])
				state[6] = int(state[6])
				player_state.emit(int(entry[0]), state)
		"fry":
			_apply_fry(message.fry)
		"hands":
			if is_hands_match() and int(message.seed) == race_seed:
				_apply_hands(message.hands)
		"windup":
			shoulder_windup.emit(int(message.id), int(message.target), _vector(message.direction))
		"hit":
			shoulder_hit.emit(int(message.id), int(message.target), _vector(message.direction), _vector(message.position))
		"pass_result":
			trace_pass(local_id, int(message.attempt), str(message.result))
			fry_pass_resolved.emit(int(message.attempt), str(message.result))
		"pong":
			_sync_clock(int(message.sent), int(message.now))


func _sync_clock(sent: int, server_msec: int) -> void:
	if sent != _probe_msec:
		return
	var rtt := float(Time.get_ticks_msec() - sent)
	var offset := server_msec - sent - rtt / 2.0
	if _round_trip < 0:
		_clock_offset = roundi(offset)
		_round_trip = rtt
	else:
		_jitter = lerpf(_jitter, absf(rtt - _round_trip), 0.2)
		_round_trip = lerpf(_round_trip, rtt, 0.2)
		_clock_offset = roundi(lerpf(_clock_offset, offset, 0.15))


func _apply_roster(message: Dictionary) -> void:
	leader_id = int(message.leader)
	setup = message.setup
	ready_ids = message.ready.map(func(id): return int(id))
	nicks.clear()
	for player: Array in message.players:
		nicks[int(player[0])] = str(player[1])


func _apply_match(message: Dictionary) -> void:
	_apply_roster(message)
	lobby_notice = ""
	participants = message.get("participants", []).map(func(id): return int(id))
	race_seed = int(message.seed)
	_race_started_msec = int(message.started)
	race_running = _race_started_msec > 0
	mode = int(message.mode) as GameMode.Kind
	_apply_hands(message.get("hands", {}))
	fry = FryMatch.new()
	if message.has("fry"):
		_apply_fry(message.fry)


func _apply_hands(state: Dictionary) -> void:
	hands = state
	if hands.has("alive"):
		hands.alive = hands.alive.map(func(id): return int(id))
		hands.participants = hands.participants.map(func(id): return int(id))


func _apply_fry(state: Dictionary) -> void:
	fry.round_number = int(state.round)
	fry.holder = int(state.holder)
	fry.deadline = _round_time(int(state.deadline))
	fry.break_until = _round_time(int(state.get("breakUntil", 0)))
	fry.last_eliminated = int(state.eliminated)
	fry.return_target = int(state.returnTarget)
	fry.return_unlock_at = _round_time(int(state.returnUntil))
	fry.alive.clear()
	for id in state.alive:
		fry.alive.append(int(id))


func _round_time(msec: int) -> float:
	return (msec - _race_started_msec) / 1000.0 if msec else 0.0


func _encode_state(state: Array) -> Array:
	var pos: Vector3 = state[0]
	return [[pos.x, pos.y, pos.z], state[1], state[2], state[3], state[4], state[5], state[6]]


func _vector(value: Array) -> Vector3:
	return Vector3(value[0], value[1], value[2])


func _send(message: Dictionary) -> void:
	if _peer != null and _peer.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_peer.send_text(JSON.stringify(message))


func _close() -> void:
	if _peer != null and _peer.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_peer.close()
	_peer = null
	active = false
	code = ""
	local_id = 0
	leader_id = 0
	nicks.clear()
	setup.clear()
	ready_ids.clear()
	participants.clear()
	lobby_notice = ""
	race_running = false
	race_seed = 0
	mode = GameMode.Kind.RACE
	hands = {}
	fry = FryMatch.new()
	_probe_msec = -1
	_clock_offset = 0
	_round_trip = -1.0
	_jitter = 0.0
