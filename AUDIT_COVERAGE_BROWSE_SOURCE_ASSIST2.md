# Browse / Search / Source 全量审查覆盖

任务：W55；日期：2026-12-11。仓库：`/home/dsh/.dsh/bot/workspace/Aidoku`。禁止提交推送；保留工作树既有修改。此报告供 a1 接续，结论针对读取时的工作树快照，不代表并行修改后的文件自动复核。

## 覆盖与归属

范围中共 **68 个 Swift 文件，68/68 已实际完整读取至 EOF**。逐文件清单如下。协助2 完整读取 Browse 控制器和 ViewModel；4 在 W56 读取其余 Browse 与 Search；6 在 W58 读取 Legacy/Filter/Error；5 在 W57 读取 Source 顶层/Settings/Home，其中 6 文件由 2 在 W60/W61 完整读取并返回，失败的 W59 未算覆盖。全文阅读不是只 grep；工具裁剪区域由各阅读者补读。合计读取快照约 **15,466 行**（含本轮 SourceErrorView 复核至165行）；行数是阅读快照，不承诺并行修改后仍相同。辅助读取 SourceManager.remove / publish / notify 路径及 SourceStore，不把辅助片段算入68文件。

## 本轮落地修改

1. [BrowseViewController.swift](Aidoku/Features/Browse/BrowseViewController.swift:187)：批量卸载不再传 `skipUpdateNotification: true`，复用每次 `remove(sourceKey:)` 既有的 SourceStore 发布、sourceUnloaded 与 updateSourceList 通知。此前仅本地 reload，Search 与全局 store 可残留卸载源。本轮没有编辑 SourceManager.swift，也没有新增 API。取舍是每个成功卸载源分别发布/通知；合批优化留待 SourceManager 所有者处理，不能只在 Browse 发通知而漏发布 store。
2. [BrowseViewController.swift](Aidoku/Features/Browse/BrowseViewController.swift:350)：table delegate 拒绝跨 section 的 proposed destination；data source moveRowAt 再校验来源/目标 section 和 SourceItem.section。防止拖动将 Pinned 移出该 section 并间接取消置顶。
3. [BrowseViewModel.swift](Aidoku/Features/Browse/BrowseViewModel.swift:68)：新增 reorderPinnedSources，仅重排可见 pins 在完整持久化列表中的槽位，保留搜索隐藏的 pins；拒绝重复或非当前 pinned 的 ID。原先把搜索结果的可见 pins 直接覆盖完整 pinnedList，会丢失隐藏置顶项。
4. [SourceErrorView.swift](Aidoku/Features/Source/Error/SourceErrorView.swift:90)：在已授权 Error 范围补修本轮全文审查发现的 retry completion 竞态。记录最新错误是否可重试；重试进行中不重新展示按钮；完成后停止 spinner 并按最新错误/回调决定按钮状态，避免新 unimplemented 错误被旧完成回调恢复 Retry。
5. W51 既有 [range 联合校验](Aidoku/Features/Source/Filter/FilterListSheetView.swift:11)、[visibility generation](Aidoku/Features/Source/Error/SourceErrorView.swift:106) 与 [snapshot 删除保护](Aidoku/Features/Browse/BrowseViewController.swift:614) 保留。range 两端 finite/min/max/交叉检查、Apply/Save/onDisappear 保护及两套 Reset 均复核；旧 hide 不会再隐藏新 show。

本轮未编辑 SourceManager、SourceSetup、Search、Legacy、Home、导入或 Reader；除上述3个 Swift 文件外只新增本报告。Filter 的W51修改未回退。

## 逐文件全文结论

以下链接相对仓库根。每行均完整读取；“未确认新增问题”只指静态审查，不表示编译或设备运行验证通过。B/S/L 编号对应后文残留问题。

| 文件 | 阅读快照行数 | 阅读者 | 完整阅读结论 |
|---|---:|---|---|
| [Browse/AddSource/AddSourceFilterMenu.swift](Aidoku/Features/Browse/AddSource/AddSourceFilterMenu.swift) | 117 | 4 | 语言菜单归一化后保存；与过滤口径不一致，B2。 |
| [Browse/AddSource/AddSourceView.swift](Aidoku/Features/Browse/AddSource/AddSourceView.swift) | 376 | 4 | 安装后按ID重查索引修复存在；B2，reload竞态候选。 |
| [Browse/AddSource/ExternalSourceTableCell.swift](Aidoku/Features/Browse/AddSource/ExternalSourceTableCell.swift) | 82 | 4 | import成功后回调；未确认新增问题。 |
| [Browse/AddSource/GetButton.swift](Aidoku/Features/Browse/AddSource/GetButton.swift) | 50 | 4 | 同步loading守卫已存在。 |
| [Browse/BrowseViewController.swift](Aidoku/Features/Browse/BrowseViewController.swift) | 759 | 协助2 | 本轮修复卸载通知与跨section重排；既有下载身份/legacy提示/snapshot保护保留。 |
| [Browse/BrowseViewModel.swift](Aidoku/Features/Browse/BrowseViewModel.swift) | 237 | 协助2 | 源列表/筛选/更新全文已读；本轮保留隐藏pins重排。 |
| [Browse/SmallSectionHeaderConfiguration.swift](Aidoku/Features/Browse/SmallSectionHeaderConfiguration.swift) | 59 | 4 | 内容配置及布局；未确认新增问题。 |
| [Browse/SourceCell/GetButtonView.swift](Aidoku/Features/Browse/SourceCell/GetButtonView.swift) | 133 | 4 | downloading禁交互；未确认新增问题。 |
| [Browse/SourceCell/SourceTableViewCell.swift](Aidoku/Features/Browse/SourceCell/SourceTableViewCell.swift) | 267 | 4 | 图片取消、generation和复用身份保护已存在。 |
| [Browse/SourceSetup/KavitaSetupView.swift](Aidoku/Features/Browse/SourceSetup/KavitaSetupView.swift) | 155 | 4 | 创建前取消检查存在；认证信息发布时序候选。 |
| [Browse/SourceSetup/KomgaSetupView.swift](Aidoku/Features/Browse/SourceSetup/KomgaSetupView.swift) | 76 | 4 | 凭证校验及取消检查存在；未确认子路径拼接缺陷。 |
| [Browse/SourceSetup/LocalSetupView.swift](Aidoku/Features/Browse/SourceSetup/LocalSetupView.swift) | 75 | 4 | 忽略创建失败返回值，B3；重复提交候选。 |
| [Browse/SourceSetup/OIDCLoginView.swift](Aidoku/Features/Browse/SourceSetup/OIDCLoginView.swift) | 132 | 4 | 隔离cookie store、主框架回调、单次处理与迟到回调保护已存在。 |
| [Browse/SourceSetup/SelfHostedSourceSetupView.swift](Aidoku/Features/Browse/SourceSetup/SelfHostedSourceSetupView.swift) | 533 | 4 | 单提交任务、取消/generation已存在；唯一性输入和生命周期待原生验证。 |
| [Browse/SourceSetup/SuwayomiSetupView.swift](Aidoku/Features/Browse/SourceSetup/SuwayomiSetupView.swift) | 87 | 4 | 创建前取消检查存在；认证信息发布时序候选。 |
| [Search/SearchContentView.swift](Aidoku/Features/Search/SearchContentView.swift) | 192 | 4 | debounce期间旧View More仍可点击，B1。 |
| [Search/SearchContentView+ViewModel.swift](Aidoku/Features/Search/SearchContentView+ViewModel.swift) | 286 | 4 | MainActor、generation、并发上限3和最新查询保护存在；结果缺查询身份，B1。 |
| [Search/SearchViewController.swift](Aidoku/Features/Search/SearchViewController.swift) | 478 | 4 | loadSources generation存在；legacy预填搭配当前查询，B1。 |
| [Source/Error/ErrorView.swift](Aidoku/Features/Source/Error/ErrorView.swift) | 87 | 6 | retry/restart/error分类已读；未确认新增问题。 |
| [Source/Error/SourceErrorView.swift](Aidoku/Features/Source/Error/SourceErrorView.swift) | 165 | 6、协助2 | W51 visibility保护有效；本轮修复retry完成覆盖最新错误状态。 |
| [Source/Filter/CheckFilterView.swift](Aidoku/Features/Source/Filter/CheckFilterView.swift) | 151 | 6 | 三态/default绑定已读；未确认新增问题。 |
| [Source/Filter/FilterBadgeView.swift](Aidoku/Features/Source/Filter/FilterBadgeView.swift) | 28 | 6 | 纯展示；未确认新增问题。 |
| [Source/Filter/FilterHeaderView.swift](Aidoku/Features/Source/Filter/FilterHeaderView.swift) | 245 | 6 | 排序、计数、sheet回调已读；未确认新增问题。 |
| [Source/Filter/FilterLabelView.swift](Aidoku/Features/Source/Filter/FilterLabelView.swift) | 77 | 6 | 标签样式；未确认新增问题。 |
| [Source/Filter/FilterListSheetView.swift](Aidoku/Features/Source/Filter/FilterListSheetView.swift) | 803 | 6、协助2(W51) | W51联合校验及Apply/Save/关闭保护有效；数字输入提交顺序待设备验证。 |
| [Source/Filter/HCollectionGrid.swift](Aidoku/Features/Source/Filter/HCollectionGrid.swift) | 142 | 6 | 行数下限/布局已读；旋转和Dynamic Type待验证。 |
| [Source/Filter/MultiSelectFilterView.swift](Aidoku/Features/Source/Filter/MultiSelectFilterView.swift) | 331 | 6 | 默认包含/排除、ID映射已读；未确认新增问题。 |
| [Source/Filter/SavedSearch.swift](Aidoku/Features/Source/Filter/SavedSearch.swift) | 14 | 6 | Codable模型；未确认新增问题。 |
| [Source/Filter/SelectFilterView.swift](Aidoku/Features/Source/Filter/SelectFilterView.swift) | 236 | 6 | 默认值、ID回退、搜索已读；未确认新增问题。 |
| [Source/Filter/SortFilterView.swift](Aidoku/Features/Source/Filter/SortFilterView.swift) | 220 | 6 | 排序/default同步已读；负index外部输入待依赖验证。 |
| [Source/Filter/WrappingHStack.swift](Aidoku/Features/Source/Filter/WrappingHStack.swift) | 125 | 6 | alignment/state同步已读；布局待设备验证。 |
| [Source/Home/Carousel.swift](Aidoku/Features/Source/Home/Carousel.swift) | 435 | 2(W60) | token相同跳过重配；承接S3；滚动活跃状态/间隔保护存在。 |
| [Source/Home/CollectionView.swift](Aidoku/Features/Source/Home/CollectionView.swift) | 209 | 2(W60) | token决定cell/layout更新，S3/S4；后台延迟应用存在。 |
| [Source/Home/HomeComponents/HomeBigScrollerView.swift](Aidoku/Features/Source/Home/HomeComponents/HomeBigScrollerView.swift) | 360 | 5 | 内容token漏项S3、收藏缓存S7。 |
| [Source/Home/HomeComponents/HomeChapterListView.swift](Aidoku/Features/Source/Home/HomeComponents/HomeChapterListView.swift) | 267 | 2(W60) | 内容/布局token S3/S4、收藏缓存S7。 |
| [Source/Home/HomeComponents/HomeFiltersView.swift](Aidoku/Features/Source/Home/HomeComponents/HomeFiltersView.swift) | 157 | 5 | 未确认新增问题。 |
| [Source/Home/HomeComponents/HomeImageScrollerView.swift](Aidoku/Features/Source/Home/HomeComponents/HomeImageScrollerView.swift) | 179 | 5 | task取消、scenePhase及有限间隔检查存在。 |
| [Source/Home/HomeComponents/HomeLinksView.swift](Aidoku/Features/Source/Home/HomeComponents/HomeLinksView.swift) | 108 | 5 | HTTP/HTTPS限制存在；未确认新增问题。 |
| [Source/Home/HomeComponents/HomeListView.swift](Aidoku/Features/Source/Home/HomeComponents/HomeListView.swift) | 562 | 2(W60) | 内容/布局token S3/S4、分页闩锁S5、收藏缓存S7。 |
| [Source/Home/HomeComponents/HomeScrollerView.swift](Aidoku/Features/Source/Home/HomeComponents/HomeScrollerView.swift) | 378 | 5 | HTTP/HTTPS限制存在；未确认新增问题。 |
| [Source/Home/HomeComponents/TitleView.swift](Aidoku/Features/Source/Home/HomeComponents/TitleView.swift) | 57 | 5 | 未确认新增问题。 |
| [Source/Home/HomeGridView.swift](Aidoku/Features/Source/Home/HomeGridView.swift) | 455 | 2(W60) | 分页完成兜底、generation及后台宽度保护存在。 |
| [Source/Home/MangaGridButtonStyle.swift](Aidoku/Features/Source/Home/MangaGridButtonStyle.swift) | 18 | 5 | 未确认新增问题。 |
| [Source/Legacy/Filters/FilterCell.swift](Aidoku/Features/Source/Legacy/Filters/FilterCell.swift) | 194 | 6 | 确认detailView/parent强引用环L1。 |
| [Source/Legacy/Filters/FilterModalViewController.swift](Aidoku/Features/Source/Legacy/Filters/FilterModalViewController.swift) | 129 | 6 | 浮层、Reset/Done、尺寸已读；未确认新增问题。 |
| [Source/Legacy/Filters/FilterStackView.swift](Aidoku/Features/Source/Legacy/Filters/FilterStackView.swift) | 62 | 6 | 子项和图标已读；参与L1。 |
| [Source/Legacy/Info/SourceInfoHeaderView.swift](Aidoku/Features/Source/Legacy/Info/SourceInfoHeaderView.swift) | 100 | 6 | 信息布局已读；未确认新增问题。 |
| [Source/Legacy/Info/SourceInfoViewController.swift](Aidoku/Features/Source/Legacy/Info/SourceInfoViewController.swift) | 170 | 6 | section映射已读；未确认新增问题。 |
| [Source/Legacy/MangaListSelectionHeader.swift](Aidoku/Features/Source/Legacy/MangaListSelectionHeader.swift) | 112 | 6 | selectedOption直接赋值不更新menu，L3。 |
| [Source/Legacy/Settings/SegmentTableViewCell.swift](Aidoku/Features/Source/Legacy/Settings/SegmentTableViewCell.swift) | 93 | 6 | 持久化/依赖监听已读；当前仅init传item。 |
| [Source/Legacy/Settings/SettingSelectViewController.swift](Aidoku/Features/Source/Legacy/Settings/SettingSelectViewController.swift) | 162 | 6 | 单/多选与通知已读；未确认新增问题。 |
| [Source/Legacy/Settings/SettingsTableViewController.swift](Aidoku/Features/Source/Legacy/Settings/SettingsTableViewController.swift) | 422 | 6 | observer生命周期修复存在；authToDisable认证前写入L4。 |
| [Source/Legacy/Settings/StepperTableViewCell.swift](Aidoku/Features/Source/Legacy/Settings/StepperTableViewCell.swift) | 47 | 6 | 布局已读；未确认新增问题。 |
| [Source/Legacy/Settings/TextInputTableViewCell.swift](Aidoku/Features/Source/Legacy/Settings/TextInputTableViewCell.swift) | 114 | 6 | 写入缺少key通知L5。 |
| [Source/Legacy/SourceViewController.swift](Aidoku/Features/Source/Legacy/SourceViewController.swift) | 517 | 6 | 分页/筛选/书签全文已读；cell书签身份保护存在，L3。 |
| [Source/Legacy/SourceViewModel.swift](Aidoku/Features/Source/Legacy/SourceViewModel.swift) | 222 | 6 | generation/单请求保护存在；失败推进页码L2。 |
| [Source/ListingsHeaderView.swift](Aidoku/Features/Source/ListingsHeaderView.swift) | 157 | 5 | 并发load过期回写S1。 |
| [Source/LocalFileImportView.swift](Aidoku/Features/Source/LocalFileImportView.swift) | 731 | 5 | 查重/选择ID S8/S9、重复提交S10；异步输入校验候选。 |
| [Source/MangaListViewController.swift](Aidoku/Features/Source/MangaListViewController.swift) | 302 | 5 | generation/单请求/去重存在；首次空页S6。 |
| [Source/NewSourceViewController.swift](Aidoku/Features/Source/NewSourceViewController.swift) | 816 | 2(W61) | scheme S11、约束累积S12；动画时序候选。 |
| [Source/SearchFilterHeaderView.swift](Aidoku/Features/Source/SearchFilterHeaderView.swift) | 68 | 5 | 并发load过期回写S1。 |
| [Source/Settings/SourceSettingsView.swift](Aidoku/Features/Source/Settings/SourceSettingsView.swift) | 179 | 5 | 并发load过期回写S1；WK域匹配待验证。 |
| [Source/Settings/SourceTableCell.swift](Aidoku/Features/Source/Settings/SourceTableCell.swift) | 51 | 5 | 未确认新增问题。 |
| [Source/SourceHomeContentView.swift](Aidoku/Features/Source/SourceHomeContentView.swift) | 516 | 5 | 主home/listing世代保护存在；reload listings赋值时序S2。 |
| [Source/SourceHomeSkeletonView.swift](Aidoku/Features/Source/SourceHomeSkeletonView.swift) | 54 | 5 | 正常缓存成对写入；损坏奇数缓存仅列风险。 |
| [Source/SourceListingViewController.swift](Aidoku/Features/Source/SourceListingViewController.swift) | 22 | 5 | 未确认新增问题。 |
| [Source/SourceSearchViewController.swift](Aidoku/Features/Source/SourceSearchViewController.swift) | 171 | 5 | 末cell触发分页，首次空页S6。 |
| [Source/SourceSearchViewModel.swift](Aidoku/Features/Source/SourceSearchViewModel.swift) | 152 | 5 | 世代/单分页/去重与中间空页循环存在；首次空页S6。 |

## 确认残留问题：未扩改，交 a1 分配

下列“确定”是代码路径结论，不表示设备复现；区域语言、空页、异常scheme等均说明触发条件。SourceSetup/Search由主Bot并行修改，需以其最终代码复核，不覆盖其改动。

### Browse / 全局 Search

- **B1 P2，旧结果与新查询混页。** [Search VM:51](Aidoku/Features/Search/SearchContentView+ViewModel.swift:51) 输入B后debounce约1秒，旧A结果到fetchData:233才清空；[View More:182](Aidoku/Features/Search/SearchContentView.swift:182)仍可点。[open:421](Aidoku/Features/Search/SearchViewController.swift:421) legacy分支以当前B设titleQuery，预填A结果/currentPage=1；随后 [legacy分页:57](Aidoku/Features/Source/Legacy/SourceViewModel.swift:57) 请求B第2页，形成A第1页+B后续页。应让结果携带所属query，或query变化即失效旧导航入口。
- **B2 P2，条件性区域语言误过滤。** [菜单:57](Aidoku/Features/Browse/AddSource/AddSourceFilterMenu.swift:57)保存normalized code，[过滤:362](Aidoku/Features/Browse/AddSource/AddSourceView.swift:362)却比较原始info.languages/lang。`en-US → en`、`zh-Hans → zh`时勾选语言仍丢源。解码没有归一化；未取线上列表估计影响数量。
- **B3 P2，本地源创建失败仍关闭页面。** [LocalSetup:70](Aidoku/Features/Browse/SourceSetup/LocalSetupView.swift:70)忽略createCustomSource返回值直接dismiss；SourceManager数据库失败返回nil。应保留页面并反馈失败；不修改主Bot所有的SourceSetup。

### Source Home / 新源 / 导入

- **S1 P2，旧加载覆盖新状态。** [ListingsHeader:40](Aidoku/Features/Source/ListingsHeaderView.swift:40)、[SearchFilterHeader:46](Aidoku/Features/Source/SearchFilterHeaderView.swift:46)、[SourceSettings:89](Aidoku/Features/Source/Settings/SourceSettingsView.swift:89)各有初始task与通知/重试并发入口；await后不核对generation，旧成功/错误可覆盖新结果。动态设置成功分支亦未清除并发写入的error。
- **S2 P2，reload取消检查晚于listings赋值。** [SourceHomeContent:317](Aidoku/Features/Source/SourceHomeContentView.swift:317)的getListings在319–320赋值，322才查取消；重叠reload留下旧导航列表。主home/listing请求已有世代保护，不复报。
- **S3 P2，内容token漏字段导致可见cell不更新。** [BigScroller:32](Aidoku/Features/Source/Home/HomeComponents/HomeBigScrollerView.swift:32)漏authors/description/tags内容/contentRating；[HomeList:152](Aidoku/Features/Source/Home/HomeComponents/HomeListView.swift:152)漏imageUrl/subtitle/tags/非manga title；[ChapterList:49](Aidoku/Features/Source/Home/HomeComponents/HomeChapterListView.swift:49)漏cover/dateUploaded/chapter.key。[Carousel:70](Aidoku/Features/Source/Home/Carousel.swift:70)、[CollectionView:114](Aidoku/Features/Source/Home/CollectionView.swift:114)同token跳过重配，更新coordinator.parent不能替换已有hosting cell.rootView，包含旧按钮捕获的entry。List/Chapter对应paged分支。
- **S4 P2，布局token漏实际分组参数。** [HomeList:203](Aidoku/Features/Source/Home/HomeComponents/HomeListView.swift:203)仅cellHeight，[ChapterList:95](Aidoku/Features/Source/Home/HomeComponents/HomeChapterListView.swift:95)仅coverHeight；但[CollectionView:170](Aidoku/Features/Source/Home/CollectionView.swift:170)按totalItems钳制组行数、202捕获paging。pageSize=3时partial从1条增至至少3条，外框改变而live layout保持旧1行组；pageSize变化同类。
- **S5 P2，HomeList空页分页闩锁。** [HomeList:299](Aidoku/Features/Source/Home/HomeComponents/HomeListView.swift:299)设loadingMore=true，task结束无复位，只在entries变化复位。下一页空entries且hasNextPage=true时父级推进页码但追加空数组不改变entries，触底节点持续隐藏。Grid已有完成兜底。
- **S6 P2，首次空页无法继续分页。** [Search VM:69](Aidoku/Features/Source/SourceSearchViewModel.swift:69)接受第一页空且hasNextPage=true；[Search VC:135](Aidoku/Features/Source/SourceSearchViewController.swift:135)仅末cell触发下一页，空列表没有cell。[MangaList VC:274](Aidoku/Features/Source/MangaListViewController.swift:274)同形。搜索中间空页已有循环，初始请求遗漏。
- **S7 P2，内部收藏缓存不随新entries补载。** [BigScroller:204](Aidoku/Features/Source/Home/HomeComponents/HomeBigScrollerView.swift:204)、[HomeList:241](Aidoku/Features/Source/Home/HomeComponents/HomeListView.swift:241)、[ChapterList:123](Aidoku/Features/Source/Home/HomeComponents/HomeChapterListView.swift:123)用loadedBookmarks限制首次查询。partial A完成后加入已收藏B，不补查B；BigScroller也未听收藏增删通知。HomeList外部bookmark binding路径不受此内部缓存问题影响。
- **S8 P2，导入查重ID编码不同。** [LocalFileImport:408](Aidoku/Features/Source/LocalFileImportView.swift:408)及441使用seriesName.percentEncoded；[LocalFileManager:290](Aidoku/Core/Sources/BuiltIn/Local/LocalFileManager.swift:290)用normalized原文ID，[DataManager:31](Aidoku/Core/Sources/BuiltIn/Local/LocalFileDataManager.swift:31)精确查找。`A B`按`A%20B`查询漏查现有系列，错误开放新建路径；不据此声称必有两个数据库系列。
- **S9 P2，选择现有系列把title当ID。** [LocalFileImport:588](Aidoku/Features/Source/LocalFileImportView.swift:588)将item.name传作id、632写selectedMangaId；[DataManager:94](Aidoku/Core/Sources/BuiltIn/Local/LocalFileDataManager.swift:94)的name实际为数据库title，可来自ComicInfo.series而非目录ID。title≠id时章节导入错误目录/身份，需LocalSeriesInfo携带真实ID。
- **S10 P2，导入重复提交。** [LocalFileImport:111](Aidoku/Features/Source/LocalFileImportView.swift:111)、551各自启动task；449–467无in-flight守卫，loadingImport只用于文件选择，慢上传可再触发同操作。底层存在文件改名复制，不提供本次操作去重；未验证具体并发文件结果。
- **S11 P2，网站scheme校验过宽。** [NewSource VC:617](Aidoku/Features/Source/NewSourceViewController.swift:617)使用hasPrefix("http")，允许httpx/httpsfoo进入SFSafariViewController；应严格http/https。输入校验缺陷确定，原生异常后果未运行。
- **S12 P3，退出搜索重复激活约束。** [NewSource VC:565](Aidoku/Features/Source/NewSourceViewController.swift:565)每次hide完成调用constrain，341–372重新创建overlay/main/listing约束；这些view未移除，旧约束仍在。反复搜索/取消线性积累约束；不静态宣称立即冲突。

### Legacy

- **L1 P2，筛选视图强引用环。** [FilterCell:19](Aidoku/Features/Source/Legacy/Filters/FilterCell.swift:19)持detailView，78–82传self为parent；[FilterStack:13](Aidoku/Features/Source/Legacy/Filters/FilterStackView.swift:13)强持parent。group/sort/select构造后Cell→Stack→Cell，关闭浮层无法释放，反复打开累积。
- **L2 P2，分页失败提交为末页。** [SourceViewModel:74](Aidoku/Features/Source/Legacy/SourceViewModel.swift:74)用try?，失败后89–92推进currentPage并hasMore=false；[controller:313](Aidoku/Features/Source/Legacy/SourceViewController.swift:313)受hasMore限制，临时第二页失败后无法滚动重试，只能刷新重来。现有世代/单请求保护有效。
- **L3 P2，首次listing菜单标题/勾选错误。** [SourceVC:72](Aidoku/Features/Source/Legacy/SourceViewController.swift:72)先赋options触发menu，再赋selectedOption；[Header:33](Aidoku/Features/Source/Legacy/MangaListSelectionHeader.swift:33)无didSet。实际非首项却仍显示旧0项；初始化updateHeaderListing可能在header创建前直接返回。
- **L4 P2，条件性authToDisable认证前已关闭。** [SettingsVC:100](Aidoku/Features/Source/Legacy/Settings/SettingsTableViewController.swift:100)绑定UISwitch，[UISwitch:50](Aidoku/Extensions/UIKit/UISwitch.swift:50)valueChanged先持久化，handler102–115才异步认证，118–120先发通知/action。失败后回滚不能撤销依赖方已观察到的关闭；触发条件为legacy配置authToDisable=true。
- **L5 P2，文本设置写入缺key通知。** [TextInput:100](Aidoku/Features/Source/Legacy/Settings/TextInputTableViewCell.swift:100)只发item.notification而非key；自身71–78及requires/detail按key监听。无自定义notification时保存了值但相关UI不更新；select/segment均发key通知。

## 候选与原生验证边界

- AddSource通知task可重叠reload，过滤在await前快照设置，缺提交generation；未受控调度复现，保留候选。
- LocalSetup双系统按钮直接开task，无提交守卫；SourceManager串行化不等于固定local key去重。未核模型唯一约束，不声称已产生重复行。
- Kavita/Suwayomi token/cookie写入晚于createCustomSource发布；首次消费是否缓存认证需完整runner链确认。
- SelfHosted名称/服务器快照只加载一次；空白、尾斜线与trim检查顺序及OIDC父页onDisappear需原生核验。
- LocalFileImport输入校验（342、425、441）和搜索（608）缺await后输入快照/世代；底层CoreData串行但多步异步时序未实测，不作为已复现结果。
- NewSource搜索显隐完成回调无目标状态/代次检查，需快速打开/取消/再打开；网站请求离页后的present、私有selector/KVC需设备核验。
- SourceHomeSkeleton正常写入为成对数组；损坏奇数持久化缓存索引风险仅列候选。
- SourceSettings WK record.displayName与URL host的精确域匹配，父/子域清理范围需原生核验。
- Carousel缩短数据/旋转页码、BigScroller hasTags改高度未同步live flow layout、两个自定义换行布局需设备验证。
- Sort负index是否可经外部AidokuRunner默认值/解码进入未确认，不报生产必崩。
- SwiftUI数字TextField的不可解析文本、尚未结束编辑时直接Apply的binding提交顺序需原生验证。联合Float值校验已复核。
- 通知线程未单凭SourceManager actor发通知就认定UIKit后台写入；目前没有确认新增主线程违规。

## 验证与限制

没有Swift/Xcode，未执行编译、XCTest、UIKit/SwiftUI设备交互、网络登录、故障注入或Instruments；不宣称原生测试通过。三个协作审查结果已核对文件数量及完整阅读声明。Node已核对报告68条唯一文件路径，分组为Browse 15 / Search 3 / Source 50，表内阅读快照合计15,466行，报告链接目标全部存在；本轮3个Swift文件与报告未检出尾随空白或冲突标记。`git diff --check`模拟实现返回普通diff，虽然作业exit 0，不能据此宣称真实git空白检查通过。代码静态追踪已覆盖卸载→publishSourceState→sourceUnloaded/updateSourceList→Search.loadSources，以及重排→完整pins持久化路径。建议原生重点验证：批量卸载后Search源集合、搜索过滤下重排不丢隐藏pins、跨section拖动、重试期间切换不可重试错误、range键盘未收起直接Apply。

没有提交、推送或改动授权外实现。

## W67 本轮复核与修复（协助2）

本轮按当前工作树重新核对并修改以下确定问题；不覆盖或回退其他 Bot 的未提交改动：

- `Aidoku/Features/Source/LocalFileImportView.swift`（825行，全文读到EOF）：系列查重统一使用 `normalized` ID，不再把显示名称编码后查询；选择已有系列使用 `LocalSeriesInfo.id`；搜索 task 在 await 后检查取消状态与查询快照；系列、章节、选中系列分别使用独立 generation，并在回写前核对输入、选择和文件快照；导入按钮同时受上传中、已导入、校验 pending/valid 状态保护。上传成功后先标记完成并发送 refresh-content，再检查取消并关闭页面，避免成功后取消导致重复提交或漏刷新。
- `Aidoku/Core/Sources/BuiltIn/Local/LocalModels.swift`（45行，全文读到EOF）：`LocalSeriesInfo` 增加真实 `id` 字段，保留名称与显示信息分离。
- `Aidoku/Core/Sources/BuiltIn/Local/LocalFileDataManager.swift`（493行，全文读到EOF）：`fetchLocalSeriesInfo` 映射真实数据库 ID；精确查重限定 local source，章节查重覆盖 nil/-1 表示；其余已有创建、删除、磁盘扫描改动未回退。
- `Aidoku/Features/Source/NewSourceViewController.swift`（830行，全文读到EOF）：网站地址仅接受有 host 的 http/https；搜索布局约束由已保存约束数组统一停用后重建，避免重复累积。快速显隐动画 completion 竞态、离页 present 与私有 API 风险仍未扩修。
- `AidokuTests/SourceWebsiteURLTests.swift`（14行，全文读到EOF）：新增纯逻辑 URL scheme/host 回归用例；未运行 Swift Testing。

### W67 仍保留的边界

- 未添加数据库层跨多个导入 sheet/入口的原子唯一约束；DataManager 的 `try? context.save()` 失败仍被吞掉，属于外围残留，本轮未越权扩修。
- 文件选择 task 自身没有额外 generation；重复打开 picker 的迟到结果仍需原生生命周期复现。
- NewSource 的 show/hide 动画 completion 没有目标状态 generation；网站请求离页后的呈现、iOS 私有 selector/KVC，以及 SwiftUI 数字 TextField 在编辑提交顺序上的行为仍待设备验证。
- 未声明编译、Swift Testing、UIKit/SwiftUI 交互或网络验证通过。

## 本轮实际全文覆盖证据

以下路径由协助2在本轮或本段复核中实际读取至 EOF，可作为机械路径证据；模块名、grep 命中和被裁剪的历史输出不计作全文覆盖：

- `Aidoku/Features/Source/LocalFileImportView.swift`（825）
- `Aidoku/Features/Source/NewSourceViewController.swift`（830）
- `Aidoku/Core/Sources/BuiltIn/Local/LocalModels.swift`（45）
- `Aidoku/Core/Sources/BuiltIn/Local/LocalFileDataManager.swift`（493）
- `AidokuTests/SourceWebsiteURLTests.swift`（14）
- `Aidoku/Core/Sources/SourceStore.swift`（41）
- `Aidoku/Core/Tracking/OAuthTracker.swift`（49）

`Aidoku/Core/Sources/BuiltIn/Local/LocalFileManager.swift`仅读取了与本轮导入调用链相关的片段（约394–463），不计作全文覆盖。`Aidoku/Core/Sources/BuiltIn/Local/LocalFileNameParser.swift`的历史工具输出曾被裁剪，当前不计作全文覆盖。其余 Core/Sources 与 Core/Tracking 路径不据提及、grep 或摘要宣称已全文读取；旧报告中的团队历史覆盖与本轮协助2覆盖保持区分。

## 本轮静态验证

Node 静态检查确认上述5个本轮文件无尾随空白、冲突标记；LocalFileImportView 不再含旧的单一 `validationGeneration`、`searchTask` 或 `percentEncoded` 残留。当前环境没有 Swift/Xcode，未执行原生编译或测试。未提交、未推送。

