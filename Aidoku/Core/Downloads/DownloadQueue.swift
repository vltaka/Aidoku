//
//  DownloadQueue.swift
//  Aidoku
//
//  Created by Skitty on 5/13/22.
//

import AidokuRunner
@preconcurrency import BackgroundTasks
import Foundation

// A separate gate belongs to each system task, including before the queue
// actor receives its launch callback. Only the winning path completes it.
final class DownloadBackgroundTaskCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false

    var isCompleted: Bool {
        lock.withLock { completed }
    }

    func claim() -> Bool {
        lock.withLock {
            guard !completed else { return false }
            completed = true
            return true
        }
    }
}

// stores queued and active downloads
// creates a downloadtask for every source
// only one chapter per source is downloaded at a time
actor DownloadQueue {
    private let cache: DownloadCache
    private var onCompletion: (() -> Void)?

    private(set) var queue: [String: [Download]] = [:] // all queued downloads stored under source id
    private var tasks: [String: DownloadTask] = [:] // tasks for each source
    private var progressBlocks: [ChapterIdentifier: (Int, Int) -> Void] = [:]

    private var paused = false
    private var cancellingAll = false
    private var chapterCancellations: [ChapterIdentifier: Int] = [:]
    private var pendingChapterAdds: Set<ChapterIdentifier> = []
    private var pendingChapterCancellations: Set<ChapterIdentifier> = []
    private var pendingChapterAddWaiters: [ChapterIdentifier: [CheckedContinuation<Void, Never>]] = [:]
    private var cancellationGeneration = UUID()
    private var cancellationWaiters: [CheckedContinuation<Void, Never>] = []
    private var registeredTask = false
    private var totalDownloads: Int = 0
    private var completedDownloads: Int = 0
    private var bgTask: ProgressReporting?
    private var bgTaskWaiter: Task<Void, Never>?
    private var bgTaskCompletion: DownloadBackgroundTaskCompletion?
    private var bgTaskRequestID: UUID?
    private var cancelNotificationSuppressionCount = 0

    private static let taskIdentifier = (Bundle.main.bundleIdentifier ?? "") + ".download"

    init(cache: DownloadCache, onCompletion: (() -> Void)? = nil) {
        self.cache = cache
        self.onCompletion = onCompletion
    }

    func setOnCompletion(_ onCompletion: (() -> Void)?) {
        self.onCompletion = onCompletion
    }

    func start() async {
        guard !cancellingAll else { return }
        paused = false

        guard !queue.isEmpty else { return }

#if !targetEnvironment(simulator)
        if bgTaskRequestID != nil { return }
        if
            bgTask == nil,
            #available(iOS 26.0, *),
            AppSettings.downloads.background.get(),
            !ProcessInfo.processInfo.isMacCatalystApp
        {
            let requestID = UUID()
            bgTaskRequestID = requestID
            await register()
            guard !paused, !cancellingAll, bgTaskRequestID == requestID else { return }

            let request = BGContinuedProcessingTaskRequest(
                identifier: Self.taskIdentifier,
                title: NSLocalizedString("DOWNLOADING"),
                subtitle: NSLocalizedString("PROCESSING_QUEUE")
            )
            do {
                try await BGTaskScheduler.shared.submit(request: request)
                return
            } catch {
                // A pause or another request may have replaced this submission
                // while the scheduler was suspended. Do not clear its state.
                guard bgTaskRequestID == requestID else { return }
                bgTaskRequestID = nil
                LogManager.logger.error("Failed to start background downloading: \(error)")
            }
        }
#endif

        await initAndResumeTasks()
    }

    private func initAndResumeTasks() async {
        for sourceKey in Array(queue.keys) {
            guard !paused, !cancellingAll, !Task.isCancelled else { return }
            guard let downloads = queue[sourceKey], !downloads.isEmpty else { continue }
            if tasks[sourceKey] == nil {
                let task = DownloadTask(id: sourceKey, cache: cache, downloads: downloads)
                tasks[sourceKey] = task
                await task.setDelegate(delegate: self)
                guard tasks[sourceKey] === task else { continue }
            }
            guard !paused, !Task.isCancelled else { return }
            await tasks[sourceKey]?.resume()
        }
    }

    func resume() async {
        guard !cancellingAll else { return }
        paused = false

        if #available(iOS 26.0, *), AppSettings.downloads.background.get() {
            if bgTask == nil {
                await start()
                if bgTaskRequestID != nil || paused || cancellingAll { return }
            }
        }

        await initAndResumeTasks()
    }

    func pause() async {
        paused = true
        bgTaskRequestID = nil
#if !targetEnvironment(simulator)
        if #available(iOS 26.0, *) {
            // A request may have been submitted but not delivered yet. Cancel
            // it as well as the active task so a late callback cannot restart
            // a user-paused queue.
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
        }
#endif

        if #available(iOS 26.0, *), let task = bgTask as? BGContinuedProcessingTask {
            task.updateTitle(
                NSLocalizedString("DOWNLOADING"),
                subtitle: NSLocalizedString("PAUSED")
            )
            bgTaskWaiter?.cancel()
            bgTaskWaiter = nil
            bgTask = nil
            if bgTaskCompletion?.claim() == true {
                task.setTaskCompleted(success: false)
            }
            bgTaskCompletion = nil
        }

        let tasksToPause = Array(tasks.values)
        for task in tasksToPause {
            guard paused else { return }
            await task.pause()
        }
    }

    @discardableResult
    func add(chapters: [AidokuRunner.Chapter], manga: AidokuRunner.Manga, autoStart: Bool = true) async -> [Download] {
        guard !cancellingAll else { return [] }
        let generation = cancellationGeneration
        var downloads: [Download] = []
        for chapter in chapters {
            let identifier = ChapterIdentifier(
                sourceKey: manga.sourceKey,
                mangaKey: manga.key,
                chapterKey: chapter.key
            )
            guard pendingChapterAdds.insert(identifier).inserted else { continue }
            defer { finishPendingChapterAdd(identifier) }
            guard !(await cache.isChapterDownloaded(identifier: identifier)),
                  !cancellingAll,
                  cancellationGeneration == generation,
                  chapterCancellations[identifier] == nil,
                  !pendingChapterCancellations.contains(identifier),
                  !(queue[manga.sourceKey]?.contains { $0.chapterIdentifier == identifier } ?? false) else {
                continue
            }

            // create tmp directory so we know it's queued
            let tmpDirectory = cache.tmpDirectory(for: identifier)
            tmpDirectory.removeItem() // remove in case it exists from a previous failed download
            tmpDirectory.createDirectory()

            let download = Download.from(manga: manga, chapter: chapter)
            downloads.append(download)
            queue[manga.sourceKey, default: []].append(download)
            totalDownloads += 1
            bgTask?.progress.totalUnitCount = Int64(totalDownloads)
            // The source worker can still exist while its last completion is
            // in flight, even when the queue dictionary has no source entry.
            await tasks[manga.sourceKey]?.add(download: download)
        }
        if autoStart {
            await start()
        }
        saveQueueState()
        return downloads
    }

    private func finishPendingChapterAdd(_ chapter: ChapterIdentifier) {
        pendingChapterAdds.remove(chapter)
        pendingChapterCancellations.remove(chapter)
        let waiters = pendingChapterAddWaiters.removeValue(forKey: chapter) ?? []
        for waiter in waiters { waiter.resume() }
    }

    func cancelDownload(for chapter: ChapterIdentifier) async {
        chapterCancellations[chapter, default: 0] += 1
        defer {
            let remaining = (chapterCancellations[chapter] ?? 1) - 1
            chapterCancellations[chapter] = remaining > 0 ? remaining : nil
        }
        var download = queue[chapter.sourceKey]?.first(where: { $0.chapterIdentifier == chapter })
        if download == nil, pendingChapterAdds.contains(chapter) {
            pendingChapterCancellations.insert(chapter)
            await withCheckedContinuation { continuation in
                pendingChapterAddWaiters[chapter, default: []].append(continuation)
            }
            download = queue[chapter.sourceKey]?.first(where: { $0.chapterIdentifier == chapter })
        }
        guard var download else { return }
        if let task = tasks[chapter.sourceKey] {
            await task.cancel(download: download)
        }
        // Also covers cancellation overtaking the worker's add message.
        // Re-enqueue is excluded until both the worker and disk cleanup finish.
        cache.tmpDirectory(for: chapter).removeItem()
        download.status = .cancelled
        removeQueuedDownload(download)
        saveQueueState()
    }

    func cancelDownloads(for chapters: [ChapterIdentifier]) async {
        // disable individual download cancelled notifications
        let chapters = Array(Set(chapters))
        for chapter in chapters { chapterCancellations[chapter, default: 0] += 1 }
        cancelNotificationSuppressionCount += 1
        defer {
            cancelNotificationSuppressionCount -= 1
            for chapter in chapters {
                let remaining = (chapterCancellations[chapter] ?? 1) - 1
                chapterCancellations[chapter] = remaining > 0 ? remaining : nil
            }
        }
        for chapter in chapters {
            await cancelDownload(for: chapter)
        }
        NotificationCenter.default.post(name: .downloadsCancelled, object: chapters)
        saveQueueState()
    }

    func cancelDownloads(for manga: MangaIdentifier) async {
        let queued = queue[manga.sourceKey]?.filter { $0.mangaIdentifier == manga }.map(\.chapterIdentifier) ?? []
        let pending = pendingChapterAdds.filter { $0.mangaIdentifier == manga }
        await cancelDownloads(for: Array(Set(queued).union(pending)))
    }

    func cancelAll() async {
        if cancellingAll {
            await withCheckedContinuation { cancellationWaiters.append($0) }
            return
        }
        cancellingAll = true
        cancellationGeneration = UUID()
        cancelNotificationSuppressionCount += 1
        defer {
            cancelNotificationSuppressionCount -= 1
            cancellingAll = false
            let waiters = cancellationWaiters
            cancellationWaiters = []
            for waiter in waiters { waiter.resume() }
        }
        await pause()
        let pendingChapters = Array(pendingChapterAdds)
        for chapter in pendingChapters {
            await cancelDownload(for: chapter)
        }
        let tasksToCancel = Array(tasks.values)
        for task in tasksToCancel {
            await task.cancel()
        }
        tasks.removeAll()
        queue = [:]
        NotificationCenter.default.post(name: .downloadsCancelled, object: nil)
        saveQueueState()
    }

    // register callback for download progress change
    func onProgress(for chapter: ChapterIdentifier, block: @escaping (Int, Int) -> Void) {
        progressBlocks[chapter] = block
    }

    func removeProgressBlock(for chapter: ChapterIdentifier) {
        progressBlocks.removeValue(forKey: chapter)
    }

    func saveQueueState() {
        let queueData = try? JSONEncoder().encode(queue)
        UserDefaults.standard.set(queueData, forKey: "Data.downloadQueueState")
    }

    func loadQueueState() async {
        guard
            let queueData = UserDefaults.standard.data(forKey: "Data.downloadQueueState"),
            let queueState = try? JSONDecoder().decode([String: [Download]].self, from: queueData)
        else {
            return
        }
        queue = queueState.mapValues { downloads in
            downloads.map { download in
                var download = download
                if download.queueEntryID == nil { download.queueEntryID = UUID() }
                return download
            }
        }
        if !queue.isEmpty {
            await start()
        }
    }

    func hasQueuedDownloads() -> Bool {
        !queue.isEmpty
    }

    func isRunning() async -> Bool {
        for task in tasks where await task.value.running {
            return true
        }
        return false
    }
}

extension DownloadQueue {
    private func setBackgroundTask(_ task: ProgressReporting?) {
        bgTask = task
        totalDownloads = queue.values.reduce(0) { $0 + $1.count }
        completedDownloads = 0
        bgTask?.progress.totalUnitCount = Int64(totalDownloads)
    }

#if !targetEnvironment(simulator)
    @available(iOS 26.0, *)
    private func register() async {
        guard !registeredTask else { return }
        registeredTask = true

        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskIdentifier, using: nil) { @Sendable [weak self] task in
            guard let self, let task = task as? BGContinuedProcessingTask else { return }

            let completion = DownloadBackgroundTaskCompletion()
            task.expirationHandler = { @Sendable [weak self] in
                guard completion.claim() else { return }
                task.setTaskCompleted(success: false)
                Task {
                    await self?.expireBackgroundTask(task)
                }
            }

            Task { @Sendable in
                await self.beginBackgroundTask(task, completion: completion)
            }
        }
    }

    @available(iOS 26.0, *)
    private func beginBackgroundTask(
        _ task: BGContinuedProcessingTask,
        completion: DownloadBackgroundTaskCompletion
    ) async {
        guard !completion.isCompleted else { return }
        guard
            bgTaskRequestID != nil,
            !paused,
            !cancellingAll,
            bgTask == nil
        else {
            if completion.claim() { task.setTaskCompleted(success: false) }
            return
        }
        bgTaskRequestID = nil
        setBackgroundTask(task)
        bgTaskCompletion = completion
        bgTaskWaiter?.cancel()
        bgTaskWaiter = Task { [weak self] in
            guard let self else { return }
            await self.initAndResumeTasks()

            while !Task.isCancelled {
                if await self.queue.isEmpty {
                    await self.completeBackgroundTask(task)
                    return
                }
                do {
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                } catch {
                    return
                }
            }
        }
    }

    @available(iOS 26.0, *)
    private func completeBackgroundTask(_ task: BGContinuedProcessingTask) {
        guard let currentTask = bgTask as? BGContinuedProcessingTask,
              currentTask === task
        else { return }
        bgTaskWaiter = nil
        bgTask = nil
        if bgTaskCompletion?.claim() == true {
            task.setTaskCompleted(success: true)
        }
        bgTaskCompletion = nil
    }

    @available(iOS 26.0, *)
    private func expireBackgroundTask(_ task: BGContinuedProcessingTask) async {
        guard let currentTask = bgTask as? BGContinuedProcessingTask,
              currentTask === task
        else { return }
        await pause()
        guard paused else { return }
        onCompletion?()
        NotificationCenter.default.post(name: .downloadsPaused, object: nil)
    }
#endif
}

// MARK: - Task Delegate
extension DownloadQueue: DownloadTaskDelegate {
    func taskCancelled(task: DownloadTask) async {
        await taskFinished(task: task)
    }

    func taskPaused(task _: DownloadTask) async {}

    func taskFinished(task: DownloadTask) async {
        guard tasks[task.id] === task else { return }
        tasks.removeValue(forKey: task.id)
        if queue[task.id]?.isEmpty == true {
            queue.removeValue(forKey: task.id)
        }
        saveQueueState()
        // Entries can arrive while the previous worker reports its completion.
        // Keep those entries and create a new worker for them.
        if !paused, !cancellingAll, queue[task.id] != nil {
            await initAndResumeTasks()
        }
    }

    private func containsEntry(_ download: Download) -> Bool {
        queue[download.chapterIdentifier.sourceKey]?.contains {
            $0.chapterIdentifier == download.chapterIdentifier && $0.queueEntryID == download.queueEntryID
        } == true
    }

    func downloadFinished(download: Download) async {
        guard containsEntry(download) else { return }
        removeQueuedDownload(download)
        onCompletion?()
        NotificationCenter.default.post(name: .downloadFinished, object: download)
    }

    func downloadFailed(download: Download) async {
        guard containsEntry(download) else { return }
        removeQueuedDownload(download)
        onCompletion?()
        NotificationCenter.default.post(name: .downloadFailed, object: download)
    }

    func downloadCancelled(download: Download) async {
        removeQueuedDownload(download)
    }

    private func removeQueuedDownload(_ download: Download) {
        guard queue[download.chapterIdentifier.sourceKey]?.contains(where: {
            $0.chapterIdentifier == download.chapterIdentifier && $0.queueEntryID == download.queueEntryID
        }) == true else { return }
        var sourceDownloads = queue[download.chapterIdentifier.sourceKey] ?? []
        sourceDownloads.removeAll {
            $0.chapterIdentifier == download.chapterIdentifier && $0.queueEntryID == download.queueEntryID
        }
        if sourceDownloads.isEmpty {
            queue.removeValue(forKey: download.chapterIdentifier.sourceKey)
        } else {
            queue[download.chapterIdentifier.sourceKey] = sourceDownloads
        }
        saveQueueState()
        progressBlocks.removeValue(forKey: download.chapterIdentifier)
        if cancelNotificationSuppressionCount == 0 {
            NotificationCenter.default.post(name: .downloadCancelled, object: download)
        }

        completedDownloads += 1
        bgTask?.progress.completedUnitCount = Int64(completedDownloads)

        if #available(iOS 26.0, *) {
            if !paused, let task = bgTask as? BGContinuedProcessingTask {
                task.updateTitle(
                    NSLocalizedString("DOWNLOADING"),
                    subtitle: String(format: NSLocalizedString("%i_OF_%i"), completedDownloads, totalDownloads)
                )
            }
        }
    }

    func downloadProgressChanged(download: Download) async {
        guard containsEntry(download) else { return }
        if let index = queue[download.chapterIdentifier.sourceKey]?.firstIndex(where: {
            $0.chapterIdentifier == download.chapterIdentifier && $0.queueEntryID == download.queueEntryID
        }) {
            queue[download.chapterIdentifier.sourceKey]?[index] = download
        }
        if let block = progressBlocks[download.chapterIdentifier] {
            block(download.progress, download.total)
        }
        NotificationCenter.default.post(name: .downloadProgressed, object: download)
    }
}
