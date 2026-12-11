# Tracking 主审全文补证（阶段性）

本报告记录 a1 本轮直接阅读全文至EOF的20个正式目标生产文件。是此前Tracking35个证据缺口的子集，不是整个Tracking模块完成声明；与协助2最终报告合并时按路径去重。静态发现已同步协助2/5，主Bot未改本目录生产代码。没有Swift/Xcode，未运行原生测试。

| 仓库相对路径 | 已读末行 |
|---|---:|
| Aidoku/Core/Tracking/Auth/OAuthClient.swift | 206 |
| Aidoku/Core/Tracking/Auth/OAuthResponse.swift | 43 |
| Aidoku/Core/Tracking/EnhancedTracker.swift | 19 |
| Aidoku/Core/Tracking/Models/TrackItem.swift | 24 |
| Aidoku/Core/Tracking/Models/TrackScoreType.swift | 21 |
| Aidoku/Core/Tracking/Models/TrackSearchItem.swift | 26 |
| Aidoku/Core/Tracking/Models/TrackState.swift | 28 |
| Aidoku/Core/Tracking/Models/TrackStatus.swift | 49 |
| Aidoku/Core/Tracking/Models/TrackUpdate.swift | 24 |
| Aidoku/Core/Tracking/Models/TrackerInfo.swift | 15 |
| Aidoku/Core/Tracking/OAuthTracker.swift | 49 |
| Aidoku/Core/Tracking/PageTracker.swift | 34 |
| Aidoku/Core/Tracking/Tracker.swift | 118 |
| Aidoku/Core/Tracking/Trackers/kavita/KavitaTracker.swift | 139 |
| Aidoku/Core/Tracking/Trackers/komga/KomgaTracker.swift | 139 |
| Aidoku/Core/Tracking/Trackers/mangabaka/MangaBakaApi.swift | 178 |
| Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListApi.swift | 127 |
| Aidoku/Core/Tracking/Trackers/myanimelist/MyAnimeListModels.swift | 98 |
| Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriQueries.swift | 77 |
| Aidoku/Core/Tracking/Trackers/shikimori/ShikimoriTracker.swift | 96 |

## 静态发现，等待修复闭环

1. OAuthResponse.createdAt不参与持久化，解码后以当前时间重置，过期判断跨重启不稳定。
2. MyAnimeList/MangaBaka刷新请求失败或解码失败后setTokens(nil)，清掉原有可重试凭据；成功业务响应也可能仅因本地expired为true而重发。MangaBaka包含POST/PATCH调用，须避免对已成功写入的业务请求重复发送。
3. Kavita/Komga.removeTrackItems符合可抛错协议但实现不抛错，吞掉fetch/save失败且没有rollback；Settings无法区分真正删除成功。须与SettingsTrackingView修复一起核对。
4. Komga.register使用Int(floor(highestChapterRead))，输入非有限或超过Int范围可能trap；Kavita.register读取远端状态失败后仍可能覆盖远端进度，需避免将读取失败视作零进度。
5. EnhancedTracker.search(title:)及增强tracker.logout默认fatalError依赖UI入口屏蔽，不据声明单独认定当前路径可达；外部API、OAuth多请求重入与严格并发诊断仍需后续/native验证。

加入已落盘的Extensions8，本阶段正式逐路径全文证据为395+8+20=423/476，差集53（Sources38、Tracking15）。这是阅读证据，不能表述为修复或验证全部完成。
