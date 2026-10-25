## 在一个小型 GF Profile 中保存或读取唯一 PackedByteArray section。
##
## context 只包含纯数据 token；Lease/Sink 在 Provider 内按操作保留，终态或
## Profile 注销时释放，不作为跨操作业务缓存。
class_name ChunkBlobSaveSectionProvider
extends GFSaveSectionProvider


# --- 常量 ---

const SECTION_ID: StringName = &"blob"
const SECTION_SCHEMA_VERSION: int = 1
const SAVE_LEASE_CONTEXT_KEY: StringName = &"chunk_profile_save_lease"
const LOAD_SINK_CONTEXT_KEY: StringName = &"chunk_profile_load_sink"


# --- 私有变量 ---

var _save_leases: Dictionary[StringName, ChunkProfileSaveLease] = {}
var _load_sinks: Dictionary[StringName, ChunkProfileLoadSink] = {}
var _next_load_serial: int = 1


# --- 生命周期方法 ---

func _init() -> void:
	section_id = SECTION_ID
	schema_version = SECTION_SCHEMA_VERSION
	save_enabled = true
	load_enabled = true
	required_on_load = true


## 在 GF 提交前保留该 Profile 的唯一 chunk 保存载荷。
## @param lease: 本次 chunk 保存尚未被领取的载荷 Lease。
func retain_save_lease(lease: ChunkProfileSaveLease) -> StringName:
	if lease == null or not lease.is_available() or _save_leases.has(lease.get_context_token()):
		return &""
	_save_leases[lease.get_context_token()] = lease
	return lease.get_context_token()


## 保存已抵达 GF 终态，之后不再有 Provider snapshot 准备工作。
## @param token: retain_save_lease() 为已终结保存保留的精确 token。
func release_save_lease(token: StringName) -> void:
	var _removed: bool = _save_leases.erase(token)


## 绑定一次性读取接收方，返回仅本 Provider 可解析的 token。
## @param sink: 本次 chunk 加载尚可接收载荷的一次性接收方。
func retain_load_sink(sink: ChunkProfileLoadSink) -> StringName:
	if sink == null or not sink.can_accept():
		return &""
	var token: StringName = StringName("load.%d.%d" % [get_instance_id(), _next_load_serial])
	_next_load_serial += 1
	_load_sinks[token] = sink
	return token


## 读取已完成或对应 Profile 已注销。
## @param token: retain_load_sink() 为本次加载签发的精确 token。
func release_load_sink(token: StringName) -> void:
	var _removed: bool = _load_sinks.erase(token)


## 最终注销/销毁边界释放所有操作引用，不发起 I/O。
func clear_operation_contexts() -> void:
	_save_leases.clear()
	_load_sinks.clear()


# --- 可重写钩子 / 虚方法 ---

func _begin_save_snapshot(
	context: Dictionary = {}
) -> GFSaveSectionSnapshotOperation:
	var token_value: Variant = context.get(SAVE_LEASE_CONTEXT_KEY)
	if not token_value is StringName:
		return null
	var lease_value: Variant = _save_leases.get(token_value)
	if not lease_value is ChunkProfileSaveLease:
		return null
	var lease: ChunkProfileSaveLease = lease_value
	if not lease.is_available():
		return null
	var payload: PackedByteArray = lease.claim()
	if not ChunkProfileSaveLease.is_valid_payload(payload):
		return null
	return make_completed_snapshot(payload)


func _capture_section(context: Dictionary = {}) -> GFSaveSection:
	var sink: ChunkProfileLoadSink = _get_load_sink(context)
	if sink == null or not sink.can_accept():
		return null
	return make_section(PackedByteArray())


func _apply_section(section: GFSaveSection, context: Dictionary = {}) -> Error:
	var sink: ChunkProfileLoadSink = _get_load_sink(context)
	if sink == null:
		return ERR_INVALID_DATA
	if not sink.can_accept():
		return ERR_ALREADY_IN_USE
	var payload_value: Variant = section.get_payload()
	if not payload_value is PackedByteArray:
		return ERR_INVALID_DATA
	var payload: PackedByteArray = payload_value
	if not ChunkProfileSaveLease.is_valid_payload(payload):
		return ERR_INVALID_DATA
	return sink.write_once(payload)


func _rollback_section(
	previous_section: GFSaveSection,
	context: Dictionary = {}
) -> Error:
	var sink: ChunkProfileLoadSink = _get_load_sink(context)
	if sink == null:
		return ERR_INVALID_DATA
	var previous_payload_value: Variant = previous_section.get_payload()
	if not previous_payload_value is PackedByteArray:
		return ERR_INVALID_DATA
	var previous_payload: PackedByteArray = previous_payload_value
	if not previous_payload.is_empty():
		return ERR_INVALID_DATA
	return sink.rollback_for_provider()


# --- 私有/辅助方法 ---

func _get_load_sink(context: Dictionary) -> ChunkProfileLoadSink:
	var token_value: Variant = context.get(LOAD_SINK_CONTEXT_KEY)
	if not token_value is StringName:
		return null
	var sink_value: Variant = _load_sinks.get(token_value)
	return sink_value if sink_value is ChunkProfileLoadSink else null
