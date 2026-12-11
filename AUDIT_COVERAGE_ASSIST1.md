# W33 覆盖与静态审查报告（协助1）

- 范围：`App/Common`（排除 `App/Common/Settings`）全部文件、`App/Navigation`、`App/Root`、`App/SceneDelegate.swift`，以及指定排除项之外的 `Extensions`。
- 覆盖：82 个文件，以下逐文件列出结论。
- 本轮修改：8 个文件。修改均限于上述范围；未提交、未推送。
- 审查性质：逐文件静态阅读、调用方核对和差异复核，不等同于“没有任何缺陷”。当前环境没有 Swift/Xcode，未运行编译、单元测试或真机生命周期验证。

## 本轮修改

1. `BaseObservingCellNode.swift` / `BaseObservingViewController.swift`：Combine NotificationCenter publisher 现在传递 `object` 过滤参数，不再无条件接收同名通知。
2. `BetterBorderedButtonStyle.swift`：使用 `UIColor.getRed` 安全提取 RGBA，避免 `cgColor.components!` 在灰度/非 RGBA 色彩空间下越界。
3. `CustomSearchable.swift`：更新 Coordinator 的父值，并尊重 `hidesNavigationBarDuringPresentation`，不再硬编码为 `true`。
4. `InterfaceOrientationsViewModifier.swift`：方向变更回调依据回调传入的 `newValue` 注册或注销，避免使用捕获的旧属性值。
5. `OnReportScrollVisibilityChange.swift`：更新 UIView 的 action，并弱引用祖先 UIScrollView，避免闭环和过期闭包。
6. `MangaGridCell.swift`：图片加载回调进入主线程后再次校验 cell identity 和 request image ID，避免复用竞态覆盖新 cell。
7. `MangaListCell.swift`：同上；同时在 `MangaInfo` 配置路径清理旧标签、书签和计数 badge 状态。

## 逐文件覆盖

| 文件 | 结论 |
|---|---|
| `Aidoku/App/Common/AsyncDisplayKit/BaseCollectionViewController.swift` | 已审；未修改。限制：仅静态审查，未验证 UIKit 生命周期。 |
| `Aidoku/App/Common/AsyncDisplayKit/BaseObservingCellNode.swift` | 已审；已修改：传递通知 object 过滤参数。限制：未运行 Combine 测试。 |
| `Aidoku/App/Common/AsyncDisplayKit/BaseObservingViewController.swift` | 已审；已修改：传递通知 object 过滤参数。限制：未运行 Combine 测试。 |
| `Aidoku/App/Common/AsyncDisplayKit/BaseTableViewController.swift` | 已审；未修改。限制：仅静态审查。 |
| `Aidoku/App/Common/AsyncDisplayKit/BaseViewController.swift` | 已审；未修改。限制：仅静态审查，未验证 UIKit 生命周期。 |
| `Aidoku/App/Common/Manga/CoverAspectCache.swift` | 已审；未修改。限制：缓存上限、主线程访问和延迟落盘未做压力测试。 |
| `Aidoku/App/Common/Manga/CoverRecovery.swift` | 已审；未修改。限制：网络/源恢复路径未在真机验证。 |
| `Aidoku/App/Common/Manga/MangaCollectionViewController.swift` | 已审；未修改。限制：异步图片路径依赖 cell identity guard，未做滚动压力测试。 |
| `Aidoku/App/Common/Manga/OldMangaCollectionViewController.swift` | 已审；未修改。限制：布局切换、复用和 zoom transition 未在 UIKit 运行时验证。 |
| `Aidoku/App/Common/Manga/SwiftUI/MangaCoverView.swift` | 已审；未修改。限制：SwiftUI 视图更新和异步图片生命周期未运行验证。 |
| `Aidoku/App/Common/Manga/SwiftUI/MangaGridItem.swift` | 已审；未修改。限制：不同尺寸和动态类型下的布局未截图验证。 |
| `Aidoku/App/Common/Manga/SwiftUI/MangaWaterfallGridItem.swift` | 已审；未修改。限制：缓存分布和 late-arriving aspect ratio 未做运行时压力测试。 |
| `Aidoku/App/Common/Manga/UIKit/DoubleBadgeView.swift` | 已审；未修改。限制：动态字体和复用布局未运行验证。 |
| `Aidoku/App/Common/Manga/UIKit/MangaGridCell.swift` | 已审；已修改：主线程图片回调增加 identity 二次校验。限制：未运行 Nuke/Gifu 回调竞态测试。 |
| `Aidoku/App/Common/Manga/UIKit/MangaListCell.swift` | 已审；已修改：主线程图片回调增加 identity 二次校验，并清理 MangaInfo 配置的旧标签、书签和 badge。限制：未运行 collection-view 复用测试。 |
| `Aidoku/App/Common/Manga/UIKit/MangaWaterfallCell.swift` | 已审；未修改。限制：已有 identity guard，但未运行滚动/前后台压力测试。 |
| `Aidoku/App/Common/Manga/UIKit/MangaWaterfallLayout.swift` | 已审；未修改。限制：布局计算和旋转场景未运行验证。 |
| `Aidoku/App/Common/SwiftUI/ButtonStyles/BetterBorderedButtonStyle.swift` | 已审；已修改：安全提取并混合 RGBA。限制：未在所有系统色彩空间运行验证。 |
| `Aidoku/App/Common/SwiftUI/ButtonStyles/DarkOverlayButtonStyle.swift` | 已审；未修改。限制：仅静态审查。 |
| `Aidoku/App/Common/SwiftUI/ButtonStyles/ListButtonStyle.swift` | 已审；未修改。限制：仅静态审查。 |
| `Aidoku/App/Common/SwiftUI/ButtonStyles/SelectHighlightButtonStyle.swift` | 已审；未修改。限制：仅静态审查。 |
| `Aidoku/App/Common/SwiftUI/Images/SourceIconView.swift` | 已审；未修改。限制：资源缺失和 SwiftUI 更新未运行验证。 |
| `Aidoku/App/Common/SwiftUI/Images/SourceImageView.swift` | 已审；未修改。限制：静态缓存/动画行为未在运行时验证。 |
| `Aidoku/App/Common/SwiftUI/LargeButton.swift` | 已审；未修改。限制：仅静态审查。 |
| `Aidoku/App/Common/SwiftUI/ListDivider.swift` | 已审；未修改。限制：仅静态审查。 |
| `Aidoku/App/Common/SwiftUI/Modifiers/ClearStaleListSelection.swift` | 已审；未修改。限制：调用方忽略 old value，未改变现有行为。 |
| `Aidoku/App/Common/SwiftUI/Modifiers/CustomSearchable.swift` | 已审；已修改：刷新 Coordinator parent 并尊重导航栏隐藏参数。限制：未运行搜索控制器生命周期测试。 |
| `Aidoku/App/Common/SwiftUI/Modifiers/InterfaceOrientationsViewModifier.swift` | 已审；已修改：使用 onChange 的 newValue。限制：未在不同 iOS 版本实机旋转验证。 |
| `Aidoku/App/Common/SwiftUI/Modifiers/KeyboardOffsetDetector.swift` | 已审；未修改。限制：键盘/安全区变化未运行验证。 |
| `Aidoku/App/Common/SwiftUI/Modifiers/OnReportScrollVisibilityChange.swift` | 已审；已修改：刷新 action 并弱引用 scroll view。限制：未运行嵌套滚动视图生命周期测试。 |
| `Aidoku/App/Common/SwiftUI/Modifiers/RestoreListSelectionOnAppear.swift` | 已审；未修改。限制：仅静态审查。 |
| `Aidoku/App/Common/SwiftUI/Modifiers/Shimmer.swift` | 已审；未修改。限制：动画性能未在低端设备验证。 |
| `Aidoku/App/Common/SwiftUI/Navbar/CloseButton.swift` | 已审；未修改。限制：仅静态审查。 |
| `Aidoku/App/Common/SwiftUI/Navbar/DoneButton.swift` | 已审；未修改。限制：仅静态审查。 |
| `Aidoku/App/Common/SwiftUI/Navbar/MoreIcon.swift` | 已审；未修改。限制：仅静态审查。 |
| `Aidoku/App/Common/SwiftUI/TextField/ClearFieldButton.swift` | 已审；未修改。限制：仅静态审查。 |
| `Aidoku/App/Common/SwiftUI/TextField/TextFieldWrapper.swift` | 已审；未修改。限制：文本输入生命周期未运行验证。 |
| `Aidoku/App/Common/SwiftUI/UnavailableView.swift` | 已审；未修改。限制：iOS 17 与旧系统渲染未截图验证。 |
| `Aidoku/App/Common/SwiftUI/Wrappers/DocumentPickerView.swift` | 已审；未修改。限制：文档选择器 delegate 生命周期未在设备验证。 |
| `Aidoku/App/Common/SwiftUI/Wrappers/GIFImage.swift` | 已审；未修改。限制：重复 update 与动画重启未运行验证。 |
| `Aidoku/App/Common/SwiftUI/Wrappers/ImagePicker.swift` | 已审；未修改。限制：照片权限/取消/异步回调未在设备验证。 |
| `Aidoku/App/Common/SwiftUI/Wrappers/SafariView.swift` | 已审；未修改。限制：仅静态审查。 |
| `Aidoku/App/Common/UIKit/CategorySelectViewController.swift` | 已审；未修改。限制：后台 Core Data 查询后控制器存活、dismiss 竞态未在设备验证。 |
| `Aidoku/App/Common/UIKit/CircularProgressView.swift` | 已审；未修改。残留：动画队列无显式上限，非动画更新不会移除已有 CA 动画；需结合调用频率决定是否改变行为。 |
| `Aidoku/App/Common/UIKit/EmptyPageStackView.swift` | 已审；未修改。限制：动态字体和布局未运行验证。 |
| `Aidoku/App/Common/UIKit/LockedPageStackView.swift` | 已审；未修改。限制：动态字体和布局未运行验证。 |
| `Aidoku/App/Common/UIKit/MiniModalViewController.swift` | 已审；未修改。残留：手势/约束动画依赖 UIKit 生命周期，未在真机验证。 |
| `Aidoku/App/Common/UIKit/SelectionCheckView.swift` | 已审；未修改。限制：iOS 26 symbol effect 分支未运行验证。 |
| `Aidoku/App/Navigation/NavigationController.swift` | 已审；未修改。限制：导航交互和 dismiss 手势未运行验证。 |
| `Aidoku/App/Navigation/NavigationCoordinator.swift` | 已审；未修改。限制：导航栈生命周期未运行验证。 |
| `Aidoku/App/Navigation/PlatformNavigationStack.swift` | 已审；未修改。限制：平台/系统版本分支未运行验证。 |
| `Aidoku/App/Navigation/SwiftUINavigationViewController.swift` | 已审；未修改。限制：SwiftUI 根视图更新和 controller 生命周期未运行验证。 |
| `Aidoku/App/Root/IncognitoBannerView.swift` | 已审；未修改。限制：安全区/动画未运行验证。 |
| `Aidoku/App/Root/TabBarController.swift` | 已审；未修改。限制：tab 生命周期和进度视图更新未运行验证。 |
| `Aidoku/App/SceneDelegate.swift` | 已审；未修改。限制：场景切换和后台恢复未在设备验证。 |
| `Aidoku/Extensions/BackgroundTasks/BGTaskScheduler.swift` | 已审；未修改。限制：BGTask 系统调度、过期和重启场景未在设备验证。 |
| `Aidoku/Extensions/CoreData/NSPersistentContainer.swift` | 已审；未修改。限制：持久化容器迁移和并发上下文未运行验证。 |
| `Aidoku/Extensions/Foundation/Collection.swift` | 已审；未修改。限制：仅静态审查。 |
| `Aidoku/Extensions/Foundation/Error.swift` | 已审；未修改。限制：仅静态审查。 |
| `Aidoku/Extensions/Foundation/NSLocalizedString.swift` | 已审；未修改。限制：本地化资源缺失未运行验证。 |
| `Aidoku/Extensions/Foundation/Sequence.swift` | 已审；未修改。残留：`concurrentFilter` 返回完成顺序而非输入顺序，当前无调用方；改变语义需另行确认。 |
| `Aidoku/Extensions/Foundation/String+Color.swift` | 已审；未修改。限制：颜色解析边界未运行验证。 |
| `Aidoku/Extensions/Foundation/String+Highlight.swift` | 已审；未修改。限制：文本范围和 Unicode 边界未运行验证。 |
| `Aidoku/Extensions/Foundation/String.swift` | 已审；未修改。限制：`take(first:)` 当前唯一调用固定传 64，未改变公共语义。 |
| `Aidoku/Extensions/LocalAuthentication/LAPolicy.swift` | 已审；未修改。限制：设备认证策略未在真机验证。 |
| `Aidoku/Extensions/SwiftUI/Color.swift` | 已审；未修改。限制：SwiftUI 色彩转换未运行验证。 |
| `Aidoku/Extensions/SwiftUI/EdgeInsets.swift` | 已审；未修改。限制：仅静态审查。 |
| `Aidoku/Extensions/SwiftUI/View.swift` | 已审；未修改。残留：`SwiftUIWrapper.updateUIViewController` 为空实现，是否需要刷新取决于调用方生命周期；未见足够安全的统一修复。 |
| `Aidoku/Extensions/SwiftUIIntrospect/iOSVersion.swift` | 已审；未修改。限制：系统版本分支未运行验证。 |
| `Aidoku/Extensions/UIKit/UIApplication.swift` | 已审；未修改。限制：应用状态/场景连接未在设备验证。 |
| `Aidoku/Extensions/UIKit/UICollectionView+CellRegistration.swift` | 已审；未修改。限制：复用注册行为未运行验证。 |
| `Aidoku/Extensions/UIKit/UIHostingController+SafeArea.swift` | 已审；未修改。限制：安全区和旋转未运行验证。 |
| `Aidoku/Extensions/UIKit/UIKeyModifierFlags.swift` | 已审；未修改。限制：硬件键盘输入未在设备验证。 |
| `Aidoku/Extensions/UIKit/UINavigationController+DismissGestures.swift` | 已审；未修改。限制：交互式 dismiss 生命周期未运行验证。 |
| `Aidoku/Extensions/UIKit/UINavigationItem.swift` | 已审；未修改。残留：标题 label 在 sizeToFit 前读取宽度，调用方为 Reader（不在本轮修改范围）。 |
| `Aidoku/Extensions/UIKit/UIStepper.swift` | 已审；未修改。残留：以静态地址字符串保存 defaultsKey/handler，生命周期中不清理，存在闭包保留风险；需单独设计存储方案。 |
| `Aidoku/Extensions/UIKit/UISwitch.swift` | 已审；未修改。残留：以静态地址字符串保存 defaultsKey/handler，生命周期中不清理，存在闭包保留风险；需单独设计存储方案。 |
| `Aidoku/Extensions/UIKit/UIToolbar.swift` | 已审；未修改。残留：`fitContentViewToToolbar` 重复调用时可能重复激活约束，调用方为 Reader（不在本轮修改范围）。 |
| `Aidoku/Extensions/UIKit/UIView.swift` | 已审；未修改。残留：`forceNoClip()` 动态创建子类，重复调用的类增长/递归风险未在运行时确认。 |
| `Aidoku/Extensions/UIKit/UIViewController.swift` | 已审；未修改。限制：controller 生命周期和转场未运行验证。 |
| `Aidoku/Extensions/WebKit/WKWebView.swift` | 已审；未修改。残留：cookie domain 使用 contains 而非严格域匹配；localStorage key 直接插入 JavaScript，调用方在排除的 Settings 范围，未改。 |
| `Aidoku/Extensions/ZIPFoundation/Archive.swift` | 已审；未修改。限制：归档读写和损坏包恢复未运行验证。 |

## 最终限制与状态

- 未审查/未修改本轮明确排除的 Settings、AppDelegate、Reader、下载、数据库及 Foundation 指定排除文件等范围外内容。
- 工作树包含其他 Bot/先前任务的大量修改和测试新增；本报告只把上述 8 个文件计入本轮修改，不回退其他修改。
- 未执行提交或推送。应由主 Bot 在汇总所有审查结果后统一决定后续提交。
