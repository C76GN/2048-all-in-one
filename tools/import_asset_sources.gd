## 读取命令行确认码，素材模块只接收显式传入的计划参数。
extends SceneTree


# --- Godot 生命周期方法 ---

func _init() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var approval: String = ""
	if not args.is_empty():
		if args.size() != 1 or not args[0].begins_with("--approve="):
			quit(2)
			return
		approval = args[0].trim_prefix("--approve=")
		if approval.length() != 64 or not approval.is_valid_hex_number(false):
			quit(2)
			return
	var importer: ImportAssetSources = ImportAssetSources.new()
	var report: Dictionary = importer.run_import(approval)
	print("Import mode %s, %d changes, plan %s" % [
		report.mode,
		GFVariantData.get_option_array(report, "changes").size(),
		report.plan_sha256,
	])
	var ok: bool = (
		GFVariantData.get_option_bool(report, "ok", false)
		and not GFVariantData.get_option_string(report, "plan_sha256").is_empty()
	)
	var summary_prefix: String = "Asset source import:" if ok else "Asset source import failed:"
	print("%s %d packs, %d files, %d review records, %d copied, %d excluded, %d issues" % [
		summary_prefix,
		GFVariantData.get_option_int(report, "source_pack_count"),
		GFVariantData.get_option_int(report, "file_count"),
		GFVariantData.get_option_int(report, "review_record_count"),
		GFVariantData.get_option_int(report, "copied_count"),
		GFVariantData.get_option_int(report, "excluded_count"),
		GFVariantData.get_option_int(report, "issue_count"),
	])
	quit(0 if ok else 1)
