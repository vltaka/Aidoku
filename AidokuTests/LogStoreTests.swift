//
//  LogStoreTests.swift
//  AidokuTests
//

@testable import Aidoku
import Foundation
import Testing

struct LogStoreTests {
    @Test
    func exportFailureIsReportedToTheCaller() async {
        let store = LogStore()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("log.txt")
        let succeeded = await store.export(to: url)
        #expect(!succeeded)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test
    func subscriptionSnapshotAndSubsequentEntriesHaveNoGap() async {
        let store = LogStore()
        await store.addEntry(level: .info, message: "before")
        let (entries, stream) = await store.snapshotAndStream()
        await store.addEntry(level: .info, message: "after")
        var iterator = stream.makeAsyncIterator()
        let next = await iterator.next()
        #expect(entries.map(\.message) == ["before"])
        #expect(next?.message == "after")
    }

    @Test
    func clearingSubscriptionStartsWithNoOldSnapshotOrBufferedEntries() async {
        let store = LogStore()
        await store.addEntry(level: .info, message: "old-snapshot")
        let (_, oldStream) = await store.snapshotAndStream()
        await store.addEntry(level: .info, message: "old-buffer")

        let (entries, stream) = await store.snapshotAndStream(clearing: true)
        #expect(entries.isEmpty)
        #expect(await store.entries.isEmpty)
        await store.addEntry(level: .info, message: "after-clear")
        var iterator = stream.makeAsyncIterator()
        #expect(await iterator.next()?.message == "after-clear")
        // The old stream remains independently buffered; the view must cancel it.
        var oldIterator = oldStream.makeAsyncIterator()
        #expect(await oldIterator.next()?.message == "old-buffer")
    }

    @Test
    func slowSubscribersKeepOnlyTheNewestBoundedEntries() async {
        let store = LogStore()
        let stream = await store.logStream()
        for index in 0...LogStore.maximumStoredEntries {
            await store.addEntry(level: .info, message: "entry-\(index)")
        }
        var iterator = stream.makeAsyncIterator()
        let first = await iterator.next()
        #expect(first?.message == "entry-1")
    }

    @Test
    func storedLogHistoryIsBoundedAndKeepsTheNewestEntries() async {
        let store = LogStore()
        for index in 0...LogStore.maximumStoredEntries {
            await store.addEntry(level: .info, message: "entry-\(index)")
        }

        let entries = await store.entries
        #expect(entries.count == LogStore.maximumStoredEntries * 9 / 10)
        #expect(entries.first?.message == "entry-\(LogStore.maximumStoredEntries / 10 + 1)")
        #expect(entries.last?.message == "entry-\(LogStore.maximumStoredEntries)")
    }
}
