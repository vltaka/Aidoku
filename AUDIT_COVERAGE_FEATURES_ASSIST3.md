# Features 逐文件审查覆盖报告（协助3）

审查范围：`Aidoku/Features/Library`、`Favorites`、`Manga`（含 `Tracking`）、`Migration`、`Vocab` 的全部 Swift 文件。共完整阅读 29 个生产文件；`Vocab` 目录存在但没有 Swift 文件。另检查了本轮新增的 `AidokuTests/FeatureStateRegressionTests.swift`。

限制：当前环境没有 Swift、Xcode 或 iOS Simulator，不能编译、运行 XCTest/Swift Testing、验证 UIKit/SwiftUI 运行时行为，也不能声称原生测试通过。报告中的结论来自逐文件静态阅读、调用方/API 对照和有限的文本/差异检查。

## 逐文件结论

### Library（5）

- `Aidoku/Features/Library/AddToCategoryViewController.swift`：已完整阅读。复用 cell 时现在显式重置 accessory、selectionStyle 和文字颜色，避免多选/禁用状态残留；数据源快照结构与索引一致。
- `Aidoku/Features/Library/DownloadQueueView.swift`：已完整阅读。队列分组、取消/删除操作和通知刷新路径未发现可静态确认的新缺陷；依赖 DownloadManager 的异步结果，未在无运行环境下推断其运行时行为。
- `Aidoku/Features/Library/LibraryCategorySelectionHeader.swift`：已完整阅读。菜单 UIAction 改用 `[weak self]`，避免菜单闭包强引用 header；菜单状态和选项索引路径一致。
- `Aidoku/Features/Library/LibraryViewController.swift`：已完整阅读。上下文菜单从 diffable data source 读取 item，避免 pinned/普通区段与视觉 indexPath 不一致；移出分类的撤销闭包捕获实际分类名，并在完成后重新加载/通知。Core Data 操作仍需原生运行验证。
- `Aidoku/Features/Library/LibraryViewModel.swift`：已完整阅读。未读计数改用 `MangaIdentifier`，不再以包含可变字段的 `MangaInfo.hashValue` 跨 await 关联；批量查询复用一个 background context；load generation 防止旧加载/未读/下载计数覆盖新列表；`fetchUnreads(for:)` 和 `updateHistory(for:)` 也补了代次与取消检查；last-opened 排序方向和 last-read 重载路径已核对。剩余风险是 Core Data 并发及真实排序数据需在 Xcode/模拟器验证。

### Favorites（3）

- `Aidoku/Features/Favorites/FavoriteStore.swift`：已完整阅读。收藏项持久化、删除和通知路径未发现可静态确认的新缺陷；实际 UserDefaults/通知时序未运行验证。
- `Aidoku/Features/Favorites/NameTranslationStore.swift`：已完整阅读。名称翻译读写及 key 组合未发现可静态确认的新缺陷。
- `Aidoku/Features/Favorites/FavoritesView.swift`：已完整阅读。结果加载有 generation/cancellation 检查；分页请求防重复、按 `MangaIdentifier` 去重；source fingerprint 变化会使旧结果失效，即使 source 元数据未变化也会重新取结果。并发 source runner 替换的最终行为仍需真实 source store 验证。

### Manga（16）

- `Aidoku/Features/Manga/ChapterListHeaderView.swift`：已完整阅读。修正 scanlator 判断使用错误集合的问题，空 scanlator 选项与语言/扫描者收集逻辑一致。
- `Aidoku/Features/Manga/ChapterTableCell.swift`：已完整阅读。章节标题、下载状态、进度和锁定显示路径未发现可静态确认的新缺陷。
- `Aidoku/Features/Manga/ExpandableTextView.swift`：已完整阅读。展开/收起和文本测量路径未发现可静态确认的新缺陷。
- `Aidoku/Features/Manga/MangaCoverPageView.swift`：已完整阅读。相册保存调用与 async API 对齐；封面刷新 query 使用 URLComponents，不会破坏原 query。图片加载、权限和 UIKit 生命周期仍需运行验证。
- `Aidoku/Features/Manga/MangaDetailsHeaderView.swift`：已完整阅读。封面、标题、作者及操作按钮布局/绑定未发现可静态确认的新缺陷。
- `Aidoku/Features/Manga/MangaView+ViewModel.swift`：已完整阅读。历史移除后刷新阅读按钮；下载单项/批量/global 通知按 `ChapterIdentifier.mangaIdentifier` 隔离，取消队列保留磁盘完成项并刷新状态，删除通知清理下载章节；全读/全锁状态清理旧的 nextChapter 和 readingInProgress。`TrackerManager.register`、下载通知数据形态已按实际定义核对。未验证 DownloadManager 的真实磁盘状态和通知时序。
- `Aidoku/Features/Manga/MangaView.swift`：已完整阅读。删除下载后在无效/未完成删除返回时刷新 view model 状态，批量/单项/全部路径保持一致；章节选择和菜单调用参数已核对。
- `Aidoku/Features/Manga/MangaViewController.swift`：已完整阅读。UIKit 容器、导航和阅读动作桥接未发现可静态确认的新缺陷。
- `Aidoku/Features/Manga/Tracking/TrackerAddView.swift`：已完整阅读。增强 tracker 搜索失败/无结果时通过 `defer` 复位 loading，避免按钮永久显示加载。
- `Aidoku/Features/Manga/Tracking/TrackerListView.swift`：已完整阅读。tracker 信息加载期间显式 loading；取消任务不会把部分结果提交到界面；更新通知刷新 track items。
- `Aidoku/Features/Manga/Tracking/TrackerModalViewController.swift`：已完整阅读。模态展示和关闭路径未发现可静态确认的新缺陷。
- `Aidoku/Features/Manga/Tracking/TrackerSearchView.swift`：已完整阅读。搜索任务会取消前一请求、处理空 query、检查取消后再写结果；初始漫画搜索和用户标题搜索共用同一取消路径；离开页面会取消请求。真实 tracker SDK 的取消合作仍需运行验证。
- `Aidoku/Features/Manga/Tracking/TrackerSettingOptionView.swift`：已完整阅读。空/越界 menu index 有安全 fallback；picker 选择统一委托给 coordinator，并保留绑定值显示逻辑。SwiftUI picker 呈现需原生验证。
- `Aidoku/Features/Manga/Tracking/TrackerSettingOptionViewCoordinator.swift`：已完整阅读。无效/负/非有限总数回退到 2000；有效总数按类型限制，避免行数乘法溢出；count 到 row 转换对非有限值和上下界进行保护。`Float` 到整数的截断语义保持原有意图。
- `Aidoku/Features/Manga/Tracking/TrackerUnavailableItemView.swift`：已完整阅读。不可用 tracker 项展示路径未发现可静态确认的新缺陷。
- `Aidoku/Features/Manga/Tracking/TrackerView.swift`：已完整阅读。已跟踪项目展示、更新/删除和设置绑定路径未发现其他可静态确认的新缺陷；状态选择已改为校验可选索引及数组边界，避免无效/缺失索引触发强制解包；异步 TrackerManager 写入需原生运行验证。

### Migration（5）

- `Aidoku/Features/Migration/MigrateResultsView.swift`：已完整阅读。移除结果按完整 identifier 而非 manga key；匹配任务从稳定快照调度，限制并发并检查取消，避免删除一行后跳过下一项；结果提交前检查当前选择和已有结果。
- `Aidoku/Features/Migration/MigrateSelectDestinationView.swift`：已完整阅读。删除选中 source 使用 `remove(atOffsets:)`，批量删除不会因索引位移崩溃；跳转时按 source id 保持选择顺序并过滤当前已加载 source。
- `Aidoku/Features/Migration/MigrateSelectSeriesView.swift`：已完整阅读。系列选择、去重和下一步导航未发现可静态确认的新缺陷。
- `Aidoku/Features/Migration/MigrateSingleSearchView.swift`：已完整阅读。空提交会取消旧任务并清除 loading/结果；重复出现时允许未完成搜索重新启动；离开页面取消搜索；匹配循环检查取消并限制并发。搜索源 API 的取消合作未运行验证。
- `Aidoku/Features/Migration/MigrateSourcesView.swift`：已完整阅读。源选择列表和导航未发现可静态确认的新缺陷。

### Vocab（0）

- 目录不存在或没有 Swift 文件；无生产文件可审查。

## 本轮新增回归覆盖

新增 `AidokuTests/FeatureStateRegressionTests.swift`，使用 Swift Testing 定义 13 个测试，按参数展开共 39 个用例，覆盖：

- category menu 的 weak closure 生命周期；
- library last-opened 双方向及 pinned/updated-chapters 移动边界；
- tracker total/count 的 NaN、无穷、负数、极大值、截断和上下界；tracker 状态索引的 nil、负数、越界和合法选择；
- 单项/批量/global 下载取消通知的 manga 隔离与状态清理；
- 仅锁定章节和全部读完时清理旧阅读目标。

为便于直接回归下载通知 reducer，`removeDownload`/`removeDownloads` 从 private 调整为文件模块 internal；没有改变其通知注册行为。本轮另修复 TrackerView 对可选状态索引强制解包的问题，并用独立 helper 做边界回归。

## 静态验证结果

- 覆盖文件（29 个生产文件）及新增测试（1 个）共 30 个文件：冲突标记 0，尾随空白 0，缺少末尾换行 0。该扫描及 `git diff --check`（返回码 0）是在本轮 TrackerView 状态索引补丁前完成；本轮修改后的两个 Swift 文件另经文本检查，冲突标记与尾随空白均为 0，未重新运行 `git diff --check`。
- 没有 Swift、Xcode 或 Simulator：未运行编译、Swift Testing、UI 测试或原生回归。
- 工作树含其他 Bot/既有未提交改动；本审查没有 reset、提交或推送，也未将其他范围改动当作本审查独立成果。
