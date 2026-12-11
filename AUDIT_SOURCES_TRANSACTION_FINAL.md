# Sources事务修复最终边界

本报告补充[Sources总审查](<AUDIT_SOURCES_FINAL.md>)，记录主审已复核的实现和测试边界。未提交、未推送；本环境无Swift/Xcode，未编译或运行原生测试。

## 源包替换

[SourceManager.swift](<Aidoku/Core/Sources/SourceManager.swift>)中的SourcePackageTransaction把旧包移动到同级隐藏backup，再安装、初始化新包并持久化。后续失败时恢复旧包，数据库修改失败rollback，不发布成功。恢复move再次失败时保留旧backup并记录原始及恢复错误；提交后清理backup失败仅记录日志。启动加载跳过隐藏路径。

这覆盖操作失败恢复，不保证进程崩溃、断电时文件系统与CoreData跨系统原子性；启动自动恢复遗留backup未实施。

## 本地导入

[LocalFileDataManager.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalFileDataManager.swift>)保存失败rollback；[LocalFileManager.swift](<Aidoku/Core/Sources/BuiltIn/Local/LocalFileManager.swift>)检查manga/chapter创建结果，失败抛databaseSaveFailed，不把失败视作成功并删除导入文件。chapter保存失败时保留已提交manga和归档，后续scan按归档路径去重补录。该分阶段恢复边界已获接受，不扩成文件系统与两次数据库保存的大事务。

## 测试证据

[SourcesTransactionRegressionTests.swift](<AidokuTests/SourcesTransactionRegressionTests.swift>)共381行、13个@Test声明，包含真实临时目录、内存CoreData store和生产helper/本地upload及scan入口。联合文件与数据库回滚测试现名packageAndDatabaseBothRecoverFromInjectedSaveFailure：save闭包主动抛Failure.injected，验证真实context修改被rollback及旧文件恢复；它没有触发CoreData模型validation错误，不能称作真实validation故障测试。

本地测试设计包括manga保存失败、chapter保存失败保留可恢复状态、重复scan只补录一次、删除与封面修复失败不夹带脏修改。测试源码已复核，原生执行结果尚未取得。

[KavitaMirrorRegressionTests.swift](<AidokuTests/KavitaMirrorRegressionTests.swift>)共81行、2个声明，使用实际runner和受控URLProtocol验证library/search镜像写回；URLSession接管和服务端兼容仍需原生验证。

Cloudflare真实actor生命周期及6个@Test/7参数场景另见[专项报告](<AUDIT_CLOUDFLARE_FINAL.md>)，不与源包事务用例混计。
