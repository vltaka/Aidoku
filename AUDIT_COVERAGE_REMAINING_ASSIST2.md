# Core 剩余范围审查覆盖与修复报告（协助2）

- 仓库：`/home/dsh/.dsh/bot/workspace/Aidoku`
- 范围：`Aidoku/Core/Library/**/*.swift`、`Core/Backup/**/*.swift`、`Core/Downloads/**/*.swift`、`Core/Logging/**/*.swift`、`Core/Upscaling/**/*.swift`
- 实际覆盖：**55 个 Swift 文件，当前合计 9,025 行**（Library 25、Backup 14、Downloads 7、Logging 5、Upscaling 4）。55 个文件均在本任务中逐文件读取到 EOF；修改后的 `MangaManager.swift`、`DownloadManager.swift` 及新增回归测试做了增量复读。
- 工作树原先已有大量未提交修改。本报告只把本轮有意增量修改归因于协助2，不把预存修改冒充为本轮修复；未提交、未推送。
- Swift/Xcode 不在当前 iOS 模拟 shell 中，未声称原生编译或测试通过。

## 审查后增量更新（主审阅者；未原生验证）

以下变更发生在上方 W66 覆盖快照之后；原逐文件行数是 W66 当时的快照，不能作为当前行数。

- **D1 选择性备份修复**：未选择的分区改写为 `nil`；新备份增加 `includedSections` 字符串集合，以区别“选择但为空”和“未选择”。`Backup.load` 按新清单归一化；没有清单的旧备份空数组保守变成 `nil`，以避免恢复误清。兼容代价是旧格式里有意选择的空分区无法表达清空。新增 `BackupValidationTests` 覆盖 JSON 与 binary plist 的旧空数组、新显式空和遗漏分区归一化；未验证真实 Core Data restore 闭环。
- **D2 迁移失败保护**：没有调用方章节快照时，详情请求必须成功且返回非 nil 的 `chapters` 字段才允许迁移；显式空数组仍被视为有效结果。取消在迁移入口与子任务创建处检查。未新增网络失败入口端到端测试；`migrate` 仍不返回失败条目汇总，且已开始的同步 Core Data 事务无法由取消打断。
- **D3 开始阅读回退扫描**：只在未完成且锁定章节上查询下载状态；未锁定或已完成的候选不再触发下载状态查询。静态上减少同步状态查询调用，未测设备耗时、磁盘 I/O 或发热。

## 本轮确认修复与回归

### 1. Library/Services/MangaManager.swift

本轮在预存修改上继续增量修复：

- `addToLibrary`、单个/批量 `removeFromLibrary`：持久化失败时 rollback；只有 `context.save()` 成功后才发库、追踪和删除通知，批量删除的 loading indicator 也在所有路径收尾。
- 刷新元数据结果使用 `MangaIdentifier`，不再用 `hashValue` 或仅 manga key 作为跨源映射键。
- 刷新返回空章节时不清掉既有章节；在需要更新元数据时保存 `lastUpdated`，保存失败 rollback 并记录错误。
- 新章语言和 scanlator 过滤改为显式联合条件，避免三元表达式与 `&&` 优先级造成的过滤绕过。
- 刷新事务保存失败不再 `try?` 静默吞错；只有保存成功才把元数据放入后续内存模型更新，并且不生成新章通知摘要。
- `resetCover` 去掉含 `await` 的 defer；网络请求失败、取消或未取得有效对象时不改数据库、不删除旧封面。旧 Aidoku 本地封面只在 `setCover` 成功返回旧 URL 后删除。
- 迁移的 `fetchNewDetails`、TaskGroup 和结果字典均改用完整 `MangaIdentifier`，跨源同 key 不会串目标。
- 迁移目标比较改为完整 identifier；copy/merge 的数据库对象、章节、分类、历史、追踪在一个事务内保存，失败 rollback。
- copy 到“已有 Manga 但尚未入库”的目标时，先更新已有对象，再建立唯一 library 关系，不再把“已有 Manga 对象”误判成“已入库”。
- 非 copy 迁移到已有但未入库的目标时，把旧 `LibraryManga` 关系转接到目标，避免迁移后丢失入库状态。
- 阅读模式设置在数据库事务成功后迁移；完整 identifier 相同的迁移不会先写后删除同一个设置键。
- 迁移历史读取在删除旧 Manga/Chapter 关系前完成，并只用 `completed == true` 的历史计算最高章节/卷，未完成的高卷不会把目标卷错误标成已读。
- 抽出同步 `static migrateData(...) throws -> Bool`，让回归测试可使用独立 in-memory Core Data 容器；wrapper 成功后才绑定 copy tracker、发新增库通知。

### 2. Downloads/DownloadManager.swift

- 压缩导出使用每次唯一的临时目录，避免不同漫画/章节导出时共享同名 cbz 互相覆盖。
- 章节列表扫描保留带点的目录名作为 chapter ID；只有 cbz 档案去扩展名，修复 `12.5` 被截成 `12`。
- 统一大小写不敏感的 CBZ 识别；新增 `archiveURL(for:)`，读取、状态、删除、导出和计数均能找到 `.CBZ` 等非小写扩展名。
- `.tmp_` 失败目录必须同时满足目录、前缀和 `.failed` marker，普通目录里的 marker 不会被伪造为失败下载，也不会把无 marker 的临时目录展示出来。
- ComicInfo 只从非目录 CBZ 档案读取；目录名本身带 `.cbz` 时不会被误当作档案。
- 下载页描述文件遇到非法页索引时 `continue`，不会因一个损坏描述阻断后续正常描述的加载。
- 新增对隔离目录的 `getDownloadedChapters(in:)`，避免回归测试触碰共享下载目录。

### 3. 新增回归测试

- `AidokuTests/DownloadStorageRegressionTests.swift`：覆盖带点 chapter 目录、大小写 CBZ、普通 `.failed` marker、带 marker 的 `.tmp_` 失败目录及无 marker 的临时目录。
- `AidokuTests/LibraryMigrationRegressionTests.swift`：使用独立 in-memory Core Data 覆盖：
  - copy 到已有但未入库 Manga 后真正入库且持久化新元数据/章节；
  - 跨源同 manga key 的已有库内目标合并且不重复；
  - 迁移到已有非库对象时保留库关系；
  - 已完成卷 2、未完成卷 10 时只把目标卷 1/2 标为已读。

## 逐文件覆盖清单

行数是当前工作树按换行计数的静态快照；覆盖结论基于逐文件读到 EOF。除明确标为“本轮增量”的文件外，其余文件本轮未修改。

### Core/Library（25）

| 文件 | 当前行数 | 本轮结论 |
|---|---:|---|
| `Aidoku/Core/Library/Legacy/Chapter.swift` | 140 | 已全文读取；数据转换与章节字段逻辑未确认新增问题；未改 |
| `Aidoku/Core/Library/Legacy/DeepLink.swift` | 13 | 已全文读取；深链值类型逻辑未确认新增问题；未改 |
| `Aidoku/Core/Library/Legacy/Filter.swift` | 286 | 已全文读取；legacy filter/copy 语义存在需结合调用方确认项，未作确定性修复；未改 |
| `Aidoku/Core/Library/Legacy/Listing.swift` | 33 | 已全文读取；列表模型未确认新增问题；未改 |
| `Aidoku/Core/Library/Legacy/MangaModels.swift` | 128 | 已全文读取；legacy Manga 模型转换未确认新增问题；未改 |
| `Aidoku/Core/Library/Legacy/Page.swift` | 69 | 已全文读取；页面模型转换未确认新增问题；未改 |
| `Aidoku/Core/Library/Models/ChapterFilterOption.swift` | 44 | 已全文读取；枚举/过滤选项未确认新增问题；未改 |
| `Aidoku/Core/Library/Models/ChapterFlagMask.swift` | 25 | 已全文读取；位掩码定义未确认新增问题；未改 |
| `Aidoku/Core/Library/Models/ChapterIdentifier.swift` | 22 | 已全文读取；完整 source/manga/chapter 标识逻辑与当前调用一致；未改 |
| `Aidoku/Core/Library/Models/ChapterSortOption.swift` | 27 | 已全文读取；排序选项未确认新增问题；未改 |
| `Aidoku/Core/Library/Models/ChapterTitleDisplayMode.swift` | 22 | 已全文读取；显示模式枚举未确认新增问题；未改 |
| `Aidoku/Core/Library/Models/EditedKeys.swift` | 24 | 已全文读取；编辑字段位集合未确认新增问题；未改 |
| `Aidoku/Core/Library/Models/FilterGroup.swift` | 15 | 已全文读取；模型定义未确认新增问题；未改 |
| `Aidoku/Core/Library/Models/Insights/HeatmapData.swift` | 46 | 已全文读取；统计数据模型未确认新增问题；未改 |
| `Aidoku/Core/Library/Models/Insights/InsightsData.swift` | 129 | 已全文读取；统计聚合模型未确认新增问题；未改 |
| `Aidoku/Core/Library/Models/Insights/SmallStatsData.swift` | 14 | 已全文读取；统计模型未确认新增问题；未改 |
| `Aidoku/Core/Library/Models/Insights/YearlyMonthData.swift` | 74 | 已全文读取；年度统计模型未确认新增问题；未改 |
| `Aidoku/Core/Library/Models/LibraryFilter.swift` | 64 | 已全文读取；库过滤模型未确认新增问题；未改 |
| `Aidoku/Core/Library/Models/Manga.swift` | 219 | 已全文读取；旧/新 Manga 映射与状态字段未确认新增问题；未改 |
| `Aidoku/Core/Library/Models/MangaIdentifier.swift` | 17 | 已全文读取；完整标识值类型逻辑未确认新增问题；未改 |
| `Aidoku/Core/Library/Models/MangaInfo.swift` | 34 | 已全文读取；元数据模型未确认新增问题；未改 |
| `Aidoku/Core/Library/Services/HistoryManager.swift` | 176 | 已全文读取；写操作已有成功保存后通知与 rollback；未改 |
| `Aidoku/Core/Library/Services/MangaManager.swift` | 1221 | 已全文读取；**本轮增量修复刷新、封面、迁移事务/身份/历史与通知**；原生验证待补 |
| `Aidoku/Core/Library/Services/MangaUpdateManager.swift` | 27 | 已全文读取；更新 viewed 调用链已有数据库内部保存；未改 |
| `Aidoku/Core/Library/Services/NotificationManager.swift` | 101 | 已全文读取；通知调度未确认新增确定性问题；未改 |

### Core/Backup（14）

| 文件 | 当前行数 | 本轮结论 |
|---|---:|---|
| `Aidoku/Core/Backup/BackupManager.swift` | 884 | 已全文读取；恢复任务等待、源配置预校验、设置白名单和失败保留逻辑已有；多表并行/多恢复 actor gate 仍属待原生与调用方确认风险；未改 |
| `Aidoku/Core/Backup/BinaryPlistScanner.swift` | 212 | 已全文读取；offset/ref/trailer/size/count 防护已有；无效 dictionary 引用的部分摘要与非 finite date 仍为待确认风险；未改 |
| `Aidoku/Core/Backup/Models/Backup.swift` | 62 | 已全文读取；备份容器模型未确认新增问题；未改 |
| `Aidoku/Core/Backup/Models/BackupCategory.swift` | 62 | 已全文读取；分类备份模型未确认新增问题；未改 |
| `Aidoku/Core/Backup/Models/BackupChapter.swift` | 66 | 已全文读取；章节备份模型未确认新增问题；未改 |
| `Aidoku/Core/Backup/Models/BackupHistory.swift` | 40 | 已全文读取；历史备份模型未确认新增问题；未改 |
| `Aidoku/Core/Backup/Models/BackupInfo.swift` | 138 | 已全文读取；摘要扫描不等完整 decode，属于设计边界而非已确认 bug；未改 |
| `Aidoku/Core/Backup/Models/BackupLibraryManga.swift` | 50 | 已全文读取；库条目备份模型未确认新增问题；未改 |
| `Aidoku/Core/Backup/Models/BackupManga.swift` | 73 | 已全文读取；Manga 备份模型未确认新增问题；未改 |
| `Aidoku/Core/Backup/Models/BackupReadingSession.swift` | 46 | 已全文读取；阅读会话模型未确认新增问题；未改 |
| `Aidoku/Core/Backup/Models/BackupSource.swift` | 74 | 已全文读取；custom config 缺 apiVersion 时 decode 失败且恢复前已有校验；未改 |
| `Aidoku/Core/Backup/Models/BackupTrackItem.swift` | 37 | 已全文读取；追踪备份模型未确认新增问题；未改 |
| `Aidoku/Core/Backup/Models/BackupUpdate.swift` | 41 | 已全文读取；更新备份模型未确认新增问题；未改 |
| `Aidoku/Core/Backup/Models/BackupVocabEntry.swift` | 75 | 已全文读取；词汇备份模型未确认新增问题；未改 |

### Core/Downloads（7）

| 文件 | 当前行数 | 本轮结论 |
|---|---:|---|
| `Aidoku/Core/Downloads/DownloadCache.swift` | 178 | 已全文读取；按漫画惰性扫描、大小写 CBZ 目录键、删除失败失效已有；未改 |
| `Aidoku/Core/Downloads/DownloadManager.swift` | 793 | 已全文读取；**本轮增量修复临时导出冲突、dotted ID、CBZ/失败目录/ComicInfo/描述索引**；原生验证待补 |
| `Aidoku/Core/Downloads/DownloadQueue.swift` | 533 | 已全文读取；generation、pending-add、取消互斥、系统任务 completion gate 和 pause 取消已有；未改 |
| `Aidoku/Core/Downloads/DownloadTask.swift` | 708 | 已全文读取；staging/回滚/缓存失效主链已有；Retry-After 的 NaN/Inf 转纳秒及取消期间 finalization 仍是待原生确认风险；未改 |
| `Aidoku/Core/Downloads/Models/ComicInfo.swift` | 423 | 已全文读取；数值边界处理已有；XML root 校验和 zip 条目无限提取仍属待确认风险；未改 |
| `Aidoku/Core/Downloads/Models/Download.swift` | 55 | 已全文读取；下载模型未确认新增问题；未改 |
| `Aidoku/Core/Downloads/Models/DownloadedMangaInfo.swift` | 169 | 已全文读取；下载展示/章节回退模型未确认新增问题；未改 |

### Core/Logging（5）

| 文件 | 当前行数 | 本轮结论 |
|---|---:|---|
| `Aidoku/Core/Logging/LogEntry.swift` | 24 | 已全文读取；日志条目模型未确认新增问题；未改 |
| `Aidoku/Core/Logging/LogManager.swift` | 27 | 已全文读取；管理器转发逻辑未确认新增问题；未改 |
| `Aidoku/Core/Logging/LogStore.swift` | 109 | 已全文读取；已有 10,000 存储上限、1,000 待发/900 保留、单 stream task 与原子快照注册；未改 |
| `Aidoku/Core/Logging/LogType.swift` | 24 | 已全文读取；日志类型定义未确认新增问题；未改 |
| `Aidoku/Core/Logging/Logger.swift` | 47 | 已全文读取；日志格式/stream 初始化顺序仍属待原生验证风险，未作确定性修复；未改 |

### Core/Upscaling（4）

| 文件 | 当前行数 | 本轮结论 |
|---|---:|---|
| `Aidoku/Core/Upscaling/ImageModel.swift` | 41 | 已全文读取；模型元数据未确认新增问题；未改 |
| `Aidoku/Core/Upscaling/ImageProcessingModel.swift` | 13 | 已全文读取；协议/配置定义未确认新增问题；未改 |
| `Aidoku/Core/Upscaling/ModelManager.swift` | 327 | 已全文读取；revision/staging 回滚、失效 revision、文件名安全、取消和缓存失效已有；未改 |
| `Aidoku/Core/Upscaling/MultiArrayModel.swift` | 724 | 已全文读取；block/shrink/scale/overlap、Float32 RGB shape/stride 和边界检查已有；极端整数乘法溢出仍仅候选风险，未改 |

## 残留与验证限制

1. `CoreDataManager.setCover` now returns `saved(previousCover:)` or `failed`, so a missing previous cover is no longer conflated with a failed save. Upload, reset, local-cover replacement, and alternate-cover UI updates act only after `saved`; failed local/remote writes clean up only newly created files. An in-memory regression test covers first-save and previous-cover results. Native Core Data verification remains pending.
2. 迁移和刷新回归已写入独立 in-memory 测试，但当前环境没有 Swift/Xcode，未执行 XCTest/Swift Testing、Core Data runtime 或 iOS UI 验证。
3. 仅做了 Node 静态检查：覆盖计数为 55 文件/9,025 行；本轮涉及的 CoreData、MangaManager、LocalFileManager、LocalFileDataManager、MangaCoverPageView 和回归测试文件均无尾随空白、无 merge conflict marker。该检查不能替代 Swift 编译器。
4. 本轮没有提交或推送，保留全部预存工作树修改。
