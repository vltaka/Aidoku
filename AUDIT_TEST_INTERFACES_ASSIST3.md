# AidokuTests 接口静态核对

审查范围：当前工作树 `AidokuTests/` 下全部 Swift 文件。共 37 个文件，其中 36 个含测试定义、1 个为 Support；共 161 个 `@Test` 声明。这里的数量是源码中的宏声明数，不是参数化测试展开后的运行次数。只读审查；未修改生产代码或测试代码，未运行 Swift/Xcode，也未提交或推送。

## 测试文件清单

每项“定义数”按源码中的 `@Test` 标注计；Support 文件无测试定义。下列目标概述用于标明该文件实际覆盖的生产区域，非穷尽每个断言涉及的类型。

| 测试文件 | 定义数 | 覆盖区域/静态核对 |
|---|---:|---|
| `AidokuTests/ArchiveTests.swift` | 6 | Archive 条目路径解析、编码/大小写/缺失情形；测试调用与解析器输入输出形态相符。 |
| `AidokuTests/BackupValidationTests.swift` | 5 | `Backup.load(from:)`、备份解码和字段校验；`Backup.load(from:)` 的 URL 调用及测试内 JSON/PropertyList 编解码调用形态相符。 |
| `AidokuTests/BlockingTaskTests.swift` | 3 | BlockingTask 并发读、失败结果和可选 nil 的缓存语义；测试直接使用异步读取/初始化接口。 |
| `AidokuTests/CarouselTests.swift` | 2 | Carousel 状态/布局行为；按当前内部测试模块访问。 |
| `AidokuTests/ComicInfoTests.swift` | 3 | ComicInfo 解析、序列化及 volume 数值转换。 |
| `AidokuTests/CoverRecoveryTests.swift` | 6 | 封面请求错误码与恢复策略判断。 |
| `AidokuTests/DatabaseRegressionTests.swift` | 6 | Core Data 历史合并/回滚、漫画去重、分类与分页边界；测试使用的数据库辅助调用与当前实体/上下文接口形态一致。 |
| `AidokuTests/DictionaryPopupRegressionTests.swift` | 5 | 词典分批范围、音频/图片 scheme 生命周期、弹窗几何与 Unicode 字符命中。 |
| `AidokuTests/DictionaryRegressionTests.swift` | 8 | 词典文本坐标、路径和 URL 校验、暂存替换、罗马字处理。 |
| `AidokuTests/DownloadBackgroundTaskTests.swift` | 2 | 后台任务完成回调与过期处理。 |
| `AidokuTests/DownloadQueueCancellationTests.swift` | 5 | 下载队列取消/重入及旧持久化数据解码；测试依赖 actor/异步队列接口。 |
| `AidokuTests/DownloadStorageRegressionTests.swift` | 6 | 下载文件/元数据、迁移、暂存失败标志和目录 ID 解析。 |
| `AidokuTests/FeatureStateRegressionTests.swift` | 13 | Tracker 行号边界、下载通知归属、阅读状态及旧恢复目标；`TrackerSettingOptionViewCoordinator(total:numberType:)`、`selectedRow(for:)` 与 picker 行数接口在生产实现中存在；Manga ViewModel 的通知处理方法可由 `@testable` 访问。 |
| `AidokuTests/GlobalSearchSourceReplacementTests.swift` | 5 | 全局 Search 的源替换、空源、query 更新以及忽略取消的旧响应；`SearchContentView.ViewModel()`、`search(query:delay:)`、`updateSources(_:) -> Task<Void,Never>?` 与结果/加载状态访问在生产实现中匹配。 |
| `AidokuTests/JSONAnyValueTests.swift` | 3 | JSON 数字范围、浮点精度、null 往返。 |
| `AidokuTests/LegacyConversionTests.swift` | 2 | Legacy 模型转换。 |
| `AidokuTests/LegacyResidualRegressionTests.swift` | 5 | Legacy 列表分页失败行为、选项菜单、认证开关和筛选引用生命周期；调用均为当前内部接口。 |
| `AidokuTests/LegacySourceSettingsTests.swift` | 9 | Legacy Setting 行与观察者生命周期、UIControl 持久化/回调、菜单/header；`SettingsTableViewController()` 与 `init(items:source:style:)` 默认参数、`switchCell(for:)`、表格 `tableView(_:cellForRowAt:settingItem:)`、`MangaListSelectionHeader(frame:)` 等测试入口存在。参数化声明不计展开次数。 |
| `AidokuTests/LibraryMigrationRegressionTests.swift` | 5 | Core Data 漫画迁移、历史进度和封面写入；测试所用 `MangaManager.migrateData(copy:from:to:withChapters:database:context:)`、`CoreDataManager.setCover(mangaId:coverUrl:)`、实体查询及 context 调用与当前实现一致。 |
| `AidokuTests/LocalFileNameParserTests.swift` | 5 | 文件名 volume/chapter 解析的大量参数化样例；测试调用 `LocalFileNameParser.parseMangaVolume(from:)` 等字符串接口。文件总计 411 行，已分段读取。 |
| `AidokuTests/LogStoreTests.swift` | 4 | 日志存储及读取行为。 |
| `AidokuTests/OAuthLoginFlowTests.swift` | 1 | `SettingView.OAuthLoginFlow.resolve(pkceEnabled:tokenURL:)` 分支判定；输入和枚举结果匹配。 |
| `AidokuTests/PageBackgroundTests.swift` | 4 | CoreGraphics 像素布局、灰度/RGB/RGBA 与采样边界。 |
| `AidokuTests/PageProcessorTests.swift` | 1 | 页面共享下载数据和上下文处理。 |
| `AidokuTests/PartialDownloadTests.swift` | 5 | 下载目录与部分完成状态判定。 |
| `AidokuTests/ReaderControllerRegressionTests.swift` | 4 | 阅读会话保存世代、空分页、控制器替换和 delegate 生命周期。 |
| `AidokuTests/ReaderImageProcessingTests.swift` | 4 | 裁切/降采样透明度和临时页面存储异步接口。 |
| `AidokuTests/ReaderPageLoadingTests.swift` | 4 | Archive 页面往返、章节切换和预加载；三处 `TestableSourceRunner(pageListHandler:)` 均显式提供一个参数的章节闭包。 |
| `AidokuTests/SearchPaginationTests.swift` | 6 | 初始空页续取、空页上限、手动续取、书签通知覆盖和同 query 筛选刷新；具体接口见下节。 |
| `AidokuTests/SettingsWebViewLifecycleTests.swift` | 1 | 登录 WebView 拆除后的导航与 cookie 回调生命周期。 |
| `AidokuTests/SourceLanguageTests.swift` | 1 | Source 内容语言筛选。 |
| `AidokuTests/SourceMigrationFileTests.swift` | 3 | `FileManager.moveFiles(in:to:)` 文件移动、冲突和同源保护。 |
| `AidokuTests/SourceWebsiteURLTests.swift` | 1 | Source website HTTP/HTTPS URL 校验。 |
| `AidokuTests/TextPaginatorTests.swift` | 8 | 文本分页范围、Unicode/Markdown、look-ahead 和大章节完整性。 |
| `AidokuTests/TrackerSyncTests.swift` | 6 | Tracker 协议测试替身、章节/volume 同步及 offset；测试替身实现 `Tracker` 的相关 async 方法，调用 `TrackerManager` 的章节同步及 offset 接口。 |
| `AidokuTests/VerticalReaderLayoutTests.swift` | 2 | 纵向阅读布局与空缩放布局。 |
| `AidokuTests/WaterfallLayoutTests.swift` | 2 | 瀑布流布局。 |

Support：`AidokuTests/Support/TestableSource.swift`（0 个 `@Test`）。定义 `AidokuRunner.Source.test(runner:)`、actor storage 和 `TestableSourceRunner` 测试替身。

## 重点接口核对

### `TestableSourceRunner` 与分页测试

在 `AidokuTests/Support/TestableSource.swift:43–56`，初始化器按顺序声明：

- `pageListHandler: (@Sendable (Chapter) async throws -> [Page])? = nil`
- `searchHandler: (@Sendable (String?, Int, [FilterValue]) async throws -> MangaPageResult)? = nil`

两个闭包参数均有默认值。`getSearchMangaList(query:page:filters:)`、`getPageList(manga:chapter:)`、`processPageImage(response:context:)`、泛型 `store(value:)`、`remove(value:)` 的实现与测试替身职责匹配。`Source.test(runner:)` 提供测试 Source。

全仓搜索 `TestableSourceRunner` 后，调用只出现在 support、`GlobalSearchSourceReplacementTests.swift`、`SearchPaginationTests.swift`、`ReaderPageLoadingTests.swift` 和 `PageProcessorTests.swift`。Search 分页文件中三个未标标签的 `{ _, page, _ in ... }` trailing closure 均具有三个闭包参数，静态上对应初始化器最后一个 `searchHandler`；它们不是一参数 `pageListHandler`。其余分页/全局 Search 创建处显式使用 `searchHandler:`，阅读器页面测试显式使用 `pageListHandler:`。未发现因闭包参数顺序导致的确定性签名错误。

`SourceSearchViewModel` 声明 `init(source:)`、`loadManga(searchText:filters:delay:force:)`、`waitForSearch() async`、`loadMore(searchText:filters:) async` 和 `bookmarkDidChange(_:inLibrary:)`；`nextPage`、`hasMore`、`canContinueLoading` 为内部只读状态。与六个分页测试的调用、`@testable` 读取相符。当前实现的初始空页最多续取三页，手动 `loadMore` 每轮最多续取三页；测试的请求序列与当前静态实现一致。

### 全局 Search 新增旧请求 gate 回归

`GlobalSearchSourceReplacementTests.swift` 保留 5 个定义；新增测试在同一 sources 下更换 query，旧请求经 actor continuation 挂起且故意忽略取消，再验证新结果保持、旧响应释放后不覆盖结果。生产 `SearchContentView.ViewModel` 的 `init()`、`search(query:delay:)`、`updateSources(_:)` 返回类型、`results` 与 `isLoading` 均与调用相符；当前实现使用世代标记阻止旧 task 写入。

静态注意：新增回归通过 `$isLoading.values.first(where: { !$0 })` 等待完成；Combine `Published` 的 AsyncPublisher、严格并发检查及取消/事件时序取决于所用 Swift 与 SDK，未经过编译和运行验证，不据此断言失败。

### 其他已核对的关键声明

- `LibraryViewModel.mangaOpened(mangaId:) async -> Bool` 与相应状态测试访问一致。
- `MangaView.ViewModel.init(source:manga:)`、`TrackerView.status(at:in:)`、`TrackerSettingOptionViewCoordinator.selectedRow(for:)` 与所测调用一致。
- Legacy `SourceViewModel.loadNextMangaPage(using:)` 的 fetch 闭包返回 `MangaPageResult`；`setManga(_:)`、`setCurrentPage(_:)` 可测试访问。`FilterCell`/`FilterStackView` 的构造器与 weak parent、`SettingsTableViewController` 的构造器和辅助表格方法、TextInput cell 的 `init(source:reuseIdentifier:)` 均与相关测试调用形态一致。
- 测试访问不少非 public 实现；测试文件使用 `@testable import Aidoku`，这些访问依赖测试 target 的 `ENABLE_TESTABILITY` 配置。

## 风险与验证边界

- 当前仓库未包含 `AidokuRunner` 外部 package 的源码（未找到 `Runner.swift` 或 `AidokuRunner/**/*.swift`）。因此无法从 vendored protocol 原文完成 `TestableSourceRunner: AidokuRunner.Runner` 的全部要求、外部 `Source` initializer 和每个依赖类型的完整签名校验；本报告只核对本仓声明、调用和可见用法，不把外部依赖部分表述为已完全证明。
- 未运行 Swift/Xcode。无法确认目标平台 SDK 可用性、Swift Testing macro 展开、Combine async publisher、actor 隔离/Sendable 诊断、UIKit/WebKit/Core Data 运行生命周期，亦不能宣称编译或测试通过。
- 部分测试依赖真实 UIKit/WebKit、Core Data in-memory store、文件系统和共享 `UserDefaults`/应用状态；其资源清理和并行运行相互影响需在目标环境验证。
- 对全体 36 个测试文件完成了文件清点和 `@Test` 数量核算；接口静态重点核对覆盖了本轮修改/新增的 runner、Search 分页、query gate、Legacy settings 和迁移测试。对其他测试的清单概述不等同于对外部 framework 或每个 UIKit/Core Data SDK 重载作编译证明。
- 未发现基于当前可见生产声明、可确定为编译错误的测试调用问题。存在上述静态/SDK 风险，但没有将它们升级为确定错误。
