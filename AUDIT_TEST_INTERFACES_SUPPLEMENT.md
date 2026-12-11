# AidokuTests 接口与盘点补充 — 主审

## 快照与方法

2026-12-11T15:08:45.608Z递归清点生产与测试两个Swift目录：530个Swift＝476生产＋53测试＋1 Support。测试有277个Swift Testing `@Test`宏和10个XCTest方法。宏声明数不是参数化测试运行次数；计数包含同一行@MainActor @Test。XCTest方法仅在继承XCTestCase的文件计数；Support中的Source.test是工厂方法。

同一快照对上述530个Swift检查冲突标记、行尾空白和末尾换行，诊断0。检查不包含Swift解析、类型检查或SDK重载解析。生产及测试修改已停止，当前为主审最终文本盘点；原生验证另列。

[原测试接口报告](<AUDIT_TEST_INTERFACES_ASSIST3.md>)保留其原审查记录：页头36测试＋1 Support/161宏已经过时，表中实际列37个测试文件。当前相对原表缺少16个测试文件，以下补齐；已有文件的测试声明也有增长，不能只给旧161加新文件数。

## 本轮补充核对

| 文件 | 当前声明 | 已全文阅读及核对范围 |
|---|---:|---|
| [DatabaseRegressionTests.swift](<AidokuTests/DatabaseRegressionTests.swift>) | 11宏 | 原6项保留；新增章替换输入顺序/重复/幂等与解锁历史关系2项，日期普通截断/越界拒绝、两模型转换及实际JSON备份恢复后异步历史读取3项。当前241行已全文复核；注入isolated NSPersistentCloudKitContainer、生产方法及Backup入口签名存在，未原生运行。 |
| [GridColumnCountRegressionTests.swift](<AidokuTests/GridColumnCountRegressionTests.swift>) | 5宏 | 归一化1...15、自定义/瀑布流双向设置、零/窄宽自动布局、compositional及waterfall overrides；helper与UIKit入口存在，布局帧需原生执行。 |
| [MangaSnapshotRegressionTests.swift](<AidokuTests/MangaSnapshotRegressionTests.swift>) | 11宏 | 历史/下载/书架的旧请求与清空、通知期间保留修改、不重复扫描、混合元数据排序、下载筛选删除联动、锁定章节开始阅读随下载与删除更新。MainActor门闩和注入闭包与当前生产入口一致；章号普通排序另测NaN/无穷归一化。 |
| [SettingsDownloadRegressionTests.swift](<AidokuTests/SettingsDownloadRegressionTests.swift>) | 10 XCTest方法 | 独立快照revision、设置清理事务失败rollback、编辑失败不dismiss、分类锁迁移的成功/失败/缺失、下载章节统一顺序与严格弱序、后台历史通知身份过滤及主线程发布、弱模型持有、等大小重试状态/元数据与漫画标题/封面快照、同一排序结果不重复发布；依赖真实Combine/UIKit行为未运行。 |
| [EnhancedTrackingGenerationTests.swift](<AidokuTests/EnhancedTrackingGenerationTests.swift>) | 3宏 | 61行已全文：直接生产gate拒关闭前token、允许重新启用新token；实际SourceManager.removeSettings入口恢复默认enabled并使旧代次失效。补显式Foundation导入。未执行原生测试，不覆盖真实注册/队列全链路。 |
| [EnhancedTrackingGateRegressionTests.swift](<AidokuTests/EnhancedTrackingGateRegressionTests.swift>) | 3宏 | 80行已全文：直接生产gate拒disabled闭包、disable/enable后拒旧token并允许新token保存真实内存CoreData、失败Bool传播且gate仍可用。它不执行TrackerManager.register/队列全链路，也未运行原生测试。 |
| [SettingsTrackingGenerationTests.swift](<AidokuTests/SettingsTrackingGenerationTests.swift>) | 3宏 | 搜索期间禁用、注册期间禁用最后清理、快速禁用后再启用只执行最新意图；Coordinator入口存在，使用continuation门闩和waitUntilIdle。最终生产复核见[增强专项](<AUDIT_TRACKING_ENHANCED_FINAL.md>)；三项是协调器时序测试。 |
| [TitleTranslationBridgeTests.swift](<AidokuTests/TitleTranslationBridgeTests.swift>) | 6宏 | 串行翻译、排队取消、在途取消后迟到结果、host取消、语言切换及旧语言host延迟启动拒绝；主审追加后201行，actor门闩resume已await，以生产pending-count continuation门闩同步，Host捕获配置代次且runner入口拒旧；尚未编译运行。 |
| [TitleTranslationGenerationTests.swift](<AidokuTests/TitleTranslationGenerationTests.swift>) | 4宏 | 清空后普通、排队、手动与系统wave的旧结果拒绝；测试注入UserDefaults=nil，与当前generation入口一致。 |
| [UpdatesRegressionTests.swift](<AidokuTests/UpdatesRegressionTests.swift>) | 10宏 | 游标在增删后的稳定性、nil日期与身份字段、完整章节ID删除与rollback、孤儿页后台快照、删除等待代次与取消、viewed实时/快照共用reducer及false/完整身份过滤、保存后新章不入旧载荷、真实必填字段校验失败rollback；非throwing后台包装返回Sendable PageLoadResult，未验证CoreData实际排序和SDK。 |
| [SourcesAuditRegressionTests.swift](<AidokuTests/SourcesAuditRegressionTests.swift>) | 13宏 | 已全文阅读；config溢出/Unicode marker、旧HTTP方法、精确设置命名空间、Komga标签、Kavita挂载路径、Suwayomi hiatus、本地ZIP页与描述fallback、WASM内存/数组/整数边界；外部模块未编译。 |
| [SourcesTransactionRegressionTests.swift](<AidokuTests/SourcesTransactionRegressionTests.swift>) | 13宏 | 当前381行已分段全文复核：真实临时包替换、各阶段故障与唯一旧备份保留；生产SourcePersistence事务的注入save失败rollback；实际LocalFileManager.uploadFile/scanLocalFiles的manga/chapter失败、保文件、重试不重复及删除/封面失败隔离。当前联合save故障为注入闭包抛错，测试已明确命名InjectedSaveFailure，不能称真实CoreData验证失败；Sources专项记录其边界。 |
| [KavitaMirrorRegressionTests.swift](<AidokuTests/KavitaMirrorRegressionTests.swift>) | 2宏 | 当前81行已全文复核；实际Kavita runner的library和6路筛选通过受控URLProtocol验证镜像记忆，下次请求复用镜像；两条.invalid域限定拦截、串行suite及唯一设置键清理。URLSession协议接管与外部runner均未原生执行。 |
| [CategoryTransactionRegressionTests.swift](<AidokuTests/CategoryTransactionRegressionTests.swift>) | 7宏 | 当前183行已全文：稀疏sort与对象身份、两类同名隔离、多选目标、隐藏损坏组、非法/重复/过期快照、注入fetch/save失败、真实必填title校验失败及异步独立context不夹带viewContext编辑。生产整批入口和项目非throwing包装签名已核，未原生执行。 |
| [CloudflareRegressionTests.swift](<AidokuTests/CloudflareRegressionTests.swift>) | 6宏 | 当前333行已全文，参数展开7场景；真实CloudflareHandler actor入口控制prepare/load/cleanup/timeout副作用门闩，覆盖cleanup保持锁、同host共享、旧UUID回调拒绝、timeout/popup取消、导航前后missingParent及单调用者取消。不是另写生命周期模型；WebKit/cookie/JS/URLSession重试和Swift宏未运行。 |
| [TrackingIdentityRegressionTests.swift](<AidokuTests/TrackingIdentityRegressionTests.swift>) | 14宏 | 当前313行已分段全文复核：singleflight/迟到401、四服务refresh编码、退出换号拒旧刷新/响应/登录、失败登录保旧凭据、Shikimori错误传播、Bangumi仅collection404允许创建、AniList错误与账号缓存读取。URLProtocol、NSLock、continuation门闩、唯一持久化key和注入API签名已静态核；实际请求拦截及Swift宏/并发编译仍待原生验证。 |
| [TrackingRegressionTests.swift](<AidokuTests/TrackingRegressionTests.swift>) | 9宏 | 已全文阅读初始8项并核对新增AniList生产apiScore极端Int拒绝；OAuth时间戳、日期字段、章卷边界、HTTP、成功请求不重发、失败刷新保留凭据和增强删除事务；OAuth身份与Manager专测已另列，仍未原生运行。 |

[DownloadStorageRegressionTests.swift](<AidokuTests/DownloadStorageRegressionTests.swift>)现7宏；前3项DownloadCache断言已改async/await，路径构造方法继续nonisolated。队列取消与PartialDownload既有测试使用的路径入口不需新增await。全仓搜索两个缓存查询入口，DownloadManager、DownloadQueue与ReaderPagedViewModel调用均已有await。

## 当前全部测试和Support声明数

| 文件 | @Test | XCTest |
|---|---:|---:|
| [ArchiveTests](<AidokuTests/ArchiveTests.swift>) | 6 | 0 |
| [BackupValidationTests](<AidokuTests/BackupValidationTests.swift>) | 5 | 0 |
| [BlockingTaskTests](<AidokuTests/BlockingTaskTests.swift>) | 3 | 0 |
| [CarouselTests](<AidokuTests/CarouselTests.swift>) | 2 | 0 |
| [CategoryTransactionRegressionTests](<AidokuTests/CategoryTransactionRegressionTests.swift>) | 7 | 0 |
| [CloudflareRegressionTests](<AidokuTests/CloudflareRegressionTests.swift>) | 6 | 0 |
| [ComicInfoTests](<AidokuTests/ComicInfoTests.swift>) | 3 | 0 |
| [CoverRecoveryTests](<AidokuTests/CoverRecoveryTests.swift>) | 6 | 0 |
| [DatabaseRegressionTests](<AidokuTests/DatabaseRegressionTests.swift>) | 11 | 0 |
| [DictionaryPopupRegressionTests](<AidokuTests/DictionaryPopupRegressionTests.swift>) | 5 | 0 |
| [DictionaryRegressionTests](<AidokuTests/DictionaryRegressionTests.swift>) | 8 | 0 |
| [DownloadBackgroundTaskTests](<AidokuTests/DownloadBackgroundTaskTests.swift>) | 2 | 0 |
| [DownloadQueueCancellationTests](<AidokuTests/DownloadQueueCancellationTests.swift>) | 5 | 0 |
| [DownloadStorageRegressionTests](<AidokuTests/DownloadStorageRegressionTests.swift>) | 7 | 0 |
| [EnhancedTrackingGateRegressionTests](<AidokuTests/EnhancedTrackingGateRegressionTests.swift>) | 3 | 0 |
| [EnhancedTrackingGenerationTests](<AidokuTests/EnhancedTrackingGenerationTests.swift>) | 3 | 0 |
| [FeatureStateRegressionTests](<AidokuTests/FeatureStateRegressionTests.swift>) | 13 | 0 |
| [GlobalSearchSourceReplacementTests](<AidokuTests/GlobalSearchSourceReplacementTests.swift>) | 5 | 0 |
| [GridColumnCountRegressionTests](<AidokuTests/GridColumnCountRegressionTests.swift>) | 5 | 0 |
| [JSONAnyValueTests](<AidokuTests/JSONAnyValueTests.swift>) | 3 | 0 |
| [KavitaMirrorRegressionTests](<AidokuTests/KavitaMirrorRegressionTests.swift>) | 2 | 0 |
| [LegacyConversionTests](<AidokuTests/LegacyConversionTests.swift>) | 2 | 0 |
| [LegacyResidualRegressionTests](<AidokuTests/LegacyResidualRegressionTests.swift>) | 5 | 0 |
| [LegacySourceSettingsTests](<AidokuTests/LegacySourceSettingsTests.swift>) | 9 | 0 |
| [LibraryMigrationRegressionTests](<AidokuTests/LibraryMigrationRegressionTests.swift>) | 5 | 0 |
| [LocalFileNameParserTests](<AidokuTests/LocalFileNameParserTests.swift>) | 5 | 0 |
| [LogStoreTests](<AidokuTests/LogStoreTests.swift>) | 5 | 0 |
| [MangaSnapshotRegressionTests](<AidokuTests/MangaSnapshotRegressionTests.swift>) | 11 | 0 |
| [OAuthLoginFlowTests](<AidokuTests/OAuthLoginFlowTests.swift>) | 1 | 0 |
| [PageBackgroundTests](<AidokuTests/PageBackgroundTests.swift>) | 4 | 0 |
| [PageProcessorTests](<AidokuTests/PageProcessorTests.swift>) | 1 | 0 |
| [PartialDownloadTests](<AidokuTests/PartialDownloadTests.swift>) | 5 | 0 |
| [ReaderControllerRegressionTests](<AidokuTests/ReaderControllerRegressionTests.swift>) | 4 | 0 |
| [ReaderImageProcessingTests](<AidokuTests/ReaderImageProcessingTests.swift>) | 4 | 0 |
| [ReaderPageLoadingTests](<AidokuTests/ReaderPageLoadingTests.swift>) | 4 | 0 |
| [SearchPaginationTests](<AidokuTests/SearchPaginationTests.swift>) | 6 | 0 |
| [SettingsDownloadRegressionTests](<AidokuTests/SettingsDownloadRegressionTests.swift>) | 0 | 10 |
| [SettingsTrackingGenerationTests](<AidokuTests/SettingsTrackingGenerationTests.swift>) | 3 | 0 |
| [SettingsWebViewLifecycleTests](<AidokuTests/SettingsWebViewLifecycleTests.swift>) | 1 | 0 |
| [SourceLanguageTests](<AidokuTests/SourceLanguageTests.swift>) | 1 | 0 |
| [SourceMigrationFileTests](<AidokuTests/SourceMigrationFileTests.swift>) | 3 | 0 |
| [SourceWebsiteURLTests](<AidokuTests/SourceWebsiteURLTests.swift>) | 1 | 0 |
| [SourcesAuditRegressionTests](<AidokuTests/SourcesAuditRegressionTests.swift>) | 13 | 0 |
| [SourcesTransactionRegressionTests](<AidokuTests/SourcesTransactionRegressionTests.swift>) | 13 | 0 |
| [Support/TestableSource](<AidokuTests/Support/TestableSource.swift>) | 0 | 0 |
| [TextPaginatorTests](<AidokuTests/TextPaginatorTests.swift>) | 8 | 0 |
| [TitleTranslationBridgeTests](<AidokuTests/TitleTranslationBridgeTests.swift>) | 6 | 0 |
| [TitleTranslationGenerationTests](<AidokuTests/TitleTranslationGenerationTests.swift>) | 4 | 0 |
| [TrackerSyncTests](<AidokuTests/TrackerSyncTests.swift>) | 6 | 0 |
| [TrackingIdentityRegressionTests](<AidokuTests/TrackingIdentityRegressionTests.swift>) | 14 | 0 |
| [TrackingRegressionTests](<AidokuTests/TrackingRegressionTests.swift>) | 9 | 0 |
| [UpdatesRegressionTests](<AidokuTests/UpdatesRegressionTests.swift>) | 10 | 0 |
| [VerticalReaderLayoutTests](<AidokuTests/VerticalReaderLayoutTests.swift>) | 2 | 0 |
| [WaterfallLayoutTests](<AidokuTests/WaterfallLayoutTests.swift>) | 2 | 0 |
| 合计 | 277 | 10 |

环境无Swift/Xcode，未编译或运行以上测试。外部AidokuRunner、Swift Testing宏、actor/Sendable诊断、UIKit/CoreData/Translation实际行为和测试并行隔离仍待原生验证。全文阅读、文本扫描、模型检查与原生测试是不同证据，不互相替代。
