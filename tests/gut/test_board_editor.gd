## 验证棋盘编辑草稿、GF 命令历史与严格自定义棋盘 schema。
extends GutTest


# --- 常量 ---

const _BOARD_EDITOR_SCENE: PackedScene = preload(
	"res://features/board_editor/scenes/ui/board_editor_dialog.tscn"
)
const _BOARD_EDITOR_INPUT_CONTEXT: GFInputContext = preload(
	"res://features/board_editor/resources/input/board_editor_input_context.tres"
)
const _BOARD_EDITOR_SCRIPT_PATH: String = (
	"res://features/board_editor/scripts/ui/board_editor_dialog.gd"
)
const _BOARD_EDITOR_VIEWPORT_SCRIPT_PATH: String = (
	"res://features/board_editor/scripts/ui/board_editor_viewport_controller.gd"
)
const _SPATIAL_CANVAS_POLICY_SCRIPT_PATH: String = (
	"res://shared/scripts/foundation/game_spatial_canvas_input_policy.gd"
)
const _BOARD_EDITOR_CONTEXT_SCRIPT_PATH: String = (
	"res://features/board_editor/scripts/contexts/board_editor_context.gd"
)
const _MINIMUM_TOUCH_TARGET_SIZE: float = 44.0


# --- 测试用例 ---

func test_draft_reports_disconnected_regions_and_normalizes_submission() -> void:
	var topology_template: BoardTopologyTemplate = _make_template()
	var draft: BoardTopologyDraftModel = BoardTopologyDraftModel.new()
	var configured: bool = draft.configure(topology_template)
	var replaced: bool = draft.replace_cells([
		Vector2i(2, 1),
		Vector2i(4, 1),
		Vector2i(2, 3),
		Vector2i(4, 3),
	])
	var state: Dictionary = draft.get_validation_state()
	var topology: BoardTopology = draft.create_topology()

	assert_true(configured and replaced, "有效模板应能建立可编辑草稿。")
	assert_true(GFVariantData.get_option_bool(state, "valid"), "断开区域仍是可玩的稀疏棋盘。")
	assert_true(GFVariantData.get_option_int(state, "component_count") == 4, "诊断应报告四个连通分量。")
	assert_true(GFVariantData.get_option_string_name(state, "reason") == &"disconnected", "断开状态应作为提示暴露。")
	assert_true(topology != null, "模板接受的草稿应可提交。")
	if topology != null:
		assert_true(topology.get_bounds_size() == Vector2i(3, 3), "提交拓扑应移除画布左上空白。")
		assert_true(topology.contains_cell(Vector2i.ZERO), "规范化后最小坐标应为原点。")


func test_draft_rejects_shape_outside_template_bounds() -> void:
	var draft: BoardTopologyDraftModel = BoardTopologyDraftModel.new()
	var configured: bool = draft.configure(_make_template())
	var replaced: bool = draft.replace_cells([Vector2i.ZERO, Vector2i(1, 0)])
	var state: Dictionary = draft.get_validation_state()

	assert_true(configured and replaced, "无效最终形状仍应允许留在草稿中继续编辑。")
	assert_false(GFVariantData.get_option_bool(state, "valid"), "小于模板最小包围盒的草稿不能提交。")
	assert_true(GFVariantData.get_option_string_name(state, "reason") == &"template_rejected", "应给出模板拒绝原因。")
	assert_null(draft.create_topology(), "无效草稿不得越过模板直接生成拓扑。")


func test_local_gf_command_history_undoes_and_redoes_draft_edits() -> void:
	var draft: BoardTopologyDraftModel = BoardTopologyDraftModel.new()
	var configured: bool = draft.configure(_make_template())
	var initial_cells: Array[Vector2i] = draft.get_active_cells()
	var next_cells: Array[Vector2i] = BoardTopology.create_cross(2).get_active_cells()
	var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	history.max_history_size = 8
	history.init()
	var command: BoardDraftEditCommand = BoardDraftEditCommand.new().configure(
		draft,
		next_cells,
		"cross"
	)
	var execute_result: Variant = await history.execute_command(command)
	var executed: bool = false
	if execute_result is bool:
		executed = execute_result

	assert_true(configured, "命令测试草稿应配置成功。")
	assert_true(executed, "GF 命令历史应执行草稿替换。")
	assert_true(history.can_undo(), "执行后应产生一条局部撤销记录。")
	assert_true(draft.get_active_cells() == next_cells, "执行结果应采用目标单元。")
	assert_true(history.undo_last(), "局部历史应能撤销。")
	assert_true(draft.get_active_cells() == initial_cells, "撤销必须恢复命令前纯数据快照。")
	assert_true(history.redo(), "局部历史应能重做。")
	assert_true(draft.get_active_cells() == next_cells, "重做必须再次应用目标单元。")
	history.dispose()


func test_failed_draft_undo_keeps_command_history_cursor() -> void:
	var draft: BoardTopologyDraftModel = BoardTopologyDraftModel.new()
	var configured: bool = draft.configure(_make_template())
	var next_cells: Array[Vector2i] = BoardTopology.create_cross(2).get_active_cells()
	var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	history.init()
	var command: BoardDraftEditCommand = BoardDraftEditCommand.new().configure(
		draft,
		next_cells,
		"cross"
	)
	var execute_result: Variant = await history.execute_command(command)
	command._draft = null

	assert_true(configured, "失败撤销夹具必须先配置有效草稿。")
	assert_true(command.should_record(execute_result), "失败撤销夹具必须先写入命令历史。")
	assert_false(history.undo_last(), "草稿所有者失效时撤销必须明确失败。")
	assert_true(history.can_undo(), "失败撤销后命令必须保留在撤销栈原位。")
	assert_false(history.can_redo(), "失败撤销不得把命令错误移入重做栈。")
	history.dispose()


func test_board_editor_context_owns_isolated_gf_command_history() -> void:
	var parent_context: GFNodeContext = _make_scoped_test_context()
	var parent_architecture: GFArchitecture = parent_context.get_architecture()
	var global_history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	await parent_architecture.register_utility(GFCommandHistoryUtility, global_history)
	assert_same(await parent_context.initialize_context(), parent_architecture)
	var editor_context: BoardEditorContext = BoardEditorContext.new()
	parent_context.add_child(editor_context)
	var scoped_architecture: GFArchitecture = await editor_context.wait_until_ready()
	var local_history: GFCommandHistoryUtility = editor_context.get_history()

	assert_not_null(scoped_architecture, "编辑器 scoped 架构应完成初始化。")
	assert_not_null(local_history, "编辑器 scoped 架构应注册局部命令历史。")
	assert_ne(local_history, global_history, "编辑器不得复用全局对局命令历史。")
	if is_instance_valid(local_history):
		assert_true(local_history.max_history_size == 128, "编辑器应使用独立历史容量。")

	parent_context.remove_child(editor_context)
	editor_context.free()
	assert_false(is_instance_valid(editor_context), "编辑器离树后应释放 scoped Context 节点。")
	await _close_scoped_test_context(parent_context)


func test_custom_board_schema_requires_uuid_owned_topology_identity() -> void:
	var board_id: String = GFUuid.generate_v7(1_000_000)
	var data: CustomBoardData = CustomBoardData.new()
	data.custom_board_id = board_id
	data.display_name = "Cross Five"
	data.created_at = 1000
	data.updated_at = 1001
	data.topology = BoardTopology.create_cross(2, 1, CustomBoardData.get_topology_id(board_id))
	var serialized: Dictionary = data.to_dict()

	assert_true(CustomBoardData.from_dict(serialized) != null, "当前严格玩家棋盘 schema 应可往返。")
	var wrong_identity: Dictionary = serialized.duplicate(true)
	var wrong_topology: Dictionary = GFVariantData.get_option_dictionary(wrong_identity, "topology")
	wrong_topology[&"topology_id"] = "board.custom.wrong"
	wrong_identity["topology"] = wrong_topology
	assert_null(CustomBoardData.from_dict(wrong_identity), "玩家棋盘必须由 UUID 派生稳定拓扑 ID。")
	var legacy_field: Dictionary = serialized.duplicate(true)
	legacy_field["grid_size"] = Vector2i(5, 5)
	assert_null(CustomBoardData.from_dict(legacy_field), "严格 schema 不得接受旧尺寸旁路字段。")
	var wide_sparse: Dictionary = serialized.duplicate(true)
	var wide_topology: Dictionary = GFVariantData.get_option_dictionary(
		wide_sparse,
		"topology"
	)
	wide_topology[&"active_cells"] = [Vector2i.ZERO, Vector2i(10000, 10000)]
	wide_sparse["topology"] = wide_topology
	assert_false(
		CustomBoardData.is_persisted_envelope_copy_boundary_valid(wide_sparse),
		"自定义棋盘复制边界不能只检查 active cell 数量。"
	)
	assert_null(
		CustomBoardData.from_dict(wide_sparse),
		"领域合法但超出可玩包围盒预算的玩家棋盘必须失败关闭。"
	)


func test_custom_board_catalog_rejects_duplicate_ids_atomically() -> void:
	var board_id: String = GFUuid.generate_v7(2_000_000)
	var data: CustomBoardData = CustomBoardData.new()
	data.custom_board_id = board_id
	data.display_name = "Duplicate Probe"
	data.created_at = 2000
	data.updated_at = 2000
	data.topology = BoardTopology.create_rectangle(
		Vector2i(3, 3),
		CustomBoardData.get_topology_id(board_id)
	)
	var provider: CustomBoardCatalogSaveData = CustomBoardCatalogSaveData.new()
	var replace_error: Error = provider.replace_section_data({
		"items": [data.to_dict(), data.to_dict()],
	})

	assert_true(replace_error == ERR_INVALID_DATA, "目录必须拒绝重复稳定 ID。")
	assert_true(provider.get_section_data() == {"items": []}, "失败替换不得泄漏部分目录状态。")


func test_board_editor_scene_initializes_with_injected_topology_context() -> void:
	var context: GFNodeContext = _make_scoped_test_context()
	var architecture: GFArchitecture = context.get_architecture()
	await architecture.register_utility(GFPlatformRuntime, GFPlatformRuntime.new())
	await architecture.register_utility(GamePlatformUtility, GamePlatformUtility.new())
	await architecture.register_utility(GFInputMappingUtility, GFInputMappingUtility.new())
	await architecture.register_utility(GFSignalUtility, GFSignalUtility.new())
	await architecture.register_utility(GFViewportUtility, GFViewportUtility.new())
	assert_same(await context.initialize_context(), architecture)
	var panel_node: Node = _BOARD_EDITOR_SCENE.instantiate()
	assert_true(panel_node is BoardEditorDialog, "棋盘编辑器场景根节点应使用强类型控制器。")
	if not panel_node is BoardEditorDialog:
		panel_node.free()
		await _close_scoped_test_context(context)
		return
	var panel: BoardEditorDialog = panel_node
	panel.configure(_make_template(), BoardTopology.create_rectangle(Vector2i(4, 4)))
	context.add_child(panel)
	await get_tree().process_frame
	await get_tree().process_frame

	var canvas_node: Node = panel.get_node_or_null("%BoardEditorCanvas")
	var canvas_viewport: Control = panel.get_node_or_null(
		"OuterMargin/EditorPanel/InnerMargin/RootVBox/Content/CanvasViewport"
	) as Control
	var viewport_controller: Node = canvas_viewport.get_node_or_null(
		"BoardEditorViewportController"
	)
	var responsive_controller: Node = panel.get_node_or_null(
		"BoardEditorResponsiveLayoutController"
	)
	var apply_node: Node = panel.get_node_or_null(
		"OuterMargin/EditorPanel/InnerMargin/RootVBox/Footer/ApplyButton"
	)
	assert_true(canvas_node is BoardEditorCanvas, "编辑器应包含可绘制的强类型棋盘画布。")
	assert_true(
		canvas_viewport is GFSpatialCanvas2D,
		"编辑画布视图、缩放和坐标转换应由 GFSpatialCanvas2D 持有。"
	)
	assert_true(canvas_viewport.clip_contents, "编辑画布必须由独立裁剪视口承载。")
	assert_true(
		canvas_node.get_parent() is Node2D,
		"编辑画布必须位于可统一缩放平移的稳定世界节点下。"
	)
	if canvas_viewport is GFSpatialCanvas2D and canvas_node is BoardEditorCanvas:
		var spatial_canvas: GFSpatialCanvas2D = canvas_viewport
		assert_same(
			canvas_node.get_parent().get_parent(),
			spatial_canvas.get_content_root(),
			"项目棋盘世界应挂载到 GFSpatialCanvas2D 的显式内容根。"
		)
		var input_policy: GFSpatialCanvasInputPolicy = spatial_canvas.get_input_policy()
		assert_true(input_policy.pan_mouse_button == MOUSE_BUTTON_MIDDLE)
		assert_true(input_policy.selection_mouse_button == MOUSE_BUTTON_NONE)
		assert_true(
			input_policy.touch_primary_behavior
			== GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.NONE
		)
		assert_true(input_policy.touch_multi_pan_enabled)
		assert_true(input_policy.touch_multi_zoom_enabled)
		assert_true(input_policy.consume_handled_events)
	assert_true(
		viewport_controller is BoardEditorViewportController,
		"编辑画布必须使用 GF 手势驱动的专用视口控制器。"
	)
	assert_true(
		responsive_controller is BoardEditorResponsiveLayoutController,
		"编辑器必须使用专用安全区与断点控制器。"
	)
	assert_true(apply_node is Button, "编辑器应包含显式使用命令。")
	if apply_node is Button:
		var apply_button: Button = apply_node
		assert_false(apply_button.disabled, "有效初始拓扑应允许直接使用。")
		var operation_token: int = panel._begin_persistence_operation(
			&"delete",
			"board-under-test"
		)
		assert_true(operation_token > 0)
		assert_true(apply_button.disabled, "存档操作在途时必须阻止重复应用。")
		var unknown_result: GameSaveSectionResult = GameSaveSectionResult.new()
		assert_true(unknown_result.configure_for_utility(
			73,
			&"test_profile",
			PackedStringArray([&"custom_boards"]),
			GameSaveSectionResult.STATUS_OUTCOME_UNKNOWN,
			ERR_TIMEOUT,
			true,
			false
		))
		assert_true(panel._finish_persistence_operation(operation_token))
		assert_true(panel._persistence_state.begin_reconciliation(unknown_result))
		await panel._on_section_reconciliation_settled({
			&"transaction_id": 73,
			&"status": "late_failure_rolled_back",
			&"candidate_persisted": false,
			&"memory_rolled_back": true,
		})
		assert_false(
			panel._persistence_state.is_reconciling(),
			"晚到回滚终态必须解除棋盘编辑器的持久化锁定。"
		)
		assert_false(
			panel._persistence_state.is_busy(),
			"棋盘库完成回滚重载后必须解除忙碌态。"
		)
		assert_true(
			panel._saved_board_detail_label.text
			== panel.tr("BOARD_EDITOR_RECONCILIATION_ROLLED_BACK"),
			"棋盘库回滚终态必须使用稳定本地化文案。"
		)
		assert_false(apply_button.disabled, "对账收敛后有效棋盘应重新允许使用。")
	if responsive_controller is BoardEditorResponsiveLayoutController:
		var responsive: BoardEditorResponsiveLayoutController = responsive_controller
		panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
		panel.size = Vector2(390.0, 844.0)
		await get_tree().process_frame
		await get_tree().process_frame
		var content: BoxContainer = panel.get_node(
			"OuterMargin/EditorPanel/InnerMargin/RootVBox/Content"
		) as BoxContainer
		var mobile_sections: HBoxContainer = panel.get_node(
			"OuterMargin/EditorPanel/InnerMargin/RootVBox/MobileSections"
		) as HBoxContainer
		var tools: VBoxContainer = content.get_node("Tools") as VBoxContainer
		var library: VBoxContainer = content.get_node("Library") as VBoxContainer
		assert_true(
			responsive.get_layout_mode()
			== BoardEditorResponsiveLayoutController.LayoutMode.PORTRAIT
		)
		assert_true(content.vertical, "竖屏编辑区必须改为纵向排列。")
		assert_true(mobile_sections.visible, "竖屏必须显示编辑/模板分区切换。")
		assert_true(tools.visible and canvas_viewport.visible and not library.visible)
		responsive.show_library_section()
		assert_true(not tools.visible and not canvas_viewport.visible and library.visible)

	context.remove_child(panel)
	panel.free()
	await _close_scoped_test_context(context)
	await get_tree().process_frame


func test_pattern_tool_publishes_only_the_final_state() -> void:
	var canvas: BoardEditorCanvas = BoardEditorCanvas.new()
	add_child_autofree(canvas)
	canvas.set_grid_size(Vector2i(8, 8))
	var states: Array[StringName] = []
	var _connected: int = canvas.pattern_changed.connect(func() -> void:
		states.append(canvas.pattern_state())
	)
	canvas.select_pattern()
	assert_true(states == [&"select"])
	assert_true(canvas.use_pattern([Vector2i.ZERO, Vector2i.RIGHT]))
	assert_true(canvas.begin_stroke(canvas.get_cell_center(Vector2i(7, 1)), true))
	canvas.finish_stroke()
	assert_true(canvas.pattern_state() == &"outside")
	states.clear()
	canvas.rotate_pattern()
	assert_true(states == [&"ready"], "旋转须保留原锚点且只发布最终预览。")
	canvas.set_brush_active(false)
	assert_false(canvas.is_brush_active())
	assert_true(canvas.pattern_state() == &"normal")


func test_pattern_selection_rotation_preview_library_and_single_undo() -> void:
	var context: GFNodeContext = _make_scoped_test_context()
	var architecture: GFArchitecture = context.get_architecture()
	await architecture.register_utility(GFPlatformRuntime, GFPlatformRuntime.new())
	await architecture.register_utility(GamePlatformUtility, GamePlatformUtility.new())
	await architecture.register_utility(GFInputMappingUtility, GFInputMappingUtility.new())
	await architecture.register_utility(GFSignalUtility, GFSignalUtility.new())
	await architecture.register_utility(GFViewportUtility, GFViewportUtility.new())
	assert_same(await context.initialize_context(), architecture)
	var panel: BoardEditorDialog = _BOARD_EDITOR_SCENE.instantiate() as BoardEditorDialog
	panel.configure(_make_template(), BoardTopology.create_rectangle(Vector2i(4, 4)))
	context.add_child(panel)
	await get_tree().process_frame
	await get_tree().process_frame
	var library: MemoryBoardLibrary = MemoryBoardLibrary.new()
	panel._custom_board_system = library
	var canvas: BoardEditorCanvas = panel._canvas
	var original: Array[Vector2i] = panel._draft.get_active_cells()
	panel._on_pattern_action(BoardEditorDialog.PatternAction.SELECT)
	assert_true(canvas.begin_stroke(canvas.get_cell_center(Vector2i(2, 3)), true))
	canvas.append_stroke(canvas.get_cell_center(Vector2i(1, 1)))
	canvas.finish_stroke()
	assert_true(canvas.get_pattern().size() == 6)
	assert_true(canvas.pattern_state() == &"anchor")
	panel._on_pattern_action(BoardEditorDialog.PatternAction.ROTATE)
	assert_true(canvas.get_pattern()[-1] == Vector2i(2, 1))
	panel._board_name_edit.text = "Rotation"
	await panel._on_save_pattern_button_pressed()
	assert_true(library.boards.size() == 1)
	assert_true(panel._load_button.disabled, "选区小于模板下限，不能单独载入。")
	assert_false(panel._use_pattern_button.disabled, "小图案仍可用于绘制。")
	panel._on_pattern_action(BoardEditorDialog.PatternAction.CANCEL)
	assert_true(canvas.pattern_state() == &"normal")
	panel._on_use_pattern_button_pressed()
	assert_true(canvas.pattern_state() == &"anchor")
	assert_true(canvas.get_pattern().size() == 6)
	assert_true(canvas.begin_stroke(canvas.get_cell_center(Vector2i(2, 2)), true))
	canvas.finish_stroke()
	assert_true(canvas.pattern_state() == &"overlap")
	assert_false(canvas.place_pattern())
	assert_true(canvas.begin_stroke(canvas.get_cell_center(Vector2i(7, 7)), true))
	canvas.finish_stroke()
	assert_true(canvas.pattern_state() == &"outside")
	assert_false(canvas.place_pattern())
	assert_true(panel._draft.get_active_cells() == original)
	assert_false(panel._history.can_undo())
	var target: Vector2 = canvas.get_cell_center(Vector2i(4, 3))
	assert_true(canvas.begin_stroke(target, true))
	canvas.finish_stroke()
	assert_true(canvas.pattern_state() == &"ready")
	assert_true(panel._apply_button.disabled)
	panel._prepare_pattern_menu()
	assert_false(panel._pattern_menu.get_popup().is_item_disabled(BoardEditorDialog.PatternAction.PLACE))
	assert_true(canvas.begin_stroke(target, true))
	canvas.finish_stroke()
	await get_tree().process_frame
	assert_true(panel._draft.get_active_cells().size() == 22)
	assert_false(panel._apply_button.disabled)
	panel._on_undo_button_pressed()
	assert_true(panel._draft.get_active_cells() == original)
	assert_false(panel._history.can_undo())
	panel._on_redo_button_pressed()
	assert_true(panel._draft.get_active_cells().size() == 22)
	context.remove_child(panel)
	panel.free()
	await _close_scoped_test_context(context)


func test_board_editor_zoom_controls_use_readable_semantic_overlay() -> void:
	var panel: Node = _BOARD_EDITOR_SCENE.instantiate()
	var canvas_backdrop: Panel = panel.get_node_or_null("%CanvasBackdrop") as Panel
	var view_controls: PanelContainer = panel.get_node_or_null(
		"%ViewControls"
	) as PanelContainer
	var zoom_out_button: Button = panel.get_node_or_null("%ZoomOutButton") as Button
	var zoom_label: Label = panel.get_node_or_null("%ZoomLabel") as Label
	var fit_button: Button = panel.get_node_or_null("%FitButton") as Button
	var zoom_in_button: Button = panel.get_node_or_null("%ZoomInButton") as Button
	for control: Control in [
		canvas_backdrop,
		view_controls,
		zoom_out_button,
		zoom_label,
		fit_button,
		zoom_in_button,
	]:
		assert_not_null(control, "棋盘缩放工具缺少语义化节点。")
	if canvas_backdrop != null and view_controls != null:
		assert_gt(
			view_controls.z_index,
			canvas_backdrop.z_index,
			"缩放工具 SHELL 必须明确绘制在画布 FIELD 之上。"
		)
	if zoom_label != null:
		assert_gte(zoom_label.custom_minimum_size.x, 56.0)
	if fit_button != null:
		assert_gte(fit_button.custom_minimum_size.x, 64.0)

	var source: String = _read_text(_BOARD_EDITOR_SCRIPT_PATH)
	for required_semantic_role: String in [
		"GameUiStyleUtility.SurfaceRole.FIELD",
		"GameUiStyleUtility.SurfaceRole.SHELL",
		"GameUiStyleUtility.TextRole.NUMERIC",
		"style.style_button(_zoom_out_button, GameUiStyleUtility.ButtonRole.ICON)",
		"style.style_button(_zoom_in_button, GameUiStyleUtility.ButtonRole.ICON)",
	]:
		assert_true(
			source.contains(required_semantic_role),
			"棋盘缩放工具缺少语义样式：%s。" % required_semantic_role
		)
	panel.free()


func test_board_editor_initial_focus_matches_the_visible_responsive_section() -> void:
	await _assert_board_editor_initial_focus(
		Vector2(1440.0, 900.0),
		BoardEditorResponsiveLayoutController.LayoutMode.DESKTOP,
		&"BrushButton"
	)
	await _assert_board_editor_initial_focus(
		Vector2(900.0, 560.0),
		BoardEditorResponsiveLayoutController.LayoutMode.COMPACT_LANDSCAPE,
		&"EditorSectionButton"
	)
	await _assert_board_editor_initial_focus(
		Vector2(390.0, 844.0),
		BoardEditorResponsiveLayoutController.LayoutMode.PORTRAIT,
		&"EditorSectionButton"
	)


func test_board_editor_repairs_missing_focus_after_late_desktop_layout() -> void:
	await _assert_board_editor_initial_focus(
		Vector2(1280.0, 720.0),
		BoardEditorResponsiveLayoutController.LayoutMode.DESKTOP,
		&"BrushButton",
		true
	)


func test_board_editor_uses_feature_owned_gf_input_and_signal_contracts() -> void:
	var action_ids: Array[StringName] = []
	for mapping: GFInputMapping in _BOARD_EDITOR_INPUT_CONTEXT.mappings:
		action_ids.append(mapping.get_action_id())
	var source: String = _read_text(_BOARD_EDITOR_SCRIPT_PATH)

	assert_true(_BOARD_EDITOR_INPUT_CONTEXT.get_context_id() == &"board_editor")
	assert_true(action_ids.has(&"board_editor_undo"))
	assert_true(action_ids.has(&"board_editor_redo"))
	assert_true(source.contains("GFInputMappingUtility"))
	assert_true(source.contains("GFSignalUtility"))
	assert_true(source.contains("_board_editor_context.get_history()"))
	assert_false(source.contains("GFCommandHistoryUtility.new()"))
	var context_source: String = _read_text(_BOARD_EDITOR_CONTEXT_SCRIPT_PATH)
	assert_true(context_source.contains("GFNodeContext.ScopeMode.SCOPED"))
	assert_true(context_source.contains("bind_utility(GFCommandHistoryUtility)"))
	assert_false(source.contains("is_action_pressed(\"undo\")"))
	assert_false(source.contains("is_action_pressed(\"redo\")"))


func test_editor_canvas_has_stable_large_world_extent_and_continuous_strokes() -> void:
	var canvas: BoardEditorCanvas = BoardEditorCanvas.new()
	canvas.cell_size = 32.0
	canvas.content_padding = 10.0
	canvas.set_grid_size(Vector2i(64, 48))
	var content_rect: Rect2 = canvas.get_content_rect()
	var line: Array[Vector2i] = BoardEditorCanvas.rasterize_grid_line(
		Vector2i.ZERO,
		Vector2i(7, 3)
	)
	var expected_line: Array[Vector2i] = GFGridCoordinateMath2D.get_line(
		Vector2i.ZERO,
		Vector2i(7, 3)
	)
	var reverse_line: Array[Vector2i] = BoardEditorCanvas.rasterize_grid_line(
		Vector2i(7, 3),
		Vector2i.ZERO
	)
	var first_cell: Vector2i = line[0] if not line.is_empty() else Vector2i(-1, -1)
	var last_cell: Vector2i = line[line.size() - 1] if not line.is_empty() else Vector2i(-1, -1)

	assert_true(
		content_rect.size.is_equal_approx(Vector2(2068.0, 1556.0)),
		"超大草稿应扩展稳定世界尺寸，而不是压缩单格命中区域。"
	)
	assert_true(first_cell == Vector2i.ZERO)
	assert_true(last_cell == Vector2i(7, 3))
	assert_true(line == expected_line, "连续笔画应直接采用 GF 标准网格直线语义。")
	assert_true(
		reverse_line == GFGridCoordinateMath2D.get_line(Vector2i(7, 3), Vector2i.ZERO),
		"反向笔画也应采用 GF 标准端点顺序。"
	)
	for index: int in range(1, line.size()):
		var step: Vector2i = line[index] - line[index - 1]
		assert_true(
			absi(step.x) <= 1 and absi(step.y) <= 1,
			"快速拖动的相邻采样之间不得漏格。"
		)
	canvas.set_active_cells([Vector2i(2, 2)], true)
	assert_true(
		canvas.is_edit_confirmation_active(),
		"提交编辑时只应为实际变化的格子建立短促局部确认。"
	)
	canvas.set_active_cells([Vector2i(2, 2)], false)
	assert_false(
		canvas.is_edit_confirmation_active(),
		"减少动态或非交互刷新应直接落到静态终态。"
	)
	canvas.free()


func test_editor_responsive_layout_uses_mobile_sections() -> void:
	assert_true(
		BoardEditorResponsiveLayoutController.classify_layout(Vector2(1440.0, 900.0))
		== BoardEditorResponsiveLayoutController.LayoutMode.DESKTOP
	)
	assert_true(
		BoardEditorResponsiveLayoutController.classify_layout(Vector2(900.0, 560.0))
		== BoardEditorResponsiveLayoutController.LayoutMode.COMPACT_LANDSCAPE
	)
	assert_true(
		BoardEditorResponsiveLayoutController.classify_layout(Vector2(390.0, 844.0))
		== BoardEditorResponsiveLayoutController.LayoutMode.PORTRAIT
	)


func test_editor_focusable_controls_preserve_touch_target_contract() -> void:
	var panel: Node = _BOARD_EDITOR_SCENE.instantiate()
	autofree(panel)

	var focusable_count: int = 0
	for node: Node in panel.find_children("*", "Control", true, true):
		var control: Control = node as Control
		if control == null or control.focus_mode == Control.FOCUS_NONE:
			continue
		focusable_count += 1
		assert_gte(
			control.custom_minimum_size.x,
			_MINIMUM_TOUCH_TARGET_SIZE,
			"%s 必须保留至少 44px 的触控宽度。" % control.name
		)
		assert_gte(
			control.custom_minimum_size.y,
			_MINIMUM_TOUCH_TARGET_SIZE,
			"%s 必须保留至少 44px 的触控高度。" % control.name
		)
	assert_gt(focusable_count, 0, "棋盘编辑器场景应包含可聚焦交互控件。")


func test_editor_viewport_single_touch_commits_and_second_touch_cancels_stroke() -> void:
	var canvas: BoardEditorCanvas = BoardEditorCanvas.new()
	canvas.set_grid_size(Vector2i(4, 4))
	var spatial_canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	spatial_canvas.size = canvas.size
	var _view_set: bool = spatial_canvas.set_view(canvas.size * 0.5, 1.0)
	var controller: BoardEditorViewportController = BoardEditorViewportController.new()
	controller._canvas = canvas
	controller._spatial_canvas = spatial_canvas
	var edits: Array[Dictionary] = []
	var _edit_connected: int = canvas.cells_edited.connect(
		func(cells: Array[Vector2i], active: bool) -> void:
			edits.append({"cells": cells.duplicate(), "active": active})
	)

	var first_position: Vector2 = canvas.get_cell_center(Vector2i(0, 0))
	var last_position: Vector2 = canvas.get_cell_center(Vector2i(2, 0))
	controller._handle_touch_stroke_event(_make_touch_event(1, true, first_position))
	assert_true(canvas.is_stroke_active(), "第一触点应开始项目拥有的可取消笔画。")
	controller._handle_touch_stroke_event(_make_drag_event(1, last_position))
	assert_true(canvas.is_stroke_active(), "单指拖动应持续追加连续格线。")
	controller._handle_touch_stroke_event(_make_touch_event(1, false, last_position))
	assert_false(canvas.is_stroke_active())
	assert_true(edits.size() == 1, "单指释放应且只应提交一次笔画。")
	var committed_value: Variant = GFVariantData.get_option_value(
		edits[0],
		"cells",
		[]
	)
	var committed_cells: Array[Vector2i] = []
	if committed_value is Array:
		for cell_value: Variant in committed_value:
			if cell_value is Vector2i:
				committed_cells.append(cell_value)
	assert_true(committed_cells == [Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0)])

	controller._handle_touch_stroke_event(_make_touch_event(2, true, first_position))
	assert_true(canvas.is_stroke_active())
	controller._handle_touch_stroke_event(_make_touch_event(3, true, last_position))
	assert_false(canvas.is_stroke_active(), "第二触点出现时必须立即取消项目笔画。")
	controller._handle_touch_stroke_event(_make_drag_event(2, last_position))
	controller._handle_touch_stroke_event(_make_touch_event(3, false, last_position))
	controller._handle_touch_stroke_event(_make_touch_event(2, false, last_position))
	assert_true(edits.size() == 1, "多指序列不得提交被取消的单指笔画。")
	controller.free()
	spatial_canvas.free()
	canvas.free()


func test_editor_viewport_disables_framework_grid_overlay() -> void:
	var spatial_canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	var world_root: Node2D = Node2D.new()
	spatial_canvas.add_child(world_root)
	var controller: BoardEditorViewportController = BoardEditorViewportController.new()
	controller._spatial_canvas = spatial_canvas
	controller._world_root = world_root

	controller._prepare_spatial_canvas()
	var grid_snapshot: Dictionary = GFVariantData.get_option_dictionary(
		spatial_canvas.get_debug_snapshot(),
		"grid"
	)

	assert_false(
		GFVariantData.get_option_bool(grid_snapshot, "visible", true),
		"编辑器只显示 BoardEditorCanvas 的业务格线；GF 默认一像素网格必须显式关闭。"
	)
	spatial_canvas.free()
	controller.free()


func test_editor_viewport_keeps_mouse_strokes_and_delegates_navigation_to_gf_policy() -> void:
	var source: String = _read_text(_BOARD_EDITOR_VIEWPORT_SCRIPT_PATH)
	var policy_source: String = _read_text(_SPATIAL_CANVAS_POLICY_SCRIPT_PATH)

	assert_true(source.contains("GFSpatialCanvas2D"))
	assert_true(source.contains("GFSpatialCanvasInputPolicy"))
	assert_true(source.contains("GameSpatialCanvasInputPolicy.create_navigation_policy"))
	assert_false(source.contains("CanvasViewportMath"))
	assert_false(source.contains("GFViewportUtility"))
	assert_true(policy_source.contains("TouchPrimaryBehavior.NONE"))
	assert_true(policy_source.contains("touch_multi_pan_enabled = true"))
	assert_true(policy_source.contains("touch_multi_zoom_enabled = true"))
	assert_true(source.contains("_mouse_stroke_button"))
	assert_true(source.contains("_handle_touch_stroke_event"))
	assert_true(source.contains("_canvas.cancel_stroke()"))
	assert_false(source.contains("_gesture_utility"))


# --- 私有/辅助方法 ---

func _make_scoped_test_context() -> GFNodeContext:
	var context: GFNodeContext = GFNodeContext.new()
	context.scope_mode = GFNodeContext.ScopeMode.SCOPED
	context.auto_init = false
	context.process_scoped_ticks = false
	add_child_autoqfree(context)
	return context


func _close_scoped_test_context(context: GFNodeContext) -> void:
	var result: GFContextCloseResult = await context.close_async()
	assert_true(result.is_closed(), "测试父 Context 必须完成真实生命周期关闭。")


func _make_touch_event(
	pointer_id: int,
	pressed: bool,
	position: Vector2
) -> InputEventScreenTouch:
	var event: InputEventScreenTouch = InputEventScreenTouch.new()
	event.index = pointer_id
	event.pressed = pressed
	event.position = position
	return event


func _make_drag_event(pointer_id: int, position: Vector2) -> InputEventScreenDrag:
	var event: InputEventScreenDrag = InputEventScreenDrag.new()
	event.index = pointer_id
	event.position = position
	return event

func _make_template() -> BoardTopologyTemplate:
	var topology_template: BoardTopologyTemplate = BoardTopologyTemplate.new()
	topology_template.template_id = &"board_template.editor_test"
	topology_template.default_size = Vector2i(4, 4)
	topology_template.min_size = Vector2i(3, 3)
	topology_template.max_size = Vector2i(8, 8)
	topology_template.allow_custom_topology = true
	return topology_template


func _assert_board_editor_initial_focus(
	viewport_size: Vector2,
	expected_layout: BoardEditorResponsiveLayoutController.LayoutMode,
	expected_focus_name: StringName,
	exercise_late_repair: bool = false
) -> void:
	var context: GFNodeContext = _make_scoped_test_context()
	var architecture: GFArchitecture = context.get_architecture()
	await architecture.register_utility(GFPlatformRuntime, GFPlatformRuntime.new())
	await architecture.register_utility(GamePlatformUtility, GamePlatformUtility.new())
	await architecture.register_utility(GFInputMappingUtility, GFInputMappingUtility.new())
	await architecture.register_utility(GFSignalUtility, GFSignalUtility.new())
	await architecture.register_utility(GFViewportUtility, GFViewportUtility.new())
	assert_same(await context.initialize_context(), architecture)
	var panel: BoardEditorDialog = _BOARD_EDITOR_SCENE.instantiate() as BoardEditorDialog
	assert_not_null(panel)
	if panel == null:
		await _close_scoped_test_context(context)
		return
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = viewport_size
	panel.configure(_make_template(), BoardTopology.create_rectangle(Vector2i(4, 4)))
	context.add_child(panel)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame

	var responsive: BoardEditorResponsiveLayoutController = panel.get_node_or_null(
		"BoardEditorResponsiveLayoutController"
	) as BoardEditorResponsiveLayoutController
	var expected_focus: Control = panel.find_child(String(expected_focus_name), true, false) as Control
	var focus_owner: Control = get_viewport().gui_get_focus_owner()
	if exercise_late_repair:
		assert_not_null(focus_owner, "测试前应已建立首焦点。")
		if focus_owner != null:
			focus_owner.release_focus()
		panel.size = viewport_size - Vector2(1.0, 0.0)
		await get_tree().process_frame
		panel.size = viewport_size
		await get_tree().process_frame
		await get_tree().process_frame
		focus_owner = get_viewport().gui_get_focus_owner()
	assert_not_null(responsive)
	if responsive != null:
		assert_true(
			responsive.get_layout_mode() == expected_layout,
			"%s 应进入预期响应式布局。" % expected_focus_name
		)
	assert_not_null(expected_focus)
	if expected_focus != null:
		assert_true(
			expected_focus.is_visible_in_tree(),
			"%s 必须在首焦点分配后保持可见。" % expected_focus_name
		)
		assert_true(
			focus_owner == expected_focus,
			"%s 应成为该布局的键盘/手柄首焦点。" % expected_focus_name
		)
	assert_true(
		focus_owner != null and panel.is_ancestor_of(focus_owner),
		"首焦点必须属于棋盘编辑器对话框。"
	)

	context.remove_child(panel)
	panel.free()
	await _close_scoped_test_context(context)
	await get_tree().process_frame


func _read_text(path: String) -> String:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var text: String = file.get_as_text()
	file.close()
	return text


# --- 内部类 ---

## 只接收编辑器的保存请求，回传实际的持久化句柄。测试不接触玩家存档。
class MemoryBoardLibrary extends CustomBoardSystem:
	var boards: Array[CustomBoardData] = []


	func load_custom_boards() -> Array[CustomBoardData]:
		return boards.duplicate()


	## @param custom_board: 来自编辑器的已命名选区。
	func request_save_custom_board(custom_board: CustomBoardData) -> GameSaveSectionOperation:
		custom_board.custom_board_id = "01955c10-7200-7000-8000-000000000001"
		boards.append(custom_board)
		var sections: PackedStringArray = PackedStringArray(["custom_boards"])
		var result: GameSaveSectionResult = GameSaveSectionResult.new()
		var _prepared: bool = result.configure_for_utility(
			1, &"test", sections, GameSaveSectionResult.STATUS_PERSISTED, OK, true, false
		)
		var operation: GameSaveSectionOperation = GameSaveSectionOperation.new()
		var _configured: bool = operation.configure_for_utility(1, &"test", sections)
		var _completed: bool = operation.complete_for_utility(result)
		return operation
