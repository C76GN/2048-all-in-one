## 验证棋盘首轮可见节点在揭示前通过 GF 对象池完成分批预热及 Lease 所有权。
extends GutTest


func test_visible_tile_and_grid_cell_pools_are_prewarmed_without_hiding_active_tiles() -> void:
	var pool: GFObjectPoolUtility = GFObjectPoolUtility.new()
	var board: _PoolProbeBoard = _make_pool_probe_board(pool)
	var visible_cells: Array[Vector2i] = [
		Vector2i(0, 0),
		Vector2i(1, 0),
		Vector2i(0, 1),
		Vector2i(1, 1),
	]

	await board._prewarm_visible_node_pools(visible_cells)

	assert_true(
		pool.get_available_count(GameBoardController.TileScene) == visible_cells.size(),
		"首轮揭示前应预热可见窗口对应的 Tile 节点。"
	)
	assert_true(
		pool.get_available_count(board.grid_cell_scene) == visible_cells.size(),
		"首轮揭示前应同时预热可见窗口对应的 GridCell 节点。"
	)

	var acquired: GFObjectPoolAcquireResult = await pool.acquire(
		GameBoardController.TileScene,
		board.board_container,
		board
	)
	assert_true(acquired.is_successful())
	var lease: GFObjectPoolLease = acquired.get_lease()
	var active_node: Node = lease.get_node()
	assert_true(active_node is Tile)
	if active_node is Tile:
		var active_tile: Tile = active_node
		assert_true(active_tile.visible)
		await board._prewarm_visible_node_pools(visible_cells)
		assert_true(
			active_tile.visible,
			"后台补足对象池时不得把已经激活的方块重新隐藏。"
		)

	var _released: bool = lease.release()
	await lease.wait_settled()
	await _dispose_test_pool(pool)


func test_full_player_board_window_is_prewarmed_before_reveal() -> void:
	var pool: _PrewarmSpyPool = _PrewarmSpyPool.new()
	var board: GameBoardController = GameBoardController.new()
	autofree(board)
	var board_container: Node2D = Node2D.new()
	add_child_autofree(board_container)
	board.board_container = board_container
	board._pool = pool
	var visible_cells: Array[Vector2i] = []
	for y: int in range(16):
		for x: int in range(16):
			visible_cells.append(Vector2i(x, y))

	await board._prewarm_visible_node_pools(visible_cells)

	assert_true(
		pool.get_requested_count(GameBoardController.TileScene) == 256,
		"256 格玩家棋盘应在揭示前完整预热 Tile，而不是停在旧的 128 上限。"
	)
	assert_true(
		pool.get_requested_count(board.grid_cell_scene) == 256,
		"256 格玩家棋盘应在揭示前完整预热 GridCell。"
	)


func test_stale_setup_generation_does_not_continue_with_second_pool() -> void:
	var pool: _PrewarmSpyPool = _PrewarmSpyPool.new()
	pool.pause_first_call = true
	var board: GameBoardController = GameBoardController.new()
	autofree(board)
	var board_container: Node2D = Node2D.new()
	add_child_autofree(board_container)
	board.board_container = board_container
	board._pool = pool
	board._setup_generation = 1
	var visible_cells: Array[Vector2i] = []
	for index: int in range(96):
		visible_cells.append(Vector2i(index, 0))

	@warning_ignore("missing_await")
	board._prewarm_visible_node_pools(visible_cells, 1)
	await get_tree().process_frame
	board._setup_generation = 2
	pool.resume_requested.emit()
	await get_tree().process_frame

	assert_true(
		pool.calls.size() == 1,
		"旧 setup 在第一类节点预热后应观察 generation，不能继续预热第二类节点。"
	)
	var first_call_is_tile_scene: bool = (
		pool.calls[0].get(&"scene") == GameBoardController.TileScene
	)
	assert_true(
		first_call_is_tile_scene,
		"旧 setup 只能完成已经开始的 Tile 预热调用。"
	)


func test_late_acquire_after_visual_invalidation_returns_lease_without_publishing_tile() -> void:
	var pool: _DelayedAcquirePool = _DelayedAcquirePool.new()
	var board: _PoolProbeBoard = _make_pool_probe_board(pool)
	var completed: GFAsyncCompletion = GFAsyncCompletion.new()
	@warning_ignore("missing_await")
	_capture_tile_acquisition(board, completed)
	var delivery_ready: bool = await _wait_for_delayed_acquire(pool)
	assert_true(delivery_ready, "测试借用应在有限帧内进入待交付状态。")
	if not delivery_ready:
		await _dispose_test_pool(pool)
		return

	board.cancel_pending_visual_preparation()
	pool.continue_delivery.emit()
	var preparation_completed: bool = await _wait_for_completion(completed)
	assert_true(preparation_completed, "过期借用应在有限帧内完成归还。")

	var result_unpublished: bool = completed.get_result() == null
	assert_true(result_unpublished, "过期借用不能发布到棋盘。")
	assert_true(board._node_leases.is_empty(), "过期借用不得留下项目持有的 Lease。")
	assert_null(pool.last_lease.get_node(), "即便 GF 已成功交付，代次失效也必须立即归还。")
	await pool.last_lease.wait_settled()
	assert_true(pool.get_active_count(GameBoardController.TileScene) == 0)
	await _dispose_test_pool(pool)


func test_cancelled_animation_payload_does_not_prepare_later_instructions() -> void:
	var pool: _DelayedAcquirePool = _DelayedAcquirePool.new()
	var board: _PoolProbeBoard = _make_pool_probe_board(pool)
	var model: GridModel = GridModel.new()
	model.topology = BoardTopology.create_rectangle(Vector2i(2, 2))
	board.model = model
	board._logical_board_size = Vector2(400.0, 400.0)
	assert_true(board._get_visible_cells().size() == 4)
	var turn: TurnResult = TurnResult.new()
	turn.movements = [
		TileMovementResult.new(TileState.new(2, &"normal"), Vector2i(0, 0), Vector2i(1, 0)),
		TileMovementResult.new(TileState.new(4, &"normal"), Vector2i(0, 1), Vector2i(1, 1)),
	]
	var completed: GFAsyncCompletion = GFAsyncCompletion.new()
	@warning_ignore("missing_await")
	_capture_animation_preparation(board, turn, completed)
	var delivery_ready: bool = await _wait_for_delayed_acquire(pool)
	assert_true(delivery_ready, "首条移动应等待池交付，而不是跳过可见区域。")
	if not delivery_ready:
		await _dispose_test_pool(pool)
		return

	board.cancel_pending_visual_preparation()
	pool.continue_delivery.emit()
	var preparation_completed: bool = await _wait_for_completion(completed)
	assert_true(preparation_completed, "取消后的旧表现请求应及时结束。")
	assert_true(pool.acquire_calls == 1, "旧请求取消后不得为后续指令发起新的借用。")
	assert_true(board._visual_map.is_empty(), "旧请求取消后不得发布后续方块映射。")
	assert_true(board._node_leases.is_empty(), "旧请求取消后不得留下新的使用权。")
	await _dispose_test_pool(pool)


func test_cancelled_undo_despawn_releases_unmapped_tile_lease() -> void:
	var pool: GFObjectPoolUtility = GFObjectPoolUtility.new()
	var board: _PoolProbeBoard = _make_pool_probe_board(pool)
	var tile: Tile = await board._acquire_visual_tile()
	assert_not_null(tile)
	var lease: GFObjectPoolLease = board._node_leases[tile.get_instance_id()]
	var tween: Tween = board._animate_release_visual_tile(tile)
	assert_true(is_instance_valid(tween) and tween.is_valid())

	board.cancel_pending_visual_preparation()

	assert_false(tween.is_valid(), "取消撤回准备应停止尚未交给 Action 等待的退场动画。")
	assert_null(lease.get_node(), "退场节点已不在视觉映射中，也必须在取消时归还。")
	assert_true(board._node_leases.is_empty())
	await lease.wait_settled()
	await _dispose_test_pool(pool)


func test_scene_cleanup_releases_all_delivered_leases_and_stops_tile_tweens() -> void:
	var pool: GFObjectPoolUtility = GFObjectPoolUtility.new()
	var board: _PoolProbeBoard = _make_pool_probe_board(pool)
	var tile: Tile = await board._acquire_visual_tile()
	var cell: Control = await board._acquire_grid_cell()
	assert_not_null(tile)
	assert_not_null(cell)
	var tile_lease: GFObjectPoolLease = board._node_leases[tile.get_instance_id()]
	var cell_lease: GFObjectPoolLease = board._node_leases[cell.get_instance_id()]
	var tween: Tween = tile.animate_move(Vector2(120.0, 0.0))

	board._on_scene_will_change()

	assert_true(board._node_leases.is_empty(), "离场必须放弃所有已交付使用权。")
	assert_null(tile_lease.get_node())
	assert_null(cell_lease.get_node())
	assert_false(tween.is_valid(), "归还前必须结束方块 Tween，不能继续写即将复用的节点。")
	await tile_lease.wait_settled()
	await cell_lease.wait_settled()
	assert_true(pool.get_active_count(GameBoardController.TileScene) == 0)
	assert_true(pool.get_active_count(board.grid_cell_scene) == 0)
	await _dispose_test_pool(pool)


# --- 私有/辅助方法 ---

func _wait_for_delayed_acquire(pool: _DelayedAcquirePool) -> bool:
	for _frame: int in range(120):
		if pool.delivery_waiting:
			return true
		await get_tree().process_frame
	return false


func _wait_for_completion(completed: GFAsyncCompletion) -> bool:
	for _frame: int in range(120):
		if completed.is_completed():
			return true
		await get_tree().process_frame
	return false


func _dispose_test_pool(pool: GFObjectPoolUtility) -> void:
	pool.dispose()
	await pool.wait_disposed()
	# 池终态已撤销使用权；Godot 的 queue_free 在下一帧完成实际节点销毁。
	await get_tree().process_frame


func _capture_animation_preparation(
	board: GameBoardController,
	turn: TurnResult,
	completed: GFAsyncCompletion
) -> void:
	await board._prepare_board_animation(turn)
	var _completed: bool = completed.succeed()


func _make_pool_probe_board(pool: GFObjectPoolUtility) -> _PoolProbeBoard:
	var board: _PoolProbeBoard = _PoolProbeBoard.new()
	var nodes: Array[Node] = [
		Panel.new(),
		Node2D.new(),
		Node2D.new(),
		BoardFeedbackCanvas.new(),
		BoardMotionBackdrop.new(),
	]
	var names: Array[StringName] = [
		&"BoardBackground",
		&"BoardContainer",
		&"BoardFeedbackRoot",
		&"BoardFeedbackCanvas",
		&"BoardMotionBackdrop",
	]
	for index: int in range(nodes.size()):
		var child: Node = nodes[index]
		child.name = names[index]
		board.add_child(child)
		child.owner = board
		child.unique_name_in_owner = true
	add_child_autofree(board)
	board._pool = pool
	return board


func _capture_tile_acquisition(
	board: GameBoardController,
	completed: GFAsyncCompletion
) -> void:
	var tile: Tile = await board._acquire_visual_tile()
	var _completed: bool = completed.succeed(tile)


# --- 内部类 ---

class _PrewarmSpyPool extends GFObjectPoolUtility:
	signal resume_requested

	var calls: Array[Dictionary] = []
	var pause_first_call: bool = false


	## @param scene: 记录本次预热对应的节点场景。
	## @param count: 记录本次请求的预热数量。
	## @param batch_size: 新版池每个安全点允许创建的数量。
	## @param cancellation_token: 透传取消令牌。
	func prewarm(
		scene: PackedScene,
		count: int,
		batch_size: int = 32,
		cancellation_token: GFCancellationToken = null
	) -> GFObjectPoolPrewarmResult:
		calls.append({&"scene": scene, &"count": count})
		if pause_first_call and calls.size() == 1:
			await resume_requested
		return await super.prewarm(scene, 0, batch_size, cancellation_token)


	## @param scene: 需要查询已记录预热数量的场景。
	func get_requested_count(scene: PackedScene) -> int:
		for call_data: Dictionary in calls:
			if call_data.get(&"scene") == scene:
				return GFVariantData.get_option_int(call_data, &"count")
		return 0


class _PoolProbeBoard extends GameBoardController:
	func _ready() -> void:
		pass


class _DelayedAcquirePool extends GFObjectPoolUtility:
	signal continue_delivery
	var last_lease: GFObjectPoolLease
	var delivery_waiting: bool = false
	var acquire_calls: int = 0


	## @param scene: 交给真实对象池实例化的方块场景。
	## @param parent: 接收节点的棋盘内容容器。
	## @param lifetime_owner: 借用等待期间必须有效的棋盘控制器。
	## @param context: 透传给真实对象池的本次初始化上下文。
	func acquire(
		scene: PackedScene,
		parent: Node,
		lifetime_owner: Object,
		context: Dictionary = {}
	) -> GFObjectPoolAcquireResult:
		acquire_calls += 1
		var result: GFObjectPoolAcquireResult = await super.acquire(
			scene,
			parent,
			lifetime_owner,
			context
		)
		last_lease = result.get_lease()
		if acquire_calls == 1 and result.is_successful():
			delivery_waiting = true
			await continue_delivery
			delivery_waiting = false
		return result
