# W65 剩余范围静态审查 — 协助1整合报告

当前全仓正式全文覆盖为 **476/476，缺口0**，完整逐路径来源表见文末“主审当前全仓正式覆盖表”。下列W65/W103和20:31快照均保留为历史记录；覆盖完成不代表已确认问题全部修完，也不代表原生编译或性能验证通过。

状态：76/76个目标Swift文件的全文静态审查覆盖已整合完成：协助1直接42、协助4报告32、协助5报告2。覆盖完成不等于所有发现已修复，也不等于原生构建或测试通过。

W65整合时覆盖校验：按当时目录递归枚举76个Swift目标，与报告逐文件行比较，报告76行、76唯一文件，缺失0、范围外0、重复0。34个子报告目标的行数曾与整合时快照对应；后续并行修复已改变部分行数，最新全仓路径差集及快照边界见文末W103。路径集合校验不等于Swift语义验证。

基线：`audit/performance-20261209`，HEAD `7e4aff2`。工作树原有大量未提交改动，保留；无提交、推送或回退。审查对象是当前工作树，而非仅HEAD。范围共76个Swift文件；本Bot直接完成42文件全文静态阅读，另外34文件已依据落盘子报告整合：Features/Settings 30与Updates 2由协助4全文审查，AppDelegate及SettingView 2由协助5全文审查。本Bot已全文读取两份子报告并核对路径去重及范围差集；不把子审查冒称为本Bot亲自全文阅读。早期大段read被工具中部裁剪的区域，在本轮使用小段read补读；下列“全文”不以glob/grep或裁剪片段替代。

## 本轮确认并修复（协助1直接改动）

1. `App/Common/Settings/WebView.swift`：SwiftUI重建值类型时Coordinator保存旧parent，cookie变化从parent中新构造而未显示的WKWebView读取；异步读取也可能在拆卸或较新读取完成后写回。改为保存makeUIView返回实例的弱引用、update刷新parent，集中refreshTask取消前次，在每次await后检查取消/观察状态；拆卸取消并注销观察者、清空navigationDelegate。
2. `Features/Dictionary/Popup/PopupWebView.swift` ImageHandler：withMediaFile返回的是外部字典缓存的非拥有Data，原实现捕获进新Task，可在字典替换或WKURLSchemeTask停止后回调。现在在同步回调内显式Data(bytes:count:)复制，主actor同步交付response/data/finish，无延迟回调。
3. 同文件AudioHandler：原任务ID集合完成后不移除，stop也未取消网络。改为主actor持有实际Task，取消时移除并cancel；开始/恢复检查取消，完成路径defer清理。
4. 同文件getEntries：JS请求的start/count直接构造range，可负数、越界或加法溢出；异步渲染与lookupRedirect交错也能让旧entryCount请求超出新entries。entryBatch检查起点/数量，并先用剩余长度截断再加，返回空或有效子数组。
5. `Features/Dictionary/Overlay/DictionaryOverlayButton.swift`：OCR hit按Swift Character计数，TextKit旧循环按UTF-16码元计数，补充平面汉字/组合字符会错配后续点击；被裁剪的glyph也未消费源hit。现在按Character迭代，使用NSRange转换，源hit在glyph裁剪前前进。
6. `Features/Dictionary/Popup/PopupView.swift`：fullWidth横坐标漏availableFrame.minX；竖向/fullWidth高度未受可用区域限制，狭小区域可算出负宽高。修正坐标，并把宽高限制在非负可用尺寸内。

## 专用回归及验证边界

新增 `AidokuTests/DictionaryPopupRegressionTests.swift`：entryBatch负数/边界/Int.max及正常切片，图片missing资源同步结束，audio立即停止不回调，非零origin/小容器布局，补充平面汉字后hit映射。
新增 `AidokuTests/SettingsWebViewLifecycleTests.swift`：拆卸后导航/cookie回调不写Binding、重复停止安全。
已只读核对旧 `BlockingTaskTests.swift`、`JSONAnyValueTests.swift`、`DictionaryRegressionTests.swift`；这些不是本轮新增成果。

环境无Swift/Xcode，以上测试未执行，未进行Swift类型检查、构建或真机验证。WKURLSchemeHandler actor协议、同步response交付及字体依赖的glyph回归需要Apple SDK验证。audio回归仅覆盖立即stop情形，不是完整URLSession生命周期测试。

`git diff --check`在此shell输出完整diff而不是通常的纯诊断，不能把它当作可信的原生git whitespace验证。另以 `/tmp/aidoku-w65-assist1-check.cjs` 检查本轮6个直接修改/测试文件的行尾空白、冲突标记和末尾换行：6文件无问题；这仅是文本检查。

## 已完成全文覆盖：Common/Settings（协助1直接5文件；SettingView见App子报告）

| 仓库相对路径 | 实际状态 | 结论 |
|---|---|---|
| Aidoku/App/Common/Settings/LoginShimViewController.swift | 全文15行 | 返回新建anchor，协助5也列为呈现场景候选风险；尚需设备验证，未在此修改 |
| Aidoku/App/Common/Settings/SettingHeaderView.swift | 全文98行 | 图标/AttributedString构造；未确认新增缺陷 |
| Aidoku/App/Common/Settings/SettingView+Environment.swift | 全文51行 | Environment闭包桥接；未确认新增缺陷 |
| Aidoku/App/Common/Settings/UserDefaultsObserver.swift | 全文79行 | 保留既有MainActor通知桥接修改；未确认新缺陷 |
| Aidoku/App/Common/Settings/WebView.swift | 全文，改后119行 | 修复Coordinator真实WebView与异步拆卸生命周期，见上 |

## 已完成全文覆盖：Core/Settings（24文件）

所有文件均按当前实现全文阅读；保留已有行为，不在设置声明层推测消费方的性能或校验缺陷。

| 仓库相对路径 | 状态与结论 |
|---|---|
| Aidoku/Core/Settings/AppSettings.swift | 全文43行；默认值注册未确认新增缺陷 |
| Aidoku/Core/Settings/Appearance/AppearanceSettings.swift | 全文47行；keys与默认声明对应 |
| Aidoku/Core/Settings/Appearance/Layout.swift | 全文36行；枚举映射未确认新增缺陷 |
| Aidoku/Core/Settings/Backups/BackupsSettings.swift | 全文54行；备份选项注册对应 |
| Aidoku/Core/Settings/Browse/BrowseSettings.swift | 全文29行；未确认新增缺陷 |
| Aidoku/Core/Settings/Dictionary/DictionarySettings.swift | 全文67行；系统版本前置条件/OCR语言门控核查 |
| Aidoku/Core/Settings/Dictionary/DisplayMode.swift | 全文20行；枚举映射核查 |
| Aidoku/Core/Settings/Dictionary/LookupGesture.swift | 全文20行；枚举映射核查 |
| Aidoku/Core/Settings/Dictionary/UpdateInterval.swift | 全文35行；间隔映射核查 |
| Aidoku/Core/Settings/Downloads/DownloadsSettings.swift | 全文25行；未确认新增缺陷 |
| Aidoku/Core/Settings/Flag/FlagSettings.swift | 全文28行；未确认新增缺陷 |
| Aidoku/Core/Settings/General/GeneralSettings.swift | 全文20行；未确认新增缺陷 |
| Aidoku/Core/Settings/ImageProcessingSettingsKey.swift | 全文19行；keys匹配核查 |
| Aidoku/Core/Settings/Library/LibrarySettings.swift | 全文81行；独立displayMode/row默认值保留 |
| Aidoku/Core/Settings/NotificationName.swift | 全文75行；通知声明核查 |
| Aidoku/Core/Settings/Reader/AutoScrollPosition.swift | 全文20行；未确认新增缺陷 |
| Aidoku/Core/Settings/Reader/MenuTapArea.swift | 全文48行；区域映射核查 |
| Aidoku/Core/Settings/Reader/ReaderSettings.swift | 全文26行；未确认新增缺陷 |
| Aidoku/Core/Settings/Reader/UpscaleQuality.swift | 全文20行；枚举映射核查 |
| Aidoku/Core/Settings/SettingsKey.swift | 全文61行；requires/反序列化/默认值与reset核查 |
| Aidoku/Core/Settings/SettingsValue+Extensions.swift | 全文86行；Optional/RawRepresentable/日期/数组集合编码核查 |
| Aidoku/Core/Settings/SettingsValue.swift | 全文22行；未确认新增缺陷 |
| Aidoku/Core/Settings/TapZone.swift | 全文90行；相对坐标区域声明核查 |
| Aidoku/Core/Settings/Tracking/TrackingSettings.swift | 全文18行；未确认新增缺陷 |

## 已完成全文覆盖：Core/Utilities（7文件）

| 仓库相对路径 | 状态与结论 |
|---|---|
| Aidoku/Core/Utilities/Concurrency/BlockingTask.swift | 全文52行；保留原有DispatchGroup修复；Optional nil由嵌套Optional表达，不据此推断trap；已核对Reader处理器调用位置和现有回归 |
| Aidoku/Core/Utilities/Concurrency/ObjectActorSerialExecutor.swift | 全文26行；CoreData perform承载executor队列；未确认新增缺陷 |
| Aidoku/Core/Utilities/JSONAnyValue.swift | 全文153行；保留既有数值边界/data标记修改，核对旧数值回归；此类型并非完整任意JSON，混合数组会fallback null，不能直接改变兼容语义 |
| Aidoku/Core/Utilities/Reachability.swift | 全文75行；保留MainActor回调修改；cancel前已排到MainActor的更新可能仍交付，列残余而未改并发协议 |
| Aidoku/Core/Utilities/SemanticVersion.swift | 全文45行；数字点分组件补零比较；未承诺完整SemVer预发布规则 |
| Aidoku/Core/Utilities/StringConvertible.swift | 全文29行；String/URL转换核查 |
| Aidoku/Core/Utilities/Unreachable.swift | 全文11行；unsafeBitCast到Never为既有假设；两SourceManager unreachable调用在所排除范围，未擅改逻辑 |

## 已完成全文覆盖：Features/Dictionary（6文件）

| 仓库相对路径 | 状态与结论 |
|---|---|
| Aidoku/Features/Dictionary/Overlay/DictionaryOverlayButton.swift | 全文，改后220行；修复Character/UTF16点击映射 |
| Aidoku/Features/Dictionary/Overlay/DictionaryOverlayController.swift | 全文178行；目标/手势、activeButton弱引用、坐标转化核查，未修改 |
| Aidoku/Features/Dictionary/Overlay/DictionaryOverlayPassthroughView.swift | 全文15行；hitTest穿透核查，未修改 |
| Aidoku/Features/Dictionary/Popup/PopupView.swift | 全文，改后579行；修复尺寸/非零origin布局；词条构造、挖卡/redirect闭包核查 |
| Aidoku/Features/Dictionary/Popup/PopupWebView.swift | 全文，改后600行；修复media所有权/取消、audio清理、JS范围；保留原有wordAddedObserver注销修改 |
| Aidoku/Features/Dictionary/ReaderDictionaryCoordinator.swift | 全文346行；popup子控制器/移除动画/选择高亮路径核查；rotation后popupFrame为初次快照，需真机行为验证，未泛化修改Reader |

## 已完成全文覆盖：Features/Settings与Updates（协助4，32文件）

依据 [协助4完整子报告](AUDIT_COVERAGE_REMAINING_SETTINGS_ASSIST4.md)，W83/W86逐文件全文审查，原始快照32文件共9,577行，审查前后32/32 SHA-256一致。该子审查为只读，生产及测试新增修改均为0。下表保留其发现时状态。后续 [Settings 30文件复核](<AUDIT_SETTINGS_ASSIST2_FINAL.md>) 与 [Updates 2文件复核](<AUDIT_UPDATES_ASSIST4.md>) 均已落盘，不再列为待返；新增发现及各报告自身编号详见原文，最新修复不能由旧快照推断。Dictionaries四文件在此为本轮全文覆盖，不只是承接旧报告。

| 仓库相对路径 | 实际状态 | 子报告结论（发现时快照） |
|---|---|---|
| Aidoku/Features/Settings/Backups/AutomaticBackupsView.swift | 协助4全文97行 | 已读开关、间隔、保留份数 UI；现有实现会在开关及间隔变化时重新调度。未发现新增确定问题；本轮未修复。 |
| Aidoku/Features/Settings/Backups/BackupContentView.swift | 协助4全文124行 | 已读内容展示和恢复入口；恢复直接交给 BackupManager。未发现该 UI 文件内新增确定问题；恢复的数据合并/替换语义属于 Core，不能仅凭入口保证安全，本轮未修改或重新认证整个恢复实现。 |
| Aidoku/Features/Settings/Backups/BackupCreateView.swift | 协助4全文90行 | 已读选择项及异步创建调用；vocabulary/updates 默认关闭且按当前值传入。未发现新增确定问题；创建/恢复闭环依赖 Core，本轮未修复。 |
| Aidoku/Features/Settings/Backups/BackupsView.swift | 协助4全文343行 | 已读导入、列表、详情、删除和任务生命周期；现有详情加载有取消、代次及 URL 存在性检查，删除按实际成功 URL 更新界面。未发现新增确定问题；本轮未修复。 |
| Aidoku/Features/Settings/Categories/CategoriesView.swift | 协助4全文232行 | 已读新增、删除、改名、排序；现有保存成功后才迁移锁定标题。默认分类/排除分类也以名称存储，改名后的联动未在此显式维护，作为待验证配置一致性风险，不计入 S1；本轮未修复。 |
| Aidoku/Features/Settings/Categories/FilterGroupCreateView.swift | 协助4全文342行 | S1 未修复。另见提交后立即关闭页面、保存失败仅记日志，错误反馈仍需运行验证；未将保留词大小写差异单列为确定功能故障。 |
| Aidoku/Features/Settings/Categories/FilterGroupsView.swift | 协助4全文174行 | 已读加载、编辑入口、删除与排序；编辑进入 S1 所在页面。未发现本文件独立新增确定问题；本轮未修复。 |
| Aidoku/Features/Settings/Dictionaries/DictionaryListView.swift | 协助4全文452行 | 已读导入、大小统计、重排及删除；现有大小统计移到 detached 工作，删除按路径匹配而非旧索引。未发现新增确定问题；实际词典格式、文件访问及导入中断需设备验证，本轮未修复。 |
| Aidoku/Features/Settings/Dictionaries/DictionaryVocabDetailsView.swift | 协助4全文434行 | 已读生词详情、编辑、翻译及 cloze；现有 UTF-16 范围转换会验证边界和文本相符，不把该路径报成简单越界。未发现新增确定问题；本轮未修复。 |
| Aidoku/Features/Settings/Dictionaries/DictionaryVocabListView.swift | 协助4全文249行 | 已读加载、增删及导出；JSON 原子写，iPad 分享弹窗设置 sourceView/sourceRect。通知重载交错仅列待运行验证，未确定为故障；本轮未修复。 |
| Aidoku/Features/Settings/Dictionaries/FuriganaText.swift | 协助4全文314行 | 已读 ruby 解析和递归对齐；超长交替汉字/假名输入的耗时及递归深度值得测量，但未确认输入边界或实际退化程度，不计入确定缺陷；本轮未修复。 |
| Aidoku/Features/Settings/Downloads/DownloadedMangaView+ViewModel.swift | 协助4全文380行 | S2、S4 未修复；已读加载、合并刷新、删除及通知。现有后台刷新合并不能证明初始加载与其他任务完全无交错；差异比较只看 ID/size 的元数据更新遗漏作为候选。 |
| Aidoku/Features/Settings/Downloads/DownloadedMangaView.swift | 协助4全文314行 | 已读章节展示、排序开关、批量及单项操作；排序/历史风险由 ViewModel 的 S2/S4 引入。未发现本文件独立新增确定问题；本轮未修复。 |
| Aidoku/Features/Settings/Downloads/DownloadsView+ViewModel.swift | 协助4全文214行 | 已读扫描、总量、选择性刷新与通知；现有 inProgress/pending 合并重复后台更新。初始加载不共享该门控、列表等价比较省略 title/cover，仍是待构造真实触发路径的候选；本轮未修复。 |
| Aidoku/Features/Settings/Downloads/DownloadsView.swift | 协助4全文185行 | 已读分组、删除和迁移提示；未发现新增确定问题。后台任务结果时序及导航保持需设备验证；本轮未修复。 |
| Aidoku/Features/Settings/Insights/HeatmapView.swift | 协助4全文181行 | 已读日期布局、颜色及提示；未发现新增确定问题。跨时区、日历和无记录展示未运行；本轮未修复。 |
| Aidoku/Features/Settings/Insights/InsightPlatterView.swift | 协助4全文24行 | 已读完整容器样式；未发现新增确定问题；本轮未修复。 |
| Aidoku/Features/Settings/Insights/InsightsView.swift | 协助4全文167行 | 已读异步统计、热图和网格布局；未发现新增确定问题。数据更新后所选年份是否仍存在属于下述网格边界候选；本轮未修复。 |
| Aidoku/Features/Settings/Insights/StatsGridView.swift | 协助4全文342行 | 已读展开、年份选择及统计布局；selectedChartYear 查找强解包在数据替换移除年份时脆弱，当前未证明可达序列。固定三项索引经 InsightsData 构造器核对为恒定三项，不报成当前越界；本轮未修复。 |
| Aidoku/Features/Settings/Insights/YearlyMonthChartView.swift | 协助4全文118行 | 已读月份柱图、标记和显示逻辑；未发现新增确定问题，系统 Charts 和布局需设备验证；本轮未修复。 |
| Aidoku/Features/Settings/LogViewController.swift | 协助4全文106行 | 已读日志快照/流、清空、滚动及取消；现有 snapshotAndStream 避免分别读取/订阅的缺口，并限制 UI 缓存。清空与在途流的边界仅列候选，未确认实际回填；本轮未修复。 |
| Aidoku/Features/Settings/SettingSearchResult.swift | 协助4全文27行 | 已读搜索结果模型及 Hashable；未发现新增确定问题；本轮未修复。 |
| Aidoku/Features/Settings/Settings.swift | 协助4全文985行 | 已读所有设置注册、平台版本条件及依赖表达式；未发现新增确定问题。Setting 控件的表达式解析和系统设置效果不由该注册表独立证明；本轮未修复。 |
| Aidoku/Features/Settings/SettingsAboutView.swift | 协助4全文54行 | 已读版本、构建信息和关于页入口；未发现新增确定问题；本轮未修复。 |
| Aidoku/Features/Settings/SettingsTrackingView.swift | 协助4全文349行 | 已读登录、重登、退出及增强追踪源加载；现有通知回调有显式 MainActor 切换。OAuth 展示、退出与同步并发需真实服务/设备验证，未形成新增确定问题；本轮未修复。 |
| Aidoku/Features/Settings/SettingsView.swift | 协助4全文754行 | 已读导航、自定义设置、搜索及高级清理动作；S1 的锁定选择器包含过滤组。根级与子级搜索的大小写处理存在差异，列低优先级一致性改进；未扩大为严重缺陷，本轮未修复。 |
| Aidoku/Features/Settings/SourceListsView.swift | 协助4全文213行 | 已读源列表加载、增删、异步更新流；重叠加载无代次隔离是候选时序风险，仍依赖 SourceManager 流的生命周期契约验证；本轮未修复。 |
| Aidoku/Features/Settings/TapZonesSelectView.swift | 协助4全文192行 | 已读预置区域选择、卡片和遮罩绘制；未发现新增确定问题，横竖屏和辅助功能表现未运行；本轮未修复。 |
| Aidoku/Features/Settings/TitleTranslation.swift | 协助4全文1618行 | S5 未修复；已读存储、各翻译引擎、队列、系统 bridge、语言包和设置页。共享 bridge 的并发隔离、下载状态发布线程和清空后 queued 去重语义仍需专项验证。代码已说明系统超时为协作式，不将 taskGroup 等待直接误报成硬超时实现缺陷。 |
| Aidoku/Features/Settings/UpscaleModelListView.swift | 协助4全文187行 | 已读模型加载、下载、选择与删除；未形成新增确定问题。先更新 UI 再异步删除的错误反馈依赖 ModelManager 契约，需运行验证；本轮未修复。 |
| Aidoku/Features/Updates/MangaUpdateItemView.swift | 协助4全文63行 | 已读封面、标题、章节摘要及已查看状态；未发现新增确定问题，所显示数据依赖列表加载；本轮未修复。 |
| Aidoku/Features/Updates/MangaUpdatesView.swift | 协助4全文253行 | S3 未修复；已读分页、分组、查看状态及删除。compactMap 后按过滤数量判定结束，在存在孤儿更新时可能提前结束，但本轮未证明该数据库状态可达，作为条件性风险；本轮未修复。 |

## 已完成全文覆盖：App两文件（协助5）

依据 [协助5完整子报告](<AUDIT_COVERAGE_REMAINING_APP_ASSIST5.md>) 的最新EOF复核，两文件共2,525行（950＋1,575），替代旧2,473行快照；该子审查未修改生产及测试代码。已有工作树修改不认领为本次子审查新增修复。根目录报告与嵌套副本是相同两路径，只计一次。

| 仓库相对路径 | 实际状态 | 子报告结论 |
|---|---|---|
| Aidoku/App/AppDelegate.swift | 协助5最新全文950行 | 1–950，完整；源迁移失败保护已修，当前风险见最新子报告 |
| Aidoku/App/Common/Settings/SettingView.swift | 协助5最新全文1575行 | 1–1575，完整；缺少token URL的PKCE已拦截，当前风险见最新子报告 |

## 子报告确认发现与修复状态

以下为子报告确认的静态控制流问题。覆盖表是审查快照；各项最新状态如下：

| 编号 | 确认问题 | 本次整合时状态 |
|---|---|---|
| S1 | 过滤组改名没有迁移lockedCategories旧标题，改名后原锁定关联失效 | 子报告未修；a1已安排协助2复核 |
| S2 | 下载章节按双方字段是否齐全切换比较依据，合法A/B/C可形成循环顺序 | 子报告未修；a1已安排协助2复核 |
| S3 | 更新列表删除前页记录后继续使用旧fetchOffset，会跳过未加载记录 | 子报告未修；a1已安排协助4复核 |
| S4 | 下载详情历史通知sink直接写MainActor模型，发送端可位于其他executor | 子报告未修；a1已安排协助2复核 |
| S5 | 清除全部译名不使在途翻译结果失效，完成后可重新写回 | 子报告未修；具体修复由a1统筹 |
| A1 | 源目录迁移moveFiles吞掉移动错误后，AppDelegate仍删除旧目录，失败项可能丢失 | 本轮已修：文件移动改为throws；全部成功才删旧目录；失败保留目录并记录错误，下次启动重试；新增文件迁移测试，原生未验证 |
| A2 | pkce=true且tokenUrl缺失时回落普通callback存储分支，未换token仍显示已登录 | 已修：流程显式分为callback/tokenExchange/invalidPKCE；缺配置启动前失败，回调也不回退；新增纯流程测试，原生未验证 |

候选风险不混入上表：App历史迁移中断重试、损坏待删记录、OAuth取消反馈/PKCE通知契约、空presentation anchor、分类名称关联设置、统计年份替换强解包、下载初始加载交错、源列表重叠加载、Furigana极长输入等，详见两份子报告，均不能据静态候选声称已复现崩溃。

本Bot按a1最新分工只更新本总报告、核对去重差集，不改生产。旧W73/W74、恢复W88/W89及重复W97/W98请求已取消，避免与a1的现行修复/审查任务重复。

## 残余与范围外依赖

- `Core/Dictionary/HoshiReader/LookupEngine.swift`辅助核对当前122行：a1已将withMediaFile改为withExtendedLifetime(bundle)覆盖body，getMediaFile已用Data(bytes:count:)显式复制。本Bot已复读101–121行确认两项落实，依赖风险不再作为未修残留；修改归属a1。
- Reachability注销不撤销已排队的MainActor回调；当前注册者在AppDelegate，实际影响由AppDelegate审查合并判断。
- Popup多层布局在旋转/窗口尺寸变化后需UI验证；本轮仅修可直接计算证明的负尺寸/坐标偏移。
- 本轮没有修改Reader、Browse/Search/Source、Library/Favorites/Manga/Migration、Core/Database/Dictionary/Tracking实现。

## 主审追加快照：423/476（2026-12-11 20:31 Asia/Shanghai）

以下W103清单保留为历史基线，不能再把其395/81或515 Swift当作当前数字。主审正式追加了[Extensions全文报告](<AUDIT_EXTENSIONS_FINAL.md>)的8个生产文件和[Tracking补充报告](<AUDIT_TRACKING_MAIN_SUPPLEMENT.md>)的20个生产文件；这28项均来自原81项差集，按完整路径去重，因此当前正式全文证据为395＋8＋20＝423/476，仍缺53＝Sources 38＋Tracking 15。范围外Browse依赖4项仍不独立加数；其中OAuthTracker已由正式Tracking补证覆盖。

当前测试盘点为44个测试文件＋1个Support，196个Swift Testing宏＋5个XCTest方法，全仓521 Swift。该数字来自2026-12-11T12:31:12.848Z文本扫描，仍有并发修改；源码数量和全文阅读证据不代表编译、原生测试或所有修复均已通过。Sources、Tracking最终修复及Settings/翻译/Updates复核仍在进行，禁止提交推送。

当前Tracking差集15个：TrackerManager；AniListApi、AniListQueries、AniListTracker；BangumiApi、BangumiModels、BangumiTracker；KavitaApi；KomgaApi；MangaBakaModels、MangaBakaTracker；MyAnimeListTracker；ShikimoriApi；SuwayomiApi、SuwayomiTracker。Sources差集仍为下方历史81项表中的1–38项。最终报告交付后还须更新完整476路径状态表。

## W103 全仓 Swift inventory 与逐路径覆盖差集（历史基线）

核对快照：2026-12-11T11:09:35.773Z。仅更新本汇总报告；没有改生产/测试代码，没有提交或推送。生产清单以仓库内 [Aidoku目录](<Aidoku>) 下Swift为口径，测试与Support另算；依赖交叉阅读不进入正式目标覆盖。

| 清点项 | 实际数量 | 口径 |
|---|---:|---|
| 全仓Swift | 515 | 递归glob与Node文件清单逐路径完全一致 |
| 生产Swift | 476 | 395正式目标覆盖＋81正式证据缺口 |
| 正式目标覆盖唯一并集 | 395 | 仅明确逐路径目标全文表；按仓库相对路径去重 |
| 正式目标证据缺口 | 81 | Sources 38、Tracking 35、Extensions 8 |
| 范围外明确EOF声明 | 4 | Browse追加Core依赖4项，单列，不计正式目标覆盖 |
| 接纳上述EOF声明的拓展并集 | 399 | 仅供对照：399＋77＝476；不是正式395口径 |
| 拓展口径仍缺逐路径全文证据 | 77 | Sources 35、Tracking 34、Extensions 8 |
| 测试Swift | 38 | 不计生产分母 |
| Support Swift | 1 | 不计测试文件数或生产分母 |
| 其他Swift | 0 | 上述分类之外 |

### 来源报告与去重规则

| 编号 | 落盘来源 | 抽取目标生产路径数 | 归属及重叠 |
|---|---|---:|---|
| R01 | [AUDIT_COVERAGE_ASSIST1.md](<AUDIT_COVERAGE_ASSIST1.md>) | 82 | Common（非Settings）、Navigation、Root、SceneDelegate及Extensions目标 |
| R02 | [AUDIT_COVERAGE_FEATURES_ASSIST3.md](<AUDIT_COVERAGE_FEATURES_ASSIST3.md>) | 29 | Library/Favorites/Manga/Migration；Vocab无Swift |
| R03 | [AUDIT_COVERAGE_READER_ASSIST1.md](<Aidoku/AUDIT_COVERAGE_READER_ASSIST1.md>) | 50 | Reader全部 |
| R04 | [AUDIT_COVERAGE_BROWSE_SOURCE_ASSIST2.md](<AUDIT_COVERAGE_BROWSE_SOURCE_ASSIST2.md>) | 68 | Browse 15、Search 3、Source 50；只取目标表 |
| R05 | [AUDIT_COVERAGE_REMAINING_ASSIST2.md](<AUDIT_COVERAGE_REMAINING_ASSIST2.md>) | 55 | Library 25、Backup 14、Downloads 7、Logging 5、Upscaling 4 |
| R06 | [AUDIT_COVERAGE_REMAINING_ASSIST1.md](<AUDIT_COVERAGE_REMAINING_ASSIST1.md>) | 76 | 原W65目标表；本附录只复核其集合，保持原审查细节 |
| R07 | [AUDIT_COVERAGE_REMAINING_SETTINGS_ASSIST4.md](<AUDIT_COVERAGE_REMAINING_SETTINGS_ASSIST4.md>) | 32 | Settings 30、Updates 2；与R06重叠 |
| R08 | [AUDIT_COVERAGE_REMAINING_APP_ASSIST5.md](<AUDIT_COVERAGE_REMAINING_APP_ASSIST5.md>) | 2 | AppDelegate、SettingView；与R06重叠 |
| R08副本 | [AUDIT_COVERAGE_REMAINING_APP_ASSIST5.md](<Aidoku/AUDIT_COVERAGE_REMAINING_APP_ASSIST5.md>) | 2 | R08相同内容副本，不增加覆盖 |
| R09 | [AUDIT_SETTINGS_ASSIST2_FINAL.md](<AUDIT_SETTINGS_ASSIST2_FINAL.md>) | 30 | Settings新复核；与R06/R07重叠 |
| R10 | [AUDIT_UPDATES_ASSIST4.md](<AUDIT_UPDATES_ASSIST4.md>) | 2 | Updates新复核；与R06/R07重叠 |
| R11 | [AUDIT_CORE_ASSIST4.md](<AUDIT_CORE_ASSIST4.md>) | 55 | 与R05同一55个路径 |
| R12 | [aidoku-review-assist1.md](</tmp/aidoku-review-assist1.md>) | 40 | W30：Dictionary 12、Dictionaries 4、History 4、HistoryManager 1、Database 19；净新增35 |

按互斥主目标相加：82＋29＋50＋68＋55＋76＝360；W30旧报告40项中的Dictionaries 4项及HistoryManager 1项已在新报告覆盖，净增35，正式并集395。R07/R08是R06子集；R09/R10与其重叠；R11与R05重叠；App副本不重复加数。Browse追加7条中有2条既有Source目标、4条范围外Core全文声明、1条测试，不能再加7个生产覆盖。

路径处理：完整绝对路径去掉仓库根；相对路径统一至仓库根；去掉行号/锚点；W30简称仅按报告明确的分节根展开。476个生产路径均存在；抽取全文表的无效/不存在路径为0。仅出现调用名、缺陷行号、定点读取、grep命中或模块范围声明，不展开成目录全文覆盖。

已核对 [PERFORMANCE_AUDIT.md](<PERFORMANCE_AUDIT.md>) 与 [旧Core/Tracking/Sources报告](</tmp/aidoku-review-assist2.md>)；前者为总述，后者有历史范围及修复/调用结论，但缺逐路径全文清单，均不据其模块声明填满剩余Sources/Tracking/Extensions。[测试接口报告](<AUDIT_TEST_INTERFACES_ASSIST3.md>) 只用于测试清点，测试涉及某生产类型不能替代该生产文件全文证据。

Settings 32、App 2及Browse/Search/Source 68目标报告均已落盘并核对；最新Settings 30及Updates 2复核同样已落盘。此处没有仍在等待返回的目标覆盖子报告。原报告S1–S5与后续Settings的S1–S10、Updates的U1–U5分属不同编号体系，不能据旧表推断新增发现已全部修复。

### 范围外及依赖全文声明（4生产＋1测试）

| 路径 | 来源 | 正式覆盖处理 |
|---|---|---|
| [Aidoku/Core/Sources/BuiltIn/Local/LocalFileDataManager.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalFileDataManager.swift>) | [Browse追加EOF声明:172](<AUDIT_COVERAGE_BROWSE_SOURCE_ASSIST2.md#L172>) | X01：范围外；正式缺口81中保留，拓展77中排除 |
| [Aidoku/Core/Sources/BuiltIn/Local/LocalModels.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalModels.swift>) | [Browse追加EOF声明:171](<AUDIT_COVERAGE_BROWSE_SOURCE_ASSIST2.md#L171>) | X01：范围外；正式缺口81中保留，拓展77中排除 |
| [Aidoku/Core/Sources/SourceStore.swift](<Aidoku/Core/Sources/SourceStore.swift>) | [Browse追加EOF声明:174](<AUDIT_COVERAGE_BROWSE_SOURCE_ASSIST2.md#L174>) | X01：范围外；正式缺口81中保留，拓展77中排除 |
| [Aidoku/Core/Tracking/OAuthTracker.swift](<Aidoku/Core/Tracking/OAuthTracker.swift>) | [Browse追加EOF声明:175](<AUDIT_COVERAGE_BROWSE_SOURCE_ASSIST2.md#L175>) | X01：范围外；正式缺口81中保留，拓展77中排除 |
| [AidokuTests/SourceWebsiteURLTests.swift](<AidokuTests/SourceWebsiteURLTests.swift>) | [Browse追加EOF声明:173](<AUDIT_COVERAGE_BROWSE_SOURCE_ASSIST2.md#L173>) | 测试，单列；生产覆盖增量0 |

Browse报告明确 [Aidoku/Core/Sources/BuiltIn/Local/LocalFileManager.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalFileManager.swift>) 只读调用链片段，[Aidoku/Core/Sources/BuiltIn/Local/LocalFileNameParser.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalFileNameParser.swift>) 的历史输出曾裁剪，均留在缺口。App报告中的FileManager、Dictionary等依赖定点读取，以及Updates/Settings的依赖检查，也不据此新增正式全文覆盖。

### 生产目录汇总

| 目录范围 | inventory | 正式目标覆盖 | 正式缺口 |
|---|---:|---:|---:|
| Aidoku/App | 62 | 62 | 0 |
| Aidoku/Core/Backup | 14 | 14 | 0 |
| Aidoku/Core/Database | 19 | 19 | 0 |
| Aidoku/Core/Dictionary | 12 | 12 | 0 |
| Aidoku/Core/Downloads | 7 | 7 | 0 |
| Aidoku/Core/Library | 25 | 25 | 0 |
| Aidoku/Core/Logging | 5 | 5 | 0 |
| Aidoku/Core/Settings | 24 | 24 | 0 |
| Aidoku/Core/Sources | 38 | 0 | 38 |
| Aidoku/Core/Tracking | 35 | 0 | 35 |
| Aidoku/Core/Upscaling | 4 | 4 | 0 |
| Aidoku/Core/Utilities | 7 | 7 | 0 |
| Aidoku/Extensions | 35 | 27 | 8 |
| Aidoku/Features/Browse | 15 | 15 | 0 |
| Aidoku/Features/Dictionary | 6 | 6 | 0 |
| Aidoku/Features/Favorites | 3 | 3 | 0 |
| Aidoku/Features/History | 4 | 4 | 0 |
| Aidoku/Features/Library | 5 | 5 | 0 |
| Aidoku/Features/Manga | 16 | 16 | 0 |
| Aidoku/Features/Migration | 5 | 5 | 0 |
| Aidoku/Features/Reader | 50 | 50 | 0 |
| Aidoku/Features/Search | 3 | 3 | 0 |
| Aidoku/Features/Settings | 30 | 30 | 0 |
| Aidoku/Features/Source | 50 | 50 | 0 |
| Aidoku/Features/Updates | 2 | 2 | 0 |
| 合计 | 476 | 395 | 81 |

Features/Vocab当前没有Swift；Core/History不存在，未创建虚假缺口或覆盖行。

### 正式证据缺口完整清单（81路径）

“缺证据”只表示本次找到的落盘材料不能证明其属于正式逐路径全文目标，不能断言历史上从未有人读过。标记X01的4项另有范围外EOF声明；其余77项也是拓展口径的缺口。

| # | 仓库相对路径 | 证据状态 |
|---:|---|---|
| 1 | [Aidoku/Core/Sources/BuiltIn/CustomSourceConfig.swift](<Aidoku/Core/Sources/BuiltIn/CustomSourceConfig.swift>) | 缺逐路径全文证据 |
| 2 | [Aidoku/Core/Sources/BuiltIn/Kavita/KavitaHelper.swift](<Aidoku/Core/Sources/BuiltIn/Kavita/KavitaHelper.swift>) | 缺逐路径全文证据 |
| 3 | [Aidoku/Core/Sources/BuiltIn/Kavita/KavitaModels.swift](<Aidoku/Core/Sources/BuiltIn/Kavita/KavitaModels.swift>) | 缺逐路径全文证据 |
| 4 | [Aidoku/Core/Sources/BuiltIn/Kavita/KavitaSource.swift](<Aidoku/Core/Sources/BuiltIn/Kavita/KavitaSource.swift>) | 缺逐路径全文证据 |
| 5 | [Aidoku/Core/Sources/BuiltIn/Komga/KomgaHelper.swift](<Aidoku/Core/Sources/BuiltIn/Komga/KomgaHelper.swift>) | 缺逐路径全文证据 |
| 6 | [Aidoku/Core/Sources/BuiltIn/Komga/KomgaModels.swift](<Aidoku/Core/Sources/BuiltIn/Komga/KomgaModels.swift>) | 缺逐路径全文证据 |
| 7 | [Aidoku/Core/Sources/BuiltIn/Komga/KomgaSource.swift](<Aidoku/Core/Sources/BuiltIn/Komga/KomgaSource.swift>) | 缺逐路径全文证据 |
| 8 | [Aidoku/Core/Sources/BuiltIn/Local/LocalFileDataManager.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalFileDataManager.swift>) | X01：范围外EOF声明，正式范围排除 |
| 9 | [Aidoku/Core/Sources/BuiltIn/Local/LocalFileManager.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalFileManager.swift>) | 缺逐路径全文证据 |
| 10 | [Aidoku/Core/Sources/BuiltIn/Local/LocalFileNameParser.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalFileNameParser.swift>) | 缺逐路径全文证据 |
| 11 | [Aidoku/Core/Sources/BuiltIn/Local/LocalModels.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalModels.swift>) | X01：范围外EOF声明，正式范围排除 |
| 12 | [Aidoku/Core/Sources/BuiltIn/Local/LocalSource.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalSource.swift>) | 缺逐路径全文证据 |
| 13 | [Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiHelper.swift](<Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiHelper.swift>) | 缺逐路径全文证据 |
| 14 | [Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiModels.swift](<Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiModels.swift>) | 缺逐路径全文证据 |
| 15 | [Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiSource.swift](<Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiSource.swift>) | 缺逐路径全文证据 |
| 16 | [Aidoku/Core/Sources/Cloudflare/CloudflareHandler.swift](<Aidoku/Core/Sources/Cloudflare/CloudflareHandler.swift>) | 缺逐路径全文证据 |
| 17 | [Aidoku/Core/Sources/Cloudflare/PopupWebViewHandler.swift](<Aidoku/Core/Sources/Cloudflare/PopupWebViewHandler.swift>) | 缺逐路径全文证据 |
| 18 | [Aidoku/Core/Sources/Legacy/KVCObject.swift](<Aidoku/Core/Sources/Legacy/KVCObject.swift>) | 缺逐路径全文证据 |
| 19 | [Aidoku/Core/Sources/Legacy/LegacySource.swift](<Aidoku/Core/Sources/Legacy/LegacySource.swift>) | 缺逐路径全文证据 |
| 20 | [Aidoku/Core/Sources/Legacy/SettingItem.swift](<Aidoku/Core/Sources/Legacy/SettingItem.swift>) | 缺逐路径全文证据 |
| 21 | [Aidoku/Core/Sources/Legacy/Source.swift](<Aidoku/Core/Sources/Legacy/Source.swift>) | 缺逐路径全文证据 |
| 22 | [Aidoku/Core/Sources/Legacy/SourceActor.swift](<Aidoku/Core/Sources/Legacy/SourceActor.swift>) | 缺逐路径全文证据 |
| 23 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmAidoku.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmAidoku.swift>) | 缺逐路径全文证据 |
| 24 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmDefaults.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmDefaults.swift>) | 缺逐路径全文证据 |
| 25 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmHtml.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmHtml.swift>) | 缺逐路径全文证据 |
| 26 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmJson.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmJson.swift>) | 缺逐路径全文证据 |
| 27 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmNet.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmNet.swift>) | 缺逐路径全文证据 |
| 28 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmStd.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmStd.swift>) | 缺逐路径全文证据 |
| 29 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WebView/WebViewViewController.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WebView/WebViewViewController.swift>) | 缺逐路径全文证据 |
| 30 | [Aidoku/Core/Sources/Legacy/Wasm/WasmGlobalStore.swift](<Aidoku/Core/Sources/Legacy/Wasm/WasmGlobalStore.swift>) | 缺逐路径全文证据 |
| 31 | [Aidoku/Core/Sources/Legacy/Wasm/WasmImports.swift](<Aidoku/Core/Sources/Legacy/Wasm/WasmImports.swift>) | 缺逐路径全文证据 |
| 32 | [Aidoku/Core/Sources/SourceInfo.swift](<Aidoku/Core/Sources/SourceInfo.swift>) | 缺逐路径全文证据 |
| 33 | [Aidoku/Core/Sources/SourceLanguage.swift](<Aidoku/Core/Sources/SourceLanguage.swift>) | 缺逐路径全文证据 |
| 34 | [Aidoku/Core/Sources/SourceList/ExternalSourceInfo.swift](<Aidoku/Core/Sources/SourceList/ExternalSourceInfo.swift>) | 缺逐路径全文证据 |
| 35 | [Aidoku/Core/Sources/SourceList/SourceList.swift](<Aidoku/Core/Sources/SourceList/SourceList.swift>) | 缺逐路径全文证据 |
| 36 | [Aidoku/Core/Sources/SourceManager.swift](<Aidoku/Core/Sources/SourceManager.swift>) | 缺逐路径全文证据 |
| 37 | [Aidoku/Core/Sources/SourceStore.swift](<Aidoku/Core/Sources/SourceStore.swift>) | X01：范围外EOF声明，正式范围排除 |
| 38 | [Aidoku/Core/Sources/UserAgentProvider.swift](<Aidoku/Core/Sources/UserAgentProvider.swift>) | 缺逐路径全文证据 |
| 39 | [Aidoku/Core/Tracking/Auth/OAuthClient.swift](<Aidoku/Core/Tracking/Auth/OAuthClient.swift>) | 缺逐路径全文证据 |
| 40 | [Aidoku/Core/Tracking/Auth/OAuthResponse.swift](<Aidoku/Core/Tracking/Auth/OAuthResponse.swift>) | 缺逐路径全文证据 |
| 41 | [Aidoku/Core/Tracking/EnhancedTracker.swift](<Aidoku/Core/Tracking/EnhancedTracker.swift>) | 缺逐路径全文证据 |
| 42 | [Aidoku/Core/Tracking/Models/TrackItem.swift](<Aidoku/Core/Tracking/Models/TrackItem.swift>) | 缺逐路径全文证据 |
| 43 | [Aidoku/Core/Tracking/Models/TrackScoreType.swift](<Aidoku/Core/Tracking/Models/TrackScoreType.swift>) | 缺逐路径全文证据 |
| 44 | [Aidoku/Core/Tracking/Models/TrackSearchItem.swift](<Aidoku/Core/Tracking/Models/TrackSearchItem.swift>) | 缺逐路径全文证据 |
| 45 | [Aidoku/Core/Tracking/Models/TrackState.swift](<Aidoku/Core/Tracking/Models/TrackState.swift>) | 缺逐路径全文证据 |
| 46 | [Aidoku/Core/Tracking/Models/TrackStatus.swift](<Aidoku/Core/Tracking/Models/TrackStatus.swift>) | 缺逐路径全文证据 |
| 47 | [Aidoku/Core/Tracking/Models/TrackUpdate.swift](<Aidoku/Core/Tracking/Models/TrackUpdate.swift>) | 缺逐路径全文证据 |
| 48 | [Aidoku/Core/Tracking/Models/TrackerInfo.swift](<Aidoku/Core/Tracking/Models/TrackerInfo.swift>) | 缺逐路径全文证据 |
| 49 | [Aidoku/Core/Tracking/OAuthTracker.swift](<Aidoku/Core/Tracking/OAuthTracker.swift>) | X01：范围外EOF声明，正式范围排除 |
| 50 | [Aidoku/Core/Tracking/PageTracker.swift](<Aidoku/Core/Tracking/PageTracker.swift>) | 缺逐路径全文证据 |
| 51 | [Aidoku/Core/Tracking/Tracker.swift](<Aidoku/Core/Tracking/Tracker.swift>) | 缺逐路径全文证据 |
| 52 | [Aidoku/Core/Tracking/TrackerManager.swift](<Aidoku/Core/Tracking/TrackerManager.swift>) | 缺逐路径全文证据 |
| 53 | [Aidoku/Core/Tracking/Trackers/anilist/AniListApi.swift](<Aidoku/Core/Tracking/Trackers/anilist/AniListApi.swift>) | 缺逐路径全文证据 |
| 54 | [Aidoku/Core/Tracking/Trackers/anilist/AniListQueries.swift](<Aidoku/Core/Tracking/Trackers/anilist/AniListQueries.swift>) | 缺逐路径全文证据 |
| 55 | [Aidoku/Core/Tracking/Trackers/anilist/AniListTracker.swift](<Aidoku/Core/Tracking/Trackers/anilist/AniListTracker.swift>) | 缺逐路径全文证据 |
| 56 | [Aidoku/Core/Tracking/Trackers/bangumi/BangumiApi.swift](<Aidoku/Core/Tracking/Trackers/bangumi/BangumiApi.swift>) | 缺逐路径全文证据 |
| 57 | [Aidoku/Core/Tracking/Trackers/bangumi/BangumiModels.swift](<Aidoku/Core/Tracking/Trackers/bangumi/BangumiModels.swift>) | 缺逐路径全文证据 |
| 58 | [Aidoku/Core/Tracking/Trackers/bangumi/BangumiTracker.swift](<Aidoku/Core/Tracking/Trackers/bangumi/BangumiTracker.swift>) | 缺逐路径全文证据 |
| 59 | [Aidoku/Core/Tracking/Trackers/kavita/KavitaApi.swift](<Aidoku/Core/Tracking/Trackers/kavita/KavitaApi.swift>) | 缺逐路径全文证据 |
| 60 | [Aidoku/Core/Tracking/Trackers/kavita/KavitaTracker.swift](<Aidoku/Core/Tracking/Trackers/kavita/KavitaTracker.swift>) | 缺逐路径全文证据 |
| 61 | [Aidoku/Core/Tracking/Trackers/komga/KomgaApi.swift](<Aidoku/Core/Tracking/Trackers/komga/KomgaApi.swift>) | 缺逐路径全文证据 |
| 62 | [Aidoku/Core/Tracking/Trackers/komga/KomgaTracker.swift](<Aidoku/Core/Tracking/Trackers/komga/KomgaTracker.swift>) | 缺逐路径全文证据 |
| 63 | [Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaApi.swift](<Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaApi.swift>) | 缺逐路径全文证据 |
| 64 | [Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaModels.swift](<Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaModels.swift>) | 缺逐路径全文证据 |
| 65 | [Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaTracker.swift](<Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaTracker.swift>) | 缺逐路径全文证据 |
| 66 | [Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListApi.swift](<Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListApi.swift>) | 缺逐路径全文证据 |
| 67 | [Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListModels.swift](<Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListModels.swift>) | 缺逐路径全文证据 |
| 68 | [Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListTracker.swift](<Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListTracker.swift>) | 缺逐路径全文证据 |
| 69 | [Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriApi.swift](<Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriApi.swift>) | 缺逐路径全文证据 |
| 70 | [Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriQueries.swift](<Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriQueries.swift>) | 缺逐路径全文证据 |
| 71 | [Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriTracker.swift](<Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriTracker.swift>) | 缺逐路径全文证据 |
| 72 | [Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiApi.swift](<Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiApi.swift>) | 缺逐路径全文证据 |
| 73 | [Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiTracker.swift](<Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiTracker.swift>) | 缺逐路径全文证据 |
| 74 | [Aidoku/Extensions/AidokuRunner/AidokuRunner.swift](<Aidoku/Extensions/AidokuRunner/AidokuRunner.swift>) | 缺逐路径全文证据 |
| 75 | [Aidoku/Extensions/Foundation/Array.swift](<Aidoku/Extensions/Foundation/Array.swift>) | 缺逐路径全文证据 |
| 76 | [Aidoku/Extensions/Foundation/Date.swift](<Aidoku/Extensions/Foundation/Date.swift>) | 缺逐路径全文证据 |
| 77 | [Aidoku/Extensions/Foundation/Dictionary.swift](<Aidoku/Extensions/Foundation/Dictionary.swift>) | 缺逐路径全文证据 |
| 78 | [Aidoku/Extensions/Foundation/FileManager.swift](<Aidoku/Extensions/Foundation/FileManager.swift>) | 缺逐路径全文证据 |
| 79 | [Aidoku/Extensions/Foundation/URL.swift](<Aidoku/Extensions/Foundation/URL.swift>) | 缺逐路径全文证据 |
| 80 | [Aidoku/Extensions/Foundation/URLSession.swift](<Aidoku/Extensions/Foundation/URLSession.swift>) | 缺逐路径全文证据 |
| 81 | [Aidoku/Extensions/UIKit/UIImage.swift](<Aidoku/Extensions/UIKit/UIImage.swift>) | 缺逐路径全文证据 |

### 全部生产 Swift inventory（476路径，唯一）

“目标全文”对应正式395并集；“缺口/X01”共81项。来源编号指向上表报告，表示该报告的全文声明，并不声称协助1在W103重新全文阅读这些Swift源码。

| # | 仓库相对路径 | 正式状态 | 来源编号 |
|---:|---|---|---|
| 1 | [Aidoku/App/AppDelegate.swift](<Aidoku/App/AppDelegate.swift>) | 目标全文 | R06、R08、R08副本 |
| 2 | [Aidoku/App/Common/AsyncDisplayKit/BaseCollectionViewController.swift](<Aidoku/App/Common/AsyncDisplayKit/BaseCollectionViewController.swift>) | 目标全文 | R01 |
| 3 | [Aidoku/App/Common/AsyncDisplayKit/BaseObservingCellNode.swift](<Aidoku/App/Common/AsyncDisplayKit/BaseObservingCellNode.swift>) | 目标全文 | R01 |
| 4 | [Aidoku/App/Common/AsyncDisplayKit/BaseObservingViewController.swift](<Aidoku/App/Common/AsyncDisplayKit/BaseObservingViewController.swift>) | 目标全文 | R01 |
| 5 | [Aidoku/App/Common/AsyncDisplayKit/BaseTableViewController.swift](<Aidoku/App/Common/AsyncDisplayKit/BaseTableViewController.swift>) | 目标全文 | R01 |
| 6 | [Aidoku/App/Common/AsyncDisplayKit/BaseViewController.swift](<Aidoku/App/Common/AsyncDisplayKit/BaseViewController.swift>) | 目标全文 | R01 |
| 7 | [Aidoku/App/Common/Manga/CoverAspectCache.swift](<Aidoku/App/Common/Manga/CoverAspectCache.swift>) | 目标全文 | R01 |
| 8 | [Aidoku/App/Common/Manga/CoverRecovery.swift](<Aidoku/App/Common/Manga/CoverRecovery.swift>) | 目标全文 | R01 |
| 9 | [Aidoku/App/Common/Manga/MangaCollectionViewController.swift](<Aidoku/App/Common/Manga/MangaCollectionViewController.swift>) | 目标全文 | R01 |
| 10 | [Aidoku/App/Common/Manga/OldMangaCollectionViewController.swift](<Aidoku/App/Common/Manga/OldMangaCollectionViewController.swift>) | 目标全文 | R01 |
| 11 | [Aidoku/App/Common/Manga/SwiftUI/MangaCoverView.swift](<Aidoku/App/Common/Manga/SwiftUI/MangaCoverView.swift>) | 目标全文 | R01 |
| 12 | [Aidoku/App/Common/Manga/SwiftUI/MangaGridItem.swift](<Aidoku/App/Common/Manga/SwiftUI/MangaGridItem.swift>) | 目标全文 | R01 |
| 13 | [Aidoku/App/Common/Manga/SwiftUI/MangaWaterfallGridItem.swift](<Aidoku/App/Common/Manga/SwiftUI/MangaWaterfallGridItem.swift>) | 目标全文 | R01 |
| 14 | [Aidoku/App/Common/Manga/UIKit/DoubleBadgeView.swift](<Aidoku/App/Common/Manga/UIKit/DoubleBadgeView.swift>) | 目标全文 | R01 |
| 15 | [Aidoku/App/Common/Manga/UIKit/MangaGridCell.swift](<Aidoku/App/Common/Manga/UIKit/MangaGridCell.swift>) | 目标全文 | R01 |
| 16 | [Aidoku/App/Common/Manga/UIKit/MangaListCell.swift](<Aidoku/App/Common/Manga/UIKit/MangaListCell.swift>) | 目标全文 | R01 |
| 17 | [Aidoku/App/Common/Manga/UIKit/MangaWaterfallCell.swift](<Aidoku/App/Common/Manga/UIKit/MangaWaterfallCell.swift>) | 目标全文 | R01 |
| 18 | [Aidoku/App/Common/Manga/UIKit/MangaWaterfallLayout.swift](<Aidoku/App/Common/Manga/UIKit/MangaWaterfallLayout.swift>) | 目标全文 | R01 |
| 19 | [Aidoku/App/Common/Settings/LoginShimViewController.swift](<Aidoku/App/Common/Settings/LoginShimViewController.swift>) | 目标全文 | R06 |
| 20 | [Aidoku/App/Common/Settings/SettingHeaderView.swift](<Aidoku/App/Common/Settings/SettingHeaderView.swift>) | 目标全文 | R06 |
| 21 | [Aidoku/App/Common/Settings/SettingView+Environment.swift](<Aidoku/App/Common/Settings/SettingView+Environment.swift>) | 目标全文 | R06 |
| 22 | [Aidoku/App/Common/Settings/SettingView.swift](<Aidoku/App/Common/Settings/SettingView.swift>) | 目标全文 | R06、R08、R08副本 |
| 23 | [Aidoku/App/Common/Settings/UserDefaultsObserver.swift](<Aidoku/App/Common/Settings/UserDefaultsObserver.swift>) | 目标全文 | R06 |
| 24 | [Aidoku/App/Common/Settings/WebView.swift](<Aidoku/App/Common/Settings/WebView.swift>) | 目标全文 | R06 |
| 25 | [Aidoku/App/Common/SwiftUI/ButtonStyles/BetterBorderedButtonStyle.swift](<Aidoku/App/Common/SwiftUI/ButtonStyles/BetterBorderedButtonStyle.swift>) | 目标全文 | R01 |
| 26 | [Aidoku/App/Common/SwiftUI/ButtonStyles/DarkOverlayButtonStyle.swift](<Aidoku/App/Common/SwiftUI/ButtonStyles/DarkOverlayButtonStyle.swift>) | 目标全文 | R01 |
| 27 | [Aidoku/App/Common/SwiftUI/ButtonStyles/ListButtonStyle.swift](<Aidoku/App/Common/SwiftUI/ButtonStyles/ListButtonStyle.swift>) | 目标全文 | R01 |
| 28 | [Aidoku/App/Common/SwiftUI/ButtonStyles/SelectHighlightButtonStyle.swift](<Aidoku/App/Common/SwiftUI/ButtonStyles/SelectHighlightButtonStyle.swift>) | 目标全文 | R01 |
| 29 | [Aidoku/App/Common/SwiftUI/Images/SourceIconView.swift](<Aidoku/App/Common/SwiftUI/Images/SourceIconView.swift>) | 目标全文 | R01 |
| 30 | [Aidoku/App/Common/SwiftUI/Images/SourceImageView.swift](<Aidoku/App/Common/SwiftUI/Images/SourceImageView.swift>) | 目标全文 | R01 |
| 31 | [Aidoku/App/Common/SwiftUI/LargeButton.swift](<Aidoku/App/Common/SwiftUI/LargeButton.swift>) | 目标全文 | R01 |
| 32 | [Aidoku/App/Common/SwiftUI/ListDivider.swift](<Aidoku/App/Common/SwiftUI/ListDivider.swift>) | 目标全文 | R01 |
| 33 | [Aidoku/App/Common/SwiftUI/Modifiers/ClearStaleListSelection.swift](<Aidoku/App/Common/SwiftUI/Modifiers/ClearStaleListSelection.swift>) | 目标全文 | R01 |
| 34 | [Aidoku/App/Common/SwiftUI/Modifiers/CustomSearchable.swift](<Aidoku/App/Common/SwiftUI/Modifiers/CustomSearchable.swift>) | 目标全文 | R01 |
| 35 | [Aidoku/App/Common/SwiftUI/Modifiers/InterfaceOrientationsViewModifier.swift](<Aidoku/App/Common/SwiftUI/Modifiers/InterfaceOrientationsViewModifier.swift>) | 目标全文 | R01 |
| 36 | [Aidoku/App/Common/SwiftUI/Modifiers/KeyboardOffsetDetector.swift](<Aidoku/App/Common/SwiftUI/Modifiers/KeyboardOffsetDetector.swift>) | 目标全文 | R01 |
| 37 | [Aidoku/App/Common/SwiftUI/Modifiers/OnReportScrollVisibilityChange.swift](<Aidoku/App/Common/SwiftUI/Modifiers/OnReportScrollVisibilityChange.swift>) | 目标全文 | R01 |
| 38 | [Aidoku/App/Common/SwiftUI/Modifiers/RestoreListSelectionOnAppear.swift](<Aidoku/App/Common/SwiftUI/Modifiers/RestoreListSelectionOnAppear.swift>) | 目标全文 | R01 |
| 39 | [Aidoku/App/Common/SwiftUI/Modifiers/Shimmer.swift](<Aidoku/App/Common/SwiftUI/Modifiers/Shimmer.swift>) | 目标全文 | R01 |
| 40 | [Aidoku/App/Common/SwiftUI/Navbar/CloseButton.swift](<Aidoku/App/Common/SwiftUI/Navbar/CloseButton.swift>) | 目标全文 | R01 |
| 41 | [Aidoku/App/Common/SwiftUI/Navbar/DoneButton.swift](<Aidoku/App/Common/SwiftUI/Navbar/DoneButton.swift>) | 目标全文 | R01 |
| 42 | [Aidoku/App/Common/SwiftUI/Navbar/MoreIcon.swift](<Aidoku/App/Common/SwiftUI/Navbar/MoreIcon.swift>) | 目标全文 | R01 |
| 43 | [Aidoku/App/Common/SwiftUI/TextField/ClearFieldButton.swift](<Aidoku/App/Common/SwiftUI/TextField/ClearFieldButton.swift>) | 目标全文 | R01 |
| 44 | [Aidoku/App/Common/SwiftUI/TextField/TextFieldWrapper.swift](<Aidoku/App/Common/SwiftUI/TextField/TextFieldWrapper.swift>) | 目标全文 | R01 |
| 45 | [Aidoku/App/Common/SwiftUI/UnavailableView.swift](<Aidoku/App/Common/SwiftUI/UnavailableView.swift>) | 目标全文 | R01 |
| 46 | [Aidoku/App/Common/SwiftUI/Wrappers/DocumentPickerView.swift](<Aidoku/App/Common/SwiftUI/Wrappers/DocumentPickerView.swift>) | 目标全文 | R01 |
| 47 | [Aidoku/App/Common/SwiftUI/Wrappers/GIFImage.swift](<Aidoku/App/Common/SwiftUI/Wrappers/GIFImage.swift>) | 目标全文 | R01 |
| 48 | [Aidoku/App/Common/SwiftUI/Wrappers/ImagePicker.swift](<Aidoku/App/Common/SwiftUI/Wrappers/ImagePicker.swift>) | 目标全文 | R01 |
| 49 | [Aidoku/App/Common/SwiftUI/Wrappers/SafariView.swift](<Aidoku/App/Common/SwiftUI/Wrappers/SafariView.swift>) | 目标全文 | R01 |
| 50 | [Aidoku/App/Common/UIKit/CategorySelectViewController.swift](<Aidoku/App/Common/UIKit/CategorySelectViewController.swift>) | 目标全文 | R01 |
| 51 | [Aidoku/App/Common/UIKit/CircularProgressView.swift](<Aidoku/App/Common/UIKit/CircularProgressView.swift>) | 目标全文 | R01 |
| 52 | [Aidoku/App/Common/UIKit/EmptyPageStackView.swift](<Aidoku/App/Common/UIKit/EmptyPageStackView.swift>) | 目标全文 | R01 |
| 53 | [Aidoku/App/Common/UIKit/LockedPageStackView.swift](<Aidoku/App/Common/UIKit/LockedPageStackView.swift>) | 目标全文 | R01 |
| 54 | [Aidoku/App/Common/UIKit/MiniModalViewController.swift](<Aidoku/App/Common/UIKit/MiniModalViewController.swift>) | 目标全文 | R01 |
| 55 | [Aidoku/App/Common/UIKit/SelectionCheckView.swift](<Aidoku/App/Common/UIKit/SelectionCheckView.swift>) | 目标全文 | R01 |
| 56 | [Aidoku/App/Navigation/NavigationController.swift](<Aidoku/App/Navigation/NavigationController.swift>) | 目标全文 | R01 |
| 57 | [Aidoku/App/Navigation/NavigationCoordinator.swift](<Aidoku/App/Navigation/NavigationCoordinator.swift>) | 目标全文 | R01 |
| 58 | [Aidoku/App/Navigation/PlatformNavigationStack.swift](<Aidoku/App/Navigation/PlatformNavigationStack.swift>) | 目标全文 | R01 |
| 59 | [Aidoku/App/Navigation/SwiftUINavigationViewController.swift](<Aidoku/App/Navigation/SwiftUINavigationViewController.swift>) | 目标全文 | R01 |
| 60 | [Aidoku/App/Root/IncognitoBannerView.swift](<Aidoku/App/Root/IncognitoBannerView.swift>) | 目标全文 | R01 |
| 61 | [Aidoku/App/Root/TabBarController.swift](<Aidoku/App/Root/TabBarController.swift>) | 目标全文 | R01 |
| 62 | [Aidoku/App/SceneDelegate.swift](<Aidoku/App/SceneDelegate.swift>) | 目标全文 | R01 |
| 63 | [Aidoku/Core/Backup/BackupManager.swift](<Aidoku/Core/Backup/BackupManager.swift>) | 目标全文 | R05、R11 |
| 64 | [Aidoku/Core/Backup/BinaryPlistScanner.swift](<Aidoku/Core/Backup/BinaryPlistScanner.swift>) | 目标全文 | R05、R11 |
| 65 | [Aidoku/Core/Backup/Models/Backup.swift](<Aidoku/Core/Backup/Models/Backup.swift>) | 目标全文 | R05、R11 |
| 66 | [Aidoku/Core/Backup/Models/BackupCategory.swift](<Aidoku/Core/Backup/Models/BackupCategory.swift>) | 目标全文 | R05、R11 |
| 67 | [Aidoku/Core/Backup/Models/BackupChapter.swift](<Aidoku/Core/Backup/Models/BackupChapter.swift>) | 目标全文 | R05、R11 |
| 68 | [Aidoku/Core/Backup/Models/BackupHistory.swift](<Aidoku/Core/Backup/Models/BackupHistory.swift>) | 目标全文 | R05、R11 |
| 69 | [Aidoku/Core/Backup/Models/BackupInfo.swift](<Aidoku/Core/Backup/Models/BackupInfo.swift>) | 目标全文 | R05、R11 |
| 70 | [Aidoku/Core/Backup/Models/BackupLibraryManga.swift](<Aidoku/Core/Backup/Models/BackupLibraryManga.swift>) | 目标全文 | R05、R11 |
| 71 | [Aidoku/Core/Backup/Models/BackupManga.swift](<Aidoku/Core/Backup/Models/BackupManga.swift>) | 目标全文 | R05、R11 |
| 72 | [Aidoku/Core/Backup/Models/BackupReadingSession.swift](<Aidoku/Core/Backup/Models/BackupReadingSession.swift>) | 目标全文 | R05、R11 |
| 73 | [Aidoku/Core/Backup/Models/BackupSource.swift](<Aidoku/Core/Backup/Models/BackupSource.swift>) | 目标全文 | R05、R11 |
| 74 | [Aidoku/Core/Backup/Models/BackupTrackItem.swift](<Aidoku/Core/Backup/Models/BackupTrackItem.swift>) | 目标全文 | R05、R11 |
| 75 | [Aidoku/Core/Backup/Models/BackupUpdate.swift](<Aidoku/Core/Backup/Models/BackupUpdate.swift>) | 目标全文 | R05、R11 |
| 76 | [Aidoku/Core/Backup/Models/BackupVocabEntry.swift](<Aidoku/Core/Backup/Models/BackupVocabEntry.swift>) | 目标全文 | R05、R11 |
| 77 | [Aidoku/Core/Database/CoreDataManager+Category.swift](<Aidoku/Core/Database/CoreDataManager+Category.swift>) | 目标全文 | R12 |
| 78 | [Aidoku/Core/Database/CoreDataManager+Chapter.swift](<Aidoku/Core/Database/CoreDataManager+Chapter.swift>) | 目标全文 | R12 |
| 79 | [Aidoku/Core/Database/CoreDataManager+History.swift](<Aidoku/Core/Database/CoreDataManager+History.swift>) | 目标全文 | R12 |
| 80 | [Aidoku/Core/Database/CoreDataManager+LibraryManga.swift](<Aidoku/Core/Database/CoreDataManager+LibraryManga.swift>) | 目标全文 | R12 |
| 81 | [Aidoku/Core/Database/CoreDataManager+Manga.swift](<Aidoku/Core/Database/CoreDataManager+Manga.swift>) | 目标全文 | R12 |
| 82 | [Aidoku/Core/Database/CoreDataManager+MangaUpdates.swift](<Aidoku/Core/Database/CoreDataManager+MangaUpdates.swift>) | 目标全文 | R12 |
| 83 | [Aidoku/Core/Database/CoreDataManager+ReadingSession.swift](<Aidoku/Core/Database/CoreDataManager+ReadingSession.swift>) | 目标全文 | R12 |
| 84 | [Aidoku/Core/Database/CoreDataManager+Source.swift](<Aidoku/Core/Database/CoreDataManager+Source.swift>) | 目标全文 | R12 |
| 85 | [Aidoku/Core/Database/CoreDataManager+Track.swift](<Aidoku/Core/Database/CoreDataManager+Track.swift>) | 目标全文 | R12 |
| 86 | [Aidoku/Core/Database/CoreDataManager+Vocab.swift](<Aidoku/Core/Database/CoreDataManager+Vocab.swift>) | 目标全文 | R12 |
| 87 | [Aidoku/Core/Database/CoreDataManager.swift](<Aidoku/Core/Database/CoreDataManager.swift>) | 目标全文 | R12 |
| 88 | [Aidoku/Core/Database/Objects/ChapterObject.swift](<Aidoku/Core/Database/Objects/ChapterObject.swift>) | 目标全文 | R12 |
| 89 | [Aidoku/Core/Database/Objects/HistoryObject.swift](<Aidoku/Core/Database/Objects/HistoryObject.swift>) | 目标全文 | R12 |
| 90 | [Aidoku/Core/Database/Objects/LibraryMangaObject.swift](<Aidoku/Core/Database/Objects/LibraryMangaObject.swift>) | 目标全文 | R12 |
| 91 | [Aidoku/Core/Database/Objects/MangaObject.swift](<Aidoku/Core/Database/Objects/MangaObject.swift>) | 目标全文 | R12 |
| 92 | [Aidoku/Core/Database/Objects/MangaUpdateObject.swift](<Aidoku/Core/Database/Objects/MangaUpdateObject.swift>) | 目标全文 | R12 |
| 93 | [Aidoku/Core/Database/Objects/SourceObject.swift](<Aidoku/Core/Database/Objects/SourceObject.swift>) | 目标全文 | R12 |
| 94 | [Aidoku/Core/Database/Objects/TrackObject.swift](<Aidoku/Core/Database/Objects/TrackObject.swift>) | 目标全文 | R12 |
| 95 | [Aidoku/Core/Database/Objects/VocabObject.swift](<Aidoku/Core/Database/Objects/VocabObject.swift>) | 目标全文 | R12 |
| 96 | [Aidoku/Core/Dictionary/DictionaryManager.swift](<Aidoku/Core/Dictionary/DictionaryManager.swift>) | 目标全文 | R12 |
| 97 | [Aidoku/Core/Dictionary/HoshiReader/AnkiManager.swift](<Aidoku/Core/Dictionary/HoshiReader/AnkiManager.swift>) | 目标全文 | R12 |
| 98 | [Aidoku/Core/Dictionary/HoshiReader/DictionaryModels.swift](<Aidoku/Core/Dictionary/HoshiReader/DictionaryModels.swift>) | 目标全文 | R12 |
| 99 | [Aidoku/Core/Dictionary/HoshiReader/LookupEngine.swift](<Aidoku/Core/Dictionary/HoshiReader/LookupEngine.swift>) | 目标全文 | R12 |
| 100 | [Aidoku/Core/Dictionary/RomajiConverter.swift](<Aidoku/Core/Dictionary/RomajiConverter.swift>) | 目标全文 | R12 |
| 101 | [Aidoku/Core/Dictionary/TextRecognizer/DictionaryTextAnalysisScheduler.swift](<Aidoku/Core/Dictionary/TextRecognizer/DictionaryTextAnalysisScheduler.swift>) | 目标全文 | R12 |
| 102 | [Aidoku/Core/Dictionary/TextRecognizer/TextRecognizer+Analysis.swift](<Aidoku/Core/Dictionary/TextRecognizer/TextRecognizer+Analysis.swift>) | 目标全文 | R12 |
| 103 | [Aidoku/Core/Dictionary/TextRecognizer/TextRecognizer+Clustering.swift](<Aidoku/Core/Dictionary/TextRecognizer/TextRecognizer+Clustering.swift>) | 目标全文 | R12 |
| 104 | [Aidoku/Core/Dictionary/TextRecognizer/TextRecognizer+Lookup.swift](<Aidoku/Core/Dictionary/TextRecognizer/TextRecognizer+Lookup.swift>) | 目标全文 | R12 |
| 105 | [Aidoku/Core/Dictionary/TextRecognizer/TextRecognizer.swift](<Aidoku/Core/Dictionary/TextRecognizer/TextRecognizer.swift>) | 目标全文 | R12 |
| 106 | [Aidoku/Core/Dictionary/Vocab/VocabEntry.swift](<Aidoku/Core/Dictionary/Vocab/VocabEntry.swift>) | 目标全文 | R12 |
| 107 | [Aidoku/Core/Dictionary/Vocab/VocabManager.swift](<Aidoku/Core/Dictionary/Vocab/VocabManager.swift>) | 目标全文 | R12 |
| 108 | [Aidoku/Core/Downloads/DownloadCache.swift](<Aidoku/Core/Downloads/DownloadCache.swift>) | 目标全文 | R05、R11 |
| 109 | [Aidoku/Core/Downloads/DownloadManager.swift](<Aidoku/Core/Downloads/DownloadManager.swift>) | 目标全文 | R05、R11 |
| 110 | [Aidoku/Core/Downloads/DownloadQueue.swift](<Aidoku/Core/Downloads/DownloadQueue.swift>) | 目标全文 | R05、R11 |
| 111 | [Aidoku/Core/Downloads/DownloadTask.swift](<Aidoku/Core/Downloads/DownloadTask.swift>) | 目标全文 | R05、R11 |
| 112 | [Aidoku/Core/Downloads/Models/ComicInfo.swift](<Aidoku/Core/Downloads/Models/ComicInfo.swift>) | 目标全文 | R05、R11 |
| 113 | [Aidoku/Core/Downloads/Models/Download.swift](<Aidoku/Core/Downloads/Models/Download.swift>) | 目标全文 | R05、R11 |
| 114 | [Aidoku/Core/Downloads/Models/DownloadedMangaInfo.swift](<Aidoku/Core/Downloads/Models/DownloadedMangaInfo.swift>) | 目标全文 | R05、R11 |
| 115 | [Aidoku/Core/Library/Legacy/Chapter.swift](<Aidoku/Core/Library/Legacy/Chapter.swift>) | 目标全文 | R05、R11 |
| 116 | [Aidoku/Core/Library/Legacy/DeepLink.swift](<Aidoku/Core/Library/Legacy/DeepLink.swift>) | 目标全文 | R05、R11 |
| 117 | [Aidoku/Core/Library/Legacy/Filter.swift](<Aidoku/Core/Library/Legacy/Filter.swift>) | 目标全文 | R05、R11 |
| 118 | [Aidoku/Core/Library/Legacy/Listing.swift](<Aidoku/Core/Library/Legacy/Listing.swift>) | 目标全文 | R05、R11 |
| 119 | [Aidoku/Core/Library/Legacy/MangaModels.swift](<Aidoku/Core/Library/Legacy/MangaModels.swift>) | 目标全文 | R05、R11 |
| 120 | [Aidoku/Core/Library/Legacy/Page.swift](<Aidoku/Core/Library/Legacy/Page.swift>) | 目标全文 | R05、R11 |
| 121 | [Aidoku/Core/Library/Models/ChapterFilterOption.swift](<Aidoku/Core/Library/Models/ChapterFilterOption.swift>) | 目标全文 | R05、R11 |
| 122 | [Aidoku/Core/Library/Models/ChapterFlagMask.swift](<Aidoku/Core/Library/Models/ChapterFlagMask.swift>) | 目标全文 | R05、R11 |
| 123 | [Aidoku/Core/Library/Models/ChapterIdentifier.swift](<Aidoku/Core/Library/Models/ChapterIdentifier.swift>) | 目标全文 | R05、R11 |
| 124 | [Aidoku/Core/Library/Models/ChapterSortOption.swift](<Aidoku/Core/Library/Models/ChapterSortOption.swift>) | 目标全文 | R05、R11 |
| 125 | [Aidoku/Core/Library/Models/ChapterTitleDisplayMode.swift](<Aidoku/Core/Library/Models/ChapterTitleDisplayMode.swift>) | 目标全文 | R05、R11 |
| 126 | [Aidoku/Core/Library/Models/EditedKeys.swift](<Aidoku/Core/Library/Models/EditedKeys.swift>) | 目标全文 | R05、R11 |
| 127 | [Aidoku/Core/Library/Models/FilterGroup.swift](<Aidoku/Core/Library/Models/FilterGroup.swift>) | 目标全文 | R05、R11 |
| 128 | [Aidoku/Core/Library/Models/Insights/HeatmapData.swift](<Aidoku/Core/Library/Models/Insights/HeatmapData.swift>) | 目标全文 | R05、R11 |
| 129 | [Aidoku/Core/Library/Models/Insights/InsightsData.swift](<Aidoku/Core/Library/Models/Insights/InsightsData.swift>) | 目标全文 | R05、R11 |
| 130 | [Aidoku/Core/Library/Models/Insights/SmallStatsData.swift](<Aidoku/Core/Library/Models/Insights/SmallStatsData.swift>) | 目标全文 | R05、R11 |
| 131 | [Aidoku/Core/Library/Models/Insights/YearlyMonthData.swift](<Aidoku/Core/Library/Models/Insights/YearlyMonthData.swift>) | 目标全文 | R05、R11 |
| 132 | [Aidoku/Core/Library/Models/LibraryFilter.swift](<Aidoku/Core/Library/Models/LibraryFilter.swift>) | 目标全文 | R05、R11 |
| 133 | [Aidoku/Core/Library/Models/Manga.swift](<Aidoku/Core/Library/Models/Manga.swift>) | 目标全文 | R05、R11 |
| 134 | [Aidoku/Core/Library/Models/MangaIdentifier.swift](<Aidoku/Core/Library/Models/MangaIdentifier.swift>) | 目标全文 | R05、R11 |
| 135 | [Aidoku/Core/Library/Models/MangaInfo.swift](<Aidoku/Core/Library/Models/MangaInfo.swift>) | 目标全文 | R05、R11 |
| 136 | [Aidoku/Core/Library/Services/HistoryManager.swift](<Aidoku/Core/Library/Services/HistoryManager.swift>) | 目标全文 | R05、R11、R12 |
| 137 | [Aidoku/Core/Library/Services/MangaManager.swift](<Aidoku/Core/Library/Services/MangaManager.swift>) | 目标全文 | R05、R11 |
| 138 | [Aidoku/Core/Library/Services/MangaUpdateManager.swift](<Aidoku/Core/Library/Services/MangaUpdateManager.swift>) | 目标全文 | R05、R11 |
| 139 | [Aidoku/Core/Library/Services/NotificationManager.swift](<Aidoku/Core/Library/Services/NotificationManager.swift>) | 目标全文 | R05、R11 |
| 140 | [Aidoku/Core/Logging/LogEntry.swift](<Aidoku/Core/Logging/LogEntry.swift>) | 目标全文 | R05、R11 |
| 141 | [Aidoku/Core/Logging/LogManager.swift](<Aidoku/Core/Logging/LogManager.swift>) | 目标全文 | R05、R11 |
| 142 | [Aidoku/Core/Logging/LogStore.swift](<Aidoku/Core/Logging/LogStore.swift>) | 目标全文 | R05、R11 |
| 143 | [Aidoku/Core/Logging/LogType.swift](<Aidoku/Core/Logging/LogType.swift>) | 目标全文 | R05、R11 |
| 144 | [Aidoku/Core/Logging/Logger.swift](<Aidoku/Core/Logging/Logger.swift>) | 目标全文 | R05、R11 |
| 145 | [Aidoku/Core/Settings/AppSettings.swift](<Aidoku/Core/Settings/AppSettings.swift>) | 目标全文 | R06 |
| 146 | [Aidoku/Core/Settings/Appearance/AppearanceSettings.swift](<Aidoku/Core/Settings/Appearance/AppearanceSettings.swift>) | 目标全文 | R06 |
| 147 | [Aidoku/Core/Settings/Appearance/Layout.swift](<Aidoku/Core/Settings/Appearance/Layout.swift>) | 目标全文 | R06 |
| 148 | [Aidoku/Core/Settings/Backups/BackupsSettings.swift](<Aidoku/Core/Settings/Backups/BackupsSettings.swift>) | 目标全文 | R06 |
| 149 | [Aidoku/Core/Settings/Browse/BrowseSettings.swift](<Aidoku/Core/Settings/Browse/BrowseSettings.swift>) | 目标全文 | R06 |
| 150 | [Aidoku/Core/Settings/Dictionary/DictionarySettings.swift](<Aidoku/Core/Settings/Dictionary/DictionarySettings.swift>) | 目标全文 | R06 |
| 151 | [Aidoku/Core/Settings/Dictionary/DisplayMode.swift](<Aidoku/Core/Settings/Dictionary/DisplayMode.swift>) | 目标全文 | R06 |
| 152 | [Aidoku/Core/Settings/Dictionary/LookupGesture.swift](<Aidoku/Core/Settings/Dictionary/LookupGesture.swift>) | 目标全文 | R06 |
| 153 | [Aidoku/Core/Settings/Dictionary/UpdateInterval.swift](<Aidoku/Core/Settings/Dictionary/UpdateInterval.swift>) | 目标全文 | R06 |
| 154 | [Aidoku/Core/Settings/Downloads/DownloadsSettings.swift](<Aidoku/Core/Settings/Downloads/DownloadsSettings.swift>) | 目标全文 | R06 |
| 155 | [Aidoku/Core/Settings/Flag/FlagSettings.swift](<Aidoku/Core/Settings/Flag/FlagSettings.swift>) | 目标全文 | R06 |
| 156 | [Aidoku/Core/Settings/General/GeneralSettings.swift](<Aidoku/Core/Settings/General/GeneralSettings.swift>) | 目标全文 | R06 |
| 157 | [Aidoku/Core/Settings/ImageProcessingSettingsKey.swift](<Aidoku/Core/Settings/ImageProcessingSettingsKey.swift>) | 目标全文 | R06 |
| 158 | [Aidoku/Core/Settings/Library/LibrarySettings.swift](<Aidoku/Core/Settings/Library/LibrarySettings.swift>) | 目标全文 | R06 |
| 159 | [Aidoku/Core/Settings/NotificationName.swift](<Aidoku/Core/Settings/NotificationName.swift>) | 目标全文 | R06 |
| 160 | [Aidoku/Core/Settings/Reader/AutoScrollPosition.swift](<Aidoku/Core/Settings/Reader/AutoScrollPosition.swift>) | 目标全文 | R06 |
| 161 | [Aidoku/Core/Settings/Reader/MenuTapArea.swift](<Aidoku/Core/Settings/Reader/MenuTapArea.swift>) | 目标全文 | R06 |
| 162 | [Aidoku/Core/Settings/Reader/ReaderSettings.swift](<Aidoku/Core/Settings/Reader/ReaderSettings.swift>) | 目标全文 | R06 |
| 163 | [Aidoku/Core/Settings/Reader/UpscaleQuality.swift](<Aidoku/Core/Settings/Reader/UpscaleQuality.swift>) | 目标全文 | R06 |
| 164 | [Aidoku/Core/Settings/SettingsKey.swift](<Aidoku/Core/Settings/SettingsKey.swift>) | 目标全文 | R06 |
| 165 | [Aidoku/Core/Settings/SettingsValue+Extensions.swift](<Aidoku/Core/Settings/SettingsValue+Extensions.swift>) | 目标全文 | R06 |
| 166 | [Aidoku/Core/Settings/SettingsValue.swift](<Aidoku/Core/Settings/SettingsValue.swift>) | 目标全文 | R06 |
| 167 | [Aidoku/Core/Settings/TapZone.swift](<Aidoku/Core/Settings/TapZone.swift>) | 目标全文 | R06 |
| 168 | [Aidoku/Core/Settings/Tracking/TrackingSettings.swift](<Aidoku/Core/Settings/Tracking/TrackingSettings.swift>) | 目标全文 | R06 |
| 169 | [Aidoku/Core/Sources/BuiltIn/CustomSourceConfig.swift](<Aidoku/Core/Sources/BuiltIn/CustomSourceConfig.swift>) | 缺口 | — |
| 170 | [Aidoku/Core/Sources/BuiltIn/Kavita/KavitaHelper.swift](<Aidoku/Core/Sources/BuiltIn/Kavita/KavitaHelper.swift>) | 缺口 | — |
| 171 | [Aidoku/Core/Sources/BuiltIn/Kavita/KavitaModels.swift](<Aidoku/Core/Sources/BuiltIn/Kavita/KavitaModels.swift>) | 缺口 | — |
| 172 | [Aidoku/Core/Sources/BuiltIn/Kavita/KavitaSource.swift](<Aidoku/Core/Sources/BuiltIn/Kavita/KavitaSource.swift>) | 缺口 | — |
| 173 | [Aidoku/Core/Sources/BuiltIn/Komga/KomgaHelper.swift](<Aidoku/Core/Sources/BuiltIn/Komga/KomgaHelper.swift>) | 缺口 | — |
| 174 | [Aidoku/Core/Sources/BuiltIn/Komga/KomgaModels.swift](<Aidoku/Core/Sources/BuiltIn/Komga/KomgaModels.swift>) | 缺口 | — |
| 175 | [Aidoku/Core/Sources/BuiltIn/Komga/KomgaSource.swift](<Aidoku/Core/Sources/BuiltIn/Komga/KomgaSource.swift>) | 缺口 | — |
| 176 | [Aidoku/Core/Sources/BuiltIn/Local/LocalFileDataManager.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalFileDataManager.swift>) | 缺口 / X01 | X01（范围外） |
| 177 | [Aidoku/Core/Sources/BuiltIn/Local/LocalFileManager.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalFileManager.swift>) | 缺口 | — |
| 178 | [Aidoku/Core/Sources/BuiltIn/Local/LocalFileNameParser.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalFileNameParser.swift>) | 缺口 | — |
| 179 | [Aidoku/Core/Sources/BuiltIn/Local/LocalModels.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalModels.swift>) | 缺口 / X01 | X01（范围外） |
| 180 | [Aidoku/Core/Sources/BuiltIn/Local/LocalSource.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalSource.swift>) | 缺口 | — |
| 181 | [Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiHelper.swift](<Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiHelper.swift>) | 缺口 | — |
| 182 | [Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiModels.swift](<Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiModels.swift>) | 缺口 | — |
| 183 | [Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiSource.swift](<Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiSource.swift>) | 缺口 | — |
| 184 | [Aidoku/Core/Sources/Cloudflare/CloudflareHandler.swift](<Aidoku/Core/Sources/Cloudflare/CloudflareHandler.swift>) | 缺口 | — |
| 185 | [Aidoku/Core/Sources/Cloudflare/PopupWebViewHandler.swift](<Aidoku/Core/Sources/Cloudflare/PopupWebViewHandler.swift>) | 缺口 | — |
| 186 | [Aidoku/Core/Sources/Legacy/KVCObject.swift](<Aidoku/Core/Sources/Legacy/KVCObject.swift>) | 缺口 | — |
| 187 | [Aidoku/Core/Sources/Legacy/LegacySource.swift](<Aidoku/Core/Sources/Legacy/LegacySource.swift>) | 缺口 | — |
| 188 | [Aidoku/Core/Sources/Legacy/SettingItem.swift](<Aidoku/Core/Sources/Legacy/SettingItem.swift>) | 缺口 | — |
| 189 | [Aidoku/Core/Sources/Legacy/Source.swift](<Aidoku/Core/Sources/Legacy/Source.swift>) | 缺口 | — |
| 190 | [Aidoku/Core/Sources/Legacy/SourceActor.swift](<Aidoku/Core/Sources/Legacy/SourceActor.swift>) | 缺口 | — |
| 191 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmAidoku.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmAidoku.swift>) | 缺口 | — |
| 192 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmDefaults.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmDefaults.swift>) | 缺口 | — |
| 193 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmHtml.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmHtml.swift>) | 缺口 | — |
| 194 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmJson.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmJson.swift>) | 缺口 | — |
| 195 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmNet.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmNet.swift>) | 缺口 | — |
| 196 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmStd.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmStd.swift>) | 缺口 | — |
| 197 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WebView/WebViewViewController.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WebView/WebViewViewController.swift>) | 缺口 | — |
| 198 | [Aidoku/Core/Sources/Legacy/Wasm/WasmGlobalStore.swift](<Aidoku/Core/Sources/Legacy/Wasm/WasmGlobalStore.swift>) | 缺口 | — |
| 199 | [Aidoku/Core/Sources/Legacy/Wasm/WasmImports.swift](<Aidoku/Core/Sources/Legacy/Wasm/WasmImports.swift>) | 缺口 | — |
| 200 | [Aidoku/Core/Sources/SourceInfo.swift](<Aidoku/Core/Sources/SourceInfo.swift>) | 缺口 | — |
| 201 | [Aidoku/Core/Sources/SourceLanguage.swift](<Aidoku/Core/Sources/SourceLanguage.swift>) | 缺口 | — |
| 202 | [Aidoku/Core/Sources/SourceList/ExternalSourceInfo.swift](<Aidoku/Core/Sources/SourceList/ExternalSourceInfo.swift>) | 缺口 | — |
| 203 | [Aidoku/Core/Sources/SourceList/SourceList.swift](<Aidoku/Core/Sources/SourceList/SourceList.swift>) | 缺口 | — |
| 204 | [Aidoku/Core/Sources/SourceManager.swift](<Aidoku/Core/Sources/SourceManager.swift>) | 缺口 | — |
| 205 | [Aidoku/Core/Sources/SourceStore.swift](<Aidoku/Core/Sources/SourceStore.swift>) | 缺口 / X01 | X01（范围外） |
| 206 | [Aidoku/Core/Sources/UserAgentProvider.swift](<Aidoku/Core/Sources/UserAgentProvider.swift>) | 缺口 | — |
| 207 | [Aidoku/Core/Tracking/Auth/OAuthClient.swift](<Aidoku/Core/Tracking/Auth/OAuthClient.swift>) | 缺口 | — |
| 208 | [Aidoku/Core/Tracking/Auth/OAuthResponse.swift](<Aidoku/Core/Tracking/Auth/OAuthResponse.swift>) | 缺口 | — |
| 209 | [Aidoku/Core/Tracking/EnhancedTracker.swift](<Aidoku/Core/Tracking/EnhancedTracker.swift>) | 缺口 | — |
| 210 | [Aidoku/Core/Tracking/Models/TrackItem.swift](<Aidoku/Core/Tracking/Models/TrackItem.swift>) | 缺口 | — |
| 211 | [Aidoku/Core/Tracking/Models/TrackScoreType.swift](<Aidoku/Core/Tracking/Models/TrackScoreType.swift>) | 缺口 | — |
| 212 | [Aidoku/Core/Tracking/Models/TrackSearchItem.swift](<Aidoku/Core/Tracking/Models/TrackSearchItem.swift>) | 缺口 | — |
| 213 | [Aidoku/Core/Tracking/Models/TrackState.swift](<Aidoku/Core/Tracking/Models/TrackState.swift>) | 缺口 | — |
| 214 | [Aidoku/Core/Tracking/Models/TrackStatus.swift](<Aidoku/Core/Tracking/Models/TrackStatus.swift>) | 缺口 | — |
| 215 | [Aidoku/Core/Tracking/Models/TrackUpdate.swift](<Aidoku/Core/Tracking/Models/TrackUpdate.swift>) | 缺口 | — |
| 216 | [Aidoku/Core/Tracking/Models/TrackerInfo.swift](<Aidoku/Core/Tracking/Models/TrackerInfo.swift>) | 缺口 | — |
| 217 | [Aidoku/Core/Tracking/OAuthTracker.swift](<Aidoku/Core/Tracking/OAuthTracker.swift>) | 缺口 / X01 | X01（范围外） |
| 218 | [Aidoku/Core/Tracking/PageTracker.swift](<Aidoku/Core/Tracking/PageTracker.swift>) | 缺口 | — |
| 219 | [Aidoku/Core/Tracking/Tracker.swift](<Aidoku/Core/Tracking/Tracker.swift>) | 缺口 | — |
| 220 | [Aidoku/Core/Tracking/TrackerManager.swift](<Aidoku/Core/Tracking/TrackerManager.swift>) | 缺口 | — |
| 221 | [Aidoku/Core/Tracking/Trackers/anilist/AniListApi.swift](<Aidoku/Core/Tracking/Trackers/anilist/AniListApi.swift>) | 缺口 | — |
| 222 | [Aidoku/Core/Tracking/Trackers/anilist/AniListQueries.swift](<Aidoku/Core/Tracking/Trackers/anilist/AniListQueries.swift>) | 缺口 | — |
| 223 | [Aidoku/Core/Tracking/Trackers/anilist/AniListTracker.swift](<Aidoku/Core/Tracking/Trackers/anilist/AniListTracker.swift>) | 缺口 | — |
| 224 | [Aidoku/Core/Tracking/Trackers/bangumi/BangumiApi.swift](<Aidoku/Core/Tracking/Trackers/bangumi/BangumiApi.swift>) | 缺口 | — |
| 225 | [Aidoku/Core/Tracking/Trackers/bangumi/BangumiModels.swift](<Aidoku/Core/Tracking/Trackers/bangumi/BangumiModels.swift>) | 缺口 | — |
| 226 | [Aidoku/Core/Tracking/Trackers/bangumi/BangumiTracker.swift](<Aidoku/Core/Tracking/Trackers/bangumi/BangumiTracker.swift>) | 缺口 | — |
| 227 | [Aidoku/Core/Tracking/Trackers/kavita/KavitaApi.swift](<Aidoku/Core/Tracking/Trackers/kavita/KavitaApi.swift>) | 缺口 | — |
| 228 | [Aidoku/Core/Tracking/Trackers/kavita/KavitaTracker.swift](<Aidoku/Core/Tracking/Trackers/kavita/KavitaTracker.swift>) | 缺口 | — |
| 229 | [Aidoku/Core/Tracking/Trackers/komga/KomgaApi.swift](<Aidoku/Core/Tracking/Trackers/komga/KomgaApi.swift>) | 缺口 | — |
| 230 | [Aidoku/Core/Tracking/Trackers/komga/KomgaTracker.swift](<Aidoku/Core/Tracking/Trackers/komga/KomgaTracker.swift>) | 缺口 | — |
| 231 | [Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaApi.swift](<Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaApi.swift>) | 缺口 | — |
| 232 | [Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaModels.swift](<Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaModels.swift>) | 缺口 | — |
| 233 | [Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaTracker.swift](<Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaTracker.swift>) | 缺口 | — |
| 234 | [Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListApi.swift](<Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListApi.swift>) | 缺口 | — |
| 235 | [Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListModels.swift](<Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListModels.swift>) | 缺口 | — |
| 236 | [Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListTracker.swift](<Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListTracker.swift>) | 缺口 | — |
| 237 | [Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriApi.swift](<Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriApi.swift>) | 缺口 | — |
| 238 | [Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriQueries.swift](<Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriQueries.swift>) | 缺口 | — |
| 239 | [Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriTracker.swift](<Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriTracker.swift>) | 缺口 | — |
| 240 | [Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiApi.swift](<Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiApi.swift>) | 缺口 | — |
| 241 | [Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiTracker.swift](<Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiTracker.swift>) | 缺口 | — |
| 242 | [Aidoku/Core/Upscaling/ImageModel.swift](<Aidoku/Core/Upscaling/ImageModel.swift>) | 目标全文 | R05、R11 |
| 243 | [Aidoku/Core/Upscaling/ImageProcessingModel.swift](<Aidoku/Core/Upscaling/ImageProcessingModel.swift>) | 目标全文 | R05、R11 |
| 244 | [Aidoku/Core/Upscaling/ModelManager.swift](<Aidoku/Core/Upscaling/ModelManager.swift>) | 目标全文 | R05、R11 |
| 245 | [Aidoku/Core/Upscaling/MultiArrayModel.swift](<Aidoku/Core/Upscaling/MultiArrayModel.swift>) | 目标全文 | R05、R11 |
| 246 | [Aidoku/Core/Utilities/Concurrency/BlockingTask.swift](<Aidoku/Core/Utilities/Concurrency/BlockingTask.swift>) | 目标全文 | R06 |
| 247 | [Aidoku/Core/Utilities/Concurrency/ObjectActorSerialExecutor.swift](<Aidoku/Core/Utilities/Concurrency/ObjectActorSerialExecutor.swift>) | 目标全文 | R06 |
| 248 | [Aidoku/Core/Utilities/JSONAnyValue.swift](<Aidoku/Core/Utilities/JSONAnyValue.swift>) | 目标全文 | R06 |
| 249 | [Aidoku/Core/Utilities/Reachability.swift](<Aidoku/Core/Utilities/Reachability.swift>) | 目标全文 | R06 |
| 250 | [Aidoku/Core/Utilities/SemanticVersion.swift](<Aidoku/Core/Utilities/SemanticVersion.swift>) | 目标全文 | R06 |
| 251 | [Aidoku/Core/Utilities/StringConvertible.swift](<Aidoku/Core/Utilities/StringConvertible.swift>) | 目标全文 | R06 |
| 252 | [Aidoku/Core/Utilities/Unreachable.swift](<Aidoku/Core/Utilities/Unreachable.swift>) | 目标全文 | R06 |
| 253 | [Aidoku/Extensions/AidokuRunner/AidokuRunner.swift](<Aidoku/Extensions/AidokuRunner/AidokuRunner.swift>) | 缺口 | — |
| 254 | [Aidoku/Extensions/BackgroundTasks/BGTaskScheduler.swift](<Aidoku/Extensions/BackgroundTasks/BGTaskScheduler.swift>) | 目标全文 | R01 |
| 255 | [Aidoku/Extensions/CoreData/NSPersistentContainer.swift](<Aidoku/Extensions/CoreData/NSPersistentContainer.swift>) | 目标全文 | R01 |
| 256 | [Aidoku/Extensions/Foundation/Array.swift](<Aidoku/Extensions/Foundation/Array.swift>) | 缺口 | — |
| 257 | [Aidoku/Extensions/Foundation/Collection.swift](<Aidoku/Extensions/Foundation/Collection.swift>) | 目标全文 | R01 |
| 258 | [Aidoku/Extensions/Foundation/Date.swift](<Aidoku/Extensions/Foundation/Date.swift>) | 缺口 | — |
| 259 | [Aidoku/Extensions/Foundation/Dictionary.swift](<Aidoku/Extensions/Foundation/Dictionary.swift>) | 缺口 | — |
| 260 | [Aidoku/Extensions/Foundation/Error.swift](<Aidoku/Extensions/Foundation/Error.swift>) | 目标全文 | R01 |
| 261 | [Aidoku/Extensions/Foundation/FileManager.swift](<Aidoku/Extensions/Foundation/FileManager.swift>) | 缺口 | — |
| 262 | [Aidoku/Extensions/Foundation/NSLocalizedString.swift](<Aidoku/Extensions/Foundation/NSLocalizedString.swift>) | 目标全文 | R01 |
| 263 | [Aidoku/Extensions/Foundation/Sequence.swift](<Aidoku/Extensions/Foundation/Sequence.swift>) | 目标全文 | R01 |
| 264 | [Aidoku/Extensions/Foundation/String+Color.swift](<Aidoku/Extensions/Foundation/String+Color.swift>) | 目标全文 | R01 |
| 265 | [Aidoku/Extensions/Foundation/String+Highlight.swift](<Aidoku/Extensions/Foundation/String+Highlight.swift>) | 目标全文 | R01 |
| 266 | [Aidoku/Extensions/Foundation/String.swift](<Aidoku/Extensions/Foundation/String.swift>) | 目标全文 | R01 |
| 267 | [Aidoku/Extensions/Foundation/URL.swift](<Aidoku/Extensions/Foundation/URL.swift>) | 缺口 | — |
| 268 | [Aidoku/Extensions/Foundation/URLSession.swift](<Aidoku/Extensions/Foundation/URLSession.swift>) | 缺口 | — |
| 269 | [Aidoku/Extensions/LocalAuthentication/LAPolicy.swift](<Aidoku/Extensions/LocalAuthentication/LAPolicy.swift>) | 目标全文 | R01 |
| 270 | [Aidoku/Extensions/SwiftUI/Color.swift](<Aidoku/Extensions/SwiftUI/Color.swift>) | 目标全文 | R01 |
| 271 | [Aidoku/Extensions/SwiftUI/EdgeInsets.swift](<Aidoku/Extensions/SwiftUI/EdgeInsets.swift>) | 目标全文 | R01 |
| 272 | [Aidoku/Extensions/SwiftUI/View.swift](<Aidoku/Extensions/SwiftUI/View.swift>) | 目标全文 | R01 |
| 273 | [Aidoku/Extensions/SwiftUIIntrospect/iOSVersion.swift](<Aidoku/Extensions/SwiftUIIntrospect/iOSVersion.swift>) | 目标全文 | R01 |
| 274 | [Aidoku/Extensions/UIKit/UIApplication.swift](<Aidoku/Extensions/UIKit/UIApplication.swift>) | 目标全文 | R01 |
| 275 | [Aidoku/Extensions/UIKit/UICollectionView+CellRegistration.swift](<Aidoku/Extensions/UIKit/UICollectionView+CellRegistration.swift>) | 目标全文 | R01 |
| 276 | [Aidoku/Extensions/UIKit/UIHostingController+SafeArea.swift](<Aidoku/Extensions/UIKit/UIHostingController+SafeArea.swift>) | 目标全文 | R01 |
| 277 | [Aidoku/Extensions/UIKit/UIImage.swift](<Aidoku/Extensions/UIKit/UIImage.swift>) | 缺口 | — |
| 278 | [Aidoku/Extensions/UIKit/UIKeyModifierFlags.swift](<Aidoku/Extensions/UIKit/UIKeyModifierFlags.swift>) | 目标全文 | R01 |
| 279 | [Aidoku/Extensions/UIKit/UINavigationController+DismissGestures.swift](<Aidoku/Extensions/UIKit/UINavigationController+DismissGestures.swift>) | 目标全文 | R01 |
| 280 | [Aidoku/Extensions/UIKit/UINavigationItem.swift](<Aidoku/Extensions/UIKit/UINavigationItem.swift>) | 目标全文 | R01 |
| 281 | [Aidoku/Extensions/UIKit/UIStepper.swift](<Aidoku/Extensions/UIKit/UIStepper.swift>) | 目标全文 | R01 |
| 282 | [Aidoku/Extensions/UIKit/UISwitch.swift](<Aidoku/Extensions/UIKit/UISwitch.swift>) | 目标全文 | R01 |
| 283 | [Aidoku/Extensions/UIKit/UIToolbar.swift](<Aidoku/Extensions/UIKit/UIToolbar.swift>) | 目标全文 | R01 |
| 284 | [Aidoku/Extensions/UIKit/UIView.swift](<Aidoku/Extensions/UIKit/UIView.swift>) | 目标全文 | R01 |
| 285 | [Aidoku/Extensions/UIKit/UIViewController.swift](<Aidoku/Extensions/UIKit/UIViewController.swift>) | 目标全文 | R01 |
| 286 | [Aidoku/Extensions/WebKit/WKWebView.swift](<Aidoku/Extensions/WebKit/WKWebView.swift>) | 目标全文 | R01 |
| 287 | [Aidoku/Extensions/ZIPFoundation/Archive.swift](<Aidoku/Extensions/ZIPFoundation/Archive.swift>) | 目标全文 | R01 |
| 288 | [Aidoku/Features/Browse/AddSource/AddSourceFilterMenu.swift](<Aidoku/Features/Browse/AddSource/AddSourceFilterMenu.swift>) | 目标全文 | R04 |
| 289 | [Aidoku/Features/Browse/AddSource/AddSourceView.swift](<Aidoku/Features/Browse/AddSource/AddSourceView.swift>) | 目标全文 | R04 |
| 290 | [Aidoku/Features/Browse/AddSource/ExternalSourceTableCell.swift](<Aidoku/Features/Browse/AddSource/ExternalSourceTableCell.swift>) | 目标全文 | R04 |
| 291 | [Aidoku/Features/Browse/AddSource/GetButton.swift](<Aidoku/Features/Browse/AddSource/GetButton.swift>) | 目标全文 | R04 |
| 292 | [Aidoku/Features/Browse/BrowseViewController.swift](<Aidoku/Features/Browse/BrowseViewController.swift>) | 目标全文 | R04 |
| 293 | [Aidoku/Features/Browse/BrowseViewModel.swift](<Aidoku/Features/Browse/BrowseViewModel.swift>) | 目标全文 | R04 |
| 294 | [Aidoku/Features/Browse/SmallSectionHeaderConfiguration.swift](<Aidoku/Features/Browse/SmallSectionHeaderConfiguration.swift>) | 目标全文 | R04 |
| 295 | [Aidoku/Features/Browse/SourceCell/GetButtonView.swift](<Aidoku/Features/Browse/SourceCell/GetButtonView.swift>) | 目标全文 | R04 |
| 296 | [Aidoku/Features/Browse/SourceCell/SourceTableViewCell.swift](<Aidoku/Features/Browse/SourceCell/SourceTableViewCell.swift>) | 目标全文 | R04 |
| 297 | [Aidoku/Features/Browse/SourceSetup/KavitaSetupView.swift](<Aidoku/Features/Browse/SourceSetup/KavitaSetupView.swift>) | 目标全文 | R04 |
| 298 | [Aidoku/Features/Browse/SourceSetup/KomgaSetupView.swift](<Aidoku/Features/Browse/SourceSetup/KomgaSetupView.swift>) | 目标全文 | R04 |
| 299 | [Aidoku/Features/Browse/SourceSetup/LocalSetupView.swift](<Aidoku/Features/Browse/SourceSetup/LocalSetupView.swift>) | 目标全文 | R04 |
| 300 | [Aidoku/Features/Browse/SourceSetup/OIDCLoginView.swift](<Aidoku/Features/Browse/SourceSetup/OIDCLoginView.swift>) | 目标全文 | R04 |
| 301 | [Aidoku/Features/Browse/SourceSetup/SelfHostedSourceSetupView.swift](<Aidoku/Features/Browse/SourceSetup/SelfHostedSourceSetupView.swift>) | 目标全文 | R04 |
| 302 | [Aidoku/Features/Browse/SourceSetup/SuwayomiSetupView.swift](<Aidoku/Features/Browse/SourceSetup/SuwayomiSetupView.swift>) | 目标全文 | R04 |
| 303 | [Aidoku/Features/Dictionary/Overlay/DictionaryOverlayButton.swift](<Aidoku/Features/Dictionary/Overlay/DictionaryOverlayButton.swift>) | 目标全文 | R06 |
| 304 | [Aidoku/Features/Dictionary/Overlay/DictionaryOverlayController.swift](<Aidoku/Features/Dictionary/Overlay/DictionaryOverlayController.swift>) | 目标全文 | R06 |
| 305 | [Aidoku/Features/Dictionary/Overlay/DictionaryOverlayPassthroughView.swift](<Aidoku/Features/Dictionary/Overlay/DictionaryOverlayPassthroughView.swift>) | 目标全文 | R06 |
| 306 | [Aidoku/Features/Dictionary/Popup/PopupView.swift](<Aidoku/Features/Dictionary/Popup/PopupView.swift>) | 目标全文 | R06 |
| 307 | [Aidoku/Features/Dictionary/Popup/PopupWebView.swift](<Aidoku/Features/Dictionary/Popup/PopupWebView.swift>) | 目标全文 | R06 |
| 308 | [Aidoku/Features/Dictionary/ReaderDictionaryCoordinator.swift](<Aidoku/Features/Dictionary/ReaderDictionaryCoordinator.swift>) | 目标全文 | R06 |
| 309 | [Aidoku/Features/Favorites/FavoriteStore.swift](<Aidoku/Features/Favorites/FavoriteStore.swift>) | 目标全文 | R02 |
| 310 | [Aidoku/Features/Favorites/FavoritesView.swift](<Aidoku/Features/Favorites/FavoritesView.swift>) | 目标全文 | R02 |
| 311 | [Aidoku/Features/Favorites/NameTranslationStore.swift](<Aidoku/Features/Favorites/NameTranslationStore.swift>) | 目标全文 | R02 |
| 312 | [Aidoku/Features/History/HistoryView+ViewModel.swift](<Aidoku/Features/History/HistoryView+ViewModel.swift>) | 目标全文 | R12 |
| 313 | [Aidoku/Features/History/HistoryView.swift](<Aidoku/Features/History/HistoryView.swift>) | 目标全文 | R12 |
| 314 | [Aidoku/Features/History/Models/HistoryEntry.swift](<Aidoku/Features/History/Models/HistoryEntry.swift>) | 目标全文 | R12 |
| 315 | [Aidoku/Features/History/Models/HistorySection.swift](<Aidoku/Features/History/Models/HistorySection.swift>) | 目标全文 | R12 |
| 316 | [Aidoku/Features/Library/AddToCategoryViewController.swift](<Aidoku/Features/Library/AddToCategoryViewController.swift>) | 目标全文 | R02 |
| 317 | [Aidoku/Features/Library/DownloadQueueView.swift](<Aidoku/Features/Library/DownloadQueueView.swift>) | 目标全文 | R02 |
| 318 | [Aidoku/Features/Library/LibraryCategorySelectionHeader.swift](<Aidoku/Features/Library/LibraryCategorySelectionHeader.swift>) | 目标全文 | R02 |
| 319 | [Aidoku/Features/Library/LibraryViewController.swift](<Aidoku/Features/Library/LibraryViewController.swift>) | 目标全文 | R02 |
| 320 | [Aidoku/Features/Library/LibraryViewModel.swift](<Aidoku/Features/Library/LibraryViewModel.swift>) | 目标全文 | R02 |
| 321 | [Aidoku/Features/Manga/ChapterListHeaderView.swift](<Aidoku/Features/Manga/ChapterListHeaderView.swift>) | 目标全文 | R02 |
| 322 | [Aidoku/Features/Manga/ChapterTableCell.swift](<Aidoku/Features/Manga/ChapterTableCell.swift>) | 目标全文 | R02 |
| 323 | [Aidoku/Features/Manga/ExpandableTextView.swift](<Aidoku/Features/Manga/ExpandableTextView.swift>) | 目标全文 | R02 |
| 324 | [Aidoku/Features/Manga/MangaCoverPageView.swift](<Aidoku/Features/Manga/MangaCoverPageView.swift>) | 目标全文 | R02 |
| 325 | [Aidoku/Features/Manga/MangaDetailsHeaderView.swift](<Aidoku/Features/Manga/MangaDetailsHeaderView.swift>) | 目标全文 | R02 |
| 326 | [Aidoku/Features/Manga/MangaView+ViewModel.swift](<Aidoku/Features/Manga/MangaView+ViewModel.swift>) | 目标全文 | R02 |
| 327 | [Aidoku/Features/Manga/MangaView.swift](<Aidoku/Features/Manga/MangaView.swift>) | 目标全文 | R02 |
| 328 | [Aidoku/Features/Manga/MangaViewController.swift](<Aidoku/Features/Manga/MangaViewController.swift>) | 目标全文 | R02 |
| 329 | [Aidoku/Features/Manga/Tracking/TrackerAddView.swift](<Aidoku/Features/Manga/Tracking/TrackerAddView.swift>) | 目标全文 | R02 |
| 330 | [Aidoku/Features/Manga/Tracking/TrackerListView.swift](<Aidoku/Features/Manga/Tracking/TrackerListView.swift>) | 目标全文 | R02 |
| 331 | [Aidoku/Features/Manga/Tracking/TrackerModalViewController.swift](<Aidoku/Features/Manga/Tracking/TrackerModalViewController.swift>) | 目标全文 | R02 |
| 332 | [Aidoku/Features/Manga/Tracking/TrackerSearchView.swift](<Aidoku/Features/Manga/Tracking/TrackerSearchView.swift>) | 目标全文 | R02 |
| 333 | [Aidoku/Features/Manga/Tracking/TrackerSettingOptionView.swift](<Aidoku/Features/Manga/Tracking/TrackerSettingOptionView.swift>) | 目标全文 | R02 |
| 334 | [Aidoku/Features/Manga/Tracking/TrackerSettingOptionViewCoordinator.swift](<Aidoku/Features/Manga/Tracking/TrackerSettingOptionViewCoordinator.swift>) | 目标全文 | R02 |
| 335 | [Aidoku/Features/Manga/Tracking/TrackerUnavailableItemView.swift](<Aidoku/Features/Manga/Tracking/TrackerUnavailableItemView.swift>) | 目标全文 | R02 |
| 336 | [Aidoku/Features/Manga/Tracking/TrackerView.swift](<Aidoku/Features/Manga/Tracking/TrackerView.swift>) | 目标全文 | R02 |
| 337 | [Aidoku/Features/Migration/MigrateResultsView.swift](<Aidoku/Features/Migration/MigrateResultsView.swift>) | 目标全文 | R02 |
| 338 | [Aidoku/Features/Migration/MigrateSelectDestinationView.swift](<Aidoku/Features/Migration/MigrateSelectDestinationView.swift>) | 目标全文 | R02 |
| 339 | [Aidoku/Features/Migration/MigrateSelectSeriesView.swift](<Aidoku/Features/Migration/MigrateSelectSeriesView.swift>) | 目标全文 | R02 |
| 340 | [Aidoku/Features/Migration/MigrateSingleSearchView.swift](<Aidoku/Features/Migration/MigrateSingleSearchView.swift>) | 目标全文 | R02 |
| 341 | [Aidoku/Features/Migration/MigrateSourcesView.swift](<Aidoku/Features/Migration/MigrateSourcesView.swift>) | 目标全文 | R02 |
| 342 | [Aidoku/Features/Reader/Page/MarkdownView.swift](<Aidoku/Features/Reader/Page/MarkdownView.swift>) | 目标全文 | R03 |
| 343 | [Aidoku/Features/Reader/Page/ReaderInfoPageView.swift](<Aidoku/Features/Reader/Page/ReaderInfoPageView.swift>) | 目标全文 | R03 |
| 344 | [Aidoku/Features/Reader/Page/ReaderPageDescriptionButtonView.swift](<Aidoku/Features/Reader/Page/ReaderPageDescriptionButtonView.swift>) | 目标全文 | R03 |
| 345 | [Aidoku/Features/Reader/Page/ReaderPageView.swift](<Aidoku/Features/Reader/Page/ReaderPageView.swift>) | 目标全文 | R03 |
| 346 | [Aidoku/Features/Reader/Page/ReaderTransitionNode.swift](<Aidoku/Features/Reader/Page/ReaderTransitionNode.swift>) | 目标全文 | R03 |
| 347 | [Aidoku/Features/Reader/Processing/CoverInterceptorProcessor.swift](<Aidoku/Features/Reader/Processing/CoverInterceptorProcessor.swift>) | 目标全文 | R03 |
| 348 | [Aidoku/Features/Reader/Processing/CropBordersProcessor.swift](<Aidoku/Features/Reader/Processing/CropBordersProcessor.swift>) | 目标全文 | R03 |
| 349 | [Aidoku/Features/Reader/Processing/DownsampleProcessor.swift](<Aidoku/Features/Reader/Processing/DownsampleProcessor.swift>) | 目标全文 | R03 |
| 350 | [Aidoku/Features/Reader/Processing/PageInterceptorProcessor.swift](<Aidoku/Features/Reader/Processing/PageInterceptorProcessor.swift>) | 目标全文 | R03 |
| 351 | [Aidoku/Features/Reader/Processing/UpscaleProcessor.swift](<Aidoku/Features/Reader/Processing/UpscaleProcessor.swift>) | 目标全文 | R03 |
| 352 | [Aidoku/Features/Reader/ReaderChapterListView.swift](<Aidoku/Features/Reader/ReaderChapterListView.swift>) | 目标全文 | R03 |
| 353 | [Aidoku/Features/Reader/ReaderHoldingDelegate.swift](<Aidoku/Features/Reader/ReaderHoldingDelegate.swift>) | 目标全文 | R03 |
| 354 | [Aidoku/Features/Reader/ReaderNavigationController.swift](<Aidoku/Features/Reader/ReaderNavigationController.swift>) | 目标全文 | R03 |
| 355 | [Aidoku/Features/Reader/ReaderPagePrefetcher.swift](<Aidoku/Features/Reader/ReaderPagePrefetcher.swift>) | 目标全文 | R03 |
| 356 | [Aidoku/Features/Reader/ReaderSettingsView.swift](<Aidoku/Features/Reader/ReaderSettingsView.swift>) | 目标全文 | R03 |
| 357 | [Aidoku/Features/Reader/ReaderTemporaryPageStore.swift](<Aidoku/Features/Reader/ReaderTemporaryPageStore.swift>) | 目标全文 | R03 |
| 358 | [Aidoku/Features/Reader/ReaderViewController.swift](<Aidoku/Features/Reader/ReaderViewController.swift>) | 目标全文 | R03 |
| 359 | [Aidoku/Features/Reader/Readers/Paged/PageBackground.swift](<Aidoku/Features/Reader/Readers/Paged/PageBackground.swift>) | 目标全文 | R03 |
| 360 | [Aidoku/Features/Reader/Readers/Paged/ReaderDoublePageViewController.swift](<Aidoku/Features/Reader/Readers/Paged/ReaderDoublePageViewController.swift>) | 目标全文 | R03 |
| 361 | [Aidoku/Features/Reader/Readers/Paged/ReaderPageViewController.swift](<Aidoku/Features/Reader/Readers/Paged/ReaderPageViewController.swift>) | 目标全文 | R03 |
| 362 | [Aidoku/Features/Reader/Readers/Paged/ReaderPagedViewController.swift](<Aidoku/Features/Reader/Readers/Paged/ReaderPagedViewController.swift>) | 目标全文 | R03 |
| 363 | [Aidoku/Features/Reader/Readers/Paged/ReaderPagedViewModel.swift](<Aidoku/Features/Reader/Readers/Paged/ReaderPagedViewModel.swift>) | 目标全文 | R03 |
| 364 | [Aidoku/Features/Reader/Readers/Paged/ZoomableScrollView.swift](<Aidoku/Features/Reader/Readers/Paged/ZoomableScrollView.swift>) | 目标全文 | R03 |
| 365 | [Aidoku/Features/Reader/Readers/ReaderReaderDelegate.swift](<Aidoku/Features/Reader/Readers/ReaderReaderDelegate.swift>) | 目标全文 | R03 |
| 366 | [Aidoku/Features/Reader/Readers/Text/Paged/ChapterTransitionViewController.swift](<Aidoku/Features/Reader/Readers/Text/Paged/ChapterTransitionViewController.swift>) | 目标全文 | R03 |
| 367 | [Aidoku/Features/Reader/Readers/Text/Paged/ReaderPagedTextViewController.swift](<Aidoku/Features/Reader/Readers/Text/Paged/ReaderPagedTextViewController.swift>) | 目标全文 | R03 |
| 368 | [Aidoku/Features/Reader/Readers/Text/Paged/TextDoublePageViewController.swift](<Aidoku/Features/Reader/Readers/Text/Paged/TextDoublePageViewController.swift>) | 目标全文 | R03 |
| 369 | [Aidoku/Features/Reader/Readers/Text/Paged/TextPaginator.swift](<Aidoku/Features/Reader/Readers/Text/Paged/TextPaginator.swift>) | 目标全文 | R03 |
| 370 | [Aidoku/Features/Reader/Readers/Text/Paged/TextSinglePageViewController.swift](<Aidoku/Features/Reader/Readers/Text/Paged/TextSinglePageViewController.swift>) | 目标全文 | R03 |
| 371 | [Aidoku/Features/Reader/Readers/Text/ReaderTextTheme.swift](<Aidoku/Features/Reader/Readers/Text/ReaderTextTheme.swift>) | 目标全文 | R03 |
| 372 | [Aidoku/Features/Reader/Readers/Text/ReaderTextViewModel.swift](<Aidoku/Features/Reader/Readers/Text/ReaderTextViewModel.swift>) | 目标全文 | R03 |
| 373 | [Aidoku/Features/Reader/Readers/Text/Scroll/HostingController.swift](<Aidoku/Features/Reader/Readers/Text/Scroll/HostingController.swift>) | 目标全文 | R03 |
| 374 | [Aidoku/Features/Reader/Readers/Text/Scroll/ReaderTextView.swift](<Aidoku/Features/Reader/Readers/Text/Scroll/ReaderTextView.swift>) | 目标全文 | R03 |
| 375 | [Aidoku/Features/Reader/Readers/Text/Scroll/ReaderTextViewController.swift](<Aidoku/Features/Reader/Readers/Text/Scroll/ReaderTextViewController.swift>) | 目标全文 | R03 |
| 376 | [Aidoku/Features/Reader/Readers/Webtoon/GIFImageNode.swift](<Aidoku/Features/Reader/Readers/Webtoon/GIFImageNode.swift>) | 目标全文 | R03 |
| 377 | [Aidoku/Features/Reader/Readers/Webtoon/HeightQueryable.swift](<Aidoku/Features/Reader/Readers/Webtoon/HeightQueryable.swift>) | 目标全文 | R03 |
| 378 | [Aidoku/Features/Reader/Readers/Webtoon/HostingNode.swift](<Aidoku/Features/Reader/Readers/Webtoon/HostingNode.swift>) | 目标全文 | R03 |
| 379 | [Aidoku/Features/Reader/Readers/Webtoon/ReaderPillarboxLayoutState.swift](<Aidoku/Features/Reader/Readers/Webtoon/ReaderPillarboxLayoutState.swift>) | 目标全文 | R03 |
| 380 | [Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonPageNode.swift](<Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonPageNode.swift>) | 目标全文 | R03 |
| 381 | [Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonTransitionNode.swift](<Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonTransitionNode.swift>) | 目标全文 | R03 |
| 382 | [Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonViewController.swift](<Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonViewController.swift>) | 目标全文 | R03 |
| 383 | [Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonViewModel.swift](<Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonViewModel.swift>) | 目标全文 | R03 |
| 384 | [Aidoku/Features/Reader/Readers/Webtoon/VerticalContentOffsetPreservingLayout.swift](<Aidoku/Features/Reader/Readers/Webtoon/VerticalContentOffsetPreservingLayout.swift>) | 目标全文 | R03 |
| 385 | [Aidoku/Features/Reader/Readers/Webtoon/Zooming/ZoomableCollectionView.swift](<Aidoku/Features/Reader/Readers/Webtoon/Zooming/ZoomableCollectionView.swift>) | 目标全文 | R03 |
| 386 | [Aidoku/Features/Reader/Readers/Webtoon/Zooming/ZoomableCollectionViewController.swift](<Aidoku/Features/Reader/Readers/Webtoon/Zooming/ZoomableCollectionViewController.swift>) | 目标全文 | R03 |
| 387 | [Aidoku/Features/Reader/Readers/Webtoon/Zooming/ZoomableLayoutProtocol.swift](<Aidoku/Features/Reader/Readers/Webtoon/Zooming/ZoomableLayoutProtocol.swift>) | 目标全文 | R03 |
| 388 | [Aidoku/Features/Reader/ReadingMode.swift](<Aidoku/Features/Reader/ReadingMode.swift>) | 目标全文 | R03 |
| 389 | [Aidoku/Features/Reader/Toolbar/LiquidLensView.swift](<Aidoku/Features/Reader/Toolbar/LiquidLensView.swift>) | 目标全文 | R03 |
| 390 | [Aidoku/Features/Reader/Toolbar/ReaderSliderView.swift](<Aidoku/Features/Reader/Toolbar/ReaderSliderView.swift>) | 目标全文 | R03 |
| 391 | [Aidoku/Features/Reader/Toolbar/ReaderToolbarView.swift](<Aidoku/Features/Reader/Toolbar/ReaderToolbarView.swift>) | 目标全文 | R03 |
| 392 | [Aidoku/Features/Search/SearchContentView+ViewModel.swift](<Aidoku/Features/Search/SearchContentView+ViewModel.swift>) | 目标全文 | R04 |
| 393 | [Aidoku/Features/Search/SearchContentView.swift](<Aidoku/Features/Search/SearchContentView.swift>) | 目标全文 | R04 |
| 394 | [Aidoku/Features/Search/SearchViewController.swift](<Aidoku/Features/Search/SearchViewController.swift>) | 目标全文 | R04 |
| 395 | [Aidoku/Features/Settings/Backups/AutomaticBackupsView.swift](<Aidoku/Features/Settings/Backups/AutomaticBackupsView.swift>) | 目标全文 | R06、R07、R09 |
| 396 | [Aidoku/Features/Settings/Backups/BackupContentView.swift](<Aidoku/Features/Settings/Backups/BackupContentView.swift>) | 目标全文 | R06、R07、R09 |
| 397 | [Aidoku/Features/Settings/Backups/BackupCreateView.swift](<Aidoku/Features/Settings/Backups/BackupCreateView.swift>) | 目标全文 | R06、R07、R09 |
| 398 | [Aidoku/Features/Settings/Backups/BackupsView.swift](<Aidoku/Features/Settings/Backups/BackupsView.swift>) | 目标全文 | R06、R07、R09 |
| 399 | [Aidoku/Features/Settings/Categories/CategoriesView.swift](<Aidoku/Features/Settings/Categories/CategoriesView.swift>) | 目标全文 | R06、R07、R09 |
| 400 | [Aidoku/Features/Settings/Categories/FilterGroupCreateView.swift](<Aidoku/Features/Settings/Categories/FilterGroupCreateView.swift>) | 目标全文 | R06、R07、R09 |
| 401 | [Aidoku/Features/Settings/Categories/FilterGroupsView.swift](<Aidoku/Features/Settings/Categories/FilterGroupsView.swift>) | 目标全文 | R06、R07、R09 |
| 402 | [Aidoku/Features/Settings/Dictionaries/DictionaryListView.swift](<Aidoku/Features/Settings/Dictionaries/DictionaryListView.swift>) | 目标全文 | R06、R07、R09、R12 |
| 403 | [Aidoku/Features/Settings/Dictionaries/DictionaryVocabDetailsView.swift](<Aidoku/Features/Settings/Dictionaries/DictionaryVocabDetailsView.swift>) | 目标全文 | R06、R07、R09、R12 |
| 404 | [Aidoku/Features/Settings/Dictionaries/DictionaryVocabListView.swift](<Aidoku/Features/Settings/Dictionaries/DictionaryVocabListView.swift>) | 目标全文 | R06、R07、R09、R12 |
| 405 | [Aidoku/Features/Settings/Dictionaries/FuriganaText.swift](<Aidoku/Features/Settings/Dictionaries/FuriganaText.swift>) | 目标全文 | R06、R07、R09、R12 |
| 406 | [Aidoku/Features/Settings/Downloads/DownloadedMangaView+ViewModel.swift](<Aidoku/Features/Settings/Downloads/DownloadedMangaView+ViewModel.swift>) | 目标全文 | R06、R07、R09 |
| 407 | [Aidoku/Features/Settings/Downloads/DownloadedMangaView.swift](<Aidoku/Features/Settings/Downloads/DownloadedMangaView.swift>) | 目标全文 | R06、R07、R09 |
| 408 | [Aidoku/Features/Settings/Downloads/DownloadsView+ViewModel.swift](<Aidoku/Features/Settings/Downloads/DownloadsView+ViewModel.swift>) | 目标全文 | R06、R07、R09 |
| 409 | [Aidoku/Features/Settings/Downloads/DownloadsView.swift](<Aidoku/Features/Settings/Downloads/DownloadsView.swift>) | 目标全文 | R06、R07、R09 |
| 410 | [Aidoku/Features/Settings/Insights/HeatmapView.swift](<Aidoku/Features/Settings/Insights/HeatmapView.swift>) | 目标全文 | R06、R07、R09 |
| 411 | [Aidoku/Features/Settings/Insights/InsightPlatterView.swift](<Aidoku/Features/Settings/Insights/InsightPlatterView.swift>) | 目标全文 | R06、R07、R09 |
| 412 | [Aidoku/Features/Settings/Insights/InsightsView.swift](<Aidoku/Features/Settings/Insights/InsightsView.swift>) | 目标全文 | R06、R07、R09 |
| 413 | [Aidoku/Features/Settings/Insights/StatsGridView.swift](<Aidoku/Features/Settings/Insights/StatsGridView.swift>) | 目标全文 | R06、R07、R09 |
| 414 | [Aidoku/Features/Settings/Insights/YearlyMonthChartView.swift](<Aidoku/Features/Settings/Insights/YearlyMonthChartView.swift>) | 目标全文 | R06、R07、R09 |
| 415 | [Aidoku/Features/Settings/LogViewController.swift](<Aidoku/Features/Settings/LogViewController.swift>) | 目标全文 | R06、R07、R09 |
| 416 | [Aidoku/Features/Settings/SettingSearchResult.swift](<Aidoku/Features/Settings/SettingSearchResult.swift>) | 目标全文 | R06、R07、R09 |
| 417 | [Aidoku/Features/Settings/Settings.swift](<Aidoku/Features/Settings/Settings.swift>) | 目标全文 | R06、R07、R09 |
| 418 | [Aidoku/Features/Settings/SettingsAboutView.swift](<Aidoku/Features/Settings/SettingsAboutView.swift>) | 目标全文 | R06、R07、R09 |
| 419 | [Aidoku/Features/Settings/SettingsTrackingView.swift](<Aidoku/Features/Settings/SettingsTrackingView.swift>) | 目标全文 | R06、R07、R09 |
| 420 | [Aidoku/Features/Settings/SettingsView.swift](<Aidoku/Features/Settings/SettingsView.swift>) | 目标全文 | R06、R07、R09 |
| 421 | [Aidoku/Features/Settings/SourceListsView.swift](<Aidoku/Features/Settings/SourceListsView.swift>) | 目标全文 | R06、R07、R09 |
| 422 | [Aidoku/Features/Settings/TapZonesSelectView.swift](<Aidoku/Features/Settings/TapZonesSelectView.swift>) | 目标全文 | R06、R07、R09 |
| 423 | [Aidoku/Features/Settings/TitleTranslation.swift](<Aidoku/Features/Settings/TitleTranslation.swift>) | 目标全文 | R06、R07、R09 |
| 424 | [Aidoku/Features/Settings/UpscaleModelListView.swift](<Aidoku/Features/Settings/UpscaleModelListView.swift>) | 目标全文 | R06、R07、R09 |
| 425 | [Aidoku/Features/Source/Error/ErrorView.swift](<Aidoku/Features/Source/Error/ErrorView.swift>) | 目标全文 | R04 |
| 426 | [Aidoku/Features/Source/Error/SourceErrorView.swift](<Aidoku/Features/Source/Error/SourceErrorView.swift>) | 目标全文 | R04 |
| 427 | [Aidoku/Features/Source/Filter/CheckFilterView.swift](<Aidoku/Features/Source/Filter/CheckFilterView.swift>) | 目标全文 | R04 |
| 428 | [Aidoku/Features/Source/Filter/FilterBadgeView.swift](<Aidoku/Features/Source/Filter/FilterBadgeView.swift>) | 目标全文 | R04 |
| 429 | [Aidoku/Features/Source/Filter/FilterHeaderView.swift](<Aidoku/Features/Source/Filter/FilterHeaderView.swift>) | 目标全文 | R04 |
| 430 | [Aidoku/Features/Source/Filter/FilterLabelView.swift](<Aidoku/Features/Source/Filter/FilterLabelView.swift>) | 目标全文 | R04 |
| 431 | [Aidoku/Features/Source/Filter/FilterListSheetView.swift](<Aidoku/Features/Source/Filter/FilterListSheetView.swift>) | 目标全文 | R04 |
| 432 | [Aidoku/Features/Source/Filter/HCollectionGrid.swift](<Aidoku/Features/Source/Filter/HCollectionGrid.swift>) | 目标全文 | R04 |
| 433 | [Aidoku/Features/Source/Filter/MultiSelectFilterView.swift](<Aidoku/Features/Source/Filter/MultiSelectFilterView.swift>) | 目标全文 | R04 |
| 434 | [Aidoku/Features/Source/Filter/SavedSearch.swift](<Aidoku/Features/Source/Filter/SavedSearch.swift>) | 目标全文 | R04 |
| 435 | [Aidoku/Features/Source/Filter/SelectFilterView.swift](<Aidoku/Features/Source/Filter/SelectFilterView.swift>) | 目标全文 | R04 |
| 436 | [Aidoku/Features/Source/Filter/SortFilterView.swift](<Aidoku/Features/Source/Filter/SortFilterView.swift>) | 目标全文 | R04 |
| 437 | [Aidoku/Features/Source/Filter/WrappingHStack.swift](<Aidoku/Features/Source/Filter/WrappingHStack.swift>) | 目标全文 | R04 |
| 438 | [Aidoku/Features/Source/Home/Carousel.swift](<Aidoku/Features/Source/Home/Carousel.swift>) | 目标全文 | R04 |
| 439 | [Aidoku/Features/Source/Home/CollectionView.swift](<Aidoku/Features/Source/Home/CollectionView.swift>) | 目标全文 | R04 |
| 440 | [Aidoku/Features/Source/Home/HomeComponents/HomeBigScrollerView.swift](<Aidoku/Features/Source/Home/HomeComponents/HomeBigScrollerView.swift>) | 目标全文 | R04 |
| 441 | [Aidoku/Features/Source/Home/HomeComponents/HomeChapterListView.swift](<Aidoku/Features/Source/Home/HomeComponents/HomeChapterListView.swift>) | 目标全文 | R04 |
| 442 | [Aidoku/Features/Source/Home/HomeComponents/HomeFiltersView.swift](<Aidoku/Features/Source/Home/HomeComponents/HomeFiltersView.swift>) | 目标全文 | R04 |
| 443 | [Aidoku/Features/Source/Home/HomeComponents/HomeImageScrollerView.swift](<Aidoku/Features/Source/Home/HomeComponents/HomeImageScrollerView.swift>) | 目标全文 | R04 |
| 444 | [Aidoku/Features/Source/Home/HomeComponents/HomeLinksView.swift](<Aidoku/Features/Source/Home/HomeComponents/HomeLinksView.swift>) | 目标全文 | R04 |
| 445 | [Aidoku/Features/Source/Home/HomeComponents/HomeListView.swift](<Aidoku/Features/Source/Home/HomeComponents/HomeListView.swift>) | 目标全文 | R04 |
| 446 | [Aidoku/Features/Source/Home/HomeComponents/HomeScrollerView.swift](<Aidoku/Features/Source/Home/HomeComponents/HomeScrollerView.swift>) | 目标全文 | R04 |
| 447 | [Aidoku/Features/Source/Home/HomeComponents/TitleView.swift](<Aidoku/Features/Source/Home/HomeComponents/TitleView.swift>) | 目标全文 | R04 |
| 448 | [Aidoku/Features/Source/Home/HomeGridView.swift](<Aidoku/Features/Source/Home/HomeGridView.swift>) | 目标全文 | R04 |
| 449 | [Aidoku/Features/Source/Home/MangaGridButtonStyle.swift](<Aidoku/Features/Source/Home/MangaGridButtonStyle.swift>) | 目标全文 | R04 |
| 450 | [Aidoku/Features/Source/Legacy/Filters/FilterCell.swift](<Aidoku/Features/Source/Legacy/Filters/FilterCell.swift>) | 目标全文 | R04 |
| 451 | [Aidoku/Features/Source/Legacy/Filters/FilterModalViewController.swift](<Aidoku/Features/Source/Legacy/Filters/FilterModalViewController.swift>) | 目标全文 | R04 |
| 452 | [Aidoku/Features/Source/Legacy/Filters/FilterStackView.swift](<Aidoku/Features/Source/Legacy/Filters/FilterStackView.swift>) | 目标全文 | R04 |
| 453 | [Aidoku/Features/Source/Legacy/Info/SourceInfoHeaderView.swift](<Aidoku/Features/Source/Legacy/Info/SourceInfoHeaderView.swift>) | 目标全文 | R04 |
| 454 | [Aidoku/Features/Source/Legacy/Info/SourceInfoViewController.swift](<Aidoku/Features/Source/Legacy/Info/SourceInfoViewController.swift>) | 目标全文 | R04 |
| 455 | [Aidoku/Features/Source/Legacy/MangaListSelectionHeader.swift](<Aidoku/Features/Source/Legacy/MangaListSelectionHeader.swift>) | 目标全文 | R04 |
| 456 | [Aidoku/Features/Source/Legacy/Settings/SegmentTableViewCell.swift](<Aidoku/Features/Source/Legacy/Settings/SegmentTableViewCell.swift>) | 目标全文 | R04 |
| 457 | [Aidoku/Features/Source/Legacy/Settings/SettingSelectViewController.swift](<Aidoku/Features/Source/Legacy/Settings/SettingSelectViewController.swift>) | 目标全文 | R04 |
| 458 | [Aidoku/Features/Source/Legacy/Settings/SettingsTableViewController.swift](<Aidoku/Features/Source/Legacy/Settings/SettingsTableViewController.swift>) | 目标全文 | R04 |
| 459 | [Aidoku/Features/Source/Legacy/Settings/StepperTableViewCell.swift](<Aidoku/Features/Source/Legacy/Settings/StepperTableViewCell.swift>) | 目标全文 | R04 |
| 460 | [Aidoku/Features/Source/Legacy/Settings/TextInputTableViewCell.swift](<Aidoku/Features/Source/Legacy/Settings/TextInputTableViewCell.swift>) | 目标全文 | R04 |
| 461 | [Aidoku/Features/Source/Legacy/SourceViewController.swift](<Aidoku/Features/Source/Legacy/SourceViewController.swift>) | 目标全文 | R04 |
| 462 | [Aidoku/Features/Source/Legacy/SourceViewModel.swift](<Aidoku/Features/Source/Legacy/SourceViewModel.swift>) | 目标全文 | R04 |
| 463 | [Aidoku/Features/Source/ListingsHeaderView.swift](<Aidoku/Features/Source/ListingsHeaderView.swift>) | 目标全文 | R04 |
| 464 | [Aidoku/Features/Source/LocalFileImportView.swift](<Aidoku/Features/Source/LocalFileImportView.swift>) | 目标全文 | R04 |
| 465 | [Aidoku/Features/Source/MangaListViewController.swift](<Aidoku/Features/Source/MangaListViewController.swift>) | 目标全文 | R04 |
| 466 | [Aidoku/Features/Source/NewSourceViewController.swift](<Aidoku/Features/Source/NewSourceViewController.swift>) | 目标全文 | R04 |
| 467 | [Aidoku/Features/Source/SearchFilterHeaderView.swift](<Aidoku/Features/Source/SearchFilterHeaderView.swift>) | 目标全文 | R04 |
| 468 | [Aidoku/Features/Source/Settings/SourceSettingsView.swift](<Aidoku/Features/Source/Settings/SourceSettingsView.swift>) | 目标全文 | R04 |
| 469 | [Aidoku/Features/Source/Settings/SourceTableCell.swift](<Aidoku/Features/Source/Settings/SourceTableCell.swift>) | 目标全文 | R04 |
| 470 | [Aidoku/Features/Source/SourceHomeContentView.swift](<Aidoku/Features/Source/SourceHomeContentView.swift>) | 目标全文 | R04 |
| 471 | [Aidoku/Features/Source/SourceHomeSkeletonView.swift](<Aidoku/Features/Source/SourceHomeSkeletonView.swift>) | 目标全文 | R04 |
| 472 | [Aidoku/Features/Source/SourceListingViewController.swift](<Aidoku/Features/Source/SourceListingViewController.swift>) | 目标全文 | R04 |
| 473 | [Aidoku/Features/Source/SourceSearchViewController.swift](<Aidoku/Features/Source/SourceSearchViewController.swift>) | 目标全文 | R04 |
| 474 | [Aidoku/Features/Source/SourceSearchViewModel.swift](<Aidoku/Features/Source/SourceSearchViewModel.swift>) | 目标全文 | R04 |
| 475 | [Aidoku/Features/Updates/MangaUpdateItemView.swift](<Aidoku/Features/Updates/MangaUpdateItemView.swift>) | 目标全文 | R06、R07、R10 |
| 476 | [Aidoku/Features/Updates/MangaUpdatesView.swift](<Aidoku/Features/Updates/MangaUpdatesView.swift>) | 目标全文 | R06、R07、R10 |

### 当前测试与 Support（38＋1）

当前glob/Node清单是38个测试Swift＋1个Support。[测试接口报告](<AUDIT_TEST_INTERFACES_ASSIST3.md>) 页头/结尾仍写“36测试＋1Support”，但当前逐文件表实际已列37个测试路径，表内定义数合计161；再加Support共38路径。相对该实际表，当前只新增 [AidokuTests/UpdatesRegressionTests.swift](<AidokuTests/UpdatesRegressionTests.swift>) 1个测试文件，旧表路径缺失0。下表只清点存在性及历史表收录，不声称新增测试接口或运行验证已完成。

| # | 路径 | 清点分类/旧报告表 |
|---:|---|---|
| 1 | [AidokuTests/ArchiveTests.swift](<AidokuTests/ArchiveTests.swift>) | 测试；已列旧报告逐文件表 |
| 2 | [AidokuTests/BackupValidationTests.swift](<AidokuTests/BackupValidationTests.swift>) | 测试；已列旧报告逐文件表 |
| 3 | [AidokuTests/BlockingTaskTests.swift](<AidokuTests/BlockingTaskTests.swift>) | 测试；已列旧报告逐文件表 |
| 4 | [AidokuTests/CarouselTests.swift](<AidokuTests/CarouselTests.swift>) | 测试；已列旧报告逐文件表 |
| 5 | [AidokuTests/ComicInfoTests.swift](<AidokuTests/ComicInfoTests.swift>) | 测试；已列旧报告逐文件表 |
| 6 | [AidokuTests/CoverRecoveryTests.swift](<AidokuTests/CoverRecoveryTests.swift>) | 测试；已列旧报告逐文件表 |
| 7 | [AidokuTests/DatabaseRegressionTests.swift](<AidokuTests/DatabaseRegressionTests.swift>) | 测试；已列旧报告逐文件表 |
| 8 | [AidokuTests/DictionaryPopupRegressionTests.swift](<AidokuTests/DictionaryPopupRegressionTests.swift>) | 测试；已列旧报告逐文件表 |
| 9 | [AidokuTests/DictionaryRegressionTests.swift](<AidokuTests/DictionaryRegressionTests.swift>) | 测试；已列旧报告逐文件表 |
| 10 | [AidokuTests/DownloadBackgroundTaskTests.swift](<AidokuTests/DownloadBackgroundTaskTests.swift>) | 测试；已列旧报告逐文件表 |
| 11 | [AidokuTests/DownloadQueueCancellationTests.swift](<AidokuTests/DownloadQueueCancellationTests.swift>) | 测试；已列旧报告逐文件表 |
| 12 | [AidokuTests/DownloadStorageRegressionTests.swift](<AidokuTests/DownloadStorageRegressionTests.swift>) | 测试；已列旧报告逐文件表 |
| 13 | [AidokuTests/FeatureStateRegressionTests.swift](<AidokuTests/FeatureStateRegressionTests.swift>) | 测试；已列旧报告逐文件表 |
| 14 | [AidokuTests/GlobalSearchSourceReplacementTests.swift](<AidokuTests/GlobalSearchSourceReplacementTests.swift>) | 测试；已列旧报告逐文件表 |
| 15 | [AidokuTests/JSONAnyValueTests.swift](<AidokuTests/JSONAnyValueTests.swift>) | 测试；已列旧报告逐文件表 |
| 16 | [AidokuTests/LegacyConversionTests.swift](<AidokuTests/LegacyConversionTests.swift>) | 测试；已列旧报告逐文件表 |
| 17 | [AidokuTests/LegacyResidualRegressionTests.swift](<AidokuTests/LegacyResidualRegressionTests.swift>) | 测试；已列旧报告逐文件表 |
| 18 | [AidokuTests/LegacySourceSettingsTests.swift](<AidokuTests/LegacySourceSettingsTests.swift>) | 测试；已列旧报告逐文件表 |
| 19 | [AidokuTests/LibraryMigrationRegressionTests.swift](<AidokuTests/LibraryMigrationRegressionTests.swift>) | 测试；已列旧报告逐文件表 |
| 20 | [AidokuTests/LocalFileNameParserTests.swift](<AidokuTests/LocalFileNameParserTests.swift>) | 测试；已列旧报告逐文件表 |
| 21 | [AidokuTests/LogStoreTests.swift](<AidokuTests/LogStoreTests.swift>) | 测试；已列旧报告逐文件表 |
| 22 | [AidokuTests/OAuthLoginFlowTests.swift](<AidokuTests/OAuthLoginFlowTests.swift>) | 测试；已列旧报告逐文件表 |
| 23 | [AidokuTests/PageBackgroundTests.swift](<AidokuTests/PageBackgroundTests.swift>) | 测试；已列旧报告逐文件表 |
| 24 | [AidokuTests/PageProcessorTests.swift](<AidokuTests/PageProcessorTests.swift>) | 测试；已列旧报告逐文件表 |
| 25 | [AidokuTests/PartialDownloadTests.swift](<AidokuTests/PartialDownloadTests.swift>) | 测试；已列旧报告逐文件表 |
| 26 | [AidokuTests/ReaderControllerRegressionTests.swift](<AidokuTests/ReaderControllerRegressionTests.swift>) | 测试；已列旧报告逐文件表 |
| 27 | [AidokuTests/ReaderImageProcessingTests.swift](<AidokuTests/ReaderImageProcessingTests.swift>) | 测试；已列旧报告逐文件表 |
| 28 | [AidokuTests/ReaderPageLoadingTests.swift](<AidokuTests/ReaderPageLoadingTests.swift>) | 测试；已列旧报告逐文件表 |
| 29 | [AidokuTests/SearchPaginationTests.swift](<AidokuTests/SearchPaginationTests.swift>) | 测试；已列旧报告逐文件表 |
| 30 | [AidokuTests/SettingsWebViewLifecycleTests.swift](<AidokuTests/SettingsWebViewLifecycleTests.swift>) | 测试；已列旧报告逐文件表 |
| 31 | [AidokuTests/SourceLanguageTests.swift](<AidokuTests/SourceLanguageTests.swift>) | 测试；已列旧报告逐文件表 |
| 32 | [AidokuTests/SourceMigrationFileTests.swift](<AidokuTests/SourceMigrationFileTests.swift>) | 测试；已列旧报告逐文件表 |
| 33 | [AidokuTests/SourceWebsiteURLTests.swift](<AidokuTests/SourceWebsiteURLTests.swift>) | 测试；已列旧报告逐文件表 |
| 34 | [AidokuTests/TextPaginatorTests.swift](<AidokuTests/TextPaginatorTests.swift>) | 测试；已列旧报告逐文件表 |
| 35 | [AidokuTests/TrackerSyncTests.swift](<AidokuTests/TrackerSyncTests.swift>) | 测试；已列旧报告逐文件表 |
| 36 | [AidokuTests/UpdatesRegressionTests.swift](<AidokuTests/UpdatesRegressionTests.swift>) | 测试；新增差集，旧表未列 |
| 37 | [AidokuTests/VerticalReaderLayoutTests.swift](<AidokuTests/VerticalReaderLayoutTests.swift>) | 测试；已列旧报告逐文件表 |
| 38 | [AidokuTests/WaterfallLayoutTests.swift](<AidokuTests/WaterfallLayoutTests.swift>) | 测试；已列旧报告逐文件表 |
| S1 | [AidokuTests/Support/TestableSource.swift](<AidokuTests/Support/TestableSource.swift>) | Support；独立于38测试，已列旧报告 |

### 快照与验证边界

- glob完整输出515路径与Node递归清单逐路径比较：仅glob有0、仅Node有0；515＝476＋38＋1。生产目录差集满足476＝395＋81＝399＋77；正式/拓展缺口相差的正是X01四路径。
- 源报告逐文件表路径均真实存在，按规范化路径去重；本汇总原W65表仍为76个唯一目标，保留审查细节和a1更新的A1/A2修复状态。
- 本次核实的是“实际文件清单与落盘覆盖证据的对应”。报告行数、SHA及结论来自各自阅读快照；并行代码修复后路径仍相同，不表示改后全文件均已重读。App最新950/1575行与本次清点一致；其余旧行数不包装成当前全文认证。
- 本轮没有Swift/Xcode原生构建、类型检查、单元/UI测试或设备性能验证；覆盖完成与无缺陷、所有问题已修复、原生测试通过是不同结论。

来源快照SHA-256如下。R06为追加本节前的原汇总快照，避免自引用哈希；其余均为核对时文件内容。

| 来源 | SHA-256 |
|---|---|
| R01 | 14213391007a6899a46ccfe0525b310ae0f68d4e091998213a19b60f825cdff3 |
| R02 | d2f3874fa6958b63c9f6d2e46433b06b124bfc3e387b78929c61d457f813b97e |
| R03 | 1aa95fe868702372a8f47bc1c91195351856a26f9eb830fcf60b730aa1753d21 |
| R04 | 6e1de3ef040c8e0b11d8a77fde725c1077b1648bcfce288ba3e3efd3981c040b |
| R05 | 002ba312726589ec7f122d4e94392eb0c9eedf71e1313508064b9eb1a0b69590 |
| R06 | 372fd94931a3d512d20c720478a6b269b673e5c539ee7633ddbbe9633c686cad |
| R07 | e09dbeb6dd1b0397788fb04afc3f704c168b6b2e4c3179b75b26f97c4bc49bcf |
| R08 | 0cf15c79f8254df8c2f1fe7a903671bed3a99c40f31df09a8011ebc808805064 |
| R08副本 | 0cf15c79f8254df8c2f1fe7a903671bed3a99c40f31df09a8011ebc808805064 |
| R09 | 5d9b3d376652804a4a443b624eaa0635e1412624dc3cf2fb994653d5203e64c2 |
| R10 | d9181a89d1b413fcdd4e9e4df0ccf565d563b9c0d639b2bbad6b31c42d28e978 |
| R11 | f35009c7167b700baf913539e4ed0cb9c4f83e8606855c789857de40b6c72029 |
| R12 | 085765e7190ab599c467f25c6c024bc08c91e1d7502fe3740e8b5456cf73a6ec |
| T01 测试接口报告 | 4ed2721fe7cbcc2523d2197073c3e224375ba65194facd5f9b66fae761b2091d |
| H01 旧Core/Sources/Tracking报告 | 9cbac14926817ac85ba2bf272a4bf2461804e993a67592350e0ff0e784d0177c |
| H02 项目总述 | 1211fd323faae5f29cbaf9d877aa6058e8f6a0e582087c9955dac9e29dcd3a86 |

## 主审当前全仓正式覆盖表（476/476）

生成时间：2026-12-11T15:09:48.839Z。生产476个路径逐一存在；旧W103正式395项＋原缺口中的Sources38＋Tracking35＋Extensions8＝476。Tracking主审20项是R14子集，不再额外加20；Browse范围外4项同样已经由R13/R14正式目标表覆盖，不重复加数。

| 新来源 | 报告 | 生产路径数 |
|---|---|---:|
| R13 | [Sources全文最终报告](<AUDIT_SOURCES_FINAL.md>) | 38 |
| R14 | [Tracking全文最终报告](<AUDIT_TRACKING_FINAL.md>) | 35 |
| R15 | [Extensions全文补证](<AUDIT_EXTENSIONS_FINAL.md>) | 8 |

R01–R12含义同历史来源表；每个路径保留原目标来源或指定新增正式来源，测试不进入生产分母。此表证明明确全文阅读的路径覆盖，修复完成和原生验证另列。Sources事务、OAuth生命周期、分类批量事务、Cloudflare清理及增强跟踪关闭代次修复均已完成静态收尾，并有对应专测源码；按用户“查完再提交”的顺序进入最终提交阶段。

最近文本扫描2026-12-11T15:08:45.608Z：530 Swift＝476生产＋53测试＋1 Support，277个@Test声明和10个XCTest方法；诊断0。宏统计已修正同一行@MainActor @Test漏计；当前为停止源码修改后的稳定快照。无Swift编译、Swift测试执行或设备测量。

| # | 仓库相对路径 | 全文覆盖状态 | 正式来源 |
|---:|---|---|---|
| 1 | [Aidoku/App/AppDelegate.swift](<Aidoku/App/AppDelegate.swift>) | 目标全文 | R06、R08、R08副本 |
| 2 | [Aidoku/App/Common/AsyncDisplayKit/BaseCollectionViewController.swift](<Aidoku/App/Common/AsyncDisplayKit/BaseCollectionViewController.swift>) | 目标全文 | R01 |
| 3 | [Aidoku/App/Common/AsyncDisplayKit/BaseObservingCellNode.swift](<Aidoku/App/Common/AsyncDisplayKit/BaseObservingCellNode.swift>) | 目标全文 | R01 |
| 4 | [Aidoku/App/Common/AsyncDisplayKit/BaseObservingViewController.swift](<Aidoku/App/Common/AsyncDisplayKit/BaseObservingViewController.swift>) | 目标全文 | R01 |
| 5 | [Aidoku/App/Common/AsyncDisplayKit/BaseTableViewController.swift](<Aidoku/App/Common/AsyncDisplayKit/BaseTableViewController.swift>) | 目标全文 | R01 |
| 6 | [Aidoku/App/Common/AsyncDisplayKit/BaseViewController.swift](<Aidoku/App/Common/AsyncDisplayKit/BaseViewController.swift>) | 目标全文 | R01 |
| 7 | [Aidoku/App/Common/Manga/CoverAspectCache.swift](<Aidoku/App/Common/Manga/CoverAspectCache.swift>) | 目标全文 | R01 |
| 8 | [Aidoku/App/Common/Manga/CoverRecovery.swift](<Aidoku/App/Common/Manga/CoverRecovery.swift>) | 目标全文 | R01 |
| 9 | [Aidoku/App/Common/Manga/MangaCollectionViewController.swift](<Aidoku/App/Common/Manga/MangaCollectionViewController.swift>) | 目标全文 | R01 |
| 10 | [Aidoku/App/Common/Manga/OldMangaCollectionViewController.swift](<Aidoku/App/Common/Manga/OldMangaCollectionViewController.swift>) | 目标全文 | R01 |
| 11 | [Aidoku/App/Common/Manga/SwiftUI/MangaCoverView.swift](<Aidoku/App/Common/Manga/SwiftUI/MangaCoverView.swift>) | 目标全文 | R01 |
| 12 | [Aidoku/App/Common/Manga/SwiftUI/MangaGridItem.swift](<Aidoku/App/Common/Manga/SwiftUI/MangaGridItem.swift>) | 目标全文 | R01 |
| 13 | [Aidoku/App/Common/Manga/SwiftUI/MangaWaterfallGridItem.swift](<Aidoku/App/Common/Manga/SwiftUI/MangaWaterfallGridItem.swift>) | 目标全文 | R01 |
| 14 | [Aidoku/App/Common/Manga/UIKit/DoubleBadgeView.swift](<Aidoku/App/Common/Manga/UIKit/DoubleBadgeView.swift>) | 目标全文 | R01 |
| 15 | [Aidoku/App/Common/Manga/UIKit/MangaGridCell.swift](<Aidoku/App/Common/Manga/UIKit/MangaGridCell.swift>) | 目标全文 | R01 |
| 16 | [Aidoku/App/Common/Manga/UIKit/MangaListCell.swift](<Aidoku/App/Common/Manga/UIKit/MangaListCell.swift>) | 目标全文 | R01 |
| 17 | [Aidoku/App/Common/Manga/UIKit/MangaWaterfallCell.swift](<Aidoku/App/Common/Manga/UIKit/MangaWaterfallCell.swift>) | 目标全文 | R01 |
| 18 | [Aidoku/App/Common/Manga/UIKit/MangaWaterfallLayout.swift](<Aidoku/App/Common/Manga/UIKit/MangaWaterfallLayout.swift>) | 目标全文 | R01 |
| 19 | [Aidoku/App/Common/Settings/LoginShimViewController.swift](<Aidoku/App/Common/Settings/LoginShimViewController.swift>) | 目标全文 | R06 |
| 20 | [Aidoku/App/Common/Settings/SettingHeaderView.swift](<Aidoku/App/Common/Settings/SettingHeaderView.swift>) | 目标全文 | R06 |
| 21 | [Aidoku/App/Common/Settings/SettingView+Environment.swift](<Aidoku/App/Common/Settings/SettingView+Environment.swift>) | 目标全文 | R06 |
| 22 | [Aidoku/App/Common/Settings/SettingView.swift](<Aidoku/App/Common/Settings/SettingView.swift>) | 目标全文 | R06、R08、R08副本 |
| 23 | [Aidoku/App/Common/Settings/UserDefaultsObserver.swift](<Aidoku/App/Common/Settings/UserDefaultsObserver.swift>) | 目标全文 | R06 |
| 24 | [Aidoku/App/Common/Settings/WebView.swift](<Aidoku/App/Common/Settings/WebView.swift>) | 目标全文 | R06 |
| 25 | [Aidoku/App/Common/SwiftUI/ButtonStyles/BetterBorderedButtonStyle.swift](<Aidoku/App/Common/SwiftUI/ButtonStyles/BetterBorderedButtonStyle.swift>) | 目标全文 | R01 |
| 26 | [Aidoku/App/Common/SwiftUI/ButtonStyles/DarkOverlayButtonStyle.swift](<Aidoku/App/Common/SwiftUI/ButtonStyles/DarkOverlayButtonStyle.swift>) | 目标全文 | R01 |
| 27 | [Aidoku/App/Common/SwiftUI/ButtonStyles/ListButtonStyle.swift](<Aidoku/App/Common/SwiftUI/ButtonStyles/ListButtonStyle.swift>) | 目标全文 | R01 |
| 28 | [Aidoku/App/Common/SwiftUI/ButtonStyles/SelectHighlightButtonStyle.swift](<Aidoku/App/Common/SwiftUI/ButtonStyles/SelectHighlightButtonStyle.swift>) | 目标全文 | R01 |
| 29 | [Aidoku/App/Common/SwiftUI/Images/SourceIconView.swift](<Aidoku/App/Common/SwiftUI/Images/SourceIconView.swift>) | 目标全文 | R01 |
| 30 | [Aidoku/App/Common/SwiftUI/Images/SourceImageView.swift](<Aidoku/App/Common/SwiftUI/Images/SourceImageView.swift>) | 目标全文 | R01 |
| 31 | [Aidoku/App/Common/SwiftUI/LargeButton.swift](<Aidoku/App/Common/SwiftUI/LargeButton.swift>) | 目标全文 | R01 |
| 32 | [Aidoku/App/Common/SwiftUI/ListDivider.swift](<Aidoku/App/Common/SwiftUI/ListDivider.swift>) | 目标全文 | R01 |
| 33 | [Aidoku/App/Common/SwiftUI/Modifiers/ClearStaleListSelection.swift](<Aidoku/App/Common/SwiftUI/Modifiers/ClearStaleListSelection.swift>) | 目标全文 | R01 |
| 34 | [Aidoku/App/Common/SwiftUI/Modifiers/CustomSearchable.swift](<Aidoku/App/Common/SwiftUI/Modifiers/CustomSearchable.swift>) | 目标全文 | R01 |
| 35 | [Aidoku/App/Common/SwiftUI/Modifiers/InterfaceOrientationsViewModifier.swift](<Aidoku/App/Common/SwiftUI/Modifiers/InterfaceOrientationsViewModifier.swift>) | 目标全文 | R01 |
| 36 | [Aidoku/App/Common/SwiftUI/Modifiers/KeyboardOffsetDetector.swift](<Aidoku/App/Common/SwiftUI/Modifiers/KeyboardOffsetDetector.swift>) | 目标全文 | R01 |
| 37 | [Aidoku/App/Common/SwiftUI/Modifiers/OnReportScrollVisibilityChange.swift](<Aidoku/App/Common/SwiftUI/Modifiers/OnReportScrollVisibilityChange.swift>) | 目标全文 | R01 |
| 38 | [Aidoku/App/Common/SwiftUI/Modifiers/RestoreListSelectionOnAppear.swift](<Aidoku/App/Common/SwiftUI/Modifiers/RestoreListSelectionOnAppear.swift>) | 目标全文 | R01 |
| 39 | [Aidoku/App/Common/SwiftUI/Modifiers/Shimmer.swift](<Aidoku/App/Common/SwiftUI/Modifiers/Shimmer.swift>) | 目标全文 | R01 |
| 40 | [Aidoku/App/Common/SwiftUI/Navbar/CloseButton.swift](<Aidoku/App/Common/SwiftUI/Navbar/CloseButton.swift>) | 目标全文 | R01 |
| 41 | [Aidoku/App/Common/SwiftUI/Navbar/DoneButton.swift](<Aidoku/App/Common/SwiftUI/Navbar/DoneButton.swift>) | 目标全文 | R01 |
| 42 | [Aidoku/App/Common/SwiftUI/Navbar/MoreIcon.swift](<Aidoku/App/Common/SwiftUI/Navbar/MoreIcon.swift>) | 目标全文 | R01 |
| 43 | [Aidoku/App/Common/SwiftUI/TextField/ClearFieldButton.swift](<Aidoku/App/Common/SwiftUI/TextField/ClearFieldButton.swift>) | 目标全文 | R01 |
| 44 | [Aidoku/App/Common/SwiftUI/TextField/TextFieldWrapper.swift](<Aidoku/App/Common/SwiftUI/TextField/TextFieldWrapper.swift>) | 目标全文 | R01 |
| 45 | [Aidoku/App/Common/SwiftUI/UnavailableView.swift](<Aidoku/App/Common/SwiftUI/UnavailableView.swift>) | 目标全文 | R01 |
| 46 | [Aidoku/App/Common/SwiftUI/Wrappers/DocumentPickerView.swift](<Aidoku/App/Common/SwiftUI/Wrappers/DocumentPickerView.swift>) | 目标全文 | R01 |
| 47 | [Aidoku/App/Common/SwiftUI/Wrappers/GIFImage.swift](<Aidoku/App/Common/SwiftUI/Wrappers/GIFImage.swift>) | 目标全文 | R01 |
| 48 | [Aidoku/App/Common/SwiftUI/Wrappers/ImagePicker.swift](<Aidoku/App/Common/SwiftUI/Wrappers/ImagePicker.swift>) | 目标全文 | R01 |
| 49 | [Aidoku/App/Common/SwiftUI/Wrappers/SafariView.swift](<Aidoku/App/Common/SwiftUI/Wrappers/SafariView.swift>) | 目标全文 | R01 |
| 50 | [Aidoku/App/Common/UIKit/CategorySelectViewController.swift](<Aidoku/App/Common/UIKit/CategorySelectViewController.swift>) | 目标全文 | R01 |
| 51 | [Aidoku/App/Common/UIKit/CircularProgressView.swift](<Aidoku/App/Common/UIKit/CircularProgressView.swift>) | 目标全文 | R01 |
| 52 | [Aidoku/App/Common/UIKit/EmptyPageStackView.swift](<Aidoku/App/Common/UIKit/EmptyPageStackView.swift>) | 目标全文 | R01 |
| 53 | [Aidoku/App/Common/UIKit/LockedPageStackView.swift](<Aidoku/App/Common/UIKit/LockedPageStackView.swift>) | 目标全文 | R01 |
| 54 | [Aidoku/App/Common/UIKit/MiniModalViewController.swift](<Aidoku/App/Common/UIKit/MiniModalViewController.swift>) | 目标全文 | R01 |
| 55 | [Aidoku/App/Common/UIKit/SelectionCheckView.swift](<Aidoku/App/Common/UIKit/SelectionCheckView.swift>) | 目标全文 | R01 |
| 56 | [Aidoku/App/Navigation/NavigationController.swift](<Aidoku/App/Navigation/NavigationController.swift>) | 目标全文 | R01 |
| 57 | [Aidoku/App/Navigation/NavigationCoordinator.swift](<Aidoku/App/Navigation/NavigationCoordinator.swift>) | 目标全文 | R01 |
| 58 | [Aidoku/App/Navigation/PlatformNavigationStack.swift](<Aidoku/App/Navigation/PlatformNavigationStack.swift>) | 目标全文 | R01 |
| 59 | [Aidoku/App/Navigation/SwiftUINavigationViewController.swift](<Aidoku/App/Navigation/SwiftUINavigationViewController.swift>) | 目标全文 | R01 |
| 60 | [Aidoku/App/Root/IncognitoBannerView.swift](<Aidoku/App/Root/IncognitoBannerView.swift>) | 目标全文 | R01 |
| 61 | [Aidoku/App/Root/TabBarController.swift](<Aidoku/App/Root/TabBarController.swift>) | 目标全文 | R01 |
| 62 | [Aidoku/App/SceneDelegate.swift](<Aidoku/App/SceneDelegate.swift>) | 目标全文 | R01 |
| 63 | [Aidoku/Core/Backup/BackupManager.swift](<Aidoku/Core/Backup/BackupManager.swift>) | 目标全文 | R05、R11 |
| 64 | [Aidoku/Core/Backup/BinaryPlistScanner.swift](<Aidoku/Core/Backup/BinaryPlistScanner.swift>) | 目标全文 | R05、R11 |
| 65 | [Aidoku/Core/Backup/Models/Backup.swift](<Aidoku/Core/Backup/Models/Backup.swift>) | 目标全文 | R05、R11 |
| 66 | [Aidoku/Core/Backup/Models/BackupCategory.swift](<Aidoku/Core/Backup/Models/BackupCategory.swift>) | 目标全文 | R05、R11 |
| 67 | [Aidoku/Core/Backup/Models/BackupChapter.swift](<Aidoku/Core/Backup/Models/BackupChapter.swift>) | 目标全文 | R05、R11 |
| 68 | [Aidoku/Core/Backup/Models/BackupHistory.swift](<Aidoku/Core/Backup/Models/BackupHistory.swift>) | 目标全文 | R05、R11 |
| 69 | [Aidoku/Core/Backup/Models/BackupInfo.swift](<Aidoku/Core/Backup/Models/BackupInfo.swift>) | 目标全文 | R05、R11 |
| 70 | [Aidoku/Core/Backup/Models/BackupLibraryManga.swift](<Aidoku/Core/Backup/Models/BackupLibraryManga.swift>) | 目标全文 | R05、R11 |
| 71 | [Aidoku/Core/Backup/Models/BackupManga.swift](<Aidoku/Core/Backup/Models/BackupManga.swift>) | 目标全文 | R05、R11 |
| 72 | [Aidoku/Core/Backup/Models/BackupReadingSession.swift](<Aidoku/Core/Backup/Models/BackupReadingSession.swift>) | 目标全文 | R05、R11 |
| 73 | [Aidoku/Core/Backup/Models/BackupSource.swift](<Aidoku/Core/Backup/Models/BackupSource.swift>) | 目标全文 | R05、R11 |
| 74 | [Aidoku/Core/Backup/Models/BackupTrackItem.swift](<Aidoku/Core/Backup/Models/BackupTrackItem.swift>) | 目标全文 | R05、R11 |
| 75 | [Aidoku/Core/Backup/Models/BackupUpdate.swift](<Aidoku/Core/Backup/Models/BackupUpdate.swift>) | 目标全文 | R05、R11 |
| 76 | [Aidoku/Core/Backup/Models/BackupVocabEntry.swift](<Aidoku/Core/Backup/Models/BackupVocabEntry.swift>) | 目标全文 | R05、R11 |
| 77 | [Aidoku/Core/Database/CoreDataManager+Category.swift](<Aidoku/Core/Database/CoreDataManager+Category.swift>) | 目标全文 | R12 |
| 78 | [Aidoku/Core/Database/CoreDataManager+Chapter.swift](<Aidoku/Core/Database/CoreDataManager+Chapter.swift>) | 目标全文 | R12 |
| 79 | [Aidoku/Core/Database/CoreDataManager+History.swift](<Aidoku/Core/Database/CoreDataManager+History.swift>) | 目标全文 | R12 |
| 80 | [Aidoku/Core/Database/CoreDataManager+LibraryManga.swift](<Aidoku/Core/Database/CoreDataManager+LibraryManga.swift>) | 目标全文 | R12 |
| 81 | [Aidoku/Core/Database/CoreDataManager+Manga.swift](<Aidoku/Core/Database/CoreDataManager+Manga.swift>) | 目标全文 | R12 |
| 82 | [Aidoku/Core/Database/CoreDataManager+MangaUpdates.swift](<Aidoku/Core/Database/CoreDataManager+MangaUpdates.swift>) | 目标全文 | R12 |
| 83 | [Aidoku/Core/Database/CoreDataManager+ReadingSession.swift](<Aidoku/Core/Database/CoreDataManager+ReadingSession.swift>) | 目标全文 | R12 |
| 84 | [Aidoku/Core/Database/CoreDataManager+Source.swift](<Aidoku/Core/Database/CoreDataManager+Source.swift>) | 目标全文 | R12 |
| 85 | [Aidoku/Core/Database/CoreDataManager+Track.swift](<Aidoku/Core/Database/CoreDataManager+Track.swift>) | 目标全文 | R12 |
| 86 | [Aidoku/Core/Database/CoreDataManager+Vocab.swift](<Aidoku/Core/Database/CoreDataManager+Vocab.swift>) | 目标全文 | R12 |
| 87 | [Aidoku/Core/Database/CoreDataManager.swift](<Aidoku/Core/Database/CoreDataManager.swift>) | 目标全文 | R12 |
| 88 | [Aidoku/Core/Database/Objects/ChapterObject.swift](<Aidoku/Core/Database/Objects/ChapterObject.swift>) | 目标全文 | R12 |
| 89 | [Aidoku/Core/Database/Objects/HistoryObject.swift](<Aidoku/Core/Database/Objects/HistoryObject.swift>) | 目标全文 | R12 |
| 90 | [Aidoku/Core/Database/Objects/LibraryMangaObject.swift](<Aidoku/Core/Database/Objects/LibraryMangaObject.swift>) | 目标全文 | R12 |
| 91 | [Aidoku/Core/Database/Objects/MangaObject.swift](<Aidoku/Core/Database/Objects/MangaObject.swift>) | 目标全文 | R12 |
| 92 | [Aidoku/Core/Database/Objects/MangaUpdateObject.swift](<Aidoku/Core/Database/Objects/MangaUpdateObject.swift>) | 目标全文 | R12 |
| 93 | [Aidoku/Core/Database/Objects/SourceObject.swift](<Aidoku/Core/Database/Objects/SourceObject.swift>) | 目标全文 | R12 |
| 94 | [Aidoku/Core/Database/Objects/TrackObject.swift](<Aidoku/Core/Database/Objects/TrackObject.swift>) | 目标全文 | R12 |
| 95 | [Aidoku/Core/Database/Objects/VocabObject.swift](<Aidoku/Core/Database/Objects/VocabObject.swift>) | 目标全文 | R12 |
| 96 | [Aidoku/Core/Dictionary/DictionaryManager.swift](<Aidoku/Core/Dictionary/DictionaryManager.swift>) | 目标全文 | R12 |
| 97 | [Aidoku/Core/Dictionary/HoshiReader/AnkiManager.swift](<Aidoku/Core/Dictionary/HoshiReader/AnkiManager.swift>) | 目标全文 | R12 |
| 98 | [Aidoku/Core/Dictionary/HoshiReader/DictionaryModels.swift](<Aidoku/Core/Dictionary/HoshiReader/DictionaryModels.swift>) | 目标全文 | R12 |
| 99 | [Aidoku/Core/Dictionary/HoshiReader/LookupEngine.swift](<Aidoku/Core/Dictionary/HoshiReader/LookupEngine.swift>) | 目标全文 | R12 |
| 100 | [Aidoku/Core/Dictionary/RomajiConverter.swift](<Aidoku/Core/Dictionary/RomajiConverter.swift>) | 目标全文 | R12 |
| 101 | [Aidoku/Core/Dictionary/TextRecognizer/DictionaryTextAnalysisScheduler.swift](<Aidoku/Core/Dictionary/TextRecognizer/DictionaryTextAnalysisScheduler.swift>) | 目标全文 | R12 |
| 102 | [Aidoku/Core/Dictionary/TextRecognizer/TextRecognizer+Analysis.swift](<Aidoku/Core/Dictionary/TextRecognizer/TextRecognizer+Analysis.swift>) | 目标全文 | R12 |
| 103 | [Aidoku/Core/Dictionary/TextRecognizer/TextRecognizer+Clustering.swift](<Aidoku/Core/Dictionary/TextRecognizer/TextRecognizer+Clustering.swift>) | 目标全文 | R12 |
| 104 | [Aidoku/Core/Dictionary/TextRecognizer/TextRecognizer+Lookup.swift](<Aidoku/Core/Dictionary/TextRecognizer/TextRecognizer+Lookup.swift>) | 目标全文 | R12 |
| 105 | [Aidoku/Core/Dictionary/TextRecognizer/TextRecognizer.swift](<Aidoku/Core/Dictionary/TextRecognizer/TextRecognizer.swift>) | 目标全文 | R12 |
| 106 | [Aidoku/Core/Dictionary/Vocab/VocabEntry.swift](<Aidoku/Core/Dictionary/Vocab/VocabEntry.swift>) | 目标全文 | R12 |
| 107 | [Aidoku/Core/Dictionary/Vocab/VocabManager.swift](<Aidoku/Core/Dictionary/Vocab/VocabManager.swift>) | 目标全文 | R12 |
| 108 | [Aidoku/Core/Downloads/DownloadCache.swift](<Aidoku/Core/Downloads/DownloadCache.swift>) | 目标全文 | R05、R11 |
| 109 | [Aidoku/Core/Downloads/DownloadManager.swift](<Aidoku/Core/Downloads/DownloadManager.swift>) | 目标全文 | R05、R11 |
| 110 | [Aidoku/Core/Downloads/DownloadQueue.swift](<Aidoku/Core/Downloads/DownloadQueue.swift>) | 目标全文 | R05、R11 |
| 111 | [Aidoku/Core/Downloads/DownloadTask.swift](<Aidoku/Core/Downloads/DownloadTask.swift>) | 目标全文 | R05、R11 |
| 112 | [Aidoku/Core/Downloads/Models/ComicInfo.swift](<Aidoku/Core/Downloads/Models/ComicInfo.swift>) | 目标全文 | R05、R11 |
| 113 | [Aidoku/Core/Downloads/Models/Download.swift](<Aidoku/Core/Downloads/Models/Download.swift>) | 目标全文 | R05、R11 |
| 114 | [Aidoku/Core/Downloads/Models/DownloadedMangaInfo.swift](<Aidoku/Core/Downloads/Models/DownloadedMangaInfo.swift>) | 目标全文 | R05、R11 |
| 115 | [Aidoku/Core/Library/Legacy/Chapter.swift](<Aidoku/Core/Library/Legacy/Chapter.swift>) | 目标全文 | R05、R11 |
| 116 | [Aidoku/Core/Library/Legacy/DeepLink.swift](<Aidoku/Core/Library/Legacy/DeepLink.swift>) | 目标全文 | R05、R11 |
| 117 | [Aidoku/Core/Library/Legacy/Filter.swift](<Aidoku/Core/Library/Legacy/Filter.swift>) | 目标全文 | R05、R11 |
| 118 | [Aidoku/Core/Library/Legacy/Listing.swift](<Aidoku/Core/Library/Legacy/Listing.swift>) | 目标全文 | R05、R11 |
| 119 | [Aidoku/Core/Library/Legacy/MangaModels.swift](<Aidoku/Core/Library/Legacy/MangaModels.swift>) | 目标全文 | R05、R11 |
| 120 | [Aidoku/Core/Library/Legacy/Page.swift](<Aidoku/Core/Library/Legacy/Page.swift>) | 目标全文 | R05、R11 |
| 121 | [Aidoku/Core/Library/Models/ChapterFilterOption.swift](<Aidoku/Core/Library/Models/ChapterFilterOption.swift>) | 目标全文 | R05、R11 |
| 122 | [Aidoku/Core/Library/Models/ChapterFlagMask.swift](<Aidoku/Core/Library/Models/ChapterFlagMask.swift>) | 目标全文 | R05、R11 |
| 123 | [Aidoku/Core/Library/Models/ChapterIdentifier.swift](<Aidoku/Core/Library/Models/ChapterIdentifier.swift>) | 目标全文 | R05、R11 |
| 124 | [Aidoku/Core/Library/Models/ChapterSortOption.swift](<Aidoku/Core/Library/Models/ChapterSortOption.swift>) | 目标全文 | R05、R11 |
| 125 | [Aidoku/Core/Library/Models/ChapterTitleDisplayMode.swift](<Aidoku/Core/Library/Models/ChapterTitleDisplayMode.swift>) | 目标全文 | R05、R11 |
| 126 | [Aidoku/Core/Library/Models/EditedKeys.swift](<Aidoku/Core/Library/Models/EditedKeys.swift>) | 目标全文 | R05、R11 |
| 127 | [Aidoku/Core/Library/Models/FilterGroup.swift](<Aidoku/Core/Library/Models/FilterGroup.swift>) | 目标全文 | R05、R11 |
| 128 | [Aidoku/Core/Library/Models/Insights/HeatmapData.swift](<Aidoku/Core/Library/Models/Insights/HeatmapData.swift>) | 目标全文 | R05、R11 |
| 129 | [Aidoku/Core/Library/Models/Insights/InsightsData.swift](<Aidoku/Core/Library/Models/Insights/InsightsData.swift>) | 目标全文 | R05、R11 |
| 130 | [Aidoku/Core/Library/Models/Insights/SmallStatsData.swift](<Aidoku/Core/Library/Models/Insights/SmallStatsData.swift>) | 目标全文 | R05、R11 |
| 131 | [Aidoku/Core/Library/Models/Insights/YearlyMonthData.swift](<Aidoku/Core/Library/Models/Insights/YearlyMonthData.swift>) | 目标全文 | R05、R11 |
| 132 | [Aidoku/Core/Library/Models/LibraryFilter.swift](<Aidoku/Core/Library/Models/LibraryFilter.swift>) | 目标全文 | R05、R11 |
| 133 | [Aidoku/Core/Library/Models/Manga.swift](<Aidoku/Core/Library/Models/Manga.swift>) | 目标全文 | R05、R11 |
| 134 | [Aidoku/Core/Library/Models/MangaIdentifier.swift](<Aidoku/Core/Library/Models/MangaIdentifier.swift>) | 目标全文 | R05、R11 |
| 135 | [Aidoku/Core/Library/Models/MangaInfo.swift](<Aidoku/Core/Library/Models/MangaInfo.swift>) | 目标全文 | R05、R11 |
| 136 | [Aidoku/Core/Library/Services/HistoryManager.swift](<Aidoku/Core/Library/Services/HistoryManager.swift>) | 目标全文 | R05、R11、R12 |
| 137 | [Aidoku/Core/Library/Services/MangaManager.swift](<Aidoku/Core/Library/Services/MangaManager.swift>) | 目标全文 | R05、R11 |
| 138 | [Aidoku/Core/Library/Services/MangaUpdateManager.swift](<Aidoku/Core/Library/Services/MangaUpdateManager.swift>) | 目标全文 | R05、R11 |
| 139 | [Aidoku/Core/Library/Services/NotificationManager.swift](<Aidoku/Core/Library/Services/NotificationManager.swift>) | 目标全文 | R05、R11 |
| 140 | [Aidoku/Core/Logging/LogEntry.swift](<Aidoku/Core/Logging/LogEntry.swift>) | 目标全文 | R05、R11 |
| 141 | [Aidoku/Core/Logging/LogManager.swift](<Aidoku/Core/Logging/LogManager.swift>) | 目标全文 | R05、R11 |
| 142 | [Aidoku/Core/Logging/LogStore.swift](<Aidoku/Core/Logging/LogStore.swift>) | 目标全文 | R05、R11 |
| 143 | [Aidoku/Core/Logging/LogType.swift](<Aidoku/Core/Logging/LogType.swift>) | 目标全文 | R05、R11 |
| 144 | [Aidoku/Core/Logging/Logger.swift](<Aidoku/Core/Logging/Logger.swift>) | 目标全文 | R05、R11 |
| 145 | [Aidoku/Core/Settings/AppSettings.swift](<Aidoku/Core/Settings/AppSettings.swift>) | 目标全文 | R06 |
| 146 | [Aidoku/Core/Settings/Appearance/AppearanceSettings.swift](<Aidoku/Core/Settings/Appearance/AppearanceSettings.swift>) | 目标全文 | R06 |
| 147 | [Aidoku/Core/Settings/Appearance/Layout.swift](<Aidoku/Core/Settings/Appearance/Layout.swift>) | 目标全文 | R06 |
| 148 | [Aidoku/Core/Settings/Backups/BackupsSettings.swift](<Aidoku/Core/Settings/Backups/BackupsSettings.swift>) | 目标全文 | R06 |
| 149 | [Aidoku/Core/Settings/Browse/BrowseSettings.swift](<Aidoku/Core/Settings/Browse/BrowseSettings.swift>) | 目标全文 | R06 |
| 150 | [Aidoku/Core/Settings/Dictionary/DictionarySettings.swift](<Aidoku/Core/Settings/Dictionary/DictionarySettings.swift>) | 目标全文 | R06 |
| 151 | [Aidoku/Core/Settings/Dictionary/DisplayMode.swift](<Aidoku/Core/Settings/Dictionary/DisplayMode.swift>) | 目标全文 | R06 |
| 152 | [Aidoku/Core/Settings/Dictionary/LookupGesture.swift](<Aidoku/Core/Settings/Dictionary/LookupGesture.swift>) | 目标全文 | R06 |
| 153 | [Aidoku/Core/Settings/Dictionary/UpdateInterval.swift](<Aidoku/Core/Settings/Dictionary/UpdateInterval.swift>) | 目标全文 | R06 |
| 154 | [Aidoku/Core/Settings/Downloads/DownloadsSettings.swift](<Aidoku/Core/Settings/Downloads/DownloadsSettings.swift>) | 目标全文 | R06 |
| 155 | [Aidoku/Core/Settings/Flag/FlagSettings.swift](<Aidoku/Core/Settings/Flag/FlagSettings.swift>) | 目标全文 | R06 |
| 156 | [Aidoku/Core/Settings/General/GeneralSettings.swift](<Aidoku/Core/Settings/General/GeneralSettings.swift>) | 目标全文 | R06 |
| 157 | [Aidoku/Core/Settings/ImageProcessingSettingsKey.swift](<Aidoku/Core/Settings/ImageProcessingSettingsKey.swift>) | 目标全文 | R06 |
| 158 | [Aidoku/Core/Settings/Library/LibrarySettings.swift](<Aidoku/Core/Settings/Library/LibrarySettings.swift>) | 目标全文 | R06 |
| 159 | [Aidoku/Core/Settings/NotificationName.swift](<Aidoku/Core/Settings/NotificationName.swift>) | 目标全文 | R06 |
| 160 | [Aidoku/Core/Settings/Reader/AutoScrollPosition.swift](<Aidoku/Core/Settings/Reader/AutoScrollPosition.swift>) | 目标全文 | R06 |
| 161 | [Aidoku/Core/Settings/Reader/MenuTapArea.swift](<Aidoku/Core/Settings/Reader/MenuTapArea.swift>) | 目标全文 | R06 |
| 162 | [Aidoku/Core/Settings/Reader/ReaderSettings.swift](<Aidoku/Core/Settings/Reader/ReaderSettings.swift>) | 目标全文 | R06 |
| 163 | [Aidoku/Core/Settings/Reader/UpscaleQuality.swift](<Aidoku/Core/Settings/Reader/UpscaleQuality.swift>) | 目标全文 | R06 |
| 164 | [Aidoku/Core/Settings/SettingsKey.swift](<Aidoku/Core/Settings/SettingsKey.swift>) | 目标全文 | R06 |
| 165 | [Aidoku/Core/Settings/SettingsValue+Extensions.swift](<Aidoku/Core/Settings/SettingsValue+Extensions.swift>) | 目标全文 | R06 |
| 166 | [Aidoku/Core/Settings/SettingsValue.swift](<Aidoku/Core/Settings/SettingsValue.swift>) | 目标全文 | R06 |
| 167 | [Aidoku/Core/Settings/TapZone.swift](<Aidoku/Core/Settings/TapZone.swift>) | 目标全文 | R06 |
| 168 | [Aidoku/Core/Settings/Tracking/TrackingSettings.swift](<Aidoku/Core/Settings/Tracking/TrackingSettings.swift>) | 目标全文 | R06 |
| 169 | [Aidoku/Core/Sources/BuiltIn/CustomSourceConfig.swift](<Aidoku/Core/Sources/BuiltIn/CustomSourceConfig.swift>) | 目标全文 | R13 |
| 170 | [Aidoku/Core/Sources/BuiltIn/Kavita/KavitaHelper.swift](<Aidoku/Core/Sources/BuiltIn/Kavita/KavitaHelper.swift>) | 目标全文 | R13 |
| 171 | [Aidoku/Core/Sources/BuiltIn/Kavita/KavitaModels.swift](<Aidoku/Core/Sources/BuiltIn/Kavita/KavitaModels.swift>) | 目标全文 | R13 |
| 172 | [Aidoku/Core/Sources/BuiltIn/Kavita/KavitaSource.swift](<Aidoku/Core/Sources/BuiltIn/Kavita/KavitaSource.swift>) | 目标全文 | R13 |
| 173 | [Aidoku/Core/Sources/BuiltIn/Komga/KomgaHelper.swift](<Aidoku/Core/Sources/BuiltIn/Komga/KomgaHelper.swift>) | 目标全文 | R13 |
| 174 | [Aidoku/Core/Sources/BuiltIn/Komga/KomgaModels.swift](<Aidoku/Core/Sources/BuiltIn/Komga/KomgaModels.swift>) | 目标全文 | R13 |
| 175 | [Aidoku/Core/Sources/BuiltIn/Komga/KomgaSource.swift](<Aidoku/Core/Sources/BuiltIn/Komga/KomgaSource.swift>) | 目标全文 | R13 |
| 176 | [Aidoku/Core/Sources/BuiltIn/Local/LocalFileDataManager.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalFileDataManager.swift>) | 目标全文 | R13 |
| 177 | [Aidoku/Core/Sources/BuiltIn/Local/LocalFileManager.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalFileManager.swift>) | 目标全文 | R13 |
| 178 | [Aidoku/Core/Sources/BuiltIn/Local/LocalFileNameParser.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalFileNameParser.swift>) | 目标全文 | R13 |
| 179 | [Aidoku/Core/Sources/BuiltIn/Local/LocalModels.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalModels.swift>) | 目标全文 | R13 |
| 180 | [Aidoku/Core/Sources/BuiltIn/Local/LocalSource.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalSource.swift>) | 目标全文 | R13 |
| 181 | [Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiHelper.swift](<Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiHelper.swift>) | 目标全文 | R13 |
| 182 | [Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiModels.swift](<Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiModels.swift>) | 目标全文 | R13 |
| 183 | [Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiSource.swift](<Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiSource.swift>) | 目标全文 | R13 |
| 184 | [Aidoku/Core/Sources/Cloudflare/CloudflareHandler.swift](<Aidoku/Core/Sources/Cloudflare/CloudflareHandler.swift>) | 目标全文 | R13 |
| 185 | [Aidoku/Core/Sources/Cloudflare/PopupWebViewHandler.swift](<Aidoku/Core/Sources/Cloudflare/PopupWebViewHandler.swift>) | 目标全文 | R13 |
| 186 | [Aidoku/Core/Sources/Legacy/KVCObject.swift](<Aidoku/Core/Sources/Legacy/KVCObject.swift>) | 目标全文 | R13 |
| 187 | [Aidoku/Core/Sources/Legacy/LegacySource.swift](<Aidoku/Core/Sources/Legacy/LegacySource.swift>) | 目标全文 | R13 |
| 188 | [Aidoku/Core/Sources/Legacy/SettingItem.swift](<Aidoku/Core/Sources/Legacy/SettingItem.swift>) | 目标全文 | R13 |
| 189 | [Aidoku/Core/Sources/Legacy/Source.swift](<Aidoku/Core/Sources/Legacy/Source.swift>) | 目标全文 | R13 |
| 190 | [Aidoku/Core/Sources/Legacy/SourceActor.swift](<Aidoku/Core/Sources/Legacy/SourceActor.swift>) | 目标全文 | R13 |
| 191 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmAidoku.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmAidoku.swift>) | 目标全文 | R13 |
| 192 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmDefaults.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmDefaults.swift>) | 目标全文 | R13 |
| 193 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmHtml.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmHtml.swift>) | 目标全文 | R13 |
| 194 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmJson.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmJson.swift>) | 目标全文 | R13 |
| 195 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmNet.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmNet.swift>) | 目标全文 | R13 |
| 196 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmStd.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmStd.swift>) | 目标全文 | R13 |
| 197 | [Aidoku/Core/Sources/Legacy/Wasm/Imports/WebView/WebViewViewController.swift](<Aidoku/Core/Sources/Legacy/Wasm/Imports/WebView/WebViewViewController.swift>) | 目标全文 | R13 |
| 198 | [Aidoku/Core/Sources/Legacy/Wasm/WasmGlobalStore.swift](<Aidoku/Core/Sources/Legacy/Wasm/WasmGlobalStore.swift>) | 目标全文 | R13 |
| 199 | [Aidoku/Core/Sources/Legacy/Wasm/WasmImports.swift](<Aidoku/Core/Sources/Legacy/Wasm/WasmImports.swift>) | 目标全文 | R13 |
| 200 | [Aidoku/Core/Sources/SourceInfo.swift](<Aidoku/Core/Sources/SourceInfo.swift>) | 目标全文 | R13 |
| 201 | [Aidoku/Core/Sources/SourceLanguage.swift](<Aidoku/Core/Sources/SourceLanguage.swift>) | 目标全文 | R13 |
| 202 | [Aidoku/Core/Sources/SourceList/ExternalSourceInfo.swift](<Aidoku/Core/Sources/SourceList/ExternalSourceInfo.swift>) | 目标全文 | R13 |
| 203 | [Aidoku/Core/Sources/SourceList/SourceList.swift](<Aidoku/Core/Sources/SourceList/SourceList.swift>) | 目标全文 | R13 |
| 204 | [Aidoku/Core/Sources/SourceManager.swift](<Aidoku/Core/Sources/SourceManager.swift>) | 目标全文 | R13 |
| 205 | [Aidoku/Core/Sources/SourceStore.swift](<Aidoku/Core/Sources/SourceStore.swift>) | 目标全文 | R13 |
| 206 | [Aidoku/Core/Sources/UserAgentProvider.swift](<Aidoku/Core/Sources/UserAgentProvider.swift>) | 目标全文 | R13 |
| 207 | [Aidoku/Core/Tracking/Auth/OAuthClient.swift](<Aidoku/Core/Tracking/Auth/OAuthClient.swift>) | 目标全文 | R14 |
| 208 | [Aidoku/Core/Tracking/Auth/OAuthResponse.swift](<Aidoku/Core/Tracking/Auth/OAuthResponse.swift>) | 目标全文 | R14 |
| 209 | [Aidoku/Core/Tracking/EnhancedTracker.swift](<Aidoku/Core/Tracking/EnhancedTracker.swift>) | 目标全文 | R14 |
| 210 | [Aidoku/Core/Tracking/Models/TrackItem.swift](<Aidoku/Core/Tracking/Models/TrackItem.swift>) | 目标全文 | R14 |
| 211 | [Aidoku/Core/Tracking/Models/TrackScoreType.swift](<Aidoku/Core/Tracking/Models/TrackScoreType.swift>) | 目标全文 | R14 |
| 212 | [Aidoku/Core/Tracking/Models/TrackSearchItem.swift](<Aidoku/Core/Tracking/Models/TrackSearchItem.swift>) | 目标全文 | R14 |
| 213 | [Aidoku/Core/Tracking/Models/TrackState.swift](<Aidoku/Core/Tracking/Models/TrackState.swift>) | 目标全文 | R14 |
| 214 | [Aidoku/Core/Tracking/Models/TrackStatus.swift](<Aidoku/Core/Tracking/Models/TrackStatus.swift>) | 目标全文 | R14 |
| 215 | [Aidoku/Core/Tracking/Models/TrackUpdate.swift](<Aidoku/Core/Tracking/Models/TrackUpdate.swift>) | 目标全文 | R14 |
| 216 | [Aidoku/Core/Tracking/Models/TrackerInfo.swift](<Aidoku/Core/Tracking/Models/TrackerInfo.swift>) | 目标全文 | R14 |
| 217 | [Aidoku/Core/Tracking/OAuthTracker.swift](<Aidoku/Core/Tracking/OAuthTracker.swift>) | 目标全文 | R14 |
| 218 | [Aidoku/Core/Tracking/PageTracker.swift](<Aidoku/Core/Tracking/PageTracker.swift>) | 目标全文 | R14 |
| 219 | [Aidoku/Core/Tracking/Tracker.swift](<Aidoku/Core/Tracking/Tracker.swift>) | 目标全文 | R14 |
| 220 | [Aidoku/Core/Tracking/TrackerManager.swift](<Aidoku/Core/Tracking/TrackerManager.swift>) | 目标全文 | R14 |
| 221 | [Aidoku/Core/Tracking/Trackers/anilist/AniListApi.swift](<Aidoku/Core/Tracking/Trackers/anilist/AniListApi.swift>) | 目标全文 | R14 |
| 222 | [Aidoku/Core/Tracking/Trackers/anilist/AniListQueries.swift](<Aidoku/Core/Tracking/Trackers/anilist/AniListQueries.swift>) | 目标全文 | R14 |
| 223 | [Aidoku/Core/Tracking/Trackers/anilist/AniListTracker.swift](<Aidoku/Core/Tracking/Trackers/anilist/AniListTracker.swift>) | 目标全文 | R14 |
| 224 | [Aidoku/Core/Tracking/Trackers/bangumi/BangumiApi.swift](<Aidoku/Core/Tracking/Trackers/bangumi/BangumiApi.swift>) | 目标全文 | R14 |
| 225 | [Aidoku/Core/Tracking/Trackers/bangumi/BangumiModels.swift](<Aidoku/Core/Tracking/Trackers/bangumi/BangumiModels.swift>) | 目标全文 | R14 |
| 226 | [Aidoku/Core/Tracking/Trackers/bangumi/BangumiTracker.swift](<Aidoku/Core/Tracking/Trackers/bangumi/BangumiTracker.swift>) | 目标全文 | R14 |
| 227 | [Aidoku/Core/Tracking/Trackers/kavita/KavitaApi.swift](<Aidoku/Core/Tracking/Trackers/kavita/KavitaApi.swift>) | 目标全文 | R14 |
| 228 | [Aidoku/Core/Tracking/Trackers/kavita/KavitaTracker.swift](<Aidoku/Core/Tracking/Trackers/kavita/KavitaTracker.swift>) | 目标全文 | R14 |
| 229 | [Aidoku/Core/Tracking/Trackers/komga/KomgaApi.swift](<Aidoku/Core/Tracking/Trackers/komga/KomgaApi.swift>) | 目标全文 | R14 |
| 230 | [Aidoku/Core/Tracking/Trackers/komga/KomgaTracker.swift](<Aidoku/Core/Tracking/Trackers/komga/KomgaTracker.swift>) | 目标全文 | R14 |
| 231 | [Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaApi.swift](<Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaApi.swift>) | 目标全文 | R14 |
| 232 | [Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaModels.swift](<Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaModels.swift>) | 目标全文 | R14 |
| 233 | [Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaTracker.swift](<Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaTracker.swift>) | 目标全文 | R14 |
| 234 | [Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListApi.swift](<Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListApi.swift>) | 目标全文 | R14 |
| 235 | [Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListModels.swift](<Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListModels.swift>) | 目标全文 | R14 |
| 236 | [Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListTracker.swift](<Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListTracker.swift>) | 目标全文 | R14 |
| 237 | [Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriApi.swift](<Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriApi.swift>) | 目标全文 | R14 |
| 238 | [Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriQueries.swift](<Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriQueries.swift>) | 目标全文 | R14 |
| 239 | [Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriTracker.swift](<Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriTracker.swift>) | 目标全文 | R14 |
| 240 | [Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiApi.swift](<Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiApi.swift>) | 目标全文 | R14 |
| 241 | [Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiTracker.swift](<Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiTracker.swift>) | 目标全文 | R14 |
| 242 | [Aidoku/Core/Upscaling/ImageModel.swift](<Aidoku/Core/Upscaling/ImageModel.swift>) | 目标全文 | R05、R11 |
| 243 | [Aidoku/Core/Upscaling/ImageProcessingModel.swift](<Aidoku/Core/Upscaling/ImageProcessingModel.swift>) | 目标全文 | R05、R11 |
| 244 | [Aidoku/Core/Upscaling/ModelManager.swift](<Aidoku/Core/Upscaling/ModelManager.swift>) | 目标全文 | R05、R11 |
| 245 | [Aidoku/Core/Upscaling/MultiArrayModel.swift](<Aidoku/Core/Upscaling/MultiArrayModel.swift>) | 目标全文 | R05、R11 |
| 246 | [Aidoku/Core/Utilities/Concurrency/BlockingTask.swift](<Aidoku/Core/Utilities/Concurrency/BlockingTask.swift>) | 目标全文 | R06 |
| 247 | [Aidoku/Core/Utilities/Concurrency/ObjectActorSerialExecutor.swift](<Aidoku/Core/Utilities/Concurrency/ObjectActorSerialExecutor.swift>) | 目标全文 | R06 |
| 248 | [Aidoku/Core/Utilities/JSONAnyValue.swift](<Aidoku/Core/Utilities/JSONAnyValue.swift>) | 目标全文 | R06 |
| 249 | [Aidoku/Core/Utilities/Reachability.swift](<Aidoku/Core/Utilities/Reachability.swift>) | 目标全文 | R06 |
| 250 | [Aidoku/Core/Utilities/SemanticVersion.swift](<Aidoku/Core/Utilities/SemanticVersion.swift>) | 目标全文 | R06 |
| 251 | [Aidoku/Core/Utilities/StringConvertible.swift](<Aidoku/Core/Utilities/StringConvertible.swift>) | 目标全文 | R06 |
| 252 | [Aidoku/Core/Utilities/Unreachable.swift](<Aidoku/Core/Utilities/Unreachable.swift>) | 目标全文 | R06 |
| 253 | [Aidoku/Extensions/AidokuRunner/AidokuRunner.swift](<Aidoku/Extensions/AidokuRunner/AidokuRunner.swift>) | 目标全文 | R15 |
| 254 | [Aidoku/Extensions/BackgroundTasks/BGTaskScheduler.swift](<Aidoku/Extensions/BackgroundTasks/BGTaskScheduler.swift>) | 目标全文 | R01 |
| 255 | [Aidoku/Extensions/CoreData/NSPersistentContainer.swift](<Aidoku/Extensions/CoreData/NSPersistentContainer.swift>) | 目标全文 | R01 |
| 256 | [Aidoku/Extensions/Foundation/Array.swift](<Aidoku/Extensions/Foundation/Array.swift>) | 目标全文 | R15 |
| 257 | [Aidoku/Extensions/Foundation/Collection.swift](<Aidoku/Extensions/Foundation/Collection.swift>) | 目标全文 | R01 |
| 258 | [Aidoku/Extensions/Foundation/Date.swift](<Aidoku/Extensions/Foundation/Date.swift>) | 目标全文 | R15 |
| 259 | [Aidoku/Extensions/Foundation/Dictionary.swift](<Aidoku/Extensions/Foundation/Dictionary.swift>) | 目标全文 | R15 |
| 260 | [Aidoku/Extensions/Foundation/Error.swift](<Aidoku/Extensions/Foundation/Error.swift>) | 目标全文 | R01 |
| 261 | [Aidoku/Extensions/Foundation/FileManager.swift](<Aidoku/Extensions/Foundation/FileManager.swift>) | 目标全文 | R15 |
| 262 | [Aidoku/Extensions/Foundation/NSLocalizedString.swift](<Aidoku/Extensions/Foundation/NSLocalizedString.swift>) | 目标全文 | R01 |
| 263 | [Aidoku/Extensions/Foundation/Sequence.swift](<Aidoku/Extensions/Foundation/Sequence.swift>) | 目标全文 | R01 |
| 264 | [Aidoku/Extensions/Foundation/String+Color.swift](<Aidoku/Extensions/Foundation/String+Color.swift>) | 目标全文 | R01 |
| 265 | [Aidoku/Extensions/Foundation/String+Highlight.swift](<Aidoku/Extensions/Foundation/String+Highlight.swift>) | 目标全文 | R01 |
| 266 | [Aidoku/Extensions/Foundation/String.swift](<Aidoku/Extensions/Foundation/String.swift>) | 目标全文 | R01 |
| 267 | [Aidoku/Extensions/Foundation/URL.swift](<Aidoku/Extensions/Foundation/URL.swift>) | 目标全文 | R15 |
| 268 | [Aidoku/Extensions/Foundation/URLSession.swift](<Aidoku/Extensions/Foundation/URLSession.swift>) | 目标全文 | R15 |
| 269 | [Aidoku/Extensions/LocalAuthentication/LAPolicy.swift](<Aidoku/Extensions/LocalAuthentication/LAPolicy.swift>) | 目标全文 | R01 |
| 270 | [Aidoku/Extensions/SwiftUI/Color.swift](<Aidoku/Extensions/SwiftUI/Color.swift>) | 目标全文 | R01 |
| 271 | [Aidoku/Extensions/SwiftUI/EdgeInsets.swift](<Aidoku/Extensions/SwiftUI/EdgeInsets.swift>) | 目标全文 | R01 |
| 272 | [Aidoku/Extensions/SwiftUI/View.swift](<Aidoku/Extensions/SwiftUI/View.swift>) | 目标全文 | R01 |
| 273 | [Aidoku/Extensions/SwiftUIIntrospect/iOSVersion.swift](<Aidoku/Extensions/SwiftUIIntrospect/iOSVersion.swift>) | 目标全文 | R01 |
| 274 | [Aidoku/Extensions/UIKit/UIApplication.swift](<Aidoku/Extensions/UIKit/UIApplication.swift>) | 目标全文 | R01 |
| 275 | [Aidoku/Extensions/UIKit/UICollectionView+CellRegistration.swift](<Aidoku/Extensions/UIKit/UICollectionView+CellRegistration.swift>) | 目标全文 | R01 |
| 276 | [Aidoku/Extensions/UIKit/UIHostingController+SafeArea.swift](<Aidoku/Extensions/UIKit/UIHostingController+SafeArea.swift>) | 目标全文 | R01 |
| 277 | [Aidoku/Extensions/UIKit/UIImage.swift](<Aidoku/Extensions/UIKit/UIImage.swift>) | 目标全文 | R15 |
| 278 | [Aidoku/Extensions/UIKit/UIKeyModifierFlags.swift](<Aidoku/Extensions/UIKit/UIKeyModifierFlags.swift>) | 目标全文 | R01 |
| 279 | [Aidoku/Extensions/UIKit/UINavigationController+DismissGestures.swift](<Aidoku/Extensions/UIKit/UINavigationController+DismissGestures.swift>) | 目标全文 | R01 |
| 280 | [Aidoku/Extensions/UIKit/UINavigationItem.swift](<Aidoku/Extensions/UIKit/UINavigationItem.swift>) | 目标全文 | R01 |
| 281 | [Aidoku/Extensions/UIKit/UIStepper.swift](<Aidoku/Extensions/UIKit/UIStepper.swift>) | 目标全文 | R01 |
| 282 | [Aidoku/Extensions/UIKit/UISwitch.swift](<Aidoku/Extensions/UIKit/UISwitch.swift>) | 目标全文 | R01 |
| 283 | [Aidoku/Extensions/UIKit/UIToolbar.swift](<Aidoku/Extensions/UIKit/UIToolbar.swift>) | 目标全文 | R01 |
| 284 | [Aidoku/Extensions/UIKit/UIView.swift](<Aidoku/Extensions/UIKit/UIView.swift>) | 目标全文 | R01 |
| 285 | [Aidoku/Extensions/UIKit/UIViewController.swift](<Aidoku/Extensions/UIKit/UIViewController.swift>) | 目标全文 | R01 |
| 286 | [Aidoku/Extensions/WebKit/WKWebView.swift](<Aidoku/Extensions/WebKit/WKWebView.swift>) | 目标全文 | R01 |
| 287 | [Aidoku/Extensions/ZIPFoundation/Archive.swift](<Aidoku/Extensions/ZIPFoundation/Archive.swift>) | 目标全文 | R01 |
| 288 | [Aidoku/Features/Browse/AddSource/AddSourceFilterMenu.swift](<Aidoku/Features/Browse/AddSource/AddSourceFilterMenu.swift>) | 目标全文 | R04 |
| 289 | [Aidoku/Features/Browse/AddSource/AddSourceView.swift](<Aidoku/Features/Browse/AddSource/AddSourceView.swift>) | 目标全文 | R04 |
| 290 | [Aidoku/Features/Browse/AddSource/ExternalSourceTableCell.swift](<Aidoku/Features/Browse/AddSource/ExternalSourceTableCell.swift>) | 目标全文 | R04 |
| 291 | [Aidoku/Features/Browse/AddSource/GetButton.swift](<Aidoku/Features/Browse/AddSource/GetButton.swift>) | 目标全文 | R04 |
| 292 | [Aidoku/Features/Browse/BrowseViewController.swift](<Aidoku/Features/Browse/BrowseViewController.swift>) | 目标全文 | R04 |
| 293 | [Aidoku/Features/Browse/BrowseViewModel.swift](<Aidoku/Features/Browse/BrowseViewModel.swift>) | 目标全文 | R04 |
| 294 | [Aidoku/Features/Browse/SmallSectionHeaderConfiguration.swift](<Aidoku/Features/Browse/SmallSectionHeaderConfiguration.swift>) | 目标全文 | R04 |
| 295 | [Aidoku/Features/Browse/SourceCell/GetButtonView.swift](<Aidoku/Features/Browse/SourceCell/GetButtonView.swift>) | 目标全文 | R04 |
| 296 | [Aidoku/Features/Browse/SourceCell/SourceTableViewCell.swift](<Aidoku/Features/Browse/SourceCell/SourceTableViewCell.swift>) | 目标全文 | R04 |
| 297 | [Aidoku/Features/Browse/SourceSetup/KavitaSetupView.swift](<Aidoku/Features/Browse/SourceSetup/KavitaSetupView.swift>) | 目标全文 | R04 |
| 298 | [Aidoku/Features/Browse/SourceSetup/KomgaSetupView.swift](<Aidoku/Features/Browse/SourceSetup/KomgaSetupView.swift>) | 目标全文 | R04 |
| 299 | [Aidoku/Features/Browse/SourceSetup/LocalSetupView.swift](<Aidoku/Features/Browse/SourceSetup/LocalSetupView.swift>) | 目标全文 | R04 |
| 300 | [Aidoku/Features/Browse/SourceSetup/OIDCLoginView.swift](<Aidoku/Features/Browse/SourceSetup/OIDCLoginView.swift>) | 目标全文 | R04 |
| 301 | [Aidoku/Features/Browse/SourceSetup/SelfHostedSourceSetupView.swift](<Aidoku/Features/Browse/SourceSetup/SelfHostedSourceSetupView.swift>) | 目标全文 | R04 |
| 302 | [Aidoku/Features/Browse/SourceSetup/SuwayomiSetupView.swift](<Aidoku/Features/Browse/SourceSetup/SuwayomiSetupView.swift>) | 目标全文 | R04 |
| 303 | [Aidoku/Features/Dictionary/Overlay/DictionaryOverlayButton.swift](<Aidoku/Features/Dictionary/Overlay/DictionaryOverlayButton.swift>) | 目标全文 | R06 |
| 304 | [Aidoku/Features/Dictionary/Overlay/DictionaryOverlayController.swift](<Aidoku/Features/Dictionary/Overlay/DictionaryOverlayController.swift>) | 目标全文 | R06 |
| 305 | [Aidoku/Features/Dictionary/Overlay/DictionaryOverlayPassthroughView.swift](<Aidoku/Features/Dictionary/Overlay/DictionaryOverlayPassthroughView.swift>) | 目标全文 | R06 |
| 306 | [Aidoku/Features/Dictionary/Popup/PopupView.swift](<Aidoku/Features/Dictionary/Popup/PopupView.swift>) | 目标全文 | R06 |
| 307 | [Aidoku/Features/Dictionary/Popup/PopupWebView.swift](<Aidoku/Features/Dictionary/Popup/PopupWebView.swift>) | 目标全文 | R06 |
| 308 | [Aidoku/Features/Dictionary/ReaderDictionaryCoordinator.swift](<Aidoku/Features/Dictionary/ReaderDictionaryCoordinator.swift>) | 目标全文 | R06 |
| 309 | [Aidoku/Features/Favorites/FavoriteStore.swift](<Aidoku/Features/Favorites/FavoriteStore.swift>) | 目标全文 | R02 |
| 310 | [Aidoku/Features/Favorites/FavoritesView.swift](<Aidoku/Features/Favorites/FavoritesView.swift>) | 目标全文 | R02 |
| 311 | [Aidoku/Features/Favorites/NameTranslationStore.swift](<Aidoku/Features/Favorites/NameTranslationStore.swift>) | 目标全文 | R02 |
| 312 | [Aidoku/Features/History/HistoryView+ViewModel.swift](<Aidoku/Features/History/HistoryView+ViewModel.swift>) | 目标全文 | R12 |
| 313 | [Aidoku/Features/History/HistoryView.swift](<Aidoku/Features/History/HistoryView.swift>) | 目标全文 | R12 |
| 314 | [Aidoku/Features/History/Models/HistoryEntry.swift](<Aidoku/Features/History/Models/HistoryEntry.swift>) | 目标全文 | R12 |
| 315 | [Aidoku/Features/History/Models/HistorySection.swift](<Aidoku/Features/History/Models/HistorySection.swift>) | 目标全文 | R12 |
| 316 | [Aidoku/Features/Library/AddToCategoryViewController.swift](<Aidoku/Features/Library/AddToCategoryViewController.swift>) | 目标全文 | R02 |
| 317 | [Aidoku/Features/Library/DownloadQueueView.swift](<Aidoku/Features/Library/DownloadQueueView.swift>) | 目标全文 | R02 |
| 318 | [Aidoku/Features/Library/LibraryCategorySelectionHeader.swift](<Aidoku/Features/Library/LibraryCategorySelectionHeader.swift>) | 目标全文 | R02 |
| 319 | [Aidoku/Features/Library/LibraryViewController.swift](<Aidoku/Features/Library/LibraryViewController.swift>) | 目标全文 | R02 |
| 320 | [Aidoku/Features/Library/LibraryViewModel.swift](<Aidoku/Features/Library/LibraryViewModel.swift>) | 目标全文 | R02 |
| 321 | [Aidoku/Features/Manga/ChapterListHeaderView.swift](<Aidoku/Features/Manga/ChapterListHeaderView.swift>) | 目标全文 | R02 |
| 322 | [Aidoku/Features/Manga/ChapterTableCell.swift](<Aidoku/Features/Manga/ChapterTableCell.swift>) | 目标全文 | R02 |
| 323 | [Aidoku/Features/Manga/ExpandableTextView.swift](<Aidoku/Features/Manga/ExpandableTextView.swift>) | 目标全文 | R02 |
| 324 | [Aidoku/Features/Manga/MangaCoverPageView.swift](<Aidoku/Features/Manga/MangaCoverPageView.swift>) | 目标全文 | R02 |
| 325 | [Aidoku/Features/Manga/MangaDetailsHeaderView.swift](<Aidoku/Features/Manga/MangaDetailsHeaderView.swift>) | 目标全文 | R02 |
| 326 | [Aidoku/Features/Manga/MangaView+ViewModel.swift](<Aidoku/Features/Manga/MangaView+ViewModel.swift>) | 目标全文 | R02 |
| 327 | [Aidoku/Features/Manga/MangaView.swift](<Aidoku/Features/Manga/MangaView.swift>) | 目标全文 | R02 |
| 328 | [Aidoku/Features/Manga/MangaViewController.swift](<Aidoku/Features/Manga/MangaViewController.swift>) | 目标全文 | R02 |
| 329 | [Aidoku/Features/Manga/Tracking/TrackerAddView.swift](<Aidoku/Features/Manga/Tracking/TrackerAddView.swift>) | 目标全文 | R02 |
| 330 | [Aidoku/Features/Manga/Tracking/TrackerListView.swift](<Aidoku/Features/Manga/Tracking/TrackerListView.swift>) | 目标全文 | R02 |
| 331 | [Aidoku/Features/Manga/Tracking/TrackerModalViewController.swift](<Aidoku/Features/Manga/Tracking/TrackerModalViewController.swift>) | 目标全文 | R02 |
| 332 | [Aidoku/Features/Manga/Tracking/TrackerSearchView.swift](<Aidoku/Features/Manga/Tracking/TrackerSearchView.swift>) | 目标全文 | R02 |
| 333 | [Aidoku/Features/Manga/Tracking/TrackerSettingOptionView.swift](<Aidoku/Features/Manga/Tracking/TrackerSettingOptionView.swift>) | 目标全文 | R02 |
| 334 | [Aidoku/Features/Manga/Tracking/TrackerSettingOptionViewCoordinator.swift](<Aidoku/Features/Manga/Tracking/TrackerSettingOptionViewCoordinator.swift>) | 目标全文 | R02 |
| 335 | [Aidoku/Features/Manga/Tracking/TrackerUnavailableItemView.swift](<Aidoku/Features/Manga/Tracking/TrackerUnavailableItemView.swift>) | 目标全文 | R02 |
| 336 | [Aidoku/Features/Manga/Tracking/TrackerView.swift](<Aidoku/Features/Manga/Tracking/TrackerView.swift>) | 目标全文 | R02 |
| 337 | [Aidoku/Features/Migration/MigrateResultsView.swift](<Aidoku/Features/Migration/MigrateResultsView.swift>) | 目标全文 | R02 |
| 338 | [Aidoku/Features/Migration/MigrateSelectDestinationView.swift](<Aidoku/Features/Migration/MigrateSelectDestinationView.swift>) | 目标全文 | R02 |
| 339 | [Aidoku/Features/Migration/MigrateSelectSeriesView.swift](<Aidoku/Features/Migration/MigrateSelectSeriesView.swift>) | 目标全文 | R02 |
| 340 | [Aidoku/Features/Migration/MigrateSingleSearchView.swift](<Aidoku/Features/Migration/MigrateSingleSearchView.swift>) | 目标全文 | R02 |
| 341 | [Aidoku/Features/Migration/MigrateSourcesView.swift](<Aidoku/Features/Migration/MigrateSourcesView.swift>) | 目标全文 | R02 |
| 342 | [Aidoku/Features/Reader/Page/MarkdownView.swift](<Aidoku/Features/Reader/Page/MarkdownView.swift>) | 目标全文 | R03 |
| 343 | [Aidoku/Features/Reader/Page/ReaderInfoPageView.swift](<Aidoku/Features/Reader/Page/ReaderInfoPageView.swift>) | 目标全文 | R03 |
| 344 | [Aidoku/Features/Reader/Page/ReaderPageDescriptionButtonView.swift](<Aidoku/Features/Reader/Page/ReaderPageDescriptionButtonView.swift>) | 目标全文 | R03 |
| 345 | [Aidoku/Features/Reader/Page/ReaderPageView.swift](<Aidoku/Features/Reader/Page/ReaderPageView.swift>) | 目标全文 | R03 |
| 346 | [Aidoku/Features/Reader/Page/ReaderTransitionNode.swift](<Aidoku/Features/Reader/Page/ReaderTransitionNode.swift>) | 目标全文 | R03 |
| 347 | [Aidoku/Features/Reader/Processing/CoverInterceptorProcessor.swift](<Aidoku/Features/Reader/Processing/CoverInterceptorProcessor.swift>) | 目标全文 | R03 |
| 348 | [Aidoku/Features/Reader/Processing/CropBordersProcessor.swift](<Aidoku/Features/Reader/Processing/CropBordersProcessor.swift>) | 目标全文 | R03 |
| 349 | [Aidoku/Features/Reader/Processing/DownsampleProcessor.swift](<Aidoku/Features/Reader/Processing/DownsampleProcessor.swift>) | 目标全文 | R03 |
| 350 | [Aidoku/Features/Reader/Processing/PageInterceptorProcessor.swift](<Aidoku/Features/Reader/Processing/PageInterceptorProcessor.swift>) | 目标全文 | R03 |
| 351 | [Aidoku/Features/Reader/Processing/UpscaleProcessor.swift](<Aidoku/Features/Reader/Processing/UpscaleProcessor.swift>) | 目标全文 | R03 |
| 352 | [Aidoku/Features/Reader/ReaderChapterListView.swift](<Aidoku/Features/Reader/ReaderChapterListView.swift>) | 目标全文 | R03 |
| 353 | [Aidoku/Features/Reader/ReaderHoldingDelegate.swift](<Aidoku/Features/Reader/ReaderHoldingDelegate.swift>) | 目标全文 | R03 |
| 354 | [Aidoku/Features/Reader/ReaderNavigationController.swift](<Aidoku/Features/Reader/ReaderNavigationController.swift>) | 目标全文 | R03 |
| 355 | [Aidoku/Features/Reader/ReaderPagePrefetcher.swift](<Aidoku/Features/Reader/ReaderPagePrefetcher.swift>) | 目标全文 | R03 |
| 356 | [Aidoku/Features/Reader/ReaderSettingsView.swift](<Aidoku/Features/Reader/ReaderSettingsView.swift>) | 目标全文 | R03 |
| 357 | [Aidoku/Features/Reader/ReaderTemporaryPageStore.swift](<Aidoku/Features/Reader/ReaderTemporaryPageStore.swift>) | 目标全文 | R03 |
| 358 | [Aidoku/Features/Reader/ReaderViewController.swift](<Aidoku/Features/Reader/ReaderViewController.swift>) | 目标全文 | R03 |
| 359 | [Aidoku/Features/Reader/Readers/Paged/PageBackground.swift](<Aidoku/Features/Reader/Readers/Paged/PageBackground.swift>) | 目标全文 | R03 |
| 360 | [Aidoku/Features/Reader/Readers/Paged/ReaderDoublePageViewController.swift](<Aidoku/Features/Reader/Readers/Paged/ReaderDoublePageViewController.swift>) | 目标全文 | R03 |
| 361 | [Aidoku/Features/Reader/Readers/Paged/ReaderPageViewController.swift](<Aidoku/Features/Reader/Readers/Paged/ReaderPageViewController.swift>) | 目标全文 | R03 |
| 362 | [Aidoku/Features/Reader/Readers/Paged/ReaderPagedViewController.swift](<Aidoku/Features/Reader/Readers/Paged/ReaderPagedViewController.swift>) | 目标全文 | R03 |
| 363 | [Aidoku/Features/Reader/Readers/Paged/ReaderPagedViewModel.swift](<Aidoku/Features/Reader/Readers/Paged/ReaderPagedViewModel.swift>) | 目标全文 | R03 |
| 364 | [Aidoku/Features/Reader/Readers/Paged/ZoomableScrollView.swift](<Aidoku/Features/Reader/Readers/Paged/ZoomableScrollView.swift>) | 目标全文 | R03 |
| 365 | [Aidoku/Features/Reader/Readers/ReaderReaderDelegate.swift](<Aidoku/Features/Reader/Readers/ReaderReaderDelegate.swift>) | 目标全文 | R03 |
| 366 | [Aidoku/Features/Reader/Readers/Text/Paged/ChapterTransitionViewController.swift](<Aidoku/Features/Reader/Readers/Text/Paged/ChapterTransitionViewController.swift>) | 目标全文 | R03 |
| 367 | [Aidoku/Features/Reader/Readers/Text/Paged/ReaderPagedTextViewController.swift](<Aidoku/Features/Reader/Readers/Text/Paged/ReaderPagedTextViewController.swift>) | 目标全文 | R03 |
| 368 | [Aidoku/Features/Reader/Readers/Text/Paged/TextDoublePageViewController.swift](<Aidoku/Features/Reader/Readers/Text/Paged/TextDoublePageViewController.swift>) | 目标全文 | R03 |
| 369 | [Aidoku/Features/Reader/Readers/Text/Paged/TextPaginator.swift](<Aidoku/Features/Reader/Readers/Text/Paged/TextPaginator.swift>) | 目标全文 | R03 |
| 370 | [Aidoku/Features/Reader/Readers/Text/Paged/TextSinglePageViewController.swift](<Aidoku/Features/Reader/Readers/Text/Paged/TextSinglePageViewController.swift>) | 目标全文 | R03 |
| 371 | [Aidoku/Features/Reader/Readers/Text/ReaderTextTheme.swift](<Aidoku/Features/Reader/Readers/Text/ReaderTextTheme.swift>) | 目标全文 | R03 |
| 372 | [Aidoku/Features/Reader/Readers/Text/ReaderTextViewModel.swift](<Aidoku/Features/Reader/Readers/Text/ReaderTextViewModel.swift>) | 目标全文 | R03 |
| 373 | [Aidoku/Features/Reader/Readers/Text/Scroll/HostingController.swift](<Aidoku/Features/Reader/Readers/Text/Scroll/HostingController.swift>) | 目标全文 | R03 |
| 374 | [Aidoku/Features/Reader/Readers/Text/Scroll/ReaderTextView.swift](<Aidoku/Features/Reader/Readers/Text/Scroll/ReaderTextView.swift>) | 目标全文 | R03 |
| 375 | [Aidoku/Features/Reader/Readers/Text/Scroll/ReaderTextViewController.swift](<Aidoku/Features/Reader/Readers/Text/Scroll/ReaderTextViewController.swift>) | 目标全文 | R03 |
| 376 | [Aidoku/Features/Reader/Readers/Webtoon/GIFImageNode.swift](<Aidoku/Features/Reader/Readers/Webtoon/GIFImageNode.swift>) | 目标全文 | R03 |
| 377 | [Aidoku/Features/Reader/Readers/Webtoon/HeightQueryable.swift](<Aidoku/Features/Reader/Readers/Webtoon/HeightQueryable.swift>) | 目标全文 | R03 |
| 378 | [Aidoku/Features/Reader/Readers/Webtoon/HostingNode.swift](<Aidoku/Features/Reader/Readers/Webtoon/HostingNode.swift>) | 目标全文 | R03 |
| 379 | [Aidoku/Features/Reader/Readers/Webtoon/ReaderPillarboxLayoutState.swift](<Aidoku/Features/Reader/Readers/Webtoon/ReaderPillarboxLayoutState.swift>) | 目标全文 | R03 |
| 380 | [Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonPageNode.swift](<Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonPageNode.swift>) | 目标全文 | R03 |
| 381 | [Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonTransitionNode.swift](<Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonTransitionNode.swift>) | 目标全文 | R03 |
| 382 | [Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonViewController.swift](<Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonViewController.swift>) | 目标全文 | R03 |
| 383 | [Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonViewModel.swift](<Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonViewModel.swift>) | 目标全文 | R03 |
| 384 | [Aidoku/Features/Reader/Readers/Webtoon/VerticalContentOffsetPreservingLayout.swift](<Aidoku/Features/Reader/Readers/Webtoon/VerticalContentOffsetPreservingLayout.swift>) | 目标全文 | R03 |
| 385 | [Aidoku/Features/Reader/Readers/Webtoon/Zooming/ZoomableCollectionView.swift](<Aidoku/Features/Reader/Readers/Webtoon/Zooming/ZoomableCollectionView.swift>) | 目标全文 | R03 |
| 386 | [Aidoku/Features/Reader/Readers/Webtoon/Zooming/ZoomableCollectionViewController.swift](<Aidoku/Features/Reader/Readers/Webtoon/Zooming/ZoomableCollectionViewController.swift>) | 目标全文 | R03 |
| 387 | [Aidoku/Features/Reader/Readers/Webtoon/Zooming/ZoomableLayoutProtocol.swift](<Aidoku/Features/Reader/Readers/Webtoon/Zooming/ZoomableLayoutProtocol.swift>) | 目标全文 | R03 |
| 388 | [Aidoku/Features/Reader/ReadingMode.swift](<Aidoku/Features/Reader/ReadingMode.swift>) | 目标全文 | R03 |
| 389 | [Aidoku/Features/Reader/Toolbar/LiquidLensView.swift](<Aidoku/Features/Reader/Toolbar/LiquidLensView.swift>) | 目标全文 | R03 |
| 390 | [Aidoku/Features/Reader/Toolbar/ReaderSliderView.swift](<Aidoku/Features/Reader/Toolbar/ReaderSliderView.swift>) | 目标全文 | R03 |
| 391 | [Aidoku/Features/Reader/Toolbar/ReaderToolbarView.swift](<Aidoku/Features/Reader/Toolbar/ReaderToolbarView.swift>) | 目标全文 | R03 |
| 392 | [Aidoku/Features/Search/SearchContentView+ViewModel.swift](<Aidoku/Features/Search/SearchContentView+ViewModel.swift>) | 目标全文 | R04 |
| 393 | [Aidoku/Features/Search/SearchContentView.swift](<Aidoku/Features/Search/SearchContentView.swift>) | 目标全文 | R04 |
| 394 | [Aidoku/Features/Search/SearchViewController.swift](<Aidoku/Features/Search/SearchViewController.swift>) | 目标全文 | R04 |
| 395 | [Aidoku/Features/Settings/Backups/AutomaticBackupsView.swift](<Aidoku/Features/Settings/Backups/AutomaticBackupsView.swift>) | 目标全文 | R06、R07、R09 |
| 396 | [Aidoku/Features/Settings/Backups/BackupContentView.swift](<Aidoku/Features/Settings/Backups/BackupContentView.swift>) | 目标全文 | R06、R07、R09 |
| 397 | [Aidoku/Features/Settings/Backups/BackupCreateView.swift](<Aidoku/Features/Settings/Backups/BackupCreateView.swift>) | 目标全文 | R06、R07、R09 |
| 398 | [Aidoku/Features/Settings/Backups/BackupsView.swift](<Aidoku/Features/Settings/Backups/BackupsView.swift>) | 目标全文 | R06、R07、R09 |
| 399 | [Aidoku/Features/Settings/Categories/CategoriesView.swift](<Aidoku/Features/Settings/Categories/CategoriesView.swift>) | 目标全文 | R06、R07、R09 |
| 400 | [Aidoku/Features/Settings/Categories/FilterGroupCreateView.swift](<Aidoku/Features/Settings/Categories/FilterGroupCreateView.swift>) | 目标全文 | R06、R07、R09 |
| 401 | [Aidoku/Features/Settings/Categories/FilterGroupsView.swift](<Aidoku/Features/Settings/Categories/FilterGroupsView.swift>) | 目标全文 | R06、R07、R09 |
| 402 | [Aidoku/Features/Settings/Dictionaries/DictionaryListView.swift](<Aidoku/Features/Settings/Dictionaries/DictionaryListView.swift>) | 目标全文 | R06、R07、R09、R12 |
| 403 | [Aidoku/Features/Settings/Dictionaries/DictionaryVocabDetailsView.swift](<Aidoku/Features/Settings/Dictionaries/DictionaryVocabDetailsView.swift>) | 目标全文 | R06、R07、R09、R12 |
| 404 | [Aidoku/Features/Settings/Dictionaries/DictionaryVocabListView.swift](<Aidoku/Features/Settings/Dictionaries/DictionaryVocabListView.swift>) | 目标全文 | R06、R07、R09、R12 |
| 405 | [Aidoku/Features/Settings/Dictionaries/FuriganaText.swift](<Aidoku/Features/Settings/Dictionaries/FuriganaText.swift>) | 目标全文 | R06、R07、R09、R12 |
| 406 | [Aidoku/Features/Settings/Downloads/DownloadedMangaView+ViewModel.swift](<Aidoku/Features/Settings/Downloads/DownloadedMangaView+ViewModel.swift>) | 目标全文 | R06、R07、R09 |
| 407 | [Aidoku/Features/Settings/Downloads/DownloadedMangaView.swift](<Aidoku/Features/Settings/Downloads/DownloadedMangaView.swift>) | 目标全文 | R06、R07、R09 |
| 408 | [Aidoku/Features/Settings/Downloads/DownloadsView+ViewModel.swift](<Aidoku/Features/Settings/Downloads/DownloadsView+ViewModel.swift>) | 目标全文 | R06、R07、R09 |
| 409 | [Aidoku/Features/Settings/Downloads/DownloadsView.swift](<Aidoku/Features/Settings/Downloads/DownloadsView.swift>) | 目标全文 | R06、R07、R09 |
| 410 | [Aidoku/Features/Settings/Insights/HeatmapView.swift](<Aidoku/Features/Settings/Insights/HeatmapView.swift>) | 目标全文 | R06、R07、R09 |
| 411 | [Aidoku/Features/Settings/Insights/InsightPlatterView.swift](<Aidoku/Features/Settings/Insights/InsightPlatterView.swift>) | 目标全文 | R06、R07、R09 |
| 412 | [Aidoku/Features/Settings/Insights/InsightsView.swift](<Aidoku/Features/Settings/Insights/InsightsView.swift>) | 目标全文 | R06、R07、R09 |
| 413 | [Aidoku/Features/Settings/Insights/StatsGridView.swift](<Aidoku/Features/Settings/Insights/StatsGridView.swift>) | 目标全文 | R06、R07、R09 |
| 414 | [Aidoku/Features/Settings/Insights/YearlyMonthChartView.swift](<Aidoku/Features/Settings/Insights/YearlyMonthChartView.swift>) | 目标全文 | R06、R07、R09 |
| 415 | [Aidoku/Features/Settings/LogViewController.swift](<Aidoku/Features/Settings/LogViewController.swift>) | 目标全文 | R06、R07、R09 |
| 416 | [Aidoku/Features/Settings/SettingSearchResult.swift](<Aidoku/Features/Settings/SettingSearchResult.swift>) | 目标全文 | R06、R07、R09 |
| 417 | [Aidoku/Features/Settings/Settings.swift](<Aidoku/Features/Settings/Settings.swift>) | 目标全文 | R06、R07、R09 |
| 418 | [Aidoku/Features/Settings/SettingsAboutView.swift](<Aidoku/Features/Settings/SettingsAboutView.swift>) | 目标全文 | R06、R07、R09 |
| 419 | [Aidoku/Features/Settings/SettingsTrackingView.swift](<Aidoku/Features/Settings/SettingsTrackingView.swift>) | 目标全文 | R06、R07、R09 |
| 420 | [Aidoku/Features/Settings/SettingsView.swift](<Aidoku/Features/Settings/SettingsView.swift>) | 目标全文 | R06、R07、R09 |
| 421 | [Aidoku/Features/Settings/SourceListsView.swift](<Aidoku/Features/Settings/SourceListsView.swift>) | 目标全文 | R06、R07、R09 |
| 422 | [Aidoku/Features/Settings/TapZonesSelectView.swift](<Aidoku/Features/Settings/TapZonesSelectView.swift>) | 目标全文 | R06、R07、R09 |
| 423 | [Aidoku/Features/Settings/TitleTranslation.swift](<Aidoku/Features/Settings/TitleTranslation.swift>) | 目标全文 | R06、R07、R09 |
| 424 | [Aidoku/Features/Settings/UpscaleModelListView.swift](<Aidoku/Features/Settings/UpscaleModelListView.swift>) | 目标全文 | R06、R07、R09 |
| 425 | [Aidoku/Features/Source/Error/ErrorView.swift](<Aidoku/Features/Source/Error/ErrorView.swift>) | 目标全文 | R04 |
| 426 | [Aidoku/Features/Source/Error/SourceErrorView.swift](<Aidoku/Features/Source/Error/SourceErrorView.swift>) | 目标全文 | R04 |
| 427 | [Aidoku/Features/Source/Filter/CheckFilterView.swift](<Aidoku/Features/Source/Filter/CheckFilterView.swift>) | 目标全文 | R04 |
| 428 | [Aidoku/Features/Source/Filter/FilterBadgeView.swift](<Aidoku/Features/Source/Filter/FilterBadgeView.swift>) | 目标全文 | R04 |
| 429 | [Aidoku/Features/Source/Filter/FilterHeaderView.swift](<Aidoku/Features/Source/Filter/FilterHeaderView.swift>) | 目标全文 | R04 |
| 430 | [Aidoku/Features/Source/Filter/FilterLabelView.swift](<Aidoku/Features/Source/Filter/FilterLabelView.swift>) | 目标全文 | R04 |
| 431 | [Aidoku/Features/Source/Filter/FilterListSheetView.swift](<Aidoku/Features/Source/Filter/FilterListSheetView.swift>) | 目标全文 | R04 |
| 432 | [Aidoku/Features/Source/Filter/HCollectionGrid.swift](<Aidoku/Features/Source/Filter/HCollectionGrid.swift>) | 目标全文 | R04 |
| 433 | [Aidoku/Features/Source/Filter/MultiSelectFilterView.swift](<Aidoku/Features/Source/Filter/MultiSelectFilterView.swift>) | 目标全文 | R04 |
| 434 | [Aidoku/Features/Source/Filter/SavedSearch.swift](<Aidoku/Features/Source/Filter/SavedSearch.swift>) | 目标全文 | R04 |
| 435 | [Aidoku/Features/Source/Filter/SelectFilterView.swift](<Aidoku/Features/Source/Filter/SelectFilterView.swift>) | 目标全文 | R04 |
| 436 | [Aidoku/Features/Source/Filter/SortFilterView.swift](<Aidoku/Features/Source/Filter/SortFilterView.swift>) | 目标全文 | R04 |
| 437 | [Aidoku/Features/Source/Filter/WrappingHStack.swift](<Aidoku/Features/Source/Filter/WrappingHStack.swift>) | 目标全文 | R04 |
| 438 | [Aidoku/Features/Source/Home/Carousel.swift](<Aidoku/Features/Source/Home/Carousel.swift>) | 目标全文 | R04 |
| 439 | [Aidoku/Features/Source/Home/CollectionView.swift](<Aidoku/Features/Source/Home/CollectionView.swift>) | 目标全文 | R04 |
| 440 | [Aidoku/Features/Source/Home/HomeComponents/HomeBigScrollerView.swift](<Aidoku/Features/Source/Home/HomeComponents/HomeBigScrollerView.swift>) | 目标全文 | R04 |
| 441 | [Aidoku/Features/Source/Home/HomeComponents/HomeChapterListView.swift](<Aidoku/Features/Source/Home/HomeComponents/HomeChapterListView.swift>) | 目标全文 | R04 |
| 442 | [Aidoku/Features/Source/Home/HomeComponents/HomeFiltersView.swift](<Aidoku/Features/Source/Home/HomeComponents/HomeFiltersView.swift>) | 目标全文 | R04 |
| 443 | [Aidoku/Features/Source/Home/HomeComponents/HomeImageScrollerView.swift](<Aidoku/Features/Source/Home/HomeComponents/HomeImageScrollerView.swift>) | 目标全文 | R04 |
| 444 | [Aidoku/Features/Source/Home/HomeComponents/HomeLinksView.swift](<Aidoku/Features/Source/Home/HomeComponents/HomeLinksView.swift>) | 目标全文 | R04 |
| 445 | [Aidoku/Features/Source/Home/HomeComponents/HomeListView.swift](<Aidoku/Features/Source/Home/HomeComponents/HomeListView.swift>) | 目标全文 | R04 |
| 446 | [Aidoku/Features/Source/Home/HomeComponents/HomeScrollerView.swift](<Aidoku/Features/Source/Home/HomeComponents/HomeScrollerView.swift>) | 目标全文 | R04 |
| 447 | [Aidoku/Features/Source/Home/HomeComponents/TitleView.swift](<Aidoku/Features/Source/Home/HomeComponents/TitleView.swift>) | 目标全文 | R04 |
| 448 | [Aidoku/Features/Source/Home/HomeGridView.swift](<Aidoku/Features/Source/Home/HomeGridView.swift>) | 目标全文 | R04 |
| 449 | [Aidoku/Features/Source/Home/MangaGridButtonStyle.swift](<Aidoku/Features/Source/Home/MangaGridButtonStyle.swift>) | 目标全文 | R04 |
| 450 | [Aidoku/Features/Source/Legacy/Filters/FilterCell.swift](<Aidoku/Features/Source/Legacy/Filters/FilterCell.swift>) | 目标全文 | R04 |
| 451 | [Aidoku/Features/Source/Legacy/Filters/FilterModalViewController.swift](<Aidoku/Features/Source/Legacy/Filters/FilterModalViewController.swift>) | 目标全文 | R04 |
| 452 | [Aidoku/Features/Source/Legacy/Filters/FilterStackView.swift](<Aidoku/Features/Source/Legacy/Filters/FilterStackView.swift>) | 目标全文 | R04 |
| 453 | [Aidoku/Features/Source/Legacy/Info/SourceInfoHeaderView.swift](<Aidoku/Features/Source/Legacy/Info/SourceInfoHeaderView.swift>) | 目标全文 | R04 |
| 454 | [Aidoku/Features/Source/Legacy/Info/SourceInfoViewController.swift](<Aidoku/Features/Source/Legacy/Info/SourceInfoViewController.swift>) | 目标全文 | R04 |
| 455 | [Aidoku/Features/Source/Legacy/MangaListSelectionHeader.swift](<Aidoku/Features/Source/Legacy/MangaListSelectionHeader.swift>) | 目标全文 | R04 |
| 456 | [Aidoku/Features/Source/Legacy/Settings/SegmentTableViewCell.swift](<Aidoku/Features/Source/Legacy/Settings/SegmentTableViewCell.swift>) | 目标全文 | R04 |
| 457 | [Aidoku/Features/Source/Legacy/Settings/SettingSelectViewController.swift](<Aidoku/Features/Source/Legacy/Settings/SettingSelectViewController.swift>) | 目标全文 | R04 |
| 458 | [Aidoku/Features/Source/Legacy/Settings/SettingsTableViewController.swift](<Aidoku/Features/Source/Legacy/Settings/SettingsTableViewController.swift>) | 目标全文 | R04 |
| 459 | [Aidoku/Features/Source/Legacy/Settings/StepperTableViewCell.swift](<Aidoku/Features/Source/Legacy/Settings/StepperTableViewCell.swift>) | 目标全文 | R04 |
| 460 | [Aidoku/Features/Source/Legacy/Settings/TextInputTableViewCell.swift](<Aidoku/Features/Source/Legacy/Settings/TextInputTableViewCell.swift>) | 目标全文 | R04 |
| 461 | [Aidoku/Features/Source/Legacy/SourceViewController.swift](<Aidoku/Features/Source/Legacy/SourceViewController.swift>) | 目标全文 | R04 |
| 462 | [Aidoku/Features/Source/Legacy/SourceViewModel.swift](<Aidoku/Features/Source/Legacy/SourceViewModel.swift>) | 目标全文 | R04 |
| 463 | [Aidoku/Features/Source/ListingsHeaderView.swift](<Aidoku/Features/Source/ListingsHeaderView.swift>) | 目标全文 | R04 |
| 464 | [Aidoku/Features/Source/LocalFileImportView.swift](<Aidoku/Features/Source/LocalFileImportView.swift>) | 目标全文 | R04 |
| 465 | [Aidoku/Features/Source/MangaListViewController.swift](<Aidoku/Features/Source/MangaListViewController.swift>) | 目标全文 | R04 |
| 466 | [Aidoku/Features/Source/NewSourceViewController.swift](<Aidoku/Features/Source/NewSourceViewController.swift>) | 目标全文 | R04 |
| 467 | [Aidoku/Features/Source/SearchFilterHeaderView.swift](<Aidoku/Features/Source/SearchFilterHeaderView.swift>) | 目标全文 | R04 |
| 468 | [Aidoku/Features/Source/Settings/SourceSettingsView.swift](<Aidoku/Features/Source/Settings/SourceSettingsView.swift>) | 目标全文 | R04 |
| 469 | [Aidoku/Features/Source/Settings/SourceTableCell.swift](<Aidoku/Features/Source/Settings/SourceTableCell.swift>) | 目标全文 | R04 |
| 470 | [Aidoku/Features/Source/SourceHomeContentView.swift](<Aidoku/Features/Source/SourceHomeContentView.swift>) | 目标全文 | R04 |
| 471 | [Aidoku/Features/Source/SourceHomeSkeletonView.swift](<Aidoku/Features/Source/SourceHomeSkeletonView.swift>) | 目标全文 | R04 |
| 472 | [Aidoku/Features/Source/SourceListingViewController.swift](<Aidoku/Features/Source/SourceListingViewController.swift>) | 目标全文 | R04 |
| 473 | [Aidoku/Features/Source/SourceSearchViewController.swift](<Aidoku/Features/Source/SourceSearchViewController.swift>) | 目标全文 | R04 |
| 474 | [Aidoku/Features/Source/SourceSearchViewModel.swift](<Aidoku/Features/Source/SourceSearchViewModel.swift>) | 目标全文 | R04 |
| 475 | [Aidoku/Features/Updates/MangaUpdateItemView.swift](<Aidoku/Features/Updates/MangaUpdateItemView.swift>) | 目标全文 | R06、R07、R10 |
| 476 | [Aidoku/Features/Updates/MangaUpdatesView.swift](<Aidoku/Features/Updates/MangaUpdatesView.swift>) | 目标全文 | R06、R07、R10 |

当前正式证据缺口：**0**。机械验证：476行、476唯一生产路径、目录清单差集0、未分配来源0；新来源38＋35＋8＝81，与旧正式缺口逐一对应。
