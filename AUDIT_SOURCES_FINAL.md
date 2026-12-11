# Sources 最终全文审查与事务修复（W116 / W135）

范围：`Aidoku/Core/Sources/**/*.swift`。执行：协助1；交付：a1。只修改 Sources 与新增的 Sources 专属测试；未提交、未推送、未转派；未修改统一覆盖汇总。

## 覆盖与证据口径

实际 glob 为 **38 个 Swift 文件**，逐文件连续分段阅读至基线实际 EOF，基线合计 **10,620 行**。实施最小修复后重新按内容行数核对，W135 事务修复与主审后续 Cloudflare 快照后，当前合计 **10,865 行**。下表逐项列出基线阅读分段、基线 EOF、当前实际 EOF、检查内容及结论；分段范围包括注释、声明和实现，没有以搜索命中、目录枚举或摘要替代全文阅读。修改段另行复读；当前 EOF 与 SHA-256 在报告生成时从实际文件重新计算。

“未新增确定缺陷”仅表示本轮全文静态审查未确认其他问题，不表示已通过编译、服务端兼容性或真机测试。文件已存在的其他审查改动予以保留，不计为本轮修复。

| 文件 | 基线 EOF | 当前实际 EOF | 全文连续阅读分段（基线） | 发现 / 结论 | 当前 SHA-256 |
|---|---:|---:|---|---|---|
| [BuiltIn/CustomSourceConfig.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/CustomSourceConfig.swift>) | 129 | 129 | 1–129 | F01：长度溢出已修；编解码、类型分支、截断处理 | `04bd59d5347e11e8c1e541a4e5e573b5b2c89293ff80cef518c63446c6c26384` |
| [BuiltIn/Kavita/KavitaHelper.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Kavita/KavitaHelper.swift>) | 412 | 413 | 1–105；106–210；211–310；311–412 | F11：镜像挂载路径已修；鉴权、请求重试与筛选解码 | `e98f713905961ef3a4974694de1d97303e7800575fd48a03527f78c8f5a5a9ad` |
| [BuiltIn/Kavita/KavitaModels.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Kavita/KavitaModels.swift>) | 272 | 272 | 1–160；161–272 | 章节/系列/库/筛选模型映射；未新增确定缺陷 | `22a32e155142e95c8aec2ddefb1d1ced21ca4b025dec45e30de0ea08f1823cc3` |
| [BuiltIn/Kavita/KavitaSource.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Kavita/KavitaSource.swift>) | 948 | 949 | 1–190；191–285；286–380；381–475；476–570；571–665；666–760；761–855；856–948 | F11/F12 已修；R04 library/search 镜像记忆已修（W135）；登录 Cookie 既有修复保留 | `fb0f4516b44032486a91ddec8185ed915f7e4f7de8323996efe060ceab29c8fa` |
| [BuiltIn/Komga/KomgaHelper.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Komga/KomgaHelper.swift>) | 400 | 400 | 1–100；101–200；201–300；301–400 | 请求、分页、镜像、筛选条件；未新增确定缺陷 | `cdc46fd374a2fe10841e135c996ae4db1db156d62de3fa14f45e1eafd8e47f84` |
| [BuiltIn/Komga/KomgaModels.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Komga/KomgaModels.swift>) | 380 | 380 | 1–95；96–190；191–380 | F13：共享标签编码键已修；其余条件与模型映射审查 | `08a3c26f640e888b9e4b6dcb0efc3ee96f33cdde31f1b3267dd368a305c45ab1` |
| [BuiltIn/Komga/KomgaSource.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Komga/KomgaSource.swift>) | 912 | 912 | 1–185；186–370；371–465；466–555；556–650；651–740；741–830；831–912 | 列表、详情、分页、筛选、首页与登录；未新增确定缺陷 | `c1a87186ab384f9ee9aab522cf92883a39d4cbe251b21ef8f8e04c228bc6ed47` |
| [BuiltIn/Local/LocalFileDataManager.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Local/LocalFileDataManager.swift>) | 493 | 530 | 1–170；171–340；341–493 | 持久化、档案引用、删除与封面；R02 保存失败 rollback/结果门控已修（W135）；已有引用保护保留 | `2bcb43fd9ab960f87c4c371811eebe405ac9256363b2ff514ce6ad456b854c44` |
| [BuiltIn/Local/LocalFileManager.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Local/LocalFileManager.swift>) | 671 | 675 | 1–110；111–220；221–330；331–440；441–550；551–671 | F03/F04 已修；W135 上传错误可见、scan 补录和归档去重 | `4b9a215b318b59d2c555dbb313e36edbcbb9921415897491f475e8d068aa46e3` |
| [BuiltIn/Local/LocalFileNameParser.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Local/LocalFileNameParser.swift>) | 392 | 392 | 1–80；81–160；161–240；241–320；321–392 | F02：卷/章重复标记 Unicode 索引已修；全体正则与清理审查 | `7140af9325f8057769060f46152614e33d4ed40bd4b3a65d255518243ebc35ca` |
| [BuiltIn/Local/LocalModels.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Local/LocalModels.swift>) | 45 | 46 | 1–45 | 本地文件类型/导入结果模型；W135 增加数据库保存失败错误 | `76acac57e5129fb2a72e16e5a39f4947e1ce103c3547f0889dd2819642d29c87` |
| [BuiltIn/Local/LocalSource.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Local/LocalSource.swift>) | 75 | 75 | 1–75 | 本地 Runner 对接与错误传播；未新增确定缺陷 | `2ca4b8e1af94319164b8c6f88f59d71a1bded0d1f7f05a7cfa25da400b04acca` |
| [BuiltIn/Suwayomi/SuwayomiHelper.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiHelper.swift>) | 410 | 410 | 1–105；106–210；211–310；311–410 | F14：Cookie 恢复密码表单字段已修；token/GraphQL/登录审查 | `061f9cd62c6e8f8c40dd91f1a1781a9d227acf8db3cbca4220668e87fa5e5eb0` |
| [BuiltIn/Suwayomi/SuwayomiModels.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiModels.swift>) | 364 | 364 | 1–100；101–200；201–300；301–364 | F15：ON_HIATUS 映射已修；GraphQL 节点/筛选/跟踪模型审查 | `9d4607af30c9dc2c0182b4009c18b046056cd2ef81da7785ff8b1823df4187f0` |
| [BuiltIn/Suwayomi/SuwayomiSource.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiSource.swift>) | 618 | 618 | 1–105；106–210；211–310；311–410；411–510；511–618 | 列表、详情、页面、筛选、首页、跟踪接口；未新增确定缺陷 | `bcb299b1e22e72097dde3ee9c7a38b92b85c4d5c7320d3e06b91daeb75d15bf2` |
| [Cloudflare/CloudflareHandler.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Cloudflare/CloudflareHandler.swift>) | 407 | 470 | 1–105；106–205；206–305；306–407；主审当前1–470全文追加 | 挑战队列、cleanup锁与UUID旧回调拒绝已复核；真实actor门闩专测见Cloudflare专项 | `3055cd0d731ca3b15cee14997a2857cf8724725feb80eaf4db6d09ad818a1174` |
| [Cloudflare/PopupWebViewHandler.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Cloudflare/PopupWebViewHandler.swift>) | 14 | 14 | 1–14 | 弹窗 WebView 回调协议；未新增确定缺陷 | `1159673797209cf02a93ea70d4fe1dfb5346b256761284105ab839498d8f7857` |
| [Legacy/KVCObject.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/KVCObject.swift>) | 12 | 12 | 1–12 | KVC 桥接基类；未新增确定缺陷 | `a7f07b3cc9ef2d11964dd36c442a7fa648da04580a1139f1f6be0b5e78004ae0` |
| [Legacy/LegacySource.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/LegacySource.swift>) | 131 | 131 | 1–131 | F07：旧版图片 HTTP 方法已修；Runner 数据转换审查 | `478adcad61d55054808f4ed3b9da50c0ebc905e6d07a85ddeefb27983c391000` |
| [Legacy/SettingItem.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/SettingItem.swift>) | 95 | 95 | 1–95 | 设置模型解码、依赖与选项；未新增确定缺陷 | `2de37401e4f00a4d26ff5c2f942c896aa11c26be08bc2d8bf3fa94cfb3f02b58` |
| [Legacy/Source.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/Source.swift>) | 376 | 376 | 1–200；201–376 | WASM 初始化、旧 API 数据桥接、请求结构；既有调整保留 | `6d2c836260a658d11967643e4e66fc730d312b1cd5cf896b4f154e2fa567d866` |
| [Legacy/SourceActor.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/SourceActor.swift>) | 153 | 153 | 1–153 | 请求顺序、actor 状态和描述符生命周期；既有修复保留 | `dd5c84242fc15e13f7eef491a0d199b6ae90e55259af7b158eedf13686d44984` |
| [Legacy/Wasm/Imports/WasmAidoku.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmAidoku.swift>) | 136 | 149 | 1–136 | F09：漫画标签负数量和读取失败越界已修；对象创建审查 | `26a4fae55c79e787da7f093ba532bab7dac88f03d5e5f84f55a3c63356a8d7c6` |
| [Legacy/Wasm/Imports/WasmDefaults.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmDefaults.swift>) | 45 | 45 | 1–45 | 默认设置访问、注册与读写；未新增确定缺陷 | `17d723313b712f5d82aaf6a8c7b7295651ef3d05eba97d5d0a318cb8b9d44302` |
| [Legacy/Wasm/Imports/WasmHtml.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmHtml.swift>) | 424 | 424 | 1–105；106–210；211–315；316–424 | HTML 解析/节点/属性/选择器桥接；未新增确定缺陷 | `68f617f43a4a380964ce548fb93379721ac7dfe220b7776448bc9bd35308041b` |
| [Legacy/Wasm/Imports/WasmJson.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmJson.swift>) | 35 | 35 | 1–35 | JSON 对象解析与序列化桥接；未新增确定缺陷 | `6cc0a32c296c60f8e4a7018cf600e27f3396e2d4dd5087e1e61f09e3a0b1ed5a` |
| [Legacy/Wasm/Imports/WasmNet.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmNet.swift>) | 382 | 382 | 1–100；101–200；201–300；301–382 | 网络请求、响应、Cookie、限速与 WebView 桥接；未新增确定缺陷 | `e34433ec673cb74a7b6548a274583e68cf79735b37ad86e1376b35140e0bd75f` |
| [Legacy/Wasm/Imports/WasmStd.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmStd.swift>) | 426 | 426 | 1–100；101–200；201–300；301–400；401–426 | F10：浮点到整数非有限/越界已修；标准对象、数组、日期桥接审查 | `fc4e028c8bbec5b39571e396393991f8fed4799e6aa42938f6bc04ab8cc22ef8` |
| [Legacy/Wasm/Imports/WebView/WebViewViewController.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/Wasm/Imports/WebView/WebViewViewController.swift>) | 34 | 34 | 1–34 | WebView 控制器生命周期；未新增确定缺陷 | `836c0ea0b5e5b65ffd0e0f831462a54535ac6338cb9c31260bc427627f6c817f` |
| [Legacy/Wasm/WasmGlobalStore.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/Wasm/WasmGlobalStore.swift>) | 81 | 82 | 1–81 | F08：内存读写负参数已修；描述符存储审查及大地址 ABI 限制记录 | `1a07f07bfc575c6ecc7ba71aa70ae27bcb8d0512b8fc5f0b90a2b446c49e605a` |
| [Legacy/Wasm/WasmImports.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/Wasm/WasmImports.swift>) | 14 | 14 | 1–14 | 导入协议与对象关联；未新增确定缺陷 | `fc4685ab364bca9bf99d93cbf3e67a3ac92795c74a74912c5d0552736957aee7` |
| [SourceInfo.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/SourceInfo.swift>) | 29 | 29 | 1–29 | 源信息协议/基本字段；未新增确定缺陷 | `a943cde6e72eaa8515712ccab0f64e5bd74bdb8c6ba44d3fe5c340cfbbb08e96` |
| [SourceLanguage.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/SourceLanguage.swift>) | 82 | 82 | 1–82 | 语言标识、显示名和兼容映射；既有调整保留 | `12db28312bcfd4aaad5278a1a2e92c967ccca5d655ff52f6ec9d70caeb2ad61c` |
| [SourceList/ExternalSourceInfo.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/SourceList/ExternalSourceInfo.swift>) | 84 | 84 | 1–84 | 外部列表条目解码、转换；未新增确定缺陷 | `2f760b87b458a8802597104aa76c4703ff85b3a4bc456dbd26356d0f33e95b28` |
| [SourceList/SourceList.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/SourceList/SourceList.swift>) | 37 | 37 | 1–37 | 源列表容器解码与兼容结构；未新增确定缺陷 | `5cf66ba15393a9c81c0f186278c85cce3bad5a0e6dd10e0dd69c5ee26a29b6e3` |
| [SourceManager.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/SourceManager.swift>) | 1011 | 1135 | 1–210；211–315；316–420；421–620；621–720；721–820；821–1011 | F05/F06 已修；加载/列表/导入/自定义/删除/通知；R01/R02 事务恢复和提交后发布已修（W135） | `95c64dff0f6285e5897769050bc46658af88af903682610d2c4aab97c7fe7b73` |
| [SourceStore.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/SourceStore.swift>) | 41 | 41 | 1–41 | MainActor 可观察源状态存储；未新增确定缺陷 | `dc54591fd5cec86e6f936c58d6904d9bb640a3db756bb226ea298d8c4f10e6b8` |
| [UserAgentProvider.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/UserAgentProvider.swift>) | 50 | 50 | 1–50 | UA actor、缓存、WebView 获取；未新增确定缺陷 | `701fd6225327cd6ef2746d0b4a74f52d14d737f736cea79ddab246078a9789b3` |

## 本轮实施的确定修复

1. **F01 / P1，自定义源字符串长度溢出。** [CustomSourceConfig.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/CustomSourceConfig.swift:54>) 先验证游标不超过末尾、UInt64 长度不超过剩余字节，再转 Int 并相加。旧实现的 `Int(truncatingIfNeeded:)` 与 `advanced(by:)` 可在超大编码长度上截断或触发整数溢出。新增极大长度、Unicode 往返与所有截短前缀测试。
2. **F02 / P1，Unicode 文件名重复标记裁剪越界。** [LocalFileNameParser.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Local/LocalFileNameParser.swift>) 两处把 NSRange 的 UTF-16 location 当作 Character 偏移；改为 `Range(..., in: filename)` 转换后的 String.Index。新增家庭 emoji、组合重音和中英文混合文件名测试，分别覆盖卷与章。
3. **F03 / P2，本地图片预览及自动封面无法选中图片。** [LocalFileManager.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Local/LocalFileManager.swift:86>) 两处扩展名集合判断错误地输入完整路径；改取 `pathExtension().lowercased()`。真实 ZIP/PNG 回归覆盖文本页位于图片页之前、嵌套目录及大写扩展名的导入预览；自动封面上传流程未运行原生集成测试。
4. **F04 / P2，无效描述文件吞掉后续合法描述。** 同文件描述循环遇无效页码从 `break` 改 `continue`。新增真实 ZIP：普通文本页、无效描述、合法第 1 页描述，验证后者仍加载。
5. **F05 / P2，重置源设置误删同前缀其他源。** [SourceManager.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/SourceManager.swift>) 仅删除精确 sourceKey 或 `sourceKey + "."` 命名空间；新增真实 UserDefaults 回归，保留连字符及无分隔符前缀相似源设置。
6. **F06 / P2，导入失败路径遗留临时目录。** 同文件创建目录后立即 `defer` 清理，去掉仅成功路径的显式删除。下载、解压、初始化及其他早退路径获得统一清理；未做原生失败注入。
7. **F07 / P2，旧版图片请求丢失 HTTP 方法。** [LegacySource.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/LegacySource.swift:101>) 转换保留 method、headers、body，并在 method 缺失时默认 GET；提取同文件转换方法供生产调用和回归测试复用。测试覆盖九种 HttpMethod 与默认值。
8. **F08 / P1，WASM 负内存参数触发 UInt32 转换陷阱。** [WasmGlobalStore.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/Wasm/WasmGlobalStore.swift:50>) 四种读取入口检查 offset、length 非负，写入检查 offset 非负。新增 Int32.min/-1 参数回归及正常内存保持测试。当前 API 仍拒绝 Int32 为负、按无符号位模式代表大于等于 2 GiB 地址的值；本轮未扩展大内存 ABI。
9. **F09 / P1，WASM 漫画标签数组越界。** [WasmAidoku.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmAidoku.swift:35>) 拒绝负 tagCount；非空数组必须成功读取指针和长度且数量一致，失败返回 -1；空数组不解引用指针。新增负数量、越界指针、空数组无效指针、正常单标签测试。
10. **F10 / P1，WASM 非有限或超界浮点数转整数崩溃。** [WasmStd.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Legacy/Wasm/Imports/WasmStd.swift>) 使用向零舍入后的 `Int64(exactly:)`，失败返回 -1，保留普通小数截断语义。测试涵盖 NaN、正负无穷、Float 最大值、Int64 上界舍入、小数及 Int64.min。
11. **F11 / P2，Kavita 子路径部署下镜像和筛选接口丢失挂载路径。** [KavitaHelper.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Kavita/KavitaHelper.swift:48>) 镜像 URL 统一尾斜线；[KavitaSource.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Kavita/KavitaSource.swift:326>) 筛选路径改为不以 `/` 开头的相对路径。测试验证实际镜像 helper 返回后相对 URL 仍包含 `/books/`；筛选接口真实 HTTP 请求未执行。
12. **F12 / P1，Kavita 异常负页数触发 Range 陷阱。** 同文件在构造 `0..<chapter.pages` 前检查 pages 非负，不合法时抛 SourceError。服务端异常响应入口未运行原生网络回归。
13. **F13 / P2，Komga 共享标签被错误编码为 genre。** [KomgaModels.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Komga/KomgaModels.swift:148>) 修正两条 sharingLabel 编码分支的 CodingKey。新增 JSON 编码测试覆盖空/非空标签与包含/排除，要求没有 genre 字段。
14. **F14 / P2，Suwayomi Cookie 恢复的密码字段与登录入口不一致。** [SuwayomiHelper.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiHelper.swift:96>) refreshCookie 表单字段由 `pass` 改为 `password`，对齐同文件 checkSimpleLogin 契约。服务端版本兼容性及实际重登未执行集成验证。
15. **F15 / P2，Suwayomi 标准暂停连载状态丢失。** [SuwayomiModels.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Suwayomi/SuwayomiModels.swift:237>) 增加 `ON_HIATUS`，保留兼容 `HIATUS`。新增实际 JSON 解码并映射到 Manga 的回归。

## W135 事务专项闭环与明确边界

- **R01 / P1，已实施旧包备份与失败恢复。** [SourceManager.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/SourceManager.swift:550>) 使用生产共用的 SourcePackageTransaction：旧包先移动到同级隐藏备份，新 payload 移动、初始化与数据库保存全部成功后才更新内存和通知。首次备份 move 失败不动旧包；后续任一失败移除未提交的新包并恢复备份。数据库 mutation/save 任一抛错均 rollback。恢复 move 再次失败时保留唯一旧包备份，日志同时记录备份位置、原始错误与恢复错误，不发布成功；数据库提交后清理备份失败仅日志，不将已提交安装误报为失败。启动加载跳过隐藏 key/path，导入 key 禁止前导点。该边界处理操作失败，不承诺进程崩溃或断电时的跨文件系统/CoreData 原子性，也没有自动恢复遗留 backup 的启动流程。
- **R02 / P2，已实施提交成功后发布与本地写入 rollback。** SourceManager 的导入、updateCustomSource、clearSources、remove 都在保存成功后才执行后续内存/设置/磁盘删除/通知；fetch 错误也中止。导入明确使用项目已有 nonthrowing performBackgroundTask 包装，内部捕获并返回 Sendable String? 错误，外层重抛，不依赖 SDK throwing 重载。[LocalFileDataManager.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Local/LocalFileDataManager.swift>) 六个写入口共用 SourcePersistence，失败 rollback；删除失败不返回可删除的磁盘路径，missing chapter 清理失败跳过本轮补录，封面修复失败中止计划并清掉脏修改。
- **R02 本地批准边界。** [LocalFileManager.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Local/LocalFileManager.swift:402>) 检查 createManga/createChapter 的 Bool，失败显式抛 databaseSaveFailed；使用 resolvedMangaId 查询，重放按归档相对路径去重。本地文件导入、manga 保存、chapter 保存仍是分阶段操作：chapter 失败保留已提交 manga 和导入文件，后续 scan 补录缺失章节；不将它们扩成跨文件与两次数据库保存的大事务。scan 本身沿用错误日志与后续重试语义。
- **R03 / 主审与协助4生命周期补修已落盘。** [CloudflareHandler.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/Cloudflare/CloudflareHandler.swift>) 的真实actor挑战队列保持锁至cleanup结束，同host合并、旧UUID回调/timeout/popup取消拒绝，continuation在load前安装且只消费一次。主审已全文复核当前470行及333行专测；6个@Test、参数展开7场景使用真实actor入口和副作用门闩，未原生运行。详见[Cloudflare专项](<AUDIT_CLOUDFLARE_FINAL.md>)；软超时不覆盖prepare，单调用者取消不取消共享challenge，真实WebKit/cookie/JavaScript与网络重试仍待设备验证。
- **R04 / P3，library/search 镜像记忆已实施。** [KavitaSource.swift](</home/dsh/.dsh/bot/workspace/Aidoku/Aidoku/Core/Sources/BuiltIn/Kavita/KavitaSource.swift:293>) 删除 library 分支遮蔽变量，使用外层 defer 写回；筛选并发任务将成功 mirror 与结果一起返回，在聚合处写回，包括 nil 清除旧镜像。不扩展其他首页分组请求的镜像策略。
- 服务端版本、Cookie 兼容性、WebKit 用户交互等仍需原生/集成验证；不把未执行验证写成通过。

W135 追加修改段复读：SourceManager 初始化导入、update/clear/remove、key 检查及两个共用 helper；LocalFileDataManager 初始化、存在性/创建/删除/扫描/保存 helper；LocalFileManager 注入、上传、扫描及目录访问替换；KavitaSource library/search；LocalModels 错误枚举。保留 W116 的 38 路径基线连续阅读证据，不将这些追加复核写成一次新的全仓全文审查。

## 测试与实际验证

W116 的 [SourcesAuditRegressionTests.swift](</home/dsh/.dsh/bot/workspace/Aidoku/AidokuTests/SourcesAuditRegressionTests.swift>) 保留 13 个 Swift Testing 方法。W135 新增并完整复读：

- [SourcesTransactionRegressionTests.swift](</home/dsh/.dsh/bot/workspace/Aidoku/AidokuTests/SourcesTransactionRegressionTests.swift>)：13 个方法，含 2 组各 4 参数。使用真实临时目录、旧/新包 marker、真实 CoreData 内存 store 与生产 helper；覆盖首次 backup move、payload move、初始化、保存失败，首次安装失败，成功提交，成功后清理失败，以及恢复 move 失败保唯一 backup。CoreData 对 update/remove/clear/replace 注入保存失败并断言原行恢复；另有文件替换与 CoreData rollback 联合回归。实际 LocalFileManager.uploadFile/scanLocalFiles 入口覆盖 manga 保存失败、chapter 保存失败、scan 重试不重复；实际本地 actor 覆盖删除失败、missing chapter 清理失败和封面脏修改不跨操作夹带。
- [KavitaMirrorRegressionTests.swift](</home/dsh/.dsh/bot/workspace/Aidoku/AidokuTests/KavitaMirrorRegressionTests.swift>)：2 个方法，实际 Kavita runner 走 URLProtocol 受控请求，主地址失败、镜像成功后，再次 library 请求应只访问成功镜像；同时覆盖 6 路筛选请求后的镜像写回。协议只拦截两条 .invalid 测试域，测试串行并清理注册和唯一设置键。

**没有 Swift/Xcode：未编译项目、未执行上述 Swift Testing，也未进行 iOS 真机验证。** 新增测试合计 15 个方法；按两组参数展开为 21 个调用，数量仅表示源码用例设计，绝非已通过数。URLProtocol 对 URLSession 默认配置的实际接管、CoreData 模型装载、Swift 并发/类型检查与 Wasm3 fixture 原生运行都仍待构建环境确认。

本次实际执行的是 Node **20 项静态检查**：38 路径清单、基线行数、backup/rollback/提交后清理顺序、nonthrowing 包装、隐藏包加载保护、发布门控、6 个本地保存入口、两处上传错误传播、scan 去重、封面失败回滚、Kavita 两处 mirror 写回、测试方法数量及真实 helper/入口存在性、40 个生产/新增测试文件无行尾空白。结果为 20/20；当前 38 个生产文件合计 **10,865 行**，EOF/SHA-256 已动态刷新并逐行核对报告。

W116 曾通过的 18 项静态/JavaScript 语义模型属于历史验证；本次不将其冒充新 Swift 回归执行。家庭 emoji/组合重音索引反例、WASM fixture Node 校验等历史结果保留其原解释范围。本环境 git diff --check 返回普通 diff，空白结论使用 Node 逐行检查。

原生仍需执行以上3个测试文件及[Cloudflare专测](<AidokuTests/CloudflareRegressionTests.swift>)，并补服务端异常页数、登录Cookie恢复与真机挑战交错集成验证。

## 现有改动归属

本轮开始前工作树已有其他 Bot 的变更：Kavita 登录 Cookie 域/路径/secure/expiry 筛选、SourceActor 请求编号和过滤描述符生命周期、SourceManager 源变更串行锁及快照/创建保存顺序、LocalFileDataManager 共享档案删除保护、LocalFileManager 封面替换保存顺序，以及 Source/SourceLanguage/LocalModels 等调整。均保留并阅读，未将整个工作树 diff 统计认领为本轮成果。

Sources的W116全文证据已保留；W135已实施R01/R02/R04的批准失败边界并新增源码回归。R03主审/协助4当前生产与专测已复核，详见Cloudflare专项；原生编译、测试和集成结果尚未取得。

主审最终集成另修SourceManager三个删除调用未适配async throws的问题；源移除先使增强代次失效、清页队列后捕获删除错误。重置设置恢复默认enabled并换代，源重载按默认值换代，防重新导入沿用删除态。原20项是W135历史文本检查，新增接线另经主审契约复核，不声称20项覆盖新语义。详见[增强专项](<AUDIT_TRACKING_ENHANCED_FINAL.md>)。
