# 分类与过滤组整批事务 — 主审

2026-12-11。保留其他并行修改，未提交、未推送。环境无Swift/Xcode，专测只有源码，未编译运行。

生产文件：[数据库分类入口](<Aidoku/Core/Database/CoreDataManager+Category.swift>)、[分类页面](<Aidoku/Features/Settings/Categories/CategoriesView.swift>)、[过滤组页面](<Aidoku/Features/Settings/Categories/FilterGroupsView.swift>)、[过滤组编辑页](<Aidoku/Features/Settings/Categories/FilterGroupCreateView.swift>)。

已确认并修复：

- 旧moveCategory把sort作为数组下标，并在普通分类和过滤组的联合数组中移动。现在用objectID查找同类对象的位置；活动页面改用整批事务，不再逐项调用旧移动入口。
- 两个页面传入完整可见标题快照及IndexSet。事务按group筛选真实对象，拒绝重复/过期快照及越界来源、目标。标题用于同一类型内解析唯一对象，移动和删除实际操作这些对象，不依赖sort连续。多选目标只减去位于目标前的移出项数，保留选择顺序。
- 一次移动或删除只保存一次；保存成功才更新页面、清理已删除名称的锁设置并发updateCategories。失败返回nil，不发布成功通知。新后台context的rollback不会回滚viewContext中的其他编辑，也不会顺带保存它们。
- 过滤组列表原本会隐藏无法解码的组；移动保留这些隐藏对象的槽位，删除只删实际可见且选中的对象。两类同名对象保持隔离。超出Int16可表达排序容量时拒绝事务。
- 分类创建及过滤组创建/编辑改为后台非throwing闭包内部do/catch，与项目async performBackgroundTask包装器一致；失败rollback并返回false。过滤组编辑查询明确group=true，避免选中同名普通分类。

[CategoryTransactionRegressionTests.swift](<AidokuTests/CategoryTransactionRegressionTests.swift>)新增7个@Test：稀疏sort/对象身份/两类隔离，多选跨目标移动，隐藏损坏组保留及删除，非法索引与重复/过期快照，注入fetch/save失败整批rollback，必填title=nil真实save验证失败，以及真实异步生产入口不保存或回滚viewContext无关编辑。最后一项同时检查后台保存后的持久化排序。

静态补证：2026-12-11T14:30:34.288Z执行10项文本契约检查全部为true，独立移动模型穷举1...8项非空选择与所有目标共4,052场景一致。模型和文本检查不执行Swift；7个原生测试仍未运行。

边界：只在独立context调用事务；测试故障注入不能作为生产数据库故障已运行证明。通知后的SwiftUI刷新、CoreData自动合并、CloudKit并发写入及宏/SDK编译仍需原生验证。分类创建/改名其他并发编辑冲突仍依赖现有数据库同步机制；不宣称跨UserDefaults与CoreData原子提交。
