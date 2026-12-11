# 协助5 Settings/App 覆盖差集静态复核

## 审查范围与实际全文覆盖

依据当前工作树逐段复核目标文件至 EOF；此次仅更新审查报告，没有修改生产代码或测试代码，没有提交或推送。

| 生产 Swift 文件完整路径 | 当前全文行数 | 实际覆盖范围 | 文件结论 |
|---|---:|---|---|
| `Aidoku/App/AppDelegate.swift` | 950 | 1–950，已读至 EOF | 已覆盖启动/设置迁移、通知、异步任务、Core Data 背景操作、深链/导入、源 ID 迁移、loading alert 与系统通知回调。此前源目录迁移的保存及失败删除问题已在当前工作树修复；仍有迁移/UI 并发、保存失败后的刷新通知、observer 清理等风险需验证。 |
| `Aidoku/App/Common/Settings/SettingView.swift` | 1575 | 1–1575，已读至 EOF | 已覆盖初始化与设置观察者、各类 setting 视图、debounce 通知、登录/登出、Web 登录、OAuth/PKCE、页面/列表/Picker/Preview。缺少 token URL 的 PKCE 已被当前工作树拦截；异步取消、登录通知一致性和观察者契约仍需验证。 |

目标文件合计 **2 个、2525 行**。

为核对调用契约另作定点只读检查（不计入目标文件全文覆盖数）：

- `Aidoku/Core/Database/CoreDataManager.swift:109–115`：viewContext 自动合并设置不等于后台 context 自动保存。
- `Aidoku/Extensions/Foundation/FileManager.swift:93–107`：当前 `moveFiles` 使用 throwing 目录创建、枚举和逐文件移动。
- `Aidoku/Core/Downloads/DownloadManager.swift:255–297`：确认章节删除存在部分失败返回路径。
- `Aidoku/Extensions/Foundation/Dictionary.swift:1–24`：确认 OAuth token 请求的表单编码 helper。
- `Aidoku/App/Common/Settings/LoginShimViewController.swift:11–14`：定点查看认证 presentation anchor；此文件不计入本轮两个目标文件。

## 当前工作树修改核对

目标文件目前均有非本次审查产生的既有差异：

- `AppDelegate.swift`：42 行新增、13 行删除。
- `SettingView.swift`：85 行新增、65 行删除。
- 合计：127 行新增、78 行删除。

本次只更新了审查报告，未将目标文件差异归因于本次工作。

## 当前工作树已有修复/改善（非本次审查所作）

### 源目录迁移保存与失败保护已改善

- `AppDelegate.swift:349–355`：旧 sources 目录仍存在时，在版本相等 guard 之前独立启动源迁移，因此可在应用版本已经更新后重试遗留目录迁移。
- `AppDelegate.swift:466–492`：后台获取改为 throwing fetch；变更后显式 `context.save()`，失败 rollback、记录日志并中止迁移。
- `AppDelegate.swift:494–502`：移动和删除旧目录均为 throwing 操作；异常会记录并停止，不再在移动失败后无条件删除旧目录。
- `FileManager.swift:93–107`：`moveFiles` 现在会抛出创建目录、读取源目录或移动文件的错误。
- 因此，旧报告所列“后台迁移未保存”和“移动失败仍删除旧目录”均不再是当前工作树的未修复问题。若移动中途出错，目录保留供后续重试；冲突/部分完成场景仍宜在设备上验证。

### PKCE 缺少 token URL 已被拦截

- `SettingView.swift:18–27、1102–1112`：`OAuthLoginFlow.resolve` 在 PKCE 开启但 token URL 缺失或为空时返回 `.invalidPKCE`，显示登录失败提示，不再按普通 callback 处理。
- 同一既有改动还增加 OAuth 重复提交保护、loading 状态、回调/token 错误处理及成功响应校验（约 `1102–1247`）。本次未编译验证这些改动。

### 待删除章节记录只在删除成功后清理

- `AppDelegate.swift:508–523`：只有 `DownloadManager.delete` 返回成功才移除 `Data.chaptersToBeDeleted`；失败记录保留供后续重试。部分成功时可能再次处理已成功删除的项，需结合删除实现验证；该逻辑为既有改动。

## 当前仍存在的静态问题与风险

### AppDelegate.swift

1. **源 ID 迁移保存失败仍发布刷新通知。** `AppDelegate.swift:818–849` 中，`context.save()` 失败时 catch 只记录日志；随后无论保存是否成功，仍发布 `.updateLibrary`、`.updateHistory` 并隐藏 loading。失败后 UI 可能收到迁移已完成的刷新信号。建议失败时让后台 block 返回状态，并按失败路径停止/提示；设备故障注入验证尚未做。
2. **两个迁移可能同时控制单个 loading alert。** 旧 sources 目录存在时会启动源迁移；应用版本变化且符合历史迁移条件时也可能启动历史迁移（`349–370`）。二者分别显示/更新/关闭 loading UI（`441–505`），可能覆盖进度或提前关闭。需要结合升级路径及运行时验证。
3. **detached 任务和 UIKit/主线程隔离边界未验证。** `performMigration()` 使用 `Task.detached` 启动迁移（`349–367`），迁移函数直接调用 loading UI 与进度状态（`441–505`）。当前未进行 Swift/Xcode 编译，不能据此断言一定越线程或编译失败；需核对实际 actor 隔离并做原生验证。
4. **block observer 未保存 token 或移除。** `presentAlert` 在 `AppDelegate.swift:887–892` 注册 `UITextField.textDidChangeNotification` block observer，但未持有返回 token，也未注销。文本框和 actions 被闭包捕获；反复展示单文本框 alert 时存在 observer/捕获对象延长生命周期风险，需原生内存验证。
5. **待删除数据解码失败会静默保留。** `AppDelegate.swift:508–515` 在数据缺失或解码失败时直接返回，没有清理或记录错误；损坏记录可能持续留存而不处理。
6. **终止回调中的 observer 注销是非等待任务。** `applicationWillTerminate`（`327–332`）启动 Task 后立即返回。注销是否能在进程结束前完成取决于终止时序；此项为较低优先级候选风险。
7. **相邻文件的认证 presentation anchor 候选问题。** 定点读取 `LoginShimViewController.swift:11–14` 看到 provider 返回新建的空 `ASPresentationAnchor()`，并非当前场景窗口；可能影响 `ASWebAuthenticationSession` 展示。该文件不属于本轮两份全文覆盖。

### SettingView.swift

1. **debounce Task 在 source handler await 后没有再次检查取消。** `SettingView.swift:281–323` 取消旧 task 后，只在 500ms sleep 后检查取消；取消若发生在 `source.handleNotification` await 期间，返回后仍会执行 refresh、读取状态并发通知。快速连续改值可能有过期副作用，需验证 handler 的取消语义。
2. **PKCE 成功分支未走 callback 分支的 setting notification。** token exchange 成功时写入 token JSON（`1202–1219`）；调用 source handler 和发布 `setting.notification` 只在 `.callback` 分支（`1221–1233`）。若 PKCE 设置依赖该通知更新源状态，可能产生凭据已写入但源未刷新；需确认设置契约。
3. **OAuth 取消、回调失败或 session 启动失败没有明确失败提示。** callback 错误路径只记录日志并结束 loading（`1161–1166`）；`session.start()` 返回 false 时也只清 loading（`1241–1247`）。用户反馈是否不足需设备验证。
4. **Web 登录处理 Task 不持有/取消，且 cookie 先持久化。** `loginCookies` 变化时先写 cookie key/value，再启动 source handler Task（`1039–1069`）。快速变化可能并发调用 handler；失败后 cookie 已写入但登录标记未必更新，需验证 source 登录契约与实际交互。
5. **若干异步任务未见离页取消或代际校验。** Basic login（`973–1002`）、认证后打开页面（`393–400、488–494、1255–1262`）及登出清理 cookie（`906–909`）可能在视图消失或用户重复操作后继续写回状态/设置；其影响依赖 SwiftUI 生命周期和 source API 行为，暂列候选风险，不判定为泄漏或崩溃。
6. **PKCE verifier 在 session 启动前写入持久设置。** `SettingView.swift:1139–1141` 先保存 `.codeVerifier`；若稍后 URL 构造失败、session 启动失败或用户取消，可能遗留旧 verifier。是否影响后续登录取决于 source 是否消费该 key。
7. **UserDefaults 观察器与设置通知可能重复触发。** `.onReceive(userDefaultsObserver.$observedValues)`（`220–227`）在初值后调用 `handleValueChange()`；该函数发布 setting notification，外部处理也可能写回设置。当前未核实 `SettingsStore`/observer 的完整通知契约，不能断言形成循环，建议运行时验证。
8. **文本设置只在失焦时写回。** `textView` 在 `fieldFocused` 从 true 变 false 时保存（`752–756`）；应用/页面若在仍聚焦时被终止或直接离开，最后输入可能未写回，需设备生命周期验证。

## 验证边界

本报告为当前工作树静态复核；未运行 Swift/Xcode 编译、模拟器/真机或自动化测试。因此不能确认现有代码编译状态、actor 隔离、迁移中断恢复与并发 UI 行为、Core Data 保存失败反馈、observer 持有周期、通知顺序或 Web/OAuth 登录取消行为。确定性描述仅针对静态控制流及已定点核对的实现；运行时影响仍需原生验证。
