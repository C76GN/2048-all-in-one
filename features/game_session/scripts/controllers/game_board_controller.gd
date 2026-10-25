## GameBoardController: 负责游戏棋盘的视觉呈现和输入转发。
##
## 它持有 GridModel (逻辑核心)，并根据 Model 的信号更新 Tile 节点的位置和状态。
## 它是棋盘模型的表现层控制器。
class_name GameBoardController
extends GFController


# --- 信号 ---

## 棋盘局部世界包围盒改变后发出，由外层世界视口负责重新聚焦或约束相机。
signal board_geometry_changed(board_rect: Rect2)




# --- 常量 ---

## 预加载方块场景，用于在运行时动态实例化。
const TileScene: PackedScene = preload("res://features/themes/scenes/ui/tiles/tile.tscn")
const _GAME_BOARD_FEEDBACK_UTILITY_SCRIPT: Script = preload("res://features/themes/scripts/utilities/game_board_feedback_utility.gd")
const _GAME_THEME_UTILITY_SCRIPT: Script = preload("res://features/themes/scripts/utilities/game_theme_utility.gd")

## 每个单元格的像素尺寸。
const CELL_SIZE: int = 100

## 单元格之间的间距。
const SPACING: int = 15

## 棋盘背景的内边距。
const BOARD_PADDING: int = 15

## 棋盘画布的稳定层级契约：底板 < 空格 < 方块。
const BOARD_BACKGROUND_Z_INDEX: int = 0
const GRID_CELL_Z_INDEX: int = 1
const TILE_Z_INDEX: int = 2

## 用于让旧动画回调识别节点是否已被复用。
const RELEASE_TOKEN_META: StringName = &"_board_animation_release_token"

const _LOG_TAG: String = "GameBoardController"
const _BOARD_INTRO_INITIAL_DELAY: float = 0.14
const _BOARD_INTRO_DURATION: float = 0.20
const _BOARD_INTRO_CELL_STAGGER: float = 0.014
const _BOARD_INTRO_TILE_PHASE_DELAY: float = 0.10
const _BOARD_INTRO_TILE_STAGGER: float = 0.024
const _BOARD_INTRO_TILE_DURATION: float = 0.22
const _BOARD_INTRO_TILE_START_SCALE: float = 0.74
const _BOARD_INTRO_TILE_PEAK_SCALE: float = 1.04
const _BOARD_INTRO_MAX_STAGGER_WINDOW: float = 0.26
const _BOARD_INTRO_FIRST_PIECE_ALPHA: float = 0.38
const _BOARD_INTRO_MAX_ANIMATED_CELL_COUNT: int = 256
const _CULL_MARGIN_CELLS: int = 2
const _MIN_PROJECTED_CELL_DETAIL_SIZE: float = 12.0
## 玩家可达的持久化/自定义棋盘契约最多 256 格。表现层只为这一有界窗口
## 分配 Control 节点；更大的通用拓扑必须先采用分块或自绘渲染。
const _MAX_VISIBLE_NODE_COUNT: int = 256
const _POOL_PREWARM_BATCH_SIZE: int = 16


# --- 导出变量 ---

## 用于生成棋盘背景格子的场景文件。
@export var grid_cell_scene: PackedScene = preload("res://features/themes/scenes/ui/board/board_grid_cell.tscn")


# --- 公共变量 ---

## 逻辑模型引用。
var model: GridModel

## 外部注入的配色方案字典。
var color_schemes: Dictionary

## 外部注入的棋盘与背景主题。
var board_theme: BoardTheme

## 外部注入的方块身份视觉目录。
var tile_visual_theme: TileVisualTheme

## 承接当前主题背景操作反馈的全屏节点。
var game_background: ColorRect


# --- 私有变量 ---

## 逻辑数据到视觉节点的映射字典 { TileState: Tile }
var _visual_map: Dictionary = {}

## 当前可见背景格映射 { Vector2i: Control }。
var _grid_cell_map: Dictionary = {}

## 外层世界视口换算后的棋盘局部可见矩形。
var _visible_world_rect: Rect2 = Rect2()

var _has_visible_world_rect: bool = false
var _world_view_scale: float = 1.0
var _logical_board_size: Vector2 = Vector2.ZERO
var _is_rebuilding_visuals: bool = false

var _log: GFLogUtility
var _pool: GFObjectPoolUtility
## 本控制器持有每次借用的 Lease；裸节点仅作为表现索引。
var _node_leases: Dictionary[int, GFObjectPoolLease] = {}
var _visual_revision: int = 0
var _visual_sync_running: bool = false
var _visual_sync_pending: bool = false
var _visual_sync_snap_pending: bool = false
var _animation_preparation_running: bool = false
var _pending_animation_payloads: Array = []
var _animation_utility: GameBoardAnimationUtility
var _ui_motion_utility: GameUiMotionUtility

## 标记是否已完成清理。
var _is_cleaned_up: bool = false

## 棋盘扩展动画版本号，用于丢弃旧 Tween 的延迟回调。
var _expansion_token: int = 0

## 当前棋盘扩展 Tween；连续扩建或场景退出时由本控制器显式终止。
var _expansion_tween: Tween

var _setup_generation: int = 0
var _initial_reveal_pending: bool = false
var _reveal_worker_running: bool = false
var _pending_reveal_cells: Array[Vector2i] = []
var _pending_reveal_generation: int = 0


# --- @onready 变量 (节点引用) ---

@onready var board_background: Panel = %BoardBackground
@onready var board_container: Node2D = %BoardContainer
@onready var board_feedback_root: Node2D = %BoardFeedbackRoot
@onready var board_feedback_canvas: BoardFeedbackCanvas = %BoardFeedbackCanvas
@onready var board_motion_backdrop: BoardMotionBackdrop = %BoardMotionBackdrop


# --- Godot 生命周期方法 ---

func _ready() -> void:
	model = _get_grid_model()
	_log = _get_log_utility()
	_pool = _get_object_pool_utility()
	_animation_utility = _get_board_animation_utility()
	_ui_motion_utility = _get_ui_motion_utility()
	if not _has_required_dependencies():
		return
	board_background.z_index = BOARD_BACKGROUND_Z_INDEX
	var _board_bound: bool = _animation_utility.bind_board(self)
	
	# --- 注册 GF 事件监听 ---
	register_simple_event(EventNames.BOARD_ANIMATION_REQUESTED, GFEventListener.from_method(self, &"_on_board_animation_requested", 1))
	register_simple_event(EventNames.BOARD_UNDO_ANIMATION_REQUESTED, GFEventListener.from_method(self, &"_on_board_undo_animation_requested", 1))
	register_simple_event(EventNames.BOARD_REFRESH_REQUESTED, GFEventListener.from_method(self, &"_on_board_refresh_requested", 1))
	register_simple_event(EventNames.SCENE_WILL_CHANGE, GFEventListener.from_method(self, &"_on_scene_will_change", 1))
	register_simple_event(EventNames.BOARD_LIVE_EXPAND_REQUESTED, GFEventListener.from_method(self, &"_on_board_live_expand_requested", 1))


func _notification(what: int) -> void:
	super._notification(what)
	if what == NOTIFICATION_PREDELETE and not _is_cleaned_up:
		# 父场景被 queue_free 时，子棋盘自身未必带 queued-for-deletion 标记；
		# 此时依赖作用域可能已经释放，仅断开项目侧引用，不再调用队列系统。
		_cleanup_runtime_bindings_after_tree_exit(false)


func _exit_tree() -> void:
	# BoardWorld 会在首帧挂到 GFSpatialCanvasContent。reparent 也会触发
	# _exit_tree；仅临时离树延后一帧复核，明确删除仍同步释放运行时绑定。
	if is_queued_for_deletion():
		_cleanup_runtime_bindings_after_tree_exit(_can_stop_runtime_actions())
	else:
		call_deferred(&"_cleanup_after_tree_exit")
	super._exit_tree()


# --- 公共方法 ---

## 设置并同步棋盘视觉。
## @param p_color_schemes: 配色方案字典。
## @param p_board_theme: 棋盘主题。
## @param p_tile_visual_theme: 当前游戏主题的方块视觉目录。
## @param p_game_background: 承接方向性 shader 反馈的全屏背景。
func setup(
	p_color_schemes: Dictionary,
	p_board_theme: BoardTheme,
	p_tile_visual_theme: TileVisualTheme,
	p_game_background: ColorRect
) -> void:
	cancel_pending_visual_preparation()
	# 清理上一局遗留的方块节点和映射，防止幽灵方块
	var old_tile_count: int = 0
	for child: Node in board_container.get_children():
		if child is Tile:
			var old_tile: Tile = child
			old_tile_count += 1
			_release_visual_tile(old_tile)
	
	if _log:
		_log.debug(
			_LOG_TAG,
			"初始化棋盘前已回收旧方块: tiles=%d, visual_map=%d" % [old_tile_count, _visual_map.size()]
		)
	
	_visual_map.clear()
	_clear_grid_cells()
	self.color_schemes = p_color_schemes
	self.board_theme = p_board_theme
	self.tile_visual_theme = p_tile_visual_theme
	self.game_background = p_game_background
	if is_instance_valid(board_feedback_canvas):
		board_feedback_canvas.reset_feedback()
	if is_instance_valid(board_motion_backdrop):
		board_motion_backdrop.reset_feedback()

	# GridModel 的逻辑初始化由 GameInitSystem 完成。首轮可见节点先在隐藏状态下
	# 通过 GF 对象池分批预热与异步借用，再一次性同步并揭示，避免冷实例化空窗和半成品闪烁。
	_setup_generation += 1
	var setup_generation: int = _setup_generation
	_initial_reveal_pending = true
	if is_instance_valid(board_background):
		board_background.modulate.a = 0.0
	if is_instance_valid(board_container):
		board_container.modulate.a = 0.0
	_update_board_layout()
	_queue_visible_region_reveal(
		_get_visible_cells(),
		setup_generation
	)


## 返回棋盘在自身局部世界中的完整包围盒。
func get_board_world_rect() -> Rect2:
	return Rect2(Vector2.ZERO, _logical_board_size)


## 更新外层视口当前可见的棋盘局部矩形，并窗口化背景格与方块节点。
## @param visible_world_rect: 棋盘自身局部坐标中的可见矩形。
## @param world_view_scale: 棋盘局部单位到屏幕像素的当前缩放。
func set_visible_world_rect(
	visible_world_rect: Rect2,
	world_view_scale: float
) -> void:
	_visible_world_rect = visible_world_rect
	_world_view_scale = maxf(world_view_scale, 0.0001)
	_has_visible_world_rect = true
	@warning_ignore("missing_await")
	_sync_visible_region()


## 在动画或模型事务结束后按当前可见区域重建窗口化节点集。
func sync_visible_region() -> void:
	@warning_ignore("missing_await")
	_sync_visible_region()


## 输入策略同时观察节点准备与 Tween，避免异步借用期间误判棋盘空闲。
func is_preparing_visuals() -> bool:
	return (
		_initial_reveal_pending
		or _visual_sync_running
		or _animation_preparation_running
		or _is_rebuilding_visuals
	)


## 使旧借用结果失效；成功但过期的 Lease 由借用入口立即归还。
func cancel_pending_visual_preparation() -> void:
	_visual_revision += 1
	_pending_animation_payloads.clear()
	_visual_sync_pending = false
	_is_rebuilding_visuals = false
	for lease: GFObjectPoolLease in _node_leases.values():
		var node: Node = lease.get_node()
		if node is Tile:
			var tile: Tile = node
			if (
				tile.has_meta(RELEASE_TOKEN_META)
				and tile.get_meta(RELEASE_TOKEN_META) is RefCounted
			):
				# 已移出视觉映射的撤回退场节点不能依赖被取消 Tween 的 finished。
				_release_visual_tile(tile)
			else:
				tile.reset_animation_state()


## 取消旧动画后原地校准可见方块，不经过整盘释放与重新获取。
##
## 该入口只用于实时输入重定向：模型已经提交，表现节点需要立即吸附到模型事实。
func snap_visuals_to_model_state() -> void:
	cancel_pending_visual_preparation()
	if not is_instance_valid(model) or not is_instance_valid(model.topology):
		return
	# 已有节点立即吸附；缺失节点经异步 Lease 正常补齐。
	var visible_cells: Array[Vector2i] = _get_visible_cells()
	for tile_data_value: Variant in _visual_map.keys():
		if not tile_data_value is TileState:
			continue
		var tile_data: TileState = tile_data_value
		var tile: Tile = _get_visual_tile(tile_data)
		var cell: Vector2i = _find_tile_cell_in_visible_cells(tile_data, visible_cells)
		if is_instance_valid(tile) and cell.x >= 0:
			_apply_visual_tile_state(tile, tile_data)
			tile.position = _grid_to_pixel_center(cell)
	@warning_ignore("missing_await")
	_sync_visible_region(true)


## 清理所有视觉方块节点并重置映射表，通常在撤回动画启动前调用。
func clear_visual_tiles() -> void:
	cancel_pending_visual_preparation()
	for child: Node in board_container.get_children():
		if child is Tile:
			var tile_child: Tile = child
			_release_visual_tile(tile_child)
	
	_visual_map.clear()
	if _log:
		_log.debug(_LOG_TAG, "已回收所有视觉方块并清空映射。")


## 供棋盘动画 Action 归还已离场的视觉方块，避免 Action 直接依赖对象池实现细节。
## @param tile: 要释放或回收到对象池的视觉方块节点。
func release_visual_tile(tile: Tile) -> void:
	_release_visual_tile(tile)


## 在指定方块位置播放棋盘反馈特效。
## @param tile: 作为反馈定位来源的视觉方块。
## @param feedback_type: 反馈类型，如 merge、spawn、transform。
## @param label_text: 可选浮动文字。
## @param play_sound: false 时仅播放局部视觉反馈，由 TurnResult 统一发布主音频事件。
func play_tile_feedback(
	tile: Tile,
	feedback_type: StringName,
	label_text: String = "",
	play_sound: bool = true
) -> void:
	if not is_instance_valid(tile) or not is_instance_valid(board_container):
		return

	var feedback_utility: GameBoardFeedbackUtility = _get_board_feedback_utility()
	if is_instance_valid(feedback_utility) and is_instance_valid(board_feedback_canvas):
		var _feedback_count: int = feedback_utility.play_feedback(
			board_feedback_canvas,
			board_feedback_canvas.to_local(tile.global_position),
			feedback_type,
			label_text,
			tile.get_feedback_color()
		)

	if play_sound:
		_play_tile_feedback_sound(feedback_type)


## 为一次有效操作播放统一的方向冲量、GF 震动、边缘碎片和背景响应。
## @param turn_result: 已提交的唯一强类型回合结果。
func play_turn_feedback(turn_result: TurnResult) -> void:
	if not is_instance_valid(turn_result):
		return
	var theme_utility: GameThemeUtility = _get_theme_utility()
	if is_instance_valid(theme_utility):
		theme_utility.play_turn_sound(turn_result)
	var feedback_utility: GameBoardFeedbackUtility = _get_board_feedback_utility()
	if (
		not is_instance_valid(feedback_utility)
		or not is_instance_valid(board_feedback_root)
		or not is_instance_valid(board_feedback_canvas)
	):
		return
	var tier: GameBoardFeedbackUtility.FeedbackTier = feedback_utility.classify_turn(
		turn_result.merges.size(),
		turn_result.max_merge_value,
		turn_result.score_delta
	)
	var accent_color: Color = (
		board_theme.board_highlight_color
		if is_instance_valid(board_theme)
		else Color.WHITE
	)
	var centered_rect: Rect2 = Rect2(-_logical_board_size * 0.5, _logical_board_size)
	var _created_count: int = feedback_utility.play_turn_feedback(
		board_feedback_root,
		board_feedback_canvas,
		game_background,
		turn_result.direction,
		tier,
		centered_rect,
		accent_color,
		board_motion_backdrop
	)


## 从快照恢复。
## @param snapshot: 包含棋盘状态的字典。
func restore_from_snapshot(snapshot: Dictionary) -> void:
	var _restore_tweens: Array[Tween] = await _restore_from_snapshot(snapshot, {})


## 从快照恢复，并从撤回前的位置播放非阻塞过渡。
## @param snapshot: 包含棋盘状态的字典。
## @param reverse_target_map: 原始位置到撤回前位置的映射。
## @param motion_profile: 当前主题提供的方块动效节拍。
## @param feedback_budget: 当前无障碍反馈预算快照。
## @return: 本次恢复启动的全部 Tween，由 GF ActionQueue 跟踪完成状态。
func restore_from_snapshot_with_reverse_animation(
	snapshot: Dictionary,
	reverse_target_map: Dictionary,
	motion_profile: GameTileMotionProfile = null,
	feedback_budget: GameFeedbackBudget = null
) -> Array[Tween]:
	return await _restore_from_snapshot(
		snapshot,
		reverse_target_map,
		motion_profile,
		feedback_budget
	)


# --- 私有/辅助方法 ---

## 游戏中扩建棋盘。
## @param new_size: 新的棋盘尺寸。
func _live_expand(new_size: int) -> void:
	if not model or not is_instance_valid(model.topology) or not model.topology.is_rectangle():
		return
	var bounds_size: Vector2i = model.get_bounds_size()
	if bounds_size.x != bounds_size.y:
		return
	var old_size: int = bounds_size.x
	if new_size <= old_size:
		return

	var next_topology: BoardTopology = BoardTopology.create_rectangle(Vector2i(new_size, new_size))
	if not model.replace_topology(next_topology):
		return
	@warning_ignore("missing_await")
	_animate_expansion(old_size, new_size)
	send_simple_event(EventNames.BOARD_RESIZED, new_size)


func _restore_from_snapshot(
	snapshot: Dictionary,
	reverse_target_map: Dictionary,
	motion_profile: GameTileMotionProfile = null,
	feedback_budget: GameFeedbackBudget = null
) -> Array[Tween]:
	cancel_pending_visual_preparation()
	var revision: int = _visual_revision
	_is_rebuilding_visuals = true
	var animation_tweens: Array[Tween] = []
	var current_tiles: Array[Tile] = []
	for child: Node in board_container.get_children():
		# release 已撤销使用权，但安全点离树可能尚未发生。
		if child is Tile and _has_node_lease(child):
			var tile_child: Tile = child
			current_tiles.append(tile_child)

	if reverse_target_map.is_empty():
		for tile: Tile in current_tiles:
			_release_visual_tile(tile)
	else:
		var reverse_start_tiles: Dictionary = _build_reverse_start_tiles_map(snapshot, reverse_target_map)
		for tile: Tile in current_tiles:
			if _should_animate_undo_despawn(tile, reverse_start_tiles):
				var despawn_tween: Tween = _animate_release_visual_tile(
					tile,
					motion_profile,
					feedback_budget
				)
				if is_instance_valid(despawn_tween) and despawn_tween.is_valid():
					animation_tweens.append(despawn_tween)
			else:
				_release_visual_tile(tile)

	_visual_map.clear()

	if not model:
		_is_rebuilding_visuals = false
		return animation_tweens
	_update_board_layout()
	var visible_cells: Array[Vector2i] = _get_visible_cells()
	await _sync_grid_cells(visible_cells)
	if not _is_visual_revision_current(revision):
		return animation_tweens
	var visible_cell_lookup: Dictionary = {}
	for visible_cell: Vector2i in visible_cells:
		visible_cell_lookup[visible_cell] = true

	var completions: Array[GFAsyncCompletion] = []
	var restored_tiles: Array[Dictionary] = []
	var tiles_data: Array = GFVariantData.to_array(snapshot.get(&"tiles", snapshot.get("tiles", [])))
	for raw_tile_data_snapshot: Variant in tiles_data:
		if not raw_tile_data_snapshot is Dictionary:
			continue
		var tile_data_snapshot: Dictionary = raw_tile_data_snapshot
		var pos: Vector2i = _get_vector2i(tile_data_snapshot, &"pos", Vector2i.ZERO)
		if not model.is_active_cell(pos):
			continue
		var key: String = "%d,%d" % [pos.x, pos.y]
		var start_grid_pos: Vector2i = _get_vector2i(reverse_target_map, StringName(key), pos)
		if not visible_cell_lookup.has(pos) and not visible_cell_lookup.has(start_grid_pos):
			continue

		var tile_data: TileState = _get_model_tile_data(pos)
		if tile_data == null:
			if _log:
				_log.error(_LOG_TAG, "模型缺少快照位置 %s 对应的 TileState。" % pos)
			continue

		var completion: GFAsyncCompletion = GFAsyncCompletion.new()
		completions.append(completion)
		restored_tiles.append({&"tile_data": tile_data, &"pos": pos, &"start": start_grid_pos})
		@warning_ignore("missing_await")
		_prepare_visual_tile(tile_data, pos, start_grid_pos, revision, completion)
	await _wait_for_visual_preparations(completions)
	if not _is_visual_revision_current(revision):
		return animation_tweens
	for restored: Dictionary in restored_tiles:
		var tile_data: TileState = restored[&"tile_data"]
		var pos: Vector2i = restored[&"pos"]
		var start_grid_pos: Vector2i = restored[&"start"]
		var new_tile: Tile = _get_visual_tile(tile_data)
		if not is_instance_valid(new_tile):
			continue
		if start_grid_pos != pos:
			var move_tween: Tween = new_tile.animate_move(
				_grid_to_pixel_center(pos),
				motion_profile,
				feedback_budget
			)
			if is_instance_valid(move_tween) and move_tween.is_valid():
				animation_tweens.append(move_tween)

	_is_rebuilding_visuals = false
	return animation_tweens


func _cleanup_listeners() -> void:
	if _is_cleaned_up:
		return
	_is_cleaned_up = true
	cancel_pending_visual_preparation()
	_release_all_node_leases()
	_setup_generation += 1
	_pending_reveal_cells.clear()
	_pending_reveal_generation = 0
	_initial_reveal_pending = false
	_cancel_expansion_animation()
	var architecture: GFArchitecture = get_architecture_or_null()
	if architecture != null:
		architecture.unregister_owner_events(self)
	if _log:
		_log.debug(_LOG_TAG, "已清理 GF 事件监听。")


func _cleanup_after_tree_exit() -> void:
	if is_inside_tree() or _is_cleaned_up:
		return
	_cleanup_runtime_bindings_after_tree_exit(_can_stop_runtime_actions())


func _cleanup_runtime_bindings_after_tree_exit(stop_actions: bool) -> void:
	if is_instance_valid(_animation_utility):
		_animation_utility.unbind_board(self, stop_actions)
	_cleanup_listeners()


func _can_stop_runtime_actions() -> bool:
	var architecture: GFArchitecture = get_architecture_or_null()
	return (
		architecture != null
		and not architecture.is_disposing()
		and not architecture.is_disposed()
	)


func _get_grid_model() -> GridModel:
	var model_value: Object = get_model(GridModel)
	if model_value is GridModel:
		var grid_model: GridModel = model_value
		return grid_model
	return null


func _get_log_utility() -> GFLogUtility:
	var utility_value: Object = get_utility(GFLogUtility)
	if utility_value is GFLogUtility:
		var log_utility: GFLogUtility = utility_value
		return log_utility
	return null


func _get_object_pool_utility() -> GFObjectPoolUtility:
	var utility_value: Object = get_utility(GFObjectPoolUtility)
	if utility_value is GFObjectPoolUtility:
		var pool_utility: GFObjectPoolUtility = utility_value
		return pool_utility
	return null


func _get_board_animation_utility() -> GameBoardAnimationUtility:
	var utility_value: Object = get_utility(GameBoardAnimationUtility)
	if utility_value is GameBoardAnimationUtility:
		var animation_utility: GameBoardAnimationUtility = utility_value
		return animation_utility
	return null


func _get_ui_motion_utility() -> GameUiMotionUtility:
	var utility_value: Object = get_utility(GameUiMotionUtility)
	if utility_value is GameUiMotionUtility:
		var motion_utility: GameUiMotionUtility = utility_value
		return motion_utility
	return null


func _has_required_dependencies() -> bool:
	var missing: PackedStringArray = PackedStringArray()
	if not is_instance_valid(model):
		var _model_appended: bool = missing.append("GridModel")
	if not is_instance_valid(_pool):
		var _pool_appended: bool = missing.append("GFObjectPoolUtility")
	if not is_instance_valid(_animation_utility):
		var _queue_appended: bool = missing.append("GameBoardAnimationUtility")
	if missing.is_empty():
		return true
	push_error("[GameBoardController] 缺少必需架构依赖：%s。" % ", ".join(missing))
	return false


func _get_board_feedback_utility() -> GameBoardFeedbackUtility:
	var utility_value: Object = get_utility(_GAME_BOARD_FEEDBACK_UTILITY_SCRIPT)
	if utility_value is GameBoardFeedbackUtility:
		var feedback_utility: GameBoardFeedbackUtility = utility_value
		return feedback_utility
	return null


func _get_theme_utility() -> GameThemeUtility:
	var utility_value: Object = get_utility(_GAME_THEME_UTILITY_SCRIPT)
	if utility_value is GameThemeUtility:
		var theme_utility: GameThemeUtility = utility_value
		return theme_utility
	return null


func _create_visual_tile(tile_data: TileState) -> Tile:
	if tile_data == null:
		return null
	var new_tile: Tile = await _acquire_visual_tile()
	if not is_instance_valid(new_tile):
		return null

	_apply_visual_tile_state(new_tile, tile_data, true)
	return new_tile


func _apply_visual_tile_state(
	tile: Tile,
	tile_data: TileState,
	force_setup: bool = false
) -> void:
	if not is_instance_valid(tile) or tile_data == null:
		return
	tile.reset_animation_state()
	tile.z_index = TILE_Z_INDEX
	tile.set_meta(RELEASE_TOKEN_META, 0)
	var presentation: Dictionary = _get_tile_presentation_descriptor(tile_data)
	var family_id: StringName = GFVariantData.get_option_string_name(
		presentation,
		&"visual_family_id"
	)
	var layer_ids: Array[StringName] = _get_string_name_array(
		presentation,
		&"visual_layer_ids"
	)
	var visual_style: TileVisualFamilyStyle = _get_tile_visual_style(family_id)
	if (
		not force_setup
		and tile.value == tile_data.value
		and tile.definition_id == tile_data.definition_id
		and tile.visual_family_id == family_id
		and tile.visual_layer_ids == layer_ids
		and tile.visual_style == visual_style
	):
		return
	var colors: Dictionary = _get_tile_colors(tile_data.value, tile_data.definition_id)
	tile.setup(
		tile_data.value,
		tile_data.definition_id,
		_get_color(colors, &"bg", Color.WHITE),
		_get_color(colors, &"font", Color.BLACK),
		family_id,
		layer_ids,
		visual_style
	)


func _get_tile_presentation_descriptor(tile_data: TileState) -> Dictionary:
	if tile_data == null or not is_instance_valid(model) or model.interaction_rule == null:
		return {}
	var definition: TileDefinition = model.interaction_rule.get_tile_definition(tile_data.definition_id)
	if definition == null:
		return {}
	return definition.get_presentation_descriptor(tile_data.capability_recipe_ids)


func _get_tile_visual_style(family_id: StringName) -> TileVisualFamilyStyle:
	if not is_instance_valid(tile_visual_theme):
		return null
	return tile_visual_theme.get_family_style(family_id)


func _is_visual_revision_current(revision: int) -> bool:
	return revision == _visual_revision and not _is_cleaned_up and is_inside_tree()


func _has_node_lease(node: Node) -> bool:
	if not is_instance_valid(node):
		return false
	var lease: GFObjectPoolLease = _get_node_lease(node)
	return lease != null and lease.get_node() == node


func _get_node_lease(node: Node) -> GFObjectPoolLease:
	if not is_instance_valid(node):
		return null
	var lease_value: Variant = _node_leases.get(node.get_instance_id())
	if lease_value is GFObjectPoolLease:
		var lease: GFObjectPoolLease = lease_value
		return lease
	return null


func _acquire_node_lease(scene: PackedScene) -> Node:
	if not is_instance_valid(_pool) or not is_instance_valid(board_container):
		return null
	var revision: int = _visual_revision
	var result: GFObjectPoolAcquireResult = await _pool.acquire(
		scene,
		board_container,
		self
	)
	if not result.is_successful():
		return null
	var lease: GFObjectPoolLease = result.get_lease()
	var node: Node = lease.get_node()
	if not _is_visual_revision_current(revision) or not is_instance_valid(node):
		var _stale_released: bool = lease.release()
		return null
	_node_leases[node.get_instance_id()] = lease
	return node


func _release_node_lease(node: Node) -> void:
	if not is_instance_valid(node):
		return
	var node_id: int = node.get_instance_id()
	var lease: GFObjectPoolLease = _get_node_lease(node)
	if lease == null:
		return
	var _erased: bool = _node_leases.erase(node_id)
	var _released: bool = lease.release()


func _release_all_node_leases() -> void:
	for lease: GFObjectPoolLease in _node_leases.values():
		var node: Node = lease.get_node()
		if node is Tile:
			var tile: Tile = node
			tile.reset_animation_state()
			tile.visible = false
		elif node is Control:
			var cell: Control = node
			_kill_grid_cell_intro_tween(cell)
			cell.visible = false
		var _released: bool = lease.release()
	_node_leases.clear()
	_visual_map.clear()
	_grid_cell_map.clear()


func _acquire_visual_tile() -> Tile:
	var tile_node: Node = await _acquire_node_lease(TileScene)
	if tile_node is Tile:
		var tile: Tile = tile_node
		tile.visible = true
		return tile
	if is_instance_valid(tile_node):
		push_error("[GameBoardController] 方块场景必须实例化为 Tile。")
		_release_node_lease(tile_node)
	return null


func _release_visual_tile(tile: Tile) -> void:
	if not is_instance_valid(tile):
		return
	var lease: GFObjectPoolLease = _get_node_lease(tile)
	if lease == null or lease.get_node() != tile:
		return
	tile.reset_animation_state()
	tile.set_meta(RELEASE_TOKEN_META, 0)
	tile.visible = false
	_release_node_lease(tile)


func _animate_release_visual_tile(
	tile: Tile,
	motion_profile: GameTileMotionProfile = null,
	feedback_budget: GameFeedbackBudget = null
) -> Tween:
	if not is_instance_valid(tile):
		return null

	var release_token: RefCounted = RefCounted.new()
	tile.set_meta(RELEASE_TOKEN_META, release_token)
	tile.move_to_front()

	var despawn_tween: Tween = tile.animate_despawn(motion_profile, feedback_budget)
	if is_instance_valid(despawn_tween) and despawn_tween.is_valid():
		var _release_connected: int = despawn_tween.finished.connect(
			_release_visual_tile_if_valid.bind(tile, release_token)
		)
		return despawn_tween
	else:
		_release_visual_tile_if_valid(tile, release_token)
	return null


func _release_visual_tile_if_valid(tile: Tile, release_token: RefCounted) -> void:
	if not is_instance_valid(tile):
		return
	if not tile.has_meta(RELEASE_TOKEN_META):
		return
	if tile.get_meta(RELEASE_TOKEN_META) != release_token:
		return

	_release_visual_tile(tile)


func _build_reverse_start_tiles_map(snapshot: Dictionary, reverse_target_map: Dictionary) -> Dictionary:
	var reverse_start_tiles: Dictionary = {}
	var tiles_data: Array = GFVariantData.to_array(snapshot.get(&"tiles", snapshot.get("tiles", [])))

	for raw_tile_data_snapshot: Variant in tiles_data:
		if not raw_tile_data_snapshot is Dictionary:
			continue
		var tile_data_snapshot: Dictionary = raw_tile_data_snapshot
		var pos: Vector2i = _get_vector2i(tile_data_snapshot, &"pos", Vector2i.ZERO)
		if not is_instance_valid(model) or not model.is_active_cell(pos):
			continue

		var value: int = _get_int(tile_data_snapshot, &"value", 0)
		var definition_id: StringName = GFVariantData.get_option_string_name(
			tile_data_snapshot,
			&"definition_id"
		)
		var pos_key: String = "%d,%d" % [pos.x, pos.y]
		var start_grid_pos: Vector2i = _get_vector2i(reverse_target_map, StringName(pos_key), pos)
		var start_key: String = "%d,%d" % [start_grid_pos.x, start_grid_pos.y]

		if not reverse_start_tiles.has(start_key):
			reverse_start_tiles[start_key] = []

		var start_tile_entries: Array = GFVariantData.to_array(reverse_start_tiles[start_key])
		start_tile_entries.append({
			&"value": value,
			&"definition_id": definition_id,
		})
		reverse_start_tiles[start_key] = start_tile_entries

	return reverse_start_tiles


func _should_animate_undo_despawn(tile: Tile, reverse_start_tiles: Dictionary) -> bool:
	if not is_instance_valid(tile):
		return false

	var current_grid_pos: Vector2i = _pixel_center_to_grid(tile.position)
	var current_key: String = "%d,%d" % [current_grid_pos.x, current_grid_pos.y]
	var candidates: Array = GFVariantData.to_array(reverse_start_tiles.get(current_key, []))

	if candidates.size() != 1:
		return true

	var candidate: Dictionary = GFVariantData.to_dictionary(candidates[0])
	return (
		candidate.get(&"value", 0) != tile.value
		or GFVariantData.get_option_string_name(candidate, &"definition_id") != tile.definition_id
	)


func _get_model_tile_data(grid_pos: Vector2i) -> TileState:
	if not is_instance_valid(model):
		return null
	return model.get_tile(grid_pos)


func _get_tile_colors(value: int, definition_id: StringName) -> Dictionary:
	var bg_color: Color = Color.WHITE
	var font_color: Color = Color.BLACK
	
	if not model or not model.interaction_rule:
		return {"bg": bg_color, "font": font_color}
		
	var scheme_index: int = model.interaction_rule.get_color_scheme_index(value, definition_id)
		
	var current_scheme: TileColorScheme = _get_tile_color_scheme(scheme_index)
	if is_instance_valid(current_scheme) and not current_scheme.styles.is_empty():
		var level: int = model.interaction_rule.get_level_by_value(value)
		if level >= current_scheme.styles.size():
			level = current_scheme.styles.size() - 1
		var current_style: TileLevelStyle = _get_tile_level_style(current_scheme, level)
		if is_instance_valid(current_style):
			bg_color = current_style.background_color
			font_color = current_style.font_color
			
	return {"bg": bg_color, "font": font_color}


func _get_tile_color_scheme(scheme_index: int) -> TileColorScheme:
	var scheme_value: Variant = color_schemes.get(scheme_index)
	if scheme_value is TileColorScheme:
		var scheme: TileColorScheme = scheme_value
		return scheme
	return null


func _get_tile_level_style(scheme: TileColorScheme, level: int) -> TileLevelStyle:
	if not is_instance_valid(scheme) or level < 0 or level >= scheme.styles.size():
		return null

	return scheme.styles[level]


## 更新棋盘自身的稳定局部世界尺寸；外层视口独占缩放和平移。
func _update_board_layout() -> void:
	if not is_instance_valid(model):
		return
	var board_size: Vector2i = model.get_bounds_size()
	if board_size.x <= 0 or board_size.y <= 0:
		return
	var grid_area_size: Vector2 = Vector2(
		board_size.x * CELL_SIZE + (board_size.x - 1) * SPACING,
		board_size.y * CELL_SIZE + (board_size.y - 1) * SPACING
	)
	_logical_board_size = grid_area_size + Vector2.ONE * BOARD_PADDING * 2.0
	var board_control: Control = _get_host_control()
	if is_instance_valid(board_control):
		board_control.size = _logical_board_size
		board_control.position = -_logical_board_size * 0.5
	if is_instance_valid(board_feedback_root):
		board_feedback_root.position = _logical_board_size * 0.5
		board_feedback_root.rotation = 0.0
		board_feedback_root.scale = Vector2.ONE
		board_feedback_root.skew = 0.0
		board_feedback_root.set_meta(&"feedback_base_position", board_feedback_root.position)
	if is_instance_valid(board_motion_backdrop):
		board_motion_backdrop.set_board_size(_logical_board_size)

	if is_instance_valid(board_theme):
		_apply_board_background_style()

	board_background.position = Vector2.ZERO
	board_background.size = _logical_board_size
	board_container.position = Vector2.ONE * BOARD_PADDING
	board_container.scale = Vector2.ONE
	board_geometry_changed.emit(get_board_world_rect())


func _apply_board_background_style() -> void:
	var panel_style: StyleBoxFlat = _duplicate_flat_panel_style(board_background)
	if not is_instance_valid(panel_style):
		return

	# 游戏局内不再绘制一整块棋盘面板；间隙直接露出纸面，
	# 让每个空格和有效方块成为独立的纸片单元。BoardBackground 保留为
	# 生命周期/层级锚点，预览场景仍可自行使用 BoardTheme 的纸色底板。
	panel_style.bg_color = Color.TRANSPARENT
	panel_style.border_color = Color.TRANSPARENT
	panel_style.set_border_width_all(0)
	panel_style.set_corner_radius_all(0)
	panel_style.shadow_color = Color.TRANSPARENT
	panel_style.shadow_size = 0
	panel_style.shadow_offset = Vector2.ZERO
	board_background.add_theme_stylebox_override("panel", panel_style)


func _sync_visible_region(snap_existing: bool = false) -> void:
	_visual_sync_pending = true
	_visual_sync_snap_pending = _visual_sync_snap_pending or snap_existing
	if _initial_reveal_pending or _visual_sync_running or _is_rebuilding_visuals:
		return
	_visual_sync_running = true
	while _visual_sync_pending and not _is_cleaned_up:
		_visual_sync_pending = false
		var should_snap: bool = _visual_sync_snap_pending
		_visual_sync_snap_pending = false
		if not is_instance_valid(model) or not is_instance_valid(model.topology):
			break
		var revision: int = _visual_revision
		var visible_cells: Array[Vector2i] = _get_visible_cells()
		await _sync_grid_cells(visible_cells)
		if not _is_visual_revision_current(revision):
			continue
		# 只观察实际动画队列，不能把本同步任务算作自身的阻塞条件。
		if (
			not _animation_preparation_running
			and (not is_instance_valid(_animation_utility) or not _animation_utility.is_animation_queue_busy())
		):
			await _sync_visual_tiles(visible_cells, should_snap)
	_visual_sync_running = false


func _queue_visible_region_reveal(
	visible_cells: Array[Vector2i],
	setup_generation: int
) -> void:
	_pending_reveal_cells = visible_cells.duplicate()
	_pending_reveal_generation = setup_generation
	if _reveal_worker_running:
		return
	@warning_ignore("missing_await")
	_drain_visible_region_reveal_requests()


func _drain_visible_region_reveal_requests() -> void:
	_reveal_worker_running = true
	while _pending_reveal_generation > 0 and not _is_cleaned_up:
		var visible_cells: Array[Vector2i] = _pending_reveal_cells
		var setup_generation: int = _pending_reveal_generation
		_pending_reveal_cells = []
		_pending_reveal_generation = 0
		await _prepare_visible_region_and_reveal(visible_cells, setup_generation)
	_reveal_worker_running = false


func _prepare_visible_region_and_reveal(
	visible_cells: Array[Vector2i],
	setup_generation: int
) -> void:
	await _prewarm_visible_node_pools(visible_cells, setup_generation)
	if (
		setup_generation != _setup_generation
		or _is_cleaned_up
		or not is_instance_valid(board_container)
	):
		return
	while (
		_is_rebuilding_visuals
		and setup_generation == _setup_generation
		and not _is_cleaned_up
		and is_inside_tree()
	):
		await get_tree().process_frame
	if setup_generation != _setup_generation or _is_cleaned_up or not is_inside_tree():
		return
	_initial_reveal_pending = false
	await _sync_visible_region()
	if setup_generation != _setup_generation or _is_cleaned_up:
		return
	_play_board_intro()


func _prewarm_visible_node_pools(
	visible_cells: Array[Vector2i],
	setup_generation: int = -1
) -> void:
	if not is_instance_valid(_pool) or not is_instance_valid(board_container):
		return
	var prewarm_count: int = mini(visible_cells.size(), _MAX_VISIBLE_NODE_COUNT)
	await _prewarm_scene_pool(TileScene, prewarm_count)
	if setup_generation >= 0 and setup_generation != _setup_generation:
		return
	await _prewarm_scene_pool(grid_cell_scene, prewarm_count)


func _prewarm_scene_pool(scene: PackedScene, required_count: int) -> void:
	if (
		not is_instance_valid(_pool)
		or not is_instance_valid(scene)
		or not is_instance_valid(board_container)
		or required_count <= 0
	):
		return
	var available_count: int = _pool.get_available_count(scene)
	var missing_count: int = maxi(required_count - available_count, 0)
	if missing_count <= 0:
		return
	var _result: GFObjectPoolPrewarmResult = await _pool.prewarm(
		scene,
		missing_count,
		_POOL_PREWARM_BATCH_SIZE
	)


func _get_visible_cells() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	if not is_instance_valid(model) or not is_instance_valid(model.topology):
		return result
	if _world_view_scale * CELL_SIZE < _MIN_PROJECTED_CELL_DETAIL_SIZE:
		return result

	var visible_rect: Rect2 = (
		_visible_world_rect
		if _has_visible_world_rect
		else get_board_world_rect()
	)
	var step: float = CELL_SIZE + SPACING
	var container_rect: Rect2 = Rect2(
		visible_rect.position - board_container.position,
		visible_rect.size
	).grow(step * _CULL_MARGIN_CELLS)
	var query_start: Vector2i = Vector2i(
		floori(container_rect.position.x / step),
		floori(container_rect.position.y / step)
	)
	var query_end: Vector2i = Vector2i(
		ceili(container_rect.end.x / step),
		ceili(container_rect.end.y / step)
	)
	result = model.topology.get_cells_in_rect(
		Rect2i(query_start, query_end - query_start)
	)
	if result.size() > _MAX_VISIBLE_NODE_COUNT:
		result.clear()
	return result


func _sync_grid_cells(visible_cells: Array[Vector2i]) -> void:
	var revision: int = _visual_revision
	var desired_cells: Dictionary = {}
	for cell: Vector2i in visible_cells:
		desired_cells[cell] = true

	for cell_value: Variant in _grid_cell_map.keys():
		if not cell_value is Vector2i or desired_cells.has(cell_value):
			continue
		var stale_cell: Vector2i = cell_value
		var stale_control: Control = _get_grid_cell_control(stale_cell)
		var _cell_erased: bool = _grid_cell_map.erase(stale_cell)
		_release_grid_cell(stale_control)

	var completions: Array[GFAsyncCompletion] = []
	for cell: Vector2i in visible_cells:
		if _grid_cell_map.has(cell):
			continue
		var completion: GFAsyncCompletion = GFAsyncCompletion.new()
		completions.append(completion)
		@warning_ignore("missing_await")
		_prepare_grid_cell(cell, revision, completion)
	await _wait_for_visual_preparations(completions)


func _prepare_grid_cell(
	cell: Vector2i,
	revision: int,
	completion: GFAsyncCompletion
) -> void:
	var cell_instance: Control = await _acquire_grid_cell()
	if _is_visual_revision_current(revision) and is_instance_valid(cell_instance):
		if _grid_cell_map.has(cell):
			_release_grid_cell(cell_instance)
		else:
			cell_instance.size = Vector2.ONE * CELL_SIZE
			cell_instance.position = Vector2(cell) * (CELL_SIZE + SPACING)
			cell_instance.z_index = GRID_CELL_Z_INDEX
			_style_grid_cell(cell_instance)
			_grid_cell_map[cell] = cell_instance
	var _completed: bool = completion.succeed()


func _wait_for_visual_preparations(completions: Array[GFAsyncCompletion]) -> void:
	for completion: GFAsyncCompletion in completions:
		if not completion.is_completed():
			await completion.completed


func _sync_visual_tiles(
	visible_cells: Array[Vector2i],
	snap_existing: bool = false
) -> void:
	var revision: int = _visual_revision
	var desired_tiles: Dictionary = {}
	for cell: Vector2i in visible_cells:
		var tile_data: TileState = model.get_tile(cell)
		if tile_data != null:
			desired_tiles[tile_data] = cell

	for tile_data_value: Variant in _visual_map.keys():
		if desired_tiles.has(tile_data_value):
			continue
		if tile_data_value is TileState:
			var stale_tile_data: TileState = tile_data_value
			var stale_tile: Tile = _get_visual_tile(stale_tile_data)
			var _tile_erased: bool = _visual_map.erase(stale_tile_data)
			_release_visual_tile(stale_tile)

	var completions: Array[GFAsyncCompletion] = []
	for tile_data_value: Variant in desired_tiles.keys():
		if not tile_data_value is TileState:
			continue
		var tile_data: TileState = tile_data_value
		var tile_cell: Vector2i = desired_tiles[tile_data]
		var existing_tile: Tile = _get_visual_tile(tile_data)
		if is_instance_valid(existing_tile):
			if snap_existing:
				_apply_visual_tile_state(existing_tile, tile_data)
				existing_tile.position = _grid_to_pixel_center(tile_cell)
			continue
		var completion: GFAsyncCompletion = GFAsyncCompletion.new()
		completions.append(completion)
		@warning_ignore("missing_await")
		_prepare_visual_tile(tile_data, tile_cell, tile_cell, revision, completion)
	await _wait_for_visual_preparations(completions)


func _prepare_visual_tile(
	tile_data: TileState,
	tile_cell: Vector2i,
	start_cell: Vector2i,
	revision: int,
	completion: GFAsyncCompletion
) -> void:
	var tile: Tile = await _create_visual_tile(tile_data)
	if _is_visual_revision_current(revision) and is_instance_valid(tile):
		if model.get_tile(tile_cell) != tile_data or is_instance_valid(_get_visual_tile(tile_data)):
			_release_visual_tile(tile)
		else:
			tile.position = _grid_to_pixel_center(start_cell)
			_visual_map[tile_data] = tile
	var _completed: bool = completion.succeed()


func _clear_grid_cells() -> void:
	for cell_value: Variant in _grid_cell_map.keys():
		if not cell_value is Vector2i:
			continue
		var cell: Vector2i = cell_value
		_release_grid_cell(_get_grid_cell_control(cell))
	_grid_cell_map.clear()


## 执行棋盘从旧尺寸到新尺寸的扩建动画。
func _animate_expansion(old_size: int, _new_size: int) -> void:
	_cancel_expansion_animation()
	_complete_grid_cell_intro_motion()
	var active_token: int = _expansion_token
	_update_board_layout()
	await _sync_visible_region()
	if active_token != _expansion_token or _is_cleaned_up:
		return
	_expansion_tween = create_tween().set_parallel(true)
	var _transition_result: Tween = _expansion_tween.set_trans(Tween.TRANS_BACK)
	var _ease_result: Tween = _expansion_tween.set_ease(Tween.EASE_OUT)
	for cell_value: Variant in _grid_cell_map.keys():
		if not cell_value is Vector2i:
			continue
		var cell: Vector2i = cell_value
		if cell.x < old_size and cell.y < old_size:
			continue
		var cell_instance: Control = _get_grid_cell_control(cell)
		if not is_instance_valid(cell_instance):
			continue
		cell_instance.pivot_offset = cell_instance.size * 0.5
		cell_instance.scale = Vector2.ONE * 0.72
		var _scale_tweener: PropertyTweener = _expansion_tween.tween_property(
			cell_instance,
			"scale",
			Vector2.ONE,
			0.18
		)
	var _finished_connection: int = _expansion_tween.finished.connect(
		_on_expansion_animation_finished.bind(active_token),
		CONNECT_ONE_SHOT
	)


func _cancel_expansion_animation() -> void:
	_expansion_token += 1
	if is_instance_valid(_expansion_tween) and _expansion_tween.is_valid():
		_expansion_tween.kill()
	_expansion_tween = null
	_normalize_grid_cell_scales()


func _on_expansion_animation_finished(token: int) -> void:
	if token != _expansion_token:
		return
	_normalize_grid_cell_scales()
	_expansion_tween = null


func _normalize_grid_cell_scales() -> void:
	for cell_value: Variant in _grid_cell_map.keys():
		if not cell_value is Vector2i:
			continue
		var cell: Vector2i = cell_value
		var cell_instance: Control = _get_grid_cell_control(cell)
		if is_instance_valid(cell_instance):
			cell_instance.scale = Vector2.ONE


func _configure_cell_style(stylebox: StyleBoxFlat) -> void:
	var cell_color: Color = board_theme.empty_cell_color
	cell_color.a = minf(cell_color.a, 0.76)
	stylebox.bg_color = cell_color
	var cell_border_color: Color = board_theme.empty_cell_border_color
	cell_border_color.a = minf(cell_border_color.a, 0.56)
	stylebox.border_color = cell_border_color
	stylebox.set_border_width_all(2)
	stylebox.set_corner_radius_all(3)
	stylebox.shadow_color = Color(cell_border_color.r, cell_border_color.g, cell_border_color.b, 0.12)
	stylebox.shadow_size = 2
	stylebox.shadow_offset = Vector2(1, 2)


func _style_grid_cell(cell_control: Control) -> void:
	if not is_instance_valid(board_theme) or not cell_control is Panel:
		return
	var stylebox: StyleBoxFlat = _duplicate_flat_panel_style(cell_control)
	if is_instance_valid(stylebox):
		_configure_cell_style(stylebox)
		cell_control.add_theme_stylebox_override("panel", stylebox)


func _acquire_grid_cell() -> Control:
	if not is_instance_valid(_pool) or not is_instance_valid(grid_cell_scene):
		return null
	var cell_node: Node = await _acquire_node_lease(grid_cell_scene)
	if cell_node is Control:
		var cell_control: Control = cell_node
		cell_control.visible = true
		cell_control.scale = Vector2.ONE
		cell_control.rotation = 0.0
		cell_control.modulate = Color.WHITE
		return cell_control

	if is_instance_valid(cell_node):
		push_error("[GameBoardController] 棋盘背景格子场景必须实例化为 Control。")
		_release_node_lease(cell_node)
	return null


func _release_grid_cell(cell_control: Control) -> void:
	if not _has_node_lease(cell_control):
		return
	_kill_grid_cell_intro_tween(cell_control)
	if is_instance_valid(_ui_motion_utility):
		_ui_motion_utility.complete_control_motion(cell_control)
	cell_control.scale = Vector2.ONE
	cell_control.rotation = 0.0
	cell_control.modulate = Color.WHITE
	cell_control.visible = false
	_release_node_lease(cell_control)


func _get_grid_cell_control(cell: Vector2i) -> Control:
	var cell_value: Variant = _grid_cell_map.get(cell)
	if cell_value is Control:
		var cell_control: Control = cell_value
		return cell_control
	return null


func _get_host_control() -> Control:
	var host_value: Node = get_host_as(Control)
	if host_value is Control:
		var host_control: Control = host_value
		return host_control
	return null


func _duplicate_flat_panel_style(control: Control) -> StyleBoxFlat:
	if not is_instance_valid(control):
		return null

	var stylebox_value: Variant = control.get_theme_stylebox("panel").duplicate()
	if stylebox_value is StyleBoxFlat:
		var flat_stylebox: StyleBoxFlat = stylebox_value
		return flat_stylebox
	return null


func _play_board_intro() -> void:
	if not is_instance_valid(board_container):
		return
	if not is_instance_valid(model):
		return

	# 容器本身保持稳定，入场由独立格子/方块承担；这样间隙不会一起淡成一块
	# 大面板，视觉上更接近一组可触摸的纸片单元。
	board_container.modulate = Color.WHITE
	board_container.scale = Vector2.ONE
	if is_instance_valid(board_background):
		board_background.modulate = Color.WHITE

	var intro_cells: Array[Control] = []
	var ordered_positions: Array[Vector2i] = []
	for cell_value: Variant in _grid_cell_map.keys():
		if cell_value is Vector2i:
			ordered_positions.append(cell_value)
	ordered_positions.sort_custom(Callable(self, "_sort_grid_positions_for_intro"))
	for cell: Vector2i in ordered_positions:
		var cell_control: Control = _get_grid_cell_control(cell)
		if is_instance_valid(cell_control):
			intro_cells.append(cell_control)

	var cell_stagger: float = _resolve_intro_stagger(
		intro_cells.size(),
		_BOARD_INTRO_CELL_STAGGER,
		_BOARD_INTRO_MAX_STAGGER_WINDOW
	)
	if (
		intro_cells.size() <= _BOARD_INTRO_MAX_ANIMATED_CELL_COUNT
		and is_instance_valid(_ui_motion_utility)
	):
		var _assembled_cell_count: int = _ui_motion_utility.play_piece_assembly(
			intro_cells,
			cell_stagger,
			_BOARD_INTRO_INITIAL_DELAY
		)
	elif intro_cells.size() <= _BOARD_INTRO_MAX_ANIMATED_CELL_COUNT:
		for index: int in intro_cells.size():
			var _cell_intro_tween: Tween = _play_grid_cell_intro(
				intro_cells[index],
				_BOARD_INTRO_INITIAL_DELAY + float(index) * cell_stagger,
				_BOARD_INTRO_FIRST_PIECE_ALPHA if index == 0 else 0.0
			)

	var intro_tiles: Array[Tile] = []
	# 初始规则若仍在 GF ActionQueue 中播放标准 spawn，保留该 Action 的
	# Tween 所有权；只有棋盘已稳定时才接管已有 Tile 的组装入场。
	if not is_instance_valid(_animation_utility) or not _animation_utility.is_busy():
		var feedback_budget: GameFeedbackBudget = null
		var feedback_utility: GameBoardFeedbackUtility = _get_board_feedback_utility()
		if is_instance_valid(feedback_utility):
			feedback_budget = feedback_utility.get_current_budget()
		for child: Node in board_container.get_children():
			if child is Tile:
				intro_tiles.append(child)
		intro_tiles.sort_custom(Callable(self, "_sort_tiles_for_intro"))
		var tile_stagger: float = _resolve_intro_stagger(
			intro_tiles.size(),
			_BOARD_INTRO_TILE_STAGGER,
			_BOARD_INTRO_MAX_STAGGER_WINDOW
		)
		for index: int in intro_tiles.size():
			var _tile_intro_tween: Tween = intro_tiles[index].animate_intro(
				(
					_BOARD_INTRO_INITIAL_DELAY
					+ _BOARD_INTRO_TILE_PHASE_DELAY
					+ float(index) * tile_stagger
				),
				_BOARD_INTRO_TILE_START_SCALE,
				_BOARD_INTRO_TILE_PEAK_SCALE,
				_BOARD_INTRO_TILE_DURATION,
				feedback_budget
			)

func _play_grid_cell_intro(
	cell_control: Control,
	delay_seconds: float,
	start_alpha: float = 0.0
) -> Tween:
	if not is_instance_valid(cell_control):
		return null
	_kill_grid_cell_intro_tween(cell_control)
	cell_control.pivot_offset = cell_control.size * 0.5
	cell_control.scale = Vector2.ONE * 0.72
	cell_control.rotation = 0.0
	var start_color: Color = Color.WHITE
	start_color.a = clampf(start_alpha, 0.0, 1.0)
	cell_control.modulate = start_color
	var tween: Tween = cell_control.create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	var grow_tweener: PropertyTweener = tween.tween_property(
		cell_control,
		"scale",
		Vector2.ONE * 1.06,
		_BOARD_INTRO_DURATION
	)
	var _grow_curve: Tweener = grow_tweener.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	var fade_tweener: PropertyTweener = tween.parallel().tween_property(
		cell_control,
		"modulate",
		Color.WHITE,
		0.09
	)
	var _fade_curve: Tweener = fade_tweener.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	var settle_tweener: PropertyTweener = tween.tween_property(
		cell_control,
		"scale",
		Vector2.ONE,
		0.08
	)
	var _settle_curve: Tweener = settle_tweener.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	var _delay_result: Tweener = grow_tweener.set_delay(maxf(delay_seconds, 0.0))
	var _fade_delay_result: Tweener = fade_tweener.set_delay(maxf(delay_seconds, 0.0))
	cell_control.set_meta("_board_intro_tween", tween)
	return tween


func _kill_grid_cell_intro_tween(cell_control: Control) -> void:
	if not is_instance_valid(cell_control):
		return
	if not cell_control.has_meta("_board_intro_tween"):
		return
	var tween_value: Variant = cell_control.get_meta("_board_intro_tween")
	if tween_value is Tween:
		var tween: Tween = tween_value
		if tween.is_valid():
			tween.kill()
	cell_control.remove_meta("_board_intro_tween")


func _complete_grid_cell_intro_motion() -> void:
	for cell_value: Variant in _grid_cell_map.keys():
		if not cell_value is Vector2i:
			continue
		var cell: Vector2i = cell_value
		var cell_control: Control = _get_grid_cell_control(cell)
		if not is_instance_valid(cell_control):
			continue
		_kill_grid_cell_intro_tween(cell_control)
		if is_instance_valid(_ui_motion_utility):
			_ui_motion_utility.complete_control_motion(cell_control)
		cell_control.scale = Vector2.ONE
		cell_control.rotation = 0.0
		cell_control.modulate = Color.WHITE


func _resolve_intro_stagger(
	piece_count: int,
	preferred_stagger: float,
	max_stagger_window: float
) -> float:
	if piece_count <= 1:
		return 0.0
	return minf(
		maxf(preferred_stagger, 0.0),
		maxf(max_stagger_window, 0.0) / float(piece_count - 1)
	)


func _sort_grid_positions_for_intro(first: Vector2i, second: Vector2i) -> bool:
	if first.y == second.y:
		return first.x < second.x
	return first.y < second.y


func _sort_tiles_for_intro(first: Tile, second: Tile) -> bool:
	if is_equal_approx(first.position.y, second.position.y):
		return first.position.x < second.position.x
	return first.position.y < second.position.y


## 将网格坐标转换为棋盘容器内的局部像素中心点坐标。
## @return: 对应于网格中心的像素坐标 (Vector2)。
func _grid_to_pixel_center(grid_pos: Vector2i) -> Vector2:
	var top_left_pos: Vector2 = Vector2(grid_pos.x * (CELL_SIZE + SPACING), grid_pos.y * (CELL_SIZE + SPACING))
	return top_left_pos + Vector2.ONE * (CELL_SIZE / 2.0)


func _pixel_center_to_grid(pixel_pos: Vector2) -> Vector2i:
	var step: float = CELL_SIZE + SPACING
	return Vector2i(
		roundi((pixel_pos.x - CELL_SIZE / 2.0) / step),
		roundi((pixel_pos.y - CELL_SIZE / 2.0) / step)
	)


static func _get_instruction_type(data: Dictionary) -> StringName:
	var value: Variant = data.get(&"type", data.get("type", &""))
	if value is StringName:
		return value
	return StringName(str(value))


static func _get_game_tile_data(data: Dictionary, key: StringName) -> TileState:
	var value: Variant = data.get(key, data.get(String(key), null))
	if value is TileState:
		return value
	return null


func _get_visual_tile(tile_data: TileState) -> Tile:
	if tile_data == null:
		return null
	var value: Variant = _visual_map.get(tile_data, null)
	if value is Tile:
		var tile: Tile = value
		return tile
	return null


static func _get_vector2i(data: Dictionary, key: StringName, default_value: Vector2i) -> Vector2i:
	var value: Variant = data.get(key, data.get(String(key), default_value))
	if value is Vector2i:
		return value
	if value is Vector2:
		var vector_value: Vector2 = value
		return Vector2i(roundi(vector_value.x), roundi(vector_value.y))
	return default_value


static func _get_int(data: Dictionary, key: StringName, default_value: int) -> int:
	var value: Variant = data.get(key, data.get(String(key), default_value))
	if value is int:
		return value
	if value is float:
		var float_value: float = value
		return int(float_value)
	return default_value


static func _get_bool(data: Dictionary, key: StringName, default_value: bool) -> bool:
	var value: Variant = data.get(key, data.get(String(key), default_value))
	if value is bool:
		return value
	return default_value


static func _get_merge_transform_feedback(instruction: Dictionary) -> bool:
	return _get_bool(instruction, &"transform", false)


static func _get_string_name_array(data: Dictionary, key: StringName) -> Array[StringName]:
	var result: Array[StringName] = []
	for value: Variant in GFVariantData.get_option_array(data, key):
		result.append(GFVariantData.to_string_name(value))
	return result


static func _get_color(data: Dictionary, key: StringName, default_value: Color) -> Color:
	var value: Variant = data.get(key, data.get(String(key), default_value))
	if value is Color:
		return value
	return default_value


func _play_tile_feedback_sound(feedback_type: StringName) -> void:
	var theme_utility: GameThemeUtility = _get_theme_utility()
	if not is_instance_valid(theme_utility):
		return

	match feedback_type:
		&"spawn":
			theme_utility.play_tile_spawn_sound()
		&"merge":
			theme_utility.play_tile_merge_sound()


func _ensure_animation_tile(tile_data: TileState, start_cell: Vector2i) -> Tile:
	if tile_data == null:
		return null
	var existing_tile: Tile = _get_visual_tile(tile_data)
	if is_instance_valid(existing_tile):
		return existing_tile
	var tile: Tile = await _create_visual_tile(tile_data)
	if not is_instance_valid(tile):
		return null
	existing_tile = _get_visual_tile(tile_data)
	if is_instance_valid(existing_tile):
		_release_visual_tile(tile)
		return existing_tile
	tile.position = _grid_to_pixel_center(start_cell)
	tile.scale = Vector2.ONE
	_visual_map[tile_data] = tile
	return tile


func _release_mapped_visual_tile(tile_data: TileState) -> void:
	if tile_data == null:
		return
	var tile: Tile = _get_visual_tile(tile_data)
	var _erased: bool = _visual_map.erase(tile_data)
	_release_visual_tile(tile)


func _find_tile_cell_in_visible_cells(
	tile_data: TileState,
	visible_cells: Array[Vector2i]
) -> Vector2i:
	if tile_data == null or not is_instance_valid(model):
		return Vector2i(-1, -1)
	for cell: Vector2i in visible_cells:
		if model.get_tile(cell) == tile_data:
			return cell
	return Vector2i(-1, -1)


func _build_animation_instructions(payload: Variant) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if payload is TurnResult:
		var turn_result: TurnResult = payload
		for movement: TileMovementResult in turn_result.movements:
			if movement != null and movement.is_valid_result():
				result.append({
					&"type": &"MOVE",
					&"tile_data": movement.tile,
					&"from_grid_pos": movement.from_cell,
					&"to_grid_pos": movement.to_cell,
				})
		for merge: TileMergeResult in turn_result.merges:
			if merge == null or not merge.is_valid_result():
				continue
			result.append({
				&"type": &"MERGE",
				&"consumed_data": merge.interaction.consumed,
				&"merged_data": merge.interaction.survivor,
				&"to_grid_pos": merge.to_cell,
				&"from_grid_pos_consumed": merge.consumed_from_cell,
				&"from_grid_pos_merged": merge.survivor_from_cell,
				&"score_delta": merge.interaction.score_delta,
				&"transform": merge.interaction.transformed,
			})
		return result
	if payload is TileSpawnResult:
		var spawn_result: TileSpawnResult = payload
		if spawn_result.is_valid_result():
			result.append({
				&"type": &"SPAWN",
				&"tile_data": spawn_result.tile,
				&"to_grid_pos": spawn_result.to_cell,
			})
		return result
	if payload is TileTransformResult:
		var transform_result: TileTransformResult = payload
		if transform_result.is_valid_result():
			result.append({
				&"type": &"TRANSFORM",
				&"tile_data": transform_result.tile,
				&"do_merge": transform_result.kind == TileTransformResult.Kind.EMPOWER,
				&"do_transform": transform_result.kind == TileTransformResult.Kind.RECOMPOSE,
			})
	return result


func _drain_animation_preparations() -> void:
	_animation_preparation_running = true
	while not _pending_animation_payloads.is_empty() and not _is_cleaned_up:
		var payload: Variant = _pending_animation_payloads.pop_front()
		await _prepare_board_animation(payload)
	_animation_preparation_running = false
	if _visual_sync_pending:
		call_deferred(&"sync_visible_region")


func _prepare_board_animation(payload: Variant) -> void:
	var revision: int = _visual_revision
	var turn_result: TurnResult = payload if payload is TurnResult else null
	var instructions: Array[Dictionary] = _build_animation_instructions(payload)
	if instructions.is_empty():
		return
	var visual_instructions: Array[Dictionary] = []
	var needs_visual_resync: bool = false
	var visible_cells: Array[Vector2i] = _get_visible_cells()
	var visible_cell_lookup: Dictionary = {}
	for visible_cell: Vector2i in visible_cells:
		visible_cell_lookup[visible_cell] = true
	for raw_instr: Variant in instructions:
		if not _is_visual_revision_current(revision):
			return
		if not raw_instr is Dictionary:
			needs_visual_resync = true
			continue
		var instr: Dictionary = raw_instr
		var visual_instr: Dictionary = instr.duplicate()
		var instruction_type: StringName = _get_instruction_type(instr)
		
		# 转换逻辑数据到视觉节点
		match instruction_type:
			&"MOVE":
				var move_data: TileState = _get_game_tile_data(instr, &"tile_data")
				if move_data == null:
					needs_visual_resync = true
					continue
				var move_from: Vector2i = _get_vector2i(instr, &"from_grid_pos", Vector2i.ZERO)
				var move_to: Vector2i = _get_vector2i(instr, &"to_grid_pos", move_from)
				if not visible_cell_lookup.has(move_from) and not visible_cell_lookup.has(move_to):
					_release_mapped_visual_tile(move_data)
					continue
				var move_tile_node: Tile = await _ensure_animation_tile(move_data, move_from)
				if not _is_visual_revision_current(revision):
					return
				if not is_instance_valid(move_tile_node):
					needs_visual_resync = true
					continue
				visual_instr[&"tile"] = move_tile_node
			&"MERGE":
				var consumed_data: TileState = _get_game_tile_data(instr, &"consumed_data")
				var merged_data: TileState = _get_game_tile_data(instr, &"merged_data")
				if consumed_data == null or merged_data == null:
					needs_visual_resync = true
					continue
				var consumed_from: Vector2i = _get_vector2i(
					instr,
					&"from_grid_pos_consumed",
					Vector2i.ZERO
				)
				var merged_from: Vector2i = _get_vector2i(
					instr,
					&"from_grid_pos_merged",
					Vector2i.ZERO
				)
				var merge_to: Vector2i = _get_vector2i(instr, &"to_grid_pos", merged_from)
				var merge_is_visible: bool = (
					visible_cell_lookup.has(consumed_from)
					or visible_cell_lookup.has(merged_from)
					or visible_cell_lookup.has(merge_to)
				)
				if not merge_is_visible:
					_release_mapped_visual_tile(consumed_data)
					_release_mapped_visual_tile(merged_data)
					continue

				var consumed_node: Tile = await _ensure_animation_tile(consumed_data, consumed_from)
				if not _is_visual_revision_current(revision):
					return
				var merged_node: Tile = await _ensure_animation_tile(merged_data, merged_from)
				if not _is_visual_revision_current(revision):
					return
				if is_instance_valid(consumed_node):
					visual_instr[&"consumed_tile"] = consumed_node
				if is_instance_valid(merged_node):
					visual_instr[&"merged_tile"] = merged_node
				if not is_instance_valid(consumed_node) and not is_instance_valid(merged_node):
					needs_visual_resync = true
					continue
				
				# 延迟更新合并后的视觉状态
				if is_instance_valid(merged_node):
					var merge_colors: Dictionary = _get_tile_colors(
						merged_data.value,
						merged_data.definition_id
					)
					var merge_presentation: Dictionary = _get_tile_presentation_descriptor(merged_data)
					var merge_family_id: StringName = GFVariantData.get_option_string_name(
						merge_presentation,
						&"visual_family_id"
					)
					visual_instr[&"target_setup_data"] = {
						&"value": merged_data.value,
						&"definition_id": merged_data.definition_id,
						&"bg": merge_colors.bg,
						&"font": merge_colors.font,
						&"visual_family_id": merge_family_id,
						&"visual_layer_ids": GFVariantData.get_option_array(
							merge_presentation,
							&"visual_layer_ids"
						),
						&"visual_style": _get_tile_visual_style(merge_family_id),
						&"score_delta": GFVariantData.get_option_int(instr, &"score_delta"),
						&"do_transform": _get_merge_transform_feedback(instr)
					}
						
				# 从映射中移除被消耗的节点
				if consumed_data != null:
					var _erase_result: bool = _visual_map.erase(consumed_data)
			&"SPAWN":
				var spawn_data: TileState = _get_game_tile_data(instr, &"tile_data")
				if spawn_data == null:
					needs_visual_resync = true
					continue
				var spawn_cell: Vector2i = _get_vector2i(instr, &"to_grid_pos", Vector2i.ZERO)
				if not visible_cell_lookup.has(spawn_cell):
					continue
				var new_tile: Tile = await _ensure_animation_tile(spawn_data, spawn_cell)
				if not _is_visual_revision_current(revision):
					return
				if not is_instance_valid(new_tile):
					needs_visual_resync = true
					continue
				_visual_map[spawn_data] = new_tile
				new_tile.position = _grid_to_pixel_center(spawn_cell)
				new_tile.scale = Vector2.ZERO
				
				visual_instr[&"tile"] = new_tile
			&"TRANSFORM":
				var transform_data: TileState = _get_game_tile_data(instr, &"tile_data")
				var transform_tile_node: Tile = _get_visual_tile(transform_data)
				if not is_instance_valid(transform_tile_node):
					var transform_cell: Vector2i = _find_tile_cell_in_visible_cells(
						transform_data,
						visible_cells
					)
					if transform_cell.x < 0:
						continue
					transform_tile_node = await _ensure_animation_tile(transform_data, transform_cell)
					if not _is_visual_revision_current(revision):
						return
					if not is_instance_valid(transform_tile_node):
						needs_visual_resync = true
						continue

				var transform_colors: Dictionary = _get_tile_colors(
					transform_data.value,
					transform_data.definition_id
				)
				var transform_presentation: Dictionary = _get_tile_presentation_descriptor(transform_data)
				var transform_family_id: StringName = GFVariantData.get_option_string_name(
					transform_presentation,
					&"visual_family_id"
				)
				visual_instr[&"tile"] = transform_tile_node
				visual_instr[&"target_setup_data"] = {
					&"value": transform_data.value,
					&"definition_id": transform_data.definition_id,
					&"bg": transform_colors.bg,
					&"font": transform_colors.font,
					&"visual_family_id": transform_family_id,
					&"visual_layer_ids": GFVariantData.get_option_array(
						transform_presentation,
						&"visual_layer_ids"
					),
					&"visual_style": _get_tile_visual_style(transform_family_id),
					&"do_merge": _get_bool(instr, &"do_merge", false),
					&"do_transform": _get_bool(instr, &"do_transform", false),
				}
		
		if not _is_visual_revision_current(revision):
			return
		# 计算像素坐标
		if visual_instr.has(&"to_grid_pos"):
			visual_instr[&"to_pos"] = _grid_to_pixel_center(_get_vector2i(visual_instr, &"to_grid_pos", Vector2i.ZERO))

		visual_instructions.append(visual_instr)

	if not _is_visual_revision_current(revision):
		return
	if needs_visual_resync and model:
		if _log:
			_log.debug(_LOG_TAG, "视觉映射缺失动画目标，按当前可见区域重同步。")
		call_deferred(&"_sync_visible_region")

	if visual_instructions.is_empty():
		call_deferred(&"_sync_visible_region")
		return

	# 2. 实例化视觉动作
	var action: BoardAnimationAction = BoardAnimationAction.new(
		visual_instructions,
		self,
		turn_result
	)
	
	# 3. 推入 GFActionQueueSystem 执行
	if not is_instance_valid(_animation_utility):
		push_error("[GameBoardController] GameBoardAnimationUtility 不可用，棋盘动画被拒绝。")
		return
	var _animation_enqueued: bool = _animation_utility.enqueue(action)


# --- 信号处理函数 ---

## 接收撤回动画请求，播放平滑动画。
func _on_board_undo_animation_requested(payload: Array) -> void:
	if (
		is_instance_valid(_animation_utility)
		and _animation_utility.is_presentation_suppressed()
	):
		return
	if payload.size() < 2:
		return
	var snapshot: Dictionary = GFVariantData.to_dictionary(payload[0])
	var reverse_map: Dictionary = GFVariantData.to_dictionary(payload[1])

	if _log:
		_log.debug(_LOG_TAG, "收到撤回动画请求。")

	var undo_action: BoardUndoAnimationAction = BoardUndoAnimationAction.new(snapshot, reverse_map, self)
	if not is_instance_valid(_animation_utility):
		push_error("[GameBoardController] GameBoardAnimationUtility 不可用，撤回动画被拒绝。")
		return
	var _undo_enqueued: bool = _animation_utility.enqueue(undo_action)

## 接收到逻辑层的动画请求，将其包装为 Action 推入动画队列。
func _on_board_animation_requested(payload: Variant) -> void:
	if (
		is_instance_valid(_animation_utility)
		and _animation_utility.is_presentation_suppressed()
	):
		return
	if _initial_reveal_pending or _is_cleaned_up:
		return
	_pending_animation_payloads.append(payload)
	if not _animation_preparation_running:
		@warning_ignore("missing_await")
		_drain_animation_preparations()


## 接收到全量刷新请求（如撤回操作），直接重置棋盘视觉状态。
func _on_board_refresh_requested(board_snapshot: Dictionary) -> void:
	@warning_ignore("missing_await")
	restore_from_snapshot(board_snapshot)


## 接收到棋盘动态扩建请求。
func _on_board_live_expand_requested(new_size: int) -> void:
	_live_expand(new_size)


## 当场景即将改变时调用，确保释放旧场景前断开监听
func _on_scene_will_change(_payload: Variant = null) -> void:
	if is_instance_valid(_animation_utility):
		_animation_utility.unbind_board(self, true)
	_cleanup_listeners()
