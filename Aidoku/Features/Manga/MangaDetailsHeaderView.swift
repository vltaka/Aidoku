//
//  MangaDetailsHeaderView.swift
//  Aidoku
//
//  Created by Skitty on 8/18/23.
//

import SwiftUI
import AidokuRunner
import MarkdownUI
import NukeUI
import SafariServices

struct MangaDetailsHeaderView: View {
    @Binding var source: AidokuRunner.Source?

    @Binding var manga: AidokuRunner.Manga
    @Binding var chapters: [AidokuRunner.Chapter]
    @Binding var nextChapter: AidokuRunner.Chapter?
    @Binding var readingInProgress: Bool
    @Binding var allChaptersLocked: Bool
    @Binding var allChaptersRead: Bool
    @Binding var initialDataLoaded: Bool

    @Binding var bookmarked: Bool
    @Binding var hasCategories: Bool
    @Binding var coverPressed: Bool
    @Binding var chapterSortOption: ChapterSortOption
    @Binding var chapterSortAscending: Bool

    @Binding var filters: [ChapterFilterOption]
    @Binding var langFilter: String?
    @Binding var scanlatorFilter: [String]

    @Binding var descriptionExpanded: Bool

    @Binding var chapterTitleDisplayMode: ChapterTitleDisplayMode

    var hasOtherDownloads: Bool
    var transitionNamespace: Namespace.ID
    var onTitlePressed: (() -> Void)?
    var onTrackerButtonPressed: (() -> Void)?
    var onReadButtonPressed: (() -> Void)?

    @EnvironmentObject private var path: NavigationCoordinator

    @ObservedObject private var titleStore = TitleTranslationStore.shared
    @ObservedObject private var nameStore = NameTranslationStore.shared

    @State private var readButtonText = NSLocalizedString("LOADING_ELLIPSIS")
    @State private var readButtonDisabled = true
    @State private var animationTrigger = false
    @State private var longHeldBookmark = false
    @State private var longHeldSafari = false
    @State private var isTracking = false
    @State private var hasAvailableTrackers = false
    @State private var showLibraryRemoveConfirm = false
    // the cover actually on screen. The manga object is swapped whole
    // when the details arrive, and the details' own cover can be empty
    // or unloadable where the list's cover loaded fine — adopting it
    // unconditionally left the header blank. The displayed cover only
    // follows a non-empty new one, and falls back to the cover that
    // was showing if the new one fails to load.
    @State private var displayedCover = ""
    @State private var fallbackCover: String?
    @State private var headerWidth: CGFloat = 1024

    // cover ~1/5 of the width like the reference (glak): ~260 on
    // iPad, proportionally smaller on iPhone so the title keeps room
    static func coverWidth(for width: CGFloat) -> CGFloat {
        if width < 600 {
            return min(150, max(100, width * 0.32))
        }
        return min(260, max(160, width * 0.20))
    }

    init(
        source: Binding<AidokuRunner.Source?>,
        manga: Binding<AidokuRunner.Manga>,
        chapters: Binding<[AidokuRunner.Chapter]>,
        nextChapter: Binding<AidokuRunner.Chapter?>,
        readingInProgress: Binding<Bool>,
        allChaptersLocked: Binding<Bool>,
        allChaptersRead: Binding<Bool>,
        initialDataLoaded: Binding<Bool>,
        bookmarked: Binding<Bool>,
        hasCategories: Binding<Bool>,
        coverPressed: Binding<Bool>,
        chapterSortOption: Binding<ChapterSortOption>,
        chapterSortAscending: Binding<Bool>,
        filters: Binding<[ChapterFilterOption]>,
        langFilter: Binding<String?>,
        scanlatorFilter: Binding<[String]>,
        descriptionExpanded: Binding<Bool>,
        chapterTitleDisplayMode: Binding<ChapterTitleDisplayMode>,
        hasOtherDownloads: Bool,
        transitionNamespace: Namespace.ID,
        onTitlePressed: (() -> Void)? = nil,
        onTrackerButtonPressed: (() -> Void)? = nil,
        onReadButtonPressed: (() -> Void)? = nil
    ) {
        self._source = source
        self._manga = manga
        self._chapters = chapters
        self._nextChapter = nextChapter
        self._readingInProgress = readingInProgress
        self._allChaptersLocked = allChaptersLocked
        self._allChaptersRead = allChaptersRead
        self._initialDataLoaded = initialDataLoaded
        self._bookmarked = bookmarked
        self._hasCategories = hasCategories
        self._coverPressed = coverPressed
        self._chapterSortOption = chapterSortOption
        self._chapterSortAscending = chapterSortAscending
        self._filters = filters
        self._langFilter = langFilter
        self._scanlatorFilter = scanlatorFilter
        self._descriptionExpanded = descriptionExpanded
        self._chapterTitleDisplayMode = chapterTitleDisplayMode
        self.hasOtherDownloads = hasOtherDownloads
        self.transitionNamespace = transitionNamespace
        self.onTitlePressed = onTitlePressed
        self.onTrackerButtonPressed = onTrackerButtonPressed
        self.onReadButtonPressed = onReadButtonPressed

        self._isTracking = State(initialValue: TrackerManager.shared.isTracking(
            mangaId: manga.wrappedValue.identifier
        ))
        self._displayedCover = State(initialValue: manga.wrappedValue.cover ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let coverWidth = Self.coverWidth(for: headerWidth)
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 0) {
                    Button {
                        coverPressed = true
                    } label: {
                        // 2:3 aspect ratio
                        MangaCoverView(
                            source: source,
                            coverImage: displayedCover,
                            width: coverWidth,
                            height: coverWidth * 3/2,
                            onLoadFailure: { failedUrl in
                                if failedUrl == displayedCover,
                                   let fallbackCover,
                                   fallbackCover != displayedCover {
                                    displayedCover = fallbackCover
                                }
                            }
                        )
                        .onChange(of: manga.cover) { newCover in
                            adoptDetailCover(newCover)
                        }
                    }
                    .buttonStyle(DarkOverlayButtonStyle())
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .matchedTransitionSourcePlease(id: manga.identifier, in: transitionNamespace)
                }

                VStack(alignment: .leading, spacing: 0) {
                    // stretched to the cover's full height (glak):
                    // title flush with the cover's top, subtitle right
                    // under it, then the spacer pushes the translate
                    // entry and author to the cover's bottom edge
                    Button {
                        onTitlePressed?()
                    } label: {
                        Text(titleStore.displayTitle(sourceKey: manga.sourceKey, manga: manga))
                            .lineLimit(4)
                            .font(.system(.title2).weight(.semibold))
                            .foregroundStyle(.primary)
                            .minimumScaleFactor(0.75)
                            .contentTransitionDisabledPlease()
                            .multilineTextAlignment(.leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .padding(.bottom, 4)

                    // original title as the grey subtitle under the
                    // (possibly translated) title, like the reference
                    let displayTitle = titleStore.displayTitle(sourceKey: manga.sourceKey, manga: manga)
                    if displayTitle != manga.title {
                        Text(manga.title)
                            .lineLimit(2)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .padding(.bottom, 4)
                    }

                    Spacer(minLength: 0)

                    // translate entry pinned with the author at the
                    // cover's bottom edge, red (glak); same toggle as
                    // the old A文 badge
                    Button {
                        TitleTranslator.toggle(
                            sourceKey: manga.sourceKey,
                            mangaKey: manga.key,
                            originalTitle: manga.title
                        )
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "character.bubble")
                            Text(titleStore.isTranslating(sourceKey: manga.sourceKey, mangaKey: manga.key) ? "翻译中…" : "翻译")
                        }
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(titleStore.isTranslating(sourceKey: manga.sourceKey, mangaKey: manga.key))

                    if let authors = manga.authors, !authors.isEmpty {
                        // the first author is shown translated when a
                        // name translation is stored for it; the long-press
                        // menu (favorite / translate) also acts on the
                        // first author, like the tap does (glak)
                        let displayAuthors = authors.enumerated().map { index, author in
                            index == 0
                                ? nameStore.displayName(kind: .author, sourceKey: manga.sourceKey, name: author)
                                : author
                        }
                        let label = NameMenuLabel(
                            text: displayAuthors.joined(separator: ", "),
                            style: .author,
                            kind: .author,
                            sourceKey: manga.sourceKey,
                            name: authors.first ?? ""
                        )
                        .fixedSize()
                        .padding(.top, 4)
                        .transition(.opacity)

                        if let source, source.supportsAuthorSearch {
                            Button {
                                // we'll need a better ui in the future for different author selection
                                guard let author = authors.first else { return }

                                let viewController = MangaListViewController(source: source, title: author)
                                viewController.baseFilters = [.text(id: "author", value: author)]
                                viewController.getFilteredEntries = { page, filters in
                                    try await source.getSearchMangaList(query: nil, page: page, filters: filters)
                                }
                                path.push(viewController)
                            } label: {
                                label
                            }
                            .buttonStyle(.borderless)
                        } else {
                            label
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(height: coverWidth * 3 / 2)
            .padding(.vertical, 14)
            .padding(.horizontal, 20)
            .background(heroBackground(coverWidth: coverWidth))
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { headerWidth = geo.size.width }
                        .onChange(of: geo.size.width) { headerWidth = $0 }
                }
            )
            .padding(.bottom, 14)

            dataRow

            if let description = manga.description, !description.isEmpty {
                ExpandableTextView(text: description, expanded: $descriptionExpanded)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
                    .padding(.horizontal, 20)
                    .foregroundStyle(.secondary)
            }

            tagsView

            // read button row: read fills the row, bookmark and
            // browser sit beside it as circles; download stays in
            // the top-right menu (glak)
            HStack(spacing: 10) {
                Button {
                    onReadButtonPressed?()
                } label: {
                    Text(readButtonText)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.system(size: 14, weight: .medium))
                .padding(11)
                .foregroundStyle(.white)
                .background(Color.accentColor)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .allowsHitTesting(!readButtonDisabled)

                bookmarkButton
                safariButton
            }
            .padding(.bottom, 12)
            .padding(.horizontal, 20)

            secondaryButtonsView

            // hide the chapter list header if there are no chapters and the other downloads header is shown
            if !(manga.chapters ?? chapters).isEmpty || !hasOtherDownloads {
                ChapterListHeaderView(
                    allChapters: manga.chapters,
                    filteredChapters: manga.chapters != nil ? chapters : (initialDataLoaded ? [] : nil),
                    sortOption: $chapterSortOption,
                    sortAscending: $chapterSortAscending,
                    filters: $filters,
                    langFilter: $langFilter,
                    scanlatorFilter: $scanlatorFilter,
                    displayMode: $chapterTitleDisplayMode,
                    mangaId: manga.identifier
                )
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }

            // separator
            if !chapters.isEmpty {
                ListDivider()
            }
        }
        .animation(.default, value: animationTrigger)
        .animation(.default, value: descriptionExpanded)
        .foregroundStyle(.primary)
        .textCase(.none)
        .onChange(of: manga) { _ in
            animationTrigger.toggle()
        }
        .onChange(of: nextChapter) { _ in
            updateReadButtonText()
        }
        .onChange(of: readingInProgress) { _ in
            updateReadButtonText()
        }
        .onChange(of: allChaptersLocked) { _ in
            updateReadButtonText()
        }
        .onChange(of: allChaptersRead) { _ in
            updateReadButtonText()
        }
        .onChange(of: source != nil) { _ in
            updateReadButtonText()
        }
        .onReceive(NotificationCenter.default.publisher(for: .updateTrackers)) { _ in
            isTracking = TrackerManager.shared.isTracking(mangaId: manga.identifier)
        }
        .task {
            updateReadButtonText()
            hasAvailableTrackers = await TrackerManager.shared.hasAvailableTrackers(mangaId: manga.identifier)
        }
    }

    // blurred cover behind the hero block, fading into the page
    // background at the bottom so text stays readable (glak)
    func heroBackground(coverWidth: CGFloat) -> some View {
        ZStack {
            MangaCoverView(
                source: source,
                coverImage: displayedCover,
                width: 1200,
                height: coverWidth * 3 / 2 + 28,
                downsampleWidth: 200
            )
            .blur(radius: 40)
            .clipped()
            LinearGradient(
                colors: [
                    Color(UIColor.systemBackground).opacity(0.35),
                    Color(UIColor.systemBackground).opacity(0.92)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .clipped()
    }

    // only facts the source actually gave us; nothing invented
    @ContentBuilder
    var dataRow: some View {
        let items = dataItems
        if !items.isEmpty {
            TagFlowView(spacing: 16) {
                ForEach(items, id: \.label) { item in
                    HStack(spacing: 4) {
                        Text(item.label)
                            .foregroundStyle(.secondary)
                        Text(item.value)
                            .foregroundStyle(.primary)
                    }
                    .font(.system(size: 13))
                    .fixedSize()
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
    }

    private var dataItems: [(label: String, value: String)] {
        var items: [(String, String)] = []
        if manga.status != .unknown {
            items.append(("状态", manga.status.title))
        }
        if manga.contentRating != .unknown && manga.contentRating != .safe {
            items.append(("分级", manga.contentRating.title))
        }
        let count = (manga.chapters ?? chapters).count
        if count > 0 {
            items.append(("章节", "\(count)"))
        }
        if let source {
            items.append(("来源", source.name))
        }
        return items
    }

    @ContentBuilder
    var labelsView: some View {
        if manga.status != .unknown || (manga.contentRating != .unknown && manga.contentRating != .safe) || (bookmarked && source != nil) {
            HStack(spacing: 6) {
                if manga.status != .unknown {
                    LabelView(text: manga.status.title)
                }
                if manga.contentRating != .unknown && manga.contentRating != .safe {
                    LabelView(
                        text: manga.contentRating.title,
                        background: manga.contentRating == .suggestive
                            ? .orange.opacity(0.3)
                            : .red.opacity(0.3)
                    )
                }
                if let source, bookmarked {
                    LabelView(
                        text: source.name,
                        background: Color(red: 0.25, green: 0.55, blue: 1).opacity(0.3)
                    )
                }
            }
            .padding(.bottom, 8)
            .animation(.default, value: manga.status)
            .animation(.default, value: bookmarked)
        }
    }

    var bookmarkButton: some View {
            Button {
                // long holding also triggers a press on release, so cancel that
                if longHeldBookmark {
                    longHeldBookmark = false
                    return
                }
                if bookmarked && isTracking {
                    // show confirm prompt
                    showLibraryRemoveConfirm = true
                } else {
                    Task {
                        await toggleBookmarked()
                    }
                }
            } label: {
                Image(systemName: "bookmark.fill")
            }
            .buttonStyle(MangaCircleButtonStyle(selected: bookmarked))
            .simultaneousGesture(
                // on long hold, show category select
                LongPressGesture()
                    .onEnded { _ in
                        if bookmarked && hasCategories {
                            longHeldBookmark = true
                            path.present(
                                UINavigationController(
                                    rootViewController: CategorySelectViewController(
                                        manga: manga
                                    )
                                )
                            )
                        }
                    }
            )
            .alert(NSLocalizedString("REMOVE_FROM_LIBRARY_CONFIRM"), isPresented: $showLibraryRemoveConfirm) {
                Button(NSLocalizedString("CANCEL"), role: .cancel) {}
                Button(NSLocalizedString("REMOVE"), role: .destructive) {
                    guard bookmarked else { return }
                    Task {
                        await toggleBookmarked()
                    }
                }
            } message: {
                Text(NSLocalizedString("REMOVE_FROM_LIBRARY_CONFIRM_TEXT"))
            }

    }

    // browser circle beside the read button; long press copies
    // the link (glak)
    @ContentBuilder
    var safariButton: some View {
        if let url = manga.url {
            Button {
                guard url.scheme == "http" || url.scheme == "https" else { return }
                path.present(SFSafariViewController(url: url))
            } label: {
                Image(systemName: "safari")
            }
            .buttonStyle(MangaCircleButtonStyle())
            .transition(.opacity)
            .simultaneousGesture(
                LongPressGesture()
                    .onEnded { finished in
                        if finished {
                            UIPasteboard.general.string = url.absoluteString
                            longHeldSafari = true
                        }
                    }
            )
            .alert(
                NSLocalizedString("LINK_COPIED"),
                isPresented: $longHeldSafari
            ) {
                Button(NSLocalizedString("OK"), role: .cancel) {}
            } message: {
                Text(NSLocalizedString("LINK_COPIED_TEXT"))
            }
        }
    }

    @ContentBuilder
    var secondaryButtonsView: some View {
        if hasAvailableTrackers {
            HStack(spacing: 8) {
                Button {
                    onTrackerButtonPressed?()
                } label: {
                    Image(systemName: "clock.arrow.2.circlepath")
                }
                .buttonStyle(MangaActionButtonStyle(selected: isTracking))
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
    }

    @ContentBuilder
    var tagsView: some View {
        if let tags = manga.tags, !tags.isEmpty {
            TagFlowView(spacing: 8) {
                    ForEach(manga.tags ?? [], id: \.self) { tag in
                        // shown translated when a name translation is
                        // stored; the long-press menu (favorite /
                        // translate) works on the original tag (glak)
                        let displayTag = nameStore.displayName(kind: .tag, sourceKey: manga.sourceKey, name: tag)
                        let label = NameMenuLabel(
                            text: displayTag,
                            style: .tag,
                            kind: .tag,
                            sourceKey: manga.sourceKey,
                            name: tag
                        )
                        .fixedSize()
                        if let source, let filter = source.matchingGenreFilter(for: tag) {
                            Button {
                                let viewController = MangaListViewController(source: source, title: tag)
                                viewController.baseFilters = [filter]
                                viewController.getFilteredEntries = { page, filters in
                                    try await source.getSearchMangaList(query: nil, page: page, filters: filters)
                                }
                                path.push(viewController)
                            } label: {
                                label
                            }
                        } else {
                            label
                        }
                    }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
    }

    func toggleBookmarked() async {
        let mangaId = manga.identifier
        let inLibrary = await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.hasLibraryManga(
                mangaId: mangaId,
                context: context
            )
        }
        if inLibrary {
            // remove from library
            await MangaManager.shared.removeFromLibrary(mangaId: mangaId)
            bookmarked = false
        } else {
            if await MangaManager.shouldAskForCategories() { // open category select view
                let viewController = UINavigationController(rootViewController: CategorySelectViewController(manga: manga))
                path.present(viewController)
            } else { // add to library
                bookmarked = true
                await MangaManager.shared.addToLibrary(
                    manga: manga,
                    chapters: manga.chapters ?? []
                )
            }
        }
    }

    func updateReadButtonText() {
        var title = ""
        if allChaptersLocked {
            title = NSLocalizedString("ALL_CHAPTERS_LOCKED")
            readButtonDisabled = true
        } else if allChaptersRead {
            title = NSLocalizedString("ALL_CHAPTERS_READ")
            readButtonDisabled = true
        } else if source == nil {
            title = NSLocalizedString("UNAVAILABLE")
            readButtonDisabled = true
        } else {
            if let chapter = nextChapter {
                if !readingInProgress {
                    title = NSLocalizedString("START_READING")
                } else {
                    title = NSLocalizedString("CONTINUE_READING")
                }
                switch chapterTitleDisplayMode {
                    case .volume:
                        if let volumeNum = chapter.volumeNumber {
                            title += " " + String(format: NSLocalizedString("VOL_X"), volumeNum)
                        } else if let chapterNum = chapter.chapterNumber {
                            // Force display as volume if no volume number
                            title += " " + String(format: NSLocalizedString("VOL_X"), chapterNum)
                        }
                    case .chapter:
                        if let chapterNum = chapter.chapterNumber {
                            title += " " + String(format: NSLocalizedString("CH_X"), chapterNum)
                        } else if let volumeNum = chapter.volumeNumber {
                            // Force display as chapter if no chapter number
                            title += " " + String(format: NSLocalizedString("CH_X"), volumeNum)
                        }
                    case .default:
                        if let volumeNum = chapter.volumeNumber {
                            title += " " + String(format: NSLocalizedString("VOL_X"), volumeNum)
                        }
                        if let chapterNum = chapter.chapterNumber {
                            title += " " + String(format: NSLocalizedString("CH_X"), chapterNum)
                        }
                }
            } else {
                title = NSLocalizedString("NO_CHAPTERS_AVAILABLE")
            }
            readButtonDisabled = false
        }
        readButtonText = title
    }

    /// Follows the manga's cover when the details land, without ever
    /// blanking the header: an empty new cover is ignored, and the
    /// cover that was on screen is remembered so a new cover that
    /// fails to load can fall back to it.
    private func adoptDetailCover(_ newCover: String?) {
        guard let newCover, !newCover.isEmpty, newCover != displayedCover else { return }
        if !displayedCover.isEmpty {
            fallbackCover = displayedCover
        }
        displayedCover = newCover
    }
}

struct LabelView: View {
    let text: String
    var background = Color(UIColor.tertiarySystemFill)
    // callers that scale their text with a user setting can pass a size;
    // everyone else keeps the usual caption2
    var fontSize: CGFloat?

    var body: some View {
        Text(text)
            .lineLimit(1)
            .foregroundStyle(.secondary)
            .font(font)
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var font: Font {
        if let fontSize {
            return .system(size: fontSize)
        }
        return .caption2
    }
}

/// A name label (the author name, or a tag chip) carrying its own
/// context menu. SwiftUI's contextMenu inside the details list
/// anchors to the whole header row — the menu shows up in the middle
/// of the screen and the row jumps while it is pressed — so the menu
/// is a UIKit interaction on the label itself, anchored exactly
/// where the press lands (glak).
private struct NameMenuLabel: UIViewRepresentable {
    enum Style {
        case author
        case tag
    }

    let text: String
    let style: Style
    let kind: FavoriteStore.Kind
    let sourceKey: String
    /// the original name the menu acts on (the label may be showing
    /// its translation)
    let name: String

    func makeCoordinator() -> Coordinator {
        Coordinator(kind: kind, sourceKey: sourceKey, name: name)
    }

    func makeUIView(context: Context) -> MenuLabel {
        let label = MenuLabel()
        label.isUserInteractionEnabled = true
        label.adjustsFontForContentSizeCategory = true
        // keep the label at its text size: left flexible, the header
        // column stretches it into a full-width slab (which then also
        // rendered black on device)
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentHuggingPriority(.required, for: .vertical)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        label.addInteraction(UIContextMenuInteraction(delegate: context.coordinator))
        apply(to: label)
        return label
    }

    func updateUIView(_ uiView: MenuLabel, context: Context) {
        context.coordinator.kind = kind
        context.coordinator.sourceKey = sourceKey
        context.coordinator.name = name
        apply(to: uiView)
    }

    private func apply(to label: MenuLabel) {
        label.text = text
        label.textColor = style == .author ? .systemRed : .secondaryLabel
        switch style {
            case .author:
                label.font = .preferredFont(forTextStyle: .callout)
                label.backgroundColor = .clear
                label.horizontalInset = 0
                label.verticalInset = 0
                label.rounded = false
            case .tag:
                label.font = .preferredFont(forTextStyle: .footnote)
                label.backgroundColor = .tertiarySystemFill
                label.horizontalInset = 12
                label.verticalInset = 5
                label.rounded = true
        }
        label.invalidateIntrinsicContentSize()
        label.setNeedsLayout()
    }

    final class Coordinator: NSObject, UIContextMenuInteractionDelegate {
        var kind: FavoriteStore.Kind
        var sourceKey: String
        var name: String

        init(kind: FavoriteStore.Kind, sourceKey: String, name: String) {
            self.kind = kind
            self.sourceKey = sourceKey
            self.name = name
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            configurationForMenuAtLocation location: CGPoint
        ) -> UIContextMenuConfiguration? {
            let kind = kind
            let sourceKey = sourceKey
            let name = name
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                UIMenu(children: Self.menuActions(kind: kind, sourceKey: sourceKey, name: name))
            }
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration
        ) -> UITargetedPreview? {
            guard let view = interaction.view else { return nil }
            return UITargetedPreview(view: view)
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration
        ) -> UITargetedPreview? {
            guard let view = interaction.view else { return nil }
            return UITargetedPreview(view: view)
        }

        /// The favorite/translate items, built from the name's state
        /// at the moment the menu opens.
        private static func menuActions(
            kind: FavoriteStore.Kind,
            sourceKey: String,
            name: String
        ) -> [UIMenuElement] {
            let favorites = FavoriteStore.shared
            let nameStore = NameTranslationStore.shared
            let key = NameTranslationStore.key(kind: kind, sourceKey: sourceKey, name: name)
            let isFavorite = favorites.isFavorite(kind: kind, sourceKey: sourceKey, name: name)

            var actions: [UIMenuElement] = [
                UIAction(
                    title: isFavorite ? "取消收藏" : "收藏",
                    image: UIImage(systemName: isFavorite ? "heart.fill" : "heart")
                ) { _ in
                    favorites.toggle(kind: kind, sourceKey: sourceKey, name: name)
                }
            ]

            if nameStore.inFlight.contains(key) {
                let translating = UIAction(title: "翻译中…") { _ in }
                translating.attributes = .disabled
                actions.append(translating)
            } else if nameStore.translations[key] != nil && !nameStore.hidden.contains(key) {
                actions.append(UIAction(
                    title: "显示原文",
                    image: UIImage(systemName: "arrow.uturn.backward")
                ) { _ in
                    nameStore.showOriginal(kind: kind, sourceKey: sourceKey, name: name)
                })
                actions.append(translateAgainAction(nameStore: nameStore, kind: kind, sourceKey: sourceKey, name: name))
            } else if nameStore.translations[key] != nil {
                actions.append(UIAction(
                    title: "显示译名",
                    image: UIImage(systemName: "character.bubble")
                ) { _ in
                    nameStore.showTranslation(kind: kind, sourceKey: sourceKey, name: name)
                })
                actions.append(translateAgainAction(nameStore: nameStore, kind: kind, sourceKey: sourceKey, name: name))
            } else {
                actions.append(UIAction(
                    title: "翻译",
                    image: UIImage(systemName: "character.bubble")
                ) { _ in
                    nameStore.translate(kind: kind, sourceKey: sourceKey, name: name)
                })
            }

            // copy the original name (glak)
            actions.append(UIAction(
                title: "复制",
                image: UIImage(systemName: "doc.on.doc")
            ) { _ in
                UIPasteboard.general.string = name
            })
            return actions
        }

        private static func translateAgainAction(
            nameStore: NameTranslationStore,
            kind: FavoriteStore.Kind,
            sourceKey: String,
            name: String
        ) -> UIAction {
            UIAction(
                title: "重新翻译",
                image: UIImage(systemName: "character.bubble")
            ) { _ in
                nameStore.translate(kind: kind, sourceKey: sourceKey, name: name, force: true)
            }
        }
    }
}

/// A label with text insets, so the tag style can pad its chip
/// background the way the SwiftUI tag did.
private final class MenuLabel: UILabel {
    var horizontalInset: CGFloat = 0
    var verticalInset: CGFloat = 0
    var rounded = false

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(
            width: size.width + horizontalInset * 2,
            height: size.height + verticalInset * 2
        )
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.insetBy(dx: horizontalInset, dy: verticalInset))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = rounded ? bounds.height / 2 : 0
        layer.masksToBounds = rounded
    }
}

private struct MangaActionButtonStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
//        Group {
//            if selected {
//                configuration.label
//                    .foregroundStyle(.white)
//            } else {
//                configuration.label
//                    .foregroundStyle(.tint)
//            }
//        }
        configuration.label
            .foregroundStyle(selected ? Color.white : Color.accentColor)
            .opacity(configuration.isPressed ? 0.4 : 1)
            .font(.system(size: 16, weight: .semibold))
            .frame(width: 40, height: 32)
            .background(selected ? Color.accentColor : Color(UIColor.secondarySystemFill))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct MangaCircleButtonStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(selected ? Color.white : Color.accentColor)
            .opacity(configuration.isPressed ? 0.4 : 1)
            .font(.system(size: 16, weight: .semibold))
            .frame(width: 40, height: 40)
            .background(selected ? Color.accentColor : Color(UIColor.secondarySystemFill))
            .clipShape(Circle())
    }
}

/// Wrapping row for tags: chips flow onto the next line instead of
/// one long horizontal scroll (glak). Falls back to a plain row on
/// systems without the Layout protocol.
private struct TagFlowView<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        if #available(iOS 16.0, *) {
            FlowLayout(spacing: spacing) { content }
        } else {
            HStack(spacing: spacing) { content }
        }
    }
}

@available(iOS 16.0, *)
private struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth == .infinity ? x : maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

@available(iOS 17.0, macOS 14.0, *)
#Preview {
    @Previewable @State var bookmarked = false
    @Previewable @State var chapterSortOption = ChapterSortOption.sourceOrder
    @Previewable @State var chapterSortAscending = false

    @Previewable @State var filters: [ChapterFilterOption] = []
    @Previewable @State var langFilter: String?
    @Previewable @State var scanlatorFilter: [String] = []
    @Previewable @State var chapterTitleDisplayMode = ChapterTitleDisplayMode.default
    @Previewable @Namespace var transitionNamespace

    MangaDetailsHeaderView(
        source: Binding.constant(AidokuRunner.Source.demo()),
        manga: Binding.constant(AidokuRunner.Manga(
            sourceKey: "",
            key: "",
            title: "Manga",
            authors: ["Author"],
            description: "Description"
        )),
        chapters: Binding.constant([]),
        nextChapter: Binding.constant(nil),
        readingInProgress: Binding.constant(false),
        allChaptersLocked: Binding.constant(false),
        allChaptersRead: Binding.constant(false),
        initialDataLoaded: Binding.constant(true),
        bookmarked: $bookmarked,
        hasCategories: Binding.constant(false),
        coverPressed: Binding.constant(false),
        chapterSortOption: $chapterSortOption,
        chapterSortAscending: $chapterSortAscending,
        filters: $filters,
        langFilter: $langFilter,
        scanlatorFilter: $scanlatorFilter,
        descriptionExpanded: Binding.constant(false),
        chapterTitleDisplayMode: $chapterTitleDisplayMode,
        hasOtherDownloads: false,
        transitionNamespace: transitionNamespace,
    )
}
