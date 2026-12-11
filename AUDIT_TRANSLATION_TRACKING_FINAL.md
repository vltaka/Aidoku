# 翻译桥与增强跟踪最终复核

## 范围与验证方式

本报告覆盖本委派范围内两个生产文件与三份专测，均逐段读取至 EOF：

| 文件 | EOF 行数 | 测试数 |
|---|---:|---:|
| [SettingsTrackingView.swift](Aidoku/Features/Settings/SettingsTrackingView.swift) | 478 | — |
| [TitleTranslation.swift](Aidoku/Features/Settings/TitleTranslation.swift) | 1820 | — |
| [SettingsTrackingGenerationTests.swift](AidokuTests/SettingsTrackingGenerationTests.swift) | 122 | 3 |
| [TitleTranslationBridgeTests.swift](AidokuTests/TitleTranslationBridgeTests.swift) | 201 | 6 |
| [TitleTranslationGenerationTests.swift](AidokuTests/TitleTranslationGenerationTests.swift) | 235 | 4 |

仓库当前分支为 `audit/performance-20261209`。当前工作树还包含其他全量审查工作产生的大量并行改动；它们不属于本报告审查范围，也未在本次复核中覆盖或重写。未提交、未推送。

环境没有 Swift/Xcode，因此本次仅静态检查；没有编译、运行测试，也不能据此声称测试通过。测试方法与预期事件顺序已静态阅读。

## 结论摘要

- S4：按source串行协调器之外，核心注册/bind/history/页队列也携带原generation；本地同步提交gate拒绝过期任务，注册返回Bool，设置页显示注册或删除失败。详见[增强专项](<AUDIT_TRACKING_ENHANCED_FINAL.md>)。
- S5：`clearAll` 增加 generation；旧翻译任务的结果、spinner 清理和 manual 标记均无法越代写回。清除不会取消网络/框架工作，只撤销旧任务的提交权限。
- S9：共享手动系统翻译桥由 MainActor 隔离，单 runner 顺序处理，取消及语言切换用请求 ID/配置代次避免旧结果误恢复 continuation。底层翻译调用必须最终返回，框架路径没有硬超时。
- `TitleTranslationStore` 本身仍未标注 `@MainActor`。核对到的同步读写入口来自 SwiftUI/UI 操作和 UIKit view-controller/action 路径；异步翻译提交、system wave 的状态访问通过 `MainActor.run` 或 MainActor 方法完成。未找到已证实的非主线程调用点，故不做无证据的全类型隔离扩展；但其同步 API/自动队列没有编译期主 actor 约束，仍是并发安全边界，未来若增加后台调用应先加隔离并适配调用点。

## 修复与实现复核

### S4 — 增强跟踪开关竞态

`EnhancedTrackingStateCoordinator` 在 MainActor 上按 sourceKey 保存 generation、最新期望状态及单一 worker。连续切换会合并成最新目标；worker 对同一 source 顺序执行，不会并发启动重复 enable/disable 流程。

enable在库藏读取前捕获核心token，库藏读取后、每条搜索前后均检查协调器及核心代次，传原token给register。register在数据库读取后/远端写前、远端返回后和本地提交前后复核；disable先使核心代次失效，再由按source的worker清队和删除。已经发出的远端请求不能撤回。

removeTrackItems为async throws，失败记录日志并通过可观察协调器显示页面错误；register返回false时当前代次的设置操作也显示失败。未自动重试或回滚开关，删除失败可能保留旧关联；后续增强写入仍被disabled gate拒绝。原协调器三项测试只覆盖操作时序，不能代替真实Manager全链路执行。

对应专测以 continuation 控制 search/register 时序，断言：search 中 disable 后只移除不注册；register 已启动时先完成注册再移除；disable 后迅速重新 enable 时只应用最新 enable。

### S5 — 清空译名与旧任务回写

`TitleTranslationStore.clearAll()` 先递增 generation，再清空译名、manual 标记及 in-flight 集合。翻译开始时捕获 generation；`completeTranslation` 在任何结束 spinner、写译名或写 manual 标记之前先校验 generation。普通/API、手动和系统 wave 的完成路径均经过此检查。自动队列条目与 wave 携带 generation；旧代次条目不会在清空后升级为新请求，清空后新代次请求仍可启动。

四个生成代次测试分别覆盖：旧自动结果被拒绝且新请求成功；旧队列项不启动；旧手动结果不能删除同 key 新请求的 in-flight 标记或恢复 manual 标记；旧系统 wave 被拒绝且新 wave 可提交。测试缓存使用 `TitleTranslationStore(defaults: nil)`，不触碰标准译名持久化。

边界：clear 操作不取消已发出的远端/API 或系统翻译；旧任务仍可运行至结束，但不得提交任何状态。

### S9 — 共享系统翻译桥

`SystemTranslationBridge` 与承载共享实例的 `SystemTranslationHost` 标注 MainActor。请求在 pending 队列与按 UUID 保存的 continuation 表中关联；每次完成/取消通过 `removeValue` 取得 continuation，避免晚到结果二次恢复。runner 设单一运行门闩，按 FIFO 消费请求。语言配置重建时递增配置代次，旧 runner 的结果被拒绝；它释放门闩后会 invalidate 当前 configuration，让新 host 有机会处理新队列。host runner 取消时，在正在进行的翻译返回后将余下请求以 nil 完成。

桥测试现有6个声明，新增旧语言host延迟启动场景：SwiftUI任务捕获创建时的配置代次，runner入口拒绝过期host，避免旧host消费新语言队列。主审已核对生产桥与201行专测；详见[host代次报告](<AUDIT_TRANSLATION_HOST_FINAL.md>)。桥测试覆盖并发请求串行与结果对应、排队取消、在途取消后晚到结果不重复恢复且新请求可用、host runner取消时余项收敛、语言变化拒绝旧会话结果并唤醒新队列。等待pending数量使用continuation门闩，不以固定yield次数判断完成。

边界：底层 `TranslationSession.translate` 若不响应取消且长期不返回，runner 仍会等它返回后才清理请求；此桥没有强制硬超时。真实 SwiftUI `.translationTask` 在 iOS 18 上的重启、多个 host 生命周期与框架实际行为仍需原生构建和设备验证。

## 静态检查结果

- 生产文件：[TitleTranslation.swift](Aidoku/Features/Settings/TitleTranslation.swift)、[SettingsTrackingView.swift](Aidoku/Features/Settings/SettingsTrackingView.swift)。
- 专测文件：[TitleTranslationBridgeTests.swift](AidokuTests/TitleTranslationBridgeTests.swift)、[SettingsTrackingGenerationTests.swift](AidokuTests/SettingsTrackingGenerationTests.swift)、[TitleTranslationGenerationTests.swift](AidokuTests/TitleTranslationGenerationTests.swift)。
- 旧稿所称git diff --check通过不计入当前验证；模拟shell曾返回普通diff。主审Node逐行检查无冲突标记、行尾空白或缺失末尾换行，该检查不解析Swift。
- 未编译、未运行测试；未提交、未推送。
