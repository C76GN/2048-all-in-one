## TestArchitectureContext: 为依赖 GFNodeContext 的 UI 测试提供显式架构上下文。
class_name TestArchitectureContext
extends GFNodeContext


# --- 公共变量 ---

var test_architecture: GFArchitecture


# --- 私有变量 ---

var _fixture_active: bool = false
var _failure_reason: String = ""


# --- Godot 生命周期方法 ---

func _enter_tree() -> void:
	_fixture_active = true
	_failure_reason = ""
	set_process(false)
	set_physics_process(false)
	if test_architecture == null:
		return
	var _finished_connection: int = test_architecture.initialization_finished.connect(
		_on_architecture_initialization_finished
	)
	var _failed_connection: int = test_architecture.initialization_failed.connect(
		_on_architecture_initialization_failed
	)
	var _shutdown_connection: int = test_architecture.shutdown_finished.connect(
		_on_architecture_shutdown_finished
	)
	if test_architecture.is_inited():
		context_ready.emit(test_architecture)


func _exit_tree() -> void:
	_close_fixture_binding()
	if test_architecture != null:
		test_architecture.initialization_finished.disconnect(
			_on_architecture_initialization_finished
		)
		test_architecture.initialization_failed.disconnect(
			_on_architecture_initialization_failed
		)
		test_architecture.shutdown_finished.disconnect(
			_on_architecture_shutdown_finished
		)
	test_architecture = null


# --- 公共方法 ---

func get_architecture() -> GFArchitecture:
	return test_architecture if is_context_available() else null


## 测试拥有架构；本夹具只提供可失效的局部绑定，不启动或释放借用的架构。
func is_context_available() -> bool:
	return (
		_fixture_active
		and test_architecture != null
		and not test_architecture.is_disposed()
		and not test_architecture.has_initialization_failed()
	)


func is_context_ready() -> bool:
	return is_context_available() and test_architecture.is_inited()


func is_context_failed() -> bool:
	return (
		not _failure_reason.is_empty()
		or (
			test_architecture != null
			and test_architecture.has_initialization_failed()
		)
	)


func get_context_failure_reason() -> String:
	return _failure_reason


func wait_until_ready() -> GFArchitecture:
	var expected_architecture: GFArchitecture = test_architecture
	for _frame_index: int in range(180):
		if not is_context_available() or test_architecture != expected_architecture:
			return null
		if expected_architecture.is_inited():
			return expected_architecture
		await get_tree().process_frame
	return null


## 初始化前把测试 UI 绑定到显式业务来源；节点清理由 GUT 持有。
## @param test_case: 持有夹具节点并记录断言的测试。
## @param source_architecture: 测试拥有、尚未初始化的局部架构。
## @param ui_utility: 即将注册到该架构的 UI Utility。
## @return 提供局部架构绑定和关闭通知的夹具节点。
static func create_ui_host(
	test_case: GutTest,
	source_architecture: GFArchitecture,
	ui_utility: GFUIUtility
) -> TestArchitectureContext:
	var context: TestArchitectureContext = TestArchitectureContext.new()
	context.test_architecture = source_architecture
	test_case.add_child_autoqfree(context)
	test_case.assert_true(
		ui_utility.configure_host(context),
		"局部 GFUIUtility 必须在初始化前绑定测试 Context。"
	)
	return context


# --- 私有/辅助方法 ---

func _close_fixture_binding() -> void:
	if not _fixture_active:
		return
	_fixture_active = false
	context_closing.emit()


# --- 信号处理 ---

func _on_architecture_initialization_finished() -> void:
	if is_context_ready():
		context_ready.emit(test_architecture)


func _on_architecture_initialization_failed(reason: String) -> void:
	_failure_reason = reason
	context_failed.emit(reason)


func _on_architecture_shutdown_finished(_result: GFArchitectureShutdownResult) -> void:
	_close_fixture_binding()
