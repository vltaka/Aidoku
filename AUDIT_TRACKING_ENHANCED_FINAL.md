# 增强跟踪最终修复与验证边界

日期：2026-12-11（Asia/Shanghai）。本报告替代W144中途快照，主审已接管并完成集成。

## 当前范围

| 文件 | 当前EOF | 覆盖 |
|---|---:|---|
| [TrackerManager.swift](<Aidoku/Core/Tracking/TrackerManager.swift>) | 1095 | 全文及最终增量 |
| [SettingsTrackingView.swift](<Aidoku/Features/Settings/SettingsTrackingView.swift>) | 478 | 全文及最终增量 |
| [SourceManager.swift](<Aidoku/Core/Sources/SourceManager.swift>) | 1135 | Sources全文基础上的增强集成增量 |
| [EnhancedTrackingGenerationTests.swift](<AidokuTests/EnhancedTrackingGenerationTests.swift>) | 61 | 全文，3个@Test |
| [EnhancedTrackingGateRegressionTests.swift](<AidokuTests/EnhancedTrackingGateRegressionTests.swift>) | 80 | 全文，3个@Test |
| [SettingsTrackingGenerationTests.swift](<AidokuTests/SettingsTrackingGenerationTests.swift>) | 122 | 全文，3个@Test |

## 已完成修复

1. 同一source的enabled与generation由同步锁保护。Settings切换先使原代次失效，再写默认值并排队。核心bind、register、直接和默认历史入口都在首次等待前捕获原token，等待后再次验证，不能在重新启用时升级旧任务。
2. register在数据库读取后、远端写前及远端返回后检查token；返回Bool供设置层识别失败。增强create/save与历史保存的校验及同步提交位于同一最小临界区，保存失败rollback；闭包不await、不显式发送通知。
3. 通知在解锁后且再次复核token后发送。设置页以可观察协调器显示当前操作的注册、搜索或删除错误；每source串行合并最新目标，删除失败不自动重试或回滚开关。
4. 页更新以chapter/tracker/track身份维护revision和source token。网络等待后的旧成功/失败不能覆盖同key的新revision；同revision每次drain最多尝试一次，失败留到下一轮。关闭清理只删除该source的增强队列，普通tracker队列保留。
5. 持久化页队列没有可持久验证的source generation。启动时丢弃恢复出的增强项，保留普通项，避免把旧增强请求绑定到当前token后重新发送。代价是重启前尚未发送的增强进度可能丢失；没有声称它们可靠重放。
6. SourceManager三处原直接删除调用遗漏throws适配已统一修为try await/catch。源删除清设置时先设置disabled新代次，随后清页队列并删除关联；普通设置重置恢复默认enabled并换代；源加载通知前按当前默认值换代，避免同key重装沿用删除态。

## 实际检查与测试源码

主审Node文本契约共18项，核对保存gate、通知位置、绑定原token、队列sidecar、默认历史首次等待前捕获、数据库读取后再查、恢复项丢弃、设置错误提示，以及源删除/重置/重载/throws接线和实际reset测试入口。结果以最终执行快照为准。

独立JavaScript页队列模型8个场景：关闭拒旧、重新启用不升级旧token、旧成功/失败保留新revision、当前失败留下一轮、关闭期间失败不重排、普通tracker不受source禁用影响、丢弃无法验证的恢复增强项。模型不执行Swift。

三个生产gate测试覆盖关闭拒提交、新代次允许提交和同步失败Bool传播，其中包含真实内存CoreData夹具源码；另三个Generation测试覆盖旧token拒绝、新token允许及实际SourceManager.removeSettings恢复默认并使旧token失效。协调器三项是continuation时序测试，不代替Manager注册/页队列全链路。

**本环境无Swift/Xcode，未编译、未运行Swift Testing/XCTest，也未执行CoreData、WebKit或真实跟踪服务。** 文本契约及独立模型通过不能称为原生测试通过；全仓换行/空白/冲突扫描另见[测试盘点](<AUDIT_TEST_INTERFACES_SUPPLEMENT.md>)。

## 保留边界

- 已发给服务端的register或setProgress请求无法撤回，关闭不会回滚远端已接收写入。
- 同步数据库保存期间切换需等待gate锁；真实CoreData合并/观察者重入及延迟需原生验证。已核对仓库没有明确同步save通知重入gate的路径，但不据此认证框架运行行为。
- 通知在锁外复核后发布，复核与发布之间仍可能发生跨线程切换，不保证通知与UI事件的全序，也不声称关闭后绝无晚到通知。
- 源移除后的关联删除失败只记录日志，可能保留孤儿关联；未扩大为源删除与跟踪删除的跨数据库事务。
- 外部直接写UserDefaults不主动刷新已初始化的内存gate；正常Settings开关、设置重置及SourceManager加载/移除入口已接线。
- 真实并发注册/队列链路、快速开关、源重装及服务端兼容仍待Mac/Xcode与设备验证。此报告记录静态收尾，统一提交状态见[主报告](<PERFORMANCE_AUDIT.md>)。
