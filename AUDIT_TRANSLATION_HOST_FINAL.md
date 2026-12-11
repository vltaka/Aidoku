# 手动系统翻译 Host 代次绑定补修

2026-12-11，主审追加于 W128 终版复核之后；原 W128 的 1817 行生产/172 行桥测试是历史快照。未提交或推送，未编译或运行 Swift/Translation 原生测试。

## 确认问题

SystemTranslationBridge.run(session:) 原本在函数进入时才读取 configurationGeneration。SwiftUI 旧 configuration 的 translationTask 闭包若在语言切换后才进入该方法，会读取新代次；旧 TranslationSession 因而可能消费新语言队列。既有测试只覆盖 runner 已经进入后切换语言，未覆盖旧 host 延迟启动。

## 最小修复

SystemTranslationHost 在 body 中一起读取 configuration 和 currentConfigurationGeneration，闭包捕获这一对值，并显式传入 run(session:configurationGeneration:)。共用实际 runner 在拿锁和移除队列项之前检查代次相等，过期 host 立即返回；保留已有单 runner、返回后代次检查、continuation 单次恢复、取消和重新唤醒逻辑。

新增第六项桥测试 delayedOldLanguageHostCannotConsumeReplacementQueue：捕获旧日语配置代次，取消旧请求，切换英语后入队新请求，再模拟旧 host 延迟启动，断言旧翻译闭包调用数为0且新请求仍留队；当前代次随后正常取得新请求结果。测试直接调用生产共用 runner，不复制UUID比较模型。原5项专测保留。

## 验证与边界

Node入口/接线静态契约检查 errors=[]；此检查不能替代 SwiftUI body 捕获和系统 TranslationSession 的原生运行。未编译、未执行6项测试；真实多 host、iOS 18 translationTask 更新与取消行为仍待 Xcode/设备验证。底层翻译若忽略取消，runner仍等返回；本次不增加硬超时。

| 文件 | 当前 EOF | SHA-256 |
|---|---:|---|
| [TitleTranslation.swift](Aidoku/Features/Settings/TitleTranslation.swift) | 1820 | `2a719ad475fe2af701796178d1f782f05ba0613521d819409671d0acf6c96af4` |
| [TitleTranslationBridgeTests.swift](AidokuTests/TitleTranslationBridgeTests.swift) | 201 | `a2271532fc25035e2c14b237be7e23575221df94321e83b2576169611c198b84` |
