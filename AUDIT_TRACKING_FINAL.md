# Core/Tracking 最终逐路径审查（W117 + W131）

交付对象：a1。审查范围：`/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking` 的全部 **35 个生产 Swift 文件**，不是约34个估数。全部路径在修改前实际分段阅读全文至 EOF；先前大输出被截断的文件另以小段补齐。以下同时记录阅读时 EOF 与本轮最终文本 EOF，修改过的内容已另行复核。最终生产文本共 **5293 行**。

环境为 iOS Fish Pocket 模拟 shell，无 Swift/Xcode/原生编译器。**没有编译，没有运行 Swift Testing，没有实服验证，也没有提交或推送。** Python 的文本断言和独立模型验证不能代替 Swift 编译或运行结果。

## 逐文件覆盖证据

表中路径链接均解析到仓库下的绝对路径；“无新增确定问题”仅指本轮静态阅读未确认新缺陷，不等于运行安全证明。保留了既有未提交修复，特别是 OAuth form Content-Type、MAL 参数编码与 TrackerManager 批次 revision 快照。

| 完整仓库路径（绝对路径链接） | 阅读时 EOF | 最终 EOF | 全文审查结论 |
|---|---:|---:|---|
| [Aidoku/Core/Tracking/Auth/OAuthClient.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Auth/OAuthClient.swift) | 206 | 315 | 全文并复核W131增量；统一四服务refresh singleflight、UUID身份代次、logout取消/清缓存，旧刷新及旧登录交换不能回填；凭据与登录标记actor内原子持久化。 |
| [Aidoku/Core/Tracking/Auth/OAuthResponse.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Auth/OAuthResponse.swift) | 43 | 46 | 全文；私有签发时间戳持久化，增加Sendable以安全跨Task返回。旧记录时间不可恢复。 |
| [Aidoku/Core/Tracking/EnhancedTracker.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/EnhancedTracker.swift) | 19 | 45 | 全文；增加统一删除事务，保存失败 rollback/throw，精确 source/tracker 过滤；默认 fatalError 入口见 R6。 |
| [Aidoku/Core/Tracking/Models/TrackItem.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Models/TrackItem.swift) | 24 | 24 | 全文；标识、标题、偏移值模型，无新增确定问题。 |
| [Aidoku/Core/Tracking/Models/TrackScoreType.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Models/TrackScoreType.swift) | 21 | 21 | 全文；评分类型枚举，无新增确定问题。 |
| [Aidoku/Core/Tracking/Models/TrackSearchItem.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Models/TrackSearchItem.swift) | 26 | 26 | 全文；搜索结果模型，无新增确定问题。 |
| [Aidoku/Core/Tracking/Models/TrackState.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Models/TrackState.swift) | 28 | 28 | 全文；远端状态可选值模型，无新增确定问题。 |
| [Aidoku/Core/Tracking/Models/TrackStatus.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Models/TrackStatus.swift) | 49 | 49 | 全文；状态映射，无新增确定问题。 |
| [Aidoku/Core/Tracking/Models/TrackUpdate.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Models/TrackUpdate.swift) | 24 | 44 | 全文；新增安全向下取整转 Int 与共享 HTTP 成功校验，拒绝 NaN/无穷/越界转换。 |
| [Aidoku/Core/Tracking/Models/TrackerInfo.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Models/TrackerInfo.swift) | 15 | 15 | 全文；能力声明，无新增确定问题。 |
| [Aidoku/Core/Tracking/OAuthTracker.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/OAuthTracker.swift) | 49 | 47 | 全文；logout改async并等待OAuthClient.clearTokens，清actor与defaults、使在途refresh失效。 |
| [Aidoku/Core/Tracking/PageTracker.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/PageTracker.swift) | 34 | 34 | 全文；页进度协议与值模型，无新增确定问题。 |
| [Aidoku/Core/Tracking/Tracker.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Tracker.swift) | 118 | 118 | 全文；协议默认搜索/追踪路径核对；异常传播依赖具体实现，见 R2。 |
| [Aidoku/Core/Tracking/TrackerManager.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/TrackerManager.swift) | 770 | 1095 | 全文及主审增量复核；原token贯穿注册/bind/history/页队列，同步提交gate防旧代次落库，Bool结果和设置页错误提示已接线；详见增强专项。 |
| [Aidoku/Core/Tracking/Trackers/anilist/AniListApi.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/anilist/AniListApi.swift) | 127 | 137 | 全文及增量复核；先HTTP校验再解码，基础读取/GraphQL失败throws；移除账号评分格式缓存；请求响应校验身份代次。 |
| [Aidoku/Core/Tracking/Trackers/anilist/AniListQueries.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/anilist/AniListQueries.swift) | 236 | 236 | 全文；查询/变量/响应结构核对，无新增确定问题。 |
| [Aidoku/Core/Tracking/Trackers/anilist/AniListTracker.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/anilist/AniListTracker.swift) | 265 | 279 | 全文及增量复核；调用方try await贯通，依赖读取的写请求带原身份；登录由OAuth actor安装；保留主审R4 apiScore范围校验与测试。 |
| [Aidoku/Core/Tracking/Trackers/bangumi/BangumiApi.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/bangumi/BangumiApi.swift) | 225 | 216 | 全文及增量复核；使用统一刷新；getSubjectState严格throws，只有成功/me后的collection404表示缺失，解码/网络/其他HTTP失败传播。 |
| [Aidoku/Core/Tracking/Trackers/bangumi/BangumiModels.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/bangumi/BangumiModels.swift) | 138 | 138 | 全文；响应/状态模型及映射，无新增确定问题。 |
| [Aidoku/Core/Tracking/Trackers/bangumi/BangumiTracker.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/bangumi/BangumiTracker.swift) | 230 | 232 | 全文及增量复核；仅state==nil创建，未知type已有collection不覆盖；旧身份注册写入拒绝，失败Bool转换throws。 |
| [Aidoku/Core/Tracking/Trackers/kavita/KavitaApi.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/kavita/KavitaApi.swift) | 132 | 155 | 全文；latestChapter 请求错误不吞；页 POST 允许空成功响应并传播网络/HTTP错误；页索引溢出防护；服务兼容边界见 R5。 |
| [Aidoku/Core/Tracking/Trackers/kavita/KavitaTracker.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/kavita/KavitaTracker.swift) | 139 | 124 | 全文；注册读失败阻止写入，比较真实远端章数；删除 async throws/统一事务。 |
| [Aidoku/Core/Tracking/Trackers/komga/KomgaApi.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/komga/KomgaApi.swift) | 160 | 162 | 全文；安全章卷数、JSON 编码错误传播，两条远端写路径校验 HTTP，避免失败被当成功清出页重试队列。 |
| [Aidoku/Core/Tracking/Trackers/komga/KomgaTracker.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/komga/KomgaTracker.swift) | 139 | 124 | 全文；注册按章/卷模式比较相应远端字段，安全转换，读错阻止写入；删除事务错误传播。 |
| [Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaApi.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaApi.swift) | 178 | 172 | 全文及增量复核；统一OAuth刷新/身份校验，保留失败凭据与HTTP写入检查。 |
| [Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaModels.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaModels.swift) | 177 | 177 | 全文；修复 finishDate 分支误编码 startDate，完成日期独立清除。 |
| [Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaTracker.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaTracker.swift) | 132 | 134 | 全文及增量复核；保留仅404创建；认证回调不再跨await重复写defaults。 |
| [Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListApi.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListApi.swift) | 127 | 121 | 全文及增量复核；统一OAuth刷新/身份校验；状态读写throws、HTTP失败传播，成功响应不重复发送。 |
| [Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListModels.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListModels.swift) | 98 | 98 | 全文；保留既有字典 percentEncoded 修复与日期清除，无本轮增量。 |
| [Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListTracker.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListTracker.swift) | 165 | 163 | 全文及增量复核；认证回调不再跨await重复写defaults，由OAuthClient原子安装。 |
| [Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriApi.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriApi.swift) | 268 | 247 | 全文及增量复核；注册/更新/读状态throws，移除user_id缓存并重新读whoami，失败不写；统一刷新/代次验证。 |
| [Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriQueries.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriQueries.swift) | 77 | 77 | 全文；GraphQL查询与响应模型，无新增确定问题。 |
| [Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriTracker.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriTracker.swift) | 96 | 98 | 全文及增量复核；协议方法try await传播API错误；可注入API供隔离故障测试。 |
| [Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiApi.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiApi.swift) | 176 | 177 | 全文；总章数安全转换，页 -1/+1 边界不再溢出；helper 的网络/GraphQL实现不在此35路径范围。 |
| [Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiTracker.swift](/home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiTracker.swift) | 136 | 119 | 全文；注册状态读错传播，删除 async throws/统一事务。 |

## 已实施的确定修复

1. **OAuth 时间与刷新**：新持久化记录保存原签发时间；四个刷新服务只在 HTTP2xx、解码成功、非空 access token 后写入新凭据；无 refresh_token 时保留原 refresh token。刷新失败保留原凭据。重试依据服务原有授权错误状态，不再仅因本地 expired 对已成功业务请求重发；重试后检查实际第二个响应。
2. **错误不会伪装成成功**：MAL 状态读取/写入 async throws，调用方跟随；AniList 状态读取和 GraphQL errors 传播；Bangumi 注册检查更新 Bool；MangaBaka 仅404进入创建；Komga写操作检查HTTP。Kavita页更新直接处理空2xx响应，网络、授权及非2xx失败向页队列传播。
3. **增强删除事务**：三个实现维持协议 async throws，经后台 Result 带出真实错误；共享事务对 tracker/source 精确筛选，跳过无关畸形 id；fetch/save失败 rollback 并抛出。已向协助5同步，未修改 SettingsTrackingView。跳过的畸形记录会保留，不宣称全部坏数据已清理。
4. **注册读错与单调更新**：Kavita/Komga/Suwayomi 的 getState 错误不再被 try? 当作初始状态；Kavita 使用实际 lastReadChapter 比较，Komga 按 useChapters 选择章/卷字段，仅较高本地进度触发更新。
5. **数值与日期**：统一 Float.floor 后的精确 Int 转换，对 NaN、无穷和越界返回nil；覆盖章数/卷数更新、完成比较与部分评分读取。Kavita/Suwayomi 页索引算术避免 Int 极值溢出。MangaBaka 完成日期编码和清除独立于开始日期。
6. **提交成功后才通知**：TrackerManager 保存追踪项失败会 rollback、返回false，不继续同步/不发成功通知；偏移保存和删除失败不发 updateTrackers；历史同步保存失败 rollback 并返回空变更，避免发未落库的历史通知。

## 回归与实际验证

新增 [TrackingRegressionTests.swift](/home/dsh/.dsh/bot/workspace/Aidoku/AidokuTests/TrackingRegressionTests.swift)，192行，9个测试函数、参数展开14个case（含主审R4评分边界），**均未原生执行**：

- OAuth 时间戳 roundtrip、旧无私有时间戳响应兼容。
- MangaBaka 开始/完成日期分别编码，完成日期清除不会改开始日期。
- 章数小数、负数、NaN、无穷、Float32表示的 Int 边界及超界不trap。
- HTTP200/201/204有效，400/401/403/404/500抛错。
- MAL/MangaBaka 两服务：本地token已过期但成功写只发一次；刷新HTTP503即使body有access token也拒绝安装；刷新200但JSON坏时仍保留旧凭据；401刷新成功后重试使用新Authorization并保留未轮换refresh token。
- In-memory Core Data：tracker/source精确删除、无关坏id不阻塞、注入save失败后rollback并抛错。

MAL/MangaBaka 新增默认保持 shared session/原 OAuth 配置的构造参数，只为测试注入独立 ephemeral URLSession 与唯一 OAuth id。测试URLProtocol脚本由NSLock保护，suite serialized；测试不替换全局URLSession协议、不复用生产OAuth持久化key。已读取Xcode工程同步组及AidokuTests目标相关段，新增测试位于 fileSystemSynchronizedGroups 覆盖的测试目录，无需手工添加 PBX 文件引用；这不是构建验证。

实际执行并得到PASS的仅为 Python 检查：

- 35生产路径加测试文件：末尾换行、尾随空白与冲突标记检查。
- 四服务刷新HTTP成功判断、保留refresh token、失败不清token、没有tokenExpired导致的成功重放分支的文本契约。
- 三增强删除 async throws/Result.get、注册读错传播、保存结果通知门控与日期字段的文本契约。
- 独立 Float32 数值边界模型、精确source删除模型。模型不执行Swift生产实现。

模拟环境的 `git diff --check` 未按预期执行，返回大段仓库diff且被截断，没有可用真实退出码；**不将其计作通过**。没有调用缺失的Swift/Xcode工具，没有后台作业需要收集。原生编译、Swift并发诊断、CoreData实体运行行为和所有回归case仍需具备Xcode环境执行。

## W131增量专测与验证

新增 [TrackingIdentityRegressionTests.swift](/home/dsh/.dsh/bot/workspace/Aidoku/AidokuTests/TrackingIdentityRegressionTests.swift)，313行、14个测试函数、参数展开27个case。独立ephemeral session、唯一OAuth持久化id、独立URLProtocol和NSLock保护脚本；continuation门闩控制响应释放，不使用sleep。覆盖并发/延迟401只刷新一次、四服务刷新端点与编码、退出/换号时刷新和业务响应失效、退出后旧登录结果拒绝安装、刷新/登录失败保留凭据、Shikimori协议抛错、Bangumi读错零写入及仅collection404创建、AniList HTTP/GraphQL传播与换号格式/id重新读取。原TrackingRegressionTests只补清理新token/user_id键，主审R4测试原样保留。全部未原生运行。

W131静态检查实际PASS：35生产+2测试换行/空白/冲突与括号计数；四服务统一refresh调用及三阶段身份校验；AniList HTTP校验在解码前；不再持久化Shikimori user_id、不再保留AniList scoreType缓存；R4 helper存在。一次文本断言误把查询字段user_rate[user_id]当作旧缓存键，已纠正为禁止UserDefaults并重新PASS，这不是发现Swift运行失败。调用方核对含Tracker协议、TrackerManager的try await更新/注册、TrackerView错误接收、Settings登录后loadTokens；本任务未改Manager或Settings。未运行异常的模拟git diff --check，未编译、未运行原生测试。

## W131确定缺陷闭环及剩余兼容边界

- **R1 / 已修身份生命周期**：OAuthTracker.logout等待actor清缓存与oauth/token/user_id持久化键，UUID代次立即失效；取消共享refresh Task并拒绝旧结果安装。四服务集中调用同客户端refresh singleflight；同会话延迟401复用已刷token。业务响应、重试与依赖读取的注册写均校验原身份。登录code交换只在原代次仍有效、HTTP2xx、有效JSON及非空access token后原子安装；四回调不再跨await回写旧凭据。Shikimori每次读取whoami，AniList每次读取评分格式，消除账号缓存。旧记录缺原签发时间仍无法恢复。已发到服务端的请求无法撤回，不声称logout回滚远端已接收写入。
- **R2 / 已修授权范围内错误语义**：Shikimori注册/更新/状态读取现在throws，失败不会返回伪成功/空TrackState；whoami读错不会继续POST。Bangumi getSubjectState严格throws，仅成功用户读取后的collection404表示不存在，网络、解码和其他HTTP失败不创建；已有但未知type也不覆盖。AniList基础HTTP先验证再解码，getMedia/getMediaState/getUser/getStoreType错误经所有具体调用方try await传播。Tracker协议本就throws，无需Manager接口修改。展示性搜索/链接可选降级及Bangumi更新Bool边界保留，不能扩大为所有端点均返回原始错误类型。
- **R3 / 主审已修增强生命周期**：register返回Bool；原source token贯穿Core bind、Settings enable、直接/默认page history与页队列。create/save和history保存经过同步generation gate；关闭先失效再串行清队/删除，失败有页面提示。重启时无法证明代次的增强队列丢弃，普通队列保留；源删除/重置/重载也同步代次并处理删除throws。已发远端请求不能撤回；通知在锁外复核后发布，不保证跨线程UI事件全序。无日期历史合并仍保留原策略。详见[增强专项](<AUDIT_TRACKING_ENHANCED_FINAL.md>)。
- **R4 / 数值修复边界**：异常Float转换不trap，但返回nil有时意味着省略字段；不等于异常数据具备业务意义。主审已修AniList apiScore：POINT_10仅接受0...10再乘10，越界抛invalidScore；其边界专测保留。未扩大成完整数值域改造。
- **R5 / 实服兼容待验**：MangaBaka若用成功HTTP envelope表示缺失而不是404，现保守传播错误而不自动创建，需实服确认。Kavita latest-chapter失败现在阻止注册覆盖，旧server若用404表示从未读过，可能表现为注册失败，需按API版本验证。Kavita页POST直接验证HTTP、允许空2xx；保留主服务和镜像网络失败fallback，存在镜像时请求timeout5秒，但401会先刷新当前服务而非先扫全部镜像，刷新后重试的镜像顺序也与原helper不同；尚未实服验证。其余来源helper不属于本35路径审查，不扩大成功声明。
- **R6 / 默认fatalError与原生验证**：EnhancedTracker按标题搜索及增强tracker.logout仍有fatalError，依赖现有UI按类型屏蔽；未证明当前可达，不能据声明认定用户路径必崩。所有改动仍需Xcode编译及真实服务失败/退出/关闭竞态演练，本报告不将文本审查表述为运行验证。

## 关联证据及交付状态

[a1主审补证](/home/dsh/.dsh/bot/workspace/Aidoku/AUDIT_TRACKING_MAIN_SUPPLEMENT.md)记录20路径，属于本报告35路径的子集，不应重复累计。本报告35路径均有实际全文证据，覆盖缺口为0；残余问题不为0。

W131只改本任务Tracking生产目录、专用测试及本报告；TrackerManager与Settings由协助5/W132处理，本轮未改；既有其他模块改动未覆盖，不触碰协助5的Settings增强开关实现，不触碰封面文件。不提交、不推送；结论直接交a1。

## 主审最终稳定快照

前述W117/W131的未提交交付记录为历史；主审已完成后续Manager/Settings/SourceManager接线，按用户“查完再提交”统一收尾。下表35个路径与全文表一一对应；SHA仅证明当前字节快照，不能代替编译。

| 文件 | 当前EOF | SHA-256 |
|---|---:|---|
| [OAuthClient.swift](<Aidoku/Core/Tracking/Auth/OAuthClient.swift>) | 315 | `ed495c377c11551d5f4937eb4979f8e477df0f3786b7daec50359f573aa43578` |
| [OAuthResponse.swift](<Aidoku/Core/Tracking/Auth/OAuthResponse.swift>) | 46 | `f81da7e1a02c6ea77f02ff325a25d227bb91428144d5a45802e1550446734645` |
| [EnhancedTracker.swift](<Aidoku/Core/Tracking/EnhancedTracker.swift>) | 45 | `c75ea6979fe4b7877f4eb5b9f857441c4791789b5b6985a085d69daa5fc3892c` |
| [TrackItem.swift](<Aidoku/Core/Tracking/Models/TrackItem.swift>) | 24 | `86fdb51ee29d23981446f5adc644d04aa82573eae8f7f68b1fb177c9a357ebd4` |
| [TrackScoreType.swift](<Aidoku/Core/Tracking/Models/TrackScoreType.swift>) | 21 | `9610f0ea0d613a9c0cea19ea24794deb28d5679d7f3cb071890d525bda1caf83` |
| [TrackSearchItem.swift](<Aidoku/Core/Tracking/Models/TrackSearchItem.swift>) | 26 | `870ae7e61c98052936dc5fbca4697537326943498cdfdcd2d3739f4814815faa` |
| [TrackState.swift](<Aidoku/Core/Tracking/Models/TrackState.swift>) | 28 | `58208fa0d07924c422ba39ad5aa61b47715e08115669738cd3745291af131927` |
| [TrackStatus.swift](<Aidoku/Core/Tracking/Models/TrackStatus.swift>) | 49 | `30561908301173297adf18f7630f18b1828874e2d701eefe9e797d78a5201768` |
| [TrackUpdate.swift](<Aidoku/Core/Tracking/Models/TrackUpdate.swift>) | 44 | `84f3c63c133fbfb5ef0cb262c713ddb0cda7314ce4d10d3826fecc1c0024c438` |
| [TrackerInfo.swift](<Aidoku/Core/Tracking/Models/TrackerInfo.swift>) | 15 | `991b47df89e6270ff0e52fb86147fb604e982cf44e5d13c64c11a5f493ef7031` |
| [OAuthTracker.swift](<Aidoku/Core/Tracking/OAuthTracker.swift>) | 47 | `92b66d45fb0416e9ec50eda15abf03da359591a71c537b69713dd7445b150e69` |
| [PageTracker.swift](<Aidoku/Core/Tracking/PageTracker.swift>) | 34 | `62a3f21411f31a6e2fc6f59c4f7a5b56866ce5320ed2446041b08fa80ca32464` |
| [Tracker.swift](<Aidoku/Core/Tracking/Tracker.swift>) | 118 | `824617f42c05edca94d16c17cfb1dad9a6457b2ddbf03a097c129f78bf27dfb9` |
| [TrackerManager.swift](<Aidoku/Core/Tracking/TrackerManager.swift>) | 1095 | `1ffde2f2c057e00beb7d684fb8db061b71e29b856fbe3d88288631d5f23c24f9` |
| [AniListApi.swift](<Aidoku/Core/Tracking/Trackers/anilist/AniListApi.swift>) | 137 | `c959f5f31838bc1adb664383a0414905a4d44cce211ee6fbdac7b67ecd22907a` |
| [AniListQueries.swift](<Aidoku/Core/Tracking/Trackers/anilist/AniListQueries.swift>) | 236 | `bb909cec9fa0e2855c1f2eff189a0e5cec018057d215adf94d7d659ff812df9e` |
| [AniListTracker.swift](<Aidoku/Core/Tracking/Trackers/anilist/AniListTracker.swift>) | 279 | `fd6dfab76ac0467a64dbf465b3552a6d5d1051657f7dd7a1c697d381b2461c39` |
| [BangumiApi.swift](<Aidoku/Core/Tracking/Trackers/bangumi/BangumiApi.swift>) | 216 | `19f2a7536da430ed498937f262c2d834a57230b2437b53c320a35f035d448780` |
| [BangumiModels.swift](<Aidoku/Core/Tracking/Trackers/bangumi/BangumiModels.swift>) | 138 | `b1fe243458d2039a5c551af3eaab9f60ddd0375507863377ccae48a666b2d82b` |
| [BangumiTracker.swift](<Aidoku/Core/Tracking/Trackers/bangumi/BangumiTracker.swift>) | 232 | `8625a75fa44286265619c66fda736eea733967d926bbf77228f683e826d7c435` |
| [KavitaApi.swift](<Aidoku/Core/Tracking/Trackers/kavita/KavitaApi.swift>) | 155 | `9f035e0ba2a4d633da138b8ddefec7526530381f9cc147cbf792aeeaf44dcd45` |
| [KavitaTracker.swift](<Aidoku/Core/Tracking/Trackers/kavita/KavitaTracker.swift>) | 124 | `1476a9d40a3a3be9c0c6b0d39bf41df6ff90d6b23bf73d1717d56024431353f7` |
| [KomgaApi.swift](<Aidoku/Core/Tracking/Trackers/komga/KomgaApi.swift>) | 162 | `a92ffcfb78e7e054cd4f5ea146a94a6655ba5596657fa6aa1d042ded51f97ad5` |
| [KomgaTracker.swift](<Aidoku/Core/Tracking/Trackers/komga/KomgaTracker.swift>) | 124 | `a2feebf7a8e8809c7acd1011068800a9b97cff417374f9bffbce65058c23c84d` |
| [MangaBakaApi.swift](<Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaApi.swift>) | 172 | `544f576fddac7aed6b26234c129910d832de092e6cd32549c8767fc3b69d3829` |
| [MangaBakaModels.swift](<Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaModels.swift>) | 177 | `c44338dc20ab834929b5cb645ef06770f2d3ae995e8f7d22e5cb50f4e2c5cffd` |
| [MangaBakaTracker.swift](<Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaTracker.swift>) | 134 | `64551ea13ec3604fc1b0e4569e1dc6395bac699a466d0b5488f2ecbc078859cb` |
| [MyAnimeListApi.swift](<Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListApi.swift>) | 121 | `e3c541f50c35e5a2833db2e6bcc598a3c49cfaf88422691b92fb1c33a8060268` |
| [MyAnimeListModels.swift](<Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListModels.swift>) | 98 | `0562a86f9dbb634c1a3462a80f64624e40ce0eecf6af3e373af70ba0a45952e8` |
| [MyAnimeListTracker.swift](<Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListTracker.swift>) | 163 | `ee0015e1cfbeed767e77ba1190a6630103d406ffdc657bfd5d78f662c96d4478` |
| [ShikimoriApi.swift](<Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriApi.swift>) | 247 | `c26a5ac495ba86943b3b6824c384063a1517d9f4fc76b1d2b81a65bc9da9261f` |
| [ShikimoriQueries.swift](<Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriQueries.swift>) | 77 | `de14e20abc608f865a9e408ed424f521392231e562da4c6fe29c6bc205799b42` |
| [ShikimoriTracker.swift](<Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriTracker.swift>) | 98 | `9017445ee564c00a36e7ccf57205d0fc5a6628d4d06dc11667d928c3b8d98f7a` |
| [SuwayomiApi.swift](<Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiApi.swift>) | 177 | `4ae9e823342cde17afdfede1a32ede1f4ab29706e771fc692dfb7e93f34b2ecc` |
| [SuwayomiTracker.swift](<Aidoku/Core/Tracking/Trackers/suwayomi/SuwayomiTracker.swift>) | 119 | `2bbddefcfd5531c78ccafae558b354a709281cee06dc3d269833908172aad58f` |
