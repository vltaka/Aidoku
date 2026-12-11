# Settings / Updates 最终全文审查（协助4，W91 收口）

## 范围、方法与归属

- 按当前工作树逐文件全文阅读 `Aidoku/Features/Settings` 的 30 个 Swift 文件和 `Aidoku/Features/Updates` 的 2 个 Swift 文件，共 **32 文件、9,577 行**。行数包含注释和空行，以末尾换行不额外计空行的方式统计。
- 对长文件分段读取；对通知线程、更新分页、分类锁定和下载章节模型另读调用方/数据库实现。依赖文件只用于核实本报告的发现，不计入这 32 文件覆盖数量。
- 这是只读审查：本轮生产代码修复 **0**，测试代码修复 **0**，仅新增本报告；没有提交或推送。工作树已有其他协作者的修改，下面提及的现有防护不归为本轮修复。
- 本轮开始与报告生成前，对这 32 个源文件比较 SHA-256，**32/32 一致**；因此逐文件结论对应同一份已读内容。覆盖表给出真实相对路径和实际行数。
- W86 收口复核：重新读取报告，并将当前 32 个源文件与全文审查起点的 SHA-256 比较，**仍为 32/32 一致**。没有重复认领其他协作者修改；本报告的全文覆盖和行数仍对应当前工作树。另重读 S3 的当前分页/删除实现及数据库 fetchOffset、实际删除实现，确认问题仍存在。
- W90 再次收口：先读已有报告，再枚举当前 Settings/Updates Swift 清单并核对全文审查基线；仍为 Settings 30、Updates 2、9,577 行，32 项逐文件记录无遗漏，32/32 源文件 SHA-256 未变化。保留已有覆盖结论和其他协作者的源代码修改，本次仅补充此复核记录。
- W91 最终核对：当前目录枚举仍为 32 个 Swift 文件，相比逐文件读至 EOF 的基线无新增、删除或内容变化（SHA-256 32/32 一致）。已读全文覆盖因此仍适用于当前文件；本次不将哈希检查冒充重新阅读全文。报告已经在 W83 落盘，W86/W90 正式返回；本次保留正文并正式交付最终版本。
- “未发现新增确定问题”仅表示本次静态阅读没有形成足够证据的缺陷，不表示保证不存在缺陷。候选风险和已证实的逻辑问题分开列示。

## 已确认的未修复问题

以下均未改代码；优先级为本次静态审查建议，尚未经过 iOS 运行复现。

### S1 · P2：重命名已锁定过滤组后，新名称不再匹配锁定设置

位置：[FilterGroupCreateView.swift:277](Aidoku/Features/Settings/Categories/FilterGroupCreateView.swift#L277)。

编辑过滤组直接修改 `category.title` 并保存（277–289 行），但没有将 `AppSettings.library.lockedCategories` 中的旧标题迁移到新标题。锁定选择器确实包含过滤组，见 [SettingsView.swift:349](Aidoku/Features/Settings/SettingsView.swift#L349)；实际锁定判断按当前标题做 `contains`，见 [LibraryViewModel.swift:174](Aidoku/Features/Library/LibraryViewModel.swift#L174)。普通分类重命名已有对应迁移，见 [CategoriesView.swift:212](Aidoku/Features/Settings/Categories/CategoriesView.swift#L212)。

触发：启用书库锁定，将过滤组 A 选入锁定列表，再通过编辑页把 A 改名为 B。持久化设置仍含 A，访问 B 时名称匹配失败，失去先前配置的过滤组锁定。此结论针对分类锁定状态的丢失，不推断整个应用身份验证机制均可绕过。

建议：成功保存重命名后同步迁移锁定标题，并按现有机制刷新锁定状态；长期可考虑以稳定标识保存关联设置。

### S2 · P2：下载章节排序比较器可能形成循环顺序

位置：[DownloadedMangaView+ViewModel.swift:60](Aidoku/Features/Settings/Downloads/DownloadedMangaView+ViewModel.swift#L60)。

比较器在双方都有章号时按章号比较，否则在双方都有卷号时按卷号比较，最后才按标题比较。三个合法的模型值即可违反排序要求的传递性：A=(chapter 1, volume 3)、B=(chapter 2, volume 1)、C=(chapter nil, volume 2)。按当前实现得到 `A < B`、`B < C`、`C < A`。模型允许独立的可选章号/卷号，见 [DownloadedMangaInfo.swift:139](Aidoku/Core/Downloads/Models/DownloadedMangaInfo.swift#L139)。

影响：混合章号完整度的数据没有一致的排序关系，结果依赖输入和排序过程；切换升降序也无法消除该契约问题。本次没有证据证明具体 Swift 版本一定崩溃，因此不作崩溃断言。

建议：先为每一项构造统一的排序键，明确缺失章号、卷号的顺序，再以标题或稳定 ID 作最终比较。

### S3 · P2：更新列表删除前页记录后，下一页使用旧 offset 跳过未加载记录

位置：[MangaUpdatesView.swift:137](Aidoku/Features/Updates/MangaUpdatesView.swift#L137)、[MangaUpdatesView.swift:201](Aidoku/Features/Updates/MangaUpdatesView.swift#L201)、[MangaUpdatesView.swift:222](Aidoku/Features/Updates/MangaUpdatesView.swift#L222)。

每次加载固定推进 `offset += 25`，删除已显示项只更新 `entries` 并删除数据库记录，没有重置或校正 offset。数据库查询真实使用 `request.fetchOffset = offset`，见 [CoreDataManager+MangaUpdates.swift:36](Aidoku/Core/Database/CoreDataManager+MangaUpdates.swift#L36)；删除真实缩短查询集合，见该文件 [79 行](Aidoku/Core/Database/CoreDataManager+MangaUpdates.swift#L79)。

可复现序列：准备 60 条更新，加载前 25 条并暂停下一页加载；删除其中含 1 条更新的分组，等数据库删除成功后再滚动加载。剩余集合原第 26 条已移动到索引 24，而下一次仍从 25 开始，所以该条在当前分页会话内被跳过。若删除的分组含多条已加载更新，则可能跳过多条。该问题是显示遗漏，不是那些未加载记录被数据库删除。

建议：采用稳定游标分页，或串行协调加载/删除并在删除成功后重新加载、重新计算分页位置；只减可见行数不足以覆盖并发加载和新增更新。

最小安全修复建议（本轮仅建议，未实施）：保留现有 offset 查询，统一协调加载和删除。删除开始就阻止新的翻页请求，增加请求代次并取消已有 loadingTask；每个加载完成分支（包括空结果分支）在修改任何状态前都核对代次，不能仅依赖当前 199 行的取消检查。让此前查询退出或确保其结果无法提交后，再在后台执行删除，显式返回保存成功/失败，避免 `try? context.save()` 吞错。保存成功后清空分页快照，令 offset=0、reachedEnd=false、hasNoUpdates=false，在仍持有门控时明确加载第一页并一致更新 loadingMore；保存失败则保留原列表/offset，显示错误，再解除门控。多个删除须排队或在忙碌时禁用；只设置 MainActor 或简单 cancel 不足以跨 await 串行化。

此方案修正本页面自身删除导致的偏移失效，代价是删除后回到第一页、滚动位置可能变化。若必须保持已加载范围，可从 0 重载先前窗口再替换快照，但实现和错误回滚更复杂。它并不同时解决外部后台插入/删除造成的分页漂移；若要覆盖持续变动的数据库，应另做以日期加稳定唯一标识排序的游标/快照方案，单一日期游标不足以处理同时间记录。

建议原生验收：60 条数据首屏删除单条分组后完整遍历无漏项；删除含多条的分组；第二页查询挂起期间删除；连续删除；模拟保存失败保留列表且可重试；全部删除后空态和 loadingMore 正确。将查询/保存设置为可控延迟，可验证陈旧加载不会把删除项加回来。

### S4 · P2：下载详情历史通知回调直接修改 MainActor 状态，缺少执行器切换

位置：[DownloadedMangaView+ViewModel.swift:335](Aidoku/Features/Settings/Downloads/DownloadedMangaView+ViewModel.swift#L335)。

ViewModel 标注 `@MainActor`，但三个历史通知的 Combine `sink` 直接读取 `manga` 并写入 `@Published readingHistory`，没有 `receive(on:)` 或 `Task { @MainActor in ... }`。同文件通用通知 324–330 行已有明确切换，历史分支没有。

发出端并不保证 MainActor：[HistoryManager.swift:16](Aidoku/Core/Library/Services/HistoryManager.swift#L16) 的普通异步方法在后台数据库操作后直接 post；[TrackerManager.swift:13](Aidoku/Core/Tracking/TrackerManager.swift#L13) 是独立 actor，其 [482 行](Aidoku/Core/Tracking/TrackerManager.swift#L482) 后直接发送历史通知。NotificationCenter publisher 的同步回调不会因为订阅时位于 MainActor 就自动调度到 MainActor。

影响：追踪器同步等执行路径可以在非 MainActor 执行器上触碰 UI 模型，存在隔离违规、与主线程访问竞争及后台发布 UI 状态的风险。未运行并发诊断，不能声称已观察到特定警告或崩溃；具体编译诊断也受 Swift 版本和严格并发设置影响。

建议：将这些分支的状态操作统一放入 MainActor，捕获好通知值后再进入主执行器，并保留弱引用。

### S5 · P2：清除全部译名不能阻止已经发出的翻译结果重新写回

位置：[TitleTranslation.swift:284](Aidoku/Features/Settings/TitleTranslation.swift#L284)、[TitleTranslation.swift:379](Aidoku/Features/Settings/TitleTranslation.swift#L379)、[TitleTranslation.swift:1046](Aidoku/Features/Settings/TitleTranslation.swift#L1046)。

设置页的“清除全部译名”直接调用 `clearAll()`，见 [1583 行](Aidoku/Features/Settings/TitleTranslation.swift#L1583)。清除仅删除字典和 UserDefaults，没有取消在途请求或增加失效代次。普通翻译的完成回调以及系统翻译波次的回调，在 `await` 返回后仍无条件写回成功译名；手动请求还会重新设置手动显示标记。

触发：启动耗时翻译，在结果返回前确认清除全部译名，然后让先前请求成功完成。已清空的译名库再次出现结果，并可能被后续持久化。证据足以确认陈旧结果回填，不将此描述成任意外部数据损坏。

建议：清除时递增 generation，并在各完成路径核对请求启动时的代次；取消任务可作为优化，但不能替代写回前的失效校验。

## 逐文件全文覆盖清单

下表所有文件均全文读完；“现有防护”是读取到的当前实现，并非本轮新增。

| # | 实际路径 | 行数 | 逐文件结论、修复与未修风险 |
| --- | --- | ---: | --- |
| 1 | [Aidoku/Features/Settings/Backups/AutomaticBackupsView.swift](Aidoku/Features/Settings/Backups/AutomaticBackupsView.swift) | 97 | 已读开关、间隔、保留份数 UI；现有实现会在开关及间隔变化时重新调度。未发现新增确定问题；本轮未修复。 |
| 2 | [Aidoku/Features/Settings/Backups/BackupContentView.swift](Aidoku/Features/Settings/Backups/BackupContentView.swift) | 124 | 已读内容展示和恢复入口；恢复直接交给 BackupManager。未发现该 UI 文件内新增确定问题；恢复的数据合并/替换语义属于 Core，不能仅凭入口保证安全，本轮未修改或重新认证整个恢复实现。 |
| 3 | [Aidoku/Features/Settings/Backups/BackupCreateView.swift](Aidoku/Features/Settings/Backups/BackupCreateView.swift) | 90 | 已读选择项及异步创建调用；vocabulary/updates 默认关闭且按当前值传入。未发现新增确定问题；创建/恢复闭环依赖 Core，本轮未修复。 |
| 4 | [Aidoku/Features/Settings/Backups/BackupsView.swift](Aidoku/Features/Settings/Backups/BackupsView.swift) | 343 | 已读导入、列表、详情、删除和任务生命周期；现有详情加载有取消、代次及 URL 存在性检查，删除按实际成功 URL 更新界面。未发现新增确定问题；本轮未修复。 |
| 5 | [Aidoku/Features/Settings/Categories/CategoriesView.swift](Aidoku/Features/Settings/Categories/CategoriesView.swift) | 232 | 已读新增、删除、改名、排序；现有保存成功后才迁移锁定标题。默认分类/排除分类也以名称存储，改名后的联动未在此显式维护，作为待验证配置一致性风险，不计入 S1；本轮未修复。 |
| 6 | [Aidoku/Features/Settings/Categories/FilterGroupCreateView.swift](Aidoku/Features/Settings/Categories/FilterGroupCreateView.swift) | 342 | S1 未修复。另见提交后立即关闭页面、保存失败仅记日志，错误反馈仍需运行验证；未将保留词大小写差异单列为确定功能故障。 |
| 7 | [Aidoku/Features/Settings/Categories/FilterGroupsView.swift](Aidoku/Features/Settings/Categories/FilterGroupsView.swift) | 174 | 已读加载、编辑入口、删除与排序；编辑进入 S1 所在页面。未发现本文件独立新增确定问题；本轮未修复。 |
| 8 | [Aidoku/Features/Settings/Dictionaries/DictionaryListView.swift](Aidoku/Features/Settings/Dictionaries/DictionaryListView.swift) | 452 | 已读导入、大小统计、重排及删除；现有大小统计移到 detached 工作，删除按路径匹配而非旧索引。未发现新增确定问题；实际词典格式、文件访问及导入中断需设备验证，本轮未修复。 |
| 9 | [Aidoku/Features/Settings/Dictionaries/DictionaryVocabDetailsView.swift](Aidoku/Features/Settings/Dictionaries/DictionaryVocabDetailsView.swift) | 434 | 已读生词详情、编辑、翻译及 cloze；现有 UTF-16 范围转换会验证边界和文本相符，不把该路径报成简单越界。未发现新增确定问题；本轮未修复。 |
| 10 | [Aidoku/Features/Settings/Dictionaries/DictionaryVocabListView.swift](Aidoku/Features/Settings/Dictionaries/DictionaryVocabListView.swift) | 249 | 已读加载、增删及导出；JSON 原子写，iPad 分享弹窗设置 sourceView/sourceRect。通知重载交错仅列待运行验证，未确定为故障；本轮未修复。 |
| 11 | [Aidoku/Features/Settings/Dictionaries/FuriganaText.swift](Aidoku/Features/Settings/Dictionaries/FuriganaText.swift) | 314 | 已读 ruby 解析和递归对齐；超长交替汉字/假名输入的耗时及递归深度值得测量，但未确认输入边界或实际退化程度，不计入确定缺陷；本轮未修复。 |
| 12 | [Aidoku/Features/Settings/Downloads/DownloadedMangaView+ViewModel.swift](Aidoku/Features/Settings/Downloads/DownloadedMangaView+ViewModel.swift) | 380 | S2、S4 未修复；已读加载、合并刷新、删除及通知。现有后台刷新合并不能证明初始加载与其他任务完全无交错；差异比较只看 ID/size 的元数据更新遗漏作为候选。 |
| 13 | [Aidoku/Features/Settings/Downloads/DownloadedMangaView.swift](Aidoku/Features/Settings/Downloads/DownloadedMangaView.swift) | 314 | 已读章节展示、排序开关、批量及单项操作；排序/历史风险由 ViewModel 的 S2/S4 引入。未发现本文件独立新增确定问题；本轮未修复。 |
| 14 | [Aidoku/Features/Settings/Downloads/DownloadsView+ViewModel.swift](Aidoku/Features/Settings/Downloads/DownloadsView+ViewModel.swift) | 214 | 已读扫描、总量、选择性刷新与通知；现有 inProgress/pending 合并重复后台更新。初始加载不共享该门控、列表等价比较省略 title/cover，仍是待构造真实触发路径的候选；本轮未修复。 |
| 15 | [Aidoku/Features/Settings/Downloads/DownloadsView.swift](Aidoku/Features/Settings/Downloads/DownloadsView.swift) | 185 | 已读分组、删除和迁移提示；未发现新增确定问题。后台任务结果时序及导航保持需设备验证；本轮未修复。 |
| 16 | [Aidoku/Features/Settings/Insights/HeatmapView.swift](Aidoku/Features/Settings/Insights/HeatmapView.swift) | 181 | 已读日期布局、颜色及提示；未发现新增确定问题。跨时区、日历和无记录展示未运行；本轮未修复。 |
| 17 | [Aidoku/Features/Settings/Insights/InsightPlatterView.swift](Aidoku/Features/Settings/Insights/InsightPlatterView.swift) | 24 | 已读完整容器样式；未发现新增确定问题；本轮未修复。 |
| 18 | [Aidoku/Features/Settings/Insights/InsightsView.swift](Aidoku/Features/Settings/Insights/InsightsView.swift) | 167 | 已读异步统计、热图和网格布局；未发现新增确定问题。数据更新后所选年份是否仍存在属于下述网格边界候选；本轮未修复。 |
| 19 | [Aidoku/Features/Settings/Insights/StatsGridView.swift](Aidoku/Features/Settings/Insights/StatsGridView.swift) | 342 | 已读展开、年份选择及统计布局；selectedChartYear 查找强解包在数据替换移除年份时脆弱，当前未证明可达序列。固定三项索引经 InsightsData 构造器核对为恒定三项，不报成当前越界；本轮未修复。 |
| 20 | [Aidoku/Features/Settings/Insights/YearlyMonthChartView.swift](Aidoku/Features/Settings/Insights/YearlyMonthChartView.swift) | 118 | 已读月份柱图、标记和显示逻辑；未发现新增确定问题，系统 Charts 和布局需设备验证；本轮未修复。 |
| 21 | [Aidoku/Features/Settings/LogViewController.swift](Aidoku/Features/Settings/LogViewController.swift) | 106 | 已读日志快照/流、清空、滚动及取消；现有 snapshotAndStream 避免分别读取/订阅的缺口，并限制 UI 缓存。清空与在途流的边界仅列候选，未确认实际回填；本轮未修复。 |
| 22 | [Aidoku/Features/Settings/SettingSearchResult.swift](Aidoku/Features/Settings/SettingSearchResult.swift) | 27 | 已读搜索结果模型及 Hashable；未发现新增确定问题；本轮未修复。 |
| 23 | [Aidoku/Features/Settings/Settings.swift](Aidoku/Features/Settings/Settings.swift) | 985 | 已读所有设置注册、平台版本条件及依赖表达式；未发现新增确定问题。Setting 控件的表达式解析和系统设置效果不由该注册表独立证明；本轮未修复。 |
| 24 | [Aidoku/Features/Settings/SettingsAboutView.swift](Aidoku/Features/Settings/SettingsAboutView.swift) | 54 | 已读版本、构建信息和关于页入口；未发现新增确定问题；本轮未修复。 |
| 25 | [Aidoku/Features/Settings/SettingsTrackingView.swift](Aidoku/Features/Settings/SettingsTrackingView.swift) | 349 | 已读登录、重登、退出及增强追踪源加载；现有通知回调有显式 MainActor 切换。OAuth 展示、退出与同步并发需真实服务/设备验证，未形成新增确定问题；本轮未修复。 |
| 26 | [Aidoku/Features/Settings/SettingsView.swift](Aidoku/Features/Settings/SettingsView.swift) | 754 | 已读导航、自定义设置、搜索及高级清理动作；S1 的锁定选择器包含过滤组。根级与子级搜索的大小写处理存在差异，列低优先级一致性改进；未扩大为严重缺陷，本轮未修复。 |
| 27 | [Aidoku/Features/Settings/SourceListsView.swift](Aidoku/Features/Settings/SourceListsView.swift) | 213 | 已读源列表加载、增删、异步更新流；重叠加载无代次隔离是候选时序风险，仍依赖 SourceManager 流的生命周期契约验证；本轮未修复。 |
| 28 | [Aidoku/Features/Settings/TapZonesSelectView.swift](Aidoku/Features/Settings/TapZonesSelectView.swift) | 192 | 已读预置区域选择、卡片和遮罩绘制；未发现新增确定问题，横竖屏和辅助功能表现未运行；本轮未修复。 |
| 29 | [Aidoku/Features/Settings/TitleTranslation.swift](Aidoku/Features/Settings/TitleTranslation.swift) | 1618 | S5 未修复；已读存储、各翻译引擎、队列、系统 bridge、语言包和设置页。共享 bridge 的并发隔离、下载状态发布线程和清空后 queued 去重语义仍需专项验证。代码已说明系统超时为协作式，不将 taskGroup 等待直接误报成硬超时实现缺陷。 |
| 30 | [Aidoku/Features/Settings/UpscaleModelListView.swift](Aidoku/Features/Settings/UpscaleModelListView.swift) | 187 | 已读模型加载、下载、选择与删除；未形成新增确定问题。先更新 UI 再异步删除的错误反馈依赖 ModelManager 契约，需运行验证；本轮未修复。 |
| 31 | [Aidoku/Features/Updates/MangaUpdateItemView.swift](Aidoku/Features/Updates/MangaUpdateItemView.swift) | 63 | 已读封面、标题、章节摘要及已查看状态；未发现新增确定问题，所显示数据依赖列表加载；本轮未修复。 |
| 32 | [Aidoku/Features/Updates/MangaUpdatesView.swift](Aidoku/Features/Updates/MangaUpdatesView.swift) | 253 | S3 未修复；已读分页、分组、查看状态及删除。compactMap 后按过滤数量判定结束，在存在孤儿更新时可能提前结束，但本轮未证明该数据库状态可达，作为条件性风险；本轮未修复。 |

## 验证、边界与建议复核

- 已执行：32 文件全文静态阅读；依赖交叉核实；32 文件的行数与 SHA-256 前后比对；报告覆盖清单及本地链接检查。章节排序循环和分页跳项另以简化数据演算核对，演算不是 Swift 原生测试。
- 环境无可用 Xcode/Swift 原生构建链，未安装工具链；**未编译、未运行 XCTest、未运行 iOS 模拟器/真机、未执行 Thread Sanitizer 或 Swift 并发运行时检查**。不能据此声明构建通过或问题已在设备复现。
- 没有对本轮范围之外整个 Core 重新审查，也没有把旧 Core 审查发现自动计作当前未修缺陷。备份选择性恢复的历史问题不在本报告中认定为当前仍存在或已经修复。
- 后续验证可直接对应 S1–S5：改名后检查锁定；混合章号/卷号检查排序；60 条更新删除前页后遍历所有页；追踪同步期间观察下载历史并启用并发诊断；延迟翻译结果并在中途执行清空。
- 覆盖结论：**Settings 30/30，Updates 2/2；合计 32/32、9,577 行。五项未修复静态发现；本轮代码修复为零。**
