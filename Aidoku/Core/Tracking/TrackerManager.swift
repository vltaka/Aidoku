//
//  TrackerManager.swift
//  Aidoku
//
//  Created by Skitty on 6/14/22.
//

import AidokuRunner
import CoreData
import Foundation

struct EnhancedTrackingGenerationToken: Sendable, Equatable {
    let generation: UInt64
    let enabled: Bool
}

/// Synchronous state shared by every enhanced-tracking entry point. The
/// TrackerManager actor serializes its own work, while register/page callers
/// may arrive from different tasks before they enter it.
private final class EnhancedTrackingStateGate: @unchecked Sendable {
    private struct State {
        var generation: UInt64
        var enabled: Bool
    }

    static let shared = EnhancedTrackingStateGate()

    private let lock = NSLock()
    private var states: [String: State] = [:]

    func set(sourceKey: String, enabled: Bool) -> EnhancedTrackingGenerationToken {
        lock.lock()
        defer { lock.unlock() }
        var state = states[sourceKey] ?? initialState(sourceKey: sourceKey)
        state.generation &+= 1
        state.enabled = enabled
        states[sourceKey] = state
        return .init(generation: state.generation, enabled: state.enabled)
    }

    func token(sourceKey: String) -> EnhancedTrackingGenerationToken {
        lock.lock()
        defer { lock.unlock() }
        let state = states[sourceKey] ?? initialState(sourceKey: sourceKey)
        states[sourceKey] = state
        return .init(generation: state.generation, enabled: state.enabled)
    }

    /// Checks and performs only the synchronous database commit while holding
    /// the same lock as state changes. Notifications and all async work must
    /// happen after this lock is released; observers may synchronously re-enter
    /// the gate.
    func withCurrent(
        sourceKey: String,
        generation: UInt64,
        _ body: () -> Bool
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let state = states[sourceKey] ?? initialState(sourceKey: sourceKey)
        guard state.enabled, state.generation == generation else { return false }
        return body()
    }

    private func initialState(sourceKey: String) -> State {
        .init(
            generation: 0,
            enabled: !UserDefaults.standard.bool(forKey: "\(sourceKey).disableTracking")
        )
    }
}

/// An interface to interact with title tracking services.
actor TrackerManager {
    /// The shared tracker mangaer instance.
    static let shared = TrackerManager()

    /// Changes the source generation before any asynchronous cleanup starts.
    /// Every enhanced register and page-update caller observes this token.
    nonisolated static func setEnhancedTrackingEnabled(
        sourceKey: String,
        enabled: Bool
    ) -> EnhancedTrackingGenerationToken {
        EnhancedTrackingStateGate.shared.set(sourceKey: sourceKey, enabled: enabled)
    }

    nonisolated static func enhancedTrackingToken(
        sourceKey: String
    ) -> EnhancedTrackingGenerationToken {
        EnhancedTrackingStateGate.shared.token(sourceKey: sourceKey)
    }

    nonisolated static func isEnhancedTrackingCurrent(
        sourceKey: String,
        token: EnhancedTrackingGenerationToken
    ) -> Bool {
        let current = EnhancedTrackingStateGate.shared.token(sourceKey: sourceKey)
        return current == token && current.enabled
    }

    /// Runs a synchronous enhanced-tracking commit only when its source token
    /// is still current. The closure must not await or post notifications.
    nonisolated static func withCurrentEnhancedTrackingCommit(
        sourceKey: String,
        token: EnhancedTrackingGenerationToken,
        _ body: () -> Bool
    ) -> Bool {
        guard token.enabled else { return false }
        return EnhancedTrackingStateGate.shared.withCurrent(
            sourceKey: sourceKey,
            generation: token.generation,
            body
        )
    }

    /// An instance of the Komga tracker.
    static let komga = KomgaTracker()
    /// An instance of the Kavita tracker.
    static let kavita = KavitaTracker()
    /// An instance of the Suwayomi tracker.
    static let suwayomi = SuwayomiTracker()
    /// An instance of the AniList tracker.
    static let anilist = AniListTracker()
    /// An instance of the MyAnimeList tracker.
    static let myanimelist = MyAnimeListTracker()
    /// An instance of the MangaBaka tracker.
    static let mangabaka = MangaBakaTracker()
    /// An instance of the Shikimori tracker.
    static let shikimori = ShikimoriTracker()
    /// An instance of the Bangumi tracker.
    static let bangumi = BangumiTracker()

    /// An array of the available trackers.
    static let trackers: [Tracker] = [komga, kavita, suwayomi, anilist, myanimelist, mangabaka, shikimori, bangumi]

    /// A boolean indicating if there is a tracker that is currently logged in.
    static var hasAvailableTrackers: Bool {
        Self.trackers.filter { !($0 is EnhancedTracker) }.contains { $0.isLoggedIn }
    }

    /// Get the instance of the tracker with the specified id.
    static func getTracker(id: String) -> Tracker? {
        Self.trackers.first { $0.id == id }
    }

    struct TrackingState: Codable {
        var pendingPageUpdates: [PageTrackUpdate] = []
    }
    private var trackingState: TrackingState
    private var pageUpdateTask: Task<(), Never>?
    private struct PageUpdateKey: Hashable {
        let chapter: ChapterIdentifier
        let tracker: String
        let track: String
        init(_ update: PageTrackUpdate) {
            chapter = update.chapterId
            tracker = update.trackerId
            track = update.trackId
        }
    }
    private var pageUpdateRevisions: [PageUpdateKey: UUID] = [:]
    private var pageUpdateTokens: [PageUpdateKey: EnhancedTrackingGenerationToken] = [:]

    init() {
        let restored = UserDefaults.standard.data(forKey: "Tracker.pageTrackingState")
            .flatMap { try? JSONDecoder().decode(TrackingState.self, from: $0) } ?? .init()
        // Persisted updates have no durable source generation. Do not promote
        // enhanced work from an earlier app session into the current generation.
        let pending = restored.pendingPageUpdates.filter { update in
            !(Self.getTracker(id: update.trackerId) is EnhancedTracker)
        }
        self.trackingState = .init(pendingPageUpdates: pending)
        if pending.count != restored.pendingPageUpdates.count,
           let data = try? JSONEncoder().encode(self.trackingState) {
            UserDefaults.standard.set(data, forKey: "Tracker.pageTrackingState")
        }
    }

    /// Send chapter read update to logged in trackers.
    func setCompleted(mangaId: MangaIdentifier, chapter: AidokuRunner.Chapter, skipTracker: Tracker? = nil) async {
        let chapterNum = chapter.chapterNumber.flatMap { $0.isFinite ? $0 : nil }
        let volumeNum = chapter.volumeNumber.flatMap(TrackUpdate.chapterInteger)
        guard chapterNum != nil || volumeNum != nil else { return }

        let key = "Manga.chapterDisplayMode.\(mangaId)"
        let displayMode = ChapterTitleDisplayMode(rawValue: UserDefaults.standard.integer(forKey: key)) ?? .default

        let trackItems: [TrackItem] = await CoreDataManager.shared.container.performBackgroundTask { @Sendable context in
            CoreDataManager.shared.getTracks(mangaId: mangaId, context: context).map { $0.toItem() }
        }

        for item in trackItems {
            guard
                skipTracker?.id != item.trackerId,
                let tracker = Self.getTracker(id: item.trackerId),
                !(tracker is PageTracker),
                let state = try? await tracker.getState(trackId: item.id)
            else { continue }

            var update = TrackUpdate()

            // update last read chapter and volume based on mode
            if displayMode == .chapter {
                // chapter mode: only update chapter, don't update volume
                if let chapterNum, chapterNum > 0 {
                    let newChapterNumber = Self.applyChapterOffset(
                        to: chapterNum,
                        offset: item.chapterOffset,
                        maxChapters: state.totalChapters
                    )
                    if state.lastReadChapter ?? 0 < newChapterNumber {
                        update.lastReadChapter = newChapterNumber
                    }
                } else if let volumeNum {
                    // no chapter metadata, use volume number as chapter
                    let chapterFromVolume = Self.applyChapterOffset(
                        to: Float(volumeNum),
                        offset: item.chapterOffset,
                        maxChapters: state.totalChapters
                    )
                    if chapterFromVolume > state.lastReadChapter ?? 0 {
                        update.lastReadChapter = chapterFromVolume
                    }
                }
            } else if displayMode == .volume {
                // volume mode: only update volume, don't update chapter
                if let volumeNum, volumeNum > 0 && state.lastReadVolume ?? 0 < volumeNum {
                    update.lastReadVolume = volumeNum
                } else if let chapterNum, let volumeFromChapter = TrackUpdate.chapterInteger(chapterNum) {
                    // no volume metadata, use chapter number as volume
                    if volumeFromChapter > state.lastReadVolume ?? 0 {
                        update.lastReadVolume = volumeFromChapter
                    }
                }
            } else {
                // default mode: update both chapter and volume if available
                if let chapterNum, chapterNum > 0 {
                    let newChapterNumber = Self.applyChapterOffset(
                        to: chapterNum,
                        offset: item.chapterOffset,
                        maxChapters: state.totalChapters
                    )
                    if state.lastReadChapter ?? 0 < newChapterNumber {
                        update.lastReadChapter = newChapterNumber
                    }
                }
                if let volumeNum, volumeNum > 0 && state.lastReadVolume ?? 0 < volumeNum {
                    update.lastReadVolume = volumeNum
                }
            }

            guard update.lastReadChapter != nil || update.lastReadVolume != nil else { continue }

            // update reading state
            // Use the candidate value after applying the offset when deciding
            // whether this update reaches the tracker's final chapter.
            let effectiveLastReadChapter = update.lastReadChapter ?? state.lastReadChapter
            let readLastChapter = if
                displayMode != .volume,
                update.lastReadChapter != nil,
                let totalChapters = state.totalChapters,
                let effectiveLastReadChapter
            {
                totalChapters == TrackUpdate.chapterInteger(effectiveLastReadChapter)
            } else if (chapterNum == nil || displayMode == .volume) && update.lastReadVolume != nil {
                update.lastReadVolume == state.totalVolumes
            } else {
                false
            }
            if readLastChapter {
                if state.finishReadDate == nil {
                    update.finishReadDate = Date()
                }
                update.status = .completed
            } else if state.status != .reading && state.status != .rereading {
                // if there's no start date, and the status is planning or null, set it to current date
                if state.startReadDate == nil && state.status == nil || state.status == .planning {
                    update.startReadDate = Date()
                }
                update.status = state.status == .completed ? .rereading : .reading
            }

            do {
                try await tracker.update(trackId: item.id, update: update)
            } catch {
                LogManager.logger.error("Failed to set tracker chapter as completed (\(tracker.id)): \(error)")
            }
        }
    }

    /// Set the page progress for trackers that support it.
    func setProgress(mangaId: MangaIdentifier, chapter: AidokuRunner.Chapter, progress: ChapterReadProgress) async {
        await setProgress(mangaId: mangaId, chapters: [chapter], progress: progress)
    }

    func setProgress(mangaId: MangaIdentifier, chapters: [AidokuRunner.Chapter], progress: ChapterReadProgress) async {
        // Capture before the Core Data await. If disable is followed by enable
        // while the read is suspended, this operation must not adopt the new
        // generation and send an old page update under it.
        let enhancedToken = Self.enhancedTrackingToken(sourceKey: mangaId.sourceKey)
        let trackItems: [TrackItem] = await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.getTracks(
                mangaId: mangaId,
                context: context
            ).map { $0.toItem() }
        }

        var newUpdates: [PageTrackUpdate] = []
        var updateTokens: [PageUpdateKey: EnhancedTrackingGenerationToken] = [:]

        for item in trackItems {
            guard let tracker = Self.getTracker(id: item.trackerId) as? PageTracker else {
                continue
            }
            if tracker is EnhancedTracker {
                guard Self.isEnhancedTrackingCurrent(sourceKey: mangaId.sourceKey, token: enhancedToken) else {
                    continue
                }
            }
            for chapter in chapters {
                let update = PageTrackUpdate(
                    trackerId: tracker.id,
                    trackId: item.id,
                    chapterId: .init(
                        sourceKey: mangaId.sourceKey,
                        mangaKey: mangaId.mangaKey,
                        chapterKey: chapter.key
                    ),
                    progress: progress
                )
                newUpdates.append(update)
                if tracker is EnhancedTracker {
                    updateTokens[PageUpdateKey(update)] = enhancedToken
                }
            }
        }

        queuePageUpdates(newUpdates, tokens: updateTokens)
        await processPendingUpdates()
    }

    /// Register a new track item to a manga and save to the data store.
    /// Enhanced registrations carry a source generation through every await;
    /// a disable invalidates the token before cleanup starts.
    @discardableResult
    func register(
        tracker: Tracker,
        manga: AidokuRunner.Manga,
        item: TrackSearchItem,
        enhancedTrackingToken: EnhancedTrackingGenerationToken? = nil
    ) async -> Bool {
        let mangaId = manga.identifier
        let token: EnhancedTrackingGenerationToken? = if tracker is EnhancedTracker {
            enhancedTrackingToken ?? Self.enhancedTrackingToken(sourceKey: manga.sourceKey)
        } else {
            nil
        }
        if let token, !Self.isEnhancedTrackingCurrent(sourceKey: manga.sourceKey, token: token) {
            return false
        }
        let (highestReadNumber, earliestReadDate) = await CoreDataManager.shared.container.performBackgroundTask { context in
            (
                CoreDataManager.shared.getHighestReadNumber(
                    mangaId: mangaId,
                    context: context
                ),
                CoreDataManager.shared.getEarliestReadDate(
                    mangaId: mangaId,
                    context: context
                )
            )
        }
        if let token, !Self.isEnhancedTrackingCurrent(sourceKey: manga.sourceKey, token: token) {
            return false
        }
        do {
            let id = try await tracker.register(
                trackId: item.id,
                highestChapterRead: highestReadNumber,
                earliestReadDate: earliestReadDate
            )
            if let token, !Self.isEnhancedTrackingCurrent(sourceKey: manga.sourceKey, token: token) {
                return false
            }
            let trackItem = TrackItem(
                id: id ?? item.id,
                trackerId: tracker.id,
                mangaId: mangaId,
                title: item.title ?? manga.title,
                chapterOffset: 0
            )
            guard await saveTrackItem(item: trackItem, enhancedTrackingToken: token) else { return false }
            if let token, !Self.isEnhancedTrackingCurrent(sourceKey: manga.sourceKey, token: token) {
                return false
            }

            // Sync progress from tracker if enabled or is enhanced tracker
            if AppSettings.tracking.autoSyncFromTracker.get() || (tracker is EnhancedTracker) || (tracker is PageTracker) {
                await syncProgressFromTracker(
                    tracker: tracker,
                    trackItem: trackItem,
                    manga: manga,
                    enhancedTrackingToken: token
                )
            } else {
                NotificationCenter.default.post(name: .syncTrackItem, object: trackItem)
            }
            return true
        } catch {
            LogManager.logger.error("Failed to register tracker \(tracker.id): \(error)")
            return false
        }
    }

    /// Saves a TrackItem to the data store.
    private func saveTrackItem(
        item: TrackItem,
        enhancedTrackingToken token: EnhancedTrackingGenerationToken? = nil
    ) async -> Bool {
        if let token, !Self.isEnhancedTrackingCurrent(sourceKey: item.mangaId.sourceKey, token: token) {
            return false
        }
        let saved: Bool
        if let token {
            saved = await CoreDataManager.shared.container.performBackgroundTask { @Sendable context in
                Self.withCurrentEnhancedTrackingCommit(
                    sourceKey: item.mangaId.sourceKey,
                    token: token
                ) {
                    CoreDataManager.shared.createTrack(
                        id: item.id,
                        trackerId: item.trackerId,
                        mangaId: item.mangaId,
                        title: item.title,
                        chapterOffset: item.chapterOffset,
                        context: context
                    )
                    do {
                        try context.save()
                    } catch {
                        context.rollback()
                        LogManager.logger.error("TrackManager.saveTrackItem(item:): \(error)")
                        return false
                    }
                    return true
                }
            }
        } else {
            saved = await CoreDataManager.shared.container.performBackgroundTask { @Sendable context in
                CoreDataManager.shared.createTrack(
                    id: item.id,
                    trackerId: item.trackerId,
                    mangaId: item.mangaId,
                    title: item.title,
                    chapterOffset: item.chapterOffset,
                    context: context
                )
                do {
                    try context.save()
                } catch {
                    context.rollback()
                    LogManager.logger.error("TrackManager.saveTrackItem(item:): \(error)")
                    return false
                }
                return true
            }
        }
        guard saved else { return false }
        if let token, !Self.isEnhancedTrackingCurrent(sourceKey: item.mangaId.sourceKey, token: token) {
            // Disable cleanup removes a commit that won the race before the
            // generation changed; do not advertise it after the state changed.
            return false
        }
        NotificationCenter.default.post(name: .updateTrackers, object: nil)
        NotificationCenter.default.post(name: .trackItemAdded, object: item)
        return true
    }

    /// Removes the TrackItem from the data store.
    func removeTrackItem(item: TrackItem) async {
        await CoreDataManager.shared.container.performBackgroundTask { @Sendable context in
            self.removeTrackItem(item: item, context: context)
        }
    }

    /// Sets the chapter offset for a track item.
    func setTrackChapterOffset(item: TrackItem, chapterOffset: Int) async {
        let saved = await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.setTrackChapterOffset(
                trackerId: item.trackerId,
                mangaId: item.mangaId,
                chapterOffset: chapterOffset,
                context: context
            )
            do {
                try context.save()
            } catch {
                context.rollback()
                LogManager.logger.error("TrackManager.setTrackChapterOffset(item:chapterOffset:): \(error)")
                return false
            }
            return true
        }
        guard saved else { return }
        NotificationCenter.default.post(name: .updateTrackers, object: nil)
    }

    nonisolated func removeTrackItem(item: TrackItem, context: NSManagedObjectContext) {
        CoreDataManager.shared.removeTrack(
            trackerId: item.trackerId,
            mangaId: item.mangaId,
            context: context
        )
        do {
            try context.save()
        } catch {
            context.rollback()
            LogManager.logger.error("TrackManager.removeTrackItem(item:): \(error)")
            return
        }
        NotificationCenter.default.post(name: .updateTrackers, object: nil)
    }

    /// Checks if a manga is being tracked
    @MainActor
    func isTracking(mangaId: MangaIdentifier) -> Bool {
        CoreDataManager.shared.hasTrack(mangaId: mangaId)
    }

    /// Checks if there is a tracker that can be added to the given manga.
    func hasAvailableTrackers(mangaId: MangaIdentifier) async -> Bool {
        for tracker in Self.trackers {
            let canRegister = tracker.canRegister(mangaId: mangaId)
            if canRegister {
                return true
            }
        }
        return false
    }

    /// Sync progress from tracker to local history.
    func syncProgressFromTracker(
        tracker: Tracker,
        trackItem: TrackItem,
        manga: AidokuRunner.Manga,
        chapters: [AidokuRunner.Chapter]? = nil,
        enhancedTrackingToken: EnhancedTrackingGenerationToken? = nil
    ) async {
        let effectiveToken: EnhancedTrackingGenerationToken? = if tracker is EnhancedTracker {
            enhancedTrackingToken ?? Self.enhancedTrackingToken(sourceKey: manga.sourceKey)
        } else {
            nil
        }
        if let token = effectiveToken,
           !Self.isEnhancedTrackingCurrent(sourceKey: manga.sourceKey, token: token) {
            return
        }
        if tracker is PageTracker {
            await syncPageTrackerHistory(
                tracker: tracker,
                manga: manga,
                chapters: chapters,
                enhancedTrackingToken: effectiveToken
            )
        } else {
            let chaptersToMark = await getChaptersToSyncProgressFromTracker(
                tracker: tracker,
                trackItem: trackItem,
                manga: manga,
                chapters: chapters
            )
            if !chaptersToMark.isEmpty {
                await HistoryManager.shared.addHistory(
                    mangaId: manga.identifier,
                    chapters: chaptersToMark,
                    skipTracker: tracker
                )
            }
        }
    }

    /// Sync progress with all linked trackers that support page progress.
    func syncPageTrackerHistory(
        tracker: Tracker? = nil,
        manga: AidokuRunner.Manga,
        chapters: [AidokuRunner.Chapter]? = nil,
        enhancedTrackingToken: EnhancedTrackingGenerationToken? = nil
    ) async {
        let effectiveToken: EnhancedTrackingGenerationToken? = if let enhancedTrackingToken {
            enhancedTrackingToken
        } else if tracker == nil || tracker is EnhancedTracker {
            Self.enhancedTrackingToken(sourceKey: manga.sourceKey)
        } else {
            nil
        }
        let chapters = if let chapters {
            chapters
        } else {
            await getChapters(manga: manga)
        }
        guard !chapters.isEmpty else { return }
        if let token = effectiveToken,
           !Self.isEnhancedTrackingCurrent(sourceKey: manga.sourceKey, token: token) {
            return
        }

        // fetch remote history from linked page trackers
        var result: [String: ChapterReadProgress] = [:]

        let trackItems: [TrackItem] = await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.getTracks(
                mangaId: manga.identifier,
                context: context
            ).map { $0.toItem() }
        }

        for item in trackItems {
            if let token = effectiveToken,
               !Self.isEnhancedTrackingCurrent(sourceKey: manga.sourceKey, token: token) {
                return
            }
            guard let targetTracker = Self.getTracker(id: item.trackerId) as? PageTracker else { continue }
            if let tracker, targetTracker.id != tracker.id {
                continue // if a specific tracker is provided, only sync that one
            }
            do {
                let batchProgress = try await targetTracker.getProgress(trackId: item.id, chapters: chapters)
                if result.isEmpty {
                    result = batchProgress
                } else {
                    // merge with the existing progress map, keeping newest
                    for (chapterKey, progress) in batchProgress {
                        if let existing = result[chapterKey] {
                            // replace if the new date is higher, otherwise keep existing
                            if let existingDate = existing.date, let newDate = progress.date {
                                if newDate > existingDate {
                                    result[chapterKey] = progress
                                }
                            }
                        } else {
                            result[chapterKey] = progress
                        }
                    }
                }
            } catch {
                LogManager.logger.error("Failed to get tracker progress (\(targetTracker.id)): \(error)")
            }
        }

        guard !result.isEmpty else { return }
        if let token = effectiveToken,
           !Self.isEnhancedTrackingCurrent(sourceKey: manga.sourceKey, token: token) {
            return
        }

        // create local history
        let (completed, progressed) = await CoreDataManager.shared.container.performBackgroundTask { [result] context in
            var completed: [String] = []
            var progressed: [String: Int] = [:]

            var lastRead = Date.distantPast

            for (chapterKey, progress) in result {
                let chapterId = ChapterIdentifier(
                    sourceKey: manga.sourceKey,
                    mangaKey: manga.key,
                    chapterKey: chapterKey
                )
                let existingHistory = CoreDataManager.shared.getHistory(
                    chapterId: chapterId,
                    context: context
                )
                if let existingDate = existingHistory?.dateRead, let newDate = progress.date, newDate <= existingDate {
                    // don't update if the existing history is newer than the tracker history
                    continue
                }
                // mark chapters as read
                if progress.completed {
                    if !(existingHistory?.completed ?? false) {
                        completed.append(chapterKey)
                        let readDate = progress.date ?? Date.now
                        lastRead = readDate > lastRead ? readDate : lastRead
                        CoreDataManager.shared.setCompleted(
                            chapterIds: [chapterId],
                            date: progress.date ?? Date(),
                            context: context
                        )
                    }
                } else if progress.page != 0 {
                    progressed[chapterKey] = progress.page
                    let readDate = progress.date ?? Date.now
                    lastRead = readDate > lastRead ? readDate : lastRead
                    CoreDataManager.shared.setProgress(
                        progress.page,
                        chapterId: chapterId,
                        dateRead: readDate,
                        completed: false,
                        context: context
                    )
                }
            }

            // mark manga as read only if history was updated
            if !completed.isEmpty || !progressed.isEmpty {
                CoreDataManager.shared.setRead(
                    mangaId: manga.identifier,
                    date: lastRead,
                    context: context
                )
            }

            let didSave: Bool
            if let token = effectiveToken {
                didSave = Self.withCurrentEnhancedTrackingCommit(
                    sourceKey: manga.sourceKey,
                    token: token
                ) {
                    do {
                        try context.save()
                        return true
                    } catch {
                        context.rollback()
                        LogManager.logger.error("Tracker history sync failed to save: \(error)")
                        return false
                    }
                }
                if !didSave {
                    context.rollback()
                    return ([String](), [String: Int]())
                }
            } else {
                do {
                    try context.save()
                } catch {
                    context.rollback()
                    LogManager.logger.error("Tracker history sync failed to save: \(error)")
                    return ([String](), [String: Int]())
                }
            }

            return (completed, progressed)
        }

        // post notifications to update ui
        if let token = effectiveToken,
           !Self.isEnhancedTrackingCurrent(sourceKey: manga.sourceKey, token: token) {
            return
        }
        if !completed.isEmpty {
            NotificationCenter.default.post(
                name: .historyAdded,
                object: completed.map {
                    ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: $0)
                }
            )
        }
        for (chapterKey, page) in progressed {
            NotificationCenter.default.post(
                name: .historySet,
                object: (
                    ChapterIdentifier(
                        sourceKey: manga.sourceKey,
                        mangaKey: manga.key,
                        chapterKey: chapterKey
                    ),
                    page
                )
            )
        }
    }

    /// Add all applicable enhanced trackers to a given manga.
    func bindEnhancedTrackers(manga: AidokuRunner.Manga) async {
        for tracker in Self.trackers where tracker is EnhancedTracker {
            let token = Self.enhancedTrackingToken(sourceKey: manga.sourceKey)
            guard Self.isEnhancedTrackingCurrent(sourceKey: manga.sourceKey, token: token) else { continue }
            if tracker.canRegister(mangaId: manga.identifier) {
                let isTracking = await CoreDataManager.shared.container.performBackgroundTask { context in
                    CoreDataManager.shared.hasTrack(
                        trackerId: tracker.id,
                        mangaId: manga.identifier,
                        context: context
                    )
                }
                guard Self.isEnhancedTrackingCurrent(sourceKey: manga.sourceKey, token: token) else { continue }
                guard !isTracking else { continue }
                do {
                    let items = try await tracker.search(for: manga, includeNsfw: true)
                    guard Self.isEnhancedTrackingCurrent(sourceKey: manga.sourceKey, token: token) else { continue }
                    guard let item = items.first else {
                        LogManager.logger.error("Unable to find track item from tracker \(tracker.id)")
                        continue
                    }
                    _ = await TrackerManager.shared.register(
                        tracker: tracker,
                        manga: manga,
                        item: item,
                        enhancedTrackingToken: token
                    )
                } catch {
                    LogManager.logger.error("Unable to find track item from tracker \(tracker.id): \(error)")
                }
            }
        }
    }
}

extension TrackerManager {
    static func applyChapterOffset(to chapter: Float, offset: Int, maxChapters: Int?) -> Float {
        guard chapter.isFinite else { return 0 }
        var adjusted = chapter + Float(offset)
        adjusted = max(0, adjusted)
        if let maxChapters {
            adjusted = min(adjusted, Float(maxChapters))
        }
        return adjusted
    }
}

extension TrackerManager {
    private func getChapters(manga: AidokuRunner.Manga) async -> [AidokuRunner.Chapter] {
        let inLibrary = await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.hasLibraryManga(mangaId: manga.identifier, context: context)
        }
        if inLibrary {
            // load data from db
            return await CoreDataManager.shared.container.performBackgroundTask { context in
                CoreDataManager.shared.getChapters(
                    mangaId: manga.identifier,
                    context: context
                ).map {
                    $0.toNewChapter()
                }
            }
        } else {
            return (try? await SourceManager.shared.source(for: manga.sourceKey)?.getMangaUpdate(
                manga: manga,
                needsDetails: false,
                needsChapters: true
            ).chapters) ?? []
        }
    }

    func getChaptersToSyncProgressFromTracker(
        tracker: Tracker,
        trackItem: TrackItem,
        manga: AidokuRunner.Manga,
        chapters: [AidokuRunner.Chapter]? = nil,
        currentHighestRead: Float? = nil
    ) async -> [AidokuRunner.Chapter] {
        guard
            let state = try? await tracker.getState(trackId: trackItem.id),
            case let trackerLastReadChapter = state.lastReadChapter,
            case let trackerLastReadVolume = state.lastReadVolume,
            (trackerLastReadChapter ?? 0) > 0 || (trackerLastReadVolume ?? 0) > 0
        else {
            return []
        }

        let chapters = if let chapters {
            chapters
        } else {
            await getChapters(manga: manga)
        }
        guard !chapters.isEmpty else { return [] }

        let currentHighestRead = if let currentHighestRead {
            currentHighestRead
        } else {
            await CoreDataManager.shared.container.performBackgroundTask { context in
                CoreDataManager.shared.getHighestReadNumber(
                    mangaId: manga.identifier,
                    context: context
                ) ?? 0
            }
        }

        // Check for display mode
        let key = "Manga.chapterDisplayMode.\(manga.identifier)"
        let displayMode = ChapterTitleDisplayMode(rawValue: UserDefaults.standard.integer(forKey: key)) ?? .default

        var chaptersToMark: [AidokuRunner.Chapter] = []

        // Determine what to sync based on tracker progress and forced mode
        if displayMode == .chapter {
            // Forced chapter mode: sync chapter progress
            if let trackerLastReadChapter {
                let offsetTrackerLastReadChapter = Self.applyChapterOffset(
                    to: trackerLastReadChapter,
                    offset: -trackItem.chapterOffset,
                    maxChapters: state.totalChapters
                )
                if offsetTrackerLastReadChapter > currentHighestRead {
                    chaptersToMark = chapters.filter { ($0.chapterNumber ?? $0.volumeNumber ?? 0) <= offsetTrackerLastReadChapter }
                }
            }
        } else if displayMode == .volume {
            // Forced volume mode: sync volume progress
            if let trackerLastReadVolume, trackerLastReadVolume > 0 && Float(trackerLastReadVolume) > currentHighestRead {
                chaptersToMark = chapters.filter { ($0.volumeNumber ?? $0.chapterNumber ?? 0) <= Float(trackerLastReadVolume) }
            }
        } else {
            // Default mode: sync both chapter and volume progress
            var checkedForChapters = false
            if let trackerLastReadChapter {
                let offsetTrackerLastReadChapter = Self.applyChapterOffset(
                    to: trackerLastReadChapter,
                    offset: -trackItem.chapterOffset,
                    maxChapters: state.totalChapters
                )
                if offsetTrackerLastReadChapter > currentHighestRead {
                    // find all chapters with a chapter number less than or equal to the last tracker chapter
                    chaptersToMark = chapters.filter {
                        // floor the chapter number so partial chapters are marked (e.g. 10.1 and 10.2 will be marked if the tracker is at 10)
                        if let chapter = $0.chapterNumber, floor(chapter) <= offsetTrackerLastReadChapter {
                            true
                        } else {
                            false
                        }
                    }
                    checkedForChapters = true
                }
            }
            // otherwise, if we didn't find any chapters, try using the volume number instead
            // note: ignores the case where we skipped checking chapters due to currentHighestRead <= trackerLastReadChapter (#753)
            let foundNoChapters = checkedForChapters && chaptersToMark.isEmpty
            if let trackerLastReadVolume, trackerLastReadVolume > 0 && (foundNoChapters || trackerLastReadChapter == nil) {
                // find all chapters with a volume number less than or equal to the last tracker volume
                chaptersToMark = chapters.filter {
                    if let volume = $0.volumeNumber, volume <= Float(trackerLastReadVolume) {
                        true
                    } else {
                        false
                    }
                }
            }
        }

        return chaptersToMark
    }
}

// MARK: Tracking State
extension TrackerManager {
    /// Drops queued enhanced-tracker page updates for a source. Ordinary
    /// tracker updates are retained. The generation gate is changed by the
    /// caller before invoking this cleanup.
    func clearPendingEnhancedTrackingUpdates(sourceKey: String) {
        let removedKeys = trackingState.pendingPageUpdates.compactMap { update -> PageUpdateKey? in
            guard update.chapterId.sourceKey == sourceKey,
                  let tracker = Self.getTracker(id: update.trackerId),
                  tracker is EnhancedTracker else { return nil }
            return PageUpdateKey(update)
        }
        guard !removedKeys.isEmpty else { return }
        trackingState.pendingPageUpdates.removeAll { update in
            removedKeys.contains(PageUpdateKey(update))
        }
        for key in removedKeys {
            pageUpdateRevisions.removeValue(forKey: key)
            pageUpdateTokens.removeValue(forKey: key)
        }
        savePageTrackingState()
    }

    func processPendingUpdates() async {
        guard !trackingState.pendingPageUpdates.isEmpty else { return }

        if let pageUpdateTask {
            await pageUpdateTask.value
            return
        }

        pageUpdateTask = Task {
            var attemptedRevisions: [PageUpdateKey: UUID] = [:]
            while true {
                // Restored updates have no in-memory revision yet. Create one
                // before taking a batch so every value has a stable identity.
                for update in trackingState.pendingPageUpdates {
                    let key = PageUpdateKey(update)
                    if pageUpdateRevisions[key] == nil {
                        pageUpdateRevisions[key] = UUID()
                    }
                }
                let batch = trackingState.pendingPageUpdates.filter {
                    let key = PageUpdateKey($0)
                    return attemptedRevisions[key] != pageUpdateRevisions[key]
                }
                guard !batch.isEmpty else { break }
                // Snapshot the revisions in the same actor turn as the batch.
                // No suspension occurs between the two snapshots.
                let revisions = pageUpdateRevisions
                var successes = 0

                for var update in batch {
                    let key = PageUpdateKey(update)
                    guard let revision = revisions[key] else { continue }
                    attemptedRevisions[key] = revision
                    // A newer value may already be queued while another entry
                    // in this batch was being sent. Leave that version to drain.
                    guard pageUpdateRevisions[key] == revision else { continue }
                    if let token = pageUpdateTokens[key],
                       !Self.isEnhancedTrackingCurrent(sourceKey: update.chapterId.sourceKey, token: token) {
                        if let index = trackingState.pendingPageUpdates.firstIndex(where: { PageUpdateKey($0) == key }) {
                            trackingState.pendingPageUpdates.remove(at: index)
                        }
                        pageUpdateRevisions.removeValue(forKey: key)
                        pageUpdateTokens.removeValue(forKey: key)
                        continue
                    }
                    var retry: PageTrackUpdate?
                    if let tracker = TrackerManager.getTracker(id: update.trackerId) as? PageTracker {
                        do {
                            try await tracker.setProgress(
                                trackId: update.trackId,
                                chapterId: update.chapterId,
                                progress: update.progress
                            )
                            if update.failCount > 0 {
                                successes += 1
                            }
                        } catch {
                            LogManager.logger.error("Failed to set tracker progress (\(tracker.id)): \(error)")
                            update.failCount += 1
                            if update.failCount < 3 {
                                retry = update
                            } else {
                                LogManager.logger.warn("Removing failed page update after 3 attempts: \(update)")
                            }
                        }
                    }
                    if let token = pageUpdateTokens[key],
                       !Self.isEnhancedTrackingCurrent(sourceKey: update.chapterId.sourceKey, token: token) {
                        if let index = trackingState.pendingPageUpdates.firstIndex(where: { PageUpdateKey($0) == key }) {
                            trackingState.pendingPageUpdates.remove(at: index)
                        }
                        pageUpdateRevisions.removeValue(forKey: key)
                        pageUpdateTokens.removeValue(forKey: key)
                        continue
                    }
                    guard pageUpdateRevisions[key] == revision,
                          let index = trackingState.pendingPageUpdates.firstIndex(where: { PageUpdateKey($0) == key })
                    else { continue }
                    if let retry {
                        trackingState.pendingPageUpdates[index] = retry
                    } else {
                        trackingState.pendingPageUpdates.remove(at: index)
                        pageUpdateRevisions.removeValue(forKey: key)
                        pageUpdateTokens.removeValue(forKey: key)
                    }
                }

                if successes > 0 {
                    LogManager.logger.info("Processed \(successes) previously failed page tracker update\(successes > 1 ? "s" : "")")
                }
                savePageTrackingState()
            }
            pageUpdateTask = nil
        }
        await pageUpdateTask?.value
    }

    private func savePageTrackingState() {
        let data = try? JSONEncoder().encode(trackingState)
        if let data {
            UserDefaults.standard.set(data, forKey: "Tracker.pageTrackingState")
        }
    }

    private func queuePageUpdates(
        _ updates: [PageTrackUpdate],
        tokens: [PageUpdateKey: EnhancedTrackingGenerationToken] = [:]
    ) {
        // merge new updates into existing failed updates, preserving the latest ones
        for update in updates {
            let key = PageUpdateKey(update)
            pageUpdateRevisions[key] = UUID()
            if let token = tokens[key] {
                pageUpdateTokens[key] = token
            } else {
                pageUpdateTokens.removeValue(forKey: key)
            }
            // remove any old update, assuming it's not as recent as the new one
            let existingUpdateIndex = trackingState.pendingPageUpdates.firstIndex(where: {
                PageUpdateKey($0) == key
            })
            if let existingUpdateIndex {
                trackingState.pendingPageUpdates.remove(at: existingUpdateIndex)
            }
            // add new update
            trackingState.pendingPageUpdates.append(update)
        }
        savePageTrackingState()
    }
}
