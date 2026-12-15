## PlayerInputSystem: 负责处理标准模式下的玩家输入，并将抽象动作转换为游戏命令。
class_name PlayerInputSystem
extends GFSystem


# --- 常量 ---

const GAMEPLAY_INPUT_CONTEXT: GFInputContext = preload("res://features/game_session/resources/input/gameplay_input_context.tres")
const _MOVE_FAIL_MESSAGE_FALLBACK: String = "这个方向无法移动。"
const _MOVE_FAIL_MESSAGE_DURATION: float = 1.6
const _MOVE_INTENT_BUFFER_SECONDS: float = 0.18
const _MOVE_ACTIONS: Array[StringName] = [
	GameplayInputActions.MOVE_UP,
	GameplayInputActions.MOVE_DOWN,
	GameplayInputActions.MOVE_LEFT,
	GameplayInputActions.MOVE_RIGHT,
]


# --- 私有变量 ---

var _input_mapping: GFInputMappingUtility
var _input_assist: GFInputAssistUtility
var _signal_utility: GFSignalUtility
var _notifications: GFNotificationUtility
var _pause_utility: GamePauseUtility
var _board_animation_utility: GameBoardAnimationUtility
var _performance_trace_utility: GamePerformanceTraceUtility
var _is_playing: bool = false
var _is_active: bool = false


# --- Godot 生命周期方法 ---

func get_required_utilities() -> Array[Script]:
	return [
		GamePauseUtility,
		GameBoardAnimationUtility,
		GamePerformanceTraceUtility,
		GFCommandHistoryUtility,
		GFInputAssistUtility,
		GFInputMappingUtility,
		GFNotificationUtility,
		GFSignalUtility,
	]


func init() -> void:
	# 暂停期间仍需消费“恢复”输入，其余玩法动作由本 System 显式门控。
	ignore_pause = true
	ignore_time_scale = true


func ready() -> void:
	_input_mapping = _get_input_mapping_utility()
	_input_assist = _get_input_assist_utility()
	_signal_utility = _get_signal_utility()
	_notifications = _get_notification_utility()
	_pause_utility = _get_pause_utility()
	_board_animation_utility = _get_board_animation_utility()
	_performance_trace_utility = _get_performance_trace_utility()
	if is_instance_valid(_input_mapping):
		_input_mapping.enable_context(GAMEPLAY_INPUT_CONTEXT, 100)
		if is_instance_valid(_signal_utility):
			var _input_started_connection: GFSignalConnection = _signal_utility.connect_signal(
				_input_mapping.action_started,
				Callable(self, &"_on_input_action_started"),
				self
			)
	else:
		push_error("[PlayerInputSystem] 缺少 GFInputMappingUtility，玩法输入不可用。")
	if not is_instance_valid(_signal_utility):
		push_error("[PlayerInputSystem] 缺少 GFSignalUtility，输入延迟收据不可用。")
	if not is_instance_valid(_input_assist):
		push_error("[PlayerInputSystem] 缺少 GFInputAssistUtility，移动意图缓冲不可用。")
	if not is_instance_valid(_notifications):
		push_error("[PlayerInputSystem] 缺少 GFNotificationUtility，玩法反馈不可用。")
	if not is_instance_valid(_pause_utility):
		push_error("[PlayerInputSystem] 缺少 GamePauseUtility，暂停输入门控不可用。")
	if not is_instance_valid(_board_animation_utility):
		push_error("[PlayerInputSystem] 缺少 GameBoardAnimationUtility，动画输入策略不可用。")

	register_event(GameReadyData, GFEventListener.from_method(self, &"_on_game_ready", 1))
	register_simple_event(EventNames.GAME_STATE_CHANGED, GFEventListener.from_method(self, &"_on_game_state_changed", 1))
	register_simple_event(EventNames.SCENE_WILL_CHANGE, GFEventListener.from_method(self, &"_on_scene_will_change", 1))
	register_simple_event(EventNames.REPLAY_CONTINUED_AS_GAME, GFEventListener.from_method(self, &"_on_replay_continued_as_game", 1))


func dispose() -> void:
	_clear_move_intent_buffer()
	if is_instance_valid(_signal_utility):
		_signal_utility.disconnect_owner(self)
	if is_instance_valid(_input_mapping):
		_input_mapping.disable_context(GAMEPLAY_INPUT_CONTEXT)
	_input_mapping = null
	_input_assist = null
	_signal_utility = null
	_notifications = null
	_pause_utility = null
	_board_animation_utility = null
	_performance_trace_utility = null


## 轮询玩法输入上下文并派发对应游戏命令。
## @param _delta: 当前帧间隔；该系统使用输入缓冲，不直接依赖该值。
func tick(_delta: float) -> void:
	if not _is_active or not is_instance_valid(_input_mapping):
		return

	if _consume_action(GameplayInputActions.PAUSE):
		_clear_move_intent_buffer()
		send_simple_event(EventNames.UI_PAUSE_REQUESTED)
		return

	if is_instance_valid(_pause_utility) and _pause_utility.is_paused():
		_input_mapping.clear_input_state()
		_clear_move_intent_buffer()
		return

	if not _is_playing:
		_clear_move_intent_buffer()
		return

	if _consume_action(GameplayInputActions.UNDO):
		_clear_move_intent_buffer()
		send_simple_event(EventNames.UNDO_REQUESTED)
		return

	if _consume_action(GameplayInputActions.REDO):
		_clear_move_intent_buffer()
		send_simple_event(EventNames.REDO_REQUESTED)
		return

	if _consume_action(GameplayInputActions.SAVE_BOOKMARK):
		send_simple_event(EventNames.SAVE_BOOKMARK_REQUESTED)
		return

	if _consume_action(GameplayInputActions.REQUEST_HINT):
		send_simple_event(EventNames.HINT_REQUESTED)
		return

	var fresh_move_action: StringName = _consume_fresh_move_action()
	if fresh_move_action != &"":
		_process_move_action(fresh_move_action, false)
		return

	var buffered_move_action: StringName = _peek_buffered_move_action()
	if buffered_move_action != &"":
		_process_move_action(buffered_move_action, true)
		return
	# GFInputAssist 已没有可消费的意图，说明对应 180 ms 窗口已经失效；
	# 同步收掉诊断收据，不能留给后来同方向输入误认领。
	if is_instance_valid(_performance_trace_utility):
		_performance_trace_utility.discard_pending_move_inputs(
			&"move_intent_not_consumable"
		)


# --- 私有/辅助方法 ---

func _execute_move_command(
	direction: Vector2i,
	trace_attempt_id: int = 0
) -> void:
	var history: GFCommandHistoryUtility = _get_command_history_utility()
	if not is_instance_valid(history):
		_complete_move_trace(trace_attempt_id, false)
		return

	var result: Variant = await history.execute_command(MoveCommand.new(direction))
	var merge_count: int = 0
	if result is TurnResult:
		var turn: TurnResult = result
		merge_count = turn.merges.size()
	_complete_move_trace(trace_attempt_id, result is TurnResult, merge_count)
	if result == null:
		_show_invalid_move_feedback()
		return

	send_simple_event(EventNames.HUD_UPDATE_REQUESTED)


func _consume_action(action_id: StringName) -> bool:
	if not is_instance_valid(_input_mapping):
		return false

	return _input_mapping.consume_action(action_id)


func _consume_fresh_move_action() -> StringName:
	for action_id: StringName in _MOVE_ACTIONS:
		if _consume_action(action_id):
			return action_id
	return &""


func _peek_buffered_move_action() -> StringName:
	if not is_instance_valid(_input_assist):
		return &""
	for action_id: StringName in _MOVE_ACTIONS:
		if _input_assist.has_buffered_action(action_id):
			return action_id
	return &""


func _process_move_action(action_id: StringName, from_buffer: bool) -> void:
	var direction: Vector2i = _get_move_direction(action_id)
	if direction == Vector2i.ZERO:
		if from_buffer and is_instance_valid(_input_assist):
			_input_assist.clear_buffered_action(action_id)
		return

	if (
		is_instance_valid(_board_animation_utility)
		and not _board_animation_utility.prepare_for_move()
	):
		if not from_buffer:
			_buffer_single_move_intent(action_id)
		return

	if from_buffer:
		if (
			not is_instance_valid(_input_assist)
			or not _input_assist.consume_buffered_action(action_id)
		):
			return
	else:
		# 新输入一旦被接受就取代任何尚未执行的旧意图。
		_clear_move_intent_buffer(action_id)

	var trace_attempt_id: int = 0
	if is_instance_valid(_performance_trace_utility):
		trace_attempt_id = _performance_trace_utility.begin_move(
			direction,
			action_id
		)
	call_deferred(&"_execute_move_command", direction, trace_attempt_id)


func _buffer_single_move_intent(action_id: StringName) -> void:
	if not is_instance_valid(_input_assist):
		return
	_clear_move_intent_buffer(action_id)
	_input_assist.buffer_action(action_id, _MOVE_INTENT_BUFFER_SECONDS)


func _clear_move_intent_buffer(
	preserved_action_id: StringName = &""
) -> void:
	if is_instance_valid(_input_assist):
		for action_id: StringName in _MOVE_ACTIONS:
			_input_assist.clear_buffered_action(action_id)
	if is_instance_valid(_performance_trace_utility):
		_performance_trace_utility.discard_pending_move_inputs(
			&"player_input_buffer_cleared",
			preserved_action_id
		)


func _get_move_direction(action_id: StringName) -> Vector2i:
	match action_id:
		GameplayInputActions.MOVE_UP:
			return Vector2i.UP
		GameplayInputActions.MOVE_DOWN:
			return Vector2i.DOWN
		GameplayInputActions.MOVE_LEFT:
			return Vector2i.LEFT
		GameplayInputActions.MOVE_RIGHT:
			return Vector2i.RIGHT
		_:
			return Vector2i.ZERO


func _show_invalid_move_feedback() -> void:
	if not is_instance_valid(_notifications):
		push_error("[PlayerInputSystem] GFNotificationUtility 未注册，无法显示无效移动反馈。")
		return
	var _notification_id: int = _notifications.push_notification(
		_translate_with_fallback("MOVE_FAIL_MSG", _MOVE_FAIL_MESSAGE_FALLBACK),
		"",
		GFNotificationUtility.Level.WARNING,
		{
			"duration_seconds": _MOVE_FAIL_MESSAGE_DURATION,
			"key": "gameplay.invalid_move",
			"priority": GFNotificationUtility.Priority.LOW,
			"metadata": {"surface": "gameplay_hud"},
		}
	)


func _translate_with_fallback(key: String, fallback: String) -> String:
	var text: String = tr(key)
	if text == key:
		return fallback
	return text


func _get_input_mapping_utility() -> GFInputMappingUtility:
	var utility_value: Object = get_utility(GFInputMappingUtility)
	if utility_value is GFInputMappingUtility:
		var input_mapping: GFInputMappingUtility = utility_value
		return input_mapping
	return null


func _get_input_assist_utility() -> GFInputAssistUtility:
	var utility_value: Object = get_utility(GFInputAssistUtility)
	if utility_value is GFInputAssistUtility:
		var input_assist: GFInputAssistUtility = utility_value
		return input_assist
	return null


func _get_signal_utility() -> GFSignalUtility:
	var utility_value: Object = get_utility(GFSignalUtility)
	if utility_value is GFSignalUtility:
		var signal_utility: GFSignalUtility = utility_value
		return signal_utility
	return null


func _get_command_history_utility() -> GFCommandHistoryUtility:
	var utility_value: Object = get_utility(GFCommandHistoryUtility)
	if utility_value is GFCommandHistoryUtility:
		var command_history: GFCommandHistoryUtility = utility_value
		return command_history
	return null


func _get_notification_utility() -> GFNotificationUtility:
	var utility_value: Object = get_utility(GFNotificationUtility)
	if utility_value is GFNotificationUtility:
		var notification_utility: GFNotificationUtility = utility_value
		return notification_utility
	return null


func _get_pause_utility() -> GamePauseUtility:
	var utility_value: Object = get_utility(GamePauseUtility)
	if utility_value is GamePauseUtility:
		var pause_utility: GamePauseUtility = utility_value
		return pause_utility
	return null


func _get_board_animation_utility() -> GameBoardAnimationUtility:
	var utility_value: Object = get_utility(GameBoardAnimationUtility)
	if utility_value is GameBoardAnimationUtility:
		var animation_utility: GameBoardAnimationUtility = utility_value
		return animation_utility
	return null


func _get_performance_trace_utility() -> GamePerformanceTraceUtility:
	var utility_value: Object = get_utility(GamePerformanceTraceUtility)
	if utility_value is GamePerformanceTraceUtility:
		var performance_trace: GamePerformanceTraceUtility = utility_value
		return performance_trace
	return null


func _complete_move_trace(attempt_id: int, effective: bool, merge_count: int = 0) -> void:
	if is_instance_valid(_performance_trace_utility):
		_performance_trace_utility.complete_move(attempt_id, effective, merge_count)


func _on_input_action_started(
	action_id: StringName,
	_value: Variant
) -> void:
	if action_id not in _MOVE_ACTIONS or not is_instance_valid(_performance_trace_utility):
		return
	if (
		not _is_active
		or not _is_playing
		or (
			is_instance_valid(_pause_utility)
			and _pause_utility.is_paused()
		)
	):
		_performance_trace_utility.discard_pending_move_inputs(
			&"player_input_not_admitted"
		)
		return
	var _receipt_id: int = (
		_performance_trace_utility.acknowledge_move_input_mapped(action_id)
	)


# --- 信号处理函数 ---

func _on_game_ready(data: GameReadyData) -> void:
	_clear_move_intent_buffer()
	_is_active = not data.is_replay_mode


func _on_game_state_changed(state: StringName) -> void:
	_is_playing = state == EventNames.STATE_PLAYING
	if not _is_playing:
		_clear_move_intent_buffer()


func _on_scene_will_change(_payload: Variant = null) -> void:
	_is_active = false
	_is_playing = false
	_clear_move_intent_buffer()
	if is_instance_valid(_input_mapping):
		_input_mapping.clear_input_state()


func _on_replay_continued_as_game(_payload: Variant = null) -> void:
	_clear_move_intent_buffer()
	_is_active = true
	_is_playing = true
	if is_instance_valid(_input_mapping):
		_input_mapping.clear_input_state()
