//
//  SettingsView.swift
//  Aidoku
//
//  Created by Skitty on 9/17/25.
//

import AidokuRunner
import Nuke
import SwiftUI
import WebKit

struct SettingsView: View {
    @State private var categoriesOnly: [String] = []
    @State private var categoriesAndGroups: [String] = []
    @State private var categoriesLoaded = false

    @State private var searchText: String = ""
    @State private var searchResult: SettingSearchResult?

    @EnvironmentObject private var path: NavigationCoordinator

    static let settings = Settings.settings
}

extension SettingsView {
    var body: some View {
        List {
            if searchText.isEmpty {
                ForEach(Self.settings.indices, id: \.self) { offset in
                    let setting = Self.settings[offset]
                    SettingView(setting: setting, onChange: onSettingChange)
                        .settingPageContent(pageContentHandler)
                        .settingCustomContent(customContentHandler)
                }
            } else if let searchResult {
                Group {
                    ForEach(searchResult.sections, id: \.id) { section in
                        Section {
                            ForEach(section.paths.indices, id: \.self) { offset in
                                let setting = section.paths[offset]
                                if setting.paths.count == 1, let setting = setting.setting {
                                    // if it's root level, just show itself
                                    SettingView(setting: setting, onChange: onSettingChange)
                                        .settingPageContent(pageContentHandler)
                                        .settingCustomContent(customContentHandler)
                                } else {
                                    Button {
                                        openSearchPage(for: setting)
                                    } label: {
                                        NavigationLink(destination: EmptyView()) {
                                            VStack(alignment: .leading, spacing: 6) {
                                                Text(setting.title.highlight(text: searchText))

                                                HStack(spacing: 2) {
                                                    ForEach(Array(zip(setting.paths.indices, setting.paths)), id: \.0.self) { index, title in
                                                        Text(title)
                                                            .lineLimit(1)
                                                        if index < setting.paths.count - 1 {
                                                            Image(systemName: "arrow.forward")
                                                        }
                                                    }
                                                }
                                                .font(.footnote)
                                                .foregroundColor(.secondary)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                            }
                                        }
                                    }
                                    .foregroundStyle(.primary)
                                }
                            }
                        } header: {
                            if section.icon != nil || section.header != nil {
                                HStack {
                                    if let icon = section.icon {
                                        Group {
                                            let iconSize: CGFloat = 29
                                            switch icon {
                                                case .system(let name, let color, let inset):
                                                    Image(systemName: name)
                                                        .resizable()
                                                        .renderingMode(.template)
                                                        .foregroundStyle(.white)
                                                        .aspectRatio(contentMode: .fit)
                                                        .padding(CGFloat(inset))
                                                        .frame(width: iconSize, height: iconSize)
                                                        .background(color.toColor())
                                                        .clipShape(RoundedRectangle(cornerRadius: 6.5))
                                                case .url(let string):
                                                    SourceImageView(
                                                        imageUrl: string,
                                                        width: iconSize,
                                                        height: iconSize,
                                                        downsampleWidth: iconSize * 2
                                                    )
                                                    .clipShape(RoundedRectangle(cornerRadius: 6.5))
                                            }
                                        }
                                        .scaleEffect(0.75)
                                    }
                                    if let header = section.header {
                                        Text(header)
                                    }
                                    Spacer()
                                }
                            }

                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if let searchResult, searchResult.sections.isEmpty {
                UnavailableView.search(text: searchText)
            }
        }
        .searchable(text: $searchText)
        .navigationTitle(NSLocalizedString("SETTINGS"))
        .onChange(of: searchText) { _ in
            search()
        }
        .task {
            guard !categoriesLoaded else { return }
            await updateCategories()
        }
        .onReceive(NotificationCenter.default.publisher(for: .updateCategories)) { _ in
            Task {
                await updateCategories()
            }
        }
    }
}

extension SettingsView {
    func updateCategories() async {
        let (categoriesOnly, categoriesAndGroups) = await CoreDataManager.shared.container.performBackgroundTask { context in
            (
                CoreDataManager.shared.getCategoryTitles(context: context),
                CoreDataManager.shared.getCategoryTitles(excludeFilterGroups: false, context: context)
            )
        }

        self.categoriesOnly = categoriesOnly
        self.categoriesAndGroups = categoriesAndGroups
        self.categoriesLoaded = true

        if
            let selected = AppSettings.library.defaultCategory.get(),
            !selected.isEmpty && selected != "none" && !categoriesOnly.contains(selected)
        {
            AppSettings.library.defaultCategory.reset()
        }
    }

    func onSettingChange(_ key: String) {
        switch key {
            case AppSettings.appearance.appearance.key, AppSettings.appearance.useSystemAppearance.key:
                if !AppSettings.appearance.useSystemAppearance.get() {
                    if AppSettings.appearance.appearance.get() == 0 {
                        UIApplication.shared.firstKeyWindow?.overrideUserInterfaceStyle = .light
                    } else {
                        UIApplication.shared.firstKeyWindow?.overrideUserInterfaceStyle = .dark
                    }
                } else {
                    UIApplication.shared.firstKeyWindow?.overrideUserInterfaceStyle = .unspecified
                }

            case "Logs.logServer":
                Task {
                    let url = UserDefaults.standard.string(forKey: "Logs.logServer").flatMap(URL.init)
                    await LogManager.logger.store.setStreamUrl(url)
                }
            case "Logs.export":
                Task {
                    guard let url = await LogManager.export() else {
                        let alert = UIAlertController(title: NSLocalizedString("LOGS"), message: NSLocalizedString("UNKNOWN_ERROR"), preferredStyle: .alert)
                        alert.addAction(UIAlertAction(title: NSLocalizedString("OK"), style: .default))
                        path.present(alert)
                        return
                    }
                    let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    guard let sourceView = path.rootViewController?.view else { return }
                    vc.popoverPresentationController?.sourceView = sourceView
                    path.present(vc)
                }
            case "Logs.display":
                path.push(LogViewController())

            case "Advanced.clearTrackedManga":
                confirmAction(
                    title: NSLocalizedString("CLEAR_TRACKED_MANGA"),
                    message: NSLocalizedString("CLEAR_TRACKED_MANGA_TEXT")
                ) {
                    Task {
                        let succeeded = await CoreDataManager.shared.container.performBackgroundTask { context in
                            let manager = CoreDataManager.shared
                            return Self.commitClearTransaction(
                                clear: { manager.clear(request: TrackObject.fetchRequest(), context: context) },
                                save: { try context.save() },
                                rollback: { context.rollback() }
                            )
                        }
                        guard succeeded else {
                            await presentSettingsOperationFailure()
                            return
                        }
                        NotificationCenter.default.post(name: .updateTrackers, object: nil)
                    }
                }
            case "Advanced.clearNetworkCache":
                var totalCacheSize = URLCache.shared.currentDiskUsage
                if let nukeCache = ImagePipeline.shared.configuration.dataCache as? DataCache {
                    totalCacheSize += nukeCache.totalSize
                }
                let message = NSLocalizedString("CLEAR_NETWORK_CACHE_TEXT")
                    + "\n\n"
                    + String(
                        format: NSLocalizedString("CACHE_SIZE_%@"),
                        ByteCountFormatter.string(fromByteCount: Int64(totalCacheSize), countStyle: .file)
                    )

                confirmAction(
                    title: NSLocalizedString("CLEAR_NETWORK_CACHE"),
                    message: message
                ) {
                    Task {
                        await self.clearNetworkCache()
                    }
                }
            case "Advanced.clearReadHistory":
                confirmAction(
                    title: NSLocalizedString("CLEAR_READ_HISTORY"),
                    message: NSLocalizedString("CLEAR_READ_HISTORY_TEXT")
                ) {
                    Task {
                        let succeeded = await clearReadHistory(excludingLibrary: false)
                        guard succeeded else {
                            await presentSettingsOperationFailure()
                            return
                        }
                        NotificationCenter.default.post(name: .updateHistory, object: nil)
                    }
                }
            case "Advanced.clearExcludingLibrary":
                confirmAction(
                    title: NSLocalizedString("CLEAR_EXCLUDING_LIBRARY"),
                    message: NSLocalizedString("CLEAR_EXCLUDING_LIBRARY_TEXT")
                ) {
                    Task {
                        let succeeded = await clearReadHistory(excludingLibrary: true)
                        guard succeeded else {
                            await presentSettingsOperationFailure()
                            return
                        }
                        NotificationCenter.default.post(name: .updateHistory, object: nil)
                    }
                }
            case "Advanced.migrateHistory":
                confirmAction(
                    title: "Migrate Chapter History",
                    // swiftlint:disable:next line_length
                    message: "This will migrate leftover reading history from old versions that are not currently linked with stored chapters in the local database. This should've happened automatically upon updating, but if it didn't complete, it can be re-executed this way."
                ) {
                    Task {
                        UIApplication.shared.appDelegate?.showLoadingIndicator(style: .progress)
                        await CoreDataManager.shared.migrateChapterHistory { progress in
                            Task { @MainActor in
                                UIApplication.shared.appDelegate?.indicatorProgress = progress
                            }
                        }
                        NotificationCenter.default.post(name: .updateLibrary, object: nil)
                        await UIApplication.shared.appDelegate?.hideLoadingIndicator()
                    }
                }
            case "Advanced.resetSettings":
                confirmAction(
                    title: NSLocalizedString("RESET_SETTINGS"),
                    message: NSLocalizedString("RESET_SETTINGS_TEXT")
                ) {
                    self.resetSettings()
                }
            case "Advanced.reset":
                confirmAction(
                    title: NSLocalizedString("RESET"),
                    message: NSLocalizedString("RESET_TEXT")
                ) {
                    UIApplication.shared.appDelegate?.showLoadingIndicator()
                    Task {
                        let databaseCleared = await clearDatabaseForReset()
                        guard databaseCleared else {
                            await presentSettingsOperationFailure()
                            await UIApplication.shared.appDelegate?.hideLoadingIndicator()
                            return
                        }

                        resetSettings()
                        await clearNetworkCache()
                        await SourceManager.shared.clearSources()
                        await SourceManager.shared.clearSourceLists()
                        NotificationCenter.default.post(name: .updateLibrary, object: nil)
                        NotificationCenter.default.post(name: .updateHistory, object: nil)
                        NotificationCenter.default.post(name: .updateTrackers, object: nil)
                        NotificationCenter.default.post(name: .updateCategories, object: nil)
                        await UIApplication.shared.appDelegate?.hideLoadingIndicator()
                    }
                }
            default:
                break
        }
    }

    @ContentBuilder
    func pageContentHandler(_ key: String) -> (some View)? {
        if key == "Library.categories" {
            CategoriesView(categories: $categoriesOnly)
        } else if key == "Library.filterGroups" {
            FilterGroupsView()
        } else if key == "Reader.tapZones" {
            TapZonesSelectView()
        } else if key == "Reader.upscalingModels" {
            UpscaleModelListView()
        } else if key == "Dictionary.dictionaries" {
            if #available(iOS 18.0, *) {
                DictionaryListView()
            }
        } else if key == "Dictionary.vocabulary" {
            if #available(iOS 18.0, *) {
                DictionaryVocabListView().environmentObject(path)
            }
        } else if key == "Tracking" {
            SettingsTrackingView()
        } else if key == "Translation" {
            TitleTranslationSettingsView()
        } else if key == "About" {
            SettingsAboutView()
        } else if key == "Insights" {
            InsightsView()
        } else if key == "SourceLists" {
            SourceListsView()
        } else if key == "Backups" {
            BackupsView().environmentObject(path)
        } else if key == "Downloads" {
            DownloadsView().environmentObject(path)
        }
    }

    @ContentBuilder
    func customContentHandler(_ setting: Setting) -> some View {
        if setting.key == AppSettings.appearance.layout.key {
            LayoutSettingView()
        } else if setting.key == AppSettings.appearance.listCoverHeight.key {
            CoverSizeSettingView()
        } else if setting.key == AppSettings.library.defaultCategory.key {
            CategorySelectSettingView(setting: setting, categories: $categoriesOnly)
        } else if setting.key == AppSettings.library.lockedCategories.key {
            CategoryMultiSelectSettingView(setting: setting, categories: $categoriesAndGroups, authToOpen: true)
        } else if setting.key == AppSettings.library.excludedUpdateCategories.key {
            CategoryMultiSelectSettingView(setting: setting, categories: $categoriesOnly, authToOpen: false)
        }
    }
}

extension SettingsView {
    func confirmAction(
        title: String,
        message: String,
        continueActionName: String = NSLocalizedString("CONTINUE"),
        destructive: Bool = true,
        proceed: @escaping () -> Void
    ) {
        let alertView = UIAlertController(
            title: title,
            message: message,
            preferredStyle: UIDevice.current.userInterfaceIdiom == .pad ? .alert : .actionSheet
        )

        let action = UIAlertAction(title: continueActionName, style: destructive ? .destructive : .default) { _ in proceed() }
        alertView.addAction(action)

        alertView.addAction(UIAlertAction(title: NSLocalizedString("CANCEL"), style: .cancel))
        path.present(alertView, animated: true)
    }

    func clearNetworkCache() async {
        URLCache.shared.removeAllCachedResponses()
        HTTPCookieStorage.shared.removeCookies(since: Date.distantPast)
        await WKWebsiteDataStore.default().clearRecords()

        // clear disk cache
        if let dataCache = ImagePipeline.shared.configuration.dataCache as? DataCache {
            dataCache.removeAll()
        }
        // clear memory cache
        if let imageCache = ImagePipeline.shared.configuration.imageCache as? Nuke.ImageCache {
            imageCache.removeAll()
        }
    }

    nonisolated static func commitClearTransaction(
        clear: () -> Bool,
        save: () throws -> Void,
        rollback: () -> Void
    ) -> Bool {
        guard clear() else {
            rollback()
            return false
        }
        do {
            try save()
            return true
        } catch {
            rollback()
            LogManager.logger.error("SettingsView.commitClearTransaction: \(error)")
            return false
        }
    }

    func clearReadHistory(excludingLibrary: Bool) async -> Bool {
        await CoreDataManager.shared.container.performBackgroundTask { context in
            let manager = CoreDataManager.shared
            let request = HistoryObject.fetchRequest()
            if excludingLibrary {
                let libraryObjects: [LibraryMangaObject]
                do {
                    libraryObjects = try context.fetch(LibraryMangaObject.fetchRequest())
                } catch {
                    context.rollback()
                    LogManager.logger.error("SettingsView.clearReadHistory library fetch: \(error)")
                    return false
                }
                let pairPredicates = libraryObjects.compactMap { mangaObject -> NSCompoundPredicate? in
                    guard
                        let mangaId = mangaObject.manga?.id,
                        let sourceId = mangaObject.manga?.sourceId
                    else { return nil }
                    return NSCompoundPredicate(andPredicateWithSubpredicates: [
                        NSPredicate(format: "mangaId == %@", mangaId),
                        NSPredicate(format: "sourceId == %@", sourceId)
                    ])
                }
                if pairPredicates.isEmpty {
                    request.predicate = NSPredicate(value: true)
                } else {
                    let includedInLibrary = NSCompoundPredicate(orPredicateWithSubpredicates: pairPredicates)
                    request.predicate = NSCompoundPredicate(notPredicateWithSubpredicate: includedInLibrary)
                }
            }

            return Self.commitClearTransaction(
                clear: { manager.clear(request: request, context: context) },
                save: { try context.save() },
                rollback: { context.rollback() }
            )
        }
    }

    func clearDatabaseForReset() async -> Bool {
        await CoreDataManager.shared.container.performBackgroundTask { context in
            let manager = CoreDataManager.shared
            return Self.commitClearTransaction(
                clear: {
                    manager.clear(request: LibraryMangaObject.fetchRequest(), context: context)
                        && manager.clear(request: MangaObject.fetchRequest(), context: context)
                        && manager.clear(request: HistoryObject.fetchRequest(), context: context)
                        && manager.clear(request: ChapterObject.fetchRequest(), context: context)
                        && manager.clear(request: CategoryObject.fetchRequest(), context: context)
                        && manager.clear(request: TrackObject.fetchRequest(), context: context)
                },
                save: { try context.save() },
                rollback: { context.rollback() }
            )
        }
    }

    @MainActor
    func presentSettingsOperationFailure() {
        let alert = UIAlertController(
            title: NSLocalizedString("SETTINGS"),
            message: NSLocalizedString("UNKNOWN_ERROR"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: NSLocalizedString("OK"), style: .default))
        path.present(alert)
    }

    func resetSettings() {
        if let bundleID = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
        }
    }
}

// MARK: Searching
extension SettingsView {
    func search() {
        guard !searchText.isEmpty else {
            searchResult = nil
            return
        }
        var sections: [SettingSearchResult.Section] = []
        for rootSetting in Self.settings {
            guard case let .group(group) = rootSetting.value else { continue }

            var groupItems: [SettingPath] = []

            for setting in group.items {
                if case let .page(pageSetting) = setting.value {
                    let items = setting.search(for: searchText)
                    if !items.isEmpty {
                        sections.append(.init(icon: pageSetting.icon, header: setting.title, paths: items))
                    }
                } else {
                    if setting.title.contains(searchText) {
                        groupItems.append(.init(
                            key: setting.key,
                            title: setting.title,
                            paths: [setting.title],
                            setting: setting
                        ))
                    }
                }
            }

            if !groupItems.isEmpty {
                sections.append(.init(header: rootSetting.title.isEmpty ? nil : rootSetting.title, paths: groupItems))
            }
        }
        let result = SettingSearchResult(sections: sections)
        searchResult = result
    }

    func openSearchPage(for setting: SettingPath) {
        func findTargetPage(title: String) -> (Setting, PageSetting)? {
            for setting in Self.settings {
                if case let .group(group) = setting.value {
                    for item in group.items {
                        if case let .page(page) = item.value {
                            if item.title == title {
                                return (item, page)
                            }
                        }
                    }
                }
            }
            return nil
        }
        func findTargetSetting(title: String, in settings: [Setting]) -> Setting? {
            for setting in settings {
                if case let .group(group) = setting.value {
                    let result = findTargetSetting(title: title, in: group.items)
                    if let result {
                        return result
                    }
                } else if setting.title == title {
                    return setting
                }
            }
            return nil
        }
        guard
            let targetPageTitle = setting.paths.first,
            let (targetPageSetting, targetPage) = findTargetPage(title: targetPageTitle)
        else {
            return
        }
        let targetSetting = setting.paths[safe: 1].flatMap { targetSettingTitle in
            findTargetSetting(title: targetSettingTitle, in: targetPage.items)
        }

        let content = SettingPageDestination(
            setting: targetPageSetting,
            onChange: onSettingChange,
            value: targetPage,
            scrollTo: targetSetting
        )
        .settingPageContent(pageContentHandler)
        .settingCustomContent(customContentHandler)

        let controller = UIHostingController(rootView: content)
        let hasHeaderView = targetPage.icon != nil && targetPage.info != nil
        controller.title = hasHeaderView ? nil : targetPageSetting.title
        controller.navigationItem.largeTitleDisplayMode = .never
        path.push(controller)
    }
}

private extension Setting {
    func search(for text: String, currentPath: [String] = []) -> [SettingPath] {
        let path = currentPath + [title]

        func checkCurrent() -> [SettingPath] {
            if title.lowercased().contains(text.lowercased()) {
                return [.init(
                    key: key,
                    title: title,
                    paths: path,
                    setting: self
                )]
            }
            return []
        }

        switch value {
            case let .page(page):
                var results: [SettingPath] = checkCurrent()
                for item in page.items {
                    results.append(contentsOf: item.search(for: text, currentPath: path))
                }
                return results
            case let .group(group):
                var results: [SettingPath] = []
                for item in group.items {
                    results.append(contentsOf: item.search(for: text, currentPath: currentPath))
                }
                return results
            case .custom:
                // skip searching custom views
                return []
            default:
                return checkCurrent()
        }
    }
}

private struct LayoutSettingView: View {
    @State private var selection: AppearanceSettings.Layout
    @State private var showCustomSettings: Bool

    init() {
        let layout = AppSettings.appearance.layout.get()
        self._selection = State(initialValue: layout)
        self._showCustomSettings = State(initialValue: layout == .custom || layout == .waterfall)
    }

    var body: some View {
        Group {
            HStack(spacing: 48) {
                ForEach(AppearanceSettings.Layout.allCases, id: \.self) { layout in
                    let selected = layout == selection
                    Button {
                        selection = layout
                        withAnimation {
                            showCustomSettings = layout == .custom || layout == .waterfall
                        }
                    } label: {
                        VStack(spacing: 10) {
                            Image(layout.imageName)
                                .resizable()
                                .renderingMode(.template)
                                .foregroundStyle(Color(uiColor: selected ? .tintColor : .systemGray))
                                .aspectRatio(contentMode: .fit)
                                .frame(height: 82)

                            Text(layout.title)
                                .foregroundStyle(Color(uiColor: .label))

                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .imageScale(.large)
                                .foregroundStyle(Color(uiColor: selected ? .tintColor : .secondarySystemFill))
                                .transaction { t in
                                    t.animation = nil // disable fade when switching on/off custom
                                }
                        }
                    }
                    .buttonStyle(NoButtonStyle())
                    .transaction { t in
                        t.animation = nil
                    }
                }
            }
            .frame(maxWidth: .infinity)

            if showCustomSettings {
                SettingView(setting: .init(
                    key: AppSettings.appearance.customPortraitRows.key,
                    title: NSLocalizedString("PORTRAIT_ROWS"),
                    value: .stepper(.init(minimumValue: 1, maximumValue: 15))
                ))
                SettingView(setting: .init(
                    key: AppSettings.appearance.customLandscapeRows.key,
                    title: NSLocalizedString("LANDSCAPE_ROWS"),
                    value: .stepper(.init(minimumValue: 1, maximumValue: 15))
                ))
            }
        }
        .onChange(of: selection) { newValue in
            AppSettings.appearance.layout.set(newValue)
            // notify already-open pages so they swap layouts immediately
            // (SettingsKey.set only writes the value; the cover size
            // sliders post the same notification for their keys)
            NotificationCenter.default.post(name: .init(AppSettings.appearance.layout.key), object: nil)
        }
    }

    private struct NoButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
        }
    }
}

private struct CoverSizeSettingView: View {
    @State private var listCoverHeight: Double
    @State private var scrollerCoverHeight: Double
    @State private var listCoverFit: Bool
    @State private var verticalTitleSize: Double
    @State private var gridTitleSize: Double
    @State private var scrollerTitleSize: Double

    init() {
        self._listCoverHeight = State(initialValue: AppSettings.appearance.listCoverHeight.get())
        self._scrollerCoverHeight = State(initialValue: AppSettings.appearance.scrollerCoverHeight.get())
        self._listCoverFit = State(initialValue: AppSettings.appearance.listCoverFit.get())
        self._verticalTitleSize = State(initialValue: AppSettings.appearance.verticalTitleSize.get())
        self._gridTitleSize = State(initialValue: AppSettings.appearance.gridTitleSize.get())
        self._scrollerTitleSize = State(initialValue: AppSettings.appearance.scrollerTitleSize.get())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("排行榜封面")
                    Spacer()
                    Text("\(Int(listCoverHeight))")
                        .foregroundStyle(.secondary)
                }
                Slider(value: $listCoverHeight, in: 80...500, step: 5)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("横滑封面")
                    Spacer()
                    Text("\(Int(scrollerCoverHeight))")
                        .foregroundStyle(.secondary)
                }
                Slider(value: $scrollerCoverHeight, in: 120...500, step: 5)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("排行榜标题文字")
                    Spacer()
                    Text("\(Int(verticalTitleSize))")
                        .foregroundStyle(.secondary)
                }
                Slider(value: $verticalTitleSize, in: 1...30, step: 1)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("网格标题文字")
                    Spacer()
                    Text("\(Int(gridTitleSize))")
                        .foregroundStyle(.secondary)
                }
                Slider(value: $gridTitleSize, in: 1...30, step: 1)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("横滑标题文字")
                    Spacer()
                    Text("\(Int(scrollerTitleSize))")
                        .foregroundStyle(.secondary)
                }
                Slider(value: $scrollerTitleSize, in: 1...30, step: 1)
            }

            Toggle(isOn: $listCoverFit) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("排行榜封面完整显示")
                    Text("不剪裁封面，比例不同时留白")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: listCoverHeight) { newValue in
            AppSettings.appearance.listCoverHeight.set(newValue)
            NotificationCenter.default.post(name: .init(AppSettings.appearance.listCoverHeight.key), object: newValue)
        }
        .onChange(of: scrollerCoverHeight) { newValue in
            AppSettings.appearance.scrollerCoverHeight.set(newValue)
            NotificationCenter.default.post(name: .init(AppSettings.appearance.scrollerCoverHeight.key), object: newValue)
        }
        .onChange(of: listCoverFit) { newValue in
            AppSettings.appearance.listCoverFit.set(newValue)
            NotificationCenter.default.post(name: .init(AppSettings.appearance.listCoverFit.key), object: newValue)
        }
        .onChange(of: verticalTitleSize) { newValue in
            AppSettings.appearance.verticalTitleSize.set(newValue)
            NotificationCenter.default.post(name: .init(AppSettings.appearance.verticalTitleSize.key), object: newValue)
        }
        .onChange(of: gridTitleSize) { newValue in
            AppSettings.appearance.gridTitleSize.set(newValue)
            NotificationCenter.default.post(name: .init(AppSettings.appearance.gridTitleSize.key), object: newValue)
        }
        .onChange(of: scrollerTitleSize) { newValue in
            AppSettings.appearance.scrollerTitleSize.set(newValue)
            NotificationCenter.default.post(name: .init(AppSettings.appearance.scrollerTitleSize.key), object: newValue)
        }
    }
}

private struct CategorySelectSettingView: View {
    let setting: Setting
    @Binding var categories: [String]

    var body: some View {
        let newSetting = {
            var setting = setting
            setting.value = .select(.init(
                values: ["", "none"] + categories,
                titles: [
                    NSLocalizedString("ALWAYS_ASK"),
                    NSLocalizedString("NONE")
                ] + categories
            ))
            return setting
        }()

        SettingView(setting: newSetting)
            .id(categories)
    }
}

private struct CategoryMultiSelectSettingView: View {
    let setting: Setting
    @Binding var categories: [String]
    let authToOpen: Bool

    var body: some View {
        let newSetting = {
            var setting = setting
            setting.value = .multiselect(.init(
                values: categories,
                authToOpen: authToOpen
            ))
            return setting
        }()

        SettingView(setting: newSetting)
            .id(categories)
    }
}
