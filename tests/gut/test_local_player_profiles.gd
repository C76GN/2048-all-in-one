## 验证本地多账号 Profile、个人统计与设备榜单。
extends GutTest


const _TEST_PLATFORM_STUB_SCRIPT: GDScript = preload(
	"res://tests/gut/fixtures/test_game_platform_utility_stub.gd"
)
const _MODE_ID: String = "classic_2048"
const _BOARD_KEY: String = "board.rectangle.4x4@test"
const _RULESET_ID: StringName = &"rules.classic"
const _RULESET_FINGERPRINT: String = (
	"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
)


func test_startup_bootstraps_account_profile_without_sync_polling() -> void:
	var storage: _LegacyProfileReadCountingStorage = (
		_LegacyProfileReadCountingStorage.new()
	)
	var setup: Dictionary = await _create_setup(storage)
	assert_true(
		GFVariantData.get_option_bool(setup, &"initialized"),
		"账号 Profile bootstrap 必须作为 architecture activation 前置条件成功。"
	)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var save_graph: GameSaveGraphUtility = _get_save_graph(setup)
	var active_account: LocalPlayerAccount = accounts.get_active_account()

	assert_not_null(active_account)
	assert_true(save_graph.is_profile_loaded())
	assert_true(
		save_graph.get_profile_file_name()
		== LocalAccountCatalogUtility.make_profile_file_name(
			active_account.account_id
		),
		"启动完成后 SaveGraph 应直接指向当前账号 Profile。"
	)
	assert_true(
		storage.legacy_profile_sync_read_count == 0,
		"activation bootstrap 不得同步读取旧 Profile 或进入 20 秒轮询。"
	)
	assert_true(
		storage.legacy_profile_async_read_count == 1,
		"新安装只允许由 GFSaveProfile 异步确认一次 legacy/default 状态。"
	)
	_dispose_setup(setup)


func test_profile_bootstrap_failure_aborts_architecture_activation() -> void:
	var failing_save_graph: _FailingBootstrapSaveGraph = (
		_FailingBootstrapSaveGraph.new()
	)
	var setup: Dictionary = await _create_setup(
		null,
		null,
		failing_save_graph,
		false
	)
	assert_push_error("Current account Profile activation failed")
	var architecture_value: Variant = setup.get(&"architecture")
	assert_true(architecture_value is GFArchitecture)
	if not architecture_value is GFArchitecture:
		_dispose_setup(setup)
		return
	var architecture: GFArchitecture = architecture_value
	assert_false(GFVariantData.get_option_bool(setup, &"initialized"))
	assert_true(architecture.has_initialization_failed())
	assert_false(architecture.is_inited())
	assert_true(
		failing_save_graph.bootstrap_attempt_count == 1,
		"失败 bootstrap 只能由 activation 尝试一次，架构不得带病 READY。"
	)
	_dispose_setup(setup)


func test_activation_returns_immediately_and_cooperatively_cancels_bootstrap() -> void:
	var save_graph: _PendingBootstrapSaveGraph = (
		_PendingBootstrapSaveGraph.new()
	)
	var account_system: LocalAccountSystem = (
		_make_isolated_activation_system(save_graph)
	)
	var scope: GFAsyncScope = GFAsyncScope.new()
	var started_msec: int = Time.get_ticks_msec()
	var completion: GFAsyncCompletion = account_system.begin_activation(scope)
	var elapsed_msec: int = Time.get_ticks_msec() - started_msec

	assert_not_null(completion)
	assert_true(completion.is_pending())
	assert_lt(
		elapsed_msec,
		100,
		"begin_activation 必须常量时间返回，不能同步等待 bootstrap IO。"
	)
	assert_true(save_graph.bootstrap_attempt_count == 1)
	assert_true(scope.cancel("test_activation_cancelled"))
	assert_true(
		completion.is_cancelled()
		and completion.get_cancel_reason() == &"test_activation_cancelled"
	)
	assert_true(
		save_graph.bootstrap_completion != null
		and save_graph.bootstrap_completion.is_cancelled(),
		"同一 activation scope 必须协作取消 SaveGraph bootstrap 终态。"
	)
	account_system.dispose()


func test_activation_then_immediate_dispose_cancels_queued_legacy_cleanup() -> void:
	var save_graph: _ImmediateBootstrapSaveGraph = (
		_ImmediateBootstrapSaveGraph.new()
	)
	var account_system: LocalAccountSystem = (
		_make_isolated_activation_system(save_graph)
	)
	var scope: GFAsyncScope = GFAsyncScope.new()
	var completion: GFAsyncCompletion = account_system.begin_activation(scope)
	assert_true(completion != null and completion.is_successful())

	var started_msec: int = Time.get_ticks_msec()
	account_system.dispose()
	var elapsed_msec: int = Time.get_ticks_msec() - started_msec
	assert_lt(
		elapsed_msec,
		500,
		"forced dispose 必须在有界时间内同步返回，不能在主线程轮询或 sleep。"
	)
	var account_source: String = FileAccess.get_file_as_string(
		"res://features/player_profiles/scripts/systems/local_account_system.gd"
	)
	assert_false(
		account_source.contains("OS.delay_msec(")
		or account_source.contains("_DISPOSE_DRAIN_STEPS"),
		"LocalAccountSystem.dispose 不得保留同步延迟排空实现。"
	)
	await get_tree().process_frame
	assert_true(
		save_graph.legacy_cleanup_attempt_count == 0,
		"dispose 必须撤销尚未取得 runner 的 legacy cleanup。"
	)


func test_legacy_cleanup_failure_exposes_sanitized_structured_evidence() -> void:
	var save_graph: _ImmediateBootstrapSaveGraph = (
		_ImmediateBootstrapSaveGraph.new()
	)
	save_graph.legacy_cleanup_error = ERR_SKIP
	save_graph.legacy_cleanup_evidence = {
		&"cleanup_kind": &"legacy_maintenance",
		&"failure_phase": &"main_delete",
		&"main_caller_end_kind": int(
			GFStorageAsyncCallerResult.EndKind.DEADLINE_EXPIRED
		),
		&"main_caller_reason": &"deadline_expired",
		&"main_physical_settlement_kind": int(
			GFStorageAsyncResult.SettlementKind.CANCELLED
		),
		&"derived_status": &"not_started",
		&"derived_total_count": 0,
	}
	var account_system: LocalAccountSystem = (
		_make_isolated_activation_system(save_graph)
	)
	var completion: GFAsyncCompletion = account_system.begin_activation(
		GFAsyncScope.new()
	)
	assert_true(completion != null and completion.is_successful())
	await get_tree().process_frame
	assert_push_error("legacy Profile 异步清理失败")
	assert_true(account_system.get_last_cleanup_error() == ERR_SKIP)
	var evidence: Dictionary = (
		account_system.get_last_legacy_cleanup_evidence()
	)
	assert_true(
		GFVariantData.get_option_string_name(
			evidence,
			&"cleanup_kind"
		) == &"legacy_maintenance"
		and GFVariantData.get_option_string_name(
			evidence,
			&"failure_phase"
		) == &"main_delete"
		and GFVariantData.get_option_int(
			evidence,
			&"main_caller_end_kind",
			-1
		) == int(GFStorageAsyncCallerResult.EndKind.DEADLINE_EXPIRED)
		and GFVariantData.get_option_string_name(
			evidence,
			&"derived_status"
		) == &"not_started",
		"LocalAccount 必须保留 SaveGraph 的 main/derived 分阶段证据。"
	)
	var evidence_text: String = JSON.stringify(evidence)
	assert_false(
		evidence_text.contains("profile_file")
		or evidence_text.contains("account_id")
		or evidence_text.contains("payload")
		or evidence_text.contains("profiles/"),
		"LocalAccount legacy cleanup 诊断不得包含身份、路径或存档 payload。"
	)
	account_system.dispose()


func test_dispose_during_pending_legacy_cleanup_ignores_late_result() -> void:
	var save_graph: _ImmediateBootstrapSaveGraph = (
		_ImmediateBootstrapSaveGraph.new()
	)
	save_graph.delay_legacy_cleanup = true
	save_graph.legacy_cleanup_error = ERR_SKIP
	var account_system: LocalAccountSystem = (
		_make_isolated_activation_system(save_graph)
	)
	var completion: GFAsyncCompletion = account_system.begin_activation(
		GFAsyncScope.new()
	)
	assert_true(completion != null and completion.is_successful())
	await get_tree().process_frame
	assert_true(
		save_graph.legacy_cleanup_pending
		and save_graph.legacy_cleanup_attempt_count == 1,
		"回归必须先让 legacy cleanup 进入 await，再触发 dispose。"
	)
	account_system._last_legacy_cleanup_evidence = {
		&"status": &"dispose_frozen",
	}
	account_system.dispose()
	assert_true(account_system.get_last_cleanup_error() == OK)
	var frozen_evidence: Dictionary = (
		account_system.get_last_legacy_cleanup_evidence()
	)
	save_graph.settle_legacy_cleanup()
	await get_tree().process_frame
	await get_tree().process_frame
	assert_true(
		save_graph.legacy_cleanup_evidence_read_count == 0,
		"dispose 后迟到 cleanup 不得再读取已释放 SaveGraph 的诊断。"
	)
	assert_true(
		account_system.get_last_cleanup_error() == OK
		and account_system.get_last_legacy_cleanup_evidence()
		== frozen_evidence,
		"dispose 冻结的终态不得被迟到 cleanup 错误或证据覆盖。"
	)


func test_quiesce_waits_for_pending_legacy_cleanup_then_completes() -> void:
	var save_graph: _ImmediateBootstrapSaveGraph = (
		_ImmediateBootstrapSaveGraph.new()
	)
	save_graph.delay_legacy_cleanup = true
	save_graph.legacy_cleanup_evidence = {
		&"cleanup_kind": &"legacy_maintenance",
		&"failure_phase": &"none",
	}
	var account_system: LocalAccountSystem = (
		_make_isolated_activation_system(save_graph)
	)
	var activation: GFAsyncCompletion = account_system.begin_activation(
		GFAsyncScope.new()
	)
	assert_true(activation != null and activation.is_successful())
	await get_tree().process_frame
	assert_true(
		save_graph.legacy_cleanup_pending
		and account_system._legacy_cleanup_in_progress,
		"回归必须先让 legacy cleanup 进入 await，再开启 quiesce。"
	)

	var quiesce: GFAsyncCompletion = account_system.begin_quiesce(
		GFAsyncScope.new()
	)
	assert_true(
		quiesce != null and quiesce.is_pending(),
		"legacy cleanup 未抵达终态前 quiesce 不得提前成功。"
	)
	save_graph.settle_legacy_cleanup()
	await get_tree().process_frame
	await get_tree().process_frame
	assert_true(
		quiesce.is_successful(),
		"legacy cleanup 结算后 quiesce 必须成功排空。"
	)
	assert_false(account_system._legacy_cleanup_in_progress)
	assert_false(account_system._legacy_cleanup_runner_started)
	assert_true(
		save_graph.legacy_cleanup_evidence_read_count == 1,
		"未 dispose 的正常终态必须且只能读取一次 cleanup 证据。"
	)
	assert_true(account_system.get_last_cleanup_error() == OK)
	assert_false(account_system.get_last_legacy_cleanup_evidence().is_empty())
	account_system.dispose()


func test_cancelled_bootstrap_restores_profile_sections_and_transition_gate() -> void:
	var storage: _HangingProfileReadStorage = (
		_HangingProfileReadStorage.new()
	)
	var setup: Dictionary = await _create_setup(storage)
	var architecture_value: Variant = setup.get(&"architecture")
	assert_true(architecture_value is GFArchitecture)
	if not architecture_value is GFArchitecture:
		_dispose_setup(setup)
		return
	var architecture: GFArchitecture = architecture_value
	var save_graph: GameSaveGraphUtility = _get_save_graph(setup)
	var progress: ProgressStatsSystem = _get_progress_system(setup)
	var recorded: GameSaveSectionResult = await _record_game_result(
		progress,
		_make_result(4096, 37, 2048, 10, 24_000),
		setup,
		24_000
	)
	assert_true(recorded != null and recorded.is_successful())
	var original_profile_file: String = save_graph.get_profile_file_name()
	var original_profile_id: StringName = save_graph.get_active_profile_id()
	var original_progress: Dictionary = save_graph.get_section_data(
		GameSaveGraphUtility.PROGRESS_SECTION_ID
	).duplicate(true)
	var target_profile_file: String = (
		LocalAccountCatalogUtility.make_profile_file_name(
			GFUuid.generate_v7()
		)
	)
	storage.arm_profile_read_hang(2, true)
	var scope: GFAsyncScope = GFAsyncScope.new()
	var completion: GFAsyncCompletion = save_graph.begin_bootstrap_profile(
		target_profile_file,
		scope,
		false
	)
	assert_true(completion != null and completion.is_pending())

	for _frame: int in range(240):
		architecture.tick(0.0)
		await get_tree().process_frame
		if (
			save_graph.get_profile_file_name() == target_profile_file
			and not storage.hanging_read_operations.is_empty()
		):
			break
	assert_true(
		save_graph.get_profile_file_name() == target_profile_file
		and not storage.hanging_read_operations.is_empty(),
		"bootstrap 必须进入目标 Profile 已注册、GF 异步读取仍在途的窗口。"
	)
	assert_true(scope.cancel("test_bootstrap_cancelled_after_register"))
	assert_true(
		completion.is_cancelled(),
		"activation scope 取消必须立即冻结 bootstrap 的公开终态。"
	)
	storage.hang_profile_reads = false
	storage.complete_all_hanging_reads_with_captured_results()
	for _frame: int in range(240):
		architecture.tick(0.0)
		await get_tree().process_frame
		if not save_graph._is_profile_transition_in_progress():
			break

	assert_false(
		save_graph._is_profile_transition_in_progress(),
		"迟到 GF IO 收敛后必须释放 bootstrap transition gate。"
	)
	assert_true(
		save_graph.is_profile_loaded()
		and save_graph.get_profile_file_name() == original_profile_file
		and save_graph.get_active_profile_id() == original_profile_id,
		"取消后的 bootstrap 必须恢复原活动 Profile 身份与 loaded 状态。"
	)
	assert_true(
		save_graph.get_section_data(
			GameSaveGraphUtility.PROGRESS_SECTION_ID
		) == original_progress,
		"取消后的迟到读取不得把目标默认 section 留在运行时。"
	)
	_dispose_setup(setup)


func test_local_account_strict_shape_and_name_normalization() -> void:
	var account: LocalPlayerAccount = LocalPlayerAccount.create(
		"  玩家\u0001一号  ",
		100
	)
	assert_not_null(account)
	assert_true(account.display_name == "玩家一号")
	assert_not_null(LocalPlayerAccount.from_dict(account.to_dict()))

	var unknown_field: Dictionary = account.to_dict()
	unknown_field[&"legacy"] = true
	assert_null(
		LocalPlayerAccount.from_dict(unknown_field),
		"本地账号身份不得接受未知字段。"
	)
	assert_true(
		LocalPlayerAccount.normalize_display_name("123456789012345678901234567")
		.length() == LocalPlayerAccount.MAX_DISPLAY_NAME_LENGTH
	)


func test_async_account_operations_expose_terminal_results_without_ui_blocking() -> void:
	var setup: Dictionary = await _create_setup()
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var first: LocalPlayerAccount = accounts.get_active_account()
	assert_not_null(first)

	var create_operation: LocalAccountOperation = (
		accounts.request_create_account("异步账号")
	)
	assert_true(
		create_operation.is_pending(),
		"账号请求应先返回 pending 句柄，不在 UI 回调中同步等待磁盘。"
	)
	var create_result: LocalAccountOperationResult = (
		await _await_account_operation(create_operation, setup)
	)
	assert_true(
		create_result != null and create_result.is_successful(),
		"创建账号应到达唯一 typed success 终态。"
	)
	var second: LocalPlayerAccount = accounts.get_active_account()
	assert_not_null(second)
	assert_true(second.account_id != first.account_id)

	var rename_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_rename_account(
				second.account_id,
				"异步账号已重命名"
			),
			setup,
			"重命名账号应到达唯一 typed success 终态。"
		)
	)
	assert_not_null(rename_result)
	second = accounts.get_active_account()
	assert_true(second.display_name == "异步账号已重命名")

	var switch_operation: LocalAccountOperation = (
		accounts.request_switch_account(first.account_id)
	)
	var busy_operation: LocalAccountOperation = (
		accounts.request_switch_account(second.account_id)
	)
	assert_true(
		busy_operation.is_completed()
		and busy_operation.get_result().get_status()
		== LocalAccountOperationResult.STATUS_BUSY,
		"同一时刻只允许一个账号事务。"
	)
	var switch_result: LocalAccountOperationResult = (
		await _await_account_operation(switch_operation, setup)
	)
	assert_true(
		switch_result != null
		and switch_result.is_successful()
		and accounts.get_active_account().account_id == first.account_id,
		"异步切换应在 Profile 与目录都提交后才报告成功。"
	)
	assert_true(
		not switch_result.get_profile_evidence().is_empty(),
		"账号终态应保留 GF Save Profile 证据。"
	)

	var delete_operation: LocalAccountOperation = (
		accounts.request_delete_account(second.account_id)
	)
	var delete_result: LocalAccountOperationResult = (
		await _await_account_operation(delete_operation, setup)
	)
	assert_true(
		delete_result != null
		and delete_result.is_successful()
		and accounts.get_accounts().size() == 1,
		"异步删除应在目录与孤立 Profile 清理边界后终结。"
	)
	_assert_operation_diagnostics_terminal(
		setup,
		&"game.account_catalog_mutation"
	)
	_assert_operation_diagnostics_terminal(
		setup,
		&"game.profile_transition"
	)
	_dispose_setup(setup)


func test_architecture_shutdown_drains_accepted_account_saga_before_dependencies() -> void:
	var setup: Dictionary = await _create_setup()
	var architecture_value: Variant = setup.get(&"architecture")
	assert_true(architecture_value is GFArchitecture)
	if not architecture_value is GFArchitecture:
		_dispose_setup(setup)
		return
	var architecture: GFArchitecture = architecture_value
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var probe: _AccountEventProbe = _get_account_event_probe(setup)
	probe.reset()
	watch_signals(accounts)
	var operation: LocalAccountOperation = accounts.request_create_account(
		"关闭边界账号"
	)
	assert_true(operation.is_pending(), "账号 saga 必须在关闭请求前已被接纳。")

	var shutdown_result: GFArchitectureShutdownResult = (
		await architecture.shutdown_async(null, 5.0)
	)
	var operation_result: LocalAccountOperationResult = operation.get_result()
	assert_true(
		shutdown_result != null and shutdown_result.is_successful(),
		"GF 逆依赖 quiesce 必须在账号 saga 排空后再关闭持久化依赖。"
	)
	assert_true(
		operation.is_completed()
		and operation_result != null
		and operation_result.is_successful(),
		"关闭前已接纳的账号事务不能被 quiesce 当作新请求拒绝。"
	)
	assert_signal_emit_count(
		accounts,
		"active_account_changed",
		0,
		"quiesce 期间已接纳 saga 只能收敛 typed terminal，不再发布 UI 信号。"
	)
	assert_signal_emit_count(accounts, "account_catalog_changed", 0)
	assert_true(
		probe.active_account_event_count == 0,
		"GF runtime 关闭准入后不得再 send_event。"
	)
	_remove_setup_save_directory(setup)
	setup.clear()


func test_catalog_quiesce_rejects_new_mutations_and_drains_late_write() -> void:
	var storage: _DelayedCatalogStorage = _DelayedCatalogStorage.new()
	var clock: GFManualClock = GFManualClock.new(0, 1_000_000)
	var setup: Dictionary = await _create_setup(storage, clock)
	var architecture_value: Variant = setup.get(&"architecture")
	assert_true(architecture_value is GFArchitecture)
	if not architecture_value is GFArchitecture:
		_dispose_setup(setup)
		return
	var architecture: GFArchitecture = architecture_value
	var catalog: LocalAccountCatalogUtility = _get_account_catalog(setup)
	var request_state: Dictionary = {
		&"done": false,
		&"result": null,
	}
	storage.arm_next_catalog_write(OK)
	var request_runner: Callable = func() -> void:
		request_state[&"result"] = await catalog.create_account_async(
			"静默排空账号",
			false
		)
		request_state[&"done"] = true
	request_runner.call_deferred()
	for _frame: int in range(120):
		architecture.tick(0.0)
		await get_tree().process_frame
		if storage.has_delayed_catalog_write_started():
			break
	assert_true(
		storage.has_delayed_catalog_write_started(),
		"目录写入必须先被 GFStorage 接纳。"
	)
	assert_true(clock.advance_msec(5_001))
	for _frame: int in range(30):
		architecture.tick(0.0)
		await get_tree().process_frame
		if GFVariantData.get_option_bool(request_state, &"done"):
			break
	var request_result_value: Variant = request_state.get(&"result")
	var request_result: LocalAccountCatalogMutationResult = (
		request_result_value
		if request_result_value is LocalAccountCatalogMutationResult
		else null
	)
	assert_true(
		GFVariantData.get_option_bool(request_state, &"done")
		and request_result != null
		and request_result.is_outcome_unknown()
		and catalog.has_pending_late_storage_settlement(),
		"GF caller deadline 后目录写必须转为 outcome-unknown physical settlement。"
	)
	var blocked_result: LocalAccountCatalogMutationResult = (
		await catalog.create_account_async(
			"迟到写期间拒绝账号",
			false
		)
	)
	assert_true(
		blocked_result != null
		and not blocked_result.is_successful()
		and not blocked_result.is_outcome_unknown()
		and blocked_result.get_error_code() == ERR_BUSY,
		"既有迟到写只能让新请求确定性 BUSY，不能污染为本请求 outcome-unknown。"
	)

	var scope: GFAsyncScope = GFAsyncScope.new()
	var completion: GFAsyncCompletion = catalog.begin_quiesce(scope)
	assert_true(
		completion != null and completion.is_pending(),
		"目录存在迟到物理写时 quiesce 不得提前成功。"
	)
	var rejected_result: LocalAccountCatalogMutationResult = (
		await catalog.create_account_async(
		"静默后拒绝账号",
		false
		)
	)
	assert_true(
		rejected_result != null
		and not rejected_result.is_successful()
		and not rejected_result.is_outcome_unknown()
		and rejected_result.get_error_code() == ERR_UNAVAILABLE,
		"quiesce 后必须以确定性失败终态拒绝新目录事务。"
	)
	assert_true(catalog.get_last_error() == ERR_UNAVAILABLE)

	storage.wait_for_async_tasks()
	for _frame: int in range(120):
		architecture.tick(0.0)
		await get_tree().process_frame
		if completion.is_completed():
			break
	assert_true(
		completion.is_successful()
		and not catalog.has_pending_late_storage_settlement(),
		"迟到目录写抵达真实物理终态后 quiesce 才能完成。"
	)
	_dispose_setup(setup)


func test_catalog_late_create_success_publishes_catalog_once_and_unblocks_ui() -> void:
	var storage: _DelayedCatalogStorage = _DelayedCatalogStorage.new()
	var clock: GFManualClock = GFManualClock.new(0, 1_000_000)
	var setup: Dictionary = await _create_setup(storage, clock)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var catalog: LocalAccountCatalogUtility = _get_account_catalog(setup)
	var probe: _AccountEventProbe = _get_account_event_probe(setup)
	var original: LocalPlayerAccount = accounts.get_active_account()
	watch_signals(accounts)
	watch_signals(catalog)
	storage.arm_next_catalog_write(OK)

	var operation: LocalAccountOperation = accounts.request_create_account(
		"迟到创建账号"
	)
	await _advance_catalog_operation_to_outcome_unknown(
		operation,
		setup,
		storage,
		clock
	)
	assert_true(
		operation.get_result().get_status()
		== LocalAccountOperationResult.STATUS_CATALOG_OUTCOME_UNKNOWN
	)
	assert_true(accounts.is_account_reconciliation_pending())
	assert_true(
		accounts._reconciliation_saga != null
		and accounts._reconciliation_saga.is_catalog_compensation()
		and not accounts._reconciliation_saga.is_profile_alignment(),
		"目录迟到终态必须由唯一 catalog tagged state 持有。"
	)
	assert_true(accounts.request_account_reconciliation() == ERR_BUSY)
	assert_true(
		accounts.request_account_reconciliation() == ERR_BUSY,
		"目录物理终态抵达前的重复推进请求必须幂等且不得创建 runner。"
	)
	var blocked: LocalAccountOperation = accounts.request_switch_account(
		original.account_id
	)
	assert_true(
		blocked.is_completed()
		and blocked.get_result().get_status()
		== LocalAccountOperationResult.STATUS_BUSY,
		"迟到终态收敛前，即使目标是目录当前账号也不得走 no-op。"
	)

	await _await_account_reconciliation(accounts, setup)
	assert_false(accounts.is_account_reconciliation_pending())
	assert_true(accounts.get_accounts().size() == 2)
	assert_true(accounts.get_active_account().account_id == original.account_id)
	assert_signal_emit_count(accounts, "active_account_changed", 0)
	assert_signal_emit_count(accounts, "account_catalog_changed", 1)
	assert_signal_emit_count(
		accounts,
		"account_reconciliation_state_changed",
		2
	)
	assert_signal_emitted_with_parameters(
		accounts.account_reconciliation_state_changed,
		[true],
		0
	)
	assert_signal_emitted_with_parameters(
		accounts.account_reconciliation_state_changed,
		[false],
		1
	)
	assert_signal_emit_count(catalog, "active_account_changed", 0)
	assert_signal_emit_count(catalog, "account_catalog_changed", 1)
	assert_true(probe.active_account_event_count == 0)
	assert_true(
		GFVariantData.get_option_string_name(
			accounts.get_last_reconciliation_evidence(),
			&"status"
		)
		== &"catalog_late_success_reconciled"
	)
	_dispose_setup(setup)


func test_catalog_late_switch_failure_rolls_profile_back_before_unblocking() -> void:
	var storage: _DelayedCatalogStorage = _DelayedCatalogStorage.new()
	var clock: GFManualClock = GFManualClock.new(0, 1_000_000)
	var setup: Dictionary = await _create_setup(storage, clock)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var catalog: LocalAccountCatalogUtility = _get_account_catalog(setup)
	var save_graph: GameSaveGraphUtility = _get_save_graph(setup)
	var probe: _AccountEventProbe = _get_account_event_probe(setup)
	var first: LocalPlayerAccount = accounts.get_active_account()
	var create_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_create_account("迟到切换二号"),
			setup,
			"迟到切换测试的第二账号必须先异步创建成功。"
		)
	)
	assert_not_null(create_result)
	var second: LocalPlayerAccount = accounts.get_active_account()
	probe.reset()
	watch_signals(accounts)
	watch_signals(catalog)
	storage.arm_next_catalog_write(ERR_CANT_CREATE)

	var operation: LocalAccountOperation = accounts.request_switch_account(
		first.account_id
	)
	await _advance_catalog_operation_to_outcome_unknown(
		operation,
		setup,
		storage,
		clock
	)
	assert_true(
		operation.get_result().get_status()
		== LocalAccountOperationResult.STATUS_CATALOG_OUTCOME_UNKNOWN
	)
	assert_true(
		save_graph.get_profile_file_name()
		== LocalAccountCatalogUtility.make_profile_file_name(first.account_id)
		and accounts.get_active_account().account_id == second.account_id,
		"目录写真实终态未知时会暂时存在必须协调的双边状态。"
	)
	var blocked: LocalAccountOperation = accounts.request_switch_account(
		second.account_id
	)
	assert_true(
		blocked.is_completed()
		and blocked.get_result().get_status()
		== LocalAccountOperationResult.STATUS_BUSY
	)

	await _await_account_reconciliation(accounts, setup)
	assert_false(accounts.is_account_reconciliation_pending())
	assert_true(accounts.get_active_account().account_id == second.account_id)
	assert_true(
		save_graph.get_profile_file_name()
		== LocalAccountCatalogUtility.make_profile_file_name(second.account_id),
		"目录迟到失败后必须恢复目录权威账号的 Profile，不能保留跨账号错配。"
	)
	assert_signal_emit_count(accounts, "active_account_changed", 0)
	assert_signal_emit_count(accounts, "account_catalog_changed", 0)
	assert_signal_emit_count(catalog, "active_account_changed", 0)
	assert_signal_emit_count(catalog, "account_catalog_changed", 0)
	assert_true(probe.active_account_event_count == 0)
	assert_true(
		GFVariantData.get_option_string_name(
			accounts.get_last_reconciliation_evidence(),
			&"status"
		)
		== &"catalog_late_failure_rolled_back"
	)
	_dispose_setup(setup)


func test_catalog_late_delete_active_success_publishes_one_account_change() -> void:
	var storage: _DelayedCatalogStorage = _DelayedCatalogStorage.new()
	var clock: GFManualClock = GFManualClock.new(0, 1_000_000)
	var setup: Dictionary = await _create_setup(storage, clock)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var catalog: LocalAccountCatalogUtility = _get_account_catalog(setup)
	var save_graph: GameSaveGraphUtility = _get_save_graph(setup)
	var probe: _AccountEventProbe = _get_account_event_probe(setup)
	var fallback: LocalPlayerAccount = accounts.get_active_account()
	var create_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_create_account("迟到删除账号"),
			setup,
			"迟到删除测试的目标账号必须先异步创建成功。"
		)
	)
	assert_not_null(create_result)
	var deleted: LocalPlayerAccount = accounts.get_active_account()
	var deleted_profile_file: String = (
		LocalAccountCatalogUtility.make_profile_file_name(
			deleted.account_id
		)
	)
	probe.reset()
	watch_signals(accounts)
	watch_signals(catalog)
	storage.arm_next_catalog_write(OK)

	var operation: LocalAccountOperation = accounts.request_delete_account(
		deleted.account_id
	)
	await _advance_catalog_operation_to_outcome_unknown(
		operation,
		setup,
		storage,
		clock
	)
	assert_true(
		operation.get_result().get_status()
		== LocalAccountOperationResult.STATUS_CATALOG_OUTCOME_UNKNOWN
	)
	await _await_account_reconciliation(accounts, setup)

	assert_false(accounts.is_account_reconciliation_pending())
	assert_true(accounts.get_accounts().size() == 1)
	assert_true(accounts.get_active_account().account_id == fallback.account_id)
	assert_true(
		save_graph.get_profile_file_name()
		== LocalAccountCatalogUtility.make_profile_file_name(fallback.account_id)
	)
	assert_signal_emit_count(accounts, "active_account_changed", 1)
	assert_signal_emit_count(accounts, "account_catalog_changed", 1)
	assert_signal_emit_count(catalog, "active_account_changed", 1)
	assert_signal_emit_count(catalog, "account_catalog_changed", 1)
	assert_true(probe.active_account_event_count == 1)
	assert_true(probe.last_previous_account_id == deleted.account_id)
	assert_true(probe.last_account_id == fallback.account_id)
	var deleted_profile_read: GFStorageReadResult = storage.load_data(
		deleted_profile_file
	)
	assert_true(
		not deleted_profile_read.ok
		and deleted_profile_read.error_code == ERR_FILE_NOT_FOUND,
		"目录迟到删除成功后，协调锁必须等目标 Profile 清理完成再解除。"
	)
	assert_true(
		GFVariantData.get_option_string_name(
			accounts.get_last_reconciliation_evidence(),
			&"status"
		)
		== &"catalog_late_success_cleanup_succeeded"
	)
	_dispose_setup(setup)


func test_delete_cleanup_outcome_unknown_blocks_until_late_terminal() -> void:
	var storage: _HangingProfileDeleteStorage = (
		_HangingProfileDeleteStorage.new()
	)
	var setup: Dictionary = await _create_setup(storage)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var first: LocalPlayerAccount = accounts.get_active_account()
	var create_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_create_account("清理迟到账号"),
			setup,
			"清理迟到测试的第二账号必须创建成功。"
		)
	)
	assert_not_null(create_result)
	var deleted: LocalPlayerAccount = accounts.get_active_account()
	var deleted_profile_file: String = (
		LocalAccountCatalogUtility.make_profile_file_name(
			deleted.account_id
		)
	)
	storage.arm_next_cleanup_timeout(deleted_profile_file)
	var delete_operation: LocalAccountOperation = (
		accounts.request_delete_account(deleted.account_id)
	)
	var delete_result: LocalAccountOperationResult = (
		await _await_account_operation(delete_operation, setup)
	)
	assert_true(
		delete_result != null
		and delete_result.get_status()
		== LocalAccountOperationResult.STATUS_CLEANUP_OUTCOME_UNKNOWN
		and accounts.is_account_reconciliation_pending(),
		"正常删除的 cleanup timeout 也必须建立协调锁。"
	)
	var blocked: LocalAccountOperation = accounts.request_rename_account(
		first.account_id,
		"清理未终结时不可重命名"
	)
	assert_true(
		blocked.is_completed()
		and blocked.get_result().get_status()
		== LocalAccountOperationResult.STATUS_BUSY
	)
	assert_true(
		GFVariantData.get_option_string_name(
			accounts.get_last_reconciliation_evidence(),
			&"status"
		)
		== &"cleanup_outcome_unknown"
	)
	storage.settle_cleanup_timeout(deleted_profile_file)
	await _await_account_reconciliation(accounts, setup)
	assert_true(
		GFVariantData.get_option_string_name(
			accounts.get_last_reconciliation_evidence(),
			&"status"
		)
		== &"cleanup_outcome_unknown_reconciled"
	)
	var deleted_profile_read: GFStorageReadResult = storage.load_data(
		deleted_profile_file
	)
	assert_true(
		not deleted_profile_read.ok
		and deleted_profile_read.error_code == ERR_FILE_NOT_FOUND
	)
	_dispose_setup(setup)


func test_cleanup_terminal_before_reconciliation_is_observed_by_tick_query() -> void:
	var storage: _HangingProfileDeleteStorage = (
		_HangingProfileDeleteStorage.new()
	)
	var setup: Dictionary = await _create_setup(storage)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var create_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_create_account("清理竞态账号"),
			setup,
			"清理竞态测试的第二账号必须创建成功。"
		)
	)
	assert_not_null(create_result)
	var deleted: LocalPlayerAccount = accounts.get_active_account()
	var deleted_profile_file: String = (
		LocalAccountCatalogUtility.make_profile_file_name(
			deleted.account_id
		)
	)
	storage.arm_next_cleanup_timeout(deleted_profile_file, true)
	var delete_result: LocalAccountOperationResult = (
		await _await_account_operation(
			accounts.request_delete_account(deleted.account_id),
			setup
		)
	)
	assert_true(
		delete_result != null
		and delete_result.get_status()
		== LocalAccountOperationResult.STATUS_CLEANUP_OUTCOME_UNKNOWN
		and accounts.is_account_reconciliation_pending()
	)
	await _await_account_reconciliation(accounts, setup)
	assert_true(
		GFVariantData.get_option_string_name(
			accounts.get_last_reconciliation_evidence(),
			&"status"
		)
		== &"cleanup_outcome_unknown_reconciled",
		"cleanup terminal 早于 reconciliation 建立时，tick 查询必须发现所有权已释放。"
	)
	_dispose_setup(setup)


func test_delete_known_cleanup_failure_retries_explicitly_without_republishing() -> void:
	var save_graph: _ScriptedRollbackSaveGraph = (
		_ScriptedRollbackSaveGraph.new()
	)
	var setup: Dictionary = await _create_setup(null, null, save_graph)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var first: LocalPlayerAccount = accounts.get_active_account()
	var create_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_create_account("待删除确定性清理账号"),
			setup,
			"删除清理重试测试必须先创建第二账号。"
		)
	)
	assert_not_null(create_result)
	var deleted: LocalPlayerAccount = accounts.get_active_account()
	var probe: _AccountEventProbe = _get_account_event_probe(setup)
	probe.reset()
	watch_signals(accounts)
	save_graph.cleanup_retry_error = ERR_CANT_CREATE

	var delete_result: LocalAccountOperationResult = await _await_account_operation(
		accounts.request_delete_account(deleted.account_id),
		setup
	)
	assert_true(
		delete_result != null
		and delete_result.get_status()
		== LocalAccountOperationResult.STATUS_CLEANUP_FAILED
		and accounts.is_account_reconciliation_pending()
		and accounts.get_active_account().account_id == first.account_id
	)
	assert_signal_emit_count(accounts, "active_account_changed", 1)
	assert_signal_emit_count(accounts, "account_catalog_changed", 1)
	assert_true(probe.active_account_event_count == 1)
	var blocked: LocalAccountOperation = accounts.request_rename_account(
		first.account_id,
		"DELETE 清理失败保持 gate"
	)
	assert_true(
		blocked.is_completed()
		and blocked.get_result().get_status()
		== LocalAccountOperationResult.STATUS_BUSY
	)
	var architecture_value: Variant = setup.get(&"architecture")
	if not architecture_value is GFArchitecture:
		assert_true(false, "测试 setup 缺少 GFArchitecture。")
		_dispose_setup(setup)
		return
	var architecture: GFArchitecture = architecture_value
	for _frame: int in range(12):
		architecture.tick(1.0 / 60.0)
		await get_tree().process_frame
	assert_true(
		save_graph.cleanup_profile_calls.size() == 1,
		"DELETE 确定性清理失败不能逐帧自动重试。"
	)

	save_graph.cleanup_retry_error = OK
	assert_true(accounts.request_account_reconciliation() == OK)
	await _await_account_reconciliation(accounts, setup)
	assert_true(save_graph.cleanup_profile_calls.size() == 2)
	assert_signal_emit_count(accounts, "active_account_changed", 1)
	assert_signal_emit_count(accounts, "account_catalog_changed", 1)
	assert_true(
		probe.active_account_event_count == 1,
		"DELETE cleanup retry 成功不得重复发布账号删除事件。"
	)
	_dispose_setup(setup)


func test_create_profile_failure_cleanup_timeout_keeps_account_gate() -> void:
	var save_graph: _ScriptedRollbackSaveGraph = (
		_ScriptedRollbackSaveGraph.new()
	)
	var setup: Dictionary = await _create_setup(null, null, save_graph)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var previous: LocalPlayerAccount = accounts.get_active_account()
	save_graph.next_activation_error = ERR_CANT_OPEN
	save_graph.timeout_next_cleanup = true
	save_graph.cleanup_retry_error = ERR_CANT_CREATE

	var result: LocalAccountOperationResult = await _await_account_operation(
		accounts.request_create_account("创建回滚清理超时"),
		setup
	)
	assert_true(
		result != null
		and result.get_status()
		== LocalAccountOperationResult.STATUS_CLEANUP_OUTCOME_UNKNOWN
		and accounts.is_account_reconciliation_pending()
	)
	assert_true(
		save_graph.cleanup_profile_calls.size() == 1
		and save_graph.is_profile_cleanup_pending(
			save_graph.cleanup_profile_calls[0]
		),
		"CREATE 补偿删除 outcome-unknown 时必须保留精确 Profile 路径。"
	)
	var blocked: LocalAccountOperation = accounts.request_rename_account(
		previous.account_id,
		"清理终态前不得接受新事务"
	)
	assert_true(
		blocked.is_completed()
		and blocked.get_result().get_status()
		== LocalAccountOperationResult.STATUS_BUSY,
		"CREATE cleanup reconciliation 必须继续持有账号级协调锁。"
	)

	save_graph.settle_cleanup_timeout()
	await _await_reconciliation_status(
		accounts,
		setup,
		&"create_rollback_cleanup_retry_required"
	)
	assert_true(save_graph.cleanup_profile_calls.size() == 2)
	assert_true(
		GFVariantData.get_option_string_name(
			accounts.get_last_reconciliation_evidence(),
			&"status"
		)
		== &"create_rollback_cleanup_retry_required",
		"迟到清理的确定性失败必须保留显式可重试补偿状态。"
	)
	assert_true(
		accounts.get_accounts().size() == 1
		and accounts.get_active_account().account_id == previous.account_id
		and accounts.is_account_reconciliation_pending()
		and accounts.get_last_cleanup_error() == ERR_CANT_CREATE,
		"派生清理已知失败不得把已回滚删除的候选账号重新插回目录。"
	)
	var architecture_value: Variant = setup.get(&"architecture")
	if not architecture_value is GFArchitecture:
		assert_true(false, "测试 setup 缺少 GFArchitecture。")
		_dispose_setup(setup)
		return
	var architecture: GFArchitecture = architecture_value
	for _frame: int in range(12):
		architecture.tick(1.0 / 60.0)
		await get_tree().process_frame
	assert_true(
		save_graph.cleanup_profile_calls.size() == 2,
		"确定性失败不能由 tick 自动形成 cleanup 热循环。"
	)
	save_graph.cleanup_retry_error = OK
	assert_true(accounts.request_account_reconciliation() == OK)
	await _await_account_reconciliation(accounts, setup)
	assert_true(
		save_graph.cleanup_profile_calls.size() == 3
		and accounts.get_last_cleanup_error() == OK
		and GFVariantData.get_option_string_name(
			accounts.get_last_reconciliation_evidence(),
			&"status"
		) == &"create_rollback_cleanup_reconciled"
	)
	_dispose_setup(setup)


func test_create_catalog_activation_failure_cleanup_timeout_reconciles() -> void:
	var save_graph: _ScriptedRollbackSaveGraph = (
		_ScriptedRollbackSaveGraph.new()
	)
	var catalog: _ScriptedRollbackCatalog = _ScriptedRollbackCatalog.new()
	var setup: Dictionary = await _create_setup(
		null,
		null,
		save_graph,
		true,
		catalog
	)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var previous: LocalPlayerAccount = accounts.get_active_account()
	var probe: _AccountEventProbe = _get_account_event_probe(setup)
	probe.reset()
	watch_signals(accounts)
	catalog.next_set_active_error = ERR_CANT_CREATE
	save_graph.timeout_next_cleanup = true

	var result: LocalAccountOperationResult = await _await_account_operation(
		accounts.request_create_account("激活回滚清理超时"),
		setup
	)
	assert_true(
		result != null
		and result.get_status()
		== LocalAccountOperationResult.STATUS_CLEANUP_OUTCOME_UNKNOWN
		and accounts.is_account_reconciliation_pending()
	)
	assert_true(
		accounts.get_accounts().size() == 1
		and accounts.get_active_account().account_id == previous.account_id
		and save_graph.cleanup_profile_calls.size() == 1
	)

	save_graph.settle_cleanup_timeout()
	await _await_account_reconciliation(accounts, setup)
	assert_true(save_graph.cleanup_profile_calls.size() == 2)
	assert_true(
		GFVariantData.get_option_string_name(
			accounts.get_last_reconciliation_evidence(),
			&"status"
		)
		== &"create_rollback_cleanup_reconciled"
	)
	assert_signal_emit_count(accounts, "active_account_changed", 0)
	assert_signal_emit_count(accounts, "account_catalog_changed", 0)
	assert_true(
		probe.active_account_event_count == 0,
		"创建补偿清理收敛不得发布一次虚假的账号创建或切换成功事件。"
	)
	_dispose_setup(setup)


func test_create_known_cleanup_failure_requires_one_explicit_retry() -> void:
	var save_graph: _ScriptedRollbackSaveGraph = (
		_ScriptedRollbackSaveGraph.new()
	)
	var setup: Dictionary = await _create_setup(null, null, save_graph)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var previous: LocalPlayerAccount = accounts.get_active_account()
	save_graph.next_activation_error = ERR_CANT_OPEN
	save_graph.cleanup_retry_error = ERR_CANT_CREATE

	var result: LocalAccountOperationResult = await _await_account_operation(
		accounts.request_create_account("创建确定性清理失败"),
		setup
	)
	assert_true(
		result != null
		and result.get_status()
		== LocalAccountOperationResult.STATUS_ROLLBACK_FAILED
		and accounts.is_account_reconciliation_pending()
		and accounts.get_last_cleanup_error() == ERR_CANT_CREATE
	)
	assert_true(save_graph.cleanup_profile_calls.size() == 1)
	var blocked: LocalAccountOperation = accounts.request_rename_account(
		previous.account_id,
		"确定性清理失败时保持 gate"
	)
	assert_true(
		blocked.is_completed()
		and blocked.get_result().get_status()
		== LocalAccountOperationResult.STATUS_BUSY
	)
	var architecture_value: Variant = setup.get(&"architecture")
	if not architecture_value is GFArchitecture:
		assert_true(false, "测试 setup 缺少 GFArchitecture。")
		_dispose_setup(setup)
		return
	var architecture: GFArchitecture = architecture_value
	for _frame: int in range(12):
		architecture.tick(1.0 / 60.0)
		await get_tree().process_frame
	assert_true(save_graph.cleanup_profile_calls.size() == 1)

	save_graph.cleanup_retry_error = OK
	assert_true(accounts.request_account_reconciliation() == OK)
	await _await_account_reconciliation(accounts, setup)
	assert_true(
		save_graph.cleanup_profile_calls.size() == 2
		and not accounts.is_account_reconciliation_pending()
		and accounts.get_last_cleanup_error() == OK
	)
	_dispose_setup(setup)


func test_create_catalog_rollback_known_failure_does_not_delete_profile() -> void:
	var save_graph: _ScriptedRollbackSaveGraph = (
		_ScriptedRollbackSaveGraph.new()
	)
	var catalog: _ScriptedRollbackCatalog = _ScriptedRollbackCatalog.new()
	var setup: Dictionary = await _create_setup(
		null,
		null,
		save_graph,
		true,
		catalog
	)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var probe: _AccountEventProbe = _get_account_event_probe(setup)
	probe.reset()
	watch_signals(accounts)
	save_graph.next_activation_error = ERR_CANT_OPEN
	catalog.next_delete_error = ERR_CANT_CREATE

	var result: LocalAccountOperationResult = await _await_account_operation(
		accounts.request_create_account("目录回滚已知失败"),
		setup
	)
	assert_true(
		result != null
		and result.get_status()
		== LocalAccountOperationResult.STATUS_ROLLBACK_FAILED
		and result.get_error_code() == ERR_CANT_CREATE
	)
	assert_true(
		save_graph.cleanup_profile_calls.is_empty(),
		"目录仍引用候选账号时绝不能启动 Profile 补偿删除。"
	)
	assert_true(
		accounts.get_accounts().size() == 2
		and not accounts.is_account_reconciliation_pending()
	)
	assert_signal_emit_count(accounts, "active_account_changed", 0)
	assert_signal_emit_count(accounts, "account_catalog_changed", 1)
	assert_true(
		probe.active_account_event_count == 0,
		"补偿目录删除确定性失败只暴露残留目录项，不得冒充账号激活。"
	)
	_dispose_setup(setup)


func test_create_catalog_rollback_late_success_deletes_profile_after_settle() -> void:
	var save_graph: _ScriptedRollbackSaveGraph = (
		_ScriptedRollbackSaveGraph.new()
	)
	var catalog: _ScriptedRollbackCatalog = _ScriptedRollbackCatalog.new()
	var setup: Dictionary = await _create_setup(
		null,
		null,
		save_graph,
		true,
		catalog
	)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var previous: LocalPlayerAccount = accounts.get_active_account()
	var probe: _AccountEventProbe = _get_account_event_probe(setup)
	probe.reset()
	watch_signals(accounts)
	save_graph.next_activation_error = ERR_CANT_OPEN
	catalog.timeout_next_delete = true

	var result: LocalAccountOperationResult = await _await_account_operation(
		accounts.request_create_account("目录回滚迟到成功"),
		setup
	)
	assert_true(
		result != null
		and result.get_status()
		== LocalAccountOperationResult.STATUS_CATALOG_OUTCOME_UNKNOWN
		and accounts.is_account_reconciliation_pending()
		and save_graph.cleanup_profile_calls.is_empty(),
		"目录删除物理结果未知时不得抢先删除 Profile。"
	)
	save_graph.cleanup_retry_error = ERR_CANT_CREATE
	catalog.settle_pending_delete(true)
	await _await_reconciliation_status(
		accounts,
		setup,
		&"create_rollback_cleanup_retry_required"
	)
	assert_true(
		save_graph.cleanup_profile_calls.size() == 1
		and accounts.get_accounts().size() == 1
		and accounts.get_active_account().account_id == previous.account_id
		and accounts.is_account_reconciliation_pending()
	)
	assert_true(
		GFVariantData.get_option_string_name(
			accounts.get_last_reconciliation_evidence(),
			&"status"
		)
		== &"create_rollback_cleanup_retry_required"
	)
	var architecture_value: Variant = setup.get(&"architecture")
	if not architecture_value is GFArchitecture:
		assert_true(false, "测试 setup 缺少 GFArchitecture。")
		_dispose_setup(setup)
		return
	var architecture: GFArchitecture = architecture_value
	for _frame: int in range(12):
		architecture.tick(1.0 / 60.0)
		await get_tree().process_frame
	assert_true(save_graph.cleanup_profile_calls.size() == 1)
	assert_signal_emit_count(accounts, "active_account_changed", 0)
	assert_signal_emit_count(accounts, "account_catalog_changed", 0)
	assert_true(
		probe.active_account_event_count == 0,
		"创建补偿目录迟到成功只完成撤销，不得冒充一次账号创建成功。"
	)
	save_graph.cleanup_retry_error = OK
	assert_true(accounts.request_account_reconciliation() == OK)
	await _await_account_reconciliation(accounts, setup)
	assert_true(
		save_graph.cleanup_profile_calls.size() == 2
		and GFVariantData.get_option_string_name(
			accounts.get_last_reconciliation_evidence(),
			&"status"
		) == &"create_rollback_cleanup_reconciled"
	)
	assert_signal_emit_count(accounts, "active_account_changed", 0)
	assert_signal_emit_count(accounts, "account_catalog_changed", 0)
	assert_true(probe.active_account_event_count == 0)
	_dispose_setup(setup)


func test_create_catalog_rollback_late_failure_preserves_profile() -> void:
	var save_graph: _ScriptedRollbackSaveGraph = (
		_ScriptedRollbackSaveGraph.new()
	)
	var catalog: _ScriptedRollbackCatalog = _ScriptedRollbackCatalog.new()
	var setup: Dictionary = await _create_setup(
		null,
		null,
		save_graph,
		true,
		catalog
	)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var probe: _AccountEventProbe = _get_account_event_probe(setup)
	probe.reset()
	watch_signals(accounts)
	save_graph.next_activation_error = ERR_CANT_OPEN
	catalog.timeout_next_delete = true

	var result: LocalAccountOperationResult = await _await_account_operation(
		accounts.request_create_account("目录回滚迟到失败"),
		setup
	)
	assert_true(
		result != null
		and result.get_status()
		== LocalAccountOperationResult.STATUS_CATALOG_OUTCOME_UNKNOWN
	)
	catalog.settle_pending_delete(false)
	await _await_account_reconciliation(accounts, setup)
	assert_true(
		save_graph.cleanup_profile_calls.is_empty(),
		"目录迟到失败后候选账号仍属目录，Profile 必须保留。"
	)
	assert_true(
		accounts.get_accounts().size() == 2
		and GFVariantData.get_option_string_name(
			accounts.get_last_reconciliation_evidence(),
			&"status"
		)
		== &"catalog_late_failure_rolled_back"
	)
	assert_signal_emit_count(accounts, "active_account_changed", 0)
	assert_signal_emit_count(accounts, "account_catalog_changed", 1)
	assert_true(
		probe.active_account_event_count == 0,
		"补偿目录删除迟到失败只发布一次目录刷新。"
	)
	_dispose_setup(setup)


func test_create_set_active_late_failure_exposes_retained_candidate_once() -> void:
	var save_graph: _ScriptedRollbackSaveGraph = (
		_ScriptedRollbackSaveGraph.new()
	)
	var catalog: _ScriptedRollbackCatalog = _ScriptedRollbackCatalog.new()
	var setup: Dictionary = await _create_setup(
		null,
		null,
		save_graph,
		true,
		catalog
	)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var previous: LocalPlayerAccount = accounts.get_active_account()
	var probe: _AccountEventProbe = _get_account_event_probe(setup)
	probe.reset()
	watch_signals(accounts)
	catalog.timeout_next_set_active = true

	var result: LocalAccountOperationResult = await _await_account_operation(
		accounts.request_create_account("激活迟到失败残留账号"),
		setup
	)
	assert_true(
		result != null
		and result.get_status()
		== LocalAccountOperationResult.STATUS_CATALOG_OUTCOME_UNKNOWN
		and result.get_account() != null
		and accounts.is_account_reconciliation_pending()
	)
	var retained: LocalPlayerAccount = result.get_account()
	catalog.settle_pending_set_active(false)
	await _await_account_reconciliation(accounts, setup)
	assert_true(
		accounts.get_accounts().size() == 2
		and catalog.get_account(retained.account_id) != null
		and accounts.get_active_account().account_id == previous.account_id
	)
	assert_signal_emit_count(accounts, "active_account_changed", 0)
	assert_signal_emit_count(accounts, "account_catalog_changed", 1)
	assert_true(
		probe.active_account_event_count == 0,
		"set_active 迟到失败只暴露仍由目录持有的候选账号。"
	)
	_dispose_setup(setup)


func test_profile_outcome_unknown_keeps_account_and_path_until_late_settle() -> void:
	var storage: _HangingProfileStorage = _HangingProfileStorage.new()
	var clock: GFManualClock = GFManualClock.new(0, 1_000_000)
	var setup: Dictionary = await _create_setup(storage, clock)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var save_graph: GameSaveGraphUtility = _get_save_graph(setup)
	watch_signals(accounts)
	var architecture_value: Variant = setup.get(&"architecture")
	assert_true(architecture_value is GFArchitecture)
	var architecture: GFArchitecture = architecture_value
	storage.hang_profile_writes = true
	var operation: LocalAccountOperation = accounts.request_create_account(
		"结果未知账号"
	)
	for _frame: int in range(120):
		architecture.tick(0.0)
		await get_tree().process_frame
		if not storage.hanging_operations.is_empty():
			break
	assert_false(storage.hanging_operations.is_empty())

	for delta_msec: int in [5_000, 100, 5_000, 500, 5_000, 1_500, 5_000]:
		assert_true(clock.advance_msec(delta_msec))
		architecture.tick(0.0)
		await get_tree().process_frame

	var result: LocalAccountOperationResult = operation.get_result()
	assert_not_null(result)
	assert_true(
		result != null
		and result.get_status()
		== LocalAccountOperationResult.STATUS_PROFILE_OUTCOME_UNKNOWN,
		"写入重试耗尽且仍有迟到请求时必须报告专门 outcome_unknown。"
	)
	var unknown_account: LocalPlayerAccount = (
		result.get_account() if result != null else null
	)
	assert_not_null(unknown_account)
	if unknown_account == null:
		_dispose_setup(setup)
		return
	var profile_file: String = (
		LocalAccountCatalogUtility.make_profile_file_name(
			unknown_account.account_id
		)
	)
	var busy_cleanup_error: Error = await _await_profile_cleanup(
		save_graph,
		profile_file,
		setup
	)
	assert_true(
		accounts.get_accounts().size() == 2
		and busy_cleanup_error == ERR_BUSY,
		"结果未知时必须保留目录项、框架注册和路径所有权。"
	)
	assert_true(
		accounts.is_account_reconciliation_pending()
		and accounts.request_account_reconciliation() == ERR_BUSY,
		"Profile 迟到终态未收敛前必须保留账号协调锁。"
	)
	var blocked_operation: LocalAccountOperation = (
		accounts.request_rename_account(
			unknown_account.account_id,
			"不应在迟到写期间重命名"
		)
	)
	assert_true(
		blocked_operation.is_completed()
		and blocked_operation.get_result().get_status()
		== LocalAccountOperationResult.STATUS_BUSY,
		"Profile outcome_unknown 后不得接受新的账号事务。"
	)

	storage.complete_all_hanging(OK)
	await _await_account_reconciliation(accounts, setup)
	assert_true(
		GFVariantData.get_option_string_name(
			accounts.get_last_reconciliation_evidence(),
			&"status"
		)
		== &"profile_outcome_unknown_reconciled"
	)
	assert_signal_emit_count(accounts, "active_account_changed", 0)
	assert_signal_emit_count(accounts, "account_catalog_changed", 1)
	var settled_cleanup_error: Error = await _await_profile_cleanup(
		save_graph,
		profile_file,
		setup
	)
	assert_true(
		settled_cleanup_error == OK,
		"所有迟到写入终结后才允许注销并清理该 Profile 路径。"
	)
	_dispose_setup(setup)


func test_profile_reconciliation_publishes_late_active_create_once() -> void:
	var storage: _HangingProfileStorage = _HangingProfileStorage.new()
	var clock: GFManualClock = GFManualClock.new(0, 1_000_000)
	var setup: Dictionary = await _create_setup(storage, clock)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var catalog: LocalAccountCatalogUtility = _get_account_catalog(setup)
	var save_graph: GameSaveGraphUtility = _get_save_graph(setup)
	var probe: _AccountEventProbe = _get_account_event_probe(setup)
	var previous: LocalPlayerAccount = accounts.get_active_account()
	watch_signals(accounts)
	storage.hang_profile_writes = true
	var operation: LocalAccountOperation = accounts.request_create_account(
		"迟到激活账号"
	)
	await _advance_profile_operation_to_outcome_unknown(
		operation,
		setup,
		storage,
		clock
	)
	var result: LocalAccountOperationResult = operation.get_result()
	var created: LocalPlayerAccount = (
		result.get_account() if result != null else null
	)
	assert_not_null(created)
	if created == null:
		_dispose_setup(setup)
		return
	assert_true(
		accounts._reconciliation_saga != null
		and accounts._reconciliation_saga.is_profile_alignment()
		and not accounts._reconciliation_saga.is_catalog_compensation(),
		"Profile 结果未知必须由唯一 profile tagged state 持有。"
	)
	assert_true(accounts.request_account_reconciliation() == ERR_BUSY)
	assert_true(
		accounts.request_account_reconciliation() == ERR_BUSY,
		"GF Profile 未 settled-idle 时重复推进不得创建第二个 runner。"
	)
	assert_true(
		await _await_catalog_activation(
			catalog,
			created.account_id,
			setup
		)
		== OK
	)
	assert_true(
		catalog.get_active_account_id() == created.account_id
		and save_graph.get_profile_file_name()
		== LocalAccountCatalogUtility.make_profile_file_name(
			previous.account_id
		)
	)
	probe.reset()
	storage.hang_profile_writes = false
	storage.complete_all_hanging(OK)
	await _await_account_reconciliation(accounts, setup)
	assert_true(
		save_graph.get_profile_file_name()
		== LocalAccountCatalogUtility.make_profile_file_name(
			created.account_id
		)
	)
	assert_signal_emit_count(accounts, "active_account_changed", 1)
	assert_signal_emit_count(accounts, "account_catalog_changed", 1)
	assert_signal_emit_count(
		accounts,
		"account_reconciliation_state_changed",
		2
	)
	assert_signal_emitted_with_parameters(
		accounts.account_reconciliation_state_changed,
		[true],
		0
	)
	assert_signal_emitted_with_parameters(
		accounts.account_reconciliation_state_changed,
		[false],
		1
	)
	assert_true(
		probe.active_account_event_count == 1
		and probe.last_previous_account_id == previous.account_id
		and probe.last_account_id == created.account_id,
		"目录权威账号已是迟到创建账号时，协调成功必须只发布一次账号切换事件。"
	)
	_dispose_setup(setup)


func test_accounts_keep_independent_profiles_and_mode_summaries() -> void:
	var setup: Dictionary = await _create_setup()
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var progress: ProgressStatsSystem = _get_progress_system(setup)
	var first: LocalPlayerAccount = accounts.get_active_account()
	assert_not_null(first)
	assert_true(progress.set_high_score(_MODE_ID, _BOARD_KEY, 1024) == OK)

	var create_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_create_account("第二位玩家"),
			setup,
			"第二位玩家必须通过类型化账号事务创建成功。"
		)
	)
	assert_not_null(create_result)
	var second: LocalPlayerAccount = accounts.get_active_account()
	assert_not_null(second)
	assert_true(second.account_id != first.account_id)
	assert_true(
		progress.get_high_score(_MODE_ID, _BOARD_KEY) == 0,
		"新账号必须从独立空 Profile 开始。"
	)
	assert_true(progress.set_high_score(_MODE_ID, _BOARD_KEY, 2048) == OK)
	var switch_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_switch_account(first.account_id),
			setup,
			"切回首个账号必须通过类型化账号事务成功。"
		)
	)
	assert_not_null(switch_result)
	assert_true(
		progress.get_high_score(_MODE_ID, _BOARD_KEY) == 1024,
		"切回账号必须恢复其独立统计。"
	)
	var profile_snapshot: Dictionary = await _await_progress_snapshot(
		progress,
		setup
	)
	var summaries: Array[Dictionary] = (
		progress.get_profile_mode_summaries(
			profile_snapshot,
			first.account_id
		)
	)
	assert_true(summaries.size() == 1)
	assert_true(
		GFVariantData.get_option_int(summaries[0], &"best_score", 0)
		== 1024
	)

	_dispose_setup(setup)


func test_deleting_active_account_rolls_back_without_transient_signals() -> void:
	var storage: _FailingCatalogStorage = _FailingCatalogStorage.new()
	var setup: Dictionary = await _create_setup(storage)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var catalog: LocalAccountCatalogUtility = _get_account_catalog(setup)
	var save_graph: GameSaveGraphUtility = _get_save_graph(setup)
	var progress: ProgressStatsSystem = _get_progress_system(setup)
	var first: LocalPlayerAccount = accounts.get_active_account()
	assert_not_null(first)
	assert_true(progress.set_high_score(_MODE_ID, _BOARD_KEY, 1024) == OK)
	var create_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_create_account("删除回滚账号"),
			setup,
			"删除回滚测试的目标账号必须先异步创建成功。"
		)
	)
	assert_not_null(create_result)
	var deleted_candidate: LocalPlayerAccount = accounts.get_active_account()
	assert_not_null(deleted_candidate)
	assert_true(deleted_candidate.account_id != first.account_id)
	assert_true(progress.set_high_score(_MODE_ID, _BOARD_KEY, 2048) == OK)

	var accounts_before: Array[Dictionary] = _snapshot_accounts(accounts)
	var profile_before: String = save_graph.get_profile_file_name()
	var catalog_save_attempts_before: int = (
		storage.catalog_save_attempt_count
	)
	watch_signals(accounts)
	watch_signals(catalog)
	storage.next_catalog_save_error = ERR_CANT_CREATE

	var delete_result: LocalAccountOperationResult = (
		await _await_account_operation(
			accounts.request_delete_account(deleted_candidate.account_id),
			setup
		)
	)
	assert_true(
		delete_result != null
		and delete_result.get_status()
		== LocalAccountOperationResult.STATUS_CATALOG_FAILED
		and delete_result.get_error_code() == ERR_CANT_CREATE
	)
	assert_true(
		accounts.get_active_account().account_id
		== deleted_candidate.account_id,
		"目录删除失败后必须恢复原当前账号。"
	)
	assert_true(
		catalog.get_active_account_id() == deleted_candidate.account_id
	)
	assert_true(save_graph.get_profile_file_name() == profile_before)
	assert_true(
		progress.get_high_score(_MODE_ID, _BOARD_KEY) == 2048,
		"Profile 回滚后必须恢复原当前账号的 section 内存状态。"
	)
	assert_true(
		storage.catalog_save_attempt_count
		== catalog_save_attempts_before + 1,
		"删除当前账号应只提交一次原子目录写入。"
	)
	assert_true(
		GFVariantData.get_option_string(
			storage.last_failed_catalog_payload,
			&"active_account_id"
		) == first.account_id,
		"故障必须发生在已切换回退账号并移除目标账号的目录提交阶段。"
	)
	var attempted_accounts: Array = GFVariantData.get_option_array(
		storage.last_failed_catalog_payload,
		&"accounts"
	)
	assert_true(attempted_accounts.size() == 1)
	if attempted_accounts.size() == 1:
		assert_true(
			GFVariantData.get_option_string(
				GFVariantData.as_dictionary(attempted_accounts[0]),
				&"account_id"
			) == first.account_id
		)
	assert_true(
		_snapshot_accounts(accounts) == accounts_before,
		"账号集合、排序和时间戳必须完整回滚。"
	)
	assert_signal_emit_count(accounts, "active_account_changed", 0)
	assert_signal_emit_count(accounts, "account_catalog_changed", 0)
	assert_signal_emit_count(catalog, "active_account_changed", 0)
	assert_signal_emit_count(catalog, "account_catalog_changed", 0)

	_dispose_setup(setup)


func test_async_delete_catalog_failure_rolls_back_without_success_signal() -> void:
	var storage: _FailingCatalogStorage = _FailingCatalogStorage.new()
	var setup: Dictionary = await _create_setup(storage)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var catalog: LocalAccountCatalogUtility = _get_account_catalog(setup)
	var first: LocalPlayerAccount = accounts.get_active_account()
	var create_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_create_account("异步删除故障账号"),
			setup,
			"异步删除故障测试的目标账号必须先创建成功。"
		)
	)
	assert_not_null(create_result)
	var target: LocalPlayerAccount = accounts.get_active_account()
	var accounts_before: Array[Dictionary] = _snapshot_accounts(accounts)
	watch_signals(accounts)
	watch_signals(catalog)
	storage.next_catalog_save_error = ERR_CANT_CREATE

	var operation: LocalAccountOperation = accounts.request_delete_account(
		target.account_id
	)
	var result: LocalAccountOperationResult = await _await_account_operation(
		operation,
		setup
	)

	assert_not_null(result)
	assert_true(
		result != null
		and result.get_status()
		== LocalAccountOperationResult.STATUS_CATALOG_FAILED
		and result.get_error_code() == ERR_CANT_CREATE,
		"异步目录写失败必须产生 typed catalog_failed 终态。"
	)
	assert_true(
		accounts.get_active_account().account_id == target.account_id
		and _snapshot_accounts(accounts) == accounts_before,
		"异步目录失败后必须恢复原 Profile 与目录权威状态。"
	)
	assert_signal_emit_count(accounts, "active_account_changed", 0)
	assert_signal_emit_count(accounts, "account_catalog_changed", 0)
	assert_signal_emit_count(catalog, "active_account_changed", 0)
	assert_signal_emit_count(catalog, "account_catalog_changed", 0)
	assert_true(first.account_id != target.account_id)
	_dispose_setup(setup)


func test_device_leaderboard_uses_each_accounts_best_result() -> void:
	var setup: Dictionary = await _create_setup()
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var progress: ProgressStatsSystem = _get_progress_system(setup)
	var first: LocalPlayerAccount = accounts.get_active_account()
	var first_save: GameSaveSectionResult = await _record_game_result(
		progress,
		_make_result(4096, 40, 2048, 100, 61_000),
		setup,
		61_000
	)
	var second_save: GameSaveSectionResult = await _record_game_result(
		progress,
		_make_result(2048, 30, 1024, 101, 42_000),
		setup,
		42_000
	)
	assert_true(first_save != null and first_save.is_successful())
	assert_true(second_save != null and second_save.is_successful())

	var create_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_create_account("榜单二号"),
			setup,
			"榜单第二账号必须通过类型化账号事务创建成功。"
		)
	)
	assert_not_null(create_result)
	var second: LocalPlayerAccount = accounts.get_active_account()
	var third_save: GameSaveSectionResult = await _record_game_result(
		progress,
		_make_result(8192, 50, 4096, 102, 75_000),
		setup,
		75_000
	)
	assert_true(third_save != null and third_save.is_successful())

	var leaderboard_snapshot: Dictionary = await _await_progress_snapshot(
		progress,
		setup
	)
	var identities: Array[Dictionary] = (
		progress.get_device_leaderboard_identities(
			leaderboard_snapshot
		)
	)
	assert_true(identities.size() == 1)
	var rows: Array[Dictionary] = progress.get_device_local_leaderboard(
		leaderboard_snapshot,
		identities[0]
	)
	assert_true(rows.size() == 2)
	assert_true(
		GFVariantData.get_option_string(rows[0], &"account_id")
		== second.account_id
	)
	assert_true(
		GFVariantData.get_option_string(rows[1], &"account_id")
		== first.account_id
	)
	var first_result_value: Variant = GFVariantData.get_option_value(
		rows[1],
		&"result"
	)
	assert_true(first_result_value is GameResultRecordedData)
	if first_result_value is GameResultRecordedData:
		var first_result: GameResultRecordedData = first_result_value
		assert_true(
			first_result.score == 4096,
			"每个账号只应使用自己的最佳合格成绩。"
		)

	_dispose_setup(setup)


func test_device_progress_snapshot_reads_each_inactive_profile_once() -> void:
	var storage: _CountingProfileReadStorage = (
		_CountingProfileReadStorage.new()
	)
	var setup: Dictionary = await _create_setup(storage)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var progress: ProgressStatsSystem = _get_progress_system(setup)
	var first: LocalPlayerAccount = accounts.get_active_account()
	assert_not_null(first)
	var second_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_create_account("快照二号"),
			setup,
			"第二个快照账号应创建成功。"
		)
	)
	assert_not_null(second_result)
	var third_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_create_account("快照三号"),
			setup,
			"第三个快照账号应创建成功。"
		)
	)
	assert_not_null(third_result)
	var active: LocalPlayerAccount = accounts.get_active_account()
	assert_not_null(active)
	assert_true(progress.set_high_score(_MODE_ID, _BOARD_KEY, 8192) == OK)
	storage.reset_profile_load_request_count()

	var snapshot: Dictionary = await _await_progress_snapshot(
		progress,
		setup
	)
	assert_false(snapshot.is_empty())
	assert_true(
		storage.profile_load_request_count == 2,
		"三个账号的设备快照只应读取两个非活动 Profile。"
	)
	var summaries: Array[Dictionary] = (
		progress.get_profile_mode_summaries(snapshot, active.account_id)
	)
	assert_true(
		summaries.size() == 1
		and GFVariantData.get_option_int(
			summaries[0],
			&"best_score",
			0
		) == 8192,
		"当前账号必须使用尚未落盘也已更新的最新内存 section。"
	)
	var _first_projection: Array[Dictionary] = (
		progress.get_device_leaderboard_identities(snapshot)
	)
	var _second_projection: Array[Dictionary] = (
		progress.get_device_leaderboard_identities(snapshot)
	)
	assert_true(
		storage.profile_load_request_count == 2,
		"同一快照的重复 UI 投影不得再次读取磁盘。"
	)
	_dispose_setup(setup)


func test_device_progress_snapshot_reports_corrupt_account_as_partial() -> void:
	var storage: _CountingProfileReadStorage = (
		_CountingProfileReadStorage.new()
	)
	var setup: Dictionary = await _create_setup(storage)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var progress: ProgressStatsSystem = _get_progress_system(setup)
	var first: LocalPlayerAccount = accounts.get_active_account()
	assert_not_null(first)
	assert_true(progress.set_high_score(_MODE_ID, _BOARD_KEY, 1024) == OK)
	var create_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_create_account("部分快照账号"),
			setup,
			"部分快照测试账号应创建成功。"
		)
	)
	assert_not_null(create_result)
	var active: LocalPlayerAccount = accounts.get_active_account()
	assert_not_null(active)
	assert_true(progress.set_high_score(_MODE_ID, _BOARD_KEY, 2048) == OK)
	var corrupt_error: Error = storage.save_data(
		LocalAccountCatalogUtility.make_profile_file_name(first.account_id),
		{&"invalid_profile": true}
	)
	assert_true(corrupt_error == OK)
	storage.reset_profile_load_request_count()

	var snapshot: Dictionary = await _await_progress_snapshot(
		progress,
		setup
	)
	assert_true(
		GFVariantData.get_option_bool(snapshot, &"partial", false),
		"单个非活动账号损坏时应返回 partial 快照。"
	)
	var issues: Dictionary = GFVariantData.get_option_dictionary(
		snapshot,
		&"issues_by_account_id"
	)
	assert_true(issues.has(first.account_id))
	var summaries: Array[Dictionary] = (
		progress.get_profile_mode_summaries(snapshot, active.account_id)
	)
	assert_true(
		summaries.size() == 1
		and GFVariantData.get_option_int(
			summaries[0],
			&"best_score",
			0
		) == 2048,
		"损坏账号不得阻断当前账号的可用统计。"
	)
	_dispose_setup(setup)


func test_cancelled_device_progress_snapshot_ignores_late_storage_result() -> void:
	var storage: _HangingProfileReadStorage = (
		_HangingProfileReadStorage.new()
	)
	var setup: Dictionary = await _create_setup(storage)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var progress: ProgressStatsSystem = _get_progress_system(setup)
	var create_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_create_account("取消快照账号"),
			setup,
			"取消快照测试账号应创建成功。"
		)
	)
	assert_not_null(create_result)
	storage.hang_profile_reads = true
	var cancel_source: GFCancellationSource = GFCancellationSource.new()
	var account_catalog_snapshot: DeviceProgressAccountCatalogSnapshot = (
		accounts.capture_device_progress_account_catalog_snapshot()
	)
	assert_not_null(account_catalog_snapshot)
	var completion: GFAsyncCompletion = (
		progress.request_device_progress_snapshot(
			account_catalog_snapshot,
			cancel_source.get_token()
		)
	)
	assert_true(completion != null and completion.is_pending())
	assert_true(
		cancel_source.cancel(
			&"test_cancelled",
			{&"reason": "lifecycle"}
		)
	)
	await get_tree().process_frame
	assert_true(
		completion.is_cancelled()
		and completion.get_cancel_reason() == &"test_cancelled"
	)
	assert_true(
		progress._snapshot_contexts.is_empty(),
		"取消后必须释放批处理和所有 GFSignalConnection。"
	)
	storage.complete_all_hanging_reads(ERR_CANT_OPEN)
	var architecture_value: Variant = GFVariantData.get_option_value(
		setup,
		&"architecture"
	)
	if architecture_value is GFArchitecture:
		var architecture: GFArchitecture = architecture_value
		architecture.tick(0.0)
	await get_tree().process_frame
	assert_true(
		completion.is_cancelled(),
		"迟到存储终态不得覆盖已取消快照。"
	)
	cancel_source.dispose()
	_dispose_setup(setup)


func test_device_progress_snapshot_times_out_without_caller_token_and_ignores_late_result() -> void:
	var storage: _HangingProfileReadStorage = (
		_HangingProfileReadStorage.new()
	)
	var setup: Dictionary = await _create_setup(storage)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var progress: ProgressStatsSystem = _get_progress_system(setup)
	var create_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_create_account("超时快照账号"),
			setup,
			"超时快照测试账号应创建成功。"
		)
	)
	assert_not_null(create_result)
	storage.hang_profile_reads = true
	progress._device_snapshot_timeout_seconds = 0.02
	var account_catalog_snapshot: DeviceProgressAccountCatalogSnapshot = (
		accounts.capture_device_progress_account_catalog_snapshot()
	)
	assert_not_null(account_catalog_snapshot)
	var completion: GFAsyncCompletion = (
		progress.request_device_progress_snapshot(account_catalog_snapshot)
	)
	assert_true(completion != null and completion.is_pending())
	for _frame: int in range(120):
		if completion.is_completed():
			break
		await get_tree().process_frame

	assert_true(
		completion.is_successful(),
		"无 caller token 的挂起读取也应以可用的 partial 快照终结。"
	)
	var snapshot: Dictionary = GFVariantData.get_option_dictionary(
		{&"result": completion.get_result()},
		&"result"
	)
	assert_true(
		GFVariantData.get_option_bool(snapshot, &"partial", false)
		and GFVariantData.get_option_bool(snapshot, &"timed_out", false),
		"设备快照超时必须显式标记 partial 与 timed_out。"
	)
	var issues: Dictionary = GFVariantData.get_option_dictionary(
		snapshot,
		&"issues_by_account_id"
	)
	assert_true(issues.size() == 1)
	if not issues.is_empty():
		var issue: Dictionary = GFVariantData.as_dictionary(
			issues.values()[0]
		)
		assert_true(
			GFVariantData.get_option_string_name(
				issue,
				&"failure_kind"
			) == &"storage_read_timeout"
			and GFVariantData.get_option_int(
				issue,
				&"error_code"
			) == ERR_TIMEOUT
		)
	assert_true(
		progress._snapshot_contexts.is_empty(),
		"超时终态必须释放批处理与全部 owner-bound 连接。"
	)

	storage.complete_all_hanging_reads(ERR_CANT_OPEN)
	await get_tree().process_frame
	assert_true(
		completion.is_successful()
		and GFVariantData.get_option_bool(
			GFVariantData.as_dictionary(completion.get_result()),
			&"timed_out",
			false
		),
		"迟到存储终态不得覆盖已冻结的超时 partial 快照。"
	)
	_dispose_setup(setup)


func test_device_progress_snapshot_rejects_profile_catalog_transition_window() -> void:
	var storage: _DelayedCatalogStorage = _DelayedCatalogStorage.new()
	var setup: Dictionary = await _create_setup(storage)
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var progress: ProgressStatsSystem = _get_progress_system(setup)
	var save_graph: GameSaveGraphUtility = _get_save_graph(setup)
	var first: LocalPlayerAccount = accounts.get_active_account()
	var create_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_create_account("快照切换账号"),
			setup,
			"快照一致性测试的第二账号必须创建成功。"
		)
	)
	assert_not_null(create_result)
	var second: LocalPlayerAccount = accounts.get_active_account()
	storage.arm_next_catalog_write(OK)
	var switch_operation: LocalAccountOperation = (
		accounts.request_switch_account(first.account_id)
	)
	var architecture_value: Variant = setup.get(&"architecture")
	assert_true(architecture_value is GFArchitecture)
	if not (architecture_value is GFArchitecture):
		_dispose_setup(setup)
		return
	var architecture: GFArchitecture = architecture_value
	for _frame: int in range(300):
		architecture.tick(1.0 / 60.0)
		await get_tree().process_frame
		if storage.has_delayed_catalog_write_started():
			break
	assert_true(storage.has_delayed_catalog_write_started())
	assert_true(
		save_graph.get_profile_file_name()
		== LocalAccountCatalogUtility.make_profile_file_name(
			first.account_id
		)
		and accounts.get_active_account().account_id == second.account_id,
		"测试必须命中 Profile 已切换但目录尚未提交的事务窗口。"
	)
	var account_catalog_snapshot: DeviceProgressAccountCatalogSnapshot = (
		accounts.capture_device_progress_account_catalog_snapshot()
	)
	assert_not_null(account_catalog_snapshot)
	var completion: GFAsyncCompletion = (
		progress.request_device_progress_snapshot(account_catalog_snapshot)
	)
	assert_true(
		completion.is_failed()
		and GFVariantData.get_option_int(
			completion.get_metadata(),
			&"error_code",
			OK
		)
		== ERR_BUSY,
		"目录账号与当前 Profile 不一致时必须拒绝快照，不能错标跨账号统计。"
	)
	var transition_metadata: Dictionary = completion.get_metadata()
	assert_true(
		GFVariantData.get_option_bool(
			transition_metadata,
			&"reconciliation",
			false
		)
		and GFVariantData.get_option_string(
			transition_metadata,
			&"active_account_id"
		) == second.account_id
		and GFVariantData.get_option_string(
			transition_metadata,
			&"catalog_profile_file"
		) == LocalAccountCatalogUtility.make_profile_file_name(
			second.account_id
		)
		and GFVariantData.get_option_string(
			transition_metadata,
			&"active_profile_file"
		) == LocalAccountCatalogUtility.make_profile_file_name(
			first.account_id
		),
		"调用方冻结的目录路径必须完整保留原有 reconciliation 证据。"
	)
	var switch_result: LocalAccountOperationResult = (
		await _await_account_operation(switch_operation, setup)
	)
	assert_true(switch_result != null and switch_result.is_successful())
	_dispose_setup(setup)


func test_duration_stats_are_profile_scoped_and_persisted() -> void:
	var setup: Dictionary = await _create_setup()
	var accounts: LocalAccountSystem = _get_account_system(setup)
	var progress: ProgressStatsSystem = _get_progress_system(setup)
	var first: LocalPlayerAccount = accounts.get_active_account()
	var first_save: GameSaveSectionResult = await _record_game_result(
		progress,
		_make_result(4096, 40, 2048, 100, 61_000),
		setup,
		61_000
	)
	var second_save: GameSaveSectionResult = await _record_game_result(
		progress,
		_make_result(2048, 30, 1024, 101, 42_000),
		setup,
		42_000
	)
	assert_true(first_save != null and first_save.is_successful())
	assert_true(second_save != null and second_save.is_successful())
	var duration_snapshot: Dictionary = await _await_progress_snapshot(
		progress,
		setup
	)
	var summaries: Array[Dictionary] = progress.get_profile_mode_summaries(
		duration_snapshot,
		first.account_id
	)
	assert_true(summaries.size() == 1)
	assert_true(
		GFVariantData.get_option_int(
			summaries[0],
			&"best_duration_msec",
			0
		) == 42_000
	)
	assert_true(
		GFVariantData.get_option_int(
			summaries[0],
			&"average_duration_msec",
			0
		) == 51_500
	)
	var create_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_create_account("时长隔离账号"),
			setup,
			"时长隔离账号必须通过类型化账号事务创建成功。"
		)
	)
	assert_not_null(create_result)
	var switch_result: LocalAccountOperationResult = (
		await _await_successful_account_operation(
			accounts.request_switch_account(first.account_id),
			setup,
			"时长统计必须通过类型化账号事务切回首个账号。"
		)
	)
	assert_not_null(switch_result)
	var restored_snapshot: Dictionary = await _await_progress_snapshot(
		progress,
		setup
	)
	var restored_summaries: Array[Dictionary] = (
		progress.get_profile_mode_summaries(
			restored_snapshot,
			first.account_id
		)
	)
	assert_true(restored_summaries.size() == 1)
	assert_true(
		GFVariantData.get_option_int(
			restored_summaries[0],
			&"total_duration_msec",
			0
		) == 103_000
	)
	_dispose_setup(setup)


# --- 私有/辅助方法 ---

func _record_game_result(
	progress: ProgressStatsSystem,
	result: GameResultRecordedData,
	setup: Dictionary,
	duration_msec: int
) -> GameSaveSectionResult:
	var operation: GameSaveSectionOperation = progress.request_record_game_result(
		result,
		duration_msec
	)
	var architecture_value: Variant = GFVariantData.get_option_value(
		setup,
		&"architecture"
	)
	if not (architecture_value is GFArchitecture):
		return null
	var architecture: GFArchitecture = architecture_value
	return await GameSaveSectionOperationTestSupport.await_result(
		operation,
		architecture,
		get_tree()
	)


func _await_progress_snapshot(
	progress: ProgressStatsSystem,
	setup: Dictionary
) -> Dictionary:
	if progress == null:
		return {}
	var account_system: LocalAccountSystem = _get_account_system(setup)
	if account_system == null:
		return {}
	var account_catalog_snapshot: DeviceProgressAccountCatalogSnapshot = (
		account_system.capture_device_progress_account_catalog_snapshot()
	)
	if account_catalog_snapshot == null:
		return {}
	var completion: GFAsyncCompletion = (
		progress.request_device_progress_snapshot(account_catalog_snapshot)
	)
	if completion == null:
		return {}
	var architecture_value: Variant = GFVariantData.get_option_value(
		setup,
		&"architecture"
	)
	if architecture_value is GFArchitecture:
		var architecture: GFArchitecture = architecture_value
		for _frame: int in range(600):
			if completion.is_completed():
				break
			architecture.tick(1.0 / 60.0)
			await get_tree().process_frame
	if not completion.is_successful():
		return {}
	var result_value: Variant = completion.get_result()
	return (
		GFVariantData.as_dictionary(result_value)
		if result_value is Dictionary
		else {}
	)


func _await_profile_cleanup(
	save_graph: GameSaveGraphUtility,
	profile_file: String,
	setup: Dictionary
) -> Error:
	var result_box: Dictionary = {&"done": false, &"error_code": int(FAILED)}
	call_deferred(
		&"_capture_profile_cleanup_result",
		save_graph,
		profile_file,
		result_box
	)
	var architecture_value: Variant = GFVariantData.get_option_value(
		setup,
		&"architecture"
	)
	if architecture_value is GFArchitecture:
		var architecture: GFArchitecture = architecture_value
		for _frame: int in range(600):
			if GFVariantData.get_option_bool(result_box, &"done", false):
				break
			architecture.tick(1.0 / 60.0)
			await get_tree().process_frame
	@warning_ignore("int_as_enum_without_cast")
	return GFVariantData.get_option_int(
		result_box,
		&"error_code",
		FAILED
	)


func _capture_profile_cleanup_result(
	save_graph: GameSaveGraphUtility,
	profile_file: String,
	result_box: Dictionary
) -> void:
	var cleanup_error: Error = await save_graph.delete_inactive_profile_async(
		profile_file
	)
	result_box[&"error_code"] = int(cleanup_error)
	result_box[&"done"] = true


func _await_account_operation(
	operation: LocalAccountOperation,
	setup: Dictionary
) -> LocalAccountOperationResult:
	if operation == null:
		return null
	var architecture_value: Variant = setup.get(&"architecture")
	if not (architecture_value is GFArchitecture):
		return operation.get_result()
	var architecture: GFArchitecture = architecture_value
	for _frame: int in range(600):
		if not operation.is_pending():
			break
		architecture.tick(1.0 / 60.0)
		await get_tree().process_frame
	return operation.get_result()


func _await_successful_account_operation(
	operation: LocalAccountOperation,
	setup: Dictionary,
	failure_message: String
) -> LocalAccountOperationResult:
	var result: LocalAccountOperationResult = await _await_account_operation(
		operation,
		setup
	)
	assert_true(
		result != null and result.is_successful(),
		failure_message
	)
	return result


func _advance_catalog_operation_to_outcome_unknown(
	operation: LocalAccountOperation,
	setup: Dictionary,
	storage: _DelayedCatalogStorage,
	clock: GFManualClock
) -> void:
	var architecture_value: Variant = GFVariantData.get_option_value(
		setup,
		&"architecture"
	)
	if not (architecture_value is GFArchitecture):
		assert_true(false, "测试 setup 缺少 GFArchitecture。")
		return
	var architecture: GFArchitecture = architecture_value
	for _frame: int in range(300):
		architecture.tick(1.0 / 60.0)
		await get_tree().process_frame
		if storage.has_delayed_catalog_write_started():
			break
	assert_true(
		storage.has_delayed_catalog_write_started(),
		"目录测试写必须先进入真实 GFStorage worker。"
	)
	assert_true(clock.advance_msec(5_000))
	for _frame: int in range(60):
		architecture.tick(0.0)
		await get_tree().process_frame
		if operation.is_completed():
			break
	assert_true(
		operation.is_completed(),
		"GFStorage caller deadline 必须先产生 outcome_unknown 终态。"
	)
	var catalog: LocalAccountCatalogUtility = _get_account_catalog(setup)
	var caller_evidence: Dictionary = GFVariantData.get_option_dictionary(
		catalog.get_last_async_storage_result(),
		&"caller_result"
	)
	assert_true(
		GFVariantData.get_option_int(caller_evidence, &"status", -1)
		== GFStorageAsyncCallerResult.Status.OUTCOME_UNKNOWN
		and GFVariantData.get_option_int(caller_evidence, &"end_kind", -1)
		== GFStorageAsyncCallerResult.EndKind.DEADLINE_EXPIRED
		and GFVariantData.get_option_string_name(caller_evidence, &"reason")
		== &"deadline_expired",
		"目录 outcome-unknown 必须保留 GF caller deadline 的 typed 证据。"
	)


func _advance_profile_operation_to_outcome_unknown(
	operation: LocalAccountOperation,
	setup: Dictionary,
	storage: _HangingProfileStorage,
	clock: GFManualClock
) -> void:
	var architecture_value: Variant = setup.get(&"architecture")
	if not (architecture_value is GFArchitecture):
		assert_true(false, "测试 setup 缺少 GFArchitecture。")
		return
	var architecture: GFArchitecture = architecture_value
	for _frame: int in range(120):
		architecture.tick(0.0)
		await get_tree().process_frame
		if not storage.hanging_operations.is_empty():
			break
	assert_false(storage.hanging_operations.is_empty())
	for delta_msec: int in [5_000, 100, 5_000, 500, 5_000, 1_500, 5_000]:
		assert_true(clock.advance_msec(delta_msec))
		architecture.tick(0.0)
		await get_tree().process_frame
	assert_true(
		operation.is_completed()
		and operation.get_result().get_status()
		== LocalAccountOperationResult.STATUS_PROFILE_OUTCOME_UNKNOWN
	)


func _await_catalog_activation(
	catalog: LocalAccountCatalogUtility,
	account_id: String,
	setup: Dictionary
) -> Error:
	var result_box: Dictionary = {&"done": false, &"error_code": int(FAILED)}
	call_deferred(
		&"_capture_catalog_activation_result",
		catalog,
		account_id,
		result_box
	)
	var architecture_value: Variant = setup.get(&"architecture")
	if architecture_value is GFArchitecture:
		var architecture: GFArchitecture = architecture_value
		for _frame: int in range(600):
			if GFVariantData.get_option_bool(result_box, &"done", false):
				break
			architecture.tick(1.0 / 60.0)
			await get_tree().process_frame
	@warning_ignore("int_as_enum_without_cast")
	return GFVariantData.get_option_int(
		result_box,
		&"error_code",
		FAILED
	)


func _capture_catalog_activation_result(
	catalog: LocalAccountCatalogUtility,
	account_id: String,
	result_box: Dictionary
) -> void:
	var result: LocalAccountCatalogMutationResult = (
		await catalog.set_active_account_async(
			account_id,
			false
		)
	)
	result_box[&"error_code"] = int(
		result.get_error_code() if result != null else ERR_CANT_CREATE
	)
	result_box[&"done"] = true


func _await_account_reconciliation(
	accounts: LocalAccountSystem,
	setup: Dictionary
) -> void:
	var architecture_value: Variant = GFVariantData.get_option_value(
		setup,
		&"architecture"
	)
	if not (architecture_value is GFArchitecture):
		assert_true(false, "测试 setup 缺少 GFArchitecture。")
		return
	var architecture: GFArchitecture = architecture_value
	for _frame: int in range(600):
		architecture.tick(1.0 / 60.0)
		await get_tree().process_frame
		if not accounts.is_account_reconciliation_pending():
			break
	assert_false(
		accounts.is_account_reconciliation_pending(),
		"目录迟到终态必须在有界测试窗口内与 GF Profile 收敛。"
	)


func _await_reconciliation_status(
	accounts: LocalAccountSystem,
	setup: Dictionary,
	expected_status: StringName
) -> void:
	var architecture_value: Variant = setup.get(&"architecture")
	if not architecture_value is GFArchitecture:
		assert_true(false, "测试 setup 缺少 GFArchitecture。")
		_dispose_setup(setup)
		return
	var architecture: GFArchitecture = architecture_value
	for _frame: int in range(600):
		architecture.tick(1.0 / 60.0)
		await get_tree().process_frame
		if GFVariantData.get_option_string_name(
			accounts.get_last_reconciliation_evidence(),
			&"status"
		) == expected_status:
			break
	assert_true(
		GFVariantData.get_option_string_name(
			accounts.get_last_reconciliation_evidence(),
			&"status"
		) == expected_status,
		"账号 reconciliation 必须抵达预期证据状态 %s。" % expected_status
	)


func _make_result(
	score: int,
	steps: int,
	max_tile: int,
	played_at: int,
	duration_msec: int
) -> GameResultRecordedData:
	var result: GameResultRecordedData = GameResultRecordedData.create(
		StringName(_MODE_ID),
		_BOARD_KEY,
		_RULESET_ID,
		1,
		_RULESET_FINGERPRINT,
		played_at,
		("%d|%d|%d" % [score, played_at, duration_msec]).sha256_text(),
		GameCompetitionEligibility.create(),
		score,
		steps,
		max_tile,
		played_at,
		2048,
		max_tile >= 2048
	)
	assert_not_null(result)
	return result


func _create_setup(
	storage_override: GFStorageUtility = null,
	clock_override: GFManualClock = null,
	save_graph_override: GameSaveGraphUtility = null,
	expected_init_success: bool = true,
	account_catalog_override: LocalAccountCatalogUtility = null
) -> Dictionary:
	var architecture: GFArchitecture = GFArchitecture.new()
	var storage: GFStorageUtility = (
		storage_override
		if storage_override != null
		else GFStorageUtility.new()
	)
	storage.save_dir_name = "gut_local_profiles_%s" % (
		GFUuid.generate_v4().replace("-", "")
	)
	storage.file_format = GFStorageCodec.Format.BINARY
	storage.include_storage_metadata = true
	storage.use_integrity_checksum = true

	var clock_source: GFManualClock = (
		clock_override
		if clock_override != null
		else GFManualClock.new(0, 1_000_000)
	)
	var time_utility: GFTimeUtility = GFTimeUtility.new()
	assert_true(time_utility.set_clock(clock_source))
	var clock: GameClockUtility = GameClockUtility.new()
	assert_true(clock.set_clock(clock_source))
	assert_true(
		storage.set_async_clock_for_framework(clock_source),
		"GFStorage caller deadline 必须使用与测试架构相同的单调时钟。"
	)
	var account_catalog: LocalAccountCatalogUtility = (
		account_catalog_override
		if account_catalog_override != null
		else LocalAccountCatalogUtility.new()
	)
	var save_graph: GameSaveGraphUtility = (
		save_graph_override
		if save_graph_override != null
		else GameSaveGraphUtility.new()
	)
	assert_true(save_graph.register_section(
		GameSaveGraphUtility.PROGRESS_SECTION_ID,
		GameStatsSaveData.new(),
		GameSaveGraphUtility.SectionOrder.EARLY
	))
	var account_system: LocalAccountSystem = LocalAccountSystem.new()
	var progress_system: ProgressStatsSystem = ProgressStatsSystem.new()
	var account_event_probe: _AccountEventProbe = _AccountEventProbe.new()
	var operation_diagnostics: GFOperationDiagnosticsUtility = (
		GFOperationDiagnosticsUtility.new()
	)
	var platform_stub: GamePlatformUtility = (
		_TEST_PLATFORM_STUB_SCRIPT.new()
	)
	assert_not_null(platform_stub)

	await architecture.register_utility(GFStorageUtility, storage)
	await architecture.register_utility(GFSaveProfileStore, GFFileSaveProfileStore.new(storage))
	await architecture.register_utility(GFTimeUtility, time_utility)
	await architecture.register_utility(
		GFSaveProfileUtility,
		GFSaveProfileUtility.new()
	)
	await architecture.register_utility(GFSignalUtility, GFSignalUtility.new())
	await architecture.register_utility(GFLogUtility, GFLogUtility.new())
	await architecture.register_utility(
		GamePlatformUtility,
		platform_stub
	)
	await architecture.register_utility(GameClockUtility, clock)
	await architecture.register_utility(
		GFOperationDiagnosticsUtility,
		operation_diagnostics
	)
	await architecture.register_utility(
		LocalAccountCatalogUtility,
		account_catalog
	)
	await architecture.register_utility(
		ChunkProfileUtility,
		ChunkProfileUtility.new()
	)
	await architecture.register_utility(GameSaveGraphUtility, save_graph)
	await architecture.register_system(LocalAccountSystem, account_system)
	await architecture.register_system(ProgressStatsSystem, progress_system)
	var initialized: bool = await architecture.init()
	assert_true(
		initialized == expected_init_success,
		"测试架构 activation 终态必须符合场景预期。"
	)
	if initialized:
		architecture.register_event_owned(
			account_event_probe,
			ActiveLocalAccountChangedData,
			GFEventListener.from_method(
				account_event_probe,
				&"_on_active_account_changed",
				1
			)
		)
	return {
		&"architecture": architecture,
		&"storage": storage,
		&"account_catalog": account_catalog,
		&"save_graph": save_graph,
		&"account_system": account_system,
		&"progress_system": progress_system,
		&"account_event_probe": account_event_probe,
		&"clock": clock_source,
		&"operation_diagnostics": operation_diagnostics,
		&"initialized": initialized,
	}


func _make_isolated_activation_system(
	save_graph: GameSaveGraphUtility
) -> LocalAccountSystem:
	var account: LocalPlayerAccount = LocalPlayerAccount.create(
		"Activation Fixture",
		1_000
	)
	assert_not_null(account)
	var catalog: LocalAccountCatalogUtility = LocalAccountCatalogUtility.new()
	var catalog_accounts: Array[LocalPlayerAccount] = [account]
	catalog._accounts = catalog_accounts
	catalog._active_account_id = account.account_id
	var account_system: LocalAccountSystem = LocalAccountSystem.new()
	account_system._catalog = catalog
	account_system._save_graph = save_graph
	account_system._profile_utility = GFSaveProfileUtility.new()
	account_system._signal_utility = GFSignalUtility.new()
	return account_system


func _dispose_setup(setup: Dictionary) -> void:
	var architecture_value: Variant = setup.get(&"architecture")
	if architecture_value is GFArchitecture:
		var architecture: GFArchitecture = architecture_value
		architecture.dispose()
	_remove_setup_save_directory(setup)


func _remove_setup_save_directory(setup: Dictionary) -> void:
	var storage_value: Variant = setup.get(&"storage")
	if not storage_value is GFStorageUtility:
		return
	var storage: GFStorageUtility = storage_value
	if storage.save_dir_name.is_empty():
		return
	var save_directory: String = ProjectSettings.globalize_path(
		"user://".path_join(storage.save_dir_name)
	)
	_remove_directory_tree_absolute(save_directory)


func _remove_directory_tree_absolute(path: String) -> void:
	var directory: DirAccess = DirAccess.open(path)
	if directory == null:
		return
	directory.include_hidden = true
	directory.include_navigational = false
	var _list_error: Error = directory.list_dir_begin()
	var entry_name: String = directory.get_next()
	while not entry_name.is_empty():
		var entry_path: String = path.path_join(entry_name)
		if directory.current_is_dir():
			_remove_directory_tree_absolute(entry_path)
		else:
			var _file_remove_error: Error = DirAccess.remove_absolute(entry_path)
		entry_name = directory.get_next()
	directory.list_dir_end()
	var _directory_remove_error: Error = DirAccess.remove_absolute(path)


func _get_account_system(setup: Dictionary) -> LocalAccountSystem:
	var value: Variant = setup.get(&"account_system")
	if value is LocalAccountSystem:
		return value
	assert_true(false, "测试 setup 缺少 LocalAccountSystem。")
	return LocalAccountSystem.new()


func _get_progress_system(setup: Dictionary) -> ProgressStatsSystem:
	var value: Variant = setup.get(&"progress_system")
	if value is ProgressStatsSystem:
		return value
	assert_true(false, "测试 setup 缺少 ProgressStatsSystem。")
	return ProgressStatsSystem.new()


func _get_account_catalog(
	setup: Dictionary
) -> LocalAccountCatalogUtility:
	var value: Variant = setup.get(&"account_catalog")
	if value is LocalAccountCatalogUtility:
		return value
	assert_true(false, "测试 setup 缺少 LocalAccountCatalogUtility。")
	return LocalAccountCatalogUtility.new()


func _get_save_graph(setup: Dictionary) -> GameSaveGraphUtility:
	var value: Variant = setup.get(&"save_graph")
	if value is GameSaveGraphUtility:
		return value
	assert_true(false, "测试 setup 缺少 GameSaveGraphUtility。")
	return GameSaveGraphUtility.new()


func _get_account_event_probe(setup: Dictionary) -> _AccountEventProbe:
	var value: Variant = setup.get(&"account_event_probe")
	if value is _AccountEventProbe:
		return value
	assert_true(false, "测试 setup 缺少账号事件探针。")
	return _AccountEventProbe.new()


func _assert_operation_diagnostics_terminal(
	setup: Dictionary,
	operation_type: StringName
) -> void:
	var value: Variant = setup.get(&"operation_diagnostics")
	assert_true(
		value is GFOperationDiagnosticsUtility,
		"测试 setup 必须公开 GF 操作诊断。"
	)
	if not (value is GFOperationDiagnosticsUtility):
		return
	var diagnostics: GFOperationDiagnosticsUtility = value
	var operations: Array[Dictionary] = diagnostics.get_operations(
		0,
		{&"operation_type": operation_type}
	)
	assert_false(
		operations.is_empty(),
		"账号事务必须留下 %s 诊断终态。" % String(operation_type)
	)
	for operation: Dictionary in operations:
		assert_true(
			GFVariantData.get_option_int(
				operation,
				&"ended_ticks_usec"
			) > 0,
			"%s 诊断不得遗留非终态操作。" % String(operation_type)
		)
		assert_true(
			GFVariantData.get_option_string_name(operation, &"state")
			in [&"completed", &"failed", &"cancelled"],
			"%s 诊断状态必须属于稳定终态。" % String(operation_type)
		)
	var health: Dictionary = diagnostics.get_health_snapshot(0)
	assert_true(
		GFVariantData.get_option_int(
			health,
			&"active_operation_count"
		) == 0,
		"账号事务完成后 GF 操作诊断不得残留 active 记录。"
	)


func _snapshot_accounts(
	accounts: LocalAccountSystem
) -> Array[Dictionary]:
	var snapshots: Array[Dictionary] = []
	for account: LocalPlayerAccount in accounts.get_accounts():
		snapshots.append(account.to_dict())
	return snapshots


# --- 内部类 ---

class _AccountEventProbe extends RefCounted:
	var active_account_event_count: int = 0
	var last_previous_account_id: String = ""
	var last_account_id: String = ""


	func reset() -> void:
		active_account_event_count = 0
		last_previous_account_id = ""
		last_account_id = ""


	func _on_active_account_changed(
		payload: ActiveLocalAccountChangedData
	) -> void:
		if payload == null or payload.account == null:
			return
		active_account_event_count += 1
		last_previous_account_id = payload.previous_account_id
		last_account_id = payload.account.account_id


class _DelayedCatalogStorage extends GFStorageUtility:
	const _DELAY_MSEC: int = 180

	var _plan_mutex: Mutex = Mutex.new()
	var _delay_next_catalog_write: bool = false
	var _delayed_error: Error = OK
	var _delayed_write_started: bool = false


	## 安排下一次账号目录写入延迟后以指定错误码终结。
	## @param error_code: 延迟写入的真实终态错误码。
	func arm_next_catalog_write(error_code: Error) -> void:
		_plan_mutex.lock()
		_delay_next_catalog_write = true
		_delayed_error = error_code
		_delayed_write_started = false
		_plan_mutex.unlock()


	func has_delayed_catalog_write_started() -> bool:
		_plan_mutex.lock()
		var started: bool = _delayed_write_started
		_plan_mutex.unlock()
		return started


	func _save_data_thread(
		file_name: String,
		final_path: String,
		temp_path: String,
		backup_path: String,
		transaction_path: String,
		transaction_pending_path: String,
		transaction_commit_path: String,
		transaction_commit_pending_path: String,
		transaction_id: String,
		data: Dictionary,
		codec_options: Dictionary
	) -> Dictionary:
		var should_delay: bool = false
		var delayed_error: Error = OK
		_plan_mutex.lock()
		if (
			file_name == LocalAccountCatalogUtility.CATALOG_FILE_NAME
			and _delay_next_catalog_write
		):
			should_delay = true
			delayed_error = _delayed_error
			_delay_next_catalog_write = false
			_delayed_write_started = true
		_plan_mutex.unlock()
		if should_delay:
			OS.delay_msec(_DELAY_MSEC)
			if delayed_error != OK:
				return {&"error": delayed_error}
		return super._save_data_thread(
			file_name,
			final_path,
			temp_path,
			backup_path,
			transaction_path,
			transaction_pending_path,
			transaction_commit_path,
			transaction_commit_pending_path,
			transaction_id,
			data,
			codec_options
		)


class _FailingCatalogStorage extends GFStorageUtility:
	var next_catalog_save_error: Error = OK
	var catalog_save_attempt_count: int = 0
	var last_failed_catalog_payload: Dictionary = {}
	var _next_request_id: int = 1_000_000


	## 为账号目录写入注入一次性失败，并委托其余存储写入。
	## @param file_name: GFStorage 相对文件名。
	## @param data: 要持久化的完整数据字典。
	func save_data(file_name: String, data: Dictionary) -> Error:
		if file_name == LocalAccountCatalogUtility.CATALOG_FILE_NAME:
			catalog_save_attempt_count += 1
		if (
			file_name == LocalAccountCatalogUtility.CATALOG_FILE_NAME
			and next_catalog_save_error != OK
		):
			var scripted_error: Error = next_catalog_save_error
			next_catalog_save_error = OK
			last_failed_catalog_payload = data.duplicate(true)
			return scripted_error
		return super.save_data(file_name, data)


	## 为账号目录的请求专属异步写入注入一次性 typed 失败。
	## @param file_name: GFStorage 相对文件名。
	## @param data: 要持久化的完整数据字典。
	## @param options: 可选的异步请求选项。
	func save_data_request_async(
		file_name: String,
		data: Dictionary,
		options: GFStorageAsyncRequestOptions = null
	) -> GFStorageAsyncOperation:
		if file_name == LocalAccountCatalogUtility.CATALOG_FILE_NAME:
			catalog_save_attempt_count += 1
		if (
			file_name != LocalAccountCatalogUtility.CATALOG_FILE_NAME
			or next_catalog_save_error == OK
		):
			return super.save_data_request_async(file_name, data, options)
		var scripted_error: Error = next_catalog_save_error
		next_catalog_save_error = OK
		last_failed_catalog_payload = data.duplicate(true)
		var operation: GFStorageAsyncOperation = GFStorageAsyncOperation.new()
		var request_id: int = _next_request_id
		_next_request_id += 1
		var _operation_configured: bool = (
			operation.configure_for_framework(
				request_id,
				GFStorageAsyncOperation.OPERATION_SAVE,
				file_name
			)
		)
		assert(_operation_configured, "目录写失败夹具必须配置有效 Operation。")
		var result: GFStorageAsyncResult = GFStorageAsyncResult.new()
		var _result_configured: bool = result.configure_for_framework(
			request_id,
			GFStorageAsyncOperation.OPERATION_SAVE,
			file_name,
			false,
			scripted_error,
			null,
			GFStorageAsyncResult.WriteFailureKind.IO_FAILED
		)
		assert(_result_configured, "目录写失败夹具必须配置 typed 写失败。")
		var _completed: bool = operation.complete_for_framework(result)
		assert(_completed, "目录写失败夹具必须结算 Operation。")
		return operation


class _CountingProfileReadStorage extends GFStorageUtility:
	var profile_load_request_count: int = 0


	## 统计 Profile 异步读取请求。
	## @param file_name: GFStorage 相对文件名。
	## @param options: 可选的异步请求选项。
	func load_data_request_async(
		file_name: String,
		options: GFStorageAsyncRequestOptions = null
	) -> GFStorageAsyncOperation:
		if file_name.begins_with(
			LocalAccountCatalogUtility.PROFILE_DIRECTORY + "/"
		):
			profile_load_request_count += 1
		return super.load_data_request_async(file_name, options)


	func reset_profile_load_request_count() -> void:
		profile_load_request_count = 0


class _LegacyProfileReadCountingStorage extends GFStorageUtility:
	var legacy_profile_async_read_count: int = 0
	var legacy_profile_sync_read_count: int = 0


	## 统计 activation 调用栈是否仍同步读取旧默认 Profile。
	## @param file_name: GFStorage 相对文件名。
	func load_data(file_name: String) -> GFStorageReadResult:
		if file_name == GameSaveGraphUtility.PROFILE_FILE_NAME:
			legacy_profile_sync_read_count += 1
		return super.load_data(file_name)


	## 统计 GFSaveProfile 是否完整读取过旧默认 Profile。
	## @param file_name: GFStorage 相对文件名。
	## @param options: 可选的异步请求选项。
	func load_data_request_async(
		file_name: String,
		options: GFStorageAsyncRequestOptions = null
	) -> GFStorageAsyncOperation:
		if file_name == GameSaveGraphUtility.PROFILE_FILE_NAME:
			legacy_profile_async_read_count += 1
		return super.load_data_request_async(file_name, options)


class _HangingProfileReadStorage extends GFStorageUtility:
	var hang_profile_reads: bool = false
	var hanging_read_operations: Array[GFStorageAsyncOperation] = []
	var _capture_hanging_read_results: bool = false
	var _hang_start_request_number: int = 1
	var _profile_read_request_count: int = 0
	var _read_results_by_request_id: Dictionary = {}
	var _next_read_request_id: int = 4_000_000


	## 按需挂起 Profile 异步读取请求。
	## @param file_name: GFStorage 相对文件名。
	## @param options: 可选的异步请求选项。
	func load_data_request_async(
		file_name: String,
		options: GFStorageAsyncRequestOptions = null
	) -> GFStorageAsyncOperation:
		if (
			not hang_profile_reads
			or not file_name.begins_with(
				LocalAccountCatalogUtility.PROFILE_DIRECTORY + "/"
			)
		):
			return super.load_data_request_async(file_name, options)
		_profile_read_request_count += 1
		if _profile_read_request_count < _hang_start_request_number:
			return super.load_data_request_async(file_name, options)
		var operation: GFStorageAsyncOperation = GFStorageAsyncOperation.new()
		var request_id: int = _next_read_request_id
		_next_read_request_id += 1
		var _configured: bool = operation.configure_for_framework(
			request_id,
			GFStorageAsyncOperation.OPERATION_LOAD,
			file_name
		)
		hanging_read_operations.append(operation)
		if _capture_hanging_read_results:
			_read_results_by_request_id[request_id] = super.load_data(file_name)
		return operation


	## 从指定序号开始挂起 Profile 读取；可保留真实 typed read 作为迟到终态。
	## @param request_number: 启用后的首个挂起请求序号，从 1 开始。
	## @param capture_result: 是否在挂起时捕获真实 GFStorageReadResult。
	func arm_profile_read_hang(
		request_number: int,
		capture_result: bool = false
	) -> void:
		_profile_read_request_count = 0
		_hang_start_request_number = maxi(request_number, 1)
		_capture_hanging_read_results = capture_result
		hang_profile_reads = true


	## 以指定错误码完成全部挂起读取。
	## @param error_code: 每个读取操作的真实终态错误码。
	func complete_all_hanging_reads(error_code: Error) -> void:
		var operations: Array[GFStorageAsyncOperation] = (
			hanging_read_operations.duplicate()
		)
		hanging_read_operations.clear()
		for operation: GFStorageAsyncOperation in operations:
			if operation == null or operation.is_completed():
				continue
			var _erased_result: bool = _read_results_by_request_id.erase(
				operation.get_request_id()
			)
			var read_result: GFStorageReadResult = GFStorageReadResult.new()
			var _read_failure_configured: GFStorageReadResult = read_result.configure_failure(
				"Scripted hanging Profile read failure.",
				error_code,
				{},
				GFStorageReadResult.IntegrityStatus.NOT_CHECKED,
				0,
				GFStorageReadResult.FailureKind.IO_FAILED
			)
			var result: GFStorageAsyncResult = GFStorageAsyncResult.new()
			var _configured: bool = result.configure_for_framework(
				operation.get_request_id(),
				GFStorageAsyncOperation.OPERATION_LOAD,
				operation.get_file_name(),
				false,
				error_code,
				read_result
			)
			assert(_configured, "挂起读取夹具必须配置 typed 读取失败。")
			var _completed: bool = operation.complete_for_framework(result)
			assert(_completed, "挂起读取失败必须结算 Operation。")


	## 以挂起时捕获的真实 typed read 完成全部请求。
	func complete_all_hanging_reads_with_captured_results() -> void:
		var operations: Array[GFStorageAsyncOperation] = (
			hanging_read_operations.duplicate()
		)
		hanging_read_operations.clear()
		for operation: GFStorageAsyncOperation in operations:
			if operation == null or operation.is_completed():
				continue
			var request_id: int = operation.get_request_id()
			var read_result_value: Variant = _read_results_by_request_id.get(
				request_id
			)
			var read_result: GFStorageReadResult = (
				read_result_value
				if read_result_value is GFStorageReadResult
				else null
			)
			var _erased_result: bool = _read_results_by_request_id.erase(
				request_id
			)
			var result: GFStorageAsyncResult = GFStorageAsyncResult.new()
			var read_error: Error = (
				read_result.error_code
				if read_result != null
				else ERR_CANT_OPEN
			)
			var _configured: bool = result.configure_for_framework(
				request_id,
				GFStorageAsyncOperation.OPERATION_LOAD,
				operation.get_file_name(),
				read_result != null and read_result.ok,
				read_error,
				read_result
			)
			var _completed: bool = operation.complete_for_framework(result)


class _HangingProfileStorage extends GFStorageUtility:
	var hang_profile_writes: bool = false
	var hanging_operations: Array[GFStorageAsyncOperation] = []
	var _payloads_by_request_id: Dictionary = {}
	var _next_request_id: int = 3_000_000


	## 挂起目标 Profile opaque payload 写入，其余请求委托真实 GFStorage。
	## @param file_name: GFStorage 相对文件名。
	## @param transfer: 此 generation 的单所有者 payload transfer。
	## @param options: 可选的异步请求选项。
	func save_payload_request_async(
		file_name: String,
		transfer: GFStoragePayloadTransfer,
		options: GFStorageAsyncRequestOptions = null
	) -> GFStorageAsyncOperation:
		if (
			not hang_profile_writes
			or not file_name.begins_with(
				LocalAccountCatalogUtility.PROFILE_DIRECTORY + "/"
			)
		):
			return super.save_payload_request_async(file_name, transfer, options)
		var operation: GFStorageAsyncOperation = GFStorageAsyncOperation.new()
		var request_id: int = _next_request_id
		_next_request_id += 1
		var _configured: bool = operation.configure_for_framework(
			request_id,
			GFStorageAsyncOperation.OPERATION_SAVE,
			file_name
		)
		var attempt: Dictionary = (
			transfer.begin_attempt_for_framework(
				get_instance_id(),
				file_name,
				_get_async_file_key(file_name),
				_get_codec_options()
			)
			if transfer != null
			else {}
		)
		if not GFVariantData.get_option_bool(attempt, "ok"):
			var invalid_result: GFStorageAsyncResult = (
				GFStorageAsyncResult.new()
			)
			var _invalid_result_configured: bool = (
				invalid_result.configure_for_framework(
					request_id,
					GFStorageAsyncOperation.OPERATION_SAVE,
					file_name,
					false,
					ERR_INVALID_PARAMETER,
					null,
					GFStorageAsyncResult.WriteFailureKind.INVALID_REQUEST
				)
			)
			var _invalid_completed: bool = (
				operation.complete_for_framework(invalid_result)
			)
			return operation
		var _attempt_configured: bool = (
			operation.configure_payload_attempt_for_framework(
				transfer,
				GFVariantData.get_option_int(attempt, "attempt_id")
			)
		)
		var payload_value: Variant = attempt.get("payload")
		if not payload_value is Dictionary:
			var _attempt_finished: bool = (
				operation.finish_payload_attempt_for_framework()
			)
			var invalid_payload_result: GFStorageAsyncResult = (
				GFStorageAsyncResult.new()
			)
			var _invalid_payload_result_configured: bool = (
				invalid_payload_result.configure_for_framework(
					request_id,
					GFStorageAsyncOperation.OPERATION_SAVE,
					file_name,
					false,
					ERR_INVALID_DATA,
					null,
					GFStorageAsyncResult.WriteFailureKind.PAYLOAD_INVALID
				)
			)
			var _invalid_payload_completed: bool = (
				operation.complete_for_framework(invalid_payload_result)
			)
			return operation
		hanging_operations.append(operation)
		var payload: Dictionary = payload_value
		_payloads_by_request_id[request_id] = payload.duplicate(true)
		return operation


	## 以指定错误码完成全部挂起的 Profile 写入。
	## @param error_code: 每个挂起操作的真实终态错误码。
	func complete_all_hanging(error_code: Error) -> void:
		var operations: Array[GFStorageAsyncOperation] = (
			hanging_operations.duplicate()
		)
		hanging_operations.clear()
		for operation: GFStorageAsyncOperation in operations:
			if operation == null or operation.is_completed():
				continue
			var request_id: int = operation.get_request_id()
			var payload: Dictionary = GFVariantData.get_option_dictionary(
				_payloads_by_request_id,
				request_id
			)
			var _erased: bool = _payloads_by_request_id.erase(request_id)
			var completion_error: Error = error_code
			if completion_error == OK:
				completion_error = (
					super.save_data(operation.get_file_name(), payload)
					if not payload.is_empty()
					else ERR_INVALID_DATA
				)
			var _attempt_finished: bool = (
				operation.finish_payload_attempt_for_framework()
			)
			var result: GFStorageAsyncResult = GFStorageAsyncResult.new()
			var _configured: bool = result.configure_for_framework(
				request_id,
				GFStorageAsyncOperation.OPERATION_SAVE,
				operation.get_file_name(),
				completion_error == OK,
				completion_error,
				null,
				(
					GFStorageAsyncResult.WriteFailureKind.NONE
					if completion_error == OK
					else GFStorageAsyncResult.WriteFailureKind.IO_FAILED
				)
			)
			assert(_configured, "挂起写入夹具必须配置合法 typed 终态。")
			var _completed: bool = operation.complete_for_framework(result)
			assert(_completed, "挂起写入夹具必须结算 Operation。")


class _HangingProfileDeleteStorage extends GFStorageUtility:
	var _timeout_cleanup_file: String = ""
	var _settle_cleanup_before_return: bool = false
	var _pending_delete_operation: GFStorageAsyncOperation = null
	var _pending_delete_result: GFStorageAsyncResult = null
	var _next_delete_request_id: int = 5_000_000


	## 配置下一次指定 Profile delete 先进入 caller outcome_unknown。
	## @param profile_file_name: 要模拟 caller 超时的 Profile 文件名。
	## @param settle_before_return: 返回前是否先发布模拟物理终态。
	func arm_next_cleanup_timeout(
		profile_file_name: String,
		settle_before_return: bool = false
	) -> void:
		_timeout_cleanup_file = profile_file_name
		_settle_cleanup_before_return = settle_before_return


	## 让同一个请求的模拟物理删除发布迟到成功终态。
	## @param profile_file_name: 要结算的 Profile 文件名。
	func settle_cleanup_timeout(profile_file_name: String) -> void:
		if (
			profile_file_name != _timeout_cleanup_file
			or _pending_delete_operation == null
			or _pending_delete_result == null
			or _pending_delete_operation.is_completed()
		):
			return
		var _completed: bool = _pending_delete_operation.complete_for_framework(
			_pending_delete_result
		)
		_pending_delete_operation = null
		_pending_delete_result = null
		_timeout_cleanup_file = ""


	## @param file_name: 要删除的 GFStorage 相对文件名。
	## @param options: 可选的异步请求选项。
	func delete_file_request_async(
		file_name: String,
		options: GFStorageAsyncRequestOptions = null
	) -> GFStorageAsyncOperation:
		if file_name != _timeout_cleanup_file:
			return super.delete_file_request_async(file_name, options)
		var physical_delete_error: Error = super.delete_file(file_name)
		var delete_result: GFStorageDeleteResult = GFStorageDeleteResult.new()
		var failure_kind: GFStorageDeleteResult.FailureKind = (
			GFStorageDeleteResult.FailureKind.NONE
			if physical_delete_error == OK
			else (
				GFStorageDeleteResult.FailureKind.NOT_FOUND
				if physical_delete_error == ERR_FILE_NOT_FOUND
				else GFStorageDeleteResult.FailureKind.IO_FAILED
			)
		)
		var normalized_error: Error = physical_delete_error
		var _delete_configured: bool = delete_result.configure_for_framework(
			normalized_error,
			failure_kind,
			1 if physical_delete_error == OK else 0,
			1 if physical_delete_error == OK else 0,
			0,
			(
				GFStorageDeleteResult.FamilyMember.NONE
				if normalized_error in [OK, ERR_FILE_NOT_FOUND]
				else GFStorageDeleteResult.FamilyMember.FAMILY_METADATA
			)
		)
		var operation: GFStorageAsyncOperation = GFStorageAsyncOperation.new()
		var request_id: int = _next_delete_request_id
		_next_delete_request_id += 1
		var _operation_configured: bool = operation.configure_for_framework(
			request_id,
			GFStorageAsyncOperation.OPERATION_DELETE,
			file_name
		)
		var caller_clock: GFClock = GFClock.new()
		var effective_options: GFStorageAsyncRequestOptions = (
			options
			if options != null
			else GFStorageAsyncRequestOptions.create(self)
		)
		var _consumer_configured: bool = (
			operation.configure_consumer_for_framework(
				request_id,
				effective_options,
				caller_clock,
				Callable(self, &"_accept_test_delete_cancel")
			)
		)
		var _accepted: bool = operation.mark_worker_accepted_for_framework()
		var _caller_result_written: bool = operation.complete_caller_for_framework(
			GFStorageAsyncCallerResult.Status.OUTCOME_UNKNOWN,
			GFStorageAsyncCallerResult.EndKind.DEADLINE_EXPIRED,
			&"deadline_expired"
		)
		var async_result: GFStorageAsyncResult = GFStorageAsyncResult.new()
		var _result_configured: bool = async_result.configure_for_framework(
			request_id,
			GFStorageAsyncOperation.OPERATION_DELETE,
			file_name,
			normalized_error == OK,
			normalized_error,
			null,
			GFStorageAsyncResult.WriteFailureKind.NONE,
			{},
			delete_result
		)
		_pending_delete_operation = operation
		_pending_delete_result = async_result
		if _settle_cleanup_before_return:
			_settle_cleanup_before_return = false
			settle_cleanup_timeout(file_name)
		return operation


	func _accept_test_delete_cancel(
		_operation: GFStorageAsyncOperation,
		_end_kind: int,
		_reason: StringName
	) -> bool:
		return true


class _ScriptedRollbackSaveGraph extends GameSaveGraphUtility:
	var next_activation_error: Error = OK
	var timeout_next_cleanup: bool = false
	var cleanup_retry_error: Error = OK
	var cleanup_profile_calls: Array[String] = []
	var pending_cleanup_profile_file: String = ""


	## @param profile_file_name: 要按脚本结果激活的 Profile 文件名。
	## @param adopt_current_if_missing: 目标缺失时是否采用当前内存数据。
	func activate_profile_async(
		profile_file_name: String,
		adopt_current_if_missing: bool = false
	) -> Error:
		if next_activation_error != OK:
			var scripted_error: Error = next_activation_error
			next_activation_error = OK
			_profile_transition_outcome_unknown = false
			return scripted_error
		return await super.activate_profile_async(
			profile_file_name,
			adopt_current_if_missing
		)


	## @param profile_file_name: 要按脚本结果清理的非活动 Profile 文件名。
	func delete_inactive_profile_async(profile_file_name: String) -> Error:
		cleanup_profile_calls.append(profile_file_name)
		if timeout_next_cleanup:
			timeout_next_cleanup = false
			pending_cleanup_profile_file = profile_file_name
			return ERR_TIMEOUT
		return cleanup_retry_error


	## @param profile_file_name: 要查询待决清理状态的 Profile 文件名。
	func is_profile_cleanup_pending(profile_file_name: String) -> bool:
		if profile_file_name == pending_cleanup_profile_file:
			return true
		return super.is_profile_cleanup_pending(profile_file_name)


	func settle_cleanup_timeout() -> void:
		if pending_cleanup_profile_file.is_empty():
			return
		pending_cleanup_profile_file = ""
		profile_cleanup_task_terminal.emit(&"scripted-profile-cleanup")


class _ScriptedRollbackCatalog extends LocalAccountCatalogUtility:
	var next_set_active_error: Error = OK
	var next_delete_error: Error = OK
	var timeout_next_set_active: bool = false
	var timeout_next_delete: bool = false
	var delete_call_count: int = 0
	var pending_set_active_account_id: String = ""
	var pending_set_active_previous_account_id: String = ""
	var pending_delete_account_id: String = ""
	var pending_previous_active_account_id: String = ""
	var _scripted_storage_result: Dictionary = {}
	var _scripted_request_id: int = 6_000_000


	func get_last_async_storage_result() -> Dictionary:
		if not _scripted_storage_result.is_empty():
			return _scripted_storage_result.duplicate(true)
		return super.get_last_async_storage_result()


	## @param account_id: 要按脚本结果设为活动状态的账号 ID。
	## @param publish_signals: 是否发布账号切换信号。
	func set_active_account_async(
		account_id: String,
		publish_signals: bool = true
	) -> LocalAccountCatalogMutationResult:
		if timeout_next_set_active:
			timeout_next_set_active = false
			pending_set_active_account_id = account_id
			pending_set_active_previous_account_id = get_active_account_id()
			_set_scripted_storage_result(&"outcome_unknown", ERR_TIMEOUT)
			return _record_catalog_mutation_result(
				&"activate",
				ERR_TIMEOUT,
				null,
				true,
				_scripted_storage_result
			)
		if next_set_active_error != OK:
			var scripted_error: Error = next_set_active_error
			next_set_active_error = OK
			_set_scripted_storage_result(&"failed", scripted_error)
			return _record_catalog_mutation_result(
				&"activate",
				scripted_error,
				null,
				false,
				_scripted_storage_result
			)
		_scripted_storage_result.clear()
		return await super.set_active_account_async(account_id, publish_signals)


	## @param success: 待决账号切换是否以成功终止。
	func settle_pending_set_active(success: bool) -> void:
		if pending_set_active_account_id.is_empty():
			return
		var account_id: String = pending_set_active_account_id
		var previous_active_account_id: String = (
			pending_set_active_previous_account_id
		)
		pending_set_active_account_id = ""
		pending_set_active_previous_account_id = ""
		var settlement_error: Error = ERR_CANT_CREATE
		if success and _find_account_index(account_id) >= 0:
			_active_account_id = account_id
			settlement_error = OK
		var result: GFStorageAsyncResult = _make_scripted_storage_result(
			settlement_error
		)
		_set_scripted_storage_result(&"late_settled", settlement_error)
		catalog_storage_late_settled.emit(
			result,
			OK if settlement_error == OK else settlement_error,
			previous_active_account_id,
			get_active_account_id()
		)


	## @param account_id: 要按脚本结果删除的账号 ID。
	## @param publish_signals: 是否发布账号删除信号。
	func delete_account_async(
		account_id: String,
		publish_signals: bool = true
	) -> LocalAccountCatalogMutationResult:
		delete_call_count += 1
		if timeout_next_delete:
			timeout_next_delete = false
			pending_delete_account_id = account_id
			pending_previous_active_account_id = get_active_account_id()
			_set_scripted_storage_result(&"outcome_unknown", ERR_TIMEOUT)
			return _record_catalog_mutation_result(
				&"delete_inactive",
				ERR_TIMEOUT,
				null,
				true,
				_scripted_storage_result
			)
		if next_delete_error != OK:
			var scripted_error: Error = next_delete_error
			next_delete_error = OK
			_set_scripted_storage_result(&"failed", scripted_error)
			return _record_catalog_mutation_result(
				&"delete_inactive",
				scripted_error,
				null,
				false,
				_scripted_storage_result
			)
		_scripted_storage_result.clear()
		return await super.delete_account_async(account_id, publish_signals)


	## @param success: 待决账号删除是否以成功终止。
	func settle_pending_delete(success: bool) -> void:
		if pending_delete_account_id.is_empty():
			return
		var account_id: String = pending_delete_account_id
		var previous_active_account_id: String = (
			pending_previous_active_account_id
		)
		pending_delete_account_id = ""
		pending_previous_active_account_id = ""
		_scripted_storage_result.clear()
		var settlement_error: Error = ERR_CANT_CREATE
		if success:
			var account_index: int = _find_account_index(account_id)
			if account_index >= 0 and account_id != get_active_account_id():
				_accounts.remove_at(account_index)
				settlement_error = OK
		var result: GFStorageAsyncResult = _make_scripted_storage_result(
			settlement_error
		)
		_set_scripted_storage_result(&"late_settled", settlement_error)
		catalog_storage_late_settled.emit(
			result,
			OK if settlement_error == OK else settlement_error,
			previous_active_account_id,
			get_active_account_id()
		)


	func _make_scripted_storage_result(
		settlement_error: Error
	) -> GFStorageAsyncResult:
		var result: GFStorageAsyncResult = GFStorageAsyncResult.new()
		var request_id: int = _scripted_request_id
		_scripted_request_id += 1
		var _configured: bool = result.configure_for_framework(
			request_id,
			GFStorageAsyncOperation.OPERATION_SAVE,
			LocalAccountCatalogUtility.CATALOG_FILE_NAME,
			settlement_error == OK,
			settlement_error,
			null,
			(
				GFStorageAsyncResult.WriteFailureKind.NONE
				if settlement_error == OK
				else GFStorageAsyncResult.WriteFailureKind.IO_FAILED
			)
		)
		return result


	func _set_scripted_storage_result(
		status: StringName,
		error_code: Error
	) -> void:
		_scripted_storage_result = {
			&"ok": error_code == OK,
			&"status": status,
			&"error_code": int(error_code),
		}


class _FailingBootstrapSaveGraph extends GameSaveGraphUtility:
	var bootstrap_attempt_count: int = 0


	## @param _requested_profile_file_name: 故障注入忽略的目标 Profile。
	## @param _scope: 故障注入忽略的 activation scope。
	## @param _adopt_legacy_if_missing: 故障注入忽略的迁移开关。
	func begin_bootstrap_profile(
		_requested_profile_file_name: String,
		_scope: GFAsyncScope,
		_adopt_legacy_if_missing: bool = true
	) -> GFAsyncCompletion:
		bootstrap_attempt_count += 1
		var completion: GFAsyncCompletion = GFAsyncCompletion.new()
		var _failed: bool = completion.fail(
			"Injected bootstrap failure.",
			{&"error_code": int(ERR_BUSY)}
		)
		return completion


class _PendingBootstrapSaveGraph extends GameSaveGraphUtility:
	var bootstrap_attempt_count: int = 0
	var bootstrap_completion: GFAsyncCompletion = null


	## 返回绑定到 activation scope 的挂起终态，验证调用方不会同步等待。
	## @param _requested_profile_file_name: 该挂起替身不使用的目标 Profile。
	## @param scope: 用于协作取消挂起终态的 activation scope。
	## @param _adopt_legacy_if_missing: 该挂起替身不使用的迁移开关。
	func begin_bootstrap_profile(
		_requested_profile_file_name: String,
		scope: GFAsyncScope,
		_adopt_legacy_if_missing: bool = true
	) -> GFAsyncCompletion:
		bootstrap_attempt_count += 1
		bootstrap_completion = GFAsyncCompletion.new()
		var _bound: bool = bootstrap_completion.bind_cancel_token(scope)
		return bootstrap_completion


class _ImmediateBootstrapSaveGraph extends GameSaveGraphUtility:
	signal legacy_cleanup_settled()

	var legacy_cleanup_attempt_count: int = 0
	var legacy_cleanup_error: Error = OK
	var legacy_cleanup_evidence: Dictionary = {}
	var legacy_cleanup_evidence_read_count: int = 0
	var delay_legacy_cleanup: bool = false
	var legacy_cleanup_pending: bool = false


	## 返回即时成功，只为形成“cleanup 已排队但 runner 尚未启动”的窗口。
	## @param requested_profile_file_name: 立即提交为当前目标的 Profile 文件名。
	## @param _scope: 该即时替身不使用的 activation scope。
	## @param _adopt_legacy_if_missing: 该即时替身不使用的迁移开关。
	func begin_bootstrap_profile(
		requested_profile_file_name: String,
		_scope: GFAsyncScope,
		_adopt_legacy_if_missing: bool = true
	) -> GFAsyncCompletion:
		_profile_file_name = requested_profile_file_name
		var completion: GFAsyncCompletion = GFAsyncCompletion.new()
		var _succeeded: bool = completion.succeed({
			&"profile_file": requested_profile_file_name,
		})
		return completion


	## 若 deferred runner 未被 dispose 撤销，会记录一次错误清理尝试。
	func delete_inactive_legacy_profile_async() -> Error:
		legacy_cleanup_attempt_count += 1
		if delay_legacy_cleanup:
			legacy_cleanup_pending = true
			await legacy_cleanup_settled
			legacy_cleanup_pending = false
		return legacy_cleanup_error


	func get_last_profile_cleanup_evidence() -> Dictionary:
		legacy_cleanup_evidence_read_count += 1
		return legacy_cleanup_evidence.duplicate(true)


	func settle_legacy_cleanup() -> void:
		if legacy_cleanup_pending:
			legacy_cleanup_settled.emit()
