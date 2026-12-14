## DeterministicHintWorker: 在 GFBackgroundWorkUtility 线程中执行纯数据提示查询。
##
## 棋盘与查询参数通过 GFDataSnapshot 隔离，取消状态由 GF 后台任务独占。
## Worker 只轮询任务上下文，不读取架构、场景、随机数或墙钟。
class_name DeterministicHintWorker
extends RefCounted


const DeterministicHintQueryType = preload(
	"res://features/gameplay/scripts/queries/deterministic_hint_query.gd"
)


## @param input_snapshot: 棋盘快照、摘要、generation 与步数预算。
## @param context: GF 后台任务拥有的线程安全取消上下文。
## @return 可跨线程边界传递的纯数据结果。
func run(input_snapshot: GFDataSnapshot, context: GFBackgroundWorkContext) -> Dictionary:
	var token: GFCancellationView = context.get_cancel_token()
	var copy: Dictionary = input_snapshot.copy_value({"cancel_token": token})
	if GFVariantData.get_option_string(copy, "error_kind") == "cancelled":
		var cancelled: GameHintResult = GameHintResult.new()
		cancelled.termination_reason = GameHintResult.TERMINATION_CANCELLED
		cancelled.snapshot_id = GFVariantData.to_text(input_snapshot.get_value([&"snapshot_id"]))
		return {
			&"snapshot_id": cancelled.snapshot_id,
			&"generation": GFVariantData.to_int(input_snapshot.get_value([&"generation"])),
			&"result": cancelled.to_dict(),
		}
	if not GFVariantData.get_option_bool(copy, "ok"):
		return {}
	var payload: Dictionary = GFVariantData.get_option_dictionary(copy, "value")
	var board_snapshot: Dictionary = GFVariantData.get_option_dictionary(
		payload,
		&"board_snapshot"
	)
	var snapshot_id: String = GFVariantData.get_option_string(
		payload,
		&"snapshot_id"
	)
	var generation: int = GFVariantData.get_option_int(payload, &"generation")
	var max_steps: int = GFVariantData.get_option_int(payload, &"max_steps")
	if (
		board_snapshot.is_empty()
		or snapshot_id.is_empty()
		or generation <= 0
		or max_steps <= 0
	):
		return {
			&"generation": generation,
			&"snapshot_id": snapshot_id,
			&"result": {},
		}

	var budget: GFExecutionBudget = GFExecutionBudget.new(
		{
			&"max_steps": max_steps,
			&"cancel_token": token,
			&"metadata": {
				&"operation": &"deterministic_game_hint",
				&"snapshot_id": snapshot_id,
			},
		},
		# 后台负载不得让同一输入的结果字段随调度时机变化；此工作只使用
		# 确定性步数预算，因此用冻结单调时钟记录稳定的 0 ms 诊断值。
		GFManualClock.new()
	)
	var result: GameHintResult = DeterministicHintQueryType.new().evaluate(
		board_snapshot,
		snapshot_id,
		budget
	)
	return {
		&"generation": generation,
		&"snapshot_id": snapshot_id,
		&"result": result.to_dict() if result != null else {},
	}
