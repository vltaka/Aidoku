//
//  LogStoreTests.swift
//  AidokuTests
//

@testable import Aidoku
import Testing

struct LogStoreTests {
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
