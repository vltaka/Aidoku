//
//  Dictionary.swift
//  Aidoku
//
//  Created by Skitty on 6/17/22.
//

import Foundation

extension Dictionary {
    func percentEncoded() -> Data? {
        let allowedCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        func encode(_ value: Any) -> String {
            "\(value)"
                .addingPercentEncoding(withAllowedCharacters: allowedCharacters)?
                .replacingOccurrences(of: "%20", with: "+") ?? ""
        }

        return map { key, value in
            "\(encode(key))=\(encode(value))"
        }
        .joined(separator: "&")
        .data(using: .utf8)
    }

    func compactMapKeys<T>(_ transform: ((Key) throws -> T?)) rethrows -> [T: Value] {
        try self.reduce(into: [T: Value]()) { result, x in
            if let key = try transform(x.key) {
                result[key] = x.value
            }
        }
    }
}
