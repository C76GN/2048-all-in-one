# 架构说明

本项目是 Godot 4.7 与当前 vendored GF Framework 的 2048 示例项目。目录严格采用 GF 内置 `Feature-Cohesive` 契约：业务能力优先内聚在 Feature 内，GF 的 Model、System、Utility、Controller 等是 Feature 内部的逻辑层，不再作为项目根目录的类型桶。

## 目录契约

`gf_project_profile.json` 采用 GF 13 的 schema 2，并收紧了内置 `feature_cohesive_v2.json`：

- `app/`：启动入口、Composition Root 和跨 Feature 装配。
- `features/<feature_id>/`：单个业务能力拥有的脚本、场景、资源、文档和局部工具。
- `shared/`：确实被多个 Feature 复用的契约、基础算法、UI 原语、素材和 Utility。
- `tests/`：跨 Feature 契约测试、集成测试和回归测试。
- `tools/`：项目级验证、构建和维护工具。
- `docs/`：项目级架构、规范和维护文档。
- `build/`：验证报告、导出检查和其他可再生产物；由 GF 合同中的 `generated_artifacts` 模块拥有，不得混入手写源码或运行时资源。
- `addons/gf/` 与 `addons/gut/`：vendored GF 与 GUT，不属于项目业务 Feature。
- `addons/wechat_minigame_smoke_export/`：项目自有、由验证模块拥有的 profile-specific EditorExportPlugin；历史目录名保留，但实现同时为微信冒烟与正式 release 映射各自经过验证的字体子集，普通桌面/Web 发布不启用该定制。

旧的 `scripts/`、`scenes/`、`resources/`、`assets/` 和 `asset_library/` 根目录不再承载项目文件，也不提供旧路径别名。

所有手写路径使用小写 `snake_case`。项目脚本的 `class_name` 必须由文件名直接执行 `to_pascal_case()` 得到，不为 UI、HUD 等缩写保留大小写例外，例如 `game_ui_controller.gd -> GameUiController`、`hud.gd -> Hud`。`features/asset_library/resources/source_packs/**` 是明确隔离的上游原始素材区，为保存来源真实性而不重命名文件；该例外不得扩散到正式运行时素材、评审记录或项目代码。

## Feature 所有权

| Feature | 所有权 |
| --- | --- |
| `accessibility` | 棋盘与回合的规范无障碍语义摘要、字幕同源文本、复制入口和未来平台辅助技术投影 |
| `gameplay` | 纯确定性玩法内核：棋盘拓扑与状态、移动命令、规则、模式目录、回合结果、检查点、确定性与提示 |
| `game_session` | 统一对局启动、会话模型与状态、玩家/回放输入、游戏场景控制器、HUD、动画和跨 Feature 运行期编排 |
| `navigation` | 场景路由与 UI Route Adapter、主菜单、模式选择以及“继续游戏”“读取存档”等稳定入口 |
| `saved_content_browser` | 书签与回放共用的列表页面壳、响应式布局、焦点、虚拟化、预览和删除事务交互 |
| `board_editor` | 玩家棋盘草稿、局部撤销历史、自定义模板目录和 `custom_boards` GFSaveProfile section |
| `settings` | 应用设置模型、设置持久化和设置界面 |
| `bookmarks` | 书签数据、保存流程、最近可继续书签查询、读取存档列表和预览入口 |
| `replays` | 回放数据、记录与校验、目录查询、播放请求和回放列表业务语义 |
| `player_profiles` | 设备内本地账号目录、账号切换事务、个人信息页和跨账号本地榜查询入口 |
| `progress` | 按账号隔离的最高分、模式摘要、规范结果、资格过滤排行榜和 `progress` GFSaveProfile section |
| `tile_lab` | 玩家方块蓝图、`TileDefinition` + `GFCapabilityRecipe` 组合、冲突解释和隔离沙盒试验 |
| `tile_catalog` | 方块定义目录、组合/拓扑发现、响应式图鉴和 `discoveries` GFSaveProfile section |
| `achievements` | 数据驱动成就目录、GF Quest 运行时投影、成就列表和 `achievements` GFSaveProfile section |
| `persistence` | 通用玩家数据 section 协议、主/分块 GFSaveProfile 事务编排、可见提交与存储诊断 |
| `platform_runtime` | 平台 Adapter 选择、Godot 生命周期桥接、Web/微信准备契约和平台冒烟入口 |
| `themes` | 视觉/音效主题、模式视觉 Profile、可复用棋盘与方块表现原语、主题化 UI 宿主与布局、UI 色板、棋盘反馈和主题内容包 |
| `asset_library` | 可复用素材内容包、候选评审、授权、引用审计和局部导入工具 |
| `diagnostics` | 项目诊断快照、支持报告和仅开发环境使用的独立诊断工作区 |

Feature 的 `scripts/` 内可以继续使用 `models/`、`systems/`、`utilities/` 等 GF 层目录，但这些目录只表达该 Feature 内部职责。例如 `features/replays/scripts/systems/` 只包含回放系统，不再和存档、路由、棋盘系统混放。

## 依赖方向

1. `app` 可以引用所有 Feature 与 `shared`，但只负责装配和启动，不实现业务规则。
2. Feature 可以依赖 GF、`shared` 和其他 Feature 的稳定公开契约，不得依赖 `app`。
3. `shared` 不得引用任何 Feature；否则相应代码应回到真正拥有它的 Feature。
4. 跨 Feature 协作优先使用 GF Model、System、Utility、Command、Query、事件或资源键，不使用跨场景 NodePath 形成隐式依赖。
5. Feature 私有资源路径不得成为其他 Feature 的持久化数据格式；跨 Feature 资源使用稳定资源键或公开 Resource 类型。
6. 新文件先确定所有权，再选择 GF 层。禁止为了方便重新创建全局类型桶。

## Module 深度与公开 Seam

- **Module** 是拥有明确生命周期和删除边界的 Feature 内能力；目录本身不自动构成 Module，只有被 Composition Root 装配并提供稳定 **Interface** 的能力才算 Module。
- **Interface** 是其他 Feature 可以依赖的最小公开面，包括强类型数据、System/Utility 查询、领域事件、稳定资源键和 route ID。具体节点、文件路径、缓存结构与序列化细节属于 **Implementation**，不得穿透边界。
- **Depth** 来自“小 Interface 隐藏足够多的校验、事务、生命周期与恢复策略”，不是通过增加一层同名转发类制造抽象。只转发调用且不增加约束的浅层包装应删除。
- **Seam** 必须落在真实可替换或可独立验证的位置：例如本地账号目录与玩家 Profile 切换、设备内排行榜与未来线上榜、项目方块蓝图与 GF Recipe 仲裁、Godot 平台事实与 `GFPlatformRuntime`。
- **Adapter** 只在 Seam 上翻译两个已存在的契约；不得拥有被适配领域的规则，也不得把供应商 API、场景 NodePath 或存储路径泄漏给调用方。
- **Leverage** 优先来自复用 GF 已安装能力处理生命周期、预算、目录、事务、输入与导航；产品身份、资格、排行分组、方块内容与冲突文案仍由项目拥有。
- **Locality** 要求一次业务变更主要停留在所属 Feature。若修改一个产品概念必须同时了解多个 Feature 的私有 Implementation，应先收紧公开 Interface，而不是把代码搬进 `shared`。
- **跨 Feature Port** 只在 `shared` 保存最小契约：`GameSessionLaunchPort` 接收稳定路径、ID 与严格值快照；`GameSceneRouterPort` 只暴露 `enter_gameplay()`、`restart_current_scene()`、`return_to_main_menu()` 三个 typed intent，场景路径解析归 navigation Implementation；`GameUiRouterPort` 接收稳定 UI route intent。Composition Root 把同一个 `GameSessionLaunchSystem`、`SceneRouterSystem` 与 `GameUiRouterUtility` 实例分别注册为具体类型和对应 Port 的 alias，调用方不得向下转型或依赖实现路径。
- **共享页面 Module** 仍应拥有自己的 Feature 边界。`saved_content_browser` 的 `BaseListMenu` 隐藏列表物化、焦点、预览、响应式布局和删除终态；`bookmarks` 与 `replays` 只实现各自的数据查询、文案和稳定 ID 激活动作，不把这个深实现放进 `shared`，也不依赖 navigation 的具体 Router 类型。

## 启动与装配

1. `app/scenes/boot.tscn` 加载不引用 GF 或玩法资源的极轻 `app/scripts/boot.gd`，立即承接原生静态首帧并显示低成本扫条。
2. 轻量 Boot 通过 `ResourceLoader.load_threaded_request()` 加载 `app/scripts/boot_runtime.gd`；正式编排器就绪后仍复用同一静态启动壳，只向它发布 `GFAsyncProgress`，并在壳的遮挡下加载完整依赖链。
3. BootRuntime 创建根 `GFArchitecture` 并启用 `strict_dependency_lookup`；GF 11 中声明依赖始终是强生命周期契约。随后调用 `await Gf.init()`；若 `Gf.init()` 返回 `false`，则按启动失败处理并终止后续启动流程。
4. GF 根据 `project.godot` 的 `gf/project/installers` 执行 `GameArchitectureInstaller`。
5. `app/scripts/game_architecture_installer.gd` 声明项目 Model、System、Utility；GF 扩展拥有的模块由扩展 Installer 自动装配。
6. BootRuntime 通过 `GFSceneUtility` 预热主菜单，并配置 Feature-Cohesive 的 `features/navigation/resources/scene_preload_map.tres`；场景图只预热最高频相邻路径。随后每次 `SceneRouterSystem.request_scene_change()` 都在覆盖转场前显式调用一次 `prime_scene()`，正式 `load_scene_with_transition()` 将 `preload_before_change` 保持为 `false`，由 `GFSceneUtility.load_scene_async()` 直接复用已缓存或仍在进行中的同资源请求，禁止在正式切换阶段再次提交第二次预载。
7. BootRuntime 先以当前 `GameFeedbackBudget` 过滤 `startup_render_warmup_manifest.tres`，再由 `GFRenderWarmupUtility` 只加载并触碰本构建实际启用的转场、焦点、背景和庆祝 Shader；正式微信首次默认 `MINIMAL` 且跳过已关闭的背景/庆祝 Shader。随后在不透明启动页背后提交同一预算约束的 `GameplayVisualWarmup` 首绘，补足 GF 通用资源预热无法表达的方块轮廓、母题和反馈画布自绘 pipeline。缓存和预绘节点在首帧提交后按组释放；玩家后续首次启用某个可选 Shader role 时，由 `GameThemeUtility` 先执行一次 role-scoped warmup，失败则保持 Shader 禁用。

Boot 和路由依赖缺失时必须明确失败，不保留 `SceneTree.change_scene_to_file()` 等旁路。

## GF 模块约束

- GF 初始化分四阶段：`init()` 只初始化模块自己的内部状态，`async_init()` 只执行该模块自己的异步准备，`ready()` 才解析已声明的跨模块依赖并建立 owner-bound 连接，`begin_activation(scope)` 才等待必须在架构开放前形成终态的外部工作。关闭时 `begin_quiesce(scope)` 先停止新工作准入并取消或排空已接纳操作，随后 `dispose()` 做幂等资源释放，`release_dependencies()` 再断开依赖引用；不得把异步启动塞回 `ready()`，也不得依赖 `dispose()` 轮询等待。
- 只有 `app/scripts/boot.gd` 与其线程加载的 `app/scripts/boot_runtime.gd` 组成应用 Composition Root，可以直接访问全局 `Gf`；其他业务脚本必须使用 GF Module 注入、`GFController` 或项目的 `GameUiController`。`verification` Module 中只有 `tools/gf_tool_architecture_access.gd` 可以为真实运行态截图与性能验收解析 `Gf` AutoLoad，并且只暴露 Model/System/Utility 三个窄查询；其他工具不得按节点名查找 `Gf` 或动态转发任意成员。
- Model 只表达可观察状态，不操作场景节点。
- System 编排业务流程，通过明确的 GF 接口访问其他模块。
- Utility 封装稳定的项目 Adapter；仅转发调用且没有增加约束的浅层 Utility 应删除。
- 只有 `ProjectContentCatalogUtility` 可以修改项目级 `GFContentPackageUtility` source root 或触发目录重建；Feature 目录 Utility 只能查询目录快照和稳定资源键。
- Controller 连接场景树与 GF 架构，不实现棋盘算法或存档格式。
- Command 表达可撤销玩家操作；移动继续由 `GFCommandHistoryUtility` 管理。
- Rule 是资源化策略，通过 `RuleContext` 获取确定性依赖，不直接访问全局 `Gf`。
- UI 使用 Route、事件、Controller 或 Query 获取业务能力，不直接查找其他 Feature 的节点。

## 核心数据流

### 对局启动

1. 模式选择页只向 `GameSessionLaunchPort` 提交已登记模式资源路径、`BoardTopology.to_dict()` 的严格副本、seed、seed 来源和自定义棋盘标记；主菜单的继续入口经同一 Port 查询并提交最新可恢复书签 ID，书签与回放列表也只提交当前玩家目录中的稳定 UUID v7，不传递 UI 持有的可变 Resource。
2. `game_session` 的 `GameSessionLaunchSystem` 在请求边界重新解析模式目录、书签或回放，复核规则集与拓扑契约，并为写入 `AppConfigModel` 的对象创建隔离副本。navigation、bookmarks 与 replays 不读取或写入该会话模型。
3. 只有全部校验通过后，启动 System 才统一提交下一局选择，并经 `GameSceneRouterPort.enter_gameplay()` 提交稳定意图；navigation 独占意图到 `features/game_session/scenes/game/game_play.tscn` 的映射。无效 ID、模式或拓扑必须失败关闭，保持原会话状态和当前场景不变。
4. `GameSessionLaunchPort` 与 `GameSceneRouterPort` 由 Composition Root 注入；调用方不得保存 gameplay/raw scene path、直接访问 `SceneRouterSystem`，或以 `SceneTree.change_scene_to_file()` 建立第二条启动路径。重开与返回同样只提交 `restart_current_scene()` / `return_to_main_menu()`。

### 玩家移动

1. `game_session` 的 `PlayerInputSystem` 从 `GFInputMappingUtility` 消费该 Feature 拥有的 `GFInputContext`；动画门控期间只把最新移动意图写入 `GFInputAssistUtility` 的 `0.18s` 有界缓冲，并在暂停、会话或场景边界清空。同属 `game_session` 的 `GameInputProfileUtility` 是玩家覆盖和冲突校验的唯一入口，默认绑定仍由资源声明。HUD 与触摸手势产生的合成输入统一经 `GameVirtualActionPulseUtility` 写入调用方拥有的 `GFVirtualInputSource`：GF 拥有计时、owner、lease 和 `GFVirtualInputPulseOperation` 唯一终态，项目 Adapter 只定义“同一动作再次点击时先释放旧贡献，再建立新的 `just_started` 边沿”的可重触发语义。
2. `MoveCommand` 调用棋盘 System 更新 `GridModel`；`BoardTopology` 是活跃空间唯一真源，移动方向由连续 lane 表达，空洞会切断 lane。
3. `MovementRule` 只确定移动和碰撞候选，`TileCompositionUtility` 通过 `GFCapabilityUtility` 解析双方共同 Recipe 能力并仲裁交互提案。
4. gameplay 的 `GridMovementSystem` 为有效移动生成无 Node 的强类型 `TurnResult`；它显式携带移动、合并、生成和转化 transition，以及分数、最大值和规则统计汇总。`game_session` 的 `GameTurnSystem` 将该结果封装为一次性的 `GameMoveTurnAction`，交给扩展拥有的 `GFTurnFlowSystem`。
5. GF 为回合 Action 注入 gameplay 的 `RuleSystem` 与 game_session 的 `GameFlowSystem`，顺序完成移动统计、生成规则和目标/失败结算；不再派发项目私有 `TURN_FINISHED` 事件。
6. `GFCommandHistoryUtility` 保存包含定义、实际 Recipe 清单和能力状态的严格棋盘快照。
7. 业务事件携带同一个 `TurnResult` 到 game_session 的 `GameBoardController`；表现层只把 typed transition 投影成动画指令，不能从场景节点或字符串 Dictionary 反推领域结果。themes 的定义视觉家族与 Recipe 视觉层共同生成方块表现。
8. game_session 的 `BoardTweenBatchAction` 把同一批已有 Tween 适配成可等待的 `GFVisualAction`。
9. game_session 的 `GameBoardAnimationUtility` 从扩展拥有的 `GFActionQueueSystem` 取得 `gameplay.board_animation` 命名队列，并绑定当前棋盘生命周期。每批 Tween 返回一个 `GFActionExecution`，完成、重定向或棋盘离树时只结算一次。缓冲、动画期间阻断、实时取消并按模型快照重定向三种策略只在该 Adapter 仲裁；棋盘 Action 不使用默认队列或 fire-and-forget。

方块组合详细契约见 `features/gameplay/docs/tile_composition.md`。

### 棋盘拓扑

1. `BoardTopology` 只描述规范化活跃单元，不保存方块；`GridModel` 以坐标到 `TileState` 的稀疏映射保存占用状态，不再维护完整二维空数组。
2. `BoardTopologyTemplate` 属于模式配置，声明固定拓扑或可变矩形范围。模式选择页把原 3x3 至 8x8 选项转换成矩形拓扑，`board_editor` 则提交经过同一模板复核的自定义拓扑。
3. `GridMovementSystem`、`GridSpawnSystem` 与 `StandardGameOverRule` 只遍历活跃单元和真实相邻关系；任何系统不得按包围盒把空洞实体化，也不得让方块跨越空洞。
4. 撤销、书签、回放和玩家 GFSaveProfile 共用严格拓扑快照；对局 ID、统计和本地排行榜分组使用语义 ID 加内容指纹的稳定键。
5. GF 继续拥有验证报告、确定性随机、命令历史、关卡 Session 和持久化事务；四向稀疏拓扑是 gameplay 领域对象，不误用 GF flow graph 或 hex grid 表达不同语义。
6. game_session 的玩法 `BoardViewport` 与 board_editor 的 `CanvasViewport` 都由 `GFSpatialCanvas2D` 持有内容根、视图状态、缩放、平移和世界/画布坐标转换；`BoardWorldViewportController` 由 game_session 拥有，只追加 HUD fit inset、边缘余量和完整聚焦构图策略。HUD 保持在视口外的屏幕空间，诊断 UI 不进入玩家场景树。
7. `GFSpatialCanvas2D` 通过自己的 `GFSpatialCanvasInputPolicy` 和内部 `GFPointerGestureUtility` 统一拥有中键拖动、滚轮、原生 pan/magnify 与多指平移缩放；控制器把事件交给 `handle_input_event()`，不再创建第二套通用手势状态机。项目只保留产品专属仲裁：玩法单指短滑转换为移动意图，编辑器左/右键与单指笔刷转换为草稿命令；第二根手指出现时必须取消尚未提交的编辑笔画。`GFViewportUtility` 只处理物理安全区与显示边界，`GFSignalUtility` 负责宿主生命周期内的连接所有权。
8. 单指短滑由 `BoardWorldViewportController` 分类后，经 game_session 的 `GameVirtualActionPulseUtility` 与 `GFVirtualInputSource` 写入 `GameplayInputActions`；HUD 按钮使用同一 typed pulse Adapter，并选择 GF `RETRIGGER` 策略原子完成旧 lease 释放、新 generation 写入和 release-to-press 边沿，不再以 `clear_action()`、`GFTimerUtility`、布尔标记或 fire-and-forget 回调自行模拟按下/释放。项目 Adapter 只保留产品策略并观察类型化终态，`PlayerInputSystem` 仍是唯一消费由 game_session 拥有且 `context_id` 为 `gameplay` 的 `GFInputContext`、再创建 gameplay `MoveCommand` 的入口。双指序列只控制视口，UI 控件拥有更高事件优先级。
9. game_session 的 `GameplayResponsiveLayoutController` 让棋盘占满玩法内容区，并把 HUD 保持为覆盖全屏的独立安全区层：分数位于顶部中间，操作提示位于左下，暂停/撤销/重做/书签/只读提示位于右下，详细状态按需展开。GF 通知与回合字幕共用 `FeedbackRail`；横屏位于棋盘右侧，并按棋盘实际世界包围盒宽高比动态求解 right fit inset，保证棋盘连同 `50px` 动效包络停在操作栏左侧；棋盘几何变化会触发布局重算。竖屏反馈轨位于棋盘与触控区之间，三种布局都不得与棋盘相交。继承布局的左右栏始终关闭，不恢复通用信息栏。
10. `BoardTopology.get_cells_in_rect()` 是超大稀疏棋盘的可见窗口查询入口；game_session 的 `GameBoardController` 通过 `GFObjectPoolUtility` 仅挂载当前可见格与方块节点，窗口外节点可以回收但模型与快照保持完整。
11. 棋盘动画由 game_session 的 `GameBoardAnimationUtility` GF 命名队列拥有生命周期；视口变化不得释放正在执行 Tween 的方块，Action 完成或取消后按当前可见区域重建表现缓存。实时响应模式取消旧 Tween 后必须先从当前模型快照恢复表现，再执行新命令。
12. game_session 的 `GamePlayController` 在棋盘完成初始化后发布由 gameplay 拥有的 `BoardTopologyReadyData`；该事件只携带复制隔离的 `BoardTopology`，供 `TileDiscoverySystem` 等领域观察者消费，不暴露会话控制器或表现节点。同一控制器另行发布由 game_session 拥有的 `GameplayBoardReadyData`，只供 diagnostics 建立开发期棋盘表现上下文。
13. `board_editor` 拥有独立 GF 输入上下文和 `board_editor_undo`、`board_editor_redo` 抽象动作；编辑器快捷键不得依赖未注册的 Godot `InputMap` 动作。场景控件与草稿信号统一由 `GFSignalUtility` 持有连接生命周期。
14. `CanvasViewportMath` 仅保存 gameplay 的 HUD inset 构图与边缘余量纯策略；它不再持有或写入画布变换。编辑器用稳定世界尺寸绘制草稿；`GFSpatialCanvas2D` 的输入策略拥有通用视口操作，`BoardEditorViewportController` 只保留左/右键、单指绘制和笔画提交/取消语义。
15. `BoardEditorResponsiveLayoutController` 负责桌面三栏、紧凑横屏和竖屏布局。紧凑布局以编辑/模板分区替代被压缩的三栏，竖屏工具栏位于画布上方。任务页通过 `GameTaskPageLayoutUtility.apply_required_safe_area_margins()` 唯一委托 `GFViewportUtility` 叠加物理安全区。窗口由容器确定，模式选择页按 `GFWindowLayout` 的逻辑可见区与像素比例计算布局参考尺寸。缺失 GF Utility 时显式报告并拒绝写入，不得以主题边距恢复第二套静默 fallback。

详细契约见 `features/gameplay/docs/board_topology.md`。

### 确定性提示

1. `DeterministicHintQuery` 只接受调用方捕获的棋盘快照和 `snapshot_id`，不持有 Architecture，也不调用 `GridModel`、规则、命令历史或随机流。提示结果没有执行入口，不属于教程、回放命令或 canonical gameplay state。
2. 查询的结构校验、拓扑遍历和四向评分逐步消费 `GFExecutionBudget`。玩家可见方向只由固定 `max_steps` 和固定四向顺序决定；`Hud` 把纯快照交给 `GFBackgroundWorkUtility`，以 work ID、generation 和 owner 生命周期取消迟到工作，主线程不再同步执行最多 12,000 步。后台输入先由 `GFDataSnapshot.capture()` 捕获，失败时直接显示提示不可用。诊断调用仍可设置 `max_elapsed_msec` 终止昂贵工作，但时间截止受设备负载影响，其部分结果不得展示、持久化或进入排行。
3. 评分只使用连续 lane 的压缩空间、可比较相邻结构和移动前沿稳定性，不承诺模式专用合并结果；任意 `BoardTopology` 和全部正式模式共享同一算法及固定四向 tie-break，缺少强信号时显式返回通用降级解释。
4. `DeterministicHintWorker` 从快照导出独立的工作副本。GF 通过第二参数传入线程安全的 `GFBackgroundWorkContext`，工作线程把 `context.get_cancel_token()` 返回的只读 `GFCancellationView` 同时交给快照复制和执行预算。取消前后的结果均携带原始快照 ID 和 generation。冻结手动时钟避免把调度耗时写入确定性结果。`Hud` 在捕获边界使用 `GameDeterminismUtility` 计算摘要，并在后台结果回到主线程后重新读取当前快照复核。移动、刷新、尺寸、状态变化或 HUD 退出会递增 generation 并取消对应的 GF 任务；摘要不一致、迟到、取消、无效快照或墙钟截止结果不得显示。
5. 键盘、手柄和触摸按钮统一写入由 game_session 拥有且 `context_id` 为 `gameplay` 的 `GFInputContext` 的 `request_hint` 动作，再由同 Feature 的 `PlayerInputSystem` 发布只读请求事件；任何输入表面都不得直接执行建议方向。

### 对局资格与本地排行榜

1. `GameSessionMetadata` 冻结本局 seed 来源和 `GameCompetitionEligibility`。资格快照不可变；调试改写、回放续玩、书签恢复、撤销/重做、自定义棋盘和手动 seed 都是显式失格原因，普通随机对局只有在没有这些原因时才合格。
2. `GameResultRecordedData` 冻结模式、拓扑、规则集 ID/版本/指纹、初始 seed、最终 canonical state hash、资格快照和结算指标，并以严格 hash 拒绝字段漂移。结果只在成功写入 `progress` section 后成为规范事实。
3. `ProgressStatsSystem` 把严格结果写入当前账号的有界最近结果；调试改写不推进统计或成就。只有 `is_competition_eligible()` 为真的结果进入本地排行榜，分组身份固定为 `mode_id`、`board_key`、`ruleset_id`、`ruleset_version` 和 `ruleset_fingerprint`。
4. `player_profiles` 只消费 `ProgressStatsSystem` 的一次性异步设备快照：`PlayerProfileDialog` 先通过 `LocalAccountSystem` 把目录冻结为 progress-owned `DeviceProgressAccountCatalogSnapshot`，其中只含活动账号 ID 与规范 `account_id/display_name/last_active_at/profile_file_name` 描述符；值对象构造和读取均复制隔离，`progress` 不反向依赖 `LocalAccountCatalogUtility` 或 `LocalPlayerAccount`。请求开始时必须确认输入快照的活动账号 Profile 路径与 `GameSaveGraphUtility` 当前路径一致，否则以 reconciliation `ERR_BUSY` 结束，禁止把活动内存归给错误账号；一致时当前账号取最新内存 section，N 个账号只异步读取 N-1 个非活动 Profile。`GFAsyncBatch` 汇总后，个人模式摘要、榜单分组和切换均为纯内存投影。账号页用局部 `GFUILoadingUtility` 管理快照等待，只有未结算请求才取得绑定当前弹窗的 lease。切换时立即撤下旧数据并释放旧请求。最短展示期结束后再次核对活动账号，过期结果不能回写。损坏账号只产生 partial issue，取消或页面销毁会断开 owner-bound `GFSignalUtility` 连接并拒绝迟到结果。聚合不能改写其他账号 Profile，也不能放宽单条结果校验。
5. `GameFlowSystem` 的终局持久化 saga 冻结触发结算时的 Profile 路径：同一 Profile 内开始新会话不影响已经成立的结果与回放写入；账号或 Profile 在 saga 开始前或进度写入后发生切换时，立即停止剩余写入，禁止把旧对局结果或回放落入新账号。
6. 本地排行榜只是离线设备内参考，不是平台或服务端权威证明。未来 Steam、微信或独立后端接入必须通过显式 bridge contract 重新定义上传、校验和裁决边界，不能把本地 Profile 或排行榜结果直接冒充线上真源。

### 本地账号与玩家 Profile

1. `LocalAccountCatalogUtility` 只拥有设备级账号身份目录；每个账号映射到独立主 Profile，统计、书签、回放、成就、图鉴和试验台数据仍由各 Feature 的业务 section provider 拥有。大型 Section 使用的 A/B chunk Profiles 只由 `persistence` 从主身份派生，不能成为账号目录中的第二套身份。
2. `LocalAccountSystem` 是创建、重命名、切换和删除账号的唯一异步业务 Interface。账号变更必须以一次性 operation/result 事务协调目录与 Profile，outcome-unknown 时保留所有权并阻断后续变更；页面只投影结果，不读取目录文件、拼接路径或拥有存档事务。System 继续拥有 GF IO、signal lifecycle 与领域事件发布，单一 `LocalAccountReconciliationSaga` 则以互斥 tagged state 独占目录补偿或 Profile 对齐的 phase、等待/阻塞 condition、精确证据接纳、显式重臂和一次性 publication effect，cleanup 只能作为目录补偿子阶段；诊断 Dictionary 不得反向驱动状态。启动期通过 GF `begin_activation()` 等待 `GameSaveGraphUtility.begin_bootstrap_profile()` 的真实异步终态，关闭期通过 `begin_quiesce()` 停止准入并排空已接纳 saga；不得在生命周期 Hook 中同步轮询 Storage，也不得在 quiesce 后发布运行期事件。精确文件边界、切换顺序、恢复与 schema 契约见 [`docs/save_model.md`](./save_model.md)。

### 方块试验台

1. `tile_lab` 只保存项目拥有的稳定蓝图身份、定义/Recipe 身份与预览参数；`TileCompositionUtility` 仍是能力匹配和交互仲裁的唯一 Interface。
2. 沙盒状态与普通对局的 canonical state、命令历史、回放、统计和排行资格隔离，蓝图进入当前账号的独立 section。具体字段、校验、保存和沙盒行为见 [`features/tile_lab/docs/tile_lab.md`](../features/tile_lab/docs/tile_lab.md)。

### 开发诊断工作区

1. `GameArchitectureInstaller` 直接绑定官方 `GFDiagnosticsUtility` 无 UI 聚合核心，用于接收 `gf.action_queue` 等扩展的运行时贡献；GF 通过 `GFArchitecture.find_utility()` 静默探测可选 Console，不削弱严格必需依赖查询。Composition Root 只在显式 `with_dev_tools` feature 下按路径加载 `features/diagnostics/scripts/installers/game_diagnostics_installer.gd`，再补齐 Console、Debug Overlay、Inspector、Screenshot 与 `TestToolUtility`，避免开发界面进入玩家首屏依赖链。
2. game_session 的 `GamePlayController` 不引用 `TestToolUtility`、`TestPanel` 或 diagnostics 资源；它发布由 game_session 拥有的 `GameplayBoardReadyData`，由 diagnostics 订阅并持有开发上下文，依赖方向保持为 diagnostics -> game_session。面向领域观察者的复制隔离拓扑则通过由 gameplay 拥有的 `BoardTopologyReadyData` 发布，tile_catalog 只依赖 gameplay，不接触会话控制器。
3. `TestToolUtility` 默认不自动弹窗；仅在 `F4` 或控制台显式请求时按需创建非 transient、非 exclusive 的 `GameplayDiagnosticsWindow`，场景切换时释放窗口和棋盘引用。窗口关闭只隐藏工作区，当前对局内可再次打开。
4. 工作区使用独立 GF `diagnostics` 输入上下文，`F4` 通过 `GFInputMappingUtility` 切换窗口；`toggle_test_tools` 由 `GFConsoleUtility` 注册；窗口信号由 `GFSignalUtility` 持有生命周期。
5. 独立窗口不是 `GFUIRouterUtility` 的玩家 UI Route，也不参与回放、截图布局或移动端安全区。它自行通过 `GameThemeUtility`、`GameUiStyleUtility` 和 `GameUiMotionUtility` 应用当前主题与交互状态。
6. 需要工作区的专用开发导出必须声明 `with_dev_tools` custom feature；不得通过 `OS.is_debug_build()` 或 `editor` 自动开启，以免普通调试运行掩盖真实启动性能。

### 主题切换

1. Composition Root 把内置素材、内置主题和 `user://content_packages` 配置给 `ProjectContentCatalogUtility`。
2. `ProjectContentCatalogUtility` 是唯一可以注册 source root、重建 `GFContentPackageUtility` 目录并同步 `GFResourceResolverUtility` 的项目 Module。目录提交后发布 `catalog_refreshed`；`GameAssetLibraryUtility` 通过 owner-bound `GFSignalUtility` 订阅该信号，为新目录先构造候选 `GFAssetCatalog`，再用 `GFAssetCatalogRuntime.replace_mount_catalog()` 原子替换现有 mount。构建或替换失败必须保留上一 revision，调用方不得观察到半更新目录。同步启动刷新在报告中只暴露有界的耗时、source root、包与资源计数，超过 50 ms 时记录诊断告警；是否需要框架级异步重建必须以目标平台包规模基准决定，不能先复制第二套目录状态机。
3. `GameThemeCatalogUtility` 只读取 manifest metadata，建立 `GameThemeDescriptor` 索引；设置菜单枚举主题时不加载完整资源。
4. 用户选择主题后，`GameThemeUtility` 先让 `GameThemeCatalogUtility` 只解析根资源路径，再由 `GFResourceRegistryTools` 收集完整依赖图并创建手动提交的 `GFAssetLoadSession`；业务代码不得在激活路径同步 `load()` 主题资源。Composition Root 在 Asset、Scene 和 BackgroundWork Utility 之前注册唯一共享 `GFResourceBroker`，由框架统一限制 threaded `ResourceLoader` 并发、复用同资源请求并收敛消费者取消；项目不再为三条加载路径各自实现调度器。
5. 会话在 staging group 全量成功后校验资源类型、稳定主题 ID 和业务报告，随后提交唯一目标资源组并用 `GFActivationTransaction` 应用主题。当前视觉与声音主题由两个稳定用途键的 `GFAssetSlot` 强持有，槽位负责类型契约、单调 generation 与 Utility dispose 终态释放；只有事务和槽位提交都成功才替换当前组。旧组通过 `GFAssetUtility.unload_group(..., false)` 仅释放自身 membership/pin，缓存交给 GF 的有界 LRU 回收，避免 eager removal 误伤未来由其他资源组共享的路径；失败则保留旧主题、旧银行和设置。
6. `BootRuntime` 在 `Gf.init()` 后显式等待视觉与声音主题均完成首次提交，再执行渲染预热和入口场景预加载。设置页等待真实激活结果并在会话期间禁用对应选择器，连续请求由主题 Utility 取消旧会话并以序列号拒绝迟到回调。
7. 视觉 Profile 交给 `GFShaderParameterUtility`；`GameUiMotionProfile` 随视觉主题一同校验和事务激活，向 `GameUiMotionUtility` 提供语义化节拍，不让页面散落 Tween 常量。`GameBoardFeedbackProfile` 以 `GameFeedbackRecipe` 为领域事件定义颜色、时长、冲击、碎片、Shake 与 Haptic，`GameFeedbackPerformanceMatrix` 再按 `FULL`、`REDUCED`、`MINIMAL` 和无障碍状态施加硬预算。`GameBoardFeedbackUtility` 编排 GF Shake/Haptic/Shader 与项目表现节点：普通 MOVE 只保留有界根节点确认，MERGE 及以上才启用强调通道；`BoardMotionBackdrop` 只在棋盘后层绘制局部棋格和有界纸片，`BoardFeedbackCanvas` 保留方块碰撞层。所有表现只消费已经提交的 `TurnResult`，不得写回模型或推进 gameplay RNG。`GameplayAcceptanceMatrix` 用 `GFMetricSeries` 对输入、尺寸和 P95 性能门槛给出有证据的结论，并通过 GF Diagnostics/Support Report 暴露契约。`GFFrameIntervalSeries` 使用同一单调时钟、同一采样授权和最多 256 个间隔。只在评估阶段汇总超预算次数、P95、P99 和最慢的连续三帧。失焦、暂停或切后台时切断连续性，恢复首帧重建基准。声音银行通过 `GFAudioUtility.mount_audio_bank()` 获取令牌，`GameAudioTheme` 从 `TurnResult` 选择单一主事件，`GameThemeUtility` 以 `GFAudioEvent` 发布；细分事件由 `GFAudioBank` 层级回退，切换或释放时明确卸载旧银行。
8. `GFAudioUtility` 的内置 Godot 路径直接支持 bank、BGM/ambient、crossfade、总线混音、ducking、播放池与 SFX 并发/溢出控制，并负责 SceneTree 先释放 root-owned BGM 播放器时的幂等安全清理。`GameBackgroundMusicUtility.ready()` 只解析依赖、建立 owner-bound 目录信号并刷新播放清单，`begin_activation(scope)` 才开放运行期并按配置启动可选音乐；本地音乐包缺失或单曲后台读取失败不阻塞架构 activation。曲目读取完成后必须消费 `start_bgm_clip()` 的 `GFBgmStartOperation` 唯一终态，成功时只以结果返回的 `GFBgmSessionHandle` 表达播放所有权；自然结束和物理失败由该精确句柄的 `ended` 终态驱动下一首或坏曲隔离，`SUPERSEDED`、`REPLACED`、`STOPPED` 等所有权终态不得触发通道争抢。`begin_quiesce(scope)` 先拒绝新曲目读取、递增 generation、取消当前后台任务/start operation 并通过句柄停止只属于自己的 BGM，再断开 owner 信号；`dispose()` 重复执行同一终态清理也必须安全。它只从 `ProjectContentCatalogUtility` 查询固定的本地授权内容包，以独立 cosmetic RNG 洗牌，并把有界 OGG（兼容旧 WAV）字节读取交给 `GFBackgroundWorkUtility`；主线程只构造压缩流，不再展开大体积 PCM。目录刷新只在运行期重新生成播放队列，quiesce/dispose 后的迟到加载或 start 终态不得恢复播放。项目不得扫描任意系统目录、保存购买源路径、从 `is_bgm_playing()`/history key 反推自身所有权，或推进玩法 RNG。`set_parameter()`、`set_state()`、`set_switch()` 只委派给显式安装的 `GFAudioBackend`；当前生产 Composition Root 未安装该后端，基础 backend 返回 `false`，因此业务不得假定自适应 state/switch 已生效。
9. `GameAccessibilityUtility` 是减少动态、高对比反馈、震动、Shader 和 VFX 档位的唯一运行时投影；设置由 `GFSettingsUtility` 持久化，变更由 `GFSignalUtility` 管理。任何表现设置都不得进入 canonical gameplay state、回放 checkpoint 或排行资格。
10. `GameUiStyleUtility` 独占 `GameUiPalette`、静态 StyleBox、语义文本和焦点 Shader；`GameUiMotionUtility` 只拥有交互信号、可中断 Tween、retarget 与静态完成路径。减少动态时 UI 直接落到终态且不创建 Tween；`SceneRouterSystem` 仍执行遮罩的 cover/swap/reveal 生命周期，但使用零时长、无 Shader 的静态路径。UI 节点声明语义角色，不保存从旧色板生成的样式对象。
11. 反馈分级、降级顺序和性能验收目标见 [`features/themes/docs/feedback_performance_matrix.md`](../features/themes/docs/feedback_performance_matrix.md)。

### 素材评审

1. 运行时 manifest 只登记已批准素材；候选记录、同步策略、排除索引、评审目录 Adapter 和隔离源包不得被玩家运行时依赖。它们位于 `features/asset_library/tools/support/**` 的显式 tool source domain，评审 `.tres` 也随发布过滤器排除；维护门禁从 GF API index 自动拒绝 runtime source 对 `editor_api` 类的引用。`ProjectContentCatalogUtility` 统一注册玩家内容，`GFProjectReferenceScanner`、`GFAssetAttributionTools` 与 `GFAssetCatalog` 只在工具链提供引用、授权和用途证据。
2. 项目级治理、晋升与安全边界以 [`docs/asset_library.md`](./asset_library.md) 为权威；命令、快捷键和工具行为以 [`features/asset_library/docs/readme.md`](../features/asset_library/docs/readme.md) 为权威。架构文档不复制编码同步、许可证或清理流程。

### 运行时通知

1. game_session 的 `PlayerInputSystem`、`GameFlowSystem` 等生产者只向 `GFNotificationUtility` 写入通知记录，不定义项目私有消息载荷。
2. GF 通知队列统一负责去重、优先级、展示时长和生命周期；当前 vendored GF 的重复抑制只返回已有 ID，不产生聚合计数或更新信号，项目不得伪造该字段。场景内不再维护额外队列或 `Timer`。
3. game_session 的 `Hud` 通过 `GFSignalUtility` 订阅通知开始与结束信号，只负责当前主题下的 `FeedbackRail` 排版、优先级边框和可中断入退场。轨道 Container 只管理稳定槽位，进入位移与退出透明度只能作用于槽内视觉表面；旧通知的迟到结束事件以 record ID 拒绝。
4. 通知属于瞬时表现状态，不进入 `GameStatusModel`、撤销快照、书签或回放 schema。

### UI 路由与所有权

1. 跨 Feature 弹层只能通过 `GameUiRouterPort.push_owned_route_async()` 进入 GF `GFUIRouterUtility` 的稳定 route ID；navigation 的 `GameUiRouterUtility` 提供唯一 Adapter。调用方必须传入仍在场景树中的 owner，可选传入 `GFAsyncScope`，并 `await` Adapter 返回的唯一 `GFUIRouteResult`。Adapter 内部消费 `GFUIRouteOperation` 的 typed 终态；GF Router 负责面板提交前的 owner/scope OR-cancel、预加载与并发去重。业务代码不得直接调用 `GFUIUtility.pop_panel()`、`clear_all()`，也不得 fire-and-forget 路由操作。
2. 菜单控制器拥有自身路由的关闭职责。触发继续、重开或返回等业务事件时，先捕获当前 `GFArchitecture`，校验并关闭自身路由，再由捕获的架构派发事件。
3. game_session 的 `GameFlowSystem` 只处理继续、重新开始和返回主界面等业务结果，并把暂停状态变更委托给同 Feature 的 `GamePauseUtility`；它不读取或清空 UI 栈。
4. 路由创建或关闭失败时保持原业务状态并显式报错，不切换暂停状态，也不回退到直接面板操作。
5. `GFUIRoute.adjacent_route_ids` 只声明真实可达弹层，项目 Adapter 以 `max_depth=1`、`max_routes=4` 的预算提交 GF 预加载计划；棋盘编辑器使用 required 策略，其他玩家弹层使用 best-effort，预加载失败不得破坏当前可见栈。弹层 route 预加载与 navigation 内部 `SceneRouterSystem.prime_scene()` 的主场景预载是两个独立边界；其他 Feature 只依赖 `GameSceneRouterPort`，不得互相替代或建立第二套缓存。
6. GF 的 owner/scope 取消边界覆盖 `panel_submitted` 之前；项目 Adapter 额外保留 owner 的弱引用。若 owner 恰好在面板提交后、typed 终态返回前退出，只能回滚该结果实际创建且仍位于栈顶的精确实例，不能 pop 掉后来打开的面板、留下孤儿面板或继续执行业务状态切换。
7. 弹窗场景显式绑定 `modal_backdrop` 与 `modal_surface`。`GameUiMotionUtility` 按主题生成 `GFUIMotionRecipe`，每个表面独占一个随场景释放的 `GFUIMotionPlayer`。只有自然结束或显式完成的退场可以继续核对路由和提交关闭。取消、替换都清除待发事件。
8. 项目通用确认/提示弹层只接受 `GFModalConfig` 并只返回一次 `GFModalResult`。`GameUiRouterPort.show_modal_async()` 只支持会关闭弹层的终态动作，必须在开栈前拒绝 `close_on_pressed=false`；关闭开始即冻结交互，结果只能在原面板完成退场并退出场景树后发布。退场回调同时校验 route ID 与精确 panel 实例，不能按相同 route ID 误弹后来打开的新弹层。
9. 动态列表和模式卡片的纵向焦点顺序由 `GFControlFocusUtility` 写入；项目代码只保留跨列跳转等界面特有语义，不逐项重复计算首尾循环。
10. `saved_content_browser` 的 `BaseListMenu` 统一拥有书签/回放页面的列表物化、焦点恢复、响应式布局、预览和删除终态。回放长目录再由 `GFVirtualListBinder` 管理 `GFVirtualListModel`、overscan、行池、测量与 owner teardown；书签目录规模较小，继续使用普通 `GFRepeaterBinder`。子 Feature 只提交稳定业务 ID、顺序、行配置与激活回调，并经 `GameSessionLaunchPort` 发起会话，不让通用页面壳依赖 navigation 的具体类型或会话模型。
11. 素材评审、图鉴、成就、玩家模式汇总与本地排行榜使用 `GFTableDataView` 的事务式行投影、命名谓词和稳定 `GFTableSelectionModel`；项目仍按稳定业务 ID 维护 Card/ItemList keyed cache、业务文案与激活动作。试验台基础字段交给 `GFFormBinder`，recipe 多选和持久化事务仍归项目。刷新只更新变化字段、可见性与顺序，不得先全量释放再重建这些控件。

### 平台运行时

1. `GFPlatformRuntime` 是平台 Adapter 注册、初始化、能力契约路由、请求句柄、超时与生命周期序列的唯一所有者；业务 Feature 不得绕过 Runtime 直接调用 Adapter。
2. `GamePlatformUtility.ready()` 只准备并注册项目 Adapter、解析 `GFPlatformRuntime` / `GFSignalUtility` 并建立 owner-bound Runtime 信号；`begin_activation(scope)` 等待 `initialize_adapter()` 的 typed completion，只有成功取得上下文后才开放平台请求和宿主生命周期 Relay。`begin_quiesce(scope)` / `dispose()` 必须先停止准入并终结仍 pending 的底层初始化与外层 activation，再释放 Relay、断开 owner 信号和注销 Adapter，防止断连后留下永久 pending 的架构终态。业务请求仍由该 Utility 构造无平台实现细节的 bridge contract，但请求表、超时和 capability 集合只归 GF Runtime。
3. `GamePlatformAdapter` 继承 `GFPlatformAdapter`，负责冻结项目身份与能力契约；具体 Adapter 只实现支持的 SDK dispatch 和平台上下文刷新。
4. 当前唯一生产实现是 `LocalPlatformAdapter`：它投影 Godot 桌面、移动端和 Web 的本地存储、HTTP、音频、输入、显示、剪贴板写入与生命周期事实；仅在 Godot 运行时明确支持时声明 `platform.clipboard.write`，`DisplayServer` 调用不得越出该 Adapter。`display_server_name` 与 `headless` 作为上下文 metadata 发布，不伪装成 capability；例如 `SceneRouterSystem` 通过 `GamePlatformUtility.is_headless_runtime()` 决定是否等待 `frame_post_draw`。它不宣称微信登录、开放数据域、平台/线上排行榜、支付、分享或云存档。`progress` Feature 的本地排行榜不属于平台能力。Adapter 的项目所有权由 `.gf/project_contract.json` 的 `godot_local_platform_adapter` boundary 声明。
5. 只有具体平台 Adapter 可以使用 `OS.has_feature()`、`DisplayServer` 或供应商 SDK 探测玩家设备与平台能力；Gameplay、Board Editor、Navigation 和其他 Feature 必须通过 `GamePlatformUtility` 查询 `GFPlatformRuntimeContext`、metadata 与能力 ID，平台上下文变化时重新投影布局。Composition Root 的构建 feature 开关以及 `GFDisplaySettingsUtility` 所需的枚举类型不属于玩家平台能力探测。
6. 平台请求统一返回 `GFPlatformRequestHandle`。`platform.clipboard/write_text` 以严格 request/result schema、capability gating 和唯一 typed 终态完成；game_session 的 `Hud` 通过 owner-bound `GFSignalUtility` 消费 pending 结果，销毁后不得收到迟到完成。调用方不得另建项目私有异步请求协议。
7. `GFHttpClientUtility` 目前只服务 `platform_smoke` 的网络兼容性验证，因此 Composition Root 仅在该导出 feature 下注册它。正式 Steam、Android、Web 与微信构建不得为未实现的在线业务常驻 HTTP 模块；未来排行榜联网应由平台 Adapter 或独立后端 Feature 明确拥有请求和重试边界。
8. 微信正式 release 的根包同一轮请求 `engine` 与 `game_data` 两个普通本地分包：`game_data/` 独占项目 PCK，`engine/` 独占 WASM 与引擎入口。WASM 与 PCK 各自在同一路径内按 4 MiB 顺序读取，加载器允许最多两个不同资源并发并复用同一规范路径的在途 Promise；失败或超时会释放逻辑槽位，迟到原生回调失效。只有 engine 入口、幂等 starter、game_data 入口和 1-byte PCK 探针四项全部就绪，coordinator 才能启动一次 Godot；首个致命错误终止会话，迟到回调不得恢复会话。
9. 正式 release 预设使用精确 `resources` 文件集。项目工具从主场景、Installer、扩展选择、GF 注册表、内容包、动态结构路径和原始 include 构建依赖闭包，并继续展开 GDScript class 与 static preload 边；运行时 `res://` literal 只有精确的 script path、literal、kind、reason 与 expected count 规则才可豁免。依赖缺失、partial/truncated、未登记或动态 literal、规则缺失/重复/次数漂移、字体 remap 漂移、禁入 editor/test/tool 资源或 preset 漂移均失败关闭。正式候选报告 schema 5 的 `resource_closure` 绑定 policy/tool/closure SHA-256、依赖扫描终态和审计计数；build identity 5 再把这些证据与精确双分包 manifest、coordinator、实际包字节权重、DPR、超时、有界时间线、字体、GF/Godot 和输入快照绑定。不得仅凭 DevTools 导入或 refresh 视为运行成功。
10. 微信加载器保持 CSS 尺寸和输入映射不变，只限制 canvas backing store：目标长/短边为 1280×720，运行 DPR 不低于 1 且不高于设备 DPR，并在 resize 时重新计算。候选报告必须携带 `render_resolution` policy 与 loader/runtime 内容身份；该策略降低填充率，不构成目标真机帧时已经通过的证据。
11. 当前只产品化随小游戏代码上传的普通本地分包，还没有产品化 CDN 远程内容包。GF 的 `GFContentPackageManifest`、Catalog、ExportPlan、资源发现与挂载生命周期只拥有供应商无关的内容描述和终态；项目微信适配层拥有 `wx.loadSubpackage`、未来的 `wx.downloadFile`/文件系统缓存、合法域名、内容哈希或签名、重试、淘汰与离线降级。CDN 部署、域名与版本发布策略是产品/基础设施决策，不得塞进 `addons/gf`，也不得让 GF 直接依赖微信 SDK。
12. 微信 release 明确禁用 ICU。Boot/Composition Root 必须在 GF 架构创建与正式场景路由前调用唯一的平台启动 Utility，注册随包 en/zh Translation；Boot 不得自行通过 `ResourceLoader` 读取翻译文件，业务 Feature 与 UI 不得复制 locale 状态。该构建适配不扩张 `GamePlatformAdapter` 的微信 SDK capability。

### 时钟、随机与运行诊断

1. `GFTimeUtility` 拥有游戏 delta、缩放和逻辑暂停；game_session 的 `GamePauseUtility` 是唯一可写暂停 Adapter，负责把 GF 时间状态与 `SceneTree.paused` 原子同步。`LocalPlatformAdapter` 合并失焦和系统挂起，`GamePlatformUtility` 保存最新前后台状态供新进场的控制器读取。玩家菜单与平台分别持有暂停请求，两个来源都释放后才恢复，退出对局时清空。其他运行时 Module 不得直接写 `SceneTree.paused`。
2. game_session 的 `PlayerInputSystem` 显式忽略 GF 暂停和时间缩放，只为暂停期间继续消费“恢复”意图；检测到暂停后必须清空移动、撤销、重做、书签和提示输入，不能把缓冲延迟到恢复后执行。
3. Composition Root 创建单一 `GFClock` 并同时注入 `GFTimeUtility` 与 `GameClockUtility`；后者是业务代码读取 wall-clock、单调 tick 和日期格式的唯一 Adapter，测试使用 `GFManualClock` 控制同一时间源。
4. `GFSeedUtility` 拥有运行时随机流、全局种子和稳定派生算法；业务代码不得自行创建 `RandomNumberGenerator`，也不得调用 Godot 全局随机函数。生成规则只能消费以规则语义 ID 派生的 gameplay branch；粒子、音高、装饰闪烁等 cosmetic 随机不得消费 gameplay branch，也不得进入领域快照。
5. `GameDeterminismUtility` 是 canonical turn state 的唯一摘要入口：它按拓扑坐标排序方块、排除运行时 UUID，再把 board、gameplay RNG、规则集和完整状态交给 `GFDeterministicVariantSerializer` 的 canonical v2 二进制编码 与 SHA-256。规则浮点配置显式启用 GF IEEE-754 编码；项目不得保留 JSON/`GFStorageCodec` 摘要双路径。规则资源必须声明稳定 `ruleset_id` 与 `ruleset_version`，内容变化必须显式提升版本或指纹。
6. `ReplayData` 保存初始 seed/拓扑、规则集身份与指纹、会话资格元数据、有效命令，以及每个 settled turn 的 `ReplayCheckpoint`。回放在应用命令后立即比较 checkpoint；第一次不一致生成包含回合、命令及 expected/actual board/RNG/state 的 OOS 报告，并阻断继续步进和“从回放继续”。事件标记从 checkpoint 元数据确定性派生，前后标记定位仍通过有界命令历史重建并复核目标 checksum。
7. 固定 seed 测试语料必须覆盖全部正式模式和多种拓扑，验证重复执行、UUID/插入顺序变化与序列化往返不改变 canonical checksum。表现档位与无障碍设置的切换也不得改变同一 seed/命令序列的领域结果。
8. Composition Root 在全部构建中安装无 UI、严格有界的 `GFOperationDiagnosticsUtility`，最多保留 32 个完成操作、16 个活动操作、32 个 incident、64 个 sample stat 和每份 12 个业务 metadata 键；设置存取、账号目录变更、Profile 切换与场景路由都记录真实终态。运行时必需消费者（包括 `SceneRouterSystem`）必须在 `get_required_utilities()` 中声明该基线并用严格 `get_utility()` 解析，缺失时让初始化失败；只有真正可选的开发工具才可使用当前 Architecture 的 local lookup。开发构建只额外安装 Console、Overlay、Inspector 与支持报告界面；发布构建不得引入这些 UI 或扫描器。
9. 只有 Boot 组合根和 `features/asset_library/tools/` 下的离线素材工具可以直接访问 `Time`；该例外由 GF 合规测试的精确路径 allowlist 约束，不得扩散到运行时 Feature。
10. `GameDiagnosticsUtility` 只把架构依赖与验收矩阵保留为固定成本缓存；资源目录、业务状态和最多 256 个节点的场景资产元数据改由 owner-bound `GFDiagnosticSnapshotProvider` 在显式支持请求时惰性采集，普通 Overlay 刷新不得扫描场景树。开发构建再组合 Console、Debug Overlay、Runtime Inspector 与 Screenshot；发布构建不安装这些调试界面。
11. game_session 的 `GamePerformanceTraceUtility` 通过 `GFSessionTraceRecipe` 记录最近一局移动的输入收据、GF 映射、命令终态、表现入队、可见状态提交、匹配的 `RenderingServer.frame_post_draw` 与队列终态，并以共享 `GFClock` 计算阶段耗时。触控在项目识别有效方向且进入 GF virtual pulse 前冻结收据；键盘/手柄在项目收到 GF `action_started` 时冻结收据。只有从真实收据到已绘制帧的样本可进入 `input_to_primary_feedback` 验收序列，Action execute 或音频启动只作为阶段诊断。轨迹以 96 条/96 KiB/单条 2 KiB 和 privacy redaction 形成硬预算；设置默认关闭，关闭时立即停止并清空内存事件，不得包含棋盘、账号、路径、设备身份或写入 canonical gameplay state。

### 持久化

- `persistence` 通过 `GFSaveProfileUtility` 管理当前账号的主 Profile，并由 `ChunkProfileUtility` 使用同一公开 API 临时注册、保存、读取和注销严格派生的 chunk Profiles。`app` 只在 GF 初始化前组合 Utility 与 provider 顺序，不执行编码、路径派生或事务状态机。
- 各业务 Feature 继续拥有业务 Provider、字段 schema、流式 codec 与增量物化器；`GameSaveGraphUtility` 允许为同一 Section 单独登记主 Profile Provider。当前 `bookmarks` 与 `replays` 是前两个生产 tracer：`BookmarkManifestSaveSectionProvider` 和 `ReplayManifestSaveSectionProvider` 让主 Profile 只保存 Manifest，具体记录格式、严格校验和运行时替换仍分别留在对应 Feature。
- `ChunkProfileUtility`、`ManifestBackedSaveSectionProvider` 与 `GameSaveGraphUtility` 共同形成一个明确 Seam：Provider 分步编码并移交 opaque `ChunkSaveLease`，Utility 把完整候选顺序写入 inactive A/B bank，SaveGraph 将主 Profile 保存作为唯一可见提交点。stage/main 任一 `outcome_unknown` 都保留精确 Profile、generation 和 scope 所有权，未对账前拒绝同 Section 的下一次 staging。主保存精确提交会先推进进程内 scope bank/epoch 基线，再释放 owner 并重定向 WAITING/READY Lease；该小型基线保留到 Utility dispose，使栅栏解除后才创建的 Lease 也不会覆盖真实可见 bank。SaveGraph 将栅栏期间的 dirty generation 显式停放，精确结算后仅重臂一次；flush 与 quiesce 必须等待该意图生成并收敛，不能把 busy 拒绝当成最终屏障。
- 加载先在 Provider callback 外读取并校验 Manifest 指向的全部 chunk Profiles，再由 Feature codec 构造绑定主 Profile authority 与完整 Manifest 内容的单次 claim `ChunkMaterializationLease`；第二次主文档读取发生漂移时，错配 claim 必须失败且不能消费 Lease。需要处理大记录流的 Provider 通过有界异步 materialization hook 分帧推进，并把已验证的 opaque prepared root 移交主 Profile apply；事务回滚根只存在于同一 load context 的一次性 Lease 中，GF rollback section 保持为小型 sentinel，不重新序列化合法大型业务树。直接同步 `request_load_profile()` 不承担该异步 preflight，也不能接受调用方伪造 context；生产入口是 bootstrap/账号 activate。
- 主 Profile 删除与开发期重置使用同一复合 cleanup saga：只有主 logical family 已确定删除成功或不存在后，才按稳定 Provider 顺序清理全部派生 chunk family；主删除、任一派生清理、typed BUSY 重试或 caller timeout 尚未收敛时都继续持有 canonical path，禁止账号层提前复用身份。
- `GFStorageUtility` 是 codec、checksum 和原子文件事务边界；业务 System 不直接写玩家 section，设置继续使用独立 `GFSettingsUtility` 文件。
- 高频 Section 变更只向 `GameSaveGraphUtility` 排队 dirty generation：桌面默认使用 0.16 秒静默窗口，正式微信使用 2.5 秒 idle debounce，并以 12 秒 max staleness 保证连续操作仍周期提交；切后台、quiesce 和显式 flush 均绕过静默窗口并覆盖调用时最新 generation。该项目策略只配置 GF Profile 管线，不复制 GF 的串行化、重试、事务或 flush barrier。
- 账号目录变更和异步 Profile 切换都通过 `GFAsyncKeyedGate.try_request_lease()` 取得单 key、单并发租约；busy 不排队，所有成功、失败、取消和 dispose 路径必须释放租约，不再维护平行布尔锁或手工 callback 保活字典。
- Composition Root 把 `GFStorageSettingsStoreUtility` 注册为精确 `GFSettingsStoreUtility` alias；Store 只负责把 Settings 端口映射到已 ready 的 Storage。`GFSettingsUtility` 自身拥有 activation 自动加载、mutation admission、冻结保存记录、多目标 debounce/batch quiesce drain 与 dispose，`GameSettingsUtility` 只叠加损坏恢复授权、未来版本写入阻断和运行诊断，不读取框架私有队列或复制生命周期门禁。payload/envelope 损坏可经同一 Store 覆写为默认值；GF 已提供由同一 Utility 的原始 CORRUPT 读取签发、绑定 Storage root 与 logical identity 的一次性 family-reset 授权，但项目尚未接入，因此 catalog、owner 或事务身份等私有 family 结构损坏仍失败关闭：激活前检测到时由 Storage 阻止架构进入 READY，已激活后的显式重载则可使用内存默认值，但必须把持久化标记为不健康、保留证据、阻断后续写入。后续恢复切片只能消费该 source-bound 授权和类型化 reset 终态，项目不得直接修改私有成员。音量滑杆拖动期间由 `GFDisplaySettingsUtility` 以 `persist_changes=false` 更新内存真值并即时试听，拖动结束只在该 Utility 允许持久化时排队一次保存，不能让每个采样点进入存储热路径。
- Profile operation、chunk 预算、Manifest schema、outcome-unknown、账号切换、UUID、恢复和开发期 schema 14 重置策略统一以 [`docs/save_model.md`](./save_model.md) 为权威，本架构文档不复制字段细节。

## GF 扩展

当前启用扩展只以 `project.godot` 的 `gf/extensions/enabled` 为真相来源，包安装要求、API 使用权限和能力采用状态只以 `.gf/project_contract.json` 为真相来源；schema 6 的 `package_presence` 与 `package_usage` 分别约束安装和使用，本架构文档不复制清单。

Installer 不得重复绑定已启用扩展拥有的模块。启用扩展但不使用其核心能力时，应明确采用或关闭，不能用自动注册数量虚增 GF 利用率。

项目 Module 对 Installer 和扩展声明的依赖采用严格契约：依赖缺失时停止初始化并报告配置错误，不允许退回直接实例化、直接执行 Action、手动跨生命周期连接信号或绕过 GFSceneUtility 切换场景。

## GF 框架变更治理

- `addons/gf/**` 是由 `.gf/vendor.lock.json` 锁定的上游快照，项目开发中视为只读；不得在项目功能提交中直接修补、格式化或重构 GF 源码。
- 发现 GF 缺陷或通用能力缺口时，必须先在 `C76GN/gf-framework` 创建可复现的 GitHub issue，明确影响版本、最小复现、期望契约和验证标准。
- GF 实现只能在独立 `gf-pr` 工作区的非 `main` 分支完成，并通过 GF 自身测试与维护门禁；`gf-pr` 只是隔离工作区名称，不代表授权创建 GitHub PR。对应 GitHub issue 是协作与验收的唯一记录，不得把 issue 转成 PR，也禁止直接向 GF `main` 提交或推送框架改动。
- 项目调用侧迁移不得伪装成 GF 源码实现，也不得在 vendor 中携带临时补丁。游戏项目统一在 `main` 维护，可采用正式发布或 GF 官方 `develop` 上游门禁通过的精确开发 commit，渠道由 vendor lock 声明；验证失败时不得宣称可发布，应完成项目误用排查、必要适配与二分。
- 同步 GF 时必须更新 `.gf/vendor.lock.json` 的渠道、官方仓库、ref、commit、Git tree、上游 CI 和内容哈希，运行 vendor 完整性、GUT、LSP、Feature-Cohesive 和退出泄漏验证，并记录对应发布或开发身份。
- 用户自有 `gf` 工作区只对本项目自动化与协作者开放只读分析；不得代替所有者整理、覆盖、提交或推送其中改动，但不限制用户本人继续维护。需要开发框架修复时只使用独立 `gf-pr` 工作区。

## 验证门禁

- 项目目录库存、Feature-Cohesive 拓扑、profile 规则及运行时文本资源的 `ext_resource` 路径/UID 一致性只由 `tools/validate_project_layout.ps1` / `tools/validate_project_layout.gd` 执行；合并后的 `GFProjectLayoutAnalyzer` 与 `ProjectResourceReferenceValidator` 报告必须完成完整输入与完整求值，且 error 与 warning 同时为零。
- `test_gf_project_conformance.gd` 必须保证 GF 弃用 API、全局架构旁路和早期生命周期依赖访问均为零。
- `test_gdscript_layout_validation.gd` 独占中文 section、源码排列、项目命名、显式类型声明及项目专属强类型调用政策；它不重复目录 profile 或 LSP 诊断。
- Godot LSP 独占语法、名称解析、类型兼容性和引擎诊断，必须零 error、零 warning。
- 关键 Feature 变更先运行定向 GUT，再运行完整安全 GUT。
- 任何旧根目录引用、重复 Feature 前缀或不存在的 `res://` 路径都属于提交阻断问题。

具体命令见 `docs/validation.md`。
