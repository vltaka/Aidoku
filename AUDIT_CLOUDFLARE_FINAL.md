# Cloudflare 生命周期最终专项复核（协助4，W137 / W151）

日期：2026-12-11。未提交、未推送。没有 Swift/Xcode，所有 Swift 专测均未编译运行。

W151 最终交付核盘：重新全文读取当前生产文件 470 行及专测 333 行，重跑基线提取、finish/cleanup/resume 顺序、真实入口接线和当前 SHA-256 静态检查，结果 `errors=[]`；下列快照与当前文件一致。既有实现及门闩专测已覆盖本次要求，未新增生产或测试代码。

## 范围与覆盖

完整读取主审已修改的 [CloudflareHandler.swift](Aidoku/Core/Sources/Cloudflare/CloudflareHandler.swift) 413 行基线至 EOF，提取后重新完整读取当前 470 行；新增 [CloudflareRegressionTests.swift](AidokuTests/CloudflareRegressionTests.swift) 333 行并全文复核。修改范围只有这两份 Swift 文件与本报告，没有修改 Updates 或覆盖总表。

依赖全文读取：[PopupWebViewHandler.swift](Aidoku/Core/Sources/Cloudflare/PopupWebViewHandler.swift) 14 行、[WebViewViewController.swift](Aidoku/Core/Sources/Legacy/Wasm/Imports/WebView/WebViewViewController.swift) 34 行。按接口读取 Runner 请求入口、Legacy WasmNet 请求入口及项目测试 target 配置；不将依赖片段计为全文覆盖。测试目录使用 PBXFileSystemSynchronizedRootGroup，新测试无需逐文件添加 project 引用。项目 SWIFT_VERSION 为 5.0；SDK 和依赖并发注解仍需实际编译确认。

## 生产复核结论

主审 UUID 补丁的核心顺序可保留，本轮未发现需要另行重写状态机的确定生命周期问题：

- 每个 delegate Proxy 保存 challengeID；cookie 读取、JS 检测、延时 captcha 和 popup 路径均带所属身份校验。旧回调不应取得新 challenge 的 continuation 或移除其 WebView。
- [finishChallenge](Aidoku/Core/Sources/Cloudflare/CloudflareHandler.swift#L182) 在同一 actor 连续片段内检查 active ID 与 continuation，然后先清空 active/continuation、取消 timeout 和释放 proxy。该段没有 await；重复结束在 cleanup 暂停期间也无法再次取得 continuation。
- finish 等待 cleanup 后才 resume。共享 challenge task 等待 completeChallenge 返回后，才走 [release](Aidoku/Core/Sources/Cloudflare/CloudflareHandler.swift#L311)。因此 UI cleanup 阶段尚未返回时，后继异 host 仍在真实 actor 队列等待。
- continuation 在 load 任务创建前安装。准备 WebView 失败发生在安装 continuation 前：清空 active/proxy、抛 missingParentView，并由共享 task 的 catch 释放锁；该分支不应凭空 resume。
- host 按小写合并，同 host 不重复创建 challenge，异 host 通过同一 permit 队列串行。成功与失败路径均保留按 UUID 清理 host 映射的校验。

上述为源代码复核，不能替代 actor/UI 的原生运行验证。

## 本轮最小提取

[Environment](Aidoku/Core/Sources/Cloudflare/CloudflareHandler.swift#L19) 仅注入平台副作用：prepare、load、cleanup 和等待 timeout。默认 singleton 不传 environment，仍使用原 WKWebView/MainActor 与 12 秒 sleep。join/queued 两个观察事件在真实字典命中、真实锁等待 continuation 入队后同步发出，不改变状态转换。

提取 [loadWebView](Aidoku/Core/Sources/Cloudflare/CloudflareHandler.swift#L202) 与 [removeWebView](Aidoku/Core/Sources/Cloudflare/CloudflareHandler.swift#L208)，保留 MainActor、WebView 身份 guard 及原清理语句。提取 [timeoutFired](Aidoku/Core/Sources/Cloudflare/CloudflareHandler.swift#L177)，原计时任务和测试都调用该生产入口，继续核对 active ID 与 shouldTimeout。awaitChallenge、finishChallenge、canceled 和 disableTimeout 仅从 private 改为模块内部可见，供 @testable 调用。

没有复制一份 UUID 生命周期模型：host map、UUID 分配、acquire/release、finishContinuation 的创建/消费、timeout 条件与共享 Task 始终在实际 CloudflareHandler actor 中。测试 fixture 只负责副作用暂停、事件记录和结果收集。

## 专测清单：6 个宏、7 个用例

| 入口/场景 | 直接验证的断言 |
| --- | --- |
| success cleanup 暂停 | 实际异 host 已排队，同 host 大小写请求加入同一 ID；cleanup 返回前没有新 prepare，也没有调用者完成；旧 success/cancel/timeout 重复调用不重复 cleanup |
| 后继已开始后的旧回调 | 旧 ID 的 finish/cancel/timeout 不清理新 ID、不完成新调用者；新 ID 可以自行成功完成 |
| timeout 与 popup cancel（参数化两例） | timeout 通过注入计时 gate 唤醒生产计时任务；cancel 走 Proxy 转发的同一 canceled 入口；二者均等待 cleanup，给同 host 等待者一致错误，只清理一次，并允许失败 host 后续重试 |
| 导航前 missingParent | 暂停 prepare 让同 host 加入、异 host 入队；未安装 completion 时重复 finish/cancel 不完成请求；prepare=false 后错误传播、后继可运行，没有多余 cleanup |
| 导航后 missingParent | 直接调用 showPopup 缺失 parent 时使用的同一 finish(error) 入口，检查 cleanup gate 之前不释放后继 |
| popup 禁用软 timeout | 无关旧 ID 不能禁用；当前 ID 禁用后 timeoutFired 不结束 challenge，canceled 仍能结束 |
| 单个调用者 Task.cancel | 验证取消某个 awaitChallenge 等待任务不会取消共享 challenge；最终 popup canceled 使共同等待者返回相同终态 |

测试通过真实入队/加入事件和可控 gate 同步，不使用 Task.sleep 或轮询猜调度时序。timeout fixture 等待支持取消，cleanup fixture 故意不因 timeout 任务自我取消而提前结束，以对应生产非 throwing MainActor cleanup；测试 suite 带一分钟 timeLimit，该限制不是产品硬超时。

这些测试没有运行真实 WebKit，也没有实际触发 Proxy.didFinish、cookie store、JS、UIViewController presentation 或网络重试；导航后的 missingParent 测的是共用错误结束入口，没有假称 UIKit 找不到 parent 的完整路径已经自动化。

## 静态验证

Node 检查最终 `errors=[]`：

1. 以开始前 413 行工作树快照为基线，逐一重放列明的提取及可见性变更，结果与当前生产文件字节一致。主审原 UUID/cookie/JS/popup 代码保留。相对 Git HEAD 的 diff 另包含主审先前补丁，不能全部归本轮。
2. 检查 finish 在 await cleanup 前消费 continuation、cleanup 后才 resume，且只有一个 resume 调用点；load 在 completion 安装之后；测试确实调用生产 awaitChallenge/finish/canceled/timeoutFired/disableTimeout。
3. 确认测试 fixture 没有 activeChallengeID、finishContinuation、isChallengeActive 等复制生命周期状态；共 6 个 @Test，参数化为 7 个用例。生产与测试文件无尾随空白。

首轮基线检查脚本因拼接片段时多保留一个空行产生不一致；修正检查器的换行拼接后通过，未为通过检查改变生产代码。这些都是文本检查，不是 Swift 编译、Swift Testing 或并发调度执行。

## 明确保留的边界

- 调用者取消不会主动取消同 host 共享 challenge，也不会即时移除异 host 队列等待者。public handle 在 awaitChallenge 成功后检查调用者取消，避免继续重试；失败可能先返回共享 challenge 的错误。不能声称所有取消者即时退出。
- 12 秒是软 timeout：WebView prepare 期间尚未开始计时；popup 显示前会禁用；MainActor/actor 调度及 cleanup 仍可能等待。它没有给底层 WebKit、JS、UI 或重试 URLSession 提供硬截止时间。
- cleanup 完成的准确含义是本次 MainActor 清理方法已返回：delegate 清空、stopLoading、removeFromSuperview、发起无动画 dismiss 并清引用。没有等待 UIKit dismiss completion 或底层进程确认，不认证所有系统资源已经物理销毁。
- 真正的 WKWebView 旧导航、cookie/JS await 交错、popup 展示/消失、Swift 5 与具体 SDK 编译仍需 Mac/Xcode。没有进行网络请求、UI 自动化或原生测试，不称测试已通过。

## 最终快照

| 文件 | 行数 | SHA-256 |
| --- | ---: | --- |
| [CloudflareHandler.swift](Aidoku/Core/Sources/Cloudflare/CloudflareHandler.swift) | 470 | `3055cd0d731ca3b15cee14997a2857cf8724725feb80eaf4db6d09ad818a1174` |
| [CloudflareRegressionTests.swift](AidokuTests/CloudflareRegressionTests.swift) | 333 | `7d2bf4168b841ae0c8c6a2db775f7666e164253769758932a1e52fa284836344` |
