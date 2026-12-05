class_name GameInterface
extends CanvasLayer

signal solo_requested
signal host_requested
signal join_requested
signal resume_requested
signal restart_requested
signal leave_requested
signal room_requested
signal setup_changed(mode: GameMode.Kind, count: int, difficulty: RaceBot.Difficulty)
signal match_requested
signal readiness_requested

const CREAM := Color("#fff2df")
const PAPER := Color("#fffaee")
const INK := Color("#311b14")
const MUTED := Color("#725447")
const BORDER := Color("#d8bca2")
const RED := Color("#ae3023")
const GOLD := Color("#ffd584")
const SHOULDER_TUTORIAL := "Нажми E рядом с соперником, чтобы толкнуть его руками.\nПробел — отпрыгнуть от толчка."
const HUD_FILL := Color("#2b1712e8")
const HUD_BORDER := Color("#b483544a")
const HINT_TIME := 12.0
const CONTROLS := [["WASD", "Бег"], ["Пробел", "Прыжок"], ["Мышь", "Камера"], ["Esc", "Меню"]]

var menu: Control
var nickname: LineEdit
var room_code: LineEdit
var timer: Label
var fps: Label
var fade: ColorRect
var result: CenterContainer
## Пока открыто меню паузы, игрок не управляет сосиской
var paused := false
var _time_card: Control
var _place_card: Control
var _place: Label
var _fry_card: Control
var _fry_round: Label
var _fry_holder: Label
var _hands_card: Control
var _hands_round: Label
var _hands_hint: Label
var _room_card: Control
var _room_code: Label
var _room_players: Label
var _room_footer: Label
var _pause: Control
var _pause_note: Label
var _pause_resume: Button
var _pause_restart: Button
var _pause_room: Button
var _modes: Control
var _setup_title: Label
var _setup_copy_code: Button
var _setup_code := ""
var _setup_mode: OptionButton
var _setup_description: Label
var _setup_count: OptionButton
var _setup_difficulty: OptionButton
var _setup_players: Control
var _setup_roster: Label
var _setup_roster_title: Label
var _setup_note: Label
var _setup_ready: Button
var _setup_start: Button
var _setup_back: Button
var _result_title: Label
var _result_time: Label
var _result_note: Label
var _result_actions: Control
var _result_again: Button
var _result_room: Button
var _countdown: Label
var _hint: Control
var _hint_left := 0.0
var _spectator_hint: Label
var _shoulder_hint: Label
var _shoulder_tutorial_left := 0.0
var _shoulder_warning_left := 0.0
var _shoulder_warning_text := ""
var _shoulder_ready := false
var _status: Label
var _quality: OptionButton
var _violence: HSlider
var _actions: Array[Button] = []
var _heading_font := SystemFont.new()


func _ready() -> void:
	_heading_font.font_names = PackedStringArray(["Avenir Next", "Segoe UI", "DejaVu Sans"])
	_heading_font.font_weight = 900
	_build_hud()
	_build_menu()
	move_child(_modes, -1)


func _process(delta: float) -> void:
	_shoulder_tutorial_left = maxf(0.0, _shoulder_tutorial_left - delta)
	_shoulder_warning_left = maxf(0.0, _shoulder_warning_left - delta)
	_update_shoulder_hint()
	if _hint_left > 0.0:
		_hint_left = maxf(0.0, _hint_left - delta)
		_hint.modulate.a = minf(1.0, _hint_left / 0.6)
		_hint.visible = _hint_left > 0.0


func set_menu_busy(busy: bool, message: String) -> void:
	_status.text = message
	_status.visible = not message.is_empty()
	for action in _actions:
		action.disabled = busy
	nickname.editable = not busy
	room_code.editable = not busy
	_quality.disabled = busy
	_violence.editable = not busy


func show_race(show_timer: bool, show_place: bool, show_room: bool) -> void:
	menu.hide()
	_time_card.visible = show_timer
	_place_card.visible = show_place
	_room_card.visible = show_room
	_hint_left = HINT_TIME
	_hint.modulate.a = 1.0
	_hint.show()
	fps.show()



## Возврат из режима в комнату: карточки забега больше не нужны.
func show_room() -> void:
	fps.hide()
	_time_card.hide()
	_place_card.hide()
	_fry_card.hide()
	_hands_card.hide()
	clear_shoulder_hint()
	_countdown.hide()


func set_place(place: int, total: int) -> void:
	_place.text = "%d / %d" % [place, total]


func set_room(code: String, players: String, footer: String) -> void:
	_room_code.text = code
	_room_players.text = players
	_room_footer.text = footer
	_room_footer.visible = not footer.is_empty()


## Пустой restart_text или room_text прячет кнопку: в кооп их видит только ведущий.
func open_pause(restart_text: String, note: String, room_text := "") -> void:
	paused = true
	_modes.hide()
	_pause_restart.text = restart_text
	_pause_restart.visible = not restart_text.is_empty()
	_pause_room.text = room_text
	_pause_room.visible = not room_text.is_empty()
	_pause_note.text = note
	_pause_note.visible = not note.is_empty()
	_hint_left = 0.0
	_hint.hide()
	_pause.show()
	_pause_resume.grab_focus()


func open_modes() -> void:
	paused = true
	_pause.hide()
	_room_card.hide()
	_hint_left = 0.0
	_hint.hide()
	_modes.show()
	if _setup_ready.visible:
		_setup_ready.grab_focus()
	else:
		_setup_mode.grab_focus()


func modes_open() -> bool:
	return _modes.visible


func set_match_setup(mode: int, count: int, difficulty: int, online: bool, host: bool,
		code: String, roster: String, ready_count: int, player_count: int, ready: bool, notice: String) -> void:
	var can_edit := not online or host
	_setup_title.text = "Комната %s" % code if online else "Одиночная игра"
	if _setup_code != code:
		_setup_copy_code.text = "Скопировать код"
	_setup_code = code
	_setup_copy_code.visible = online
	_setup_mode.select(mode)
	_setup_mode.disabled = not can_edit
	_setup_description.text = GameMode.INFO[mode][1]
	_setup_count.select(count)
	_setup_count.disabled = not can_edit
	_setup_difficulty.select(difficulty - 1)
	_setup_difficulty.disabled = not can_edit or count == 0
	_setup_players.visible = online
	_setup_roster_title.text = "Готовы %d из %d" % [ready_count, player_count]
	_setup_roster.text = roster
	var enough := mode == GameMode.Kind.RACE or player_count + count >= 2
	_setup_ready.visible = online
	_setup_ready.text = "Отменить готовность" if ready else "Готов"
	_style_button(_setup_ready, not ready)
	_setup_start.visible = can_edit
	_setup_start.disabled = not enough or (online and ready_count != player_count)
	_setup_back.text = "Выйти из комнаты" if online else "В главное меню"
	_setup_note.text = notice
	if not enough:
		_setup_note.text = "Для этого режима нужны двое. Добавь бота или пригласи друга." if online \
			else "Для этого режима добавь хотя бы одного бота."
	elif online and notice.is_empty():
		_setup_note.text = "Каждый игрок должен нажать «Готов»."
		if ready_count == player_count:
			_setup_note.text = "Все готовы. Можно начинать." if host else "Все готовы. Ждём запуска от ведущего."
	_setup_note.visible = not _setup_note.text.is_empty()


func show_fry_round(round_info: String, holder: String, carrying: bool) -> void:
	_time_card.hide()
	_fry_card.show()
	_fry_round.text = round_info
	_fry_holder.text = holder
	_fry_holder.modulate = GOLD if carrying else CREAM


func show_hands_status(wave: int, survivors: int, instruction: String, watching: bool) -> void:
	_hint_left = 0.0
	_hint.hide()
	_time_card.hide()
	_room_card.hide()
	_hands_card.show()
	_hands_round.text = "Волна %d  ·  На арене: %d" % [maxi(1, wave), survivors]
	_hands_hint.text = instruction
	_hands_hint.modulate = GOLD if watching else CREAM


func show_spectator(target: String, can_switch: bool) -> void:
	_hint_left = 0.0
	_hint.hide()
	_spectator_hint.text = "Камера: %s" % target
	if can_switch:
		_spectator_hint.text += "\n← / → — сменить игрока"
	_spectator_hint.visible = not target.is_empty()


func hide_spectator() -> void:
	_spectator_hint.hide()


func show_fry_countdown(number: int) -> void:
	if number > 0:
		_countdown.text = str(number)
	_countdown.visible = number > 0


func show_arena_result(title: String, message: String, host: bool) -> void:
	close_pause()
	_fry_card.hide()
	_hands_card.hide()
	_room_card.hide()
	hide_spectator()
	_hint_left = 0.0
	_hint.hide()
	clear_shoulder_hint()
	_result_title.text = title
	_result_time.text = message
	_result_note.text = "" if host else "Следующий матч запускает ведущий"
	_result_note.visible = not host
	_result_room.text = ("В комнату" if Net.active else "Настройки матча") if host else "Выйти из комнаты"
	result.modulate.a = 1.0
	_result_actions.show()
	_result_room.grab_focus()


func set_arena_restart_available(available: bool) -> void:
	_result_again.visible = available


func hide_arena_result() -> void:
	result.modulate.a = 0.0
	_result_actions.hide()
	_result_again.show()
	_result_room.text = "Настройки матча"


func close_pause() -> void:
	paused = false
	_pause.hide()
	_modes.hide()
	if menu.visible:
		_actions[0].grab_focus()


func show_countdown(number: int) -> void:
	_countdown.text = str(number) if number > 0 else "Старт!"
	_countdown.show()
	if number == 0:
		create_tween().tween_callback(_countdown.hide).set_delay(0.75)


func show_shoulder_hint() -> void:
	_shoulder_tutorial_left = 5.0
	_update_shoulder_hint()


func set_shoulder_ready(ready: bool) -> void:
	_shoulder_ready = ready


func show_shoulder_warning(allow_airborne := false) -> void:
	_shoulder_warning_left = RaceShoulderChecks.WINDUP_TIME + 0.1
	_shoulder_warning_text = "Толчок! Отойди подальше" if allow_airborne else "Толчок! Пробел — отпрыгнуть"
	_update_shoulder_hint()


func clear_shoulder_hint() -> void:
	_shoulder_tutorial_left = 0.0
	_shoulder_warning_left = 0.0
	_shoulder_ready = false
	_shoulder_hint.hide()


func _update_shoulder_hint() -> void:
	_shoulder_hint.modulate = Color.WHITE
	if _shoulder_warning_left > 0.0:
		_shoulder_hint.text = _shoulder_warning_text
		_shoulder_hint.modulate = GOLD
	elif _shoulder_ready:
		_shoulder_hint.text = "E · Толкнуть"
	elif _shoulder_tutorial_left > 0.0:
		_shoulder_hint.text = SHOULDER_TUTORIAL
		_shoulder_hint.modulate.a = minf(1.0, _shoulder_tutorial_left / 0.4)
	else:
		_shoulder_hint.hide()
		return
	_shoulder_hint.show()


func show_finish(winner: String, finish_time: String, player_won := false, note := "") -> void:
	close_pause()
	_time_card.hide()
	_place_card.hide()
	_room_card.hide()
	_hint_left = 0.0
	_hint.hide()
	clear_shoulder_hint()
	_countdown.hide()
	if player_won:
		_result_title.text = "Ты выиграл гонку!"
	else:
		_result_title.text = "Хот-дог готов!" if winner.is_empty() else "Победитель — %s" % winner
	_result_time.text = "Время  %s" % finish_time
	_result_note.text = note
	_result_note.visible = not note.is_empty()


## Карточка с кнопками уезжает в нижнюю половину экрана, сверху празднует сосиска.
func show_result_actions() -> void:
	result.anchor_top = 0.5
	result.offset_top = 0.0
	_result_actions.show()
	_result_again.grab_focus()


func _build_menu() -> void:
	menu = Control.new()
	menu.name = "MainMenu"
	add_child(menu)
	menu.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	menu.hide()

	var poster := ColorRect.new()
	poster.color = Color("#8e271c")
	menu.add_child(poster)
	poster.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	poster.anchor_right = 0.57
	poster.clip_contents = true

	var art := MenuMayoShow.new()
	poster.add_child(art)
	art.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	art.anchor_bottom = 0.70

	var checks := Control.new()
	checks.mouse_filter = Control.MOUSE_FILTER_IGNORE
	poster.add_child(checks)
	checks.anchor_top = art.anchor_bottom
	checks.anchor_bottom = art.anchor_bottom
	checks.anchor_right = 1.0
	checks.offset_bottom = 18
	checks.draw.connect(func() -> void:
		for x in range(ceili(checks.size.x / 9.0)):
			checks.draw_rect(Rect2(x * 9, (x % 2) * 9, 9, 9), GOLD))
	checks.resized.connect(checks.queue_redraw)

	var caption := VBoxContainer.new()
	caption.add_theme_constant_override("separation", -12)
	poster.add_child(caption)
	caption.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	caption.anchor_top = art.anchor_bottom
	caption.offset_top = 18
	caption.offset_left = 42
	caption.alignment = BoxContainer.ALIGNMENT_CENTER
	var wordmark_font := _heading_font.duplicate() as SystemFont
	wordmark_font.font_italic = true
	var wordmark := _label("HOTDOGS", 104, PAPER)
	wordmark.add_theme_font_override("font", wordmark_font)
	wordmark.add_theme_color_override("font_shadow_color", Color("#572216"))
	wordmark.add_theme_constant_override("shadow_offset_x", 4)
	wordmark.add_theme_constant_override("shadow_offset_y", 5)
	caption.add_child(wordmark)
	var subtitle := _label("ГОНКА С ПРЕПЯТСТВИЯМИ", 17, GOLD)
	subtitle.add_theme_font_override("font", _heading_font)
	caption.add_child(subtitle)

	var panel := ColorRect.new()
	panel.color = Color("#fff5e6")
	menu.add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.anchor_left = poster.anchor_right

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	panel.add_child(scroll)
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(center)
	var form := VBoxContainer.new()
	form.custom_minimum_size.x = 420.0
	form.add_theme_constant_override("separation", 18)
	center.add_child(form)

	var title := _label("На старт!", 54, INK)
	title.add_theme_font_override("font", _heading_font)
	form.add_child(title)

	var solo_section := VBoxContainer.new()
	solo_section.add_theme_constant_override("separation", 8)
	form.add_child(solo_section)
	var solo := _button("Играть одному", true)
	solo.name = "Solo"
	solo.pressed.connect(solo_requested.emit)
	solo_section.add_child(solo)
	form.add_child(_divider())

	var online := VBoxContainer.new()
	online.add_theme_constant_override("separation", 8)
	form.add_child(online)
	var online_title := _label("Игра с друзьями", 25, INK)
	online_title.add_theme_font_override("font", _heading_font)
	online.add_child(online_title)
	nickname = _field("Твой ник", 16)
	nickname.name = "Nickname"
	nickname.text = GameSettings.nickname
	var host_row := HBoxContainer.new()
	host_row.add_theme_constant_override("separation", 8)
	online.add_child(host_row)
	nickname.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host_row.add_child(nickname)
	var host := _button("Создать комнату")
	host.custom_minimum_size.x = 184
	host.pressed.connect(host_requested.emit)
	host_row.add_child(host)

	var join_row := HBoxContainer.new()
	join_row.add_theme_constant_override("separation", 8)
	online.add_child(join_row)
	room_code = _field("Код комнаты", Net.CODE_LENGTH)
	room_code.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	join_row.add_child(room_code)
	var join := _button("Войти")
	join.custom_minimum_size.x = host.custom_minimum_size.x
	join_row.add_child(join)
	join.pressed.connect(join_requested.emit)
	room_code.text_submitted.connect(func(_text: String) -> void:
		if not join.disabled:
			join_requested.emit())
	_actions = [solo, host, join]

	_status = _label("", 15, RED)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size.x = form.custom_minimum_size.x
	_status.hide()
	form.add_child(_status)
	form.add_child(_divider())

	_quality = _option_row(form, "Графика", "GraphicsQuality")
	_quality.tooltip_text = "Авто подстраивает разрешение 3D во время игры, чтобы удерживать 60 FPS"
	_quality.add_item("Авто · %s" % GameSettings.QUALITY_NAMES[GameSettings.detected_quality])
	for index in range(1, GameSettings.QUALITY_MODES.size()):
		_quality.add_item(GameSettings.QUALITY_NAMES[GameSettings.QUALITY_MODES[index]])
	_quality.select(GameSettings.QUALITY_MODES.find(GameSettings.mode))
	_quality.item_selected.connect(_select_quality)
	_build_violence_slider(form)

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 8)
	form.add_child(footer)
	var key := _label("F11", 13, INK)
	key.add_theme_stylebox_override("normal", _box(PAPER, 5, BORDER, 7, 2))
	key.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	footer.add_child(key)
	var key_caption := _label("Полный экран / окно", 14, MUTED)
	key_caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(key_caption)
	var quit := _button("Выйти из игры")
	quit.name = "Quit"
	quit.custom_minimum_size.x = 184
	quit.pressed.connect(get_tree().quit)
	footer.add_child(quit)


func _select_quality(index: int) -> void:
	var error := GameSettings.set_quality(GameSettings.QUALITY_MODES[index])
	set_menu_busy(false, "" if error == OK else "Не удалось сохранить качество графики")


func _build_violence_slider(parent: Control) -> void:
	var setting := VBoxContainer.new()
	setting.add_theme_constant_override("separation", 6)
	parent.add_child(setting)
	var row := HBoxContainer.new()
	setting.add_child(row)
	var caption := _label("Жестокость", 18, INK)
	caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(caption)
	var level := _label(GameSettings.VIOLENCE_NAMES[GameSettings.violence], 16, MUTED)
	row.add_child(level)

	_violence = HSlider.new()
	_violence.name = "Violence"
	_violence.max_value = GameSettings.VIOLENCE_NAMES.size() - 1
	_violence.step = 1.0
	_violence.tick_count = GameSettings.VIOLENCE_NAMES.size()
	_violence.ticks_on_borders = true
	_violence.scrollable = false
	_violence.custom_minimum_size.y = 26.0
	_violence.accessibility_name = caption.text
	_violence.tooltip_text = "На реалистичном уровне кровь появляется при взрыве и разрезании"
	_violence.add_theme_stylebox_override("slider", _box(BORDER, 4, BORDER, 0, 3))
	_violence.add_theme_stylebox_override("grabber_area", _box(RED, 4, RED, 0, 3))
	_violence.add_theme_stylebox_override("grabber_area_highlight", _box(RED.lightened(0.15), 4, RED, 0, 3))
	var tick := Image.create_empty(2, 6, false, Image.FORMAT_RGBA8)
	tick.fill(MUTED)
	_violence.add_theme_icon_override("tick", ImageTexture.create_from_image(tick))
	_violence.set_value_no_signal(GameSettings.violence)
	setting.add_child(_violence)
	_violence.value_changed.connect(func(value: float) -> void:
		var error := GameSettings.set_violence(int(value) as GameSettings.Violence)
		if error != OK:
			_violence.set_value_no_signal(GameSettings.violence)
		level.text = GameSettings.VIOLENCE_NAMES[GameSettings.violence]
		set_menu_busy(false, "" if error == OK else "Не удалось сохранить уровень жестокости"))


func _build_hud() -> void:
	fade = ColorRect.new()
	fade.color = Color.BLACK
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(fade)
	fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	# Слева сверху — карточки забега, справа — комната кооператива
	var stats := HBoxContainer.new()
	stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stats.add_theme_constant_override("separation", 10)
	add_child(stats)
	stats.position = Vector2(24.0, 20.0)
	timer = _label("0:00.0", 30, CREAM)
	_time_card = _stat_card("Время", timer)
	stats.add_child(_time_card)
	_place = _label("1 / 1", 30, GOLD)
	_place_card = _stat_card("Место", _place)
	stats.add_child(_place_card)
	_time_card.hide()
	_place_card.hide()

	_fry_round = _label("", 22, CREAM)
	_fry_card = _stat_card("Горячая бомба", _fry_round)
	stats.add_child(_fry_card)
	_fry_holder = _label("", 16, Color.WHITE)
	_fry_round.get_parent().add_child(_fry_holder)
	_fry_card.hide()

	_hands_round = _label("", 22, CREAM)
	_hands_card = _stat_card("Руки сверху", _hands_round)
	stats.add_child(_hands_card)
	_hands_hint = _label("", 16, CREAM)
	_hands_round.get_parent().add_child(_hands_hint)
	_hands_card.hide()

	_room_code = _label("", 30, GOLD)
	_room_code.add_theme_font_override("font", _heading_font)
	_room_card = _stat_card("Участники", _room_code)
	add_child(_room_card)
	_room_card.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_room_card.offset_right = -24.0
	_room_card.offset_left = -24.0
	_room_card.offset_top = 20.0
	_room_card.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_room_card.custom_minimum_size.x = 200.0
	var room_rows := _room_code.get_parent()
	room_rows.add_child(_rule())
	_room_players = _label("", 17, CREAM)
	room_rows.add_child(_room_players)
	_room_footer = _label("", 15, GOLD)
	room_rows.add_child(_room_footer)
	_room_card.hide()

	fps = _label("", 13, Color(CREAM, 0.6))
	fps.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.5))
	fps.add_theme_constant_override("shadow_offset_y", 1)
	add_child(fps)
	fps.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	fps.offset_right = -16.0
	fps.offset_bottom = -12.0
	fps.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	fps.grow_vertical = Control.GROW_DIRECTION_BEGIN
	fps.hide()

	var hint_row := CenterContainer.new()
	hint_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(hint_row)
	hint_row.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	hint_row.offset_top = -64.0
	hint_row.offset_bottom = -20.0
	var hint := PanelContainer.new()
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint.add_theme_stylebox_override("panel", _box(HUD_FILL, 12, HUD_BORDER, 14, 7))
	hint_row.add_child(hint)
	var keys := HBoxContainer.new()
	keys.mouse_filter = Control.MOUSE_FILTER_IGNORE
	keys.add_theme_constant_override("separation", 6)
	hint.add_child(keys)
	for index in CONTROLS.size():
		if index > 0:
			keys.add_child(_label("   ", 15, CREAM))
		keys.add_child(_keycap(CONTROLS[index][0]))
		keys.add_child(_label(CONTROLS[index][1], 16, CREAM))
	_hint = hint
	_hint.hide()
	_spectator_hint = _badge("", 17, GOLD)
	_spectator_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint_row.add_child(_spectator_hint)
	_spectator_hint.hide()

	var shoulder_prompt := CenterContainer.new()
	shoulder_prompt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shoulder_prompt)
	shoulder_prompt.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	shoulder_prompt.offset_top = -128.0
	shoulder_prompt.offset_bottom = -69.0
	_shoulder_hint = _badge(SHOULDER_TUTORIAL, 17, CREAM)
	_shoulder_hint.name = "ShoulderHint"
	_shoulder_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	shoulder_prompt.add_child(_shoulder_hint)
	_shoulder_hint.hide()

	var start_prompt := CenterContainer.new()
	start_prompt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(start_prompt)
	start_prompt.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_countdown = _label("", 76, GOLD)
	_countdown.name = "StartCountdown"
	_countdown.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_countdown.custom_minimum_size.x = 132.0
	_countdown.add_theme_font_override("font", _heading_font)
	_countdown.add_theme_stylebox_override("normal", _box(Color("#301a14ed"), 22, Color("#79503b"), 28, 8))
	start_prompt.add_child(_countdown)
	_countdown.hide()

	result = CenterContainer.new()
	result.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(result)
	result.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	result.modulate.a = 0.0
	var card := PanelContainer.new()
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_theme_stylebox_override("panel", _box(Color("#301a14"), 26, Color("#79503b"), 42, 28))
	result.add_child(card)
	var result_text := VBoxContainer.new()
	result_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	result_text.add_theme_constant_override("separation", 8)
	card.add_child(result_text)
	_result_title = _label("Хот-дог готов!", 46, GOLD)
	_result_title.add_theme_font_override("font", _heading_font)
	_result_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	result_text.add_child(_result_title)
	_result_time = _label("", 23, CREAM)
	_result_time.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	result_text.add_child(_result_time)
	_result_note = _label("", 16, Color(CREAM, 0.7))
	_result_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	result_text.add_child(_result_note)
	_result_note.hide()
	_result_actions = VBoxContainer.new()
	result_text.add_child(_result_actions)
	_result_actions.add_child(_spacer(10.0))
	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", 10)
	_result_actions.add_child(actions)
	_result_again = _button("Ещё раз", true)
	_result_again.name = "PlayAgain"
	_result_again.custom_minimum_size.x = 190.0
	_result_again.pressed.connect(restart_requested.emit)
	actions.add_child(_result_again)
	_result_room = _button("Настройки матча")
	_result_room.custom_minimum_size = Vector2(150.0, 54.0)
	_result_room.pressed.connect(room_requested.emit)
	actions.add_child(_result_room)
	_result_actions.hide()

	_build_pause()
	_build_modes()


func _build_pause() -> void:
	_pause = ColorRect.new()
	_pause.name = "Pause"
	(_pause as ColorRect).color = Color("#1a0e0ab0")
	# Клик мимо карточки не должен захватывать курсор игрой
	_pause.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_pause)
	_pause.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pause.hide()
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pause.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _box(Color("#fff5e6"), 22, BORDER, 36, 30))
	center.add_child(card)
	var rows := VBoxContainer.new()
	rows.custom_minimum_size.x = 340.0
	rows.add_theme_constant_override("separation", 12)
	card.add_child(rows)
	var title := _label("Пауза", 46, INK)
	title.add_theme_font_override("font", _heading_font)
	rows.add_child(title)
	_pause_note = _label("", 16, MUTED)
	_pause_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rows.add_child(_pause_note)
	rows.add_child(_spacer(4.0))
	_pause_resume = _button("Продолжить", true)
	_pause_resume.name = "Resume"
	_pause_resume.pressed.connect(resume_requested.emit)
	rows.add_child(_pause_resume)
	_pause_restart = _button("Начать заново")
	_pause_restart.name = "Restart"
	_pause_restart.pressed.connect(restart_requested.emit)
	rows.add_child(_pause_restart)
	_pause_room = _button("В комнату")
	_pause_room.name = "Room"
	_pause_room.pressed.connect(room_requested.emit)
	rows.add_child(_pause_room)
	var leave := _button("Выйти в меню")
	leave.name = "Leave"
	leave.pressed.connect(leave_requested.emit)
	rows.add_child(leave)
	rows.add_child(_spacer(2.0))
	var shortcut := HBoxContainer.new()
	shortcut.alignment = BoxContainer.ALIGNMENT_CENTER
	shortcut.add_theme_constant_override("separation", 8)
	rows.add_child(shortcut)
	var key := _label("Esc", 13, INK)
	key.add_theme_stylebox_override("normal", _box(PAPER, 5, BORDER, 7, 2))
	shortcut.add_child(key)
	shortcut.add_child(_label("Вернуться в игру", 14, MUTED))


func _build_modes() -> void:
	_modes = ColorRect.new()
	_modes.name = "MatchSetup"
	(_modes as ColorRect).color = Color("#1a0e0ad9")
	add_child(_modes)
	_modes.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_modes.hide()
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	_modes.add_child(scroll)
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(center)
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _box(Color("#fff5e6"), 22, BORDER, 30, 24))
	center.add_child(card)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 14)
	card.add_child(rows)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 18)
	rows.add_child(header)
	_setup_title = _label("", 40, INK)
	_setup_title.add_theme_font_override("font", _heading_font)
	_setup_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_setup_title)
	_setup_copy_code = _button("Скопировать код")
	_setup_copy_code.custom_minimum_size.x = 170
	_setup_copy_code.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_setup_copy_code.pressed.connect(func() -> void:
		DisplayServer.clipboard_set(_setup_code)
		_setup_copy_code.text = "Код скопирован")
	header.add_child(_setup_copy_code)

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 28)
	rows.add_child(columns)

	var options := VBoxContainer.new()
	options.custom_minimum_size.x = 360
	options.add_theme_constant_override("separation", 10)
	columns.add_child(options)
	_setup_mode = _option_row(options, "Режим игры", "GameMode")
	for kind: GameMode.Kind in GameMode.INFO:
		_setup_mode.add_item(GameMode.INFO[kind][0])
	_setup_description = _label("", 16, MUTED)
	_setup_description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_setup_description.custom_minimum_size.y = 52
	options.add_child(_setup_description)

	_setup_count = _option_row(options, "Количество ботов", "BotCount")
	_setup_count.add_item("Без ботов")
	for count in range(1, RaceBot.MAX_COUNT + 1):
		_setup_count.add_item(str(count))
	_setup_difficulty = _option_row(options, "Сложность ботов", "BotDifficulty")
	for index in range(1, RaceBot.DIFFICULTY_NAMES.size()):
		_setup_difficulty.add_item(RaceBot.DIFFICULTY_NAMES[index])
	for option in [_setup_mode, _setup_count, _setup_difficulty]:
		option.item_selected.connect(_emit_setup)

	var roster := VBoxContainer.new()
	roster.custom_minimum_size.x = 262
	roster.add_theme_constant_override("separation", 8)
	columns.add_child(roster)
	_setup_players = roster
	_setup_roster_title = _label("", 22, INK)
	roster.add_child(_setup_roster_title)
	_setup_roster = _label("", 16, MUTED)
	_setup_roster.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	roster.add_child(_setup_roster)

	_setup_note = _label("", 16, MUTED)
	_setup_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rows.add_child(_setup_note)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	rows.add_child(actions)
	_setup_ready = _button("Готов")
	_setup_ready.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_setup_ready.pressed.connect(readiness_requested.emit)
	actions.add_child(_setup_ready)
	_setup_start = _button("Начать матч", true)
	_setup_start.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_setup_start.pressed.connect(match_requested.emit)
	actions.add_child(_setup_start)
	_setup_back = _button("В главное меню")
	_setup_back.pressed.connect(leave_requested.emit)
	rows.add_child(_setup_back)


func _emit_setup(_index: int) -> void:
	setup_changed.emit(_setup_mode.selected as GameMode.Kind, _setup_count.selected,
		(_setup_difficulty.selected + 1) as RaceBot.Difficulty)


func _stat_card(caption: String, value: Label) -> PanelContainer:
	var card := PanelContainer.new()
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_theme_stylebox_override("panel", _box(HUD_FILL, 14, HUD_BORDER, 16, 9))
	var rows := VBoxContainer.new()
	rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_theme_constant_override("separation", 2)
	card.add_child(rows)
	var title := _label(caption.to_upper(), 12, Color(GOLD, 0.75))
	title.add_theme_font_override("font", _heading_font)
	rows.add_child(title)
	value.add_theme_font_override("font", _heading_font)
	rows.add_child(value)
	return card


func _keycap(value: String) -> Label:
	var key := _label(value, 13, INK)
	key.add_theme_font_override("font", _heading_font)
	key.add_theme_stylebox_override("normal", _box(CREAM, 5, GOLD, 7, 2))
	key.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return key


func _rule() -> ColorRect:
	var line := ColorRect.new()
	line.color = HUD_BORDER
	line.custom_minimum_size.y = 1.0
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return line


func _spacer(height: float) -> Control:
	var gap := Control.new()
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gap.custom_minimum_size.y = height
	return gap


func _badge(value: String, size: int, color: Color) -> Label:
	var label := _label(value, size, color)
	label.add_theme_stylebox_override("normal", _box(Color("#2b1712e8"), 12, Color("#b483544a"), 14, 7))
	return label


func _label(value: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.text = value
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label


func _button(value: String, primary := false) -> Button:
	var button := Button.new()
	button.text = value
	button.custom_minimum_size.y = 54.0 if primary else 44.0
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_style_button(button, primary)
	return button


func _style_button(button: BaseButton, primary: bool) -> void:
	var color := CREAM if primary else INK
	button.add_theme_font_size_override("font_size", 21 if primary else 17)
	button.add_theme_font_override("font", _heading_font)
	button.add_theme_color_override("font_color", color)
	button.add_theme_color_override("font_hover_color", color)
	button.add_theme_color_override("font_focus_color", color)
	button.add_theme_color_override("font_pressed_color", color)
	button.add_theme_color_override("font_disabled_color", MUTED)
	button.add_theme_stylebox_override("normal", _box(RED if primary else PAPER, 10, RED if primary else BORDER))
	button.add_theme_stylebox_override("hover", _box(Color("#bc3d2a") if primary else Color("#ffedce"), 10, RED if primary else BORDER))
	button.add_theme_stylebox_override("pressed", _box(Color("#8e251b") if primary else Color("#f1d3ab"), 10, RED if primary else BORDER))
	button.add_theme_stylebox_override("disabled", _box(Color("#efdfc9"), 10, BORDER))
	button.add_theme_stylebox_override("focus", _box(Color.TRANSPARENT, 10, RED.darkened(0.3), 12, 8, 2))


func _field(placeholder: String, limit: int) -> LineEdit:
	var field := LineEdit.new()
	field.placeholder_text = placeholder
	field.max_length = limit
	field.custom_minimum_size.y = 44.0
	field.add_theme_font_size_override("font_size", 17)
	field.add_theme_color_override("font_color", INK)
	field.add_theme_color_override("font_placeholder_color", MUTED)
	field.add_theme_color_override("caret_color", INK)
	field.add_theme_color_override("selection_color", RED)
	field.add_theme_color_override("font_selected_color", PAPER)
	field.add_theme_color_override("font_uneditable_color", MUTED)
	field.add_theme_stylebox_override("normal", _box(PAPER, 10, BORDER))
	field.add_theme_stylebox_override("focus", _box(Color.TRANSPARENT, 10, RED, 12, 8, 2))
	field.add_theme_stylebox_override("read_only", _box(Color("#efdfc9"), 10, BORDER))
	return field


func _option_row(parent: Control, title: String, node_name: String) -> OptionButton:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	parent.add_child(row)
	var caption := _label(title, 18, INK)
	caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(caption)
	var option := OptionButton.new()
	option.name = node_name
	option.custom_minimum_size = Vector2(214.0, 44.0)
	option.add_theme_constant_override("modulate_arrow", 1)
	option.add_theme_constant_override("arrow_margin", 14)
	_style_button(option, false)
	row.add_child(option)
	var popup := option.get_popup()
	popup.add_theme_stylebox_override("panel", _box(PAPER, 10, BORDER))
	popup.add_theme_stylebox_override("hover", _box(Color("#ffedce"), 6, Color.TRANSPARENT))
	popup.add_theme_color_override("font_color", INK)
	popup.add_theme_color_override("font_hover_color", INK)
	popup.add_theme_font_size_override("font_size", 17)
	popup.add_theme_constant_override("v_separation", 12)
	return option


func _divider() -> ColorRect:
	var line := ColorRect.new()
	line.color = BORDER
	line.custom_minimum_size.y = 1.0
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return line


func _box(fill: Color, radius: int, border: Color, horizontal := 12, vertical := 8, width := 1) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(width)
	style.set_corner_radius_all(radius)
	style.content_margin_left = horizontal
	style.content_margin_right = horizontal
	style.content_margin_top = vertical
	style.content_margin_bottom = vertical
	return style
