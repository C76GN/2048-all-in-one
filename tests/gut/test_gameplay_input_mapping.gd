## 验证玩法输入上下文与 gf 输入映射工具的按键消费时序。
extends GutTest


# --- 常量 ---

const GAMEPLAY_INPUT_CONTEXT: GFInputContext = preload("res://features/game_session/resources/input/gameplay_input_context.tres")
const ACTION_MOVE_LEFT: StringName = &"move_left"
const ACTION_MOVE_RIGHT: StringName = &"move_right"
const ACTION_REDO: StringName = &"redo"
const _SETTINGS_SCENE: PackedScene = preload(
	"res://features/settings/scenes/menus/settings_menu.tscn"
)
const _SETTINGS_SCRIPT_PATH: String = "res://features/settings/scripts/menus/settings_menu.gd"
const _PAUSE_MENU_SCRIPT_PATH: String = "res://features/game_session/scripts/ui/pause_menu.gd"
const _GAME_OVER_MENU_SCRIPT_PATH: String = "res://features/game_session/scripts/ui/game_over_menu.gd"


# --- 测试用例 ---

func test_keyboard_action_survives_until_next_system_poll() -> void:
	var input_mapping: GFInputMappingUtility = GFInputMappingUtility.new()
	input_mapping.enable_context(GAMEPLAY_INPUT_CONTEXT, 100)

	input_mapping.handle_input_event(_make_key_event(KEY_D, KEY_D))
	await get_tree().process_frame

	assert_true(input_mapping.consume_action(ACTION_MOVE_RIGHT), "键盘输入不应在系统轮询前被 process_frame 提前清除。")
	assert_false(input_mapping.consume_action(ACTION_MOVE_RIGHT), "consume_action 应只消费一次 just_started 状态。")


func test_transient_keyboard_action_clears_after_next_frame_utility_tick() -> void:
	var input_mapping: GFInputMappingUtility = GFInputMappingUtility.new()
	input_mapping.enable_context(GAMEPLAY_INPUT_CONTEXT, 100)

	input_mapping.handle_input_event(_make_key_event(KEY_LEFT))
	assert_true(input_mapping.was_action_just_started(ACTION_MOVE_LEFT))

	input_mapping.tick(0.016)
	assert_true(input_mapping.was_action_just_started(ACTION_MOVE_LEFT), "同帧 utility tick 不应提前清除输入缓冲。")

	await get_tree().process_frame
	input_mapping.tick(0.016)

	assert_false(input_mapping.was_action_just_started(ACTION_MOVE_LEFT))
	assert_true(input_mapping.is_action_active(ACTION_MOVE_LEFT))


func test_redo_keyboard_mapping_is_registered() -> void:
	var input_mapping: GFInputMappingUtility = GFInputMappingUtility.new()
	input_mapping.enable_context(GAMEPLAY_INPUT_CONTEXT, 100)

	input_mapping.handle_input_event(_make_key_event(KEY_Y, KEY_Y))

	assert_true(input_mapping.consume_action(ACTION_REDO), "Y 键应映射为重做动作。")
	assert_false(input_mapping.consume_action(ACTION_REDO), "重做动作应只消费一次。")


func test_keyboard_view_actions_are_part_of_gameplay_context() -> void:
	var input_mapping: GFInputMappingUtility = GFInputMappingUtility.new()
	input_mapping.enable_context(GAMEPLAY_INPUT_CONTEXT, 100)

	input_mapping.handle_input_event(_make_key_event(KEY_Q, KEY_Q))

	assert_true(
		input_mapping.consume_action(GameplayInputActions.VIEW_ZOOM_OUT),
		"键盘必须能够完成棋盘视图缩放。"
	)


func test_move_action_started_marks_keyboard_and_gamepad_receipts_before_poll() -> void:
	var input_mapping: GFInputMappingUtility = GFInputMappingUtility.new()
	input_mapping.enable_context(GAMEPLAY_INPUT_CONTEXT, 100)
	var signal_utility: GFSignalUtility = GFSignalUtility.new()
	var trace: RecordingPerformanceTraceUtility = (
		RecordingPerformanceTraceUtility.new()
	)
	var input_system: PlayerInputSystem = PlayerInputSystem.new()
	input_system._performance_trace_utility = trace
	input_system._is_active = true
	input_system._is_playing = true
	var connection: GFSignalConnection = signal_utility.connect_signal(
		input_mapping.action_started,
		Callable(input_system, &"_on_input_action_started"),
		input_system
	)

	input_mapping.handle_input_event(_make_key_event(KEY_D, KEY_D))
	input_mapping.handle_input_event(_make_joy_button_event(JOY_BUTTON_DPAD_UP))

	assert_true(connection != null and connection.is_active())
	assert_true(
		trace.acknowledged_actions == [
			GameplayInputActions.MOVE_RIGHT,
			GameplayInputActions.MOVE_UP,
		],
		"键盘和手柄动作必须在 PlayerInputSystem 轮询前冻结同一 GF 映射入口时间。"
	)
	signal_utility.disconnect_owner(input_system)


func test_unconsumable_move_tick_explicitly_discards_latency_receipt() -> void:
	var input_mapping: GFInputMappingUtility = GFInputMappingUtility.new()
	input_mapping.enable_context(GAMEPLAY_INPUT_CONTEXT, 100)
	var input_assist: GFInputAssistUtility = GFInputAssistUtility.new()
	input_assist.init()
	var trace: RecordingPerformanceTraceUtility = (
		RecordingPerformanceTraceUtility.new()
	)
	var input_system: PlayerInputSystem = PlayerInputSystem.new()
	input_system._input_mapping = input_mapping
	input_system._input_assist = input_assist
	input_system._performance_trace_utility = trace
	input_system._is_active = true
	input_system._is_playing = true

	input_system.tick(PlayerInputSystem._MOVE_INTENT_BUFFER_SECONDS + 0.01)

	assert_true(
		trace.discard_reasons == [&"move_intent_not_consumable"],
		"GF 的 180 ms 意图窗口为空或失效时，不得把旧输入收据留给以后动作。"
	)
	input_assist.dispose()


func test_invalid_move_feedback_uses_gf_notification_queue() -> void:
	var input_system: PlayerInputSystem = PlayerInputSystem.new()
	var notifications: GFNotificationUtility = GFNotificationUtility.new()
	input_system._notifications = notifications

	input_system._show_invalid_move_feedback()
	var notification_record: Dictionary = notifications.get_active_notification()

	assert_true(
		GFVariantData.get_option_string(notification_record, "message").contains("无法移动")
		or GFVariantData.get_option_string(notification_record, "message").contains("No move"),
		"无效移动提示应使用本地化文案或安全 fallback。"
	)
	var duration: float = GFVariantData.get_option_float(notification_record, "duration_seconds")
	assert_true(duration > 0.0 and duration <= 2.0, "无效移动提示应短暂显示。")
	assert_true(
		GFVariantData.get_option_int(notification_record, "level") == GFNotificationUtility.Level.WARNING,
		"无效移动应进入 GF 警告级通知队列。"
	)
	assert_false(
		GFVariantData.get_option_string(notification_record, "message").contains("[color="),
		"通知翻译只负责文案；警告颜色必须由 HUD 的高对比语义表面负责。"
	)


func test_player_input_discards_gameplay_actions_while_time_is_paused() -> void:
	var input_mapping: GFInputMappingUtility = GFInputMappingUtility.new()
	input_mapping.enable_context(GAMEPLAY_INPUT_CONTEXT, 100)
	var time_utility: GFTimeUtility = GFTimeUtility.new()
	time_utility.init()
	time_utility.is_paused = true
	var pause_utility: GamePauseUtility = GamePauseUtility.new()
	pause_utility._time_utility = time_utility
	var input_system: PlayerInputSystem = PlayerInputSystem.new()
	input_system.init()
	input_system._input_mapping = input_mapping
	input_system._pause_utility = pause_utility
	input_system._is_active = true
	input_system._is_playing = true

	input_mapping.handle_input_event(_make_key_event(KEY_D, KEY_D))
	input_system.tick(0.016)

	assert_true(input_system.ignore_pause, "输入 System 应在 GF 暂停期间继续接收恢复意图。")
	assert_true(input_system.ignore_time_scale, "输入 System 不应受玩法时间缩放影响。")
	assert_false(
		input_mapping.consume_action(ACTION_MOVE_RIGHT),
		"暂停期间积累的移动输入必须被丢弃，不得在恢复后补执行。"
	)
	input_system.dispose()


func test_blocked_animation_buffers_only_latest_move_intent_and_consumes_once() -> void:
	var input_mapping: GFInputMappingUtility = GFInputMappingUtility.new()
	input_mapping.enable_context(GAMEPLAY_INPUT_CONTEXT, 100)
	var input_assist: GFInputAssistUtility = GFInputAssistUtility.new()
	input_assist.init()
	var animation: ProbeBlockingAnimationUtility = ProbeBlockingAnimationUtility.new()
	var input_system: RecordingPlayerInputSystem = RecordingPlayerInputSystem.new()
	input_system._input_mapping = input_mapping
	input_system._input_assist = input_assist
	input_system._board_animation_utility = animation
	input_system._is_active = true
	input_system._is_playing = true

	input_mapping.handle_input_event(_make_key_event(KEY_D, KEY_D))
	input_system.tick(0.016)
	assert_true(input_assist.has_buffered_action(GameplayInputActions.MOVE_RIGHT))

	input_mapping.handle_input_event(_make_key_event(KEY_A, KEY_A))
	input_system.tick(0.016)
	assert_false(
		input_assist.has_buffered_action(GameplayInputActions.MOVE_RIGHT),
		"阻断期间的新方向必须替换旧方向，不能形成多步积压。"
	)
	assert_true(input_assist.has_buffered_action(GameplayInputActions.MOVE_LEFT))

	animation.block_moves = false
	input_system.tick(0.016)
	await get_tree().process_frame
	assert_true(
		input_system.executed_directions == [Vector2i.LEFT],
		"动画结束后只能执行一次窗口内最新的确定性方向。"
	)
	input_system.tick(0.016)
	await get_tree().process_frame
	assert_true(
		input_system.executed_directions.size() == 1,
		"已消费的 GF 输入缓冲不得在后续帧重复执行。"
	)
	input_system.dispose()
	input_assist.dispose()


func test_fresh_same_direction_replaces_buffered_move_without_duplicate_execution() -> void:
	var input_mapping: GFInputMappingUtility = GFInputMappingUtility.new()
	input_mapping.enable_context(GAMEPLAY_INPUT_CONTEXT, 100)
	var input_assist: GFInputAssistUtility = GFInputAssistUtility.new()
	input_assist.init()
	var animation: ProbeBlockingAnimationUtility = ProbeBlockingAnimationUtility.new()
	var input_system: RecordingPlayerInputSystem = RecordingPlayerInputSystem.new()
	input_system._input_mapping = input_mapping
	input_system._input_assist = input_assist
	input_system._board_animation_utility = animation
	input_system._is_active = true
	input_system._is_playing = true

	input_mapping.handle_input_event(_make_key_event(KEY_D, KEY_D))
	input_system.tick(0.016)
	assert_true(input_assist.has_buffered_action(GameplayInputActions.MOVE_RIGHT))
	var key_release: InputEventKey = _make_key_event(KEY_D, KEY_D)
	key_release.pressed = false
	input_mapping.handle_input_event(key_release)
	animation.block_moves = false
	input_mapping.handle_input_event(_make_key_event(KEY_D, KEY_D))
	input_system.tick(0.016)
	assert_false(
		input_assist.has_buffered_action(GameplayInputActions.MOVE_RIGHT),
		"新输入被接纳时必须取代旧的同方向意图，诊断收据保留不能保留玩法缓冲。"
	)
	await get_tree().process_frame
	input_system.tick(0.016)
	await get_tree().process_frame
	assert_true(
		input_system.executed_directions == [Vector2i.RIGHT],
		"动画锁解除时的新同方向输入只应执行一次，旧缓冲不得在下一帧补执行。"
	)
	input_system.dispose()
	input_assist.dispose()


func test_blocked_move_intent_expires_and_lifecycle_boundaries_clear_it() -> void:
	var input_assist: GFInputAssistUtility = GFInputAssistUtility.new()
	input_assist.init()
	var input_system: RecordingPlayerInputSystem = RecordingPlayerInputSystem.new()
	input_system._input_assist = input_assist
	input_system._buffer_single_move_intent(GameplayInputActions.MOVE_UP)
	input_assist.tick(PlayerInputSystem._MOVE_INTENT_BUFFER_SECONDS + 0.01)
	assert_false(
		input_assist.has_buffered_action(GameplayInputActions.MOVE_UP),
		"移动意图必须在短窗口后自然失效。"
	)

	input_system._buffer_single_move_intent(GameplayInputActions.MOVE_DOWN)
	input_system._on_game_state_changed(&"paused")
	assert_false(input_assist.has_buffered_action(GameplayInputActions.MOVE_DOWN))
	input_system._buffer_single_move_intent(GameplayInputActions.MOVE_LEFT)
	input_system._on_scene_will_change()
	assert_false(input_assist.has_buffered_action(GameplayInputActions.MOVE_LEFT))
	input_system._buffer_single_move_intent(GameplayInputActions.MOVE_RIGHT)
	input_system._on_replay_continued_as_game()
	assert_false(
		input_assist.has_buffered_action(GameplayInputActions.MOVE_RIGHT),
		"会话边界必须清除上一局遗留的移动意图。"
	)
	input_system.dispose()
	input_assist.dispose()


func test_undo_and_redo_clear_blocked_move_intent_before_history_change() -> void:
	for history_key: Key in [KEY_Z, KEY_Y]:
		var input_mapping: GFInputMappingUtility = GFInputMappingUtility.new()
		input_mapping.enable_context(GAMEPLAY_INPUT_CONTEXT, 100)
		var input_assist: GFInputAssistUtility = GFInputAssistUtility.new()
		input_assist.init()
		var input_system: RecordingPlayerInputSystem = (
			RecordingPlayerInputSystem.new()
		)
		input_system._input_mapping = input_mapping
		input_system._input_assist = input_assist
		input_system._is_active = true
		input_system._is_playing = true
		input_system._buffer_single_move_intent(
			GameplayInputActions.MOVE_RIGHT
		)
		assert_true(
			input_assist.has_buffered_action(
				GameplayInputActions.MOVE_RIGHT
			)
		)

		input_mapping.handle_input_event(
			_make_key_event(history_key, history_key)
		)
		input_system.tick(0.016)

		assert_false(
			input_assist.has_buffered_action(
				GameplayInputActions.MOVE_RIGHT
			),
			"撤回或重做改变历史前必须丢弃动画期间缓存的方向。"
		)
		input_system.dispose()
		input_assist.dispose()


func test_input_profile_persists_valid_rebind_and_rejects_conflict() -> void:
	var settings: GameSettingsUtility = GameSettingsUtility.new()
	settings.persistence_enabled = false
	settings.auto_load_on_init = false
	settings.auto_save_on_change = false
	settings.register_project_defaults()
	settings.init()
	var input_mapping: GFInputMappingUtility = GFInputMappingUtility.new()
	var profile: GameInputProfileUtility = GameInputProfileUtility.new()
	profile._settings = settings
	profile._input_mapping = input_mapping
	profile._load_persisted_remap()

	var valid_report: Dictionary = profile.try_set_binding(
		&"gameplay",
		GameplayInputActions.MOVE_RIGHT,
		0,
		_make_key_event(KEY_X, KEY_X)
	)
	assert_true(GFVariantData.get_option_bool(valid_report, "ok"), "无冲突改键应提交。")
	var persisted: Dictionary = GFVariantData.to_dictionary(
		settings.get_value(GameInputProfileUtility.INPUT_REMAP_SETTING_KEY, {})
	)
	assert_false(
		GFVariantData.get_option_dictionary(persisted, "remapped_events").is_empty(),
		"GFInputRemapConfig 应通过 GFSettingsUtility 持久化。"
	)

	var conflict_report: Dictionary = profile.try_set_binding(
		&"gameplay",
		GameplayInputActions.MOVE_LEFT,
		0,
		_make_key_event(KEY_W, KEY_W)
	)
	assert_false(
		GFVariantData.get_option_bool(conflict_report, "ok"),
		"与默认向上操作冲突的 W 键不得静默覆盖。"
	)
	assert_gt(
		GFVariantData.get_option_int(conflict_report, "conflict_count"),
		0,
		"冲突结果应保留 GFInputConflictAnalyzer 的结构化报告。"
	)
	settings.dispose()


func test_mouse_binding_does_not_replace_keyboard_or_controller_slots() -> void:
	var settings: GameSettingsUtility = GameSettingsUtility.new()
	settings.persistence_enabled = false
	settings.auto_load_on_init = false
	settings.auto_save_on_change = false
	settings.register_project_defaults()
	settings.init()
	var profile: GameInputProfileUtility = GameInputProfileUtility.new()
	profile._settings = settings
	profile._input_mapping = GFInputMappingUtility.new()
	profile._load_persisted_remap()
	var keyboard: int = GFInputDetector.DeviceType.KEYBOARD
	var gamepad: int = GFInputDetector.DeviceType.JOYPAD
	var mouse: int = GFInputDetector.DeviceType.MOUSE
	var keys: Array[Dictionary] = profile.get_device_binding_items(keyboard)
	var buttons: Array[Dictionary] = profile.get_device_binding_items(gamepad)
	var slots: Array[Dictionary] = profile.get_device_binding_items(mouse)
	assert_gt(keys.size(), 0)
	assert_gt(buttons.size(), 0)
	assert_true(slots.size() == GameInputProfileUtility.GAMEPLAY_INPUT_CONTEXT.mappings.size())
	var slot: Dictionary = slots[0]
	var event: InputEventMouseButton = InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_XBUTTON1
	var action: StringName = GFVariantData.get_option_string_name(slot, "action_id")
	var index: int = GFVariantData.get_option_int(slot, "binding_index")
	var accepted: Dictionary = profile.try_set_binding(&"gameplay", action, index, event)
	assert_true(GFVariantData.get_option_bool(accepted, "ok"))
	profile._load_persisted_remap()
	assert_true(profile.get_device_binding_items(keyboard) == keys)
	assert_true(profile.get_device_binding_items(gamepad) == buttons)
	assert_true(profile.get_device_binding_items(mouse)[0].has("event_text"))
	var conflict: Dictionary = profile.try_set_binding(
		&"gameplay",
		GFVariantData.get_option_string_name(slots[1], "action_id"),
		GFVariantData.get_option_int(slots[1], "binding_index"),
		event
	)
	assert_false(GFVariantData.get_option_bool(conflict, "ok", true))
	profile.reset_binding(&"gameplay", action, index)
	assert_true(profile.get_device_binding_items(mouse) == slots)
	settings.dispose()


func test_mouse_capture_preserves_device_selector_and_records_only_target_clicks() -> void:
	var settings: GameSettingsUtility = GameSettingsUtility.new()
	settings.persistence_enabled = false
	settings.auto_load_on_init = false
	settings.auto_save_on_change = false
	settings.register_project_defaults()
	settings.init()
	var profile: GameInputProfileUtility = GameInputProfileUtility.new()
	profile._settings = settings
	profile._input_mapping = GFInputMappingUtility.new()
	profile._load_persisted_remap()
	var menu: SettingsMenu = _SETTINGS_SCENE.instantiate() as SettingsMenu
	autofree(menu)
	var viewport: SubViewport = SubViewport.new()
	viewport.size = Vector2i(640, 480)
	viewport.gui_embed_subwindows = true
	add_child_autofree(viewport)
	var selector: OptionButton = OptionButton.new()
	selector.position = Vector2(120, 80)
	selector.size = Vector2(180, 50)
	selector.add_item("Mouse", GFInputDetector.DeviceType.MOUSE)
	selector.add_item("Keyboard", GFInputDetector.DeviceType.KEYBOARD)
	viewport.add_child(selector)
	var target: Button = Button.new()
	target.position = Vector2(120, 240)
	target.size = Vector2(180, 50)
	viewport.add_child(target)
	menu._input_device = selector
	menu._input_profile = profile
	menu._setup_input_detector()
	menu.remove_child(menu._input_detector)
	viewport.add_child(menu._input_detector)
	menu._input_detector.countdown_seconds = 0.0
	await get_tree().process_frame
	var slots: Array[Dictionary] = profile.get_device_binding_items(GFInputDetector.DeviceType.MOUSE)
	menu._on_binding_button_pressed(slots[0], target)
	await get_tree().process_frame
	assert_true(menu._input_detector.is_accepting_input())
	_click_binding_control(selector)
	assert_true(menu._pending_binding.is_empty())
	assert_true(profile.get_device_binding_items(GFInputDetector.DeviceType.MOUSE) == slots)
	assert_true(selector.get_popup().visible, "设备选择器应收到鼠标点击。")
	selector.get_popup().hide()
	menu._on_binding_button_pressed(slots[0], target)
	await get_tree().process_frame
	_click_binding_control(target)
	var updated: Array[Dictionary] = profile.get_device_binding_items(GFInputDetector.DeviceType.MOUSE)
	assert_true(updated[0].has("event_text"), "目标区域内的左键应该被接纳。")
	settings.dispose()


func test_settings_switch_and_focus_loss_cancel_device_capture() -> void:
	var menu: SettingsMenu = _SETTINGS_SCENE.instantiate() as SettingsMenu
	autofree(menu)
	menu._input_device = menu.get_node("%InputDevice") as OptionButton
	menu._input_device.add_item("Mouse", GFInputDetector.DeviceType.MOUSE)
	menu._input_device.add_item("Keyboard", GFInputDetector.DeviceType.KEYBOARD)
	menu._setup_input_detector()
	menu._on_binding_button_pressed({"action_id": "move_left"})
	assert_true(menu._input_detector.is_detecting())
	assert_true(menu._input_detector._matches_device_filter(InputEventMouseButton.new()))
	assert_false(menu._input_detector._matches_device_filter(InputEventKey.new()))
	menu._input_device.select(1)
	menu._on_input_device_selected(1)
	assert_false(menu._input_detector.is_detecting())
	menu._on_binding_button_pressed({"action_id": "move_right"})
	assert_true(menu._input_detector._matches_device_filter(InputEventKey.new()))
	assert_false(menu._input_detector._matches_device_filter(InputEventMouseButton.new()))
	menu._notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	assert_false(menu._input_detector.is_detecting())
	assert_true(menu._pending_binding.is_empty())


func test_input_timing_mode_defaults_to_realtime_and_is_persistent() -> void:
	var settings: GameSettingsUtility = GameSettingsUtility.new()
	settings.persistence_enabled = false
	settings.auto_load_on_init = false
	settings.auto_save_on_change = false
	settings.register_project_defaults()
	settings.init()
	var profile: GameInputProfileUtility = GameInputProfileUtility.new()
	profile._settings = settings

	assert_true(
		profile.get_input_timing_mode()
		== GameInputProfileUtility.InputTimingMode.REALTIME_RETARGET,
		"默认体验应立即响应新方向，不积压视觉动作。"
	)
	profile.set_input_timing_mode(
		GameInputProfileUtility.InputTimingMode.BLOCK_WHILE_ANIMATING
	)
	assert_true(
		GFVariantData.to_int(
			settings.get_value(GameInputProfileUtility.INPUT_TIMING_SETTING_KEY)
		) == GameInputProfileUtility.InputTimingMode.BLOCK_WHILE_ANIMATING
	)
	settings.dispose()


func test_board_animation_utility_applies_all_three_input_timing_policies() -> void:
	var settings: GameSettingsUtility = GameSettingsUtility.new()
	settings.persistence_enabled = false
	settings.auto_load_on_init = false
	settings.auto_save_on_change = false
	settings.register_project_defaults()
	settings.init()
	var profile: GameInputProfileUtility = GameInputProfileUtility.new()
	profile._settings = settings
	var queue: GFActionQueueSystem = GFActionQueueSystem.new()
	queue.init()
	var animation_utility: GameBoardAnimationUtility = GameBoardAnimationUtility.new()
	animation_utility._input_profile = profile
	animation_utility._board_queue = queue

	profile.set_input_timing_mode(GameInputProfileUtility.InputTimingMode.BUFFERED)
	queue.is_processing = true
	assert_true(animation_utility.prepare_for_move(), "缓冲模式应接受新操作并排入视觉队列。")

	profile.set_input_timing_mode(
		GameInputProfileUtility.InputTimingMode.BLOCK_WHILE_ANIMATING
	)
	queue.is_processing = true
	assert_false(
		animation_utility.prepare_for_move(),
		"阻断模式应拒绝立即执行，由 PlayerInputSystem 进入短时单意图缓冲。"
	)

	profile.set_input_timing_mode(GameInputProfileUtility.InputTimingMode.REALTIME_RETARGET)
	queue.is_processing = true
	assert_true(animation_utility.prepare_for_move(), "实时模式应接受新操作。")
	assert_false(queue.is_processing, "实时模式应立即取消旧视觉动作，避免输入积压。")

	queue.dispose()
	settings.dispose()


func test_realtime_retarget_avoids_full_board_rebuild_under_rapid_input() -> void:
	var settings: GameSettingsUtility = GameSettingsUtility.new()
	settings.persistence_enabled = false
	settings.auto_load_on_init = false
	settings.auto_save_on_change = false
	settings.register_project_defaults()
	settings.init()
	var profile: GameInputProfileUtility = GameInputProfileUtility.new()
	profile._settings = settings
	profile.set_input_timing_mode(GameInputProfileUtility.InputTimingMode.REALTIME_RETARGET)
	var queue: GFActionQueueSystem = GFActionQueueSystem.new()
	queue.init()
	var board: GameBoardController = GameBoardController.new()
	var animation_utility: GameBoardAnimationUtility = GameBoardAnimationUtility.new()
	animation_utility._input_profile = profile
	animation_utility._board_queue = queue
	animation_utility._board = board

	for _index: int in range(120):
		queue.is_processing = true
		assert_true(animation_utility.prepare_for_move())

	assert_true(
		not queue.is_processing,
		"每次重定向后都必须结束旧 GF 命名队列动作，不得留下积压状态。"
	)

	board.free()
	queue.dispose()
	settings.dispose()


func test_hud_coalesces_rapid_score_changes_into_one_feedback_wait() -> void:
	var hud: Hud = Hud.new()
	var scheduled_wait_count: int = 0

	for score: int in range(1, 121):
		if hud._queue_score_change_feedback(score - 1, score):
			scheduled_wait_count += 1
	var score_values: PackedInt32Array = hud._take_pending_score_change_feedback()

	assert_true(
		scheduled_wait_count == 1,
		"快速连续加分应共享一个 GF 异步等待，不得为每次变化堆积反馈协程。"
	)
	assert_true(
		score_values == PackedInt32Array([0, 120]),
		"合并后的分数反馈应保留窗口起点并落到最新模型值。"
	)
	assert_true(
		hud._take_pending_score_change_feedback().is_empty(),
		"消费合并结果后不得残留下一帧会重复播放的分数反馈。"
	)
	hud.free()


func test_board_animation_utility_reacquires_queue_after_level_cleanup() -> void:
	var queue_root: GFActionQueueSystem = GFActionQueueSystem.new()
	queue_root.init()
	var board: GameBoardController = GameBoardController.new()
	autofree(board)
	var animation_utility: GameBoardAnimationUtility = GameBoardAnimationUtility.new()
	animation_utility._action_queue_system = queue_root
	assert_true(animation_utility.bind_board(board))
	var stale_queue: GFActionQueueSystem = animation_utility._board_queue

	queue_root.clear_all_named_queues()
	assert_true(
		animation_utility.enqueue(GFVisualAction.new()),
		"关卡清理后第一次棋盘动画必须自动取得新的 GF 命名队列。"
	)
	assert_not_same(animation_utility._board_queue, stale_queue)
	assert_true(
		GFVariantData.get_option_bool(
			animation_utility._board_queue.get_debug_snapshot(),
			"linked_node_alive"
		),
		"重建后的命名队列必须继续绑定棋盘生命周期。"
	)

	animation_utility.unbind_board(board)
	queue_root.dispose()


func test_settings_scene_exposes_timing_and_binding_controls() -> void:
	var scene_root: Node = _SETTINGS_SCENE.instantiate()
	assert_not_null(scene_root.get_node_or_null("%GeneralSection"))
	assert_not_null(scene_root.get_node_or_null("%AudioSection"))
	assert_not_null(scene_root.get_node_or_null("%ControlsSection"))
	assert_not_null(scene_root.get_node_or_null("%InputTimingOptionButton"))
	assert_not_null(scene_root.get_node_or_null("%InputBindingsContainer"))
	assert_not_null(scene_root.get_node_or_null("%InputDevice"))
	assert_not_null(scene_root.get_node_or_null("%ResetBindingsButton"))
	assert_not_null(scene_root.get_node_or_null("%BackButton"))
	assert_null(scene_root.get_node_or_null("%VisualThemeOptionButton"))
	assert_null(scene_root.get_node_or_null("%SoundThemeOptionButton"))
	assert_null(scene_root.find_child("VisualThemeContainer", true, false))
	assert_null(scene_root.find_child("SoundThemeContainer", true, false))
	var bgm_volume_row: Node = scene_root.find_child(
		"BgmVolumeContainer",
		true,
		false
	)
	var bgm_volume_visible: bool = false
	if bgm_volume_row is Control:
		var bgm_volume_control: Control = bgm_volume_row
		bgm_volume_visible = bgm_volume_control.visible
	assert_true(
		bgm_volume_visible,
		"生产路径已提供本地内容包 BGM 消费者，音乐音量控件必须可用。"
	)
	var settings_source: String = FileAccess.get_file_as_string(_SETTINGS_SCRIPT_PATH)
	assert_true(
		settings_source.contains("asset.texture.icon.undo_2"),
		"单项键位重置应使用可审计素材图标。"
	)
	assert_false(settings_source.contains("↺"), "键位重置不应依赖缺字风险较高的 Unicode 符号。")
	assert_true(
		settings_source.contains(
			"_input_profile.bindings_changed.con" + "nect(\n"
			+ "\t\t\t_mark_input_binding_rows_dirty"
		),
		"键位变化应先标脏，由设置页合并到一次延迟重建。"
	)
	assert_true(
		settings_source.count("\t_rebuild_input_binding_rows()\n") == 1,
		"设置页只能从延迟刷新边界重建键位列表，初始 GENERAL 页不得重复物化隐藏控件。"
	)
	assert_true(
		settings_source.contains(
			"SettingsSection.CONTROLS:\n"
			+ "\t\t\t_queue_input_binding_rows_rebuild()"
		),
		"键位列表应在首次切换到操作页时按需物化。"
	)
	for popup_script_path: String in [
		_PAUSE_MENU_SCRIPT_PATH,
		_GAME_OVER_MENU_SCRIPT_PATH,
	]:
		var popup_source: String = FileAccess.get_file_as_string(
			popup_script_path
		)
		assert_true(
			popup_source.contains(
				"_configure_settings_panel,\n"
				+ "\t\tGameUiRouterPort.PRELOAD_NONE"
			),
			"已由父路由相邻预载的设置弹层不应再次递归预载相邻页面：%s"
			% popup_script_path
		)
	scene_root.free()


func test_settings_sections_share_one_non_empty_toggle_group() -> void:
	var scene_root: Node = _SETTINGS_SCENE.instantiate()
	var general_button: Button = scene_root.get_node_or_null(
		"%GeneralTabButton"
	) as Button
	var audio_button: Button = scene_root.get_node_or_null(
		"%AudioTabButton"
	) as Button
	var controls_button: Button = scene_root.get_node_or_null(
		"%ControlsTabButton"
	) as Button
	assert_not_null(general_button)
	assert_not_null(audio_button)
	assert_not_null(controls_button)
	if general_button == null or audio_button == null or controls_button == null:
		scene_root.free()
		return

	var section_group: ButtonGroup = general_button.button_group
	assert_not_null(section_group, "设置分区必须由共享 ButtonGroup 持有唯一选中态。")
	if section_group != null:
		assert_same(audio_button.button_group, section_group)
		assert_same(controls_button.button_group, section_group)
		assert_false(section_group.allow_unpress, "设置分区不得取消全部选中态。")
		var second_scene_root: Node = _SETTINGS_SCENE.instantiate()
		var second_general_button: Button = second_scene_root.get_node_or_null(
			"%GeneralTabButton"
		) as Button
		assert_not_null(second_general_button)
		if second_general_button != null:
			assert_not_same(
				second_general_button.button_group,
				section_group,
				"不同设置弹层实例不得共享可变 ButtonGroup 状态。"
			)
		second_scene_root.free()
	assert_true(general_button.toggle_mode and general_button.button_pressed)

	watch_signals(general_button)
	watch_signals(audio_button)
	audio_button.button_pressed = true
	assert_false(general_button.button_pressed)
	assert_true(audio_button.button_pressed)
	assert_signal_emitted(general_button, "toggled")
	assert_signal_emitted(audio_button, "toggled")

	var settings_source: String = FileAccess.get_file_as_string(_SETTINGS_SCRIPT_PATH)
	assert_true(
		settings_source.count(".toggled.connect") >= 3,
		"设置内容与选中 presenter 必须消费真实 toggled 终态。"
	)
	assert_false(
		settings_source.contains(
			"_general_tab_button.set_pressed_no_signal(section"
		),
		"设置分区不得静默改写选中态并绕过动效 presenter。"
	)
	scene_root.free()


func test_settings_scene_ignores_translation_refresh_before_ready() -> void:
	var scene_root: Node = _SETTINGS_SCENE.instantiate()

	scene_root.notification(Node.NOTIFICATION_TRANSLATION_CHANGED)

	assert_false(scene_root.is_node_ready(), "翻译通知不应要求设置页已进入场景树。")
	scene_root.free()


func test_settings_layout_switches_to_single_column_on_narrow_viewports() -> void:
	assert_false(SettingsMenu.is_compact_layout(Vector2(1280.0, 720.0)))
	assert_true(SettingsMenu.is_compact_layout(Vector2(720.0, 1280.0)))
	assert_true(SettingsMenu.is_compact_layout(Vector2(390.0, 844.0)))


# --- 私有/辅助方法 ---

func _click_binding_control(control: Control) -> void:
	for pressed: bool in [true, false]:
		var event: InputEventMouseButton = InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.position = control.get_global_rect().get_center()
		control.get_viewport().push_input(event, true)


func _make_key_event(keycode: Key, physical_keycode: Key = KEY_NONE) -> InputEventKey:
	var event: InputEventKey = InputEventKey.new()
	event.pressed = true
	event.keycode = keycode
	event.physical_keycode = physical_keycode
	return event


func _make_joy_button_event(button_index: JoyButton) -> InputEventJoypadButton:
	var event: InputEventJoypadButton = InputEventJoypadButton.new()
	event.button_index = button_index
	event.pressed = true
	event.pressure = 1.0
	return event


# --- 内部类 ---

class ProbeBlockingAnimationUtility:
	extends GameBoardAnimationUtility

	var block_moves: bool = true

	func prepare_for_move() -> bool:
		return not block_moves


class RecordingPlayerInputSystem:
	extends PlayerInputSystem

	var executed_directions: Array[Vector2i] = []

	func _execute_move_command(
		direction: Vector2i,
		_trace_attempt_id: int = 0
	) -> void:
		executed_directions.append(direction)


class RecordingPerformanceTraceUtility:
	extends GamePerformanceTraceUtility

	var acknowledged_actions: Array[StringName] = []
	var discard_reasons: Array[StringName] = []

	## @param action_id: 测试桩记录的 GF 抽象移动动作。
	func acknowledge_move_input_mapped(action_id: StringName) -> int:
		acknowledged_actions.append(action_id)
		return acknowledged_actions.size()

	## @param reason: 测试桩记录的输入收据丢弃原因。
	## @param _preserved_action_id: 测试桩忽略但保留签名兼容的动作。
	func discard_pending_move_inputs(
		reason: StringName,
		_preserved_action_id: StringName = &""
	) -> void:
		discard_reasons.append(reason)
