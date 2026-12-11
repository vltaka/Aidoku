//
//  URL.swift
//  Aidoku
//
//  Created by Skitty on 6/17/22.
//

import Foundation

extension URL {
    var queryParameters: [String: String]? {
        get {
            guard
                let components = URLComponents(url: self, resolvingAgainstBaseURL: true),
                let queryItems = components.queryItems
            else { return nil }
            return queryItems.reduce(into: [String: String]()) { result, item in
                result[item.name] = item.value
            }
        }
        set {
            var components = URLComponents(url: self, resolvingAgainstBaseURL: true)
            components?.queryItems = newValue?.map {
                URLQueryItem(name: $0.key, value: $0.value)
            }
            if let url = components?.url {
                self = url
            }
        }
    }
}

extension URL {
    func toAidokuFileUrl() -> URL? {
        guard scheme == "aidoku-image" else { return nil }
        let documentsDirectory = FileManager.default.documentDirectory.standardizedFileURL
        let relativePath = (host.map { $0 + self.path } ?? self.path)
            .split(separator: "/", omittingEmptySubsequences: true)
        guard !relativePath.isEmpty, !relativePath.contains(".."), !relativePath.contains(".") else { return nil }

        let fileURL = relativePath.reduce(documentsDirectory) { url, component in
            url.appendingPathComponent(String(component))
        }.standardizedFileURL
        guard fileURL.path.hasPrefix(documentsDirectory.path + "/") else { return nil }
        return fileURL
    }

    func toAidokuImageUrl() -> URL? {
        guard isFileURL else { return nil }
        let documentsDirectory = FileManager.default.documentDirectory.standardizedFileURL
        let fileURL = standardizedFileURL
        let documentsPath = documentsDirectory.path
        guard fileURL.path.hasPrefix(documentsPath + "/") else { return nil }
        let relativePath = String(fileURL.path.dropFirst(documentsPath.count))
        var components = URLComponents()
        components.scheme = "aidoku-image"
        components.path = relativePath
        return components.url
    }
}

extension URL {
    var domain: String? {
        let host = if #available(iOS 16.0, macOS 13.0, *) {
            host(percentEncoded: false)
        } else {
            host
        }
        if let host, host.hasPrefix("www.") {
            return String(host.dropFirst(4))
        } else {
            return host
        }
    }

    var percentEncodedPath: String {
        if #available(iOS 16.0, macOS 13.0, *) {
            path(percentEncoded: true)
        } else {
            path
        }
    }
}
