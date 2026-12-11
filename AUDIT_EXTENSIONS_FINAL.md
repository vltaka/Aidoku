# Extensions 最终全文补差集 — a1

2026-12-11，工作树静态审查；未提交或推送。本表是明确目标全文审查，不是依赖片段计数。8个目标均读取到EOF；AidokuRunner长文件分段补读了中段和结尾。早先已做的补丁保留。

| 仓库相对路径 | 全文范围 | 结论 |
|---|---|---|
| Aidoku/Extensions/AidokuRunner/AidokuRunner.swift | 1–426 / EOF | 网络请求修改、Cloudflare返回、cookie合并、旧模型转换、章节标题/日期与Page转换逐段核对；未确认应追加的确定性缺陷。URLSessionUnsecureDelegate在本文件仅声明，不能据声明推断正在绕过证书。 |
| Aidoku/Extensions/Foundation/Array.swift | 1–17 / EOF | chunked非正size已返回空；切片限制到count；未新增改动。 |
| Aidoku/Extensions/Foundation/Date.swift | 1–76 / 原EOF；追加后1–81复核 | Calendar按日计算兼容夏令时；主审最终追加安全unixTimeSeconds，避免导入异常日期转Int陷阱，详见[AUDIT_DATE_CONVERSION_FINAL.md](AUDIT_DATE_CONVERSION_FINAL.md)。格式化器按调用创建，需性能采样才能判断是否值得缓存；未为此引入共享可变formatter。 |
| Aidoku/Extensions/Foundation/Dictionary.swift | 1–33 / EOF | 保留严格form-urlencoded字符集、空格转+、键和值分别编码；compactMapKeys保留覆盖语义。 |
| Aidoku/Extensions/Foundation/FileManager.swift | 1–161 / EOF | 保留失败抛出的moveFiles和同源保护；移动发生中途失败可留下部分已移动项，调用端须保留源并重试。folderSize为同步枚举，须结合调用线程评估；主审后续已将DownloadCache改为actor并统一调用端await，详情下载筛选与按钮使用已加载快照，避免这条已确认的主线程扫描路径。其他同步IO不能据此宣称全应用已异步。 |
| Aidoku/Extensions/Foundation/URL.swift | 1–83 / EOF | aidoku-image限制Documents后代与路径组件，返回URLComponents编码路径；文件符号链接逃逸若未来允许外部写入链接需单独约束，当前不据假设增加改动。 |
| Aidoku/Extensions/Foundation/URLSession.swift | 1–47 / EOF | timeout使用传入interval；object解码未统一检查HTTP状态，现有API有不同错误体策略，未擅自改变全局协议。 |
| Aidoku/Extensions/UIKit/UIImage.swift | 1–92 / EOF | 相册写入在performChanges事务创建asset并添加album，权限分支主actor呈现；失败日志可见。现有async接口仅等待授权，不等待实际写相册完成，现有调用端未依赖完成结果；未更改其契约。 |

初始8文件补差集未新增生产改动；后续主审在Date.swift追加异常日期转换保护及3项数据库回归，见[日期专项](AUDIT_DATE_CONVERSION_FINAL.md)。Swift/Xcode不可用，未编译、未执行Swift测试或能耗测量。全文静态审查不是无缺陷或性能改善证明。
