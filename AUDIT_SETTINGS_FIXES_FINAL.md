# Settings / Downloads 修复最终记录

日期：2026-12-11

## 范围

核对并保留当前工作树中以下 Settings / Categories / Downloads 实现与独立回归测试：

- `Aidoku/Features/Settings/Downloads/DownloadsView+ViewModel.swift`
- `Aidoku/Features/Settings/Downloads/DownloadedMangaView+ViewModel.swift`
- `Aidoku/Features/Settings/Categories/CategoriesView.swift`
- `Aidoku/Features/Settings/Categories/FilterGroupsView.swift`
- `Aidoku/Features/Settings/Categories/FilterGroupCreateView.swift`
- `Aidoku/Features/Settings/SettingsView.swift`
- `AidokuTests/SettingsDownloadRegressionTests.swift`

未修改翻译或 TrackingView；未改下载核心、Manga 主视图或其他 Bot 的文件；未提交、未推送。

## 修复结论

### S1 — 过滤组改名与锁定名称同步

`FilterGroupCreateView` 的编辑提交先完成 Core Data 保存，成功后才把 `lockedCategories` 中旧名称迁移为新名称；对象缺失、编码或保存失败均不迁移并向调用方报告失败。锁迁移可通过 `saveGroupEdit` 单独验证。`FilterGroupsView.renameGroup` 当前没有调用点；不把未使用的辅助方法视为活跃编辑入口。

### S2 — 下载章节排序关系稳定

`DownloadedMangaView.ViewModel` 使用统一、确定性的词典序 key：章节号、卷号、标题数字、规范化标题、原始标题、章节 ID。缺失/非有限数字映射为无穷值；降序由升序结果反转。标题提取的三个正则表达式改为静态预编译，模式和匹配次序保持不变。

### S3 — 历史通知主线程更新

`.historyAdded`、`.historyRemoved`、`.historySet` 的 UI 状态更改被投递到 `@MainActor`，通知 payload 在投递前解码；闭包弱引用 ViewModel。章节通知按当前 manga identity 过滤，避免无关漫画事件覆盖当前状态。

### S6 — 清理失败安全停止

`SettingsView.commitClearTransaction` 统一要求清理成功后才保存；清理返回失败或保存抛错均回滚并返回失败。普通历史清理、排除书架历史、跟踪漫画清理和整库重置都使用此门控；失败时不发成功通知并向用户提示。

排除书架历史时，书架 fetch 改用 throwing fetch；fetch 失败会回滚并中止，不会将查询失败误当作空书架后清除全部历史。整库重置先成功清理并保存 Core Data，才继续清设置、网络缓存和 Source 数据。

### S7 — 分类/过滤组整批隔离事务

主审追加 [分类事务专项](<AUDIT_CATEGORY_TRANSACTIONS_FINAL.md>)：两个页面整批移动/删除通过独立后台context提交；按同类唯一对象身份处理稀疏sort，完整快照和来源/目标验证失败即停止。一次保存成功后才更新页面、锁设置与通知，失败仅回滚本次独立context。另加7项数据库专测源码，未原生执行。

### S8 — 过滤组编辑保存成功后才关闭

Done 防止重复提交并等待 `commit()` 的 Bool 结果；保存失败显示错误、保留编辑内容且不执行 Done 的 dismiss；成功后才关闭。编码、目标缺失、创建或编辑保存错误都返回失败。

### S10 — 防止下载/历史旧快照覆盖新状态

两个下载 ViewModel 使用 `SettingsSnapshotRevision` 记录请求令牌；初始查询在所有异步读取后验证取消状态、令牌和适用的 manga identity。通知排队等待防抖时即推进令牌；删除动作也使旧查询失效。后台刷新串行处理并在有 pending 通知时补扫，过期结果不提交；章节和历史使用独立令牌。

章节历史通知会先更新匹配漫画的局部状态并废弃旧历史查询；若确有在途完整历史查询被废弃，则安排防抖完整重载，防止首次查询只留下通知局部数据、遗漏其他章节基线。无在途查询时不额外触发数据库读取。

## 测试与静态验证

`SettingsDownloadRegressionTests.swift` 当前定义 **10 个 XCTest 方法**：主审另加等大小章节重试/元数据快照和漫画标题/封面变化两项；下面保留本报告初始8项清单，新增两项见 [下载快照专项](<AUDIT_DOWNLOAD_SNAPSHOTS_FINAL.md>)。

1. `testSnapshotRevisionRejectsOlderLoadsAndKeepsDomainsIndependent`
2. `testSettingsClearTransactionStopsAndRollsBackOnFailure`
3. `testFilterGroupEditorDismissesOnlyAfterSuccessfulCommit`
4. `testFilterGroupLockMovesOnlyAfterSuccessfulSave`
5. `testMixedMetadataHasOneDeterministicOrderInBothDirections`
6. `testSortKeyIsStrictWeakOrderWithMissingNonfiniteAndEqualMetadata`
7. `testBackgroundHistoryNotificationsPublishOnMainAndFilterMangaIdentity`
8. `testQueuedHistoryWorkDoesNotRetainModel`

历史W119运行的Node静态契约检查确认当时目标文件无行尾空白、revision gate/清理事务关键路径存在，并统计到原8个测试定义；主审追加后的当前盘点为10项。没有运行Swift/Xcode构建或XCTest；不能据此声称可编译或原生测试通过。静态闭包门控测试没有注入CoreData save/fetch故障，也没有用可控actor gate驱动真实ViewModel异步请求乱序。

## 静态未验证风险与边界

- 分类重排/批量删除已由主审替换为独立context整批事务，旧共享context rollback和全sort索引边界已修；具体新边界、故障测试和限制见分类事务专项。
- 原生SwiftUI通知刷新、后台保存自动合并和CloudKit并发修改尚未验证。
- FilterGroup 编辑页的显式 Close 按钮和交互式关闭没有在保存期间禁用；S8 保证的是 Done 操作不因保存失败关闭。
- 重置跨越 Core Data、UserDefaults、网络缓存和 Source 存储，只有 Core Data 清理/保存作为单个事务；后续存储清理不是跨存储原子操作，相关清理 API 也不提供可统一回滚的事务结果。
- 正则以固定、当前有效模式使用 `try!` 静态初始化；模式若日后被改坏会在初始化时触发运行时错误。
- 历史通知局部更新和防抖补读的时序只做静态检查与现有通知测试覆盖，仍待真实设备/原生测试验证。
