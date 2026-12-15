# 玩家棋盘编辑器

`board_editor` Feature 拥有玩家自定义棋盘的草稿编辑、模板目录和持久化契约。它依赖 gameplay 提供的 `BoardTopology` 与 `BoardTopologyTemplate`，但不拥有对局状态、移动规则或模式配置。

## 领域契约

- `BoardTopologyDraftModel` 保留模板画布坐标，允许编辑过程中出现空草稿、越过最小包围盒限制或多个断开区域。
- 整盘提交和保存统一调用 `BoardTopology.create_custom()` 规范化坐标，再由当前 `BoardTopologyTemplate.accepts_topology()` 严格校验。
- 多个连通分量是明确的移动空间语义，不代表阵营，也不是错误；编辑器显示区域数量，实际移动仍由 gameplay 的连续 lane 决定。
- 一次普通笔画、图案放置、预设替换、清空、模板载入或位置规范化都生成一条 `BoardDraftEditCommand`。
- 编辑器使用自己的局部 `GFCommandHistoryUtility`，不得污染正在进行的对局撤销栈。

## 图案笔刷

从“图案笔刷”菜单选择“框选已有格子”，用鼠标左键或单指拖出选区。笔刷只复制选区中的活跃格，去掉外围空白并保留内部空洞。可以顺时针旋转，首次点按定位到左上角，再次点按同一格或选择“确认放置”提交整组。重叠和越界时预览标出叉号，不能部分写入。撤销或重做一次处理整组。切换到普通工具会关闭预览，当前图案可以从菜单再次启用。

在模板库填写名称并点“存图案”，可将当前笔刷另存为模板。它和整盘共用当前存档的模板容量、命名与异步保存流程。选中模板后点“作笔刷”可将其放到现有草稿上。小于当前棋盘最小尺寸的图案可以当笔刷用，载入整盘时仍需通过当前模板的限制。

## UI 与路由

- `navigation` 只在 `ui_route_registry.tres` 登记稳定路由 `board_editor`，不实现编辑算法。
- 模式选择页通过项目 Router Adapter 的 `push_owned_route_async()` 以 required 预加载策略打开编辑器，消费类型化终态，并在入栈前注入当前模板和拓扑。
- 编辑器提供画笔、橡皮擦、矩形与十字预设、清空、左上规范化、撤销、重做、模板保存、载入、删除和当前形状预览。
- 使用画笔或橡皮时右键始终擦除，左键遵循当前工具。断开区域只提示，不阻止保存与使用。
- `BoardEditorCanvas` 使用固定单格世界尺寸，画布随模板范围扩展；快速拖动通过 `GFGridCoordinateMath2D.get_line()` 补齐连续采样，不再维护第二份 Bresenham 实现，也不把大棋盘压缩到固定 Control 中。
- `GFSpatialCanvas2D` 内部独占 `GFPointerGestureUtility`，并持有画布内容根、视图状态、缩放、平移与世界/画布坐标换算；`BoardEditorViewportController` 将通用画布事件交给 GF，只仲裁项目绘制语义，不创建第二套手势状态机。桌面左/右键和移动端单指绘制，中键、滚轮、系统手势与双指控制视口；第二根手指出现时取消未提交的单指笔画，避免误写草稿。
- `BoardEditorResponsiveLayoutController` 提供桌面三栏、紧凑横屏和竖屏断点。紧凑布局使用“编辑 / 模板库”分区，竖屏工具位于画布上方，外边距叠加设备物理安全区。
- 返回的拓扑仍由模式选择页复核，不能通过 UI 回调绕过模式模板。

## 持久化

- `CustomBoardCatalogSaveData` 拥有 `custom_boards` GFSaveProfile section，当前 schema 为 `1`。
- `CustomBoardData` 使用 UUID v7 稳定身份，显示名限制 64 字符，保存创建和更新时间，并内嵌严格 `BoardTopology`。
- 玩家模板的 `topology_id` 必须为 `board.player.<uuid>`；统计键仍附加内容指纹，因此同一模板修改形状后不会错误复用旧成绩。
- `CustomBoardSystem` 只通过 `GameSaveGraphUtility.request_replace_section_data()` 发起类型化异步事务；UI 等待 `GameSaveSectionOperation` 的唯一终态，并在 `outcome_unknown` 时保持禁用，直到按事务 ID 收到晚到对账结果。系统不创建旁路文件，也不在玩家交互中轮询磁盘。
- 当前统一 Profile 版本只以 `GameSaveGraphUtility.PROFILE_SCHEMA_VERSION` 为真源。同源旧 Profile 只允许先完整备份，再按当前全部 provider 的默认值重建；运行时不保留旧 Profile 双读分支，确需转换业务字段时应使用独立离线工具。

## 后续演进

当前内置模式模板最大为 8x8，但编辑画布尺寸、命中测试和拖动补线不再依赖该上限。未来提高模板上限时，应先为网格与活跃格绘制增加可见窗口裁剪，再扩展玩家可选尺寸；不得重新引入“把完整大棋盘缩进固定 Control”的实现。
