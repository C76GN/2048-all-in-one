## AssetImportPlan: 冻结源文件与目标基线，只有完整计划获得确认后才能逐项提交。
class_name AssetImportPlan
extends RefCounted


# --- 公共变量 ---

var changes: Array[Dictionary] = []


# --- 私有变量 ---

var _observed: Dictionary[String, String] = {}
var _targets: Dictionary[String, bool] = {}
var _pending: Array[Dictionary] = []


# --- 公共方法 ---

## @param report: 已经过来源与目录校验的导入报告。
## @param approval: 操作员确认的计划摘要，空值表示只预览。
func confirm(report: Dictionary, approval: String) -> void:
	var fingerprint: String = JSON.stringify([_observed, changes]).sha256_text()
	report["plan_sha256"] = fingerprint
	if approval.is_empty():
		return
	if fingerprint != approval:
		AssetImportReport.add_issue(report, "error", "stale_plan", "Preview changed. Review the new plan before applying.", {})
		return
	_apply_changes(report)


## @param path: 计划依赖的文件路径。
## @param report: 接收读取错误的报告。
func observe(path: String, report: Dictionary) -> String:
	if _observed.has(path):
		return _observed[path]
	var digest: String = ""
	if FileAccess.file_exists(path):
		digest = FileAccess.get_sha256(path)
		if digest.is_empty():
			AssetImportReport.add_issue(report, "error", "read_failed", "Cannot hash a file.", {"path": path})
	elif DirAccess.dir_exists_absolute(path):
		AssetImportReport.add_issue(report, "error", "unexpected_directory", "Expected a file.", {"path": path})
	_observed[path] = digest
	return digest


## @param report: 接收路径冲突和读取错误的报告。
## @param kind: 操作类型。
## @param path: 输出路径。
## @param payload: 仅在本次执行期间保存的源引用或生成内容。
## @param source_sha256: 原始素材内容指纹。
func add(
	report: Dictionary,
	kind: String,
	path: String,
	payload: Dictionary,
	source_sha256: String = ""
) -> void:
	var key: String = path.to_lower()
	if _targets.has(key):
		AssetImportReport.add_issue(report, "error", "duplicate_target", "Multiple changes target the same file.", {"path": path})
		return
	_targets[key] = true
	var before: String = observe(path, report)
	var action: String = "create" if before.is_empty() else "replace"
	changes.append({
		"action": "delete" if kind == "exclusion" else action,
		"kind": kind,
		"path": path,
		"before_sha256": before,
		"source_sha256": source_sha256,
	})
	_pending.append(payload)


# --- 私有/辅助方法 ---

func _still_current(path: String) -> bool:
	if DirAccess.dir_exists_absolute(path):
		return false
	var digest: String = _observed[path]
	if digest.is_empty():
		return not FileAccess.file_exists(path)
	return FileAccess.get_sha256(path) == digest


func _apply_changes(report: Dictionary) -> void:
	# 先核实整批输入，避免发现后一个过期目标时，前一个已经落盘。
	for path: String in _observed:
		if not _still_current(path):
			AssetImportReport.add_issue(report, "error", "changed_after_scan", "Input or destination changed.", {"path": path})
			return
	for index: int in range(changes.size()):
		var change: Dictionary = changes[index]
		var path: String = change.path
		var writer: AssetImportWriter = AssetImportWriter.new()
		var result: Error = writer.apply(change, _pending[index]) if _still_current(path) else ERR_BUSY
		if not writer.recovery_dir.is_empty():
			var directories: Array = report["recovery_directories"]
			directories.append(writer.recovery_dir)
		if result != OK:
			AssetImportReport.add_issue(report, "error", "apply_failed", "Stopped applying the asset import plan.", {
				"path": path,
				"error": result,
			})
			return
		report["applied_count"] = index + 1
		if change.kind == "asset":
			report["copied_count"] += 1
