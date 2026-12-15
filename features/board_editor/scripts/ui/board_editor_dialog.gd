## BoardEditorDialog: 玩家绘制、校验、保存并选择自定义棋盘的 GF UI 路由面板。
class_name BoardEditorDialog
extends GameUiController


# --- 信号 ---

signal topology_applied(topology: BoardTopology)
signal interaction_ready


# --- 枚举 ---

enum PatternAction { SELECT, REUSE, ROTATE, PLACE, CANCEL }


# --- 常量 ---

## board_editor Feature 拥有的稳定 UI route 身份。
const ROUTE_ID: StringName = &"board_editor"
const _INPUT_CONTEXT: GFInputContext = preload(
	"res://features/board_editor/resources/input/board_editor_input_context.tres"
)
const _UNDO_ACTION: StringName = &"board_editor_undo"
const _REDO_ACTION: StringName = &"board_editor_redo"


# --- 私有变量 ---

var _topology_template: BoardTopologyTemplate
var _initial_topology: BoardTopology
var _draft: BoardTopologyDraftModel
var _draft_status: String = ""
var _draft_valid: bool = false
var _history: GFCommandHistoryUtility
var _custom_board_system: CustomBoardSystem
var _input_mapping: GFInputMappingUtility
var _signal_utility: GFSignalUtility
var _save_graph: GameSaveGraphUtility
var _saved_boards: Array[CustomBoardData] = []
var _selected_saved_board_id: String = ""
var _configured: bool = false
var _interaction_ready: bool = false
var _animate_next_canvas_change: bool = false
var _persistence_state: GameSaveSectionUiOperationState = (
	GameSaveSectionUiOperationState.new()
)


# --- @onready 变量 (节点引用) ---

@onready var _editor_panel: PanelContainer = $OuterMargin/EditorPanel
@onready var _title_label: Label = %TitleLabel
@onready var _board_editor_context: BoardEditorContext = %BoardEditorContext
@onready var _canvas_hint_label: Label = %CanvasHintLabel
@onready var _editor_section_button: Button = %EditorSectionButton
@onready var _library_section_button: Button = %LibrarySectionButton
@onready var _tool_title_label: Label = %ToolTitle
@onready var _tool_info_label: Label = %ToolInfo
@onready var _brush_button: Button = %BrushButton
@onready var _eraser_button: Button = %EraserButton
@onready var _pattern_menu: MenuButton = %PatternMenu
@onready var _save_pattern_button: Button = %SavePatternButton
@onready var _use_pattern_button: Button = %UsePatternButton
@onready var _undo_button: Button = %UndoButton
@onready var _redo_button: Button = %RedoButton
@onready var _rectangle_button: Button = %RectangleButton
@onready var _cross_button: Button = %CrossButton
@onready var _normalize_button: Button = %NormalizeButton
@onready var _clear_button: Button = %ClearButton
@onready var _canvas_backdrop: Panel = %CanvasBackdrop
@onready var _canvas: BoardEditorCanvas = %BoardEditorCanvas
@onready var _view_controls: PanelContainer = %ViewControls
@onready var _zoom_out_button: Button = %ZoomOutButton
@onready var _zoom_label: Label = %ZoomLabel
@onready var _fit_button: Button = %FitButton
@onready var _zoom_in_button: Button = %ZoomInButton
@onready var _validation_label: Label = %ValidationLabel
@onready var _library_title_label: Label = %LibraryTitleLabel
@onready var _saved_board_list: ItemList = %SavedBoardList
@onready var _saved_board_detail_label: Label = %SavedBoardDetailLabel
@onready var _board_name_edit: LineEdit = %BoardNameEdit
@onready var _save_button: Button = %SaveButton
@onready var _load_button: Button = %LoadButton
@onready var _delete_button: Button = %DeleteButton
@onready var _cancel_button: Button = %CancelButton
@onready var _apply_button: Button = %ApplyButton


# --- Godot 生命周期方法 ---

func _ready() -> void:
	var scoped_architecture: GFArchitecture = await _board_editor_context.wait_until_ready()
	if scoped_architecture == null:
		push_error("[BoardEditorDialog] 局部 GF 架构初始化失败，无法启用编辑历史。")
		return
	_history = _board_editor_context.get_history()
	if not is_instance_valid(_history):
		push_error("[BoardEditorDialog] 局部 GFCommandHistoryUtility 未注册。")
		return
	_custom_board_system = _get_custom_board_system()
	_input_mapping = _get_input_mapping_utility()
	_signal_utility = _get_signal_utility()
	_save_graph = _get_save_graph_utility()
	if is_instance_valid(_input_mapping):
		_input_mapping.enable_context(_INPUT_CONTEXT, 600)
	_setup_tool_button_group()
	_connect_signals()
	_apply_canvas_theme()
	_apply_semantic_styles()
	_update_ui_text()
	_initialize_editor()


func _exit_tree() -> void:
	_persistence_state.invalidate()
	if is_instance_valid(_input_mapping):
		_input_mapping.disable_context(_INPUT_CONTEXT)
	if is_instance_valid(_signal_utility):
		_signal_utility.disconnect_owner(self)
	_history = null
	_interaction_ready = false
	_custom_board_system = null
	_input_mapping = null
	_signal_utility = null
	_save_graph = null


func resolve_cancel() -> void:
	_on_cancel_button_pressed()


func _process(_delta: float) -> void:
	if not is_instance_valid(_input_mapping) or _is_text_editing_focused():
		return
	if _input_mapping.consume_action(_UNDO_ACTION):
		_on_undo_button_pressed()
	elif _input_mapping.consume_action(_REDO_ACTION):
		_on_redo_button_pressed()


# --- 公共方法 ---

## 由 GFUIRouterUtility 在面板入栈前注入本次编辑上下文。
## @param topology_template: 当前模式允许的棋盘拓扑范围。
## @param initial_topology: 本次编辑的初始棋盘形状。
func configure(
	topology_template: BoardTopologyTemplate,
	initial_topology: BoardTopology
) -> void:
	_interaction_ready = false
	_topology_template = topology_template
	_initial_topology = initial_topology
	_configured = is_instance_valid(topology_template)
	if is_node_ready():
		_initialize_editor()


## 返回局部 GF 历史、草稿与画布是否已完成初始化并可接受编辑输入。
func is_interaction_ready() -> bool:
	return (
		_interaction_ready
		and is_instance_valid(_history)
		and is_instance_valid(_draft)
		and is_instance_valid(_canvas)
	)


# --- 私有/辅助方法 ---

func _initialize_editor() -> void:
	if not is_node_ready() or not _configured:
		return
	_draft = BoardTopologyDraftModel.new()
	if not _draft.configure(_topology_template, _initial_topology):
		_apply_button.disabled = true
		_validation_label.text = tr("BOARD_EDITOR_INVALID_TEMPLATE")
		return
	_connect_managed_signal(_draft.changed, _on_draft_changed)
	_history.clear()
	_canvas.set_grid_size(_draft.get_canvas_size())
	_canvas.set_active_cells(_draft.get_active_cells())
	_brush_button.set_pressed_no_signal(true)
	_canvas.set_brush_active(true)
	_board_name_edit.text = tr("BOARD_EDITOR_DEFAULT_NAME")
	_refresh_saved_boards()
	_refresh_draft_state()
	_interaction_ready = true
	interaction_ready.emit()


func _setup_tool_button_group() -> void:
	var tool_group: ButtonGroup = ButtonGroup.new()
	tool_group.allow_unpress = false
	_brush_button.button_group = tool_group
	_eraser_button.button_group = tool_group
	_brush_button.toggle_mode = true
	_eraser_button.toggle_mode = true


func _connect_signals() -> void:
	_connect_managed_signal(_brush_button.pressed, _on_brush_button_pressed)
	_connect_managed_signal(_eraser_button.pressed, _on_eraser_button_pressed)
	_connect_managed_signal(_pattern_menu.about_to_popup, _prepare_pattern_menu)
	_connect_managed_signal(_pattern_menu.get_popup().id_pressed, _on_pattern_action)
	_connect_managed_signal(_canvas.pattern_changed, _refresh_pattern_status)
	_connect_managed_signal(_save_pattern_button.pressed, _on_save_pattern_button_pressed)
	_connect_managed_signal(_use_pattern_button.pressed, _on_use_pattern_button_pressed)
	_connect_managed_signal(_undo_button.pressed, _on_undo_button_pressed)
	_connect_managed_signal(_redo_button.pressed, _on_redo_button_pressed)
	_connect_managed_signal(_rectangle_button.pressed, _on_rectangle_button_pressed)
	_connect_managed_signal(_cross_button.pressed, _on_cross_button_pressed)
	_connect_managed_signal(_normalize_button.pressed, _on_normalize_button_pressed)
	_connect_managed_signal(_clear_button.pressed, _on_clear_button_pressed)
	_connect_managed_signal(_canvas.cells_edited, _on_canvas_cells_edited)
	_connect_managed_signal(_saved_board_list.item_selected, _on_saved_board_selected)
	_connect_managed_signal(_saved_board_list.item_activated, _on_saved_board_activated)
	_connect_managed_signal(_save_button.pressed, _on_save_button_pressed)
	_connect_managed_signal(_load_button.pressed, _on_load_button_pressed)
	_connect_managed_signal(_delete_button.pressed, _on_delete_button_pressed)
	_connect_managed_signal(_cancel_button.pressed, _on_cancel_button_pressed)
	_connect_managed_signal(_apply_button.pressed, _on_apply_button_pressed)
	if is_instance_valid(_save_graph):
		_connect_managed_signal(
			_save_graph.section_reconciliation_settled,
			_on_section_reconciliation_settled
		)


func _connect_managed_signal(source_signal: Signal, callback: Callable) -> void:
	if not is_instance_valid(_signal_utility):
		push_error("[BoardEditorDialog] 缺少 GFSignalUtility，无法连接编辑器控件。")
		return
	var _connection: GFSignalConnection = _signal_utility.connect_signal(
		source_signal,
		callback,
		self
	)


func _is_text_editing_focused() -> bool:
	var focus_owner: Control = get_viewport().gui_get_focus_owner()
	return focus_owner is LineEdit or focus_owner is TextEdit


func _apply_canvas_theme() -> void:
	var theme_utility: GameThemeUtility = _get_theme_utility()
	if not is_instance_valid(theme_utility):
		return
	var game_theme: GameTheme = theme_utility.get_current_visual_theme()
	if not is_instance_valid(game_theme):
		return
	_canvas.apply_visual_theme(game_theme.board_theme, game_theme.ui_palette)


func _apply_semantic_styles() -> void:
	var style: GameUiStyleUtility = _get_ui_style_utility()
	if not is_instance_valid(style):
		return
	style.style_panel_container(
		_editor_panel,
		GameUiStyleUtility.SurfaceRole.SHELL,
		GameUiStyleUtility.BorderRole.DEFAULT,
		2
	)
	style.style_label(_title_label, GameUiStyleUtility.TextRole.DISPLAY, 30)
	style.style_label(_canvas_hint_label, GameUiStyleUtility.TextRole.SECONDARY)
	style.style_label(_tool_title_label, GameUiStyleUtility.TextRole.PRIMARY, 20)
	style.style_label(_tool_info_label, GameUiStyleUtility.TextRole.SECONDARY)
	style.style_label(_library_title_label, GameUiStyleUtility.TextRole.PRIMARY, 20)
	style.style_label(
		_saved_board_detail_label,
		GameUiStyleUtility.TextRole.SECONDARY
	)
	style.style_label(_validation_label, GameUiStyleUtility.TextRole.SECONDARY)
	style.style_panel(
		_canvas_backdrop,
		GameUiStyleUtility.SurfaceRole.FIELD,
		GameUiStyleUtility.BorderRole.DEFAULT,
		1
	)
	style.style_panel_container(
		_view_controls,
		GameUiStyleUtility.SurfaceRole.SHELL,
		GameUiStyleUtility.BorderRole.DEFAULT,
		1
	)
	style.style_label(_zoom_label, GameUiStyleUtility.TextRole.NUMERIC)
	style.style_line_edit(_board_name_edit)

	style.style_button(
		_editor_section_button,
		GameUiStyleUtility.ButtonRole.SECONDARY
	)
	style.style_button(
		_library_section_button,
		GameUiStyleUtility.ButtonRole.SECONDARY
	)
	style.style_button(_brush_button, GameUiStyleUtility.ButtonRole.SECONDARY)
	style.style_button(_eraser_button, GameUiStyleUtility.ButtonRole.SECONDARY)
	style.style_button(_pattern_menu, GameUiStyleUtility.ButtonRole.SECONDARY)
	style.style_button(_save_pattern_button, GameUiStyleUtility.ButtonRole.SECONDARY)
	style.style_button(_use_pattern_button, GameUiStyleUtility.ButtonRole.SECONDARY)
	style.style_button(_undo_button, GameUiStyleUtility.ButtonRole.SECONDARY)
	style.style_button(_redo_button, GameUiStyleUtility.ButtonRole.SECONDARY)
	style.style_button(_rectangle_button, GameUiStyleUtility.ButtonRole.SECONDARY)
	style.style_button(_cross_button, GameUiStyleUtility.ButtonRole.SECONDARY)
	style.style_button(_normalize_button, GameUiStyleUtility.ButtonRole.SECONDARY)
	style.style_button(_clear_button, GameUiStyleUtility.ButtonRole.QUIET)
	style.style_button(_zoom_out_button, GameUiStyleUtility.ButtonRole.ICON)
	style.style_button(_fit_button, GameUiStyleUtility.ButtonRole.SECONDARY)
	style.style_button(_zoom_in_button, GameUiStyleUtility.ButtonRole.ICON)
	style.style_button(_save_button, GameUiStyleUtility.ButtonRole.SECONDARY)
	style.style_button(_load_button, GameUiStyleUtility.ButtonRole.SECONDARY)
	style.style_button(_delete_button, GameUiStyleUtility.ButtonRole.QUIET)
	style.style_button(_cancel_button, GameUiStyleUtility.ButtonRole.QUIET)
	style.style_button(_apply_button, GameUiStyleUtility.ButtonRole.PRIMARY)


func _execute_cells_edit(next_cells: Array[Vector2i], action_name: String) -> void:
	if not is_instance_valid(_draft) or not is_instance_valid(_history):
		return
	var command: BoardDraftEditCommand = BoardDraftEditCommand.new().configure(
		_draft,
		next_cells,
		action_name
	)
	_animate_next_canvas_change = true
	var _execute_result: Variant = await _history.execute_command(command)
	_animate_next_canvas_change = false
	_refresh_history_buttons()


func _make_edited_cells(cells: Array[Vector2i], active: bool) -> Array[Vector2i]:
	var lookup: Dictionary = {}
	for cell: Vector2i in _draft.get_active_cells():
		lookup[cell] = true
	for cell: Vector2i in cells:
		if active:
			lookup[cell] = true
		else:
			var _cell_removed: bool = lookup.erase(cell)
	var result: Array[Vector2i] = []
	for cell_value: Variant in lookup.keys():
		if cell_value is Vector2i:
			var cell: Vector2i = cell_value
			result.append(cell)
	result.sort_custom(_is_row_major_before)
	return result


func _make_default_rectangle_cells() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	if not is_instance_valid(_topology_template):
		return result
	var rectangle_size: Vector2i = _topology_template.default_size
	for y: int in range(rectangle_size.y):
		for x: int in range(rectangle_size.x):
			result.append(Vector2i(x, y))
	return result


func _make_cross_cells() -> Array[Vector2i]:
	if not is_instance_valid(_topology_template):
		return []
	var maximum_side: int = mini(_topology_template.max_size.x, _topology_template.max_size.y)
	var preferred_side: int = maxi(_topology_template.default_size.x, _topology_template.default_size.y)
	if preferred_side % 2 == 0:
		preferred_side += 1
	var minimum_side: int = maxi(_topology_template.min_size.x, _topology_template.min_size.y)
	var side: int = clampi(preferred_side, minimum_side, maximum_side)
	if side % 2 == 0:
		side -= 1
	if side <= 0:
		return []
	return BoardTopology.create_cross(floori(float(side - 1) / 2.0)).get_active_cells()


func _refresh_draft_state(animate_canvas_changes: bool = false) -> void:
	if not is_instance_valid(_draft):
		return
	_canvas.set_active_cells(
		_draft.get_active_cells(),
		animate_canvas_changes and not _is_reduced_motion_enabled()
	)
	var state: Dictionary = _draft.get_validation_state()
	var valid: bool = GFVariantData.get_option_bool(state, "valid")
	var reason: StringName = GFVariantData.get_option_string_name(state, "reason")
	var bounds: Vector2i = GFVariantData.get_option_value(state, "bounds_size", Vector2i.ZERO)
	var cell_count: int = GFVariantData.get_option_int(state, "cell_count")
	var component_count: int = GFVariantData.get_option_int(state, "component_count")
	match reason:
		&"empty":
			_draft_status = tr("BOARD_EDITOR_STATUS_EMPTY")
		&"template_rejected":
			_draft_status = tr("BOARD_EDITOR_STATUS_REJECTED") % [bounds.x, bounds.y, cell_count]
		&"disconnected":
			_draft_status = tr("BOARD_EDITOR_STATUS_DISCONNECTED") % [bounds.x, bounds.y, cell_count, component_count]
		_:
			_draft_status = tr("BOARD_EDITOR_STATUS_VALID") % [bounds.x, bounds.y, cell_count]
	_draft_valid = valid
	_refresh_pattern_status()
	_refresh_history_buttons()


func _refresh_pattern_status() -> void:
	var state: StringName = _canvas.pattern_state()
	match state:
		&"select":
			_validation_label.text = tr("BOARD_EDITOR_PATTERN_DRAG")
		&"anchor":
			_validation_label.text = tr("BOARD_EDITOR_PATTERN_ANCHOR")
		&"ready":
			_validation_label.text = tr("BOARD_EDITOR_PATTERN_READY")
		&"overlap":
			_validation_label.text = tr("BOARD_EDITOR_PATTERN_OVERLAP")
		&"outside":
			_validation_label.text = tr("BOARD_EDITOR_PATTERN_OUTSIDE")
		_:
			_validation_label.text = _draft_status
	if state != &"normal":
		_brush_button.set_pressed_no_signal(false)
		_eraser_button.set_pressed_no_signal(false)
	var pending: bool = state != &"normal" and state != &"anchor"
	var blocked: bool = _persistence_state.is_blocked()
	_apply_button.disabled = not _draft_valid or pending or blocked
	_save_button.disabled = _apply_button.disabled or not is_instance_valid(_custom_board_system)
	_save_pattern_button.disabled = (
		blocked or state == &"select" or not _canvas.has_pattern()
		or not is_instance_valid(_custom_board_system)
	)


func _prepare_pattern_menu() -> void:
	var menu: PopupMenu = _pattern_menu.get_popup()
	menu.clear()
	menu.add_item(tr("BOARD_EDITOR_PATTERN_SELECT"), PatternAction.SELECT)
	menu.add_item(tr("BOARD_EDITOR_PATTERN_REUSE"), PatternAction.REUSE)
	menu.add_item(tr("BOARD_EDITOR_PATTERN_ROTATE"), PatternAction.ROTATE)
	menu.add_item(tr("BOARD_EDITOR_PATTERN_PLACE"), PatternAction.PLACE)
	menu.add_item(tr("BOARD_EDITOR_PATTERN_CANCEL"), PatternAction.CANCEL)
	var empty: bool = not _canvas.has_pattern()
	menu.set_item_disabled(PatternAction.REUSE, empty)
	menu.set_item_disabled(PatternAction.ROTATE, empty)
	menu.set_item_disabled(PatternAction.PLACE, _canvas.pattern_state() != &"ready")


func _refresh_history_buttons() -> void:
	if not is_instance_valid(_history):
		_undo_button.disabled = true
		_redo_button.disabled = true
		return
	_undo_button.disabled = not _history.can_undo()
	_redo_button.disabled = not _history.can_redo()


func _is_reduced_motion_enabled() -> bool:
	var accessibility_value: Object = get_utility(GameAccessibilityUtility)
	if not accessibility_value is GameAccessibilityUtility:
		return false
	var accessibility: GameAccessibilityUtility = accessibility_value
	var state: GameAccessibilityState = accessibility.get_state()
	return is_instance_valid(state) and state.reduced_motion


func _refresh_saved_boards(preferred_id: String = "") -> void:
	_saved_boards.clear()
	if is_instance_valid(_custom_board_system):
		_saved_boards = _custom_board_system.load_custom_boards()
	var items: Array[Dictionary] = []
	var preferred_index: int = -1
	for custom_board: CustomBoardData in _saved_boards:
		var compatible: bool = _topology_template.accepts_topology(custom_board.topology)
		var suffix: String = "" if compatible else tr("BOARD_EDITOR_INCOMPATIBLE_SUFFIX")
		items.append({
			"text": "%s  ·  %s%s" % [custom_board.display_name, custom_board.topology.get_size_label(), suffix],
			"id": items.size(),
			"metadata": custom_board.custom_board_id,
		})
		if custom_board.custom_board_id == preferred_id:
			preferred_index = items.size() - 1
	_library_title_label.text = "%s · %d/%d" % [
		tr("BOARD_EDITOR_LIBRARY_TITLE"),
		_saved_boards.size(),
		CustomBoardCatalogSaveData.MAX_CUSTOM_BOARD_COUNT,
	]
	_library_title_label.tooltip_text = (
		tr("BOARD_EDITOR_CAPACITY_FULL_HINT")
		if _saved_boards.size()
		>= CustomBoardCatalogSaveData.MAX_CUSTOM_BOARD_COUNT
		else ""
	)
	var _written_count: int = GFItemListBinder.write_items(_saved_board_list, items, {
		"text_key": &"text",
		"id_key": &"id",
		"metadata_key": &"metadata",
	})
	_selected_saved_board_id = ""
	if preferred_index >= 0:
		_saved_board_list.select(preferred_index)
		_on_saved_board_selected(preferred_index)
	else:
		_update_saved_board_controls(null)


func _get_selected_saved_board() -> CustomBoardData:
	if _selected_saved_board_id.is_empty():
		return null
	for custom_board: CustomBoardData in _saved_boards:
		if custom_board.custom_board_id == _selected_saved_board_id:
			return custom_board
	return null


func _update_saved_board_controls(custom_board: CustomBoardData) -> void:
	var exists: bool = custom_board != null
	var compatible: bool = exists and _topology_template.accepts_topology(custom_board.topology)
	var persistence_blocked: bool = _persistence_state.is_blocked()
	_use_pattern_button.disabled = not exists or persistence_blocked
	_load_button.disabled = not compatible or persistence_blocked
	_delete_button.disabled = not exists or persistence_blocked
	if not exists:
		_saved_board_detail_label.text = tr("BOARD_EDITOR_LIBRARY_EMPTY")
		return
	_saved_board_detail_label.text = tr("BOARD_EDITOR_LIBRARY_DETAIL") % [
		custom_board.topology.get_size_label(),
		custom_board.topology.get_cell_count(),
		_draft_component_count(custom_board.topology),
	]


func _draft_component_count(topology: BoardTopology) -> int:
	var probe: BoardTopologyDraftModel = BoardTopologyDraftModel.new()
	if not probe.configure(_topology_template, topology):
		return 0
	return probe.get_connected_component_count()


func _update_ui_text() -> void:
	if not is_node_ready():
		return
	_title_label.text = tr("BOARD_EDITOR_TITLE")
	_canvas_hint_label.text = tr("BOARD_EDITOR_CANVAS_HINT")
	_editor_section_button.text = tr("BOARD_EDITOR_SECTION_EDIT")
	_library_section_button.text = tr("BOARD_EDITOR_SECTION_LIBRARY")
	_tool_title_label.text = tr("BOARD_EDITOR_TOOL_TITLE")
	_tool_info_label.text = tr("BOARD_EDITOR_COMPONENT_HINT")
	_brush_button.text = tr("BOARD_EDITOR_TOOL_BRUSH")
	_eraser_button.text = tr("BOARD_EDITOR_TOOL_ERASER")
	_pattern_menu.text = tr("BOARD_EDITOR_PATTERN")
	_save_pattern_button.text = tr("BOARD_EDITOR_PATTERN_SAVE")
	_use_pattern_button.text = tr("BOARD_EDITOR_PATTERN_USE")
	_undo_button.text = tr("BOARD_EDITOR_UNDO")
	_redo_button.text = tr("BOARD_EDITOR_REDO")
	_rectangle_button.text = tr("BOARD_EDITOR_PRESET_RECTANGLE")
	_cross_button.text = tr("BOARD_EDITOR_PRESET_CROSS")
	_normalize_button.text = tr("BOARD_EDITOR_NORMALIZE")
	_clear_button.text = tr("BOARD_EDITOR_CLEAR")
	_library_title_label.text = tr("BOARD_EDITOR_LIBRARY_TITLE")
	_board_name_edit.placeholder_text = tr("BOARD_EDITOR_NAME_PLACEHOLDER")
	_save_button.text = tr("BOARD_EDITOR_SAVE")
	_load_button.text = tr("BOARD_EDITOR_LOAD")
	_delete_button.text = tr("BOARD_EDITOR_DELETE")
	_cancel_button.text = tr("UI_CANCEL")
	_apply_button.text = tr("BOARD_EDITOR_APPLY")
	if is_instance_valid(_draft):
		_refresh_saved_boards(_selected_saved_board_id)
		_refresh_draft_state()


func _get_custom_board_system() -> CustomBoardSystem:
	var system_value: Object = get_system(CustomBoardSystem)
	if system_value is CustomBoardSystem:
		var system: CustomBoardSystem = system_value
		return system
	return null


func _get_input_mapping_utility() -> GFInputMappingUtility:
	var utility_value: Object = get_utility(GFInputMappingUtility)
	if utility_value is GFInputMappingUtility:
		var input_mapping: GFInputMappingUtility = utility_value
		return input_mapping
	return null


func _get_signal_utility() -> GFSignalUtility:
	var utility_value: Object = get_utility(GFSignalUtility)
	if utility_value is GFSignalUtility:
		var signal_utility: GFSignalUtility = utility_value
		return signal_utility
	return null


func _get_save_graph_utility() -> GameSaveGraphUtility:
	var utility_value: Object = get_utility(GameSaveGraphUtility)
	if utility_value is GameSaveGraphUtility:
		var save_graph: GameSaveGraphUtility = utility_value
		return save_graph
	return null


static func _is_row_major_before(left: Vector2i, right: Vector2i) -> bool:
	return left.y < right.y or (left.y == right.y and left.x < right.x)


func _save_topology(topology: BoardTopology) -> void:
	if _persistence_state.is_blocked() or not is_instance_valid(_custom_board_system):
		return
	if topology == null:
		return
	var custom_board: CustomBoardData = CustomBoardData.new()
	custom_board.display_name = _board_name_edit.text
	custom_board.topology = topology
	var operation_token: int = _begin_persistence_operation(
		&"save",
		custom_board.custom_board_id,
		custom_board
	)
	var operation: GameSaveSectionOperation = (
		_custom_board_system.request_save_custom_board(custom_board)
	)
	var result: GameSaveSectionResult = (
		await operation.await_result() if operation != null else null
	)
	if not _finish_persistence_operation(operation_token):
		return
	if result == null:
		_clear_persistence_tracking()
		_saved_board_detail_label.text = (
			tr("BOARD_EDITOR_SAVE_FAILED") % ERR_UNAVAILABLE
		)
		return
	if result.requires_reconciliation():
		await _show_persistence_outcome_unknown(result)
		return
	if not result.is_successful():
		_clear_persistence_tracking()
		_saved_board_detail_label.text = (
			tr("BOARD_EDITOR_SAVE_FAILED") % result.get_error_code()
		)
		return
	_board_name_edit.text = custom_board.display_name
	_refresh_saved_boards(custom_board.custom_board_id)
	_clear_persistence_tracking()


func _begin_persistence_operation(
	action: StringName,
	resource_id: String,
	resource: Resource = null
) -> int:
	var token: int = _persistence_state.begin({
		&"action": action,
		&"resource_id": resource_id,
		&"resource": resource,
	})
	_refresh_draft_state()
	_update_saved_board_controls(_get_selected_saved_board())
	return token


func _finish_persistence_operation(token: int) -> bool:
	if not _persistence_state.finish_request(token, self):
		return false
	_refresh_draft_state()
	_update_saved_board_controls(_get_selected_saved_board())
	return true


func _clear_persistence_tracking() -> void:
	_persistence_state.clear_context()


func _show_persistence_outcome_unknown(
	result: GameSaveSectionResult
) -> void:
	if not _persistence_state.begin_reconciliation(result):
		return
	_refresh_draft_state()
	_update_saved_board_controls(_get_selected_saved_board())
	var last_evidence: Dictionary = {}
	if is_instance_valid(_save_graph):
		last_evidence = _save_graph.get_last_section_reconciliation_evidence()
	if _persistence_state.matches_reconciliation_evidence(last_evidence):
		await _on_section_reconciliation_settled(last_evidence)
	else:
		_saved_board_detail_label.text = tr(
			"BOARD_EDITOR_PERSISTENCE_OUTCOME_UNKNOWN"
		)


# --- 信号处理函数 ---

func _on_draft_changed() -> void:
	var animate_canvas_changes: bool = _animate_next_canvas_change
	_animate_next_canvas_change = false
	_refresh_draft_state(animate_canvas_changes)


func _on_section_reconciliation_settled(evidence: Dictionary) -> void:
	var settlement: Dictionary = _persistence_state.settle_reconciliation(evidence)
	if settlement.is_empty():
		return
	var operation_token: int = GFVariantData.get_option_int(settlement, &"token", 0)
	var context: Dictionary = GFVariantData.get_option_dictionary(
		settlement,
		&"context"
	)
	var action: StringName = GFVariantData.get_option_string_name(context, &"action")
	var resource_id: String = GFVariantData.get_option_string(context, &"resource_id")
	var resource_value: Variant = context.get(&"resource")
	var candidate_persisted: bool = GFVariantData.get_option_bool(
		settlement,
		&"candidate_persisted",
		false
	)
	var memory_rolled_back: bool = GFVariantData.get_option_bool(
		settlement,
		&"memory_rolled_back",
		false
	)
	var frame_wait: Dictionary = await GFAsyncWaitUtility.next_frame({
		"guard_node": self,
	})
	if not GFVariantData.get_option_bool(frame_wait, "completed", false):
		return
	if not _persistence_state.is_current(operation_token, self):
		return
	var preferred_id: String = resource_id if memory_rolled_back else ""
	if (
		action == &"save"
		and candidate_persisted
		and resource_value is CustomBoardData
	):
		var saved_board: CustomBoardData = resource_value
		preferred_id = saved_board.custom_board_id
	_refresh_saved_boards(preferred_id)
	if not _persistence_state.finish_reconciliation(operation_token, self):
		return
	_clear_persistence_tracking()
	_refresh_draft_state()
	_update_saved_board_controls(_get_selected_saved_board())
	if _persistence_state.claim_reconciliation_prompt():
		_saved_board_detail_label.text = (
			tr("BOARD_EDITOR_RECONCILIATION_SUCCEEDED")
			if candidate_persisted
			else tr("BOARD_EDITOR_RECONCILIATION_ROLLED_BACK")
		)


func _on_brush_button_pressed() -> void:
	_canvas.set_brush_active(true)


func _on_eraser_button_pressed() -> void:
	_canvas.set_brush_active(false)


func _on_pattern_action(action: int) -> void:
	match action:
		PatternAction.SELECT:
			_canvas.select_pattern()
		PatternAction.REUSE:
			var _reused: bool = _canvas.use_pattern(_canvas.get_pattern())
		PatternAction.ROTATE:
			_canvas.rotate_pattern()
		PatternAction.PLACE:
			var _placed: bool = _canvas.place_pattern()
		PatternAction.CANCEL:
			_brush_button.set_pressed_no_signal(true)
			_on_brush_button_pressed()


func _on_use_pattern_button_pressed() -> void:
	var selected: CustomBoardData = _get_selected_saved_board()
	if _persistence_state.is_blocked() or selected == null:
		return
	if _canvas.use_pattern(selected.topology.get_active_cells()):
		var layout: BoardEditorResponsiveLayoutController = %BoardEditorResponsiveLayoutController
		layout.show_editor_section()


func _on_canvas_cells_edited(cells: Array[Vector2i], active: bool) -> void:
	await _execute_cells_edit(
		_make_edited_cells(cells, active),
		tr("BOARD_EDITOR_ACTION_DRAW") if active else tr("BOARD_EDITOR_ACTION_ERASE")
	)


func _on_undo_button_pressed() -> void:
	if is_instance_valid(_history):
		_animate_next_canvas_change = true
		var _undone: bool = _history.undo_last()
		_animate_next_canvas_change = false
	_refresh_history_buttons()


func _on_redo_button_pressed() -> void:
	if is_instance_valid(_history):
		_animate_next_canvas_change = true
		var _redone: bool = _history.redo()
		_animate_next_canvas_change = false
	_refresh_history_buttons()


func _on_rectangle_button_pressed() -> void:
	await _execute_cells_edit(_make_default_rectangle_cells(), tr("BOARD_EDITOR_ACTION_RECTANGLE"))


func _on_cross_button_pressed() -> void:
	await _execute_cells_edit(_make_cross_cells(), tr("BOARD_EDITOR_ACTION_CROSS"))


func _on_normalize_button_pressed() -> void:
	await _execute_cells_edit(_draft.get_normalized_cells(), tr("BOARD_EDITOR_ACTION_NORMALIZE"))


func _on_clear_button_pressed() -> void:
	await _execute_cells_edit([], tr("BOARD_EDITOR_ACTION_CLEAR"))


func _on_saved_board_selected(index: int) -> void:
	if _persistence_state.is_blocked():
		return
	if index < 0 or index >= _saved_board_list.item_count:
		return
	_selected_saved_board_id = GFVariantData.to_text(_saved_board_list.get_item_metadata(index))
	_update_saved_board_controls(_get_selected_saved_board())


func _on_saved_board_activated(index: int) -> void:
	if _persistence_state.is_blocked():
		return
	_on_saved_board_selected(index)
	await _on_load_button_pressed()


func _on_save_button_pressed() -> void:
	if is_instance_valid(_draft) and not _save_button.disabled:
		await _save_topology(_draft.create_topology())


func _on_save_pattern_button_pressed() -> void:
	if not _save_pattern_button.disabled:
		await _save_topology(BoardTopology.create_custom(_canvas.get_pattern()))


func _on_load_button_pressed() -> void:
	if _persistence_state.is_blocked():
		return
	var custom_board: CustomBoardData = _get_selected_saved_board()
	if custom_board == null or not _topology_template.accepts_topology(custom_board.topology):
		return
	_board_name_edit.text = custom_board.display_name
	await _execute_cells_edit(custom_board.topology.get_active_cells(), tr("BOARD_EDITOR_ACTION_LOAD"))


func _on_delete_button_pressed() -> void:
	if _persistence_state.is_blocked():
		return
	if not is_instance_valid(_custom_board_system) or _selected_saved_board_id.is_empty():
		return
	var operation_token: int = _begin_persistence_operation(
		&"delete",
		_selected_saved_board_id
	)
	var operation: GameSaveSectionOperation = (
		_custom_board_system.request_delete_custom_board(
			_selected_saved_board_id
		)
	)
	var result: GameSaveSectionResult = (
		await operation.await_result() if operation != null else null
	)
	if not _finish_persistence_operation(operation_token):
		return
	if result == null:
		_clear_persistence_tracking()
		_saved_board_detail_label.text = (
			tr("BOARD_EDITOR_DELETE_FAILED") % ERR_UNAVAILABLE
		)
		return
	if result.requires_reconciliation():
		await _show_persistence_outcome_unknown(result)
		return
	if not result.is_successful():
		_clear_persistence_tracking()
		_saved_board_detail_label.text = (
			tr("BOARD_EDITOR_DELETE_FAILED") % result.get_error_code()
		)
		return
	_refresh_saved_boards()
	_clear_persistence_tracking()


func _on_cancel_button_pressed() -> void:
	var _closed: bool = _close_current_popup_route(ROUTE_ID)


func _on_apply_button_pressed() -> void:
	if _persistence_state.is_blocked():
		return
	if not is_instance_valid(_draft):
		return
	var topology: BoardTopology = _draft.create_topology()
	if topology == null:
		return
	topology_applied.emit(topology)
	var _closed: bool = _close_current_popup_route(ROUTE_ID)
