## 把项目 chunk staging 请求委托给已注入的 GFSaveProfileUtility。
##
## Adapter 不构造 GF operation/result，也不访问 Storage private family。
class_name GfChunkProfileExecutor
extends ChunkProfileExecutor


# --- 私有变量 ---

var _profile_utility: GFSaveProfileUtility = null
var _providers: Dictionary[StringName, ChunkBlobSaveSectionProvider] = {}


# --- 生命周期方法 ---

func _init(profile_utility: GFSaveProfileUtility = null) -> void:
	_profile_utility = profile_utility


# --- 公共方法 ---

## 绑定项目刚注册的精确 Profile/Provider 对，不从 GF 私有状态反查。
## @param profile_id: 已成功注册到 GF 的 chunk Profile ID。
## @param provider: 该 Profile 唯一的 blob Provider 实例。
func register_provider(profile_id: StringName, provider: ChunkBlobSaveSectionProvider) -> bool:
	if profile_id == &"" or provider == null or _providers.has(profile_id):
		return false
	_providers[profile_id] = provider
	return true


## GF 已确认 Profile 注销后，释放该身份的全部运行期上下文。
## @param profile_id: GF 已确认注销的精确 chunk Profile ID。
func unregister_provider(profile_id: StringName) -> void:
	var provider_value: Variant = _providers.get(profile_id)
	if provider_value is ChunkBlobSaveSectionProvider:
		var provider: ChunkBlobSaveSectionProvider = provider_value
		provider.clear_operation_contexts()
	var _removed: bool = _providers.erase(profile_id)


## 最终 dispose 兜底，不声称任何在途磁盘操作已经取消。
func clear_providers() -> void:
	for profile_id: StringName in _providers.keys():
		unregister_provider(profile_id)


## 委托已注册 chunk Profile 的 public GF save 请求。
## @param profile_id: 已注册 chunk GF Profile 的 ID。
## @param request: 由 staging 编排器构造的类型化保存请求。
## @param lease: 项目私有载荷 Lease，与请求中的纯数据 token 对应。
func save_profile(
	profile_id: StringName,
	request: GFSaveProfileRequest,
	lease: ChunkProfileSaveLease
) -> GFSaveProfileOperation:
	if _profile_utility == null or profile_id == &"" or request == null or lease == null:
		return null
	var provider_value: Variant = _providers.get(profile_id)
	if not provider_value is ChunkBlobSaveSectionProvider:
		return null
	var provider: ChunkBlobSaveSectionProvider = provider_value
	var token: StringName = provider.retain_save_lease(lease)
	if token == &"":
		return null
	var operation: GFSaveProfileOperation = _profile_utility.save_profile(profile_id, request)
	if operation == null or operation.is_completed():
		provider.release_save_lease(token)
	else:
		@warning_ignore("int_as_enum_without_cast")
		var _connected: Error = operation.completed.connect(
			_on_save_completed.bind(provider, token), CONNECT_ONE_SHOT
		)
	return operation


# --- 信号处理函数 ---

func _on_save_completed(
	_result: GFSaveProfileResult,
	provider: ChunkBlobSaveSectionProvider,
	token: StringName
) -> void:
	provider.release_save_lease(token)
