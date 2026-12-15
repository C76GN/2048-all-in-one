## AssetImportWriter: 在同一文件系统上暂存并验证素材，避免覆盖时提前截断原件。
class_name AssetImportWriter
extends RefCounted


# --- 常量 ---

const GENERATED_OUTPUT_ROOTS: PackedStringArray = [
	"res://features/asset_library/resources/source_packs",
	"res://build/asset_library",
]
const COPY_BUFFER_SIZE: int = 1_048_576
const MAX_COMMIT_BYTES: int = 256 << 20


# --- 公共变量 ---

var recovery_dir: String = ""


# --- 公共方法 ---

## @param change: 已确认的目标路径、内容摘要与替换前基线。
## @param payload: 仅在本次扫描保留的素材来源或生成内容。
func apply(change: Dictionary, payload: Dictionary) -> Error:
	var destination: String = change.path
	var path: String = ProjectSettings.globalize_path(destination).replace("\\", "/")
	var created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if created != OK:
		return created
	var previous: String = change.before_sha256
	if not _matches(path, previous):
		return ERR_BUSY
	match change.kind:
		"asset":
			var source: String = payload.source
			var digest: String = change.source_sha256
			return _copy_verified(source, path, digest, previous)
		"manifest":
			var text: String = payload.text
			var pack_id: String = payload.pack_id
			var written: Dictionary = save_generated_text(
				destination, text, "asset_library.source_import.manifest", pack_id, previous
			)
			return GFGeneratedArtifactReport.get_error_code(written)
		"exclusion":
			return DirAccess.remove_absolute(path)
		"record", "pack", "slots":
			var candidate: Variant = payload.get("resource")
			if candidate is Resource:
				var resource: Resource = candidate
				return _save_resource(resource, path, previous)
	return ERR_INVALID_DATA


## @param path: 构建报告或来源清单路径。
## @param text: 新的文本内容。
## @param generator_id: 生成器身份。
## @param source_id: 来源标识。
## @param baseline_sha256: 审批时的目标摘要。仅本机报告允许即时读取基线。
static func save_generated_text(
	path: String,
	text: String,
	generator_id: String,
	source_id: String,
	baseline_sha256: String = ""
) -> Dictionary:
	var save_options: Dictionary = {
		"allowed_roots": GENERATED_OUTPUT_ROOTS,
		"artifact_owner": GFGeneratedArtifactReport.OWNER_GENERATED,
		"generator_id": generator_id,
		"source_id": source_id,
		"label": "ImportAssetSources",
		"scan_filesystem": false,
	}
	if generator_id == "asset_library.source_import.report":
		baseline_sha256 = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""
	save_options["expected_previous_sha256"] = baseline_sha256
	return GFGeneratedArtifactReport.save_text(path, text, save_options)


# --- 私有/辅助方法 ---

func _matches(path: String, digest: String) -> bool:
	if digest.is_empty():
		return not FileAccess.file_exists(path) and not DirAccess.dir_exists_absolute(path)
	return FileAccess.get_sha256(path) == digest


func _commit(path: String, bytes: PackedByteArray, previous: String) -> Error:
	if not _matches(path, previous):
		return ERR_BUSY
	var result: Dictionary = GFFileCommit.replace(path, bytes, previous)
	recovery_dir = GFVariantData.get_option_string(result, "recovery_dir")
	return result.error if result.state != &"committed" else OK


func _save_resource(resource: Resource, path: String, previous: String) -> Error:
	var stage: String = path.get_base_dir().path_join(".import-%s.tres" % GFUuid.generate_v7())
	var error: Error = ResourceSaver.save(resource, stage)
	if error == OK:
		var encoded: PackedByteArray = FileAccess.get_file_as_bytes(stage)
		error = ERR_FILE_CANT_READ if encoded.is_empty() else _commit(path, encoded, previous)
	if FileAccess.file_exists(stage):
		var _removed: Error = DirAccess.remove_absolute(stage)
	return error


func _copy_verified(source: String, path: String, digest: String, previous: String) -> Error:
	var file: FileAccess = FileAccess.open(source, FileAccess.READ)
	if file == null:
		return FileAccess.get_open_error()
	var size: int = file.get_length()
	if size > MAX_COMMIT_BYTES:
		file.close()
		return _publish_stream(source, path, digest, previous)
	var bytes: PackedByteArray = file.get_buffer(size)
	file.close()
	var hasher: HashingContext = HashingContext.new()
	if bytes.size() != size or hasher.start(HashingContext.HASH_SHA256) != OK:
		return ERR_FILE_CANT_READ
	if not bytes.is_empty() and hasher.update(bytes) != OK:
		return ERR_FILE_CORRUPT
	if hasher.finish().hex_encode() != digest:
		return ERR_BUSY
	return _commit(path, bytes, previous)


# 大文件复用 GF 的同目录独占约定，避免将整个文件送入内存。
func _publish_stream(source: String, path: String, digest: String, previous: String) -> Error:
	var folder: String = path.get_base_dir().path_join(".gf-write-" + path.get_file().to_lower().sha256_text())
	var claim: Error = DirAccess.make_dir_absolute(folder)
	if claim != OK:
		return claim
	var staged: String = folder.path_join("next")
	var backup: String = folder.path_join("previous")
	var result: Error = _copy_file(source, staged)
	if result == OK and (not _matches(staged, digest) or not _matches(path, previous)):
		result = ERR_BUSY
	if result == OK and not previous.is_empty():
		result = DirAccess.copy_absolute(path, backup)
		if result == OK and not _matches(backup, previous):
			result = ERR_FILE_CORRUPT
	if result == OK:
		if not _matches(path, previous):
			result = ERR_BUSY
		else:
			result = DirAccess.rename_absolute(staged, path)
			if result == OK and not _matches(path, digest):
				result = ERR_FILE_CORRUPT
			if result != OK and not _matches(path, previous):
				if not previous.is_empty() and _matches(path, "") and _matches(backup, previous):
					var _restored: Error = DirAccess.rename_absolute(backup, path)
				if not _matches(path, previous):
					recovery_dir = folder
					return result
	for temporary: String in [staged, backup]:
		if FileAccess.file_exists(temporary):
			var _removed: Error = DirAccess.remove_absolute(temporary)
	if DirAccess.remove_absolute(folder) != OK:
		recovery_dir = folder
	return result


func _copy_file(source_path: String, target_path: String) -> Error:
	var source_file: FileAccess = FileAccess.open(source_path, FileAccess.READ)
	if source_file == null:
		return FileAccess.get_open_error()
	var target_file: FileAccess = FileAccess.open(target_path, FileAccess.WRITE)
	if target_file == null:
		source_file.close()
		return FileAccess.get_open_error()
	while source_file.get_position() < source_file.get_length():
		var remaining_bytes: int = source_file.get_length() - source_file.get_position()
		var buffer_size: int = mini(COPY_BUFFER_SIZE, remaining_bytes)
		var buffer: PackedByteArray = source_file.get_buffer(buffer_size)
		if buffer.is_empty() and remaining_bytes > 0:
			source_file.close()
			target_file.close()
			return ERR_FILE_CANT_READ
		var store_result: Variant = target_file.store_buffer(buffer)
		if store_result is bool and not store_result:
			source_file.close()
			target_file.close()
			return ERR_FILE_CANT_WRITE
	source_file.close()
	target_file.close()
	return OK
