//
//  BlockingTask.swift
//  Aidoku
//
//  Created by Skitty on 5/8/25.
//

import Foundation

final class BlockingTask<T>: @unchecked Sendable {
    private let completion = DispatchGroup()
    private var result: T?

    init(block: @escaping @Sendable () async -> T) {
        completion.enter()
        Task {
            result = await block()
            completion.leave()
        }
    }

    func get() -> T {
        completion.wait()
        return result!
    }
}

final class BlockingThrowingTask<T>: @unchecked Sendable {
    private let completion = DispatchGroup()
    private var result: T?
    private var error: Error?

    init(block: @escaping @Sendable () async throws -> T) {
        completion.enter()
        Task {
            do {
                result = try await block()
            } catch {
                self.error = error
            }
            completion.leave()
        }
    }

    func get() throws -> T {
        completion.wait()
        if let error {
            throw error
        }
        return result!
    }
}
