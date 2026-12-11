# 日志清空生命周期补充复核

2026-12-11，主审针对 Settings 审查报告残余风险第 3 项补充。当前工作树未提交、未推送。

## 确认问题与修复

旧 LogViewController.clearLog 先清空界面，再由独立 Task 清空 store；原先 snapshotAndStream 的快照或 AsyncStream 缓冲仍可在稍后恢复旧日志。当前 clearLog 调用统一 observeLog(clearing: true)，先取消旧观察任务；旧任务在请求前、快照返回后和每次消费缓冲时检查取消。UIKit/MainActor 内的检查和界面提交之间没有 await。

LogStore.snapshotAndStream 新增默认 false 的 clearing 参数；清空、注册新订阅、返回快照在同一次无 await 的 actor 操作内完成。普通订阅保持原签名调用兼容。清空后新产生的日志继续进入新订阅；旧订阅缓冲不会转移给新订阅。清空的提交点是 store 操作执行时，不承诺保留从点击到 store 执行之间产生的日志。

## 回归与验证边界

LogStoreTests 共 5 个 @Test。新增 clearingSubscriptionStartsWithNoOldSnapshotOrBufferedEntries 直接调用生产 snapshotAndStream(clearing:)，建立旧快照及旧流缓冲，确认新快照为空、新流第一条是清空后的日志，并明确旧流仍有独立缓冲，因此 UI 的取消检查不可省略。此测试不冒充 UIKit 交错运行验证。

已全文核对两个生产文件和测试，Node 静态契约检查 errors=[]；检查共用入口、清空/订阅顺序、旧任务取消以及三个取消检查。未执行 Swift 编译、Swift Testing、UIKit 调度或设备性能测量。

| 文件 | 当前 EOF | SHA-256 |
|---|---:|---|
| [LogStore.swift](Aidoku/Core/Logging/LogStore.swift) | 112 | `2d9eebddfba57517d57365083a6aea8b6cd9ab277796fa00651dfe827068ad87` |
| [LogViewController.swift](Aidoku/Features/Settings/LogViewController.swift) | 110 | `329bd863c27af2e757af46c9cc5a727f365198340336290d3433d29bac687377` |
| [LogStoreTests.swift](AidokuTests/LogStoreTests.swift) | 76 | `9a80d37daf7ae9c3ed19fe6ae76887df6828f5c59fd36b51d0b6bb7359434a09` |
