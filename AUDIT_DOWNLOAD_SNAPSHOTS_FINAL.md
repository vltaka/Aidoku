# 下载列表完整快照补充复核

2026-12-11，主审在 W119 的请求修订保护之后追加；保留既有刷新合并、通知、历史和排序修复。未提交、未推送。

## 确认问题与修复

DownloadedMangaView.ViewModel 的旧选择性比较只看 chapter id 和 size。相同章节在等大小重试后 failed 从 true 变 false，或者标题、卷章号、日期、嵌入 Chapter 改变时，旧比较仍认为列表相同，导致失败标识或元数据不刷新。现使用 DownloadedChapterInfo 既有 Hashable/Equatable 的完整比较；先按当前设置排序再比较，避免仅因磁盘枚举顺序不同而重复发布相同的显示列表。

DownloadsView.ViewModel 的旧选择性比较只看 id、totalSize、chapterCount、isInLibrary，忽略 title、coverUrl、sourceId、mangaId 与 directoryMangaId。现比较完整 DownloadedMangaInfo 数组；totalSize/totalCount 仍每次更新，无变化时不重新发布漫画数组。

两个共用生产更新方法由 private 调整为 internal，让 @testable 回归直接使用实际入口；没有新增替代比较器测试模型。

## 回归与验证

SettingsDownloadRegressionTests 现 **10 个 XCTest 方法**，保留原 8 个，新增：

- testChapterSnapshotPublishesSameSizeRetryStateAndMetadata：相同 id/size 下失败重试状态、标题/卷章号/日期被更新；枚举顺序变化后按当前排序得到同一列表时不发布。
- testMangaSnapshotPublishesSameSizeTitleAndCoverChanges：等大小/章节数下标题和封面仍刷新；相同完整快照不发布数组但更新汇总文字。

已核对生产数据结构的既有合成相等性及调用点，Node 静态入口检查 errors=[]。未执行 Swift 编译、XCTest 或真实 Combine/UIKit 运行；不据静态契约声称测试通过。Float NaN 不等于自身，含异常 NaN 的完整快照仍可能产生重复发布；排序已按缺失值归一化，但此处不声称完全消除了所有无变化通知。

| 文件 | 当前 EOF | SHA-256 |
|---|---:|---|
| [DownloadsView+ViewModel.swift](Aidoku/Features/Settings/Downloads/DownloadsView+ViewModel.swift) | 222 | `dcecbf6c49f19b1fe07abcc3d6aa4172a2b626dbbe10d5ae5511e41ac1ae612f` |
| [DownloadedMangaView+ViewModel.swift](Aidoku/Features/Settings/Downloads/DownloadedMangaView+ViewModel.swift) | 418 | `7d04bd640a33a38765c8963b9ea00db0f30c3ea273580da7531353fa6460fbff` |
| [SettingsDownloadRegressionTests.swift](AidokuTests/SettingsDownloadRegressionTests.swift) | 292 | `dc09e4b41378afeb15735ce2782dcfb647792c11281861f5c97b19316bbe8400` |
