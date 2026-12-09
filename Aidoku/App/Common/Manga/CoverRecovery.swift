//
//  CoverRecovery.swift
//  Aidoku (iOS)
//
//  Created by neldra on 5/24/26.
//

import AidokuRunner
import Foundation
import Nuke

enum CoverRecovery {
    private static let staleStatusCodes: Set<Int> = [403, 404, 410]

    // dedupes recovery so a stale cover isn't refetched by every cell
    // showing it at once. The claim used to be once per manga per
    // session, burned before the attempt even ran: if the attempt
    // itself failed — the source briefly unreachable while recovery
    // refetched the details — the cover stayed broken until the app
    // relaunched. A claim now only holds for a short window, so a
    // failed attempt can be retried later while a burst of cells in
    // the same moment still collapses into one attempt.
    private actor AttemptTracker {
        private var lastAttempt: [MangaIdentifier: Date] = [:]
        private let window: TimeInterval = 120
        private var nextCleanup = Date.distantPast

        func claim(_ identifier: MangaIdentifier) -> Bool {
            let now = Date()
            if now >= nextCleanup {
                lastAttempt = lastAttempt.filter { now.timeIntervalSince($0.value) < window }
                nextCleanup = now.addingTimeInterval(window)
            }
            if let last = lastAttempt[identifier], now.timeIntervalSince(last) < window {
                return false
            }
            lastAttempt[identifier] = now
            return true
        }
    }

    private static let tracker = AttemptTracker()

    static func shouldRecover(from error: Error) -> Bool {
        guard
            let pipelineError = error as? ImagePipeline.Error,
            case let .dataLoadingFailed(loadingError) = pipelineError,
            let dataErr = loadingError as? DataLoader.Error,
            case let .statusCodeUnacceptable(code) = dataErr
        else {
            return false
        }
        return staleStatusCodes.contains(code)
    }

    static func recover(from error: Error, identifier: MangaIdentifier) async -> URL? {
        guard shouldRecover(from: error) else { return nil }
        guard await tracker.claim(identifier) else { return nil }
        let stub = AidokuRunner.Manga(sourceKey: identifier.sourceKey, key: identifier.mangaKey, title: "")
        let hasEditedCover = await CoreDataManager.shared.container.performBackgroundTask {
            CoreDataManager.shared.hasEditedKey(mangaId: identifier, key: .cover, context: $0)
        }
        guard
            !hasEditedCover,
            let newCover = await MangaManager.shared.resetCover(manga: stub),
            let url = URL(string: newCover)
        else {
            return nil
        }
        return url
    }
}
