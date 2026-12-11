# Updates 当前工作树只读审查（协助4，W100）

## 范围、阅读与归属

- 仓库根：`/home/dsh/.dsh/bot/workspace/Aidoku`。递归枚举 `Aidoku/Features/Updates/**/*.swift`，当前只有下表两个生产 Swift 文件，均在本轮重新逐个读至 EOF，共 **2 文件、316 行**；没有用旧报告或哈希检查代替本轮全文阅读。
- 不修改生产或测试代码；本轮仅创建本报告，不提交、不推送。现有工作树改动不归因于本轮。
- 审查覆盖：列表分页入口、重复触发门控、后台取数/转换、取消和页面生命周期、已查看通知、打开漫画副作用、后台 Core Data 删除与保存、分组/空状态、行视图内容和身份。
- 依赖仅用于核对调用链；即使本轮读完某个短依赖，也不计入本报告目标覆盖数量。

## 逐文件全文覆盖

| 仓库相对路径 | 本轮实际阅读 | 结论 |
|---|---|---|
| [Aidoku/Features/Updates/MangaUpdatesView.swift](Aidoku/Features/Updates/MangaUpdatesView.swift) | 1–220、221–253，已到 EOF，253 行 | U1–U5 均定位于此文件；分页与删除未协调、失败结果没有反馈、空态单向置位、通知回调缺少主执行器调度。生命周期与陈旧快照另列待原生验证项。未修改。 |
| [Aidoku/Features/Updates/MangaUpdateItemView.swift](Aidoku/Features/Updates/MangaUpdateItemView.swift) | 1–63，已到 EOF，63 行 | 封面和漫画从首条取得，最多展示 5 个章节及剩余数量；空数组使用可选值，不直接越界。本文件未确认独立新增缺陷；重复更新身份和混合 viewed 状态来自父级数据，见 U2 与待验证项。未修改。 |

阅读后源文件快照：

| 路径 | SHA-256 |
|---|---|
| `Aidoku/Features/Updates/MangaUpdatesView.swift` | `669fb1bd941e68dcb691a972679342cd885c1d444e662a3e2f9e63f93a6d224e` |
| `Aidoku/Features/Updates/MangaUpdateItemView.swift` | `6c176d3a98c1d488810ce9f2ffba234f481a4d82cf50111bf85857e71de96202` |

## 确定残余问题

下列为静态代码路径结论，均未在 iOS 设备复现，优先级为建议；没有将条件性错误路径描述为每次操作都会失败。

### U1 · P2：删除已加载记录后仍沿用旧 offset，后续分页漏项

- [MangaUpdatesView.swift:201](Aidoku/Features/Updates/MangaUpdatesView.swift#L201) 每次成功加载推进 `offset += 25`。
- [删除入口:222](Aidoku/Features/Updates/MangaUpdatesView.swift#L222) 只移除当前分组中的漫画行、异步删除对应更新；没有校正 offset、重载、串行门控或失效代次。
- [CoreDataManager+MangaUpdates.swift:36](Aidoku/Core/Database/CoreDataManager+MangaUpdates.swift#L36) 使用真实 `fetchOffset`，同文件 [79 行](Aidoku/Core/Database/CoreDataManager+MangaUpdates.swift#L79) 删除匹配的更新对象。
- 例：60 条数据先加载原第 1–25 条，删除其中一条并等待保存成功；原第 26 条移动到索引 24，而下次仍从 offset 25 开始，得到原第 27 条，漏掉第 26 条。删除多条可漏多条。这是当前分页会话显示遗漏，不是未加载记录被删除。
- 在途加载也没有因删除失效，旧快照可把已删行重新合并回来；具体交错需可控延迟验证。
- 最小建议：统一加载/删除门控，删除开始增加请求代次并取消旧加载，所有提交分支先核对代次；保存成功后从 offset 0 明确重载，保存失败保留原快照并反馈。代价是删除后可能返回第一页。仅减去可见行数不能覆盖并发变更。

### U2 · P2：加载期间数据库新增更新会使 offset 分页重叠，合并未按稳定身份去重

- [后台查询:138](Aidoku/Features/Updates/MangaUpdatesView.swift#L138) 各页分别读取当前数据库；[数据库排序:38](Aidoku/Core/Database/CoreDataManager+MangaUpdates.swift#L38) 按 date 降序，没有快照或稳定复合游标。
- [合并:181](Aidoku/Features/Updates/MangaUpdatesView.swift#L181) 对每条结果无条件 `append(info)`，没有按 `chapterIdentifier`/id 去重。
- 新更新的正常生产路径可在后台刷新时执行，见 [MangaManager.swift:733](Aidoku/Core/Library/Services/MangaManager.swift#L733) 创建更新、748 后保存。
- 例：第一页读取 1–25，随后数据库前方插入一条较新更新；offset 25 的下一页再次返回原第 25 条，父数组内出现重复更新，章节数量/摘要重复；子视图 [ForEach:46](Aidoku/Features/Updates/MangaUpdateItemView.swift#L46) 还可能收到重复 id。新插入的顶部记录也不会由当前向后翻页补入。
- 确认的是分页重叠和数据重复条件，不声称 SwiftUI 一定崩溃。相同日期排序缺少次级键是额外稳定性风险，未用它代替本例的确定插入序列。
- 建议：采用日期加稳定唯一标识的复合游标或固定快照；合并仍应按完整章节标识去重。单靠去重可以消除重复展示，但不能保证外部删除/新增时完整遍历。

### U3 · P2：UI 先确认删除，Core Data fetch/save 失败完全被吞掉

- [MangaUpdatesView.swift:238](Aidoku/Features/Updates/MangaUpdatesView.swift#L238) 在数据库工作前永久替换 `entries`，必要时显示空态。
- [249 行](Aidoku/Features/Updates/MangaUpdatesView.swift#L249) 使用 `try? context.save()`；没有成功结果、错误提示、rollback 或列表恢复。
- 数据库删除 helper 自身也用 [try? fetch:94](Aidoku/Core/Database/CoreDataManager+MangaUpdates.swift#L94)，查询失败时直接无操作返回。
- 因此在 fetch/save 错误条件下，当前页面已隐藏记录，但持久化记录仍在；重新打开页面可再次出现。失败分支缺失确定，错误是否发生及具体存储故障未测试。
- 建议：让删除操作返回明确成功/失败；成功后提交 UI/分页快照，或保留乐观删除回滚信息；失败时保留/恢复列表、记录并展示错误。

### U4 · P2：删除设置的空态在后续非空加载后不会清除

- [删除:240](Aidoku/Features/Updates/MangaUpdatesView.swift#L240) 在当前已显示行删空时把 `hasNoUpdates` 置为 true，未考虑未加载页或在途结果。
- [成功加载:204](Aidoku/Features/Updates/MangaUpdatesView.swift#L204) 替换为非空 `newEntries` 后没有设回 false，只在 `reachedEnd && newEntries.isEmpty` 时设 true。
- 条件序列：已加载内容全部删除使空态为 true；此前已取得的下一页或后续分页返回非空。`entries` 变为非空，而 `hasNoUpdates` 仍为 true，[overlay:61](Aidoku/Features/Updates/MangaUpdatesView.swift#L61) 继续显示“无更新”。该状态转换从代码可确定；SwiftUI 哨兵具体重现/呈现时间未设备测试。
- 建议：空态由当前 entries 与加载状态统一推导，或在每次提交非空结果时明确复位；未结束的分页/删除不能提前宣告整个查询为空。

### U5 · P2：已查看通知在后台 Core Data 队列发出，接收端直接写 SwiftUI 状态

- [MangaUpdatesView.swift:74](Aidoku/Features/Updates/MangaUpdatesView.swift#L74) 的 NotificationCenter publisher 没有 `receive(on:)`，onReceive 中直接遍历/修改 `@State entries`。
- 实际发送端 [MangaUpdateManager.swift:17](Aidoku/Core/Library/Services/MangaUpdateManager.swift#L17) 在 `performBackgroundTask` closure 内调用 setMangaUpdatesViewed，然后 [23 行](Aidoku/Core/Library/Services/MangaUpdateManager.swift#L23) 直接 post。
- 异步 wrapper [NSPersistentContainer.swift:11](Aidoku/Extensions/CoreData/NSPersistentContainer.swift#L11) 只是 continuation 桥接，不把 closure 内的通知切回主线程。NotificationCenter publisher 沿发送线程同步交付，不能根据订阅创建于 UI 就假定主执行器。
- 确认存在后台发送→直接状态写入的线程路径；未执行 Swift 严格并发诊断或运行时检查，不声称已观察到具体警告/崩溃。
- 建议：在进入状态读写前明确调度主执行器，保留值类型的通知载荷；不要把 NSManagedObject 传到主执行器。

## 各专项核对及现有防护

- **初始加载与重复触发**：45–58 行以底部 loadingView.onAppear 触发；开始时同步设 loadingMore=true，并暂设 reachedEnd=true，把触发节点切换到没有 onAppear 的 loadingView。该门控防止常见重复 appearance 同时启动多页，不把重复触发直接报成必然并发查询。完成非末页后重建触发节点，可继续补足较短视口；实际预加载频率/列表滚动表现需原生验证。
- **后台 Core Data 访问**：138–156 行在 background context 中查更新、查 Manga 并转为普通 UpdateInfo；删除也在 background context 内执行。未看到将被删除的 NSManagedObject 从 View 传入其他 context 的做法。查询有 limit=25；查询/转换不在 body 同步执行。
- **取消与生命周期**：loadingTask 被保存但两个目标文件没有任何 `.cancel()`、`.onDisappear` 或 SwiftUI `.task` 生命周期绑定，实际是未管理的 `Task`；因此当前页面退出不会主动取消分页。这是确定的任务管理缺口，但未证明单次短数据库查询必然形成可见故障或泄漏，未单列崩溃缺陷。199 行只检查非空结果的取消，空结果157–164行会先改状态；若未来补 cancel 而不补所有提交分支校验，会留下陈旧写入。取消后199行直接返回也不复位 loadingMore/reachedEnd；当前没有本地取消调用，不能当成已发生的永久卡死。
- **通知语义与快照**：收到任一该漫画的 viewed 项后，将其已加载的全部更新标为 viewed；这与生产者当前“viewAllUpdates(of:)”语义一致，不能仅因没有逐章节匹配就报错。载荷 `viewed` 目前只会通过默认 true 路径发出，未报为当前可达的反向状态错误。页面不订阅 updateLibrary/数据库变更来失效分页，相关插入漂移见 U2；不会实时刷新到新增顶部记录。
- **打开漫画**：setOpened 在 incognitoMode=false 才启动写入，Core Data helper 内保存并记录失败；没有改写无痕模式语义。NavigationLink destination 的 onAppear 可多次触发 lastOpened 更新/通知，是否应只记一次由产品契约决定，不认定数据破坏。
- **空数组与渲染**：行视图通过 first? 取得漫画和 viewed，不对空数组下标；父级只为非空 updates 构建 NavigationLink。章节 nil 时只跳过该摘要行；count 的其余数量仍按更新数统计，未确认独立数组越界。

## 候选与未验证边界

1. 查询 helper 用 try? 把数据库读取失败转换为 []；页面会按末页/空库处理，没有重试入口。这是确定的错误信息丢失，但本次未注入 fetch 错误；需验证“真实空库”和“加载失败”分开的 UX。
2. 查询先返回原始25条，compactMap会过滤查不到Manga的项；reachedEnd按过滤后的数量判定，可能提前终止。尚未证实正常数据库关系/删除规则允许稳定产生这种孤儿更新状态，不当作正常数据必现问题。
3. 后台加载取得 viewed=false 快照后，若通知先将旧entries设true，加载随后把旧快照追加回来，混合 viewed 状态可能再出现；行样式只看 updates.first。需可控调度验证实际顺序，且 U5 的主执行器问题应先修。
4. 分组把天数差保存为 day Int，而不是绝对日期；页面跨午夜继续分页可能把旧day=0与新day=0合并，并用当前日期解释旧标题。没有午夜/时区变化测试，不声明实机已复现。
5. 每页先按漫画分组并按日期升序追加，组内最终不重新排序，行排序和 viewed 样式都看 first。相同漫画同天跨页/混合 viewed 的期望摘要顺序需要产品确认；未将未写明的顺序偏好作为确定缺陷。
6. UpdateInfo.id 来源于数据库三个字符串直接拼接，没有分隔或编码；理论上不同元组可碰撞，但本轮未证明源ID/章节ID合法约束能形成同一行内的具体冲突，保留身份设计风险。

## 验证及限制

- 已做：两个目标文件重新分段全文读到 EOF；递归清单确认2文件；行数/SHA-256记录；调用方、通知发送队列、Core Data fetchOffset/delete/save 路径核对。
- Node 简化演算验证：60条先删首屏1条后，offset25下一页首项为原27、原26漏项；前方插入1条后下一页重含原25；hasNoUpdates先true再提交非空列表仍true。它们只证明对应状态/索引计算，不是 Swift/UIKit/Core Data 测试。
- 当前 iOS shell 没有 Swift/Xcode 原生工具链；未编译、未执行 XCTest/Swift Testing、iOS Simulator/真机、Thread Sanitizer、Swift 并发运行时诊断、Core Data 故障注入或UI生命周期测试，不能声称原生验证通过。
- 建议后续原生用可控数据库延迟依次验证：首屏删除/多条删除/连续删除；下一页挂起时删除到空；插入新更新后遍历；fetch/save失败回滚与重试；后台已查看通知；退出/返回与取消；午夜分页及相同日期稳定排序。
- 本轮代码修复为0；U1–U5均为当前读取快照的未修问题。依赖阅读不扩大本报告的2文件全文覆盖范围。
