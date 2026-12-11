//
//  BlockingTaskTests.swift
//  AidokuTests
//

@testable import Aidoku
import Foundation
import Testing

struct BlockingTaskTests {
    @Test func concurrentAndRepeatedReadsShareOneResult() async {
        let value = BlockingTask<Int> { 42 }
        let results = await withTaskGroup(of: Int.self, returning: [Int].self) { group in
            for _ in 0..<16 {
                group.addTask { value.get() }
            }
            var results: [Int] = []
            for await result in group { results.append(result) }
            return results
        }
        #expect(results.count == 16)
        #expect(results.allSatisfy { $0 == 42 })
        #expect(value.get() == 42)
    }

    @Test func repeatedThrowingReadsKeepTheOriginalFailure() {
        let task = BlockingThrowingTask<Int> { throw Failure.expected }
        for _ in 0..<3 {
            do {
                _ = try task.get()
                Issue.record("Expected the original error")
            } catch {
                #expect(error as? Failure == .expected)
            }
        }
    }

    @Test func optionalNilIsACompletedResult() {
        let task = BlockingTask<Int?> { nil }
        #expect(task.get() == nil)
        #expect(task.get() == nil)
    }
}

private enum Failure: Error { case expected }
