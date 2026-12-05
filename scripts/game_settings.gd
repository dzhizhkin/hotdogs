extends Node

enum Violence { CARTOON, MEDIUM, REALISTIC }

const SETTINGS_PATH := "user://settings.cfg"
const VIOLENCE_NAMES := ["Мультяшная", "Средняя", "Реалистичная"]
const AUTO := "auto"
const FAST := "fast"
const BALANCED := "balanced"
const HIGH := "high"
const QUALITY_MODES := [AUTO, FAST, BALANCED, HIGH]
const QUALITY_NAMES := {FAST: "Быстро", BALANCED: "Баланс", HIGH: "Высокое"}
const PIXEL_BUDGETS := {
	FAST: 1440.0 * 900.0,
	BALANCED: 1920.0 * 1080.0,
	HIGH: 2560.0 * 1440.0,
}

var mode := AUTO
var detected_quality := FAST
var nickname := ""
var violence := Violence.MEDIUM
var bot_count := 3
var bot_difficulty := RaceBot.Difficulty.NORMAL
var _config := ConfigFile.new()
var _max_scale := 1.0
var _min_scale := 1.0
var _sample_seconds := 0.0
var _sample_frames := 0
var _fast_seconds := 0.0


func _ready() -> void:
	_config.load(SETTINGS_PATH)
	nickname = str(_config.get_value("player", "nick", ""))
	var saved_violence = _config.get_value("gameplay", "violence", Violence.MEDIUM)
	if saved_violence is int and saved_violence in Violence.values():
		violence = saved_violence as Violence
	var saved_difficulty = _config.get_value("solo", "difficulty", RaceBot.Difficulty.NORMAL)
	if saved_difficulty is int and saved_difficulty >= 1 and saved_difficulty < RaceBot.DIFFICULTY_NAMES.size():
		bot_difficulty = saved_difficulty as RaceBot.Difficulty
	bot_count = clampi(int(_config.get_value("solo", "bots", 0 if saved_difficulty == 0 else 3)), 0, RaceBot.MAX_COUNT)
	var saved_mode := str(_config.get_value("graphics", "mode", AUTO))
	if saved_mode in QUALITY_MODES:
		mode = saved_mode
	var saved_detection := str(_config.get_value("graphics", "detected_quality", ""))
	if PIXEL_BUDGETS.has(saved_detection):
		detected_quality = saved_detection
	elif DisplayServer.get_name() != "headless":
		detected_quality = _detect_quality()
		_config.set_value("graphics", "detected_quality", detected_quality)
		_config.save(SETTINGS_PATH)
	get_window().size_changed.connect(_apply_quality)
	_apply_quality()


func set_quality(new_mode: String) -> Error:
	if new_mode not in QUALITY_MODES:
		return ERR_INVALID_PARAMETER
	mode = new_mode
	_config.set_value("graphics", "mode", mode)
	_apply_quality()
	return _config.save(SETTINGS_PATH)


func save_nickname(value: String) -> Error:
	nickname = value
	_config.set_value("player", "nick", nickname)
	return _config.save(SETTINGS_PATH)


func set_violence(value: Violence) -> Error:
	_config.set_value("gameplay", "violence", value)
	var error := _config.save(SETTINGS_PATH)
	if error == OK:
		violence = value
	else:
		_config.set_value("gameplay", "violence", violence)
	return error


func set_solo_bots(count: int, difficulty: RaceBot.Difficulty) -> Error:
	bot_count = count
	_config.set_value("solo", "bots", count)
	bot_difficulty = difficulty
	_config.set_value("solo", "difficulty", bot_difficulty)
	return _config.save(SETTINGS_PATH)


func _detect_quality() -> String:
	if RenderingServer.get_video_adapter_type() == RenderingDevice.DEVICE_TYPE_DISCRETE_GPU:
		return BALANCED
	if RenderingServer.get_video_adapter_vendor().to_lower().contains("apple"):
		return BALANCED
	return FAST


func _apply_quality() -> void:
	var quality := detected_quality if mode == AUTO else mode
	var window := get_window()
	var size := window.size
	var budget: float = PIXEL_BUDGETS[quality]
	var pixels := maxf(1.0, float(size.x) * size.y)
	_max_scale = minf(1.0, sqrt(budget / pixels))
	_min_scale = minf(_max_scale, maxf(_max_scale * 0.65, sqrt(960.0 * 540.0 / pixels)))
	window.scaling_3d_scale = _max_scale
	window.msaa_3d = Viewport.MSAA_2X if quality == HIGH else Viewport.MSAA_DISABLED
	window.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if quality == BALANCED else Viewport.SCREEN_SPACE_AA_DISABLED
	_sample_seconds = 0.0
	_sample_frames = 0
	_fast_seconds = 0.0
	set_process(mode == AUTO and DisplayServer.get_name() != "headless")


func _process(delta: float) -> void:
	var window := get_window()
	if not window.has_focus() or not window.get_camera_3d():
		_sample_seconds = 0.0
		_sample_frames = 0
		_fast_seconds = 0.0
		return

	# Один долгий кадр на загрузке не должен менять разрешение всей гонки.
	_sample_seconds += minf(delta, 0.15)
	_sample_frames += 1
	if _sample_seconds < 2.0:
		return
	var fps := _sample_frames / _sample_seconds
	var target := minf(60.0, Engine.max_fps) if Engine.max_fps > 0 else 60.0
	if DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED:
		var refresh := DisplayServer.screen_get_refresh_rate(window.current_screen)
		if refresh > 0.0:
			target = minf(target, refresh)
	var scale := window.scaling_3d_scale
	if fps < target * 0.90:
		window.scaling_3d_scale = maxf(_min_scale, scale * clampf(sqrt(fps / target), 0.78, 0.94))
		_fast_seconds = 0.0
	elif fps >= target * 0.98 and scale < _max_scale:
		_fast_seconds += _sample_seconds
		if _fast_seconds >= 10.0:
			window.scaling_3d_scale = minf(_max_scale, scale * 1.06)
			_fast_seconds = 0.0
	else:
		_fast_seconds = 0.0
	_sample_seconds = 0.0
	_sample_frames = 0
