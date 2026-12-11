# Updates 最终独立复核与最小修复（协助4，W115 / W118）

复核日期：2026-12-11。仓库：Aidoku。未提交、未推送。

## 覆盖与修改边界

W118 逐文件完整读取以下四文件到 EOF；实时通知补修后重新完整读取 view 和测试。最初四文件共 772 行，主审追加rollback后的当前快照共 860 行（生产 582、测试 278）。

| 文件 | 当前行数 | 本轮操作 |
| --- | ---: | --- |
| [CoreDataManager+MangaUpdates.swift](Aidoku/Core/Database/CoreDataManager+MangaUpdates.swift) | 184 | 全文复核；主审追加已查看保存失败rollback |
| [MangaUpdatesView.swift](Aidoku/Features/Updates/MangaUpdatesView.swift) | 335 | 修复后台读取重载、刷新等待代次、已查看快照交错及实时通知范围 |
| [MangaUpdateItemView.swift](Aidoku/Features/Updates/MangaUpdateItemView.swift) | 63 | 全文复核，无本轮修改 |
| [UpdatesRegressionTests.swift](AidokuTests/UpdatesRegressionTests.swift) | 278 | 修复测试夹具和实时入口；主审追加真实save失败回归，共10项 |

依赖接口另读：[NSPersistentContainer async wrapper](Aidoku/Extensions/CoreData/NSPersistentContainer.swift)、[CoreDataManager](Aidoku/Core/Database/CoreDataManager.swift#L11)、[MangaUpdateObject 与载荷](Aidoku/Core/Database/Objects/MangaUpdateObject.swift)、[ChapterIdentifier](Aidoku/Core/Library/Models/ChapterIdentifier.swift)、[MangaObject 快照转换](Aidoku/Core/Database/Objects/MangaObject.swift#L136)、[getManga](Aidoku/Core/Database/CoreDataManager+Manga.swift#L33)、[当前模型](Aidoku/Core/Database/Aidoku.xcdatamodeld/0.9.xcdatamodel/contents#L102)。实时补修另完整读取了 [MangaUpdateManager](Aidoku/Core/Library/Services/MangaUpdateManager.swift)（27 行）。依赖不计入上述四文件统计。

已保存原始 W118 及本次实时补修的文件基线。item view 与 W118 开始时字节一致；数据库helper的主审追加补丁见F5。本次补修只改实时接收入口、增加共用 reducer、增加两项测试及更新本报告；没有改动已有七项测试和其他生产逻辑。

## 确认并修复的问题

### F1：后台读取依赖 SDK throwing overload，并捕获 View 的 limit

原读取使用 `try await container.performBackgroundTask` 及可抛错闭包；项目 wrapper 只接受非 throwing 的 `@Sendable` 闭包，因而依赖具体 Apple SDK 重载。直接读取实例 limit 还捕获 MainActor View。

现 [fetchPage](Aidoku/Features/Updates/MangaUpdatesView.swift#L200) 为 `nonisolated static`，闭包内部 do/catch，返回显式 [Sendable PageLoadResult](Aidoku/Features/Updates/MangaUpdatesView.swift#L31)。错误转为 String，不捕获 View/self，不传 NSManagedObject 或可变 Chapter。此结论不等价于跨 SDK 编译验证。

### F2：等待删除的旧刷新可能清掉新删除的门控

[reloadAfterDeletion](Aidoku/Features/Updates/MangaUpdatesView.swift#L154) 等待前记录 generation，等待后核对取消和 generation。async helper 返回处再次内联核对，随后到 reload 没有新的 await，防止旧等待者清空新删除的句柄与门控。专测覆盖代次变化、当前代次和取消；不是 SwiftUI 全流程测试。

### F3：已查看通知与旧快照交错，且实时通知仍按整部漫画误标

最初 W118 仅对在途页面增加精确 ChapterIdentifier overlay，遗漏了原实时 handler 的整漫画置 true 循环。此前报告称实时和页面均不会误标新章节，证据不足；本次已更正并实际修复实时入口。

数据库来源明确：[setMangaUpdatesViewed](Aidoku/Core/Database/CoreDataManager+MangaUpdates.swift#L165) 查询当时该漫画的 unviewed 行，设置 viewed 并保存，保存成功才返回这些行；[viewAllUpdates](Aidoku/Core/Library/Services/MangaUpdateManager.swift#L16) 将返回行转为不可变 MangaUpdateItem 后发通知。它表示该次保存的具体章节，不包含保存后新建章节。

现在 [onReceive](Aidoku/Features/Updates/MangaUpdatesView.swift#L99) 在主队列调用 [applyViewedNotification](Aidoku/Features/Updates/MangaUpdatesView.swift#L173)：仅将载荷中 viewed=true 的完整章节身份加入集合，逐组复用 [applyingViewedNotifications](Aidoku/Features/Updates/MangaUpdatesView.swift#L190)。分页提交也使用同一 overlay。完整身份包括 source/manga/chapter，既有 true 不回退；false 载荷不会把新章标 true，旧通知不会覆盖同漫画的新章或其他来源、漫画。

新增两项专测：直接调用 onReceive 实际调用的 reducer，覆盖多个分组、false 载荷、完整身份、已有 true、重复/空通知，以及同一集合叠加旧页面；另验证数据库保存产生的通知载荷不会包含保存后插入的新章，其他来源的记录仍未查看。原七项测试保留，总计九项。这些测试尚未原生运行，也未覆盖 Combine 调度或 SwiftUI 订阅生命周期。

### F4：nil 日期测试被当前模型校验挡住

当前模型要求 date/sourceId/mangaId 非空。普通删除测试改用合法日期，仅 legacy 测试夹具在添加 store 前放宽四个排序字段；生产模型未改。81 种含 nil/空串/普通值组合，以页大小 1/7/25 与完整四键排序比较。

### F5：已查看保存失败必须恢复内存状态（主审追加）

setMangaUpdatesViewed原catch仅返回空载荷，未清理context中viewed=true的待保存改动。现先context.rollback()再记录错误并返回空数组，防止后续保存意外提交失败的已查看状态。新增第十项回归先保存合法行，再将当前模型必填date设nil触发实际验证失败，调用生产helper并检查空载荷、hasChanges=false、date恢复、viewed=false及仍可读取未查看行。测试未原生运行；不声称故障流程已运行通过。

## 游标与并发复核

[followingPredicate](Aidoku/Core/Database/CoreDataManager+MangaUpdates.swift#L24) 与 [排序](Aidoku/Core/Database/CoreDataManager+MangaUpdates.swift#L82) 一致：date 降序且 nil 末；字符串升序且 nil 首；各后继分支带前面键的相等前缀，空串与 nil 独立。未发现确定问题，未修改。

保留主 Bot 已有保护：结果提交前检查取消与 generation；删除先持久化，失败 rollback 并保留列表；回页先等待未完成删除；游标按实际读取行推进并跨过整页孤儿；按完整章节身份去重。通知在主队列接收，后台读取返回 Sendable 快照。

## 验证及限制

本环境为 iOS 内置模拟 shell，无 Swift/Xcode，未执行 Swift 编译、Swift Testing、Apple Core Data 或 UI 自动化。

- 初次 W118 Node 静态检查通过；Node 内置 SQLite 等价查询检查覆盖 81 个游标的全部后继及页大小 1/7/25，无遗漏或重复。此为等价 SQL，不能替代 Apple NSPredicate/Core Data 执行。
- 实时补修 Node 静态检查 `errors=[]`：onReceive 确实调用被测试的 reducer；没有整漫画匹配分支；reducer 过滤 true 并复用页面 overlay；当时测试数为九、原七项测试未变，生产补修限于实时接收入口与新 reducer。随后主审 F5 追加数据库 rollback 和第十项专测；item view 保持不变。修改文件无尾随空白。
- 十项 Swift 专测尚未编译运行。现有 store 为 in-memory；真实 SQLite Core Data nil 行为、跨 SDK 并发注解、完整 SwiftUI 生命周期仍待 Mac/Xcode 验证。
- 既有删除rollback测试未注入save/fetch失败；新增F5通过必填date=nil触发真实CoreData save验证失败，但仍未原生运行，不认证完整UI错误流程。
- 游标不是数据库快照：边界前的新更新需刷新；外部修改排序键可能跨边界。跨午夜 day 分组需要刷新。

当前最终快照 SHA-256：

| 文件 | SHA-256 |
| --- | --- |
| [数据库 helper](Aidoku/Core/Database/CoreDataManager+MangaUpdates.swift) | `1ac28b95a0a99a3ede46184399ed32e5547f1b1b907764db03063f44cd53adad` |
| [Updates view](Aidoku/Features/Updates/MangaUpdatesView.swift) | `41282ea1b3ad07731688634ab1c19155be47cfd552ce8bdc215b754df170b7a1` |
| [Item view](Aidoku/Features/Updates/MangaUpdateItemView.swift) | `11891f3aa71cf7a4e51e58c41efc16674d8e64b117646a674b57ea25289d84bc` |
| [专测](AidokuTests/UpdatesRegressionTests.swift) | `6e9be9e727625e49dbbccb48e0a2495d5f56cac60b7a6dc8afa7673f63c58ac0` |
