# Reader audit coverage — assist1

日期：2026-12-11

## 范围与基线

- 审查范围：`Aidoku/Features/Reader/**/*.swift`，当前工作树共 50 个 Swift 文件。
- 基线：分支 `audit/performance-20261209`、HEAD `7e4aff2`，以当时已有的未提交工作树改动为基线。
- 本报告记录 W63 期间对 Reader 覆盖的核查和当前工作树中相关结论；工作树中的其他改动不全部归属于本次审查。
- 未提交、未推送、未回退既有改动。
- 阅读方式：逐文件全文阅读，并对涉及的调用方、异步回调、分页索引、页面控制器身份和图片采样路径做交叉核对。

## 本次确认并修改的问题

1. `Aidoku/Features/Reader/Readers/Text/Scroll/ReaderTextViewController.swift`
   - `delegate` 改为弱引用，避免父 `ReaderViewController` 通过 child containment 持有 reader 时形成强引用环。
   - 估算页数按章节身份追踪；切换到页数相同的新章节时仍会向 toolbar 发出新章节的虚拟页列表。
   - 切换到已加载窗口中的章节时不再把 `previousChapter`/`nextChapter` 边界指针错误重置为当前章节的邻居。

2. `Aidoku/Features/Reader/Readers/Paged/ReaderPagedViewController.swift`
   - `move(toPage:)` 在控制器数组为空或计算出的索引越界时提前返回；页面尚未装载而收到 `Reader.pagedPageLayout` 回调时不再直接崩溃。
   - 分割页的语言元数据按原始页索引 `pageIndex - 1` 读取；前后章节预览优先使用预览控制器自身的原始页，避免索引偏移或越界页携带错误语言。
   - 前一章节预加载使用本次 `preload` 返回的 pages，并在写入预览控制器前校验当前章节、边界章节和控制器身份，避免旧异步结果污染新页面窗口。

3. `Aidoku/Features/Reader/ReaderViewController.swift`
   - 修复切换章节时异步保存旧章节阅读会话与新会话状态互相覆盖的问题：旧章节的进度、位置和阅读会话在启动异步保存前快照化；新 session generation 同步创建；旧保存完成后只在其 generation 仍为当前值时结束 session。
   - 每个 generation 的阅读会话保存仅可 claim 一次，避免多个并行的离场/章节切换保存重复写入。

4. `Aidoku/Features/Reader/Readers/Text/Paged/TextPaginator.swift` 与 `AidokuTests/TextPaginatorTests.swift`
   - 删除 10,000 页硬截断；为每页采用可增长的 bounded look-ahead，并防护无效布局 range，避免丢弃尾部或无限循环。
   - 新增超过 10,000 页、长 Unicode 和超大单页回归测试，检查拼接完整性与 UTF-16 range 连续性。

5. `AidokuTests/ReaderControllerRegressionTests.swift`
   - 保留空 paged reader、reader delegate 生命周期测试；新增 generation 重复保存 claim 测试。

6. `Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonViewController.swift`
   - 现有章节 generation 校验检查了加载/预加载过期结果；前后章插入的 Core Animation transaction 以 defer 确保提前返回时仍提交。未证实额外问题。

7. `Aidoku/Features/Reader/Readers/Paged/PageBackground.swift` 与 `AidokuTests/PageBackgroundTests.swift`
   - 这是先前 W52 已落盘的改动，本次覆盖审查并保留：将任意支持的 CGImage 归一化为有界 RGBA 采样缓存，使用真实像素尺寸、处理 bytesPerRow/alpha，并覆盖灰度、RGB、RGBA 和 scale 场景。
   - 不将该部分重复计入 W63 的新修改。

## 逐文件覆盖

| 文件 | 全文状态 | 本次结论 |
|---|---|---|
| `Aidoku/Features/Reader/Page/ReaderInfoPageView.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Page/ReaderPageDescriptionButtonView.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Page/ReaderTransitionNode.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Processing/DownsampleProcessor.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Processing/UpscaleProcessor.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/ReaderChapterListView.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/ReaderNavigationController.swift` | 已读全文 | 后续主Bot移除了额外强持初始Reader的属性，避免替换导航栈后旧Reader仍被持有；ReaderControllerRegressionTests含换栈释放回归，尚未原生运行。 |
| `Aidoku/Features/Reader/ReaderSettingsView.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/Paged/ZoomableScrollView.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/ReaderReaderDelegate.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/Text/Paged/ChapterTransitionViewController.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/Text/Paged/TextDoublePageViewController.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/Text/Paged/TextSinglePageViewController.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/Text/ReaderTextTheme.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/Text/ReaderTextViewModel.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/Text/Scroll/HostingController.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/Text/Scroll/ReaderTextView.swift` | 已读全文 | 确认 ZIP 文本提取发生在 view 初始化路径；主线程 I/O 风险保留为待运行时验证事项，未在本轮大范围重构。 |
| `Aidoku/Features/Reader/Readers/Webtoon/GIFImageNode.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/Webtoon/HeightQueryable.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/Webtoon/HostingNode.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/Webtoon/ReaderPillarboxLayoutState.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonTransitionNode.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/Webtoon/Zooming/ZoomableCollectionViewController.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/Webtoon/Zooming/ZoomableLayoutProtocol.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/ReadingMode.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Toolbar/ReaderToolbarView.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonViewModel.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonPageNode.swift` | 已读全文 | 现有 reload/cache 并发路径已检查；尚不能证明存在 stale result 或取消错误，未新增修改。 |
| `Aidoku/Features/Reader/Readers/Paged/ReaderPageViewController.swift` | 已读全文 | 现有页面加载 generation/cancel 改动已交叉核对；本轮未新增可确认问题。 |
| `Aidoku/Features/Reader/Readers/Paged/ReaderDoublePageViewController.swift` | 已读全文 | 现有双页 generation 改动已交叉核对；本轮未新增可确认问题。 |
| `Aidoku/Features/Reader/Readers/Webtoon/ReaderWebtoonViewController.swift` | 已读全文 | 已交叉核对现有章节 generation、异步预加载结果身份检查、collection batch 插入后状态校验及 transaction 收尾。未发现本轮额外可证明的问题。 |
| `Aidoku/Features/Reader/Page/ReaderPageView.swift` | 已读全文 | 现有图片处理任务取消/generation 改动已交叉核对；本轮未新增可确认问题。 |
| `Aidoku/Features/Reader/Page/MarkdownView.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Processing/CropBordersProcessor.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/ReaderTemporaryPageStore.swift` | 已读全文 | 已检查临时页目录创建、唯一文件名、archive entry 缓存清理；本轮未新增可确认问题。 |
| `Aidoku/Features/Reader/Readers/Webtoon/Zooming/ZoomableCollectionView.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Readers/Webtoon/VerticalContentOffsetPreservingLayout.swift` | 已读全文 | 现有布局排序/缩放/有限值保护改动已交叉核对；未新增可确认问题。 |
| `Aidoku/Features/Reader/Readers/Paged/ReaderPagedViewModel.swift` | 已读全文 | 已核对 load/preload generation 和返回 pages 语义；本轮配合 paged controller 使用返回值，未再修改。 |
| `Aidoku/Features/Reader/Toolbar/LiquidLensView.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/ReaderPagePrefetcher.swift` | 已读全文 | 现有取消、generation 和提交计数逻辑已交叉核对；未新增可确认问题。 |
| `Aidoku/Features/Reader/Processing/CoverInterceptorProcessor.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/Processing/PageInterceptorProcessor.swift` | 已读全文 | 已检查成功/失败路径的临时页清理；未新增可确认问题。 |
| `Aidoku/Features/Reader/Toolbar/ReaderSliderView.swift` | 已读全文 | 未发现本轮可独立证明的新问题，未修改。 |
| `Aidoku/Features/Reader/ReaderHoldingDelegate.swift` | 已读全文 | 已核对新增的按指定章节查询接口及所有 Reader 调用方；本轮未再修改。 |
| `Aidoku/Features/Reader/Readers/Text/Paged/ReaderPagedTextViewController.swift` | 已读全文 | 确认 ZIP 全文提取位于同步加载路径；主线程 I/O 风险保留，未做未经验证的重构。 |
| `Aidoku/Features/Reader/ReaderViewController.swift` | 已读全文 | 已检查 child/delegate 生命周期、章节匹配调用和会话保存。已修复旧章节异步保存可覆盖新会话状态的 race，并加入 generation / single-claim 回归覆盖；仍未在原生运行环境验证持久化时序。 |
| `Aidoku/Features/Reader/Readers/Text/Paged/TextPaginator.swift` | 已读全文 | 已检查分页 range 与 look-ahead 边界；现无 10,000 页截断，加入坏 range 尾部保全和大章节测试。 |
| `Aidoku/Features/Reader/Readers/Paged/PageBackground.swift` | 已读全文 | 已审 W52 的 RGBA 归一化、有界采样、真实像素坐标和 alpha/stride 处理；本轮未重复修改。 |
| `Aidoku/Features/Reader/Readers/Text/Scroll/ReaderTextViewController.swift` | 已读全文 | 已按“本次确认并修改的问题”完成 weak delegate、章节估算和边界指针修复。 |
| `Aidoku/Features/Reader/Readers/Paged/ReaderPagedViewController.swift` | 已读全文 | 已按“本次确认并修改的问题”完成空数组/索引保护、分割页元数据和 stale preload 修复。 |

## 验证与限制

- `git diff --check -- Aidoku/Features/Reader AidokuTests/ReaderControllerRegressionTests.swift AidokuTests/PageBackgroundTests.swift AidokuTests/TextPaginatorTests.swift` 返回 0。
- 当前环境没有 `swift` 或 `xcodebuild`，因此没有运行 Swift 原生编译、单元测试或 UI 测试，不能声称测试通过。
- 已新增/保留的测试文件需要在 macOS/Xcode 环境中编译验证，尤其是 UIKit、AidokuRunner 模型和 `ReaderHoldingDelegate` 测试替身接口。
- 未修改全局 Search、SourceSetup、Core/Sources，也未提交或推送。
- 报告不把“未发现可独立证明的问题”表述为无缺陷保证；主线程 ZIP I/O、超大图片实际峰值、极长章节分页的实机表现，以及阅读会话保存与持久化的运行时行为仍需在 macOS/iOS 环境验证。
