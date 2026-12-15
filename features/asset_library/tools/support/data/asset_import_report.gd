## AssetImportReport: 汇总素材导入结果并发布本机审阅报告。
class_name AssetImportReport
extends RefCounted


# --- 常量 ---

const CONFIG_PATH: String = "res://features/asset_library/resources/import_sources.json"
const REPORT_JSON_PATH: String = "res://build/asset_library/source_import_report.json"
const REPORT_MARKDOWN_PATH: String = "res://build/asset_library/source_import_report.md"


# --- 公共方法 ---

static func create() -> Dictionary:
	return {
		"ok": true,
		"healthy": true,
		"report_id": "asset_source_import",
		"config_path": CONFIG_PATH,
		"source_pack_count": 0,
		"file_count": 0,
		"review_record_count": 0,
		"copied_count": 0,
		"unchanged_count": 0,
		"excluded_count": 0,
		"byte_count": 0,
		"slot_count": 0,
		"bound_slot_count": 0,
		"kind_counts": {},
		"status_counts": {},
		"license_counts": {},
		"source_packs": [],
		"issues": [],
		"issue_count": 0,
		"error_count": 0,
		"warning_count": 0,
	}


## @param report: 本次报告。
## @param severity: 消息级别。
## @param kind: 结构化错误分类。
## @param message: 面向操作员的消息。
## @param metadata: 与本次错误相关的上下文。
static func add_issue(report: Dictionary, severity: String, kind: String, message: String, metadata: Dictionary) -> void:
	var _appended_issue: Dictionary = GFValidationReportDictionary.append_issue(
		report,
		severity,
		StringName(kind),
		message,
		metadata
	)


## @param report: 需要重新统计的报告。
static func finalize(report: Dictionary) -> void:
	var _finalized_report: Dictionary = GFValidationReportDictionary.finalize_report(
		report,
		"Asset source import"
	)


## @param report: 已收敛的导入结果。
static func publish(report: Dictionary) -> void:
	var markdown_report: Dictionary = AssetImportWriter.save_generated_text(
		REPORT_MARKDOWN_PATH,
		_format_report_markdown(report),
		"asset_library.source_import.report",
		CONFIG_PATH
	)
	var markdown_error: Error = GFGeneratedArtifactReport.get_error_code(
		markdown_report
	)
	if markdown_error != OK:
		add_issue(report, "error", "report_markdown_write_failed", "Source import Markdown report could not be written.", {
			"path": REPORT_MARKDOWN_PATH,
			"error": markdown_error,
			"artifact_report": markdown_report,
		})
		finalize(report)
	var json_report: Dictionary = AssetImportWriter.save_generated_text(
		REPORT_JSON_PATH,
		JSON.stringify(report, "\t"),
		"asset_library.source_import.report",
		CONFIG_PATH
	)
	var json_error: Error = GFGeneratedArtifactReport.get_error_code(json_report)
	if json_error != OK:
		add_issue(report, "error", "report_json_write_failed", "Source import JSON report could not be written.", {
			"path": REPORT_JSON_PATH,
			"error": json_error,
			"artifact_report": json_report,
		})
		finalize(report)
	report["artifact_reports"] = [
		markdown_report.duplicate(true),
		json_report.duplicate(true),
	]


# --- 私有/辅助方法 ---

static func _format_report_markdown(report: Dictionary) -> String:
	var lines: PackedStringArray = PackedStringArray()
	_append_markdown_line(lines, "# Source Asset Import Report")
	_append_markdown_line(lines, "")
	_append_markdown_line(lines, "- Source packs: `%d`" % GFVariantData.get_option_int(report, "source_pack_count"))
	_append_markdown_line(lines, "- Files: `%d`" % GFVariantData.get_option_int(report, "file_count"))
	_append_markdown_line(lines, "- Review records: `%d`" % GFVariantData.get_option_int(report, "review_record_count"))
	_append_markdown_line(lines, "- Planned copies: `%d`" % GFVariantData.get_option_int(report, "planned_copies"))
	_append_markdown_line(lines, "- Copied: `%d`" % GFVariantData.get_option_int(report, "copied_count"))
	_append_markdown_line(lines, "- Unchanged: `%d`" % GFVariantData.get_option_int(report, "unchanged_count"))
	_append_markdown_line(lines, "- Excluded: `%d`" % GFVariantData.get_option_int(report, "excluded_count"))
	_append_markdown_line(lines, "- Slot bindings: `%d / %d`" % [
		GFVariantData.get_option_int(report, "bound_slot_count"),
		GFVariantData.get_option_int(report, "slot_count"),
	])
	_append_markdown_line(lines, "- Issues: `%d`" % GFVariantData.get_option_int(report, "issue_count"))
	_append_markdown_line(lines, "")
	_append_markdown_line(lines, "## Packs")
	for pack_value: Variant in GFVariantData.get_option_array(report, "source_packs"):
		var pack_report: Dictionary = GFVariantData.as_dictionary(pack_value)
		_append_markdown_line(lines, "")
		_append_markdown_line(lines, "### `%s`" % GFVariantData.get_option_string(pack_report, "source_pack_id"))
		_append_markdown_line(lines, "- Files: `%d`" % GFVariantData.get_option_int(pack_report, "file_count"))
		_append_markdown_line(lines, "- Review records: `%d`" % GFVariantData.get_option_int(pack_report, "review_record_count"))
		_append_markdown_line(lines, "- Planned copies: `%d`" % GFVariantData.get_option_int(pack_report, "copied_count"))
		_append_markdown_line(lines, "- Unchanged: `%d`" % GFVariantData.get_option_int(pack_report, "unchanged_count"))
		_append_markdown_line(lines, "- Excluded: `%d`" % GFVariantData.get_option_int(pack_report, "excluded_count"))
		_append_markdown_line(lines, "- Bytes: `%d`" % GFVariantData.get_option_int(pack_report, "byte_count"))
	_append_markdown_line(lines, "")
	_append_markdown_line(lines, "## Changes")
	_append_markdown_line(lines, "- Mode: `%s`" % report.mode)
	_append_markdown_line(lines, "- Plan: `%s`" % report.plan_sha256)
	_append_markdown_line(lines, "- Applied: `%d`" % report.applied_count)
	for change: Dictionary in GFVariantData.get_option_array(report, "changes"):
		_append_markdown_line(lines, "- %s %s `%s`" % [
			change.action,
			change.kind,
			change.path,
		])
	_append_markdown_line(lines, "")
	_append_markdown_line(lines, "## Issues")
	var issues: Array = GFVariantData.get_option_array(report, "issues")
	if issues.is_empty():
		_append_markdown_line(lines, "- None")
	else:
		for issue_value: Variant in issues:
			var issue: Dictionary = GFVariantData.as_dictionary(issue_value)
			_append_markdown_line(lines, "- `%s` `%s`: %s" % [
				GFVariantData.get_option_string(issue, "severity"),
				GFVariantData.get_option_string(issue, "kind"),
				GFVariantData.get_option_string(issue, "message"),
			])
	return "\n".join(lines) + "\n"


static func _append_markdown_line(lines: PackedStringArray, line: String) -> void:
	var _append_result: bool = lines.append(line)
