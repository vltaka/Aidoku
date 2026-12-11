# Core 静态复核：协助4

## 范围与结论

复核对象为当前未提交工作树中的 `Aidoku/Core/Library`、`Core/Backup`、`Core/Downloads`、`Core/Logging`、`Core/Upscaling` 全部生产 Swift，共 **55 个文件**（25 / 14 / 7 / 5 / 4）。已逐文件完整阅读；长文件采用分段读取补齐工具截断部分。范围外数据库、迁移界面与备份界面仅为核实调用链作交叉阅读，不计入上述覆盖数。

初次复核确认 **3 项问题：2 项 P1 数据丢失风险、1 项 P2 主线程磁盘扫描问题**。主审阅者已随后实施 D1/D2/D3 修复，当前状态见“审查后续修复”；下文保留初次发现作为修复依据，不应把旧状态再次计为仍存在。另记录 6 类候选或原生运行时风险。“确认”指可以由代码和实际调用链推出，不代表已经在设备或 Swift 测试中复现。优先级依据影响与常见触发条件划分。

本轮仅新增本报告，没有修改生产代码或测试，没有提交、推送或委派他人。工作树原有大量修复与回归测试；已修事项在后文单列，不能把旧版本问题重复计入缺陷。

## 确认仍存在的问题

### D1 · P1 · 未勾选的备份分区被写成空数组，恢复时会清空当前数据

- 主要位置：[BackupManager.swift:117](<Aidoku/Core/Backup/BackupManager.swift#L117>)、[BackupManager.swift:123](<Aidoku/Core/Backup/BackupManager.swift#L123>)、[BackupManager.swift:144](<Aidoku/Core/Backup/BackupManager.swift#L144>)、[BackupManager.swift:163](<Aidoku/Core/Backup/BackupManager.swift#L163>)、[BackupManager.swift:186](<Aidoku/Core/Backup/BackupManager.swift#L186>)。
- 恢复位置：[BackupManager.swift:316](<Aidoku/Core/Backup/BackupManager.swift#L316>)、[BackupManager.swift:325](<Aidoku/Core/Backup/BackupManager.swift#L325>)、[BackupManager.swift:344](<Aidoku/Core/Backup/BackupManager.swift#L344>)、[BackupManager.swift:365](<Aidoku/Core/Backup/BackupManager.swift#L365>)、[BackupManager.swift:402](<Aidoku/Core/Backup/BackupManager.swift#L402>)、[BackupManager.swift:423](<Aidoku/Core/Backup/BackupManager.swift#L423>)，以及其他分区的同类分支。
- 实际入口：[BackupCreateView.swift:12](<Aidoku/Features/Settings/Backups/BackupCreateView.swift#L12>) 提供独立开关，其中 vocabulary、updates 默认关闭；[BackupContentView.swift:117](<Aidoku/Features/Settings/Backups/BackupContentView.swift#L117>) 直接调用 restore，未对未选分区另作过滤。

`createBackup` 将关闭的 library/history/manga/chapters/tracking/sessions/vocabulary/updates/categories/sourceLists 均生成非可选的 `[]`，再赋给 Backup 的可选字段。恢复通过 `if let` 区分是否存在分区；`[]` 会成功解包，执行对应 clear，再插入零条记录。例如创建“只备份设置”的备份后恢复，会清空当前书库、章节、历史与源列表；即使使用创建页默认选项，也会把未纳入备份的词汇、更新记录作为空分区恢复。

这是“未备份”和“备份了一个确实为空的分区”丢失区分导致的数据覆盖。不能简单跳过所有空数组，因为用户可能需要恢复真实的空分区。建议未选分区编码为 nil，或增加明确的分区清单，并兼容旧文件的语义。还需验证仅恢复关联实体（例如只选历史或分类）时是否会破坏已有关系。

建议原生验证：预置各分区数据；分别创建仅设置、仅书库、默认选项备份；检查解码字段是否为 nil，并恢复后比较所有未选分区的对象与关系。对“已选择但原数据为空”的分区另测清空行为。

归属：**既有未修**。本次 diff 未修改这些备份选项生成及 clear 条件；当前 restore 返回失败结果等修复没有解决此问题。

### D2 · P1 · 迁移目标详情请求失败被转换成成功结果，继续删除旧章节和历史

- 失败被吞掉：[MangaManager.swift:1204](<Aidoku/Core/Library/Services/MangaManager.swift#L1204>)、[MangaManager.swift:1206](<Aidoku/Core/Library/Services/MangaManager.swift#L1206>)、[MangaManager.swift:1212](<Aidoku/Core/Library/Services/MangaManager.swift#L1212>)。
- 后续无失败门槛：[MangaManager.swift:914](<Aidoku/Core/Library/Services/MangaManager.swift#L914>)、[MangaManager.swift:959](<Aidoku/Core/Library/Services/MangaManager.swift#L959>)、[MangaManager.swift:1100](<Aidoku/Core/Library/Services/MangaManager.swift#L1100>)、[MangaManager.swift:1112](<Aidoku/Core/Library/Services/MangaManager.swift#L1112>)、[MangaManager.swift:1174](<Aidoku/Core/Library/Services/MangaManager.swift#L1174>)。
- 实际入口：[MigrateResultsView.swift:28](<Aidoku/Features/Migration/MigrateResultsView.swift#L28>) 初始章节映射为空；搜索只取得候选漫画，[MigrateResultsView.swift:223](<Aidoku/Features/Migration/MigrateResultsView.swift#L223>) 将其交给 manager 补拉详情。

在没有调用方预置章节的正常迁移路径中，目标 source 存在，但 getMangaUpdate 因网络错误、源错误或取消而抛出时，`try?` 得到 nil，代码仍用搜索得到的 `newManga` 和 `[]` 返回有效条目。后续 `copy == false` 会迁移/删除旧漫画，再无条件删除旧章节与历史、写入空章节，最后保存。即使未来能重新拉到目标章节，原来的已读进度也已在本次迁移中丢失。`copy == true && forceRemoveFromLibrary == true` 同样可能在空目标持久化后移除旧条目。

建议将“获取失败”与“成功返回空章节”分开建模：未提供可信章节时请求失败应跳过该条迁移并向调用方返回失败结果；进入破坏性迁移前再次检查取消状态。是否允许成功的零章节漫画迁移应独立决定，不能用 `[]` 掩盖异常。

建议原生验证：源搜索成功、随后详情请求抛错；迁移返回后旧漫画、旧章节、旧历史及阅读模式应保持不变，目标不能冒充成功。另测 Task cancellation 与有预置可信章节时的策略。

归属：**既有失败处理缺口，在当前重构后仍存在**。`try?`/空数组回退并非本轮新增；当前单事务 migrateData 已解决事务内部保存失败，但没有阻止错误输入进入事务。

### D3 · P2 · “开始阅读”后备选择为已读、未锁定章节执行重复同步磁盘扫描

- 多余查询：[MangaManager.swift:84](<Aidoku/Core/Library/Services/MangaManager.swift#L84>)、[MangaManager.swift:86](<Aidoku/Core/Library/Services/MangaManager.swift#L86>)。
- 放大路径：[DownloadManager.swift:149](<Aidoku/Core/Downloads/DownloadManager.swift#L149>) 调用 [DownloadManager.swift:64](<Aidoku/Core/Downloads/DownloadManager.swift#L64>)，canonical cbz 不存在时枚举整本漫画目录并检查文件属性。
- UI 调用链：[MangaView+ViewModel.swift:13](<Aidoku/Features/Manga/MangaView+ViewModel.swift#L13>) 的 MainActor view model 在 [MangaView+ViewModel.swift:894](<Aidoku/Features/Manga/MangaView+ViewModel.swift#L894>) 同步调用该方法。

找不到需要续读的历史时，fallback 对每个扫描到的章节都先查下载状态，随后才判断 unlocked/completed。因此“全部章节已读”或“前面大量章节已读”的漫画，即使所有章节均未锁定，也会逐章执行目录/临时目录 exists 检查。对无对应 canonical cbz 的章节，还重复枚举同一个漫画目录；若该目录有 D 个条目、需扫 C 个章节，额外工作可达到 O(C×D) 文件检查。此工作直接发生在阅读按钮更新的主线程路径。

建议先跳过 completed，再对 `chapter.locked` 为 true 的候选查询下载状态；批量章节状态可以复用一次目录快照。未锁定未完成章节不依赖磁盘即可决定可读性。

建议原生验证：数千章节、均已读、部分下载且存在大量 cbz 的漫画，统计 fallback 的目录枚举次数并测量主线程时长；优化后未锁定章节应无此磁盘查询。这里确认的是静态多余工作与主线程调用链，未报告任何实测毫秒数。

归属：Library fallback 查询是**既有问题**；本次 archiveURL 为兼容大小写扩展名增加的枚举，使未命中路径的成本进一步上升。

## 候选与需要原生运行时验证的风险

### C1 · 下载完成提交与取消的边界需要补充契约测试

[DownloadTask.swift:583](<Aidoku/Core/Downloads/DownloadTask.swift#L583>) 检查后，586 行将临时目录移入正式目录，588 行可压缩；随后 599、601、602 行 await 封面相关操作，608 行写入完成缓存前没有再次核对 running、取消状态或队列条目身份。取消会等待旧 worker，能保证其返回后不会再写盘，但在等待期间，该 worker 仍可能完成 cache.add，最终正式文件被保留。

这是否违背“取消已到提交点的下载”语义尚不能从接口决定，因此没有作为确定缺陷。建议封面请求阻塞时取消，核对正式文件、缓存与通知；同时明确正式目录 promotion 是否就是不可撤销的下载提交点。delete 路径另有清理，不能把 cancel 与 delete 混为一谈。

### C2 · 删除与同章节重新入队跨 actor 的窗口

[DownloadManager.swift:255](<Aidoku/Core/Downloads/DownloadManager.swift#L255>) 等待 queue.cancelDownloads 后才删除磁盘数据，并在 cache.remove/invalidate 时再次 await。queue 的 chapterCancellations 防护在取消方法返回时释放，不覆盖 manager 后面的完整删除事务。如果另一调用在该间隙对同一章节入队，可能与删除中的临时目录/漫画目录清理交错。

需使用可控队列与磁盘/缓存门闩运行并发 delete+download，确定是否丢新入队文件或留下 queued 标记但没有临时目录。当前没有可执行 Swift 环境，未声称已经复现；建议最终将该保护扩展为管理器与队列共享的删除生命周期。

### C3 · 自动备份的后台到期未接入取消与一次完成门

[BackupManager.swift:762](<Aidoku/Core/Backup/BackupManager.swift#L762>) 注册 BGProcessingTask 后只启动 Task 并在正常返回时 setTaskCompleted，没有 expirationHandler，也没有保存 worker 用于取消。这与当前 Library/Downloads 已增加的 expiration/claim 处理不同。大书库导出、编码或写盘期间后台时间耗尽时，无法主动停止并按失败完成；系统行为必须在真机验证。

### C4 · MultiArray 超分配置上限及峰值内存仍无统一预算

[MultiArrayModel.swift:36](<Aidoku/Core/Upscaling/MultiArrayModel.swift#L36>) 只限制 blockSize、scale 的下界；82 行及 240 行等处仍有裸 Int 乘法，119、262 行按整张输出图分配 RGBA 数组。489、493、521、528 行附近还同时分配输入 RGBA、平面 Float 与通道临时数组。正常长条图片也可能有较大峰值内存；异常配置则可能算术溢出或尝试巨额分配。

现有代码已检查 Float32/CHW shape/stride 并对 overlap 限幅，不能再报告旧的裸指针布局假设为未修缺陷。这里建议以模型元数据边界、最大像素预算、checked multiplication 与真实长图测试补充防护；未确认最终 reader 输入限制和设备 jetsam 表现，列为候选。

### C5 · Logger 无等待写入语义，且禁用流式输出不会取消在途请求

[Logger.swift:17](<Aidoku/Core/Logging/Logger.swift#L17>) 初始化 stream URL 和 [Logger.swift:27](<Aidoku/Core/Logging/Logger.swift#L27>) 每条写入分别创建无结构 Task；紧接 log 调 export/clear 不保证前一条已入 actor，日期亦是 addEntry 实际执行时间。actor 内的 snapshotAndStream 已修复订阅窗口，但不能替代入口的 flush 契约。

[LogStore.swift:81](<Aidoku/Core/Logging/LogStore.swift#L81>) 禁用 URL 会清空尚未发送队列，93 行 drain 也跳过 URL 已变更的条目；但 101 行已开始的请求仍继续。是否需要“关闭后立即取消传输”取决于产品契约。建议分别验证日志顺序/紧随导出与切换服务器时的在途行为；不要将队列已有的容量上限误报为无限增长。

### C6 · 旧 Filter 的复制为浅拷贝，但当前实际选择通常被展开

[Filter.swift:229](<Aidoku/Core/Library/Legacy/Filter.swift#L229>) 的 GroupFilter.copy 复用子 Filter 引用；基类 copy 也会把当前值重新作为 defaultValue。作为一般 NSCopying 契约，这存在快照相互污染可能。

交叉阅读发现 [Source.swift:232](<Aidoku/Core/Sources/Legacy/Source.swift#L232>) 会展开默认 group；[FilterCell.swift:176](<Aidoku/Features/Source/Legacy/Filters/FilterCell.swift#L176>) 将具体子过滤器存入 selectedFilters。因而不能仅从 GroupFilter.copy 推断当前关闭筛选弹窗必然不刷新。建议直接针对复制、嵌套 group 和默认值重置做契约测试；此项只列候选，未算确定 UI 缺陷。

## 当前工作树已处理的事项

以下结论来自当前实现及相关 git diff 的静态对照，不等同原生测试通过：

- Library：add/remove/history 操作在保存成功后才通知或同步 tracker，失败路径补 rollback；批量移除会隐藏 loading。迁移按完整 MangaIdentifier 区分源，目标创建、分类、历史、tracker 与阅读模式更新顺序改善；已完成历史先快照，未完成 volume 不再抬高已读进度。封面写盘后数据库失败会回收新文件，旧文件仅在数据库提交成功后删除。
- Library 后台任务：一次完成 claim、后台 refresh ownership 以及过期取消绑定到特定 refresh，清理期间保留任务身份，进度回调有 100ms 合并。当前刷新主体是逐漫画处理；不能依据遗留 maxConcurrent 常量就断言存在未限制的网络风暴。
- Backup：restore 返回真实 doRestore 结果；等待全部独立/依赖恢复 Task 后才隐藏 loading。rename/remove 返回实际磁盘结果。自定义 source 配置在移除旧 source 前整段校验并检查转换结果；加载阶段校验 Core Data 窄整数，避免无界转换 trap。摘要扫描和完整恢复分开。
- Downloads：单次队列条目 UUID、取消 generation/pending-add 防护、等待旧 worker 与 resumePending 协作、晚到后台回调身份检查、一次完成门，均已在当前代码中处理。页写入失败计入失败页，metadata 写失败不再正常完成；失败章节有独立标记。缓存按漫画懒载，删除失败会 invalidate，大小写 cbz 可识别，列表缓存使用 revision 防过期扫描写回。
- Logging：entry/AsyncStream/远端 pending 队列均有容量上限；snapshot 与 stream 注册在同一 actor 执行；export 返回写盘失败。
- Upscaling：Vision prediction 前后检查取消；模型下载使用 staging 与 previous 恢复副本、metadata 写失败回滚、downloadRevision 防止旧请求覆盖较新下载或删除。MultiArray 当前已有类型/shape/stride 验证、overlap 上限、分行融合与取消检查。
- 已排除的误报：仅凭 DownloadManager → queue → worker 的 await 链不能认定 actor 死锁（actor await 可重入）。TrackObject 按 sourceId/mangaId 标量查询，而非依赖 MangaObject 关系；不能仅凭旧 MangaObject 删除早于 getTracks 就断言 tracker 一定丢失。数据库 clear 当前通过 context 删除，不能套用旧 NSBatchDelete 的“立即破坏且不能回滚”结论。

## 审查后续修复（主审阅者，未原生验证）

- **D1 已作兼容性保守修复**：`BackupManager.createBackup` 现在对未选分区写 `nil`，并用 `includedSections` 字符串集合记录新备份实际包含的分区；`Backup.load` 按清单归一化遗漏分区。缺少该清单的旧备份中，空数组被视为未包含，以避免恢复误清数据。代价是旧格式中“确实选择且有意备份空分区”无法再表达，恢复时不清空；这是有意的向后兼容取舍。`BackupValidationTests` 增加 JSON 与 binary plist 的空分区/清单回归用例，尚未运行。
- **D3 已作局部静态修复**：选择“开始阅读”的 fallback 现在先检查章节是否锁定，只有锁定章节才查询下载状态；普通未锁章节不再逐项扫描下载状态。未在设备验证 `getDownloadStatus` 的具体耗时或调用线程，因此只确认调用次数减少，不声称已测得性能提升。
- **D2 已有安全门**：无调用方提供的章节快照时，详情请求必须成功且返回非 nil 的章节字段（显式空数组仍有效），否则迁移条目会被略过；详情请求和迁移入口也检查任务取消状态。由此阻止已确认的“请求失败被当空章节后删除旧历史”路径；取消恰好发生在数据库事务已开始之后，仍不能声称可中止该同步事务。未增加网络失败的原生端到端测试，尚未运行 Swift/Xcode。

## 逐文件完整阅读覆盖

每行“完整”仅声明阅读覆盖，结论为空不等于已经证明无缺陷。行数为审查时文件总行数。

### Library · 25

| 文件 | 行数 | 覆盖与要点 |
| --- | ---: | --- |
| [Chapter.swift](<Aidoku/Core/Library/Legacy/Chapter.swift>) | 140 | 完整；旧新模型 thumbnail/locked、标识转换 |
| [Page.swift](<Aidoku/Core/Library/Legacy/Page.swift>) | 69 | 完整；URL/text/base64/zip、description 转换 |
| [MangaModels.swift](<Aidoku/Core/Library/Legacy/MangaModels.swift>) | 128 | 完整；旧模型与枚举 |
| [Filter.swift](<Aidoku/Core/Library/Legacy/Filter.swift>) | 286 | 完整；可变引用、复制与默认值，C6 |
| [Listing.swift](<Aidoku/Core/Library/Legacy/Listing.swift>) | 33 | 完整；列表标识/转换 |
| [DeepLink.swift](<Aidoku/Core/Library/Legacy/DeepLink.swift>) | 13 | 完整；数据结构 |
| [Manga.swift](<Aidoku/Core/Library/Models/Manga.swift>) | 219 | 完整；详情合并/新旧转换 |
| [MangaInfo.swift](<Aidoku/Core/Library/Models/MangaInfo.swift>) | 34 | 完整；展示模型/Sendable |
| [ChapterFilterOption.swift](<Aidoku/Core/Library/Models/ChapterFilterOption.swift>) | 44 | 完整；过滤位 |
| [ChapterFlagMask.swift](<Aidoku/Core/Library/Models/ChapterFlagMask.swift>) | 25 | 完整；位掩码 |
| [ChapterIdentifier.swift](<Aidoku/Core/Library/Models/ChapterIdentifier.swift>) | 22 | 完整；跨源标识 |
| [MangaIdentifier.swift](<Aidoku/Core/Library/Models/MangaIdentifier.swift>) | 17 | 完整；跨源标识 |
| [ChapterSortOption.swift](<Aidoku/Core/Library/Models/ChapterSortOption.swift>) | 27 | 完整；排序编码 |
| [ChapterTitleDisplayMode.swift](<Aidoku/Core/Library/Models/ChapterTitleDisplayMode.swift>) | 22 | 完整；显示选项 |
| [EditedKeys.swift](<Aidoku/Core/Library/Models/EditedKeys.swift>) | 24 | 完整；编辑标志 |
| [FilterGroup.swift](<Aidoku/Core/Library/Models/FilterGroup.swift>) | 15 | 完整；组模型 |
| [LibraryFilter.swift](<Aidoku/Core/Library/Models/LibraryFilter.swift>) | 64 | 完整；书库过滤 |
| [HeatmapData.swift](<Aidoku/Core/Library/Models/Insights/HeatmapData.swift>) | 46 | 完整；日期聚合 |
| [InsightsData.swift](<Aidoku/Core/Library/Models/Insights/InsightsData.swift>) | 129 | 完整；统计数据 |
| [SmallStatsData.swift](<Aidoku/Core/Library/Models/Insights/SmallStatsData.swift>) | 14 | 完整；统计模型 |
| [YearlyMonthData.swift](<Aidoku/Core/Library/Models/Insights/YearlyMonthData.swift>) | 74 | 完整；月度聚合 |
| [HistoryManager.swift](<Aidoku/Core/Library/Services/HistoryManager.swift>) | 176 | 完整；保存/通知/tracker Task 顺序 |
| [MangaUpdateManager.swift](<Aidoku/Core/Library/Services/MangaUpdateManager.swift>) | 27 | 完整；交叉确认数据库内部保存 |
| [NotificationManager.swift](<Aidoku/Core/Library/Services/NotificationManager.swift>) | 101 | 完整；权限/通知合并 |
| [MangaManager.swift](<Aidoku/Core/Library/Services/MangaManager.swift>) | 1232 | 完整；刷新、迁移、封面、持久化，D2/D3 |

### Backup · 14

| 文件 | 行数 | 覆盖与要点 |
| --- | ---: | --- |
| [BackupManager.swift](<Aidoku/Core/Backup/BackupManager.swift>) | 884 | 完整；选项、恢复依赖、失败传播、后台任务，D1/C3 |
| [BinaryPlistScanner.swift](<Aidoku/Core/Backup/BinaryPlistScanner.swift>) | 212 | 完整；offset/ref/container 边界、摘要宽容解析 |
| [Backup.swift](<Aidoku/Core/Backup/Models/Backup.swift>) | 62 | 完整；plist/JSON 回退及整数边界 |
| [BackupInfo.swift](<Aidoku/Core/Backup/Models/BackupInfo.swift>) | 138 | 完整；顶层摘要扫描与完整解码回退 |
| [BackupCategory.swift](<Aidoku/Core/Backup/Models/BackupCategory.swift>) | 62 | 完整；可选字段/顺序转换 |
| [BackupChapter.swift](<Aidoku/Core/Backup/Models/BackupChapter.swift>) | 66 | 完整；章节转换 |
| [BackupHistory.swift](<Aidoku/Core/Backup/Models/BackupHistory.swift>) | 40 | 完整；历史转换 |
| [BackupLibraryManga.swift](<Aidoku/Core/Backup/Models/BackupLibraryManga.swift>) | 50 | 完整；分类与书库元数据 |
| [BackupManga.swift](<Aidoku/Core/Backup/Models/BackupManga.swift>) | 73 | 完整；漫画转换 |
| [BackupReadingSession.swift](<Aidoku/Core/Backup/Models/BackupReadingSession.swift>) | 46 | 完整；会话转换 |
| [BackupSource.swift](<Aidoku/Core/Backup/Models/BackupSource.swift>) | 74 | 完整；自定义配置 apiVersion 验证 |
| [BackupTrackItem.swift](<Aidoku/Core/Backup/Models/BackupTrackItem.swift>) | 37 | 完整；tracker 转换 |
| [BackupUpdate.swift](<Aidoku/Core/Backup/Models/BackupUpdate.swift>) | 41 | 完整；更新关系标识 |
| [BackupVocabEntry.swift](<Aidoku/Core/Backup/Models/BackupVocabEntry.swift>) | 75 | 完整；词汇转换 |

### Downloads · 7

| 文件 | 行数 | 覆盖与要点 |
| --- | ---: | --- |
| [DownloadCache.swift](<Aidoku/Core/Downloads/DownloadCache.swift>) | 178 | 完整；懒载、失效、失败标记、临时目录 |
| [DownloadManager.swift](<Aidoku/Core/Downloads/DownloadManager.swift>) | 793 | 完整；删除、目录扫描、metadata、缓存，D3/C2 |
| [DownloadQueue.swift](<Aidoku/Core/Downloads/DownloadQueue.swift>) | 533 | 完整；后台生命周期、取消/入队身份、持久化，C2 |
| [DownloadTask.swift](<Aidoku/Core/Downloads/DownloadTask.swift>) | 708 | 完整；暂停/重启、重试、页处理、落盘和提交，C1 |
| [Download.swift](<Aidoku/Core/Downloads/Models/Download.swift>) | 55 | 完整；旧队列兼容、entry UUID、相等性 |
| [DownloadedMangaInfo.swift](<Aidoku/Core/Downloads/Models/DownloadedMangaInfo.swift>) | 169 | 完整；展示/大小/状态模型 |
| [ComicInfo.swift](<Aidoku/Core/Downloads/Models/ComicInfo.swift>) | 423 | 完整；XML转义、解析、archive 提取、新旧转换 |

### Logging · 5

| 文件 | 行数 | 覆盖与要点 |
| --- | ---: | --- |
| [Logger.swift](<Aidoku/Core/Logging/Logger.swift>) | 47 | 完整；无结构 Task 写入入口，C5 |
| [LogStore.swift](<Aidoku/Core/Logging/LogStore.swift>) | 109 | 完整；容量、流切换、导出、订阅窗口，C5 |
| [LogManager.swift](<Aidoku/Core/Logging/LogManager.swift>) | 27 | 完整；导出失败结果 |
| [LogEntry.swift](<Aidoku/Core/Logging/LogEntry.swift>) | 24 | 完整；日志格式 |
| [LogType.swift](<Aidoku/Core/Logging/LogType.swift>) | 24 | 完整；级别映射 |

### Upscaling · 4

| 文件 | 行数 | 覆盖与要点 |
| --- | ---: | --- |
| [ImageModel.swift](<Aidoku/Core/Upscaling/ImageModel.swift>) | 41 | 完整；Vision 推理/取消 |
| [ImageProcessingModel.swift](<Aidoku/Core/Upscaling/ImageProcessingModel.swift>) | 13 | 完整；协议契约 |
| [ModelManager.swift](<Aidoku/Core/Upscaling/ModelManager.swift>) | 327 | 完整；模型列表、缓存、下载竞争、安装回滚 |
| [MultiArrayModel.swift](<Aidoku/Core/Upscaling/MultiArrayModel.swift>) | 724 | 完整；CHW 校验、边缘 tile、overlap、指针、灰度、内存，C4 |

## 验证与限制

- 已使用只读文件读取、glob/grep、git status 与限定路径 diff 交叉核实当前工作树；没有依赖旧报告来代替逐文件阅读。一次过宽源码 grep 超时，后续改为限定目录/文件查询，未把超时当成无命中。
- 环境没有可调用的 Swift 与 xcodebuild。按 ios-environment 技能约束，没有安装编译器，没有构建，也没有运行 XCTest/Swift Testing、模拟器、真机、Thread Sanitizer 或性能采样。
- 只交叉阅读了相关既有测试的部分内容（例如迁移持久化和备份输入验证），没有运行它们。既有迁移测试直接调用 migrateData，不能覆盖 D2 的网络失败入口；备份字段范围验证不能覆盖 D1 的选择性备份语义。
- 全量恢复由多个 context 分区提交：某分区失败不会撤销其他已成功分区，settings 也继续恢复。这属于需要明确产品承诺并做磁盘失败注入的整体一致性风险，未追加为单独确定缺陷；当前改成 await 全部任务并不会自动获得全库原子性。
- 以上结论以审查时工作树为准；行号会随其他并行任务修改而变化。报告覆盖校验与报告 whitespace 检查仅证明文档和清单完整，不替代原生代码验证。
