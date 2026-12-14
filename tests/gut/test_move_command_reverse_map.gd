## 验证移动命令记录撤回动画所需的反向位置映射。
extends GutTest


# --- 常量 ---

const _CLASSIC_DEFINITION_PATH: String = "res://features/gameplay/resources/tiles/definitions/classic_numeric_tile.tres"


# --- 测试用例 ---

func test_turn_result_builds_reverse_targets_from_typed_transitions() -> void:
	var result: TurnResult = TurnResult.new()
	var moved_tile: TileState = TileState.new(2, &"tile.classic.numeric")
	result.movements.append(
		TileMovementResult.new(moved_tile, Vector2i(2, 0), Vector2i(0, 0))
	)
	var consumed: TileState = TileState.new(2, &"tile.classic.numeric")
	var survivor: TileState = TileState.new(4, &"tile.classic.numeric")
	var interaction: TileInteractionResult = TileInteractionResult.new()
	interaction.consumed = consumed
	interaction.survivor = survivor
	interaction.interaction_rule_id = &"classic_merge"
	var merge: TileMergeResult = TileMergeResult.new()
	merge.interaction = interaction
	merge.consumed_from_cell = Vector2i(3, 1)
	merge.survivor_from_cell = Vector2i(2, 1)
	merge.to_cell = Vector2i(0, 1)
	result.add_merge(merge)

	var reverse_map: Dictionary = result.get_reverse_target_map()

	assert_true(_get_vector2i(reverse_map, "2,0") == Vector2i(0, 0), "普通移动应记录旧位置到移动后位置。")
	assert_true(_get_vector2i(reverse_map, "3,1") == Vector2i(0, 1), "合并中被消耗的方块应记录到合并后位置。")
	assert_true(_get_vector2i(reverse_map, "2,1") == Vector2i(0, 1), "合并中保留的方块应记录到合并后位置。")


func test_deserialize_preserves_reverse_targets() -> void:
	var command_data: Dictionary = {
		&"schema_version": MoveCommand.SERIALIZATION_SCHEMA_VERSION,
		&"direction_x": -1,
		&"direction_y": 0,
		&"snapshot": _make_empty_game_state(),
		&"reverse_map": {
			"1,2": Vector2i(0, 2),
		},
		&"is_baseline": false,
	}

	var command: MoveCommand = MoveCommand.deserialize(command_data)
	var command_state: Dictionary = command.serialize()
	var reverse_map: Dictionary = GFVariantData.to_dictionary(command_state.get(&"reverse_map"))

	assert_true(
		GFVariantData.get_option_int(command_state, &"schema_version") == MoveCommand.SERIALIZATION_SCHEMA_VERSION,
		"移动命令应明确记录当前序列化 schema。"
	)
	assert_true(command.get_direction() == Vector2i.LEFT, "反序列化应恢复移动方向。")
	assert_true(_get_vector2i(reverse_map, "1,2") == Vector2i(0, 2), "反序列化应保留撤回动画映射。")


func test_serialized_command_rejects_nonfinite_tile_capability_state() -> void:
	var state: Dictionary = _make_empty_game_state()
	var board_value: Variant = state.get(&"board_snapshot")
	assert_true(board_value is Dictionary)
	if not board_value is Dictionary:
		return
	var board: Dictionary = board_value
	board[&"tiles"] = [{
		&"schema_version": TileState.SERIALIZATION_SCHEMA_VERSION,
		&"tile_id": GFUuid.generate_v7(2048000),
		&"definition_id": &"tile.classic.numeric",
		&"value": 2,
		&"capability_recipe_ids": [&"tile.recipe.classic_merge"],
		&"capability_state": {
			&"tile.recipe.classic_merge": {&"weight": NAN},
		},
		&"pos": Vector2i.ZERO,
	}]
	state[&"highest_tile"] = 2
	var command_data: Dictionary = {
		&"schema_version": MoveCommand.SERIALIZATION_SCHEMA_VERSION,
		&"direction_x": 1,
		&"direction_y": 0,
		&"snapshot": state,
		&"reverse_map": {},
		&"is_baseline": false,
	}

	assert_false(
		MoveCommand.is_serialized_data_valid(command_data),
		"MoveCommand 快照不得接纳 capability_state 中的 NaN。"
	)
	var tiles: Array = GFVariantData.get_option_array(board, &"tiles")
	var tile: Dictionary = GFVariantData.as_dictionary(tiles[0])
	var report: Dictionary = GFDeterministicVariantSerializer.measure_canonical(
		tile[&"capability_state"],
		{"allow_floats": true}
	)
	assert_false(GFVariantData.get_option_bool(report, "ok", true))
	assert_true(GFVariantData.get_option_string(report, "error_kind") == "nonfinite_float")


func test_serialized_command_rejects_reverse_map_over_board_limit() -> void:
	var oversized_reverse_map: Dictionary = {}
	for index: int in range(
		MoveCommand.SERIALIZED_REVERSE_MAP_ENTRY_LIMIT + 1
	):
		oversized_reverse_map["%d,0" % index] = Vector2i(index, 0)
	var command_data: Dictionary = {
		&"schema_version": MoveCommand.SERIALIZATION_SCHEMA_VERSION,
		&"direction_x": 1,
		&"direction_y": 0,
		&"snapshot": _make_empty_game_state(),
		&"reverse_map": oversized_reverse_map,
		&"is_baseline": false,
	}

	assert_false(
		MoveCommand.is_serialized_data_valid(command_data),
		"reverse_map 超过 256 格时必须在遍历前拒绝，避免恶意 O(N²) 校验。"
	)


func test_records_reverse_targets_while_command_runs_inside_simple_event() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var grid_model: GridModel = GridModel.new()
	var command_history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	var composition: TileCompositionUtility = TileCompositionUtility.new()

	await architecture.register_utility(GFCapabilityUtility, GFCapabilityUtility.new())
	await architecture.register_utility(TileCompositionUtility, composition)
	await architecture.register_model(GridModel, grid_model)
	await architecture.register_model(GameStatusModel, GameStatusModel.new())
	await architecture.register_utility(GFSeedUtility, GFSeedUtility.new())
	await architecture.register_utility(GFCommandHistoryUtility, command_history)
	await architecture.register_utility(GFLogUtility, GFLogUtility.new())
	await architecture.register_system(GameStateSystem, GameStateSystem.new())
	await architecture.register_system(GridMovementSystem, GridMovementSystem.new())
	await architecture.register_system(RuleSystem, RuleSystem.new())
	await architecture.init()

	var definition: TileDefinition = _load_classic_definition()
	var interaction_rule: ClassicInteractionRule = ClassicInteractionRule.new()
	interaction_rule.tile_definitions = [definition]
	interaction_rule.default_definition_id = definition.definition_id
	assert_true(
		grid_model.initialize(
			BoardTopology.create_rectangle(Vector2i(4, 4)),
			interaction_rule,
			ClassicMovementRule.new()
		),
		"反向映射测试棋盘应初始化成功。"
	)
	assert_true(
		grid_model.place_tile(
			composition.create_tile(definition, 2),
			Vector2i(1, 0)
		),
		"反向映射测试方块应放置成功。"
	)
	var execute_listener: GFEventListener = GFEventListener.from_callable(
		func(_payload: Variant) -> void:
			var _execute_result: Variant = await command_history.execute_command(MoveCommand.new(Vector2i.LEFT)),
		1
	)
	architecture.register_simple_event(&"test_execute_move", execute_listener)

	architecture.send_simple_event(&"test_execute_move")

	var history: Array = command_history.get_undo_history()
	assert_true(history.size() == 1, "简单事件派发过程中执行的有效移动应写入命令历史。")

	var command: MoveCommand = _get_move_command(history, 0)
	var command_state: Dictionary = command.serialize()
	var reverse_map: Dictionary = GFVariantData.to_dictionary(command_state.get(&"reverse_map"))
	assert_true(_get_vector2i(reverse_map, "1,0") == Vector2i(0, 0), "嵌套在简单事件中执行命令时仍应记录撤回映射。")

	architecture.dispose()


func test_real_move_history_keeps_bounded_multi_step_undo_and_redo_deterministic() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var grid_model: GridModel = GridModel.new()
	var command_history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	command_history.max_history_size = 3
	var composition: TileCompositionUtility = TileCompositionUtility.new()

	await architecture.register_utility(GFCapabilityUtility, GFCapabilityUtility.new())
	await architecture.register_utility(TileCompositionUtility, composition)
	await architecture.register_model(GridModel, grid_model)
	await architecture.register_model(GameStatusModel, GameStatusModel.new())
	await architecture.register_utility(GFSeedUtility, GFSeedUtility.new())
	await architecture.register_utility(GFCommandHistoryUtility, command_history)
	await architecture.register_utility(GFLogUtility, GFLogUtility.new())
	await architecture.register_system(GameStateSystem, GameStateSystem.new())
	await architecture.register_system(GridMovementSystem, GridMovementSystem.new())
	await architecture.register_system(RuleSystem, RuleSystem.new())
	await architecture.init()

	var definition: TileDefinition = _load_classic_definition()
	var interaction_rule: ClassicInteractionRule = ClassicInteractionRule.new()
	interaction_rule.tile_definitions = [definition]
	interaction_rule.default_definition_id = definition.definition_id
	assert_true(
		grid_model.initialize(
			BoardTopology.create_rectangle(Vector2i(4, 1)),
			interaction_rule,
			ClassicMovementRule.new()
		),
		"多步历史测试棋盘应初始化成功。"
	)
	assert_true(
		grid_model.place_tile(
			composition.create_tile(definition, 2),
			Vector2i(1, 0)
		),
		"多步历史测试方块应放置成功。"
	)
	var game_state_system: GameStateSystem = architecture.get_system(GameStateSystem)
	var retained_floor_state: Dictionary = {}
	for index: int in range(4):
		var direction: Vector2i = Vector2i.LEFT if index % 2 == 0 else Vector2i.RIGHT
		var result: Variant = await command_history.execute_command(MoveCommand.new(direction))
		assert_true(result is TurnResult, "交替移动 %d 应产生有效回合。" % index)
		if index == 0:
			retained_floor_state = game_state_system.get_full_game_state()
	var final_state: Dictionary = game_state_system.get_full_game_state()

	assert_true(
		command_history.undo_count == command_history.max_history_size,
		"溢出后 undo 栈应严格受 max_history_size 约束。"
	)
	for undo_index: int in range(3):
		assert_true(
			await command_history.undo_last_async(),
			"第 %d 次连续撤销应成功。" % (undo_index + 1)
		)
	assert_true(command_history.undo_count == 0, "保留窗口内的三步应全部可撤销。")
	assert_true(command_history.redo_count == 3, "三次撤销应形成三条可重做记录。")
	assert_true(
		game_state_system.are_states_equal(
			game_state_system.get_full_game_state(),
			retained_floor_state
		),
		"撤销完整个有界窗口后应确定性回到最早保留状态。"
	)

	for redo_index: int in range(3):
		assert_true(
			await command_history.redo_async(),
			"第 %d 次连续重做应成功。" % (redo_index + 1)
		)
	assert_true(command_history.undo_count == 3, "重做后 undo 栈仍不得超过容量。")
	assert_true(command_history.redo_count == 0, "全部重做后 redo 栈应为空。")
	assert_true(
		game_state_system.are_states_equal(
			game_state_system.get_full_game_state(),
			final_state
		),
		"连续重做后应确定性恢复相同终态。"
	)

	architecture.dispose()


func test_failed_undo_does_not_emit_board_animation_or_hud_refresh() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var rejecting_state_system: RejectingGameStateSystem = RejectingGameStateSystem.new()
	await architecture.register_system(GameStateSystem, rejecting_state_system)
	var event_counts: Dictionary = {
		&"board": 0,
		&"hud": 0,
	}
	architecture.register_simple_event(
		EventNames.BOARD_UNDO_ANIMATION_REQUESTED,
		GFEventListener.from_callable(
			func(_payload: Variant) -> void:
				event_counts[&"board"] = GFVariantData.get_option_int(
					event_counts,
					&"board",
					0
				) + 1,
			1
		)
	)
	architecture.register_simple_event(
		EventNames.HUD_UPDATE_REQUESTED,
		GFEventListener.from_callable(
			func(_payload: Variant) -> void:
				event_counts[&"hud"] = GFVariantData.get_option_int(
					event_counts,
					&"hud",
					0
				) + 1,
			1
		)
	)
	await architecture.init()

	var command: MoveCommand = MoveCommand.new(Vector2i.LEFT)
	command.inject_dependencies(architecture)
	assert_true(command.set_snapshot(_make_empty_game_state()), "撤销失败测试快照应可注入。")
	var undo_result: Variant = command.undo()
	var undo_succeeded: bool = GFVariantData.to_bool(undo_result, true)
	assert_false(undo_succeeded, "逻辑状态恢复失败时 MoveCommand.undo 应明确返回 false。")
	assert_false(
		command.is_undo_successful(undo_result),
		"移动撤销失败时 GF 命令历史不得提交游标移动。"
	)
	assert_false(
		command.is_redo_successful(null),
		"未产生 TurnResult 的移动重做不得提交游标移动。"
	)
	assert_push_error("撤销快照恢复失败")
	assert_true(
		GFVariantData.get_option_int(event_counts, &"board", 0) == 0,
		"恢复失败时不得请求棋盘撤销动画。"
	)
	assert_true(
		GFVariantData.get_option_int(event_counts, &"hud", 0) == 0,
		"恢复失败时不得请求 HUD 刷新。"
	)

	architecture.dispose()


# --- 私有/辅助方法 ---

func _get_vector2i(source: Dictionary, key: String) -> Vector2i:
	var value: Variant = source.get(key, Vector2i.ZERO)
	return value if value is Vector2i else Vector2i.ZERO


func _get_move_command(source: Array, index: int) -> MoveCommand:
	var value: Variant = source[index] if index >= 0 and index < source.size() else null
	if value is MoveCommand:
		return value
	assert_true(false, "测试历史中缺少 MoveCommand，index=%d。" % index)
	return MoveCommand.new(Vector2i.ZERO)


func _load_classic_definition() -> TileDefinition:
	var resource: Resource = load(_CLASSIC_DEFINITION_PATH)
	if resource is TileDefinition:
		var definition: TileDefinition = resource
		return definition
	assert_true(false, "无法加载经典 TileDefinition。")
	return null


func _make_empty_game_state() -> Dictionary:
	var topology: BoardTopology = BoardTopology.create_rectangle(Vector2i(2, 1))
	var seed_utility: GFSeedUtility = GFSeedUtility.new()
	seed_utility.init()
	return {
		&"schema_version": GameStateSystem.STATE_SCHEMA_VERSION,
		&"board_key": topology.get_stable_key(),
		&"board_snapshot": {
			&"schema_version": GridModel.SNAPSHOT_SCHEMA_VERSION,
			&"topology": topology.to_dict(),
			&"tiles": [],
		},
		&"rng_full_state": seed_utility.get_full_state(),
		&"score": 0,
		&"move_count": 0,
		&"highest_tile": 0,
		&"ratio_resolutions": 0,
		&"target_tile_value": 0,
		&"target_reached": false,
		&"extra_stats": {},
		&"rules_states": {},
	}


# --- 内部类 ---

class RejectingGameStateSystem extends GameStateSystem:
	## 这是只验证 MoveCommand 失败传播的窄替身，不执行生产状态读取逻辑。
	func get_required_models() -> Array[Script]:
		return []

	func get_required_systems() -> Array[Script]:
		return []

	func get_required_utilities() -> Array[Script]:
		return []

	## 拒绝测试请求的状态恢复。
	## @param _state_to_restore: 本替身故意拒绝的完整状态。
	func restore_state(_state_to_restore: Dictionary) -> bool:
		return false
