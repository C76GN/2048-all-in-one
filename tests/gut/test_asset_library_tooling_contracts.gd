## 验证素材维护工具统一采用 GF 校验报告与原子文本产物边界。
extends GutTest


# --- 常量 ---

const VALIDATION_TOOL_PATHS: PackedStringArray = [
	"res://features/asset_library/tools/asset_library_audit.gd",
	"res://features/asset_library/tools/support/data/asset_import_report.gd",
	"res://features/asset_library/tools/sync_audio_review_variants.gd",
	"res://tools/purge_rejected_assets.gd",
]
const GENERATED_TEXT_TOOL_PATHS: PackedStringArray = [
	"res://features/asset_library/tools/asset_library_audit.gd",
	"res://features/asset_library/tools/support/data/asset_import_writer.gd",
	"res://tools/purge_rejected_assets.gd",
]
const BOUNDED_JSON_CALLER_PATHS: PackedStringArray = [
	"res://features/asset_library/tools/support/data/asset_source_exclusion_index.gd",
	"res://features/asset_library/tools/import_asset_sources.gd",
]
const ASSET_JSON_ENTRY_BUDGET_PATH: String = (
	"res://features/asset_library/scripts/data/asset_json_entry_budget.gd"
)
const REMOVED_ASSET_JSON_READER_PATH: String = (
	"res://features/asset_library/scripts/data/asset_bounded_json_object_reader.gd"
)


# --- 测试用例 ---

func test_rejected_asset_writes_leave_original_bytes_intact() -> void:
	var folder: String = "user://asset_commit_%s" % GFUuid.generate_v4()
	var absolute: String = ProjectSettings.globalize_path(folder)
	assert_true(DirAccess.make_dir_absolute(absolute) == OK)
	var original: String = absolute.path_join("original.txt")
	var incoming: String = absolute.path_join("incoming.txt")
	var writer: AssetImportWriter = AssetImportWriter.new()
	var previous: String = "previous".sha256_text()
	var replacement: String = "replacement".sha256_text()
	var first: Dictionary = GFFileCommit.replace(original, "previous".to_utf8_buffer())
	var second: Dictionary = GFFileCommit.replace(incoming, "replacement".to_utf8_buffer())
	assert_true(GFVariantData.get_option_string_name(first, &"state") == &"committed")
	assert_true(GFVariantData.get_option_string_name(second, &"state") == &"committed")
	assert_true(writer._copy_verified(incoming, original, previous, previous) != OK)
	assert_true(FileAccess.get_sha256(original) == previous)
	assert_true(writer._publish_stream(incoming, original, previous, previous) != OK)
	assert_true(FileAccess.get_sha256(original) == previous)
	assert_true(writer._publish_stream(incoming, original, replacement, "") != OK)
	assert_true(FileAccess.get_sha256(original) == previous)
	assert_true(writer._publish_stream(incoming, original, replacement, previous) == OK)
	assert_true(FileAccess.get_sha256(original) == replacement)
	assert_true(writer.recovery_dir.is_empty())
	assert_true(DirAccess.remove_absolute(incoming) == OK)
	assert_true(DirAccess.remove_absolute(original) == OK)
	assert_true(DirAccess.remove_absolute(absolute) == OK)


func test_asset_tools_use_gf_validation_report_dictionary() -> void:
	for path: String in VALIDATION_TOOL_PATHS:
		var source: String = FileAccess.get_file_as_string(path)
		assert_false(source.is_empty(), "素材工具源码必须可读取：%s。" % path)
		assert_true(
			source.contains("GFValidationReportDictionary.append_issue("),
			"素材工具必须通过 GF 追加规范 issue：%s。" % path
		)
		assert_true(
			source.contains("GFValidationReportDictionary.finalize_report("),
			"素材工具必须通过 GF 重算校验统计：%s。" % path
		)


func test_asset_text_outputs_use_generated_artifact_reports() -> void:
	for path: String in GENERATED_TEXT_TOOL_PATHS:
		var source: String = FileAccess.get_file_as_string(path)
		assert_true(source.contains("GFGeneratedArtifactReport.save_text("))
		assert_true(source.contains("GFGeneratedArtifactReport.get_error_code("))
		assert_true(source.contains('"allowed_roots":'))
		assert_true(
			source.contains(
				'"artifact_owner": GFGeneratedArtifactReport.OWNER_GENERATED'
			)
		)
		assert_true(source.contains('"generator_id":'))
		assert_true(source.contains('"source_id":'))
		assert_true(source.contains('"scan_filesystem": false'))
		assert_true(
			source.contains('save_options["expected_previous_sha256"]'),
			"覆盖已有产物前必须绑定调用方读取基线：%s。" % path
		)

	var purge_source: String = FileAccess.get_file_as_string(
		"res://tools/purge_rejected_assets.gd"
	)
	assert_true(
		purge_source.contains(
			'"allowed_roots": PackedStringArray(["res://build/asset_library"])'
		),
		"拒绝素材清理报告只能写入固定 generated_artifacts 根。"
	)
	assert_false(
		purge_source.contains("FileAccess.open(REPORT_PATH, FileAccess.WRITE)"),
		"拒绝素材清理不得保留报告直写分支。"
	)


func test_asset_json_callers_delegate_file_and_parse_boundary_to_gf() -> void:
	for path: String in BOUNDED_JSON_CALLER_PATHS:
		var source: String = FileAccess.get_file_as_string(path)
		assert_false(source.is_empty(), "素材 JSON 调用方源码必须可读取：%s。" % path)
		assert_true(
			source.contains("GFJsonDocumentReader.read_file("),
			"素材 JSON 调用方必须使用 GF 有界读取器：%s。" % path
		)
		assert_true(
			source.contains("asset_json_entry_budget.gd"),
			"素材 JSON 调用方必须保留项目条目预算：%s。" % path
		)

	var entry_budget_source: String = FileAccess.get_file_as_string(
		ASSET_JSON_ENTRY_BUDGET_PATH
	)
	assert_false(entry_budget_source.contains("FileAccess."))
	assert_false(entry_budget_source.contains("JSON.parse"))
	assert_false(
		FileAccess.file_exists(REMOVED_ASSET_JSON_READER_PATH),
		"GF 已提供公开信任边界后，不得恢复项目重复 reader。"
	)
