# Settings 全文只读审查（协助2 / W99）

审查对象是当前工作树，仓库根为 `/home/dsh/.dsh/bot/workspace/Aidoku`。已逐个读取 Settings 下全部 **30 个生产 Swift 文件，共 9,261 行**，从文件开头覆盖到 EOF；对长输出的中段截断进行了分段补读，并核对现有 **13 个修改文件**的完整 diff。报告中的结论针对工作树内容，不是仅针对 HEAD，也不是只检查 diff。未修改生产代码或测试，未提交、推送。

审查日期：2026-12-11。以下 P1 表示优先修复的功能/隐私行为缺陷；P2 表示可构造的状态一致性、并发或失败处理问题；性能和需要设备验证的事项单独列为残余风险。未发现理由把整批现有修改退回，但这些修改尚未覆盖下述问题。

## 确定问题

### S1 · P1：编辑过滤组名称后，原有分类锁失效

位置：[FilterGroupCreateView.swift:277](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Categories/FilterGroupCreateView.swift:277>)，以及 [LibraryViewModel.swift:174](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Library/LibraryViewModel.swift:174>)。

编辑路径只修改 CategoryObject.title/data 并保存，随后发送 updateCategories，没有把 `AppSettings.library.lockedCategories` 中的旧名称替换为新名称。库页面用 `lockedCategories.contains(currentCategory)` 判断锁定，因此开启库锁、锁定过滤组 A、将其改名 B 后，B 不再匹配锁定列表，内容会作为未锁定组展示。普通分类的改名路径已经执行锁名称迁移，过滤组的实际编辑路径仍遗漏。

建议保存成功后同步迁移锁名称，再发送通知；更长期可用稳定 ID 记录锁定对象。回归应覆盖锁定组改名、未锁定组改名及保存失败时保持旧锁。

### S2 · P2：下载章节比较器不满足排序所需的传递性

位置：[DownloadedMangaView+ViewModel.swift:60](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Downloads/DownloadedMangaView+ViewModel.swift:60>)。

比较规则按“双方都有 chapter 则比较 chapter，否则双方都有 volume 则比较 volume”切换。取 A=(chapter 1, volume 3)、B=(chapter 2, volume 1)、C=(chapter nil, volume 2)，代码得到 A<B、B<C、C<A。此反例不涉及标题 fallback，直接形成环，违反 Swift.sorted 比较器的严格弱序前提，会造成混合章节元数据的顺序不可靠。

已用只读 Python 逻辑反例确认三次比较均为 true；这不是 Swift 执行测试。建议为全部元素定义同一套可比较键，明确缺失 chapter/volume 的排序位置，并对混合缺失数据验证传递性。

### S3 · P2：三个阅读历史通知仍在发布线程直接访问 MainActor 状态

位置：[DownloadedMangaView+ViewModel.swift:335](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Downloads/DownloadedMangaView+ViewModel.swift:335>)。

ViewModel 标为 @MainActor；historyAdded/historyRemoved/historySet 的 sink 没有 receive(on:) 或 MainActor 跳转，直接读取 manga/readingHistory 并修改 @Published readingHistory。NotificationCenter 的 Combine publisher 不会自动将通知切回主线程。

已核对发布端 [HistoryManager.swift:23](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Library/Services/HistoryManager.swift:23>)、[HistoryManager.swift:110](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Library/Services/HistoryManager.swift:110>) 和 [HistoryManager.swift:137](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Library/Services/HistoryManager.swift:137>)：该类型不是 MainActor，异步后台保存后直接 post，不能保证主线程。文件内其他下载/库通知已通过 Task { @MainActor in } 处理，不能据此认定这三条也安全。

建议把 payload 解包后的状态过滤和更新一起放入主 actor；验证从后台发布全部三种历史通知，并检查与 loadHistory 的交错。

### S4 · P2：增强跟踪开关的旧 enable 任务能在 disable 之后重新创建关联

位置：[SettingsTrackingView.swift:260](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/SettingsTrackingView.swift:260>)。

每次开关变化都启动独立 Task，无按 sourceKey 保存任务、取消或代次。开启时逐本 await search/register；关闭时另一个任务执行 removeTrackItems。可构造：开启任务停在 search → 关闭任务删完关联 → 旧 search 返回 → 旧开启任务继续 register。最终 disableTracking 已为 true，但旧任务重新写入 TrackItem。

已核对 [TrackerManager.swift:220](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/TrackerManager.swift:220>)：register 在 await tracker.register 后无开关/代次校验，直接 saveTrackItem。代表性的 [KomgaTracker.swift:103](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/komga/KomgaTracker.swift:103>) 删除实现也没有协调在途创建。因此 actor 串行执行本身不能跨这些 await 消除此竞态。

建议按源串行协调期望状态；旧任务每次 await 后校验代次，并保证最终持久化与最新开关一致。只在循环顶部检查一次 canRegister 不够，因为关闭可发生在 search/register 期间。

### S5 · P2：清除全部译名没有使在途翻译失效，旧结果会重新落盘

位置：[TitleTranslation.swift:284](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/TitleTranslation.swift:284>)、[TitleTranslation.swift:379](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/TitleTranslation.swift:379>)、[TitleTranslation.swift:1041](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/TitleTranslation.swift:1041>)。

clearAll 清空 translations/manualKeys 和 UserDefaults，但没有取消任务、清理自动队列或推进供 completion 校验的请求代次。手动/API completion 和系统自动 wave 在 await 后无条件 setTranslation；手动路径还重新 markManual。用户在翻译进行中确认清除，旧请求随后成功，已清译名便再次出现并持久化；关闭自动翻译也不能阻止手动 completion 重新加入 manualKeys。

这不是声称用户清除后永远不能发起新翻译，问题是清除操作之前的旧请求仍有写权限。建议给清除建立 epoch，旧 completion 只结束其对应请求，不提交旧结果；队列是否重建另行明确产品语义。验证 clearAll 与手动、API 自动、系统自动三条路径的交错。

### S6 · P2：清历史/整库重置吞掉保存失败，整库重置还会继续删除其他存储

位置：[SettingsView.swift:224](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/SettingsView.swift:224>)、[SettingsView.swift:237](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/SettingsView.swift:237>)、[SettingsView.swift:274](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/SettingsView.swift:274>)。

clearReadHistory/clearExcludingLibrary 使用 try? context.save()，不接收清理函数结果、不报告保存失败，之后仍发送 updateHistory。整库 reset 先重置设置、清缓存，再 try? 保存数据库删除，失败后仍 clearSources/clearSourceLists 并发送四种更新通知。磁盘/持久化错误时用户无法知道数据库未清除，且源与设置可能已被清空，留下跨存储的部分重置。

已核对 [CoreDataManager.swift:155](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Database/CoreDataManager.swift:155>)：当前清理基础函数通过 context 删除对象，依赖调用者保存/回滚，不是早已独立成功提交的批量删除。建议返回清理/保存结果，失败 rollback 并反馈；数据库未提交时停止依赖它的后续破坏性步骤，明确重置中断后的恢复策略。

### S7 · P2：分类和过滤组重排在保存失败后仍保留乐观顺序并通知成功态

位置：[CategoriesView.swift:91](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Categories/CategoriesView.swift:91>)、[FilterGroupsView.swift:109](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Categories/FilterGroupsView.swift:109>)。

两条路径先修改 viewContext、读取未提交顺序赋给 UI，再调用返回 Void 的 CoreDataManager.save，随后无条件 post updateCategories。[CoreDataManager.swift:132](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Database/CoreDataManager.swift:132>) 的 save 只记录错误，不 rollback、不向调用者返回结果。保存失败后，当前界面和订阅者可继续使用未落盘的顺序，重启又恢复旧顺序，脏 context 也可能被后续操作意外提交。

建议将重排和保存作为可返回失败的操作，失败恢复 context/UI，成功后才发布提交后的顺序。

### S8 · P2：过滤组保存未完成就关闭编辑页，保存失败后草稿丢失

位置：[FilterGroupCreateView.swift:165](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Categories/FilterGroupCreateView.swift:165>)、[FilterGroupCreateView.swift:270](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Categories/FilterGroupCreateView.swift:270>)。

Done 启动 Task { await commit() } 后立刻 dismiss。commit 编码/数据库失败都只写日志并返回，用户已经离开编辑页，得不到错误或可重试草稿。该问题覆盖新建与编辑，不依赖旧的重复通知问题；重复通知当前已修复。

建议 commit 返回成功/失败，禁用重复提交，await 成功后再 dismiss；失败留在编辑页并保留输入。

### S9 · P2：共享手动系统翻译桥缺少状态隔离

位置：[TitleTranslation.swift:538](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/TitleTranslation.swift:538>)、[TitleTranslation.swift:559](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/TitleTranslation.swift:559>)、[TitleTranslation.swift:774](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/TitleTranslation.swift:774>)。

SystemTranslationBridge 没有 @MainActor、actor 或锁。translate 在非隔离 async 链中 append pending、读写 running/configurationSource/configurationCreated 并更新 @Published configuration；run 同时移除 pending、更新 running，并在 session.translate 处挂起。SystemTitleTranslator/TitleTranslator.translateText 也没有 actor 隔离，不能因为最初由 UI 点按触发就认定整个 async 链始终运行于主 actor。共享 fallback 可接受多个并发请求，存在数组/标志的数据竞争和后台发布 UI 状态的路径。

已核对工程配置：[project.pbxproj:524](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku.xcodeproj/project.pbxproj:524>) 使用 Swift 5.0，未见 SWIFT_DEFAULT_ACTOR_ISOLATION 配置；本结论是运行时隔离缺失，不是宣称 Swift 6 已编译报错。批量桥新增 NSLock 的修复没有覆盖这个独立的共享手动桥。

建议将桥及其配置发布约束到 MainActor，调用端通过 actor 边界进入；同时为 checked continuation 设计取消/终止处理。需在 iOS 18 真机验证并发 fallback、语言变化和 host 取消。

### S10 · P2：下载初次/手动加载与通知刷新使用独立提交路径，旧快照仍能覆盖新状态

位置：[DownloadsView+ViewModel.swift:42](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Downloads/DownloadsView+ViewModel.swift:42>)、[DownloadedMangaView+ViewModel.swift:39](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Downloads/DownloadedMangaView+ViewModel.swift:39>)。

performBackgroundUpdate 已有 pending 合并循环，但 loadDownloadedManga/loadChapters 不参加这一串行协调，也没有代次或取消后的提交检查。旧加载可取得删除前的列表，随后在大小扫描/数据库查询等 await 处挂起；删除及通知刷新提交新列表后，旧加载仍无条件写回，从而暂时甚至持续重新显示已删项目，直到下一次有效刷新。总览还把不同时点的 manga/size/migration 三次查询一起提交，可能显示旧项目和新总大小。

依赖证据：[DownloadManager.swift:407](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Downloads/DownloadManager.swift:407>) 的文件/元数据扫描有多处 await；其 cacheRevision 仅防旧结果写缓存，最后仍返回本次 downloadedManga；[DownloadManager.swift:545](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Downloads/DownloadManager.swift:545>) 同样在逐章大小计算处挂起。ViewModel 没有校验这些结果对应的请求仍最新。

建议将初次加载、手动刷新、删除恢复和通知刷新纳入同一个版本化提交入口；提交前校验任务取消及请求代次。loadHistory 也有独立快照覆盖增量历史的同类残余，尚未做设备时序验证。

## 现有修改的有效改进

- 自动备份：间隔变化会重新 schedule，enabled 变化也会重排计划。
- 备份页：metadata 任务已 cancel + generation + URL 成员校验；删除根据 manager 成功结果移除 UI；删除入口不再强解包旧 index。
- 分类/过滤组删除：await 前固定标题，完成后按身份移除，避免 offset 漂移；普通分类新增已在保存失败时提前返回；过滤组新建重复 updateCategories 通知已去掉。
- 词典：删除按 path 定位，推荐词典 Safari sheet 关闭会清空 URL；词典体积扫描已有 detached 路径。
- 下载：两层 ViewModel 都增加 pending 合并，不再直接丢掉刷新中的新请求；删除失败触发 reload；来源 section 用 sourceId 作为身份，避免同显示名来源冲突。这些改进不等于 S3/S10 已解决。
- 跟踪：logout 失败会 return；增强跟踪支持 Suwayomi；某本 search 为空不再终止整批。S4 仍独立存在。
- 日志：导出失败不会分享 nil URL；读取采用原子 snapshotAndStream，订阅 Task 弱持有控制器且 deinit 取消；追加使用 textStorage 并设置条数上限，未发现原先的长期强持有循环。
- 系统批量翻译：configurationCreated 已纳入锁保护；finishRun 会重唤醒遗漏的 pending；超时分支先 invalidate，再等待 task group 完成。代码注释已明确 cooperative timeout，不再称硬超时。

## 残余风险与未升级为确定缺陷的事项

1. [DictionaryVocabListView.swift:156](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Dictionaries/DictionaryVocabListView.swift:156>) 的导出按钮同步遍历全部词条、JSON encode 并 atomic 写文件，随后才展示分享页。主线程存在与词库规模相关的阻塞风险；没有大词库实机耗时数据，不给出毫秒或卡顿阈值。建议将序列化与文件写入移出 UI actor，并反馈失败。
2. [DictionaryVocabDetailsView.swift:192](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Dictionaries/DictionaryVocabDetailsView.swift:192>) 的 task 内同步查询/构建定义内容可能受词典规模影响；网络返回后没有明确取消检查。页面实体固定，未把它夸大为已确认的跨词条串页。
3. [LogViewController.swift:99](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/LogViewController.swift:99>) 清 UI 与异步 store.clear 不在同一代次，旧 snapshot/stream 缓冲也没有清除事件；存在清空后旧内容回填的时序风险。原子订阅解决的是 snapshot 与订阅之间丢日志，不能自动保证清空顺序。未做 UI/actor 调度复现，不计入 S1–S10。
4. [TitleTranslation.swift:692](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/TitleTranslation.swift:692>) 的 45 秒限制依赖 Translation framework 响应取消；结构化 task group 退出仍等待子任务。checked continuation 等待 host/session 的路径没有独立取消处理，不能证明任意系统异常下队列都有限时间退出。未实际复现框架挂起。
5. [BackupsView.swift:295](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Backups/BackupsView.swift:295>) 未在消失时取消 metadata 扫描；现有代次和成员校验已阻止旧页数据错误落入新列表，这里主要是有限后台工作的生命周期/资源风险，不能称永久泄漏。
6. [FilterGroupsView.swift:136](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Categories/FilterGroupsView.swift:136>) 删除过滤组后没有清除 lockedCategories 的同名旧项；以后同名重建可能继承旧锁。实际编辑路径的改名丢锁已列 S1；未调用的 renameGroup 辅助方法不重复计数。
7. [StatsGridView.swift:42](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Insights/StatsGridView.swift:42>) 对选中年份查询使用强解包；若数据变动使该年份消失会崩溃，但当前页面加载时序尚未证明可触发，列防御性风险。
8. SourceLists 的延迟 loading 子任务、多次 reload，以及翻译语言包多次异步状态查询缺少统一代次；本轮未证明稳定的用户可达错误时序。Upscale 模型删除返回/文件失败恢复也需结合 manager 的设备失败注入验证。上述均不作为已复现缺陷。

## 逐文件全文覆盖

下表每项均从第 1 行实际读取到所列 EOF；“无新增确定问题”仅表示本轮范围和证据下没有可确认缺陷，不代表已通过运行测试。路径均为当前仓库中的完整绝对路径。M 表示审查时已有未提交改动，未标 M 为本轮工作树无差异。

| 完整路径 | 全文范围 | 工作树 | 结论 |
|---|---:|:---:|---|
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Backups/AutomaticBackupsView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Backups/AutomaticBackupsView.swift>) | 1–97 / EOF | M | 开关和间隔调度已核对；无新增确定问题。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Backups/BackupContentView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Backups/BackupContentView.swift>) | 1–124 / EOF | — | 备份内容展示/选项路径已核对；无新增确定问题。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Backups/BackupCreateView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Backups/BackupCreateView.swift>) | 1–90 / EOF | — | 创建任务与关闭流程已核对；无新增确定问题。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Backups/BackupsView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Backups/BackupsView.swift>) | 1–343 / EOF | M | 删除成功确认和加载代次已有修复；消失取消列残余。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Categories/CategoriesView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Categories/CategoriesView.swift>) | 1–232 / EOF | M | 新增/删除修复有效，普通改名迁移锁；重排保存失败见 S7。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Categories/FilterGroupCreateView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Categories/FilterGroupCreateView.swift>) | 1–342 / EOF | M | S1 改名丢锁、S8 提前关闭；重复通知已修复。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Categories/FilterGroupsView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Categories/FilterGroupsView.swift>) | 1–174 / EOF | M | S7 重排；删除按身份已修复，旧锁残留列风险。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Dictionaries/DictionaryListView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Dictionaries/DictionaryListView.swift>) | 1–452 / EOF | M | 删除 path 身份、Safari 关闭状态修复有效；无新增确定问题。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Dictionaries/DictionaryVocabDetailsView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Dictionaries/DictionaryVocabDetailsView.swift>) | 1–434 / EOF | — | 查询构建与网络返回取消列性能/生命周期风险。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Dictionaries/DictionaryVocabListView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Dictionaries/DictionaryVocabListView.swift>) | 1–249 / EOF | — | 全量同步导出列性能风险；未测耗时。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Dictionaries/FuriganaText.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Dictionaries/FuriganaText.swift>) | 1–314 / EOF | — | 排版/分词计算与视图桥已核对；无新增确定问题。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Downloads/DownloadedMangaView+ViewModel.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Downloads/DownloadedMangaView+ViewModel.swift>) | 1–380 / EOF | M | S2 比较器、S3 历史线程、S10 独立加载；后台 pending/删除恢复已有修复。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Downloads/DownloadedMangaView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Downloads/DownloadedMangaView.swift>) | 1–314 / EOF | — | 页面任务/章节行/动作全读；相关状态问题在 ViewModel 条目。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Downloads/DownloadsView+ViewModel.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Downloads/DownloadsView+ViewModel.swift>) | 1–214 / EOF | M | S10；pending 合并、失败恢复、sourceId 分组有效。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Downloads/DownloadsView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Downloads/DownloadsView.swift>) | 1–185 / EOF | M | section 身份修复有效；初次/刷新触发对应 S10。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Insights/HeatmapView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Insights/HeatmapView.swift>) | 1–181 / EOF | — | 日期/网格/显示逻辑全读；无新增确定问题。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Insights/InsightPlatterView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Insights/InsightPlatterView.swift>) | 1–24 / EOF | — | 静态容器；无新增确定问题。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Insights/InsightsView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Insights/InsightsView.swift>) | 1–167 / EOF | — | 统计加载与图表组合全读；无新增确定问题。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Insights/StatsGridView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Insights/StatsGridView.swift>) | 1–342 / EOF | — | 年份强解包列防御性风险，未证明当前可达。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Insights/YearlyMonthChartView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Insights/YearlyMonthChartView.swift>) | 1–118 / EOF | — | 月度图表数据/选择全读；无新增确定问题。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/LogViewController.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/LogViewController.swift>) | 1–106 / EOF | M | 生命周期、原子订阅、追加/条数上限修复有效；clear 时序列风险。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/SettingSearchResult.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/SettingSearchResult.swift>) | 1–27 / EOF | — | 搜索结果数据类型全读；无新增确定问题。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Settings.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/Settings.swift>) | 1–985 / EOF | — | 全部设置组、依赖、通知和动作定义全读；动作缺陷见 SettingsView。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/SettingsAboutView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/SettingsAboutView.swift>) | 1–54 / EOF | — | 关于页面与外链全读；无新增确定问题。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/SettingsTrackingView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/SettingsTrackingView.swift>) | 1–349 / EOF | M | S4；logout 失败、Suwayomi、空搜索修复有效。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/SettingsView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/SettingsView.swift>) | 1–754 / EOF | M | S6；设置搜索、页面路由、缓存和通知路径全读；日志导出错误处理有效。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/SourceListsView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/SourceListsView.swift>) | 1–213 / EOF | — | 添加/刷新/删除与延迟 loading 全读；多任务时序列待验证风险。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/TapZonesSelectView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/TapZonesSelectView.swift>) | 1–192 / EOF | — | 几何、点按分区和保存全读；无新增确定问题。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/TitleTranslation.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/TitleTranslation.swift>) | 1–1618 / EOF | M | S5/S9；store、API、两类系统桥、自动队列、badge、语言下载及设置全读；批量桥已有修复，取消/超时列残余。 |
| [/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/UpscaleModelListView.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Features/Settings/UpscaleModelListView.swift>) | 1–187 / EOF | — | 导入/下载/删除与通知全读；文件删除失败恢复待设备注入验证。 |

## 验证边界与快照

- 所有 30 个文件在最终核对时的 SHA-256 均与阅读阶段采样相同；范围内仍为上述 13 个修改文件。此结论仅限 Settings，不表示其他 Bot 的全仓并发工作停止。
- 原有工作树包含大量范围外修改及其他审查报告；本轮没有把它们恢复、覆盖、暂存或提交。
- 已完成静态全文审查、依赖调用链小段核对、现有 diff 全量核对，以及排序器纯逻辑反例检查。
- 环境中 `swift` 与 `xcodebuild` 均不可用。**未编译、未运行 XCTest、未执行 iOS UI/并发检测或 Translation framework 真机测试**；不得把本文当作构建通过或竞态设备复现证明。
- 建议后续针对 S1–S10 分别补充稳定 ID/锁迁移、比较器传递性、后台历史通知、增强跟踪逆序完成、清译名 epoch、数据库保存失败注入、编辑失败保留及下载逆序完成回归。性能项应使用大词库/长日志在设备上测量后再判断优先级。
