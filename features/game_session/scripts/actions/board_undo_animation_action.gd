## BoardUndoAnimationAction: 封装棋盘撤回时的反向过渡动画。
##
## 根据前置滑动记录的反向映射表，将棋盘上的方块反向“退回”到原先的位置，
## execute() 返回等待信号，覆盖异步节点借用与反向 Tween 的完整生命周期。
class_name BoardUndoAnimationAction
extends BoardTweenBatchAction


# --- 私有变量 ---

var _snapshot: Dictionary
var _reverse_target_map: Dictionary
var _game_board: GameBoardController
var _preparation_generation: int = 0


# --- Godot 生命周期方法 ---

func _init(snapshot: Dictionary, reverse_target_map: Dictionary, game_board: GameBoardController) -> void:
	_snapshot = snapshot
	_reverse_target_map = reverse_target_map
	_game_board = game_board


# --- 公共方法 ---

func execute() -> Variant:
	if not is_instance_valid(_game_board):
		return null
	_reset_completion_state()
	_preparation_generation += 1
	_wait_guard_node = _game_board
	# execute 保持 GF 的同步 Signal 协议；真正借用在队列开始等待后启动。
	_prepare_restore_async.call_deferred(_preparation_generation)
	return _action_completed


func cancel() -> void:
	_preparation_generation += 1
	if is_instance_valid(_game_board):
		_game_board.cancel_pending_visual_preparation()
	super.cancel()
	_defer_visible_region_sync()


func finish() -> void:
	_preparation_generation += 1
	super.finish()
	if is_instance_valid(_game_board):
		_game_board.cancel_pending_visual_preparation()
	_defer_visible_region_sync()


# --- 私有/辅助方法 ---

func _prepare_restore_async(generation: int) -> void:
	if generation != _preparation_generation or not is_instance_valid(_game_board):
		return
	var tweens: Array[Tween] = await _game_board.restore_from_snapshot_with_reverse_animation(
		_snapshot,
		_reverse_target_map,
		_tile_motion_profile,
		_feedback_budget
	)
	if generation != _preparation_generation:
		for tween: Tween in tweens:
			if is_instance_valid(tween) and tween.is_valid():
				tween.kill()
		return
	var wait_result: Variant = _wait_for_tweens(tweens, _game_board)
	if not wait_result is Signal:
		_emit_completed_once()


func _defer_visible_region_sync() -> void:
	if is_instance_valid(_game_board):
		_game_board.call_deferred(&"sync_visible_region")
