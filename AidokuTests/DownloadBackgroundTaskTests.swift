//
//  DownloadBackgroundTaskTests.swift
//  AidokuTests
//

@testable import Aidoku
import Testing

struct DownloadBackgroundTaskTests {
    @Test func onlyOneCompletionWinsAcrossConcurrentCallbacks() async {
        let completion = DownloadBackgroundTaskCompletion()
        let winners = await withTaskGroup(of: Bool.self, returning: Int.self) { group in
            for _ in 0..<100 {
                group.addTask { completion.claim() }
            }
            var count = 0
            for await won in group where won {
                count += 1
            }
            return count
        }
        #expect(winners == 1)
        #expect(completion.isCompleted)
    }

    @Test func expirationBeforeLaunchKeepsTaskCompleted() {
        let completion = DownloadBackgroundTaskCompletion()
        #expect(completion.claim())
        #expect(completion.isCompleted)
        #expect(!completion.claim())
    }
}
