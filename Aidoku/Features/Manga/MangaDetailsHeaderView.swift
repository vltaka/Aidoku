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
    @State private var longHeldBookmark = false
    @State private var longHeldSafari = false
    @State private var showLinkCopied = false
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
    @State private var headerWidth: CGFloat = UIScreen.main.bounds.width
    @State private var titleExpanded = false
    @State private var tagsExpanded = false

    // cover ~15% of the screen width like the reference (glak):
    // ~200 on iPad, proportionally smaller on iPhone. The header
    // row is inset from the screen edges on iPad, so the fraction
    // is taken a touch larger to land near 15% of the screen
    // fixed cover size like AENHT GalleryDetailView (glak)
    static var coverWidth: CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad ? 200 : 132
    }
    static var heroHeight: CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad ? 420 : 320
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
            let coverWidth = Self.coverWidth
            HStack(alignment: .top, spacing: 16) {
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
                            downsampleWidth: coverWidth,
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
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
                    .matchedTransitionSourcePlease(id: manga.identifier, in: transitionNamespace)
                }

                VStack(alignment: .leading, spacing: 0) {
                    // title flush with the cover's top, subtitle under
                    // it; translate entry and author flush with the
                    // cover's bottom, spacer between (glak)
                    Button {
                        withAnimation { titleExpanded.toggle() }
                    } label: {
                        Text(titleStore.displayTitle(sourceKey: manga.sourceKey, manga: manga))
                            .lineLimit(titleExpanded ? nil : 3)
                            .font(.system(.title2).weight(.semibold))
                            .foregroundStyle(.primary)
                            .minimumScaleFactor(0.75)
                            .contentTransitionDisabledPlease()
                            .multilineTextAlignment(.leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .layoutPriority(1)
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
                            .layoutPriority(2)
                            .padding(.bottom, 4)
                    }

                    Spacer(minLength: 8)

                    // translate entry with the author at the bottom
                    // of the text block, red (glak); same toggle as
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
                            Text(titleStore.isTranslating(sourceKey: manga.sourceKey, mangaKey: manga.key) ? "翻译中…" : (titleStore.displayTitle(sourceKey: manga.sourceKey, manga: manga) != manga.title ? "已翻译" : "翻译"))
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
                        .layoutPriority(3)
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
                .frame(maxWidth: .infinity, alignment: .topLeading)
                // minHeight, not height: the column matches
                // the cover while the title fits (spacer keeps
                // translate/author flush with the cover's
                // bottom), but a long title — expanded past
                // three lines, or with a two-line original
                // title and author at large Dynamic Type —
                // grows the header instead of overflowing the
                // fixed height over the read-button row below
                .frame(minHeight: coverWidth * 3 / 2, alignment: .top)
            }
            .frame(minHeight: coverWidth * 3 / 2, alignment: .top)
            // cover sits well below the top bar like the reference,
            // with the blurred background filling everything above it
            .padding(.top, headerWidth < 600 ? 40 : 60)
            .padding(.bottom, 14)
            .padding(.horizontal, 20)
            .background(heroBackground(coverWidth: coverWidth).allowsHitTesting(false))
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear {
                            if abs(headerWidth - geo.size.width) > 0.5 {
                                headerWidth = geo.size.width
                            }
                        }
                        .onChange(of: geo.size.width) { width in
                            if abs(headerWidth - width) > 0.5 {
                                headerWidth = width
                            }
                        }
                }
            )
            .padding(.bottom, 14)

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
                .background(Color.accentColor.opacity(readButtonDisabled ? 0.45 : 1))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .allowsHitTesting(!readButtonDisabled)

                bookmarkButton
                safariButton
            }
            .padding(.bottom, 12)
            .padding(.horizontal, 20)

            dataRow

            if let description = manga.description, !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ExpandableTextView(text: description, expanded: $descriptionExpanded)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
                    .padding(.horizontal, 20)
                    .foregroundStyle(.secondary)
            }

            tagsView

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
        // no whole-header animation on manga updates: details,
        // chapters and history land in several steps, and animating
        // every layout change made the tag row jump around while
        // loading (glak)
        .animation(.default, value: descriptionExpanded)
        .foregroundStyle(.primary)
        .textCase(.none)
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
        .onChange(of: chapterTitleDisplayMode) { _ in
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

    // blurred cover behind the hero block, bleeding to the screen
    // edges and up under the top bar like the reference — no white
    // margins, no inset rectangle (glak). The header row itself is
    // inset by the list's readable content guide on iPad, so the
    // background is sized to the screen and shifted up past the
    // navigation bar; it still ends at the hero's bottom edge,
    // above the read button. Fades into the page background at
    // the bottom so text stays readable
    func heroBackground(coverWidth: CGFloat) -> some View {
        GeometryReader { geo in
            // distance from the top of the screen: pulling down grows
            // the background upward so it stays glued to the top,
            // like AENHT GalleryDetailView (glak)
            let extra = max(0, geo.frame(in: .global).minY)
            // height reaches from the very top of the screen to the
            // hero's bottom edge; the old heroHeight-based height
            // left a status-bar-height white band at the top (glak)
            let height = geo.size.height + extra
            ZStack {
                if !displayedCover.isEmpty {
                    MangaCoverView(
                        source: source,
                        coverImage: displayedCover,
                        width: UIScreen.main.bounds.width,
                        height: height,
                        downsampleWidth: 200
                    )
                    .blur(radius: 40)
                    .clipped()
                }
                Color.black.opacity(0.18)
                LinearGradient(
                    colors: [
                        Color(UIColor.systemBackground).opacity(0),
                        Color(UIColor.systemBackground).opacity(0.55),
                        Color(UIColor.systemBackground).opacity(0.98)
                    ],
                    startPoint: .center,
                    endPoint: .bottom
                )
            }
            .frame(width: UIScreen.main.bounds.width, height: height)
            .clipped()
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.82),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .offset(x: (geo.size.width - UIScreen.main.bounds.width) / 2,
                    y: -extra)
        }
    }

    // only facts the source actually gave us; nothing invented
    @ContentBuilder
    var dataRow: some View {
        let items = dataItems
        if !items.isEmpty {
            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    if index > 0 {
                        Divider().frame(height: 28)
                    }
                    VStack(spacing: 2) {
                        Text(item.label)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text(item.value)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
    }

    private var dataItems: [(label: String, value: String)] {
        [
            ("状态", manga.status == .unknown ? "—" : manga.status.title),
            ("分级", manga.contentRating == .unknown ? "—" : manga.contentRating.title),
            ("章节", "\((manga.chapters ?? chapters).count)"),
            ("来源", source?.name ?? "—")
        ]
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
                                NavigationController(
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
                if longHeldSafari {
                    longHeldSafari = false
                    return
                }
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
                            showLinkCopied = true
                        }
                    }
            )
            .alert(
                NSLocalizedString("LINK_COPIED"),
                isPresented: $showLinkCopied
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
    var tagChips: some View {
        if let tags = manga.tags {
                    ForEach(Array(NSOrderedSet(array: tags)) as? [String] ?? tags, id: \.self) { tag in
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
                            .buttonStyle(.plain)
                        } else {
                            label
                        }
                    }
        }
    }

    @ContentBuilder
    var tagsView: some View {
        if let tags = manga.tags, !tags.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                if tagsExpanded {
                    TagFlowView(spacing: 8) { tagChips }
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { tagChips }
                    }
                }
                Button {
                    // no animation: animating between the scroll row
                    // and the flow layout made the chips fly to the
                    // middle and vanish, leaving one chip and the
                    // chevron stranded mid-row (glak)
                    tagsExpanded.toggle()
                } label: {
                    Image(systemName: tagsExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .background(Color(UIColor.tertiarySystemFill))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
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
                let viewController = NavigationController(rootViewController: CategorySelectViewController(manga: manga))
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
            readButtonDisabled = nextChapter == nil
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
        label.lineBreakMode = .byTruncatingTail
        label.numberOfLines = 1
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
        // only touch the label when something actually changed:
        // invalidating the intrinsic size on every update fed a
        // measure-place-update loop in the tag flow layout
        let font: UIFont = style == .author
            ? .preferredFont(forTextStyle: .callout)
            : .preferredFont(forTextStyle: .footnote)
        let horizontalInset: CGFloat = style == .tag ? 12 : 0
        let verticalInset: CGFloat = style == .tag ? 5 : 0
        let rounded = style == .tag
        guard label.text != text
            || label.font != font
            || label.horizontalInset != horizontalInset
            || label.verticalInset != verticalInset
            || label.rounded != rounded
        else { return }
        label.text = text
        label.textColor = style == .author ? .systemRed : .secondaryLabel
        label.font = font
        label.backgroundColor = style == .tag ? .tertiarySystemFill : .clear
        label.horizontalInset = horizontalInset
        label.verticalInset = verticalInset
        label.rounded = rounded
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

    // measure directly in both sizing and placement, with the same
    // rounding, so the two can never disagree. The previous cache
    // could be empty/stale when placement ran, which left every
    // chip unplaced except one and collapsed the row to that chip's
    // width (glak: expanded tags vanish, chevron runs to the middle)
    private func sizes(of subviews: Subviews) -> [CGSize] {
        subviews.map { subview in
            let size = subview.sizeThatFits(.unspecified)
            return CGSize(width: ceil(size.width), height: ceil(size.height))
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for size in sizes(of: subviews) {
            if x > 0, x + size.width > maxWidth + 0.5 {
                widest = max(widest, x - spacing)
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        widest = max(widest, x > 0 ? x - spacing : 0)
        return CGSize(
            width: maxWidth == .infinity ? widest : maxWidth,
            height: y + rowHeight
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for (subview, size) in zip(subviews, sizes(of: subviews)) {
            if x > bounds.minX, x + size.width > bounds.maxX + 0.5 {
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
